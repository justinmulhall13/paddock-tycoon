--!strict
-- Team HQ. Stage 0 is a camp (a walk-in site trailer, an open shipping container, a bike rack and
-- a tarp gazebo); each facility stage replaces the main building (walk-in workshop -> walk-in
-- factory hall -> extra floors -> sky lounge). Add-ons are separate layers whose signatures include
-- the stage so they re-seat when the building changes. Buy pads stand inside and round the
-- buildings (Config/Land STAGE_HOMES); every interior keeps a clear walk from its doorway.
--
-- Plot-local layout (paddock zone, z < -162):
--   stage 0 camp     trailer X -58..-22 Z -212..-196 (door X -42..-37), container X 24..52
--                    Z -208..-196 (open at +X), gazebo X 2..16, bike rack X 28..40 Z -189
--   stage 1 shed     X -32..32, Z -204..-170 (front door X -2..2, track bays X -25..-7 / 7..25)
--   Team Office      walk-up kiosk on the back wall of the trailer (X -39), the shed or the hall
--                    (X 0, on the pier between the middle openings); see "team office kiosk"
--   HQ footprint     X -70..70,   Z -228..-170 (entrance X -5..5 on the boulevard side, four
--                    open garages on the track side)
--   pit-side strip   Z -170..-162 (chairs, lamp, tools)
--   front strip      Z -249..-228 (lobby, reflecting pool)
--   left             second bay X -58..-34 (stage 1) or X -95..-71; owner door at X -95
--   right            sim pod X 74..102, wind tunnel X 123..197, museum X 222..294
--
-- Every stacked/abutting piece either touches with opposite-facing faces or is offset by
-- >= 0.1 studs, so nothing z-fights.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Land = require(Shared.Config.Land)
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

-- ─────────────────────────────── interiors: shared bits ───────────────────────────────
local MARKER = Font.new("rbxasset://fonts/families/PermanentMarker.json")
local PAPER = Color3.fromRGB(240, 234, 214)
local INKC = Color3.fromRGB(36, 34, 40)

