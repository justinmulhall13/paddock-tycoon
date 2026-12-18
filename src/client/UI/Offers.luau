--!strict
-- Timed Robux offers and cash nudges.
--
--   * STARTER PACK popup: about 10 minutes after the first Sync (once a paddock is claimed, and only
--     while no other panel is open, the how-to-play cards are done (the LocalPlayer attribute
--     TutorialOpen, UI/Tutorial), the player is on foot and not in a race), a pink LIMITED
--     window offers the Starter Pack (Config/Shop "StarterPack": a cash bundle plus 2x cash) with
--     a real countdown. It shows once per session and closes with the X, the backdrop or
--     gamepad B. Opening it starts the offer's clock (Shop.startStarter): until it runs out, a
--     STARTER button with the time left sits in the TopBar side menu and reopens it, and the shop
--     shows the offer as a banner. When the clock runs out or the pack is bought, all of that goes.
--     The window has Kit's pit header (pink plate raked off, speed slashes, the red X) and kerb;
--     the title sits on the plate right of the still LIMITED ribbon. The buy button stays a
--     plain, still green Robux button.
--   * NOT ENOUGH CASH card: when a buy fails for cash (Notify's "Need $x more ..." toast fires
--     Notify.Shortfall), a small white card (232 x 94) beside the cash display offers the smallest
--     instant-cash pack that covers the gap, at most once every few minutes, and hides itself
--     after a few seconds, never while the how-to-play cards are due (they ring the cash panel).
--     Other modules can call Offers.notEnoughCash(shortfall) directly.
--
-- Every price and product comes from Config/Shop through Shop (live prices, the id-0 message).
--
-- Public API:
--   Offers.init()
--   Offers.openStarter(unasked: boolean?)   reopen the Starter Pack popup while the offer runs
--   Offers.notEnoughCash(shortfall: number?)   suggest a cash pack (rate-limited)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local ShopConfig = require(Shared.Config.Shop)
local Races = require(Shared.Config.Races)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Kit)
local Shop = require(script.Parent.Shop)
local TopBar = require(script.Parent.TopBar)
local Notify = require(script.Parent.Notify)
local State = require(script.Parent.Parent.State)
local DriveController = require(script.Parent.Parent.Controllers.DriveController)

local Offers = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_NAME = "Offer" -- shared LocalPlayer attribute "OpenPanel"
local STARTER_KEY = "StarterPack"
local STARTER_BUTTON = "STARTER" -- TopBar side-menu key (TopBar.ORDER places it after SHOP)
local STARTER_DELAY = 600 -- seconds after the first Sync before the popup may show (was 90: too pushy)
local STARTER_SECONDS = 15 * 60 -- the offer's real countdown
local WAIT_STEP = 2 -- seconds between checks while the popup waits for a quiet moment

local SUGGEST_GAP = 180 -- seconds between two cash-pack suggestions
local SUGGEST_SECONDS = 9 -- the suggestion hides itself after this
local SUGGEST_FIRST = 20 -- no suggestion in the first seconds after joining
local SUGGEST_GREEN = Color3.fromRGB(0, 140, 86) -- dark green: reads on the white card

-- Popup size in logical pixels; a UIScale fits it to the screen. The body content (kicker, tiles,
-- timer, buy button) is 244 px tall with 9 px to spare under it, below the pit header and kerb
-- (Kit.windowBodyTop: 72 px under a 56 px header).
local HEADER_H = 56
local BODY_PAD = 14 -- Kit.window's body padding
local BODY_CONTENT = 244 + 9
local POP_W, POP_H = 480, Kit.windowBodyTop(HEADER_H) + 2 * BODY_PAD + BODY_CONTENT
local TITLE = "STARTER PACK"
local TITLE_SIZE = 30 -- Kit.window's title size under a header of 52 px and up
local RIBBON = "LIMITED"
local RIBBON_SIZE = 18 -- Kit.ribbon's default text size
local TILE_H = 96
local BUY_H = 68
local POP_MIN_TEXT = 18 -- the smallest text in the popup
local MIN_SCALE = math.ceil(Kit.safeScale(0, POP_MIN_TEXT) * 100) / 100
local TOUCH_MIN_SCALE = 0.85
local MAX_SCALE = 1.2
local MARGIN = 16
local BLEED = 240 -- the backdrop reaches past the safe area (notches) by this much
local BACKDROP_ALPHA = 0.45

