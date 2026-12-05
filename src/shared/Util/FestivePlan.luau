--!strict
-- Where the Christmas decorations stand (Config/Season.Christmas; Build/Festive builds them,
-- tools/test_festive.luau keeps every footprint off the roads, the circuit, the pit lane, the
-- paddock gates, the plaza's props and the footpaths). Pure numbers, world frame (x east, z north,
-- y up), no Roblox types. The island pads' clusters are placed at runtime beside each pad's corner
-- lamps (Build/Festive), since the pads' road mouths are only known to Island/Roads.
--
--   FestivePlan.spots()    trees, snowmen, present piles and candy canes: plan footprints
--   FestivePlan.spans()    string lights between neighbouring promenade lamps
--   FestivePlan.wreaths()  wreaths on the pit building's end walls and paddock-side wall
--   FestivePlan.gantry()   the garland along the start gantry's cap and the wreath on its header
--   FestivePlan.lamps(sz), FestivePlan.hedges(sz), FestivePlan.doors(sz)  the promenade furniture
--                          the plan keeps clear of (the same rules as Build/WorldHub promenades)
local World = require("../Config/World")
local Circuit = require("../Config/Circuit")

local FestivePlan = {}

export type Spot = {
	kind: string, -- "GiantTree" | "Tree" | "Snowman" | "Presents" | "Cane"
	group: string, -- the Model under workspace.Festive it is built in
	x: number,
	y: number, -- ground top under it
	z: number,
	r: number, -- plan footprint radius (everything it builds stays inside)
	fx: number, -- facing (unit, plan): a snowman's face, a cane's hook
	fz: number,
	seed: number,
}
export type Span = { group: string, x0: number, x1: number, z: number, y: number, sag: number }
export type Wreath = { group: string, x: number, y: number, z: number, fx: number, fz: number, d: number }
export type Gantry = {
	x: number,
	capTop: number, -- top of the red cap the garland lies on
	runs: { { number } }, -- z ranges of the garland, either side of the header box
	sideX: number, -- the two garland lines at x +- sideX
	wreathY: number, -- the header wreath's centre
	wreathZ: number,
	wreathD: number,
}

-- the ground tops the builders use (Build/WorldHub, Build/Circuit)
FestivePlan.PLAZA_Y = 0.5 -- the infield plaza paving
FestivePlan.WALK_Y = 0.3 -- the promenade paving
FestivePlan.LAWN_Y = -0.2 -- the island lawn (quay strips beside the outer paddocks)
FestivePlan.TURF_Y = 0.3 -- the infield turf
FestivePlan.SHOWROOM_Y = 1.5 -- the Robux Showroom's floor

-- sizes (plan radii, everything the builder puts in a cluster stays inside)
FestivePlan.GIANT_R = 17 -- the giant tree's lowest tier is 13; its presents ring reaches 17
FestivePlan.TREE_R = 4.2 -- small tree (lowest tier 3.4) with its presents
FestivePlan.SNOWMAN_R = 2.3
FestivePlan.PILE_R = 2.6 -- a pile of three presents
FestivePlan.CANE_R = 0.7

-- the promenade's fence-side sidewalk (World.PaddockRoad.outer .. World.ROW_EDGE) and its furniture
local ROAD = World.PaddockRoad
local ISLAND_X = World.ISLAND_X
local LAMP_Z = World.ROW_EDGE - 5 -- 425: lamp poles
FestivePlan.LAMP_Z = LAMP_Z
FestivePlan.LAMP_BASE = 0.7 -- half the lamp base block
FestivePlan.HEDGE_Z = { World.ROW_EDGE - 3.1, World.ROW_EDGE - 0.5 } -- 426.9 .. 429.5 (2.6 deep at 428.2)
FestivePlan.APRON_HALF = 18 -- the paler apron in front of each paddock gate (36 wide)
FestivePlan.SIDEWALK_Z = World.ROW_EDGE - 4.4 -- 425.6: trees and snowmen by the gates stand on this line

-- Owner-door x on a promenade (sz 1 north, -1 south): Build/WorldHub DOORS.
function FestivePlan.doors(sz: number): { number }
	local out: { number } = {}
	for _, s in World.Plots do
		local north = s.yaw == 0
		if (north and sz == 1) or (not north and sz == -1) then
			table.insert(out, s.x + (if north then World.DOOR_LOCAL_X else -World.DOOR_LOCAL_X))
		end
	end
	table.sort(out)
	return out
end

local function near(list: { number }, x: number, pad: number): boolean
	for _, v in list do
		if math.abs(x - v) < pad then
			return true
		end
	end
	return false
end

-- Lamp x on a promenade's fence side (Build/WorldHub promenades: every 60 from the west quay,
-- none within 24 of a door).
function FestivePlan.lamps(sz: number): { number }
	local doors = FestivePlan.doors(sz)
	local out: { number } = {}
	for x = -ISLAND_X + 30, ISLAND_X - 30, 60 do
		if not near(doors, x, 24) then
			table.insert(out, x)
		end
	end
	return out
end