-- Paper poster on a wall. `cf` is the poster centre on the wall face, its -Z pointing out into
-- the room; the poster stands 0.05 proud of the wall.
local function poster(m: Instance, cf: CFrame, w: number, h: number, lines: { string }, paper: Color3?, ink: Color3?)
	local p = Geometry.part(m, Vector3.new(w, h, 0.06), cf * CFrame.new(0, 0, -0.08), {
		Color = paper or PAPER,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Poster",
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0.5
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Parent = gui
	for i, text in lines do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(0.86, if i == 1 then 0.4 else 0.84 / #lines - 0.02)
		t.FontFace = MARKER
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = ink or INKC
		t.LayoutOrder = i
		t.Parent = gui
	end
	gui.Parent = p
end

-- Ceiling light: a neon strip with a point light, its top against the ceiling at `ceil`.
local function ceilingLight(ctx: Ctx, m: Instance, x: number, ceil: number, z: number, len: number, range: number)
	local lamp = box(ctx, m, Vector3.new(len, 0.2, 0.6), x, ceil - 0.1, z, { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CanCollide = false, Name = "CeilingLight" })
	local pl = Instance.new("PointLight")
	pl.Range = range
	pl.Brightness = 1.1
	pl.Color = Color3.fromRGB(255, 236, 206)
	pl.Parent = lamp
end

-- ─────────────────────────────── stage 0: container camp ───────────────────────────────
-- A site trailer you can walk into (shoe shelf, sofa, the driver desk), a shipping container with
-- its doors folded open (workbench inside, the toolbox and the kart pad by the doors), a bike rack
-- and the old tarp gazebo. Buy pads stand inside and round them (Config/Land STAGE_HOMES).
local TR_X0, TR_X1, TR_Z0, TR_Z1, TR_H = -58, -22, -212, -196, 8.4 -- trailer shell
local TR_DOOR0, TR_DOOR1, TR_DOOR_H = -42, -37, 7
local CT_X0, CT_X1, CT_Z0, CT_Z1, CT_H = 24, 52, -208, -196, 8.5 -- container shell, open at +X
local WALL = 0.4

local function trailer(ctx: Ctx, m: Model)
	local skin = { Color = Color3.fromRGB(214, 210, 196), Material = Enum.Material.Metal, Name = "TrailerWall" }
	local FT = Land.FLOOR_TRAILER
	local cx, cz = (TR_X0 + TR_X1) / 2, (TR_Z0 + TR_Z1) / 2
	local len, dep = TR_X1 - TR_X0, TR_Z1 - TR_Z0
	-- floor between the walls
	box(ctx, m, Vector3.new(len - 2 * WALL, FT, dep - 2 * WALL), cx, FT / 2, cz, { Color = Color3.fromRGB(120, 96, 70), Material = Enum.Material.WoodPlanks, Name = "TrailerFloor" })
	-- back wall (promenade side) and end walls
	box(ctx, m, Vector3.new(len, TR_H, WALL), cx, TR_H / 2, TR_Z0 + WALL / 2, skin)
	for _, x in { TR_X0 + WALL / 2, TR_X1 - WALL / 2 } do
		box(ctx, m, Vector3.new(WALL, TR_H, dep - 2 * WALL), x, TR_H / 2, cz, skin)
	end
	-- track-side wall: door opening and one window (glass in the opening, inset from both faces)
	local fz = TR_Z1 - WALL / 2
	local WIN0, WIN1, WY0, WY1 = -54, -47, 3.2, 6
	local function seg(x0: number, x1: number, y0: number, y1: number)
		box(ctx, m, Vector3.new(x1 - x0, y1 - y0, WALL), (x0 + x1) / 2, (y0 + y1) / 2, fz, skin)
	end
	seg(TR_X0, WIN0, 0, TR_H)
	seg(WIN0, WIN1, 0, WY0)
	seg(WIN0, WIN1, WY1, TR_H)
	seg(WIN1, TR_DOOR0, 0, TR_H)
	seg(TR_DOOR0, TR_DOOR1, TR_DOOR_H, TR_H)
	seg(TR_DOOR1, TR_X1, 0, TR_H)
	box(ctx, m, Vector3.new(WIN1 - WIN0, WY1 - WY0, 0.1), (WIN0 + WIN1) / 2, (WY0 + WY1) / 2, fz, { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.4, Name = "Window" })
	-- door leaf swung open square to the wall, and a pallet for a step
	box(ctx, m, Vector3.new(0.2, TR_DOOR_H - 0.2, TR_DOOR1 - TR_DOOR0), TR_DOOR0 - 0.1, (TR_DOOR_H - 0.2) / 2 + 0.1, TR_Z1 + (TR_DOOR1 - TR_DOOR0) / 2, {
		Color = Color3.fromRGB(58, 60, 64),
		Material = Enum.Material.Metal,
		Name = "Door",
	})
	box(ctx, m, Vector3.new(4, 0.2, 2.4), (TR_DOOR0 + TR_DOOR1) / 2, 0.1, TR_Z1 + 1.3, { Color = Palette.WoodDark, Material = Enum.Material.WoodPlanks, Name = "StepPallet" })
	-- roof slab (its underside is the ceiling), a team-colour band and the hand-painted sign
	box(ctx, m, Vector3.new(len + 0.6, 0.5, dep + 0.6), cx, TR_H + 0.25, cz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TrailerRoof" })
	-- team-colour band on the back and the ends (the track side has the door and window)
	local band = { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "TrailerBand" }
	box(ctx, m, Vector3.new(len + 0.2, 0.8, 0.1), cx, 1.3, TR_Z0 - 0.05, band)
	for _, x in { TR_X0 - 0.05, TR_X1 + 0.05 } do
		box(ctx, m, Vector3.new(0.1, 0.8, dep), x, 1.3, cz, band)
	end
	local top = TR_H + 0.5
	local sign = box(ctx, m, Vector3.new(14, 2.4, 0.3), cx, top + 2, cz, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Sign" })
	bothLabels(sign, string.upper(ctx.team.name), ctx.colors.primary)
	for _, x in { cx - 7.15, cx + 7.15 } do
		box(ctx, m, Vector3.new(0.3, 3, 0.3), x, top + 1.5, cz, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "SignPost" })
	end

	-- inside: sofa at the west end
	local sx = TR_X0 + WALL
	local fabric = { Color = Color3.fromRGB(122, 64, 52), Material = Enum.Material.Fabric, Name = "Sofa" }
	box(ctx, m, Vector3.new(3, 1.4, 8), sx + 1.5, FT + 0.7, -205, fabric)
	box(ctx, m, Vector3.new(0.8, 2.2, 6.4), sx + 0.4, FT + 2.5, -205, fabric)
	for _, z in { -208.6, -201.4 } do
		box(ctx, m, Vector3.new(3, 0.8, 0.8), sx + 1.5, FT + 1.8, z, fabric)
	end
	-- shoe shelf on the back wall behind the shoes pad, pairs of trainers on it
	local bz = TR_Z0 + WALL
	local shelfZ = bz + 0.6
	local wood = { Color = Palette.Wood, Material = Enum.Material.Wood, Name = "Shelf" }
	for _, x in { -51.85, -44.15 } do
		box(ctx, m, Vector3.new(0.3, 5, 1.2), x, FT + 2.5, shelfZ, wood)
	end
	local shoeColours = { Color3.fromRGB(220, 60, 50), Color3.fromRGB(240, 240, 236), Color3.fromRGB(50, 120, 210), Color3.fromRGB(250, 190, 40) }
	for k, y in { 1, 2.5, 4 } do
		box(ctx, m, Vector3.new(7.4, 0.2, 1.2), -48, FT + y, shelfZ, wood)
		for j = 0, 2 do
			box(ctx, m, Vector3.new(1.6, 0.5, 0.9), -50.4 + j * 2.4, FT + y + 0.35, shelfZ, {
				Color = shoeColours[(k + j) % #shoeColours + 1],
				Material = Enum.Material.Fabric,
				CanCollide = false,
				Name = "Trainers",
			})
		end
	end
	poster(m, ctx.CF(-48, FT + 6.4, bz, 180), 5, 1.4, { "RUNNING SHOES" }, Color3.fromRGB(250, 214, 80))
	-- the driver desk at the east end: laptop, a mug and a wanted poster
	local dz = bz + 1.5
	box(ctx, m, Vector3.new(10, 0.3, 3), -29, FT + 2.85, dz, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Desk" })
	for _, x in { -33.85, -24.15 } do
		box(ctx, m, Vector3.new(0.3, 2.7, 3), x, FT + 1.35, dz, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "DeskSide" })
	end
	box(ctx, m, Vector3.new(2.4, 0.15, 1.6), -30, FT + 3.075, dz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Laptop" })
	Geometry.part(m, Vector3.new(2.3, 1.5, 0.12), ctx.CF(-30, FT + 3.75, dz - 0.75) * CFrame.Angles(math.rad(-12), 0, 0), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LaptopLid" })
	Geometry.cylinder(m, 0.7, 0.6, ctx.CF(-26.5, FT + 3.35, dz) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Mug" })
	poster(m, ctx.CF(-29, FT + 5.8, bz, 180), 6, 3.4, { "WANTED", "RACE DRIVER", "ASK AT THE DESK" })
	-- on the inside of the track-side wall
	poster(m, ctx.CF(-30, FT + 4.6, TR_Z1 - WALL, 0), 4.4, 3, { "LAP RECORD", "0:52", "BEAT IT" }, Color3.fromRGB(250, 250, 246))
	poster(m, ctx.CF(TR_X1 - WALL, FT + 4.4, -204, 90), 4, 2.6, { "TEAM MEETING", "THURSDAY 6PM", "BRING SNACKS" })
	ceilingLight(ctx, m, -40, TR_H, -204, 8, 22)
end

local function container(ctx: Ctx, m: Model)
	local blue = Color3.fromRGB(52, 86, 120)
	local ribC = blue:Lerp(Color3.new(0, 0, 0), 0.18)
	local steel = { Color = blue, Material = Enum.Material.CorrodedMetal, Name = "Container" }
	local FC = Land.FLOOR_CONTAINER
	local t = 0.3
	local cx, cz = (CT_X0 + CT_X1) / 2, (CT_Z0 + CT_Z1) / 2
	local len, dep = CT_X1 - CT_X0, CT_Z1 - CT_Z0
	box(ctx, m, Vector3.new(len - t, FC, dep - 2 * t), cx + t / 2, FC / 2, cz, { Color = Color3.fromRGB(96, 74, 54), Material = Enum.Material.WoodPlanks, Name = "ContainerFloor" })
	for _, z in { CT_Z0 + t / 2, CT_Z1 - t / 2 } do
		box(ctx, m, Vector3.new(len, CT_H, t), cx, CT_H / 2, z, steel)
	end
	box(ctx, m, Vector3.new(t, CT_H, dep - 2 * t), CT_X0 + t / 2, CT_H / 2, cz, steel)
	box(ctx, m, Vector3.new(len, t, dep), cx, CT_H + t / 2, cz, steel)
	-- door header across the open end, as tall as the walls are thick (the opening is 7.7 above the
	-- floor): a camera above its underside sees into the back of the container only below the line
	-- past it, and 0.6 tall it cut the back kart's name tag from most cameras above Y 8
	box(ctx, m, Vector3.new(0.5, t, dep - 2 * t), CT_X1 - 0.25, CT_H - t / 2, cz, { Color = ribC, Material = Enum.Material.CorrodedMetal, Name = "Header" })
	-- corrugation ribs on both long sides
	for i = CT_X0 + 1, CT_X1 - 1, 2 do
		for _, z in { CT_Z0 - 0.125, CT_Z1 + 0.125 } do
			box(ctx, m, Vector3.new(0.5, CT_H - 0.4, 0.25), i, CT_H / 2, z, { Color = ribC, Material = Enum.Material.CorrodedMetal, Name = "Rib" })
		end
	end
	-- the two door leaves folded back flat against the ribs, lock bars on their outer faces
	for _, s in { -1, 1 } do
		local z = if s > 0 then CT_Z1 + 0.25 + 0.1 else CT_Z0 - 0.25 - 0.1
		box(ctx, m, Vector3.new(dep / 2, CT_H - 0.3, 0.2), CT_X1 - dep / 4, (CT_H - 0.3) / 2 + 0.15, z, { Color = blue, Material = Enum.Material.CorrodedMetal, Name = "ContainerDoor" })
		for _, dx in { -1.6, 1.6 } do
			box(ctx, m, Vector3.new(0.15, CT_H - 1.1, 0.15), CT_X1 - dep / 4 + dx, (CT_H - 0.3) / 2 + 0.15, z + s * 0.175, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "LockBar" })
		end
	end
	-- workbench along the back half of the south wall, a vice and a jar of bolts
	local wz = CT_Z0 + t + 1.25
	box(ctx, m, Vector3.new(10, 0.4, 2.5), 31, FC + 3, wz, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Workbench" })
	for _, x in { 26.3, 35.7 } do
		box(ctx, m, Vector3.new(0.4, 2.8, 2.5), x, FC + 1.4, wz, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "BenchLeg" })
	end
	box(ctx, m, Vector3.new(1.2, 0.9, 1), 28, FC + 3.65, wz, { Color = Color3.fromRGB(40, 90, 160), Material = Enum.Material.Metal, Name = "Vice" })
	Geometry.cylinder(m, 0.8, 0.7, ctx.CF(33.5, FC + 3.6, wz) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.3, Name = "BoltJar" })
	poster(m, ctx.CF(31, FC + 5.6, CT_Z0 + t, 180), 5, 2.2, { "SPANNERS BACK", "IN THE BOX!" })
	ceilingLight(ctx, m, 38, CT_H, cz, 6, 18)
end

-- Bike rack: a ground rail with four hoops, across the yard from the container.
local function bikeRack(ctx: Ctx, m: Model)
	local steel = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "BikeRack" }
	local z = -189
	box(ctx, m, Vector3.new(12, 0.3, 0.4), 34, 0.15, z, steel)
	for k = 0, 3 do
		local x = 29.5 + k * 3
		for _, dz in { -0.6, 0.6 } do
			box(ctx, m, Vector3.new(0.2, 2.2, 0.2), x, 1.1, z + dz, steel)
		end
		box(ctx, m, Vector3.new(0.2, 0.2, 1.4), x, 2.3, z, steel)
	end
	local sign = box(ctx, m, Vector3.new(4, 1.2, 0.2), 34, 3.2, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "RackSign" })
	bothLabels(sign, "BIKES", Palette.Black, 30)
	for _, x in { 31.9, 36.1 } do
		box(ctx, m, Vector3.new(0.2, 3.5, 0.2), x, 0.3 + 1.75, z, steel)
	end
end

local function containerCamp(ctx: Ctx, m: Model)
	trailer(ctx, m)
	container(ctx, m)
	bikeRack(ctx, m)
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
-- Walk-in shed: a front door on the promenade side, two open roller-door bays facing the track,
-- a workbench and tyre racks along the end walls, buy pads on the floor between them.
local WS_W, WS_D, WS_H = 64, 34, 12
local WS_FRONT = HQ_BACK - WS_D -- -204
local WS_ZC = HQ_BACK - WS_D / 2 -- -187
local WS_BAYS = { { -25, -7 }, { 7, 25 } } -- roller-door openings in the track-side wall
local WS_BAY_H = 9
local WS_DOOR_W, WS_DOOR_H = 4, 6
local RIB = 0.25 -- corrugation ribs stand this proud of the long walls

local function workshop(ctx: Ctx, m: Model)
	local wallC = Color3.fromRGB(196, 200, 204)
	local ribC = wallC:Lerp(Color3.new(0, 0, 0), 0.1)
	local shell = { Color = wallC, Material = Enum.Material.Metal, Name = "Shed" }
	local FW = Land.FLOOR_WORKSHOP
	local hx, t = WS_W / 2, WALL
	box(ctx, m, Vector3.new(WS_W - 2 * t, FW, WS_D - 2 * t), 0, FW / 2, WS_ZC, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "ShedFloor" })
	-- end walls
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, WS_H, WS_D - 2 * t), sx * (hx - t / 2), WS_H / 2, WS_ZC, shell)
	end
	-- front wall with the door
	local fz, bz = WS_FRONT + t / 2, HQ_BACK - t / 2
	local dh = WS_DOOR_W / 2
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(hx - dh, WS_H, t), sx * (hx + dh) / 2, WS_H / 2, fz, shell)
	end
	box(ctx, m, Vector3.new(WS_DOOR_W, WS_H - WS_DOOR_H, t), 0, (WS_H + WS_DOOR_H) / 2, fz, shell)
	-- the door leaf stands open into the shed
	box(ctx, m, Vector3.new(0.2, 5.6, WS_DOOR_W), -dh - 0.1, FW + 2.85, WS_FRONT + t + WS_DOOR_W / 2, {
		Color = Color3.fromRGB(45, 45, 48),
		Material = Enum.Material.Metal,
		Name = "Door",
	})
	-- track-side wall: piers between the two bays, lintels over them
	local edges = { -hx, WS_BAYS[1][1], WS_BAYS[1][2], WS_BAYS[2][1], WS_BAYS[2][2], hx }
	for k = 1, #edges - 1, 2 do
		local x0, x1 = edges[k], edges[k + 1]
		box(ctx, m, Vector3.new(x1 - x0, WS_H, t), (x0 + x1) / 2, WS_H / 2, bz, shell)
	end
	for _, bay in WS_BAYS do
		box(ctx, m, Vector3.new(bay[2] - bay[1], WS_H - WS_BAY_H, t), (bay[1] + bay[2]) / 2, (WS_H + WS_BAY_H) / 2, bz, shell)
		-- the roller door rolled up into its drum under the lintel
		box(ctx, m, Vector3.new(bay[2] - bay[1], 0.8, 0.8), (bay[1] + bay[2]) / 2, WS_BAY_H - 0.4, HQ_BACK - t - 0.4, { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "RollerDrum" })
	end
	-- ribs on the long faces (not over the openings), 0.25 proud; a team stripe round the outside,
	-- on the rib fronts along the long faces and on the end walls (which carry no ribs)
	local sy = 10.6
	local stripe = { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Stripe" }
	for _, sz in { -1, 1 } do
		box(ctx, m, Vector3.new(WS_W, 1.6, 0.1), 0, sy, WS_ZC + sz * (WS_D / 2 + RIB + 0.05), stripe)
	end
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.1, 1.6, WS_D + 2 * (RIB + 0.1)), sx * (hx + 0.05), sy, WS_ZC, stripe)
	end
	for i = -hx + 2, hx - 2, 3 do
		if math.abs(i) > dh + 0.6 then
			box(ctx, m, Vector3.new(0.35, 11.6, RIB), i, 5.8, WS_FRONT - RIB / 2, { Color = ribC, Material = Enum.Material.Metal, Name = "Rib" })
		end
		local inBay = false
		for _, bay in WS_BAYS do
			if i > bay[1] - 0.6 and i < bay[2] + 0.6 then
				inBay = true
			end
		end
		if not inBay then
			box(ctx, m, Vector3.new(0.35, 11.6, RIB), i, 5.8, HQ_BACK + RIB / 2, { Color = ribC, Material = Enum.Material.Metal, Name = "Rib" })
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
	local sign = box(ctx, m, Vector3.new(30, 3.4, 0.4), 0, 8, WS_FRONT - RIB - 0.2, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "Sign" })
	label(sign, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.primary)

	-- inside: a steel tie beam with lights under it, a workbench on the west wall, tyre racks east
	local ix = hx - t
	box(ctx, m, Vector3.new(2 * ix, 0.6, 0.6), 0, WS_H - 0.3, WS_ZC, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TieBeam" })
	for _, x in { -18, 18 } do
		ceilingLight(ctx, m, x, WS_H - 0.6, WS_ZC, 8, 30)
	end
	box(ctx, m, Vector3.new(3, 0.4, 14), -ix + 1.5, FW + 3, -186, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Workbench" })
	for _, z in { -192.6, -179.4 } do
		box(ctx, m, Vector3.new(3, 2.8, 0.4), -ix + 1.5, FW + 1.4, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "BenchLeg" })
	end
	box(ctx, m, Vector3.new(0.2, 4, 12), -ix + 0.1, FW + 6, -186, { Color = Color3.fromRGB(150, 110, 70), Material = Enum.Material.Wood, Name = "ToolBoard" })
	for k = 0, 4 do
		box(ctx, m, Vector3.new(0.2, 1.6, 0.3), -ix + 0.3, FW + 6, -190.8 + k * 2.4, { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "Spanner" })
	end
	for _, z in { -191, -183 } do
		for h = 0, 2 do
			disc(ctx, m, 0.9, 2.6, ix - 1.4, FW + 0.45 + h * 0.9, z, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
		end
	end
	poster(m, ctx.CF(-20, FW + 5, WS_FRONT + t, 180), 5, 3, { "SAFETY FIRST", "SAFETY SECOND", "THEN LAPS" }, Color3.fromRGB(250, 214, 80))
	poster(m, ctx.CF(20, FW + 5, WS_FRONT + t, 180), 4.4, 3, { "LAP RECORD", "0:41", "BEAT IT" }, Color3.fromRGB(250, 250, 246))
end

-- ─────────────────────────────── stage 2+: factory + floors ───────────────────────────────
-- The ground floor is a walk-in build hall: an entrance on the promenade side, four open garages
-- on the track side, the fascia's underside as the ceiling. Upper floors sit on top.
local GARAGES = { { -64, -38 }, { -30, -4 }, { 4, 30 }, { 38, 64 } }
local GARAGE_H = 10 -- opening height above the hall floor
local ENTRANCE_W, ENTRANCE_H = 10, 7.6
local HALL_T = 0.6 -- hall wall thickness
local CEIL = GROUND_H - 3.2 -- 12.8: fascia underside

local function hall(ctx: Ctx, m: Model)
	local FF = Land.FLOOR_FACTORY
	local white = { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Hall" }
	local hx, t = HQ_W / 2, HALL_T
	local wallH = CEIL - FF
	local wy = FF + wallH / 2
	box(ctx, m, Vector3.new(HQ_W + 0.8, FF, HQ_DEPTH + 0.8), 0, FF / 2, HQ_ZC, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "Plinth" })
	-- end walls
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, wallH, HQ_DEPTH - 2 * t), sx * (hx - t / 2), wy, HQ_ZC, white)
	end
	-- promenade side: entrance in the middle, glazing band either side of it
	local fz = HQ_FRONT + t / 2
	local eh = ENTRANCE_W / 2
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(hx - eh, wallH, t), sx * (hx + eh) / 2, wy, fz, white)
		box(ctx, m, Vector3.new(hx - eh - 7, 6, 0.4), sx * (hx + eh) / 2 - sx * 0.5, 6.5, HQ_FRONT - 0.2, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.2, Name = "Glazing" })
		box(ctx, m, Vector3.new(0.6, ENTRANCE_H, 0.4), sx * (eh + 0.3), FF + ENTRANCE_H / 2, HQ_FRONT - 0.2, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "EntranceJamb" })
	end
	box(ctx, m, Vector3.new(ENTRANCE_W, CEIL - FF - ENTRANCE_H, t), 0, FF + ENTRANCE_H + (CEIL - FF - ENTRANCE_H) / 2, fz, white)
	-- track side: piers between the garages, lintels over them, team-colour headers
	local bz = HQ_BACK - t / 2
	local edges = { -hx }
	for _, g in GARAGES do
		table.insert(edges, g[1])
		table.insert(edges, g[2])
	end
	table.insert(edges, hx)
	for k = 1, #edges - 1, 2 do
		local x0, x1 = edges[k], edges[k + 1]
		box(ctx, m, Vector3.new(x1 - x0, wallH, t), (x0 + x1) / 2, wy, bz, white)
	end
	for _, g in GARAGES do
		local w, x = g[2] - g[1], (g[1] + g[2]) / 2
		local ly = FF + GARAGE_H
		box(ctx, m, Vector3.new(w, CEIL - ly, t), x, (ly + CEIL) / 2, bz, white)
		box(ctx, m, Vector3.new(w, 1.2, 0.6), x, 11.6, HQ_BACK + 0.3, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "GarageHeader" })
		-- a two-post lift in each garage
		local gz = HQ_BACK - 30
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(0.8, 6, 0.8), x + sx * 6.5, FF + 3, gz, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "LiftPost" })
		end
		box(ctx, m, Vector3.new(12.2, 0.3, 0.6), x, FF + 5.6, gz, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "LiftBeam" })
	end
	-- inside: ceiling lights, parts racks on the promenade wall, team banners
	for _, x in { -51, -17, 17, 51 } do
		ceilingLight(ctx, m, x, CEIL, -198, 10, 36)
	end
	local rack = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "PartsRack" }
	for _, sx in { -1, 1 } do
		local x = sx * 42
		for _, dx in { -9.85, 9.85 } do
			box(ctx, m, Vector3.new(0.3, 7, 2), x + dx, FF + 3.5, HQ_FRONT + t + 1, rack)
		end
		for _, y in { 1.2, 3.6, 6 } do
			box(ctx, m, Vector3.new(19.4, 0.2, 2), x, FF + y, HQ_FRONT + t + 1, rack)
			for k = 0, 3 do
				box(ctx, m, Vector3.new(3.2, 1.2, 1.6), x - 7.2 + k * 4.8, FF + y + 0.7, HQ_FRONT + t + 1, {
					Color = if (k + math.floor(y)) % 2 == 0 then ctx.colors.primary else Palette.White,
					Material = Enum.Material.SmoothPlastic,
					CanCollide = false,
					Name = "PartsCrate",
				})
			end
		end
	end
	for _, x in { -34, 0, 34 } do
		local b = box(ctx, m, Vector3.new(6, 3, 0.1), x, CEIL - 2.5, HQ_BACK - t - 0.05, { Color = ctx.colors.primary, Material = Enum.Material.Fabric, CanCollide = false, Name = "Banner" })
		label(b, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.secondary, 30)
	end
