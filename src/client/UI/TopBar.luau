--!strict
-- HUD: cash and the side menu, the Roblox simulator way, kept small and tight in the top-left
-- corner so the middle of the screen stays clear.
--
--   * Cash panel in the corner: cash in FredokaOne cash green (counts up, a "+$x" floats out
--     beside it on gains, a red flash on spends), the team chip (once claimed) and the season chip
--     (Season 2 on) straddling its top edge. "+$x a second" under the cash is the passive income only
--     (the hired AI drivers, PlayerData.passiveRate); until a driver is hired there is no rate
--     line and the cash sits in the middle of the panel.
--   * 2X BOOST pill under it: sells the 15-minute 2x boost (Robux pill); while a boost runs it
--     turns green and counts down. Clicking it always offers the boost (it stacks).
--   * Bonus chip right of the 2X BOOST pill (DESIGN "Social bonuses"): "FRIEND BONUS +10%",
--     "PREMIUM BONUS +10%" or both, from the FriendBonus / PremiumBonus attributes the server puts on
--     you (Services/Social). Small and plain; folds away with the 2X pill on a race screen.
--   * Side menu: two narrow columns of 44 px Kit.iconButtons with their captions in small dark
--     tags. The free buttons first (PADDOCK, HQ, REWARDS, FIND NEXT: Controllers/PadGuide's yellow
--     button with a down arrow, white-outlined while it leads to a pad, FEEDBACK: UI/Feedback's
--     speech bubble, INVITE: UI/Invite's two figures, only where Roblox lets you invite), then SHOP and the Robux offers (2X CASH, VIP, FLY
--     CAR: a small Robux price pill under the caption, hidden once owned), the buttons other modules register
--     (PADDOCK, HQ, REWARDS) and Offers' timed STARTER button.
--   * Drawn at whole-number scale (Kit.hudScale: crisp text, 14 px captions). The columns sit
--     wide enough apart that neighbouring captions and pills never touch. Short screens get a
--     third column, then the menu scrolls. It sits below the Roblox top bar (CoreUISafeInsets),
--     above the touch steering while driving, and slides out for the whole race on a racer's screen
--     (UI/RaceCalm: grid to flag) and while the race timing tower (also on the left) is up. While you are entered in a race or the results card shows, the Robux
--     (2X BOOST and the offer buttons) folds away and the free buttons close up (raceScreen).
--   * Racing trim (2026-12-02, the owner: "more of a racing vibe"): the cash panel wears the
--     team's livery slashes on its right end (yellow and white before a team is claimed) and a
--     small red and white kerb across its bottom edge. Nothing racing goes on the Robux pills.
--   * Sets Kit.accent to the claimed team's primary colour and fires TopBar.AccentChanged.
--
--   TopBar.init()
--   TopBar.registerButton(name, icon?, callback): TextButton
--       icon: an asset id ("rbxassetid://..."), a built-in icon key (Tablet / HQ, Paddock / Garage,
--       Shop / Bag / Cart, Rewards / Gift, Trophy, Flag / Race, Settings, Car, Find / Arrow, Feedback /
--       Bubble, Invite / Friends, Map), a 1-3 character
--       glyph, or nil (drawn from the name)
--   TopBar.registerOffer(name, spec, callback): TextButton   a Robux offer with a price pill under it
--   TopBar.setBadge(name, value)   true / number / string shows a badge, false / 0 / nil hides it
--   TopBar.setActive(name, on)     white outline while that button's panel is open
--   TopBar.setVisible(name, on)    show or hide a side button
--   TopBar.setLabel(name, text)    the caption under a side button (a countdown, say)
--   TopBar.setPrice(name, price)   the Robux pill on an offer button
--   TopBar.cashPanel(): GuiObject? the cash panel (anchor for cash nudges)
--   TopBar.menuRight(): number?    the side menu's right edge (screen px), nil while hidden
--   TopBar.button(name): GuiObject? a side button by caption (PADDOCK, HQ, SHOP...), nil while
--                                  it or the menu is hidden (the how-to-play cards ring it)
--   TopBar.team(): string?         the claimed team id
--   TopBar.ORDER                   side-menu order by button name (others follow in order added)
--   TopBar.AccentChanged           RBXScriptSignal (color: Color3, teamId: string)
local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local ShopConfig = require(Shared.Config.Shop)
local Economy = require(Shared.Config.Economy)
local SocialConfig = require(Shared.Config.Social)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Kit)
local RaceCalm = require(script.Parent.RaceCalm)
local State = require(script.Parent.Parent.State)

local TopBar = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local accentEvent = Instance.new("BindableEvent")
TopBar.AccentChanged = accentEvent.Event

------------------------------------------------------------------------------------------------
-- Layout (design px, drawn at Kit.hudScale: 1, or 2 on 4K-class screens)

local L = {
	EDGE_X = 8, -- from the safe area's left edge
	PHONE_EDGE = 4, -- EDGE_X and TOP_GAP on a phone (Kit.isPhone), hard into the corner
	TOP_GAP = 8, -- below the Roblox top bar
	BOTTOM_GAP = 12,
	COL_W = 192, -- cash panel (176 before the livery); it widens when the chips or the rate need the room
	CHIP_TOP = 10, -- the team and season chips straddle the cash panel's top edge
	CHIP_H = 20,
	MORE_H = 24, -- the MORE hint under a side menu that scrolls
	MORE_GAP = 4, -- between the menu's last visible row and MORE
	CHIP_PAD = 8, -- chip text inset, each side
	CHIP_INSET = 8, -- chips from the cash panel's left and right ends
	CASH_H = 52,
	GAP = 10, -- the kerb tape across the cash panel's bottom edge hangs 6 px into this
	BOOST_H = 30,
	BTN = 44, -- 2026-11-19, the owner: the menu buttons were too big (56)
	BTN_X = 8, -- the first column sits this far in, so a wide caption tag stays on screen
	MIN_PITCH = 58, -- column pitch floor (button plus 14)
	PAIR_GAP = 4, -- clearance between neighbouring caption tags and price pills
	PILL_H = 22,
	TAG_H = 18, -- Kit.iconButton's caption tag at 14 px
	ROW_GAP = 8, -- between a row's caption tags (or price pills) and the next row's buttons
	PILL_GAP = 3, -- a price pill hangs under its button's caption tag, this far below it
	PAD_L = 14, -- grid margins for halos, captions, badges and pills (the grid scrolls, so it clips)
	PAD_R = 14,
	PAD_T = 12, -- a count badge's overhang above the first row
	PAD_B = 4,
	MAX_COLS = 3,
	STEER_GAP = 10,
	THUMB_RESERVE = 0.4, -- share of the screen height kept clear for the on-foot thumbstick
	-- racing trim on the cash panel
	LIVERY_W = 46, -- the livery slashes' clip: both 48 px slashes fit whole at a 20 degree rake (36 cut the first one)
	LIVERY_R = 14, -- clip from the panel's right edge: clear of its 12 px corners
	TAPE_INSET = 10, -- the kerb tape's ends from the panel's left and right edges
	TAPE_BUILT = 480, -- the tape's bars are laid once for this width; it is then resized, never rebuilt
	AMOUNT_X = 46, -- the cash amount's left edge (right of the coin)
	TEXT_GAP = 4, -- between the cash text and the livery
}
local LIVERY_SPACE = L.LIVERY_W + L.LIVERY_R
local HEAD_H = L.CHIP_TOP + L.CASH_H + L.GAP + L.BOOST_H
local TAG_HANG = L.TAG_H // 2 -- a caption tag straddles its button's bottom edge
-- A price pill hangs under the caption tag (2026-12-02: across the top edge it hid half the icon).
local PILL_TOP = L.BTN + TAG_HANG + L.PILL_GAP
local PILL_BELOW = L.PILL_GAP + L.PILL_H -- extra height a row with a price pill takes
local DISPLAY_ORDER = 6 -- above DriveHud (4) and RaceHud (3), under every panel
local TICK = 0.25

