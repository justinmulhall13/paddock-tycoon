--!strict
-- Paddock claim screen and the PADDOCK top bar button.
--
--   * Nobody owns a plot on joining: every session starts in the race lobby, right behind the
--     Grand Prix grid. Until the player owns one (player attribute PlotIndex) a CHOOSE YOUR TEAM
--     panel shows the six teams (Teams.List order) as cards in their colours. A free card claims
--     that paddock (ClaimPlot); a taken one shows TAKEN and its owner's display name (plot model
--     attribute OwnerName) and can't be pressed. QUICK PICK takes the first free one. The cards
--     follow the plot models' OwnerUserId live.
--   * When PlotIndex appears (a claim here, or walking into a free paddock) the panel turns into
--     a confirmation, TEAM <COLOUR> IS YOURS, with TELEPORT TO MY PADDOCK (GoToPlot) and STAY
--     HERE. Someone who walked in is already home, so for them it just closes.
--   * There is no close button before a claim: the rest of the game hangs off a plot. The panel
--     steps aside instead (hidden, not dismissed) while another panel holds the LocalPlayer
--     attribute "OpenPanel", while the player drives and while they are entered in a race that
--     is under way, and comes back afterwards. It keeps clear of RaceHud's top panels, next-race
--     chip and timing tower, and never holds up the client: plots are watched on their own
--     thread and a remote that never answers times out.
--   * PADDOCK top bar button: with a plot it teleports home (GoToPlot; a refusal shows as a
--     Notify toast; short cooldown), without one it brings the claim panel back.
--
-- Plot models (workspace.Content.Plots.Plot_<i>: Index, TeamId, OwnerUserId, OwnerName) use the
-- default, non-atomic streaming mode, so the Model and its attributes reach the client at join
-- and only their parts stream. A plot that can't be found counts as free; the server's refusal
-- covers that case.
--
--   Lobby.init()
--   Lobby.open()       the claim panel (the confirmation once a plot is owned)
--   Lobby.close()      closes the confirmation; before a claim the panel only steps aside
--   Lobby.isOpen(): boolean
local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local World = require(Shared.Config.World)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)

-- Soft dependency (as in RaceHud): the claim screen works on foot even if the drive stack fails.
local driveOk, driveModule = pcall(require, script.Parent.Parent.Controllers.DriveController)
local DriveController: any = if driveOk then driveModule else nil

local Lobby = {}

type Team = Teams.Team
type Page = "Claim" | "Done"

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_NAME = "Lobby" -- shared LocalPlayer attribute "OpenPanel": one panel open at a time
local TOPBAR_NAME = "PADDOCK"
local TOPBAR_ICON = "Paddock"
local DISPLAY_ORDER = 7 -- above the HUD and TopBar (6), below Notify (8) so refusals show on top
local SHADE_ORDER = 1 -- the world dim sits under every HUD layer
local SHADE_ALPHA = 0.5
local BACK_ACTION = "PaddockLobbyBack"

local MINUTES = math.floor(Races.INTERVAL / 60)
local EXPLAIN = ("Pick a colour to claim your paddock. Races start every %d minutes right here."):format(MINUTES)
local DONE_BODY = ("Build your track, buy cars and hire drivers at your paddock. The Grand Prix runs on the central circuit every %d minutes."):format(MINUTES)

-- Layout in design px; one UIScale fits the window into the free part of the screen. Kept in a
-- table: a Luau function (this chunk included) has 200 registers.
local L = {
	CLAIM_MAX_W = 780,
	DONE_MAX_W = 600,
	MIN_W = 336, -- below this the scale shrinks instead of the window
	CLAIM_MIN_H = 248, -- the claim page scrolls its cards down to this height, then the scale shrinks
	REF_W = 1280, -- screen that shows the window at scale 1
	REF_H = 760,
	MIN_SCALE = 0.6,
	MAX_SCALE = 1.1,
	TOUCH_SCALE = 0.86, -- touch screens: 52 px buttons stay 44 px, 14 px text stays 12 px
	FLOOR_SCALE = 0.45, -- last resort on tiny windows: smaller beats missing
	MARGIN = 12, -- screen px kept clear around the window
	HUD_GAP = 10, -- screen px kept clear of RaceHud's panels
	TOP_FALLBACK = 64, -- Roblox topbar strip when GuiService.TopbarInset is unknown
	PAD = 20,
	GAP = 12,
	TITLE_H = 40,
	EXPLAIN_GAP = 8,
	BUTTON_H = 52,
	QUICK_W = 200,
	CARD_H = 112,
	CARD_MIN_W = 150,
	MAX_COLS = 3,
	SCROLL_BAR = 6,
	CARD_INSET = 4, -- room inside the scroller for a card's hover scale
	BANNER_H = 88,
	HOME_MIN_W = 290, -- TELEPORT TO MY PADDOCK
	STAY_W = 170,
	REPLY_TIMEOUT = 12, -- GoToPlot streams the paddock in before the move (up to ~6 s)
	HOME_COOLDOWN = 2.5, -- the server's teleport cooldown is 2 s
	TICK = 0.5, -- re-fit while open: RaceHud's panels come and go
	INSIDE_SLACK = 6, -- studs: PlotIndex lands a moment after the fence is crossed
}

local P = { -- palette on top of Kit.Colors
	BODY_TEXT = Color3.fromRGB(214, 216, 228),
	GHOST = Color3.fromRGB(52, 55, 70),
	LIGHT = Color3.fromRGB(238, 240, 246),
	SHEEN = Color3.fromRGB(176, 176, 188),
}

local POP_IN = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local QUICK = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SPRING = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

-- An entrant's screen belongs to the race from the grid to the end of the results.
local RACE_LOCKED: { [string]: boolean } = {
	[Races.States.Grid] = true,
	[Races.States.Lights] = true,
	[Races.States.Racing] = true,
	[Races.States.Finishing] = true,
	[Races.States.Results] = true,
}

local HALF_X = World.PLOT_SIZE_X / 2
local HALF_Z = World.PLOT_SIZE_Z / 2

------------------------------------------------------------------------------------------------
-- Types and state

type Card = {
	team: Team,
	button: TextButton,
	pop: UIScale,
	shade: Frame,
	bar: Frame,
	barText: TextLabel,
	owner: TextLabel,
	free: boolean,
}

