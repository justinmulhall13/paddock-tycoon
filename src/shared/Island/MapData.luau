--!strict
-- What the island map (UI/IslandMap) draws, worked out from the island's own data: the land as
-- horizontal strips, the water cuts and islets, the roads as simplified polylines, and the map
-- transform. The map is the island as seen from above, east (+x) to the right: in Roblox's
-- right-handed axes that puts -z at the top, so the spec's "z north" is at the bottom (drawing +z up
-- would mirror the island against what the player sees and turn the heading arrow the wrong way).
-- Pure Luau, so tools/test_island_play.luau checks it offline; the UI turns
-- it into Frames once, the first time the map opens.
--
--   MapData.toMap(x, z) -> (u, v)      0..1 across the map box (Config/IslandPlay.Map); v grows with z
--   MapData.toWorld(u, v) -> (x, z)
--   MapData.land(rows?) -> { Span }    land strips {v0, v1, u0, u1}, from the smoothed outline
--   MapData.water(rows?) -> { Span }   the lagoon and the gorge, drawn over the land
--   MapData.islets() -> { {u, v, r} }  r as a share of the map width
--   MapData.roads(tol?) -> { Line }    {id, kind, bridge, pts = { {u, v} }}
--   MapData.insideLand(x, z) -> boolean   (the outline only; for the checks)
local Island = require("../Config/Island")
local IslandPlay = require("../Config/IslandPlay")
local RoadPath = require("./RoadPath")

local MapData = {}

export type Span = { v0: number, v1: number, u0: number, u1: number }
export type Line = { id: string, kind: string, bridge: boolean, pts: { { number } } }

local M = IslandPlay.Map
local X0, Z0 = M.cx - M.half, M.cz - M.half
local SIZE = M.half * 2

function MapData.toMap(x: number, z: number): (number, number)
	return (x - X0) / SIZE, (z - Z0) / SIZE
end

function MapData.toWorld(u: number, v: number): (number, number)
	return X0 + u * SIZE, Z0 + v * SIZE
end

-- the same smoothing IslandShape uses for the coast (3 Chaikin passes; the coast noise is left out)
local function chaikin(pts: { { number } }, iters: number): { { number } }
	local p = pts
	for _ = 1, iters do
		local q = {}
		local n = #p
		for i = 1, n do
			local a, b = p[i], p[i % n + 1]
			table.insert(q, { 0.75 * a[1] + 0.25 * b[1], 0.75 * a[2] + 0.25 * b[2] })
			table.insert(q, { 0.25 * a[1] + 0.75 * b[1], 0.25 * a[2] + 0.75 * b[2] })
		end
		p = q
	end
	return p
end

local outline: { { number } }? = nil
local function coast(): { { number } }
	local o = outline
	if not o then
		o = chaikin(Island.Land :: any, 3)
		outline = o
	end
	return o :: { { number } }
end

local function crossings(poly: { { number } }, z: number): { number }
	local xs: { number } = {}
	local n = #poly
	for i = 1, n do
		local a, b = poly[i], poly[i % n + 1]
		local za, zb = a[2], b[2]
		if (za <= z and zb > z) or (zb <= z and za > z) then
			table.insert(xs, a[1] + (z - za) / (zb - za) * (b[1] - a[1]))
		end
	end
	table.sort(xs)
	return xs
end

local function strips(polys: { { { number } } }, rows: number): { Span }
	local out: { Span } = {}
	for r = 0, rows - 1 do
		local v0, v1 = r / rows, (r + 1) / rows
		local _, z = MapData.toWorld(0, (v0 + v1) / 2)
		for _, poly in polys do
			local xs = crossings(poly, z)
			for i = 1, #xs - 1, 2 do
				local u0 = MapData.toMap(xs[i], z)
				local u1 = MapData.toMap(xs[i + 1], z)
				if u1 - u0 > 1e-4 then
					table.insert(out, { v0 = v0, v1 = v1, u0 = math.clamp(u0, 0, 1), u1 = math.clamp(u1, 0, 1) })
				end
			end
		end
	end
	return out
end

function MapData.land(rows: number?): { Span }
	return strips({ coast() }, rows or M.landRows)
end

function MapData.water(rows: number?): { Span }
	local cuts = Island.WaterCuts :: any
	return strips({ chaikin(cuts.lagoon.poly, 2), cuts.gorge.poly }, (rows or M.landRows) * 2)
end

function MapData.insideLand(x: number, z: number): boolean
	local xs = crossings(coast(), z)
	local inside = false
	for _, cx in xs do
		if cx < x then
			inside = not inside
		end
	end
	return inside
end

function MapData.islets(): { { number } }
	local out = {}
	for _, i in Island.Islets do
		local u, v = MapData.toMap(i.x, i.z)
		table.insert(out, { u, v, i.r / SIZE })
	end
	return out
end

-- Douglas-Peucker on the 8-stud samples.
local function simplify(xs: { number }, zs: { number }, tol: number): { number }
	local n = #xs
	local keep = table.create(n, false) :: { boolean }
	keep[1], keep[n] = true, true
	local stack = { { 1, n } }
	while #stack > 0 do
		local seg = table.remove(stack) :: { number }
		local a, b = seg[1], seg[2]
		local ax, az, bx, bz = xs[a], zs[a], xs[b], zs[b]
		local dx, dz = bx - ax, bz - az
		local len = math.sqrt(dx * dx + dz * dz)
		local worst, wi = -1, -1
		for i = a + 1, b - 1 do
			local d: number
			if len < 1e-6 then
				d = math.sqrt((xs[i] - ax) ^ 2 + (zs[i] - az) ^ 2)
			else
				d = math.abs((xs[i] - ax) * dz - (zs[i] - az) * dx) / len
			end
			if d > worst then
				worst, wi = d, i
			end
		end
		if worst > tol and wi > 0 then
			keep[wi] = true
			table.insert(stack, { a, wi })
			table.insert(stack, { wi, b })
		end
	end
	local idx: { number } = {}
	for i = 1, n do
		if keep[i] then
			table.insert(idx, i)
		end
	end
	return idx
end

function MapData.roads(tol: number?): { Line }
	local out: { Line } = {}
	for _, p in RoadPath.all() do
		local idx = simplify(p.xs, p.zs, tol or M.roadTolerance)
		local pts = {}
		for _, i in idx do
			local u, v = MapData.toMap(p.xs[i], p.zs[i])
			table.insert(pts, { u, v })
		end
		table.insert(out, { id = p.id, kind = p.kind, bridge = p.kind == "bridge", pts = pts })
	end
	return out
end

return MapData
