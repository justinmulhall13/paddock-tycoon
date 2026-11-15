--!strict
-- Robux shop: the "big shop" from DESIGN.md (Robux shop) for the Grand Prix update.
--
--   * Featured hero card for the Aero-Formula, the GP car that flies. On wide windows it has its
--     own column beside the tabs; on narrow windows it heads the PASSES tab.
--   * PASSES: every other game pass in Config/Shop (Shop.Passes). Owned passes show OWNED, read
--     from State.data.passes.
--   * BOOSTS & CASH: developer products (Shop.Products) in three groups, each card with a live
--     preview (an income pack at your current income, boost minutes, "x3 next race", the season
--     fee) and what you already hold (active boost, Race Day bonuses ready, prepaid fees, streak
--     protection).
--   * Prices are read live with MarketplaceService:GetProductInfoAsync (pcall, cached, retried at
--     most once a minute after a failure). The config price is the label until then, and stays the
--     label when the id is 0 or the lookup fails. A 0 id is never sent to MarketplaceService; in
--     Studio a toast says the item is not published yet.
--   * The window fits the free part of the screen: it never covers the tachometer (bottom right)
--     while driving, the touch drive controls, or the timing tower (left) while a race runs. Race
--     entrants cannot open it from the grid until the results are cleared.
--
-- Public API:
--   Shop.init()                    builds the UI and registers TopBar.registerButton("SHOP", ...)
--   Shop.open(tab: Tab?)           tab "Passes" (default) or "Products"
--   Shop.close(), Shop.toggle(), Shop.isOpen(): boolean
--   Shop.prompt(key: string)       buy a pass or product by its Config/Shop key (Rewards uses it)
--   Shop.priceText(key: string): string   "R$ 49", the live price once known
--
-- Panels share the LocalPlayer attribute "OpenPanel": opening one sets it to its own name, and
-- every panel closes itself when the attribute changes to another name.
local Players = game:GetService("Players")
local MarketplaceService = game:GetService("MarketplaceService")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShopConfig = require(Shared.Config.Shop)
local Progress = require(Shared.Config.Progress)
local Catalog = require(Shared.Config.Catalog)
local Races = require(Shared.Config.Races)
local Teams = require(Shared.Config.Teams)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Kit)
local State = require(script.Parent.Parent.State)
local DriveController = require(script.Parent.Parent.Controllers.DriveController)

local Shop = {}

type Pass = ShopConfig.Pass
type Product = ShopConfig.Product
type Kind = "Pass" | "Product"
export type Tab = "Passes" | "Products"

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_NAME = "Shop"
local TOPBAR_NAME = "SHOP"
local TOPBAR_ICON = "Cart"
local HERO_KEY = "FlyingCar"
local HERO_ASSET = "AeroFormula" -- ReplicatedStorage.Assets.Vehicles.<asset>

-- Window size in logical pixels (a UIScale maps them to the screen)
local MAX_W, MAX_H = 940, 600
local MIN_W, MIN_H = 360, 300
local SHORT_MIN_H = 220 -- on foot, very short touch screens may take the window down to this
local MARGIN = 16 -- screen edge
local TOP_RESERVE = 68 -- Roblox menu buttons and the top bar
local HUD_GAP = 12 -- clearance kept around the drive HUD and the timing tower
local TOUCH_MIN_SCALE = 0.92 -- 48 px logical buttons stay at least 44 px on touch screens
local MIN_SCALE = 0.55
local TOUCH_DRIVE_TOP = 0.6 -- the touch steering and toolbar sit below this fraction of the screen
local TACH_W, TACH_H = 432, 330 -- DriveHud's tachometer frame before its UIScale
-- DriveInput's touch pedal cluster (DriveTouch.Root.Right): right edge, bottom at 62 % of the
-- screen height, so it reaches well above the bottom 40 %. Used when it cannot be measured.
local PEDALS_W, PEDALS_H, PEDALS_RIGHT, PEDALS_BOTTOM = 350, 230, 24, 0.62
local BLEED = 240 -- the backdrop reaches past the device safe area (notches) by this much
local TOAST_DISPLAY_ORDER = 13 -- above every panel (Tablet is 12), below Celebrate (14)

local HEADER_H = 64
local PAD = 16
local GAP = 12
local BUTTON_H = 48
local CARD_H = 224
local CARD_MIN_W = 236
local HERO_COL_W = 300
local WIDE_W = 820 -- window width from which the hero card gets its own column
local WIDE_BODY_H = 340 -- ... and the body height it needs there
local BANNER_H = 256
local BULLET_H = 22
local NOTE_H = 16
local SCROLL_ROOM = 10 -- scroll bar + padding inside a page

local INCOME_FLOOR = 500 -- mirrors Monetization: an income pack always pays at least this much
local PRICE_RETRY = 60
local PRICE_STAGGER = 0.15
local PENDING_SECONDS = 2.5
local TOAST_SECONDS = 2.8
local SPIN_SPEED = 0.35 -- rad/s, hero car turntable
local CAM_ELEVATION = math.rad(14)
local CAM_FOV = 32
local CAM_MARGIN = 1.08 -- breathing room around the car in the hero viewport
local IS_STUDIO = RunService:IsStudio()

-- Passes that have no implementation anywhere in the game yet. They are not shown or sold until
-- they work; remove a key from this set once its feature ships.
local UNRELEASED: { [string]: boolean } = {}

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local BACKDROP_ALPHA = 0.45
local TAB_HOVER = Color3.fromRGB(215, 218, 230)

-- Copy shown in place of the config text where that text predates the Grand Prix update
-- (drops are gone, the boulevard is now the promenade) or where the hero needs its own words.
local COPY: { [string]: string } = {
	CashX2 = "Double cash from every lap, race and the Team Vault. Forever.",
	VIP = "+20% cash from every lap, race and the Team Vault. Forever.",
}

local HERO = {
	title = "AERO-FORMULA",
	tagline = "THE GP CAR THAT FLIES",
	bullets = {
		"Real GP-1 body on four normal wheels",
		"Lift off anywhere, land on any track",
		"Earns like your best car",
	},
	owned = "Pick it at your HQ tablet, then lift off.",
}

local PRODUCT_GROUPS: { { title: string, kinds: { [string]: boolean } } } = {
	{ title = "INSTANT CASH", kinds = { IncomeMinutes = true } },
	{ title = "2x CASH BOOSTS", kinds = { Boost = true } },
	{ title = "RACE DAY AND EXTRAS", kinds = { RaceBoost = true, SeasonFee = true, StreakSave = true } },
}

local KICKERS: { [string]: string } = {
	IncomeMinutes = "INSTANT CASH",
	Boost = "2x BOOST",
	RaceBoost = "GRAND PRIX",
	SeasonFee = "NEW SEASON",
	StreakSave = "DAILY STREAK",
}