type Ui = {
	gui: ScreenGui,
	shade: Frame,
	origin: Frame, -- zero-size frame at the screen's top-left (absolute -> screen px)
	holder: Frame,
	fitScale: UIScale,
	popScale: UIScale,
	stripe: Frame?,
	claim: Frame,
	title: TextLabel,
	scroller: ScrollingFrame,
	explain: TextLabel,
	gridFrame: Frame,
	grid: UIGridLayout,
	cards: { Card },
	footer: Frame,
	freeText: TextLabel,
	quick: TextButton,
	done: Frame,
	banner: Frame,
	bannerEdge: UIStroke,
	band: Frame,
	band2: Frame,
	kicker: TextLabel,
	doneTitle: TextLabel,
	doneBody: TextLabel,
	home: TextButton,
	stay: TextButton,
}

type Owner = { name: string?, mine: boolean }

local ui: Ui? = nil
local page: Page = "Claim"
local wanted = false -- the panel should be up (it may still be stepping aside)
local shown = false -- it is on screen
local busy: string? = nil -- team id being claimed ("" for QUICK PICK)
local claimedIndex: number? = nil -- from the ClaimPlot reply, until PlotIndex replicates
local ownedSeen = false -- the current plot's arrival has been handled
local homeBusy = false
local homeReadyAt = 0
local popToken = 0
local lastFit = ""
local plotsFolder: Instance? = nil
local topBar: any = nil

-- Actions, defined further down (the builders wire buttons to them).
local onCard: (Team) -> ()
local onQuick: () -> ()
local goHome: () -> ()
local stayHere: () -> ()

------------------------------------------------------------------------------------------------
-- Helpers

local function luminance(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end

local function inkOn(c: Color3): Color3
	return if luminance(c) > 0.5 then C.Carbon else C.Text
end

-- The team colour that reads on a dark panel: navy and racing green fall back to a livery
-- colour that does, as the HQ tablet does.
local function vividOf(team: Team): Color3
	for _, hex in { team.primary, team.secondary, team.accent } do
		local c = Color3.fromHex(hex)
		local _, _, v = c:ToHSV()
		if v >= 0.45 then
			return c
		end
	end
	return Color3.fromHex(team.primary)
end

local function textSize(text: string, size: number, width: number): Vector2
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.TitilliumWeb, Vector2.new(width, 10000))
	end)
	if ok then
		return v
	end
	local w = #text * size * 0.55
	return Vector2.new(math.min(w, width), math.ceil(w / math.max(1, width)) * size * 1.25)
end

-- The bold and semibold faces run ~10 % wider than the regular one GetTextSize measures.
local function textWidth(text: string, size: number): number
	return math.ceil(textSize(text, size, 10000).X * 1.12)
end

local function textHeight(text: string, size: number, width: number): number
	return math.ceil(textSize(text, size, math.max(20, width / 1.12)).Y) + 2
end

local function limit(label: TextLabel, max: number, min: number)
	local c = Instance.new("UITextSizeConstraint")
	c.MaxTextSize = max
	c.MinTextSize = min
	c.Parent = label
end

local TAKEN_W = textWidth("TAKEN", 14)

------------------------------------------------------------------------------------------------
-- Ownership, race and panel state

local function ownedIndex(): number?
	local v = player:GetAttribute("PlotIndex")
	if type(v) == "number" then
		return v
	end
	return claimedIndex
end

local function ownedTeam(): Team?
	local id = player:GetAttribute("TeamId")
	if type(id) == "string" and Teams.ById[id] then
		return Teams.ById[id]
	end
	local idx = ownedIndex()
	return if idx then Teams.List[idx] else nil
end

-- Kit.accent is the claimed team's primary (Main.client sets it on TeamId); dark ones swap to a
-- livery colour that reads on carbon.
local function accent(): Color3
	local team = ownedTeam()
	return if team then vividOf(team) else Kit.accent
end

-- Is the character inside its own paddock's fence (the box Plots.contains uses)?
local function insideOwnPlot(): boolean
	local idx = ownedIndex()
	local spot = if idx then World.Plots[idx] else nil
	local char = player.Character
	local found = char and char:FindFirstChild("HumanoidRootPart")
	local root: BasePart? = nil
	if found and found:IsA("BasePart") then
		root = found
	end
	if not spot or not root then
		return false
	end
	local origin = CFrame.new(spot.x, World.GROUND_Y, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0)
	local l = origin:PointToObjectSpace(root.Position)
	return math.abs(l.X) <= HALF_X + L.INSIDE_SLACK and math.abs(l.Z) <= HALF_Z + L.INSIDE_SLACK
end

local function raceState(): string
	local s = workspace:GetAttribute("RaceState")
	return if type(s) == "string" then s else Races.States.Idle
end

local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	return id ~= nil and player:GetAttribute("RaceEntered") == id and RACE_LOCKED[raceState()] == true
end

local function driving(): boolean
	if not DriveController then
		return false
	end
	local ok, on = pcall(DriveController.active)
	return ok and on == true
end

local function otherPanel(): boolean
	local open = player:GetAttribute("OpenPanel")
	return open ~= nil and open ~= PANEL_NAME
end

-- RaceHud's results card outlasts RaceEntered by a few seconds
local function resultsUp(): boolean
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local hud = pg and pg:FindFirstChild("RaceHud")
	local holder = hud and hud:FindFirstChild("ResultsHolder")
	local card = holder and holder:FindFirstChild("Results")
	return card ~= nil and card:IsA("GuiObject") and card.Visible
end

local function steppingAside(): boolean
	return otherPanel() or driving() or raceLocked() or resultsUp()
end

------------------------------------------------------------------------------------------------
-- Siblings and the server

-- Notify, required on first use so a missing or broken module never breaks the claim screen.
local notifyApi: any = nil
local function notify(text: string, kind: string)
	if notifyApi == nil then
		notifyApi = false
		local mod = script.Parent:FindFirstChild("Notify")
		if mod and mod:IsA("ModuleScript") then
			local ok, api = pcall((require :: any), mod)
			if ok and type(api) == "table" then
				notifyApi = api
			end
		end
	end
	local api = notifyApi
	if api and type(api.show) == "function" then
		pcall(api.show, text, kind)
	end
end

local function topBarCall(method: string, value: any)
	local tb = topBar
	local fn = if tb then tb[method] else nil
	if type(fn) == "function" then
		local ok, err = pcall(fn, TOPBAR_NAME, value)
		if not ok then
			warn(("[Lobby] TopBar.%s failed: %s"):format(method, tostring(err)))
		end
	end
end

-- A dot on PADDOCK until the player has a team.
local function refreshBadge()
	topBarCall("setBadge", ownedIndex() == nil)
end