end

local function factory(ctx: Ctx, m: Model, stage: number)
	local glassy = ctx.owned.f_glass == true
	hall(ctx, m)
	local fascia = box(ctx, m, Vector3.new(HQ_W + 1, 3.6, HQ_DEPTH + 1), 0, GROUND_H - 1.4, HQ_ZC, {
		Color = ctx.colors.primary,
		Material = Enum.Material.SmoothPlastic,
		Name = "Fascia",
	})
	bothLabels(fascia, string.upper(ctx.team.name), ctx.colors.secondary, 14, 3)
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
		box(ctx, m, Vector3.new(50, 8.95, 22), -15, py + 4.525, -203, {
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
				box(ctx, m, Vector3.new(0.6, 8.9, 0.6), -15 + sx * 24.8, py + 4.45, -203 + sz * 10.8, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "SkyPost" })
			end
		end
	end
	if not ctx.owned.f_lobby then
		-- stops at the glazing's front face (HQ_FRONT - 0.4)
		box(ctx, m, Vector3.new(30, 0.8, 5.6), 0, 8.4, HQ_FRONT - 3.2, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "Canopy" })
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

-- ─────────────────────────────── team office kiosk ───────────────────────────────
-- A walk-up terminal inside the HQ at every stage, its own layer so buying the glass or the lobby
-- leaves it alone. Its "Team Office" ProximityPrompt (tag "TeamOffice") opens the office pages of
-- the owner's HQ tablet (UI/Tablet: TEAM and SEASON); each client switches off the prompts on
-- other teams' plots. Nothing here sells an item.
--   stage 0   trailer back wall X -42.2..-36.7, between the shoe shelf and the driver desk: a
--             filing cabinet with an old monitor on it, a sticky note and a bin
--   stage 1   workshop pier between the bays, X -2.1..2.1: steel pedestal, wall screen, sign
--   stage 2+  hall pier between the middle garages, X -2.3..2.3: white podium, wall screen, sign
-- Each body stands 0.1 or more off its wall (brackets and sign plates touch it face to face), and
-- the walk from the doorway to it stays clear of pads.
local OFFICE_TAG = "TeamOffice"
local MONO = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Bold)