type IconSpec = { glyph: string, color: Color3 }
local ICONS: { [string]: IconSpec } = {
	Wing = { glyph = "AF", color = C.Red },
	X2 = { glyph = "2x", color = C.Cash },
	Crown = { glyph = "VIP", color = C.Gold },
	Car = { glyph = "APX", color = C.Purple },
	Vault = { glyph = "AUTO", color = Color3.fromRGB(20, 184, 166) },
	Flag = { glyph = "", color = Color3.fromRGB(236, 237, 242) }, -- drawn as a chequered flag
	Paint = { glyph = "GOLD", color = C.Gold },
	Spark = { glyph = "NEON", color = Color3.fromRGB(255, 62, 154) },
	Shoe = { glyph = "RUN", color = C.Yellow },
	Cash = { glyph = "$", color = C.Cash },
	Trophy = { glyph = "", color = C.Gold }, -- drawn as a cup
	Flame = { glyph = "SAVE", color = Color3.fromRGB(255, 122, 40) },
}
local DEFAULT_ICON: IconSpec = { glyph = "R$", color = C.Robux }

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

-- The player's team colour, or its secondary when the primary is too dark to read on carbon.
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

-- An entrant between the grid and the end of the results: the race owns the screen.
local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	local mine = player:GetAttribute("RaceEntered")
	return id ~= nil and mine == id and LOCKED_STATES[raceState()] == true
end

local function touchDevice(): boolean
	return UserInputService.TouchEnabled
end

local function ownsPass(key: string): boolean
	local passes = State.get("passes")
	return type(passes) == "table" and passes[key] == true
end

local function robux(n: number): string
	return "R$ " .. Format.commas(n)
end

------------------------------------------------------------------------------------------------
-- Live prices (GetProductInfoAsync, cached per id)

type PriceInfo = { price: number?, forSale: boolean, done: boolean, busy: boolean, retryAt: number }
local prices: { [string]: PriceInfo } = {}
local onPricesChanged: () -> () = function() end

local function priceKey(kind: Kind, id: number): string
	return kind .. ":" .. tostring(id)
end

local function newPriceInfo(): PriceInfo
	return { forSale = true, done = false, busy = false, retryAt = 0 }
end

local function fetchPrice(kind: Kind, id: number)
	if id == 0 then
		return -- never sent to MarketplaceService
	end
	local k = priceKey(kind, id)
	local existing = prices[k]
	if existing and (existing.done or existing.busy or os.clock() < existing.retryAt) then
		return
	end
	local entry = existing or newPriceInfo()
	prices[k] = entry
	entry.busy = true
	local infoType = if kind == "Pass" then Enum.InfoType.GamePass else Enum.InfoType.Product
	local ok, result = pcall(function()
		return MarketplaceService:GetProductInfoAsync(id, infoType)
	end)
	entry.busy = false
	if ok and type(result) == "table" then
		entry.price = num(result.PriceInRobux)
		entry.forSale = result.IsForSale ~= false
		entry.done = true
	else
		entry.retryAt = os.clock() + PRICE_RETRY
		warn(("[Shop] price lookup for %s failed: %s"):format(k, tostring(result)))
	end
	onPricesChanged()
end

-- Looks up every non-zero id once (failures again after PRICE_RETRY). Yields; run in a thread.
local fetchingAll = false
local function fetchAllPrices()
	if fetchingAll then
		return
	end
	fetchingAll = true
	for _, p in ShopConfig.Passes do
		if p.id ~= 0 then
			fetchPrice("Pass", p.id)
			task.wait(PRICE_STAGGER)
		end
	end
	for _, p in ShopConfig.Products do
		if p.id ~= 0 then
			fetchPrice("Product", p.id)
			task.wait(PRICE_STAGGER)
		end
	end
	fetchingAll = false
end

-- Price to show and whether it can be bought: the live price once known, else the config price.
local function priceFor(kind: Kind, id: number, fallback: number): (number, boolean)
	if id ~= 0 then
		local info = prices[priceKey(kind, id)]
		if info and info.done then
			return info.price or fallback, info.forSale
		end
	end
	return fallback, true
end

local function findItem(key: string): (Kind?, number, number, string)
	local pass = ShopConfig.PassByKey[key]
	if pass then
		return "Pass", pass.id, pass.price, pass.name
	end
	local product = ShopConfig.ProductByKey[key]
	if product then
		return "Product", product.id, product.price, product.name
	end
	return nil, 0, 0, ""
end

------------------------------------------------------------------------------------------------
-- UI types

type Card = {
	key: string,
	kind: Kind,
	id: number,
	price: number,
	root: Frame,
	button: TextButton,
	value: TextLabel?,
	caption: TextLabel?,
	chip: Frame?,
	chipText: TextLabel?,
}

type Hero = {
	root: Frame,
	art: Frame,
	viewport: ViewportFrame,
	camera: Camera,
	monogram: TextLabel,
	glow: Frame,
	stroke: UIStroke,
	pill: Frame,
	title: TextLabel,
	tagline: TextLabel,
	bullets: { Frame },
	note: TextLabel,
	button: TextButton,
	model: Model?,
	focus: Vector3,
	extent: Vector3, -- the model's bounding-box size
	aspect: number, -- art width / height, from the last layout
	distance: number,
	angle: number,
}

type ToastUi = { gui: ScreenGui, holder: Frame, panel: Frame, text: TextLabel, scale: UIScale, stripe: Frame? }

type Ui = {
	gui: ScreenGui,
	backdrop: TextButton,
	holder: Frame,
	fitScale: UIScale,
	window: Frame,
	popScale: UIScale,
	titleBlock: Frame,
	spacer: Frame,
	tabButtons: { [Tab]: TextButton },
	tabLines: { [Tab]: Frame },
	pages: { [Tab]: ScrollingFrame },
	heroColumn: Frame,
	pagesFrame: Frame,
	passesPage: ScrollingFrame,
	grids: { UIGridLayout },
	hero: Hero,
	passCards: { Card },
	productCards: { Card },
	incomeNote: TextLabel,
	toast: ToastUi,
	accents: { GuiObject }, -- BackgroundColor3 follows the team accent
	close: TextButton,
}

local ui: Ui? = nil
local isOpen = false
local currentTab: Tab = "Passes"
local layoutW, layoutH = -1, -1
local spinConn: RBXScriptConnection? = nil
local popToken = 0
local toastToken = 0
local backdropShown = false
local pendingUntil: { [string]: number } = {}
local boostEnds = 0 -- os.clock() when the active 2x boost runs out (estimated between patches)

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

local function pill(parent: Instance, name: string, color: Color3, textColor: Color3): (Frame, TextLabel)
	local f = box(parent, name, color, 11)
	f.Size = UDim2.fromOffset(0, 22)
	f.AutomaticSize = Enum.AutomaticSize.X
	f.ZIndex = 4
	Kit.padding(f, 10, 0)
	local t = Kit.text({
		Name = "Text",
		Font = Kit.Fonts.Black,
		TextSize = 12,
		Color = textColor,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(0, 1),
		AutoX = true,
		ZIndex = 5,
		Parent = f,
	})
	return f, t
