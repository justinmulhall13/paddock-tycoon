--!strict
--!native
-- Emberfrost Island: the roads builder (island spec §1.4 seam, §3.5 pads, §3.6 junctions, §3.7 part
-- rules, §3.8 signs and furniture). One call from IslandBuild:
--
--   Roads.build(parent, sliceMs): Model   "Roads" under parent, built nearest the hub first; it
--                                         yields (task.wait) whenever sliceMs of work has run
--
-- What it makes (all anchored; every 64-stud road piece is one Atomic model):
--   Plazas       West Gate and East Gate: 64 x 64 Concrete deck tiles with a darker 2-wide border on
--                the 1.55 % cross-fall (5.0 at the quay, 8.0 at the Bayshore edge), the Slate quay
--                and end walls down to -26, the quay rail with its CarBarrier (open only at the two
--                footbridge mouths: 3 bollards, a CarBarrier in each gap), 8 painted spawn bays,
--                8 lamps and the gate sign, two gatehouse kiosks, 10 planters and 6 more lamps
--   Footbridges  the four walkers' spans from the hub quay cap (x 1042, deck 0) to the plaza quay
--                face (x 1328, deck 5): WoodPlanks deck, 2 steel girders, 5 pile bents, glass rails
--   Pads         the seven pads outside their landmarks rectangles: asphalt slab, kerb ring and
--                skirt (open at road mouths), skirt corners, guard rails with their CarBarrier where
--                the ground falls away from an edge, parking bays, 4 lamps, the name sign
--   <roadId>     every paved road in pieces <roadId>_<k> (stations 64 (k - 1) .. 64 k):
--                asphalt slab, flush kerbs (white and grey in hairpins), skirt wedges, the dashed
--                centre line; tee mouths (kerb gap filled with asphalt fans) and r 20 corner flares;
--                a trail's mouth gets an apron up to the kerb; guard rails with their CarBarrier
--                where the ground falls away, on hairpin and tight-curve outsides (with chevron
--                boards) and on both causeways, and at both sides of every viaduct and arch end,
--                turned in to the deck's own inner face (see RAIL_TURN); crib walls
--                (IslandShape.wallAt); viaducts (deck, parapets, box girder, piers, abutments);
--                Glasswater rock armour; the lava causeway lamps; direction, region and structure
--                signs (a turnoff names where the branch ends, or its Island.SignDestinations name:
--                the Crater Road's say Mount Emberhold; direction and region signs on the right of
--                travel). The centre-line dashes and the chevron
--                bars carry the NightNeon tag, so at night (Controllers/DayNight) they glow and
--                show the way between the lamps.
--
-- Surfaces follow RoadPath: joints sit at stations chosen by the chord rule (Island.RoadBuild), on
-- radial lines, except inside a plain arc, where rectangles (one Part a strip) alternate with
-- trapezoids between joint lines square to the rectangles (the trapezoids are all one length, so the
-- joint lines' lateral scale closes back to 1 at the arc's ends). Every corner is on
-- RoadPath.surfaceY; a strip's near corners are exact and its far corners move vertically by at most
-- SURF_TOL to keep it one plane (past that it is two exact triangles; where those two would fold by
-- more than the class fold, as on a graded curve's twist or a tee warp, the strip is split across
-- the road into up to RoadBuild.maxSplit strips, their corners on the straight joint edges between
-- the exact corners), so every joint edge is straight on both sides, no joint steps more than
-- SURF_TOL and no two strips overlap. A branch's end edge at a flared tee and its mouth's corners
-- lie on the through road's surface, and the corner flares follow the kerb lines' bends. Inside a
-- vertical curve the chord is fold * R, at least RoadBuild.minVChord. The terrain
-- (IslandShape.sample) sits 1.5 under every slab top and 0.3 under every skirt. Once a road's
-- pieces are built, runs of asphalt, kerb and skirt strips that each came out as one box in one
-- plane and line are merged into one Part (mergeRuns).
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Island = require(Shared.Config.Island)
local RoadPath = require(Shared.Island.RoadPath)
local IslandShape = require(Shared.Island.IslandShape)

type Path = RoadPath.Path
type Structure = RoadPath.Structure
type Props = Geometry.PartProps

local Roads = {}

-- Sizes and part props: RoadsParts/Style.
local Style = require(script.Parent.RoadsParts.Style)
local RB = Style.RB
local V = Style.V
local UP = Style.UP
local PIECE = Style.PIECE
local SLAB = Style.SLAB
local KERB_SINK = Style.KERB_SINK
local SURF_TOL = Style.SURF_TOL
local HIDDEN_TOL = Style.HIDDEN_TOL
local SKIRT_W = Style.SKIRT_W
local SKIRT_TOP = Style.SKIRT_TOP
local SKIRT_DROP = Style.SKIRT_DROP
local SKIRT_T = Style.SKIRT_T
local SKIRT_CORNER_SINK = Style.SKIRT_CORNER_SINK
local SKIRT_BURIED = Style.SKIRT_BURIED
local FLARE_R = Style.FLARE_R
local DASH_W = Style.DASH_W
local DASH_T = Style.DASH_T
local DASH_PROUD = Style.DASH_PROUD
local DASH_EVERY = Style.DASH_EVERY
local DASH = Style.DASH
local BEAM_E = Style.BEAM_E
local BEAM_W = Style.BEAM_W
local BAR_W = Style.BAR_W
local BAR_Y = Style.BAR_Y
local BAR_H = Style.BAR_H
local PARAPET_H = Style.PARAPET_H
local PARAPET_W = Style.PARAPET_W
local PARAPET_LIP = Style.PARAPET_LIP
local GIRDER_TOP = Style.GIRDER_TOP
local GIRDER_T = Style.GIRDER_T
local ABUT = Style.ABUT
local ABUT_REACH = Style.ABUT_REACH
local RAIL_OVERLAP = Style.RAIL_OVERLAP
local RAIL_TURN = Style.RAIL_TURN
local RAIL_LEAD = Style.RAIL_LEAD
local TRAIL_ROOM = Style.TRAIL_ROOM
local RAIL_TURN_MIN = Style.RAIL_TURN_MIN
local MAT = Style.MAT
local rgb = Style.rgb
local ASPHALT = Style.ASPHALT
local MOUTH = Style.MOUTH
local KERB = Style.KERB
local KERB_WHITE = Style.KERB_WHITE
local KERB_GREY = Style.KERB_GREY
local SKIRT = Style.SKIRT
local FLARE = Style.FLARE
local LINE = Style.LINE
local COLLIDER = Style.COLLIDER
local PARAPET = Style.PARAPET
local GIRDER = Style.GIRDER
local TRAIL_APRON = Style.TRAIL_APRON
local TRAIL_APRON_SINK = Style.TRAIL_APRON_SINK
local TRAIL_APRON_T = Style.TRAIL_APRON_T
local trailApron = Style.trailApron

-- ---------------------------------------------------------------------------------------------
-- Geometry helpers
-- ---------------------------------------------------------------------------------------------
local function flatLen(v: Vector3): number
	return math.sqrt(v.X * v.X + v.Z * v.Z)
end

-- y of the plane through p1, p2, p3 above (x, z); nil if that plane is (nearly) vertical
local function planeY(p1: Vector3, p2: Vector3, p3: Vector3, x: number, z: number): number?
	local n = (p2 - p1):Cross(p3 - p1)
	if math.abs(n.Y) < 1e-9 * n.Magnitude + 1e-12 then
		return nil
	end
	return p1.Y - (n.X * (x - p1.X) + n.Z * (z - p1.Z)) / n.Y
end

-- Parts made by the strip builders below (rect, trapezoid, triangle), and the last box Part among
-- them: segment() reads them to note the kerbs, skirts and asphalt strips that came out as one box
-- Part each (see mergeRuns)
local made = 0
local lastBox: Part? = nil
local function rect(m: Instance, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, thick: number, props: Props)
	lastBox = Geometry.rect(m, p1, p2, p3, p4, thick, props)
	made += 1
end

-- A planar trapezoid whose sides q1 -> q4 and q2 -> q3 are parallel (same direction): one Part over
-- their overlap and a right wedge at each end where one side runs past the other (a sheared or
-- tapered strip is never split into triangles). False if the overlap is too short.
local function trapezoid(m: Instance, q1: Vector3, q2: Vector3, q3: Vector3, q4: Vector3, thick: number, props: Props): boolean
	local P = q4 - q1
	local lP = P.Magnitude
	local u = P / lP
	local s2 = (q2 - q1):Dot(u)
	local s3 = (q3 - q1):Dot(u)
	local w = (q2 - q1) - u * s2
	local o0, o1 = math.max(0, s2), math.min(lP, s3)
	if o1 - o0 < 0.05 or w.Magnitude < 0.02 then
		return false
	end
	local A0, A1 = q1 + u * o0, q1 + u * o1
	rect(m, A0, A0 + w, A1 + w, A1, thick, props)
	if math.abs(s2) > 1e-3 then
		made += 1
	end
	if math.abs(s3 - lP) > 1e-3 then
		made += 1
	end
	if s2 > 1e-3 then
		Geometry.rightWedge(m, A0, q2, q1, thick, props)
	elseif s2 < -1e-3 then
		Geometry.rightWedge(m, q1 + w, q1, q2, thick, props)
	end
	if s3 < lP - 1e-3 then
		Geometry.rightWedge(m, A1, q3, q4, thick, props)
	elseif s3 > lP + 1e-3 then
		Geometry.rightWedge(m, q4 + w, q4, q3, thick, props)
	end
	return true
end

-- the lowest the engine can mesh the terrain at (x, z): the lower of the two triangulations (one per
-- cell diagonal) of the column centres (4k + 2) of IslandShape.sample, which the terrain generator
-- writes per column (cached per column). The bilinear surface lies between the two.
local columnCache: { [number]: number } = {}
local columnCount = 0
local function columnH(i: number, k: number): number
	local key = (i + 4096) * 8192 + (k + 4096)
	local h = columnCache[key]
	if h == nil then
		h = IslandShape.sample(4 * i + 2, 4 * k + 2)
		if columnCount >= 50000 then
			table.clear(columnCache)
			columnCount = 0
		end
		columnCache[key] = h
		columnCount += 1
	end
	return h
end
local function groundAt(x: number, z: number): number
	local fx, fz = (x - 2) / 4, (z - 2) / 4
	local i, k = math.floor(fx), math.floor(fz)
	local u, v = fx - i, fz - k
	local a, b = columnH(i, k), columnH(i + 1, k)
	local c, d = columnH(i, k + 1), columnH(i + 1, k + 1)
	-- the cell split along its a-d diagonal, and along its b-c diagonal
	local ad = if u >= v then a + (b - a) * u + (d - b) * v else a + (c - a) * v + (d - c) * u
	local bc = if u + v <= 1 then a + (b - a) * u + (c - a) * v else d + (c - d) * (1 - u) + (b - d) * (1 - v)
	return math.min(ad, bc)
end

-- the triangle a b c (a top face) lies everywhere at least SKIRT_BURIED under the ground: its
-- corners, then a lattice over it (about one point per stud)
local function buried(a: Vector3, b: Vector3, c: Vector3): boolean
	for _, v in { a, b, c } do
		if v.Y > groundAt(v.X, v.Z) - SKIRT_BURIED then
			return false
		end
	end
	local n = math.clamp(math.ceil(math.max(flatLen(b - a), flatLen(c - a))), 1, 16)
	for i = 0, n do
		for j = 0, n - i do
			local p = a + (b - a) * ((i + 0.3) / (n + 1)) + (c - a) * ((j + 0.3) / (n + 1))
			if p.Y > groundAt(p.X, p.Z) - SKIRT_BURIED then
				return false
			end
		end
	end
	return true
end

