--!strict
-- Emberfrost Island landmarks (island spec §5): every point of interest, the lava glow and the
-- plume, the wind farm, the lighthouse, the pier, the trees and rocks, and the Persistent mountain
-- silhouettes. IslandBuild calls it once, after IslandShape.init, interleaved with Roads and
-- Bridges:
--
--   Landmarks.build(parent, silhouettes, sliceMs): Model
--     Builds and returns "Landmarks" (parented to `parent`). The mountain silhouettes and the
--     plume vent go into `silhouettes` (the Persistent container). Yields once sliceMs of work
--     has run since the last yield; sliceMs 0 never yields (the bake and the offline tools).
--     Every piece is built protected: one that fails warns, is named in the Failed attribute,
--     and the rest carry on.
--
-- Order: silhouettes and the plume vent, then the points of interest nearest the hub first, then
-- the dressing plan, then the dressing cells nearest the hub first.
--
-- Layout (each point of interest, turbine and dressing cell is an Atomic model; containers are not):
--   Landmarks/BrightwaterStraight, GullRock, AnvilBrink, WindFarm/Turbine1..8, FrostcrownLookout,
--     HarebellPassSign, BeaconLighthouse, LavaGlow, DriftwoodPier, Dressing/Cell_<i>_<j>
--   silhouettes/Frostcrown, Emberhold, Stormhorn, Anvil (wedge sheets), PlumeVent (Persistent)
--
-- Tags (CollectionService):
--   NightLight        lamp Lights, on at night only (DayNight)
--   NightNeon         lamp heads, lit windows, the aviation lights and the lighthouse lens
--   IslandLava        the six lava PointLights: always lit, flickered by IslandFX
--   IslandRotor       each turbine rotor Model, attribute Rpm 12; its WorldPivot sits on the hub
--                     with the look axis along the shaft (IslandFX spins it about pivot Z)
--   IslandBeam        the lighthouse lens: a BasePart on the tower axis carrying two SpotLights,
--                     attribute Rpm 4; IslandFX turns it about its up axis
--   IslandSilhouette  every silhouette part (IslandFX hides them near the camera)
-- The lava pools are Neon without NightNeon: lava glows by day too.
--
-- Collisions:
--   * Cars meet invisible CarBarrier colliders (Name "Collider", 1.6 thick, 5 tall) wherever a
--     landmark edge borders drivable ground: the summit yard, the Anvil Brink platform, the pier
--     root. Each collider's outer face is the owned edge, so a car stops before the visible rail.
--   * Tree trunks collide (Default). Canopies, shrubs, blades, smoke and light parts collide with
--     nothing and cannot be queried, so wheel casts never land on them.
--   * Rocks are FootBarrier: walkers climb them, cars and wheel casts pass through, so a boulder
--     never launches a car.
--
-- Dressing (spec §5.2): trees and shrubs on Grass and LeafyGrass (slope under 30, above 6),
-- boulders on Rock, Slate and Basalt. One Random.new(Island.SEED) walks a 96-stud jittered grid
-- in a fixed raster order, so every server plants the same island; groves grow on LeafyGrass,
-- denser where its forest noise is high, with lone trees and shrubs on Grass. Candidates stay
-- more than 12 outside every road corridor (half + verge, canopy included), off pads (+18),
-- plazas, bridges, the central complex, the points of interest and the sea. Every trunk and rock
-- sits 0.5 into the ground at its lowest corner (IslandShape.height at its bottom corners, edge
-- midpoints and centre). The plan is thinned against the 9,000-part total and a lattice of
-- 1,115-radius circles every 128 studs, each held to 1,500 parts, which bounds every 1,024 circle
-- at 1,500: boulders first (up to ROCK_SHARE parts), then trees in a random order weighted
-- toward the ones within 400 of a road.
--
-- Silhouettes (spec §5.3): each 256 cell of a massif's window is two triangles of two wedges. A
-- vertex sits 12 under the lowest ground within 32 of it; each triangle's 16 sub-triangle
-- centroids, plus a 12-per-side grid of its points (91, edges included), are checked and its
-- vertices lowered until the sheet is at least 2 under the ground there (at a grid point: under
-- the lowest ground at it and its neighbours). Triangles whose ground stays near sea level are
-- left out.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Island = require(Shared.Config.Island)
local IslandShape = require(Shared.Island.IslandShape)
local RoadPath = require(Shared.Island.RoadPath)
local Breakable = require(script.Parent.Parent.Build.Breakable)

local Landmarks = {}

type PartProps = Geometry.PartProps

local Z = IslandShape.Zone
local V = Island.Volcano
local SEED_K = (Island.SEED % 1000) * 0.0137 + 0.5 -- the material rule's noise seed (IslandShape)
local NOISE_K = 0.78 -- IslandShape's noise scale (its noise() is math.noise * NOISE_K)
local FOREST_SCALE = Island.Materials.forestScale
local FOREST_LEVEL = Island.Materials.forestLevel
local M = Enum.Material
local rgb = Color3.fromRGB
local height = IslandShape.height

-- ---------------------------------------------------------------------------------------------
-- Slices
-- ---------------------------------------------------------------------------------------------
local sliceBudget = 0 -- seconds of work between yields (0: never yield)
local sliceStart = 0

local function step()
	if sliceBudget > 0 and os.clock() - sliceStart >= sliceBudget then
		task.wait()
		sliceStart = os.clock()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Palette and part helpers
-- ---------------------------------------------------------------------------------------------
local COL = {
	timber = rgb(139, 94, 58),
	timberAlt = rgb(152, 106, 68),
	timberDark = rgb(96, 64, 40),
	board = rgb(74, 46, 28),
	boardText = rgb(255, 250, 240),
	boardStroke = rgb(40, 24, 14),
	stone = rgb(166, 160, 150),
	stoneDark = rgb(120, 114, 106),
	slate = rgb(108, 112, 120),
	concrete = rgb(176, 174, 170),
	white = rgb(244, 243, 238),
	red = rgb(210, 54, 44),
	roof = rgb(182, 64, 46),
	iron = rgb(52, 54, 60),
	viewer = rgb(40, 120, 190),
	glass = rgb(190, 226, 242),
	lamp = rgb(255, 214, 140),
	window = rgb(255, 202, 112),
	aviation = rgb(255, 46, 36),
	lava = rgb(255, 104, 24),
	lavaHot = rgb(255, 170, 54),
	smokeDark = rgb(96, 92, 90),
	smokeLight = rgb(170, 166, 162),
	gull = rgb(246, 246, 244),
	gullWing = rgb(150, 156, 166),
	beak = rgb(250, 168, 40),
	hullBlue = rgb(40, 104, 170),
	hullGreen = rgb(46, 140, 96),
	cabin = rgb(238, 236, 228),
}

local function props(color: Color3, material: Enum.Material, name: string): PartProps
	return { Color = color, Material = material, Name = name }
end

-- visual only: collides with nothing and cannot be queried (wheel casts never land on it)
local function ghost(color: Color3, material: Enum.Material, name: string): PartProps
	return { Color = color, Material = material, Name = name, CanCollide = false, CanQuery = false, CanTouch = false }
end

-- Neon that glows (tagged NightNeon by the caller, except lava)
local function neon(color: Color3, name: string): PartProps
	return { Color = color, Material = M.Neon, Name = name, CastShadow = false }
end

local INVISIBLE: PartProps = {
	Transparency = 1,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	CastShadow = false,
	Name = "Emitter",
}

local BARRIER: PartProps = {
	Transparency = 1,
	CastShadow = false,
	CanQuery = false,
	CanTouch = false,
	CollisionGroup = "CarBarrier",
	Name = "Collider",
}

local UPRIGHT = CFrame.Angles(0, 0, math.rad(90)) -- cylinders run along local X; this stands them up
local QUARTER = CFrame.Angles(0, math.pi / 2, 0)
local HALF_TURN = CFrame.Angles(0, math.pi, 0)
local RAIL_IN = 0.15 -- rail beams end this far short of their post centres (inside the post)

local function tag(inst: Instance, name: string)
	CollectionService:AddTag(inst, name)
end

local function model(name: string, mode: Enum.ModelStreamingMode?): Model
	local m = Instance.new("Model")
	m.Name = name
	if mode then
		m.ModelStreamingMode = mode
	end
	return m
end

-- a lamp Light that DayNight switches on at night
local function nightLight(class: string, parent: Instance, settings: { [string]: any }): Light
	local l = Instance.new(class) :: Light
	l.Name = "NightLight"
	l.Shadows = false
	for k, v in settings do
		(l :: any)[k] = v
	end
	l.Parent = parent
	tag(l, "NightLight")
	return l
end

-- vertical cylinder from y0 to y1 at (x, z) on `frame`
local function column(parent: Instance, frame: CFrame, x: number, z: number, y0: number, y1: number, d: number, p: PartProps): Part
	return Geometry.cylinder(parent, y1 - y0, d, frame * CFrame.new(x, (y0 + y1) / 2, z) * UPRIGHT, p)
end

-- a beam of w x h section between world points a and b (not vertical)
local function beam(parent: Instance, a: Vector3, b: Vector3, w: number, h: number, p: PartProps): Part
	return Geometry.part(parent, Vector3.new(w, h, (b - a).Magnitude), CFrame.lookAt((a + b) / 2, b), p)
end

-- Railing on `frame`: a top and a mid rail between local points (ax, az) and (bx, bz) at
-- yBase + top and yBase + top / 2, ending RAIL_IN short of the end posts; posts every <= span,
-- each spot once (runs that meet share their corner post). A post stands from 0.15 under yBase
-- to 0.2 over the top rail's top face, so no post shares a face with a rail.
type Railer = (ax: number, az: number, bx: number, bz: number) -> ()
local function railer(parent: Instance, frame: CFrame, yBase: number, top: number, span: number, post: number, p: PartProps): Railer
	local seen: { [string]: boolean } = {}
	return function(ax: number, az: number, bx: number, bz: number)
		local dx, dz = bx - ax, bz - az
		local L = math.sqrt(dx * dx + dz * dz)
		local ux, uz = dx / L, dz / L
		for _, h in { top, top / 2 } do
			local a = (frame * CFrame.new(ax + ux * RAIL_IN, yBase + h, az + uz * RAIL_IN)).Position
			local b = (frame * CFrame.new(bx - ux * RAIL_IN, yBase + h, bz - uz * RAIL_IN)).Position
			beam(parent, a, b, 0.3, 0.3, p)
		end
		local n = math.max(1, math.ceil(L / span))
		for i = 0, n do
			local x, z = ax + dx * i / n, az + dz * i / n
			local k = ("%.2f %.2f"):format(x, z)
			if not seen[k] then
				seen[k] = true
				Geometry.part(parent, Vector3.new(post, top + 0.5, post), frame * CFrame.new(x, yBase + (top + 0.5) / 2 - 0.15, z), p)
			end
		end
	end
end

-- An invisible CarBarrier run on `frame` from local x0 to x1, its outer face on the owned edge
-- z = zEdge and its 1.6 depth on the inward side (inward = +1 or -1), from y0 up 5.
local function barrier(parent: Instance, frame: CFrame, x0: number, x1: number, zEdge: number, inward: number, y0: number)
	Geometry.part(parent, Vector3.new(math.abs(x1 - x0), 5, 1.6), frame * CFrame.new((x0 + x1) / 2, y0 + 2.5, zEdge + inward * 0.8), BARRIER)
end

-- Gable roof on `frame` (at the eave top, centred; ridge along local X): two wedges and a ridge cap.
local function gable(parent: Instance, frame: CFrame, length: number, halfSpan: number, rise: number, p: PartProps, cap: PartProps)
	Geometry.wedge(parent, Vector3.new(length, rise, halfSpan), frame * CFrame.new(0, rise / 2, halfSpan / 2) * HALF_TURN, p)
	Geometry.wedge(parent, Vector3.new(length, rise, halfSpan), frame * CFrame.new(0, rise / 2, -halfSpan / 2), p)
	Geometry.part(parent, Vector3.new(length + 0.4, 0.5, 0.9), frame * CFrame.new(0, rise - 0.1, 0), cap)