end

local function chequer(parent: Instance, size: number, ink: Color3)
	local n = 4
	local cell = math.floor(size * 0.6 / n)
	local x0 = math.floor((size - cell * n) / 2)
	for i = 0, n * n - 1 do
		local cx, cy = i % n, i // n
		if (cx + cy) % 2 == 0 then
			local sq = box(parent, "Sq" .. i, ink)
			sq.Position = UDim2.fromOffset(x0 + cx * cell, x0 + cy * cell)
			sq.Size = UDim2.fromOffset(cell, cell)
			sq.ZIndex = 5
		end
	end
end

local function cup(parent: Instance, size: number, ink: Color3)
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
end

local function iconTile(parent: Instance, icon: string, size: number, x: number, y: number): Frame
	local spec = ICONS[icon] or DEFAULT_ICON
	local tile = Kit.frame({
		Name = "Icon",
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromOffset(x, y),
		Color = spec.color,
		Radius = 10,
		ZIndex = 4,
		Parent = parent,
	})
	Kit.gradient(tile, Color3.new(1, 1, 1), Color3.fromRGB(150, 150, 162), 135)
	local ink = if luminance(spec.color) > 0.5 then C.Carbon else C.Text
	if icon == "Flag" then
		chequer(tile, size, C.Carbon)
	elseif icon == "Trophy" then
		cup(tile, size, ink)
	else
		local n = #spec.glyph
		Kit.text({
			Name = "Glyph",
			Text = spec.glyph,
			Font = Kit.Fonts.Black,
			TextSize = if n <= 2 then 26 elseif n == 3 then 19 else 15,
			Color = ink,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 5,
			Parent = tile,
		})
	end
	return tile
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

local function makeGrid(parent: Instance, name: string, order: number): (Frame, UIGridLayout)
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.Size = UDim2.fromScale(1, 0)
	f.AutomaticSize = Enum.AutomaticSize.Y
	f.LayoutOrder = order
	f.Parent = parent
	local g = Instance.new("UIGridLayout")
	g.CellPadding = UDim2.fromOffset(GAP, GAP)
	g.CellSize = UDim2.fromOffset(CARD_MIN_W, CARD_H)
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.Parent = f
	return f, g
end

local function sectionHeader(parent: Instance, text: string, order: number, accents: { GuiObject }): (Frame, TextLabel)
	local f = Instance.new("Frame")
	f.Name = "Section"
	f.BackgroundTransparency = 1
	f.Size = UDim2.new(1, 0, 0, 26)
	f.LayoutOrder = order
	f.Parent = parent
	local bar = box(f, "Bar", teamAccent(), 2)
	bar.Size = UDim2.fromOffset(4, 16)
	bar.Position = UDim2.fromOffset(0, 5)
	table.insert(accents, bar)
	local t = label(f, "Title", text, Kit.Fonts.Black, 15, C.Text)
	t.Position = UDim2.fromOffset(12, 0)
	t.Size = UDim2.fromScale(0.5, 1)
	local note = label(f, "Note", "", Kit.Fonts.SemiBold, 13, C.SubText)
	note.AnchorPoint = Vector2.new(1, 0)
	note.Position = UDim2.fromScale(1, 0)
	note.Size = UDim2.fromScale(0.5, 1)
	note.TextXAlignment = Enum.TextXAlignment.Right
	note.TextTruncate = Enum.TextTruncate.AtEnd
	return f, note
end

local function buildCard(parent: Instance, order: number, kind: Kind, key: string, id: number, price: number, icon: string, title: string, kicker: string, desc: string, preview: boolean): Card
	local root = Kit.frame({ Name = "Card_" .. key, Color = C.Panel, Radius = 10, LayoutOrder = order, ZIndex = 2, Parent = parent })
	Kit.gradient(root, Color3.new(1, 1, 1), Color3.fromRGB(200, 200, 210), 90)
	Kit.stroke(root, C.Line, 1, 0.35)
	local spec = ICONS[icon] or DEFAULT_ICON
	local top = box(root, "TopLine", spec.color, 2)
	top.Size = UDim2.new(1, -24, 0, 3)
	top.Position = UDim2.fromOffset(12, 0)
	top.ZIndex = 3
	iconTile(root, icon, 52, 14, 14)
	local name = label(root, "Title", title, Kit.Fonts.Bold, 18)
	name.Position = UDim2.fromOffset(78, 14)
	name.Size = UDim2.new(1, -92, 0, 24)
	-- shrinks rather than cuts long names ("Auto-Collect Vault") on the narrowest cards
	name.TextScaled = true
	local nameLimit = Instance.new("UITextSizeConstraint")
	nameLimit.MaxTextSize = 18
	nameLimit.MinTextSize = 13
	nameLimit.Parent = name
	local kick = label(root, "Kicker", kicker, Kit.Fonts.Black, 11, C.SubText)
	kick.Position = UDim2.fromOffset(78, 40)
	kick.Size = UDim2.new(1, -92, 0, 16)

	local value, caption, chipF, chipT = nil, nil, nil, nil
	local descY = 80
	if preview then
		local v = label(root, "Value", "", Kit.Fonts.Number, 22, C.Cash)
		v.Position = UDim2.fromOffset(14, 76)
		v.Size = UDim2.new(1, -130, 0, 26)
		v.TextTruncate = Enum.TextTruncate.AtEnd
		local cap = label(root, "Caption", "", Kit.Fonts.Black, 11, C.SubText)
		cap.Position = UDim2.fromOffset(14, 102)
		cap.Size = UDim2.new(1, -28, 0, 14)
		cap.TextTruncate = Enum.TextTruncate.AtEnd
		local f, t = pill(root, "Status", C.Gold, C.Carbon)
		f.AnchorPoint = Vector2.new(1, 0)
		f.Position = UDim2.new(1, -14, 0, 78)
		f.Visible = false
		value, caption, chipF, chipT = v, cap, f, t
		descY = 124
	end
	local d = label(root, "Desc", desc, Kit.Fonts.Regular, 14, C.SubText)
	d.Position = UDim2.fromOffset(14, descY)
	d.Size = UDim2.new(1, -28, 0, CARD_H - 14 - BUTTON_H - 8 - descY)
	d.TextWrapped = true
	d.TextYAlignment = Enum.TextYAlignment.Top
	d.TextTruncate = Enum.TextTruncate.AtEnd

	local button = Kit.button({
		Name = "Buy",
		Text = robux(price),
		Size = UDim2.new(1, -28, 0, BUTTON_H),
		Position = UDim2.new(0, 14, 1, -(14 + BUTTON_H)),
		Color = C.Robux,
		TextSize = 20,
		Radius = 8,
		ZIndex = 4,
		OnClick = function()
			Shop.prompt(key)
		end,
		Parent = root,
	})
	return {
		key = key,
		kind = kind,
		id = id,
		price = price,
		root = root,
		button = button,
		value = value,
		caption = caption,
		chip = chipF,
		chipText = chipT,
	}
