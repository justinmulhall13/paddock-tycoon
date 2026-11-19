--!strict
-- Road fitter for Emberfrost Island. Reads the control points in Config/Island, resolves pads,
-- T junctions and switchback stacks, fits every auto height to the natural ground inside the
-- road's grade envelope, finds structures, and prints the generated Config/IslandRoads module.
-- A road with a hand-designed alignment (the mountain roads) keeps its plan, profile and hairpins:
-- only its ends are resolved and its level end heights snapped to the pad or through road.
--
--   luau --codegen tools/island_fit.luau > src/shared/Config/IslandRoads.luau
--   luau --codegen tools/island_fit.luau -a report      (a fit report instead of the module)
--
-- Deterministic: the same inputs always print the same module. Then run tools/check_island.luau.
local Island = require("../src/shared/Config/Island")
local IslandShape = require("../src/shared/Island/IslandShape")
local RoadPath = require("../src/shared/Island/RoadPath")

local args = { ... }
local REPORT = args[1] == "report"
local W = Island.WATER_Y
local STUB = 40 -- level straight where a road leaves a pad or a through road
local LEVEL = 30 -- the first and last LEVEL studs of a stub carry the pad or junction height
-- Each end's level, straight run (Island.RoadEnds; tools/check_island.luau fails shorter ends): 30
-- at a pad edge, and at a tee the radius-20 kerb-return flare zone plus 20 more (40). The vertical
-- curve after the level PVI starts no nearer the end, and the stub fillet starts no nearer either.
-- A trail meets its through road with no flares or kerbs and keeps the short stub (8 straight).
local PAD_END, TEE_END, TRAIL_END = Island.RoadEnds.pad, Island.RoadEnds.tee, Island.RoadEnds.trail
local function endLevel(rec: { [string]: any }): number
	return if rec.kind == "pad" then PAD_END else TEE_END
end
local DP_TOL = 1.0
local SMOOTH = 100 -- ground target box filter half-width
local MAX_FILL = 40 -- deeper fill than this over 40+ studs becomes a lifted structure

local log: { string } = {}
local function note(fmt: string, ...: any)
	table.insert(log, fmt:format(...))
end

IslandShape.init()

local padById: { [string]: Island.Pad } = {}
for _, p in Island.Pads do
	padById[p.id] = p
end
local stackById: { [string]: Island.Stack } = {}
for _, s in Island.Stacks do
	stackById[s.id] = s
end

type V = { x: number, z: number, r: number, y: number?, stack: string?, auto: boolean, hairpin: number?, lock: boolean?, stub: number?, straight: number? }

-- ---------------------------------------------------------------------------------------------
-- Stacks (switchbacks)
-- ---------------------------------------------------------------------------------------------
type Face = {
	stack: string,
	ox: number,
	oz: number,
	ux: number,
	uz: number,
	vx: number,
	vz: number,
	u0: number,
	u1: number,
	W: number,
	y0: number,
	y1: number,
}
local faces: { Face } = {}
-- the hand-placed faces (Island.Faces): origin (x0, z0), u along the heading, v to its left
for _, f in Island.Faces do
	local h = math.rad(f.heading)
	local ux, uz = math.cos(h), math.sin(h)
	table.insert(faces, {
		stack = f.id,
		ox = f.x0,
		oz = f.z0,
		ux = ux,
		uz = uz,
		vx = -uz,
		vz = ux,
		u0 = f.u0,
		u1 = f.u1,
		W = f.W,
		y0 = f.y0,
		y1 = f.y1,
	})
end

local function expandStack(st: Island.Stack, cls: Island.RoadClass): { V }
	local h = math.rad(st.heading)
	local ux, uz = math.cos(h), math.sin(h)
	local vx, vz = -uz * st.side, ux * st.side
	local r = st.spacing / 2
	local sgn = if st.climb then 1 else -1
	local grade = cls.maxGrade
	local hg = cls.hairpinGrade or 0.045
	local L = st.L
	local perLeg = grade * L + hg * math.pi * r
	local fx, fz = st.x0 - ux * L * (1 - st.firstFrac), st.z0 - uz * L * (1 - st.firstFrac)
	local ymid0 = st.y0 + sgn * grade * (L * st.firstFrac - L / 2)
	table.insert(faces, {
		stack = st.id,
		ox = fx,
		oz = fz,
		ux = ux,
		uz = uz,
		vx = vx,
		vz = vz,
		u0 = -r,
		u1 = L + r,
		W = (st.legs - 1) * st.spacing,
		y0 = ymid0,
		y1 = ymid0 + sgn * (st.legs - 1) * perLeg,
	})
	local out: { V } = { { x = st.x0, z = st.z0, r = st.r0, y = st.y0, stack = st.id, auto = false } }
	local px, pz, py = st.x0, st.z0, st.y0
	local dx, dz = ux, uz
	local q = math.pi * r / 4
	for i = 1, st.legs do
		local Li = L * (if i == 1 then st.firstFrac elseif i == st.legs then st.lastFrac else 1)
		local ex, ez = px + dx * Li, pz + dz * Li
		local ye = py + sgn * grade * Li
		if i == st.legs then
			table.insert(out, { x = ex, z = ez, r = st.rEnd, y = ye, stack = st.id, auto = false })
			break
		end
		local c1x, c1z = ex + dx * r, ez + dz * r
		local c2x, c2z = c1x + vx * 2 * r, c1z + vz * 2 * r
		table.insert(out, { x = c1x, z = c1z, r = r, y = ye + sgn * hg * q, stack = st.id, auto = false, hairpin = 1 })
		table.insert(out, { x = c2x, z = c2z, r = r, y = ye + sgn * hg * 3 * q, stack = st.id, auto = false, hairpin = 2 })
		py = ye + sgn * hg * 4 * q
		px, pz = c2x - dx * r, c2z - dz * r
		dx, dz = -dx, -dz
	end
	return out
end

