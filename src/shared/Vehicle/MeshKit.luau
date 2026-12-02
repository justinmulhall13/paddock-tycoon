--!strict
-- MeshKit: smooth mesh bodies built from code. The geometry half is plain Luau on the native
-- `vector` type (a Vector3 in Roblox), so the plain `luau` CLI runs it too (tests, OBJ export,
-- tools/mesh); the server half (available, bake, baked) turns a channel into a MeshPart through an
-- EditableMesh baked into DataModel content (AssetService:CreateDataModelContentAsync), which
-- replicates to every client, survives :Clone() and recolours with .Color like any BasePart.
--
-- A Mesh is { [channel]: { pos, nrm, tris } }: one channel per livery region / material, one
-- MeshPart each. Triangles wind counter-clockwise about the outward normal (Roblox's front face;
-- positive signed volume for a closed channel). Normals are per vertex: a vertex shared by two
-- faces shades smooth; a crease is two vertices at the same point with their own normals.
--
-- Surfaces: `loft` is a body lofted through half-sections (control points from the keel on the
-- centreline round the right side to the top on the centreline), centripetal Catmull-Rom along and
-- round it, mirrored in x. Channels are regions of one surface (`shell`, by a paint function of the
-- surface parameters), so their borders share vertices and shade as one; graphics laid on top
-- (`patch`) take the surface's own normals, so they read as paint, or stand proud with a skirt.
local MeshKit = {}

