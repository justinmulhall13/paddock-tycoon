--!strict
-- HQ tablet: the main tycoon window, in the house F1-broadcast style (Kit).
--
--   UPGRADES  every upgrade that can be bought now (Progress.nextItems) as cards grouped by
--             category, each with its price, effect and a BUY button that shows affordability.
--             Next-tier items sit greyed in the same groups with the reason they are locked
--             (Progress.available), next season's content is teased at the end, and a summary
--             shows plot completion, the lap-cash bonus and estimated income.
--   GARAGE    the whole vehicle ladder (Vehicles.List): owned / locked state, top speed, class,
--             lap-cash multiplier, DRIVE (SpawnVehicle) and GP PRACTICE (Practice), plus the
--             driving settings: assists (SetAssists) and gearbox (player attribute Gearbox).
--   TEAM      owner door (SetDoor), AI drivers (plot attributes), the Team Vault (CollectVault),
--             lap records on the plot track and Grand Prix stats.
--   SEASON    the New Season: requirements, fee, next multiplier and a confirm dialog that
--             spells out what resets.
--
-- Open with the TopBar "HQ" button or B. Close with Escape, gamepad B, the close button or a tap
-- outside the panel. It never opens while driving or racing (a Notify toast says why), and closes
-- itself if either starts, so the tachometer (bottom right) and the timing tower (left) are never
-- covered. Like Shop and Rewards it takes the LocalPlayer attribute "OpenPanel" ("Tablet") while
-- open and closes when another panel takes it.
--
-- Public API: Tablet.init(), Tablet.open(tab: string?) ("Upgrades" | "Garage" | "Team" |
-- "Season"), Tablet.close(), Tablet.toggle(), Tablet.isOpen(): boolean
--
-- Performance: the shell is built once in init(). The two card lists are virtualised: only the
-- cards in view (plus one row either side) are bound, drawn from a pool that grows to the
-- largest visible count and is recycled on scroll. Nothing runs per frame. State changes are
-- coalesced into one deferred refresh, and a closed tablet only keeps the HQ button's badge
-- (upgrades you can afford, or a dot when a New Season is ready) current.
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")

local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Economy = require(Shared.Config.Economy)
local Vehicles = require(Shared.Config.Vehicles)
local Tracks = require(Shared.Config.Tracks)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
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
	HEADER_H = 72,
	BADGE = 52,
	TITLE_W = 220,
	CASH_W = 150,
	TAB_MIN = 104,
	TAB_MAX = 156,
	SHORT_H = 360, -- content heights below this (phones in landscape) get the compact layouts
	SCROLL_ROOM = 10, -- keeps cards clear of the scroll bar
	SECTION_H = 48,
	UP_CARD_W = 236,
	UP_CARD_H = 186,
	CAR_CARD_W = 300,
	CAR_CARD_H = 258,
	CHIPS_MIN_HEIGHT = 420, -- category jump chips only when the content area is this tall
	SHADE_ALPHA = 0.5,
	REPLY_TIMEOUT = 10,
	STATUS_HOLD = 2.8,
	VAULT_REACH = 22, -- studs; the server accepts CollectVault within 24 of the pad
	FINAL_REBIRTH = Catalog.MAX_GATED_REBIRTH + 6, -- Purchases.newSeason stops here
}

local P = { -- palette on top of Kit.Colors
	CARD = Color3.fromRGB(30, 32, 43),
	CARD_LOCKED = Color3.fromRGB(22, 23, 31),
	INNER = Color3.fromRGB(19, 20, 28),
	DIM = Color3.fromRGB(112, 116, 134),
	BODY_TEXT = Color3.fromRGB(214, 216, 228),
	BUY_COLOR = Color3.fromRGB(30, 170, 84),
	DRIVE_COLOR = Color3.fromRGB(222, 30, 40),
	GHOST = Color3.fromRGB(52, 55, 70),
	SEG_BG = Color3.fromRGB(12, 13, 18),
	GOLD_INK = Color3.fromRGB(30, 24, 6),
	RESET_RED = Color3.fromRGB(255, 104, 104),
	EXCLUSIVE = Color3.fromRGB(190, 120, 255),
}

