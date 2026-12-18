--!strict
-- Kit: the shared UI kit. Every screen builds from it so the game reads as one Roblox game.
--
-- STYLE (the popular Roblox simulator / tycoon look: chunky, bright, few words), with F1 racing
-- trim on top (2026-12-02, the owner: "more of a racing vibe ... still the same roblox vibe but
-- more F1 tech"). Not a broadcast graphic: no dark carbon panels, thin fonts, tiny caps labels,
-- translucent strokes or blur (rejected 2026-11-15 as "AIed").
--  * Shapes: rounded corners (buttons 12, windows 14), saturated fills with a gentle top-lighter
--    gradient and a darker 3D lip along the bottom, a SOLID near-black outline (Colors.Outline,
--    3 px Border stroke; 2 px on pieces under 30 px). Windows: blue body and the PIT HEADER: a
--    PanelDark base, the accent plate (gloss, title) raked off at 20 degrees with a 3 px outline,
--    a yellow and a white speed slash, a Carbon-and-twill end-cap holding a chequered flag and
--    the red X; under it outline, red/white kerb, outline (the body starts 13 px lower: 72 px
--    under a 56 px header, Kit.windowBodyTop). Pit = false keeps the plain accent strip.
--  * Racing vocabulary (accents, never whole panels): raked plates and slashes (Kit.RAKE "/"),
--    kerbs, chequers, team livery slashes, ">>>" chevrons, position plates (gold, silver,
--    bronze, white), toy-bulb start lamps. Carbon (+ Twill lines) only as an end-cap or a small
--    well. Colour meaning: Purple = race best or record, Green = personal best or faster,
--    Yellow = slower and your own row. No tyre-compound colours (the game has no compounds).
--    Liveries come only from Config/Teams; no real brands, logos or marks.
--  * Slants: rotated Frames inside an unrotated ClipsDescendants Frame (Kit.rakeClip), clear of
--    rounded corners; cutters paint over a FLAT face only (Kit.flatLip), never a bevel. Floating
--    HUD pieces stay rounded rectangles with the rakes inside. Built once, never per frame.
--  * Fonts: Fonts.Title (FredokaOne) for titles, buttons, numbers and prices; Fonts.Body
--    (BuilderSans Bold) for short body copy. The legacy keys (Black, Bold, SemiBold, Number...)
--    map onto these, so older call sites take the new look too.
--  * Crisp text: integer TextSize, never under MIN_TEXT (14). Light text at >= 18 px gets a SOLID
--    dark text stroke (Kit.textStroke; automatic on buttons); under 18 px, and on dark text, no
--    stroke. Never a semi-transparent stroke, no TextScaled (a Scaled prop fits a whole TextSize
--    to the box instead, Kit.fitText), no CanvasGroup or rotation on text, ever, whole-pixel
--    positions (Kit.crisp; even sizes when AnchorPoint is 0.5).
--  * Light fills (white, silver, pastel) take dark ink (Colors.Ink) and no stroke: Kit.inkOn.
--    Window titles are the exception: white FredokaOne with the solid stroke on every plate colour.
--  * Robux: Colors.Robux fill, glyph Kit.ROBUX (U+E002, drawn in BuilderSans), price digits in
--    FredokaOne. On the race screens, where green is the free action (ENTER RACE, READY), Robux
--    buttons take the neutral blue instead (RaceHud Paint.ROBUX_BUTTON). Robux buttons and pills sit still (no pulse, shine or bounce: the default is
--    "none") and may wear a still ribbon (Kit.ribbon with Attention = "none"). No chevrons,
--    slashes, kerbs or rakes on a Robux surface: the racing pieces refuse one (a warning).
--
-- API (props tables are typed below)
--  Fonts.*, Colors.*, accent (team colour), MIN_TEXT, ROBUX, RAKE, KERB_H, KERB_PITCH, KERB_BAR
--  tween corner stroke textStroke padding gradient bevel list frame text playClick inkOn isLight
--  flatLip(gui, lip?) -> UIGradient: flat face + hard lip (replaces a bevel; cutters need it)
--  fitText(label, maxSize?): whole TextSize fitted to the box, kept up to date (TextService)
--  button(ButtonProps) -> TextButton       setButtonEnabled(b, on)
--  robuxText(price) -> "<glyph> 1,234" for BuilderSans text; robuxRich(price) -> RichText string
--  robuxButton(ButtonProps & {Price}) -> TextButton; setRobuxPrice(b, price)
--  robuxPill(parent, price, RobuxPillProps?) -> RobuxPill {root, glyph, price, setPrice}
--  ribbon(parent, text, color?, RibbonProps?) -> Frame ("BEST VALUE" corner badge)
--  iconButton(IconButtonProps) -> IconButton {button, holder, icon, label, badge, setBadge}
--    LabelTag puts the caption in a small dark tag across the bottom edge (compact HUD buttons)
--  attention(gui, "bounce"|"wiggle"|"shine"|"pulse", opts?) -> stop(); stopAttention(gui, kind?)
--    One shared Heartbeat driver; frozen while hidden, released when the gui is destroyed.
--  Racing pieces:
--  rakeClip(parent, pos, size, z?) -> Frame; slash(clip, x, width, color, SlashProps?) -> Frame
--  kerb(parent, y, h?, width?, KerbProps?) -> Frame; kerbTape(parent, x, y, w, KerbTapeProps?)
--  chequer(parent, cols, rows, size, ChequerProps?) -> Frame
--  teamColors(team) -> primary, secondary, accent; teamMark(team) -> chevron colour on white
--  livery(card, team, LiveryProps?) -> Frame; chevrons(parent, x, y, n?, color?, size?, props?)
--  rakedPlate(panel, color, width, RakedPlateProps?) -> RakedPlate {root, plate, face, cap,
--    chequer, slashes, setColor, setPanelColor, setWidth, setCapWidth}
--  positionColor(pos); positionPlate(row, pos, props?) -> {root, label, setPosition}
--  pill(parent, text, fill, PillProps?) -> Pill {root, label, setText, setColor}
--  lamp(parent, d, on?, LampProps?) -> Lamp {root, glint, setOn}
--  startLamps(parent, n?, StartLampsProps?) -> {root, lamps, setLit}; lampsFor(secondsLeft, n?)
--  panel(PanelProps) -> Frame (Title set: pit header + title + close X + "Body" frame)
--  window(PanelProps) -> Window {root, header, title, close, body, bodyTop, mid, rake, kerb}
--  windowBodyTop(headerHeight?, pit?, kerb?) -> px from a window's top to its body
--  crisp(gui, deep?) -> gui; safeScale(scale, smallestText) -> number (UIScale floor)
--  hudScale(viewport) -> 1 | 2 | ... whole-number UIScale for the play HUD (2 from 2000 px tall)
--  popIn(gui) popOut(gui) countTo(label, from, to, seconds, formatter)

local TweenService = game:GetService("TweenService")
local SoundService = game:GetService("SoundService")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")

local Kit = {}

local BUILDER = "rbxasset://fonts/families/BuilderSans.json"
local FREDOKA = Font.fromEnum(Enum.Font.FredokaOne)
local BODY = Font.new(BUILDER, Enum.FontWeight.Bold, Enum.FontStyle.Normal)
local BODY_HEAVY = Font.new(BUILDER, Enum.FontWeight.ExtraBold, Enum.FontStyle.Normal)
local BODY_MEDIUM = Font.new(BUILDER, Enum.FontWeight.Medium, Enum.FontStyle.Normal)

Kit.Fonts = {
	Title = FREDOKA, -- titles, buttons, numbers, prices
	Button = FREDOKA,
	Body = BODY, -- short body copy
	BodyHeavy = BODY_HEAVY,
	BodyMedium = BODY_MEDIUM,
	Robux = BODY, -- the Robux glyph lives in BuilderSans
	-- legacy keys, mapped onto the two families
	Black = FREDOKA,
	BlackItalic = FREDOKA,
	Bold = FREDOKA,
	SemiBold = BODY,
	Regular = BODY_MEDIUM,
	Number = FREDOKA,
	NumberMedium = FREDOKA,
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

Kit.Colors = {
	-- surfaces: white text reads on every one of them
	Carbon = rgb(26, 34, 66), -- deepest navy: HUD chips, wells; also dark ink on light fills
	Panel = rgb(44, 86, 178), -- window body
	PanelLight = rgb(56, 108, 204), -- cards and rows inside a window
	PanelDark = rgb(30, 58, 128), -- inset wells inside a window
	Line = rgb(24, 44, 100), -- dividers on a panel
	Outline = rgb(20, 20, 30), -- the solid dark outline on everything
	Ink = rgb(24, 26, 40), -- dark text on light fills
	Text = rgb(255, 255, 255),
	SubText = rgb(206, 222, 255),
	White = rgb(255, 255, 255),
	-- bright fills
	Red = rgb(240, 52, 52),
	Green = rgb(58, 214, 88),
	Blue = rgb(36, 146, 255),
	Orange = rgb(255, 146, 30),
	Pink = rgb(255, 84, 170),
	Purple = rgb(170, 86, 255),
	Yellow = rgb(255, 212, 46),
	Gold = rgb(255, 196, 46),
	Cash = rgb(92, 235, 120),
	Robux = rgb(0, 176, 111),
	RobuxBright = rgb(40, 230, 150), -- glow / shine on Robux surfaces
	Disabled = rgb(118, 126, 150),
	DisabledText = rgb(226, 230, 240),
	-- racing trim (2026-12-02): accents on the bright look, never whole dark panels
	Twill = rgb(38, 48, 92), -- the thin diagonal lines over Carbon, on end-caps only
	KerbRed = rgb(240, 52, 52), -- = Red
	KerbWhite = rgb(255, 255, 255),
	PosGold = rgb(255, 196, 46), -- position plates: 1st (= Gold), 2nd, 3rd; 4th on are White
	PosSilver = rgb(223, 228, 236),
	PosBronze = rgb(224, 146, 74),
	LampOn = rgb(255, 34, 34), -- start lights, lit and dark (the gantry and the NEXT RACE chip)
	LampOff = rgb(48, 10, 12),
	LampDim = rgb(122, 38, 44), -- a small unlit lamp on a dark chip: reads as off, not missing
	LampGlint = rgb(255, 190, 180), -- the highlight dot on a lit lamp: toy bulbs, not LEDs
	-- what a time colour means: Purple = race best or a record, Green = a personal best or
	-- faster, Yellow = slower (and your own row on the timing tower)
	SectorRecord = rgb(170, 86, 255), -- = Purple
	SectorFaster = rgb(58, 214, 88), -- = Green
	SectorSlower = rgb(255, 212, 46), -- = Yellow
}
local C = Kit.Colors

Kit.accent = rgb(240, 52, 52) -- replaced with the player's team colour after claiming
Kit.MIN_TEXT = 14
Kit.ROBUX = utf8.char(0xE002)

local MIN_TEXT = 14
local STROKE_MIN = 18 -- text strokes only at this size and up
local LIP_SHADE = 0.64 -- a flat face's hard lip: the fill times this
local ROBUX_ATTR = "KitRobux" -- set on Robux surfaces: racing trim never goes on them
local HOVER_SCALE = 1.04
local PRESS_SCALE = 0.93

local quick = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local springy = TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

export type AttentionKind = "bounce" | "wiggle" | "shine" | "pulse"
export type AttentionOptions = {
	Color: Color3?, -- pulse halo colour (default Yellow)
	Delay: number?, -- seconds before the first cycle
}

------------------------------------------------------------------------------------------------
-- Small helpers

local function grey(v: number): Color3
	return Color3.new(v, v, v)
end

local function textSize(n: number): number
	return math.max(MIN_TEXT, math.floor(n + 0.5))
end

local function even(n: number): number
	local r = math.ceil(n)
	if r % 2 ~= 0 then
		r += 1
	end
	return r
end

local function lipFor(height: number): number
	if height >= 44 then
		return 6
	elseif height >= 30 then
		return 4
	end
	return 2
end

local function luma(c: Color3): number
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end

-- White, silver, cream, pastel: fills that need dark ink. Saturated brights (yellow, cash green)
-- stay white-text-with-stroke, the Roblox way.
local function isLightFill(c: Color3): boolean
	local hi = math.max(c.R, c.G, c.B)
	local lo = math.min(c.R, c.G, c.B)
	local sat = if hi > 0 then (hi - lo) / hi else 0
	local l = luma(c)
	return l > 0.82 or (l > 0.62 and sat < 0.22)
end

local function isDarkInk(c: Color3): boolean
	return luma(c) < 0.42
end

local function textWidth(text: string, size: number): number
	return math.ceil(TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
end

local function commas(n: number): string
	local s = tostring(math.floor(math.abs(n) + 0.5))
	local out = string.reverse((string.gsub(string.reverse(s), "(%d%d%d)", "%1,")))
	out = string.gsub(out, "^,", "")
	return (if n < 0 then "-" else "") .. out
end

local function priceText(price: (number | string)?): string
	if type(price) == "number" then
		return commas(price)
	elseif type(price) == "string" then
		return price
	end
	return "..."
end

------------------------------------------------------------------------------------------------
-- Primitives

function Kit.tween(inst: Instance, info: TweenInfo, props: { [string]: any }): Tween
	local t = TweenService:Create(inst, info, props)
	t:Play()
	return t
end

function Kit.corner(parent: Instance, radius: number?): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 12)
	c.Parent = parent
	return c
end

-- Border outline (defaults to the solid dark 3 px outline).
function Kit.stroke(parent: Instance, color: Color3?, thickness: number?, transparency: number?): UIStroke
	local s = Instance.new("UIStroke")
	s.Color = color or C.Outline
	s.Thickness = thickness or 3
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.LineJoinMode = Enum.LineJoinMode.Round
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

-- Dark ink on light fills (and on bright fills when the text is too small for a stroke), white
-- everywhere else.
function Kit.inkOn(fill: Color3, size: number?): Color3
	if isLightFill(fill) then
		return C.Ink
	end
	if size and size < STROKE_MIN and luma(fill) > 0.55 then
		return C.Ink
	end
	return C.Text
end

Kit.isLight = isLightFill

------------------------------------------------------------------------------------------------
-- Crisp text stroke: solid, dark, only on light text at >= 18 px; follows the text's colour, size
-- and transparency (fades take the stroke with them).

local TEXT_PROPS = { "TextColor3", "TextSize", "TextTransparency", "TextScaled" }

function Kit.textStroke(obj: GuiObject, thickness: number?): UIStroke
	local found = obj:FindFirstChild("TextStroke")
	if found and found:IsA("UIStroke") then
		return found :: UIStroke
	end
	assert(obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox"), "Kit.textStroke needs a text object")
	local o: any = obj
	local s = Instance.new("UIStroke")
	s.Name = "TextStroke"
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Color = C.Outline
	local function refresh()
		local size: number = o.TextSize
		local scaled: boolean = o.TextScaled
		local color: Color3 = o.TextColor3
		s.Enabled = (scaled or size >= STROKE_MIN) and not isDarkInk(color)
		s.Thickness = thickness or (if size >= 28 then 3 else 2)
		s.Transparency = o.TextTransparency
	end
	refresh()
	for _, prop in TEXT_PROPS do
		obj:GetPropertyChangedSignal(prop):Connect(refresh)
	end
	s.Parent = obj
	return s
end

------------------------------------------------------------------------------------------------
-- Shade: the top-lighter gradient plus a hard-edged darker lip along the bottom (3D button).

local function shadeSequence(height: number, lip: number, hover: boolean, flat: boolean?): ColorSequence
	if flat then
		-- flat face (exactly the fill, so a cutter in that colour leaves no seam) and a hard lip
		if lip <= 0 or height <= lip * 2 then
			return ColorSequence.new(grey(1))
		end
		local cut = 1 - lip / height
		return ColorSequence.new({
			ColorSequenceKeypoint.new(0, grey(1)),
			ColorSequenceKeypoint.new(cut - 0.002, grey(1)),
			ColorSequenceKeypoint.new(cut, grey(LIP_SHADE)),
			ColorSequenceKeypoint.new(1, grey(LIP_SHADE)),
		})
	end
	local face = if hover then 0.95 else 0.86
	if lip <= 0 or height <= lip * 2 then
		return ColorSequence.new(grey(1), grey(face))
	end
	local edge = 1 - lip / height
	local lipTop = if hover then 0.7 else 0.64
	return ColorSequence.new({
		ColorSequenceKeypoint.new(0, grey(1)),
		ColorSequenceKeypoint.new(edge - 0.002, grey(face)),
		ColorSequenceKeypoint.new(edge, grey(lipTop)),
		ColorSequenceKeypoint.new(1, grey(lipTop - 0.06)),
	})
end

local function localHeight(gui: GuiObject): number
	local s = gui.Size.Y
	local auto = gui.AutomaticSize
	if s.Scale == 0 and s.Offset > 0 and auto ~= Enum.AutomaticSize.Y and auto ~= Enum.AutomaticSize.XY then
		return s.Offset
	end
	local h = gui.AbsoluteSize.Y
	return if h > 0 then h else 48
end

local function attachShade(gui: GuiObject, lip: number, flat: boolean?): (UIGradient, (boolean) -> ())
	local g = Instance.new("UIGradient")
	g.Name = "Shade"
	g.Rotation = 90
	local hover = false
	local lastH = -1
	local function refresh(force: boolean)
		local h = localHeight(gui)
		if not force and math.abs(h - lastH) < 1 then
			return
		end
		lastH = h
		g.Color = shadeSequence(h, lip, hover, flat)
	end
	refresh(true)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		refresh(false)
	end)
	gui:GetPropertyChangedSignal("Size"):Connect(function()
		refresh(false)
	end)
	g.Parent = gui
	return g, function(on: boolean)
		if on ~= hover then
			hover = on
			refresh(true)
		end
	end
end

local function addLipPadding(gui: GuiObject, lip: number)
	if lip <= 0 then
		return
	end
	local pad = Instance.new("UIPadding")
	pad.Name = "Lip"
	pad.PaddingBottom = UDim.new(0, lip) -- text and children centre on the face, above the lip
	pad.Parent = gui
end

-- The 3D-lip shade on any frame (cards, tiles). Returns the UIGradient ("Shade").
function Kit.bevel(gui: GuiObject, lipPx: number?): UIGradient
	local g = attachShade(gui, lipPx or 4)
	return g
end

-- A FLAT face with the same hard lip (4 or 6 px) along the bottom: the face is exactly the fill,
-- so a raked cutter painted in that colour (Kit.rakedPlate) shows no seam. Replaces the gui's
-- Kit.bevel / panel "Shade" gradient. Returns the new UIGradient ("Shade").
function Kit.flatLip(gui: GuiObject, lipPx: number?): UIGradient
	local old = gui:FindFirstChild("Shade")
	if old and old:IsA("UIGradient") then
		old:Destroy()
	end
	local g = attachShade(gui, lipPx or 4, true)
	return g
end

------------------------------------------------------------------------------------------------
-- Frames and text

export type FrameProps = {
	Name: string?,
	Size: UDim2?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	Color: Color3?,
	Transparency: number?,
	Radius: number?,
	Stroke: boolean?, -- solid dark outline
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
	f.BackgroundColor3 = props.Color or C.Panel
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

export type TextProps = {
	Name: string?,
	Text: string?,
	Size: UDim2?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	Font: Font?,
	TextSize: number?, -- rounded, never under MIN_TEXT
	Color: Color3?,
	XAlign: Enum.TextXAlignment?,
	YAlign: Enum.TextYAlignment?,
	Scaled: boolean?, -- fit a whole TextSize to the box (Kit.fitText), never TextScaled
	MaxSize: number?, -- Scaled: the largest TextSize (default: the box height)
	Parent: Instance?,
	LayoutOrder: number?,
	ZIndex: number?,
	RichText: boolean?,
	Wrapped: boolean?,
	AutoX: boolean?,
	Outline: boolean?, -- Kit.text: add the crisp text stroke. Kit.button: false turns it off.
}

------------------------------------------------------------------------------------------------
-- Fitted text: instead of TextScaled (fractional sizes, and the text stroke cannot tell how big
-- the text drew), the largest whole TextSize from MIN_TEXT up to the box or a cap, measured with
-- TextService and recomputed whenever the text or the box changes.

local FIT_SLACK = 2 -- px off the box each way: Roblox rounds glyph advances up to half pixels
local FIT_PROPS = { "Text", "AbsoluteSize", "FontFace", "TextWrapped" }

-- TextService:GetTextSize takes an Enum.Font, not a FontFace: the enum twin of a Kit font.
local function measureFont(face: Font): Enum.Font
	if face.Family ~= BUILDER then
		return Enum.Font.FredokaOne
	end
	local w = face.Weight.Value
	if w >= Enum.FontWeight.ExtraBold.Value then
		return Enum.Font.BuilderSansExtraBold
	elseif w >= Enum.FontWeight.SemiBold.Value then
		return Enum.Font.BuilderSansBold
	elseif w >= Enum.FontWeight.Medium.Value then
		return Enum.Font.BuilderSansMedium
	end
	return Enum.Font.BuilderSans
end

-- The UIScale a gui draws under (its own and its GuiObject ancestors'): AbsoluteSize includes it,
-- TextSize does not.
local function drawScale(obj: Instance): number
	local s = 1
	local node: Instance? = obj
	while node and node:IsA("GuiObject") do
		local u = node:FindFirstChildOfClass("UIScale")
		if u then
			s *= u.Scale
		end
		node = node.Parent
	end
	return if s > 0 then s else 1
end

-- The largest whole size in [MIN_TEXT, cap] whose measured bounds fit w x h (wrapped at w when
-- wrapped); MIN_TEXT when even that does not fit.
local function fitSize(text: string, font: Enum.Font, w: number, h: number, wrapped: boolean, cap: number): number
	local hi = math.min(cap, math.floor(h))
	local frame = Vector2.new(if wrapped then w else 100000, 100000)
	local function fits(size: number): boolean
		local b = TextService:GetTextSize(text, size, font, frame)
		return b.X <= w and b.Y <= h
	end
	if hi <= MIN_TEXT or not fits(MIN_TEXT) then
		return MIN_TEXT
	end
	local lo = MIN_TEXT
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if fits(mid) then
			lo = mid
		else
			hi = mid - 1
		end
	end
	return lo
end

-- Sizes obj's (plain) text to its box, inside any UIPadding: the largest whole TextSize from
-- MIN_TEXT up to maxSize (default: the box height) that fits, kept up to date as the text, font
-- or box changes. Text too long even at MIN_TEXT stays at MIN_TEXT and truncates at the end.
-- Never sets TextScaled, so Kit.textStroke sees the real size.
function Kit.fitText(obj: TextLabel | TextButton, maxSize: number?)
	local o: any = obj
	o.TextScaled = false
	o.TextTruncate = Enum.TextTruncate.AtEnd
	local cap = math.max(MIN_TEXT, math.floor(maxSize or math.huge))
	local last = ""
	local function refit()
		local scale = drawScale(obj)
		local abs = obj.AbsoluteSize
		local w, h = abs.X / scale, abs.Y / scale
		local pad = obj:FindFirstChildOfClass("UIPadding")
		if pad then
			w = w * (1 - pad.PaddingLeft.Scale - pad.PaddingRight.Scale) - pad.PaddingLeft.Offset - pad.PaddingRight.Offset
			h = h * (1 - pad.PaddingTop.Scale - pad.PaddingBottom.Scale) - pad.PaddingTop.Offset - pad.PaddingBottom.Offset
		end
		w, h = math.floor(w) - FIT_SLACK, math.floor(h) - FIT_SLACK
		if w <= 0 or h <= 0 then
			return -- not laid out yet: the AbsoluteSize change brings it back
		end
		local text: string = o.Text
		local font = measureFont(o.FontFace)
		local wrapped: boolean = o.TextWrapped
		local key = string.format("%s|%d|%d|%s|%s", text, w, h, font.Name, if wrapped then "w" else "")
		if key == last then
			return
		end
		last = key
		local size = fitSize(text, font, w, h, wrapped, cap)
		if o.TextSize ~= size then
			o.TextSize = size
		end
	end
	for _, prop in FIT_PROPS do
		obj:GetPropertyChangedSignal(prop):Connect(refit)
	end
	refit()
end

function Kit.text(props: TextProps): TextLabel
	local t = Instance.new("TextLabel")
	t.Name = props.Name or "Label"
	t.Text = props.Text or ""
	t.Size = props.Size or UDim2.new(1, 0, 0, 24)
	t.Position = props.Position or UDim2.new()
	t.AnchorPoint = props.AnchorPoint or Vector2.zero
	t.FontFace = props.Font or Kit.Fonts.Bold
	t.TextSize = textSize(props.TextSize or 18)
	t.TextColor3 = props.Color or C.Text
	t.TextXAlignment = props.XAlign or Enum.TextXAlignment.Left
	t.TextYAlignment = props.YAlign or Enum.TextYAlignment.Center
	t.TextWrapped = props.Wrapped or false
	t.RichText = props.RichText or false
	t.BackgroundTransparency = 1
	t.LayoutOrder = props.LayoutOrder or 0
	t.ZIndex = props.ZIndex or 2
	if props.AutoX then
		t.AutomaticSize = Enum.AutomaticSize.X
	end
	if props.Outline then
		Kit.textStroke(t)
	end
	t.Parent = props.Parent
	if props.Scaled then
		Kit.fitText(t, props.MaxSize)
	end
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

------------------------------------------------------------------------------------------------
-- Attention: idle motion for things we want clicked (Robux above all). One Heartbeat driver for
-- every animated gui; it runs only while something is registered. A gui is frozen while it (or
-- an ancestor) is hidden, and released when destroyed (or after a minute out of the game).
-- Scale goes through the gui's existing UIScale (a Kit button's press scale) and is re-based when
-- someone else writes it, so press/pop tweens keep working. bounce moves Position by whole
-- pixels (a scale hop inside layouts); wiggle rests at its base Rotation, so text is crisp at rest.
-- shine and pulse add children (KitShine, KitGlow): use them on guis without a UIListLayout.

local CYCLE: { [string]: number } = { bounce = 1.8, wiggle = 2.6, shine = 2.4, pulse = 1.4 }
local ACTIVE: { [string]: number } = { bounce = 0.6, wiggle = 0.6, shine = 0.8, pulse = 1.4 }
local BOB_PX = 7
local GLOW_PX = 6
local ORPHAN_TIMEOUT = 60

type Motion = {
	kinds: { [string]: number }, -- kind -> phase origin (os.clock)
	color: Color3,
	scale: UIScale?,
	ownScale: boolean,
	scaleBase: number,
	scaleSet: number,
	rotBase: number,
	rotSet: number,
	posBase: UDim2,
	posSet: UDim2,
	shine: Frame?,
	shineGrad: UIGradient?,
	glow: Frame?,
	ring: UIStroke?,
	destroying: RBXScriptConnection?,
	orphanSince: number?,
}

local motions: { [GuiObject]: Motion } = {}
local driver: RBXScriptConnection? = nil

local function paddingOf(gui: GuiObject): (number, number, number, number)
	local pad = gui:FindFirstChildOfClass("UIPadding") :: UIPadding?
	if not pad then
		return 0, 0, 0, 0
	end
	return pad.PaddingLeft.Offset, pad.PaddingRight.Offset, pad.PaddingTop.Offset, pad.PaddingBottom.Offset
end

local function copyCorner(from: GuiObject, to: GuiObject, grow: number)
	local c = from:FindFirstChildOfClass("UICorner") :: UICorner?
	if not c then
		return
	end
	local r = c.CornerRadius
	local k = Instance.new("UICorner")
	k.CornerRadius = if r.Scale > 0 then r else UDim.new(0, r.Offset + grow)
	k.Parent = to
end

local function shown(gui: GuiObject): boolean
	local node: Instance? = gui
	while node do
		if node:IsA("GuiObject") then
			if not (node :: GuiObject).Visible then
				return false
			end
		elseif node:IsA("LayerCollector") then
			return (node :: LayerCollector).Enabled
		end
		node = node.Parent
	end
	return false
end

local function inLayout(gui: GuiObject): boolean
	local parent = gui.Parent
	return parent ~= nil and parent:FindFirstChildWhichIsA("UIGridStyleLayout") ~= nil
end

local function hopCurve(v: number): number
	return 4 * v * (1 - v)
end

local function ensureScale(gui: GuiObject, m: Motion): UIScale
	local s = m.scale
	if s and s.Parent == gui then
		return s
	end
	local found = gui:FindFirstChildOfClass("UIScale") :: UIScale?
	if found then
		m.scale, m.ownScale, m.scaleBase, m.scaleSet = found, false, found.Scale, found.Scale
		return found
	end
	local made = Instance.new("UIScale")
	made.Name = "KitScale"
	made.Parent = gui
	m.scale, m.ownScale, m.scaleBase, m.scaleSet = made, true, 1, 1
	return made
end

local function ensureShine(gui: GuiObject, m: Motion): (Frame, UIGradient)
	local f, g = m.shine, m.shineGrad
	if f and g and f.Parent == gui then
		return f, g
	end
	local l, r, t, b = paddingOf(gui)
	local frame = Instance.new("Frame")
	frame.Name = "KitShine"
	frame.BackgroundColor3 = Color3.new(1, 1, 1)
	frame.BorderSizePixel = 0
	frame.Position = UDim2.fromOffset(-l, -t) -- cover the whole gui, padding included
	frame.Size = UDim2.new(1, l + r, 1, t + b)
	frame.ZIndex = gui.ZIndex -- under the gui's own child labels
	frame.Visible = false
	copyCorner(gui, frame, 0)
	local grad = Instance.new("UIGradient")
	grad.Rotation = 18
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.4, 1),
		NumberSequenceKeypoint.new(0.5, 0.45),
		NumberSequenceKeypoint.new(0.6, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	grad.Parent = frame
	frame.Parent = gui
	m.shine, m.shineGrad = frame, grad
	return frame, grad
end

local function ensureGlow(gui: GuiObject, m: Motion): UIStroke
	local f, ring = m.glow, m.ring
	if f and ring and f.Parent == gui then
		return ring
	end
	local l, r, t, b = paddingOf(gui)
	local frame = Instance.new("Frame")
	frame.Name = "KitGlow"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	frame.Position = UDim2.fromOffset(-l - GLOW_PX, -t - GLOW_PX)
	frame.Size = UDim2.new(1, l + r + GLOW_PX * 2, 1, t + b + GLOW_PX * 2)
	frame.ZIndex = gui.ZIndex
	copyCorner(gui, frame, GLOW_PX)
	local stroke = Instance.new("UIStroke")
	stroke.Name = "Ring"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = m.color
	stroke.Thickness = 4
	stroke.Transparency = 1
	stroke.Parent = frame
	frame.Parent = gui
	m.glow, m.ring = frame, stroke
	return stroke
end

local function dropKind(gui: GuiObject, m: Motion, kind: string)
	m.kinds[kind] = nil
	if kind == "shine" then
		local f = m.shine
		if f then
			f:Destroy()
		end
		m.shine, m.shineGrad = nil, nil
	elseif kind == "pulse" then
		local f = m.glow
		if f then
			f:Destroy()
		end
		m.glow, m.ring = nil, nil
	elseif kind == "wiggle" then
		if gui.Rotation == m.rotSet then
			gui.Rotation = m.rotBase
		end
	elseif kind == "bounce" then
		if gui.Position == m.posSet then
			gui.Position = m.posBase
		end
	end
end

local function release(gui: GuiObject, m: Motion)
	for kind in m.kinds do
		dropKind(gui, m, kind)
	end
	local s = m.scale
	if s then
		if m.ownScale then
			s:Destroy()
		elseif s.Scale == m.scaleSet then
			s.Scale = m.scaleBase
		end
	end
	m.scale = nil
	local c = m.destroying
	if c then
		c:Disconnect()
	end
	m.destroying = nil
	motions[gui] = nil
end

local function stepMotion(gui: GuiObject, m: Motion, now: number)
	local mul, rot, bob = 1, 0, 0
	local laid = inLayout(gui)
	local sweep: number? = nil
	local glowA = 0
	for kind, t0 in m.kinds do
		local t = now - t0
		if t < 0 then
			continue -- still in its start delay
		end
		if kind == "pulse" then
			local s = 0.5 - 0.5 * math.cos(t / CYCLE.pulse * 2 * math.pi)
			mul *= 1 + 0.05 * s
			glowA = s
		else
			local u = (t % CYCLE[kind]) / ACTIVE[kind]
			if u < 1 then
				if kind == "bounce" then
					local hop = if u < 0.7 then hopCurve(u / 0.7) else 0.3 * hopCurve((u - 0.7) / 0.3)
					if laid then
						mul *= 1 + 0.08 * hop
					else
						bob = -math.round(BOB_PX * hop)
					end
				elseif kind == "wiggle" then
					rot = 6 * math.sin(u * 4 * math.pi) * (1 - u)
				elseif kind == "shine" then
					sweep = u
				end
			end
		end
	end

	if mul ~= 1 or m.scale then
		local s = ensureScale(gui, m)
		if s.Scale ~= m.scaleSet then
			m.scaleBase = s.Scale -- someone else (a press or pop tween) moved it: follow them
		end
		s.Scale = m.scaleBase * mul
		m.scaleSet = s.Scale -- read back: the property stores float32
	end
	if m.kinds.wiggle then
		if gui.Rotation ~= m.rotSet then
			m.rotBase = gui.Rotation
		end
		gui.Rotation = m.rotBase + rot
		m.rotSet = gui.Rotation
	end
	if m.kinds.bounce and not laid then
		if gui.Position ~= m.posSet then
			m.posBase = gui.Position
		end
		gui.Position = m.posBase + UDim2.fromOffset(0, bob)
		m.posSet = gui.Position
	end
	if m.kinds.shine then
		local f, g = ensureShine(gui, m)
		if sweep then
			f.Visible = true
			g.Offset = Vector2.new(-1 + 2 * sweep, 0)
		elseif f.Visible then
			f.Visible = false
		end
	end
	if m.kinds.pulse then
		local ring = ensureGlow(gui, m)
		ring.Transparency = 1 - 0.75 * glowA
	end
end

local function step()
	local now = os.clock()
	for gui, m in motions do
		if not gui:IsDescendantOf(game) then
			local since = m.orphanSince
			if since == nil then
				m.orphanSince = now
			elseif now - since > ORPHAN_TIMEOUT then
				release(gui, m)
			end
			continue
		end
		m.orphanSince = nil
		if shown(gui) then
			stepMotion(gui, m, now)
		end
	end
	local d = driver
	if d and next(motions) == nil then
		d:Disconnect()
		driver = nil
	end
end

local function stopAttention(gui: GuiObject, kind: AttentionKind?)
	local m = motions[gui]
	if not m then
		return
	end
	if kind then
		dropKind(gui, m, kind)
		if next(m.kinds) == nil then
			release(gui, m)
		end
	else
		release(gui, m)
	end
end
Kit.stopAttention = stopAttention

local function attention(gui: GuiObject, kind: AttentionKind, opts: AttentionOptions?): () -> ()
	local startDelay = 0
	local color: Color3? = nil
	if opts then
		startDelay = opts.Delay or 0
		color = opts.Color
	end
	local m: Motion
	local existing = motions[gui]
	if existing then
		m = existing
	else
		local made: Motion = {
			kinds = {},
			color = C.Yellow,
			scale = nil,
			ownScale = false,
			scaleBase = 1,
			scaleSet = 1,
			rotBase = gui.Rotation,
			rotSet = gui.Rotation,
			posBase = gui.Position,
			posSet = gui.Position,
			shine = nil,
			shineGrad = nil,
			glow = nil,
			ring = nil,
			destroying = nil,
			orphanSince = nil,
		}
		made.destroying = gui.Destroying:Connect(function()
			local live = motions[gui]
			if live then
				release(gui, live)
			end
		end)
		motions[gui] = made
		m = made
	end
	m.kinds[kind] = os.clock() + startDelay
	if color then
		m.color = color
		local ring = m.ring
		if ring then
			ring.Color = color
		end
	end
	if driver == nil then
		driver = RunService.Heartbeat:Connect(step)
	end
	return function()
		stopAttention(gui, kind)
	end
end
Kit.attention = attention

------------------------------------------------------------------------------------------------
-- Buttons

export type ButtonProps = TextProps & { -- TextProps.Color is the button fill here
	TextColor: Color3?, -- default: Kit.inkOn(fill), kept in step when the fill changes
	Radius: number?,
	OnClick: (() -> ())?,
	Icon: string?, -- short glyph shown before the text
	Border: number?, -- outline px (default 3, 2 under 34 px tall)
	Lip: boolean?, -- false: no 3D lip
	Sound: boolean?, -- false: no click sound
	Attention: (AttentionKind | "none")?,
}

-- Chunky Roblox button: bright fill, top-lighter gradient, dark 3D lip, solid dark outline, white
-- text with a solid dark stroke (dark text on light fills, no stroke). Grows on hover, squashes on
-- press, soft click. Text and children centre on the face (a "Lip" UIPadding).
local function button(props: ButtonProps): TextButton
	local b = Instance.new("TextButton")
	b.Name = props.Name or "Button"
	local text = props.Text or ""
	local icon = props.Icon
	if icon then
		text = if text == "" then icon else icon .. " " .. text
	end
	b.Text = text
	b.Size = props.Size or UDim2.fromOffset(160, 48)
	b.Position = props.Position or UDim2.new()
	b.AnchorPoint = props.AnchorPoint or Vector2.zero
	b.FontFace = props.Font or Kit.Fonts.Button
	local size = textSize(props.TextSize or 20)
	b.TextSize = size
	local fill = props.Color or Kit.accent
	b.BackgroundColor3 = fill
	b.TextColor3 = props.TextColor or Kit.inkOn(fill, size)
	b.AutoButtonColor = false
	b.BorderSizePixel = 0
	b.RichText = props.RichText or false
	b.TextWrapped = props.Wrapped or false
	local xAlign, yAlign = props.XAlign, props.YAlign
	if xAlign then
		b.TextXAlignment = xAlign
	end
	if yAlign then
		b.TextYAlignment = yAlign
	end
	if props.AutoX then
		b.AutomaticSize = Enum.AutomaticSize.X
	end
	b.LayoutOrder = props.LayoutOrder or 0
	b.ZIndex = props.ZIndex or 2

	local height = if b.Size.Y.Scale == 0 and b.Size.Y.Offset > 0 then b.Size.Y.Offset else 48
	local lip = if props.Lip == false then 0 else lipFor(height)
	Kit.corner(b, props.Radius or 12)
	local edge = Kit.stroke(b, C.Outline, props.Border or (if height >= 34 then 3 else 2), 0)
	edge.Name = "Edge"
	if props.Outline ~= false then
		Kit.textStroke(b)
	end
	local _, setHover = attachShade(b, lip)
	addLipPadding(b, lip)
	local scale = Instance.new("UIScale")
	scale.Name = "Press"
	scale.Parent = b

	-- auto ink follows the fill until the caller picks a text colour of their own
	if props.TextColor == nil then
		local lastInk = b.TextColor3
		b:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
			if b.TextColor3 == lastInk then
				b.TextColor3 = Kit.inkOn(b.BackgroundColor3, b.TextSize)
				lastInk = b.TextColor3
			end
		end)
	end

	local hovering = false
	b.MouseEnter:Connect(function()
		hovering = true
		if b.Active then
			Kit.tween(scale, quick, { Scale = HOVER_SCALE })
			setHover(true)
		end
	end)
	b.MouseLeave:Connect(function()
		hovering = false
		Kit.tween(scale, quick, { Scale = 1 })
		setHover(false)
	end)
	b.MouseButton1Down:Connect(function()
		if b.Active then
			Kit.tween(scale, quick, { Scale = PRESS_SCALE })
		end
	end)
	b.MouseButton1Up:Connect(function()
		if UserInputService:GetLastInputType() == Enum.UserInputType.Touch then
			hovering = false -- touch never sends MouseLeave
			setHover(false)
		end
		Kit.tween(scale, springy, { Scale = if hovering and b.Active then HOVER_SCALE else 1 })
	end)
	b.Activated:Connect(function()
		if b.Active and props.Sound ~= false then
			playClick()
		end
		local cb = props.OnClick
		if cb then
			cb()
		end
	end)
	b:SetAttribute("BaseColor", fill)
	b.Parent = props.Parent
	if props.Scaled then
		Kit.fitText(b, props.MaxSize) -- after the Lip padding, so the fit sits above the lip
	end
	local kind = props.Attention
	if kind and kind ~= "none" then
		attention(b, kind :: AttentionKind)
	end
	return b
end
Kit.button = button

-- Grey fill and no hover/press while disabled; text stays fully opaque (crisp), its stroke kept.
-- Re-enabling restores the "BaseColor" attribute (set by Kit.button; callers may update it).
function Kit.setButtonEnabled(b: TextButton, enabled: boolean)
	local base = b:GetAttribute("BaseColor") :: Color3?
	b.BackgroundColor3 = if enabled then (base or Kit.accent) else C.Disabled
	b.TextTransparency = 0
	b.Active = enabled
	if not enabled then
		local press = b:FindFirstChild("Press")
		if press and press:IsA("UIScale") then
			(press :: UIScale).Scale = 1
		end
	end
end

------------------------------------------------------------------------------------------------
-- Robux

-- "<glyph> 1,234". The glyph only exists in BuilderSans: use this in BuilderSans text, or use
-- robuxRich / robuxPill for FredokaOne prices.
function Kit.robuxText(price: (number | string)?): string
	return Kit.ROBUX .. " " .. priceText(price)
end

-- RichText: the glyph in BuilderSans, the price in the label's own font (FredokaOne on buttons).
-- Needs RichText = true on the label.
function Kit.robuxRich(price: (number | string)?): string
	return ('<font family="%s" weight="bold">%s</font> %s'):format(BUILDER, Kit.ROBUX, priceText(price))
end

-- Robux-green buy button with the glyph price. No idle motion unless Attention asks for one
-- (owner, 2026-11-19: Robux not in your face).
function Kit.robuxButton(props: ButtonProps & { Price: (number | string)? }): TextButton
	local b = button({
		Name = props.Name or "RobuxButton",
		Text = Kit.robuxRich(props.Price),
		RichText = true,
		Size = props.Size or UDim2.fromOffset(180, 52),
		Position = props.Position,
		AnchorPoint = props.AnchorPoint,
		Font = props.Font,
		TextSize = props.TextSize or 24,
		Color = props.Color or C.Robux,
		TextColor = props.TextColor,
		Radius = props.Radius,
		Border = props.Border,
		OnClick = props.OnClick,
		Sound = props.Sound,
		LayoutOrder = props.LayoutOrder,
		ZIndex = props.ZIndex,
		Parent = props.Parent,
		Attention = props.Attention or "none",
	})
	b:SetAttribute(ROBUX_ATTR, true)
	return b
end

function Kit.setRobuxPrice(b: TextButton, price: (number | string)?)
	b.RichText = true
	b.Text = Kit.robuxRich(price)
end

export type RobuxPillProps = {
	Name: string?,
	Height: number?, -- px (default 40)
	TextSize: number?, -- default Height - 18
	MinWidth: number?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	LayoutOrder: number?,
	ZIndex: number?,
	Color: Color3?, -- default Colors.Robux
	OnClick: (() -> ())?, -- makes the pill a button
	Attention: (AttentionKind | "none")?, -- default "none": Robux sits still
}

export type RobuxPill = {
	root: GuiObject, -- TextButton when OnClick was given, else Frame
	glyph: TextLabel,
	price: TextLabel,
	setPrice: (price: (number | string)?) -> (),
}

-- Bright green price pill: glyph (BuilderSans) + price (FredokaOne), sized to its text in whole
-- pixels.
function Kit.robuxPill(parent: Instance?, price: (number | string)?, props: RobuxPillProps?): RobuxPill
	local p: RobuxPillProps = props or {}
	local h = even(p.Height or 40)
	local ts = textSize(p.TextSize or (h - 18))
	local lip = lipFor(h)
	local fill = p.Color or C.Robux
	local radius = math.floor(h / 2)
	local root: GuiObject
	if p.OnClick then
		root = button({
			Name = p.Name or "RobuxPill",
			Text = "",
			Color = fill,
			Size = UDim2.fromOffset(h * 2, h),
			Position = p.Position,
			AnchorPoint = p.AnchorPoint,
			Radius = radius,
			OnClick = p.OnClick,
			LayoutOrder = p.LayoutOrder,
			ZIndex = p.ZIndex,
		})
	else
		local f = Kit.frame({
			Name = p.Name or "RobuxPill",
			Color = fill,
			Size = UDim2.fromOffset(h * 2, h),
			Position = p.Position,
			AnchorPoint = p.AnchorPoint,
			Radius = radius,
			LayoutOrder = p.LayoutOrder,
			ZIndex = p.ZIndex or 2,
		})
		local edge = Kit.stroke(f, C.Outline, 3, 0)
		edge.Name = "Edge"
		attachShade(f, lip)
		addLipPadding(f, lip)
		root = f
	end
	local z = root.ZIndex + 1
	local ink = Kit.inkOn(fill, ts)
	local glyph = Kit.text({
		Name = "Glyph",
		Text = Kit.ROBUX,
		Font = Kit.Fonts.Robux,
		TextSize = ts,
		Color = ink,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.new(0, ts, 1, 0),
		Outline = true,
		ZIndex = z,
		Parent = root,
	})
	local amount = Kit.text({
		Name = "Amount",
		Font = Kit.Fonts.Number,
		TextSize = ts,
		Color = ink,
		Size = UDim2.new(0, ts, 1, 0),
		Outline = true,
		ZIndex = z,
		Parent = root,
	})
	local minW = p.MinWidth or 0
	local gap = 4
	local padX = math.max(12, math.floor(h * 0.35))
	local function setPrice(v: (number | string)?)
		local s = priceText(v)
		amount.Text = s
		local aw = textWidth(s, ts) + 2
		local content = ts + gap + aw
		local w = even(math.max(minW, content + padX * 2))
		root.Size = UDim2.fromOffset(w, h)
		local x0 = math.floor((w - content) / 2)
		glyph.Position = UDim2.fromOffset(x0, 0)
		amount.Position = UDim2.fromOffset(x0 + ts + gap, 0)
		amount.Size = UDim2.new(0, aw, 1, 0)
	end
	setPrice(price)
	root:SetAttribute(ROBUX_ATTR, true)
	root.Parent = parent
	local kind = p.Attention or "none"
	if kind ~= "none" then
		attention(root, kind :: AttentionKind, { Color = C.RobuxBright })
	end
	return { root = root, glyph = glyph, price = amount, setPrice = setPrice }
end

------------------------------------------------------------------------------------------------
-- Ribbon: "BEST VALUE" / "POPULAR" / "LIMITED" badge straddling a corner of `parent`. Not
-- rotated (crisp); idles with a whole-pixel bounce by default. Parents must not clip descendants.

export type RibbonProps = {
	Name: string?,
	Corner: ("TopLeft" | "TopRight" | "Top")?, -- default TopLeft
	TextSize: number?, -- default 18
	ZIndex: number?, -- default parent.ZIndex + 6
	Attention: (AttentionKind | "none")?, -- default "bounce"
}

function Kit.ribbon(parent: GuiObject, text: string, color: Color3?, props: RibbonProps?): Frame
	local p: RibbonProps = props or {}
	local fill = color or C.Red
	local ts = textSize(p.TextSize or 18)
	local h = even(ts + 12)
	local w = even(textWidth(text, ts) + 24)
	local f = Kit.frame({
		Name = p.Name or "Ribbon",
		Color = fill,
		Size = UDim2.fromOffset(w, h),
		Radius = 8,
		ZIndex = p.ZIndex or (parent.ZIndex + 6),
	})
	local edge = Kit.stroke(f, C.Outline, 3, 0)
	edge.Name = "Edge"
	attachShade(f, 4)
	addLipPadding(f, 4)
	Kit.text({
		Name = "Label",
		Text = text,
		Font = Kit.Fonts.Title,
		TextSize = ts,
		Color = Kit.inkOn(fill, ts),
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Outline = true,
		ZIndex = f.ZIndex + 1,
		Parent = f,
	})
	local lift = -math.floor(h / 2)
	local corner = p.Corner or "TopLeft"
	if corner == "TopRight" then
		f.AnchorPoint = Vector2.new(1, 0)
		f.Position = UDim2.new(1, 8, 0, lift)
	elseif corner == "Top" then
		f.Position = UDim2.new(0.5, -math.floor(w / 2), 0, lift)
	else
		f.Position = UDim2.fromOffset(-8, lift)
	end
	f.Parent = parent
	local kind = p.Attention or "bounce"
	if kind ~= "none" then
		attention(f, kind :: AttentionKind)
	end
	return f
end

------------------------------------------------------------------------------------------------
-- Icon button: big square side-menu button, icon on the face, stroked label across the bottom
-- edge, red count badge on the top-right corner.

export type IconButtonProps = {
	Name: string?,
	Icon: string?, -- a short glyph (Kit.ROBUX works) or an rbxasset:// / rbxassetid:// image
	IconColor: Color3?,
	IconFont: Font?,
	Draw: ((holder: Frame) -> ())?, -- draw a frame-built icon into the icon box instead
	Label: string?,
	LabelSize: number?, -- caption px (default 18; a tag caption defaults to 14)
	LabelTag: boolean?, -- caption in a dark tag across the bottom edge (readable under 18 px)
	BadgeSize: number?, -- count badge px (default 26)
	Color: Color3?, -- fill (default Colors.Blue)
	Size: number?, -- square px (default 68)
	Position: UDim2?,
	AnchorPoint: Vector2?,
	LayoutOrder: number?,
	ZIndex: number?,
	Parent: Instance?,
	OnClick: (() -> ())?,
	Badge: (string | number)?,
	Attention: (AttentionKind | "none")?,
}

export type IconButton = {
	button: TextButton,
	holder: Frame, -- the icon box
	icon: GuiObject?, -- glyph label or image (nil when Draw was used)
	label: TextLabel?,
	badge: Frame,
	setBadge: (value: (string | number)?) -> (), -- nil, 0 or "" hides it; > 99 shows "99+"
}

function Kit.iconButton(props: IconButtonProps): IconButton
	local size = even(props.Size or 68)
	local b = button({
		Name = props.Name or "IconButton",
		Text = "",
		Color = props.Color or C.Blue,
		Size = UDim2.fromOffset(size, size),
		Position = props.Position,
		AnchorPoint = props.AnchorPoint,
		Radius = 14,
		LayoutOrder = props.LayoutOrder,
		ZIndex = props.ZIndex,
		OnClick = props.OnClick,
		Attention = props.Attention,
	})
	local lip = lipFor(size)
	local face = size - lip -- child coordinates sit inside the Lip padding
	local z = b.ZIndex + 1
	local labelText = props.Label
	local hasLabel = labelText ~= nil and labelText ~= ""
	local tagged = hasLabel and props.LabelTag == true
	local labelSize = textSize(props.LabelSize or (if tagged then 14 else 18))
	local tagH = even(labelSize + 4)
	-- face px the caption covers: a tag is centred on the bottom edge, below the lip
	local covered = if not hasLabel then 0 elseif tagged then math.max(0, tagH / 2 - lip) else 12
	local iconSize = even(face * (if tagged then 0.66 elseif hasLabel then 0.62 else 0.7))
	local top = math.floor((face - covered - iconSize) / 2)

	local holder = Instance.new("Frame")
	holder.Name = "Icon"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(iconSize, iconSize)
	holder.Position = UDim2.fromOffset(math.floor((size - iconSize) / 2), top)
	holder.ZIndex = z
	holder.Parent = b

	local icon: GuiObject? = nil
	local draw = props.Draw
	local glyphText = props.Icon
	if draw then
		draw(holder)
	elseif glyphText and string.find(glyphText, "rbxasset", 1, true) == 1 then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.Size = UDim2.fromScale(1, 1)
		img.Image = glyphText
		img.ImageColor3 = props.IconColor or C.White
		img.ScaleType = Enum.ScaleType.Fit
		img.ZIndex = z
		img.Parent = holder
		icon = img
	elseif glyphText then
		icon = Kit.text({
			Name = "Glyph",
			Text = glyphText,
			Font = props.IconFont or (if glyphText == Kit.ROBUX then Kit.Fonts.Robux else Kit.Fonts.Title),
			TextSize = iconSize - 4,
			Color = props.IconColor or C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			Outline = true,
			ZIndex = z,
			Parent = holder,
		})
	end

	local label: TextLabel? = nil
	if tagged then
		-- white on the dark tag reads at 14 px without a stroke; the tag follows the text's width
		local tag = Kit.frame({
			Name = "LabelTag",
			Color = C.Carbon,
			Size = UDim2.fromOffset(size, tagH),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.new(0.5, 0, 1, lip), -- centred on the button's bottom edge
			Radius = 6,
			ZIndex = z + 1,
			Parent = b,
		})
		Kit.stroke(tag, C.Outline, 2, 0)
		local caption = Kit.text({
			Name = "Label",
			Text = labelText,
			Font = Kit.Fonts.Title,
			TextSize = labelSize,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = z + 2,
			Parent = tag,
		})
		local function fitTag()
			-- digits measured as 0s, so a ticking number doesn't make the tag jitter in width
			local shape = string.gsub(caption.Text, "%d", "0")
			tag.Size = UDim2.fromOffset(even(textWidth(shape, labelSize) + 10), tagH)
		end
		fitTag()
		caption:GetPropertyChangedSignal("Text"):Connect(fitTag)
		label = caption
	elseif hasLabel then
		label = Kit.text({
			Name = "Label",
			Text = labelText,
			Font = Kit.Fonts.Title,
			TextSize = labelSize,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 24, 0, 24),
			Position = UDim2.new(0, -12, 1, -12), -- centred on the face's bottom edge
			Outline = true,
			ZIndex = z + 1,
			Parent = b,
		})
	end

	local badgeH = even(props.BadgeSize or 26)
	local badgeOut = math.floor(badgeH * 0.4) -- px the badge reaches past the top-right corner
	local badgeTs = if badgeH >= 26 then 16 else MIN_TEXT
	local badge = Kit.frame({
		Name = "Badge",
		Color = C.Red,
		Size = UDim2.fromOffset(badgeH, badgeH),
		Position = UDim2.new(1, -(badgeH - badgeOut), 0, -badgeOut),
		Radius = math.floor(badgeH / 2),
		ZIndex = z + 2,
		Parent = b,
	})
	Kit.stroke(badge, C.Outline, 2, 0)
	badge.Visible = false
	local badgeText = Kit.text({
		Name = "Count",
		Font = Kit.Fonts.Title,
		TextSize = badgeTs,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = z + 3,
		Parent = badge,
	})
	local function setBadge(v: (string | number)?)
		local s = ""
		if type(v) == "number" then
			if v > 0 then
				s = if v > 99 then "99+" else tostring(math.floor(v))
			end
		elseif type(v) == "string" then
			s = v
		end
		if s == "" then
			badge.Visible = false
			return
		end
		local bw = math.max(badgeH, even(textWidth(s, badgeTs) + 12))
		badge.Size = UDim2.fromOffset(bw, badgeH)
		badge.Position = UDim2.new(1, -(bw - badgeOut), 0, -badgeOut)
		badgeText.Text = s
		badge.Visible = true
	end
	setBadge(props.Badge)
	b.Parent = props.Parent
	return { button = b, holder = holder, icon = icon, label = label, badge = badge, setBadge = setBadge }
end

------------------------------------------------------------------------------------------------
-- Racing pieces (2026-12-02, the owner: "more of a racing vibe ... still the same roblox vibe but
-- more F1 tech"). Kerbs, chequers, raked plates, livery slashes, chevrons, position plates and
-- start lamps: bright toy-like trim on the same chunky look.
--
-- Every slant is a rotated Frame inside an UNROTATED ClipsDescendants Frame (Kit.rakeClip). It
-- clips correctly only while neither the clip nor any ancestor is rotated or a CanvasGroup.
-- ClipsDescendants clips to a rectangle, not to a UICorner: keep every clip clear of rounded
-- corners (or give the plate being clipped its own UICorner). A slash runs 2-3x the clip's height
-- so its ends never show; only its long edges (and their UIStroke) do. Cutters paint over a FLAT
-- face only (Kit.flatLip), never over Kit.bevel or a shade gradient. Build these once per window
-- or HUD; never rebuild them per frame. No text is ever rotated, and none of this goes on a Robux
-- surface (Kit.robuxButton / Kit.robuxPill refuse it with a warning).

local RAKE = 20 -- degrees, a "/" lean
local TAN = math.tan(math.rad(RAKE))
local COS = math.cos(math.rad(RAKE))
local KERB_H, KERB_PITCH, KERB_BAR = 10, 32, 16
local SLASH_PITCH = 18 -- trailing slashes: 16 px after the rake, then every 18 px
local CLIP_L, CLIP_R = 16, 76 -- a plate's rake clip: px left and right of the rake
local CAP_L = 14 -- an end-cap's rake clip starts this far left of its rake

Kit.RAKE = RAKE
Kit.KERB_H = KERB_H
Kit.KERB_PITCH = KERB_PITCH
Kit.KERB_BAR = KERB_BAR

local function scaled(c: Color3, k: number): Color3
	return Color3.new(c.R * k, c.G * k, c.B * k)
end

local function cornerOf(gui: Instance): number
	local c = gui:FindFirstChildOfClass("UICorner") :: UICorner?
	if c then
		return c.CornerRadius.Offset
	end
	return 0
end

-- The gui's width in design px (its offset, or AbsoluteSize over the UIScales it draws under);
-- 0 while it is not laid out yet.
local function designWidth(gui: GuiObject): number
	local s = gui.Size.X
	local auto = gui.AutomaticSize
	if s.Scale == 0 and s.Offset > 0 and auto ~= Enum.AutomaticSize.X and auto ~= Enum.AutomaticSize.XY then
		return s.Offset
	end
	local w = gui.AbsoluteSize.X
	if w <= 0 then
		return 0
	end
	return w / drawScale(gui)
end

local function onRobux(gui: Instance?): boolean
	local node = gui
	while node and not node:IsA("LayerCollector") do
		if node:GetAttribute(ROBUX_ATTR) then
			return true
		end
		node = node.Parent
	end
	return false
end

-- Racing trim on a Robux surface: warn and hide it (Robux stays plain and still).
local function refuseRobux(target: Instance?, piece: GuiObject, what: string): boolean
	if onRobux(target) then
		warn(("Kit.%s: no racing trim on a Robux surface"):format(what))
		piece.Visible = false
		return true
	end
	return false
end

local function blankFrame(name: string, z: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.ZIndex = z
	return f
end

-- An unrotated, transparent clip for slashes (ClipsDescendants). Keep it clear of rounded corners.
function Kit.rakeClip(parent: Instance, position: UDim2, size: UDim2, zIndex: number?): Frame
	local f = blankFrame("RakeClip", zIndex or 1)
	f.ClipsDescendants = true
	f.Position = position
	f.Size = size
	f.Parent = parent
	return f
end

export type SlashProps = {
	Height: number?, -- the clip's height in px (default: read from the clip)
	Stroke: number?, -- solid outline px on its long edges (default 0: none)
	ZIndex: number?, -- default clip.ZIndex + 1
	Name: string?,
}

-- A raked bar inside a rake clip: its left edge crosses x (px in the clip) at the clip's vertical
-- middle and leans "/" at Kit.RAKE; it runs well past the clip's top and bottom. Rotation turns a
-- gui about its centre, so the box is placed by its centre (AnchorPoint stays 0: Kit.crisp keeps
-- its width).
function Kit.slash(clip: GuiObject, x: number, width: number, color: Color3, props: SlashProps?): Frame
	local p: SlashProps = props or {}
	local h = p.Height or localHeight(clip)
	local w = math.max(1, math.round(width))
	local tall = math.round(h * 2 + w * 0.4 + 12)
	local f = Instance.new("Frame")
	f.Name = p.Name or "Slash"
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.Size = UDim2.fromOffset(w, tall)
	f.Position = UDim2.new(0, math.round(x + w / (2 * COS) - w / 2), 0.5, -math.floor(tall / 2))
	f.Rotation = RAKE
	f.ZIndex = p.ZIndex or (clip.ZIndex + 1)
	local stroke = p.Stroke or 0
	if stroke > 0 then
		Kit.stroke(f, C.Outline, stroke, 0)
	end
	f.Parent = clip
	return f
end

-- Fills a clip with slashes every `pitch` px from x0 (kerb bars, twill lines), adding more if the
-- clip grows (never rebuilt, never removed).
local function stripes(clip: Frame, h: number, x0: number, pitch: number, barW: number, color: Color3, knownW: number?, hint: number?)
	local made = 0
	local function cover(w: number)
		local need = math.ceil((w - x0 + h * TAN) / pitch) + 2
		while made < need do
			Kit.slash(clip, x0 + made * pitch, barW, color, { Height = h, Name = "Bar" })
			made += 1
		end
	end
	if knownW then
		cover(knownW)
		return
	end
	local function measure()
		cover(designWidth(clip))
	end
	cover(hint or 0) -- the expected width, before the clip is laid out
	measure()
	clip:GetPropertyChangedSignal("AbsoluteSize"):Connect(measure)
end

export type KerbProps = {
	X: number?, -- left px (default 0)
	Bar: Color3?, -- the bars (default Colors.KerbRed; a team colour for a team kerb)
	Base: Color3?, -- under the bars (default Colors.KerbWhite)
	Pitch: number?, -- bar pitch px (default Kit.KERB_PITCH, 32)
	BarWidth: number?, -- default Kit.KERB_BAR, 16
	ZIndex: number?, -- default parent.ZIndex + 1
	Name: string?,
}

-- A kerb strip at y: KerbWhite with KerbRed bars 16 px wide every 32 px, raked at Kit.RAKE and
-- clipped. Height h (default Kit.KERB_H, 10); width px, or nil to span the parent from X to its
-- right edge (bars are added if it grows). Straight edges only: keep it off rounded corners.
function Kit.kerb(parent: GuiObject, y: number, h: number?, width: number?, props: KerbProps?): Frame
	local p: KerbProps = props or {}
	local kh = math.max(2, math.round(h or KERB_H))
	local x = math.round(p.X or 0)
	local size = if width then UDim2.fromOffset(math.round(width), kh) else UDim2.new(1, -x, 0, kh)
	local clip = Kit.rakeClip(parent, UDim2.fromOffset(x, math.round(y)), size, p.ZIndex or (parent.ZIndex + 1))
	clip.Name = p.Name or "Kerb"
	clip.BackgroundTransparency = 0
	clip.BackgroundColor3 = p.Base or C.KerbWhite
	local pitch = p.Pitch or KERB_PITCH
	stripes(clip, kh, -pitch, pitch, p.BarWidth or KERB_BAR, p.Bar or C.KerbRed, if width then math.round(width) else nil, designWidth(parent) - x)
	refuseRobux(parent, clip, "kerb")
	return clip
end

export type KerbTapeProps = {
	Height: number?, -- default 8
	Pitch: number?, -- default 24
	BarWidth: number?, -- default 12
	Bar: Color3?,
	Base: Color3?,
	ZIndex: number?, -- default parent.ZIndex + 2
	Name: string?,
}

-- A small rounded kerb (8 px, radius 3, 2 px outline) w px long, centred on the line y: lay it
-- across a panel's edge. The bars stop 3 px short of the rounded ends.
function Kit.kerbTape(parent: GuiObject, x: number, y: number, w: number, props: KerbTapeProps?): Frame
	local p: KerbTapeProps = props or {}
	local h = even(p.Height or 8)
	local width = math.round(w)
	local holder = Kit.frame({
		Name = p.Name or "KerbTape",
		Color = p.Base or C.KerbWhite,
		Size = UDim2.fromOffset(width, h),
		Position = UDim2.fromOffset(math.round(x), math.round(y - h / 2)),
		Radius = 3,
		ZIndex = p.ZIndex or (parent.ZIndex + 2),
	})
	local edge = Kit.stroke(holder, C.Outline, 2, 0)
	edge.Name = "Edge"
	local inner = Kit.rakeClip(holder, UDim2.fromOffset(3, 0), UDim2.new(1, -6, 1, 0), holder.ZIndex + 1)
	local pitch = p.Pitch or 24
	stripes(inner, h, -pitch, pitch, p.BarWidth or 12, p.Bar or C.KerbRed, width - 6)
	holder.Parent = parent
	refuseRobux(parent, holder, "kerbTape")
	return holder
end

export type ChequerProps = {
	Name: string?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	LayoutOrder: number?,
	ZIndex: number?, -- default 2
	Stroke: number?, -- outline px round the whole flag (default 2; 0 for none)
}

-- A chequered strip: cols x rows squares of `size` px, alternating White (top-left) and Ink.
function Kit.chequer(parent: Instance?, cols: number, rows: number, size: number, props: ChequerProps?): Frame
	local p: ChequerProps = props or {}
	local s = math.max(2, math.round(size))
	local f = Instance.new("Frame")
	f.Name = p.Name or "Chequer"
	f.BackgroundColor3 = C.White
	f.BorderSizePixel = 0
	f.Size = UDim2.fromOffset(cols * s, rows * s)
	f.Position = p.Position or UDim2.new()
	f.AnchorPoint = p.AnchorPoint or Vector2.zero
	f.LayoutOrder = p.LayoutOrder or 0
	f.ZIndex = p.ZIndex or 2
	local stroke = p.Stroke or 2
	if stroke > 0 then
		local edge = Kit.stroke(f, C.Outline, stroke, 0)
		edge.Name = "Edge"
	end
	for r = 0, rows - 1 do
		for c = 0, cols - 1 do
			if (r + c) % 2 == 1 then
				local sq = Instance.new("Frame")
				sq.Name = "Sq"
				sq.BackgroundColor3 = C.Ink
				sq.BorderSizePixel = 0
				sq.Position = UDim2.fromOffset(c * s, r * s)
				sq.Size = UDim2.fromOffset(s, s)
				sq.ZIndex = f.ZIndex + 1
				sq.Parent = f
			end
		end
	end
	f.Parent = parent
	return f
end

-- A team's livery as Config/Teams stores it (hex strings).
export type TeamLivery = { primary: string, secondary: string, accent: string }

function Kit.teamColors(team: TeamLivery): (Color3, Color3, Color3)
	return Color3.fromHex(team.primary), Color3.fromHex(team.secondary), Color3.fromHex(team.accent)
end

-- The colour a team's marks (chevrons) take on a white button: the primary, or for a light
-- primary (Silver) the accent if it reads on white, else grey.
function Kit.teamMark(team: TeamLivery): Color3
	local primary, _, accent = Kit.teamColors(team)
	if not isLightFill(primary) then
		return primary
	end
	if not isLightFill(accent) and luma(accent) < 0.62 then
		return accent
	end
	return C.Disabled
end

export type LiveryProps = {
	Width: number?, -- clip width (default 68)
	Height: number?, -- clip height from Top (default: card height - 50, at least 24); stop it above the motto and buttons
	Right: number?, -- px from the card's right edge (default: its corner radius + 2, clear of the corner)
	Top: number?, -- default 0
	Fill: Color3?, -- the card fill under the slashes (default card.BackgroundColor3)
	Stroke: boolean?, -- force the 2 px outline on or off (default: only on a slash within 40 luminance of the fill)
	ZIndex: number?, -- default card.ZIndex + 1
}

-- Two raked livery slashes in a card's upper-right: the team's secondary (14 px) and accent
-- (7 px), 6 px apart. Returns the clip ("Livery"; children "Secondary" and "Accent").
function Kit.livery(card: GuiObject, team: TeamLivery, props: LiveryProps?): Frame
	local p: LiveryProps = props or {}
	local _, secondary, accent = Kit.teamColors(team)
	local w = math.round(p.Width or 68)
	local h = math.round(p.Height or math.max(24, localHeight(card) - 50))
	local right = math.round(p.Right or (cornerOf(card) + 2))
	local clip = Kit.rakeClip(card, UDim2.new(1, -(right + w), 0, math.round(p.Top or 0)), UDim2.fromOffset(w, h), p.ZIndex or (card.ZIndex + 1))
	clip.Name = "Livery"
	local fill = p.Fill or card.BackgroundColor3
	local force = p.Stroke
	local function strokeFor(c: Color3): number
		if force ~= nil then
			return if force then 2 else 0
		end
		return if math.abs(luma(c) - luma(fill)) * 255 < 40 then 2 else 0
	end
	local w1, gap, w2 = 14, 6, 7
	local span = (w1 + w2) / COS + gap
	local x0 = math.floor((w - span) / 2)
	Kit.slash(clip, x0, w1, secondary, { Height = h, Stroke = strokeFor(secondary), Name = "Secondary" })
	Kit.slash(clip, x0 + math.round(w1 / COS) + gap, w2, accent, { Height = h, Stroke = strokeFor(accent), Name = "Accent" })
	refuseRobux(card, clip, "livery")
	return clip
end

export type ChevronProps = {
	Name: string?,
	Pitch: number?, -- px between marks (default size + 2)
	ZIndex: number?, -- default parent.ZIndex + 1
}

-- n ">" speed marks (default 3) in `color` (default White): each two 4 px round-ended bars
-- `size` px long (default 10), turned +40 and -40 degrees about their right ends. (x, y) is the
-- top-left of the returned box (about (n - 1) * pitch + 0.77 * size + 4 wide, 1.29 * size + 4
-- tall). Never on a Robux surface.
function Kit.chevrons(parent: GuiObject, x: number, y: number, n: number?, color: Color3?, size: number?, props: ChevronProps?): Frame
	local p: ChevronProps = props or {}
	local count = math.max(1, n or 3)
	local len = math.max(4, math.round(size or 10))
	local pitch = p.Pitch or (len + 2)
	local ang = math.rad(40)
	local reachX, reachY = len * math.cos(ang), len * math.sin(ang)
	local boxW = even((count - 1) * pitch + reachX + 4)
	local boxH = even(2 * reachY + 4)
	local box = blankFrame(p.Name or "Chevrons", p.ZIndex or (parent.ZIndex + 1))
	box.Size = UDim2.fromOffset(boxW, boxH)
	box.Position = UDim2.fromOffset(math.round(x), math.round(y))
	local fill = color or C.White
	for i = 0, count - 1 do
		local tipX, tipY = i * pitch + reachX + 2, boxH / 2
		for _, sign in { 1, -1 } do
			local cx = tipX - (len / 2) * math.cos(ang)
			local cy = tipY - sign * (len / 2) * math.sin(ang)
			local bar = Instance.new("Frame")
			bar.Name = "Bar"
			bar.BackgroundColor3 = fill
			bar.BorderSizePixel = 0
			bar.Size = UDim2.fromOffset(len, 4)
			bar.Position = UDim2.fromOffset(cx - len / 2, cy - 2)
			bar.Rotation = 40 * sign
			bar.ZIndex = box.ZIndex + 1
			Kit.corner(bar, 2)
			bar.Parent = box
		end
	end
	box.Parent = parent
	refuseRobux(parent, box, "chevrons")
	return box
end

export type SlashSpec = { Color: Color3, Width: number? } -- Width default 7
export type ChequerSpec = { cols: number, rows: number, size: number? } -- size default 10

export type RakedPlateProps = {
	Name: string?,
	Height: number?, -- band height from the panel's top (default: the whole panel)
	PanelWidth: number?, -- design px (default: the panel's offset width, if it has one)
	PanelHeight: number?, -- design px (default: the panel's height)
	Radius: number?, -- the panel's corner radius (default: its UICorner)
	PanelColor: Color3?, -- the cutter's colour (default panel.BackgroundColor3)
	SquareBottom: boolean?, -- the panel's bottom corners are square (a window header)
	Lip: number?, -- whole-panel plates: flat face plus a hard lip this tall (4 or 6) along the bottom
	Stroke: number?, -- rake-edge outline px (default 3; 2 on bands under 30 px)
	Gloss: boolean?, -- the window header's gloss on the plate
	Slash: Color3?, -- one trailing slash (7 px)
	Slashes: { SlashSpec }?, -- several trailing slashes, 18 px apart
	TwillEnd: (boolean | number)?, -- Carbon with twill: true = from the rake to the right edge; a number = an end-cap that wide with its own raked left edge
	Chequer: ChequerSpec?, -- in the twill end (or at the right end without one)
	ChequerRight: number?, -- px from the panel's right edge to the chequer (default 12)
	ZIndex: number?, -- default panel.ZIndex + 1
}

export type RakedPlate = {
	root: Frame, -- holds every piece (band-sized, over the panel)
	plate: Frame, -- the flat colour plate
	face: Frame, -- unrotated box over the plate, left of the rake: put the text here
	cap: Frame?, -- the twill end (hide it on a narrow panel)
	chequer: Frame?,
	slashes: { Frame },
	setColor: (color: Color3) -> (),
	setPanelColor: (color: Color3) -> (),
	setWidth: (width: number) -> (), -- move the rake (the plate's text changed)
	setCapWidth: (width: number) -> (), -- a numeric TwillEnd: resize the end-cap
}

-- A flat-colour plate from the panel's left edge whose right edge is raked at Kit.RAKE: a cutter
-- in the panel colour with a 2-3 px outline paints the rest of it away. `width` is where the rake
-- crosses the band's middle. The plate carries the panel's corner radius, so it matches the
-- panel's rounded left corners. Text goes in the returned `face`.
function Kit.rakedPlate(panel: GuiObject, color: Color3, width: number, props: RakedPlateProps?): RakedPlate
	local p: RakedPlateProps = props or {}
	local panelH = math.round(p.PanelHeight or localHeight(panel))
	local bandH = math.round(math.min(p.Height or panelH, panelH))
	local whole = bandH >= panelH
	local radius = math.round(p.Radius or cornerOf(panel))
	local lip = if whole then math.round(p.Lip or 0) else 0
	local faceH = bandH - lip
	local stroke = p.Stroke or (if bandH >= 30 then 3 else 2)
	local panelColor = p.PanelColor or panel.BackgroundColor3
	local z = p.ZIndex or (panel.ZIndex + 1)
	local roundBottom = whole and not p.SquareBottom
	local twill = p.TwillEnd
	local fullCap = twill == true
	local panelW = p.PanelWidth or (if panel.Size.X.Scale == 0 and panel.Size.X.Offset > 0 then panel.Size.X.Offset else nil)
	local W = math.round(width)

	local root = blankFrame(p.Name or "RakedPlate", z)
	root.Size = UDim2.new(1, 0, 0, bandH)
	root.Parent = panel
	if lip > 0 then
		Kit.flatLip(panel, lip)
	end

	-- the plate: flat colour, the panel's corner radius, squared where the panel is square
	local plate = Kit.frame({ Name = "Plate", Color = color, Size = UDim2.fromOffset(W + 60, bandH), Radius = radius, ZIndex = z + 1, Parent = root })
	local square: Frame? = nil
	if radius > 0 and not roundBottom then
		local sh = math.min(radius, math.floor(bandH / 2))
		square = Kit.frame({
			Name = "Square",
			Color = color,
			Radius = 0,
			Size = UDim2.new(1, 0, 0, sh),
			Position = UDim2.new(0, 0, 1, -sh),
			ZIndex = z + 1,
			Parent = plate,
		})
	end
	if lip > 0 then
		Kit.flatLip(plate, lip)
	end
	local gloss: Frame? = nil
	if p.Gloss then
		gloss = Kit.frame({
			Name = "Gloss",
			Color = C.White,
			Transparency = 0.84,
			Size = UDim2.fromOffset(W + 40, math.floor(bandH * 0.36)),
			Position = UDim2.fromOffset(8, 5),
			Radius = math.floor(bandH * 0.18),
			ZIndex = z + 2,
			Parent = plate,
		})
	end

	-- the cutter: the panel colour over everything right of the rake (a full twill end is its own)
	local cutClip: Frame? = nil
	local cutter: Frame? = nil
	local lipStrip: Frame? = nil
	if not fullCap then
		local cw = CLIP_L + CLIP_R
		local clip = Kit.rakeClip(root, UDim2.fromOffset(W - CLIP_L, 0), UDim2.fromOffset(cw, faceH), z + 3)
		cutter = Kit.slash(clip, CLIP_L, cw + faceH, panelColor, { Height = faceH, Stroke = stroke, Name = "Cutter" })
		cutClip = clip
		if lip > 0 then
			-- the panel's own lip, right of the rake, over the plate's lip
			local x0 = math.round(W - faceH / 2 * TAN)
			lipStrip = Kit.frame({
				Name = "LipStrip",
				Color = scaled(panelColor, LIP_SHADE),
				Radius = 0,
				Size = UDim2.fromOffset(W + 62 - x0, lip),
				Position = UDim2.fromOffset(x0, faceH),
				ZIndex = z + 3,
				Parent = root,
			})
		end
	end

	-- the Carbon and twill end
	local cap: Frame? = nil
	local chequer: Frame? = nil
	local capPlace: ((UDim) -> ())? = nil
	if twill then
		local box = blankFrame("TwillEnd", z + 4)
		box.Size = UDim2.fromScale(1, 1)
		box.Parent = root
		local fillIn = math.ceil(bandH / 2 * TAN) + 2 -- the fill starts right of the rake's top
		local fill = Kit.frame({ Name = "Fill", Color = C.Carbon, Radius = radius, ZIndex = z + 4, Parent = box })
		if radius > 0 and not roundBottom then
			local sh = math.min(radius, math.floor(bandH / 2))
			Kit.frame({ Name = "Square", Color = C.Carbon, Radius = 0, Size = UDim2.new(1, 0, 0, sh), Position = UDim2.new(0, 0, 1, -sh), ZIndex = z + 4, Parent = fill })
		end
		local ccW = CAP_L + fillIn + radius + 2
		local cClip = Kit.rakeClip(box, UDim2.new(), UDim2.fromOffset(ccW, bandH), z + 5)
		Kit.slash(cClip, CAP_L, ccW + bandH, C.Carbon, { Height = bandH, Stroke = stroke, Name = "Cutter" })
		local tClip = Kit.rakeClip(box, UDim2.new(), UDim2.fromOffset(0, bandH), z + 6)
		tClip.Name = "Twill"
		stripes(tClip, bandH, CAP_L + 5, 10, 4, C.Twill, nil, if fullCap then (panelW or 0) - W else math.round(twill :: number))
		capPlace = function(left: UDim)
			fill.Position = UDim2.new(left.Scale, left.Offset + fillIn, 0, 0)
			fill.Size = UDim2.new(1 - left.Scale, -(left.Offset + fillIn), 0, bandH)
			cClip.Position = UDim2.new(left.Scale, left.Offset - CAP_L, 0, 0)
			tClip.Position = UDim2.new(left.Scale, left.Offset - CAP_L, 0, 0)
			tClip.Size = UDim2.new(1 - left.Scale, -(left.Offset - CAP_L) - math.max(radius, 1), 0, bandH)
		end
		if fullCap then
			capPlace(UDim.new(0, W))
		else
			capPlace(UDim.new(1, -math.round(twill :: number)))
		end
		cap = box
	end
	local spec = p.Chequer
	if spec then
		local s = spec.size or 10
		local cqW, cqH = spec.cols * s, spec.rows * s
		chequer = Kit.chequer(cap or root, spec.cols, spec.rows, s, {
			Position = UDim2.new(1, -(math.round(p.ChequerRight or 12) + cqW), 0, math.floor((faceH - cqH) / 2)),
			ZIndex = z + 7,
		})
	end

	-- trailing slashes, over the cutter and the twill
	local slashes: { Frame } = {}
	local specs: { SlashSpec } = p.Slashes or {}
	local one = p.Slash
	if one and #specs == 0 then
		specs = { { Color = one } }
	end
	local slashClip: Frame? = nil
	if #specs > 0 then
		local clip = Kit.rakeClip(root, UDim2.fromOffset(W - CLIP_L, 0), UDim2.fromOffset(CLIP_L + CLIP_R, faceH), z + 8)
		for i, sp in specs do
			table.insert(slashes, Kit.slash(clip, CLIP_L + 16 + (i - 1) * SLASH_PITCH, sp.Width or 7, sp.Color, { Height = faceH, Stroke = 2, Name = "Slash" .. i }))
		end
		slashClip = clip
	end

	local faceIn = math.ceil(faceH / 2 * TAN) + 4
	local face = blankFrame("Face", z + 9)
	face.Size = UDim2.fromOffset(W - faceIn, faceH)
	face.Parent = root

	-- keep the plate and its clips clear of the panel's right corners
	local function clampW(w: number): number
		if panelW then
			return math.min(w, panelW - radius - CLIP_R - 1)
		end
		return w
	end

	local function setWidth(width2: number)
		W = math.round(clampW(width2))
		plate.Size = UDim2.fromOffset(W + 60, bandH)
		local g = gloss
		if g then
			g.Size = UDim2.fromOffset(W + 40, g.Size.Y.Offset)
		end
		local cc = cutClip
		if cc then
			cc.Position = UDim2.fromOffset(W - CLIP_L, 0)
		end
		local ls = lipStrip
		if ls then
			local x0 = math.round(W - faceH / 2 * TAN)
			ls.Position = UDim2.fromOffset(x0, faceH)
			ls.Size = UDim2.fromOffset(W + 62 - x0, lip)
		end
		local sc = slashClip
		if sc then
			sc.Position = UDim2.fromOffset(W - CLIP_L, 0)
		end
		face.Size = UDim2.fromOffset(W - faceIn, faceH)
		local place = capPlace
		if fullCap and place then
			place(UDim.new(0, W))
		end
	end
	if W ~= clampW(W) then
		setWidth(W)
	end

	refuseRobux(panel, root, "rakedPlate")
	return {
		root = root,
		plate = plate,
		face = face,
		cap = cap,
		chequer = chequer,
		slashes = slashes,
		setColor = function(c: Color3)
			plate.BackgroundColor3 = c
			local sq = square
			if sq then
				sq.BackgroundColor3 = c
			end
		end,
		setPanelColor = function(c: Color3)
			local cut = cutter
			if cut then
				cut.BackgroundColor3 = c
			end
			local ls = lipStrip
			if ls then
				ls.BackgroundColor3 = scaled(c, LIP_SHADE)
			end
		end,
		setWidth = setWidth,
		setCapWidth = function(w: number)
			local place = capPlace
			if place and not fullCap then
				place(UDim.new(1, -math.round(w)))
			end
		end,
	}
end

export type PositionPlateProps = {
	Name: string?,
	Width: number?, -- default 30
	Radius: number?, -- the row's corner radius (default: its UICorner)
	TextSize: number?, -- default 16
	ZIndex: number?, -- default row.ZIndex + 1
}

export type PositionPlate = {
	root: Frame,
	label: TextLabel,
	setPosition: (pos: number) -> (),
}

-- Plate colour for a race position: gold, silver, bronze, then white. All take Ink text.
function Kit.positionColor(pos: number): Color3
	if pos == 1 then
		return C.PosGold
	elseif pos == 2 then
		return C.PosSilver
	elseif pos == 3 then
		return C.PosBronze
	end
	return C.White
end

-- The position plate at the left end of a tower row: full row height, the row's rounded left
-- corners, a 2 px outline rule on its right, the number in Ink FredokaOne.
function Kit.positionPlate(row: GuiObject, pos: number, props: PositionPlateProps?): PositionPlate
	local p: PositionPlateProps = props or {}
	local w = even(p.Width or 30)
	local radius = math.round(p.Radius or cornerOf(row))
	local z = p.ZIndex or (row.ZIndex + 1)
	local fill = Kit.positionColor(pos)
	local root = Kit.frame({ Name = p.Name or "Position", Color = fill, Size = UDim2.new(0, w, 1, 0), Radius = radius, ZIndex = z, Parent = row })
	local square: Frame? = nil
	if radius > 0 then
		square = Kit.frame({ Name = "Square", Color = fill, Radius = 0, Size = UDim2.new(0, radius, 1, 0), Position = UDim2.new(1, -radius, 0, 0), ZIndex = z, Parent = root })
	end
	Kit.frame({ Name = "Rule", Color = C.Outline, Radius = 0, Size = UDim2.new(0, 2, 1, 0), Position = UDim2.fromScale(1, 0), ZIndex = z + 1, Parent = root })
	local label = Kit.text({
		Name = "Number",
		Text = tostring(pos),
		Font = Kit.Fonts.Title,
		TextSize = p.TextSize or 16,
		Color = C.Ink,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = z + 2,
		Parent = root,
	})
	local function setPosition(n: number)
		local c = Kit.positionColor(n)
		root.BackgroundColor3 = c
		local sq = square
		if sq then
			sq.BackgroundColor3 = c
		end
		label.Text = tostring(n)
	end
	return { root = root, label = label, setPosition = setPosition }
end

export type PillProps = {
	Name: string?,
	Height: number?, -- default 22
	TextSize: number?, -- default 16
	Font: Font?, -- default Fonts.Title
	TextColor: Color3?, -- default Kit.inkOn(fill)
	PadX: number?, -- default 8
	MinWidth: number?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	LayoutOrder: number?,
	ZIndex: number?, -- default 2
}

export type Pill = {
	root: Frame,
	label: TextLabel,
	setText: (text: string) -> (),
	setColor: (fill: Color3) -> (),
}

-- A small rounded tag (2 px outline) sized to its text in whole pixels: lap deltas in the sector
-- colours, the purple BEST tag. Not for prices (Kit.robuxPill).
function Kit.pill(parent: Instance?, text: string, fill: Color3, props: PillProps?): Pill
	local p: PillProps = props or {}
	local h = even(p.Height or 22)
	local ts = textSize(p.TextSize or 16)
	local font = p.Font or Kit.Fonts.Title
	local padX = p.PadX or 8
	local root = Kit.frame({
		Name = p.Name or "Pill",
		Color = fill,
		Size = UDim2.fromOffset(h * 2, h),
		Position = p.Position,
		AnchorPoint = p.AnchorPoint,
		Radius = math.floor(h / 2),
		LayoutOrder = p.LayoutOrder,
		ZIndex = p.ZIndex or 2,
	})
	local edge = Kit.stroke(root, C.Outline, 2, 0)
	edge.Name = "Edge"
	local fixedInk = p.TextColor
	local label = Kit.text({
		Name = "Label",
		Font = font,
		TextSize = ts,
		Color = fixedInk or Kit.inkOn(fill, ts),
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Outline = true,
		ZIndex = root.ZIndex + 1,
		Parent = root,
	})
	local measure = measureFont(font)
	local function setText(s: string)
		label.Text = s
		local tw = math.ceil(TextService:GetTextSize(s, ts, measure, Vector2.new(4096, 4096)).X)
		root.Size = UDim2.fromOffset(even(math.max(p.MinWidth or 0, tw + 2 + padX * 2)), h)
	end
	setText(text)
	root.Parent = parent
	return {
		root = root,
		label = label,
		setText = setText,
		setColor = function(c: Color3)
			root.BackgroundColor3 = c
			if not fixedInk then
				label.TextColor3 = Kit.inkOn(c, ts)
			end
		end,
	}
end

export type LampProps = {
	Name: string?,
	Position: UDim2?,
	AnchorPoint: Vector2?,
	LayoutOrder: number?,
	ZIndex: number?, -- default 2
	Border: number?, -- outline px (default 2)
	OffColor: Color3?, -- unlit fill (default LampOff; LampDim for small lamps on a dark chip)
}

export type Lamp = {
	root: Frame,
	glint: Frame,
	setOn: (on: boolean) -> (),
}

-- A start-light bulb: a d px circle (even) in LampOn or LampOff with a solid outline and a soft
-- top-lighter shade; lit, it shows a LampGlint dot (d x 0.28) at its top-left.
function Kit.lamp(parent: Instance?, d: number, on: boolean?, props: LampProps?): Lamp
	local p: LampProps = props or {}
	local size = even(d)
	local off = p.OffColor or C.LampOff
	local f = Kit.frame({
		Name = p.Name or "Lamp",
		Color = if on then C.LampOn else off,
		Size = UDim2.fromOffset(size, size),
		Position = p.Position,
		AnchorPoint = p.AnchorPoint,
		Radius = 0,
		LayoutOrder = p.LayoutOrder,
		ZIndex = p.ZIndex or 2,
	})
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(0.5, 0)
	round.Parent = f
	local edge = Kit.stroke(f, C.Outline, p.Border or 2, 0)
	edge.Name = "Edge"
	local shade = Kit.gradient(f, grey(1), grey(0.8), 90)
	shade.Name = "Shade"
	local g = math.max(2, math.round(size * 0.28))
	local glint = Kit.frame({
		Name = "Glint",
		Color = C.LampGlint,
		Size = UDim2.fromOffset(g, g),
		Position = UDim2.fromOffset(math.round(size * 0.2), math.round(size * 0.16)),
		Radius = 0,
		ZIndex = f.ZIndex + 1,
		Parent = f,
	})
	local dot = Instance.new("UICorner")
	dot.CornerRadius = UDim.new(0.5, 0)
	dot.Parent = glint
	glint.Visible = on == true
	f.Parent = parent
	return {
		root = f,
		glint = glint,
		setOn = function(v: boolean)
			f.BackgroundColor3 = if v then C.LampOn else off
			glint.Visible = v
		end,
	}
end

export type StartLampsProps = {
	Name: string?,
	Size: number?, -- lamp px (default 12)
	Gap: number?, -- px between lamps (default 5; the outlines sit in it)
	Border: number?, -- lamp outline px (default 2)
	OffColor: Color3?, -- unlit fill (Kit.lamp's OffColor)
	Position: UDim2?,
	AnchorPoint: Vector2?,
	LayoutOrder: number?,
	ZIndex: number?, -- default 2
}

export type StartLamps = {
	root: Frame, -- n * Size + (n - 1) * Gap wide, Size tall
	lamps: { Lamp },
	setLit: (k: number) -> (), -- light the first k (clamped to 0..n)
}

-- A row of n start lamps (default 5), left to right, all dark.
function Kit.startLamps(parent: Instance?, n: number?, props: StartLampsProps?): StartLamps
	local p: StartLampsProps = props or {}
	local count = math.max(1, n or 5)
	local d = even(p.Size or 12)
	local gap = math.round(p.Gap or 5)
	local root = blankFrame(p.Name or "StartLamps", p.ZIndex or 2)
	root.Size = UDim2.fromOffset(count * d + (count - 1) * gap, d)
	root.Position = p.Position or UDim2.new()
	root.AnchorPoint = p.AnchorPoint or Vector2.zero
	root.LayoutOrder = p.LayoutOrder or 0
	local layout = Kit.list(root, gap, true)
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	local lamps: { Lamp } = {}
	for i = 1, count do
		lamps[i] = Kit.lamp(root, d, false, { Name = "Lamp" .. i, LayoutOrder = i, ZIndex = root.ZIndex + 1, Border = p.Border, OffColor = p.OffColor })
	end
	local lit = 0
	local function setLit(k: number)
		local m = math.clamp(math.floor(k), 0, count)
		if m == lit then
			return
		end
		lit = m
		for i, lamp in lamps do
			lamp.setOn(i <= m)
		end
	end
	root.Parent = parent
	return { root = root, lamps = lamps, setLit = setLit }
end

-- How many of n countdown lamps are lit with secondsLeft to go: none while more than n minutes
-- remain, then one more each minute (5 lamps: 1 from 5:00, all 5 in the last minute).
function Kit.lampsFor(secondsLeft: number, n: number?): number
	local count = n or 5
	if secondsLeft > count * 60 then
		return 0
	end
	return math.clamp(count - math.floor((secondsLeft - 1) / 60), 1, count)
end

------------------------------------------------------------------------------------------------
-- Panels and windows

export type PanelProps = FrameProps & {
	Accent: Color3?, -- header plate / accent tab colour (default Kit.accent)
	Title: string?, -- set: build window chrome (header, title, Body frame)
	OnClose: (() -> ())?, -- adds the red X close button to the header
	HeaderHeight: number?, -- default 56
	NoStripe: boolean?, -- plain panels: skip the accent tab
	Pit: boolean?, -- the pit header (default true); false: the plain accent header strip
	PlateW: number?, -- pit header: where the plate's rake crosses (default: title width + 56, at least 160)
	Kerb: boolean?, -- pit header: the kerb strip under the header (default true)
}

export type Window = {
	root: Frame,
	header: Frame, -- recolour via header.BackgroundColor3 (its plate, slashes and title follow)
	title: TextLabel,
	close: TextButton?,
	body: Frame, -- content area under the header, 14 px padding
	bodyTop: number, -- px from the window's top to the body (Kit.windowBodyTop)
	mid: Frame?, -- pit header: the clear stretch between the slashes and the end-cap (tabs go here)
	rake: RakedPlate?, -- pit header: the accent plate, slashes, end-cap and chequer
	kerb: Frame?,
}

local HEADER_SLASH_1, HEADER_SLASH_2 = 9, 6
local HEADER_CQ_COLS, HEADER_CQ_ROWS, HEADER_CQ_PX = 10, 2, 10 -- the header's chequered flag

-- px from a window's top to its body: header, 3 px outline, and with the pit header a 10 px kerb
-- and a second outline (56 -> 72; 59 without the pit header).
function Kit.windowBodyTop(headerHeight: number?, pit: boolean?, kerb: boolean?): number
	local hh = even(headerHeight or 56)
	if pit ~= false and kerb ~= false then
		return hh + 6 + KERB_H
	end
	return hh + 3
end

local function panelBase(props: PanelProps): Frame
	local f = Kit.frame({
		Name = props.Name,
		Size = props.Size,
		Position = props.Position,
		AnchorPoint = props.AnchorPoint,
		Color = props.Color or C.Panel,
		Transparency = props.Transparency or 0,
		Radius = props.Radius or 14,
		LayoutOrder = props.LayoutOrder,
		ZIndex = props.ZIndex,
	})
	local shade = Kit.gradient(f, grey(1), grey(0.84), 90)
	shade.Name = "Shade"
	local edge = Kit.stroke(f, C.Outline, 3, 0)
	edge.Name = "Edge"
	return f
end

-- Speed slashes on a header plate: yellow then white; on a yellow plate, white then the plate's own colour.
local function headerSlashes(accent: Color3): (Color3, Color3)
	if accent.R > 0.85 and accent.G > 0.7 and accent.B < 0.5 then
		return C.White, accent
	end
	return C.Yellow, C.White
end

-- The pit header: a PanelDark base; the accent plate (gloss, flat face) raked off at PlateW with
-- a 3 px outline; two speed slashes; a Carbon and twill end-cap (raked left edge) holding the
-- chequer and the red X. A narrow window drops the chequer, then the end-cap.
local function pitHeader(f: Frame, header: Frame, props: PanelProps, hh: number, radius: number, accent: Color3, z: number, closeSpace: number): (RakedPlate, Frame, (TextLabel) -> ())
	header.BackgroundTransparency = 1 -- its colour still drives the plate (callers recolour it)
	local squareH = math.min(radius, math.floor(hh / 2))
	local base = Kit.frame({ Name = "Base", Size = UDim2.fromScale(1, 1), Color = C.PanelDark, Radius = radius, ZIndex = z + 1, Parent = header })
	Kit.frame({ Name = "Square", Size = UDim2.new(1, 0, 0, squareH), Position = UDim2.new(0, 0, 1, -squareH), Color = C.PanelDark, Radius = 0, ZIndex = z + 1, Parent = base })

	local ts = if hh >= 52 then 30 else 24
	local fixedPlate = props.PlateW
	local function plateFor(text: string): number
		if fixedPlate then
			return math.round(fixedPlate)
		end
		return math.max(160, textWidth(text, ts) + 56)
	end
	local fullCapW = HEADER_CQ_COLS * HEADER_CQ_PX + 24 + closeSpace
	local smallCapW = if closeSpace > 0 then closeSpace + 24 else 0
	local s1, s2 = headerSlashes(accent)
	local knownW = designWidth(f)
	local rake = Kit.rakedPlate(base, accent, plateFor(props.Title or ""), {
		Name = "Pit",
		PanelWidth = if knownW > 0 then knownW else nil,
		PanelHeight = hh,
		Radius = radius,
		PanelColor = C.PanelDark,
		SquareBottom = true,
		Stroke = 3,
		Gloss = true,
		Slashes = { { Color = s1, Width = HEADER_SLASH_1 }, { Color = s2, Width = HEADER_SLASH_2 } },
		TwillEnd = fullCapW,
		Chequer = { cols = HEADER_CQ_COLS, rows = HEADER_CQ_ROWS, size = HEADER_CQ_PX },
		ChequerRight = closeSpace + 12,
		ZIndex = z + 1,
	})
	local mid = blankFrame("Mid", z + 2)
	mid.Parent = header

	-- Lay the plate, end-cap and mid out for the title and the window's width (moves, never rebuilds).
	local function attach(title: TextLabel)
		local lastKey = ""
		local function layout()
			local W = designWidth(f)
			local pw = plateFor(title.Text)
			local key = string.format("%d|%d", W, pw)
			if key == lastKey then
				return
			end
			lastKey = key
			local capW = fullCapW
			if W > 0 then
				pw = math.max(60, math.min(pw, W - CLIP_R - closeSpace - 8))
				if W < pw + CLIP_R + fullCapW + 8 then
					capW = if smallCapW > 0 and W >= pw + CLIP_R + smallCapW + 8 then smallCapW else 0
				end
			end
			rake.setWidth(pw)
			local cap = rake.cap
			if cap then
				cap.Visible = capW > 0
			end
			local cq = rake.chequer
			if cq then
				cq.Visible = capW == fullCapW
			end
			if capW > 0 then
				rake.setCapWidth(capW)
			end
			title.Size = UDim2.new(0, pw - 30, 1, 0)
			local right = if capW > 0 then capW + CAP_L else closeSpace
			mid.Position = UDim2.fromOffset(pw + CLIP_R, 0)
			mid.Size = UDim2.new(1, -(pw + CLIP_R + right), 1, 0)
		end
		layout()
		title:GetPropertyChangedSignal("Text"):Connect(layout)
		f:GetPropertyChangedSignal("AbsoluteSize"):Connect(layout)
		header:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
			local c = header.BackgroundColor3
			rake.setColor(c)
			local a, b = headerSlashes(c)
			rake.slashes[1].BackgroundColor3 = a
			rake.slashes[2].BackgroundColor3 = b
		end)
	end
	return rake, mid, attach
end

local function buildWindow(f: Frame, props: PanelProps): Window
	local radius = props.Radius or 14
	local hh = even(props.HeaderHeight or 56)
	local accent = props.Accent or Kit.accent
	local z = f.ZIndex
	local ts = if hh >= 52 then 30 else 24
	local pit = props.Pit ~= false
	local kerbed = pit and props.Kerb ~= false

	local header = Kit.frame({
		Name = "Header",
		Size = UDim2.new(1, 0, 0, hh),
		Color = accent,
		Radius = radius,
		ZIndex = z + 1,
		Parent = f,
	})
	local closeSize = hh - 14
	local onClose = props.OnClose
	local closeSpace = if onClose then closeSize + 16 else 0

	local rake: RakedPlate? = nil
	local mid: Frame? = nil
	local attach: ((TextLabel) -> ())? = nil
	local square: Frame? = nil
	if pit then
		rake, mid, attach = pitHeader(f, header, props, hh, radius, accent, z, closeSpace)
	else
		-- square off the header's bottom corners (the window's own corners round the top)
		local squareH = math.min(radius, math.floor(hh / 2))
		local sq = Kit.frame({
			Name = "Square",
			Size = UDim2.new(1, 0, 0, squareH),
			Position = UDim2.new(0, 0, 1, -squareH),
			Color = accent,
			Radius = 0,
			ZIndex = z + 1,
			Parent = header,
		})
		sq.Visible = squareH > 0
		square = sq
		Kit.frame({
			Name = "Gloss",
			Size = UDim2.new(1, -16, 0, math.floor(hh * 0.36)),
			Position = UDim2.fromOffset(8, 5),
			Color = C.White,
			Transparency = 0.84,
			Radius = math.floor(hh * 0.18),
			ZIndex = z + 2,
			Parent = header,
		})
	end
	Kit.frame({
		Name = "HeaderEdge",
		Size = UDim2.new(1, 0, 0, 3),
		Position = UDim2.fromOffset(0, hh),
		Color = C.Outline,
		Radius = 0,
		ZIndex = z + 1,
		Parent = f,
	})
	local kerb: Frame? = nil
	if kerbed then
		kerb = Kit.kerb(f, hh + 3, KERB_H, nil, { ZIndex = z + 1 })
		Kit.frame({
			Name = "KerbEdge",
			Size = UDim2.new(1, 0, 0, 3),
			Position = UDim2.fromOffset(0, hh + 3 + KERB_H),
			Color = C.Outline,
			Radius = 0,
			ZIndex = z + 1,
			Parent = f,
		})
	end
	local bodyTop = Kit.windowBodyTop(hh, pit, kerbed)

	local close: TextButton? = nil
	if onClose then
		close = button({
			Name = "Close",
			Text = "X",
			Color = C.Red,
			TextSize = 26,
			Size = UDim2.fromOffset(closeSize, closeSize),
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -8, 0, 7),
			Radius = 10,
			ZIndex = z + 4,
			OnClick = onClose,
			Parent = header,
		})
	end
	local rightPad = if close then closeSize + 16 else 18
	local title = Kit.text({
		Name = "Title",
		Text = props.Title or "",
		Font = Kit.Fonts.Title,
		TextSize = ts,
		-- window titles are white FredokaOne with the solid stroke on every plate colour (yellow
		-- and silver too), as the owner's game had them: never dark ink
		Color = C.Text,
		Size = UDim2.new(1, -(18 + rightPad), 1, 0),
		Position = UDim2.fromOffset(18, 0),
		Outline = true,
		ZIndex = z + 3,
		Parent = header,
	})
	if attach then
		attach(title)
	end
	header:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
		local sq = square
		if sq then
			sq.BackgroundColor3 = header.BackgroundColor3
		end
	end)

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.Position = UDim2.fromOffset(0, bodyTop)
	body.Size = UDim2.new(1, 0, 1, -bodyTop)
	body.ZIndex = z + 1
	Kit.padding(body, 14)
	body.Parent = f
	return {
		root = f,
		header = header,
		title = title,
		close = close,
		body = body,
		bodyTop = bodyTop,
		mid = mid,
		rake = rake,
		kerb = kerb,
	}
end

-- Standard panel: blue body, top-lighter gradient, solid dark outline. With Title it is a window
-- (children "Header" and "Body"; use Kit.window for typed access). Without Title it keeps the
-- "AccentStripe" tab older callers recolour (NoStripe skips it).
function Kit.panel(props: PanelProps): Frame
	local f = panelBase(props)
	if props.Title then
		buildWindow(f, props)
	elseif not props.NoStripe then
		Kit.frame({
			Name = "AccentStripe",
			Size = UDim2.new(0, 5, 1, -16),
			Position = UDim2.fromOffset(5, 8),
			Color = props.Accent or Kit.accent,
			Radius = 3,
			ZIndex = f.ZIndex + 1,
			Parent = f,
		})
	end
	f.Parent = props.Parent
	return f
end

function Kit.window(props: PanelProps): Window
	local f = panelBase(props)
	local w = buildWindow(f, props)
	f.Parent = props.Parent
	return w
end

------------------------------------------------------------------------------------------------
-- Crisp layout

local function crispOne(g: GuiObject)
	local p, s = g.Position, g.Size
	local sx, sy = math.round(s.X.Offset), math.round(s.Y.Offset)
	local ap = g.AnchorPoint
	if s.X.Scale == 0 and ap.X == 0.5 and sx % 2 ~= 0 then
		sx += 1 -- a centre-anchored odd width lands on a half pixel
	end
	if s.Y.Scale == 0 and ap.Y == 0.5 and sy % 2 ~= 0 then
		sy += 1
	end
	local ns = UDim2.new(s.X.Scale, sx, s.Y.Scale, sy)
	if ns ~= s then
		g.Size = ns
	end
	local np = UDim2.new(p.X.Scale, math.round(p.X.Offset), p.Y.Scale, math.round(p.Y.Offset))
	if np ~= p then
		g.Position = np
	end
	if g:IsA("TextLabel") or g:IsA("TextButton") or g:IsA("TextBox") then
		local o: any = g
		if not o.TextScaled then
			local ts = textSize(o.TextSize)
			if ts ~= o.TextSize then
				o.TextSize = ts
			end
		end
	end
end

-- Whole-pixel offsets, even sizes on centre anchors, integer text >= MIN_TEXT. deep: descendants
-- too. Run it once after building a window. (Scale-based positions inside odd-sized parents can
-- still land on half pixels: keep parents even.)
function Kit.crisp(gui: GuiObject, deep: boolean?): GuiObject
	crispOne(gui)
	if deep then
		for _, d in gui:GetDescendants() do
			if d:IsA("GuiObject") then
				crispOne(d :: GuiObject)
			end
		end
	end
	return gui
end

-- Floor a fit-to-screen UIScale so the smallest text on the screen never renders under MIN_TEXT.
function Kit.safeScale(scale: number, smallestText: number): number
	if smallestText <= 0 then
		return scale
	end
	return math.max(scale, MIN_TEXT / smallestText)
end

-- The play HUD's UIScale: whole numbers only, so every design pixel lands on screen pixels and
-- text renders at its exact size. 1 up to 2000 px tall viewports, 2 on 4K-class ones.
function Kit.hudScale(viewport: Vector2): number
	return math.max(1, math.floor(viewport.Y / 1000))
end

-- Phones (a touch screen under PHONE_MAX_H tall, so landscape phones and not tablets) draw the
-- play HUD's corner panels smaller (owner, 2026-12-18, on a Galaxy A16: "that is wayyyy too much of
-- the screen ... Maximize screen space"). 0.8 keeps the 14 px captions at 11 px or more.
Kit.PHONE_HUD_SCALE = 0.8
Kit.PHONE_MAX_H = 600
function Kit.isPhone(viewport: Vector2): boolean
	return UserInputService.TouchEnabled and viewport.Y < Kit.PHONE_MAX_H
end

-- The corner HUD's scale: Kit.hudScale, or PHONE_HUD_SCALE on a phone.
function Kit.cornerScale(viewport: Vector2): number
	return if Kit.isPhone(viewport) then Kit.PHONE_HUD_SCALE else Kit.hudScale(viewport)
end

-- Yields (at most `timeout` seconds, default 5) until FredokaOne and the BuilderSans weights have
-- loaded. Until then TextService:GetTextSize measures with a narrower fallback font, so a label
-- sized from it on join clips its text (a NEXT RACE chip read "NEXT...") or runs into the pill
-- beside it (2X BOOST). The client entry calls this once before it builds any UI.
local fontsLoaded = false
function Kit.preloadFonts(timeout: number?)
	if fontsLoaded then
		return
	end
	local pending = 0
	for _, font in { FREDOKA, BODY, BODY_HEAVY, BODY_MEDIUM } do
		pending += 1
		task.spawn(function()
			local params = Instance.new("GetTextBoundsParams")
			params.Text = "0Ag"
			params.Font = font
			params.Size = MIN_TEXT
			params.Width = 1000
			pcall(function()
				TextService:GetTextBoundsAsync(params)
			end)
			pending -= 1
		end)
	end
	local limit = os.clock() + (timeout or 5)
	while pending > 0 and os.clock() < limit do
		task.wait()
	end
	fontsLoaded = pending == 0
end

------------------------------------------------------------------------------------------------
-- Window motion and counters

-- Pop-in animation for windows.
function Kit.popIn(gui: GuiObject)
	local scale = (gui:FindFirstChildOfClass("UIScale") :: UIScale?) or Instance.new("UIScale")
	scale.Parent = gui
	scale.Scale = 0.85
	gui.Visible = true
	Kit.tween(scale, springy, { Scale = 1 })
end

function Kit.popOut(gui: GuiObject)
	local scale = (gui:FindFirstChildOfClass("UIScale") :: UIScale?) or Instance.new("UIScale")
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
