--!strict
-- HUD top bar. It lives in the Roblox topbar strip (GuiService.TopbarInset: the free space
-- between Roblox's own buttons, ~58 px tall), centred on the screen where it fits, so it never
-- reaches the race UI below it, the timing tower on the left or the drive HUD bottom right.
--
--   * Info pill: team tag (code on the team colour, once the plot is claimed), cash with an
--     animated count-up (Kit.countTo) and a floating "+$x" on gains, income per second, a 2x
--     boost chip with a live countdown (boostSeconds) and the season number (rebirths + 1).
--   * Menu buttons (PADDOCK, HQ, SHOP, REWARDS, ...) registered by their modules with
--     TopBar.registerButton(name, icon, callback). Each is a 44 px touch target; labels drop to
--     icons on phones and narrow windows.
--   * Sets Kit.accent to the claimed team's primary colour and fires TopBar.AccentChanged.
--
--   TopBar.init()
--   TopBar.registerButton(name, icon?, callback): TextButton
--       icon: an asset id ("rbxassetid://..."), a built-in icon key (Tablet / HQ, Paddock / Garage,
--       Shop / Bag, Rewards / Gift, Trophy, Flag / Race, Settings), a 1-2 character glyph, or nil
--       (label only)
--   TopBar.setBadge(name, value)   true / number = show a badge on that button, false / 0 = hide
--   TopBar.setActive(name, on)     underline the button while its panel is open
--   TopBar.team(): string?         the claimed team id
--   TopBar.AccentChanged           RBXScriptSignal (color: Color3, teamId: string)
local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Teams = require(Shared.Config.Teams)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Kit)
local State = require(script.Parent.Parent.State)

local TopBar = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local accentEvent = Instance.new("BindableEvent")
TopBar.AccentChanged = accentEvent.Event

------------------------------------------------------------------------------------------------
-- Layout (design px; a UIScale matches the topbar's own scale)

local BAR_H = 44
local STRIP_H = 58 -- Roblox topbar height at scale 1
local GAP = 8 -- pill -> buttons
local BTN_GAP = 6
local PAD_L = 14 -- after the livery stripe
local SECTION_GAP = 10
local EDGE = 6 -- keep this far from Roblox's buttons
local HIDE_LIFT = 70
local DISPLAY_ORDER = 6 -- above DriveHud (4) and RaceHud (3)
local DISPLAY_UNDER = 2 -- while it has to overlap RaceHud's top stack
local BOOST_TICK = 0.25

type Mode = {
	name: string,
	tag: number,
	cash: number,
	cashSize: number,
	rateSize: number,
	boost: number,
	season: number,
	labels: boolean,
}

local FULL: Mode = { name = "Full", tag = 74, cash = 150, cashSize = 26, rateSize = 13, boost = 108, season = 60, labels = true }
local COMPACT: Mode = { name = "Compact", tag = 64, cash = 122, cashSize = 23, rateSize = 12, boost = 82, season = 40, labels = false }
local TINY: Mode = { name = "Tiny", tag = 0, cash = 104, cashSize = 21, rateSize = 11, boost = 66, season = 36, labels = false }
local MODES = { FULL, COMPACT, TINY }

-- PADDOCK first: it is the claim screen for new players (badged until they claim) and the way
-- home after every race
local ORDER: { [string]: number } = { PADDOCK = 0, HQ = 1, SHOP = 2, REWARDS = 3 }

local MOVE = TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local DROP = TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local POP = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local TINT = TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GAIN_RISE = TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GAIN_FADE = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.6)

local BOOST_BG = Color3.fromRGB(48, 38, 10)
local BADGE_RED = Color3.fromRGB(236, 38, 52)
local SPEND_RED = Color3.fromRGB(255, 110, 110)

------------------------------------------------------------------------------------------------
-- UI state

type Entry = {
	key: string,
	label: string,
	icon: string?,
	callback: () -> (),
	order: number,
	button: TextButton,
	iconHolder: Frame,
	text: TextLabel,
	badge: Frame,
	badgeText: TextLabel,
	underline: Frame,
	hasIcon: boolean,
	textW: number,
}

type Ui = {
	gui: ScreenGui,
	origin: Frame, -- zero-size frame at the screen's top-left (absolute -> screen px)
	root: Frame,
	scale: UIScale,
	pill: Frame,
	stripe: Frame?,
	livery: Frame,
	tag: Frame,
	tagText: TextLabel,
	cashBox: Frame,
	cash: TextLabel,
	rate: TextLabel,
	gain: TextLabel,
	boostClip: Frame,
	boostChip: Frame,
	boostBadge: TextLabel,
	boostTime: TextLabel,
	boostPop: UIScale,
	divider: Frame,
	seasonBox: Frame,
	seasonCaption: TextLabel,
	seasonValue: TextLabel,
	buttons: Frame,
}

local ui: Ui? = nil
local entries: { Entry } = {}
local byKey: { [string]: Entry } = {}
local mode: Mode = FULL
local shown = false
local started = false
local laidOut = false
local rootTarget = UDim2.new(0.5, 0, 0, STRIP_H / 2)

local teamId: string? = nil
local shownCash = 0
local lastCash: number? = nil
local cashGen = 0
local gainSum = 0
local gainAt = 0
local gainTweens: { Tween } = {}
local boostEnds = 0
local boostShown = false
local lastBoostText = ""
local season = 1

------------------------------------------------------------------------------------------------
-- Helpers

