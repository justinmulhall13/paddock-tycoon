--!strict
-- Shared set dressing: text labels, fictional sponsors, sponsor boards and simple people.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)

local Decor = {}

Decor.FONT = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
Decor.MARKER = Font.new("rbxasset://fonts/families/PermanentMarker.json")

-- Fictional sponsors: name, background, text colour.
Decor.SPONSORS = {
	{ "VOLTRIX", Color3.fromRGB(20, 20, 24), Color3.fromRGB(255, 214, 0) },
	{ "NOVAFUEL", Color3.fromRGB(0, 92, 170), Color3.fromRGB(255, 255, 255) },
	{ "HALCYRA TYRES", Color3.fromRGB(240, 240, 236), Color3.fromRGB(200, 20, 30) },
	{ "ZEPHYRA AIR", Color3.fromRGB(10, 120, 120), Color3.fromRGB(255, 255, 255) },
	{ "KORVEX", Color3.fromRGB(200, 20, 30), Color3.fromRGB(255, 255, 255) },
	{ "LUMENTA", Color3.fromRGB(30, 30, 40), Color3.fromRGB(0, 220, 255) },
	{ "BRAKEWELL", Color3.fromRGB(255, 140, 0), Color3.fromRGB(20, 20, 24) },
	{ "STRATOVA", Color3.fromRGB(90, 40, 160), Color3.fromRGB(255, 255, 255) },
	{ "TORQUA OIL", Color3.fromRGB(20, 90, 40), Color3.fromRGB(240, 220, 120) },
	{ "PIXELWAVE", Color3.fromRGB(240, 240, 236), Color3.fromRGB(30, 30, 40) },
}

export type Sponsor = { any }

local SHIRTS = {
	Color3.fromRGB(232, 232, 232),
	Color3.fromRGB(34, 34, 38),
	Color3.fromRGB(200, 44, 44),
	Color3.fromRGB(44, 96, 200),
	Color3.fromRGB(240, 196, 44),
	Color3.fromRGB(60, 156, 84),
}
local SKIN = {
	Color3.fromRGB(255, 220, 190),
	Color3.fromRGB(234, 184, 146),
	Color3.fromRGB(198, 134, 96),
	Color3.fromRGB(141, 85, 54),
	Color3.fromRGB(92, 58, 40),
}

-- Text on one face of a part. `repeats` tiles the text horizontally; `glow` makes it ignore
-- lighting (LED screens). `bg` paints a background frame (needed when glowing).
function Decor.label(
	part: BasePart,
	face: Enum.NormalId,
	text: string,
	color: Color3,
	opts: { pps: number?, repeats: number?, glow: boolean?, bg: Color3?, font: Font?, name: string? }?
): SurfaceGui
	local o = opts or {}
	local gui = Instance.new("SurfaceGui")
	gui.Name = o.name or "Label"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = o.pps or 20
	gui.LightInfluence = if o.glow then 0 else 0.6
	if o.glow then
		gui.Brightness = 1.6
	end
	local holder: GuiObject
	if o.bg then
		local f = Instance.new("Frame")
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundColor3 = o.bg
		f.BorderSizePixel = 0
		f.Parent = gui
		holder = f
	else
		local f = Instance.new("Frame")
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundTransparency = 1
		f.Parent = gui
		holder = f
	end
	local n = o.repeats or 1
	if n > 1 then
		local list = Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Horizontal
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Center
		list.Parent = holder
	end
	for _ = 1, n do
		local t = Instance.new("TextLabel")
		t.Name = "Text"
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(1 / n, 0.84)
		t.Position = UDim2.fromScale(0, 0.08)
		t.FontFace = o.font or Decor.FONT
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.Parent = holder
	end
	gui.Parent = part
	return gui
end

function Decor.sponsor(i: number): Sponsor
	return Decor.SPONSORS[(i - 1) % #Decor.SPONSORS + 1]
end

-- A free-standing sponsor board centred at `cf` (Front face = -Z of cf shows the logo).
function Decor.board(parent: Instance, cf: CFrame, w: number, h: number, sp: Sponsor, led: boolean, both: boolean?): Part
	local body = Geometry.part(parent, Vector3.new(w, h, 0.3), cf, {
		Color = sp[2], -- the sponsor colour still reads when the GUI is culled at distance
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = if led then "LEDBoard" else "Board",
	})
	local opts = { pps = 16, glow = led, bg = if led then sp[2] else nil }
	Decor.label(body, Enum.NormalId.Front, sp[1], sp[3], opts)
	if both then
		Decor.label(body, Enum.NormalId.Back, sp[1], sp[3], opts)
	end
	return body
end

-- Seated spectator; `cf` is on the seat surface, facing -Z.
function Decor.fan(parent: Instance, cf: CFrame, rng: Random, teamColor: Color3)
	local shirt = if rng:NextNumber() < 0.45 then teamColor else SHIRTS[rng:NextInteger(1, #SHIRTS)]
	local skin = SKIN[rng:NextInteger(1, #SKIN)]
	Geometry.part(parent, Vector3.new(1.3, 1.5, 0.8), cf * CFrame.new(0, 0.75, 0), {
		Color = shirt,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Fan",
	})
	Geometry.ball(parent, 1.0, cf * CFrame.new(0, 2.0, 0), {
		Color = skin,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "FanHead",
	})
end

-- Standing person; `cf` is at the feet, facing -Z. `head` defaults to a random skin tone.
function Decor.person(parent: Instance, cf: CFrame, suit: Color3, rng: Random, head: Color3?)
	local legs = suit:Lerp(Color3.new(0, 0, 0), 0.35)
	local props = { Material = Enum.Material.SmoothPlastic, CanCollide = false, CastShadow = false }
	local function p(size: Vector3, off: CFrame, color: Color3, name: string)
		Geometry.part(parent, size, cf * off, { Color = color, Material = props.Material, CanCollide = false, CastShadow = false, Name = name })
	end
	p(Vector3.new(1.2, 2, 0.8), CFrame.new(0, 1, 0), legs, "Legs")
	p(Vector3.new(1.6, 1.8, 0.9), CFrame.new(0, 2.9, 0), suit, "Torso")
	p(Vector3.new(0.5, 1.7, 0.6), CFrame.new(-1.05, 2.95, 0), suit, "Arm")
	p(Vector3.new(0.5, 1.7, 0.6), CFrame.new(1.05, 2.95, 0), suit, "Arm")
	Geometry.ball(parent, 1.1, cf * CFrame.new(0, 4.35, 0), {
		Color = head or SKIN[rng:NextInteger(1, #SKIN)],
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Head",
	})
end

return Decor