end

local function bullet(parent: Instance, text: string, accents: { GuiObject }): Frame
	local f = Instance.new("Frame")
	f.Name = "Bullet"
	f.BackgroundTransparency = 1
	f.ZIndex = 3
	f.Parent = parent
	local mark = box(f, "Mark", teamAccent(), 1)
	mark.Size = UDim2.fromOffset(6, 6)
	mark.AnchorPoint = Vector2.new(0, 0.5)
	mark.Position = UDim2.fromScale(0, 0.5)
	mark.ZIndex = 4
	table.insert(accents, mark)
	local t = label(f, "Text", text, Kit.Fonts.SemiBold, 14, C.Text)
	t.Position = UDim2.fromOffset(14, 0)
	t.Size = UDim2.new(1, -14, 1, 0)
	t.TextScaled = true
	local limit = Instance.new("UITextSizeConstraint")
	limit.MaxTextSize = 14
	limit.MinTextSize = 10
	limit.Parent = t
	return f
end

local function buildHero(accents: { GuiObject }): Hero
	local accent = teamAccent()
	local root = Kit.frame({ Name = "Hero", Color = C.Carbon, Radius = 12, ZIndex = 2 })
	root.ClipsDescendants = true
	local stroke = Kit.stroke(root, accent, 1.5, 0.35)

	-- accent glow fading down from the top, and broadcast speed lines
	local glow = box(root, "Glow", accent)
	glow.Size = UDim2.fromScale(1, 1)
	glow.ZIndex = 2
	local fade = Instance.new("UIGradient")
	fade.Rotation = 90
	fade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.55, 0.92),
		NumberSequenceKeypoint.new(1, 1),
	})
	fade.Parent = glow
	table.insert(accents, glow)

	local art = Instance.new("Frame")
	art.Name = "Art"
	art.BackgroundTransparency = 1
	art.ClipsDescendants = true
	art.ZIndex = 3
	art.Parent = root
	local lines = { { 0.18, 0.55, 0.0 }, { 0.32, 0.8, 0.25 }, { 0.5, 0.4, 0.5 }, { 0.66, 0.7, 0.1 }, { 0.8, 0.5, 0.35 } }
	for i, spec in lines do
		local ln = box(art, "Speed" .. i, Color3.new(1, 1, 1))
		ln.AnchorPoint = Vector2.new(0, 0.5)
		ln.Position = UDim2.fromScale(spec[3], spec[1])
		ln.Size = UDim2.new(spec[2], 0, 0, if i % 2 == 0 then 2 else 1)
		ln.ZIndex = 3
		local g = Instance.new("UIGradient")
		g.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.5, 0.75),
			NumberSequenceKeypoint.new(1, 1),
		})
		g.Parent = ln
	end
	local monogram = Kit.text({
		Name = "Monogram",
		Text = "AF",
		Font = Kit.Fonts.BlackItalic,
		TextSize = 120,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = art,
	})
	monogram.TextTransparency = 0.86
	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Car"
	viewport.BackgroundTransparency = 1
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.Ambient = Color3.fromRGB(150, 150, 160)
	viewport.LightColor = Color3.fromRGB(255, 252, 245)
	viewport.LightDirection = Vector3.new(-0.6, -1, -0.4)
	viewport.ZIndex = 5
	viewport.Parent = art
	local camera = Instance.new("Camera")
	camera.FieldOfView = CAM_FOV
	camera.Parent = viewport
	viewport.CurrentCamera = camera

	-- chequered corner flag
	for i = 0, 15 do
		local cx, cy = i % 8, i // 8
		if (cx + cy) % 2 == 0 then
			local sq = box(root, "Chq" .. i, Color3.new(1, 1, 1))
			sq.AnchorPoint = Vector2.new(1, 0)
			sq.Position = UDim2.new(1, -16 - (7 - cx) * 7, 0, 16 + cy * 7)
			sq.Size = UDim2.fromOffset(7, 7)
			sq.BackgroundTransparency = 0.35
			sq.ZIndex = 6
		end
	end

	local featured, featuredText = pill(root, "Featured", C.Gold, C.Carbon)
	featuredText.Text = "FEATURED"
	featured.ZIndex = 6
	local title = label(root, "Title", HERO.title, Kit.Fonts.BlackItalic, 32, C.Text)
	title.TextScaled = true
	title.ZIndex = 6
	local tlimit = Instance.new("UITextSizeConstraint")
	tlimit.MaxTextSize = 34
	tlimit.MinTextSize = 18
	tlimit.Parent = title
	local tagline = label(root, "Tagline", HERO.tagline, Kit.Fonts.Black, 13, C.Gold)
	tagline.ZIndex = 6
	tagline.TextTruncate = Enum.TextTruncate.AtEnd
	local bullets: { Frame } = {}
	for i, text in HERO.bullets do
		local b = bullet(root, text, accents)
		b.Name = "Bullet" .. i
		b.ZIndex = 6
		bullets[i] = b
	end
	local note = label(root, "Note", HERO.owned, Kit.Fonts.SemiBold, 13, C.SubText)
	note.TextScaled = true
	note.ZIndex = 6
	note.Visible = false
	local nlimit = Instance.new("UITextSizeConstraint")
	nlimit.MaxTextSize = 13
	nlimit.MinTextSize = 9
	nlimit.Parent = note
	local pass = ShopConfig.PassByKey[HERO_KEY]
	local button = Kit.button({
		Name = "Buy",
		Text = robux(if pass then pass.price else 0),
		Size = UDim2.fromOffset(200, BUTTON_H),
		Color = C.Robux,
		TextSize = 22,
		Radius = 8,
		ZIndex = 7,
		OnClick = function()
			Shop.prompt(HERO_KEY)
		end,
		Parent = root,
	})
	return {
		root = root,
		art = art,
		viewport = viewport,
		camera = camera,
		monogram = monogram,
		glow = glow,
		stroke = stroke,
		pill = featured,
		title = title,
		tagline = tagline,
		bullets = bullets,
		note = note,
		button = button,
		model = nil,
		focus = Vector3.zero,
		extent = Vector3.zero,
		aspect = 1,
		distance = 30,
		angle = math.rad(35),
	}
end

local function placeHeroCamera(h: Hero)
	local d = h.distance
	local flat = d * math.cos(CAM_ELEVATION)
	local eye = h.focus + Vector3.new(math.sin(h.angle) * flat, d * math.sin(CAM_ELEVATION), math.cos(h.angle) * flat)
	h.camera.CFrame = CFrame.lookAt(eye, h.focus)
