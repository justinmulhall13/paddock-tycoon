--!strict
-- Team HQ. Stage 0 is a shipping-container camp; each facility stage replaces the main building
-- (workshop -> factory -> extra floors -> sky lounge). Add-ons are separate layers whose
-- signatures include the stage so they re-seat when the building changes.
--
-- Plot-local layout (paddock zone, z < -162):
--   HQ footprint     X -70..70,   Z -228..-170 (front faces the boulevard, garages face the track)
--   pit-side strip   Z -170..-162 (chairs, lamp, tools)
--   front strip      Z -249..-228 (lobby, reflecting pool)
--   left             second bay X -95..-71; yard/pads X -315..-165 (owner door at X -235)
--   right            sim pod X 74..102, wind tunnel X 123..197, museum X 222..294
--
-- Every stacked/abutting piece either touches with opposite-facing faces or is offset by
-- >= 0.1 studs, so nothing z-fights.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Palette = require(script.Parent.Palette)
local Builder = require(script.Parent.Builder)

type Ctx = Builder.Ctx

local HQ_FRONT = -228
local HQ_BACK = -170
local HQ_DEPTH = HQ_BACK - HQ_FRONT -- 58
local HQ_W = 140
local HQ_ZC = (HQ_FRONT + HQ_BACK) / 2 -- -199
local GROUND_H = 16
local FLOOR_H = 12
local SETBACK = 4

local FONT = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
local WHITE = Color3.fromRGB(236, 238, 240)
local TINT = Color3.fromRGB(40, 60, 76)
local GOLD = Color3.fromRGB(222, 182, 64)

local function box(ctx: Ctx, m: Instance, size: Vector3, x: number, y: number, z: number, props: Geometry.PartProps, yaw: number?): Part
	return Geometry.part(m, size, ctx.CF(x, y, z, yaw), props)
end

-- Flat disc (axis along plot Y) centred at x,y,z.
local function disc(ctx: Ctx, m: Instance, thickness: number, diameter: number, x: number, y: number, z: number, props: Geometry.PartProps): Part
	return Geometry.cylinder(m, thickness, diameter, ctx.CF(x, y, z) * CFrame.Angles(0, 0, math.rad(90)), props)
end

local function label(part: BasePart, face: Enum.NormalId, text: string, color: Color3, pps: number?, repeats: number?)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pps or 20
	gui.LightInfluence = 0.6
	local n = repeats or 1
	if n > 1 then
		local list = Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Horizontal
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Center
		list.Parent = gui
	end
	for _ = 1, n do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(1 / n, 0.86)
		t.Position = UDim2.fromScale(0, 0.07)
		t.FontFace = FONT
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.Parent = gui
	end
	gui.Parent = part
end

local function bothLabels(part: BasePart, text: string, color: Color3, pps: number?, repeats: number?)
	label(part, Enum.NormalId.Front, text, color, pps, repeats)
	label(part, Enum.NormalId.Back, text, color, pps, repeats)
end

-- Upper storeys above the ground floor (stage 2 = ground floor only; the stage-6 sky lounge is
-- a penthouse on top of floor 4).
local function storeys(stage: number): number
	return math.clamp(stage - 2, 0, 3)
end

-- Outer roof slab of the main building: width, depth, bottom y. Roof top = y + 0.6.
local function roof(stage: number): (number, number, number)
	local n = storeys(stage)
	local inset = math.max(0, n - 1) * SETBACK
	return HQ_W - 2 * inset, HQ_DEPTH - 2 * inset, GROUND_H + n * FLOOR_H
end

