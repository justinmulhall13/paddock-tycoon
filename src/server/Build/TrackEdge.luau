--!strict
-- Where a plot track's racing surface meets the lawn, as pure geometry: no instances, so the
-- builders (Build/TrackLayers: the surface, verge, kerbs, run-off and gravel layers) and the offline
-- check (tools/check_tracks.luau, which samples it) share one definition. Every surface comes out
-- of `emit(p1, p2, p3, p4, kind, k, x)` as a quad whose top face is p1..p4 (Geometry.quad: p1 -> p4
-- and p2 -> p3 run along the lap), `k` the frame it starts at, `x` a per-kind extra (a berm's share).
--
-- Owner, 2026-11-22: "The tracks should also be level with the grass cuz if I somehow drive off
-- the track and try to get back on sometimes I can't or the car spazzes out."
--
-- Why it caught cars: the racing surface stands TrackPath.SURFACE_Y (0.6) above the lawn. On the
-- asphalt tiers its edge was a square 0.6 step (kerbs 0.72, gravel 0.45, all square-edged). A wheel
-- is a sphere cast (VehiclePhysics: radius r from 0.48, the Rental Kart's front, to 1.25, the
-- Hypercar's; it refuses ground whose normal is less than 0.45 up), so the kart's wheel met the step
-- side-on and read no ground, and the body (VehicleService's chassis box, its bottom 0.5 above the
-- ground on the F1 family and the Aero-Formula, 0.6 on the karts) ran into the face; with one side
-- up and one down the car rocked and spun. The cross-section now, out from the centreline on each
-- side (heights above the lawn):
--   * racing surface, |offset| <= hw, at `top` (0.6);
--   * plateau, hw .. hw + w(k): the kerbs (hw .. hw + 2.5) and run-off paint / gravel (hw + 2.5 ..
--     hw + 11) where bought, BAND_LIFT proud of `top`; the rest a grass shoulder level with the
--     track. w(k) is the widest band touching frame k and narrows by at most TAPER studs per stud
--     along the lap past a band's end, so no band ends in a face. On the National Circuit and the
--     Championship Circuit the pit lane (laneQuads, which Build/Trackside builds, level with the
--     track) is part of it;
--   * verge, from the plateau's edge VERGE_W out, sloping from `top` to VERGE_SINK under the lawn
--     (it meets the lawn on a line, never a face). It runs along the pit lane's outer edge onto the
--     paddock too (a car out of the garages, or back from the paddock gate, drives up it onto the
--     lane; the buy pads on that strip, Config/Land pitStripZ, stand back from its foot). Beside
--     the pit lane's tapers it is widened so its fall square to their slanted edge stays the same,
--     easing to and from that over PIT_EASE studs. On the inside of a tight bend the verges
--     from both sides of the bend's centre stop just past where they meet (at the same distance
--     from the track, so at the same height) and the inside closes into a cone; every verge quad
--     is split along its gentler diagonal.
-- The Dirt Track keeps its own trampled-dirt verge and berms (dirtVerge, unchanged since
-- 2026-11-20).
--
-- Limits (tools/check_tracks.luau samples every layout against them):
--   * MAX_STEP 0.06: the smallest suspension travel is 0.089 (the Rusty Roadster) and its bump stop
--     starts at 0.75 of it (0.067), so a wheel rolling over a step this high stays on its linear
--     spring, and the smallest wheel (0.48) meets it with its contact normal 0.88 up.
--   * MAX_SLOPE_DEG 9.5: the longest wheelbase (10.9 studs: the F1 family, the Hypercar and the
--     Aero-Formula) straddling a crest of slope s hangs its middle L/4 * s under the crest, 0.46 at
--     9.5 degrees, still clear of the lowest body (0.5). Grip is no limit (9.5 degrees takes 0.17 g).
-- The asphalt verge is 7.6 degrees (0.64 over 4.5), 8.7 where a band's taper slants its top edge;
-- the Dirt Track's is 9.1 (0.64 over 4).
local Placement = require("./Placement")

local TrackEdge = {}

TrackEdge.KERB_W = 2.5
TrackEdge.RUNOFF_W = 9
TrackEdge.BAND_LIFT = 0.05 -- kerbs, run-off paint and gravel stand this far proud of the track
TrackEdge.VERGE_W = 4.5 -- asphalt tiers: plateau edge -> verge foot
TrackEdge.VERGE_SINK = 0.04 -- the verge's foot under the lawn
TrackEdge.TAPER = 0.4 -- the plateau narrows by at most this many studs per stud along the lap
TrackEdge.OUTER = TrackEdge.KERB_W + TrackEdge.RUNOFF_W - 0.5 -- run-off / gravel outer edge past the track edge (11)
TrackEdge.SPLIT = TrackEdge.KERB_W + 3 -- run-off paint inside this, gravel outside, when both are bought
TrackEdge.PIT_DEPTH = 13 -- pit lane: track edge -> lane outer edge (Build/Trackside)
-- The pit lane's full depth and its pit wall run plot-local X -PIT_HALF..PIT_HALF beside the main
-- straight; its entry and exit taper to the track edge over PIT_TAPER past each end. Owner,
-- play-test 2026-12-01: the way in and out was "fucking tiny" (18-stud tapers, their outer edge at
-- 35.8 degrees to the lap, and a square wall end beside them: a Grand Prix car in the fast lane had
-- to swerve about 25 degrees to rejoin). Now the outer edge runs at 11.1 degrees and a car leaving
-- the fast lane at the pit wall's nose reaches the track turning about 8 degrees, with 3 studs or
-- more of asphalt outboard of it the whole way (tools/check_tracks.luau checks that line).
TrackEdge.PIT_HALF = 110
TrackEdge.PIT_TAPER = 66 -- pit lane entry / exit triangles' length along the straight (was 18)
-- 176: the taper tips. A shared constant, so it must fit the shortest main straight: the National
-- Circuit's runs plot-local X -184.3..187.5 (the Championship Circuit's -222.5..217.1), and the tips
-- stay 4 studs or more short of either end (tools/check_tracks.luau checks both tiers; Config/Land
-- PIT_REACH mirrors this value, which the check also asserts).
TrackEdge.PIT_REACH = TrackEdge.PIT_HALF + TrackEdge.PIT_TAPER
TrackEdge.MAX_STEP = 0.06
TrackEdge.MAX_SLOPE_DEG = 9.5