local function luminance(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end

local function cashText(v: number): string
	if math.abs(v) < 1e6 then
		return "$" .. Format.commas(v)
	end
	return Format.cash(v)
end

local function clockText(seconds: number): string
	local t = math.max(0, math.ceil(seconds))
	local h = t // 3600
	local m = (t % 3600) // 60
	local s = t % 60
	if h > 0 then
		-- "1h05m" keeps the same width as "59:59", so it fits the Tiny chip (a 1 h boost or stacked boosts)
		return string.format("%dh%02dm", h, m)
	end
	return string.format("%d:%02d", m, s)
end

local function textWidth(text: string, size: number): number
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.TitilliumWeb, Vector2.new(1000, 100))
	end)
	-- the bold face runs ~10 % wider than the regular one GetTextSize measures
	return math.ceil((if ok then v.X else #text * size * 0.6) * 1.12)
end

-- The layout tween currently driving each instance. A direct set must cancel it, or the tween
-- keeps writing its old target over the new value (e.g. a resize during the drop-in).
local moving: { [Instance]: Tween } = {}

local function set(inst: Instance, props: { [string]: any }, animated: boolean)
	local prev = moving[inst]
	if prev then
		moving[inst] = nil
		prev:Cancel()
	end
	if animated then
		local t = TweenService:Create(inst, MOVE, props)
		moving[inst] = t
		t:Play()
	else
		for k, v in props do
			(inst :: any)[k] = v
		end
	end
end

local function sizeLimit(label: TextLabel, max: number, min: number)
	local found = label:FindFirstChildOfClass("UITextSizeConstraint")
	local c: UITextSizeConstraint = if found then found :: UITextSizeConstraint else Instance.new("UITextSizeConstraint")
	c.MaxTextSize = max
	c.MinTextSize = min
	c.Parent = label
end

------------------------------------------------------------------------------------------------
-- Icons: small procedural glyphs drawn from Frames (20 x 20)

local ICON_ALIAS: { [string]: string } = {
	tablet = "tablet",
	hq = "tablet",
	home = "tablet",
	paddock = "garage",
	garage = "garage",
	plot = "garage",
	shop = "bag",
	store = "bag",
	bag = "bag",
	cart = "bag",
	robux = "bag",
	rewards = "gift",
	reward = "gift",
	gift = "gift",
	daily = "gift",
	trophy = "trophy",
	trophies = "trophy",
	flag = "flag",
	race = "flag",
	settings = "sliders",
	options = "sliders",
	sliders = "sliders",
}

local function iconBox(holder: Instance, x: number, y: number, w: number, h: number, radius: number?, filled: boolean?, color: Color3?): Frame
	local f = Instance.new("Frame")
	f.Name = "Part"
	f.BorderSizePixel = 0
	f.Position = UDim2.fromOffset(x, y)
	f.Size = UDim2.fromOffset(w, h)
	f.BackgroundColor3 = color or C.Text
	f.BackgroundTransparency = if filled == false then 1 else 0
	f.ZIndex = 5
	if radius and radius > 0 then
		Kit.corner(f, radius)
	end
	if filled == false then
		local s = Instance.new("UIStroke")
		s.Color = color or C.Text
		s.Thickness = 2
		s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		s.Parent = f
	end
	f.Parent = holder
	return f
end

local function drawIcon(holder: Frame, kind: string)
	if kind == "tablet" then
		iconBox(holder, 3, 1, 14, 18, 3, false)
		iconBox(holder, 6, 5, 8, 2, 1)
		iconBox(holder, 6, 9, 8, 2, 1)
		iconBox(holder, 6, 13, 5, 2, 1)
	elseif kind == "garage" then
		-- pit garage: canopy over a box with a slatted roller door
		iconBox(holder, 0, 2, 20, 4, 1)
		iconBox(holder, 2, 6, 16, 13, 1)
		iconBox(holder, 5, 9, 10, 10, 0, true, C.Carbon)
		iconBox(holder, 5, 11, 10, 2, 0)
		iconBox(holder, 5, 15, 10, 2, 0)
	elseif kind == "bag" then
		iconBox(holder, 6, 1, 8, 9, 4, false)
		iconBox(holder, 2, 7, 16, 12, 3)
		iconBox(holder, 8, 11, 4, 4, 2, true, C.Carbon)
	elseif kind == "gift" then
		iconBox(holder, 1, 6, 18, 5, 1)
		iconBox(holder, 3, 11, 14, 8, 1)
		iconBox(holder, 9, 6, 2, 13, 0, true, C.Carbon)
		local l = iconBox(holder, 4, 1, 6, 5, 2, false)
		l.Rotation = -20
		local r = iconBox(holder, 10, 1, 6, 5, 2, false)
		r.Rotation = 20
	elseif kind == "trophy" then
		iconBox(holder, 4, 1, 12, 9, 5)
		iconBox(holder, 1, 2, 4, 6, 2, false)
		iconBox(holder, 15, 2, 4, 6, 2, false)
		iconBox(holder, 9, 10, 2, 5, 0)
		iconBox(holder, 5, 15, 10, 4, 1)
	elseif kind == "flag" then
		iconBox(holder, 3, 1, 2, 18, 1)
		iconBox(holder, 5, 2, 13, 10, 1)
		iconBox(holder, 5, 2, 4, 5, 0, true, C.Carbon)
		iconBox(holder, 13, 2, 5, 5, 0, true, C.Carbon)
		iconBox(holder, 9, 7, 4, 5, 0, true, C.Carbon)
	elseif kind == "sliders" then
		for i, x in { 11, 4, 9 } do
			local y = 2 + (i - 1) * 7
			iconBox(holder, 1, y + 1, 18, 2, 1)
			iconBox(holder, x, y - 1, 6, 6, 3)
		end
	end
end

-- Builds the icon for an entry; returns whether anything was drawn.
local function buildIcon(holder: Frame, icon: string?, name: string): boolean
	holder:ClearAllChildren()
	if icon and (string.sub(icon, 1, 8) == "rbxasset" or string.sub(icon, 1, 4) == "http") then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.Image = icon
		img.ScaleType = Enum.ScaleType.Fit
		img.Size = UDim2.fromScale(1, 1)
		img.ZIndex = 5
		img.Parent = holder
		return true
	end
	-- built-in keys first, so a 2-letter key such as "HQ" draws the icon rather than the letters
	local kind = (icon and ICON_ALIAS[string.lower(icon)]) or nil
	if kind then
		drawIcon(holder, kind)
		return true
	end
	if icon and #icon > 0 and #icon <= 2 then
		Kit.text({
			Name = "Glyph",
			Text = icon,
			Font = Kit.Fonts.Black,
			TextSize = 20,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 5,
			Parent = holder,
		})
		return true
	end
	local byName = ICON_ALIAS[string.lower(name)]
	if byName then
		drawIcon(holder, byName)
		return true
	end
	return false
end

------------------------------------------------------------------------------------------------
-- Build

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "TopBar"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None -- positioned from GuiService.TopbarInset (screen px)
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = DISPLAY_ORDER

	local origin = Instance.new("Frame")
	origin.Name = "Origin"
	origin.BackgroundTransparency = 1
	origin.Size = UDim2.fromOffset(0, 0)
	origin.Parent = gui

	local root = Instance.new("Frame")
	root.Name = "Bar"
	root.BackgroundTransparency = 1
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = rootTarget - UDim2.fromOffset(0, HIDE_LIFT)
	root.Size = UDim2.fromOffset(400, BAR_H)
	root.Visible = false
	root.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = root

	-- Info pill ------------------------------------------------------------------------------
	local pill = Kit.panel({ Name = "Info", Size = UDim2.fromOffset(300, BAR_H), Radius = 12, Parent = root })
	local stripe = pill:FindFirstChild("AccentStripe") :: Frame?
	if stripe then
		stripe.Size = UDim2.new(0, 4, 1, -14)
		stripe.Position = UDim2.fromOffset(4, 7)
	end
	local livery = Kit.frame({
		Name = "Livery",
		Size = UDim2.new(0, 2, 1, -18),
		Position = UDim2.fromOffset(9, 9),
		Color = C.Line,
		Radius = 1,
		ZIndex = 3,
		Parent = pill,
	})
	livery.Visible = false

	local tag = Kit.frame({
		Name = "TeamTag",
		Size = UDim2.fromOffset(FULL.tag, 28),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, PAD_L, 0.5, 0),
		Color = C.PanelLight,
		Radius = 6,
		ZIndex = 3,
		Parent = pill,
	})
	tag.Visible = false
	local tagText = Kit.text({
		Name = "Code",
		Font = Kit.Fonts.Black,
		TextSize = 16,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, -8, 1, 0),
		Position = UDim2.fromOffset(4, 0),
		ZIndex = 4,
		Parent = tag,
	})
	-- colour names run up to six letters: shrink to fit the compact chip rather than clip
	tagText.TextScaled = true
	local fit = Instance.new("UITextSizeConstraint")
	fit.MaxTextSize = 16
	fit.MinTextSize = 10
	fit.Parent = tagText

	local cashBox = Instance.new("Frame")
	cashBox.Name = "CashBox"
	cashBox.BackgroundTransparency = 1
	cashBox.Size = UDim2.fromOffset(FULL.cash, BAR_H)
	cashBox.Position = UDim2.fromOffset(PAD_L, 0)
	cashBox.Parent = pill
	local cash = Kit.text({
		Name = "Cash",
		Text = "$0",
		Font = Kit.Fonts.Number,
		TextSize = FULL.cashSize,
		Scaled = true,
		Position = UDim2.fromOffset(0, 3),
		Size = UDim2.new(1, 0, 0, 25),
		ZIndex = 3,
		Parent = cashBox,
	})
	sizeLimit(cash, FULL.cashSize, 12)
	local rate = Kit.text({
		Name = "Rate",
		Text = "+$0/s",
		Font = Kit.Fonts.NumberMedium,
		TextSize = FULL.rateSize,
		Color = C.Cash,
		Position = UDim2.fromOffset(1, 27),
		Size = UDim2.new(1, 0, 0, 13),
		ZIndex = 3,
		Parent = cashBox,
	})
	rate.TextTruncate = Enum.TextTruncate.AtEnd
	local gain = Kit.text({
		Name = "Gain",
		Text = "",
		Font = Kit.Fonts.Number,
		TextSize = 16,
		Color = C.Cash,
		Position = UDim2.fromOffset(2, BAR_H + 2),
		Size = UDim2.new(1, 0, 0, 18),
		ZIndex = 3,
		Parent = cashBox,
	})
	gain.TextTransparency = 1
	local gainStroke = Instance.new("UIStroke")
	gainStroke.Thickness = 1.5
	gainStroke.Transparency = 1
	gainStroke.Color = C.Carbon
	gainStroke.Parent = gain

	local boostClip = Instance.new("Frame")
	boostClip.Name = "BoostClip"
	boostClip.BackgroundTransparency = 1
	boostClip.ClipsDescendants = true
	boostClip.Size = UDim2.fromOffset(0, BAR_H)
	boostClip.Parent = pill
	local boostChip = Kit.frame({
		Name = "Boost",
		Size = UDim2.fromOffset(FULL.boost, 28),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Color = BOOST_BG,
		Radius = 7,
		ZIndex = 3,
		Parent = boostClip,
	})
	Kit.stroke(boostChip, C.Gold, 1.5, 0.15)
	local boostPop = Instance.new("UIScale")
	boostPop.Parent = boostChip
	local boostBadgeBg = Kit.frame({
		Name = "Badge",
		Size = UDim2.fromOffset(30, 22),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 3, 0.5, 0),
		Color = C.Gold,
		Radius = 5,
		ZIndex = 4,
		Parent = boostChip,
	})
	local boostBadge = Kit.text({
		Name = "Text",
		Text = "2X",
		Font = Kit.Fonts.Black,
		TextSize = 15,
		Color = C.Carbon,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 5,
		Parent = boostBadgeBg,
	})
	local boostTime = Kit.text({
		Name = "Time",
		Text = "0:00",
		Font = Kit.Fonts.NumberMedium,
		TextSize = 15,
		Color = C.Gold,
		Scaled = true,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(36, 4),
		Size = UDim2.new(1, -40, 1, -8),
		ZIndex = 4,
		Parent = boostChip,
	})
	sizeLimit(boostTime, 15, 9)

	local divider = Kit.frame({
		Name = "Divider",
		Size = UDim2.fromOffset(1, 24),
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Color = Color3.new(1, 1, 1),
		Transparency = 0.82,
		Radius = 0,
		ZIndex = 3,
		Parent = pill,
	})

	local seasonBox = Instance.new("Frame")
	seasonBox.Name = "Season"
	seasonBox.BackgroundTransparency = 1
	seasonBox.Size = UDim2.fromOffset(FULL.season, BAR_H)
	seasonBox.Parent = pill
	local seasonCaption = Kit.text({
		Name = "Caption",
		Text = "SEASON",
		Font = Kit.Fonts.Bold,
		TextSize = 11,
		Color = C.SubText,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 5),
		Size = UDim2.new(1, 0, 0, 12),
		ZIndex = 3,
		Parent = seasonBox,
	})
	local seasonValue = Kit.text({
		Name = "Value",
		Text = "1",
		Font = Kit.Fonts.Number,
		TextSize = 20,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 17),
		Size = UDim2.new(1, 0, 0, 22),
		ZIndex = 3,
		Parent = seasonBox,
	})

	-- Buttons --------------------------------------------------------------------------------
	local buttons = Instance.new("Frame")
	buttons.Name = "Buttons"
	buttons.BackgroundTransparency = 1
	buttons.Size = UDim2.fromOffset(0, BAR_H)
	buttons.Parent = root

	gui.Parent = player:WaitForChild("PlayerGui")

	return {
		gui = gui,
		origin = origin,
		root = root,
		scale = scale,
		pill = pill,
		stripe = stripe,
		livery = livery,
		tag = tag,
		tagText = tagText,
		cashBox = cashBox,
		cash = cash,
		rate = rate,
		gain = gain,
		boostClip = boostClip,
		boostChip = boostChip,
		boostBadge = boostBadge,
		boostTime = boostTime,
		boostPop = boostPop,
		divider = divider,
		seasonBox = seasonBox,
		seasonCaption = seasonCaption,
		seasonValue = seasonValue,
		buttons = buttons,
	}