-- ─────────────────────────────── stage 0: container camp ───────────────────────────────
local function containerCamp(ctx: Ctx, m: Model)
	local blue = Color3.fromRGB(52, 86, 120)
	local ribC = blue:Lerp(Color3.new(0, 0, 0), 0.18)
	box(ctx, m, Vector3.new(24, 8.5, 8), -20, 4.25, -200, { Color = blue, Material = Enum.Material.CorrodedMetal, Name = "Container" })
	for i = -11, 11, 2 do
		for _, z in { -204.12, -195.88 } do
			box(ctx, m, Vector3.new(0.5, 8.1, 0.25), -20 + i, 4.25, z, { Color = ribC, Material = Enum.Material.CorrodedMetal, Name = "Rib" })
		end
	end
	-- door + window on the track side, both proud of the ribs
	box(ctx, m, Vector3.new(3, 6.4, 0.3), -26, 3.2, -195.6, { Color = Color3.fromRGB(40, 40, 42), Material = Enum.Material.Metal, Name = "Door" })
	box(ctx, m, Vector3.new(6, 2.6, 0.3), -15, 5.2, -195.6, { Color = Palette.Glass, Material = Enum.Material.Glass, Name = "Window" })
	-- hand-painted roof sign on two posts just past its ends
	local sign = box(ctx, m, Vector3.new(14, 2.4, 0.3), -20, 9.9, -200, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Sign" })
	bothLabels(sign, string.upper(ctx.team.name), ctx.colors.primary)
	for _, x in { -27.15, -12.85 } do
		box(ctx, m, Vector3.new(0.3, 2.6, 0.3), x, 9.6, -200, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "SignPost" })
	end
	-- lean-to tarp gazebo (low side x=2, high side x=16) with a folding table
	for _, px in { 2, 16 } do
		local h = if px == 2 then 7 else 8.6
		for _, pz in { -206, -194 } do
			box(ctx, m, Vector3.new(0.35, h, 0.35), px, h / 2, pz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Pole" })
		end
	end
	-- wedge rises toward local +Z; yaw 90 maps local +Z to plot +X
	Geometry.wedge(m, Vector3.new(14, 1.6, 15), ctx.CF(9, 7.8, -200, 90), { Color = ctx.colors.primary, Material = Enum.Material.Fabric, Name = "Tarp" })
	box(ctx, m, Vector3.new(6, 0.3, 3), 9, 3, -200, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Table" })
	for _, dx in { -2.6, 2.6 } do
		for _, dz in { -1.2, 1.2 } do
			box(ctx, m, Vector3.new(0.2, 2.85, 0.2), 9 + dx, 1.425, -200 + dz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Leg" })
		end
	end
end

-- ─────────────────────────────── stage 1: steel workshop ───────────────────────────────
local WS_W, WS_D, WS_H = 64, 34, 12
local WS_FRONT = HQ_BACK - WS_D -- -204
local WS_ZC = HQ_BACK - WS_D / 2 -- -187

local function workshop(ctx: Ctx, m: Model)
	local wallC = Color3.fromRGB(196, 200, 204)
	local ribC = wallC:Lerp(Color3.new(0, 0, 0), 0.1)
	box(ctx, m, Vector3.new(WS_W, WS_H, WS_D), 0, WS_H / 2, WS_ZC, { Color = wallC, Material = Enum.Material.Metal, Name = "Shed" })
	box(ctx, m, Vector3.new(WS_W + 0.2, 1.6, WS_D + 0.2), 0, 10.6, WS_ZC, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Stripe" })
	for i = -WS_W / 2 + 2, WS_W / 2 - 2, 3 do
		for _, z in { WS_FRONT - 0.12, HQ_BACK + 0.12 } do
			box(ctx, m, Vector3.new(0.35, 11.6, 0.25), i, 5.8, z, { Color = ribC, Material = Enum.Material.Metal, Name = "Rib" })
		end
	end
	-- pitched roof: two wedges whose tall faces meet at the ridge (z = WS_ZC)
	for _, s in { -1, 1 } do
		Geometry.wedge(m, Vector3.new(WS_W + 2, 4, WS_D / 2 + 1), ctx.CF(0, WS_H + 2, WS_ZC + s * (WS_D / 4 + 0.5), if s < 0 then 0 else 180), {
			Color = Palette.SteelDark,
			Material = Enum.Material.Metal,
			Name = "Roof",
		})
	end
	for _, dx in { -16, 16 } do
		box(ctx, m, Vector3.new(18, 9, 0.4), dx, 4.5, HQ_BACK + 0.35, { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "RollerDoor" })
	end
	local sign = box(ctx, m, Vector3.new(30, 3.4, 0.4), 0, 6.5, WS_FRONT - 0.4, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "Sign" })
	label(sign, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.primary)
	box(ctx, m, Vector3.new(4, 7, 0.4), -22, 3.5, WS_FRONT - 0.35, { Color = Color3.fromRGB(45, 45, 48), Material = Enum.Material.Metal, Name = "Door" })
end

-- ─────────────────────────────── stage 2+: factory + floors ───────────────────────────────
local function factory(ctx: Ctx, m: Model, stage: number)
	local glassy = ctx.owned.f_glass == true
	box(ctx, m, Vector3.new(HQ_W + 0.8, 1, HQ_DEPTH + 0.8), 0, 0.5, HQ_ZC, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "Plinth" })
	box(ctx, m, Vector3.new(HQ_W, GROUND_H - 1, HQ_DEPTH), 0, 1 + (GROUND_H - 1) / 2, HQ_ZC, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Hall" })
	box(ctx, m, Vector3.new(HQ_W - 12, 6, 0.4), 0, 6.5, HQ_FRONT - 0.15, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.2, Name = "Glazing" })
	box(ctx, m, Vector3.new(10, 7.4, 0.5), 0, 4.7, HQ_FRONT - 0.3, { Color = Color3.fromRGB(30, 40, 50), Material = Enum.Material.Glass, Reflectance = 0.3, Name = "EntranceDoors" })
	local fascia = box(ctx, m, Vector3.new(HQ_W + 1, 3.6, HQ_DEPTH + 1), 0, GROUND_H - 1.4, HQ_ZC, {
		Color = ctx.colors.primary,
		Material = Enum.Material.SmoothPlastic,
		Name = "Fascia",
	})
	bothLabels(fascia, string.upper(ctx.team.name), ctx.colors.secondary, 14, 3)
	for i = 0, 3 do
		local x = -51 + i * 34
		box(ctx, m, Vector3.new(26, 10, 0.4), x, 6, HQ_BACK + 0.15, { Color = Color3.fromRGB(28, 30, 34), Material = Enum.Material.SmoothPlastic, Name = "GarageOpening" })
		box(ctx, m, Vector3.new(26, 1.2, 0.6), x, 11.6, HQ_BACK + 0.3, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "GarageHeader" })
	end
	local n = storeys(stage)
	for f = 1, n do
		local inset = (f - 1) * SETBACK
		local w, d = HQ_W - 2 * inset, HQ_DEPTH - 2 * inset
		local y0 = GROUND_H + (f - 1) * FLOOR_H
		local bodyH = FLOOR_H - 1.1 -- slab 0.8 below, terrace cap 0.3 above
		box(ctx, m, Vector3.new(w, 0.8, d), 0, y0 + 0.4, HQ_ZC, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Slab" })
		box(ctx, m, Vector3.new(w - 0.6, 0.3, d - 0.6), 0, y0 + FLOOR_H - 0.15, HQ_ZC, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Terrace" })
		if glassy then
			box(ctx, m, Vector3.new(w - 1, bodyH, d - 1), 0, y0 + 0.8 + bodyH / 2, HQ_ZC, {
				Color = Color3.fromRGB(70, 110, 140),
				Material = Enum.Material.Glass,
				Transparency = 0.15,
				Reflectance = 0.25,
				Name = "Curtain",
			})
			for _, sz in { -1, 1 } do
				for mx = -w / 2 + 6, w / 2 - 6, 8 do
					box(ctx, m, Vector3.new(0.4, bodyH, 0.4), mx, y0 + 0.8 + bodyH / 2, HQ_ZC + sz * ((d - 1) / 2 + 0.2), {
						Color = Palette.SteelDark,
						Material = Enum.Material.Metal,
						Name = "Mullion",
					})
				end
				for mz = -d / 2 + 5, d / 2 - 5, 8 do
					box(ctx, m, Vector3.new(0.4, bodyH, 0.4), sz * ((w - 1) / 2 + 0.2), y0 + 0.8 + bodyH / 2, HQ_ZC + mz, {
						Color = Palette.SteelDark,
						Material = Enum.Material.Metal,
						Name = "Mullion",
					})
				end
			end
		else
			box(ctx, m, Vector3.new(w - 1, bodyH, d - 1), 0, y0 + 0.8 + bodyH / 2, HQ_ZC, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Floor" })
			box(ctx, m, Vector3.new(w - 6, 5, d - 0.6), 0, y0 + 6, HQ_ZC, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.2, Name = "RibbonWindow" })
		end
	end
	local rw, rd, ry = roof(stage)
	box(ctx, m, Vector3.new(rw, 0.6, rd), 0, ry + 0.3, HQ_ZC, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "Roof" })
	for _, s in { -1, 1 } do
		box(ctx, m, Vector3.new(rw, 1.4, 0.6), 0, ry + 1.3, HQ_ZC + s * (rd / 2 - 0.3), { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Parapet" })
		box(ctx, m, Vector3.new(0.6, 1.4, rd - 1.2), s * (rw / 2 - 0.3), ry + 1.3, HQ_ZC, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Parapet" })
	end
	-- rooftop plant: HVAC units in the front-right corner (clear of every roof add-on)
	local rtop = ry + 0.6
	local frontIn = HQ_ZC - rd / 2 + 0.6
	for k = 0, 2 do
		local hx = 22 + k * 10
		box(ctx, m, Vector3.new(7, 3, 4), hx, rtop + 1.5, frontIn + 3, { Color = Color3.fromRGB(200, 204, 208), Material = Enum.Material.Metal, Name = "HVAC" })
		disc(ctx, m, 0.3, 2.6, hx - 1.6, rtop + 3.15, frontIn + 3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "HVACFan" })
		disc(ctx, m, 0.3, 2.6, hx + 1.6, rtop + 3.15, frontIn + 3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "HVACFan" })
	end
	if stage == 2 then
		-- factory sawtooth skylights; glazed vertical faces look toward the track
		for k = 0, 3 do
			local sz = -213 + k * 11
			Geometry.wedge(m, Vector3.new(80, 2.5, 6), ctx.CF(-2, rtop + 1.25, sz), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Sawtooth" })
			box(ctx, m, Vector3.new(78, 2.2, 0.2), -2, rtop + 1.2, sz + 3.1, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.3, Name = "SkylightGlass" })
		end
	end
	if stage >= 6 then
		-- sky lounge: glass penthouse with a floating roof, left of centre (helipad sits right)
		local py = ry + 0.6
		box(ctx, m, Vector3.new(50, 9, 22), -15, py + 4.5, -203, {
			Color = Color3.fromRGB(150, 200, 225),
			Material = Enum.Material.Glass,
			Transparency = 0.35,
			Reflectance = 0.3,
			Name = "SkyLounge",
		})
		box(ctx, m, Vector3.new(58, 0.8, 30), -15, py + 9.4, -203, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "SkyRoof" })
		box(ctx, m, Vector3.new(58.4, 0.5, 30.4), -15, py + 9.0, -203, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "SkyGlow" })
		for _, sx in { -1, 1 } do
			for _, sz in { -1, 1 } do
				-- 0.1 proud of the glass box on both outer faces, so the posts never share its planes
				box(ctx, m, Vector3.new(0.6, 9, 0.6), -15 + sx * 24.8, py + 4.5, -203 + sz * 10.8, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "SkyPost" })
			end
		end
	end
	if not ctx.owned.f_lobby then
		box(ctx, m, Vector3.new(30, 0.8, 6), 0, 8.4, HQ_FRONT - 3, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "Canopy" })
		for _, dx in { -13, 13 } do
			box(ctx, m, Vector3.new(0.6, 8, 0.6), dx, 4, HQ_FRONT - 5.4, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "CanopyPost" })
		end
	end
