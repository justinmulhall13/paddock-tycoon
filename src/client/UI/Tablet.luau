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
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local State = require(script.Parent.Parent.State)
local DriveController = require(script.Parent.Parent.Controllers.DriveController)

local Tablet = {}

local player = game:GetService("Players").LocalPlayer
local C = Kit.Colors

-- Layout, data helpers and UI primitives: TabletParts/Base.
local Base = require(script.Parent.TabletParts.Base)
local TOUCH = Base.TOUCH
local PAD = Base.PAD
local L = Base.L
local P = Base.P
local TI = Base.TI
local PANEL_NAME = Base.PANEL_NAME
local TABS = Base.TABS
local TAB_LABEL = Base.TAB_LABEL
local MODE_TABS = Base.MODE_TABS
local MODE_TITLE = Base.MODE_TITLE
local MODE_SHORT = Base.MODE_SHORT
local OFFICE_TAG = Base.OFFICE_TAG
local num = Base.num
local tbl = Base.tbl
local ownedSet = Base.ownedSet
local rebirthCount = Base.rebirthCount
local cashNow = Base.cashNow
local resetDerived = Base.resetDerived
local enteredRace = Base.enteredRace
local raceLive = Base.raceLive
local teamColor = Base.teamColor
local txt = Base.txt
local fitSize = Base.fitSize
local teamHeads = Base.teamHeads
local RAKE_TAN = Base.RAKE_TAN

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
-- (the SEASON page sizes its dialog by the panel)
local function panelSize(): (number, number)
	return panelW, panelH
end
-- The plot model bindPlot follows (the TEAM page reads its AI driver attributes).
local plotModel: Model? = nil
local plotConn: RBXScriptConnection? = nil
local function currentPlot(): Model?
	return plotModel
end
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

-- The virtualised card grid: TabletParts/Grid.
local GridList = require(script.Parent.TabletParts.Grid)
local gridSetData = GridList.gridSetData
local gridEach = GridList.gridEach

-- The GARAGE page: TabletParts/Garage.
local GaragePage = require(script.Parent.TabletParts.Garage)
local gar: GaragePage.GarageUi = nil :: any -- the page, once buildShell has built it
local garItems = GaragePage.garItems
local garSections = GaragePage.garSections
local newVehicles = GaragePage.newVehicles
local unseenVehicles = GaragePage.unseenVehicles
local paintGarage = GaragePage.paintGarage
local rebuildGarage = GaragePage.rebuildGarage
local refreshSettings = GaragePage.refreshSettings
local saveGearbox = GaragePage.saveGearbox
local layoutGarage = GaragePage.layoutGarage
local refreshStrip = GaragePage.refreshStrip
local buildGaragePage = GaragePage.buildGaragePage
local setLastDriven = GaragePage.setLastDriven
local gearboxUnsaved = GaragePage.gearboxUnsaved

-- The TEAM page: TabletParts/Team.
local TeamPage = require(script.Parent.TabletParts.Team)
local team: TeamPage.TeamUi = nil :: any -- the page, once buildShell has built it
local findPlot = TeamPage.findPlot
local layoutTeam = TeamPage.layoutTeam
local refreshTeam = TeamPage.refreshTeam
local buildTeamPage = TeamPage.buildTeamPage

-- The SEASON page: TabletParts/Season.
local SeasonPage = require(script.Parent.TabletParts.Season)
local season: SeasonPage.SeasonUi = nil :: any -- the page, once buildShell has built it
local seasonStatus = SeasonPage.seasonStatus
local refreshSeason = SeasonPage.refreshSeason
local closeDialog = SeasonPage.closeDialog
local layoutSeason = SeasonPage.layoutSeason
local buildSeasonPage = SeasonPage.buildSeasonPage
local isDialogOpen = SeasonPage.isDialogOpen
local dropDialog = SeasonPage.dropDialog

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
					if isDialogOpen() then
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
		resetDerived()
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
		dropDialog()
		sh.shadeButton.Modal = false
		if player:GetAttribute("OpenPanel") == PANEL_NAME then
			player:SetAttribute("OpenPanel", nil)
		end
		topBarCall("setActive", false)
		if gearboxUnsaved() then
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
	gar = buildGaragePage(content)
	team = buildTeamPage(content)
	season = buildSeasonPage(content, panel)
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
			setLastDriven(id)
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

SeasonPage.bind({
	panelSize = panelSize,
	closeTablet = closeTablet,
	flash = flash,
	request = request,
	robuxPrice = robuxPrice,
	promptRobux = promptRobux,
})

TeamPage.bind({
	currentPlot = currentPlot,
	flash = flash,
	request = request,
	robuxPrice = robuxPrice,
	promptRobux = promptRobux,
	ownsPass = ownsPass,
})

GaragePage.bind({
	closeTablet = closeTablet,
	repaintAfford = repaintAfford,
	flash = flash,
	request = request,
	notify = notify,
	robuxPrice = robuxPrice,
	promptRobux = promptRobux,
	ownsPass = ownsPass,
})

return Tablet
