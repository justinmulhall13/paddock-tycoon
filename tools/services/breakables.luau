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
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3, CFrame = Shim.Vector3, Shim.CFrame
local Config = require("../../src/shared/Config/Breakables")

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
	["Shared.Config.Vehicles"] = { ById = { Fast = { id = "Fast", vmax = 185 } } },
	["Shared.Vehicle.VehicleSpecs"] = {
		METERS_PER_STUD = 0.28,
		get = function()
			return {}
		end,
	},
	["Shared.Net.Net"] = net,
}
local collection = {
	HasTag = function(_, i, tag)
		return tag == Config.TAG and i.tagged == true
	end,
}

local Service = SvcLoad.load(source, "Service", {
	sched = sched,
	stubs = stubs,
	services = { CollectionService = collection },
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

local function prop(x)
	local p = inst("Model", { tagged = true, attrs = { Breakable = "Lamp" } })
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

check(#sched.errors == 0, "no task errors (%d)", #sched.errors)
C.finish()