end

local function hq(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage == 0 then
		containerCamp(ctx, m)
	elseif stage == 1 then
		workshop(ctx, m)
	else
		factory(ctx, m, stage)
	end
end

-- ─────────────────────────────── pit-side kit ───────────────────────────────
local function pitWallChairs(ctx: Ctx, m: Model)
	for _, x in { 34, 38 } do
		local z = -166
		box(ctx, m, Vector3.new(2.2, 0.3, 2.2), x, 1.95, z, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Seat" })
		box(ctx, m, Vector3.new(2.2, 2.2, 0.3), x, 3.2, z - 1.25, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Back" })
		for _, lx in { -0.9, 0.9 } do
			for _, lz in { -0.9, 0.9 } do
				box(ctx, m, Vector3.new(0.2, 1.8, 0.2), x + lx, 0.9, z + lz, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Leg" })
			end
		end
	end
	box(ctx, m, Vector3.new(0.3, 7, 0.3), 36, 3.5, -167.8, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ParasolPole" })
	disc(ctx, m, 0.5, 9, 36, 7.1, -167.8, { Color = ctx.colors.primary, Material = Enum.Material.Fabric, Name = "Parasol" })
end

local function workLamp(ctx: Ctx, m: Model)
	local x, z = 52, -166.5
	local top = Vector3.new(x, 9, z)
	for k = 0, 2 do
		local a = math.rad(k * 120 + 30)
		local foot = Vector3.new(x + math.cos(a) * 1.6, 0, z + math.sin(a) * 1.6)
		local len = (top - foot).Magnitude
		Geometry.part(m, Vector3.new(0.25, len, 0.25), ctx.origin * CFrame.lookAt((foot + top) / 2, top) * CFrame.Angles(math.rad(90), 0, 0), {
			Color = Palette.SteelDark,
			Material = Enum.Material.Metal,
			Name = "TripodLeg",
		})
	end
	-- head faces the track (+Z) and tilts down 20 degrees
	local headCF = ctx.CF(x, 9.7, z, 180) * CFrame.Angles(math.rad(-20), 0, 0)
	Geometry.part(m, Vector3.new(2.4, 1.6, 1), headCF, { Color = Palette.Black, Material = Enum.Material.Metal, Name = "LampHead" })
	local lens = Geometry.part(m, Vector3.new(2, 1.2, 0.2), headCF * CFrame.new(0, 0, -0.55), {
		Color = Color3.fromRGB(255, 244, 214),
		Material = Enum.Material.Neon,
		Name = "Lens",
	})
	local light = Instance.new("SpotLight")
	light.Name = "NightLight"
	light.Range = 60
	light.Angle = 70
	light.Brightness = 2
	light.Color = Color3.fromRGB(255, 236, 200)
	light.Face = Enum.NormalId.Front
	light.Shadows = true
	light.Parent = lens
end

local function toolsAndTyres(ctx: Ctx, m: Model)
	local x, z = -58, -166.5
	box(ctx, m, Vector3.new(4, 3, 2), x, 1.5, z, { Color = Color3.fromRGB(190, 30, 30), Material = Enum.Material.Metal, Name = "ToolChest" })
	for i = 0, 2 do
		box(ctx, m, Vector3.new(3.6, 0.15, 0.2), x, 0.7 + i * 0.9, z + 1.05, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "DrawerLine" })
	end
	for stack = 0, 1 do
		for h = 0, 3 do
			disc(ctx, m, 0.9, 2.6, x + 5 + stack * 2.9, 0.45 + h * 0.9, z, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
		end
	end
end

-- ─────────────────────────────── emblem ───────────────────────────────
-- Team crest marks in the XY plane of `face`.
local function emblemMarks(m: Instance, face: CFrame, u: number, kind: string, props: Geometry.PartProps)
	local function bar(w: number, h: number, x: number, y: number, rot: number)
		Geometry.part(m, Vector3.new(w * u, h * u, 0.4), face * CFrame.new(x * u, y * u, 0) * CFrame.Angles(0, 0, math.rad(rot)), props)
	end
	if kind == "Chevron" then
		for _, sx in { -1, 1 } do
			bar(4.6, 1.4, sx * 1.7, 1.0, sx * 35)
			bar(4.6, 1.4, sx * 1.7, -1.6, sx * 35)
		end
	elseif kind == "Wings" then
		for _, sx in { -1, 1 } do
			for k = 0, 2 do
				bar(4 - k, 0.9, sx * (2.2 + k * 0.4), 1.4 - k * 1.3, sx * -18)
			end
		end
	elseif kind == "Carets" then
		for _, ox in { -1.6, 1.6 } do
			for _, sy in { -1, 1 } do
				bar(3.4, 1.1, ox, sy * 1.1, sy * 40)
			end
		end
	elseif kind == "Bolt" then
		bar(1.4, 4, 0.6, 1.8, -20)
		bar(3.4, 1.2, 0, 0, 0)
		bar(1.4, 4, -0.6, -1.8, -20)
	elseif kind == "Arch" then
		for k = 0, 6 do
			local a = math.rad(k * 30)
			bar(1.9, 0.9, math.cos(a) * 3, math.sin(a) * 3 - 1.2, k * 30 + 90)
		end
		bar(7.4, 0.9, 0, -1.6, 0)
	else -- Starburst
		for k = 0, 3 do
			bar(7.2, 0.7, 0, 0, k * 45)
		end
	end
end

-- Double-sided crest of diameter `s`; disc axis along cf's Z.
local function emblem(m: Instance, cf: CFrame, s: number, team: any, colors: Palette.TeamColors)
	local axis = CFrame.Angles(0, math.rad(90), 0) -- cylinder X -> cf Z
	Geometry.cylinder(m, 0.6, s, cf * axis, { Color = colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "EmblemDisc" })
	Geometry.cylinder(m, 0.4, s * 1.08, cf * axis, { Color = colors.accent, Material = Enum.Material.Neon, Name = "EmblemRim" })
	local props = { Color = colors.primary, Material = Enum.Material.SmoothPlastic, Name = "EmblemMark" }
	local u = s / 10
	emblemMarks(m, cf * CFrame.new(0, 0, -0.4), u, team.emblem, props)
	emblemMarks(m, cf * CFrame.Angles(0, math.pi, 0) * CFrame.new(0, 0, -0.4), u, team.emblem, props)
end

local function emblemSign(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage <= 1 then
		-- on the workshop front wall, right of the sign (disc back face touches the wall)
		emblem(m, ctx.CF(23, 5.8, WS_FRONT - 0.3), 7.5, ctx.team, ctx.colors)
		return
	end
	-- on the roof, front-left corner, on two legs
	local rw, rd, ry = roof(stage)
	local top = ry + 0.6
	local s = 14
	local x = -rw / 2 + 0.6 + s / 2 + 1
	local z = HQ_ZC - rd / 2 + 0.6 + 1.5
	emblem(m, ctx.CF(x, top + 2 + s / 2, z), s, ctx.team, ctx.colors)
	for _, dx in { -3, 3 } do
		box(ctx, m, Vector3.new(0.6, 3, 0.6), x + dx, top + 1.5, z + 0.65, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "EmblemLeg" })
	end
end

-- ─────────────────────────────── garage annex ───────────────────────────────
local function secondBay(ctx: Ctx, m: Model)
	-- open-fronted lean-to bay (hollow, so the lift and covered car read from the track)
	local stage = ctx.derived.facilityStage
	local x = if stage <= 1 then -46 else -(HQ_W / 2) - 13.5
	local w, d, h, t = 24, 28, 11, 0.6
	local back = HQ_BACK - d -- -198
	local shell = { Color = Color3.fromRGB(210, 214, 218), Material = Enum.Material.Metal, Name = "BayWall" }
	-- floor inset 0.1 from the walls' outer faces so its edges don't share their plane
	box(ctx, m, Vector3.new(w - 0.2, 0.3, d - 0.2), x, 0.15, HQ_BACK - d / 2 + 0.1, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "BayFloor" })
	box(ctx, m, Vector3.new(w, h, t), x, h / 2, back + t / 2, shell)
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, h, d - t), x + sx * (w / 2 - t / 2), h / 2, HQ_BACK - (d - t) / 2, shell)
	end
	box(ctx, m, Vector3.new(w + 0.4, t, d + 0.4), x, h + t / 2, HQ_BACK - d / 2, shell)
	box(ctx, m, Vector3.new(w + 0.6, 1.2, d + 0.6), x, h - 0.7, HQ_BACK - d / 2, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "BayStripe" })
	box(ctx, m, Vector3.new(w - 2 * t, h - 0.3, 0.2), x, 0.3 + (h - 0.3) / 2, back + t + 0.1, { Color = Color3.fromRGB(46, 48, 54), Material = Enum.Material.SmoothPlastic, Name = "BayBackPanel" })
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.8, 7, 0.8), x + sx * 6.5, 3.8, HQ_BACK - 14, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "LiftPost" })
		box(ctx, m, Vector3.new(3.6, 0.3, 0.6), x + sx * 4.6, 2.4, HQ_BACK - 14, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "LiftArm" })
	end
	box(ctx, m, Vector3.new(4.4, 1.6, 11), x, 3.35, HQ_BACK - 14, { Color = ctx.colors.secondary, Material = Enum.Material.Fabric, Name = "CarCover" })
	Geometry.wedge(m, Vector3.new(4.4, 1, 3), ctx.CF(x, 4.65, HQ_BACK - 10, 180), { Color = ctx.colors.secondary, Material = Enum.Material.Fabric, Name = "CarCoverNose" })
	local lamp = box(ctx, m, Vector3.new(6, 0.3, 0.6), x, h - 1.8, HQ_BACK - 14, { Color = Color3.fromRGB(255, 250, 235), Material = Enum.Material.Neon, Name = "BayLight" })
	local pl = Instance.new("PointLight")
	pl.Range = 18
	pl.Brightness = 1.2
	pl.Parent = lamp