end

-- min and max ground under a footprint of half sizes hx, hz on `frame` (4 corners and the centre)
local CORNERS = { { -1, -1 }, { 1, -1 }, { 1, 1 }, { -1, 1 }, { 0, 0 } }
local function groundRange(frame: CFrame, hx: number, hz: number): (number, number)
	local lo, hi = math.huge, -math.huge
	for _, c in CORNERS do
		local p = frame * Vector3.new(c[1] * hx, 0, c[2] * hz)
		local h = height(p.X, p.Z)
		lo = math.min(lo, h)
		hi = math.max(hi, h)
	end
	return lo, hi
end

-- flat frame at (x, 0, z) whose front (-Z) faces the horizontal direction (dx, dz)
local function facing(x: number, z: number, dx: number, dz: number): CFrame
	return CFrame.lookAt(Vector3.new(x, 0, z), Vector3.new(x + dx, 0, z + dz))
end

-- ---------------------------------------------------------------------------------------------
-- Signs: dark brown boards with white FredokaOne lettering (one SurfaceGui per readable face)
-- ---------------------------------------------------------------------------------------------
local FONT = Font.fromEnum(Enum.Font.FredokaOne)
local SIGN_PPS = 20

local function lettering(board: BasePart, face: Enum.NormalId, text: string)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Sign"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = SIGN_PPS
	gui.LightInfluence = 0.3
	gui.MaxDistance = 700
	local label = Instance.new("TextLabel")
	label.Name = "Name"
	label.BackgroundTransparency = 1
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.Size = UDim2.fromScale(0.9, 0.68)
	label.FontFace = FONT
	label.Text = text
	label.TextScaled = true
	label.TextColor3 = COL.boardText
	label.TextStrokeColor3 = COL.boardStroke
	label.TextStrokeTransparency = 0.45
	label.Parent = gui
	gui.Parent = board
end

-- A board (width x tall, 0.6 thick) between two square posts of side `post`, on a flat frame at
-- y 0 (front = -Z), its top at world y `top`. The posts stand from `floor`, or from 1 under the
-- lowest ground at their footprint, to a cap. Returns the board.
local function postSign(
	parent: Instance,
	frame: CFrame,
	width: number,
	tall: number,
	top: number,
	text: string,
	both: boolean,
	post: number,
	postProps: PartProps,
	floor: number?
): BasePart
	local board = Geometry.part(parent, Vector3.new(width, tall, 0.6), frame * CFrame.new(0, top - tall / 2, 0), props(COL.board, M.WoodPlanks, "Board"))
	lettering(board, Enum.NormalId.Front, text)
	if both then
		lettering(board, Enum.NormalId.Back, text)
	end
	for _, side in { -1, 1 } do
		local pf = frame * CFrame.new(side * (width / 2 + post / 2 - 0.3), 0, 0) -- posts take the board ends 0.3 deep
		local y0 = floor or (groundRange(pf, post / 2, post / 2) - 1)
		local y1 = top + 0.4
		Geometry.part(parent, Vector3.new(post, y1 - y0, post), pf * CFrame.new(0, (y0 + y1) / 2, 0), postProps)
		Geometry.part(parent, Vector3.new(post + 0.5, 0.5, post + 0.5), pf * CFrame.new(0, y1 + 0.25, 0), postProps)
	end
	return board
end

-- a lamp post on `frame` from y0: pole, Neon head with a NightLight PointLight, cap (3 parts)
-- Breakable (Config/Breakables): snaps at the base and topples.
local function lampPost(owner: Instance, frame: CFrame, y0: number, tall: number, range: number)
	local parent = Breakable.new(owner, "Lamp", frame * CFrame.new(0, y0, 0))
	Breakable.pole(column(parent, frame, 0, 0, y0, y0 + tall + 0.1, 0.6, props(COL.iron, M.Metal, "LampPole")))
	local head = Geometry.part(parent, Vector3.new(1.2, 1.0, 1.2), frame * CFrame.new(0, y0 + tall + 0.5, 0), neon(COL.lamp, "LampHead"))
	tag(head, "NightNeon")
	nightLight("PointLight", head, { Range = range, Brightness = 1.6, Color = COL.lamp })
	Geometry.part(parent, Vector3.new(1.7, 0.35, 1.7), frame * CFrame.new(0, y0 + tall + 1.175, 0), props(COL.iron, M.Metal, "LampCap"))
end

-- a bench on `frame` (seated facing -Z), its feet at y0 (4 parts). The back stands 0.1 into
-- the seat, 0.1 narrower and 0.03 in from the seat's rear edge (no shared face).
local function bench(owner: Instance, frame: CFrame, y0: number)
	local parent = Breakable.new(owner, "Bench", frame * CFrame.new(0, y0, 0)) -- breakable: splinters
	local wood = props(COL.timber, M.WoodPlanks, "Bench")
	local leg = props(COL.iron, M.Metal, "BenchLeg")
	Geometry.part(parent, Vector3.new(5, 0.4, 1.6), frame * CFrame.new(0, y0 + 1.8, 0), wood)
	for _, x in { -2, 2 } do
		Geometry.part(parent, Vector3.new(0.4, 1.75, 1.3), frame * CFrame.new(x, y0 + 0.775, 0), leg)
	end
	Geometry.part(parent, Vector3.new(4.8, 1.3, 0.3), frame * CFrame.new(0, y0 + 2.55, 0.62), wood)
end

-- ---------------------------------------------------------------------------------------------
-- Roads and keep-outs
-- ---------------------------------------------------------------------------------------------
type Rect = { cx: number, cz: number, c: number, s: number, hu: number, hv: number }
local KEEP: { Rect } = {}

local function keep(cx: number, cz: number, rotDeg: number, hu: number, hv: number)
	local a = math.rad(rotDeg)
	table.insert(KEEP, { cx = cx, cz = cz, c = math.cos(a), s = math.sin(a), hu = hu, hv = hv })
end

-- inside a keep-out rectangle grown by margin (pads, plazas, bridges, the arch, the landmarks)
local function inKeepOut(x: number, z: number, margin: number): boolean
	for _, r in KEEP do
		local dx, dz = x - r.cx, z - r.cz
		local u = dx * r.c + dz * r.s
		local v = -dx * r.s + dz * r.c
		if math.abs(u) < r.hu + margin and math.abs(v) < r.hv + margin then
			return true
		end
	end
	return false
end

local function buildKeepOuts()
	table.clear(KEEP)
	local H = Island.Hub
	keep(0, 0, 0, H.waterHalfX + 12, H.waterHalfZ + 12) -- the central complex and its water box
	for _, g in Island.Gates do
		keep(g.sign * (g.quayX + g.kerbX) / 2, 0, 0, (g.kerbX - g.quayX) / 2 + 24, g.halfZ + g.wall + 24)
	end
	for _, b in Island.Bridges do
		keep(0, b.axisZ, 0, b.anchorX + b.anchorage.length + 60, 100)
	end
	local K = Island.KestrelArch
	keep(K.x, (K.springZ[1][1] + K.springZ[1][2]) / 2, 0, 60, (K.springZ[1][2] - K.springZ[1][1]) / 2 + 40)
	for _, p in Island.Pads do
		keep(p.x, p.z, p.rot or 0, p.hx + 18, p.hz + 18)
	end
	local P = Island.Pier
	keep((P.rootX + P.platform.x1) / 2, P.z, 0, (P.rootX - P.platform.x1) / 2 + 30, (P.platform.z1 - P.platform.z0) / 2 + 20)
	for _, poi in Island.POIs do
		if poi.kind == "lighthouse" then
			keep(poi.x, poi.z, 0, 48, 48)
		elseif poi.kind == "islet" then
			keep(poi.x, poi.z, 0, 60, 60)
		elseif poi.kind == "sign" then
			keep(poi.x, poi.z, 0, 30, 30)
		end
	end
	for _, t in Island.Turbines do
		keep(t[1], t[2], 0, 24, 24)
	end
	-- the roads' abutments and wing walls at every viaduct and arch end: stations end - 4 .. end + 6
	-- along the road and out to half + 92 across (Roads.abutment)
	for _, p in RoadPath.all() do
		for _, st in p.structures do
			if st.kind == "viaduct" or st.kind == "arch" then
				for _, s in { st.s0, st.s1 } do
					local x, z, tx, tz = RoadPath.planAt(p, s)
					keep(x, z, math.deg(math.atan2(tz, tx)), 12, RoadPath.halfAt(p, s) + 96)
				end
			end
		end
	end
end

-- clear by `extra` beyond half + verge of every road piece within reach
local ROAD_REACH = 90
local function roadClear(x: number, z: number, extra: number): boolean
	for _, id in RoadPath.piecesNear(x, z, ROAD_REACH) do
		local p, _, d, _, _, half = RoadPath.pieceNearest(id, x, z)
		if p and d < half + p.verge + extra then
			return false
		end
	end
	return true
end

-- nearest road point: x, y, z and the unit tangent (nil when none within reach)
local function nearestRoadPoint(x: number, z: number, reach: number): (number?, number, number, number, number)
	local p, s = RoadPath.nearest(x, z, reach)
	if not p then
		return nil, 0, 0, 0, 0
	end
	local rx, ry, rz, tx, tz = RoadPath.eval(p, s)
	local L = math.sqrt(tx * tx + tz * tz)
	return rx, ry, rz, tx / L, tz / L
end

-- ---------------------------------------------------------------------------------------------
-- Pads
-- ---------------------------------------------------------------------------------------------
local function padFrame(id: string): (Island.Pad, CFrame)
	for _, p in Island.Pads do
		if p.id == id then
			return p, CFrame.new(p.x, p.y, p.z) * CFrame.Angles(0, -math.rad(p.rot or 0), 0)
		end
	end
	error("no pad " .. id)
end

local function ownRect(id: string): Island.PadRect
	for _, r in Island.PadLayouts[id] do
		if r.owner == "landmarks" then
			return r
		end
	end
	error("no landmarks rectangle on pad " .. id)
end

