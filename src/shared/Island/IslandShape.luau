--!strict
--!native
-- Emberfrost Island ground: one deterministic height function shared by the terrain generator
-- (server), the drive safety net (client), resets (server) and the offline tools.
--
--   IslandShape.landSD(x, z)          signed distance to the coastline (+ inland), coast noise in
--   IslandShape.natural(x, z)         h, zone, landSD: the ground before faces, roads and the hub
--   IslandShape.sample(x, z, pieces?) h, zone, landSD: the final ground the generator writes
--   IslandShape.height(x, z)          sample's h
--   IslandShape.material(zone, h, slopeDeg, x, z, d)  terrain material name for a column
--   IslandShape.init(yield?) / ready() build the coast grids (clients pass a yield; see init)
--   IslandShape.inHub(x, z)           column centre inside the quay walls' inner faces (Air only)
--   IslandShape.isWater(x, z)         final ground under the sea surface (never in the hub)
--   IslandShape.lavaAt(x, y, z)       a point in the crater's lava lake
--   IslandShape.wallAt(path, s, side) crib wall beside a road: needed, top, foot, step
--   IslandShape.boxBed(ax, az, nat)   the harbour bed round the hub (|x|, |z|, natural ground)
--   IslandShape.regionAt(x, z)        the Island.Regions entry for a point (Open Sea off the island)
--   IslandShape.gateBay(g, b)         x, y, z, heading of spawn bay b on gate g
--   IslandShape.gateForPlot(i)        the gate index a plot's Roam cars start from (nil: any)
--
-- Pure Luau: only math.noise and plain tables, so `luau tools/...` runs it unchanged.
-- Heights are in studs; the terrain surface the generator writes lands on h (occupancy rule
-- clamp((h - 2 - yBottom) / 4, 0, 1) per 4-stud voxel).

local Island = require("../Config/Island")

local IslandShape = {}

local W = Island.WATER_Y
local NONE = -1e9
local NOISE_K = 0.78 -- math.noise std 0.273 -> the prototype's 0.214
local SEED_K = (Island.SEED % 1000) * 0.0137 + 0.5

IslandShape.Zone = table.freeze({
	Land = 0,
	Hub = 1,
	Road = 2,
	Verge = 3,
	Trail = 4,
	Volcano = 5,
	Crater = 6,
	Lava = 7,
	MesaTop = 8,
	MesaCliff = 9,
	Headland = 10,
	Plaza = 11,
	Sea = 12,
	Harbour = 13,
	Lagoon = 14,
	Gorge = 15,
	Cut = 16,
	Fill = 17,
	Islet = 18,
	Bridge = 19,
	Wall = 20,
})
local Z = IslandShape.Zone

local function clamp01(t: number): number
	if t < 0 then
		return 0
	elseif t > 1 then
		return 1
	end
	return t
end

local function ss(e0: number, e1: number, x: number): number
	local t = clamp01((x - e0) / (e1 - e0))
	return t * t * (3 - 2 * t)
end
IslandShape.smoothstep = ss

local function noise(x: number, z: number, k: number): number
	return math.noise(x, z, k) * NOISE_K
end