end

-- ─────────────────────────────── lobby ───────────────────────────────
local function lobby(ctx: Ctx, m: Model)
	-- glass reception pavilion on the boulevard side with a lit trophy cabinet
	local z0, z1 = HQ_FRONT - 10, HQ_FRONT -- -238..-228
	local zc = (z0 + z1) / 2
	box(ctx, m, Vector3.new(36, 0.6, 10), 0, 0.3, zc, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "LobbyFloor" })
	box(ctx, m, Vector3.new(36, 10, 10), 0, 5.6, zc, {
		Color = Color3.fromRGB(160, 205, 225),
		Material = Enum.Material.Glass,
		Transparency = 0.6,
		Reflectance = 0.15,
		Name = "LobbyGlass",
	})
	box(ctx, m, Vector3.new(37.2, 0.4, 11.2), 0, 10.5, zc, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "LobbyGlow" })
	box(ctx, m, Vector3.new(37, 0.8, 11), 0, 11, zc, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "LobbyRoof" })
	for _, sx in { -1, 1 } do
		-- 0.1 proud of the glass front and side faces
		box(ctx, m, Vector3.new(0.6, 10, 0.6), sx * 17.8, 5.6, z0 + 0.2, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LobbyMullion" })
	end
	local sign = box(ctx, m, Vector3.new(20, 2.2, 0.3), 0, 12.5, z0 + 0.6, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "LobbySign" })
	label(sign, Enum.NormalId.Front, string.upper(ctx.team.name) .. " RACING", ctx.colors.primary)
	-- cabinet: black back panel, three marble shelves, gold cups
	local cx, panelZ = 9, HQ_FRONT - 1.6
	box(ctx, m, Vector3.new(14, 7.2, 0.6), cx, 0.6 + 3.6, panelZ, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetBack" })
	for shelf = 0, 2 do
		local sy = 1.6 + shelf * 2.3
		box(ctx, m, Vector3.new(14, 0.2, 1.6), cx, sy, panelZ - 1.1, { Color = Palette.White, Material = Enum.Material.Marble, Name = "Shelf" })
		for k = 0, 3 do
			local ux = cx - 5 + k * 3.33
			disc(ctx, m, 0.3, 0.9, ux, sy + 0.25, panelZ - 1.1, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupBase" })
			box(ctx, m, Vector3.new(0.25, 0.5, 0.25), ux, sy + 0.65, panelZ - 1.1, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupStem" })
			Geometry.ball(m, 1.0, ctx.CF(ux, sy + 1.25, panelZ - 1.1), { Color = GOLD, Material = Enum.Material.Foil, Name = "Cup" })
		end
	end
	local glow = box(ctx, m, Vector3.new(13, 0.2, 0.3), cx, 7.6, panelZ - 1.6, { Color = Color3.fromRGB(255, 244, 220), Material = Enum.Material.Neon, Name = "CabinetLight" })
	local pl = Instance.new("PointLight")
	pl.Range = 12
	pl.Brightness = 1.5
	pl.Color = Color3.fromRGB(255, 230, 190)
	pl.Parent = glow
	box(ctx, m, Vector3.new(8, 3, 2), -9, 2.1, zc + 1, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Desk" })
	box(ctx, m, Vector3.new(8.4, 0.3, 2.4), -9, 3.75, zc + 1, { Color = Palette.White, Material = Enum.Material.Marble, Name = "DeskTop" })
end

-- ─────────────────────────────── right-hand annexes ───────────────────────────────
local function simRoom(ctx: Ctx, m: Model)
	local x, z = 88, -210
	box(ctx, m, Vector3.new(28, 0.6, 22), x, 0.3, z, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "SimFloor" })
	box(ctx, m, Vector3.new(28, 9, 22), x, 5.1, z, {
		Color = Color3.fromRGB(120, 150, 170),
		Material = Enum.Material.Glass,
		Transparency = 0.55,
		Reflectance = 0.15,
		Name = "SimGlass",
	})
	box(ctx, m, Vector3.new(29.2, 0.4, 23.2), x, 9.6, z, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "SimGlow" })
	box(ctx, m, Vector3.new(29, 0.8, 23), x, 10.2, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "SimRoof" })
	local sign = box(ctx, m, Vector3.new(16, 2, 0.3), x, 11.6, z, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "SimSign" })
	bothLabels(sign, "SIMULATOR", ctx.colors.accent)
	-- wrap-around screen on the boulevard side, facing the track
	local screen = { Color = Color3.fromRGB(30, 90, 200), Material = Enum.Material.Neon, Name = "Screen" }
	box(ctx, m, Vector3.new(10, 5, 0.3), x, 4.6, z - 8, screen)
	for _, sx in { -1, 1 } do
		Geometry.part(m, Vector3.new(7, 5, 0.3), ctx.CF(x + sx * 7.8, 4.6, z - 6.2) * CFrame.Angles(0, math.rad(sx * 40), 0), screen)
	end
	box(ctx, m, Vector3.new(6, 0.6, 8), x, 0.9, z - 1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "RigBase" })
	for _, sx in { -1.8, 1.8 } do
		for _, sz in { -2.6, 2.6 } do
			box(ctx, m, Vector3.new(0.5, 1.2, 0.5), x + sx, 1.8, z - 1 + sz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Actuator" })
		end
	end
	box(ctx, m, Vector3.new(3.2, 1.4, 6), x, 3.1, z - 1, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Tub" })
	box(ctx, m, Vector3.new(1.4, 0.2, 0.6), x, 4.2, z - 3, { Color = Palette.Black, Material = Enum.Material.Rubber, Name = "Wheel" })
end

local function windTunnel(ctx: Ctx, m: Model)
	local x0, z = 160, -200
	-- the base stops 0.2 inside the fan housing so its end face doesn't share the housing's cap
	box(ctx, m, Vector3.new(73.8, 3, 22), x0 - 0.1, 1.5, z, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "TunnelBase" })
	Geometry.cylinder(m, 58, 15, ctx.CF(x0, 10, z), { Color = Color3.fromRGB(210, 214, 220), Material = Enum.Material.Metal, Name = "Tube" })
	for k = -2, 2 do
		Geometry.cylinder(m, 1.2, 15.8, ctx.CF(x0 + k * 12, 10, z), { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Band" })
	end
	Geometry.cylinder(m, 3, 17, ctx.CF(x0 - 29.5, 10, z), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Intake" })
	Geometry.cylinder(m, 8, 19, ctx.CF(x0 + 33, 10, z), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "FanHousing" })
	Geometry.cylinder(m, 0.3, 17, ctx.CF(x0 + 37.15, 10, z), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "FanFace" })
	for k = 0, 5 do
		Geometry.part(m, Vector3.new(if k % 2 == 0 then 0.3 else 0.5, 7.5, 1.6), ctx.CF(x0 + 37.45, 10, z) * CFrame.Angles(math.rad(k * 60), 0, 0) * CFrame.new(0, 3.9, 0), {
			Color = Palette.Steel,
			Material = Enum.Material.Metal,
			Name = "FanBlade",
		})
	end
	Geometry.cylinder(m, 0.6, 2.2, ctx.CF(x0 + 37.6, 10, z), { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "FanHub" })
	local sign = box(ctx, m, Vector3.new(26, 3, 0.4), x0 - 12, 19.6, z, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "TunnelSign" })
	bothLabels(sign, "AERO LAB", ctx.colors.primary)
	for _, dx in { -10, 10 } do
		box(ctx, m, Vector3.new(0.5, 2.4, 0.5), x0 - 12 + dx, 17.3, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "SignPost" })
	end
