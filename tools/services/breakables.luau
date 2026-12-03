--!nocheck
-- Breakable props, server side (Services/Breakables): the REAL HitProp handler with the real
-- Config/Breakables checks, and stand-ins for the Vehicles folder, CollectionService, Net and the
-- vehicle tables. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/breakables.luau -a "$(cat src/server/Services/Breakables.luau)"
--
-- Checks that a reported hit breaks the prop only when it is believable:
--   * the owner in the driver's seat of a moving car, next to the prop: broken
--   * a parked car (anchored, empty seat), even next to the prop: nothing
--   * a car just left (unanchored, empty seat), or someone else in the seat: nothing
--   * a seated car the server sees stopped, claiming 250 studs/s at a prop 100 studs away: nothing
--   * a seated car the server still sees stopped (replication lag) claiming 37 at 12.5 studs: broken
--   * a car held in place by its client with a written velocity (just under the fastest car's speed
--     guard, 289 studs/s, or a one-frame pulse to 100000): the reach comes from where the server saw it go, so nothing far off breaks
--   * a car or flyer high above the prop: nothing; a car really diving at the prop: broken
--   * the fastest car along a promenade hedge row (a lamp every 60 studs, eight hedge sections
--     between): every hit lands, because a hedge costs a quarter of a lamp against the rate
--     budget (the service passes the prop's Breakable kind); a lamp every 0.05 s is cut off
--   * a prop that is not an Instance, a velocity that is not a Vector3, an untagged prop, one
--     outside the workspace, one already broken, and a hit from someone not driving their own
--     car (no car, someone else's car, a car whose OwnerUserId is not theirs): nothing
--   * respawn: a broken prop stands again RESPAWN s later, but waits while a walker or a car is
--     on the spot
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3, CFrame = Shim.Vector3, Shim.CFrame
local Config = require("../../src/shared/Config/Breakables")
-- the fastest ground car's top speed (the Apex Hypercar's 200 studs/s since 2026-12-03)
local FASTEST = 0
for _, v in require("../../src/shared/Config/Vehicles").List do
	if not v.flying then
		FASTEST = math.max(FASTEST, v.vmax)
	end
end

local USAGE = 'luau tools/services/breakables.luau -a "$(cat src/server/Services/Breakables.luau)"'
local source = SvcLoad.source((...), "Service", USAGE)
local C = SvcLoad.checker("breakables")
local check = C.check

local sched = SvcLoad.sched()

-- a minimal Instance: class, children by name, attributes
local function inst(class, fields)
	local o = fields or {}
	o.__inst = true
	o.ClassName = class
	o.attrs = o.attrs or {}
	o.children = o.children or {}
	o.IsA = function(self, c)
		return c == self.ClassName or (c == "BasePart" and self.ClassName == "Part")
	end
	o.FindFirstChild = function(self, n)
		return self.children[n]
	end
	o.FindFirstChildOfClass = function(self, c)
		for _, ch in self.children do
			if ch.ClassName == c then
				return ch
			end
		end
		return nil
	end
	o.GetAttribute = function(self, k)
		return self.attrs[k]
	end
	o.SetAttribute = function(self, k, v)
		self.attrs[k] = v
	end
	o.IsDescendantOf = function()
		return true
	end
	o.GetChildren = function(self)
		local out = {}
		for _, ch in self.children do
			table.insert(out, ch)
		end
		return out
	end
	return o
end

local vehicles = inst("Folder")
local workspaceMock = {
	FindFirstChild = function(_, n)
		return if n == "Vehicles" then vehicles else nil
	end,
	GetServerTimeNow = function()
		return sched.now
	end,
}

local hitEvent = { OnServerEvent = SvcLoad.signal(sched) }
local net = {
	event = function(name)
		assert(name == "HitProp", "unexpected event " .. tostring(name))
		return hitEvent
	end,
}

local stubs = {
	["Shared.Config.Breakables"] = Config,
	["Shared.Config.Vehicles"] = { ById = { Fast = { id = "Fast", vmax = FASTEST } } },
	["Shared.Vehicle.VehicleSpecs"] = {
		METERS_PER_STUD = 0.28,
		get = function()
			return {}
		end,
	},
	["Shared.Net.Net"] = net,
}
local playersList = {}
local playersMock = {
	GetPlayers = function()
		return playersList
	end,
	PlayerRemoving = SvcLoad.signal(sched),
}
local collection = {
	HasTag = function(_, i, tag)
		return tag == Config.TAG and i.tagged == true
	end,
}

local Service = SvcLoad.load(source, "Service", {
	sched = sched,
	stubs = stubs,
	services = { CollectionService = collection, Players = playersMock },
	globals = {
		workspace = workspaceMock,
		typeof = function(v)
			if type(v) == "table" and rawget(v, "__inst") then
				return "Instance"
			elseif type(v) == "table" and rawget(v, "X") ~= nil and rawget(v, "R00") == nil then
				return "Vector3"
			end
			return type(v)
		end,
	},
})
Service.init()

-- the owner, their car and a stranger
local hum = inst("Humanoid")
local player = { UserId = 7, Character = inst("Model", { children = { Humanoid = hum } }) }
local otherHum = inst("Humanoid")
local chassis = inst("Part", { Position = Vector3.new(0, 2, 0), Anchored = false, AssemblyLinearVelocity = Vector3.new(30, 0, 0) })
local seat = inst("Seat", { Occupant = hum })
local car = inst("Model", { attrs = { OwnerUserId = 7, VehicleId = "Fast" }, children = { Chassis = chassis, DriverSeat = seat } })
chassis.Parent = car
vehicles.children["Vehicle_7"] = car

local function prop(x, kind)
	local p = inst("Model", { tagged = true, attrs = { Breakable = kind or "Lamp" } })
	p.GetPivot = function()
		return CFrame.new(x, 0, 0)
	end
	p.GetBoundingBox = function()
		return CFrame.new(x, 3, 0), Vector3.new(2, 6, 2)
	end
	return p
end

local function hit(p, claimed)
	sched.advance(0.5) -- keep clear of the rate limit
	hitEvent.OnServerEvent._fire(player, p, Vector3.new(claimed, 0, 0))
	return p:GetAttribute("BrokenAt") ~= nil
end

local function setCar(anchored, occupant, speed)
	chassis.Anchored = anchored
	seat.Occupant = occupant
	chassis.AssemblyLinearVelocity = Vector3.new(speed, 0, 0)
end

-- a plain hit: seated, moving at 30, the lamp 10 studs ahead
setCar(false, hum, 30)
check(hit(prop(10), 30), "a driven car breaks a lamp it hits")

-- parked: anchored, nobody in the seat
setCar(true, nil, 0)
check(not hit(prop(5), 30), "a parked car breaks nothing next to it")
check(not hit(prop(100), 250), "a parked car claiming 250 breaks nothing 100 studs away")

-- just got out (not yet parked), or someone else in the seat
setCar(false, nil, 0)
check(not hit(prop(5), 30), "an empty car breaks nothing")
setCar(false, otherHum, 30)
check(not hit(prop(10), 30), "the owner's report while someone else drives breaks nothing")

-- seated but stopped, with a made-up speed: the reach comes from the server's view
setCar(false, hum, 0)
check(not hit(prop(100), 250), "a stopped car claiming 250 breaks nothing 100 studs away")
check(not hit(prop(60), 250), "a stopped car claiming 250 breaks nothing 60 studs away")
setCar(false, hum, 5)
check(not hit(prop(60), 250), "a car creeping at 5 claiming 250 breaks nothing 60 studs away")

-- replication lag: the server still sees the car stopped while it hits a lamp at 37 (Studio)
setCar(false, hum, 0)
check(hit(prop(12.5), 37), "a car the server still sees stopped breaks a lamp at 12.5 studs")

-- a client writing its own car's velocity: the reach comes from the ground the server saw it
-- cover, so a car held in one spot just under the speed guard (or a one-frame pulse) reaches no further
local function cruise(from, step, seconds)
	local t = 0
	while t < seconds - 1e-9 do
		sched.advance(1 / 30)
		t += 1 / 30
		chassis.Position = from + step * t
	end
	chassis.AssemblyLinearVelocity = step
	return chassis.Position
end
local function fire(p, claimed)
	hitEvent.OnServerEvent._fire(player, p, Vector3.new(claimed, 0, 0))
	return p:GetAttribute("BrokenAt") ~= nil
end
do
	sched.advance(10)
	setCar(false, hum, 0)
	local at = cruise(Vector3.new(3000, 2, 0), Vector3.new(0, 0, 0), 1)
	-- just under the fastest car's speed guard (vmax x 1.35 + 20: 290 for the Apex Hypercar)
	local held = math.floor(FASTEST * 1.35 + 20) - 1
	chassis.AssemblyLinearVelocity = Vector3.new(0, 0, held)
	check(not fire(prop(at.X + 100), held), "a car held still with a written %d studs/s broke a lamp 100 studs away", held)
	check(not fire(prop(at.X + 60), held), "a car held still with a written %d studs/s broke a lamp 60 studs away", held)
	chassis.AssemblyLinearVelocity = Vector3.new(0, 0, 1e5) -- a one-frame pulse
	check(not fire(prop(at.X + 500), 9), "a one-frame velocity pulse broke a lamp 500 studs away")
	chassis.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
	check(fire(prop(at.X + 12), 30), "a car the server sees stopped still breaks a lamp 12 studs off (lag)")

	-- a car really driving at 150 keeps its reach: a lamp 60 studs ahead of where the server sees it
	at = cruise(at, Vector3.new(150, 0, 0), 1)
	check(fire(prop(at.X + 60), 150), "a car driving at 150 did not break a lamp 60 studs ahead")

	-- high above: a flyer at 1000 studs over a lamp breaks nothing; the same flyer really diving
	-- at it (60 studs/s down) reaches what the drop covers
	at = cruise(Vector3.new(at.X, 1000, 0), Vector3.new(150, 0, 0), 1)
	check(not fire(prop(at.X), 150), "a flyer 1000 studs up broke the lamp under it")
	at = cruise(Vector3.new(at.X, 160, 0), Vector3.new(150, 0, 0), 1)
	check(not fire(prop(at.X + 20), 150), "a flyer 160 studs up broke a lamp 20 studs ahead")
	at = cruise(Vector3.new(at.X, 36, 0), Vector3.new(150, 0, 0), 1)
	check(not fire(prop(at.X + 4), 150), "a level flyer 30 studs over a lamp's top broke it")
	at = cruise(Vector3.new(at.X, 96, 0), Vector3.new(100, -60, 0), 1)
	check(fire(prop(at.X + 4), 100), "a car diving at a lamp (30 studs over its top, 60 studs/s down) did not break it")

	chassis.Position = Vector3.new(0, 2, 0)
	setCar(false, hum, 30)
	sched.advance(2)
end

-- the fastest car along a promenade hedge row: a lamp every 60 studs and eight 6-stud hedge
-- sections between them, 900 studs at full speed. Every hit must land: a hedge costs a quarter
-- of a lamp only when the service hands the rate check the prop's kind.
local vmax = FASTEST
do
	sched.advance(10) -- an empty rate window
	local events = {}
	for x = 0, 900, 60 do
		table.insert(events, { x = x, kind = "Lamp" })
		if x < 900 then
			for k = 1, 8 do
				table.insert(events, { x = x + 6 + (k - 1) * 6, kind = "Hedge" })
			end
		end
	end
	local t0, x0 = sched.now, chassis.Position.X
	local landed, hedges = 0, 0
	for _, e in events do
		sched.advance(t0 + e.x / vmax - sched.now)
		chassis.Position = Vector3.new(x0 + e.x - 4, 2, 0) -- 4 studs short of the prop, closing
		setCar(false, hum, vmax)
		local p = prop(x0 + e.x, e.kind)
		hitEvent.OnServerEvent._fire(player, p, Vector3.new(vmax, 0, 0))
		if p:GetAttribute("BrokenAt") ~= nil then
			landed += 1
		end
		if e.kind == "Hedge" then
			hedges += 1
		end
	end
	check(hedges > 100 and landed == #events, "hedge row at %d studs/s: %d of %d hits landed", vmax, landed, #events)

	-- lamps alone, one every 0.05 s: the budget runs out (a lamp costs a whole hit)
	sched.advance(10)
	local lamps = 0
	for i = 1, 60 do
		sched.advance(0.05)
		chassis.Position = Vector3.new(x0 + 2000 + i * 9, 2, 0)
		local p = prop(x0 + 2000 + i * 9 + 4, "Lamp")
		hitEvent.OnServerEvent._fire(player, p, Vector3.new(vmax, 0, 0))
		if p:GetAttribute("BrokenAt") ~= nil then
			lamps += 1
		end
	end
	check(lamps == Config.RATE, "a lamp every 0.05 s: %d landed, wanted the budget's %d", lamps, Config.RATE)
end

-- the remote's guards: none of these breaks anything
sched.advance(10)
chassis.Position = Vector3.new(0, 2, 0)
setCar(false, hum, 30)
do
	local p = prop(10)
	check(hit(p, 30), "guards: the plain hit no longer lands")
	local at = p:GetAttribute("BrokenAt")
	sched.advance(1)
	check(not hit(p, 30) or p:GetAttribute("BrokenAt") == at, "guards: an already broken prop was broken again")
	check(p:GetAttribute("BrokenAt") == at, "guards: BrokenAt changed on a second hit")

	local fake = { attrs = {}, tagged = true } -- a table, not an Instance
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(player, fake, Vector3.new(30, 0, 0))
	check(fake.attrs.BrokenAt == nil, "guards: a non-Instance prop was handled")
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(player, "Lamp", Vector3.new(30, 0, 0))
	local q = prop(10)
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(player, q, { X = 30, Y = 0, Z = 0, R00 = 1 })
	check(q:GetAttribute("BrokenAt") == nil, "guards: a velocity that is not a Vector3 was accepted")
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(player, q, 30)
	check(q:GetAttribute("BrokenAt") == nil, "guards: a number velocity was accepted")

	local untagged = prop(10)
	untagged.tagged = false
	check(not hit(untagged, 30), "guards: an untagged part broke")
	local gone = prop(10)
	gone.IsDescendantOf = function()
		return false
	end
	check(not hit(gone, 30), "guards: a prop outside the workspace broke")
	local already = prop(10)
	already:SetAttribute("BrokenAt", 1)
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(player, already, Vector3.new(30, 0, 0))
	check(already:GetAttribute("BrokenAt") == 1 and already:GetAttribute("HitVel") == nil, "guards: a prop broken elsewhere was hit again")

	-- someone not driving their own car: a stranger in the owner's seat reporting the hit has no
	-- Vehicle_8; a Vehicle_8 that is really the owner's (OwnerUserId 7) is not theirs either
	local stranger = { UserId = 8, Character = inst("Model", { children = { Humanoid = otherHum } }) }
	setCar(false, otherHum, 30)
	local r = prop(10)
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(stranger, r, Vector3.new(30, 0, 0))
	check(r:GetAttribute("BrokenAt") == nil, "guards: a stranger in someone else's car broke a prop")
	vehicles.children["Vehicle_8"] = car -- the owner's car under the stranger's name
	sched.advance(0.5)
	hitEvent.OnServerEvent._fire(stranger, r, Vector3.new(30, 0, 0))
	check(r:GetAttribute("BrokenAt") == nil, "guards: a car whose OwnerUserId is someone else's broke a prop")
	vehicles.children["Vehicle_8"] = nil
	setCar(false, hum, 30)
end

-- respawn: RESPAWN s after the hit the prop stands again, but not while a walker or a car is on
-- the spot (RESPAWN_CLEAR past its reach)
do
	sched.advance(10)
	chassis.Position = Vector3.new(5000, 2, 0)
	setCar(false, hum, 30)
	local p = prop(5010)
	check(hit(p, 30), "respawn: the hit did not land")
	chassis.Position = Vector3.new(9000, 2, 0) -- the car drives on
	local root = inst("Part", { Position = Vector3.new(5012, 3, 0) })
	local walker = { UserId = 9, Character = inst("Model", { children = { HumanoidRootPart = root } }) }
	table.insert(playersList, walker)
	sched.advance(Config.RESPAWN + 3 * Config.RESPAWN_RETRY)
	check(p:GetAttribute("BrokenAt") ~= nil, "respawn: the prop stood up under a walker")
	root.Position = Vector3.new(5010, 40, 0) -- right above, out of reach height
	sched.advance(2 * Config.RESPAWN_RETRY)
	check(p:GetAttribute("BrokenAt") == nil and p:GetAttribute("HitVel") == nil, "respawn: the prop did not stand once the walker was well above it")

	chassis.Position = Vector3.new(6000, 2, 0)
	local q = prop(6006) -- the car stops 6 studs short of it
	check(hit(q, 30), "respawn: the second hit did not land")
	sched.advance(Config.RESPAWN + 3 * Config.RESPAWN_RETRY) -- the car stays parked on the spot
	check(q:GetAttribute("BrokenAt") ~= nil, "respawn: the prop stood up under a car")
	root.Position = Vector3.new(6000, 3, 30) -- the walker is far enough off to the side
	chassis.Position = Vector3.new(6000 + 6 + Config.REACH + Config.RESPAWN_CLEAR, 2, 0)
	sched.advance(2 * Config.RESPAWN_RETRY)
	check(q:GetAttribute("BrokenAt") == nil, "respawn: the prop did not stand once the car moved off")
	table.clear(playersList)
end

check(#sched.errors == 0, "no task errors (%d)", #sched.errors)
C.finish()
