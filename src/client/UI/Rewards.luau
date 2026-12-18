--!strict
-- Rewards panel: trophies, the daily login streak and session playtime gifts (DESIGN.md
-- "Retention"; server side in RewardService).
--
--   * TROPHIES: every entry of Config/Rewards.Trophies, earned (with the date) or locked, with a
--     progress bar for the counts the client knows (laps, Grands Prix started, podiums, wins,
--     seasons). Each trophy adds 2% cash; the header shows the total bonus.
--   * DAILY: the 7-day streak strip (Rewards.Daily) from State.data.daily. Claimability mirrors
--     RewardService.dailyState: UTC days from the server clock (workspace:GetServerTimeNow), so the
--     day turns over when the server's does, whatever the device clock says. CLAIM calls Net.func("ClaimDaily"). After a
--     missed day the panel offers the Save My Streak product before the streak resets.
--   * DAILY also lists today's three daily challenges (Config/Challenges, Services/ChallengeService)
--     from State.data.challenges under the streak: what each asks, a progress bar, its reward (seconds
--     of income, like the day tiles) and a CLAIM button once done (Net.func("ClaimChallenge")), with
--     the time until the next UTC day's challenges.
--   * TROPHIES also has the season trims (Config/Rewards.SeasonTrims): a swatch per season from 5 to
--     10 plus TEAM, unlocked by reaching the season; picking one calls Net.func("SetTrim").
--   * GIFTS: Rewards.Playtime timers from State.data.joinedAt (server time) and
--     State.data.playtimeClaimed. CLAIM calls Net.func("ClaimPlaytime"):InvokeServer(index).
--   * The DAILY REWARD kiosk in the plaza (Build/WorldHub tags its counter "DailyKiosk") gets a
--     local "Daily Reward" prompt (E, 8 studs, on foot only) that opens the DAILY tab.
--   * The REWARDS top-bar button shows a badge while anything can be claimed: TopBar.setBadge
--     with the count, or our own dot on the button when TopBar has no setBadge. The count is also
--     published as the LocalPlayer attribute "RewardsClaimable" (number).
--   * The window fits the free part of the screen like the shop: never over the tachometer, the
--     touch drive controls or the timing tower; race entrants cannot open it during their race.
--   * Look: the Kit's Roblox simulator style (blue window, chunky outlined cards, yellow selected
--     tab) with its racing trim: the pit header (team-colour plate raked off, speed slashes, the
--     red X) and kerb, and white ">>>" chevrons on a CLAIM button while it can be claimed. Text is whole-size and never TextScaled; the
--     window sits on whole pixels with even design sizes, and the desktop scale keeps the smallest
--     text at 14 px or more (Kit.safeScale). The Save My Streak offer is a shining Robux button.
--
-- Public API:
--   Rewards.init()
--   Rewards.open(tab: Tab?), Rewards.close(), Rewards.toggle(), Rewards.isOpen(): boolean
--   Rewards.claimable(): number      daily (0/1) + daily challenges done + playtime gifts ready now
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local TextService = game:GetService("TextService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RewardsConfig = require(Shared.Config.Rewards)
local Challenges = require(Shared.Config.Challenges)
local ShopConfig = require(Shared.Config.Shop)
local Economy = require(Shared.Config.Economy)
local Races = require(Shared.Config.Races)
local Teams = require(Shared.Config.Teams)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local Shop = require(script.Parent.Shop)
local State = require(script.Parent.Parent.State)
local DriveController = require(script.Parent.Parent.Controllers.DriveController)

local Rewards = {}

type Trophy = RewardsConfig.Trophy
export type Tab = "Trophies" | "Daily" | "Gifts"

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_NAME = "Rewards"
local TOPBAR_NAME = "REWARDS"
local TOPBAR_ICON = "Trophy"
local CLAIMABLE_ATTRIBUTE = "RewardsClaimable"
local STREAK_SAVE_KEY = "StreakSave"

-- Window size in logical pixels (a UIScale maps them to the screen)
local MAX_W, MAX_H = 880, 600
local MIN_W, MIN_H = 360, 300
local SHORT_MIN_H = 220 -- on foot, very short touch screens may take the window down to this
local MARGIN = 16
local TOP_RESERVE = 68
local HUD_GAP = 12
local TOUCH_MIN_SCALE = 0.92
local MIN_SCALE = 0.55
local SMALLEST_TEXT = 15 -- smallest design text: the desktop scale never draws it under 14 px
local TOUCH_DRIVE_TOP = 0.6 -- the touch steering and toolbar sit below this fraction of the screen
local TACH_W, TACH_H = 286, 188 -- DriveHud's tachometer frame before its UIScale (ROOT_W, ROOT_H)
local TACH_SMALL_H = 600 -- DriveHud's SMALL_H: shorter viewports shrink the tacho
-- DriveInput's touch pedal cluster (DriveTouch.Root.Right): right edge, bottom at 62 % of the
-- screen height, so it reaches well above the bottom 40 %. Used when it cannot be measured.
local PEDALS_W, PEDALS_H, PEDALS_RIGHT, PEDALS_BOTTOM = 350, 230, 24, 0.62
local BLEED = 240 -- the backdrop reaches past the device safe area (notches) by this much
local TOAST_DISPLAY_ORDER = 13 -- above every panel (Tablet is 12), below Celebrate (14)

local HEADER_H = 56 -- the pit header (Kit.window); the body starts at Kit.windowBodyTop(56) = 72 (was 67 under 64)
local PAD = 14 -- Kit.window's body padding
local GAP = 12
local BUTTON_H = 48
local TAB_H = 48
local TAB_GAP = 8
local SCROLL_ROOM = 10
local HEAD_H = 80
local HEAD_STACKED_H = 140 -- narrow windows: the explanation goes under the big number
local HEAD_STACK_W = 520
local TROPHY_H = 104
local TROPHY_MIN_W = 250
local GIFT_H = 176
local GIFT_MIN_W = 176
local STRIP_H = 150
local STRIP_H_COMPACT = 128 -- day tile height when the strip wraps onto two rows
local STRIP_GAP = 8
local DAY_MIN_W = 76 -- narrower than this, the seven days wrap onto two rows (4 + 3)
local OFFER_H = 76
local OFFER_TALL_H = 136 -- narrow windows: the SAVE button goes below the text
local OFFER_NARROW_W = 560
local OFFER_BUTTON_W = 208
local TOAST_H = 48
local CHALLENGE_H = 92 -- one daily challenge row
local CHALLENGE_BUTTON_W = 150
local CHALLENGE_BUTTON_NARROW_W = 116 -- content narrower than CHALLENGE_NARROW_W
local CHALLENGE_NARROW_W = 460
local TRIM_MIN_W = 104 -- a season trim swatch
local TRIM_H = 44
local TRIM_PAD = 12
local TRIM_CAPTION_H = 22
local TOAST_TEXT = 18

local DAY = 86400
local GIFT_MIN_CASH = 50 -- mirrors RewardService: a playtime gift pays at least this much
local GIFT_SLACK = 1 -- seconds added to each gift timer so the server clock has surely passed it
local GIFT_SPACING = 0.6 -- RewardService accepts one ClaimPlaytime per 0.5 s per player
local TOAST_SECONDS = 2.8
local BADGE_SCAN_DELAYS = { 1, 3, 8 }
local KIOSK_TAG = "DailyKiosk" -- the plaza kiosk's counter (Build/WorldHub)
local SIGHT_TAG = "PromptSight" -- Controllers/PromptSight: line of sight from the body, not the camera

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PULSE = TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
local BACKDROP_ALPHA = 0.45

local TIER_COLORS: { [string]: Color3 } = {
	Bronze = Color3.fromRGB(214, 138, 74),
	Silver = Color3.fromRGB(196, 202, 214),
	Gold = C.Gold,
}
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" }
local TAB_ORDER: { Tab } = { "Trophies", "Daily", "Gifts" }

local LOCKED_STATES: { [string]: boolean } = {
	[Races.States.Grid] = true,
	[Races.States.Lights] = true,
	[Races.States.Racing] = true,
	[Races.States.Finishing] = true,
	[Races.States.Results] = true,
}

------------------------------------------------------------------------------------------------
-- Small helpers

local function num(v: any): number?
	if type(v) == "number" and v == v and v > -math.huge and v < math.huge then
		return v
	end
	return nil
end

local function setText(obj: TextLabel | TextButton, text: string)
	if obj.Text ~= text then
		obj.Text = text
	end
end

local function luminance(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end

local function teamAccent(): Color3
	local id = player:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	if not team then
		return Kit.accent
	end
	local primary = Color3.fromHex(team.primary)
	if luminance(primary) >= 0.18 then
		return primary
	end
	return Color3.fromHex(team.secondary)
end

local function raceState(): string
	local s = workspace:GetAttribute("RaceState")
	return if type(s) == "string" then s else Races.States.Idle
end

-- RaceHud's timing tower is up: a race is running and you are in it (entered, or still on its
-- tower after retiring). A player who sat the race out has no tower, so the panel keeps its room.
local function towerShown(): boolean
	local s = raceState()
	if s ~= Races.States.Racing and s ~= Races.States.Finishing then
		return false
	end
	local id = workspace:GetAttribute("RaceId")
	if Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished")) then
		return true
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local hud = pg and pg:FindFirstChild("RaceHud")
	if hud and hud:IsA("ScreenGui") then
		local tower = hud:FindFirstChild("TimingTower")
		if tower and tower:IsA("GuiObject") then
			return hud.Enabled and tower.Visible
		end
	end
	return false
end

-- An entrant the race still holds (past the flag at the leaderboards it lets go: Races.held).
local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	return Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished"))
		and LOCKED_STATES[raceState()] == true
end

local function touchDevice(): boolean
	return UserInputService.TouchEnabled
end

local function field(t: any, key: string): any
	return if type(t) == "table" then t[key] else nil
end

local function clockText(seconds: number): string
	local t = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", t // 60, t % 60)
end

local function dateText(unix: number): string
	local ok, d = pcall(os.date, "!*t", math.floor(unix))
	if ok and type(d) == "table" and type(d.day) == "number" and type(d.month) == "number" then
		return ("%d %s %d"):format(d.day, MONTHS[d.month] or "", d.year or 0)
	end
	return ""
end

------------------------------------------------------------------------------------------------
-- Reward state (mirrors RewardService)

-- UTC seconds on the server's clock: RewardService decides the day with its own os.time(), so a
-- device clock a minute off must not light CLAIM early or hold it back after midnight.
local function utcNow(): number
	return math.floor(workspace:GetServerTimeNow())
end

local function incomeRate(): number
	return num(State.get("incomeRate")) or 0
end

-- A successful claim is shown at once; the server's Patch confirms it a moment later.
local claimedDayLocal = -1
local claimedStreakLocal = 0
local giftClaimedLocal: { [number]: boolean } = {}
local giftBusy: { [number]: boolean } = {}
local dailyBusy = false
local nextGiftAt = 0 -- os.clock() before which another ClaimPlaytime would be throttled
local knownJoinedAt: number? = nil
local streakSaveProduct = ShopConfig.ProductByKey[STREAK_SAVE_KEY]
local streakSaveForSale = streakSaveProduct ~= nil and (streakSaveProduct.id ~= 0 or RunService:IsStudio())

type DailyInfo = { streak: number, can: boolean, today: number, current: number, saveOffer: boolean, saved: boolean, lastStreak: number }

-- streak: the day the next claim is (or today's claimed day); current: the unbroken run so far.
local function dailyState(): DailyInfo
	local d = State.get("daily")
	local streak = num(field(d, "streak")) or 0
	local lastDay = num(field(d, "lastDay")) or 0
	local saved = field(d, "saved") == true
	local today = utcNow() // DAY
	if lastDay == today then
		return { streak = streak, can = false, today = today, current = streak, saveOffer = false, saved = saved, lastStreak = streak }
	end
	if claimedDayLocal == today then
		return { streak = claimedStreakLocal, can = false, today = today, current = claimedStreakLocal, saveOffer = false, saved = false, lastStreak = streak }
	end
	local continues = lastDay == today - 1 or (saved and lastDay >= today - 2)
	local nextStreak = if continues then streak + 1 else 1
	-- one missed day (yesterday) can still be rescued with the Save My Streak product, when it can
	-- actually be bought (it has a product id, or this is a Studio test)
	local offer = streakSaveForSale and not continues and not saved and streak >= 2 and lastDay == today - 2
	return {
		streak = nextStreak,
		can = true,
		today = today,
		current = if continues then streak else 0,
		saveOffer = offer,
		saved = saved,
		lastStreak = streak,
	}
end

local function robuxPrice(key: string): string
	local ok, text = pcall(Shop.priceText, key)
	if ok and type(text) == "string" then
		local digits = string.match(text, "%d[%d,]*")
		if digits then
			return digits
		end
	end
	local product = ShopConfig.ProductByKey[key]
	return if product then Format.commas(product.price) else "..."
end

local function dailyReward(day: number): (number, number?)
	local reward = RewardsConfig.Daily[((day - 1) % #RewardsConfig.Daily) + 1]
	return math.max(reward.min, incomeRate() * reward.seconds), reward.boostMinutes
end

local function sessionSeconds(): number
	local joined = num(State.get("joinedAt"))
	if not joined then
		return 0
	end
	return math.max(0, workspace:GetServerTimeNow() - joined)
end

local function giftClaimed(index: number): boolean
	if giftClaimedLocal[index] then
		return true
	end
	local claimed = State.get("playtimeClaimed")
	if type(claimed) ~= "table" then
		return false
	end
	-- numeric keys can arrive as strings after remote serialisation
	return claimed[index] == true or claimed[tostring(index)] == true
end

type GiftState = "Claimed" | "Ready" | "Waiting"

-- Session seconds after which a gift can be claimed.
local function giftNeed(index: number): number
	return RewardsConfig.Playtime[index].minute * 60 + GIFT_SLACK
end

local function giftState(index: number, elapsed: number): GiftState
	if giftClaimed(index) then
		return "Claimed"
	end
	if elapsed >= giftNeed(index) then
		return "Ready"
	end
	return "Waiting"
end

local function synced(): boolean
	return State.get("daily") ~= nil
end

-- Today's daily challenges (State.data.challenges, Services/ChallengeService), or nil while the
-- saved ones are another day's (the server rolls new ones within a second of the day turning).
local challengeClaimedLocal: { [string]: boolean } = {} -- "day:index" claimed this session
local challengeBusy: { [number]: boolean } = {}

local function todaysChallenges(): ({ Challenges.Entry }?, number)
	local c = State.get("challenges")
	local day = num(field(c, "day"))
	local list = field(c, "list")
	local today = utcNow() // DAY
	if day ~= today or type(list) ~= "table" then
		return nil, today
	end
	local out: { Challenges.Entry } = {}
	for i = 1, math.min(#list, Challenges.PER_DAY) do
		local e = list[i]
		local id = field(e, "id")
		local goal = num(field(e, "goal"))
		if type(id) == "string" and Challenges.ById[id] and goal and goal >= 1 then
			table.insert(out, {
				id = id,
				goal = goal,
				progress = math.clamp(num(field(e, "progress")) or 0, 0, goal),
				claimed = field(e, "claimed") == true or challengeClaimedLocal[("%d:%d"):format(today, i)] == true,
			})
		end
	end
	return out, today
end

local function challengesReady(): number
	local list = todaysChallenges()
	local n = 0
	for _, e in list or {} do
		if not e.claimed and e.progress >= e.goal then
			n += 1
		end
	end
	return n
end

local function giftsReady(): number
	local n = 0
	if State.get("joinedAt") ~= nil then
		local elapsed = sessionSeconds()
		for i in RewardsConfig.Playtime do
			if giftState(i, elapsed) == "Ready" then
				n += 1
			end
		end
	end
	return n
end

local function claimableCount(): number
	if not synced() then
		return 0
	end
	return (if dailyState().can then 1 else 0) + challengesReady() + giftsReady()
end

-- Count shown on a locked trophy's bar. Season trophies count seasons (rebirths + 1), which is
-- how their text ("Reach Season 4") and the top bar number them.
local function trophyCountText(t: Trophy, value: number): string
	if t.stat == "rebirths" then
		return ("Season %d / %d"):format(math.min(value, t.goal) + 1, t.goal + 1)
	end
	return ("%s / %s"):format(Format.commas(math.min(value, t.goal)), Format.commas(t.goal))
end

local function trophyStat(stat: string): number?
	if stat == "laps" then
		return num(field(State.get("stats"), "laps"))
	elseif stat == "races" then
		return num(field(State.get("race"), "started"))
	elseif stat == "podiums" then
		return num(field(State.get("race"), "podiums"))
	elseif stat == "raceWins" then
		return num(field(State.get("race"), "wins"))
	elseif stat == "rebirths" then
		return num(State.get("rebirths"))
	end
	return nil -- ladder stats (vehicleOrder, trackTier) have no meaningful bar
end

------------------------------------------------------------------------------------------------
-- UI types

type TrophyCard = {
	trophy: Trophy,
	root: Frame,
	medal: Frame,
	ink: { Frame },
	name: TextLabel,
	barBg: Frame,
	fill: Frame,
	count: TextLabel,
	status: TextLabel,
}

type DayTile = {
	root: Frame,
	plate: Kit.Pill, -- the chunky "DAY n" pill at the tile's top
	value: TextLabel,
	extra: TextLabel,
	foot: Frame,
	footText: TextLabel,
	pulsing: boolean,
}

type GiftTile = {
	root: Frame,
	title: TextLabel,
	value: TextLabel,
	boost: TextLabel,
	fill: Frame,
	button: TextButton,
}

type HeadUi = { root: Frame, info: TextLabel }

type ChallengeRow = {
	root: Frame,
	title: TextLabel,
	reward: TextLabel,
	barBg: Frame,
	fill: Frame,
	count: TextLabel,
	button: TextButton,
}

type TrimSwatch = { season: number, button: TextButton, ring: Frame }

type ToastUi = { gui: ScreenGui, holder: Frame, panel: Frame, text: TextLabel, scale: UIScale, dot: Frame }

type Ui = {
	gui: ScreenGui,
	backdrop: TextButton,
	holder: Frame,
	fitScale: UIScale,
	popScale: UIScale,
	tabButtons: { [Tab]: TextButton },
	tabDots: { [Tab]: Frame },
	pages: { [Tab]: ScrollingFrame },
	heads: { HeadUi },
	-- trophies
	earnedValue: TextLabel,
	earnedBarBg: Frame,
	earnedFill: Frame,
	bonusValue: TextLabel,
	trophyGrid: UIGridLayout,
	trophyCards: { TrophyCard },
	-- daily
	streakValue: TextLabel,
	days: { DayTile },
	stripGrid: UIGridLayout,
	claimDaily: TextButton,
	offer: Frame,
	offerText: TextLabel,
	offerButton: TextButton,
	offerRibbon: Frame,
	-- daily challenges
	challengeValue: TextLabel,
	challengeInfo: TextLabel,
	challengeRows: { ChallengeRow },
	challengeEmpty: TextLabel,
	-- season trims
	trimCard: Frame,
	trimCaption: TextLabel,
	trimGrid: UIGridLayout,
	trims: { TrimSwatch },
	-- gifts
	sessionValue: TextLabel,
	giftGrid: UIGridLayout,
	gifts: { GiftTile },
	toast: ToastUi,
	accents: { GuiObject },
}

local ui: Ui? = nil
local isOpen = false
local currentTab: Tab = "Trophies"
local layoutW, layoutH = -1, -1
local popToken = 0
local toastToken = 0
local backdropShown = false
local lastClaimable = -1
local offerNarrow = false -- the streak offer stacks its button under the text

-- top-bar notification dot
local badgeDot: Frame? = nil
local badgePulse: Tween? = nil
local badgeSetter: ((string, number) -> ())? = nil

------------------------------------------------------------------------------------------------
-- Builders

local function label(parent: Instance, name: string, text: string, font: Font, size: number, color: Color3?): TextLabel
	return Kit.text({
		Name = name,
		Text = text,
		Font = font,
		TextSize = size,
		Color = color or C.Text,
		Outline = true, -- the Kit's solid stroke, on light text at 18 px and up only
		ZIndex = 3,
		Parent = parent,
	})
end

local function box(parent: Instance, name: string, color: Color3, radius: number?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.ZIndex = 2
	if radius and radius > 0 then
		Kit.corner(f, radius)
	end
	f.Parent = parent
	return f
end

-- The largest whole FredokaOne size from maxSize down to minSize at which `text` fits `width`
-- (crisp, where TextScaled would not be); below that the label truncates.
local function fitSize(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X > width do
		size -= 1
	end
	return size
end

local function fitLabel(t: TextLabel, maxSize: number, minSize: number, width: number)
	local size = fitSize(t.Text, maxSize, minSize, width)
	if t.TextSize ~= size then
		t.TextSize = size
	end
end

local function makePage(parent: Instance, name: string): ScrollingFrame
	local sf = Instance.new("ScrollingFrame")
	sf.Name = name
	sf.BackgroundTransparency = 1
	sf.BorderSizePixel = 0
	sf.Size = UDim2.fromScale(1, 1)
	sf.CanvasSize = UDim2.new()
	sf.AutomaticCanvasSize = Enum.AutomaticSize.Y
	sf.ScrollingDirection = Enum.ScrollingDirection.Y
	sf.ScrollBarThickness = 6
	sf.ScrollBarImageColor3 = C.Carbon
	sf.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	sf.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	sf.Selectable = false
	sf.Visible = false
	sf.ZIndex = 2
	sf.Parent = parent
	Kit.list(sf, GAP)
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 4) -- the cards' 3 px outlines sit outside their frames
	pad.PaddingTop = UDim.new(0, 4)
	pad.PaddingRight = UDim.new(0, SCROLL_ROOM - 6)
	pad.PaddingBottom = UDim.new(0, 6)
	pad.Parent = sf
	return sf
end

local function makeGrid(parent: Instance, name: string, order: number, cellW: number, cellH: number): (Frame, UIGridLayout)
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.Size = UDim2.fromScale(1, 0)
	f.AutomaticSize = Enum.AutomaticSize.Y
	f.LayoutOrder = order
	f.Parent = parent
	local g = Instance.new("UIGridLayout")
	g.CellPadding = UDim2.fromOffset(GAP, GAP)
	g.CellSize = UDim2.fromOffset(cellW, cellH)
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.Parent = f
	return f, g
end

-- Chunky progress bar: a dark well with a solid outline and a rounded fill.
local function progressBar(parent: Instance, name: string): (Frame, Frame)
	local bg = box(parent, name, C.Carbon, 6)
	bg.ZIndex = 3
	Kit.stroke(bg, C.Outline, 2, 0)
	local fill = box(bg, "Fill", C.Gold, 6)
	fill.Size = UDim2.fromScale(0, 1)
	fill.ZIndex = 4
	return bg, fill
end

local function setFill(fill: Frame, fraction: number)
	local f = math.clamp(fraction, 0, 1)
	fill.Size = UDim2.fromScale(f, 1)
	fill.Visible = f > 0
end

-- A card with the Kit's look: light blue, top-lighter gradient, solid dark outline.
local function card(parent: Instance, name: string, order: number): Frame
	local f = Kit.frame({ Name = name, Color = C.PanelLight, Radius = 12, LayoutOrder = order, ZIndex = 2, Parent = parent })
	Kit.gradient(f, Color3.new(1, 1, 1), Color3.fromRGB(212, 214, 226), 90).Name = "Shade"
	Kit.stroke(f).Name = "Edge"
	return f
end

-- Head block: caption + big value on the left, explanation on the right (under it when narrow).
local function headBlock(parent: Instance, caption: string, info: string, order: number, heads: { HeadUi }): TextLabel
	local f = card(parent, "Head", order)
	f.Size = UDim2.new(1, 0, 0, HEAD_H)
	local cap = label(f, "Caption", caption, Kit.Fonts.Body, 15, C.SubText)
	cap.Position = UDim2.fromOffset(16, 10)
	cap.Size = UDim2.fromOffset(170, 18)
	local value = label(f, "Value", "", Kit.Fonts.Number, 32)
	value.Position = UDim2.fromOffset(16, 30)
	value.Size = UDim2.fromOffset(170, 38)
	value.TextTruncate = Enum.TextTruncate.AtEnd
	local text = label(f, "Info", info, Kit.Fonts.Body, 15, C.SubText)
	text.TextWrapped = true
	text.TextYAlignment = Enum.TextYAlignment.Top
	table.insert(heads, { root = f, info = text })
	return value
end

local function cup(parent: Instance, size: number, ink: Color3): { Frame }
	local bowl = box(parent, "Bowl", ink, math.floor(size * 0.14))
	bowl.Size = UDim2.fromOffset(math.floor(size * 0.46), math.floor(size * 0.34))
	bowl.Position = UDim2.fromOffset(math.floor(size * 0.27), math.floor(size * 0.18))
	bowl.ZIndex = 5
	local stem = box(parent, "Stem", ink)
	stem.Size = UDim2.fromOffset(math.max(2, math.floor(size * 0.1)), math.floor(size * 0.16))
	stem.Position = UDim2.fromOffset(math.floor(size * 0.45), math.floor(size * 0.5))
	stem.ZIndex = 5
	local base = box(parent, "Base", ink, 2)
	base.Size = UDim2.fromOffset(math.floor(size * 0.38), math.max(3, math.floor(size * 0.09)))
	base.Position = UDim2.fromOffset(math.floor(size * 0.31), math.floor(size * 0.66))
	base.ZIndex = 5
	return { bowl, stem, base }
end

local function buildTrophyCard(parent: Instance, order: number, t: Trophy): TrophyCard
	local tier = TIER_COLORS[t.tier] or C.Gold
	local root = card(parent, "Trophy_" .. t.id, order)
	local medalSize = 56
	local medal = Kit.frame({
		Name = "Medal",
		Size = UDim2.fromOffset(medalSize, medalSize),
		Position = UDim2.fromOffset(14, 12),
		Color = tier,
		Radius = medalSize // 2,
		ZIndex = 3,
		Parent = root,
	})
	Kit.gradient(medal, Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 160), 135)
	Kit.stroke(medal, C.Outline, 2, 0)
	local ink = cup(medal, medalSize, C.Carbon)
	local tierLabel = label(root, "Tier", t.tier, Kit.Fonts.Title, 15, tier)
	tierLabel.Position = UDim2.fromOffset(6, 72)
	tierLabel.Size = UDim2.fromOffset(72, 20)
	tierLabel.TextXAlignment = Enum.TextXAlignment.Center
	-- the name steps down whole sizes to fit (refreshTrophies); the description gets two lines
	local name = label(root, "Name", t.name, Kit.Fonts.Title, 19)
	name.Position = UDim2.fromOffset(84, 10)
	name.Size = UDim2.new(1, -98, 0, 24)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local desc = label(root, "Desc", t.desc, Kit.Fonts.Body, 15, C.SubText)
	desc.Position = UDim2.fromOffset(84, 36)
	desc.Size = UDim2.new(1, -98, 0, 38)
	desc.TextWrapped = true
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	local barBg, fill = progressBar(root, "Progress")
	barBg.Position = UDim2.fromOffset(84, 82)
	barBg.Size = UDim2.new(1, -84 - 14 - 112, 0, 10)
	fill.BackgroundColor3 = tier
	local count = label(root, "Count", "", Kit.Fonts.Number, 16, C.Text)
	count.AnchorPoint = Vector2.new(1, 0)
	count.Position = UDim2.new(1, -14, 0, 76)
	count.Size = UDim2.fromOffset(104, 22)
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.TextTruncate = Enum.TextTruncate.AtEnd
	local status = label(root, "Status", "", Kit.Fonts.Title, 16, C.SubText)
	status.Position = UDim2.fromOffset(84, 76)
	status.Size = UDim2.new(1, -98, 0, 22)
	status.TextTruncate = Enum.TextTruncate.AtEnd
	return { trophy = t, root = root, medal = medal, ink = ink, name = name, barBg = barBg, fill = fill, count = count, status = status }
end

local function buildDayTile(parent: Instance, day: number): DayTile
	-- sized by the strip's UIGridLayout (applyLayout, fitDays): a chunky tile with a 3D lip, the
	-- day on a yellow pill at the top (grey once claimed), the prize in the middle
	local root = Kit.frame({ Name = "Day" .. day, Color = C.PanelLight, Radius = 12, LayoutOrder = day, ZIndex = 2, Parent = parent })
	Kit.stroke(root).Name = "Edge"
	Kit.bevel(root, 4)
	local plate = Kit.pill(root, ("DAY %d"):format(day), C.Yellow, {
		Name = "DayPill",
		Height = 26,
		TextSize = 16,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 8),
		ZIndex = 3,
	})
	-- the prize sits in the middle of the tile, however tall fitDays makes it
	local value = label(root, "Value", "", Kit.Fonts.Number, 26, C.Cash)
	value.Position = UDim2.new(0, 4, 0.5, -20)
	value.Size = UDim2.new(1, -8, 0, 32)
	value.TextXAlignment = Enum.TextXAlignment.Center
	value.TextTruncate = Enum.TextTruncate.AtEnd
	local extra = label(root, "Extra", "", Kit.Fonts.Body, 15, C.Yellow)
	extra.Position = UDim2.new(0, 4, 0.5, 14)
	extra.Size = UDim2.new(1, -8, 0, 20)
	extra.TextXAlignment = Enum.TextXAlignment.Center
	extra.TextTruncate = Enum.TextTruncate.AtEnd
	local foot = box(root, "Foot", C.Green, 8)
	foot.Position = UDim2.new(0, 6, 1, -32)
	foot.Size = UDim2.new(1, -12, 0, 26)
	foot.ZIndex = 3
	foot.Visible = false
	Kit.stroke(foot, C.Outline, 2, 0)
	local footText = label(foot, "Text", "", Kit.Fonts.Title, 15, C.Ink)
	footText.Size = UDim2.fromScale(1, 1)
	footText.TextXAlignment = Enum.TextXAlignment.Center
	footText.ZIndex = 4
	return { root = root, plate = plate, value = value, extra = extra, foot = foot, footText = footText, pulsing = false }
end

-- White ">>>" chevrons at a CLAIM button's right end, centred on its face (Kit.button's lip
-- padding keeps children above the lip). styleButton shows them only in the Claim state.
local CHEVRONS = "Chevrons"
local function claimChevrons(b: TextButton, size: number, right: number)
	local chev = Kit.chevrons(b, 0, 0, 3, C.White, size, { Name = CHEVRONS, ZIndex = b.ZIndex + 2 })
	chev.AnchorPoint = Vector2.new(1, 0.5)
	chev.Position = UDim2.new(1, -right, 0.5, 0)
	chev.Visible = false
end

local function buildGiftTile(parent: Instance, index: number, onClaim: () -> ()): GiftTile
	local gift = RewardsConfig.Playtime[index]
	local root = card(parent, "Gift" .. index, index)
	local title = label(root, "Title", ("%d minutes"):format(gift.minute), Kit.Fonts.Title, 22)
	title.Position = UDim2.fromOffset(14, 10)
	title.Size = UDim2.new(1, -90, 0, 28)
	local tag = label(root, "Tag", ("Gift %d"):format(index), Kit.Fonts.Body, 15, C.SubText)
	tag.AnchorPoint = Vector2.new(1, 0)
	tag.Position = UDim2.new(1, -14, 0, 14)
	tag.Size = UDim2.fromOffset(70, 20)
	tag.TextXAlignment = Enum.TextXAlignment.Right
	local value = label(root, "Value", "", Kit.Fonts.Number, 26, C.Cash)
	value.Position = UDim2.fromOffset(14, 42)
	value.Size = UDim2.new(1, -28, 0, 32)
	value.TextTruncate = Enum.TextTruncate.AtEnd
	local boost = label(root, "Boost", "", Kit.Fonts.Body, 15, C.Yellow)
	boost.Position = UDim2.fromOffset(14, 74)
	boost.Size = UDim2.new(1, -28, 0, 20)
	boost.TextTruncate = Enum.TextTruncate.AtEnd
	local bg, fill = progressBar(root, "Progress")
	bg.Position = UDim2.fromOffset(14, 100)
	bg.Size = UDim2.new(1, -28, 0, 10)
	fill.BackgroundColor3 = C.Green
	local button = Kit.button({
		Name = "Claim",
		Text = "CLAIM",
		Size = UDim2.new(1, -28, 0, BUTTON_H),
		Position = UDim2.new(0, 14, 1, -(12 + BUTTON_H)),
		Color = C.Green,
		TextSize = 18,
		Radius = 12,
		ZIndex = 4,
		OnClick = onClaim,
		Parent = root,
	})
	claimChevrons(button, 8, 8)
	return { root = root, title = title, value = value, boost = boost, fill = fill, button = button }
end

-- A daily challenge row: what it asks and its reward on the left, the progress bar under them and
-- CLAIM on the right (applyLayout sizes the button for the window).
local function buildChallengeRow(parent: Instance, index: number, onClaim: () -> ()): ChallengeRow
	local root = card(parent, "Challenge" .. index, 10 + index)
	root.Size = UDim2.new(1, 0, 0, CHALLENGE_H)
	local title = label(root, "Title", "", Kit.Fonts.Title, 19)
	title.Position = UDim2.fromOffset(14, 10)
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local reward = label(root, "Reward", "", Kit.Fonts.Number, 18, C.Cash)
	reward.Position = UDim2.fromOffset(14, 36)
	reward.TextTruncate = Enum.TextTruncate.AtEnd
	local barBg, fill = progressBar(root, "Progress")
	barBg.Position = UDim2.fromOffset(14, 68)
	fill.BackgroundColor3 = C.Green
	local count = label(root, "Count", "", Kit.Fonts.Number, 16, C.Text)
	count.AnchorPoint = Vector2.new(1, 0)
	count.Size = UDim2.fromOffset(120, 22)
	count.TextXAlignment = Enum.TextXAlignment.Right
	count.TextTruncate = Enum.TextTruncate.AtEnd
	local button = Kit.button({
		Name = "Claim",
		Text = "CLAIM",
		Size = UDim2.fromOffset(CHALLENGE_BUTTON_W, BUTTON_H),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Color = C.Green,
		TextSize = 18,
		Radius = 12,
		ZIndex = 4,
		OnClick = onClaim,
		Parent = root,
	})
	claimChevrons(button, 8, 8)
	return { root = root, title = title, reward = reward, barBg = barBg, fill = fill, count = count, button = button }
end

-- A season trim swatch: a chunky button in the trim's colour (grey and "SEASON n" while locked),
-- with a yellow ring round the one worn.
local function buildTrimSwatch(parent: Instance, season: number, onPick: () -> ()): TrimSwatch
	local trim = RewardsConfig.TrimBySeason[season]
	local b = Kit.button({
		Name = "Trim" .. season,
		Text = if trim then string.upper(trim.name) else "TEAM",
		Color = if trim then Color3.fromHex(trim.color) else Kit.accent,
		TextSize = 16,
		Size = UDim2.fromOffset(TRIM_MIN_W, TRIM_H),
		Radius = 10,
		LayoutOrder = season,
		ZIndex = 4,
		OnClick = onPick,
		Parent = parent,
	})
	local ring = Instance.new("Frame")
	ring.Name = "Worn"
	ring.BackgroundTransparency = 1
	ring.Position = UDim2.fromOffset(-4, -4)
	ring.Size = UDim2.new(1, 8, 1, 8)
	ring.ZIndex = 6
	ring.Visible = false
	ring.Parent = b
	Kit.corner(ring, 13)
	Kit.stroke(ring, C.Yellow, 3, 0)
	return { season = season, button = b, ring = ring }
end

local function makeDot(parent: GuiObject, size: number): Frame
	local dot = box(parent, "NotifyDot", C.Red, size // 2)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Size = UDim2.fromOffset(size, size)
	dot.ZIndex = parent.ZIndex + 5
	dot.Visible = false
	Kit.stroke(dot, C.Outline, 2, 0)
	return dot
end

-- Toasts live in their own ScreenGui above every panel, so a toast is never drawn underneath an
-- open window (the shop, the HQ tablet). FredokaOne text, so the pill can be measured and kept on
-- whole pixels (placeToast).
local function buildToast(): ToastUi
	local gui = Instance.new("ScreenGui")
	gui.Name = "RewardsToast"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = TOAST_DISPLAY_ORDER
	local holder = Instance.new("Frame")
	holder.Name = "ToastHolder"
	holder.BackgroundTransparency = 1
	holder.Position = UDim2.fromOffset(0, TOP_RESERVE)
	holder.Size = UDim2.fromOffset(200, TOAST_H)
	holder.ZIndex = 20
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	local panel = Kit.panel({
		Name = "Toast",
		Color = C.Carbon,
		Size = UDim2.fromScale(1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Radius = 12,
		ZIndex = 20,
		NoStripe = true,
		Parent = holder,
	})
	panel.Visible = false
	local dot = box(panel, "Dot", C.Gold, 6)
	dot.Position = UDim2.fromOffset(16, (TOAST_H - 12) // 2)
	dot.Size = UDim2.fromOffset(12, 12)
	dot.ZIndex = 21
	Kit.stroke(dot, C.Outline, 2, 0)
	local text = Kit.text({
		Name = "Text",
		Font = Kit.Fonts.Title,
		TextSize = TOAST_TEXT,
		Color = C.Text,
		Outline = true,
		Position = UDim2.fromOffset(38, 0),
		Size = UDim2.new(1, -54, 1, 0),
		ZIndex = 21,
		Parent = panel,
	})
	text.TextTruncate = Enum.TextTruncate.AtEnd
	return { gui = gui, holder = holder, panel = panel, text = text, scale = scale, dot = dot }
end

-- Sizes the toast pill to its text (an even width) and centres it on a whole screen pixel.
local function placeToast(t: ToastUi)
	local area = t.gui.AbsoluteSize
	local s = math.max(0.1, t.scale.Scale)
	local textW = math.ceil(TextService:GetTextSize(t.text.Text, TOAST_TEXT, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
	local w = math.min(textW + 58, 640, math.floor(area.X / s) - 2 * MARGIN)
	w = math.max(120, w - w % 2)
	t.holder.Size = UDim2.fromOffset(w, TOAST_H)
	t.holder.Position = UDim2.fromOffset(math.floor((area.X - w * s) / 2), TOP_RESERVE)
end

------------------------------------------------------------------------------------------------
-- Toast

local function popScale(gui: GuiObject): UIScale
	local s = gui:FindFirstChild("PopScale")
	if s and s:IsA("UIScale") then
		return s
	end
	local ns = Instance.new("UIScale")
	ns.Name = "PopScale"
	ns.Parent = gui
	return ns
end

local function toast(text: string, kind: string?)
	local u = ui
	if not u then
		return
	end
	local t = u.toast
	toastToken += 1
	local token = toastToken
	setText(t.text, text)
	t.dot.BackgroundColor3 = if kind == "Bad" then C.Red elseif kind == "Good" then C.Green else C.Gold
	placeToast(t)
	local scale = popScale(t.panel)
	if not t.panel.Visible then
		scale.Scale = 0.86
	end
	t.panel.Visible = true
	TweenService:Create(scale, POP_IN, { Scale = 1 }):Play()
	task.delay(TOAST_SECONDS, function()
		if toastToken ~= token then
			return
		end
		local out = TweenService:Create(scale, POP_OUT, { Scale = 0.86 })
		out.Completed:Once(function()
			if toastToken == token then
				t.panel.Visible = false
				scale.Scale = 1
			end
		end)
		out:Play()
	end)
end

------------------------------------------------------------------------------------------------
-- Refresh

-- Claim / wait / done / Robux faces. Text stays solid (white with its dark stroke, or the Kit's
-- dark ink on light fills), never faded; waiting and done buttons are inactive.
local function styleButton(b: TextButton, mode: string, text: string)
	setText(b, text)
	local fill = if mode == "Done" then C.PanelDark elseif mode == "Wait" then C.Disabled elseif mode == "Robux" then C.Robux else C.Green
	if b.BackgroundColor3 ~= fill then
		b.BackgroundColor3 = fill
	end
	local ink = if mode == "Done" then C.Cash elseif mode == "Claim" then Kit.inkOn(fill, b.TextSize) else C.Text
	if b.TextColor3 ~= ink then
		b.TextColor3 = ink
	end
	b.TextTransparency = 0
	b.Active = mode == "Claim" or mode == "Robux"
	-- the ">>>" marks show only while it can be claimed (never on the Robux button)
	local chev = b:FindFirstChild(CHEVRONS)
	if chev and chev:IsA("GuiObject") then
		chev.Visible = mode == "Claim"
	end
end

-- The Daily page's measures (applyLayout records them; fitDays and the trim caption read them).
local dayFit = { pageH = 0, headH = HEAD_H, contentW = 0, cols = 7, rows = 1 }

-- The trim the panel shows as worn: the last pick while its SetTrim is on its way, else the save's.
local trimPending: number? = nil
local trimBusy = false

local function rebirths(): number
	return num(State.get("rebirths")) or 0
end

local function wornTrim(): number
	if trimPending then
		return trimPending
	end
	local t = RewardsConfig.trimFor(State.get("seasonTrim"), rebirths())
	return if t then t.season else 0
end

local function refreshTrims(u: Ui)
	local worn = wornTrim()
	local season = rebirths() + 1
	local cellW = u.trimGrid.CellSize.X.Offset
	for _, sw in u.trims do
		local trim = RewardsConfig.TrimBySeason[sw.season]
		local open = trim == nil or sw.season <= season
		local text = if not trim then "TEAM" elseif open then string.upper(trim.name) else ("SEASON %d"):format(sw.season)
		setText(sw.button, text)
		sw.button.TextSize = fitSize(text, 16, 14, cellW - 12)
		local fill = if not trim then teamAccent() elseif open then Color3.fromHex(trim.color) else C.Disabled
		if sw.button.BackgroundColor3 ~= fill then
			sw.button.BackgroundColor3 = fill
			sw.button:SetAttribute("BaseColor", fill)
		end
		sw.button.Active = open and not trimBusy
		sw.ring.Visible = sw.season == worn
	end
	local current = RewardsConfig.TrimBySeason[worn]
	local caption = if current then ("Season trim on your cars: %s"):format(current.name)
		elseif season < RewardsConfig.FIRST_TRIM_SEASON then ("Season trims unlock from Season %d, one each New Season."):format(RewardsConfig.FIRST_TRIM_SEASON)
		else "Season trim on your cars: team colours"
	setText(u.trimCaption, caption)
	fitLabel(u.trimCaption, 16, 14, math.max(40, dayFit.contentW - 2 * TRIM_PAD))
end

local function refreshChallenges(u: Ui)
	local list, today = todaysChallenges()
	local left = (today + 1) * DAY - utcNow()
	local rate = incomeRate()
	local done = 0
	for i, row in u.challengeRows do
		local e = if list then list[i] else nil
		row.root.Visible = e ~= nil
		if e then
			local finished = e.progress >= e.goal
			if finished then
				done += 1
			end
			setText(row.title, Challenges.text(e.id, e.goal))
			fitLabel(row.title, 19, 14, row.title.Size.X.Offset)
			setText(row.reward, "Reward " .. Format.cash(Challenges.reward(e.id, rate)))
			setFill(row.fill, e.progress / e.goal)
			setText(row.count, Challenges.progressText(e.id, e.progress, e.goal))
			fitLabel(row.count, 16, 14, 120)
			row.root.BackgroundColor3 = if e.claimed then C.PanelDark else C.PanelLight
			if e.claimed then
				styleButton(row.button, "Done", "CLAIMED")
			elseif challengeBusy[i] then
				styleButton(row.button, "Wait", "CLAIMING...")
			elseif finished then
				styleButton(row.button, "Claim", "CLAIM")
			else
				styleButton(row.button, "Wait", "IN PROGRESS")
			end
		end
	end
	u.challengeEmpty.Visible = list == nil or #list == 0
	setText(u.challengeValue, if list and #list > 0 then ("%d / %d"):format(done, #list) else "--")
	setText(u.challengeInfo, ("Three new challenges every day. Next ones in %s."):format(Format.clock(left)))
end

local function refreshTrophies(u: Ui)
	local trophies = State.get("trophies")
	local earned = 0
	local nameW = u.trophyGrid.CellSize.X.Offset - 98
	for _, card in u.trophyCards do
		fitLabel(card.name, 19, 15, nameW)
		local t = card.trophy
		local tier = TIER_COLORS[t.tier] or C.Gold
		local at = if type(trophies) == "table" then trophies[t.id] else nil
		local has = at ~= nil and at ~= false
		if has then
			earned += 1
			card.root.BackgroundColor3 = C.PanelLight
			card.medal.BackgroundColor3 = tier
			for _, f in card.ink do
				f.BackgroundColor3 = C.Carbon
			end
			card.barBg.Visible = false
			card.count.Visible = false
			local when = num(at)
			local date = if when and when > 0 then dateText(when) else ""
			-- "Earned 24 September 2026"; a narrow card drops the "Earned" and keeps the whole date
			local status = if date ~= "" then "Earned " .. date else "Earned"
			if date ~= "" and TextService:GetTextSize(status, 14, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X > nameW then
				status = date
			end
			setText(card.status, status)
			fitLabel(card.status, 16, 14, nameW)
			card.status.TextColor3 = tier
			card.status.Visible = true
		else
			card.root.BackgroundColor3 = C.PanelDark
			card.medal.BackgroundColor3 = C.Disabled
			for _, f in card.ink do
				f.BackgroundColor3 = C.SubText
			end
			local value = trophyStat(t.stat)
			if value then
				card.barBg.Visible = true
				card.count.Visible = true
				card.status.Visible = false
				setFill(card.fill, value / math.max(1, t.goal))
				setText(card.count, trophyCountText(t, value))
				fitLabel(card.count, 16, 14, 104)
			else
				card.barBg.Visible = false
				card.count.Visible = false
				setText(card.status, "Locked")
				card.status.TextColor3 = C.SubText
				card.status.Visible = true
			end
		end
	end
	local total = #u.trophyCards
	setText(u.earnedValue, ("%d / %d"):format(earned, total))
	setFill(u.earnedFill, earned / math.max(1, total))
	-- the season trophies from Season 5 on add no cash (Config/Rewards noBonus)
	local bonus = if type(trophies) == "table" then RewardsConfig.bonusCount(trophies) else 0
	setText(u.bonusValue, ("+%d%%"):format(bonus * Economy.TROPHY_BONUS))
	refreshTrims(u)
end

-- The streak offer: text left and button right, or (narrow windows) the button under the text.
local function layoutOffer(u: Ui, withButton: boolean)
	local stacked = withButton and offerNarrow
	local h = if stacked then OFFER_TALL_H else OFFER_H
	u.offer.Size = UDim2.new(1, 0, 0, h)
	u.offerButton.Visible = withButton
	if stacked then
		u.offerText.Size = UDim2.new(1, -36, 0, h - BUTTON_H - 32)
		u.offerButton.Position = UDim2.new(0, 12, 1, -(12 + BUTTON_H))
		u.offerButton.Size = UDim2.new(1, -24, 0, BUTTON_H)
	else
		u.offerText.Size = UDim2.new(1, if withButton then -(18 + OFFER_BUTTON_W + 24) else -36, 1, -16)
		u.offerButton.Position = UDim2.new(1, -(12 + OFFER_BUTTON_W), 0, (h - BUTTON_H) // 2)
		u.offerButton.Size = UDim2.fromOffset(OFFER_BUTTON_W, BUTTON_H)
	end
end

-- The day tiles grow to fill the Daily page (the critic: an empty bottom third), from their
-- base height up to DAY_GROW more, leaving room for the head, CLAIM and the streak offer when it
-- shows. applyLayout records the page; refreshDaily calls this again as the offer comes and goes.
local DAY_GROW = 90
local function fitDays(u: Ui)
	if dayFit.contentW <= 0 then
		return
	end
	local base = if dayFit.rows == 1 then STRIP_H else STRIP_H_COMPACT
	local room = dayFit.pageH - 10 - dayFit.headH - GAP - (BUTTON_H + 8) - GAP - 4
	if u.offer.Visible then
		room -= GAP + u.offer.Size.Y.Offset
	end
	-- the daily challenges under the claim button (their head and their rows)
	room -= GAP + dayFit.headH
	for _, row in u.challengeRows do
		if row.root.Visible then
			room -= GAP + CHALLENGE_H
		end
	end
	local tileH = math.floor((room - (dayFit.rows - 1) * STRIP_GAP) / dayFit.rows)
	tileH = math.clamp(tileH, base, base + DAY_GROW)
	tileH -= tileH % 2
	local cell = UDim2.fromOffset(math.floor((dayFit.contentW - STRIP_GAP * (dayFit.cols - 1)) / dayFit.cols), tileH)
	if u.stripGrid.CellSize ~= cell then
		u.stripGrid.CellSize = cell
	end
end

local function refreshDaily(u: Ui)
	if not synced() then
		setText(u.streakValue, "--")
		styleButton(u.claimDaily, "Wait", "LOADING...")
		u.offer.Visible = false
		return
	end
	local info = dailyState()
	setText(u.streakValue, if info.current == 1 then "1 DAY" else ("%d DAYS"):format(info.current))
	local idx = ((info.streak - 1) % #RewardsConfig.Daily) + 1
	local tileW = u.stripGrid.CellSize.X.Offset
	for day, tile in u.days do
		local cash, boostMinutes = dailyReward(day)
		setText(tile.value, Format.cash(cash))
		fitLabel(tile.value, 26, 14, tileW - 8)
		-- the boost in words: "+15 minutes 2x", or "+15 minutes" on a tile too narrow for it
		local extra = ""
		if boostMinutes then
			extra = ("+%d minutes 2X"):format(boostMinutes)
			if TextService:GetTextSize(extra, 14, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X > tileW - 8 then
				extra = ("+%d minutes"):format(boostMinutes)
			end
		end
		setText(tile.extra, extra)
		fitLabel(tile.extra, 15, 14, tileW - 8)
		local today = day == idx and info.can
		if day < idx then
			tile.root.BackgroundColor3 = C.PanelDark
			tile.value.TextColor3 = C.SubText
			tile.foot.BackgroundColor3 = C.Green
			setText(tile.footText, "DONE")
			tile.foot.Visible = true
		elseif day == idx then
			tile.root.BackgroundColor3 = if today then C.Blue else C.PanelDark
			tile.value.TextColor3 = if today then C.Cash else C.SubText
			tile.foot.BackgroundColor3 = if today then C.Yellow else C.Green
			setText(tile.footText, if today then "TODAY" else "DONE")
			tile.foot.Visible = true
		else
			tile.root.BackgroundColor3 = C.PanelLight
			tile.value.TextColor3 = C.Cash
			tile.foot.Visible = false
		end
		tile.footText.TextColor3 = Kit.inkOn(tile.foot.BackgroundColor3, 15)
		-- the day pill: yellow ahead and today, grey once claimed
		local claimed = day < idx or (day == idx and not today)
		local pillColor = if claimed then C.Disabled else C.Yellow
		if tile.plate.root.BackgroundColor3 ~= pillColor then
			tile.plate.setColor(pillColor)
		end
		-- today's tile pulses while it can be claimed
		if today ~= tile.pulsing then
			tile.pulsing = today
			if today then
				Kit.attention(tile.root, "pulse", { Color = C.Yellow })
			else
				Kit.stopAttention(tile.root, "pulse")
			end
		end
	end
	if dailyBusy then
		styleButton(u.claimDaily, "Wait", "CLAIMING...")
	elseif info.can then
		styleButton(u.claimDaily, "Claim", ("CLAIM DAY %d"):format(info.streak))
	else
		local left = (info.today + 1) * DAY - utcNow()
		styleButton(u.claimDaily, "Wait", "NEXT REWARD IN " .. Format.clock(left))
	end
	if info.saveOffer then
		u.offer.Visible = true
		u.offerRibbon.Visible = true
		setText(u.offerText, ("You missed yesterday! Save your %d-day streak before you claim, or it resets."):format(info.lastStreak))
		layoutOffer(u, true)
		styleButton(u.offerButton, "Robux", "SAVE " .. Kit.robuxRich(robuxPrice(STREAK_SAVE_KEY)))
	elseif info.saved then
		u.offer.Visible = true
		u.offerRibbon.Visible = false
		setText(u.offerText, "Streak protected: one missed day will not break it.")
		layoutOffer(u, false)
	else
		u.offer.Visible = false
	end
	refreshChallenges(u)
	fitDays(u)
end

local function refreshGifts(u: Ui)
	local elapsed = sessionSeconds()
	local known = State.get("joinedAt") ~= nil
	setText(u.sessionValue, if known then Format.clock(elapsed) else "--")
	local rate = incomeRate()
	local giftW = u.giftGrid.CellSize.X.Offset
	for i, tile in u.gifts do
		local gift = RewardsConfig.Playtime[i]
		-- "45 minutes" beside the "Gift 7" tag: shrinks a little on the narrowest tiles
		fitLabel(tile.title, 22, 16, giftW - 90)
		setText(tile.value, Format.cash(math.max(GIFT_MIN_CASH, rate * gift.seconds)))
		setText(tile.boost, if gift.boostMinutes then ("+%d minutes 2X cash"):format(gift.boostMinutes) else "")
		local need = giftNeed(i)
		local state = if known then giftState(i, elapsed) else "Waiting"
		if state == "Claimed" then
			setFill(tile.fill, 1)
			styleButton(tile.button, "Done", "CLAIMED")
		elseif state == "Ready" then
			setFill(tile.fill, 1)
			if giftBusy[i] then
				styleButton(tile.button, "Wait", "CLAIMING...")
			else
				styleButton(tile.button, "Claim", "CLAIM")
			end
		else
			setFill(tile.fill, if known then elapsed / need else 0)
			-- the countdown shows the gift's own minute; the second of slack reads as 0:00
			styleButton(tile.button, "Wait", if known then "OPENS IN " .. clockText(need - GIFT_SLACK - elapsed) else "LOADING...")
		end
	end
end

local function refreshVisible()
	local u = ui
	if not u or not isOpen then
		return
	end
	if currentTab == "Trophies" then
		refreshTrophies(u)
	elseif currentTab == "Daily" then
		refreshDaily(u)
	else
		refreshGifts(u)
	end
end

local function refreshAccents()
	local u = ui
	if not u then
		return
	end
	local c = teamAccent()
	for _, g in u.accents do
		g.BackgroundColor3 = c
	end
	if isOpen and currentTab == "Daily" then
		refreshDaily(u)
	end
end

-- Notification dots: the top-bar button, the DAILY / GIFTS tabs and the player attribute.
local function refreshBadges()
	local n = claimableCount()
	local u = ui
	if u then
		local dailyReady = synced() and (dailyState().can or challengesReady() > 0)
		u.tabDots.Daily.Visible = dailyReady
		u.tabDots.Gifts.Visible = synced() and giftsReady() > 0
	end
	if n == lastClaimable then
		return
	end
	lastClaimable = n
	player:SetAttribute(CLAIMABLE_ATTRIBUTE, n)
	local dot = badgeDot
	if dot then
		dot.Visible = n > 0
		local pulse = badgePulse
		if pulse then
			if n > 0 then
				pulse:Play()
			else
				pulse:Cancel()
			end
		end
	end
	local setter = badgeSetter
	if setter then
		local ok, err = pcall(setter, TOPBAR_NAME, n)
		if not ok then
			warn("[Rewards] TopBar.setBadge failed: " .. tostring(err))
			badgeSetter = nil
		end
	end
end

------------------------------------------------------------------------------------------------
-- Claims (validated replies: ok, msg)

local function invoke(name: string, arg: number?): (boolean, string)
	local remote = Net.func(name)
	local callOk, ok, msg = pcall(function()
		if arg == nil then
			return remote:InvokeServer()
		end
		return remote:InvokeServer(arg)
	end)
	if not callOk then
		warn(("[Rewards] %s failed: %s"):format(name, tostring(ok)))
		return false, "Could not reach the server. Please try again."
	end
	local text = if type(msg) == "string" and #msg > 0 and #msg <= 120 then msg else nil
	if ok == true then
		return true, text or "Reward claimed."
	end
	return false, text or "Not available yet."
end

local function claimDaily()
	local u = ui
	if not u or dailyBusy then
		return
	end
	local info = dailyState()
	if not info.can then
		return
	end
	dailyBusy = true
	refreshDaily(u)
	local ok, msg = invoke("ClaimDaily")
	dailyBusy = false
	if ok then
		claimedDayLocal = info.today
		claimedStreakLocal = info.streak
	end
	toast(msg, if ok then "Good" else "Bad")
	refreshDaily(u)
	refreshBadges()
end

local function claimChallenge(index: number)
	local u = ui
	if not u or challengeBusy[index] then
		return
	end
	local list, today = todaysChallenges()
	local e = if list then list[index] else nil
	if not e or e.claimed or e.progress < e.goal then
		return
	end
	challengeBusy[index] = true
	refreshChallenges(u)
	local ok, msg = invoke("ClaimChallenge", index)
	challengeBusy[index] = nil
	if ok or msg == "Already claimed" then
		challengeClaimedLocal[("%d:%d"):format(today, index)] = true
	end
	toast(msg, if ok then "Good" else "Bad")
	refreshChallenges(u)
	refreshBadges()
end

local function pickTrim(season: number)
	local u = ui
	if not u or trimBusy or season == wornTrim() then
		return
	end
	local trim = RewardsConfig.TrimBySeason[season]
	if trim and season > rebirths() + 1 then
		toast(("The %s trim unlocks in Season %d."):format(trim.name, season), "Info")
		return
	end
	trimBusy = true
	trimPending = season
	refreshTrims(u)
	local ok, msg = invoke("SetTrim", season)
	trimBusy = false
	trimPending = nil
	toast(msg, if ok then "Good" else "Bad")
	refreshTrims(u)
end

local function claimGift(index: number)
	local u = ui
	if not u or giftBusy[index] then
		return
	end
	if giftState(index, sessionSeconds()) ~= "Ready" then
		return
	end
	giftBusy[index] = true
	refreshGifts(u)
	-- quick taps on several ready gifts go out one by one, or the server answers "Slow down"
	local now = os.clock()
	local waitFor = nextGiftAt - now
	nextGiftAt = math.max(now, nextGiftAt) + GIFT_SPACING
	if waitFor > 0 then
		task.wait(waitFor)
	end
	local ok, msg = invoke("ClaimPlaytime", index)
	giftBusy[index] = nil
	if ok or msg == "Already claimed" then
		giftClaimedLocal[index] = true
	end
	toast(msg, if ok then "Good" else "Bad")
	refreshGifts(u)
	refreshBadges()
end

------------------------------------------------------------------------------------------------
-- Layout and fit

local function applyLayout(u: Ui, w: number, h: number)
	if w == layoutW and h == layoutH then
		return
	end
	layoutW, layoutH = w, h
	-- tabs: three equal buttons across the body
	local tabW = math.floor((w - 2 * PAD - 2 * TAB_GAP) / 3)
	for i, name in TAB_ORDER do
		local b = u.tabButtons[name]
		b.Size = UDim2.fromOffset(tabW, TAB_H)
		b.Position = UDim2.fromOffset((i - 1) * (tabW + TAB_GAP), 0)
	end
	-- the page canvas: body padding, the scroll bar inset and the page's own 4 + 4 px padding
	local contentW = w - 2 * PAD - SCROLL_ROOM - 4
	local stacked = contentW < HEAD_STACK_W
	for _, hb in u.heads do
		hb.root.Size = UDim2.new(1, 0, 0, if stacked then HEAD_STACKED_H else HEAD_H)
		if stacked then
			hb.info.Position = UDim2.fromOffset(16, 74)
			hb.info.Size = UDim2.new(1, -32, 0, 58)
		else
			hb.info.Position = UDim2.fromOffset(196, 12)
			hb.info.Size = UDim2.new(1, -212, 1, -20)
		end
	end
	local function cells(g: UIGridLayout, minW: number, cellH: number)
		local cols = math.max(1, math.floor((contentW + GAP) / (minW + GAP)))
		g.CellSize = UDim2.fromOffset(math.floor((contentW - GAP * (cols - 1)) / cols), cellH)
	end
	cells(u.trophyGrid, TROPHY_MIN_W, TROPHY_H)
	cells(u.giftGrid, GIFT_MIN_W, GIFT_H)
	-- season trim swatches across the card's inside
	local trimW = contentW - 2 * TRIM_PAD
	local trimCols = math.max(1, math.floor((trimW + STRIP_GAP) / (TRIM_MIN_W + STRIP_GAP)))
	u.trimGrid.CellSize = UDim2.fromOffset(math.floor((trimW - STRIP_GAP * (trimCols - 1)) / trimCols), TRIM_H)
	-- daily challenge rows: CLAIM at the right, the words and the bar in what is left
	local buttonW = if contentW < CHALLENGE_NARROW_W then CHALLENGE_BUTTON_NARROW_W else CHALLENGE_BUTTON_W
	local textW = contentW - 14 - buttonW - 14 - 12
	for _, row in u.challengeRows do
		row.button.Size = UDim2.fromOffset(buttonW, BUTTON_H)
		row.title.Size = UDim2.fromOffset(textW, 24)
		row.reward.Size = UDim2.fromOffset(math.max(40, textW - 128), 22)
		row.barBg.Size = UDim2.fromOffset(math.max(40, textW - 128), 10)
		row.count.Position = UDim2.fromOffset(14 + textW, 62)
	end
	u.earnedBarBg.Visible = contentW >= 540
	-- the seven days sit in one row when they fit, else 4 + 3
	local days = #u.days
	local oneRow = contentW >= days * DAY_MIN_W + (days - 1) * STRIP_GAP
	local dayCols = if oneRow then days else math.ceil(days / 2)
	dayFit.pageH = h - Kit.windowBodyTop(HEADER_H) - 2 * PAD - (TAB_H + 10)
	dayFit.headH = if stacked then HEAD_STACKED_H else HEAD_H
	dayFit.contentW = contentW
	dayFit.cols = dayCols
	dayFit.rows = if oneRow then 1 else 2
	fitDays(u)
	offerNarrow = contentW < OFFER_NARROW_W
	-- trophy names, day values and the offer re-fit to the new cell sizes
	if isOpen then
		refreshVisible()
	end
end

local function hudFrame(guiName: string, frameName: string): GuiObject?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local g = pg and pg:FindFirstChild(guiName)
	local f = g and g:FindFirstChild(frameName)
	return if f and f:IsA("GuiObject") then f else nil
end

type Fit = { scale: number, centre: Vector2, size: Vector2, backdrop: boolean }

local function baseScale(size: Vector2): number
	local s = math.clamp(math.min(size.X / 1280, size.Y / 760), 0.6, 1.15)
	if touchDevice() then
		s = math.max(s, TOUCH_MIN_SCALE)
	end
	return s
end

local function tachFallback(size: Vector2): (number, number)
	local s = Kit.hudScale(size)
	if size.Y < TACH_SMALL_H then
		s = math.clamp(size.Y / TACH_SMALL_H, 0.42, 1)
	end
	if touchDevice() then
		s = math.max(0.3, math.min(s, (size.Y * 0.36 - 10) / TACH_H))
	end
	return TACH_W * s, TACH_H * s
end

-- Top-left corner (gui-local px) of the touch pedal cluster, measured when DriveInput has built
-- it, else from its layout rule.
local function pedalCorner(u: Ui, size: Vector2): (number, number)
	local root = hudFrame("DriveTouch", "Root")
	local pedals = root and root:FindFirstChild("Right")
	if pedals and pedals:IsA("GuiObject") and pedals.AbsoluteSize.X > 10 then
		local p = pedals.AbsolutePosition - u.gui.AbsolutePosition
		return p.X, p.Y
	end
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else size
	local k = math.clamp(math.min(vp.X / 1280, vp.Y / 720) * 1.15, 0.55, 1.25)
	return size.X - PEDALS_RIGHT - PEDALS_W * k, size.Y * PEDALS_BOTTOM - PEDALS_H * k
end

local topBar: any = nil -- the TopBar module once it is registered

-- The side menu's right edge (gui px), when the window can sit right of it and still be roomy
-- (as the shop does), so the window never covers the menu's buttons.
local MENU_CLEAR_W = 700
local function menuLeft(u: Ui, width: number): number?
	local tb = topBar
	if not tb or type(tb.menuRight) ~= "function" then
		return nil
	end
	local ok, right = pcall(tb.menuRight)
	if not ok or type(right) ~= "number" then
		return nil
	end
	local x = right - u.gui.AbsolutePosition.X + HUD_GAP
	return if width - x - MARGIN >= MENU_CLEAR_W then x else nil
end

local function computeFit(u: Ui): Fit?
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return nil
	end
	local origin = u.gui.AbsolutePosition
	local left, top, right, bottom = MARGIN, TOP_RESERVE, size.X - MARGIN, size.Y - MARGIN
	left = math.max(left, menuLeft(u, size.X) or left)
	local clear = true
	if towerShown() then
		clear = false
		local tower = hudFrame("RaceHud", "TimingTower")
		local towerRight = if tower then tower.AbsolutePosition.X - origin.X + tower.AbsoluteSize.X else 12 + 246 * 0.75
		left = math.max(left, towerRight + HUD_GAP)
	end
	if DriveController.active() then
		clear = false
		local tach = hudFrame("DriveHud", "Tach")
		local tw, th = tachFallback(size)
		if tach and tach.AbsoluteSize.X > 10 then
			tw, th = tach.AbsoluteSize.X, tach.AbsoluteSize.Y
		end
		-- the right-hand drive column: the tachometer, and on touch the pedals stacked above it
		local colLeft = size.X - MARGIN - tw - HUD_GAP
		local colTop = size.Y - MARGIN - th - HUD_GAP
		if touchDevice() then
			bottom = math.min(bottom, size.Y * TOUCH_DRIVE_TOP)
			local px, py = pedalCorner(u, size)
			colLeft = math.min(colLeft, px - HUD_GAP)
			colTop = math.min(colTop, py - HUD_GAP)
		end
		-- beside that column, or above it: whichever leaves the bigger window
		local beside = math.max(0, colLeft - left) * math.max(0, bottom - top)
		local above = math.max(0, right - left) * math.max(0, math.min(bottom, colTop) - top)
		if beside >= above then
			right = math.min(right, colLeft)
		else
			bottom = math.min(bottom, colTop)
		end
	end
	local w, h = right - left, bottom - top
	if w <= 0 or h <= 0 then
		return nil
	end
	local s = math.min(baseScale(size), w / MIN_W, h / MIN_H)
	if not touchDevice() then
		-- the smallest text never renders under 14 px (Kit.safeScale) while the window still fits
		s = math.max(s, math.min(Kit.safeScale(s, SMALLEST_TEXT), w / MIN_W, h / MIN_H))
	end
	local minScale = if touchDevice() then TOUCH_MIN_SCALE else MIN_SCALE
	-- on foot on very short phones the window gets shorter than MIN_H (its pages scroll) rather
	-- than the buttons smaller, as Tablet.fit does
	if s < minScale and touchDevice() and not DriveController.active() and w / MIN_W >= minScale and h / minScale >= SHORT_MIN_H then
		s = minScale
	end
	if s < minScale - 1e-3 then
		return nil
	end
	return {
		scale = s,
		centre = Vector2.new((left + right) / 2, (top + bottom) / 2),
		size = Vector2.new(math.floor(math.min(MAX_W, w / s)), math.floor(math.min(MAX_H, h / s))),
		backdrop = clear,
	}
end

local function applyFit(u: Ui, fit: Fit)
	-- even design sizes and a whole-pixel top-left corner keep the window's text on whole pixels
	local w = fit.size.X - fit.size.X % 2
	local h = fit.size.Y - fit.size.Y % 2
	u.fitScale.Scale = fit.scale
	u.holder.Position = UDim2.fromOffset(math.floor(fit.centre.X - w * fit.scale / 2), math.floor(fit.centre.Y - h * fit.scale / 2))
	u.holder.Size = UDim2.fromOffset(w, h)
	applyLayout(u, w, h)
	local wantBackdrop = fit.backdrop and isOpen
	if wantBackdrop ~= backdropShown then
		backdropShown = wantBackdrop
		if wantBackdrop then
			if not u.backdrop.Visible then
				u.backdrop.BackgroundTransparency = 1
				u.backdrop.Visible = true
			end
			TweenService:Create(u.backdrop, FADE, { BackgroundTransparency = BACKDROP_ALPHA }):Play()
		else
			u.backdrop.Visible = false
		end
	end
end

local function updateToastScale(u: Ui)
	local size = u.toast.gui.AbsoluteSize
	if size.X > 0 then
		local s = baseScale(size)
		u.toast.scale.Scale = if touchDevice() then s else Kit.safeScale(s, TOAST_TEXT)
		placeToast(u.toast)
	end
end

------------------------------------------------------------------------------------------------
-- Top bar (registered in the background; may stay nil)


-- Underlines the REWARDS button while the panel is open (TopBar.setActive, as the HQ tablet does).
local function setTopBarActive(on: boolean)
	local tb = topBar
	if tb and type(tb.setActive) == "function" then
		local ok, err = pcall(tb.setActive, TOPBAR_NAME, on)
		if not ok then
			warn("[Rewards] TopBar.setActive failed: " .. tostring(err))
		end
	end
end

------------------------------------------------------------------------------------------------
-- Open / close

local function selectTab(tab: Tab)
	local u = ui
	if not u then
		return
	end
	currentTab = tab
	for name, page in u.pages do
		local on = name == tab
		page.Visible = on
		-- the selected tab is a yellow button, the others dark blue (the Kit keeps the ink in step)
		local b = u.tabButtons[name]
		local fill = if on then C.Yellow else C.PanelDark
		b.BackgroundColor3 = fill
		b:SetAttribute("BaseColor", fill)
	end
	refreshVisible()
end

local function bindGamepadClose(on: boolean)
	local action = "PaddockRewardsClose"
	if on then
		-- above DriveInput (High + 100), which sinks B while seated: a tap closes the panel first
		ContextActionService:BindActionAtPriority(action, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				Rewards.close()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(action)
	end
end

function Rewards.isOpen(): boolean
	return isOpen
end

function Rewards.claimable(): number
	return claimableCount()
end

function Rewards.close()
	local u = ui
	if not u or not isOpen then
		return
	end
	isOpen = false
	popToken += 1
	local token = popToken
	bindGamepadClose(false)
	setTopBarActive(false)
	if player:GetAttribute("OpenPanel") == PANEL_NAME then
		player:SetAttribute("OpenPanel", nil)
	end
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(u.gui) then
		GuiService.SelectedObject = nil
	end
	if backdropShown then
		backdropShown = false
		local fade = TweenService:Create(u.backdrop, FADE, { BackgroundTransparency = 1 })
		fade.Completed:Once(function()
			if popToken == token then
				u.backdrop.Visible = false
			end
		end)
		fade:Play()
	end
	local out = TweenService:Create(u.popScale, POP_OUT, { Scale = 0.86 })
	out.Completed:Once(function()
		if popToken == token then
			u.holder.Visible = false
			u.popScale.Scale = 1
		end
	end)
	out:Play()
end

function Rewards.open(tab: Tab?)
	local u = ui
	if not u then
		return
	end
	if raceLocked() then
		toast("Rewards open again after the race.", "Info")
		return
	end
	local fit = computeFit(u)
	if not fit then
		toast(if DriveController.active() then "Park up to open your rewards." else "The screen is too small for this panel.", "Info")
		return
	end
	local wasOpen = isOpen
	isOpen = true
	popToken += 1
	applyFit(u, fit)
	-- land on whatever can be claimed, unless a tab was asked for
	local target: Tab = tab or currentTab
	if not tab and not wasOpen and synced() then
		if dailyState().can or challengesReady() > 0 then
			target = "Daily"
		elseif claimableCount() > 0 then
			target = "Gifts"
		end
	end
	selectTab(target)
	if wasOpen then
		return
	end
	player:SetAttribute("OpenPanel", PANEL_NAME)
	if not u.holder.Visible then
		u.popScale.Scale = 0.86
	end
	u.holder.Visible = true
	TweenService:Create(u.popScale, POP_IN, { Scale = 1 }):Play()
	bindGamepadClose(true)
	setTopBarActive(true)
	if UserInputService.GamepadEnabled then
		GuiService.SelectedObject = u.tabButtons[currentTab]
	end
end

function Rewards.toggle()
	if isOpen then
		Rewards.close()
	else
		Rewards.open()
	end
end

------------------------------------------------------------------------------------------------
-- Build

-- A tab: a chunky Kit button (selectTab colours it), with a red dot while something is claimable.
local function tabButton(parent: Instance, text: string, order: number, onClick: () -> ()): (TextButton, Frame)
	local b = Kit.button({
		Name = "Tab_" .. text,
		Text = text,
		Color = C.PanelDark,
		Font = Kit.Fonts.Button,
		TextSize = 18,
		Size = UDim2.fromOffset(120, TAB_H),
		Radius = 12,
		LayoutOrder = order,
		ZIndex = 4,
		OnClick = onClick,
		Parent = parent,
	})
	local dot = makeDot(b, 14)
	dot.Position = UDim2.new(1, -4, 0, 4)
	return b, dot
end

local function build(): Ui
	local accents: { GuiObject } = {}
	local heads: { HeadUi } = {}
	local gui = Instance.new("ScreenGui")
	gui.Name = "RewardsUi"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 10
	gui.ClipToDeviceSafeArea = false -- lets the backdrop dim the notch areas too

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "Backdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.Position = UDim2.fromOffset(-BLEED, -BLEED)
	backdrop.Size = UDim2.new(1, 2 * BLEED, 1, 2 * BLEED)
	backdrop.Visible = false
	backdrop.Selectable = false
	backdrop.ZIndex = 1
	backdrop.Parent = gui
	backdrop.Activated:Connect(function()
		Rewards.close()
	end)

	-- applyFit places the holder on a whole screen pixel (top-left anchored)
	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(MAX_W, MAX_H)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Name = "FitScale"
	fitScale.Parent = holder

	-- blue window, the pit header (team-colour plate, slashes, the red X) and kerb (Kit.window)
	local win = Kit.window({
		Name = "Window",
		Size = UDim2.fromScale(1, 1),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Radius = 16,
		ZIndex = 2,
		Accent = teamAccent(),
		Title = "REWARDS",
		HeaderHeight = HEADER_H,
		OnClose = function()
			Rewards.close()
		end,
		Parent = holder,
	})
	local window = win.root
	window.Active = true
	table.insert(accents, win.header)
	local popScaleInst = Instance.new("UIScale")
	popScaleInst.Name = "PopScale"
	popScaleInst.Parent = window

	-- Tabs ----------------------------------------------------------------------------------------
	local tabsRow = Instance.new("Frame")
	tabsRow.Name = "Tabs"
	tabsRow.BackgroundTransparency = 1
	tabsRow.Size = UDim2.new(1, 0, 0, TAB_H)
	tabsRow.ZIndex = 3
	tabsRow.Parent = win.body
	local tabButtons: { [Tab]: TextButton } = {}
	local tabDots: { [Tab]: Frame } = {}
	local tabText: { [Tab]: string } = { Trophies = "TROPHIES", Daily = "DAILY", Gifts = "GIFTS" }
	for i, tab in TAB_ORDER do
		local b, dot = tabButton(tabsRow, tabText[tab], i, function()
			selectTab(tab)
		end)
		tabButtons[tab] = b
		tabDots[tab] = dot
	end

	local body = Instance.new("Frame")
	body.Name = "Pages"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(0, TAB_H + 10)
	body.Size = UDim2.new(1, 0, 1, -(TAB_H + 10))
	body.ZIndex = 2
	body.Parent = win.body

	local trophiesPage = makePage(body, "Trophies")
	local dailyPage = makePage(body, "Daily")
	local giftsPage = makePage(body, "Gifts")

	-- TROPHIES ------------------------------------------------------------------------------------
	local summary = card(trophiesPage, "Summary", 1)
	summary.Size = UDim2.new(1, 0, 0, HEAD_H)
	local earnedCap = label(summary, "Caption", "Trophies earned", Kit.Fonts.Body, 15, C.SubText)
	earnedCap.Position = UDim2.fromOffset(16, 10)
	earnedCap.Size = UDim2.fromOffset(170, 18)
	local earnedValue = label(summary, "Value", "", Kit.Fonts.Number, 32)
	earnedValue.Position = UDim2.fromOffset(16, 30)
	earnedValue.Size = UDim2.fromOffset(150, 38)
	local earnedBarBg, earnedFill = progressBar(summary, "Progress")
	earnedBarBg.Position = UDim2.fromOffset(176, 44)
	earnedBarBg.Size = UDim2.new(1, -176 - 230, 0, 12)
	local bonusValue = label(summary, "Bonus", "", Kit.Fonts.Number, 30, C.Gold)
	bonusValue.AnchorPoint = Vector2.new(1, 0)
	bonusValue.Position = UDim2.new(1, -16, 0, 8)
	bonusValue.Size = UDim2.fromOffset(200, 36)
	bonusValue.TextXAlignment = Enum.TextXAlignment.Right
	local bonusCap = label(summary, "BonusCaption", ("+%d%% cash per trophy"):format(Economy.TROPHY_BONUS), Kit.Fonts.Body, 15, C.SubText)
	bonusCap.AnchorPoint = Vector2.new(1, 0)
	bonusCap.Position = UDim2.new(1, -16, 0, 48)
	bonusCap.Size = UDim2.fromOffset(200, 20)
	bonusCap.TextXAlignment = Enum.TextXAlignment.Right

	-- the season trims: a caption over a row of swatches (TEAM, then Seasons 5 to 10)
	local trimCard = card(trophiesPage, "Trims", 2)
	trimCard.Size = UDim2.fromScale(1, 0)
	trimCard.AutomaticSize = Enum.AutomaticSize.Y
	Kit.padding(trimCard, TRIM_PAD)
	Kit.list(trimCard, 8)
	local trimCaption = label(trimCard, "Caption", "", Kit.Fonts.Title, 16)
	trimCaption.Size = UDim2.new(1, 0, 0, TRIM_CAPTION_H)
	trimCaption.LayoutOrder = 1
	trimCaption.TextTruncate = Enum.TextTruncate.AtEnd
	local trimFrame, trimGrid = makeGrid(trimCard, "Swatches", 2, TRIM_MIN_W, TRIM_H)
	trimGrid.CellPadding = UDim2.fromOffset(STRIP_GAP, STRIP_GAP)
	trimFrame.Position = UDim2.new()
	local trims: { TrimSwatch } = {}
	local trimSeasons = { 0 }
	for _, trim in RewardsConfig.SeasonTrims do
		table.insert(trimSeasons, trim.season)
	end
	for _, season in trimSeasons do
		table.insert(trims, buildTrimSwatch(trimFrame, season, function()
			task.spawn(pickTrim, season)
		end))
	end

	local trophyFrame, trophyGrid = makeGrid(trophiesPage, "Grid", 3, TROPHY_MIN_W, TROPHY_H)
	local trophyCards: { TrophyCard } = {}
	for i, t in RewardsConfig.Trophies do
		table.insert(trophyCards, buildTrophyCard(trophyFrame, i, t))
	end

	-- DAILY ---------------------------------------------------------------------------------------
	local streakValue = headBlock(dailyPage, "Daily streak", "Claim every day. Rewards grow for 7 days.", 1, heads)
	local strip = Instance.new("Frame")
	strip.Name = "Strip"
	strip.BackgroundTransparency = 1
	strip.Size = UDim2.fromScale(1, 0)
	strip.AutomaticSize = Enum.AutomaticSize.Y
	strip.LayoutOrder = 2
	strip.Parent = dailyPage
	local stripGrid = Instance.new("UIGridLayout")
	stripGrid.CellPadding = UDim2.fromOffset(STRIP_GAP, STRIP_GAP)
	stripGrid.CellSize = UDim2.fromOffset(DAY_MIN_W, STRIP_H)
	stripGrid.SortOrder = Enum.SortOrder.LayoutOrder
	stripGrid.Parent = strip
	local days: { DayTile } = {}
	for day = 1, #RewardsConfig.Daily do
		days[day] = buildDayTile(strip, day)
	end
	local claimRow = Instance.new("Frame")
	claimRow.Name = "ClaimRow"
	claimRow.BackgroundTransparency = 1
	claimRow.Size = UDim2.new(1, 0, 0, BUTTON_H + 8)
	claimRow.LayoutOrder = 3
	claimRow.Parent = dailyPage
	local claimDailyButton = Kit.button({
		Name = "ClaimDaily",
		Text = "CLAIM",
		Size = UDim2.new(1, 0, 0, BUTTON_H + 4),
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.fromScale(0.5, 0),
		Color = C.Green,
		TextSize = 22,
		Radius = 12,
		ZIndex = 4,
		OnClick = function()
			task.spawn(claimDaily)
		end,
		Parent = claimRow,
	})
	claimChevrons(claimDailyButton, 10, 12)
	local claimLimit = Instance.new("UISizeConstraint")
	claimLimit.MaxSize = Vector2.new(360, math.huge)
	claimLimit.Parent = claimDailyButton

	local offer = Kit.panel({ Name = "Offer", Size = UDim2.new(1, 0, 0, OFFER_H), Color = C.PanelLight, Radius = 12, LayoutOrder = 4, NoStripe = true, Parent = dailyPage })
	offer.Visible = false
	local offerText = label(offer, "Text", "", Kit.Fonts.Body, 16, C.Text)
	offerText.Position = UDim2.fromOffset(18, 8)
	offerText.Size = UDim2.new(1, -(18 + OFFER_BUTTON_W + 24), 1, -16)
	offerText.TextWrapped = true
	local offerButton = Kit.robuxButton({
		Name = "SaveStreak",
		Price = robuxPrice(STREAK_SAVE_KEY),
		Size = UDim2.fromOffset(OFFER_BUTTON_W, BUTTON_H),
		TextSize = 20,
		Radius = 12,
		ZIndex = 4,
		OnClick = function()
			Shop.prompt(STREAK_SAVE_KEY)
		end,
		Parent = offer,
	})
	-- the save only exists until today's claim: a ribbon says so (inside the page's clip, in the
	-- gap above the offer); it stays still, as Robux offers never move
	local offerRibbon = Kit.ribbon(offer, "LAST CHANCE", C.Red, { TextSize = 15, Attention = "none" })
	offerRibbon.Position = UDim2.fromOffset(10, -12)

	-- DAILY CHALLENGES (under the streak) -------------------------------------------------------
	local challengeValue = headBlock(dailyPage, "Daily challenges", "", 5, heads)
	local challengeInfo = heads[#heads].info
	local challengeEmpty = label(dailyPage, "ChallengesEmpty", "New challenges are on the way.", Kit.Fonts.Body, 16, C.SubText)
	challengeEmpty.Size = UDim2.new(1, 0, 0, 28)
	challengeEmpty.LayoutOrder = 6
	challengeEmpty.TextXAlignment = Enum.TextXAlignment.Center
	challengeEmpty.Visible = false
	local challengeRows: { ChallengeRow } = {}
	for i = 1, Challenges.PER_DAY do
		challengeRows[i] = buildChallengeRow(dailyPage, i, function()
			task.spawn(claimChallenge, i)
		end)
	end

	-- GIFTS ---------------------------------------------------------------------------------------
	local sessionValue = headBlock(giftsPage, "Session time", "Stay on this server to unlock gifts. Timers restart when you rejoin.", 1, heads)
	local giftFrame, giftGrid = makeGrid(giftsPage, "Grid", 2, GIFT_MIN_W, GIFT_H)
	local gifts: { GiftTile } = {}
	for i in RewardsConfig.Playtime do
		gifts[i] = buildGiftTile(giftFrame, i, function()
			task.spawn(claimGift, i)
		end)
	end

	local u: Ui = {
		gui = gui,
		backdrop = backdrop,
		holder = holder,
		fitScale = fitScale,
		popScale = popScaleInst,
		tabButtons = tabButtons,
		tabDots = tabDots,
		pages = { Trophies = trophiesPage, Daily = dailyPage, Gifts = giftsPage },
		heads = heads,
		earnedValue = earnedValue,
		earnedBarBg = earnedBarBg,
		earnedFill = earnedFill,
		bonusValue = bonusValue,
		trophyGrid = trophyGrid,
		trophyCards = trophyCards,
		streakValue = streakValue,
		days = days,
		stripGrid = stripGrid,
		claimDaily = claimDailyButton,
		offer = offer,
		offerText = offerText,
		offerButton = offerButton,
		offerRibbon = offerRibbon,
		challengeValue = challengeValue,
		challengeInfo = challengeInfo,
		challengeRows = challengeRows,
		challengeEmpty = challengeEmpty,
		trimCard = trimCard,
		trimCaption = trimCaption,
		trimGrid = trimGrid,
		trims = trims,
		sessionValue = sessionValue,
		giftGrid = giftGrid,
		gifts = gifts,
		toast = buildToast(),
		accents = accents,
	}
	local playerGui = player:WaitForChild("PlayerGui")
	gui.Parent = playerGui
	u.toast.gui.Parent = playerGui
	return u
end

------------------------------------------------------------------------------------------------
-- Top-bar button and its notification dot

local function attachDot(target: GuiObject)
	if badgeDot then
		return
	end
	local dot = makeDot(target, 14)
	dot.Position = UDim2.new(1, -6, 0, 6)
	local scale = Instance.new("UIScale")
	scale.Parent = dot
	badgeDot = dot
	badgePulse = TweenService:Create(scale, PULSE, { Scale = 1.25 })
	lastClaimable = -1 -- re-apply the current count to the new dot
	refreshBadges()
end

-- Fallback when registerButton does not return the button: find it by name in PlayerGui.
local function findTopBarButton(): GuiObject?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local own = ui and ui.gui
	for _, d in pg:GetDescendants() do
		if d:IsA("GuiButton") and (d.Name == TOPBAR_NAME or d.Name == "Btn_" .. TOPBAR_NAME or d.Name == "Rewards" or d.Name == "RewardsButton") then
			if not own or not d:IsDescendantOf(own) then
				return d
			end
		end
	end
	return nil
end

local function registerTopBar()
	local mod = script.Parent:WaitForChild("TopBar", 30)
	if not mod or not mod:IsA("ModuleScript") then
		warn("[Rewards] TopBar module not found; open the panel with Rewards.open()")
		return
	end
	local okRequire, TopBar = pcall(require, mod)
	if not okRequire or type(TopBar) ~= "table" or type(TopBar.registerButton) ~= "function" then
		warn("[Rewards] TopBar.registerButton is not available: " .. tostring(TopBar))
		return
	end
	local ok, result = pcall(TopBar.registerButton, TOPBAR_NAME, TOPBAR_ICON, function()
		Rewards.toggle()
	end)
	if not ok then
		warn("[Rewards] TopBar.registerButton failed: " .. tostring(result))
		return
	end
	topBar = TopBar
	if isOpen then
		setTopBarActive(true)
	end
	if type(TopBar.setBadge) == "function" then
		-- TopBar draws its own badge (with the count) on the button: no second dot of ours on top
		badgeSetter = TopBar.setBadge
		lastClaimable = -1
		refreshBadges()
		return
	end
	if typeof(result) == "Instance" and result:IsA("GuiObject") then
		attachDot(result)
		return
	end
	for _, delay in BADGE_SCAN_DELAYS do
		task.wait(delay)
		local found = findTopBarButton()
		if found then
			attachDot(found)
			return
		end
	end
	if not badgeSetter then
		warn("[Rewards] no REWARDS button instance found for the notification dot")
	end
end

------------------------------------------------------------------------------------------------
-- Wiring

local function refit()
	local u = ui
	if not u then
		return
	end
	updateToastScale(u)
	if not isOpen then
		return
	end
	if raceLocked() then
		Rewards.close()
		return
	end
	local fit = computeFit(u)
	if fit then
		applyFit(u, fit)
	else
		Rewards.close()
		toast(if DriveController.active() then "Rewards closed: no room on screen while you drive." else "Rewards closed: the screen is too small.", "Info")
	end
end

local TROPHY_KEYS: { [string]: boolean } = { trophies = true, stats = true, race = true, rebirths = true, seasonTrim = true }
local DAILY_KEYS: { [string]: boolean } = { daily = true, incomeRate = true, challenges = true }
local GIFT_KEYS: { [string]: boolean } = { playtimeClaimed = true, joinedAt = true, incomeRate = true }

local initialised = false

function Rewards.init()
	if initialised then
		return
	end
	initialised = true
	local u = build()
	ui = u
	selectTab("Trophies")
	updateToastScale(u)
	refreshTrophies(u)
	refreshDaily(u)
	refreshGifts(u)
	refreshBadges()

	u.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refit)
	u.toast.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		updateToastScale(u)
	end)
	DriveController.Changed:Connect(function()
		refit()
		task.delay(0.2, refit) -- again once the tachometer has measured itself
	end)
	workspace:GetAttributeChangedSignal("RaceState"):Connect(refit)
	workspace:GetAttributeChangedSignal("RaceId"):Connect(refit)
	player:GetAttributeChangedSignal("RaceEntered"):Connect(refit)
	player:GetAttributeChangedSignal("RaceFinished"):Connect(refit)
	player:GetAttributeChangedSignal("TeamId"):Connect(refreshAccents)
	player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		local open = player:GetAttribute("OpenPanel")
		if isOpen and open ~= nil and open ~= PANEL_NAME then
			Rewards.close()
		end
	end)

	State.Changed:Connect(function(key: string)
		if key == "joinedAt" then
			-- every full Sync re-fires every key: forget local claims only for a new session
			local joined = num(State.get("joinedAt"))
			if joined ~= knownJoinedAt then
				knownJoinedAt = joined
				table.clear(giftClaimedLocal)
			end
		end
		if isOpen then
			if currentTab == "Trophies" and TROPHY_KEYS[key] then
				refreshTrophies(u)
			elseif currentTab == "Daily" and DAILY_KEYS[key] then
				refreshDaily(u)
			elseif currentTab == "Gifts" and GIFT_KEYS[key] then
				refreshGifts(u)
			end
		end
		if key == "daily" or key == "playtimeClaimed" or key == "joinedAt" or key == "challenges" then
			refreshBadges()
		end
	end)

	-- 1 Hz: gift timers, the next-day countdown and the notification dots
	task.spawn(function()
		while true do
			task.wait(1)
			refreshBadges()
			if isOpen and currentTab ~= "Trophies" then
				refreshVisible()
			end
		end
	end)

	-- the plaza kiosk: a prompt of this client's own in front of the counter (the counter streams
	-- in and out, so each copy gets one as it arrives), shown on foot only so E stays with a vehicle
	local kioskPrompts: { ProximityPrompt } = {}
	local function gateKiosk(prompt: ProximityPrompt)
		local on = player:GetAttribute("Vehicle") == nil
		if prompt.Enabled ~= on then
			prompt.Enabled = on
		end
	end
	local function addKiosk(inst: Instance)
		if not inst:IsA("BasePart") or inst:FindFirstChild("DailyKioskPrompt") then
			return
		end
		local att = Instance.new("Attachment")
		att.Name = "DailyKioskPrompt"
		-- chest height, just clear of the counter's plaza face (the counter's -Z side)
		att.Position = Vector3.new(0, 1.2, -inst.Size.Z / 2 - 0.6)
		local prompt = Instance.new("ProximityPrompt")
		prompt.ObjectText = "Daily Reward"
		prompt.ActionText = "Open"
		prompt.KeyboardKeyCode = Enum.KeyCode.E
		prompt.HoldDuration = 0
		prompt.MaxActivationDistance = 8
		-- line of sight from the body, not the camera (Controllers/PromptSight)
		prompt.RequiresLineOfSight = false
		prompt.Parent = att
		CollectionService:AddTag(prompt, SIGHT_TAG)
		prompt.Triggered:Connect(function()
			Rewards.open("Daily")
		end)
		gateKiosk(prompt)
		table.insert(kioskPrompts, prompt)
		prompt.Destroying:Connect(function()
			local i = table.find(kioskPrompts, prompt)
			if i then
				table.remove(kioskPrompts, i)
			end
		end)
		att.Parent = inst
	end
	player:GetAttributeChangedSignal("Vehicle"):Connect(function()
		for _, prompt in kioskPrompts do
			gateKiosk(prompt)
		end
	end)
	CollectionService:GetInstanceAddedSignal(KIOSK_TAG):Connect(addKiosk)
	for _, inst in CollectionService:GetTagged(KIOSK_TAG) do
		addKiosk(inst)
	end

	task.spawn(registerTopBar)
end

return Rewards
