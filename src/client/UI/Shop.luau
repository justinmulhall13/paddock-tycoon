--!strict
-- Robux shop: the "big shop" from DESIGN.md (Robux shop), loud and simple, the Roblox way, with the
-- Kit's racing trim (2026-12-02: "more of a racing vibe ... still the same roblox vibe").
--
--   * Window: Kit.window with the pit header in the team colour (yellow before a team is claimed):
--     the glyph and SHOP on the raked plate, the two chunky tabs (PASSES, CASH & BOOSTS) on the
--     dark stretch after the speed slashes, the chequered end-cap and the red X, a kerb under it.
--     Narrow windows drop the plate and the title and keep the tabs.
--   * PASSES: the timed STARTER PACK banner (LIMITED ribbon, live countdown) while Offers runs
--     it, the Aero-Formula hero (the GP car that flies: spinning model, POPULAR ribbon, a big Robux
--     button), then a card per pass; 2X CASH wears BEST VALUE. Owned passes get a green OWNED
--     ribbon and button and move to the end. The banners carry a raked title plate (pink, yellow)
--     with a yellow and a blue speed slash; every card a white raked title band ending in a
--     carbon end-cap with a small chequered flag.
--   * CASH & BOOSTS: developer products in three groups (INSTANT CASH, 2X CASH BOOSTS, EXTRAS),
--     each card with a big live preview (an income pack at your current income, boost minutes,
--     "x3", the season fee) and what you already hold (active boost, Race Day bonuses ready,
--     prepaid fees, streak protection). Factory Deal is BEST VALUE, Title Sponsor POPULAR.
--   * Every price is a still green Robux button with the Robux glyph: no shine, pulse or bounce,
--     and no racing trim on it; ribbons sit still.
--   * Prices are read live with MarketplaceService:GetProductInfoAsync (pcall, cached, retried at
--     most once a minute after a failure). The config price is the label until then, and stays
--     the label when the id is 0 or the lookup fails. A 0 id is never sent to MarketplaceService;
--     a friendly toast says the item is not on sale yet.
--   * The window fits the free part of the screen: it never covers the tachometer (bottom right)
--     while driving, the touch drive controls, or the timing tower (left) while a race runs. Race
--     entrants cannot open it from the grid until the results are cleared. Its fit scale is
--     floored so text never renders under 14 px.
--
-- Public API:
--   Shop.init()                    builds the UI and registers TopBar.registerButton("SHOP", ...)
--   Shop.open(tab: Tab?)           tab "Passes" (default) or "Products"
--   Shop.close(), Shop.toggle(), Shop.isOpen(): boolean
--   Shop.prompt(key: string)       buy a pass or product by its Config/Shop key (Rewards uses it)
--   Shop.price(key): number        the live price once known, else the config price
--   Shop.priceText(key): string    "R$ 49" (plain text, renders in any font)
--   Shop.priceRich(key): string    RichText with the Robux glyph (the label needs RichText)
--   Shop.owns(key): boolean        a pass the player owns
--   Shop.cashValue(key): number?   cash an income pack / the Starter Pack pays right now
--   Shop.startStarter(seconds)     opens the timed Starter Pack offer (once per session)
--   Shop.starterLeft(): number     seconds left on it (0: not open yet, ended or bought)
--   Shop.PricesChanged, Shop.StarterChanged   RBXScriptSignal ()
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
local TextService = game:GetService("TextService")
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

local pricesEvent = Instance.new("BindableEvent")
Shop.PricesChanged = pricesEvent.Event
local starterEvent = Instance.new("BindableEvent")
Shop.StarterChanged = starterEvent.Event

local PANEL_NAME = "Shop"
local TOPBAR_NAME = "SHOP"
local TOPBAR_ICON = "Cart"
local HERO_KEY = "FlyingCar"
local HERO_ASSET = "AeroFormula" -- ReplicatedStorage.Assets.Vehicles.<asset>
local STARTER_KEY = "StarterPack"
local BUILDER = "rbxasset://fonts/families/BuilderSans.json"

-- Window size in logical pixels (a UIScale maps them to the screen)
local MAX_W, MAX_H = 940, 620
local MIN_W, MIN_H = 360, 300
local SHORT_MIN_H = 220 -- on foot, very short touch screens may take the window down to this
local MARGIN = 16 -- screen edge
local TOP_RESERVE = 68 -- Roblox menu buttons and the top bar
local HUD_GAP = 12 -- clearance kept around the drive HUD and the timing tower
local TOUCH_MIN_SCALE = 0.92 -- 48 px logical buttons stay at least 44 px on touch screens
local MIN_SCALE = 0.88 -- 16 px body text never renders under 14 px (Kit.safeScale)
local TOUCH_DRIVE_TOP = 0.6 -- the touch steering and toolbar sit below this fraction of the screen
local TACH_W, TACH_H = 286, 188 -- DriveHud's tachometer frame before its UIScale (ROOT_W, ROOT_H)
local TACH_SMALL_H = 600 -- DriveHud's SMALL_H: shorter viewports shrink the tacho
-- DriveInput's touch pedal cluster (DriveTouch.Root.Right): right edge, bottom at 62 % of the
-- screen height, so it reaches well above the bottom 40 %. Used when it cannot be measured.
local PEDALS_W, PEDALS_H, PEDALS_RIGHT, PEDALS_BOTTOM = 350, 230, 24, 0.62
local BLEED = 240 -- the backdrop reaches past the device safe area (notches) by this much
local TOAST_DISPLAY_ORDER = 13 -- above every panel (Tablet is 12), below Celebrate (14)

local HEADER_H = 60
local BODY_PAD = 14 -- Kit.window's body padding
local GAP = 12
local RIBBON_DIP = 7 -- a ribbon perches on a card's top edge, reaching only this far down (clear of the title band's text)
local ROW_GAP = 28 -- grid rows: room for the ribbons perched on a card's top edge (23 px and their 3 px outline above it)
local PAGE_L, PAGE_R, PAGE_T = 10, 12, 28 -- page padding: ribbons overhang cards by 8 px at the side and 26 px on top
local SCROLL_BAR = 6
local TAB_H = 44
local TAB_GAP = 8
local PLATE_MIN = 160 -- the header plate's rake (Kit.window's PlateW): the glyph and SHOP sit on it
local BAND_H = 52 -- the banners' raked title band (Starter Pack, Aero-Formula)
local BAND_SLASHES: { Kit.SlashSpec } = { { Color = C.Yellow }, { Color = C.Blue } }
local CARD_BAND_H = 44 -- a card's white raked title band
local CARD_TWILL = 62 -- its carbon end-cap (the rake to the right edge), holding the chequer; at least 60, so the plate (60 px past its rake) ends under it
local CUT_ROOM = 92 -- a raked plate's rake stays this far from the right edge (its clip clears the corner)
local ICON = 52 -- a card's icon tile, under its title band
local PASS_H = 188
local PRODUCT_H = 248
local CARD_MIN_W = 236
local BUY_H = 54
local HERO_H = 248
local STARTER_H = 152
local STARTER_NARROW_H = 228
local STARTER_WIDE_W = 680 -- banner width from which its button sits beside the copy
local STARTER_COMPACT_W = 440 -- under this the reward chips use smaller, shorter text
local TOAST_W, TOAST_H = 440, 64
local TEXT = 16 -- body copy

