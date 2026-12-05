--!strict
-- Christmas decorations (Config/Season.Christmas; DESIGN.md "Seasonal: Christmas"). Built once at
-- server start under workspace.Festive, after the world and the plots (Main.server); the island
-- pads' clusters follow once workspace IslandReady is set. With Season.Christmas false nothing is
-- built and an old workspace.Festive is removed.
--
-- Where everything stands is Util/FestivePlan (tools/test_festive.luau keeps it off the roads, the
-- circuit, the pit lane, the paddock gates, the plaza's props and the footpaths):
--   Plaza          the giant tree (five octagonal tiers, Neon baubles, a gold star, presents round
--                  its trunk) by the hub, three snowmen; present piles in the Robux Showroom
--   Infield        a tree and a snowman by the north footbridge's path, a snowman by the south one's
--   Plot1..Plot6   at each paddock gate: candy canes either side of the apron, a tree with presents
--                  and a snowman on the fence-side sidewalk (where the lamps and hedges leave room)
--   PromenadeNorth / PromenadeSouth  string lights between neighbouring lamps along the fence side,
--                  linked to both lamps (Build/Breakable.link) so a toppled lamp takes its strings
--   PitBuilding    wreaths on the pit building's end walls and beside each paddock door
--   Gantry         a garland of bulbs along the start gantry's cap and a wreath on its header
--   QuayLawns      snowmen on the lawns beside the outer paddocks
--   Island         a snowman and a tree beside the corner lamps of each island pad
--
-- Every piece is a decoration prop (Build/TrackLayers' rule): never collides, never blocks a
-- raycast or a touch, anchored, small bits cast no shadow. The one exception is the giant tree's
-- trunk, which players bump into. Each cluster is its own Atomic model so it streams in whole.
-- Lights: the giant tree's star and three warm glows inside it, and one glow on each gate and
-- infield tree's star, every one a NightLight (on at night only); the rest is Neon.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Season = require(Shared.Config.Season)
local Island = require(Shared.Config.Island)
local FestivePlan = require(Shared.Util.FestivePlan)
local Breakable = require(script.Parent.Breakable)

local Festive = {}

local rgb = Color3.fromRGB
local V = Vector3.new
local SMOOTH = Enum.Material.SmoothPlastic
local NEON = Enum.Material.Neon

local PINE = rgb(30, 98, 58)
local PINE_DARK = rgb(22, 78, 46)
local PINE_LIGHT = rgb(40, 116, 68)
local TRUNK = rgb(102, 68, 42)
local SNOWBALL = rgb(246, 248, 255)
local COAL = rgb(26, 26, 30)
local CARROT = rgb(242, 128, 36)
local TWIG = rgb(92, 62, 38)
local HAT = rgb(30, 30, 36)
local STAR = rgb(255, 208, 86)
local BERRY = rgb(214, 26, 36)
local BOW = rgb(198, 24, 38)
local WIRE = rgb(30, 32, 36)
local CANE_RED = rgb(214, 30, 40)
local CANE_WHITE = rgb(248, 248, 250)
local GLOW = rgb(255, 214, 150) -- the warm night glow of the trees
local BAUBLES = { rgb(222, 32, 44), rgb(255, 196, 64), rgb(70, 140, 255), rgb(236, 238, 255), rgb(196, 64, 220) }
local BULBS = { rgb(255, 64, 64), rgb(70, 220, 100), rgb(255, 200, 80), rgb(80, 150, 255), rgb(255, 238, 210) }
local GIFT_BOX = { rgb(206, 34, 44), rgb(32, 132, 70), rgb(40, 96, 200), rgb(240, 240, 244), rgb(140, 60, 190), rgb(232, 170, 40) }
local GIFT_RIBBON = { rgb(255, 210, 90), rgb(248, 248, 250), rgb(214, 30, 40) }
local SCARVES = { rgb(206, 34, 44), rgb(32, 132, 70), rgb(40, 96, 200) }

local count = { parts = 0, lights = 0 }

-- Decoration props: never collides, never blocks a raycast or a touch.
local function deco(color: Color3, material: Enum.Material, name: string, shadow: boolean?): Geometry.PartProps
	return {
		Color = color,
		Material = material,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = shadow == true,
		Name = name,
	}
end

local function part(parent: Instance, size: Vector3, cf: CFrame, props: Geometry.PartProps): Part
	count.parts += 1
	return Geometry.part(parent, size, cf, props)
end

local function ball(parent: Instance, d: number, at: Vector3, props: Geometry.PartProps): Part
	count.parts += 1
	return Geometry.ball(parent, d, CFrame.new(at), props)
end

-- Cylinder standing upright, centred at `at`.
local function vcyl(parent: Instance, h: number, d: number, at: Vector3, props: Geometry.PartProps): Part
	count.parts += 1
	return Geometry.cylinder(parent, h, d, CFrame.new(at) * CFrame.Angles(0, 0, math.rad(90)), props)
end

-- Cylinder from a to b (its ends `extra` past both points).
local function rod(parent: Instance, a: Vector3, b: Vector3, d: number, extra: number, props: Geometry.PartProps): Part?
	local len = (b - a).Magnitude
	if len < 1e-3 then
		return nil
	end
	count.parts += 1
	return Geometry.cylinder(parent, len + 2 * extra, d, CFrame.lookAt((a + b) / 2, b) * CFrame.Angles(0, math.rad(90), 0), props)
end

local function tri(parent: Instance, a: Vector3, b: Vector3, c: Vector3, thick: number, props: Geometry.PartProps)
	local w1, w2 = Geometry.triangle(parent, a, b, c, thick, props)
	if w1 then
		count.parts += 1
	end
	if w2 then
		count.parts += 1
	end
end

local function glow(parent: BasePart, range: number, brightness: number)
	local l = Instance.new("PointLight")
	l.Name = "NightLight"
	l.Range = range
	l.Brightness = brightness
	l.Color = GLOW
	l.Shadows = false
	l.Parent = parent
	CollectionService:AddTag(l, "NightLight")
	count.lights += 1
end

local function model(parent: Instance, name: string, atomic: boolean): Model
	local m = Instance.new("Model")
	m.Name = name
	if atomic then
		m.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	end
	m.Parent = parent
	return m
end

-- The flat frame of a spot: at its ground, local -Z along its facing.
local function frameOf(x: number, y: number, z: number, fx: number, fz: number): CFrame
	local at = V(x, y, z)
	local f = V(fx, 0, fz)
	if f.Magnitude < 1e-3 then
		f = V(0, 0, -1)
	end
	return CFrame.lookAt(at, at + f.Unit)
end

-- ─────────────────────────────── pieces ───────────────────────────────
-- A flat five-pointed star in the plane of `cf` (its X right, Y up), facing along cf's -Z, with a
-- ball at its heart; `ro` the points' radius.
local function flatStar(parent: Instance, cf: CFrame, ro: number, thick: number): Part
	local ri = ro * 0.42
	local props = deco(STAR, NEON, "Star")
	local function p(r: number, deg: number): Vector3
		local a = math.rad(deg)
		return (cf * CFrame.new(math.cos(a) * r, math.sin(a) * r, 0)).Position
	end
	for k = 0, 4 do
		local top = 90 + k * 72
		tri(parent, p(ri * 1.02, top - 36), p(ro, top), p(ri * 1.02, top + 36), thick, props)
	end
	return ball(parent, ri * 2.1, cf.Position, props)
end

-- A present standing on `cf` (its ground, yawed): box, two ribbons round it, a bow on top.
local function present(parent: Instance, cf: CFrame, size: Vector3, box: Color3, ribbon: Color3)
	local c = cf * CFrame.new(0, size.Y / 2, 0)
	part(parent, size, c, deco(box, SMOOTH, "Present", true))
	local r = deco(ribbon, SMOOTH, "Ribbon")
	local w = math.min(size.X, size.Z) * 0.18
	part(parent, V(size.X + 0.08, size.Y + 0.08, w), c, r)
	part(parent, V(w, size.Y + 0.1, size.Z + 0.1), c, r)
	ball(parent, w * 2.2, (c * CFrame.new(0, size.Y / 2 + w * 0.5, 0)).Position, deco(ribbon, SMOOTH, "Bow"))
end

-- `n` presents round `at` (ground), between radius r0 and r1, sizes s0..s1.
local function presents(parent: Instance, at: Vector3, n: number, r0: number, r1: number, s0: number, s1: number, rng: Random, startDeg: number?, spanDeg: number?)
	local a0 = startDeg or rng:NextNumber(0, 360)
	local span = spanDeg or 360
	for k = 0, n - 1 do
		local a = math.rad(a0 + span * (k + rng:NextNumber(0.15, 0.85)) / n)
		local r = rng:NextNumber(r0, r1)
		local size = V(rng:NextNumber(s0, s1), rng:NextNumber(s0 * 0.7, s1 * 0.9), rng:NextNumber(s0, s1))
		local cf = CFrame.new(at + V(math.cos(a) * r, 0, math.sin(a) * r)) * CFrame.Angles(0, rng:NextNumber(0, math.pi), 0)
		present(parent, cf, size, GIFT_BOX[rng:NextInteger(1, #GIFT_BOX)], GIFT_RIBBON[rng:NextInteger(1, #GIFT_RIBBON)])
	end
end

export type Tier = { r: number, y: number, h: number } -- base radius, base height over the ground, height
type TreeOpts = {
	tiers: { Tier },
	sides: number,
	thick: number,
	trunkD: number,
	trunkSolid: boolean,
	baubleD: number,
	baublesPerTier: number,
	floors: boolean, -- a disc under each tier (seen from beneath the giant tree)
	starR: number,
	crossStar: boolean, -- two stars crossed at right angles (the giant tree) or one facing front
	innerGlows: boolean,
}

-- A stylised fir: `sides`-sided cone tiers (each face two exact wedges), alternate tiers turned
-- half a side, Neon baubles on the faces, a gold star on top. `base` at the ground, -Z the front.
-- Returns the star's heart (for a night glow).
local function tree(parent: Instance, base: CFrame, o: TreeOpts, rng: Random): Part
	local g = base.Position
	local tiers = o.tiers
	local top = tiers[#tiers].y + tiers[#tiers].h
	local trunkH = tiers[1].y + 1.5
	if o.trunkSolid then
		count.parts += 1
		Geometry.cylinder(parent, trunkH, o.trunkD, CFrame.new(g + V(0, trunkH / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), {
			Color = TRUNK,
			Material = Enum.Material.Wood,
			Name = "TreeTrunk",
		})
	else
		vcyl(parent, trunkH, o.trunkD, g + V(0, trunkH / 2, 0), deco(TRUNK, Enum.Material.Wood, "TreeTrunk"))
	end
	local n = o.sides
	local half = math.pi / n
	local bauble = 0
	for i, t in tiers do
		local rot = if i % 2 == 0 then half else 0
		local c = g + V(0, t.y, 0)
		local apex = c + V(0, t.h, 0)
		local props = deco(if i % 2 == 0 then PINE else PINE_DARK, SMOOTH, "TreeTier", true)
		local function corner(j: number): Vector3
			local a = rot + j * 2 * half
			return c + V(math.cos(a) * t.r, 0, math.sin(a) * t.r)
		end
		for j = 0, n - 1 do
			tri(parent, corner(j), corner(j + 1), apex, o.thick, props)
		end
		local inner = t.r * math.cos(half) -- the faces' middle lines
		if o.floors then
			local floor = vcyl(parent, 0.3, 2 * (inner - o.thick), c + V(0, 0.2, 0), deco(PINE_DARK, SMOOTH, "TreeFloor"))
			if o.innerGlows and i >= 2 and i <= 4 then
				glow(floor, 16, 0.8)
			end
		end
		-- baubles on the faces' middle lines, alternately low and high
		local step = math.max(1, math.floor(n / o.baublesPerTier))
		for j = 0, n - 1, step do
			bauble += 1
			local f = if (j // step) % 2 == 0 then 0.2 else 0.46
			local a = rot + (2 * j + 1) * half
			local r = inner * (1 - f) + o.baubleD * 0.12
			local at = c + V(math.cos(a) * r, f * t.h - o.baubleD * 0.25, math.sin(a) * r)
			ball(parent, o.baubleD * rng:NextNumber(0.85, 1.15), at, deco(BAUBLES[(bauble % #BAUBLES) + 1], NEON, "Bauble"))
		end
	end
	-- the star: its lowest points just inside the top tier's tip, facing the front
	local starCf = CFrame.new(g + V(0, top + o.starR * 0.55, 0)) * base.Rotation
	local heart = flatStar(parent, starCf, o.starR, o.starR * 0.18)
	if o.crossStar then
		flatStar(parent, starCf * CFrame.Angles(0, math.rad(90), 0), o.starR, o.starR * 0.18)
	end
	return heart
end

local GIANT: TreeOpts = {
	tiers = {
		{ r = 13, y = 6.5, h = 13 },
		{ r = 11, y = 12.5, h = 12 },
		{ r = 9, y = 18.5, h = 11 },
		{ r = 7, y = 24, h = 10 },
		{ r = 4.8, y = 29, h = 9.5 },
	},
	sides = 8,
	thick = 1,
	trunkD = 3.6,
	trunkSolid = true,
	baubleD = 1.5,
	baublesPerTier = 8,
	floors = true,
	starR = 2.8,
	crossStar = true,
	innerGlows = true,
}

local SMALL: TreeOpts = {
	tiers = {
		{ r = 3.4, y = 1.8, h = 4.6 },
		{ r = 2.7, y = 4.2, h = 4.0 },
		{ r = 1.9, y = 6.6, h = 3.6 },
	},
	sides = 6,
	thick = 0.5,
	trunkD = 0.9,
	trunkSolid = false,
	baubleD = 0.6,
	baublesPerTier = 3,
	floors = false,
	starR = 1.1,
	crossStar = false,
	innerGlows = false,
}

-- A snowman on `base` (its ground), facing cf's -Z: three snowballs, coal eyes and buttons, a
-- carrot nose, a scarf, a top hat and twig arms.
local function snowman(parent: Instance, base: CFrame, rng: Random)
	local function at(x: number, y: number, z: number): Vector3
		return (base * CFrame.new(x, y, z)).Position
	end
	local snow = deco(SNOWBALL, Enum.Material.Snow, "Snowball", true)
	ball(parent, 4.2, at(0, 1.9, 0), snow)
	ball(parent, 3.1, at(0, 4.55, 0), snow)
	ball(parent, 2.2, at(0, 6.55, 0), snow)
	local coal = deco(COAL, SMOOTH, "Coal")
	for _, sx in { -1, 1 } do
		ball(parent, 0.3, at(sx * 0.38, 6.8, -0.93), coal)
	end
	for _, dy in { -0.55, 0, 0.55 } do
		ball(parent, 0.32, at(0, 4.55 + dy, -math.sqrt(1.55 ^ 2 - dy * dy) - 0.02), coal)
	end
	rod(parent, at(0, 6.55, -0.9), at(0, 6.5, -1.95), 0.3, 0, deco(CARROT, SMOOTH, "Carrot"))
	local scarf = deco(SCARVES[rng:NextInteger(1, #SCARVES)], Enum.Material.Fabric, "Scarf")
	count.parts += 1
	Geometry.cylinder(parent, 0.5, 2.5, base * CFrame.new(0, 5.75, 0) * CFrame.Angles(0, 0, math.rad(90)), scarf)
	part(parent, V(0.55, 1.6, 0.22), base * CFrame.new(0.55, 5.0, -1.2) * CFrame.Angles(math.rad(-12), 0, math.rad(8)), scarf)
	local hat = deco(HAT, SMOOTH, "Hat")
	count.parts += 2
	Geometry.cylinder(parent, 0.18, 2.3, base * CFrame.new(0, 7.5, 0) * CFrame.Angles(0, 0, math.rad(90)), hat)
	Geometry.cylinder(parent, 1.5, 1.5, base * CFrame.new(0, 8.3, 0) * CFrame.Angles(0, 0, math.rad(90)), hat)
	for _, sx in { -1, 1 } do
		rod(parent, at(sx * 1.3, 5.0, 0), at(sx * 3.0, 6.1, -0.2), 0.18, 0, deco(TWIG, Enum.Material.Wood, "Twig"))
	end
end

-- A candy cane on `base` (its ground), the hook curling toward cf's -Z; red and white bands.
local function cane(parent: Instance, base: CFrame)
	local H = 4.4 -- shaft top
	local R = 0.6 -- hook radius
	local d = 0.42
	local k = 0
	local function band(a: Vector3, b: Vector3)
		k += 1
		rod(parent, a, b, d, d * 0.12, deco(if k % 2 == 0 then CANE_WHITE else CANE_RED, SMOOTH, "CandyCane"))
	end
	local function at(y: number, z: number): Vector3
		return (base * CFrame.new(0, y, z)).Position
	end
	local bands = 5
	for i = 0, bands - 1 do
		band(at(H * i / bands, 0), at(H * (i + 1) / bands, 0))
	end
	local prev = at(H, 0)
	for i = 1, 4 do
		local a = math.pi * i / 4
		local q = at(H + math.sin(a) * R, -R + math.cos(a) * R)
		band(prev, q)
		prev = q
	end
	band(prev, at(H - 0.45, -2 * R))
end

-- A wreath of `d` across at `centre`, facing `facing` (unit, horizontal): a ring of pine segments,
-- red berries on the front, a red bow with two tails at the top. `both` puts berries and a bow on
-- the back too (a wreath seen from both sides).
local function wreath(parent: Instance, centre: Vector3, facing: Vector3, d: number, both: boolean)
	local cf = CFrame.lookAt(centre, centre + facing)
	local tube = d * 0.16
	local R = d / 2 - tube / 2
	local segs = if d > 6 then 14 else 10
	for s = 0, segs - 1 do
		local a0, a1 = 2 * math.pi * s / segs, 2 * math.pi * (s + 1) / segs
		local p = (cf * CFrame.new(math.cos(a0) * R, math.sin(a0) * R, 0)).Position
		local q = (cf * CFrame.new(math.cos(a1) * R, math.sin(a1) * R, 0)).Position
		rod(parent, p, q, tube, tube * 0.3, deco(if s % 2 == 0 then PINE else PINE_LIGHT, SMOOTH, "Wreath", true))
	end
	for _, side in (if both then { -1, 1 } else { -1 }) :: { number } do
		for _, deg in { 200, 250, 290, 340 } do
			local a = math.rad(deg)
			ball(parent, tube * 0.5, (cf * CFrame.new(math.cos(a) * R, math.sin(a) * R, side * tube * 0.42)).Position, deco(BERRY, NEON, "Berry"))
		end
		local bowAt = cf * CFrame.new(0, R, side * tube * 0.55)
		local bow = deco(BOW, Enum.Material.Fabric, "Bow")
		part(parent, V(tube * 1.9, tube * 0.95, 0.25), bowAt, bow)
		for _, sx in { -1, 1 } do
			part(parent, V(tube * 0.4, tube * 1.6, 0.18), bowAt * CFrame.new(sx * tube * 0.35, -tube * 0.95, 0) * CFrame.Angles(0, 0, math.rad(sx * 22)), bow)
		end
	end
end

-- Bulbs on a sagging string from a to b (same height), the wire in `wireSegs` straight pieces,
-- a bulb every `pitch` hanging just under it.
local function bulbString(parent: Instance, a: Vector3, b: Vector3, sag: number, wireSegs: number, pitch: number, first: number)
	local function at(u: number): Vector3
		return a:Lerp(b, u) - V(0, 4 * sag * u * (1 - u), 0)
	end
	local wire = deco(WIRE, SMOOTH, "LightWire")
	for k = 0, wireSegs - 1 do
		rod(parent, at(k / wireSegs), at((k + 1) / wireSegs), 0.1, 0.05, wire)
	end
	local span = (b - a).Magnitude
	local bulbs = math.max(1, math.floor(span / pitch + 0.5) - 1)
	for k = 1, bulbs do
		local p = at(k / (bulbs + 1))
		ball(parent, 0.5, p - V(0, 0.32, 0), deco(BULBS[((first + k) % #BULBS) + 1], NEON, "Bulb"))
	end
end

-- ─────────────────────────────── the clusters ───────────────────────────────
local function buildSpot(group: Model, s: FestivePlan.Spot)
	local rng = Random.new(1225 + s.seed * 7)
	local base = frameOf(s.x, s.y, s.z, s.fx, s.fz)
	local m = model(group, s.kind, true)
	if s.kind == "GiantTree" then
		glow(tree(m, base, GIANT, rng), 20, 1.1)
		-- a snowy skirt round the trunk and a ring of presents under the lowest tier
		vcyl(m, 0.25, 10, base.Position + V(0, 0.12, 0), deco(SNOWBALL, Enum.Material.Snow, "TreeSkirt"))
		presents(m, base.Position, 12, 6.5, 13.5, 1.8, 3.2, rng)
	elseif s.kind == "Tree" then
		local heart = tree(m, base, SMALL, rng)
		if s.group ~= "Island" then
			glow(heart, 12, 0.9) -- a warm glow from the star at night (the pads' trees go without)
		end
		-- three presents in front of the tree (toward the road / the pad), inside its footprint
		local yaw = math.deg(math.atan2(s.fz, s.fx))
		presents(m, base.Position, 3, 2.2, 3.0, 0.9, 1.5, rng, yaw - 80, 160)
	elseif s.kind == "Snowman" then
		snowman(m, base, rng)
	elseif s.kind == "Presents" then
		presents(m, base.Position, 3, 0.4, 1.0, 1.2, 1.9, rng)
	elseif s.kind == "Cane" then
		cane(m, base)
	end
end

-- The promenade lamps (Build/WorldHub promenades: Breakable "Lamp" models pivoted at their base),
-- keyed by their rounded x and the promenade's side.
local function promenadeLamps(): { [string]: Model }
	local out: { [string]: Model } = {}
	local world = workspace:FindFirstChild("World")
	local prom = world and world:FindFirstChild("Promenades")
	if not prom then
		return out
	end
	for _, ch in prom:GetChildren() do
		if ch:IsA("Model") and ch.Name == "Lamp" then
			local p = ch.WorldPivot.Position
			out[("%d:%d"):format(math.floor(p.X + 0.5), if p.Z > 0 then 1 else -1)] = ch
		end
	end
	return out
end

local function buildSpans(root: Instance)
	local lamps = promenadeLamps()
	local groups: { [string]: Model } = {}
	for i, sp in FestivePlan.spans() do
		local g = groups[sp.group]
		if not g then
			g = model(root, sp.group, false)
			groups[sp.group] = g
		end
		local m = model(g, "StringLights", true)
		bulbString(m, V(sp.x0, sp.y, sp.z), V(sp.x1, sp.y, sp.z), sp.sag, 6, 5, i)
		-- a toppled lamp takes the strings it holds down with it (client Breakables)
		local side = if sp.z > 0 then 1 else -1
		for _, x in { sp.x0, sp.x1 } do
			local lamp = lamps[("%d:%d"):format(math.floor(x + 0.5), side)]
			if lamp then
				Breakable.link(lamp, m)
			end
		end
		if i % 12 == 0 then
			task.wait()
		end
	end
end

local function buildPit(root: Instance)
	local g = model(root, "PitBuilding", false)
	for _, w in FestivePlan.wreaths() do
		wreath(model(g, "Wreath", true), V(w.x, w.y, w.z), V(w.fx, 0, w.fz), w.d, false)
	end
end

local function buildGantry(root: Instance)
	local spec = FestivePlan.gantry()
	local m = model(root, "Gantry", true)
	local garland = deco(PINE, SMOOTH, "Garland")
	local k = 0
	for _, run in spec.runs do
		for _, sx in { -1, 1 } do
			local x = spec.x + sx * spec.sideX
			local y = spec.capTop + 0.3
			rod(m, V(x, y, run[1]), V(x, y, run[2]), 0.6, 0, garland)
			local n = math.max(1, math.floor((run[2] - run[1]) / 2.5))
			for j = 0, n do
				k += 1
				ball(m, 0.42, V(x, y + 0.36, run[1] + (run[2] - run[1]) * j / n), deco(BULBS[(k % #BULBS) + 1], NEON, "Bulb"))
			end
		end
	end
	wreath(m, V(spec.x, spec.wreathY, spec.wreathZ), V(-1, 0, 0), spec.wreathD, true)
end

-- The island pads (Island/Roads: workspace.Island.Roads.Pads.<id>, a Breakable "Lamp" near each
-- corner, pivoted at its foot looking in): a snowman in from one lamp, a tree in from another,
-- each kept out of the pad's landmarks and parking rectangles (Config/Island PadLayouts).
local function buildIsland(root: Instance)
	local roads = workspace:FindFirstChild("Island")
	roads = roads and roads:FindFirstChild("Roads")
	local padsRoot = roads and roads:FindFirstChild("Pads")
	if not padsRoot then
		warn("[Festive] no island pads to dress (workspace.Island.Roads.Pads)")
		return
	end
	local g = model(root, "Island", false)
	for _, pd in Island.Pads do
		local pm = padsRoot:FindFirstChild(pd.id)
		if not pm then
			continue
		end
		local a = math.rad(pd.rot or 0)
		local ux, uz = math.cos(a), math.sin(a)
		local function padUV(p: Vector3): (number, number)
			local rx, rz = p.X - pd.x, p.Z - pd.z
			return rx * ux + rz * uz, -rx * uz + rz * ux
		end
		local function fits(p: Vector3, r: number): boolean
			local u, v = padUV(p)
			if math.abs(u) > pd.hx - 2 - r or math.abs(v) > pd.hz - 2 - r then
				return false
			end
			for _, rect in (Island.PadLayouts[pd.id] or {}) :: { Island.PadRect } do
				if u > rect.u0 - r - 2 and u < rect.u1 + r + 2 and v > rect.v0 - r - 2 and v < rect.v1 + r + 2 then
					return false
				end
			end
			return true
		end
		local lamps: { CFrame } = {}
		for _, ch in pm:GetDescendants() do
			if ch:IsA("Model") and ch.Name == "Lamp" then
				table.insert(lamps, ch.WorldPivot)
			end
		end
		table.sort(lamps, function(p: CFrame, q: CFrame): boolean
			if math.abs(p.X - q.X) > 0.5 then
				return p.X < q.X
			end
			return p.Z < q.Z
		end)
		local pm2 = model(g, pd.id, false)
		local wants = { { kind = "Snowman", r = FestivePlan.SNOWMAN_R, inward = 7 }, { kind = "Tree", r = FestivePlan.TREE_R, inward = 9 } }
		local w = 1
		for i, cf in lamps do
			if w > #wants then
				break
			end
			local want = wants[w]
			local look = V(cf.LookVector.X, 0, cf.LookVector.Z)
			if look.Magnitude < 1e-3 then
				continue
			end
			local p = cf.Position + look.Unit * want.inward
			if fits(p, want.r) then
				-- facing the pad's middle
				local toMid = V(pd.x - p.X, 0, pd.z - p.Z)
				local f = if toMid.Magnitude > 1e-3 then toMid.Unit else look.Unit
				buildSpot(pm2, {
					kind = want.kind,
					group = "Island",
					x = p.X,
					y = cf.Position.Y,
					z = p.Z,
					r = want.r,
					fx = f.X,
					fz = f.Z,
					seed = 500 + i + #pd.id,
				})
				w += 1
			end
		end
	end
end

local function root(): Folder
	local old = workspace:FindFirstChild("Festive")
	if old then
		old:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = "Festive"
	f.Parent = workspace
	return f
end

local function report(what: string)
	print(("[Festive] %s: %d parts, %d lights so far"):format(what, count.parts, count.lights))
end

-- Builds the decorations round the hub (the island pads follow on their own once IslandReady).
function Festive.build()
	if not Season.Christmas then
		local old = workspace:FindFirstChild("Festive")
		if old then
			old:Destroy()
		end
		return
	end
	count.parts, count.lights = 0, 0
	local f = root()
	local groups: { [string]: Model } = {}
	for i, s in FestivePlan.spots() do
		local g = groups[s.group]
		if not g then
			g = model(f, s.group, false)
			groups[s.group] = g
		end
		buildSpot(g, s)
		if i % 6 == 0 then
			task.wait()
		end
	end
	buildSpans(f)
	buildPit(f)
	buildGantry(f)
	report("hub")
	task.spawn(function()
		while workspace:GetAttribute("IslandReady") ~= true do
			workspace:GetAttributeChangedSignal("IslandReady"):Wait()
		end
		if f.Parent then
			local ok, err = pcall(buildIsland, f)
			if not ok then
				warn("[Festive] island pads not dressed: " .. tostring(err))
			end
			report("with the island pads")
		end
	end)
end

-- For tools: the running totals of the last build.
function Festive.counts(): { parts: number, lights: number }
	return { parts = count.parts, lights = count.lights }
end

return Festive