-- ---------------------------------------------------------------------------------------------
-- Frostcrown Lookout (SUMMIT pad, its landmarks rectangle)
-- ---------------------------------------------------------------------------------------------
local function frostcrownLookout(m: Model)
	local _, padCF = padFrame("SUMMIT")
	local rect = ownRect("SUMMIT")
	local hu, hv = (rect.u1 - rect.u0) / 2, (rect.v1 - rect.v0) / 2
	-- tower frame: a along the pad's u, b along v, y from the pad top
	local T = padCF * CFrame.new((rect.u0 + rect.u1) / 2, 0, (rect.v0 + rect.v1) / 2)
	local Y0 = 0.2 -- the yard paving's top over the pad top
	local RISE, THICK, RAIL = 0.7, 1.4, 3.0
	local DECK = Y0 + 40 * RISE -- 28.2: 8 flights of 4 steps and a landing each

	local dark = props(COL.timberDark, M.Wood, "TowerFrame")
	local railP = props(COL.timberDark, M.Wood, "Rail")

	-- yard paving over the whole rectangle (3.1 deep: it stands whether or not the pad slab runs under it)
	Geometry.part(m, Vector3.new(2 * hu, 3.1, 2 * hv), T * CFrame.new(0, Y0 - 1.55, 0), props(COL.slate, M.Slate, "Yard"))

	-- core: stone base, timber shaft (12 x 12)
	Geometry.part(m, Vector3.new(12, 12.5, 12), T * CFrame.new(0, 5.75, 0), props(COL.stone, M.Cobblestone, "TowerBase"))
	Geometry.part(m, Vector3.new(12, 15, 12), T * CFrame.new(0, 19.5, 0), props(COL.timber, M.WoodPlanks, "Tower"))

	-- square spiral stair round the core. Side frame S: travel along +X, outward along +Z; the
	-- strip is z 6..12, the flight x -6..6, the corner landing after it x 6..12, z 6..12. Steps
	-- butt against the core face (z 6), so their end faces never share the core's side planes.
	local stepP = props(COL.timber, M.WoodPlanks, "Step")
	local landP = props(COL.timberAlt, M.WoodPlanks, "Landing")
	for f = 0, 7 do
		local S = T * CFrame.Angles(0, f % 4 * math.pi / 2, 0)
		for k = 1, 4 do
			local top = Y0 + (5 * f + k) * RISE
			Geometry.part(m, Vector3.new(3, THICK, 6), S * CFrame.new(-7.5 + 3 * k, top - THICK / 2, 9), stepP)
		end
		local landTop = Y0 + (5 * f + 5) * RISE
		if f < 7 then
			Geometry.part(m, Vector3.new(6, THICK, 6), S * CFrame.new(9, landTop - THICK / 2, 9), landP)
		end
		-- outer handrail, corner column to corner column
		local y0 = Y0 + 5 * f * RISE + RAIL
		beam(m, (S * CFrame.new(-11.25, y0, 11.5)).Position, (S * CFrame.new(11.25, landTop + RAIL, 11.5)).Position, 0.3, 0.3, railP)
	end
	-- corner columns (the deck's corner posts too); the south-west one stops at its top landing's rail
	local colTop = DECK + RAIL + 0.2
	for _, c in { { 11.5, 11.5, colTop }, { 11.5, -11.5, colTop }, { -11.5, 11.5, colTop }, { -11.5, -11.5, Y0 + 35 * RISE + RAIL + 0.2 } } do
		Geometry.part(m, Vector3.new(0.8, c[3] + 0.5, 0.8), T * CFrame.new(c[1], (c[3] - 0.5) / 2, c[2]), dark)
	end

	-- the deck: north strip, core and east strip, south-east corner; open over the south strip,
	-- the south-west corner and the west strip, where the last two flights climb
	local deckP = props(COL.timber, M.WoodPlanks, "Deck")
	for _, r in { { -12, 12, 6, 12 }, { -6, 12, -6, 6 }, { 6, 12, -12, -6 } } do
		Geometry.part(m, Vector3.new(r[2] - r[1], 1.2, r[4] - r[3]), T * CFrame.new((r[1] + r[2]) / 2, DECK - 0.6, (r[3] + r[4]) / 2), deckP)
	end
	local deckRail = railer(m, T, DECK, RAIL, 5, 0.5, railP) -- span 5: no post on a deck seam (z -6)
	deckRail(-11.5, 11.5, 11.5, 11.5) -- north (its end posts sit inside the corner columns)
	deckRail(11.5, 11.5, 11.5, -11.5) -- east
	deckRail(11.5, -11.5, 6.3, -11.5) -- south, along the south-east corner
	deckRail(6.3, -11.5, 6.3, -5.7) -- opening: the south-east corner's west edge
	deckRail(6.3, -5.7, -5.7, -5.7) -- opening: the core's south edge
	deckRail(-5.7, -5.7, -5.7, 6.0) -- opening: the core's west edge (the last flight's rail covers the north-west corner)

	-- roof over the core: 4 posts, eaves, a gable and a hanging lantern
	local ROOF = 35.0
	for _, q in { { 5.5, 5.5 }, { 5.5, -5.5 }, { -5.5, 5.5 }, { -5.5, -5.5 } } do
		Geometry.part(m, Vector3.new(0.8, ROOF - DECK, 0.8), T * CFrame.new(q[1], (DECK + ROOF) / 2, q[2]), dark)
	end
	Geometry.part(m, Vector3.new(15, 0.6, 15), T * CFrame.new(0, ROOF + 0.3, 0), props(COL.timberDark, M.WoodPlanks, "Eaves"))
	gable(m, T * CFrame.new(0, ROOF + 0.6, 0), 15.4, 7.7, 4.6, props(COL.roof, M.WoodPlanks, "Roof"), props(COL.timberDark, M.Wood, "Ridge"))
	local lantern = Geometry.part(m, Vector3.new(0.8, 1.0, 0.8), T * CFrame.new(0, ROOF - 0.5, 0), neon(COL.lamp, "Lantern"))
	tag(lantern, "NightNeon")
	nightLight("PointLight", lantern, { Range = 26, Brightness = 1.6, Color = COL.lamp })

	-- yard rail with the entrance gap on the parking side (lined up with the stair foot), then a
	-- CarBarrier along every edge of the rectangle (walkers pass through it)
	local ea, eb = hu - 0.4, hv - 0.4
	local yardRail = railer(m, T, Y0, 2.6, 6, 0.5, props(COL.timberDark, M.Wood, "YardRail"))
	yardRail(-ea, eb, -14, eb)
	yardRail(-6, eb, ea, eb)
	yardRail(ea, eb, ea, -eb)
	yardRail(ea, -eb, -ea, -eb)
	yardRail(-ea, -eb, -ea, eb)
	local yb = Y0 - 0.5
	barrier(m, T, -hu, hu, hv, -1, yb)
	barrier(m, T, -hu, hu, -hv, 1, yb)
	barrier(m, T * QUARTER, -hv, hv, hu, -1, yb)
	barrier(m, T * QUARTER, -hv, hv, -hu, 1, yb)

	-- name board inside the yard by the entrance, facing the parking bays (+v)
	local boardFrame = T * CFrame.new(5, 0, 14) * HALF_TURN
	local board = Geometry.part(m, Vector3.new(13.2, 2.8, 0.4), boardFrame * CFrame.new(0, Y0 + 3.9, 0), props(COL.board, M.WoodPlanks, "Board"))
	lettering(board, Enum.NormalId.Front, "Frostcrown Lookout")
	for _, x in { -6.6, 6.6 } do
		Geometry.part(m, Vector3.new(0.6, 6.1, 0.6), boardFrame * CFrame.new(x, Y0 - 0.4 + 3.05, 0), dark)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Anvil Brink (BRINK pad, its landmarks rectangle on the west edge)
-- ---------------------------------------------------------------------------------------------
local function anvilBrink(m: Model)
	local pad, padCF = padFrame("BRINK")
	local rect = ownRect("BRINK")
	local Y0 = 0.2
	Geometry.part(m, Vector3.new(rect.u1 - rect.u0, 3.1, rect.v1 - rect.v0), padCF * CFrame.new((rect.u0 + rect.u1) / 2, Y0 - 1.55, (rect.v0 + rect.v1) / 2), props(COL.timber, M.WoodPlanks, "Platform"))
	-- Roads leave the pad skirt out where a landmarks rectangle touches the pad edge; this one
	-- closes it with the same strip (4 out, top 0.05 under the pad top at the edge, 0.95 lower
	-- at its outer edge, 1.2 thick), so the skirt line runs unbroken past the platform.
	local function P(u: number, v: number, dy: number): Vector3
		return padCF * Vector3.new(u, dy, v)
	end
	local SKIRT: PartProps = { Color = rgb(126, 124, 116), Material = M.Concrete, CastShadow = false, Name = "Skirt" }
	local SW, ST, SD = Island.RoadBuild.skirt, 0.05, Island.RoadBuild.skirtDrop
	if rect.u0 <= -pad.hx + 0.01 then
		local e = -pad.hx
		Geometry.rect(m, P(e, rect.v0, -ST), P(e, rect.v1, -ST), P(e - SW, rect.v1, -ST - SD), P(e - SW, rect.v0, -ST - SD), 1.2, SKIRT)
	end

	-- west railing, and the CarBarriers: the railing's (on its car side) and the other three edges
	local railP = props(COL.timberDark, M.Wood, "Rail")
	local west = railer(m, padCF, Y0, 3.0, 6.6, 0.5, railP)
	west(rect.u0 + 0.4, rect.v0 + 0.4, rect.u0 + 0.4, rect.v1 - 0.4)
	local along = padCF * QUARTER -- local x = -v, z = u
	barrier(m, along, -rect.v1, -rect.v0, rect.u0, 1, Y0 - 0.5)
	barrier(m, along, -rect.v1, -rect.v0, rect.u1, -1, Y0 - 0.5)
	barrier(m, padCF, rect.u0, rect.u1, rect.v1, -1, Y0 - 0.5)
	barrier(m, padCF, rect.u0, rect.u1, rect.v0, 1, Y0 - 0.5)
	-- stone bollards along the open edges (walkers pass between them)
	local bollard = props(COL.stone, M.Cobblestone, "Bollard")
	for v = rect.v0 + 4, rect.v1 - 4, 8 do
		column(m, padCF, rect.u1 - 0.9, v, Y0 - 0.2, Y0 + 2.4, 1.2, bollard)
	end
	for _, v in { rect.v0 + 0.9, rect.v1 - 0.9 } do
		for u = rect.u0 + 6, rect.u1 - 4, 6 do
			column(m, padCF, u, v, Y0 - 0.2, Y0 + 2.4, 1.2, bollard)
		end
	end

	-- two coin viewers aimed at the central complex
	local centre = padCF * Vector3.new((rect.u0 + rect.u1) / 2, 0, (rect.v0 + rect.v1) / 2)
	local hubDir = Vector3.new(-centre.X, 0, -centre.Z).Unit
	local iron = props(COL.iron, M.Metal, "Viewer")
	for _, v in { -12, 12 } do
		local base = padCF * CFrame.new(rect.u0 + 2.6, 0, v)
		column(m, base, 0, 0, Y0 - 0.1, Y0 + 0.15, 1.8, iron)
		column(m, base, 0, 0, Y0 + 0.1, Y0 + 3.4, 0.7, iron)
		local hp = (base * CFrame.new(0, Y0 + 3.9, 0)).Position
		local head = CFrame.lookAt(hp, hp + hubDir)
		Geometry.part(m, Vector3.new(1.3, 1.0, 2.0), head, props(COL.viewer, M.SmoothPlastic, "ViewerHead"))
		Geometry.ball(m, 0.8, head * CFrame.new(-0.32, 0.05, -0.95), props(COL.glass, M.Glass, "ViewerLens"))
		Geometry.ball(m, 0.8, head * CFrame.new(0.32, 0.05, -0.95), props(COL.glass, M.Glass, "ViewerLens"))
	end
	-- benches looking out west, one lamp
	for _, v in { -24, 24 } do
		bench(m, padCF * CFrame.new(rect.u0 + 10, 0, v) * QUARTER, Y0)
	end
	lampPost(m, padCF * CFrame.new(rect.u1 - 4, 0, 0), Y0 - 0.2, 10, 32)

	-- name board at the north end, facing the hub, lettered on both faces
	local bp = padCF * Vector3.new((rect.u0 + rect.u1) / 2, 0, rect.v1 - 10)
	postSign(m, facing(bp.X, bp.Z, hubDir.X, hubDir.Z), 12, 2.8, pad.y + Y0 + 5.6, "Anvil Brink", true, 0.7, props(COL.timberDark, M.Wood, "BoardPost"), pad.y + Y0 - 0.2)
end

-- ---------------------------------------------------------------------------------------------
-- Place boards: Harebell Pass and Brightwater Straight
-- ---------------------------------------------------------------------------------------------
local function harebellSign(m: Model, poi: Island.POI)
	local rx, ry, rz = nearestRoadPoint(poi.x, poi.z, 400)
	local fx, fz = 1, 0
	local top = height(poi.x, poi.z) + 12
	if rx then
		-- face the road, the board's top 5 over the road: on the slope below the road its whole
		-- face clears the hillside in a driver's view
		local dx, dz = rx - poi.x, rz - poi.z
		local L = math.sqrt(dx * dx + dz * dz)
		fx, fz = dx / L, dz / L
		top = ry + 5
	end
	local frame = facing(poi.x, poi.z, fx, fz)
	local _, hi = groundRange(frame, 14, 0.5)
	top = math.max(top, hi + 1.5 + 9) -- the board clears the hillside under it by 1.5
	postSign(m, frame, 28, 9, top, poi.name, false, 2.4, props(COL.stone, M.Cobblestone, "Pillar"))
end