end

local function ensureUi(): Ui
	local u = ui
	if u then
		return u
	end
	local nu = build()
	ui = nu
	return nu
end

------------------------------------------------------------------------------------------------
-- Layout

local function buttonWidth(e: Entry, m: Mode): number
	if e.hasIcon and not m.labels then
		return BAR_H
	end
	if e.hasIcon then
		return 38 + e.textW + 14
	end
	return e.textW + (if m.labels then 30 else 22)
end

local function pillWidth(m: Mode, withBoost: boolean): number
	local w = PAD_L
	if teamId and m.tag > 0 then
		w += m.tag + SECTION_GAP
	end
	w += m.cash + SECTION_GAP
	if withBoost then
		w += m.boost + SECTION_GAP
	end
	return w + 1 + SECTION_GAP + m.season + 10
end

local function buttonsWidth(m: Mode): number
	local w = 0
	for i, e in entries do
		w += buttonWidth(e, m) + (if i > 1 then BTN_GAP else 0)
	end
	return w
end

local function totalWidth(m: Mode, withBoost: boolean): number
	local b = buttonsWidth(m)
	return pillWidth(m, withBoost) + (if b > 0 then GAP + b else 0)
end

-- Free strip of the Roblox topbar in screen px: left, right, top, height.
local function strip(): (number, number, number, number)
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	local ok, inset = pcall(function(): Rect
		return (GuiService :: any).TopbarInset
	end)
	if ok and typeof(inset) == "Rect" and inset.Width > 0 and inset.Height > 0 then
		return inset.Min.X + EDGE, inset.Max.X - EDGE, inset.Min.Y, inset.Height
	end
	-- no topbar information: stay clear of the corner buttons
	return 120, vp.X - 72, 0, STRIP_H