local CARD_W, CARD_H = 232, 94 -- drawn at the TopBar's whole-number scale; the buy button's
-- 3 px outline starts at y 47, clear of the 14 px line above it (y 29..45)
local CARD_BUY_H = 34
local CARD_GAP = 12
local BOTTOM_GAP = 120 -- px from the bottom when the card drops to bottom centre (clears the jump button)

local POP_IN = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local LOCKED_STATES: { [string]: boolean } = {
	[Races.States.Grid] = true,
	[Races.States.Lights] = true,
	[Races.States.Racing] = true,
	[Races.States.Finishing] = true,
	[Races.States.Results] = true,
}

------------------------------------------------------------------------------------------------
-- Helpers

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

local function clock(seconds: number): string
	local t = math.max(0, math.ceil(seconds))
	return ("%d:%02d"):format(t // 60, t % 60)
end

local function raceState(): string
	local s = workspace:GetAttribute("RaceState")
	return if type(s) == "string" then s else Races.States.Idle
end

-- In a race (an entrant from the grid to the results), or the timing tower is up.
local function racing(): boolean
	local s = raceState()
	if s == Races.States.Racing or s == Races.States.Finishing then
		return true
	end
	local id = workspace:GetAttribute("RaceId")
	return id ~= nil and player:GetAttribute("RaceEntered") == id and LOCKED_STATES[s] == true
end

local function celebrating(): boolean
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local gui = pg and pg:FindFirstChild("Celebrate")
	local root = gui and gui:FindFirstChild("Root")
	local band = root and root:FindFirstChild("Band")
	if band and band:IsA("GuiObject") then
		return band.Visible
	end
	return false
end

local function starterProduct(): ShopConfig.Product?
	return ShopConfig.ProductByKey[STARTER_KEY]
end

------------------------------------------------------------------------------------------------
-- UI

type Popup = {
	backdrop: TextButton,
	holder: Frame,
	fit: UIScale,
	pop: UIScale,
	window: Frame,
	cashValue: TextLabel,
	boostValue: TextLabel,
	boostCaption: TextLabel,
	timer: TextLabel,
	buy: TextButton,
	close: TextButton?,
}

type Card = {
	root: Frame,
	scale: UIScale,
	title: TextLabel,
	line: TextLabel,
	buy: TextButton,
}

type Ui = { gui: ScreenGui, popup: Popup, card: Card }

local ui: Ui? = nil
local popupOpen = false
local popupToken = 0
local shownOnce = false
local cardToken = 0
local cardKey: string? = nil
local lastSuggest = -math.huge
local joinedAt = os.clock()

local function rewardTile(parent: Instance, name: string, x: number, w: number, valueColor: Color3): (TextLabel, TextLabel)
	local tile = Kit.frame({
		Name = name,
		Color = C.Carbon,
		Radius = 12,
		Stroke = true,
		Position = UDim2.fromOffset(x, 34),
		Size = UDim2.fromOffset(w, TILE_H),
		ZIndex = 5,
		Parent = parent,
	})
	Kit.bevel(tile, 4)
	local value = Kit.text({
		Name = "Value",
		Font = Kit.Fonts.Number,
		TextSize = 34,
		Color = valueColor,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(8, 10),
		Size = UDim2.new(1, -16, 0, 42),
		Outline = true,
		ZIndex = 6,
		Parent = tile,
	})
	value.TextTruncate = Enum.TextTruncate.AtEnd
	local caption = Kit.text({
		Name = "Caption",
		Font = Kit.Fonts.Title,
		TextSize = 20,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(8, 54),
		Size = UDim2.new(1, -16, 0, 26),
		Outline = true,
		ZIndex = 6,
		Parent = tile,
	})
	caption.TextTruncate = Enum.TextTruncate.AtEnd
	return value, caption
end

local function fredokaWidth(text: string, size: number): number
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(2000, 200))
	end)
	return math.ceil(if ok then v.X else #text * size * 0.62)
end

-- Where the title starts: the LIMITED ribbon's right end (Kit.ribbon: an even text width + 24,
-- 8 px left of the window) plus 8 px.
local function ribbonClear(): number
	local w = fredokaWidth(RIBBON, RIBBON_SIZE) + 24
	return w + w % 2
