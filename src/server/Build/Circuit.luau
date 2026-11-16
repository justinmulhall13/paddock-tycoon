--!strict
-- The central Grand Prix circuit, built into the World model by WorldHub.build(): turf runoff,
-- the racing surface with the chequered line, edge lines and grid boxes, kerbs, gravel traps,
-- barriers (concrete walls with catch fences along the perimeter, armco inside, tyre walls at the
-- big stops) with invisible CarBarrier colliders, the pit lane, pit wall and pit building with the
-- six team garages, the start gantry and its race lights, grandstands, two footbridges, the LAP
-- RECORD board, marshal posts, sector and braking boards and the night-race lighting (floodlight
-- masts round the lap, floodlight banks on the grandstand and pit building roofs and along the pit
-- wall, masts on the pit lane bends, seat lights under the grandstand roofs, one ceiling light
-- across the garages). Every light is a NightLight (on only at night, see Controllers/DayNight).
--
-- Surfaces follow the exact fillet geometry of Config/Circuit (straights and true arcs), so every
-- strip tiles edge-to-edge; raised paint and kerbs sit at least 0.1 above what they cover. The
-- AI/timing path (CircuitPath) is a spline through the same layout and stays within ~0.1 stud.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Circuit = require(Shared.Config.Circuit)
local CircuitPath = require(Shared.Track.CircuitPath)
local Teams = require(Shared.Config.Teams)
local World = require(Shared.Config.World)
local Palette = require(script.Parent.Palette)
local Decor = require(script.Parent.Decor)

local CircuitBuild = {}

type Props = Geometry.PartProps

local SY = Circuit.SURFACE_Y
local HW = Circuit.WIDTH / 2
local TURF_Y = 0.3 -- grass runoff / infield ground top
local GRAVEL_Y = 0.42
local KERB_W = 3
local KERB_TOP = SY + 0.15
local LINE_IN, LINE_OUT = HW - 1.0, HW - 0.2 -- white edge line, inset from the edge
local PAINT_TOP = SY + 0.1
local LANE = Circuit.Pit
local LANE_HALF = LANE.width / 2
local LANE_Y = LANE.surfaceY
local LANE_WALL = LANE_HALF + 1.5 -- lane centre -> right-hand lane wall line
local PIT_WALL = LANE_HALF + 2 -- lane centre -> pit wall centreline (track side)
local PIT_WALL_H = 3.6 -- straight pit wall height
local PADDOCK_Y = 0.45 -- paddock apron top behind the pit building
local MAX_PIECE = 100 -- longest single part along a strip, wall or rail
local BASE_OFF = HW + Circuit.BARRIER_STRAIGHT
local RAMP = 30
local TITLE = "PADDOCK GRAND PRIX"

local SMOOTH = Enum.Material.SmoothPlastic
local UP_AXIS = Vector3.new(0, 1, 0)
local WHITE = Color3.fromRGB(236, 238, 240)
local INK = Color3.fromRGB(24, 26, 30)
local GOLD = Color3.fromRGB(222, 182, 64)
local STEEL = Color3.fromRGB(46, 48, 54)
local LANE_ASPHALT = Color3.fromRGB(62, 62, 66)
local LIGHT_OFF = Color3.fromRGB(70, 6, 6)
local GLASS = Color3.fromRGB(150, 196, 220)

local function P(parent: Instance, size: Vector3, cf: CFrame, props: Props): Part
	return Geometry.part(parent, size, cf, props)
end

local function vcyl(parent: Instance, h: number, d: number, pos: Vector3, props: Props): Part
	return Geometry.cylinder(parent, h, d, CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90)), props)
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z)
end

local function nightLight(class: string, parent: Instance, props: { [string]: any }): Light
	local l = Instance.new(class) :: Light
	l.Name = "NightLight"
	l.Shadows = false
	for k, v in props do
		(l :: any)[k] = v
	end
	l.Parent = parent
	CollectionService:AddTag(l, "NightLight")
	return l
end

local function neon(part: BasePart)
	CollectionService:AddTag(part, "NightNeon")
end

-- ─────────────────────────────── floodlight banks ───────────────────────────────
-- Night-race floodlights. Each bank is a steel frame with a visor and one long lens; a single
-- SurfaceLight on the lens lights the whole bank's width. Lights are NightLights (on only at night,
-- Controllers/DayNight fades them with the workspace attribute Night), Shadows off, Range at the
-- Roblox cap of 60; lenses are NightNeon (frosted plastic by day).
local FLOOD = Color3.fromRGB(255, 244, 226)
local LENS = Color3.fromRGB(255, 250, 238)
local LAMP_RANGE = 60
local STAND_FLOOD_GLOW = 6 -- grandstand roof banks (the start/finish straight, the chicane)
local STAND_SEAT_GLOW = 1.5 -- seat strip under each grandstand roof
local PIT_ROOF_GLOW = 4 -- pit building roof banks (pit lane and the pit-side half of the straight)
local MAST_ANGLE = 170 -- beam spread of the track banks (SurfaceLight Angle)

-- Every bank built so far (its lens as a segment and the way it faces), for the coverage pass.
type Bank = { a: Vector3, b: Vector3, face: Vector3 }
local banks: { Bank } = {}

-- Bank centred at `cf`, beam along cf's LookVector (tilt the CFrame to aim it). Frame 3.2 x 1.2;
-- the visor sits 0.1 into the frame top and 0.2 past its ends, the lens (local y -1.0 .. 0.8) 0.1
-- proud of the frame front and 0.4 inside its ends, so no two faces share a plane.
local function lampBank(parent: Instance, cf: CFrame, width: number, brightness: number, angle: number): Part
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LampFrame" }
	P(parent, Vector3.new(width, 3.2, 1.2), cf, steel)
	P(parent, Vector3.new(width + 0.4, 0.2, 1.8), cf * CFrame.new(0, 1.6, -0.4), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LampVisor" })
	local lens = P(parent, Vector3.new(width - 0.8, 1.8, 0.2), cf * CFrame.new(0, -0.1, -0.6), {
		Color = LENS,
		Material = Enum.Material.Neon,
		CastShadow = false,
		CanQuery = false,
		Name = "LampLens",
	})
	neon(lens)
	nightLight("SurfaceLight", lens, { Face = Enum.NormalId.Front, Angle = angle, Range = LAMP_RANGE, Brightness = brightness, Color = FLOOD })
	local half = lens.CFrame.RightVector * ((width - 0.8) / 2)
	table.insert(banks, { a = lens.Position - half, b = lens.Position + half, face = lens.CFrame.LookVector })
	return lens
end

-- True when `p` is within `reach` of some bank's lens and in front of it.
local function bankLit(p: Vector3, reach: number): boolean
	for _, k in banks do
		local ab = k.b - k.a
		local t = math.clamp((p - k.a):Dot(ab) / math.max(ab:Dot(ab), 1e-6), 0, 1)
		local v = p - (k.a + ab * t)
		if v.Magnitude < reach and v:Dot(k.face) > 0 then
			return true
		end
	end
	return false
end

-- Where a vertical post under bank `cf` (tilted 0-90 degrees) meets it, `along` studs from the
-- bank's centre: the post's top face sits inside the frame's lower back, below the lens's bottom
-- edge (a 0.4 post clears it at any tilt), so the post never crosses the lens.
local function bankPostTop(cf: CFrame, along: number): Vector3
	return (cf * CFrame.new(along, -1.3, 0)).Position
end

-- A 0.4 steel post from `footY` (0.1 into what it stands on) up into bank `cf`.
local function bankPost(parent: Instance, cf: CFrame, along: number, footY: number)
	local topP = bankPostTop(cf, along)
	P(parent, Vector3.new(0.4, topP.Y - footY, 0.4), CFrame.new(topP.X, (topP.Y + footY) / 2, topP.Z), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LampPost" })
end

-- Floodlight mast standing at `base` (a point on the ground, -Z toward what it lights): concrete
-- footing, steel mast to `top`, a boom reaching `reach` forward with a crossarm across its tip and
-- the bank hung from the crossarm, tilted to aim `aim` studs (horizontally) beyond the bank at the
-- racing surface. Boom top 0.1 under the mast cap; crossarm top and bottom 0.2 / 0.1 off the
-- boom's; the bank's tilted top back edge runs along the crossarm's axis.
local function floodMast(parent: Instance, base: CFrame, top: number, reach: number, width: number, brightness: number, aim: number)
	local steel = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "MastBoom" }
	P(parent, Vector3.new(3.6, 1.2, 3.6), base * CFrame.new(0, 0.2, 0), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "MastFoot" })
	vcyl(parent, top - 0.7, 1.2, (base * CFrame.new(0, (top + 0.7) / 2, 0)).Position, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "FloodMast" })
	P(parent, Vector3.new(0.8, 0.8, reach + 0.9), base * CFrame.new(0, top - 0.5, (0.9 - reach) / 2), steel)
	local armY = top - 0.65
	P(parent, Vector3.new(width - 2, 0.7, 0.7), base * CFrame.new(0, armY, -reach), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "MastArm" })
	local t = math.rad(math.clamp(math.deg(math.atan((armY - 2 - SY) / math.max(aim, 1))), 20, 60))
	local yc = armY - (1.6 * math.cos(t) + 0.6 * math.sin(t))
	local zc = -reach + (1.6 * math.sin(t) - 0.6 * math.cos(t))
	lampBank(parent, base * CFrame.new(0, yc, zc) * CFrame.Angles(-t, 0, 0), width, brightness, MAST_ANGLE)
end

