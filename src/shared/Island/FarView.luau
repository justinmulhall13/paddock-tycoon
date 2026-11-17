--!strict
--!native
-- Emberfrost Island far view: a coarse triangle mesh of the whole island that the client shows
-- where the real terrain has streamed out (StreamingTargetRadius is 1024, a phone may hold only
-- 256), so a summit, a bridge or a high flight looks out over hills, coast and sea instead of a
-- void with floating mountain silhouettes.
--
-- The mesh is a 256-stud grid over |x|, |z| <= 7424, each cell cut into two triangles on the
-- (i, j) - (i + 1, j + 1) diagonal. A vertex stands at the ground height there, sunk by the worst
-- amount the plain mesh rises over the ground (or over 1 under the water surface, where it is
-- wet) in the four cells round it (sampled every 32 studs, road stations every 8 studs at the
-- centre line and past both kerbs), plus a margin that grows with the cell's relief. So the mesh
-- lies under the real ground and under the sea everywhere: where both are loaded the terrain and
-- the water hide it, and nothing pokes through or floats over a road cut. The server
-- computes it once (IslandBuild, about 216 k height samples, under a second) and publishes it as the StringValue
-- ReplicatedStorage.IslandFar; the client (Controllers/IslandFar) builds local wedges from it.
--
--   FarView.CELL, FarView.HALF, FarView.N (cells per side), FarView.SEA_Y (the far sea plane top)
--   FarView.MATERIALS                    triangle material names, in code order
--   FarView.compute(yield?) -> Data       needs IslandShape.ready()
--   FarView.encode(data) -> string / FarView.decode(s) -> Data
--   FarView.vertex(data, i, j) -> x, y, z (y: the sunk mesh height)
--   FarView.heightAt(data, x, z) -> number? (the mesh under (x, z); nil outside the grid)
--   FarView.drawn(data, ci, cj) -> boolean (cells under the far sea plane or inside the hub are left out)
local Island = require("../Config/Island")
local IslandShape = require("./IslandShape")
local RoadPath = require("./RoadPath")

local FarView = {}

local CELL = 256
local HALF = 7424 -- 29 cells each side of the centre
local N = 2 * HALF // CELL -- 58
local NV = N + 1
local FINE = 32 -- ground samples for the sink
local K = CELL // FINE -- 8
local NF = 2 * HALF // FINE + 1
local SEA_Y = -8 -- the far sea plane top: 5 under the water, so where it shows under real water it is deep
local MARGIN = 6 -- studs under the ground at the worst sampled point of a flat cell
local RELIEF_MARGIN = 0.12 -- more per stud of the largest step between neighbouring samples
local FLOOR = -100 -- lowest vertex
local DEEP = -700 -- landSD under this: open sea bed, not sampled
local DEEP_BED = Island.WATER_Y - Island.Coast.shelfDrop - Island.Coast.deepDrop -- -46
local HUB_X, HUB_Z = Island.Hub.airX, Island.Hub.airZ
local HUB_TOP = -0.2 -- WorldHub's base slab top
local WATER = Island.WATER_Y

FarView.CELL = CELL
FarView.HALF = HALF
FarView.N = N
FarView.SEA_Y = SEA_Y
FarView.MATERIALS = {
	"Grass",
	"LeafyGrass",
	"Ground",
	"Sand",
	"Sandstone",
	"Limestone",
	"Rock",
	"Slate",
	"Snow",
	"Basalt",
	"CrackedLava",
	"Asphalt",
} :: { string }
local CODE: { [string]: number } = {}
for i, m in FarView.MATERIALS do
	CODE[m] = i
end

export type Data = {
	y: { number }, -- NV * NV sunk vertex heights, row j then column i (index j * NV + i + 1)
	ground: { number }, -- NV * NV ground heights at the vertices (the client's streaming probes)
	mats: { number }, -- 2 per cell (index (cj * N + ci) * 2 + 1: the (a, b, d) triangle, + 2: (a, d, c)); 0 = not drawn
}

local function vid(i: number, j: number): number
	return j * NV + i + 1
end

local function cellDrawn(y: { number }, ci: number, cj: number): boolean
	local x0, z0 = -HALF + ci * CELL, -HALF + cj * CELL
	if x0 >= -HUB_X and x0 + CELL <= HUB_X and z0 >= -HUB_Z and z0 + CELL <= HUB_Z then
		return false -- under the hub's part ground (the client's hub slab stands in for it)
	end
	local top = math.max(y[vid(ci, cj)], y[vid(ci + 1, cj)], y[vid(ci, cj + 1)], y[vid(ci + 1, cj + 1)])
	return top > SEA_Y + 0.05