-- ---------------------------------------------------------------------------------------------
-- Ends: pads and tees
-- ---------------------------------------------------------------------------------------------
local built: { [string]: RoadPath.Path } = {}
local usedNames: { [string]: boolean } = {} -- structure names already given (signs must not repeat)
local junctions: { { [string]: any } } = {}

local function padEnd(e: Island.RoadEnd): (number, number, number, number, number)
	local p = padById[e.pad :: string]
	assert(p ~= nil, "unknown pad " .. tostring(e.pad))
	local off = e.offset or 0
	local edge = e.edge
	local a = math.rad(p.rot or 0)
	local ux, uz = math.cos(a), math.sin(a)
	local vx, vz = -uz, ux
	local lu, lv, nu, nv -- local position and outward normal in (u, v)
	if edge == "N" then
		lu, lv, nu, nv = off, p.hz, 0, 1
	elseif edge == "S" then
		lu, lv, nu, nv = off, -p.hz, 0, -1
	elseif edge == "E" then
		lu, lv, nu, nv = p.hx, off, 1, 0
	else
		lu, lv, nu, nv = -p.hx, off, -1, 0
	end
	return p.x + ux * lu + vx * lv, p.z + uz * lu + vz * lv, ux * nu + vx * nv, uz * nu + vz * nv, p.y
end

-- nearest station on a built path to (x, z)
local function stationNear(path: RoadPath.Path, x: number, z: number): number
	local best, bs = math.huge, 0
	for k = 1, path.n - 1 do
		local ax, az = path.xs[k], path.zs[k]
		local dx, dz = path.xs[k + 1] - ax, path.zs[k + 1] - az
		local L2 = dx * dx + dz * dz
		local t = math.clamp(((x - ax) * dx + (z - az) * dz) / L2, 0, 1)
		local d = (x - ax - t * dx) ^ 2 + (z - az - t * dz) ^ 2
		if d < best then
			best = d
			bs = path.ss[k] + t * (path.ss[k + 1] - path.ss[k])
		end
	end
	return bs
end

-- returns edge point, outward normal, y, plus the junction record
local function teeEnd(e: Island.RoadEnd, towardX: number, towardZ: number): (number, number, number, number, number, { [string]: any })
	local through = built[e.tee :: string]
	assert(through ~= nil, "tee onto a road not built yet: " .. tostring(e.tee))
	local s = stationNear(through, e.x :: number, e.z :: number)
	local x, y, z, tx, tz = RoadPath.eval(through, s)
	local nx, nz = -tz, tx -- left normal
	local side = 1
	if (towardX - x) * nx + (towardZ - z) * nz < 0 then
		nx, nz = -nx, -nz
		side = -1
	end
	local half = through.width / 2 + through.kerb
	return x + nx * half,
		z + nz * half,
		nx,
		nz,
		y,
		{ kind = "tee", road = through.id, s = s, side = side, x = x + nx * half, z = z + nz * half, y = y }
end

-- ---------------------------------------------------------------------------------------------
-- Profile fitting
-- ---------------------------------------------------------------------------------------------
local function dp(ss: { number }, ys: { number }, i0: number, i1: number, tol: number, keep: { boolean })
	local best, bi = 0, -1
	local s0, y0, s1, y1 = ss[i0], ys[i0], ss[i1], ys[i1]
	for i = i0 + 1, i1 - 1 do
		local yl = y0 + (y1 - y0) * (ss[i] - s0) / (s1 - s0)
		local d = math.abs(ys[i] - yl)
		if d > best then
			best, bi = d, i
		end
	end
	if best > tol and bi > 0 then
		keep[bi] = true
		dp(ss, ys, i0, bi, tol, keep)
		dp(ss, ys, bi, i1, tol, keep)
	end
end

type Anchor = { s: number, y: number, lockedNext: boolean } -- lockedNext: straight grade to the next anchor

-- Fast crests (Island.FastCrest): the straight run-up before a station in either direction, up to
-- 1500 studs; a run-up stops at a plan curve tighter than runUpR, a hairpin or the road's end.
local FC = Island.FastCrest
local function runUp(path: RoadPath.Path, hairpins: { { number } }, s: number): number
	local function slow(t: number): boolean
		if t <= 0 or t >= path.length then
			return true
		end
		for _, h in hairpins do
			if t >= h[1] and t <= h[2] then
				return true
			end
		end
		local _, _, _, _, k = RoadPath.planAt(path, t)
		return k ~= 0 and 1 / math.abs(k) < FC.runUpR
	end
	local best = 0
	for _, dir in { -1, 1 } do
		local d = 0
		while d < 1500 and not slow(s + dir * d) do
			d += 8
		end
		best = math.max(best, d)
	end
	return best
end

