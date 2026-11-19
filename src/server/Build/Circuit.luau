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
-- Venue dressing (Decor painters and props): the lap is cut into sponsor zones
-- (Config/Circuit.BrandZones) whose brand wraps every wall, tyre belts carry the tyre partner, the
-- pit wall, pit roof and gantry carry the event title and the timekeeper, grandstands and bridges
-- carry naming-rights brands; a podium balcony, team motorhomes, two giant screens, TV camera
-- towers, roof flags and esses hoardings complete it.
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
local WRAP_PIECE = 64 -- longest wall piece: one tiled sponsor wrap per piece
local WRAP_MIN = 12 -- shorter wall pieces take the zone's field and stripe, no lockup
local WALL_PPS = 10 -- the wall wraps' canvas resolution
local BASE_OFF = HW + Circuit.BARRIER_STRAIGHT
local RAMP = 30
local TITLE_BRAND = Decor.EVENT.sponsor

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
-- Cut from 6 (and the Chicane's from 5) when the night shots showed the grid asphalt at twice its
-- noon value and the Chicane wall's FIZZLO green washed out under the bank glow.
local STAND_FLOOD_GLOW = 4 -- grandstand roof banks (the start/finish straight, the chicane)
-- The seat strips and the pit roof banks were cut from 1.5 and 4 when the Studio night shots
-- (00:15, 18:40) showed the stand soffits, the concrete steps, the pit building front and the
-- podium steps flat white, brighter than by day.
local STAND_SEAT_GLOW = 1.0 -- seat strip under each grandstand roof
local PIT_ROOF_GLOW = 3 -- pit building roof banks (pit lane and the pit-side half of the straight)
-- Beam spread of every bank (SurfaceLight Angle): the full half-space in front of the lens. Studio
-- showed the straight bright under the pit wall's 180-degree banks but the Turn One braking zone
-- nearly black under the TurnOne stand's single 350-stud bank at 170. A SurfaceLight narrower than
-- 180 is cast from a point behind its face, so on a long face most of the bank's length goes unlit;
-- the TurnOne stand's bank is also split in four, each with its own light, for the same reason.
local BANK_ANGLE = 180
local STAND_BANKS = { TurnOne = 4 } :: { [string]: number } -- roof banks per stand (default 1)
-- A grandstand roof bank also lights the seats and the white soffit under it. Studio showed the
-- TurnOne stand's four overlapping banks at the full 6 washing its white and silver rows and soffit
-- out to flat white at night (the Chicane stand's single bank less so), so a split bank shares out
-- 1.5 times one bank's light (at least 3.5 each) and the Chicane bank runs at 3. The offline light
-- model puts both stands' seats under the main stands' level and keeps the track in front of them
-- as lit as before (Turn One's darkest point 0.58, none under 0.3).
local STAND_GLOW = { Chicane = 3 } :: { [string]: number }
local function standGlow(name: string, nBanks: number): number
	if nBanks > 1 then
		return math.max(3.5, STAND_FLOOD_GLOW * 1.5 / nBanks)
	end
	return STAND_GLOW[name] or STAND_FLOOD_GLOW
end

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
	lampBank(parent, base * CFrame.new(0, yc, zc) * CFrame.Angles(-t, 0, 0), width, brightness, BANK_ANGLE)
end

local function model(name: string): Model
	local m = Instance.new("Model")
	m.Name = name
	return m
end

-- A long sign band (fascia, wall) split into abutting pieces of at most `seg` studs, each painted
-- by `paint(piece, k)` (k = 0, 1, ... along the band): one very long SurfaceGui renders blurred or
-- not at all. `cf` is the band centre with local X along it.
local function signBand(parent: Instance, cf: CFrame, length: number, height: number, depth: number, props: Props, seg: number, paint: (piece: Part, k: number) -> ())
	local n = math.max(1, math.ceil(length / seg))
	local w = length / n
	for k = 0, n - 1 do
		local piece = P(parent, Vector3.new(w, height, depth), cf * CFrame.new(-length / 2 + (k + 0.5) * w, 0, 0), props)
		paint(piece, k)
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

-- The sponsor zone's brand at lap distance d (Config/Circuit.BrandZones, wrapping round the lap);
-- the title sponsor where no zone claims it.
local function zoneBrand(d: number): string
	layout()
	d %= lapLength
	for _, z in Circuit.BrandZones do
		if z.from <= z.to then
			if d >= z.from and d < z.to then
				return z.brand
			end
		elseif d >= z.from or d < z.to then
			return z.brand
		end
	end
	return TITLE_BRAND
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
local function standFront(p: Vector3): boolean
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

local function spectatorSide(p: Vector3): boolean
	return math.abs(p.Z) > 250 or math.abs(p.X) > 840 or standFront(p)
end

-- Where the inside barrier meets the pit lane's garage-side wall line (entry, exit): barriers()
-- ends the barrier exactly there and pitLane() starts / ends the lane wall there, so the two
-- lines (and their colliders) join without a gap.
local laneJunctions: { Vector3 } = {}
-- x range of the pit wall's straight part along the start/finish straight (set by pitLane()).
local pitWallX0, pitWallX1 = -521.4, LANE.wallTo
-- d0 / d1: lap distance of the run's ends (d1 < d0 when the run crosses the line)
type Run = { kind: string, fence: boolean, p1: Vector3, p2: Vector3, right: Vector3, d0: number, d1: number }
-- The barrier samples barriers() built from, per side (the venue hoardings follow them).
local barrierSamples: { [number]: { Sample } } = {}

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
-- both ends and split into pieces of at most `maxPiece` (default MAX_PIECE) studs that abut
-- exactly; returns the pieces in order from p1. Long single parts trip the coplanar-face scan
-- against rotated neighbours and hit the 2048-stud size limit.
local function longBox(parent: Instance, p1: Vector3, p2: Vector3, out: Vector3, off: number, y: number, sx: number, sy: number, ext: number, props: Props, maxPiece: number?): { Part }
	local pieces: { Part } = {}
	local a, b = flat(p1), flat(p2)
	local len = (b - a).Magnitude
	if len < 0.05 then
		return pieces
	end
	local dir = (b - a) / len
	local total = len + 2 * ext
	local n = math.max(1, math.ceil(total / (maxPiece or MAX_PIECE)))
	local w = total / n
	for k = 0, n - 1 do
		local c = a + dir * (-ext + (k + 0.5) * w) + out * off
		table.insert(pieces, P(parent, Vector3.new(sx, sy, w), CFrame.lookAt(c, c + dir) + Vector3.new(0, y, 0), props))
	end
	return pieces
end

-- The face of a longBox piece that looks back at the track (`out` points away from it).
local function trackFace(piece: BasePart, out: Vector3): Enum.NormalId
	return if piece.CFrame.RightVector:Dot(out) > 0 then Enum.NormalId.Left else Enum.NormalId.Right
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

-- A barrier wall piece in front of a grandstand, waiting for its stretch's wrap: s0 / s1 are its
-- ends in studs along its side's runs (in lap order, from the first run's start), `ri` its run
-- and a / b that run's ends.
type WallSlice = { piece: Part, face: Enum.NormalId, brand: string, hidden: number, top: number, s0: number, s1: number, ri: number, a: Vector3, b: Vector3 }

-- Whether two overlapping wall pieces' track faces read as one surface at their joint: they turn
-- by JOINT_TURN or less and neither piece's end stands more than JOINT_PROUD in front of the other's
-- face (where one does, its lit end cap shows). On the inside of a bend the ends tuck behind each
-- other's faces; on the outside they stand proud by up to 0.15 x sin(turn), 0.016 at the Chicane's
-- 6-degree chords. Turn One's 35-degree corner is a joint either way: a lockup would fold over it.
local JOINT_TURN = math.rad(10)
local JOINT_PROUD = 0.05
local function flushJoint(p: WallSlice, q: WallSlice): boolean
	local function face(sl: WallSlice): (Vector3, Vector3)
		local cf = sl.piece.CFrame
		local n = if sl.face == Enum.NormalId.Left then -cf.RightVector else cf.RightVector
		return cf.Position + n * (sl.piece.Size.X / 2), n
	end
	local cp, np = face(p)
	local cq, nq = face(q)
	if np:Dot(nq) < math.cos(JOINT_TURN) then
		return false
	end
	-- each piece's end towards the other, on its face, against the other's face plane
	local function proud(a: WallSlice, ca: Vector3, cb: Vector3, nb: Vector3, other: WallSlice): number
		local look = a.piece.CFrame.LookVector
		local half = look * (a.piece.Size.Z / 2)
		local toward = if (ca + half - other.piece.Position).Magnitude < (ca - half - other.piece.Position).Magnitude then half else -half
		return (ca + toward - cb):Dot(nb)
	end
	return proud(p, cp, cq, nq, q) <= JOINT_PROUD and proud(q, cq, cp, np, p) <= JOINT_PROUD
end

-- Walls in front of a grandstand: every unbroken stretch (pieces of one brand joined end to end)
-- takes one wrap laid out along its whole length, each piece drawing its share (Decor.wrap's
-- `run`), so the lockups keep one cadence over the joints. Round a curve the pieces are the
-- barrier's 6-degree chords (7.8 studs at the chicane), too short for a lockup of their own: 16 of
-- the 19 pieces before the Chicane stand carried a plain field, with its only two lockups bunched
-- on the one straight piece in the middle. `total` is the length of all the side's runs.
local function standWalls(slices: { WallSlice }, total: number)
	local n = #slices
	if n == 0 then
		return
	end
	local function joined(p: WallSlice, q: WallSlice): boolean
		return p.brand == q.brand and (p.ri == q.ri or (flat(p.b) - flat(q.a)).Magnitude < 0.05)
	end
	-- walk from just after a break, so a stretch over the end of the run list (the main straight
	-- runs over the start line) stays whole
	local start = 1
	for i = 1, n do
		if not joined(slices[((i - 2) % n) + 1], slices[i]) then
			start = i
			break
		end
	end
	local group: { WallSlice } = {}
	local shift = 0
	local function flush()
		if #group == 0 then
			return
		end
		local sA, sB = group[1].s0, group[#group].s1
		local L = sB - sA
		-- the joints whose faces do not read as one surface: Decor.wrap keeps the lockups clear of
		-- them. Each piece draws the run on its own face line (run position s at the face's centre
		-- plus look x (s - mid)); round a corner the two lines place one run position up to 0.43
		-- apart (Turn One), so a joint is the run stretch from where the later piece's face starts
		-- to where the earlier one's ends, as either face places them. A clearance kept in the run
		-- frame then holds on both faces (a lockup cleared by the overlap alone still reached 0.10
		-- onto the angled neighbour's face).
		local function line(sl: WallSlice): (Vector3, Vector3, number)
			local cf = sl.piece.CFrame
			local nrm = if sl.face == Enum.NormalId.Left then -cf.RightVector else cf.RightVector
			return cf.Position + nrm * (sl.piece.Size.X / 2), cf.LookVector, sl.s0 - sA + sl.piece.Size.Z / 2
		end
		local joints: { { number } } = {}
		for i = 2, #group do
			local p, q = group[i - 1], group[i]
			if q.s0 < p.s1 and not flushJoint(p, q) then
				local cp, lp, mp = line(p)
				local cq, lq, mq = line(q)
				local pEnd = cp + lp * (p.piece.Size.Z / 2)
				local qStart = cq - lq * (q.piece.Size.Z / 2)
				local lo = math.min(q.s0 - sA, mp + (qStart - cp):Dot(lp))
				local hi = math.max(p.s1 - sA, mq + (pEnd - cq):Dot(lq))
				table.insert(joints, { lo, hi })
			end
		end
		for _, sl in group do
			local right = Decor.faceAxes(sl.piece, sl.face)
			local forward = right:Dot(sl.piece.CFrame.LookVector) > 0
			local js: { { number } } = {}
			for _, j in joints do
				table.insert(js, if forward then j else { L - j[2], L - j[1] })
			end
			Decor.wrap(sl.piece, sl.face, sl.brand, {
				hidden = sl.hidden,
				top = sl.top,
				pps = WALL_PPS,
				run = { from = if forward then sl.s0 - sA else sB - sl.s1, length = L, joints = js },
			})
		end
		table.clear(group)
		shift = 0
	end
	for k = 0, n - 1 do
		local sl = slices[((start - 1 + k) % n) + 1]
		local prev = group[#group]
		if prev and not joined(prev, sl) then
			flush()
			prev = nil
		end
		if prev and sl.ri < prev.ri then
			shift = total -- the stretch went on past the last run into the first
		end
		sl.s0 += shift
		sl.s1 += shift
		table.insert(group, sl)
	end
	flush()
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
	table.clear(barrierSamples)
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
		barrierSamples[side] = samples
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
					last.p2, last.d1 = t.p, t.d
				else
					table.insert(runs, { kind = s.kind, fence = s.fence, p1 = s.p, p2 = t.p, right = s.right, d0 = s.d, d1 = t.d })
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
			first.p1, first.d0 = last.p1, last.d0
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
		local slices: { WallSlice } = {}
		local sRun = 0 -- studs along the runs to this one's start
		for ri, r in runs do
			local len = (flat(r.p2) - flat(r.p1)).Magnitude
			if len > 0.3 then
				local out = flat(r.right).Unit -- away from the track
				local v = variant(ri)
				local railY = 10 + v * 0.1
				-- lap distance at a point `along` studs from p1 (runs are short against the lap, so
				-- linear in between is close enough for picking a zone)
				local d1 = if r.d1 < r.d0 then r.d1 + lapLength else r.d1
				local dir = (flat(r.p2) - flat(r.p1)) / len
				local function dAt(piece: BasePart): number
					return r.d0 + (d1 - r.d0) * math.clamp((flat(piece.Position) - flat(r.p1)):Dot(dir) / len, 0, 1)
				end
				if r.kind == "wall" then
					-- every face of a variant sits 0.1 off the next variant's (the art rule): track
					-- face at 0 / -0.1 / -0.2, back at 1.2 / 1.3 / 1.4, top 3.0 / 3.1 / 3.2 (in
					-- front of a grandstand the track face stays at 0 and the back at 1.2 / 1.4 / 1.6:
					-- see below; neighbouring runs always meet at an angle, so those faces cross)
					local front, th, h = -0.1 * v, 1.2 + 0.2 * v, 3 + 0.1 * v
					local foot = -0.32 - 0.1 * v -- buried; the bottoms differ too (and from the slabs')
					-- the canvases' band stops at 3.0 on every variant (the 0.1 / 0.2 above it is plain
					-- field), so the accent stripe and the lockups run level across the joints instead
					-- of stepping 0.1, 0.1 and back 0.2 every three pieces round a curve
					local lip = 0.1 * v -- h - 3
					-- one zone-brand wrap tiled along the track face of every piece (the turf hides
					-- the bottom); pieces too short for a logo take the wrap's field and accent
					-- stripe alone (a row of lone marks on the short pieces of a curve read as polka
					-- dots; the bare brand-colour part read darker than the wraps by day and brighter
					-- and bluer under the floods). In front of a grandstand the pieces wait for
					-- standWalls, which wraps each stretch as one.
					local pieces = longBox(parent, r.p1, r.p2, out, front + th / 2, (h + foot) / 2, th, h - foot, 0.15, wallProps, WRAP_PIECE)
					local inFront: { boolean } = {}
					local anyFront = false
					for i, piece in pieces do
						inFront[i] = standFront(piece.Position)
						anyFront = anyFront or inFront[i]
					end
					-- A run in front of a grandstand keeps its track face on the barrier line
					-- whatever its variant (back, top and foot still step). Its stretch is wrapped as
					-- one, so neighbouring runs draw the same canvas where they overlap; with the
					-- face 0.1 or 0.2 proud of its neighbour's, every joint round the Chicane curve
					-- showed the proud piece's lit end cap through the letters and the strokes there
					-- twice ("FIZZILO"). Flush, the ends of the curve's runs tuck behind each other's
					-- faces (the track face is on the inside of the bend) and the joint is a crease.
					if anyFront and front ~= 0 then
						for _, piece in pieces do
							piece.CFrame += out * -front
						end
					end
					local s0 = sRun - 0.15
					for i, piece in pieces do
						local brand = zoneBrand(dAt(piece))
						local face = trackFace(piece, out)
						if inFront[i] then
							table.insert(slices, {
								piece = piece,
								face = face,
								brand = brand,
								hidden = TURF_Y - foot,
								top = lip,
								s0 = s0,
								s1 = s0 + piece.Size.Z,
								ri = ri,
								a = r.p1,
								b = r.p2,
							})
						elseif piece.Size.Z >= WRAP_MIN then
							Decor.wrap(piece, face, brand, { hidden = TURF_Y - foot, top = lip, pps = WALL_PPS, joined = true })
						else
							Decor.field(piece, face, brand, { hidden = TURF_Y - foot, top = lip, pps = WALL_PPS })
						end
						s0 += piece.Size.Z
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
				else -- tyre wall: stacks of two behind a belt (track face 0.1 / 0.2 / 0.3) in the tyre
					-- partner's wrap (white field; pps 15 keeps the wordmark on the low belt at 19 px).
					-- The belt's band stops at 2.1 on every variant (`top`), as the walls' does at 3.0.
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
					local beltProps = { Color = WHITE, Material = Enum.Material.Rubber, CanCollide = false, Name = "Belt" }
					for _, belt in longBox(parent, r.p1, r.p2, out, 0.25 + 0.1 * v, 1.05 + 0.1 * v, 0.3, 2.1, 0.15, beltProps, WRAP_PIECE) do
						Decor.wrap(belt, trackFace(belt, out), Circuit.TYRE_BRAND, { invert = true, hidden = TURF_Y - 0.1 * v, top = 0.1 * v, pps = 15 })
					end
					if r.fence then
						local fo = out * (3.4 + 0.1 * v)
						fence(parent, r.p1 + fo, r.p2 + fo, -0.15, railY, postFree)
					end
				end
				collider(colliders, r.p1, r.p2, out)
			end
			sRun += len
			if ri % 40 == 0 then
				task.wait()
			end
		end
		standWalls(slices, sRun)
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
local function laneWall(parent: Instance, frames: { CircuitPath.LaneFrame }, keep: { number }, lateral: number, th: number, h: number, props: Props, coll: Instance?): { Part }
	local pieces: { Part } = {}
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
			table.insert(pieces, P(parent, Vector3.new(th + 0.2 * v, hh - foot, len + 0.3), CFrame.lookAt(c, c + dir) + Vector3.new(0, (hh + foot) / 2, 0), props))
			if coll then
				local outward = a.right * math.sign(lateral)
				collider(coll, p1, p2, flat(outward).Unit, 0.8)
			end
		end
	end
	return pieces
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
				-- 0.02 above the rest so the garage-side line never shares a top with the GarageFloor
				laneStrip(parent, a, b, s * 10.0, s * 10.8, LANE_Y + 0.12, 0.1, line)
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
	-- the wall to 12.6 from the lane centre, inside even the thinnest piece's 12.4 face). The curve
	-- takes the title sponsor's colour; the straight carries the event title toward the track and
	-- the title sponsor toward the lane (the turf / lane surface hides the bottoms).
	for _, piece in laneWall(parent, frames, curveKeep, -PIT_WALL, 1.2, 3.3, wallProps, colliders) do
		Decor.paint(piece, TITLE_BRAND)
	end
	local x0, x1 = frames[straightI].position.X, frames[wallEnd].position.X
	pitWallX0, pitWallX1 = x0, x1
	local wz = z - PIT_WALL
	signBand(parent, CFrame.new((x0 + x1) / 2, (PIT_WALL_H - 0.6) / 2, wz), x1 - x0, PIT_WALL_H + 0.6, 1.8, wallProps, 48, function(piece)
		Decor.title(piece, Enum.NormalId.Front, { hidden = TURF_Y + 0.6, pps = 10, maxDistance = 1600 })
		Decor.wrap(piece, Enum.NormalId.Back, TITLE_BRAND, { hidden = LANE_Y + 0.6, pps = 10, maxDistance = 1600 })
	end)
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
-- Podium balcony on the first-floor terrace: a 1.2 deck jutting out over the pit lane (0.6 back
-- into the slab, 0.3 past its top, its underside 0.1 above the slab's, so the garage header
-- behind keeps its whole team band from the lane and the grid) with the PODIUM banner on its
-- front edge, three numbered steps on it (second place on +X, the crowd's left), a step-and-repeat
-- backdrop right behind them and glass round the deck's edge. The steps (3.6 / 2.8 / 2.2) stand
-- 0.1 behind a low clear kick pane (0.6), 0.5 in from the deck's front edge, with their numbers in
-- the upper half of the face, so the deck edge and the pane hardly cut them even from right under
-- the balcony in the pit lane; the side panes are the 1.5 balustrade. The pit wall's lamp bank
-- stops short of the podium (pitWallLights), so the grid sees it over the wall.
-- Steps, glass and backdrop stand 0.1 into what carries them (the side panes 0.2, so no face of
-- theirs shares a plane with the front pane, whose ends stop inside them; the backdrop's ends
-- stand inside the side panes).
-- The backdrop stands on the deck 0.5 behind the steps and runs up into the roof, with its tiles
-- in the top of it, above step 1 as seen from below. On the terrace 4.7 behind the steps, step 1
-- hid it from the pit wall (31, 5, -288) right up to the roof and cut its first row from the grid
-- (31, 4.5, -315): the farther a backdrop stands behind the steps, the higher step 1's top reaches
-- on it. From below, the roof's fascia and its glow strip hide what is above the glow's underside.
-- Three brands for the backdrop's one row of 3 tiles, so each shows once. NOVAFUEL's lockup is the
-- widest (7.7 lockup heights against ZEPHYRA's 6.6) and would set a tile too wide for three in a
-- row on the deck-wide backdrop.
local PODIUM_WALL = { "solvanta", "stratova", "zephyra" }
-- Light greys, not white. In the night renders the pit building's walls, canopy and glazed floor
-- and the podium steps read near-white (steps (206, 215, 237) at night against (129, 176, 207) by
-- day, garage walls 208 against 68), blue-tinted, so most likely lit by the night sky and exposure
-- rather than the warm floods: cutting the pit roof banks from 4 to 3 and the steps from
-- (236, 238, 240) to (222, 224, 228) moved them by under 1%. The pit building's shell is a light
-- grey and the steps a little darker; each step's face is a canvas in that grey under its number
-- (see `podium`), so face and number take the canvases' night look together and the number keeps
-- its contrast.
local PIT_GREY = Color3.fromRGB(210, 212, 216)
local GARAGE_GREY = Color3.fromRGB(150, 154, 162) -- the garage dividers and back wall
local PODIUM_STEP = Color3.fromRGB(200, 202, 207)
local function podium(parent: Instance, slabFront: number, H1: number, F: number, H2: number)
	local pod = Circuit.Podium
	local dz = slabFront + 0.6 - pod.depth / 2
	local front = dz - pod.depth / 2
	local deckTop = F + 0.3
	local deckBottom = H1 + 0.1 -- a 1.2 slab clear above the garage header behind it
	local deck = P(parent, Vector3.new(pod.width, deckTop - deckBottom, pod.depth), CFrame.new(pod.x, (deckTop + deckBottom) / 2, dz), { Color = WHITE, Material = SMOOTH, Name = "PodiumDeck" })
	Decor.banner(deck, Enum.NormalId.Front, TITLE_BRAND, "PODIUM", { pps = 30, maxDistance = 1000 })
	local ink = Decor.brand(TITLE_BRAND).primary
	for place, s in { { 0, 3.6 }, { 6.6, 2.8 }, { -6.6, 2.2 } } do
		-- 0.1 behind the kick pane; the number fills the upper half of the step's face, above the
		-- deck edge and the pane as seen from the pit lane below
		local step = P(parent, Vector3.new(6, s[2], 4), CFrame.new(pod.x + s[1], deckTop - 0.1 + s[2] / 2, front + 2.5), { Color = PODIUM_STEP, Material = SMOOTH, Name = "PodiumStep" })
		local num = Decor.label(step, Enum.NormalId.Front, tostring(place), ink, { pps = 24, bg = PODIUM_STEP })
		for _, t in num:GetDescendants() do
			if t:IsA("TextLabel") then
				t.Position = UDim2.fromScale(0, 0.04)
				t.Size = UDim2.fromScale(1, 0.5)
			end
		end
	end
	-- backdrop: front face 0.5 behind the steps, from 0.1 into the deck to 0.1 into the roof, its
	-- ends inside the side panes. Its one row of tiles (1.4 tall, centred in a 1.6 band) hangs from
	-- the glow strip's underside (H2 - 1.3): at the backdrop step 1 hides everything below 23.0 from
	-- the pit wall (31, 5, -288) and the glow everything above 25.4, so only a row reaching no lower
	-- than 23.0 shows whole from there (a second row, under it, was cut to HA and LTRIX); the grid
	-- sees 20.9 to 25.0 from (31, 4.5, -315) and 21.1 to 25.1 from (31, 9, -298). The white field
	-- ends at the foot of the tiles' band (white down to the deck stood blank behind the steps).
	-- Below it the face is a canvas field in the garages' darker grey, not the bare part: the
	-- world's lights take the pit building's bare greys to near white at night (see PIT_GREY), while
	-- a canvas dims to the canvases' night look with the step faces and the white above it, and
	-- the darker grey keeps the light steps standing off it by day.
	local bdBottom, bdTop = deckTop - 0.1, H2 + 0.1
	local bdZ = front + 4.5 + 0.5 + 0.2
	local backdrop = P(parent, Vector3.new(pod.width - 0.4, bdTop - bdBottom, 0.4), CFrame.new(pod.x, (bdBottom + bdTop) / 2, bdZ), { Color = PIT_GREY, Material = SMOOTH, Name = "PodiumBackdrop" })
	local tilesTop = H2 - 1.3
	local tilesBottom = tilesTop - 1.6
	Decor.stepRepeat(backdrop, Enum.NormalId.Front, PODIUM_WALL, {
		pps = 20,
		cell = 1.4,
		top = bdTop - tilesTop,
		hidden = tilesBottom - bdBottom,
		keepPart = true, -- the building's grey on its back and edges
		below = GARAGE_GREY,
		maxDistance = 1000,
	})
	local base = deckTop - 0.1
	P(parent, Vector3.new(pod.width - 0.4, 0.6, 0.2), CFrame.new(pod.x, base + 0.3, front + 0.3), {
		Color = GLASS,
		Material = Enum.Material.Glass,
		Transparency = 0.7,
		Name = "PodiumGlass",
	})
	local glass = { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.4, Name = "PodiumGlass" }
	for _, sx in { -1, 1 } do
		P(parent, Vector3.new(0.2, 1.5, pod.depth - 0.8), CFrame.new(pod.x + sx * (pod.width / 2 - 0.2), base + 0.65, front + 0.3 + (pod.depth - 0.8) / 2), glass)
	end
end

-- Team motorhomes on the paddock apron, one centred on each bay (the plaza footpath at x -5..5
-- runs between the third and the fourth), built like hospitality units: a team-colour body with
-- the team band along its lower half and a band of tinted windows above it on both long sides, a
-- glass upper deck (both glazed in panes between mullions in the team's second colour), roof and
-- awning in the team's second colour, and the entrance (glass door and two steps) on the end toward
-- the footpath. At night a warm strip under the awning's lip and a team-colour strip under each
-- roof edge glow (NightNeon). Each part stands 0.1 into the one below or behind it; the awning
-- reaches 0.05 into the body's front.
local MOTORHOME_BAND = 3.6 -- the team band's height on the body sides (the windows sit above it)
-- Tinted glass light enough to read as glass by day (near-black panes made the bodies heavy).
local MOTORHOME_GLASS = Color3.fromRGB(78, 98, 118)
local MOTORHOME_UPPER = Color3.fromRGB(84, 106, 128)
local MOTORHOME_PANES = 6 -- panes per long side, between team-colour mullions

-- Relative luminance (sRGB weights on the raw channels: enough to pick the brighter colour).
local function lum(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end
local function motorhomes(parent: Instance, x0: number, bay: number)
	local mh = Circuit.Motorhomes
	local zc = mh.front + mh.depth / 2
	local bodyBottom = PADDOCK_Y - 0.1
	local bodyTop = bodyBottom + 7
	local upperTop = bodyTop - 0.1 + 5
	local winLo, winHi = bodyBottom + MOTORHOME_BAND + 0.4, bodyTop - 0.7
	local windows = { Color = MOTORHOME_GLASS, Material = Enum.Material.Glass, Transparency = 0.2, Name = "MotorhomeWindow" }
	for k, team in Teams.List do
		local bx = x0 + (k - 0.5) * bay
		local second = Color3.fromHex(team.secondary)
		local frame = { Color = second, Material = SMOOTH, Name = "MotorhomeMullion" }
		local body = P(parent, Vector3.new(mh.length, 7, mh.depth), CFrame.new(bx, bodyTop - 3.5, zc), { Color = Color3.fromHex(team.primary), Material = SMOOTH, Name = "Motorhome" })
		for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
			Decor.teamBand(body, face, team, { pps = 10, hidden = 0.1, top = 7 - MOTORHOME_BAND, maxDistance = 1000 })
		end
		-- window bands, 0.1 into the body and 0.2 proud of each long side, split into panes by
		-- mullions in the team's second colour (0.1 proud of the glass, 0.05 past its top and bottom)
		for _, sz in { -1, 1 } do
			P(parent, Vector3.new(mh.length - 3, winHi - winLo, 0.3), CFrame.new(bx, (winLo + winHi) / 2, zc + sz * (mh.depth / 2 + 0.05)), windows)
			for j = 1, MOTORHOME_PANES - 1 do
				local mx = bx - (mh.length - 3) / 2 + j * (mh.length - 3) / MOTORHOME_PANES
				P(parent, Vector3.new(0.3, winHi - winLo + 0.1, 0.35), CFrame.new(mx, (winLo + winHi) / 2, zc + sz * (mh.depth / 2 + 0.125)), frame)
			end
		end
		-- entrance on the end toward the footpath: a glass door 0.1 into the end wall over two
		-- steps (the upper one 0.15 into the end wall, the lower 0.15 into the upper; feet 0.15 and
		-- 0.2 into the apron, widths 3.4 and 3.8, so no faces share a plane)
		local ex = if bx < 0 then 1 else -1
		local endX = bx + ex * mh.length / 2
		local doorZ = zc - mh.depth / 4
		local sill = PADDOCK_Y + 1.1
		P(parent, Vector3.new(0.3, 4.6, 2.8), CFrame.new(endX + ex * 0.05, sill - 0.05 + 2.3, doorZ), {
			Color = MOTORHOME_GLASS,
			Material = Enum.Material.Glass,
			Transparency = 0.15,
			Name = "MotorhomeDoor",
		})
		local stepProps = { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "MotorhomeStep" }
		local stepFoot = bodyBottom - 0.05
		P(parent, Vector3.new(1.15, sill - stepFoot, 3.4), CFrame.new(endX + ex * 0.425, (sill + stepFoot) / 2, doorZ), stepProps)
		local midStep = PADDOCK_Y + 0.55
		P(parent, Vector3.new(1.1, midStep - stepFoot + 0.05, 3.8), CFrame.new(endX + ex * 1.4, (midStep + stepFoot - 0.05) / 2, doorZ), stepProps)
		P(parent, Vector3.new(mh.length - 2, 5, mh.depth - 1.4), CFrame.new(bx, upperTop - 2.5, zc), {
			Color = MOTORHOME_UPPER,
			Material = Enum.Material.Glass,
			Transparency = 0.35,
			Name = "MotorhomeUpper",
		})
		-- the upper deck's mullions on both long sides: from 0.05 into the body to 0.05 into the
		-- roof, 0.15 proud of the glass
		for _, sz in { -1, 1 } do
			for j = 1, MOTORHOME_PANES - 1 do
				local mx = bx - (mh.length - 2) / 2 + j * (mh.length - 2) / MOTORHOME_PANES
				P(parent, Vector3.new(0.3, upperTop - bodyTop, 0.3), CFrame.new(mx, (upperTop + bodyTop) / 2 - 0.05, zc + sz * (mh.depth - 1.4) / 2), frame)
			end
		end
		local roofY = upperTop - 0.1 + 0.4
		P(parent, Vector3.new(mh.length + 1, 0.8, mh.depth + 1), CFrame.new(bx, roofY, zc), { Color = second, Material = SMOOTH, Name = "MotorhomeRoof" })
		-- team-colour light strips under the roof's overhang on both long sides (0.1 up into it), in
		-- the brighter of the team's two colours, so a dark second colour still glows at night
		local primary = Color3.fromHex(team.primary)
		local glowColor = if lum(second) >= lum(primary) then second else primary
		for _, sz in { -1, 1 } do
			local strip = P(parent, Vector3.new(mh.length - 1, 0.3, 0.3), CFrame.new(bx, roofY - 0.4 - 0.05, zc + sz * (mh.depth / 2 + 0.2)), {
				Color = glowColor,
				Material = Enum.Material.Neon,
				CastShadow = false,
				Name = "MotorhomeGlow",
			})
			neon(strip)
		end
		P(parent, Vector3.new(mh.length - 4, 0.3, 4.1), CFrame.new(bx, 7.0, mh.front - 2.0), { Color = second, Material = SMOOTH, Name = "MotorhomeAwning" })
		-- warm lights along the awning's lip, 0.1 up into it
		local lip = P(parent, Vector3.new(mh.length - 5, 0.25, 0.4), CFrame.new(bx, 7.0 - 0.15 + 0.1 - 0.125, mh.front - 3.7), {
			Color = Color3.fromRGB(255, 226, 170),
			Material = Enum.Material.Neon,
			CastShadow = false,
			Name = "MotorhomeLights",
		})
		neon(lip)
	end
end

-- The podium deck stands on the slab lip in front of the garage header under it and, from the main
-- stand's upper rows, hides the header's top along the deck's width (x 19..43), the shadow shifted
-- up to about 16 along it seen from the stand's ends; a single centred name was behind it. That
-- header carries its team's name twice instead, centred in the stretches clear of the deck with 4 to
-- spare each side (in the header's face frame, studs from its left edge): rays from every 20 studs
-- of the main stand (x -110 to 270), every row, seated and standing, find at least one of them clear
-- of the deck from every seat and both from the stand's middle (x -10 to 70). Any other header: nil
-- (the usual names along the band).
local function clearOfPodium(header: BasePart): { { number } }?
	local pod = Circuit.Podium
	local x0, x1 = pod.x - pod.width / 2 - 4, pod.x + pod.width / 2 + 4
	local lx, rx = header.Position.X - header.Size.X / 2, header.Position.X + header.Size.X / 2
	if rx <= x0 or lx >= x1 then
		return nil
	end
	local right, _, w = Decor.faceAxes(header, Enum.NormalId.Front)
	local left = header.Position - right * (w / 2)
	local function u(x: number): number
		return (Vector3.new(x, header.Position.Y, header.Position.Z) - left):Dot(right)
	end
	local out: { { number } } = {}
	for _, st in { { lx, x0 }, { x1, rx } } do
		if st[2] - st[1] >= 6 then
			local a, b = u(st[1]), u(st[2])
			table.insert(out, { math.min(a, b), math.max(a, b) })
		end
	end
	table.sort(out, function(p, q)
		return p[1] < q[1]
	end)
	return out
end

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
	-- walls, floors and roof in light grey (PIT_GREY): white burnt out at night. The garage walls
	-- and floor are darker (GARAGE_GREY) so the bays keep their depth under the night lights.
	local shell = { Color = PIT_GREY, Material = SMOOTH, Name = "PitBuilding" }
	local garage = { Color = GARAGE_GREY, Material = SMOOTH, Name = "PitBuilding" }
	P(parent, Vector3.new(W, 1, zb - zf), CFrame.new(cx, SY - 0.5, cz), { Color = Color3.fromRGB(112, 114, 118), Material = Enum.Material.Concrete, Name = "GarageFloor" })
	-- paddock apron behind the building (the plaza footpath arrives at its far edge)
	local apronZ = zb + 30
	P(parent, Vector3.new(W + 8, 1, apronZ - zb), CFrame.new(cx, PADDOCK_Y - 0.5, (zb + apronZ) / 2), { Color = Color3.fromRGB(128, 130, 134), Material = Enum.Material.Concrete, Name = "PaddockApron" })
	-- end walls run the full depth; the bay dividers stop at the back wall
	for _, x in { x0, x1 } do
		P(parent, Vector3.new(END_T, H1 - SY, zb - zf), CFrame.new(x, (SY + H1) / 2, cz), shell)
	end
	for k = 1, nb - 1 do
		local depth = zb - zf - BACK_T
		P(parent, Vector3.new(DIV_T, H1 - SY, depth), CFrame.new(x0 + k * bay, (SY + H1) / 2, zf + depth / 2), garage)
	end
	P(parent, Vector3.new(W - END_T, H1 - SY, BACK_T), CFrame.new(cx, (SY + H1) / 2, zb - BACK_T / 2), garage)
	for k, team in Teams.List do
		local bx = x0 + (k - 0.5) * bay
		local lx = x0 + (k - 1) * bay + (if k == 1 then END_T else DIV_T) / 2
		local rx = x0 + k * bay - (if k == nb then END_T else DIV_T) / 2
		local col = Color3.fromHex(team.primary)
		-- header over the opening between the walls, team band toward the lane; 0.2 proud of the
		-- wall fronts
		local header = P(parent, Vector3.new(rx - lx, 2.6, 1.2), CFrame.new((lx + rx) / 2, H1 - 1.3, zf + 0.4), { Color = col, Material = SMOOTH, Name = "GarageHeader" })
		Decor.teamBand(header, Enum.NormalId.Front, team, { pps = 16, maxDistance = 1000, segments = clearOfPodium(header) })
		-- back panel inside the bay with the team band
		local panel = P(parent, Vector3.new(rx - lx - 0.8, 9, 0.3), CFrame.new(bx, SY + 5.5, zb - BACK_T - 0.15), { Color = col, Material = SMOOTH, Name = "GaragePanel" })
		Decor.teamBand(panel, Enum.NormalId.Front, team, { pps = 10, maxDistance = 1000 })
		-- paddock door and the team band over it
		P(parent, Vector3.new(6, 8, 0.3), CFrame.new(bx, SY + 4, zb + 0.15), { Color = Color3.fromRGB(34, 36, 40), Material = SMOOTH, Name = "PaddockDoor" })
		local over = P(parent, Vector3.new(10, 2, 0.4), CFrame.new(bx, SY + 9.5, zb + 0.2), { Color = col, Material = SMOOTH, Name = "PaddockSign" })
		Decor.teamBand(over, Enum.NormalId.Back, team, { pps = 16, maxDistance = 1000 })
		-- inside: tyre stacks, a tool chest and a ceiling light flush with the slab
		for _, dx in { -bay / 2 + 5, bay / 2 - 5 } do
			for t = 0, 2 do
				vcyl(parent, 1.1, 3, Vector3.new(bx + dx, SY + 0.55 + t * 1.15, zb - 5), { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "GarageTyre" })
			end
		end
		P(parent, Vector3.new(6, 3.4, 2.2), CFrame.new(bx, SY + 1.7, zb - 3.8), { Color = Color3.fromHex(team.secondary), Material = Enum.Material.Metal, Name = "ToolChest" })
		local lamp = P(parent, Vector3.new(bay - 8, 0.3, 1.2), CFrame.new(bx, H1 - 0.15, cz + 4), { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CastShadow = false, Name = "GarageLight" })
		neon(lamp)
		-- each bay its own small light, so the bays keep their depth at night
		nightLight("PointLight", lamp, { Range = 13, Brightness = 0.55, Color = FLOOD })
	end
	-- first floor: hospitality behind a glass front, a terrace on the slab lip. The slab's underside
	-- (the garages' ceiling) carries a faint fill for the lane edge in front of the bays; each bay
	-- has its own light (above). At 1.4 the fill flooded every bay to near white at night.
	local slabFront = zf - 2
	local slab = P(parent, Vector3.new(W + 2, 1, zb - slabFront), CFrame.new(cx, H1 + 0.5, (slabFront + zb) / 2), shell)
	nightLight("SurfaceLight", slab, { Face = Enum.NormalId.Bottom, Angle = 120, Range = 18, Brightness = 0.35, Color = FLOOD })
	local F = H1 + 1
	local H2 = F + 10.4 -- roof underside
	local gz = zf + 3 -- glass line
	local midY, hh = (F + H2) / 2, H2 - F
	P(parent, Vector3.new(W - 2, hh, 1), CFrame.new(cx, midY, zb - 0.5), shell)
	for _, sx in { -1, 1 } do
		local d = (zb - 1) - (gz - 0.5)
		P(parent, Vector3.new(1, hh, d), CFrame.new(cx + sx * (W / 2 - 1.5), midY, gz - 0.5 + d / 2), shell)
	end
	-- glass sunk 0.1 into the slab and the roof; mullions between the side walls
	P(parent, Vector3.new(W - 4, hh + 0.2, 0.4), CFrame.new(cx, midY, gz), { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.45, Name = "HospitalityGlass" })
	local mullions = math.floor((W - 4) / 12)
	for k = 1, mullions - 1 do
		P(parent, Vector3.new(0.8, hh, 0.9), CFrame.new(x0 + 2 + k * (W - 4) / mullions, midY, gz), { Color = STEEL, Material = Enum.Material.Metal, Name = "Mullion" })
	end
	-- terrace glass and rail along the slab lip, open where the podium balcony juts out over the
	-- pit lane
	local pod = Circuit.Podium
	local gapL, gapR = pod.x - pod.width / 2 - 0.2, pod.x + pod.width / 2 + 0.2
	local ends = { { x0 - 0.8, gapL }, { gapR, x1 + 0.8 } }
	for _, r in ends do
		local len, mx = r[2] - r[1], (r[1] + r[2]) / 2
		P(parent, Vector3.new(len, 1.4, 0.3), CFrame.new(mx, F + 0.7, slabFront + 0.4), { Color = GLASS, Material = Enum.Material.Glass, Transparency = 0.4, Name = "TerraceGlass" })
		P(parent, Vector3.new(len, 0.2, 0.4), CFrame.new(mx, F + 1.5, slabFront + 0.4), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "TerraceRail" })
	end
	podium(parent, slabFront, H1, F, H2)
	-- roof with a deep overhang and lit fascias (split into short signs): the event title toward
	-- the lane, the hospitality club toward the paddock, the title sponsor round the ends
	local roofFront = zf - 5
	P(parent, Vector3.new(W + 4, 1.2, zb - roofFront + 1), CFrame.new(cx, H2 + 0.6, (roofFront + zb + 1) / 2), shell)
	local ink = { Color = INK, Material = SMOOTH, Name = "RoofFascia" }
	signBand(parent, CFrame.new(cx, H2 + 0.5, roofFront - 0.3), W + 4.4, 3, 0.6, ink, 64, function(piece)
		Decor.title(piece, Enum.NormalId.Front, { glow = true, pps = 12, maxDistance = 1600 })
	end)
	signBand(parent, CFrame.new(cx, H2 + 0.5, zb + 1.3), W + 4.4, 3, 0.6, ink, 64, function(piece)
		Decor.banner(piece, Enum.NormalId.Back, TITLE_BRAND, "PADDOCK CLUB", { glow = true, pps = 12, maxDistance = 1600 })
	end)
	-- end fascias close the band round the roof ends (abutting the front and back fascias)
	for _, sx in { -1, 1 } do
		local endFascia = P(parent, Vector3.new(0.6, 2.8, zb + 1.6 - roofFront), CFrame.new(cx + sx * (W / 2 + 1.8), H2 + 0.5, (roofFront + zb + 1) / 2), ink)
		Decor.paint(endFascia, TITLE_BRAND)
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
	motorhomes(parent, x0, bay)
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
		lampBank(parent, bank, width, PIT_ROOF_GLOW, BANK_ANGLE)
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
	-- the official timekeeper on both faces (lit)
	for _, face in { Enum.NormalId.Left, Enum.NormalId.Right } do
		Decor.wrap(beam, face, Circuit.TIMING_BRAND, { glow = true, pps = 12, maxDistance = 1600 })
	end
	P(parent, Vector3.new(3.0, 0.4, z1 - z0 + 0.4), CFrame.new(x, g.beamY + 1.8, (z0 + z1) / 2), { Color = Palette.KerbRed, Material = SMOOTH, Name = "GantryCap" })
	-- header box over the track on the cap (0.1 into it): the event title toward the approach
	-- (-X), the timekeeper toward the stands
	local header = P(parent, Vector3.new(1.8, 4.4, 30), CFrame.new(x, g.beamY + 4.1, Circuit.STRAIGHT_Z), { Color = INK, Material = SMOOTH, Name = "GantryHeader" })
	Decor.title(header, Enum.NormalId.Left, { glow = true, pps = 16, hidden = 0.1, maxDistance = 1600 })
	Decor.wrap(header, Enum.NormalId.Right, Circuit.TIMING_BRAND, { glow = true, pps = 16, hidden = 0.1, maxDistance = 1600 })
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
local FLAG_STANDS = { MainWest = true, MainEast = true, TurnOne = true } -- team flags on the roof
local FASCIA_PIECE = 40 -- longest roof fascia piece: one naming-rights banner each
local STEP_COLOR = Color3.fromRGB(196, 196, 192) -- the stepped concrete under the seats
local ROOF_GREY = Color3.fromRGB(168, 174, 184) -- the grandstand roofs
local FLAG_PITCH = 10 -- pole to pole within a group of roof flags
-- Decor.flag's 7-long flag flies along +X of the stand from 0.1 off its 0.4 pole's axis: the
-- flag's centre is FLAG_FLY from the pole, and pole and flag together take FLAG_SPAN along the roof.
local FLAG_FLY = 3.6
local FLAG_SPAN = 7.3
local ROOF_LOCKUP = 0.6 -- Decor.wrap's lockup height on the roof panel, as a share of its depth
local BAY_LOW = 3 -- the back walls' bay banners start this high (promenade stands)
-- Their resolution: the stacked banners at 8 keep the stand name at 18 px or more; the emblem
-- bays draw only the mark, which holds its shape at 6.
local BAY_PPS, EMBLEM_PPS = 8, 6
-- Least bare panel either side of a group of roof flags. The cloths ride 7.4 to 12 over the panel
-- at its back edge, so from low to the side a group can land on the panel; a stand whose lockups
-- leave less lays out one lockup fewer. At 20 TurnOne dropped to two VOLTRIX lockups and from the
-- air its 350-stud roof read as a lime slab with 150 studs of bare field in the middle, while the
-- flags, flying off the back edge, hardly overlapped the panel; 12 keeps its three (19 either side
-- of each group).
local FLAG_CLEAR = 12

-- A team's seat colour on row r. A primary close to the concrete steps (Silver) reads as bare
-- concrete, so it seats a shade darker with every third row in the team's accent.
local function seatColor(team: Teams.Team, r: number): Color3
	local c = Color3.fromHex(team.primary)
	local d = Vector3.new(c.R - STEP_COLOR.R, c.G - STEP_COLOR.G, c.B - STEP_COLOR.B).Magnitude
	if d > 0.16 then
		return c
	end
	if r % 3 == 2 then
		return Color3.fromHex(team.accent)
	end
	return c:Lerp(Color3.new(0, 0, 0), 0.15)
end

-- Where the roof's team flags fly: the centres (stand x) of `count` flags in the free stretches
-- of a roof panel `w` long whose wrap lays `n` lockups `lw` wide at (i - 0.5) * w / n (Decor.wrap),
-- the end stretches running on to 1 inside the roof's ends (the roof is `len` long). Flags go to
-- mirrored pairs of stretches (or two to the middle one), each time where they leave the most room
-- either side, and sit FLAG_PITCH apart, centred in their stretch, so from the promenade and the
-- air no flag hangs over a letter. Also returns the least room left either side of a group.
local function roofFlagSpots(len: number, w: number, n: number, lw: number, count: number): ({ number }, number)
	local gaps: { { number } } = {}
	for i = 0, n do
		local a = if i == 0 then -len / 2 + 1 else -w / 2 + (i - 0.5) * w / n + lw / 2
		local b = if i == n then len / 2 - 1 else -w / 2 + (i + 0.5) * w / n - lw / 2
		table.insert(gaps, { a, b })
	end
	local m = #gaps
	local counts = table.create(m, 0)
	local function room(g: number, k: number): number
		return if k == 0 then math.huge else (gaps[g][2] - gaps[g][1] - (k - 1) * FLAG_PITCH - FLAG_SPAN) / 2
	end
	local left = count
	while left > 0 do
		local best: number?, bestRoom = nil, -math.huge
		for g = 1, (m + 1) // 2 do
			local middle = g == m + 1 - g
			if middle or left >= 2 then
				local r = room(g, counts[g] + (if middle then math.min(2, left) else 1))
				if r > bestRoom then
					best, bestRoom = g, r
				end
			end
		end
		if not best then
			-- an odd flag left and no middle stretch: the first one
			counts[1] += 1
			left -= 1
		elseif best == m + 1 - best then
			local add = math.min(2, left)
			counts[best] += add
			left -= add
		else
			counts[best] += 1
			counts[m + 1 - best] += 1
			left -= 2
		end
	end
	local spots = {}
	local least = math.huge
	for g, k in counts do
		local mid = (gaps[g][1] + gaps[g][2]) / 2
		for j = 1, k do
			table.insert(spots, mid + (j - (k + 1) / 2) * FLAG_PITCH)
		end
		least = math.min(least, room(g, k))
	end
	table.sort(spots)
	return spots, least
end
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
	local step = { Color = STEP_COLOR, Material = Enum.Material.Concrete, Name = "Step" }
	local brand = Circuit.StandBrands[s.name] or TITLE_BRAND
	local standName = Circuit.StandNames[s.name] or "GRANDSTAND"
	local occupancy = Circuit.FanOccupancy[s.name] or 0.09
	for r = 0, R - 1 do
		local top = base + (r + 1) * rise
		local z0 = r * dz
		P(parent, Vector3.new(L, top, dz), at(0, top / 2, z0 + dz / 2), step)
		-- one team colour per block, top to bottom
		for b = 0, nb - 1 do
			local team = Teams.List[b + 1]
			local bx = -L / 2 + b * (blockL + aisle) + blockL / 2
			P(parent, Vector3.new(blockL, 1.1, 0.9), at(bx, top + 0.55, z0 + dz - 0.45), {
				Color = seatColor(team, r),
				Material = SMOOTH,
				Name = "Seats",
			})
			local slots = math.floor(blockL / 2.3)
			for k = 0, slots - 1 do
				if rng:NextNumber() < occupancy then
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
	-- back wall facing out of the circuit in the naming-rights brand's colour, with the stand name
	local backH = topLast + 4.4
	local backWall = P(parent, Vector3.new(L, backH, 0.6), at(0, backH / 2, D + 0.3), { Color = WHITE, Material = Enum.Material.Concrete, Name = "BackWall" })
	Decor.paint(backWall, brand)
	P(parent, Vector3.new(L + 0.4, 0.4, 1), at(0, backH + 0.2, D + 0.3), { Color = INK, Material = SMOOTH, Name = "Coping" })
	local lit = { pps = 12, maxDistance = 1600 }
	-- roof on columns along the back
	local ry = topLast + 9
	local colZ = D + 1.3
	local nc = math.max(2, math.floor(L / 24) + 1)
	local colStep = (L - 1.6) / (nc - 1)
	for k = 0, nc - 1 do
		P(parent, Vector3.new(1.2, ry, 1.4), at(-L / 2 + 0.8 + k * colStep, ry / 2, colZ), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Column" })
	end
	-- name band on the back wall, split at every column (the joints hide behind them) so each
	-- label sits centred between two columns; the ends stop inside the corner columns. A stand
	-- that backs onto a promenade (the main straight's and Turn One's: players walk and spawn
	-- behind them) hangs a banner the height of the bay instead, from BAY_LOW to the band's top:
	-- the brand, rule and stand name stacked in every other bay, the brand's mark across the
	-- bays between. The 3.2-stud band alone left the lower three quarters of every bay a blank
	-- brand-colour slab, its lockups 20 studs over the promenade's eye line. Same parts and
	-- canvases as the band, at BAY_PPS to hold the pixel area.
	local fromBack = s.z * s.fz < 0
	local cuts = { -(L / 2 - 0.3) }
	for k = 1, nc - 2 do
		table.insert(cuts, -L / 2 + 0.8 + k * colStep)
	end
	table.insert(cuts, L / 2 - 0.3)
	local bayOpts = { pps = BAY_PPS, maxDistance = 1600 }
	local emblemOpts = { pps = EMBLEM_PPS, maxDistance = 1600 }
	for i = 1, #cuts - 1 do
		local a, b = cuts[i], cuts[i + 1]
		if fromBack then
			local h = topLast - 1.6 - BAY_LOW
			local piece = P(parent, Vector3.new(b - a, h, 0.8), at((a + b) / 2, BAY_LOW + h / 2, D + 0.3), { Color = INK, Material = SMOOTH, Name = "BackBanner" })
			if i % 2 == 1 then
				Decor.banner(piece, Enum.NormalId.Back, brand, standName, bayOpts)
			else
				Decor.emblem(piece, Enum.NormalId.Back, brand, emblemOpts)
			end
		else
			local piece = P(parent, Vector3.new(b - a, 3.2, 0.8), at((a + b) / 2, topLast - 3.2, D + 0.3), { Color = INK, Material = SMOOTH, Name = "BackBand" })
			-- the stand name and the brand's logos in turn
			if i % 2 == 1 then
				Decor.banner(piece, Enum.NormalId.Back, brand, standName, lit)
			else
				Decor.wrap(piece, Enum.NormalId.Back, brand, lit)
			end
		end
	end
	local roofBack, roofFront = colZ + 1, -3
	local depth = roofBack - roofFront
	-- mid-grey steel: its underside is the soffit over the seats, which at white burnt out flat
	-- under the seat strip and the roof bank at night (the roof panel covers most of the top)
	P(parent, Vector3.new(L + 4, 0.8, depth), at(0, ry + 0.4, (roofBack + roofFront) / 2), { Color = ROOF_GREY, Material = SMOOTH, Name = "Roof" })
	for k = 0, nc - 1 do
		local x = -L / 2 + 0.8 + k * (L - 1.6) / (nc - 1)
		P(parent, Vector3.new(0.8, 0.6, depth - 1), at(x, ry + 1.1, (roofBack + roofFront) / 2), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "RoofRib" })
	end
	-- one treatment along the whole fascia: equal pieces of about FASCIA_PIECE studs, each with the
	-- naming-rights banner (lockup | stand name) centred, so the lockups repeat at one cadence
	-- (pps 14: the 2.6-stud fascia keeps the stand name at 18 px or more)
	local fascia = { pps = 14, maxDistance = 1600 }
	signBand(parent, at(0, ry + 0.1, roofFront - 0.25), L + 4.4, 2.6, 0.5, { Color = INK, Material = SMOOTH, Name = "RoofFascia" }, FASCIA_PIECE, function(piece)
		Decor.banner(piece, Enum.NormalId.Front, brand, standName, fascia)
	end)
	local glow = P(parent, Vector3.new(L + 4.4, 0.3, 0.5), at(0, ry - 1.35, roofFront - 0.25), { Color = Color3.fromRGB(255, 214, 140), Material = Enum.Material.Neon, CastShadow = false, Name = "RoofGlow" })
	neon(glow)
	-- ends: side walls so the stepped section reads as a solid stand from the side, the stand's
	-- banner on the outer face (the spawn terrace looks at the main stands' inner ends). The wall
	-- itself is dark concrete, so its inner face (seen from the seats and the stand's far end) reads
	-- as structure rather than a blank brand-colour panel.
	for _, sx in { -1, 1 } do
		local endWall = P(parent, Vector3.new(0.6, backH, D + 0.6), at(sx * (L / 2 + 0.3), backH / 2, D / 2), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "EndWall" })
		-- (pps 8: the stacked wordmark draws at 31 to 41 px and the stand name at 25 px or more)
		Decor.banner(endWall, if sx > 0 then Enum.NormalId.Right else Enum.NormalId.Left, brand, standName, { hidden = 0.4, pps = 8, maxDistance = 1600, keepPart = true })
	end
	-- the brand across the roof top for the view from the air: a thin panel laid on the roof ribs
	-- (0.1 down into them, so no rib crosses it), its long side along the stand, from behind the
	-- floodlight bank's posts and frame to the back column line. It reads upright from the side of
	-- the stand that faces its nearest promenade (the plots, the spawn and most flying views): from
	-- the back for the main straight's and Turn One's stands, which back onto the south promenade,
	-- from the track for the Chicane stand, which faces the north one. The lockup count is the
	-- wrap's own spacing rule worked out here (with the tag, so lockW is never short) and passed as
	-- `every`, so the flags below know where the lockups fall. On a stand with roof flags it drops
	-- a lockup while a flag group would keep less than FLAG_CLEAR of bare panel either side.
	local panelL = L - 10
	local lockW = Decor.lockupAspect(brand) * (ROOF_LOCKUP * D + 0.2)
	local lockN = math.max(1, math.floor(panelL / (lockW + math.max(1.5 * D, 0.5 * lockW))))
	local spots: { number }? = nil
	if FLAG_STANDS[s.name] then
		local fit, room = roofFlagSpots(L + 4, panelL, lockN, lockW, #Teams.List)
		while room < FLAG_CLEAR and lockN > 1 do
			lockN -= 1
			fit, room = roofFlagSpots(L + 4, panelL, lockN, lockW, #Teams.List)
		end
		spots = fit
	end
	local roofPanel = P(parent, Vector3.new(D, 0.15, panelL), at(0, ry + 1.4 - 0.1 + 0.075, 0.3 + D / 2) * CFrame.Angles(0, math.rad(if fromBack then -90 else 90), 0), { Color = WHITE, Material = SMOOTH, Name = "RoofBrand" })
	Decor.wrap(roofPanel, Enum.NormalId.Top, brand, { pps = math.min(2.6, 1000 / panelL), maxDistance = 3000, every = panelL / (lockN + 0.5) })
	-- team flags on the main stands' roofs, over the back column line, all flying the same way, in
	-- the stretches between the roof panel's lockups (from the promenade and the air a flag 8 up
	-- hangs over the panel, so it must hang over bare field), each pole clear of the roof ribs.
	-- Each flag carries a band of the team's second colour (Silver alone read as a blank sign).
	if spots then
		for i, team in Teams.List do
			local px = spots[i] - FLAG_FLY
			for k = 0, nc - 1 do
				local rx = -L / 2 + 0.8 + k * colStep
				if math.abs(px - rx) < 0.75 then
					px = rx + (if px < rx then -0.75 else 0.75)
				end
			end
			local flag = Decor.flag(parent, at(px, ry + 0.8, colZ).Position, 8, Color3.fromHex(team.primary), { dir = cf.RightVector })
			-- 0.03 proud of both faces, from 0.05 deeper in the pole than the flag to 0.1 short of
			-- its fly end, so no face of the band lies in one of the flag's
			local fs = flag.Size
			P(parent, Vector3.new(fs.X + 0.06, 1.2, fs.Z - 0.05), flag.CFrame * CFrame.new(0, 0, 0.075), {
				Color = Color3.fromHex(team.secondary),
				Material = SMOOTH,
				CanCollide = false,
				Name = "FlagBand",
			})
		end
	end
	-- seat lights: one strip the length of the stand under the roof (0.1 up into it), lighting
	-- every row
	local seatStrip = P(parent, Vector3.new(L - 4, 0.5, 1.2), at(0, ry - 0.15, D * 0.45), { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CastShadow = false, CanQuery = false, Name = "SeatLight" })
	neon(seatStrip)
	nightLight("SurfaceLight", seatStrip, { Face = Enum.NormalId.Bottom, Angle = 140, Range = 40, Brightness = STAND_SEAT_GLOW, Color = FLOOD })
	-- track floodlights: long banks on posts along the roof's front edge, above the fascia, aimed
	-- at the racing surface in front of the stand (STAND_BANKS of them, 2 apart, each with its own
	-- light). Posts stand between the roof ribs, under a bank with at least 1 to spare; where the
	-- midway point falls in (or within 1 of) the gap between two banks, each bank gets its own post
	-- 1.5 in from its end instead, so no bank end hangs a whole rib bay past its last post.
	local front3 = at(0, 0, 0).Position
	local reachTrack = trackDist(front3, 200)
	local bankY = ry + 3.4
	local tilt = math.clamp(math.deg(math.atan((bankY - SY) / math.max(reachTrack - 1.6, 10))), 25, 60)
	local width = L - 8
	local nBanks = STAND_BANKS[s.name] or 1
	local bankW = (width - (nBanks - 1) * 2) / nBanks
	for b = 1, nBanks do
		local bx = -width / 2 + (b - 0.5) * bankW + (b - 1) * 2
		local bank = at(bx, bankY, -1.6) * CFrame.Angles(math.rad(-tilt), 0, 0)
		lampBank(parent, bank, bankW, standGlow(s.name, nBanks), BANK_ANGLE)
		for k = 0, nc - 2 do
			-- midway between two roof ribs, from 0.1 into the roof
			local px = -L / 2 + 0.8 + (k + 0.5) * colStep
			local off = math.abs(px - bx)
			if off < bankW / 2 - 1 then
				bankPost(parent, bank, px - bx, ry + 0.7)
			elseif nBanks > 1 and off < bankW / 2 + 2 then
				bankPost(parent, bank, math.sign(px - bx) * (bankW / 2 - 1.5), ry + 0.7)
			end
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
	-- side girders (the bridge's brand, lit, toward the traffic), glass balustrade and handrail on top
	local gh = top + UP - GIRDER_BOT
	local brand = Circuit.BridgeBrands[b.name] or TITLE_BRAND
	for _, sx in { -1, 1 } do
		local gx = x + sx * (W / 2 + 0.25)
		local face = if sx < 0 then Enum.NormalId.Front else Enum.NormalId.Back
		signBand(parent, CFrame.new(gx, GIRDER_BOT + gh / 2, zc) * CFrame.Angles(0, math.rad(90), 0), span, gh, 0.5, { Color = INK, Material = SMOOTH, Name = "BridgeFascia" }, 60, function(piece)
			Decor.wrap(piece, face, brand, { glow = true, pps = 12, maxDistance = 1600 })
		end)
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
-- Light budget (Range 60, Shadows off everywhere): 75 lights on the circuit at the current layout
-- (47 lap masts with the 3 Circuit.FloodlightExtras outside Turn One, 2 lane masts, 4 pit wall
-- banks, 7 stand banks with the TurnOne roof's in four, 4 seat strips, 2 pit roof banks, 1 garage
-- ceiling fill, 6 garage bay lights, 2 footbridge lamps).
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
	-- the configured extras (the outside of Turn One), on the nearest clear spot
	for _, e in Circuit.FloodlightExtras do
		local cf, lat, reach = mastSite(e.d, e.side)
		if cf then
			table.insert(taken, cf.Position)
			floodMast(parent, cf, MAST_TOP, reach, MAST_BANK, MAST_GLOW, lat - reach + 6)
		else
			warn(`[Circuit] no clear mast site for the floodlight extra at {e.d}`)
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
-- leg and the south footbridge's piers, which stand in the wall, and stopped short of the podium
-- balcony: at 11.6 to 13.6 up the bank crossed the steps from the start line and the front rows of
-- the grid. A piece left shorter than PIT_WALL_MIN_BANK (between the gantry leg and the podium)
-- stays bare rather than take a light of its own; the gantry, the pit roof banks and the
-- neighbouring banks' ends light that stretch.
local PIT_WALL_TILT = 75
local PIT_WALL_MIN_BANK = 20
-- The post under the end of the bank that stops at the gantry leg's west side stands this far in
-- from that end (every other end post stands 1 in). At 1 in, at x -5, it crossed the podium's
-- winning step from the west grid (half the number from (-35, 4, -296)). Every post cuts the
-- podium from somewhere on the grid; at x -7.25 it falls on the winning step from the fewest grid
-- seats, and the frame overhangs it by only 3.
local PIT_WALL_LEG_INSET = 3.25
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
	local pod = Circuit.Podium
	cut(pod.x - pod.width / 2 - 2, pod.x + pod.width / 2 + 2)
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
			if w >= PIT_WALL_MIN_BANK then
				local bank = CFrame.new((a + b) / 2, bankY, bankZ) * tilted
				lampBank(parent, bank, w, PIT_WALL_GLOW, BANK_ANGLE)
				local posts = math.max(1, math.floor(w / 24))
				local legEnd = math.abs(b - (Circuit.Gantry.x - 4)) < 0.01
				for j = 0, posts do
					local along = -w / 2 + 1 + j * (w - 2) / posts
					if j == posts and legEnd then
						along = w / 2 - PIT_WALL_LEG_INSET
					end
					bankPost(parent, bank, along, PIT_WALL_H - 0.1)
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

-- ─────────────────────────────── venue furniture ───────────────────────────────
-- Built after the floodlights and never added to `taken` or `banks`, so the lighting is laid out
-- exactly as without it: the giant screens, trackside hoardings and TV camera towers.
local HOARDING_CHORD = 59.6 -- longest hoarding chord (+0.2 at each end stays one 60-stud piece)
local HOARDING_SAG = 0.5 -- the barrier line may stray this far from a chord
local HOARDING_MIN = 10 -- shortest stretch of hoarding
local HOARDING_BACK_PPS = 8 -- the backs' wrap (the fronts are Decor.hoarding's 12)
local HOARDING_THICK = 0.5 -- every board
local HOARDING_GAP = 0.1 -- each board stops this short of its chord's ends (a post covers the joint)
local HOARDING_POST = 0.8 -- the square joint posts, 0.15 taller than the boards
local KINK = math.cos(math.rad(12)) -- sharper turns of the barrier line between samples are kinks
local TOWER_HEIGHT = 9
local TOWER_FRONT = 2.4 -- camera tower: its name plate's front face from the truss axis
local TOWER_CORNER = 3.2 -- ... and the deck's corners, rounded up

local function screenFrame(sc: Circuit.Screen): CFrame
	local p = Vector3.new(sc.x, TURF_Y, sc.z)
	return CFrame.lookAt(p, p + Vector3.new(sc.fx, 0, sc.fz))
end

-- Horizontal gap from p to a screen's footprint (header width; panel front to the feet's back).
local function screenGap(sc: Circuit.Screen, p: Vector3): number
	local l = screenFrame(sc):PointToObjectSpace(Vector3.new(p.X, TURF_Y, p.Z))
	local dx = math.max(0, math.abs(l.X) - (sc.width + 2.4) / 2)
	local dz = math.max(0, -0.65 - l.Z, l.Z - 2.2)
	return math.sqrt(dx * dx + dz * dz)
end

-- Horizontal distance from p to the segment a..b.
local function segmentDist(p: Vector3, a: Vector3, b: Vector3): number
	local q, fa, ab = flat(p), flat(a), flat(b) - flat(a)
	local t = math.clamp((q - fa):Dot(ab) / math.max(ab:Dot(ab), 1e-6), 0, 1)
	return (q - (fa + ab * t)).Magnitude
end

type HoardingLine = { a: Vector3, b: Vector3, thick: number }

-- Hoardings `back` behind the barrier line where it is armco without a catch fence (and its
-- neighbouring samples are too, so no end comes near a tyre wall or fence), in chords that keep
-- within HOARDING_SAG of the line. Every board is the same thickness and height, so the tops run
-- level; each stops HOARDING_GAP short of its chord's ends, and a square steel post stands on every
-- chord end, a little taller and thicker than the board, covering the joint (the boards never
-- meet, so no faces share a plane). Both faces carry the zone's wrap above the armco line (the
-- backs face the adjacent track at T13).
local function hoardings(parent: Instance): { HoardingLine }
	local lines: { HoardingLine } = {}
	type Pt = { p: Vector3, out: Vector3, d: number }
	for _, h in Circuit.Hoardings do
		local samples = barrierSamples[h.side] or {}
		local m = #samples
		local function sample(i: number): Sample
			return samples[((i - 1) % m) + 1]
		end
		local function armco(i: number): boolean
			local s = sample(i)
			return s.ok and s.kind == "armco" and not s.fence
		end
		-- armco on both sides too, and no kink in the barrier line next to it (where a chord meets
		-- the offset line the lines 3 behind them cross, and chords there would fold back)
		local function usable(i: number): boolean
			local r = sample(i).right
			return armco(i - 1) and armco(i) and armco(i + 1) and r:Dot(sample(i - 1).right) > KINK and r:Dot(sample(i + 1).right) > KINK
		end
		local groups: { { Pt } } = {}
		local open: { Pt }? = nil
		for i, s in samples do
			local inRange = if h.from <= h.to then s.d >= h.from and s.d <= h.to else s.d >= h.from or s.d <= h.to
			if inRange and usable(i) then
				local pt = { p = Vector3.new(s.p.X, TURF_Y, s.p.Z) + s.right * h.back, out = s.right, d = s.d }
				if open then
					table.insert(open, pt)
				else
					open = { pt }
					table.insert(groups, open :: { Pt })
				end
			else
				open = nil
			end
		end
		local postFoot, postTop = TURF_Y - 0.15, TURF_Y + h.lift + h.height + 0.15
		local function post(p: Vector3, along: Vector3)
			local c = flat(p) + Vector3.new(0, (postFoot + postTop) / 2, 0)
			P(parent, Vector3.new(HOARDING_POST, postTop - postFoot, HOARDING_POST), CFrame.lookAt(c, c + along), {
				Color = Palette.SteelDark,
				Material = Enum.Material.Metal,
				Name = "HoardingPost",
			})
		end
		for _, pts in groups do
			-- a stretch too short to carry a logo is left bare
			local k = if #pts > 1 and (flat(pts[#pts].p) - flat(pts[1].p)).Magnitude >= HOARDING_MIN then 1 else #pts
			local prevDir: Vector3? = nil
			while k < #pts do
				-- grow the chord while every point it skips stays near it
				local j = k + 1
				while j < #pts do
					local a, b = pts[k].p, pts[j + 1].p
					local fits = (flat(b) - flat(a)).Magnitude <= HOARDING_CHORD
					for q = k + 1, j do
						if fits and segmentDist(pts[q].p, a, b) > HOARDING_SAG then
							fits = false
						end
					end
					if not fits then
						break
					end
					j += 1
				end
				local a, b = pts[k], pts[j]
				local dir = flat(b.p - a.p).Unit
				-- a post on the chord's start, square to the bisector of this chord and the last
				post(a.p, if prevDir then (prevDir + dir).Unit else dir)
				-- the board stands `lift` up (Decor.hoarding's ground point, sunk 0.1) on a mid-grey
				-- plinth from the turf (0.1 thinner and 0.05 shorter at each end, so no face of it
				-- lies in one of the board's; its top 0.2 up inside the board). The back carries the
				-- same wrap at a lower resolution (it is seen from farther away).
				local brand = zoneBrand((a.d + b.d) / 2)
				local up = Vector3.new(0, h.lift, 0)
				for _, piece in Decor.hoarding(parent, a.p + up + dir * HOARDING_GAP, b.p + up - dir * HOARDING_GAP, h.height, brand, {
					facing = -(a.out + b.out),
					thick = HOARDING_THICK,
					sink = 0.1,
				}) do
					Decor.wrap(piece, Enum.NormalId.Back, brand, { hidden = 0.1, pps = HOARDING_BACK_PPS, joined = true })
				end
				local p1, p2 = a.p + dir * (HOARDING_GAP + 0.05), b.p - dir * (HOARDING_GAP + 0.05)
				local foot, top = TURF_Y - 0.1, TURF_Y + h.lift + 0.1
				local mid = (flat(p1) + flat(p2)) / 2 + Vector3.new(0, (foot + top) / 2, 0)
				P(parent, Vector3.new(HOARDING_THICK - 0.1, top - foot, (flat(p2) - flat(p1)).Magnitude), CFrame.lookAt(mid, mid + dir), {
					Color = Palette.ConcreteDark,
					Material = Enum.Material.Concrete,
					Name = "HoardingBase",
				})
				table.insert(lines, { a = a.p - dir * HOARDING_POST / 2, b = b.p + dir * HOARDING_POST / 2, thick = HOARDING_POST })
				prevDir = dir
				k = j
				if k >= #pts then
					post(b.p, dir)
				end
			end
		end
	end
	return lines
end

-- True when a camera tower at p keeps clear of the stands and buildings (4), the masts, marshal
-- posts and boards (12 between centres), the screens (6) and the hoardings (4).
local function towerClear(p: Vector3, lines: { HoardingLine }): boolean
	if not (inZone(p, 6) and siteClear(p, 4) and spotFree(p, 12)) then
		return false
	end
	for _, sc in Circuit.Screens do
		if screenGap(sc, p) < TOWER_CORNER + 6 then
			return false
		end
	end
	for _, ln in lines do
		if segmentDist(p, ln.a, ln.b) < TOWER_FRONT + ln.thick / 2 + 4 then
			return false
		end
	end
	return true
end

-- TV camera towers 10 behind the barrier near each candidate's lap distance (the nearest clear
-- spot up to TOWER_SHIFT along the lap, since a mast may stand on the spot itself), facing the
-- track; a candidate with no clear spot is skipped.
local TOWER_SHIFT = { 0, 12, -12, 24, -24, 36, -36 }
local function cameraTowers(parent: Instance, lines: { HoardingLine })
	local rng = Random.new(31)
	for _, c in Circuit.CameraTowers do
		for _, o in TOWER_SHIFT do
			local cf = behindBarrier((c.d + o) / lapLength, c.side, 10)
			if cf and towerClear(cf.Position, lines) then
				Decor.cameraTower(parent, cf + Vector3.new(0, TURF_Y, 0), TOWER_HEIGHT, { brand = "lumenta", crew = true, rng = rng })
				break
			end
		end
	end
end

-- The masts are laid out without the screens, and the Turn One screen stands in their line: a
-- layout change that brings a mast foot, marshal post or bank end within SCREEN_KEEP of a screen's
-- footprint is reported, so the screen's place in Config/Circuit gets moved with it.
local SCREEN_KEEP = 6
local function venue(parent: Model)
	for _, sc in Circuit.Screens do
		local sm = model(sc.name)
		Decor.screen(sm, screenFrame(sc), sc.width, sc.height, { clearance = sc.clearance, brand = sc.brand })
		sm.Parent = parent
		local near = false
		for _, q in taken do
			near = near or screenGap(sc, q) < SCREEN_KEEP
		end
		for _, k in banks do
			near = near or math.min(screenGap(sc, k.a), screenGap(sc, k.b), screenGap(sc, (k.a + k.b) / 2)) < SCREEN_KEEP
		end
		if near then
			warn(`[Circuit] {sc.name} stands within {SCREEN_KEEP} studs of a floodlight mast or marshal post`)
		end
	end
	local hm = model("Hoardings")
	local lines = hoardings(hm)
	hm.Parent = parent
	local tm = model("CameraTowers")
	cameraTowers(tm, lines)
	tm.Parent = parent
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
	section("Venue", venue)
	return root
end

CircuitBuild.lapLength = function(): number
	layout()
	return lapLength
end

return CircuitBuild