end

-- The plain mesh over a cell at fractional (u, w) in 0..1 from vertex heights a (i, j), b (i + 1, j),
-- c (i, j + 1), d (i + 1, j + 1).
local function interp(a: number, b: number, c: number, d: number, u: number, w: number): number
	if u >= w then
		return a + (b - a) * u + (d - b) * w
	end
	return a + (c - a) * w + (d - c) * u
end

function FarView.compute(yield: (() -> ())?): Data
	assert(IslandShape.ready(), "FarView.compute needs IslandShape.init first")
	local step = yield or function() end
	-- 1. ground every 32 studs (open sea bed is flat, not sampled)
	local fine = buffer.create(NF * NF * 4)
	for j = 0, NF - 1 do
		local z = -HALF + j * FINE
		for i = 0, NF - 1 do
			local x = -HALF + i * FINE
			local h = if IslandShape.landSD(x, z) < DEEP then DEEP_BED else IslandShape.height(x, z)
			if h < -1000 then
				h = HUB_TOP -- inside the hub's part ground (no terrain there): the mesh stays under it
			end
			buffer.writef32(fine, (j * NF + i) * 4, h)
			if i % 32 == 31 then
				step() -- a row is 465 samples: the slicer only yields once its budget is spent
			end
		end
		step()
	end
	local function g(i: number, j: number): number
		return buffer.readf32(fine, (j * NF + i) * 4)
	end
	local ground = table.create(NV * NV, 0) :: { number }
	for j = 0, N do
		for i = 0, N do
			ground[vid(i, j)] = g(i * K, j * K)
		end
	end
	-- 2. road points: the surface 3 under, at the centre line and past both kerbs, every 8 studs
	local roadPts: { [number]: { number } } = {} -- cell index -> x, z, y triples
	for _, p in RoadPath.all() do
		local s = 0
		while true do
			local x, y, z, tx, tz = RoadPath.eval(p, s)
			local half = RoadPath.halfAt(p, s) + 6
			for _, q in { -half, 0, half } do
				local px, pz = x - tz * q, z + tx * q
				local ci, cj = (px + HALF) // CELL, (pz + HALF) // CELL
				if ci >= 0 and cj >= 0 and ci < N and cj < N then
					local key = cj * N + ci
					local list = roadPts[key]
					if not list then
						list = {}
						roadPts[key] = list
					end
					table.insert(list, px)
					table.insert(list, pz)
					table.insert(list, y - 3)
				end
			end
			if s >= p.length then
				break
			end
			s = math.min(p.length, s + 8)
			if s % 256 == 0 then
				step()
			end
		end
		step()
	end
	-- 3. per cell: how far the plain mesh rises over the ground, and the relief margin
	local need = table.create(N * N, 0) :: { number }
	for cj = 0, N - 1 do
		for ci = 0, N - 1 do
			local a, b = ground[vid(ci, cj)], ground[vid(ci + 1, cj)]
			local c, d = ground[vid(ci, cj + 1)], ground[vid(ci + 1, cj + 1)]
			local over, relief = 0, 0
			for jj = 0, K do
				for ii = 0, K do
					local h = g(ci * K + ii, cj * K + jj)
					local m = interp(a, b, c, d, ii / K, jj / K)
					if h > SEA_Y - 1 then
						over = math.max(over, m - h)
					end
					if h < WATER then
						over = math.max(over, m - (WATER - 1)) -- under the water surface where it is wet
					end
					if ii < K then
						relief = math.max(relief, math.abs(g(ci * K + ii + 1, cj * K + jj) - h))
					end
					if jj < K then
						relief = math.max(relief, math.abs(g(ci * K + ii, cj * K + jj + 1) - h))
					end
				end
			end
			local list = roadPts[cj * N + ci]
			if list then
				local x0, z0 = -HALF + ci * CELL, -HALF + cj * CELL
				for k = 1, #list, 3 do
					local u, w = (list[k] - x0) / CELL, (list[k + 1] - z0) / CELL
					over = math.max(over, interp(a, b, c, d, u, w) - list[k + 2])
				end
			end
			need[cj * N + ci + 1] = over + MARGIN + RELIEF_MARGIN * relief
		end
		step()
	end
	-- 4. vertices: the ground, sunk by the most any of the four cells round it needs
	local y = table.create(NV * NV, 0) :: { number }
	for j = 0, N do
		for i = 0, N do
			local sink = 0
			for dj = -1, 0 do
				for di = -1, 0 do
					local ci, cj = i + di, j + dj
					if ci >= 0 and cj >= 0 and ci < N and cj < N then
						sink = math.max(sink, need[cj * N + ci + 1])
					end
				end
			end
			-- quarter-stud steps, always rounded down (deeper)
			y[vid(i, j)] = math.max(math.floor((ground[vid(i, j)] - sink) * 4) / 4, FLOOR)
		end
	end
	-- 5. a material per triangle, from the ground at its centroid
	local mats = table.create(N * N * 2, 0) :: { number }
	for cj = 0, N - 1 do
		for ci = 0, N - 1 do
			if cellDrawn(y, ci, cj) then
				local x0, z0 = -HALF + ci * CELL, -HALF + cj * CELL
				for t = 1, 2 do
					-- centroids: (a, b, d) at (2/3, 1/3), (a, d, c) at (1/3, 2/3)
					local fu, fw = if t == 1 then 2 / 3 else 1 / 3, if t == 1 then 1 / 3 else 2 / 3
					local x, z = x0 + fu * CELL, z0 + fw * CELL
					local h, zone, dist = IslandShape.sample(x, z)
					local fi, fj = math.clamp(math.floor((x + HALF) / FINE + 0.5), 1, NF - 2), math.clamp(math.floor((z + HALF) / FINE + 0.5), 1, NF - 2)
					local gx = (g(fi + 1, fj) - g(fi - 1, fj)) / (2 * FINE)
					local gz = (g(fi, fj + 1) - g(fi, fj - 1)) / (2 * FINE)
					local slope = math.deg(math.atan(math.sqrt(gx * gx + gz * gz)))
					local name = if h < Island.WATER_Y then "Sand" else IslandShape.material(zone, h, slope, x, z, dist)
					mats[(cj * N + ci) * 2 + t] = CODE[name] or CODE.Grass
				end
				step()
			end
		end
		step()
	end
	return { y = y, ground = ground, mats = mats }
