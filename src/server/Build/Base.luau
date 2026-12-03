--!strict
-- Plot base: the ground, the wasteland round the owned land, the team fence (round the owned land
-- only, so it moves out as land is bought), the owner door with its laser curtain, and the spawn
-- mat by the start line. Land rects come from Config/Land.
--
-- All ground slabs are 4 thick with their tops at y = 0 and only ever abut (owned yard and lawn,
-- wasteland round them). Everything lying on the ground stands on it with a real height step.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local World = require(Shared.Config.World)
local Land = require(Shared.Config.Land)
local Catalog = require(Shared.Config.Catalog)
local Format = require(Shared.Util.Format)
local Palette = require(script.Parent.Palette)
local Builder = require(script.Parent.Builder)
local Decor = require(script.Parent.Decor)
local TrackEdge = require(script.Parent.TrackEdge)

local HALF_X = World.PLOT_SIZE_X / 2
local HALF_Z = World.PLOT_SIZE_Z / 2
local DOOR_X = World.DOOR_LOCAL_X
local DOOR_W = World.DOOR_WIDTH
local FENCE_H = 9 -- the team fence's top rail (2026-11-23: was 7, low enough to jump onto)

local YARD = Color3.fromRGB(128, 104, 76) -- packed dirt under the camp
local SCRUB = Color3.fromRGB(104, 128, 64) -- unmowed lawn round the Dirt Track
local SCRUB_DARK = Color3.fromRGB(96, 120, 60)
local WASTE = Color3.fromRGB(140, 128, 82) -- dead grass on the land for sale
local WASTE_DIRT = Color3.fromRGB(128, 110, 76)
local WASTE_DARK = Color3.fromRGB(126, 118, 74)
local ROCK = Color3.fromRGB(122, 118, 110)
local OLD_WOOD = Color3.fromRGB(110, 92, 70)

type Rect = Land.Rect

-- Ground slab, top at y = 0.
local function slab(ctx: Builder.Ctx, m: Model, x0: number, x1: number, z0: number, z1: number, props: Geometry.PartProps)
	if x1 - x0 < 0.05 or z1 - z0 < 0.05 then
		return
	end
	Geometry.part(m, Vector3.new(x1 - x0, 4, z1 - z0), ctx.CF((x0 + x1) / 2, -2, (z0 + z1) / 2), props)
end

-- The parts of the plot outside the owned rect: west, east and back bands.
local function wasteBands(own: Rect): { Rect }
	return {
		{ x0 = -HALF_X, x1 = own.x0, z0 = -HALF_Z, z1 = HALF_Z },
		{ x0 = own.x1, x1 = HALF_X, z0 = -HALF_Z, z1 = HALF_Z },
		{ x0 = own.x0, x1 = own.x1, z0 = own.z1, z1 = HALF_Z },
	}
end

-- ─────────────────────────────── ground ───────────────────────────────
local function ground(ctx: Builder.Ctx, m: Model)
	local own = Land.rect(ctx.derived.land)
	local pz = Builder.PADDOCK_Z
	local stage = ctx.derived.facilityStage
	-- paddock (promenade side): packed dirt round the container camp, concrete from the workshop on
	slab(ctx, m, own.x0, own.x1, -HALF_Z, pz, if stage == 0
		then { Color = YARD, Material = Enum.Material.Ground, Name = "Yard" }
		else { Color = Palette.Concrete, Material = Enum.Material.Concrete, Name = "Paddock" })
	-- lawn: rough and unmowed round the Dirt Track, mowing stripes once there is a real circuit
	local depth = own.z1 - pz
	local stripes = math.max(1, math.floor(depth / 20 + 0.5))
	local sd = depth / stripes
	local a, b = if ctx.tier == 0 then SCRUB else Palette.Grass, if ctx.tier == 0 then SCRUB_DARK else Palette.GrassDark
	for i = 0, stripes - 1 do
		slab(ctx, m, own.x0, own.x1, pz + sd * i, pz + sd * (i + 1), {
			Color = if i % 2 == 0 then a else b,
			Material = Enum.Material.Grass,
			Name = "Grass",
		})
	end
	if stage >= 1 then
		-- a kerb-height concrete edge between paddock and lawn (reads as a clean border), cut where
		-- the track link crosses it (Land.trackLink), so the road stays flush
		local lx0, lx1 = Land.LINK_X0, Land.LINK_X1
		for _, run in { { own.x0, lx0 }, { lx1, own.x1 } } do
			if run[2] - run[1] > 0.5 then
				Geometry.part(m, Vector3.new(run[2] - run[1], 0.3, 1), ctx.CF((run[1] + run[2]) / 2, 0.15, pz), {
					Color = Palette.ConcreteDark,
					Material = Enum.Material.Concrete,
					CanCollide = false,
					Name = "Edge",
				})
			end
		end
	end
	for _, r in wasteBands(own) do
		slab(ctx, m, r.x0, r.x1, r.z0, r.z1, { Color = WASTE, Material = Enum.Material.Grass, Name = "Wasteland" })
	end