-- The free buttons first, then the store and the Robux offers (2026-11-19, the owner: the Robux
-- was too in your face).
local ORDER: { [string]: number } = {
	PADDOCK = 0,
	HQ = 1,
	REWARDS = 2,
	["FIND NEXT"] = 3,
	FEEDBACK = 4, -- UI/Feedback: bug reports and suggestions (2026-12-05)
	MAP = 5, -- UI/IslandMap: the island map, waypoints, time trials and Golden Wrenches
	INVITE = 6, -- UI/Invite: Roblox's invite prompt (hidden where invites can't be sent)
	SHOP = 10,
	STARTER = 11,
	["2X CASH"] = 12,
	VIP = 13,
	["FLY CAR"] = 14,
}
TopBar.ORDER = ORDER

local NAV_COLOR: { [string]: Color3 } = {
	SHOP = C.Robux,
	PADDOCK = C.Blue,
	HQ = C.Orange,
	REWARDS = C.Green,
	["FIND NEXT"] = C.Yellow, -- the pad guide's own yellow (its trail, ring and arrow)
	FEEDBACK = C.Blue,
	INVITE = C.Purple,
	MAP = C.Green,
}

type Builtin = { name: string, item: string, icon: string, color: Color3 }
local BUILTIN_OFFERS: { Builtin } = {
	{ name = "2X CASH", item = "CashX2", icon = "x2", color = C.Yellow },
	{ name = "VIP", item = "VIP", icon = "vip", color = C.Purple },
	{ name = "FLY CAR", item = "FlyingCar", icon = "car", color = C.Red },
}
local BOOST_ITEM = "Boost15"

local SLIDE = TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local POP = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local TINT = TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GAIN_RISE = TweenInfo.new(1.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GAIN_FADE = TweenInfo.new(0.5, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.6)

local SPEND_RED = Color3.fromRGB(255, 96, 96)

------------------------------------------------------------------------------------------------
-- Types and state

export type OfferSpec = {
	icon: string?, -- icon key / glyph / image, as registerButton
	color: Color3?, -- button fill (default Colors.Pink)
	label: string?, -- caption under the button (default the name)
	price: (number | string)?, -- Robux pill
	order: number?, -- default TopBar.ORDER[name]
	attention: Kit.AttentionKind?, -- idle motion on the button itself
}

type Entry = {
	key: string,
	callback: () -> (),
	order: number,
	seq: number,
	ib: Kit.IconButton,
	pill: Kit.RobuxPill?,
	visible: boolean,
	active: boolean,
}

type Ui = {
	gui: ScreenGui,
	root: Frame,
	scale: UIScale,
	cash: Frame,
	amount: TextLabel,
	rate: TextLabel,
	gain: TextLabel,
	teamChip: Frame,
	teamText: TextLabel,
	seasonChip: Frame,
	seasonText: TextLabel,
	boost: TextButton,
	boostText: TextLabel,
	boostPill: Kit.RobuxPill,
	bonusChip: Frame,
	bonusText: TextLabel,
	grid: ScrollingFrame,
	more: TextButton,
	livery: Frame,
	tape: Frame,
}

local ui: Ui? = nil
local entries: { Entry } = {}
local byKey: { [string]: Entry } = {}
local seqCounter = 0
local started = false
local shown = false -- slid in after the first Sync
local hidden = false -- slid out for the timing tower
local rootTween: Tween? = nil
local lastSig = ""

local teamId: string? = nil
local shownCash = 0
local lastCash: number? = nil
local cashGen = 0
local gainSum = 0
local gainAt = 0
local gainTweens: { Tween } = {}
local boostEnds = 0
local boostOn = false
local lastBoostText = ""
local season = 1
local cashW = L.COL_W -- the cash panel's current width (fitHead)
local boostTextW = 0 -- the 2X pill's text area: its widest text, so the pill never resizes per second
-- Race screens keep Robux out of the way: while you are entered in a race (car picker, grid,
-- lights, racing) or the results card is up, the 2X BOOST pill and the Robux offer buttons
-- (2X CASH, VIP, FLY CAR, STARTER) fold away and the free buttons close up under the cash.
local quiet = false

------------------------------------------------------------------------------------------------
-- Helpers

local function even(n: number): number
	local r = math.ceil(n)
	return if r % 2 == 0 then r else r + 1
end

local function fredokaWidth(text: string, size: number): number
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(2000, 200))
	end)
	return math.ceil(if ok then v.X else #text * size * 0.62)
end

local function cashText(v: number): string
	if math.abs(v) < 1e6 then
		return Format.commas(v)
	end
	return Format.short(v)
end

local function clockText(seconds: number): string
	local t = math.max(0, math.ceil(seconds))
	local h = t // 3600
	local m = (t % 3600) // 60
	local s = t % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end
	return string.format("%d:%02d", m, s)
end

-- Team colours that are too dark for a chip (navy, racing green) are lifted, keeping their hue.
local function vivid(c: Color3): Color3
	local h, s, v = c:ToHSV()
	if v < 0.6 then
		return Color3.fromHSV(h, s, 0.6)
	end
	return c
end

local function luma(c: Color3): number
	return 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
end

-- The cash panel's livery on its dark Carbon face: the team primary (lifted if too dark) as the
-- wide slash and whichever of the secondary and accent reads better on Carbon as the thin one;
-- yellow and white before a team is claimed.
local function liveryColors(team: Teams.Team?): (Color3, Color3)
	if not team then
		return C.Yellow, C.White
	end
	local primary, secondary, accent = Kit.teamColors(team)
	local base = luma(C.Carbon)
	local thin = if math.abs(luma(secondary) - base) >= math.abs(luma(accent) - base) then secondary else accent
	return vivid(primary), thin
end

-- Recolours the livery slashes in place (never rebuilt), with Kit.livery's outline rule: a 2 px
-- outline only on a slash within 40 luminance of the Carbon face.
local function paintLivery(clip: Frame, wide: Color3, thin: Color3)
	local colors: { [string]: Color3 } = { Secondary = wide, Accent = thin }
	for name, c in colors do
		local bar = clip:FindFirstChild(name)
		if bar and bar:IsA("Frame") then
			bar.BackgroundColor3 = c
			local near = math.abs(luma(c) - luma(C.Carbon)) * 255 < 40
			local edge = bar:FindFirstChildOfClass("UIStroke")
			if edge then
				edge.Enabled = near
			elseif near then
				Kit.stroke(bar, C.Outline, 2, 0)
			end
		end
	end
end

-- Shop, required on first use (it is required after us; nothing here needs it at load).
local shopApi: any = nil
local function shop(): any
	if shopApi == nil then
		local mod = script.Parent:FindFirstChild("Shop")
		if not mod or not mod:IsA("ModuleScript") then
			return nil
		end
		local ok, api = pcall((require :: any), mod)
		shopApi = if ok and type(api) == "table" then api else false
	end
	return if shopApi then shopApi else nil
end

local function promptItem(key: string)
	local api = shop()
	if api and type(api.prompt) == "function" then
		local ok, err = pcall(api.prompt, key)
		if not ok then
			warn("[TopBar] Shop.prompt failed: " .. tostring(err))
		end
	end
end

local function priceOf(key: string): number
	local api = shop()
	if api and type(api.price) == "function" then
		local ok, p = pcall(api.price, key)
		if ok and type(p) == "number" then
			return p
		end
	end
	local pass = ShopConfig.PassByKey[key]
	if pass then
		return pass.price
	end
	local product = ShopConfig.ProductByKey[key]
	return if product then product.price else 0
end

local function ownsPass(key: string): boolean
	local passes = State.get("passes")
	return type(passes) == "table" and passes[key] == true
end

------------------------------------------------------------------------------------------------
-- Icons: chunky white shapes with the dark outline, drawn on a 20-unit grid in the icon box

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
	robux = "robux",
	rewards = "trophy",
	reward = "trophy",
	trophy = "trophy",
	trophies = "trophy",
	gift = "gift",
	daily = "gift",
	starter = "gift",
	pack = "gift",
	flag = "flag",
	race = "flag",
	settings = "sliders",
	options = "sliders",
	sliders = "sliders",
	car = "car",
	["fly car"] = "car",
	flycar = "car",
	x2 = "x2",
	["2x"] = "x2",
	["2x cash"] = "x2",
	vip = "vip",
	crown = "vip",
	find = "arrow",
	["find next"] = "arrow",
	arrow = "arrow",
	feedback = "bubble",
	report = "bubble",
	chat = "bubble",
	bubble = "bubble",
	invite = "friends",
	friends = "friends",
	friend = "friends",
	map = "map",
	["island map"] = "map",
}