local function brightwaterSign(m: Model, poi: Island.POI)
	-- across the straight's direction, so it reads to traffic both ways
	local rx, _, _, tx, tz = nearestRoadPoint(poi.x, poi.z, 400)
	local fx, fz = 1, 0
	if rx then
		fx, fz = tx, tz
	end
	local frame = facing(poi.x, poi.z, fx, fz)
	local _, hi = groundRange(frame, 12.4, 0.7)
	postSign(m, frame, 24, 7, hi + 12, poi.name, true, 1.4, props(COL.timberDark, M.Wood, "Post"))
end

-- ---------------------------------------------------------------------------------------------
-- Driftwood Pier
-- ---------------------------------------------------------------------------------------------
-- a moored boat on `frame` (bow toward -Z): hull, raked bow, deck, cabin and roof (5 parts)
local function boat(m: Model, frame: CFrame, hull: Color3)
	local hp = props(hull, M.WoodPlanks, "Hull")
	local yc = -2.5 -- hull -3.8..-1.2: the waterline (-3) a third of the way up
	Geometry.part(m, Vector3.new(4, 2.6, 10), frame * CFrame.new(0, yc, 0), hp)
	Geometry.wedge(m, Vector3.new(4, 2.6, 3), frame * CFrame.new(0, yc, -6.5) * CFrame.Angles(0, 0, math.pi), hp)
	Geometry.part(m, Vector3.new(3.4, 0.2, 9.6), frame * CFrame.new(0, yc + 1.35, 0.1), props(COL.timber, M.WoodPlanks, "BoatDeck"))
	Geometry.part(m, Vector3.new(2.8, 2.2, 3.2), frame * CFrame.new(0, yc + 2.55, 1.6), props(COL.cabin, M.SmoothPlastic, "Cabin"))
	Geometry.part(m, Vector3.new(3.2, 0.3, 3.8), frame * CFrame.new(0, yc + 3.8, 1.6), props(COL.red, M.SmoothPlastic, "CabinRoof"))
end

local function driftwoodPier(m: Model)
	local P = Island.Pier
	local z0 = P.z
	local half = P.width / 2
	local top = P.deckTop
	local deckBottom = top - 0.8
	local pl = P.platform
	local pcx, pcz = (pl.x0 + pl.x1) / 2, (pl.z0 + pl.z1) / 2
	local pile = props(COL.timberDark, M.Wood, "Pile")
	local capP = props(COL.timberDark, M.Wood, "PileCap")

	-- deck sections (about 40 long, alternating tones) and the end platform
	local len = P.rootX - P.endX
	local nSec = math.max(1, math.floor(len / 40 + 0.5))
	local secLen = len / nSec
	for i = 0, nSec - 1 do
		local tone = if i % 2 == 0 then COL.timber else COL.timberAlt
		Geometry.part(m, Vector3.new(secLen, 0.8, P.width), CFrame.new(P.rootX - secLen * (i + 0.5), top - 0.4, z0), props(tone, M.WoodPlanks, "Deck"))
	end
	Geometry.part(m, Vector3.new(pl.x0 - pl.x1, 0.8, pl.z1 - pl.z0), CFrame.new(pcx, top - 0.4, pcz), props(COL.timber, M.WoodPlanks, "Platform"))

	-- stone abutment under the root (2 wider than the deck, so no side shares the deck's plane)
	local ab = P.abutment
	Geometry.part(m, Vector3.new(ab.x1 - ab.x0, deckBottom - ab.bottom, P.width + 2), CFrame.new((ab.x0 + ab.x1) / 2, (deckBottom + ab.bottom) / 2, z0), props(COL.stone, M.Cobblestone, "Abutment"))
	-- a stone step up from the beach
	local sLo = groundRange(CFrame.new(ab.x1 + 1.5, 0, z0), 1.5, 4)
	local sTop = math.max(sLo + 0.6, (sLo + top) / 2)
	if sTop < top - 0.4 then
		Geometry.part(m, Vector3.new(3, sTop - (sLo - 0.8), 8), CFrame.new(ab.x1 + 1.5, (sTop + sLo - 0.8) / 2, z0), props(COL.stoneDark, M.Cobblestone, "Step"))
	end

	-- piles every pileStep along both deck edges (bed - 4 up into the deck), a cross cap per bent
	local x = P.rootX - 8
	while x > P.endX do
		for _, side in { -1, 1 } do
			local pz = z0 + side * (half - 0.7)
			column(m, CFrame.identity, x, pz, height(x, pz) - 4, top - 0.5, P.pile, pile)
		end
		Geometry.part(m, Vector3.new(0.9, 0.8, P.width - 0.4), CFrame.new(x, deckBottom - 0.4, z0), capP)
		x -= P.pileStep
	end
	-- piles under the platform: 3 bents of 4
	for _, px in { pl.x0 - 4, pcx, pl.x1 + 4 } do
		for _, pz in { pl.z0 + 3, pl.z0 + 12, pl.z1 - 12, pl.z1 - 3 } do
			column(m, CFrame.identity, px, pz, height(px, pz) - 4, top - 0.5, P.pile, pile)
		end
		Geometry.part(m, Vector3.new(0.9, 0.8, pl.z1 - pl.z0 - 0.4), CFrame.new(px, deckBottom - 0.4, pcz), capP)
	end

	-- railings: both deck sides from behind the bollards, then round the platform's open sides
	local rail = railer(m, CFrame.identity, top, 3.0, 10, 0.5, props(COL.timberDark, M.Wood, "Rail"))
	local rz = half - 0.4
	local px0, px1, pz0, pz1 = pl.x0 - 0.4, pl.x1 + 0.4, pl.z0 + 0.4, pl.z1 - 0.4
	rail(P.rootX - 4, z0 - rz, px0, z0 - rz)
	rail(P.rootX - 4, z0 + rz, px0, z0 + rz)
	rail(px0, z0 - half - 0.4, px0, pz0)
	rail(px0, pz0, px1, pz0)
	rail(px1, pz0, px1, pz1)
	rail(px1, pz1, px0, pz1)
	rail(px0, pz1, px0, z0 + half + 0.4)

	-- 3 bollards with 3-wide gaps across the root, a CarBarrier on their land side, and one along
	-- each deck side over the dry beach so no car slips under the deck
	local bollard = props(COL.iron, M.Metal, "Bollard")
	for _, bz in { -5, 0, 5 } do
		column(m, CFrame.identity, P.rootX - 2.5, z0 + bz, top - 0.2, top + 3.2, 2, bollard)
	end
	local rootLo = groundRange(CFrame.new(P.rootX + 1, 0, z0), 1, 8)
	Geometry.part(m, Vector3.new(1.6, top + 5 - (rootLo - 1), P.width + 4), CFrame.new(P.rootX - 0.8, (top + 5 + rootLo - 1) / 2, z0), BARRIER)
	local dryTo = P.rootX
	while dryTo > P.endX and height(dryTo - 4, z0 - half - 1.2) > Island.WATER_Y - 0.5 do
		dryTo -= 4
	end
	if dryTo < P.rootX then
		for _, side in { -1, 1 } do
			local bz = z0 + side * (half + 0.8)
			local g = math.min(height(dryTo - 4, bz), height(P.rootX, bz)) - 1
			Geometry.part(m, Vector3.new(P.rootX - dryTo + 4, deckBottom - g, 1.6), CFrame.new((P.rootX + dryTo - 4) / 2, (deckBottom + g) / 2, bz), BARRIER)
		end
	end

	-- gateway with the name board over the root, facing the land
	local gx = P.rootX - 5.5
	local post = props(COL.timberDark, M.Wood, "GatePost")
	for _, side in { -1, 1 } do
		local gz = z0 + side * (half + 2)
		local lo = groundRange(CFrame.new(gx, 0, gz), 0.5, 0.5)
		Geometry.part(m, Vector3.new(1, 12.6 - (lo - 1), 1), CFrame.new(gx, (12.6 + lo - 1) / 2, gz), post)
	end
	local board = Geometry.part(m, Vector3.new(P.width + 4, 3, 0.5), CFrame.new(gx, 10.5, z0) * CFrame.Angles(0, -math.pi / 2, 0), props(COL.board, M.WoodPlanks, "Board"))
	lettering(board, Enum.NormalId.Front, "Driftwood Pier")

	-- platform furniture: two lamps, two benches looking out to sea, two moored boats
	for _, lz in { pz0 + 1.2, pz1 - 1.2 } do
		lampPost(m, CFrame.new(pl.x1 + 2, 0, lz), top - 0.2, 8, 30)
	end
	for _, bz in { -5, 5 } do
		bench(m, CFrame.new(pl.x1 + 7, 0, z0 + bz) * QUARTER, top)
	end
	boat(m, CFrame.new(pcx, 0, pl.z0 - 4.5) * QUARTER, COL.hullBlue)
	boat(m, CFrame.new(pcx + 2, 0, pl.z1 + 4.5) * QUARTER, COL.hullGreen)
end

-- ---------------------------------------------------------------------------------------------
-- Mount Emberhold: lava glow (Neon pools, 6 PointLights with embers) and the Persistent plume
-- ---------------------------------------------------------------------------------------------
-- pools {dx, dz, radius} from the crater centre: inside radius 160 (the flat lake runs to about
-- 187), each 60 + its radius clear of the causeway centreline (x = crater x). Each pool is a soft
-- glow, not a hard disc: a faint wide rim sunk to the crust and a smaller hot core just over it.
local POOLS = {
	{ 119, 38, 14 },
	{ 125, -50, 12 },
	{ 98, 94, 9 },
	{ 98, -105, 9 },
	{ 148, 5, 7 },
	{ -115, 28, 13 },
	{ -130, -43, 11 },
	{ -95, 100, 8 },
	{ -100, -100, 10 },
	{ -150, -8, 6 },
}
-- soft smoke puff for the plume and the haze (the default particle is a hard sparkle star)
local SMOKE_TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

local function lavaGlow(m: Model)
	for _, q in Island.LavaLights do
		local p = Geometry.part(m, Vector3.new(2, 2, 2), CFrame.new(q[1], q[2], q[3]), INVISIBLE)
		p.Name = "LavaLight"
		local l = Instance.new("PointLight")
		l.Name = "LavaGlow"
		l.Color = COL.lava
		l.Range = 60
		l.Brightness = 2
		l.Shadows = false
		l.Parent = p
		tag(l, "IslandLava")
		local e = Instance.new("ParticleEmitter")
		e.Name = "Embers"
		e.Rate = 3
		e.Lifetime = NumberRange.new(3, 5)
		e.Speed = NumberRange.new(4, 9)
		e.SpreadAngle = Vector2.new(35, 35)
		e.Acceleration = Vector3.new(0, 2, 0)
		e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0.1) })
		e.Color = ColorSequence.new(COL.lavaHot, COL.lava)
		e.LightEmission = 1
		e.LightInfluence = 0
		e.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0), NumberSequenceKeypoint.new(1, 1) })
		e.RotSpeed = NumberRange.new(-90, 90)
		e.Parent = p
		-- heat haze: a few large, faint, slow puffs rising off the lava
		local hz = Instance.new("ParticleEmitter")
		hz.Name = "HeatHaze"
		hz.Texture = SMOKE_TEXTURE
		hz.Rate = 1.5
		hz.Lifetime = NumberRange.new(4, 6)
		hz.Speed = NumberRange.new(2, 4)
		hz.SpreadAngle = Vector2.new(20, 20)
		hz.EmissionDirection = Enum.NormalId.Top
		hz.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 10), NumberSequenceKeypoint.new(1, 26) })
		hz.Color = ColorSequence.new(COL.lavaHot, COL.smokeLight)
		hz.LightEmission = 0.4
		hz.LightInfluence = 0.3
		hz.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.94), NumberSequenceKeypoint.new(0.4, 0.88), NumberSequenceKeypoint.new(1, 1) })
		hz.Rotation = NumberRange.new(0, 360)
		hz.RotSpeed = NumberRange.new(-8, 8)
		hz.Parent = p
	end
	for i, q in POOLS do
		local pool = {
			Color = COL.lava,
			Material = M.Neon,
			Name = "LavaPool",
			Transparency = 0.45,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
		}
		column(m, CFrame.identity, V.x + q[1], V.z + q[2], V.lake - 0.6, V.lake + 0.3, 2 * q[3], pool)
		local core = table.clone(pool)
		core.Color = if i % 3 == 0 then COL.lavaHot else COL.lava
		core.Transparency = 0.15
		core.Name = "LavaPoolCore"
		column(m, CFrame.identity, V.x + q[1], V.z + q[2], V.lake - 0.5, V.lake + 0.6, 1.1 * q[3], core)
	end
