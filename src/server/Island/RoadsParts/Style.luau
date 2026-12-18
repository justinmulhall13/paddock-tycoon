--!strict
--!native
-- The roads builder's sizes and looks (split out of Island/Roads, which requires it, as do its
-- other parts in this folder): piece, slab, kerb, skirt, flare, dash, rail, parapet, girder, wall
-- and sign sizes, and the part props (colour, material, collisions, name) of everything it builds.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Island = require(Shared.Config.Island)
local IslandShape = require(Shared.Island.IslandShape)
type Props = Geometry.PartProps

local Style = {}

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

Style.RB = RB
Style.V = V
Style.UP = UP
Style.PIECE = PIECE
Style.SLAB = SLAB
Style.KERB_SINK = KERB_SINK
Style.SURF_TOL = SURF_TOL
Style.HIDDEN_TOL = HIDDEN_TOL
Style.SKIRT_W = SKIRT_W
Style.SKIRT_TOP = SKIRT_TOP
Style.SKIRT_DROP = SKIRT_DROP
Style.SKIRT_T = SKIRT_T
Style.SKIRT_CORNER_SINK = SKIRT_CORNER_SINK
Style.SKIRT_BURIED = SKIRT_BURIED
Style.FLARE_R = FLARE_R
Style.DASH_W = DASH_W
Style.DASH_T = DASH_T
Style.DASH_PROUD = DASH_PROUD
Style.DASH_EVERY = DASH_EVERY
Style.DASH = DASH
Style.POST_E = POST_E
Style.POST_TOP = POST_TOP
Style.POST_W = POST_W
Style.BEAM_E = BEAM_E
Style.BEAM_W = BEAM_W
Style.BEAM_Y = BEAM_Y
Style.BEAM_H = BEAM_H
Style.BAR_W = BAR_W
Style.BAR_Y = BAR_Y
Style.BAR_H = BAR_H
Style.PARAPET_H = PARAPET_H
Style.PARAPET_W = PARAPET_W
Style.PARAPET_LIP = PARAPET_LIP
Style.GIRDER_TOP = GIRDER_TOP
Style.GIRDER_T = GIRDER_T
Style.ABUT = ABUT
Style.ABUT_REACH = ABUT_REACH
Style.RAIL_OVERLAP = RAIL_OVERLAP
Style.RAIL_TURN = RAIL_TURN
Style.RAIL_LEAD = RAIL_LEAD
Style.TRAIL_ROOM = TRAIL_ROOM
Style.RAIL_TURN_MIN = RAIL_TURN_MIN
Style.WALL_E0 = WALL_E0
Style.WALL_E1 = WALL_E1
Style.SIGN_PPS = SIGN_PPS
Style.SIGN_CLEAR = SIGN_CLEAR
Style.BRIDGE_SIGN_W = BRIDGE_SIGN_W
Style.BRIDGE_SIGN_GAP = BRIDGE_SIGN_GAP
Style.BRIDGE_SIGN_INSETS = BRIDGE_SIGN_INSETS
Style.FONT = FONT
Style.MAT = MAT
Style.rgb = rgb
Style.WHITE = WHITE
Style.ASPHALT = ASPHALT
Style.MOUTH = MOUTH
Style.KERB = KERB
Style.KERB_WHITE = KERB_WHITE
Style.KERB_GREY = KERB_GREY
Style.SKIRT = SKIRT
Style.FLARE = FLARE
Style.LINE = LINE
Style.RAIL = RAIL
Style.POST = POST
Style.COLLIDER = COLLIDER
Style.FOOT_WALL = FOOT_WALL
Style.FOOT_Y0 = FOOT_Y0
Style.FOOT_Y1 = FOOT_Y1
Style.FOOT_W = FOOT_W
Style.CHEVRON = CHEVRON
Style.CHEVRON_BAR = CHEVRON_BAR
Style.PARAPET = PARAPET
Style.GIRDER = GIRDER
Style.PIER = PIER
Style.ABUTMENT = ABUTMENT
Style.CRIB = CRIB
Style.COPING = COPING
Style.PILASTER = PILASTER
Style.TILE_A = TILE_A
Style.TILE_B = TILE_B
Style.BORDER = BORDER
Style.QUAY = QUAY
Style.END_WALL = END_WALL
Style.PAINT = PAINT
Style.BOLLARD = BOLLARD
Style.KIOSK = KIOSK
Style.KIOSK_ROOF = KIOSK_ROOF
Style.KIOSK_GLASS = KIOSK_GLASS
Style.PLANTER = PLANTER
Style.SHRUB = SHRUB
Style.TRAIL_APRON = TRAIL_APRON
Style.TRAIL_APRON_SINK = TRAIL_APRON_SINK
Style.TRAIL_APRON_T = TRAIL_APRON_T
Style.trailApron = trailApron
Style.DECK = DECK
Style.STEEL = STEEL
Style.PILE = PILE
Style.BENT_CAP = BENT_CAP
Style.GLASS = GLASS
Style.LAMP_POST = LAMP_POST
Style.LAMP_ARM = LAMP_ARM
Style.LAMP_HEAD = LAMP_HEAD
Style.SIGN_POST = SIGN_POST
Style.SIGN_GREEN = SIGN_GREEN
Style.SIGN_BROWN = SIGN_BROWN
Style.PLAQUE = PLAQUE
Style.LAMP_LIGHT = LAMP_LIGHT

return Style