end

-- RaceHud's top-centre stack (lap panel, start lights, registration banner). When its visible
-- panels reach up into the topbar strip, the bar moves into the free space beside them.
local stackRef: GuiObject? = nil
local lastStackScan = -math.huge
local STACK_SCAN_EVERY = 3
local STACK_CLEAR = 10

local relayoutSoon: () -> ()

local function hookStack(stack: GuiObject)
	local function hook(child: Instance)
		if child:IsA("GuiObject") then
			child:GetPropertyChangedSignal("Visible"):Connect(relayoutSoon)
		end
	end
	for _, c in stack:GetChildren() do
		hook(c)
	end
	stack.ChildAdded:Connect(function(c: Instance)
		hook(c)
		relayoutSoon()
	end)
	stack:GetPropertyChangedSignal("Visible"):Connect(relayoutSoon)
end

local function findStack(): GuiObject?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local st = stackRef
	if st and st:IsDescendantOf(pg) then
		return st
	end
	stackRef = nil
	local now = os.clock()
	if now - lastStackScan < STACK_SCAN_EVERY then
		return nil
	end
	lastStackScan = now
	local u = ui
	for _, g in pg:GetChildren() do
		if g:IsA("ScreenGui") and not (u and g == u.gui) then
			local found = g:FindFirstChild("TopStack", true)
			if found and found:IsA("GuiObject") then
				stackRef = found
				hookStack(found)
				return found
			end
		end
	end
	return nil