end

-- ─────────────────────────────── wasteland ───────────────────────────────
local function deco(color: Color3, material: Enum.Material, name: string): Geometry.PartProps
	return { Color = color, Material = material, CanCollide = false, CanQuery = false, CanTouch = false, Name = name }
end

-- Flat disc lying on the ground, top `top` above it.
local function patch(ctx: Builder.Ctx, m: Model, x: number, z: number, d: number, top: number, props: Geometry.PartProps)
	local p = Geometry.cylinder(m, 0.2, d, ctx.CF(x, top - 0.1, z) * CFrame.Angles(0, 0, math.rad(90)), props)
	p.CastShadow = false
end

local function weedTuft(ctx: Builder.Ctx, m: Model, x: number, z: number, rng: Random)
	local props = deco(Palette.Weed:Lerp(WASTE, rng:NextNumber(0.2, 0.7)), Enum.Material.Grass, "Weed")
	local spin = rng:NextNumber(0, 180)
	for k = 0, 1 do
		local h = rng:NextNumber(1.2, 2.4)
		local cf = ctx.CF(x, 0, z, spin + k * 90 + rng:NextNumber(-15, 15)) * CFrame.Angles(math.rad(rng:NextNumber(-12, 12)), 0, 0)
		Geometry.wedge(m, Vector3.new(0.1, h, 0.9), cf * CFrame.new(0, h / 2 - 0.15, 0), props)
	end
end

local function rock(ctx: Builder.Ctx, m: Model, x: number, z: number, rng: Random)
	local s = rng:NextNumber(1.4, 3.6)
	local size = Vector3.new(s, s * rng:NextNumber(0.45, 0.7), s * rng:NextNumber(0.7, 1.1))
	local cf = ctx.CF(x, size.Y * 0.32, z, rng:NextNumber(0, 360)) * CFrame.Angles(math.rad(rng:NextNumber(-14, 14)), 0, math.rad(rng:NextNumber(-14, 14)))
	-- solid, so it takes queries like any colliding part (VehicleService's exit checks, the cameras,
	-- the wheel casts); CanQuery = true only spells that out, since CanQuery = false needs CanCollide off
	Geometry.part(m, size, cf, { Color = ROCK:Lerp(WASTE_DIRT, rng:NextNumber(0, 0.4)), Material = Enum.Material.Slate, CanQuery = true, Name = "Rock" })
end

-- Hand-painted "LAND FOR SALE" board on two crooked posts, readable from both sides, turned to
-- face (fx, fz).
local function saleSign(ctx: Builder.Ctx, m: Model, x: number, z: number, fx: number, fz: number, lt: Land.Tier, rng: Random)
	local yaw = math.deg(math.atan2(fx - x, fz - z)) + 180 -- the board's -Z (Front) faces (fx, fz)
	local base = ctx.CF(x, 0, z, yaw)
	local wood = { Color = OLD_WOOD, Material = Enum.Material.Wood, Name = "SignPost" }
	for _, sx in { -3.2, 3.2 } do
		local lean = math.rad(rng:NextNumber(-5, 5))
		Geometry.part(m, Vector3.new(0.5, 7.2, 0.5), base * CFrame.new(sx, 3.3, 0.45) * CFrame.Angles(lean, 0, 0), wood)
	end
	local board = Geometry.part(m, Vector3.new(8.4, 4.2, 0.3), base * CFrame.new(0, 4.6, 0) * CFrame.Angles(0, 0, math.rad(rng:NextNumber(-3, 3))), {
		Color = Palette.Plywood,
		Material = Enum.Material.WoodPlanks,
		Name = "SaleSign",
	})
	local it = lt.id and Catalog.ById[lt.id]
	local price = if it then Format.cash(it.price) else ""
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local gui = Instance.new("SurfaceGui")
		gui.Name = "SaleText"
		gui.Face = face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 32
		gui.LightInfluence = 0.6
		local function line(text: string, y: number, h: number, color: Color3)
			local t = Instance.new("TextLabel")
			t.BackgroundTransparency = 1
			t.Position = UDim2.fromScale(0.06, y)
			t.Size = UDim2.fromScale(0.88, h)
			t.FontFace = Decor.MARKER
			t.Text = text
			t.TextScaled = true
			t.TextColor3 = color
			t.Parent = gui
		end
		line("LAND FOR SALE", 0.06, 0.42, Color3.fromRGB(176, 36, 30))
		line(string.upper(lt.name), 0.5, 0.24, Color3.fromRGB(40, 34, 28))
		line(price, 0.74, 0.2, Color3.fromRGB(40, 34, 28))
		gui.Parent = board
	end