local W = Color3.new(1, 1, 1)

local function piece(holder: Frame, k: number, x: number, y: number, w: number, h: number, radius: number, color: Color3, outline: boolean, z: number): Frame
	local f = Instance.new("Frame")
	f.Name = "Piece"
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.Position = UDim2.fromOffset(math.floor(x * k + 0.5), math.floor(y * k + 0.5))
	f.Size = UDim2.fromOffset(math.max(2, math.floor(w * k + 0.5)), math.max(2, math.floor(h * k + 0.5)))
	f.ZIndex = holder.ZIndex + z
	if radius > 0 then
		Kit.corner(f, math.floor(radius * k + 0.5))
	end
	if outline then
		Kit.stroke(f, C.Outline, 2, 0)
	end
	f.Parent = holder
	return f
end

local function glyph(holder: Frame, text: string, size: number, color: Color3?, font: Font?)
	local n = utf8.len(text) or #text
	local ts = if n <= 1 then math.floor(size * 0.9) elseif n == 2 then math.floor(size * 0.8) else math.floor(size * 0.6)
	Kit.text({
		Name = "Glyph",
		Text = text,
		Font = font or Kit.Fonts.Title,
		TextSize = ts,
		Color = color or C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Outline = true,
		ZIndex = holder.ZIndex + 1,
		Parent = holder,
	})
end

local function drawKind(holder: Frame, kind: string, size: number)
	local k = size / 20
	local ink = C.Ink
	if kind == "robux" then
		glyph(holder, Kit.ROBUX, math.floor(size / 0.9), C.Text, Kit.Fonts.Robux)
	elseif kind == "x2" then
		glyph(holder, "2X", size)
	elseif kind == "vip" then
		glyph(holder, "VIP", size, C.Yellow)
	elseif kind == "tablet" then
		piece(holder, k, 3, 1, 14, 18, 3, W, true, 0)
		piece(holder, k, 6, 5, 8, 2, 1, ink, false, 1)
		piece(holder, k, 6, 9, 8, 2, 1, ink, false, 1)
		piece(holder, k, 6, 13, 5, 2, 1, ink, false, 1)
	elseif kind == "garage" then
		piece(holder, k, 2, 6, 16, 13, 1, W, true, 0)
		piece(holder, k, 0, 2, 20, 5, 1, W, true, 1)
		piece(holder, k, 5, 9, 10, 10, 0, ink, false, 2)
		piece(holder, k, 5, 11, 10, 2, 0, W, false, 3)
		piece(holder, k, 5, 15, 10, 2, 0, W, false, 3)
	elseif kind == "bag" then
		piece(holder, k, 6, 1, 8, 9, 4, W, true, 0)
		piece(holder, k, 7.5, 2.5, 5, 7, 3, ink, false, 1)
		piece(holder, k, 2, 6, 16, 13, 3, W, true, 2)
		piece(holder, k, 8, 10, 4, 4, 2, ink, false, 3)
	elseif kind == "gift" then
		piece(holder, k, 3, 1, 6, 5, 2, W, true, 0)
		piece(holder, k, 11, 1, 6, 5, 2, W, true, 0)
		piece(holder, k, 2, 9, 16, 10, 2, W, true, 1)
		piece(holder, k, 1, 5, 18, 5, 1, W, true, 2)
		piece(holder, k, 8.5, 5, 3, 14, 0, C.Red, false, 3)
	elseif kind == "trophy" then
		piece(holder, k, 0, 2, 6, 7, 3, W, true, 0)
		piece(holder, k, 14, 2, 6, 7, 3, W, true, 0)
		piece(holder, k, 8, 10, 4, 5, 0, W, true, 0)
		piece(holder, k, 4, 1, 12, 10, 4, W, true, 1)
		piece(holder, k, 4, 15, 12, 4, 1, W, true, 1)
		piece(holder, k, 8.5, 3, 3, 3, 1, C.Yellow, false, 2)
	elseif kind == "flag" then
		piece(holder, k, 2, 1, 3, 18, 1, W, true, 0)
		local f = piece(holder, k, 5, 2, 14, 10, 1, W, true, 1)
		f.ClipsDescendants = true
		local cell = math.floor(f.Size.X.Offset / 4 + 0.5)
		for i = 0, 7 do
			local cx, cy = i % 4, i // 4
			if (cx + cy) % 2 == 0 then
				local sq = Instance.new("Frame")
				sq.Name = "Sq"
				sq.BorderSizePixel = 0
				sq.BackgroundColor3 = ink
				sq.Position = UDim2.fromOffset(cx * cell, cy * cell)
				sq.Size = UDim2.fromOffset(cell, cell)
				sq.ZIndex = f.ZIndex + 1
				sq.Parent = f
			end
		end
	elseif kind == "sliders" then
		for i, x in { 11, 4, 9 } do
			local y = 2 + (i - 1) * 7
			piece(holder, k, 1, y + 1, 18, 3, 1, W, true, 0)
			piece(holder, k, x, y - 1, 6, 7, 3, W, true, 1)
		end
	elseif kind == "arrow" then
		-- the pad guide's down arrow (Controllers/PadGuide draws the same one over the pad): a shaft
		-- and a V, white over one dark outline (drawn as a bigger dark copy underneath, so the
		-- pieces show no seams where they overlap)
		local back = (5 - 2) * math.sqrt(0.5) -- an arm's centre, half an arm back from the tip (10, 17)
		for layer = 1, 2 do
			local g = if layer == 1 then 1.5 else 0
			local color = if layer == 1 then C.Outline else W
			piece(holder, k, 8 - g, 0.5 - g, 4 + 2 * g, 13 + 2 * g, 1, color, false, layer * 2 - 2)
			local l = piece(holder, k, 10 - back - 5 - g, 17 - back - 2 - g, 10 + 2 * g, 4 + 2 * g, 1, color, false, layer * 2 - 1)
			l.Rotation = 45
			local r = piece(holder, k, 10 + back - 5 - g, 17 - back - 2 - g, 10 + 2 * g, 4 + 2 * g, 1, color, false, layer * 2 - 1)
			r.Rotation = -45
		end
	elseif kind == "bubble" then
		-- a speech bubble with three dots (FEEDBACK): white over one dark outline, drawn as a bigger
		-- dark copy underneath so the tail shows no seam where it meets the bubble
		for layer = 1, 2 do
			local g = if layer == 1 then 1.5 else 0
			local color = if layer == 1 then C.Outline else W
			piece(holder, k, 1 - g, 2 - g, 18 + 2 * g, 12 + 2 * g, 4, color, false, layer * 2 - 2)
			local tail = piece(holder, k, 4 - g, 11 - g, 5 + 2 * g, 5 + 2 * g, 0, color, false, layer * 2 - 1)
			tail.Rotation = 45
		end
		for i = 0, 2 do
			piece(holder, k, 4.5 + i * 4, 6.5, 3, 3, 2, ink, false, 4)
		end
	elseif kind == "friends" then
		-- two figures side by side (INVITE): a head and rounded shoulders each, the front one bigger
		piece(holder, k, 0, 10, 10, 9, 4, W, true, 0)
		piece(holder, k, 2, 3, 6, 6, 3, W, true, 1)
		piece(holder, k, 7, 9, 13, 10, 5, W, true, 2)
		piece(holder, k, 10, 1, 7, 7, 3.5, W, true, 3)
	elseif kind == "map" then
		-- a folded map (MAP): three panels folded in a zigzag, a road across them and a red pin
		piece(holder, k, 1, 4, 6, 15, 1, W, true, 0)
		piece(holder, k, 7, 1, 6, 15, 1, W, true, 1)
		piece(holder, k, 13, 4, 6, 15, 1, W, true, 0)
		piece(holder, k, 2.5, 13, 15, 2, 1, C.Green, false, 2)
		piece(holder, k, 9, 3, 6, 6, 3, C.Red, true, 3)
		piece(holder, k, 11, 8, 2, 4, 1, C.Red, false, 3)
	elseif kind == "car" then
		-- an open-wheel race car side-on: rear wing, cockpit, body, front wing, two big wheels
		piece(holder, k, 15, 6, 2, 4, 0, W, true, 0)
		piece(holder, k, 13, 3, 7, 3, 1, W, true, 1)
		piece(holder, k, 7, 6, 6, 4, 2, W, true, 0)
		piece(holder, k, 1, 9, 17, 5, 2, W, true, 1)
		piece(holder, k, 0, 13, 6, 2, 0, W, true, 2)
		piece(holder, k, 8.5, 7, 2.5, 2.5, 1, ink, false, 2)
		piece(holder, k, 2, 11, 6, 6, 3, ink, true, 3)
		piece(holder, k, 12, 11, 6, 6, 3, ink, true, 3)
		piece(holder, k, 4, 13, 2, 2, 1, W, false, 4)
		piece(holder, k, 14, 13, 2, 2, 1, W, false, 4)
	end