-- fbm: roughly -1..1 (the prototype's scaling)
local function fbm(x: number, z: number, scale: number, octaves: number, off: number): number
	local tot, amp, f, norm = 0, 1, 1 / scale, 0
	for o = 0, octaves - 1 do
		tot += amp * noise(x * f + off + 17.3 * o + 0.137, z * f - off + 41.9 * o + 0.291, SEED_K + 3.1 * o)
		norm += amp
		amp *= 0.5
		f *= 2
	end
	return tot / norm * 1.6
end

-- ridged: 0..1, ridges near 1
local function ridged(x: number, z: number, scale: number, octaves: number, off: number): number
	local tot, amp, f, norm, w = 0, 1, 1 / scale, 0, 1
	for o = 0, octaves - 1 do
		local n = 1 - math.abs(noise(x * f + off + 91.7 * o + 0.311, z * f + off - 13.1 * o + 0.173, SEED_K + 7.7 + 2.3 * o) * 1.45)
		n = clamp01(n)
		n *= n
		tot += amp * n * w
		w = clamp01(n * 1.6)
		norm += amp
		amp *= 0.5
		f *= 2.05
	end
	return tot / norm
end

local function smax(a: number, b: number, k: number): number
	local hh = math.max(k - math.abs(a - b), 0) / k
	return math.max(a, b) + hh * hh * k * 0.25
end

-- A landform joined to the ground by a smooth max that fades in with the landform's own field f
-- (0 outside it): the bump's width k grows from 0 to K while f rises 0..FADE, and the landform's
-- height b eases up from under the ground (W - 1) while f rises 0..1. Gating the join at f > 1
-- switched the bump on all at once there, a step of up to K / 4 across the ground.
local JOIN_K, JOIN_FADE = 40, 8
local function joinField(a: number, b: number, f: number): number
	if f <= 0 then
		return a
	end
	local bb = if f < 1 then (W - 1) + (b - (W - 1)) * ss(0, 1, f) else b
	local k = JOIN_K * ss(0, JOIN_FADE, f)
	if k <= 1e-6 then
		return math.max(a, bb)
	end
	return smax(a, bb, k)
end

-- ---------------------------------------------------------------------------------------------
-- Polygon signed distance: a 32-stud grid of exact distances to the Chaikin-smoothed outline,
-- built once on first use (about 0.3 s), read bilinearly.
-- ---------------------------------------------------------------------------------------------
type SDGrid = {
	x0: number,
	z0: number,
	cell: number,
	nx: number,
	nz: number,
	cap: number,
	v: { number },
	poly: { { number } },
}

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

local function buildGrid(poly: { { number } }, cell: number, cap: number, yield: (() -> ())?): SDGrid
	local P = chaikin(poly, 3)
	local minx, minz, maxx, maxz = math.huge, math.huge, -math.huge, -math.huge
	for _, p in P do
		minx = math.min(minx, p[1])
		maxx = math.max(maxx, p[1])
		minz = math.min(minz, p[2])
		maxz = math.max(maxz, p[2])
	end
	local x0 = math.floor((minx - cap) / cell) * cell
	local z0 = math.floor((minz - cap) / cell) * cell
	local nx = math.ceil((maxx + cap - x0) / cell) + 1
	local nz = math.ceil((maxz + cap - z0) / cell) + 1
	local v = table.create(nx * nz, cap)
	local n = #P
	for i = 1, n do
		if yield ~= nil and i % 16 == 0 then
			yield()
		end
		local a, b = P[i], P[i % n + 1]
		local ax, az, bx, bz = a[1], a[2], b[1], b[2]
		local dx, dz = bx - ax, bz - az
		local L2 = dx * dx + dz * dz
		local i0 = math.max(0, math.floor((math.min(ax, bx) - cap - x0) / cell))
		local i1 = math.min(nx - 1, math.ceil((math.max(ax, bx) + cap - x0) / cell))
		local j0 = math.max(0, math.floor((math.min(az, bz) - cap - z0) / cell))
		local j1 = math.min(nz - 1, math.ceil((math.max(az, bz) + cap - z0) / cell))
		for j = j0, j1 do
			local pz = z0 + j * cell
			local row = j * nx + 1
			for ii = i0, i1 do
				local px = x0 + ii * cell
				local t = if L2 > 0 then ((px - ax) * dx + (pz - az) * dz) / L2 else 0
				if t < 0 then
					t = 0
				elseif t > 1 then
					t = 1
				end
				local qx, qz = px - (ax + t * dx), pz - (az + t * dz)
				local dd = math.sqrt(qx * qx + qz * qz)
				local k = row + ii
				if dd < v[k] then
					v[k] = dd
				end
			end
		end
	end
	-- sign: inside nodes positive (even-odd crossings along each row)
	for j = 0, nz - 1 do
		if yield ~= nil and j % 32 == 0 then
			yield()
		end
		local pz = z0 + j * cell
		local xs = {}
		for i = 1, n do
			local a, b = P[i], P[i % n + 1]
			if (a[2] > pz) ~= (b[2] > pz) then
				table.insert(xs, a[1] + (pz - a[2]) / (b[2] - a[2]) * (b[1] - a[1]))
			end
		end
		table.sort(xs)
		local row = j * nx + 1
		local k = 1
		while k + 1 <= #xs do
			local ia = math.max(0, math.ceil((xs[k] - x0) / cell))
			local ib = math.min(nx - 1, math.floor((xs[k + 1] - x0) / cell))
			for ii = ia, ib do
				v[row + ii] = -v[row + ii]
			end
			k += 2
		end
	end
	-- stored as "outside negative": flip so inside is positive
	for k = 1, #v do
		v[k] = -v[k]
	end
	return { x0 = x0, z0 = z0, cell = cell, nx = nx, nz = nz, cap = cap, v = v, poly = P }
end

local function gridSD(g: SDGrid, x: number, z: number): number
	local fx = (x - g.x0) / g.cell
	local fz = (z - g.z0) / g.cell
	if fx < 0 or fz < 0 or fx >= g.nx - 1 or fz >= g.nz - 1 then
		return -g.cap
	end
	local i, j = math.floor(fx), math.floor(fz)
	local tx, tz = fx - i, fz - j
	local k = j * g.nx + i + 1
	local v = g.v
	local a = v[k] + (v[k + 1] - v[k]) * tx
	local b = v[k + g.nx] + (v[k + g.nx + 1] - v[k + g.nx]) * tx
	return a + (b - a) * tz
end

local landGrid: SDGrid? = nil
local gorgeGrid: SDGrid? = nil
local lagoonGrid: SDGrid? = nil

local function build(yield: (() -> ())?)
	if landGrid == nil then
		local lg = buildGrid(Island.Land, 32, 1600, yield)
		local gg = buildGrid(Island.WaterCuts.gorge.poly, 8, 120, yield)
		local lag = buildGrid(Island.WaterCuts.lagoon.poly, 16, 300, yield)
		if landGrid == nil then
			landGrid, gorgeGrid, lagoonGrid = lg, gg, lag
		end
	end
end
local function grids(): (SDGrid, SDGrid, SDGrid)
	if landGrid == nil then
		build(nil)
	end
	return landGrid :: SDGrid, gorgeGrid :: SDGrid, lagoonGrid :: SDGrid
end
-- Builds the coast distance grids (about 0.15 s with native code on a server, about 1 s interpreted on
-- a client). Clients pass a yield (for example function() task.wait() end) so the build spreads over
-- frames; call it once from a task before the first height, isWater or regionAt query.
function IslandShape.init(yield: (() -> ())?)
	build(yield)
end
function IslandShape.ready(): boolean
	return landGrid ~= nil
end

-- the smoothed outline polylines (for previews and checks)
function IslandShape.outline(): { { number } }
	local g = grids()
	return g.poly
end

-- ---------------------------------------------------------------------------------------------
-- Natural ground
-- ---------------------------------------------------------------------------------------------
local C = Island.Coast
local Hub = Island.Hub

local function coastPin(x: number, z: number): number
	local k = 1
	for _, p in C.pins do
		local dx, dz = x - p[1], z - p[2]
		local d = math.sqrt(dx * dx + dz * dz)
		if d < p[3] then
			k = math.min(k, ss(p[3] * 0.35, p[3], d))
		end
	end
	-- the hub water box and the gate plazas
	local ex = math.max(math.abs(x) - Hub.waterHalfX - 200, 0)
	local ez = math.max(math.abs(z) - Hub.waterHalfZ, 0)
	local e = math.sqrt(ex * ex + ez * ez)
	k = math.min(k, ss(0, Hub.noisePin, e))
	return k
end

function IslandShape.landSD(x: number, z: number): number
	local lg = grids()
	local d = gridSD(lg, x, z)
	if d > -1500 and d < 1500 then
		local k = coastPin(x, z)
		if k > 0 then
			d += C.noiseAmp * fbm(x, z, C.noiseScale, 4, 3.0) * k
		end
	end
	return d
end

-- precomputed peak and ridge constants
type PeakC = { x: number, z: number, h: number, r: number, r2: number, p: number, rough: number, roughScale: number }
local PEAKS: { PeakC } = {}
for _, p in Island.Peaks do
	table.insert(PEAKS, { x = p.x, z = p.z, h = p.h, r = p.r, r2 = p.r * p.r, p = p.p, rough = p.rough or 0, roughScale = p.roughScale or 300 })
end
type SegC = { ax: number, az: number, ah: number, dx: number, dz: number, dh: number, L2: number }
type RidgeC = { segs: { SegC }, w: number, p: number, minx: number, maxx: number, minz: number, maxz: number }
local RIDGES: { RidgeC } = {}
for _, r in Island.Ridges do
	local segs = {}
	local minx, minz, maxx, maxz = math.huge, math.huge, -math.huge, -math.huge
	for i = 1, #r.spine - 1 do
		local a, b = r.spine[i], r.spine[i + 1]
		table.insert(segs, {
			ax = a[1],
			az = a[2],
			ah = a[3],
			dx = b[1] - a[1],
			dz = b[2] - a[2],
			dh = b[3] - a[3],
			L2 = (b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2,
		})
	end
	for _, s in r.spine do
		minx = math.min(minx, s[1])
		maxx = math.max(maxx, s[1])
		minz = math.min(minz, s[2])
		maxz = math.max(maxz, s[2])
	end
	table.insert(RIDGES, { segs = segs, w = r.w, p = r.p, minx = minx - r.w, maxx = maxx + r.w, minz = minz - r.w, maxz = maxz + r.w })
end

-- the two tallest mountain features, merged by a smooth max (k 60)
local function peakField(x: number, z: number): number
	local m1, m2 = 0, 0
	for _, p in PEAKS do
		local dx, dz = x - p.x, z - p.z
		local d2 = dx * dx + dz * dz
		if d2 < p.r2 then
			local f = (1 - math.sqrt(d2) / p.r) ^ p.p * p.h
			if p.rough > 0 then
				-- spurs and gullies: the ground between the ridged noise's ridges sinks by up to rough
				f *= 1 - p.rough * (1 - ridged(x, z, p.roughScale, 3, 9.0))
			end
			if f > m1 then
				m2 = m1
				m1 = f
			elseif f > m2 then
				m2 = f
			end
		end
	end
	for _, r in RIDGES do
		if x > r.minx and x < r.maxx and z > r.minz and z < r.maxz then
			local best = 0
			for _, s in r.segs do
				local t = ((x - s.ax) * s.dx + (z - s.az) * s.dz) / s.L2
				if t < 0 then
					t = 0
				elseif t > 1 then
					t = 1
				end
				local qx, qz = x - (s.ax + t * s.dx), z - (s.az + t * s.dz)
				local d = math.sqrt(qx * qx + qz * qz)
				if d < r.w then
					local f = (s.ah + t * s.dh) * (1 - d / r.w) ^ r.p
					if f > best then
						best = f
					end
				end
			end
			if best > m1 then
				m2 = m1
				m1 = best
			elseif best > m2 then
				m2 = best
			end
		end
	end
	local k = 60
	local g = 0.5 * (math.sqrt((m1 - m2) ^ 2 + k * k) - (m1 - m2))
	return m1 + g * ss(0, k, m2)
end

local V = Island.Volcano
local NOTCHES = {}
for _, n in V.notches do
	table.insert(NOTCHES, { a = math.rad(n.bearing), y = n.y, w = n.width })
end

-- returns h (0 outside the cone), r
local function volcanoField(x: number, z: number): (number, number)
	local dx, dz = x - V.x, z - V.z
	local r = math.sqrt(dx * dx + dz * dz)
	if r >= V.baseR then
		return 0, r
	end
	local th = math.atan2(dz, dx)
	local h
	if r >= V.rimR then
		local t = clamp01((V.baseR - r) / (V.baseR - V.rimR))
		h = V.rim * t ^ V.flankExp
		-- the gully wobble's noise is blended across the bearing seam at +-pi (west), where th jumps
		-- by 2 pi and the noise with it
		local wob = noise(r / 300, th, SEED_K + 50)
		local seam = ss(math.pi - 0.3, math.pi, math.abs(th)) * 0.5
		if seam > 0 then
			local th2 = th - (if th > 0 then 2 * math.pi else -2 * math.pi)
			wob += (noise(r / 300, th2, SEED_K + 50) - wob) * seam
		end
		h *= 1 + V.gullyDepth * math.sin(V.gullies * th + 2.0 * wob) * (1 - t)
	else
		local inner = r / V.rimR
		h = V.floor + (V.rim - V.floor) * ss(0.62, 1.0, inner) ^ 1.2
		if inner < V.lakeFrac then
			h = V.lake + (V.floor - V.lake) * ss(V.lakeFrac - 0.1, V.lakeFrac, inner)
		end
	end
	if r >= V.rimR * 0.45 then
		for _, n in NOTCHES do
			local da = th - n.a
			da = math.abs(math.atan2(math.sin(da), math.cos(da)))
			local nk = ss(n.w, 0, da) * ss(V.rimR * 0.45, V.rimR, r) * ss(V.rimR * 2.4, V.rimR * 1.05, r)
			if nk > 0 then
				h -= nk * math.max(h - n.y, 0)
			end
		end
	end
	return h, r
end

local M = Island.Mesa
local MC, MS = math.cos(math.rad(M.rot)), math.sin(math.rad(M.rot))
local MESA_REACH = (1 + M.cliff / M.a + 1.3) * M.a

-- returns h (0 outside), q (elliptic radius, 1 = cliff top edge)
local function mesaField(x: number, z: number): (number, number)
	local rx, rz = x - M.x, z - M.z
	if rx * rx + rz * rz > MESA_REACH * MESA_REACH then
		return 0, 99
	end
	local lx = rx * MC + rz * MS
	local lz = -rx * MS + rz * MC
	local q = math.sqrt((lx / M.a) ^ 2 + (lz / M.b) ^ 2)
	local rough = 6 * noise(x / 260, z / 260, SEED_K + 60)
	local top = M.top * (1 - M.dish * q * q) + rough
	local cw = M.cliff / M.a
	local cliff = top * (1 - ss(1.0, 1.0 + cw, q))
	local apron = M.apron * (1 - ss(1.0 + cw, 1.0 + cw + 0.55, q))
	local h = math.max(cliff, apron)
	if q > 1 then
		-- the back slope starts at the rim's own height (M.top at the rim stood a step over it)
		local east = ss(-0.15, 0.55, lx / math.max(math.sqrt(lx * lx + lz * lz), 1))
		local back = (M.top * (1 - M.dish) + rough) * clamp01(1 - (q - 1) / 1.25) ^ 1.05
		h = math.max(h, back * east)
	end
	return h, q
end

type TableC = {
	x: number,
	z: number,
	top: number,
	a: number,
	b: number,
	c: number,
	s: number,
	cw: number,
	ap: number,
	reach: number,
	r2: number,
}
local TABLES: { TableC } = {}
for _, t in Island.Tables do
	local cw = t.cliff / t.a
	local reach = 1.0 + cw + 2 * t.apron / t.a + 0.01
	table.insert(TABLES, {
		x = t.x,
		z = t.z,
		top = t.top,
		a = t.a,
		b = t.b,
		c = math.cos(math.rad(t.rot)),
		s = math.sin(math.rad(t.rot)),
		cw = cw,
		ap = t.apron / t.a,
		reach = reach,
		r2 = (reach * math.max(t.a, t.b) + 1) ^ 2, -- bounding circle of q < reach (a cheap reject)
	})
end

local function tablesField(x: number, z: number): number
	local out = NONE
	for _, t in TABLES do
		local rx, rz = x - t.x, z - t.z
		if rx * rx + rz * rz >= t.r2 then
			continue
		end
		local lx = rx * t.c + rz * t.s
		local lz = -rx * t.s + rz * t.c
		local q = math.sqrt((lx / t.a) ^ 2 + (lz / t.b) ^ 2)
		if q < t.reach then
			local h = t.top * (1 - ss(1.0, 1.0 + t.cw, q))
			if t.ap > 0 then
				h = math.max(h, t.top * 0.55 * (1 - ss(1.0 + t.cw, 1.0 + t.cw + t.ap, q)))
			end
			if h > out then
				out = h
			end
		end
	end
	return out
end

local GORGE = Island.WaterCuts.gorge
local LAGOON = Island.WaterCuts.lagoon
local LAGOON_SHELF = 36
-- squared reach of each islet (a cheap reject before the square root)
local ISLET_R2: { [Island.Islet]: number } = {}
for _, il in Island.Islets do
	ISLET_R2[il] = (il.r * 2.2 + 1) ^ 2
end

-- natural ground: h, zone, landSD
function IslandShape.natural(x: number, z: number): (number, number, number)
	local _, gg, lg = grids()
	local d = IslandShape.landSD(x, z)
	local zone = Z.Land

	local bed = W - C.shelfDrop * ss(0, C.shelfWidth, -d) - C.deepDrop * ss(C.shelfWidth, C.deepWidth, -d)
	if d < -1400 then
		-- open sea far from land: the bed only (islets below)
		local h = bed
		zone = Z.Sea
		for _, il in Island.Islets do
			local dx, dz = x - il.x, z - il.z
			local r2 = dx * dx + dz * dz
			if r2 >= ISLET_R2[il] then
				continue
			end
			local r = math.sqrt(r2)
			if r < il.r * 2.2 then
				local hi
				if r < il.r then
					hi = W + (il.h + 3) * (1 - r / il.r) ^ 0.7 * (0.85 + 0.3 * ridged(x, z, 200, 3, 5.0))
				else
					hi = W - 8 * ss(il.r, il.r * 1.2, r) - 30 * ss(il.r, il.r * 2.2, r)
				end
				if hi > h then
					h = hi
					zone = if hi > W then Z.Islet else Z.Sea
				end
			end
		end
		return h, zone, d
	end

	local vol, vr, mes, mq = 0, 1e9, 0, 99
	local h
	if d <= -260 then
		-- past 260 off the coast only the bed reaches the ground (land is W past 300 out, the shore
		-- blend is 0 past 90 out, the volcano fades out by 260 and the mesas by 40): the same result
		-- as the full evaluation below, without its noise
		h = bed
	else
		local land = W
		local mtn = 0
		local hland
		if d > -300 then
			local roll = fbm(x, z, C.hinterScale, 5, 11.0)
			land = W + C.beachRise * ss(0, C.beachWidth, d) + (C.hinterBase + C.hinterAmp * roll) * ss(C.hinterFrom, C.hinterTo, d)
			local cliffy = ss(C.cliffLo, C.cliffHi, fbm(x, z, C.cliffScale, 3, 5.0))
			land += cliffy * C.cliffAmp * ss(4, C.cliffWidth, d)
			mtn = peakField(x, z)
			if mtn > 0 then
				local rid = ridged(x, z, Island.Erosion.ridgedScale, Island.Erosion.ridgedOctaves, 2.0)
				local k = clamp01(mtn / Island.Erosion.fullAbove)
				mtn = mtn * (1 - Island.Erosion.depth * (1 - rid) * (1 - k ^ 1.4)) * ss(-20, 420, d)
			end
		end
		vol, vr = volcanoField(x, z)
		vol *= ss(-260, 120, d)
		mes, mq = mesaField(x, z)
		mes *= ss(-40, 300, d)
		local tab = tablesField(x, z)

		hland = joinField(land, mtn + 12 * ss(1, 60, mtn), mtn)
		hland = joinField(hland, vol, vol)
		hland = joinField(hland, mes, mes)
		if tab > hland then
			hland = tab
			if tab > W + 10 then
				zone = Z.Headland
			end
		end
		if d > 0 then
			h = hland
		else
			local shore = ss(-90, 0, d)
			h = math.max(bed, math.min(hland, bed + (hland - bed) * shore))
			if vol > 2 then
				-- the cone runs out under the sea (a lava delta), blended in as the cone rises so its
				-- edge is no step off the shore
				local hv = math.max(bed, math.min(vol, hland) - 30 * ss(0, -200, d))
				h += (hv - h) * ss(2, 12, vol)
			end
		end
	end

	-- zones from the landform that wins
	if vr < V.baseR and vol > 2 and vol >= h - 30 then
		zone = Z.Volcano
		if vr < V.rimR then
			zone = Z.Crater
			if vr < V.rimR * V.lakeFrac and h <= V.lake + 0.5 then
				zone = Z.Lava
			end
		end
	elseif mq < 1.0 + M.cliff / M.a + 0.02 and mes > 2 and mes >= h - 2 then
		zone = if mq <= 1.0 then Z.MesaTop else Z.MesaCliff
	end

	-- the gorge inlet: sheer walls down to a channel
	local gor = gridSD(gg, x, z)
	if gor > -GORGE.wall then
		local bedg = W - 6 - 18 * ss(0, 60, gor)
		local wall = ss(-GORGE.wall, 0, gor)
		h = math.min(h, h * (1 - wall) + bedg * wall)
		if gor > -4 then
			zone = Z.Gorge
		end
	end
	-- the shallow lagoon: the bed shelves in over LAGOON_SHELF either side of the outline (a cap at
	-- full depth from the outline in stood a wall round the lagoon)
	local lag = gridSD(lg, x, z)
	if lag > -LAGOON_SHELF then
		local cap = LAGOON.bed + 2 * ss(0, 120, 120 - lag)
		if cap < h then
			h += (cap - h) * ss(-LAGOON_SHELF, LAGOON_SHELF, lag)
		end
		if lag > 0 then
			zone = Z.Lagoon
		end
	end

	for _, il in Island.Islets do
		local dx, dz = x - il.x, z - il.z
		local r2 = dx * dx + dz * dz
		if r2 >= ISLET_R2[il] then
			continue
		end
		local r = math.sqrt(r2)
		if r < il.r * 2.2 then
			local hi
			if r < il.r then
				hi = W + (il.h + 3) * (1 - r / il.r) ^ 0.7 * (0.85 + 0.3 * ridged(x, z, 200, 3, 5.0))
			else
				hi = W - 8 * ss(il.r, il.r * 1.2, r) - 30 * ss(il.r, il.r * 2.2, r)
			end
			if hi > h then
				h = hi
				zone = if hi > W then Z.Islet else Z.Sea
			end
		end
	end

	if h < W - 0.5 and zone ~= Z.Lagoon and zone ~= Z.Gorge then
		zone = Z.Sea
	end
	return h, zone, d
end

-- ---------------------------------------------------------------------------------------------
-- The hub seam, gate plazas, pads, stack faces and road corridors
-- ---------------------------------------------------------------------------------------------
-- Air columns: centre inside the quay walls' inner faces. The first column outside (centre 1042 or
-- 934) gets water and bed, half hidden inside the wall parts, so no slot opens at the quay face.
function IslandShape.inHub(x: number, z: number): boolean
	return math.abs(x) < Hub.airX and math.abs(z) < Hub.airZ
end

local G1 = Island.Gates[1]
local GATE_END = G1.halfZ + G1.wall -- |z| of the end walls' outer faces
local END_WALL_X = G1.kerbX - 1.5 - Island.RoadBuild.skirt -- end walls stop short of the Bayshore kerb and skirt
IslandShape.END_WALL_X = END_WALL_X

-- The bed in the open-water box round the hub (ax, az = |x|, |z|; nat = natural ground there):
-- exactly bedTop within bedFlat of the hub's quay faces (floor and ceiling: the hub walls and the
-- plot harbour quays reach -15 and sink 1 into sand), falling to channelBedY by bedFlat + bedFall,
-- then the natural bed if that is deeper. The clamp fades out over boxBlend towards the box edges
-- that are not quays (|z| = waterHalfZ, and |x| = waterHalfX beyond the plaza end walls).
local function boxBed(ax: number, az: number, nat: number): number
	local ex = math.max(ax - Hub.halfX, 0)
	local ez = math.max(az - Hub.halfZ, 0)
	local e = math.sqrt(ex * ex + ez * ez)
	local f0, f1 = Hub.bedFlat, Hub.bedFlat + Hub.bedFall
	local b
	if e <= f0 then
		b = Hub.bedTop
	elseif e <= f1 then
		b = Hub.bedTop + (Hub.channelBedY - Hub.bedTop) * ss(f0, f1, e)
	else
		local deep = math.min(nat, Hub.channelBedY)
		b = Hub.channelBedY + (deep - Hub.channelBedY) * ss(f1, f1 + Hub.bedBlend, e)
	end
	local cx = math.max(Hub.waterHalfX - ax, 0)
	local cz = math.max(GATE_END - az, 0)
	local inside = math.min(Hub.waterHalfZ - az, math.sqrt(cx * cx + cz * cz))
	local w = ss(0, Hub.boxBlend, inside)
	return nat + (b - nat) * w
