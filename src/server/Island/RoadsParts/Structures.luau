--!strict
--!native
-- The roads builder's structures (split out of Island/Roads, which requires it, as does the pads
-- part): guard rails with their CarBarrier and chevron boards, crib walls, and the viaducts'
-- piers, abutments and name plaques.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Island = require(Shared.Config.Island)
local RoadPath = require(Shared.Island.RoadPath)
local IslandShape = require(Shared.Island.IslandShape)
local Style = require(script.Parent.Style)
local RB = Style.RB
local V = Style.V
local UP = Style.UP
local SLAB = Style.SLAB
local SKIRT_W = Style.SKIRT_W
local POST_E = Style.POST_E
local POST_TOP = Style.POST_TOP
local POST_W = Style.POST_W
local BEAM_E = Style.BEAM_E
local BEAM_W = Style.BEAM_W
local BEAM_Y = Style.BEAM_Y
local BEAM_H = Style.BEAM_H
local BAR_W = Style.BAR_W
local BAR_Y = Style.BAR_Y
local BAR_H = Style.BAR_H
local PARAPET_W = Style.PARAPET_W
local GIRDER_TOP = Style.GIRDER_TOP
local GIRDER_T = Style.GIRDER_T
local ABUT = Style.ABUT
local WALL_E0 = Style.WALL_E0
local WALL_E1 = Style.WALL_E1
local RAIL = Style.RAIL
local POST = Style.POST
local COLLIDER = Style.COLLIDER
local CHEVRON = Style.CHEVRON
local CHEVRON_BAR = Style.CHEVRON_BAR
local PIER = Style.PIER
local ABUTMENT = Style.ABUTMENT
local CRIB = Style.CRIB
local COPING = Style.COPING
local PILASTER = Style.PILASTER
local PLAQUE = Style.PLAQUE
local Fixtures = require(script.Parent.Fixtures)
local beam = Fixtures.beam
local column = Fixtures.column
local neon = Fixtures.neon
local surface = Fixtures.surface
local text = Fixtures.text
local placeSign = Fixtures.placeSign
local Stations = require(script.Parent.Stations)
local sta = Stations.sta
type Structure = RoadPath.Structure
type Info = Stations.Info
type Sta = Stations.Sta

local Structures = {}

-- The roads builder's own state and functions, handed over by Island/Roads (Structures.bind) once it
-- has loaded.
local flatLen: (Vector3) -> number
local noYield: () -> ()
local piece: (Info, number) -> Model
local inMouthCircle: (number, number) -> boolean

-- ---------------------------------------------------------------------------------------------
-- Guard rails, chevron boards, crib walls
-- ---------------------------------------------------------------------------------------------
local function railPoint(t: Sta, side: number, e: number, dy: number): Vector3
	local q = side * (t.half + e)
	return V(t.x - t.tz * q, t.y + t.w * side * t.half + dy, t.z + t.tx * q)
end

local function nearLamp(x: number, z: number): boolean
	for _, l in Island.CausewayLamps do
		if (l[1] - x) ^ 2 + (l[2] - z) ^ 2 < 2.5 * 2.5 then
			return true
		end
	end
	return false
end

-- a chevron board on its own post: base is the post foot line at road level, n outward, tg along
local function chevron(m: Instance, base: Vector3, n: Vector3, tg: Vector3)
	local c = base + UP * 3.6
	Geometry.part(m, V(2.4, 1.8, 0.2), CFrame.fromMatrix(c, n, UP, -tg), CHEVRON)
	local tip = c - n * 0.55
	local ca, sa = math.cos(math.rad(38)), math.sin(math.rad(38))
	for k, sg in { 1, -1 } do
		local d = n * ca + UP * (sa * sg)
		local yv = (-tg):Cross(d)
		neon(Geometry.part(m, V(1.15, 0.26, if k == 1 then 0.3 else 0.36), CFrame.fromMatrix(tip + d * 0.55, d, yv, -tg), CHEVRON_BAR))
	end
end

