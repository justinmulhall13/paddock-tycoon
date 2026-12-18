--!strict
-- VehicleService's free roam rules (island spec §6; split out of Services/VehicleService, which
-- requires it and publishes this table as VehicleService.Roam). The rules are pure (numbers in, a
-- decision or a CFrame out), so they can be checked offline against the real island data and roads
-- (tools/test_roam.luau); VehicleService's guardRoam applies them. This module also loads the
-- island modules for VehicleService (Roam.Island, Roam.IslandShape, Roam.RoadPath: nil when they
-- failed to load).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local World = require(Shared.Config.World)

-- Emberfrost Island data, height function and roads (free roam only). Loaded protected so an island
-- module error closes free roam but never Plot or Race driving.
local Island: any = nil
local IslandShape: any = nil
local RoadPath: any = nil
do
	local ok, err = pcall(function()
		local island = require(Shared.Config.Island) :: any
		local shape = require(Shared.Island.IslandShape) :: any
		local road = require(Shared.Island.RoadPath) :: any
		Island, IslandShape, RoadPath = island, shape, road
	end)
	if not ok then
		Island, IslandShape, RoadPath = nil, nil, nil
		warn("[VehicleService] island modules failed to load, free roam is off: " .. tostring(err))
	end
end

local Roam = {}

-- free roam (island spec §6.2-6.5; the map numbers are in Config/Island)
local ROAM_WATER_SECONDS = 1.0 -- a ground car this long in the water is put back on a road
-- wet: a non-flying chassis under WATER_Y + this over isWater ground (a car afloat rides its chassis
-- about 2 over the surface and bobs to about 3, measured in Studio; the bridges over water are over
-- 60 up, the lowest road top is 6 (Coast Road by the Glasswater Causeway, never over isWater ground)
-- and the Driftwood Pier deck is at 4, so nothing driven over water comes this low) ...
local ROAM_WATER_OVER = 4
local ROAM_WATER_UNDER = 4 -- ... or under WATER_Y - this anywhere outside the hub box (backup)
local ROAM_ROAD_REACH = 600 -- resets look for a road this close, else the nearest depot pad
local ROAM_RESET_LIFT = 2 -- reset targets: this far over the road or pad top (like the circuit)
local ROAM_FLIGHT_SLACK = 20 -- flying: above FLIGHT_CEILING + this is out of the flight box
local ROAM_FLIGHT_EDGE_SLACK = 50 -- flying: past FLIGHT_HALF + this on a side is out of the flight box
local ROAM_FLIGHT_FLOOR = 10 -- a clamped flying car stays this high over the ground or the sea
local ROAM_CAUSEWAY_END = 20 -- lava resets land at least this far inside the causeway ends

export type RoamState = { wetSince: number? }

local function flatUnit(x: number, z: number): (number, number)
	local m = math.sqrt(x * x + z * z)
	if m < 1e-3 then
		return 0, -1
	end
	return x / m, z / m
end

-- (tx, tz) or its reverse, whichever is closer to the heading (hx, hz).
local function along(tx: number, tz: number, hx: number, hz: number): (number, number)
	if tx * hx + tz * hz < 0 then
		return -tx, -tz
	end
	return tx, tz
end

local function frame(x: number, y: number, z: number, dx: number, dz: number): CFrame
	local p = Vector3.new(x, y, z)
	return CFrame.lookAt(p, p + Vector3.new(dx, 0, dz))
end

-- The hub box (the plots, the circuit, the promenades and the channels round them), any height.
function Roam.inHubBox(x: number, z: number): boolean
	local hub = Island.Hub
	return math.abs(x) < hub.resetHalfX and math.abs(z) < hub.resetHalfZ
end

-- Spawn bay b of gate g: its centre on the deck top, facing out across the plaza to the Bayshore.
function Roam.bayCFrame(g: number, b: number): CFrame
	local x, y, z, heading = IslandShape.gateBay(g, b)
	local h = math.rad(heading)
	return frame(x, y + 0.1, z, math.cos(h), math.sin(h))
end