end

-- Screen-px X range of the stack's visible panels that intrude into the strip, if any.
local function blockedRange(top: number, height: number): (number?, number?)
	local u = ui
	local st = findStack()
	if not u or not st or not st.Visible then
		return nil, nil
	end
	local layer = st:FindFirstAncestorWhichIsA("LayerCollector")
	if layer and not layer.Enabled then
		return nil, nil
	end
	local o = u.origin.AbsolutePosition
	local x0, x1 = math.huge, -math.huge
	for _, c in st:GetChildren() do
		if c:IsA("GuiObject") and c.Visible then
			local p = c.AbsolutePosition - o
			local sz = c.AbsoluteSize
			if sz.X > 0 and sz.Y > 0 and p.Y < top + height and p.Y + sz.Y > top then
				x0 = math.min(x0, p.X)
				x1 = math.max(x1, p.X + sz.X)
			end
		end
	end
	if x1 <= x0 then
		return nil, nil
	end
	return x0 - STACK_CLEAR, x1 + STACK_CLEAR
end

-- First mode (best first) whose `need(mode)` fits in `width` screen px at scale `s`.
local function fitMode(width: number, s: number, phone: boolean, need: (Mode) -> number): Mode?
	for _, m in MODES do
		if not (phone and m == FULL) and need(m) * s <= width then
			return m
		end
	end
	return nil
end

local function rank(m: Mode?): number
	return if m == FULL then 3 elseif m == COMPACT then 2 elseif m == TINY then 1 else 0
end

