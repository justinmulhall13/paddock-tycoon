--!strict
-- The HQ tablet's base (split out of UI/Tablet, which requires it, as do its pages in this folder):
-- the layout constants, the data helpers (State.data is untrusted network data) and the UI
-- primitives every page builds with (text, buttons, Robux buttons, cards, meters, segmented
-- controls). Nothing here holds the tablet's own state.
local TextService = game:GetService("TextService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Economy = require(Shared.Config.Economy)
local Vehicles = require(Shared.Config.Vehicles)
local Tracks = require(Shared.Config.Tracks)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local Kit = require(script.Parent.Parent.Kit)
local State = require(script.Parent.Parent.Parent.State)
local player = game:GetService("Players").LocalPlayer
local C = Kit.Colors

local Base = {}

------------------------------------------------------------------------------------------------
-- Layout (design pixels; one UIScale fits the panel to the screen). Constants live in a few
-- tables rather than one local each: a Luau function (this chunk included) has 200 registers.

local TOUCH = 56 -- height of every button, tab and segment
local PAD = 16
local GAP = 12

local L = {
	REF_W = 1280, -- usable screen (points) that shows the tablet at scale 1
	REF_H = 800,
	MAX_W = 1120, -- largest panel
	MAX_H = 720,
	MIN_W = 376, -- below this the scale shrinks instead of the panel
	MIN_H = 340,
	MIN_SCALE = 0.5,
	MAX_SCALE = 1.2,
	TOUCH_SCALE = 0.84, -- preferred touch scale (TOUCH = 47 screen px)
	TOUCH_MIN = 44 / 56, -- hard touch floor: TOUCH (56) design px never drop under 44 screen px
	GUTTER = 12, -- screen px kept clear around the panel
	MENU_CLEAR_W = 760, -- screen px right of the side menu that the panel needs to sit there
	HEADER_H = 72,
	HEADER_TRIM = 3 + Kit.KERB_H + 3, -- under the header: an outline, the red and white kerb, an outline
	CAP_W = 56 + 16 + 22, -- the header's carbon end-cap: the close button (TOUCH), its 16 px margin, room for the rake
	PIT_TAIL = 62, -- px after the header plate's rake that its two speed slashes take
	TITLE_SIZE = 32,
	TITLE_MIN = 20, -- a title shrinks to this before it falls back to its short form (MODE_SHORT)
	CASH_W = 188, -- the cash pill, its green Robux "+" included; wide enough for "+$1.25M a second"
	PLUS_W = 40,
	TAB_MIN = 104,
	TAB_MAX = 156,
	TAB_GAP = 6,
	SHORT_H = 360, -- content heights below this (phones in landscape) get the compact layouts
	SCROLL_ROOM = 14, -- a 4 px inset for the left outline, then room for the scroll bar (ribbons overhang into it)
	SECTION_H = 52,
	HEAD_H = 34, -- coloured header strip on a card (plus a 3 px dark rule under it)
	HEAD_TAIL = 96, -- a card header's dark end after its raked plate: the rake, a white slash, a short label
	CAR_CARD_W = 300,
	CAR_CARD_H = 266,
	ROBUX_W = 104, -- a Robux button's default width (callers resize it)
	PROMO_H = 68, -- the 2x Cash / VIP strip at the top of TEAM
	STRIP_H = 64, -- the garage's Robux pass tiles (2X CASH, VIP, FLYING CAR)
	STRIP_TILE_MIN = 320, -- narrower than this a tile drops off the row (lowest priority first)
	RIBBON_ROOM = 28, -- a ribbon perches on its tile's top edge, standing this far above it (its outline included)
	RIBBON_DIP = 4, -- and reaching only this far down, clear of the price pill
	SMALLEST_TEXT = 15, -- smallest design text: the desktop scale never draws it under 14 px
	SHADE_ALPHA = 0.5,
	SEATED_OPEN_SPEED = 5, -- studs/s (8 km/h): in a car the garage opens below this
	SEATED_CLOSE_SPEED = 12, -- studs/s (19 km/h): an open garage closes once the car passes this
	SEATED_POLL = 0.2, -- seconds between those speed checks while the garage is open in a car
	OFFICE_LEAVE = 16, -- studs from where you used the kiosk (its prompt reaches 8): further closes the office
	OFFICE_POLL = 0.25,
	REPLY_TIMEOUT = 10,
	STATUS_HOLD = 2.8,
	FINAL_REBIRTH = Catalog.MAX_GATED_REBIRTH + 6, -- Purchases.newSeason stops here
	AI_ROW_STEP = 44, -- TEAM's AI DRIVERS card: one row per seat (Economy.MAX_AI_DRIVERS)
	AI_HINT_Y = 48 + Economy.MAX_AI_DRIVERS * 44 + 6, -- the hint under the last row
}

local P = { -- palette on top of Kit.Colors
	CARD = C.PanelLight,
	CARD_LOCKED = C.PanelDark,
	INNER = C.PanelDark, -- wells inside a card
	DIM = Color3.fromRGB(160, 182, 230), -- muted text, still readable on the blue cards
	BODY_TEXT = C.SubText,
	DRIVE_COLOR = C.Orange,
	GHOST = C.Blue, -- neutral buttons
	SEG_BG = C.PanelDark,
	RESET_RED = Color3.fromRGB(255, 104, 104),
	EXCLUSIVE = C.Purple,
	CASH_UP = Color3.fromRGB(200, 255, 210),
}

local TI = {
	OPEN_INFO = TweenInfo.new(0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	CLOSE_INFO = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
	PAGE_INFO = TweenInfo.new(0.26, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	QUICK = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	PULSE_INFO = TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
}

local PANEL_NAME = "Tablet" -- shared LocalPlayer attribute "OpenPanel": one panel open at a time

-- Two modes share the window: the HQ button's garage, and the office the kiosk opens.
local TABS = { "Garage", "Team", "Season" }
local TAB_LABEL: { [string]: string } = { Garage = "GARAGE", Team = "TEAM", Season = "SEASON" }
local MODE_TABS: { [string]: { string } } = { Garage = { "Garage" }, Office = { "Team", "Season" } }
-- A mode with one tab (the garage) hides the tab strip, so its title says what it is.
local MODE_TITLE: { [string]: string } = { Garage = "HQ GARAGE", Office = "TEAM OFFICE" }
local MODE_SHORT: { [string]: string } = { Garage = "GARAGE", Office = "OFFICE" } -- titles on panels too narrow for the full one
local OFFICE_TAG = "TeamOffice" -- CollectionService tag on the kiosk's ProximityPrompt (Build/Facility)

local ASSIST_TEXT: { [string]: string } = {
	Full = "Traction control, anti-lock brakes, stability and steering help. The gearbox is always automatic.",
	Standard = "Traction control and anti-lock brakes. Pick an automatic or manual gearbox.",
	Pro = "No driver aids at all. Every bit of grip is up to you.",
}
local DOOR_TEXT: { [string]: string } = {
	Locked = "Only you can walk through the laser door.",
	Friends = "You and your Roblox friends can come in.",
	Open = "Anyone on the server can walk into your paddock.",
}
-- before the Owner Door is bought the gap in the fence is a rusty gate anyone can come through
local DOOR_RUSTY = "A rusty gate: anyone can walk or drive in. Buy the Owner Door to lock it."

-- Preallocated UDim2s for repainted cards (no UDim2 churn while repainting).
local U = {
	-- DRIVE / Robux / locked button along a garage card's bottom edge
	BTN_LEFT_POS = UDim2.new(0, 12, 1, -(TOUCH + 12)),
	BTN_FULL = UDim2.new(1, -24, 0, TOUCH),
	-- lap cash amount: the full card width
	AMOUNT_WIDE = UDim2.new(1, -36, 0, 50),
}

------------------------------------------------------------------------------------------------
-- Data helpers (State.data is untrusted network data: every read is type-checked)

local EMPTY: { [any]: any } = table.freeze({}) :: any

local function num(v: any, default: number?): number
	if type(v) == "number" and v == v and v < math.huge and v > -math.huge then
		return v
	end
	return default or 0
end

local function str(v: any): string?
	return if type(v) == "string" then v else nil
end

local function tbl(v: any): { [any]: any }
	return if type(v) == "table" then v else EMPTY
end

local function ownedSet(): { [string]: any }
	return tbl(State.data.owned)
end

local function rebirthCount(): number
	return math.max(0, math.floor(num(State.data.rebirths)))
end

local function cashNow(): number
	return num(State.data.cash)
end

local derivedFor: any = nil
local derivedLocal: { [string]: any } = EMPTY
-- The server's derived state, or the same thing computed locally before the first Sync.
local function derivedNow(): { [string]: any }
	local d = State.data.derived
	if type(d) == "table" then
		return d
	end
	local owned = ownedSet()
	if derivedFor ~= owned then
		derivedFor = owned
		derivedLocal = Progress.derive(owned, 0) :: any
	end
	return derivedLocal
end

-- Opening the tablet computes that stand-in afresh on its next read.
local function resetDerived()
	derivedFor = nil
end

local function trackTier(): number
	return math.floor(num(derivedNow().trackTier))
end

local function trackName(tier: number): string
	local t = Tracks.byTier(tier)
	return if t then t.name else "a bigger circuit"
end

local function vehicleName(id: string?): string
	if id == nil or id == "" then
		return "Unknown car"
	end
	if id == "Foot" then
		return "On foot"
	end
	local v = Vehicles.ById[id]
	return if v then v.name else id
end

local function kmh(vmax: number): number
	return math.floor(vmax * Vehicles.DISPLAY_SPEED_SCALE + 0.5)
end

local function raceState(): string
	return str(workspace:GetAttribute("RaceState")) or Races.States.Idle
end

-- entered in the current race and not yet let go at the leaderboards past the flag (Races.held)
local function enteredRace(): boolean
	local id = workspace:GetAttribute("RaceId")
	return Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished"))
end

local function raceLive(): boolean
	local s = raceState()
	return s == Races.States.Grid or s == Races.States.Lights or s == Races.States.Racing or s == Races.States.Finishing
end

local function myTeam(): Teams.Team?
	local id = player:GetAttribute("TeamId")
	return if type(id) == "string" then Teams.ById[id] else nil
end

local teamColor: () -> Color3
do
	local function vivid(hex: string): Color3?
		local c = Color3.fromHex(hex)
		local _, _, v = c:ToHSV()
		return if v >= 0.45 then c else nil
	end

	-- The team colour that reads best on a dark panel (navy / racing green fall back to a livery
	-- colour that does).
	function teamColor(): Color3
		local t = myTeam()
		if not t then
			return Kit.accent
		end
		return vivid(t.primary) or vivid(t.secondary) or vivid(t.accent) or Kit.accent
	end
end

local function escapeRich(s: string): string
	return (string.gsub(string.gsub(string.gsub(s, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

------------------------------------------------------------------------------------------------
-- Vehicle classes

local CLASS_COLOR: { [string]: Color3 } = {
	Bicycle = C.Green,
	Kart = C.Yellow,
	Formula = C.Blue,
	Motorbike = C.Orange,
	GP = C.Red,
	Hyper = P.EXCLUSIVE,
	Aero = Color3.fromRGB(30, 196, 184),
}

------------------------------------------------------------------------------------------------
-- UI primitives

-- Every label takes the Kit's crisp text stroke: it switches itself on for light text at 18 px
-- and up, and stays off on small or dark text.
local function txt(parent: Instance, name: string, text: string, font: Font, size: number, color: Color3, pos: UDim2, dim: UDim2, xAlign: Enum.TextXAlignment?): TextLabel
	local t = Kit.text({
		Name = name,
		Text = text,
		Font = font,
		TextSize = size,
		Color = color,
		Position = pos,
		Size = dim,
		XAlign = xAlign,
		Outline = true,
		Parent = parent,
	})
	t.TextTruncate = Enum.TextTruncate.AtEnd
	return t
end

-- Short body copy: BuilderSans, never under SMALLEST_TEXT.
local function caption(parent: Instance, name: string, text: string, pos: UDim2, dim: UDim2, color: Color3?, xAlign: Enum.TextXAlignment?): TextLabel
	return txt(parent, name, text, Kit.Fonts.Body, L.SMALLEST_TEXT, color or C.SubText, pos, dim, xAlign)
end

-- Wrapped body copy, top aligned (descriptions, hints).
local function para(parent: Instance, name: string, size: number, color: Color3, pos: UDim2, dim: UDim2): TextLabel
	local t = txt(parent, name, "", Kit.Fonts.Body, size, color, pos, dim)
	t.TextWrapped = true
	t.TextYAlignment = Enum.TextYAlignment.Top
	return t
end

-- A title on one line: the largest whole TextSize from maxSize down to minSize at which it fits
-- `width` design px (FredokaOne metrics), truncated below that. Whole sizes keep the text crisp
-- where TextScaled would not.
local function fitSize(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize do
		local w = TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X
		if w <= width then
			break
		end
		size -= 1
	end
	return size
end

local function fitTitle(label: TextLabel, maxSize: number, minSize: number, width: number)
	local size = fitSize(label.Text, maxSize, minSize, width)
	if label.TextSize ~= size then
		label.TextSize = size
	end
end

local function button(parent: Instance, name: string, text: string, color: Color3, onClick: () -> ()): TextButton
	return Kit.button({
		Name = name,
		Text = text,
		Color = color,
		TextSize = 20,
		Font = Kit.Fonts.Button,
		Size = UDim2.fromOffset(140, TOUCH),
		Radius = 12,
		OnClick = onClick,
		Parent = parent,
	})
end

-- Writes only what changed. Disabled buttons stay clickable so they can explain themselves; their
-- text stays solid (white with its dark stroke on the grey fill), never faded.
local function setButton(b: TextButton, enabled: boolean, text: string, color: Color3)
	if b.Text ~= text then
		b.Text = text
	end
	local bg = if enabled then color else C.Disabled
	if b.BackgroundColor3 ~= bg then
		b.BackgroundColor3 = bg
	end
	local fg = Kit.inkOn(bg, b.TextSize)
	if b.TextColor3 ~= fg then
		b.TextColor3 = fg
	end
	if b.TextTransparency ~= 0 then
		b.TextTransparency = 0
	end
end

-- A Robux button's face: green fill, "<prefix> <glyph> 1,234" (the glyph in BuilderSans).
local function setRobux(b: TextButton, price: string, prefix: string?)
	local text = if prefix then prefix .. " " .. Kit.robuxRich(price) else Kit.robuxRich(price)
	b.RichText = true
	if b.Text ~= text then
		b.Text = text
	end
	if b.BackgroundColor3 ~= C.Robux then
		b.BackgroundColor3 = C.Robux
	end
	if b.TextColor3 ~= C.Text then
		b.TextColor3 = C.Text
	end
end

local function robuxButton(parent: Instance, name: string, onClick: () -> ()): TextButton
	return Kit.robuxButton({
		Name = name,
		Price = "...",
		Size = UDim2.fromOffset(L.ROBUX_W, TOUCH),
		TextSize = 22,
		Radius = 12,
		OnClick = onClick,
		Parent = parent,
	})
end

local teamHeads: { Frame } = {} -- card header strips recoloured when the team changes
local headRight: { [Frame]: TextLabel } = {} -- a card header's right-hand label (headLabel): the plate stops short of it
local headLayouts: { [Frame]: () -> () } = {}

local RAKE_TAN = math.tan(math.rad(Kit.RAKE))

-- A gui's width in design px: its offset, or for a scale-sized one its AbsoluteSize over the
-- UIScales it draws under (0 before it is laid out).
local function designWidth(gui: GuiObject): number
	local sx = gui.Size.X
	if sx.Scale == 0 and sx.Offset > 0 then
		return sx.Offset
	end
	local k = 1
	local node: Instance? = gui
	while node and node:IsA("GuiObject") do
		local u = node:FindFirstChildOfClass("UIScale")
		if u then
			k *= u.Scale
		end
		node = node.Parent
	end
	return if k > 0 then gui.AbsoluteSize.X / k else 0
end

local function labelWidth(t: TextLabel): number
	local font = if t.FontFace.Family == Kit.Fonts.Title.Family then Enum.Font.FredokaOne else Enum.Font.BuilderSansExtraBold
	return math.ceil(TextService:GetTextSize(t.Text, t.TextSize, font, Vector2.new(4096, 4096)).X)
end

-- A card: light blue, top-lighter gradient, solid dark outline. With a title it gets a header
-- strip in the Kit's racing trim: a dark base with the coloured plate (headColor, or the team
-- colour) carrying the title, raked off near the right end with a white speed slash after it, and
-- a dark rule under it. Returns the card, its header (recolour it with head.BackgroundColor3: the
-- plate and the title ink follow) and the title label.
local function card(parent: Instance, name: string, headColor: Color3?, title: string?): (Frame, Frame?, TextLabel?)
	local f = Kit.frame({ Name = name, Color = P.CARD, Radius = 12, Size = UDim2.fromOffset(200, 100), Parent = parent })
	Kit.gradient(f, Color3.new(1, 1, 1), Color3.fromRGB(212, 214, 226), 90).Name = "Shade"
	Kit.stroke(f).Name = "Edge"
	if title == nil then
		return f, nil, nil
	end
	local color = headColor or teamColor()
	-- the head carries the colour (callers recolour it); the base and the plate draw it
	local head = Kit.frame({ Name = "Head", Color = color, Transparency = 1, Radius = 12, Size = UDim2.new(1, 0, 0, L.HEAD_H), ZIndex = 2, Parent = f })
	local base = Kit.frame({ Name = "Base", Color = C.PanelDark, Radius = 12, ZIndex = 2, Parent = head })
	Kit.frame({ Name = "Square", Color = C.PanelDark, Radius = 0, Position = UDim2.new(0, 0, 1, -12), Size = UDim2.new(1, 0, 0, 12), ZIndex = 2, Parent = base })
	local plate = Kit.rakedPlate(base, color, 120, {
		Name = "Plate",
		PanelHeight = L.HEAD_H,
		Radius = 12,
		PanelColor = C.PanelDark,
		SquareBottom = true,
		Stroke = 3,
		Slash = C.White,
		ZIndex = 2,
	})
	Kit.frame({ Name = "HeadEdge", Color = C.Outline, Radius = 0, Position = UDim2.fromOffset(0, L.HEAD_H), Size = UDim2.new(1, 0, 0, 3), ZIndex = 2, Parent = f })
	local label = txt(head, "Title", title, Kit.Fonts.Title, 20, Kit.inkOn(color, 20), UDim2.fromOffset(14, 0), UDim2.new(0, 100, 1, 0))
	label.ZIndex = 3
	-- the plate runs to HEAD_TAIL short of the right edge (further for a right-hand label), never
	-- shorter than its title, and its rake's clip stays clear of the card's right corners
	local lean = math.ceil(L.HEAD_H / 2 * RAKE_TAN)
	local lastPw = -1
	local function layoutHead()
		local w = designWidth(f)
		if w <= 0 then
			return
		end
		local tail = L.HEAD_TAIL
		local right = headRight[head]
		if right and right.Visible and right.Text ~= "" then
			tail = math.max(tail, labelWidth(right) + 14 + 64)
		end
		local need = 14 + labelWidth(label) + lean + 12
		local pw = math.round(math.max(40, math.min(math.max(need, w - tail), w - 89)))
		if pw ~= lastPw then
			lastPw = pw
			plate.setWidth(pw)
			label.Size = UDim2.new(0, math.max(20, pw - 14 - lean - 4), 1, 0)
		end
	end
	headLayouts[head] = layoutHead
	layoutHead()
	f:GetPropertyChangedSignal("Size"):Connect(layoutHead)
	f:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if f.Size.X.Scale ~= 0 then
			layoutHead() -- a card sized by scale (DRIVING) follows the panel's width
		end
	end)
	label:GetPropertyChangedSignal("Text"):Connect(layoutHead)
	label:GetPropertyChangedSignal("TextSize"):Connect(layoutHead)
	head:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
		plate.setColor(head.BackgroundColor3)
		label.TextColor3 = Kit.inkOn(head.BackgroundColor3, label.TextSize)
	end)
	if headColor == nil then
		table.insert(teamHeads, head)
	end
	return f, head, label
end

-- Chunky progress bar: a dark well with a solid outline and a rounded fill.
local function meter(parent: Instance, name: string, pos: UDim2, dim: UDim2, color: Color3): (Frame, Frame)
	local track = Kit.frame({ Name = name, Color = C.Carbon, Radius = 6, Position = pos, Size = dim, Parent = parent })
	Kit.stroke(track, C.Outline, 2, 0)
	local fill = Kit.frame({ Name = "Fill", Color = color, Radius = 6, Size = UDim2.fromScale(0, 1), ZIndex = 2, Parent = track })
	return track, fill
end

local function setFill(fill: Frame, fraction: number)
	local f = math.clamp(fraction, 0, 1)
	if math.abs(fill.Size.X.Scale - f) > 0.0005 then
		fill.Size = UDim2.fromScale(f, 1)
	end
end

-- Segmented switch (assists, gearbox, door): a sliding white knob behind the chosen segment.
export type Segmented = {
	root: Frame,
	knob: Frame,
	buttons: { TextButton },
	values: { string },
	value: string,
	locked: { [string]: boolean },
	segW: number,
	tween: Tween?,
}

local function segmented(parent: Instance, name: string, values: { string }, labels: { string }, onPick: (string) -> ()): Segmented
	local root = Kit.frame({ Name = name, Color = P.SEG_BG, Radius = 12, Size = UDim2.fromOffset(300, TOUCH), Parent = parent })
	Kit.stroke(root).Name = "Edge"
	local knob = Kit.frame({
		Name = "Knob",
		Color = C.White,
		Radius = 10,
		Size = UDim2.fromOffset(92, TOUCH - 8),
		Position = UDim2.fromOffset(4, 4),
		ZIndex = 2,
		Parent = root,
	})
	Kit.stroke(knob, C.Outline, 2, 0)
	Kit.bevel(knob, 4)
	local seg: Segmented = {
		root = root,
		knob = knob,
		buttons = {},
		values = values,
		value = values[1],
		locked = {},
		segW = 100,
		tween = nil,
	}
	for i, v in values do
		local b = Instance.new("TextButton")
		b.Name = v
		b.AutoButtonColor = false
		b.BackgroundTransparency = 1
		b.Text = labels[i]
		b.FontFace = Kit.Fonts.Title
		b.TextSize = 18
		b.TextColor3 = C.Text
		b.ZIndex = 3
		Kit.textStroke(b)
		b.Parent = root
		b.Activated:Connect(function()
			Kit.playClick()
			onPick(v)
		end)
		seg.buttons[i] = b
	end
	return seg
end

local function segPaint(s: Segmented, animate: boolean)
	local index = 1
	for i, v in s.values do
		if v == s.value then
			index = i
		end
	end
	local target = UDim2.fromOffset((index - 1) * s.segW + 4, 4)
	if s.tween then
		s.tween:Cancel()
		s.tween = nil
	end
	if animate then
		s.tween = Kit.tween(s.knob, TI.QUICK, { Position = target })
	else
		s.knob.Position = target
	end
	for i, b in s.buttons do
		local v = s.values[i]
		b.TextColor3 = if i == index then C.Ink elseif s.locked[v] then C.Disabled else C.Text
	end
end

local function segLayout(s: Segmented, width: number)
	local n = #s.values
	s.segW = math.floor(width / n)
	s.root.Size = UDim2.fromOffset(s.segW * n, TOUCH)
	s.knob.Size = UDim2.fromOffset(s.segW - 8, TOUCH - 8)
	for i, b in s.buttons do
		b.Size = UDim2.fromOffset(s.segW, TOUCH)
		b.Position = UDim2.fromOffset((i - 1) * s.segW, 0)
		-- labels are whole words ("AUTOMATIC"): a narrow segment shrinks its text a little
		b.TextSize = fitSize(b.Text, 18, 14, s.segW - 12)
	end
	segPaint(s, false)
end

local function segSet(s: Segmented, value: string, animate: boolean)
	if s.value ~= value then
		s.value = value
		segPaint(s, animate)
	end
end

Base.TOUCH = TOUCH
Base.PAD = PAD
Base.GAP = GAP
Base.L = L
Base.P = P
Base.TI = TI
Base.PANEL_NAME = PANEL_NAME
Base.TABS = TABS
Base.TAB_LABEL = TAB_LABEL
Base.MODE_TABS = MODE_TABS
Base.MODE_TITLE = MODE_TITLE
Base.MODE_SHORT = MODE_SHORT
Base.OFFICE_TAG = OFFICE_TAG
Base.ASSIST_TEXT = ASSIST_TEXT
Base.DOOR_TEXT = DOOR_TEXT
Base.DOOR_RUSTY = DOOR_RUSTY
Base.U = U
Base.num = num
Base.str = str
Base.tbl = tbl
Base.ownedSet = ownedSet
Base.rebirthCount = rebirthCount
Base.cashNow = cashNow
Base.derivedNow = derivedNow
Base.resetDerived = resetDerived
Base.trackTier = trackTier
Base.trackName = trackName
Base.vehicleName = vehicleName
Base.kmh = kmh
Base.enteredRace = enteredRace
Base.raceLive = raceLive
Base.myTeam = myTeam
Base.teamColor = teamColor
Base.escapeRich = escapeRich
Base.CLASS_COLOR = CLASS_COLOR
Base.txt = txt
Base.caption = caption
Base.para = para
Base.fitSize = fitSize
Base.fitTitle = fitTitle
Base.button = button
Base.setButton = setButton
Base.setRobux = setRobux
Base.robuxButton = robuxButton
Base.teamHeads = teamHeads
Base.headRight = headRight
Base.headLayouts = headLayouts
Base.RAKE_TAN = RAKE_TAN
Base.card = card
Base.meter = meter
Base.setFill = setFill
Base.segmented = segmented
Base.segPaint = segPaint
Base.segLayout = segLayout
Base.segSet = segSet

return Base