end

-- Rotten posts with a sagging wire along the plot's outer edge where it runs through wasteland.
local function oldFence(ctx: Builder.Ctx, m: Model, a: Vector3, b: Vector3, rng: Random, inWaste: (number, number) -> boolean)
	local len = (b - a).Magnitude
	local n = math.max(1, math.floor(len / 30 + 0.5))
	local last: Vector3? = nil
	local wood = { Color = OLD_WOOD, Material = Enum.Material.Wood, CollisionGroup = "CarBarrier", Name = "OldPost" }
	local wire = deco(Palette.SteelDark, Enum.Material.Metal, "OldWire")
	for i = 0, n do
		local p = a:Lerp(b, i / n)
		local standing = inWaste(p.X, p.Z) and rng:NextNumber() > 0.18
		if standing then
			local h = rng:NextNumber(3.4, 4.6)
			local cf = ctx.CF(p.X, 0, p.Z, rng:NextNumber(0, 360)) * CFrame.Angles(math.rad(rng:NextNumber(-9, 9)), 0, math.rad(rng:NextNumber(-9, 9)))
			Geometry.part(m, Vector3.new(0.5, h + 0.6, 0.5), cf * CFrame.new(0, h / 2 - 0.3, 0), wood)
			local top = Vector3.new(p.X, h - 0.8, p.Z)
			if last and rng:NextNumber() > 0.3 then
				local q = last :: Vector3
				local mid = (top + q) / 2 - Vector3.new(0, 0.5, 0)
				local span = (top - q).Magnitude
				Geometry.part(m, Vector3.new(0.08, 0.08, span), ctx.origin * CFrame.lookAt(mid, mid + (top - q)), wire)
			end
			last = top
		else
			last = nil
		end
	end
end

local function wasteland(ctx: Builder.Ctx, m: Model)
	local level = ctx.derived.land
	local own = Land.rect(level)
	local rng = ctx.rng
	-- signs first: props keep clear of them
	local clear: { { number } } = {}
	for _, lt in Land.Tiers do
		local s = lt.sign
		if lt.level > level and s and not Land.inside(own, s[1], s[2], -6) then
			local fx = math.clamp(s[1], own.x0, own.x1)
			local fz = math.clamp(s[2], own.z0, own.z1)
			saleSign(ctx, m, s[1], s[2], fx, fz, lt, rng)
			table.insert(clear, { s[1], s[2] })
		end
	end
	local function nearSign(x: number, z: number, r: number): boolean
		for _, c in clear do
			if (c[1] - x) ^ 2 + (c[2] - z) ^ 2 < r * r then
				return true
			end
		end
		return false
	end
	local function inWaste(x: number, z: number): boolean
		return not Land.inside(own, x, z, -3)
	end
	-- patchy ground on a jittered grid: one patch per cell at most, sized so neighbours never touch
	local CELL, JIT = 40, 9
	for _, band in wasteBands(own) do
		local cols = math.floor((band.x1 - band.x0) / CELL)
		local rows = math.floor((band.z1 - band.z0) / CELL)
		if cols >= 1 and rows >= 1 then
			local cw, ch = (band.x1 - band.x0) / cols, (band.z1 - band.z0) / rows
			for i = 0, cols - 1 do
				for j = 0, rows - 1 do
					local cx = band.x0 + cw * (i + 0.5) + rng:NextNumber(-JIT, JIT)
					local cz = band.z0 + ch * (j + 0.5) + rng:NextNumber(-JIT, JIT)
					local roll = rng:NextNumber()
					local maxD = math.min(cw, ch) - 2 * JIT - 2
					if roll < 0.36 and maxD > 6 and not nearSign(cx, cz, maxD / 2 + 4) then
						-- a lumpy blob, not a disc: a few overlapping circles of one kind, each a
						-- step higher than the last so no two faces share a plane
						local bare = rng:NextNumber() < 0.5
						local props = deco(if bare then WASTE_DIRT else WASTE_DARK, if bare then Enum.Material.Ground else Enum.Material.Grass, "Patch")
						local d = rng:NextNumber(0.35, 0.6) * maxD
						patch(ctx, m, cx, cz, d, 0.04, props)
						for k = 1, rng:NextInteger(1, 3) do
							local dk = d * rng:NextNumber(0.45, 0.8)
							local reach = math.max(0, (maxD - dk) / 2 - 1)
							local off = math.min(reach, d * rng:NextNumber(0.3, 0.6))
							local a = rng:NextNumber(0, 2 * math.pi)
							patch(ctx, m, cx + math.cos(a) * off, cz + math.sin(a) * off, dk, 0.04 + 0.05 * k, props)
						end
					end
					local px = band.x0 + cw * (i + rng:NextNumber(0.1, 0.9))
					local pz = band.z0 + ch * (j + rng:NextNumber(0.1, 0.9))
					local extra = rng:NextNumber()
					if not nearSign(px, pz, 6) and inWaste(px, pz) then
						if extra < 0.18 then
							weedTuft(ctx, m, px, pz, rng)
						elseif extra < 0.26 then
							rock(ctx, m, px, pz, rng)
						end
					end
				end
			end
		end
	end
	-- old boundary fence along the outer edges, only where they cross wasteland
	local e = 1.5
	local corners = {
		Vector3.new(-HALF_X + e, 0, -HALF_Z + e),
		Vector3.new(-HALF_X + e, 0, HALF_Z - e),
		Vector3.new(HALF_X - e, 0, HALF_Z - e),
		Vector3.new(HALF_X - e, 0, -HALF_Z + e),
	}
	for k = 1, 3 do
		oldFence(ctx, m, corners[k], corners[k + 1], rng, inWaste)
	end
	-- the promenade side, west and east of the owned land
	if own.x0 > -HALF_X + 10 then
		oldFence(ctx, m, Vector3.new(-HALF_X + e, 0, -HALF_Z + e), Vector3.new(own.x0 - 6, 0, -HALF_Z + e), rng, inWaste)
	end
	if own.x1 < HALF_X - 10 then
		oldFence(ctx, m, Vector3.new(own.x1 + 6, 0, -HALF_Z + e), Vector3.new(HALF_X - e, 0, -HALF_Z + e), rng, inWaste)
	end
