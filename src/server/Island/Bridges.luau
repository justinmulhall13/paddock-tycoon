--!strict
-- Emberfrost Island bridges (island spec section 4; owner: bridges). Builds, nearest the hub first:
--   * the Emberline and Windward bridge roads end to end: approach slabs butt-joined to the pads,
--     anchorages with the walkway portal, abutments, the suspended deck in Atomic sections (slab,
--     lane markings, barriers and CarBarriers, service strip and lamps, stiffening truss, floor
--     beams, walkways and rails), the stepped art-deco towers on their piers with portal struts,
--     saddle housings and aircraft beacons, the main cables, bands, suspenders and cable lights;
--   * the Kestrel Gorge Arch: its deck on Coast Road between the arch stations (butt-joined to the
--     roads builder's slab at both, top on RoadPath.surfaceY), girders, cross beams, ribs, collars,
--     spandrel columns, crown fill, rib struts, skewbacks, abutments and lit pylons;
--   * the name plaques at both ends of each, and each suspension bridge's Persistent silhouette
--     (tag IslandSilhouette) under `silhouettes`.
--
--   Bridges.build(parent, silhouettes, sliceMs): Model
--       the "Bridges" model under parent; yields whenever sliceMs of work has run (0: never)
--
-- Deck geometry is laid out in road coordinates: station s along the road, q across it (RoadPath's
-- lateral offset: +z on the bridges, -x on the arch) and o up from the road line. The road line is
-- a chain of straight chords through RoadPath.heightAt: whole on straight grades, cut on vertical
-- curves (fine chain for the slab, floor beams and dashes: at most 20 long, fold 0.0004 on the
-- crest; coarse chain for everything else: at most 100, sag 0.025). Every deck section boundary is a node of
-- both chains, so the sections meet in butt joints. Boxes end on planes square to their own chord;
-- at a fold, run() trims each box end by half the wedge it would push into its neighbour, so the
-- joints open by a hair instead of overlapping (the slab stays whole: its sides are hidden).
--
-- Terrain contact follows the voxel rule: every part face that meets the ground stays off the
-- 4-stud column faces (a face on 4k would z-fight a terrain step), so a few faces sit 0.5 off the
-- data: anchorage fronts at anchorX - 2 and backs at anchorX + length + 1, Emberline's anchorage
-- and abutment side faces at 34.5 and 62.5, pier bodies 39.5 long, arch ribs 3.9 and 4.1 wide.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Island = require(Shared.Config.Island)
local RoadPath = require(Shared.Island.RoadPath)
local IslandShape = require(Shared.Island.IslandShape)
local Geometry = require(Shared.Util.Geometry)

local Bridges = {}

-- ---------------------------------------------------------------------------------------------
-- Looks
-- ---------------------------------------------------------------------------------------------
type Look = {
	name: string,
	color: Color3,
	material: Enum.Material,
	collide: boolean,
	query: boolean,
	shadow: boolean,
	collider: boolean?,
	neon: boolean?,
	shade: boolean?,
}

local function solid(name: string, color: Color3, material: Enum.Material): Look
	return { name = name, color = color, material = material, collide = true, query = true, shadow = true }
end

-- flush surfaces (kerbs): solid, but no shadow (roads rule)
local function flush(name: string, color: Color3, material: Enum.Material): Look
	return { name = name, color = color, material = material, collide = true, query = true, shadow = false }
end

-- cables, suspenders, lamps, markings: CanCollide, CanQuery and CastShadow false
local function decor(name: string, color: Color3, material: Enum.Material, neon: boolean?): Look
	return { name = name, color = color, material = material, collide = false, query = false, shadow = false, neon = neon }
end

local function shade(color: Color3): Look
	return {
		name = "Silhouette",
		color = color,
		material = Enum.Material.SmoothPlastic,
		collide = false,
		query = false,
		shadow = false,
		shade = true,
	}
end

local ASPHALT = Color3.fromRGB(52, 54, 58) -- the roads' slab colour
local CONCRETE = Color3.fromRGB(176, 172, 164)
local KERB = Color3.fromRGB(198, 196, 190)
local WALKWAY = Color3.fromRGB(150, 148, 142)
local STONE = Color3.fromRGB(150, 144, 134) -- anchorages, piers, abutments
local STONE_CAP = Color3.fromRGB(168, 162, 152)
local ARCH_STONE = Color3.fromRGB(194, 188, 176)
local LINE_WHITE = Color3.fromRGB(236, 236, 230)
local LINE_YELLOW = Color3.fromRGB(230, 184, 50)
local LAMP_GLOW = Color3.fromRGB(255, 214, 150)
local CABLE_GLOW = Color3.fromRGB(255, 232, 196)
local BEACON_RED = Color3.fromRGB(255, 40, 30)
local PYLON_GLOW = Color3.fromRGB(255, 200, 120)
local PLAQUE_BROWN = Color3.fromRGB(70, 44, 28)
local WHITE = Color3.fromRGB(255, 255, 255)
local SHADE_DECK = Color3.fromRGB(78, 80, 84)

local L_ASPHALT = flush("Slab", ASPHALT, Enum.Material.Asphalt)
local L_BARRIER = solid("Barrier", CONCRETE, Enum.Material.Concrete)
local L_STRIP = solid("ServiceStrip", WALKWAY, Enum.Material.Concrete)
local L_LEDGE = solid("Ledge", WALKWAY, Enum.Material.Concrete)
local L_WALK = solid("Walkway", WALKWAY, Enum.Material.Concrete)
local L_LINE_W = decor("Marking", LINE_WHITE, Enum.Material.SmoothPlastic)
local L_LINE_Y = decor("Marking", LINE_YELLOW, Enum.Material.SmoothPlastic)
local L_LAMP_HEAD = decor("LampHead", LAMP_GLOW, Enum.Material.Neon, true)
local L_BULB = decor("CableLight", CABLE_GLOW, Enum.Material.Neon, true)
local L_BEACON = decor("Beacon", BEACON_RED, Enum.Material.Neon, true)
local L_ANCHOR = solid("Anchorage", STONE, Enum.Material.Concrete)
local L_ANCHOR_CAP = solid("AnchorageCap", STONE_CAP, Enum.Material.Concrete)
local L_ABUT = solid("Abutment", STONE, Enum.Material.Concrete)
local L_PIER = solid("Pier", STONE, Enum.Material.Concrete)
local L_PIER_CAP = solid("PierCap", STONE_CAP, Enum.Material.Concrete)
local L_WALL = solid("MouthWall", CONCRETE, Enum.Material.Concrete)
local L_BOLLARD = solid("Bollard", CONCRETE, Enum.Material.Concrete)
local L_PLAQUE = solid("Plaque", PLAQUE_BROWN, Enum.Material.SmoothPlastic)
local L_COLLIDER: Look = {
	name = "Collider",
	color = WHITE,
	material = Enum.Material.SmoothPlastic,
	collide = true,
	query = false,
	shadow = false,
	collider = true,
}
local L_KERB = flush("Kerb", KERB, Enum.Material.Concrete)
local L_PARAPET = solid("Parapet", ARCH_STONE, Enum.Material.Concrete)
local L_PYLON = solid("Pylon", ARCH_STONE, Enum.Material.Concrete)
local L_PYLON_LIGHT = decor("PylonLight", PYLON_GLOW, Enum.Material.Neon, true)
local L_GIRDER = solid("Girder", ARCH_STONE, Enum.Material.Concrete)
local L_XBEAM = solid("CrossBeam", ARCH_STONE, Enum.Material.Concrete)
local L_RIB = solid("Rib", ARCH_STONE, Enum.Material.Concrete)
local L_COLLAR = solid("Collar", STONE_CAP, Enum.Material.Concrete)
local L_COLUMN = solid("Column", ARCH_STONE, Enum.Material.Concrete)
local L_FILL = solid("CrownFill", ARCH_STONE, Enum.Material.Concrete)
local L_RIBSTRUT = solid("RibStrut", ARCH_STONE, Enum.Material.Concrete)
local L_SKEW = solid("Skewback", STONE, Enum.Material.Concrete)
local L_ARCH_ABUT = solid("Abutment", STONE, Enum.Material.Concrete)

-- the paint-coloured looks of one bridge
type Paint = {
	steel: Look,
	truss: Look,
	rail: Look,
	lampPost: Look,
	cable: Look,
	band: Look,
	suspender: Look,
	leg: Look,
	pilaster: Look,
	band2: Look,
	strut: Look,
	fascia: Look,
	housing: Look,
	housingCap: Look,
	shadeSteel: Look,
}

local function paintLooks(rgb: { number }): Paint
	local c = Color3.fromRGB(rgb[1], rgb[2], rgb[3])
	local m = Enum.Material.SmoothPlastic
	return {
		steel = solid("FloorBeam", c, m),
		truss = solid("Truss", c, m),
		rail = solid("Rail", c, m),
		lampPost = decor("LampPost", c, m),
		cable = decor("Cable", c, m),
		band = decor("CableBand", c, m),
		suspender = decor("Suspender", c, m),
		leg = solid("LegCore", c, m),
		pilaster = solid("Pilaster", c, m),
		band2 = solid("SetbackBand", c, m),
		strut = solid("Strut", c, m),
		fascia = solid("StrutFascia", c, m),
		housing = solid("SaddleHousing", c, m),
		housingCap = solid("HousingCap", c, m),
		shadeSteel = shade(c),
	}
end

-- ---------------------------------------------------------------------------------------------
-- Part emission and slicing
-- ---------------------------------------------------------------------------------------------
local counts = { parts = 0, lights = 0, guis = 0, shades = 0 }
local sliceBudget = 0
local sliceT0 = 0

local function step()
	if sliceBudget > 0 and (os.clock() - sliceT0) * 1000 >= sliceBudget then
		task.wait()
		sliceT0 = os.clock()
	end
end

local function dress(p: BasePart, parent: Instance, cf: CFrame, size: Vector3, lk: Look)
	p.Name = lk.name
	p.Anchored = true
	p.CanTouch = false
	p.Size = size
	p.CFrame = cf
	p.Color = lk.color
	p.Material = lk.material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.CanCollide = lk.collide
	p.CanQuery = lk.query
	p.CastShadow = lk.shadow
	if lk.collider then
		p.Transparency = 1
		Geometry.carBarrier(p)
	end
	if lk.neon then
		CollectionService:AddTag(p, "NightNeon")
	end
	p.Parent = parent
	if lk.shade then
		counts.shades += 1
	else
		counts.parts += 1
	end
	step()
end

local function emit(parent: Instance, cf: CFrame, size: Vector3, lk: Look, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	if shape then
		p.Shape = shape
	end
	dress(p, parent, cf, size, lk)
	return p
end

-- a Roblox wedge: solid under the slope that rises from its bottom front (-Z) edge to its top
-- back (+Z) edge
local function emitWedge(parent: Instance, cf: CFrame, size: Vector3, lk: Look): WedgePart
	local p = Instance.new("WedgePart")
	dress(p, parent, cf, size, lk)
	return p
end

-- an axis-aligned box from its corner coordinates
local function box(parent: Instance, x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, lk: Look): Part
	local ax, bx = math.min(x0, x1), math.max(x0, x1)
	local ay, by = math.min(y0, y1), math.max(y0, y1)
	local az, bz = math.min(z0, z1), math.max(z0, z1)
	return emit(parent, CFrame.new((ax + bx) / 2, (ay + by) / 2, (az + bz) / 2), Vector3.new(bx - ax, by - ay, bz - az), lk)
end

-- a cylinder (or a square bar when `square`) from a to b
local function rod(parent: Instance, a: Vector3, b: Vector3, d: number, lk: Look, square: boolean?): Part
	local v = b - a
	local ux = v.Unit
	local ref = if math.abs(ux.Y) < 0.99 then Vector3.new(0, 1, 0) else Vector3.new(1, 0, 0)
	local uz = ux:Cross(ref).Unit
	local uy = uz:Cross(ux)
	return emit(
		parent,
		CFrame.fromMatrix((a + b) / 2, ux, uy),
		Vector3.new(v.Magnitude, d, d),
		lk,
		if square then nil else Enum.PartType.Cylinder
	)
end

local function ball(parent: Instance, c: Vector3, d: number, lk: Look): Part
	return emit(parent, CFrame.new(c), Vector3.new(d, d, d), lk, Enum.PartType.Ball)
end

local function nightLight(parent: Instance, color: Color3, range: number, brightness: number): PointLight
	local l = Instance.new("PointLight")
	l.Name = "NightLight"
	l.Shadows = false
	l.Color = color
	l.Range = range
	l.Brightness = brightness
	l.Enabled = false -- DayNight switches it on at night
	l.Parent = parent
	CollectionService:AddTag(l, "NightLight")
	counts.lights += 1
	return l
end

local function model(parent: Instance, name: string, mode: Enum.ModelStreamingMode?): Model
	local m = Instance.new("Model")
	m.Name = name
	if mode then
		m.ModelStreamingMode = mode
	end
	m.Parent = parent
	return m
end

-- A name plaque: white FredokaOne on dark brown (the place-sign style), 50 pixels per stud.
local function plaqueGui(board: Part, face: Enum.NormalId, text: string, textSize: number)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Plaque"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 50
	gui.MaxDistance = 300
	gui.ClipsDescendants = true
	local field = Instance.new("Frame")
	field.Name = "Field"
	field.BorderSizePixel = 0
	field.BackgroundColor3 = PLAQUE_BROWN
	field.Size = UDim2.fromScale(1, 1)
	field.Parent = gui
	local edge = Instance.new("Frame")
	edge.Name = "Edge"
	edge.BackgroundTransparency = 1
	edge.Position = UDim2.fromOffset(12, 12)
	edge.Size = UDim2.new(1, -24, 1, -24)
	edge.Parent = field
	local stroke = Instance.new("UIStroke")
	stroke.Color = WHITE
	stroke.Thickness = 4
	stroke.Parent = edge
	local label = Instance.new("TextLabel")
	label.Name = "Name"
	label.BackgroundTransparency = 1
	label.Position = UDim2.fromOffset(28, 20)
	label.Size = UDim2.new(1, -56, 1, -40)
	label.Font = Enum.Font.FredokaOne
	label.Text = text
	label.TextColor3 = WHITE
	label.TextSize = textSize
	label.TextWrapped = true
	label.TextScaled = false
	label.Parent = field
	gui.Parent = board
	counts.guis += 1
end

-- ---------------------------------------------------------------------------------------------
-- Road chains: chords through the profile, and boxes in their frames
-- ---------------------------------------------------------------------------------------------
type Frame = { a: Vector3, d: Vector3, len: number, sa: number, sb: number, ux: Vector3, uy: Vector3, n: Vector3 }
type Chain = { s: { number }, f: { Frame }, fold: { number } }

-- Stations over [s0, s1]: s0, s1 and `fixed` exactly; vertical curve ends where they are more than
-- 1 from a fixed station; each stretch cut into equal chords no longer than vcChord(R) inside a
-- vertical curve, or straightMax on a grade.
local function stationsOf(path: RoadPath.Path, s0: number, s1: number, fixed: { number }, vcChord: (number) -> number, straightMax: number): { number }
	local cuts = { s0, s1 }
	for _, s in fixed do
		if s > s0 + 0.01 and s < s1 - 0.01 then
			table.insert(cuts, s)
		end
	end
	local vcs: { { number } } = {}
	for i = 2, #path.pvS - 1 do
		local L = path.pvL[i]
		if L > 0 then
			table.insert(vcs, { path.pvS[i] - L / 2, path.pvS[i] + L / 2, path.pvR[i] })
		end
	end
	local soft: { number } = {}
	for _, v in vcs do
		for k = 1, 2 do
			local s = v[k]
			if s > s0 + 1 and s < s1 - 1 then
				local clear = true
				for _, c in cuts do
					if math.abs(c - s) <= 1 then
						clear = false
					end
				end
				if clear then
					table.insert(soft, s)
				end
			end
		end
	end
	for _, s in soft do
		table.insert(cuts, s)
	end
	table.sort(cuts)
	local out: { number } = {}
	for k = 1, #cuts - 1 do
		local a, b = cuts[k], cuts[k + 1]
		if b - a > 0.01 then
			local m = (a + b) / 2
			local maxLen = straightMax
			for _, v in vcs do
				if m > v[1] and m < v[2] then
					maxLen = vcChord(v[3])
				end
			end
			local n = math.max(1, math.ceil((b - a) / maxLen - 1e-9))
			for j = 0, n - 1 do
				table.insert(out, a + (b - a) * j / n)
			end
		end
	end
	table.insert(out, cuts[#cuts])
	return out
end

local function chainOf(path: RoadPath.Path, nodes: { number }): Chain
	local pts: { Vector3 } = {}
	for i, s in nodes do
		local x, z = RoadPath.planAt(path, s)
		pts[i] = Vector3.new(x, RoadPath.surfaceY(path, s, 0), z)
	end
	local frames: { Frame } = {}
	for i = 1, #nodes - 1 do
		local a, b = pts[i], pts[i + 1]
		local d = b - a
		local ux = d.Unit
		local h = Vector3.new(d.X, 0, d.Z).Unit
		local n = Vector3.new(-h.Z, 0, h.X) -- +q (RoadPath's lateral sign)
		frames[i] = { a = a, d = d, len = d.Magnitude, sa = nodes[i], sb = nodes[i + 1], ux = ux, uy = n:Cross(ux), n = n }
	end
	-- fold at each interior node: positive where the road bends up (sag), negative on a crest
	local fold: { number } = { 0 }
	for i = 2, #nodes - 1 do
		local u, v = frames[i - 1].ux, frames[i].ux
		fold[i] = u:Cross(v):Dot(frames[i].n)
	end
	fold[#nodes] = 0
	return { s = nodes, f = frames, fold = fold }
end

local function chordAt(ch: Chain, s: number): number
	local nodes = ch.s
	local hi = #nodes - 1
	if s <= nodes[1] then
		return 1
	end
	if s >= nodes[#nodes] then
		return hi
	end
	local lo = 1
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if nodes[mid] <= s then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo
end

-- the point at station s (on chord i, extrapolated past the chain ends), lifted o and moved q
local function chordPoint(f: Frame, s: number, o: number, q: number): Vector3
	return f.a + f.d * ((s - f.sa) / (f.sb - f.sa)) + f.uy * o + f.n * q
end

local function pointAt(ch: Chain, s: number, o: number, q: number): Vector3
	return chordPoint(ch.f[chordAt(ch, s)], s, o, q)
end

-- a box in chord i's frame: stations s0..s1 on the road line, offsets o0..o1 and q0..q1
local function chordBox(parent: Instance, ch: Chain, i: number, s0: number, s1: number, o0: number, o1: number, q0: number, q1: number, lk: Look): Part
	local f = ch.f[i]
	local sA, sB = math.min(s0, s1), math.max(s0, s1)
	local oA, oB = math.min(o0, o1), math.max(o0, o1)
	local qA, qB = math.min(q0, q1), math.max(q0, q1)
	local c = chordPoint(f, (sA + sB) / 2, (oA + oB) / 2, (qA + qB) / 2)
	local len = f.len * (sB - sA) / (f.sb - f.sa)
	return emit(parent, CFrame.fromMatrix(c, f.ux, f.uy), Vector3.new(len, oB - oA, qB - qA), lk)
end

-- a box at station s (centre), length ds, in the frame of the chord there
local function boxAt(parent: Instance, ch: Chain, s: number, ds: number, o0: number, o1: number, q0: number, q1: number, lk: Look): Part
	return chordBox(parent, ch, chordAt(ch, s), s - ds / 2, s + ds / 2, o0, o1, q0, q1, lk)
end

-- The wedge a box end pushes into its neighbour at a fold (half of it, trimmed off each side).
-- Boxes overlap on the concave side of the bend: above the road line at a sag (fold > 0), below
-- it at a crest (fold < 0); the convex side opens by a hair instead.
local function trimAt(ch: Chain, node: number, o0: number, o1: number): number
	local th = ch.fold[node] or 0
	if th > 0 then
		return th * math.max(0, math.max(o0, o1)) / 2
	elseif th < 0 then
		return -th * math.max(0, -math.min(o0, o1)) / 2
	end
	return 0
end

-- A run of boxes from s0 to s1, one per chord; ends on the chain nodes are trimmed at folds
-- unless `whole` (the slab, whose sides are hidden). A run end that reaches less than MERGE onto
-- the next chord (atFace leaning a box end onto a face just past a node) stays on its own chord,
-- extended past the node, so no sliver box forms on the far side of the face.
local MERGE = 0.5
local function run(parent: Instance, ch: Chain, s0: number, s1: number, o0: number, o1: number, q0: number, q1: number, lk: Look, whole: boolean?)
	if s1 - s0 < 1e-3 then
		return
	end
	local nodes = ch.s
	local i0 = chordAt(ch, s0 + 1e-6)
	local i1 = chordAt(ch, s1 - 1e-6)
	if i0 < i1 and nodes[i0 + 1] - s0 < MERGE then
		i0 += 1
	end
	if i1 > i0 and s1 - nodes[i1] < MERGE then
		i1 -= 1
	end
	for i = i0, i1 do
		local a = if i == i0 then s0 else nodes[i]
		local b = if i == i1 then s1 else nodes[i + 1]
		if not whole then
			if math.abs(a - nodes[i]) < 1e-6 then
				a += trimAt(ch, i, o0, o1)
			end
			if i + 1 <= #nodes and math.abs(b - nodes[i + 1]) < 1e-6 then
				b -= trimAt(ch, i + 1, o0, o1)
			end
		end
		if b - a > 1e-3 then
			chordBox(parent, ch, i, a, b, o0, o1, q0, q1, lk)
		end
	end
end

-- The station where a box with offsets o0..o1 must end so its square end just meets a vertical
-- face at station sFace (the frame leans with the grade): side -1 when the box lies before the
-- face, +1 after it. The end touches the face at one corner and opens by |grade| x height at the
-- other; with `embed` it touches at the far corner instead and sinks into the face (for a box that
-- lies strictly inside the face's outline, so no side face of it can be coplanar with the face's).
local function atFace(ch: Chain, sFace: number, o0: number, o1: number, side: number, embed: boolean?): number
	-- the grade of the chord on the box's own side (an anchorage face is a chain node)
	local cy = ch.f[chordAt(ch, sFace + side * 1e-6)].ux.Y
	local a, b = cy * o0, cy * o1
	if embed then
		side = -side
	end
	return sFace + (if side < 0 then math.min(a, b) else math.max(a, b))
end

local function fineChord(R: number): number
	return math.clamp(math.sqrt(8 * R * 0.002), 4, 20)
end

-- coarse chords sag at most 0.025 under the arc (100 long on the 50,000 main span crests), so the
-- deck's runs (barriers, strip, truss chords, walkways, rails, edge lines) take half the parts
-- they did at 0.006; the edge lines stand 0.1 over the road line to stay clear of the slab
local function coarseChord(R: number): number
	return math.clamp(math.sqrt(8 * R * 0.025), 8, 100)
end

-- lowest final ground over the terrain columns (centres 4k + 2) touching a rectangle
local function groundMin(x0: number, x1: number, z0: number, z1: number): number
	local ax, bx = math.min(x0, x1), math.max(x0, x1)
	local az, bz = math.min(z0, z1), math.max(z0, z1)
	local lo = math.huge
	local cx = math.floor((ax - 2) / 4) * 4 + 2
	while cx - 2 < bx do
		if cx + 2 > ax then
			local cz = math.floor((az - 2) / 4) * 4 + 2
			while cz - 2 < bz do
				if cz + 2 > az then
					lo = math.min(lo, IslandShape.height(cx, cz))
				end
				cz += 4
			end
		end
		cx += 4
		step()
	end
	return lo
end

local function onVoxelFace(v: number): boolean
	return math.abs(v / 4 - math.floor(v / 4 + 0.5)) < 1e-6
end

-- ---------------------------------------------------------------------------------------------
-- Suspension bridges
-- ---------------------------------------------------------------------------------------------
local BRIDGE_DASH = 24 -- dashes 12 long every 24 (s 24k + 6 .. 24k + 18)
local MOUTH = 4.5 -- barriers and walkways stop this short of the pad edge (the pad skirt is 4)
local LAMP_Q = 37 -- lamp posts on the service strip
local LAMP_TOP = 9.2
local STRIP_TOP = 0.25
local SKEW_MARGIN = 0.5 -- abutment fronts this far past the last terrain column face

type BCtx = {
	b: Island.SuspensionBridge,
	path: RoadPath.Path,
	paint: Paint,
	H: number,
	Z0: number,
	T: number,
	A: number,
	front: number, -- |x| of the anchorage front faces (deck section ends)
	back: number, -- |x| of the anchorage back faces
	za: number, -- anchorage and abutment inner side faces |q|
	zo: number, -- anchorage outer side faces |q|
	legHalfX: number, -- deck-section leg half width along x
	legInner: number, -- |q| of the leg inner faces in the deck section
	coreInner: number, -- |q| of the leg cores' inner faces in the deck section
	roadEnd: number, -- level road height at the anchorages
	fine: Chain,
	coarse: Chain,
	sag: number,
	curv: number,
	sideSlope: number,
	abutFront: { [number]: number }, -- |x| of the abutment front face per end (-1, 1)
	housingBottom: number,
	lamps: { number },
	cableJT: { number }, -- cable node indices at the towers
}

local function cableY(bc: BCtx, x: number): number
	local b = bc.b
	local ax = math.abs(x)
	if ax <= bc.T then
		return b.saddleY - b.sag * (1 - (ax / bc.T) ^ 2)
	end
	local u = ax - bc.T
	return b.saddleY + bc.sideSlope * u + bc.curv * u * u / 2
end

local function cableNode(bc: BCtx, j: number, sd: number): Vector3
	local x = -bc.A + bc.b.suspenderStep * j
	return Vector3.new(x, cableY(bc, x), bc.Z0 + sd * bc.b.legHalf)
end

-- The deck end is level over the anchorage, but the paved approach piece's ground can reach under
-- the first studs of the suspended deck (a lobe at road - 1.5). The abutment covers it: its front
-- face stands SKEW_MARGIN past the innermost terrain column face that rises above road - 12
-- within the abutment's width, or 1.5 in front of the anchorage when nothing does.
local function abutmentFront(bc: BCtx, sx: number): number
	local front = bc.front - 1.5
	local cx = math.floor((bc.front - 2) / 4) * 4 + 2 -- |x| column centres 4k + 2 (either sign)
	while cx > bc.front - 80 do
		local hit = false
		local cz = math.floor((bc.Z0 - bc.za - 2) / 4) * 4 + 2
		while cz - 2 < bc.Z0 + bc.za do
			if cz + 2 > bc.Z0 - bc.za and IslandShape.height(sx * cx, cz) > bc.roadEnd - 12 then
				hit = true
			end
			cz += 4
		end
		if hit then
			front = math.min(front, cx - 2 - SKEW_MARGIN)
		end
		cx -= 4
		step()
	end
	return front
end

local function bridgeCtx(b: Island.SuspensionBridge): BCtx
	local path = RoadPath.get(b.road)
	assert(path ~= nil, "Bridges: no road " .. b.road)
	local H, T, A = b.halfLength, b.towerX, b.anchorX
	local Z0 = b.axisZ
	local D = b.deck
	local sec = b.sections[b.deckSection]
	local roadEnd = RoadPath.heightAt(path, H - A)
	-- deck section boundaries: the anchorage fronts, and every sectionLength from each tower
	local front = A - 2
	local fixed: { number } = { H - front, H + front }
	local k = -20
	while k <= 20 do
		local x = -T + b.sectionLength * k
		if math.abs(x) < front - 1 then
			table.insert(fixed, x + H)
		end
		k += 1
	end
	local fine = chainOf(path, stationsOf(path, 0, path.length, fixed, fineChord, 1e9))
	local coarse = chainOf(path, stationsOf(path, 0, path.length, fixed, coarseChord, 1e9))
	local curv = 8 * b.sag / (2 * T) ^ 2
	local span = A - T
	local sideSlope = (roadEnd + b.cableEnd - b.saddleY - curv * span * span / 2) / span
	local za = b.anchorage.z0
	local zo = b.anchorage.z1
	if onVoxelFace(Z0 + za) or onVoxelFace(Z0 - za) then
		za += 0.5
	end
	if onVoxelFace(Z0 + zo) or onVoxelFace(Z0 - zo) then
		zo += 0.5
	end
	local back = A + b.anchorage.length + 1
	if onVoxelFace(back) then
		back += 0.5
	end
	local lamps: { number } = {}
	do
		local x = -T + 25
		while x < T do
			table.insert(lamps, x)
			x += 50
		end
		for _, sx in { -1, 1 } do
			local u = T + 25
			while u < front - 12 do
				table.insert(lamps, sx * u)
				u += 50
			end
		end
		table.sort(lamps)
	end
	local step40 = b.suspenderStep
	local bc: BCtx = {
		b = b,
		path = path,
		paint = paintLooks(b.paint),
		H = H,
		Z0 = Z0,
		T = T,
		A = A,
		front = front,
		back = back,
		za = za,
		zo = zo,
		legHalfX = sec[3] / 2,
		legInner = b.legHalf - sec[4] / 2,
		coreInner = b.legHalf - (sec[4] - 2) / 2,
		roadEnd = roadEnd,
		fine = fine,
		coarse = coarse,
		sag = b.sag,
		curv = curv,
		sideSlope = sideSlope,
		abutFront = {},
		housingBottom = 0,
		lamps = lamps,
		cableJT = { math.floor((A - T) / step40 + 0.5), math.floor((A + T) / step40 + 0.5) },
	}
	assert(D.slab > 0, "Bridges: deck slab")
	bc.abutFront[-1] = abutmentFront(bc, -1)
	bc.abutFront[1] = abutmentFront(bc, 1)
	-- saddle housing: down far enough that the cables leave its x faces clear of the leg top, and
	-- never on a band, pilaster or section face
	local hx = b.housing.width / 2
	local r = b.cableD / 2
	local low = math.huge
	for _, dx in { -hx, hx } do
		local x = T + dx
		local slope = (cableY(bc, x + 0.5) - cableY(bc, x - 0.5))
		low = math.min(low, cableY(bc, x) - r * math.sqrt(1 + slope * slope))
	end
	local yb = math.floor(math.min(b.housing.y0, low - 1.5))
	local taken: { [number]: boolean } = {}
	for _, sct in b.sections do
		taken[sct[1]] = true
		taken[sct[2]] = true
		taken[sct[2] - 2] = true
	end
	while taken[yb] do
		yb -= 1
	end
	bc.housingBottom = yb
	return bc
end

-- ---- deck section ---------------------------------------------------------------------------
type EndKind = string -- "joint" | "tower" | "anchor"

local function endKind(bc: BCtx, x: number): EndKind
	if math.abs(math.abs(x) - bc.T) < 1e-6 then
		return "tower"
	elseif math.abs(math.abs(x) - bc.front) < 1e-6 then
		return "anchor"
	end
	return "joint"
end

local CABLE_PER = 2 -- node intervals per main cable segment
local CABLE_SAG = 0.4 -- the most a merged segment's chord may pass off a skipped node

local function buildSection(m: Model, bc: BCtx, xa: number, xb: number)
	local b, H, P = bc.b, bc.H, bc.paint
	local D = b.deck
	local fine, coarse = bc.fine, bc.coarse
	local sa, sb = xa + H, xb + H
	local kindA, kindB = endKind(bc, xa), endKind(bc, xb)
	local hw = bc.legHalfX
	local slab = D.slab
	local tTop, tBot = D.truss.top, D.truss.bottom
	local q0t, q1t = D.truss.z0, D.truss.z1
	local walkTop, walkBot = D.walkway.top, D.walkway.top - D.walkway.thick
	local railQ0, railQ1 = D.rail.z0, D.rail.z1
	local railTop = walkTop + D.rail.h
	local bumpQ = D.bumpOut.z1 + (railQ1 - railQ0) -- walkway surface out to the bump-out rail's outer face
	local apron = hw + D.bumpOut.apron

	-- the stations an element with offsets o0..o1 spans in this section: from the leg faces or
	-- anchorage faces at tower and anchorage ends, the section joint otherwise
	local function span(o0: number, o1: number, embed: boolean?): (number, number)
		local s0, s1 = sa, sb
		if kindA == "tower" then
			s0 = atFace(coarse, sa + hw, o0, o1, 1, embed)
		elseif kindA == "anchor" then
			s0 = atFace(coarse, sa, o0, o1, 1, embed)
		end
		if kindB == "tower" then
			s1 = atFace(coarse, sb - hw, o0, o1, -1, embed)
		elseif kindB == "anchor" then
			s1 = atFace(coarse, sb, o0, o1, -1, embed)
		end
		return s0, s1
	end

	-- slab (whole across the folds: the barriers hide its sides) and markings
	run(m, fine, sa, sb, -slab, 0, -D.roadwayHalf, D.roadwayHalf, L_ASPHALT, true)
	for _, sd in { -1, 1 } do
		run(m, coarse, sa, sb, -0.15, 0.1, sd * 0.2, sd * 0.6, L_LINE_Y)
		run(m, coarse, sa, sb, -0.15, 0.1, sd * 24, sd * 24.5, L_LINE_W)
	end
	local k0 = math.ceil((sa - 12) / BRIDGE_DASH)
	local k1 = math.floor((sb - 12) / BRIDGE_DASH)
	for k = k0, k1 do
		local sc = BRIDGE_DASH * k + 12
		if sc >= sa and sc < sb then
			for _, sd in { -1, 1 } do
				boxAt(m, fine, sc, 12, -0.15, 0.05, sd * 11.75, sd * 12.25, L_LINE_W)
			end
		end
	end

	-- the truss stations of this section (the 20-stud panel nodes from the west anchorage)
	local every = D.floorBeam.every
	local ts0, ts1 = span(-tBot, tTop)
	local nodes: { number } = {}
	do
		local j0 = math.ceil((xa + bc.A) / every)
		local j1 = math.floor((xb + bc.A) / every)
		for j = j0, j1 do
			local x = -bc.A + every * j
			if x >= xa - 1e-6 and x < xb - 1e-6 then
				table.insert(nodes, x + H)
			end
		end
	end

	-- floor beams (one across the deck per node), clear of the legs and the abutments
	for _, s in nodes do
		local x = s - H
		local nearLeg = math.abs(math.abs(x) - bc.T) < hw + 1.5
		local onAbut = math.abs(x) > bc.abutFront[if x < 0 then -1 else 1] - 1.5
		if s > ts0 + 1.5 and s < ts1 - 1.5 and not nearLeg and not onAbut then
			boxAt(m, fine, s, D.floorBeam.width, -slab - D.floorBeam.depth, -slab + 0.01, -(q0t + 0.1), q0t + 0.1, P.steel)
		end
	end

	for _, sd in { -1, 1 } do
		-- barrier (the slab's edge, full depth) and the CarBarrier behind its face
		run(m, coarse, sa, sb, -slab, D.barrier.h, sd * D.barrier.z0, sd * D.barrier.z1, L_BARRIER)
		run(m, coarse, sa, sb, 0, 5, sd * D.barrier.z0, sd * (D.barrier.z0 + 1.6), L_COLLIDER)
		-- service strip
		local ss0, ss1 = span(-slab, STRIP_TOP)
		run(m, coarse, ss0, ss1, -slab, STRIP_TOP, sd * D.strip.z0, sd * D.strip.z1, L_STRIP)
		-- truss: chords, end verticals, verticals, Warren diagonals
		local c0, c1 = span(tTop - 2, tTop)
		run(m, coarse, c0, c1, tTop - 2, tTop, sd * q0t, sd * q1t, P.truss)
		local b0, b1 = span(-tBot, -tBot + 2)
		run(m, coarse, b0, b1, -tBot, -tBot + 2, sd * q0t, sd * q1t, P.truss)
		local vo0, vo1 = -tBot + 2 - 0.05, tTop - 2 + 0.05
		local vq0, vq1 = sd * (q0t + 0.1), sd * (q1t - 0.1)
		local panel: { number } = {}
		-- the end verticals (q inside the centre pilaster and the anchorage block) sink into the
		-- face rather than open a wedge of up to 0.1 against it
		local e0, e1 = span(vo0, vo1, true)
		if kindA ~= "joint" then
			chordBox(m, coarse, chordAt(coarse, e0 + 1), e0, e0 + 2, vo0, vo1, vq0, vq1, P.truss)
			table.insert(panel, e0 + 1)
		end
		for _, s in nodes do
			-- panel nodes clear of the end verticals, and the node on a joint at the section start
			if (s > e0 + 2.5 and s < e1 - 2.5) or (kindA == "joint" and math.abs(s - sa) < 1e-6) then
				boxAt(m, coarse, s, 1.2, vo0, vo1, vq0, vq1, P.truss)
				table.insert(panel, s)
			end
		end
		if kindB ~= "joint" then
			chordBox(m, coarse, chordAt(coarse, e1 - 1), e1 - 2, e1, vo0, vo1, vq0, vq1, P.truss)
			table.insert(panel, e1 - 1)
		else
			table.insert(panel, sb) -- the next section's first node
		end
		local oT, oB = tTop - 1, -tBot + 1 -- chord centre lines
		for i = 1, #panel - 1 do
			local s0, s1 = panel[i], panel[i + 1]
			-- direction by the global panel index, so the pattern runs on across sections
			local j = math.floor((s0 - H + bc.A) / every + 0.5)
			local fromTop = j % 2 == 0
			local pa = pointAt(coarse, s0, if fromTop then oT else oB, sd * (q0t + q1t) / 2)
			local pb = pointAt(coarse, s1, if fromTop then oB else oT, sd * (q0t + q1t) / 2)
			local v = pb - pa
			local ux = v.Unit
			local uz = Vector3.new(0, 0, 1)
			local uy = uz:Cross(ux)
			emit(m, CFrame.fromMatrix((pa + pb) / 2, ux, uy), Vector3.new(v.Magnitude, 1.0, 1.2), P.truss)
		end

		-- walkway with its bump-out round each leg, and the rail
		local w0, w1 = sa, sb
		if kindA == "tower" then
			w0 = sa + apron
		elseif kindA == "anchor" then
			w0 = atFace(coarse, sa, walkBot, walkTop, 1)
		end
		if kindB == "tower" then
			w1 = sb - apron
		elseif kindB == "anchor" then
			w1 = atFace(coarse, sb, walkBot, walkTop, -1)
		end
		run(m, coarse, w0, w1, walkBot, walkTop, sd * q1t, sd * railQ1, L_WALK)
		local legQ = b.legHalf + b.sections[b.deckSection][4] / 2 -- leg outer face
		local function bump(sLeg: number, side: number)
			-- side +1: the leg is at the section start; -1: at its end
			local face = atFace(coarse, sLeg + side * hw, walkBot, walkTop, side)
			local outer = sLeg + side * apron
			chordBox(m, coarse, chordAt(coarse, (face + outer) / 2), face, outer, walkBot, walkTop, sd * q1t, sd * bumpQ, L_WALK)
			chordBox(m, coarse, chordAt(coarse, (sLeg + face) / 2), sLeg, face, walkBot, walkTop, sd * legQ, sd * bumpQ, L_WALK)
			-- corner posts, the transverse rail on the apron edge and the outer rail
			local cs = outer - side * 0.25
			boxAt(m, coarse, cs, 0.5, walkTop, railTop, sd * railQ0, sd * railQ1, P.rail)
			boxAt(m, coarse, cs, 0.5, walkTop, railTop, sd * (bumpQ - 0.5), sd * bumpQ, P.rail)
			boxAt(m, coarse, (sLeg + cs) / 2, 0.5, walkTop, railTop, sd * (bumpQ - 0.5), sd * bumpQ, P.rail)
			for _, ob in { { 1.7, 2.1 }, { 3.4, 3.8 } } do
				boxAt(m, coarse, cs, 0.4, walkTop + ob[1], walkTop + ob[2], sd * railQ1, sd * (bumpQ - 0.5), P.rail)
				local r0, r1 = math.min(sLeg, cs), math.max(sLeg, cs)
				run(m, coarse, r0, r1, walkTop + ob[1], walkTop + ob[2], sd * (bumpQ - 0.45), sd * (bumpQ - 0.05), P.rail)
			end
		end
		if kindA == "tower" then
			bump(sa, 1)
		end
		if kindB == "tower" then
			bump(sb, -1)
		end
		local r0 = if kindA == "tower" then sa + apron - 0.25 else w0
		local r1 = if kindB == "tower" then sb - apron + 0.25 else w1
		for _, s in nodes do
			if s > r0 + 0.5 and s < r1 - 0.5 then
				boxAt(m, coarse, s, 0.5, walkTop, railTop, sd * railQ0, sd * railQ1, P.rail)
			end
		end
		for _, ob in { { 1.7, 2.1 }, { 3.4, 3.8 } } do
			run(m, coarse, r0, r1, walkTop + ob[1], walkTop + ob[2], sd * (railQ0 + 0.05), sd * (railQ1 - 0.05), P.rail)
		end

		-- lamps; the one nearest the section's middle carries the light
		local mid = (xa + xb) / 2
		local best, bestD = nil :: Part?, math.huge
		for _, x in bc.lamps do
			if x >= xa and x < xb then
				local s = x + H
				boxAt(m, coarse, s, 0.8, STRIP_TOP, LAMP_TOP - 0.2, sd * (LAMP_Q - 0.4), sd * (LAMP_Q + 0.4), P.lampPost)
				local head = boxAt(m, coarse, s, 1.4, LAMP_TOP - 0.6, LAMP_TOP, sd * (LAMP_Q - 2.6), sd * (LAMP_Q + 0.6), L_LAMP_HEAD)
				if math.abs(x - mid) < bestD then
					best, bestD = head, math.abs(x - mid)
				end
			end
		end
		if best then
			nightLight(best, LAMP_GLOW, 60, 1.6)
		end

		-- cable segments (by midpoint), bands, suspenders and cable lights (by node). A segment
		-- spans CABLE_PER node intervals where its chord passes within CABLE_SAG of the skipped
		-- nodes (inside the bands there), broken at the tower saddles
		local stepC = b.suspenderStep
		local N = math.floor(2 * bc.A / stepC + 0.5)
		local per = if bc.curv * (CABLE_PER * stepC) ^ 2 / 8 < CABLE_SAG then CABLE_PER else 1
		local breaks = { 0, bc.cableJT[1], bc.cableJT[2], N }
		for r = 1, 3 do
			local j = breaks[r]
			while j < breaks[r + 1] do
				local jn = math.min(breaks[r + 1], j + per)
				local xm = -bc.A + stepC * (j + jn) / 2
				if xm >= xa and xm < xb then
					rod(m, cableNode(bc, j, sd), cableNode(bc, jn, sd), b.cableD, P.cable)
				end
				j = jn
			end
		end
		for j = 1, N - 1 do
			local x = -bc.A + stepC * j
			if x >= xa and x < xb and j ~= bc.cableJT[1] and j ~= bc.cableJT[2] then
				local p = cableNode(bc, j, sd)
				local dirA = (p - cableNode(bc, j - 1, sd)).Unit
				local dirB = (cableNode(bc, j + 1, sd) - p).Unit
				local bis = (dirA + dirB).Unit
				rod(m, p - bis * 1.2, p + bis * 1.2, b.bandD, P.band)
				local foot = pointAt(coarse, x + H, tTop - 0.2, sd * b.legHalf)
				rod(m, Vector3.new(x, foot.Y, p.Z), p, 0.8, P.suspender)
				if j % 2 == 0 then
					local up = Vector3.new(-bis.Y, bis.X, 0)
					if up.Y < 0 then
						up = -up
					end
					ball(m, p + up * (b.bandD / 2 + 0.45), 1.2, L_BULB)
				end
			end
		end
	end
end

-- ---- towers ---------------------------------------------------------------------------------
local function buildTower(m: Model, bc: BCtx, sx: number)
	local b, P = bc.b, bc.paint
	local Tx = sx * bc.T
	local LEG = b.legHalf
	for _, sz in { -1, 1 } do
		local zc = bc.Z0 + sz * LEG
		for _, sct in b.sections do
			local y0, y1, w, d = sct[1], sct[2], sct[3], sct[4]
			box(m, Tx - (w - 2) / 2, Tx + (w - 2) / 2, y0 - 1, y1 - 1, zc - (d - 2) / 2, zc + (d - 2) / 2, P.leg)
			local ph0, ph1 = y0, y1 - 2
			for _, cx in { -1, 1 } do
				for _, cz in { -1, 1 } do
					local px, pz = Tx + cx * (w / 2 - 1), zc + cz * (d / 2 - 1)
					box(m, px - 1, px + 1, ph0, ph1, pz - 1, pz + 1, P.pilaster)
				end
				-- centre pilasters on both x faces
				box(m, Tx + cx * (w / 2 - 1), Tx + cx * w / 2, ph0, ph1, zc - 1, zc + 1, P.pilaster)
			end
			-- and on the outer face (the inner face stays plain for the struts)
			box(m, Tx - 1, Tx + 1, ph0, ph1, zc + sz * (d / 2 - 1), zc + sz * d / 2, P.pilaster)
			box(m, Tx - (w + 1) / 2, Tx + (w + 1) / 2, y1 - 2, y1, zc - (d + 1) / 2, zc + (d + 1) / 2, P.band2)
		end
		-- deck band: the service strip and the walkway stop at the leg's faces, so the flutes beside
		-- them are filled flush with the pilasters over the deck's depth (no groove opening to the
		-- water past a walkway or strip end). Two on each x face, two on the outer face.
		do
			local sct = b.sections[b.deckSection]
			local w, d = sct[3], sct[4]
			local D = b.deck
			local s = Tx + bc.H
			local rLo, rHi = math.huge, -math.huge
			for _, dx in { -w / 2, 0, w / 2 } do
				local y = RoadPath.heightAt(bc.path, s + dx)
				rLo, rHi = math.min(rLo, y), math.max(rHi, y)
			end
			local fy0, fy1 = rLo - D.truss.bottom - 1, rHi + D.truss.top + 1
			for _, cx in { -1, 1 } do
				local fx0, fx1 = Tx + cx * (w / 2 - 1), Tx + cx * w / 2
				box(m, fx0, fx1, fy0, fy1, zc - d / 2 + 2, zc - 1, P.pilaster)
				box(m, fx0, fx1, fy0, fy1, zc + 1, zc + d / 2 - 2, P.pilaster)
				box(m, Tx + cx * 1, Tx + cx * (w / 2 - 2), fy0, fy1, zc + sz * (d / 2 - 1), zc + sz * d / 2, P.pilaster)
			end
		end
		-- saddle housing with its stepped cap, and the aircraft beacon
		local hz = b.housing
		local top = hz.y1
		box(m, Tx - hz.width / 2, Tx + hz.width / 2, bc.housingBottom, top - 4, zc - hz.depth / 2, zc + hz.depth / 2, P.housing)
		box(m, Tx - (hz.width - 2) / 2, Tx + (hz.width - 2) / 2, top - 4, top - 2, zc - (hz.depth - 2) / 2, zc + (hz.depth - 2) / 2, P.housingCap)
		box(m, Tx - (hz.width - 6) / 2, Tx + (hz.width - 6) / 2, top - 2, top, zc - (hz.depth - 5) / 2, zc + (hz.depth - 5) / 2, P.housingCap)
		local beacon = box(m, Tx - 1, Tx + 1, top, top + 2, zc - 1, zc + 1, L_BEACON)
		nightLight(beacon, BEACON_RED, 40, 2)
	end
	-- portal struts: a recessed beam between the cores' inner faces, two stepped fascias per x face
	for _, st in b.struts do
		local y0, y1 = st[1], st[2]
		local sct = b.sections[st[3]]
		local w, d = sct[3], sct[4]
		local core = LEG - (d - 2) / 2
		local pil = LEG - d / 2
		local half = w / 2 - b.strutInset
		box(m, Tx - half, Tx + half, y0, y1, bc.Z0 - core, bc.Z0 + core, P.strut)
		for _, cx in { -1, 1 } do
			box(m, Tx + cx * half, Tx + cx * (half + 0.5), y0 + 1, y1 - 1, bc.Z0 - pil, bc.Z0 + pil, P.fascia)
			box(m, Tx + cx * (half + 0.5), Tx + cx * (half + 1), y0 + 2, y1 - 2, bc.Z0 - pil, bc.Z0 + pil, P.fascia)
		end
	end
	-- the caisson under both legs (its long faces kept off the 4-stud column faces)
	local pr = b.pier
	local bx = pr.x / 2
	if onVoxelFace(Tx - bx) or onVoxelFace(Tx + bx) then
		bx -= 0.25
	end
	local bed = groundMin(Tx - bx, Tx + bx, bc.Z0 - pr.z / 2, bc.Z0 + pr.z / 2)
	box(m, Tx - bx, Tx + bx, bed - 4, pr.top - pr.cap, bc.Z0 - pr.z / 2, bc.Z0 + pr.z / 2, L_PIER)
	box(m, Tx - pr.x / 2 - 0.5, Tx + pr.x / 2 + 0.5, pr.top - pr.cap, pr.top, bc.Z0 - pr.z / 2 - 0.5, bc.Z0 + pr.z / 2 + 0.5, L_PIER_CAP)
	-- the cross beam carrying the deck between the legs (between the inner pilasters, into the cores)
	local D = b.deck
	local s = Tx + bc.H
	local half = bc.legHalfX - b.strutInset - 0.15 -- clear of the pilasters as the frame leans
	chordBox(m, bc.fine, chordAt(bc.fine, s), s - half, s + half, -D.slab - D.floorBeam.depth, -D.slab + 0.01, -bc.coreInner, bc.coreInner, P.steel)
end

-- ---- ends: approach, anchorages, abutment, plaque ---------------------------------------------
local function buildEnd(m: Model, bc: BCtx, sx: number)
	local b, H, P = bc.b, bc.H, bc.paint
	local D = b.deck
	local Z0 = bc.Z0
	local road = bc.roadEnd
	local fine, coarse = bc.fine, bc.coarse
	local slab = D.slab
	local sF = H + sx * bc.front -- station of the anchorage front face
	local sB = H + sx * bc.back
	local sP = H + sx * H -- pad edge
	local function lo(a: number, c: number): number
		return math.min(a, c)
	end
	local function hi(a: number, c: number): number
		return math.max(a, c)
	end
	local walkTop = D.walkway.top
	local railTop = walkTop + D.rail.h

	-- approach slab and markings, to the pad edge
	run(m, fine, lo(sF, sP), hi(sF, sP), -slab, 0, -D.roadwayHalf, D.roadwayHalf, L_ASPHALT, true)
	for _, sd in { -1, 1 } do
		run(m, coarse, lo(sF, sP), hi(sF, sP), -0.15, 0.05, sd * 0.2, sd * 0.6, L_LINE_Y)
		run(m, coarse, lo(sF, sP), hi(sF, sP), -0.15, 0.05, sd * 24, sd * 24.5, L_LINE_W)
	end
	do
		local a, c = lo(sF, sP), hi(sF, sP)
		for k = math.ceil((a - 12) / BRIDGE_DASH), math.floor((c - 12) / BRIDGE_DASH) do
			local sc = BRIDGE_DASH * k + 12
			-- a dash never runs onto the pad
			if sc >= a and sc < c and sc - 6 >= 0 and sc + 6 <= bc.path.length then
				for _, sd in { -1, 1 } do
					boxAt(m, fine, sc, 12, -0.15, 0.05, sd * 11.75, sd * 12.25, L_LINE_W)
				end
			end
		end
	end

	for _, sd in { -1, 1 } do
		local function wz(q: number): number
			return Z0 + sd * q
		end
		-- barrier and CarBarrier to the pad edge (the pad's kerb gap is the slab's |q| <= 33, so
		-- the barrier, the slab's edge, butts the pad's asphalt there with no notch)
		run(m, coarse, lo(sF, sP), hi(sF, sP), -slab, D.barrier.h, sd * D.barrier.z0, sd * D.barrier.z1, L_BARRIER)
		run(m, coarse, lo(sF, sP), hi(sF, sP), 0, 5, sd * D.barrier.z0, sd * (D.barrier.z0 + 1.6), L_COLLIDER)
		-- ledge between the barrier and the anchorage
		run(m, coarse, lo(sF, sB), hi(sF, sB), -slab, STRIP_TOP, sd * D.strip.z0, sd * bc.za, L_LEDGE)

		-- anchorage: inner and outer blocks, the portal sill and lintel, the cap
		local xF, xB = sx * bc.front, sx * bc.back
		local an = b.anchorage
		local bottom = groundMin(xF - sx * 2, xB, wz(bc.za), wz(bc.zo)) - 3
		local top = road + an.above - 1.5
		local pz0, pz1 = an.portal.z0, an.portal.z1
		box(m, xF, xB, bottom, top, wz(bc.za), wz(pz0), L_ANCHOR)
		box(m, xF, xB, bottom, top, wz(pz1), wz(bc.zo), L_ANCHOR)
		box(m, xF, xB, bottom, road + walkTop, wz(pz0), wz(pz1), L_ANCHOR)
		box(m, xF, xB, road + walkTop + an.portal.h, top, wz(pz0), wz(pz1), L_ANCHOR)
		box(m, xF - sx * 0.5, xB + sx * 0.5, top, road + an.above, wz(bc.za - 0.5), wz(bc.zo + 0.5), L_ANCHOR_CAP)

		-- approach walkway (solid to the ground), its rail, the mouth wall, bollards and CarBarriers
		local xM = sx * (H - MOUTH)
		local wq0, wq1 = D.walkway.z0, D.rail.z1
		local wBottom = groundMin(xB, xM, wz(wq0), wz(wq1)) - 1
		box(m, xB, xM, wBottom, road + walkTop, wz(wq0), wz(wq1), L_WALK)
		local span = math.abs(xM - xB)
		local nPost = math.max(1, math.ceil((span - 0.5) / 20))
		for i = 0, nPost do
			local x = xB + sx * (0.25 + (span - 0.5) * i / nPost)
			box(m, x - 0.25, x + 0.25, road + walkTop, road + railTop, wz(D.rail.z0), wz(D.rail.z1), P.rail)
		end
		for _, ob in { { 1.7, 2.1 }, { 3.4, 3.8 } } do
			box(m, xB + sx * 0.25, xM - sx * 0.25, road + walkTop + ob[1], road + walkTop + ob[2], wz(D.rail.z0 + 0.05), wz(D.rail.z1 - 0.05), P.rail)
		end
		local mBottom = groundMin(xM - sx * 1.5, xM, wz(D.barrier.z1), wz(wq0)) - 1
		box(m, xM - sx * 1.5, xM, mBottom, road + D.barrier.h, wz(D.barrier.z1), wz(wq0), L_WALL)
		for _, q in { 45.5, 49 } do
			box(m, xM - sx * 1.25, xM - sx * 0.25, road + walkTop, road + walkTop + 3, wz(q - 0.5), wz(q + 0.5), L_BOLLARD)
		end
		box(m, xM - sx * 1.6, xM, road - 2, road + 5, wz(D.barrier.z1), wz(wq1), L_COLLIDER)
	end

	-- abutment under the deck end: from inside the anchorage zone to past the ground lobe, its top
	-- on the chord from the anchorage front to its own front (on or just above the slab's bottom)
	do
		local s0 = sF - sx * 0.2
		local s1 = H + sx * bc.abutFront[sx]
		local x1 = sx * bc.abutFront[sx]
		local bottom = groundMin(sx * (bc.front + 0.2), x1 - sx * 6, Z0 - bc.za, Z0 + bc.za) - 3
		local pa = Vector3.new(s0 - H, RoadPath.heightAt(bc.path, s0), Z0)
		local pb = Vector3.new(s1 - H, RoadPath.heightAt(bc.path, s1), Z0)
		local v = pb - pa
		local ux = v.Unit
		if ux.X < 0 then
			ux = -ux
		end
		local uy = Vector3.new(-ux.Y, ux.X, 0)
		local ymid = (pa.Y + pb.Y) / 2
		local o0, o1 = bottom - ymid, -slab
		local c = (pa + pb) / 2 + uy * ((o0 + o1) / 2)
		emit(m, CFrame.fromMatrix(c, ux, uy), Vector3.new(v.Magnitude, o1 - o0, 2 * bc.za), L_ABUT)
	end

	-- plaque on the inner anchorage block's back face, on the right of traffic coming onto the bridge
	do
		local sd = -sx -- west end: traffic heads +x, its right is +z
		local xB = sx * bc.back
		local qc = (bc.za + D.walkway.z0) / 2
		local board = box(m, xB, xB + sx * 0.4, road + 3.5, road + 7.5, Z0 + sd * (qc - 4), Z0 + sd * (qc + 4), L_PLAQUE)
		plaqueGui(board, if sx > 0 then Enum.NormalId.Right else Enum.NormalId.Left, b.name, 60)
	end
end

-- ---- silhouettes ----------------------------------------------------------------------------
local GIRDER_PIECE = 300 -- studs: the longest silhouette truss girder piece

local function buildSilhouette(sil: Model, bc: BCtx)
	local b = bc.b
	local steel = bc.paint.shadeSteel
	local deck = shade(SHADE_DECK)
	local stone = shade(STONE)
	local LEG = b.legHalf
	for _, sx in { -1, 1 } do
		local Tx = sx * bc.T
		for _, sz in { -1, 1 } do
			local zc = bc.Z0 + sz * LEG
			for k, sct in b.sections do
				local y0, y1, w, d = sct[1], sct[2], sct[3], sct[4]
				local yb = if k == 1 then y0 + 0.3 else y0 - 0.7
				box(sil, Tx - (w - 2.6) / 2, Tx + (w - 2.6) / 2, yb, y1 - 1.3, zc - (d - 2.6) / 2, zc + (d - 2.6) / 2, steel)
			end
		end
		for _, st in b.struts do
			local sct = b.sections[st[3]]
			local half = sct[3] / 2 - b.strutInset - 0.3
			local core = LEG - (sct[4] - 2) / 2 - 0.3
			box(sil, Tx - half, Tx + half, st[1] + 0.3, st[2] - 0.3, bc.Z0 - core, bc.Z0 + core, steel)
		end
		-- pier body and the anchorage blocks
		local pr = b.pier
		box(sil, Tx - pr.x / 2 + 0.6, Tx + pr.x / 2 - 0.6, -6, pr.top - pr.cap - 0.3, bc.Z0 - pr.z / 2 + 0.3, bc.Z0 + pr.z / 2 - 0.3, stone)
		local xF, xB = sx * (bc.front + 0.3), sx * (bc.back - 0.3)
		local top = bc.roadEnd + b.anchorage.above - 1.5 - 0.3
		for _, sz in { -1, 1 } do
			box(sil, xF, xB, bc.roadEnd - 10, top, bc.Z0 + sz * (bc.za + 0.3), bc.Z0 + sz * (b.anchorage.portal.z0 - 0.3), stone)
			box(sil, xF, xB, bc.roadEnd - 10, top, bc.Z0 + sz * (b.anchorage.portal.z1 + 0.3), bc.Z0 + sz * (bc.zo - 0.3), stone)
		end
	end
	-- main and side cables: chords over 3 node intervals where the curvature lets a 1.8 rod stay
	-- inside the 3.5 cable, else 2
	local stepC = b.suspenderStep
	local N = math.floor(2 * bc.A / stepC + 0.5)
	local per = if bc.curv * (3 * stepC) ^ 2 / 9 + 0.9 < b.cableD / 2 - 0.05 then 3 else 2
	local breaks = { 0, bc.cableJT[1], bc.cableJT[2], N }
	for _, sd in { -1, 1 } do
		for r = 1, 3 do
			local j0, j1 = breaks[r], breaks[r + 1]
			local j = j0
			while j < j1 do
				local jn = math.min(j1, j + per)
				rod(sil, cableNode(bc, j, sd), cableNode(bc, jn, sd), 1.8, steel)
				j = jn
			end
		end
	end
	-- deck: one box per grade and three per crest, inside the slab
	local path = bc.path
	local pvS, pvL = path.pvS, path.pvL
	local cuts: { number } = { 0 }
	for i = 2, #pvS - 1 do
		if pvL[i] > 200 then
			local a, c = pvS[i] - pvL[i] / 2, pvS[i] + pvL[i] / 2
			for k = 0, 3 do
				table.insert(cuts, a + (c - a) * k / 3)
			end
		else
			table.insert(cuts, pvS[i])
		end
	end
	table.insert(cuts, path.length)
	table.sort(cuts)
	for i = 1, #cuts - 1 do
		local s0, s1 = cuts[i], cuts[i + 1]
		if s1 - s0 > 1 then
			local pa = Vector3.new(s0 - bc.H, RoadPath.heightAt(path, s0), bc.Z0)
			local pb = Vector3.new(s1 - bc.H, RoadPath.heightAt(path, s1), bc.Z0)
			local v = pb - pa
			local ux = v.Unit
			local uy = Vector3.new(-ux.Y, ux.X, 0)
			emit(sil, CFrame.fromMatrix((pa + pb) / 2 + uy * -1.5, ux, uy), Vector3.new(v.Magnitude - 0.6, 2.2, 2 * (b.deck.roadwayHalf - 0.5)), deck)
			-- the stiffening truss as two solid girders inside the chords (read from afar as the
			-- deck's full depth, not a 2-stud plate)
			local T = b.deck.truss
			local gh = T.top + T.bottom - 0.6
			local go = (T.top - 0.3 + -T.bottom + 0.3) / 2
			-- in pieces of at most GIRDER_PIECE, each shown only where the real lattice is culled
			-- (IslandFX: past TRUSS_SHOW_BEYOND at Automatic quality, past the streamed radius at
			-- high quality), so no plate shows through the lattice and no far span goes bare
			local len = v.Magnitude
			local np = math.max(1, math.ceil(len / GIRDER_PIECE))
			for k = 0, np - 1 do
				local c = pa + v * ((k + 0.5) / np)
				for _, sd in { -1, 1 } do
					local q = sd * (T.z0 + T.z1) / 2
					local g = emit(sil, CFrame.fromMatrix(c + uy * go + Vector3.new(0, 0, q), ux, uy), Vector3.new(len / np - 0.6, gh, T.z1 - T.z0 - 0.6), steel)
					g:SetAttribute("TrussShade", true)
				end
			end
		end
	end
end

local SHOW_BEYOND = 450

local function buildBridge(parent: Instance, silhouettes: Instance, b: Island.SuspensionBridge)
	local bc = bridgeCtx(b)
	local root = model(parent, b.id == "windward" and "WindwardBridge" or (b.name:gsub(" ", "")), nil)
	root:SetAttribute("HousingBottom", bc.housingBottom)
	root:SetAttribute("AbutmentWest", -bc.abutFront[-1])
	root:SetAttribute("AbutmentEast", bc.abutFront[1])
	local atomic = Enum.ModelStreamingMode.Atomic
	buildEnd(model(root, "EndWest", atomic), bc, -1)
	-- sections between the anchorage fronts, cut at every sectionLength from each tower
	local xs: { number } = { -bc.front }
	local k = -20
	while k <= 20 do
		local x = -bc.T + b.sectionLength * k
		if math.abs(x) < bc.front - 1 then
			table.insert(xs, x)
		end
		k += 1
	end
	table.insert(xs, bc.front)
	table.sort(xs)
	for i = 1, #xs - 1 do
		buildSection(model(root, ("Section%02d"):format(i), atomic), bc, xs[i], xs[i + 1])
		if math.abs(xs[i + 1] + bc.T) < 1e-6 then
			buildTower(model(root, "TowerWest", atomic), bc, -1)
		elseif math.abs(xs[i + 1] - bc.T) < 1e-6 then
			buildTower(model(root, "TowerEast", atomic), bc, 1)
		end
	end
	buildEnd(model(root, "EndEast", atomic), bc, 1)
	local sil = model(silhouettes, root.Name, Enum.ModelStreamingMode.Persistent)
	-- a client at Automatic graphics quality culls the bridge's small parts from about 540, well
	-- inside the streamed radius, so the bridge silhouette shows from SHOW_BEYOND of the camera on
	-- (IslandFX) rather than only past the streamed radius; it lies inside the real bridge's parts
	sil:SetAttribute("ShowBeyond", SHOW_BEYOND)
	CollectionService:AddTag(sil, "IslandSilhouette")
	buildSilhouette(sil, bc)
end

-- ---------------------------------------------------------------------------------------------
-- Kestrel Gorge Arch
-- ---------------------------------------------------------------------------------------------
local ARCH_HALF = 16 -- asphalt half width (the coast class width / 2)
local ARCH_KERB = 1.5
local PARAPET = { q0 = 17.5, q1 = 19.5, h = 2.5 }
local PYLON = { len = 8, q1 = 21.5, h = 7 }
local ABUT_Q = 21.5
local GIRDER = { q = 12, half = 2.2, depth = 3 } -- under the slab, over the ribs
local RIB_WIDTHS = { 3.9, 4.1 } -- alternate, so neighbouring segments never share a face plane
local COLUMN = 3

local function buildArch(parent: Instance)
	local K = Island.KestrelArch
	local path = RoadPath.get(K.road)
	assert(path ~= nil, "Bridges: no road " .. K.road)
	local s0, s1 = 0, 0
	for _, st in path.structures do
		if st.kind == "arch" then
			s0, s1 = st.s0, st.s1
		end
	end
	assert(s1 > s0, "Bridges: the coast road has no arch structure")
	local half = path.width / 2
	local kerbQ = half + ARCH_KERB
	assert(math.abs(half - ARCH_HALF) < 1e-6 and math.abs(RoadPath.halfAt(path, s0) - kerbQ) < 1e-6, "Bridges: arch deck width")
	local ch = chainOf(path, stationsOf(path, s0, s1, {}, fineChord, 64))
	local root = model(parent, "KestrelGorgeArch", nil)
	local deck = model(root, "Deck", Enum.ModelStreamingMode.Atomic)
	local arch = model(root, "Arch", Enum.ModelStreamingMode.Atomic)
	local slab = 3

	-- the plan is straight across the gorge: z along +z at x = K.x
	local _, zS = RoadPath.planAt(path, s0)
	local function sOf(z: number): number
		return s0 + (z - zS)
	end
	local function roadAt(z: number): number
		return RoadPath.surfaceY(path, sOf(z), 0)
	end

	-- slab, kerbs, parapets, pylons, CarBarriers, centre dashes
	run(deck, ch, s0, s1, -slab, 0, -half, half, L_ASPHALT, true)
	for _, sd in { -1, 1 } do
		run(deck, ch, s0, s1, -slab, 0, sd * half, sd * kerbQ, L_KERB, true)
		run(deck, ch, s0 + PYLON.len, s1 - PYLON.len, -slab, PARAPET.h, sd * PARAPET.q0, sd * PARAPET.q1, L_PARAPET)
		run(deck, ch, s0, s1, 0, 5, sd * PARAPET.q0, sd * (PARAPET.q0 + 1.6), L_COLLIDER)
		for _, e in { { s0, s0 + PYLON.len }, { s1 - PYLON.len, s1 } } do
			local i = chordAt(ch, (e[1] + e[2]) / 2)
			chordBox(deck, ch, i, e[1], e[2], -slab, PYLON.h, sd * PARAPET.q0, sd * PYLON.q1, L_PYLON)
			chordBox(deck, ch, i, e[1] + 0.6, e[2] - 0.6, PYLON.h, PYLON.h + 0.6, sd * (PARAPET.q0 + 0.4), sd * (PYLON.q1 - 0.4), L_PYLON_LIGHT)
		end
	end
	for k = math.ceil((s0 - 6) / 24), math.floor((s1 - 18) / 24) do
		local sc = 24 * k + 12
		if sc - 6 >= s0 and sc + 6 <= s1 then
			boxAt(deck, ch, sc, 12, -0.15, 0.05, -0.25, 0.25, L_LINE_W)
		end
	end
	-- plaques on the pylons' road faces, on the right of traffic coming onto the arch
	-- (heading +z the right is -x: q > 0)
	for _, e in { { s0, 1, Enum.NormalId.Front }, { s1, -1, Enum.NormalId.Back } } do
		local se = e[1] :: number
		local sd = e[2] :: number
		local sA, sB = se + 1, se + PYLON.len - 1
		if sd < 0 then
			sA, sB = se - PYLON.len + 1, se - 1
		end
		local board = chordBox(deck, ch, chordAt(ch, (sA + sB) / 2), sA, sB, 2, 6, sd * (PARAPET.q0 - 0.2), sd * (PARAPET.q0 + 0.2), L_PLAQUE)
		plaqueGui(board, e[3] :: Enum.NormalId, "Kestrel Gorge Arch", 50)
	end

	-- abutments at both ends (inside the arch stations: the roads builder's abutments stand under
	-- its own road beyond s0 and s1 and butt these), girders between them, cross beams on the
	-- column lines
	local abS0, abS1 = s0, s0 + PYLON.len + 0.5
	local abN0, abN1 = s1 - PYLON.len - 0.5, s1
	-- Each is a block with vertical faces (so its end butts the roads builder's abutment flat at s0
	-- and s1, however tall it is), topped per chord piece by a wedge up to the slab's bottom
	-- (both ends lie on straight grades, so today that is one chord and one wedge each).
	for _, ab in { { abS0, abS1 }, { abN0, abN1 } } do
		local a, c = ab[1], ab[2]
		local pieces: { { number } } = {} -- {z0, z1, y at z0, y at z1} of the slab bottom
		local i0, i1 = chordAt(ch, a + 1e-6), chordAt(ch, c - 1e-6)
		for i = i0, i1 do
			local f = ch.f[i]
			local sA, sB = math.max(a, f.sa), math.min(c, f.sb)
			local zA, zB = zS + (sA - s0), zS + (sB - s0)
			local p0 = chordPoint(f, sA, -slab, 0)
			local grade = f.d.Y / f.d.Z
			table.insert(pieces, { zA, zB, p0.Y + grade * (zA - p0.Z), p0.Y + grade * (zB - p0.Z) })
		end
		local za, zc = zS + (a - s0), zS + (c - s0)
		local yLo = math.huge
		for _, pc in pieces do
			yLo = math.min(yLo, pc[3], pc[4])
		end
		local bottom = groundMin(K.x - ABUT_Q, K.x + ABUT_Q, za - 4, zc + 4) - 3
		box(arch, K.x - ABUT_Q, K.x + ABUT_Q, bottom, yLo, za, zc, L_ARCH_ABUT)
		for _, pc in pieces do
			local y0 = math.min(pc[3], pc[4])
			if y0 - yLo > 1e-3 then
				box(arch, K.x - ABUT_Q, K.x + ABUT_Q, yLo, y0, pc[1], pc[2], L_ARCH_ABUT)
			end
			local h = math.abs(pc[4] - pc[3])
			if h > 1e-3 then
				-- the wedge's full back face at the high end
				local turn = if pc[4] > pc[3] then CFrame.new() else CFrame.Angles(0, math.pi, 0)
				local cf = CFrame.new(K.x, y0 + h / 2, (pc[1] + pc[2]) / 2) * turn
				emitWedge(arch, cf, Vector3.new(2 * ABUT_Q, h, pc[2] - pc[1]), L_ARCH_ABUT)
			end
		end
	end
	for _, sd in { -1, 1 } do
		local o0, o1 = -slab - GIRDER.depth, -slab
		run(arch, ch, atFace(ch, abS1, o0, o1, 1, true), atFace(ch, abN0, o0, o1, -1, true), o0, o1, sd * (GIRDER.q - GIRDER.half), sd * (GIRDER.q + GIRDER.half), L_GIRDER)
	end

	-- ribs: parabolas through the springings, crown crownBelowDeck under the road
	local depth, every = K.rib.depth, K.spandrelEvery
	local ribJoints: { { number } } = {}
	local ribY: { (number) -> number } = {}
	for r = 1, #K.ribX do
		local xr = K.x + K.ribX[r]
		local za, zb = K.springZ[r][1], K.springZ[r][2]
		local zm, hwz = (za + zb) / 2, (zb - za) / 2
		local yc = roadAt(zm) - K.crownBelowDeck - depth / 2
		local rise = yc - K.springY
		local function y(z: number): number
			return K.springY + rise * (1 - ((z - zm) / hwz) ^ 2)
		end
		ribY[r] = y
		local joints: { number } = {}
		local kMax = math.floor((hwz - 4) / every)
		for k = -kMax, kMax do
			table.insert(joints, zm + every * k)
		end
		ribJoints[r] = joints
		local zs = { za }
		for _, z in joints do
			table.insert(zs, z)
		end
		table.insert(zs, zb)
		for i = 1, #zs - 1 do
			local a = Vector3.new(xr, y(zs[i]), zs[i])
			local c = Vector3.new(xr, y(zs[i + 1]), zs[i + 1])
			local v = c - a
			local ux = v.Unit
			local uy = Vector3.new(0, ux.Z, -ux.Y)
			emit(arch, CFrame.fromMatrix((a + c) / 2, ux, uy), Vector3.new(v.Magnitude, depth, RIB_WIDTHS[(i % 2) + 1]), L_RIB)
		end
		-- collars on the joints' bisectors
		for i = 2, #zs - 1 do
			local p = Vector3.new(xr, y(zs[i]), zs[i])
			local da = (p - Vector3.new(xr, y(zs[i - 1]), zs[i - 1])).Unit
			local db = (Vector3.new(xr, y(zs[i + 1]), zs[i + 1]) - p).Unit
			local ux = (da + db).Unit
			local uy = Vector3.new(0, ux.Z, -ux.Y)
			emit(arch, CFrame.fromMatrix(p, ux, uy), Vector3.new(1.2, depth + 1, 4.8), L_COLLAR)
		end
		-- skewbacks sunk into the gorge walls
		local sk = K.skewback
		box(arch, xr - sk.x / 2, xr + sk.x / 2, K.springY - sk.y / 2, K.springY + sk.y / 2, za - sk.intoWall, za - sk.intoWall + sk.z, L_SKEW)
		box(arch, xr - sk.x / 2, xr + sk.x / 2, K.springY - sk.y / 2, K.springY + sk.y / 2, zb + sk.intoWall - sk.z, zb + sk.intoWall, L_SKEW)
		-- spandrel columns from the rib to the girder, and the crown fill near the crown
		for k = -kMax, kMax do
			if math.abs(k) >= 2 then
				local z = zm + every * k
				box(arch, xr - COLUMN / 2, xr + COLUMN / 2, y(z), roadAt(z) - slab - GIRDER.depth + 0.5, z - COLUMN / 2, z + COLUMN / 2, L_COLUMN)
			end
		end
		local dzF = every
		local slopeF = 2 * rise * dzF / (hwz * hwz)
		local fillBottom = ((yc - depth / 2) + (y(zm + dzF) + depth / 2 * math.sqrt(1 + slopeF * slopeF))) / 2
		box(arch, xr - 1.8, xr + 1.8, fillBottom, roadAt(zm) - slab - GIRDER.depth + 0.5, zm - dzF, zm + dzF, L_FILL)
	end
	-- struts between the ribs at the crown and every second joint, collar to collar
	if #K.ribX == 2 then
		local xa, xc = K.x + K.ribX[1] + 2.4, K.x + K.ribX[2] - 2.4
		local ja, jc = ribJoints[1], ribJoints[2]
		local mid = (#ja + 1) // 2
		for _, off in { -4, -2, 0, 2, 4 } do
			local ia, ic = mid + off, mid + off
			if ja[ia] and jc[ic] then
				local z = (ja[ia] + jc[ic]) / 2
				local y = (ribY[1](ja[ia]) + ribY[2](jc[ic])) / 2
				box(arch, math.min(xa, xc), math.max(xa, xc), y - 1.2, y + 1.2, z - 0.4, z + 0.4, L_RIBSTRUT)
			end
		end
	end
	-- deck cross beams between the girders on the column lines
	local zmA = (K.springZ[1][1] + K.springZ[1][2] + K.springZ[#K.springZ][1] + K.springZ[#K.springZ][2]) / 4
	local kMaxA = math.floor(((K.springZ[1][2] - K.springZ[1][1]) / 2 - 4) / every)
	for k = -kMaxA, kMaxA do
		local s = sOf(zmA + every * k)
		if s > abS1 + 1 and s < abN0 - 1 then
			boxAt(arch, ch, s, 1.5, -slab - GIRDER.depth + 0.5, -slab, -(GIRDER.q - GIRDER.half), GIRDER.q - GIRDER.half, L_XBEAM)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Entry point
-- ---------------------------------------------------------------------------------------------
function Bridges.build(parent: Instance, silhouettes: Instance, sliceMs: number): Model
	counts.parts, counts.lights, counts.guis, counts.shades = 0, 0, 0, 0
	sliceBudget = sliceMs or 0
	sliceT0 = os.clock()
	local root = Instance.new("Model")
	root.Name = "Bridges"
	root.Parent = parent
	-- nearest the hub first
	local order = table.clone(Island.Bridges)
	table.sort(order, function(a, c)
		return math.abs(a.axisZ) < math.abs(c.axisZ)
	end)
	for _, b in order do
		buildBridge(root, silhouettes, b)
	end
	buildArch(root)
	root:SetAttribute("SilhouetteParts", counts.shades)
	return root
end

return Bridges