end

local function museum(ctx: Ctx, m: Model)
	local x0, z = 258, -205
	box(ctx, m, Vector3.new(72, 1, 40), x0, 0.5, z, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "MuseumFloor" })
	box(ctx, m, Vector3.new(72, 12, 40), x0, 7, z, {
		Color = Color3.fromRGB(190, 215, 230),
		Material = Enum.Material.Glass,
		Transparency = 0.55,
		Reflectance = 0.2,
		Name = "MuseumGlass",
	})
	box(ctx, m, Vector3.new(76, 1.2, 44), x0, 13.6, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "MuseumRoof" })
	box(ctx, m, Vector3.new(76.4, 0.4, 44.4), x0, 13.1, z, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "MuseumGlow" })
	-- raised glass atrium on the roof
	box(ctx, m, Vector3.new(40, 3, 20), x0, 15.7, z + 4, {
		Color = Color3.fromRGB(170, 210, 230),
		Material = Enum.Material.Glass,
		Transparency = 0.3,
		Reflectance = 0.3,
		Name = "Atrium",
	})
	box(ctx, m, Vector3.new(41, 0.5, 21), x0, 17.45, z + 4, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "AtriumCap" })
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			box(ctx, m, Vector3.new(1, 12, 1), x0 + sx * 35.6, 7, z + sz * 19.6, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "MuseumPost" })
		end
	end
	local sign = box(ctx, m, Vector3.new(30, 3, 0.4), x0, 15.7, z - 21.5, { Color = GOLD, Material = Enum.Material.Foil, Name = "MuseumSign" })
	bothLabels(sign, "HERITAGE", Palette.Black)
	for k = 0, 3 do
		local plinth = disc(ctx, m, 0.8, 9, x0 - 24 + k * 16, 1.4, z + 4, { Color = Palette.Black, Material = Enum.Material.Marble, Name = "Plinth" })
		plinth:SetAttribute("CarSpot", k + 1)
	end
