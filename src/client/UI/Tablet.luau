--!strict
-- HQ tablet, in the Kit's Roblox simulator style (blue window, team-colour header strip, chunky
-- outlined cards with coloured header strips, big buttons). Nothing on it buys a cash upgrade:
-- upgrades are bought on the walk-over pads round the paddock (Server/BuyPads), so players walk
-- round and find them. It opens in one of two modes:
--
--   HQ (the TopBar "HQ" button or B): the GARAGE only, titled HQ GARAGE with no tab strip. A
--             Robux strip on top (2X CASH, VIP, FLYING CAR: the passes not owned yet, live
--             prices, as many as fit one row), the driving settings: assists (SetAssists) and
--             gearbox (player attribute Gearbox), then the vehicles you own with DRIVE
--             (SpawnVehicle), the one you drive now or drove last marked, cars new since you
--             joined marked NEW, the next car up the ladder as a locked card that says where to
--             find it, and the Robux cars with their Robux buy button.
--   TEAM OFFICE (the "Team Office" prompt on the kiosk inside your own HQ, Build/Facility):
--     TEAM    the 2x Cash / VIP strip, owner door (SetDoor), lap cash (what a lap pays now and the
--             AI drivers' passive rate, both from the server), AI drivers (plot attributes), Grand
--             Prix stats and the lap record of every plot track (per track, any vehicle).
--     SEASON  the New Season: requirements, fee, next multiplier and a confirm dialog that
--             spells out what resets.
--
-- Robux is always one tap away (Config/Shop keys through the Shop module; no ids here): a green
-- "+" beside the header cash opens the shop's cash tab, the garage leads with its pass strip and
-- Robux cars buy straight from their garage card, the office leads with 2x Cash (then VIP), and
-- the Grand Prix and season cards offer Race Day and the season fee (the
-- fee goes through the confirm dialog: bought with a complete plot, it starts the season). Robux
-- prices show the U+E002 glyph. Nothing here sells for cash.
--
-- Close with the close button, gamepad B, a tap outside the panel, or the HQ button or B again
-- (they close the garage, and turn an open office into the garage); the office also closes when
-- you walk away from its kiosk. Escape is left to the Roblox menu: closing with it too opened
-- that menu, which then held the driving keys until a second Escape. It never opens in a race (a
-- Notify toast says why) and closes itself if one starts, so the timing tower (left) is never
-- covered. In a car the garage opens once the car is nearly stopped, so you can pick another car
-- without getting out (DRIVE swaps it in place), and closes again if the car drives off; sitting
-- down closes an open tablet, and the office is on foot only. Like Shop and Rewards it takes
-- the LocalPlayer attribute "OpenPanel" ("Tablet") while open and closes when another panel takes
-- it. Kiosk prompts on other teams' plots are switched off on this client.
--
-- Public API: Tablet.init(), Tablet.open(tab: string?) ("Garage", and "Upgrades" from before
-- the pads, open the garage; "Team" | "Season" open the office), Tablet.openOffice(tab: string?),
-- Tablet.close(), Tablet.toggle(), Tablet.isOpen(): boolean
--
-- Performance: the shell is built once in init(). The garage list is virtualised: only the cards
-- in view (plus one row either side) are bound, drawn from a pool that grows to the largest
-- visible count and is recycled on scroll. Nothing runs per frame. State changes are coalesced
-- into one deferred refresh, and a closed tablet only keeps the HQ button's badge (cars bought
-- since you last opened the garage and not yet driven) current.
local CollectionService = game:GetService("CollectionService")
local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local TextService = game:GetService("TextService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local ShopConfig = require(Shared.Config.Shop)
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Economy = require(Shared.Config.Economy)
local Vehicles = require(Shared.Config.Vehicles)
local Tracks = require(Shared.Config.Tracks)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local RewardsConfig = require(Shared.Config.Rewards)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local State = require(script.Parent.Parent.State)
local DriveController = require(script.Parent.Parent.Controllers.DriveController)

local Tablet = {}

local player = game:GetService("Players").LocalPlayer
local C = Kit.Colors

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
type Segmented = {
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

------------------------------------------------------------------------------------------------
-- Shell, status line and remote calls

type ShellUi = {
	shade: ScreenGui,
	shadeButton: TextButton,
	gui: ScreenGui,
	holder: Frame,
	fitScale: UIScale,
	body: Frame,
	popScale: UIScale,
	panel: Frame,
	content: Frame,
	pages: { [string]: Frame },
	status: Frame,
	statusText: TextLabel,
	statusLimit: UISizeConstraint,
	statusDot: Frame,
}

type HeaderUi = {
	root: Frame, -- the pit header across the top of the window; its BackgroundColor3 is the team colour (the plate follows)
	rake: Kit.RakedPlate, -- the team-colour plate, its speed slashes and the carbon end-cap behind the close button
	title: TextLabel,
	tabs: Frame,
	tabButtons: { [string]: TextButton },
	tabBadges: { [string]: TextLabel },
	cashBlock: Frame,
	cash: TextLabel,
	income: TextLabel,
	plus: TextButton,
	close: TextButton,
}

local sh: ShellUi = nil :: any
local hd: HeaderUi = nil :: any
local built = false
local isOpen = false
local currentMode = "Garage" -- "Garage" (the HQ button) or "Office" (the kiosk)
local currentTab = "Garage"
local tabWidth = L.TAB_MIN
local panelW, panelH = L.MAX_W, L.MAX_H
local contentW, contentH = 600, 400
local laidOut = false
local closeTablet: () -> () -- forward: Tablet.close
local repaintAfford: () -> () -- forward: repaints the garage buttons and the tab badges
local selectTab: (string, boolean) -> () -- forward

local flash: (string, string?) -> ()
do
	local statusToken = 0
	local statusTween: Tween? = nil

	function flash(text: string, kind: string?)
		if not built then
			return
		end
		statusToken += 1
		local token = statusToken
		local color = if kind == "Good" then C.Green elseif kind == "Bad" then C.Red elseif kind == "Gold" then C.Gold else C.SubText
		sh.statusText.Text = text
		sh.statusDot.BackgroundColor3 = color
		if statusTween then
			statusTween:Cancel()
		end
		sh.status.Visible = true
		sh.status.Position = UDim2.new(0, PAD, 1, 16)
		statusTween = Kit.tween(sh.status, TI.QUICK, { Position = UDim2.new(0, PAD, 1, -14) })
		task.delay(L.STATUS_HOLD, function()
			if statusToken ~= token then
				return
			end
			local t = Kit.tween(sh.status, TI.CLOSE_INFO, { Position = UDim2.new(0, PAD, 1, 60) })
			statusTween = t
			t.Completed:Once(function(state)
				if state == Enum.PlaybackState.Completed and statusToken == token then
					sh.status.Visible = false
				end
			end)
		end)
	end
end

-- Invokes a RemoteFunction off-thread and calls done(ok, msg) exactly once. Replies are validated
-- (ok must be true, msg a short string), and a missing handler times out instead of hanging.
local function request(name: string, done: (boolean, string?) -> (), ...: any)
	local args = table.pack(...)
	local finished = false
	task.spawn(function()
		local okCall, a, b = pcall(function()
			return Net.func(name):InvokeServer(table.unpack(args, 1, args.n))
		end)
		if finished then
			return
		end
		finished = true
		if not okCall then
			done(false, "Couldn't reach the server. Try again.")
			return
		end
		local msg = if type(b) == "string" and #b > 0 then string.sub(b, 1, 140) else nil
		done(a == true, msg)
	end)
	task.delay(L.REPLY_TIMEOUT, function()
		if not finished then
			finished = true
			done(false, "No reply from the server. Try again in a moment.")
		end
	end)
end

-- Sibling UI modules (Notify, Shop), required on first use so a missing or broken module never
-- breaks the tablet. Main.client.luau is what initialises them.
local sibling: (string) -> any
do
	local siblings: { [string]: any } = {}

	function sibling(name: string): any
		local cached = siblings[name]
		if cached ~= nil then
			return if cached == false then nil else cached
		end
		local api: any = false
		local mod = script.Parent:FindFirstChild(name)
		if mod and mod:IsA("ModuleScript") then
			local ok, result = pcall((require :: any), mod)
			if ok and type(result) == "table" then
				api = result
			end
		end
		siblings[name] = api
		return if api == false then nil else api
	end
end

-- A toast through Notify, for messages that matter after the tablet has closed (or when it
-- refuses to open).
local function notify(text: string, kind: string)
	local api = sibling("Notify")
	if api and type(api.show) == "function" then
		pcall(api.show, text, kind)
	end
end

-- Opens the Robux shop ("Passes" by default, "Products" for cash and boosts); true when the shop
-- actually opened.
local function openShop(tab: string?): boolean
	local api = sibling("Shop")
	if not api or type(api.open) ~= "function" then
		return false
	end
	local okOpen = pcall(api.open, tab or "Passes")
	local okState, state = pcall(function(): any
		return api.isOpen()
	end)
	local opened = okOpen and okState and state == true
	if opened then
		closeTablet() -- the shop also takes OpenPanel, which closes the tablet anyway
	end
	return opened
end

-- Robux shortcuts, by Config/Shop key. The Shop module owns prices and prompts (live price,
-- unpublished ids, already-owned passes); this only reads its price text and asks it to prompt.
local robuxPrice: (string) -> string
local promptRobux: (string) -> ()
local ownsPass: (string) -> boolean
do
	-- the digits of Shop.priceText ("R$ 1,299" or the glyph form), else the config price
	function robuxPrice(key: string): string
		local api = sibling("Shop")
		if api and type(api.priceText) == "function" then
			local ok, s = pcall(api.priceText, key)
			if ok and type(s) == "string" then
				local digits = string.match(s, "%d[%d,]*")
				if digits then
					return digits
				end
			end
		end
		local pass = ShopConfig.PassByKey[key]
		if pass then
			return Format.commas(pass.price)
		end
		local product = ShopConfig.ProductByKey[key]
		return if product then Format.commas(product.price) else "..."
	end

	function promptRobux(key: string)
		local api = sibling("Shop")
		if api and type(api.prompt) == "function" and pcall(api.prompt, key) then
			return
		end
		if not openShop(if ShopConfig.ProductByKey[key] then "Products" else "Passes") then
			flash("The shop isn't ready yet. Try again in a moment.", "Info")
		end
	end

	function ownsPass(key: string): boolean
		return tbl(State.data.passes)[key] == true
	end
end

------------------------------------------------------------------------------------------------
-- Virtualised card grid: sections of fixed-size cells in a ScrollingFrame. Only the cells near
-- the viewport are bound; cells and section headers are pooled and recycled.

type Section = { key: string, title: string, sub: string, color: Color3, first: number, count: number }

type HeaderCell = { root: Frame, bar: Frame, title: TextLabel, sub: TextLabel, ver: number }

type Grid = {
	scroller: ScrollingFrame,
	top: Frame,
	topH: number,
	minW: number,
	cellH: number,
	width: number,
	viewH: number,
	cols: number,
	cellW: number,
	items: { any },
	sections: { Section },
	itemX: { number },
	itemY: { number },
	headerY: { number },
	total: number,
	minTotal: number,
	cells: { [number]: any },
	free: { any },
	headers: { [number]: HeaderCell },
	freeHeaders: { HeaderCell },
	lo: number,
	hi: number,
	version: number,
	make: (Grid) -> any,
	bind: (any, any) -> (),
}

local gridSetData: (Grid, { any }, { Section }) -> ()
local gridResize: (Grid, number, number, number) -> ()
local gridEach: (Grid, (any) -> ()) -> ()
local addSection: ({ any }, { Section }, string, string, Color3, { any }, string) -> ()
local newScroller: (Instance, string) -> ScrollingFrame
local newGrid: (Instance, number, number, (Grid) -> any, (any, any) -> ()) -> Grid
do
	local function firstAtOrAfter(ys: { number }, n: number, y: number): number
		local lo, hi = 1, n + 1
		while lo < hi do
			local mid = (lo + hi) // 2
			if ys[mid] < y then
				lo = mid + 1
			else
				hi = mid
			end
		end
		return lo
	end

	local function makeHeaderCell(g: Grid): HeaderCell
		local root = Instance.new("Frame")
		root.Name = "Section"
		root.BackgroundTransparency = 1
		root.Size = UDim2.fromOffset(g.width, L.SECTION_H)
		root.Visible = false
		root.Parent = g.scroller
		local row = Instance.new("Frame")
		row.Name = "Row"
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 1, -8)
		row.Parent = root
		local list = Kit.list(row, 10, true)
		list.VerticalAlignment = Enum.VerticalAlignment.Center
		-- a chunky outlined colour tab, then the title and a short count
		local bar = Kit.frame({ Name = "Bar", Size = UDim2.fromOffset(14, 30), Radius = 7, LayoutOrder = 1, Parent = row })
		Kit.stroke(bar, C.Outline, 2, 0)
		local title = Kit.text({
			Name = "Title",
			Font = Kit.Fonts.Title,
			TextSize = 26,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			Outline = true,
			LayoutOrder = 2,
			Parent = row,
		})
		local sub = Kit.text({
			Name = "Sub",
			Font = Kit.Fonts.Body,
			TextSize = 16,
			Color = C.SubText,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			LayoutOrder = 3,
			Parent = row,
		})
		return { root = root, bar = bar, title = title, sub = sub, ver = -1 }
	end

	local function gridUpdate(g: Grid)
		local n = #g.items
		local top = g.scroller.CanvasPosition.Y
		local y0 = top - g.cellH - GAP -- one row of slack above the viewport ...
		local y1 = top + g.viewH + g.cellH -- ... and below
		local lo = firstAtOrAfter(g.itemY, n, y0 - g.cellH)
		local hi = firstAtOrAfter(g.itemY, n, y1 + 0.5) - 1
		for k = g.lo, g.hi do
			if k < lo or k > hi then
				local cell = g.cells[k]
				if cell then
					g.cells[k] = nil
					cell.root.Visible = false
					table.insert(g.free, cell)
				end
			end
		end
		for k = lo, hi do
			local cell = g.cells[k]
			if not cell then
				local fresh = table.remove(g.free) or g.make(g)
				fresh.ver = -1
				g.cells[k] = fresh
				cell = fresh
			end
			if cell.ver ~= g.version then
				cell.ver = g.version
				cell.root.Position = UDim2.fromOffset(g.itemX[k], g.itemY[k])
				cell.root.Size = UDim2.fromOffset(g.cellW, g.cellH)
				g.bind(cell, g.items[k])
				cell.root.Visible = true
			end
		end
		g.lo, g.hi = lo, hi
		for s, sec in g.sections do
			local hy = g.headerY[s]
			local h = g.headers[s]
			if hy + L.SECTION_H >= y0 and hy <= y1 then
				local cell = h
				if not cell then
					local fresh = table.remove(g.freeHeaders) or makeHeaderCell(g)
					fresh.ver = -1
					g.headers[s] = fresh
					cell = fresh
				end
				if cell.ver ~= g.version then
					cell.ver = g.version
					cell.root.Position = UDim2.fromOffset(0, hy)
					cell.root.Size = UDim2.fromOffset(g.width, L.SECTION_H)
					cell.bar.BackgroundColor3 = sec.color
					cell.title.Text = sec.title
					cell.title.TextColor3 = if sec.key == "NextSeason" then C.Gold else C.Text
					cell.sub.Text = sec.sub
					cell.root.Visible = true
				end
			elseif h then
				g.headers[s] = nil
				h.root.Visible = false
				table.insert(g.freeHeaders, h)
			end
		end
	end

	local function gridLayout(g: Grid)
		local w = g.width
		local cols = math.max(1, math.floor((w + GAP) / (g.minW + GAP)))
		local cellW = math.floor((w - (cols - 1) * GAP) / cols)
		g.cols, g.cellW = cols, cellW
		table.clear(g.itemX)
		table.clear(g.itemY)
		table.clear(g.headerY)
		local y = g.topH + GAP
		for s, sec in g.sections do
			g.headerY[s] = y
			y += L.SECTION_H
			for i = 0, sec.count - 1 do
				local k = sec.first + i
				g.itemX[k] = (i % cols) * (cellW + GAP)
				g.itemY[k] = y + (i // cols) * (g.cellH + GAP)
			end
			y += math.ceil(sec.count / cols) * (g.cellH + GAP) + 8
		end
		g.total = math.max(y + 64, g.minTotal) -- room for the status line under the last row
		g.scroller.CanvasSize = UDim2.fromOffset(0, g.total)
		g.top.Size = UDim2.fromOffset(w, g.topH)
		g.version += 1
	end

	local function gridReleaseAll(g: Grid)
		for k, cell in g.cells do
			cell.root.Visible = false
			table.insert(g.free, cell)
			g.cells[k] = nil
		end
		for s, h in g.headers do
			h.root.Visible = false
			table.insert(g.freeHeaders, h)
			g.headers[s] = nil
		end
		g.lo, g.hi = 1, 0
	end

	function gridSetData(g: Grid, items: { any }, sections: { Section })
		gridReleaseAll(g)
		g.items = items
		g.sections = sections
		gridLayout(g)
		gridUpdate(g)
	end

	function gridResize(g: Grid, width: number, viewH: number, topH: number)
		g.viewH = viewH
		if width ~= g.width or topH ~= g.topH then
			g.width = width
			g.topH = topH
			gridReleaseAll(g)
			gridLayout(g)
		end
		gridUpdate(g)
	end

	function gridEach(g: Grid, fn: (any) -> ())
		for k = g.lo, g.hi do
			local cell = g.cells[k]
			if cell then
				fn(cell)
			end
		end
	end

	function addSection(items: { any }, sections: { Section }, key: string, title: string, color: Color3, list: { any }, sub: string)
		if #list == 0 then
			return
		end
		table.insert(sections, { key = key, title = title, sub = sub, color = color, first = #items + 1, count = #list })
		for _, e in list do
			table.insert(items, e)
		end
	end

	function newScroller(parent: Instance, name: string): ScrollingFrame
		local sc = Instance.new("ScrollingFrame")
		sc.Name = name
		sc.BackgroundTransparency = 1
		sc.BorderSizePixel = 0
		sc.Size = UDim2.fromScale(1, 1)
		sc.CanvasSize = UDim2.new()
		sc.ScrollBarThickness = 6
		sc.ScrollBarImageColor3 = C.Carbon
		sc.ScrollingDirection = Enum.ScrollingDirection.Y
		sc.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		sc.Selectable = false
		-- the cards' 3 px outlines sit outside their frames: inset the canvas so the scroller never clips them
		local inset = Instance.new("UIPadding")
		inset.PaddingLeft = UDim.new(0, 4)
		inset.PaddingTop = UDim.new(0, 4)
		inset.Parent = sc
		sc.Parent = parent
		return sc
	end

	function newGrid(parent: Instance, minW: number, cellH: number, make: (Grid) -> any, bind: (any, any) -> ()): Grid
		local sc = newScroller(parent, "List")
		local top = Instance.new("Frame")
		top.Name = "Top"
		top.BackgroundTransparency = 1
		top.Parent = sc
		local g: Grid = {
			scroller = sc,
			top = top,
			topH = 0,
			minW = minW,
			cellH = cellH,
			width = 0,
			viewH = 0,
			cols = 1,
			cellW = minW,
			items = {},
			sections = {},
			itemX = {},
			itemY = {},
			headerY = {},
			total = 0,
			minTotal = 0,
			cells = {},
			free = {},
			headers = {},
			freeHeaders = {},
			lo = 1,
			hi = 0,
			version = 0,
			make = make,
			bind = bind,
		}
		sc:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			gridUpdate(g)
		end)
		return g
	end
end

------------------------------------------------------------------------------------------------
-- GARAGE

type GarageEntry = {
	v: Vehicles.Vehicle,
	owned: boolean,
	trackOk: boolean,
	findable: boolean, -- the locked next car's pad is up in the paddock now
	itemId: string?,
	hint: string, -- what tapping a locked card says
	status: string,
	statusColor: Color3,
	tag: string, -- "DRIVING" / "LAST DRIVEN" chip in the header strip, "" for none
	isNew: boolean, -- bought this session and not driven yet
	lap: string,
}

type GarageCard = {
	root: Frame,
	ver: number,
	entry: GarageEntry?,
	edge: UIStroke,
	head: Frame,
	class: TextLabel,
	order: TextLabel,
	tagBox: Frame,
	tag: TextLabel,
	name: TextLabel,
	blurb: TextLabel,
	speed: TextLabel,
	classValue: TextLabel,
	lap: TextLabel,
	speedFill: Frame,
	status: TextLabel,
	primary: TextButton,
	ribbon: Frame, -- EXCLUSIVE, on a Robux car not owned yet
	newRibbon: Frame, -- NEW, on a car bought this session and not driven yet
}

type SettingsUi = {
	root: Frame,
	assistsCaption: TextLabel,
	gearboxCaption: TextLabel,
	assists: Segmented,
	gearbox: Segmented,
	desc: TextLabel,
}

-- One tile of the garage's Robux pass strip.
type PassTile = { root: TextButton, key: string, title: TextLabel, sub: TextLabel, pill: Kit.RobuxPill }

type GarageUi = { page: Frame, grid: Grid, settings: SettingsUi, strip: Frame, tiles: { PassTile } }

local gar: GarageUi = nil :: any
local garItems: { GarageEntry } = {}
local garSections: { Section } = {}
local assistsPending = false
local gearboxDirty = false
-- Cars that were not in the first Sync (bought or unlocked this session) and are not driven
-- yet: NEW on their card. The unseen ones (since the garage last opened) badge the HQ button.
local newVehicles: { [string]: boolean } = {}
local unseenVehicles: { [string]: boolean } = {}
local lastDriven: string? = nil -- the car the player last sat in this session

local paintGarage: (GarageCard) -> ()
local rebuildGarage: () -> ()
local refreshSettings: (boolean) -> ()
local saveGearbox: (number) -> ()
local buildGarage: (Frame) -> GarageUi
local layoutGarage: (number, number) -> ()
local refreshStrip: () -> ()
do
	local TAG_W = 124

	-- The Robux pass strip on top of the garage, in priority order. A tile goes once its pass is
	-- owned; a narrow panel shows only the first tiles that fit one row, so the strip stays one
	-- row tall and the cars stay in view.
	type PassSpec = { key: string, icon: string, title: string, sub: string, ribbon: string?, ribbonColor: Color3? }
	local STRIP_PASSES: { PassSpec } = {
		{ key = "CashX2", icon = "2X", title = "2X CASH", sub = "Double cash, forever", ribbon = "BEST VALUE", ribbonColor = C.Red },
		{ key = "VIP", icon = "VIP", title = "VIP PASS", sub = "+20% cash, forever" },
		{ key = "FlyingCar", icon = "FLY", title = "FLYING CAR", sub = "Lift off anywhere", ribbon = "EXCLUSIVE", ribbonColor = P.EXCLUSIVE },
	}
	local garW, garH = 0, 0 -- the last garage layout, for a relayout when a pass is bought
	local MAX_VMAX = 1
	for _, v in Vehicles.List do
		MAX_VMAX = math.max(MAX_VMAX, v.vmax)
	end

	local GARAGE: { GarageEntry } = {}
	do
		local sorted: { Vehicles.Vehicle } = table.clone(Vehicles.List)
		table.sort(sorted, function(a: Vehicles.Vehicle, b: Vehicles.Vehicle): boolean
			return a.order < b.order
		end)
		for _, v in sorted do
			table.insert(GARAGE, {
				v = v,
				owned = false,
				trackOk = false,
				findable = false,
				itemId = if v.pass then nil else Catalog.vehicleItemId(v.id),
				hint = "",
				status = "",
				statusColor = C.SubText,
				tag = "",
				isNew = false,
				lap = if v.heli then "None" else Format.multiplier(v.lapMult),
			})
		end
	end

	local busyVehicle: string? = nil
	local assistsShown = "Standard"
	local gearboxShown = "Auto"

	-- Owned cars drive, Robux cars buy with Robux, and a cash car you don't own only says where
	-- its pad is: the garage never sells an upgrade. The car you sit in (the garage opens in a
	-- stopped car) reads KEEP DRIVING and just closes the tablet.
	function paintGarage(c: GarageCard)
		local e = c.entry
		if not e then
			return
		end
		local p = c.primary
		-- a Robux BUY face stays still (no idle shine): Robux is on offer, not in your face
		if e.owned and e.tag == "DRIVING" then
			setButton(p, busyVehicle == nil, "KEEP DRIVING", P.DRIVE_COLOR)
		elseif e.owned then
			setButton(p, e.trackOk and busyVehicle == nil, if busyVehicle == e.v.id then "..." else "DRIVE", P.DRIVE_COLOR)
		elseif e.v.pass then
			setRobux(p, robuxPrice(e.v.pass), "BUY")
		else
			setButton(p, false, if e.findable then "FIND ITS PAD" else "LOCKED", P.GHOST)
		end
	end

	local function bindGarage(c: GarageCard, e: GarageEntry)
		c.entry = e
		local v = e.v
		local color = CLASS_COLOR[v.class] or C.SubText
		-- Robux cars are never dimmed: they can always be bought
		local dim = not e.owned and v.pass == nil
		local w = c.root.Size.X.Offset
		local headColor = if dim then C.Disabled else color
		local tagged = e.tag ~= ""
		c.head.BackgroundColor3 = headColor
		c.root.BackgroundColor3 = if dim then P.CARD_LOCKED else P.CARD
		c.edge.Color = if tagged then C.Yellow else C.Outline
		c.class.Text = string.upper(Vehicles.className(v))
		c.tagBox.Visible = tagged
		c.tag.Text = e.tag
		c.order.Visible = not tagged and not e.isNew -- the NEW ribbon sits over that corner
		c.order.Text = if v.pass then "" else string.format("%02d", v.order)
		c.name.Text = v.name
		fitTitle(c.name, 26, 18, w - 28)
		c.name.TextColor3 = if dim then C.SubText else C.Text
		c.blurb.Text = v.blurb
		c.speed.Text = kmh(v.vmax) .. " km/h"
		c.classValue.Text = Vehicles.className(v)
		fitTitle(c.classValue, 20, 14, (w - 28) / 3 - 6) -- "Grand Prix" and "Helicopter" are the longest
		c.lap.Text = e.lap
		c.speedFill.BackgroundColor3 = if dim then C.Disabled else color
		setFill(c.speedFill, v.vmax / MAX_VMAX)
		c.status.Text = e.status
		c.status.TextColor3 = e.statusColor
		c.ribbon.Visible = v.pass ~= nil and not e.owned
		c.newRibbon.Visible = e.isNew
		paintGarage(c)
	end

	local function driveVehicle(e: GarageEntry)
		if busyVehicle then
			return
		end
		busyVehicle = e.v.id
		repaintAfford()
		request("SpawnVehicle", function(ok: boolean, msg: string?)
			busyVehicle = nil
			if ok then
				closeTablet()
				if msg then
					notify(msg, "Good")
				end
			else
				flash(msg or "Couldn't get the car out", "Bad")
				repaintAfford()
			end
		end, e.v.id)
	end

	local function onGaragePrimary(c: GarageCard)
		local e = c.entry
		if not e then
			return
		end
		if e.owned then
			if player:GetAttribute("Vehicle") == e.v.id then
				closeTablet() -- already in it: a SpawnVehicle would only put it back on the grid
			elseif not e.trackOk then
				local tier = trackTier()
				if Vehicles.tooBigFor(e.v, tier) then
					flash(("The %s is too big for the %s: it's back once you build the %s"):format(e.v.name, trackName(tier), trackName(tier + 1)), "Info")
				else
					flash(("The %s needs the %s on your plot"):format(e.v.name, trackName(e.v.minTrackTier)), "Info")
				end
			elseif busyVehicle == nil then
				driveVehicle(e)
			end
		elseif e.v.pass then
			promptRobux(e.v.pass)
		else
			flash(e.hint, "Info")
		end
	end

	local function makeGarageCard(g: Grid): GarageCard
		local root, head, class = card(g.scroller, "Vehicle", C.Disabled, "")
		if not head or not class then
			error("garage cards have a header strip")
		end
		local edge = root:FindFirstChild("Edge")
		if not edge or not edge:IsA("UIStroke") then
			error("garage cards have an outline")
		end
		root.Size = UDim2.fromOffset(g.cellW, g.cellH)
		root.Visible = false
		local ref: { card: GarageCard? } = { card = nil }
		local primary = button(root, "Primary", "DRIVE", P.DRIVE_COLOR, function()
			local c = ref.card
			if c then
				onGaragePrimary(c)
			end
		end)
		primary.RichText = true -- Robux cars show the glyph price
		primary.Position = U.BTN_LEFT_POS
		primary.Size = U.BTN_FULL
		local order = txt(head, "Order", "", Kit.Fonts.Number, 20, C.Text, UDim2.new(1, -14, 0, 0), UDim2.fromOffset(60, L.HEAD_H), Enum.TextXAlignment.Right)
		order.AnchorPoint = Vector2.new(1, 0)
		order.ZIndex = 3
		-- "DRIVING" / "LAST DRIVEN" chip where the ladder number sits
		local tagBox = Kit.frame({ Name = "Tag", Color = C.Carbon, Radius = 8, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 5), Size = UDim2.fromOffset(TAG_W, 24), ZIndex = 3, Parent = head })
		Kit.stroke(tagBox, C.Outline, 2, 0)
		local tag = txt(tagBox, "Text", "", Kit.Fonts.Title, 15, C.Yellow, UDim2.new(), UDim2.fromScale(1, 1), Enum.TextXAlignment.Center)
		tag.ZIndex = 4
		tagBox.Visible = false
		local blurb = para(root, "Blurb", 15, C.SubText, UDim2.fromOffset(14, 74), UDim2.new(1, -28, 0, 38))
		local stats = Instance.new("Frame")
		stats.Name = "Stats"
		stats.BackgroundTransparency = 1
		stats.Position = UDim2.fromOffset(14, 114)
		stats.Size = UDim2.new(1, -28, 0, 46)
		stats.Parent = root
		local function stat(i: number, name: string, text: string): TextLabel
			local x = UDim.new((i - 1) / 3, 0)
			caption(stats, name, text, UDim2.new(x, UDim.new(0, 0)), UDim2.new(1 / 3, -6, 0, 18))
			return txt(stats, name .. "Value", "", Kit.Fonts.Number, 20, C.Text, UDim2.new(x, UDim.new(0, 18)), UDim2.new(1 / 3, -6, 0, 26))
		end
		local speed = stat(1, "Speed", "Top speed")
		local classValue = stat(2, "Class", "Class")
		local lap = stat(3, "LapCash", "Lap cash")
		local _, speedFill = meter(root, "SpeedBar", UDim2.fromOffset(14, 162), UDim2.new(1, -28, 0, 10), C.SubText)
		local ribbon = Kit.ribbon(root, "EXCLUSIVE", C.Purple, { Corner = "TopRight", TextSize = 16, Attention = "none" })
		ribbon.Position = UDim2.new(1, 8, 0, -10) -- stays inside the 12 px gap above the card
		ribbon.Visible = false
		local newRibbon = Kit.ribbon(root, "NEW", C.Red, { Name = "NewRibbon", Corner = "TopRight", TextSize = 16 })
		newRibbon.Position = UDim2.new(1, 8, 0, -10)
		newRibbon.Visible = false
		local c: GarageCard = {
			root = root,
			ver = -1,
			entry = nil,
			edge = edge,
			head = head,
			class = class,
			order = order,
			tagBox = tagBox,
			tag = tag,
			name = txt(root, "Name", "", Kit.Fonts.Title, 26, C.Text, UDim2.fromOffset(14, 42), UDim2.new(1, -28, 0, 30)),
			blurb = blurb,
			speed = speed,
			classValue = classValue,
			lap = lap,
			speedFill = speedFill,
			status = caption(root, "Status", "", UDim2.fromOffset(14, 176), UDim2.new(1, -28, 0, 20)),
			primary = primary,
			ribbon = ribbon,
			newRibbon = newRibbon,
		}
		ref.card = c
		return c
	end

	-- YOUR GARAGE: the cars you own in ladder order, then the next cash car up the ladder as a
	-- locked card (its pad sells it). ROBUX CARS: the pass cars, owned or not.
	function rebuildGarage()
		local owned = ownedSet()
		local passes = tbl(State.data.passes)
		local rb = rebirthCount()
		local d = derivedNow()
		local tier = trackTier()
		local best = str(d.bestVehicle)
		local driving = str(player:GetAttribute("Vehicle"))
		-- the fastest owned ground vehicle: the race car picker suggests it
		local raceCar: string? = nil
		local raceVmax = -1
		for _, e in GARAGE do
			local v = e.v
			e.owned = if v.pass then passes[v.pass] == true else (e.itemId ~= nil and owned[e.itemId] ~= nil and owned[e.itemId] ~= false)
			if e.owned and not v.flying and v.vmax > raceVmax then
				raceCar, raceVmax = v.id, v.vmax
			end
		end
		local earnedCount, earnedOwned, passCount, passOwned = 0, 0, 0, 0
		table.clear(garItems)
		table.clear(garSections)
		local mine: { GarageEntry } = {}
		local exclusive: { GarageEntry } = {}
		local nextCar: GarageEntry? = nil
		for _, e in GARAGE do
			local v = e.v
			e.trackOk = Vehicles.allowedOn(v, tier) or (v.flying == true and not Vehicles.tooBigFor(v, tier))
			e.findable = false
			e.hint = ""
			e.tag = ""
			e.isNew = e.owned and newVehicles[v.id] == true
			if v.heli then
				e.lap = "None" -- the helicopter never laps for cash (Laps.subject leaves it out)
			elseif v.lapMult == 0 then
				-- Robux cars earn like the owner's best earned car (the section header says so)
				e.lap = Format.multiplier(Progress.lapMult(v.id, d :: any))
			end
			if e.owned then
				if v.id == driving then
					e.tag = "DRIVING"
				elseif v.id == lastDriven then
					e.tag = "LAST DRIVEN"
				end
				local tags = if e.isNew then "New" else "Owned"
				if v.id == raceCar then
					tags ..= " · Fastest"
				end
				if v.id == best then
					tags ..= " · Top earner"
				end
				if not e.trackOk then
					tags ..= if Vehicles.tooBigFor(v, tier) then " · Too big for the " .. trackName(tier) else " · Needs the " .. trackName(v.minTrackTier)
				end
				e.status, e.statusColor = tags, C.Cash
			elseif v.pass then
				e.status, e.statusColor = "Robux exclusive", C.White
			elseif nextCar == nil and e.itemId then
				nextCar = e
				local item = Catalog.ById[e.itemId]
				local ok, why = Progress.available(owned, rb, e.itemId)
				local gated = item ~= nil and item.rebirth > rb
				if not ok and item and not gated then
					-- name a missing car the way its garage card does ("Carbon Sprint", not the shop item)
					for _, req in item.requires do
						local reqItem = Catalog.ById[req]
						if not owned[req] and reqItem then
							local reqCar = if reqItem.effects.vehicle then Vehicles.ById[reqItem.effects.vehicle] else nil
							if reqCar then
								why = "Requires " .. reqCar.name
							end
							break
						end
					end
				end
				e.findable = ok
				if ok then
					e.status, e.statusColor = "Find its pad in your paddock", C.Yellow
					e.hint = if item
						then ("The %s is %s on its pad in your paddock. Walk round and find it."):format(v.name, Format.cash(item.price))
						else ("The %s is sold on its pad in your paddock."):format(v.name)
				else
					e.status = why or "Locked"
					e.statusColor = if gated then C.Gold else C.SubText
					e.hint = e.status
				end
			end
			if v.pass then
				passCount += 1
				passOwned += if e.owned then 1 else 0
				table.insert(exclusive, e)
			else
				earnedCount += 1
				if e.owned then
					earnedOwned += 1
					table.insert(mine, e)
				end
			end
		end
		if nextCar then
			table.insert(mine, nextCar)
		end
		local mineSub = if earnedOwned > 0 then ("%d of %d owned"):format(earnedOwned, earnedCount) else "Nothing yet, you're on foot"
		addSection(garItems, garSections, "Garage", "YOUR GARAGE", teamColor(), mine, mineSub)
		addSection(garItems, garSections, "Exclusives", "ROBUX CARS", P.EXCLUSIVE, exclusive, ("%d of %d owned, earn like your best car"):format(passOwned, passCount))
	end

	local function serverAssists(): string
		local a = str(player:GetAttribute("Assists")) or str(tbl(State.data.settings).assists)
		return if a and ASSIST_TEXT[a] then a else "Standard"
	end

	function refreshSettings(animate: boolean)
		local st = gar.settings
		if not assistsPending then
			assistsShown = serverAssists()
		end
		if not gearboxDirty then
			local gb = str(player:GetAttribute("Gearbox")) or str(tbl(State.data.settings).gearbox)
			gearboxShown = if gb == "Manual" then "Manual" else "Auto"
		end
		local full = assistsShown == "Full"
		st.gearbox.locked.Manual = full
		segSet(st.assists, assistsShown, animate)
		st.gearbox.value = if full then "Auto" else gearboxShown
		segPaint(st.gearbox, animate)
		st.desc.Text = ASSIST_TEXT[assistsShown] or ""
	end

	local function pickAssists(level: string)
		if assistsPending or level == assistsShown then
			return
		end
		assistsShown = level
		assistsPending = true
		refreshSettings(true)
		local gearbox = if level == "Full" then "Auto" else gearboxShown -- Full always drives an automatic
		request("SetAssists", function(ok: boolean, msg: string?)
			assistsPending = false
			if ok then
				gearboxDirty = false
				flash("Assists: " .. level, "Good")
			else
				flash(msg or "Couldn't change the assists", "Bad")
			end
			refreshSettings(true)
		end, level, gearbox)
	end

	local function pickGearbox(mode: string)
		if assistsShown == "Full" and mode == "Manual" then
			flash("Full assists always use the automatic gearbox. Pick Standard or Pro for manual.", "Info")
			return
		end
		if mode == gearboxShown then
			return
		end
		gearboxShown = mode
		gearboxDirty = true -- saved with the next SetAssists call (sent when the tablet closes)
		player:SetAttribute("Gearbox", mode)
		refreshSettings(true)
		-- the input in use, as DriveHud's hints pick it (a PC always has a keyboard, a touchscreen
		-- laptop drives with the GEAR + and GEAR - buttons)
		local last = UserInputService:GetLastInputType()
		local touchOnly = UserInputService.TouchEnabled
			and not UserInputService.KeyboardEnabled
			and not UserInputService.GamepadEnabled
		local hint = if last == Enum.UserInputType.Touch or touchOnly
			then "shift with the + and - buttons"
			elseif string.find(last.Name, "Gamepad", 1, true) ~= nil then "right and left bumpers to shift"
			else "Left Shift / Left Control to shift"
		flash(if mode == "Manual" then ("Gearbox: Manual (%s)"):format(hint) else "Gearbox: Automatic", "Good")
	end

	-- Saves a gearbox change by riding along with a SetAssists call (sent when the tablet closes).
	-- One retry covers the server's short assists cooldown.
	function saveGearbox(attempt: number)
		gearboxDirty = false
		request("SetAssists", function(ok: boolean)
			if not ok and attempt < 2 and not gearboxDirty and not assistsPending then
				task.delay(0.5, saveGearbox, attempt + 1)
			end
		end, assistsShown, if assistsShown == "Full" then "Auto" else gearboxShown)
	end

	local function buildSettings(top: Frame): SettingsUi
		local root = card(top, "Settings", nil, "DRIVING")
		root.Size = UDim2.new(1, 0, 0, 180)
		local assistsCaption = txt(root, "AssistsCaption", "Assists", Kit.Fonts.Title, 18, C.Text, UDim2.fromOffset(18, 46), UDim2.fromOffset(200, 22))
		local gearboxCaption = txt(root, "GearboxCaption", "Gearbox", Kit.Fonts.Title, 18, C.Text, UDim2.fromOffset(420, 46), UDim2.fromOffset(200, 22))
		local assists = segmented(root, "Assists", { "Full", "Standard", "Pro" }, { "FULL", "STANDARD", "PRO" }, pickAssists)
		local gearbox = segmented(root, "Gearbox", { "Auto", "Manual" }, { "AUTOMATIC", "MANUAL" }, pickGearbox)
		local desc = para(root, "Desc", 16, C.SubText, UDim2.fromOffset(18, 136), UDim2.new(1, -36, 0, 42))
		return { root = root, assistsCaption = assistsCaption, gearboxCaption = gearboxCaption, assists = assists, gearbox = gearbox, desc = desc }
	end

	-- Big green Robux tiles: icon tile, pass name, one line, a white price pill and a ribbon on the
	-- headline ones, all still (Robux on offer, not in your face). A tap opens the Roblox prompt.
	local function buildStrip(top: Frame): (Frame, { PassTile })
		local strip = Instance.new("Frame")
		strip.Name = "RobuxStrip"
		strip.BackgroundTransparency = 1
		strip.Parent = top
		local tiles: { PassTile } = {}
		for i, spec in STRIP_PASSES do
			local key = spec.key
			local root = Kit.button({
				Name = key,
				Text = "",
				Color = C.Robux,
				Size = UDim2.fromOffset(L.STRIP_TILE_MIN, L.STRIP_H),
				Radius = 14,
				LayoutOrder = i,
				OnClick = function()
					promptRobux(key)
				end,
				Parent = strip,
			})
			-- children sit on the face above the 6 px lip: 58 px tall
			local iconBox = Kit.frame({ Name = "Icon", Color = C.Yellow, Radius = 10, Position = UDim2.fromOffset(10, 7), Size = UDim2.fromOffset(44, 44), ZIndex = 3, Parent = root })
			Kit.stroke(iconBox, C.Outline, 2, 0)
			Kit.bevel(iconBox, 4)
			local icon = txt(iconBox, "Text", spec.icon, Kit.Fonts.Title, if #spec.icon <= 2 then 24 else 18, C.Text, UDim2.new(), UDim2.new(1, 0, 1, -4), Enum.TextXAlignment.Center)
			icon.ZIndex = 4
			local title = txt(root, "Title", spec.title, Kit.Fonts.Title, 22, C.Text, UDim2.fromOffset(64, 4), UDim2.fromOffset(120, 28))
			title.ZIndex = 3
			local sub = txt(root, "Sub", spec.sub, Kit.Fonts.Body, 15, C.Text, UDim2.fromOffset(64, 32), UDim2.fromOffset(120, 20))
			sub.ZIndex = 3
			local pill = Kit.robuxPill(root, "...", {
				Name = "Price",
				Height = 36,
				TextSize = 20,
				MinWidth = 84,
				Color = C.White,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -10, 0, 11),
				ZIndex = 3,
				Attention = "none",
			})
			local ribbon = spec.ribbon
			if ribbon then
				-- Robux tiles stay still: no pulse, hop or shine
				local r = Kit.ribbon(root, ribbon, spec.ribbonColor, { Corner = "TopRight", TextSize = 15, Attention = "none" })
				-- perched on the top edge and inside the right end, so it never covers the price pill
				-- or runs past the card
				r.Position = UDim2.new(1, -10, 0, -(r.Size.Y.Offset - L.RIBBON_DIP))
			end
			tiles[i] = { root = root, key = key, title = title, sub = sub, pill = pill }
		end
		return strip, tiles
	end

	function buildGarage(content: Frame): GarageUi
		local page = Instance.new("Frame")
		page.Name = "Garage"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local grid = newGrid(page, L.CAR_CARD_W, L.CAR_CARD_H, makeGarageCard, bindGarage :: any)
		local strip, tiles = buildStrip(grid.top)
		return { page = page, grid = grid, settings = buildSettings(grid.top), strip = strip, tiles = tiles }
	end

	-- Lays the pass strip out `w` wide: the passes not owned yet, as many as fit one row, sharing
	-- it evenly. Returns the height it takes at the top of the garage (0 once all are owned).
	local function layoutStrip(w: number): number
		local cols = math.max(1, math.floor((w + GAP) / (L.STRIP_TILE_MIN + GAP)))
		local shown: { PassTile } = {}
		for _, t in gar.tiles do
			local want = #shown < cols and ShopConfig.PassByKey[t.key] ~= nil and not ownsPass(t.key)
			t.root.Visible = want
			if want then
				table.insert(shown, t)
			end
		end
		local n = #shown
		gar.strip.Visible = n > 0
		if n == 0 then
			return 0
		end
		local tileW = math.floor((w - (n - 1) * GAP) / n)
		for i, t in shown do
			t.root.Position = UDim2.fromOffset((i - 1) * (tileW + GAP), 0)
			t.root.Size = UDim2.fromOffset(tileW, L.STRIP_H)
			-- the name and its line get the room the price pill leaves
			local textW = math.max(60, tileW - 64 - t.pill.root.Size.X.Offset - 18)
			t.title.Size = UDim2.fromOffset(textW, 28)
			t.sub.Size = UDim2.fromOffset(textW, 20)
			fitTitle(t.title, 22, 16, textW)
		end
		gar.strip.Position = UDim2.fromOffset(0, L.RIBBON_ROOM)
		gar.strip.Size = UDim2.fromOffset(w, L.STRIP_H)
		return L.RIBBON_ROOM + L.STRIP_H + GAP
	end

	-- Live prices on the pass tiles, and the strip relaid when a pass was bought.
	function refreshStrip()
		if not gar then
			return
		end
		for _, t in gar.tiles do
			t.pill.setPrice(robuxPrice(t.key))
		end
		if garW > 0 then
			layoutGarage(garW, garH)
		end
	end

	function layoutGarage(w: number, h: number)
		garW, garH = w, h
		local st = gar.settings
		local stripH = layoutStrip(w)
		local inner = w - 36
		local side = inner >= 600
		local assistsW = if side then math.min(372, math.floor(inner * 0.6) - 16) else inner
		local gearboxW = if side then math.min(240, inner - assistsW - 32) else math.min(inner, 320)
		segLayout(st.assists, assistsW)
		segLayout(st.gearbox, gearboxW)
		local captionY = L.HEAD_H + 3 + 8
		local segY = captionY + 26
		st.assistsCaption.Position = UDim2.fromOffset(18, captionY)
		st.assists.root.Position = UDim2.fromOffset(18, segY)
		local gx = if side then 18 + assistsW + 32 else 18
		local gy = if side then segY else segY + TOUCH + 36
		st.gearboxCaption.Position = UDim2.fromOffset(gx, gy - 26)
		st.gearbox.root.Position = UDim2.fromOffset(gx, gy)
		-- short screens drop the assist description so the cars start higher up
		local showDesc = h >= L.SHORT_H
		local descY = gy + TOUCH + 10
		local descH = if side then 42 else 62 -- the Full description needs three lines on phones
		st.desc.Visible = showDesc
		st.desc.Position = UDim2.fromOffset(18, descY)
		st.desc.Size = UDim2.new(1, -36, 0, descH)
		local cardH = if showDesc then descY + descH + 8 else gy + TOUCH + 16
		st.root.Position = UDim2.fromOffset(0, stripH)
		st.root.Size = UDim2.new(1, 0, 0, cardH)
		local topH = stripH + cardH
		gar.grid.minTotal = topH + 200
		gridResize(gar.grid, w, h, topH)
	end
end

------------------------------------------------------------------------------------------------
-- TEAM

type AiRow = { root: Frame, label: TextLabel, car: TextLabel, time: TextLabel }
-- One plot track's lap record: track name, the vehicle that set it, the time.
type RecordRow = { root: Frame, pos: TextLabel, track: TextLabel, car: TextLabel, time: TextLabel }

-- The Robux pass strip at the top of TEAM: 2x Cash, then VIP once 2x Cash is owned.
type PromoUi = {
	root: TextButton,
	icon: TextLabel,
	title: TextLabel,
	sub: TextLabel,
	pill: Kit.RobuxPill,
	ribbon: Frame,
	key: string?,
}

type TeamUi = {
	page: Frame,
	scroller: ScrollingFrame,
	promo: PromoUi,
	promoShown: boolean, -- the strip sits above the cards (layout depends on it)
	door: Frame,
	doorSeg: Segmented,
	doorDesc: TextLabel,
	earn: Frame, -- LAP CASH: what a lap pays now, and the AI drivers' passive rate once hired
	earnAmount: TextLabel,
	earnHint: TextLabel,
	ai: Frame,
	aiCount: TextLabel,
	aiRows: { AiRow },
	aiHint: TextLabel,
	race: Frame,
	raceTiles: { TextLabel },
	raceTileFrames: { Frame },
	raceBest: TextLabel,
	raceBoost: TextLabel,
	raceRobux: TextButton, -- Race Day product (the next Grand Prix prize x3)
	records: Frame,
	recordsTrack: TextLabel,
	recordRows: { RecordRow },
	recordsEmpty: TextLabel,
}

local team: TeamUi = nil :: any
local plotModel: Model? = nil
local plotConn: RBXScriptConnection? = nil
local teamW = 0 -- last layout width, for a relayout when the pass strip comes or goes

local findPlot: () -> Model?
local buildTeam: (Frame) -> TeamUi
local layoutTeam: (number, number) -> ()
local refreshTeam: () -> ()
do
	local doorPending = false
	local MAX_RECORDS = #Tracks.Tiers -- one row per plot track
	local ROW_H = 36
	local ROW_STEP = 42
	local SIDE_W = 150 -- the Robux button on the right of the Grand Prix card
	local recordsNarrow = false -- a narrow records card says "YOUR PLOT" only, so it clears the title
	local recordsTop = 0 -- the records card's y in the scroller (layoutTeam)
	local recordsShown = 1 -- record rows in use (refreshTeam); the card is as tall as they need

	local function sizeRecords()
		local h = 50 + math.max(1, recordsShown) * ROW_STEP + 10
		team.records.Size = UDim2.fromOffset(team.records.Size.X.Offset, h)
		team.scroller.CanvasSize = UDim2.fromOffset(0, recordsTop + h + 64)
	end

	local function paintRecordsTrack()
		local text = if recordsNarrow then "YOUR PLOT" else "YOUR PLOT · ANY VEHICLE"
		if team.recordsTrack.Text ~= text then
			team.recordsTrack.Text = text
		end
	end

	-- A dark inset well with a solid outline (driver rows, stat tiles, lap rows).
	local function well(parent: Instance, name: string, radius: number): Frame
		local f = Kit.frame({ Name = name, Color = P.INNER, Radius = radius, Size = UDim2.fromOffset(200, ROW_H), Parent = parent })
		Kit.stroke(f, C.Outline, 2, 0).Name = "Edge"
		return f
	end

	-- A head-strip label on the right of a card header (driver count, track name).
	local function headLabel(head: Frame?, name: string, font: Font, size: number, width: number): TextLabel
		if not head then
			error("team cards have a header strip")
		end
		-- on the header's dark end, after the plate's rake (the plate stops short of the text)
		local t = txt(head, name, "", font, size, C.Text, UDim2.new(1, -14, 0, 0), UDim2.fromOffset(width, L.HEAD_H), Enum.TextXAlignment.Right)
		t.AnchorPoint = Vector2.new(1, 0)
		t.ZIndex = 3
		headRight[head] = t
		local relayout = headLayouts[head]
		if relayout then
			t:GetPropertyChangedSignal("Text"):Connect(relayout)
			t:GetPropertyChangedSignal("Visible"):Connect(relayout)
		end
		return t
	end

	function findPlot(): Model?
		local idx = player:GetAttribute("PlotIndex")
		if type(idx) ~= "number" then
			return nil
		end
		local content = workspace:FindFirstChild("Content")
		local plots = content and content:FindFirstChild("Plots")
		local m = plots and plots:FindFirstChild("Plot_" .. idx)
		return if m and m:IsA("Model") then m :: Model else nil
	end

	-- 2x Cash until it is owned, then VIP, then nothing.
	local function promoKey(): string?
		if ShopConfig.PassByKey.CashX2 and not ownsPass("CashX2") then
			return "CashX2"
		elseif ShopConfig.PassByKey.VIP and not ownsPass("VIP") then
			return "VIP"
		end
		return nil
	end

	local function refreshPromo()
		local p = team.promo
		local key = promoKey()
		p.key = key
		if not key then
			return
		end
		local vip = key == "VIP"
		local title = if vip then "VIP PASS" else "2X CASH"
		if p.title.Text ~= title then
			p.title.Text = title
			p.sub.Text = if vip then "+20% cash, forever" else "Double cash, forever"
			p.icon.Text = if vip then "VIP" else "2X"
			p.icon.TextSize = if vip then 20 else 26
		end
		p.ribbon.Visible = not vip
		p.pill.setPrice(robuxPrice(key))
	end

	-- A big green Robux strip: icon tile, pass name, one line, a white price pill and a ribbon.
	local function buildPromo(parent: Instance): PromoUi
		local ref: { promo: PromoUi? } = { promo = nil }
		local root = Kit.button({
			Name = "Promo",
			Text = "",
			Color = C.Robux,
			Size = UDim2.new(1, 0, 0, L.PROMO_H),
			Radius = 14,
			OnClick = function()
				local p = ref.promo
				local key = p and p.key -- the pass the strip shows now
				if key then
					promptRobux(key)
				end
			end,
			Parent = parent,
		})
		-- children sit on the face above the 6 px lip: 62 px tall
		local iconBox = Kit.frame({ Name = "Icon", Color = C.Yellow, Radius = 12, Position = UDim2.fromOffset(12, 7), Size = UDim2.fromOffset(48, 48), ZIndex = 3, Parent = root })
		Kit.stroke(iconBox, C.Outline, 2, 0)
		Kit.bevel(iconBox, 4)
		local icon = txt(iconBox, "Text", "2X", Kit.Fonts.Title, 26, C.Text, UDim2.new(), UDim2.new(1, 0, 1, -4), Enum.TextXAlignment.Center)
		icon.ZIndex = 4
		local title = txt(root, "Title", "2X CASH", Kit.Fonts.Title, 26, C.Text, UDim2.fromOffset(72, 4), UDim2.new(1, -(72 + 150), 0, 32))
		title.ZIndex = 3
		local sub = txt(root, "Sub", "Double cash, forever", Kit.Fonts.Body, 17, C.Text, UDim2.fromOffset(72, 36), UDim2.new(1, -(72 + 150), 0, 20))
		sub.ZIndex = 3
		local pill = Kit.robuxPill(root, "...", {
			Name = "Price",
			Height = 44,
			TextSize = 24,
			MinWidth = 112,
			Color = C.White,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14, 0, 9),
			ZIndex = 3,
			Attention = "none",
		})
		local ribbon = Kit.ribbon(root, "BEST VALUE", C.Red, { Corner = "TopRight", TextSize = 16, Attention = "none" })
		ribbon.Position = UDim2.new(1, -14, 0, -(ribbon.Size.Y.Offset - L.RIBBON_DIP)) -- perched, clear of the pill
		local p: PromoUi = { root = root, icon = icon, title = title, sub = sub, pill = pill, ribbon = ribbon, key = nil }
		ref.promo = p
		return p
	end

	local function pickDoor(mode: string)
		local current = str(tbl(State.data.settings).door) or "Locked"
		if tbl(State.data.owned).f_door == nil then
			segSet(team.doorSeg, current, true)
			flash("Buy the Owner Door first", "Bad")
			return
		end
		if doorPending or mode == current then
			segSet(team.doorSeg, current, true)
			return
		end
		doorPending = true
		segSet(team.doorSeg, mode, true)
		team.doorDesc.Text = DOOR_TEXT[mode] or ""
		request("SetDoor", function(ok: boolean, msg: string?)
			doorPending = false
			if ok then
				flash("Door: " .. string.upper(mode), "Good")
			else
				flash(msg or "Couldn't change the door", "Bad")
			end
			local now = str(tbl(State.data.settings).door) or "Locked"
			segSet(team.doorSeg, if ok then mode else now, true)
			team.doorDesc.Text = DOOR_TEXT[if ok then mode else now] or ""
		end, mode)
	end

	-- A Robux shortcut on the right of a card: SIDE_W wide, "<prefix> <glyph> 199".
	local function sideRobux(parent: Frame, name: string, key: string): TextButton
		local b = robuxButton(parent, name, function()
			promptRobux(key)
		end)
		b.TextSize = 20
		b.AnchorPoint = Vector2.new(1, 0)
		b.Size = UDim2.fromOffset(SIDE_W, TOUCH)
		return b
	end

	function buildTeam(content: Frame): TeamUi
		local page = Instance.new("Frame")
		page.Name = "Team"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local sc = newScroller(page, "Scroll")

		-- 2x Cash / VIP
		local promo = buildPromo(sc)

		-- Door
		local door = card(sc, "Door", nil, "DOOR")
		local doorSeg = segmented(door, "Mode", { "Locked", "Friends", "Open" }, { "LOCKED", "FRIENDS", "OPEN" }, pickDoor)
		doorSeg.root.Position = UDim2.fromOffset(18, 50)
		local doorDesc = para(door, "Desc", 16, C.SubText, UDim2.fromOffset(18, 118), UDim2.new(1, -36, 0, 44))

		-- Lap cash: what one lap pays now (track upgrades raise it) and the AI drivers' rate
		local earn = card(sc, "LapCash", C.Green, "LAP CASH")
		local earnAmount = txt(earn, "Amount", "$0 PER LAP", Kit.Fonts.Number, 40, C.Cash, UDim2.fromOffset(18, 46), U.AMOUNT_WIDE)
		local earnHint = para(earn, "Hint", 16, C.SubText, UDim2.fromOffset(18, 106), UDim2.new(1, -36, 0, 60))

		-- AI drivers
		local ai, aiHead = card(sc, "Drivers", C.Purple, "AI DRIVERS")
		local aiCount = headLabel(aiHead, "Count", Kit.Fonts.Number, 20, 100)
		aiCount.Text = ("0 / %d"):format(Economy.MAX_AI_DRIVERS)
		local aiRows: { AiRow } = {}
		for i = 1, Economy.MAX_AI_DRIVERS do
			local row = well(ai, "Driver" .. i, 10)
			row.Position = UDim2.fromOffset(18, 48 + (i - 1) * L.AI_ROW_STEP)
			row.Size = UDim2.new(1, -36, 0, L.AI_ROW_STEP - 6)
			aiRows[i] = {
				root = row,
				label = caption(row, "Label", "Driver " .. i, UDim2.fromOffset(12, 0), UDim2.new(0, 76, 1, 0)),
				car = txt(row, "Car", "", Kit.Fonts.BodyHeavy, 17, C.Text, UDim2.fromOffset(92, 0), UDim2.new(1, -196, 1, 0)),
				time = txt(row, "Time", "", Kit.Fonts.Number, 20, C.Text, UDim2.new(1, -12, 0, 0), UDim2.new(0, 92, 1, 0), Enum.TextXAlignment.Right),
			}
			aiRows[i].time.AnchorPoint = Vector2.new(1, 0)
		end
		local aiHint = para(ai, "Hint", 16, C.SubText, UDim2.fromOffset(18, L.AI_HINT_Y), UDim2.new(1, -36, 0, 48))

		-- Grand Prix stats
		local race = card(sc, "Race", C.Red, "GRAND PRIX")
		local raceTiles: { TextLabel } = {}
		local raceTileFrames: { Frame } = {}
		for i, name in { "Starts", "Finishes", "Podiums", "Wins" } do
			local tile = well(race, name, 10)
			tile.Size = UDim2.new(0.25, -9, 0, 64)
			caption(tile, "Caption", name, UDim2.fromOffset(12, 6), UDim2.new(1, -24, 0, 18))
			raceTiles[i] = txt(tile, "Value", "0", Kit.Fonts.Number, 28, if name == "Wins" then C.Gold else C.Text, UDim2.fromOffset(12, 24), UDim2.new(1, -24, 0, 34))
			raceTileFrames[i] = tile
		end
		local raceBest = txt(race, "Best", "", Kit.Fonts.BodyHeavy, 17, C.Text, UDim2.fromOffset(18, 126), UDim2.new(1, -36, 0, 22))
		local raceBoost = para(race, "Boost", 16, C.SubText, UDim2.fromOffset(18, 154), UDim2.new(1, -(36 + SIDE_W + 12), 0, 60))
		local raceRobux = sideRobux(race, "RaceDay", "RaceDay")

		-- Lap records
		local records, recordsHead = card(sc, "Records", C.Blue, "LAP RECORDS")
		local recordsTrack = headLabel(recordsHead, "Track", Kit.Fonts.BodyHeavy, 16, 300)
		local recordRows: { RecordRow } = {}
		for i = 1, MAX_RECORDS do
			local row = well(records, "Row" .. i, 8)
			local time = txt(row, "Time", "", Kit.Fonts.Number, 18, C.Text, UDim2.new(1, -12, 0, 0), UDim2.new(0, 96, 1, 0), Enum.TextXAlignment.Right)
			time.AnchorPoint = Vector2.new(1, 0)
			local trackLabel = txt(row, "Track", "", Kit.Fonts.BodyHeavy, 16, C.Text, UDim2.fromOffset(40, 0), UDim2.new(0.5, -40, 1, 0))
			trackLabel.TextTruncate = Enum.TextTruncate.AtEnd
			local carLabel = txt(row, "Car", "", Kit.Fonts.Body, 16, C.SubText, UDim2.new(0.5, 4, 0, 0), UDim2.new(0.5, -116, 1, 0))
			carLabel.TextTruncate = Enum.TextTruncate.AtEnd
			recordRows[i] = {
				root = row,
				pos = txt(row, "Pos", tostring(i), Kit.Fonts.Number, 18, C.SubText, UDim2.fromOffset(10, 0), UDim2.new(0, 26, 1, 0)),
				track = trackLabel,
				car = carLabel,
				time = time,
			}
			row.Visible = false
		end
		local recordsEmpty = para(records, "Empty", 16, C.SubText, UDim2.fromOffset(18, 52), UDim2.new(1, -36, 0, 44))

		return {
			page = page,
			scroller = sc,
			promo = promo,
			promoShown = true,
			door = door,
			doorSeg = doorSeg,
			doorDesc = doorDesc,
			earn = earn,
			earnAmount = earnAmount,
			earnHint = earnHint,
			ai = ai,
			aiCount = aiCount,
			aiRows = aiRows,
			aiHint = aiHint,
			race = race,
			raceTiles = raceTiles,
			raceTileFrames = raceTileFrames,
			raceBest = raceBest,
			raceBoost = raceBoost,
			raceRobux = raceRobux,
			records = records,
			recordsTrack = recordsTrack,
			recordRows = recordRows,
			recordsEmpty = recordsEmpty,
		}
	end

	function layoutTeam(w: number, _h: number)
		teamW = w
		-- the pass strip on top (the ribbon perched above it needs L.RIBBON_ROOM of the scroller), then the cards
		local y0 = 0
		team.promo.root.Visible = team.promoShown
		if team.promoShown then
			team.promo.root.Position = UDim2.fromOffset(0, L.RIBBON_ROOM)
			team.promo.root.Size = UDim2.fromOffset(w, L.PROMO_H)
			y0 = L.RIBBON_ROOM + L.PROMO_H + GAP
		end
		local two = w >= 700
		local colW = if two then math.floor((w - GAP) / 2) else w
		local x2 = if two then colW + GAP else 0
		-- Grand Prix tiles: one row of four, or 2 x 2 when four would squeeze the captions
		local quad = math.floor((colW - 36 - 3 * 8) / 4) >= 96
		local tileW = if quad then math.floor((colW - 36 - 3 * 8) / 4) else math.floor((colW - 36 - 8) / 2)
		local tileH = if quad then 64 else 56
		for i, tile in team.raceTileFrames do
			local col = if quad then i - 1 else (i - 1) % 2
			local line = if quad then 0 else (i - 1) // 2
			tile.Position = UDim2.fromOffset(18 + col * (tileW + 8), 48 + line * (tileH + 8))
			tile.Size = UDim2.fromOffset(tileW, tileH)
			team.raceTiles[i].Position = UDim2.fromOffset(12, if quad then 24 else 22)
			team.raceTiles[i].Size = UDim2.new(1, -24, 0, if quad then 34 else 30)
		end
		local tilesBottom = if quad then 48 + 64 else 48 + 2 * 56 + 8
		team.raceBest.Position = UDim2.fromOffset(18, tilesBottom + 14)
		team.raceBoost.Position = UDim2.fromOffset(18, tilesBottom + 44)
		team.raceRobux.Position = UDim2.new(1, -18, 0, tilesBottom + 44)
		local doorH, earnH = 180, 180
		local raceH = tilesBottom + 44 + 60 + 16
		local aiH = L.AI_HINT_Y + 48 + 16
		if two then
			-- side by side cards share a height so the next row lines up
			aiH = math.max(aiH, raceH)
			raceH = aiH
		end
		team.door.Position = UDim2.fromOffset(0, y0)
		team.door.Size = UDim2.fromOffset(colW, doorH)
		team.earn.Position = UDim2.fromOffset(x2, if two then y0 else y0 + doorH + GAP)
		team.earn.Size = UDim2.fromOffset(colW, earnH)
		local row2 = y0 + (if two then doorH + GAP else doorH + earnH + 2 * GAP)
		team.ai.Position = UDim2.fromOffset(0, row2)
		team.ai.Size = UDim2.fromOffset(colW, aiH)
		team.race.Position = UDim2.fromOffset(x2, if two then row2 else row2 + aiH + GAP)
		team.race.Size = UDim2.fromOffset(colW, raceH)
		segLayout(team.doorSeg, colW - 36)
		local row3 = if two then row2 + aiH + GAP else row2 + aiH + raceH + 2 * GAP
		-- one full-width row per track that has a record or is unlocked (refreshTeam packs them)
		local rowW = w - 36
		for i, r in team.recordRows do
			r.root.Position = UDim2.fromOffset(18, 50 + (i - 1) * ROW_STEP)
			r.root.Size = UDim2.fromOffset(rowW, ROW_H)
		end
		recordsTop = row3
		team.records.Position = UDim2.fromOffset(0, row3)
		team.records.Size = UDim2.fromOffset(w, 0)
		-- the track name sits right of the "LAP RECORDS" title (~150 px) and never reaches it
		team.recordsTrack.Size = UDim2.fromOffset(math.max(100, math.min(300, w - 200)), L.HEAD_H)
		recordsNarrow = w < 520
		paintRecordsTrack()
		sizeRecords()
	end

	function refreshTeam()
		local settings = tbl(State.data.settings)
		if not doorPending then
			local door = str(settings.door) or "Locked"
			segSet(team.doorSeg, door, false)
			team.doorDesc.Text = if tbl(State.data.owned).f_door == nil then DOOR_RUSTY else DOOR_TEXT[door] or ""
		end

		-- 2x Cash / VIP strip (gone once both are owned)
		local showPromo = promoKey() ~= nil
		if showPromo ~= team.promoShown then
			team.promoShown = showPromo
			if teamW > 0 then
				layoutTeam(teamW, 0)
			end
		end
		refreshPromo()

		-- lap cash (server numbers: PlayerData lapPayout / passiveRate)
		local aiCount = math.min(math.floor(num(derivedNow().aiDrivers)), Economy.MAX_AI_DRIVERS)
		local payout = math.floor(num(State.data.lapPayout) + 0.5)
		local passive = math.floor(num(State.data.passiveRate) + 0.5)
		team.earnAmount.Text = Format.cash(payout) .. " PER LAP"
		team.earnHint.Text = if aiCount > 0 and passive > 0
			then ("A clean lap in your best ride. Your AI drivers add %s a second straight to your cash."):format(Format.cash(passive))
			else "A clean lap in your best ride. Every track upgrade adds to it: its pad shows how much."

		-- AI drivers (plot attributes, falling back to derived state)
		local m = plotModel
		local drivers = if m then math.floor(num(m:GetAttribute("AIDrivers"), aiCount)) else aiCount
		local car = if m then str(m:GetAttribute("AIVehicle")) else nil
		local lapTime = if m then num(m:GetAttribute("AILapTime")) else 0
		team.aiCount.Text = ("%d / %d"):format(math.clamp(drivers, 0, Economy.MAX_AI_DRIVERS), Economy.MAX_AI_DRIVERS)
		for i, row in team.aiRows do
			local hired = i <= drivers
			row.root.BackgroundColor3 = if hired then P.INNER else C.Carbon
			row.label.TextColor3 = if hired then C.SubText else P.DIM
			if hired then
				row.car.Text = if car then vehicleName(car) else "Getting ready"
				row.car.TextColor3 = C.Text
				row.time.Text = if lapTime > 0 then Format.lapTime(lapTime) else "--:--.---"
			else
				row.car.Text = "Not hired"
				row.car.TextColor3 = P.DIM
				row.time.Text = ""
			end
		end
		-- drivers are hired on their pad in the HQ, never from here
		team.aiHint.Text = if aiCount >= Economy.MAX_AI_DRIVERS
			then "All five seats filled. They race your best car."
			elseif aiCount >= 1 then "Each new driver earns as much as the first. The next pad is in your HQ."
			else "Hire a driver on their pad in your HQ and they earn while you race."

		-- Grand Prix stats
		local race = tbl(State.data.race)
		team.raceTiles[1].Text = Format.commas(num(race.started))
		team.raceTiles[2].Text = Format.commas(num(race.finishes))
		team.raceTiles[3].Text = Format.commas(num(race.podiums))
		team.raceTiles[4].Text = Format.commas(num(race.wins))
		local gpBest = num(race.gpBest)
		-- gpPriorSkill: their best was on the circuit before the corners were eased (cleared by the save
		-- migration), so say why it is gone rather than that they never raced
		team.raceBest.Text = if gpBest > 0
			then ("Best lap  %s  ·  %s"):format(Format.lapTime(gpBest), vehicleName(str(race.gpBestVehicle)))
			elseif num(race.gpPriorSkill) > 0 then "The corners were eased: set a best lap on the new circuit."
			else "No Grand Prix lap yet."
		local boosts = math.floor(num(State.data.raceBoosts))
		team.raceBoost.Text = if boosts == 1
			then "Race Day ready: your next Grand Prix prize is tripled."
			elseif boosts > 1 then ("Race Day ready: your next %d Grand Prix prizes are tripled."):format(boosts)
			else "A Grand Prix runs every 15 minutes. Race Day triples the next prize."
		setRobux(team.raceRobux, robuxPrice("RaceDay"), "x3")

		-- the lap record of each plot track (kept per track, whatever the vehicle): every track up to
		-- the current one, and any later one that holds a time from an earlier season
		local laps = tbl(State.data.bestLaps)
		local cars = tbl(State.data.bestLapCars)
		local tier = trackTier()
		local n = 0
		for _, t in Tracks.Tiers do
			local time = num(laps[t.id])
			if (t.tier <= tier or time > 0) and n < #team.recordRows then
				n += 1
				local row = team.recordRows[n]
				local current = t.tier == tier
				row.root.Visible = true
				row.pos.Text = tostring(n)
				row.pos.TextColor3 = if current then C.Gold else C.SubText
				row.track.Text = t.name
				row.track.TextColor3 = if current then C.Text else C.SubText
				if time > 0 then
					row.car.Text = vehicleName(str(cars[t.id]))
					row.time.Text = Format.lapTime(time)
					row.time.TextColor3 = if current then C.Yellow else C.Text
				else
					row.car.Text = "No lap yet"
					row.time.Text = "--:--.---"
					row.time.TextColor3 = C.SubText
				end
			end
		end
		for k = n + 1, #team.recordRows do
			team.recordRows[k].root.Visible = false
		end
		team.recordsEmpty.Visible = false
		if n ~= recordsShown then
			recordsShown = n
			sizeRecords()
		end
	end