-- Geometry.triangle, except that a skirt's wedge buried in the ground is left out (SKIRT_BURIED)
local function triangle(m: Instance, a: Vector3, b: Vector3, c: Vector3, thick: number, props: Props)
	local w1, w2 = Geometry.triangle(m, a, b, c, thick, props)
	made += 2
	if props ~= SKIRT or (w1 == nil and w2 == nil) then
		return
	end
	-- the halves as Geometry.triangle splits them: the longest side is b c, cut at the foot of the
	-- height from a; w1 is a b foot, w2 is a c foot
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	local back = (c - b).Unit
	local foot = b + back * (a - b):Dot(back)
	if w1 ~= nil and buried(a, b, foot) then
		w1:Destroy()
	end
	if w2 ~= nil and buried(a, c, foot) then
		w2:Destroy()
	end
end

-- One planar quad p1..p4 (loop order), top face on it and `thick` below: a trapezoid (either pair
-- of sides parallel, a corner at most PAR_TOL off) is a Part and up to two right wedges, anything
-- else two exact triangles.
local PAR_TOL = 0.005
local function planar(m: Instance, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, thick: number, props: Props)
	for rot = 0, 1 do
		local q1, q2, q3, q4 = p1, p2, p3, p4
		if rot == 1 then
			q1, q2, q3, q4 = p2, p3, p4, p1
		end
		local P, Q = q4 - q1, q3 - q2
		local lP, lQ = P.Magnitude, Q.Magnitude
		if lP > 1e-3 and lQ > 1e-3 and P:Dot(Q) > 0 then
			local u = P / lP
			local off = Q - u * Q:Dot(u)
			if off.Magnitude <= PAR_TOL then
				-- the longer parallel side first, so the overlap is the shorter one's whole length
				if lQ > lP then
					q1, q2, q3, q4 = q2, q1, q4, q3
				end
				if trapezoid(m, q1, q2, q3, q4, thick, props) then
					return
				end
			end
		end
	end
	triangle(m, p1, p2, p3, thick, props)
	triangle(m, p1, p3, p4, thick, props)
end

-- A strip between cross-sections A (a1 inner, a2 outer) and B (b1 inner, b2 outer), top face on the
-- corners. a1 and a2 are exact. With `split` both far corners are fitted to the plane through a1, a2
-- and the middle of b1 b2 (the road surface: a helical twist is shared by both edges); otherwise b1
-- is kept (it is the neighbouring strip's edge as built) and b2 is fitted. A far corner moves
-- vertically by tol at most; past that the strip is two exact triangles. Returns the far corners as
-- built and whether the strip is one plane.
local function fitStrip(a1: Vector3, a2: Vector3, b2: Vector3, b1: Vector3, tol: number, split: boolean): (Vector3, Vector3, boolean)
	local ref = if split then (b1 + b2) / 2 else b1
	local y1 = planeY(a1, a2, ref, b1.X, b1.Z)
	local y2 = planeY(a1, a2, ref, b2.X, b2.Z)
	if y1 ~= nil and y2 ~= nil and math.abs(y1 - b1.Y) <= tol and math.abs(y2 - b2.Y) <= tol then
		return V(b1.X, y1, b1.Z), V(b2.X, y2, b2.Z), true
	end
	return b1, b2, false
end

local function buildStrip(m: Instance, a1: Vector3, a2: Vector3, c2: Vector3, c1: Vector3, flat: boolean, thick: number, props: Props)
	if flat then
		planar(m, a1, a2, c2, c1, thick, props)
	else
		triangle(m, a1, a2, c2, thick, props)
		triangle(m, a1, c2, c1, thick, props)
	end
end

-- How many strips across the road a non-planar strip a1 a2 c2 c1 takes: its two exact triangles
-- (a1 a2 c2 and a1 c2 c1) fold along the diagonal by about the twist times the width, so a strip
-- whose fold is over RB.splitFold of the class fold is split into enough narrower ones (up to
-- RB.maxSplit) to bring it under.
local function splitCount(a1: Vector3, a2: Vector3, c2: Vector3, c1: Vector3, fold: number): number
	local n1 = (a2 - a1):Cross(c2 - a1)
	local n2 = (c2 - a1):Cross(c1 - a1)
	if n1.Magnitude < 1e-9 or n2.Magnitude < 1e-9 then
		return 1
	end
	local crease = math.acos(math.clamp(n1.Unit:Dot(n2.Unit), -1, 1))
	return math.clamp(math.ceil(crease / (fold * RB.splitFold)), 1, RB.maxSplit)
end

local function strip(
	m: Instance,
	a1: Vector3,
	a2: Vector3,
	b2: Vector3,
	b1: Vector3,
	thick: number,
	props: Props,
	tol: number,
	split: boolean
): (Vector3, Vector3, boolean)
	local c1, c2, flat = fitStrip(a1, a2, b2, b1, tol, split)
	buildStrip(m, a1, a2, c2, c1, flat, thick, props)
	return c1, c2, flat
end

-- The rectangle on the edge a1 -> b1 reaching toward a2, its far side squared off to that edge:
-- returns its corners beside a1 and b1.
local function squareRect(a1: Vector3, b1: Vector3, a2: Vector3): (Vector3, Vector3)
	local d = (b1 - a1).Unit
	local c = a2 - a1
	local w = c - d * c:Dot(d)
	return a1 + w, b1 + w
end

-- A skirt strip on a straight: a rectangle on the inner edge a1 -> b1 (as built), reaching `drop`
-- (the exact outward offset at the near end) squared off to that edge, so it is one Part.
local function squareStrip(m: Instance, a1: Vector3, b1: Vector3, drop: Vector3, thick: number, props: Props)
	local d = (b1 - a1).Unit
	local w = drop - d * drop:Dot(d)
	rect(m, a1, a1 + w, b1 + w, b1, thick, props)
end

-- Beams, columns, models, lamps and the sign boards: RoadsParts/Fixtures.
local Fixtures = require(script.Parent.RoadsParts.Fixtures)
local beam = Fixtures.beam
local model = Fixtures.model
local neon = Fixtures.neon
local lamp = Fixtures.lamp

-- Stations and the network types: RoadsParts/Stations.
local Stations = require(script.Parent.RoadsParts.Stations)
type BranchEnd = Stations.BranchEnd
type Info = Stations.Info
type Joint = Stations.Joint
type Mouth = Stations.Mouth
type RailRun = Stations.RailRun
type Range = Stations.Range
type SegPlan = Stations.SegPlan
local sta = Stations.sta
local at = Stations.at
local atH = Stations.atH
local project = Stations.project
local surfY = Stations.surfY
local nearestStation = Stations.nearestStation
local vCurveR = Stations.vCurveR
local inHairpin = Stations.inHairpin

local infos: { [string]: Info } = {}
local infoList: { Info } = {}
local padMouths: { [string]: { { edge: string, off: number, w: number, skirtW: number, bridge: string? } } } = {}
local mouthCircles: { { number } } = {} -- x, z, r: crib walls stay out of tee mouths

local function endName(info: Info, atEnd: boolean): string
	local rec = if atEnd then info.def.to else info.def.from
	if rec.kind == "pad" then
		for _, pd in Island.Pads do
			if pd.id == rec.pad then
				return pd.name
			end
		end
	end
	local p = info.path
	local x, z = RoadPath.planAt(p, if atEnd then p.length else 0)
	for _, g in Island.Gates do
		if math.abs(x - g.sign * 1540) < 120 and math.abs(z) < 120 then
			return g.name
		end
	end
	local through = RoadPath.get(rec.road)
	return if through then through.name else p.name
end

local function setup()
	table.clear(infos)
	table.clear(infoList)
	table.clear(padMouths)
	table.clear(mouthCircles)
	local data = RoadPath.data()
	local defs: { [string]: any } = {}
	for _, d in data.Roads do
		defs[d.id] = d
	end
	for _, p in RoadPath.all() do
		local info: Info = {
			path = p,
			def = defs[p.id],
			cls = Island.RoadClasses[p.class],
			mouths = {},
			ends = {},
			padStart = defs[p.id].from.kind == "pad",
			padEnd = defs[p.id].to.kind == "pad",
			plaza = nil,
			lava = nil,
			joints = {},
			kinds = {},
			jrot = {},
			J = {},
			seg = {},
			rails = { [-1] = {}, [1] = {} },
			walls = { [-1] = {}, [1] = {} },
			root = nil,
			pieces = {},
			boxes = {},
		}
		infos[p.id] = info
		table.insert(infoList, info)
	end
	for _, j in data.Junctions do
		local branch = RoadPath.get(j.branch) :: Path
		local atEnd = j.at == "end"
		local sb = if atEnd then branch.length else 0
		if j.kind == "tee" then
			local through = RoadPath.get(j.road) :: Path
			local bt = sta(branch, sb)
			local hb = branch.width / 2 + branch.kerb
			local trail = branch.kind == "trail"
			local cs: { { any } } = {}
			for _, q in { -hb, hb } do
				local c = at(bt, q, 0)
				local s = project(through, c.X, c.Z, j.s)
				if not trail then
					-- on the through road's surface (see Joint): flush with its kerb line
					c = V(c.X, surfY(through, c.X, c.Z, j.s), c.Z)
				end
				table.insert(cs, { s, c })
			end
			if cs[1][1] > cs[2][1] then
				cs[1], cs[2] = cs[2], cs[1]
			end
			table.insert(infos[through.id].mouths, {
				side = j.side,
				lo = cs[1][1],
				hi = cs[2][1],
				cLo = cs[1][2],
				cHi = cs[2][2],
				trail = trail,
				branch = branch,
				hb = hb,
				x = j.x,
				z = j.z,
			})
			table.insert(infos[branch.id].ends, { atEnd = atEnd, flare = not trail, through = through, side = j.side, s = j.s })
			table.insert(mouthCircles, { j.x, j.z, hb + FLARE_R + 8 })
		else
			-- a pad mouth: the road's end edge on the pad edge
			local pad: Island.Pad? = nil
			for _, pd in Island.Pads do
				if pd.id == j.pad then
					pad = pd
				end
			end
			if pad then
				local x, z = RoadPath.planAt(branch, sb)
				local a = math.rad(pad.rot or 0)
				local ux, uz = math.cos(a), math.sin(a)
				local rx, rz = x - pad.x, z - pad.z
				local u, v = rx * ux + rz * uz, -rx * uz + rz * ux
				local off = if j.edge == "N" or j.edge == "S" then u else v
				local w = if branch.kind == "bridge" then Island.BridgeDeck.slabHalf or 33 else RoadPath.halfAt(branch, sb)
				local list = padMouths[pad.id]
				if list == nil then
					list = {}
					padMouths[pad.id] = list
				end
				table.insert(list, {
					edge = j.edge,
					off = off,
					w = w,
					skirtW = if branch.kind == "bridge" then w else w + SKIRT_W,
					bridge = if branch.kind == "bridge" then branch.name else nil,
				})
			end
		end
	end
	-- the Bayshore beside each gate plaza: inner kerb and skirt left out for |z| <= halfZ
	for _, g in Island.Gates do
		local info = infos[if g.sign < 0 then "bayshore_w" else "bayshore_e"]
		if info then
			local p = info.path
			local s0 = nearestStation(p, g.sign * 1540, g.halfZ)
			local s1 = nearestStation(p, g.sign * 1540, -g.halfZ)
			local t = sta(p, (s0 + s1) / 2)
			-- the side whose kerb edge points at the hub (-sign along x)
			local nx = -t.tz
			local side = if nx * -g.sign > 0 then 1 else -1
			info.plaza = { side = side, s0 = math.min(s0, s1), s1 = math.max(s0, s1) }
		end
	end
	-- the lava causeway on the Crater Road: |z + 4650| <= 210
	local crater = infos.crater
	if crater then
		local p = crater.path
		local a = nearestStation(p, -400, -4440)
		local b = nearestStation(p, -400, -4860)
		crater.lava = { s0 = math.min(a, b), s1 = math.max(a, b) }
	end
end

-- side features of the segment centred on s
-- trail: a trail's mouth on this side (the kerb stays; an apron leads the trail up to it)
type SideMode = { kerb: string, skirt: boolean, mouth: Mouth?, trail: Mouth? }
local function sideMode(info: Info, s: number, side: number): SideMode
	local p = info.path
	local mode: SideMode = { kerb = "kerb", skirt = true, mouth = nil, trail = nil }
	if info.plaza and info.plaza.side == side and s > info.plaza.s0 and s < info.plaza.s1 then
		mode.kerb, mode.skirt = "none", false
	end
	for _, mo in info.mouths do
		if mo.side == side then
			if s > mo.lo and s < mo.hi then
				mode.skirt = false
				if mo.trail then
					mode.trail = mo
				else
					mode.kerb = "mouth"
					mode.mouth = mo
				end
			elseif not mo.trail and s > mo.lo - FLARE_R and s < mo.hi + FLARE_R then
				mode.skirt = false
			end
		end
	end
	for _, e in info.ends do
		if e.flare and ((e.atEnd and s > p.length - FLARE_R) or (not e.atEnd and s < FLARE_R)) then
			mode.skirt = false
		end
	end
	if (info.padStart and s < SKIRT_W) or (info.padEnd and s > p.length - SKIRT_W) then
		mode.skirt = false
	end
	return mode
end

-- the branch's end edge at a through-road station inside a mouth
local function mouthEdge(mo: Mouth, s: number): Vector3
	local t = math.clamp((s - mo.lo) / (mo.hi - mo.lo), 0, 1)
	return mo.cLo:Lerp(mo.cHi, t)
end

-- An arc interval that may alternate rectangles and trapezoids: one plan arc, constant width, no
-- warp, no structure, kerbs and skirts on both sides all along.
local function plainArc(info: Info, a: number, b: number): boolean
	local p = info.path
	local _, _, _, _, k0 = RoadPath.planAt(p, a + 0.01)
	if k0 == 0 then
		return false
	end
	local h0 = RoadPath.halfAt(p, a + 0.01)
	local n = math.ceil((b - a) / 4)
	for i = 0, n do
		local s = a + 0.01 + (b - a - 0.02) * i / n
		local _, _, _, _, k = RoadPath.planAt(p, s)
		if k ~= k0 or math.abs(RoadPath.halfAt(p, s) - h0) > 1e-9 or RoadPath.warpSlope(p, s) ~= 0 then
			return false
		end
		if RoadPath.structureAt(p, s) ~= nil then
			return false
		end
		for _, side in { -1, 1 } do
			local mode = sideMode(info, s, side)
			if mode.kerb ~= "kerb" or not mode.skirt then
				return false
			end
		end
	end
	return true
end

-- T R T R ... T for odd N; T R T ... R T T for even N (no two rectangles side by side)
local function rtKinds(N: number): { string }
	local last = if N % 2 == 1 then N - 1 else N - 2
	local ks: { string } = {}
	for j = 1, N do
		ks[j] = if j % 2 == 0 and j <= last then "R" else "T"
	end
	return ks
end

-- Stations of an alternating run of cnt segments over [a, b] (the last is b): even when the
-- tightest chord allows it (the trapezoids then all match and the joint scales close exactly), else
-- the chord rule's equal shares of the need (they close to within a hair; the last trapezoid takes
-- the difference).
local function rtLayout(a: number, b: number, cnt: number, minC: number, posAt: (number) -> number, need: number): ({ number }, { string })
	local st: { number } = {}
	if (b - a) / cnt <= minC + 1e-9 then
		for j = 1, cnt do
			st[j] = a + (b - a) * j / cnt
		end
	else
		for j = 1, cnt do
			st[j] = posAt(need * j / cnt)
		end
	end
	st[cnt] = b
	return st, rtKinds(cnt)
