--!strict
-- Small UI construction kit: consistent F1-broadcast styling (dark carbon panels,
-- Titillium Web type, accent stripes) and tactile button feedback.

local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")

local Kit = {}

local FAMILY = "rbxasset://fonts/families/TitilliumWeb.json"
local BUILDER = "rbxasset://fonts/families/BuilderSans.json"

Kit.Fonts = {
	Black = Font.new(FAMILY, Enum.FontWeight.Heavy, Enum.FontStyle.Normal),
	BlackItalic = Font.new(FAMILY, Enum.FontWeight.Bold, Enum.FontStyle.Italic),
	Bold = Font.new(FAMILY, Enum.FontWeight.Bold, Enum.FontStyle.Normal),
	SemiBold = Font.new(FAMILY, Enum.FontWeight.SemiBold, Enum.FontStyle.Normal),
	Regular = Font.new(FAMILY, Enum.FontWeight.Regular, Enum.FontStyle.Normal),
	Number = Font.new(BUILDER, Enum.FontWeight.ExtraBold, Enum.FontStyle.Normal),
	NumberMedium = Font.new(BUILDER, Enum.FontWeight.Bold, Enum.FontStyle.Normal),
}

Kit.Colors = {
	Carbon = Color3.fromRGB(16, 17, 24),
	Panel = Color3.fromRGB(24, 25, 34),
	PanelLight = Color3.fromRGB(36, 38, 50),
	Line = Color3.fromRGB(62, 64, 80),
	Text = Color3.fromRGB(245, 246, 250),
	SubText = Color3.fromRGB(160, 164, 182),
	Red = Color3.fromRGB(232, 20, 20),
	Green = Color3.fromRGB(38, 214, 98),
	Purple = Color3.fromRGB(176, 72, 255),
	Yellow = Color3.fromRGB(255, 205, 40),
	Cash = Color3.fromRGB(92, 235, 120),
	Gold = Color3.fromRGB(255, 196, 46),
	Robux = Color3.fromRGB(0, 176, 111),
	Disabled = Color3.fromRGB(70, 72, 86),
}

Kit.accent = Color3.fromRGB(232, 20, 20) -- replaced with the player's team colour after claiming

local quick = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local springy = TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

function Kit.tween(inst: Instance, info: TweenInfo, props: { [string]: any }): Tween
	local t = TweenService:Create(inst, info, props)
	t:Play()
	return t
end

function Kit.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 10)
	c.Parent = parent
	return c
end