local function layout(animated: boolean)
	local u = ui
	if not u then
		return
	end
	animated = animated and laidOut and shown
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	local left, right, top, height = strip()
	-- touch screens never scale the 44 px buttons below a 44 px touch target
	local s = math.clamp(height / STRIP_H, if UserInputService.TouchEnabled then 1 else 0.75, 1.6)
	local phone = UserInputService.TouchEnabled and vp.Y < 600
	local hasButtons = #entries > 0
	local function whole(m: Mode): number
		return totalWidth(m, boostShown)
	end
	local function pillOnly(m: Mode): number
		return pillWidth(m, boostShown)
	end

	-- Pick a mode and a free segment of the strip: the whole strip, the space beside RaceHud's
	-- stack, or (split) the pill on one side of the stack and the buttons on the other.
	local chosen: Mode = TINY
	local overlapping = false
	local segL, segR = left, right
	local splitPill: { number }? = nil -- {x0, x1} segment for the pill when split
	local splitButtons: { number }? = nil
	local b0, b1 = blockedRange(top, height)
	if b0 and b1 and b1 > left and b0 < right then
		local aL, aR = left, math.min(right, b0) -- free space left of the stack
		local cL, cR = math.max(left, b1), right -- and right of it
		local mA = fitMode(aR - aL, s, phone, whole)
		local mC = fitMode(cR - cL, s, phone, whole)
		if mA or mC then
			if rank(mC) >= rank(mA) then
				chosen, segL, segR = mC :: Mode, cL, cR
			else
				chosen, segL, segR = mA :: Mode, aL, aR
			end
		elseif hasButtons then
			-- split: the pill on one side of the stack, the buttons on the other
			for _, m in MODES do
				if not (phone and m == FULL) then
					local pw = pillOnly(m) * s
					local bw = buttonsWidth(m) * s
					if pw <= cR - cL and bw <= aR - aL then
						chosen, splitPill, splitButtons = m, { cL, cR }, { aL, aR }
						break
					elseif pw <= aR - aL and bw <= cR - cL then
						chosen, splitPill, splitButtons = m, { aL, aR }, { cL, cR }
						break
					end
				end
			end
		end
		if not splitPill and not (mA or mC) then
			-- no room beside it: stay centred, but under RaceHud so live timing stays readable
			chosen = fitMode(right - left, s, phone, whole) or TINY
			overlapping = true
		end
	else
		chosen = fitMode(right - left, s, phone, whole) or TINY
	end
	if not splitPill and whole(chosen) * s > segR - segL and whole(chosen) > 0 then
		s = math.max(0.7, (segR - segL) / whole(chosen)) -- extreme case: shrink rather than collide
	end
	if chosen ~= mode then
		animated = false
	end
	mode = chosen
	local m = mode

	-- pill sections
	local x = PAD_L
	u.tag.Visible = teamId ~= nil and m.tag > 0
	if u.tag.Visible then
		set(u.tag, { Position = UDim2.new(0, x, 0.5, 0), Size = UDim2.fromOffset(m.tag, 28) }, animated)
		x += m.tag + SECTION_GAP
	end
	set(u.cashBox, { Position = UDim2.fromOffset(x, 0), Size = UDim2.fromOffset(m.cash, BAR_H) }, animated)
	x += m.cash + SECTION_GAP
	u.cash.TextSize = m.cashSize
	sizeLimit(u.cash, m.cashSize, 12)
	u.rate.TextSize = m.rateSize
	u.boostChip.Size = UDim2.fromOffset(m.boost, 28)
	set(u.boostClip, { Position = UDim2.fromOffset(x, 0), Size = UDim2.fromOffset(if boostShown then m.boost else 0, BAR_H) }, animated)
	if boostShown then
		x += m.boost + SECTION_GAP
	end
	set(u.divider, { Position = UDim2.new(0, x, 0.5, 0) }, animated)
	x += 1 + SECTION_GAP
	set(u.seasonBox, { Position = UDim2.fromOffset(x, 0), Size = UDim2.fromOffset(m.season, BAR_H) }, animated)
	u.seasonCaption.Visible = m.labels
	u.seasonValue.Text = if m.labels then tostring(season) else "S" .. tostring(season)
	u.seasonValue.Position = if m.labels then UDim2.fromOffset(0, 17) else UDim2.fromOffset(0, 11)
	u.seasonValue.TextSize = if m.labels then 20 else 18
	local pw = x + m.season + 10

	-- buttons
	table.sort(entries, function(a, b)
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.key < b.key
	end)
	local bx = 0
	for i, e in entries do
		if i > 1 then
			bx += BTN_GAP
		end
		local w = buttonWidth(e, m)
		set(e.button, { Position = UDim2.fromOffset(bx, 0), Size = UDim2.fromOffset(w, BAR_H) }, animated)
		local iconOnly = e.hasIcon and not m.labels
		e.iconHolder.Visible = e.hasIcon
		e.iconHolder.Position = if iconOnly then UDim2.new(0.5, -10, 0.5, -10) else UDim2.new(0, 13, 0.5, -10)
		e.text.Visible = not iconOnly
		e.text.Position = if e.hasIcon then UDim2.fromOffset(38, 0) else UDim2.fromOffset(0, 0)
		e.text.Size = if e.hasIcon then UDim2.new(1, -46, 1, 0) else UDim2.fromScale(1, 1)
		e.text.TextXAlignment = if e.hasIcon then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center
		e.text.TextSize = if m.labels then 16 else 14
		bx += w
	end
	u.buttons.Visible = hasButtons

	-- screen-px left edges of the pill and the buttons
	local function centreIn(x0: number, x1: number, width: number, prefer: number): number
		local half = width / 2
		local cx = math.clamp(prefer, x0 + half, math.max(x0 + half, x1 - half))
		return cx - half
	end
	local pl: number
	local bl: number
	if splitPill and splitButtons then
		-- hug the stack: the pill and the buttons sit next to it rather than out at the edges
		local p, b = splitPill, splitButtons
		local pCentre = if p[1] >= b[1] then p[1] else p[2]
		local bCentre = if b[1] >= p[1] then b[1] else b[2]
		pl = centreIn(p[1], p[2], pw * s, pCentre)
		bl = centreIn(b[1], b[2], bx * s, bCentre)
	else
		local total = (pw + (if hasButtons then GAP + bx else 0)) * s
		pl = centreIn(segL, segR, total, vp.X / 2)
		bl = pl + (pw + GAP) * s
	end
	local x0 = if hasButtons then math.min(pl, bl) else pl
	local x1 = if hasButtons then math.max(pl + pw * s, bl + bx * s) else pl + pw * s
	local rootW = (x1 - x0) / s
	set(u.pill, { Position = UDim2.fromOffset((pl - x0) / s, 0), Size = UDim2.fromOffset(pw, BAR_H) }, animated)
	set(u.buttons, { Position = UDim2.fromOffset((bl - x0) / s, 0), Size = UDim2.fromOffset(bx, BAR_H) }, animated)

	u.gui.DisplayOrder = if overlapping then DISPLAY_UNDER else DISPLAY_ORDER
	-- the root is anchored at its centre: size and position move together so nothing jumps
	u.scale.Scale = s
	local cy = top + height / 2
	rootTarget = UDim2.fromOffset(math.floor((x0 + x1) / 2 + 0.5), math.floor(cy + 0.5))
	if shown then
		set(u.root, { Position = rootTarget, Size = UDim2.fromOffset(rootW, BAR_H) }, animated)
	else
		set(u.root, { Size = UDim2.fromOffset(rootW, BAR_H), Position = rootTarget - UDim2.fromOffset(0, HIDE_LIFT) }, false)
	end
	laidOut = true
end