-- Lines of text on the part's Front face, the first one larger. `glow` lights the text itself
-- (screens); without it the text takes the room light (paper). Small parts take a higher `pps`
-- so the canvas stays sharp.
local function writeLines(part: BasePart, lines: { string }, color: Color3, font: Font, glow: boolean, pps: number)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pps
	gui.LightInfluence = if glow then 0 else 0.5
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0.04, 0)
	list.Parent = gui
	for i, text in lines do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(0.86, if i == 1 then 0.4 else 0.22)
		t.FontFace = font
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.LayoutOrder = i
		t.Parent = gui
	end
	gui.Parent = part
	if glow then
		local light = Instance.new("SurfaceLight")
		light.Face = Enum.NormalId.Front
		light.Range = 7
		light.Angle = 110
		light.Brightness = 0.6
		light.Color = color
		light.Parent = part
	end
end

-- The prompt hangs off an attachment on `part`, placed at plot-local `at` (in front of the
-- kiosk at chest height). Default key: E on keyboard, ButtonX on a gamepad, tap on touch.
local function officePrompt(ctx: Ctx, part: BasePart, at: Vector3)
	local att = Instance.new("Attachment")
	att.Name = "OfficePrompt"
	att.Parent = part
	att.WorldPosition = ctx.W(at.X, at.Y, at.Z)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TeamOffice"
	prompt.ActionText = "Open"
	prompt.ObjectText = "Team Office"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 8
	-- line of sight stays on (the default), so the prompt never shows through the HQ's walls to
	-- someone outside; the attachment hangs clear of the kiosk, which never blocks it
	prompt.Parent = att
	CollectionService:AddTag(prompt, OFFICE_TAG)
