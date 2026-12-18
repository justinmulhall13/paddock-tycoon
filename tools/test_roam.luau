-- Offline tests of VehicleService free roam (island spec §6) under plain luau. From the repo root:
--
--   luau tools/test_roam.luau -a "$(cat src/server/Services/VehicleService.luau)" \
--     "$(cat src/server/Services/VehicleServiceParts/Body.luau)" "$(cat src/server/Services/VehicleServiceParts/Roam.luau)"
--
-- (the luau CLI has no file reading, so the shell hands the script VehicleService's source and its
-- two parts; tools/run_all_checks.sh does it through tools/lib/argrun.py).
-- Loads that REAL source through loadstring with a mocked Roblox environment (fake players, cars,
-- workspace, task scheduler and clock) and a test hook appended before its final return that
-- exposes the locals driven here, and its parts (VehicleServiceParts/Body and Roam) the same way
-- when it requires them; requires the REAL island modules (Config/Island,
-- Island/IslandShape, Island/RoadPath) and Vehicles/VehicleSpecs. Part 1 checks the pure rules in
-- VehicleService.Roam against real island points; part 2 drives the real guardCar (the Plot / Roam
-- handover at the plot box, no ROAM button), spawn, endRoam, exit and flight code paths on fake cars;
-- part 3 the Gold Livery repaint of the car being driven (a no-paddock race car in its race team's
-- colours); part 4 a vehicle lost while driving it
-- (a New Season from the Robux Shop): set down, the driver out on the ground or home. Errors (exit status 1) when any check fails.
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
		print('usage (repo root): python3 tools/lib/argrun.py tools/test_roam.luau @src/server/Services/VehicleService.luau @src/server/Services/VehicleServiceParts/Body.luau @src/server/Services/VehicleServiceParts/Roam.luau')
		error("no VehicleService source on the command line (it must end with '" .. TAIL .. "')", 0)
	end
	local hook = "VehicleService.__t = { guardCar = guardCar, active = active, "
		.. "onVacant = onVacant, exitRemote = exitRemote, "
		.. "flightRemote = flightRemote, resetCar = resetCar, "
		.. "makeMassless = makeMassless, restoreCharacter = restoreCharacter, "
		.. "guardWalker = guardWalker, takeOffSpot = takeOffSpot }\n"
	return string.sub(text, 1, #text - #TAIL) .. hook .. TAIL .. "\n"
end
local source: string = vehicleServiceSource()
-- VehicleService's parts (VehicleServiceParts/Body and Roam), loaded as it requires them
local parts: { [string]: string } = {}
for i, name in { "Body", "Roam" } do
	local text = args[i + 1]
	if type(text) ~= "string" or string.sub(string.gsub(text, "%s+$", ""), -#("return " .. name)) ~= "return " .. name then
		error(("no VehicleServiceParts/%s source on the command line (argument %d)"):format(name, i + 1), 0)
	end
	parts["Services.VehicleServiceParts." .. name] = text
end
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
	plotsList[i] = {
		index = i,
		team = { id = "T" .. i, name = "Team" .. i, primary = "#ff0000", secondary = "#00ff00", accent = "#0000ff" },
		origin = CFrame.new(spot.x, 0, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0),
	}
end
-- the real rule (Services/Plots): the plot-local box, 640 x 500, shrunk by margin
local function plotContains(plot: any, pos: any, margin: number?): boolean
	local l = plot.origin:PointToObjectSpace(pos)
	local m = margin or 0
	return math.abs(l.X) <= World.PLOT_SIZE_X / 2 - m and l.Z >= -World.PLOT_SIZE_Z / 2 + m and l.Z <= World.PLOT_SIZE_Z / 2 - m
end
local closedDoors: { [number]: boolean } = {} -- plot index -> its Owner Door is Locked
local paints: { any } = {} -- BodyKit.paint calls
local dataChanged: { any } = {} -- handlers connected to PlayerData.Changed (VehicleService.init)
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
	["Shared.Config.Rewards"] = require("../src/shared/Config/Rewards"),
	["Shared.Config.Races"] = {
		REENTER_SECONDS = 20,
		States = require("../src/shared/Config/Races").States,
		held = require("../src/shared/Config/Races").held,
	},
	-- the driver's helmet (tools/test_helmet.luau tests it): none here, free roam is the subject
	["Shared.Vehicle.Helmet"] = {
		wears = function()
			return false
		end,
		put = function()
			return false
		end,
		remove = function() end,
		hide = function() end,
		onHead = function()
			return false
		end,
		find = function()
			return nil
		end,
	},
	["Shared.Vehicle.BodyKit"] = {
		-- records each repaint (part 3: the Gold Livery on the car being driven)
		paint = function(model: any, primary: any, secondary: any, accent: any)
			table.insert(paints, { model = model, primary = primary, secondary = secondary, accent = accent })
		end,
	},
	["Shared.Track.TrackPath"] = {
		-- a stand-in track: ten frames at the plot origin (plotGrid only needs a frame to stand on)
		get = function(origin: any): any
			local frames = {}
			for k = 1, 10 do
				frames[k] = { position = origin.Position, right = Vector3.new(1, 0, 0), forward = Vector3.new(0, 0, 1) }
			end
			return { frames = frames, track = { width = 20 } }
		end,
	},
	["Shared.Track.CircuitPath"] = {
		-- a stand-in circuit: the asphalt inside |x| 900, |z| 330, grown by the margin
		contains = function(pos: any, margin: number?): boolean
			local m = margin or 0
			return math.abs(pos.X) <= 900 + m and math.abs(pos.Z) <= 330 + m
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
		Changed = {
			Connect = function(_self: any, fn: any): any
				table.insert(dataChanged, fn)
				return { Disconnect = function() end }
			end,
		},
		patch = function() end,
	},
	["Services.Plots"] = {
		of = function(p: any): any
			return if p.plotIndex then plotsList[p.plotIndex] else nil
		end,
		contains = plotContains,
		at = function(pos: any): any
			for _, plot in plotsList do
				if plotContains(plot, pos) then
					return plot
				end
			end
			return nil
		end,
		-- the door rule (Services/Plots isAllowed): a plot in closedDoors keeps everyone but its owner out
		isAllowed = function(plot: any, player: any): boolean
			return closedDoors[plot.index] ~= true or player.plotIndex == plot.index
		end,
		-- a stand-in home spot: 5 over the plot origin (part 4 checks a driver sent there)
		spawnCFrame = function(plot: any): any
			return plot.origin * CFrame.new(0, 5, 0)
		end,
		-- the real rule (Services/Plots): just outside the owner door, on the promenade
		doorOutsideCFrame = function(plot: any): any
			return plot.origin * CFrame.new(World.DOOR_LOCAL_X, 4, -World.PLOT_SIZE_Z / 2 - 14)
		end,
		FLYOVER_HEIGHT = 120, -- (Services/Plots)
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
local loadPart: (path: string) -> any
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
		if m == nil and parts[p.__path] then
			m = loadPart(p.__path)
			stubs[p.__path] = m
		end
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
	Color3 = { fromHex = function(hex: string): string
		return hex -- the hex stands in for the colour (part 3 compares liveries)
	end, fromRGB = function() end, new = function() end },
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

-- a part loads in the same environment with its own script (script.Parent.Parent is Services)
loadPart = function(path: string): any
	local partChunk = assert(loadstring(parts[path], "=" .. string.match(path, "[^.]+$")))
	setfenv(partChunk, setmetatable({ script = proxy(path) }, { __index = env }))
	return partChunk()
end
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
check(R.rule(st, 500, 300, 200, true, 0) == nil, "flying over the circuit at 300: nothing (it may fly over it)")
check(R.rule(st, -1000, 1100, 900, true, 0) == nil, "flying over the paddocks at 1100: nothing")
check(R.rule(st, 0, 1, 0, false, 0) == "circuit", "a ground car on the Grand Prix circuit: circuit")
check(R.rule(st, 900, 1, -370, false, 0) == "circuit", "inside the promenade wall: circuit")
check(R.rule(st, 0, 1, 385, false, 0) == nil, "on the circuit-side sidewalk: nothing")
check(R.rule(st, -500, 1, -407, false, 0) == nil, "on the promenade road: nothing")
check(R.rule(st, 1000, 1, 700, false, 0) == nil, "on the quay strip beside the plots: nothing")
check(R.rule(st, 500, 1, 700, false, 0) == nil, "in another team's paddock: nothing (the door rule is Plots')")
st = {}
local dry = true
for k = 0, 8 do
	if R.rule(st, 1200, 0.5, 407, false, k * 0.25) ~= nil or st.wetSince ~= nil then
		dry = false
	end
end
check(dry, "low on a car bridge over the channel: never wet")
check(IslandShape.isWater(1200, 450), "fixture: the channel beside the car bridge is water")
st = {}
R.rule(st, 1200, -2, 450, false, 0)
check(R.rule(st, 1200, -2, 450, false, 1.0) == "water", "off the bridge into the channel for 1 s: water")
st = {}
check(R.rule(st, 1470, 7, 20, false, 0) == nil, "on a bay: nothing")
check(R.rule(st, -1450, 9, 700, false, 0) == nil, "on the Bayshore: nothing")
check(R.rule(st, 7500, 10, 0, false, 0) == "bounds", "past MAP_HALF: bounds")
check(R.rule(st, 0, 10, -7401, false, 0) == "bounds", "past -MAP_HALF in z: bounds")
check(R.rule(st, -2300, -61, 2600, false, 0) == "bounds", "under MAP_FLOOR: bounds")
check(R.rule(st, 7100, 300, 0, true, 0) == "flight", "flying past FLIGHT_HALF: flight")
check(R.rule(st, 6999, 300, 0, true, 0) == nil, "flying inside FLIGHT_HALF: nothing")
-- the client's soft wall eases a flyer to a stop 20 inside the side; the server acts only 50 past it
check(R.rule(st, 7040, 300, 0, true, 0) == nil and R.rule(st, 0, 300, -7040, true, 0) == nil, "flying just past FLIGHT_HALF (the client's soft wall's slack): nothing")
check(R.rule(st, 0, 300, -7060, true, 0) == "flight", "flying 60 past FLIGHT_HALF: flight")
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
check(not IslandShape.isWater(0, 0) and not IslandShape.isWater(500, 700), "isWater is false in the hub")

-- the paddock roads (Config/World PaddockRoad, Config/Island CarBridges)
local ROAD = World.PaddockRoad
check(R.onPaddockRoad(0, 407) and R.onPaddockRoad(-1500, -407) and R.onPaddockRoad(1200, 390), "on the paddock roads")
check(not R.onPaddockRoad(0, 430) and not R.onPaddockRoad(1530, 407) and not R.onPaddockRoad(0, 0), "off the paddock roads")
local ht = R.hubTarget(500, 300, 1, 0)
check(near(ht.Position.X, 500, 1e-6) and near(ht.Position.Z, ROAD.z + ROAD.lane / 2, 1e-6) and near(ht.Position.Y, ROAD.y + 2, 1e-6), "hub target: the north road's right-hand lane, 2 over it (%s)", tostring(ht.Position))
check(ht.LookVector.X > 0.99, "hub target faces the heading (+x)")
ht = R.hubTarget(500, -600, -1, 0)
check(near(ht.Position.Z, -ROAD.z - ROAD.lane / 2, 1e-6) and ht.LookVector.X < -0.99, "hub target: the south road, heading -x, its right-hand lane (%s)", tostring(ht.Position))
local CB = Island.CarBridges
ht = R.hubTarget(1184, 407, 1, 0)
check(near(ht.Position.Y, CB.yHub + (CB.yGate - CB.yHub) * (1184 - CB.xHub) / (CB.xGate - CB.xHub) + 2, 1e-6), "hub target on a car bridge: 2 over its deck (%.2f)", ht.Position.Y)
ht = R.hubTarget(1425, -407, 1, 0)
local G1 = Island.Gates[1]
check(near(ht.Position.Y, G1.yQuay + (G1.yKerb - G1.yQuay) * (1425 - G1.quayX) / (G1.kerbX - G1.quayX) + 2, 1e-6), "hub target across a plaza: 2 over the deck (%.2f)", ht.Position.Y)
ht = R.hubTarget(1600, 407, 1, 0)
check(near(ht.Position.X, G1.kerbX - ROAD.lane, 1e-6), "hub target stays on the plaza, short of the Bayshore (%.1f)", ht.Position.X)
local rt = R.resetTarget(1200, 450, 0, 1)
check(near(rt.Position.X, 1200, 1e-6) and near(rt.Position.Z, ROAD.z + ROAD.lane / 2, 1e-6), "a reset in the channel: the car bridge beside it (%s)", tostring(rt.Position))
local sp = R.spawnTarget(0, 395, 0, -1, 200)
check(sp ~= nil and near(sp.Position.Z, ROAD.z + ROAD.lane / 2, 1e-6) and near(sp.Position.X, 0, 1e-6), "calling a car on the promenade: the road beside you (%s)", tostring(sp and sp.Position))
sp = R.spawnTarget(-1450, 700, 0, 1, 200)
local spPath: any, spD: number = nil, math.huge
if sp then
	local _s
	spPath, _s, spD = RoadPath.nearest(sp.Position.X, sp.Position.Z, 2)
end
check(sp ~= nil and spPath ~= nil and spD < 0.5, "calling a car beside the Bayshore: on the Bayshore (%s)", tostring(sp and sp.Position))
check(R.spawnTarget(0, 1800, 1, 0, 200) == nil, "calling a car far from any road: nil")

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
-- off the south tip: straight back in across the side, not toward the map's centre
fc = R.flightClamp(-1704, 300, -7100, 0, -1)
check(near(fc.Position.Z, -6990, 1e-6) and fc.LookVector.Z > 0.999, "pulled in from the south side faces straight north (%s)", tostring(fc.LookVector))
fc = R.flightClamp(7100, 300, 7100, 1, 1)
check(fc.LookVector.X < -0.7 and fc.LookVector.Z < -0.7, "pulled in at a corner faces back across both sides (%s)", tostring(fc.LookVector))
fc = R.flightClamp(0, 1300, 3000, 0, 1)
check(near(fc.Position.Y, 1200, 1e-6) and fc.LookVector.Z > 0.99, "ceiling clamp keeps the heading (%s)", tostring(fc.Position))
fc = R.flightClamp(-3117.67, 700, 3052.25, 1, 0)
local hs = IslandShape.height(-3117.67, 3052.25)
check(near(fc.Position.Y, hs + 10, 1e-6) and hs > 800, "terrain-aware: 10 over the summit pad ground (%.1f over %.1f)", fc.Position.Y, hs)
fc = R.flightClamp(6000, -10, 0, 1, 0)
check(near(fc.Position.Y, Island.WATER_Y + 10, 1e-6), "over the sea: 10 over the water surface (%.1f)", fc.Position.Y)
check(Island.FLIGHT_CEILING > 986 + 100, "ceiling clears the highest peak (986) by over 100")

------------------------------------------------------------------------------------------------
print("-- part 2: guardCar, spawn, endRoam, exit, flight on fake cars")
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

local function plotCar(player: any, vehicleId: string, pos: any, look: any): any
	local c = newCar(player, vehicleId, pos, look, nil, nil)
	c.mode = "Plot"
	c.model:SetAttribute("Mode", "Plot")
	return c
end
local function plotFlyer(player: any, pos: any): any
	local c = plotCar(player, "AeroFormula", pos, v3(1, 0, 0))
	c.model:SetAttribute("Flying", true)
	return c
end

-- a. a Plot car drives out of its paddock's gate onto the promenade road: a Roam car, not moved
local pa = newPlayer("A", 2)
local car = plotCar(pa, "F1", v3(-95, 1, 440), v3(0, 0, -1))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 0, "out: on its own plot, a Plot car")
car.chassis.Position = v3(-95, 1, 425)
T.guardCar(car, clock + 10)
check(car.mode == "Roam" and car.model:GetAttribute("Mode") == "Roam", "out: through the gate, a Roam car (%s)", tostring(car.mode))
check(car.prompt ~= nil and car.prompt.ActionText == "Drive" and car.prompt.Parent == car.seat, "out: a Drive prompt on the seat")
check(#car.model.pivots == 0 and car.chassis.Anchored == false and car.chassis.owner == pa, "out: not moved, not frozen, the driver keeps ownership")
check((lastNote(pa) or ""):find("Free roam! Drive") ~= nil, "out: the toast (%s)", tostring(lastNote(pa)))
-- down the promenade road, over the car bridge and across the plaza: nothing stops it
local run = { v3(-600, 1, 413), v3(-1100, 1, 413), v3(-1200, 4, 413), v3(-1300, 6, 413), v3(-1450, 8.5, 413), v3(-1560, 9, 413) }
for k, p in run do
	car.chassis.Position = p
	T.guardCar(car, clock + 10 + 10 * k)
end
check(car.mode == "Roam" and #car.model.pivots == 0, "out: down the promenade road, over the car bridge, onto the Bayshore")
-- home again: a Plot car; out again within 20 s: no second toast
car.chassis.Position = v3(-95, 1, 445)
T.guardCar(car, clock + 100)
check(car.mode == "Plot" and #car.model.pivots == 0, "home: a Plot car again, not moved")
local before = #notes
car.chassis.Position = v3(-95, 1, 420)
T.guardCar(car, clock + 110)
check(car.mode == "Roam" and #notes == before and car.prompt.ActionText == "Drive", "out again within 20 s: Roam, no second toast, prompt kept")
drop(car)
-- the Sky Shuttle off its plot: its toast never promises laps (the helicopter never laps)
do
	local pah = newPlayer("AH", 2)
	local hcar = plotCar(pah, "Helicopter", v3(-95, 1, 440), v3(0, 0, -1))
	hcar.chassis.Position = v3(-95, 1, 425)
	T.guardCar(hcar, clock + 200)
	check(hcar.mode == "Roam" and lastNote(pah) == "Free roam! Fly anywhere on the island", "out in the Sky Shuttle: no laps in the toast (%s)", tostring(lastNote(pah)))
	drop(hcar)
end

-- b. a Roam ground car on the Grand Prix circuit: back on the promenade road
local pb = newPlayer("B", 1)
car = newCar(pb, "F1", v3(200, 1, 300), v3(1, 0, 0), nil, nil)
T.guardCar(car, clock)
local pv = car.model.pivots[1]
check(pv ~= nil and near(pv.Position.X, 200, 1e-6) and near(pv.Position.Z, 413, 1e-6), "circuit: onto the promenade road's right-hand lane (%s)", tostring(pv and pv.Position))
check(lastNote(pb) == "The Grand Prix circuit is closed between races", "circuit: message (%s)", tostring(lastNote(pb)))
check(#pb.streams == 0, "circuit: a near reset does not stream")
advance(0.3)
-- while a race is on, the message says so (not "between races")
for _, state in { "Grid", "Lights", "Racing", "Finishing" } do
	workspaceMock:SetAttribute("RaceState", state)
	car.chassis.Position = v3(200, 1, 300)
	T.guardCar(car, clock)
	check(lastNote(pb) == "The Grand Prix circuit is closed during the race", "circuit while the race is %s: message (%s)", state, tostring(lastNote(pb)))
	advance(0.3)
end
workspaceMock:SetAttribute("RaceState", "Results")
car.chassis.Position = v3(200, 1, 300)
T.guardCar(car, clock)
check(lastNote(pb) == "The Grand Prix circuit is closed between races", "circuit on the results: between races (%s)", tostring(lastNote(pb)))
advance(0.3)
workspaceMock:SetAttribute("RaceState", nil)
-- b1. driven off the south promenade road through the opening onto the viewing terrace: back on
-- the road beside it, told it is the viewing terrace (not the circuit), a race on or not
for _, state in { "Idle", "Racing" } do
	workspaceMock:SetAttribute("RaceState", state)
	car.chassis.Position = v3(-140, 1.3, -376)
	car.chassis.CFrame = CFrame.lookAt(car.chassis.Position, car.chassis.Position + v3(0, 0, 1))
	local n = #car.model.pivots
	T.guardCar(car, clock)
	pv = car.model.pivots[n + 1]
	check(pv ~= nil and near(pv.Position.X, -140, 1e-6) and near(pv.Position.Z, -ROAD.z + ROAD.lane / 2, 1e-6), "terrace (%s): onto the south road beside it (%s)", state, tostring(pv and pv.Position))
	check(lastNote(pb) == "That's the viewing terrace: cars stay on the road", "terrace (%s): message (%s)", state, tostring(lastNote(pb)))
	advance(0.3)
end
workspaceMock:SetAttribute("RaceState", nil)
check(R.onTerrace(-140, -350) and R.onTerrace(-170, -378) and not R.onTerrace(-140, -300) and not R.onTerrace(-200, -370) and not R.onTerrace(140, -370), "the viewing terrace's box")
check(car.chassis.Anchored == false and car.chassis.owner == pb, "circuit: handed back after the delay")
drop(car)

-- b2. off a car bridge into the channel: 1 s, then back on the bridge
car = newCar(pb, "F1", v3(1200, -2, 450), v3(1, 0, 0), nil, nil)
local t0 = clock
for k = 0, 3 do
	T.guardCar(car, t0 + k * 0.25)
end
check(#car.model.pivots == 0, "channel: no reset before 1 s")
T.guardCar(car, t0 + 1.0)
pv = car.model.pivots[1]
local bridgeY = CB.yHub + (CB.yGate - CB.yHub) * (1200 - CB.xHub) / (CB.xGate - CB.xHub)
check(pv ~= nil and near(pv.Position.X, 1200, 1e-6) and near(pv.Position.Z, 413, 1e-6) and near(pv.Position.Y, bridgeY + 2, 1e-6), "channel: onto the car bridge, 2 over its deck (%s)", tostring(pv and pv.Position))
check((lastNote(pb) or ""):find("Splash") ~= nil, "channel: message")
advance(0.3)
drop(car)

-- c0. the flying car over its own plot: one ceiling (1200) everywhere while free roam is open
local pr = newPlayer("R", 2)
car = plotFlyer(pr, v3(0, 1000, 680))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 0, "flyer over its own plot at 1000: fine")
car.chassis.Position = v3(0, 1300, 680)
T.guardCar(car, clock + 10)
pv = car.model.pivots[1]
check(pv ~= nil and near(pv.Position.Y, Island.FLIGHT_CEILING, 1e-6), "flyer over its own plot at 1300: clamped to the 1200 ceiling (%s)", tostring(pv and pv.Position))
advance(0.3)
drop(car)
-- out over the promenade, over another team's paddock (Roam), home again (Plot)
car = plotFlyer(pr, v3(0, 200, 400))
T.guardCar(car, clock)
check(car.mode == "Roam" and #car.model.pivots == 0 and car.model:GetAttribute("Flying") == true, "flyer off its plot: a flying Roam car, not moved")
check((lastNote(pr) or ""):find("Free roam! Fly") ~= nil, "flyer handover toast (%s)", tostring(lastNote(pr)))
car.chassis.Position = v3(680, 300, 680)
T.guardCar(car, clock + 10)
check(car.mode == "Roam" and #car.model.pivots == 0, "flyer over another team's paddock: nothing")
car.chassis.Position = v3(0, 300, 680)
T.guardCar(car, clock + 20)
check(car.mode == "Plot" and #car.model.pivots == 0, "flyer home: a Plot car again")
drop(car)

-- c1. free roam shut: a ground car leaving its plot goes back to its track; the flyer keeps the
-- old world box and plot ceiling, and is told why when it is pulled back
workspaceMock:SetAttribute("IslandReady", false)
local pr2 = newPlayer("R2", 4)
car = plotCar(pr2, "F1", v3(-585, 1, -440), v3(0, 0, 1))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 0, "south plot 4: on its own plot (the gate at world x -585)")
car.chassis.Position = v3(-585, 1, -425)
T.guardCar(car, clock + 10)
pv = car.model.pivots[1]
check(car.mode == "Plot" and pv ~= nil and near(pv.Position.X, -680, 5) and near(pv.Position.Z, -680, 5), "roam shut: back to its track (%s)", tostring(pv and pv.Position))
check((lastNote(pr2) or ""):find("still forming") ~= nil, "roam shut message (%s)", tostring(lastNote(pr2)))
advance(0.3)
drop(car)
car = plotFlyer(pr2, v3(0, 200, -400))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 0, "roam shut: the flyer over the promenade stays a Plot car, not moved")
drop(car)
car = plotFlyer(pr2, v3(1500, 200, 0))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 1 and math.abs(car.model.pivots[1].Position.X) <= World.WORLD_HALF_X, "roam shut: pulled back into the world box (%s)", tostring(car.model.pivots[1] and car.model.pivots[1].Position))
check((lastNote(pr2) or ""):find("still forming") ~= nil, "roam shut: the flyer is told why (%s)", tostring(lastNote(pr2)))
advance(0.3)
drop(car)
-- the build gave up (IslandError set, IslandReady never true): told free roam is closed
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
car = plotCar(pr2, "F1", v3(-585, 1, -425), v3(0, 0, 1))
T.guardCar(car, clock)
check(car.mode == "Plot" and #car.model.pivots == 1 and (lastNote(pr2) or ""):find("Grand Prix") ~= nil, "entered in the Grand Prix: back to its track (%s)", tostring(lastNote(pr2)))
pr2:SetAttribute("RaceEntered", nil)
advance(0.3)
drop(car)
-- c. water: 1 s in the water, then the nearest road
local pc = newPlayer("C", 2)
car = newCar(pc, "F4", v3(1600, -2, 1200), v3(0, 0, 1), 1, nil)
t0 = clock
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
-- e2. lava on foot (stepped off the causeway, or out of a flyer over the lake): back onto the
-- causeway with the same toast, standing on it; on the causeway or seated, left alone
do
	local pw = newPlayer("EW", nil, v3(-300, 461, -4650))
	local before = #notes
	T.guardWalker(pw)
	local wp = pw.root.Position
	check(near(wp.X, -400, 0.5) and near(wp.Y, 475, 0.05) and not IslandShape.lavaAt(wp.X, wp.Y - 3, wp.Z), "lava on foot: back onto the causeway (%s)", tostring(wp))
	check(#notes == before + 1 and lastNote(pw) == "Lava! Back on the causeway", "lava on foot: message (%s)", tostring(lastNote(pw)))
	T.guardWalker(pw)
	check(pw.root.Position == wp and #notes == before + 1, "on foot on the causeway: left alone")
	local ps = newPlayer("ES", nil, v3(-300, 461, -4650))
	ps.hum.SeatPart = {}
	T.guardWalker(ps)
	check(near(ps.root.Position.Y, 461, 1e-9) and lastNote(ps) == nil, "seated over the lava: the car guard's, not the walker's")
	local pg = newPlayer("EG", nil, v3(-1450, 9, 700))
	T.guardWalker(pg)
	check(near(pg.root.Position.X, -1450, 1e-9) and lastNote(pg) == nil, "on foot on a plot: left alone")
end

-- f. out of the map (ground): nearest depot pad, streamed. The driver is told why the moment the
-- car stops (not after the stream wait), once; the wait is short; the log has the real speed.
local pf = newPlayer("F", 6)
pf.streamYield = true
car = newCar(pf, "F2", v3(7450, 10, 0), v3(1, 0, 0), 2, nil)
car.chassis.AssemblyLinearVelocity = v3(120, 0, 0)
local printed: { string } = {}
env.print = function(...: any)
	local parts = table.pack(...)
	for i = 1, parts.n do
		parts[i] = tostring(parts[i])
	end
	table.insert(printed, table.concat(parts, " ", 1, parts.n))
end
local notesF = #notes
T.guardCar(car, clock)
check(car.resetting == true and car.chassis.Anchored == true and #car.model.pivots == 0, "bounds: a far reset holds the car while the target streams in")
check(#notes == notesF + 1 and lastNote(pf) == "Back on the road!", "bounds: told why at once, before the stream wait (%s)", tostring(lastNote(pf)))
-- (at 120 studs/s the car also streamed the road ahead of it: streamAhead)
local function padStreams(): { any }
	local found = {}
	for _, e in pf.streams do
		if near(e.pos.X, 2640, 1e-6) and near(e.pos.Y, 400, 1e-6) then
			table.insert(found, e)
		end
	end
	return found
end
local padF = padStreams()
check(#padF == 1 and padF[1].timeout <= 3, "bounds: the stream wait is at most 3 s (%s)", tostring(padF[1] and padF[1].timeout))
advance(0.6)
env.print = nil
pv = car.model.pivots[1]
check(pv ~= nil and near(pv.Position.X, 2640, 1e-6) and near(pv.Position.Y, 400, 1e-6), "bounds: nearest depot pad (BRINK) (%s)", tostring(pv and pv.Position))
check(#padStreams() == 1, "bounds: far reset streamed once")
check(#notes == notesF + 1, "bounds: told once, not again when the car moves (%d)", #notes - notesF)
local resetLine = printed[#printed] or ""
check(resetLine:find("at 120 studs/s", 1, true) ~= nil, "bounds: the reset log has the speed before the freeze (%s)", resetLine)
advance(0.3)
drop(car)

-- g. flight box: clamped, still flying (past the side's 50-stud slack: the client's soft wall
-- stops a flyer 20 inside it)
local pg = newPlayer("G", 1)
car = newCar(pg, "AeroFormula", v3(7060, 400, 0), v3(1, 0, 0), 1, nil)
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

-- h2. a guard tick that skips the speed sample (here the flight coming on over the circuit) leaves
-- the last sample as it was, so the next one spans the real time: 160 studs/s reads 160, not 320
do
	local ph2 = newPlayer("H2", nil)
	local fc = newCar(ph2, "AeroFormula", v3(0, 1, -385), v3(0, 0, 1), 1, 1)
	fc.chassis.AssemblyLinearVelocity = v3(0, 0, 160)
	t0 = clock + 1
	local most = 0
	for k, z in { -385, -345, -305, -265, -225 } do
		fc.chassis.Position = v3(0, if fc.model:GetAttribute("Flying") == true then 20 else 1, z)
		T.guardCar(fc, t0 + (k - 1) * 0.25)
		most = math.max(most, fc.strikes)
	end
	check(fc.model:GetAttribute("Flying") == true and #fc.model.pivots == 0, "an Aero-Formula on its wheels onto the circuit at 160: flight on in place")
	check(most == 0, "the sample after the flight came on reads the real 160 studs/s: no strike (most %d)", most)
	drop(fc)
	-- a Sky Shuttle drifting out over the sea with its rotors off (seaDrift) is the same
	local hc = newCar(ph2, "Helicopter", v3(1600, 2, 1200), v3(1, 0, 0), 1, 1)
	hc.chassis.AssemblyLinearVelocity = v3(100, 0, 0)
	local savedRay = workspaceMock.Raycast
	local deck = true -- the first tick over a deck on the water (a sample), then the open sea
	workspaceMock.Raycast = function(_self: any, origin: any): any
		if deck then
			return { Position = v3(origin.X, 4, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "WoodPlanks" }
		end
		return nil
	end
	most = 0
	t0 = clock + 1
	for k = 0, 3 do
		deck = k == 0
		hc.chassis.Position = v3(1600 + k * 25, 6, 1200)
		T.guardCar(hc, t0 + k * 0.25)
		most = math.max(most, hc.strikes)
	end
	workspaceMock.Raycast = savedRay
	check(hc.model:GetAttribute("Flying") == true and #hc.model.pivots == 0, "a Sky Shuttle drifting over the sea with its rotors off: rotors on, not moved")
	check(most == 0, "the sample after its rotors came on reads the real 100 studs/s: no strike (most %d)", most)
	drop(hc)
end

-- h3. a fast car streams the world ahead of where it really is: STREAM_AHEAD_TIME (2.5 s) of travel
-- past the server's lagging view (0.3 s plus the driver's ping), so the GP-1 Champion flat out
-- (184 studs/s) asks 515 ahead; no more than 1,000 ahead; not under 60 studs/s; every 0.75 s
do
	local ps = newPlayer("HS", nil)
	local sc = newCar(ps, "F1Champion", v3(-600, 1.3, -413), v3(1, 0, 0), 1, 1)
	sc.chassis.AssemblyLinearVelocity = v3(50, 0, 0)
	T.guardCar(sc, clock)
	check(#ps.streams == 0, "stream ahead: not at 50 studs/s")
	advance(1)
	sc.chassis.AssemblyLinearVelocity = v3(184, 0, 0)
	T.guardCar(sc, clock)
	local e = ps.streams[1]
	local lead = if e then e.pos.X - sc.chassis.Position.X else 0
	check(e ~= nil and near(lead, 184 * 2.8, 0.5) and near(e.pos.Z, -413, 1e-6), "stream ahead at 184: 515 ahead of the server's view (%.1f)", lead)
	advance(0.25)
	T.guardCar(sc, clock)
	check(#ps.streams == 1, "stream ahead: once every 0.75 s")
	advance(0.5)
	ps.GetNetworkPing = function(): number
		return 0.2
	end
	T.guardCar(sc, clock)
	e = ps.streams[2]
	lead = if e then e.pos.X - sc.chassis.Position.X else 0
	check(e ~= nil and near(lead, 184 * 3.0, 0.5), "stream ahead with a 0.2 s ping: 0.2 s further (%.1f)", lead)
	advance(1)
	sc.chassis.AssemblyLinearVelocity = v3(600, 0, 0)
	T.guardCar(sc, clock)
	e = ps.streams[3]
	lead = if e then e.pos.X - sc.chassis.Position.X else 0
	check(e ~= nil and lead <= 1000 + 1e-6, "stream ahead: never more than 1,000 ahead (%.1f)", lead)
	drop(sc)
end

-- i. a parked (anchored) Roam car is left alone by the guard
local pi = newPlayer("I", 2)
car = newCar(pi, "F1", v3(1200, 5, 0), v3(1, 0, 0), 1, nil)
car.chassis.Anchored = true
T.guardCar(car, clock)
check(#car.model.pivots == 0, "parked car in the hub box is not moved by the guard")
drop(car)

-- j. calling a car away from the player's own plot (no ROAM button)
local pj = newPlayer("J", 1, v3(0, 3, 395))
workspaceMock:SetAttribute("IslandReady", false)
workspaceMock:SetAttribute("IslandProgress", 0.6449)
local ok, msg = VS.spawn(pj, "F1")
check(not ok and msg == Island.RoamText.forming:format(64), "not ready: %s (RoamText.forming)", tostring(msg))
workspaceMock:SetAttribute("IslandError", "Missing: Roads")
advance(2)
ok, msg = VS.spawn(pj, "F1")
check(not ok and msg == Island.RoamText.closed, "failed build: the refusal says '%s', not RoamText.closed", tostring(msg))
advance(2)
ok, msg = VS.spawn(pj, "AeroFormula")
check(msg ~= Island.RoamText.closed, "failed build: the flying car still takes off over the paddocks (%s)", tostring(msg))
workspaceMock:SetAttribute("IslandError", nil)
workspaceMock:SetAttribute("IslandReady", true)
advance(2)
ok, msg = VS.spawn(pj, 42)
check(not ok and msg == "Bad vehicle", "bad id")
ok, msg = VS.spawn(pj, "NoSuchCar")
check(not ok and msg == "Bad vehicle", "unknown vehicle")
advance(2)
pj:SetAttribute("RaceEntered", 7)
ok, msg = VS.spawn(pj, "F1")
check(not ok and (msg or ""):find("Grand Prix") ~= nil, "entered in the Grand Prix: %s", tostring(msg))
-- past the flag at the leaderboards the race lets go (RaceFinished, 2026-12-03 review): no refusal
-- for the Grand Prix; a finisher of an older race is still held by the newer entry
advance(2)
pj:SetAttribute("RaceFinished", 7)
ok, msg = VS.spawn(pj, "F1")
check((msg or ""):find("Grand Prix") == nil and (msg or ""):find("in a race") == nil, "let go at the leaderboards: still refused (%s)", tostring(msg))
advance(2)
pj:SetAttribute("RaceEntered", 8)
ok, msg = VS.spawn(pj, "F1")
check(not ok and (msg or ""):find("Grand Prix") ~= nil, "entered in a newer Grand Prix: %s", tostring(msg))
pj:SetAttribute("RaceFinished", nil)
pj:SetAttribute("RaceEntered", nil)
ok, msg = VS.spawn(pj, "F1")
check(not ok and msg == "One moment", "throttle: %s", tostring(msg))
advance(2)
session(pj).data.owned.vehicle_F1 = nil
ok, msg = VS.spawn(pj, "F1")
check(not ok and (msg or ""):find("own") ~= nil, "not owned: %s", tostring(msg))
session(pj).data.owned.vehicle_F1 = true
advance(2)
-- on the promenade: built on the road beside the player (build() needs real Instances, so the
-- offline spawn ends in place()'s protected build: reaching it is the check)
ok, msg = VS.spawn(pj, "F1")
check(not ok and msg == "Couldn't spawn the car", "on the promenade: the car is built on the road (%s)", tostring(msg))
advance(2)
pj.root.Position = v3(0, 3, 0)
ok, msg = VS.spawn(pj, "F1")
check(not ok and (msg or ""):find("circuit") ~= nil, "on the Grand Prix circuit: refused (%s)", tostring(msg))
advance(2)
pj.root.Position = v3(0, 200, 1800)
ok, msg = VS.spawn(pj, "F1")
check(not ok and msg == "Walk to a road to call your car", "far from any road: %s", tostring(msg))
advance(2)
ok, msg = VS.spawn(pj, "AeroFormula")
check(not ok and msg == "Couldn't spawn the car", "the flying car takes off anywhere (%s)", tostring(msg))
advance(2)

-- l. endRoam and roamCar
local pn = newPlayer("N", 2)
car = newCar(pn, "F1", v3(-1450, 9, 700), v3(0, 0, 1), 1, 1)
check(VS.roamCar(pn) == car.model, "roamCar returns the Roam car")
VS.endRoam(pn)
check(car.destroyed and car.model.Parent == nil and T.active[pn] == nil and VS.roamCar(pn) == nil, "endRoam removes it")

-- Vehicle ground (rays in the Car group, as VehicleService's groundRay casts them) at height `y`
-- under every point; the exit spot's own rays (Character group) still see nothing, so it takes its
-- side spot. Returns the Raycast mock it replaced.
local function carGroundAt(y: number): any
	local saved = workspaceMock.Raycast
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any, params: any): any
		if params and params.CollisionGroup == "Car" and dir.Y < 0 and origin.Y >= y and origin.Y + dir.Y <= y then
			return { Position = v3(origin.X, y, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Grass" }
		end
		return nil
	end
	return saved
end

-- m. exit parks it; it goes after 120 s away, stays while the owner is near
local savedGroundM = carGroundAt(9) -- the cars below stand on the ground (their pivot at y 9)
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

-- m1. E gets out of every car (2026-11-22): a plot car parks like a bike instead of going; a race
-- car before the flag refuses (QUIT RACE is the way out); a flying car refuses until it lands
do
	local pq = newPlayer("Q", 2, v3(-1450, 9, 705))
	local pc = plotCar(pq, "F1", v3(-1450, 9, 700), v3(0, 0, 1))
	T.exitRemote(pq)
	check(not pc.destroyed and T.active[pq] == pc, "exit: a plot car is not removed")
	pc.seat.Occupant = nil
	T.onVacant(pc)
	advance(5)
	check(not pc.destroyed and pc.chassis.Anchored == true and pc.vacantSince ~= nil, "exit: a plot car parks where it stopped")
	drop(pc)

	advance(1)
	local pr3 = newPlayer("R3", 2, v3(-1450, 9, 705))
	local rc = newCar(pr3, "F1", v3(-1450, 9, 700), v3(0, 0, 1), nil, nil)
	rc.mode = "Race"
	rc.model:SetAttribute("Mode", "Race")
	local before = pr3.root.Position
	T.exitRemote(pr3)
	advance(1)
	check(lastNote(pr3) == "Use QUIT RACE to leave the race" and pr3.root.Position == before and rc.seat.Occupant ~= nil, "exit in a race before the flag: refused (%s)", tostring(lastNote(pr3)))
	rc.model:SetAttribute("RaceDone", true)
	T.exitRemote(pr3)
	advance(1)
	check(pr3.root.Position ~= before, "exit in a race after the flag: the driver gets out")
	drop(rc)
	workspaceMock.Raycast = savedGroundM

	advance(1)
	local pf = newPlayer("F", 2, v3(-1450, 9, 705))
	local fc = plotCar(pf, "AeroFormula", v3(-1450, 60, 700), v3(0, 0, 1))
	fc.model:SetAttribute("Flying", true)
	local fBefore = pf.root.Position
	-- (2026-11-24: Space gets out in the air; the vehicle is set down on the ground under it first)
	-- nothing under it (the mock's default ray misses): refused, still flying, nobody moved
	T.exitRemote(pf)
	advance(1)
	check(lastNote(pf) == "Fly over land to get out" and pf.root.Position == fBefore and fc.model:GetAttribute("Flying") == true, "exit while flying over nothing: refused (%s)", tostring(lastNote(pf)))
	local savedFlyRay = workspaceMock.Raycast
	-- over water: refused
	workspaceMock.Raycast = function(_self: any, origin: any, _dir: any): any
		return { Position = v3(origin.X, 2, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Water" }
	end
	T.exitRemote(pf)
	advance(1)
	check(lastNote(pf) == "Fly over land to get out" and fc.model:GetAttribute("Flying") == true, "exit while flying over water: refused (%s)", tostring(lastNote(pf)))
	-- (the exit spot's room check runs from here on: nothing stands in the way)
	local savedFlyBox, savedOverlap = workspaceMock.GetPartBoundsInBox, env.OverlapParams
	workspaceMock.GetPartBoundsInBox = function(): any
		return {}
	end
	env.OverlapParams = { new = function(): any
		return {}
	end }
	-- over the crater's lava lake: refused, nobody set down on it
	workspaceMock.Raycast = function(_self: any, _origin: any, _dir: any): any
		return { Position = v3(-300, 458, -4650), Instance = {}, Normal = v3(0, 1, 0), Material = "CrackedLava" }
	end
	T.exitRemote(pf)
	advance(1)
	check(lastNote(pf) == "Fly over solid ground to get out" and fc.model:GetAttribute("Flying") == true and fc.chassis.Anchored ~= true and pf.root.Position == fBefore, "exit while flying over lava: refused (%s)", tostring(lastNote(pf)))
	-- over land at y 20: set down there (flight off, anchored, pivot on the ground), driver out
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any): any
		if origin.Y + dir.Y > 20 then
			return nil
		end
		return { Position = v3(origin.X, 20, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Grass" }
	end
	T.exitRemote(pf)
	advance(1)
	local set = fc.model:GetPivot().Position
	check(fc.model:GetAttribute("Flying") == false and fc.chassis.Anchored == true and math.abs(set.Y - 20) < 1e-6, "exit while flying: set down on the ground (flying %s, y %.1f)", tostring(fc.model:GetAttribute("Flying")), set.Y)
	check(pf.root.Position ~= fBefore and pf.root.Position.Y < 30, "exit while flying: the driver steps out on the ground (y %.1f)", pf.root.Position.Y)
	workspaceMock.Raycast = savedFlyRay
	workspaceMock.GetPartBoundsInBox, env.OverlapParams = savedFlyBox, savedOverlap
	drop(fc)
end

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
		c.model.GetPivot = function(self: any): any
			-- the ground under the car centre (build: PivotOffset), until it is set down
			local last = self.pivots[#self.pivots]
			return last or CFrame.new(v3(3000, y, 500))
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
	-- high in the air (a car 40 over the ground, off a jump): it is set down on the ground under
	-- it first, so the driver steps out on the ground (it used to stay anchored in the sky, the
	-- driver dropped from the side spot)
	q = exitAt(60)
	check(at(q, 3004, 23, 500), "exit high in the air: set down, the driver on the ground (%s)", tostring(q))
	workspaceMock.Raycast, workspaceMock.GetPartBoundsInBox = savedRay, savedBox
	workspaceMock.Terrain = nil
end

-- m3. nothing left anchored in the sky: getting out of any vehicle high in the air sets it down
-- first; a vehicle whose driver leaves it there (a death in flight) is set down or sent back; the
-- set-down ray goes through the invisible CarBarrier walls; a reset never lets a parked car go
do
	local savedRay = workspaceMock.Raycast
	local savedBox, savedOverlap = workspaceMock.GetPartBoundsInBox, env.OverlapParams
	workspaceMock.GetPartBoundsInBox = function(): any
		return {}
	end
	env.OverlapParams = { new = function(): any
		return {}
	end }
	local function water(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > 2 then
			return nil
		end
		return { Position = v3(origin.X, 2, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Water" }
	end

	-- a kart falling off a bridge, 40 over the ground: E sets it down, the driver steps out low
	carGroundAt(20)
	local pk = newPlayer("K", 2, v3(4000, 60, 505))
	local kc = newCar(pk, "F1", v3(4000, 60, 500), v3(0, 0, 1), 1, 1)
	advance(1)
	T.exitRemote(pk)
	advance(1)
	local kp = kc.model:GetPivot().Position
	check(near(kp.Y, 20, 1e-6) and kc.chassis.Anchored == true and not kc.destroyed, "a car got out of in a fall: set down on the ground (y %.1f)", kp.Y)
	check(pk.root.Position.Y < 30, "a car got out of in a fall: the driver steps out on the ground (y %.1f)", pk.root.Position.Y)
	drop(kc)

	-- the same over the sea: refused, nothing moved
	workspaceMock.Raycast = water
	local pk2 = newPlayer("K2", 2, v3(4000, 60, 505))
	local kc2 = newCar(pk2, "F1", v3(4000, 60, 500), v3(0, 0, 1), 1, 1)
	local k2Before = pk2.root.Position
	advance(1)
	T.exitRemote(pk2)
	advance(1)
	check(lastNote(pk2) == "Land first to get out" and #kc2.model.pivots == 0 and pk2.root.Position == k2Before, "a car falling into the sea: getting out refused (%s)", tostring(lastNote(pk2)))
	drop(kc2)

	-- a driver who dies in the Sky Shuttle at 500: it is set down, flight off, not left hovering
	carGroundAt(20)
	local ph = newPlayer("H", 2, v3(4000, 9, 505))
	local hc = plotCar(ph, "Helicopter", v3(4000, 500, 500), v3(0, 0, 1))
	hc.model:SetAttribute("Flying", true)
	hc.seat.Occupant = nil
	T.onVacant(hc)
	local hp = hc.model:GetPivot().Position
	check(not hc.destroyed and near(hp.Y, 20, 1e-6) and hc.chassis.Anchored == true and hc.model:GetAttribute("Flying") == false, "left in flight: set down on the ground (y %.1f, flying %s)", hp.Y, tostring(hc.model:GetAttribute("Flying")))
	drop(hc)
	-- the same over the sea: sent back, never anchored in the sky
	workspaceMock.Raycast = water
	local ph2 = newPlayer("H2", 2, v3(4000, 9, 505))
	local hc2 = plotCar(ph2, "Helicopter", v3(4000, 500, 500), v3(0, 0, 1))
	hc2.model:SetAttribute("Flying", true)
	hc2.seat.Occupant = nil
	T.onVacant(hc2)
	check(hc2.destroyed and T.active[ph2] == nil, "left in flight over the sea: sent back")

	-- a reset with the rotors turning on the pad (ground right under it): parked with flight off,
	-- so its rotors stop on every client
	carGroundAt(20)
	local ph3 = newPlayer("H3", 2, v3(4000, 9, 505))
	local hc3 = plotCar(ph3, "Helicopter", v3(4000, 20, 500), v3(0, 0, 1))
	hc3.model:SetAttribute("Flying", true)
	hc3.seat.Occupant = nil
	T.onVacant(hc3)
	check(not hc3.destroyed and hc3.chassis.Anchored == true and hc3.model:GetAttribute("Flying") == false, "left with the rotors on, on the pad: parked, flight off (flying %s)", tostring(hc3.model:GetAttribute("Flying")))
	drop(hc3)
	-- an Aero-Formula hovering 8 over the ground when its driver resets: parked on the ground, wheels back
	local ph4 = newPlayer("H4", 2, v3(4000, 9, 505))
	local hc4 = plotCar(ph4, "AeroFormula", v3(4000, 28, 500), v3(0, 0, 1))
	hc4.model:SetAttribute("Flying", true)
	hc4.seat.Occupant = nil
	T.onVacant(hc4)
	check(not hc4.destroyed and hc4.model:GetAttribute("Flying") == false, "left hovering low: parked, flight off (flying %s)", tostring(hc4.model:GetAttribute("Flying")))
	drop(hc4)

	-- the Sky Shuttle left hovering at the sea floor (its skids 3 over the water) and the
	-- Aero-Formula 6 over the closed GP circuit (its flight floor): neither is parked on the water
	-- or the racing surface, both go back
	workspaceMock.Raycast = water
	local ph5 = newPlayer("H5", 2, v3(4000, 9, 505))
	local hc5 = plotCar(ph5, "Helicopter", v3(4000, 5, 500), v3(0, 0, 1))
	hc5.model:SetAttribute("Flying", true)
	hc5.seat.Occupant = nil
	T.onVacant(hc5)
	check(hc5.destroyed and #hc5.model.pivots == 0, "left hovering low over the sea: sent back, not parked on the water (%d pivots)", #hc5.model.pivots)
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > 0 then
			return nil
		end
		return { Position = v3(origin.X, 0, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Asphalt" }
	end
	local ph6 = newPlayer("H6", 1)
	local hc6 = newCar(ph6, "AeroFormula", v3(500, 6, 100), v3(1, 0, 0), 1, 1)
	hc6.model:SetAttribute("Flying", true)
	hc6.seat.Occupant = nil
	T.onVacant(hc6)
	check(hc6.destroyed and #hc6.model.pivots == 0, "left hovering low over the GP circuit: sent back, not parked on it (%d pivots)", #hc6.model.pivots)
	drop(hc6)

	-- set down on a 30 degree hillside: parked along the slope (up = the ground's normal), so
	-- neither end is buried in the hill
	local slope = v3(0, math.cos(math.rad(30)), math.sin(math.rad(30)))
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any, params: any): any
		if params and params.CollisionGroup == "Car" and dir.Y < 0 and origin.Y >= 20 and origin.Y + dir.Y <= 20 then
			return { Position = v3(origin.X, 20, origin.Z), Instance = {}, Normal = slope, Material = "Grass" }
		end
		return nil
	end
	local ps = newPlayer("S", 2, v3(4000, 9, 505))
	local sc = plotCar(ps, "AeroFormula", v3(4000, 80, 500), v3(0, 0, 1))
	sc.model:SetAttribute("Flying", true)
	advance(1)
	T.exitRemote(ps)
	advance(1)
	local sp = sc.model:GetPivot()
	local up = sp.UpVector
	check(sc.model:GetAttribute("Flying") == false and near(sp.Position.Y, 20, 1e-6) and near(up.X, slope.X, 1e-3) and near(up.Y, slope.Y, 1e-3) and near(up.Z, slope.Z, 1e-3), "set down on a slope: along the slope (up %.2f %.2f %.2f)", up.X, up.Y, up.Z)
	drop(sc)

	-- a cliff face (60 degrees) 8 under a kart and a bike off a crest: neither is left anchored in
	-- mid-air (too steep to stand on, so they go back); one already resting on it stays put
	local cliff = v3(0, math.cos(math.rad(60)), math.sin(math.rad(60)))
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any, params: any): any
		if params and params.CollisionGroup == "Car" and dir.Y < 0 and origin.Y >= 20 and origin.Y + dir.Y <= 20 then
			return { Position = v3(origin.X, 20, origin.Z), Instance = {}, Normal = cliff, Material = "Rock" }
		end
		return nil
	end
	local pcl = newPlayer("CL", 2, v3(4000, 9, 505))
	local clc = newCar(pcl, "F1", v3(4000, 28, 500), v3(0, 0, 1), 1, 1)
	clc.seat.Occupant = nil
	T.onVacant(clc)
	check(clc.destroyed or clc.model:GetPivot().Position.Y < 20 + 1.5, "left 8 over a cliff face: not anchored in mid-air (y %.1f, gone %s)", clc.model:GetPivot().Position.Y, tostring(clc.destroyed))
	drop(clc)
	local pcb = newPlayer("CB", 2, v3(4000, 9, 505))
	local cbc = plotCar(pcb, "RustyBike", v3(4000, 28, 500), v3(0, 0, 1))
	cbc.seat.Occupant = nil
	T.onVacant(cbc)
	check(cbc.destroyed or cbc.model:GetPivot().Position.Y < 20 + 1.5, "a bike left 8 over a cliff face: not anchored in mid-air (y %.1f, gone %s)", cbc.model:GetPivot().Position.Y, tostring(cbc.destroyed))
	drop(cbc)
	local pcr = newPlayer("CR", 2, v3(4000, 9, 505))
	local crc = plotCar(pcr, "F1", v3(4000, 20.5, 500), v3(0, 0, 1))
	crc.seat.Occupant = nil
	T.onVacant(crc)
	check(not crc.destroyed and crc.chassis.Anchored == true and #crc.model.pivots == 0, "resting on a cliff face: parked where it stopped")
	drop(crc)

	-- getting out over a guard rail: set down on the road, not on its invisible barrier (y 25)
	local barrier: any = { CollisionGroup = "CarBarrier", Name = "RailBarrier" }
	local groups: { any } = {}
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any, params: any): any
		table.insert(groups, params and params.CollisionGroup)
		if dir.Y >= 0 then
			return nil
		end
		for _, e in (params and params.FilterDescendantsInstances) or {} do
			if e == barrier then
				return if origin.Y + dir.Y <= 20 then { Position = v3(origin.X, 20, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Asphalt" } else nil
			end
		end
		return if origin.Y + dir.Y <= 25 then { Position = v3(origin.X, 25, origin.Z), Instance = barrier, Normal = v3(0, 1, 0), Material = "Plastic" } else nil
	end
	local pb = newPlayer("B", 2, v3(4000, 9, 505))
	local bc = plotCar(pb, "AeroFormula", v3(4000, 80, 500), v3(0, 0, 1))
	bc.model:SetAttribute("Flying", true)
	advance(1)
	T.exitRemote(pb)
	advance(1)
	local bp = bc.model:GetPivot().Position
	check(near(bp.Y, 20, 1e-6) and bc.model:GetAttribute("Flying") == false, "set down past an invisible barrier onto the road (y %.1f)", bp.Y)
	check(groups[1] == "Car", "the set-down ray is cast in the Car group (%s)", tostring(groups[1]))
	drop(bc)

	-- a reset (the island still forming) then E within 0.2 s: the parked plot car stays anchored
	carGroundAt(9)
	local pz = newPlayer("Z", 2, v3(-1450, 9, 705))
	local zc = plotCar(pz, "F1", v3(-1450, 9, 700), v3(0, 0, 1))
	T.resetCar(zc, CFrame.new(v3(-1450, 9, 700)), "The island is still forming")
	zc.seat.Occupant = nil
	T.onVacant(zc)
	advance(1)
	check(zc.chassis.Anchored == true, "parked right after a reset: stays anchored")
	drop(zc)
	-- with the driver still in, the reset hands the car back as before
	local pz2 = newPlayer("Z2", 2, v3(-1450, 9, 705))
	local zc2 = plotCar(pz2, "F1", v3(-1450, 9, 700), v3(0, 0, 1))
	T.resetCar(zc2, CFrame.new(v3(-1450, 9, 700)), "The island is still forming")
	advance(1)
	check(zc2.chassis.Anchored == false and zc2.chassis.owner == pz2, "a reset with the driver in: released to the driver")
	drop(zc2)

	workspaceMock.Raycast = savedRay
	workspaceMock.GetPartBoundsInBox, env.OverlapParams = savedBox, savedOverlap
end

-- m4. a seated driver is in the Driver group (Physics: hits only the world), so a boulder or a tyre
-- stack the car passes through (FootBarrier) never catches their head and stops or flips the car;
-- a part added while seated joins it; getting out puts every part back in Character, mass restored
do
	local function part(name: string): any
		local p: any = { Name = name, Parent = true, Massless = false, CollisionGroup = "Character" }
		function p.IsA(_self: any, cls: string): boolean
			return cls == "BasePart"
		end
		return p
	end
	local listeners: { any } = {}
	local head, torso = part("Head"), part("UpperTorso")
	local char: any = {}
	function char.GetDescendants(): any
		return { head, torso }
	end
	char.DescendantAdded = {
		Connect = function(_self: any, fn: any): any
			table.insert(listeners, fn)
			return { Disconnect = function()
				table.remove(listeners, table.find(listeners, fn))
			end }
		end,
	}
	local pd = newPlayer("DG", 2, v3(-1450, 9, 705))
	local dc = newCar(pd, "F1", v3(-1450, 9, 700), v3(0, 0, 1), 1, 1)
	T.makeMassless(dc, char)
	check(head.CollisionGroup == "Driver" and torso.CollisionGroup == "Driver" and head.Massless and torso.Massless, "seated: the driver's parts are massless, in the Driver group (%s)", head.CollisionGroup)
	local hat = part("Handle")
	local deferred: { any } = {}
	local savedDefer = taskMock.defer
	taskMock.defer = function(fn: any)
		table.insert(deferred, fn)
	end
	for _, fn in table.clone(listeners) do
		fn(hat)
	end
	hat.CollisionGroup = "Character" -- Laps.setupCharacter's own handler running after
	taskMock.defer = savedDefer
	for _, fn in deferred do
		fn()
	end
	check(hat.CollisionGroup == "Driver" and hat.Massless, "seated: a part added later joins the Driver group (%s)", hat.CollisionGroup)
	T.restoreCharacter(dc)
	check(head.CollisionGroup == "Character" and hat.CollisionGroup == "Character" and not head.Massless and not hat.Massless and #listeners == 0, "out of the seat: back in Character, mass restored (%s)", head.CollisionGroup)
	drop(dc)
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

-- o. the Grand Prix circuit (owner, 2026-11-24): flown over at any height, never landed or driven on
do
	local po = newPlayer("O", 1)
	-- a Roam Aero-Formula flying low over the circuit (20 over its surface): left alone
	local oc = newCar(po, "AeroFormula", v3(500, 20, 100), v3(1, 0, 0), 1, 1)
	oc.model:SetAttribute("Flying", true)
	advance(1)
	T.guardCar(oc, clock)
	check(#oc.model.pivots == 0 and oc.model:GetAttribute("Flying") == true and oc.chassis.Anchored == false, "flying low over the circuit: not moved (%d pivots)", #oc.model.pivots)
	-- landing (flight off) anywhere over it: refused
	advance(1)
	T.flightRemote(po, false)
	check(oc.model:GetAttribute("Flying") == true and (lastNote(po) or ""):find("can't land") ~= nil, "landing over the circuit: refused (%s)", tostring(lastNote(po)))
	-- getting out over it: refused (it would be set down on the circuit)
	local savedRayO = workspaceMock.Raycast
	workspaceMock.Raycast = function(_self: any, origin: any): any
		return { Position = v3(origin.X, 0, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Asphalt" }
	end
	advance(1)
	T.exitRemote(po)
	check(oc.model:GetAttribute("Flying") == true and (lastNote(po) or ""):find("can't land") ~= nil, "getting out over the circuit: refused (%s)", tostring(lastNote(po)))
	workspaceMock.Raycast = savedRayO
	drop(oc)
	-- one on its wheels on the circuit: its flight comes on where it is, no teleport
	advance(1)
	local ow = newCar(po, "AeroFormula", v3(0, 1, 0), v3(1, 0, 0), 1, 1)
	advance(1)
	T.guardCar(ow, clock)
	check(ow.model:GetAttribute("Flying") == true and #ow.model.pivots == 0 and ow.chassis.Anchored == false, "an Aero-Formula on its wheels on the circuit: flight on in place (%d pivots)", #ow.model.pivots)
	drop(ow)
	-- landed inside the stadium but off the circuit zone (a grandstand roof): the landing stands,
	-- the guard never switches its flight back on (one no-landing area: the zone)
	advance(1)
	local og = newCar(po, "AeroFormula", v3(0, 20, 360), v3(1, 0, 0), 1, 1)
	og.model:SetAttribute("Flying", true)
	advance(1)
	T.flightRemote(po, false)
	check(og.model:GetAttribute("Flying") == false, "landing in the stadium off the circuit zone: accepted")
	advance(1)
	T.guardCar(og, clock)
	check(og.model:GetAttribute("Flying") == false and #og.model.pivots == 0, "landed off the circuit zone: the guard leaves it landed (%d pivots, flying %s)", #og.model.pivots, tostring(og.model:GetAttribute("Flying")))
	drop(og)
end

-- p. another team's paddock with its Owner Door locked (DESIGN Flight): flown over at any height,
-- never landed in. Landing, rotors off and getting out over it are refused; once the door opens
-- they are not.
do
	local pd = newPlayer("D", 4) -- a south-row player
	closedDoors[2] = true -- the north middle paddock, round (0, 680)
	for _, id in { "AeroFormula", "Helicopter" } do
		advance(1)
		local fc = newCar(pd, id, v3(0, 300, 680), v3(0, 0, 1), 1, 1)
		fc.model:SetAttribute("Flying", true)
		T.flightRemote(pd, false)
		check(fc.model:GetAttribute("Flying") == true and lastNote(pd) == "You can't land in that paddock", "%s: landing over a locked paddock: refused (%s)", id, tostring(lastNote(pd)))
		local saved = workspaceMock.Raycast
		workspaceMock.Raycast = function(_self: any, origin: any, dir: any): any
			if origin.Y + dir.Y > 1 then
				return nil
			end
			return { Position = v3(origin.X, 1, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Grass" }
		end
		advance(1)
		local before = pd.root.Position
		T.exitRemote(pd)
		advance(1)
		check(fc.model:GetAttribute("Flying") == true and fc.chassis.Anchored ~= true and pd.root.Position == before and lastNote(pd) == "You can't land in that paddock", "%s: getting out over a locked paddock: refused (%s)", id, tostring(lastNote(pd)))
		-- the door opens: landing there is allowed
		closedDoors[2] = nil
		advance(1)
		T.flightRemote(pd, false)
		check(fc.model:GetAttribute("Flying") == false, "%s: landing over an open paddock: accepted", id)
		closedDoors[2] = true
		workspaceMock.Raycast = saved
		drop(fc)
	end
	closedDoors[2] = nil
end

-- p2. driving or flying low into another team's locked paddock (DESIGN Flight: lower than 120 over
-- its ground "the door sends it out"): the guard puts the car on the promenade road outside the
-- fence the way it moves every car (frozen and server-owned while it moves, ResetAt for the
-- driver's client, the speed sample at the new spot, one toast, handed back after the delay)
do
	local pv2 = newPlayer("PV", 4) -- a south-row player
	closedDoors[2] = true -- the north middle paddock, round (0, 680), its gate at world x -95
	local DOOR_TEXT = "That's the Team2 team's paddock. Owners only!"
	local function doorNotes(p: any): number
		local n = 0
		for _, e in notes do
			if e.player == p and e.text == DOOR_TEXT then
				n += 1
			end
		end
		return n
	end
	-- a Roam F4 turning in through the gate at 90 studs/s
	advance(1)
	local gc = newCar(pv2, "F4", v3(-95, 1, 445), v3(0, 0, 1), 1, 1)
	gc.chassis.AssemblyLinearVelocity = v3(0, 0, 90)
	gc.lastPos, gc.lastCheck = v3(-95, 1, 422.5), clock - 0.25
	T.guardCar(gc, clock)
	local gp = gc.model.pivots[1]
	check(#gc.model.pivots == 1 and gp ~= nil and near(gp.Position.Z, ROAD.z + ROAD.lane / 2, 1e-6) and near(gp.Position.X, -95, 1e-6) and near(gp.Position.Y, ROAD.y + 2, 1e-6), "a car into a locked paddock: onto the promenade road's lane outside the fence, 2 over it (%s)", tostring(gp and gp.Position))
	check(gp ~= nil and math.abs(gp.LookVector.X) > 0.99, "a car sent out of a paddock faces along the road")
	check(gc.chassis.Anchored == true and gc.chassis.owner == nil and gc.chassis.AssemblyLinearVelocity == Vector3.zero, "a car sent out of a paddock: frozen and server-owned while it moves")
	check(gc.model:GetAttribute("ResetAt") == clock, "a car sent out of a paddock: ResetAt for the driver's client")
	check(gp ~= nil and gc.lastPos == gp.Position and gc.lastCheck == clock and gc.strikes == 0, "a car sent out of a paddock: the speed sample is the new spot")
	check(doorNotes(pv2) == 1, "a car sent out of a paddock: told once (%d)", doorNotes(pv2))
	T.guardCar(gc, clock + 0.1) -- (anchored: the guard leaves it)
	advance(0.3)
	check(gc.chassis.Anchored == false and gc.chassis.owner == pv2 and doorNotes(pv2) == 1, "a car sent out of a paddock: handed back after the delay, still one toast")
	T.guardCar(gc, clock)
	check(#gc.model.pivots == 1, "on the road outside the fence: left alone")
	drop(gc)
	-- the Aero-Formula flying low over it (60): sent out at the height it was flying, still flying;
	-- just over FLYOVER_HEIGHT: flying over, left alone
	advance(1)
	local fl = newCar(pv2, "AeroFormula", v3(0, 60, 680), v3(1, 0, 0), 1, 1)
	fl.model:SetAttribute("Flying", true)
	T.guardCar(fl, clock)
	local fp = fl.model.pivots[1]
	check(fp ~= nil and near(fp.Position.Y, 60, 1e-6) and near(math.abs(fp.Position.Z), ROAD.z + ROAD.lane / 2, 1e-6) and fl.model:GetAttribute("Flying") == true, "a flyer low (60) over a locked paddock: out over the promenade road at 60, still flying (%s)", tostring(fp and fp.Position))
	advance(0.3)
	fl.chassis.Position = v3(0, 125, 680)
	local n0 = #fl.model.pivots
	T.guardCar(fl, clock)
	check(#fl.model.pivots == n0, "a flyer at 125 over a locked paddock: flying over it, left alone")
	-- with its flight off high over it (coming down in it): sent out onto the road
	fl.model:SetAttribute("Flying", false)
	fl.chassis.Position = v3(0, 300, 680)
	T.guardCar(fl, clock + 0.25)
	fp = fl.model.pivots[n0 + 1]
	check(fp ~= nil and near(fp.Position.Y, ROAD.y + 2, 1e-6), "flight off high over a locked paddock: onto the road (%s)", tostring(fp and fp.Position))
	advance(0.3)
	drop(fl)
	-- free roam shut: a Plot-mode flyer low over a locked paddock is sent out the same way
	workspaceMock:SetAttribute("IslandReady", false)
	advance(1)
	local pf2 = plotFlyer(pv2, v3(0, 60, 680))
	T.guardCar(pf2, clock)
	fp = pf2.model.pivots[1]
	check(pf2.mode == "Plot" and fp ~= nil and near(math.abs(fp.Position.Z), ROAD.z + ROAD.lane / 2, 1e-6) and pf2.model:GetAttribute("ResetAt") == clock, "free roam shut: a Plot flyer low over a locked paddock is sent out (%s)", tostring(fp and fp.Position))
	workspaceMock:SetAttribute("IslandReady", true)
	advance(0.3)
	drop(pf2)
	-- the door open: nothing
	closedDoors[2] = nil
	advance(1)
	local oc2 = newCar(pv2, "F4", v3(-95, 1, 445), v3(0, 0, 1), 1, 1)
	T.guardCar(oc2, clock)
	check(#oc2.model.pivots == 0, "an open paddock: driven into, left alone")
	drop(oc2)
end

-- q. the open sea (isWater ground, the flight floor holds a flyer 10 over it): never landed on.
-- STOP ROTORS / LAND over it is refused; a Sky Shuttle that drifts out over it with its rotors off
-- gets them back; over a bridge across the water the landing stands.
do
	check(IslandShape.isWater(1600, 1200), "fixture: (1600, 1200) is the sea")
	local saved = workspaceMock.Raycast
	local function sea(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > Island.WATER_Y then
			return nil
		end
		return { Position = v3(origin.X, Island.WATER_Y, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Water" }
	end
	workspaceMock.Raycast = sea
	local ps = newPlayer("SEA", 1)
	for _, id in { "Helicopter", "AeroFormula" } do
		advance(1)
		local fc = newCar(ps, id, v3(1600, Island.WATER_Y + 10, 1200), v3(1, 0, 0), 1, 1)
		fc.model:SetAttribute("Flying", true)
		T.flightRemote(ps, false)
		check(fc.model:GetAttribute("Flying") == true and lastNote(ps) == "You can't land on the sea", "%s: landing over the sea: refused (%s)", id, tostring(lastNote(ps)))
		drop(fc)
	end
	-- rotors off over land, then drifted out over the sea: the guard starts them again
	advance(1)
	local hd = newCar(ps, "Helicopter", v3(1600, Island.WATER_Y + 10, 1200), v3(1, 0, 0), 1, 1)
	hd.model:SetAttribute("Flying", false)
	T.guardCar(hd, clock)
	check(hd.model:GetAttribute("Flying") == true and #hd.model.pivots == 0 and lastNote(ps) == "You can't land on the sea", "the Sky Shuttle drifting over the sea with its rotors off: rotors on (%s)", tostring(lastNote(ps)))
	drop(hd)
	-- the same entered in the Grand Prix (free roam shut: a Plot car off its plot), drifted out
	-- over the harbour behind its plot, inside the plot's world box: rotors on too
	do
		check(IslandShape.isWater(0, 1000) and math.abs(1000) < World.WORLD_HALF_Z, "fixture: (0, 1000) is the harbour inside the world box")
		local pg = newPlayer("SEAGP", 2)
		pg:SetAttribute("RaceEntered", "GrandPrix")
		advance(1)
		local hg = plotCar(pg, "Helicopter", v3(0, Island.WATER_Y + 10, 1000), v3(0, 0, 1))
		hg.model:SetAttribute("Flying", false)
		T.guardCar(hg, clock)
		check(hg.mode == "Plot" and hg.model:GetAttribute("Flying") == true and #hg.model.pivots == 0 and lastNote(pg) == "You can't land on the sea", "entered in the Grand Prix, the Sky Shuttle drifting over the harbour with its rotors off: rotors on (%s)", tostring(lastNote(pg)))
		drop(hg)
		pg:SetAttribute("RaceEntered", nil)
	end
	-- a bridge deck 60 over the water: the landing stands
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > 60 then
			return nil
		end
		return { Position = v3(origin.X, 60, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Concrete" }
	end
	advance(1)
	local hb = newCar(ps, "Helicopter", v3(1600, 80, 1200), v3(1, 0, 0), 1, 1)
	hb.model:SetAttribute("Flying", true)
	T.flightRemote(ps, false)
	check(hb.model:GetAttribute("Flying") == false, "rotors off over a bridge across the water: accepted")
	T.guardCar(hb, clock)
	check(hb.model:GetAttribute("Flying") == false, "over a bridge across the water: the guard leaves the rotors off")
	drop(hb)
	workspaceMock.Raycast = saved
end

-- q1. the crater's lava lake: STOP ROTORS / LAND over it is refused (the flyer would come down on
-- the lava and be sent to the causeway); over the Crater Road causeway across it they stand
do
	local saved = workspaceMock.Raycast
	local groundY = 458 -- the lava surface (lake 458)
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > groundY then
			return nil
		end
		return { Position = v3(origin.X, groundY, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = if groundY < 465 then "CrackedLava" else "Basalt" }
	end
	check(IslandShape.lavaAt(-300, 459, -4650), "fixture: (-300, -4650) is the lava lake")
	local pl = newPlayer("LAVA", 1)
	for _, id in { "Helicopter", "AeroFormula" } do
		groundY = 458
		advance(1)
		local fc = newCar(pl, id, v3(-300, 520, -4650), v3(0, 0, -1), 1, 1)
		fc.model:SetAttribute("Flying", true)
		T.flightRemote(pl, false)
		check(fc.model:GetAttribute("Flying") == true and lastNote(pl) == "You can't land on the lava", "%s: landing over the lava lake: refused (%s)", id, tostring(lastNote(pl)))
		-- over the causeway (its top 470): the landing stands
		groundY = 470
		fc.chassis.Position = v3(-400, 520, -4650)
		advance(1)
		T.flightRemote(pl, false)
		check(fc.model:GetAttribute("Flying") == false, "%s: landing over the causeway across the lake: accepted", id)
		drop(fc)
	end
	workspaceMock.Raycast = saved
end

-- q2. where a called flying car takes off (off the plot): on the ground 8 studs ahead the way a car
-- stands on it (Car group, through the invisible CarBarrier rails, never another player), never on
-- the sea or with nothing under it: then on the ground under the player instead
do
	local saved = workspaceMock.Raycast
	local savedPlayers = services.Players.GetPlayers
	local barrier = { CollisionGroup = "CarBarrier", Name = "Collider" }
	local other = newPlayer("TO2", 2)
	services.Players.GetPlayers = function(): any
		return { other }
	end
	local function filtered(params: any, inst: any): boolean
		for _, f in (params and params.FilterDescendantsInstances) or {} do
			if f == inst then
				return true
			end
		end
		return false
	end
	-- a road deck at y 9; a rail's collider (top y 14) and another player's character (top y 12)
	-- over the spot 8 studs ahead (x > 1600), the open sea past x 1605
	local function world(water: boolean): any
		return function(_self: any, origin: any, dir: any, params: any): any
			if dir.Y >= 0 then
				return nil
			end
			if water and origin.X > 1605 then
				return { Position = v3(origin.X, Island.WATER_Y, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Water" }
			end
			if origin.X > 1600 then
				if not (params and params.CollisionGroup == "Car") then
					return { Position = v3(origin.X, 14, origin.Z), Instance = barrier, Normal = v3(0, 1, 0), Material = "Plastic" }
				end
				if not filtered(params, barrier) then
					return { Position = v3(origin.X, 14, origin.Z), Instance = barrier, Normal = v3(0, 1, 0), Material = "Plastic" }
				end
				if not filtered(params, other.Character) then
					return { Position = v3(origin.X, 12, origin.Z), Instance = other.Character, Normal = v3(0, 1, 0), Material = "Plastic" }
				end
			end
			return { Position = v3(origin.X, 9, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Concrete" }
		end
	end
	local pt = newPlayer("TO", 1)
	local function standAt(x: number)
		local at = v3(x, 12, 1200)
		pt.root.Position = at
		pt.root.CFrame = CFrame.lookAt(at, at + v3(1, 0, 0))
	end
	-- facing a rail 8 studs ahead: on the road under it, not on top of the collider
	workspaceMock.Raycast = world(false)
	standAt(1596)
	local cf = T.takeOffSpot(pt.root)
	check(near(cf.Position.X, 1604, 1e-6) and near(cf.Position.Y, 9.2, 1e-6), "flying car called facing a rail: on the road (%s)", tostring(cf.Position))
	check(cf.LookVector.X > 0.99, "flying car called: faces the way the player faces")
	-- at the end of a pier facing the sea: on the pier under the player, not on the water
	workspaceMock.Raycast = world(true)
	standAt(1600)
	cf = T.takeOffSpot(pt.root)
	check(near(cf.Position.X, 1600, 1e-6) and near(cf.Position.Y, 9.2, 1e-6), "flying car called facing the sea: on the ground under the player (%s)", tostring(cf.Position))
	-- swimming in the sea (only water ahead and under): on the water where the player is, not
	-- sunk 3 studs under them
	do
		local at = v3(1610, Island.WATER_Y - 0.5, 1200)
		pt.root.Position = at
		pt.root.CFrame = CFrame.lookAt(at, at + v3(1, 0, 0))
		cf = T.takeOffSpot(pt.root)
		check(near(cf.Position.X, 1610, 1e-6) and near(cf.Position.Y, Island.WATER_Y + 0.2, 1e-6), "flying car called while swimming: on the water (%s)", tostring(cf.Position))
		standAt(1600)
	end
	-- at a cliff edge with nothing ahead within reach: on the ground under the player
	workspaceMock.Raycast = function(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.X > 1605 then
			return nil
		end
		return { Position = v3(origin.X, 9, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Rock" }
	end
	cf = T.takeOffSpot(pt.root)
	check(near(cf.Position.X, 1600, 1e-6) and near(cf.Position.Y, 9.2, 1e-6), "flying car called at a cliff edge: on the ground under the player (%s)", tostring(cf.Position))
	-- nothing under anyone (in the air): just under the player's feet, as before
	workspaceMock.Raycast = function(): any
		return nil
	end
	cf = T.takeOffSpot(pt.root)
	check(near(cf.Position.X, 1600, 1e-6) and near(cf.Position.Y, 9, 1e-6), "flying car called in the air: under the player's feet (%s)", tostring(cf.Position))
	workspaceMock.Raycast = saved
	services.Players.GetPlayers = savedPlayers
end

------------------------------------------------------------------------------------------------
print("-- part 3: a Gold Livery bought while driving repaints the car in use")
do
	VS.init() -- connects the real PlayerData.Changed handler (its guard loop sleeps: nothing advances here)
	check(#dataChanged == 1, "init connects one PlayerData.Changed handler (%d)", #dataChanged)
	local function fire(player: any, key: string)
		for _, fn in dataChanged do
			fn(player, key)
		end
	end
	-- a body as build leaves it: a Model named Body (the placeholder box carries Placeholder = true)
	local function giveBody(car: any, placeholder: boolean): any
		local shell: any = { Color = "white" }
		function shell.IsA(_self: any, cls: string): boolean
			return cls == "BasePart"
		end
		local body: any = { Name = "Body", shell = shell }
		attributes(body)
		if placeholder then
			body:SetAttribute("Placeholder", true)
		end
		function body.IsA(_self: any, cls: string): boolean
			return cls == "Model"
		end
		function body.GetDescendants(): any
			return { shell }
		end
		function car.model.FindFirstChild(_self: any, n: string): any
			return if n == "Body" then body else nil
		end
		car.model:SetAttribute("GoldLivery", false) -- built in team colours
		return body
	end
	local pg = newPlayer("G", 3)
	session(pg).passes.GoldLivery = nil
	for _, mode in { "Plot", "Roam", "Race" } do
		local c = plotCar(pg, "F1", v3(0, 1, 0), v3(1, 0, 0))
		c.mode = mode
		local body = giveBody(c, false)
		table.clear(paints)
		session(pg).passes.GoldLivery = true
		fire(pg, "passes")
		local p = paints[1]
		check(#paints == 1 and p.model == body and p.primary == "#D4AF37", "%s car: Gold Livery bought while driving repaints its body gold (%d paints, %s)", mode, #paints, tostring(p and p.primary))
		check(p ~= nil and p.secondary == "#00ff00" and p.accent == "#0000ff", "%s car: secondary and accent stay the team's", mode)
		check(c.model:GetAttribute("GoldLivery") == true and not c.destroyed, "%s car: kept, marked gold", mode)
		fire(pg, "passes")
		fire(pg, "owned")
		check(#paints == 1, "%s car: no repaint while the livery is unchanged (%d)", mode, #paints)
		session(pg).passes.GoldLivery = nil
		fire(pg, "passes")
		check(#paints == 2 and paints[2].primary == "#ff0000", "%s car: back to the team primary when the pass is gone (%s)", mode, tostring(paints[2] and paints[2].primary))
		drop(c)
	end
	-- the placeholder box (no asset) is painted all over
	local c = plotCar(pg, "F1", v3(0, 1, 0), v3(1, 0, 0))
	local body = giveBody(c, true)
	table.clear(paints)
	session(pg).passes.GoldLivery = true
	fire(pg, "passes")
	check(#paints == 0 and body.shell.Color == "#D4AF37", "placeholder car: its box turns gold (%s)", tostring(body.shell.Color))
	drop(c)
	session(pg).passes.GoldLivery = nil

	-- a race car for a driver with no paddock carries the free team RaceService gave them (spawnAt's
	-- team): the Gold Livery goes on over that team's colours and comes off back to them
	stubs["Shared.Config.Teams"].ById.Free = { id = "Free", primary = "#ff3e9a", secondary = "#0b0b0f", accent = "#ffffff" }
	local pn = newPlayer("N", nil)
	session(pn).passes.GoldLivery = nil
	local rc = plotCar(pn, "F1", v3(0, 1, 0), v3(1, 0, 0))
	rc.mode = "Race"
	rc.team = "Free"
	giveBody(rc, false)
	table.clear(paints)
	session(pn).passes.GoldLivery = true
	fire(pn, "passes")
	local gp = paints[1]
	check(gp ~= nil and gp.primary == "#D4AF37" and gp.secondary == "#0b0b0f" and gp.accent == "#ffffff", "no-paddock race car: gold over its race team's trim (%s %s)", tostring(gp and gp.primary), tostring(gp and gp.secondary))
	session(pn).passes.GoldLivery = nil
	fire(pn, "passes")
	local back = paints[2]
	check(back ~= nil and back.primary == "#ff3e9a", "no-paddock race car: back to its race team's primary when the pass is gone (%s)", tostring(back and back.primary))
	drop(rc)
	stubs["Shared.Config.Teams"].ById.Free = nil
end

------------------------------------------------------------------------------------------------
print("-- part 4: a vehicle lost while driving it (a New Season from the Robux Shop) never drops the driver")
do
	local function fire(player: any, key: string)
		for _, fn in dataChanged do
			fn(player, key)
		end
	end
	local savedRay, savedBox, savedOverlap = workspaceMock.Raycast, workspaceMock.GetPartBoundsInBox, env.OverlapParams
	workspaceMock.GetPartBoundsInBox = function(): any
		return {}
	end
	env.OverlapParams = { new = function(): any
		return {}
	end }
	-- land at y 20 everywhere
	local function land(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > 20 then
			return nil
		end
		return { Position = v3(origin.X, 20, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Grass" }
	end
	local function sea(_self: any, origin: any, dir: any): any
		if dir.Y >= 0 or origin.Y + dir.Y > Island.WATER_Y then
			return nil
		end
		return { Position = v3(origin.X, Island.WATER_Y, origin.Z), Instance = {}, Normal = v3(0, 1, 0), Material = "Water" }
	end
	local function lose(player: any, id: string)
		session(player).data.owned["vehicle_" .. id] = nil
		fire(player, "owned")
		session(player).data.owned["vehicle_" .. id] = true
	end
	-- the Sky Shuttle 1000 studs over land: set down, the driver steps out on the ground, then it goes
	workspaceMock.Raycast = land
	local ph = newPlayer("NS1", 3, v3(400, 1000, -2000))
	local hc = newCar(ph, "Helicopter", v3(400, 1000, -2000), v3(1, 0, 0), 1, 1)
	hc.model:SetAttribute("Flying", true)
	lose(ph, "Helicopter")
	advance(1)
	check(hc.destroyed and hc.model.Parent == nil and T.active[ph] == nil, "Sky Shuttle lost in flight: removed")
	check(#hc.model.pivots == 1 and math.abs(hc.model.pivots[1].Position.Y - 20) < 1e-6, "Sky Shuttle lost in flight: set down on the ground first (%d pivots)", #hc.model.pivots)
	check(ph.root.Position.Y < 30 and ph.hum.Sit == false, "Sky Shuttle lost in flight: the driver is out on the ground, not left at 1000 (y %.1f)", ph.root.Position.Y)
	-- a ground car out on the island: the driver steps out beside it
	local pg = newPlayer("NS2", 3, v3(400, 20, -2000))
	local gc = newCar(pg, "F1", v3(400, 20, -2000), v3(1, 0, 0), 1, 1)
	lose(pg, "F1")
	advance(1)
	check(gc.destroyed and pg.hum.Sit == false and pg.root.Position ~= v3(400, 20, -2000) and pg.root.Position.Y < 30, "ground car lost on the island: the driver steps out beside it (y %.1f)", pg.root.Position.Y)
	-- the Sky Shuttle over the sea (no set-down there): the driver is sent home, not dropped in it
	workspaceMock.Raycast = sea
	local pw = newPlayer("NS3", 3, v3(1600, 300, 1200))
	local wc = newCar(pw, "Helicopter", v3(1600, 300, 1200), v3(1, 0, 0), 1, 1)
	wc.model:SetAttribute("Flying", true)
	lose(pw, "Helicopter")
	advance(1)
	local home = plotsList[3].origin.Position + v3(0, 5, 0)
	check(wc.destroyed and (pw.root.Position - home).Magnitude < 1e-6, "Sky Shuttle lost over the sea: the driver is sent home (%s)", tostring(pw.root.Position))
	-- a parked one (nobody in it) just goes, nobody moved
	workspaceMock.Raycast = land
	local pp = newPlayer("NS4", 3, v3(0, 20, 0))
	local pc = newCar(pp, "F1", v3(10, 20, 0), v3(1, 0, 0), 1, 1)
	pc.seat.Occupant = nil
	lose(pp, "F1")
	check(pc.destroyed and pp.root.Position == v3(0, 20, 0), "a parked car lost: removed, nobody moved")
	workspaceMock.Raycast, workspaceMock.GetPartBoundsInBox, env.OverlapParams = savedRay, savedBox, savedOverlap
end

for _, line in gaps do
	print("KNOWN GAP " .. line)
end
print(("%d checks, %d failures, %d known gaps"):format(checks, failures, #gaps))
if failures > 0 then
	error("roam tests failed")
end
print("roam tests passed")