end

-- Draws the icon for a side button into Kit.iconButton's icon box.
local function paintIcon(holder: Frame, icon: string?, name: string)
	holder:ClearAllChildren()
	local size = holder.Size.X.Offset
	if icon and (string.sub(icon, 1, 8) == "rbxasset" or string.sub(icon, 1, 4) == "http") then
		local img = Instance.new("ImageLabel")
		img.Name = "Image"
		img.BackgroundTransparency = 1
		img.Image = icon
		img.ScaleType = Enum.ScaleType.Fit
		img.Size = UDim2.fromScale(1, 1)
		img.ZIndex = holder.ZIndex + 1
		img.Parent = holder
		return
	end
	if string.upper(name) == "SHOP" then
		drawKind(holder, "robux", size)
		return
	end
	-- built-in keys first, so a short key such as "HQ" draws the icon rather than the letters
	local kind = if icon then ICON_ALIAS[string.lower(icon)] else nil
	if kind then
		drawKind(holder, kind, size)
		return
	end
	local n = if icon then (utf8.len(icon) or #icon) else 0
	if icon and n > 0 and n <= 3 then
		glyph(holder, string.upper(icon), size)
		return
	end
	local byName = ICON_ALIAS[string.lower(name)]
	if byName then
		drawKind(holder, byName, size)
		return
	end
	glyph(holder, string.upper(string.sub(name, 1, 1)), size)
end

------------------------------------------------------------------------------------------------
-- Build

local CHIP_TEXT = 14
local MORE_TEXT = "MORE" -- the scroll hint under a side menu that scrolls
local MORE_TEXT_SIZE = 14
-- The cash amount's y with the rate line under it, and centred without it. The rate line sits
-- 2 px higher than before the kerb tape, whose top outline is at CASH_H - 6.
local AMOUNT_Y_RATE = 8
local AMOUNT_Y_ALONE = (L.CASH_H - 26) // 2
local RATE_Y = 31

-- How far the side menu scrolls and one row's step, both in screen px: CanvasPosition is measured
-- after the UIScale, unlike CanvasSize (Studio review 2026-12-18: at the phone scale 0.8 a design-px
-- step left a sliver of the next row showing). Set by layout; scrollMax 0 = it fits.
local scrollMax = 0
local scrollStep = 1

-- MORE shows while the side menu scrolls and its end is still out of view.
local function moreVisible()
	local u = ui
	if not u then
		return
	end
	u.more.Visible = u.grid.Visible and scrollMax > 0 and u.grid.CanvasPosition.Y < scrollMax - 2
end

local function chip(parent: Instance, name: string, color: Color3): (Frame, TextLabel)
	local f = Kit.frame({
		Name = name,
		Size = UDim2.fromOffset(80, L.CHIP_H),
		Color = color,
		Radius = 8,
		ZIndex = 5,
		Parent = parent,
	})
	Kit.stroke(f, C.Outline, 2, 0)
	local t = Kit.text({
		Name = "Text",
		Font = Kit.Fonts.Title,
		TextSize = CHIP_TEXT,
		Color = Kit.inkOn(color, CHIP_TEXT),
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 6,
		Parent = f,
	})
	f.Visible = false
	return f, t
end

local function setChipText(f: Frame, t: TextLabel, text: string)
	t.Text = text
	f.Size = UDim2.fromOffset(even(fredokaWidth(text, CHIP_TEXT) + 2 * L.CHIP_PAD), L.CHIP_H)
end

-- px right of the cash text: the gap and the livery on the panel's right end
local TEXT_RIGHT = L.TEXT_GAP + LIVERY_SPACE

-- The widest cash amount (24 px): commas up to 999,999, then the short form ("99.9Qa").
local function amountRoom(): number
	return math.max(fredokaWidth("999,999", 24), fredokaWidth("99.9Qa", 24)) + 2
end

-- The cash panel's width: COL_W, or wider when the team chip (left) and the season chip (right)
-- would meet across its top edge, or the amount or the rate line ("+$1.25M a second") would run
-- into the livery. Everything inside follows it (the livery is anchored to the right edge, the
-- kerb tape is resized).
local function fitHead(u: Ui)
	local teamW = if u.teamChip.Visible then u.teamChip.Size.X.Offset else 0
	local seasonW = if u.seasonChip.Visible then u.seasonChip.Size.X.Offset else 0
	local gap = if teamW > 0 and seasonW > 0 then 6 else 0
	local rateW = if u.rate.Visible then L.AMOUNT_X + 1 + fredokaWidth(u.rate.Text, u.rate.TextSize) + 2 + TEXT_RIGHT else 0
	local amountW = L.AMOUNT_X + amountRoom() + TEXT_RIGHT
	local w = math.max(L.COL_W, even(2 * L.CHIP_INSET + teamW + gap + seasonW), even(rateW), even(amountW))
	cashW = w
	u.cash.Size = UDim2.fromOffset(w, L.CASH_H)
	u.amount.Size = UDim2.fromOffset(w - L.AMOUNT_X - TEXT_RIGHT, 26)
	u.rate.Size = UDim2.fromOffset(w - (L.AMOUNT_X + 1) - TEXT_RIGHT, 16)
	u.tape.Size = UDim2.fromOffset(w - 2 * L.TAPE_INSET, u.tape.Size.Y.Offset)
	u.seasonChip.Position = UDim2.fromOffset(w - L.CHIP_INSET, 0)
end

-- The 2X pill's text area: wide enough for its widest text, so the countdown never moves the pill.
local function boostWidth(): number
	return math.max(fredokaWidth("2X BOOST", 18), fredokaWidth("2X  00:00", 18), fredokaWidth("2X  0:00:00", 18)) + 2
end

-- The bonus chip: 6 px right of the 2X pill, centred on its row; hidden with it on a race screen.
local bonusLabel: string? = nil
local function placeBonus(u: Ui)
	local y = L.CHIP_TOP + L.CASH_H + L.GAP + (L.BOOST_H - L.CHIP_H) // 2
	u.bonusChip.Position = UDim2.fromOffset(u.boost.Size.X.Offset + 6, y)
	u.bonusChip.Visible = bonusLabel ~= nil and u.boost.Visible
end

-- The 2X pill: its text area (sized once for its widest text), then the Robux price pill.
local function fitBoost(u: Ui)
	local pillW = u.boostPill.root.Size.X.Offset
	u.boost.Size = UDim2.fromOffset(even(10 + boostTextW + 8 + pillW + 5), L.BOOST_H)
	placeBonus(u)
end

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "TopBar"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- below the Roblox top bar, clear of notches
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = DISPLAY_ORDER

	local root = Instance.new("Frame")
	root.Name = "Side"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromOffset(L.COL_W, HEAD_H)
	root.Position = UDim2.fromOffset(-L.COL_W - 200, 80)
	root.Visible = false
	root.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = root

	-- Cash panel ------------------------------------------------------------------------------
	-- The chips cover its top 10 px, so the coin and the amount sit just below that.
	local cash = Kit.frame({
		Name = "Cash",
		Size = UDim2.fromOffset(L.COL_W, L.CASH_H),
		Position = UDim2.fromOffset(0, L.CHIP_TOP),
		Color = C.Carbon,
		Radius = 12,
		Stroke = true,
		ZIndex = 2,
		Parent = root,
	})
	Kit.bevel(cash, 4)
	-- racing trim: livery slashes on the right end (above the lip, clear of the corners) and a
	-- kerb tape across the bottom edge. The tape's bars are laid once for TAPE_BUILT px; fitHead
	-- only resizes it (its clip hides the rest).
	local livery = Kit.livery(cash, { primary = C.Yellow:ToHex(), secondary = C.Yellow:ToHex(), accent = C.White:ToHex() }, {
		Width = L.LIVERY_W,
		Height = L.CASH_H - 4,
		Right = L.LIVERY_R,
		Top = 0,
		Fill = C.Carbon,
	})
	paintLivery(livery, liveryColors(nil))
	local tape = Kit.kerbTape(cash, L.TAPE_INSET, L.CASH_H, L.TAPE_BUILT)
	tape.Size = UDim2.fromOffset(L.COL_W - 2 * L.TAPE_INSET, tape.Size.Y.Offset)
	local coin = Kit.frame({
		Name = "Coin",
		Size = UDim2.fromOffset(30, 30),
		Position = UDim2.fromOffset(8, 12),
		Color = C.Cash,
		Radius = 15,
		Stroke = true,
		ZIndex = 3,
		Parent = cash,
	})
	Kit.bevel(coin, 3)
	Kit.text({
		Name = "Glyph",
		Text = "$",
		Font = Kit.Fonts.Title,
		TextSize = 20,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		Outline = true,
		ZIndex = 4,
		Parent = coin,
	})
	local amount = Kit.text({
		Name = "Amount",
		Text = "0",
		Font = Kit.Fonts.Number,
		TextSize = 24,
		Color = C.Cash,
		Position = UDim2.fromOffset(L.AMOUNT_X, (L.CASH_H - 26) // 2), -- centred until a passive rate shows (onRate)
		Size = UDim2.fromOffset(L.COL_W - L.AMOUNT_X - TEXT_RIGHT, 26),
		Outline = true,
		ZIndex = 3,
		Parent = cash,
	})
	amount.TextTruncate = Enum.TextTruncate.AtEnd
	local rate = Kit.text({
		Name = "Rate",
		Text = "",
		Font = Kit.Fonts.Number,
		TextSize = 14,
		Color = C.Text,
		Position = UDim2.fromOffset(L.AMOUNT_X + 1, RATE_Y),
		Size = UDim2.fromOffset(L.COL_W - (L.AMOUNT_X + 1) - TEXT_RIGHT, 16),
		ZIndex = 3,
		Parent = cash,
	})
	rate.TextTruncate = Enum.TextTruncate.AtEnd
	rate.Visible = false -- no passive income until an AI driver is hired

	local teamChip, teamText = chip(root, "Team", C.Blue)
	teamChip.Position = UDim2.fromOffset(L.CHIP_INSET, 0)
	local seasonChip, seasonText = chip(root, "Season", C.Gold)
	seasonChip.AnchorPoint = Vector2.new(1, 0)
	seasonChip.Position = UDim2.fromOffset(L.COL_W - L.CHIP_INSET, 0)

	local gain = Kit.text({
		Name = "Gain",
		Text = "",
		Font = Kit.Fonts.Number,
		TextSize = 20,
		Color = C.Cash,
		Position = UDim2.fromOffset(L.COL_W + 8, L.CHIP_TOP + 12),
		Size = UDim2.fromOffset(160, 24),
		Outline = true,
		ZIndex = 6,
		Parent = root,
	})
	gain.TextTransparency = 1

	-- 2X BOOST pill ---------------------------------------------------------------------------
	local boost = Kit.button({
		Name = "Boost",
		Text = "",
		Color = C.Yellow,
		Size = UDim2.fromOffset(L.COL_W, L.BOOST_H),
		Position = UDim2.fromOffset(0, L.CHIP_TOP + L.CASH_H + L.GAP),
		Radius = L.BOOST_H // 2,
		Border = 3,
		ZIndex = 2,
		OnClick = function()
			promptItem(BOOST_ITEM)
		end,
		Parent = root,
	})
	boost.Selectable = true
	boostTextW = boostWidth()
	local boostText = Kit.text({
		Name = "Label",
		Text = "2X BOOST",
		Font = Kit.Fonts.Title,
		TextSize = 18,
		Color = C.Text,
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(0, boostTextW, 1, 0),
		Outline = true,
		ZIndex = 3,
		Parent = boost,
	})
	local boostPill = Kit.robuxPill(boost, priceOf(BOOST_ITEM), {
		Name = "Price",
		Height = L.PILL_H,
		TextSize = 14,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -5, 0.5, 0),
		ZIndex = 3,
		Attention = "none",
	})

	-- Bonus chip (friend / Premium), right of the 2X BOOST pill; placed by placeBonus
	local bonusChip, bonusText = chip(root, "Bonus", C.Green)

	-- Side-menu grid (scrolls only when the screen is too short for it) ------------------------
	local grid = Instance.new("ScrollingFrame")
	grid.Name = "Grid"
	grid.BackgroundTransparency = 1
	grid.BorderSizePixel = 0
	grid.Position = UDim2.fromOffset(-L.PAD_L, HEAD_H)
	grid.Size = UDim2.fromOffset(L.COL_W, 0)
	grid.CanvasSize = UDim2.new()
	grid.ScrollingDirection = Enum.ScrollingDirection.Y
	grid.ScrollBarThickness = 0
	grid.ScrollBarImageColor3 = C.White
	grid.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	grid.Selectable = false
	grid.ZIndex = 2
	grid.Parent = root

	-- MORE hint under a grid that scrolls (2026-12-18, the owner: on a short phone screen only the
	-- first row shows and nothing said the rest scrolls). A tap scrolls one row; hidden at the end.
	local more = Instance.new("TextButton")
	more.Name = "More"
	more.AutoButtonColor = true
	more.BackgroundColor3 = C.Carbon
	more.BorderSizePixel = 0
	more.Text = ""
	more.Size = UDim2.fromOffset(even(fredokaWidth(MORE_TEXT, MORE_TEXT_SIZE) + 2 * L.CHIP_PAD), L.MORE_H)
	more.ZIndex = 5
	more.Visible = false
	Kit.corner(more, 8)
	Kit.stroke(more, C.Outline, 2, 0)
	Kit.text({
		Name = "Text",
		Text = MORE_TEXT,
		Font = Kit.Fonts.Title,
		TextSize = MORE_TEXT_SIZE,
		Color = Kit.inkOn(C.Carbon, MORE_TEXT_SIZE),
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 6,
		Parent = more,
	})
	more.Parent = root
	more.Activated:Connect(function()
		-- one row of buttons and their caption tags per tap, landing on a whole row
		local maxY = math.max(0, scrollMax)
		local row = math.floor(grid.CanvasPosition.Y / scrollStep + 0.5)
		local target = math.min(maxY, (row + 1) * scrollStep)
		TweenService:Create(grid, SLIDE, { CanvasPosition = Vector2.new(0, target) }):Play()
	end)
	grid:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		moreVisible()
	end)

	gui.Parent = player:WaitForChild("PlayerGui")

	return {
		gui = gui,
		root = root,
		scale = scale,
		cash = cash,
		amount = amount,
		rate = rate,
		gain = gain,
		teamChip = teamChip,
		teamText = teamText,
		seasonChip = seasonChip,
		seasonText = seasonText,
		boost = boost,
		boostText = boostText,
		boostPill = boostPill,
		bonusChip = bonusChip,
		bonusText = bonusText,
		grid = grid,
		more = more,
		livery = livery,
		tape = tape,
	}
