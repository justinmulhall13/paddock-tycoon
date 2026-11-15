--!strict
-- Rewards panel: trophies, the daily login streak and session playtime gifts (DESIGN.md
-- "Retention"; server side in RewardService).
--
--   * TROPHIES: every entry of Config/Rewards.Trophies, earned (with the date) or locked, with a
--     progress bar for the counts the client knows (laps, Grands Prix started, podiums, wins,
--     seasons). Each trophy adds 2% cash; the header shows the total bonus.
--   * DAILY: the 7-day streak strip (Rewards.Daily) from State.data.daily. Claimability mirrors
--     RewardService.dailyState: UTC days from os.time() (the server clock is used instead when the
--     device clock is more than two minutes off). CLAIM calls Net.func("ClaimDaily"). After a
--     missed day the panel offers the Save My Streak product before the streak resets.
--   * GIFTS: Rewards.Playtime timers from State.data.joinedAt (server time) and
--     State.data.playtimeClaimed. CLAIM calls Net.func("ClaimPlaytime"):InvokeServer(index).
--   * The REWARDS top-bar button shows a badge while anything can be claimed: TopBar.setBadge
--     with the count, or our own dot on the button when TopBar has no setBadge. The count is also
--     published as the LocalPlayer attribute "RewardsClaimable" (number).
--   * The window fits the free part of the screen like the shop: never over the tachometer, the
--     touch drive controls or the timing tower; race entrants cannot open it during their race.
--
-- Public API:
--   Rewards.init()
--   Rewards.open(tab: Tab?), Rewards.close(), Rewards.toggle(), Rewards.isOpen(): boolean
--   Rewards.claimable(): number      daily (0/1) + playtime gifts ready now
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local RewardsConfig = require(Shared.Config.Rewards)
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
local TOUCH_DRIVE_TOP = 0.6 -- the touch steering and toolbar sit below this fraction of the screen
local TACH_W, TACH_H = 432, 330
-- DriveInput's touch pedal cluster (DriveTouch.Root.Right): right edge, bottom at 62 % of the
-- screen height, so it reaches well above the bottom 40 %. Used when it cannot be measured.
local PEDALS_W, PEDALS_H, PEDALS_RIGHT, PEDALS_BOTTOM = 350, 230, 24, 0.62
local BLEED = 240 -- the backdrop reaches past the device safe area (notches) by this much
local TOAST_DISPLAY_ORDER = 13 -- above every panel (Tablet is 12), below Celebrate (14)

local HEADER_H = 64
local PAD = 16
local GAP = 12
local BUTTON_H = 48
local SCROLL_ROOM = 10
local HEAD_H = 76
local TROPHY_H = 100
local TROPHY_MIN_W = 250
local GIFT_H = 172
local GIFT_MIN_W = 176
local STRIP_H = 150
local STRIP_H_COMPACT = 126 -- day tile height when the strip wraps onto two rows
local STRIP_GAP = 8
local DAY_MIN_W = 76 -- narrower than this, the seven days wrap onto two rows (4 + 3)
local OFFER_H = 68
local OFFER_TALL_H = 128 -- narrow windows: the SAVE STREAK button goes below the text
local OFFER_NARROW_W = 560

local DAY = 86400
local CLOCK_TOLERANCE = 120 -- seconds the device clock may drift before the server clock is used
local GIFT_MIN_CASH = 50 -- mirrors RewardService: a playtime gift pays at least this much
local GIFT_SLACK = 1 -- seconds added to each gift timer so the server clock has surely passed it
local GIFT_SPACING = 0.6 -- RewardService accepts one ClaimPlaytime per 0.5 s per player
local TOAST_SECONDS = 2.8
local BADGE_SCAN_DELAYS = { 1, 3, 8 }

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local PULSE = TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
local BACKDROP_ALPHA = 0.45
local TAB_HOVER = Color3.fromRGB(215, 218, 230)

local TIER_COLORS: { [string]: Color3 } = {
	Bronze = Color3.fromRGB(214, 138, 74),
	Silver = Color3.fromRGB(196, 202, 214),
	Gold = C.Gold,
}
local MONTHS = { "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" }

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

local function towerShown(): boolean
	local s = raceState()
	return s == Races.States.Racing or s == Races.States.Finishing
end

local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	local mine = player:GetAttribute("RaceEntered")
	return id ~= nil and mine == id and LOCKED_STATES[raceState()] == true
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

-- UTC seconds: os.time(), unless the device clock disagrees with the server by minutes.
local function utcNow(): number
	local t = os.time()
	local server = workspace:GetServerTimeNow()
	if math.abs(server - t) > CLOCK_TOLERANCE then
		return math.floor(server)
	end
	return t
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

local function claimableCount(): number
	if not synced() then
		return 0
	end
	local n = if dailyState().can then 1 else 0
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