end

-- ─────────────────────────────── team fence ───────────────────────────────
local function fenceRun(ctx: Builder.Ctx, m: Model, a: Vector3, b: Vector3, wrapText: boolean, endPost: boolean?)
	-- a, b are plot-local points at ground level. Posts every ~16 studs; the wrap, rail and
	-- mesh are single long parts per run.
	local dir = b - a
	local len = dir.Magnitude
	if len < 0.5 then
		return
	end
	local count = math.max(1, math.floor(len / 16 + 0.5))
	local step = len / count
	local unit = dir.Unit
	local yaw = math.deg(math.atan2(-unit.Z, unit.X)) -- part X axis along the run
	-- the end post is skipped when the next run starts there (corners would get two posts)
	for i = 0, if endPost then count else count - 1 do
		local p = a + unit * (i * step)
		Geometry.part(m, Vector3.new(0.6, FENCE_H + 0.5, 0.6), ctx.CF(p.X, (FENCE_H + 0.5) / 2, p.Z), {
			Color = Palette.SteelDark,
			Material = Enum.Material.Metal,
			Name = "Post",
		})
	end
	-- the long parts are shifted forward by half their thickness: at a corner the incoming run
	-- covers the corner square and the outgoing one starts at its edge (no shared faces)
	local function mid(th: number): Vector3
		return a + dir / 2 + unit * (th / 2)
	end
	local wm = mid(0.2)
	local wrap = Geometry.part(m, Vector3.new(len, 3.2, 0.2), ctx.CF(wm.X, 1.9, wm.Z, yaw), {
		Color = ctx.colors.primary,
		Material = Enum.Material.Fabric,
		Name = "Wrap",
	})
	if wrapText then
		local repeats = math.max(1, math.floor(len / 40))
		for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
			local gui = Instance.new("SurfaceGui")
			gui.Face = face
			gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
			gui.PixelsPerStud = 16
			gui.LightInfluence = 1
			local list = Instance.new("UIListLayout")
			list.FillDirection = Enum.FillDirection.Horizontal
			list.HorizontalAlignment = Enum.HorizontalAlignment.Center
			list.VerticalAlignment = Enum.VerticalAlignment.Center
			list.Parent = gui
			for _ = 1, repeats do
				local t = Instance.new("TextLabel")
				t.BackgroundTransparency = 1
				t.Size = UDim2.fromScale(1 / repeats, 0.8)
				t.FontFace = Decor.FONT
				t.Text = string.upper(ctx.team.name)
				t.TextScaled = true
				t.TextColor3 = ctx.colors.secondary
				t.Parent = gui
			end
			gui.Parent = wrap
		end
	end
	local rm = mid(0.25)
	Geometry.part(m, Vector3.new(len, 0.25, 0.25), ctx.CF(rm.X, FENCE_H, rm.Z, yaw), {
		Color = Palette.SteelDark,
		Material = Enum.Material.Metal,
		Name = "Rail",
	})
	local mm = mid(0.08)
	Geometry.part(m, Vector3.new(len, FENCE_H - 3.6, 0.08), ctx.CF(mm.X, 3.5 + (FENCE_H - 3.6) / 2, mm.Z, yaw), {
		Color = Palette.SteelDark,
		Material = Enum.Material.Metal,
		Transparency = 0.82,
		CastShadow = false,
		Name = "Mesh",
	})
	-- the fence parts are car barriers, which characters walk through (Services/Physics); an
	-- invisible wall up to the post tops stops walkers too, past any jump (owner, play-test
	-- 2026-11-23: "the paddock fences are not solid"). Cars never see it (FootBarrier).
	local fm = mid(0.6)
	Geometry.part(m, Vector3.new(len, FENCE_H + 0.5, 0.6), ctx.CF(fm.X, (FENCE_H + 0.5) / 2, fm.Z, yaw), {
		Transparency = 1,
		CastShadow = false,
		CanQuery = false,
		CanTouch = false,
		CollisionGroup = "FootBarrier",
		Name = "FootWall",
	})