end

-- Camera distance that keeps the turning car inside both the vertical and the horizontal field of
-- view of the art area (the banner art is narrow, so the width is usually what limits it).
local function frameHero(h: Hero)
	local s = h.extent
	if not h.model or s.Magnitude < 0.5 then
		return
	end
	local halfV = math.rad(CAM_FOV) / 2
	local halfH = math.atan(math.tan(halfV) * math.max(0.3, h.aspect))
	local footprint = math.sqrt(s.X * s.X + s.Z * s.Z) / 2 -- widest half-extent as it turns
	local tall = (s.Y * math.cos(CAM_ELEVATION) + 2 * footprint * math.sin(CAM_ELEVATION)) / 2
	local byWidth = footprint / math.sin(halfH)
	local byHeight = tall / math.tan(halfV) + footprint
	h.distance = math.max(byWidth, byHeight) * CAM_MARGIN
	placeHeroCamera(h)
end

-- Clones the Aero-Formula asset into the hero viewport (once; scripts stripped so nothing runs).
local function loadHeroModel(h: Hero)
	if h.model then
		return
	end
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local folder = assets and assets:FindFirstChild("Vehicles")
	local template = folder and folder:FindFirstChild(HERO_ASSET)
	if not template then
		return
	end
	local clone = template:Clone()
	if not clone then
		return -- Archivable = false
	end
	local model: Model
	if clone:IsA("Model") then
		model = clone
	else
		model = Instance.new("Model")
		clone.Parent = model
	end
	for _, d in model:GetDescendants() do
		if d:IsA("LuaSourceContainer") or d:IsA("Sound") or d:IsA("ProximityPrompt") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
		end
	end
	local cf, size = model:GetBoundingBox()
	if size.Magnitude < 0.5 then
		model:Destroy()
		return
	end
	h.focus = cf.Position
	h.extent = size
	model.Parent = h.viewport
	h.model = model
	h.monogram.Visible = false
	frameHero(h)
end

type HeroMode = "Column" | "Banner"

local function layoutHero(h: Hero, mode: HeroMode, w: number, ht: number)
	local btnY = ht - 16 - BUTTON_H
	if mode == "Column" then
		local x, tw = 16, w - 32
		h.pill.Position = UDim2.fromOffset(16, 16)
		h.button.Position = UDim2.fromOffset(x, btnY)
		h.button.Size = UDim2.fromOffset(tw, BUTTON_H)
		local noteY = btnY - 6 - NOTE_H
		h.note.Position = UDim2.fromOffset(x, noteY)
		h.note.Size = UDim2.fromOffset(tw, NOTE_H)
		local by = noteY - 8 - #h.bullets * BULLET_H
		for i, b in h.bullets do
			b.Position = UDim2.fromOffset(x, by + (i - 1) * BULLET_H)
			b.Size = UDim2.fromOffset(tw, BULLET_H)
		end
		local tagY = by - 6 - 18
		h.tagline.Position = UDim2.fromOffset(x, tagY)
		h.tagline.Size = UDim2.fromOffset(tw, 18)
		local titleY = tagY - 38
		h.title.Position = UDim2.fromOffset(x, titleY)
		h.title.Size = UDim2.fromOffset(tw, 36)
		local artTop = 44
		local artH = titleY - 4 - artTop
		h.art.Position = UDim2.fromOffset(0, artTop)
		h.art.Size = UDim2.fromOffset(w, math.max(0, artH))
		h.art.Visible = artH >= 60
		h.aspect = w / math.max(1, artH)
	else
		-- art on the left, copy on the right; the art gives way first on narrow windows
		local artW = math.floor(w * 0.42)
		if w - artW < 236 then
			artW = math.max(0, w - 236)
		end
		if artW < 110 then
			artW = 0
		end
		h.art.Position = UDim2.fromOffset(0, 0)
		h.art.Size = UDim2.fromOffset(artW, ht)
		h.art.Visible = artW > 0
		h.aspect = artW / math.max(1, ht)
		local x = if artW > 0 then artW + 8 else 16
		local tw = w - x - 16
		h.pill.Position = UDim2.fromOffset(x, 16)
		h.title.Position = UDim2.fromOffset(x, 42)
		h.title.Size = UDim2.fromOffset(tw, 34)
		h.tagline.Position = UDim2.fromOffset(x, 78)
		h.tagline.Size = UDim2.fromOffset(tw, 18)
		for i, b in h.bullets do
			b.Position = UDim2.fromOffset(x, 102 + (i - 1) * BULLET_H)
			b.Size = UDim2.fromOffset(tw, BULLET_H)
		end
		h.note.Position = UDim2.fromOffset(x, btnY - 4 - NOTE_H)
		h.note.Size = UDim2.fromOffset(tw, NOTE_H)
		h.button.Position = UDim2.fromOffset(x, btnY)
		h.button.Size = UDim2.fromOffset(math.min(tw, 260), BUTTON_H)
	end
	frameHero(h)
end

-- Toasts live in their own ScreenGui above every panel, so a toast fired while another panel
-- (Rewards, the HQ tablet) is open is never drawn underneath it.
local function buildToast(): ToastUi
	local gui = Instance.new("ScreenGui")
	gui.Name = "ShopToast"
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
	return { gui = gui, holder = holder, panel = panel, text = text, scale = scale, stripe = stripe }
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

local function styleBuy(b: TextButton, mode: string, text: string)
	setText(b, text)
	if mode == "Owned" then
		b.BackgroundColor3 = C.PanelLight
		b.TextColor3 = C.Green
		b.Active = false
	elseif mode == "OffSale" then
		b.BackgroundColor3 = C.Disabled
		b.TextColor3 = C.SubText
		b.Active = false
	elseif mode == "Pending" then
		b.BackgroundColor3 = C.Robux:Lerp(C.Disabled, 0.55)
		b.TextColor3 = C.Text
		b.Active = false
	else
		b.BackgroundColor3 = C.Robux
		b.TextColor3 = C.Text
		b.Active = true
	end
end

local function refreshBuyButton(b: TextButton, kind: Kind, key: string, id: number, fallback: number)
	if kind == "Pass" and ownsPass(key) then
		styleBuy(b, "Owned", "OWNED")
		return
	end
	if id == 0 and not IS_STUDIO then
		-- not created on Roblox yet: a price on an active button would promise a sale that cannot happen
		styleBuy(b, "OffSale", "COMING SOON")
		return
	end
	if (pendingUntil[key] or 0) > os.clock() then
		styleBuy(b, "Pending", "OPENING...")
		return
	end
	local price, forSale = priceFor(kind, id, fallback)
	if not forSale then
		styleBuy(b, "OffSale", "OFF SALE")
	else
		styleBuy(b, "Buy", robux(price))
	end
end