end

local function plumeVent(silhouettes: Instance)
	local vent = model("PlumeVent", Enum.ModelStreamingMode.Persistent)
	local P = V.plume
	local p = Geometry.part(vent, Vector3.new(30, 2, 30), CFrame.new(P.x, 466, P.z), INVISIBLE)
	p.Name = "Vent"
	local e = Instance.new("ParticleEmitter")
	e.Name = "Plume"
	e.Texture = SMOKE_TEXTURE
	e.Rate = 6
	e.Lifetime = NumberRange.new(18, 22)
	e.Speed = NumberRange.new(32, 38) -- about 700 of rise: the plume tops out near 1,150
	e.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 40), NumberSequenceKeypoint.new(1, 160) })
	e.Color = ColorSequence.new(COL.smokeDark, COL.smokeLight)
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.2, 0.4),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.LightEmission = 0
	e.LightInfluence = 1
	e.EmissionDirection = Enum.NormalId.Top
	e.SpreadAngle = Vector2.new(6, 6)
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-6, 6)
	e.Acceleration = Vector3.new(0.8, 0, 0.4) -- a slow drift on the westerly
	e.Parent = p
	local s = Instance.new("Smoke")
	s.Name = "VentSmoke"
	s.Size = 60
	s.RiseVelocity = 20
	s.Opacity = 0.3
	s.Color = COL.smokeLight
	s.Parent = p
	vent.Parent = silhouettes
end

-- ---------------------------------------------------------------------------------------------
-- Anvil Wind Farm
-- ---------------------------------------------------------------------------------------------
local TOWER_D = { 5.0, 4.4, 3.8, 3.2 }
local ROTOR_AXIS = Vector3.new(-1, 0, 0) -- every rotor faces the westerly

-- blade segments root to tip {r0, r1, width, thickness, pitch degrees, red}: each narrower,
-- thinner and less pitched than the last, overlapping it 0.3 (no shared face); a red tip
local BLADE = {
	{ 1.2, 9.5, 2.3, 0.6, 14, false },
	{ 9.2, 18.5, 1.75, 0.45, 9, false },
	{ 18.2, 25.0, 1.2, 0.35, 5, false },
	{ 24.7, 27.6, 0.9, 0.28, 3, true },
}

-- one turbine (29 parts): foundation, 4 tapering tower sections (70), a yaw collar, the nacelle
-- with a rounded tail and a cooler, the aviation light, door and step, a transformer kiosk, and
-- the rotor model (hub, spinner and nose, 3 blades of 4 tapering segments)
local function turbine(m: Model, x: number, z: number)
	local F = CFrame.new(x, 0, z)
	local lo, hi = groundRange(F, 4, 4)
	local base = hi + 0.5
	local white = props(COL.white, M.SmoothPlastic, "Tower")
	column(m, F, 0, 0, lo - 1, base, 8.4, props(COL.concrete, M.Concrete, "Foundation"))
	for k = 1, 4 do
		column(m, F, 0, 0, base + 17.5 * (k - 1) - (if k == 1 then 0.3 else 0.5), base + 17.5 * k, TOWER_D[k], white)
	end
	local hubY = base + 71.6
	column(m, F, 0, 0, base + 69.6, base + 70.1, 3.7, props(COL.iron, M.Metal, "YawCollar"))
	Geometry.part(m, Vector3.new(10, 3.4, 3.4), F * CFrame.new(1.2, hubY, 0), props(COL.white, M.SmoothPlastic, "Nacelle"))
	Geometry.cylinder(m, 0.9, 3.0, F * CFrame.new(6.55, hubY, 0), props(COL.white, M.SmoothPlastic, "NacelleTail"))
	Geometry.part(m, Vector3.new(3.0, 0.8, 2.2), F * CFrame.new(2.0, hubY + 2.0, 0), props(COL.concrete, M.Metal, "Cooler"))
	local beacon = Geometry.ball(m, 0.8, F * CFrame.new(4.6, hubY + 1.9, 0), neon(COL.aviation, "AviationLight"))
	tag(beacon, "NightNeon")
	Geometry.part(m, Vector3.new(0.4, 3.4, 2.0), F * CFrame.new(2.45, base + 1.8, 0), props(COL.iron, M.Metal, "Door"))
	Geometry.part(m, Vector3.new(1.6, 0.4, 2.4), F * CFrame.new(3.3, base + 0.1, 0), props(COL.concrete, M.Concrete, "DoorStep"))
	-- transformer kiosk beside the foundation, 0.5 into the ground at its lowest corner
	local KF = F * CFrame.new(0, 0, 7.2)
	local klo, khi = groundRange(KF, 1.5, 1.2)
	Geometry.part(m, Vector3.new(3, khi + 3.2 - (klo - 0.5), 2.4), KF * CFrame.new(0, (khi + 3.2 + klo - 0.5) / 2, 0), props(COL.concrete, M.Concrete, "Kiosk"))
	Geometry.part(m, Vector3.new(3.5, 0.3, 2.9), KF * CFrame.new(0, khi + 3.35, 0), props(COL.iron, M.Metal, "KioskRoof"))

	local rotor = model("Rotor")
	local hubPos = Vector3.new(x - 4.6, hubY, z)
	Geometry.ball(rotor, 3.2, CFrame.new(hubPos), ghost(COL.white, M.SmoothPlastic, "RotorHub"))
	Geometry.cylinder(rotor, 1.8, 2.4, CFrame.new(hubPos + ROTOR_AXIS * 1.7), ghost(COL.white, M.SmoothPlastic, "Spinner"))
	Geometry.ball(rotor, 2.4, CFrame.new(hubPos + ROTOR_AXIS * 2.6), ghost(COL.white, M.SmoothPlastic, "Nose"))
	local bladeP = ghost(COL.white, M.SmoothPlastic, "Blade")
	local tipP = ghost(COL.red, M.SmoothPlastic, "BladeTip")
	for i = 0, 2 do
		local a = i * 2 * math.pi / 3 + 0.35
		local r = Vector3.new(0, math.cos(a), math.sin(a))
		for _, s in BLADE do
			local c = hubPos + r * ((s[1] + s[2]) / 2)
			local cf = CFrame.fromMatrix(c, ROTOR_AXIS:Cross(r), r) * CFrame.Angles(0, math.rad(s[5]), 0)
			Geometry.part(rotor, Vector3.new(s[3], s[2] - s[1], s[4]), cf, if s[6] then tipP else bladeP)
		end
	end
	rotor.WorldPivot = CFrame.lookAt(hubPos, hubPos + ROTOR_AXIS)
	rotor:SetAttribute("Rpm", 12)
	tag(rotor, "IslandRotor")
	rotor.Parent = m
end

local function windFarm(m: Model, failed: { string })
	for i, t in Island.Turbines do
		local tm = model("Turbine" .. i, Enum.ModelStreamingMode.Atomic)
		local ok, err = xpcall(turbine, debug.traceback, tm, t[1], t[2])
		if ok then
			tm.Parent = m
		else
			table.insert(failed, "Turbine" .. i)
			warn(("[Landmarks] Turbine%d failed:\n%s"):format(i, tostring(err)))
			tm:Destroy()
		end
		step()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Beacon Point Lighthouse
-- ---------------------------------------------------------------------------------------------
local function lighthouse(m: Model, poi: Island.POI)
	local cx, cz = poi.x, poi.z
	local rx, _, rz = nearestRoadPoint(cx, cz, 900)
	local dx, dz = -cx, -cz
	if rx then
		dx, dz = rx - cx, rz - cz
	end
	local L = math.sqrt(dx * dx + dz * dz)
	local F = facing(cx, cz, dx / L, dz / L) -- front (-Z): toward the road, the steps and the door
	local TOP = 4
	local stone = props(COL.stone, M.Cobblestone, "Plinth")
	local iron = props(COL.iron, M.Metal, "Iron")
	-- a frame at radius r, bearing phi (from -Z toward +X), height y; its -Z points outward
	local function at(r: number, phi: number, y: number): CFrame
		return F * CFrame.new(r * math.sin(phi), y, -r * math.cos(phi)) * CFrame.Angles(0, -phi, 0)
	end

	-- plinth (radius 14, top 4), 1 under the lowest ground round its rim
	local lo = height(cx, cz)
	for k = 0, 11 do
		local p = at(14, k * math.pi / 6, 0).Position
		lo = math.min(lo, height(p.X, p.Z))
	end
	column(m, F, 0, 0, lo - 1, TOP, 28, stone)
	-- 3 steps up from the beach toward the road
	local sLo = groundRange(F * CFrame.new(0, 0, -15.6), 2.3, 2.1)
	for k = 1, 3 do
		local inner, outer = 13.5 - 0.1 * k, 14 + 1.2 * (4 - k)
		local stepTop = sLo + (TOP - sLo) * k / 4
		local bottom = sLo - 0.5 - 0.1 * k
		if stepTop > bottom + 0.3 then
			Geometry.part(m, Vector3.new(4 + 0.2 * (3 - k), stepTop - bottom, outer - inner), F * CFrame.new(0, (stepTop + bottom) / 2, -(inner + outer) / 2), props(COL.stoneDark, M.Cobblestone, "Step"))
		end
	end
	-- parapet: 12 pillars and 11 wall segments (the gap faces the steps). Each segment ends 0.4
	-- inside the pillars at its ends, so neighbouring segments never overlap.
	for j = 0, 11 do
		Geometry.part(m, Vector3.new(1.2, 1.6, 1.2), at(13.2, math.rad(15 + 30 * j), 4.4), stone)
	end
	for j = 1, 11 do
		Geometry.part(m, Vector3.new(2 * 13.2 * math.sin(math.rad(15)) - 0.8, 1.2, 0.7), at(13.2 * math.cos(math.rad(15)), math.rad(30 * j), 4.4), stone)
	end

	-- tower: 6 bands, white and red, tapering from 12 to 9 across, up to y 52
	for k = 0, 5 do
		column(m, F, 0, 0, TOP + 8 * k - 0.4, TOP + 8 * (k + 1), 12 - 0.6 * k, props(if k % 2 == 0 then COL.white else COL.red, M.SmoothPlastic, "TowerBand"))
	end
	Geometry.part(m, Vector3.new(2.6, 4.4, 0.6), F * CFrame.new(0, TOP + 2.2, -5.85), props(COL.timberDark, M.WoodPlanks, "Door"))
	for _, w in { { 1, 14, 0 }, { 2, 23, math.pi * 0.6 }, { 4, 39, math.pi * 1.3 } } do
		local r = (12 - 0.6 * w[1]) / 2
		local win = Geometry.part(m, Vector3.new(1.2, 1.8, 0.4), at(r - 0.05, w[3], w[2]), neon(COL.window, "Window"))
		tag(win, "NightNeon")
	end

	-- gallery and its octagonal rail
	column(m, F, 0, 0, 51.8, 53.2, 15, iron)
	local R8 = 7.1
	for j = 0, 7 do
		local phi = j * math.pi / 4
		Geometry.part(m, Vector3.new(0.4, 1.5, 0.4), at(R8, phi, 53.9), iron)
		Geometry.part(m, Vector3.new(2 * R8 * math.sin(math.pi / 8) - 0.2, 0.25, 0.25), at(R8 * math.cos(math.pi / 8), phi + math.pi / 8, 54.4), iron)
	end
	-- lantern room: base ring, 8 glass panes, 8 mullions (0.1 into the base and the roof drum)
	column(m, F, 0, 0, 53.0, 54.0, 8, props(COL.red, M.SmoothPlastic, "LanternBase"))
	local glass: PartProps = { Color = COL.glass, Material = M.Glass, Transparency = 0.45, Name = "LanternGlass", CastShadow = false }
	local A = 3.6 -- the octagon's apothem
	for j = 0, 7 do
		local phi = j * math.pi / 4
		Geometry.part(m, Vector3.new(2 * A * math.tan(math.pi / 8) - 0.1, 5.2, 0.2), at(A, phi, 56.6), glass)
		Geometry.part(m, Vector3.new(0.3, 5.4, 0.3), at(A / math.cos(math.pi / 8), phi + math.pi / 8, 56.6), iron)
	end
	-- roof: stepped drums, a ball and a spike (to about 65)
	local roof = props(COL.red, M.SmoothPlastic, "LanternRoof")
	column(m, F, 0, 0, 59.2, 60.0, 8.6, roof)
	column(m, F, 0, 0, 59.9, 61.4, 6.4, roof)
	column(m, F, 0, 0, 61.3, 62.6, 4, roof)
	column(m, F, 0, 0, 62.5, 63.6, 2, iron)
	Geometry.ball(m, 1.4, F * CFrame.new(0, 64.0, 0), iron)
	column(m, F, 0, 0, 64.4, 65.6, 0.3, iron)
	-- the lamp: a pedestal and the lens the client turns, a SpotLight out of each face
	column(m, F, 0, 0, 54.0, 55.3, 1.2, iron)
	local lens = Geometry.part(m, Vector3.new(2.2, 2.4, 1.0), F * CFrame.new(0, 56.5, 0), {
		Color = COL.lamp,
		Material = M.Neon,
		Name = "Lens",
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
	})
	lens:SetAttribute("Rpm", 4)
	tag(lens, "IslandBeam")
	tag(lens, "NightNeon")
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		nightLight("SpotLight", lens, { Face = face, Range = 60, Angle = 28, Brightness = 5, Color = COL.lamp })
	end

	-- keeper's hut on the plinth behind the tower (radially 6.7..11.7, inside the parapet)
	local H = at(9.2, math.rad(135), 0)
	Geometry.part(m, Vector3.new(7.5, 4.6, 5), H * CFrame.new(0, TOP - 0.2 + 2.3, 0), props(COL.white, M.SmoothPlastic, "Hut"))
	gable(m, H * CFrame.new(0, TOP + 4.4, 0) * QUARTER, 5.6, 4.1, 2.4, props(COL.red, M.SmoothPlastic, "HutRoof"), props(COL.iron, M.SmoothPlastic, "HutRidge"))
	Geometry.part(m, Vector3.new(1.6, 3.0, 0.3), H * CFrame.new(0, TOP + 1.5, -2.6), props(COL.timberDark, M.WoodPlanks, "HutDoor"))
	for _, side in { -1, 1 } do
		local win = Geometry.part(m, Vector3.new(0.3, 1.2, 1.4), H * CFrame.new(side * 3.8, TOP + 2.6, 0), neon(COL.window, "HutWindow"))
		tag(win, "NightNeon")
	end

	-- name board on the beach beside the steps, facing the road
	local bf = F * CFrame.new(-10, 0, -19)
	local _, bhi = groundRange(bf, 7, 0.4)
	postSign(m, bf, 14, 3, bhi + 6.5, poi.name, false, 0.8, props(COL.timberDark, M.Wood, "BoardPost"))