end

local function ensureUi(): Ui
	local u = ui
	if u then
		return u
	end
	local nu = build()
	ui = nu
	fitHead(nu)
	fitBoost(nu)
	-- a font that finishes loading after the build changes the label's bounds: measure again
	nu.boostText:GetPropertyChangedSignal("TextBounds"):Connect(function()
		local w = boostWidth()
		if w ~= boostTextW then
			boostTextW = w
			nu.boostText.Size = UDim2.new(0, w, 1, 0)
			fitBoost(nu)
		end
	end)
	return nu
end

------------------------------------------------------------------------------------------------
-- Layout

-- Top of the free area (gui px): just under the Roblox top bar.
local phone = false -- Kit.isPhone at the last layout: smaller scale, tighter edges

local function edgeX(): number
	return if phone then L.PHONE_EDGE else L.EDGE_X
end

local function topLimit(u: Ui): number
	local ok, inset = pcall(function(): any
		return (GuiService :: any).TopbarInset
	end)
	local barBottom = 0
	if ok and typeof(inset) == "Rect" and inset.Height > 0 then
		-- TopbarInset is in screen px; AbsolutePosition starts below the core GUI inset
		local guiInset = GuiService:GetGuiInset()
		barBottom = inset.Max.Y - guiInset.Y - u.gui.AbsolutePosition.Y
	end
	local gap = if phone then L.PHONE_EDGE else L.TOP_GAP
	return math.max(gap, math.floor(barBottom + gap))
