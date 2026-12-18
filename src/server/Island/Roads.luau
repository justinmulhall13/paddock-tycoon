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
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Island = require(Shared.Config.Island)
local RoadPath = require(Shared.Island.RoadPath)
local IslandShape = require(Shared.Island.IslandShape)
local Breakable = require(script.Parent.Parent.Build.Breakable)

type Path = RoadPath.Path
type Structure = RoadPath.Structure
type Props = Geometry.PartProps

local Roads = {}

local RB = Island.RoadBuild
local V = Vector3.new
local UP = V(0, 1, 0)

local PIECE = 64 -- road piece length (RoadPath pieces: 8 samples of 8)
local SLAB = 3 -- slab, kerb, mouth and flare thickness
local KERB_SINK = 0.02 -- road kerb tops sit this far under the asphalt (no coplanar slivers to flicker)
-- The most a strip's far corner may move (vertically) off RoadPath.surfaceY so the strip is one
-- planar piece; near corners are always exact, so no joint steps more than this. A strip that
-- needs more (a graded curve's helical twist) is built as two exact triangles.
local SURF_TOL = 0.045
local HIDDEN_TOL = 0.12 -- girders, hidden under the deck slab
local SKIRT_W = RB.skirt -- 4
local SKIRT_TOP = 0.05 -- skirt top under the kerb top at the kerb
local SKIRT_DROP = RB.skirtDrop -- 0.95 more by 4 out
local SKIRT_T = 1.2
-- Pad corners and hairpin inner sides: the skirt corner that stands alone on the diagonal (a pad's
-- outside corner, a hairpin's merged outer corner) sits this much deeper than the skirt tip. The
-- terrain's 4-stud columns cannot follow those small triangles, so at the tip depth the ground
-- would lie almost in their plane over a quarter of their area; deeper, the ground crosses them
-- as steeply as it crosses the straight skirts (it buries every tip by 4 out).
local SKIRT_CORNER_SINK = 0.8
-- A road skirt built as triangles (graded curves, hairpin corners): each triangle is two right
-- wedges. A wedge whose whole top lies at least SKIRT_BURIED under the ground is left out: it is
-- hidden anyway, so the part is saved. Only the vertical voxel rule is measured in Studio
-- (Terrain.luau); how the engine meshes the surface between two column centres is not, so the
-- ground here is the lower of the two triangulations of the 4-stud column heights (they bracket
-- the bilinear surface, and a mesher through the column centres splits each cell along one
-- diagonal or the other), and SKIRT_BURIED covers smoothing and quantisation on top. A wedge that
-- lies near the ground's plane stays: leaving it out could open a notch where the real surface
-- dips under the model. tools/measure_island.luau checks every wedge left out against both
-- triangulations. Relax SKIRT_BURIED only after Studio shows the mesh between columns.
local SKIRT_BURIED = 0.25
local FLARE_R = RB.flare -- 20
local DASH, DASH_EVERY, DASH_W, DASH_PROUD, DASH_T = 12, 24, 0.5, 0.05, 0.2
local POST_E, POST_W, POST_TOP = 5, 0.4, 2.6 -- guard rail posts: centre beyond the kerb edge
local BEAM_E, BEAM_W, BEAM_H, BEAM_Y = 4.65, 0.3, 0.9, 1.95 -- beam centre (inner face 4.5)
local BAR_W, BAR_H, BAR_Y = 1.6, 5, 2.0 -- CarBarrier: its inner face on the beam's (4.5 out, centre 5.3)
local PARAPET_W, PARAPET_H = 1, 2.5
local PARAPET_LIP = 0.05 -- viaduct parapet bottoms reach this far under the deck slab's bottom
local GIRDER_TOP, GIRDER_T = 2.9, 6.1 -- girder top 0.1 inside the slab, bottom at deck - 9
local ABUT = 6 -- abutment length under each viaduct end
-- a guard rail that stops short of a viaduct's or the arch's deck by this much or less runs on to
-- the abutment and overlaps the parapet along the road by RAIL_OVERLAP
local ABUT_REACH, RAIL_OVERLAP = 64, 4
-- ...and over its last RAIL_TURN before the abutment line turns in, beam and CarBarrier together,
-- until the CarBarrier's inner face lies on the deck's own: on a viaduct the parapet's inner face
-- (the asphalt edge: the approach's kerb is squeezed out), on the arch the kerb edge (the pylons'
-- and the deck collider's inner face), the beam 0.02 behind it inside the parapet. A car running
-- the kerb or the verge into the deck end meets a 20 degree glancing face, never a square end
-- (2026-12-02: the turn ended 1.02 outside the parapet's inner face, leaving its end square to
-- the kerb lane). An end-side with no rail to run on gets a rail of its own, RAIL_LEAD straight
-- before the turn.
local RAIL_TURN, RAIL_LEAD = 16, 8
-- ...shortened to no less than RAIL_TURN_MIN (a 40 degree turn on a viaduct) where a trail's mouth
-- comes close to the deck end (the Lava Track beside the Cinder Lands Viaduct's north end): only
-- that run may come nearer a trail than an ordinary run (FLARE_R + 6 short of a mouth), and its
-- CarBarrier's far end still stands TRAIL_ROOM clear of the trail's verge in plan, so a kart that
-- cuts in early or runs the trail's edge never meets a rail's end or back (see trailClear)
local RAIL_TURN_MIN, TRAIL_ROOM = 7, 2.25
local WALL_E0, WALL_E1 = 6, 14 -- crib wall band beyond the kerb edge
local SIGN_PPS = 20
local SIGN_CLEAR = 8 -- signs stand at least this far beyond the verge
local BRIDGE_SIGN_W = 22 -- a bridge's name sign on its pad (the direction boards' width)
local BRIDGE_SIGN_GAP = 2 -- its board's inner edge beyond the deck slab's edge
local BRIDGE_SIGN_INSETS = { 6, 10, 14, 18, 24, 30 } -- its board from the pad edge, nearest first
local FONT = Font.fromEnum(Enum.Font.FredokaOne)
local MAT = Enum.Material

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

local WHITE = rgb(255, 255, 255)
local ASPHALT: Props = { Color = rgb(52, 54, 58), Material = MAT.Asphalt, Name = "Road" }
local MOUTH: Props = { Color = rgb(52, 54, 58), Material = MAT.Asphalt, Name = "Mouth" }
local KERB: Props = { Color = rgb(178, 178, 172), Material = MAT.Concrete, CastShadow = false, Name = "Kerb" }
local KERB_WHITE: Props = { Color = rgb(238, 238, 232), Material = MAT.Concrete, CastShadow = false, Name = "Kerb" }
local KERB_GREY: Props = { Color = rgb(122, 122, 128), Material = MAT.Concrete, CastShadow = false, Name = "Kerb" }
local SKIRT: Props = { Color = rgb(126, 124, 116), Material = MAT.Concrete, CastShadow = false, Name = "Skirt" }
local FLARE: Props = { Color = rgb(178, 178, 172), Material = MAT.Concrete, CastShadow = false, Name = "Flare" }
local LINE: Props = {
	Color = rgb(238, 238, 232),
	Material = MAT.SmoothPlastic,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	CastShadow = false,
	Name = "Line",
}
local RAIL: Props = { Color = rgb(178, 184, 190), Material = MAT.Metal, CanCollide = false, CanQuery = false, CanTouch = false, Name = "Rail" }
local POST: Props = { Color = rgb(118, 124, 132), Material = MAT.Metal, CanCollide = false, CanQuery = false, CanTouch = false, Name = "RailPost" }
local COLLIDER: Props = {
	Transparency = 1,
	CastShadow = false,
	CanQuery = false,
	CanTouch = false,
	CanCollide = true,
	CollisionGroup = "CarBarrier",
	Name = "Collider",
}
-- the gate plazas' quay and end rails: the beam, posts and CarBarrier let walkers through
-- (Services/Physics), so an invisible wall on the rail's line, from under the deck to past any jump,
-- keeps them out of the channel (as the paddock fences' FootWall, Build/Base). Cars never see it.
local FOOT_WALL: Props = {
	Transparency = 1,
	CastShadow = false,
	CanQuery = false,
	CanTouch = false,
	CanCollide = true,
	CollisionGroup = "FootBarrier",
	Name = "FootWall",
}
local FOOT_W, FOOT_Y0, FOOT_Y1 = 1, -0.5, 10 -- thickness; bottom and top over the deck
local CHEVRON: Props = { Color = rgb(200, 40, 36), Material = MAT.SmoothPlastic, CanCollide = false, CanQuery = false, CanTouch = false, Name = "Chevron" }
local CHEVRON_BAR: Props = { Color = rgb(246, 246, 240), Material = MAT.SmoothPlastic, CanCollide = false, CanQuery = false, CanTouch = false, CastShadow = false, Name = "ChevronBar" }
local PARAPET: Props = { Color = rgb(188, 186, 178), Material = MAT.Concrete, Name = "Parapet" }
local GIRDER: Props = { Color = rgb(160, 158, 152), Material = MAT.Concrete, Name = "Girder" }
local PIER: Props = { Color = rgb(150, 148, 142), Material = MAT.Concrete, Name = "Pier" }
local ABUTMENT: Props = { Color = rgb(144, 142, 136), Material = MAT.Concrete, Name = "Abutment" }
local CRIB: Props = { Color = rgb(108, 106, 100), Material = MAT.Slate, Name = "CribWall" }
local COPING: Props = { Color = rgb(168, 166, 158), Material = MAT.Concrete, Name = "Coping" }
local PILASTER: Props = { Color = rgb(150, 148, 140), Material = MAT.Concrete, Name = "Pilaster" }
local TILE_A: Props = { Color = rgb(150, 150, 156), Material = MAT.Concrete, Name = "Tile" }
local TILE_B: Props = { Color = rgb(143, 143, 150), Material = MAT.Concrete, Name = "Tile" }
local BORDER: Props = { Color = rgb(104, 104, 110), Material = MAT.Concrete, Name = "TileBorder" }
local QUAY: Props = { Color = rgb(96, 94, 90), Material = MAT.Slate, Name = "QuayWall" }
local END_WALL: Props = { Color = rgb(96, 94, 90), Material = MAT.Slate, Name = "EndWall" }
local PAINT: Props = {
	Color = rgb(240, 240, 234),
	Material = MAT.SmoothPlastic,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	CastShadow = false,
	Name = "BayLine",
}
local BOLLARD: Props = { Color = rgb(186, 184, 176), Material = MAT.Concrete, Name = "Bollard" }
local KIOSK: Props = { Color = rgb(214, 208, 196), Material = MAT.Concrete, Name = "Gatehouse" }
local KIOSK_ROOF: Props = { Color = rgb(70, 74, 82), Material = MAT.Metal, Name = "GatehouseRoof" }
local KIOSK_GLASS: Props = { Color = rgb(60, 92, 112), Material = MAT.Glass, CanCollide = false, Name = "GatehouseWindow" }
local PLANTER: Props = { Color = rgb(168, 160, 148), Material = MAT.Concrete, Name = "Planter" }
local SHRUB: Props = {
	Color = rgb(72, 128, 60),
	Material = MAT.Grass,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	Name = "PlanterShrub",
}
-- the apron leading a trail up to the through road's kerb at its mouth (see segment)
local TRAIL_APRON, TRAIL_APRON_SINK, TRAIL_APRON_T = 6, 0.15, 2
local function trailApron(at: Vector3): Props
	local name = IslandShape.material(IslandShape.Zone.Trail, at.Y, 0, at.X, at.Z, 0)
	local c = Island.MaterialColors[name]
	return { Color = rgb(c[1], c[2], c[3]), Material = (MAT :: any)[name], CastShadow = false, Name = "TrailApron" }
end
local DECK: Props = { Color = rgb(152, 112, 74), Material = MAT.WoodPlanks, Name = "FootbridgeDeck" }
local STEEL: Props = { Color = rgb(118, 124, 132), Material = MAT.Metal, Name = "FootbridgeGirder" }
local PILE: Props = { Color = rgb(160, 158, 152), Material = MAT.Concrete, Name = "Pile" }
local BENT_CAP: Props = { Color = rgb(150, 148, 142), Material = MAT.Concrete, Name = "BentCap" }
local GLASS: Props = { Color = rgb(190, 222, 238), Material = MAT.Glass, Transparency = 0.45, CanCollide = true, Name = "GlassRail" }
local LAMP_POST: Props = { Color = rgb(70, 74, 82), Material = MAT.Metal, Name = "LampPost" }
local LAMP_ARM: Props = { Color = rgb(70, 74, 82), Material = MAT.Metal, CanCollide = false, Name = "LampArm" }
local LAMP_HEAD: Props = {
	Color = rgb(255, 236, 196),
	Material = MAT.Neon,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	CastShadow = false,
	Name = "LampHead",
}
local SIGN_POST: Props = { Color = rgb(118, 124, 132), Material = MAT.Metal, Name = "SignPost" }
local GREEN = rgb(18, 96, 58)
local BROWN = rgb(96, 60, 34)
local SIGN_GREEN: Props = { Color = GREEN, Material = MAT.SmoothPlastic, Name = "SignBoard" }
local SIGN_BROWN: Props = { Color = BROWN, Material = MAT.SmoothPlastic, Name = "SignBoard" }
local PLAQUE: Props = { Color = BROWN, Material = MAT.SmoothPlastic, CanCollide = false, CanQuery = false, CanTouch = false, Name = "Plaque" }
local LAMP_LIGHT = rgb(255, 222, 170)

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

-- A box from a to b (centre line), w wide, h tall, extended extA / extB past the ends.
local function beam(m: Instance, a: Vector3, b: Vector3, w: number, h: number, extA: number, extB: number, props: Props): Part?
	local d = b - a
	local len = d.Magnitude
	if len < 0.05 then
		return nil
	end
	local u = d / len
	local a2, b2 = a - u * extA, b + u * extB
	local mid = (a2 + b2) / 2
	return Geometry.part(m, V(w, h, len + extA + extB), CFrame.lookAt(mid, b2), props)
end

-- A vertical box w (along x) by d (along the heading t) from y0 to y1, centred on (x, z).
local function column(m: Instance, x: number, z: number, tx: number, tz: number, y0: number, y1: number, w: number, d: number, props: Props): Part?
	if y1 - y0 < 0.05 then
		return nil
	end
	local c = V(x, (y0 + y1) / 2, z)
	-- local X across (the lateral +1, (-tz, tx): heading x Up), Z along -t: right-handed with Y up
	return Geometry.part(m, V(w, y1 - y0, d), CFrame.fromMatrix(c, V(-tz, 0, tx), UP, V(-tx, 0, -tz)), props)
end

local function model(parent: Instance, name: string, atomic: boolean): Model
	local mdl = Instance.new("Model")
	mdl.Name = name
	if atomic then
		mdl.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	end
	mdl.Parent = parent
	return mdl
end

local function neon(p: BasePart)
	CollectionService:AddTag(p, "NightNeon")
end

local function nightLight(parent: Instance, range: number, brightness: number)
	local l = Instance.new("PointLight")
	l.Name = "NightLight"
	l.Range = range
	l.Brightness = brightness
	l.Color = LAMP_LIGHT
	l.Shadows = false
	l.Parent = parent
	CollectionService:AddTag(l, "NightLight")
end

-- A street lamp standing on `base` (its foot sunk 0.6), the arm reaching `dir` (flat unit vector).
-- Breakable (Config/Breakables): a car snaps it at the base and it topples.
local function lamp(parent: Instance, base: Vector3, height: number, dir: Vector3, withLight: boolean)
	local top = base.Y + height
	local m = Breakable.new(parent, "Lamp", CFrame.lookAt(base, base + dir))
	Breakable.pole(Geometry.part(m, V(0.7, height + 0.6, 0.7), CFrame.new(V(base.X, base.Y + (height - 0.6) / 2, base.Z)), LAMP_POST))
	local armLen = 3.4
	local a0 = V(base.X, top - 0.5, base.Z)
	local a1 = a0 + dir * armLen
	beam(m, a0, a1, 0.4, 0.4, 0, 0, LAMP_ARM)
	local headC = a1 - dir * 0.9 - V(0, 0.43, 0)
	local head = Geometry.part(m, V(1.1, 0.5, 2.0), CFrame.lookAt(headC, headC + dir), LAMP_HEAD)
	neon(head)
	if withLight then
		nightLight(head, 52, 1.6)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Signs (SurfaceGui, FredokaOne, white on dark green or brown, arrows from rotated Frames)
-- ---------------------------------------------------------------------------------------------
local function surface(board: BasePart): SurfaceGui
	local g = Instance.new("SurfaceGui")
	g.Name = "Sign"
	g.Face = Enum.NormalId.Front
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = SIGN_PPS
	g.LightInfluence = 0.3
	g.MaxDistance = 700
	g.Parent = board
	return g
end

local function text(g: Instance, s: string, x: number, y: number, w: number, h: number, size: number, align: Enum.TextXAlignment)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.FontFace = FONT
	t.Text = s
	t.TextColor3 = WHITE
	t.TextSize = size
	t.TextStrokeTransparency = 0.7
	t.TextXAlignment = align
	t.TextYAlignment = Enum.TextYAlignment.Center
	t.Position = UDim2.fromScale(x, y)
	t.Size = UDim2.fromScale(w, h)
	t.Parent = g
end

local function bar(parent: Instance, cx: number, cy: number, w: number, h: number, rot: number)
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.BackgroundColor3 = WHITE
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset(cx, cy)
	f.Size = UDim2.fromOffset(w, h)
	f.Rotation = rot
	f.Parent = parent
end

-- An arrow `size` px square centred at (x, y) px on the canvas, pointing up rotated by `rot` degrees
-- (0 ahead, -90 left, 90 right).
local function arrow(g: Instance, x: number, y: number, size: number, rot: number)
	local box = Instance.new("Frame")
	box.BackgroundTransparency = 1
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromOffset(x, y)
	box.Size = UDim2.fromOffset(size, size)
	box.Rotation = rot
	box.Parent = g
	local w = math.max(6, math.floor(size * 0.16))
	bar(box, size / 2, size * 0.58, w, math.floor(size * 0.78), 0)
	local head = math.floor(size * 0.5)
	bar(box, size / 2 - head * 0.33, size * 0.27, w, head, -45)
	bar(box, size / 2 + head * 0.33, size * 0.27, w, head, 45)
end

export type SignLine = { text: string, arrow: number? }

-- A sign board w x h studs at `centre`, its face toward `facing` (flat unit vector), on two posts
-- down to the ground. Returns the board.
local function signBoard(m: Instance, centre: Vector3, facing: Vector3, w: number, h: number, props: Props): Part
	local board = Geometry.part(m, V(w, h, 0.4), CFrame.lookAt(centre, centre + facing), props)
	local right = facing:Cross(UP)
	for _, k in { -1, 1 } do
		local px, pz = centre.X + right.X * k * (w / 2 - 2), centre.Z + right.Z * k * (w / 2 - 2)
		local bx, bz = px - facing.X * 0.45, pz - facing.Z * 0.45
		local g = math.min(IslandShape.height(bx, bz), IslandShape.height(bx + 0.3, bz + 0.3), IslandShape.height(bx - 0.3, bz - 0.3))
		local y0 = g - 1.5
		local y1 = centre.Y + h / 2 - 0.5
		if y1 - y0 > 0.1 then
			Geometry.part(m, V(0.5, y1 - y0, 0.5), CFrame.lookAt(V(bx, (y0 + y1) / 2, bz), V(bx + facing.X, (y0 + y1) / 2, bz + facing.Z)), SIGN_POST)
		end
	end
	return board
end

-- direction sign: rows of {text, arrow}
local function directionSign(m: Instance, centre: Vector3, facing: Vector3, lines: { SignLine })
	local W, H = 22, 3.2 * #lines + 1.4
	local board = signBoard(m, centre, facing, W, H, SIGN_GREEN)
	local g = surface(board)
	local px, rowH = W * SIGN_PPS, 3.2 * SIGN_PPS
	local top = 0.7 * SIGN_PPS
	for i, line in lines do
		local cy = top + rowH * (i - 0.5)
		if line.arrow ~= nil then
			arrow(g, 1.9 * SIGN_PPS, cy, math.floor(2.4 * SIGN_PPS), line.arrow :: number)
		end
		text(g, line.text, 3.8 / W, (cy - rowH / 2) / (H * SIGN_PPS), (W - 4.6) / W, rowH / (H * SIGN_PPS), 46, Enum.TextXAlignment.Left)
	end
	local _ = px
end

-- place sign: a title and an optional subtitle on brown
local function placeSign(m: Instance, centre: Vector3, facing: Vector3, w: number, title: string, subtitle: string?, kicker: string?)
	local rows = 1 + (if subtitle then 0.55 else 0) + (if kicker then 0.5 else 0)
	local H = 3.6 * rows + 1.2
	local board = signBoard(m, centre, facing, w, H, SIGN_BROWN)
	local g = surface(board)
	local y = 0.6 / H
	if kicker then
		text(g, kicker, 0.04, y, 0.92, 1.8 / H, 34, Enum.TextXAlignment.Center)
		y += 1.8 / H
	end
	text(g, title, 0.04, y, 0.92, 3.6 / H, if w >= 30 then 90 else 60, Enum.TextXAlignment.Center)
	y += 3.6 / H
	if subtitle then
		text(g, subtitle, 0.04, y, 0.92, 2.0 / H, 40, Enum.TextXAlignment.Center)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Stations
-- ---------------------------------------------------------------------------------------------
type Sta = { s: number, x: number, z: number, tx: number, tz: number, y: number, w: number, half: number, k: number }

local function sta(p: Path, s: number): Sta
	local x, z, tx, tz, k = RoadPath.planAt(p, s)
	local y = RoadPath.heightAt(p, s)
	return { s = s, x = x, z = z, tx = tx, tz = tz, y = y, w = RoadPath.warpSlope(p, s), half = RoadPath.halfAt(p, s), k = k }
end

-- the point at lateral offset q on the road surface at q, raised dy. The lateral +1, (-tz, tx), is
-- the plan's left with +z drawn up (the island tools' convention) and, as heading x Up, the right
-- of a driver going +s: signs and arrows meant for drivers take it as the right.
local function at(t: Sta, q: number, dy: number): Vector3
	return V(t.x - t.tz * q, t.y + t.w * q + dy, t.z + t.tx * q)
end

-- the point at lateral offset q, at the surface height of lateral offset qh, raised dy
local function atH(t: Sta, q: number, qh: number, dy: number): Vector3
	return V(t.x - t.tz * q, t.y + t.w * qh + dy, t.z + t.tx * q)
end

-- station on a path nearest (x, z), refined from a guess by Newton steps along the tangent
local function project(p: Path, x: number, z: number, guess: number): number
	local s = guess
	for _ = 1, 12 do
		local px, pz, tx, tz = RoadPath.planAt(p, s)
		local ds = (x - px) * tx + (z - pz) * tz
		s = math.clamp(s + ds, 0, p.length)
		if math.abs(ds) < 1e-5 then
			break
		end
	end
	return s
end

-- The exact surface height above a plan point (at lateral qh if given: the skirt hangs from the
-- kerb edge's height).
local function surfY(p: Path, x: number, z: number, guess: number, qh: number?): number
	local s = project(p, x, z, guess)
	local px, pz, tx, tz = RoadPath.planAt(p, s)
	local q = (x - px) * -tz + (z - pz) * tx
	return RoadPath.heightAt(p, s) + RoadPath.warpSlope(p, s) * (if qh ~= nil then qh else q)
end

local function nearestStation(p: Path, x: number, z: number): number
	local best, bs = math.huge, 0
	for i = 1, p.n do
		local d = (p.xs[i] - x) ^ 2 + (p.zs[i] - z) ^ 2
		if d < best then
			best, bs = d, p.ss[i]
		end
	end
	return project(p, x, z, bs)
end

-- the vertical radius the inner kerb edge sees (RoadPath.vCurveR)
local function vCurveR(p: Path, s: number): number
	return RoadPath.vCurveR(p, s, true)
end

local function inHairpin(p: Path, s: number): boolean
	for _, h in p.hairpins do
		if s >= h[1] and s <= h[2] then
			return true
		end
	end
	return false
end

-- ---------------------------------------------------------------------------------------------
-- The network: mouths, ends, joints
-- ---------------------------------------------------------------------------------------------
type Mouth = {
	side: number, -- through road side of the branch
	lo: number, -- through stations of the branch's kerb corners
	hi: number,
	cLo: Vector3, -- the branch's end-edge corners (exact branch surface)
	cHi: Vector3,
	trail: boolean,
	branch: Path,
	hb: number, -- branch half (kerb edge)
	x: number, -- the tee point (spec table)
	z: number,
}
type BranchEnd = { atEnd: boolean, flare: boolean, through: Path, side: number, s: number }
type Range = { s0: number, s1: number }
-- tight: the 8-stud stations flagged tight; p0..p1 (default s0..s1): where its posts stand (a run
-- that overlaps a viaduct's parapet keeps its posts off the span)
-- e0/e1: where the inner face ends up at a deck end p0/p1 (beyond the kerb edge), t0/t1 the turn's
-- length there (see RAIL_TURN)
type RailRun = {
	s0: number,
	s1: number,
	tight: { number },
	p0: number?,
	p1: number?,
	e0: number?,
	e1: number?,
	t0: number?,
	t1: number?,
}
-- a joint line: radial (u nil) or along u (plan unit, left) with lateral offsets scaled by lam; ov
-- holds corners a neighbouring rectangle has squared ("a1", "k-1", "k1", "d-1", "d1": asphalt left
-- edge, kerb outer edges, skirt outer edges), whose plan positions both segments share. A branch's
-- end joint at a flared tee takes its corner heights from the through road's surface (tee, near
-- station teeS), as the mouth beside it does: the branch's own crossfall there is not the through
-- road's, and the two met in 0.08 to 0.11 lips at the mouth's corners (2026-12-02)
type Joint = { t: Sta, u: Vector3?, lam: number, ov: { [string]: Vector3 }, tee: Path?, teeS: number? }
-- a segment's plan: its asphalt as built (corners and whether it is one plane), and for a rectangle
-- the strips it builds as single Parts (corner lists in loop order)
type SegPlan = {
	skip: boolean,
	planned: boolean,
	aR: Vector3,
	aL: Vector3,
	bL: Vector3,
	bR: Vector3,
	flat: boolean,
	rect: boolean,
	kerb: { [number]: { Vector3 } },
	skirt: { [number]: { Vector3 } },
}
type Info = {
	path: Path,
	def: any,
	cls: any,
	mouths: { Mouth },
	ends: { BranchEnd },
	padStart: boolean,
	padEnd: boolean,
	plaza: { side: number, s0: number, s1: number }?,
	lava: Range?,
	joints: { number },
	kinds: { string }, -- per segment (index of its first joint): "R" rectangle or "T" trapezoid
	jrot: { [number]: { u: Vector3, lam: number } }, -- the joints off the radial
	J: { Joint },
	seg: { SegPlan },
	rails: { [number]: { RailRun } },
	walls: { [number]: { Range } },
	root: Model?,
	pieces: { [number]: Model },
	boxes: { [number]: { [string]: Part } }, -- per segment: its strips built as one box Part (segment)
}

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

-- ---------------------------------------------------------------------------------------------
-- Road signs: direction signs at every tee, region signs where the road crosses a region boundary
-- ---------------------------------------------------------------------------------------------
-- a clear spot for a sign beside `p` at station s on `side` (the board's inner edge SIGN_CLEAR
-- past the verge); nil when the spot is on a structure, a hairpin or another road
local function signSpot(info: Info, s: number, side: number, w: number): (Vector3?, Sta?)
	local p = info.path
	if s < 10 or s > p.length - 10 then
		return nil, nil
	end
	local st = RoadPath.structureAt(p, s)
	if st ~= nil or inHairpin(p, s) then
		return nil, nil
	end
	local t = sta(p, s)
	local e = p.verge + SIGN_CLEAR + w / 2
	local q = side * (t.half + e)
	local cx, cz = t.x - t.tz * q, t.z + t.tx * q
	local y = t.y + t.w * side * t.half
	-- clear of every road surface and verge (this one included, beyond a few stations)
	for _, k in { -w / 2, 0, w / 2 } do
		local qq = side * (t.half + e + k)
		local x, z = t.x - t.tz * qq, t.z + t.tx * qq
		for _, id in RoadPath.piecesNear(x, z, 80) do
			local op, os, od = RoadPath.pieceNearest(id, x, z)
			if op ~= nil then
				local oh = RoadPath.halfAt(op, os) + op.verge + 4
				if od < oh and not (op == p and math.abs(os - s) < 2) then
					return nil, nil
				end
			end
		end
		local g = IslandShape.height(x, z)
		if g > y + 4 or g < y - 14 or IslandShape.isWater(x, z) then
			return nil, nil
		end
		for _, pd in Island.Pads do
			if math.abs(x - pd.x) < pd.hx + 20 and math.abs(z - pd.z) < pd.hz + 20 then
				return nil, nil
			end
		end
	end
	local g = IslandShape.height(cx, cz)
	return V(cx, math.max(y, g) + 4.5, cz), t
end

local function findSpot(info: Info, s: number, side: number, w: number, away: number): (Vector3?, Sta?)
	for _, d in { 0, 20, -20, 40, -40, 70, 100, 130, 160, 200 } do
		local c, t = signSpot(info, s + d * away, side, w)
		if c then
			return c, t
		end
	end
	return nil, nil
end

type SignJob = { info: Info, s: number, build: () -> () }
local signJobs: { SignJob } = {}

local function teeSigns(yield: () -> ())
	for _, info in infoList do
		yield()
		local t = info.path
		for _, mo in info.mouths do
			local binfo = infos[mo.branch.id]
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
			-- where the branch goes: its far end, or its own sign name (Island.SignDestinations: one
			-- name, or one for the tee the branch starts from and one for the tee it ends on)
			local named = Island.SignDestinations[mo.branch.id]
			local branchDest = if type(named) == "table" then (if atEnd then named.atEnd else named.atStart) else named
			branchDest = branchDest or endName(binfo, not atEnd)
			local fwd, back = endName(info, true), endName(info, false)
			local sm = (mo.lo + mo.hi) / 2
			-- on the through road, both approaches: right side of travel (the lateral +1, (-tz, tx),
			-- is heading x Up, the right of a driver going +s), the left where the right has no spot
			for _, travel in { 1, -1 } do
				local sSign = sm - travel * 70
				local side = travel -- right of travel
				local w = 22
				local c, ts = findSpot(info, sSign, side, w, -travel)
				if c == nil then
					c, ts = findSpot(info, sSign, -side, w, -travel)
				end
				if c == nil then
					-- nothing clear 70 to 270 before the tee (Ember Basin Road eastbound comes off the
					-- Cinder Lands Viaduct 23 before the Lava Track's mouth): the first clear spot
					-- nearer the tee, every 2 studs up to the mouth's near edge, right then left
					local sNear = if travel > 0 then mo.lo else mo.hi
					for _, sd in { side, -side } do
						local sq = sSign + travel * 2
						while c == nil and (sNear - sq) * travel >= 0 do
							c, ts = signSpot(info, sq, sd, w)
							sq += travel * 2
						end
					end
				end
				if c and ts then
					local cc, tt = c :: Vector3, ts :: Sta
					local facing = V(-tt.tx * travel, 0, -tt.tz * travel)
					-- the branch is on side mo.side: on the driver's right when that is the side of travel
					local turn = if mo.side * travel > 0 then 90 else -90
					local lines: { SignLine } = {
						{ text = branchDest, arrow = turn },
						{ text = if travel > 0 then fwd else back, arrow = 0 },
					}
					table.insert(signJobs, {
						info = info,
						s = tt.s,
						build = function()
							directionSign(piece(info, tt.s), cc, facing, lines)
						end,
					})
				end
			end
			-- on the branch, approaching the tee
			local b = mo.branch
			local travel = if atEnd then 1 else -1
			local sSign = if atEnd then b.length - 70 else 70
			local c, ts = findSpot(binfo, sSign, travel, 22, -travel)
			if c == nil then
				c, ts = findSpot(binfo, sSign, -travel, 22, -travel)
			end
			if c and ts then
				local cc, tt = c :: Vector3, ts :: Sta
				local dx, dz = tt.tx * travel, tt.tz * travel
				local facing = V(-dx, 0, -dz)
				local bt = sta(t, sm)
				-- through +s is a right turn when it points to the right of the branch's travel
				-- ((-dz, dx), heading x Up)
				local rightX, rightZ = -dz, dx
				local plusRight = bt.tx * rightX + bt.tz * rightZ > 0
				local lines: { SignLine } = {
					{ text = fwd, arrow = if plusRight then 90 else -90 },
					{ text = back, arrow = if plusRight then -90 else 90 },
				}
				table.insert(signJobs, {
					info = binfo,
					s = tt.s,
					build = function()
						if binfo.root == nil then
							binfo.root = model(infos[info.path.id].root.Parent :: Instance, b.id, false)
						end
						directionSign(piece(binfo, tt.s), cc, facing, lines)
					end,
				})
			end
		end
	end
end

local function regionSigns(yield: () -> ())
	for _, info in infoList do
		local p = info.path
		if p.kind == "bridge" then
			continue
		end
		local prev = nil
		local s = 0
		while s <= p.length do
			local x, z = RoadPath.planAt(p, s)
			local r = IslandShape.regionAt(x, z)
			if r.scale > 0 then
				if prev ~= nil and r.id ~= (prev :: any).id then
					local from, to = prev :: Island.Region, r
					-- one sign each way, on the right of travel (the side of travel), naming the region
					-- ahead; none where the right has no clear spot (a fallback to the left would add 9
					-- signs and take the SurfaceGuis to 136 of 140)
					for _, travel in { 1, -1 } do
						local name = if travel > 0 then to.name else from.name
						local c, ts = findSpot(info, s - travel * 30, travel, 18, -travel)
						if c and ts then
							local cc, tt = c :: Vector3, ts :: Sta
							local facing = V(-tt.tx * travel, 0, -tt.tz * travel)
							table.insert(signJobs, {
								info = info,
								s = tt.s,
								build = function()
									placeSign(piece(info, tt.s), cc, facing, 18, name, nil, "Now entering")
								end,
							})
						end
					end
				end
				prev = r
			end
			s += 16
			yield()
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Gate plazas and footbridges (§1.4)
-- ---------------------------------------------------------------------------------------------
local function plaza(root: Instance, g: any)
	local m = model(root, g.id, true)
	local sx = g.sign
	local qx, kx, hz = g.quayX, g.kerbX, g.halfZ
	local function top(ax: number): number
		return g.yQuay + (g.yKerb - g.yQuay) * (ax - qx) / (kx - qx)
	end
	local function P(ax: number, z: number, dy: number): Vector3
		return V(sx * ax, top(ax) + dy, z)
	end
	-- a rectangle |x| a0..a1, z z0..z1 on the deck plane (top + dy), `thick` below
	local function rect(a0: number, a1: number, z0: number, z1: number, dy: number, thick: number, props: Props)
		Geometry.rect(m, P(a0, z0, dy), P(a1, z0, dy), P(a1, z1, dy), P(a0, z1, dy), thick, props)
	end
	local wallX = qx + g.wall
	local B = 2 -- border
	-- tiles inside a darker border
	rect(wallX, wallX + B, -hz, hz, 0, SLAB, BORDER)
	rect(kx - B, kx, -hz, hz, 0, SLAB, BORDER)
	rect(wallX + B, kx - B, -hz, -hz + B, 0, SLAB, BORDER)
	rect(wallX + B, kx - B, hz - B, hz, 0, SLAB, BORDER)
	local x0, x1, z0, z1 = wallX + B, kx - B, -hz + B, hz - B
	local i = 0
	local xa = x0
	while xa < x1 - 0.01 do
		local xb = math.min(x1, xa + 64)
		local j = 0
		local za = z0
		while za < z1 - 0.01 do
			local zb = math.min(z1, za + 64)
			rect(xa, xb, za, zb, 0, SLAB, if (i + j) % 2 == 0 then TILE_A else TILE_B)
			za = zb
			j += 1
		end
		xa = xb
		i += 1
	end
	-- quay wall (8 thick, |z| <= halfZ + wall) and end walls, deck top down to wallBottom
	local zEnd = hz + g.wall
	local bottom = g.wallBottom
	local function wallBox(a0: number, a1: number, za: number, zb: number, props: Props)
		-- box up to the lower deck height over the span, wedge on top to the plane
		local t0, t1 = top(a0), top(a1)
		local c = V(sx * (a0 + a1) / 2, (bottom + t0) / 2, (za + zb) / 2)
		Geometry.part(m, V(a1 - a0, t0 - bottom, zb - za), CFrame.new(c), props)
		-- the wedge on top: a right triangle in the x-y plane (tall side where the deck is higher),
		-- extruded along z over za..zb
		local hi = if t1 >= t0 then 1 else -1
		local back = V(sx * hi, 0, 0)
		local wc = V(sx * (a0 + a1) / 2, (t0 + t1) / 2, (za + zb) / 2)
		if math.abs(t1 - t0) > 1e-3 then
			Geometry.wedge(m, V(zb - za, math.abs(t1 - t0), a1 - a0), CFrame.fromMatrix(wc, UP:Cross(back), UP, back), props)
		end
	end
	wallBox(qx, wallX, -zEnd, zEnd, QUAY)
	local endX = IslandShape.END_WALL_X
	wallBox(wallX, endX, hz, zEnd, END_WALL)
	wallBox(wallX, endX, -zEnd, -hz, END_WALL)
	-- quay rail: posts every 16, a beam, a CarBarrier and a walkers' wall; open only at the
	-- footbridge and car bridge mouths
	local railX = qx + 1.3
	local railZ = hz + 1.8
	local mouths: { { number } } = {}
	local walkMouths: { { number } } = {} -- the footbridges' (bollards across them)
	for _, span in Island.Footbridges.spans do
		if span[1] == sx then
			local mo = { span[2] - Island.Footbridges.width / 2, span[2] + Island.Footbridges.width / 2 }
			table.insert(mouths, mo)
			table.insert(walkMouths, mo)
		end
	end
	-- the car bridges' mouths stay open (the paddock roads run on across the plaza)
	local CB = Island.CarBridges
	for _, span in CB.spans do
		if span[1] == sx then
			table.insert(mouths, { span[2] - CB.width / 2, span[2] + CB.width / 2 })
		end
	end
	table.sort(mouths, function(a, b)
		return a[1] < b[1]
	end)
	local runsZ: { { number } } = {}
	local za = -railZ - BEAM_W / 2
	for _, mo in mouths do
		table.insert(runsZ, { za, mo[1] })
		za = mo[2]
	end
	table.insert(runsZ, { za, railZ + BEAM_W / 2 })
	local function railPostAt(ax: number, z: number)
		local y = top(ax)
		Geometry.part(m, V(POST_W, POST_TOP + 0.3, POST_W), CFrame.new(V(sx * ax, y + (POST_TOP - 0.3) / 2, z)), POST)
	end
	for _, r in runsZ do
		local a, b = r[1], r[2]
		beam(m, P(railX, a, BEAM_Y), P(railX, b, BEAM_Y), BEAM_W, BEAM_H, 0, 0, RAIL)
		beam(m, P(railX, a, BAR_Y), P(railX, b, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
		beam(m, P(railX, a, (FOOT_Y0 + FOOT_Y1) / 2), P(railX, b, (FOOT_Y0 + FOOT_Y1) / 2), FOOT_W, FOOT_Y1 - FOOT_Y0, 0, 0, FOOT_WALL)
		local n = math.max(1, math.floor((b - a) / RB.railPost + 0.5))
		for k = 0, n do
			local z = a + (b - a) * k / n
			z = math.clamp(z, a + POST_W / 2 + BEAM_W, b - POST_W / 2 - BEAM_W)
			railPostAt(railX + BEAM_W / 2 + POST_W / 2, z)
		end
	end
	for _, zs in { 1, -1 } do
		local z = zs * railZ
		local a0, a1 = railX + BEAM_W / 2, endX - 0.5
		beam(m, P(a0, z, BEAM_Y), P(a1, z, BEAM_Y), BEAM_W, BEAM_H, 0, 0, RAIL)
		beam(m, P(a0, z, BAR_Y), P(a1, z, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
		-- (from the quay rail's line, so the corner is closed)
		beam(m, P(railX, z, (FOOT_Y0 + FOOT_Y1) / 2), P(a1, z, (FOOT_Y0 + FOOT_Y1) / 2), FOOT_W, FOOT_Y1 - FOOT_Y0, 0, 0, FOOT_WALL)
		local n = math.max(1, math.floor((a1 - a0) / RB.railPost + 0.5))
		for k = 1, n do
			local ax = a0 + (a1 - a0) * k / n
			railPostAt(math.min(ax, a1 - POST_W / 2), z + zs * (BEAM_W / 2 + POST_W / 2))
		end
	end
	-- bollards across each footbridge mouth, a CarBarrier in every gap
	for _, mo in walkMouths do
		local w = mo[2] - mo[1]
		local nb = Island.Footbridges.bollards
		local gap = 3
		local d = (w - (nb + 1) * gap) / nb
		local zc = mo[1]
		for k = 0, nb do
			local g0 = zc
			local g1 = zc + gap
			beam(m, P(railX, g0, BAR_Y), P(railX, g1, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
			if k < nb then
				local bz = g1 + d / 2
				local y = top(railX)
				Geometry.cylinder(m, 3.4, d, CFrame.new(V(sx * railX, y + 1.2, bz)) * CFrame.Angles(0, 0, math.pi / 2), BOLLARD)
			end
			zc = g1 + d
		end
	end
	-- spawn bays: painted outlines 0.05 proud (side lines full length, end lines between them)
	local LW, BW = 0.6, 16
	for b = 1, #g.bayZ do
		local _, _, bz = IslandShape.gateBay(if sx < 0 then 1 else 2, b)
		local a0, a1 = g.bayX - g.bayLength / 2, g.bayX + g.bayLength / 2
		rect(a0, a1, bz - BW / 2, bz - BW / 2 + LW, 0.05, 0.1, PAINT)
		rect(a0, a1, bz + BW / 2 - LW, bz + BW / 2, 0.05, 0.1, PAINT)
		rect(a0, a0 + LW, bz - BW / 2 + LW, bz + BW / 2 - LW, 0.05, 0.1, PAINT)
		rect(a1 - LW, a1, bz - BW / 2 + LW, bz + BW / 2 - LW, 0.05, 0.1, PAINT)
	end
	-- lamps: four along the quay side, four along the Bayshore side
	for _, lp in { { 1346, 150 }, { 1346, -150 }, { 1346, 360 }, { 1346, -360 }, { 1506, 250 }, { 1506, -250 }, { 1506, 520 }, { 1506, -520 } } do
		local ax, z = lp[1], lp[2]
		local dir = V(if ax < 1400 then sx else -sx, 0, 0)
		lamp(m, V(sx * ax, top(ax), z), 16, dir, true)
	end
	-- the paddock road's lane markings across the plaza, from the car bridge to the Bayshore: edge
	-- lines and a dashed centre line, painted 0.05 proud like the bays
	for _, span in CB.spans do
		if span[1] == sx then
			local zc = span[2]
			local a0, a1 = wallX + B, kx - B
			for _, ez in { -CB.road / 2 + 1.2, CB.road / 2 - 1.2 } do
				rect(a0, a1, zc + ez - 0.2, zc + ez + 0.2, 0.05, 0.1, PAINT)
			end
			local a = a0 + 4
			while a + 6 <= a1 - 2 do
				rect(a, a + 6, zc - 0.2, zc + 0.2, 0.05, 0.1, PAINT)
				a += 14
			end
		end
	end
	-- the gate sign, facing the hub
	local ax = 1350
	placeSign(m, V(sx * ax, top(ax) + 4 + 5.4, 0), V(-sx, 0, 0), 40, g.name, "The island roads start here", nil)
	-- furniture (the plaza was a long bare slab): a gatehouse kiosk either side of the sign, planters
	-- with shrubs behind the bays and the quay rail, and a row of lamps between them. Every block
	-- sinks 0.4 under the deck at its low (quay) edge.
	local function onDeck(a0: number, a1: number, z0: number, z1: number, h: number, props: Props): Part
		local bottom = top(a0) - 0.4
		local c = V(sx * (a0 + a1) / 2, bottom + (top(a1) - bottom + h) / 2, (z0 + z1) / 2)
		return Geometry.part(m, V(a1 - a0, top(a1) - bottom + h, z1 - z0), CFrame.new(c), props)
	end
	for _, zs in { -1, 1 } do
		local zc = zs * 42
		onDeck(1349, 1363, zc - 6, zc + 6, 9, KIOSK)
		-- flat roof overhanging the walls, sunk 0.1 into the kiosk's top
		local yk = top(1363) + 9
		Geometry.part(m, V(17, 0.8, 15), CFrame.new(V(sx * 1356, yk + 0.3, zc)), KIOSK_ROOF)
		-- the window band on the hub-facing wall, 0.2 proud of it, 3.2 to 6.8 over the deck
		local wy0, wy1 = top(1349) + 3.2, top(1349) + 6.8
		Geometry.part(m, V(0.3, wy1 - wy0, 9), CFrame.new(V(sx * 1348.95, (wy0 + wy1) / 2, zc)), KIOSK_GLASS)
	end
	for _, zs in { -1, 1 } do
		for _, az in { 200, 260, 320, 380, 440 } do
			local z = zs * az
			onDeck(1389, 1395, z - 5, z + 5, 2.4, PLANTER)
			Geometry.ball(m, 5.6, CFrame.new(V(sx * 1392, top(1395) + 2.4 + 1.6, z)), SHRUB)
		end
		for _, az in { 230, 350, 470 } do
			lamp(m, V(sx * 1426, top(1426), zs * az), 12, V(0, 0, -zs), false)
		end
	end
end

local function footbridge(root: Instance, sx: number, zc: number, index: number)
	local F = Island.Footbridges
	local m = model(root, ("Footbridge%d"):format(index), true)
	local x0, x1 = F.xHub, F.xGate
	local function y(ax: number): number
		return F.yHub + (F.yGate - F.yHub) * (ax - x0) / (x1 - x0)
	end
	local function P(ax: number, z: number, dy: number): Vector3
		return V(sx * ax, y(ax) + dy, z)
	end
	local hw = F.width / 2
	Geometry.rect(m, P(x0, zc - hw, 0), P(x1, zc - hw, 0), P(x1, zc + hw, 0), P(x0, zc + hw, 0), F.deck, DECK)
	for _, k in { -1, 1 } do
		local gz = zc + k * F.girder.z
		local gw = F.girder.w / 2
		Geometry.rect(m, P(x0, gz - gw, -F.deck), P(x1, gz - gw, -F.deck), P(x1, gz + gw, -F.deck), P(x0, gz + gw, -F.deck), F.girder.h, STEEL)
		-- glass rail on the deck edge, 0.03 in from it (flush, its outer face would share the deck's
		-- side face along a sliver where the pitched rail dips into the deck)
		local rz0, rz1 = zc + k * (hw - 0.43), zc + k * (hw - 0.03)
		Geometry.rect(m, P(x0, math.min(rz0, rz1), F.rail), P(x1, math.min(rz0, rz1), F.rail), P(x1, math.max(rz0, rz1), F.rail), P(x0, math.max(rz0, rz1), F.rail), F.rail, GLASS)
	end
	for b = 1, F.bents do
		local ax = x0 + (x1 - x0) * b / (F.bents + 1)
		local capTop = y(ax) - F.deck - F.girder.h + 0.03
		local capBottom = capTop - F.capH
		Geometry.part(m, V(2.8, F.capH, F.width), CFrame.new(V(sx * ax, (capTop + capBottom) / 2, zc)), BENT_CAP)
		for _, k in { -1, 1 } do
			local pz = zc + k * F.girder.z
			local bed = IslandShape.height(sx * ax, pz) - 4
			local len = capBottom - bed
			Geometry.cylinder(m, len + 0.2, F.pileD, CFrame.new(V(sx * ax, (capBottom + 0.2 + bed) / 2, pz)) * CFrame.Angles(0, 0, math.pi / 2), PILE)
		end
	end
	-- bollards across the hub mouth too, a CarBarrier in every gap, as at the plaza end: the quay
	-- strip beside the outer paddocks is open lawn, so a car could drive on from there and only
	-- meet the plaza bollards 286 studs later
	local bx = x0 + F.mouthInset
	local nb = F.bollards
	local gap = 3
	local d = (F.width - (nb + 1) * gap) / nb
	local gz = zc - hw
	for k = 0, nb do
		local g1 = gz + gap
		beam(m, P(bx, gz, BAR_Y), P(bx, g1, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
		if k < nb then
			Geometry.cylinder(m, 3.4, d, CFrame.new(V(sx * bx, y(bx) + 1.2, g1 + d / 2)) * CFrame.Angles(0, 0, math.pi / 2), BOLLARD)
		end
		gz = g1 + d
	end
end

-- A car bridge (Island.CarBridges): the paddock road from the hub quay to the plaza quay face, an
-- asphalt deck with concrete kerb strips, lane paint, glass rails with a steel cap on both edges
-- (they stop cars and walkers), three girders and pile bents down to the channel bed.
local function carBridge(root: Instance, sx: number, zc: number, index: number)
	local CB = Island.CarBridges
	local m = model(root, ("CarBridge%d"):format(index), true)
	local x0, x1 = CB.xHub, CB.xGate
	local function y(ax: number): number
		return CB.yHub + (CB.yGate - CB.yHub) * (ax - x0) / (x1 - x0)
	end
	local function P(ax: number, z: number, dy: number): Vector3
		return V(sx * ax, y(ax) + dy, z)
	end
	local function strip(za: number, zb: number, dy: number, thick: number, props: Props)
		Geometry.rect(m, P(x0, za, dy), P(x1, za, dy), P(x1, zb, dy), P(x0, zb, dy), thick, props)
	end
	local hw, hr = CB.width / 2, CB.road / 2
	strip(zc - hr, zc + hr, 0, CB.deck, ASPHALT)
	strip(zc - hw, zc - hr, 0, CB.deck, KERB)
	strip(zc + hr, zc + hw, 0, CB.deck, KERB)
	-- paint: edge lines and the dashed centre line, 0.05 proud
	for _, ez in { -hr + 1.2, hr - 1.2 } do
		strip(zc + ez - 0.2, zc + ez + 0.2, 0.05, 0.1, PAINT)
	end
	local a = x0 + 4
	while a + 6 <= x1 - 2 do
		Geometry.rect(m, P(a, zc - 0.2, 0.05), P(a + 6, zc - 0.2, 0.05), P(a + 6, zc + 0.2, 0.05), P(a, zc + 0.2, 0.05), 0.1, PAINT)
		a += 14
	end
	-- rails: glass 0.03 in from each deck edge, a steel cap on top
	local RH = 3.6
	for _, k in { -1, 1 } do
		local r0, r1 = zc + k * (hw - 0.43), zc + k * (hw - 0.03)
		local lo, hi = math.min(r0, r1), math.max(r0, r1)
		Geometry.rect(m, P(x0, lo, RH), P(x1, lo, RH), P(x1, hi, RH), P(x0, hi, RH), RH, GLASS)
		Geometry.rect(m, P(x0, lo - 0.05, RH + 0.3), P(x1, lo - 0.05, RH + 0.3), P(x1, hi + 0.05, RH + 0.3), P(x0, hi + 0.05, RH + 0.3), 0.3, STEEL)
	end
	-- girders under the deck
	for _, gz in { -CB.girder.z, 0, CB.girder.z } do
		local gw = CB.girder.w / 2
		strip(zc + gz - gw, zc + gz + gw, -CB.deck, CB.girder.h, STEEL)
	end
	-- pile bents
	for b = 1, CB.bents do
		local ax = x0 + (x1 - x0) * b / (CB.bents + 1)
		local capTop = y(ax) - CB.deck - CB.girder.h + 0.03
		local capBottom = capTop - CB.capH
		Geometry.part(m, V(3.2, CB.capH, CB.width - 2), CFrame.new(V(sx * ax, (capTop + capBottom) / 2, zc)), BENT_CAP)
		for _, gz in { -CB.girder.z, 0, CB.girder.z } do
			local pz = zc + gz
			local bed = IslandShape.height(sx * ax, pz) - 4
			local len = capBottom - bed
			Geometry.cylinder(m, len + 0.2, CB.pileD, CFrame.new(V(sx * ax, (capBottom + 0.2 + bed) / 2, pz)) * CFrame.Angles(0, 0, math.pi / 2), PILE)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Pads (§3.5): asphalt outside the landmarks rectangles, kerb ring, skirt, corners, bays, lamps, sign
-- ---------------------------------------------------------------------------------------------
type Rect = { u0: number, u1: number, v0: number, v1: number }

local function subtract(r: Rect, h: Rect): { Rect }
	if h.u1 <= r.u0 or h.u0 >= r.u1 or h.v1 <= r.v0 or h.v0 >= r.v1 then
		return { r }
	end
	local out: { Rect } = {}
	local u0, u1 = math.max(r.u0, h.u0), math.min(r.u1, h.u1)
	if h.u0 > r.u0 then
		table.insert(out, { u0 = r.u0, u1 = h.u0, v0 = r.v0, v1 = r.v1 })
	end
	if h.u1 < r.u1 then
		table.insert(out, { u0 = h.u1, u1 = r.u1, v0 = r.v0, v1 = r.v1 })
	end
	if h.v0 > r.v0 then
		table.insert(out, { u0 = u0, u1 = u1, v0 = r.v0, v1 = h.v0 })
	end
	if h.v1 < r.v1 then
		table.insert(out, { u0 = u0, u1 = u1, v0 = h.v1, v1 = r.v1 })
	end
	return out
end

-- 1D intervals [a, b] minus a list of gaps
local function cutIntervals(a: number, b: number, gaps: { { number } }): { { number } }
	local out: { { number } } = { { a, b } }
	for _, gp in gaps do
		local nxt: { { number } } = {}
		for _, iv in out do
			if gp[2] <= iv[1] or gp[1] >= iv[2] then
				table.insert(nxt, iv)
			else
				if gp[1] > iv[1] then
					table.insert(nxt, { iv[1], gp[1] })
				end
				if gp[2] < iv[2] then
					table.insert(nxt, { gp[2], iv[2] })
				end
			end
		end
		out = nxt
	end
	local keep: { { number } } = {}
	for _, iv in out do
		if iv[2] - iv[1] > 0.05 then
			table.insert(keep, iv)
		end
	end
	return keep
end

local function pad(root: Instance, pd: Island.Pad)
	local m = model(root, pd.id, true)
	local a = math.rad(pd.rot or 0)
	local ux, uz = math.cos(a), math.sin(a)
	local vx, vz = -uz, ux
	local Y = pd.y
	local hx, hz = pd.hx, pd.hz
	local function P(u: number, v: number, dy: number): Vector3
		return V(pd.x + ux * u + vx * v, Y + dy, pd.z + uz * u + vz * v)
	end
	local function box(r: Rect, dy: number, thick: number, props: Props)
		if r.u1 - r.u0 > 0.05 and r.v1 - r.v0 > 0.05 then
			Geometry.rect(m, P(r.u0, r.v0, dy), P(r.u1, r.v0, dy), P(r.u1, r.v1, dy), P(r.u0, r.v1, dy), thick, props)
		end
	end
	local holes: { Rect } = {}
	local bays: { Rect } = {}
	for _, r in (Island.PadLayouts[pd.id] or {}) :: { Island.PadRect } do
		if r.owner == "landmarks" then
			table.insert(holes, { u0 = r.u0, u1 = r.u1, v0 = r.v0, v1 = r.v1 })
		elseif r.owner == "roads" then
			table.insert(bays, { u0 = r.u0, u1 = r.u1, v0 = r.v0, v1 = r.v1 })
		end
	end
	local K = 1.5
	local function minusHoles(rs: { Rect }): { Rect }
		for _, h in holes do
			local nxt: { Rect } = {}
			for _, r in rs do
				for _, q in subtract(r, h) do
					table.insert(nxt, q)
				end
			end
			rs = nxt
		end
		return rs
	end
	-- asphalt inside the kerb ring
	for _, r in minusHoles({ { u0 = -hx + K, u1 = hx - K, v0 = -hz + K, v1 = hz - K } }) do
		box(r, 0, SLAB, ASPHALT)
	end
	-- edges: N (v = hz), S (v = -hz), E (u = hx), W (u = -hx); along-edge coordinate t
	local mouths = padMouths[pd.id] or {}
	type Edge = { id: string, len: number, rect: (t0: number, t1: number, d0: number, d1: number) -> Rect, corner0: boolean }
	local edges: { Edge } = {
		{
			id = "N",
			len = hx,
			rect = function(t0, t1, d0, d1)
				return { u0 = t0, u1 = t1, v0 = hz - d1, v1 = hz - d0 }
			end,
			corner0 = true,
		},
		{
			id = "S",
			len = hx,
			rect = function(t0, t1, d0, d1)
				return { u0 = t0, u1 = t1, v0 = -hz + d0, v1 = -hz + d1 }
			end,
			corner0 = true,
		},
		{
			id = "E",
			len = hz,
			rect = function(t0, t1, d0, d1)
				return { u0 = hx - d1, u1 = hx - d0, v0 = t0, v1 = t1 }
			end,
			corner0 = false,
		},
		{
			id = "W",
			len = hz,
			rect = function(t0, t1, d0, d1)
				return { u0 = -hx + d0, u1 = -hx + d1, v0 = t0, v1 = t1 }
			end,
			corner0 = false,
		},
	}
	local function holeGaps(e: Edge, depth: number): { { number } }
		-- along-edge spans where a landmarks rectangle reaches within `depth` of this edge
		local gaps: { { number } } = {}
		for _, h in holes do
			local near = (e.id == "N" and h.v1 >= hz - depth)
				or (e.id == "S" and h.v0 <= -hz + depth)
				or (e.id == "E" and h.u1 >= hx - depth)
				or (e.id == "W" and h.u0 <= -hx + depth)
			if near then
				if e.id == "N" or e.id == "S" then
					table.insert(gaps, { h.u0, h.u1 })
				else
					table.insert(gaps, { h.v0, h.v1 })
				end
			end
		end
		return gaps
	end
	local skirtOpen: { [string]: { { number } } } = {}
	for _, e in edges do
		-- N/S strips run the full length, E/W between them (the kerb ring has no overlaps)
		local t0, t1 = -e.len, e.len
		if not e.corner0 then
			t0, t1 = -e.len + K, e.len - K
		end
		local kerbGaps: { { number } } = {}
		local skirtGaps: { { number } } = {}
		for _, mo in mouths do
			if mo.edge == e.id then
				table.insert(kerbGaps, { mo.off - mo.w, mo.off + mo.w })
				table.insert(skirtGaps, { mo.off - mo.skirtW, mo.off + mo.skirtW })
				-- the kerb gap is asphalt
				box(e.rect(mo.off - mo.w, mo.off + mo.w, 0, K), 0, SLAB, ASPHALT)
			end
		end
		for _, gp in holeGaps(e, K) do
			table.insert(kerbGaps, gp)
		end
		for _, gp in holeGaps(e, 0.01) do
			table.insert(skirtGaps, gp)
		end
		for _, iv in cutIntervals(t0, t1, kerbGaps) do
			for _, r in minusHoles({ e.rect(iv[1], iv[2], 0, K) }) do
				box(r, 0, SLAB, KERB)
			end
		end
		skirtOpen[e.id] = skirtGaps
		-- the skirt outside the edge, sloping down and away
		for _, iv in cutIntervals(-e.len, e.len, skirtGaps) do
			local r = e.rect(iv[1], iv[2], -SKIRT_W, 0)
			-- corners in order: along the edge at the edge (top - 0.05), then 4 out (top - 1.0)
			local p1, p2, p3, p4
			if e.id == "N" then
				p1, p2, p3, p4 = P(r.u0, hz, -SKIRT_TOP), P(r.u1, hz, -SKIRT_TOP), P(r.u1, hz + SKIRT_W, -SKIRT_TOP - SKIRT_DROP), P(r.u0, hz + SKIRT_W, -SKIRT_TOP - SKIRT_DROP)
			elseif e.id == "S" then
				p1, p2, p3, p4 = P(r.u1, -hz, -SKIRT_TOP), P(r.u0, -hz, -SKIRT_TOP), P(r.u0, -hz - SKIRT_W, -SKIRT_TOP - SKIRT_DROP), P(r.u1, -hz - SKIRT_W, -SKIRT_TOP - SKIRT_DROP)
			elseif e.id == "E" then
				p1, p2, p3, p4 = P(hx, r.v1, -SKIRT_TOP), P(hx, r.v0, -SKIRT_TOP), P(hx + SKIRT_W, r.v0, -SKIRT_TOP - SKIRT_DROP), P(hx + SKIRT_W, r.v1, -SKIRT_TOP - SKIRT_DROP)
			else
				p1, p2, p3, p4 = P(-hx, r.v0, -SKIRT_TOP), P(-hx, r.v1, -SKIRT_TOP), P(-hx - SKIRT_W, r.v1, -SKIRT_TOP - SKIRT_DROP), P(-hx - SKIRT_W, r.v0, -SKIRT_TOP - SKIRT_DROP)
			end
			Geometry.rect(m, p1, p2, p3, p4, SKIRT_T, SKIRT)
		end
	end
	-- the four outside corners: two right wedges on the diagonal (the steeper of the two skirts)
	local function openAt(edge: string, t: number): boolean
		for _, gp in skirtOpen[edge] do
			if t >= gp[1] - 0.01 and t <= gp[2] + 0.01 then
				return true
			end
		end
		return false
	end
	for _, c in { { 1, 1, "E", "N" }, { 1, -1, "E", "S" }, { -1, 1, "W", "N" }, { -1, -1, "W", "S" } } do
		local su, sv = c[1] :: number, c[2] :: number
		if openAt(c[3] :: string, sv * hz) or openAt(c[4] :: string, su * hx) then
			continue
		end
		local O = P(su * hx, sv * hz, -SKIRT_TOP)
		local Au = P(su * (hx + SKIRT_W), sv * hz, -SKIRT_TOP - SKIRT_DROP)
		local Av = P(su * hx, sv * (hz + SKIRT_W), -SKIRT_TOP - SKIRT_DROP)
		local D = P(su * (hx + SKIRT_W), sv * (hz + SKIRT_W), -SKIRT_TOP - SKIRT_DROP - SKIRT_CORNER_SINK)
		Geometry.triangle(m, O, Au, D, SKIRT_T, SKIRT)
		Geometry.triangle(m, O, D, Av, SKIRT_T, SKIRT)
	end
	-- guard rails where the ground falls away from an edge, by the roads' rule (the ground 6 or 10
	-- out more than 4 under the pad, or more than RoadBuild.railFalls[i][2] under it further out):
	-- beam, CarBarrier and posts as on the roads (inner faces 4.5 out), turned round the outside
	-- corners. None across a mouth (the road brings its own rail up to the pad edge) or where a
	-- landmarks rectangle holds the edge (its owner builds the barrier there).
	do
		-- the perimeter anticlockwise in (u, v) from the S W corner: start, direction, outward normal
		local sides = {
			{ id = "S", u = -hx, v = -hz, du = 1, dv = 0, len = 2 * hx },
			{ id = "E", u = hx, v = -hz, du = 0, dv = 1, len = 2 * hz },
			{ id = "N", u = hx, v = hz, du = -1, dv = 0, len = 2 * hx },
			{ id = "W", u = -hx, v = hz, du = 0, dv = -1, len = 2 * hz },
		}
		local starts: { number } = {}
		local total = 0
		for i, sd in sides do
			starts[i] = total
			total += sd.len
		end
		local STEP = 4
		local N = math.floor(total / STEP + 0.5)
		local function sideAt(t: number): (number, number)
			t %= total
			for i = #sides, 1, -1 do
				if t >= starts[i] - 1e-6 then
					return i, t - starts[i]
				end
			end
			return 1, t
		end
		-- (u, v) at perimeter position t, e out from the edge
		local function lineAt(t: number, e: number): (number, number)
			local i, d = sideAt(t)
			local sd = sides[i]
			return sd.u + sd.du * d + sd.dv * e, sd.v + sd.dv * d - sd.du * e
		end
		local flags: { boolean } = {}
		local out: { boolean } = {}
		for k = 0, N - 1 do
			local t = k * STEP
			local i, d = sideAt(t)
			local sd = sides[i]
			local onEdge = if sd.id == "N" or sd.id == "S" then sd.u + sd.du * d else sd.v + sd.dv * d
			local ex = false
			for _, mo in mouths do
				if mo.edge == sd.id and math.abs(onEdge - mo.off) < mo.w + BEAM_E - BEAM_W / 2 then
					ex = true
				end
			end
			for _, gp in holeGaps(edges[({ N = 1, S = 2, E = 3, W = 4 })[sd.id]], K) do
				if onEdge > gp[1] and onEdge < gp[2] then
					ex = true
				end
			end
			local f = false
			if not ex then
				local function under(e: number, drop: number): boolean
					local u, v = lineAt(t, e)
					local x = pd.x + ux * u + vx * v
					local z = pd.z + uz * u + vz * v
					return IslandShape.height(x, z) < Y - drop
				end
				f = under(6, 4) or under(10, 4)
				for _, fd in RB.railFalls do
					f = f or under(fd[1], fd[2])
				end
			end
			flags[k] = f
			out[k] = ex
		end
		-- runs round the loop, from a sample with no rail (gaps of 24 or less closed, 8 added at both
		-- ends but never into a mouth)
		local i0 = 0
		for k = 0, N - 1 do
			if not flags[k] then
				i0 = k
				break
			end
		end
		local runs: { { number } } = {}
		for j = 0, N - 1 do
			local k = (i0 + j) % N
			if flags[k] then
				local last = runs[#runs]
				if last ~= nil and j - last[2] <= 24 / STEP then
					last[2] = j
				else
					table.insert(runs, { j, j })
				end
			end
		end
		for _, rn in runs do
			local a, b = rn[1], rn[2]
			for _ = 1, 8 / STEP do
				if not out[(i0 + a - 1) % N] then
					a -= 1
				end
				if not out[(i0 + b + 1) % N] then
					b += 1
				end
			end
			local ta, tb = (i0 + a) * STEP, (i0 + b) * STEP
			-- the rail line (inner face 4.5 out) with a point at every outside corner it turns
			local function poly(e: number): { Vector3 }
				local q: { Vector3 } = {}
				local u, v = lineAt(ta, e)
				table.insert(q, P(u, v, 0))
				for m2 = 0, 2 do
					for i = 1, #sides do
						local c = starts[i] + m2 * total
						if c > ta + 1e-6 and c < tb - 1e-6 then
							local prev = sides[(i - 2) % #sides + 1]
							local sd = sides[i]
							-- the outside corner: out along both edges' normals
							local cu = sd.u + prev.dv * e + sd.dv * e
							local cv = sd.v - prev.du * e - sd.du * e
							table.insert(q, P(cu, cv, 0))
						end
					end
				end
				u, v = lineAt(tb, e)
				table.insert(q, P(u, v, 0))
				return q
			end
			if tb - ta >= 4 then
				local inner = BEAM_E - BEAM_W / 2
				local beamPts = poly(inner + BEAM_W / 2)
				local barPts = poly(inner + BAR_W / 2)
				local mitre = BEAM_W / 2 + 0.005
				for k = 1, #beamPts - 1 do
					beam(m, beamPts[k] + UP * BEAM_Y, beamPts[k + 1] + UP * BEAM_Y, BEAM_W, BEAM_H, if k > 1 then mitre else 0, if k < #beamPts - 1 then mitre else 0, RAIL)
				end
				for k = 1, #barPts - 1 do
					local a2, b2 = barPts[k] + UP * BAR_Y, barPts[k + 1] + UP * BAR_Y
					local n = math.max(1, math.ceil((b2 - a2).Magnitude / 64))
					for c = 0, n - 1 do
						local ca, cb = a2:Lerp(b2, c / n), a2:Lerp(b2, (c + 1) / n)
						local ea = if c == 0 and k > 1 then BAR_W / 2 + 0.3 else 0.3
						local eb = if c == n - 1 and k < #barPts - 1 then BAR_W / 2 + 0.3 else 0.3
						beam(m, ca, cb, BAR_W, BAR_H, ea, eb, COLLIDER)
					end
				end
				-- posts every railPost along the beam, 0.35 outside it
				local cum: { number } = { 0 }
				for k = 2, #beamPts do
					cum[k] = cum[k - 1] + flatLen(beamPts[k] - beamPts[k - 1])
				end
				local len = cum[#cum]
				local np = math.max(1, math.floor(len / RB.railPost + 0.5))
				for k = 0, np do
					local c, dir = along(beamPts, cum, len * k / np)
					local nrm = V(dir.Z, 0, -dir.X)
					if (c - P(0, 0, 0)):Dot(nrm) < 0 then
						nrm = -nrm -- outward, away from the pad's centre
					end
					local base = c + nrm * (POST_E - BEAM_E)
					local g = IslandShape.height(base.X, base.Z)
					column(m, base.X, base.Z, dir.X, dir.Z, math.min(Y - 2, g - 1.2), Y + POST_TOP, POST_W, POST_W, POST)
				end
			end
		end
	end
	-- parking bays: 12-wide separators along v, a back line along u at v1
	for _, r in bays do
		local LW = 0.5
		local n = math.floor((r.u1 - r.u0) / 12 + 0.5)
		for k = 0, n do
			local u = r.u0 + (r.u1 - r.u0) * k / n
			box({ u0 = u - LW / 2, u1 = u + LW / 2, v0 = r.v0, v1 = r.v1 - LW }, 0.05, 0.1, PAINT)
		end
		box({ u0 = r.u0 - LW / 2, u1 = r.u1 + LW / 2, v0 = r.v1 - LW, v1 = r.v1 }, 0.05, 0.1, PAINT)
	end
	-- lamps near the corners, clear of holes, bays and mouths
	local lit = pd.id == "DC" or pd.id == "SUMMIT" or pd.id == "BRINK"
	local lampAt: { { number } } = {} -- u, v of each lamp post
	local function clear(u: number, v: number): boolean
		for _, h in holes do
			if u > h.u0 - 4 and u < h.u1 + 4 and v > h.v0 - 4 and v < h.v1 + 4 then
				return false
			end
		end
		for _, h in bays do
			if u > h.u0 - 4 and u < h.u1 + 4 and v > h.v0 - 4 and v < h.v1 + 4 then
				return false
			end
		end
		for _, mo in mouths do
			local t, d
			if mo.edge == "N" or mo.edge == "S" then
				t, d = u, hz - math.abs(v)
			else
				t, d = v, hx - math.abs(u)
			end
			local near = (mo.edge == "N" and v > 0) or (mo.edge == "S" and v < 0) or (mo.edge == "E" and u > 0) or (mo.edge == "W" and u < 0)
			if near and d < 40 and math.abs(t - mo.off) < mo.w + 6 then
				return false
			end
		end
		return true
	end
	-- (along the diagonal first, then out along either edge when a landmarks rectangle holds the corner)
	for _, c in { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } do
		local spots: { { number } } = {}
		for k = 0, 6 do
			table.insert(spots, { c[1] * (hx - 5 - 4 * k), c[2] * (hz - 5 - 4 * k) })
		end
		for k = 1, 15 do
			table.insert(spots, { c[1] * (hx - 5), c[2] * (hz - 5 - 4 * k) })
			table.insert(spots, { c[1] * (hx - 5 - 4 * k), c[2] * (hz - 5) })
		end
		for _, sp in spots do
			local u, v = sp[1], sp[2]
			if clear(u, v) then
				local base = P(u, v, 0)
				local inward = (P(0, 0, 0) - base)
				inward = V(inward.X, 0, inward.Z).Unit
				lamp(m, base, 16, inward, lit)
				table.insert(lampAt, { u, v })
				break
			end
		end
	end
	-- the name sign: the first edge middle with no mouth or landmarks rectangle near it
	for _, e in { "S", "N", "E", "W" } do
		local u, v, fu, fv
		if e == "N" then
			u, v, fu, fv = 0, hz - 5, 0, -1
		elseif e == "S" then
			u, v, fu, fv = 0, -hz + 5, 0, 1
		elseif e == "E" then
			u, v, fu, fv = hx - 5, 0, -1, 0
		else
			u, v, fu, fv = -hx + 5, 0, 1, 0
		end
		local ok = true
		for _, mo in mouths do
			if mo.edge == e and math.abs(mo.off) < mo.w + 16 then
				ok = false
			end
		end
		for _, h in holes do
			if u > h.u0 - 16 and u < h.u1 + 16 and v > h.v0 - 8 and v < h.v1 + 8 then
				ok = false
			end
		end
		for _, h in bays do
			if u > h.u0 - 14 and u < h.u1 + 14 and v > h.v0 - 6 and v < h.v1 + 6 then
				ok = false
			end
		end
		if ok then
			local c = P(u, v, 0)
			local facing = V(ux * fu + vx * fv, 0, uz * fu + vz * fv)
			placeSign(m, V(c.X, Y + 4 + 3.4, c.Z), facing, 26, pd.name, nil, nil)
			break
		end
	end
	-- the bridge's name where a suspension bridge leaves the pad (the bridges builder's plaques sit
	-- on the anchorages beyond): a place sign on the right of the traffic heading onto the bridge,
	-- BRIDGE_SIGN_GAP beside the deck slab's edge and inset from the pad edge, facing that traffic;
	-- the first inset clear of the lamps, the kerb ring and every other mouth
	for _, mo in mouths do
		local name = mo.bridge
		if name == nil then
			continue
		end
		local W = BRIDGE_SIGN_W
		-- the outward heading through the mouth (du, dv), its right (-dv, du), the edge's half length
		local du, dv, ext, len = 1, 0, hx, hz
		if mo.edge == "W" then
			du, dv = -1, 0
		elseif mo.edge == "N" then
			du, dv, ext, len = 0, 1, hz, hx
		elseif mo.edge == "S" then
			du, dv, ext, len = 0, -1, hz, hx
		end
		local ru, rv = -dv, du
		local eu, ev = du * ext + (if du == 0 then mo.off else 0), dv * ext + (if dv == 0 then mo.off else 0)
		local lat = mo.w + BRIDGE_SIGN_GAP + W / 2
		local along = mo.off + (ru + rv) * lat -- the board centre's along-edge coordinate (ru + rv is +-1)
		if math.abs(along) + W / 2 > len - K - 0.5 then
			continue -- no room between the deck and the pad's kerb
		end
		for _, inset in BRIDGE_SIGN_INSETS do
			local cu, cv = eu - du * inset + ru * lat, ev - dv * inset + rv * lat
			local ok = true
			for _, L in lampAt do
				-- the lamp post's distance from the board's plan segment
				local a = (L[1] - cu) * ru + (L[2] - cv) * rv
				local b = (L[1] - cu) * du + (L[2] - cv) * dv
				local da = math.max(0, math.abs(a) - W / 2)
				if math.sqrt(da * da + b * b) < 3 then
					ok = false
				end
			end
			for _, other in mouths do
				if other ~= mo then
					for _, k in { -W / 2, 0, W / 2 } do
						local u, v = cu + ru * k, cv + rv * k
						local t, d
						if other.edge == "N" or other.edge == "S" then
							t, d = u, hz - math.abs(v)
						else
							t, d = v, hx - math.abs(u)
						end
						local near = (other.edge == "N" and v > 0) or (other.edge == "S" and v < 0) or (other.edge == "E" and u > 0) or (other.edge == "W" and u < 0)
						if near and d < 40 and math.abs(t - other.off) < other.w + 6 then
							ok = false
						end
					end
				end
			end
			if ok then
				local c = P(cu, cv, 0)
				local facing = V(-(ux * du + vx * dv), 0, -(uz * du + vz * dv))
				placeSign(m, V(c.X, Y + 4 + 3.4, c.Z), facing, W, name, nil, nil)
				break
			end
		end
	end
end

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

return Roads