export type Chan = { pos: { vector }, nrm: { vector }, tris: { { number } } }
export type Mesh = { [string]: Chan }
-- a station: z (metres or studs, the caller's unit), half-section points { x, y } from the keel
-- (x = 0) round to the top (x = 0), a rake (each point moved forward by rake * (y - yref)) and an
-- optional per-point z shift
export type Station = { z: number, pts: { { number } }, rake: number?, yref: number?, dz: { number }? }
export type Loft = {
	st: { { vector } },
	cols: { { vector } },
	nst: number,
	ncp: number,
	sharpS: { [number]: boolean },
	sharpU: { [number]: boolean },
}
export type ShellOpts = { perU: number?, perS: number?, u0: number?, u1: number?, s0: number?, s1: number?, mirror: boolean? }
export type PatchOpts = { perU: number?, perS: number?, raised: boolean?, mirror: boolean?, skirt: number? }

local V = vector.create
local function mirrorV(p: vector): vector
	return V(-p.x, p.y, p.z)
end
local function unit(p: vector, fallback: vector?): vector
	local m = vector.magnitude(p)
	if m < 1e-12 then
		return fallback or V(0, 1, 0)
	end
	return p / m
end
MeshKit.unit = unit
MeshKit.mirrorV = mirrorV

------------------------------------------------------------------------------------------------
-- mesh plumbing

function MeshKit.chan(m: Mesh, name: string): Chan
	local c = m[name]
	if not c then
		c = { pos = {}, nrm = {}, tris = {} }
		m[name] = c
	end
	return c
end

-- appends vertices (with normals) and triangles (1-based into `pos`) to a channel
function MeshKit.add(m: Mesh, name: string, pos: { vector }, nrm: { vector }, tris: { { number } })
	local c = MeshKit.chan(m, name)
	local base = #c.pos
	for i, p in pos do
		table.insert(c.pos, p)
		table.insert(c.nrm, nrm[i])
	end
	for _, t in tris do
		table.insert(c.tris, { t[1] + base, t[2] + base, t[3] + base })
	end
end

function MeshKit.merge(into: Mesh, from: Mesh)
	for name, c in from do
		MeshKit.add(into, name, c.pos, c.nrm, c.tris)
	end
end

-- the mirror image in x (winding flipped so it still faces out)
function MeshKit.mirror(m: Mesh): Mesh
	local out: Mesh = {}
	for name, c in m do
		local pos, nrm, tris = table.create(#c.pos), table.create(#c.nrm), table.create(#c.tris)
		for i, p in c.pos do
			pos[i] = mirrorV(p)
			nrm[i] = mirrorV(c.nrm[i])
		end
		for i, t in c.tris do
			tris[i] = { t[1], t[3], t[2] }
		end
		out[name] = { pos = pos, nrm = nrm, tris = tris }
	end
	return out
end

-- adds `part` and its mirror image
function MeshKit.both(into: Mesh, part: Mesh)
	MeshKit.merge(into, part)
	MeshKit.merge(into, MeshKit.mirror(part))
end

-- a copy with every point through `fp` and every normal through `fn` (default: the same linear
-- part, for rotations and uniform scales: pass fn for anything else)
function MeshKit.transform(m: Mesh, fp: (vector) -> vector, fn: ((vector) -> vector)?): Mesh
	local out: Mesh = {}
	local o = fp(V(0, 0, 0))
	local nf = fn or function(n: vector): vector
		return unit(fp(n) - o)
	end
	for name, c in m do
		local pos, nrm = table.create(#c.pos), table.create(#c.nrm)
		for i, p in c.pos do
			pos[i] = fp(p)
			nrm[i] = nf(c.nrm[i])
		end
		local tris = table.create(#c.tris)
		for i, t in c.tris do
			tris[i] = { t[1], t[2], t[3] }
		end
		out[name] = { pos = pos, nrm = nrm, tris = tris }
	end
	return out
end

function MeshKit.scale(m: Mesh, k: number): Mesh
	return MeshKit.transform(m, function(p: vector): vector
		return p * k
	end, function(n: vector): vector
		return n
	end)
end

function MeshKit.bbox(m: Mesh, only: { string }?): (vector, vector)
	local lo, hi = V(math.huge, math.huge, math.huge), V(-math.huge, -math.huge, -math.huge)
	for name, c in m do
		if only == nil or table.find(only, name) then
			for _, p in c.pos do
				lo = vector.min(lo, p)
				hi = vector.max(hi, p)
			end
		end
	end
	return lo, hi
end

function MeshKit.signedVolume(c: Chan): number
	local vol = 0
	for _, t in c.tris do
		local a, b, d = c.pos[t[1]], c.pos[t[2]], c.pos[t[3]]
		vol += vector.dot(a, vector.cross(b, d)) / 6
	end
	return vol
end

function MeshKit.counts(m: Mesh): (number, number)
	local nv, nt = 0, 0
	for _, c in m do
		nv += #c.pos
		nt += #c.tris
	end
	return nv, nt
end

-- Wavefront OBJ text, one object per channel (sorted by name)
function MeshKit.toObj(m: Mesh): string
	local names = {}
	for name in m do
		table.insert(names, name)
	end
	table.sort(names)
	local out = {}
	local base = 0
	for _, name in names do
		local c = m[name]
		table.insert(out, "o " .. name)
		for _, p in c.pos do
			table.insert(out, string.format("v %.5f %.5f %.5f", p.x, p.y, p.z))
		end
		for _, n in c.nrm do
			table.insert(out, string.format("vn %.4f %.4f %.4f", n.x, n.y, n.z))
		end
		for _, t in c.tris do
			local a, b, d = t[1] + base, t[2] + base, t[3] + base
			table.insert(out, string.format("f %d//%d %d//%d %d//%d", a, a, b, b, d, d))
		end
		base += #c.pos
	end
	return table.concat(out, "\n") .. "\n"
end

-- appends a triangle wound counter-clockwise about `outward`
local function orientedTri(tris: { { number } }, pos: { vector }, a: number, b: number, c: number, outward: vector)
	local n = vector.cross(pos[b] - pos[a], pos[c] - pos[a])
	if vector.dot(n, outward) >= 0 then
		table.insert(tris, { a, b, c })
	else
		table.insert(tris, { a, c, b })
	end
end
MeshKit.orientedTri = orientedTri

------------------------------------------------------------------------------------------------
-- splines

-- centripetal Catmull-Rom between p1 and p2
local function knot(ti: number, a: vector, b: vector): number
	return ti + math.max(vector.magnitude(b - a), 1e-9) ^ 0.5
end
local function cr(p0: vector, p1: vector, p2: vector, p3: vector, t: number): vector
	local t0 = 0
	local t1 = knot(t0, p0, p1)
	local t2 = knot(t1, p1, p2)
	local t3 = knot(t2, p2, p3)
	local u = t1 + (t2 - t1) * t
	local a1 = p0 * ((t1 - u) / (t1 - t0)) + p1 * ((u - t0) / (t1 - t0))
	local a2 = p1 * ((t2 - u) / (t2 - t1)) + p2 * ((u - t1) / (t2 - t1))
	local a3 = p2 * ((t3 - u) / (t3 - t2)) + p3 * ((u - t2) / (t3 - t2))
	local b1 = a1 * ((t2 - u) / (t2 - t0)) + a2 * ((u - t0) / (t2 - t0))
	local b2 = a2 * ((t3 - u) / (t3 - t1)) + a3 * ((u - t1) / (t3 - t1))
	return b1 * ((t2 - u) / (t2 - t1)) + b2 * ((u - t1) / (t2 - t1))
end

-- a Catmull-Rom chain through `pts` at float index f (0-based). `mirrorEnds`: the chain ends on the
-- centreline and continues as its mirror image (a smooth keel and top); otherwise it extends
-- linearly. A `sharp` index is a corner: the curve meets it from each side along its own chord.
function MeshKit.spline(pts: { vector }, f: number, mirrorEnds: boolean, sharp: { [number]: boolean }?): vector
	local n = #pts
	local i = math.clamp(math.floor(f), 0, n - 2)
	local t = f - i
	local function P(k: number): vector
		if k >= 0 and k < n then
			return pts[k + 1]
		end
		if mirrorEnds then
			local j = if k < 0 then -k else 2 * (n - 1) - k
			return mirrorV(pts[math.clamp(j, 0, n - 1) + 1])
		end
		if k < 0 then
			return pts[1] + (pts[1] - pts[2])
		end
		return pts[n] + (pts[n] - pts[n - 1])
	end
	local p0, p1, p2, p3 = P(i - 1), P(i), P(i + 1), P(i + 2)
	if sharp and sharp[i] then
		p0 = p1 + (p1 - p2)
	end
	if sharp and sharp[i + 1] then
		p3 = p2 + (p2 - p1)
	end
	if vector.magnitude(p2 - p1) < 1e-9 then
		return p1
	end
	return cr(p0, p1, p2, p3, t)
end

------------------------------------------------------------------------------------------------
-- lofts

-- stations from nose to tail; opts.sharpS: control point indices (0-based, 0 = keel) that are
-- creases round every section; opts.sharpU: station indices (0-based) that are creases across
function MeshKit.loft(stations: { Station }, opts: { sharpS: { number }?, sharpU: { number }? }?): Loft
	local st: { { vector } } = {}
	for i, s in stations do
		local row = {}
		local yref = s.yref or 0
		for k, p in s.pts do
			local dz = if s.dz then s.dz[k] else 0
			row[k] = V(p[1], p[2], s.z - (s.rake or 0) * (p[2] - yref) + dz)
		end
		st[i] = row
	end
	local ncp = #st[1]
	local cols: { { vector } } = {}
	for k = 1, ncp do
		local col = {}
		for i = 1, #st do
			assert(#st[i] == ncp, "MeshKit.loft: every station needs the same point count")
			col[i] = st[i][k]
		end
		cols[k] = col
	end
	local sharpS, sharpU = {}, {}
	for _, k in (opts and opts.sharpS) or {} do
		sharpS[k] = true
	end
	for _, k in (opts and opts.sharpU) or {} do
		sharpU[k] = true
	end
	return { st = st, cols = cols, nst = #st, ncp = ncp, sharpS = sharpS, sharpU = sharpU }
end

-- the half-section's control points at u (0 .. nst - 1)
function MeshKit.section(L: Loft, u: number): { vector }
	local sec = table.create(L.ncp)
	for k = 1, L.ncp do
		sec[k] = MeshKit.spline(L.cols[k], u, false, L.sharpU)
	end
	return sec
end

-- the right side's surface at u (along) and s (round, 0 keel .. ncp - 1 top)
function MeshKit.S(L: Loft, u: number, s: number, sec: { vector }?): vector
	return MeshKit.spline(sec or MeshKit.section(L, u), s, true, L.sharpS)
end

-- the outward normal at (u, s); du / ds pick a side of a crease (+1 the higher side, -1 the lower,
-- 0 central differences)
function MeshKit.N(L: Loft, u: number, s: number, du: number?, ds: number?): vector
	local e = 1e-3
	local uMax, sMax = L.nst - 1, L.ncp - 1
	local dU, dS = du or 0, ds or 0
	local ua = if dU < 0 then u else math.min(u + e, uMax)
	local ub = if dU > 0 then u else math.max(u - e, 0)
	if ua - ub < e * 0.5 then
		ua, ub = math.min(u + e, uMax), math.max(u - e, 0)
	end
	local sa = if dS < 0 then s else math.min(s + e, sMax)
	local sb = if dS > 0 then s else math.max(s - e, 0)
	if sa - sb < e * 0.5 then
		sa, sb = math.min(s + e, sMax), math.max(s - e, 0)
	end
	local su = MeshKit.S(L, ua, s) - MeshKit.S(L, ub, s)
	local ss = MeshKit.S(L, u, sa) - MeshKit.S(L, u, sb)
	return unit(vector.cross(ss, su), V(1, 0, 0))
end

local function linspace(a: number, b: number, per: number): { number }
	local k = math.max(1, math.floor(math.abs(b - a) * per + 0.5))
	local out = table.create(k + 1)
	for i = 0, k do
		out[i + 1] = a + (b - a) * i / k
	end
	return out
end
MeshKit.linspace = linspace

local function isInt(x: number): boolean
	return math.abs(x - math.floor(x + 0.5)) < 1e-6
end

-- Emits the loft's surface split into channels: `region(u, s)` at each cell's centre names its
-- channel (nil leaves the cell out). Mirrored by default.
function MeshKit.shell(m: Mesh, L: Loft, region: (u: number, s: number) -> string?, o: ShellOpts?)
	local opt: ShellOpts = o or {}
	local us = linspace(opt.u0 or 0, opt.u1 or (L.nst - 1), opt.perU or 8)
	local ss = linspace(opt.s0 or 0, opt.s1 or (L.ncp - 1), opt.perS or 6)
	local P: { { vector } } = {}
	local sharpU, sharpS = {}, {}
	for i, u in us do
		local sec = MeshKit.section(L, u)
		local row = table.create(#ss)
		for j, s in ss do
			row[j] = MeshKit.S(L, u, s, sec)
		end
		P[i] = row
		sharpU[i] = isInt(u) and L.sharpU[math.floor(u + 0.5)] == true
	end
	for j, s in ss do
		sharpS[j] = isInt(s) and L.sharpS[math.floor(s + 0.5)] == true
	end
	local half: Mesh = {}
	local index: { [string]: { [number]: number } } = {}
	local nCache: { [number]: vector } = {}
	local function vid(ch: string, i: number, j: number, du: number, ds: number): number
		local eu = if sharpU[i] then du else 0
		local es = if sharpS[j] then ds else 0
		local key = ((i * 4096) + j) * 9 + (eu + 1) * 3 + (es + 1)
		local idx = index[ch]
		local id = idx[key]
		if id then
			return id
		end
		local n = nCache[key]
		if not n then
			n = MeshKit.N(L, us[i], ss[j], eu, es)
			nCache[key] = n
		end
		local c = half[ch]
		table.insert(c.pos, P[i][j])
		table.insert(c.nrm, n)
		id = #c.pos
		idx[key] = id
		return id
	end
	for i = 1, #us - 1 do
		for j = 1, #ss - 1 do
			local ch = region((us[i] + us[i + 1]) / 2, (ss[j] + ss[j + 1]) / 2)
			if ch then
				if not half[ch] then
					half[ch] = { pos = {}, nrm = {}, tris = {} }
					index[ch] = {}
				end
				local c = half[ch]
				local a = vid(ch, i, j, 1, 1)
				local b = vid(ch, i + 1, j, -1, 1)
				local d = vid(ch, i + 1, j + 1, -1, -1)
				local e = vid(ch, i, j + 1, 1, -1)
				local nref = c.nrm[a] + c.nrm[d]
				if vector.magnitude(vector.cross(c.pos[b] - c.pos[a], c.pos[d] - c.pos[a])) > 1e-14 then
					orientedTri(c.tris, c.pos, a, b, d, nref)
				end
				if vector.magnitude(vector.cross(c.pos[d] - c.pos[a], c.pos[e] - c.pos[a])) > 1e-14 then
					orientedTri(c.tris, c.pos, a, d, e, nref)
				end
			end
		end
	end
	if opt.mirror == false then
		MeshKit.merge(m, half)
	else
		MeshKit.both(m, half)
	end
end

-- closes the loft's section at u with a fan to its centre, facing z sign `outwardZ`
function MeshKit.cap(m: Mesh, L: Loft, u: number, ch: string, outwardZ: number, perS: number?)
	local sec = MeshKit.section(L, u)
	local ss = linspace(0, L.ncp - 1, perS or 6)
	local ring: { vector } = {}
	for _, s in ss do
		table.insert(ring, MeshKit.S(L, u, s, sec))
	end
	for k = #ss - 1, 2, -1 do
		table.insert(ring, mirrorV(ring[k]))
	end
	local c = V(0, 0, 0)
	for _, p in ring do
		c += p
	end
	c /= #ring
	local n = V(0, 0, outwardZ)
	local pos, nrm, tris = { c }, { n }, {}
	for _, p in ring do
		table.insert(pos, p)
		table.insert(nrm, n)
	end
	for k = 1, #ring do
		orientedTri(tris, pos, 1, 1 + k, 1 + k % #ring + 1, n)
	end
	MeshKit.add(m, ch, pos, nrm, tris)
end

-- A graphic laid on the loft between u0 and u1, round from slo(t) to shi(t) (t 0..1 along it),
-- `lift` proud along the surface normal and shaded with the surface's own normals (so it reads as
-- paint). `raised` adds a skirt down into the surface round its edge (a layered panel).
function MeshKit.patch(m: Mesh, L: Loft, ch: string, u0: number, u1: number, slo: (number) -> number, shi: (number) -> number, lift: number, o: PatchOpts?)
	local opt: PatchOpts = o or {}
	local us = linspace(u0, u1, opt.perU or 10)
	if #us < 2 then
		us = { u0, u1 }
	end
	local span = math.max(math.abs(shi(0.5) - slo(0.5)), 0.05)
	local nsj = math.max(2, math.floor(span * (opt.perS or 10)) + 1)
	local P: { { vector } }, NN: { { vector } }, B: { { vector } } = {}, {}, {}
	local depth = opt.skirt or 0.002
	for i, u in us do
		local t = (u - u0) / (u1 - u0)
		local sec = MeshKit.section(L, u)
		P[i], NN[i], B[i] = {}, {}, {}
		for j = 1, nsj do
			local f = (j - 1) / (nsj - 1)
			local s = slo(t) + (shi(t) - slo(t)) * f
			local p = MeshKit.S(L, u, s, sec)
			local n = MeshKit.N(L, u, s)
			P[i][j] = p + n * lift
			NN[i][j] = n
			B[i][j] = p - n * depth
		end
	end
	local part: Mesh = {}
	do
		local pos, nrm, tris = {}, {}, {}
		local id: { [number]: number } = {}
		local function vid(i: number, j: number): number
			local key = i * 4096 + j
			local v = id[key]
			if v then
				return v
			end
			table.insert(pos, P[i][j])
			table.insert(nrm, NN[i][j])
			id[key] = #pos
			return #pos
		end
		for i = 1, #us - 1 do
			for j = 1, nsj - 1 do
				local a, b, d, e = vid(i, j), vid(i + 1, j), vid(i + 1, j + 1), vid(i, j + 1)
				local nref = nrm[a] + nrm[d]
				orientedTri(tris, pos, a, b, d, nref)
				orientedTri(tris, pos, a, d, e, nref)
			end
		end
		MeshKit.add(part, ch, pos, nrm, tris)
	end
	if opt.raised then
		local I, J = #us, nsj
		local mid = V(0, 0, 0)
		for i = 1, I do
			for j = 1, J do
				mid += P[i][j]
			end
		end
		mid /= I * J
		local edges: { { { number } } } = { {}, {}, {}, {} }
		for i = 1, I do
			table.insert(edges[1], { i, 1 })
			table.insert(edges[2], { i, J })
		end
		for j = 1, J do
			table.insert(edges[3], { 1, j })
			table.insert(edges[4], { I, j })
		end
		for _, e in edges do
			local pos, nrm, tris = {}, {}, {}
			for k = 1, #e - 1 do
				local ia, ja, ib, jb = e[k][1], e[k][2], e[k + 1][1], e[k + 1][2]
				local a, b, c, d = P[ia][ja], P[ib][jb], B[ib][jb], B[ia][ja]
				local nn = NN[ia][ja]
				local out = (a + b) / 2 - mid
				out = unit(out - nn * vector.dot(out, nn), nn)
				local base = #pos
				table.insert(pos, a)
				table.insert(pos, b)
				table.insert(pos, c)
				table.insert(pos, d)
				for _ = 1, 4 do
					table.insert(nrm, out)
				end
				orientedTri(tris, pos, base + 1, base + 2, base + 3, out)
				orientedTri(tris, pos, base + 1, base + 3, base + 4, out)
			end
			MeshKit.add(part, ch, pos, nrm, tris)
		end
	end
	if opt.mirror == false then
		MeshKit.merge(m, part)
	else
		MeshKit.both(m, part)
	end
end

-- The loft's half-section at height-independent depth z: for each control parameter s, the point
-- of the surface whose z is `z` (bisection along u), as { x, y } pairs from the keel to the top
function MeshKit.sectionAt(L: Loft, z: number, perS: number?): { vector }
	local out = {}
	for _, s in linspace(0, L.ncp - 1, perS or 4) do
		local lo, hi = 0, L.nst - 1
		local zlo, zhi = MeshKit.S(L, lo, s).z, MeshKit.S(L, hi, s).z
		if (z - zlo) * (z - zhi) <= 0 then
			for _ = 1, 40 do
				local mid = (lo + hi) / 2
				local zm = MeshKit.S(L, mid, s).z
				if (z - zlo) * (z - zm) <= 0 then
					hi, zhi = mid, zm
				else
					lo, zlo = mid, zm
				end
			end
			table.insert(out, MeshKit.S(L, (lo + hi) / 2, s))
		end
	end
	return out
end

-- whether (|x|, y) lies inside a half-section from sectionAt (closed along the centreline)
function MeshKit.inside(sec: { vector }, x: number, y: number): boolean
	if #sec < 3 then
		return false
	end
	local poly = table.clone(sec)
	table.insert(poly, V(0, sec[#sec].y, 0))
	table.insert(poly, V(0, sec[1].y, 0))
	local px, py = math.abs(x), y
	local inside = false
	local n = #poly
	local j = n
	for i = 1, n do
		local a, b = poly[i], poly[j]
		if (a.y > py) ~= (b.y > py) then
			local xc = a.x + (py - a.y) * (b.x - a.x) / (b.y - a.y)
			if px < xc then
				inside = not inside
			end
		end
		j = i
	end
	return inside
end

-- the section's half-width at height y (the widest crossing), or 0
function MeshKit.halfWidthAt(sec: { vector }, y: number): number
	local w = 0
	for i = 1, #sec - 1 do
		local a, b = sec[i], sec[i + 1]
		if (a.y - y) * (b.y - y) <= 0 and math.abs(b.y - a.y) > 1e-9 then
			w = math.max(w, a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y))
		end
	end
	return w
end

------------------------------------------------------------------------------------------------
-- solids

-- a closed tube through rings of equal point counts (each ring a closed loop), capped at both
-- ends unless `open`; ring point indices in `sharp` keep a hard edge along the tube
function MeshKit.tube(m: Mesh, ch: string, rings: { { vector } }, opts: { open: boolean?, sharp: { number }? }?)
	local n, I = #rings[1], #rings
	local sharp: { [number]: boolean } = {}
	for _, k in (opts and opts.sharp) or {} do
		sharp[k] = true
	end
	local pos, nrm, tris = {}, {}, {}
	local centres = {}
	for i = 1, I do
		local c = V(0, 0, 0)
		for _, p in rings[i] do
			c += p
		end
		centres[i] = c / n
	end
	-- vertex ids: [i][k] = { before, after } (the same id unless sharp)
	local ids: { { { number } } } = {}
	for i = 1, I do
		ids[i] = {}
		local along = rings[math.min(i + 1, I)][1] - rings[math.max(i - 1, 1)][1]
		for k = 1, n do
			local p = rings[i][k]
			local a = rings[math.min(i + 1, I)][k] - rings[math.max(i - 1, 1)][k]
			if vector.magnitude(a) < 1e-12 then
				a = along
			end
			local prev, nxt = rings[i][(k - 2) % n + 1], rings[i][k % n + 1]
			local function nOf(t: vector): vector
				local nn = unit(vector.cross(t, a))
				if vector.dot(nn, p - centres[i]) < 0 then
					nn = -nn
				end
				return nn
			end
			if sharp[k] then
				table.insert(pos, p)
				table.insert(nrm, nOf(p - prev))
				local b = #pos
				table.insert(pos, p)
				table.insert(nrm, nOf(nxt - p))
				ids[i][k] = { b, #pos }
			else
				table.insert(pos, p)
				table.insert(nrm, nOf(nxt - prev))
				ids[i][k] = { #pos, #pos }
			end
		end
	end
	for i = 1, I - 1 do
		for k = 1, n do
			local k2 = k % n + 1
			local a, b = ids[i][k][2], ids[i][k2][1]
			local c, d = ids[i + 1][k2][1], ids[i + 1][k][2]
			local out = nrm[a] + nrm[c]
			orientedTri(tris, pos, a, b, c, out)
			orientedTri(tris, pos, a, c, d, out)
		end
	end
	if not (opts and opts.open) then
		for _, e in { { 1, -1 }, { I, 1 } } do
			local i, sgn = e[1], e[2]
			local ax = unit(centres[math.min(i + 1, I)] - centres[math.max(i - 1, 1)]) * sgn
			table.insert(pos, centres[i])
			table.insert(nrm, ax)
			local cId = #pos
			local first = #pos + 1
			for k = 1, n do
				table.insert(pos, rings[i][k])
				table.insert(nrm, ax)
			end
			for k = 0, n - 1 do
				orientedTri(tris, pos, cId, first + k, first + (k + 1) % n, ax)
			end
		end
	end
	MeshKit.add(m, ch, pos, nrm, tris)
end

-- a flat convex-or-not simple polygon (points in order, in a plane) extruded `thick` along `nrm`,
-- centred on the polygon; flat-shaded faces (hard edges)
local function earClip(pts2: { { number } }): { { number } }
	local n = #pts2
	local idx = {}
	local area = 0
	for i = 1, n do
		local a, b = pts2[i], pts2[i % n + 1]
		area += a[1] * b[2] - b[1] * a[2]
	end
	for i = 1, n do
		idx[i] = if area >= 0 then i else n - i + 1
	end
	local tris = {}
	local function cross2(o: { number }, a: { number }, b: { number }): number
		return (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1])
	end
	local guard = 0
	while #idx > 3 and guard < 10000 do
		guard += 1
		local found = false
		local m = #idx
		for k = 1, m do
			local ia, ib, ic = idx[(k - 2) % m + 1], idx[k], idx[k % m + 1]
			local a, b, c = pts2[ia], pts2[ib], pts2[ic]
			if cross2(a, b, c) > 1e-14 then
				local ear = true
				for _, q in idx do
					if q ~= ia and q ~= ib and q ~= ic then
						local p = pts2[q]
						if cross2(a, b, p) >= 0 and cross2(b, c, p) >= 0 and cross2(c, a, p) >= 0 then
							ear = false
							break
						end
					end
				end
				if ear then
					table.insert(tris, { ia, ib, ic })
					table.remove(idx, k)
					found = true
					break
				end
			end
		end
		if not found then
			break
		end
	end
	if #idx == 3 then
		table.insert(tris, { idx[1], idx[2], idx[3] })
	end
	return tris
end
MeshKit.earClip = earClip

-- extrudes a simple polygon given in a plane frame (origin o, axes ex, ey; ez = ex x ey) by
-- `depth`, centred on the plane; flat faces and walls (hard edges)
function MeshKit.extrude(m: Mesh, ch: string, poly: { { number } }, o: vector, ex: vector, ey: vector, depth: number)
	local ez = unit(vector.cross(ex, ey))
	local function at(p: { number }, h: number): vector
		return o + ex * p[1] + ey * p[2] + ez * h
	end
	local tri2 = earClip(poly)
	local pos, nrm, tris = {}, {}, {}
	for _, side in { 1, -1 } do
		local base = #pos
		for _, p in poly do
			table.insert(pos, at(p, side * depth / 2))
			table.insert(nrm, ez * side)
		end
		for _, t in tri2 do
			orientedTri(tris, pos, base + t[1], base + t[2], base + t[3], ez * side)
		end
	end
	local c = V(0, 0, 0)
	for _, p in poly do
		c += at(p, 0)
	end
	c /= #poly
	for k = 1, #poly do
		local a, b = poly[k], poly[k % #poly + 1]
		local pa, pb = at(a, depth / 2), at(b, depth / 2)
		local qa, qb = at(a, -depth / 2), at(b, -depth / 2)
		local mid = (pa + pb + qa + qb) / 4
		local out = vector.cross(pb - pa, ez)
		if vector.dot(out, mid - c) < 0 then
			out = -out
		end
		out = unit(out)
		local base = #pos
		for _, p in { pa, pb, qb, qa } do
			table.insert(pos, p)
			table.insert(nrm, out)
		end
		orientedTri(tris, pos, base + 1, base + 2, base + 3, out)
		orientedTri(tris, pos, base + 1, base + 3, base + 4, out)
	end
	MeshKit.add(m, ch, pos, nrm, tris)
end

-- A solid of revolution about the axis through `centre` along `axis`: the profile is a list of
-- { r, a } (radius, distance along the axis) walked so the material lies on its left (outer faces
-- walked towards +a); `closed` joins its last point to its first; `sharp` profile indices keep a hard
-- edge round the solid. Angles a0..a1 (radians, default the full turn).
function MeshKit.lathe(m: Mesh, ch: string, profile: { { number } }, centre: vector, axis: vector, segs: number, opts: { closed: boolean?, sharp: { number }?, a0: number?, a1: number? }?)
	local ax = unit(axis)
	local helper = if math.abs(ax.y) < 0.9 then V(0, 1, 0) else V(0, 0, 1)
	local e1 = unit(vector.cross(helper, ax))
	local e2 = vector.cross(ax, e1)
	local closed = opts and opts.closed or false
	local sharp: { [number]: boolean } = {}
	for _, k in (opts and opts.sharp) or {} do
		sharp[k] = true
	end
	local a0 = (opts and opts.a0) or 0
	local a1 = (opts and opts.a1) or 2 * math.pi
	local full = math.abs(a1 - a0 - 2 * math.pi) < 1e-6
	local n = #profile
	-- 2D normals per profile point (one per side at a sharp point): (da, -dr)
	local function n2(i: number, j: number): (number, number)
		local a, b = profile[i], profile[j]
		local dr, da = b[1] - a[1], b[2] - a[2]
		local l = math.sqrt(dr * dr + da * da)
		if l < 1e-12 then
			return 0, 0
		end
		return da / l, -dr / l
	end
	type PV = { r: number, a: number, nr: number, na: number }
	local pv: { { PV } } = {} -- per profile point: { incoming side, outgoing side }
	for i = 1, n do
		local ip = if i > 1 then i - 1 elseif closed then n else i
		local inx = if i < n then i + 1 elseif closed then 1 else i
		local r, a = profile[i][1], profile[i][2]
		local r1, a1n = n2(ip, i)
		local r2, a2n = n2(i, inx)
		if ip == i then
			r1, a1n = r2, a2n
		end
		if inx == i then
			r2, a2n = r1, a1n
		end
		if sharp[i] then
			pv[i] = { { r = r, a = a, nr = r1, na = a1n }, { r = r, a = a, nr = r2, na = a2n } }
		else
			local sr, sa = r1 + r2, a1n + a2n
			local l = math.sqrt(sr * sr + sa * sa)
			if l > 1e-12 then
				sr, sa = sr / l, sa / l
			end
			local p = { r = r, a = a, nr = sr, na = sa }
			pv[i] = { p, p }
		end
	end
	local cols = if full then segs else segs + 1
	local pos, nrm, tris = {}, {}, {}
	local ids: { { { number } } } = {}
	for i = 1, n do
		ids[i] = {}
		for c = 1, cols do
			local th = a0 + (a1 - a0) * (c - 1) / segs
			local radial = e1 * math.cos(th) + e2 * math.sin(th)
			local pair = {}
			for side = 1, 2 do
				local q = pv[i][side]
				if side == 2 and pv[i][2] == pv[i][1] then
					pair[2] = pair[1]
				else
					table.insert(pos, centre + ax * q.a + radial * q.r)
					table.insert(nrm, unit(radial * q.nr + ax * q.na, ax))
					pair[side] = #pos
				end
			end
			ids[i][c] = pair
		end
	end
	local last = if closed then n else n - 1
	for i = 1, last do
		local i2 = i % n + 1
		for c = 1, segs do
			local c2 = if full then c % segs + 1 else c + 1
			local a, b = ids[i][c][2], ids[i][c2][2]
			local d, e = ids[i2][c2][1], ids[i2][c][1]
			-- a point on the axis (r = 0) repeats per column: skip the sliver that leaves
			local function solid(p: number, q: number, w: number): boolean
				return vector.magnitude(pos[p] - pos[q]) > 1e-9
					and vector.magnitude(pos[q] - pos[w]) > 1e-9
					and vector.magnitude(pos[w] - pos[p]) > 1e-9
					and vector.magnitude(vector.cross(pos[q] - pos[p], pos[w] - pos[p])) > 1e-16
			end
			if solid(a, b, d) then
				orientedTri(tris, pos, a, b, d, nrm[a] + nrm[b] + nrm[d])
			end
			if solid(a, d, e) then
				orientedTri(tris, pos, a, d, e, nrm[a] + nrm[d] + nrm[e])
			end
		end
	end
	MeshKit.add(m, ch, pos, nrm, tris)
end

-- NACA 4-digit section (camber m, its position p, thickness t), a closed loop of { x, y } with x
-- 0 (leading edge) .. 1 (trailing edge): upper surface from the trailing edge to the nose, then the
-- lower back to it (the trailing edge point shared)
function MeshKit.naca(cm: number, cp: number, t: number, n: number?): { { number } }
	local N = n or 12
	local up, lo = {}, {}
	for i = 0, N - 1 do
		local x = (1 - math.cos(i / (N - 1) * math.pi)) / 2
		local yt = 5 * t * (0.2969 * math.sqrt(x) - 0.126 * x - 0.3516 * x ^ 2 + 0.2843 * x ^ 3 - 0.1036 * x ^ 4)
		local yc, dy
		if x < cp then
			yc = cm / cp ^ 2 * (2 * cp * x - x * x)
			dy = 2 * cm / cp ^ 2 * (cp - x)
		else
			yc = cm / (1 - cp) ^ 2 * ((1 - 2 * cp) + 2 * cp * x - x * x)
			dy = 2 * cm / (1 - cp) ^ 2 * (cp - x)
		end
		local th = math.atan(dy)
		table.insert(up, { x - yt * math.sin(th), yc + yt * math.cos(th) })
		table.insert(lo, { x + yt * math.sin(th), yc - yt * math.cos(th) })
	end
	local out = {}
	for i = #up, 1, -1 do
		table.insert(out, up[i])
	end
	for i = 2, #lo - 1 do
		table.insert(out, lo[i])
	end
	return out
end

export type WingOpts = {
	root: vector, -- the root's leading edge
	span: number, -- along +x (mirror for the left)
	rootChord: number,
	tipChord: number,
	camber: number, -- inverted (downforce) when negative
	thickness: number,
	sweep: number, -- radians: the leading edge runs back by span * tan(sweep)
	droop: number, -- radians: the tip drops by span * tan(droop)
	pitch: number, -- radians: chord tilt, trailing edge up
	washout: number?, -- extra pitch at the tip
	sections: number?,
	curve: number?, -- droop exponent (1 straight, > 1 curling down towards the tip)
}

-- A cambered, tapered, swept, drooped wing element with closed tips (a tube of NACA sections);
-- returns the tip section's points
function MeshKit.wing(m: Mesh, ch: string, o: WingOpts): { vector }
	local foil = MeshKit.naca(math.abs(o.camber), 0.42, o.thickness, 12)
	local sign = if o.camber < 0 then -1 else 1
	local rings: { { vector } } = {}
	local K = o.sections or 8
	for i = 0, K do
		local t = i / K
		local x = o.span * t
		local le = o.root + V(x, -o.span * math.tan(o.droop) * t ^ (o.curve or 1), o.span * math.tan(o.sweep) * t)
		local ch_ = o.rootChord + (o.tipChord - o.rootChord) * t
		local pt = o.pitch + (o.washout or 0) * t
		local d = V(0, math.sin(pt), math.cos(pt)) -- leading edge to trailing edge
		local up = V(0, math.cos(pt), -math.sin(pt))
		local ring = {}
		for _, f in foil do
			table.insert(ring, le + d * (f[1] * ch_) + up * (sign * f[2] * ch_))
		end
		rings[i + 1] = ring
	end
	MeshKit.tube(m, ch, rings, { sharp = { 1 } })
	return rings[#rings]
end

------------------------------------------------------------------------------------------------
-- server: bake channels into MeshParts (EditableMesh -> DataModel content)

export type Style = {
	material: Enum.Material,
	color: Color3,
	paint: string?,
	transparency: number?,
	reflectance: number?,
}

local availability: { ok: boolean, why: string }? = nil

-- Whether this runtime can bake meshes: the server (or Studio edit) with AssetService able to make
-- an EditableMesh (a published game needs Experience Settings > Security > Allow Mesh / Image APIs).
-- Offline (the luau CLI, rbxmock) there is no `game` service for it and this is false, quietly.
function MeshKit.available(): (boolean, string)
	if availability then
		return availability.ok, availability.why
	end
	local okRS, rs = pcall(function(): any
		return (game :: any):GetService("RunService")
	end)
	if not okRS or rs == nil then
		availability = { ok = false, why = "offline" }
		return false, "offline"
	end
	if not rs:IsServer() then
		availability = { ok = false, why = "not the server" }
		return false, "not the server"
	end
	local ok, res = pcall(function(): any
		local AssetService = game:GetService("AssetService")
		local em = AssetService:CreateEditableMesh()
		if em then
			em:Destroy()
		end
		return em
	end)
	if not ok or res == nil then
		local why = if ok then "CreateEditableMesh returned nil" else tostring(res)
		availability = { ok = false, why = why }
		return false, why
	end
	availability = { ok = true, why = "ok" }
	return true, "ok"
end

-- tests and tools: forget the availability answer
function MeshKit.resetAvailability()
	availability = nil
end

local MAX_VERTS, MAX_TRIS = 60000, 20000

-- Bakes one channel into an anchored, non-colliding MeshPart placed where its vertices are (the
-- mesh is stored about its bounding box's centre and the part sits there). Yields. Returns nil
-- and why on failure.
function MeshKit.bake(c: Chan, style: Style, name: string): (MeshPart?, string)
	if #c.tris == 0 then
		return nil, name .. ": empty"
	end
	if #c.pos > MAX_VERTS or #c.tris > MAX_TRIS then
		return nil, string.format("%s: %d verts / %d tris over the EditableMesh limit", name, #c.pos, #c.tris)
	end
	local AssetService = game:GetService("AssetService")
	local okE, emAny = pcall(function(): any
		return AssetService:CreateEditableMesh()
	end)
	if not okE or emAny == nil then
		return nil, name .. ": CreateEditableMesh failed: " .. tostring(emAny)
	end
	local em: any = emAny
	-- the vertices go in about their bounding box's centre: a baked MeshPart draws its mesh about
	-- the mesh's own origin, so a body-frame mesh placed at its centre would be offset twice
	local lo, hi = c.pos[1], c.pos[1]
	for _, p in c.pos do
		lo, hi = vector.min(lo, p), vector.max(hi, p)
	end
	local mid = (lo + hi) / 2
	local rel = table.create(#c.pos)
	for i, p in c.pos do
		rel[i] = p - mid
	end
	local okB, err = pcall(function()
		local vIds = em:BatchAdd(Enum.MeshAttribute.Vertex, rel)
		local nIds = em:BatchAdd(Enum.MeshAttribute.Normal, c.nrm)
		local faces = table.create(#c.tris)
		local fn = table.create(#c.tris)
		for i, t in c.tris do
			faces[i] = { vIds[t[1]], vIds[t[2]], vIds[t[3]] }
			fn[i] = { nIds[t[1]], nIds[t[2]], nIds[t[3]] }
		end
		local fIds = em:BatchAdd(Enum.MeshAttribute.Face, faces)
		em:BatchSetFaceAttributes(fIds, fn)
	end)
	if not okB then
		em:Destroy()
		return nil, name .. ": " .. tostring(err)
	end
	local content: any = nil
	local last = "?"
	for attempt = 1, 3 do
		local okC, res, ct = pcall(function(): (any, any)
			return (AssetService :: any):CreateDataModelContentAsync(Content.fromObject(em))
		end)
		if okC and res == Enum.CreateContentResult.Success then
			content = ct
			break
		end
		last = if okC then tostring(res) else tostring(res)
		if okC and res ~= Enum.CreateContentResult.UploadFailed and res ~= Enum.CreateContentResult.Unknown then
			break -- StorageLimitExceeded and the like: retrying will not help
		end
		task.wait(0.25 * attempt)
	end
	if content == nil then
		em:Destroy()
		return nil, name .. ": CreateDataModelContentAsync " .. last
	end
	local okM, mpAny = pcall(function(): any
		return (AssetService :: any):CreateMeshPartAsync(content, {
			CollisionFidelity = Enum.CollisionFidelity.Box,
			RenderFidelity = Enum.RenderFidelity.Precise,
		})
	end)
	em:Destroy()
	if not okM or mpAny == nil then
		return nil, name .. ": CreateMeshPartAsync " .. tostring(mpAny)
	end
	local mp: MeshPart = mpAny
	mp.Name = name
	mp.Anchored = true
	mp.CanCollide = false
	mp.CanTouch = false
	mp.CanQuery = false
	mp.Massless = true
	mp.CastShadow = true
	mp.TopSurface = Enum.SurfaceType.Smooth
	mp.BottomSurface = Enum.SurfaceType.Smooth
	mp.Material = style.material
	mp.Color = style.color
	mp.Transparency = style.transparency or 0
	mp.Reflectance = style.reflectance or 0
	if style.paint then
		mp:SetAttribute("Paint", style.paint)
	end
	mp.CFrame = CFrame.new(mid)
	return mp, "ok"
end

-- The baked parts of one body, made once per server and cloned for every build after it.
-- `make` returns the channels (studs, body frame) and `styles` their looks; every channel in the
-- styles table must bake, or the whole body is refused (nil, why) so the caller falls back.
local cache: { [string]: { MeshPart } } = {}
local failed: { [string]: string } = {}
function MeshKit.baked(key: string, make: () -> Mesh, styles: { [string]: Style }, prefix: string): ({ MeshPart }?, string)
	local hit = cache[key]
	if hit then
		local out = table.create(#hit)
		for i, p in hit do
			out[i] = p:Clone()
		end
		return out, "cached"
	end
	if failed[key] then
		return nil, failed[key]
	end
	local ok, why = MeshKit.available()
	if not ok then
		return nil, why
	end
	local okMake, mesh = pcall(make)
	if not okMake then
		failed[key] = "build: " .. tostring(mesh)
		return nil, failed[key]
	end
	local names = {}
	for name in mesh do
		table.insert(names, name)
	end
	table.sort(names)
	local parts: { MeshPart } = {}
	for _, name in names do
		local style = styles[name]
		if not style then
			failed[key] = "no style for channel " .. name
			return nil, failed[key]
		end
		local mp, err = MeshKit.bake(mesh[name], style, prefix .. name)
		if not mp then
			for _, p in parts do
				p:Destroy()
			end
			failed[key] = err
			return nil, err
		end
		table.insert(parts, mp)
	end
	cache[key] = parts
	local out = table.create(#parts)
	for i, p in parts do
		out[i] = p:Clone()
	end
	return out, "baked"
end

return MeshKit