end
IslandShape.boxBed = boxBed

-- gate plaza deck top at |x| (nil outside the deck)
local function plazaTop(ax: number, az: number): number?
	local g = G1
	if ax >= g.quayX and ax <= g.kerbX and az <= g.halfZ then
		return g.yQuay + (g.yKerb - g.yQuay) * (ax - g.quayX) / (g.kerbX - g.quayX)
	end
	return nil
end
IslandShape.plazaTop = function(x: number, z: number): number?
	return plazaTop(math.abs(x), math.abs(z))
end

-- Spawn bay b (1..#bayZ) on gate g (Island.Gates index): bay centre on the deck top and the
-- heading (degrees, 0 = +x) a parked car faces: out across the plaza towards the Bayshore.
function IslandShape.gateBay(g: number, b: number): (number, number, number, number)
	local gate = Island.Gates[g]
	local x = gate.sign * gate.bayX
	local y = gate.yQuay + (gate.yKerb - gate.yQuay) * (gate.bayX - gate.quayX) / (gate.kerbX - gate.quayX)
	return x, y, gate.bayZ[b], if gate.sign < 0 then 180 else 0
end

-- The gate a plot's Roam cars start from: its own side, or (middle plots) West Gate first.
function IslandShape.gateForPlot(plotIndex: number): number?
	for i, gate in Island.Gates do
		if table.find(gate.plots, plotIndex) then
			return i
		end
	end
	return nil
end

-- The region at a point (compass strip, signs, structure names): the nearest seed by distance
-- divided by its scale; Open Sea more than 400 off the coast and 1500 (scaled) from every seed.
local OPEN_SEA: Island.Region = Island.Regions[#Island.Regions]
function IslandShape.regionAt(x: number, z: number): Island.Region
	local best, region = math.huge, OPEN_SEA
	for _, r in Island.Regions do
		if r.scale > 0 then
			local d = math.sqrt((x - r.x) ^ 2 + (z - r.z) ^ 2) / r.scale
			if d < best then
				best, region = d, r
			end
		end
	end
	if best > 1500 and IslandShape.landSD(x, z) < -400 then
		return OPEN_SEA
	end
	return region
end

local RoadPath: any = nil
local Roads: any = nil
local function roads(): any
	if RoadPath == nil then
		RoadPath = require("./RoadPath") :: any
		Roads = RoadPath.data()
	end
	return RoadPath
end

local PAD_UNDER = 1.5 -- part ground (roads, pads, plazas) is a 3-thick slab; terrain sits 1.5 under its top
-- Verge: terrain beside a kerb follows the roads builder's skirt wedge (top - 0.05 at the kerb down to
-- top - 1.0 at 4 out) 0.3 under it for 3 studs, rises to bury the skirt's tip by 4 out, then stays at
-- top - VERGE_UNDER to the verge edge, where cut and fill cones start.
local VERGE_UNDER = 0.7
local SKIRT_SLOPE = Island.RoadBuild.skirtDrop / Island.RoadBuild.skirt
local function vergeDepth(e: number): number
	if e <= 3 then
		return 0.35 + SKIRT_SLOPE * e
	elseif e <= 4 then
		local d3 = 0.35 + SKIRT_SLOPE * 3
		return d3 + (VERGE_UNDER - d3) * (e - 3)
	end
	return VERGE_UNDER
end
IslandShape.PAD_UNDER = PAD_UNDER
IslandShape.VERGE_UNDER = VERGE_UNDER
IslandShape.vergeDepth = vergeDepth
IslandShape.CUT_REACH = 180 -- the piece search reaches CUT_REACH + 40 from a column
IslandShape.FILL_SLOPE = 0.5 -- fills start at 1 in 2
-- Cut and fill cones steepen with distance (a sidehill road's fill never daylights at a fixed 1 in 2
-- on a slope steeper than that) and end at CONE_REACH from the centreline, inside every piece
-- search radius, so a cone never switches off at a search or chunk boundary.
local CONE_REACH = 205
IslandShape.CONE_REACH = CONE_REACH
-- Near the road both stay under 1.35 (53.5 degrees), so a cone face plus a band ramp stays under
-- 60 degrees: cut 1 in 1 to 20 out, then 1 + 0.02 q up to 1.35 at 37.5; fill 1 in 2 to 20 out,
-- then 0.5 + 0.04 q up to 1.35 at 41.25. Further out both steepen again so every cone meets the
-- natural ground before CONE_REACH, even on the steepest mountain faces: the fill past 120 out
-- (0.03 q^2), the cut past 140 (0.0417 q^2: 67 more at 180 out, 176 more at the reach).
-- A cut cone stays under 60 degrees (1.7) to 140 out because the winding mountain roads put one
-- road's verge 140 out from a road 190 below it, where the cone trims the upper road's fill.
local function cutRise(e: number): number
	local q = math.clamp(e - 20, 0, 17.5)
	local f = math.max(0, e - 140)
	return e + 0.01 * q * q + 0.35 * math.max(0, e - 37.5) + 0.0417 * f * f
end
local function fillDrop(e: number): number
	local q = math.clamp(e - 20, 0, 21.25)
	local f = math.max(0, e - 120)
	return 0.5 * e + 0.02 * q * q + 0.85 * math.max(0, e - 41.25) + 0.03 * f * f
end
IslandShape.cutRise = cutRise
IslandShape.fillDrop = fillDrop

-- each pad's rotation and the squared reach of its cones from the centre (a cheap reject)
local PADS: { { pad: Island.Pad, c: number, s: number, r2: number } } = {}
for _, p in Island.Pads do
	local a = math.rad(p.rot or 0)
	table.insert(PADS, { pad = p, c = math.cos(a), s = math.sin(a), r2 = (math.sqrt(p.hx * p.hx + p.hz * p.hz) + CONE_REACH + 1) ^ 2 })
end
-- road samples: every RoadPath.STEP studs, pieces of PIECE_N samples (RoadPath's PIECE)
local STEP = 8
local PIECE_N = 8
-- does a lifted structure start or end on either piece next to piece boundary sample k?
local LIFT_END: { [any]: { [number]: boolean } } = {}
local function liftEndNear(path: any, k: number): boolean
	local byK = LIFT_END[path]
	if byK == nil then
		byK = {}
		LIFT_END[path] = byK
	end
	local v = byK[k]
	if v == nil then
		local a, b = path.ss[math.max(1, k - PIECE_N)], path.ss[math.min(path.n, k + PIECE_N)]
		v = false
		for _, st in path.structures do
			if st.lift and ((st.s0 >= a and st.s0 <= b) or (st.s1 >= a and st.s1 <= b)) then
				v = true
				break
			end
		end
		byK[k] = v
	end
	return v :: boolean
end

local WALL = Island.Walls
local FACE_REACH = 300 -- widest stack-face blend
local function faceBlend(x: number, z: number, h: number): number
	for _, f in Roads.Faces do
		local rx, rz = x - f.ox, z - f.oz
		local u = rx * f.ux + rz * f.uz
		local v = rx * f.vx + rz * f.vz
		local eu = math.max(f.u0 - u, u - f.u1, 0)
		local ev = math.max(-v, v - f.W, 0)
		local e = math.sqrt(eu * eu + ev * ev)
		if e < f.margin + FACE_REACH then
			local plane = f.y0 + (f.y1 - f.y0) * math.clamp(v / f.W, -0.2, 1.2)
			-- the blend widens where the plane is far from the natural ground, so the graded face
			-- meets the mountain at no steeper than about 1 in 1.2
			local blend = math.min(math.max(f.blend, 1.2 * math.abs(plane - h)), FACE_REACH)
			if e < f.margin + blend then
				local w = 1 - ss(f.margin, f.margin + blend, e)
				h = h + (plane - h) * w
			end
		end
	end
	return h
end

-- Tee mouth flares (RoadPath.flares): the roads builder's kerb-return slab is a 3-chord polygon
-- whose middle chord stands about 6.3 studs past each kerb line, and more where a branch meets its
-- through road on a curve or skewed, so it reached past the 6-stud verge into the cut cones (terrain
-- over the slab top and its arc skirt). Round each flare the paved verge, and the cones that start at
-- its edge, widen by up to FLARE_EXT (so the arc gets the same 6-stud verge as a kerb): in full within
-- FLARE_IN of the middle chord's midpoint, fading out by FLARE_OUT (short of the through road's far kerb).
local FLARE_EXT, FLARE_IN, FLARE_OUT = 6, 12, 30
local FLARE_CELL = 64
local flareCells: { [number]: { { number } } }? = nil
local function flareExt(x: number, z: number): number
	local cells = flareCells
	if cells == nil then
		local built: { [number]: { { number } } } = {}
		for _, f in RoadPath.flares() do
			local _, _, tx, tz = RoadPath.planAt(f.road, f.s)
			local k = f.r * (1 - (math.sin(math.rad(30)) + math.sin(math.rad(60))) / 2)
			local mx = f.x + k * (f.dir * tx - f.side * tz)
			local mz = f.z + k * (f.dir * tz + f.side * tx)
			local cx, cz = math.floor(mx / FLARE_CELL), math.floor(mz / FLARE_CELL)
			for i = cx - 1, cx + 1 do
				for j = cz - 1, cz + 1 do
					local key = i * 4096 + j
					local list = built[key]
					if list == nil then
						list = {}
						built[key] = list
					end
					table.insert(list, { mx, mz })
				end
			end
		end
		flareCells = built
		cells = built
	end
	local list = (cells :: { [number]: { { number } } })[math.floor(x / FLARE_CELL) * 4096 + math.floor(z / FLARE_CELL)]
	if list == nil then
		return 0
	end
	local ext = 0
	for _, m in list do
		local dx, dz = x - m[1], z - m[2]
		local d2 = dx * dx + dz * dz
		if d2 < FLARE_OUT * FLARE_OUT then
			ext = math.max(ext, FLARE_EXT * (1 - ss(FLARE_IN, FLARE_OUT, math.sqrt(d2))))
		end
	end
	return ext
end

-- final ground: h, zone, landSD. pieces: optional candidate road pieces (RoadPath.piecesIn).
-- plaza false: ignore the gate plazas (used for the ground outside a plaza end wall).
-- band false: no retaining-wall band (the ground a wall holds back, see IslandShape.wallAt).
local function sampleCore(x: number, z: number, pieces: { number }?, plaza: boolean, band: boolean): (number, number, number)
	local ax, az = math.abs(x), math.abs(z)
	if ax < Hub.airX and az < Hub.airZ then
		return NONE, Z.Hub, -1e4
	end
	local h, zone, d = IslandShape.natural(x, z)
	local nat = h
	local RP = roads()

	-- open water round the hub and the gate channels
	if ax < Hub.waterHalfX and az < Hub.waterHalfZ then
		h = boxBed(ax, az, h)
		if h < W - 0.5 then
			zone = Z.Harbour
		end
	end
	-- gate plazas: the deck, its quay wall and its end walls (columns inside a wall take the
	-- ground in front of that wall, so the step to the deck renders inside the wall)
	if plaza and ax >= G1.quayX and ax < G1.kerbX and az < GATE_END then
		local top = G1.yQuay + (G1.yKerb - G1.yQuay) * (ax - G1.quayX) / (G1.kerbX - G1.quayX)
		if ax < G1.quayX + G1.wall then
			local qx = G1.quayX - 2
			local hq = boxBed(qx, az, (IslandShape.natural(if x < 0 then -qx else qx, z)))
			return math.min(hq, top - PAD_UNDER), Z.Harbour, d
		elseif az >= G1.halfZ then
			if ax < END_WALL_X then
				local zo = (GATE_END + 2) * (if z < 0 then -1 else 1)
				local ho = sampleCore(x, zo, pieces, false, band)
				return math.min(ho, top - PAD_UNDER), Z.Plaza, d
			end
		else
			return top - PAD_UNDER, Z.Plaza, d
		end
	end

	h = faceBlend(x, z, h)

	local hard, hardD = NONE, math.huge
	local cutCap, fillFloor = math.huge, -math.huge
	-- beyond each gate plaza's end walls: a 6-stud shelf at deck - VERGE_UNDER, then a cut cone, so
	-- the shore round the plaza never stands over the end wall tops
	if az >= GATE_END and az < GATE_END + CONE_REACH and ax > G1.quayX - CONE_REACH and ax < G1.kerbX then
		local cx = math.clamp(ax, G1.quayX, G1.kerbX)
		local ex, ez = cx - ax, az - GATE_END
		local e = math.sqrt(ex * ex + ez * ez)
		local t = (plazaTop(cx, G1.halfZ) :: number) - VERGE_UNDER
		cutCap = if e <= 6 then t else t + cutRise(e - 6)
	end
	local isTrail = false
	local isVerge = false
	local onBridge = false
	local bTop, bU, bD = 0, -1, math.huge
	local bPath: any, bS, bSide = nil, 0, 1

	-- pads
	for _, pt in PADS do
		local p, ca, sa = pt.pad, pt.c, pt.s
		local rx, rz = x - p.x, z - p.z
		if rx * rx + rz * rz >= pt.r2 then
			continue -- past every pad effect (cone reach beyond the corner)
		end
		local ex = math.abs(rx * ca + rz * sa) - p.hx
		local ez = math.abs(-rx * sa + rz * ca) - p.hz
		if ex <= 0 and ez <= 0 then
			hard, hardD = p.y - PAD_UNDER, -1
		else
			local e = math.sqrt(math.max(ex, 0) ^ 2 + math.max(ez, 0) ^ 2)
			if e < 6 then
				if hardD > 0 then
					-- the verge follows the roads builder's pad skirt: straight wedges along the edges
					-- and, at the corners, two wedges on the diagonal, so the depth goes by the larger
					-- of the two edge distances (a round corner would lie on the corner wedges)
					hard, hardD = p.y - vergeDepth(math.max(ex, ez)), 0
				end
			elseif e < CONE_REACH then
				local t = p.y - VERGE_UNDER
				cutCap = math.min(cutCap, t + cutRise(e - 6))
				fillFloor = math.max(fillFloor, t - fillDrop(e - 6))
				if e < 6 + WALL.band and e < bD then
					bTop, bU, bD, bPath = t, e - 6, e, nil
				end
			end
		end
	end

	local cand = pieces or RP.piecesNear(x, z, IslandShape.CUT_REACH + 40)
	local fext = if #cand > 0 then flareExt(x, z) else 0
	for _, pid in cand do
		local path, s, dist, y, structure, pieceHalf, pq = RP.pieceNearest(pid, x, z)
		local pastEnd = false
		-- a point past a road's first or last sample is not on that road: it is on the pad or the
		-- through road the road ends at (a branch never claims the through road's slab)
		if path ~= nil and (s <= 0.01 or s >= path.length - 0.01) then
			local i0, i1 = if s <= 0.01 then 1 else path.n, if s <= 0.01 then 2 else path.n - 1
			local ox, oz = path.xs[i0], path.zs[i0]
			if (x - ox) * (ox - path.xs[i1]) + (z - oz) * (oz - path.zs[i1]) > 0 then
				path = nil
			end
		elseif path ~= nil then
			-- next to a lifted structure's end, a point past a piece's first or last sample (inside
			-- the road) is the neighbouring piece's, which the candidates always hold: clamped to
			-- this piece's end, a paved piece's slab, verge and wall band would reach past the
			-- station where the lifted span starts (they stood terrain up under the deck ends), so
			-- such a point keeps only this piece's cut and fill cones. Elsewhere nothing changes.
			local k = math.floor(s / STEP + 0.5) + 1
			if
				k > 1
				and k < path.n
				and (k - 1) % PIECE_N == 0
				and math.abs(s - path.ss[k]) < 1e-6
				and liftEndNear(path, k)
			then
				local px, pz = path.xs[k], path.zs[k]
				local qx, qz = x - px, z - pz
				pastEnd = qx * (path.xs[k + 1] - px) + qz * (path.zs[k + 1] - pz) > 0
					or qx * (px - path.xs[k - 1]) + qz * (pz - path.zs[k - 1]) < 0
			end
		end
		if path ~= nil then
			local half = pieceHalf -- kerb edge to centre (wider in hairpins)
			local corridor = half + path.verge + (if path.kind == "trail" then 0 else fext)
			if structure ~= nil and structure.lift then
				-- bridges, viaducts, arches: terrain only cut, to the structure clearance
				local cl = structure.clearance
				local q = math.max(0, dist - (half + 60))
				local cap = y - cl + 0.8 * math.max(0, dist - (half + 20)) + 0.01 * q * q
				if dist < CONE_REACH then
					cutCap = math.min(cutCap, cap)
					if dist < half then
						onBridge = true
					end
				end
			else
				local trail = path.kind == "trail"
				local e = dist - half
				if e <= 0 then
					-- (past a piece end beside a lifted span the neighbouring piece decides)
					if dist < hardD and not pastEnd then
						hard, hardD = if trail then y else y - PAD_UNDER, dist
						isTrail = trail
						isVerge = false
					end
				elseif e <= corridor - half then
					if dist < hardD and not pastEnd then
						hard, hardD = if trail then y else y - vergeDepth(e), dist
						isTrail = trail
						isVerge = not trail
					end
				else
					local t = if trail then y else y - VERGE_UNDER
					local ee = dist - corridor
					if dist < CONE_REACH then
						cutCap = math.min(cutCap, t + cutRise(ee))
						fillFloor = math.max(fillFloor, t - fillDrop(ee))
					end
					if not trail and not pastEnd and ee < WALL.band and dist < bD then
						bTop, bU, bD, bPath, bS, bSide = t, ee, dist, path, s, if pq < 0 then -1 else 1
					end
				end
			end
		end
	end

	if hard ~= NONE then
		if hardD < 0 then
			zone = Z.Plaza
		elseif isTrail then
			zone = Z.Trail
		elseif isVerge then
			zone = Z.Verge
		else
			zone = Z.Road
		end
		return hard, zone, d
	end
	if fillFloor > h then
		h = fillFloor
	end
	if cutCap < h then
		h = cutCap
	end
	-- retaining-wall band: within WALL.band outside a verge edge, where another road's cut has taken
	-- the ground below this road's own fill line (verge terrain - fillDrop): if the road's wall test
	-- at this station (IslandShape.wallAt, the same test the roads builder runs) says a wall, step the
	-- ground at the band's middle, inside the crib wall; otherwise ramp it across the band (the step
	-- is at most WALL.ramp there, so ramp plus cone stays under 60 degrees)
	if band and bU >= 0 then
		local F = bTop - fillDrop(bU)
		if F > h then
			local wall = bPath ~= nil and select(1, IslandShape.wallAt(bPath, bS, bSide))
			if wall then
				if bU <= WALL.band / 2 then
					h = F
				end
				zone = Z.Wall
			else
				h += (F - h) * (1 - bU / WALL.band)
				zone = Z.Verge
			end
			return h, zone, d
		end
	end
	if onBridge then
		zone = if h < W then zone else Z.Bridge
	end
	if h < nat - 2 and zone ~= Z.Harbour and h > W then
		zone = Z.Cut
	elseif h > nat + 2 and h > W then
		zone = Z.Fill
	end
	return h, zone, d
end

function IslandShape.sample(x: number, z: number, pieces: { number }?): (number, number, number)
	return sampleCore(x, z, pieces, true, true)
end

-- The designed ground a road's fill is measured from: the natural ground with only the planar faces
-- (Island.Faces, as last generated into Config/IslandRoads) graded in, so the pads, the plazas and
-- every road's cut and fill cones do not count as ground (a pad's fill cone is made ground, not a
-- place a road may stand on without a structure). Returns h, the natural zone.
function IslandShape.designed(x: number, z: number): (number, number)
	roads()
	local h, zone = IslandShape.natural(x, z)
	return faceBlend(x, z, h), zone