-- Stack panels pop in with a scale tween: lay out once now and once when they've settled.
local relayoutToken = 0
relayoutSoon = function()
	relayoutToken += 1
	local t = relayoutToken
	task.delay(0.06, function()
		if t == relayoutToken then
			layout(true)
		end
	end)
	task.delay(0.45, function()
		if t == relayoutToken then
			layout(true)
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Readouts

local function setCash(target: number, animate: boolean)
	local u = ui
	if not u then
		return
	end
	cashGen += 1
	local gen = cashGen
	if not animate then
		shownCash = target
		u.cash.Text = cashText(target)
		return
	end
	local label = u.cash
	local from = shownCash
	local diff = math.abs(target - from)
	local dur = math.clamp(0.35 + math.log10(diff + 1) * 0.08, 0.35, 1.1)
	Kit.countTo(label, from, target, dur, function(v: number): string
		if gen ~= cashGen then
			return label.Text -- a newer count has taken over
		end
		shownCash = v
		return cashText(v)
	end)
end

local function flashGain(amount: number)
	local u = ui
	if not u then
		return
	end
	local now = os.clock()
	if now - gainAt > 1.4 then
		gainSum = 0
	end
	gainAt = now
	gainSum += amount
	for _, t in gainTweens do
		t:Cancel()
	end
	table.clear(gainTweens)
	local g = u.gain
	g.Text = "+" .. Format.cash(gainSum)
	g.Position = UDim2.fromOffset(2, BAR_H)
	g.TextTransparency = 0
	local function run(inst: Instance, info: TweenInfo, props: { [string]: any })
		local t = TweenService:Create(inst, info, props)
		table.insert(gainTweens, t)
		t:Play()
	end
	local stroke = g:FindFirstChildOfClass("UIStroke") :: UIStroke?
	if stroke then
		stroke.Transparency = 0.4
		run(stroke, GAIN_FADE, { Transparency = 1 })
	end
	run(g, GAIN_RISE, { Position = UDim2.fromOffset(2, BAR_H + 12) })
	run(g, GAIN_FADE, { TextTransparency = 1 })
end

local function onCash()
	local v = State.get("cash")
	if type(v) ~= "number" or v ~= v then
		return
	end
	local u = ui
	if not u then
		return
	end
	local prev = lastCash
	lastCash = v
	if prev == nil then
		setCash(v, false)
		return
	end
	if v == prev then
		return
	end
	setCash(v, shown)
	u.cash.TextColor3 = if v > prev then C.Cash else SPEND_RED
	TweenService:Create(u.cash, TINT, { TextColor3 = C.Text }):Play()
	if v > prev and shown then
		flashGain(v - prev)
	end
end

local function onRate()
	local u = ui
	if not u then
		return
	end
	local r = State.get("incomeRate")
	local rate = if type(r) == "number" and r == r then math.max(0, r) else 0
	u.rate.Text = "+" .. Format.cash(rate) .. "/s"
end

local function refreshBoost()
	local u = ui
	if not u then
		return
	end
	local left = boostEnds - os.clock()
	local want = left > 0.5
	if want ~= boostShown then
		boostShown = want
		layout(true)
		if want then
			u.boostPop.Scale = 0.7
			TweenService:Create(u.boostPop, POP, { Scale = 1 }):Play()
		end
	end
	if want then
		local text = clockText(left)
		if text ~= lastBoostText then
			lastBoostText = text
			u.boostTime.Text = text
		end
	end
end

local function onBoost()
	local secs = State.get("boostSeconds")
	local n = if type(secs) == "number" and secs == secs then math.max(0, secs) else 0
	boostEnds = os.clock() + n
	refreshBoost()
end

local function onRebirths()
	local r = State.get("rebirths")
	local n = if type(r) == "number" and r == r then math.max(0, math.floor(r)) + 1 else 1
	if n ~= season then
		season = n
		local u = ui
		if u then
			u.seasonValue.Text = if mode.labels then tostring(season) else "S" .. tostring(season)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Team accent

local function applyTeam(id: string?)
	local team = if id then Teams.ById[id] else nil
	if not team or id == teamId then
		return
	end
	teamId = id
	local primary = Color3.fromHex(team.primary)
	local secondary = Color3.fromHex(team.secondary)
	Kit.accent = primary
	local u = ui
	if u then
		if u.stripe then
			u.stripe.BackgroundColor3 = primary
		end
		u.livery.BackgroundColor3 = secondary
		u.livery.Visible = true
		u.tag.BackgroundColor3 = primary
		u.tagText.Text = string.upper(team.name)
		u.tagText.TextColor3 = if luminance(primary) > 0.55 then C.Carbon else C.Text
		-- a hairline in the secondary colour keeps dark team colours readable on carbon
		local found = u.tag:FindFirstChildOfClass("UIStroke")
		local edge: UIStroke = if found then found :: UIStroke else Kit.stroke(u.tag, secondary, 1.5, 0.2)
		edge.Color = secondary
		for _, e in entries do
			e.underline.BackgroundColor3 = primary
		end
		layout(true)
	end
	accentEvent:Fire(primary, team.id)
end

local function findTeam(): string?
	local content = workspace:FindFirstChild("Content")
	local plots = content and content:FindFirstChild("Plots")
	if plots then
		for _, m in plots:GetChildren() do
			if m:GetAttribute("OwnerUserId") == player.UserId then
				local tid = m:GetAttribute("TeamId")
				if type(tid) == "string" then
					return tid
				end
			end
		end
	end
	local tid = player:GetAttribute("TeamId")
	return if type(tid) == "string" then tid else nil
end

local function refreshTeam()
	local id = findTeam()
	if id then
		applyTeam(id)
	end
end

local function watchPlots()
	player:GetAttributeChangedSignal("TeamId"):Connect(refreshTeam)
	refreshTeam()
	local content = workspace:WaitForChild("Content", 60)
	local plots = content and content:WaitForChild("Plots", 60)
	if not plots then
		return
	end
	local function hook(m: Instance)
		m:GetAttributeChangedSignal("OwnerUserId"):Connect(refreshTeam)
	end
	for _, m in plots:GetChildren() do
		hook(m)
	end
	plots.ChildAdded:Connect(function(m: Instance)
		hook(m)
		refreshTeam()
	end)
	refreshTeam()
end

function TopBar.team(): string?
	return teamId
end

------------------------------------------------------------------------------------------------
-- Buttons API

function TopBar.registerButton(name: string, icon: string?, callback: () -> ()): TextButton
	assert(type(name) == "string" and #name > 0, "TopBar.registerButton: name must be a non-empty string")
	assert(type(callback) == "function", "TopBar.registerButton: callback must be a function")
	local u = ensureUi()
	local key = string.upper(name)
	local existing = byKey[key]
	if existing then
		existing.callback = callback
		existing.icon = icon
		existing.hasIcon = buildIcon(existing.iconHolder, icon, name)
		layout(false)
		return existing.button
	end

	local label = string.upper(name)
	local entry: Entry
	local button = Kit.button({
		Name = "Btn_" .. key,
		Text = "",
		Color = C.Carbon,
		Size = UDim2.fromOffset(BAR_H, BAR_H),
		Radius = 12,
		OnClick = function()
			local cb = entry and entry.callback
			if cb then
				task.spawn(cb)
			end
		end,
	})
	button.BackgroundTransparency = 0.12
	button.Selectable = true
	Kit.stroke(button, Color3.new(1, 1, 1), 1, 0.88)

	local holder = Instance.new("Frame")
	holder.Name = "Icon"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(20, 20)
	holder.ZIndex = 4
	holder.Parent = button

	local text = Kit.text({
		Name = "Label",
		Text = label,
		Font = Kit.Fonts.Bold,
		TextSize = 16,
		ZIndex = 4,
		Parent = button,
	})

	local underline = Kit.frame({
		Name = "Active",
		Size = UDim2.new(1, -20, 0, 3),
		AnchorPoint = Vector2.new(0.5, 1),
		Position = UDim2.new(0.5, 0, 1, -3),
		Color = Kit.accent,
		Radius = 2,
		ZIndex = 5,
		Parent = button,
	})
	underline.Visible = false

	local badge = Kit.frame({
		Name = "Badge",
		Size = UDim2.fromOffset(16, 16),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(1, -5, 0, 5),
		Color = BADGE_RED,
		Radius = 8,
		ZIndex = 6,
		Parent = button,
	})
	Kit.stroke(badge, C.Carbon, 2, 0)
	badge.Visible = false
	local badgeText = Kit.text({
		Name = "Count",
		Font = Kit.Fonts.NumberMedium,
		TextSize = 11,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 7,
		Parent = badge,
	})

	entry = {
		key = key,
		label = label,
		icon = icon,
		callback = callback,
		order = ORDER[key] or (10 + #entries),
		button = button,
		iconHolder = holder,
		text = text,
		badge = badge,
		badgeText = badgeText,
		underline = underline,
		hasIcon = buildIcon(holder, icon, name),
		textW = textWidth(label, 16),
	}
	table.insert(entries, entry)
	byKey[key] = entry
	button.Parent = u.buttons
	layout(true) -- the others slide aside if the bar is already up
	return button
end

function TopBar.setBadge(name: string, value: (boolean | number)?)
	local e = byKey[string.upper(name)]
	if not e then
		return
	end
	local n = if type(value) == "number" then math.floor(value) else 0
	local on = value == true or n > 0
	e.badge.Visible = on
	e.badgeText.Text = if n > 0 then (if n > 9 then "9+" else tostring(n)) else ""
	e.badge.Size = if n > 0 then UDim2.fromOffset(18, 18) else UDim2.fromOffset(12, 12)
end

function TopBar.setActive(name: string, on: boolean)
	local e = byKey[string.upper(name)]
	if not e then
		return
	end
	e.underline.BackgroundColor3 = Kit.accent
	e.underline.Visible = on
	e.button.BackgroundColor3 = if on then C.PanelLight else C.Carbon
end

------------------------------------------------------------------------------------------------
-- Show / init

local function show()
	local u = ui
	if not u or shown then
		return
	end
	shown = true
	layout(false)
	u.root.Position = rootTarget - UDim2.fromOffset(0, HIDE_LIFT)
	u.root.Visible = true
	-- tracked like the layout tweens, so a resize during the drop cancels it instead of being undone
	local drop = TweenService:Create(u.root, DROP, { Position = rootTarget })
	moving[u.root] = drop
	drop:Play()
end

function TopBar.init()
	if started then
		return
	end
	started = true
	ensureUi()
	layout(false)

	State.Changed:Connect(function(key: string)
		if key == "cash" then
			onCash()
		elseif key == "incomeRate" then
			onRate()
		elseif key == "boostSeconds" then
			onBoost()
		elseif key == "rebirths" then
			onRebirths()
		end
	end)

	local function watchCamera()
		local cam = workspace.CurrentCamera
		if cam then
			cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				layout(false)
			end)
		end
	end
	watchCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera()
		layout(false)
	end)
	pcall(function()
		GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
			layout(false)
		end)
	end)

	task.spawn(watchPlots)
	task.spawn(function()
		State.ready()
		onCash()
		onRate()
		onBoost()
		onRebirths()
		show()
	end)
	task.spawn(function()
		while true do
			task.wait(BOOST_TICK)
			if boostShown or boostEnds > os.clock() then
				refreshBoost()
			end
			-- pick up RaceHud's top stack if it was built after us (findStack throttles itself)
			if stackRef == nil and findStack() ~= nil then
				relayoutSoon()
			end
		end
	end)
end

return TopBar