local function setChip(card: Card, text: string?, color: Color3?)
	local f, t = card.chip, card.chipText
	if not f or not t then
		return
	end
	if text then
		setText(t, text)
		f.BackgroundColor3 = color or C.Gold
		t.TextColor3 = if luminance(f.BackgroundColor3) > 0.5 then C.Carbon else C.Text
		f.Visible = true
	else
		f.Visible = false
	end
end

local function boostRemaining(): number
	return math.max(0, boostEnds - os.clock())
end

-- Mirrors Monetization: with a complete plot the Season Fee product starts the New Season at
-- once (plot, cash and vault reset); otherwise it is kept as a prepaid fee.
local function plotComplete(): boolean
	local owned = State.get("owned")
	local rebirths = num(State.get("rebirths"))
	if type(owned) ~= "table" or not rebirths then
		return false
	end
	local ok, done = pcall(Progress.isComplete, owned, rebirths)
	return ok and done == true
end

-- Purchases.newSeason refuses past this season, so a Season Fee bought there could never be used.
local FINAL_REBIRTH = Catalog.MAX_GATED_REBIRTH + 6
local function finalSeason(): boolean
	local rebirths = num(State.get("rebirths"))
	return rebirths ~= nil and rebirths >= FINAL_REBIRTH
end

-- A Save My Streak is already held: a second one would add nothing.
local function streakSaved(): boolean
	local daily = State.get("daily")
	return type(daily) == "table" and daily.saved == true
end

local function refreshProducts(u: Ui)
	local rate = num(State.get("incomeRate")) or 0
	local raceBoosts = num(State.get("raceBoosts")) or 0
	local credit = num(State.get("seasonCredit")) or 0
	local fee = num(State.get("seasonFee")) or 0
	local saved = streakSaved()
	setText(u.incomeNote, if rate > 0 then ("YOUR INCOME %s/s"):format(Format.cash(rate)) else "")
	local complete = plotComplete()
	for _, card in u.productCards do
		local p = ShopConfig.ProductByKey[card.key]
		local value, caption = "", ""
		local chipText: string?, chipColor: Color3? = nil, nil
		if p.kind == "IncomeMinutes" then
			value = "+" .. Format.cash(math.max(INCOME_FLOOR, p.amount * 60 * rate))
			caption = "AT YOUR CURRENT INCOME"
		elseif p.kind == "Boost" then
			value = ("%d MIN"):format(p.amount)
			caption = "OF DOUBLE CASH"
			local left = boostRemaining()
			if left > 0 then
				chipText, chipColor = "ACTIVE " .. Format.duration(left), C.Purple
			end
		elseif p.kind == "RaceBoost" then
			value = "x" .. tostring(p.amount)
			caption = "NEXT RACE PRIZE"
			if raceBoosts > 0 then
				chipText, chipColor = ("%d READY"):format(raceBoosts), C.Gold
			end
		elseif p.kind == "SeasonFee" then
			value = Format.cash(fee)
			caption = if complete then "STARTS THE NEW SEASON NOW" else "KEPT FOR YOUR NEXT SEASON"
			if credit > 0 then
				chipText, chipColor = ("%d PREPAID"):format(credit), C.Gold
			end
		elseif p.kind == "StreakSave" then
			value = "1 DAY"
			caption = "GRACE FOR A MISSED DAY"
			if saved then
				chipText, chipColor = "PROTECTED", C.Green
			end
		end
		if card.value then
			setText(card.value, value)
		end
		if card.caption then
			setText(card.caption, caption)
		end
		setChip(card, chipText, chipColor)
		if p.kind == "SeasonFee" and finalSeason() then
			if card.caption then
				setText(card.caption, "THIS IS THE FINAL SEASON")
			end
			styleBuy(card.button, "OffSale", "FINAL SEASON")
		elseif p.kind == "StreakSave" and saved then
			styleBuy(card.button, "Owned", "STREAK SAVED")
		else
			refreshBuyButton(card.button, "Product", card.key, card.id, card.price)
		end
	end
end

local function refreshPasses(u: Ui)
	for _, card in u.passCards do
		refreshBuyButton(card.button, "Pass", card.key, card.id, card.price)
	end
	local pass = ShopConfig.PassByKey[HERO_KEY]
	if pass then
		refreshBuyButton(u.hero.button, "Pass", HERO_KEY, pass.id, pass.price)
	end
	local owned = ownsPass(HERO_KEY)
	u.hero.note.Visible = owned
end

local function refreshAll()
	local u = ui
	if not u then
		return
	end
	refreshPasses(u)
	refreshProducts(u)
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
	u.hero.stroke.Color = c
end

------------------------------------------------------------------------------------------------
-- Layout and fit

local function applyLayout(u: Ui, w: number, h: number)
	if w == layoutW and h == layoutH then
		return
	end
	layoutW, layoutH = w, h
	local bodyW = w - 2 * PAD
	local bodyH = h - HEADER_H - 1 - 2 * PAD
	local wide = w >= WIDE_W and bodyH >= WIDE_BODY_H
	u.titleBlock.Visible = w >= 540
	u.spacer.Visible = u.titleBlock.Visible
	local pagesW = bodyW
	if wide then
		u.heroColumn.Visible = true
		u.pagesFrame.Position = UDim2.fromOffset(HERO_COL_W + GAP, 0)
		u.pagesFrame.Size = UDim2.new(1, -(HERO_COL_W + GAP), 1, 0)
		pagesW = bodyW - HERO_COL_W - GAP
		u.hero.root.Parent = u.heroColumn
		u.hero.root.Size = UDim2.fromScale(1, 1)
		layoutHero(u.hero, "Column", HERO_COL_W, bodyH)
	else
		u.heroColumn.Visible = false
		u.pagesFrame.Position = UDim2.new()
		u.pagesFrame.Size = UDim2.fromScale(1, 1)
		u.hero.root.Parent = u.passesPage
		u.hero.root.LayoutOrder = 0
		u.hero.root.Size = UDim2.new(1, 0, 0, BANNER_H)
		layoutHero(u.hero, "Banner", pagesW - SCROLL_ROOM, BANNER_H)
	end
	local contentW = pagesW - SCROLL_ROOM
	local cols = math.max(1, math.floor((contentW + GAP) / (CARD_MIN_W + GAP)))
	local cellW = math.floor((contentW - GAP * (cols - 1)) / cols)
	for _, g in u.grids do
		g.CellSize = UDim2.fromOffset(cellW, CARD_H)
	end
end

local function hudFrame(guiName: string, frameName: string): GuiObject?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local g = pg and pg:FindFirstChild(guiName)
	local f = g and g:FindFirstChild(frameName)
	return if f and f:IsA("GuiObject") then f else nil
end

-- Scale and free rectangle for the window. Returns nil when it cannot fit legibly.
type Fit = { scale: number, centre: Vector2, size: Vector2, backdrop: boolean }