end

local SCREEN_TEXT = { "TEAM OFFICE", "TEAM · SEASON" }

-- Stage 0: a dented filing cabinet against the trailer's back wall, an old beige monitor on it
-- turned a little off square, a crooked sticky note, a bin with a paper ball, a paper sign.
local function officeTrailer(ctx: Ctx, m: Model)
	local FT = Land.FLOOR_TRAILER
	local bz = TR_Z0 + WALL -- -211.6, the back wall's inner face
	local x = -39
	local beige = Color3.fromRGB(196, 186, 160)
	-- cabinet back 0.1 off the wall: Z -211.5..-209.3
	local cab = box(ctx, m, Vector3.new(3, 3.6, 2.2), x, FT + 1.8, bz + 1.2, { Color = beige, Material = Enum.Material.Metal, Name = "FilingCabinet" })
	local front = bz + 2.3
	for _, y in { 1.2, 2.4 } do
		box(ctx, m, Vector3.new(2.6, 0.12, 0.1), x, FT + y, front + 0.05, { Color = beige:Lerp(Color3.new(0, 0, 0), 0.35), Material = Enum.Material.Metal, CanCollide = false, Name = "DrawerSeam" })
	end
	for _, y in { 0.85, 2.05, 3.25 } do
		box(ctx, m, Vector3.new(0.8, 0.2, 0.2), x, FT + y, front + 0.1, { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "DrawerHandle" })
	end
	local note = Geometry.part(m, Vector3.new(0.6, 0.6, 0.04), ctx.CF(x + 1, FT + 2.95, front + 0.02, 180) * CFrame.Angles(0, 0, math.rad(9)), {
		Color = Color3.fromRGB(250, 228, 90),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "StickyNote",
	})
	writeLines(note, { "NEW", "SEASONS", "HERE" }, INKC, MARKER, false, 150)
	-- the monitor sits on the cabinet top, yawed 8 degrees (its back corners stay 0.14 off the wall)
	local mon = ctx.CF(x - 0.2, FT + 3.6 + 1.1, bz + 1.4, 172)
	Geometry.part(m, Vector3.new(2.4, 2.2, 2.2), mon, { Color = beige:Lerp(Color3.new(1, 1, 1), 0.25), Material = Enum.Material.SmoothPlastic, Name = "OldMonitor" })
	local screen = Geometry.part(m, Vector3.new(1.9, 1.5, 0.06), mon * CFrame.new(0, 0.15, -1.13), {
		Color = Color3.fromRGB(16, 40, 24),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "Screen",
	})
	writeLines(screen, SCREEN_TEXT, Color3.fromRGB(110, 255, 140), MONO, true, 60)
	-- bin by the cabinet, a screwed-up page on top
	disc(ctx, m, 1.4, 1.2, x - 2.6, FT + 0.7, bz + 1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Bin" })
	Geometry.ball(m, 0.45, ctx.CF(x - 2.5, FT + 1.55, bz + 1.1), { Color = PAPER, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "PaperBall" })
	poster(m, ctx.CF(x, FT + 6.9, bz, 180), 4.6, 1.3, { "TEAM OFFICE" })
	officePrompt(ctx, cab, Vector3.new(x, FT + 3.2, front + 1))
end

-- Stage 1: a steel pedestal with a sloped console against the pier between the bays, a screen
-- on a wall bracket above it, a sign plate and a rubber mat in front.
local function officeWorkshop(ctx: Ctx, m: Model)
	local FW = Land.FLOOR_WORKSHOP
	local wz = HQ_BACK - WALL -- -170.4, the pier's inner face
	local bz = wz - 0.1 -- pedestal back
	-- pedestal Z -172.1..-170.5; the console wedge on top rises toward the wall (+Z)
	local base = box(ctx, m, Vector3.new(2.4, 3.2, 1.6), 0, FW + 1.6, bz - 0.8, { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "KioskBase" })
	Geometry.wedge(m, Vector3.new(2.4, 0.9, 1.6), ctx.CF(0, FW + 3.65, bz - 0.8), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "KioskConsole" })
	box(ctx, m, Vector3.new(2.2, 0.5, 0.1), 0, FW + 2.6, bz - 1.65, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "KioskStripe" })
	-- bracket Z -170.5..-170.4, bezel -170.8..-170.5, screen -170.86..-170.8
	box(ctx, m, Vector3.new(0.8, 0.8, 0.1), 0, FW + 5.4, wz - 0.05, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ScreenBracket" })
	box(ctx, m, Vector3.new(2.8, 1.9, 0.3), 0, FW + 5.4, wz - 0.25, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "ScreenBezel" })
	local screen = box(ctx, m, Vector3.new(2.5, 1.6, 0.06), 0, FW + 5.4, wz - 0.43, { Color = Color3.fromRGB(18, 30, 44), Material = Enum.Material.SmoothPlastic, Name = "Screen" })
	writeLines(screen, SCREEN_TEXT, Color3.fromRGB(120, 220, 255), MONO, true, 60)
	local sign = box(ctx, m, Vector3.new(4.2, 0.9, 0.2), 0, FW + 7.3, wz - 0.1, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "OfficeSign" })
	label(sign, Enum.NormalId.Front, "TEAM OFFICE", ctx.colors.primary, 40)
	box(ctx, m, Vector3.new(3.2, 0.1, 2), 0, FW + 0.05, bz - 2.8, { Color = Palette.Tyre, Material = Enum.Material.Rubber, CanCollide = false, Name = "KioskMat" })
	officePrompt(ctx, base, Vector3.new(0, FW + 3.6, bz - 1.9))