end

local function buildPopup(gui: ScreenGui): Popup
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

	local holder = Instance.new("Frame")
	holder.Name = "StarterPopup"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(POP_W, POP_H) -- top-left on a whole pixel (fitPopup)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local fit = Instance.new("UIScale")
	fit.Name = "FitScale"
	fit.Parent = holder

	local win = Kit.window({
		Name = "Window",
		Size = UDim2.fromScale(1, 1),
		Accent = C.Pink,
		Title = TITLE,
		HeaderHeight = HEADER_H,
		-- the plate holds the title right of the ribbon; Kit drops the chequer on this width
		PlateW = ribbonClear() + fredokaWidth(TITLE, TITLE_SIZE) + 30,
		ZIndex = 2,
		OnClose = function()
			Offers.closeStarter()
		end,
		Parent = holder,
	})
	win.root.Active = true -- clicks inside the window never reach the backdrop
	win.root.AnchorPoint = Vector2.new(0.5, 0.5) -- the pop-in grows from the centre
	win.root.Position = UDim2.fromScale(0.5, 0.5)
	local pop = Instance.new("UIScale")
	pop.Name = "PopScale"
	pop.Parent = win.root
	-- the title sits on the pink plate, just right of the LIMITED ribbon (Kit sizes it to the plate:
	-- PlateW - 30 from here still fits it)
	win.title.Position = UDim2.fromOffset(ribbonClear(), 0)
	win.title.TextXAlignment = Enum.TextXAlignment.Left
	Kit.ribbon(win.root, RIBBON, C.Red, { Corner = "TopLeft", TextSize = RIBBON_SIZE, Attention = "none" })

	local body = win.body
	local bodyW = POP_W - 2 * BODY_PAD
	Kit.text({
		Name = "Kicker",
		Text = "ONE TIME OFFER!",
		Font = Kit.Fonts.Title,
		TextSize = 24,
		Color = C.Yellow,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.new(1, 0, 0, 28),
		Outline = true,
		ZIndex = 5,
		Parent = body,
	})
	local tileW = math.floor((bodyW - 12) / 2)
	local cashValue, cashCaption = rewardTile(body, "Cash", 0, tileW, C.Cash)
	setText(cashCaption, "CASH NOW")
	local boostValue, boostCaption = rewardTile(body, "Boost", bodyW - tileW, tileW, C.Yellow)
	setText(boostValue, "2X CASH")

	local timer = Kit.text({
		Name = "Timer",
		Font = Kit.Fonts.Title,
		TextSize = 22,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 34 + TILE_H + 8),
		Size = UDim2.new(1, 0, 0, 28),
		Outline = true,
		ZIndex = 5,
		Parent = body,
	})

	local product = starterProduct()
	local buy = Kit.robuxButton({
		Name = "Buy",
		Price = if product then product.price else 0,
		Size = UDim2.fromOffset(bodyW, BUY_H),
		Position = UDim2.fromOffset(0, 34 + TILE_H + 8 + 28 + 10),
		TextSize = 32,
		ZIndex = 6,
		OnClick = function()
			Shop.prompt(STARTER_KEY)
		end,
		Parent = body,
	})
	buy.Selectable = true

	return {
		backdrop = backdrop,
		holder = holder,
		fit = fit,
		pop = pop,
		window = win.root,
		cashValue = cashValue,
		boostValue = boostValue,
		boostCaption = boostCaption,
		timer = timer,
		buy = buy,
		close = win.close,
	}
end