local function baseScale(size: Vector2): number
	local s = math.clamp(math.min(size.X / 1280, size.Y / 760), 0.6, 1.15)
	if touchDevice() then
		s = math.max(s, TOUCH_MIN_SCALE)
	end
	return s
end

-- Tachometer footprint when its frame is not measurable yet (mirrors DriveHud's fit rule).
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

-- Underlines the SHOP button while the shop is open (TopBar.setActive, as the HQ tablet does).
local function setTopBarActive(on: boolean)
	local tb = topBar
	if tb and type(tb.setActive) == "function" then
		local ok, err = pcall(tb.setActive, TOPBAR_NAME, on)
		if not ok then
			warn("[Shop] TopBar.setActive failed: " .. tostring(err))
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
		local b = u.tabButtons[name]
		b.TextColor3 = if on then C.Text else C.SubText
		u.tabLines[name].Visible = on
	end
end

local function stopSpin()
	if spinConn then
		spinConn:Disconnect()
		spinConn = nil
	end
end

local function startSpin(u: Ui)
	stopSpin()
	loadHeroModel(u.hero)
	if not u.hero.model then
		return
	end
	local h = u.hero
	spinConn = RunService.PreRender:Connect(function(dt: number)
		if not h.root.Visible or not h.art.Visible then
			return
		end
		h.angle = (h.angle + dt * SPIN_SPEED) % (2 * math.pi)
		placeHeroCamera(h)
	end)
end

local function bindGamepadClose(on: boolean)
	local action = "PaddockShopClose"
	if on then
		-- above DriveInput (High + 100), which sinks B while seated: a tap closes the panel first
		ContextActionService:BindActionAtPriority(action, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				Shop.close()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(action)
	end
end

function Shop.isOpen(): boolean
	return isOpen
end

function Shop.close()
	local u = ui
	if not u or not isOpen then
		return
	end
	isOpen = false
	popToken += 1
	local token = popToken
	stopSpin()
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

function Shop.open(tab: Tab?)
	local u = ui
	if not u then
		return
	end
	if raceLocked() then
		toast("The shop opens again after the race.", "Info")
		return
	end
	local fit = computeFit(u)
	if not fit then
		toast(if DriveController.active() then "Park up to open the shop." else "The screen is too small for the shop.", "Info")
		return
	end
	if tab then
		selectTab(tab)
	end
	local wasOpen = isOpen
	isOpen = true
	popToken += 1
	applyFit(u, fit)
	refreshAll()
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
	startSpin(u)
	task.spawn(fetchAllPrices) -- retries any lookup that failed earlier
end

function Shop.toggle()
	if isOpen then
		Shop.close()
	else
		Shop.open()
	end
end

-- Buy a pass or product by its Config/Shop key.
function Shop.prompt(key: string)
	local kind, id, fallback, name = findItem(key)
	if not kind then
		warn("[Shop] unknown item key " .. tostring(key))
		return
	end
	if UNRELEASED[key] then
		toast(("%s is not available yet."):format(name), "Info")
		return
	end
	if id == 0 then
		if RunService:IsStudio() then
			toast(("%s is not published yet."):format(name), "Info")
		else
			toast(("%s is not on sale yet."):format(name), "Info")
		end
		return
	end
	if kind == "Pass" and ownsPass(key) then
		toast(("You already own %s."):format(name), "Info")
		return
	end
	if kind == "Product" and key == "SeasonFee" and finalSeason() then
		toast("This is the final season. There is no fee left to pay.", "Info")
		return
	end
	if kind == "Product" and key == "StreakSave" and streakSaved() then
		toast("Your streak is already saved. One missed day will not break it.", "Info")
		return
	end
	local _, forSale = priceFor(kind, id, fallback)
	if not forSale then
		toast(("%s is off sale right now."):format(name), "Info")
		return
	end
	local now = os.clock()
	if (pendingUntil[key] or 0) > now then
		return
	end
	pendingUntil[key] = now + PENDING_SECONDS
	refreshAll()
	local ok, err = pcall(function()
		if kind == "Pass" then
			MarketplaceService:PromptGamePassPurchase(player, id)
		else
			MarketplaceService:PromptProductPurchase(player, id)
		end
	end)
	if not ok then
		pendingUntil[key] = nil
		warn(("[Shop] purchase prompt for %s failed: %s"):format(key, tostring(err)))
		toast("The store could not open. Please try again.", "Bad")
	end
	refreshAll()
	task.delay(PENDING_SECONDS + 0.05, refreshAll)
end

function Shop.priceText(key: string): string
	local kind, id, fallback = findItem(key)
	if not kind then
		return ""
	end
	local price = priceFor(kind, id, fallback)
	return robux(price)
end

------------------------------------------------------------------------------------------------
-- Build

local function tabButton(parent: Instance, text: string, order: number, accents: { GuiObject }, selected: () -> boolean, onClick: () -> ()): (TextButton, Frame)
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
	Kit.padding(b, 14, 0)
	local line = box(b, "Underline", teamAccent(), 2)
	line.AnchorPoint = Vector2.new(0.5, 1)
	line.Position = UDim2.new(0.5, 0, 1, -4)
	line.Size = UDim2.new(1, 0, 0, 3)
	line.ZIndex = 5
	line.Visible = false
	table.insert(accents, line)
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
	return b, line
end

local function build(): Ui
	local accents: { GuiObject } = {}
	local gui = Instance.new("ScreenGui")
	gui.Name = "ShopUi"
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
		Shop.close()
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
	window.Active = true -- clicks inside the window never reach the backdrop
	local stripe = window:FindFirstChild("AccentStripe")
	if stripe and stripe:IsA("Frame") then
		table.insert(accents, stripe)
	end
	local popScale = Instance.new("UIScale")
	popScale.Name = "PopScale"
	popScale.Parent = window

	-- Header: title, tabs, close ---------------------------------------------------------------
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
	local title = label(titleBlock, "Title", "SHOP", Kit.Fonts.BlackItalic, 30, C.Text)
	title.Position = UDim2.fromOffset(0, 8)
	title.Size = UDim2.fromOffset(0, 32)
	title.AutomaticSize = Enum.AutomaticSize.X
	local sub = label(titleBlock, "Sub", "PAID WITH ROBUX", Kit.Fonts.Black, 11, C.SubText)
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
	local tabDefs: { { tab: Tab, text: string } } = {
		{ tab = "Passes", text = "PASSES" },
		{ tab = "Products", text = "BOOSTS & CASH" },
	}
	for i, def in tabDefs do
		local b, line = tabButton(bar, def.text, 2 + i, accents, function()
			return currentTab == def.tab
		end, function()
			selectTab(def.tab)
		end)
		tabButtons[def.tab] = b
		tabLines[def.tab] = line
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
			Shop.close()
		end,
		Parent = header,
	})
	closeGlyph(close)

	local divider = box(window, "Divider", C.Line)
	divider.Position = UDim2.fromOffset(14, HEADER_H)
	divider.Size = UDim2.new(1, -28, 0, 1)
	divider.BackgroundTransparency = 0.3

	-- Body -------------------------------------------------------------------------------------
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.Position = UDim2.fromOffset(PAD, HEADER_H + 1 + PAD)
	body.Size = UDim2.new(1, -2 * PAD, 1, -(HEADER_H + 1 + 2 * PAD))
	body.ZIndex = 2
	body.Parent = window

	local heroColumn = Instance.new("Frame")
	heroColumn.Name = "HeroColumn"
	heroColumn.BackgroundTransparency = 1
	heroColumn.Size = UDim2.new(0, HERO_COL_W, 1, 0)
	heroColumn.ZIndex = 2
	heroColumn.Parent = body

	local pagesFrame = Instance.new("Frame")
	pagesFrame.Name = "Pages"
	pagesFrame.BackgroundTransparency = 1
	pagesFrame.Size = UDim2.fromScale(1, 1)
	pagesFrame.ZIndex = 2
	pagesFrame.Parent = body

	local passesPage = makePage(pagesFrame, "Passes")
	local productsPage = makePage(pagesFrame, "Products")
	local grids: { UIGridLayout } = {}

	local hero = buildHero(accents)
	hero.root.Parent = heroColumn
	hero.root.Size = UDim2.fromScale(1, 1)

	-- Passes (the hero pass has its own card)
	local passGrid, passLayout = makeGrid(passesPage, "PassGrid", 2)
	table.insert(grids, passLayout)
	local passCards: { Card } = {}
	for i, p in ShopConfig.Passes do
		if p.key ~= HERO_KEY and not UNRELEASED[p.key] then
			local card = buildCard(passGrid, i, "Pass", p.key, p.id, p.price, p.icon, p.name, "GAME PASS", COPY[p.key] or p.desc, false)
			table.insert(passCards, card)
		end
	end

	-- Products, grouped
	local productCards: { Card } = {}
	local incomeNote: TextLabel? = nil
	for gi, group in PRODUCT_GROUPS do
		local _, note = sectionHeader(productsPage, group.title, gi * 2 - 1, accents)
		if gi == 1 then
			incomeNote = note
		end
		local grid, layout = makeGrid(productsPage, "Group" .. gi, gi * 2)
		table.insert(grids, layout)
		for i, p in ShopConfig.Products do
			if group.kinds[p.kind] then
				local card = buildCard(grid, i, "Product", p.key, p.id, p.price, p.icon, p.name, KICKERS[p.kind] or "BOOST", p.desc, true)
				table.insert(productCards, card)
			end
		end
	end

	local u: Ui = {
		gui = gui,
		backdrop = backdrop,
		holder = holder,
		fitScale = fitScale,
		window = window,
		popScale = popScale,
		titleBlock = titleBlock,
		spacer = spacer,
		tabButtons = tabButtons,
		tabLines = tabLines,
		pages = { Passes = passesPage, Products = productsPage },
		heroColumn = heroColumn,
		pagesFrame = pagesFrame,
		passesPage = passesPage,
		grids = grids,
		hero = hero,
		passCards = passCards,
		productCards = productCards,
		incomeNote = incomeNote :: TextLabel,
		toast = buildToast(),
		accents = accents,
		close = close,
	}
	local playerGui = player:WaitForChild("PlayerGui")
	gui.Parent = playerGui
	u.toast.gui.Parent = playerGui
	return u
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
		Shop.close()
		return
	end
	local fit = computeFit(u)
	if fit then
		applyFit(u, fit)
	else
		Shop.close()
		toast(if DriveController.active() then "Shop closed: no room on screen while you drive." else "Shop closed: the screen is too small.", "Info")
	end