end

------------------------------------------------------------------------------------------------
-- SEASON

type ReqRow = { box: Frame, label: TextLabel, value: TextLabel, fill: Frame }

type SeasonUi = {
	page: Frame,
	scroller: ScrollingFrame,
	hero: Frame,
	number: TextLabel,
	teamName: TextLabel,
	now: TextLabel,
	nextBlock: Frame,
	nextCaption: TextLabel,
	nextMult: TextLabel,
	req: Frame,
	reqRows: { ReqRow },
	changes: Frame,
	resets: TextLabel,
	keeps: TextLabel,
	gains: TextLabel,
	gainsCaption: TextLabel,
	start: TextButton,
	feeRobux: TextButton, -- "PAY FEE <glyph> 299" beside the start button when the fee is out of reach
	caption: TextLabel,
	dialog: Frame,
	dialogCard: Frame,
	dialogTitle: TextLabel,
	dialogBody: TextLabel,
	confirm: TextButton,
	cancel: TextButton,
}

local season: SeasonUi = nil :: any
local dialogOpen = false

-- Upgrades owned out of this season's catalog (Season card, office badge), recounted only when
-- the owned set or the season changes.
type Completion = { done: number, total: number }
local completionNow: () -> Completion
do
	local counted: Completion = { done = 0, total = 0 }
	local countedFor: any = nil
	local countedRb = -1

	function completionNow(): Completion
		local owned = ownedSet()
		local rb = rebirthCount()
		if owned ~= countedFor or rb ~= countedRb then
			countedFor, countedRb = owned, rb
			local done, total = 0, 0
			for _, it in Catalog.Items do
				if it.rebirth <= rb and not it.luxury then
					total += 1
					if owned[it.id] ~= nil and owned[it.id] ~= false then
						done += 1
					end
				end
			end
			counted.done, counted.total = done, total
		end
		return counted
	end