-- Invokes a RemoteFunction off-thread and calls done(ok, msg, extra) exactly once. Net.func waits
-- for the remote with no timeout, so a missing one times out here instead of hanging anything.
local function request(name: string, done: (boolean, string?, any) -> (), ...: any)
	local args = table.pack(...)
	local finished = false
	task.spawn(function()
		local okCall, a, b, c = pcall(function()
			return Net.func(name):InvokeServer(table.unpack(args, 1, args.n))
		end)
		if finished then
			return
		end
		finished = true
		if not okCall then
			done(false, "Couldn't reach the server. Try again.", nil)
			return
		end
		local msg = if type(b) == "string" and #b > 0 then string.sub(b, 1, 140) else nil
		done(a == true, msg, c)
	end)
	task.delay(L.REPLY_TIMEOUT, function()
		if not finished then
			finished = true
			done(false, "No reply from the server. Try again in a moment.", nil)
		end
	end)
end

-- Owners by team id, read from the plot models' attributes. A team without a plot model here
-- counts as free.
local function plotOwners(): { [string]: Owner }
	local owners: { [string]: Owner } = {}
	local folder = plotsFolder
	if not folder then
		return owners
	end
	for _, m in folder:GetChildren() do
		local uid = m:GetAttribute("OwnerUserId")
		if uid ~= nil then
			local tid = m:GetAttribute("TeamId")
			if type(tid) ~= "string" then
				local idx = m:GetAttribute("Index")
				local t = if type(idx) == "number" then Teams.List[idx] else nil
				tid = if t then t.id else nil
			end
			if type(tid) == "string" then
				local nm = m:GetAttribute("OwnerName")
				owners[tid] = { name = if type(nm) == "string" and #nm > 0 then nm else nil, mine = uid == player.UserId }
			end
		end
	end
	return owners
end

------------------------------------------------------------------------------------------------
-- Build

local function buildCard(parent: Instance, team: Team, order: number): Card
	local primary = Color3.fromHex(team.primary)
	local secondary = Color3.fromHex(team.secondary)
	local ink = inkOn(primary)

	local b = Instance.new("TextButton")
	b.Name = "Team_" .. team.name
	b.Text = ""
	b.AutoButtonColor = false
	b.BackgroundColor3 = primary
	b.BorderSizePixel = 0
	b.LayoutOrder = order
	b.ZIndex = 3
	b.Selectable = true
	Kit.corner(b, 10)
	Kit.gradient(b, Color3.new(1, 1, 1), P.SHEEN, 90)
	-- a hairline in the livery's second colour keeps the navy and green cards readable on carbon
	Kit.stroke(b, secondary, 2, 0.15)
	local pop = Instance.new("UIScale")
	pop.Parent = b

	-- livery stripes down the right edge, above the status bar
	Kit.frame({ Name = "Livery", Color = secondary, Radius = 3, Position = UDim2.new(1, -30, 0, 12), Size = UDim2.new(0, 8, 1, -64), ZIndex = 4, Parent = b })
	Kit.frame({ Name = "Livery2", Color = Color3.fromHex(team.accent), Radius = 2, Position = UDim2.new(1, -18, 0, 12), Size = UDim2.new(0, 3, 1, -64), ZIndex = 4, Parent = b })

	local name = Kit.text({
		Name = "Name",
		Text = string.upper(team.name),
		Font = Kit.Fonts.BlackItalic,
		TextSize = 30,
		Scaled = true,
		Color = ink,
		Position = UDim2.fromOffset(14, 8),
		Size = UDim2.new(1, -50, 0, 34),
		ZIndex = 4,
		Parent = b,
	})
	limit(name, 30, 20)
	local motto = Kit.text({
		Name = "Motto",
		Text = team.motto,
		Font = Kit.Fonts.SemiBold,
		TextSize = 15,
		Color = ink,
		Position = UDim2.fromOffset(14, 42),
		Size = UDim2.new(1, -50, 0, 20),
		ZIndex = 4,
		Parent = b,
	})
	motto.TextTransparency = 0.18
	motto.TextTruncate = Enum.TextTruncate.AtEnd

	local shade = Kit.frame({ Name = "Shade", Color = C.Carbon, Transparency = 0.35, Radius = 10, ZIndex = 5, Parent = b })
	shade.Visible = false

	-- status bar: CLAIM on a free card, TAKEN and the owner's name on a taken one
	local bar = Kit.frame({
		Name = "Status",
		Color = P.LIGHT,
		Radius = 6,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 10, 1, -10),
		Size = UDim2.new(1, -20, 0, 32),
		ZIndex = 6,
		Parent = b,
	})
	local barText = Kit.text({
		Name = "State",
		Text = "CLAIM",
		Font = Kit.Fonts.Black,
		TextSize = 17,
		Color = C.Carbon,
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -20, 1, 0),
		ZIndex = 7,
		Parent = bar,
	})
	local owner = Kit.text({
		Name = "Owner",
		Font = Kit.Fonts.Bold,
		TextSize = 15,
		Color = C.Text,
		Position = UDim2.fromOffset(18 + TAKEN_W, 0),
		Size = UDim2.new(1, -(28 + TAKEN_W), 1, 0),
		ZIndex = 7,
		Parent = bar,
	})
	owner.TextTruncate = Enum.TextTruncate.AtEnd
	owner.Visible = false
	b.Parent = parent

	local card: Card = { team = team, button = b, pop = pop, shade = shade, bar = bar, barText = barText, owner = owner, free = true }

	local function live(): boolean
		return card.free and busy == nil
	end
	b.MouseEnter:Connect(function()
		if live() then
			Kit.tween(pop, QUICK, { Scale = 1.03 })
		end
	end)
	b.MouseLeave:Connect(function()
		Kit.tween(pop, QUICK, { Scale = 1 })
	end)
	b.MouseButton1Down:Connect(function()
		if live() then
			Kit.tween(pop, QUICK, { Scale = 0.96 })
		end
	end)
	b.MouseButton1Up:Connect(function()
		Kit.tween(pop, SPRING, { Scale = 1 })
	end)
	b.Activated:Connect(function()
		if live() then
			Kit.playClick()
			onCard(team)
		end
	end)
	return card
end