local function model(name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	return m
end

-- A long sign band (fascia, wall) split into abutting pieces of at most `seg` studs, each with
-- its own label: one very long SurfaceGui renders blurred or not at all. `cf` is the band
-- centre with local X along it; `texts` cycle along the pieces.
type LabelOpts = { pps: number?, glow: boolean?, bg: Color3? }
local function signBand(parent: Instance, cf: CFrame, length: number, height: number, depth: number, props: Props, face: Enum.NormalId, texts: { string }, color: Color3, opts: LabelOpts, seg: number)
	local n = math.max(1, math.ceil(length / seg))
	local w = length / n
	for k = 0, n - 1 do
		local piece = P(parent, Vector3.new(w, height, depth), cf * CFrame.new(-length / 2 + (k + 0.5) * w, 0, 0), props)
		Decor.label(piece, face, texts[(k % #texts) + 1], color, { pps = opts.pps, glow = opts.glow, bg = opts.bg })
	end
end

-- ─────────────────────────────── exact layout ───────────────────────────────
-- Stations walk the lap from the start line: both ends of every straight and every 6 degrees
-- round every arc. `arc` is the corner index for stations on an arc (0 for straight-only ends).
type Station = { pos: Vector3, right: Vector3, fwd: Vector3, d: number, arc: number }
type Span = {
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
	info: Circuit.CornerInfo?,
}

local stationCache: { Station }? = nil
local spanCache: { Span }? = nil
local lapLength = 0

local function layout(): ({ Station }, { Span })
	local sc, pc = stationCache, spanCache
	if sc and pc then
		return sc, pc
	end
	local corners = CircuitPath.corners()
	local list: { Station } = {}
	local spans: { Span } = {}
	local function push(pos: Vector3, right: Vector3, arc: number)
		local last = list[#list]
		local d = if last then last.d + (pos - last.pos).Magnitude else 0
		table.insert(list, { pos = pos, right = right, fwd = UP_AXIS:Cross(right), d = d, arc = arc })
	end
	local x0, z0 = Circuit.START[1], Circuit.START[2]
	push(Vector3.new(x0, SY, z0), Vector3.zAxis, 0)
	push(Vector3.new(x0 + 2, SY, z0), Vector3.zAxis, 0) -- far edge of the chequered band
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
			info = Circuit.Corners[c.index],
		})
	end
	push(Vector3.new(x0 - 2, SY, z0), Vector3.zAxis, 0) -- near edge of the chequered band
	lapLength = list[#list].d + (list[1].pos - list[#list].pos).Magnitude
	for i, s in spans do
		local prev = spans[((i - 2) % #spans) + 1]
		local nxt = spans[(i % #spans) + 1]
		s.before = (s.d0 - prev.d1) % lapLength
		s.after = (nxt.d0 - s.d1) % lapLength
	end
	stationCache, spanCache = list, spans
	return list, spans
end

-- Position / right / forward on the exact centreline at lap distance d.
local function at(d: number): (Vector3, Vector3, Vector3)
	local list = layout()
	d %= lapLength
	local n = #list
	for i = 1, n do
		local a, b = list[i], list[(i % n) + 1]
		local db = if i == n then lapLength else b.d
		if d <= db then
			local u = if db > a.d then (d - a.d) / (db - a.d) else 0
			local right = a.right:Lerp(b.right, u).Unit
			return a.pos:Lerp(b.pos, u), right, UP_AXIS:Cross(right)
		end
	end
	return list[1].pos, list[1].right, list[1].fwd
end

-- Exact quad between two stations' lateral offsets, top at `top`, extruded `thick` downward.
-- Long straight segments are split into pieces of at most MAX_PIECE studs.
local function strip(parent: Instance, a: Station, b: Station, o1: number, o2: number, top: number, thick: number, props: Props)
	local lift = Vector3.new(0, top - SY, 0)
	local n = math.max(1, math.ceil((b.pos - a.pos).Magnitude / MAX_PIECE))
	for k = 0, n - 1 do
		local u0, u1 = k / n, (k + 1) / n
		local pa, pb = a.pos:Lerp(b.pos, u0), a.pos:Lerp(b.pos, u1)
		local ra, rb = a.right:Lerp(b.right, u0).Unit, a.right:Lerp(b.right, u1).Unit
		Geometry.quad(parent, pa + ra * o1 + lift, pa + ra * o2 + lift, pb + rb * o2 + lift, pb + rb * o1 + lift, thick, props)
	end
end

-- Exact ring sector [r1, r2] x [t1, t2] round a corner centre (one trapezoid).
local function sector(parent: Instance, centre: Vector3, r1: number, r2: number, t1: number, t2: number, top: number, thick: number, props: Props)
	local function pt(r: number, t: number): Vector3
		return Vector3.new(centre.X + math.cos(t) * r, top, centre.Z + math.sin(t) * r)
	end
	Geometry.quad(parent, pt(r1, t1), pt(r2, t1), pt(r2, t2), pt(r1, t2), thick, props)
end

-- Rectangle along a straight from p (centreline point) for `len` studs along fwd, lateral [o1, o2].
local function band(parent: Instance, p: Vector3, fwd: Vector3, right: Vector3, len: number, o1: number, o2: number, top: number, thick: number, props: Props)
	local a = Vector3.new(p.X, top, p.Z)
	local b = a + fwd * len
	Geometry.quad(parent, a + right * o1, a + right * o2, b + right * o2, b + right * o1, thick, props)
end

-- Horizontal distance to the lap centreline (math.huge beyond `radius`).
local function trackDist(p: Vector3, radius: number): number
	local d = CircuitPath.distance(Vector3.new(p.X, SY, p.Z), radius)
	return d
end

local laneFrames = CircuitPath.pitLane
local function laneDist(p: Vector3): (number, number)
	if p.Z > -120 or p.Z < -330 or p.X < -700 or p.X > 600 then
		return math.huge, 0
	end
	local best, bi = math.huge, 0
	for i, f in laneFrames() do
		local dx, dz = f.position.X - p.X, f.position.Z - p.Z
		local d = dx * dx + dz * dz
		if d < best then
			best, bi = d, i
		end
	end
	return math.sqrt(best), bi
end

-- ─────────────────────────────── turf ───────────────────────────────
local function turf(parent: Model)
	-- grass runoff and infield ground between the promenades; the racing surface, gravel and
	-- paving all sit proud of it. Split at x = -20 so no seam lines up with the island lawn
	-- (x = 10) or the quay (x = 0) seams.
	local half = 1040
	local z = 380
	for _, r in { { -half, -20 }, { -20, half } } do
		local p = P(parent, Vector3.new(r[2] - r[1], 1, 2 * z), CFrame.new((r[1] + r[2]) / 2, TURF_Y - 0.5, 0), {
			Color = Palette.Grass,
			Material = Enum.Material.Grass,
			Name = "Turf",
		})
		p:SetAttribute("Grip", 0.55)
	end
end

-- ─────────────────────────────── racing surface ───────────────────────────────
local function surface(parent: Model)
	local list, spans = layout()
	local n = #list
	-- Outer asphalt edge on an arc: each strip's edge is a chord between stations, so mid-way it
	-- sags inside the true edge. Under the outside exit kerb (the last 45 % of the arc, built on
	-- the true arc) that would leave a sliver of turf showing, so there the strip's outer
	-- corners move out until the chord's midpoint reaches the arc (+0.05); the kerb covers them.
	local function outerReach(a: Station, b: Station): (number, number)
		if a.arc == 0 or a.arc ~= b.arc then
			return HW, HW
		end
		local s = spans[a.arc]
		local u = (b.d - s.d0) / math.max(1e-6, s.d1 - s.d0)
		if u <= 0.55 then
			return HW, HW
		end
		local half = math.acos(math.clamp(a.right:Dot(b.right), -1, 1)) / 2
		local reach = (s.radius + HW) / math.cos(half) - s.radius + 0.05
		-- the outside of a right-hander (centre on the right) is the left (-) side
		if s.turn > 0 then
			return reach, HW
		end
		return HW, reach
	end
	local asphalt = { Color = Palette.Asphalt, Material = Enum.Material.Asphalt, Name = "Surface" }
	local line = { Color = Palette.Line, Material = SMOOTH, CanQuery = false, CanCollide = false, Name = "EdgeLine" }
	for i = 1, n do
		local a, b = list[i], list[(i % n) + 1]
		if i == 1 or i == n then
			-- chequered band: 11 squares across, one row per 2-stud segment
			local cols = 11
			local cw = Circuit.WIDTH / cols
			local row = if i == 1 then 1 else 0
			for c = 0, cols - 1 do
				local black = (c + row) % 2 == 0
				strip(parent, a, b, -HW + c * cw, -HW + (c + 1) * cw, SY, 1, {
					Color = if black then Palette.Black else Palette.White,
					Material = SMOOTH,
					Name = "Chequer",
				})
			end
		else
			local left, right = outerReach(a, b)
			strip(parent, a, b, -left, right, SY, 1, asphalt)
		end
		for _, s in { -1, 1 } do
			strip(parent, a, b, s * LINE_IN, s * LINE_OUT, PAINT_TOP, 0.1, line)
		end
		if i % 40 == 0 then
			task.wait()
		end
	end
	for _, p in parent:GetDescendants() do
		if p:IsA("BasePart") and p.Name ~= "EdgeLine" then
			p:SetAttribute("Surface", "Asphalt")
		end
	end
end

-- 12 painted grid boxes (2 per row, staggered) with their numbers.
local function grid(parent: Model)
	local g = Circuit.Grid
	local paint = { Color = Palette.Line, Material = SMOOTH, CanQuery = false, CanCollide = false, CastShadow = false, Name = "GridBox" }
	for i = 1, g.slots do
		local slot = CircuitPath.gridSlot(i)
		local front = slot * CFrame.new(0, 0, -g.carBack) -- front bar centre, -Z = forward
		local top = PAINT_TOP - SY
		P(parent, Vector3.new(7, 0.1, 0.6), front * CFrame.new(0, top - 0.05, 0), paint)
		for _, sx in { -3.25, 3.25 } do
			P(parent, Vector3.new(0.5, 0.1, 5.4), front * CFrame.new(sx, top - 0.05, 3.0), paint)
		end
		-- number to the outside of the box, reading in the direction of travel (the driver's view):
		-- a Top-face label's top edge points along the plate's -X, so -X must point forward
		local side = if i % 2 == 1 then 1 else -1
		local plate = P(parent, Vector3.new(4.6, 0.1, 4.6), front * CFrame.new(side * 6.4, top - 0.05, 2.6) * CFrame.Angles(0, math.rad(-90), 0), {
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			CastShadow = false,
			Name = "GridNumber",
		})
		Decor.label(plate, Enum.NormalId.Top, tostring(i), Palette.Line, { pps = 30 })
	end
end

-- ─────────────────────────────── kerbs & gravel ───────────────────────────────
local function kerbs(parent: Model)
	local _, spans = layout()
	local count = 0
	local function kerbProps(): Props
		count += 1
		return {
			Color = if count % 2 == 0 then Palette.KerbRed else Palette.KerbWhite,
			Material = SMOOTH,
			Name = "Kerb",
		}
	end
	for _, s in spans do
		local c, R = s.centre, s.radius
		-- inside (apex) kerb over the middle 80 % of the arc
		local skipInside = s.index == #Circuit.Points -- last corner: the pit wall hugs its inside
		if not skipInside then
			local r1, r2 = R - HW - KERB_W, R - HW
			local t1, t2 = s.a1 + 0.1 * s.sweep, s.a1 + 0.9 * s.sweep
			local len = math.abs(t2 - t1) * (r1 + r2) / 2
			local blocks = math.max(2, math.floor(len / 6 + 0.5))
			for k = 0, blocks - 1 do
				sector(parent, c, r1, r2, t1 + (t2 - t1) * k / blocks, t1 + (t2 - t1) * (k + 1) / blocks, KERB_TOP, 1, kerbProps())
			end
		end
		-- outside exit kerb: the last 45 % of the arc and on along the following straight
		-- (surface() runs the asphalt on under it, so no turf shows between them)
		do
			local r1, r2 = R + HW, R + HW + KERB_W
			local t1, t2 = s.a1 + 0.55 * s.sweep, s.a1 + s.sweep
			local len = math.abs(t2 - t1) * (r1 + r2) / 2
			local blocks = math.max(2, math.floor(len / 6 + 0.5))
			for k = 0, blocks - 1 do
				sector(parent, c, r1, r2, t1 + (t2 - t1) * k / blocks, t1 + (t2 - t1) * (k + 1) / blocks, KERB_TOP, 1, kerbProps())
			end
			if s.after >= 40 then
				local p, right, fwd = at(s.d1)
				local side = -s.turn
				for k = 0, 2 do
					local o1, o2 = side * HW, side * (HW + KERB_W)
					band(parent, p + fwd * (k * 6), fwd, right, 6, math.min(o1, o2), math.max(o1, o2), KERB_TOP, 1, kerbProps())
				end
			end
		end
	end
	for _, p in parent:GetDescendants() do
		if p:IsA("BasePart") then
			p:SetAttribute("Grip", 0.9)
		end
	end
end

local function gravel(parent: Model)
	local _, spans = layout()
	local props = { Color = Palette.Gravel, Material = Enum.Material.Pebble, Name = "Gravel" }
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
				local p, right, fwd = at(s.d0)
				band(parent, p - fwd * pre, fwd, right, pre, lo, hi, GRAVEL_Y, 0.8, props)
			end
			local steps = math.max(2, math.ceil(math.abs(s.sweep) / math.rad(8)))
			local r1, r2 = s.radius + HW + 4, s.radius + HW + 4 + depth
			for k = 0, steps - 1 do
				sector(parent, s.centre, r1, r2, s.a1 + s.sweep * k / steps, s.a1 + s.sweep * (k + 1) / steps, GRAVEL_Y, 0.8, props)
			end
			if post > 0.5 then
				local p, right, fwd = at(s.d1)
				band(parent, p, fwd, right, post, lo, hi, GRAVEL_Y, 0.8, props)
			end
		end
	end
	for _, p in parent:GetDescendants() do
		if p:IsA("BasePart") then
			p:SetAttribute("Grip", 0.45)
			p:SetAttribute("Drag", 2.5)
		end
	end
end

-- ─────────────────────────────── barriers ───────────────────────────────
-- Barrier line offset (centreline -> barrier face) on one side at lap distance d, and how much
-- of a gravel trap's outside that point is (0..1).
local function barrierOffset(d: number, side: number): (number, number)
	local _, spans = layout()
	local off, trap = BASE_OFF, 0
	local n = #spans
	for i, s in spans do
		if side == -s.turn then
			local info = s.info
			local depth = info and info.gravel
			local target = if depth then HW + 4 + depth + 3 else HW + Circuit.BARRIER_CORNER
			local pre = if info and depth then math.min(info.pre or 0, s.before - 1) else 0
			local post = if info and depth then math.min(info.post or 0, s.after - 1) else 0
			local a, b = s.d0 - pre, s.d1 + post
			-- signed distance into the span, wrapping round the lap
			local dd = d
			if dd < a - lapLength / 2 then
				dd += lapLength
			elseif dd > b + lapLength / 2 then
				dd -= lapLength
			end
			local w = math.clamp(math.min((dd - (a - RAMP)) / RAMP, ((b + RAMP) - dd) / RAMP), 0, 1)
			if w > 0 and depth then
				trap = math.max(trap, w)
			end
			-- two corners the same way round with a short straight between them: hold the
			-- barrier out across the gap instead of dipping in and out again
			local prev, nxt = spans[((i - 2) % n) + 1], spans[(i % n) + 1]
			local ea = if prev.turn == s.turn and s.before < 2 * RAMP then a - s.before else a
			local eb = if nxt.turn == s.turn and s.after < 2 * RAMP then b + s.after else b
			local wo = math.clamp(math.min((dd - (ea - RAMP)) / RAMP, ((eb + RAMP) - dd) / RAMP), 0, 1)
			if wo > 0 then
				off = math.max(off, BASE_OFF + (target - BASE_OFF) * wo)
			end
		end
	end
	return off, trap
end

-- Barrier chords (see Circuit.BarrierChords): straight barrier runs across a stretch of the lap.
-- Added here: the inside of every tight corner, where the barrier line would otherwise curl
-- round a radius of only 5-20 studs in many short pieces (a chord is always further from the
-- track than the arc).
type Chord = { d0: number, d1: number, a: Vector3, b: Vector3, n: Vector3 }
local chordCache: { [number]: { Chord } } = {}

-- Barrier line point at lap distance d on `side` from the offset alone (no chords).
local function offsetPoint(d: number, side: number): (Vector3, Vector3)
	local pos, right = at(d)
	return flat(pos + right * side * barrierOffset(d, side)), flat(right * side).Unit
end

local function chordsFor(side: number): { Chord }
	local hit = chordCache[side]
	if hit then
		return hit
	end
	local _, spans = layout()
	local list: { Chord } = {}
	local function add(d0: number, d1: number)
		local a, out = offsetPoint(d0, side)
		local b = offsetPoint(d1, side)
		local c = b - a
		local n = Vector3.new(-c.Z, 0, c.X).Unit
		if n:Dot(out) < 0 then
			n = -n
		end
		table.insert(list, { d0 = d0, d1 = d1, a = a, b = b, n = n })
	end
	-- configured chords first: they win where they overlap a tight-corner chord
	for _, bc in Circuit.BarrierChords do
		if bc.side == side and spans[bc.from] and spans[bc.to] then
			add(spans[bc.from].d0, spans[bc.to].d1)
		end
	end
	for _, sp in spans do
		if sp.turn == side and sp.radius - BASE_OFF < 25 then
			add(sp.d0, sp.d1)
		end
	end
	chordCache[side] = list
	return list
end

-- The barrier line at lap distance d on `side`: point and outward normal (away from the track).
local function barrierAt(d: number, side: number): (Vector3, Vector3)
	layout()
	d %= lapLength
	for _, c in chordsFor(side) do
		if d >= c.d0 - 0.01 and d < c.d1 - 0.01 then
			return c.a:Lerp(c.b, math.max(0, (d - c.d0) / (c.d1 - c.d0))), c.n
		end
	end
	return offsetPoint(d, side)
end

type Sample = { p: Vector3, right: Vector3, ok: boolean, kind: string, fence: boolean, d: number, lane: boolean }

-- Barrier points with spectators behind them get a concrete wall and a catch fence: the
-- promenade sides of the circuit and the ground in front of every grandstand.
local function spectatorSide(p: Vector3): boolean
	if math.abs(p.Z) > 250 or math.abs(p.X) > 840 then
		return true
	end
	for _, st in Circuit.Stands do
		local fx, fz = st.fx, st.fz
		local dx, dz = p.X - st.x, p.Z - st.z
		local ahead = dx * fx + dz * fz -- in front of the stand's front edge
		local along = math.abs(dx * fz - dz * fx)
		if ahead >= -2 and ahead <= 45 and along <= st.length / 2 + 20 then
			return true
		end
	end
	return false
end

-- Where the inside barrier meets the pit lane's garage-side wall line (entry, exit): barriers()
-- ends the barrier exactly there and pitLane() starts / ends the lane wall there, so the two
-- lines (and their colliders) join without a gap.
local laneJunctions: { Vector3 } = {}
-- x range of the pit wall's straight part along the start/finish straight (set by pitLane()).
local pitWallX0, pitWallX1 = -521.4, LANE.wallTo
type Run = { kind: string, fence: boolean, p1: Vector3, p2: Vector3, right: Vector3 }

-- Fence posts from neighbouring runs can land on (almost) the same spot; keep one.
local function spacer(minGap: number): (Vector3) -> boolean
	local cells: { [number]: { Vector3 } } = {}
	return function(pp: Vector3): boolean
		local cx, cz = math.floor(pp.X / minGap), math.floor(pp.Z / minGap)
		for dx = -1, 1 do
			for dz = -1, 1 do
				for _, q in cells[(cx + dx) * 100000 + (cz + dz)] or {} do
					if (flat(q) - flat(pp)).Magnitude < minGap then
						return false
					end
				end
			end
		end
		local key = cx * 100000 + cz
		local list = cells[key]
		if not list then
			list = {}
			cells[key] = list
		end
		table.insert(list, pp)
		return true
	end
end

local function collider(parent: Instance, p1: Vector3, p2: Vector3, outward: Vector3, inset: number?)
	local len = (flat(p2) - flat(p1)).Magnitude
	if len < 0.1 then
		return
	end
	local mid = flat((p1 + p2) / 2) + outward * (0.8 - (inset or 0)) + Vector3.new(0, 2.5, 0)
	P(parent, Vector3.new(1.6, 5, len + 0.6), CFrame.lookAt(mid, mid + flat(p2 - p1)), {
		Transparency = 1,
		CastShadow = false,
		CanQuery = false,
		CollisionGroup = "CarBarrier",
		Name = "Collider",
	})
end

-- A box along p1..p2 (flat), centred `off` along `out` and at height `y`, extended `ext` past
-- both ends and split into pieces of at most MAX_PIECE studs that abut exactly. Long single
-- parts trip the coplanar-face scan against rotated neighbours and hit the 2048-stud size limit.
local function longBox(parent: Instance, p1: Vector3, p2: Vector3, out: Vector3, off: number, y: number, sx: number, sy: number, ext: number, props: Props)
	local a, b = flat(p1), flat(p2)
	local len = (b - a).Magnitude
	if len < 0.05 then
		return
	end
	local dir = (b - a) / len
	local total = len + 2 * ext
	local n = math.max(1, math.ceil(total / MAX_PIECE))
	local w = total / n
	for k = 0, n - 1 do
		local c = a + dir * (-ext + (k + 0.5) * w) + out * off
		P(parent, Vector3.new(sx, sy, w), CFrame.lookAt(c, c + dir) + Vector3.new(0, y, 0), props)
	end
end

-- Catch fence along p1..p2 (the fence line), mesh from `baseY` up to the top rail at `railY`.
local function fence(parent: Instance, p1: Vector3, p2: Vector3, baseY: number, railY: number, postFree: (Vector3) -> boolean)
	local len = (flat(p2) - flat(p1)).Magnitude
	if len < 0.5 then
		return
	end
	-- the mesh starts 0.05 above the posts' feet and stops 0.06 short of each end, so no face of
	-- the see-through mesh lies in a post or rail face (0.06 clears the scan tolerance)
	longBox(parent, p1, p2, Vector3.zero, 0, (baseY + 0.05 + railY) / 2, 0.1, railY - baseY - 0.05, -0.06, {
		Color = Palette.SteelDark,
		Material = Enum.Material.Metal,
		Transparency = 0.8,
		CanCollide = false,
		CanQuery = false,
		CastShadow = false,
		Name = "CatchMesh",
	})
	longBox(parent, p1, p2, Vector3.zero, 0, railY, 0.25, 0.25, 0, {
		Color = Palette.SteelDark,
		Material = Enum.Material.Metal,
		CanCollide = false,
		CanQuery = false,
		Name = "CatchRail",
	})
	local posts = math.max(1, math.floor(len / 16 + 0.5))
	local top = railY + 0.3
	for k = 0, posts do
		local pp = flat(p1):Lerp(flat(p2), k / posts)
		if postFree(pp) then
			P(parent, Vector3.new(0.4, top - baseY, 0.4), CFrame.new(pp.X, (baseY + top) / 2, pp.Z), {
				Color = Palette.SteelDark,
				Material = Enum.Material.Metal,
				CanCollide = false,
				CanQuery = false,
				Name = "CatchPost",
			})
		end
	end
end

local function barriers(parent: Model, colliders: Model)
	table.clear(laneJunctions)
	table.clear(chordCache)
	local list = layout()
	local n = #list
	-- samples: every station plus every ~8 studs along straights
	type Base = { pos: Vector3, right: Vector3, d: number }
	local base: { Base } = {}
	for i = 1, n do
		local a, b = list[i], list[(i % n) + 1]
		table.insert(base, { pos = a.pos, right = a.right, d = a.d })
		local onArc = a.arc ~= 0 and a.arc == b.arc
		if not onArc then
			local db = if i == n then lapLength else b.d
			local len = db - a.d
			local k = math.floor(len / 8)
			for j = 1, k - 1 do
				local u = j / k
				table.insert(base, { pos = a.pos:Lerp(b.pos, u), right = a.right:Lerp(b.right, u).Unit, d = a.d + len * u })
			end
		end
	end
	local postFree = spacer(5)
	local armcoFree = spacer(10) -- round curves the short runs would otherwise crowd their posts
	local sponsorK = 0
	for _, side in { -1, 1 } do
		local samples: { Sample } = {}
		for _, b in base do
			local off, trap = barrierOffset(b.d, side)
			local p, out = barrierAt(b.d, side)
			local ok = trackDist(p, off + 2) >= off - 1.5
			local lane = false
			if ok and side == 1 then
				-- the pit wall and the lane wall replace the barrier along the pit lane
				local ld = laneDist(p)
				if ld < LANE_WALL then
					ok, lane = false, true
				end
			end
			local fenced = spectatorSide(p)
			local kind = if trap > 0.5 then "tyre" elseif fenced then "wall" else "armco"
			table.insert(samples, { p = p, right = out, ok = ok, kind = kind, fence = fenced, d = b.d, lane = lane })
		end
		-- end the barrier exactly on the lane wall line where the pit lane cuts it (bisect between
		-- the last good sample and the first lane-blocked one)
		if side == 1 then
			local m = #samples
			local cuts: { { Sample } } = {}
			for i = 1, m do
				local s, t = samples[i], samples[(i % m) + 1]
				if s.ok and not t.ok and t.lane then
					table.insert(cuts, { s, t })
				elseif t.ok and not s.ok and s.lane then
					table.insert(cuts, { t, s })
				end
			end
			for _, pr in cuts do
				local good, cut = pr[1], pr[2]
				local dGood, dCut = good.d, cut.d
				if math.abs(dCut - dGood) > lapLength / 2 then
					dCut += if dCut < dGood then lapLength else -lapLength
				end
				for _ = 1, 20 do
					local mid = (dGood + dCut) / 2
					if laneDist((barrierAt(mid, 1))) >= LANE_WALL then
						dGood = mid
					else
						dCut = mid
					end
				end
				local j = barrierAt(dGood, 1)
				cut.p, cut.ok, cut.kind, cut.fence, cut.lane = j, true, good.kind, good.fence, false
				table.insert(laneJunctions, j)
			end
		end
		-- runs between consecutive good samples of the same kind, collinear pieces merged
		local runs: { Run } = {}
		local m = #samples
		for i = 1, m do
			local s, t = samples[i], samples[(i % m) + 1]
			if s.ok and t.ok then
				local last = runs[#runs]
				if
					last
					and last.kind == s.kind
					and last.fence == s.fence
					and (last.p2 - s.p).Magnitude < 0.05
					and (last.p2 - last.p1).Unit:Dot((t.p - s.p).Unit) > 0.99985
				then
					last.p2 = t.p
				else
					table.insert(runs, { kind = s.kind, fence = s.fence, p1 = s.p, p2 = t.p, right = s.right })
				end
			end
		end
		-- the lap wraps: join the last run onto the first when they continue each other
		local first, last = runs[1], runs[#runs]
		if
			#runs > 1
			and first.kind == last.kind
			and first.fence == last.fence
			and (last.p2 - first.p1).Magnitude < 0.05
			and (last.p2 - last.p1).Unit:Dot((first.p2 - first.p1).Unit) > 0.99985
		then
			first.p1 = last.p1
			table.remove(runs)
		end
		-- neighbouring runs overlap at the joints; three size/offset variants in turn (the last
		-- run also differs from the first) so no face of one run ever shares a plane with the next
		local function variant(ri: number): number
			local v = (ri - 1) % 3
			if ri == #runs and #runs > 1 and v == 0 then
				v = 1
			end
			return v
		end
		local wallProps = { Color = WHITE, Material = Enum.Material.Concrete, Name = "Wall" }
		local railProps = { Color = Palette.Steel, Material = Enum.Material.DiamondPlate, CanCollide = false, Name = "Rail" }
		for ri, r in runs do
			local len = (flat(r.p2) - flat(r.p1)).Magnitude
			if len > 0.3 then
				local out = flat(r.right).Unit -- away from the track
				local v = variant(ri)
				local railY = 10 + v * 0.1
				if r.kind == "wall" then
					-- every face of a variant sits 0.1 off the next variant's (the art rule): track
					-- face at 0 / -0.1 / -0.2, back at 1.2 / 1.3 / 1.4, top 3.0 / 3.1 / 3.2
					local front, th, h = -0.1 * v, 1.2 + 0.2 * v, 3 + 0.1 * v
					local foot = -0.32 - 0.1 * v -- buried; the bottoms differ too (and from the slabs')
					longBox(parent, r.p1, r.p2, out, front + th / 2, (h + foot) / 2, th, h - foot, 0.15, wallProps)
					-- sponsor boards 0.1 off the track face of long walls
					if len > 60 then
						local nb = math.floor(len / 44)
						for k = 0, nb - 1 do
							sponsorK += 1
							local bp = flat(r.p1):Lerp(flat(r.p2), (k + 0.5) / nb) + out * (front - 0.25)
							Decor.board(parent, CFrame.lookAt(bp, bp - out) + Vector3.new(0, 1.55, 0), 14, 2.2, Decor.sponsor(sponsorK), false)
						end
					end
					if r.fence then
						local fo = out * (0.6 + 0.1 * v)
						fence(parent, r.p1 + fo, r.p2 + fo, h, railY, postFree)
					end
				elseif r.kind == "armco" then
					-- two rails: track face at 0.1 / 0.2 / 0.3, back at 0.35 / 0.45 / 0.55, raised 0 / 0.1 / 0.2
					local th = 0.25
					local front = 0.1 + 0.1 * v
					for _, hh in { 1.15, 2.05 } do
						longBox(parent, r.p1, r.p2, out, front + th / 2, hh + 0.1 * v, th, 0.85, 0.15, railProps)
					end
					local posts = math.max(1, math.floor(len / 16 + 0.5))
					for k = 0, posts - 1 do
						local pp = flat(r.p1):Lerp(flat(r.p2), k / posts) + out * 0.8
						if armcoFree(pp) then
							P(parent, Vector3.new(0.35, 2.8, 0.35), CFrame.new(pp.X, 1.2, pp.Z), {
								Color = Palette.SteelDark,
								Material = Enum.Material.Metal,
								CanCollide = false,
								Name = "Post",
							})
						end
					end
					if r.fence then
						local fo = out * (1.4 + 0.1 * v)
						fence(parent, r.p1 + fo, r.p2 + fo, -0.15, railY, postFree)
					end
				else -- tyre wall: stacks of two behind a belt (track face 0.1 / 0.2 / 0.3)
					local count = math.max(1, math.floor(len / 2.6))
					for t = 0, count - 1 do
						local c = flat(r.p1):Lerp(flat(r.p2), (t + 0.5) / count) + out * 1.6
						for hh = 0, 1 do
							vcyl(parent, 1.05, 2.5, Vector3.new(c.X, 0.55 + hh * 1.08, c.Z), {
								Color = Palette.Tyre,
								Material = Enum.Material.Rubber,
								CanCollide = false,
								Name = "Tyre",
							})
						end
					end
					longBox(parent, r.p1, r.p2, out, 0.25 + 0.1 * v, 1.05 + 0.1 * v, 0.3, 2.1, 0.15, {
						Color = if v == 1 then Palette.KerbRed else Palette.RunoffBlue,
						Material = Enum.Material.Rubber,
						CanCollide = false,
						Name = "Belt",
					})
					if r.fence then
						local fo = out * (3.4 + 0.1 * v)
						fence(parent, r.p1 + fo, r.p2 + fo, -0.15, railY, postFree)
					end
				end
				collider(colliders, r.p1, r.p2, out)
			end
			if ri % 40 == 0 then
				task.wait()
			end
		end
		task.wait()
	end
end

-- ─────────────────────────────── pit lane ───────────────────────────────
local function laneKeep(frames: { CircuitPath.LaneFrame }, fromI: number, toI: number, angleDeg: number): { number }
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

local function laneStrip(parent: Instance, a: CircuitPath.LaneFrame, b: CircuitPath.LaneFrame, o1: number, o2: number, top: number, thick: number, props: Props, exact: boolean?)
	local lift = Vector3.new(0, top - a.position.Y, 0)
	local n = math.max(1, math.ceil((b.position - a.position).Magnitude / MAX_PIECE))
	for k = 0, n - 1 do
		local u0, u1 = k / n, (k + 1) / n
		local pa, pb = a.position:Lerp(b.position, u0), a.position:Lerp(b.position, u1)
		local ra, rb = a.right:Lerp(b.right, u0).Unit, a.right:Lerp(b.right, u1).Unit
		local p1, p2, p3, p4 = pa + ra * o1 + lift, pa + ra * o2 + lift, pb + rb * o2 + lift, pb + rb * o1 + lift
		-- spline frames are not exact arcs: when the two long sides are not quite parallel the
		-- quad's part + wedges would be skewed by more than 0.01 across the strip, so use two
		-- exact triangles instead (`exact` asks for them anyway)
		local L, M = p4 - p1, p3 - p2
		local skew = math.acos(math.clamp(L.Unit:Dot(M.Unit), -1, 1)) * math.abs(o2 - o1)
		if exact or (skew > 0.01 and skew < 1) then
			Geometry.triangle(parent, p1, p2, p3, thick, props)
			Geometry.triangle(parent, p1, p3, p4, thick, props)
		else
			Geometry.quad(parent, p1, p2, p3, p4, thick, props)
		end
	end
end

-- Short wall pieces along lane frames at a lateral offset (alternating sizes at the joints).
local function laneWall(parent: Instance, frames: { CircuitPath.LaneFrame }, keep: { number }, lateral: number, th: number, h: number, props: Props, coll: Instance?)
	for k = 1, #keep - 1 do
		local a, b = frames[keep[k]], frames[keep[k + 1]]
		local p1 = flat(a.position + a.right * lateral)
		local p2 = flat(b.position + b.right * lateral)
		local dir = p2 - p1
		local len = dir.Magnitude
		if len > 0.2 then
			-- three size variants in turn so overlapping joints never share a face (every face
			-- 0.1 off the next variant's); footed 0.3 below ground
			local v = (k - 1) % 3
			local hh, foot = h + 0.1 * v, -0.32 - 0.1 * v
			local c = (p1 + p2) / 2
			P(parent, Vector3.new(th + 0.2 * v, hh - foot, len + 0.3), CFrame.lookAt(c, c + dir) + Vector3.new(0, (hh + foot) / 2, 0), props)
			if coll then
				local outward = a.right * math.sign(lateral)
				collider(coll, p1, p2, flat(outward).Unit, 0.8)
			end
		end
	end
end

local function pitLane(parent: Model, colliders: Model)
	local frames = laneFrames()
	local nf = #frames
	-- the pit wall runs from where it fits between the track and the lane to the end of the
	-- straight
	local wallStart, wallEnd = nf, 1
	for i, f in frames do
		local q = f.position - f.right * (PIT_WALL + 0.8) -- track-side face of the wall
		if wallStart == nf and trackDist(q, HW + 3) > HW + 1.4 and f.position.X < LANE.wallTo then
			wallStart = i
		end
		if f.position.X <= LANE.wallTo then
			wallEnd = i
		end
	end
	-- 1) surface: the whole lane, 0.1 under the racing surface where they overlap; along the pit
	-- wall it runs on under the wall, so no grass shows between the fast lane and the wall
	local keep = laneKeep(frames, 1, nf, 5)
	local asphalt = { Color = LANE_ASPHALT, Material = Enum.Material.Asphalt, Name = "PitLane" }
	local function walledAt(k: number): boolean
		return k >= 1 and k < #keep and keep[k] >= wallStart and keep[k + 1] <= wallEnd
	end
	for k = 1, #keep - 1 do
		local walled = walledAt(k)
		-- the strips where the lane widens under the wall are triangles: their wider edge would
		-- otherwise sit beside the next strip's part on a curve
		local ends = walled and (walledAt(k - 1) ~= walled or walledAt(k + 1) ~= walled)
		laneStrip(parent, frames[keep[k]], frames[keep[k + 1]], if walled then -(PIT_WALL - 0.4) else -LANE_HALF, LANE_HALF, LANE_Y, 1, asphalt, ends)
	end
	for _, p in parent:GetDescendants() do
		if p:IsA("BasePart") then
			p:SetAttribute("Surface", "Asphalt")
		end
	end
	-- 2) edge lines where the lane is clear of the racing surface
	local line = { Color = Palette.Line, Material = SMOOTH, CanQuery = false, CanCollide = false, Name = "PitLine" }
	for k = 1, #keep - 1 do
		local a, b = frames[keep[k]], frames[keep[k + 1]]
		for _, s in { -1, 1 } do
			local pa = a.position + a.right * s * 10.8
			local pb = b.position + b.right * s * 10.8
			if trackDist(pa, HW + 1) > HW + 0.6 and trackDist(pb, HW + 1) > HW + 0.6 then
				laneStrip(parent, a, b, s * 10.0, s * 10.8, LANE_Y + 0.1, 0.1, line)
			end
		end
	end
	-- straight part: fast/working lane divider (split at the speed-limit lines) and limit lines
	local z = LANE.laneZ
	local straightFrom = -521.4 -- end of the lane's entry arc
	local function xline(x0: number, x1: number, zc: number, w: number, name: string)
		longBox(parent, Vector3.new(x0, 0, zc), Vector3.new(x1, 0, zc), Vector3.zero, 0, LANE_Y + 0.05, w, 0.1, 0, {
			Color = Palette.Line,
			Material = SMOOTH,
			CanQuery = false,
			CanCollide = false,
			Name = name,
		})
	end
	local divZ = z - LANE_HALF + LANE.fastLane -- fast lane next to the pit wall
	xline(straightFrom, LANE.limitIn - 0.4, divZ, 0.4, "LaneDivider")
	xline(LANE.limitIn + 0.4, LANE.limitOut - 0.4, divZ, 0.4, "LaneDivider")
	xline(LANE.limitOut + 0.4, LANE.wallTo, divZ, 0.4, "LaneDivider")
	for _, x in { LANE.limitIn, LANE.limitOut } do
		P(parent, Vector3.new(0.8, 0.1, 20), CFrame.new(x, LANE_Y + 0.05, z), {
			Color = Palette.Line,
			Material = SMOOTH,
			CanQuery = false,
			CanCollide = false,
			Name = "LimitLine",
		})
	end
	-- team pit boxes in the working lane, in front of each garage
	for k, team in Teams.List do
		local cx = LANE.garageX0 + (k - 0.5) * LANE.garageBay
		-- between the divider and the edge line; the edge line wanders ~0.3 off the lane axis, so
		-- the box stops 0.6 short of it and sits 0.02 lower than the painted lines
		local w0, w1 = divZ + 0.5, z + 9.4
		P(parent, Vector3.new(40, 0.08, w1 - w0 - 0.2), CFrame.new(cx, LANE_Y + 0.04, (w0 + w1) / 2), {
			Color = Color3.fromHex(team.primary),
			Material = SMOOTH,
			CanQuery = false,
			CanCollide = false,
			Name = "PitBox",
		})
	end
	task.wait()

	-- 3) pit wall
	local wallProps = { Color = WHITE, Material = Enum.Material.Concrete, Name = "PitWall" }
	local wallKeep = laneKeep(frames, wallStart, wallEnd, 6)
	-- curved part piece by piece; the long straight part as one wall with branding and a fence
	local straightI = wallEnd
	for i = wallStart, wallEnd do
		if frames[i].position.X >= straightFrom then
			straightI = i
			break
		end
	end
	local curveKeep = {}
	for _, i in wallKeep do
		if i <= straightI then
			table.insert(curveKeep, i)
		end
	end
	if curveKeep[#curveKeep] ~= straightI then
		table.insert(curveKeep, straightI)
	end
	-- curve pieces cycle 1.2 x 3.3 / 1.4 x 3.4 / 1.6 x 3.5; the straight wall is 1.8 x 3.6, so no
	-- face of an overlapping joint comes within 0.1 of another's (the lane asphalt runs on under
	-- the wall to 12.6 from the lane centre, inside even the thinnest piece's 12.4 face)
	laneWall(parent, frames, curveKeep, -PIT_WALL, 1.2, 3.3, wallProps, colliders)
	local x0, x1 = frames[straightI].position.X, frames[wallEnd].position.X
	pitWallX0, pitWallX1 = x0, x1
	local wz = z - PIT_WALL
	signBand(parent, CFrame.new((x0 + x1) / 2, (PIT_WALL_H - 0.6) / 2, wz), x1 - x0, PIT_WALL_H + 0.6, 1.8, wallProps, Enum.NormalId.Front, { TITLE }, Palette.KerbRed, { pps = 10 }, 48)
	collider(colliders, Vector3.new(x0, 0, wz), Vector3.new(x1, 0, wz), Vector3.new(0, 0, 1), 0.8)
	-- fence posts keep clear of the gantry leg and the south footbridge piers on the wall
	local wallFree = spacer(5)
	wallFree(Vector3.new(Circuit.Gantry.x, 0, wz))
	for _, b in Circuit.Bridges do
		if b.footOut < 0 then
			for _, sx in { -1, 1 } do
				wallFree(Vector3.new(b.x + sx * (Circuit.BRIDGE_WIDTH / 2 - 1.4), 0, wz))
			end
		end
	end
	fence(parent, Vector3.new(x0, 0, wz), Vector3.new(x1, 0, wz), PIT_WALL_H, 9.5, wallFree)
	-- impact attenuators on both wall ends
	for _, info in { { wallStart, -1 }, { wallEnd, 1 } } do
		local f = frames[info[1]]
		local c = flat(f.position - f.right * PIT_WALL + f.forward * info[2] * 2.4)
		local cf = CFrame.lookAt(c, c + flat(f.forward))
		P(parent, Vector3.new(2.2, 2.6, 3.2), cf + Vector3.new(0, 1.3, 0), { Color = Color3.fromRGB(250, 204, 20), Material = SMOOTH, Name = "Attenuator" })
		for _, y in { 0.8, 1.8 } do
			-- 0.1 proud of the sides, 0.1 short of the ends
			P(parent, Vector3.new(2.4, 0.35, 3.0), cf + Vector3.new(0, y, 0), { Color = Palette.Black, Material = SMOOTH, Name = "AttenuatorStripe" })
		end
	end
	task.wait()

	-- 4) lane wall on the garage side, from the junction with the track barrier at the entry to
	-- the one at the exit (see laneJunctions); in front of the garages only the invisible collider
	local function wallPoint(i: number): Vector3
		local f = frames[i]
		return flat(f.position + f.right * LANE_WALL)
	end
	local inI, outI = 0, 0
	for i = 1, nf do
		if trackDist(wallPoint(i), BASE_OFF + 2) >= BASE_OFF then
			if inI == 0 then
				inI = i
			end
			outI = i
		end
	end
	-- the junction points nearest the lane's two ends, and the first / last lane frame past them
	local jIn, jOut = nil :: Vector3?, nil :: Vector3?
	local first, last = frames[1].position, frames[nf].position
	for _, j in laneJunctions do
		if (j - flat(first)).Magnitude < (j - flat(last)).Magnitude then
			if not jIn or (j - flat(first)).Magnitude < ((jIn :: Vector3) - flat(first)).Magnitude then
				jIn = j
			end
		elseif not jOut or (j - flat(last)).Magnitude < ((jOut :: Vector3) - flat(last)).Magnitude then
			jOut = j
		end
	end
	if jIn then
		local _, bi = laneDist(jIn)
		inI = math.max(inI, bi + 1)
	end
	if jOut then
		local _, bi = laneDist(jOut)
		outI = math.min(outI, bi - 1)
	end
	type WallPt = { p: Vector3, out: Vector3 }
	local function wallLine(fromI: number, toI: number, startAt: Vector3?, endAt: Vector3?): { WallPt }
		local pts: { WallPt } = {}
		if startAt then
			table.insert(pts, { p = startAt, out = flat(frames[fromI].right).Unit })
		end
		for _, i in laneKeep(frames, fromI, toI, 6) do
			table.insert(pts, { p = wallPoint(i), out = flat(frames[i].right).Unit })
		end
		if endAt then
			table.insert(pts, { p = endAt, out = flat(frames[toI].right).Unit })
		end
		return pts
	end
	if inI > 0 and outI > inI then
		local gx0 = LANE.garageX0 - 4
		local gx1 = LANE.garageX0 + #Teams.List * LANE.garageBay + 4
		local aTo, bFrom = inI, outI
		for i = inI, outI do
			local x = frames[i].position.X
			if x < gx0 then
				aTo = i
			elseif x > gx1 and bFrom == outI then
				bFrom = i
			end
		end
		local railProps = { Color = Palette.Steel, Material = Enum.Material.DiamondPlate, CanCollide = false, Name = "Rail" }
		local postFree = spacer(10)
		for _, arm in { wallLine(inI, aTo, jIn, nil), wallLine(bFrom, outI, nil, jOut) } do
			for k = 1, #arm - 1 do
				local p1, p2, out = arm[k].p, arm[k + 1].p, arm[k].out
				local len = (p2 - p1).Magnitude
				if len > 0.2 then
					-- lane face at +0 / +0.1 / +0.2 past the wall line, back at 0.3 / 0.4 / 0.5, raised
					-- 0 / 0.1 / 0.2: three variants in turn
					local v = (k - 1) % 3
					local th = 0.3
					for _, hh in { 1.15, 2.05 } do
						longBox(parent, p1, p2, out, 0.1 * v + th / 2, hh + 0.1 * v, th, 0.85, 0.15, railProps)
					end
					local posts = math.max(1, math.floor(len / 16 + 0.5))
					for j = 0, posts - 1 do
						local pp = p1:Lerp(p2, j / posts) + out * 0.9
						if postFree(pp) then
							P(parent, Vector3.new(0.35, 2.8, 0.35), CFrame.new(pp.X, 1.2, pp.Z), {
								Color = Palette.SteelDark,
								Material = Enum.Material.Metal,
								CanCollide = false,
								Name = "Post",
							})
						end
					end
				end
			end
		end
		local line = wallLine(inI, outI, jIn, jOut)
		for k = 1, #line - 1 do
			collider(colliders, line[k].p, line[k + 1].p, line[k].out, 0.8)
		end
	end
	-- speed-limit signs on posts on the pit wall, hanging over the fast lane and facing the
	-- oncoming pit traffic (-X)
	for _, s in { { LANE.limitIn, "PIT LIMIT" }, { LANE.limitOut, "END LIMIT" } } do
		local x = s[1]
		local top = PIT_WALL_H + 6
		P(parent, Vector3.new(0.4, top - PIT_WALL_H, 0.4), CFrame.new(x, (PIT_WALL_H + top) / 2, wz + 0.6), { Color = Palette.SteelDark, Material = Enum.Material.Metal, CanQuery = false, Name = "SignPost" })
		local pos = Vector3.new(x - 0.35, top - 1, wz + 2.0)
		local board = P(parent, Vector3.new(3, 2, 0.3), CFrame.lookAt(pos, pos - Vector3.xAxis), { Color = WHITE, Material = SMOOTH, CanQuery = false, Name = "PitSign" })
		Decor.label(board, Enum.NormalId.Front, s[2], Palette.KerbRed, { pps = 30 })
		Decor.label(board, Enum.NormalId.Back, s[2], Palette.KerbRed, { pps = 30 })
	end
end

-- ─────────────────────────────── pit building ───────────────────────────────
local function pitBuilding(parent: Model)
	local x0 = LANE.garageX0
	local bay = LANE.garageBay
	local nb = #Teams.List
	local x1 = x0 + nb * bay
	local zf = LANE.garageFront -- front (lane side)
	local zb = zf + LANE.garageDepth -- back (paddock side)
	local cx, cz = (x0 + x1) / 2, (zf + zb) / 2
	local W = x1 - x0
	local H1 = 14.6 -- ground-floor ceiling (underside of the first-floor slab)
	local END_T, DIV_T, BACK_T = 2.4, 1.6, 1.4
	local white = { Color = WHITE, Material = SMOOTH, Name = "PitBuilding" }
	P(parent, Vector3.new(W, 1, zb - zf), CFrame.new(cx, SY - 0.5, cz), { Color = Color3.fromRGB(150, 152, 156), Material = Enum.Material.Concrete, Name = "GarageFloor" })
	-- paddock apron behind the building (the plaza footpath arrives at its far edge)
	local apronZ = zb + 30
	P(parent, Vector3.new(W + 8, 1, apronZ - zb), CFrame.new(cx, PADDOCK_Y - 0.5, (zb + apronZ) / 2), { Color = Color3.fromRGB(128, 130, 134), Material = Enum.Material.Concrete, Name = "PaddockApron" })
	-- end walls run the full depth; the bay dividers stop at the back wall
	for _, x in { x0, x1 } do
		P(parent, Vector3.new(END_T, H1 - SY, zb - zf), CFrame.new(x, (SY + H1) / 2, cz), white)
	end
	for k = 1, nb - 1 do
		local depth = zb - zf - BACK_T
		P(parent, Vector3.new(DIV_T, H1 - SY, depth), CFrame.new(x0 + k * bay, (SY + H1) / 2, zf + depth / 2), white)
	end
	P(parent, Vector3.new(W - END_T, H1 - SY, BACK_T), CFrame.new(cx, (SY + H1) / 2, zb - BACK_T / 2), white)
	for k, team in Teams.List do
		local bx = x0 + (k - 0.5) * bay
		local lx = x0 + (k - 1) * bay + (if k == 1 then END_T else DIV_T) / 2
		local rx = x0 + k * bay - (if k == nb then END_T else DIV_T) / 2
		local col, accent = Color3.fromHex(team.primary), Color3.fromHex(team.accent)
		-- header over the opening between the walls, team colour, team name toward the lane;
		-- 0.2 proud of the wall fronts
		local header = P(parent, Vector3.new(rx - lx, 2.6, 1.2), CFrame.new((lx + rx) / 2, H1 - 1.3, zf + 0.4), { Color = col, Material = SMOOTH, Name = "GarageHeader" })
		Decor.label(header, Enum.NormalId.Front, string.upper(team.name), accent, { pps = 16 })
		-- back panel inside the bay with the team name
		local panel = P(parent, Vector3.new(rx - lx - 0.8, 9, 0.3), CFrame.new(bx, SY + 5.5, zb - BACK_T - 0.15), { Color = col, Material = SMOOTH, Name = "GaragePanel" })
		Decor.label(panel, Enum.NormalId.Front, string.upper(team.name), accent, { pps = 10 })
		-- paddock door and the team name over it
		P(parent, Vector3.new(6, 8, 0.3), CFrame.new(bx, SY + 4, zb + 0.15), { Color = Color3.fromRGB(34, 36, 40), Material = SMOOTH, Name = "PaddockDoor" })
		local over = P(parent, Vector3.new(10, 2, 0.4), CFrame.new(bx, SY + 9.5, zb + 0.2), { Color = col, Material = SMOOTH, Name = "PaddockSign" })
		Decor.label(over, Enum.NormalId.Back, string.upper(team.name), accent, { pps = 16 })
		-- inside: tyre stacks, a tool chest and a ceiling light flush with the slab
		for _, dx in { -bay / 2 + 5, bay / 2 - 5 } do
			for t = 0, 2 do
				vcyl(parent, 1.1, 3, Vector3.new(bx + dx, SY + 0.55 + t * 1.15, zb - 5), { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "GarageTyre" })
			end
		end
		P(parent, Vector3.new(6, 3.4, 2.2), CFrame.new(bx, SY + 1.7, zb - 3.8), { Color = Color3.fromHex(team.secondary), Material = Enum.Material.Metal, Name = "ToolChest" })
		local lamp = P(parent, Vector3.new(bay - 8, 0.3, 1.2), CFrame.new(bx, H1 - 0.15, cz + 4), { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CastShadow = false, Name = "GarageLight" })
		neon(lamp)
	end
	-- first floor: hospitality behind a glass front, a terrace on the slab lip. The slab's underside
	-- (the garages' ceiling) carries one light for every bay and the lane edge in front of them.
	local slabFront = zf - 2
	local slab = P(parent, Vector3.new(W + 2, 1, zb - slabFront), CFrame.new(cx, H1 + 0.5, (slabFront + zb) / 2), white)
	nightLight("SurfaceLight", slab, { Face = Enum.NormalId.Bottom, Angle = 120, Range = 26, Brightness = 1.4, Color = FLOOD })
	local F = H1 + 1
	local H2 = F + 10.4 -- roof underside
	local gz = zf + 3 -- glass line
	local midY, hh = (F + H2) / 2, H2 - F
	P(parent, Vector3.new(W - 2, hh, 1), CFrame.new(cx, midY, zb - 0.5), white)
	for _, sx in { -1, 1 } do
		local d = (zb - 1) - (gz - 0.5)
		P(parent, Vector3.new(1, hh, d), CFrame.new(cx + sx * (W / 2 - 1.5), midY, gz - 0.5 + d / 2), white)
	end
	-- glass sunk 0.1 into the slab and the roof; mullions between the side walls
	P(parent, Vector3.new(W - 4, hh + 0.2, 0.4), CFrame.new(cx, midY, gz), { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.45, Name = "HospitalityGlass" })
	local mullions = math.floor((W - 4) / 12)
	for k = 1, mullions - 1 do
		P(parent, Vector3.new(0.8, hh, 0.9), CFrame.new(x0 + 2 + k * (W - 4) / mullions, midY, gz), { Color = STEEL, Material = Enum.Material.Metal, Name = "Mullion" })
	end
	P(parent, Vector3.new(W + 1.6, 1.4, 0.3), CFrame.new(cx, F + 0.7, slabFront + 0.4), { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.4, Name = "TerraceGlass" })
	P(parent, Vector3.new(W + 1.6, 0.2, 0.4), CFrame.new(cx, F + 1.5, slabFront + 0.4), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "TerraceRail" })
	-- roof with a deep overhang and lit fascias (split into short signs)
	local roofFront = zf - 5
	P(parent, Vector3.new(W + 4, 1.2, zb - roofFront + 1), CFrame.new(cx, H2 + 0.6, (roofFront + zb + 1) / 2), white)
	local ink = { Color = INK, Material = SMOOTH, Name = "RoofFascia" }
	local lit = { pps = 12, glow = true, bg = INK }
	signBand(parent, CFrame.new(cx, H2 + 0.5, roofFront - 0.3), W + 4.4, 3, 0.6, ink, Enum.NormalId.Front, { TITLE }, GOLD, lit, 64)
	signBand(parent, CFrame.new(cx, H2 + 0.5, zb + 1.3), W + 4.4, 3, 0.6, ink, Enum.NormalId.Back, { "PADDOCK" }, GOLD, lit, 64)
	-- end fascias close the band round the roof ends (abutting the front and back fascias)
	for _, sx in { -1, 1 } do
		P(parent, Vector3.new(0.6, 2.8, zb + 1.6 - roofFront), CFrame.new(cx + sx * (W / 2 + 1.8), H2 + 0.5, (roofFront + zb + 1) / 2), ink)
	end
	-- paddock side: hospitality windows along the first floor (sunk 0.1 into the back wall) with
	-- mullions, and a team-colour band over each bay's door
	local winLo, winHi = F + 2.6, H2 - 1.8
	P(parent, Vector3.new(W - 8, winHi - winLo, 0.4), CFrame.new(cx, (winLo + winHi) / 2, zb + 0.1), { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.3, Name = "PaddockWindows" })
	local nm = math.floor((W - 8) / 12)
	for k = 0, nm do
		P(parent, Vector3.new(0.7, winHi - winLo + 0.4, 0.6), CFrame.new(x0 + 4 + k * (W - 8) / nm, (winLo + winHi) / 2, zb + 0.25), { Color = STEEL, Material = Enum.Material.Metal, Name = "Mullion" })
	end
	for k, team in Teams.List do
		P(parent, Vector3.new(bay - 8, 1.2, 0.3), CFrame.new(x0 + (k - 0.5) * bay, H1 - 1.6, zb + 0.1), { Color = Color3.fromHex(team.primary), Material = SMOOTH, Name = "PaddockStripe" })
	end
	local glow = P(parent, Vector3.new(W + 4.4, 0.3, 0.3), CFrame.new(cx, H2 - 1.15, roofFront - 0.3), { Color = Color3.fromRGB(255, 214, 140), Material = Enum.Material.Neon, CastShadow = false, Name = "RoofGlow" })
	neon(glow)
	-- floodlight banks on posts along the roof's front edge, behind and above the fascia, aimed
	-- over the pit lane at the pit-side half of the straight. Posts about every 31.
	local roofTop = H2 + 1.2
	local bankY = roofTop + 2.6
	local bankZ = roofFront + 1.6
	local tilt = math.deg(math.atan((bankY - SY) / (bankZ - Circuit.STRAIGHT_Z)))
	for _, sx in { -1, 1 } do
		local bx = cx + sx * W / 4
		local width = W / 2 - 8
		local bank = CFrame.lookAt(Vector3.new(bx, bankY, bankZ), Vector3.new(bx, bankY, bankZ - 1)) * CFrame.Angles(math.rad(-tilt), 0, 0)
		lampBank(parent, bank, width, PIT_ROOF_GLOW, MAST_ANGLE)
		local posts = math.floor(width / 31)
		for k = 0, posts do
			bankPost(parent, bank, -width / 2 + 1 + k * (width - 2) / posts, roofTop - 0.1)
		end
	end
	-- firework launch spots above the roof (race celebrations)
	for k = -1, 1 do
		local spot = P(parent, Vector3.new(1, 1, 1), CFrame.new(cx + k * 140, H2 + 50, cz), {
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Name = "FireworkSpot",
		})
		CollectionService:AddTag(spot, "FireworkSpot")
	end
end

-- ─────────────────────────────── start gantry ───────────────────────────────
local function gantry(parent: Model)
	local g = Circuit.Gantry
	local x = g.x
	local steel = { Color = STEEL, Material = Enum.Material.Metal, Name = "GantryLeg" }
	local legTop = g.beamY + 0.8 -- ends inside the beam
	P(parent, Vector3.new(2.2, legTop, 2.2), CFrame.new(x, legTop / 2, g.southZ), steel)
	P(parent, Vector3.new(3.2, 1.0, 3.2), CFrame.new(x, 0.3, g.southZ), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "GantryFoot" })
	-- the north leg stands in the 1.8-deep pit wall: 1.6 deep, so it never sticks out past either
	-- face for a car to snag on (and no face of it lies in the wall's); the wall is its foot
	P(parent, Vector3.new(2.2, legTop, 1.6), CFrame.new(x, legTop / 2, g.northZ), steel)
	local z0, z1 = g.southZ - 1.6, g.northZ + 1.6
	local beam = P(parent, Vector3.new(2.6, 3.2, z1 - z0), CFrame.new(x, g.beamY, (z0 + z1) / 2), { Color = INK, Material = SMOOTH, Name = "GantryBeam" })
	-- short labels (one long GUI does not render well); both faces
	for _, face in { Enum.NormalId.Left, Enum.NormalId.Right } do
		Decor.label(beam, face, TITLE, GOLD, { pps = 12, glow = true, bg = INK })
	end
	P(parent, Vector3.new(3.0, 0.4, z1 - z0 + 0.4), CFrame.new(x, g.beamY + 1.8, (z0 + z1) / 2), { Color = Palette.KerbRed, Material = SMOOTH, Name = "GantryCap" })
	-- five light pods hanging under the beam (so the beam's titles stay clear), back to back: one
	-- row of lamps faces the approach (-X), the other the stands (+X). Each pod is 4.4 tall, its
	-- top on the beam's underside (beamY - 1.6) and its lamps 1 above and below its centre.
	local zc = Circuit.STRAIGHT_Z
	local podY = g.lightY
	for k = 1, 5 do
		local z = zc + (k - 3) * 3.4
		for _, sx in { -1, 1 } do
			local podX = x + sx * 0.7
			P(parent, Vector3.new(1.4, 4.4, 2.8), CFrame.new(podX, podY, z), { Color = Palette.Black, Material = SMOOTH, Name = "LightPod" })
			for _, dy in { 1.0, -1.0 } do
				local lamp = Geometry.cylinder(parent, 0.3, 1.7, CFrame.new(podX + sx * 0.85, podY + dy, z), {
					Color = LIGHT_OFF,
					Material = SMOOTH,
					CastShadow = false,
					CanCollide = false,
					CanQuery = false,
					Name = "RaceLight",
				})
				lamp:SetAttribute("Index", k)
				lamp:SetAttribute("OffColor", LIGHT_OFF) -- clients restore this after lighting it
				CollectionService:AddTag(lamp, "RaceLight")
			end
		end
	end
end

-- ─────────────────────────────── grandstands ───────────────────────────────
local function stand(parent: Model, s: Circuit.Stand, rng: Random)
	local front = Vector3.new(s.x, 0, s.z)
	local cf = CFrame.lookAt(front, front + Vector3.new(s.fx, 0, s.fz)) -- -Z faces the track, +Z is the back
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x, y, z)
	end
	local L, D, R = s.length, s.depth, s.rows
	local dz = D / R
	local base, rise = 1.4, 2.2
	local nb = #Teams.List
	local aisle = 1.6
	local blockL = (L - (nb - 1) * aisle) / nb
	local step = { Color = Color3.fromRGB(196, 196, 192), Material = Enum.Material.Concrete, Name = "Step" }
	for r = 0, R - 1 do
		local top = base + (r + 1) * rise
		local z0 = r * dz
		P(parent, Vector3.new(L, top, dz), at(0, top / 2, z0 + dz / 2), step)
		for b = 0, nb - 1 do
			local team = Teams.List[((b + r) % nb) + 1]
			local bx = -L / 2 + b * (blockL + aisle) + blockL / 2
			P(parent, Vector3.new(blockL, 1.1, 0.9), at(bx, top + 0.55, z0 + dz - 0.45), {
				Color = Color3.fromHex(team.primary),
				Material = SMOOTH,
				Name = "Seats",
			})
			local slots = math.floor(blockL / 2.3)
			for k = 0, slots - 1 do
				if rng:NextNumber() < 0.09 then
					-- fans face the track (-Z of the stand frame)
					Decor.fan(parent, at(bx - blockL / 2 + 1.15 + k * 2.3, top + 1.1, z0 + dz - 0.45 - 0.2), rng, Color3.fromHex(team.primary))
				end
			end
		end
	end
	local topLast = base + R * rise
	-- front wall with a team-colour band (spectators sit above it)
	local wallH = base + 1.0
	P(parent, Vector3.new(L, wallH, 0.6), at(0, wallH / 2, -0.3), { Color = WHITE, Material = Enum.Material.Concrete, Name = "FrontWall" })
	-- back wall facing out of the circuit, with doors and the stand name
	local backH = topLast + 4.4
	P(parent, Vector3.new(L, backH, 0.6), at(0, backH / 2, D + 0.3), { Color = WHITE, Material = Enum.Material.Concrete, Name = "BackWall" })
	P(parent, Vector3.new(L + 0.4, 0.4, 1), at(0, backH + 0.2, D + 0.3), { Color = INK, Material = SMOOTH, Name = "Coping" })
	local names = { MainWest = "MAIN GRANDSTAND", MainEast = "MAIN GRANDSTAND", TurnOne = "TURN ONE", Chicane = "CHICANE" }
	local standName = names[s.name] or "GRANDSTAND"
	-- roof on columns along the back
	local ry = topLast + 9
	local colZ = D + 1.3
	local nc = math.max(2, math.floor(L / 24) + 1)
	local colStep = (L - 1.6) / (nc - 1)
	for k = 0, nc - 1 do
		P(parent, Vector3.new(1.2, ry, 1.4), at(-L / 2 + 0.8 + k * colStep, ry / 2, colZ), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Column" })
	end
	-- name band on the back wall, split at every column (the joints hide behind them) so each
	-- label sits centred between two columns; the ends stop inside the corner columns
	local cuts = { -(L / 2 - 0.3) }
	for k = 1, nc - 2 do
		table.insert(cuts, -L / 2 + 0.8 + k * colStep)
	end
	table.insert(cuts, L / 2 - 0.3)
	for i = 1, #cuts - 1 do
		local a, b = cuts[i], cuts[i + 1]
		local piece = P(parent, Vector3.new(b - a, 3.2, 0.8), at((a + b) / 2, topLast - 3.2, D + 0.3), { Color = INK, Material = SMOOTH, Name = "BackBand" })
		Decor.label(piece, Enum.NormalId.Back, if i % 2 == 1 then standName else TITLE, GOLD, { pps = 12 })
	end
	local roofBack, roofFront = colZ + 1, -3
	local depth = roofBack - roofFront
	P(parent, Vector3.new(L + 4, 0.8, depth), at(0, ry + 0.4, (roofBack + roofFront) / 2), { Color = WHITE, Material = SMOOTH, Name = "Roof" })
	for k = 0, nc - 1 do
		local x = -L / 2 + 0.8 + k * (L - 1.6) / (nc - 1)
		P(parent, Vector3.new(0.8, 0.6, depth - 1), at(x, ry + 1.1, (roofBack + roofFront) / 2), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "RoofRib" })
	end
	signBand(parent, at(0, ry + 0.1, roofFront - 0.25), L + 4.4, 2.6, 0.5, { Color = INK, Material = SMOOTH, Name = "RoofFascia" }, Enum.NormalId.Front, { TITLE, standName }, GOLD, { pps = 12 }, 60)
	local glow = P(parent, Vector3.new(L + 4.4, 0.3, 0.5), at(0, ry - 1.35, roofFront - 0.25), { Color = Color3.fromRGB(255, 214, 140), Material = Enum.Material.Neon, CastShadow = false, Name = "RoofGlow" })
	neon(glow)
	-- ends: side walls so the stepped section reads as a solid stand from the side
	for _, sx in { -1, 1 } do
		P(parent, Vector3.new(0.6, backH, D + 0.6), at(sx * (L / 2 + 0.3), backH / 2, D / 2), { Color = WHITE, Material = Enum.Material.Concrete, Name = "EndWall" })
	end
	-- seat lights: one strip the length of the stand under the roof (0.1 up into it), lighting
	-- every row
	local seatStrip = P(parent, Vector3.new(L - 4, 0.5, 1.2), at(0, ry - 0.15, D * 0.45), { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CastShadow = false, CanQuery = false, Name = "SeatLight" })
	neon(seatStrip)
	nightLight("SurfaceLight", seatStrip, { Face = Enum.NormalId.Bottom, Angle = 140, Range = 40, Brightness = STAND_SEAT_GLOW, Color = FLOOD })
	-- track floodlights: long banks on posts along the roof's front edge, above the fascia, aimed
	-- at the racing surface in front of the stand. Posts stand between the roof ribs.
	local front3 = at(0, 0, 0).Position
	local reachTrack = trackDist(front3, 200)
	local bankY = ry + 3.4
	local tilt = math.clamp(math.deg(math.atan((bankY - SY) / math.max(reachTrack - 1.6, 10))), 25, 60)
	local width = L - 8
	local bank = at(0, bankY, -1.6) * CFrame.Angles(math.rad(-tilt), 0, 0)
	lampBank(parent, bank, width, STAND_FLOOD_GLOW, MAST_ANGLE)
	for k = 0, nc - 2 do
		-- midway between two roof ribs, from 0.1 into the roof
		local px = -L / 2 + 0.8 + (k + 0.5) * colStep
		if math.abs(px) < width / 2 - 1 then
			bankPost(parent, bank, px, ry + 0.7)
		end
	end
end

-- ─────────────────────────────── footbridges ───────────────────────────────
local function bridge(parent: Model, b: Circuit.Bridge)
	local x = b.x
	local W = Circuit.BRIDGE_WIDTH
	local so = if b.footOut > 0 then 1 else -1 -- outward (toward the promenade)
	local top = b.deckY
	local deckLo, deckHi = math.min(b.deckOut, b.deckIn), math.max(b.deckOut, b.deckIn)
	local span = deckHi - deckLo
	local zc = (deckLo + deckHi) / 2
	local GIRDER_BOT = 17.2 -- 16.6 clear of the racing surface; nothing hangs lower than 16.9
	local UP = 1.2 -- girder / stringer top above the walking line
	local glassProps = { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.4, Name = "BridgeGlass" }
	local railProps = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Handrail" }
	P(parent, Vector3.new(W, 1.6, span), CFrame.new(x, top - 0.8, zc), { Color = WHITE, Material = SMOOTH, Name = "BridgeDeck" })
	P(parent, Vector3.new(W - 1.2, 0.1, span), CFrame.new(x, top + 0.05, zc), { Color = Color3.fromRGB(70, 74, 82), Material = Enum.Material.Rubber, Name = "Walkway" })
	-- side girders (the name toward the traffic), glass balustrade and handrail on top
	local gh = top + UP - GIRDER_BOT
	for _, sx in { -1, 1 } do
		local gx = x + sx * (W / 2 + 0.25)
		signBand(parent, CFrame.new(gx, GIRDER_BOT + gh / 2, zc) * CFrame.Angles(0, math.rad(90), 0), span, gh, 0.5, { Color = INK, Material = SMOOTH, Name = "BridgeFascia" }, if sx < 0 then Enum.NormalId.Front else Enum.NormalId.Back, { TITLE }, GOLD, { pps = 12, glow = true, bg = INK }, 60)
		P(parent, Vector3.new(0.2, 1.9, span), CFrame.new(gx, top + UP + 0.95, zc), glassProps)
		P(parent, Vector3.new(0.4, 0.3, span), CFrame.new(gx, top + UP + 2.05, zc), railProps)
		local strip = P(parent, Vector3.new(0.3, 0.3, span), CFrame.new(gx, GIRDER_BOT - 0.15, zc), { Color = Color3.fromRGB(255, 214, 140), Material = Enum.Material.Neon, CastShadow = false, Name = "BridgeGlow" })
		neon(strip)
	end
	-- piers at both deck ends (and on the pit wall when the bridge spans the pit lane), footed
	-- below ground
	local piers = { b.deckOut - so * 1.5, b.deckIn + so * 1.5 }
	if b.footOut < 0 then
		table.insert(piers, LANE.laneZ - PIT_WALL)
	end
	for _, z in piers do
		for _, sx in { -1, 1 } do
			local h = top - 1.6 + 0.4
			P(parent, Vector3.new(1.4, h, 1.4), CFrame.new(x + sx * (W / 2 - 1.4), -0.4 + h / 2, z), { Color = Palette.Concrete, Material = Enum.Material.Concrete, Name = "Pier" })
		end
	end
	-- stairs: solid concrete steps at ~33 degrees between sloped stringers carrying the glass and
	-- the handrail. The walking line runs through the back corners of the steps from the foot
	-- (TURF_Y) to the deck end (deck top).
	local function stairs(deckEnd: number, foot: number)
		local dir = if foot > deckEnd then 1 else -1 -- direction of descent along z
		local count = 25
		local rise = (top - TURF_Y) / count
		local run = math.abs(foot - deckEnd) / count
		for k = 1, count do
			local zFar = foot - dir * (k - 1) * run
			local zNear = foot - dir * k * run
			local h = k * rise
			P(parent, Vector3.new(W, h, run), CFrame.new(x, TURF_Y + h / 2, (zFar + zNear) / 2), {
				Color = Palette.Concrete,
				Material = Enum.Material.Concrete,
				Name = "Step",
			})
		end
		local A = Vector3.new(0, TURF_Y, foot)
		local B = Vector3.new(0, top, deckEnd)
		local L = (B - A).Magnitude
		local cosT = math.abs(deckEnd - foot) / L
		local u = UP * cosT -- perpendicular offset that puts the stringer top UP above the line
		for _, sx in { -1, 1 } do
			local off = Vector3.new(x + sx * (W / 2 + 0.25), 0, 0)
			local cf = CFrame.lookAt((A + B) / 2 + off, B + off)
			-- 0.8 thick: both side faces 0.15 off the deck girder's (0.5 thick on the same line)
			-- where the two meet
			P(parent, Vector3.new(0.8, 2.5, L), cf * CFrame.new(0, u - 1.25, 0), { Color = INK, Material = SMOOTH, Name = "Stringer" })
			P(parent, Vector3.new(0.24, 1.6, L), cf * CFrame.new(0, u + 0.8, 0), glassProps)
			P(parent, Vector3.new(0.44, 0.3, L), cf * CFrame.new(0, u + 1.75, 0), railProps)
		end
	end
	stairs(b.deckOut, b.footOut)
	stairs(b.deckIn, b.footIn)
	-- deck lamps under the walkway; the one nearer the racing line lights the track under the deck
	local lampZ = { zc - span / 4, zc + span / 4 }
	local lit = if trackDist(Vector3.new(x, SY, lampZ[1]), 200) <= trackDist(Vector3.new(x, SY, lampZ[2]), 200) then 1 else 2
	for i, z in lampZ do
		local lamp = P(parent, Vector3.new(1.2, 0.3, 1.2), CFrame.new(x, top - 1.75, z), { Color = Color3.fromRGB(255, 240, 210), Material = Enum.Material.Neon, CastShadow = false, Name = "BridgeLamp" })
		neon(lamp)
		if i == lit then
			nightLight("PointLight", lamp, { Range = 30, Brightness = 1.4, Color = Color3.fromRGB(255, 236, 200) })
		end
	end
end

-- ─────────────────────────────── LAP RECORD board ───────────────────────────────
local function recordBoard(parent: Model)
	local b = Circuit.RecordBoard
	local cf = CFrame.lookAt(Vector3.new(b.x, 0, b.z), Vector3.new(b.x, 0, b.z - 1)) -- -Z faces the track (south)
	local legY = b.legs
	for _, sx in { -1, 1 } do
		-- legs 1.4 deep so none of their faces meets the frame's or the screen's
		P(parent, Vector3.new(2, legY + 2, 1.4), cf * CFrame.new(sx * (b.width / 2 - 6), (legY + 2) / 2, 0.6), { Color = STEEL, Material = Enum.Material.Metal, Name = "BoardLeg" })
		P(parent, Vector3.new(3.4, 1.0, 3.4), cf * CFrame.new(sx * (b.width / 2 - 6), 0.3, 0.6), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "BoardFoot" })
	end
	local cy = legY + b.height / 2 + 1
	local frame = P(parent, Vector3.new(b.width + 2, b.height + 2, 1.6), cf * CFrame.new(0, cy, 0.6), { Color = INK, Material = SMOOTH, Name = "BoardFrame" })
	Decor.label(frame, Enum.NormalId.Back, "LAP RECORD", GOLD, { pps = 8 })
	P(parent, Vector3.new(b.width + 2.4, 0.6, 2.2), cf * CFrame.new(0, cy + b.height / 2 + 1.3, 0.6), { Color = GOLD, Material = Enum.Material.Metal, Name = "BoardCap" })
	local screen = P(parent, Vector3.new(b.width, b.height, 0.2), cf * CFrame.new(0, cy, -0.3), { Color = Color3.fromRGB(12, 14, 18), Material = SMOOTH, Name = "BoardScreen" })
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Leaderboard"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 16
	gui.LightInfluence = 0
	gui.Brightness = 1.3
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Parent = gui
	local head = Instance.new("TextLabel")
	head.Name = "Title"
	head.LayoutOrder = 0
	head.Size = UDim2.fromScale(1, 0.14)
	head.BackgroundColor3 = GOLD
	head.BorderSizePixel = 0
	head.FontFace = Decor.FONT
	head.Text = "LAP RECORD"
	head.TextScaled = true
	head.TextColor3 = INK
	head.Parent = gui
	for r = 1, 10 do
		local row = Instance.new("Frame")
		row.Name = "Row" .. r
		row.LayoutOrder = r
		row.Size = UDim2.fromScale(1, 0.086)
		row.BackgroundColor3 = if r % 2 == 0 then Color3.fromRGB(30, 32, 38) else Color3.fromRGB(20, 22, 27)
		row.BorderSizePixel = 0
		row.Parent = gui
		local function cell(name: string, text: string, x: number, w: number, align: Enum.TextXAlignment, color: Color3)
			local t = Instance.new("TextLabel")
			t.Name = name
			t.BackgroundTransparency = 1
			t.Position = UDim2.fromScale(x, 0.1)
			t.Size = UDim2.fromScale(w, 0.8)
			t.FontFace = Decor.FONT
			t.Text = text
			t.TextScaled = true
			t.TextXAlignment = align
			t.TextColor3 = color
			t.Parent = row
		end
		cell("Rank", tostring(r), 0.02, 0.07, Enum.TextXAlignment.Center, if r <= 3 then GOLD else Color3.fromRGB(180, 184, 192))
		cell("Name", "-", 0.11, 0.38, Enum.TextXAlignment.Left, Color3.new(1, 1, 1))
		cell("Car", "", 0.5, 0.27, Enum.TextXAlignment.Left, Color3.fromRGB(200, 204, 212))
		cell("Value", "", 0.78, 0.2, Enum.TextXAlignment.Right, Color3.fromRGB(143, 211, 244))
	end
	gui.Parent = screen
	screen:SetAttribute("Stat", "GPLap")
	CollectionService:AddTag(screen, "Leaderboard")
end

-- ─────────────────────────────── trackside furniture ───────────────────────────────
-- A point `extra` studs behind the barrier at lap fraction f on `side`, facing the track,
-- or nil when it would sit too close to another part of the lap or the pit lane.
-- True when `p` keeps `pad` studs clear of the grandstands, footbridges, the record board and the
-- pit building with its paddock.
local function siteClear(p: Vector3, pad: number): boolean
	for _, st in Circuit.Stands do
		local front = Vector3.new(st.x, 0, st.z)
		local l = CFrame.lookAt(front, front + Vector3.new(st.fx, 0, st.fz)):PointToObjectSpace(Vector3.new(p.X, 0, p.Z))
		if math.abs(l.X) < st.length / 2 + 2.5 + pad and l.Z > -3.5 - pad and l.Z < st.depth + 2.5 + pad then
			return false
		end
	end
	for _, br in Circuit.Bridges do
		local z0, z1 = math.min(br.footOut, br.footIn), math.max(br.footOut, br.footIn)
		if math.abs(p.X - br.x) < Circuit.BRIDGE_WIDTH / 2 + 1 + pad and p.Z > z0 - pad and p.Z < z1 + pad then
			return false
		end
	end
	local rb = Circuit.RecordBoard
	if math.abs(p.X - rb.x) < rb.width / 2 + 2 + pad and math.abs(p.Z - rb.z) < 3 + pad then
		return false
	end
	local gx0 = LANE.garageX0 - 4
	local gx1 = LANE.garageX0 + #Teams.List * LANE.garageBay + 4
	local gz0, gz1 = LANE.garageFront - 5, LANE.garageFront + LANE.garageDepth + 30
	return not (p.X > gx0 - pad and p.X < gx1 + pad and p.Z > gz0 - pad and p.Z < gz1 + pad)
end

local function behindBarrier(f: number, side: number, extra: number): CFrame?
	layout()
	for o = 0, 40, 4 do
		for _, sg in { 1, -1 } do
			local d = f * lapLength + sg * o
			local bp, out = barrierAt(d, side)
			local off = barrierOffset(d, side) + extra
			local p = bp + out * extra
			if trackDist(p, off + 4) >= off - 2 and laneDist(p) > LANE_HALF + 8 and siteClear(p, 4) then
				return CFrame.lookAt(p, p - out)
			end
		end
	end
	return nil
end

-- Ground spots already used behind the barriers (marshal posts, sector boards, floodlight masts):
-- the masts keep clear of them.
local taken: { Vector3 } = {}
local function spotFree(p: Vector3, gap: number): boolean
	for _, q in taken do
		if (flat(q) - flat(p)).Magnitude < gap then
			return false
		end
	end
	return true
end

local function marshals(parent: Model)
	for _, m in Circuit.Marshals do
		local cf = behindBarrier(m[1], m[2], 8)
		if cf then
			table.insert(taken, cf.Position)
			P(parent, Vector3.new(4, 0.8, 4), cf * CFrame.new(0, 0.3, 0), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "MarshalPad" })
			P(parent, Vector3.new(3, 3.2, 3), cf * CFrame.new(0, 2.2, 0), { Color = Palette.Orange, Material = SMOOTH, Name = "MarshalHut" })
			P(parent, Vector3.new(3.6, 0.4, 3.6), cf * CFrame.new(0, 4.0, 0), { Color = WHITE, Material = SMOOTH, Name = "MarshalRoof" })
			P(parent, Vector3.new(2.2, 1, 0.1), cf * CFrame.new(0, 2.8, -1.55), { Color = Color3.fromRGB(30, 40, 50), Material = Enum.Material.Glass, Name = "MarshalWindow" })
			-- the pole stands against the hut's side and passes up through the roof (0.1 inside
			-- its edge)
			P(parent, Vector3.new(0.2, 6, 0.2), cf * CFrame.new(1.6, 3.7, -1.2), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "FlagPole" })
			P(parent, Vector3.new(0.08, 1.4, 2), cf * CFrame.new(1.6, 5.8, -0.1), { Color = Color3.fromRGB(250, 214, 30), Material = Enum.Material.Fabric, CanCollide = false, Name = "MarshalFlag" })
		end
	end
end

-- ─────────────────────────────── night lighting ───────────────────────────────
-- Floodlight masts round the lap, about every MAST_STEP studs: on the inside of tight corners,
-- alternating sides everywhere else (the side whose bank hangs nearer the track edge wins). Each
-- stands MAST_EXTRA behind the barrier line (clear of catch fences and tyre walls) and outside
-- every other part of the lap's barriers, clear of the pit lane, stands, bridges, buildings, the
-- lobby terrace, the gantry and the marshal posts and boards; its boom and crossarm keep the bank
-- over the grass beyond the track edge, never over the racing surface. A coverage pass then adds a
-- mast wherever a track edge is still out of every bank's reach. The start/finish straight along
-- the pit wall has no lap masts: the pit wall banks, the grandstand and pit building roofs light
-- it from both sides, so it is the brightest part of the lap.
-- Light budget (Range 60, Shadows off everywhere): 63 lights on the circuit at the current layout
-- (44 lap masts, 2 lane masts, 4 pit wall banks, 4 stand banks, 4 seat strips, 2 pit roof banks,
-- 1 garage ceiling, 2 footbridge lamps).
local MAST_STEP = 92
local MAST_EXTRA = 6
local MAST_TOP = 24
local MAST_REACH = 12
local MAST_BANK = 30
local MAST_GLOW = 6
local LANE_MAST_GLOW = 5
local PIT_WALL_GLOW = 4
local TIGHT_CORNER = 50 -- corners this tight get their masts on the inside; wider ones alternate

type LapSample = { pos: Vector3, right: Vector3, d: number }
local sampleCache: { LapSample }? = nil
-- The exact centreline every ~4 studs round the lap (flat).
local function lapSamples(): { LapSample }
	local s = sampleCache
	if s then
		return s
	end
	layout()
	local made: { LapSample } = {}
	local n = math.floor(lapLength / 4)
	for k = 0, n - 1 do
		local d = k * lapLength / n
		local pos, right = at(d)
		table.insert(made, { pos = flat(pos), right = flat(right).Unit, d = d })
	end
	sampleCache = made
	return made
end

-- True when `p` lies at least `pad` beyond the barrier line of every part of the lap whose
-- centreline passes within 100 studs (so never on the racing surface, a kerb, gravel or run-off).
local function outsideBarriers(p: Vector3, pad: number): boolean
	local q = flat(p)
	local step = lapLength / #lapSamples()
	for _, s in lapSamples() do
		local rel = q - s.pos
		if math.abs(rel.X) < 100 and math.abs(rel.Z) < 100 then
			local fwd = UP_AXIS:Cross(s.right)
			if math.abs(rel:Dot(fwd)) <= step / 2 + 0.01 then
				local lateral = rel:Dot(s.right)
				local side = if lateral >= 0 then 1 else -1
				local bp = barrierAt(s.d, side)
				if math.abs(lateral) < (bp - s.pos).Magnitude + pad then
					return false
				end
			end
		end
	end
	return true
end

local function inZone(p: Vector3, pad: number): boolean
	return math.abs(p.X) <= World.CIRCUIT_HALF_X - pad and math.abs(p.Z) <= World.CIRCUIT_HALF_Z - pad
end

-- Clear of the lobby terrace (spectators look over the grid from there) and the start gantry.
local function openGround(p: Vector3, pad: number): boolean
	local lb = World.Lobby
	if p.X > lb.gapX0 - pad and p.X < lb.gapX1 + pad and p.Z > lb.terraceZ0 - pad and p.Z < lb.terraceZ1 + pad then
		return false
	end
	local g = Circuit.Gantry
	return not (math.abs(p.X - g.x) < 4 + pad and p.Z > g.southZ - 3 - pad and p.Z < g.northZ + 3 + pad)
end

-- A mast spot behind the barrier near lap distance d on `side`: the ground point facing the track
-- (or nil), its distance from the centreline and the boom reach.
local function mastSite(d: number, side: number): (CFrame?, number, number)
	for o = 0, 24, 6 do
		for _, sg in { 1, -1 } do
			local dd = d + sg * o
			local bp, out = barrierAt(dd, side)
			local p = bp + out * MAST_EXTRA
			local c = flat((at(dd)))
			local lat = (p - c).Magnitude
			local reach = math.clamp(lat - HW - 4, 2, MAST_REACH)
			local cf = CFrame.lookAt(p, p - out)
			local head = p - out * reach
			local along = cf.RightVector * (MAST_BANK / 2)
			if
				inZone(p, 3)
				and trackDist(p, lat + 4) >= lat - 3
				and outsideBarriers(p, 3)
				and trackDist(head, HW + 3) >= HW + 3
				and trackDist(head + along, HW + 2) >= HW + 2
				and trackDist(head - along, HW + 2) >= HW + 2
				and laneDist(p) > LANE_HALF + 9
				and siteClear(p, 5)
				and siteClear(head + along, 3)
				and siteClear(head - along, 3)
				and openGround(p, 4)
				and spotFree(p, 16)
			then
				return cf, lat, reach
			end
			if o == 0 then
				break
			end
		end
	end
	return nil, 0, 0
end

-- The start/finish straight between the pit wall's ends (lit by the straight's own banks).
local function onPitStraight(d: number): boolean
	local pos = at(d)
	return math.abs(pos.Z - Circuit.STRAIGHT_Z) < 1 and pos.X > pitWallX0 - 10 and pos.X < pitWallX1 + 10
end

local function lapLights(parent: Model)
	local _, spans = layout()
	-- the inside of the tight corner lap distance d is in (or within 30 studs of), else nil
	local function inside(d: number): number?
		for _, s in spans do
			if s.radius <= TIGHT_CORNER and d >= s.d0 - 30 and d <= s.d1 + 30 then
				return s.turn
			end
		end
		return nil
	end
	local n = math.max(1, math.floor(lapLength / MAST_STEP + 0.5))
	local step = lapLength / n
	local prefer = -1
	for k = 0, n - 1 do
		local d = (k + 0.5) * step
		if not onPitStraight(d) then
			local turn = inside(d)
			local order = if turn then { turn, -turn } else { prefer, -prefer }
			-- the first side in order whose bank hangs near the track edge, else the nearer bank
			local pick: CFrame?, pickLat, pickReach, pickSide = nil, 0, 0, 0
			for _, side in order do
				local cf, lat, reach = mastSite(d, side)
				if cf and (not pick or lat - reach < pickLat - pickReach) then
					pick, pickLat, pickReach, pickSide = cf, lat, reach, side
					if lat - reach <= HW + 6 then
						break
					end
				end
			end
			if pick then
				table.insert(taken, pick.Position)
				-- aim a little past the centreline, so the far edge gets the beam's middle
				floodMast(parent, pick, MAST_TOP, pickReach, MAST_BANK, MAST_GLOW, pickLat - pickReach + 6)
				prefer = -pickSide
			end
		end
	end
end

-- Masts behind the garage-side lane wall (20 from the lane centre) on the lane's entry and exit
-- bends, where it leaves the pit wall, facing the track: each lights the bend below it and the
-- pit-side edge of the track beside it. One per bend, the clear spot nearest the bend's middle.
local function laneLights(parent: Model)
	local frames = laneFrames()
	local function site(f: CircuitPath.LaneFrame): CFrame?
		local right = flat(f.right).Unit
		local p = flat(f.position) + right * (LANE_HALF + 9)
		local cf = CFrame.lookAt(p, p - right)
		local along = cf.RightVector * (MAST_BANK / 2)
		local head = p - right * 6
		if
			laneDist(p) > LANE_HALF + 8
			and outsideBarriers(p, 3)
			and siteClear(p, 5)
			and siteClear(head + along, 3)
			and siteClear(head - along, 3)
			and spotFree(p, 30)
		then
			return cf
		end
		return nil
	end
	local first, last = frames[1].position.X, frames[#frames].position.X
	for _, bend in { { first, pitWallX0 }, { pitWallX1, last } } do
		local lo, hi = math.min(bend[1], bend[2]), math.max(bend[1], bend[2])
		local mid = (lo + hi) / 2
		local best: CFrame?, bestD = nil, math.huge
		for _, f in frames do
			local x = f.position.X
			if x >= lo and x <= hi and math.abs(x - mid) < bestD then
				local cf = site(f)
				if cf then
					best, bestD = cf, math.abs(x - mid)
				end
			end
		end
		if best then
			table.insert(taken, best.Position)
			floodMast(parent, best, MAST_TOP, 6, MAST_BANK, LANE_MAST_GLOW, 34)
		end
	end
end

-- Coverage pass, after every other bank is up: each stretch of track edge farther than GAP_REACH
-- from every lens (beyond the reach where a bank still lights it usefully) gets one more lap mast
-- at its middle, on either side, if that mast's bank would reach the stretch. Twice, for what the
-- first round's masts leave.
local GAP_REACH = 60
local function fillGaps(parent: Model)
	local samples = lapSamples()
	local function edge(s: LapSample, side: number): Vector3
		return s.pos + s.right * (side * HW) + Vector3.new(0, SY, 0)
	end
	for _ = 1, 2 do
		-- runs of samples with an unlit edge: { first index, last index }
		local runs: { { number } } = {}
		local open: { number }? = nil
		for i, s in samples do
			if not (bankLit(edge(s, 1), GAP_REACH) and bankLit(edge(s, -1), GAP_REACH)) then
				if open then
					open[2] = i
				else
					open = { i, i }
					table.insert(runs, open)
				end
			else
				open = nil
			end
		end
		for _, r in runs do
			local s = samples[(r[1] + r[2]) // 2]
			local dark = if bankLit(edge(s, 1), GAP_REACH) then -1 else 1
			local e = edge(s, dark)
			for _, sd in { dark, -dark } do
				local cf, lat, reach = mastSite(s.d, sd)
				if cf then
					local half = cf.RightVector * (MAST_BANK / 2)
					local a = (cf * CFrame.new(0, MAST_TOP - 3, -reach)).Position - half
					local t = math.clamp((e - a):Dot(half * 2) / (half * 2):Dot(half * 2), 0, 1)
					if (e - (a + half * 2 * t)).Magnitude < GAP_REACH then
						table.insert(taken, cf.Position)
						floodMast(parent, cf, MAST_TOP, reach, MAST_BANK, MAST_GLOW, lat - reach + 6)
						break
					end
				end
			end
		end
	end
end

-- Banks on posts on top of the pit wall along the straight, over its catch fence, steeply tilted
-- toward the track with the widest beam: each lights both the pit lane behind the wall and the
-- straight in front of it. The posts stand on the lane side of the fence. Split round the gantry
-- leg and the south footbridge's piers, which stand in the wall.
local PIT_WALL_TILT = 75
local function pitWallLights(parent: Model)
	local wz = LANE.laneZ - PIT_WALL
	local cuts = { { pitWallX0 + 2, pitWallX1 - 2 } }
	local function cut(x0: number, x1: number)
		local out = {}
		for _, r in cuts do
			if x1 <= r[1] or x0 >= r[2] then
				table.insert(out, r)
			else
				if x0 > r[1] then
					table.insert(out, { r[1], x0 })
				end
				if x1 < r[2] then
					table.insert(out, { x1, r[2] })
				end
			end
		end
		cuts = out
	end
	cut(Circuit.Gantry.x - 4, Circuit.Gantry.x + 4)
	for _, b in Circuit.Bridges do
		if b.footOut < 0 then
			cut(b.x - Circuit.BRIDGE_WIDTH / 2 - 2, b.x + Circuit.BRIDGE_WIDTH / 2 + 2)
		end
	end
	-- bank centre placed so its posts land 0.55 behind the fence line (0.15 inside the wall's lane face)
	local bankY = PIT_WALL_H + 9
	local tilted = CFrame.lookAt(Vector3.zero, -Vector3.zAxis) * CFrame.Angles(math.rad(-PIT_WALL_TILT), 0, 0)
	local bankZ = wz + 0.55 - bankPostTop(tilted, 0).Z
	for _, r in cuts do
		local len = r[2] - r[1]
		local n = math.max(1, math.floor(len / 260 + 0.5))
		for k = 0, n - 1 do
			local a = r[1] + k * len / n + (if k > 0 then 2 else 0)
			local b = r[1] + (k + 1) * len / n - (if k < n - 1 then 2 else 0)
			local w = b - a
			if w > 12 then
				local bank = CFrame.new((a + b) / 2, bankY, bankZ) * tilted
				lampBank(parent, bank, w, PIT_WALL_GLOW, 180)
				local posts = math.max(1, math.floor(w / 24))
				for j = 0, posts do
					bankPost(parent, bank, -w / 2 + 1 + j * (w - 2) / posts, PIT_WALL_H - 0.1)
				end
			end
		end
	end
end

local function boards(parent: Model)
	local path = CircuitPath.get()
	-- sector boards on the outside of the lap at the two sector lines, facing the traffic. A board
	-- is 8 wide at right angles to the barrier, so its centre sits 9 behind the barrier line: the
	-- whole sign stays 1.4+ clear of the furthest catch fence (3.6), and it stands above the
	-- fence top (10.2) so the fence never crosses its face.
	for k, idx in path.sectorIndex do
		local f = path.frames[idx]
		local frac = (f.distance / path.length)
		local cf = behindBarrier(frac, -1, 9)
		if cf then
			table.insert(taken, cf.Position)
			local face = CFrame.lookAt(cf.Position, cf.Position - flat(f.forward))
			for _, sx in { -3, 3 } do
				P(parent, Vector3.new(0.4, 12.5, 0.4), face * CFrame.new(sx, 6.25, 0.3), { Color = Palette.SteelDark, Material = Enum.Material.Metal, CanQuery = false, Name = "SignPost" })
			end
			local board = P(parent, Vector3.new(8, 3, 0.3), face * CFrame.new(0, 12, 0), { Color = INK, Material = SMOOTH, CanQuery = false, Name = "SectorBoard" })
			local text = "SECTOR " .. (k + 1)
			Decor.label(board, Enum.NormalId.Front, text, GOLD, { pps = 24 })
			Decor.label(board, Enum.NormalId.Back, text, GOLD, { pps = 24 })
		end
	end
	-- braking boards before T1 on the outside, between the edge and the wall
	local _, spans = layout()
	local t1 = spans[1]
	for _, dist in Circuit.BrakeBoards do
		local pos, right, fwd = at(t1.d0 - dist)
		local p = flat(pos - right * (HW + 4.5))
		local face = CFrame.lookAt(p, p - flat(fwd))
		for _, sx in { -1.2, 1.2 } do
			P(parent, Vector3.new(0.25, 4.4, 0.25), face * CFrame.new(sx, 2.2, 0.225), { Color = Palette.SteelDark, Material = Enum.Material.Metal, CanCollide = false, CanQuery = false, Name = "BoardLeg" })
		end
		local board = P(parent, Vector3.new(3.6, 2.4, 0.2), face * CFrame.new(0, 3.6, 0), { Color = WHITE, Material = SMOOTH, CanCollide = false, CanQuery = false, Name = "BrakeBoard" })
		Decor.label(board, Enum.NormalId.Front, tostring(dist), Palette.Black, { pps = 30 })
	end
end

-- ─────────────────────────────── build ───────────────────────────────
-- Builds the circuit into `parent` (the World model). Yields between sections.
function CircuitBuild.build(parent: Instance): Model
	local root = model("Circuit")
	root.Parent = parent
	local rng = Random.new(2026)
	table.clear(banks)
	local function section(name: string, fn: (Model) -> ())
		local m = model(name)
		fn(m)
		m.Parent = root
		task.wait()
	end
	local colliders = model("Colliders")
	section("Turf", turf)
	section("Surface", surface)
	section("Grid", grid)
	section("Kerbs", kerbs)
	section("Gravel", gravel)
	section("Barriers", function(m)
		barriers(m, colliders)
	end)
	section("PitLane", function(m)
		pitLane(m, colliders)
	end)
	colliders.Parent = root
	section("PitBuilding", pitBuilding)
	section("Gantry", gantry)
	section("Grandstands", function(m)
		for _, s in Circuit.Stands do
			local sm = model(s.name)
			stand(sm, s, rng)
			sm.Parent = m
			task.wait()
		end
	end)
	section("Bridges", function(m)
		for _, b in Circuit.Bridges do
			local bm = model(b.name)
			bridge(bm, b)
			bm.Parent = m
		end
	end)
	section("RecordBoard", recordBoard)
	table.clear(taken)
	section("Marshals", marshals)
	section("Signs", boards)
	section("Floodlights", function(m)
		lapLights(m)
		laneLights(m)
		pitWallLights(m)
		fillGaps(m)
	end)
	return root
end

CircuitBuild.lapLength = function(): number
	layout()
	return lapLength
end

return CircuitBuild