end

-- Stage 2+: a white podium with a team-colour front and an accent strip against the middle
-- pier, a screen on a bracket above it and a sign plate under the team banner (Y 8.8..11.8).
local function officeHall(ctx: Ctx, m: Model)
	local FF = Land.FLOOR_FACTORY
	local wz = HQ_BACK - HALL_T -- -170.6, the pier's inner face (the banner hangs at -170.7..-170.6)
	local bz = wz - 0.2 -- podium back, behind the banner's front plane
	-- podium Z -172.6..-170.8, front panel and strip -172.7..-172.6
	local podium = box(ctx, m, Vector3.new(3, 3.4, 1.8), 0, FF + 1.7, bz - 0.9, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "KioskPodium" })
	box(ctx, m, Vector3.new(2.6, 2.6, 0.1), 0, FF + 1.7, bz - 1.85, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "KioskPanel" })
	box(ctx, m, Vector3.new(2.6, 0.15, 0.1), 0, FF + 0.25, bz - 1.85, { Color = ctx.colors.accent, Material = Enum.Material.Neon, CanCollide = false, Name = "KioskGlow" })
	Geometry.wedge(m, Vector3.new(3, 0.8, 1.8), ctx.CF(0, FF + 3.8, bz - 0.9), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "KioskConsole" })
	-- bracket Z -170.8..-170.6, bezel -171.1..-170.8, screen -171.16..-171.1
	box(ctx, m, Vector3.new(1, 1, 0.2), 0, FF + 5.6, wz - 0.1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ScreenBracket" })
	box(ctx, m, Vector3.new(3.6, 2.2, 0.3), 0, FF + 5.6, bz - 0.15, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "ScreenBezel" })
	local screen = box(ctx, m, Vector3.new(3.3, 1.9, 0.06), 0, FF + 5.6, bz - 0.33, { Color = Color3.fromRGB(16, 24, 40), Material = Enum.Material.SmoothPlastic, Name = "Screen" })
	writeLines(screen, SCREEN_TEXT, Color3.fromRGB(140, 210, 255), MONO, true, 60)
	-- sign plate Y 7.6..8.4, clear of the bezel top (7.1) and the banner
	local sign = box(ctx, m, Vector3.new(4.6, 0.8, 0.2), 0, FF + 7.6, wz - 0.1, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "OfficeSign" })
	label(sign, Enum.NormalId.Front, "TEAM OFFICE", ctx.colors.primary, 40)
	box(ctx, m, Vector3.new(3.6, 0.1, 2.2), 0, FF + 0.05, bz - 3, { Color = Palette.Tyre, Material = Enum.Material.Rubber, CanCollide = false, Name = "KioskMat" })
	officePrompt(ctx, podium, Vector3.new(0, FF + 3.8, bz - 2.1))