-- Count shown on a locked trophy's bar. Season trophies count seasons (rebirths + 1), which is
-- how their text ("Reach Season 4") and the top bar number them.
local function trophyCountText(t: Trophy, value: number): string
	if t.stat == "rebirths" then
		return ("SEASON %d / %d"):format(math.min(value, t.goal) + 1, t.goal + 1)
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
	stroke: UIStroke,
	medal: Frame,
	ink: { Frame },
	barBg: Frame,
	fill: Frame,
	count: TextLabel,
	status: TextLabel,
}

type DayTile = { root: Frame, stroke: UIStroke, value: TextLabel, extra: TextLabel, foot: Frame, footText: TextLabel }

type GiftTile = {
	root: Frame,
	value: TextLabel,
	boost: TextLabel,
	fill: Frame,
	button: TextButton,
}

type ToastUi = { gui: ScreenGui, panel: Frame, text: TextLabel, scale: UIScale, stripe: Frame? }

type Ui = {
	gui: ScreenGui,
	backdrop: TextButton,
	holder: Frame,
	fitScale: UIScale,
	popScale: UIScale,
	titleBlock: Frame,
	spacer: Frame,
	tabButtons: { [Tab]: TextButton },
	tabLines: { [Tab]: Frame },
	tabDots: { [Tab]: Frame },
	pages: { [Tab]: ScrollingFrame },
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

local function sizeLimit(t: TextLabel, max: number, min: number)
	t.TextScaled = true
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = max
	c.MinTextSize = min
	c.Parent = t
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
	sf.ScrollBarImageColor3 = C.Line
	sf.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	sf.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	sf.Selectable = false
	sf.Visible = false
	sf.ZIndex = 2
	sf.Parent = parent
	Kit.list(sf, GAP)
	local pad = Instance.new("UIPadding")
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

local function progressBar(parent: Instance, name: string): (Frame, Frame)
	local bg = box(parent, name, C.Carbon, 4)
	bg.ZIndex = 3
	local fill = box(bg, "Fill", C.Gold, 4)
	fill.Size = UDim2.fromScale(0, 1)
	fill.ZIndex = 4
	return bg, fill
end

local function setFill(fill: Frame, fraction: number)
	local f = math.clamp(fraction, 0, 1)
	fill.Size = UDim2.fromScale(f, 1)
	fill.Visible = f > 0
end

-- Head block: caption + big value on the left, explanation on the right.
local function headBlock(parent: Instance, caption: string, info: string, order: number): TextLabel
	local f = Kit.frame({ Name = "Head", Size = UDim2.new(1, 0, 0, HEAD_H), Color = C.PanelLight, Radius = 10, LayoutOrder = order, Parent = parent })
	f.BackgroundTransparency = 0.25
	local cap = label(f, "Caption", caption, Kit.Fonts.Black, 11, C.SubText)
	cap.Position = UDim2.fromOffset(16, 12)
	cap.Size = UDim2.fromOffset(170, 14)
	local value = label(f, "Value", "", Kit.Fonts.Number, 30)
	value.Position = UDim2.fromOffset(16, 28)
	value.Size = UDim2.fromOffset(170, 36)
	value.TextTruncate = Enum.TextTruncate.AtEnd
	local text = label(f, "Info", info, Kit.Fonts.Regular, 14, C.SubText)
	text.Position = UDim2.fromOffset(196, 10)
	text.Size = UDim2.new(1, -212, 1, -20)
	text.TextWrapped = true
	sizeLimit(text, 14, 10)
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
	local root = Kit.frame({ Name = "Trophy_" .. t.id, Color = C.Panel, Radius = 10, LayoutOrder = order, ZIndex = 2, Parent = parent })
	Kit.gradient(root, Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 210), 90)
	local stroke = Kit.stroke(root, C.Line, 1, 0.35)
	local medalSize = 56
	local medal = Kit.frame({
		Name = "Medal",
		Size = UDim2.fromOffset(medalSize, medalSize),
		Position = UDim2.fromOffset(14, math.floor((TROPHY_H - medalSize) / 2)),
		Color = tier,
		Radius = medalSize // 2,
		ZIndex = 3,
		Parent = root,
	})
	Kit.gradient(medal, Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 160), 135)
	local ink = cup(medal, medalSize, C.Carbon)
	local tierLabel = label(root, "Tier", string.upper(t.tier), Kit.Fonts.Black, 11, tier)
	tierLabel.AnchorPoint = Vector2.new(1, 0)
	tierLabel.Position = UDim2.new(1, -14, 0, 14)
	tierLabel.Size = UDim2.fromOffset(60, 16)
	tierLabel.TextXAlignment = Enum.TextXAlignment.Right
	-- name shrinks rather than cuts ("Grand Prix Host" on a 250 px card); the description gets two
	-- lines, so "Finish a Grand Prix in the top three." is never cut off either
	local name = label(root, "Name", t.name, Kit.Fonts.Bold, 17)
	name.Position = UDim2.fromOffset(84, 12)
	name.Size = UDim2.new(1, -84 - 76, 0, 22)
	sizeLimit(name, 17, 12)
	local desc = label(root, "Desc", t.desc, Kit.Fonts.Regular, 13, C.SubText)
	desc.Position = UDim2.fromOffset(84, 34)
	desc.Size = UDim2.new(1, -98, 0, 28)
	desc.TextWrapped = true
	desc.TextYAlignment = Enum.TextYAlignment.Top
	desc.TextTruncate = Enum.TextTruncate.AtEnd
	local barBg, fill = progressBar(root, "Progress")
	barBg.Position = UDim2.fromOffset(84, 76)
	barBg.Size = UDim2.new(1, -84 - 14 - 96, 0, 8)
	fill.BackgroundColor3 = tier
	local count = label(root, "Count", "", Kit.Fonts.NumberMedium, 14, C.Text)
	count.AnchorPoint = Vector2.new(1, 0)
	count.Position = UDim2.new(1, -14, 0, 70)
	count.Size = UDim2.fromOffset(88, 20)
	count.TextXAlignment = Enum.TextXAlignment.Right
	sizeLimit(count, 14, 9)
	local status = label(root, "Status", "", Kit.Fonts.Black, 12, C.SubText)
	status.Position = UDim2.fromOffset(84, 68)
	status.Size = UDim2.new(1, -98, 0, 22)
	status.TextTruncate = Enum.TextTruncate.AtEnd
	return { trophy = t, root = root, stroke = stroke, medal = medal, ink = ink, barBg = barBg, fill = fill, count = count, status = status }