local function build(): Ui
	local playerGui = player:WaitForChild("PlayerGui")

	-- World dim behind the window: its own ScreenGui under the HUD, so RaceHud and the top bar
	-- stay bright and usable. A plain Frame, so it never takes input. The gui stays enabled: it
	-- also holds the screen origin the fit measures from (as TopBar does).
	local shadeGui = Instance.new("ScreenGui")
	shadeGui.Name = "PaddockClaimShade"
	shadeGui.ResetOnSpawn = false
	shadeGui.IgnoreGuiInset = true
	shadeGui.ScreenInsets = Enum.ScreenInsets.None
	shadeGui.DisplayOrder = SHADE_ORDER
	local origin = Instance.new("Frame")
	origin.Name = "Origin"
	origin.BackgroundTransparency = 1
	origin.Size = UDim2.fromOffset(0, 0)
	origin.Parent = shadeGui
	local shade = Instance.new("Frame")
	shade.Name = "Shade"
	shade.BackgroundColor3 = Color3.new(0, 0, 0)
	shade.BackgroundTransparency = 1
	shade.BorderSizePixel = 0
	shade.Size = UDim2.fromScale(1, 1)
	shade.Visible = false
	shade.Parent = shadeGui
	shadeGui.Parent = playerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "PaddockClaim"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = DISPLAY_ORDER

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromOffset(L.CLAIM_MAX_W, 440)
	holder.Visible = false
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Name = "FitScale"
	fitScale.Parent = holder

	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.fromScale(1, 1)
	body.Parent = holder
	local popScale = Instance.new("UIScale")
	popScale.Name = "PopScale"
	popScale.Parent = body

	Kit.frame({
		Name = "Shadow",
		Color = Color3.new(0, 0, 0),
		Transparency = 0.6,
		Radius = 16,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 6),
		Size = UDim2.new(1, 12, 1, 12),
		ZIndex = 1,
		Parent = body,
	})
	local window = Kit.panel({ Name = "Window", Radius = 12, ZIndex = 2, Accent = accent(), Parent = body })
	window.Active = true -- clicks on the window never reach the world behind it
	local stripe: Frame? = nil
	local found = window:FindFirstChild("AccentStripe")
	if found and found:IsA("Frame") then
		stripe = found
	end

	-- Claim page ---------------------------------------------------------------------------------
	local claim = Instance.new("Frame")
	claim.Name = "Claim"
	claim.BackgroundTransparency = 1
	claim.Size = UDim2.fromScale(1, 1)
	claim.ZIndex = 3
	claim.Parent = window

	local title = Kit.text({ Name = "Title", Text = "CHOOSE YOUR TEAM", Font = Kit.Fonts.BlackItalic, TextSize = 32, Scaled = true, ZIndex = 3, Parent = claim })
	limit(title, 32, 22)

	-- the explanation scrolls with the cards, so short phone screens keep room for a card row
	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "Cards"
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.ScrollingDirection = Enum.ScrollingDirection.Y
	scroller.ScrollBarThickness = L.SCROLL_BAR
	scroller.ScrollBarImageColor3 = C.Line
	scroller.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	scroller.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	scroller.CanvasSize = UDim2.new()
	scroller.Selectable = false
	scroller.ZIndex = 3
	scroller.Parent = claim

	local explain = Kit.text({
		Name = "Explain",
		Text = EXPLAIN,
		Font = Kit.Fonts.SemiBold,
		TextSize = 16,
		Color = P.BODY_TEXT,
		Wrapped = true,
		YAlign = Enum.TextYAlignment.Top,
		ZIndex = 3,
		Parent = scroller,
	})

	local gridFrame = Instance.new("Frame")
	gridFrame.Name = "Grid"
	gridFrame.BackgroundTransparency = 1
	gridFrame.ZIndex = 3
	gridFrame.Parent = scroller
	local inset = Instance.new("UIPadding")
	inset.PaddingLeft = UDim.new(0, L.CARD_INSET)
	inset.PaddingRight = UDim.new(0, L.CARD_INSET)
	inset.PaddingTop = UDim.new(0, L.CARD_INSET)
	inset.PaddingBottom = UDim.new(0, L.CARD_INSET)
	inset.Parent = gridFrame
	local grid = Instance.new("UIGridLayout")
	grid.CellPadding = UDim2.fromOffset(L.GAP, L.GAP)
	grid.CellSize = UDim2.fromOffset(L.CARD_MIN_W, L.CARD_H)
	grid.SortOrder = Enum.SortOrder.LayoutOrder
	grid.Parent = gridFrame

	local cards: { Card } = {}
	for i, team in Teams.List do
		table.insert(cards, buildCard(gridFrame, team, i))
	end

	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.BackgroundTransparency = 1
	footer.ZIndex = 3
	footer.Parent = claim
	local freeText = Kit.text({ Name = "Free", Font = Kit.Fonts.Bold, TextSize = 15, Color = C.SubText, ZIndex = 3, Parent = footer })
	freeText.TextTruncate = Enum.TextTruncate.AtEnd
	local quick = Kit.button({
		Name = "QuickPick",
		Text = "QUICK PICK",
		Color = Kit.accent,
		TextColor = C.Text,
		TextSize = 20,
		Radius = 8,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(L.QUICK_W, L.BUTTON_H),
		ZIndex = 4,
		OnClick = function()
			onQuick()
		end,
		Parent = footer,
	})
	quick.Selectable = true

	-- Confirmation page ---------------------------------------------------------------------------
	local done = Instance.new("Frame")
	done.Name = "Done"
	done.BackgroundTransparency = 1
	done.Size = UDim2.fromScale(1, 1)
	done.ZIndex = 3
	done.Visible = false
	done.Parent = window

	local banner = Kit.frame({ Name = "Banner", Color = Kit.accent, Radius = 10, ZIndex = 3, Parent = done })
	Kit.gradient(banner, Color3.new(1, 1, 1), P.SHEEN, 90)
	local bannerEdge = Kit.stroke(banner, C.Line, 2, 0.15)
	local band = Kit.frame({ Name = "Livery", Radius = 3, Position = UDim2.new(1, -34, 0, 14), Size = UDim2.new(0, 10, 1, -28), ZIndex = 4, Parent = banner })
	local band2 = Kit.frame({ Name = "Livery2", Radius = 2, Position = UDim2.new(1, -20, 0, 14), Size = UDim2.new(0, 4, 1, -28), ZIndex = 4, Parent = banner })
	local kicker = Kit.text({
		Name = "Kicker",
		Text = "PADDOCK CLAIMED",
		Font = Kit.Fonts.Black,
		TextSize = 14,
		Position = UDim2.fromOffset(20, 14),
		Size = UDim2.new(1, -64, 0, 18),
		ZIndex = 4,
		Parent = banner,
	})
	kicker.TextTransparency = 0.15
	local doneTitle = Kit.text({
		Name = "Title",
		Font = Kit.Fonts.BlackItalic,
		TextSize = 34,
		Scaled = true,
		Position = UDim2.fromOffset(20, 34),
		Size = UDim2.new(1, -64, 0, 42),
		ZIndex = 4,
		Parent = banner,
	})
	limit(doneTitle, 34, 20)
	local doneBody = Kit.text({
		Name = "Body",
		Text = DONE_BODY,
		Font = Kit.Fonts.SemiBold,
		TextSize = 16,
		Color = P.BODY_TEXT,
		Wrapped = true,
		YAlign = Enum.TextYAlignment.Top,
		ZIndex = 3,
		Parent = done,
	})
	local home = Kit.button({
		Name = "Teleport",
		Text = "TELEPORT TO MY PADDOCK",
		Color = accent(),
		TextSize = 20,
		Radius = 8,
		Size = UDim2.fromOffset(L.HOME_MIN_W, L.BUTTON_H),
		ZIndex = 4,
		OnClick = function()
			goHome()
		end,
		Parent = done,
	})
	home.Selectable = true
	local stay = Kit.button({
		Name = "Stay",
		Text = "STAY HERE",
		Color = P.GHOST,
		TextSize = 20,
		Radius = 8,
		Size = UDim2.fromOffset(L.STAY_W, L.BUTTON_H),
		ZIndex = 4,
		OnClick = function()
			stayHere()
		end,
		Parent = done,
	})
	stay.Selectable = true

	gui.Parent = playerGui

	return {
		gui = gui,
		shade = shade,
		origin = origin,
		holder = holder,
		fitScale = fitScale,
		popScale = popScale,
		stripe = stripe,
		claim = claim,
		title = title,
		scroller = scroller,
		explain = explain,
		gridFrame = gridFrame,
		grid = grid,
		cards = cards,
		footer = footer,
		freeText = freeText,
		quick = quick,
		done = done,
		banner = banner,
		bannerEdge = bannerEdge,
		band = band,
		band2 = band2,
		kicker = kicker,
		doneTitle = doneTitle,
		doneBody = doneBody,
		home = home,
		stay = stay,
	}