end

-- ---------------------------------------------------------------------------------------------
-- Gull Rock: three timber posts with a seabird on each
-- ---------------------------------------------------------------------------------------------
-- a seabird standing at `frame` (its feet), facing -Z (6 parts)
local function gull(m: Model, frame: CFrame)
	local body = props(COL.gull, M.SmoothPlastic, "Gull")
	local wing = props(COL.gullWing, M.SmoothPlastic, "GullWing")
	Geometry.part(m, Vector3.new(1.4, 1.3, 2.6), frame * CFrame.new(0, 0.55, 0.1), body)
	Geometry.ball(m, 1.2, frame * CFrame.new(0, 1.45, -1.2), body)
	Geometry.wedge(m, Vector3.new(0.35, 0.35, 0.9), frame * CFrame.new(0, 1.35, -2.1), props(COL.beak, M.SmoothPlastic, "GullBeak"))
	for _, side in { -1, 1 } do
		Geometry.part(m, Vector3.new(0.2, 0.9, 2.3), frame * CFrame.new(side * 0.78, 0.75, 0.35) * CFrame.Angles(0, 0, side * math.rad(-8)), wing)
	end
	Geometry.wedge(m, Vector3.new(1.0, 0.5, 1.2), frame * CFrame.new(0, 0.65, 1.9) * HALF_TURN, wing)
end

local function gullRock(m: Model, poi: Island.POI)
	local post = props(COL.timberDark, M.Wood, "GullPost")
	for i, a in { 20, 140, 260 } do
		local r = 6 + 2 * i
		local x = poi.x + r * math.cos(math.rad(a))
		local z = poi.z + r * math.sin(math.rad(a))
		local F = CFrame.new(x, 0, z)
		local lo, hi = groundRange(F, 0.5, 0.5)
		local topY = hi + 3.5 + 0.8 * i
		column(m, F, 0, 0, lo - 1, topY, 1.0, post)
		gull(m, CFrame.new(x, topY - 0.1, z) * CFrame.Angles(0, math.rad(a + 70 * i), 0))
	end
end

-- ---------------------------------------------------------------------------------------------
-- Silhouettes
-- ---------------------------------------------------------------------------------------------
local CELL = 256
type Massif = { name: string, x: number, z: number, nx: number, nz: number, kind: string }
local MASSIFS: { Massif } = {
	{ name = "Frostcrown", x = -4700, z = 1914, nx = 8, nz = 8, kind = "alpine" },
	{ name = "Emberhold", x = -1160, z = -5410, nx = 6, nz = 6, kind = "volcano" },
	{ name = "Stormhorn", x = 2776, z = 2868, nx = 8, nz = 4, kind = "alpine" },
	{ name = "Anvil", x = 2560, z = 530, nx = 6, nz = 4, kind = "mesa" },
}
local SIL = { -- the terrain's own material tints (Terrain.MATERIAL_COLORS)
	snow = rgb(242, 246, 255),
	slate = rgb(102, 108, 120),
	rock = rgb(126, 128, 138),
	grass = rgb(Island.MaterialColors.Grass[1], Island.MaterialColors.Grass[2], Island.MaterialColors.Grass[3]), -- snow at Christmas (Config/Season)
	basalt = rgb(56, 52, 58),
	sandstone = rgb(212, 146, 96),
}
-- the sheet is checked at the spec's 16 sub-triangle centroids and, because mesa cliffs and
-- ravines can rise between those, at every point of a triangle cut SIL_SUB ways per side
-- (vertices and edges included), barycentric (u, v)
local SIL_SUB = 12
local CENTROIDS: { { number } } = {}
for a = 0, 3 do
	for b = 0, 3 - a do
		table.insert(CENTROIDS, { (a + 1 / 3) / 4, (b + 1 / 3) / 4 })
	end
end
for a = 0, 2 do
	for b = 0, 2 - a do
		table.insert(CENTROIDS, { (a + 2 / 3) / 4, (b + 2 / 3) / 4 })
	end
end
-- grid point (a, b) -> its CENTROIDS index; NEIGH[k]: the grid neighbours of point k. The sheet is
-- linear, so holding every grid point under the lowest ground at it and its neighbours holds each
-- whole sub-triangle under the lowest ground at its corners (a cliff between samples cannot poke
-- through; only a pit narrower than a sub-triangle could)
local GRID_ID: { [number]: number } = {}
for a = 0, SIL_SUB do
	for b = 0, SIL_SUB - a do
		table.insert(CENTROIDS, { a / SIL_SUB, b / SIL_SUB })
		GRID_ID[a * 100 + b] = #CENTROIDS
	end
end
local NEIGH: { [number]: { number } } = {}
for a = 0, SIL_SUB do
	for b = 0, SIL_SUB - a do
		local list = {}
		for _, o in { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, -1 }, { -1, 1 } } do
			local na, nb = a + o[1], b + o[2]
			if na >= 0 and nb >= 0 and na + nb <= SIL_SUB then
				table.insert(list, GRID_ID[na * 100 + nb])
			end
		end
		NEIGH[GRID_ID[a * 100 + b]] = list
	end
end
-- the vertex rule's samples within 32: the vertex, 8 at radius 16, 8 at radius 32
local RING: { { number } } = { { 0, 0 } }
for k = 0, 7 do
	local a = k * math.pi / 4
	table.insert(RING, { 16 * math.cos(a + math.pi / 8), 16 * math.sin(a + math.pi / 8) })
	table.insert(RING, { 32 * math.cos(a), 32 * math.sin(a) })
end

type Tri = { i: { number }, g: { number }, gmax: number, gavg: number }