local INCOME_FLOOR = 500 -- mirrors Monetization: an income pack always pays at least this much
local PRICE_RETRY = 60
local PRICE_STAGGER = 0.15
local PENDING_SECONDS = 2.5
local TOAST_SECONDS = 2.8
local SPIN_SPEED = 0.35 -- rad/s, hero car turntable
local CAM_ELEVATION = math.rad(14)
local CAM_FOV = 32
local CAM_MARGIN = 1.08 -- breathing room around the car in the hero viewport

-- Passes that have no implementation anywhere in the game yet. They are not shown or sold until
-- they work; remove a key from this set once its feature ships.
local UNRELEASED: { [string]: boolean } = {}

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local BACKDROP_ALPHA = 0.45

-- Short, punchy card copy (the config text stays the long description).
local SHORT: { [string]: string } = {
	FlyingCar = "Fly anywhere. Land on your own track.",
	CashX2 = "Double cash from everything. Forever.",
	VIP = "+20% cash from everything. Forever.",
	Hypercar = "An exclusive closed-cockpit hypercar.",
	PitWall = "+50% cash from every Grand Prix.",
	GoldLivery = "Chrome-gold paint on every car.",
	NeonTrails = "Team-colour light trails.",
	TurboShoes = "Run 25% faster on foot.",
	Income10 = "10 minutes of income, now.",
	Income60 = "1 hour of income, now.",
	Income360 = "6 hours of income, now.",
	Boost15 = "Double cash for 15 minutes.",
	Boost60 = "Double cash for 1 hour.",
	RaceDay = "Triple your next Grand Prix prize.",
	SeasonFee = "Pay the New Season fee.",
	StreakSave = "Keep your daily streak safe.",
}

type RibbonSpec = { text: string, color: Color3 }
local RIBBONS: { [string]: RibbonSpec } = {
	FlyingCar = { text = "POPULAR", color = C.Red },
	CashX2 = { text = "BEST VALUE", color = C.Orange },
	Income60 = { text = "POPULAR", color = C.Red },
	Income360 = { text = "BEST VALUE", color = C.Orange },
	StarterPack = { text = "LIMITED", color = C.Red },
}

local HERO = {
	title = "AERO-FORMULA",
	tagline = "THE GRAND PRIX CAR THAT FLIES",
	bullets = {
		"Real GP-1 body on four normal wheels",
		"Lift off anywhere, land on your own track",
		"Earns like your best car",
	},
	owned = "Yours! Pick it at your HQ tablet.",
}

local TABS: { Tab } = { "Passes", "Products" }

local PRODUCT_GROUPS: { { title: string, kinds: { [string]: boolean } } } = {
	{ title = "INSTANT CASH", kinds = { IncomeMinutes = true } },
	{ title = "2X CASH BOOSTS", kinds = { Boost = true } },
	{ title = "EXTRAS", kinds = { RaceBoost = true, SeasonFee = true, StreakSave = true } },
}