end

-- State keys the BOOSTS & CASH previews read.
local PRODUCT_KEYS: { [string]: boolean } = {
	incomeRate = true,
	boostSeconds = true,
	raceBoosts = true,
	seasonCredit = true,
	seasonFee = true,
	daily = true,
	owned = true,
	rebirths = true,
}

local function onBoostChanged()
	local left = num(State.get("boostSeconds")) or 0
	boostEnds = os.clock() + math.max(0, left)
end

local function registerTopBar()
	local mod = script.Parent:WaitForChild("TopBar", 30)
	if not mod or not mod:IsA("ModuleScript") then
		warn("[Shop] TopBar module not found; open the shop with Shop.open()")
		return
	end
	local okRequire, TopBar = pcall(require, mod)
	if not okRequire or type(TopBar) ~= "table" or type(TopBar.registerButton) ~= "function" then
		warn("[Shop] TopBar.registerButton is not available: " .. tostring(TopBar))
		return
	end
	local ok, err = pcall(TopBar.registerButton, TOPBAR_NAME, TOPBAR_ICON, function()
		Shop.toggle()
	end)
	if not ok then
		warn("[Shop] TopBar.registerButton failed: " .. tostring(err))
		return
	end
	topBar = TopBar
	if isOpen then
		setTopBarActive(true)
	end
end

local initialised = false

function Shop.init()
	if initialised then
		return
	end
	initialised = true
	local u = build()
	ui = u
	selectTab("Passes")
	updateToastScale(u)
	onBoostChanged()
	refreshAll()

	onPricesChanged = refreshAll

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
			Shop.close()
		end
	end)

	State.Changed:Connect(function(key: string)
		if key == "boostSeconds" then
			onBoostChanged()
		end
		if key == "passes" then
			refreshPasses(u)
		elseif PRODUCT_KEYS[key] then
			refreshProducts(u)
		end
	end)

	-- The server's thank-you Notify toast sits below open panels, so the open shop confirms the
	-- purchase itself.
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(who: Player, passId: number, purchased: boolean)
		if who ~= player then
			return
		end
		for _, p in ShopConfig.Passes do
			if p.id == passId then
				pendingUntil[p.key] = nil
				if purchased and isOpen then
					toast(("%s unlocked."):format(p.name), "Good")
				end
			end
		end
		refreshAll()
	end)
	MarketplaceService.PromptProductPurchaseFinished:Connect(function(userId: number, productId: number, purchased: boolean)
		if userId ~= player.UserId then
			return
		end
		local p = ShopConfig.ProductById[productId]
		if p then
			pendingUntil[p.key] = nil
			if purchased and isOpen then
				toast(("Purchase complete: %s."):format(p.name), "Good")
			end
		end
		refreshAll()
	end)

	-- 1 Hz while open: the active-boost countdown
	task.spawn(function()
		while true do
			task.wait(1)
			if isOpen then
				refreshProducts(u)
			end
		end
	end)

	task.spawn(registerTopBar)
	task.spawn(function()
		task.wait(2) -- let the first Sync and the core UI settle
		fetchAllPrices()
	end)
end

return Shop