end

local seasonStatus: () -> (boolean, string)
local refreshSeason: () -> ()
local closeDialog: () -> ()
local buildSeason: (Frame, Frame) -> SeasonUi
local layoutSeason: (number, number) -> ()
do
	local seasonPending = false
	local reqNarrow = false -- requirement rows on a narrow card use the short labels
	local dialogRobux = false -- the open dialog confirms with the Season Fee product, not cash
	local FEE_W = 220
	local START_H = 64
	local seasonW = 600 -- content width from the last layout
	local teamNameW = 300 -- width beside the big season number

	-- names of next season's content, cached per season (refreshSeason runs on every cash tick)
	local namesFor = -1
	local namesText = ""
	local function newContentNames(rb: number): string
		if rb ~= namesFor then
			local names: { string } = {}
			for _, it in Catalog.Items do
				if it.rebirth == rb + 1 then
					table.insert(names, it.name)
				end
			end
			-- seasons 5 to 10 bring no new items: their reward is a season trim and its trophy
			local trim = RewardsConfig.TrimBySeason[rb + 2]
			if trim then
				table.insert(names, ("the %s trim for your cars and the %s Season trophy"):format(trim.name, trim.name))
			end
			namesFor, namesText = rb, table.concat(names, ", ")
		end
		return namesText
	end

	function seasonStatus(): (boolean, string)
		local rb = rebirthCount()
		if rb >= L.FINAL_REBIRTH then
			return false, "This is the final season. Your team is a dynasty."
		end
		local c = completionNow()
		if not Progress.isComplete(ownedSet(), rb) then
			local left = math.max(1, c.total - c.done)
			return false, ("Finish every upgrade first: %d to go"):format(left)
		end
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		if num(State.data.seasonCredit) <= 0 and cashNow() < fee then
			return false, ("Need %s more for the season fee"):format(Format.cash(fee - cashNow()))
		end
		return true, "Everything is ready. Start the new season whenever you like."
	end

	-- The plot is complete but the cash fee is out of reach: the Season Fee product can pay it.
	-- (Bought with a complete plot, the server starts the new season straight away, so it always
	-- goes through the confirm dialog first.)
	local function feeShortcut(): boolean
		local rb = rebirthCount()
		if rb >= L.FINAL_REBIRTH or num(State.data.seasonCredit) > 0 then
			return false
		end
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		return cashNow() < fee and Progress.isComplete(ownedSet(), rb)
	end

	local function placeStart(shortcut: boolean)
		local w = if shortcut then seasonW - FEE_W - GAP else seasonW
		local size = UDim2.fromOffset(w, START_H)
		if season.start.Size ~= size then
			season.start.Size = size
		end
		if season.feeRobux.Visible ~= shortcut then
			season.feeRobux.Visible = shortcut
		end
	end

	-- Owned luxury items (the Sky Shuttle): a New Season takes them too, so the page and the
	-- confirm dialog name them.
	local function luxuryLost(): { Catalog.Item }
		local out: { Catalog.Item } = {}
		local owned = ownedSet()
		for _, it in Catalog.Items do
			if it.luxury and owned[it.id] then
				table.insert(out, it)
			end
		end
		return out
	end

	function refreshSeason()
		local rb = rebirthCount()
		local t = myTeam()
		local nowMult = Economy.rebirthMult(rb, Catalog.REBIRTH_MULT_STEP)
		local nextMult = Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP)
		season.number.Text = tostring(rb + 1)
		season.teamName.Text = if t then "Team " .. t.name else "Your team"
		fitTitle(season.teamName, 26, 18, teamNameW)
		season.now.Text = ("Lap cash %s this season"):format(Format.multiplier(nowMult))
		season.nextCaption.Text = ("Season %d lap cash"):format(rb + 2)
		season.nextMult.Text = Format.multiplier(nextMult)

		local c = completionNow()
		local complete = Progress.isComplete(ownedSet(), rb)
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		local credit = num(State.data.seasonCredit)
		local money = cashNow()
		local r1, r2 = season.reqRows[1], season.reqRows[2]
		r1.label.Text = if reqNarrow then "All upgrades" else "Complete every upgrade"
		r1.value.Text = ("%d / %d"):format(c.done, c.total)
		setFill(r1.fill, if c.total > 0 then c.done / c.total else 0)
		r1.box.BackgroundColor3 = if complete then C.Green else P.INNER
		if credit > 0 then
			r2.label.Text = if reqNarrow then "Fee prepaid" else "Season fee (prepaid)"
			r2.value.Text = "PREPAID"
			setFill(r2.fill, 1)
		else
			r2.label.Text = if reqNarrow then "Season fee" else "Pay the season fee"
			r2.value.Text = Format.cash(math.min(money, fee)) .. " / " .. Format.cash(fee)
			setFill(r2.fill, if fee > 0 then money / fee else 1)
		end
		r2.box.BackgroundColor3 = if credit > 0 or money >= fee then C.Green else P.INNER

		local lost = luxuryLost()
		season.resets.Text = if #lost > 0
			then ("Cash, upgrades, cars bought with cash, AI drivers and your %s."):format(lost[1].name)
			else "Cash, upgrades, cars bought with cash and AI drivers."
		season.keeps.Text = "Trophies, lap records, race stats, passes and Robux cars."
		local names = newContentNames(rb)
		season.gainsCaption.Text = ("New in season %d"):format(rb + 2)
		season.gains.Text = if names ~= ""
			then ("Lap cash %s for good, plus %s."):format(Format.multiplier(nextMult), names)
			else ("Lap cash %s for good."):format(Format.multiplier(nextMult))

		local ready, status = seasonStatus()
		local final = rb >= L.FINAL_REBIRTH
		setButton(season.start, ready and not seasonPending, if final then "FINAL SEASON" else "NEW SEASON", C.Gold)
		local shortcut = feeShortcut()
		placeStart(shortcut)
		if shortcut then
			setRobux(season.feeRobux, robuxPrice("SeasonFee"), "PAY FEE")
		end
		season.caption.Text = if shortcut then status .. ", or pay it with Robux" else status
		season.caption.TextColor3 = if ready then C.Gold else C.SubText
	end

	local function dialogBodyText(robux: boolean): string
		local rb = rebirthCount()
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		local credit = num(State.data.seasonCredit)
		local money = cashNow()
		local nextMult = Format.multiplier(Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP))
		local leftover = if credit > 0 or robux then money else math.max(0, money - fee)
		local lines = {
			'<font color="#FF6868"><b>Resets:</b></font> cash, upgrades, cars bought with cash and AI drivers. Your plot goes back to the dirt loop.',
			'<font color="#5CEB78"><b>You keep:</b></font> trophies, lap records, race stats, passes and Robux cars.',
			if RewardsConfig.TrimBySeason[rb + 2]
				then ('<font color="#FFC42E"><b>You gain:</b></font> lap cash %s for good, the %s trim for your cars and the %s Season trophy.'):format(
					nextMult,
					RewardsConfig.TrimBySeason[rb + 2].name,
					RewardsConfig.TrimBySeason[rb + 2].name
				)
				else ('<font color="#FFC42E"><b>You gain:</b></font> lap cash %s for good.'):format(nextMult),
			if robux then "The season fee is paid with Robux."
				elseif credit > 0 then "Your prepaid season fee covers the cost."
				else ("The %s fee comes out of your cash."):format(escapeRich(Format.cash(fee))),
		}
		for _, it in luxuryLost() do
			table.insert(lines, ('<font color="#FF6868">Your %s goes too. It costs $%s to buy again.</font>'):format(escapeRich(it.name), Format.commas(it.price)))
		end
		if leftover >= 1 then
			table.insert(lines, ('<font color="#FF6868">%s of leftover cash will not carry over.</font>'):format(escapeRich(Format.cash(leftover))))
		end
		return table.concat(lines, "\n")
	end

	function closeDialog()
		if not dialogOpen then
			return
		end
		dialogOpen = false
		-- a gamepad's selection goes back to the button that opened the dialog
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(season.dialog) then
			local back = if dialogRobux and season.feeRobux.Visible then season.feeRobux else season.start
			GuiService.SelectedObject = if back.Visible then back else nil
		end
		local t = Kit.tween(season.dialogCard, TI.CLOSE_INFO, { Position = UDim2.new(0.5, 0, 0.5, 24) })
		Kit.tween(season.dialog, TI.CLOSE_INFO, { BackgroundTransparency = 1 })
		t.Completed:Once(function()
			if not dialogOpen then
				season.dialog.Visible = false
			end
		end)
	end

	local function openDialog(robux: boolean)
		if robux then
			if not feeShortcut() then
				local _, status = seasonStatus()
				flash(status, "Info")
				return
			end
		else
			local ready, status = seasonStatus()
			if not ready then
				flash(status, "Info")
				return
			end
		end
		dialogOpen = true
		dialogRobux = robux
		local rb = rebirthCount()
		season.dialogTitle.Text = ("START SEASON %d?"):format(rb + 2)
		season.dialogBody.Text = dialogBodyText(robux)
		if robux then
			setRobux(season.confirm, robuxPrice("SeasonFee"), "START")
		else
			setButton(season.confirm, true, ("START SEASON %d"):format(rb + 2), C.Gold)
		end
		season.dialog.Visible = true
		season.dialog.BackgroundTransparency = 1
		season.dialogCard.Position = UDim2.new(0.5, 0, 0.5, 24)
		Kit.tween(season.dialog, TI.QUICK, { BackgroundTransparency = 0.3 })
		Kit.tween(season.dialogCard, TI.OPEN_INFO, { Position = UDim2.fromScale(0.5, 0.5) })
		-- a gamepad's selection moves into the dialog (the safe button), off NEW SEASON behind it
		if UserInputService.GamepadEnabled then
			GuiService.SelectedObject = season.cancel
		end
	end

	local function confirmSeason()
		if seasonPending then
			return
		end
		if dialogRobux then
			-- the server starts the season itself once the purchase goes through
			closeDialog()
			promptRobux("SeasonFee")
			return
		end
		seasonPending = true
		setButton(season.confirm, false, "...", C.Gold)
		local upcoming = rebirthCount() + 2
		request("NewSeason", function(ok: boolean, msg: string?)
			seasonPending = false
			closeDialog()
			if ok then
				flash(("Season %d begins!"):format(upcoming), "Gold")
				task.delay(1.2, closeTablet)
			else
				flash(msg or "Couldn't start the new season", "Bad")
			end
			refreshSeason()
		end)
	end

	function buildSeason(content: Frame, panel: Frame): SeasonUi
		local page = Instance.new("Frame")
		page.Name = "Season"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local sc = newScroller(page, "Scroll")

		local hero = card(sc, "Hero", C.Gold, "SEASON")
		local number = txt(hero, "Number", "1", Kit.Fonts.Number, 80, C.Text, UDim2.fromOffset(18, 44), UDim2.fromOffset(124, 96))
		local teamName = txt(hero, "Team", "", Kit.Fonts.Title, 26, C.Text, UDim2.fromOffset(150, 58), UDim2.new(1, -460, 0, 32))
		local now = txt(hero, "Now", "", Kit.Fonts.Body, 16, C.SubText, UDim2.fromOffset(150, 94), UDim2.new(1, -460, 0, 22))
		local nextBlock = Instance.new("Frame")
		nextBlock.Name = "Next"
		nextBlock.BackgroundTransparency = 1
		nextBlock.AnchorPoint = Vector2.new(1, 0)
		nextBlock.Position = UDim2.new(1, -18, 0, 44)
		nextBlock.Size = UDim2.fromOffset(280, 110) -- caption, multiplier and note end at 108
		nextBlock.Parent = hero
		local nextCaption = caption(nextBlock, "Caption", "", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 20), C.Gold, Enum.TextXAlignment.Right)
		local nextMult = txt(nextBlock, "Mult", "", Kit.Fonts.Number, 56, C.Gold, UDim2.fromOffset(0, 20), UDim2.new(1, 0, 0, 64), Enum.TextXAlignment.Right)
		caption(nextBlock, "Note", "Forever, on every lap", UDim2.fromOffset(0, 86), UDim2.new(1, 0, 0, 20), nil, Enum.TextXAlignment.Right)

		local req = card(sc, "Requirements", nil, "TO START")
		local reqRows: { ReqRow } = {}
		for i, text in { "Complete every upgrade", "Pay the season fee" } do
			local y = 52 + (i - 1) * 70
			local box = Kit.frame({ Name = "Check" .. i, Color = P.INNER, Radius = 6, Position = UDim2.fromOffset(18, y + 1), Size = UDim2.fromOffset(24, 24), Parent = req })
			Kit.stroke(box, C.Outline, 2, 0)
			local label = txt(req, "Label" .. i, text, Kit.Fonts.BodyHeavy, 17, C.Text, UDim2.fromOffset(54, y), UDim2.new(1, -230, 0, 26))
			local value = txt(req, "Value" .. i, "", Kit.Fonts.Number, 18, C.Text, UDim2.new(1, -18, 0, y), UDim2.fromOffset(170, 26), Enum.TextXAlignment.Right)
			value.AnchorPoint = Vector2.new(1, 0)
			local _, fill = meter(req, "Bar" .. i, UDim2.fromOffset(54, y + 34), UDim2.new(1, -72, 0, 10), if i == 1 then teamColor() else C.Cash)
			reqRows[i] = { box = box, label = label, value = value, fill = fill }
		end

		local changes = card(sc, "Changes", nil, "WHAT HAPPENS")
		local function block(i: number, text: string, color: Color3): (TextLabel, TextLabel)
			local y = 46 + (i - 1) * 68
			local cap = txt(changes, "Caption" .. i, text, Kit.Fonts.Title, 18, color, UDim2.fromOffset(18, y), UDim2.new(1, -36, 0, 22))
			local body = para(changes, "Body" .. i, 15, P.BODY_TEXT, UDim2.fromOffset(18, y + 24), UDim2.new(1, -36, 0, 40))
			return cap, body
		end
		local _, resets = block(1, "Resets", P.RESET_RED)
		local _, keeps = block(2, "You keep", C.Green)
		local gainsCaption, gains = block(3, "New next season", C.Gold)

		local start = button(sc, "Start", "NEW SEASON", C.Gold, function()
			openDialog(false)
		end)
		start.TextSize = 24
		local feeRobux = robuxButton(sc, "FeeRobux", function()
			openDialog(true)
		end)
		feeRobux.TextSize = 22
		feeRobux.Size = UDim2.fromOffset(FEE_W, START_H)
		feeRobux.Visible = false
		local seasonCaption = txt(sc, "Caption", "", Kit.Fonts.Body, 16, C.SubText, UDim2.new(), UDim2.new(1, 0, 0, 22), Enum.TextXAlignment.Center)

		-- confirm dialog (covers the whole panel and swallows input)
		local dialog = Kit.frame({ Name = "Dialog", Color = Color3.new(0, 0, 0), Transparency = 1, Radius = 16, ZIndex = 20, Parent = panel })
		dialog.Active = true
		dialog.Visible = false
		local dialogCard, _, dialogTitle = card(dialog, "Card", C.Gold, "")
		if not dialogTitle then
			error("the season dialog has a header strip")
		end
		dialogTitle.TextSize = 22
		dialogCard.AnchorPoint = Vector2.new(0.5, 0.5)
		dialogCard.Position = UDim2.fromScale(0.5, 0.5)
		dialogCard.ZIndex = 21
		dialogCard.Active = true
		-- the D-pad stays on NOT YET and START while the dialog is open
		dialogCard.SelectionGroup = true
		dialogCard.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
		dialogCard.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
		dialogCard.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
		dialogCard.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
		local dialogBody = para(dialogCard, "Body", 16, P.BODY_TEXT, UDim2.fromOffset(24, L.HEAD_H + 16), UDim2.new(1, -48, 1, -(L.HEAD_H + 16) - TOUCH - 32))
		dialogBody.RichText = true
		dialogBody.LineHeight = 1.15
		local cancel = button(dialogCard, "Cancel", "NOT YET", P.GHOST, closeDialog)
		cancel.AnchorPoint = Vector2.new(0, 1)
		cancel.Position = UDim2.new(0, 24, 1, -20)
		local confirm = button(dialogCard, "Confirm", "START", C.Gold, confirmSeason)
		confirm.RichText = true -- the Robux confirm shows the glyph price
		confirm.AnchorPoint = Vector2.new(1, 1)
		confirm.Position = UDim2.new(1, -24, 1, -20)

		return {
			page = page,
			scroller = sc,
			hero = hero,
			number = number,
			teamName = teamName,
			now = now,
			nextBlock = nextBlock,
			nextCaption = nextCaption,
			nextMult = nextMult,
			req = req,
			reqRows = reqRows,
			changes = changes,
			resets = resets,
			keeps = keeps,
			gains = gains,
			gainsCaption = gainsCaption,
			start = start,
			feeRobux = feeRobux,
			caption = seasonCaption,
			dialog = dialog,
			dialogCard = dialogCard,
			dialogTitle = dialogTitle,
			dialogBody = dialogBody,
			confirm = confirm,
			cancel = cancel,
		}
	end

	function layoutSeason(w: number, _h: number)
		seasonW = w
		local compactHero = w < 620
		local heroH = if compactHero then 258 else 162
		season.hero.Size = UDim2.fromOffset(w, heroH)
		local textW = if compactHero then -168 else -460
		teamNameW = math.max(80, w + textW)
		season.teamName.Size = UDim2.new(1, textW, 0, 32)
		season.now.Size = UDim2.new(1, textW, 0, 22)
		fitTitle(season.teamName, 26, 18, teamNameW)
		season.nextBlock.Position = if compactHero then UDim2.new(1, -18, 0, 140) else UDim2.new(1, -18, 0, 44)
		local two = w >= 700
		local colW = if two then math.floor((w - GAP) / 2) else w
		local reqH, changesH = 196, 256
		-- requirement rows: label on the left, progress value on the right, never overlapping
		local narrow = colW < 480
		local valueW = if narrow then 130 else 170
		for _, r in season.reqRows do
			r.value.Size = UDim2.fromOffset(valueW, 26)
			r.label.Size = UDim2.new(1, -(54 + 18 + valueW + 8), 0, 26)
		end
		if narrow ~= reqNarrow then
			reqNarrow = narrow
			refreshSeason()
		end
		local y = heroH + GAP
		season.req.Position = UDim2.fromOffset(0, y)
		season.req.Size = UDim2.fromOffset(colW, if two then changesH else reqH)
		season.changes.Position = if two then UDim2.fromOffset(colW + GAP, y) else UDim2.fromOffset(0, y + reqH + GAP)
		season.changes.Size = UDim2.fromOffset(colW, changesH)
		y += if two then changesH + GAP else reqH + changesH + 2 * GAP
		season.start.Position = UDim2.fromOffset(0, y)
		season.feeRobux.Position = UDim2.fromOffset(w - FEE_W, y)
		placeStart(season.feeRobux.Visible)
		season.caption.Position = UDim2.fromOffset(0, y + START_H + 10)
		season.caption.Size = UDim2.fromOffset(w, 22)
		season.scroller.CanvasSize = UDim2.fromOffset(0, y + START_H + 10 + 22 + 64)
		-- even sizes keep the centred dialog on whole pixels
		local dw = math.min(600, panelW - 32)
		local dh = math.min(380, panelH - 32)
		dw -= dw % 2
		dh -= dh % 2
		season.dialogCard.Size = UDim2.fromOffset(dw, dh)
		season.dialogBody.TextSize = if dh >= 340 then 16 else 15
		local inner = dw - 48 - 12
		local cancelW = math.floor(inner * 0.42)
		season.cancel.Size = UDim2.fromOffset(cancelW, TOUCH)
		season.confirm.Size = UDim2.fromOffset(inner - cancelW, TOUCH)
	end
