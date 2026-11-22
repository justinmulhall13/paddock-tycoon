--!strict
-- Where the Grand Prix circuit's racing surface and pit lane meet the turf, as pure geometry (no
-- instances), so Build/Circuit builds from it and tools/check_circuit.luau samples exactly the same
-- quads. Every surface comes out of `emit(p1, p2, p3, p4, kind, k, x)` as a quad whose top face is
-- p1..p4 (Geometry.quad), `k` a block number (kerb colours) and `x` a per-kind extra.
--
-- Owner, 2026-11-22: "The tracks should also be level with the grass cuz if I somehow drive off
-- the track and try to get back on sometimes I can't or the car spazzes out." The racing surface
-- stands 0.3 above the turf, the kerbs stood 0.15 proud of it and the gravel 0.12 proud of the
-- turf, all square-edged, and the pit lane 0.2 above the turf. Now, out from the centreline on each
-- side (heights above the ground plane):
--   * racing surface, |offset| <= HW, at SY (0.6);
--   * kerbs, HW .. HW + KERB_W, LIFT proud of the track, on the stations' chords like the asphalt
--     (no sliver of turf between them, so the asphalt no longer runs on under the exit kerbs). Past
--     a kerb's end a grass shoulder level with the track narrows at TAPER studs per stud, so the
--     kerb never ends in a face;
--   * verge, from the kerb or shoulder edge VERGE_W out, sloping from SY to FOOT under the turf;
--   * gravel traps LIFT proud of the turf.
-- The pit lane (0.1 under the racing surface where they overlap, so the track's verge runs down
-- onto it) gets its own verge, LANE_VERGE_W wide, wherever its edge is open turf: not along the
-- pit building (whose floor it meets) and, where the pit wall stands, from under the wall.
-- Limits: Build/TrackEdge (MAX_STEP, MAX_SLOPE_DEG), checked by tools/check_circuit.luau. The verge
-- is 7.3 degrees (0.32 over 2.5), 7.9 beside a shoulder's taper; the lane's verge 6.3.
local TrackEdge = require("./TrackEdge")

local CircuitEdge = {}

CircuitEdge.TURF_Y = 0.3 -- grass runoff / infield ground top
CircuitEdge.KERB_W = 3
CircuitEdge.LIFT = 0.05 -- kerbs over the track, gravel over the turf
CircuitEdge.VERGE_W = 2.5
CircuitEdge.FOOT = 0.02 -- the verges' foot under the turf
CircuitEdge.TAPER = 0.4
CircuitEdge.KERB_RUN = 18 -- an exit kerb runs on this far along a straight of 40 or more
CircuitEdge.LANE_VERGE_W = 2
CircuitEdge.GRAVEL_Y = CircuitEdge.TURF_Y + CircuitEdge.LIFT
CircuitEdge.MAX_PIECE = 100 -- longest single part along a strip (Build/Circuit)

local TURF_Y, KERB_W, LIFT, VERGE_W, FOOT, TAPER = CircuitEdge.TURF_Y, CircuitEdge.KERB_W, CircuitEdge.LIFT, CircuitEdge.VERGE_W, CircuitEdge.FOOT, CircuitEdge.TAPER
local MAX_PIECE = CircuitEdge.MAX_PIECE

export type Emit = TrackEdge.Emit
export type Station = { pos: Vector3, right: Vector3, fwd: Vector3, d: number, arc: number }
export type Span = {
	index: number,
	turn: number, -- +1 right-hander, -1 left-hander
	radius: number,
	centre: Vector3,
	a1: number, -- angle of the arc start round the centre (atan2(z, x))
	sweep: number, -- signed
	d0: number, -- lap distance of the arc start / end
	d1: number,
	before: number, -- straight length before / after the arc
	after: number,
	info: any, -- Circuit.CornerInfo?
}