end

local function fence(ctx: Builder.Ctx, m: Model)
	local own = Land.rect(ctx.derived.land)
	local x0, x1, z0, z1 = own.x0 + 0.5, own.x1 - 0.5, -HALF_Z + 0.5, own.z1 - 0.5
	-- promenade side, split around the door
	fenceRun(ctx, m, Vector3.new(x0, 0, z0), Vector3.new(DOOR_X - DOOR_W / 2 - 3, 0, z0), true, true)
	fenceRun(ctx, m, Vector3.new(DOOR_X + DOOR_W / 2 + 3, 0, z0), Vector3.new(x1, 0, z0), true)
	fenceRun(ctx, m, Vector3.new(x1, 0, z0), Vector3.new(x1, 0, z1), true)
	fenceRun(ctx, m, Vector3.new(x1, 0, z1), Vector3.new(x0, 0, z1), true)
	fenceRun(ctx, m, Vector3.new(x0, 0, z1), Vector3.new(x0, 0, z0), true)
	for _, p in m:GetChildren() do
		if p:IsA("BasePart") and p.CollisionGroup ~= "FootBarrier" then
			Geometry.carBarrier(p)
		end
	end
end

-- ─────────────────────────────── the gate ───────────────────────────────
-- Before the Owner Door (f_door) is bought the gap in the fence is a rusty farm gate anyone walks
-- or drives through: two leaning timber posts, the one leaf left hanging open into the yard off
-- the east post (the other is long gone), a chain on the west post and a hand-painted board.
-- The gap between the posts stays the full DOOR_W, so a car drives straight through.
local function rustyGate(ctx: Builder.Ctx, m: Model)
	local rng = Random.new(ctx.plotIndex * 131)
	local z = -HALF_Z + 0.5
	local postP: Geometry.PartProps = { Color = OLD_WOOD, Material = Enum.Material.Wood, Name = "GatePost" }
	local rust: Geometry.PartProps = { Color = Palette.Rust, Material = Enum.Material.CorrodedMetal, Name = "GateRail" }
	local postH = 6.5
	for _, sx in { -1, 1 } do
		local x = DOOR_X + sx * (DOOR_W / 2 + 0.6)
		-- each post leans a little outward, its foot 0.6 into the ground
		local cf = ctx.CF(x, 0, z) * CFrame.Angles(math.rad(rng:NextNumber(-2, 2)), 0, math.rad(sx * rng:NextNumber(2, 4)))
		Geometry.part(m, Vector3.new(0.9, postH + 0.6, 0.9), cf * CFrame.new(0, (postH - 0.6) / 2, 0), postP)
	end
	-- the leaf: hinged on the east post, swung about 95 degrees into the yard, its free end
	-- sagged onto the grass
	local L = DOOR_W / 2 - 0.6
	local hinge = ctx.CF(DOOR_X + DOOR_W / 2 - 0.2, 0, z + 0.6, 95) * CFrame.Angles(0, 0, math.rad(-3))
	local function bar(x0: number, y0: number, x1: number, y1: number, th: number)
		local a, b = Vector3.new(x0, y0, 0), Vector3.new(x1, y1, 0)
		local len = (b - a).Magnitude
		local mid = (a + b) / 2
		local ang = math.atan2(b.Y - a.Y, b.X - a.X)
		Geometry.part(m, Vector3.new(len, th, th), hinge * CFrame.new(-mid.X, mid.Y, 0) * CFrame.Angles(0, 0, -ang), rust)
	end
	for _, y in { 0.7, 2.0, 3.3 } do
		bar(0, y + 0.25, L, y - 0.35, 0.22)
	end
	bar(0.1, 0.4, 0.1, 3.7, 0.24) -- hinge stile
	bar(L - 0.1, 0.3, L - 0.1, 3.0, 0.24) -- free stile, resting on the grass
	bar(0.2, 3.5, L - 0.3, 0.6, 0.18) -- diagonal brace
	-- a rusty chain dangling from the west post's latch
	local wx = DOOR_X - DOOR_W / 2 - 0.6
	for k = 0, 4 do
		Geometry.part(m, Vector3.new(0.18, 0.45, 0.18), ctx.CF(wx + 0.6, 2.9 - k * 0.42, z - 0.1) * CFrame.Angles(0, 0, math.rad(if k % 2 == 0 then 8 else -8)), {
			Color = Palette.RustDark,
			Material = Enum.Material.CorrodedMetal,
			CanCollide = false,
			Name = "Chain",
		})
	end
	-- hand-painted board nailed to the west post, facing the promenade
	local board = Geometry.part(m, Vector3.new(7, 1.6, 0.2), ctx.CF(wx - 3.9, 4.6, z - 0.6) * CFrame.Angles(0, 0, math.rad(-4)), {
		Color = Palette.Plywood,
		Material = Enum.Material.WoodPlanks,
		Name = "GateBoard",
	})
	Decor.label(board, Enum.NormalId.Front, string.upper(ctx.team.name) .. " TEAM", Color3.fromRGB(30, 28, 26), { font = Decor.MARKER, pps = 24 })