end

local function teamOffice(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage == 0 then
		officeTrailer(ctx, m)
	elseif stage == 1 then
		officeWorkshop(ctx, m)
	else
		officeHall(ctx, m)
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

-- Toolbox and tyre stack: inside the container at the camp, then by the HQ's west end.
local function toolsAndTyres(ctx: Ctx, m: Model)
	local x, z, y, face = -58, -166.5, 0, 1 -- face: drawers toward +Z (the track)
	if ctx.derived.facilityStage == 0 then
		x, z, y, face = 30, -197.6, Land.FLOOR_CONTAINER, -1 -- against the container's north wall
	end
	box(ctx, m, Vector3.new(4, 3, 2), x, y + 1.5, z, { Color = Color3.fromRGB(190, 30, 30), Material = Enum.Material.Metal, Name = "ToolChest" })
	for i = 0, 2 do
		box(ctx, m, Vector3.new(3.6, 0.15, 0.2), x, y + 0.7 + i * 0.9, z + face * 1.05, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "DrawerLine" })
	end
	-- each tyre 0.8 thick on a 0.9 step, so a dark seam shows between them, with a lighter rim
	-- 0.02 proud of both faces
	for stack = 0, 1 do
		for h = 0, 3 do
			local tx, ty, tz = x + 5 + stack * 2.9, y + 0.4 + h * 0.9, z + face * 0.2
			disc(ctx, m, 0.8, 2.6, tx, ty, tz, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
			disc(ctx, m, 0.84, 1.4, tx, ty, tz, { Color = Color3.fromRGB(120, 122, 128), Material = Enum.Material.Metal, Name = "TyreRim" })
		end
	end
end

-- ─────────────────────────────── emblem ───────────────────────────────
-- Team crest marks in the XY plane of `face`. Each bar stands 0.06 further out than the one
-- before (four depths, then round again), so bars that cross never share a face plane.
local function emblemMarks(m: Instance, face: CFrame, u: number, kind: string, props: Geometry.PartProps)
	local n = 0
	local function bar(w: number, h: number, x: number, y: number, rot: number)
		n += 1
		Geometry.part(m, Vector3.new(w * u, h * u, 0.4), face * CFrame.new(x * u, y * u, -((n - 1) % 4) * 0.06) * CFrame.Angles(0, 0, math.rad(rot)), props)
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

-- Crest of diameter `s`; disc axis along cf's Z, marks on its -Z face (and its +Z face unless
-- it is mounted on a wall).
local function emblem(m: Instance, cf: CFrame, s: number, team: any, colors: Palette.TeamColors, oneSided: boolean?)
	local axis = CFrame.Angles(0, math.rad(90), 0) -- cylinder X -> cf Z
	Geometry.cylinder(m, 0.6, s, cf * axis, { Color = colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "EmblemDisc" })
	Geometry.cylinder(m, 0.4, s * 1.08, cf * axis, { Color = colors.accent, Material = Enum.Material.Neon, Name = "EmblemRim" })
	local props = { Color = colors.primary, Material = Enum.Material.SmoothPlastic, Name = "EmblemMark" }
	local u = s / 10
	emblemMarks(m, cf * CFrame.new(0, 0, -0.4), u, team.emblem, props)
	if not oneSided then
		emblemMarks(m, cf * CFrame.Angles(0, math.pi, 0) * CFrame.new(0, 0, -0.4), u, team.emblem, props)
	end
end

