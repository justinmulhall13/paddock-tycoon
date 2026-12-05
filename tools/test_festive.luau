--!strict
-- Christmas dressing (Config/Season, Util/FestivePlan): every decoration's plan footprint stays off
-- the promenade roads, the Grand Prix circuit (and its barriers), the pit lane and the pit
-- building, the paddock gates' aprons, the promenade lamps and hedges, the infield footpaths and
-- palms, the plaza's props (the hub pad and its arrivals, the monument, flags, planters, kiosk,
-- lamps, boards, the showroom) and the quay strips' planters and food trucks; the showroom's
-- presents stay on its floor clear of the turntables' swing. The string lights hang between two
-- real lamps 60 apart, never over a gate, high over the sidewalk; the gantry garland and wreath sit
-- on top of the gantry, high over the track; the pit wreaths sit on clean wall. The snow drives
-- exactly like the grass it covers (Vehicle/VehicleSpecs), and the terrain switch touches only
-- Grass, LeafyGrass and Ground.
-- Run: luau tools/test_festive.luau
local Season = require("../src/shared/Config/Season")
local Island = require("../src/shared/Config/Island")
local World = require("../src/shared/Config/World")
local Circuit = require("../src/shared/Config/Circuit")
local Tracks = require("../src/shared/Config/Tracks")
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")
local FestivePlan = require("../src/shared/Util/FestivePlan")

local failures = 0
local function fail(msg: string)
	failures += 1
	print("FAIL " .. msg)
end

-- ── the switch ──
if Season.GRASS_GRIP ~= VehicleSpecs.SURFACE_GRIP.Grass or Season.GRASS_GRIP ~= VehicleSpecs.SURFACE_GRIP.LeafyGrass then
	fail("Season.GRASS_GRIP is not the grass grip in VehicleSpecs")
end
if Season.GRASS_DRAG ~= VehicleSpecs.SURFACE_DRAG.Grass or Season.LEAFY_DRAG ~= VehicleSpecs.SURFACE_DRAG.LeafyGrass then
	fail("Season.GRASS_DRAG / LEAFY_DRAG are not the grass drags in VehicleSpecs")
end
for name in Season.TerrainColors do
	if name ~= "Grass" and name ~= "LeafyGrass" and name ~= "Ground" then
		fail("Season.TerrainColors recolours " .. name .. " (only Grass, LeafyGrass and Ground go white)")
	end
end
if Season.Christmas then
	for name, c in Season.TerrainColors do
		local got = Island.MaterialColors[name]
		if got[1] ~= c[1] or got[2] ~= c[2] or got[3] ~= c[3] then
			fail("Island.MaterialColors." .. name .. " is not the snow colour")
		end
	end
	if Island.FarView.hubColor ~= Season.FarHubColor then
		fail("Island.FarView.hubColor is not the snowy hub colour")
	end
end

-- ── geometry helpers ──
local function segDist(px: number, pz: number, ax: number, az: number, bx: number, bz: number): number
	local dx, dz = bx - ax, bz - az
	local l2 = dx * dx + dz * dz
	local t = if l2 > 0 then math.clamp(((px - ax) * dx + (pz - az) * dz) / l2, 0, 1) else 0
	local cx, cz = ax + dx * t, az + dz * t
	return math.sqrt((px - cx) ^ 2 + (pz - cz) ^ 2)
end
local function polyDist(px: number, pz: number, pts: { { number } }, closed: boolean): number
	local best = math.huge
	local n = #pts
	for i = 1, (if closed then n else n - 1) do
		local a, b = pts[i], pts[i % n + 1]
		best = math.min(best, segDist(px, pz, a[1], a[2], b[1], b[2]))
	end
	return best
end
-- distance from a circle's centre to a rectangle (0 inside)
local function rectDist(px: number, pz: number, x0: number, x1: number, z0: number, z1: number): number
	local dx = math.max(x0 - px, 0, px - x1)
	local dz = math.max(z0 - pz, 0, pz - z1)
	return math.sqrt(dx * dx + dz * dz)
end

-- ── keep-outs ──
local track = Tracks.expand(Circuit.Track)
local hw = Circuit.Track.width / 2
local TRACK_CLEAR = hw + Circuit.BARRIER_CORNER + 6 -- the barrier line and a little run behind it
local pitPts: { { number } } = {}
for _, p in Circuit.Pit.points do
	table.insert(pitPts, { p[1], p[2] })
end
local PIT_CLEAR = Circuit.Pit.width / 2 + 6
local pit = Circuit.Pit
local pitX0, pitX1 = pit.garageX0, pit.garageX0 + 6 * pit.garageBay
local ROAD = World.PaddockRoad