local function silhouette(parent: Instance, spec: Massif): number
	local m = model(spec.name)
	local nx, nz = spec.nx, spec.nz
	local function vid(i: number, j: number): number
		return j * (nx + 1) + i + 1
	end
	local vx: { number }, vz: { number }, vy: { number } = {}, {}, {}
	for j = 0, nz do
		for i = 0, nx do
			local x, z = spec.x + CELL * i, spec.z + CELL * j
			local low = math.huge
			for _, o in RING do
				low = math.min(low, height(x + o[1], z + o[2]))
			end
			local id = vid(i, j)
			vx[id], vz[id], vy[id] = x, z, low - 12
			step()
		end
	end
	-- two triangles per cell, split along the diagonal nearer the ground at the cell centre
	local tris: { Tri } = {}
	for j = 0, nz - 1 do
		for i = 0, nx - 1 do
			local a, b, c, d = vid(i, j), vid(i + 1, j), vid(i + 1, j + 1), vid(i, j + 1)
			local gc = height(spec.x + CELL * (i + 0.5), spec.z + CELL * (j + 0.5)) - 12
			local list = if math.abs((vy[a] + vy[c]) / 2 - gc) <= math.abs((vy[b] + vy[d]) / 2 - gc)
				then { { a, b, c }, { a, c, d } }
				else { { a, b, d }, { b, c, d } }
			for _, t in list do
				local g: { number } = {}
				local gmax, gsum = -math.huge, 0
				for k, w in CENTROIDS do
					local u, v = w[1], w[2]
					local h = height(vx[t[1]] * (1 - u - v) + vx[t[2]] * u + vx[t[3]] * v, vz[t[1]] * (1 - u - v) + vz[t[2]] * u + vz[t[3]] * v)
					g[k] = h
					gmax = math.max(gmax, h)
					gsum += h
				end
				-- the ground the sheet must clear at each point: the lowest of it and its neighbours
				local lim: { number } = table.clone(g)
				for k, list in NEIGH do
					for _, n in list do
						lim[k] = math.min(lim[k], g[n])
					end
				end
				table.insert(tris, { i = t, g = lim, gmax = gmax, gavg = gsum / #CENTROIDS })
				step()
			end
		end
	end
	-- lower vertices until every triangle is at least 2 under the ground at all its points
	for _ = 1, 40 do
		local moved = false
		for _, t in tris do
			local excess = 0
			for k, w in CENTROIDS do
				local u, v = w[1], w[2]
				local y = vy[t.i[1]] * (1 - u - v) + vy[t.i[2]] * u + vy[t.i[3]] * v
				excess = math.max(excess, y - (t.g[k] - 2))
			end
			if excess > 0 then
				for _, id in t.i do
					vy[id] -= excess + 0.01
				end
				moved = true
			end
		end
		if not moved then
			break
		end
	end
	-- the sheet, tinted like the terrain under it
	local count = 0
	for _, t in tris do
		if t.gmax < 24 then
			continue -- near sea level: nothing to see from afar
		end
		local color
		if spec.kind == "volcano" then
			color = SIL.basalt
		elseif t.gavg > 720 then
			color = SIL.snow
		elseif spec.kind == "mesa" and t.gavg > 150 then
			color = SIL.sandstone
		elseif t.gavg > 540 then
			color = SIL.slate
		elseif t.gavg > 300 then
			color = SIL.rock
		else
			color = SIL.grass
		end
		local p: PartProps = {
			Color = color,
			Material = M.SmoothPlastic,
			Name = "Silhouette",
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
		}
		local w1, w2 = Geometry.triangle(
			m,
			Vector3.new(vx[t.i[1]], vy[t.i[1]], vz[t.i[1]]),
			Vector3.new(vx[t.i[2]], vy[t.i[2]], vz[t.i[2]]),
			Vector3.new(vx[t.i[3]], vy[t.i[3]], vz[t.i[3]]),
			2,
			p
		)
		for _, w in { w1, w2 } do
			if w then
				tag(w, "IslandSilhouette")
				count += 1
			end
		end
		step()
	end
	m.Parent = parent
	return count
end

-- ---------------------------------------------------------------------------------------------
-- Dressing: plan trees, shrubs and rocks, thin against the budgets, build cell by cell
-- ---------------------------------------------------------------------------------------------
local GRID = 96
local SPAN = 7000
local BROADLEAF, CONIFER, SHRUB, ROCK = 1, 2, 3, 4
local LEAF = { rgb(64, 138, 54), rgb(82, 154, 62), rgb(50, 120, 50), rgb(96, 166, 70) }
local AUTUMN = { rgb(222, 134, 50), rgb(232, 186, 64) }
local NEEDLE = { rgb(36, 96, 60), rgb(46, 110, 66), rgb(30, 84, 54) }
local BARK = { rgb(112, 78, 50), rgb(96, 66, 44) }
local SHRUBS = { rgb(78, 146, 60), rgb(64, 130, 56), rgb(98, 160, 70) }
type RockLook = { color: Color3, material: Enum.Material }
local ROCK_LOOK: { [string]: RockLook } = {
	Rock = { color = rgb(116, 116, 122), material = M.Slate },
	Slate = { color = rgb(136, 134, 130), material = M.Rock },
	Basalt = { color = rgb(72, 66, 70), material = M.Basalt },
}

type Item = {
	kind: number,
	x: number,
	z: number,
	parts: number,
	pri: number,
	y0: number, -- trunk bottom (trees) or ball centre (shrubs)
	trunkD: number,
	canopy: { { number } }, -- balls {dx, y, dz, d} or discs {0, y, 0, d, h}; y over the lowest corner
	leaf: Color3,
	bark: Color3,
	blocks: { CFrame }, -- rocks
	sizes: { Vector3 },
	rock: string,
}

local function newItem(kind: number, x: number, z: number, pri: number): Item
	return {
		kind = kind,
		x = x,
		z = z,
		parts = 0,
		pri = pri,
		y0 = 0,
		trunkD = 0,
		canopy = {},
		leaf = LEAF[1],
		bark = BARK[1],
		blocks = {},
		sizes = {},
		rock = "Rock",
	}
end

-- the terrain material at (x, z) as the terrain writer picks it (slope from the neighbours at
-- +-4), and the ground gradient
local function materialOf(x: number, z: number, h: number, zone: number, d: number): (string, number, number)
	local gx = (height(x + 4, z) - height(x - 4, z)) / 8
	local gz = (height(x, z + 4) - height(x, z - 4)) / 8
	local slope = math.deg(math.atan(math.sqrt(gx * gx + gz * gz)))
	return IslandShape.material(zone, h, slope, x, z, d), gx, gz
end

-- the lowest ground at the 4 corners of a square footprint of side s
local function cornerLow(x: number, z: number, s: number): number
	local r = s / 2
	return math.min(height(x - r, z - r), height(x + r, z - r), height(x + r, z + r), height(x - r, z + r))
end

-- the highest ground under a canopy of radius r (8 rim points and the centre)
local function canopyGround(x: number, z: number, r: number): number
	local hi = height(x, z)
	for k = 0, 7 do
		local a = k * math.pi / 4
		hi = math.max(hi, height(x + r * math.cos(a), z + r * math.sin(a)))
	end
	return hi
end

type Spot = { x: number, z: number, r: number }

local ROAD_FAVOUR = 400 -- trees nearer a road than this win the thinning more often

local function planTree(rng: Random, x: number, z: number, forest: boolean, items: { Item }, taken: { Spot })
	-- every draw first, so the sequence never depends on what the ground says
	local roll, pri = rng:NextNumber(), rng:NextNumber()
	local s1, s2, s3, s4 = rng:NextNumber(), rng:NextNumber(), rng:NextNumber(), rng:NextNumber()
	local s5, s6, s7 = rng:NextNumber(), rng:NextNumber(), rng:NextNumber()
	if inKeepOut(x, z, 14) then
		return
	end
	local h, zone, d = IslandShape.sample(x, z)
	if h <= 6 or (zone ~= Z.Land and zone ~= Z.Headland) then
		return
	end
	local mat, gx, gz = materialOf(x, z, h, zone, d)
	if mat ~= "Grass" and mat ~= "LeafyGrass" then
		return
	end
	if math.deg(math.atan(math.sqrt(gx * gx + gz * gz))) >= 30 then
		return
	end
	local kind
	if not forest and roll < 0.38 then
		kind = SHRUB
	elseif h > 330 or (forest and roll < 0.42) or (h > 200 and roll < 0.6) then
		kind = CONIFER
	else
		kind = BROADLEAF
	end
	local it = newItem(kind, x, z, pri)
	local reach
	if kind == SHRUB then
		local dd = 3.6 + 2.2 * s1
		it.canopy = { { 0, 0, 0, dd } }
		it.leaf = SHRUBS[1 + math.floor(s2 * #SHRUBS)]
		it.parts = 1
		reach = dd / 2
	elseif kind == CONIFER then
		-- three stacked discs, each narrower; tall ones stretch (s6)
		local d1 = 10 + 4 * s1
		local k = 1 + 0.35 * s6
		local tv = (3.4 + 2 * s2) * k
		it.trunkD = 1.5 + 0.6 * s3
		it.canopy = { { 0, tv, 0, d1, 5.2 * k }, { 0, tv + 4.4 * k, 0, d1 * 0.72, 4.6 * k }, { 0, tv + 8.2 * k, 0, d1 * 0.44, 4.0 * k } }
		it.leaf = NEEDLE[1 + math.floor(s4 * #NEEDLE)]
		it.bark = BARK[1 + math.floor(s5 * #BARK)]
		it.parts = 4
		reach = d1 / 2
	else
		local D = 11 + 5 * s1
		local th = 7.5 + 4 * s2
		it.trunkD = 1.8 + 0.8 * s3
		local a = 2 * math.pi * s4
		local o2 = D * 0.36
		local balls = { { 0, th + D * 0.3, 0, D }, { o2 * math.cos(a), th + D * 0.22, o2 * math.sin(a), D * (0.6 + 0.15 * s5) } }
		if s6 < 0.45 then
			local b = a + 1.9 + s6 * 1.8
			table.insert(balls, { o2 * 0.9 * math.cos(b), th + D * 0.42, o2 * 0.9 * math.sin(b), D * (0.55 + 0.15 * s5) })
		end
		it.canopy = balls
		it.leaf = if s7 < 0.1 then AUTUMN[1 + math.floor(s7 * 10 * #AUTUMN)] else LEAF[1 + math.floor(s7 * #LEAF)]
		it.bark = BARK[1 + math.floor(s5 * #BARK)]
		it.parts = 1 + #balls
		reach = 0
		for _, ball in balls do
			reach = math.max(reach, math.sqrt(ball[1] * ball[1] + ball[3] * ball[3]) + ball[4] / 2)
		end
	end
	-- spacing inside the grove
	for _, q in taken do
		local dx, dz = q.x - x, q.z - z
		if dx * dx + dz * dz < ((q.r + reach) * 0.75) ^ 2 then
			return
		end
	end
	if not roadClear(x, z, 12 + reach + 2) then
		return
	end
	-- trees a driver can see win the thinning more often
	local _, _, rd = RoadPath.nearest(x, z, ROAD_FAVOUR) -- math.huge beyond reach
	it.pri = pri * (0.55 + 0.45 * math.min(rd, ROAD_FAVOUR) / ROAD_FAVOUR)
	-- grounding: the trunk (or the shrub's ball) 0.5 into the ground at its lowest corner
	if kind == SHRUB then
		local dd = it.canopy[1][4]
		it.y0 = cornerLow(x, z, dd * 0.8) + dd * 0.2 - 0.5 -- ball centre
	else
		local base = cornerLow(x, z, it.trunkD) - 0.5
		it.y0 = base
		-- the canopy clears the ground under it (the uphill side) by 0.5
		local low = math.huge
		for _, b in it.canopy do
			low = math.min(low, if #b == 5 then b[2] else b[2] - b[4] / 2)
		end
		if base + 0.5 + low < canopyGround(x, z, reach) + 0.5 then
			return
		end
	end
	table.insert(taken, { x = x, z = z, r = reach })
	table.insert(items, it)
end

local TILT_MAX = math.rad(25)

local function planRock(rng: Random, x: number, z: number, mat: string, gx: number, gz: number, items: { Item })
	local pri = rng:NextNumber()
	local big = 4 + 4.5 * rng:NextNumber()
	local count = rng:NextInteger(1, 3)
	local draws: { { number } } = {}
	for k = 1, count do
		local q: { number } = {}
		for j = 1, 9 do
			q[j] = rng:NextNumber()
		end
		draws[k] = q
	end
	if inKeepOut(x, z, 12) then
		return
	end
	-- sizes and offsets first: the whole cluster (each block's reach from the cluster centre)
	-- stays more than 12 outside every road corridor
	local sizes: { Vector3 }, offs: { { number } } = {}, {}
	local reach = 0
	for k = 1, count do
		local q = draws[k]
		local s = if k == 1 then big else big * (0.35 + 0.25 * q[1])
		local size = Vector3.new(s * (0.8 + 0.4 * q[2]), s * (0.55 + 0.3 * q[3]), s * (0.8 + 0.35 * q[4]))
		local ox, oz = 0, 0
		if k > 1 then
			local a = 2 * math.pi * q[5]
			local r = big * (0.55 + 0.25 * q[6])
			ox, oz = r * math.cos(a), r * math.sin(a)
		end
		sizes[k], offs[k] = size, { ox, oz }
		reach = math.max(reach, math.sqrt(ox * ox + oz * oz) + size.Magnitude / 2)
	end
	if not roadClear(x, z, 12 + reach + 0.5) then
		return
	end
	-- the ground plane's normal, tilted at most 25 degrees
	local n = Vector3.new(-gx, 1, -gz).Unit
	if n.Y < math.cos(TILT_MAX) then
		local hor = Vector3.new(n.X, 0, n.Z).Unit
		n = hor * math.sin(TILT_MAX) + Vector3.new(0, math.cos(TILT_MAX), 0)
	end
	local it = newItem(ROCK, x, z, pri)
	it.rock = mat
	for k = 1, count do
		local q, size = draws[k], sizes[k]
		local yaw = 2 * math.pi * q[7]
		local right = Vector3.new(math.cos(yaw), 0, math.sin(yaw)):Cross(n).Unit
		-- each block of a cluster leans its own few degrees, so no two share a face plane
		local rot = CFrame.fromMatrix(Vector3.zero, right, n, right:Cross(n)) * CFrame.Angles((q[8] - 0.5) * 0.24, 0, (q[9] - 0.5) * 0.24)
		-- sink it so the point of its bottom face with the least cover (corners, edge midpoints
		-- and the centre) is 0.5 under the ground
		local px, pz = x + offs[k][1], z + offs[k][2]
		local cover = math.huge
		for _, cu in { -1, 0, 1 } do
			for _, cv in { -1, 0, 1 } do
				local off = rot * Vector3.new(cu * size.X / 2, -size.Y / 2, cv * size.Z / 2)
				cover = math.min(cover, height(px + off.X, pz + off.Z) - off.Y)
			end
		end
		local cf = CFrame.new(px, cover - 0.5, pz) * rot
		-- on a crest the sink can bury a block: keep it only if a top corner shows 0.8 or more
		local shows = -math.huge
		for _, c in CORNERS do
			if c[1] ~= 0 then
				local p = cf * Vector3.new(c[1] * size.X / 2, size.Y / 2, c[2] * size.Z / 2)
				shows = math.max(shows, p.Y - height(p.X, p.Z))
			end
		end
		if shows >= 0.8 then
			table.insert(it.blocks, cf)
			table.insert(it.sizes, size)
		elseif k == 1 then
			return -- the main block buried: no cluster here
		end
	end
	it.parts = #it.blocks
	table.insert(items, it)
end

local ROCK_CHANCE = 0.85 -- of the grid cells on Rock, Slate or Basalt
local ROCK_SHARE = 1150 -- dressing parts kept for boulders (thinned first), the rest for trees

local function planDressing(): { Item }
	local rng = Random.new(Island.SEED)
	local items: { Item } = {}
	for gz = -SPAN, SPAN, GRID do
		for gx = -SPAN, SPAN, GRID do
			step()
			local x = gx + (rng:NextNumber() - 0.5) * 0.8 * GRID
			local z = gz + (rng:NextNumber() - 0.5) * 0.8 * GRID
			local roll = rng:NextNumber()
			if inKeepOut(x, z, 0) or IslandShape.landSD(x, z) < 10 then
				continue
			end
			local h, zone, d = IslandShape.sample(x, z)
			if h <= 6 or not (zone == Z.Land or zone == Z.Headland or zone == Z.Volcano or zone == Z.Crater) then
				continue
			end
			local mat, sgx, sgz = materialOf(x, z, h, zone, d)
			if mat == "Grass" or mat == "LeafyGrass" then
				-- groves on LeafyGrass where the forest noise is above its level, denser the higher it
				-- is (LeafyGrass meadows and crop fields get lone trees, as Grass does)
				local f = math.noise(x / FOREST_SCALE, z / FOREST_SCALE, SEED_K + 90) * NOISE_K
				local forest = mat == "LeafyGrass" and f > FOREST_LEVEL
				local p = if forest then 0.3 + math.clamp(f - FOREST_LEVEL, 0, 0.3) * 1.2 else 0.05
				if roll < p then
					local n = if forest then rng:NextInteger(3, 8) else rng:NextInteger(1, 3)
					local R = 12 + 5 * n
					local taken: { Spot } = {}
					for _ = 1, n + 2 do
						local a = rng:NextNumber() * 2 * math.pi
						local r = R * math.sqrt(rng:NextNumber())
						planTree(rng, x + r * math.cos(a), z + r * math.sin(a), forest, items, taken)
					end
				end
			elseif mat == "Rock" or mat == "Slate" or mat == "Basalt" then
				if roll < ROCK_CHANCE then
					planRock(rng, x, z, mat, sgx, sgz, items)
				end
				-- a second boulder spot in the cell, on its own ground
				local x2 = x + (rng:NextNumber() - 0.5) * 0.6 * GRID
				local z2 = z + (rng:NextNumber() - 0.5) * 0.6 * GRID
				local roll2 = rng:NextNumber()
				if roll2 < ROCK_CHANCE and not inKeepOut(x2, z2, 0) then
					local h2, zone2, d2 = IslandShape.sample(x2, z2)
					local mat2, gx2, gz2 = materialOf(x2, z2, h2, zone2, d2)
					if h2 > 6 and (mat2 == "Rock" or mat2 == "Slate" or mat2 == "Basalt") then
						planRock(rng, x2, z2, mat2, gx2, gz2, items)
					end
				end
			end
		end
	end
	return items
end

-- thin the plan, in priority order, against a total and every lattice circle's budget (the
-- counts carry across calls, so boulders and trees share the circles)
local CAP_STEP = 128
local CAP_R = 1115 -- 1024 + half the lattice cell's diagonal: each 1024 circle lies inside one
local function thin(items: { Item }, total: number, perCircle: number, counts: { [number]: number }, out: { Item }): number
	table.sort(items, function(a, b)
		return a.pri < b.pri
	end)
	local used = 0
	for n, it in items do
		if used + it.parts <= total then
			local keys: { number } = {}
			local fits = true
			for i = math.ceil((it.x - CAP_R) / CAP_STEP), math.floor((it.x + CAP_R) / CAP_STEP) do
				local dx = i * CAP_STEP - it.x
				local span = math.sqrt(math.max(CAP_R * CAP_R - dx * dx, 0))
				for j = math.ceil((it.z - span) / CAP_STEP), math.floor((it.z + span) / CAP_STEP) do
					local k = (i + 200) * 400 + (j + 200)
					if (counts[k] or 0) + it.parts > perCircle then
						fits = false
						break
					end
					table.insert(keys, k)
				end
				if not fits then
					break
				end
			end
			if fits then
				for _, k in keys do
					counts[k] = (counts[k] or 0) + it.parts
				end
				used += it.parts
				table.insert(out, it)
			end
		end
		if n % 32 == 0 then
			step()
		end
	end
	return used
end

local function buildItem(m: Model, it: Item)
	local x, z = it.x, it.z
	if it.kind == ROCK then
		local look = ROCK_LOOK[it.rock] or ROCK_LOOK.Rock
		local p: PartProps = { Color = look.color, Material = look.material, Name = "Rock", CollisionGroup = "FootBarrier", CanTouch = false }
		for k, cf in it.blocks do
			Geometry.part(m, it.sizes[k], cf, p)
		end
		return
	end
	if it.kind == SHRUB then
		-- breakable: a car knocks it flat (it is a ghost, so the car never stops on it)
		Breakable.part(Geometry.ball(m, it.canopy[1][4], CFrame.new(x, it.y0, z), ghost(it.leaf, M.SmoothPlastic, "Shrub")), "Bush")
		return
	end
	local y0 = it.y0
	local ground = y0 + 0.5
	local leaf = ghost(it.leaf, M.SmoothPlastic, "Leaves")
	local bark = props(it.bark, M.Wood, "Trunk")
	if it.kind == CONIFER then
		local topTier = it.canopy[#it.canopy]
		column(m, CFrame.identity, x, z, y0, ground + topTier[2] + topTier[5] - 0.6, it.trunkD, bark)
		for _, t in it.canopy do
			column(m, CFrame.identity, x, z, ground + t[2], ground + t[2] + t[5], t[4], leaf)
		end
	else
		column(m, CFrame.identity, x, z, y0, ground + it.canopy[1][2], it.trunkD, bark)
		for _, b in it.canopy do
			Geometry.ball(m, b[4], CFrame.new(x + b[1], ground + b[2], z + b[3]), leaf)
		end
	end
end

local function buildDressing(root: Model): (number, number, number)
	local plan = planDressing()
	local planned = 0
	for _, it in plan do
		planned += it.parts
	end
	local rocks: { Item }, trees: { Item } = {}, {}
	for _, it in plan do
		table.insert(if it.kind == ROCK then rocks else trees, it)
	end
	local counts: { [number]: number } = {}
	local chosen: { Item } = {}
	local B = Island.Budget
	local rockParts = thin(rocks, math.min(ROCK_SHARE, B.dressingParts), B.dressingPerCircle, counts, chosen)
	thin(trees, B.dressingParts - rockParts, B.dressingPerCircle, counts, chosen)
	-- cells of 256, nearest the hub first
	local cells: { [number]: { Item } } = {}
	local order: { number } = {}
	for _, it in chosen do
		local k = (math.floor(it.x / CELL) + 64) * 128 + (math.floor(it.z / CELL) + 64)
		local list = cells[k]
		if not list then
			list = {}
			cells[k] = list
			table.insert(order, k)
		end
		table.insert(list, it)
	end
	local function dist2(k: number): number
		local x, z = (k // 128 - 64 + 0.5) * CELL, (k % 128 - 64 + 0.5) * CELL
		return x * x + z * z
	end
	table.sort(order, function(a, b)
		return dist2(a) < dist2(b)
	end)
	local parts = 0
	for _, k in order do
		local cell = model(("Cell_%d_%d"):format(k // 128 - 64, k % 128 - 64), Enum.ModelStreamingMode.Atomic)
		for _, it in cells[k] do
			buildItem(cell, it)
			parts += it.parts
			step()
		end
		cell.Parent = root
	end
	local nRocks = 0
	for _, it in chosen do
		if it.kind == ROCK then
			nRocks += 1
		end
	end
	root:SetAttribute("Rocks", nRocks)
	root:SetAttribute("RockParts", rockParts)
	root:SetAttribute("Trees", #chosen - nRocks)
	return parts, #chosen, planned
end

-- ---------------------------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------------------------
type Job = { name: string, x: number, z: number, atomic: boolean, run: (Model) -> () }

function Landmarks.build(parent: Instance, silhouettes: Instance, sliceMs: number): Model
	sliceBudget = math.max(sliceMs or 0, 0) / 1000
	sliceStart = os.clock()
	if not IslandShape.ready() then
		IslandShape.init(step)
	end
	buildKeepOuts()
	local failed: { string } = {}

	local root = model("Landmarks")
	root.Parent = parent

	-- 1. Persistent silhouettes and the plume vent
	local silParts = 0
	for _, spec in MASSIFS do
		local ok, res = xpcall(silhouette, debug.traceback, silhouettes, spec)
		if ok then
			silParts += res
		else
			table.insert(failed, spec.name .. "Silhouette")
			warn(("[Landmarks] silhouette %s failed:\n%s"):format(spec.name, tostring(res)))
		end
	end
	local okPlume, errPlume = xpcall(plumeVent, debug.traceback, silhouettes)
	if not okPlume then
		table.insert(failed, "PlumeVent")
		warn("[Landmarks] plume vent failed:\n" .. tostring(errPlume))
	end
	root:SetAttribute("SilhouetteParts", silParts)

	-- 2. points of interest, nearest the hub first
	local jobs: { Job } = {}
	for _, poi in Island.POIs do
		local name, atomic, run = poi.id, true, nil :: ((Model) -> ())?
		if poi.id == "FrostcrownLookout" then
			run = frostcrownLookout
		elseif poi.id == "HarebellPassSign" then
			run = function(m: Model)
				harebellSign(m, poi)
			end
		elseif poi.id == "DriftwoodPier" then
			run = driftwoodPier
		elseif poi.id == "LavaPlume" then
			name, run = "LavaGlow", lavaGlow
		elseif poi.id == "AnvilBrink" then
			run = anvilBrink
		elseif poi.id == "WindFarm" then
			atomic = false -- a container: each turbine is its own Atomic model
			run = function(m: Model)
				windFarm(m, failed)
			end
		elseif poi.id == "BeaconLighthouse" then
			run = function(m: Model)
				lighthouse(m, poi)
			end
		elseif poi.id == "GullRock" then
			run = function(m: Model)
				gullRock(m, poi)
			end
		elseif poi.id == "BrightwaterStraight" then
			run = function(m: Model)
				brightwaterSign(m, poi)
			end
		end
		if run then
			table.insert(jobs, { name = name, x = poi.x, z = poi.z, atomic = atomic, run = run })
		else
			warn("[Landmarks] no builder for " .. poi.id)
		end
	end
	table.sort(jobs, function(a, b)
		return a.x * a.x + a.z * a.z < b.x * b.x + b.z * b.z
	end)
	for _, job in jobs do
		local m = model(job.name, if job.atomic then Enum.ModelStreamingMode.Atomic else nil)
		local ok, err = xpcall(job.run, debug.traceback, m)
		if ok then
			m.Parent = root
		else
			table.insert(failed, job.name)
			warn(("[Landmarks] %s failed:\n%s"):format(job.name, tostring(err)))
			m:Destroy()
		end
		step()
	end

	-- 3. dressing
	local dressing = model("Dressing")
	dressing.Parent = root
	local okD, parts, items, planned = xpcall(buildDressing, debug.traceback, dressing)
	if okD then
		dressing:SetAttribute("Parts", parts)
		dressing:SetAttribute("Items", items)
		dressing:SetAttribute("PlannedParts", planned)
	else
		table.insert(failed, "Dressing")
		warn("[Landmarks] dressing failed:\n" .. tostring(parts))
	end
	if #failed > 0 then
		root:SetAttribute("Failed", table.concat(failed, ", "))
	end
	return root
end

return Landmarks