end

local function buildDayTile(parent: Instance, day: number): DayTile
	-- sized by the strip's UIGridLayout (applyLayout)
	local root = Kit.frame({ Name = "Day" .. day, Color = C.PanelLight, Radius = 10, LayoutOrder = day, ZIndex = 2, Parent = parent })
	local stroke = Kit.stroke(root, C.Line, 1, 0.35)
	local cap = label(root, "Caption", ("DAY %d"):format(day), Kit.Fonts.Black, 12, C.SubText)
	cap.Position = UDim2.fromOffset(4, 12)
	cap.Size = UDim2.new(1, -8, 0, 16)
	cap.TextXAlignment = Enum.TextXAlignment.Center
	sizeLimit(cap, 12, 9)
	local value = label(root, "Value", "", Kit.Fonts.Number, 22, C.Cash)
	value.Position = UDim2.fromOffset(4, 40)
	value.Size = UDim2.new(1, -8, 0, 28)
	value.TextXAlignment = Enum.TextXAlignment.Center
	sizeLimit(value, 22, 10)
	local extra = label(root, "Extra", "", Kit.Fonts.SemiBold, 12, C.Purple)
	extra.Position = UDim2.fromOffset(4, 72)
	extra.Size = UDim2.new(1, -8, 0, 16)
	extra.TextXAlignment = Enum.TextXAlignment.Center
	sizeLimit(extra, 12, 8)
	local foot = box(root, "Foot", C.Green, 6)
	foot.AnchorPoint = Vector2.new(0.5, 1)
	foot.Position = UDim2.new(0.5, 0, 1, -10)
	foot.Size = UDim2.new(1, -16, 0, 24)
	foot.ZIndex = 3
	foot.Visible = false
	local footText = label(foot, "Text", "", Kit.Fonts.Black, 11, C.Carbon)
	footText.Size = UDim2.new(1, -6, 1, 0)
	footText.Position = UDim2.fromOffset(3, 0)
	footText.TextXAlignment = Enum.TextXAlignment.Center
	sizeLimit(footText, 11, 7)
	footText.ZIndex = 4
	return { root = root, stroke = stroke, value = value, extra = extra, foot = foot, footText = footText }
end