end

-- The fill under road `path` at station s over the designed ground: the larger of the centreline's
-- (its terrain sits 1.5 under the road top) and each kerb edge's (the slab edge's terrain over the
-- designed ground there), so a sidehill road's downhill embankment counts, not only its centre.
-- Returns fill, the centreline's own fill, and the natural zone at the centre.
-- tools/island_fit.luau lifts runs of it over its MAX_FILL; tools/check_island.luau fails them.
function IslandShape.fillAt(path: any, s: number): (number, number, number)
	local RP = roads()
	local x, y, z, tx, tz = RP.eval(path, s)
	local g, zone = IslandShape.designed(x, z)
	local centre = y - PAD_UNDER - g
	local fill = centre
	local half = RP.halfAt(path, s)
	for _, side in { -1, 1 } do
		local q = side * half
		local ge = IslandShape.designed(x - tz * q, z + tx * q)
		fill = math.max(fill, RP.surfaceY(path, s, q) - PAD_UNDER - ge)
	end
	return fill, centre, zone
end

-- The crib wall test beside road `path` at station s on side `side` (+1 left, -1 right): step is
-- how far the ground that the other roads' cuts leave 6 out into the band (sampled without the
-- band) sits under this road's own fill line there; a wall is needed when step > WALL.ramp.
-- Returns needed, wall top (verge terrain + capAbove), wall foot (that ground - footBelow), step.
-- The sampler runs the same test at every band column's own station; the roads builder runs it
-- every 8 studs along every paved road (not on lifted structures, not inside a tee mouth) and
-- builds a wall over each run where needed, extended 8 studs past both ends, merging runs less
-- than 24 apart.
function IslandShape.wallAt(path: any, s: number, side: number): (boolean, number, number, number)
	local RP = roads()
	local x, _, z, tx, tz = RP.eval(path, s)
	local half = RP.halfAt(path, s)
	local u = WALL.band * 0.75
	local q = side * (half + path.verge + u)
	local px, pz = x - tz * q, z + tx * q
	local hg = sampleCore(px, pz, nil, true, false)
	local top = RP.surfaceY(path, s, side * half) - VERGE_UNDER
	local step = top - fillDrop(u) - hg
	return step > WALL.ramp, top + WALL.capAbove, hg - WALL.footBelow, step