end

-- ─────────────────────────────── upper-tier dressing ───────────────────────────────
local function ledRibbon(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage < 2 then
		return
	end
	local glow = { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "LED" }
	box(ctx, m, Vector3.new(HQ_W + 1.4, 0.35, HQ_DEPTH + 1.4), 0, GROUND_H - 3.6, HQ_ZC, glow)
	for f = 1, storeys(stage) do
		local inset = (f - 1) * SETBACK
		box(ctx, m, Vector3.new(HQ_W - 2 * inset + 0.4, 0.35, HQ_DEPTH - 2 * inset + 0.4), 0, GROUND_H + f * FLOOR_H - 0.35, HQ_ZC, glow)
	end
end

local function hospitality(ctx: Ctx, m: Model)
	local _, rd, ry = roof(ctx.derived.facilityStage)
	local top = ry + 0.6
	local back = HQ_ZC + rd / 2 - 0.6
	local zc = back - 5
	box(ctx, m, Vector3.new(84, 0.4, 10), -14, top + 0.2, zc, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Deck" })
	box(ctx, m, Vector3.new(84, 2, 0.3), -14, ry + 3.0, HQ_ZC + rd / 2 - 0.3, {
		Color = Palette.Glass,
		Material = Enum.Material.Glass,
		Transparency = 0.6,
		Name = "Balustrade",
	})
	local deckTop = top + 0.4
	for k = 0, 3 do
		local x = -50 + k * 18
		box(ctx, m, Vector3.new(0.25, 6, 0.25), x, deckTop + 3, zc - 1, { Color = Palette.White, Material = Enum.Material.Metal, Name = "ParasolPole" })
		disc(ctx, m, 0.4, 7, x, deckTop + 6.2, zc - 1, {
			Color = if k % 2 == 0 then ctx.colors.primary else ctx.colors.secondary,
			Material = Enum.Material.Fabric,
			Name = "Parasol",
		})
		for _, dx in { -2, 2 } do
			box(ctx, m, Vector3.new(1.8, 0.6, 4.6), x + dx, deckTop + 0.3, zc + 0.8, { Color = Palette.White, Material = Enum.Material.Fabric, Name = "Lounger" })
		end
	end
	box(ctx, m, Vector3.new(8, 3.4, 2.4), 20, deckTop + 1.7, zc - 2, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Bar" })
	box(ctx, m, Vector3.new(8.4, 0.3, 2.8), 20, deckTop + 3.55, zc - 2, { Color = Palette.White, Material = Enum.Material.Marble, Name = "BarTop" })
end

local function helipad(ctx: Ctx, m: Model)
	local rw, _, ry = roof(ctx.derived.facilityStage)
	local top = ry + 0.6
	local x, z = rw / 2 - 0.6 - 15, HQ_ZC
	for _, dx in { -10, 10 } do
		for _, dz in { -10, 10 } do
			box(ctx, m, Vector3.new(1.5, 1.2, 1.5), x + dx, top + 0.6, z + dz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "PadLeg" })
		end
	end
	local padTop = top + 1.6
	local asphalt = Color3.fromRGB(60, 62, 66)
	disc(ctx, m, 0.6, 28, x, padTop - 0.3, z, { Color = asphalt, Material = Enum.Material.Concrete, Name = "Helipad" })
	disc(ctx, m, 0.2, 22, x, padTop + 0.1, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "Ring" })
	disc(ctx, m, 0.26, 20, x, padTop + 0.17, z, { Color = asphalt, Material = Enum.Material.Concrete, Name = "RingInner" })
	local mark = { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "H" }
	for _, dx in { -3, 3 } do
		box(ctx, m, Vector3.new(1.4, 0.2, 9), x + dx, padTop + 0.4, z, mark)
	end
	box(ctx, m, Vector3.new(4.6, 0.2, 1.4), x, padTop + 0.4, z, mark)
	for k = 0, 7 do
		local a = math.rad(k * 45 + 22.5)
		box(ctx, m, Vector3.new(0.8, 0.5, 0.8), x + math.cos(a) * 13, padTop + 0.2, z + math.sin(a) * 13, {
			Color = ctx.colors.accent,
			Material = Enum.Material.Neon,
			Name = "PadLight",
		})
	end
end

local function reflectingPool(ctx: Ctx, m: Model)
	-- two basins either side of the lobby walkway
	local z0, z1 = -247, -239
	local zc = (z0 + z1) / 2
	local d = z1 - z0
	local rim = { Color = Color3.fromRGB(64, 68, 74), Material = Enum.Material.Slate, Name = "PoolRim" }
	for _, cx in { -44, 44 } do
		local w = 44
		for _, sz in { -1, 1 } do
			box(ctx, m, Vector3.new(w, 0.8, 1), cx, 0.4, zc + sz * (d / 2 - 0.5), rim)
		end
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(1, 0.8, d - 2), cx + sx * (w / 2 - 0.5), 0.4, zc, rim)
		end
		box(ctx, m, Vector3.new(w - 2, 0.6, d - 2), cx, 0.3, zc, {
			Color = Color3.fromRGB(18, 74, 98),
			Material = Enum.Material.Glass,
			Reflectance = 0.25,
			Name = "PoolWater",
		})
		for k = -2, 2 do
			local jet = box(ctx, m, Vector3.new(0.6, 0.4, 0.6), cx + k * 8, 0.7, zc, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "Jet" })
			local att = Instance.new("Attachment")
			att.Position = Vector3.new(0, 0.2, 0)
			att.Parent = jet
			local pe = Instance.new("ParticleEmitter")
			pe.Name = "Fountain"
			pe.Color = ColorSequence.new(Color3.fromRGB(210, 235, 255))
			pe.LightEmission = 0.3
			pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
			pe.Size = NumberSequence.new(0.6, 0.2)
			pe.Lifetime = NumberRange.new(0.7, 0.9)
			pe.Rate = 40
			pe.Speed = NumberRange.new(15, 17)
			pe.SpreadAngle = Vector2.new(6, 6)
			pe.Acceleration = Vector3.new(0, -30, 0)
			pe.EmissionDirection = Enum.NormalId.Top
			pe.Parent = att
		end
	end