-- the point on polyline pts at plan arc length d (cum: cumulative plan lengths), and the unit
-- plan direction of the segment it falls on
local function along(pts: { Vector3 }, cum: { number }, d: number): (Vector3, Vector3)
	local i = 1
	while i < #pts - 1 and cum[i + 1] < d do
		i += 1
	end
	local seg = pts[i + 1] - pts[i]
	local len = cum[i + 1] - cum[i]
	local f = if len > 1e-9 then math.clamp((d - cum[i]) / len, 0, 1) else 0
	local dir = V(seg.X, 0, seg.Z)
	return pts[i]:Lerp(pts[i + 1], f), if dir.Magnitude > 1e-9 then dir.Unit else V(1, 0, 0)
end

-- distance of p from the line through a and b: plan and vertical parts
local function offLine(p: Vector3, a: Vector3, b: Vector3): (number, number)
	local d = b - a
	local fl = d.X * d.X + d.Z * d.Z
	local t = if fl > 1e-12 then math.clamp(((p.X - a.X) * d.X + (p.Z - a.Z) * d.Z) / fl, 0, 1) else 0
	local c = a:Lerp(b, t)
	return math.sqrt((p.X - c.X) ^ 2 + (p.Z - c.Z) ^ 2), math.abs(p.Y - c.Y)
end