local function buildCard(gui: ScreenGui): Card
	local root = Kit.frame({
		Name = "CashOffer",
		Color = C.White,
		Radius = 12,
		Stroke = true,
		Size = UDim2.fromOffset(CARD_W, CARD_H),
		ZIndex = 20,
		Parent = gui,
	})
	root.Visible = false
	Kit.bevel(root, 4)
	local scale = Instance.new("UIScale")
	scale.Name = "FitScale"
	scale.Parent = root
	local title = Kit.text({
		Name = "Title",
		Font = Kit.Fonts.Title,
		TextSize = 18,
		Color = C.Ink, -- dark ink on white: no stroke
		Position = UDim2.fromOffset(12, 8),
		Size = UDim2.new(1, -48, 0, 22),
		ZIndex = 21,
		Parent = root,
	})
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local line = Kit.text({
		Name = "Line",
		Font = Kit.Fonts.Body,
		TextSize = 14,
		Color = SUGGEST_GREEN,
		Position = UDim2.fromOffset(12, 29),
		Size = UDim2.new(1, -24, 0, 16),
		ZIndex = 21,
		Parent = root,
	})
	line.TextTruncate = Enum.TextTruncate.AtEnd
	Kit.button({
		Name = "Close",
		Text = "X",
		Color = C.Red,
		TextSize = 14,
		Size = UDim2.fromOffset(24, 24),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -8, 0, 8),
		Radius = 6,
		ZIndex = 22,
		OnClick = function()
			Offers.hideSuggestion()
		end,
		Parent = root,
	})
	local buy = Kit.robuxButton({
		Name = "Buy",
		Size = UDim2.new(1, -24, 0, CARD_BUY_H),
		Position = UDim2.new(0, 12, 1, -(CARD_BUY_H + 10)),
		TextSize = 18,
		ZIndex = 22,
		OnClick = function()
			local key = cardKey
			Offers.hideSuggestion()
			if key then
				Shop.prompt(key)
			end
		end,
		Parent = root,
	})
	return { root = root, scale = scale, title = title, line = line, buy = buy }
end

------------------------------------------------------------------------------------------------
-- Starter Pack popup

local function refreshPopup()
	local u = ui
	if not u then
		return
	end
	local p = u.popup
	local product = starterProduct()
	setText(p.cashValue, "+" .. Format.cash(Shop.cashValue(STARTER_KEY) or 0))
	local minutes = if product then product.boostMinutes or 0 else 0
	setText(p.boostCaption, ("FOR %d MINUTES"):format(minutes))
	setText(p.timer, "OFFER ENDS IN " .. clock(Shop.starterLeft()))
	local price = Shop.price(STARTER_KEY)
	local rich = Kit.robuxRich(price)
	if p.buy.Text ~= rich then
		Kit.setRobuxPrice(p.buy, price)
	end
end

local function fitPopup()
	local u = ui
	if not u then
		return
	end
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return
	end
	-- the ribbon overhangs the window top by about 22 px
	local s = math.min(MAX_SCALE, (size.X - 2 * MARGIN) / POP_W, (size.Y - 2 * MARGIN - 24) / (POP_H + 24))
	local floor = if UserInputService.TouchEnabled then math.max(MIN_SCALE, TOUCH_MIN_SCALE) else MIN_SCALE
	local k = math.max(floor, math.floor(s * 100) / 100)
	u.popup.fit.Scale = k
	-- the fit scales from the holder's top-left corner, which is kept on a whole pixel
	u.popup.holder.Position = UDim2.fromOffset(math.floor((size.X - POP_W * k) / 2), math.floor((size.Y - POP_H * k) / 2 + 12))
end