type Rect = { name: string, x0: number, x1: number, z0: number, z1: number }
local rects: { Rect } = {}
local function rect(name: string, x0: number, x1: number, z0: number, z1: number)
	table.insert(rects, { name = name, x0 = math.min(x0, x1), x1 = math.max(x0, x1), z0 = math.min(z0, z1), z1 = math.max(z0, z1) })
end
for _, sz in { 1, -1 } do
	rect("promenade road", -World.ISLAND_X, World.ISLAND_X, sz * ROAD.inner, sz * ROAD.outer)
	for _, d in FestivePlan.doors(sz) do
		-- the gate's apron on the sidewalk and the gate itself (the fence gap and its pillars)
		rect("paddock gate", d - FestivePlan.APRON_HALF, d + FestivePlan.APRON_HALF, sz * ROAD.outer, sz * (World.ROW_EDGE + 12))
	end
	for _, h in FestivePlan.hedges(sz) do
		rect("promenade hedge", h[1], h[2], sz * FestivePlan.HEDGE_Z[1], sz * FestivePlan.HEDGE_Z[2])
	end
	-- the plots themselves (fences at |z| 430.5 inward)
	local plotHalf = 1.5 * World.PLOT_SIZE_X + World.PLOT_GAP -- 1000: the outer plots' far fences
	rect("plot", -plotHalf, plotHalf, sz * (World.ROW_EDGE + 0.2), sz * World.ISLAND_Z)
end
rect("pit building", pitX0 - 1.2, pitX1 + 1.2, pit.garageFront - 5, pit.garageFront + pit.garageDepth + 30)
local w = Circuit.BRIDGE_WIDTH
rect("north footpath", -w / 2, w / 2, Circuit.Plaza.z1, 226)
rect("south footpath", 330 - w / 2, 330 + w / 2, -224, -80)
rect("south footpath", Circuit.Plaza.x1, 330 + w / 2, -80, -80 + w)
rect("paddock footpath", -w / 2, w / 2, pit.garageFront + pit.garageDepth + 30, Circuit.Plaza.z0)
rect("Robux Showroom", -124, -54, -42, 42)

type Disc = { name: string, x: number, z: number, r: number }
local discs: { Disc } = {}
local function disc(name: string, x: number, z: number, r: number)
	table.insert(discs, { name = name, x = x, z = z, r = r })