end

-- ─────────────────────────────── driveway ───────────────────────────────
-- The paddock road (Land.driveway): worn gravel at the camp, asphalt from the workshop on, 0.08
-- proud of the paddock ground, so flush to a car and a foot. The driveway from the gate stops
-- short of the lawn edge (Builder.PADDOCK_Z); the garage lane runs along the bays' mouths between
-- the driveway's pieces (its parts never overlap theirs); the track link runs on across the lawn
-- to the main straight and ends flush with the Dirt Track's verge, or on a ramp up to the asphalt
-- or the pit lane (Land.trackLink).
local ROAD_H = 0.16 -- the slab, centred on the ground's top
local RAMP_T = 0.4 -- ramp slab thickness under its sloping top
local GATE_SILL = 8 -- the ramp up to the promenade paving inside the gate (0.22 over 8: 1.6 degrees)
local GATE_WING, WING_SINK = 4, 0.02 -- the sill's side wings: width, and their yard edge under the ground

local function pitLaneBuilt(ctx: Builder.Ctx): boolean
	return ctx.tier >= 3 and ctx.owned.t_pitlane == true
end

local function driveway(ctx: Builder.Ctx, m: Model)
	local own = Land.rect(ctx.derived.land)
	local stage = ctx.derived.facilityStage
	local props: Geometry.PartProps = if stage == 0
		then { Color = Palette.DirtDark, Material = Enum.Material.Pebble, CanCollide = true, Name = "Driveway" }
		else { Color = Palette.Asphalt, Material = Enum.Material.Asphalt, CanCollide = true, Name = "Driveway" }
	local zEnd = Builder.PADDOCK_Z - 0.6
	local function slabPart(x0: number, x1: number, z0: number, z1: number, name: string)
		x0, x1 = math.max(x0, own.x0 + 1), math.min(x1, own.x1 - 1)
		z0 = math.max(z0, -HALF_Z + 1)
		if x1 - x0 > 1 and z1 - z0 > 0.5 then
			local p = Geometry.part(m, Vector3.new(x1 - x0, ROAD_H, z1 - z0), ctx.CF((x0 + x1) / 2, 0, (z0 + z1) / 2), props)
			p.Name = name
		end
	end
	-- the gate sill: the throat rises from the driveway's top to the promenade paving (World
	-- PaddockRoad.y, 0.3) over its last GATE_SILL studs, so a car crosses the fence line with no
	-- step either way (2026-12-02: the square 0.22 step there, with the door apron's 0.1 on top,
	-- launched bikes and karts leaving at speed). It reaches the fence line, where the paving
	-- starts, and lies over the driveway's end; the gate's posts, leaf and laser stand on it.
	-- Each side gets a wing over the yard ground, GATE_WING wide, sloping from the sill's edge down
	-- to just under the ground (at most 0.32 over 4: 4.6 degrees), so a car crossing the throat
	-- along the fence or cutting in diagonally from the yard meets no step at the sill's sides
	-- (2026-12-02: they stood 0.11 to 0.29 over the ground in the last 8 studs). The wing's edge
	-- toward the yard is the driveway's own 0.08 side at most.
	local throat = Land.gateDriveway(ctx.tier, stage)[1]
	do
		local x0, x1 = math.max(throat.x0, own.x0 + 1), math.min(throat.x1, own.x1 - 1)
		local zf, zs = -HALF_Z, -HALF_Z + GATE_SILL
		local sill = { Color = props.Color, Material = props.Material, CanCollide = true, Name = "GateSill" }
		local yS, yF = ROAD_H / 2, World.PaddockRoad.y
		Geometry.quad(m, ctx.W(x0, yS, zs), ctx.W(x1, yS, zs), ctx.W(x1, yF, zf), ctx.W(x0, yF, zf), RAMP_T, sill)
		for _, e in { { x0, math.max(x0 - GATE_WING, own.x0 + 1) }, { x1, math.min(x1 + GATE_WING, own.x1 - 1) } } do
			local xi, xo = e[1], e[2]
			if math.abs(xo - xi) > 0.5 then
				local a, d = ctx.W(xi, yS, zs), ctx.W(xi, yF, zf)
				local c, b = ctx.W(xo, -WING_SINK, zf), ctx.W(xo, -WING_SINK, zs)
				Geometry.triangle(m, a, d, c, RAMP_T, sill)
				Geometry.triangle(m, a, c, b, RAMP_T, sill)
			end
		end
	end
	local lane = Land.garageLane(ctx.tier, stage)
	local link = Land.trackLink(ctx.tier, pitLaneBuilt(ctx))
	-- 1. the driveway from the gate
	local covers: { { number } } = {} -- X runs of the lane that a driveway piece already paves
	for _, r in Land.gateDriveway(ctx.tier, stage) do
		-- (the throat's fill stops at Z -201, where the corridor by the garage row starts)
		local z1 = math.min(r.z1, zEnd)
		if r.x0 == -113 and r.x1 == -77 then
			z1 = math.min(z1, -201)
		end
		slabPart(r.x0, r.x1, r.z0, z1, "Driveway")
		if r.z0 <= lane.z0 and z1 >= math.min(lane.z1, zEnd) - 1e-6 then
			table.insert(covers, { r.x0, r.x1 })
		end
	end
	-- 2. the garage lane, in the runs no driveway piece covers
	local laneZ1 = math.min(lane.z1, zEnd)
	table.sort(covers, function(a, b)
		return a[1] < b[1]
	end)
	local x = lane.x0
	for _, c in covers do
		if c[2] > x and c[1] < lane.x1 then
			slabPart(x, math.min(c[1], lane.x1), lane.z0, laneZ1, "GarageLane")
			x = math.max(x, c[2])
		end
	end
	slabPart(x, lane.x1, lane.z0, laneZ1, "GarageLane")
	-- 3. the track link across the lawn, and its ramp
	local lr = link.rect
	slabPart(lr.x0, lr.x1, laneZ1, lr.z1, "TrackLink")
	local rampZ = link.rampZ
	if rampZ then
		local top = ROAD_H / 2
		Geometry.quad(
			m,
			ctx.W(lr.x0, top, rampZ),
			ctx.W(lr.x1, top, rampZ),
			ctx.W(lr.x1, link.topY, lr.z1),
			ctx.W(lr.x0, link.topY, lr.z1),
			RAMP_T,
			{ Color = props.Color, Material = props.Material, CanCollide = true, Name = "TrackLinkRamp" }
		)
	end
end

-- ─────────────────────────────── owner door ───────────────────────────────
local function door(ctx: Builder.Ctx, m: Model)
	if not ctx.owned.f_door then
		rustyGate(ctx, m)
		return
	end
	local z = -HALF_Z + 0.5
	local pillarH = 16
	for _, sx in { -1, 1 } do
		local x = DOOR_X + sx * (DOOR_W / 2 + 1.5)
		Geometry.part(m, Vector3.new(3, pillarH, 3), ctx.CF(x, pillarH / 2, z), {
			Color = ctx.colors.secondary,
			Material = Enum.Material.SmoothPlastic,
			Name = "Pillar",
		})
		Geometry.part(m, Vector3.new(3.4, 0.6, 3.4), ctx.CF(x, pillarH + 0.3, z), {
			Color = ctx.colors.primary,
			Material = Enum.Material.SmoothPlastic,
			Name = "Cap",
		})
		-- emitter strip on the inner face of each pillar
		Geometry.part(m, Vector3.new(0.3, pillarH - 2, 1.2), ctx.CF(x - sx * 1.6, pillarH / 2, z), {
			Color = ctx.colors.accent,
			Material = Enum.Material.Neon,
			CanCollide = false,
			Name = "Emitter",
		})
	end
	local beam = Geometry.part(m, Vector3.new(DOOR_W + 6.2, 3.4, 3.2), ctx.CF(DOOR_X, pillarH - 1.8, z), { -- top 0.1 under the pillar tops
		Color = ctx.colors.primary,
		Material = Enum.Material.SmoothPlastic,
		Name = "Header",
	})
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		local gui = Instance.new("SurfaceGui")
		gui.Face = face
		gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		gui.PixelsPerStud = 30
		local t = Instance.new("TextLabel")
		t.Name = "OwnerLabel"
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(1, 1)
		t.FontFace = Decor.FONT
		t.Text = string.upper(ctx.team.name)
		t.TextScaled = true
		t.TextColor3 = ctx.colors.secondary
		t.Parent = gui
		gui.Parent = beam
	end
	-- laser curtain: horizontal neon beams + a faint field; no collision (server ejects)
	local laser = Instance.new("Model")
	laser.Name = "Laser"
	for i = 1, 6 do
		Geometry.cylinder(laser, DOOR_W, 0.18, ctx.CF(DOOR_X, 0.8 + (i - 1) * 2.2, z), {
			Color = ctx.colors.accent,
			Material = Enum.Material.Neon,
			CanCollide = false,
			CanQuery = false,
			CastShadow = false,
			Name = "Beam",
		})
	end
	Geometry.part(laser, Vector3.new(DOOR_W - 0.2, pillarH - 3.4, 0.1), ctx.CF(DOOR_X, (pillarH - 3.4) / 2, z), { -- ends inside the emitters
		Color = ctx.colors.accent,
		Material = Enum.Material.ForceField,
		Transparency = 0.2,
		CanCollide = false,
		CanQuery = false,
		CastShadow = false,
		Name = "Field",
	})
	laser.Parent = m
end

-- ─────────────────────────────── spawn mat ───────────────────────────────
local function pitLaneUnder(ctx: Builder.Ctx): boolean
	return ctx.tier >= 3 and ctx.owned.t_pitlane == true
end

-- On the asphalt tiers the mat sits on the lawn clear of the verge (Build/TrackEdge), 0.2 past its
-- foot; on the pit lane it stays 0.1 inside the lane's outer edge, where the verge falls away. The
-- spawn itself (Config/Land.spawn) stays put, inside the mat's dark centre.
local MAT_R = 4.5
local function spawnMark(ctx: Builder.Ctx, m: Model)
	local x, z, y = Land.spawn(ctx.tier, pitLaneUnder(ctx))
	if ctx.tier >= 1 then
		local edge = ctx.origin:PointToObjectSpace(ctx.path.frames[1].position).Z - ctx.path.track.width / 2
		if pitLaneUnder(ctx) then
			z = math.max(z, edge - TrackEdge.PIT_DEPTH + MAT_R + 0.1)
		else
			z = math.min(z, edge - TrackEdge.VERGE_W - MAT_R - 0.2)
		end
	end
	local up = CFrame.Angles(0, 0, math.rad(90))
	Geometry.cylinder(m, 0.2, 9, ctx.CF(x, y + 0.1, z) * up, {
		Color = ctx.colors.primary,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "SpawnMark",
	})
	Geometry.cylinder(m, 0.25, 7, ctx.CF(x, y + 0.175, z) * up, { -- bottom 0.05 above the outer disc's
		-- dark centre, team-colour rim: never mistaken for a red or green buy pad
		Color = Palette.Asphalt,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "SpawnMarkInner",
	})
end

Builder.register({
	{
		name = "Ground",
		signature = function(ctx)
			return ("L%d s%d t%d v2"):format(ctx.derived.land, math.min(ctx.derived.facilityStage, 1), math.min(ctx.tier, 1))
		end,
		build = ground,
	},
	{
		name = "Wasteland",
		signature = function(ctx)
			return if ctx.derived.land < Land.MAX_LEVEL then "L" .. ctx.derived.land .. " v2" else nil
		end,
		build = wasteland,
	},
	{
		name = "Fence",
		signature = function(ctx)
			return "L" .. ctx.derived.land .. " v2" -- v2: taller, and solid on foot (2026-11-23)
		end,
		build = fence,
	},
	{
		name = "Door",
		signature = function(ctx)
			return if ctx.owned.f_door then "v3" else "rusty v2"
		end,
		build = door,
	},
	{
		name = "Driveway",
		signature = function(ctx)
			local stage = ctx.derived.facilityStage
			-- v3: the gate sill up to the promenade paving; v4: its side wings (2026-12-02)
			return ("L%d g%d t%d p%s v4"):format(ctx.derived.land, math.min(stage, 2), ctx.tier, tostring(pitLaneBuilt(ctx)))
		end,
		build = driveway,
	},
	{
		name = "SpawnMark",
		signature = function(ctx)
			-- " v3": the asphalt tiers' mat moved clear of the verge (2026-11-22); " l2": on the pit
			-- lane, inside its outer edge now that a verge falls from it
			return ("t%d p%s"):format(ctx.tier, tostring(pitLaneUnder(ctx))) .. (if ctx.tier == 0 then " v2" elseif pitLaneUnder(ctx) then " l2" else " v3")
		end,
		build = spawnMark,
	},
})

return {}
