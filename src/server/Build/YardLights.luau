--!strict
-- Yard Lights (t_yardlights): cheap work lights for night laps. Tall wooden poles, each with a
-- cross-arm and two yellow work-light heads back to back, a string of bulbs between two of the
-- paddock poles and a battered diesel generator on a pallet. Where they stand comes from
-- Config/Land.yardLights (the paddock, the camp while it stands, and round the lap) and is checked
-- there against the pads, the spots, the keep-outs, the spawn mat and the track; on the Dirt Track
-- the poles also count as yard props, so its dressing keeps off them (Land.DirtLights).
--
-- Night only: every light is named and tagged NightLight and every lens and bulb is tagged
-- NightNeon, so the client's DayNight switches them with the island (the workspace Night
-- attribute, Lighting.ClockTime when the server publishes none). One light per pole and one or two
-- per string, Shadows off, so a plot carries 16 at most (Land keeps the counts there).
--
-- Plot-local, ground top at y = 0. Posts, sandbags and the pallet sink a little into the ground so
-- no bottom face sits on it; every stacked piece touches with opposite faces or is offset.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Land = require(Shared.Config.Land)
local Palette = require(script.Parent.Palette)
local Builder = require(script.Parent.Builder)
local Breakable = require(script.Parent.Breakable)

type Ctx = Builder.Ctx

local ID = "t_yardlights"
local POLE_D = 0.9 -- post diameter
local SINK = 0.5 -- post depth below the ground
local HEIGHT: { [number]: number } = { [60] = 14, [50] = 13.5, [40] = 11 } -- post height by light range
-- Light output, kept low on purpose: with Shadows off the pools overlap across the whole yard, and
-- the night look's exposure and ambient (Services/DayNight NIGHT_LOOK) sit under them. At 1.2-1.5
-- on the poles and 0.9 on the bulbs the lit dirt came out brighter than noon. Target: ground under
-- the lights at most about 80% of its noon brightness on screen, still clearly above unlit night.
local BRIGHTNESS: { [number]: number } = { [60] = 0.55, [50] = 0.5, [40] = 0.45 }
local BULB_BRIGHTNESS = 0.35 -- the lit bulbs on a string
local BULB_RANGE = 28
local LAMP_YELLOW = Color3.fromRGB(214, 168, 46)
local LAMP_WARM = Color3.fromRGB(255, 228, 182) -- lens and light colour
local BULB_WARM = Color3.fromRGB(255, 206, 140)
local GEN_RED = Color3.fromRGB(150, 58, 40)

local function deco(color: Color3, material: Enum.Material, name: string): Geometry.PartProps
	return { Color = color, Material = material, CanCollide = false, CanQuery = false, CanTouch = false, Name = name }
end

local function nightLight(parent: Instance, range: number, brightness: number, color: Color3)
	local light = Instance.new("PointLight")
	light.Name = "NightLight"
	light.Range = range
	light.Brightness = brightness
	light.Color = color
	light.Shadows = false
	light.Parent = parent
	CollectionService:AddTag(light, "NightLight")
end

local function neon(part: BasePart)
	CollectionService:AddTag(part, "NightNeon")
end

-- One work-light head hanging under the arm at `mount` (world), facing `dir` (flat unit vector),
-- tilted down: a yellow box with a frosted lens on its face and a stem up to the arm.
local function lampHead(m: Model, mount: Vector3, dir: Vector3)
	local stem = 0.35
	Geometry.part(m, Vector3.new(0.2, stem, 0.2), CFrame.new(mount - Vector3.new(0, stem / 2, 0)), deco(Palette.SteelDark, Enum.Material.Metal, "LampStem"))
	-- the head turns about the bottom of the stem, its top centre on it
	local pivot = CFrame.lookAt(mount - Vector3.new(0, stem, 0), mount - Vector3.new(0, stem, 0) + dir) * CFrame.Angles(math.rad(-25), 0, 0)
	local head = pivot * CFrame.new(0, -0.6, 0)
	Geometry.part(m, Vector3.new(1.6, 1.2, 0.8), head, deco(LAMP_YELLOW, Enum.Material.SmoothPlastic, "LampHead"))
	-- lens: back face inside the housing, front face 0.06 proud of it
	local lens = Geometry.part(m, Vector3.new(1.3, 0.9, 0.12), head * CFrame.new(0, 0, -0.4), deco(LAMP_WARM, Enum.Material.Neon, "Lens"))
	neon(lens)
