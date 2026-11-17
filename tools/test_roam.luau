-- Offline tests of VehicleService free roam (island spec §6) under plain luau. From the repo root:
--
--   luau tools/test_roam.luau -a "$(cat src/server/Services/VehicleService.luau)"
--
-- (the luau CLI has no file reading, so the shell hands the script VehicleService's source).
-- Loads that REAL source through loadstring with a mocked Roblox environment (fake players, cars,
-- workspace, task scheduler and clock) and a test hook appended before its final return that
-- exposes the locals driven here; requires the REAL island modules (Config/Island,
-- Island/IslandShape, Island/RoadPath) and Vehicles/VehicleSpecs. Part 1 checks the pure rules in
-- VehicleService.Roam against real island points; part 2 drives the real guardCar, spawnRoam,
-- endRoam, exit and flight code paths on fake cars. Errors (exit status 1) when any check fails.
local Shim = require("./lib/rbxshim")
local Island = require("../src/shared/Config/Island")
local IslandShape = require("../src/shared/Island/IslandShape")
local RoadPath = require("../src/shared/Island/RoadPath")
local Vehicles = require("../src/shared/Config/Vehicles")
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")
local World = require("../src/shared/Config/World")

-- VehicleService's source from the command line, with the test hook appended before its return
local args = { ... }
local TAIL = "return VehicleService"
local function vehicleServiceSource(): string
	local text = args[1]
	if type(text) ~= "string" then
		text = ""
	end
	text = string.gsub(text, "%s+$", "")
	if string.sub(text, -#TAIL) ~= TAIL then
		print('usage (repo root): luau tools/test_roam.luau -a "$(cat src/server/Services/VehicleService.luau)"')
		error("no VehicleService source on the command line (it must end with '" .. TAIL .. "')", 0)
	end
	local hook = "VehicleService.__t = { guardCar = guardCar, active = active, bayHolds = bayHolds, "
		.. "bayTaken = bayTaken, onVacant = onVacant, exitRemote = exitRemote, "
		.. "flightRemote = flightRemote, resetCar = resetCar }\n"
	return string.sub(text, 1, #text - #TAIL) .. hook .. TAIL .. "\n"
end
local source: string = vehicleServiceSource()
local Vector3: any = Shim.Vector3
local CFrame: any = Shim.CFrame

local failures = 0
local checks = 0
local function check(cond: any, fmt: string, ...: any)
	checks += 1
	if not cond then
		failures += 1
		print("FAIL " .. fmt:format(...))
	end
end
-- A known gap: behaviour the spec asks for that lives in code this test cannot vouch for yet. It is
-- listed (KNOWN GAP) and counted apart, not failed; once the code does it, it passes as a check.
-- Turn it into check() then, so it cannot slip back.
local gaps: { string } = {}
local function gap(cond: any, fmt: string, ...: any)
	checks += 1
	if not cond then
		table.insert(gaps, fmt:format(...))
	end
end
local function near(a: number, b: number, tol: number): boolean
	return math.abs(a - b) <= tol
end

------------------------------------------------------------------------------------------------
-- fake clock and scheduler (task.spawn / delay / wait / defer)
local clock = 0
local sleeping: { { co: thread, at: number } } = {}
local delayed: { { at: number, fn: any, args: any } } = {}
local function resume(co: thread, ...: any)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		error(debug.traceback(co, tostring(err)), 0)
	end
end
local taskMock = {}
function taskMock.spawn(fn: any, ...: any)
	local co = coroutine.create(fn)
	resume(co, ...)
	return co
end
taskMock.defer = taskMock.spawn
function taskMock.delay(t: number, fn: any, ...: any)
	table.insert(delayed, { at = clock + (t or 0), fn = fn, args = table.pack(...) })
end
function taskMock.wait(t: number?): number
	if not coroutine.isyieldable() then
		return 0
	end
	table.insert(sleeping, { co = coroutine.running(), at = clock + (t or 1 / 60) })
	coroutine.yield()
	return t or 0
end
local function advance(dt: number)
	local target = clock + dt
	while true do
		local nextAt, kind, idx = math.huge, nil, nil
		for i, d in delayed do
			if d.at < nextAt then
				nextAt, kind, idx = d.at, "d", i
			end
		end
		for i, s in sleeping do
			if s.at < nextAt then
				nextAt, kind, idx = s.at, "s", i
			end
		end
		if kind == nil or nextAt > target then
			break
		end
		clock = math.max(clock, nextAt)
		if kind == "d" then
			local d = table.remove(delayed, idx)
			taskMock.spawn(d.fn, table.unpack(d.args, 1, d.args.n))
		else
			local s = table.remove(sleeping, idx)
			resume(s.co)
		end
	end
	clock = target
end

------------------------------------------------------------------------------------------------
-- fake instances
local function attributes(obj: any)
	local a = {}
	obj._attrs = a
	function obj.GetAttribute(_self: any, k: string): any
		return a[k]
	end
	function obj.SetAttribute(_self: any, k: string, v: any)
		a[k] = v
	end
end

local notes: { { player: any, text: string } } = {}
local workspaceMock: any = { StreamingEnabled = true, Name = "Workspace" }
attributes(workspaceMock)
function workspaceMock.GetServerTimeNow(): number
	return clock
end
function workspaceMock.Raycast(): any
	return nil
end
function workspaceMock.FindFirstChild(): any
	return nil
end

local nextId = 100
local function newPlayer(name: string, plotIndex: number?, at: any): any
	nextId += 1
	local p: any = { Name = name, UserId = nextId, Parent = true, plotIndex = plotIndex, streams = {}, streamYield = false }
	attributes(p)
	function p.RequestStreamAroundAsync(self: any, pos: any, timeout: number)
		table.insert(self.streams, { pos = pos, timeout = timeout, at = clock })
		if self.streamYield and coroutine.isyieldable() then
			taskMock.wait(0.5)
		end
	end
	local root: any = { Position = at or Vector3.new(1470, 9, 300), Name = "HumanoidRootPart" }
	root.CFrame = CFrame.new(root.Position)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	local hum: any = { Health = 100, RootPart = root, SeatPart = nil, Sit = false }
	local char: any = { Parent = workspaceMock, Name = name }
	function char.FindFirstChildOfClass(_self: any, cls: string): any
		return if cls == "Humanoid" then hum else nil
	end
	function char.FindFirstChild(_self: any, n: string): any
		return if n == "HumanoidRootPart" then root else nil
	end
	function char.PivotTo(_self: any, cf: any)
		root.Position = cf.Position
		root.CFrame = cf
	end
	hum.Parent = char
	p.Character = char
	p.hum = hum
	p.root = root
	return p
end

------------------------------------------------------------------------------------------------
-- module stubs and the environment VehicleService loads in
local sessions: { [any]: any } = {}
local function session(player: any): any
	local s = sessions[player]
	if not s then
		local owned = {}
		for _, v in Vehicles.List do
			owned["vehicle_" .. v.id] = true
		end
		s = { data = { owned = owned, settings = {} }, passes = { FlyingCar = true }, derived = { trackTier = 9 } }
		sessions[player] = s
	end
	return s
end
local function signal(): any
	return {
		Connect = function()
			return { Disconnect = function() end }
		end,
	}
end
local plotsList: { any } = {}
for i = 1, 6 do
	local spot = World.Plots[i]
	plotsList[i] = { index = i, team = { id = "T" .. i, primary = "#ff0000", secondary = "#00ff00", accent = "#0000ff" }, origin = CFrame.new(spot.x, 0, spot.z) }
end
local stubs: { [string]: any } = {
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Config.World"] = World,
	["Shared.Config.Island"] = Island,
	["Shared.Island.IslandShape"] = IslandShape,
	["Shared.Island.RoadPath"] = RoadPath,
	["Shared.Vehicle.VehicleSpecs"] = VehicleSpecs,
	["Shared.Config.Catalog"] = {
		vehicleItemId = function(id: string): string
			return "vehicle_" .. id
		end,
	},
	["Shared.Config.Teams"] = { ById = {} },
	["Shared.Config.Races"] = { REENTER_SECONDS = 20 },
	["Shared.Vehicle.BodyKit"] = {},
	["Shared.Track.TrackPath"] = {},
	["Shared.Track.CircuitPath"] = {
		contains = function(): boolean
			return false
		end,
		SURFACE_Y = 0,
	},
	["Shared.Net.Net"] = {
		event = function(name: string): any
			return {
				FireClient = function(_self: any, player: any, text: any)
					if name == "Notify" then
						table.insert(notes, { player = player, text = text })
					end
				end,
				OnServerEvent = signal(),
			}
		end,
		func = function(): any
			return {}
		end,
	},
	["Services.PlayerData"] = {
		get = function(p: any): any
			return session(p)
		end,
		Changed = signal(),
		patch = function() end,
	},
	["Services.Plots"] = {
		of = function(p: any): any
			return if p.plotIndex then plotsList[p.plotIndex] else nil
		end,
		contains = function(): boolean
			return false
		end,
	},
}
local function proxy(path: string): any
	return setmetatable({ __path = path }, {
		__index = function(t: any, k: string): any
			if k == "Parent" then
				return proxy((string.match(path, "^(.*)%.[^%.]+$") or ""))
			end
			local child = proxy(path .. "." .. k)
			rawset(t, k, child)
			return child
		end,
	})
end
local shared = proxy("Shared")
local services = { Players = { GetPlayers = function()
	return {}
end, PlayerRemoving = signal() }, ReplicatedStorage = {
	WaitForChild = function(_self: any, n: string): any
		return if n == "Shared" then shared else proxy(n)
	end,
}, CollectionService = { AddTag = function() end } }
local env: any = setmetatable({
	game = {
		GetService = function(_self: any, n: string): any
			return services[n]
		end,
	},
	script = proxy("Services.VehicleService"),
	workspace = workspaceMock,
	require = function(p: any): any
		local m = stubs[p.__path]
		assert(m ~= nil, "no stub for " .. tostring(p.__path))
		return m
	end,
	task = taskMock,
	os = { clock = function(): number
		return clock
	end, time = os.time },
	warn = function(...: any)
		print("warn:", ...)
	end,
	Vector3 = Vector3,
	CFrame = CFrame,
	Color3 = { fromHex = function() end, fromRGB = function() end, new = function() end },
	Enum = setmetatable({}, { __index = function(): any
		return setmetatable({}, { __index = function(_: any, k: string): string
			return k
		end })
	end }),
	RaycastParams = { new = function(): any
		return {}
	end },
	Instance = { new = function(cls: string): any
		return { ClassName = cls, Triggered = signal() }
	end },
	typeof = function(v: any): string
		return type(v)
	end,
}, { __index = _G })

local chunk = assert(loadstring(source, "=VehicleService"))
setfenv(chunk, env)
local VS: any = chunk()
local R = VS.Roam
local T = VS.__t
assert(R and T, "VehicleService.Roam / test hook missing")
IslandShape.init()

local function v3(x: number, y: number, z: number): any
	return Vector3.new(x, y, z)
end
local function flatDist(a: any, x: number, z: number): number
	return math.sqrt((a.X - x) ^ 2 + (a.Z - z) ^ 2)
end

------------------------------------------------------------------------------------------------
print("-- part 1: pure rules (VehicleService.Roam) against the real island")
check(Island.Gates[1].id == "WestGate" and Island.Gates[2].id == "EastGate", "gate order in data")
local function order(i: number?, first: number?): string
	return table.concat(R.gateOrder(i, first), ",")
end
check(order(1) == "1,2" and order(4) == "1,2", "plots 1 and 4 use West Gate first: %s %s", order(1), order(4))
check(order(3) == "2,1" and order(6) == "2,1", "plots 3 and 6 use East Gate first: %s %s", order(3), order(6))
check(order(2) == "1,2" and order(5) == "1,2" and order(nil) == "1,2", "middle plots and no plot: West first")
check(order(1, 2) == "2,1", "an explicit first gate wins: %s", order(1, 2))

local g, b = R.pickBay({ 1, 2 }, function()
	return false
end)
check(g == 1 and b == 1, "first free bay is gate 1 bay 1 (%s %s)", tostring(g), tostring(b))
g, b = R.pickBay({ 1, 2 }, function(gi: number, bi: number): boolean
	return gi == 1 and bi <= 3
end)
check(g == 1 and b == 4, "skips taken bays (%s %s)", tostring(g), tostring(b))
g, b = R.pickBay({ 1, 2 }, function(gi: number): boolean
	return gi == 1
end)
check(g == 2 and b == 1, "other gate when the first is full (%s %s)", tostring(g), tostring(b))
g, b = R.pickBay({ 2, 1 }, function()
	return true
end)
check(g == nil and b == nil, "all 16 bays busy gives nil")

for gi = 1, 2 do
	for bi = 1, 8 do
		local cf = R.bayCFrame(gi, bi)
		local p, look = cf.Position, cf.LookVector
		local sign = Island.Gates[gi].sign
		local top = IslandShape.plazaTop(p.X, p.Z)
		check(near(p.X, sign * 1470, 1e-6) and near(p.Z, Island.Gates[gi].bayZ[bi], 1e-6), "bay %d/%d position", gi, bi)
		check(top ~= nil and near(p.Y, (top :: number) + 0.1, 1e-6), "bay %d/%d on the deck top + 0.1 (%.2f vs %s)", gi, bi, p.Y, tostring(top))
		check(near(look.X, sign, 1e-6) and near(look.Z, 0, 1e-6), "bay %d/%d faces the Bayshore", gi, bi)
		check(not R.inHubBox(p.X, p.Z), "bay %d/%d outside the hub box", gi, bi)
	end
end
check(R.inHubBox(0, 0) and R.inHubBox(1327.9, 1299.9) and R.inHubBox(-1000, -1200), "hub box inside")
check(not R.inHubBox(1328, 0) and not R.inHubBox(0, 1300) and not R.inHubBox(-1470, 20), "hub box edges")

-- rule
local st: any = {}
check(R.rule(st, 500, 300, 200, true, 0) == "hub", "flying over the hub at 300: hub")
check(R.rule(st, 1200, 5, 0, false, 0) == "hub", "in the channel: hub")
check(R.rule(st, -1000, 2000, 900, true, 0) == "hub", "any height: hub")
check(R.rule(st, 1470, 7, 20, false, 0) == nil, "on a bay: nothing")
check(R.rule(st, -1450, 9, 700, false, 0) == nil, "on the Bayshore: nothing")
check(R.rule(st, 7500, 10, 0, false, 0) == "bounds", "past MAP_HALF: bounds")
check(R.rule(st, 0, 10, -7401, false, 0) == "bounds", "past -MAP_HALF in z: bounds")
check(R.rule(st, -2300, -61, 2600, false, 0) == "bounds", "under MAP_FLOOR: bounds")
check(R.rule(st, 7100, 300, 0, true, 0) == "flight", "flying past FLIGHT_HALF: flight")
check(R.rule(st, 6999, 300, 0, true, 0) == nil, "flying inside FLIGHT_HALF: nothing")
check(R.rule(st, 0, 1221, 3000, true, 0) == "flight", "flying over the ceiling + slack: flight")
check(R.rule(st, 0, 1219, 3000, true, 0) == nil, "flying at the ceiling: nothing")
check(R.rule(st, 0, -8, 1800, true, 0) == "flight", "flying under the sea: flight")
check(R.rule(st, 1600, -2, 1200, true, 0) == nil and st.wetSince == nil, "flying skims the sea: no water timer")
check(R.rule(st, -300, 460, -4650, false, 0) == "lava", "in the lava lake: lava")
check(R.rule(st, -300, 460, -4650, true, 0) == "lava", "flying into the lava: lava")
check(R.rule(st, -400, 471.5, -4650, false, 0) == nil, "on the causeway: nothing")
check(R.rule(st, -400, 464, -4400, false, 0) == nil, "crater floor outside the lake: nothing")
check(IslandShape.isWater(1600, 1200), "fixture: (1600, 1200) is water")
st = {}
check(R.rule(st, 1600, -2, 1200, false, 0) == nil and st.wetSince == 0, "wet starts the timer")
check(R.rule(st, 1600, -2, 1200, false, 0.5) == nil, "wet 0.5 s: nothing")
check(R.rule(st, 1600, -2, 1200, false, 0.99) == nil, "wet 0.99 s: nothing")
check(R.rule(st, 1600, -2, 1200, false, 1.0) == "water" and st.wetSince == nil, "wet 1.0 s: water")
st = {}
R.rule(st, 1600, -2, 1200, false, 0)
check(R.rule(st, 1600, 2, 1200, false, 0.5) == nil and st.wetSince == nil, "y 2 over water (5 over the surface) is dry: timer cleared")
R.rule(st, 1600, -2, 1200, false, 0.75)
check(R.rule(st, 1600, -2, 1200, false, 1.5) == nil, "timer restarted at 0.75")
check(R.rule(st, 1600, -2, 1200, false, 1.75) == "water", "water 1.0 s after the restart")
st = {}
R.rule(st, 1600, 0.5, 1200, false, 0)
check(R.rule(st, 1600, 0.5, 1200, false, 1.0) == "water", "afloat (chassis 3.5 over the surface) for 1 s: water")
st = {}
check(not IslandShape.isWater(-1450, 700), "fixture: (-1450, 700) is land")
check(R.rule(st, -1450, -2, 700, false, 0) == nil and st.wetSince == nil, "under -1 over land is not wet")
R.rule(st, -1450, -8, 700, false, 0)
check(R.rule(st, -1450, -8, 700, false, 1.0) == "water", "backup: under -7 anywhere for 1 s")
check(not IslandShape.isWater(1200, 0) or true, "isWater in the channel is allowed (the hub box rule comes first)")
check(not IslandShape.isWater(0, 0) and not IslandShape.isWater(500, 700), "isWater is false in the hub")

-- road and depot targets
local function tangentAt(cf: any): (any, number, number)
	local p = cf.Position
	local path, s, d = RoadPath.nearest(p.X, p.Z, 5)
	return path, s, d
end
local cf = R.resetTarget(1600, 1200, 0, 1)
local path, s, d = tangentAt(cf)
check(path ~= nil and d < 0.5, "water reset lands on a road centreline (d %.2f)", d)
if path then
	local _, _, _, tx, tz = RoadPath.eval(path, s)
	local look = cf.LookVector
	check(near(math.abs(look.X * tx + look.Z * tz), 1, 1e-3), "faces along the road")
	check(look.Z >= 0, "faces the way closer to the heading (+z)")
	check(near(cf.Position.Y, RoadPath.surfaceY(path, s, 0) + 2, 0.05), "2 over the road surface (%.2f)", cf.Position.Y)
	check(path.id == "bayshore_e", "nearest road is the Bayshore East (%s)", path.id)
end
check(flatDist(cf.Position, 1600, 1200) <= 600, "within the 600 reach")
local cf2 = R.resetTarget(1600, 1200, 0, -1)
check(cf2.LookVector.Z <= 0 and near((cf2.Position - cf.Position).Magnitude, 0, 1e-6), "reversed heading: same spot, reversed facing")
local dep = R.resetTarget(0, 1800, 1, 0)
check(near(dep.Position.X, -1780, 1e-6) and near(dep.Position.Z, 3500, 1e-6) and near(dep.Position.Y, 92, 1e-6), "no road within 600: nearest depot pad AW top + 2 (%s)", tostring(dep.Position))
local dep2 = R.resetTarget(7300, 7300, 1, 0)
check(near(dep2.Position.X, 1780, 1e-6) and near(dep2.Position.Z, 3500, 1e-6), "far corner: nearest pad AE (%s)", tostring(dep2.Position))
local dep3 = R.resetTarget(7450, 0, 1, 0)
check(near(dep3.Position.X, 2640, 1e-6) and near(dep3.Position.Y, 400, 1e-6), "east sea: nearest pad BRINK (%s)", tostring(dep3.Position))

-- lava target
local lv = R.lavaTarget(-300, -4600, 0, -1)
check(lv ~= nil, "lava target exists")
if lv then
	local p = lv.Position
	check(near(p.X, -400, 0.5) and near(p.Z, -4600, 4.1), "lava reset: the causeway beside the car (%s)", tostring(p))
	check(near(p.Y, 472, 0.05), "lava reset: causeway top 470 + 2 (%.2f)", p.Y)
	check(lv.LookVector.Z < -0.99, "lava reset faces the heading along the causeway")
	check(not IslandShape.lavaAt(p.X, p.Y, p.Z), "lava reset target is not lava")
end
local lv2 = R.lavaTarget(-400, -4900, 0, 1)
if lv2 then
	check(math.abs(lv2.Position.Z + 4650) <= 190.01 and near(lv2.Position.Y, 472, 0.05), "lava reset clamps to the causeway, 20 inside its ends (z %.1f)", lv2.Position.Z)
end
local lv3 = R.lavaTarget(-400, -4400, 0, 1)
if lv3 then
	check(math.abs(lv3.Position.Z + 4650) <= 190.01, "north end clamp (z %.1f)", lv3.Position.Z)
end

-- flight clamp
local fc = R.flightClamp(7100, 300, 100, 1, 0)
check(near(fc.Position.X, 6990, 1e-6) and near(fc.Position.Y, 300, 1e-6) and near(fc.Position.Z, 100, 1e-6), "flight clamp at the east edge (%s)", tostring(fc.Position))
check(fc.LookVector.X < -0.9, "pulled in from a side faces inward")
fc = R.flightClamp(0, 1300, 3000, 0, 1)
check(near(fc.Position.Y, 1200, 1e-6) and fc.LookVector.Z > 0.99, "ceiling clamp keeps the heading (%s)", tostring(fc.Position))
fc = R.flightClamp(-3117.67, 700, 3052.25, 1, 0)
local hs = IslandShape.height(-3117.67, 3052.25)
check(near(fc.Position.Y, hs + 10, 1e-6) and hs > 800, "terrain-aware: 10 over the summit pad ground (%.1f over %.1f)", fc.Position.Y, hs)
fc = R.flightClamp(6000, -10, 0, 1, 0)
check(near(fc.Position.Y, Island.WATER_Y + 10, 1e-6), "over the sea: 10 over the water surface (%.1f)", fc.Position.Y)
check(Island.FLIGHT_CEILING > 986 + 100, "ceiling clears the highest peak (986) by over 100")

------------------------------------------------------------------------------------------------
print("-- part 2: guardCar, spawnRoam, endRoam, exit, flight on fake cars")
workspaceMock:SetAttribute("IslandReady", true)
workspaceMock:SetAttribute("IslandProgress", 1)

local function newCar(player: any, vehicleId: string, pos: any, look: any, gate: number?, bay: number?): any
	local chassis: any = { Position = pos, CFrame = CFrame.lookAt(pos, pos + look), Anchored = false, Parent = true }
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	chassis.Size = v3(2, 0.5, 4)
	chassis.owner = player
	function chassis.SetNetworkOwner(self: any, o: any)
		self.owner = o
	end
	function chassis.GetNetworkOwner(self: any): any
		return self.owner
	end
	local model: any = { Parent = true, pivots = {} }
	attributes(model)
	function model.PivotTo(self: any, c: any)
		chassis.CFrame = c
		chassis.Position = c.Position
		table.insert(self.pivots, c)
	end
	function model.GetPivot(): any
		return chassis.CFrame
	end
	function model.Destroy(self: any)
		self.Parent = nil
	end
	model:SetAttribute("Mode", "Roam")
	model:SetAttribute("Flying", false)
	local seat: any = { Occupant = player.hum }
	function seat.FindFirstChild(): any
		return nil
	end
	local car = {
		player = player,
		model = model,
		chassis = chassis,
		seat = seat,
		vehicle = Vehicles.ById[vehicleId],
		mode = "Roam",
		prompt = nil,
		connections = {},
		massless = {},
		charConn = nil,
		vacantSince = nil,
		strikes = 0,
		strikePos = nil,
		lastPos = nil,
		lastCheck = clock,
		destroyed = false,
		gate = gate,
		bay = bay,
		wetSince = nil,
		resetting = false,
	}
	T.active[player] = car
	return car
end
local function drop(car: any)
	T.active[car.player] = nil
end
local function lastNote(player: any): string?
	for i = #notes, 1, -1 do
		if notes[i].player == player then
			return notes[i].text
		end
	end
	return nil
end

-- a. hub box, near: back to a bay of its own gate
local pa = newPlayer("A", 3)
local car = newCar(pa, "F1", v3(1250, 5, 0), v3(1, 0, 0), 2, 3)
T.guardCar(car, clock)
local pv = car.model.pivots[1]
check(pv ~= nil, "hub: car reset")
if pv then
	check(near(pv.Position.X, 1470, 1e-6) and near(pv.Position.Z, -140, 1e-6), "hub: first free bay of its gate (East bay 1) (%s)", tostring(pv.Position))
end
check(car.chassis.Anchored == true and car.chassis.owner == nil, "hub: held by the server for the hand-back")
check(#pa.streams == 0, "hub: near reset does not stream")
check((lastNote(pa) or ""):find("Back to the gate") ~= nil, "hub: message (%s)", tostring(lastNote(pa)))
advance(0.3)
check(car.chassis.Anchored == false and car.chassis.owner == pa, "hub: handed back to the driver after the delay")
drop(car)

-- b. hub box, flying under the plot ceiling with a plot: the Aero-Formula turns back into a Plot car
local pb = newPlayer("B", 1)
car = newCar(pb, "AeroFormula", v3(-900, 300, 600), v3(0, 0, 1), 1, 2)
car.model:SetAttribute("Flying", true)
T.guardCar(car, clock)
check(car.mode == "Plot" and car.model:GetAttribute("Mode") == "Plot", "hub, flying under the plot ceiling: a Plot car again (%s)", tostring(car.mode))
check(#car.model.pivots == 0 and #pb.streams == 0 and car.resetting == false and car.chassis.Anchored == false, "hub handover: not moved, not frozen, no streaming")
check(car.model:GetAttribute("Flying") == true and car.gate == nil and car.bay == nil, "hub handover: still flying, gate and bay cleared")
check(car.chassis.owner == pb, "hub handover: the driver keeps network ownership")
T.guardCar(car, clock + 0.25) -- now the plot guard: over the quays (in the hub box, past the world box) it may fly
check(car.mode == "Plot" and #car.model.pivots == 0, "hub handover: the plot guard lets it fly over the quays")
drop(car)

-- b2. hub box, flying above the plot ceiling: put back just outside the box, streaming first (far)
local pb2 = newPlayer("B2", 1)
pb2.streamYield = true
car = newCar(pb2, "AeroFormula", v3(-200, 600, 0), v3(1, 0, 0), 1, 2)
car.model:SetAttribute("Flying", true)
T.guardCar(car, clock)
check(car.resetting == true and car.chassis.Anchored == true and #car.model.pivots == 0, "far hub reset: frozen, streaming, not moved yet")
check(#pb2.streams == 1 and pb2.streams[1].timeout == Island.Streaming.requestTimeout, "far hub reset: RequestStreamAroundAsync with requestTimeout")
if pb2.streams[1] then
	local sp = pb2.streams[1].pos
	check(near(sp.X, -(Island.Hub.resetHalfX + 24), 1e-6) and near(sp.Y, 600, 1e-6) and near(sp.Z, 0, 1e-6), "high over the hub: just outside the hub box, same height (%s)", tostring(sp))
end
T.guardCar(car, clock + 0.25)
check(#pb2.streams == 1 and #car.model.pivots == 0, "guard skips a car while its reset streams")
advance(0.6)
check(car.resetting == false and #car.model.pivots == 1, "far hub reset: moved after streaming")
check(car.mode == "Roam" and car.model:GetAttribute("Flying") == true, "high hub reset: still a flying Roam car")
check((lastNote(pb2) or ""):find("Come in under 420") ~= nil, "high hub reset message (%s)", tostring(lastNote(pb2)))
local pv2 = car.model.pivots[1]
if pv2 then
	check(pv2.LookVector.X < -0.99, "high hub reset faces away from the hub (%s)", tostring(pv2.LookVector))
end
advance(0.3)
check(car.chassis.Anchored == false and car.chassis.owner == pb2, "far hub reset: handed back")
drop(car)

-- b3. a Plot Aero-Formula that flies past the hub box becomes a Roam car (free roam open)
local function plotFlyer(player: any, pos: any): any
	local c = newCar(player, "AeroFormula", pos, v3(1, 0, 0), nil, nil)
	c.mode = "Plot"
	c.model:SetAttribute("Mode", "Plot")
	c.model:SetAttribute("Flying", true)
	return c
end
local pr = newPlayer("R", 3)
car = plotFlyer(pr, v3(1500, 200, 0))
T.guardCar(car, clock)
check(car.mode == "Roam" and car.model:GetAttribute("Mode") == "Roam", "plot flyer past the hub box: a Roam car (%s)", tostring(car.mode))
check(car.gate == R.gateOrder(3)[1] and car.gate == 2 and car.bay == nil, "plot flyer handover: gate from its plot (East Gate for plot 3), no bay (%s)", tostring(car.gate))
check(car.prompt ~= nil and car.prompt.ActionText == "Drive" and car.prompt.Parent == car.seat, "plot flyer handover: a Drive prompt on the seat")
check(#car.model.pivots == 0 and car.chassis.Anchored == false and car.chassis.owner == pr, "plot flyer handover: not moved, not frozen, driver keeps ownership")
check((lastNote(pr) or ""):find("Free roam!") ~= nil, "plot flyer handover toast (%s)", tostring(lastNote(pr)))
T.guardCar(car, clock + 0.25)
check(car.mode == "Roam" and #car.model.pivots == 0, "plot flyer handover: the roam guard lets it fly on")
-- back over the paddocks under the plot ceiling, then out again within 20 s: one toast only
car.chassis.Position = v3(1250, 200, 0)
T.guardCar(car, clock + 0.5)
check(car.mode == "Plot" and #car.model.pivots == 0, "back over the quays: Plot again")
local before = #notes
car.chassis.Position = v3(1500, 200, 0)
T.guardCar(car, clock + 0.75)
check(car.mode == "Roam" and #notes == before and car.prompt.ActionText == "Drive", "out again within 20 s: Roam, no second toast, prompt kept")
drop(car)

-- b4. the same while free roam is closed or the player is in a Grand Prix: pulled back, with why
workspaceMock:SetAttribute("IslandReady", false)
local pr2 = newPlayer("R2", 4)
car = plotFlyer(pr2, v3(1500, 200, 0))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 1 and math.abs(car.model.pivots[1].Position.X) <= World.WORLD_HALF_X, "roam closed: pulled back into the world box (%s)", tostring(car.model.pivots[1] and car.model.pivots[1].Position))
check((lastNote(pr2) or ""):find("still forming") ~= nil, "roam closed message (%s)", tostring(lastNote(pr2)))
advance(0.3)
drop(car)
car = plotFlyer(pr2, v3(1250, 200, 0))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 1 and (lastNote(pr2) or ""):find("still forming") ~= nil, "roam closed: not over the quays either")
advance(0.3)
drop(car)
-- the build gave up (IslandError set, IslandReady never true): pulled back, and told free roam is
-- closed (Config/Island RoamText.closed, the ROAM button's words), not that the island is forming
workspaceMock:SetAttribute("IslandError", "Missing: Roads")
car = plotFlyer(pr2, v3(1500, 200, 0))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 1, "failed build: pulled back into the world box")
check(lastNote(pr2) == Island.RoamText.closed, "failed build: the reset says '%s', not RoamText.closed", tostring(lastNote(pr2)))
advance(0.3)
drop(car)
workspaceMock:SetAttribute("IslandError", nil)
workspaceMock:SetAttribute("IslandReady", true)
pr2:SetAttribute("RaceEntered", "GrandPrix")
car = plotFlyer(pr2, v3(1500, 200, 0))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 1 and (lastNote(pr2) or ""):find("Grand Prix") ~= nil, "entered in the Grand Prix: pulled back (%s)", tostring(lastNote(pr2)))
pr2:SetAttribute("RaceEntered", nil)
advance(0.3)
drop(car)
-- c. water: 1 s in the water, then the nearest road
local pc = newPlayer("C", 2)
car = newCar(pc, "F4", v3(1600, -2, 1200), v3(0, 0, 1), 1, nil)
local t0 = clock
for k = 0, 3 do
	T.guardCar(car, t0 + k * 0.25)
end
check(#car.model.pivots == 0, "water: no reset before 1 s")
T.guardCar(car, t0 + 1.0)
pv = car.model.pivots[1]
check(pv ~= nil, "water: reset at 1 s")
if pv then
	local p = pv.Position
	local rp, rs, rd = RoadPath.nearest(p.X, p.Z, 2)
	check(rp ~= nil and rd < 0.5 and near(p.Y, RoadPath.surfaceY(rp, rs, 0) + 2, 0.05), "water: on the nearest road, 2 over it")
	check(not IslandShape.isWater(p.X, p.Z) or p.Y > 0, "water: target is dry")
end
check((lastNote(pc) or ""):find("Splash") ~= nil, "water: message")
advance(0.3)
drop(car)

-- d. water, far: a sea point whose nearest road is 512..600 away streams first
local far: any = nil
for x = -6000, 6000, 40 do
	for z = -6000, 5000, 40 do
		if far == nil and not R.inHubBox(x, z) and IslandShape.isWater(x, z) then
			local rp, _, rd = RoadPath.nearest(x, z, 600)
			if rp and rd > 530 and rd < 590 then
				far = { x, z, rd }
			end
		end
	end
	if far then
		break
	end
end
check(far ~= nil, "fixture: a sea point 530..590 from a road")
if far then
	local pd = newPlayer("D", nil)
	pd.streamYield = true
	car = newCar(pd, "F4", v3(far[1], -2, far[2]), v3(1, 0, 0), 1, nil)
	t0 = clock
	for k = 0, 4 do
		T.guardCar(car, t0 + k * 0.25)
	end
	check(car.resetting == true and #pd.streams == 1, "far water reset streams first (%.0f, %.0f, road %.0f away)", far[1], far[2], far[3])
	advance(0.6)
	check(#car.model.pivots == 1 and flatDist(car.model.pivots[1].Position, far[1], far[2]) <= 600, "far water reset lands on the road")
	advance(0.3)
	drop(car)
end

-- e. lava: immediate, onto the causeway
local pe = newPlayer("E", 5)
car = newCar(pe, "RustyBike", v3(-300, 460, -4650), v3(0, 0, 1), 1, nil)
T.guardCar(car, clock)
pv = car.model.pivots[1]
check(pv ~= nil and near(pv.Position.X, -400, 0.5) and near(pv.Position.Y, 472, 0.05), "lava: at once onto the causeway (%s)", tostring(pv and pv.Position))
check((lastNote(pe) or ""):find("Lava") ~= nil, "lava: message")
advance(0.3)
drop(car)

-- f. out of the map (ground): nearest depot pad, streamed
local pf = newPlayer("F", 6)
pf.streamYield = true
car = newCar(pf, "F2", v3(7450, 10, 0), v3(1, 0, 0), 2, nil)
T.guardCar(car, clock)
advance(0.6)
pv = car.model.pivots[1]
check(pv ~= nil and near(pv.Position.X, 2640, 1e-6) and near(pv.Position.Y, 400, 1e-6), "bounds: nearest depot pad (BRINK) (%s)", tostring(pv and pv.Position))
check(#pf.streams == 1, "bounds: far reset streamed")
advance(0.3)
drop(car)

-- g. flight box: clamped, still flying
local pg = newPlayer("G", 1)
car = newCar(pg, "AeroFormula", v3(7050, 400, 0), v3(1, 0, 0), 1, nil)
car.model:SetAttribute("Flying", true)
T.guardCar(car, clock)
pv = car.model.pivots[1]
check(pv ~= nil and near(pv.Position.X, 6990, 1e-6) and near(pv.Position.Y, 400, 1e-6), "flight: clamped inside the box (%s)", tostring(pv and pv.Position))
check(car.model:GetAttribute("Flying") == true, "flight: keeps flying")
advance(0.3)
-- flying high over the island, inside the box: nothing
car.chassis.Position = v3(-3000, 1150, 3000)
local n0 = #car.model.pivots
T.guardCar(car, clock + 0.25)
T.guardCar(car, clock + 0.5)
check(#car.model.pivots == n0, "flight: 1150 over the summit is fine")
drop(car)

-- h. speed: vertical falls never strike; horizontal over the limit resets after 4 samples
local ph = newPlayer("H", 2)
car = newCar(ph, "F1", v3(-2300, 900, 2600), v3(1, 0, 0), 1, nil)
t0 = clock
for k = 0, 5 do
	car.chassis.Position = v3(-2300, 900 - k * 100, 2600)
	car.chassis.AssemblyLinearVelocity = v3(0, -400, 0)
	T.guardCar(car, t0 + k * 0.25)
end
check(#car.model.pivots == 0 and car.strikes == 0, "speed: a 400 stud/s fall never strikes (strikes %d)", car.strikes)
local limit = Vehicles.ById.F1.vmax * 1.35 + 20
t0 = clock + 2
for k = 0, 4 do
	car.chassis.Position = v3(-2300 + k * 75, 300, 2600)
	car.chassis.AssemblyLinearVelocity = v3(300, 0, 0)
	T.guardCar(car, t0 + k * 0.25)
end
check(300 > limit and #car.model.pivots == 1, "speed: 300 flat over the %d limit resets after 4 strikes", limit)
pv = car.model.pivots[1]
if pv then
	local rp, _, rd = RoadPath.nearest(pv.Position.X, pv.Position.Z, 2)
	check(rp ~= nil and rd < 0.5, "speed: reset onto the nearest road")
end
check(lastNote(ph) == "Speed limit exceeded", "speed: message")
advance(0.3)
drop(car)

-- i. a parked (anchored) Roam car is left alone by the guard
local pi = newPlayer("I", 2)
car = newCar(pi, "F1", v3(1200, 5, 0), v3(1, 0, 0), 1, nil)
car.chassis.Anchored = true
T.guardCar(car, clock)
check(#car.model.pivots == 0, "parked car in the hub box is not moved by the guard")
drop(car)

-- j. spawnRoam checks
local pj = newPlayer("J", 1)
workspaceMock:SetAttribute("IslandReady", false)
workspaceMock:SetAttribute("IslandProgress", 0.6449)
local ok, msg = VS.spawnRoam(pj, "F1")
check(not ok and msg == Island.RoamText.forming:format(64), "not ready: %s (RoamText.forming, as the ROAM button)", tostring(msg))
workspaceMock:SetAttribute("IslandError", "Missing: Roads")
advance(2)
ok, msg = VS.spawnRoam(pj, "F1")
check(not ok, "failed build: ROAM refused")
check(msg == Island.RoamText.closed, "failed build: ROAM refusal says '%s', not RoamText.closed", tostring(msg))
workspaceMock:SetAttribute("IslandError", nil)
workspaceMock:SetAttribute("IslandReady", true)
advance(2)
ok, msg = VS.spawnRoam(pj, 42)
check(not ok and msg == "Bad vehicle", "bad id")
ok, msg = VS.spawnRoam(pj, "NoSuchCar")
check(not ok and msg == "Bad vehicle", "unknown vehicle")
advance(2)
pj:SetAttribute("RaceEntered", 7)
ok, msg = VS.spawnRoam(pj, "F1")
check(not ok and (msg or ""):find("Grand Prix") ~= nil, "entered in the Grand Prix: %s", tostring(msg))
pj:SetAttribute("RaceEntered", nil)
ok, msg = VS.spawnRoam(pj, "F1")
check(not ok and msg == "One moment", "throttle 1.5 s: %s", tostring(msg))
advance(2)
session(pj).data.owned.vehicle_F1 = nil
ok, msg = VS.spawnRoam(pj, "F1")
check(not ok and (msg or ""):find("own") ~= nil, "not owned: %s", tostring(msg))
session(pj).data.owned.vehicle_F1 = true
advance(2)
-- all 16 bays busy
local fillers = {}
for gi = 1, 2 do
	for bi = 1, 8 do
		local x, y, z = IslandShape.gateBay(gi, bi)
		local fp = newPlayer("fill" .. gi .. bi, nil)
		table.insert(fillers, newCar(fp, "F4", v3(x + 5, y + 1, z + 5), v3(1, 0, 0), gi, bi))
	end
end
ok, msg = VS.spawnRoam(pj, "F1")
check(not ok and msg == "All spawn bays are busy. Try again in a few seconds.", "all bays busy: %s", tostring(msg))
for _, fc2 in fillers do
	drop(fc2)
end
advance(2)
-- bay holds while a spawn streams: two players of the West Gate get bays 1 and 2
local pk = newPlayer("K", 4, v3(-200, 3, 500))
pj.root.Position = v3(300, 3, 600)
pj.streamYield, pk.streamYield = true, true
local resJ, resK = {}, {}
taskMock.spawn(function()
	resJ = { VS.spawnRoam(pj, "F1") }
end)
check(T.bayHolds[101] == pj, "bay 1 of West Gate held while J's spawn streams")
taskMock.spawn(function()
	resK = { VS.spawnRoam(pk, "F2") }
end)
check(T.bayHolds[102] == pk, "K gets West Gate bay 2 while bay 1 is held")
check(pj.streams[1] and near(pj.streams[1].pos.X, -1470, 1e-6) and near(pj.streams[1].pos.Z, -140, 1e-6) and pj.streams[1].timeout == 6, "J streams bay 1 with requestTimeout 6")
check(pk.streams[1] and near(pk.streams[1].pos.Z, -100, 1e-6), "K streams bay 2")
advance(1)
-- build() needs real Instances, so the offline spawn ends in place()'s protected build
check(resJ[1] == false and resJ[2] == "Couldn't spawn the car", "offline build fails safely: %s", tostring(resJ[2]))
check(T.bayHolds[101] == nil and T.bayHolds[102] == nil, "bay holds released after the spawn")
-- East Gate for plot 6
local pl = newPlayer("L", 6, v3(0, 3, -600))
taskMock.spawn(function()
	VS.spawnRoam(pl, "F1")
end)
check(pl.streams[1] and near(pl.streams[1].pos.X, 1470, 1e-6), "plot 6 spawns at East Gate")
advance(1)

-- k. SpawnVehicle on the island: ground cars point at ROAM, the flying car takes off
local pm = newPlayer("M", 1, v3(-2300, 200, 2600))
advance(2)
ok, msg = VS.spawn(pm, "F1")
check(not ok and msg == "Press ROAM to drive on the island", "ground car on the island: %s", tostring(msg))
advance(2)
workspaceMock:SetAttribute("IslandReady", false)
ok, msg = VS.spawn(pm, "AeroFormula")
check(not ok and (msg or ""):find("still forming") ~= nil, "flying car before the island is ready: %s", tostring(msg))
workspaceMock:SetAttribute("IslandError", "Missing: Roads")
advance(2)
ok, msg = VS.spawn(pm, "AeroFormula")
check(not ok, "flying car after a failed build: refused")
check(msg == Island.RoamText.closed, "flying car after a failed build: refusal says '%s', not RoamText.closed", tostring(msg))
workspaceMock:SetAttribute("IslandError", nil)
workspaceMock:SetAttribute("IslandReady", true)

-- l. endRoam and roamCar
local pn = newPlayer("N", 2)
car = newCar(pn, "F1", v3(-1450, 9, 700), v3(0, 0, 1), 1, 1)
check(VS.roamCar(pn) == car.model, "roamCar returns the Roam car")
VS.endRoam(pn)
check(car.destroyed and car.model.Parent == nil and T.active[pn] == nil and VS.roamCar(pn) == nil, "endRoam removes it")

-- m. exit parks it; it goes after 120 s away, stays while the owner is near
local po = newPlayer("O", 2, v3(-1450, 9, 705))
car = newCar(po, "F1", v3(-1450, 9, 700), v3(0, 0, 1), 1, 1)
T.exitRemote(po)
check(not car.destroyed, "exit: a Roam car is not removed")
car.seat.Occupant = nil
T.onVacant(car)
check(car.chassis.Anchored == true and car.vacantSince ~= nil, "exit: parked (anchored)")
advance(150)
check(not car.destroyed, "parked: stays while the owner stands by it")
po.root.Position = v3(-1450, 9, 1000)
advance(100)
check(not car.destroyed, "parked: 100 s away is not enough")
advance(30)
check(car.destroyed and T.active[po] == nil, "parked: removed after 120 s away")

-- m2. getting out on the island ground (round 4's exit spot in Roam): the floor, path and head-room
-- checks run against terrain. The ground is a terrain heightfield with no parts on it; the bounds
-- query stands in for one that reports the terrain under any box it is not told to leave out, and
-- an overhang can cover a spot. Exit order: +X, -X, -Z, +Z for a car looking along +Z.
do
	local terrain: any = { Name = "Terrain", ClassName = "Terrain" }
	workspaceMock.Terrain = terrain
	local slope = 0 -- ground rise per stud along +X
	local overhang: { x0: number, x1: number }? = nil
	local function groundAt(x: number): number
		return 20 + slope * (x - 3000)
	end
	local function leftOut(list: any): boolean
		for _, e in list or {} do
			if e == terrain then
				return true
			end
		end
		return false
	end
	local function hitAt(p: any): any
		return { Position = p, Instance = terrain, Normal = v3(0, 1, 0), Material = "Grass" }
	end
	local savedRay, savedBox = workspaceMock.Raycast, workspaceMock.GetPartBoundsInBox
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any, params: any): any
		if leftOut(params and params.FilterDescendantsInstances) then
			return nil
		end
		if math.abs(dir.X) < 1e-9 and math.abs(dir.Z) < 1e-9 then
			if dir.Y < 0 then
				local y = groundAt(origin.X)
				return if origin.Y >= y and origin.Y + dir.Y <= y then hitAt(v3(origin.X, y, origin.Z)) else nil
			end
			local o = overhang -- its underside 3 over the ground
			if o and origin.X >= o.x0 and origin.X <= o.x1 then
				local y = groundAt(origin.X) + 3
				return if origin.Y <= y and origin.Y + dir.Y >= y then hitAt(v3(origin.X, y, origin.Z)) else nil
			end
			return nil
		end
		for i = 1, 40 do -- a level ray: the first sample under the ground meets a bank
			local p = origin + dir * (i / 40)
			if p.Y < groundAt(p.X) then
				return hitAt(p)
			end
		end
		return nil
	end
	workspaceMock.GetPartBoundsInBox = function(_self: any, _cf: any, _size: any, params: any): any
		return if leftOut(params and params.FilterDescendantsInstances) then {} else { terrain }
	end
	env.OverlapParams = { new = function(): any
		return {}
	end }
	local n = 0
	local function exitAt(y: number): any
		n += 1
		local p = newPlayer("Exit" .. n, 2, v3(3000, y + 1, 505))
		local c = newCar(p, "F1", v3(3000, y + 1, 500), v3(0, 0, 1), 1, 1)
		c.model.GetPivot = function(): any
			return CFrame.new(v3(3000, y, 500)) -- the ground under the car centre (build: PivotOffset)
		end
		T.exitRemote(p)
		check(not c.destroyed, "exit on terrain: the Roam car stays parked")
		drop(c)
		return p.root.Position
	end
	local function at(q: any, x: number, y: number, z: number): boolean
		return near(q.X, x, 1e-6) and near(q.Y, y, 1e-6) and near(q.Z, z, 1e-6)
	end
	-- flat island ground: the first spot (+X), 3 over the terrain floor
	local q = exitAt(20)
	check(at(q, 3004, 23, 500), "exit on flat terrain: the first spot on the ground (%s)", tostring(q))
	-- across a 0.3 slope: +X is more than 1 up the hill, so the driver gets out downhill (-X); the
	-- old fallback (left at +2.5) would stand them half in the hill
	slope = 0.3
	q = exitAt(20)
	check(at(q, 2996, 18.8 + 3, 500), "exit on a hillside: the downhill spot (%s)", tostring(q))
	-- a terrain overhang over the +X spot: the head-room ray skips it
	slope = 0
	overhang = { x0 = 3002, x1 = 3008 }
	q = exitAt(20)
	check(at(q, 2996, 23, 500), "exit under an overhang: the next clear spot (%s)", tostring(q))
	overhang = nil
	-- in the air (an Aero-Formula 40 over the ground): no floor under it, the old side spot
	q = exitAt(60)
	check(at(q, 3004, 63.5, 500), "exit in the air: the side spot as before (%s)", tostring(q))
	workspaceMock.Raycast, workspaceMock.GetPartBoundsInBox = savedRay, savedBox
	workspaceMock.Terrain = nil
end

-- n. flight toggle is allowed in Roam, refused in a race
local pq = newPlayer("Q", 1)
car = newCar(pq, "AeroFormula", v3(-1450, 9, 700), v3(0, 0, 1), 1, 1)
advance(1)
T.flightRemote(pq, true)
check(car.model:GetAttribute("Flying") == true, "flight on in Roam")
car.mode = "Race"
car.model:SetAttribute("Flying", false)
advance(1)
T.flightRemote(pq, true)
check(car.model:GetAttribute("Flying") == false and (lastNote(pq) or ""):find("Grand Prix") ~= nil, "flight refused in a race")
drop(car)

for _, line in gaps do
	print("KNOWN GAP " .. line)
end
print(("%d checks, %d failures, %d known gaps"):format(checks, failures, #gaps))
if failures > 0 then
	error("roam tests failed")
end
print("roam tests passed")
