--!nocheck
-- The flyers' flight floor over the water (Controllers/DriveController flightFloor): the REAL
-- controller, with stand-ins for the modules it drives and a fake workspace ray. From the repo
-- root (tools/test_services.sh runs every service test):
--
--   luau tools/services/flight_floor.luau -a "$(cat src/client/Controllers/DriveController.luau)"
--
-- Checks, over isWater ground (the real IslandShape) once the island is ready:
--   1. Over the open sea (the water surface, the seabed under it, or nothing at all straight down)
--      the floor holds a flyer SEA_FLOOR (10) over the water, as the server's overSea refuses
--      landing there.
--   2. Over a deck on the water (a harbour quay at y 0, a car bridge's hub end at 0.3, a
--      footbridge) the floor is gone: the Sky Shuttle comes down onto the deck and STOP ROTORS
--      lands it, instead of hanging over the deck with its rotors turning for good.
--   3. An invisible CarBarrier wall over the water is not ground: the probe goes on through it.
--   4. Over land, over the Grand Prix circuit and in a race the floor is what it was.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Island = require("../../src/shared/Config/Island")
local IslandShape = require("../../src/shared/Island/IslandShape")
local Circuit = require("../../src/shared/Config/Circuit")
local World = require("../../src/shared/Config/World")

local USAGE = 'luau tools/services/flight_floor.luau -a "$(cat src/client/Controllers/DriveController.luau)"'
local HOOK = "DriveController._test = { flightFloor = flightFloor, "
	.. "setIsland = function(m) islandMods = m; islandTried = true end }"
local source = SvcLoad.source((...), "DriveController", USAGE, HOOK)
local C = SvcLoad.checker("flight_floor")
local check = C.check
local V3 = Shim.Vector3
-- the circuit zone: a box round the origin, its surface at y 1 (the real one needs Roblox's CFrame)
local CircuitPath = {
	SURFACE_Y = 1,
	contains = function(p, margin)
		local m = 100 + (margin or 0)
		return math.abs(p.X) <= m and math.abs(p.Z) <= m
	end,
}

local sched = SvcLoad.sched()
local attrs = { IslandReady = true }
-- the ground straight down: a list of { y, material, barrier } from the top, the first one under
-- the ray's origin and within its reach is hit
local ground = {}
local rays = 0
local workspaceMock = {
	GetAttribute = function(_, k)
		return attrs[k]
	end,
	Raycast = function(_, origin, dir, params)
		rays += 1
		if params and params.IgnoreWater ~= false then
			error("the sea probe must see the water")
		end
		for _, g in ground do
			if g.y < origin.Y and g.y >= origin.Y + dir.Y then
				return {
					Position = V3.new(origin.X, g.y, origin.Z),
					Normal = V3.new(0, 1, 0),
					Material = g.material,
					Instance = {
						CollisionGroup = if g.barrier then "CarBarrier" else "Default",
						IsA = function(_, cls)
							return cls == "BasePart" or cls == "Instance"
						end,
					},
				}
			end
		end
		return nil
	end,
}
local function params()
	return {}
end
local stub = setmetatable({}, {
	__index = function()
		return function() end
	end,
})
local DriveController = SvcLoad.load(source, "DriveController", {
	sched = sched,
	stubs = {
		["Shared.Config.Vehicles"] = {},
		["Shared.Config.Circuit"] = Circuit,
		["Shared.Config.World"] = World,
		["Shared.Vehicle.VehicleSpecs"] = {},
		["Shared.Vehicle.VehiclePhysics"] = {},
		["Shared.Track.TrackPath"] = {},
		["Shared.Track.CircuitPath"] = CircuitPath,
		["Shared.Net.Net"] = stub,
		["Shared.Util.Format"] = {},
		["Services.DriveInput"] = stub,
		["Services.DriveCamera"] = stub,
		["Services.VehicleFX"] = stub,
		["Services.DevAutopilot"] = stub,
	},
	services = {
		Players = { LocalPlayer = { GetAttribute = function() return nil end } },
	},
	globals = {
		workspace = workspaceMock,
		RaycastParams = { new = params },
	},
	quiet = true,
})
local T = DriveController._test
-- the island modules as the controller loads them (its own loader looks the folders up in Studio)
T.setIsland({ config = Island, shape = IslandShape, roads = {} })
IslandShape.isWater(0, 0) -- (builds the coast grids, as IslandFX does before IslandReady)

local mode = "Roam"
local model = {
	GetAttribute = function(_, k)
		return if k == "Mode" then mode else nil
	end,
}
local W = Island.WATER_Y
local SEA = W + 10
local function floorAt(x, y, z, g)
	ground = g
	return T.flightFloor(model, V3.new(x, y, z))
end

-- fixtures: the harbour behind north plot 2, a promenade car bridge's hub end, the open sea
check(IslandShape.isWater(0, 939) and IslandShape.isWater(1100, 407) and IslandShape.isWater(1600, 1200), "fixture: the quay, the bridge end and the open sea are isWater ground")

-- 1. the open sea
local water = { y = W, material = "Water" }
local seabed = { y = W - 30, material = "Sand" }
check(floorAt(1600, 40, 1200, { water, seabed }) == SEA, "open sea: the floor 10 over the water")
check(floorAt(1600, 40, 1200, { seabed }) == SEA, "seabed under the vehicle: the floor 10 over the water")
check(floorAt(1600, 40, 1200, {}) == SEA, "nothing under the vehicle: the floor 10 over the water")

-- 2. decks over the water
local quay = { y = 0, material = "Concrete" }
check(floorAt(0, 6, 939, { quay, water, seabed }) == -math.huge, "the harbour quay at y 0: no floor, the Sky Shuttle lands on it (%s)", tostring(floorAt(0, 6, 939, { quay, water, seabed })))
check(floorAt(0, 40, 939, { quay, water, seabed }) == -math.huge, "high over the harbour quay: no floor")
local bridge = { y = 0.3, material = "Asphalt" }
check(floorAt(1100, 5, 407, { bridge, water, seabed }) == -math.huge, "a car bridge's hub end at y 0.3: no floor")
local footbridge = { y = 5, material = "WoodPlanks" }
check(floorAt(1100, 9, 407, { footbridge, water, seabed }) == -math.huge, "a footbridge at y 5: no floor")
local high = { y = 60, material = "Concrete" }
check(floorAt(1600, 80, 1200, { high, water, seabed }) == -math.huge, "a bridge 60 over the water: no floor")

-- 3. an invisible CarBarrier wall: through it to what is under it
local wall = { y = 9, material = "Plastic", barrier = true }
check(floorAt(1600, 40, 1200, { wall, water, seabed }) == SEA, "a CarBarrier wall over the open sea: still the sea floor")
check(floorAt(1100, 40, 407, { wall, bridge, water, seabed }) == -math.huge, "a CarBarrier wall beside a bridge deck: the deck is ground")

-- 4. elsewhere unchanged
check(not IslandShape.isWater(-1450, 700), "fixture: (-1450, 700) is land")
rays = 0
check(floorAt(-1450, 40, 700, { quay }) == -math.huge and rays == 0, "over land: no floor and no probe (%d rays)", rays)
local cx, cz = 0, 0
check(floorAt(cx, 40, cz, {}) == CircuitPath.SURFACE_Y + 12, "over the Grand Prix circuit: 12 over its surface")
mode = "Race"
check(floorAt(1600, 40, 1200, { water }) == -math.huge, "in a race: no floor")
mode = "Roam"
attrs.IslandReady = nil
check(floorAt(1600, 40, 1200, { water }) == -math.huge, "before the island is ready: no sea floor")

C.finish()