type IconSpec = { glyph: string, color: Color3 }
local ICONS: { [string]: IconSpec } = {
	Wing = { glyph = "FLY", color = C.Red },
	X2 = { glyph = "2X", color = C.Yellow },
	Crown = { glyph = "VIP", color = C.Purple },
	Car = { glyph = "CAR", color = C.Purple },
	Flag = { glyph = "", color = C.White }, -- drawn as a chequered flag
	Paint = { glyph = "GOLD", color = C.Gold },
	Spark = { glyph = "NEON", color = C.Pink },
	Shoe = { glyph = "RUN", color = C.Orange },
	Cash = { glyph = "$", color = C.Green },
	Trophy = { glyph = "", color = C.Gold }, -- drawn as a cup
	Flame = { glyph = "SAVE", color = C.Orange },
	Gift = { glyph = "GIFT", color = C.Pink },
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
	local o: any = obj
	if o.Text ~= text then
		o.Text = text
	end
end

local function even(n: number): number
	local r = math.ceil(n)
	return if r % 2 == 0 then r else r + 1
end

local function fredokaWidth(text: string, size: number): number
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4000, 400))
	end)
	return math.ceil(if ok then v.X else #text * size * 0.62)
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

-- An entrant between the grid and the end of the results: the race owns the screen, until they
-- stand at the leaderboards past the flag (Races.held).
local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	return Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished"))
		and LOCKED_STATES[raceState()] == true
end

local function touchDevice(): boolean
	return UserInputService.TouchEnabled
end

local function ownsPass(key: string): boolean
	local passes = State.get("passes")
	return type(passes) == "table" and passes[key] == true
end

local function robuxPlain(n: number): string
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
	pricesEvent:Fire()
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
-- The timed Starter Pack offer (Offers opens it; it is real: once it ends it is gone)

local starterEnds = 0 -- os.clock() when the offer ends (0: not opened this session)
local starterDone = false -- ended or bought this session

local function starterLeft(): number
	if starterDone or starterEnds == 0 then
		return 0
	end
	return math.max(0, starterEnds - os.clock())
end

local function endStarter()
	if not starterDone then
		starterDone = true
		starterEvent:Fire()
	end
end

------------------------------------------------------------------------------------------------
-- UI types

type Card = {
	key: string,
	kind: Kind,
	id: number,
	price: number,
	order: number,
	root: Frame,
	band: Kit.RakedPlate, -- the white raked title band
	title: TextLabel,
	button: TextButton,
	value: TextLabel?,
	caption: TextLabel?,
	chip: Frame?,
	chipText: TextLabel?,
	ribbon: Frame?,
	owned: Frame?,
}

type Hero = {
	root: Frame,
	band: Kit.RakedPlate,
	art: Frame,
	viewport: ViewportFrame,
	camera: Camera,
	fallback: Frame,
	title: TextLabel,
	tagline: TextLabel,
	bullets: { TextLabel },
	note: TextLabel,
	button: TextButton,
	ribbon: Frame,
	owned: Frame,
	model: Model?,
	focus: Vector3,
	extent: Vector3, -- the model's bounding-box size
	aspect: number, -- art width / height, from the last layout
	distance: number,
	angle: number,
}

type Starter = {
	root: Frame,
	band: Kit.RakedPlate,
	title: TextLabel,
	rewards: Frame,
	compact: boolean,
	cashChip: Frame,
	cashText: TextLabel,
	boostChip: Frame,
	boostText: TextLabel,
	timer: TextLabel,
	button: TextButton,
}

type ToastUi = { gui: ScreenGui, holder: Frame, panel: Frame, text: TextLabel, mark: Frame, scale: UIScale }

type Ui = {
	gui: ScreenGui,
	backdrop: TextButton,
	holder: Frame,
	fitScale: UIScale,
	window: Frame,
	popScale: UIScale,
	header: Frame, -- recoloured with the team (Kit's pit header follows header.BackgroundColor3)
	title: TextLabel,
	rake: Kit.RakedPlate?,
	mid: Frame?,
	tabButtons: { [Tab]: TextButton },
	pages: { [Tab]: ScrollingFrame },
	grids: { UIGridLayout },
	hero: Hero,
	starter: Starter,
	passCards: { Card },
	productCards: { Card },
	toast: ToastUi,
	close: TextButton?,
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

local function label(parent: Instance, name: string, text: string, font: Font, size: number, color: Color3?, outline: boolean?): TextLabel
	return Kit.text({
		Name = name,
		Text = text,
		Font = font,
		TextSize = size,
		Color = color or C.Text,
		Outline = outline,
		ZIndex = 4,
		Parent = parent,
	})
end

local function box(parent: Instance, name: string, color: Color3, radius: number?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.ZIndex = 4
	if radius and radius > 0 then
		Kit.corner(f, radius)
	end
	f.Parent = parent
	return f
end

local function chequer(parent: Instance, size: number)
	local n = 4
	local cell = math.floor(size * 0.6 / n)
	local x0 = math.floor((size - cell * n) / 2)
	for i = 0, n * n - 1 do
		local cx, cy = i % n, i // n
		if (cx + cy) % 2 == 0 then
			local sq = box(parent, "Sq" .. i, C.Ink)
			sq.Position = UDim2.fromOffset(x0 + cx * cell, x0 + cy * cell)
			sq.Size = UDim2.fromOffset(cell, cell)
			sq.ZIndex = 6
		end
	end
end

local function cup(parent: Instance, size: number)
	local function part(name: string, x: number, y: number, w: number, h: number, r: number)
		local p = box(parent, name, C.White, r)
		p.Position = UDim2.fromOffset(math.floor(size * x), math.floor(size * y))
		p.Size = UDim2.fromOffset(math.max(3, math.floor(size * w)), math.max(3, math.floor(size * h)))
		p.ZIndex = 6
		Kit.stroke(p, C.Outline, 2, 0)
	end
	part("Bowl", 0.26, 0.16, 0.48, 0.36, math.floor(size * 0.14))
	part("Stem", 0.44, 0.5, 0.12, 0.16, 0)
	part("Base", 0.3, 0.64, 0.4, 0.12, 2)
end

local function iconTile(parent: Instance, icon: string, size: number, x: number, y: number): Frame
	local spec = ICONS[icon] or DEFAULT_ICON
	local tile = Kit.frame({
		Name = "Icon",
		Size = UDim2.fromOffset(size, size),
		Position = UDim2.fromOffset(x, y),
		Color = spec.color,
		Radius = 14,
		Stroke = true,
		ZIndex = 4,
		Parent = parent,
	})
	Kit.bevel(tile, 4)
	if icon == "Flag" then
		chequer(tile, size)
	elseif icon == "Trophy" then
		cup(tile, size)
	else
		local n = #spec.glyph
		-- (16 px at least: the shop's fit scale never draws it under 14)
		local ts = math.max(16, if n <= 1 then math.floor(size * 0.62) elseif n == 2 then math.floor(size * 0.5) elseif n == 3 then math.floor(size * 0.36) else math.floor(size * 0.28))
		Kit.text({
			Name = "Glyph",
			Text = spec.glyph,
			Font = Kit.Fonts.Title,
			TextSize = ts,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 1, -4),
			Outline = true,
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
	sf.ScrollBarThickness = SCROLL_BAR
	sf.ScrollBarImageColor3 = C.White
	sf.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	sf.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	sf.Selectable = false
	sf.Visible = false
	sf.ZIndex = 3
	sf.Parent = parent
	Kit.list(sf, ROW_GAP) -- room for the ribbons perched on the next banner or card row
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, PAGE_L)
	pad.PaddingRight = UDim.new(0, PAGE_R)
	pad.PaddingTop = UDim.new(0, PAGE_T)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = sf
	return sf
end

local function makeGrid(parent: Instance, name: string, order: number, cardH: number): (Frame, UIGridLayout)
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundTransparency = 1
	f.Size = UDim2.fromScale(1, 0)
	f.AutomaticSize = Enum.AutomaticSize.Y
	f.LayoutOrder = order
	f.ZIndex = 3
	f.Parent = parent
	local g = Instance.new("UIGridLayout")
	g.CellPadding = UDim2.fromOffset(GAP, ROW_GAP)
	g.CellSize = UDim2.fromOffset(CARD_MIN_W, cardH)
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.Parent = f
	return f, g
end

local function sectionHeader(parent: Instance, text: string, order: number): TextLabel
	local f = Instance.new("Frame")
	f.Name = "Section"
	f.BackgroundTransparency = 1
	f.Size = UDim2.new(1, 0, 0, 34)
	f.LayoutOrder = order
	f.ZIndex = 3
	f.Parent = parent
	local t = label(f, "Title", text, Kit.Fonts.Title, 24, C.Text, true)
	t.Size = UDim2.fromScale(0.6, 1)
	local note = label(f, "Note", "", Kit.Fonts.Body, TEXT, C.SubText)
	note.AnchorPoint = Vector2.new(1, 0)
	note.Position = UDim2.fromScale(1, 0)
	note.Size = UDim2.fromScale(0.5, 1)
	note.TextXAlignment = Enum.TextXAlignment.Right
	note.TextTruncate = Enum.TextTruncate.AtEnd
	return note
end

-- A ribbon perched on the card's top edge: it stands mostly above the card, so it never covers
-- the title band's text. Still (Attention "none"), as every ribbon in the shop is.
local function perch(r: Frame): Frame
	r.Position = UDim2.new(r.Position.X.Scale, r.Position.X.Offset, 0, -(r.Size.Y.Offset - RIBBON_DIP))
	return r
end

local function ownedRibbon(parent: GuiObject): Frame
	local r = perch(Kit.ribbon(parent, "OWNED", C.Green, { Name = "OwnedRibbon", Corner = "TopLeft", Attention = "none" }))
	r.Visible = false
	return r
end

-- The largest whole FredokaOne size from maxSize down to minSize at which text fits width.
local function fitFredoka(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and fredokaWidth(text, size) > width do
		size -= 1
	end
	return size
end

-- A banner's title band, a small pit header: a PanelDark strip across the top with the coloured
-- plate raked off after the title, a yellow and a blue speed slash, and a 3 px outline under it.
-- The title goes in the returned plate's face; layout moves the rake (setWidth), never rebuilds.
local function titleBand(panel: Frame, color: Color3): Kit.RakedPlate
	local z = panel.ZIndex + 1
	local base = Kit.frame({ Name = "Band", Color = C.PanelDark, Radius = 14, Size = UDim2.new(1, 0, 0, BAND_H), ZIndex = z, Parent = panel })
	Kit.frame({ Name = "Square", Color = C.PanelDark, Radius = 0, Size = UDim2.new(1, 0, 0, 14), Position = UDim2.new(0, 0, 1, -14), ZIndex = z, Parent = base })
	Kit.frame({ Name = "BandEdge", Color = C.Outline, Radius = 0, Size = UDim2.new(1, 0, 0, 3), Position = UDim2.fromOffset(0, BAND_H), ZIndex = z, Parent = panel })
	return Kit.rakedPlate(base, color, PLATE_MIN, {
		Name = "Plate",
		PanelHeight = BAND_H,
		Radius = 14,
		PanelColor = C.PanelDark,
		SquareBottom = true,
		Stroke = 3,
		Gloss = true,
		Slashes = BAND_SLASHES,
		ZIndex = z,
	})
end

-- The band's title label, in the plate's face (unrotated, left of the rake).
local function bandTitle(band: Kit.RakedPlate, text: string, size: number, fill: Color3): TextLabel
	local t = Kit.text({
		Name = "Title",
		Text = text,
		Font = Kit.Fonts.Title,
		TextSize = size,
		Color = Kit.inkOn(fill, size),
		Position = UDim2.fromOffset(18, 0),
		Size = UDim2.new(1, -18, 1, 0),
		Outline = true,
		ZIndex = band.face.ZIndex + 1,
		Parent = band.face,
	})
	t.TextTruncate = Enum.TextTruncate.AtEnd
	return t
end

-- Moves a banner band's rake to just past its title (the title steps down to fit narrow banners).
local function layoutBand(band: Kit.RakedPlate, title: TextLabel, text: string, maxSize: number, w: number)
	local room = math.max(PLATE_MIN, w - CUT_ROOM)
	local size = fitFredoka(text, maxSize, 20, room - 56)
	title.TextSize = size
	band.setWidth(math.clamp(fredokaWidth(text, size) + 56, PLATE_MIN, room))
end

local function buildCard(parent: Instance, order: number, kind: Kind, key: string, id: number, price: number, icon: string, title: string, copy: string, preview: boolean): Card
	local cardH = if preview then PRODUCT_H else PASS_H
	local root = Kit.frame({ Name = "Card_" .. key, Color = C.PanelLight, Radius = 14, Stroke = true, LayoutOrder = order, ZIndex = 3, Parent = parent })
	Kit.flatLip(root, 5)
	-- the white title band: raked off into a carbon end-cap with a small chequered flag
	local band = Kit.rakedPlate(root, C.White, CARD_MIN_W - CARD_TWILL, {
		Name = "TitleBand",
		Height = CARD_BAND_H,
		PanelHeight = cardH,
		Radius = 14,
		TwillEnd = true,
		Chequer = { cols = 5, rows = 2, size = 7 }, -- a proper chequer strip, not a lone 2 x 2 square
		ZIndex = 4,
	})
	Kit.frame({ Name = "BandEdge", Color = C.Outline, Radius = 0, Size = UDim2.new(1, 0, 0, 3), Position = UDim2.fromOffset(0, CARD_BAND_H), ZIndex = 4, Parent = root })
	local name = Kit.text({
		Name = "Title",
		Text = title,
		Font = Kit.Fonts.Title,
		TextSize = 22,
		Color = C.Ink,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -14, 1, 0),
		ZIndex = band.face.ZIndex + 1,
		Parent = band.face,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local top = CARD_BAND_H + 3 + 9
	iconTile(root, icon, ICON, 12, top)
	local d = label(root, "Copy", copy, Kit.Fonts.Body, TEXT, C.SubText)
	d.Position = UDim2.fromOffset(ICON + 24, top)
	d.Size = UDim2.new(1, -(ICON + 36), 0, 44)
	d.TextWrapped = true
	d.TextYAlignment = Enum.TextYAlignment.Top
	d.TextTruncate = Enum.TextTruncate.AtEnd

	local value: TextLabel?, caption: TextLabel?, chipF: Frame?, chipT: TextLabel? = nil, nil, nil, nil
	if preview then
		local v = label(root, "Value", "", Kit.Fonts.Number, 30, C.Cash, true)
		v.Position = UDim2.fromOffset(14, top + ICON + 4)
		v.Size = UDim2.new(1, -28, 0, 36)
		v.TextTruncate = Enum.TextTruncate.AtEnd
		local cap = label(root, "Caption", "", Kit.Fonts.Body, TEXT, C.SubText)
		cap.Position = UDim2.fromOffset(14, top + ICON + 40)
		cap.Size = UDim2.new(1, -28, 0, 20)
		cap.TextTruncate = Enum.TextTruncate.AtEnd
		local f = Kit.frame({
			Name = "Status",
			Color = C.Gold,
			Radius = 10,
			Stroke = true,
			Size = UDim2.fromOffset(0, 30),
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -12, 0, top + ICON + 7),
			ZIndex = 5,
			Parent = root,
		})
		f.AutomaticSize = Enum.AutomaticSize.X
		Kit.padding(f, 10, 0)
		local t = Kit.text({
			Name = "Text",
			Font = Kit.Fonts.Title,
			TextSize = 18,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			Outline = true,
			ZIndex = 6,
			Parent = f,
		})
		f.Visible = false
		value, caption, chipF, chipT = v, cap, f, t
	end

	local button = Kit.robuxButton({
		Name = "Buy",
		Price = price,
		Size = UDim2.new(1, -24, 0, BUY_H),
		Position = UDim2.new(0, 12, 1, -(BUY_H + 17)),
		TextSize = 26,
		ZIndex = 5,
		Attention = "none",
		OnClick = function()
			Shop.prompt(key)
		end,
		Parent = root,
	})
	button.Selectable = true
	root.Size = UDim2.fromOffset(CARD_MIN_W, cardH)

	local spec = RIBBONS[key]
	local ribbon = if spec then perch(Kit.ribbon(root, spec.text, spec.color, { Corner = "TopLeft", Attention = "none" })) else nil
	return {
		key = key,
		kind = kind,
		id = id,
		price = price,
		order = order,
		root = root,
		band = band,
		title = name,
		button = button,
		value = value,
		caption = caption,
		chip = chipF,
		chipText = chipT,
		ribbon = ribbon,
		owned = if kind == "Pass" then ownedRibbon(root) else nil,
	}
end

local function buildHero(): Hero
	local root = Kit.frame({ Name = "Hero", Color = C.PanelLight, Radius = 14, Stroke = true, LayoutOrder = 2, ZIndex = 3 })
	Kit.flatLip(root, 6)
	root.Size = UDim2.new(1, 0, 0, HERO_H)
	local band = titleBand(root, C.Yellow)

	local art = Kit.frame({ Name = "Art", Color = C.Carbon, Radius = 12, Stroke = true, ZIndex = 4, Parent = root })
	art.ClipsDescendants = true
	Kit.gradient(art, Color3.fromRGB(150, 175, 230), Color3.new(1, 1, 1), 90)
	local viewport = Instance.new("ViewportFrame")
	viewport.Name = "Car"
	viewport.BackgroundTransparency = 1
	viewport.Size = UDim2.fromScale(1, 1)
	viewport.Ambient = Color3.fromRGB(150, 150, 160)
	viewport.LightColor = Color3.fromRGB(255, 252, 245)
	viewport.LightDirection = Vector3.new(-0.6, -1, -0.4)
	viewport.ZIndex = 6
	viewport.Parent = art
	local camera = Instance.new("Camera")
	camera.FieldOfView = CAM_FOV
	camera.Parent = viewport
	viewport.CurrentCamera = camera
	-- shown until the car model is in (or when there is none)
	local fallback = iconTile(art, "Wing", 96, 0, 0)
	fallback.AnchorPoint = Vector2.new(0.5, 0.5)
	fallback.Position = UDim2.fromScale(0.5, 0.5)

	local title = bandTitle(band, HERO.title, 30, C.Yellow)
	local tagline = label(root, "Tagline", HERO.tagline, Kit.Fonts.Title, 20, C.Yellow, true)
	tagline.TextTruncate = Enum.TextTruncate.AtEnd
	local bullets: { TextLabel } = {}
	for i, text in HERO.bullets do
		local b = label(root, "Bullet" .. i, "+ " .. text, Kit.Fonts.Body, TEXT, C.Text)
		b.TextTruncate = Enum.TextTruncate.AtEnd
		bullets[i] = b
	end
	local note = label(root, "Note", HERO.owned, Kit.Fonts.Body, TEXT, C.SubText)
	note.TextTruncate = Enum.TextTruncate.AtEnd
	note.Visible = false
	local pass = ShopConfig.PassByKey[HERO_KEY]
	local button = Kit.robuxButton({
		Name = "Buy",
		Price = if pass then pass.price else 0,
		Size = UDim2.fromOffset(240, 60),
		TextSize = 30,
		ZIndex = 6,
		Attention = "none",
		OnClick = function()
			Shop.prompt(HERO_KEY)
		end,
		Parent = root,
	})
	button.Selectable = true
	local spec = RIBBONS[HERO_KEY] or { text = "POPULAR", color = C.Red }
	local ribbon = perch(Kit.ribbon(root, spec.text, spec.color, { Corner = "TopLeft", Attention = "none" }))
	return {
		root = root,
		band = band,
		art = art,
		viewport = viewport,
		camera = camera,
		fallback = fallback,
		title = title,
		tagline = tagline,
		bullets = bullets,
		note = note,
		button = button,
		ribbon = ribbon,
		owned = ownedRibbon(root),
		model = nil,
		focus = Vector3.zero,
		extent = Vector3.zero,
		aspect = 1,
		distance = 30,
		angle = math.rad(35),
	}
end

local function rewardChip(parent: Instance, name: string, color: Color3, order: number): (Frame, TextLabel)
	local f = Kit.frame({ Name = name, Color = C.Carbon, Radius = 12, Stroke = true, Size = UDim2.fromOffset(0, 40), LayoutOrder = order, ZIndex = 5, Parent = parent })
	f.AutomaticSize = Enum.AutomaticSize.X
	Kit.padding(f, 14, 0)
	local t = Kit.text({
		Name = "Text",
		Font = Kit.Fonts.Title,
		TextSize = 22,
		Color = color,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(0, 1),
		AutoX = true,
		Outline = true,
		ZIndex = 6,
		Parent = f,
	})
	return f, t
end

local function buildStarter(): Starter
	local root = Kit.frame({ Name = "Starter", Color = C.PanelLight, Radius = 14, Stroke = true, LayoutOrder = 1, ZIndex = 3 })
	Kit.flatLip(root, 6)
	root.Size = UDim2.new(1, 0, 0, STARTER_H)
	root.Visible = false
	local band = titleBand(root, C.Pink)
	local title = bandTitle(band, "STARTER PACK", 30, C.Pink)
	-- the two reward chips sit in a row (their widths follow the live cash value)
	local rewards = Instance.new("Frame")
	rewards.Name = "Rewards"
	rewards.BackgroundTransparency = 1
	rewards.Position = UDim2.fromOffset(18, BAND_H + 14)
	rewards.Size = UDim2.new(1, -36, 0, 40)
	rewards.ZIndex = 4
	rewards.Parent = root
	Kit.list(rewards, 10, true)
	local cashChip, cashText = rewardChip(rewards, "Cash", C.Cash, 1)
	local boostChip, boostText = rewardChip(rewards, "Boost", C.Yellow, 2)
	local timer = label(root, "Timer", "", Kit.Fonts.Title, 20, C.Text, true)
	timer.Size = UDim2.new(1, -36, 0, 26)
	local product = ShopConfig.ProductByKey[STARTER_KEY]
	local button = Kit.robuxButton({
		Name = "Buy",
		Price = if product then product.price else 0,
		Size = UDim2.fromOffset(200, 64),
		TextSize = 30,
		ZIndex = 6,
		Attention = "none",
		OnClick = function()
			Shop.prompt(STARTER_KEY)
		end,
		Parent = root,
	})
	button.Selectable = true
	local spec = RIBBONS[STARTER_KEY] or { text = "LIMITED", color = C.Red }
	perch(Kit.ribbon(root, spec.text, spec.color, { Corner = "TopRight", Attention = "none" }))
	return {
		root = root,
		band = band,
		title = title,
		rewards = rewards,
		compact = false,
		cashChip = cashChip,
		cashText = cashText,
		boostChip = boostChip,
		boostText = boostText,
		timer = timer,
		button = button,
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
	h.fallback.Visible = false
	frameHero(h)
end

-- The title on the yellow band; under it the art on the left, copy and the big button on the
-- right; the art gives way on narrow pages.
local function layoutHero(h: Hero, w: number)
	local ht = HERO_H
	layoutBand(h.band, h.title, HERO.title, 30, w)
	local top = BAND_H + 3 + 10
	local artW = math.floor(w * 0.4)
	if w - artW < 270 then
		artW = math.max(0, w - 270)
	end
	if artW < 130 then
		artW = 0
	end
	h.art.Visible = artW > 0
	local artH = ht - top - 6 - 12
	h.art.Position = UDim2.fromOffset(12, top)
	h.art.Size = UDim2.fromOffset(math.max(0, artW - 12), artH)
	h.aspect = math.max(1, artW - 12) / math.max(1, artH)
	local x = if artW > 0 then artW + 14 else 18
	local tw = w - x - 16
	h.tagline.Position = UDim2.fromOffset(x, top - 1)
	h.tagline.Size = UDim2.fromOffset(tw, 24)
	-- the tagline spells "GRAND PRIX" out: a narrow hero steps its size down to fit (14 px floor)
	h.tagline.TextSize = fitFredoka(HERO.tagline, 20, 14, tw)
	for i, b in h.bullets do
		b.Position = UDim2.fromOffset(x, top + 27 + (i - 1) * 22)
		b.Size = UDim2.fromOffset(tw, 22)
	end
	local btnW = math.min(tw, 260)
	h.button.Position = UDim2.fromOffset(x, ht - 6 - 14 - 60)
	h.button.Size = UDim2.fromOffset(even(btnW), 60)
	h.note.Position = UDim2.fromOffset(x, top + 27) -- shown in place of the bullets once owned
	h.note.Size = UDim2.fromOffset(tw, 22)
	frameHero(h)
end

local function layoutStarter(st: Starter, w: number)
	local wide = w >= STARTER_WIDE_W
	local h = if wide then STARTER_H else STARTER_NARROW_H
	st.root.Size = UDim2.new(1, 0, 0, h)
	st.compact = w < STARTER_COMPACT_W
	local ts = if st.compact then 18 else 22
	st.cashText.TextSize = ts
	st.boostText.TextSize = ts
	layoutBand(st.band, st.title, "STARTER PACK", if st.compact then 26 else 30, w)
	local top = BAND_H + 3
	st.timer.Position = UDim2.fromOffset(18, top + 57)
	if wide then
		-- copy on the left, the big button on the right
		st.rewards.Size = UDim2.new(1, -(36 + 200 + 18), 0, 40)
		st.button.Position = UDim2.new(1, -(18 + 200), 0, top + math.floor((h - 6 - top - 64) / 2))
		st.button.Size = UDim2.fromOffset(200, 64)
	else
		st.rewards.Size = UDim2.new(1, -36, 0, 40)
		st.button.Position = UDim2.new(0, 18, 1, -(6 + 14 + 64))
		st.button.Size = UDim2.new(1, -36, 0, 64)
	end
end

-- Toasts live in their own ScreenGui above every panel, so a toast fired while another panel
-- (Rewards, the HQ tablet) is open is never drawn underneath it. White card, dark ink: crisp.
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
	holder.Size = UDim2.fromOffset(TOAST_W, TOAST_H) -- even, so the centred card stays on whole pixels
	holder.ZIndex = 20
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	local panel = Kit.frame({ Name = "Toast", Color = C.White, Radius = 14, Stroke = true, ZIndex = 20, Parent = holder })
	panel.Visible = false
	Kit.bevel(panel, 4)
	local mark = Kit.frame({ Name = "Mark", Color = C.Gold, Radius = 8, Stroke = true, Size = UDim2.fromOffset(20, 20), Position = UDim2.fromOffset(16, 20), ZIndex = 21, Parent = panel })
	local text = Kit.text({
		Name = "Text",
		Font = Kit.Fonts.Body,
		TextSize = 18,
		Color = C.Ink,
		Wrapped = true,
		Position = UDim2.fromOffset(48, 0),
		Size = UDim2.new(1, -64, 1, -4),
		ZIndex = 21,
		Parent = panel,
	})
	text.TextTruncate = Enum.TextTruncate.AtEnd
	return { gui = gui, holder = holder, panel = panel, text = text, mark = mark, scale = scale }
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
	t.mark.BackgroundColor3 = if kind == "Bad" then C.Red elseif kind == "Good" then C.Green else C.Gold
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

type BuyMode = "Buy" | "Owned" | "OffSale" | "Pending" | "Done"

local function styleBuy(b: TextButton, mode: BuyMode, price: number?, text: string?)
	local fill = if mode == "Buy" then C.Robux elseif mode == "Owned" or mode == "Done" then C.Green else C.Disabled
	b:SetAttribute("BaseColor", fill)
	b.BackgroundColor3 = fill
	b.TextColor3 = C.Text
	b.Active = mode == "Buy"
	if mode == "Buy" then
		b.RichText = true
		setText(b, Kit.robuxRich(price or 0))
	else
		b.RichText = false
		setText(b, text or (if mode == "Owned" then "OWNED" elseif mode == "Pending" then "OPENING..." else "OFF SALE"))
	end
end

local function refreshBuyButton(b: TextButton, kind: Kind, key: string, id: number, fallback: number)
	if kind == "Pass" and ownsPass(key) then
		styleBuy(b, "Owned", nil, "OWNED")
		return
	end
	if (pendingUntil[key] or 0) > os.clock() then
		styleBuy(b, "Pending", nil, "OPENING...")
		return
	end
	local price, forSale = priceFor(kind, id, fallback)
	if not forSale then
		styleBuy(b, "OffSale", nil, "OFF SALE")
	else
		styleBuy(b, "Buy", price)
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
		t.TextColor3 = Kit.inkOn(f.BackgroundColor3, 18)
		f.Visible = true
	else
		f.Visible = false
	end
end

local function boostRemaining(): number
	return math.max(0, boostEnds - os.clock())
end

-- Mirrors Monetization: with a complete plot the Season Fee product starts the New Season at
-- once (plot and cash reset); otherwise it is kept as a prepaid fee.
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

-- The Season Fees already held cover every season left: one more could never be used.
local function feesCovered(): boolean
	local rebirths = num(State.get("rebirths"))
	local credit = num(State.get("seasonCredit")) or 0
	return rebirths ~= nil and rebirths + credit >= FINAL_REBIRTH
end

-- A Save My Streak is already held: a second one would add nothing.
local function streakSaved(): boolean
	local daily = State.get("daily")
	return type(daily) == "table" and daily.saved == true
end

-- Cash an income pack (or the Starter Pack) pays right now; mirrors Monetization.grant.
local function cashValueOf(p: Product): number?
	local rate = num(State.get("incomeRate")) or 0
	if p.kind == "IncomeMinutes" then
		return math.max(INCOME_FLOOR, p.amount * 60 * rate)
	elseif p.kind == "StarterPack" then
		return math.max(p.cashFloor or INCOME_FLOOR, p.amount * 60 * rate)
	end
	return nil
end

local function refreshProducts(u: Ui)
	local raceBoosts = num(State.get("raceBoosts")) or 0
	local credit = num(State.get("seasonCredit")) or 0
	local fee = num(State.get("seasonFee")) or 0
	local saved = streakSaved()
	-- No per-second readout here: the only per-second income the player sees is the
	-- AI drivers' rate (TopBar), and only once one is hired. incomeRate still prices
	-- the packs (cashValueOf), shown as a lump sum on each card.
	local complete = plotComplete()
	for _, card in u.productCards do
		local p = ShopConfig.ProductByKey[card.key]
		if not p then
			continue
		end
		local value, caption = "", ""
		local chipText: string?, chipColor: Color3? = nil, nil
		if p.kind == "IncomeMinutes" then
			value = "+" .. Format.cash(cashValueOf(p) or 0)
			caption = "At your income right now"
		elseif p.kind == "Boost" then
			value = tostring(p.amount) -- (the unit in the caption keeps it short beside the ON chip)
			caption = "Minutes of double cash"
			local left = boostRemaining()
			if left > 0 then
				chipText, chipColor = "ON " .. Format.clock(left), C.Purple
			end
		elseif p.kind == "RaceBoost" then
			value = "X" .. tostring(p.amount)
			caption = "Next race prize"
			if raceBoosts > 0 then
				chipText, chipColor = ("%d READY"):format(raceBoosts), C.Gold
			end
		elseif p.kind == "SeasonFee" then
			value = Format.cash(fee)
			caption = if complete then "Starts the New Season now" else "Kept for your next season"
			if credit > 0 then
				chipText, chipColor = ("%d PAID"):format(credit), C.Gold
			end
		elseif p.kind == "StreakSave" then
			value = "1 DAY"
			caption = "Grace for a missed day"
			if saved then
				chipText, chipColor = "SAFE", C.Green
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
				setText(card.caption, "This is the final season")
			end
			styleBuy(card.button, "OffSale", nil, "FINAL SEASON")
		elseif p.kind == "SeasonFee" and feesCovered() then
			if card.caption then
				setText(card.caption, "Every season left is paid for")
			end
			styleBuy(card.button, "Done", nil, "ALL PAID")
		elseif p.kind == "StreakSave" and saved then
			styleBuy(card.button, "Done", nil, "STREAK SAVED")
		else
			refreshBuyButton(card.button, "Product", card.key, card.id, card.price)
		end
	end
end

local function refreshStarter(u: Ui)
	local st = u.starter
	local left = starterLeft()
	local live = left > 0
	if st.root.Visible ~= live then
		st.root.Visible = live
	end
	if not live then
		return
	end
	local product = ShopConfig.ProductByKey[STARTER_KEY]
	if product then
		-- (unabbreviated, so the narrow banner drops the CASH word to keep both chips on the row)
		local cash = "+" .. Format.cash(cashValueOf(product) or 0)
		setText(st.cashText, if st.compact then cash else cash .. " CASH")
		setText(st.boostText, ("2X %d MINUTES"):format(product.boostMinutes or 0))
		refreshBuyButton(st.button, "Product", STARTER_KEY, product.id, product.price)
	end
	local t = math.ceil(left)
	setText(st.timer, ("OFFER ENDS IN %d:%02d"):format(t // 60, t % 60))
end

local function refreshPasses(u: Ui)
	for _, card in u.passCards do
		refreshBuyButton(card.button, "Pass", card.key, card.id, card.price)
		local owned = ownsPass(card.key)
		-- owned passes are clearly marked and move to the end of the grid
		card.root.LayoutOrder = if owned then card.order + 1000 else card.order
		card.root.BackgroundColor3 = if owned then C.PanelDark else C.PanelLight
		local r = card.ribbon
		if r then
			r.Visible = not owned
		end
		local o = card.owned
		if o then
			o.Visible = owned
		end
	end
	local pass = ShopConfig.PassByKey[HERO_KEY]
	if pass then
		refreshBuyButton(u.hero.button, "Pass", HERO_KEY, pass.id, pass.price)
	end
	local owned = ownsPass(HERO_KEY)
	u.hero.note.Visible = owned
	for _, b in u.hero.bullets do
		b.Visible = not owned
	end
	u.hero.ribbon.Visible = not owned
	u.hero.owned.Visible = owned
end

local function refreshAll()
	local u = ui
	if not u then
		return
	end
	refreshPasses(u)
	refreshProducts(u)
	refreshStarter(u)
end

------------------------------------------------------------------------------------------------
-- Layout and fit

local function tabText(tab: Tab, narrow: boolean): string
	if tab == "Passes" then
		return "PASSES"
	end
	return if narrow then "BOOSTS" else "CASH & BOOSTS"
end

local function tabsWidth(narrow: boolean): number
	local total = 0
	for i, tab in TABS do
		total += even(fredokaWidth(tabText(tab, narrow), 20) + 32) + (if i > 1 then TAB_GAP else 0)
	end
	return total
end

-- The tabs sit on the pit header's dark stretch between the speed slashes and the chequered
-- end-cap (Kit lays that stretch out as win.mid for the window's width). When even the short
-- labels do not fit there, the plate and the title give way and the tabs start at the left.
local function placeTabs(u: Ui)
	local w = layoutW
	if w <= 0 then
		return
	end
	local midL, midR = 12, w - 80
	local mid = u.mid
	if mid then
		midL = mid.Position.X.Offset
		midR = w + mid.Size.X.Offset
	end
	local onPlate, narrow, x = true, false, midL
	if midL + tabsWidth(false) <= midR - 8 then
		narrow = false
	elseif midL + tabsWidth(true) <= midR - 8 then
		narrow = true
	else
		onPlate, x = false, 12
		narrow = x + tabsWidth(false) > midR - 8
	end
	local rake = u.rake
	if rake then
		for _, child in rake.root:GetChildren() do
			if child:IsA("GuiObject") and child ~= rake.cap and child.Visible ~= onPlate then
				child.Visible = onPlate
			end
		end
	end
	u.title.Visible = onPlate
	for _, tab in TABS do
		local b = u.tabButtons[tab]
		local text = tabText(tab, narrow)
		setText(b, text)
		local tw = even(fredokaWidth(text, 20) + 32)
		b.Position = UDim2.fromOffset(x, math.floor((HEADER_H - TAB_H) / 2))
		b.Size = UDim2.fromOffset(tw, TAB_H)
		x += tw + TAB_GAP
	end
end

-- A card's title band: the rake leaves the carbon end-cap CARD_TWILL wide; the title steps down
-- to fit what is left of the white plate.
local function layoutCards(cards: { Card }, cellW: number)
	local pw = math.max(80, cellW - CARD_TWILL)
	local room = pw - (math.ceil(CARD_BAND_H / 2 * math.tan(math.rad(Kit.RAKE))) + 4) - 14 - 4 -- the face, the label's inset, a little air
	for _, card in cards do
		card.band.setWidth(pw)
		card.title.TextSize = fitFredoka(card.title.Text, 22, 16, room)
	end
end

local function applyLayout(u: Ui, w: number, h: number)
	if w == layoutW and h == layoutH then
		return
	end
	layoutW, layoutH = w, h
	placeTabs(u)
	-- body: the pages' content width (padding and scroll bar off)
	local contentW = w - 2 * BODY_PAD - PAGE_L - PAGE_R - SCROLL_BAR
	layoutHero(u.hero, contentW)
	layoutStarter(u.starter, contentW)
	local cols = math.max(1, math.floor((contentW + GAP) / (CARD_MIN_W + GAP)))
	local cellW = math.floor((contentW - GAP * (cols - 1)) / cols)
	for _, g in u.grids do
		g.CellSize = UDim2.fromOffset(cellW, g.CellSize.Y.Offset)
	end
	layoutCards(u.passCards, cellW)
	layoutCards(u.productCards, cellW)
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
	local s = math.clamp(math.min(size.X / 1280, size.Y / 760), MIN_SCALE, 1.15)
	if touchDevice() then
		s = math.max(s, TOUCH_MIN_SCALE)
	end
	return s
end

-- Tachometer footprint when its frame is not measurable yet (mirrors DriveHud's fit rule).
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

local topBar: any = nil -- the TopBar module once registerTopBar has it

-- The side menu's right edge (gui px), when the window can sit right of it and still be roomy.
local MENU_CLEAR_W = 700 -- px right of the side menu the window needs to sit there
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
	-- right of the side menu where there is room, so the window never covers its buttons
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
		size = Vector2.new(even(math.min(MAX_W, w / s) - 1), even(math.min(MAX_H, h / s) - 1)),
		backdrop = clear,
	}
end

local function applyFit(u: Ui, fit: Fit)
	u.fitScale.Scale = fit.scale
	-- the fit scales from the holder's top-left corner, which is kept on a whole pixel
	local half = fit.size * fit.scale / 2
	u.holder.Position = UDim2.fromOffset(math.floor(fit.centre.X - half.X), math.floor(fit.centre.Y - half.Y))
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

-- Outlines the SHOP button while the shop is open (TopBar.setActive, as the HQ tablet does).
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

local function styleTab(b: TextButton, on: boolean)
	local fill = if on then C.Yellow else C.PanelDark
	b:SetAttribute("BaseColor", fill)
	b.BackgroundColor3 = fill
	b.TextColor3 = if on then C.Ink else C.Text
end

local function selectTab(tab: Tab)
	local u = ui
	if not u then
		return
	end
	currentTab = tab
	for name, page in u.pages do
		local on = name == tab
		page.Visible = on
		styleTab(u.tabButtons[name], on)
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
		if not h.root.Visible or not h.art.Visible or not h.root:IsDescendantOf(u.pages.Passes) or not u.pages.Passes.Visible then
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
		toast(("%s is coming soon!"):format(name), "Info")
		return
	end
	if key == STARTER_KEY and starterLeft() <= 0 then
		toast("The Starter Pack offer has ended.", "Info")
		return
	end
	if id == 0 then
		-- not created on Roblox yet (an unpublished place): say so kindly instead of failing
		toast(("Almost there! %s goes on sale when the game launches."):format(name), "Info")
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
	if kind == "Product" and key == "SeasonFee" and feesCovered() then
		toast("Your Season Fees already cover every season left.", "Info")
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

function Shop.price(key: string): number
	local kind, id, fallback = findItem(key)
	if not kind then
		return 0
	end
	local price = priceFor(kind, id, fallback)
	return price
end

function Shop.priceText(key: string): string
	local kind = findItem(key)
	if not kind then
		return ""
	end
	return robuxPlain(Shop.price(key))
end

function Shop.priceRich(key: string): string
	return Kit.robuxRich(Shop.price(key))
end

function Shop.owns(key: string): boolean
	return ownsPass(key)
end

function Shop.cashValue(key: string): number?
	local p = ShopConfig.ProductByKey[key]
	return if p then cashValueOf(p) else nil
end

function Shop.starterLeft(): number
	return starterLeft()
end

-- Opens the timed Starter Pack offer once per session (Offers calls it when its popup first shows).
function Shop.startStarter(seconds: number)
	if starterDone or starterEnds ~= 0 or seconds <= 0 then
		return
	end
	starterEnds = os.clock() + seconds
	starterEvent:Fire()
	refreshAll()
end

------------------------------------------------------------------------------------------------
-- Build

-- The pit header's plate: the team colour, or yellow before a team is claimed. A dark primary
-- (navy, racing green) falls back to the livery colour that reads on the dark header.
local function teamAccent(): Color3
	local id = player:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	if not team then
		return C.Yellow
	end
	for _, hex in { team.primary, team.secondary, team.accent } do
		local c = Color3.fromHex(hex)
		local _, _, v = c:ToHSV()
		if v >= 0.45 then
			return c
		end
	end
	return C.Yellow
end

local function build(): Ui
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
	holder.Size = UDim2.fromOffset(MAX_W, MAX_H) -- top-left on a whole pixel (applyFit)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Name = "FitScale"
	fitScale.Parent = holder

	local win = Kit.window({
		Name = "Window",
		Size = UDim2.fromScale(1, 1),
		Accent = teamAccent(),
		Title = "SHOP",
		PlateW = math.max(PLATE_MIN, fredokaWidth(" SHOP", 30) + 34 + 56), -- the glyph is about 34 px
		HeaderHeight = HEADER_H,
		ZIndex = 2,
		OnClose = function()
			Shop.close()
		end,
		Parent = holder,
	})
	local window = win.root
	window.Active = true -- clicks inside the window never reach the backdrop
	window.AnchorPoint = Vector2.new(0.5, 0.5) -- the pop-in grows from the centre
	window.Position = UDim2.fromScale(0.5, 0.5)
	win.title.RichText = true
	win.title.Text = ('<font family="%s" weight="bold">%s</font> SHOP'):format(BUILDER, Kit.ROBUX)
	local popScale = Instance.new("UIScale")
	popScale.Name = "PopScale"
	popScale.Parent = window

	-- Tabs, in the header after the plate (placeTabs) -------------------------------------------
	local tabButtons: { [Tab]: TextButton } = {}
	for _, tab in TABS do
		local b = Kit.button({
			Name = "Tab_" .. tab,
			Text = tabText(tab, false),
			Color = C.PanelDark,
			TextColor = C.Text,
			TextSize = 20,
			Size = UDim2.fromOffset(120, TAB_H),
			ZIndex = win.header.ZIndex + 4,
			OnClick = function()
				selectTab(tab)
			end,
			Parent = win.header,
		})
		b.Selectable = true
		tabButtons[tab] = b
	end

	-- Body ---------------------------------------------------------------------------------------
	local passesPage = makePage(win.body, "Passes")
	local productsPage = makePage(win.body, "Products")
	local grids: { UIGridLayout } = {}

	local starter = buildStarter()
	starter.root.Parent = passesPage
	local hero = buildHero()
	hero.root.Parent = passesPage

	-- Passes (the hero pass has its own card)
	local passGrid, passLayout = makeGrid(passesPage, "PassGrid", 3, PASS_H)
	table.insert(grids, passLayout)
	local passCards: { Card } = {}
	for i, p in ShopConfig.Passes do
		if p.key ~= HERO_KEY and not UNRELEASED[p.key] then
			local card = buildCard(passGrid, i, "Pass", p.key, p.id, p.price, p.icon, p.name, SHORT[p.key] or p.desc, false)
			table.insert(passCards, card)
		end
	end

	-- Products, grouped (the Starter Pack has its banner on the passes page)
	local productCards: { Card } = {}
	for gi, group in PRODUCT_GROUPS do
		sectionHeader(productsPage, group.title, gi * 2 - 1)
		local grid, layout = makeGrid(productsPage, "Group" .. gi, gi * 2, PRODUCT_H)
		table.insert(grids, layout)
		for i, p in ShopConfig.Products do
			if group.kinds[p.kind] then
				local card = buildCard(grid, i, "Product", p.key, p.id, p.price, p.icon, p.name, SHORT[p.key] or p.desc, true)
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
		header = win.header,
		title = win.title,
		rake = win.rake,
		mid = win.mid,
		tabButtons = tabButtons,
		pages = { Passes = passesPage, Products = productsPage },
		grids = grids,
		hero = hero,
		starter = starter,
		passCards = passCards,
		productCards = productCards,
		toast = buildToast(),
		close = win.close,
	}
	-- Kit re-lays the header's dark stretch out when the window's width settles: the tabs follow
	local mid = win.mid
	if mid then
		mid:GetPropertyChangedSignal("Position"):Connect(function()
			placeTabs(u)
		end)
		mid:GetPropertyChangedSignal("Size"):Connect(function()
			placeTabs(u)
		end)
	end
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
	applyLayout(u, MAX_W, MAX_H) -- a first layout, so nothing shows unplaced before the fit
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
	player:GetAttributeChangedSignal("RaceFinished"):Connect(refit)
	player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		local open = player:GetAttribute("OpenPanel")
		if isOpen and open ~= nil and open ~= PANEL_NAME then
			Shop.close()
		end
	end)
	starterEvent.Event:Connect(function()
		refreshStarter(u)
	end)
	player:GetAttributeChangedSignal("TeamId"):Connect(function()
		u.header.BackgroundColor3 = teamAccent()
	end)

	State.Changed:Connect(function(key: string)
		if key == "boostSeconds" then
			onBoostChanged()
		end
		if key == "passes" then
			refreshPasses(u)
		elseif PRODUCT_KEYS[key] then
			refreshProducts(u)
			refreshStarter(u)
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
					toast(("%s unlocked!"):format(p.name), "Good")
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
			if purchased and p.key == STARTER_KEY then
				endStarter() -- one per session
			end
			if purchased and isOpen then
				toast(("Purchase complete: %s!"):format(p.name), "Good")
			end
		end
		refreshAll()
	end)

	-- 1 Hz: the active-boost and Starter Pack countdowns, and the offer running out
	task.spawn(function()
		while true do
			task.wait(1)
			if starterEnds > 0 and not starterDone and os.clock() >= starterEnds then
				endStarter()
			end
			if isOpen then
				refreshProducts(u)
				refreshStarter(u)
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
