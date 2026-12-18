--!strict
--!native
-- The roads builder's fixtures (split out of Island/Roads, which requires it, as do its other
-- parts in this folder): beams and columns, Atomic models, neon and the night lights, lamps, and
-- the sign boards (SurfaceGui text and arrows, direction signs, place signs).
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local IslandShape = require(Shared.Island.IslandShape)
local Breakable = require(script.Parent.Parent.Parent.Build.Breakable)
local Style = require(script.Parent.Style)
local V = Style.V
local UP = Style.UP
local SIGN_PPS = Style.SIGN_PPS
local FONT = Style.FONT
local WHITE = Style.WHITE
local LAMP_POST = Style.LAMP_POST
local LAMP_ARM = Style.LAMP_ARM
local LAMP_HEAD = Style.LAMP_HEAD
local SIGN_POST = Style.SIGN_POST
local SIGN_GREEN = Style.SIGN_GREEN
local SIGN_BROWN = Style.SIGN_BROWN
local LAMP_LIGHT = Style.LAMP_LIGHT
type Props = Geometry.PartProps

local Fixtures = {}

-- A box from a to b (centre line), w wide, h tall, extended extA / extB past the ends.
local function beam(m: Instance, a: Vector3, b: Vector3, w: number, h: number, extA: number, extB: number, props: Props): Part?
	local d = b - a
	local len = d.Magnitude
	if len < 0.05 then
		return nil
	end
	local u = d / len
	local a2, b2 = a - u * extA, b + u * extB
	local mid = (a2 + b2) / 2
	return Geometry.part(m, V(w, h, len + extA + extB), CFrame.lookAt(mid, b2), props)
end

-- A vertical box w (along x) by d (along the heading t) from y0 to y1, centred on (x, z).
local function column(m: Instance, x: number, z: number, tx: number, tz: number, y0: number, y1: number, w: number, d: number, props: Props): Part?
	if y1 - y0 < 0.05 then
		return nil
	end
	local c = V(x, (y0 + y1) / 2, z)
	-- local X across (the lateral +1, (-tz, tx): heading x Up), Z along -t: right-handed with Y up
	return Geometry.part(m, V(w, y1 - y0, d), CFrame.fromMatrix(c, V(-tz, 0, tx), UP, V(-tx, 0, -tz)), props)
end

local function model(parent: Instance, name: string, atomic: boolean): Model
	local mdl = Instance.new("Model")
	mdl.Name = name
	if atomic then
		mdl.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	end
	mdl.Parent = parent
	return mdl
end

local function neon(p: BasePart)
	CollectionService:AddTag(p, "NightNeon")
end

local function nightLight(parent: Instance, range: number, brightness: number)
	local l = Instance.new("PointLight")
	l.Name = "NightLight"
	l.Range = range
	l.Brightness = brightness
	l.Color = LAMP_LIGHT
	l.Shadows = false
	l.Parent = parent
	CollectionService:AddTag(l, "NightLight")
end

-- A street lamp standing on `base` (its foot sunk 0.6), the arm reaching `dir` (flat unit vector).
-- Breakable (Config/Breakables): a car snaps it at the base and it topples.
local function lamp(parent: Instance, base: Vector3, height: number, dir: Vector3, withLight: boolean)
	local top = base.Y + height
	local m = Breakable.new(parent, "Lamp", CFrame.lookAt(base, base + dir))
	Breakable.pole(Geometry.part(m, V(0.7, height + 0.6, 0.7), CFrame.new(V(base.X, base.Y + (height - 0.6) / 2, base.Z)), LAMP_POST))
	local armLen = 3.4
	local a0 = V(base.X, top - 0.5, base.Z)
	local a1 = a0 + dir * armLen
	beam(m, a0, a1, 0.4, 0.4, 0, 0, LAMP_ARM)
	local headC = a1 - dir * 0.9 - V(0, 0.43, 0)
	local head = Geometry.part(m, V(1.1, 0.5, 2.0), CFrame.lookAt(headC, headC + dir), LAMP_HEAD)
	neon(head)
	if withLight then
		nightLight(head, 52, 1.6)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Signs (SurfaceGui, FredokaOne, white on dark green or brown, arrows from rotated Frames)
-- ---------------------------------------------------------------------------------------------
local function surface(board: BasePart): SurfaceGui
	local g = Instance.new("SurfaceGui")
	g.Name = "Sign"
	g.Face = Enum.NormalId.Front
	g.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	g.PixelsPerStud = SIGN_PPS
	g.LightInfluence = 0.3
	g.MaxDistance = 700
	g.Parent = board
	return g
end

local function text(g: Instance, s: string, x: number, y: number, w: number, h: number, size: number, align: Enum.TextXAlignment)
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.FontFace = FONT
	t.Text = s
	t.TextColor3 = WHITE
	t.TextSize = size
	-- a long name shrinks to fit its board instead of running off the edge (Studio review
	-- 2026-12-18: "Emberline East Plaza" was cut to "Plaz" on the Lava Track sign)
	t.TextScaled = true
	local fit = Instance.new("UITextSizeConstraint")
	fit.MaxTextSize = size
	fit.MinTextSize = math.min(size, 18)
	fit.Parent = t
	t.TextStrokeTransparency = 0.7
	t.TextXAlignment = align
	t.TextYAlignment = Enum.TextYAlignment.Center
	t.Position = UDim2.fromScale(x, y)
	t.Size = UDim2.fromScale(w, h)
	t.Parent = g