end

-- A pole: post (solid), cross-arm bolted to its side along the facing line, a head under each end
-- of the arm (one toward the facing point, one away), the light between them, the cable down the
-- back to a junction box, two sandbags at the foot. Returns the post's axis top, for the strings.
local function pole(ctx: Ctx, m: Model, p: Land.YardPole): CFrame
	local rng = ctx.rng
	local h = HEIGHT[p.range] or 13
	local fx, fz = p.fx - p.x, p.fz - p.z
	local fl = math.sqrt(fx * fx + fz * fz)
	local yaw = if fl > 1e-3 then math.atan2(-fx, -fz) else 0
	-- the base frame: at the ground, -Z toward the facing point, leaning a degree or two
	local base = ctx.CF(p.x, 0, p.z) * CFrame.Angles(0, yaw, 0) * CFrame.Angles(math.rad(rng:NextNumber(-1.5, 1.5)), 0, math.rad(rng:NextNumber(-1.5, 1.5)))
	Breakable.pole(Geometry.cylinder(m, h + SINK, POLE_D, base * CFrame.new(0, (h - SINK) / 2, 0) * CFrame.Angles(0, 0, math.rad(90)), {
		Color = Palette.WoodDark,
		Material = Enum.Material.Wood,
		CanTouch = false,
		Name = "LightPole",
	}))
	-- cross-arm bolted to the pole's side (+X), its face tangent to the post
	local armY = h - 0.8
	local arm = base * CFrame.new(POLE_D / 2 + 0.25, armY, 0)
	Geometry.part(m, Vector3.new(0.5, 0.5, 3.6), arm, deco(Palette.Wood, Enum.Material.Wood, "CrossArm"))
	local fwd = base:VectorToWorldSpace(Vector3.new(0, 0, -1))
	local flat = Vector3.new(fwd.X, 0, fwd.Z).Unit
	for _, s in { 1, -1 } do
		lampHead(m, (arm * CFrame.new(0, -0.25, -1.45 * s)).Position, flat * s)
	end
	local glow = Instance.new("Attachment")
	glow.Name = "LightPoint"
	glow.Position = Vector3.new(0, -1.2, 0)
	glow.Parent = Geometry.part(m, Vector3.new(0.4, 0.2, 0.8), arm * CFrame.new(0, 0.35, 0), deco(Palette.SteelDark, Enum.Material.Metal, "ArmClamp"))
	nightLight(glow, p.range, BRIGHTNESS[p.range] or 0.5, LAMP_WARM)
	-- cable down the back of the post (away from the facing point) from the arm to knee height,
	-- through a junction box; the strings of bulbs leave the posts across the facing line
	local cableZ = POLE_D / 2 + 0.06
	Geometry.part(m, Vector3.new(0.12, armY - 1, 0.12), base * CFrame.new(0, (armY - 0.25 + 0.75) / 2, cableZ), deco(Palette.Black, Enum.Material.SmoothPlastic, "Cable"))
	Geometry.part(m, Vector3.new(0.6, 0.8, 0.35), base * CFrame.new(0, 4.2, cableZ + 0.06 + 0.175), deco(Palette.ConcreteDark, Enum.Material.Metal, "JunctionBox"))
	-- sandbags either side of the foot, sunk a touch (inside Land's POLE_R footprint)
	for _, s in { 1, -1 } do
		local bag = ctx.CF(p.x, 0, p.z) * CFrame.Angles(0, yaw + math.rad(90 + rng:NextNumber(-20, 20)), 0) * CFrame.new(0, 0.2, s * (POLE_D / 2 + 0.34))
		Breakable.stay(Geometry.part(m, Vector3.new(1, 0.5, 0.6), bag, deco(Palette.Rope, Enum.Material.Fabric, "Sandbag")))
	end
	return base * CFrame.new(0, h, 0)
end

-- A sagging string of bulbs from pole top `a` to pole top `b` (their axis tops), hung `drop`
-- below the tops; bulbs every 4 studs, `lights` of them lighting up the ground (Land counts them).
local function bulbString(m: Model, a: CFrame, b: CFrame, lights: number)
	local drop = 1.6
	local pa, pb = a.Position - Vector3.new(0, drop, 0), b.Position - Vector3.new(0, drop, 0)
	local flat = Vector3.new(pb.X - pa.X, 0, pb.Z - pa.Z)
	local span = flat.Magnitude
	if span < 8 then
		return
	end
	local dir = flat.Unit
	-- start and end on the post surfaces, not on their axes
	pa += dir * (POLE_D / 2 - 0.1)
	pb -= dir * (POLE_D / 2 - 0.1)
	span -= POLE_D - 0.2
	local sag = span * 0.035
	local function at(u: number): Vector3
		local p = pa:Lerp(pb, u)
		return p - Vector3.new(0, 4 * sag * u * (1 - u), 0)
	end
	local segs = math.max(6, math.floor(span / 5))
	for k = 0, segs - 1 do
		local p, q = at(k / segs), at((k + 1) / segs)
		Geometry.part(m, Vector3.new(0.1, 0.1, (q - p).Magnitude), CFrame.lookAt((p + q) / 2, q), deco(Palette.Black, Enum.Material.SmoothPlastic, "BulbWire"))
	end
	local bulbs = math.floor(span / 4)
	-- the lit bulbs spread evenly along the string
	local lit: { [number]: boolean } = {}
	for j = 1, lights do
		lit[math.floor((bulbs + 1) * j / (lights + 1) + 0.5)] = true
	end
	for k = 1, bulbs do
		local w = at(k / (bulbs + 1))
		-- a holder clipped round the wire, the bulb screwed into its foot
		Geometry.part(m, Vector3.new(0.18, 0.25, 0.18), CFrame.new(w - Vector3.new(0, 0.125, 0)), deco(Palette.Black, Enum.Material.SmoothPlastic, "BulbHolder"))
		local bulb = Geometry.ball(m, 0.45, CFrame.new(w - Vector3.new(0, 0.45, 0)), deco(BULB_WARM, Enum.Material.Neon, "Bulb"))
		neon(bulb)
		if lit[k] then
			nightLight(bulb, BULB_RANGE, BULB_BRIGHTNESS, BULB_WARM)
		end
	end
end

-- The generator: a red diesel set on a pallet, exhaust up, cable to the nearest pole's foot.
local function generator(ctx: Ctx, m: Model, g: { number }, poles: { Land.YardPole })
	local x, z = g[1], g[2]
	local near: Land.YardPole? = nil
	local best = math.huge
	for _, p in poles do
		local d = (p.x - x) ^ 2 + (p.z - z) ^ 2
		if d < best then
			best, near = d, p
		end
	end
	local yaw = if near then math.deg(math.atan2(-(near.x - x), -(near.z - z))) else 0
	local base = ctx.CF(x, 0, z, yaw)
	-- pallet: three runners and a deck, the runners sunk a touch
	for _, s in { -1, 0, 1 } do
		Geometry.part(m, Vector3.new(0.5, 0.4, 2.4), base * CFrame.new(s * 1.4, 0.15, 0), deco(Palette.WoodDark, Enum.Material.Wood, "PalletRunner"))
	end
	Geometry.part(m, Vector3.new(3.4, 0.15, 2.6), base * CFrame.new(0, 0.35 + 0.075, 0), deco(Palette.Wood, Enum.Material.WoodPlanks, "PalletDeck"))
	local top = 0.5
	Geometry.part(m, Vector3.new(3, 1.7, 1.9), base * CFrame.new(0, top + 0.85, 0.1), { Color = GEN_RED, Material = Enum.Material.Metal, CanTouch = false, Name = "Generator" })
	-- frame rails along the body's top edges, the control panel on its face, fuel cap and exhaust
	for _, s in { 1, -1 } do
		Geometry.part(m, Vector3.new(3.2, 0.2, 0.2), base * CFrame.new(0, top + 1.7 + 0.1, 0.1 + s * 0.85), deco(Palette.SteelDark, Enum.Material.Metal, "GenRail"))
	end
	Geometry.part(m, Vector3.new(1.2, 0.8, 0.1), base * CFrame.new(-0.6, top + 0.95, 0.1 - 0.95 - 0.05), deco(Palette.Black, Enum.Material.SmoothPlastic, "GenPanel"))
	Geometry.cylinder(m, 0.2, 0.5, base * CFrame.new(0.7, top + 1.7 + 0.1, 0.1) * CFrame.Angles(0, 0, math.rad(90)), deco(Palette.Black, Enum.Material.Metal, "FuelCap"))
	Geometry.cylinder(m, 1.1, 0.25, base * CFrame.new(-1.15, top + 1.7 + 0.55, 0.5) * CFrame.Angles(0, 0, math.rad(90)), deco(Palette.RustDark, Enum.Material.Metal, "Exhaust"))
	-- the cable from the panel to the nearest pole, ending just inside both (below the pole's own
	-- cable, which stops at knee height, and above its sandbags)
	if near then
		local from = (base * CFrame.new(-0.6, top + 0.6, 0.1 - 0.95 - 0.03)).Position
		local foot = ctx.W(near.x, 0.6, near.z)
		local d = Vector3.new(foot.X - from.X, 0, foot.Z - from.Z)
		local to = foot - d.Unit * (POLE_D / 2 - 0.05)
		Geometry.part(m, Vector3.new(0.12, 0.12, (to - from).Magnitude), CFrame.lookAt((from + to) / 2, to), deco(Palette.Black, Enum.Material.SmoothPlastic, "GenCable"))
	end
end

local function build(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	local spots: { [string]: Land.SpotRect } = {}
	for key, s in ctx.spots do
		local cf = ctx.origin:ToObjectSpace(s.cframe)
		local p, rv = cf.Position, cf.RightVector
		spots[key] = { x = p.X, z = p.Z, ax = rv.X, az = rv.Z, hl = s.length / 2, hd = s.depth / 2 }
	end
	local lay = Land.yardLights({ tier = ctx.tier, stage = stage, spots = spots }, ctx.owned.t_flood == true)
	-- each pole is breakable (a car snaps it and it topples); a string of bulbs falls with
	-- either of its poles
	local tops: { CFrame } = {}
	local props: { Model } = {}
	for i, p in lay.poles do
		props[i] = Breakable.new(m, "YardPole", ctx.CF(p.x, 0, p.z))
		tops[i] = pole(ctx, props[i], p)
	end
	for _, s in lay.strings do
		local str = Instance.new("Model")
		str.Name = "BulbString"
		str.Parent = m
		bulbString(str, tops[s[1]], tops[s[2]], s[3])
		Breakable.link(props[s[1]], str)
		Breakable.link(props[s[2]], str)
	end
	if lay.generator then
		generator(ctx, m, lay.generator, lay.poles)
	end
end

Builder.register({
	{
		name = "YardLights",
		signature = function(ctx: Ctx)
			if not ctx.owned[ID] then
				return nil
			end
			-- version last, after a separator, so the Flood Lights flag can't read as part of it
			-- (v5: the asphalt circuits' Builder spots moved, 2026-11-30)
			return ("t%d s%d f%s v5"):format(ctx.tier, ctx.derived.facilityStage, Builder.flags(ctx.owned, { "t_flood" }))
		end,
		build = build,
	},
})

return {}