end

function IslandShape.height(x: number, z: number): number
	local h = sampleCore(x, z, nil, true, true)
	return h
end

-- Under the sea surface (the hub's part ground is not water).
function IslandShape.isWater(x: number, z: number): boolean
	local h, zone = IslandShape.sample(x, z)
	return zone ~= Z.Hub and h < W - 1
end

-- In the crater's lava lake: where the ground is the lava surface (the crater floor's Lava zone:
-- the shelf at the lake's edge no more than 0.5 over the lake, about radius 195; the basalt shelf
-- beyond it is solid ground) and below lake + 5 (a bike's chassis rides about 2.3 over the ground;
-- the causeway top is 12 over the lake, so nothing on it counts).
local LAVA_EDGE = (function()
	-- the inner radius fraction where the shelf rises past lake + 0.5 (ss = 0.125 there)
	local lo, hi = V.lakeFrac - 0.1, V.lakeFrac
	for _ = 1, 30 do
		local mid = (lo + hi) / 2
		if (V.floor - V.lake) * ss(V.lakeFrac - 0.1, V.lakeFrac, mid) <= 0.5 then
			lo = mid
		else
			hi = mid
		end
	end
	return lo * V.rimR
end)()
function IslandShape.lavaAt(x: number, y: number, z: number): boolean
	local dx, dz = x - V.x, z - V.z
	return dx * dx + dz * dz < LAVA_EDGE * LAVA_EDGE and y < V.lake + 5