end

local function bar(parent: Instance, cx: number, cy: number, w: number, h: number, rot: number)
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	f.BackgroundColor3 = WHITE
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset(cx, cy)
	f.Size = UDim2.fromOffset(w, h)
	f.Rotation = rot
	f.Parent = parent
end

-- An arrow `size` px square centred at (x, y) px on the canvas, pointing up rotated by `rot` degrees
-- (0 ahead, -90 left, 90 right).
local function arrow(g: Instance, x: number, y: number, size: number, rot: number)
	local box = Instance.new("Frame")
	box.BackgroundTransparency = 1
	box.AnchorPoint = Vector2.new(0.5, 0.5)
	box.Position = UDim2.fromOffset(x, y)
	box.Size = UDim2.fromOffset(size, size)
	box.Rotation = rot
	box.Parent = g
	local w = math.max(6, math.floor(size * 0.16))
	bar(box, size / 2, size * 0.58, w, math.floor(size * 0.78), 0)
	local head = math.floor(size * 0.5)
	bar(box, size / 2 - head * 0.33, size * 0.27, w, head, -45)
	bar(box, size / 2 + head * 0.33, size * 0.27, w, head, 45)
end

export type SignLine = { text: string, arrow: number? }

-- A sign board w x h studs at `centre`, its face toward `facing` (flat unit vector), on two posts
-- down to the ground. Returns the board.
local function signBoard(m: Instance, centre: Vector3, facing: Vector3, w: number, h: number, props: Props): Part
	local board = Geometry.part(m, V(w, h, 0.4), CFrame.lookAt(centre, centre + facing), props)
	local right = facing:Cross(UP)
	for _, k in { -1, 1 } do
		local px, pz = centre.X + right.X * k * (w / 2 - 2), centre.Z + right.Z * k * (w / 2 - 2)
		local bx, bz = px - facing.X * 0.45, pz - facing.Z * 0.45
		local g = math.min(IslandShape.height(bx, bz), IslandShape.height(bx + 0.3, bz + 0.3), IslandShape.height(bx - 0.3, bz - 0.3))
		local y0 = g - 1.5
		local y1 = centre.Y + h / 2 - 0.5
		if y1 - y0 > 0.1 then
			Geometry.part(m, V(0.5, y1 - y0, 0.5), CFrame.lookAt(V(bx, (y0 + y1) / 2, bz), V(bx + facing.X, (y0 + y1) / 2, bz + facing.Z)), SIGN_POST)
		end
	end
	return board
end

-- direction sign: rows of {text, arrow}
local function directionSign(m: Instance, centre: Vector3, facing: Vector3, lines: { SignLine })
	local W, H = 22, 3.2 * #lines + 1.4
	local board = signBoard(m, centre, facing, W, H, SIGN_GREEN)
	local g = surface(board)
	local px, rowH = W * SIGN_PPS, 3.2 * SIGN_PPS
	local top = 0.7 * SIGN_PPS
	for i, line in lines do
		local cy = top + rowH * (i - 0.5)
		if line.arrow ~= nil then
			arrow(g, 1.9 * SIGN_PPS, cy, math.floor(2.4 * SIGN_PPS), line.arrow :: number)
		end
		text(g, line.text, 3.8 / W, (cy - rowH / 2) / (H * SIGN_PPS), (W - 4.6) / W, rowH / (H * SIGN_PPS), 46, Enum.TextXAlignment.Left)
	end
	local _ = px
end

-- place sign: a title and an optional subtitle on brown
local function placeSign(m: Instance, centre: Vector3, facing: Vector3, w: number, title: string, subtitle: string?, kicker: string?)
	local rows = 1 + (if subtitle then 0.55 else 0) + (if kicker then 0.5 else 0)
	local H = 3.6 * rows + 1.2
	local board = signBoard(m, centre, facing, w, H, SIGN_BROWN)
	local g = surface(board)
	local y = 0.6 / H
	if kicker then
		text(g, kicker, 0.04, y, 0.92, 1.8 / H, 34, Enum.TextXAlignment.Center)
		y += 1.8 / H
	end
	text(g, title, 0.04, y, 0.92, 3.6 / H, if w >= 30 then 90 else 60, Enum.TextXAlignment.Center)
	y += 3.6 / H
	if subtitle then
		text(g, subtitle, 0.04, y, 0.92, 2.0 / H, 40, Enum.TextXAlignment.Center)
	end
end

Fixtures.beam = beam
Fixtures.column = column
Fixtures.model = model
Fixtures.neon = neon
Fixtures.lamp = lamp
Fixtures.surface = surface
Fixtures.text = text
Fixtures.directionSign = directionSign
Fixtures.placeSign = placeSign

return Fixtures