local function emblemSign(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage <= 1 then
		-- on the workshop front wall, right of the sign (the disc's back face sits on the rib fronts)
		emblem(m, ctx.CF(23, 5.8, WS_FRONT - RIB - 0.3), 7.5, ctx.team, ctx.colors, true)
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
	box(ctx, m, Vector3.new(w - 0.2, 0.3, d - 0.3), x, 0.15, HQ_BACK - d / 2 + 0.05, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "BayFloor" })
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
	-- glass reception pavilion on the boulevard side: open doorway at X -5..5 lined up with the
	-- hall entrance, no back wall (the hall's front wall closes it), a desk and a lit trophy cabinet
	local z0, z1 = HQ_FRONT - 10, HQ_FRONT - 0.4 -- -238..-228.4 (the hall glazing's front face)
	local zc = (z0 + z1) / 2
	local LF = Land.FLOOR_FACTORY -- floor top, level with the hall
	local wallH = 10.2 -- floor to roof underside (10.6)
	local wy = LF + wallH / 2
	local glass = {
		Color = Color3.fromRGB(160, 205, 225),
		Material = Enum.Material.Glass,
		Transparency = 0.6,
		Reflectance = 0.15,
		Name = "LobbyGlass",
	}
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LobbyMullion" }
	box(ctx, m, Vector3.new(36, LF, z1 - z0), 0, LF / 2, zc, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "LobbyFloor" })
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(13, wallH, 0.3), sx * 11.5, wy, z0 + 0.15, glass) -- front, x 5..18
		box(ctx, m, Vector3.new(0.3, wallH, z1 - z0 - 0.3), sx * 17.85, wy, (z0 + 0.3 + z1) / 2, glass) -- side
		-- corner posts 0.1 proud of both glass faces, door jambs wrapping the glass ends (both stand on the ground)
		local postH = LF + wallH - 0.1 -- top inside the glow band, 0.1 under the glass tops
		box(ctx, m, Vector3.new(0.6, postH, 0.6), sx * 17.8, postH / 2, z0 + 0.2, steel)
		box(ctx, m, Vector3.new(0.4, postH, 0.5), sx * 5.1, postH / 2, z0 + 0.15, steel)
	end
	-- roof meets the hall wall's front face; the glow band stops 0.1 short of it
	box(ctx, m, Vector3.new(37.2, 0.4, HQ_FRONT - 0.1 - (z0 - 0.6)), 0, 10.5, (HQ_FRONT - 0.1 + z0 - 0.6) / 2, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "LobbyGlow" })
	box(ctx, m, Vector3.new(37, 0.8, HQ_FRONT - (z0 - 0.5)), 0, 11, (HQ_FRONT + z0 - 0.5) / 2, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "LobbyRoof" })
	local sign = box(ctx, m, Vector3.new(20, 2.2, 0.3), 0, 12.5, z0 + 0.6, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "LobbySign" })
	label(sign, Enum.NormalId.Front, "TEAM " .. string.upper(ctx.team.name), ctx.colors.primary)
	-- cabinet right of the doorway: black back panel, three marble shelves, gold cups, a lit top
	local cx, panelZ = 11.5, HQ_FRONT - 1.6
	local shelfZ = panelZ - 1.1
	box(ctx, m, Vector3.new(12, 8.4, 0.6), cx, LF + 4.2, panelZ, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetBack" })
	for shelf = 0, 2 do
		local sy = LF + 1 + shelf * 2.3
		box(ctx, m, Vector3.new(12, 0.2, 1.6), cx, sy, shelfZ, { Color = Palette.White, Material = Enum.Material.Marble, Name = "Shelf" })
		for k = 0, 3 do
			local ux = cx - 4.5 + k * 3
			disc(ctx, m, 0.3, 0.9, ux, sy + 0.25, shelfZ, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupBase" })
			box(ctx, m, Vector3.new(0.25, 0.5, 0.25), ux, sy + 0.65, shelfZ, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupStem" })
			Geometry.ball(m, 1.0, ctx.CF(ux, sy + 1.25, shelfZ), { Color = GOLD, Material = Enum.Material.Foil, Name = "Cup" })
		end
	end
	local topY = LF + 8.3
	box(ctx, m, Vector3.new(12, 0.2, 1.6), cx, topY, shelfZ, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetTop" })
	local glow = box(ctx, m, Vector3.new(11, 0.2, 0.3), cx, topY - 0.2, shelfZ - 0.5, { Color = Color3.fromRGB(255, 244, 220), Material = Enum.Material.Neon, Name = "CabinetLight" })
	local pl = Instance.new("PointLight")
	pl.Range = 12
	pl.Brightness = 1.5
	pl.Color = Color3.fromRGB(255, 230, 190)
	pl.Parent = glow
	-- reception desk left of the doorway
	box(ctx, m, Vector3.new(8, 3, 2), -11, LF + 1.5, zc + 1, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Desk" })
	box(ctx, m, Vector3.new(8.4, 0.3, 2.4), -11, LF + 3.15, zc + 1, { Color = Palette.White, Material = Enum.Material.Marble, Name = "DeskTop" })
end

-- ─────────────────────────────── right-hand annexes ───────────────────────────────
local function simRoom(ctx: Ctx, m: Model)
	local x, z = 88, -210
	box(ctx, m, Vector3.new(28, 0.6, 22), x, 0.3, z, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "SimFloor" })
	box(ctx, m, Vector3.new(28, 8.95, 22), x, 5.125, z, {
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
	-- blades staggered 0.06 apart (0.05 clear of the fan face) so their faces never share a plane
	for k = 0, 5 do
		Geometry.part(m, Vector3.new(0.3, 7.5, 1.6), ctx.CF(x0 + 37.5 + k * 0.06, 10, z) * CFrame.Angles(math.rad(k * 60), 0, 0) * CFrame.new(0, 3.9, 0), {
			Color = Palette.Steel,
			Material = Enum.Material.Metal,
			Name = "FanBlade",
		})
	end
	Geometry.cylinder(m, 0.9, 2.2, ctx.CF(x0 + 37.6, 10, z), { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "FanHub" })
	local sign = box(ctx, m, Vector3.new(26, 3, 0.4), x0 - 12, 19.6, z, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "TunnelSign" })
	bothLabels(sign, "AERO LAB", ctx.colors.primary)
	for _, dx in { -10, 10 } do
		box(ctx, m, Vector3.new(0.5, 2.4, 0.5), x0 - 12 + dx, 17.3, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "SignPost" })
	end
end

local function museum(ctx: Ctx, m: Model)
	local x0, z = 258, -205
	box(ctx, m, Vector3.new(72, 1, 40), x0, 0.5, z, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "MuseumFloor" })
	box(ctx, m, Vector3.new(72, 11.9, 40), x0, 7, z, { -- 1.05..12.95: clear of the floor, posts and plinths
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
	-- ground floor: four strips round the outside of the hall walls, just under the fascia
	local gy = GROUND_H - 3.6
	for _, sz in { -1, 1 } do
		box(ctx, m, Vector3.new(HQ_W + 1.4, 0.35, 0.7), 0, gy, HQ_ZC + sz * (HQ_DEPTH / 2 + 0.35), glow)
	end
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.7, 0.35, HQ_DEPTH), sx * (HQ_W / 2 + 0.35), gy, HQ_ZC, glow)
	end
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
	disc(ctx, m, 0.25, 20, x, padTop + 0.175, z, { Color = asphalt, Material = Enum.Material.Concrete, Name = "RingInner" })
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

-- A layer every plot has, rebuilt only when the stage changes.
local function always(name: string, build: (Ctx, Model) -> ()): Builder.Layer
	return { name = name, signature = stageSig, build = build }
end

Builder.register({
	{
		name = "HQ",
		signature = function(ctx)
			return stageSig(ctx) .. Builder.flags(ctx.owned, { "f_glass", "f_lobby" })
		end,
		build = hq,
	},
	always("TeamOffice", teamOffice),
	addon("f_chair", "PitChairs", pitWallChairs),
	addon("f_lamp", "WorkLamp", workLamp),
	addon("f_tools", "Tools", toolsAndTyres, true),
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