end

-- ---------------------------------------------------------------------------------------------
-- Materials
-- ---------------------------------------------------------------------------------------------
local MAT = Island.Materials
local RM = MAT.regions

-- elliptic radius on the Anvil (1 = the top's rim)
local function mesaQ(x: number, z: number): number
	local rx, rz = x - M.x, z - M.z
	local lx = rx * MC + rz * MS
	local lz = -rx * MS + rz * MC
	return math.sqrt((lx / M.a) ^ 2 + (lz / M.b) ^ 2)
end

-- weight (0..1) of a region patch round (cx, cz): full within r, gone by r + fade, the edge wobbled
-- by noise so the patch has no circular rim
local function patch(x: number, z: number, cx: number, cz: number, r: number, fade: number, k: number): number
	local dx, dz = x - cx, z - cz
	local d = math.sqrt(dx * dx + dz * dz)
	if d > r + fade + 0.5 * fade then
		return 0
	end
	return 1 - ss(r, r + fade, d + 0.5 * fade * noise(x / 400, z / 400, SEED_K + k))
end

-- farm fields: a rotated grid of fields, each one crop by a hash of its index
local FIELD_CROPS = { "Grass", "LeafyGrass", "Ground", "Grass", "LeafyGrass", "Ground", "Sand" }
local function fieldCrop(x: number, z: number, f: any): string
	local c, sn = math.cos(math.rad(f.rot)), math.sin(math.rad(f.rot))
	local u = (x * c + z * sn) / f.w
	local v = (-x * sn + z * c) / f.d
	local i, j = math.floor(u), math.floor(v)
	-- hedge lines: the field edges stay grass
	if u - i < f.hedge or v - j < f.hedge then
		return "LeafyGrass"
	end
	local hsh = (i * 73856093 + j * 19349663) % 7
	return FIELD_CROPS[hsh + 1]
end

function IslandShape.material(zone: number, h: number, slope: number, x: number, z: number, d: number): string
	if zone == Z.Road or zone == Z.Plaza then
		return "Asphalt" -- under parts; only slab edges ever show it
	elseif zone == Z.Wall then
		return "Slate" -- inside or at the foot of a crib wall
	elseif zone == Z.Trail then
		local dx, dz = x - V.x, z - V.z
		return if dx * dx + dz * dz < 2400 * 2400 then "Basalt" else "Ground"
	elseif zone == Z.Lava then
		return "CrackedLava"
	elseif zone == Z.Crater then
		-- basalt walls and floor; cooling crust in patches round the lake and across the low floor
		if slope < 24 and h < V.floor + RM.crater.crustAbove and noise(x / 70, z / 70, SEED_K + 110) > RM.crater.crust then
			return "CrackedLava"
		end
		return "Basalt"
	elseif zone == Z.Volcano then
		return if slope > 34 then "Basalt" else (if h > 250 then "Basalt" else "Ground")
	elseif zone == Z.MesaCliff then
		return "Sandstone"
	elseif zone == Z.MesaTop then
		return if slope > 30 then "Sandstone" else "Ground"
	elseif zone == Z.Headland then
		return if slope > 36 then "Limestone" else "Grass"
	elseif zone == Z.Sea or zone == Z.Harbour or zone == Z.Lagoon or zone == Z.Gorge then
		if zone == Z.Gorge and slope > 45 then
			return "Rock"
		end
		-- deep water over dark mud, sand in the shallows (a pale bed showed through 40 of water)
		if zone ~= Z.Lagoon and h < MAT.mudBelow then
			return "Mud"
		end
		return "Sand"
	elseif zone == Z.Fill and slope > 33 then
		-- made ground: rubble high up, earth below (basalt rubble on the volcano)
		local dvx, dvz = x - V.x, z - V.z
		if dvx * dvx + dvz * dvz < V.baseR * V.baseR then
			return "Basalt"
		end
		return if h > MAT.slateLine then "Rock" else "Ground"
	elseif zone == Z.Islet then
		return if slope > 30 then "Rock" else "Grass"
	end
	-- natural land, verges, cuts and gentle fills
	local dvx, dvz = x - V.x, z - V.z
	local rv2 = dvx * dvx + dvz * dvz
	local nearVolcano = rv2 < MAT.lavaBeach * MAT.lavaBeach
	if rv2 < V.baseR * V.baseR then
		-- anywhere on Mount Emberhold's cone (verges, cuts, the causeway's sides): basalt, with ash
		-- ground in patches on the gentle low slopes; never grass
		if slope > 25 or h > 250 or d < MAT.beachDist then
			return "Basalt"
		end
		return if noise(x / 160, z / 160, SEED_K + 112) > 0.05 then "Basalt" else "Ground"
	end
	if mesaQ(x, z) <= 1.08 and h > M.top * 0.85 then
		return if slope > 30 then "Sandstone" else "Ground" -- verges and cuts on the Anvil's top
	end
	if slope > MAT.rockSlope or zone == Z.Cut and slope > 30 then
		return if nearVolcano then "Basalt" else "Rock"
	end
	local snow = MAT.snowLine + MAT.snowFade * noise(x / 500, z / 500, SEED_K + 80) * 2
	if h > snow and slope < MAT.snowSlope then
		return "Snow"
	end
	if h > MAT.slateLine then
		return "Slate"
	end
	if d < MAT.beachDist and h < MAT.beachTop and slope < MAT.beachSlope then
		return if nearVolcano then "Basalt" else "Sand"
	end
	if nearVolcano and h < 60 then
		return "Ground"
	end
	-- region character on natural ground (not on road verges, cuts or fills)
	if zone == Z.Land then
		-- Cinder Lands and its two old cones: ash ground and basalt in noisy patches
		local cin = RM.cinder
		local wc = patch(x, z, cin.x, cin.z, cin.r, cin.fade, 120)
		for _, c in cin.cones do
			wc = math.max(wc, patch(x, z, c[1], c[2], c[3], 120, 121))
		end
		if wc > 0 then
			local n = noise(x / 150, z / 150, SEED_K + 122) + (1 - wc) * 0.6
			if n < cin.basalt or slope > 26 then
				return "Basalt"
			elseif n < cin.ground then
				return "Ground"
			end
		end
		-- Harebell Vale: rock outcrops on the knolls and long meadows
		local hb = RM.harebell
		local wh = patch(x, z, hb.x, hb.z, hb.r, hb.fade, 124)
		if wh > 0 then
			if slope > hb.rockSlope and ridged(x, z, 220, 2, 7.0) * wh > hb.rock then
				return "Rock"
			end
			if noise(x / 260, z / 260, SEED_K + 125) * wh > hb.meadow then
				return "LeafyGrass"
			end
		end
		-- farm fields on the flat lowlands (Brightwater Flats, Ember Basin)
		if slope < 8 and d > 160 and h < 140 then
			for _, f in RM.fields do
				if patch(x, z, f.x, f.z, f.r, f.fade, 126) > 0.5 then
					return fieldCrop(x, z, f)
				end
			end
		end
	end
	if noise(x / MAT.forestScale, z / MAT.forestScale, SEED_K + 90) > MAT.forestLevel then
		return "LeafyGrass"
	end
	return "Grass"
end

return IslandShape