-- Dirt Track verge (tier 0). The dirt sits `top` (0.6) above the lawn, and a square edge that high
-- launches a bike or kart riding back onto the track: the wheel has to climb a step most of its
-- own radius high in a few hundredths of a second, and the bike flies a couple of studs and lands
-- sideways. So a bank slopes from the dirt edge down into the lawn over DIRT_VERGE_W studs: trampled
-- dirt next to the track (DIRT_SHARE of it), then dead grass. It ends VERGE_SINK under the lawn,
-- so it meets the lawn on a line, never on a face. The spawn mat (Config/Land.spawn) sits clear of
-- its full width.
TrackEdge.DIRT_VERGE_W = 4
TrackEdge.DIRT_SHARE = 0.4
-- Loose dirt banked up round the outside of the hairpins (bends tighter than r 17), built in place
-- of the verge there. BERM is its cross-section out from the dirt edge: {studs past the edge,
-- height above the lawn} (the dirt is 0.6 up). It rises 0.04 to a broad crest a stud out, is loose
-- dirt to 3.8 out and runs down a grassed back to meet the lawn 9.73 out (its last point is
-- VERGE_SINK under the lawn, like the verge's). A bike leaves the ground where a fold turns it
-- faster than its weight can follow (fold angle times speed too large), so every convex fold is
-- under 0.07 rad and the back is under 7 degrees: a bike running wide over the crest at 22-30
-- studs/s, or riding back over it from the lawn, keeps its wheels down. Point k morphs from the
-- verge's point VERGE_AT[k] studs out (share 0) to BERM[k] (share 1), so a berm grows out of the
-- verge and tapers back into it, with no end face.
TrackEdge.BERM = { { 1.0, 0.64 }, { 3.8, 0.565 }, { 6.6, 0.341 }, { 9.73, -TrackEdge.VERGE_SINK } }
TrackEdge.VERGE_AT = { 0.8, TrackEdge.DIRT_VERGE_W * TrackEdge.DIRT_SHARE, 2.8, TrackEdge.DIRT_VERGE_W }
TrackEdge.BERM_DIRT = 2 -- strips 1..BERM_DIRT (up to the verge's own dirt / grass seam) are dirt
TrackEdge.BERM_FOOT = TrackEdge.BERM[#TrackEdge.BERM][1]

local KERB_W, OUTER, SPLIT = TrackEdge.KERB_W, TrackEdge.OUTER, TrackEdge.SPLIT
local LIFT, VERGE_W, SINK, TAPER = TrackEdge.BAND_LIFT, TrackEdge.VERGE_W, TrackEdge.VERGE_SINK, TrackEdge.TAPER
local PIT_DEPTH, PIT_TAPER = TrackEdge.PIT_DEPTH, TrackEdge.PIT_TAPER

export type Emit = (p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, kind: string, k: number, x: number) -> ()

export type Analysis = {
	n: number,
	corner: { boolean }, -- kerb-worthy corner at frame i
	weight: { number }, -- 0..1 smoothed "cornerness"
	outside: { number }, -- +1/-1 side that is the outside of the bend
	smooth: { number }, -- curvature averaged over five frames
	grid: any,
	hay: { [number]: number }?, -- Dirt Track: the barrier line round the berms (TrackLayers hayLine)
}

export type Edge = {
	frames: { any },
	n: number,
	hw: number,
	spacing: number,
	length: number,
	keep: { number },
	a: Analysis,
	origin: CFrame,
	gy: number, -- the lawn's world height
	top: number, -- racing surface above the lawn
	halfX: number,
	halfZ: number,
	mainZ: number, -- plot-local Z of the main straight
	tier: number,
	dirt: boolean,
	kerbs: boolean,
	runoff: boolean,
	gravel: boolean,
	pit: boolean, -- pit lane beside the main straight (side -1)
	pitHalf: number, -- the lane runs plot-local X -pitHalf..pitHalf (PIT_HALF), its tapers PIT_TAPER further
	cache: { [string]: any },
}

-- ─────────────────────────────── corner analysis ───────────────────────────────
function TrackEdge.analyze(frames: { any }): Analysis
	local n = #frames
	local smooth = table.create(n, 0)
	for i = 1, n do
		local s = 0
		for o = -2, 2 do
			s += frames[((i - 1 + o) % n) + 1].curvature
		end
		smooth[i] = s / 5
	end
	local raw = table.create(n, false)
	for i = 1, n do
		raw[i] = math.abs(smooth[i]) > 1 / 95
	end
	local corner = table.create(n, false)
	local weight = table.create(n, 0)
	local outside = table.create(n, 1)
	for i = 1, n do
		local c = false
		for o = -2, 2 do
			if raw[((i - 1 + o) % n) + 1] then
				c = true
			end
		end
		corner[i] = c
		local w = 0
		for o = -6, 6 do
			if raw[((i - 1 + o) % n) + 1] then
				w = math.max(w, 1 - math.abs(o) / 7)
			end
		end
		weight[i] = w
		-- outside of the bend: opposite to the turn direction (+curvature = turning right)
		local sgn = 0
		for o = -6, 6 do
			sgn += smooth[((i - 1 + o) % n) + 1]
		end
		outside[i] = if sgn > 0 then -1 else 1
	end
	return { n = n, corner = corner, weight = weight, outside = outside, smooth = smooth, grid = Placement.buildGrid(frames) }
end

-- `path` is a TrackPath.Path, `keep` its decimated frame indices (Builder ctx.keep), `owned` the
-- plot's owned items, `pitHalf` Build/TrackLayers' PIT_HALF_SPAN.
function TrackEdge.new(path: any, keep: { number }, a: Analysis, halfX: number, halfZ: number, mainZ: number, owned: { [string]: boolean }, pitHalf: number): Edge
	local frames = path.frames
	local origin: CFrame = path.origin
	local tier: number = path.tier
	return {
		frames = frames,
		n = #frames,
		hw = path.track.width / 2,
		spacing = path.spacing,
		length = path.length,
		keep = keep,
		a = a,
		origin = origin,
		gy = origin.Position.Y,
		top = frames[1].position.Y - origin.Position.Y,
		halfX = halfX,
		halfZ = halfZ,
		mainZ = mainZ,
		tier = tier,
		dirt = path.track.surface == "Dirt",
		kerbs = owned.t_kerbs == true and tier >= 1,
		runoff = owned.t_runoff == true and tier >= 1,
		gravel = owned.t_gravel == true and tier >= 1,
		pit = owned.t_pitlane == true and tier >= 3,
		pitHalf = pitHalf,
		cache = {},
	}
end

local function inPlot(E: Edge, p: Vector3, margin: number): boolean
	local l = E.origin:PointToObjectSpace(p)
	return math.abs(l.X) < E.halfX - margin and math.abs(l.Z) < E.halfZ - margin
end

-- True when a point `off` studs from frame i is not closer to some other part of the lap.
function TrackEdge.clear(E: Edge, i: number, off: number): boolean
	local f = E.frames[i]
	local p = f.position + f.right * off
	return Placement.distToTrack(E.a.grid, p, math.abs(off) + 8) >= math.abs(off) - 1.2 and inPlot(E, p, 3)
end
local clear = TrackEdge.clear

local function wrap(E: Edge, i: number): number
	return ((i - 1) % E.n) + 1
end

-- ─────────────────────────────── pit lane ───────────────────────────────
-- Plot-local X of frame i when it is on the main straight (else nil).
local function mainX(E: Edge, i: number): number?
	local l = E.origin:PointToObjectSpace(E.frames[i].position)
	if math.abs(l.Z - E.mainZ) < 0.5 then
		return l.X
	end
	return nil
end

-- Studs of pit lane past the track edge at plot-local X (side -1 of the main straight).
local function pitWidth(E: Edge, x: number): number
	local ax = math.abs(x)
	if ax <= E.pitHalf then
		return PIT_DEPTH
	elseif ax < E.pitHalf + PIT_TAPER then
		return PIT_DEPTH * (E.pitHalf + PIT_TAPER - ax) / PIT_TAPER
	end
	return 0
end

-- Segment i -> i + 1 runs beside the pit lane (or its tapers) on side -1: no kerb or band there.
local function besidePit(E: Edge, i: number, side: number): boolean
	if not E.pit or side ~= -1 then
		return false
	end
	for _, k in { i, wrap(E, i + 1) } do
		local x = mainX(E, k)
		if x and math.abs(x) < E.pitHalf + PIT_TAPER + 0.5 then
			return true
		end
	end
	return false
end

-- ─────────────────────────────── bands ───────────────────────────────
-- Red & White Kerbs on segment i -> i + 1 (never the start line segment n -> 1).
function TrackEdge.kerbOn(E: Edge, i: number, side: number): boolean
	local key = "k" .. side
	local c = E.cache[key]
	if not c then
		c = {}
		E.cache[key] = c
	end
	local v = c[i]
	if v == nil then
		local a = E.a
		local o2 = side * (E.hw + KERB_W)
		v = E.kerbs and i < E.n and a.corner[i] and a.corner[i + 1] and not besidePit(E, i, side) and clear(E, i, o2) and clear(E, i + 1, o2)
		c[i] = v
	end
	return v
end

-- Run-off Stripes and / or Gravel Traps on segment i -> i + 1 (outside of the fast corners).
function TrackEdge.outerOn(E: Edge, i: number, side: number): boolean
	local key = "o" .. side
	local c = E.cache[key]
	if not c then
		c = {}
		E.cache[key] = c
	end
	local v = c[i]
	if v == nil then
		local a = E.a
		local j = i + 1
		local o = side * (E.hw + OUTER)
		v = (E.runoff or E.gravel)
			and i < E.n
			and a.outside[i] == side
			and a.outside[j] == side
			and a.weight[i] > 0.45
			and a.weight[j] > 0.45
			and not besidePit(E, i, side)
			and clear(E, i, o)
			and clear(E, j, o)
		c[i] = v
	end
	return v
end

-- Outer edge of the bands on segment i (studs past the track edge).
local function bandEdge(E: Edge, i: number, side: number): number
	if TrackEdge.outerOn(E, i, side) then
		return OUTER
	elseif TrackEdge.kerbOn(E, i, side) then
		return KERB_W
	end
	return 0
end

-- Plateau width at every frame on `side`: the widest band on the two segments either side of it,
-- or less than TAPER studs per stud along the lap narrower than one further away.
local function plateau(E: Edge, side: number): { number }
	local key = "w" .. side
	local hit = E.cache[key]
	if hit then
		return hit
	end
	local n = E.n
	local wb = table.create(n, 0)
	for k = 1, n do
		wb[k] = math.max(bandEdge(E, wrap(E, k - 1), side), bandEdge(E, k, side))
	end
	local reach = math.ceil(OUTER / (TAPER * E.spacing))
	local w = table.create(n, 0)
	for k = 1, n do
		local best = wb[k]
		for o = 1, reach do
			local drop = TAPER * E.spacing * o
			best = math.max(best, wb[wrap(E, k - o)] - drop, wb[wrap(E, k + o)] - drop)
		end
		w[k] = best
	end
	E.cache[key] = w
	return w
end

-- Largest offset from the centreline frame i reaches on `side` before its cross-section meets
-- another frame's (the inside of a bend), else math.huge. That is where a point square off frame i
-- stops being nearer frame i's stretch of centreline than any other: there the verges from both
-- sides of the bend's centre meet at the same distance from the track, so at the same height, and
-- the inside of a tight bend closes into a cone instead of overlapping fans at different heights.
-- The centreline is the frames' polyline; a point at offset o beside a frame where it turns by
-- theta is o cos(theta / 2) from the next segments, so that much is not yet another stretch.
local SEG_CELL = 16
local MEET_OVERLAP = 1.5 -- each side's verge runs this far past where they meet, so no gap opens
local function segGrid(E: Edge): { [number]: { number } }
	local hit = E.cache.sg
	if hit then
		return hit
	end
	local grid: { [number]: { number } } = {}
	local frames = E.frames
	for i = 1, E.n do
		local p, q = frames[i].position, frames[wrap(E, i + 1)].position
		for cx = math.floor(math.min(p.X, q.X) / SEG_CELL), math.floor(math.max(p.X, q.X) / SEG_CELL) do
			for cz = math.floor(math.min(p.Z, q.Z) / SEG_CELL), math.floor(math.max(p.Z, q.Z) / SEG_CELL) do
				local k = cx * 65536 + cz
				local l = grid[k]
				if not l then
					l = {}
					grid[k] = l
				end
				table.insert(l, i)
			end
		end
	end
	E.cache.sg = grid
	return grid
end
local function distLine(E: Edge, x: number, z: number, r: number): number
	local grid = segGrid(E)
	local frames = E.frames
	local best = math.huge
	for cx = math.floor((x - r) / SEG_CELL), math.floor((x + r) / SEG_CELL) do
		for cz = math.floor((z - r) / SEG_CELL), math.floor((z + r) / SEG_CELL) do
			local l = grid[cx * 65536 + cz]
			if l then
				for _, i in l do
					local p, q = frames[i].position, frames[wrap(E, i + 1)].position
					local dx, dz = q.X - p.X, q.Z - p.Z
					local L2 = dx * dx + dz * dz
					local t = if L2 > 0 then math.clamp(((x - p.X) * dx + (z - p.Z) * dz) / L2, 0, 1) else 0
					local ex, ez = p.X + dx * t - x, p.Z + dz * t - z
					best = math.min(best, math.sqrt(ex * ex + ez * ez))
				end
			end
		end
	end
	return best
end
local function reachLimits(E: Edge, side: number): { number }
	local key = "r" .. side
	local hit = E.cache[key]
	if hit then
		return hit
	end
	local n, frames, hw = E.n, E.frames, E.hw
	local far = hw + OUTER + VERGE_W * 2
	local lim = table.create(n, math.huge)
	for i = 1, n do
		local f = frames[i]
		local c = f.curvature
		if c == 0 or (if c > 0 then 1 else -1) == side then
			local a, b = frames[wrap(E, i - 1)].position, frames[wrap(E, i + 1)].position
			local u, v = (f.position - a), (b - f.position)
			local cosT = math.clamp((u.X * v.X + u.Z * v.Z) / math.max(1e-9, math.sqrt((u.X ^ 2 + u.Z ^ 2) * (v.X ^ 2 + v.Z ^ 2))), -1, 1)
			local half = math.cos(math.acos(cosT) / 2)
			local function past(o: number): boolean
				local p = f.position + f.right * (side * o)
				return distLine(E, p.X, p.Z, o + 1) < o * half - 0.02
			end
			if past(far) then
				local lo, hi = 0, far
				for _ = 1, 24 do
					local mid = (lo + hi) / 2
					if past(mid) then
						hi = mid
					else
						lo = mid
					end
				end
				lim[i] = lo + MEET_OVERLAP
			end
		end
	end
	E.cache[key] = lim
	return lim
end
local function reachLimit(E: Edge, i: number, side: number): number
	return reachLimits(E, side)[i]
end

-- Height above the lawn at lateral offset `off` (>= 0, studs from the centreline) beside frame i.
function TrackEdge.groundAt(E: Edge, i: number, side: number, off: number): number
	local hw = E.hw
	if E.dirt then
		local d = off - hw
		if d <= 0 then
			return E.top
		end
		return math.max(0, (E.top + SINK) * (1 - math.min(d, TrackEdge.DIRT_VERGE_W) / TrackEdge.DIRT_VERGE_W) - SINK)
	end
	local w = plateau(E, side)[i]
	local d = off - hw
	if d <= 0 then
		return E.top
	elseif d <= w then
		local seg = if bandEdge(E, i, side) >= d then i else wrap(E, i - 1)
		local edge = bandEdge(E, seg, side)
		return if d <= edge then E.top + LIFT else E.top
	end
	local v = (d - w) / VERGE_W
	return math.max(0, E.top - (E.top + SINK) * math.min(v, 1))
end

-- The surface's local slope across the lap at that point (rise per stud outwards; 0 on flat).
function TrackEdge.slopeAt(E: Edge, i: number, side: number, off: number): number
	local hw = E.hw
	if E.dirt then
		local d = off - hw
		return if d > 0 and d < TrackEdge.DIRT_VERGE_W then -(E.top + SINK) / TrackEdge.DIRT_VERGE_W else 0
	end
	local d = off - hw - plateau(E, side)[i]
	return if d > 0 and d < VERGE_W then -(E.top + SINK) / VERGE_W else 0
end

-- ─────────────────────────────── segments ───────────────────────────────
-- Every chord the racing surface is built on: the decimated keep segments, then n -> 1 (the
-- start line). Each is {ia, ib, steps}; frame ia + s (wrapping) sits `s / steps` along it.
function TrackEdge.segments(E: Edge): { { number } }
	local hit = E.cache.segs
	if hit then
		return hit
	end
	local idx = table.clone(E.keep)
	if idx[#idx] ~= E.n then
		table.insert(idx, E.n)
	end
	local out = {}
	for j = 1, #idx - 1 do
		table.insert(out, { idx[j], idx[j + 1], idx[j + 1] - idx[j] })
	end
	table.insert(out, { E.n, 1, 1 })
	E.cache.segs = out
	return out
end

-- Point `off` studs across (signed, + = right) `u` of the way along the chord fa -> fb, `h` above
-- the lawn. The right vectors are lerped and not renormalised, so at a fixed offset the points lie
-- on straight lines between the frames' own (the chords every strip is built on).
local function at(E: Edge, fa: any, fb: any, u: number, off: number, h: number): Vector3
	local p = fa.position:Lerp(fb.position, u) + fa.right:Lerp(fb.right, u) * off
	return Vector3.new(p.X, E.gy + h, p.Z)
end
TrackEdge.at = at

-- ─────────────────────────────── bands as built ───────────────────────────────
-- Calls fn(fa, fb, u0, u1, i) for every frame step of every chord: frame i -> i + 1 is u0..u1 of
-- the chord fa -> fb.
local function eachStep(E: Edge, fn: (fa: any, fb: any, u0: number, u1: number, i: number) -> ())
	local frames = E.frames
	for _, s in TrackEdge.segments(E) do
		local ia, ib, m = s[1], s[2], s[3]
		local fa, fb = frames[ia], frames[ib]
		for t = 0, m - 1 do
			fn(fa, fb, t / m, (t + 1) / m, wrap(E, ia + t))
		end
	end
end

-- Kerbs: kind "Kerb", one quad per frame step (they alternate red and white by `k`).
function TrackEdge.kerbQuads(E: Edge, emit: Emit)
	local hw, h = E.hw, E.top + LIFT
	eachStep(E, function(fa, fb, u0, u1, i)
		for _, side in { -1, 1 } do
			if TrackEdge.kerbOn(E, i, side) then
				local o1, o2 = side * hw, side * (hw + KERB_W)
				emit(at(E, fa, fb, u0, o1, h), at(E, fa, fb, u0, o2, h), at(E, fa, fb, u1, o2, h), at(E, fa, fb, u1, o1, h), "Kerb", i, 0)
			end
		end
	end)
end

-- Run-off paint (kind "Runoff", per frame step, striped by `k`) or gravel (kind "Gravel", merged
-- along each chord) on the outside of the fast corners: from the kerb line out to OUTER, split at
-- SPLIT when both are bought.
function TrackEdge.bandQuads(E: Edge, gravel: boolean, emit: Emit)
	local hw, h = E.hw, E.top + LIFT
	local inner = if gravel then (if E.runoff then SPLIT else KERB_W) else KERB_W
	local outer = if gravel then OUTER else (if E.gravel then SPLIT else OUTER)
	if gravel and not E.gravel or not gravel and not E.runoff then
		return
	end
	local frames = E.frames
	for _, s in TrackEdge.segments(E) do
		local ia, ib, m = s[1], s[2], s[3]
		local fa, fb = frames[ia], frames[ib]
		for _, side in { -1, 1 } do
			local o1, o2 = side * (hw + inner), side * (hw + outer)
			local run: number? = nil -- gravel: first step of the current run
			for t = 0, m do
				local i = wrap(E, ia + t)
				local on = t < m and TrackEdge.outerOn(E, i, side)
				if gravel then
					if on and run == nil then
						run = t
					elseif not on and run then
						local r = run :: number
						local u0, u1 = r / m, t / m
						emit(at(E, fa, fb, u0, o1, h), at(E, fa, fb, u0, o2, h), at(E, fa, fb, u1, o2, h), at(E, fa, fb, u1, o1, h), "Gravel", wrap(E, ia + r), 0)
						run = nil
					end
				elseif on then
					local u0, u1 = t / m, (t + 1) / m
					emit(at(E, fa, fb, u0, o1, h), at(E, fa, fb, u0, o2, h), at(E, fa, fb, u1, o2, h), at(E, fa, fb, u1, o1, h), "Runoff", i, 0)
				end
			end
		end
	end
end

-- ─────────────────────────────── shoulder and verge (asphalt tiers) ───────────────────────────────
type Cut = { u: number, w: number, lane: number, x: number?, vw: number }

-- Plot-local X at `u` along the chord fa -> fb when that point is on the main straight (else nil).
-- The pit lane (Build/Trackside) is placed in plot coordinates, so its outline is cut against the
-- chord the shoulder is built on, not against the frames (a long chord's steps are not exactly at
-- its frames).
local function chordX(E: Edge, fa: any, fb: any, u: number): number?
	local l = E.origin:PointToObjectSpace(fa.position:Lerp(fb.position, u))
	if math.abs(l.Z - E.mainZ) < 0.5 then
		return l.X
	end
	return nil
end

-- The verge's width beside the pit lane: VERGE_W along the lane's outer edge onto the paddock
-- (it runs with the lap there). Beside the entry and exit tapers their outer edge runs across the
-- lap at PIT_DEPTH over PIT_TAPER, so the verge is widened to keep its fall at VERGE_W measured
-- square to that edge; it eases between the two over PIT_EASE studs before the lane's corner and
-- past the taper's tip, so its foot never jumps.
local PIT_EASE = 12
local PIT_VERGE_W = VERGE_W * math.sqrt(1 + (PIT_DEPTH / PIT_TAPER) ^ 2)
local function pitVergeW(E: Edge, x: number?): number
	if x == nil then
		return VERGE_W
	end
	local ax = math.abs(x)
	local tip = E.pitHalf + PIT_TAPER
	if ax <= E.pitHalf - PIT_EASE then
		return VERGE_W
	elseif ax < E.pitHalf then
		return VERGE_W + (PIT_VERGE_W - VERGE_W) * (ax - (E.pitHalf - PIT_EASE)) / PIT_EASE
	elseif ax <= tip then
		return PIT_VERGE_W
	elseif ax < tip + PIT_EASE then
		return PIT_VERGE_W + (VERGE_W - PIT_VERGE_W) * (ax - tip) / PIT_EASE
	end
	return VERGE_W
end

-- The plateau along one frame step on `side`, as cut points u0..u1 of its chord: the band taper
-- lerped between the two frames, the pit lane's own outline (exact at its corners) and the
-- points where one overtakes the other, so that between two cuts the plateau edge is straight.
local function stepCuts(E: Edge, fa: any, fb: any, u0: number, u1: number, i: number, side: number): { Cut }
	local w = plateau(E, side)
	local w0, w1 = w[i], w[wrap(E, i + 1)]
	local laneOn = E.pit and side == -1
	local x0: number?, x1: number? = nil, nil
	if laneOn then
		x0, x1 = chordX(E, fa, fb, u0), chordX(E, fa, fb, u1)
	end
	local us = { u0, u1 }
	if x0 and x1 and math.abs(x1 - x0) > 1e-6 then
		local a, b = x0 :: number, x1 :: number
		local tip = E.pitHalf + PIT_TAPER
		local ease = E.pitHalf - PIT_EASE
		for _, xb in { -tip - PIT_EASE, -tip, -E.pitHalf, -ease, ease, E.pitHalf, tip, tip + PIT_EASE } do
			local t = (xb - a) / (b - a)
			if t > 1e-6 and t < 1 - 1e-6 then
				table.insert(us, u0 + (u1 - u0) * t)
			end
		end
	end
	table.sort(us)
	local function eval(u: number): Cut
		local t = if u1 > u0 then (u - u0) / (u1 - u0) else 0
		local lane, x = 0, nil
		if x0 and x1 then
			x = x0 + (x1 - x0) * t
			lane = pitWidth(E, x :: number)
		end
		return { u = u, w = w0 + (w1 - w0) * t, lane = lane, x = x, vw = pitVergeW(E, x) }
	end
	local cuts: { Cut } = { eval(us[1]) }
	for k = 2, #us do
		local a, b = cuts[#cuts], eval(us[k])
		-- the taper and the lane outline cross between a and b: cut there too
		local da, db = a.w - a.lane, b.w - b.lane
		if da * db < 0 then
			local t = da / (da - db)
			table.insert(cuts, eval(a.u + (b.u - a.u) * t))
		end
		table.insert(cuts, b)
	end
	return cuts
end

-- Tilt of the triangle a, b, c from level, in degrees (0 when degenerate).
local function tilt(a: Vector3, b: Vector3, c: Vector3): number
	local n = (b - a):Cross(c - a)
	local m = n.Magnitude
	if m < 1e-9 then
		return 0
	end
	return math.deg(math.acos(math.min(1, math.abs(n.Y) / m)))
end

-- A verge quad, split along whichever diagonal leaves the gentler triangles (Geometry.quad splits
-- p1..p4 along p1 - p3, so the other split is emitted as p2, p3, p4, p1).
function TrackEdge.emitVerge(emit: Emit, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, k: number)
	-- where the verge closes to a point (two corners together) it is one triangle, emitted as
	-- (a, b, c, c) so no sliver is left between the two that meet
	local ps = { p1, p2, p3, p4 }
	for j = 1, 4 do
		if (ps[j] - ps[j % 4 + 1]).Magnitude < 1e-3 then
			local a, b, c = ps[j % 4 + 1], ps[(j + 1) % 4 + 1], ps[(j + 2) % 4 + 1]
			if tilt(a, b, c) > 0 then
				emit(a, b, c, c, "Verge", k, 0)
			end
			return
		end
	end
	local a = math.max(tilt(p1, p2, p3), tilt(p1, p3, p4))
	local b = math.max(tilt(p2, p3, p4), tilt(p2, p4, p1))
	if b < a - 1e-6 then
		emit(p2, p3, p4, p1, "Verge", k, 0)
	else
		emit(p1, p2, p3, p4, "Verge", k, 0)
	end
end

-- The grass shoulder (kind "Fill", level with the track) where the plateau has no band or lane,
-- and the verge (kind "Verge") past it, for every chord on both sides. Steps with the same
-- straight profile along a chord are merged into one quad.
function TrackEdge.vergeQuads(E: Edge, emit: Emit)
	local hw, top = E.hw, E.top
	local frames = E.frames
	for _, s in TrackEdge.segments(E) do
		local ia, ib, m = s[1], s[2], s[3]
		local fa, fb = frames[ia], frames[ib]
		for _, side in { -1, 1 } do
			local function pt(u: number, o: number, h: number): Vector3
				return at(E, fa, fb, u, side * (hw + o), h)
			end
			-- pending merged verge quad: {u0, plateau, verge width, k}
			local pend: { number }? = nil
			local function flush(u1: number)
				local p = pend
				if p then
					local u0, w, vw = p[1], p[2], p[3]
					TrackEdge.emitVerge(emit, pt(u0, w, top), pt(u0, w + vw, -SINK), pt(u1, w + vw, -SINK), pt(u1, w, top), p[4])
					pend = nil
				end
			end
			for t = 0, m - 1 do
				local i = wrap(E, ia + t)
				local u0, u1 = t / m, (t + 1) / m
				local kerb, outer = TrackEdge.kerbOn(E, i, side), TrackEdge.outerOn(E, i, side)
				local lim0, lim1 = reachLimit(E, i, side), reachLimit(E, wrap(E, i + 1), side)
				local cuts = stepCuts(E, fa, fb, u0, u1, i, side)
				for c = 1, #cuts - 1 do
					local A, B = cuts[c], cuts[c + 1]
					local ua, ub = A.u, B.u
					if ub - ua > 1e-9 then
						local function fill(oa1: number, oa2: number, ob1: number, ob2: number)
							emit(pt(ua, oa1, top), pt(ua, oa2, top), pt(ub, ob2, top), pt(ub, ob1, top), "Fill", i, 0)
						end
						local pa, pb = math.max(A.w, A.lane), math.max(B.w, B.lane)
						-- shoulder: from what the bands or the lane cover out to the plateau's edge
						local ea: number, eb: number
						if A.lane > 0 or B.lane > 0 then
							ea, eb = A.lane, B.lane
						else
							if outer and not kerb then
								fill(0, KERB_W, 0, KERB_W)
							end
							local e = if outer then OUTER elseif kerb then KERB_W else 0
							ea, eb = e, e
						end
						if pa - ea > 1e-3 or pb - eb > 1e-3 then
							fill(ea, pa, eb, pb)
						end
						-- verge: from the plateau's edge (the lane's outer edge beside the pit lane) to the lawn
						local la = lim0 + (lim1 - lim0) * ((ua - u0) / (u1 - u0))
						local lb = lim0 + (lim1 - lim0) * ((ub - u0) / (u1 - u0))
						if la ~= la then
							la = math.huge -- huge + (huge - huge) * t
						end
						if lb ~= lb then
							lb = math.huge
						end
						local va, vb = A.vw, B.vw
						local clamped = hw + pa + va > la or hw + pb + vb > lb
						if clamped then
							flush(ua)
							-- inside a tight bend: stop where the offsets meet, at the verge's height there
							local function foot(p: number, vw: number, lim: number): (number, number)
								local o = math.min(hw + p + vw, lim)
								local d = math.max(0, o - hw - p)
								return o - hw, top - (top + SINK) * d / vw
							end
							local fa1, ha = foot(pa, va, la)
							local fb1, hb = foot(pb, vb, lb)
							local ia1, ib1 = math.min(pa, la - hw), math.min(pb, lb - hw)
							TrackEdge.emitVerge(emit, pt(ua, ia1, top), pt(ua, fa1, ha), pt(ub, fb1, hb), pt(ub, ib1, top), i)
						elseif math.abs(pb - pa) < 1e-6 and math.abs(vb - va) < 1e-6 then
							-- a straight profile: start a quad, or let the pending one run on
							local p = pend
							if not (p and math.abs(pa - p[2]) < 1e-6 and math.abs(va - p[3]) < 1e-6) then
								flush(ua)
								pend = { ua, pa, va, i }
							end
						else
							flush(ua)
							TrackEdge.emitVerge(emit, pt(ua, pa, top), pt(ua, pa + va, -SINK), pt(ub, pb + vb, -SINK), pt(ub, pb, top), i)
						end
					end
				end
			end
			flush(1)
		end
	end
end

-- The pit lane's surface (kind "Lane", level with the track; Build/Trackside builds it from these):
-- side -1 of the main straight, PIT_DEPTH past the track edge over plot-local X -pitHalf..pitHalf
-- and tapering to the track edge over PIT_TAPER at each end. It is built on the same chords as the
-- track and the shoulder beside it, so lane, track and verge share their edges exactly.
function TrackEdge.laneQuads(E: Edge, emit: Emit)
	if not E.pit then
		return
	end
	local hw, top = E.hw, E.top
	local frames = E.frames
	for _, s in TrackEdge.segments(E) do
		local ia, m = s[1], s[3]
		local fa, fb = frames[ia], frames[s[2]]
		-- pending run of constant width: {u0, width, k}
		local pend: { number }? = nil
		local function flush(u1: number)
			local p = pend
			if p then
				emit(at(E, fa, fb, p[1], -hw, top), at(E, fa, fb, p[1], -(hw + p[2]), top), at(E, fa, fb, u1, -(hw + p[2]), top), at(E, fa, fb, u1, -hw, top), "Lane", p[3], 0)
				pend = nil
			end
		end
		for t = 0, m - 1 do
			local i = wrap(E, ia + t)
			local cuts = stepCuts(E, fa, fb, t / m, (t + 1) / m, i, -1)
			for c = 1, #cuts - 1 do
				local A, B = cuts[c], cuts[c + 1]
				if B.u - A.u > 1e-9 then
					local p = pend
					if A.lane > 0 and math.abs(B.lane - A.lane) < 1e-6 then
						if not (p and math.abs(p[2] - A.lane) < 1e-6) then
							flush(A.u)
							pend = { A.u, A.lane, i }
						end
					else
						flush(A.u)
						if A.lane > 0 or B.lane > 0 then
							emit(at(E, fa, fb, A.u, -hw, top), at(E, fa, fb, A.u, -(hw + A.lane), top), at(E, fa, fb, B.u, -(hw + B.lane), top), at(E, fa, fb, B.u, -hw, top), "Lane", i, 0)
						end
					end
				end
			end
		end
		flush(1)
	end
end

-- ─────────────────────────────── Dirt Track verge and berms (tier 0) ───────────────────────────────
-- The crest's share of the full berm per frame (0 = no berm there), fading in and out over four
-- frames.
function TrackEdge.bermShares(E: Edge): { number }
	local hit = E.cache.berm
	if hit then
		return hit
	end
	local frames = E.frames
	local n = E.n
	local hw = E.hw
	local a = E.a
	local tight = table.create(n, false)
	for i = 1, n do
		local s = 0
		for o = -2, 2 do
			s += frames[((i - 1 + o) % n) + 1].curvature
		end
		tight[i] = math.abs(s / 5) > 1 / 17
	end
	local out = table.create(n, 0)
	for i = 1, n do
		local w = 0
		for o = -4, 4 do
			if tight[((i - 1 + o) % n) + 1] then
				w = math.max(w, 1 - math.abs(o) / 5)
			end
		end
		-- clear of the rest of the lap out to where this frame's bank reaches
		if w > 0 and clear(E, i, a.outside[i] * (hw + TrackEdge.DIRT_VERGE_W + (TrackEdge.BERM_FOOT - TrackEdge.DIRT_VERGE_W) * w)) then
			out[i] = w
		end
	end
	E.cache.berm = out
	return out
end

-- The Dirt Track verge on `side` between frames fa and fb: kinds "VergeDirt" and "VergeGrass".
-- Given the frames' indices ia < ib, it becomes a berm wherever bermShares puts one on this side:
-- the chord is cut at every frame in between and each cut gets the cross-section for that frame's
-- share (kinds "BermDirt" and "BermGrass", `x` the mean share of the quad's two ends).
function TrackEdge.dirtVerge(E: Edge, emit: Emit, fa: any, fb: any, side: number, ia: number?, ib: number?)
	local hw = E.hw
	local gy = E.gy
	local W = TrackEdge.DIRT_VERGE_W
	local drop = fa.position.Y - gy + SINK
	local k0 = ia or 0
	-- the point `d` studs past the edge and `z` above the dirt, `u` of the way from fa to fb (the
	-- right vectors are lerped and not renormalised, so the points stay on the chord's quads)
	local function pt(u: number, d: number, z: number): Vector3
		return fa.position:Lerp(fb.position, u) + fa.right:Lerp(fb.right, u) * (side * (hw + d)) + Vector3.new(0, z, 0)
	end
	local function plain(u0: number, u1: number)
		local dd, zd = W * TrackEdge.DIRT_SHARE, -drop * TrackEdge.DIRT_SHARE
		emit(pt(u0, 0, 0), pt(u0, dd, zd), pt(u1, dd, zd), pt(u1, 0, 0), "VergeDirt", k0, 0)
		emit(pt(u0, dd, zd), pt(u0, W, -drop), pt(u1, W, -drop), pt(u1, dd, zd), "VergeGrass", k0, 0)
	end
	local rise: { number } = {}
	local hasBerm = false
	if ia and ib then
		local share = TrackEdge.bermShares(E)
		for i = ia, ib do
			local s = if E.a.outside[i] == side then share[i] else 0
			rise[i - ia + 1] = s
			hasBerm = hasBerm or s > 0
		end
	end
	if not hasBerm then
		plain(0, 1)
		return
	end
	local BERM, VERGE_AT = TrackEdge.BERM, TrackEdge.VERGE_AT
	-- cross-section point k (0 = the dirt edge) at u with share s
	local function point(u: number, s: number, k: number): Vector3
		if k == 0 then
			return pt(u, 0, 0)
		end
		local y = fa.position.Y + (fb.position.Y - fa.position.Y) * u
		local vd = VERGE_AT[k]
		local vz = -drop * vd / W
		local bd, bz = BERM[k][1], gy + BERM[k][2] - y
		return pt(u, vd + (bd - vd) * s, vz + (bz - vz) * s)
	end
	local m = #rise - 1
	local from: number? = nil -- start of a run of plain verge
	for k = 1, m do
		local u0, u1, s0, s1 = (k - 1) / m, k / m, rise[k], rise[k + 1]
		if s0 == 0 and s1 == 0 then
			from = from or u0
		else
			if from then
				plain(from, u0)
				from = nil
			end
			for t = 1, #BERM do
				local kind = if t <= TrackEdge.BERM_DIRT then "BermDirt" else "BermGrass"
				emit(point(u0, s0, t - 1), point(u0, s0, t), point(u1, s1, t), point(u1, s1, t - 1), kind, k0 + k - 1, (s0 + s1) / 2)
			end
		end
	end
	if from then
		plain(from, 1)
	end
end

return TrackEdge