-- The paddock roads (Config/World PaddockRoad, Config/Island CarBridges): along each promenade's
-- centre line z = +-road.z, from one gate plaza's Bayshore edge to the other's, in three parts: the
-- promenade road (|x| <= road.halfX, top road.y), the car bridge over the channel (rising to the
-- plaza's quay edge) and the lane across the plaza's cross-fall to the Bayshore.
local ROAD = World.PaddockRoad
local function paddockRoadY(ax: number): number
	local B = Island.CarBridges
	if ax <= B.xHub then
		return ROAD.y
	elseif ax <= B.xGate then
		return B.yHub + (B.yGate - B.yHub) * (ax - B.xHub) / (B.xGate - B.xHub)
	end
	local g = Island.Gates[1]
	return g.yQuay + (g.yKerb - g.yQuay) * math.clamp((ax - g.quayX) / (g.kerbX - g.quayX), 0, 1)
end

-- On a paddock road's surface footprint (x, z), any height.
function Roam.onPaddockRoad(x: number, z: number): boolean
	return math.abs(x) <= Island.Gates[1].kerbX and math.abs(math.abs(z) - ROAD.z) <= Island.CarBridges.width / 2
end

-- The nearest paddock road point to (x, z): the right-hand lane's centre (driving on the right),
-- ROAM_RESET_LIFT over the surface, facing along the road the way closer to the heading (hx, hz).
function Roam.hubTarget(x: number, z: number, hx: number, _hz: number): CFrame
	local zc = (if z < 0 then -1 else 1) * ROAD.z
	local kx = Island.Gates[1].kerbX - ROAD.lane
	local px = math.clamp(x, -kx, kx)
	local dx = if hx < 0 then -1 else 1
	-- the right of a driver heading +x is +z
	local pz = zc + dx * ROAD.lane / 2
	return frame(px, paddockRoadY(math.abs(px)) + ROAM_RESET_LIFT, pz, dx, 0)
end

-- On the south viewing terrace (World.Terrace, TERRACE_PAD wider): the opening in the south
-- promenade wall onto it is level with the road, so a car can drive in, and the circuit rule sends
-- it back.
local TERRACE = World.Terrace
local TERRACE_PAD = 4
function Roam.onTerrace(x: number, z: number): boolean
	return x >= TERRACE.gapX0 - TERRACE_PAD and x <= TERRACE.gapX1 + TERRACE_PAD and z >= TERRACE.terraceZ0 - TERRACE_PAD and z <= TERRACE.terraceZ1 + TERRACE_PAD
end

-- What the guard does with a Roam car at (x, y, z) this tick (island spec §6.4, §6.5): nil (nothing),
-- "circuit" (a ground car on the Grand Prix circuit zone, inside the promenade walls: back on the
-- promenade road), "flight" (a flying car clamped back into the flight box), "bounds" (off the map,
-- or under MAP_FLOOR), "lava", or "water" (a ground car wet for ROAM_WATER_SECONDS: under
-- WATER_Y + 4 over water off the paddock roads, or under WATER_Y - 4 anywhere). state.wetSince
-- carries the timer.
function Roam.rule(state: RoamState, x: number, y: number, z: number, flying: boolean, now: number): string?
	local W = Island.WATER_Y
	if flying then
		state.wetSince = nil
		-- (the client eases a flyer to a stop 20 inside the sides: past them plus this slack only
		-- when the client's soft wall did not run)
		local half = Island.FLIGHT_HALF + ROAM_FLIGHT_EDGE_SLACK
		if math.abs(x) > half or math.abs(z) > half or y > Island.FLIGHT_CEILING + ROAM_FLIGHT_SLACK or y < W - ROAM_WATER_UNDER then
			return "flight"
		end
	elseif math.abs(x) > Island.MAP_HALF or math.abs(z) > Island.MAP_HALF or y < Island.MAP_FLOOR then
		state.wetSince = nil
		return "bounds"
	end
	if not flying and math.abs(x) <= World.CIRCUIT_HALF_X and math.abs(z) < World.PROMENADE_INNER - 2 then
		state.wetSince = nil
		return "circuit"
	end
	if IslandShape.lavaAt(x, y, z) then
		state.wetSince = nil
		return "lava"
	end
	if flying then
		return nil
	end
	local wet = y < W - ROAM_WATER_UNDER or (y < W + ROAM_WATER_OVER and not Roam.onPaddockRoad(x, z) and IslandShape.isWater(x, z))
	if not wet then
		state.wetSince = nil
		return nil
	end
	local since = state.wetSince or now
	state.wetSince = since
	if now - since >= ROAM_WATER_SECONDS then
		state.wetSince = nil
		return "water"
	end
	return nil
end

-- The nearest road within `reach` of (x, z): on its centreline at that station, ROAM_RESET_LIFT
-- over the surface, facing along the road the way closer to the heading (hx, hz). nil: none.
function Roam.roadTarget(x: number, z: number, hx: number, hz: number, reach: number): CFrame?
	local path, s = RoadPath.nearest(x, z, reach)
	if not path then
		return nil
	end
	local px, _, pz, tx, tz = RoadPath.eval(path, s)
	local dx, dz = along(tx, tz, hx, hz)
	return frame(px, RoadPath.surfaceY(path, s, 0) + ROAM_RESET_LIFT, pz, dx, dz)
end

-- The nearest depot pad (all Island.Pads are depots): its centre, ROAM_RESET_LIFT over the top.
function Roam.depotTarget(x: number, z: number, hx: number, hz: number): CFrame
	local best: any = nil
	local bd = math.huge
	for _, pad in Island.Pads do
		if pad.depot then
			local d = (pad.x - x) ^ 2 + (pad.z - z) ^ 2
			if d < bd then
				best, bd = pad, d
			end
		end
	end
	if not best then
		return Roam.bayCFrame(1, 1)
	end
	local dx, dz = flatUnit(hx, hz)
	return frame(best.x, best.y + ROAM_RESET_LIFT, best.z, dx, dz)
end

-- Out of bounds, water and speed: in the hub box the paddock road; elsewhere the nearest road
-- within ROAM_ROAD_REACH, else the nearest pad.
function Roam.resetTarget(x: number, z: number, hx: number, hz: number): CFrame
	if Roam.inHubBox(x, z) then
		return Roam.hubTarget(x, z, hx, hz)
	end
	return Roam.roadTarget(x, z, hx, hz, ROAM_ROAD_REACH) or Roam.depotTarget(x, z, hx, hz)
end

-- A car called up away from the player's own plot: the nearest road to (x, z) within `reach`,
-- the paddock roads included. nil: no road that close.
function Roam.spawnTarget(x: number, z: number, hx: number, hz: number, reach: number): CFrame?
	local hub = Roam.hubTarget(x, z, hx, hz)
	local hd = (hub.Position.X - x) ^ 2 + (hub.Position.Z - z) ^ 2
	local road = Roam.roadTarget(x, z, hx, hz, reach)
	local rd = if road then (road.Position.X - x) ^ 2 + (road.Position.Z - z) ^ 2 else math.huge
	if hd <= reach * reach and hd <= rd then
		return hub
	end
	return road
end

-- Sample indices of the Crater Road on the lava causeway, ROAM_CAUSEWAY_END inside its ends. The
-- causeway is the longest run of the road's PVIs locked at Volcano.causewayY (the level anchors
-- over the lake). Found once from the road itself.
local causewayI0: number? = nil
local causewayI1: number? = nil
local function causewaySpan(path: any): (number?, number?)
	if causewayI0 == nil then
		local V = Island.Volcano
		local s0, s1 = math.huge, -math.huge
		local k = 1
		while k <= #path.pvS do
			local j = k
			while j <= #path.pvS and math.abs(path.pvY[j] - V.causewayY) < 1e-3 do
				j += 1
			end
			if j - 1 > k and path.pvS[j - 1] - path.pvS[k] > s1 - s0 then
				s0, s1 = path.pvS[k], path.pvS[j - 1]
			end
			k = math.max(j, k + 1)
		end
		local i0, i1 = 0, -1
		for i = 1, path.n do
			local s = path.ss[i]
			if s >= s0 + ROAM_CAUSEWAY_END and s <= s1 - ROAM_CAUSEWAY_END then
				if i0 == 0 then
					i0 = i
				end
				i1 = i
			end
		end
		causewayI0, causewayI1 = i0, i1
	end
	if causewayI0 == 0 then
		return nil, nil
	end
	return causewayI0, causewayI1
end

-- Lava: the nearest Crater Road station on the causeway (nil if the road has none).
function Roam.lavaTarget(x: number, z: number, hx: number, hz: number): CFrame?
	local path = RoadPath.get("crater")
	if not path then
		return nil
	end
	local i0, i1 = causewaySpan(path)
	if not i0 or not i1 then
		return nil
	end
	local bs, bd = path.ss[i0], math.huge
	for i = i0, i1 do
		local d = (path.xs[i] - x) ^ 2 + (path.zs[i] - z) ^ 2
		if d < bd then
			bs, bd = path.ss[i], d
		end
	end
	local px, _, pz, tx, tz = RoadPath.eval(path, bs)
	local dx, dz = along(tx, tz, hx, hz)
	return frame(px, RoadPath.surfaceY(path, bs, 0) + ROAM_RESET_LIFT, pz, dx, dz)
end

-- A flying car back inside the flight box (terrain-aware): |x|, |z| <= FLIGHT_HALF - 10, y no higher
-- than FLIGHT_CEILING and at least ROAM_FLIGHT_FLOOR over the ground or the sea surface. Pulled in
-- from a side it faces straight back in across that side (both sides at a corner), else it keeps
-- its heading.
function Roam.flightClamp(x: number, y: number, z: number, hx: number, hz: number): CFrame
	local h = Island.FLIGHT_HALF - 10
	local cx, cz = math.clamp(x, -h, h), math.clamp(z, -h, h)
	local ground = math.max(IslandShape.height(cx, cz), Island.WATER_Y)
	local cy = math.max(ground + ROAM_FLIGHT_FLOOR, math.min(y, Island.FLIGHT_CEILING))
	local dx, dz
	if cx ~= x or cz ~= z then
		dx, dz = flatUnit(if cx ~= x then -math.sign(x) else 0, if cz ~= z then -math.sign(z) else 0)
	else
		dx, dz = flatUnit(hx, hz)
	end
	return frame(cx, cy, cz, dx, dz)
end

Roam.Island = Island
Roam.IslandShape = IslandShape
Roam.RoadPath = RoadPath
-- for VehicleService's guard
Roam.flatUnit = flatUnit
Roam.frame = frame
Roam.RESET_LIFT = ROAM_RESET_LIFT
Roam.FLIGHT_SLACK = ROAM_FLIGHT_SLACK

return Roam