end

-- Joint stations: the mandatory breaks (structures, hairpins and their tapers, warps, mouth
-- corners and flare ends, branch flare zones, pad skirt corners, the plaza edges, the lava
-- causeway) and the plan element starts, then each interval split by the chord rule; plain arcs
-- alternate rectangles and trapezoids (with their joint lines and lateral scales in info.jrot).
local function noYield() end

local function joints(info: Info, yieldFn: (() -> ())?)
	local yield = yieldFn or noYield
	local p = info.path
	local L = p.length
	local must: { number } = { 0, L }
	local function add(list: { number }, s: number)
		if s > 0.01 and s < L - 0.01 then
			table.insert(list, s)
		end
	end
	for _, st in p.structures do
		add(must, st.s0)
		add(must, st.s1)
		if st.kind == "viaduct" then
			add(must, st.s0 + ABUT)
			add(must, st.s1 - ABUT)
		end
	end
	for _, h in p.hairpins do
		add(must, h[1])
		add(must, h[2])
		add(must, h[1] - RoadPath.HAIRPIN_TAPER)
		add(must, h[2] + RoadPath.HAIRPIN_TAPER)
	end
	for _, w in p.warps do
		add(must, w.s0)
		add(must, w.s1)
	end
	for _, mo in info.mouths do
		add(must, mo.lo)
		add(must, mo.hi)
		if not mo.trail then
			add(must, mo.lo - FLARE_R)
			add(must, mo.hi + FLARE_R)
		end
	end
	for _, e in info.ends do
		if e.flare then
			add(must, if e.atEnd then L - FLARE_R else FLARE_R)
		end
	end
	if info.padStart then
		add(must, SKIRT_W)
	end
	if info.padEnd then
		add(must, L - SKIRT_W)
	end
	if info.plaza then
		add(must, info.plaza.s0)
		add(must, info.plaza.s1)
	end
	if info.lava then
		add(must, info.lava.s0)
		add(must, info.lava.s1)
	end
	-- plan elements: a strip never spans a straight and an arc, so its edges stay parallel (unless
	-- the element starts within a stud of a feature joint)
	local hard = table.clone(must)
	for _, e in p.elements do
		local clear = true
		for _, h in hard do
			if math.abs(h - e.s0) < 1 then
				clear = false
				break
			end
		end
		if clear then
			add(must, e.s0)
		end
	end
	table.sort(must)
	local uniq: { number } = {}
	for _, s in must do
		if #uniq == 0 or s - uniq[#uniq] > 0.05 then
			table.insert(uniq, s)
		end
	end
	uniq[#uniq] = L
	-- the chord rule inside each interval: as few strips as the rule allows, spaced so each takes
	-- an equal share of the need (integral of 1 / chord), so no strip is longer than the chord its
	-- tightest stretch allows (plan sagitta, fold * R inside vertical curves with R the inner kerb
	-- edge's, and fold / twist in tee warps)
	local cls = info.cls
	local function chordAt(s: number): number
		local _, _, _, _, k = RoadPath.planAt(p, s)
		local chord = RB.maxChord
		if k ~= 0 then
			chord = math.clamp(math.sqrt(8 * RB.sagitta / math.abs(k)), RB.minChord, RB.maxChord)
		end
		local Rv = vCurveR(p, s)
		if Rv < math.huge then
			chord = math.min(chord, math.max(RB.minVChord, cls.fold * Rv))
		end
		local tw = RoadPath.warpTwist(p, s)
		if tw > 1e-9 then
			chord = math.min(chord, math.max(RB.minVChord, cls.fold / tw))
		end
		return chord
	end
	local out: { number } = { uniq[1] }
	local kinds: { string } = {}
	local runs: { { number } } = {} -- first joint index and segment count of each alternating run
	-- a strip that straddles a vertical curve's end folds by its in-curve part, so the curve's chord
	-- also holds for half a chord outside it (every fold then stays within fold * chord / R)
	local function vLimit(s: number): number
		local Rv = vCurveR(p, s)
		return if Rv < math.huge then math.max(RB.minVChord, cls.fold * Rv) else math.huge
	end
	local function chordNear(s: number): number
		local c = chordAt(s)
		for _, d in { 2, 4, 8, 16, 32 } do
			if d > c then
				break
			end
			for _, sg in { -1, 1 } do
				local l = vLimit(math.clamp(s + sg * d, 0, L))
				if d <= l / 2 + 1e-9 and l < c then
					c = l
				end
			end
		end
		return c
	end
	for i = 1, #uniq - 1 do
		local a, b = uniq[i], uniq[i + 1]
		local n = math.max(4, math.ceil((b - a) / 1))
		local h = (b - a) / n
		local cum: { number } = table.create(n + 1, 0)
		local minC = math.huge
		for kk = 1, n do
			local c = chordNear(a + h * (kk - 0.5))
			minC = math.min(minC, c)
			cum[kk + 1] = cum[kk] + h / c
			if kk % 32 == 0 then
				yield()
			end
		end
		local need = cum[n + 1]
		local cnt = math.max(1, math.ceil(need - 1e-6))
		local stations: { number }?, runKinds: { string }? = nil, nil
		if cnt >= 3 and plainArc(info, a, b) then
			local function posAt(c: number): number
				local lo, hi = 1, n + 1
				while hi - lo > 1 do
					local mid = (lo + hi) // 2
					if cum[mid] <= c then
						lo = mid
					else
						hi = mid
					end
				end
				local f = (c - cum[lo]) / math.max(cum[lo + 1] - cum[lo], 1e-12)
				return a + h * (lo - 1 + f)
			end
			stations, runKinds = rtLayout(a, b, cnt, minC, posAt, need)
		end
		if stations ~= nil and runKinds ~= nil then
			table.insert(runs, { #out, #runKinds })
			for j = 1, #runKinds do
				table.insert(kinds, runKinds[j])
				table.insert(out, stations[j])
			end
		else
			local kk = 1
			for j = 1, cnt - 1 do
				local target = need * j / cnt
				while cum[kk + 1] < target do
					kk += 1
				end
				local f = (target - cum[kk]) / math.max(cum[kk + 1] - cum[kk], 1e-12)
				table.insert(out, a + h * (kk - 1 + f))
				table.insert(kinds, "T")
			end
			table.insert(out, b)
			table.insert(kinds, "T")
		end
	end
	-- joint lines of the alternating runs: square to the rectangle beside them (radial between two
	-- trapezoids and at the run ends); the lateral scale keeps both edges of every strip parallel
	local jrot: { [number]: { u: Vector3, lam: number } } = {}
	for _, run in runs do
		yield()
		local i0, N = run[1], run[2]
		local C: { Vector3 } = {}
		local rad: { Vector3 } = {}
		for j = 0, N do
			local x, z, tx, tz = RoadPath.planAt(p, out[i0 + j])
			C[j + 1] = V(x, 0, z)
			rad[j + 1] = V(-tz, 0, tx)
		end
		local nrm: { Vector3 } = {}
		for j = 1, N do
			local c = C[j + 1] - C[j]
			nrm[j] = V(-c.Z, 0, c.X).Unit
		end
		local u: { Vector3 } = {}
		for j = 0, N do
			if j < N and kinds[i0 + j] == "R" then
				u[j + 1] = nrm[j + 1]
			elseif j > 0 and kinds[i0 + j - 1] == "R" then
				u[j + 1] = nrm[j]
			else
				u[j + 1] = rad[j + 1]
			end
		end
		local lam: { number } = { 1 }
		local ok = true
		local reach = RoadPath.halfAt(p, out[i0]) + SKIRT_W
		for j = 1, N do
			lam[j + 1] = lam[j] * u[j]:Dot(nrm[j]) / u[j + 1]:Dot(nrm[j])
			if math.abs(lam[j + 1] * u[j + 1]:Dot(rad[j + 1]) - 1) * reach > 0.35 then
				ok = false
			end
		end
		if not ok or math.abs(lam[N + 1] - 1) > 2e-3 then
			for j = 1, N do
				kinds[i0 + j - 1] = "T"
			end
			continue
		end
		for j = 1, N - 1 do
			jrot[i0 + j] = { u = u[j + 1], lam = lam[j + 1] }
		end
	end
	info.joints = out
	info.kinds = kinds
	info.jrot = jrot
end

-- corner `key` of joint J (a squared corner if a rectangle set one) at lateral q, on the surface
-- (at lateral qh if given) raised dy
local function corner(p: Path, J: Joint, key: string?, q: number, qh: number?, dy: number): Vector3
	local o = if key ~= nil then J.ov[key] else nil
	local u = J.u
	local tee = J.tee
	if o == nil and u == nil and tee == nil then
		return if qh ~= nil then atH(J.t, q, qh, dy) else at(J.t, q, dy)
	end
	local function onLine(l: number): (number, number)
		if u ~= nil then
			return J.t.x + u.X * l * J.lam, J.t.z + u.Z * l * J.lam
		end
		return J.t.x - J.t.tz * l, J.t.z + J.t.tx * l
	end
	local x, z
	if o ~= nil then
		x, z = o.X, o.Z
	else
		x, z = onLine(q)
	end
	if tee ~= nil then
		-- a tee end: the through road's surface (at lateral qh along this joint line, if given)
		local hx, hz = x, z
		if qh ~= nil then
			hx, hz = onLine(qh)
		end
		return V(x, surfY(tee, hx, hz, J.teeS or 0) + dy, z)
	end
	return V(x, surfY(p, x, z, J.t.s, qh) + dy, z)
end

-- A rectangle segment: the asphalt squared to its right edge, each kerb to its asphalt edge, each
-- skirt to its kerb's outer edge, wherever the squared far corners stay within SURF_TOL of the
-- surface; the squared corners go to the joints (the trapezoids beside share them). A viaduct
-- segment has parapets instead of kerbs and skirts, so it squares only its asphalt.
local function rectPlan(info: Info, JA: Joint, JB: Joint, plan: SegPlan, viaduct: boolean)
	local p = info.path
	local half = JA.t.half
	local hs = half - p.kerb
	local function off(P: Vector3, qh: number?, dy: number): number
		return math.abs(P.Y - (surfY(p, P.X, P.Z, JA.t.s, qh) + dy))
	end
	local aR, bR = corner(p, JA, nil, -hs, nil, 0), corner(p, JB, nil, -hs, nil, 0)
	local aLx, bLx = corner(p, JA, nil, hs, nil, 0), corner(p, JB, nil, hs, nil, 0)
	local aL, bL = squareRect(aR, bR, aLx)
	if off(aL, nil, 0) <= SURF_TOL and off(bL, nil, 0) <= SURF_TOL then
		plan.rect, plan.flat = true, true
		JA.ov["a1"], JB.ov["a1"] = aL, bL
	else
		local fbR, fbL, flat = fitStrip(aR, aLx, bLx, bR, SURF_TOL, true)
		aL, bL, bR = aLx, fbL, fbR
		plan.flat = flat
	end
	plan.aR, plan.aL, plan.bL, plan.bR, plan.planned = aR, aL, bL, bR, true
	if viaduct then
		return
	end
	for _, side in { -1, 1 } do
		local ea, eb = if side < 0 then aR else aL, if side < 0 then bR else bL
		local oa, ob = squareRect(ea, eb, corner(p, JA, nil, side * half, nil, 0))
		if off(oa, nil, 0) <= SURF_TOL and off(ob, nil, 0) <= SURF_TOL then
			plan.kerb[side] = { ea, oa, ob, eb }
			JA.ov["k" .. side], JB.ov["k" .. side] = oa, ob
			local dy = -SKIRT_TOP - SKIRT_DROP
			local sa, sb = oa - UP * SKIRT_TOP, ob - UP * SKIRT_TOP
			local da, db = squareRect(sa, sb, corner(p, JA, nil, side * (half + SKIRT_W), side * half, dy))
			if off(da, side * half, dy) <= SURF_TOL and off(db, side * half, dy) <= SURF_TOL then
				plan.skirt[side] = { sa, da, db, sb }
				JA.ov["d" .. side], JB.ov["d" .. side] = da, db
			end
		end
	end
end

-- The joint lines and every segment's asphalt as built (rectangles first: the trapezoids beside
-- them share their squared corners)
local function layout(info: Info, yieldFn: (() -> ())?)
	local yield = yieldFn or noYield
	local p = info.path
	local J: { Joint } = {}
	for k, s in info.joints do
		local r = info.jrot[k]
		J[k] = { t = sta(p, s), u = if r then r.u else nil, lam = if r then r.lam else 1, ov = {} }
		yield()
	end
	for _, e in info.ends do
		local k = if e.atEnd then #J else 1
		if e.flare and #J > 1 and math.abs(J[k].t.s - (if e.atEnd then p.length else 0)) < 1e-6 then
			J[k].tee, J[k].teeS = e.through, e.s
		end
	end
	local segs: { SegPlan } = {}
	local zero = V(0, 0, 0)
	for i = 1, #J - 1 do
		local mid = (J[i].t.s + J[i + 1].t.s) / 2
		local st = RoadPath.structureAt(p, mid)
		local plan: SegPlan = {
			skip = st ~= nil and (st.kind == "arch" or st.kind == "suspension"),
			planned = false,
			aR = zero,
			aL = zero,
			bL = zero,
			bR = zero,
			flat = false,
			rect = false,
			kerb = {},
			skirt = {},
		}
		segs[i] = plan
		if info.kinds[i] == "R" and not plan.skip then
			rectPlan(info, J[i], J[i + 1], plan, st ~= nil and st.kind == "viaduct")
		end
		yield()
	end
	for i = 1, #J - 1 do
		local plan = segs[i]
		if not plan.skip and not plan.planned then
			local JA, JB = J[i], J[i + 1]
			local hsA, hsB = JA.t.half - p.kerb, JB.t.half - p.kerb
			local aR, aL = corner(p, JA, nil, -hsA, nil, 0), corner(p, JA, "a1", hsA, nil, 0)
			local bR0, bL0 = corner(p, JB, nil, -hsB, nil, 0), corner(p, JB, "a1", hsB, nil, 0)
			local bR, bL, flat = fitStrip(aR, aL, bL0, bR0, SURF_TOL, true)
			plan.aR, plan.aL, plan.bL, plan.bR, plan.flat, plan.planned = aR, aL, bL, bR, flat, true
		end
		yield()
	end
	-- On the inner side of a tight arc the joint lines at both ends of a trapezoid can cross inside
	-- the skirt band, so its skirt's outer edge turns back on itself and the skirts beside it lie on
	-- each other past the crossing. There the outer corners at both its joints become one point
	-- between the two: the skirts beside end on it (a squared one is then fitted like the rest) and
	-- this skirt is the triangle under it. Decided on the corners as they stand, applied after.
	local dy = -SKIRT_TOP - SKIRT_DROP
	local crossings: { { any } } = {}
	for i = 2, #J - 2 do
		if info.kinds[i] ~= "R" and not segs[i].skip then
			local A, B = J[i].t, J[i + 1].t
			local tx, tz = A.tx + B.tx, A.tz + B.tz
			local tl = math.sqrt(tx * tx + tz * tz)
			for _, side in { -1, 1 } do
				local dk = "d" .. side
				local a = corner(p, J[i], dk, side * (A.half + SKIRT_W), side * A.half, dy)
				local b = corner(p, J[i + 1], dk, side * (B.half + SKIRT_W), side * B.half, dy)
				if ((b.X - a.X) * tx + (b.Z - a.Z) * tz) / tl < 0.02 then
					table.insert(crossings, { i, side, (a + b) / 2 - UP * SKIRT_CORNER_SINK })
				end
			end
		end
		yield()
	end
	for _, cr in crossings do
		local i, side, X = cr[1] :: number, cr[2] :: number, cr[3] :: Vector3
		J[i].ov["d" .. side], J[i + 1].ov["d" .. side] = X, X
		segs[i - 1].skirt[side], segs[i + 1].skirt[side] = nil, nil
	end
	-- skirts on plan straights of constant width: one rectangle each, squared to the kerb edge as built.
	-- On a grade the squared ends lean along the road (0.95 * grade at the outer edge), so the
	-- squared outer corners go to the joints: the strips beside a straight share them. Where the
	-- grade changes at a joint the two squared ends fan apart by the change in grade; where they
	-- would cross, this one starts that much later on its inner edge (a sliver open there, under
	-- 0.03 wide, instead of two skirts on top of each other).
	for i = 1, #J - 1 do
		local plan = segs[i]
		local JA, JB = J[i], J[i + 1]
		local A, B = JA.t, JB.t
		local mid = (A.s + B.s) / 2
		local st = RoadPath.structureAt(p, mid)
		local straight = A.k == 0 and B.k == 0 and A.tx * B.tx + A.tz * B.tz > 1 - 1e-9 and math.abs(A.half - B.half) < 1e-6
		yield()
		if plan.skip or not straight or info.kinds[i] == "R" or (st ~= nil and st.kind == "viaduct") then
			continue
		end
		for _, side in { -1, 1 } do
			local mode = sideMode(info, mid, side)
			if mode.kerb == "kerb" and mode.skirt and plan.kerb[side] == nil and plan.skirt[side] == nil then
				local ea, eb = if side < 0 then plan.aR else plan.aL, if side < 0 then plan.bR else plan.bL
				local qa, qb = side * A.half, side * B.half
				local kk, dk = "k" .. side, "d" .. side
				-- the kerb exactly as segment() builds it
				local oa = corner(p, JA, kk, qa, nil, 0)
				local _, ob = fitStrip(ea, oa, corner(p, JB, kk, qb, nil, 0), eb, SURF_TOL, false)
				local sa, sb = oa - UP * SKIRT_TOP, ob - UP * SKIRT_TOP
				local da = corner(p, JA, dk, qa + side * SKIRT_W, qa, -SKIRT_TOP - SKIRT_DROP)
				local d = (sb - sa).Unit
				local drop = da - sa
				local w = drop - d * drop:Dot(d)
				local back = (da - (sa + w)):Dot(d)
				if JA.ov[dk] ~= nil and back > 1e-4 then
					sa += d * back
				end
				plan.skirt[side] = { sa, sa + w, sb + w, sb }
				if JA.ov[dk] == nil then
					JA.ov[dk] = sa + w
				end
				JB.ov[dk] = sb + w
			end
		end
	end
	info.J = J
	info.seg = segs
end

-- ---------------------------------------------------------------------------------------------
-- Guard rail and crib wall runs
-- ---------------------------------------------------------------------------------------------
-- deckEnd: for a deck end's own short run, a trail's mouth excludes only its own stretch (that
-- run's far end is held clear of the trail's verge by trailClear instead)
local function excluded(info: Info, s: number, side: number, deckEnd: boolean?): boolean
	local p = info.path
	local st = RoadPath.structureAt(p, s)
	if st ~= nil and st.lift then
		return true
	end
	if info.plaza and info.plaza.side == side and s >= info.plaza.s0 - 12 and s <= info.plaza.s1 + 12 then
		return true
	end
	for _, mo in info.mouths do
		local reach = if mo.trail and deckEnd then 0 else FLARE_R + 6
		if mo.side == side and s >= mo.lo - reach and s <= mo.hi + reach then
			return true
		end
	end
	for _, e in info.ends do
		if (e.atEnd and s > p.length - FLARE_R - 6) or (not e.atEnd and s < FLARE_R + 6) then
			return true
		end
	end
	if (info.padStart and s < SKIRT_W + 2) or (info.padEnd and s > p.length - SKIRT_W - 2) then
		return true
	end
	return false
end

-- a CarBarrier ending at station s on this side (its square end and its back: inner face IN_ROAD
-- past the kerb edge, BAR_W thick, reaching 0.5 along the road past s) stands at least the trail's
-- half + verge + TRAIL_ROOM from the centreline of every trail whose mouth is on this side, over
-- the trail's first 40 from its mouth
local function trailClear(info: Info, s: number, side: number): boolean
	local p = info.path
	local inRoad = BEAM_E - BEAM_W / 2
	for _, mo in info.mouths do
		if not mo.trail or mo.side ~= side then
			continue
		end
		local b = mo.branch
		local x0, z0 = RoadPath.planAt(b, 0)
		local x1, z1 = RoadPath.planAt(b, b.length)
		local sb, bdir = 0, 1
		if (x1 - mo.x) ^ 2 + (z1 - mo.z) ^ 2 < (x0 - mo.x) ^ 2 + (z0 - mo.z) ^ 2 then
			sb, bdir = b.length, -1
		end
		local limit = mo.hb + b.verge + TRAIL_ROOM
		for _, sc in { s - 0.5, s + 0.5 } do
			local cs = math.clamp(sc, 0, p.length)
			local px, pz, tx, tz = RoadPath.planAt(p, cs)
			local half = RoadPath.halfAt(p, cs)
			for _, q in { half + inRoad, half + inRoad + BAR_W } do
				local x, z = px - tz * side * q, pz + tx * side * q
				local d = 0
				while d <= 40 do
					local bx, bz = RoadPath.planAt(b, sb + bdir * d)
					if (x - bx) ^ 2 + (z - bz) ^ 2 < limit * limit then
						return false
					end
					d += 0.5
				end
			end
		end
	end
	return true
end

local function runs(info: Info, yield: () -> ())
	local p = info.path
	local cls = info.cls
	local tight = cls.design * cls.design / 21.9
	local L = p.length
	-- crib walls exactly as tools/check_island.luau places them
	for _, side in { -1, 1 } do
		local list: { Range } = {}
		local cur: Range? = nil
		local s = 0
		while s <= L do
			local st = RoadPath.structureAt(p, s)
			local need = false
			if st == nil or not st.lift then
				need = IslandShape.wallAt(p, s, side)
			end
			if need then
				if cur ~= nil and s - cur.s1 < 24 + 16 then
					cur.s1 = s
				else
					cur = { s0 = s, s1 = s }
					table.insert(list, cur :: Range)
				end
			end
			s += 8
			yield()
		end
		for _, r in list do
			r.s0 = math.max(0, r.s0 - 8)
			r.s1 = math.min(L, r.s1 + 8)
		end
		info.walls[side] = list
	end
	-- guard rails
	for _, side in { -1, 1 } do
		local flags: { number } = {} -- 0 none, 1 drop, 2 tight outside
		local n = math.floor(L / 8)
		for i = 0, n do
			local s = math.min(i * 8, L)
			local f = 0
			if not excluded(info, s, side) then
				local t = sta(p, s)
				local y = t.y + t.w * side * t.half
				for _, e in { p.verge, 10 } do
					local q = side * (t.half + e)
					if IslandShape.height(t.x - t.tz * q, t.z + t.tx * q) < y - 4 then
						f = 1
					end
				end
				-- a tall fill or a steep fall further out (Island.RoadBuild.railFalls)
				for _, d in RB.railFalls do
					local q = side * (t.half + d[1])
					if IslandShape.height(t.x - t.tz * q, t.z + t.tx * q) < y - d[2] then
						f = 1
					end
				end
				local outside = t.k ~= 0 and ((t.k > 0 and side < 0) or (t.k < 0 and side > 0))
				if outside and (inHairpin(p, s) or 1 / math.abs(t.k) < tight) then
					f = 2
				end
				-- both causeways carry rails on both sides
				local st = RoadPath.structureAt(p, s)
				if (st ~= nil and st.kind == "causeway") or (info.lava and s >= info.lava.s0 - 8 and s <= info.lava.s1 + 8) then
					f = math.max(f, 1)
				end
			end
			flags[i] = f
			yield()
		end
		local list: { RailRun } = {}
		local cur: RailRun? = nil
		for i = 0, n do
			if flags[i] > 0 then
				local s = math.min(i * 8, L)
				if cur ~= nil and s - cur.s1 <= 24 then
					cur.s1 = s
				else
					cur = { s0 = s, s1 = s, tight = {} }
					table.insert(list, cur :: RailRun)
				end
				if flags[i] == 2 then
					table.insert((cur :: RailRun).tight, s)
				end
			end
		end
		-- extend 8 past both ends, but never into an excluded stretch
		local out: { RailRun } = {}
		for _, r in list do
			local a, b = r.s0, r.s1
			for _ = 1, 8 do
				if a - 1 >= 0 and not excluded(info, a - 1, side) then
					a -= 1
				end
				if b + 1 <= L and not excluded(info, b + 1, side) then
					b += 1
				end
			end
			if b - a >= 4 then
				table.insert(out, { s0 = a, s1 = b, tight = r.tight })
			end
		end
		-- at a viaduct's or the arch's abutment, a run that stops short of the deck (by ABUT_REACH at
		-- most, with nothing excluded between) runs on to the abutment line and RAIL_OVERLAP along
		-- the parapet, its posts stopping at the line; an end-side with no such run gets a short run
		-- of its own (RAIL_LEAD + RAIL_TURN on the ground) unless that stretch is excluded (a mouth
		-- or a road end): no deck end is left square to the kerb lane or the verge
		for _, st in p.structures do
			if st.kind == "viaduct" or st.kind == "arch" then
				-- the CarBarrier's inner face at the deck end, beyond the kerb edge
				local target = if st.kind == "viaduct" then -p.kerb else 0
				for _, e in { { st.s0, -1 }, { st.s1, 1 } } do
					local se, dir = e[1], e[2] -- dir: the side of se the ground is on
					local function tipOf(r: RailRun): number -- the run's end nearer the deck
						return if dir < 0 then r.s1 else r.s0
					end
					local best: RailRun? = nil
					local bestGap = ABUT_REACH
					for _, r in out do
						local gap = (tipOf(r) - se) * dir
						if gap >= 0 and gap <= bestGap then
							best, bestGap = r, gap
						end
					end
					local function clearTo(tip: number, own: boolean): boolean
						local s = se + dir
						while (tip - s) * dir > 0 do
							if excluded(info, s, side, own) then
								return false
							end
							s += dir * 2
						end
						return not excluded(info, tip, side, own)
					end
					local r: RailRun? = nil
					local turn = RAIL_TURN
					if best ~= nil and clearTo(tipOf(best :: RailRun), false) then
						r = best
						-- a short run turns in over its whole length (no square start beside the lane)
						local far = if dir < 0 then (best :: RailRun).s0 else (best :: RailRun).s1
						turn = math.min(RAIL_TURN, (far - se) * dir)
					else
						local len = RAIL_LEAD + RAIL_TURN
						while len >= RAIL_TURN_MIN do
							local reach = se + dir * len
							if reach >= 0 and reach <= L and clearTo(reach, true) and trailClear(info, reach, side) then
								r = { s0 = math.min(se, reach), s1 = math.max(se, reach), tight = {} }
								table.insert(out, r :: RailRun)
								turn = math.min(RAIL_TURN, len)
								break
							end
							len -= 0.25
						end
					end
					if r ~= nil then
						if dir < 0 then
							r.s1, r.p1, r.e1, r.t1 = math.min(L, se + RAIL_OVERLAP), se, target, turn
						else
							r.s0, r.p0, r.e0, r.t0 = math.max(0, se - RAIL_OVERLAP), se, target, turn
						end
					end
				end
			end
		end
		info.rails[side] = out
	end
end

-- ---------------------------------------------------------------------------------------------
-- Road pieces
-- ---------------------------------------------------------------------------------------------
local function piece(info: Info, s: number): Model
	local k = math.floor(s / PIECE) + 1
	local m = info.pieces[k]
	if m == nil then
		m = model(info.root :: Model, ("%s_%d"):format(info.path.id, k), true)
		info.pieces[k] = m
	end
	return m :: Model
end

local function inMouthCircle(x: number, z: number): boolean
	for _, c in mouthCircles do
		if (x - c[1]) ^ 2 + (z - c[2]) ^ 2 < c[3] * c[3] then
			return true
		end
	end
	return false
end

-- The centre dashes of one road: along the built centre line (joint centres, and the middle of
-- each triangulated quad), one straight Part a dash wherever the line under it bends by at most
-- 0.6 in plan and stays within the dash's depth; otherwise split where it bends most. The dash's
-- height comes from the asphalt as built under its whole footprint (every stud along it, on its
-- centre and both edges), so it stands DASH_PROUD clear of the highest point under it.
local function dashLine(info: Info, yieldFn: (() -> ())?)
	local yield = yieldFn or noYield
	local segs, J = info.seg, info.J
	-- the asphalt top as built over plan point (x, z), looking in segments i0..i1 (the higher at a
	-- joint)
	local function asphaltTop(i0: number, i1: number, x: number, z: number): number?
		local top: number? = nil
		for k = math.max(1, i0), math.min(#segs, i1) do
			local pl = segs[k]
			if not pl.skip then
				for t = 1, 2 do
					local a, b, c = pl.aR, if t == 1 then pl.aL else pl.bL, if t == 1 then pl.bL else pl.bR
					local d = (b.X - a.X) * (c.Z - a.Z) - (c.X - a.X) * (b.Z - a.Z)
					if math.abs(d) > 1e-9 then
						local u = ((x - a.X) * (c.Z - a.Z) - (c.X - a.X) * (z - a.Z)) / d
						local v = ((b.X - a.X) * (z - a.Z) - (x - a.X) * (b.Z - a.Z)) / d
						if u >= -1e-4 and v >= -1e-4 and u + v <= 1 + 1e-4 then
							local h = a.Y + (b.Y - a.Y) * u + (c.Y - a.Y) * v
							top = if top == nil then h else math.max(top :: number, h)
						end
					end
				end
			end
		end
		return top
	end
	local function segAt(s: number): number
		local lo, hi = 1, #J
		while hi - lo > 1 do
			local m = (lo + hi) // 2
			if J[m].t.s <= s then
				lo = m
			else
				hi = m
			end
		end
		return lo
	end
	local function place(ss: { number }, pts: { Vector3 }, d0: number, d1: number)
		local function pointAt(s: number): Vector3
			for i = 1, #ss - 1 do
				if s <= ss[i + 1] or i == #ss - 1 then
					local f = math.clamp((s - ss[i]) / math.max(ss[i + 1] - ss[i], 1e-9), 0, 1)
					return pts[i]:Lerp(pts[i + 1], f)
				end
			end
			return pts[#pts]
		end
		local a, b = pointAt(d0), pointAt(d1)
		local dir = V(b.X - a.X, 0, b.Z - a.Z)
		local len = dir.Magnitude
		local lift, low, worst, worstS = 0, 0, 0, nil
		for i, sv in ss do
			if sv > d0 + 0.05 and sv < d1 - 0.05 then
				local q = pts[i]
				local f = (sv - d0) / (d1 - d0)
				local o = q.Y - (a.Y + (b.Y - a.Y) * f)
				lift, low = math.max(lift, o), math.min(low, o)
				local dev = if len > 1e-6 then math.abs((q.X - a.X) * dir.Z - (q.Z - a.Z) * dir.X) / len else 0
				if dev > worst then
					worst, worstS = dev, sv
				end
			end
		end
		-- the asphalt under the footprint, against the line a -> b
		if len > 1e-6 then
			local i0, i1 = segAt(d0) - 1, segAt(d1) + 1
			local nx, nz = -dir.Z / len * DASH_W / 2, dir.X / len * DASH_W / 2
			local n = math.max(2, math.ceil(len))
			for i = 0, n do
				local f = i / n
				local cx, cz = a.X + (b.X - a.X) * f, a.Z + (b.Z - a.Z) * f
				local base = a.Y + (b.Y - a.Y) * f
				for _, e in { -1, 0, 1 } do
					local h = asphaltTop(i0, i1, cx + nx * e, cz + nz * e)
					if h ~= nil then
						lift, low = math.max(lift, h - base), math.min(low, h - base)
					end
				end
			end
		end
		if worstS ~= nil and (worst > 0.6 or lift - low > DASH_T - DASH_PROUD - 0.02) then
			place(ss, pts, d0, worstS)
			place(ss, pts, worstS, d1)
			return
		end
		local dy = V(0, lift + DASH_PROUD - DASH_T / 2, 0)
		-- the centre line glows at night (NightNeon): with the chevrons it shows the way ahead
		-- well past a car's headlights on the unlit island roads
		local dash = beam(piece(info, (d0 + d1) / 2), a + dy, b + dy, DASH_W, DASH_T, 0, 0, LINE)
		if dash then
			neon(dash)
		end
	end
	local i = 1
	while i <= #segs do
		if segs[i].skip then
			i += 1
			continue
		end
		local ss: { number } = { J[i].t.s }
		local pts: { Vector3 } = { (segs[i].aR + segs[i].aL) / 2 }
		local j = i
		while j <= #segs and not segs[j].skip do
			local pl = segs[j]
			if j > i then
				-- the higher of the two segments' centres at a shared joint
				local c = (pl.aR + pl.aL) / 2
				if c.Y > pts[#pts].Y then
					pts[#pts] = c
				end
			end
			if not pl.flat then
				table.insert(ss, (J[j].t.s + J[j + 1].t.s) / 2)
				table.insert(pts, (pl.aR + pl.bL) / 2)
			end
			table.insert(ss, J[j + 1].t.s)
			table.insert(pts, (pl.bR + pl.bL) / 2)
			j += 1
		end
		local k0, k1 = math.floor(ss[1] / DASH_EVERY), math.floor(ss[#ss] / DASH_EVERY)
		for k = k0, k1 do
			local d0, d1 = math.max(ss[1], k * DASH_EVERY), math.min(ss[#ss], k * DASH_EVERY + DASH)
			if d1 - d0 > 0.4 then
				place(ss, pts, d0, d1)
			end
			yield()
		end
		i = j
	end
end

local function segment(info: Info, index: number)
	local p = info.path
	local plan = info.seg[index]
	if plan.skip then
		return -- the bridges builder's deck
	end
	local JA, JB = info.J[index], info.J[index + 1]
	local A, B = JA.t, JB.t
	local mid = (A.s + B.s) / 2
	local st = RoadPath.structureAt(p, mid)
	local m = piece(info, mid)
	local viaduct = st ~= nil and st.kind == "viaduct"
	local kerbW = p.kerb
	local hsA, hsB = A.half - kerbW, B.half - kerbW
	-- a plan straight of constant width (both ends square to one tangent, no hairpin taper): skirts
	-- are squared rectangles there
	local straight = A.k == 0 and B.k == 0 and A.tx * B.tx + A.tz * B.tz > 1 - 1e-9 and math.abs(A.half - B.half) < 1e-6
	-- asphalt as planned (one rectangle, a planar strip, or two exact triangles, split across the
	-- road where the triangles would fold by more than the class fold)
	local aR, aL, bL, bR = plan.aR, plan.aL, plan.bL, plan.bR
	-- the strips that come out as one box Part each, for mergeRuns
	local boxes: { [string]: Part } = {}
	info.boxes[index] = boxes
	local made0 = made
	local function note(key: string)
		if made == made0 + 1 and lastBox ~= nil then
			boxes[key] = lastBox :: Part
		end
	end
	if plan.rect then
		rect(m, aR, bR, bL, aL, SLAB, ASPHALT)
	elseif plan.flat then
		buildStrip(m, aR, aL, bL, bR, true, SLAB, ASPHALT)
	else
		local n = splitCount(aR, aL, bL, bR, info.cls.fold)
		if n <= 1 then
			buildStrip(m, aR, aL, bL, bR, false, SLAB, ASPHALT)
		else
			-- n strips between points on the joint lines, on the straight edges between the corners:
			-- every joint edge is then straight, as the strips beside build it, so no joint steps
			-- more than its corners do (2026-12-02: points on the exact surface stood up to 0.054
			-- off the planar strip beside, on a slanted joint in a hairpin)
			local pa, pb = aR, bR
			for i = 1, n do
				local qa, qb = aL, bL
				if i < n then
					local t = i / n
					qa = aR:Lerp(aL, t)
					qb = bR:Lerp(bL, t)
				end
				buildStrip(m, pa, qa, qb, pb, false, SLAB, ASPHALT)
				pa, pb = qa, qb
			end
		end
	end
	note("road")
	local pin = inHairpin(p, mid)
	for _, side in { -1, 1 } do
		-- this side's asphalt edge as built
		local ea, eb = if side < 0 then aR else aL, if side < 0 then bR else bL
		if viaduct then
			-- parapet 1 wide, top 2.5 over the road, down to PARAPET_LIP under the slab bottom (a bottom
			-- flush with the slab's would overlap it in coplanar slivers); CarBarrier on its inner face.
			-- Its ends lie on the joint lines (turned in an arc); at a viaduct end, on the squared end of
			-- the kerb beside where that kerb is a rectangle.
			local function parapetCorner(J: Joint, e: Vector3, q: number, qh: number): Vector3
				local o = J.ov["k" .. side]
				if o == nil then
					return corner(p, J, nil, q, qh, PARAPET_H)
				end
				local f = PARAPET_W / kerbW
				local x, z = e.X + (o.X - e.X) * f, e.Z + (o.Z - e.Z) * f
				return V(x, surfY(p, x, z, J.t.s, qh) + PARAPET_H, z)
			end
			local o0 = parapetCorner(JA, ea, side * (hsA + PARAPET_W), side * hsA)
			local o1 = parapetCorner(JB, eb, side * (hsB + PARAPET_W), side * hsB)
			strip(m, ea + UP * PARAPET_H, o0, o1, eb + UP * PARAPET_H, PARAPET_H + SLAB + PARAPET_LIP, PARAPET, SURF_TOL, false)
			local c0 = atH(A, side * (hsA + BAR_W / 2), side * hsA, BAR_Y)
			local c1 = atH(B, side * (hsB + BAR_W / 2), side * hsB, BAR_Y)
			beam(m, c0, c1, BAR_W, BAR_H, 0.3, 0.3, COLLIDER)
		else
			local mode = sideMode(info, mid, side)
			local qa, qb = side * A.half, side * B.half
			local oa, ob = ea, eb -- the outer edge as built (the skirt hangs from it)
			local kk, dk = "k" .. side, "d" .. side
			if mode.kerb == "kerb" then
				local props = KERB
				if pin then
					props = if math.floor(mid / 8) % 2 == 0 then KERB_WHITE else KERB_GREY
				end
				-- the kerb sits KERB_SINK under the asphalt: their strips' corners differ by up to
				-- SURF_TOL, so flush tops would overlap in coplanar slivers (and z-fight); the skirt
				-- still hangs from the kerb's design edge
				local sink = UP * KERB_SINK
				local kr = plan.kerb[side]
				made0 = made
				if kr then
					rect(m, kr[1] - sink, kr[4] - sink, kr[3] - sink, kr[2] - sink, SLAB, props)
					oa, ob = kr[2], kr[3]
				else
					oa = corner(p, JA, kk, qa, nil, 0)
					local _, fb = strip(m, ea - sink, oa - sink, corner(p, JB, kk, qb, nil, 0) - sink, eb - sink, SLAB, props, SURF_TOL, false)
					ob = fb + sink
				end
				note("k" .. side)
			elseif mode.kerb == "mouth" then
				local mo = mode.mouth :: Mouth
				strip(m, ea, mouthEdge(mo, A.s), mouthEdge(mo, B.s), eb, SLAB, MOUTH, SURF_TOL, false)
			end
			if mode.trail and mode.kerb == "kerb" then
				-- a trail's mouth is terrain, and the ground under the road and its kerb lies PAD_UNDER
				-- under the top: 4-stud voxels cannot step at the kerb line, so the trail sagged into a
				-- dip and met the kerb's outer face in a 0.5 to 1.3 lip (2026-12-02). An apron in the
				-- trail's own material from under the kerb's outer edge (KERB_SINK + 0.01 under the
				-- kerb's top) out TRAIL_APRON, down to TRAIL_APRON_SINK under the trail's ground there,
				-- where the terrain takes over again; the kerb's top is the step onto the road.
				local sink = UP * (KERB_SINK + 0.01)
				local nA = V(-A.tz, 0, A.tx) * side
				local nB = V(-B.tz, 0, B.tx) * side
				local function far(o: Vector3, n: Vector3): Vector3
					local x, z = o.X + n.X * TRAIL_APRON, o.Z + n.Z * TRAIL_APRON
					return V(x, IslandShape.height(x, z) - TRAIL_APRON_SINK, z)
				end
				local ia, ib = oa - sink - nA * 0.1, ob - sink - nB * 0.1
				buildStrip(m, ia, far(oa, nA), far(ob, nB), ib, false, TRAIL_APRON_T, trailApron(oa))
			end
			if mode.skirt then
				local sr = plan.skirt[side]
				made0 = made
				if sr then
					rect(m, sr[1], sr[4], sr[3], sr[2], SKIRT_T, SKIRT)
				else
					local dy = -SKIRT_TOP - SKIRT_DROP
					local sa = oa - UP * SKIRT_TOP
					local sb = ob - UP * SKIRT_TOP
					local da = corner(p, JA, dk, qa + side * SKIRT_W, qa, dy)
					if straight then
						squareStrip(m, sa, sb, da - sa, SKIRT_T, SKIRT)
					else
						strip(m, sa, da, corner(p, JB, dk, qb + side * SKIRT_W, qb, dy), sb, SKIRT_T, SKIRT, SURF_TOL, false)
					end
				end
				note("s" .. side)
			end
		end
	end
	if viaduct then
		local s0, s1 = (st :: Structure).s0 + ABUT, (st :: Structure).s1 - ABUT
		if mid > s0 and mid < s1 then
			local gwA, gwB = 0.6 * hsA, 0.6 * hsB
			strip(m, at(A, -gwA, -GIRDER_TOP), at(A, gwA, -GIRDER_TOP), at(B, gwB, -GIRDER_TOP), at(B, -gwB, -GIRDER_TOP), GIRDER_T, GIRDER, HIDDEN_TOL, true)
		end
	end
end

-- Runs of one-box strips merged into one Part (island spec §3.7, merged runs). Where consecutive
-- segments built the same strip (the asphalt, a kerb or a skirt) as one box Part each, end to end
-- in one plane and one line (a plan straight on one grade, or a curve so gentle that the strips
-- stay within MERGE_TOL), the run becomes one Part: the first box, stretched over the run and moved
-- into the piece that holds the run's middle; the others are destroyed. Every corner of every box
-- in a run lies within MERGE_TOL of the merged box (KERB_SINK is ten times that), and a run ends at
-- any colour change (the hairpin kerbs), at any strip that is not one box, at a gap of more than
-- MERGE_GAP between two ends, and at MERGE_MAX studs.
local MERGE_TOL = 0.002
local MERGE_GAP = 0.01
local MERGE_MAX = 256 -- Island.Streaming.minRadius: no point of a run is more than 128 from its middle, in its piece
local MERGE_KEYS = { "road", "k-1", "k1", "s-1", "s1" }

type BoxEnd = { part: Part, s0: Vector3, s1: Vector3, d: Vector3, w: number }

-- a box's top face as a strip along the road (tangent tx, tz): its start and end centres, its
-- direction and its width
local function boxEnd(part: Part, tx: number, tz: number): BoxEnd
	local cf, size = part.CFrame, part.Size
	local r, l = cf.RightVector, cf.LookVector
	local alongX = math.abs(r.X * tx + r.Z * tz) >= math.abs(l.X * tx + l.Z * tz)
	local d = if alongX then r else l
	local len = if alongX then size.X else size.Z
	local w = if alongX then size.Z else size.X
	if d.X * tx + d.Z * tz < 0 then
		d = -d
	end
	local c = cf.Position + cf.UpVector * (size.Y / 2)
	return { part = part, s0 = c - d * (len / 2), s1 = c + d * (len / 2), d = d, w = w }
end

-- the merged box of a run (first start to last end, the first box's up and width), or nil if a
-- corner of any box in it lies more than MERGE_TOL off that box
local function mergedBox(run: { BoxEnd }): (CFrame?, Vector3?)
	local a, b = run[1], run[#run]
	local span = b.s1 - a.s0
	local len = span.Magnitude
	if len > MERGE_MAX then
		return nil, nil
	end
	local dir = span / len
	local up0 = a.part.CFrame.UpVector
	local up = (up0 - dir * up0:Dot(dir)).Unit
	local lat = dir:Cross(up)
	local h, hw = a.part.Size.Y, a.w / 2
	for _, e in run do
		local cf, size = e.part.CFrame, e.part.Size / 2
		for _, cx in { -1, 1 } do
			for _, cy in { -1, 1 } do
				for _, cz in { -1, 1 } do
					local v = cf:PointToWorldSpace(V(cx * size.X, cy * size.Y, cz * size.Z)) - a.s0
					local y = v:Dot(up)
					local t = v:Dot(dir)
					if
						math.abs(math.abs(v:Dot(lat)) - hw) > MERGE_TOL
						or math.min(math.abs(y), math.abs(y + h)) > MERGE_TOL
						or t < -MERGE_TOL
						or t > len + MERGE_TOL
					then
						return nil, nil
					end
				end
			end
		end
	end
	return CFrame.fromMatrix(a.s0 + span / 2 - up * (h / 2), dir, up), V(len, h, a.w)
end

local function sameKind(a: Part, b: Part): boolean
	return a.Name == b.Name
		and a.Color == b.Color
		and a.Material == b.Material
		and a.CastShadow == b.CastShadow
		and math.abs(a.Size.Y - b.Size.Y) < 1e-4
end

local function mergeRuns(info: Info, yieldFn: (() -> ())?)
	local yield = yieldFn or noYield
	local J = info.J
	local n = #J - 1
	local function tangent(i: number): (number, number)
		local A, B = J[i].t, J[i + 1].t
		local tx, tz = A.tx + B.tx, A.tz + B.tz
		local l = math.sqrt(tx * tx + tz * tz)
		return tx / l, tz / l
	end
	local function flush(run: { BoxEnd }, cf: CFrame?, size: Vector3?, s0: number, s1: number)
		if #run < 2 or cf == nil or size == nil then
			return
		end
		local keep = run[1].part
		keep.Size = size
		keep.CFrame = cf
		keep.Parent = piece(info, (s0 + s1) / 2)
		for k = 2, #run do
			run[k].part:Destroy()
		end
	end
	for _, key in MERGE_KEYS do
		local run: { BoxEnd } = {}
		local cf: CFrame?, size: Vector3? = nil, nil
		local runS0 = 0
		for i = 1, n do
			local bx = info.boxes[i]
			local part = if bx ~= nil then bx[key] else nil
			local e: BoxEnd? = nil
			if part ~= nil and part.Parent ~= nil then
				local tx, tz = tangent(i)
				e = boxEnd(part, tx, tz)
			end
			local joined = false
			if e ~= nil and #run > 0 then
				local last = run[#run]
				if
					sameKind(last.part, e.part)
					and math.abs(last.w - e.w) < 1e-3
					and (last.s1 - e.s0).Magnitude <= MERGE_GAP
					and last.d:Dot(e.d) > 0.999
				then
					table.insert(run, e)
					local c2, z2 = mergedBox(run)
					if c2 ~= nil then
						cf, size, joined = c2, z2, true
					else
						table.remove(run)
					end
				end
			end
			if not joined then
				flush(run, cf, size, runS0, J[i].t.s)
				run, cf, size = {}, nil, nil
				if e ~= nil then
					run = { e }
					runS0 = J[i].t.s
				end
			end
			if i % 64 == 0 then
				yield()
			end
		end
		flush(run, cf, size, runS0, J[n + 1].t.s)
	end
end

-- the skirt corners where a road leaves a pad: the road's and the pad's skirt planes meet on the
-- diagonal of the 4 x 4 square beyond the kerb line and the pad edge
local function padCorners(info: Info)
	local p = info.path
	for _, e in { { info.padStart, 0, 1 }, { info.padEnd, p.length, -1 } } do
		if e[1] then
			local s0 = e[2] :: number
			local dir = e[3] :: number
			local A, B = sta(p, s0), sta(p, s0 + dir * SKIRT_W)
			local m = piece(info, s0 + dir * 1)
			for _, side in { -1, 1 } do
				local qa, qb = side * A.half, side * B.half
				local P00 = atH(A, qa, qa, -SKIRT_TOP)
				local P40 = atH(A, qa + side * SKIRT_W, qa, -SKIRT_TOP)
				local P44 = atH(B, qb + side * SKIRT_W, qb, -SKIRT_TOP - SKIRT_DROP)
				local P04 = atH(B, qb, qb, -SKIRT_TOP)
				Geometry.triangle(m, P00, P40, P44, SKIRT_T, SKIRT)
				Geometry.triangle(m, P00, P44, P04, SKIRT_T, SKIRT)
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Tee corner flares (kerb returns of r 20): an exact fan between the through road's kerb line and
-- the branch's kerb edge, with a skirt along the arc
-- ---------------------------------------------------------------------------------------------
local function pointInTri(p: Vector3, a: Vector3, b: Vector3, c: Vector3): boolean
	local function s(p1: Vector3, p2: Vector3, p3: Vector3): number
		return (p1.X - p3.X) * (p2.Z - p3.Z) - (p2.X - p3.X) * (p1.Z - p3.Z)
	end
	local d1, d2, d3 = s(p, a, b), s(p, b, c), s(p, c, a)
	local neg = d1 < -1e-9 or d2 < -1e-9 or d3 < -1e-9
	local pos = d1 > 1e-9 or d2 > 1e-9 or d3 > 1e-9
	return not (neg and pos)
end

-- How far b's height is off the line a -> c at b's plan position along it.
local FLAT_DEV = 0.005
local function offHeight(a: Vector3, b: Vector3, c: Vector3): number
	local ac = V(c.X - a.X, 0, c.Z - a.Z)
	local l2 = ac:Dot(ac)
	local t = if l2 > 1e-12 then math.clamp(V(b.X - a.X, 0, b.Z - a.Z):Dot(ac) / l2, 0, 1) else 0
	return math.abs(b.Y - (a.Y + (c.Y - a.Y) * t))
end

local function earClip(pts: { Vector3 }): { { Vector3 } }
	local idx: { number } = {}
	for i = 1, #pts do
		idx[i] = i
	end
	local area = 0
	for i = 1, #pts do
		local a, b = pts[i], pts[i % #pts + 1]
		area += a.X * b.Z - b.X * a.Z
	end
	local ccw = area > 0
	local tris: { { Vector3 } } = {}
	local guard = 0
	while #idx > 3 and guard < 400 do
		guard += 1
		local found = false
		local n = #idx
		for k = 1, n do
			local i0, i1, i2 = idx[(k - 2) % n + 1], idx[k], idx[k % n + 1]
			local a, b, c = pts[i0], pts[i1], pts[i2]
			local cr = (b.X - a.X) * (c.Z - a.Z) - (b.Z - a.Z) * (c.X - a.X)
			local scale = flatLen(b - a) * flatLen(c - a) + 1e-9
			if math.abs(cr) < 1e-4 * scale then
				if offHeight(a, b, c) <= FLAT_DEV then
					table.remove(idx, k) -- collinear: drop the middle vertex
					found = true
					break
				end
				-- collinear in plan but not in height (a kerb joint where the grade bends): it
				-- stays, never an ear itself, a corner of the ears beside it
				continue
			end
			if (cr > 0) == ccw then
				local inside = false
				for _, j in idx do
					if j ~= i0 and j ~= i1 and j ~= i2 and pointInTri(pts[j], a, b, c) then
						inside = true
						break
					end
				end
				if not inside then
					table.insert(tris, { a, b, c })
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
		table.insert(tris, { pts[idx[1]], pts[idx[2]], pts[idx[3]] })
	end
	return tris
end

local function flares(info: Info)
	local t = info.path
	for _, mo in info.mouths do
		if not mo.trail then
			local branch = mo.branch
			local binfo = infos[branch.id]
			local bEnd: BranchEnd? = nil
			for _, e in binfo.ends do
				if e.through == t then
					bEnd = e
				end
			end
			if bEnd == nil then
				continue
			end
			local atEnd = (bEnd :: BranchEnd).atEnd
			local sbE = if atEnd then branch.length else 0
			local bdir = if atEnd then -1 else 1 -- along the branch away from the through road
			for _, cn in { { mo.lo, -1, mo.cLo }, { mo.hi, 1, mo.cHi } } do
				local sc = cn[1] :: number
				local dir = cn[2] :: number
				local C = cn[3] :: Vector3
				local side = mo.side
				-- the branch's kerb edge at this corner (its lateral offset, from the end edge)
				local bt = sta(branch, sbE)
				local qb = (C.X - bt.x) * -bt.tz + (C.Z - bt.z) * bt.tx
				qb = if qb < 0 then -mo.hb else mo.hb
				local K0 = sta(t, sc)
				local K = atH(K0, side * K0.half, side * K0.half, 0)
				-- T: the through kerb line from the corner out to a = 20 at the through joints
				local Tpts: { Vector3 } = {}
				local js = info.joints
				local aEnd = sc + dir * FLARE_R
				for _, s in js do
					if (dir > 0 and s > sc + 0.05 and s < aEnd - 0.05) or (dir < 0 and s < sc - 0.05 and s > aEnd + 0.05) then
						local ts = sta(t, s)
						table.insert(Tpts, atH(ts, side * ts.half, side * ts.half, 0))
					end
				end
				if dir < 0 then
					-- outward order (decreasing station)
					local r: { Vector3 } = {}
					for i = #Tpts, 1, -1 do
						table.insert(r, Tpts[i])
					end
					Tpts = r
				end
				local TE = sta(t, aEnd)
				local Tend = atH(TE, side * TE.half, side * TE.half, 0)
				-- B: the branch kerb edge from the corner out to b = 20
				local BEs = sta(branch, sbE + bdir * FLARE_R)
				local Bend = at(BEs, qb, 0)
				local function kerbT(a: number): Vector3
					local ts = sta(t, sc + dir * a)
					return atH(ts, side * ts.half, side * ts.half, 0)
				end
				local function kerbB(b: number): Vector3
					return at(sta(branch, sbE + bdir * b), qb, 0)
				end
				-- the arc: a = 20 (1 - sin phi) along the kerb line, b = 20 (1 - cos phi) along the branch
				local NARC = 3
				local arc: { Vector3 } = {}
				for kk = 0, NARC do
					local phi = math.rad(90 * kk / NARC)
					local a, b = FLARE_R * (1 - math.sin(phi)), FLARE_R * (1 - math.cos(phi))
					local w = math.sin(phi)
					local pa, pb = kerbT(a), kerbB(b)
					local pt = pa + (pb - C) + (C - K) * w
					local y = pa.Y + (pb.Y - C.Y) + (C.Y - K.Y) * w
					arc[kk + 1] = V(pt.X, y, pt.Z)
				end
				arc[1] = Tend
				arc[NARC + 1] = Bend
				-- polygon: C, K, T..., arc (Tend .. Bend)
				local poly: { Vector3 } = { C }
				if (K - C).Magnitude > 0.02 then
					table.insert(poly, K)
				end
				for _, q in Tpts do
					table.insert(poly, q)
				end
				for _, q in arc do
					table.insert(poly, q)
				end
				-- back along the branch's kerb edge as built (its joints inside b = 20), to the corner
				local bside = if qb > 0 then 1 else -1
				local Bpts: { { any } } = {}
				for _, jt in binfo.J do
					local b = (jt.t.s - sbE) * bdir
					if b > 0.05 and b < FLARE_R - 0.05 then
						table.insert(Bpts, { b, corner(branch, jt, "k" .. bside, bside * jt.t.half, nil, 0) })
					end
				end
				table.sort(Bpts, function(x, y)
					return x[1] > y[1]
				end)
				for _, bp in Bpts do
					table.insert(poly, bp[2] :: Vector3)
				end
				local clean: { Vector3 } = {}
				for _, q in poly do
					if #clean == 0 or (q - clean[#clean]).Magnitude > 0.02 then
						table.insert(clean, q)
					end
				end
				if (clean[#clean] - clean[1]).Magnitude <= 0.02 then
					table.remove(clean)
				end
				-- drop points (nearly) on the line between their neighbours: no sliver triangles
				local k = 1
				while k <= #clean and #clean > 3 do
					local a, b, c = clean[(k - 2) % #clean + 1], clean[k], clean[k % #clean + 1]
					local ac = V(c.X - a.X, 0, c.Z - a.Z)
					local l = flatLen(ac)
					local off = if l > 1e-6 then math.abs((b.X - a.X) * ac.Z - (b.Z - a.Z) * ac.X) / l else 0
					-- (a point on the line in plan whose height is off it is kept: the through road's
					-- kerb bends there, at a joint, and a fan straight past it stood up to 0.09 off
					-- the kerb beside, 2026-12-02)
					if off < 0.03 and offHeight(a, b, c) <= FLAT_DEV then
						table.remove(clean, k)
					else
						if off < 0.03 and l > 1e-6 then
							-- onto the line in plan: earClip keeps it as a corner of the ears beside
							local tt = V(b.X - a.X, 0, b.Z - a.Z):Dot(ac) / (l * l)
							clean[k] = V(a.X + ac.X * tt, b.Y, a.Z + ac.Z * tt)
						end
						k += 1
					end
				end
				local m = piece(info, sc)
				for _, tri in earClip(clean) do
					Geometry.triangle(m, tri[1], tri[2], tri[3], SLAB, FLARE)
				end
				-- the skirt along the arc, outward normals; the end normals are the two roads' own
				local nrm: { Vector3 } = {}
				for kk = 1, NARC + 1 do
					local q0 = arc[math.max(1, kk - 1)]
					local q1 = arc[math.min(NARC + 1, kk + 1)]
					local tg = q1 - q0
					local n = V(-tg.Z, 0, tg.X)
					n = n / math.max(flatLen(n), 1e-6)
					if n:Dot(arc[kk] - C) < 0 then
						n = -n
					end
					nrm[kk] = n
				end
				nrm[1] = V(-TE.tz * side, 0, TE.tx * side)
				local bl = V(-BEs.tz, 0, BEs.tx) * (if qb > 0 then 1 else -1)
				nrm[NARC + 1] = bl
				for kk = 1, NARC do
					local i0, i1 = arc[kk], arc[kk + 1]
					local o0 = i0 + nrm[kk] * SKIRT_W - V(0, SKIRT_DROP, 0)
					local o1 = i1 + nrm[kk + 1] * SKIRT_W - V(0, SKIRT_DROP, 0)
					strip(m, i0 - V(0, SKIRT_TOP, 0), o0 - V(0, SKIRT_TOP, 0), o1 - V(0, SKIRT_TOP, 0), i1 - V(0, SKIRT_TOP, 0), SKIRT_T, SKIRT, SURF_TOL, false)
				end
			end
		end
	end
end

-- Guard rails, crib walls and the viaducts' piers, abutments and plaques: RoadsParts/Structures.
local Structures = require(script.Parent.RoadsParts.Structures)
local rails = Structures.rails
local walls = Structures.walls
local abutment = Structures.abutment
local piers = Structures.piers
local plaque = Structures.plaque

-- Direction and region signs: RoadsParts/Signs.
local Signs = require(script.Parent.RoadsParts.Signs)
local signJobs = Signs.signJobs
local teeSigns = Signs.teeSigns
local regionSigns = Signs.regionSigns

-- Gate plazas, footbridges, car bridges and pads: RoadsParts/Pads.
local Pads = require(script.Parent.RoadsParts.Pads)
local plaza = Pads.plaza
local footbridge = Pads.footbridge
local carBridge = Pads.carBridge
local pad = Pads.pad

-- ---------------------------------------------------------------------------------------------
-- Glasswater rock armour and the lava causeway lamps
-- ---------------------------------------------------------------------------------------------
local ROCKS = { rgb(112, 112, 108), rgb(128, 126, 120), rgb(96, 98, 100), rgb(140, 136, 128) }

local function armour(info: Info, st: Structure)
	local p = info.path
	local rng = Random.new(Island.SEED + 77)
	local s = st.s0
	while s < st.s1 do
		local m = piece(info, s + 32)
		for _, side in { -1, 1 } do
			local n = rng:NextInteger(6, 10)
			for _ = 1, n do
				local ss = math.min(st.s1, s + rng:NextNumber(0, 64))
				local t = sta(p, ss)
				local e = rng:NextNumber(12, 24)
				local q = side * (t.half + e)
				local x, z = t.x - t.tz * q, t.z + t.tx * q
				local g = IslandShape.height(x, z)
				local size = V(rng:NextNumber(4, 8), rng:NextNumber(3, 6), rng:NextNumber(4, 8))
				local cf = CFrame.new(V(x, g + size.Y * 0.12, z))
					* CFrame.Angles(rng:NextNumber(-0.5, 0.5), rng:NextNumber(0, math.pi * 2), rng:NextNumber(-0.5, 0.5))
				Geometry.part(m, size, cf, { Color = ROCKS[rng:NextInteger(1, #ROCKS)], Material = MAT.Rock, Name = "Armour" })
			end
		end
		s += 64
	end
end

local function causewayLamps(info: Info)
	local p = info.path
	for _, l in Island.CausewayLamps do
		local s = nearestStation(p, l[1], l[2])
		local t = sta(p, s)
		local m = piece(info, s)
		local q = (l[1] - t.x) * -t.tz + (l[2] - t.z) * t.tx
		local side = if q > 0 then 1 else -1
		local y = t.y + t.w * side * t.half
		local base = V(l[1], y - 1.4, l[2])
		lamp(m, base, 15.4, V(t.tz * side, 0, -t.tx * side), true)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------------------------
type Job = { d: number, run: () -> (), essential: boolean }

function Roads.build(parent: Instance, sliceMs: number): Model
	local t0 = os.clock()
	local function yield()
		if (os.clock() - t0) * 1000 >= sliceMs then
			task.wait()
			t0 = os.clock()
		end
	end
	local root = Instance.new("Model")
	root.Name = "Roads"
	root.Parent = parent
	setup()
	table.clear(signJobs)

	local jobs: { Job } = {}
	-- the gate plazas and footbridges first: every Roam car starts there
	local plazas = model(root, "Plazas", false)
	for _, g in Island.Gates do
		table.insert(jobs, {
			d = 0,
			essential = true,
			run = function()
				plaza(plazas, g)
			end,
		})
	end
	-- the car bridges: the paddock roads' way onto the island, so with the plazas
	local cars = model(root, "CarBridges", false)
	for i, span in Island.CarBridges.spans do
		table.insert(jobs, {
			d = 0,
			essential = true,
			run = function()
				carBridge(cars, span[1], span[2], i)
			end,
		})
	end
	local feet = model(root, "Footbridges", false)
	for i, span in Island.Footbridges.spans do
		table.insert(jobs, {
			d = 1,
			essential = false,
			run = function()
				footbridge(feet, span[1], span[2], i)
			end,
		})
	end
	local pads = model(root, "Pads", false)
	for _, pd in Island.Pads do
		table.insert(jobs, {
			d = math.sqrt(pd.x * pd.x + pd.z * pd.z),
			essential = false,
			run = function()
				pad(pads, pd)
			end,
		})
	end

	-- per-road plans (joints, rails, walls), sliced
	for _, info in infoList do
		local p = info.path
		if p.kind ~= "paved" then
			continue
		end
		joints(info, yield)
		yield()
		layout(info, yield)
		yield()
		runs(info, yield)
		info.root = model(root, p.id, false)
		-- one job per 64-stud piece, nearest the hub first
		local byPiece: { [number]: { number } } = {}
		local js = info.joints
		for i = 1, #js - 1 do
			local k = math.floor((js[i] + js[i + 1]) / 2 / PIECE) + 1
			local list = byPiece[k]
			if list == nil then
				list = {}
				byPiece[k] = list
			end
			table.insert(list, i)
		end
		for k, list in byPiece do
			local x, z = RoadPath.planAt(p, math.min(p.length, (k - 0.5) * PIECE))
			table.insert(jobs, {
				d = math.sqrt(x * x + z * z),
				essential = false,
				run = function()
					for _, i in list do
						segment(info, i)
					end
				end,
			})
		end
		-- the runs of one-box strips merged, once every piece of the road is built
		table.insert(jobs, {
			d = math.huge,
			essential = false,
			run = function()
				mergeRuns(info, yield)
			end,
		})
		-- the rest of the road's furniture as one job each
		local x, z = RoadPath.planAt(p, p.length / 2)
		local dMid = math.sqrt(x * x + z * z)
		table.insert(jobs, {
			d = dMid,
			essential = false,
			run = function()
				flares(info)
				padCorners(info)
				dashLine(info, yield)
			end,
		})
		table.insert(jobs, {
			d = dMid,
			essential = false,
			run = function()
				rails(info, yield)
			end,
		})
		table.insert(jobs, {
			d = dMid,
			essential = false,
			run = function()
				walls(info, yield)
			end,
		})
		table.insert(jobs, {
			d = dMid,
			essential = false,
			run = function()
				for _, st in p.structures do
					if st.kind == "viaduct" then
						piers(info, st, yield)
						abutment(info, st.s0, 1, true, yield)
						abutment(info, st.s1, -1, true, yield)
						plaque(info, st.s0 + 16, -1, st.name, true, 1)
						plaque(info, st.s1 - 16, 1, st.name, true, -1)
					elseif st.kind == "arch" then
						abutment(info, st.s0, -1, false, yield)
						abutment(info, st.s1, 1, false, yield)
					elseif st.kind == "causeway" then
						armour(info, st)
						plaque(info, st.s0 - 24, -1, st.name, false, -1)
						plaque(info, st.s1 + 24, 1, st.name, false, 1)
					end
					yield()
				end
				if info.lava then
					local lv = info.lava :: Range
					causewayLamps(info)
					plaque(info, lv.s0 - 24, -1, "Emberhold Causeway", false, -1)
					plaque(info, lv.s1 + 24, 1, "Emberhold Causeway", false, 1)
				end
			end,
		})
		yield()
	end
	-- signs (they look for clear ground, so they go after the plans)
	teeSigns(yield)
	yield()
	regionSigns(yield)
	yield()
	for _, sj in signJobs do
		local x, z = RoadPath.planAt(sj.info.path, sj.s)
		table.insert(jobs, {
			d = math.sqrt(x * x + z * z) + 1,
			essential = false,
			run = sj.build,
		})
	end
	table.sort(jobs, function(a, b)
		return a.d < b.d
	end)
	local failed = 0
	for _, job in jobs do
		local ok, err = xpcall(job.run, debug.traceback)
		if not ok then
			failed += 1
			warn("[Roads] build step failed:\n" .. tostring(err))
			if job.essential then
				error("[Roads] a gate plaza failed to build", 0)
			end
		end
		yield()
	end
	if failed > 0 then
		root:SetAttribute("FailedSteps", failed)
	end
	return root
end

-- For the offline checks (tools/measure_island): a paved road's joint lines from the last build,
-- each its station and, off the radial, its plan direction u (left) and lateral scale lam.
function Roads.jointLines(id: string): { { s: number, u: Vector3?, lam: number } }
	local info = infos[id]
	local out = {}
	if info then
		for _, J in info.J do
			table.insert(out, { s = J.t.s, u = J.u, lam = J.lam })
		end
	end
	return out
end

Structures.bind({
	flatLen = flatLen,
	noYield = noYield,
	piece = piece,
	inMouthCircle = inMouthCircle,
})

Signs.bind({
	infos = infos,
	infoList = infoList,
	endName = endName,
	piece = piece,
})

Pads.bind({
	flatLen = flatLen,
	padMouths = padMouths,
})

return Roads