-- Hedge runs {x0, x1} on a promenade's fence side (Build/WorldHub: between the lamps' slots, none
-- whose middle is within 48 of a door).
function FestivePlan.hedges(sz: number): { { number } }
	local doors = FestivePlan.doors(sz)
	local out: { { number } } = {}
	for x = -ISLAND_X + 30, ISLAND_X - 30, 60 do
		local h0, h1 = x + 6, x + 54
		if h1 < ISLAND_X - 4 and not near(doors, (h0 + h1) / 2, 48) then
			table.insert(out, { h0, h1 })
		end
	end
	return out
end

-- The nearest free x on the fence-side sidewalk for an item of radius r next to the gate at
-- `door`, at least `from` along `dir` first and then the other way: clear of the gate's apron,
-- the lamps (3 studs between), the hedges (when it reaches their band) and what is already placed.
local function sidewalkX(door: number, sz: number, r: number, dir: number, from: number, taken: { { number } }): number?
	local blocked: { { number } } = {}
	table.insert(blocked, { door - FestivePlan.APRON_HALF - 1, door + FestivePlan.APRON_HALF + 1 })
	for _, x in FestivePlan.lamps(sz) do
		table.insert(blocked, { x - FestivePlan.LAMP_BASE - 3, x + FestivePlan.LAMP_BASE + 3 })
	end
	if FestivePlan.SIDEWALK_Z + r > FestivePlan.HEDGE_Z[1] then
		for _, h in FestivePlan.hedges(sz) do
			table.insert(blocked, { h[1] - 1, h[2] + 1 })
		end
	end
	for _, t in taken do
		table.insert(blocked, { t[1] - t[2] - 1.5, t[1] + t[2] + 1.5 })
	end
	local function free(x: number): boolean
		for _, b in blocked do
			if x + r > b[1] and x - r < b[2] then
				return false
			end
		end
		return true
	end
	for _, d in { dir, -dir } do
		for k = 0, 160 do
			local x = door + d * (from + k * 0.5)
			if free(x) then
				return x
			end
		end
	end
	return nil
end

local spotCache: { Spot }? = nil