-- Tee windows on a road about to be fitted: {station, half-window} for every later road whose start
-- or end tees onto it (the station depends only on this road's plan, so it is known before its fit)
local TC = Island.TeeCurve
local function teeWindows(path: RoadPath.Path, id: string): { { number } }
	local out = {}
	for _, d in Island.Roads do
		for _, e in { d.from, d.to } do
			if e ~= nil and e.tee == id then
				local bc = Island.RoadClasses[d.class]
				table.insert(out, { stationNear(path, e.x :: number, e.z :: number), bc.width / 2 + bc.kerb + TC.margin })
			end
		end
	end
	return out
end

local function fitProfile(
	path: RoadPath.Path,
	cls: Island.RoadClass,
	anchors: { Anchor },
	isTrail: boolean,
	hairpins: { { number } },
	tees: { { number } }
): { { number } }
	table.sort(anchors, function(a, b)
		return a.s < b.s
	end)
	-- merge anchors closer than 1 stud
	local A: { Anchor } = {}
	for _, a in anchors do
		if #A > 0 and math.abs(A[#A].s - a.s) < 1 then
			A[#A].lockedNext = A[#A].lockedNext and a.lockedNext
		else
			table.insert(A, a)
		end
	end
	local L = path.length
	local n = math.max(2, math.ceil(L / 8) + 1)
	local ss, gt = table.create(n, 0), table.create(n, 0)
	for k = 1, n do
		ss[k] = math.min((k - 1) * 8, L)
	end
	-- natural ground along the centreline, then a box filter
	local raw = table.create(n, 0)
	local water = table.create(n, false)
	for k = 1, n do
		local x, z = RoadPath.planAt(path, ss[k])
		local h, zone = IslandShape.natural(x, z)
		raw[k] = h
		water[k] = h < W + 1 and zone ~= IslandShape.Zone.Lagoon
	end
	-- water gaps under 900 studs are crossed level: bank to bank in a straight line
	do
		local k = 1
		while k <= n do
			if water[k] then
				local a, b = k, k
				while b + 1 <= n and water[b + 1] do
					b += 1
				end
				local a0, b0 = math.max(1, a - 8), math.min(n, b + 8)
				if ss[b0] - ss[a0] < 900 and a0 > 1 and b0 < n then
					for q = a0 + 1, b0 - 1 do
						local t = (ss[q] - ss[a0]) / (ss[b0] - ss[a0])
						raw[q] = raw[a0] + (raw[b0] - raw[a0]) * t
					end
				end
				k = b + 1
			else
				k += 1
			end
		end
	end
	local m = math.floor(SMOOTH / 8)
	for k = 1, n do
		local sum, c = 0, 0
		for j = math.max(1, k - m), math.min(n, k + m) do
			sum += raw[j]
			c += 1
		end
		local t = sum / c + (if isTrail then 0 else 1.5)
		gt[k] = math.max(t, W + 9)
	end
	-- envelope from the anchors
	local g = cls.maxGrade * 0.985
	local y = table.create(n, 0)
	for k = 1, n do
		local U, Lo = math.huge, -math.huge
		for _, a in A do
			local d = math.abs(ss[k] - a.s)
			U = math.min(U, a.y + g * d)
			Lo = math.max(Lo, a.y - g * d)
		end
		y[k] = if Lo > U then (Lo + U) / 2 else math.clamp(gt[k], Lo, U)
	end
	for k = 2, n do
		local ds = ss[k] - ss[k - 1]
		y[k] = math.clamp(y[k], y[k - 1] - g * ds, y[k - 1] + g * ds)
	end
	for k = n - 1, 1, -1 do
		local ds = ss[k + 1] - ss[k]
		y[k] = math.clamp(y[k], y[k + 1] - g * ds, y[k + 1] + g * ds)
	end
	-- PVIs: the anchors, plus Douglas-Peucker points inside each free interval
	local pts: { { number } } = {}
	for ai = 1, #A do
		local a = A[ai]
		table.insert(pts, { a.s, a.y })
		if ai < #A and not a.lockedNext then
			local b = A[ai + 1]
			-- samples strictly inside (a.s, b.s)
			local S, Y = { a.s }, { a.y }
			for k = 1, n do
				if ss[k] > a.s + 4 and ss[k] < b.s - 4 then
					table.insert(S, ss[k])
					table.insert(Y, y[k])
				end
			end
			table.insert(S, b.s)
			table.insert(Y, b.y)
			local keep = table.create(#S, false)
			dp(S, Y, 1, #S, DP_TOL, keep)
			for k = 2, #S - 1 do
				if keep[k] then
					table.insert(pts, { S[k], Y[k], 1 })
				end
			end
		end
	end
	-- the radius each crest needs: the class crest, or FastCrest.crestR after a long straight run-up
	local runCache: { [number]: number } = {}
	local function crestFor(sv: number): number
		if cls.crestR >= FC.crestR then
			return 0
		end
		local r = runCache[sv]
		if r == nil then
			r = runUp(path, hairpins, sv)
			runCache[sv] = r
		end
		return if r > FC.runUp then FC.crestR else 0
	end
	-- the largest radius whose curve at PVI sv (grade change dg) stays out of every hairpin core
	local function hairpinCap(sv: number, dg: number): number
		local cap = math.huge
		for _, h in hairpins do
			local c0, c1 = h[1] + Island.HairpinCore, h[2] - Island.HairpinCore
			local gap = if sv < c0 then c0 - sv elseif sv > c1 then sv - c1 else 0
			cap = math.min(cap, 2 * gap / math.abs(dg))
		end
		return cap
	end
	local function radii(pvS: { number }, pvY: { number }): { number }
		local R = table.create(#pvS, 0)
		for i = 2, #pvS - 1 do
			local sv = pvS[i]
			local gIn = (pvY[i] - pvY[i - 1]) / (pvS[i] - pvS[i - 1])
			local gOut = (pvY[i + 1] - pvY[i]) / (pvS[i + 1] - pvS[i])
			local dg = gOut - gIn
			if math.abs(dg) > 1e-9 then
				local base = if dg < 0 then cls.crestR else cls.sagR
				local r = base
				if dg < 0 then
					r = math.max(r, crestFor(sv))
				end
				-- a curve (at its smaller, base radius) that covers a tee mouth gets TeeCurve.minR
				local half = base * math.abs(dg) / 2
				for _, t in tees do
					if sv + half > t[1] - t[2] and sv - half < t[1] + t[2] then
						r = math.max(r, TC.minR)
					end
				end
				if r > base then
					r = math.max(base, math.min(r, hairpinCap(sv, dg)))
				end
				R[i] = if r > base + 1e-6 then math.floor(r + 0.5) else 0
			end
		end
		return R
	end
	-- drop free PVIs until every vertical curve gets its full length
	for _ = 1, 600 do
		local pvS, pvY = {}, {}
		for _, p in pts do
			table.insert(pvS, p[1])
			table.insert(pvY, p[2])
		end
		local Lc, need = RoadPath.curveLengths(pvS, pvY, cls.crestR, cls.sagR, radii(pvS, pvY))
		local worst, wi = -1, -1
		for i = 2, #pts - 1 do
			if Lc[i] < need[i] * 0.97 then
				-- candidates: this PVI if free, else its free neighbours
				for _, j in { i, i - 1, i + 1 } do
					if j > 1 and j < #pts and pts[j][3] == 1 then
						local score = need[i] - Lc[i]
						if score > worst then
							worst, wi = score, j
						end
					end
				end
			end
		end
		if wi < 0 then
			break
		end
		table.remove(pts, wi)
	end
	local pvS, pvY = {}, {}
	for _, p in pts do
		table.insert(pvS, p[1])
		table.insert(pvY, p[2])
	end
	local R = radii(pvS, pvY)
	local out = {}
	for i, p in pts do
		table.insert(out, if R[i] > 0 then { p[1], p[2], R[i] } else { p[1], p[2] })
	end
	return out
end

-- ---------------------------------------------------------------------------------------------
-- One road
-- ---------------------------------------------------------------------------------------------
type Out = {
	id: string,
	name: string,
	class: string,
	kind: string,
	plan: { { number } },
	profile: { { number } },
	structures: { { any } },
	hairpins: { { number } },
	from: { [string]: any },
	to: { [string]: any },
}
local outs: { Out } = {}

local function rnd(v: number, q: number?): number
	local k = q or 100
	return math.floor(v * k + 0.5) / k
end

local function nearestRegion(x: number, z: number): string
	local best, name = math.huge, "Island"
	for _, r in Island.Regions do
		if r.scale > 0 then
			local d = math.sqrt((x - r.x) ^ 2 + (z - r.z) ^ 2) / r.scale
			if d < best then
				best, name = d, r.name
			end
		end
	end
	return name
end

local finish: (
	design: Island.RoadDesign,
	plan: { { number } },
	profile: { { number } },
	structures: { { any } },
	hairpins: { { number } },
	fromRec: { [string]: any },
	toRec: { [string]: any }
) -> ()

-- The fill a road is lifted for (IslandShape.fillAt, which tools/check_island.luau uses too): the
-- larger of the centreline's and each kerb edge's fill over the designed ground, the natural ground
-- with only the faces graded in (IslandShape.designed: the faces as last generated, so a change to
-- Island.Faces needs a second fit). The pads, the plazas and the roads' own cut and fill cones are
-- made ground and do not count, so a road on a pad's fill cone or a sidehill embankment is measured
-- from the mountain under it. The zone is the natural ground's (lagoon, sea).

-- Lifted structures: runs where that fill is over MAX_FILL, or the road crosses a gorge or the sea,
-- extended while the centreline's fill is over 12 (where an abutment can stand) and at least 40
-- long, become viaducts (arches over short wet runs), named after the nearest region; lagoon runs
-- become the causeway. Appends to `structures` and sorts it by station.
local function liftRuns(design: Island.RoadDesign, fitted: RoadPath.Path, structures: { { any } })
	local n = fitted.n
	local lift = table.create(n, false)
	local wet = table.create(n, 0) -- 1 lagoon, 2 gorge or sea
	local centres = table.create(n, 0)
	for k = 1, n do
		local fill, centre, zone = IslandShape.fillAt(fitted, fitted.ss[k])
		local h = IslandShape.designed(fitted.xs[k], fitted.zs[k])
		centres[k] = centre
		if zone == IslandShape.Zone.Lagoon then
			wet[k] = 1
		elseif h < W - 1 then
			wet[k] = 2
		end
		lift[k] = fill > MAX_FILL or wet[k] == 2
	end
	-- runs of lift, extended while the centreline's fill > 12, at least 40 long
	local k = 1
	while k <= n do
		if lift[k] then
			local a, b = k, k
			while b + 1 <= n and lift[b + 1] do
				b += 1
			end
			while a > 1 and centres[a - 1] > 12 do
				a -= 1
			end
			while b < n and centres[b + 1] > 12 do
				b += 1
			end
			local s0, s1 = fitted.ss[a], fitted.ss[b]
			if s1 - s0 >= 40 then
				local wetRun = false
				for q = a, b do
					if wet[q] == 2 then
						wetRun = true
					end
				end
				local mx, mz = fitted.xs[(a + b) // 2], fitted.zs[(a + b) // 2]
				local kind = if wetRun and s1 - s0 < 320 then "arch" else "viaduct"
				local noun = if kind == "arch" then " Arch" else " Viaduct"
				-- named after the region; a second structure in the same region takes its road's name
				local name = nearestRegion(mx, mz) .. noun
				if usedNames[name] then
					name = design.name:gsub(" Road$", "") .. noun
				end
				-- merge with the previous structure if close
				local prev = structures[#structures]
				if prev ~= nil and s0 - (prev[3] :: number) < 60 and prev[1] == kind then
					prev[3] = rnd(s1)
				else
					usedNames[name] = true
					table.insert(structures, { kind, rnd(s0), rnd(s1), name })
				end
			end
			k = b + 1
		else
			k += 1
		end
	end
	-- lagoon causeway runs (terrain fill, kept for naming and armour)
	k = 1
	while k <= n do
		if wet[k] == 1 then
			local a, b = k, k
			while b + 1 <= n and wet[b + 1] == 1 do
				b += 1
			end
			table.insert(structures, { "causeway", rnd(fitted.ss[a]), rnd(fitted.ss[b]), "Glasswater Causeway" })
			k = b + 1
		else
			k += 1
		end
	end
	table.sort(structures, function(p, q)
		return (p[2] :: number) < (q[2] :: number)
	end)
end

-- A hand-designed alignment (RoadDesign.alignment): plan, profile and hairpins are taken as given.
-- Each end is resolved to the pad edge or through-road kerb the plan end sits on (a tee's station is
-- the one whose kerb point is the plan end), and the level end of the profile is moved to that pad's
-- or through road's height (reported).
local function fitAlignment(design: Island.RoadDesign)
	local al = design.alignment :: Island.Alignment
	local plan: { { number } } = {}
	for _, p in al.plan do
		table.insert(plan, { p[1], p[2], p[3] or 0 })
	end
	local profile: { { number } } = {}
	for _, p in al.profile do
		table.insert(profile, if p[3] ~= nil then { p[1], p[2], p[3] } else { p[1], p[2] })
	end
	local n = #plan

	local function resolve(e: Island.RoadEnd, px: number, pz: number, qx: number, qz: number, at: string): (number, { [string]: any })
		local x, z, nx, nz, y, rec
		if e.pad ~= nil then
			x, z, nx, nz, y = padEnd(e)
			rec = { kind = "pad", pad = e.pad, edge = e.edge }
		elseif e.tee ~= nil then
			local through = built[e.tee :: string]
			assert(through ~= nil, "tee onto a road not built yet: " .. tostring(e.tee))
			local s = stationNear(through, px, pz)
			for _ = 1, 8 do
				local cx, _, cz, tx, tz = RoadPath.eval(through, s)
				s = math.clamp(s + (px - cx) * tx + (pz - cz) * tz, 0, through.length)
			end
			s = rnd(s)
			local cx, cy, cz, tx, tz = RoadPath.eval(through, s)
			nx, nz = -tz, tx
			local side = 1
			if (qx - cx) * nx + (qz - cz) * nz < 0 then
				nx, nz = -nx, -nz
				side = -1
			end
			local half = through.width / 2 + through.kerb
			x, z, y = cx + nx * half, cz + nz * half, cy
			rec = { kind = "tee", road = through.id, s = s, side = side, x = x, z = z, y = y }
		else
			error("road end needs a pad or a tee")
		end
		local off = math.sqrt((x - px) ^ 2 + (z - pz) ^ 2)
		assert(off < 0.5, ("%s %s: plan end (%.2f, %.2f) is %.2f from its %s"):format(design.id, at, px, pz, off, rec.kind))
		local dx, dz = qx - px, qz - pz
		local d = math.sqrt(dx * dx + dz * dz)
		local skew = math.deg(math.acos(math.clamp((dx * nx + dz * nz) / d, -1, 1)))
		note("  %s %s: %s %s, plan end off by %.3f, leaves %.2f degrees off square, height %.3f", design.id, at, rec.kind, rec.pad or rec.road, off, skew, y)
		return y, rec
	end
	local sy, fromRec = resolve(design.from, plan[1][1], plan[1][2], plan[2][1], plan[2][2], "start")
	local ey, toRec = resolve(design.to, plan[n][1], plan[n][2], plan[n - 1][1], plan[n - 1][2], "end")

	-- the level ends of the profile follow the resolved heights
	local function snap(first: boolean, y: number)
		local L = profile[#profile][1]
		local y0 = if first then profile[1][2] else profile[#profile][2]
		local dy = y - y0
		for _, p in profile do
			-- the level PVIs of the end: within the stub and the half curve that follows it
			local inEnd = if first then p[1] <= 2 * STUB + 20 else p[1] >= L - 2 * STUB - 20
			if inEnd and math.abs(p[2] - y0) < 0.05 then
				p[2] = rnd(p[2] + dy, 1000)
			end
		end
		if math.abs(dy) > 0.001 then
			note("  %s %s height moved by %.3f to %.3f", design.id, if first then "start" else "end", dy, y)
		end
	end
	snap(true, sy)
	snap(false, ey)

	local hairpins: { { number } } = {}
	for _, h in al.hairpins do
		table.insert(hairpins, { h[1], h[2] })
	end
	local structures: { { any } } = {}
	for _, st in al.structures or {} do
		table.insert(structures, { st[1], st[2], st[3], st[4] })
		usedNames[st[4] :: string] = true
	end
	-- the same lift rule as a fitted road (fill over MAX_FILL, gorge or sea), outside any structure
	-- the design gives
	if design.kind == "paved" then
		local fitted = RoadPath.make({
			id = design.id,
			name = design.name,
			class = design.class,
			kind = design.kind,
			plan = plan,
			profile = profile,
			hairpins = hairpins,
		} :: any)
		local found: { { any } } = {}
		liftRuns(design, fitted, found)
		for _, st in found do
			local clear = true
			for _, g in al.structures or {} do
				if (st[2] :: number) < (g[3] :: number) and (st[3] :: number) > (g[2] :: number) then
					clear = false
				end
			end
			if clear then
				table.insert(structures, st)
				note("  %s: %s %s at s %.0f..%.0f (fill over %d)", design.id, st[1], st[4], st[2], st[3], MAX_FILL)
			end
		end
		table.sort(structures, function(p, q)
			return (p[2] :: number) < (q[2] :: number)
		end)
	end
	finish(design, plan, profile, structures, hairpins, fromRec, toRec)
end

local function fitRoad(design: Island.RoadDesign)
	if design.alignment ~= nil then
		fitAlignment(design)
		return
	end
	local cls = Island.RoadClasses[design.class]
	assert(cls ~= nil, "class " .. design.class)
	local verts: { V } = {}
	local fromRec, toRec

	-- expand the middle first so tees can see which way the road leaves
	local mid: { V } = {}
	for _, p in design.points do
		if p.stack ~= nil then
			local st = stackById[p.stack]
			assert(st ~= nil, "unknown stack " .. p.stack)
			for _, v in expandStack(st, cls) do
				table.insert(mid, v)
			end
		else
			table.insert(mid, { x = p.x, z = p.z, r = p.r or 0, y = p.y, auto = p.y == nil, lock = p.lock })
		end
	end

	local function resolve(e: Island.RoadEnd, toward: V?): (number, number, number, number, number, { [string]: any })
		if e.pad ~= nil then
			local x, z, nx, nz, y = padEnd(e)
			return x, z, nx, nz, y, { kind = "pad", pad = e.pad, edge = e.edge }
		elseif e.tee ~= nil then
			local tv = toward :: V
			return teeEnd(e, tv.x, tv.z)
		end
		error("road end needs a pad or a tee")
	end

	local sx, sz, snx, snz, sy, srec
	local ex, ez, enx, enz, ey, erec
	if design.kind == "bridge" then
		sx, sz, snx, snz, sy, srec = resolve(design.from, nil)
		ex, ez, enx, enz, ey, erec = resolve(design.to, nil)
	else
		local firstMid = mid[1]
		local lastMid = mid[#mid]
		-- for a tee with no middle points, aim at the other end's pad/tee point
		sx, sz, snx, snz, sy, srec = resolve(design.from, firstMid or { x = design.to.x or 0, z = design.to.z or 0, r = 0, auto = true })
		ex, ez, enx, enz, ey, erec = resolve(design.to, lastMid or { x = sx, z = sz, r = 0, auto = true })
	end
	fromRec, toRec = srec, erec

	if design.kind == "bridge" then
		table.insert(verts, { x = sx, z = sz, r = 0, y = sy, auto = false })
		table.insert(verts, { x = ex, z = ez, r = 0, y = ey, auto = false })
	else
		-- stub length: room for a fillet of the class minR after the end's level, straight run
		local function stubLen(px: number, pz: number, nx: number, nz: number, tx: number, tz: number, straight: number): number
			local dx, dz = tx - px, tz - pz
			local d = math.sqrt(dx * dx + dz * dz)
			local c = math.clamp((dx * nx + dz * nz) / d, -1, 1)
			local th = math.acos(c)
			return math.clamp(cls.minR * math.tan(th / 2) + straight + 4, STUB, 260)
		end
		local function endRun(rec: { [string]: any }): number
			return if design.kind == "trail" then TRAIL_END elseif rec.kind == "pad" then PAD_END else TEE_END
		end
		local first = mid[1] or { x = ex, z = ez }
		local last = mid[#mid] or { x = sx, z = sz }
		local q0, q1 = endRun(srec), endRun(erec)
		local l0 = stubLen(sx, sz, snx, snz, first.x, first.z, q0)
		local l1 = stubLen(ex, ez, enx, enz, last.x, last.z, q1)
		table.insert(verts, { x = sx, z = sz, r = 0, y = sy, auto = false })
		table.insert(verts, { x = sx + snx * l0, z = sz + snz * l0, r = -1, auto = true, stub = l0, straight = q0 })
		for _, v in mid do
			table.insert(verts, v)
		end
		table.insert(verts, { x = ex + enx * l1, z = ez + enz * l1, r = -1, auto = true, stub = l1, straight = q1 })
		table.insert(verts, { x = ex, z = ez, r = 0, y = ey, auto = false })
	end

	-- stub fillets: largest radius whose tangent fits in the stub (minus the level part) and the next leg
	local function seg(a: V, b: V): number
		return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
	end
	local function tanLen(i: number, r: number): number
		local a, v, b = verts[i - 1], verts[i], verts[i + 1]
		local ax, az = v.x - a.x, v.z - a.z
		local bx, bz = b.x - v.x, b.z - v.z
		local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
		local th = math.atan2(math.abs(ax * bz - az * bx) / (la * lb), (ax * bx + az * bz) / (la * lb))
		return r * math.tan(th / 2), th
	end
	for i = 2, #verts - 1 do
		if verts[i].r < 0 then
			local _, th = tanLen(i, 1)
			local room = (verts[i].stub or STUB) - (verts[i].straight or TRAIL_END)
			local other = if i == 2 then i + 1 else i - 1
			local otherT = if verts[other].r > 0 then tanLen(other, verts[other].r) else 0
			-- the next fillet may want the whole leg: the stub keeps half its room at least (the
			-- shrink below then shares the leg between the two), so it never ends in a kink
			room = math.min(room, math.max(seg(verts[i], verts[other]) - otherT - 8, room / 2))
			local r = if th > 1e-4 then math.max(0, room) / math.tan(th / 2) else 0
			verts[i].r = math.min(r, 2000)
		end
	end

	-- fillets that do not fit their legs shrink in proportion (reported)
	for _ = 1, 4 do
		for i = 1, #verts - 1 do
			local a, b = verts[i], verts[i + 1]
			local ta = if i > 1 and a.r > 0 then tanLen(i, a.r) else 0
			local tb = if i + 1 < #verts and b.r > 0 then tanLen(i + 1, b.r) else 0
			local room = seg(a, b) - 4
			if ta + tb > room and ta + tb > 0 then
				local k = room / (ta + tb)
				if a.stack == nil and i > 1 and a.r > 0 then
					note("  %s: vertex %d (%.0f, %.0f) r %.0f -> %.0f", design.id, i, a.x, a.z, a.r, a.r * k)
					a.r *= k
				end
				if b.stack == nil and i + 1 < #verts and b.r > 0 then
					note("  %s: vertex %d (%.0f, %.0f) r %.0f -> %.0f", design.id, i + 1, b.x, b.z, b.r, b.r * k)
					b.r *= k
				end
			end
		end
	end

	local plan: { { number } } = {}
	for _, v in verts do
		table.insert(plan, { v.x, v.z, v.r })
	end
	-- provisional path (flat) for stations
	local ok, pathOrErr = pcall(RoadPath.make, {
		id = design.id,
		name = design.name,
		class = design.class,
		kind = design.kind,
		plan = plan,
		profile = { { 0, 0 }, { 1, 0 } },
	} :: any)
	if not ok then
		error(("%s: %s"):format(design.id, tostring(pathOrErr)))
	end
	local path = pathOrErr :: RoadPath.Path
	local L = path.length
	local vS = path.vertexS

	local profile: { { number } }
	local hairpins: { { number } } = {}
	if design.kind == "bridge" then
		local deck = design.deck :: { yEnd: number, yMid: number, flat: number }
		profile = {
			{ 0, deck.yEnd },
			{ deck.flat, deck.yEnd },
			{ L / 2, deck.yMid },
			{ L - deck.flat, deck.yEnd },
			{ L, deck.yEnd },
		}
	else
		-- stack heights follow the built path: the fillets at a stack's first and last vertex cut the
		-- corner, so the climb is set from the arc length actually driven (legs at the class grade,
		-- hairpins at the hairpin grade), starting from the stack's y0 at its first vertex
		local runStack: string?, runS, runY = nil, 0, 0
		local grade = cls.maxGrade
		local hg = cls.hairpinGrade or 0.045
		local i = 1
		while i <= #verts do
			local v = verts[i]
			if v.stack == nil then
				runStack = nil
			elseif v.stack ~= runStack then
				runStack, runS, runY = v.stack, vS[i], v.y :: number
			else
				local sgn = if (stackById[v.stack :: string] :: Island.Stack).climb then 1 else -1
				if v.hairpin == 1 then
					local q = math.pi * v.r / 4
					local sa = vS[i] - q
					local ya = runY + sgn * grade * (sa - runS)
					v.y = ya + sgn * hg * (vS[i] - sa)
					verts[i + 1].y = ya + sgn * hg * (vS[i + 1] - sa)
					runS = vS[i + 1] + q
					runY = ya + sgn * hg * (runS - sa)
					i += 1
				else
					v.y = runY + sgn * grade * (vS[i] - runS)
					runS, runY = vS[i], v.y :: number
				end
			end
			i += 1
		end
		-- the level ends: anchors at a0 and L - a1 carry the end heights; each moves out until the
		-- vertical curve after it starts no nearer the end than the end's level run (PAD_END, TEE_END)
		local a0, a1 = LEVEL, LEVEL
		local need0, need1 = endLevel(fromRec), endLevel(toRec)
		local tw = teeWindows(path, design.id)
		for pass = 1, 6 do
			local anchors: { Anchor } = {
				{ s = 0, y = sy, lockedNext = true },
				{ s = a0, y = sy, lockedNext = false },
				{ s = L - a1, y = ey, lockedNext = true },
				{ s = L, y = ey, lockedNext = false },
			}
			for i, v in verts do
				if v.y ~= nil and i > 1 and i < #verts then
					-- straight grade to the next vertex when both are fixed stack vertices
					local nxt = verts[i + 1]
					local locked = (v.stack ~= nil and nxt ~= nil and nxt.stack == v.stack and nxt.y ~= nil) or v.lock == true
					table.insert(anchors, { s = vS[i], y = v.y :: number, lockedNext = locked })
				end
				if v.hairpin == 1 then
					local r = v.r
					local q = math.pi * r / 4
					local y1, y2 = v.y :: number, verts[i + 1].y :: number
					local half = (y2 - y1) / 2
					table.insert(anchors, { s = vS[i] - q, y = y1 - half, lockedNext = true })
					table.insert(anchors, { s = vS[i + 1] + q, y = y2 + half, lockedNext = true })
				end
			end
			hairpins = {}
			for i, v in verts do
				if v.hairpin == 1 then
					local q = math.pi * v.r / 4
					table.insert(hairpins, { rnd(vS[i] - q), rnd(vS[i + 1] + q) })
				end
			end
			profile = fitProfile(path, cls, anchors, design.kind == "trail", hairpins, tw)
			if design.kind == "trail" then
				break
			end
			local made = RoadPath.make({ id = design.id, name = design.name, class = design.class, kind = design.kind, plan = plan, profile = profile } :: any)
			local m = #made.pvS
			local lev0 = if math.abs(made.pvY[2] - made.pvY[1]) < 1e-6 then made.pvS[2] - made.pvL[2] / 2 else 0
			local lev1 = if math.abs(made.pvY[m - 1] - made.pvY[m]) < 1e-6 then made.pvS[m] - made.pvS[m - 1] - made.pvL[m - 1] / 2 else 0
			if lev0 >= need0 - 0.01 and lev1 >= need1 - 0.01 then
				break
			end
			if lev0 < need0 - 0.01 then
				a0 += need0 - lev0 + 0.5
			end
			if lev1 < need1 - 0.01 then
				a1 += need1 - lev1 + 0.5
			end
			if pass == 6 then
				note("  %s: level ends %.1f and %.1f (need %d and %d)", design.id, lev0, lev1, need0, need1)
			end
		end
	end

	-- the fitted path
	local fitted = RoadPath.make({
		id = design.id,
		name = design.name,
		class = design.class,
		kind = design.kind,
		plan = plan,
		profile = profile,
	} :: any)

	-- structures
	local structures: { { any } } = {}
	if design.kind == "bridge" then
		local b
		for _, br in Island.Bridges do
			if br.road == design.id then
				b = br
			end
		end
		assert(b ~= nil, "bridge data for " .. design.id)
		local s0 = b.halfLength - b.anchorX
		table.insert(structures, { "suspension", rnd(s0), rnd(L - s0), b.name })
	elseif design.kind == "paved" then
		liftRuns(design, fitted, structures)
	end
	-- name the gorge arch
	for _, st in structures do
		if st[1] == "arch" then
			local s = ((st[2] :: number) + (st[3] :: number)) / 2
			local x, z = RoadPath.planAt(fitted, s)
			if x > 4400 and z > 1850 and z < 2250 then
				st[4] = "Kestrel Gorge Arch"
			end
		end
	end

	finish(design, plan, profile, structures, hairpins, fromRec, toRec)
end

-- the built road, its junction records and its generated entry
function finish(
	design: Island.RoadDesign,
	plan: { { number } },
	profile: { { number } },
	structures: { { any } },
	hairpins: { { number } },
	fromRec: { [string]: any },
	toRec: { [string]: any }
)
	local final = RoadPath.make({
		id = design.id,
		name = design.name,
		class = design.class,
		kind = design.kind,
		plan = plan,
		profile = profile,
		structures = structures,
		hairpins = hairpins,
	} :: any)
	built[design.id] = final
	local L = final.length

	if fromRec.kind == "tee" then
		fromRec.branch = design.id
		fromRec.at = "start"
		table.insert(junctions, fromRec)
	else
		table.insert(junctions, { kind = "pad", pad = fromRec.pad, edge = fromRec.edge, branch = design.id, at = "start" })
	end
	if toRec.kind == "tee" then
		toRec.branch = design.id
		toRec.at = "end"
		table.insert(junctions, toRec)
	else
		table.insert(junctions, { kind = "pad", pad = toRec.pad, edge = toRec.edge, branch = design.id, at = "end" })
	end

	local rp: { { number } } = {}
	for _, p in plan do
		table.insert(rp, { rnd(p[1], 1000), rnd(p[2], 1000), rnd(p[3], 1000) })
	end
	local pr: { { number } } = {}
	for _, p in profile do
		table.insert(pr, if p[3] ~= nil then { rnd(p[1]), rnd(p[2]), p[3] } else { rnd(p[1]), rnd(p[2]) })
	end
	table.insert(outs, {
		id = design.id,
		name = design.name,
		class = design.class,
		kind = design.kind,
		plan = rp,
		profile = pr,
		structures = structures,
		hairpins = hairpins,
		from = fromRec,
		to = toRec,
	})
	note("%-14s %-9s L %7.0f  PVIs %3d  structures %d", design.id, design.class, L, #profile, #structures)
end

for _, d in Island.Roads do
	fitRoad(d)
end

if REPORT then
	print(table.concat(log, "\n"))
	return
end

-- ---------------------------------------------------------------------------------------------
-- Emit Config/IslandRoads
-- ---------------------------------------------------------------------------------------------
local function num(v: number): string
	local s = ("%.3f"):format(v)
	s = s:gsub("0+$", ""):gsub("%.$", "")
	if s == "-0" then
		s = "0"
	end
	return s
end
local lines: { string } = {}
local function w(s: string)
	table.insert(lines, s)
end
local function tuples(list: { { number } }, perLine: number): { string }
	local out = {}
	local row = {}
	for _, t in list do
		local parts = {}
		for _, v in t do
			table.insert(parts, num(v))
		end
		table.insert(row, "{ " .. table.concat(parts, ", ") .. " }")
		if #row >= perLine then
			table.insert(out, table.concat(row, ", ") .. ",")
			row = {}
		end
	end
	if #row > 0 then
		table.insert(out, table.concat(row, ", ") .. ",")
	end
	return out
end

w("--!strict")
w("-- GENERATED by tools/island_fit.luau from Config/Island. Do not edit by hand: change the control")
w("-- points in Config/Island and run `luau --codegen tools/island_fit.luau > src/shared/Config/IslandRoads.luau`,")
w("-- then `luau --codegen tools/check_island.luau`.")
w("--")
w("-- Roads: plan {x, z, r} (fillet radius r at each vertex), profile {s, y} PVIs (vertical curves from")
w("-- the class crestR / sagR) or {s, y, R} (a fast crest's own radius, Island.FastCrest; see")
w("-- Island/RoadPath), structures {kind, s0, s1, name}, hairpins {s0, s1}")
w("-- (widened to the class hairpinWidth), and the two ends. Faces: planar ground under stretches of road")
w("-- (Island.Faces, and the face under each switchback stack).")
w("local IslandRoads = {}")
w("")
w(("IslandRoads.VERSION = %d"):format(Island.VERSION))
w("")
w("IslandRoads.Roads = {")
for _, o in outs do
	w("\t{")
	w(("\t\tid = %q,"):format(o.id))
	w(("\t\tname = %q,"):format(o.name))
	w(("\t\tclass = %q,"):format(o.class))
	w(("\t\tkind = %q,"):format(o.kind))
	w("\t\tplan = {")
	for _, l in tuples(o.plan, 4) do
		w("\t\t\t" .. l)
	end
	w("\t\t},")
	w("\t\tprofile = {")
	for _, l in tuples(o.profile, 6) do
		w("\t\t\t" .. l)
	end
	w("\t\t},")
	w("\t\tstructures = {")
	for _, st in o.structures do
		w(("\t\t\t{ %q, %s, %s, %q },"):format(st[1], num(st[2]), num(st[3]), st[4]))
	end
	w("\t\t},")
	w("\t\thairpins = {")
	for _, l in tuples(o.hairpins, 6) do
		w("\t\t\t" .. l)
	end
	w("\t\t},")
	local function endStr(e: { [string]: any }): string
		if e.kind == "pad" then
			return ("{ kind = \"pad\", pad = %q, edge = %q }"):format(e.pad, e.edge)
		end
		return ("{ kind = \"tee\", road = %q, s = %s, side = %d }"):format(e.road, num(e.s), e.side)
	end
	w(("\t\tfrom = %s,"):format(endStr(o.from)))
	w(("\t\tto = %s,"):format(endStr(o.to)))
	w("\t},")
end
w("}")
w("")
w("IslandRoads.Faces = {")
for _, f in faces do
	w(
		("\t{ stack = %q, ox = %s, oz = %s, ux = %s, uz = %s, vx = %s, vz = %s, u0 = %s, u1 = %s, W = %s, y0 = %s, y1 = %s, margin = 24, blend = 150 },"):format(
			f.stack,
			num(f.ox),
			num(f.oz),
			("%.5f"):format(f.ux),
			("%.5f"):format(f.uz),
			("%.5f"):format(f.vx),
			("%.5f"):format(f.vz),
			num(f.u0),
			num(f.u1),
			num(f.W),
			num(f.y0),
			num(f.y1)
		)
	)
end
w("}")
w("")
w("-- Every place two roads meet. tee: `branch` starts or ends on `road`'s kerb edge at station s,")
w("-- on its left (side 1) or right (side -1). pad: `branch` starts or ends on a pad edge.")
w("IslandRoads.Junctions = {")
for _, j in junctions do
	if j.kind == "tee" then
		w(
			("\t{ kind = \"tee\", road = %q, s = %s, side = %d, branch = %q, at = %q, x = %s, z = %s, y = %s },"):format(
				j.road,
				num(j.s),
				j.side,
				j.branch,
				j.at,
				num(j.x),
				num(j.z),
				num(j.y)
			)
		)
	else
		w(("\t{ kind = \"pad\", pad = %q, edge = %q, branch = %q, at = %q },"):format(j.pad, j.edge, j.branch, j.at))
	end
end
w("}")
w("")
w("return IslandRoads")
print(table.concat(lines, "\n"))