function Kit.stroke(parent: Instance, color: Color3?, thickness: number?, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color or Kit.Colors.Line
	s.Thickness = thickness or 1.5
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

function Kit.padding(parent: Instance, px: number, py: number?): UIPadding
	local p = Instance.new("UIPadding")
	p.PaddingLeft = UDim.new(0, px)
	p.PaddingRight = UDim.new(0, px)
	p.PaddingTop = UDim.new(0, py or px)
	p.PaddingBottom = UDim.new(0, py or px)
	p.Parent = parent
	return p
end

function Kit.gradient(parent: Instance, top: Color3, bottom: Color3, rotation: number?): UIGradient
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(top, bottom)
	g.Rotation = rotation or 90
	g.Parent = parent
	return g
end

function Kit.list(parent: Instance, padding: number?, horizontal: boolean?, align: Enum.HorizontalAlignment?): UIListLayout
	local l = Instance.new("UIListLayout")
	l.Padding = UDim.new(0, padding or 8)
	l.FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.HorizontalAlignment = align or Enum.HorizontalAlignment.Left
	l.Parent = parent
	return l
end

export type FrameProps = {
	Name: string?,
	Size: UDim2?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	Color: Color3?,
	Transparency: number?,
	Radius: number?,
	Stroke: boolean?,
	Parent: Instance?,
	LayoutOrder: number?,
	ZIndex: number?,
}

function Kit.frame(props: FrameProps): Frame
	local f = Instance.new("Frame")
	f.Name = props.Name or "Frame"
	f.Size = props.Size or UDim2.fromScale(1, 1)
	f.Position = props.Position or UDim2.new()
	f.AnchorPoint = props.AnchorPoint or Vector2.zero
	f.BackgroundColor3 = props.Color or Kit.Colors.Panel
	f.BackgroundTransparency = props.Transparency or 0
	f.BorderSizePixel = 0
	f.LayoutOrder = props.LayoutOrder or 0
	f.ZIndex = props.ZIndex or 1
	if props.Radius ~= 0 then
		Kit.corner(f, props.Radius)
	end
	if props.Stroke then
		Kit.stroke(f)
	end
	f.Parent = props.Parent
	return f
end

-- Carbon panel with a slim accent stripe on the left edge (broadcast-graphics look).
function Kit.panel(props: FrameProps & { Accent: Color3? }): Frame
	local f = Kit.frame(props)
	f.BackgroundColor3 = props.Color or Kit.Colors.Carbon
	f.BackgroundTransparency = props.Transparency or 0.08
	Kit.gradient(f, Color3.new(1, 1, 1), Color3.fromRGB(190, 190, 200), 90)
	Kit.stroke(f, Color3.fromRGB(255, 255, 255), 1, 0.88)
	local stripe = Instance.new("Frame")
	stripe.Name = "AccentStripe"
	stripe.Size = UDim2.new(0, 4, 1, -16)
	stripe.Position = UDim2.fromOffset(0, 8)
	stripe.BackgroundColor3 = props.Accent or Kit.accent
	stripe.BorderSizePixel = 0
	stripe.ZIndex = f.ZIndex + 1
	Kit.corner(stripe, 2)
	stripe.Parent = f
	return f
end

export type TextProps = {
	Name: string?,
	Text: string?,
	Size: UDim2?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	Font: Font?,
	TextSize: number?,
	Color: Color3?,
	XAlign: Enum.TextXAlignment?,
	YAlign: Enum.TextYAlignment?,
	Scaled: boolean?,
	Parent: Instance?,
	LayoutOrder: number?,
	ZIndex: number?,
	RichText: boolean?,
	Wrapped: boolean?,
	AutoX: boolean?,
}

function Kit.text(props: TextProps): TextLabel
	local t = Instance.new("TextLabel")
	t.Name = props.Name or "Label"
	t.Text = props.Text or ""
	t.Size = props.Size or UDim2.new(1, 0, 0, 24)
	t.Position = props.Position or UDim2.new()
	t.AnchorPoint = props.AnchorPoint or Vector2.zero
	t.FontFace = props.Font or Kit.Fonts.Bold
	t.TextSize = props.TextSize or 18
	t.TextColor3 = props.Color or Kit.Colors.Text
	t.TextXAlignment = props.XAlign or Enum.TextXAlignment.Left
	t.TextYAlignment = props.YAlign or Enum.TextYAlignment.Center
	t.TextScaled = props.Scaled or false
	t.TextWrapped = props.Wrapped or false
	t.RichText = props.RichText or false
	t.BackgroundTransparency = 1
	t.LayoutOrder = props.LayoutOrder or 0
	t.ZIndex = props.ZIndex or 2
	if props.AutoX then
		t.AutomaticSize = Enum.AutomaticSize.X
	end
	t.Parent = props.Parent
	return t
end

local clickSound: Sound? = nil
local function playClick()
	if not clickSound then
		local s = Instance.new("Sound")
		s.SoundId = "rbxasset://sounds/volume_slider.ogg"
		s.Volume = 0.5
		s.Parent = SoundService
		clickSound = s
	end
	SoundService:PlayLocalSound(clickSound :: Sound)
end
Kit.playClick = playClick

export type ButtonProps = TextProps & { -- TextProps.Color is the button fill here
	TextColor: Color3?,
	Radius: number?,
	OnClick: (() -> ())?,
	Icon: string?, -- short glyph shown left of the text
}

-- Tactile button: squashes on press, brightens on hover, plays a soft click.
function Kit.button(props: ButtonProps): TextButton
	local b = Instance.new("TextButton")
	b.Name = props.Name or "Button"
	b.Text = props.Text or ""
	b.Size = props.Size or UDim2.fromOffset(160, 44)
	b.Position = props.Position or UDim2.new()
	b.AnchorPoint = props.AnchorPoint or Vector2.zero
	b.FontFace = props.Font or Kit.Fonts.Black
	b.TextSize = props.TextSize or 20
	b.TextColor3 = props.TextColor or Kit.Colors.Text
	b.BackgroundColor3 = props.Color or Kit.accent
	b.AutoButtonColor = false
	b.BorderSizePixel = 0
	b.LayoutOrder = props.LayoutOrder or 0
	b.ZIndex = props.ZIndex or 2
	b.TextScaled = props.Scaled or false
	Kit.corner(b, props.Radius or 10)
	local g = Kit.gradient(b, Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 205), 90)
	local stroke = Kit.stroke(b, Color3.new(0, 0, 0), 2, 0.55)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	local textStroke = Instance.new("UIStroke")
	textStroke.Thickness = 1.5
	textStroke.Transparency = 0.6
	textStroke.Parent = b
	local scale = Instance.new("UIScale")
	scale.Parent = b
	local base = b.BackgroundColor3
	b.MouseEnter:Connect(function()
		Kit.tween(scale, quick, { Scale = 1.04 })
		g.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(225, 225, 230))
	end)
	b.MouseLeave:Connect(function()
		Kit.tween(scale, quick, { Scale = 1 })
		g.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 205))
	end)
	b.MouseButton1Down:Connect(function()
		Kit.tween(scale, quick, { Scale = 0.94 })
	end)
	b.MouseButton1Up:Connect(function()
		Kit.tween(scale, springy, { Scale = 1 })
	end)
	b.Activated:Connect(function()
		playClick()
		if props.OnClick then
			props.OnClick()
		end
	end)
	b:SetAttribute("BaseColor", base)
	b.Parent = props.Parent
	return b
end

function Kit.setButtonEnabled(b: TextButton, enabled: boolean)
	local base = b:GetAttribute("BaseColor") :: Color3?
	b.BackgroundColor3 = if enabled then (base or Kit.accent) else Kit.Colors.Disabled
	b.TextTransparency = if enabled then 0 else 0.35
	b.Active = enabled
end

-- Pop-in animation for windows.
function Kit.popIn(gui: GuiObject)
	local scale = gui:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = gui
	scale.Scale = 0.85
	gui.Visible = true
	Kit.tween(scale, springy, { Scale = 1 })
end

function Kit.popOut(gui: GuiObject)
	local scale = gui:FindFirstChildOfClass("UIScale") or Instance.new("UIScale")
	scale.Parent = gui
	local t = Kit.tween(scale, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Scale = 0.85 })
	t.Completed:Once(function()
		gui.Visible = false
		scale.Scale = 1
	end)
end

-- Count a TextLabel's number up smoothly (for cash).
function Kit.countTo(label: TextLabel, from: number, to: number, duration: number, formatter: (number) -> string)
	local value = Instance.new("NumberValue")
	value.Value = from
	value.Changed:Connect(function(v)
		label.Text = formatter(v)
	end)
	local t = Kit.tween(value, TweenInfo.new(duration, Enum.EasingStyle.Quart, Enum.EasingDirection.Out), { Value = to })
	t.Completed:Once(function()
		label.Text = formatter(to)
		value:Destroy()
	end)
end

return Kit