local function rails(info: Info, yield: () -> ())
	local p = info.path
	-- inner faces beyond the kerb edge: 4.5 along the road, and at a deck's abutment line the run's
	-- e0 / e1 (the CarBarrier's on the deck's own inner face; the beam 0.02 behind, out of sight in
	-- the parapet or pylon)
	local IN_ROAD = BEAM_E - BEAM_W / 2
	for _, side in { -1, 1 } do
		for _, r in info.rails[side] do
			-- the CarBarrier's inner face at station s: turned in toward a deck end over RAIL_TURN
			-- before its abutment line (a straight turn), and held from the line on along the parapet;
			-- the beam's lies `behind` further out where it has turned
			local function inner(s: number, behind: number): number
				local e = IN_ROAD
				if r.p1 ~= nil then
					local t = r.t1 :: number
					local f = math.clamp((s - ((r.p1 :: number) - t)) / t, 0, 1)
					e = math.min(e, IN_ROAD + ((r.e1 :: number) + behind - IN_ROAD) * f)
				end
				if r.p0 ~= nil then
					local t = r.t0 :: number
					local f = math.clamp(((r.p0 :: number) + t - s) / t, 0, 1)
					e = math.min(e, IN_ROAD + ((r.e0 :: number) + behind - IN_ROAD) * f)
				end
				return e
			end
			-- the beam follows the road's own joints (the kerb line's polyline), mitred at each, with
			-- cuts where a turn in starts and at the abutment line
			local cuts: { number } = { r.s0 }
			local extra: { number } = {}
			if r.p1 ~= nil then
				table.insert(extra, math.max(r.s0, (r.p1 :: number) - (r.t1 :: number)))
				table.insert(extra, r.p1 :: number)
			end
			if r.p0 ~= nil then
				table.insert(extra, r.p0 :: number)
				table.insert(extra, math.min(r.s1, (r.p0 :: number) + (r.t0 :: number)))
			end
			for _, s in info.joints do
				if s > r.s0 + 0.5 and s < r.s1 - 0.5 then
					table.insert(extra, s)
				end
			end
			table.sort(extra)
			for _, s in extra do
				if s > cuts[#cuts] + 0.5 and s < r.s1 - 0.5 then
					table.insert(cuts, s)
				end
			end
			table.insert(cuts, r.s1)
			local pts: { Vector3 } = {}
			local bars: { Vector3 } = {}
			for i, s in cuts do
				local t = sta(p, s)
				pts[i] = railPoint(t, side, inner(s, 0.02) + BEAM_W / 2, BEAM_Y)
				bars[i] = railPoint(t, side, inner(s, 0) + BAR_W / 2, BAR_Y)
			end
			local function ext(j: number): number
				if j <= 1 or j >= #cuts then
					return 0
				end
				local d0, d1 = pts[j] - pts[j - 1], pts[j + 1] - pts[j]
				local u0, u1 = V(d0.X, 0, d0.Z), V(d1.X, 0, d1.Z)
				local c = math.clamp(u0.Unit:Dot(u1.Unit), -1, 1)
				local th = math.acos(c)
				return if th > 1e-4 then BEAM_W / 2 * math.tan(th / 2) + 0.005 else 0
			end
			for i = 1, #cuts - 1 do
				beam(piece(info, (cuts[i] + cuts[i + 1]) / 2), pts[i], pts[i + 1], BEAM_W, BEAM_H, ext(i), ext(i + 1), RAIL)
			end
			-- the CarBarrier (invisible): long chords that stay within 0.25 of the rail line
			local i = 1
			while i < #cuts do
				local j = i + 1
				while j < #cuts do
					local a, b = bars[i], bars[j + 1]
					if (b - a).Magnitude > 64 then
						break
					end
					local ok = true
					for k = i + 1, j do
						local dp, dv = offLine(bars[k], a, b)
						if dp > 0.25 or dv > 0.4 then
							ok = false
							break
						end
					end
					if not ok then
						break
					end
					j += 1
				end
				beam(piece(info, (cuts[i] + cuts[j]) / 2), bars[i], bars[j], BAR_W, BAR_H, 0.3, 0.3, COLLIDER)
				i = j
			end
			-- chevron boards every 24 on the tight stretches (hairpin and tight-curve outsides),
			-- each on its own post; rail posts every railPost along the beam, clear of them
			local cum: { number } = { 0 }
			for k = 2, #pts do
				local d = pts[k] - pts[k - 1]
				cum[k] = cum[k - 1] + math.sqrt(d.X * d.X + d.Z * d.Z)
			end
			local total = cum[#cum]
			local boards: { number } = {} -- plan arc lengths of the chevron posts
			local nextBoard = -math.huge
			for _, s in r.tight do
				if s >= nextBoard and s >= r.s0 and s <= r.s1 then
					-- arc length of station s along the beam (stations map near-linearly)
					local f = (s - r.s0) / math.max(r.s1 - r.s0, 1e-6)
					table.insert(boards, f * total)
					nextBoard = s + 24
				end
			end
			local function post(d: number, tall: boolean)
				local c, dir = along(pts, cum, d)
				local n = V(-dir.Z, 0, dir.X) * side -- outward
				local base = c + n * (POST_E - BEAM_E) - V(0, BEAM_Y, 0)
				if nearLamp(base.X, base.Z) then
					return
				end
				local m = piece(info, r.s0 + (r.s1 - r.s0) * d / math.max(total, 1e-6))
				local g = IslandShape.height(base.X, base.Z)
				local y0 = math.min(base.Y - 2, g - 1.2)
				local y1 = base.Y + (if tall then 4.4 else POST_TOP)
				column(m, base.X, base.Z, dir.X, dir.Z, y0, y1, POST_W, POST_W, POST)
				if tall then
					chevron(m, base, n, dir)
				end
			end
			for _, d in boards do
				post(d, true)
			end
			-- posts from p0 to p1 along the beam (stations map near-linearly)
			local span = math.max(r.s1 - r.s0, 1e-6)
			local dA = total * ((r.p0 or r.s0) - r.s0) / span
			local dB = total * ((r.p1 or r.s1) - r.s0) / span
			local n = math.max(1, math.floor((dB - dA) / RB.railPost + 0.5))
			for k = 0, n do
				local d = dA + (dB - dA) * k / n
				local clear = true
				for _, b in boards do
					if math.abs(b - d) < 4 then
						clear = false
						break
					end
				end
				if clear then
					post(d, false)
				end
			end
			yield()
		end
	end
end

-- Crib walls (Island.Walls, IslandShape.wallAt) in the band WALL_E0..WALL_E1 beyond the kerb edge
-- (back face on the verge edge, front face 8 out): Slate blocks pitched with the wall top (verge
-- terrain + 0.6) down under the foot, each as long as its chord stays within 0.3 of the band in
-- plan and 0.1 of the wall top (32 at most), a 1-thick Concrete coping on each, and a Concrete
-- pilaster over every joint and both ends of a run (the blocks and copings butt square inside it).
local PIL_W, PIL_PROUD, PIL_BACK, PIL_ABOVE = 1.6, 0.5, 0.3, 0.3
local BLOCK_MAX = 96

local function walls(info: Info, yield: () -> ())
	local p = info.path
	local EC = (WALL_E0 + WALL_E1) / 2
	for _, side in { -1, 1 } do
		for _, r in info.walls[side] do
			local function pt(t: Sta, e: number): Vector3 -- plan point e beyond the kerb edge
				local q = side * (t.half + e)
				return V(t.x - t.tz * q, 0, t.z + t.tx * q)
			end
			-- the block search below asks for the same stations (r.s0 + 2k) many times: remember them
			local tops: { [number]: number } = {}
			local function topAt(s: number): number
				local key = math.floor(s * 1e6 + 0.5)
				local top = tops[key]
				if top == nil then
					local _, t = IslandShape.wallAt(p, s, side)
					top = t
					tops[key] = t
				end
				return top
			end
			-- a block from sa to sb: within the plan and top tolerances?
			local function fits(sa: number, sb: number): boolean
				local ca, cb = pt(sta(p, sa), EC), pt(sta(p, sb), EC)
				local ta, tb = topAt(sa), topAt(sb)
				local d = cb - ca
				local len = d.Magnitude
				local n = math.max(2, math.ceil((sb - sa) / 2))
				for i = 1, n - 1 do
					local s = sa + (sb - sa) * i / n
					local c = pt(sta(p, s), EC)
					local dev = if len > 1e-6 then math.abs((c.X - ca.X) * d.Z - (c.Z - ca.Z) * d.X) / len else 0
					if dev > 0.3 or math.abs(topAt(s) - (ta + (tb - ta) * i / n)) > 0.1 then
						return false
					end
					yield()
				end
				return true
			end
			-- block ends: the longest that fit (4-stud steps); none across a tee mouth
			local blocks: { { number } } = {}
			local s = r.s0
			while s < r.s1 - 0.01 do
				local e = math.min(r.s1, s + 4)
				while e < r.s1 - 0.01 and e - s < BLOCK_MAX - 0.01 do
					local nxt = math.min(r.s1, e + 4, s + BLOCK_MAX)
					if fits(s, nxt) then
						e = nxt
					else
						break
					end
				end
				local mc = railPoint(sta(p, (s + e) / 2), side, EC, 0)
				if not inMouthCircle(mc.X, mc.Z) then
					table.insert(blocks, { s, e })
				end
				s = e
				yield()
			end
			-- tops and feet (the foot reaches 1 under the ground just in front of the face too)
			type Block = { sa: number, sb: number, A: Sta, B: Sta, ta: number, tb: number, foot: number }
			local data: { Block } = {}
			for _, bk in blocks do
				local sa, sb = bk[1], bk[2]
				local _, ta, fa = IslandShape.wallAt(p, sa, side)
				local _, tb, fb = IslandShape.wallAt(p, sb, side)
				local foot = math.min(fa, fb)
				local n = math.max(1, math.ceil((sb - sa) / 8))
				for i = 0, n do
					local sm = sa + (sb - sa) * i / n
					local _, _, fm = IslandShape.wallAt(p, sm, side)
					local f = pt(sta(p, sm), WALL_E1 + 0.5)
					foot = math.min(foot, fm, IslandShape.height(f.X, f.Z) - 1)
				end
				table.insert(data, { sa = sa, sb = sb, A = sta(p, sa), B = sta(p, sb), ta = ta, tb = tb, foot = foot })
				yield()
			end
			local function pilaster(t: Sta, y0: number, y1: number)
				local c0, c1 = pt(t, WALL_E0 - PIL_BACK), pt(t, WALL_E1 + PIL_PROUD)
				local mid = (c0 + c1) / 2
				local nrm = V(c1.X - c0.X, 0, c1.Z - c0.Z).Unit
				local along = nrm:Cross(UP)
				Geometry.part(
					piece(info, t.s),
					V((c1 - c0).Magnitude, y1 - y0, PIL_W),
					CFrame.fromMatrix(V(mid.X, (y0 + y1) / 2, mid.Z), nrm, UP, along),
					PILASTER
				)
			end
			for bi, d in data do
				local m = piece(info, (d.sa + d.sb) / 2)
				-- the block on the band's centre line, top 1 under the wall top, square ends
				local ca, cb = pt(d.A, EC) + V(0, d.ta - 1, 0), pt(d.B, EC) + V(0, d.tb - 1, 0)
				local len = (cb - ca).Magnitude
				local ax = (cb - ca) / len
				local across = ax:Cross(UP).Unit
				local upv = across:Cross(ax)
				if upv.Y < 0 then
					upv = -upv
				end
				-- right-handed: X across, Y up the face, Z back along the block
				local back = across:Cross(upv)
				local h = (math.max(d.ta, d.tb) - 1 - d.foot) * upv.Y + 0.2
				if h > 0.3 then
					Geometry.part(m, V(WALL_E1 - WALL_E0, h, len), CFrame.fromMatrix((ca + cb) / 2 - upv * (h / 2), across, upv, back), CRIB)
				end
				-- the coping: 1 thick on the block's own frame (a shift taken along the road's normal at
				-- sa would sink it a hair into the block, flush with its back face), from 0.05 over
				-- the back face to 0.25 over the front face
				local out = pt(d.A, WALL_E1) - pt(d.A, WALL_E0)
				local outward = if across:Dot(out) >= 0 then across else -across
				local cc = (ca + cb) / 2 + outward * ((0.25 - 0.05) / 2) + upv * 0.5
				Geometry.part(m, V(WALL_E1 - WALL_E0 + 0.25 + 0.05, 1, len), CFrame.fromMatrix(cc, across, upv, back), COPING)
				-- pilasters: before the first block of a stretch, and after every block
				local prev = data[bi - 1]
				if prev == nil or prev.sb < d.sa - 0.01 then
					pilaster(d.A, d.foot, d.ta + PIL_ABOVE)
				end
				local nb = data[bi + 1]
				local y0, y1 = d.foot, d.tb + PIL_ABOVE
				if nb ~= nil and nb.sa <= d.sb + 0.01 then
					y0 = math.min(y0, nb.foot)
					y1 = math.max(y1, nb.ta + PIL_ABOVE)
				end
				pilaster(d.B, y0, y1)
				yield()
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Viaducts: piers, abutments, plaques
-- ---------------------------------------------------------------------------------------------
local function abutment(info: Info, s0: number, dir: number, lifted: boolean, yieldFn: (() -> ())?)
	-- dir: +1 the lifted span lies beyond s0 (higher stations), -1 below
	local yield = yieldFn or noYield
	local p = info.path
	local T = sta(p, s0)
	local hs = T.half - p.kerb
	local m = piece(info, s0 + dir * 1)
	-- along the road, from s0 (s0 + dir * span). A viaduct end (dir points into the lifted span) puts
	-- the block under the span's first ABUT studs. The arch ends are called with dir pointing away
	-- from the arch, so the same span puts the block under our own road, from the joint back: the
	-- bridges builder's arch abutments fill s0..s0 + 8.5 and s1 - 8.5..s1 and butt it at the joint.
	local span0, span1 = 0, ABUT
	local ya = sta(p, s0 + dir * span0).y
	local yb = sta(p, s0 + dir * span1).y
	local deckBottom = math.max(ya, yb) - SLAB + 0.05
	local tx, tz = T.tx, T.tz
	local nx, nz = -tz, tx
	local function ground(sOff: number, q: number): number
		local x = T.x + tx * sOff + nx * q
		local z = T.z + tz * sOff + nz * q
		return IslandShape.height(x, z)
	end
	-- the cut ground in front of the abutment and the embankment behind it
	local frontOff = dir * (span1 + 3)
	local backOff = dir * (span0 - 3)
	-- a block over q0..q1 (a0..a1 along the road); with topB, its top slopes from top at q0 to
	-- topB at q1: a block up to the lower end and a wedge on it (wing walls on sloping ground were
	-- flat-topped 8-stud steps, a staircase standing up to 12 over the ground in front)
	local function block(q0: number, q1: number, top: number, a0: number, a1: number, topB: number?)
		local tA, tB = top, topB or top
		local lo, hi = math.min(tA, tB), math.max(tA, tB)
		local bottom = math.huge
		for q = q0, q1 + 0.01, math.max(1, (q1 - q0) / 4) do
			bottom = math.min(bottom, ground(frontOff, q), ground(dir * a0, q), ground(dir * a1, q))
		end
		bottom -= 4
		if hi - bottom < 0.5 then
			return
		end
		local qc = (q0 + q1) / 2
		local sc = dir * (a0 + a1) / 2
		local base = math.max(lo, bottom + 0.5)
		local c = V(T.x + tx * sc + nx * qc, (base + bottom) / 2, T.z + tz * sc + nz * qc)
		Geometry.part(m, V(q1 - q0, base - bottom, math.abs(a1 - a0)), CFrame.fromMatrix(c, V(nx, 0, nz), UP, V(-tx, 0, -tz)), ABUTMENT)
		if hi - base > 0.05 then
			-- the wedge's tall face at the higher end (back points there along the lateral axis)
			local s = if tB >= tA then 1 else -1
			local back = V(nx * s, 0, nz * s)
			local wc = V(T.x + tx * sc + nx * qc, (base + hi) / 2, T.z + tz * sc + nz * qc)
			Geometry.wedge(m, V(math.abs(a1 - a0), hi - base, q1 - q0), CFrame.fromMatrix(wc, UP:Cross(back), UP, back), ABUTMENT)
		end
	end
	-- a wing wall's footprint (q0..q1 out on one side, a0..a1 along the road) reaches another road's
	-- verge: that road's own ground and kerb hold there (2026-12-02: the Paddock Bay Viaduct's
	-- far wing stood 0.5 proud of Ember Basin Road's kerb, in its run-off)
	local function onOtherRoad(side: number, q0: number, q1: number, a0: number, a1: number): boolean
		for _, q in { q0, (q0 + q1) / 2, q1 } do
			for _, a in { a0, (a0 + a1) / 2, a1 } do
				local x = T.x + tx * dir * a + nx * side * q
				local z = T.z + tz * dir * a + nz * side * q
				for _, id in RoadPath.piecesNear(x, z, 40) do
					local o, _, d, _, _, half = RoadPath.pieceNearest(id, x, z)
					if o ~= nil and o ~= p and d < half + o.verge + 1 then
						return true
					end
				end
			end
		end
		return false
	end
	-- under the deck footprint, then the kerb remnant and skirt zone, then wing walls
	local deckHalf = hs + PARAPET_W
	block(-deckHalf, deckHalf, deckBottom, span0, span1)
	for _, side in { -1, 1 } do
		local qa, qb = deckHalf, T.half + SKIRT_W
		if side < 0 then
			qa, qb = -qb, -qa
		end
		block(qa, qb, T.y - 0.45, span0, span1)
		yield()
		local e = T.half + SKIRT_W
		local misses = 0
		while e < T.half + 84 and misses < 2 do
			local q0, q1 = e, e + 8
			local before, after = -math.huge, math.huge
			local gA, gB = ground(backOff, side * q0), ground(backOff, side * q1)
			local lift = 0 -- the sloped top's lift so it stays over the ground behind at every sample
			for q = q0, q1, 2 do
				local g = ground(backOff, side * q)
				before = math.max(before, g)
				after = math.min(after, ground(frontOff, side * q))
				lift = math.max(lift, g - (gA + (gB - gA) * (q - q0) / (q1 - q0)))
			end
			local a0 = span0 - (if lifted then 4 else 0)
			if onOtherRoad(side, q0, q1, a0, span1) then
				break
			end
			if before - after > 1 then
				misses = 0
				-- the top follows the ground behind from q0 to q1 (0.3 over it), capped under the deck
				local cap = T.y - 0.45
				local tInner = math.min(gA + lift + 0.3, cap)
				local tOuter = math.min(gB + lift + 0.3, cap)
				if side > 0 then
					block(q0, q1, tInner, a0, span1, tOuter)
				else
					block(-q1, -q0, tOuter, a0, span1, tInner)
				end
			else
				misses += 1
			end
			e += 8
			yield()
		end
	end
end

local function piers(info: Info, st: Structure, yieldFn: (() -> ())?)
	local yield = yieldFn or noYield
	local p = info.path
	local a, b = st.s0 + ABUT, st.s1 - ABUT
	local spans = math.max(1, math.floor((b - a) / 64 + 0.5))
	for i = 1, spans - 1 do
		local s = a + (b - a) * i / spans
		local t = sta(p, s)
		local _, g = RoadPath.heightAt(p, s)
		local gw = 0.6 * (t.half - p.kerb)
		local capTop = t.y - GIRDER_TOP - GIRDER_T + 0.1 + math.abs(g) * 2 + 0.1
		local capBottom = capTop - 3
		local m = piece(info, s)
		local nx, nz = -t.tz, t.tx
		column(m, t.x, t.z, t.tx, t.tz, capBottom, capTop, 2 * gw + 6, 4, PIER)
		for _, k in { -1, 1 } do
			local q = k * (gw + 0.5)
			local cx, cz = t.x + nx * q, t.z + nz * q
			local g0 = math.huge
			for _, d in { { -2, -2 }, { 2, -2 }, { -2, 2 }, { 2, 2 }, { 0, 0 } } do
				g0 = math.min(g0, IslandShape.height(cx + d[1], cz + d[2]))
			end
			column(m, cx, cz, t.tx, t.tz, g0 - 4, capBottom, 4, 4, PIER)
		end
		yield()
	end
end

-- a name plaque on the parapet's inner face (viaducts) or on posts beside the rail (causeways)
local function plaque(info: Info, s: number, side: number, name: string, parapet: boolean, facingAlong: number)
	local p = info.path
	local t = sta(p, s)
	local m = piece(info, s)
	local hs = t.half - p.kerb
	local n = V(-t.tz, 0, t.tx)
	local tg = V(t.tx, 0, t.tz)
	if parapet then
		-- back face on the parapet's inner face as built: the asphalt edge chord between the joints
		-- either side of s (on a bend the arc point stands off that chord)
		local e = V(t.x + n.X * side * hs, t.y, t.z + n.Z * side * hs)
		local en = n
		for k = 1, #info.J - 1 do
			local A, B = info.J[k].t, info.J[k + 1].t
			local plan = info.seg[k]
			if A.s <= s and B.s >= s and plan ~= nil and not plan.skip then
				local ea, eb = if side < 0 then plan.aR else plan.aL, if side < 0 then plan.bR else plan.bL
				local f = (s - A.s) / math.max(B.s - A.s, 1e-6)
				e = ea + (eb - ea) * f
				local d = V(eb.X - ea.X, 0, eb.Z - ea.Z)
				d = d / math.max(flatLen(d), 1e-6)
				en = V(-d.Z, 0, d.X)
				break
			end
		end
		local c = V(e.X - en.X * side * 0.15, t.y + 1.3, e.Z - en.Z * side * 0.15)
		local look = -en * side
		local board = Geometry.part(m, V(12, 2.2, 0.3), CFrame.lookAt(c, c + look), PLAQUE)
		local g = surface(board)
		text(g, name, 0.03, 0, 0.94, 1, 30, Enum.TextXAlignment.Center)
	else
		local e = 9 + 7
		local q = side * (t.half + e)
		local look = tg * facingAlong
		local y = t.y + 3.5
		placeSign(m, V(t.x + n.X * q, y, t.z + n.Z * q), look, 14, name, nil, nil)
	end
end

function Structures.bind(t: {
	flatLen: (Vector3) -> number,
	noYield: () -> (),
	piece: (Info, number) -> Model,
	inMouthCircle: (number, number) -> boolean,
})
	flatLen = t.flatLen
	noYield = t.noYield
	piece = t.piece
	inMouthCircle = t.inMouthCircle
end

Structures.along = along
Structures.rails = rails
Structures.walls = walls
Structures.abutment = abutment
Structures.piers = piers
Structures.plaque = plaque

return Structures