local function buildGiftTile(parent: Instance, index: number, onClaim: () -> ()): GiftTile
	local gift = RewardsConfig.Playtime[index]
	local root = Kit.frame({ Name = "Gift" .. index, Color = C.Panel, Radius = 10, LayoutOrder = index, ZIndex = 2, Parent = parent })
	Kit.gradient(root, Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 210), 90)
	Kit.stroke(root, C.Line, 1, 0.35)
	local title = label(root, "Title", ("%d MIN"):format(gift.minute), Kit.Fonts.Black, 16)
	title.Position = UDim2.fromOffset(14, 12)
	title.Size = UDim2.new(1, -90, 0, 22)
	local tag = label(root, "Tag", ("GIFT %d"):format(index), Kit.Fonts.Black, 11, C.SubText)
	tag.AnchorPoint = Vector2.new(1, 0)
	tag.Position = UDim2.new(1, -14, 0, 15)
	tag.Size = UDim2.fromOffset(70, 16)
	tag.TextXAlignment = Enum.TextXAlignment.Right
	local value = label(root, "Value", "", Kit.Fonts.Number, 22, C.Cash)
	value.Position = UDim2.fromOffset(14, 38)
	value.Size = UDim2.new(1, -28, 0, 28)
	value.TextTruncate = Enum.TextTruncate.AtEnd
	local boost = label(root, "Boost", "", Kit.Fonts.SemiBold, 12, C.Purple)
	boost.Position = UDim2.fromOffset(14, 66)
	boost.Size = UDim2.new(1, -28, 0, 16)
	local bg, fill = progressBar(root, "Progress")
	bg.Position = UDim2.fromOffset(14, 90)
	bg.Size = UDim2.new(1, -28, 0, 8)
	fill.BackgroundColor3 = C.Green
	local button = Kit.button({
		Name = "Claim",
		Text = "CLAIM",
		Size = UDim2.new(1, -28, 0, BUTTON_H),
		Position = UDim2.new(0, 14, 1, -(14 + BUTTON_H)),
		Color = C.Green,
		TextSize = 18,
		Radius = 8,
		ZIndex = 4,
		OnClick = onClaim,
		Parent = root,
	})
	return { root = root, value = value, boost = boost, fill = fill, button = button }
end

local function closeGlyph(button: TextButton)
	for i, rot in { 45, -45 } do
		local bar = box(button, "X" .. i, C.Text, 1)
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = UDim2.fromScale(0.5, 0.5)
		bar.Size = UDim2.fromOffset(20, 3)
		bar.Rotation = rot
		bar.ZIndex = button.ZIndex + 1
	end
end