end

-- ─────────────────────────────── registration ───────────────────────────────
local function stageSig(ctx: Ctx): string
	return "s" .. ctx.derived.facilityStage
end

local function addon(id: string, name: string, build: (Ctx, Model) -> (), stageDependent: boolean?): Builder.Layer
	return {
		name = name,
		signature = function(ctx: Ctx)
			if not ctx.owned[id] then
				return nil
			end
			return if stageDependent then stageSig(ctx) else "v1"
		end,
		build = build,
	}
end

Builder.register({
	{
		name = "HQ",
		signature = function(ctx)
			return stageSig(ctx) .. Builder.flags(ctx.owned, { "f_glass", "f_lobby" })
		end,
		build = hq,
	},
	addon("f_chair", "PitChairs", pitWallChairs),
	addon("f_lamp", "WorkLamp", workLamp),
	addon("f_tools", "Tools", toolsAndTyres),
	addon("f_emblem", "Emblem", emblemSign, true),
	addon("f_bay2", "SecondBay", secondBay, true),
	addon("f_lobby", "Lobby", lobby),
	addon("f_sim", "SimRoom", simRoom),
	addon("f_windtunnel", "WindTunnel", windTunnel),
	addon("f_ribbon", "LEDRibbon", ledRibbon, true),
	addon("f_hospitality", "Hospitality", hospitality, true),
	addon("f_helipad", "Helipad", helipad, true),
	addon("f_museum", "Museum", museum),
	addon("f_lake", "Pool", reflectingPool),
})

return {}