end

------------------------------------------------------------------------------------------------
-- Render

local function renderCards()
	local u = ui
	if not u then
		return
	end
	local owners = plotOwners()
	local free = 0
	for _, card in u.cards do
		local o = owners[card.team.id]
		local isFree = o == nil
		local claiming = busy == card.team.id
		card.free = isFree
		if isFree then
			free += 1
		end
		-- taken cards dim hard; free ones dim lightly while a claim is on its way
		card.shade.Visible = not isFree or (busy ~= nil and not claiming)
		card.shade.BackgroundTransparency = if isFree then 0.55 else 0.35
		card.bar.BackgroundColor3 = if isFree then P.LIGHT else C.Carbon
		card.barText.TextColor3 = if isFree then C.Carbon else C.SubText
		card.barText.Text = if not isFree then "TAKEN" elseif claiming then "CLAIMING..." else "CLAIM"
		-- centred on a free card; left on a taken one, where the owner's name follows it
		card.barText.TextXAlignment = if isFree then Enum.TextXAlignment.Center else Enum.TextXAlignment.Left
		card.owner.Visible = not isFree
		if o then
			card.owner.Text = if o.mine then "YOU" else o.name or ""
		end
		card.button.Selectable = isFree
		if not isFree then
			card.pop.Scale = 1
		end
	end
	u.freeText.Text = if free == 0 then "NO PADDOCK FREE" else ("%d OF %d FREE"):format(free, #u.cards)
	local quickOn = free > 0 and busy == nil
	u.quick.BackgroundColor3 = if quickOn then Kit.accent else C.Disabled
	u.quick.TextColor3 = if quickOn then C.Text else C.SubText
	u.quick.Text = if busy == "" then "PICKING..." else "QUICK PICK"
	u.quick.Active = quickOn
end

local function renderDone()
	local u = ui
	if not u then
		return
	end
	local team = ownedTeam()
	local primary = if team then Color3.fromHex(team.primary) else Kit.accent
	local secondary = if team then Color3.fromHex(team.secondary) else C.Line
	local ink = inkOn(primary)
	u.banner.BackgroundColor3 = primary
	u.bannerEdge.Color = secondary
	u.band.BackgroundColor3 = secondary
	u.band2.BackgroundColor3 = if team then Color3.fromHex(team.accent) else C.Text
	u.kicker.TextColor3 = ink
	u.doneTitle.TextColor3 = ink
	u.doneTitle.Text = if team then ("TEAM %s IS YOURS"):format(string.upper(team.name)) else "YOUR PADDOCK IS READY"
	local c = accent()
	u.home:SetAttribute("BaseColor", c)
	u.home.BackgroundColor3 = if homeBusy then C.Disabled else c
	u.home.TextColor3 = if homeBusy then C.SubText else inkOn(c)
	u.home.Text = if homeBusy then "TELEPORTING..." else "TELEPORT TO MY PADDOCK"
	u.home.Active = not homeBusy
	if u.stripe then
		u.stripe.BackgroundColor3 = c
	end
end

------------------------------------------------------------------------------------------------
-- Layout (design px)

type ClaimMetrics = {
	innerW: number,
	explainW: number,
	explainH: number,
	cols: number,
	cellW: number,
	gridH: number,
	contentH: number,
	height: number,
}

local function claimMetrics(w: number): ClaimMetrics
	local innerW = w - 2 * L.PAD
	-- the scroller reaches CARD_INSET past the text column each side; its bar is always inset
	local canvasW = innerW + 2 * L.CARD_INSET - L.SCROLL_BAR
	local explainW = canvasW - 2 * L.CARD_INSET
	local explainH = textHeight(EXPLAIN, 16, explainW)
	local cols = math.clamp(math.floor((explainW + L.GAP) / (L.CARD_MIN_W + L.GAP)), 1, L.MAX_COLS)
	local cellW = math.floor((explainW - (cols - 1) * L.GAP) / cols)
	local rows = math.ceil(#Teams.List / cols)
	local gridH = rows * L.CARD_H + (rows - 1) * L.GAP + 2 * L.CARD_INSET
	local contentH = explainH + L.EXPLAIN_GAP + gridH
	return {
		innerW = innerW,
		explainW = explainW,
		explainH = explainH,
		cols = cols,
		cellW = cellW,
		gridH = gridH,
		contentH = contentH,
		height = L.PAD + L.TITLE_H + contentH + L.GAP + L.BUTTON_H + L.PAD,
	}
end

type DoneMetrics = { innerW: number, bodyH: number, side: boolean, height: number }

local function doneMetrics(w: number): DoneMetrics
	local innerW = w - 2 * L.PAD
	local bodyH = textHeight(DONE_BODY, 16, innerW)
	local side = innerW >= L.HOME_MIN_W + L.GAP + L.STAY_W
	local buttons = if side then L.BUTTON_H else 2 * L.BUTTON_H + 10
	return { innerW = innerW, bodyH = bodyH, side = side, height = L.PAD + L.BANNER_H + 14 + bodyH + 18 + buttons + L.PAD }
end

local function layoutClaim(u: Ui, w: number, h: number)
	local m = claimMetrics(w)
	u.title.Position = UDim2.fromOffset(L.PAD, L.PAD - 4)
	u.title.Size = UDim2.fromOffset(m.innerW, L.TITLE_H)
	local top = L.PAD + L.TITLE_H
	local bottom = h - L.PAD - L.BUTTON_H - L.GAP
	u.scroller.Position = UDim2.fromOffset(L.PAD - L.CARD_INSET, top)
	u.scroller.Size = UDim2.fromOffset(m.innerW + 2 * L.CARD_INSET, math.max(2 * L.CARD_INSET, bottom - top))
	u.scroller.CanvasSize = UDim2.fromOffset(0, m.contentH)
	u.explain.Position = UDim2.fromOffset(L.CARD_INSET, 0)
	u.explain.Size = UDim2.fromOffset(m.explainW, m.explainH)
	u.gridFrame.Position = UDim2.fromOffset(0, m.explainH + L.EXPLAIN_GAP)
	u.gridFrame.Size = UDim2.fromOffset(m.explainW + 2 * L.CARD_INSET, m.gridH)
	u.grid.CellSize = UDim2.fromOffset(m.cellW, L.CARD_H)
	u.grid.FillDirectionMaxCells = m.cols
	local quickW = math.min(L.QUICK_W, math.floor(m.innerW * 0.55))
	u.footer.Position = UDim2.fromOffset(L.PAD, h - L.PAD - L.BUTTON_H)
	u.footer.Size = UDim2.fromOffset(m.innerW, L.BUTTON_H)
	u.freeText.Size = UDim2.new(1, -(quickW + L.GAP), 1, 0)
	u.quick.Size = UDim2.fromOffset(quickW, L.BUTTON_H)
end

local function layoutDone(u: Ui, w: number)
	local m = doneMetrics(w)
	u.banner.Position = UDim2.fromOffset(L.PAD, L.PAD)
	u.banner.Size = UDim2.fromOffset(m.innerW, L.BANNER_H)
	local y = L.PAD + L.BANNER_H + 14
	u.doneBody.Position = UDim2.fromOffset(L.PAD, y)
	u.doneBody.Size = UDim2.fromOffset(m.innerW, m.bodyH)
	y += m.bodyH + 18
	if m.side then
		u.home.Position = UDim2.fromOffset(L.PAD, y)
		u.home.Size = UDim2.fromOffset(m.innerW - L.STAY_W - L.GAP, L.BUTTON_H)
		u.stay.Position = UDim2.fromOffset(L.PAD + m.innerW - L.STAY_W, y)
		u.stay.Size = UDim2.fromOffset(L.STAY_W, L.BUTTON_H)
	else
		u.home.Position = UDim2.fromOffset(L.PAD, y)
		u.home.Size = UDim2.fromOffset(m.innerW, L.BUTTON_H)
		u.stay.Position = UDim2.fromOffset(L.PAD, y + L.BUTTON_H + 10)
		u.stay.Size = UDim2.fromOffset(m.innerW, L.BUTTON_H)
	end
end

------------------------------------------------------------------------------------------------
-- Fit: the free part of the screen (gui-local px), the scale and the window size

type Box = { l: number, t: number, r: number, b: number }
type Fit = { scale: number, x: number, y: number, w: number, h: number }

local function boxOf(g: GuiObject, origin: Vector2): Box
	local p = g.AbsolutePosition - origin
	local s = g.AbsoluteSize
	return { l = p.X, t = p.Y, r = p.X + s.X, b = p.Y + s.Y }
end

-- RaceHud's visible panels: the top-centre stack (registration banner, lights, lap panel), the
-- next-race chip, the podium toast and, while a race runs, the timing tower.
local function hudObstacles(origin: Vector2): { Box }
	local out: { Box } = {}
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local found = pg and pg:FindFirstChild("RaceHud")
	local race: ScreenGui? = nil
	if found and found:IsA("ScreenGui") then
		race = found
	end
	if not race or not race.Enabled then
		return out
	end
	local function add(g: Instance)
		if g:IsA("GuiObject") and g.Visible and g.AbsoluteSize.X > 2 and g.AbsoluteSize.Y > 2 then
			table.insert(out, boxOf(g, origin))
		end
	end
	for _, name in { "TopStack", "ChipHolder", "ResultToastHolder" } do
		local holder = race:FindFirstChild(name)
		if holder and holder:IsA("GuiObject") and holder.Visible then
			for _, c in holder:GetChildren() do
				add(c)
			end
		end
	end
	local s = raceState()
	if s == Races.States.Racing or s == Races.States.Finishing then
		local tower = race:FindFirstChild("TimingTower")
		if tower then
			add(tower)
		end
	end
	return out
end

-- Shrinks `box` off `o`: below it, or beside it when that leaves a bigger window at least
-- `minW` wide.
local function carve(box: Box, o: Box, minW: number)
	if o.r <= box.l or o.l >= box.r or o.b <= box.t or o.t >= box.b then
		return
	end
	local belowT = o.b + L.HUD_GAP
	local belowArea = (box.r - box.l) * math.max(0, box.b - belowT)
	local sideL, sideR = box.l, box.r
	if (o.l + o.r) / 2 > (box.l + box.r) / 2 then
		sideR = o.l - L.HUD_GAP
	else
		sideL = o.r + L.HUD_GAP
	end
	local sideArea = if sideR - sideL >= minW then (sideR - sideL) * (box.b - box.t) else -1
	if sideArea > belowArea then
		box.l, box.r = sideL, sideR
	else
		box.t = belowT
	end
end

-- Bottom of the Roblox topbar strip (where TopBar lives), in gui-local px. TopbarInset is in
-- screen px; the origin frame turns absolute positions into screen px.
local function topReserve(u: Ui): number
	local ok, inset = pcall(function(): any
		return (GuiService :: any).TopbarInset
	end)
	local bottom = if ok and typeof(inset) == "Rect" and inset.Height > 0 then inset.Max.Y + 4 else L.TOP_FALLBACK
	return bottom + u.origin.AbsolutePosition.Y - u.gui.AbsolutePosition.Y
end

local function computeFit(u: Ui): Fit?
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return nil
	end
	local origin = u.gui.AbsolutePosition
	local touch = UserInputService.TouchEnabled
	local base = math.clamp(math.min(size.X / L.REF_W, size.Y / L.REF_H), L.MIN_SCALE, L.MAX_SCALE)
	if touch then
		base = math.max(base, L.TOUCH_SCALE)
	end
	local box: Box = { l = L.MARGIN, t = math.max(L.MARGIN, topReserve(u)), r = size.X - L.MARGIN, b = size.Y - L.MARGIN }
	for _, o in hudObstacles(origin) do
		carve(box, o, L.MIN_W * base)
	end
	local w, h = box.r - box.l, box.b - box.t
	if w < 60 or h < 60 then
		return nil
	end
	local isDone = page == "Done"
	local maxW = if isDone then L.DONE_MAX_W else L.CLAIM_MAX_W
	-- width first: the window never gets narrower than MIN_W design px
	local s = math.min(base, w / L.MIN_W)
	local dw = math.floor(math.min(maxW, w / s))
	-- desktop windows shrink a little rather than scroll the cards
	if not isDone and not touch then
		local full = claimMetrics(dw).height
		if full * s > h then
			s = math.max(math.min(s, h / full), math.min(s, L.MIN_SCALE))
			dw = math.floor(math.min(maxW, w / s))
		end
	end
	-- then height: the confirmation fits whole, the claim page down to its scrolling minimum
	local need = if isDone then doneMetrics(dw).height else L.CLAIM_MIN_H
	if need * s > h then
		s = h / need
		dw = math.floor(math.min(maxW, w / s))
		if isDone then
			s = math.min(s, h / doneMetrics(dw).height)
		end
	end
	if s < L.FLOOR_SCALE then
		s = L.FLOOR_SCALE
		dw = math.floor(math.min(maxW, w / s))
	end
	local natural = if isDone then doneMetrics(dw).height else claimMetrics(dw).height
	return {
		scale = s,
		x = math.floor((box.l + box.r) / 2 + 0.5),
		y = math.floor((box.t + box.b) / 2 + 0.5),
		w = dw,
		h = math.floor(math.min(natural, h / s)),
	}
end

local function applyFit(u: Ui, fit: Fit)
	local key = ("%s|%.3f|%d|%d|%d|%d"):format(page, fit.scale, fit.x, fit.y, fit.w, fit.h)
	if key == lastFit then
		return
	end
	lastFit = key
	u.fitScale.Scale = fit.scale
	u.holder.Position = UDim2.fromOffset(fit.x, fit.y)
	u.holder.Size = UDim2.fromOffset(fit.w, fit.h)
	if page == "Done" then
		layoutDone(u, fit.w)
	else
		layoutClaim(u, fit.w, fit.h)
	end
end

local function refit()
	local u = ui
	if not u or not shown then
		return
	end
	local fit = computeFit(u)
	if fit then
		applyFit(u, fit)
	end
end

------------------------------------------------------------------------------------------------
-- Show / hide

local function selectDefault(u: Ui)
	if not UserInputService.GamepadEnabled then
		return
	end
	if page == "Done" then
		GuiService.SelectedObject = u.home
		return
	end
	for _, card in u.cards do
		if card.free then
			GuiService.SelectedObject = card.button
			return
		end
	end
	GuiService.SelectedObject = u.quick
end

-- Gamepad B on the confirmation is STAY HERE. Above DriveInput (High + 100), as the shop does.
local function bindBack(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority(BACK_ACTION, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				stayHere()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(BACK_ACTION)
	end
end

local function setShown(on: boolean)
	local u = ui
	if not u or on == shown then
		return
	end
	shown = on
	popToken += 1
	local token = popToken
	if on then
		lastFit = ""
		local fit = computeFit(u)
		if fit then
			applyFit(u, fit)
		end
		if player:GetAttribute("OpenPanel") ~= PANEL_NAME then
			player:SetAttribute("OpenPanel", PANEL_NAME) -- other panels close themselves
		end
		u.popScale.Scale = 0.86
		u.holder.Visible = true
		Kit.tween(u.popScale, POP_IN, { Scale = 1 })
		u.shade.Visible = true
		Kit.tween(u.shade, FADE, { BackgroundTransparency = SHADE_ALPHA })
		bindBack(page == "Done")
		selectDefault(u)
	else
		if player:GetAttribute("OpenPanel") == PANEL_NAME then
			player:SetAttribute("OpenPanel", nil)
		end
		bindBack(false)
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(u.gui) then
			GuiService.SelectedObject = nil
		end
		Kit.tween(u.shade, FADE, { BackgroundTransparency = 1 }).Completed:Once(function()
			if popToken == token then
				u.shade.Visible = false
			end
		end)
		Kit.tween(u.popScale, POP_OUT, { Scale = 0.86 }).Completed:Once(function()
			if popToken == token then
				u.holder.Visible = false
				u.popScale.Scale = 1
			end
		end)
	end
	topBarCall("setActive", on)
	refreshBadge()
end

local function update()
	-- the confirmation is never held through a race or a drive: it would pop up again afterwards
	if page == "Done" and wanted and (raceLocked() or driving()) then
		wanted = false
	end
	setShown(wanted and not steppingAside())
end

local function setPage(p: Page)
	page = p
	local u = ui
	if not u then
		return
	end
	u.claim.Visible = p == "Claim"
	u.done.Visible = p == "Done"
	lastFit = ""
	if shown then
		refit()
		u.popScale.Scale = 0.94
		Kit.tween(u.popScale, POP_IN, { Scale = 1 })
		bindBack(p == "Done")
		selectDefault(u)
	end
end

-- PlotIndex arrived (a claim here or a walk into a free paddock), or is missing.
local function onOwnership()
	local idx = ownedIndex()
	if idx == nil then
		-- no plot (every session starts here): the claim screen stays until there is one
		ownedSeen = false
		if page ~= "Claim" then
			setPage("Claim")
		end
		wanted = true
	elseif not ownedSeen then
		ownedSeen = true
		busy = nil
		renderDone()
		if insideOwnPlot() or steppingAside() then
			-- walked into a free paddock (already home), or busy elsewhere: nothing to confirm
			wanted = false
		else
			wanted = true
			setPage("Done")
		end
	else
		renderDone()
	end
	renderCards()
	update()
	refreshBadge()
end

------------------------------------------------------------------------------------------------
-- Actions

local function claim(teamId: string?)
	if busy ~= nil or ownedIndex() ~= nil then
		return
	end
	busy = teamId or ""
	renderCards()
	request("ClaimPlot", function(ok: boolean, msg: string?, extra: any)
		busy = nil
		if ok then
			if type(extra) == "number" then
				claimedIndex = extra
			end
			onOwnership()
		else
			notify(msg or "Couldn't claim that paddock. Try again.", "Bad")
		end
		renderCards()
	end, teamId)
end

function onCard(team: Team)
	local u = ui
	if not u then
		return
	end
	for _, card in u.cards do
		if card.team == team and card.free then
			claim(team.id)
			return
		end
	end
end

function onQuick()
	local u = ui
	if u and u.quick.Active then
		claim(nil)
	end
end

function goHome()
	if homeBusy then
		return
	end
	if ownedIndex() == nil then
		Lobby.open()
		return
	end
	local now = os.clock()
	if now < homeReadyAt then
		return
	end
	homeReadyAt = now + L.HOME_COOLDOWN
	homeBusy = true
	renderDone()
	request("GoToPlot", function(ok: boolean, msg: string?, _extra: any)
		homeBusy = false
		renderDone()
		if ok then
			if page == "Done" then
				wanted = false
				update()
			end
		else
			notify(msg or "Couldn't teleport you. Try again.", "Bad")
		end
	end)
end

function stayHere()
	if ownedIndex() == nil then
		return -- a plot comes first
	end
	wanted = false
	update()
end

------------------------------------------------------------------------------------------------
-- Public API

function Lobby.isOpen(): boolean
	return shown
end

function Lobby.open()
	local u = ui
	if not u then
		return
	end
	local hasPlot = ownedIndex() ~= nil
	if raceLocked() or driving() then
		if hasPlot then
			return -- the confirmation is not worth holding until the car is parked
		end
		-- the claim panel comes back by itself once the race or the drive is over
		wanted = true
		notify(if raceLocked() then "Pick your team after the race." else "Pick your team once you're out of the car.", "Info")
		update()
		return
	end
	if hasPlot and page ~= "Done" then
		setPage("Done")
	end
	wanted = true
	if otherPanel() then
		player:SetAttribute("OpenPanel", PANEL_NAME) -- the open panel closes itself
	end
	if shown then
		-- already up: a nudge, so the button press still answers
		u.popScale.Scale = 1.04
		Kit.tween(u.popScale, SPRING, { Scale = 1 })
	end
	update()
end

function Lobby.close()
	if ownedIndex() == nil then
		return -- the claim panel only steps aside
	end
	wanted = false
	update()
end

------------------------------------------------------------------------------------------------
-- Init

local renderQueued = false
local function scheduleRender()
	if renderQueued then
		return
	end
	renderQueued = true
	task.defer(function()
		renderQueued = false
		renderCards()
	end)
end

local function watchPlots()
	local content = workspace:WaitForChild("Content", 60)
	local folder = content and content:WaitForChild("Plots", 60)
	if not folder then
		warn("[Lobby] workspace.Content.Plots not found; every team shows as free")
		return
	end
	plotsFolder = folder
	local hooked: { [Instance]: boolean } = {}
	local function hook(m: Instance)
		if hooked[m] then
			return
		end
		hooked[m] = true
		for _, key in { "OwnerUserId", "OwnerName", "TeamId" } do
			m:GetAttributeChangedSignal(key):Connect(scheduleRender)
		end
	end
	for _, m in folder:GetChildren() do
		hook(m)
	end
	folder.ChildAdded:Connect(function(m: Instance)
		hook(m)
		scheduleRender()
	end)
	folder.ChildRemoved:Connect(function(m: Instance)
		hooked[m] = nil
		scheduleRender()
	end)
	scheduleRender()
end

local function onPaddockButton()
	if ownedIndex() ~= nil then
		goHome()
	else
		Lobby.open()
	end
end

local function registerTopBar()
	local mod = script.Parent:WaitForChild("TopBar", 30)
	if not mod or not mod:IsA("ModuleScript") then
		warn("[Lobby] TopBar module not found; no PADDOCK button")
		return
	end
	local okRequire, api = pcall((require :: any), mod)
	if not okRequire or type(api) ~= "table" or type(api.registerButton) ~= "function" then
		warn("[Lobby] TopBar.registerButton is not available: " .. tostring(api))
		return
	end
	local ok, err = pcall(api.registerButton, TOPBAR_NAME, TOPBAR_ICON, onPaddockButton)
	if not ok then
		warn("[Lobby] TopBar.registerButton failed: " .. tostring(err))
		return
	end
	topBar = api
	topBarCall("setActive", shown)
	refreshBadge()
end

local started = false

function Lobby.init()
	if started then
		return
	end
	started = true
	local u = build()
	ui = u

	-- a plot owned before we started is not a fresh claim: nothing to confirm
	ownedSeen = ownedIndex() ~= nil
	wanted = not ownedSeen
	setPage(if ownedSeen then "Done" else "Claim")
	-- a first layout at full size, so nothing shows unplaced before the screen is measured
	layoutClaim(u, L.CLAIM_MAX_W, 440)
	layoutDone(u, L.DONE_MAX_W)
	renderCards()
	renderDone()

	player:GetAttributeChangedSignal("PlotIndex"):Connect(function()
		claimedIndex = nil -- the attribute is the truth from here on
		onOwnership()
	end)
	player:GetAttributeChangedSignal("TeamId"):Connect(renderDone)
	player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		if page == "Done" and otherPanel() then
			wanted = false -- another panel replaces the confirmation for good
		end
		update()
	end)
	player:GetAttributeChangedSignal("RaceEntered"):Connect(update)
	workspace:GetAttributeChangedSignal("RaceId"):Connect(update)
	workspace:GetAttributeChangedSignal("RaceState"):Connect(function()
		update()
		task.delay(0.4, refit) -- once RaceHud's panels have popped in or out
	end)
	if DriveController then
		pcall(function()
			DriveController.Changed:Connect(update)
		end)
	end
	u.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(refit)

	task.spawn(watchPlots)
	task.spawn(registerTopBar)
	task.spawn(function()
		while true do
			task.wait(L.TICK)
			update() -- anything the signals above missed
			refit()
		end
	end)
	update()
end

return Lobby