end

-- Top of DriveInput's touch steering (gui px) while it is on screen.
local function steeringTop(u: Ui): number?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local dt = pg and pg:FindFirstChild("DriveTouch")
	if not dt or not dt:IsA("ScreenGui") or not dt.Enabled then
		return nil
	end
	local rootFrame = dt:FindFirstChild("Root")
	local left = rootFrame and rootFrame:FindFirstChild("Left")
	if left and left:IsA("GuiObject") and left.AbsoluteSize.Y > 4 then
		return math.floor(left.AbsolutePosition.Y - u.gui.AbsolutePosition.Y)
	end
	return math.floor(u.gui.AbsoluteSize.Y * 0.6)
end

-- The whole column (cash, 2X BOOST, the side menu with its Robux offers and FIND NEXT) slides out
-- for a racer from the grid to the flag (UI/RaceCalm; owner, 2026-12-03: "Theres too much going
-- on on the screen during races"), and while RaceHud's timing tower is up in that corner. It was
-- only the tower until then, so the grid and the start lights had the full menu beside them.
-- QUIT RACE, the flag and the leaderboards, the race car going, a respawn: RaceCalm says so and the
-- column slides back (a quitter's or a disqualified driver's too, though the tower stays up). Someone else's race leaves your cash and menu where they are.
local function towerUp(): boolean
	if RaceCalm.view() then
		return true
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local hud = pg and pg:FindFirstChild("RaceHud")
	if hud and hud:IsA("ScreenGui") then
		local tower = hud:FindFirstChild("TimingTower")
		if tower and tower:IsA("GuiObject") then
			-- the tower stays up for a driver who quit or was disqualified (they are still in the
			-- standings as out), but they are off the entry list and home: their column comes back
			return hud.Enabled and tower.Visible and player:GetAttribute("RaceEntered") ~= nil
		end
	end
	local s = workspace:GetAttribute("RaceState")
	local id = workspace:GetAttribute("RaceId")
	return (s == Races.States.Racing or s == Races.States.Finishing)
		and Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished"))
end

-- A side button on show now: wanted, and not a Robux offer folded away for a race.
local function listed(e: Entry): boolean
	return e.visible and not (quiet and e.pill ~= nil)
end

-- The head above the button grid: the cash panel and its chips, and the 2X BOOST pill unless a
-- race has folded it away.
local function headH(): number
	return if quiet then HEAD_H - L.GAP - L.BOOST_H else HEAD_H
end

-- Whether a race screen is up for you: entered in the current race (from the car picker to the
-- flag and the walk-on at the leaderboards: Races.held), or RaceHud's car picker or results card
-- on screen.
local function raceScreen(): boolean
	local id = workspace:GetAttribute("RaceId")
	if Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished")) then
		return true
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local hud = pg and pg:FindFirstChild("RaceHud")
	if not (hud and hud:IsA("ScreenGui") and hud.Enabled) then
		return false
	end
	for _, path in { { "ResultsHolder", "Results" }, { "PickerHolder", "CarPicker" } } do
		local holder = hud:FindFirstChild(path[1])
		local card = holder and holder:FindFirstChild(path[2])
		if card and card:IsA("GuiObject") and card.Visible then
			return true
		end
	end
	return false
end

local function visibleEntries(): { Entry }
	local list: { Entry } = {}
	for _, e in entries do
		if listed(e) then
			table.insert(list, e)
		end
	end
	table.sort(list, function(a: Entry, b: Entry): boolean
		if a.order ~= b.order then
			return a.order < b.order
		end
		return a.seq < b.seq
	end)
	return list
end

-- Row tops (grid px) for `list` laid out in `cols` columns, and the grid's content height. A
-- row with a Robux offer in it is taller, so its price pills, under the captions, clear the next row.
local function rowTops(list: { Entry }, cols: number): ({ number }, number)
	local tops: { number } = {}
	local n = #list
	if n == 0 then
		return tops, 0
	end
	local function rowHasPill(r: number): boolean
		for c = 1, cols do
			local e = list[r * cols + c]
			if e and e.pill then
				return true
			end
		end
		return false
	end
	local rows = math.ceil(n / cols)
	local y = L.PAD_T
	for r = 0, rows - 1 do
		if r > 0 then
			y += L.BTN + TAG_HANG + L.ROW_GAP + (if rowHasPill(r - 1) then PILL_BELOW else 0)
		end
		tops[r + 1] = y
	end
	return tops, y + L.BTN + TAG_HANG + (if rowHasPill(rows - 1) then PILL_BELOW else 0) + L.PAD_B
end

-- Widest thing a button carries: itself, its caption tag or its price pill.
local function footprint(e: Entry): number
	local w = L.BTN
	local lbl = e.ib.label
	local tag = lbl and lbl.Parent
	if tag and tag:IsA("GuiObject") and tag ~= e.ib.button then
		w = math.max(w, tag.Size.X.Offset)
	end
	local pill = e.pill
	if pill then
		w = math.max(w, pill.root.Size.X.Offset)
	end
	return w
end

-- Column pitch: wide enough that neighbouring caption tags and price pills never touch.
local function columnPitch(list: { Entry }, cols: number): number
	local pitch = L.MIN_PITCH
	for i = 1, #list - 1 do
		if i % cols ~= 0 then -- entries i and i + 1 share a row
			pitch = math.max(pitch, math.ceil((footprint(list[i]) + footprint(list[i + 1])) / 2) + L.PAIR_GAP)
		end
	end
	return pitch
end

local function moveRoot(u: Ui, target: UDim2, animated: boolean)
	local t = rootTween
	if t then
		rootTween = nil
		t:Cancel()
	end
	if animated then
		local nt = TweenService:Create(u.root, SLIDE, { Position = target })
		rootTween = nt
		nt:Play()
	else
		u.root.Position = target
	end
end

local function layout(animated: boolean)
	local u = ui
	if not u then
		return
	end
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return
	end
	local cam0 = workspace.CurrentCamera
	phone = Kit.isPhone(if cam0 then cam0.ViewportSize else size)
	local HEAD = headH()
	u.boost.Visible = not quiet
	placeBonus(u)
	u.grid.Position = UDim2.fromOffset(-L.PAD_L, HEAD)
	local list = visibleEntries()
	local n = #list
	local top = topLimit(u)
	local bottom = size.Y - L.BOTTOM_GAP
	local steer = steeringTop(u)
	if steer then
		bottom = math.min(bottom, steer - L.STEER_GAP)
	elseif UserInputService.TouchEnabled then
		-- on foot the bottom-left is the move thumbstick: the menu scrolls rather than cover it
		bottom = math.min(bottom, math.floor(size.Y * (1 - L.THUMB_RESERVE)))
	end
	local cam = workspace.CurrentCamera
	local s = Kit.cornerScale(if cam then cam.ViewportSize else size)
	local avail = math.max(HEAD * s, bottom - top)
	-- two columns; three where the screen is too short; then the grid scrolls
	local cols = 2
	local tops: { number } = {}
	local gridH = 0
	for c = 2, L.MAX_COLS do
		cols = c
		tops, gridH = rowTops(list, c)
		if (HEAD + gridH) * s <= avail then
			break
		end
	end
	local pitch = columnPitch(list, cols)
	local viewH = gridH
	if (HEAD + gridH) * s > avail then
		local firstRow = L.PAD_T + L.BTN + TAG_HANG + L.PAD_B
		viewH = math.max(math.min(gridH, firstRow), math.floor(avail / s) - HEAD - L.MORE_GAP - L.MORE_H)
		-- whole rows only: a sliver of the next row under the last one looked broken (Studio review
		-- 2026-12-18, Galaxy A16)
		local function rowsBottom(r: number): number
			return (if tops[r + 1] then tops[r + 1] - L.ROW_GAP else gridH - L.PAD_B) + L.PAD_B
		end
		local fit = 1
		for r = 2, #tops do
			if rowsBottom(r) <= viewH then
				fit = r
			end
		end
		viewH = math.min(viewH, rowsBottom(fit))
	end
	local scrolls = viewH < gridH

	for i, e in list do
		local c = (i - 1) % cols
		local r = (i - 1) // cols
		e.ib.button.Position = UDim2.fromOffset(L.PAD_L + L.BTN_X + c * pitch, tops[r + 1])
		e.ib.button.Visible = true
	end
	for _, e in entries do
		if not listed(e) then
			e.ib.button.Visible = false
		end
	end
	local gw = L.PAD_L + L.BTN_X + L.BTN + (cols - 1) * pitch + L.PAD_R
	u.grid.Visible = n > 0
	u.grid.Size = UDim2.fromOffset(gw, viewH)
	u.grid.CanvasSize = UDim2.fromOffset(0, gridH)
	u.grid.ScrollingEnabled = scrolls
	u.grid.ScrollBarThickness = if scrolls then 4 else 0
	scrollMax = if scrolls then (gridH - viewH) * s else 0
	scrollStep = (L.BTN + TAG_HANG + L.ROW_GAP) * s
	-- MORE goes under the menu when that still clears the thumbstick, else beside the visible row
	-- (Studio review 2026-12-18: on a Galaxy A16 under the first row it sat on the thumbstick ring)
	local under = (HEAD + viewH + L.MORE_GAP + L.MORE_H) * s <= avail
	local besideX = gw - L.PAD_L + L.MORE_GAP
	if under then
		u.more.Position = UDim2.fromOffset(L.BTN_X, HEAD + viewH + L.MORE_GAP)
	else
		u.more.Position = UDim2.fromOffset(besideX, HEAD + L.PAD_T + (L.BTN - L.MORE_H) // 2)
	end
	moreVisible()

	local w = math.max(cashW, gw - L.PAD_L)
	if scrolls and not under then
		w = math.max(w, besideX + u.more.Size.X.Offset)
	end
	local h = HEAD + viewH + (if scrolls and under then L.MORE_GAP + L.MORE_H else 0)
	u.root.Size = UDim2.fromOffset(w, h)
	u.scale.Scale = s
	-- hugs the corner: straight under the Roblox top bar
	local x = if hidden or not shown then -math.ceil(w * s) - 24 else edgeX()
	moveRoot(u, UDim2.fromOffset(x, top), animated and shown)
end

-- Cheap check from the tick loop: relayout when something the layout reads has changed.
local function layoutSignature(u: Ui): string
	local size = u.gui.AbsoluteSize
	local steer = steeringTop(u)
	return ("%d|%d|%s|%s|%d|%s"):format(size.X, size.Y, tostring(hidden), tostring(steer), topLimit(u), tostring(quiet))
end

local function relayout(animated: boolean)
	local u = ui
	if u then
		lastSig = layoutSignature(u)
	end
	layout(animated)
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
		u.amount.Text = cashText(target)
		return
	end
	local label = u.amount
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
	local y0 = L.CHIP_TOP + 12
	g.Position = UDim2.fromOffset(cashW + 8, y0)
	g.TextTransparency = 0
	local function run(inst: Instance, info: TweenInfo, props: { [string]: any })
		local t = TweenService:Create(inst, info, props)
		table.insert(gainTweens, t)
		t:Play()
	end
	run(g, GAIN_RISE, { Position = UDim2.fromOffset(cashW + 8, y0 - 14) })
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
	u.amount.TextColor3 = if v > prev then C.White else SPEND_RED
	TweenService:Create(u.amount, TINT, { TextColor3 = C.Cash }):Play()
	if v > prev and shown and not hidden then
		flashGain(v - prev)
	end
end


local function onRate()
	local u = ui
	if not u then
		return
	end
	local r = State.get("passiveRate")
	local rate = if type(r) == "number" and r == r and r < math.huge then math.max(0, math.floor(r + 0.5)) else 0
	local on = rate > 0
	u.rate.Visible = on
	u.rate.Text = if on then Format.perSecond(rate) else ""
	local was = cashW
	fitHead(u) -- "+$1.25M a second" can need more room than COL_W leaves it
	if cashW ~= was then
		layout(false)
	end
	u.amount.Position = UDim2.fromOffset(L.AMOUNT_X, if on then AMOUNT_Y_RATE else AMOUNT_Y_ALONE)
end

local function refreshBoost()
	local u = ui
	if not u then
		return
	end
	local left = boostEnds - os.clock()
	local on = left > 0.5
	if on ~= boostOn then
		boostOn = on
		local fill = if on then C.Green else C.Yellow
		u.boost:SetAttribute("BaseColor", fill)
		u.boost.BackgroundColor3 = fill
		if on then
			local press = u.boost:FindFirstChild("Press")
			if press and press:IsA("UIScale") then
				press.Scale = 0.8
				TweenService:Create(press, POP, { Scale = 1 }):Play()
			end
		end
	end
	local text = if on then "2X  " .. clockText(left) else "2X BOOST"
	if text ~= lastBoostText then
		lastBoostText = text
		u.boostText.Text = text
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
	season = n
	local u = ui
	if u then
		u.seasonChip.Visible = season > 1
		if season > 1 then
			setChipText(u.seasonChip, u.seasonText, "SEASON " .. tostring(season))
		end
		fitHead(u)
		layout(false)
	end
end

-- The friend bonus and the Premium perk the server has turned on for you (Services/Social).
local function refreshBonus()
	local text = SocialConfig.chipText(
		player:GetAttribute("FriendBonus") == true,
		player:GetAttribute("PremiumBonus") == true,
		Economy.FRIEND_MULT,
		Economy.PREMIUM_MULT
	)
	bonusLabel = text
	local u = ui
	if not u then
		return
	end
	if text then
		setChipText(u.bonusChip, u.bonusText, text)
	end
	placeBonus(u)
end

local refreshOffers: () -> ()

------------------------------------------------------------------------------------------------
-- Team accent

local function applyTeam(id: string?)
	local team = if id then Teams.ById[id] else nil
	if not team or id == teamId then
		return
	end
	teamId = id
	local primary = Color3.fromHex(team.primary)
	Kit.accent = primary
	local u = ui
	if u then
		local fill = vivid(primary)
		u.teamChip.BackgroundColor3 = fill
		u.teamText.TextColor3 = Kit.inkOn(fill, CHIP_TEXT)
		setChipText(u.teamChip, u.teamText, "TEAM " .. string.upper(team.name))
		u.teamChip.Visible = true
		paintLivery(u.livery, liveryColors(team))
		fitHead(u)
		layout(false)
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

local function newEntry(key: string, label: string, color: Color3, icon: string?, callback: () -> (), order: number, price: (number | string)?, attention: Kit.AttentionKind?): Entry
	local u = ensureUi()
	local entry: Entry
	local ib = Kit.iconButton({
		Name = "Btn_" .. key,
		Label = label,
		LabelTag = true,
		LabelSize = 14,
		BadgeSize = 20,
		Color = color,
		Size = L.BTN,
		ZIndex = 3,
		Draw = function(holder: Frame)
			paintIcon(holder, icon, key)
		end,
		OnClick = function()
			local cb = entry and entry.callback
			if cb then
				task.spawn(cb)
			end
		end,
		Attention = attention,
	})
	ib.button.Selectable = true
	local pill: Kit.RobuxPill? = nil
	if price ~= nil then
		pill = Kit.robuxPill(ib.button, price, {
			Name = "Price",
			Height = L.PILL_H,
			TextSize = 14,
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.new(0.5, 0, 0, PILL_TOP),
			ZIndex = ib.button.ZIndex + 4,
			Attention = "none",
		})
	end
	seqCounter += 1
	entry = {
		key = key,
		callback = callback,
		order = order,
		seq = seqCounter,
		ib = ib,
		pill = pill,
		visible = true,
		active = false,
	}
	table.insert(entries, entry)
	byKey[key] = entry
	ib.button.Parent = u.grid
	return entry
end

function TopBar.registerButton(name: string, icon: string?, callback: () -> ()): TextButton
	assert(type(name) == "string" and #name > 0, "TopBar.registerButton: name must be a non-empty string")
	assert(type(callback) == "function", "TopBar.registerButton: callback must be a function")
	ensureUi()
	local key = string.upper(name)
	local existing = byKey[key]
	if existing then
		existing.callback = callback
		paintIcon(existing.ib.holder, icon, key)
		relayout(false)
		return existing.ib.button
	end
	-- no pulsing or shine on the Robux buttons (2026-11-19, the owner: too in your face)
	local e = newEntry(key, key, NAV_COLOR[key] or C.Blue, icon, callback, ORDER[key] or (20 + #entries), nil, nil)
	relayout(true)
	return e.ib.button
end

-- A Robux offer: caption below the button, price pill under the caption. Re-registering updates it.
function TopBar.registerOffer(name: string, spec: OfferSpec, callback: () -> ()): TextButton
	assert(type(name) == "string" and #name > 0, "TopBar.registerOffer: name must be a non-empty string")
	assert(type(callback) == "function", "TopBar.registerOffer: callback must be a function")
	ensureUi()
	local key = string.upper(name)
	local existing = byKey[key]
	if existing then
		existing.callback = callback
		paintIcon(existing.ib.holder, spec.icon, key)
		local lbl = existing.ib.label
		if lbl and spec.label then
			lbl.Text = spec.label
		end
		local pill = existing.pill
		if pill and spec.price ~= nil then
			pill.setPrice(spec.price)
		end
		existing.visible = true
		relayout(false)
		return existing.ib.button
	end
	local e = newEntry(key, spec.label or key, spec.color or C.Pink, spec.icon, callback, spec.order or ORDER[key] or (20 + #entries), spec.price or "...", spec.attention)
	relayout(true)
	return e.ib.button
end

function TopBar.setBadge(name: string, value: (boolean | number | string)?)
	local e = byKey[string.upper(name)]
	if not e then
		return
	end
	if value == true then
		e.ib.setBadge("!")
	elseif type(value) == "number" then
		e.ib.setBadge(if value > 0 then math.floor(value) else nil)
	elseif type(value) == "string" then
		e.ib.setBadge(value)
	else
		e.ib.setBadge(nil)
	end
end

function TopBar.setActive(name: string, on: boolean)
	local e = byKey[string.upper(name)]
	if not e then
		return
	end
	e.active = on
	local edge = e.ib.button:FindFirstChild("Edge")
	if edge and edge:IsA("UIStroke") then
		edge.Color = if on then C.White else C.Outline
	end
end

function TopBar.setVisible(name: string, on: boolean)
	local e = byKey[string.upper(name)]
	if not e or e.visible == on then
		return
	end
	e.visible = on
	relayout(true)
end

function TopBar.setLabel(name: string, text: string)
	local e = byKey[string.upper(name)]
	local lbl = e and e.ib.label
	if lbl and lbl.Text ~= text then
		lbl.Text = text
	end
end

function TopBar.setPrice(name: string, price: (number | string)?)
	local e = byKey[string.upper(name)]
	local pill = e and e.pill
	if pill then
		pill.setPrice(price)
	end
end

function TopBar.cashPanel(): GuiObject?
	local u = ui
	if not u or not shown or hidden or not u.root.Visible then
		return nil
	end
	return u.cash
end

-- The side menu's right edge in absolute screen px (cash panel and buttons), nil while it is hidden: the
-- HQ tablet and the shop sit right of it rather than slicing through the buttons.
function TopBar.menuRight(): number?
	local u = ui
	if not u or not shown or hidden or not u.root.Visible then
		return nil
	end
	local w = u.root.Size.X.Offset * u.scale.Scale
	return math.ceil(u.gui.AbsolutePosition.X + edgeX() + w) -- its resting place, even mid-slide
end

function TopBar.button(name: string): GuiObject?
	local u = ui
	local e = byKey[string.upper(name)]
	if not u or not e or not shown or hidden or not u.root.Visible or not u.grid.Visible or not listed(e) then
		return nil
	end
	return e.ib.button
end

------------------------------------------------------------------------------------------------
-- Built-in Robux offers (prices from the shop's live lookup; hidden once the pass is owned)

refreshOffers = function()
	local u = ui
	if not u then
		return
	end
	local changed = false
	for _, b in BUILTIN_OFFERS do
		local e = byKey[b.name]
		if e then
			local want = not ownsPass(b.item)
			if e.visible ~= want then
				e.visible = want
				changed = true
			end
			local pill = e.pill
			if pill then
				pill.setPrice(priceOf(b.item))
			end
		end
	end
	u.boostPill.setPrice(priceOf(BOOST_ITEM))
	fitBoost(u)
	if changed then
		relayout(true)
	end
end

local function buildOffers()
	for _, b in BUILTIN_OFFERS do
		local item = b.item
		TopBar.registerOffer(b.name, {
			icon = b.icon,
			color = b.color,
			label = b.name,
			price = priceOf(item),
		}, function()
			promptItem(item)
		end)
	end
	refreshOffers()
end

local function hookShopPrices()
	local api = shop()
	if not api then
		return
	end
	local signal = api.PricesChanged
	if typeof(signal) == "RBXScriptSignal" then
		signal:Connect(refreshOffers)
	end
	refreshOffers()
end

------------------------------------------------------------------------------------------------
-- Show / init

local function show()
	local u = ui
	if not u or shown then
		return
	end
	shown = true
	hidden = towerUp()
	-- start just off the left edge, then slide in
	relayout(false)
	local target = u.root.Position
	u.root.Position = UDim2.fromOffset(-math.ceil(u.root.Size.X.Offset * u.scale.Scale) - 24, target.Y.Offset)
	u.root.Visible = true
	moveRoot(u, target, true)
end

local function tick()
	local u = ui
	if not u then
		return
	end
	if boostOn or boostEnds > os.clock() then
		refreshBoost()
	end
	if not shown then
		return
	end
	local wantHidden = towerUp()
	if wantHidden ~= hidden then
		hidden = wantHidden
	end
	quiet = raceScreen()
	local sig = layoutSignature(u)
	if sig ~= lastSig then
		relayout(true)
	end
end

function TopBar.init()
	if started then
		return
	end
	started = true
	local u = ensureUi()
	buildOffers()
	relayout(false)

	State.Changed:Connect(function(key: string)
		if key == "cash" then
			onCash()
		elseif key == "passiveRate" then
			onRate()
		elseif key == "boostSeconds" then
			onBoost()
		elseif key == "rebirths" then
			onRebirths()
		elseif key == "passes" then
			refreshOffers()
		end
	end)

	u.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		relayout(false)
	end)
	pcall(function()
		GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
			relayout(false)
		end)
	end)

	task.spawn(watchPlots)
	player:GetAttributeChangedSignal("FriendBonus"):Connect(refreshBonus)
	player:GetAttributeChangedSignal("PremiumBonus"):Connect(refreshBonus)
	refreshBonus()
	task.spawn(function()
		State.ready()
		onCash()
		onRate()
		onBoost()
		onRebirths()
		refreshOffers()
		show()
		-- the shop is required after us: pick up its live prices once it is there
		task.wait(1)
		hookShopPrices()
	end)
	task.spawn(function()
		while true do
			task.wait(TICK)
			tick()
		end
	end)
end

return TopBar