end
-- the plaza (Build/WorldHub; tools/check_circuit.luau's list) and the hub
local H = Circuit.Hub
disc("monument dais", 0, 0, 24)
for _, sx in { -1, 1 } do
	for _, sz in { -1, 1 } do
		disc("plaza planter", sx * 40, sz * 62, 6)
		disc("plaza lamp", sx * (Circuit.Plaza.x1 - 14), sz * (Circuit.Plaza.z1 - 4), 1)
	end
end
disc("daily kiosk", 0, -62, 12)
for _, deg in { -165, -145, -125, -55, -35, -15 } do
	local r = math.rad(deg)
	disc("team flag", math.cos(r) * 36, math.sin(r) * 36, 1)
end
disc("RACE LOBBY pad", H.x, H.z, H.padRadius + 2)
-- palms (Build/WorldHub paths) and the quay strips' planters, trucks and cafe tables
for _, z in { 130, 175 } do
	for _, sx in { -1, 1 } do
		disc("palm", sx * 14, z, 2.5)
	end
end
for _, p in { { 345, -130 }, { 345, -170 }, { 190, -96 }, { 260, -96 } } do
	disc("palm", p[1], p[2], 2.5)
end
local stripX = (World.PLOT_SIZE_X * 1.5 + World.PLOT_GAP + World.ISLAND_X) / 2
for _, sx in { -1, 1 } do
	for _, sz in { -1, 1 } do
		for _, az in { 700, 840 } do
			disc("quay planter", sx * stripX, sz * az, 6)
		end
	end
end
for _, t in { { -1, 600 }, { 1, 560 }, { -1, -560 }, { 1, -600 } } do
	disc("food truck", t[1] * (World.ISLAND_X - 10), t[2], 10)
	for _, dz in { -7, 7 } do
		disc("cafe table", t[1] * (stripX - 8), t[2] + dz, 4.5)
	end
end
for _, sz in { 1, -1 } do
	for _, x in FestivePlan.lamps(sz) do
		disc("promenade lamp", x, sz * FestivePlan.LAMP_Z, FestivePlan.LAMP_BASE + 0.5)
	end
end

-- the plaza boards (24-wide frames across their facing) as segments
local boardSegs: { { number } } = {}
for _, b in Circuit.PlazaBoards do
	local fx, fz = b.face[1] - b.at[1], b.face[2] - b.at[2]
	local n = math.sqrt(fx * fx + fz * fz)
	local rx, rz = -fz / n, fx / n
	table.insert(boardSegs, { b.at[1] - rx * 12.2, b.at[2] - rz * 12.2, b.at[1] + rx * 12.2, b.at[2] + rz * 12.2 })
end

local MARGIN = 1 -- open ground between a decoration's footprint and anything it must keep off
local spots = FestivePlan.spots()
local kinds: { [string]: number } = {}
for _, s in spots do
	kinds[s.kind] = (kinds[s.kind] or 0) + 1
	local where = ("%s %s at (%.1f, %.1f)"):format(s.group, s.kind, s.x, s.z)
	if math.abs(s.x) + s.r > World.ISLAND_X or math.abs(s.z) + s.r > World.ISLAND_Z then
		fail(where .. " is off the island")
	end
	local dt = polyDist(s.x, s.z, track, true)
	if dt < TRACK_CLEAR + s.r then
		fail(("%s is %.1f from the circuit's centreline (keep %.1f)"):format(where, dt, TRACK_CLEAR + s.r))
	end
	local dp = polyDist(s.x, s.z, pitPts, false)
	if dp < PIT_CLEAR + s.r then
		fail(("%s is %.1f from the pit lane (keep %.1f)"):format(where, dp, PIT_CLEAR + s.r))
	end
	for _, r in rects do
		if s.group == "Showroom" and r.name == "Robux Showroom" then
			continue
		end
		local d = rectDist(s.x, s.z, r.x0, r.x1, r.z0, r.z1)
		if d < s.r + (if r.name == "promenade road" or r.name == "plot" then 0.3 else MARGIN) then
			fail(("%s reaches the %s (%.1f off it, radius %.1f)"):format(where, r.name, d, s.r))
		end
	end
	for _, c in discs do
		local d = math.sqrt((s.x - c.x) ^ 2 + (s.z - c.z) ^ 2)
		if d < s.r + c.r + MARGIN then
			fail(("%s is %.1f from the %s at (%.0f, %.0f)"):format(where, d - s.r - c.r, c.name, c.x, c.z))
		end
	end
	for _, b in boardSegs do
		local d = segDist(s.x, s.z, b[1], b[2], b[3], b[4]) - 1
		if d < s.r + 3 then
			fail(("%s is %.1f from a plaza leaderboard"):format(where, d - s.r))
		end
	end
	-- the hub's arrivals look at the three boards: nothing stands between the pad and a board
	if s.group == "Plaza" then
		for _, b in Circuit.PlazaBoards do
			local d = segDist(s.x, s.z, H.x, H.z, b.at[1], b.at[2])
			if d < s.r + H.spread then
				fail(("%s stands between the hub and the %s board"):format(where, b.title))
			end
		end
	end
	-- the showroom's piles: on its floor, clear of the turntables and the cars turning on them
	if s.group == "Showroom" then
		if s.x - s.r < -123 or s.x + s.r > -63 or math.abs(s.z) + s.r > 38.8 then
			fail(where .. " is off the showroom floor")
		end
		for _, tz in { -18, 18 } do
			local d = math.sqrt((s.x + 91) ^ 2 + (s.z - tz) ^ 2)
			if d < 13.5 + s.r then
				fail(("%s is in the turntable's swing (%.1f from its middle)"):format(where, d))
			end
		end
	end
	-- the gate clusters stand on the fence-side sidewalk
	if s.group:sub(1, 4) == "Plot" then
		if math.abs(s.z) - s.r < ROAD.outer + 0.3 or math.abs(s.z) + s.r > World.ROW_EDGE then
			fail(where .. " is not on the fence-side sidewalk")
		end
	end
end
-- decorations keep off each other too
for i = 1, #spots do
	for j = i + 1, #spots do
		local a, b = spots[i], spots[j]
		local d = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
		if d < a.r + b.r + 0.5 then
			fail(("%s %s and %s %s overlap"):format(a.group, a.kind, b.group, b.kind))
		end
	end
end
for _, s in World.Plots do
	local trees = 0
	for _, sp in spots do
		if sp.group == "Plot" .. s.index and sp.kind == "Tree" then
			trees += 1
		end
	end
	if trees ~= 1 then
		fail(("plot %d's gate has %d trees (want 1)"):format(s.index, trees))
	end
end

-- ── string lights ──
local spans = FestivePlan.spans()
for _, sp in spans do
	local sz = if sp.z > 0 then 1 else -1
	local lamps = FestivePlan.lamps(sz)
	if not table.find(lamps, sp.x0) or not table.find(lamps, sp.x1) then
		fail(("string at x %.0f..%.0f does not hang between two lamps"):format(sp.x0, sp.x1))
	end
	if math.abs(sp.x1 - sp.x0 - 60) > 0.5 then
		fail(("string at x %.0f..%.0f spans %.0f (lamps are 60 apart)"):format(sp.x0, sp.x1, sp.x1 - sp.x0))
	end
	for _, d in FestivePlan.doors(sz) do
		if sp.x0 < d + FestivePlan.APRON_HALF and sp.x1 > d - FestivePlan.APRON_HALF then
			fail(("string at x %.0f..%.0f hangs over the gate at %.0f"):format(sp.x0, sp.x1, d))
		end
	end
	local low = sp.y - sp.sag - 0.32 - 0.25 -- the lowest bulb's bottom
	if low < FestivePlan.WALK_Y + 9 then
		fail(("string at x %.0f..%.0f hangs down to %.1f"):format(sp.x0, sp.x1, low))
	end
	if math.abs(math.abs(sp.z) - FestivePlan.LAMP_Z) > 0.5 then
		fail("string not on the lamp line")
	end
	for _, s in spots do
		if (s.kind == "Tree" or s.kind == "GiantTree") and s.x + s.r > sp.x0 and s.x - s.r < sp.x1 and math.abs(s.z - sp.z) < s.r + 1 then
			fail(("string at x %.0f..%.0f hangs into the %s tree"):format(sp.x0, sp.x1, s.group))
		end
	end
end
if #spans < 40 then
	fail(("only %d strings of lights along the promenades"):format(#spans))
end

-- ── the gantry ──
local g = FestivePlan.gantry()
local trackTop = Circuit.SURFACE_Y
if g.capTop < Circuit.Gantry.beamY + 1.9 or g.capTop - trackTop < 18 then
	fail("the gantry garland is not on the cap, high over the track")
end
for _, run in g.runs do
	if run[2] > Circuit.STRAIGHT_Z - 15 and run[1] < Circuit.STRAIGHT_Z + 15 then
		fail("the gantry garland runs under the header box")
	end
	if run[1] < Circuit.Gantry.southZ - 1.6 or run[2] > Circuit.Gantry.northZ + 1.6 then
		fail("the gantry garland runs off the beam")
	end
end
if g.wreathY - g.wreathD / 2 < Circuit.Gantry.beamY + 4.1 + 2.2 - 0.3 then
	fail("the gantry wreath sinks into the header box")
end

-- ── pit wreaths ──
local SY = Circuit.SURFACE_Y
for _, wr in FestivePlan.wreaths() do
	local r = wr.d / 2
	if wr.fz == 0 then
		-- an end wall: the whole ring on the wall face (depth zf..zb, height SY..14.6)
		if wr.z - r < pit.garageFront + 1 or wr.z + r > pit.garageFront + pit.garageDepth - 1 or wr.y - r < SY + 1 or wr.y + r > 14.6 - 1 then
			fail(("end wall wreath at (%.1f, %.1f, %.1f) runs off the wall"):format(wr.x, wr.y, wr.z))
		end
	else
		-- paddock side: clear of the bay's door (6 wide), sign (10 wide, 8.5..10.5) and stripe (from 12.4)
		local k = math.floor((wr.x - pitX0) / pit.garageBay)
		local bx = pitX0 + (k + 0.5) * pit.garageBay
		if math.abs(wr.x - bx) - r < 5 + 1 or wr.y + r > SY + 12.4 - 1 or wr.y - r < SY + 1 then
			fail(("paddock-side wreath at (%.1f, %.1f) crowds the door, sign or stripe"):format(wr.x, wr.y))
		end
		if math.abs(wr.x - bx) + r > pit.garageBay / 2 - 1 then
			fail(("paddock-side wreath at (%.1f, %.1f) crosses into the next bay"):format(wr.x, wr.y))
		end
	end
end

local summary = {}
for k, n in kinds do
	table.insert(summary, ("%d %s"):format(n, k))
end
table.sort(summary)
print(("festive plan: %s; %d strings of lights; %d wreaths"):format(table.concat(summary, ", "), #spans, #FestivePlan.wreaths()))
if failures > 0 then
	print(("%d failure(s)"):format(failures))
	error("test_festive failed")
end
print("test_festive OK")