end

------------------------------------------------------------------------------------------------
-- Header, tabs and the shell

local placeUnderline: (boolean) -> ()
local buildHeader: (Frame, (string) -> ()) -> HeaderUi
local fit: () -> ()
local topBarApi: any = nil -- the TopBar module once registerTopBar has it (fit reads its menu edge)
local recolorTeam: () -> ()
local refreshHeader: () -> ()
local refreshBadges: () -> ()
local applyMode: (string) -> ()
do
	-- The header plate's speed slashes: yellow then white; on a yellow plate, white then the
	-- plate's own colour (as Kit.window's pit header).
	local function headerSlashes(plate: Color3): (Color3, Color3)
		if plate.R > 0.85 and plate.G > 0.7 and plate.B < 0.5 then
			return C.White, plate
		end
		return C.Yellow, C.White
	end

	-- Red count badge on a tab's top-right corner (it overhangs the corner, clear of the label).
	local function tabBadge(parent: Instance): TextLabel
		local b = Kit.text({
			Name = "Badge",
			Text = "",
			Font = Kit.Fonts.Title,
			TextSize = 15,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, 6, 0, -6),
			Size = UDim2.fromOffset(24, 24),
			ZIndex = 6,
			Parent = parent,
		})
		b.BackgroundTransparency = 0
		b.BackgroundColor3 = C.Red
		Kit.corner(b, 12)
		Kit.stroke(b, C.Outline, 2, 0)
		b.Visible = false
		return b
	end

	-- The selected tab is a yellow button, the others dark blue (the Kit keeps the ink in step).
	function placeUnderline(_animate: boolean)
		for _, name in TABS do
			local b = hd.tabButtons[name]
			local fill = if name == currentTab then C.Yellow else C.PanelDark
			if b.BackgroundColor3 ~= fill then
				b.BackgroundColor3 = fill
				b:SetAttribute("BaseColor", fill)
			end
		end
	end

	function buildHeader(panel: Frame, onTab: (string) -> ()): HeaderUi
		-- the pit header (as Kit.window draws it): a dark base, the team-colour plate with the title
		-- raked off after it, a yellow and a white speed slash, a carbon end-cap behind the close
		-- button; under it an outline, a red and white kerb and a second outline
		local color = teamColor()
		local root = Kit.frame({ Name = "Header", Color = color, Transparency = 1, Radius = 16, Size = UDim2.new(1, 0, 0, L.HEADER_H), ZIndex = 2, Parent = panel })
		local base = Kit.frame({ Name = "Base", Color = C.PanelDark, Radius = 16, ZIndex = 2, Parent = root })
		Kit.frame({ Name = "Square", Color = C.PanelDark, Radius = 0, Position = UDim2.new(0, 0, 1, -16), Size = UDim2.new(1, 0, 0, 16), ZIndex = 2, Parent = base })
		local s1, s2 = headerSlashes(color)
		local rake = Kit.rakedPlate(base, color, 200, {
			Name = "Pit",
			PanelHeight = L.HEADER_H,
			Radius = 16,
			PanelColor = C.PanelDark,
			SquareBottom = true,
			Stroke = 3,
			Gloss = true,
			Slashes = { { Color = s1, Width = 9 }, { Color = s2, Width = 6 } },
			TwillEnd = L.CAP_W,
			ZIndex = 2,
		})
		Kit.frame({ Name = "HeaderEdge", Color = C.Outline, Radius = 0, Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 3), ZIndex = 2, Parent = root })
		Kit.kerb(root, L.HEADER_H + 3, Kit.KERB_H, nil, { ZIndex = 2 })
		Kit.frame({ Name = "KerbEdge", Color = C.Outline, Radius = 0, Position = UDim2.new(0, 0, 1, 3 + Kit.KERB_H), Size = UDim2.new(1, 0, 0, 3), ZIndex = 2, Parent = root })
		-- the title is white FredokaOne with its stroke on every team colour, as every window title
		local title = txt(root, "Title", MODE_TITLE.Garage, Kit.Fonts.Title, L.TITLE_SIZE, C.Text, UDim2.fromOffset(PAD, 0), UDim2.fromOffset(96, L.HEADER_H))
		title.ZIndex = 3
		root:GetPropertyChangedSignal("BackgroundColor3"):Connect(function()
			local c = root.BackgroundColor3
			rake.setColor(c)
			local a, b = headerSlashes(c)
			rake.slashes[1].BackgroundColor3 = a
			rake.slashes[2].BackgroundColor3 = b
		end)

		local tabs = Instance.new("Frame")
		tabs.Name = "Tabs"
		tabs.BackgroundTransparency = 1
		tabs.Size = UDim2.fromOffset(#TABS * L.TAB_MIN, TOUCH)
		tabs.ZIndex = 3
		tabs.Parent = root
		local tabButtons: { [string]: TextButton } = {}
		local tabBadges: { [string]: TextLabel } = {}
		for i, name in TABS do
			tabButtons[name] = Kit.button({
				Name = name,
				Text = TAB_LABEL[name],
				Color = C.PanelDark,
				Font = Kit.Fonts.Button,
				TextSize = 20,
				Size = UDim2.fromOffset(L.TAB_MIN - L.TAB_GAP, TOUCH),
				Radius = 12,
				LayoutOrder = i,
				ZIndex = 3,
				OnClick = function()
					onTab(name)
				end,
				Parent = tabs,
			})
		end
		tabBadges.Season = tabBadge(tabButtons.Season)

		-- cash pill with the green Robux "+" (the shop's cash packs)
		local cashBlock = Kit.frame({ Name = "Cash", Color = C.Carbon, Radius = 12, AnchorPoint = Vector2.new(1, 0), Size = UDim2.fromOffset(L.CASH_W, 52), ZIndex = 3, Parent = root })
		Kit.stroke(cashBlock).Name = "Edge"
		local textW = -(12 + L.PLUS_W + 14)
		local cash = txt(cashBlock, "Value", "$0", Kit.Fonts.Number, 26, C.Cash, UDim2.fromOffset(12, 3), UDim2.new(1, textW, 0, 28), Enum.TextXAlignment.Right)
		cash.ZIndex = 4
		local income = txt(cashBlock, "Income", "", Kit.Fonts.Body, 15, C.SubText, UDim2.fromOffset(12, 30), UDim2.new(1, textW, 0, 18), Enum.TextXAlignment.Right)
		income.ZIndex = 4
		Kit.fitText(income, 15) -- a long rate drops to 14 px before it would cut off
		local plus = Kit.button({
			Name = "Plus",
			Text = "+",
			Color = C.Robux,
			Font = Kit.Fonts.Title,
			TextSize = 28,
			Size = UDim2.fromOffset(L.PLUS_W, 40),
			Position = UDim2.new(1, -6, 0, 6),
			AnchorPoint = Vector2.new(1, 0),
			Radius = 10,
			ZIndex = 4,
			OnClick = function()
				if not openShop("Products") then
					flash("The shop isn't ready yet. Try again in a moment.", "Info")
				end
			end,
			Parent = cashBlock,
		})

		local close = Kit.button({
			Name = "Close",
			Text = "X",
			Color = C.Red,
			Font = Kit.Fonts.Title,
			TextSize = 28,
			Size = UDim2.fromOffset(TOUCH, TOUCH),
			Position = UDim2.new(1, -PAD, 0, (L.HEADER_H - TOUCH) // 2),
			AnchorPoint = Vector2.new(1, 0),
			Radius = 12,
			ZIndex = 3,
			OnClick = function()
				closeTablet()
			end,
			Parent = root,
		})

		return {
			root = root,
			rake = rake,
			title = title,
			tabs = tabs,
			tabButtons = tabButtons,
			tabBadges = tabBadges,
			cashBlock = cashBlock,
			cash = cash,
			income = income,
			plus = plus,
			close = close,
		}
	end

	local function titleWidth(text: string, size: number): number
		return math.ceil(TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
	end

	-- Lays out the header for a panel `w` wide in the current mode; returns the header height
	-- (strip, rule and, on narrow panels, the tab row under the strip). Only the mode's tabs show,
	-- and a mode with a single tab (the garage) shows no tab strip at all.
	local function layoutHeader(w: number): number
		local names = MODE_TABS[currentMode]
		local n = #names
		-- the title takes the largest whole size that leaves the speed slashes, the cash pill and the
		-- end-cap with the close button room; it falls back to its short name on the narrowest panels
		local right = L.CAP_W + 18 + L.CASH_W + 10
		local lean = math.ceil(L.HEADER_H / 2 * RAKE_TAN)
		local room = w - PAD - (lean + 14) - L.PIT_TAIL - right
		local text = MODE_TITLE[currentMode]
		if room < titleWidth(MODE_SHORT[currentMode] or text, L.TITLE_MIN) then
			room += L.PIT_TAIL -- narrow panels: the speed slashes tuck under the cash pill
		end
		local size = fitSize(text, L.TITLE_SIZE, L.TITLE_MIN, room)
		if titleWidth(text, size) > room and MODE_SHORT[currentMode] then
			text = MODE_SHORT[currentMode]
			size = fitSize(text, L.TITLE_SIZE, L.TITLE_MIN, room)
		end
		local titleW = math.min(math.max(40, room), titleWidth(text, size) + 8)
		if hd.title.Text ~= text then
			hd.title.Text = text
		end
		hd.title.TextSize = size
		hd.title.Size = UDim2.fromOffset(titleW, L.HEADER_H)
		-- the plate's rake sits just past the title; the cash pill stays left of the end-cap's rake
		local pw = PAD + titleW + lean + 14
		hd.rake.setWidth(pw)
		hd.cashBlock.Position = UDim2.new(1, -(L.CAP_W + 18), 0, (L.HEADER_H - 52) // 2)
		hd.tabs.Visible = n > 1
		if n <= 1 then
			for _, name in TABS do
				hd.tabButtons[name].Visible = false
			end
			return L.HEADER_H + L.HEADER_TRIM
		end
		local tabsX = pw + L.PIT_TAIL
		local fixed = tabsX + 12 + right
		local single = w - fixed >= n * L.TAB_MIN
		local headerH
		if single then
			tabWidth = math.min(L.TAB_MAX, math.floor((w - fixed) / n))
			hd.tabs.Position = UDim2.fromOffset(tabsX, (L.HEADER_H - TOUCH) // 2)
			headerH = L.HEADER_H + L.HEADER_TRIM
		else
			tabWidth = math.floor((w - 2 * PAD + L.TAB_GAP) / n)
			hd.tabs.Position = UDim2.fromOffset(PAD, L.HEADER_H + L.HEADER_TRIM + 8)
			headerH = L.HEADER_H + L.HEADER_TRIM + 8 + TOUCH
		end
		hd.tabs.Size = UDim2.fromOffset(tabWidth * n, TOUCH)
		-- one whole text size for every tab: the largest at which the longest label fits
		local tabText = 20
		for _, name in names do
			tabText = math.min(tabText, fitSize(TAB_LABEL[name], 20, 14, tabWidth - L.TAB_GAP - 12))
		end
		for _, name in TABS do
			hd.tabButtons[name].Visible = false
		end
		for i, name in names do
			local b = hd.tabButtons[name]
			b.Visible = true
			b.Size = UDim2.fromOffset(tabWidth - L.TAB_GAP, TOUCH)
			b.Position = UDim2.fromOffset((i - 1) * tabWidth, 0)
			b.TextSize = tabText
		end
		placeUnderline(false)
		return headerH
	end

	local function relayout()
		local headerH = layoutHeader(panelW)
		local top = headerH + 10
		contentW = panelW - 2 * PAD
		contentH = panelH - top - PAD
		sh.content.Position = UDim2.fromOffset(PAD, top)
		sh.content.Size = UDim2.fromOffset(contentW, contentH)
		-- status pill: 16 + 16 padding, the 10 px dot and a 10 px gap stay inside the content width
		sh.statusLimit.MaxSize = Vector2.new(math.max(120, contentW - 52), math.huge)
		local w = contentW - L.SCROLL_ROOM
		layoutGarage(w, contentH)
		layoutTeam(w, contentH)
		layoutSeason(w, contentH)
	end

	-- Switches the window between the garage and the office (title, tabs, header height).
	function applyMode(mode: string)
		if not MODE_TABS[mode] or mode == currentMode then
			return
		end
		currentMode = mode
		if built and laidOut then
			relayout()
		end
	end

	function fit()
		if not built then
			return
		end
		local area = sh.gui.AbsoluteSize
		if area.X < 50 or area.Y < 50 then
			local camera = workspace.CurrentCamera
			area = if camera then camera.ViewportSize else area
			if area.X < 50 or area.Y < 50 then
				return
			end
		end
		local touch = UserInputService.TouchEnabled
		local s = math.clamp(math.min(area.X / L.REF_W, area.Y / L.REF_H), L.MIN_SCALE, L.MAX_SCALE)
		if touch then
			s = math.max(s, L.TOUCH_SCALE)
		end
		-- right of the side menu when that leaves a roomy window (desktop), so the window never
		-- slices through the menu's buttons; on a narrow screen it centres over the menu as before
		local left = L.GUTTER
		local api = topBarApi
		if api and type(api.menuRight) == "function" then
			local okRight, right = pcall(api.menuRight)
			if okRight and type(right) == "number" then
				local menuLeft = right - sh.gui.AbsolutePosition.X + L.GUTTER
				if area.X - menuLeft - L.GUTTER >= L.MENU_CLEAR_W then
					left = menuLeft
				end
			end
		end
		local availW = area.X - left - L.GUTTER
		local availH = area.Y - 2 * L.GUTTER
		if not touch then
			-- desktop: the smallest text never renders under 14 px (Kit.safeScale), unless the
			-- screen is too small to hold the smallest panel at that scale
			s = math.max(s, math.min(Kit.safeScale(s, L.SMALLEST_TEXT), availW / L.MIN_W, availH / L.MIN_H))
		end
		if availW / s < L.MIN_W then
			s = availW / L.MIN_W
		end
		if availH / s < L.MIN_H then
			s = math.min(s, availH / L.MIN_H)
		end
		if touch then
			-- on very short phones the panel gets shorter than MIN_H rather than the buttons smaller
			s = math.max(s, L.TOUCH_MIN)
		end
		-- even design sizes, and a whole-pixel top-left corner on screen
		local w = math.floor(math.min(L.MAX_W, availW / s))
		local h = math.floor(math.min(L.MAX_H, availH / s))
		w -= w % 2
		h -= h % 2
		sh.fitScale.Scale = s
		sh.holder.Size = UDim2.fromOffset(w, h)
		sh.holder.Position = UDim2.fromOffset(left + math.floor((availW - w * s) / 2), math.floor((area.Y - h * s) / 2))
		if w ~= panelW or h ~= panelH or not laidOut then
			panelW, panelH = w, h
			laidOut = true
			relayout()
		end
	end

	function recolorTeam()
		local c = teamColor()
		for _, head in teamHeads do
			head.BackgroundColor3 = c
		end
		hd.root.BackgroundColor3 = c -- the header plate, its slashes and the title ink follow
		season.reqRows[1].fill.BackgroundColor3 = c
		local first = garSections[1]
		if first and first.key == "Garage" then
			first.color = c
		end
	end

	local lastCash: number? = nil
	local cashTween: Tween? = nil

	function refreshHeader()
		local money = cashNow()
		hd.cash.Text = Format.cash(money)
		if lastCash ~= nil and money ~= lastCash and isOpen then
			if cashTween then
				cashTween:Cancel()
			end
			hd.cash.TextColor3 = if money > lastCash then P.CASH_UP else P.RESET_RED
			cashTween = Kit.tween(hd.cash, TI.PULSE_INFO, { TextColor3 = C.Cash })
		end
		lastCash = money
		-- passive income only (the AI drivers), and nothing before one is hired
		local passive = math.floor(num(State.data.passiveRate) + 0.5)
		hd.income.Text = if passive > 0 then Format.perSecond(passive) else ""
		-- the pill hugs its numbers (the critic: "$0" crammed right in a wide dark box): as wide as
		-- the cash or the rate needs, at most CASH_W, and the cash sits in the middle with no rate
		local big = Vector2.new(4096, 4096)
		local need = TextService:GetTextSize(hd.cash.Text, 26, Enum.Font.FredokaOne, big).X
		if passive > 0 then
			need = math.max(need, TextService:GetTextSize(hd.income.Text, 15, Enum.Font.BuilderSansBold, big).X)
		end
		local w = math.clamp(math.ceil(need) + 2 + 12 + L.PLUS_W + 14, 112, L.CASH_W)
		w += w % 2
		if hd.cashBlock.Size.X.Offset ~= w then
			hd.cashBlock.Size = UDim2.fromOffset(w, 52)
		end
		hd.cash.Position = UDim2.fromOffset(12, if passive > 0 then 3 else 12)
	end

	-- The office's SEASON tab: "!" once a New Season can start.
	function refreshBadges()
		local ready = seasonStatus()
		local sb = hd.tabBadges.Season
		sb.Visible = ready
		sb.Text = "!"
	end
end

------------------------------------------------------------------------------------------------
-- Refresh orchestration: State changes set dirty flags; one deferred pass applies them.

local dirtyGarage, dirtyTeam, dirtySeason, dirtyHeader, dirtyAfford = true, true, true, true, true
local refreshQueued = false

local function refreshNow()
	refreshQueued = false
	if not built or not isOpen then
		return
	end
	if dirtyGarage then
		dirtyGarage = false
		rebuildGarage()
		gridSetData(gar.grid, garItems, garSections)
		refreshSettings(false)
		refreshStrip() -- a pass bought drops its tile
	end
	if dirtyHeader then
		dirtyHeader = false
		refreshHeader()
	end
	if dirtyAfford then
		dirtyAfford = false
		gridEach(gar.grid, paintGarage)
	end
	if dirtyTeam then
		dirtyTeam = false
		refreshTeam()
	end
	if dirtySeason then
		dirtySeason = false
		refreshSeason()
		refreshBadges()
	end
end

local function queueRefresh()
	if isOpen and not refreshQueued then
		refreshQueued = true
		task.defer(refreshNow)
	end
end

repaintAfford = function()
	dirtyAfford = true
	queueRefresh()
end

-- TopBar "HQ" button: white outline while open. Its badge counts the cars bought since the garage
-- last opened that are not driven yet, and nothing else (upgrades live on the pads). Kept current
-- while the tablet is closed. Since the HQ button no longer leads to the New Season, a plot that
-- is already complete when you join gets one toast that points at the Team Office (the purchase
-- that completes a plot has the server's own toast, Purchases.buy).
local topBarCall: (string, any) -> ()
local queueTopBadge: () -> ()
local trackVehicles: () -> ()
local notePassBought: (number) -> ()
do
	local badgeQueued = false
	local lastBadge: number? = nil
	local knownVehicles: { [string]: boolean }? = nil -- owned cars at the last check; nil before the first Sync
	local passesBought: { [string]: boolean } = {} -- pass keys bought in this session

	function topBarCall(fn: string, value: any)
		local api = topBarApi
		if api and type(api[fn]) == "function" then
			pcall(api[fn], "HQ", value)
		end
	end

	local function refreshTopBadge()
		badgeQueued = false
		local n = 0
		for _ in unseenVehicles do
			n += 1
		end
		if topBarApi and n ~= lastBadge then
			lastBadge = n
			topBarCall("setBadge", n)
		end
	end

	function queueTopBadge()
		if topBarApi and not badgeQueued then
			badgeQueued = true
			task.defer(refreshTopBadge)
		end
	end

	local function markNew(id: string)
		newVehicles[id] = true
		if not (isOpen and currentMode == "Garage") then
			unseenVehicles[id] = true -- an open garage shows it already
		end
	end

	-- On owned / passes / rebirths changes (and once at init): a car that was not owned at the
	-- last check is new. The first check after the first Sync only takes the baseline. A Robux car
	-- is new only when its pass was bought in this session: the Sync always carries passes = {}
	-- and the server patches "passes" after it has asked MarketplaceService, so a pass owned from
	-- before joining arrives looking like a fresh purchase.
	function trackVehicles()
		if not State.synced then
			return
		end
		local owned = ownedSet()
		local passes = tbl(State.data.passes)
		local known = knownVehicles
		local now: { [string]: boolean } = {}
		for _, v in Vehicles.List do
			local itemId = Catalog.vehicleItemId(v.id)
			local have = if v.pass then passes[v.pass] == true else (owned[itemId] ~= nil and owned[itemId] ~= false)
			if have then
				now[v.id] = true
				if known and not known[v.id] and (v.pass == nil or passesBought[v.pass]) then
					markNew(v.id)
				end
			end
		end
		-- a new season takes the cash cars back: buying one again makes it new again
		for id in newVehicles do
			if not now[id] then
				newVehicles[id] = nil
				unseenVehicles[id] = nil
			end
		end
		knownVehicles = now
		queueTopBadge()
		local rb = rebirthCount()
		if known == nil and rb < L.FINAL_REBIRTH and Progress.isComplete(owned, rb) then
			notify(("Plot complete! Start Season %d at the Team Office in your HQ."):format(rb + 2), "Gold")
		end
	end

	-- PromptGamePassPurchaseFinished for this player with a purchase. The car turns new when the
	-- "passes" patch lands (trackVehicles), or here when that patch came first.
	function notePassBought(passId: number)
		if passId == 0 then
			return
		end
		local known = knownVehicles
		for _, p in ShopConfig.Passes do
			if p.id == passId then
				passesBought[p.key] = true
				for _, v in Vehicles.List do
					if v.pass == p.key and known and known[v.id] and player:GetAttribute("Vehicle") ~= v.id then
						markNew(v.id)
					end
				end
			end
		end
		queueTopBadge()
		dirtyGarage = true
		queueRefresh()
	end
end

local function bindPlot()
	local m = findPlot()
	if m == plotModel then
		return
	end
	if plotConn then
		plotConn:Disconnect()
		plotConn = nil
	end
	plotModel = m
	if m then
		plotConn = m.AttributeChanged:Connect(function(name: string)
			if name == "AIDrivers" or name == "AIVehicle" or name == "AILapTime" or name == "DoorMode" then
				dirtyTeam = true
				queueRefresh()
			end
		end)
	end
	dirtyTeam = true
	queueRefresh()
end

local function onStateKey(key: string)
	if key == "owned" or key == "passes" or key == "rebirths" then
		trackVehicles()
	end
	if key == "cash" then
		dirtyHeader, dirtySeason = true, true
	elseif key == "owned" or key == "rebirths" or key == "derived" then
		dirtyGarage, dirtyTeam, dirtySeason, dirtyHeader = true, true, true, true
	elseif key == "passiveRate" or key == "lapPayout" then
		dirtyHeader, dirtyTeam = true, true
	elseif key == "bestLaps" or key == "bestLapCars" or key == "race" or key == "raceBoosts" then
		dirtyTeam = true
	elseif key == "passes" or key == "settings" then
		dirtyGarage, dirtyTeam = true, true -- Robux cars, the 2x Cash / VIP strip, assists
	elseif key == "seasonFee" or key == "seasonCredit" then
		dirtySeason = true
	else
		return
	end
	queueRefresh()
end

------------------------------------------------------------------------------------------------
-- Tabs, open and close

local raceBlocked: () -> boolean
local openOfficeAt: (Vector3?) -> ()
do
	local pageTween: Tween? = nil
	local seatedStamp = 0 -- bumps on every open, so an older speed watch stops

	-- Only a tab of the current mode: the HQ garage never shows TEAM or SEASON.
	selectTab = function(name: string, animate: boolean)
		if not table.find(MODE_TABS[currentMode], name) then
			return
		end
		local changed = name ~= currentTab
		currentTab = name
		for _, tab in TABS do
			sh.pages[tab].Visible = tab == name
		end
		placeUnderline(animate and changed)
		if animate and changed then
			local page = sh.pages[name]
			if pageTween then
				pageTween:Cancel()
			end
			page.Position = UDim2.fromOffset(24, 0)
			pageTween = Kit.tween(page, TI.PAGE_INFO, { Position = UDim2.new() })
		end
		if name ~= "Season" then
			closeDialog()
		end
	end

	-- A race you are in blocks both modes, so the timing tower stays clear. So does a race car on
	-- the grid or after the flag (SpawnVehicle refuses to swap it).
	function raceBlocked(): boolean
		if raceLive() and enteredRace() then
			return true
		end
		local car = DriveController.vehicle()
		return car ~= nil and car:GetAttribute("Mode") == "Race"
	end

	local function carSpeed(): number
		local t = DriveController.telemetry()
		return if t then math.abs(t.speed) else 0
	end

	-- Why the tablet can't open in `mode` now, or nil. In a car the garage opens once the car is
	-- nearly stopped, so you can pick another car without getting out (DRIVE swaps it in place);
	-- the office is on foot only (its kiosk prompt hides while seated).
	local function blockReason(mode: string): string?
		local what = if mode == "Office" then "Team Office" else "HQ"
		if raceBlocked() then
			return ("The %s opens again after the race."):format(what)
		end
		if DriveController.active() then
			if mode == "Office" then
				return "Step out to use the Team Office."
			elseif carSpeed() >= L.SEATED_OPEN_SPEED then
				return "Slow down to open the HQ."
			end
		end
		return nil
	end

	-- The office opened at its kiosk (`spot`, where you stood) closes once you walk away from it.
	-- Every open bumps the stamp, so an older watch stops; an office opened any other way (no
	-- spot) is not watched, and switching it to the garage ends the watch.
	local officeStamp = 0
	local function watchOffice(spot: Vector3?)
		officeStamp += 1
		local stamp = officeStamp
		if not spot then
			return
		end
		task.spawn(function()
			while isOpen and currentMode == "Office" and officeStamp == stamp do
				local char = player.Character
				local root = char and char:FindFirstChild("HumanoidRootPart")
				if root and root:IsA("BasePart") and (root.Position - spot).Magnitude > L.OFFICE_LEAVE then
					closeTablet()
					return
				end
				task.wait(L.OFFICE_POLL)
			end
		end)
	end

	-- What a gamepad selects first: the current tab, or with no tab strip (the garage) the first
	-- car's button.
	local function entrySelection(): GuiObject
		if hd.tabs.Visible then
			return hd.tabButtons[currentTab]
		end
		local first = gar.grid.cells[1]
		if currentTab == "Garage" and first and first.root.Visible then
			return first.primary
		end
		return hd.close
	end

	-- While the garage is open in a car: close it if the car drives off, so it never covers the
	-- road at speed. Stops on close, on reopen and on getting out.
	local function watchSeated()
		seatedStamp += 1
		local stamp = seatedStamp
		task.spawn(function()
			while isOpen and seatedStamp == stamp and DriveController.active() do
				if carSpeed() > L.SEATED_CLOSE_SPEED then
					closeTablet()
					return
				end
				task.wait(L.SEATED_POLL)
			end
		end)
	end

	local openTweens: { Tween } = {}
	local function stopOpenTweens()
		for _, t in openTweens do
			t:Cancel()
		end
		table.clear(openTweens)
	end

	function Tablet.isOpen(): boolean
		return isOpen
	end

	-- Opening the garage counts as seeing its new cars (the HQ badge clears; NEW stays until driven).
	local function sawGarage()
		if currentMode == "Garage" and next(unseenVehicles) ~= nil then
			table.clear(unseenVehicles)
			queueTopBadge()
		end
	end

	-- `spot`: where you stood when the kiosk opened the office, for the walk-away close.
	-- Gamepad B backs out (the season dialog first). Bound above DriveInput (High + 100), which
	-- takes B while seated as the hold-to-get-out key: a press that closes the garage in a parked
	-- car is sunk here, so it never starts the get-out as well.
	local function bindGamepadClose(on: boolean)
		local action = "PaddockTabletClose"
		if on then
			ContextActionService:BindActionAtPriority(action, function(_, inputState: Enum.UserInputState)
				if inputState == Enum.UserInputState.Begin then
					if dialogOpen then
						closeDialog()
					else
						closeTablet()
					end
				end
				return Enum.ContextActionResult.Sink
			end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
		else
			ContextActionService:UnbindAction(action)
		end
	end
	local function openIn(mode: string, tab: string, spot: Vector3?)
		if not built then
			return
		end
		if isOpen then
			-- already open: switch mode and page in place
			if mode == "Office" and DriveController.active() then
				notify("Step out to use the Team Office.", "Info")
				return
			end
			local switched = mode ~= currentMode
			applyMode(mode)
			selectTab(tab, true)
			sawGarage()
			refreshStrip()
			watchOffice(spot)
			if switched and UserInputService.GamepadEnabled then
				GuiService.SelectedObject = entrySelection()
			end
			return
		end
		local why = blockReason(mode)
		if why then
			notify(why, "Info")
			return
		end
		applyMode(mode)
		selectTab(tab, false)
		sawGarage()
		isOpen = true
		bindGamepadClose(true)
		player:SetAttribute("OpenPanel", PANEL_NAME) -- other panels close themselves
		derivedFor = nil
		bindPlot()
		fit()
		refreshNow()
		refreshStrip() -- live prices (the shop reads them after the tablet was built)
		stopOpenTweens()
		sh.shade.Enabled = true
		sh.gui.Enabled = true
		sh.shadeButton.Modal = true
		sh.shadeButton.BackgroundTransparency = 1
		sh.popScale.Scale = 0.94
		sh.body.Position = UDim2.new(0.5, 0, 0.5, 18)
		table.insert(openTweens, Kit.tween(sh.shadeButton, TI.QUICK, { BackgroundTransparency = L.SHADE_ALPHA }))
		table.insert(openTweens, Kit.tween(sh.popScale, TI.OPEN_INFO, { Scale = 1 }))
		table.insert(openTweens, Kit.tween(sh.body, TI.OPEN_INFO, { Position = UDim2.fromScale(0.5, 0.5) }))
		if UserInputService.GamepadEnabled then
			GuiService.SelectedObject = entrySelection()
		end
		topBarCall("setActive", true)
		if DriveController.active() then
			watchSeated()
		end
		watchOffice(if mode == "Office" then spot else nil)
	end

	closeTablet = function()
		if not built or not isOpen then
			return
		end
		isOpen = false
		bindGamepadClose(false)
		dialogOpen = false
		season.dialog.Visible = false
		sh.shadeButton.Modal = false
		if player:GetAttribute("OpenPanel") == PANEL_NAME then
			player:SetAttribute("OpenPanel", nil)
		end
		topBarCall("setActive", false)
		if gearboxDirty and not assistsPending then
			saveGearbox(1)
		end
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(sh.gui) then
			GuiService.SelectedObject = nil
		end
		stopOpenTweens()
		local fade = Kit.tween(sh.shadeButton, TI.CLOSE_INFO, { BackgroundTransparency = 1 })
		table.insert(openTweens, fade)
		table.insert(openTweens, Kit.tween(sh.popScale, TI.CLOSE_INFO, { Scale = 0.96 }))
		table.insert(openTweens, Kit.tween(sh.body, TI.CLOSE_INFO, { Position = UDim2.new(0.5, 0, 0.5, 14) }))
		fade.Completed:Once(function(state)
			if state == Enum.PlaybackState.Completed and not isOpen then
				sh.gui.Enabled = false
				sh.shade.Enabled = false
			end
		end)
	end

	Tablet.close = closeTablet

	-- "Garage", nil, or "Upgrades" (the page the walk-over pads replaced): the HQ garage.
	-- "Team" / "Season": the office.
	function Tablet.open(tab: string?)
		if tab == "Team" or tab == "Season" then
			openIn("Office", tab)
		else
			openIn("Garage", "Garage")
		end
	end

	-- The kiosk inside the HQ (Build/Facility) opens this: TEAM unless "Season" is asked for.
	function Tablet.openOffice(tab: string?)
		openIn("Office", if tab == "Season" then "Season" else "Team")
	end

	-- The kiosk prompt, used standing at `spot`: the office, closing again once you walk away.
	function openOfficeAt(spot: Vector3?)
		openIn("Office", "Team", spot)
	end

	-- The HQ button and B: open the garage, close it, or turn an open office into it.
	function Tablet.toggle()
		if isOpen and currentMode == "Garage" then
			closeTablet()
		else
			openIn("Garage", "Garage")
		end
	end
end

------------------------------------------------------------------------------------------------
-- Build

local function buildShell()
	local playerGui = player:WaitForChild("PlayerGui")

	local shade = Instance.new("ScreenGui")
	shade.Name = "TabletShade"
	shade.ResetOnSpawn = false
	shade.IgnoreGuiInset = true
	shade.ScreenInsets = Enum.ScreenInsets.None
	shade.DisplayOrder = 11
	shade.Enabled = false
	local shadeButton = Instance.new("TextButton")
	shadeButton.Name = "Shade"
	shadeButton.AutoButtonColor = false
	shadeButton.Text = ""
	shadeButton.BackgroundColor3 = Color3.new(0, 0, 0)
	shadeButton.BackgroundTransparency = 1
	shadeButton.BorderSizePixel = 0
	shadeButton.Size = UDim2.fromScale(1, 1)
	shadeButton.Selectable = false
	shadeButton.Parent = shade
	shadeButton.Activated:Connect(function()
		closeTablet()
	end)
	shade.Parent = playerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "Tablet"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 12
	gui.Enabled = false

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(L.MAX_W, L.MAX_H) -- fit() places it on a whole screen pixel
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Parent = holder

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.fromScale(1, 1)
	body.Parent = holder
	local popScale = Instance.new("UIScale")
	popScale.Parent = body

	local shadow = Kit.frame({ Name = "Shadow", Color = Color3.new(0, 0, 0), Transparency = 0.55, Radius = 22, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 8), Size = UDim2.new(1, 16, 1, 16), Parent = body })
	shadow.ZIndex = 0

	local panel = Kit.frame({ Name = "Panel", Color = C.Panel, Radius = 16, Parent = body })
	panel.Active = true -- swallow clicks so the shade behind does not close the tablet
	Kit.gradient(panel, Color3.new(1, 1, 1), Color3.fromRGB(196, 198, 210), 90).Name = "Shade"
	Kit.stroke(panel).Name = "Edge"

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.ClipsDescendants = true
	content.Parent = panel

	local status = Kit.frame({ Name = "Status", Color = C.Carbon, Radius = 12, AnchorPoint = Vector2.new(0, 1), Position = UDim2.new(0, PAD, 1, 60), Size = UDim2.fromOffset(0, 40), ZIndex = 10, Parent = panel })
	status.AutomaticSize = Enum.AutomaticSize.XY
	status.Visible = false
	Kit.stroke(status).Name = "Edge"
	Kit.padding(status, 16, 10)
	Kit.list(status, 10, true).VerticalAlignment = Enum.VerticalAlignment.Center
	local statusDot = Kit.frame({ Name = "Dot", Color = C.Green, Radius = 5, Size = UDim2.fromOffset(10, 10), LayoutOrder = 1, ZIndex = 11, Parent = status })
	-- long messages wrap inside the panel (the width cap follows the panel in relayout)
	local statusText = Kit.text({ Name = "Text", Font = Kit.Fonts.Body, TextSize = 17, Size = UDim2.fromOffset(0, 20), Wrapped = true, LayoutOrder = 2, ZIndex = 11, Parent = status })
	statusText.AutomaticSize = Enum.AutomaticSize.XY
	local statusLimit = Instance.new("UISizeConstraint")
	statusLimit.MaxSize = Vector2.new(L.MAX_W - 2 * PAD - 72, math.huge)
	statusLimit.Parent = statusText

	sh = {
		shade = shade,
		shadeButton = shadeButton,
		gui = gui,
		holder = holder,
		fitScale = fitScale,
		body = body,
		popScale = popScale,
		panel = panel,
		content = content,
		pages = {},
		status = status,
		statusText = statusText,
		statusLimit = statusLimit,
		statusDot = statusDot,
	}
	hd = buildHeader(panel, function(name: string)
		selectTab(name, true)
	end)
	gar = buildGarage(content)
	team = buildTeam(content)
	season = buildSeason(content, panel)
	sh.pages.Garage = gar.page
	sh.pages.Team = team.page
	sh.pages.Season = season.page
	gui.Parent = playerGui
	built = true
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
	recolorTeam()
	selectTab(currentTab, false)
	fit()
end

------------------------------------------------------------------------------------------------
-- Wiring

do
	-- Nothing on the tablet depends on the race any more (the GP circuit is only driven in the
	-- server-wide race), so a race change only matters when it should close the tablet.
	local function onRaceChanged()
		if isOpen and raceBlocked() then
			closeTablet()
		end
	end

	local function registerTopBar()
		local mod = script.Parent:FindFirstChild("TopBar") or script.Parent:WaitForChild("TopBar", 15)
		if not mod or not mod:IsA("ModuleScript") then
			warn("[Tablet] TopBar module not found: the HQ tablet opens with B only")
			return
		end
		local ok, topBar = pcall((require :: any), mod)
		if ok and type(topBar) == "table" and type(topBar.registerButton) == "function" then
			local okReg, err = pcall(topBar.registerButton, "HQ", "Tablet", Tablet.toggle)
			if not okReg then
				warn("[Tablet] TopBar.registerButton failed: " .. tostring(err))
				return
			end
			topBarApi = topBar
			topBarCall("setActive", isOpen)
			queueTopBadge()
		else
			warn("[Tablet] TopBar has no registerButton(name, icon, callback)")
		end
	end

	-- Team Office kiosk prompts (Build/Facility tags them) replicate from every plot. This client
	-- only shows its own, and hides it while seated so E stays with the vehicle.
	local function gatePrompt(prompt: Instance)
		if not prompt:IsA("ProximityPrompt") then
			return
		end
		local plot = findPlot()
		local on = false
		if plot and player:GetAttribute("Vehicle") == nil then
			on = prompt:IsDescendantOf(plot)
		end
		if prompt.Enabled ~= on then
			prompt.Enabled = on
		end
	end

	local function gateAllPrompts()
		for _, prompt in CollectionService:GetTagged(OFFICE_TAG) do
			gatePrompt(prompt)
		end
	end

	local function onPromptTriggered(prompt: ProximityPrompt, who: Player)
		if who ~= player or not CollectionService:HasTag(prompt, OFFICE_TAG) then
			return
		end
		local plot = findPlot()
		if plot and prompt:IsDescendantOf(plot) then
			-- where you stand at the kiosk (its prompt reaches 8 studs): walking away from it closes
			-- the office again
			local char = player.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			openOfficeAt(if root and root:IsA("BasePart") then root.Position else nil)
		else
			notify("This is another team's office. Yours is in your own HQ.", "Info")
		end
	end

	-- Sitting in a car marks it driven: it leaves NEW and the HQ badge, and takes the DRIVING tag.
	local function onVehicleChanged()
		local id = player:GetAttribute("Vehicle")
		if type(id) == "string" then
			lastDriven = id
			newVehicles[id] = nil
			if unseenVehicles[id] then
				unseenVehicles[id] = nil
				queueTopBadge()
			end
		end
		gateAllPrompts()
		dirtyGarage = true
		queueRefresh()
	end

	function Tablet.init()
		if built then
			return
		end
		buildShell()

		State.Changed:Connect(onStateKey)

		DriveController.Changed:Connect(function()
			if DriveController.active() then
				closeTablet()
			end
		end)
		for _, attr in { "RaceState", "RaceId" } do
			workspace:GetAttributeChangedSignal(attr):Connect(onRaceChanged)
		end
		player:GetAttributeChangedSignal("RaceEntered"):Connect(onRaceChanged)
		player:GetAttributeChangedSignal("RaceFinished"):Connect(onRaceChanged)
		player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
			local open = player:GetAttribute("OpenPanel")
			if isOpen and open ~= nil and open ~= PANEL_NAME then
				closeTablet() -- another panel (Shop, Rewards) opened
			end
		end)
		player:GetAttributeChangedSignal("PlotIndex"):Connect(function()
			bindPlot()
			gateAllPrompts()
		end)
		player:GetAttributeChangedSignal("Vehicle"):Connect(onVehicleChanged)
		CollectionService:GetInstanceAddedSignal(OFFICE_TAG):Connect(gatePrompt)
		ProximityPromptService.PromptTriggered:Connect(onPromptTriggered)
		-- a Robux car bought here is NEW (a pass owned from before joining is not)
		MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who: Player, passId: number, purchased: boolean)
			if who == player and purchased then
				notePassBought(passId)
			end
		end)
		player:GetAttributeChangedSignal("TeamId"):Connect(function()
			recolorTeam()
			dirtyHeader, dirtyGarage, dirtySeason = true, true, true
			queueRefresh()
		end)
		for _, attr in { "Assists", "Gearbox" } do
			player:GetAttributeChangedSignal(attr):Connect(function()
				dirtyGarage = true
				queueRefresh()
			end)
		end
		bindPlot()
		gateAllPrompts()
		onVehicleChanged()
		trackVehicles() -- takes the owned-car baseline when the first Sync came before init

		-- B on a keyboard toggles the garage (gamepad B backs out: bindGamepadClose). Escape is not
		-- bound: it always opens the Roblox menu as well, and that menu then holds the keys.
		UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
			local key = input.KeyCode
			if key == Enum.KeyCode.B and not processed and UserInputService:GetFocusedTextBox() == nil then
				Tablet.toggle()
			end
		end)

		task.spawn(registerTopBar)
	end
end

return Tablet