function FestivePlan.spots(): { Spot }
	if spotCache then
		return spotCache
	end
	local out: { Spot } = {}
	local function add(kind: string, group: string, x: number, y: number, z: number, r: number, fx: number, fz: number)
		table.insert(out, { kind = kind, group = group, x = x, y = y, z = z, r = r, fx = fx, fz = fz, seed = #out + 1 })
	end
	local PY, TY = FestivePlan.PLAZA_Y, FestivePlan.TURF_Y

	-- the infield plaza (the hub: every player's spawn). The giant tree in the north-east quarter
	-- between the FASTEST LAP board, the north-east planter and the corner lamp, in sight from the
	-- RACE LOBBY pad; snowmen in the other quarters; present piles in the Robux Showroom (between
	-- the turntables and in the open front corners, clear of the cars' turn).
	add("GiantTree", "Plaza", 66, PY, 56, FestivePlan.GIANT_R, -1, -1)
	add("Snowman", "Plaza", 58, PY, -30, FestivePlan.SNOWMAN_R, 0.5, 1)
	add("Snowman", "Plaza", -20, PY, 70, FestivePlan.SNOWMAN_R, 0.3, -1)
	add("Snowman", "Plaza", -22, PY, -60, FestivePlan.SNOWMAN_R, 0.4, 1)
	local SY = FestivePlan.SHOWROOM_Y
	add("Presents", "Showroom", -91, SY, 0, FestivePlan.PILE_R, 1, 0)
	add("Presents", "Showroom", -67, SY, 34, FestivePlan.PILE_R, 1, 0)
	add("Presents", "Showroom", -67, SY, -34, FestivePlan.PILE_R, 1, 0)

	-- the infield footpaths: a tree and a snowman welcome the north footbridge's walkers, a snowman
	-- waves from beside the south one's path
	add("Tree", "Infield", -17, TY, 152, FestivePlan.TREE_R, 1, 0)
	add("Snowman", "Infield", 16, TY, 152, FestivePlan.SNOWMAN_R, -1, 0)
	add("Snowman", "Infield", 317, TY, -150, FestivePlan.SNOWMAN_R, 1, 0)

	-- each plot's gate on the promenade: candy canes either side of its apron, a tree with presents
	-- and a snowman on the fence-side sidewalk, outside the fence, off the road
	for _, s in World.Plots do
		local north = s.yaw == 0
		local sz = if north then 1 else -1
		local door = s.x + (if north then World.DOOR_LOCAL_X else -World.DOOR_LOCAL_X)
		local group = "Plot" .. s.index
		local z = sz * FestivePlan.SIDEWALK_Z
		local lamps = FestivePlan.lamps(sz)
		local taken: { { number } } = {}
		-- canes: just outside the apron, on the road side of the sidewalk, hooks toward the gate
		for _, dir in { -1, 1 } do
			local cx = door + dir * (FestivePlan.APRON_HALF + 1 + FestivePlan.CANE_R)
			if not near(lamps, cx, FestivePlan.LAMP_BASE + FestivePlan.CANE_R + 1) then
				add("Cane", group, cx, FestivePlan.WALK_Y, sz * (ROAD.outer + 1.6), FestivePlan.CANE_R, -dir, 0)
				table.insert(taken, { cx, FestivePlan.CANE_R })
			end
		end
		local tx = sidewalkX(door, sz, FestivePlan.TREE_R, 1, 24, taken)
		if tx then
			add("Tree", group, tx, FestivePlan.WALK_Y, z, FestivePlan.TREE_R, 0, -sz)
			table.insert(taken, { tx, FestivePlan.TREE_R })
		end
		local sx = sidewalkX(door, sz, FestivePlan.SNOWMAN_R, if tx and tx > door then -1 else 1, 22, taken)
		if sx then
			add("Snowman", group, sx, FestivePlan.WALK_Y, z, FestivePlan.SNOWMAN_R, 0, -sz)
		end
	end

	-- the quay lawns beside the outer paddocks: a snowman between each pair of palm planters
	local stripX = (World.PLOT_SIZE_X * 1.5 + World.PLOT_GAP + ISLAND_X) / 2 -- 1020
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			add("Snowman", "QuayLawns", sx * stripX, FestivePlan.LAWN_Y, sz * 770, FestivePlan.SNOWMAN_R, -sx, 0)
		end
	end
	spotCache = out
	return out
end

-- String lights: one between every two neighbouring lamps 60 apart, never across a paddock gate
-- (where the gate's tree stands under them), on the fence side of the poles, from 12.6 up a pole
-- sagging `sag`.
FestivePlan.STRING_Y = 12.6 -- on the pole, under the arm (13.2) and over the banner bracket (12.1)
FestivePlan.STRING_SAG = 2.6
FestivePlan.STRING_OFF = 0.35 -- fence side of the pole's axis
function FestivePlan.spans(): { Span }
	local out: { Span } = {}
	for _, sz in { 1, -1 } do
		local lamps = FestivePlan.lamps(sz)
		local doors = FestivePlan.doors(sz)
		for i = 1, #lamps - 1 do
			local over = false
			for _, d in doors do
				if d > lamps[i] and d < lamps[i + 1] then
					over = true -- a gate between the two (its tree and snowman stand under the lamps)
				end
			end
			if lamps[i + 1] - lamps[i] < 60.5 and not over then
				table.insert(out, {
					group = if sz == 1 then "PromenadeNorth" else "PromenadeSouth",
					x0 = lamps[i],
					x1 = lamps[i + 1],
					z = sz * (LAMP_Z + FestivePlan.STRING_OFF),
					y = FestivePlan.WALK_Y + 0.1 + FestivePlan.STRING_Y,
					sag = FestivePlan.STRING_SAG,
				})
			end
		end
	end
	return out
end

-- The pit building (Build/Circuit pitBuilding): a big wreath on each end wall's outer face (the
-- walls run the building's depth, x = garageX0 and its east end, 2.4 thick, y up to 14.6) and one
-- beside each bay's paddock door on the paddock-side wall (door 6 wide, its sign 10 wide at 9.5,
-- the team stripe from 12.4): 16 east of the door's middle, centre 6.5 up.
function FestivePlan.wreaths(): { Wreath }
	local pit = Circuit.Pit
	local out: { Wreath } = {}
	local x0 = pit.garageX0
	local x1 = x0 + 6 * pit.garageBay
	local zf, zb = pit.garageFront, pit.garageFront + pit.garageDepth
	local SY = Circuit.SURFACE_Y
	for _, e in { { x0 - 1.2, -1 }, { x1 + 1.2, 1 } } do
		table.insert(out, { group = "PitBuilding", x = e[1] + e[2] * 0.75, y = SY + 7.6, z = (zf + zb) / 2, fx = e[2], fz = 0, d = 7.2 })
	end
	for k = 1, 6 do
		local bx = x0 + (k - 0.5) * pit.garageBay
		table.insert(out, { group = "PitBuilding", x = bx + 16, y = SY + 6.5, z = zb + 0.6, fx = 0, fz = 1, d = 4.6 })
	end
	return out
end

-- The start gantry (Build/Circuit gantry): the cap is 3.0 wide and 0.4 thick at beamY + 1.8, the
-- header box 30 long over the straight sits on it; the garland lies along both cap edges either
-- side of the header, the wreath stands on the header's top, all 19 or more over the track.
function FestivePlan.gantry(): Gantry
	local g = Circuit.Gantry
	local z0, z1 = g.southZ - 1.6, g.northZ + 1.6
	local capTop = g.beamY + 1.8 + 0.2
	local hz0, hz1 = Circuit.STRAIGHT_Z - 15, Circuit.STRAIGHT_Z + 15
	local headerTop = g.beamY + 4.1 + 2.2
	return {
		x = g.x,
		capTop = capTop,
		runs = { { z0 + 0.6, hz0 - 0.4 }, { hz1 + 0.4, z1 - 0.6 } },
		sideX = 1.05,
		wreathY = headerTop + 2.9,
		wreathZ = Circuit.STRAIGHT_Z,
		wreathD = 5.2,
	}
end

return FestivePlan