local function makeDot(parent: GuiObject, size: number): Frame
	local dot = box(parent, "NotifyDot", C.Red, size // 2)
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Size = UDim2.fromOffset(size, size)
	dot.ZIndex = parent.ZIndex + 5
	dot.Visible = false
	Kit.stroke(dot, Color3.new(1, 1, 1), 2, 0)
	return dot
end

-- Toasts live in their own ScreenGui above every panel, so a toast is never drawn underneath an
-- open window (the shop, the HQ tablet).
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
	holder.AnchorPoint = Vector2.new(0.5, 0)
	holder.Position = UDim2.new(0.5, 0, 0, TOP_RESERVE)
	holder.Size = UDim2.fromOffset(0, 44)
	holder.AutomaticSize = Enum.AutomaticSize.X
	holder.ZIndex = 20
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	local panel = Kit.panel({ Name = "Toast", Size = UDim2.fromOffset(0, 44), Radius = 8, ZIndex = 20, Parent = holder })
	panel.AutomaticSize = Enum.AutomaticSize.X
	panel.Visible = false
	Kit.padding(panel, 20, 0)
	local text = Kit.text({
		Name = "Text",
		Font = Kit.Fonts.SemiBold,
		TextSize = 16,
		Size = UDim2.fromScale(0, 1),
		AutoX = true,
		ZIndex = 21,
		Parent = panel,
	})
	local found = panel:FindFirstChild("AccentStripe")
	local stripe: Frame? = nil
	if found and found:IsA("Frame") then
		stripe = found
		-- the panel's UIPadding also moves the stripe: pull it back to the edge, clear of the text
		found.Position = UDim2.fromOffset(-14, 8)
	end
	return { gui = gui, panel = panel, text = text, scale = scale, stripe = stripe }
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
	if t.stripe then
		t.stripe.BackgroundColor3 = if kind == "Bad" then C.Red elseif kind == "Good" then C.Green else C.Gold
	end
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

local function styleButton(b: TextButton, mode: string, text: string)
	setText(b, text)
	if mode == "Done" then
		b.BackgroundColor3 = C.PanelLight
		b.TextColor3 = C.Green
		b.Active = false
	elseif mode == "Wait" then
		b.BackgroundColor3 = C.Disabled
		b.TextColor3 = C.SubText
		b.Active = false
	elseif mode == "Robux" then
		b.BackgroundColor3 = C.Robux
		b.TextColor3 = C.Text
		b.Active = true
	else
		b.BackgroundColor3 = C.Green
		b.TextColor3 = C.Text
		b.Active = true
	end
end

local function refreshTrophies(u: Ui)
	local trophies = State.get("trophies")
	local earned = 0
	for _, card in u.trophyCards do
		local t = card.trophy
		local tier = TIER_COLORS[t.tier] or C.Gold
		local at = if type(trophies) == "table" then trophies[t.id] else nil
		local has = at ~= nil and at ~= false
		if has then
			earned += 1
			card.medal.BackgroundColor3 = tier
			card.medal.BackgroundTransparency = 0
			for _, f in card.ink do
				f.BackgroundColor3 = C.Carbon
				f.BackgroundTransparency = 0
			end
			card.stroke.Color = tier
			card.stroke.Transparency = 0.45
			card.barBg.Visible = false
			card.count.Visible = false
			local when = num(at)
			local date = if when and when > 0 then dateText(when) else ""
			setText(card.status, if date ~= "" then "EARNED " .. date else "EARNED")
			card.status.TextColor3 = tier
			card.status.Visible = true
		else
			card.medal.BackgroundColor3 = C.Disabled
			card.medal.BackgroundTransparency = 0.2
			for _, f in card.ink do
				f.BackgroundColor3 = C.SubText
				f.BackgroundTransparency = 0.45
			end
			card.stroke.Color = C.Line
			card.stroke.Transparency = 0.35
			local value = trophyStat(t.stat)
			if value then
				card.barBg.Visible = true
				card.count.Visible = true
				card.status.Visible = false
				setFill(card.fill, value / math.max(1, t.goal))
				setText(card.count, trophyCountText(t, value))
			else
				card.barBg.Visible = false
				card.count.Visible = false
				setText(card.status, "LOCKED")
				card.status.TextColor3 = C.SubText
				card.status.Visible = true
			end
		end
	end
	local total = #u.trophyCards
	setText(u.earnedValue, ("%d / %d"):format(earned, total))
	setFill(u.earnedFill, earned / math.max(1, total))
	setText(u.bonusValue, ("+%d%%"):format(earned * Economy.TROPHY_BONUS))
end

-- The streak offer: text left and button right, or (narrow windows) the button under the text.
local function layoutOffer(u: Ui, withButton: boolean)
	local stacked = withButton and offerNarrow
	u.offer.Size = UDim2.new(1, 0, 0, if stacked then OFFER_TALL_H else OFFER_H)
	u.offerButton.Visible = withButton
	if stacked then
		u.offerText.Size = UDim2.new(1, -32, 0, OFFER_TALL_H - BUTTON_H - 28)
		u.offerButton.AnchorPoint = Vector2.new(0.5, 1)
		u.offerButton.Position = UDim2.new(0.5, 0, 1, -10)
		u.offerButton.Size = UDim2.new(1, -24, 0, BUTTON_H)
	else
		u.offerText.Size = UDim2.new(1, if withButton then -240 else -32, 1, -16)
		u.offerButton.AnchorPoint = Vector2.new(1, 0.5)
		u.offerButton.Position = UDim2.new(1, -12, 0.5, 0)
		u.offerButton.Size = UDim2.fromOffset(208, BUTTON_H)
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
	local accent = teamAccent()
	for day, tile in u.days do
		local cash, boostMinutes = dailyReward(day)
		setText(tile.value, Format.cash(cash))
		setText(tile.extra, if boostMinutes then ("+%d MIN 2x"):format(boostMinutes) else "")
		if day < idx then
			tile.root.BackgroundColor3 = C.Panel
			tile.value.TextColor3 = C.SubText
			tile.stroke.Color = C.Line
			tile.stroke.Thickness = 1
			tile.foot.BackgroundColor3 = C.Green
			setText(tile.footText, "CLAIMED")
			tile.footText.TextColor3 = C.Carbon
			tile.foot.Visible = true
		elseif day == idx then
			tile.root.BackgroundColor3 = C.PanelLight
			tile.value.TextColor3 = C.Cash
			tile.stroke.Color = if info.can then accent else C.Green
			tile.stroke.Thickness = 2
			tile.foot.BackgroundColor3 = if info.can then accent else C.Green
			setText(tile.footText, if info.can then "TODAY" else "CLAIMED")
			tile.footText.TextColor3 = if luminance(tile.foot.BackgroundColor3) > 0.5 then C.Carbon else C.Text
			tile.foot.Visible = true
		else
			tile.root.BackgroundColor3 = C.PanelLight
			tile.value.TextColor3 = C.Cash
			tile.stroke.Color = C.Line
			tile.stroke.Thickness = 1
			tile.foot.Visible = false
		end
	end
	if dailyBusy then
		styleButton(u.claimDaily, "Wait", "CLAIMING...")
	elseif info.can then
		styleButton(u.claimDaily, "Claim", ("CLAIM DAY %d"):format(info.streak))
	else
		local left = (info.today + 1) * DAY - utcNow()
		styleButton(u.claimDaily, "Wait", "NEXT REWARD IN " .. Format.duration(left))
	end
	if info.saveOffer then
		u.offer.Visible = true
		setText(u.offerText, ("You missed yesterday. Save your %d-day streak before you claim, or it starts again from day 1."):format(info.lastStreak))
		layoutOffer(u, true)
		styleButton(u.offerButton, "Robux", "SAVE STREAK  " .. Shop.priceText(STREAK_SAVE_KEY))
	elseif info.saved then
		u.offer.Visible = true
		setText(u.offerText, "Streak protected: one missed day will not break it.")
		layoutOffer(u, false)
	else
		u.offer.Visible = false
	end
end

local function refreshGifts(u: Ui)
	local elapsed = sessionSeconds()
	local known = State.get("joinedAt") ~= nil
	setText(u.sessionValue, if known then Format.duration(elapsed) else "--")
	local rate = incomeRate()
	for i, tile in u.gifts do
		local gift = RewardsConfig.Playtime[i]
		setText(tile.value, Format.cash(math.max(GIFT_MIN_CASH, rate * gift.seconds)))
		setText(tile.boost, if gift.boostMinutes then ("+%d MIN 2x CASH"):format(gift.boostMinutes) else "")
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
		local dailyReady = synced() and dailyState().can
		u.tabDots.Daily.Visible = dailyReady
		u.tabDots.Gifts.Visible = n - (if dailyReady then 1 else 0) > 0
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
	u.titleBlock.Visible = w >= 560
	u.spacer.Visible = u.titleBlock.Visible
	local contentW = w - 2 * PAD - SCROLL_ROOM
	local function cells(g: UIGridLayout, minW: number, cellH: number)
		local cols = math.max(1, math.floor((contentW + GAP) / (minW + GAP)))
		g.CellSize = UDim2.fromOffset(math.floor((contentW - GAP * (cols - 1)) / cols), cellH)
	end
	cells(u.trophyGrid, TROPHY_MIN_W, TROPHY_H)
	cells(u.giftGrid, GIFT_MIN_W, GIFT_H)
	u.earnedBarBg.Visible = contentW >= 540
	-- the seven days sit in one row when they fit, else 4 + 3
	local days = #u.days
	local oneRow = contentW >= days * DAY_MIN_W + (days - 1) * STRIP_GAP
	local dayCols = if oneRow then days else math.ceil(days / 2)
	u.stripGrid.CellSize = UDim2.fromOffset(math.floor((contentW - STRIP_GAP * (dayCols - 1)) / dayCols), if oneRow then STRIP_H else STRIP_H_COMPACT)
	local narrow = contentW < OFFER_NARROW_W
	if narrow ~= offerNarrow then
		offerNarrow = narrow
		if isOpen and currentTab == "Daily" then
			refreshDaily(u)
		end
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
	local s = math.clamp(math.min(size.X / 1600, size.Y / 920), 0.42, 1)
	if touchDevice() then
		s = math.max(0.3, math.min(s, (size.Y * 0.36 - MARGIN) / TACH_H))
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

local function computeFit(u: Ui): Fit?
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return nil
	end
	local origin = u.gui.AbsolutePosition
	local left, top, right, bottom = MARGIN, TOP_RESERVE, size.X - MARGIN, size.Y - MARGIN
	local clear = true
	if towerShown() then
		clear = false
		local tower = hudFrame("RaceHud", "TimingTower")
		local towerRight = if tower then tower.AbsolutePosition.X - origin.X + tower.AbsoluteSize.X else 16 + 284 * 0.75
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
	u.fitScale.Scale = fit.scale
	u.holder.Position = UDim2.fromOffset(math.floor(fit.centre.X), math.floor(fit.centre.Y))
	u.holder.Size = UDim2.fromOffset(fit.size.X, fit.size.Y)
	applyLayout(u, fit.size.X, fit.size.Y)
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
		u.toast.scale.Scale = baseScale(size)
	end
end

------------------------------------------------------------------------------------------------
-- Top bar (registered in the background; may stay nil)

local topBar: any = nil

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
		u.tabButtons[name].TextColor3 = if on then C.Text else C.SubText
		u.tabLines[name].Visible = on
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
		if dailyState().can then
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

local function tabButton(parent: Instance, text: string, order: number, accents: { GuiObject }, selected: () -> boolean, onClick: () -> ()): (TextButton, Frame, Frame)
	local b = Instance.new("TextButton")
	b.Name = "Tab_" .. text
	b.Text = text
	b.FontFace = Kit.Fonts.Black
	b.TextSize = 16
	b.TextColor3 = C.SubText
	b.BackgroundTransparency = 1
	b.AutoButtonColor = false
	b.BorderSizePixel = 0
	b.AutomaticSize = Enum.AutomaticSize.X
	b.Size = UDim2.fromOffset(0, BUTTON_H)
	b.LayoutOrder = order
	b.ZIndex = 4
	b.Parent = parent
	Kit.padding(b, 12, 0)
	local line = box(b, "Underline", teamAccent(), 2)
	line.AnchorPoint = Vector2.new(0.5, 1)
	line.Position = UDim2.new(0.5, 0, 1, -4)
	line.Size = UDim2.new(1, 0, 0, 3)
	line.ZIndex = 5
	line.Visible = false
	table.insert(accents, line)
	local dot = makeDot(b, 10)
	dot.Position = UDim2.new(1, 4, 0, 12)
	b.MouseEnter:Connect(function()
		if not selected() then
			TweenService:Create(b, QUICK, { TextColor3 = TAB_HOVER }):Play()
		end
	end)
	b.MouseLeave:Connect(function()
		TweenService:Create(b, QUICK, { TextColor3 = if selected() then C.Text else C.SubText }):Play()
	end)
	b.Activated:Connect(function()
		Kit.playClick()
		onClick()
	end)
	return b, line, dot
end

local function build(): Ui
	local accents: { GuiObject } = {}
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

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromOffset(MAX_W, MAX_H)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Name = "FitScale"
	fitScale.Parent = holder

	local window = Kit.panel({ Name = "Window", Size = UDim2.fromScale(1, 1), Radius = 12, ZIndex = 2, Accent = teamAccent(), Parent = holder })
	window.Active = true
	local stripe = window:FindFirstChild("AccentStripe")
	if stripe and stripe:IsA("Frame") then
		table.insert(accents, stripe)
	end
	local popScaleInst = Instance.new("UIScale")
	popScaleInst.Name = "PopScale"
	popScaleInst.Parent = window

	-- Header ------------------------------------------------------------------------------------
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.ZIndex = 3
	header.Parent = window
	local bar = Instance.new("Frame")
	bar.Name = "Bar"
	bar.BackgroundTransparency = 1
	bar.Position = UDim2.fromOffset(22, 0)
	bar.Size = UDim2.new(1, -(22 + BUTTON_H + 20), 1, 0)
	bar.ZIndex = 3
	bar.Parent = header
	local barList = Kit.list(bar, 4, true)
	barList.VerticalAlignment = Enum.VerticalAlignment.Center

	local titleBlock = Instance.new("Frame")
	titleBlock.Name = "TitleBlock"
	titleBlock.BackgroundTransparency = 1
	titleBlock.AutomaticSize = Enum.AutomaticSize.X
	titleBlock.Size = UDim2.fromOffset(0, HEADER_H)
	titleBlock.LayoutOrder = 1
	titleBlock.Parent = bar
	local title = label(titleBlock, "Title", "REWARDS", Kit.Fonts.BlackItalic, 30, C.Text)
	title.Position = UDim2.fromOffset(0, 8)
	title.Size = UDim2.fromOffset(0, 32)
	title.AutomaticSize = Enum.AutomaticSize.X
	local sub = label(titleBlock, "Sub", "TROPHIES, STREAK AND GIFTS", Kit.Fonts.Black, 11, C.SubText)
	sub.Position = UDim2.fromOffset(0, 40)
	sub.Size = UDim2.fromOffset(0, 14)
	sub.AutomaticSize = Enum.AutomaticSize.X
	local spacer = Instance.new("Frame")
	spacer.Name = "Spacer"
	spacer.BackgroundTransparency = 1
	spacer.Size = UDim2.fromOffset(18, 10)
	spacer.LayoutOrder = 2
	spacer.Parent = bar

	local tabButtons: { [Tab]: TextButton } = {}
	local tabLines: { [Tab]: Frame } = {}
	local tabDots: { [Tab]: Frame } = {}
	local tabDefs: { { tab: Tab, text: string } } = {
		{ tab = "Trophies", text = "TROPHIES" },
		{ tab = "Daily", text = "DAILY" },
		{ tab = "Gifts", text = "GIFTS" },
	}
	for i, def in tabDefs do
		local b, line, dot = tabButton(bar, def.text, 2 + i, accents, function()
			return currentTab == def.tab
		end, function()
			selectTab(def.tab)
		end)
		tabButtons[def.tab] = b
		tabLines[def.tab] = line
		tabDots[def.tab] = dot
	end

	local close = Kit.button({
		Name = "Close",
		Text = "",
		Size = UDim2.fromOffset(BUTTON_H, BUTTON_H),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Color = C.PanelLight,
		Radius = 8,
		ZIndex = 4,
		OnClick = function()
			Rewards.close()
		end,
		Parent = header,
	})
	closeGlyph(close)

	local divider = box(window, "Divider", C.Line)
	divider.Position = UDim2.fromOffset(14, HEADER_H)
	divider.Size = UDim2.new(1, -28, 0, 1)
	divider.BackgroundTransparency = 0.3

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(PAD, HEADER_H + 1 + PAD)
	body.Size = UDim2.new(1, -2 * PAD, 1, -(HEADER_H + 1 + 2 * PAD))
	body.ZIndex = 2
	body.Parent = window

	local trophiesPage = makePage(body, "Trophies")
	local dailyPage = makePage(body, "Daily")
	local giftsPage = makePage(body, "Gifts")

	-- TROPHIES ------------------------------------------------------------------------------------
	local summary = Kit.frame({ Name = "Summary", Size = UDim2.new(1, 0, 0, HEAD_H), Color = C.PanelLight, Radius = 10, LayoutOrder = 1, Parent = trophiesPage })
	summary.BackgroundTransparency = 0.25
	local earnedCap = label(summary, "Caption", "TROPHIES EARNED", Kit.Fonts.Black, 11, C.SubText)
	earnedCap.Position = UDim2.fromOffset(16, 12)
	earnedCap.Size = UDim2.fromOffset(170, 14)
	local earnedValue = label(summary, "Value", "", Kit.Fonts.Number, 30)
	earnedValue.Position = UDim2.fromOffset(16, 28)
	earnedValue.Size = UDim2.fromOffset(150, 36)
	local earnedBarBg, earnedFill = progressBar(summary, "Progress")
	earnedBarBg.Position = UDim2.fromOffset(176, 41)
	earnedBarBg.Size = UDim2.new(1, -176 - 230, 0, 10)
	local bonusValue = label(summary, "Bonus", "", Kit.Fonts.Number, 28, C.Gold)
	bonusValue.AnchorPoint = Vector2.new(1, 0)
	bonusValue.Position = UDim2.new(1, -16, 0, 10)
	bonusValue.Size = UDim2.fromOffset(200, 34)
	bonusValue.TextXAlignment = Enum.TextXAlignment.Right
	local bonusCap = label(summary, "BonusCaption", ("CASH BONUS, %d%% PER TROPHY"):format(Economy.TROPHY_BONUS), Kit.Fonts.Black, 11, C.SubText)
	bonusCap.AnchorPoint = Vector2.new(1, 0)
	bonusCap.Position = UDim2.new(1, -16, 0, 46)
	bonusCap.Size = UDim2.fromOffset(200, 16)
	bonusCap.TextXAlignment = Enum.TextXAlignment.Right
	sizeLimit(bonusCap, 11, 8)

	local trophyFrame, trophyGrid = makeGrid(trophiesPage, "Grid", 2, TROPHY_MIN_W, TROPHY_H)
	local trophyCards: { TrophyCard } = {}
	for i, t in RewardsConfig.Trophies do
		table.insert(trophyCards, buildTrophyCard(trophyFrame, i, t))
	end

	-- DAILY ---------------------------------------------------------------------------------------
	local streakValue = headBlock(dailyPage, "DAILY STREAK", "Claim once a day. Rewards grow for seven days, then the cycle starts again. A new day begins at midnight UTC.", 1)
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
		TextSize = 20,
		Radius = 10,
		ZIndex = 4,
		OnClick = function()
			task.spawn(claimDaily)
		end,
		Parent = claimRow,
	})
	local claimLimit = Instance.new("UISizeConstraint")
	claimLimit.MaxSize = Vector2.new(360, math.huge)
	claimLimit.Parent = claimDailyButton

	local offer = Kit.panel({ Name = "Offer", Size = UDim2.new(1, 0, 0, OFFER_H), Color = C.PanelLight, Radius = 10, LayoutOrder = 4, Accent = C.Gold, Parent = dailyPage })
	offer.Visible = false
	local offerText = label(offer, "Text", "", Kit.Fonts.SemiBold, 14, C.Text)
	offerText.Position = UDim2.fromOffset(18, 8)
	offerText.Size = UDim2.new(1, -240, 1, -16)
	offerText.TextWrapped = true
	sizeLimit(offerText, 14, 9)
	local offerButton = Kit.button({
		Name = "SaveStreak",
		Text = "SAVE STREAK",
		Size = UDim2.fromOffset(208, BUTTON_H),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Color = C.Robux,
		TextSize = 16,
		Radius = 8,
		ZIndex = 4,
		OnClick = function()
			Shop.prompt(STREAK_SAVE_KEY)
		end,
		Parent = offer,
	})

	-- GIFTS ---------------------------------------------------------------------------------------
	local sessionValue = headBlock(giftsPage, "SESSION TIME", "Stay on this server to unlock gifts. The timers start again when you rejoin.", 1)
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
		titleBlock = titleBlock,
		spacer = spacer,
		tabButtons = tabButtons,
		tabLines = tabLines,
		tabDots = tabDots,
		pages = { Trophies = trophiesPage, Daily = dailyPage, Gifts = giftsPage },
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

local TROPHY_KEYS: { [string]: boolean } = { trophies = true, stats = true, race = true, rebirths = true }
local DAILY_KEYS: { [string]: boolean } = { daily = true, incomeRate = true }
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
		if key == "daily" or key == "playtimeClaimed" or key == "joinedAt" then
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

	task.spawn(registerTopBar)
end

return Rewards