-- Config/Circuit and Track/CircuitPath (shared modules: the builder and the offline check each
-- require their own copies and hand them in) and the pit building's x range.
local C: any, CP: any = nil, nil
local garageX0, garageX1 = 0, 0
function CircuitEdge.init(circuit: any, circuitPath: any, buildingX0: number, buildingX1: number)
	C, CP = circuit, circuitPath
	garageX0, garageX1 = buildingX0, buildingX1
end

-- ─────────────────────────────── stations ───────────────────────────────
-- The exact fillet layout: true arcs every 6 degrees or less, straights as one segment each.
local stationCache: { Station }? = nil
local spanCache: { Span }? = nil
local lapLength = 0

function CircuitEdge.layout(): ({ Station }, { Span }, number)
	local sc, pc = stationCache, spanCache
	if sc and pc then
		return sc, pc, lapLength
	end
	local SY = C.SURFACE_Y
	local corners = CP.corners()
	local list: { Station } = {}
	local spans: { Span } = {}
	local function push(pos: Vector3, right: Vector3, arc: number)
		local last = list[#list]
		local d = if last then last.d + (pos - last.pos).Magnitude else 0
		table.insert(list, { pos = pos, right = right, fwd = Vector3.new(0, 1, 0):Cross(right), d = d, arc = arc })
	end
	local x0, z0 = C.START[1], C.START[2]
	push(Vector3.new(x0, SY, z0), Vector3.new(0, 0, 1), 0)
	push(Vector3.new(x0 + 2, SY, z0), Vector3.new(0, 0, 1), 0) -- far edge of the chequered band
	for _, c in corners do
		local a1 = math.atan2(c.entry.Z - c.centre.Z, c.entry.X - c.centre.X)
		local a2 = math.atan2(c.exit.Z - c.centre.Z, c.exit.X - c.centre.X)
		local sweep = a2 - a1
		while sweep > math.pi do
			sweep -= 2 * math.pi
		end
		while sweep < -math.pi do
			sweep += 2 * math.pi
		end
		local steps = math.max(2, math.ceil(math.abs(sweep) / math.rad(6)))
		local d0 = 0
		for k = 0, steps do
			local a = a1 + sweep * k / steps
			local pos = c.centre + Vector3.new(math.cos(a), 0, math.sin(a)) * c.radius
			local radial = (pos - c.centre).Unit
			push(pos, if c.turn > 0 then -radial else radial, c.index)
			if k == 0 then
				d0 = list[#list].d
			end
		end
		table.insert(spans, {
			index = c.index,
			turn = c.turn,
			radius = c.radius,
			centre = c.centre,
			a1 = a1,
			sweep = sweep,
			d0 = d0,
			d1 = list[#list].d,
			before = 0,
			after = 0,
			info = C.Corners[c.index],
		})
	end
	push(Vector3.new(x0 - 2, SY, z0), Vector3.new(0, 0, 1), 0) -- near edge of the chequered band
	lapLength = list[#list].d + (list[1].pos - list[#list].pos).Magnitude
	for i, s in spans do
		local prev = spans[((i - 2) % #spans) + 1]
		local nxt = spans[(i % #spans) + 1]
		s.before = (s.d0 - prev.d1) % lapLength
		s.after = (nxt.d0 - s.d1) % lapLength
	end
	stationCache, spanCache = list, spans
	return list, spans, lapLength
end

-- Point `o` studs across (signed, + = right) `u` of the way along the chord a -> b, at height h.
-- The right vectors are lerped and not renormalised, so at a fixed offset the points lie on the
-- straight line between the two stations' own: the asphalt strips' edges.
local function pt(a: Station, b: Station, u: number, o: number, h: number): Vector3
	local p = a.pos:Lerp(b.pos, u) + a.right:Lerp(b.right, u) * o
	return Vector3.new(p.X, h, p.Z)
end
CircuitEdge.point = pt

-- ─────────────────────────────── kerbs ───────────────────────────────
type Kerb = { side: number, dA: number, dB: number, cuts: { number }, k0: number, rate: number }

-- Every kerb as a stretch of lap distance on one side, cut into colour blocks about 6 studs long:
-- the apex kerb over the middle 80 % of each arc (not the last corner's, where the pit wall hugs
-- the inside) and the exit kerb over the last 45 % of the arc on the outside, running on
-- KERB_RUN studs along a following straight of 40 or more.
local kerbCache: { Kerb }? = nil
local function kerbList(): { Kerb }
	local hit = kerbCache
	if hit then
		return hit
	end
	local _, spans = CircuitEdge.layout()
	local HW = C.WIDTH / 2
	local out: { Kerb } = {}
	local count = 0
	-- `squeeze`: how much shorter the kerb's outer edge is than the centreline (the inside of a
	-- bend), so the shoulder past its ends narrows at TAPER along that edge, not along the centreline
	local function add(side: number, dA: number, dB: number, blocks: number, run: number, squeeze: number)
		local cuts = {}
		for k = 0, blocks do
			table.insert(cuts, dA + (dB - dA) * k / blocks)
		end
		for k = 1, run do
			table.insert(cuts, dB + 6 * k)
		end
		table.insert(out, { side = side, dA = dA, dB = dB + 6 * run, cuts = cuts, k0 = count, rate = TAPER * squeeze })
		count += blocks + run
	end
	for _, s in spans do
		local inside = if s.turn > 0 then 1 else -1
		local L = s.d1 - s.d0
		local R = s.radius
		if s.index ~= #C.Points then
			local len = 0.8 * math.abs(s.sweep) * (R - HW - KERB_W / 2)
			add(inside, s.d0 + 0.1 * L, s.d0 + 0.9 * L, math.max(2, math.floor(len / 6 + 0.5)), 0, (R - HW - KERB_W) / R)
		end
		local len = 0.45 * math.abs(s.sweep) * (R + HW + KERB_W / 2)
		add(-inside, s.d0 + 0.55 * L, s.d1, math.max(2, math.floor(len / 6 + 0.5)), if s.after >= 40 then CircuitEdge.KERB_RUN // 6 else 0, 1)
	end
	kerbCache = out
	return out
end

-- The kerb block at lap distance d on `side` (its colour number), else nil.
local function kerbAt(side: number, d: number): number?
	for _, kb in kerbList() do
		if kb.side == side and d >= kb.dA - 1e-9 and d <= kb.dB + 1e-9 then
			for j = 1, #kb.cuts - 1 do
				if d <= kb.cuts[j + 1] + 1e-9 then
					return kb.k0 + j - 1
				end
			end
			return kb.k0 + #kb.cuts - 2
		end
	end
	return nil
end

-- Shoulder width past the track edge at lap distance d on `side`: KERB_W along a kerb, narrowing at
-- TAPER studs per stud of its own edge past its ends.
local function shoulder(side: number, d: number): number
	local w = 0
	for _, kb in kerbList() do
		if kb.side == side then
			local off = if d < kb.dA then kb.dA - d elseif d > kb.dB then d - kb.dB else 0
			w = math.max(w, KERB_W - kb.rate * off)
		end
	end
	return w
end

-- Lap distances where the edge's profile changes (kerb blocks, kerb and taper ends) on either side.
local breakCache: { number }? = nil
local function breaks(): { number }
	local hit = breakCache
	if hit then
		return hit
	end
	local out = {}
	for _, kb in kerbList() do
		for _, d in kb.cuts do
			table.insert(out, d)
		end
		table.insert(out, kb.dA - KERB_W / kb.rate)
		table.insert(out, kb.dB + KERB_W / kb.rate)
	end
	table.sort(out)
	breakCache = out
	return out
end

-- Calls fn(a, b, ua, ub, da, db) for every piece of every station chord between two breaks.
local function eachPiece(fn: (a: Station, b: Station, ua: number, ub: number, da: number, db: number) -> ())
	local list, _, lap = CircuitEdge.layout()
	local n = #list
	local br = breaks()
	for j = 1, n do
		local a, b = list[j], list[(j % n) + 1]
		local d0 = a.d
		local d1 = if j == n then lap else b.d
		local us = { 0 }
		for _, d in br do
			if d > d0 + 1e-6 and d < d1 - 1e-6 then
				table.insert(us, (d - d0) / (d1 - d0))
			end
		end
		table.insert(us, 1)
		for k = 1, #us - 1 do
			local ua, ub = us[k], us[k + 1]
			fn(a, b, ua, ub, d0 + (d1 - d0) * ua, d0 + (d1 - d0) * ub)
		end
	end
end

-- Kerbs (kind "Kerb", `k` the block: Build/Circuit alternates red and white by it), the grass
-- shoulder past their ends (kind "Fill", level with the track) and the verge (kind "Verge").
function CircuitEdge.edgeQuads(emit: Emit)
	local HW, SY = C.WIDTH / 2, C.SURFACE_Y
	local foot = TURF_Y - FOOT
	eachPiece(function(a, b, ua, ub, da, db)
		local dm = (da + db) / 2
		for _, side in { -1, 1 } do
			local function P(u: number, o: number, h: number): Vector3
				return pt(a, b, u, side * (HW + o), h)
			end
			local blk = kerbAt(side, dm)
			local wa, wb = shoulder(side, da), shoulder(side, db)
			local e = 0
			if blk then
				emit(P(ua, 0, SY + LIFT), P(ua, KERB_W, SY + LIFT), P(ub, KERB_W, SY + LIFT), P(ub, 0, SY + LIFT), "Kerb", blk, 0)
				e = KERB_W
			end
			if wa > e + 1e-6 or wb > e + 1e-6 then
				emit(P(ua, e, SY), P(ua, wa, SY), P(ub, wb, SY), P(ub, e, SY), "Fill", 0, 0)
			end
			TrackEdge.emitVerge(emit, P(ua, wa, SY), P(ua, wa + VERGE_W, foot), P(ub, wb + VERGE_W, foot), P(ub, wb, SY), 0)
		end
	end)
end

-- The racing surface between stations (Build/Circuit's strips, the chequered band included), for
-- the offline check: kind "Surface".
function CircuitEdge.surfaceQuads(emit: Emit)
	local list = CircuitEdge.layout()
	local n = #list
	local HW, SY = C.WIDTH / 2, C.SURFACE_Y
	for j = 1, n do
		local a, b = list[j], list[(j % n) + 1]
		emit(pt(a, b, 0, -HW, SY), pt(a, b, 0, HW, SY), pt(a, b, 1, HW, SY), pt(a, b, 1, -HW, SY), "Surface", 0, 0)
	end
end

-- ─────────────────────────────── gravel ───────────────────────────────
-- Gravel traps (kind "Gravel") on the outside of the corners Config/Circuit.Corners gives a depth:
-- HW + 4 .. HW + 4 + depth, over the arc (8-degree sectors) and `pre` / `post` studs along the
-- straights either side, GRAVEL_Y high.
function CircuitEdge.gravelQuads(emit: Emit)
	local _, spans = CircuitEdge.layout()
	local HW = C.WIDTH / 2
	local h = CircuitEdge.GRAVEL_Y
	local function band(p: Vector3, fwd: Vector3, right: Vector3, len: number, o1: number, o2: number)
		local q = Vector3.new(p.X, h, p.Z)
		local r = q + fwd * len
		emit(q + right * o1, q + right * o2, r + right * o2, r + right * o1, "Gravel", 0, 0)
	end
	local function sector(centre: Vector3, r1: number, r2: number, t1: number, t2: number)
		local function at(r: number, t: number): Vector3
			return Vector3.new(centre.X + math.cos(t) * r, h, centre.Z + math.sin(t) * r)
		end
		emit(at(r1, t1), at(r2, t1), at(r2, t2), at(r1, t2), "Gravel", 0, 0)
	end
	for _, s in spans do
		local info = s.info
		local depth = info and info.gravel
		if info and depth then
			local side = -s.turn
			local o1, o2 = HW + 4, HW + 4 + depth
			local lo, hi = math.min(side * o1, side * o2), math.max(side * o1, side * o2)
			local pre = math.min(info.pre or 0, s.before - 1)
			local post = math.min(info.post or 0, s.after - 1)
			if pre > 0.5 then
				local p, right, fwd = CircuitEdge.at(s.d0)
				band(p - fwd * pre, fwd, right, pre, lo, hi)
			end
			local steps = math.max(2, math.ceil(math.abs(s.sweep) / math.rad(8)))
			local r1, r2 = s.radius + HW + 4, s.radius + HW + 4 + depth
			for k = 0, steps - 1 do
				sector(s.centre, r1, r2, s.a1 + s.sweep * k / steps, s.a1 + s.sweep * (k + 1) / steps)
			end
			if post > 0.5 then
				local p, right, fwd = CircuitEdge.at(s.d1)
				band(p, fwd, right, post, lo, hi)
			end
		end
	end
end

-- Position / right / forward on the exact centreline at lap distance d.
function CircuitEdge.at(d: number): (Vector3, Vector3, Vector3)
	local list, _, lap = CircuitEdge.layout()
	d %= lap
	local n = #list
	for i = 1, n do
		local a, b = list[i], list[(i % n) + 1]
		local db = if i == n then lap else b.d
		if d <= db then
			local u = if db > a.d then (d - a.d) / (db - a.d) else 0
			local right = a.right:Lerp(b.right, u).Unit
			return a.pos:Lerp(b.pos, u), right, Vector3.new(0, 1, 0):Cross(right)
		end
	end
	return list[1].pos, list[1].right, list[1].fwd
end

-- ─────────────────────────────── pit lane ───────────────────────────────
export type Lane = { frames: { any }, keep: { number }, walled: { boolean }, wallStart: number, wallEnd: number }

-- Keep frame indices (a new one when the heading turns by `angleDeg`).
function CircuitEdge.laneKeep(frames: { any }, fromI: number, toI: number, angleDeg: number): { number }
	local keep = { fromI }
	local cosLimit = math.cos(math.rad(angleDeg))
	local last = frames[fromI]
	for i = fromI + 1, toI - 1 do
		local f = frames[i]
		local nxt = frames[i + 1]
		if last.forward:Dot(nxt.forward) < cosLimit then
			table.insert(keep, i)
			last = f
		end
	end
	table.insert(keep, toI)
	return keep
end

-- The pit lane's frames, the decimated strips Build/Circuit lays it in, and which of them run
-- beside the pit wall (there the lane runs on under the wall, to pitWall - 0.4 on the left;
-- `pitWall` is Build/Circuit's lane centre -> pit wall centreline).
local laneCache: Lane? = nil
function CircuitEdge.lane(pitWall: number): Lane
	local hit = laneCache
	if hit then
		return hit
	end
	local HW, SY = C.WIDTH / 2, C.SURFACE_Y
	local frames = CP.pitLane()
	local nf = #frames
	local wallStart, wallEnd = nf, 1
	for i, f in frames do
		local q = f.position - f.right * (pitWall + 0.8) -- track-side face of the wall
		if wallStart == nf and CP.distance(Vector3.new(q.X, SY, q.Z), HW + 3) > HW + 1.4 and f.position.X < C.Pit.wallTo then
			wallStart = i
		end
		if f.position.X <= C.Pit.wallTo then
			wallEnd = i
		end
	end
	local keep = CircuitEdge.laneKeep(frames, 1, nf, 5)
	local walled = {}
	for k = 1, #keep - 1 do
		walled[k] = keep[k] >= wallStart and keep[k + 1] <= wallEnd
	end
	local l = { frames = frames, keep = keep, walled = walled, wallStart = wallStart, wallEnd = wallEnd }
	laneCache = l
	return l
end

-- Calls fn(p1, p2, p3, p4) for each piece (at most MAX_PIECE long) of the strip between lane frames
-- a and b from o1(k) to o2(k) across (k the piece's end: 0 .. n, n the number of pieces), its
-- edge `h1` high at o1 and `h2` at o2 (the right vectors renormalised, as the lane's strips are
-- laid).
function CircuitEdge.laneStrip(a: any, b: any, o1: (k: number, n: number) -> number, o2: (k: number, n: number) -> number, h1: number, h2: number, fn: (p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3) -> ())
	local n = math.max(1, math.ceil((b.position - a.position).Magnitude / MAX_PIECE))
	local function at(p: Vector3, r: Vector3, o: number, h: number): Vector3
		local q = p + r * o
		return Vector3.new(q.X, h, q.Z)
	end
	for k = 0, n - 1 do
		local u0, u1 = k / n, (k + 1) / n
		local pa, pb = a.position:Lerp(b.position, u0), a.position:Lerp(b.position, u1)
		local ra, rb = a.right:Lerp(b.right, u0).Unit, a.right:Lerp(b.right, u1).Unit
		fn(at(pa, ra, o1(k, n), h1), at(pa, ra, o2(k, n), h2), at(pb, rb, o2(k + 1, n), h2), at(pb, rb, o1(k + 1, n), h1))
	end
end

-- The lane's surface (kind "Lane", `x` 1 where Build/Circuit lays it as two exact triangles: the
-- strips where it widens under the wall) and its verge (kind "Verge") on every open edge. Where a
-- strip under the wall meets one that is not, the next strip's first (or last) piece narrows back
-- from the wall, so the lane's edge and its verge run on without a step.
function CircuitEdge.laneQuads(pitWall: number, emit: Emit)
	local L = CircuitEdge.lane(pitWall)
	local frames, keep, walled = L.frames, L.keep, L.walled
	local half = C.Pit.width / 2
	local y = C.Pit.surfaceY
	local foot = TURF_Y - FOOT
	local under = pitWall - 0.4
	local vw = CircuitEdge.LANE_VERGE_W
	for k = 1, #keep - 1 do
		local a, b = frames[keep[k]], frames[keep[k + 1]]
		local w = walled[k]
		local before, after = walled[k - 1] or false, walled[k + 1] or false
		local ends = w and (before ~= w or after ~= w)
		-- left edge (studs left of the lane centre) at piece end j of n
		local function left(j: number, nn: number): number
			if w or (j == 0 and before) or (j == nn and after) then
				return under
			end
			return half
		end
		CircuitEdge.laneStrip(a, b, function(j, nn)
			return -left(j, nn)
		end, function()
			return half
		end, y, y, function(p1, p2, p3, p4)
			emit(p1, p2, p3, p4, "Lane", 0, if ends then 1 else 0)
		end)
		CircuitEdge.laneStrip(a, b, function(j, nn)
			return -left(j, nn)
		end, function(j, nn)
			return -(left(j, nn) + vw)
		end, y, foot, function(p1, p2, p3, p4)
			TrackEdge.emitVerge(emit, p1, p2, p3, p4, 0)
		end)
		CircuitEdge.laneStrip(a, b, function()
			return half
		end, function()
			return half + vw
		end, y, foot, function(p1, p2, p3, p4)
			-- the right-hand edge meets the pit building's floor along its front: no verge there
			local g0, g1 = garageX0 - 4, garageX1 + 4
			local ts = { 0, 1 }
			local dx = p4.X - p1.X
			if math.abs(dx) > 1e-6 then
				for _, gx in { g0, g1 } do
					local t = (gx - p1.X) / dx
					if t > 1e-6 and t < 1 - 1e-6 then
						table.insert(ts, t)
					end
				end
			end
			table.sort(ts)
			for j = 1, #ts - 1 do
				local t0, t1 = ts[j], ts[j + 1]
				local q1, q4 = p1:Lerp(p4, t0), p1:Lerp(p4, t1)
				local mx = (q1.X + q4.X) / 2
				local front = (q1.Z + q4.Z) / 2
				local building = mx > g0 and mx < g1 and front > C.Pit.garageFront - 3 and front < C.Pit.garageFront + C.Pit.garageDepth
				if not building then
					TrackEdge.emitVerge(emit, q1, p2:Lerp(p3, t0), p2:Lerp(p3, t1), q4, 0)
				end
			end
		end)
	end
end

return CircuitEdge