local TI = {
	OPEN_INFO = TweenInfo.new(0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	CLOSE_INFO = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
	PAGE_INFO = TweenInfo.new(0.26, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	QUICK = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
	SCROLL_INFO = TweenInfo.new(0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	PULSE_INFO = TweenInfo.new(0.7, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
}

local PANEL_NAME = "Tablet" -- shared LocalPlayer attribute "OpenPanel": one panel open at a time

local TABS = { "Upgrades", "Garage", "Team", "Season" }
local TAB_LABEL: { [string]: string } = { Upgrades = "UPGRADES", Garage = "GARAGE", Team = "TEAM", Season = "SEASON" }

local ASSIST_TEXT: { [string]: string } = {
	Full = "Traction control, ABS, stability and steering help. The gearbox is always automatic.",
	Standard = "Traction control and ABS. Pick an automatic or manual gearbox.",
	Pro = "No driver aids at all. Every bit of grip is up to you.",
}
local DOOR_TEXT: { [string]: string } = {
	Locked = "Only you can walk through the laser door.",
	Friends = "You and your Roblox friends can come in.",
	Open = "Anyone on the server can walk into your paddock.",
}

-- Preallocated UDim2s for repainted cards (no UDim2 churn while repainting).
local U = {
	-- garage buttons
	BTN_LEFT = UDim2.new(0.5, -16, 0, TOUCH),
	BTN_RIGHT_POS = UDim2.new(0.5, 4, 1, -(TOUCH + 12)),
	BTN_LEFT_POS = UDim2.new(0, 12, 1, -(TOUCH + 12)),
	BTN_FULL = UDim2.new(1, -24, 0, TOUCH),
	-- upgrade-card note line: beside the BUY button, or two wrapped lines across a locked card
	NOTE_POS = UDim2.new(0, 16, 1, -40),
	NOTE_SIZE = UDim2.new(1, -170, 0, 18),
	NOTE_LOCKED_POS = UDim2.new(0, 16, 1, -42),
	NOTE_LOCKED_SIZE = UDim2.new(1, -32, 0, 32),
	-- AI drivers hint: beside the HIRE button, or the full card width once both seats are filled
	AI_HINT = UDim2.new(1, -190, 0, 40),
	AI_HINT_WIDE = UDim2.new(1, -40, 0, 40),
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

local function enteredRace(): boolean
	local id = workspace:GetAttribute("RaceId")
	local mine = player:GetAttribute("RaceEntered")
	return id ~= nil and mine ~= nil and mine == id
end

local function raceLive(): boolean
	local s = raceState()
	return s == Races.States.Grid or s == Races.States.Lights or s == Races.States.Racing or s == Races.States.Finishing
end

local function practiceOpen(): boolean
	local s = raceState()
	return s == Races.States.Idle or s == Races.States.Open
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

local function inkOn(c: Color3): Color3
	local l = 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
	return if l > 0.5 then C.Carbon else C.Text
end

local function escapeRich(s: string): string
	return (string.gsub(string.gsub(string.gsub(s, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

------------------------------------------------------------------------------------------------
-- Categories and effect lines

type Category = { key: string, title: string, color: Color3 }

local CAT: { [string]: Category } = {
	Vehicles = { key = "Vehicles", title = "VEHICLES", color = Color3.fromRGB(70, 150, 255) },
	Circuits = { key = "Circuits", title = "CIRCUITS", color = Color3.fromRGB(240, 64, 64) },
	Trackside = { key = "Trackside", title = "TRACKSIDE", color = Color3.fromRGB(255, 144, 52) },
	Fans = { key = "Fans", title = "FANS", color = Color3.fromRGB(255, 205, 40) },
	Sponsors = { key = "Sponsors", title = "SPONSORS", color = Color3.fromRGB(92, 235, 120) },
	Drivers = { key = "Drivers", title = "AI DRIVERS", color = Color3.fromRGB(180, 104, 255) },
	Facility = { key = "Facility", title = "FACILITY", color = Color3.fromRGB(44, 204, 192) },
	Kit = { key = "Kit", title = "CREW & KIT", color = Color3.fromRGB(205, 208, 224) },
	NextSeason = { key = "NextSeason", title = "NEXT SEASON", color = C.Gold },
}
local CAT_ORDER: { Category } = {
	CAT.Vehicles,
	CAT.Circuits,
	CAT.Trackside,
	CAT.Fans,
	CAT.Sponsors,
	CAT.Drivers,
	CAT.Facility,
	CAT.Kit,
	CAT.NextSeason,
}

local CLASS_COLOR: { [string]: Color3 } = {
	Bicycle = Color3.fromRGB(92, 235, 120),
	Kart = Color3.fromRGB(255, 205, 40),
	Formula = Color3.fromRGB(70, 150, 255),
	GP = Color3.fromRGB(240, 64, 64),
	Hyper = P.EXCLUSIVE,
	Aero = Color3.fromRGB(44, 204, 192),
}

local function categoryOf(it: Catalog.Item): Category
	local e = it.effects
	if e.vehicle then
		return CAT.Vehicles
	elseif e.aiDrivers then
		return CAT.Drivers
	elseif e.trackTier then
		return CAT.Circuits
	elseif e.fans then
		return CAT.Fans
	elseif e.sponsors then
		return CAT.Sponsors
	elseif it.branch == "Facility" then
		return CAT.Facility
	elseif it.branch == "Track" then
		return CAT.Trackside
	end
	return CAT.Kit
end

local function effectLine(it: Catalog.Item): string
	local e = it.effects
	if e.vehicle then
		local v = Vehicles.ById[e.vehicle]
		if v then
			return ("%d km/h · Lap cash %s"):format(kmh(v.vmax), Format.multiplier(v.lapMult))
		end
	end
	if e.trackTier then
		local t = Tracks.byTier(e.trackTier)
		if t then
			return ("New layout · %s base lap cash"):format(Format.cash(t.lapBase))
		end
	end
	if e.aiDrivers then
		return "Laps for the Team Vault"
	end
	if e.walkSpeed then
		return ("+%d%% running speed"):format(math.floor((e.walkSpeed / Progress.BASE_WALK - 1) * 100 + 0.5))
	end
	local bonus = (e.fans or 0) + (e.sponsors or 0) + (e.prestige or 0)
	if e.facilityStage and bonus > 0 then
		return ("HQ expansion · +%d%% lap cash"):format(bonus)
	elseif e.facilityStage then
		return "HQ expansion"
	elseif bonus > 0 then
		return ("+%d%% lap cash"):format(bonus)
	end
	return ""
end

------------------------------------------------------------------------------------------------
-- UI primitives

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
		Parent = parent,
	})
	t.TextTruncate = Enum.TextTruncate.AtEnd
	return t
end

-- Long text shrinks (down to minSize) instead of being cut off. The label's box height caps it too.
local function shrinkToFit(label: TextLabel, maxSize: number, minSize: number)
	label.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = maxSize
	limit.MinTextSize = minSize
	limit.Parent = label
end

local function button(parent: Instance, name: string, text: string, color: Color3, onClick: () -> (), ink: Color3?): TextButton
	return Kit.button({
		Name = name,
		Text = text,
		Color = color,
		TextColor = ink,
		TextSize = 18,
		Font = Kit.Fonts.Black,
		Size = UDim2.fromOffset(140, TOUCH),
		Radius = 10,
		OnClick = onClick,
		Parent = parent,
	})
end

-- Writes only what changed. Disabled buttons stay clickable so they can explain themselves.
local function setButton(b: TextButton, enabled: boolean, text: string, color: Color3, ink: Color3?)
	if b.Text ~= text then
		b.Text = text
	end
	local bg = if enabled then color else C.Disabled
	if b.BackgroundColor3 ~= bg then
		b.BackgroundColor3 = bg
	end
	local fg = if enabled then (ink or C.Text) else C.Text
	if b.TextColor3 ~= fg then
		b.TextColor3 = fg
	end
	local tt = if enabled then 0 else 0.4
	if b.TextTransparency ~= tt then
		b.TextTransparency = tt
	end
end

local teamStripes: { Frame } = {} -- recoloured when the team changes

local function card(parent: Instance, name: string, accent: Color3?): Frame
	local f = Kit.panel({
		Name = name,
		Color = P.CARD,
		Transparency = 0,
		Radius = 12,
		Size = UDim2.fromOffset(200, 100),
		Accent = accent or teamColor(),
		Parent = parent,
	})
	if not accent then
		local stripe = f:FindFirstChild("AccentStripe")
		if stripe and stripe:IsA("Frame") then
			table.insert(teamStripes, stripe :: Frame)
		end
	end
	return f
end

local function cardTitle(parent: Instance, text: string): TextLabel
	return txt(parent, "Title", text, Kit.Fonts.BlackItalic, 20, C.Text, UDim2.fromOffset(20, 12), UDim2.new(1, -40, 0, 26))
end

local function smallCaps(parent: Instance, name: string, text: string, pos: UDim2, dim: UDim2, color: Color3?, xAlign: Enum.TextXAlignment?): TextLabel
	return txt(parent, name, text, Kit.Fonts.Bold, 12, color or C.SubText, pos, dim, xAlign)
end

local function meter(parent: Instance, name: string, pos: UDim2, dim: UDim2, color: Color3): (Frame, Frame)
	local track = Kit.frame({ Name = name, Color = P.INNER, Radius = 3, Position = pos, Size = dim, Parent = parent })
	local fill = Kit.frame({ Name = "Fill", Color = color, Radius = 3, Size = UDim2.fromScale(0, 1), ZIndex = 2, Parent = track })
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
	local root = Kit.frame({ Name = name, Color = P.SEG_BG, Radius = 10, Size = UDim2.fromOffset(300, TOUCH), Parent = parent })
	Kit.stroke(root, Color3.new(1, 1, 1), 1, 0.9)
	local knob = Kit.frame({
		Name = "Knob",
		Color = C.Text,
		Radius = 8,
		Size = UDim2.fromOffset(92, TOUCH - 8),
		Position = UDim2.fromOffset(4, 4),
		ZIndex = 2,
		Parent = root,
	})
	Kit.gradient(knob, Color3.new(1, 1, 1), Color3.fromRGB(205, 208, 218), 90)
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
		b.FontFace = Kit.Fonts.Black
		b.TextSize = 16
		b.TextColor3 = C.SubText
		b.ZIndex = 3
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
		b.TextColor3 = if i == index then C.Carbon elseif s.locked[v] then C.Disabled else C.SubText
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
	topRule: Frame,
	content: Frame,
	pages: { [string]: Frame },
	status: Frame,
	statusText: TextLabel,
	statusLimit: UISizeConstraint,
	statusDot: Frame,
}

type HeaderUi = {
	root: Frame,
	stripes: Frame,
	badge: Frame,
	code: TextLabel,
	title: TextLabel,
	subtitle: TextLabel,
	tabs: Frame,
	tabButtons: { [string]: TextButton },
	tabBadges: { [string]: TextLabel },
	underline: Frame,
	cashBlock: Frame,
	cash: TextLabel,
	income: TextLabel,
	close: TextButton,
	rule: Frame,
}

local sh: ShellUi = nil :: any
local hd: HeaderUi = nil :: any
local built = false
local isOpen = false
local currentTab = "Upgrades"
local tabWidth = L.TAB_MIN
local panelW, panelH = L.MAX_W, L.MAX_H
local contentW, contentH = 600, 400
local laidOut = false
local closeTablet: () -> () -- forward: Tablet.close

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
		sh.status.Position = UDim2.new(0.5, 0, 1, 16)
		statusTween = Kit.tween(sh.status, TI.QUICK, { Position = UDim2.new(0.5, 0, 1, -14) })
		task.delay(L.STATUS_HOLD, function()
			if statusToken ~= token then
				return
			end
			local t = Kit.tween(sh.status, TI.CLOSE_INFO, { Position = UDim2.new(0.5, 0, 1, 60) })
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

-- Opens the Robux shop on its passes tab; true when the shop actually opened.
local function openShop(): boolean
	local api = sibling("Shop")
	if not api or type(api.open) ~= "function" then
		return false
	end
	local okOpen = pcall(api.open, "Passes")
	local okState, state = pcall(function(): any
		return api.isOpen()
	end)
	local opened = okOpen and okState and state == true
	if opened then
		closeTablet() -- the shop also takes OpenPanel, which closes the tablet anyway
	end
	return opened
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
	scrollTween: Tween?,
}

local gridSetData: (Grid, { any }, { Section }) -> ()
local gridResize: (Grid, number, number, number) -> ()
local gridEach: (Grid, (any) -> ()) -> ()
local gridScrollToSection: (Grid, string) -> boolean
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
		local bar = Kit.frame({ Name = "Bar", Size = UDim2.fromOffset(4, 22), Radius = 2, LayoutOrder = 1, Parent = row })
		local title = Kit.text({
			Name = "Title",
			Font = Kit.Fonts.BlackItalic,
			TextSize = 20,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			LayoutOrder = 2,
			Parent = row,
		})
		local sub = Kit.text({
			Name = "Sub",
			Font = Kit.Fonts.SemiBold,
			TextSize = 15,
			Color = C.SubText,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			LayoutOrder = 3,
			Parent = row,
		})
		Kit.frame({
			Name = "Rule",
			Color = C.Line,
			Transparency = 0.55,
			Radius = 0,
			Size = UDim2.new(1, 0, 0, 1),
			Position = UDim2.new(0, 0, 1, -6),
			Parent = root,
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

	function gridScrollToSection(g: Grid, key: string): boolean
		for s, sec in g.sections do
			if sec.key == key then
				local maxY = math.max(0, g.total - g.viewH)
				local target = Vector2.new(0, math.clamp(g.headerY[s] - 4, 0, maxY))
				if g.scrollTween then
					g.scrollTween:Cancel()
				end
				g.scrollTween = Kit.tween(g.scroller, TI.SCROLL_INFO, { CanvasPosition = target })
				return true
			end
		end
		return false
	end

	function newScroller(parent: Instance, name: string): ScrollingFrame
		local sc = Instance.new("ScrollingFrame")
		sc.Name = name
		sc.BackgroundTransparency = 1
		sc.BorderSizePixel = 0
		sc.Size = UDim2.fromScale(1, 1)
		sc.CanvasSize = UDim2.new()
		sc.ScrollBarThickness = 4
		sc.ScrollBarImageColor3 = C.Line
		sc.ScrollingDirection = Enum.ScrollingDirection.Y
		sc.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		sc.Selectable = false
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
			scrollTween = nil,
		}
		sc:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			gridUpdate(g)
		end)
		return g
	end
end

------------------------------------------------------------------------------------------------
-- UPGRADES

type UpgradeEntry = { it: Catalog.Item, cat: Category, effect: string, locked: boolean, nextSeason: boolean, reason: string }

type UpgradeCard = {
	root: Frame,
	ver: number,
	entry: UpgradeEntry?,
	stripe: Frame?,
	cat: TextLabel,
	tag: TextLabel,
	name: TextLabel,
	effect: TextLabel,
	desc: TextLabel,
	price: TextLabel,
	note: TextLabel,
	meter: Frame,
	fill: Frame,
	button: TextButton,
}

type SummaryUi = {
	root: Frame,
	pct: TextLabel,
	count: TextLabel,
	bar: Frame,
	fill: Frame,
	branches: TextLabel,
	stats: Frame,
	bonus: TextLabel,
	income: TextLabel,
	season: TextLabel,
	chips: ScrollingFrame,
	chipButtons: { [string]: TextButton },
}

type UpgradesUi = {
	page: Frame,
	grid: Grid,
	summary: SummaryUi,
	empty: Frame,
	emptyText: TextLabel,
	goSeason: TextButton,
	doneShown: boolean, -- the "plot complete" card sits above the cards (layout depends on it)
}

local up: UpgradesUi = nil :: any
local upComplete = false -- every upgrade of the current season is owned
local upW, upH = 0, 0 -- last layout size, for a relayout when the complete card appears
local upItems: { UpgradeEntry } = {}
local upSections: { Section } = {}
local upAvailable: { UpgradeEntry } = {} -- buyable now (ignoring cash), for the tab badge
local buying: { [string]: boolean } = {}
local completion = { done = 0, total = 0, track = 0, trackTotal = 0, facility = 0, facilityTotal = 0, team = 0, teamTotal = 0 }
local repaintAfford: () -> () -- forward: refreshes every affordability readout
local selectTab: (string, boolean) -> () -- forward

local paintUpgrade: (UpgradeCard) -> ()
local buyItem: (string) -> ()
local addSection: ({ any }, { Section }, string, string, Color3, { any }, string) -> ()
local rebuildUpgrades: () -> ()
local refreshSummary: () -> ()
local buildUpgrades: (Frame) -> UpgradesUi
local layoutUpgrades: (number, number) -> ()
do
	local DONE_H = 120

	local ENTRIES: { [string]: UpgradeEntry } = {}
	for _, it in Catalog.Items do
		ENTRIES[it.id] = { it = it, cat = categoryOf(it), effect = effectLine(it), locked = false, nextSeason = false, reason = "" }
	end

	local bucketOpen: { [string]: { UpgradeEntry } } = {}
	local bucketLocked: { [string]: { UpgradeEntry } } = {}
	for _, cat in CAT_ORDER do
		bucketOpen[cat.key] = {}
		bucketLocked[cat.key] = {}
	end

	local function byPrice(a: UpgradeEntry, b: UpgradeEntry): boolean
		if a.it.price == b.it.price then
			return a.it.order < b.it.order
		end
		return a.it.price < b.it.price
	end

	function paintUpgrade(c: UpgradeCard)
		local e = c.entry
		if not e then
			return
		end
		if e.locked then
			c.button.Visible = false
			c.meter.Visible = false
			if c.note.Text ~= e.reason then
				c.note.Text = e.reason
			end
			c.note.TextColor3 = if e.nextSeason then C.Gold else C.SubText
			c.price.TextColor3 = P.DIM
			return
		end
		local price = e.it.price
		local money = cashNow()
		local afford = money >= price
		local busy = buying[e.it.id] == true
		c.button.Visible = true
		setButton(c.button, afford and not busy, if busy then "..." else "BUY", P.BUY_COLOR)
		c.price.TextColor3 = C.Text
		local note = if afford then "Ready to buy" else "Need " .. Format.cash(price - money)
		if c.note.Text ~= note then
			c.note.Text = note
		end
		c.note.TextColor3 = if afford then C.Cash else C.SubText
		c.meter.Visible = not afford
		if not afford then
			setFill(c.fill, money / price)
		end
	end

	local function bindUpgrade(c: UpgradeCard, e: UpgradeEntry)
		c.entry = e
		local it = e.it
		local locked = e.locked
		if c.stripe then
			c.stripe.BackgroundColor3 = if locked then C.Disabled else e.cat.color
		end
		c.root.BackgroundColor3 = if locked then P.CARD_LOCKED else P.CARD
		c.cat.Text = e.cat.title
		c.cat.TextColor3 = if locked then P.DIM else e.cat.color
		c.tag.Visible = locked
		c.tag.Text = if e.nextSeason then "SEASON " .. (it.rebirth + 1) else "LOCKED"
		c.tag.TextColor3 = if e.nextSeason then C.Gold else C.SubText
		c.name.Text = it.name
		c.name.TextColor3 = if locked then C.SubText else C.Text
		c.effect.Text = e.effect
		c.effect.TextColor3 = if locked then P.DIM else P.BODY_TEXT
		c.desc.Text = it.desc
		c.desc.TextColor3 = if locked then P.DIM else C.SubText
		c.price.Text = Format.cash(it.price)
		-- a locked card has no BUY button, so its reason gets the full width and two lines
		c.note.Position = if locked then U.NOTE_LOCKED_POS else U.NOTE_POS
		c.note.Size = if locked then U.NOTE_LOCKED_SIZE else U.NOTE_SIZE
		c.note.TextWrapped = locked
		c.note.TextYAlignment = if locked then Enum.TextYAlignment.Top else Enum.TextYAlignment.Center
		paintUpgrade(c)
	end


	function buyItem(itemId: string)
		local e = ENTRIES[itemId]
		if not e or buying[itemId] then
			return
		end
		local ok, why = Progress.available(ownedSet(), rebirthCount(), itemId)
		if not ok then
			flash(why or "You can't buy that yet", "Info")
			return
		end
		local money = cashNow()
		if money < e.it.price then
			flash(("Need %s more for the %s"):format(Format.cash(e.it.price - money), e.it.name), "Bad")
			return
		end
		buying[itemId] = true
		repaintAfford()
		request("Buy", function(bought: boolean, msg: string?)
			buying[itemId] = nil
			if bought then
				flash("Bought: " .. e.it.name, "Good")
			else
				flash(msg or "That purchase didn't go through", "Bad")
			end
			repaintAfford()
		end, itemId)
	end

	local function onUpgradePressed(c: UpgradeCard)
		local e = c.entry
		if e and not e.locked then
			buyItem(e.it.id)
		end
	end

	local function makeUpgradeCard(g: Grid): UpgradeCard
		local root = card(g.scroller, "Upgrade", C.Disabled)
		root.Size = UDim2.fromOffset(g.cellW, g.cellH)
		root.Visible = false
		local stripe = root:FindFirstChild("AccentStripe")
		local ref: { card: UpgradeCard? } = { card = nil }
		local buy = button(root, "Buy", "BUY", P.BUY_COLOR, function()
			local c = ref.card
			if c then
				onUpgradePressed(c)
			end
		end)
		buy.AnchorPoint = Vector2.new(1, 1)
		buy.Position = UDim2.new(1, -12, 1, -12)
		buy.Size = UDim2.fromOffset(132, TOUCH)
		local track, fill = meter(root, "Meter", UDim2.new(0, 16, 1, -18), UDim2.new(1, -176, 0, 4), C.Cash)
		local tag = txt(root, "Tag", "LOCKED", Kit.Fonts.Black, 12, C.SubText, UDim2.new(1, -14, 0, 10), UDim2.fromOffset(110, 18), Enum.TextXAlignment.Right)
		tag.AnchorPoint = Vector2.new(1, 0)
		local desc = txt(root, "Desc", "", Kit.Fonts.Regular, 14, C.SubText, UDim2.fromOffset(16, 78), UDim2.new(1, -32, 0, 36))
		desc.TextWrapped = true
		desc.TextYAlignment = Enum.TextYAlignment.Top
		local c: UpgradeCard = {
			root = root,
			ver = -1,
			entry = nil,
			stripe = if stripe and stripe:IsA("Frame") then stripe :: Frame else nil,
			cat = smallCaps(root, "Category", "", UDim2.fromOffset(16, 10), UDim2.new(1, -140, 0, 18)),
			tag = tag,
			name = txt(root, "Name", "", Kit.Fonts.Bold, 20, C.Text, UDim2.fromOffset(16, 28), UDim2.new(1, -32, 0, 26)),
			effect = txt(root, "Effect", "", Kit.Fonts.SemiBold, 15, P.BODY_TEXT, UDim2.fromOffset(16, 55), UDim2.new(1, -32, 0, 20)),
			desc = desc,
			price = txt(root, "Price", "", Kit.Fonts.Number, 24, C.Text, UDim2.new(0, 16, 1, -70), UDim2.new(1, -170, 0, 30)),
			note = txt(root, "Note", "", Kit.Fonts.SemiBold, 13, C.SubText, U.NOTE_POS, U.NOTE_SIZE),
			meter = track,
			fill = fill,
			button = buy,
		}
		shrinkToFit(c.name, 20, 14)
		shrinkToFit(c.effect, 15, 12)
		shrinkToFit(c.price, 24, 18)
		shrinkToFit(c.note, 13, 11)
		shrinkToFit(c.desc, 14, 11) -- the longest descriptions take three lines on the narrowest cards
		ref.card = c
		return c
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

	function rebuildUpgrades()
		local owned = ownedSet()
		local rb = rebirthCount()
		for _, cat in CAT_ORDER do
			table.clear(bucketOpen[cat.key])
			table.clear(bucketLocked[cat.key])
		end
		table.clear(upAvailable)
		for _, it in Progress.nextItems(owned, rb) do
			local e = ENTRIES[it.id]
			if e then
				e.locked = false
				e.nextSeason = false
				e.reason = ""
				table.insert(bucketOpen[e.cat.key], e)
				table.insert(upAvailable, e)
			end
		end
		upComplete = Progress.isComplete(owned, rb)
		local c = completion
		c.done, c.total, c.track, c.trackTotal, c.facility, c.facilityTotal, c.team, c.teamTotal = 0, 0, 0, 0, 0, 0, 0, 0
		for _, it in Catalog.Items do
			local have = owned[it.id] ~= nil and owned[it.id] ~= false
			if it.rebirth <= rb then
				c.total += 1
				c.done += if have then 1 else 0
				if it.branch == "Track" then
					c.trackTotal += 1
					c.track += if have then 1 else 0
				elseif it.branch == "Facility" then
					c.facilityTotal += 1
					c.facility += if have then 1 else 0
				else
					c.teamTotal += 1
					c.team += if have then 1 else 0
				end
			end
			if not have then
				local ok, why = Progress.available(owned, rb, it.id)
				if not ok then
					local e = ENTRIES[it.id]
					if it.rebirth > rb then
						if it.rebirth == rb + 1 then
							e.locked = true
							e.nextSeason = true -- a teaser card: shown under NEXT SEASON with the gold tag
							e.reason = why or ("Unlocks in Season %d"):format(it.rebirth + 1)
							table.insert(bucketLocked.NextSeason, e)
						end
					else
						-- next tier: every missing requirement can itself be bought right now
						local near = true
						for _, req in it.requires do
							if not owned[req] and not Progress.available(owned, rb, req) then
								near = false
								break
							end
						end
						if near then
							e.locked = true
							e.nextSeason = false
							e.reason = why or "Locked"
							table.insert(bucketLocked[e.cat.key], e)
						end
					end
				end
			end
		end
		table.clear(upItems)
		table.clear(upSections)
		for _, cat in CAT_ORDER do
			local open, locked = bucketOpen[cat.key], bucketLocked[cat.key]
			table.sort(locked, byPrice)
			local n = #open + #locked
			if n > 0 then
				local sub: string
				if cat.key == "NextSeason" then
					sub = ("Unlocks in Season %d"):format(rb + 2)
				elseif #open > 0 and #locked > 0 then
					sub = ("%d to buy · %d locked"):format(#open, #locked)
				elseif #open > 0 then
					sub = ("%d to buy"):format(#open)
				else
					sub = ("%d locked"):format(#locked)
				end
				table.insert(upSections, { key = cat.key, title = cat.title, sub = sub, color = cat.color, first = #upItems + 1, count = n })
				for _, e in open do
					table.insert(upItems, e)
				end
				for _, e in locked do
					table.insert(upItems, e)
				end
			end
		end
	end

	function refreshSummary()
		local s = up.summary
		local c = completion
		local frac = if c.total > 0 then c.done / c.total else 0
		s.pct.Text = Format.percent(frac)
		s.count.Text = ("%d of %d upgrades this season"):format(c.done, c.total)
		setFill(s.fill, frac)
		s.branches.Text = ("TRACK %d/%d    FACILITY %d/%d    TEAM %d/%d"):format(c.track, c.trackTotal, c.facility, c.facilityTotal, c.team, c.teamTotal)
		s.bonus.Text = "+" .. Format.short(num(derivedNow().bonusPct)) .. "%"
		s.income.Text = Format.cash(num(State.data.incomeRate)) .. "/s"
		local rb = rebirthCount()
		s.season.Text = Format.multiplier(Economy.rebirthMult(rb, Catalog.REBIRTH_MULT_STEP))
		for key, chip in s.chipButtons do
			chip.Visible = #bucketOpen[key] + #bucketLocked[key] > 0
		end
		local final = rb >= L.FINAL_REBIRTH
		if upComplete then
			up.emptyText.Text = if final
				then "Plot complete. Every upgrade is yours, and this is the final season."
				else ("Plot complete! Start Season %d for %s lap cash."):format(rb + 2, Format.multiplier(Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP)))
		else
			up.emptyText.Text = "Nothing to buy right now. Keep lapping to unlock more."
		end
		up.goSeason.Visible = upComplete and not final
	end


	local function buildSummary(top: Frame): SummaryUi
		local root = card(top, "Summary")
		root.Size = UDim2.new(1, 0, 0, 112)
		smallCaps(root, "Caption", "PLOT COMPLETION", UDim2.fromOffset(20, 12), UDim2.fromOffset(200, 16))
		local pct = txt(root, "Percent", "0%", Kit.Fonts.Number, 34, C.Text, UDim2.fromOffset(20, 28), UDim2.fromOffset(96, 40))
		local count = txt(root, "Count", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(118, 40), UDim2.new(1, -140, 0, 20))
		shrinkToFit(count, 15, 12)
		local bar, fill = meter(root, "Bar", UDim2.fromOffset(20, 72), UDim2.new(1, -40, 0, 8), teamColor())
		local branches = smallCaps(root, "Branches", "", UDim2.fromOffset(20, 86), UDim2.new(1, -40, 0, 16))
		local stats = Instance.new("Frame")
		stats.Name = "Stats"
		stats.BackgroundTransparency = 1
		stats.AnchorPoint = Vector2.new(1, 0)
		stats.Position = UDim2.new(1, -20, 0, 10)
		stats.Size = UDim2.fromOffset(390, 60)
		stats.Parent = root
		-- three equal columns of the stats strip (390 wide on big panels, narrower on phones)
		local function stat(i: number, caption: string, color: Color3): TextLabel
			local x = UDim.new((i - 1) / 3, 0)
			shrinkToFit(smallCaps(stats, caption, caption, UDim2.new(x, UDim.new(0, 2)), UDim2.new(1 / 3, -6, 0, 16), nil, Enum.TextXAlignment.Right), 12, 10)
			local value = txt(stats, caption .. "Value", "", Kit.Fonts.Number, 26, color, UDim2.new(x, UDim.new(0, 20)), UDim2.new(1 / 3, -6, 0, 34), Enum.TextXAlignment.Right)
			shrinkToFit(value, 26, 16)
			return value
		end
		local bonus = stat(1, "LAP CASH BONUS", C.Text)
		local income = stat(2, "EST. INCOME", C.Cash)
		local season = stat(3, "SEASON BOOST", C.Gold)

		local chips = Instance.new("ScrollingFrame")
		chips.Name = "Chips"
		chips.BackgroundTransparency = 1
		chips.BorderSizePixel = 0
		chips.Position = UDim2.fromOffset(0, 124)
		chips.Size = UDim2.new(1, 0, 0, TOUCH)
		chips.ScrollingDirection = Enum.ScrollingDirection.X
		chips.AutomaticCanvasSize = Enum.AutomaticSize.X
		chips.CanvasSize = UDim2.new()
		chips.ScrollBarThickness = 0
		chips.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		chips.Selectable = false
		chips.Parent = top
		Kit.list(chips, 8, true).VerticalAlignment = Enum.VerticalAlignment.Center
		local chipButtons: { [string]: TextButton } = {}
		for i, cat in CAT_ORDER do
			local chip = button(chips, cat.key, cat.title, P.GHOST, function()
				local key = cat.key
				gridScrollToSection(up.grid, key)
			end, cat.color)
			chip.TextSize = 15
			chip.Size = UDim2.fromOffset(0, TOUCH)
			chip.AutomaticSize = Enum.AutomaticSize.X
			chip.LayoutOrder = i
			Kit.padding(chip, 18, 0)
			chipButtons[cat.key] = chip
		end
		return {
			root = root,
			pct = pct,
			count = count,
			bar = bar,
			fill = fill,
			branches = branches,
			stats = stats,
			bonus = bonus,
			income = income,
			season = season,
			chips = chips,
			chipButtons = chipButtons,
		}
	end

	function buildUpgrades(content: Frame): UpgradesUi
		local page = Instance.new("Frame")
		page.Name = "Upgrades"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Parent = content
		local grid = newGrid(page, L.UP_CARD_W, L.UP_CARD_H, makeUpgradeCard, bindUpgrade :: any)
		local summary = buildSummary(grid.top)
		local empty = card(grid.top, "AllDone", C.Gold)
		empty.Size = UDim2.new(1, 0, 0, DONE_H)
		local emptyText = txt(empty, "Text", "", Kit.Fonts.SemiBold, 17, C.Text, UDim2.fromOffset(20, 14), UDim2.new(1, -40, 0, 30))
		emptyText.TextWrapped = true -- two smaller lines on phones
		shrinkToFit(emptyText, 17, 12)
		local go = button(empty, "GoSeason", "GO TO SEASON", C.Gold, function()
			selectTab("Season", true)
		end, P.GOLD_INK)
		go.Position = UDim2.fromOffset(20, 50)
		go.Size = UDim2.fromOffset(200, TOUCH)
		empty.Visible = false
		return { page = page, grid = grid, summary = summary, empty = empty, emptyText = emptyText, goSeason = go, doneShown = false }
	end

	function layoutUpgrades(w: number, h: number)
		upW, upH = w, h
		local s = up.summary
		local short = h < L.SHORT_H
		local showChips = h >= L.CHIPS_MIN_HEIGHT
		local wideStats = w >= 760 and not short
		-- short screens keep only the completion bar: the cash and income are in the header
		local summaryH = if short then 82 elseif wideStats then 112 else 172
		s.root.Size = UDim2.new(1, 0, 0, summaryH)
		s.stats.Visible = not short
		s.branches.Visible = not short
		s.stats.AnchorPoint = if wideStats then Vector2.new(1, 0) else Vector2.new(0, 0)
		s.stats.Position = if wideStats then UDim2.new(1, -20, 0, 10) else UDim2.fromOffset(20, 108)
		s.count.Size = if wideStats then UDim2.new(1, -548, 0, 20) else UDim2.new(1, -140, 0, 20)
		local barW = if wideStats then -430 else -40
		s.bar.Position = UDim2.fromOffset(20, if short then 66 else 72)
		s.bar.Size = UDim2.new(1, barW, 0, if short then 6 else 8)
		s.branches.Size = UDim2.new(1, barW, 0, 16)
		s.stats.Size = UDim2.fromOffset(if wideStats then 390 else math.min(390, w - 40), 60)
		local topH = summaryH
		s.chips.Visible = showChips
		if showChips then
			s.chips.Position = UDim2.fromOffset(0, topH + GAP)
			topH += GAP + TOUCH
		end
		up.empty.Visible = up.doneShown
		if up.doneShown then
			up.empty.Position = UDim2.fromOffset(0, topH + GAP)
			topH += GAP + DONE_H
		end
		up.grid.minTotal = topH + GAP + 140
		gridResize(up.grid, w, h, topH)
	end
end

------------------------------------------------------------------------------------------------
-- GARAGE

type GarageEntry = {
	v: Vehicles.Vehicle,
	owned: boolean,
	trackOk: boolean,
	buyable: boolean,
	itemId: string?,
	price: number,
	reason: string,
	status: string,
	statusColor: Color3,
	lap: string,
}

type GarageCard = {
	root: Frame,
	ver: number,
	entry: GarageEntry?,
	stripe: Frame?,
	class: TextLabel,
	order: TextLabel,
	name: TextLabel,
	blurb: TextLabel,
	speed: TextLabel,
	classValue: TextLabel,
	lap: TextLabel,
	speedFill: Frame,
	status: TextLabel,
	primary: TextButton,
	secondary: TextButton,
}

type SettingsUi = {
	root: Frame,
	assistsCaption: TextLabel,
	gearboxCaption: TextLabel,
	assists: Segmented,
	gearbox: Segmented,
	desc: TextLabel,
}

type GarageUi = { page: Frame, grid: Grid, settings: SettingsUi }

local gar: GarageUi = nil :: any
local garItems: { GarageEntry } = {}
local garSections: { Section } = {}
local assistsPending = false
local gearboxDirty = false

local paintGarage: (GarageCard) -> ()
local rebuildGarage: () -> ()
local refreshSettings: (boolean) -> ()
local saveGearbox: (number) -> ()
local buildGarage: (Frame) -> GarageUi
local layoutGarage: (number, number) -> ()
do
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
				buyable = false,
				itemId = if v.pass then nil else Catalog.vehicleItemId(v.id),
				price = 0,
				reason = "",
				status = "",
				statusColor = C.SubText,
				lap = Format.multiplier(v.lapMult),
			})
		end
	end

	local busyVehicle: string? = nil
	local busyAction: string? = nil
	local assistsShown = "Standard"
	local gearboxShown = "Auto"

	function paintGarage(c: GarageCard)
		local e = c.entry
		if not e then
			return
		end
		local p, s = c.primary, c.secondary
		local mine = busyVehicle == e.v.id
		if e.owned then
			p.Size = U.BTN_LEFT
			p.Position = U.BTN_LEFT_POS
			s.Visible = true
			setButton(p, e.trackOk and busyVehicle == nil, if mine and busyAction == "drive" then "..." else "DRIVE", P.DRIVE_COLOR)
			local open = practiceOpen()
			local label = if mine and busyAction == "practice" then "..." elseif open then "GP PRACTICE" else "RACE LIVE"
			setButton(s, open and busyVehicle == nil, label, P.GHOST)
		else
			p.Size = U.BTN_FULL
			p.Position = U.BTN_LEFT_POS
			s.Visible = false
			if e.buyable and e.itemId then
				local busy = buying[e.itemId] == true
				setButton(p, cashNow() >= e.price and not busy, if busy then "..." else "BUY " .. Format.cash(e.price), P.BUY_COLOR)
			elseif e.v.pass then
				setButton(p, true, "IN THE SHOP", P.GHOST, P.EXCLUSIVE)
			else
				setButton(p, false, "LOCKED", P.GHOST)
			end
		end
	end

	local function bindGarage(c: GarageCard, e: GarageEntry)
		c.entry = e
		local v = e.v
		local color = CLASS_COLOR[v.class] or C.SubText
		local dim = not e.owned and not e.buyable
		if c.stripe then
			c.stripe.BackgroundColor3 = if dim then C.Disabled else color
		end
		c.root.BackgroundColor3 = if dim then P.CARD_LOCKED else P.CARD
		c.class.Text = string.upper(v.class)
		c.class.TextColor3 = if dim then P.DIM else color
		c.order.Text = if v.pass then "R$" else string.format("%02d", v.order)
		c.name.Text = v.name
		c.name.TextColor3 = if dim then C.SubText else C.Text
		c.blurb.Text = v.blurb
		c.speed.Text = kmh(v.vmax) .. " km/h"
		c.classValue.Text = v.class
		c.lap.Text = e.lap
		c.speedFill.BackgroundColor3 = if dim then C.Disabled else color
		setFill(c.speedFill, v.vmax / MAX_VMAX)
		c.status.Text = e.status
		c.status.TextColor3 = e.statusColor
		paintGarage(c)
	end

	local function vehicleAction(e: GarageEntry, action: string)
		if busyVehicle then
			return
		end
		busyVehicle, busyAction = e.v.id, action
		repaintAfford()
		local remote = if action == "drive" then "SpawnVehicle" else "Practice"
		request(remote, function(ok: boolean, msg: string?)
			busyVehicle, busyAction = nil, nil
			if ok then
				closeTablet()
				if msg then
					notify(msg, "Good") -- e.g. "Practice: set your fastest lap"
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
			if not e.trackOk then
				flash(("The %s needs the %s on your plot"):format(e.v.name, trackName(e.v.minTrackTier)), "Info")
			elseif busyVehicle == nil then
				vehicleAction(e, "drive")
			end
		elseif e.buyable and e.itemId then
			buyItem(e.itemId)
		elseif e.v.pass then
			if not openShop() then
				flash(("The %s is a Robux exclusive. Find it in the Shop."):format(e.v.name), "Info")
			end
		else
			flash(e.reason, "Info")
		end
	end

	local function onGarageSecondary(c: GarageCard)
		local e = c.entry
		if not e or not e.owned or busyVehicle then
			return
		end
		if not practiceOpen() then
			flash("Practice reopens after the race", "Info")
			return
		end
		vehicleAction(e, "practice")
	end

	local function makeGarageCard(g: Grid): GarageCard
		local root = card(g.scroller, "Vehicle", C.Disabled)
		root.Size = UDim2.fromOffset(g.cellW, g.cellH)
		root.Visible = false
		local stripe = root:FindFirstChild("AccentStripe")
		local ref: { card: GarageCard? } = { card = nil }
		local primary = button(root, "Primary", "DRIVE", P.DRIVE_COLOR, function()
			local c = ref.card
			if c then
				onGaragePrimary(c)
			end
		end)
		primary.Position = U.BTN_LEFT_POS
		primary.Size = U.BTN_LEFT
		local secondary = button(root, "Secondary", "GP PRACTICE", P.GHOST, function()
			local c = ref.card
			if c then
				onGarageSecondary(c)
			end
		end)
		secondary.Position = U.BTN_RIGHT_POS
		secondary.Size = U.BTN_LEFT
		secondary.TextSize = 17
		local order = txt(root, "Order", "", Kit.Fonts.Number, 44, C.Text, UDim2.new(1, -14, 0, 0), UDim2.fromOffset(90, 48), Enum.TextXAlignment.Right)
		order.AnchorPoint = Vector2.new(1, 0)
		order.TextTransparency = 0.84
		local blurb = txt(root, "Blurb", "", Kit.Fonts.Regular, 14, C.SubText, UDim2.fromOffset(16, 60), UDim2.new(1, -32, 0, 36))
		blurb.TextWrapped = true
		blurb.TextYAlignment = Enum.TextYAlignment.Top
		local stats = Instance.new("Frame")
		stats.Name = "Stats"
		stats.BackgroundTransparency = 1
		stats.Position = UDim2.fromOffset(16, 100)
		stats.Size = UDim2.new(1, -32, 0, 44)
		stats.Parent = root
		local function stat(i: number, caption: string): TextLabel
			local x = UDim.new((i - 1) / 3, 0)
			smallCaps(stats, caption, caption, UDim2.new(x, UDim.new(0, 0)), UDim2.new(1 / 3, -6, 0, 14))
			return txt(stats, caption .. "Value", "", Kit.Fonts.NumberMedium, 19, C.Text, UDim2.new(x, UDim.new(0, 16)), UDim2.new(1 / 3, -6, 0, 26))
		end
		local speed = stat(1, "TOP SPEED")
		local classValue = stat(2, "CLASS")
		local lap = stat(3, "LAP CASH")
		local _, speedFill = meter(root, "SpeedBar", UDim2.fromOffset(16, 150), UDim2.new(1, -32, 0, 4), C.SubText)
		local c: GarageCard = {
			root = root,
			ver = -1,
			entry = nil,
			stripe = if stripe and stripe:IsA("Frame") then stripe :: Frame else nil,
			class = smallCaps(root, "Class", "", UDim2.fromOffset(16, 10), UDim2.new(1, -120, 0, 18)),
			order = order,
			name = txt(root, "Name", "", Kit.Fonts.Black, 24, C.Text, UDim2.fromOffset(16, 28), UDim2.new(1, -32, 0, 30)),
			blurb = blurb,
			speed = speed,
			classValue = classValue,
			lap = lap,
			speedFill = speedFill,
			status = txt(root, "Status", "", Kit.Fonts.Bold, 13, C.SubText, UDim2.fromOffset(16, 162), UDim2.new(1, -32, 0, 18)),
			primary = primary,
			secondary = secondary,
		}
		shrinkToFit(c.name, 24, 16)
		shrinkToFit(c.status, 13, 11)
		ref.card = c
		return c
	end

	function rebuildGarage()
		local owned = ownedSet()
		local passes = tbl(State.data.passes)
		local rb = rebirthCount()
		local d = derivedNow()
		local tier = trackTier()
		local best = str(d.bestVehicle)
		-- the grid car RaceService picks: the fastest owned ground vehicle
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
		local earned: { GarageEntry } = {}
		local exclusive: { GarageEntry } = {}
		for _, e in GARAGE do
			local v = e.v
			e.trackOk = v.minTrackTier <= tier or v.flying == true
			e.buyable = false
			e.reason = ""
			local item = if e.itemId then Catalog.ById[e.itemId] else nil
			e.price = if item then item.price else 0
			if v.lapMult == 0 then
				-- Robux cars earn like the owner's best earned car (the section header says so)
				e.lap = Format.multiplier(Progress.lapMult(v.id, d :: any))
			end
			if e.owned then
				local tags = "OWNED"
				if v.id == raceCar then
					tags ..= " · GRID CAR"
				end
				if v.id == best then
					tags ..= " · TOP EARNER"
				end
				if not e.trackOk then
					tags ..= " · NEEDS " .. string.upper(trackName(v.minTrackTier))
				end
				e.status, e.statusColor = tags, C.Green
			elseif v.pass then
				e.status, e.statusColor = "ROBUX EXCLUSIVE", P.EXCLUSIVE
			elseif e.itemId then
				local ok, why = Progress.available(owned, rb, e.itemId)
				if not ok and item and item.rebirth <= rb then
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
				e.buyable = ok
				e.reason = why or "Locked"
				if ok then
					e.status, e.statusColor = "FOR SALE", C.Cash
				else
					e.status, e.statusColor = string.upper(e.reason), C.SubText
				end
			end
			if v.pass then
				passCount += 1
				passOwned += if e.owned then 1 else 0
				table.insert(exclusive, e)
			else
				earnedCount += 1
				earnedOwned += if e.owned then 1 else 0
				table.insert(earned, e)
			end
		end
		addSection(garItems, garSections, "Ladder", "THE LADDER", teamColor(), earned, ("%d of %d owned"):format(earnedOwned, earnedCount))
		addSection(garItems, garSections, "Exclusives", "EXCLUSIVES", P.EXCLUSIVE, exclusive, ("%d of %d owned · earn like your best car"):format(passOwned, passCount))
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
		local hint = if UserInputService.KeyboardEnabled
			then "E / Q to shift"
			elseif UserInputService.GamepadEnabled then "RB / LB to shift"
			else "shift with the + and - buttons"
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
		local root = card(top, "Settings")
		root.Size = UDim2.new(1, 0, 0, 148)
		local assistsCaption = smallCaps(root, "AssistsCaption", "ASSISTS", UDim2.fromOffset(20, 12), UDim2.fromOffset(200, 16))
		local gearboxCaption = smallCaps(root, "GearboxCaption", "GEARBOX", UDim2.fromOffset(420, 12), UDim2.fromOffset(200, 16))
		local assists = segmented(root, "Assists", { "Full", "Standard", "Pro" }, { "FULL", "STANDARD", "PRO" }, pickAssists)
		local gearbox = segmented(root, "Gearbox", { "Auto", "Manual" }, { "AUTO", "MANUAL" }, pickGearbox)
		local desc = txt(root, "Desc", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(20, 100), UDim2.new(1, -40, 0, 36))
		desc.TextWrapped = true
		desc.TextYAlignment = Enum.TextYAlignment.Top
		shrinkToFit(desc, 15, 12) -- the Full description needs three lines on phones
		return { root = root, assistsCaption = assistsCaption, gearboxCaption = gearboxCaption, assists = assists, gearbox = gearbox, desc = desc }
	end

	function buildGarage(content: Frame): GarageUi
		local page = Instance.new("Frame")
		page.Name = "Garage"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local grid = newGrid(page, L.CAR_CARD_W, L.CAR_CARD_H, makeGarageCard, bindGarage :: any)
		return { page = page, grid = grid, settings = buildSettings(grid.top) }
	end

	function layoutGarage(w: number, h: number)
		local st = gar.settings
		local inner = w - 40
		local side = inner >= 600
		local assistsW = if side then math.min(372, math.floor(inner * 0.6) - 16) else inner
		local gearboxW = if side then math.min(240, inner - assistsW - 32) else math.min(inner, 320)
		segLayout(st.assists, assistsW)
		segLayout(st.gearbox, gearboxW)
		st.assists.root.Position = UDim2.fromOffset(20, 32)
		local gx = if side then 20 + assistsW + 32 else 20
		local gy = if side then 32 else 32 + TOUCH + 28
		st.gearboxCaption.Position = UDim2.fromOffset(gx, gy - 20)
		st.gearbox.root.Position = UDim2.fromOffset(gx, gy)
		-- short screens drop the assist description so the cars start higher up
		local showDesc = h >= L.SHORT_H
		local descY = gy + TOUCH + 10
		st.desc.Visible = showDesc
		st.desc.Position = UDim2.fromOffset(20, descY)
		local topH = if showDesc then descY + 46 else gy + TOUCH + 16
		st.root.Size = UDim2.new(1, 0, 0, topH)
		gar.grid.minTotal = topH + 200
		gridResize(gar.grid, w, h, topH)
	end
end

------------------------------------------------------------------------------------------------
-- TEAM

type AiRow = { root: Frame, label: TextLabel, car: TextLabel, time: TextLabel }
type RecordRow = { root: Frame, pos: TextLabel, car: TextLabel, time: TextLabel, gap: TextLabel }

type TeamUi = {
	page: Frame,
	scroller: ScrollingFrame,
	door: Frame,
	doorSeg: Segmented,
	doorDesc: TextLabel,
	vault: Frame,
	vaultAmount: TextLabel,
	vaultHint: TextLabel,
	vaultButton: TextButton,
	ai: Frame,
	aiCount: TextLabel,
	aiRows: { AiRow },
	aiHint: TextLabel,
	aiButton: TextButton,
	race: Frame,
	raceTiles: { TextLabel },
	raceTileFrames: { Frame },
	raceBest: TextLabel,
	raceBoost: TextLabel,
	records: Frame,
	recordsTrack: TextLabel,
	recordRows: { RecordRow },
	recordsEmpty: TextLabel,
}

local team: TeamUi = nil :: any
local plotModel: Model? = nil
local plotConn: RBXScriptConnection? = nil
local vaultPad: BasePart? = nil
local scrollToDrivers: () -> () -- forward

local findPlot: () -> Model?
local onVaultChanged: () -> ()
local buildTeam: (Frame) -> TeamUi
local layoutTeam: (number, number) -> ()
local refreshTeam: () -> ()
do
	local doorPending = false
	local MAX_RECORDS = 8
	local recordsNarrow = false -- a narrow records card drops " · YOUR PLOT" so the track clears the title
	local recordsTrackName = ""

	local function paintRecordsTrack()
		local text = if recordsTrackName == "" then "" elseif recordsNarrow then recordsTrackName else recordsTrackName .. " · YOUR PLOT"
		if team.recordsTrack.Text ~= text then
			team.recordsTrack.Text = text
		end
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

	-- true / false = in reach of the vault pad or not; nil = the pad isn't known on this client
	-- (not built or not streamed in yet), so the server has to decide.
	local function nearVault(): boolean?
		local m = plotModel
		if not m then
			return nil
		end
		local pad = vaultPad
		if not pad or not pad:IsDescendantOf(m) then
			local layers = m:FindFirstChild("Layers")
			local vault = layers and layers:FindFirstChild("Vault")
			local found = vault and vault:FindFirstChild("VaultPad", true)
			pad = if found and found:IsA("BasePart") then found :: BasePart else nil
			vaultPad = pad
		end
		if not pad then
			return nil
		end
		local char = player.Character
		local root = (char and char:FindFirstChild("HumanoidRootPart")) :: BasePart?
		if not root then
			return false
		end
		local d = root.Position - pad.Position
		return Vector2.new(d.X, d.Z).Magnitude <= L.VAULT_REACH
	end

	local function pickDoor(mode: string)
		local current = str(tbl(State.data.settings).door) or "Locked"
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

	-- CollectVault has no reply: success shows up as the vault patching to 0 (see onStateKey).
	local collectToken = 0
	local collectPending = false
	local collectAmount = 0
	local COLLECT_WAIT = 1.5
	local PAD_HINT = "Stand on the vault pad by your HQ to collect"

	local function collectVault()
		local amount = num(State.data.vault)
		if tbl(State.data.passes).AutoCollect == true then
			flash("Auto-Collect is on: winnings already go to your wallet", "Info")
			return
		elseif amount <= 0 then
			flash("The vault is empty. Your AI drivers fill it as they lap.", "Info")
			return
		elseif nearVault() == false then
			flash(PAD_HINT, "Info")
			return
		end
		collectToken += 1
		local token = collectToken
		collectPending, collectAmount = true, amount
		Net.event("CollectVault"):FireServer()
		flash("Collecting " .. Format.cash(amount), "Info")
		task.delay(COLLECT_WAIT, function()
			if collectToken == token and collectPending then
				collectPending = false
				flash(PAD_HINT, "Info") -- the server only pays out near the vault
			end
		end)
	end

	function onVaultChanged()
		if collectPending and num(State.data.vault) <= 0 then
			collectPending = false
			collectToken += 1
			flash("Collected " .. Format.cash(collectAmount), "Good")
		end
	end


	function buildTeam(content: Frame): TeamUi
		local page = Instance.new("Frame")
		page.Name = "Team"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local sc = newScroller(page, "Scroll")

		-- Door
		local door = card(sc, "Door")
		cardTitle(door, "OWNER DOOR")
		local doorSeg = segmented(door, "Mode", { "Locked", "Friends", "Open" }, { "LOCKED", "FRIENDS", "OPEN" }, pickDoor)
		doorSeg.root.Position = UDim2.fromOffset(20, 50)
		local doorDesc = txt(door, "Desc", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(20, 116), UDim2.new(1, -40, 0, 40))
		doorDesc.TextWrapped = true
		doorDesc.TextYAlignment = Enum.TextYAlignment.Top

		-- Vault
		local vault = card(sc, "Vault")
		cardTitle(vault, "TEAM VAULT")
		local vaultAmount = txt(vault, "Amount", "$0", Kit.Fonts.Number, 40, C.Cash, UDim2.fromOffset(20, 44), UDim2.new(1, -200, 0, 48))
		local vaultButton = button(vault, "Collect", "COLLECT", P.BUY_COLOR, collectVault)
		vaultButton.AnchorPoint = Vector2.new(1, 0)
		vaultButton.Position = UDim2.new(1, -20, 0, 42)
		vaultButton.Size = UDim2.fromOffset(150, TOUCH)
		local vaultHint = txt(vault, "Hint", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(20, 112), UDim2.new(1, -40, 0, 40))
		vaultHint.TextWrapped = true
		vaultHint.TextYAlignment = Enum.TextYAlignment.Top

		-- AI drivers
		local ai = card(sc, "Drivers")
		cardTitle(ai, "AI DRIVERS")
		local aiCount = txt(ai, "Count", "0 / 2", Kit.Fonts.Number, 22, C.Text, UDim2.new(1, -20, 0, 12), UDim2.fromOffset(100, 28), Enum.TextXAlignment.Right)
		aiCount.AnchorPoint = Vector2.new(1, 0)
		local aiRows: { AiRow } = {}
		for i = 1, 2 do
			local row = Kit.frame({ Name = "Driver" .. i, Color = P.INNER, Radius = 8, Position = UDim2.fromOffset(20, 48 + (i - 1) * 52), Size = UDim2.new(1, -40, 0, 44), Parent = ai })
			aiRows[i] = {
				root = row,
				label = smallCaps(row, "Label", "DRIVER " .. i, UDim2.fromOffset(12, 0), UDim2.new(0, 76, 1, 0)),
				car = txt(row, "Car", "", Kit.Fonts.SemiBold, 17, C.Text, UDim2.fromOffset(92, 0), UDim2.new(1, -196, 1, 0)),
				time = txt(row, "Time", "", Kit.Fonts.NumberMedium, 19, C.Text, UDim2.new(1, -12, 0, 0), UDim2.new(0, 92, 1, 0), Enum.TextXAlignment.Right),
			}
			aiRows[i].time.AnchorPoint = Vector2.new(1, 0)
			shrinkToFit(aiRows[i].car, 17, 13)
		end
		local aiHint = txt(ai, "Hint", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(20, 156), U.AI_HINT)
		aiHint.TextWrapped = true
		aiHint.TextYAlignment = Enum.TextYAlignment.Top
		shrinkToFit(aiHint, 15, 11) -- beside the HIRE button it can be quite narrow on phones
		local aiButton = button(ai, "Hire", "HIRE", P.GHOST, function()
			scrollToDrivers()
		end)
		aiButton.AnchorPoint = Vector2.new(1, 0)
		aiButton.Position = UDim2.new(1, -20, 0, 150)
		aiButton.Size = UDim2.fromOffset(150, TOUCH)

		-- Grand Prix stats
		local race = card(sc, "Race")
		cardTitle(race, "GRAND PRIX")
		local raceTiles: { TextLabel } = {}
		local raceTileFrames: { Frame } = {}
		for i, caption in { "STARTS", "FINISHES", "PODIUMS", "WINS" } do
			local tile = Kit.frame({ Name = caption, Color = P.INNER, Radius = 8, Size = UDim2.new(0.25, -9, 0, 64), Parent = race })
			smallCaps(tile, "Caption", caption, UDim2.fromOffset(12, 8), UDim2.new(1, -24, 0, 14))
			raceTiles[i] = txt(tile, "Value", "0", Kit.Fonts.Number, 28, if caption == "WINS" then C.Gold else C.Text, UDim2.fromOffset(12, 24), UDim2.new(1, -24, 0, 34))
			raceTileFrames[i] = tile
		end
		local raceBest = txt(race, "Best", "", Kit.Fonts.SemiBold, 16, C.Text, UDim2.fromOffset(20, 126), UDim2.new(1, -40, 0, 22))
		shrinkToFit(raceBest, 16, 12)
		local raceBoost = txt(race, "Boost", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(20, 154), UDim2.new(1, -40, 0, 40))
		raceBoost.TextWrapped = true
		raceBoost.TextYAlignment = Enum.TextYAlignment.Top
		shrinkToFit(raceBoost, 15, 12)

		-- Lap records
		local records = card(sc, "Records")
		cardTitle(records, "LAP RECORDS")
		local recordsTrack = smallCaps(records, "Track", "", UDim2.new(1, -20, 0, 18), UDim2.fromOffset(300, 16), nil, Enum.TextXAlignment.Right)
		recordsTrack.AnchorPoint = Vector2.new(1, 0)
		local recordRows: { RecordRow } = {}
		for i = 1, MAX_RECORDS do
			local row = Kit.frame({ Name = "Row" .. i, Color = P.INNER, Radius = 6, Size = UDim2.fromOffset(200, 34), Parent = records })
			local gap = txt(row, "Gap", "", Kit.Fonts.NumberMedium, 14, C.SubText, UDim2.new(1, -12, 0, 0), UDim2.new(0, 66, 1, 0), Enum.TextXAlignment.Right)
			gap.AnchorPoint = Vector2.new(1, 0)
			local time = txt(row, "Time", "", Kit.Fonts.NumberMedium, 17, C.Text, UDim2.new(1, -86, 0, 0), UDim2.new(0, 84, 1, 0), Enum.TextXAlignment.Right)
			time.AnchorPoint = Vector2.new(1, 0)
			recordRows[i] = {
				root = row,
				pos = txt(row, "Pos", tostring(i), Kit.Fonts.Number, 17, C.SubText, UDim2.fromOffset(10, 0), UDim2.new(0, 26, 1, 0)),
				car = txt(row, "Car", "", Kit.Fonts.SemiBold, 16, C.Text, UDim2.fromOffset(40, 0), UDim2.new(1, -214, 1, 0)),
				time = time,
				gap = gap,
			}
			shrinkToFit(recordRows[i].car, 16, 12)
			row.Visible = false
		end
		local recordsEmpty = txt(records, "Empty", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.fromOffset(20, 52), UDim2.new(1, -40, 0, 44))
		recordsEmpty.TextWrapped = true
		recordsEmpty.TextYAlignment = Enum.TextYAlignment.Top
		shrinkToFit(recordsEmpty, 15, 12)

		return {
			page = page,
			scroller = sc,
			door = door,
			doorSeg = doorSeg,
			doorDesc = doorDesc,
			vault = vault,
			vaultAmount = vaultAmount,
			vaultHint = vaultHint,
			vaultButton = vaultButton,
			ai = ai,
			aiCount = aiCount,
			aiRows = aiRows,
			aiHint = aiHint,
			aiButton = aiButton,
			race = race,
			raceTiles = raceTiles,
			raceTileFrames = raceTileFrames,
			raceBest = raceBest,
			raceBoost = raceBoost,
			records = records,
			recordsTrack = recordsTrack,
			recordRows = recordRows,
			recordsEmpty = recordsEmpty,
		}
	end

	function layoutTeam(w: number, _h: number)
		local two = w >= 700
		local colW = if two then math.floor((w - GAP) / 2) else w
		local x2 = if two then colW + GAP else 0
		-- Grand Prix tiles: one row of four, or 2 x 2 when four would squeeze the captions
		local quad = math.floor((colW - 40 - 3 * 8) / 4) >= 96
		local tileW = if quad then math.floor((colW - 40 - 3 * 8) / 4) else math.floor((colW - 40 - 8) / 2)
		local tileH = if quad then 64 else 56
		for i, tile in team.raceTileFrames do
			local col = if quad then i - 1 else (i - 1) % 2
			local line = if quad then 0 else (i - 1) // 2
			tile.Position = UDim2.fromOffset(20 + col * (tileW + 8), 48 + line * (tileH + 8))
			tile.Size = UDim2.fromOffset(tileW, tileH)
			team.raceTiles[i].Position = UDim2.fromOffset(12, if quad then 24 else 20)
			team.raceTiles[i].Size = UDim2.new(1, -24, 0, if quad then 34 else 32)
		end
		local tilesBottom = if quad then 48 + 64 else 48 + 2 * 56 + 8
		team.raceBest.Position = UDim2.fromOffset(20, tilesBottom + 14)
		team.raceBoost.Position = UDim2.fromOffset(20, tilesBottom + 42)
		local doorH, vaultH = 168, 168
		local raceH = tilesBottom + 42 + 40 + 20
		local aiH = 214
		if two then
			-- side by side cards share a height so the next row lines up
			aiH = math.max(aiH, raceH)
			raceH = aiH
		end
		team.door.Position = UDim2.fromOffset(0, 0)
		team.door.Size = UDim2.fromOffset(colW, doorH)
		team.vault.Position = UDim2.fromOffset(x2, if two then 0 else doorH + GAP)
		team.vault.Size = UDim2.fromOffset(colW, vaultH)
		local row2 = if two then doorH + GAP else doorH + vaultH + 2 * GAP
		team.ai.Position = UDim2.fromOffset(0, row2)
		team.ai.Size = UDim2.fromOffset(colW, aiH)
		team.race.Position = UDim2.fromOffset(x2, if two then row2 else row2 + aiH + GAP)
		team.race.Size = UDim2.fromOffset(colW, raceH)
		segLayout(team.doorSeg, colW - 40)
		local row3 = if two then row2 + aiH + GAP else row2 + aiH + raceH + 2 * GAP
		local recordCols = if two then 2 else 1
		local perCol = math.ceil(MAX_RECORDS / recordCols)
		local rowW = math.floor((w - 40 - (recordCols - 1) * GAP) / recordCols)
		for i, r in team.recordRows do
			local col = (i - 1) // perCol
			local line = (i - 1) % perCol
			r.root.Position = UDim2.fromOffset(20 + col * (rowW + GAP), 50 + line * 40)
			r.root.Size = UDim2.fromOffset(rowW, 34)
		end
		local recordsH = 50 + perCol * 40 + 12
		team.records.Position = UDim2.fromOffset(0, row3)
		team.records.Size = UDim2.fromOffset(w, recordsH)
		-- the track caption sits right of the "LAP RECORDS" title (~150 px) and never reaches it
		team.recordsTrack.Size = UDim2.fromOffset(math.max(100, math.min(300, w - 200)), 16)
		recordsNarrow = w < 520
		paintRecordsTrack()
		team.scroller.CanvasSize = UDim2.fromOffset(0, row3 + recordsH + 64)
	end

	local recIds: { string } = {}
	local recTime: { [string]: number } = {}
	local function byRecord(a: string, b: string): boolean
		return recTime[a] < recTime[b]
	end

	function refreshTeam()
		local settings = tbl(State.data.settings)
		if not doorPending then
			local door = str(settings.door) or "Locked"
			segSet(team.doorSeg, door, false)
			team.doorDesc.Text = DOOR_TEXT[door] or ""
		end

		-- vault
		local vault = num(State.data.vault)
		local auto = tbl(State.data.passes).AutoCollect == true
		team.vaultAmount.Text = Format.cash(vault)
		local aiCount = math.floor(num(derivedNow().aiDrivers))
		if auto then
			team.vaultHint.Text = "Auto-Collect is on. AI winnings go straight to your wallet, even while you race."
			setButton(team.vaultButton, false, "AUTO", P.BUY_COLOR)
		else
			team.vaultHint.Text = if aiCount > 0
				then "AI driver winnings collect here. Stand on the vault pad by your HQ to collect."
				else "Hire an AI driver and their winnings collect here."
			setButton(team.vaultButton, vault > 0, "COLLECT", P.BUY_COLOR)
		end

		-- AI drivers (plot attributes, falling back to derived state)
		local m = plotModel
		local drivers = if m then math.floor(num(m:GetAttribute("AIDrivers"), aiCount)) else aiCount
		local car = if m then str(m:GetAttribute("AIVehicle")) else nil
		local lapTime = if m then num(m:GetAttribute("AILapTime")) else 0
		team.aiCount.Text = ("%d / 2"):format(math.clamp(drivers, 0, 2))
		for i, row in team.aiRows do
			local hired = i <= drivers
			row.root.BackgroundTransparency = if hired then 0 else 0.5
			row.label.TextColor3 = if hired then C.SubText else C.Disabled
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
		if aiCount >= 2 then
			team.aiHint.Text = "Both seats are filled. They race your best car on your track."
			team.aiHint.Size = U.AI_HINT_WIDE
			team.aiButton.Visible = false
		else
			team.aiHint.Text = if aiCount == 0 then "Hire a reserve driver to earn while you race." else "A second driver doubles your vault income."
			team.aiHint.Size = U.AI_HINT
			team.aiButton.Visible = true
		end

		-- Grand Prix stats
		local race = tbl(State.data.race)
		team.raceTiles[1].Text = Format.commas(num(race.started))
		team.raceTiles[2].Text = Format.commas(num(race.finishes))
		team.raceTiles[3].Text = Format.commas(num(race.podiums))
		team.raceTiles[4].Text = Format.commas(num(race.wins))
		local gpBest = num(race.gpBest)
		team.raceBest.Text = if gpBest > 0
			then ("Best GP lap  %s  ·  %s"):format(Format.lapTime(gpBest), vehicleName(str(race.gpBestVehicle)))
			else "No Grand Prix lap set yet. Try GP PRACTICE in the Garage."
		local boosts = math.floor(num(State.data.raceBoosts))
		team.raceBoost.Text = if boosts == 1
			then "Race Day bonus ready: your next Grand Prix prize is tripled."
			elseif boosts > 1 then ("Race Day bonus ready: your next %d Grand Prix prizes are tripled."):format(boosts)
			else "A race runs every 15 minutes. Join from the banner when registration opens."

		-- lap records on the plot track
		local track = Tracks.byTier(trackTier())
		local prefix = if track then track.id .. "/" else ""
		recordsTrackName = if track then string.upper(track.name) else ""
		paintRecordsTrack()
		table.clear(recIds)
		table.clear(recTime)
		for key, t in tbl(State.data.bestLaps) do
			if type(key) == "string" and type(t) == "number" and t > 0 and string.sub(key, 1, #prefix) == prefix then
				local vid = string.sub(key, #prefix + 1)
				recTime[vid] = t
				table.insert(recIds, vid)
			end
		end
		table.sort(recIds, byRecord)
		local bestTime = if #recIds > 0 then recTime[recIds[1]] else 0
		for i, row in team.recordRows do
			local vid = recIds[i]
			row.root.Visible = vid ~= nil
			if vid then
				row.car.Text = vehicleName(vid)
				row.time.Text = Format.lapTime(recTime[vid])
				row.gap.Text = if i == 1 then "BEST" else Format.delta(recTime[vid] - bestTime)
				row.gap.TextColor3 = if i == 1 then C.Purple else C.SubText
				row.pos.TextColor3 = if i == 1 then C.Gold else C.SubText
			end
		end
		team.recordsEmpty.Visible = #recIds == 0
		team.recordsEmpty.Text = if track then ("No laps on the %s yet. Run or drive a lap of your track."):format(track.name) else ""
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

local seasonStatus: () -> (boolean, string)
local refreshSeason: () -> ()
local closeDialog: () -> ()
local buildSeason: (Frame, Frame) -> SeasonUi
local layoutSeason: (number, number) -> ()
do
	local seasonPending = false
	local reqNarrow = false -- requirement rows on a narrow card use the short labels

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
			namesFor, namesText = rb, table.concat(names, ", ")
		end
		return namesText
	end

	function seasonStatus(): (boolean, string)
		local rb = rebirthCount()
		if rb >= L.FINAL_REBIRTH then
			return false, "This is the final season. Your team is a dynasty."
		end
		local c = completion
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

	function refreshSeason()
		local rb = rebirthCount()
		local t = myTeam()
		local nowMult = Economy.rebirthMult(rb, Catalog.REBIRTH_MULT_STEP)
		local nextMult = Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP)
		season.number.Text = tostring(rb + 1)
		season.teamName.Text = if t then "Team " .. t.name else "Your team"
		season.now.Text = ("Lap cash %s this season"):format(Format.multiplier(nowMult))
		season.nextCaption.Text = ("SEASON %d LAP CASH"):format(rb + 2)
		season.nextMult.Text = Format.multiplier(nextMult)

		local c = completion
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

		season.resets.Text = "Cash, every upgrade, cars bought with cash, AI drivers and the Team Vault."
		season.keeps.Text = "Trophies, lap records, Grand Prix stats, game passes and Robux cars."
		local names = newContentNames(rb)
		season.gainsCaption.Text = ("NEW IN SEASON %d"):format(rb + 2)
		season.gains.Text = if names ~= ""
			then ("Lap cash %s for good, plus %s."):format(Format.multiplier(nextMult), names)
			else ("Lap cash %s for good."):format(Format.multiplier(nextMult))

		local ready, caption = seasonStatus()
		local final = rb >= L.FINAL_REBIRTH
		setButton(season.start, ready and not seasonPending, if final then "FINAL SEASON" else "NEW SEASON", C.Gold, P.GOLD_INK)
		season.caption.Text = caption
		season.caption.TextColor3 = if ready then C.Gold else C.SubText
	end

	local function dialogBodyText(): string
		local rb = rebirthCount()
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		local credit = num(State.data.seasonCredit)
		local money = cashNow()
		local nextMult = Format.multiplier(Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP))
		local leftover = if credit > 0 then money else math.max(0, money - fee)
		local lines = {
			'<font color="#FF6868"><b>Resets:</b></font> your cash, every upgrade, cars bought with cash, AI drivers and the Team Vault. Your plot goes back to the dirt loop.',
			'<font color="#5CEB78"><b>You keep:</b></font> trophies, lap records, Grand Prix stats, game passes and Robux cars.',
			('<font color="#FFC42E"><b>You gain:</b></font> lap cash %s for good.'):format(nextMult),
			if credit > 0
				then "Your prepaid season fee covers the cost."
				else ("The %s fee comes out of your cash."):format(escapeRich(Format.cash(fee))),
		}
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
		local t = Kit.tween(season.dialogCard, TI.CLOSE_INFO, { Position = UDim2.new(0.5, 0, 0.5, 24) })
		Kit.tween(season.dialog, TI.CLOSE_INFO, { BackgroundTransparency = 1 })
		t.Completed:Once(function()
			if not dialogOpen then
				season.dialog.Visible = false
			end
		end)
	end

	local function openDialog()
		local ready, caption = seasonStatus()
		if not ready then
			flash(caption, "Info")
			return
		end
		dialogOpen = true
		local rb = rebirthCount()
		season.dialogTitle.Text = ("START SEASON %d?"):format(rb + 2)
		season.dialogBody.Text = dialogBodyText()
		setButton(season.confirm, true, ("START SEASON %d"):format(rb + 2), C.Gold, P.GOLD_INK)
		season.dialog.Visible = true
		season.dialog.BackgroundTransparency = 1
		season.dialogCard.Position = UDim2.new(0.5, 0, 0.5, 24)
		Kit.tween(season.dialog, TI.QUICK, { BackgroundTransparency = 0.3 })
		Kit.tween(season.dialogCard, TI.OPEN_INFO, { Position = UDim2.fromScale(0.5, 0.5) })
	end

	local function confirmSeason()
		if seasonPending then
			return
		end
		seasonPending = true
		setButton(season.confirm, false, "...", C.Gold, P.GOLD_INK)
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

		local hero = card(sc, "Hero", C.Gold)
		smallCaps(hero, "Caption", "SEASON", UDim2.fromOffset(24, 16), UDim2.fromOffset(120, 16))
		local number = txt(hero, "Number", "1", Kit.Fonts.Number, 96, C.Text, UDim2.fromOffset(20, 26), UDim2.fromOffset(130, 104))
		local teamName = txt(hero, "Team", "", Kit.Fonts.BlackItalic, 26, C.Text, UDim2.fromOffset(150, 52), UDim2.new(1, -460, 0, 32))
		local now = txt(hero, "Now", "", Kit.Fonts.SemiBold, 16, C.SubText, UDim2.fromOffset(150, 86), UDim2.new(1, -460, 0, 22))
		-- long team names shrink to fit beside the season number instead of being cut off
		shrinkToFit(teamName, 26, 16)
		shrinkToFit(now, 16, 12)
		local nextBlock = Instance.new("Frame")
		nextBlock.Name = "Next"
		nextBlock.BackgroundTransparency = 1
		nextBlock.AnchorPoint = Vector2.new(1, 0)
		nextBlock.Position = UDim2.new(1, -24, 0, 14)
		nextBlock.Size = UDim2.fromOffset(280, 116) -- caption, multiplier and note end at 114
		nextBlock.Parent = hero
		local nextCaption = smallCaps(nextBlock, "Caption", "", UDim2.fromOffset(0, 2), UDim2.new(1, 0, 0, 16), C.Gold, Enum.TextXAlignment.Right)
		local nextMult = txt(nextBlock, "Mult", "", Kit.Fonts.Number, 64, C.Gold, UDim2.fromOffset(0, 18), UDim2.new(1, 0, 0, 74), Enum.TextXAlignment.Right)
		txt(nextBlock, "Note", "permanent, on every lap", Kit.Fonts.SemiBold, 14, C.SubText, UDim2.fromOffset(0, 94), UDim2.new(1, 0, 0, 20), Enum.TextXAlignment.Right)

		local req = card(sc, "Requirements")
		cardTitle(req, "REQUIREMENTS")
		local reqRows: { ReqRow } = {}
		for i, text in { "Complete every upgrade", "Pay the season fee" } do
			local y = 52 + (i - 1) * 70
			local box = Kit.frame({ Name = "Check" .. i, Color = P.INNER, Radius = 6, Position = UDim2.fromOffset(20, y + 2), Size = UDim2.fromOffset(22, 22), Parent = req })
			Kit.stroke(box, C.Line, 1.5, 0)
			local label = txt(req, "Label" .. i, text, Kit.Fonts.SemiBold, 17, C.Text, UDim2.fromOffset(54, y), UDim2.new(1, -230, 0, 26))
			local value = txt(req, "Value" .. i, "", Kit.Fonts.NumberMedium, 18, C.Text, UDim2.new(1, -20, 0, y), UDim2.fromOffset(170, 26), Enum.TextXAlignment.Right)
			value.AnchorPoint = Vector2.new(1, 0)
			shrinkToFit(label, 17, 13)
			shrinkToFit(value, 18, 14)
			local _, fill = meter(req, "Bar" .. i, UDim2.fromOffset(54, y + 34), UDim2.new(1, -74, 0, 6), if i == 1 then teamColor() else C.Cash)
			reqRows[i] = { box = box, label = label, value = value, fill = fill }
		end

		local changes = card(sc, "Changes")
		cardTitle(changes, "WHAT HAPPENS")
		local function block(i: number, caption: string, color: Color3): (TextLabel, TextLabel)
			local y = 48 + (i - 1) * 64
			local cap = smallCaps(changes, "Caption" .. i, caption, UDim2.fromOffset(20, y), UDim2.new(1, -40, 0, 16), color)
			local body = txt(changes, "Body" .. i, "", Kit.Fonts.SemiBold, 15, P.BODY_TEXT, UDim2.fromOffset(20, y + 18), UDim2.new(1, -40, 0, 40))
			body.TextWrapped = true
			body.TextYAlignment = Enum.TextYAlignment.Top
			shrinkToFit(body, 15, 12) -- the new-content list runs to three lines on phones
			return cap, body
		end
		local _, resets = block(1, "RESETS", P.RESET_RED)
		local _, keeps = block(2, "YOU KEEP", C.Green)
		local gainsCaption, gains = block(3, "NEW NEXT SEASON", C.Gold)

		local start = button(sc, "Start", "NEW SEASON", C.Gold, openDialog, P.GOLD_INK)
		start.TextSize = 22
		local caption = txt(sc, "Caption", "", Kit.Fonts.SemiBold, 15, C.SubText, UDim2.new(), UDim2.new(1, 0, 0, 22), Enum.TextXAlignment.Center)
		shrinkToFit(caption, 15, 11)

		-- confirm dialog (covers the whole panel and swallows input)
		local dialog = Kit.frame({ Name = "Dialog", Color = Color3.new(0, 0, 0), Transparency = 1, Radius = 16, ZIndex = 20, Parent = panel })
		dialog.Active = true
		dialog.Visible = false
		local dialogCard = card(dialog, "Card", C.Gold)
		dialogCard.AnchorPoint = Vector2.new(0.5, 0.5)
		dialogCard.Position = UDim2.fromScale(0.5, 0.5)
		dialogCard.ZIndex = 21
		dialogCard.Active = true
		local dialogTitle = txt(dialogCard, "Title", "", Kit.Fonts.BlackItalic, 28, C.Gold, UDim2.fromOffset(24, 18), UDim2.new(1, -48, 0, 34))
		local dialogBody = txt(dialogCard, "Body", "", Kit.Fonts.SemiBold, 16, P.BODY_TEXT, UDim2.fromOffset(24, 62), UDim2.new(1, -48, 1, -62 - TOUCH - 32))
		dialogBody.RichText = true
		dialogBody.TextWrapped = true
		dialogBody.TextYAlignment = Enum.TextYAlignment.Top
		dialogBody.LineHeight = 1.15
		shrinkToFit(dialogBody, 16, 12) -- the shortest phones give the dialog ~120 px of body
		local cancel = button(dialogCard, "Cancel", "NOT YET", P.GHOST, closeDialog)
		cancel.AnchorPoint = Vector2.new(0, 1)
		cancel.Position = UDim2.new(0, 24, 1, -20)
		cancel.Size = UDim2.new(0.42, -30, 0, TOUCH)
		local confirm = button(dialogCard, "Confirm", "START", C.Gold, confirmSeason, P.GOLD_INK)
		confirm.AnchorPoint = Vector2.new(1, 1)
		confirm.Position = UDim2.new(1, -24, 1, -20)
		confirm.Size = UDim2.new(0.58, -30, 0, TOUCH)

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
			caption = caption,
			dialog = dialog,
			dialogCard = dialogCard,
			dialogTitle = dialogTitle,
			dialogBody = dialogBody,
			confirm = confirm,
			cancel = cancel,
		}
	end

	function layoutSeason(w: number, _h: number)
		local compactHero = w < 620
		local heroH = if compactHero then 252 else 150
		season.hero.Size = UDim2.fromOffset(w, heroH)
		local textW = if compactHero then -170 else -460
		season.teamName.Size = UDim2.new(1, textW, 0, 32)
		season.now.Size = UDim2.new(1, textW, 0, 22)
		season.nextBlock.Position = if compactHero then UDim2.new(1, -24, 0, 126) else UDim2.new(1, -24, 0, 10)
		local two = w >= 700
		local colW = if two then math.floor((w - GAP) / 2) else w
		local reqH, changesH = 196, 244
		-- requirement rows: label on the left, progress value on the right, never overlapping
		local narrow = colW < 480
		local valueW = if narrow then 130 else 170
		for _, r in season.reqRows do
			r.value.Size = UDim2.fromOffset(valueW, 26)
			r.label.Size = UDim2.new(1, -(54 + 20 + valueW + 8), 0, 26)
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
		season.start.Size = UDim2.fromOffset(w, 64)
		season.caption.Position = UDim2.fromOffset(0, y + 72)
		season.caption.Size = UDim2.fromOffset(w, 22)
		season.scroller.CanvasSize = UDim2.fromOffset(0, y + 72 + 22 + 64)
		local dw = math.min(600, panelW - 32)
		local dh = math.min(380, panelH - 32)
		season.dialogCard.Size = UDim2.fromOffset(dw, dh)
	end
end

------------------------------------------------------------------------------------------------
-- Header, tabs and the shell

local placeUnderline: (boolean) -> ()
local buildHeader: (Frame, (string) -> ()) -> HeaderUi
local fit: () -> ()
local recolorTeam: () -> ()
local refreshHeader: () -> ()
local refreshBadges: () -> ()
do
	-- Count badge in the tab's top-right corner, above the label's cap height (the label is centred
	-- in a 56 px tab, so its glyphs start ~21 px down): on narrow phone tabs it never covers text.
	local function tabBadge(parent: Instance, color: Color3): TextLabel
		local b = Kit.text({
			Name = "Badge",
			Text = "",
			Font = Kit.Fonts.Black,
			TextSize = 12,
			Color = C.Carbon,
			XAlign = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -3, 0, 2),
			Size = UDim2.fromOffset(18, 18),
			ZIndex = 4,
			Parent = parent,
		})
		b.BackgroundTransparency = 0
		b.BackgroundColor3 = color
		Kit.corner(b, 9)
		b.Visible = false
		return b
	end

	function placeUnderline(animate: boolean)
		local i = table.find(TABS, currentTab) or 1
		local pos = UDim2.fromOffset((i - 1) * tabWidth + 14, TOUCH - 4)
		local size = UDim2.fromOffset(tabWidth - 28, 4)
		if animate then
			Kit.tween(hd.underline, TI.QUICK, { Position = pos, Size = size })
		else
			hd.underline.Position = pos
			hd.underline.Size = size
		end
		for _, name in TABS do
			hd.tabButtons[name].TextColor3 = if name == currentTab then C.Text else C.SubText
		end
	end

	function buildHeader(panel: Frame, onTab: (string) -> ()): HeaderUi
		local root = Instance.new("Frame")
		root.Name = "Header"
		root.BackgroundTransparency = 1
		root.Size = UDim2.new(1, 0, 0, L.HEADER_H)
		root.ZIndex = 2
		root.Parent = panel

		-- slanted team-colour speed stripes behind the badge (a stepped UIGradient, no rotation)
		local stripes = Kit.frame({ Name = "Stripes", Color = teamColor(), Radius = 12, Position = UDim2.fromOffset(6, 6), Size = UDim2.fromOffset(250, L.HEADER_H - 12), Parent = root })
		local g = Instance.new("UIGradient")
		g.Rotation = 18
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.8),
			NumberSequenceKeypoint.new(0.16, 0.8),
			NumberSequenceKeypoint.new(0.161, 1),
			NumberSequenceKeypoint.new(0.22, 1),
			NumberSequenceKeypoint.new(0.221, 0.86),
			NumberSequenceKeypoint.new(0.3, 0.86),
			NumberSequenceKeypoint.new(0.301, 1),
			NumberSequenceKeypoint.new(0.35, 1),
			NumberSequenceKeypoint.new(0.351, 0.92),
			NumberSequenceKeypoint.new(0.41, 0.92),
			NumberSequenceKeypoint.new(0.411, 1),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = stripes

		local badge = Kit.frame({ Name = "Badge", Color = Kit.accent, Radius = 10, Position = UDim2.fromOffset(PAD, (L.HEADER_H - L.BADGE) / 2), Size = UDim2.fromOffset(L.BADGE, L.BADGE), ZIndex = 2, Parent = root })
		Kit.stroke(badge, Color3.new(1, 1, 1), 1.5, 0.6)
		local code = txt(badge, "Code", "HQ", Kit.Fonts.Black, 18, C.Text, UDim2.new(), UDim2.fromScale(1, 1), Enum.TextXAlignment.Center)
		code.ZIndex = 3
		local tx = PAD + L.BADGE + 12
		local title = txt(root, "Title", "TEAM HQ", Kit.Fonts.BlackItalic, 26, C.Text, UDim2.fromOffset(tx, 12), UDim2.fromOffset(L.TITLE_W, 30))
		local subtitle = smallCaps(root, "Subtitle", "", UDim2.fromOffset(tx, 42), UDim2.fromOffset(L.TITLE_W, 18))

		local tabs = Instance.new("Frame")
		tabs.Name = "Tabs"
		tabs.BackgroundTransparency = 1
		tabs.Size = UDim2.fromOffset(4 * L.TAB_MIN, TOUCH)
		tabs.Parent = root
		local tabButtons: { [string]: TextButton } = {}
		local tabBadges: { [string]: TextLabel } = {}
		for i, name in TABS do
			local b = Instance.new("TextButton")
			b.Name = name
			b.AutoButtonColor = false
			b.BackgroundTransparency = 1
			b.Text = TAB_LABEL[name]
			b.FontFace = Kit.Fonts.Black
			b.TextSize = 17
			b.TextColor3 = C.SubText
			b.LayoutOrder = i
			b.ZIndex = 3
			b.Parent = tabs
			b.MouseEnter:Connect(function()
				if name ~= currentTab then
					b.TextColor3 = P.BODY_TEXT
				end
			end)
			b.MouseLeave:Connect(function()
				b.TextColor3 = if name == currentTab then C.Text else C.SubText
			end)
			b.Activated:Connect(function()
				Kit.playClick()
				onTab(name)
			end)
			tabButtons[name] = b
		end
		tabBadges.Upgrades = tabBadge(tabButtons.Upgrades, C.Cash)
		tabBadges.Season = tabBadge(tabButtons.Season, C.Gold)
		local underline = Kit.frame({ Name = "Underline", Color = teamColor(), Radius = 2, Size = UDim2.fromOffset(80, 4), ZIndex = 4, Parent = tabs })

		local cashBlock = Instance.new("Frame")
		cashBlock.Name = "Cash"
		cashBlock.BackgroundTransparency = 1
		cashBlock.AnchorPoint = Vector2.new(1, 0)
		cashBlock.Size = UDim2.fromOffset(L.CASH_W, L.HEADER_H)
		cashBlock.Parent = root
		local cash = txt(cashBlock, "Value", "$0", Kit.Fonts.Number, 28, C.Cash, UDim2.fromOffset(0, 10), UDim2.new(1, 0, 0, 32), Enum.TextXAlignment.Right)
		local income = txt(cashBlock, "Income", "", Kit.Fonts.NumberMedium, 14, C.SubText, UDim2.fromOffset(0, 42), UDim2.new(1, 0, 0, 18), Enum.TextXAlignment.Right)

		local close = Instance.new("TextButton")
		close.Name = "Close"
		close.AutoButtonColor = false
		close.Text = ""
		close.BackgroundColor3 = P.GHOST
		close.AnchorPoint = Vector2.new(1, 0)
		close.Size = UDim2.fromOffset(TOUCH, TOUCH)
		close.Position = UDim2.new(1, -PAD, 0, (L.HEADER_H - TOUCH) / 2)
		close.ZIndex = 3
		close.Parent = root
		Kit.corner(close, 10)
		Kit.stroke(close, Color3.new(1, 1, 1), 1, 0.85)
		for _, rot in { 45, -45 } do
			local bar = Kit.frame({ Name = "Cross", Color = C.Text, Radius = 2, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(22, 3), ZIndex = 4, Parent = close })
			bar.Rotation = rot
		end
		close.MouseEnter:Connect(function()
			Kit.tween(close, TI.QUICK, { BackgroundColor3 = P.DRIVE_COLOR })
		end)
		close.MouseLeave:Connect(function()
			Kit.tween(close, TI.QUICK, { BackgroundColor3 = P.GHOST })
		end)
		close.Activated:Connect(function()
			Kit.playClick()
			closeTablet()
		end)

		local rule = Kit.frame({ Name = "Rule", Color = C.Line, Transparency = 0.4, Radius = 0, Size = UDim2.new(1, -2 * PAD, 0, 1), Position = UDim2.new(0, PAD, 1, -1), Parent = root })

		return {
			root = root,
			stripes = stripes,
			badge = badge,
			code = code,
			title = title,
			subtitle = subtitle,
			tabs = tabs,
			tabButtons = tabButtons,
			tabBadges = tabBadges,
			underline = underline,
			cashBlock = cashBlock,
			cash = cash,
			income = income,
			close = close,
			rule = rule,
		}
	end

	-- Lays out the header for a panel `w` wide; returns the header height.
	local function layoutHeader(w: number): number
		local fixed = PAD + L.BADGE + 12 + 12 + L.CASH_W + 8 + TOUCH + PAD
		local single = w - fixed >= 4 * L.TAB_MIN
		hd.cashBlock.Position = UDim2.new(1, -(PAD + TOUCH + 8), 0, 0)
		local tx = PAD + L.BADGE + 12
		local headerH
		if single then
			local room = w - fixed
			local showTitle = room >= 4 * L.TAB_MIN + L.TITLE_W + 12
			hd.title.Visible = showTitle
			hd.subtitle.Visible = showTitle
			if showTitle then
				room -= L.TITLE_W + 12
			end
			tabWidth = math.min(L.TAB_MAX, math.floor(room / 4))
			hd.tabs.Position = UDim2.fromOffset(tx + (if showTitle then L.TITLE_W + 12 else 0), (L.HEADER_H - TOUCH) / 2)
			headerH = L.HEADER_H
		else
			local showTitle = w >= fixed + L.TITLE_W
			hd.title.Visible = showTitle
			hd.subtitle.Visible = showTitle
			tabWidth = math.floor((w - 2 * PAD) / 4)
			hd.tabs.Position = UDim2.fromOffset(PAD, L.HEADER_H)
			headerH = L.HEADER_H + TOUCH + 6
		end
		hd.tabs.Size = UDim2.fromOffset(tabWidth * 4, TOUCH)
		local tabText = if tabWidth >= 100 then 17 elseif tabWidth >= 88 then 15 else 14 -- "UPGRADES" must fit
		for i, name in TABS do
			local b = hd.tabButtons[name]
			b.Size = UDim2.fromOffset(tabWidth, TOUCH)
			b.Position = UDim2.fromOffset((i - 1) * tabWidth, 0)
			b.TextSize = tabText
		end
		hd.root.Size = UDim2.new(1, 0, 0, headerH)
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
		layoutUpgrades(w, contentH)
		layoutGarage(w, contentH)
		layoutTeam(w, contentH)
		layoutSeason(w, contentH)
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
		local s = math.clamp(math.min(area.X / L.REF_W, area.Y / L.REF_H), L.MIN_SCALE, L.MAX_SCALE)
		if UserInputService.TouchEnabled then
			s = math.max(s, L.TOUCH_SCALE)
		end
		local availW = area.X - 2 * L.GUTTER
		local availH = area.Y - 2 * L.GUTTER
		if availW / s < L.MIN_W then
			s = availW / L.MIN_W
		end
		if availH / s < L.MIN_H then
			s = math.min(s, availH / L.MIN_H)
		end
		if UserInputService.TouchEnabled then
			-- on very short phones the panel gets shorter than MIN_H rather than the buttons smaller
			s = math.max(s, L.TOUCH_MIN)
		end
		local w = math.floor(math.min(L.MAX_W, availW / s))
		local h = math.floor(math.min(L.MAX_H, availH / s))
		sh.fitScale.Scale = s
		sh.holder.Size = UDim2.fromOffset(w, h)
		if w ~= panelW or h ~= panelH or not laidOut then
			panelW, panelH = w, h
			laidOut = true
			relayout()
		end
	end

	function recolorTeam()
		local c = teamColor()
		for _, stripe in teamStripes do
			stripe.BackgroundColor3 = c
		end
		hd.stripes.BackgroundColor3 = c
		hd.underline.BackgroundColor3 = c
		sh.topRule.BackgroundColor3 = c
		up.summary.fill.BackgroundColor3 = c
		season.reqRows[1].fill.BackgroundColor3 = c
		if #garSections > 0 then
			garSections[1].color = c
		end
		local t = myTeam()
		local primary = if t then Color3.fromHex(t.primary) else Kit.accent
		hd.badge.BackgroundColor3 = primary
		hd.code.TextColor3 = inkOn(primary)
		hd.code.Text = "HQ"
	end

	local lastCash: number? = nil
	local cashTween: Tween? = nil

	function refreshHeader()
		local t = myTeam()
		hd.subtitle.Text = (if t then "TEAM " .. string.upper(t.name) else "YOUR TEAM") .. "  ·  SEASON " .. (rebirthCount() + 1)
		local money = cashNow()
		hd.cash.Text = Format.cash(money)
		if lastCash ~= nil and money ~= lastCash and isOpen then
			if cashTween then
				cashTween:Cancel()
			end
			hd.cash.TextColor3 = if money > lastCash then Color3.fromRGB(200, 255, 210) else P.RESET_RED
			cashTween = Kit.tween(hd.cash, TI.PULSE_INFO, { TextColor3 = C.Cash })
		end
		lastCash = money
		hd.income.Text = "+" .. Format.cash(num(State.data.incomeRate)) .. "/s"
	end

	function refreshBadges()
		local money = cashNow()
		local n = 0
		for _, e in upAvailable do
			if e.it.price <= money then
				n += 1
			end
		end
		local b = hd.tabBadges.Upgrades
		b.Visible = n > 0
		b.Text = if n > 9 then "9+" else tostring(n)
		local ready = seasonStatus()
		local sb = hd.tabBadges.Season
		sb.Visible = ready
		sb.Text = "!"
	end
end

------------------------------------------------------------------------------------------------
-- Refresh orchestration: State changes set dirty flags; one deferred pass applies them.

local dirtyUpgrades, dirtyGarage, dirtyTeam, dirtySeason, dirtyHeader, dirtyAfford = true, true, true, true, true, true
local refreshQueued = false

local function refreshNow()
	refreshQueued = false
	if not built or not isOpen then
		return
	end
	if dirtyUpgrades then
		dirtyUpgrades = false
		rebuildUpgrades()
		local showDone = upComplete or #upItems == 0
		if showDone ~= up.doneShown then
			up.doneShown = showDone
			if upW > 0 then
				layoutUpgrades(upW, upH)
			end
		end
		gridSetData(up.grid, upItems, upSections)
		refreshSummary()
		dirtyAfford = true
	end
	if dirtyGarage then
		dirtyGarage = false
		rebuildGarage()
		gridSetData(gar.grid, garItems, garSections)
		refreshSettings(false)
	end
	if dirtyHeader then
		dirtyHeader = false
		refreshHeader()
		refreshSummary()
	end
	if dirtyAfford then
		dirtyAfford = false
		gridEach(up.grid, paintUpgrade)
		gridEach(gar.grid, paintGarage)
		refreshBadges()
	end
	if dirtyTeam then
		dirtyTeam = false
		refreshTeam()
	end
	if dirtySeason then
		dirtySeason = false
		refreshSeason()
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

-- TopBar "HQ" button: underline while open, badge = affordable upgrades (a dot when the next
-- season is ready instead). Kept current while the tablet is closed, from a cached price list
-- so a cash tick is one short loop and no allocation.
local topBarApi: any = nil

local topBarCall: (string, any) -> ()
local queueTopBadge: (boolean) -> ()
do
	local badgePrices: { number } = {}
	local badgeComplete = false
	local badgePricesDirty = true
	local badgeQueued = false
	local lastBadge: any = nil

	function topBarCall(fn: string, value: any)
		local api = topBarApi
		if api and type(api[fn]) == "function" then
			pcall(api[fn], "HQ", value)
		end
	end

	local function refreshTopBadge()
		badgeQueued = false
		if not topBarApi then
			return
		end
		local rb = rebirthCount()
		if badgePricesDirty then
			badgePricesDirty = false
			table.clear(badgePrices)
			local owned = ownedSet()
			for _, it in Progress.nextItems(owned, rb) do -- sorted by price, cheapest first
				table.insert(badgePrices, it.price)
			end
			badgeComplete = rb < L.FINAL_REBIRTH and Progress.isComplete(owned, rb)
		end
		local money = cashNow()
		local n = 0
		for _, price in badgePrices do
			if price > money then
				break
			end
			n += 1
		end
		local value: any = n
		if n == 0 and badgeComplete then
			local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
			value = num(State.data.seasonCredit) > 0 or money >= fee
		end
		if value ~= lastBadge then
			lastBadge = value
			topBarCall("setBadge", value)
		end
	end

	function queueTopBadge(pricesChanged: boolean)
		if pricesChanged then
			badgePricesDirty = true
		end
		if topBarApi and not badgeQueued then
			badgeQueued = true
			task.defer(refreshTopBadge)
		end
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
	vaultPad = nil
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
	if key == "cash" or key == "seasonFee" or key == "seasonCredit" then
		queueTopBadge(false)
	elseif key == "owned" or key == "rebirths" then
		queueTopBadge(true)
	elseif key == "vault" then
		onVaultChanged()
	end
	if key == "cash" then
		dirtyHeader, dirtyAfford, dirtySeason = true, true, true
	elseif key == "owned" or key == "rebirths" or key == "derived" then
		dirtyUpgrades, dirtyGarage, dirtyTeam, dirtySeason, dirtyHeader = true, true, true, true, true
	elseif key == "incomeRate" then
		dirtyHeader = true
	elseif key == "vault" or key == "bestLaps" or key == "race" or key == "raceBoosts" then
		dirtyTeam = true
	elseif key == "passes" or key == "settings" then
		dirtyGarage, dirtyTeam = true, true
	elseif key == "seasonFee" or key == "seasonCredit" then
		dirtySeason, dirtyAfford = true, true
	else
		return
	end
	queueRefresh()
end

------------------------------------------------------------------------------------------------
-- Tabs, open and close

local blocked: () -> boolean
do
	local pageTween: Tween? = nil

	selectTab = function(name: string, animate: boolean)
		if not TAB_LABEL[name] then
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

	scrollToDrivers = function()
		selectTab("Upgrades", true)
		task.defer(function()
			if not gridScrollToSection(up.grid, "Drivers") then
				flash("No AI driver to hire yet. Keep upgrading your track.", "Info")
			end
		end)
	end

	function blocked(): boolean
		return DriveController.active() or (raceLive() and enteredRace())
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

	function Tablet.open(tab: string?)
		if not built then
			return
		end
		if tab then
			selectTab(tab, isOpen)
		end
		if isOpen then
			return
		end
		if blocked() then
			notify(if DriveController.active() then "Park up to open the HQ." else "The HQ opens again after the race.", "Info")
			return
		end
		isOpen = true
		player:SetAttribute("OpenPanel", PANEL_NAME) -- other panels close themselves
		derivedFor = nil
		bindPlot()
		fit()
		refreshNow()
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
			GuiService.SelectedObject = hd.tabButtons[currentTab]
		end
		topBarCall("setActive", true)
	end

	closeTablet = function()
		if not built or not isOpen then
			return
		end
		isOpen = false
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

	function Tablet.toggle()
		if isOpen then
			closeTablet()
		else
			Tablet.open(nil)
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
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromOffset(L.MAX_W, L.MAX_H)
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

	local panel = Kit.frame({ Name = "Panel", Color = C.Carbon, Transparency = 0.02, Radius = 16, Parent = body })
	panel.Active = true -- swallow clicks so the shade behind does not close the tablet
	Kit.gradient(panel, Color3.new(1, 1, 1), Color3.fromRGB(196, 198, 210), 90)
	Kit.stroke(panel, Color3.new(1, 1, 1), 1, 0.86)
	local topRule = Kit.frame({ Name = "TopRule", Color = teamColor(), Radius = 2, Position = UDim2.fromOffset(24, 0), Size = UDim2.new(1, -48, 0, 3), ZIndex = 3, Parent = panel })

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.ClipsDescendants = true
	content.Parent = panel

	local status = Kit.frame({ Name = "Status", Color = P.INNER, Transparency = 0.04, Radius = 10, AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, 60), Size = UDim2.fromOffset(0, 40), ZIndex = 10, Parent = panel })
	status.AutomaticSize = Enum.AutomaticSize.XY
	status.Visible = false
	Kit.stroke(status, Color3.new(1, 1, 1), 1, 0.82)
	Kit.padding(status, 16, 10)
	Kit.list(status, 10, true).VerticalAlignment = Enum.VerticalAlignment.Center
	local statusDot = Kit.frame({ Name = "Dot", Color = C.Green, Radius = 5, Size = UDim2.fromOffset(10, 10), LayoutOrder = 1, ZIndex = 11, Parent = status })
	-- long messages wrap inside the panel (the width cap follows the panel in relayout)
	local statusText = Kit.text({ Name = "Text", Font = Kit.Fonts.SemiBold, TextSize = 16, Size = UDim2.fromOffset(0, 20), Wrapped = true, LayoutOrder = 2, ZIndex = 11, Parent = status })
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
		topRule = topRule,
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
	up = buildUpgrades(content)
	gar = buildGarage(content)
	team = buildTeam(content)
	season = buildSeason(content, panel)
	sh.pages.Upgrades = up.page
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
	local function onRaceChanged()
		if isOpen and blocked() then
			closeTablet()
			return
		end
		dirtyAfford = true -- GP PRACTICE availability
		queueRefresh()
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
			queueTopBadge(true)
		else
			warn("[Tablet] TopBar has no registerButton(name, icon, callback)")
		end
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
		player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
			local open = player:GetAttribute("OpenPanel")
			if isOpen and open ~= nil and open ~= PANEL_NAME then
				closeTablet() -- another panel (Shop, Rewards) opened
			end
		end)
		player:GetAttributeChangedSignal("PlotIndex"):Connect(bindPlot)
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

		UserInputService.InputBegan:Connect(function(input: InputObject, processed: boolean)
			local key = input.KeyCode
			if key == Enum.KeyCode.Escape or (key == Enum.KeyCode.ButtonB and isOpen) then
				if dialogOpen then
					closeDialog()
				elseif isOpen then
					closeTablet()
				end
				return
			end
			if key == Enum.KeyCode.B and not processed and UserInputService:GetFocusedTextBox() == nil then
				Tablet.toggle()
			end
		end)
		-- Escape opens the Roblox menu, which can swallow the key: close with it either way.
		GuiService.MenuOpened:Connect(closeTablet)

		task.spawn(registerTopBar)
	end
end

return Tablet