local function bindGamepadClose(on: boolean)
	local action = "PaddockOfferClose"
	if on then
		ContextActionService:BindActionAtPriority(action, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				Offers.closeStarter()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(action)
	end
end

function Offers.closeStarter()
	local u = ui
	if not u or not popupOpen then
		return
	end
	popupOpen = false
	popupToken += 1
	local token = popupToken
	local p = u.popup
	bindGamepadClose(false)
	if player:GetAttribute("OpenPanel") == PANEL_NAME then
		player:SetAttribute("OpenPanel", nil)
	end
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(u.gui) then
		GuiService.SelectedObject = nil
	end
	local fade = TweenService:Create(p.backdrop, FADE, { BackgroundTransparency = 1 })
	fade.Completed:Once(function()
		if popupToken == token then
			p.backdrop.Visible = false
		end
	end)
	fade:Play()
	local out = TweenService:Create(p.pop, POP_OUT, { Scale = 0.86 })
	out.Completed:Once(function()
		if popupToken == token then
			p.holder.Visible = false
			p.pop.Scale = 1
		end
	end)
	out:Play()
end

local function hideStarterButton()
	pcall(TopBar.setVisible, STARTER_BUTTON, false)
end

local function showStarterButton()
	local spec: TopBar.OfferSpec = {
		icon = "gift",
		color = C.Pink,
		label = clock(Shop.starterLeft()),
		price = Shop.price(STARTER_KEY),
	}
	local ok, err = pcall(TopBar.registerOffer, STARTER_BUTTON, spec, function()
		Offers.openStarter()
	end)
	if not ok then
		warn("[Offers] TopBar.registerOffer failed: " .. tostring(err))
	end
end

-- unasked: the timed first showing (scheduleStarter), not the player's own press
function Offers.openStarter(unasked: boolean?)
	local u = ui
	if not u or popupOpen then
		return
	end
	if not starterProduct() then
		return
	end
	-- the first opening starts the offer's clock; after that it opens only while it runs
	Shop.startStarter(STARTER_SECONDS)
	if Shop.starterLeft() <= 0 then
		hideStarterButton()
		return
	end
	shownOnce = true
	showStarterButton()
	Offers.hideSuggestion()
	popupOpen = true
	popupToken += 1
	local p = u.popup
	fitPopup()
	refreshPopup()
	player:SetAttribute("OpenPanel", PANEL_NAME) -- other panels close themselves
	if not p.backdrop.Visible then
		p.backdrop.BackgroundTransparency = 1
		p.backdrop.Visible = true
	end
	TweenService:Create(p.backdrop, FADE, { BackgroundTransparency = BACKDROP_ALPHA }):Play()
	if not p.holder.Visible then
		p.pop.Scale = 0.86
	end
	p.holder.Visible = true
	TweenService:Create(p.pop, POP_IN, { Scale = 1 }):Play()
	bindGamepadClose(true)
	if UserInputService.GamepadEnabled then
		-- opened on its own, the gamepad lands on the close X, never on BUY: the A press the player
		-- meant as a jump must not open a Robux prompt (the D-pad still reaches BUY)
		GuiService.SelectedObject = if unasked then p.close else p.buy
	end
end

local function quietMoment(): boolean
	return player:GetAttribute("PlotIndex") ~= nil
		and player:GetAttribute("OpenPanel") == nil
		and player:GetAttribute("TutorialOpen") ~= true -- the how-to-play cards first
		and not DriveController.active()
		and not racing()
		and not celebrating()
end

-- Waits for the first Sync, then STARTER_DELAY, then a quiet moment; shows the popup once.
local function scheduleStarter()
	State.ready(60)
	task.wait(STARTER_DELAY)
	while not shownOnce do
		if quietMoment() then
			Offers.openStarter(true)
			return
		end
		task.wait(WAIT_STEP)
	end
end

------------------------------------------------------------------------------------------------
-- Not-enough-cash suggestion

function Offers.hideSuggestion()
	local u = ui
	if not u then
		return
	end
	cardToken += 1
	local token = cardToken
	cardKey = nil
	local c = u.card
	if not c.root.Visible then
		return
	end
	local base = c.scale.Scale
	local out = TweenService:Create(c.scale, POP_OUT, { Scale = base * 0.86 })
	out.Completed:Once(function()
		if cardToken == token then
			c.root.Visible = false
		end
	end)
	out:Play()
end

-- Instant-cash packs, smallest first.
local function cashPacks(): { ShopConfig.Product }
	local list: { ShopConfig.Product } = {}
	for _, p in ShopConfig.Products do
		if p.kind == "IncomeMinutes" then
			table.insert(list, p)
		end
	end
	table.sort(list, function(a, b)
		return a.amount < b.amount
	end)
	return list
end

-- The smallest pack that covers the shortfall, else the biggest; the middle one when unknown.
local function pickPack(shortfall: number?): (ShopConfig.Product?, number)
	local packs = cashPacks()
	if #packs == 0 then
		return nil, 0
	end
	if not shortfall or shortfall <= 0 then
		local p = packs[math.ceil(#packs / 2)]
		return p, Shop.cashValue(p.key) or 0
	end
	for _, p in packs do
		local value = Shop.cashValue(p.key) or 0
		if value >= shortfall then
			return p, value
		end
	end
	local last = packs[#packs]
	return last, Shop.cashValue(last.key) or 0
end

-- When a card at (x, y, w, h), gui-local, would cover a visible RaceHud panel at the top of the
-- screen (the lap panel, the registration banner or the race chip in TopStack): the lowest
-- bottom edge (gui-local) of the panels it covers. nil when it covers none.
local function coversRaceHud(origin: Vector2, x: number, y: number, w: number, h: number): number?
	local hud = player:FindFirstChildOfClass("PlayerGui")
	local race = hud and hud:FindFirstChild("RaceHud")
	if not race or not race:IsA("ScreenGui") or not race.Enabled then
		return nil
	end
	local stack = race:FindFirstChild("TopStack")
	if not stack or (stack:IsA("GuiObject") and not stack.Visible) then
		return nil
	end
	local bottom: number? = nil
	for _, g in stack:GetChildren() do
		if g:IsA("GuiObject") and g.Visible and g.AbsoluteSize.X > 40 then
			local p = g.AbsolutePosition - origin
			local q = g.AbsoluteSize
			if x < p.X + q.X and p.X < x + w and y < p.Y + q.Y and p.Y < y + h then
				bottom = math.max(bottom or 0, p.Y + q.Y)
			end
		end
	end
	return bottom
end

-- Beside the cash display (scaled like the side menu). When a race panel at the top centre
-- (the registration banner, say) reaches over there, the card drops under that panel, still at
-- the left edge; bottom centre only when neither spot has room.
local function placeCard(u: Ui, anchor: GuiObject): boolean
	local c = u.card
	local origin = u.gui.AbsolutePosition
	local size = u.gui.AbsoluteSize
	local pos, dim = anchor.AbsolutePosition - origin, anchor.AbsoluteSize
	if dim.X < 10 or dim.Y < 10 then
		return false
	end
	-- the cash panel's own scale (the TopBar uses Kit.cornerScale): a whole number for crisp 14 px,
	-- or the phone scale under 1
	local logicalH = anchor.Size.Y.Offset
	local ratio = if logicalH > 0 then dim.Y / logicalH else 1
	local k = if ratio < 0.95 then ratio else math.max(1, math.floor(ratio + 0.5))
	c.scale.Scale = k
	local w, h = CARD_W * k, CARD_H * k
	local x, y = pos.X + dim.X + CARD_GAP, pos.Y
	local under = coversRaceHud(origin, x, y, w, h)
	if under then
		y = under + CARD_GAP
		-- down there the side menu's buttons are beside it (three columns reach past the cash)
		local grid = anchor.Parent and anchor.Parent:FindFirstChild("Grid")
		if grid and grid:IsA("GuiObject") and grid.Visible then
			for _, b in grid:GetChildren() do
				if b:IsA("GuiObject") and b.Visible then
					x = math.max(x, b.AbsolutePosition.X - origin.X + b.AbsoluteSize.X + CARD_GAP)
				end
			end
		end
	end
	if x + w > size.X - MARGIN or y + h > size.Y - BOTTOM_GAP or coversRaceHud(origin, x, y, w, h) then
		-- no room beside the cash or under the race panel: bottom centre, over the jump zone
		x, y = (size.X - w) / 2, size.Y - h - BOTTOM_GAP
	end
	c.root.Position = UDim2.fromOffset(math.floor(x), math.floor(y))
	return true
end

function Offers.notEnoughCash(shortfall: number?)
	local u = ui
	if not u then
		return
	end
	local now = os.clock()
	if now - lastSuggest < SUGGEST_GAP or now - joinedAt < SUGGEST_FIRST then
		return
	end
	if popupOpen or DriveController.active() or racing() or player:GetAttribute("TutorialOpen") == true then
		return
	end
	local open = player:GetAttribute("OpenPanel")
	if open == "Shop" then
		return -- already shopping
	end
	local anchor = TopBar.cashPanel()
	if not anchor then
		return
	end
	local pack, value = pickPack(shortfall)
	if not pack then
		return
	end
	if not placeCard(u, anchor) then
		return
	end
	lastSuggest = now
	cardToken += 1
	local token = cardToken
	cardKey = pack.key
	local c = u.card
	setText(c.title, if shortfall and shortfall > 0 then ("NEED %s MORE?"):format(Format.cash(shortfall)) else "NEED MORE CASH?")
	setText(c.line, ("Get +%s instantly"):format(Format.cash(value)))
	c.buy.RichText = true
	setText(c.buy, "GET IT  " .. Kit.robuxRich(Shop.price(pack.key)))
	local k = c.scale.Scale
	c.scale.Scale = k * 0.86
	c.root.Visible = true
	TweenService:Create(c.scale, POP_IN, { Scale = k }):Play()
	task.delay(SUGGEST_SECONDS, function()
		if cardToken == token then
			Offers.hideSuggestion()
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Wiring

local initialised = false

function Offers.init()
	if initialised then
		return
	end
	initialised = true
	joinedAt = os.clock()

	local gui = Instance.new("ScreenGui")
	gui.Name = "Offers"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets -- same frame as the TopBar side menu
	gui.ClipToDeviceSafeArea = false -- lets the backdrop dim the notch areas too
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 9 -- above Notify (8), below the Shop (10) and the HQ tablet (11)
	local u: Ui = { gui = gui, popup = buildPopup(gui), card = buildCard(gui) }
	ui = u
	gui.Parent = player:WaitForChild("PlayerGui")

	u.popup.backdrop.Activated:Connect(function()
		Offers.closeStarter()
	end)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if popupOpen then
			fitPopup()
		end
		if u.card.root.Visible then
			Offers.hideSuggestion()
		end
	end)
	player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		local open = player:GetAttribute("OpenPanel")
		if popupOpen and open ~= nil and open ~= PANEL_NAME then
			Offers.closeStarter()
		end
		if open == "Shop" then
			Offers.hideSuggestion()
		end
	end)
	DriveController.Changed:Connect(function()
		if DriveController.active() then
			Offers.closeStarter()
			Offers.hideSuggestion()
		end
	end)
	workspace:GetAttributeChangedSignal("RaceState"):Connect(function()
		if racing() then
			Offers.closeStarter()
			Offers.hideSuggestion()
		end
	end)

	-- the offer ends (time up or bought): the popup and the side button go with it
	Shop.StarterChanged:Connect(function()
		if Shop.starterLeft() <= 0 then
			Offers.closeStarter()
			hideStarterButton()
		end
	end)
	Shop.PricesChanged:Connect(function()
		if Shop.starterLeft() > 0 then
			pcall(TopBar.setPrice, STARTER_BUTTON, Shop.price(STARTER_KEY))
		end
		if popupOpen then
			refreshPopup()
		end
	end)
	State.Changed:Connect(function(key: string)
		if key == "incomeRate" and popupOpen then
			refreshPopup()
		end
	end)

	Notify.Shortfall:Connect(function(amount: number?, _text: string)
		Offers.notEnoughCash(num(amount))
	end)

	-- 1 Hz: the countdown on the side button and in the popup
	task.spawn(function()
		while true do
			task.wait(1)
			local left = Shop.starterLeft()
			if left > 0 then
				pcall(TopBar.setLabel, STARTER_BUTTON, clock(left))
				if popupOpen then
					refreshPopup()
				end
			end
		end
	end)

	task.spawn(scheduleStarter)
end

return Offers