end

-- Base-64 digits, 3 per height (quarter studs, offset so -32768..32767 fit), 1 per material.
local DIGITS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local VALUE: { [number]: number } = {}
for i = 1, 64 do
	VALUE[string.byte(DIGITS, i)] = i - 1
end
local OFFSET = 131072

local function put(out: { string }, v: number)
	local n = math.clamp(math.floor(v * 4 + 0.5) + OFFSET, 0, 262143)
	local a, b, c = n // 4096, (n // 64) % 64, n % 64
	table.insert(out, string.sub(DIGITS, a + 1, a + 1) .. string.sub(DIGITS, b + 1, b + 1) .. string.sub(DIGITS, c + 1, c + 1))
end

function FarView.encode(data: Data): string
	local out: { string } = { "F1:" }
	for _, v in data.y do
		put(out, v)
	end
	for _, v in data.ground do
		put(out, v)
	end
	for _, m in data.mats do
		table.insert(out, string.sub(DIGITS, m + 1, m + 1))
	end
	return table.concat(out)
end

function FarView.decode(s: string): Data?
	if string.sub(s, 1, 3) ~= "F1:" or #s ~= 3 + NV * NV * 6 + N * N * 2 then
		return nil
	end
	local pos = 4
	local function take(): number
		local a, b, c = string.byte(s, pos, pos + 2)
		pos += 3
		return ((VALUE[a] or 0) * 4096 + (VALUE[b] or 0) * 64 + (VALUE[c] or 0) - OFFSET) / 4
	end
	local y = table.create(NV * NV, 0) :: { number }
	local ground = table.create(NV * NV, 0) :: { number }
	for k = 1, NV * NV do
		y[k] = take()
	end
	for k = 1, NV * NV do
		ground[k] = take()
	end
	local mats = table.create(N * N * 2, 0) :: { number }
	for k = 1, N * N * 2 do
		mats[k] = VALUE[string.byte(s, pos)] or 0
		pos += 1
	end
	return { y = y, ground = ground, mats = mats }
end

function FarView.vertex(data: Data, i: number, j: number): (number, number, number)
	return -HALF + i * CELL, data.y[vid(i, j)], -HALF + j * CELL
end

function FarView.drawn(data: Data, ci: number, cj: number): boolean
	return data.mats[(cj * N + ci) * 2 + 1] ~= 0
end

function FarView.heightAt(data: Data, x: number, z: number): number?
	local fx, fz = (x + HALF) / CELL, (z + HALF) / CELL
	local ci, cj = math.floor(fx), math.floor(fz)
	if ci < 0 or cj < 0 or ci >= N or cj >= N then
		return nil
	end
	local y = data.y
	return interp(y[vid(ci, cj)], y[vid(ci + 1, cj)], y[vid(ci, cj + 1)], y[vid(ci + 1, cj + 1)], fx - ci, fz - cj)
end

return FarView
