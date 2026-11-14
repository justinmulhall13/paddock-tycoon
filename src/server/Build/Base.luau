--!strict
-- Plot base: ground slabs, perimeter fence with team wrap, the owner door frame and laser curtain,
-- and the spawn marker. Static per plot (only depends on the team).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local World = require(Shared.Config.World)
local Palette = require(script.Parent.Palette)
local Builder = require(script.Parent.Builder)

local HALF_X = World.PLOT_SIZE_X / 2
local HALF_Z = World.PLOT_SIZE_Z / 2
local DOOR_X = World.DOOR_LOCAL_X
local DOOR_W = World.DOOR_WIDTH
local FENCE_H = 7

local function ground(ctx: Builder.Ctx, m: Model)
	local pz = Builder.PADDOCK_Z
	-- paddock concrete (boulevard side) and grass (rest), adjacent, both top at y = 0
	local paddockDepth = pz + HALF_Z
	Geometry.part(m, Vector3.new(World.PLOT_SIZE_X, 4, paddockDepth), ctx.CF(0, -2, -HALF_Z + paddockDepth / 2), {
		Color = Palette.Concrete,
		Material = Enum.Material.Concrete,
		Name = "Paddock",
	})
	-- mowing stripes parallel to the main straight (adjacent slabs, no overlaps)
	local grassDepth = HALF_Z - pz
	local stripes = 20
	local sd = grassDepth / stripes
	for i = 0, stripes - 1 do
		Geometry.part(m, Vector3.new(World.PLOT_SIZE_X, 4, sd), ctx.CF(0, -2, pz + sd * (i + 0.5)), {
			Color = if i % 2 == 0 then Palette.Grass else Palette.GrassDark,
			Material = Enum.Material.Grass,
			Name = "Grass",
		})
	end
	-- a kerb-height concrete edge between paddock and grass (reads as a clean border)
	Geometry.part(m, Vector3.new(World.PLOT_SIZE_X, 0.3, 1), ctx.CF(0, 0.15, pz), {
		Color = Palette.ConcreteDark,
		Material = Enum.Material.Concrete,
		CanCollide = false,
		Name = "Edge",
	})
end

local function fenceRun(ctx: Builder.Ctx, m: Model, a: Vector3, b: Vector3, wrapText: boolean, endPost: boolean?)
	-- a, b are plot-local points at ground level. Posts every ~16 studs; the wrap, rail and
	-- mesh are single long parts per run.
	local dir = b - a
	local len = dir.Magnitude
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
	local mid = a + dir / 2
	local wrap = Geometry.part(m, Vector3.new(len, 3.2, 0.2), ctx.CF(mid.X, 1.9, mid.Z, yaw), {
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
				t.Size = UDim2.new(1 / repeats, 0, 0.8, 0)
				t.FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
				t.Text = string.upper(ctx.team.name)
				t.TextScaled = true
				t.TextColor3 = ctx.colors.secondary
				t.Parent = gui
			end
			gui.Parent = wrap
		end
	end
	Geometry.part(m, Vector3.new(len, 0.25, 0.25), ctx.CF(mid.X, FENCE_H, mid.Z, yaw), {
		Color = Palette.SteelDark,
		Material = Enum.Material.Metal,
		Name = "Rail",
	})
	Geometry.part(m, Vector3.new(len, FENCE_H - 3.6, 0.08), ctx.CF(mid.X, 3.5 + (FENCE_H - 3.6) / 2, mid.Z, yaw), {
		Color = Palette.SteelDark,
		Material = Enum.Material.Metal,
		Transparency = 0.82,
		CastShadow = false,
		Name = "Mesh",
	})
end

local function fence(ctx: Builder.Ctx, m: Model)
	local x0, x1, z0, z1 = -HALF_X + 0.5, HALF_X - 0.5, -HALF_Z + 0.5, HALF_Z - 0.5
	-- boulevard side, split around the door
	fenceRun(ctx, m, Vector3.new(x0, 0, z0), Vector3.new(DOOR_X - DOOR_W / 2 - 3, 0, z0), true, true)
	fenceRun(ctx, m, Vector3.new(DOOR_X + DOOR_W / 2 + 3, 0, z0), Vector3.new(x1, 0, z0), true)
	fenceRun(ctx, m, Vector3.new(x1, 0, z0), Vector3.new(x1, 0, z1), false)
	fenceRun(ctx, m, Vector3.new(x1, 0, z1), Vector3.new(x0, 0, z1), false)
	fenceRun(ctx, m, Vector3.new(x0, 0, z1), Vector3.new(x0, 0, z0), false)
	for _, p in m:GetChildren() do
		if p:IsA("BasePart") then
			p.CollisionGroup = "CarBarrier"
		end
	end
end

local function door(ctx: Builder.Ctx, m: Model)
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
	local beam = Geometry.part(m, Vector3.new(DOOR_W + 6.2, 3.4, 3.2), ctx.CF(DOOR_X, pillarH - 1.7, z), {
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
		t.FontFace = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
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
	Geometry.part(laser, Vector3.new(DOOR_W, pillarH - 3.4, 0.1), ctx.CF(DOOR_X, (pillarH - 3.4) / 2, z), {
		Color = ctx.colors.accent,
		Material = Enum.Material.ForceField,
		Transparency = 0.2,
		CanCollide = false,
		CanQuery = false,
		CastShadow = false,
		Name = "Field",
	})
	laser.Parent = m
	-- welcome mat (spawn marker) inside the door
	local mat = Geometry.cylinder(m, 0.2, 14, ctx.CF(DOOR_X, 0.1, -205) * CFrame.Angles(0, 0, math.rad(90)), {
		Color = ctx.colors.primary,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "SpawnMark",
	})
	Geometry.cylinder(m, 0.3, 11, mat.CFrame + Vector3.new(0, 0.05, 0), {
		Color = ctx.colors.secondary,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "SpawnMarkInner",
	})
end

Builder.register({
	{
		name = "Ground",
		signature = function()
			return "v1"
		end,
		build = ground,
	},
	{
		name = "Fence",
		signature = function()
			return "v1"
		end,
		build = fence,
	},
	{
		name = "Door",
		signature = function()
			return "v1"
		end,
		build = door,
	},
})

return {}
