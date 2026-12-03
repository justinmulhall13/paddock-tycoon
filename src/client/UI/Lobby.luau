--!strict
-- Paddock claim screen and the PADDOCK top bar button.
--
--   * Nobody owns a plot on joining: every session starts at the hub (the race lobby) on the
--     infield plaza, by the trophy monument and the leaderboards. Until the player owns one
--     (player attribute PlotIndex) a CHOOSE YOUR TEAM panel shows the six teams (Teams.List
--     order) as cards in their colours. A free card claims that paddock (ClaimPlot); a taken one
--     shows TAKEN and its owner's display name (plot model attribute OwnerName) and can't be
--     pressed. QUICK PICK takes the first free one. The cards follow the plot models'
--     OwnerUserId live.
--   * When PlotIndex appears (a claim here, or walking into a free paddock) the panel turns into
--     a confirmation, TEAM <COLOUR> IS YOURS, with TELEPORT TO MY PADDOCK (GoToPlot) and STAY
--     HERE. Someone who walked in is already home, so for them it just closes.
--   * Look: Kit.windows with the pit header (the title on a raked plate, speed slashes, a carbon
--     end-cap with the chequered flag, the red X on the confirmation) and the red and white kerb
--     under it: a yellow plate with the white title on the claim page, the team colour on the
--     confirmation. Team cards in their colours with two raked livery slashes in the team's
--     secondary and accent colours (when the card is wide enough to keep the motto whole) and a
--     white CLAIM pill with ">>>" in the team colour (grey for Silver); taken cards keep TAKEN and
--     the owner's name, no marks. Under the cards "%d OF %d FREE" and six grid-slot plates in the
--     team colours (grey once taken), and an orange QUICK PICK with white ">>>". A bright green
--     TELEPORT button with bold white outlined text and white ">>>". The claim page and the
--     confirmation are two windows, so the claim header has no empty close slot. Text never
--     renders under 14 px.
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
local DONE_BODY = ("Build your track, buy cars and hire drivers. The Grand Prix runs every %d minutes."):format(MINUTES)
local CLAIM_TITLE = "CHOOSE YOUR TEAM"

-- Layout in design px; one UIScale fits the window into the free part of the screen. Kept in a
-- table: a Luau function (this chunk included) has 200 registers.
local L = {
	CLAIM_MAX_W = 780,
	DONE_MAX_W = 600,
	MIN_W = 336, -- below this the scale shrinks instead of the window
	CLAIM_MIN_H = 261, -- the claim page scrolls its cards down to this height, then the scale shrinks
	-- (13 px over the old 248: the pit header's kerb, so the cards keep the same scrolling room)
	REF_W = 1280, -- screen that shows the window at scale 1
	REF_H = 760,
	MIN_SCALE = 0.88, -- 16 px body text never renders under 14 px (Kit.safeScale)
	MAX_SCALE = 1.1,
	TOUCH_SCALE = 0.88,
	FLOOR_SCALE = 0.88,
	SNAP_ONE = 0.08, -- fit scales within this of 1 snap to 1
	FACE_BACK = 12, -- studs behind the character the camera swings to after a teleport home
	FACE_UP = 4,
	MARGIN = 12, -- screen px kept clear around the window
	HUD_GAP = 10, -- screen px kept clear of RaceHud's panels and the side menu
	TOP_FALLBACK = 64, -- Roblox topbar strip when GuiService.TopbarInset is unknown
	PAD = 14, -- Kit.window's body padding
	HEADER = 56, -- Kit.window header (its pit header and kerb: Kit.windowBodyTop)
	GAP = 12,
	EXPLAIN_GAP = 8,
	BUTTON_H = 56,
	QUICK_W = 210,
	CARD_H = 116,
	CARD_MIN_W = 150,
	MAX_COLS = 3,
	SCROLL_BAR = 6,
	CARD_INSET = 6, -- room inside the scroller for a card's hover scale and outline
	CARD_PAD = 14, -- a card's name and motto start this far in
	STATUS_H = 36, -- the CLAIM / TAKEN pill along a card's bottom
	STATUS_BOTTOM = 14,
	LIVERY_W = 56, -- the livery slashes' clip, top right of a card (Kit.livery)
	LIVERY_RIGHT = 16, -- clip to the card's right edge: clear of its 14 px corner
	LIVERY_GAP = 4, -- name and motto end this far left of the livery
	MARK_N = 3, -- the ">>>" go marks (Kit.chevrons) on CLAIM and the go buttons
	MARK_SIZE = 10,
	MARK_RIGHT = 10, -- px from the right edge of the pill or button
	MARK_ROOM = 8, -- px kept between the centred text and the marks
	SLOT = 18, -- the grid-slot plates beside "%d OF %d FREE"
	SLOT_GAP = 3,
	SLOT_TEXT_GAP = 10,
	FREE_TEXT = 20,
	HOME_MIN_W = 320, -- TELEPORT TO MY PADDOCK
	STAY_W = 170,
	TEXT = 16, -- body copy size
	REPLY_TIMEOUT = 12, -- GoToPlot streams the paddock in before the move (up to ~6 s)
	HOME_COOLDOWN = 2.5, -- the server's teleport cooldown is 2 s
	TICK = 0.5, -- re-fit while open: RaceHud's panels come and go
	INSIDE_SLACK = 6, -- studs: PlotIndex lands a moment after the fence is crossed
}

local P = { -- palette on top of Kit.Colors
	CLAIM_HEADER = C.Yellow,
	HOME = C.Green, -- the one big action: bright green, bold white outlined text
	STAY = C.PanelLight,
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
	name: TextLabel,
	motto: TextLabel,
	livery: Frame, -- Kit.livery: shown while the card is wide enough to keep the motto whole
	bar: Frame,
	barText: TextLabel,
	owner: TextLabel,
	marks: Frame, -- ">>>" on a free card's CLAIM pill
	free: boolean,
}

type Ui = {
	gui: ScreenGui,
	shade: Frame,
	origin: Frame, -- zero-size frame at the screen's top-left (absolute -> screen px)
	holder: Frame,
	fitScale: UIScale,
	popScale: UIScale,
	claimWin: Kit.Window, -- CHOOSE YOUR TEAM: yellow plate, no close button
	doneWin: Kit.Window, -- TEAM ... IS YOURS!: the team colour, the red X is STAY HERE
	claim: Frame,
	scroller: ScrollingFrame,
	explain: TextLabel,
	gridFrame: Frame,
	grid: UIGridLayout,
	cards: { Card },
	footer: Frame,
	freeText: TextLabel,
	slotRow: Frame, -- one grid-slot plate a team, beside or under the free count
	slots: { Frame },
	quick: TextButton,
	quickMarks: Frame,
	done: Frame,
	doneBody: TextLabel,
	home: TextButton,
	homeMarks: Frame,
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
local cellWidth = 0 -- design px of a team card at the current layout
local footerRoom = 0 -- design px left of QUICK PICK for the free count and the slot plates
local plotsFolder: Instance? = nil
local topBar: any = nil

-- Actions, defined further down (the builders wire buttons to them).
local onCard: (Team) -> ()
local onQuick: () -> ()
local goHome: () -> ()
local stayHere: () -> ()
local faceForward: () -> ()

------------------------------------------------------------------------------------------------
-- Helpers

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

-- Text metrics. Body copy is BuilderSans Bold, measured with Gotham Bold (a touch wider, so the
-- boxes never come up short); titles and buttons are FredokaOne.
local function textSize(text: string, size: number, width: number, font: Enum.Font): Vector2
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, font, Vector2.new(width, 10000))
	end)
	if ok then
		return v
	end
	local w = #text * size * 0.6
	return Vector2.new(math.min(w, width), math.ceil(w / math.max(1, width)) * size * 1.25)
end

local function titleWidth(text: string, size: number): number
	return math.ceil(textSize(text, size, 10000, Enum.Font.FredokaOne).X)
end

local function textHeight(text: string, size: number, width: number): number
	return math.ceil(textSize(text, size, math.max(20, width), Enum.Font.GothamBold).Y) + 4
end

local TAKEN_W = titleWidth("TAKEN", 18)

-- The widest team name (FredokaOne 28) or motto (BuilderSans Bold 16) on a card, so the livery
-- only shows on cards wide enough to keep every name and motto whole (all cards alike).
local liveryNeed: number? = nil
local function cardTextNeed(): number
	local need = liveryNeed
	if need then
		return need
	end
	local widest = 0
	for _, team in Teams.List do
		widest = math.max(widest, titleWidth(string.upper(team.name), 28))
		widest = math.max(widest, math.ceil(textSize(team.motto, L.TEXT, 10000, Enum.Font.BuilderSansBold).X))
	end
	liveryNeed = widest + 2
	return widest + 2
end

-- ">>>" go marks (Kit.chevrons) at a pill's or a button's right end. Built once, hidden until
-- placeMarks shows them.
local function addMarks(parent: GuiObject, color: Color3): Frame
	local marks = Kit.chevrons(parent, 0, 0, L.MARK_N, color, L.MARK_SIZE)
	marks.Name = "GoMarks"
	marks.Visible = false
	return marks
end

-- Shows a button's go marks when its text still fits, centred, between its left edge and the
-- marks; the button's "Lip" padding moves the text over to make room. widthPx: the button's
-- design width.
local function placeMarks(b: TextButton, marks: Frame, widthPx: number, on: boolean)
	local mw, mh = marks.Size.X.Offset, marks.Size.Y.Offset
	local room = mw + L.MARK_RIGHT + L.MARK_ROOM
	local found = b:FindFirstChild("Lip")
	local lip: UIPadding? = if found and found:IsA("UIPadding") then found :: UIPadding else nil
	local left = if lip then lip.PaddingLeft.Offset else 0
	local fits = titleWidth(b.Text, b.TextSize) + L.MARK_ROOM <= widthPx - left - room
	local show = on and fits and lip ~= nil
	marks.Visible = show
	if lip then
		lip.PaddingRight = UDim.new(0, if show then room else 0)
	end
	-- the lip padding moves children too: offset it back so the marks sit at the button's edge
	marks.Position = UDim2.new(1, (if show then room else 0) - mw - L.MARK_RIGHT, 0.5, -mh // 2)
end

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

-- an entrant the race still holds (past the flag at the leaderboards it lets go: Races.held)
local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	return Races.held(id, player:GetAttribute("RaceEntered"), player:GetAttribute("RaceFinished"))
		and RACE_LOCKED[raceState()] == true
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

	local b = Instance.new("TextButton")
	b.Name = "Team_" .. team.name
	b.Text = ""
	b.AutoButtonColor = false
	b.BackgroundColor3 = primary
	b.BorderSizePixel = 0
	b.LayoutOrder = order
	b.ZIndex = 3
	b.Selectable = true
	Kit.corner(b, 14)
	Kit.stroke(b) -- the solid dark outline keeps the navy and green cards clear on the blue window
	Kit.bevel(b, 6)
	local pop = Instance.new("UIScale")
	pop.Parent = b

	local name = Kit.text({
		Name = "Name",
		Text = string.upper(team.name),
		Font = Kit.Fonts.Title,
		TextSize = 28,
		Color = Kit.inkOn(primary, 28),
		Position = UDim2.fromOffset(L.CARD_PAD, 8),
		Size = UDim2.new(1, -2 * L.CARD_PAD, 0, 34),
		Outline = true,
		ZIndex = 4,
		Parent = b,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local motto = Kit.text({
		Name = "Motto",
		Text = team.motto,
		Font = Kit.Fonts.Body,
		TextSize = L.TEXT,
		Color = Kit.inkOn(primary, L.TEXT),
		Position = UDim2.fromOffset(L.CARD_PAD, 42),
		Size = UDim2.new(1, -2 * L.CARD_PAD, 0, 20),
		ZIndex = 4,
		Parent = b,
	})
	motto.TextTruncate = Enum.TextTruncate.AtEnd

	-- livery: the team's secondary and accent as two raked slashes, top right, down to just above
	-- the status pill (layoutClaim hides it, and gives the name and motto the full width, on a
	-- card too narrow to keep them whole beside it)
	local livery = Kit.livery(b, team, {
		Width = L.LIVERY_W,
		Height = L.CARD_H - L.STATUS_BOTTOM - L.STATUS_H - 4,
		Right = L.LIVERY_RIGHT,
		Fill = primary,
		ZIndex = 4,
	})

	local shade = Kit.frame({ Name = "Shade", Color = C.Carbon, Transparency = 0.35, Radius = 14, ZIndex = 5, Parent = b })
	shade.Visible = false

	-- status pill: a white CLAIM on a free card, TAKEN and the owner's name on a taken one
	local bar = Kit.frame({
		Name = "Status",
		Color = C.White,
		Radius = 10,
		Stroke = true,
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 10, 1, -L.STATUS_BOTTOM),
		Size = UDim2.new(1, -20, 0, L.STATUS_H),
		ZIndex = 6,
		Parent = b,
	})
	-- ">>>" in the team colour on a free card's white CLAIM pill (grey for light Silver)
	local marks = addMarks(bar, if Kit.isLight(primary) then C.Disabled else Kit.teamMark(team))
	local barText = Kit.text({
		Name = "State",
		Text = "CLAIM",
		Font = Kit.Fonts.Title,
		TextSize = 20,
		Color = C.Ink,
		Position = UDim2.fromOffset(10, 0),
		Size = UDim2.new(1, -20, 1, 0),
		Outline = true,
		ZIndex = 7,
		Parent = bar,
	})
	local owner = Kit.text({
		Name = "Owner",
		Font = Kit.Fonts.Body,
		TextSize = L.TEXT,
		Color = C.Text,
		Position = UDim2.fromOffset(18 + TAKEN_W, 0),
		Size = UDim2.new(1, -(28 + TAKEN_W), 1, 0),
		ZIndex = 7,
		Parent = bar,
	})
	owner.TextTruncate = Enum.TextTruncate.AtEnd
	owner.Visible = false
	b.Parent = parent

	local card: Card = {
		team = team,
		button = b,
		pop = pop,
		shade = shade,
		name = name,
		motto = motto,
		livery = livery,
		bar = bar,
		barText = barText,
		owner = owner,
		marks = marks,
		free = true,
	}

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
	-- top-left anchored on a whole pixel (fit() floors it): a centre anchor on an odd scaled size
	-- puts the whole card, and its text, on a half pixel
	holder.Position = UDim2.fromOffset(0, 0)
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

	-- Two windows, one a page: the claim page has no way out (the rest of the game hangs off a
	-- plot), so its pit header has no close slot; the confirmation's red X is STAY HERE.
	local claimWin = Kit.window({
		Name = "Window",
		Size = UDim2.fromScale(1, 1),
		Accent = P.CLAIM_HEADER,
		Title = CLAIM_TITLE,
		HeaderHeight = L.HEADER,
		ZIndex = 2,
		Parent = body,
	})
	claimWin.root.Active = true -- clicks on the window never reach the world behind it
	Kit.fitText(claimWin.title, 30) -- the plate is clamped on a narrow window: the title shrinks with it
	local doneWin = Kit.window({
		Name = "DoneWindow",
		Size = UDim2.fromScale(1, 1),
		Accent = Kit.accent,
		Title = "",
		HeaderHeight = L.HEADER,
		ZIndex = 2,
		OnClose = function()
			stayHere()
		end,
		Parent = body,
	})
	doneWin.root.Active = true
	doneWin.root.Visible = false
	-- TEAM ORANGE IS YOURS! is long: on a narrow window it takes two lines before it gets small
	doneWin.title.TextWrapped = true
	Kit.fitText(doneWin.title, 30)

	-- Claim page ---------------------------------------------------------------------------------
	local claim = Instance.new("Frame")
	claim.Name = "Claim"
	claim.BackgroundTransparency = 1
	claim.Size = UDim2.fromScale(1, 1)
	claim.ZIndex = 3
	claim.Parent = claimWin.body

	-- the explanation scrolls with the cards, so short phone screens keep room for a card row
	local scroller = Instance.new("ScrollingFrame")
	scroller.Name = "Cards"
	scroller.BackgroundTransparency = 1
	scroller.BorderSizePixel = 0
	scroller.ScrollingDirection = Enum.ScrollingDirection.Y
	scroller.ScrollBarThickness = L.SCROLL_BAR
	scroller.ScrollBarImageColor3 = C.White
	scroller.VerticalScrollBarInset = Enum.ScrollBarInset.Always
	scroller.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
	scroller.CanvasSize = UDim2.new()
	scroller.Selectable = false
	scroller.ZIndex = 3
	scroller.Parent = claim

	local explain = Kit.text({
		Name = "Explain",
		Text = EXPLAIN,
		Font = Kit.Fonts.Body,
		TextSize = L.TEXT,
		Color = C.SubText,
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
	local freeText = Kit.text({ Name = "Free", Font = Kit.Fonts.Title, TextSize = L.FREE_TEXT, Color = C.Text, Outline = true, ZIndex = 3, Parent = footer })
	freeText.TextTruncate = Enum.TextTruncate.AtEnd
	-- the grid: one slot plate a team, in its colour while free (layoutFooter places the row)
	local slotRow = Instance.new("Frame")
	slotRow.Name = "Slots"
	slotRow.BackgroundTransparency = 1
	slotRow.Size = UDim2.fromOffset(#Teams.List * (L.SLOT + L.SLOT_GAP) - L.SLOT_GAP, L.SLOT)
	slotRow.ZIndex = 3
	slotRow.Parent = footer
	local slots: { Frame } = {}
	for i, team in Teams.List do
		local slot = Kit.frame({
			Name = "Slot_" .. team.name,
			Color = Color3.fromHex(team.primary),
			Radius = 4,
			Size = UDim2.fromOffset(L.SLOT, L.SLOT),
			Position = UDim2.fromOffset((i - 1) * (L.SLOT + L.SLOT_GAP), 0),
			ZIndex = 3,
			Parent = slotRow,
		})
		Kit.stroke(slot, C.Outline, 2, 0)
		table.insert(slots, slot)
	end
	local quick = Kit.button({
		Name = "QuickPick",
		Text = "QUICK PICK",
		Color = C.Orange,
		TextColor = C.Text,
		TextSize = 22,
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
	local quickMarks = addMarks(quick, C.White)

	-- Confirmation page ---------------------------------------------------------------------------
	local done = Instance.new("Frame")
	done.Name = "Done"
	done.BackgroundTransparency = 1
	done.Size = UDim2.fromScale(1, 1)
	done.ZIndex = 3
	done.Parent = doneWin.body

	local doneBody = Kit.text({
		Name = "Body",
		Text = DONE_BODY,
		Font = Kit.Fonts.Body,
		TextSize = 18,
		Color = C.Text,
		Wrapped = true,
		Outline = true,
		YAlign = Enum.TextYAlignment.Top,
		ZIndex = 3,
		Parent = done,
	})
	local home = Kit.button({
		Name = "Teleport",
		Text = "TELEPORT TO MY PADDOCK",
		Color = P.HOME,
		TextColor = C.Text,
		TextSize = 22,
		Size = UDim2.fromOffset(L.HOME_MIN_W, L.BUTTON_H),
		ZIndex = 4,
		OnClick = function()
			goHome()
		end,
		Parent = done,
	})
	home.Selectable = true
	local homeMarks = addMarks(home, C.White)
	local stay = Kit.button({
		Name = "Stay",
		Text = "STAY HERE",
		Color = P.STAY,
		TextColor = C.Text,
		TextSize = 22,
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
		claimWin = claimWin,
		doneWin = doneWin,
		claim = claim,
		scroller = scroller,
		explain = explain,
		gridFrame = gridFrame,
		grid = grid,
		cards = cards,
		footer = footer,
		freeText = freeText,
		slotRow = slotRow,
		slots = slots,
		quick = quick,
		quickMarks = quickMarks,
		done = done,
		doneBody = doneBody,
		home = home,
		homeMarks = homeMarks,
		stay = stay,
	}
end

------------------------------------------------------------------------------------------------
-- Render

-- A free card's ">>>" on its CLAIM pill: hidden while any claim is on its way, on a taken card,
-- and on a card too narrow to keep CLAIM centred clear of them.
local CLAIM_W = titleWidth("CLAIM", 20)
local function cardMarks(card: Card)
	local marks = card.marks
	local mw, mh = marks.Size.X.Offset, marks.Size.Y.Offset
	local barW = cellWidth - 20
	local room = barW >= CLAIM_W + 2 * (mw + L.MARK_RIGHT + L.MARK_ROOM)
	marks.Position = UDim2.new(1, -(mw + L.MARK_RIGHT), 0.5, -mh // 2)
	marks.Visible = card.free and busy == nil and room
end

-- The free count and the grid-slot plates: side by side when they fit left of QUICK PICK, the
-- plates under the count when only they fit, else the count alone.
local function layoutFooter(u: Ui)
	local textW = titleWidth(u.freeText.Text, L.FREE_TEXT)
	local rowW = u.slotRow.Size.X.Offset
	local room = footerRoom
	if room >= textW + L.SLOT_TEXT_GAP + rowW then
		u.freeText.Position = UDim2.fromOffset(0, 0)
		u.freeText.Size = UDim2.new(0, room, 1, 0)
		u.slotRow.Position = UDim2.fromOffset(textW + L.SLOT_TEXT_GAP, (L.BUTTON_H - L.SLOT) // 2)
		u.slotRow.Visible = true
	elseif room >= rowW then
		local lineH = 28
		local top = (L.BUTTON_H - lineH - 4 - L.SLOT) // 2
		u.freeText.Position = UDim2.fromOffset(0, top)
		u.freeText.Size = UDim2.fromOffset(room, lineH)
		u.slotRow.Position = UDim2.fromOffset(0, top + lineH + 4)
		u.slotRow.Visible = true
	else
		u.freeText.Position = UDim2.fromOffset(0, 0)
		u.freeText.Size = UDim2.new(0, math.max(0, room), 1, 0)
		u.slotRow.Visible = false
	end
end

local function renderCards()
	local u = ui
	if not u then
		return
	end
	local owners = plotOwners()
	local free = 0
	for i, card in u.cards do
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
		card.bar.BackgroundColor3 = if isFree then C.White else C.Carbon
		card.barText.TextColor3 = if isFree then C.Ink else C.Text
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
		cardMarks(card)
		local slot = u.slots[i]
		if slot then
			slot.BackgroundColor3 = if isFree then Color3.fromHex(card.team.primary) else C.Disabled
		end
	end
	u.freeText.Text = if free == 0 then "NO PADDOCK FREE" else ("%d OF %d FREE"):format(free, #u.cards)
	local quickOn = free > 0 and busy == nil
	Kit.setButtonEnabled(u.quick, quickOn)
	u.quick.Text = if busy == "" then "PICKING..." else "QUICK PICK"
	placeMarks(u.quick, u.quickMarks, u.quick.Size.X.Offset, quickOn)
	layoutFooter(u)
end

local function renderDone()
	local u = ui
	if not u then
		return
	end
	local team = ownedTeam()
	if page == "Done" then
		u.doneWin.header.BackgroundColor3 = if team then vividOf(team) else Kit.accent
		u.doneWin.title.Text = if team then ("TEAM %s IS YOURS!"):format(string.upper(team.name)) else "YOUR PADDOCK IS READY!"
	end
	u.home:SetAttribute("BaseColor", P.HOME)
	Kit.setButtonEnabled(u.home, not homeBusy)
	u.home.Text = if homeBusy then "TELEPORTING..." else "TELEPORT TO MY PADDOCK"
	placeMarks(u.home, u.homeMarks, u.home.Size.X.Offset, not homeBusy)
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

-- the pit header, its kerb and outlines (Kit.windowBodyTop), and the body padding
local CHROME_H = Kit.windowBodyTop(L.HEADER) + 2 * L.PAD

local function claimMetrics(w: number): ClaimMetrics
	local innerW = w - 2 * L.PAD
	-- the scroller reaches CARD_INSET past the text column each side; its bar is always inset
	local canvasW = innerW + 2 * L.CARD_INSET - L.SCROLL_BAR
	local explainW = canvasW - 2 * L.CARD_INSET
	local explainH = textHeight(EXPLAIN, L.TEXT, explainW)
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
		height = CHROME_H + contentH + L.GAP + L.BUTTON_H,
	}
end

type DoneMetrics = { innerW: number, bodyH: number, side: boolean, height: number }

local function doneMetrics(w: number): DoneMetrics
	local innerW = w - 2 * L.PAD
	local bodyH = textHeight(DONE_BODY, 18, innerW)
	local side = innerW >= L.HOME_MIN_W + L.GAP + L.STAY_W
	local buttons = if side then L.BUTTON_H else 2 * L.BUTTON_H + 10
	return { innerW = innerW, bodyH = bodyH, side = side, height = CHROME_H + 4 + bodyH + 18 + buttons }
end

-- Positions are inside the window body (Kit.window pads it by L.PAD).
local function layoutClaim(u: Ui, w: number, h: number)
	local m = claimMetrics(w)
	local innerH = h - CHROME_H
	local bottom = innerH - L.BUTTON_H - L.GAP
	u.scroller.Position = UDim2.fromOffset(-L.CARD_INSET, 0)
	u.scroller.Size = UDim2.fromOffset(m.innerW + 2 * L.CARD_INSET, math.max(2 * L.CARD_INSET, bottom))
	u.scroller.CanvasSize = UDim2.fromOffset(0, m.contentH)
	u.explain.Position = UDim2.fromOffset(L.CARD_INSET, 0)
	u.explain.Size = UDim2.fromOffset(m.explainW, m.explainH)
	u.gridFrame.Position = UDim2.fromOffset(0, m.explainH + L.EXPLAIN_GAP)
	u.gridFrame.Size = UDim2.fromOffset(m.explainW + 2 * L.CARD_INSET, m.gridH)
	u.grid.CellSize = UDim2.fromOffset(m.cellW, L.CARD_H)
	u.grid.FillDirectionMaxCells = m.cols
	-- the livery shows only where every name and motto stays whole beside it
	cellWidth = m.cellW
	local beside = L.CARD_PAD + L.LIVERY_RIGHT + L.LIVERY_W + L.LIVERY_GAP
	local liveryOn = m.cellW - beside >= cardTextNeed()
	local textInset = if liveryOn then beside else 2 * L.CARD_PAD
	for _, card in u.cards do
		card.livery.Visible = liveryOn
		card.name.Size = UDim2.new(1, -textInset, 0, 34)
		card.motto.Size = UDim2.new(1, -textInset, 0, 20)
		cardMarks(card)
	end
	local quickW = math.min(L.QUICK_W, math.floor(m.innerW * 0.55))
	u.footer.Position = UDim2.fromOffset(0, innerH - L.BUTTON_H)
	u.footer.Size = UDim2.fromOffset(m.innerW, L.BUTTON_H)
	u.quick.Size = UDim2.fromOffset(quickW, L.BUTTON_H)
	footerRoom = m.innerW - quickW - L.GAP
	layoutFooter(u)
	placeMarks(u.quick, u.quickMarks, quickW, u.quick.Active)
end

local function layoutDone(u: Ui, w: number)
	local m = doneMetrics(w)
	local y = 4
	u.doneBody.Position = UDim2.fromOffset(0, y)
	u.doneBody.Size = UDim2.fromOffset(m.innerW, m.bodyH)
	y += m.bodyH + 18
	if m.side then
		u.home.Position = UDim2.fromOffset(0, y)
		u.home.Size = UDim2.fromOffset(m.innerW - L.STAY_W - L.GAP, L.BUTTON_H)
		u.stay.Position = UDim2.fromOffset(m.innerW - L.STAY_W, y)
		u.stay.Size = UDim2.fromOffset(L.STAY_W, L.BUTTON_H)
	else
		u.home.Position = UDim2.fromOffset(0, y)
		u.home.Size = UDim2.fromOffset(m.innerW, L.BUTTON_H)
		u.stay.Position = UDim2.fromOffset(0, y + L.BUTTON_H + 10)
		u.stay.Size = UDim2.fromOffset(m.innerW, L.BUTTON_H)
	end
	placeMarks(u.home, u.homeMarks, u.home.Size.X.Offset, not homeBusy)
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
	-- TopBar's side menu (cash and the big buttons down the left edge)
	local topGui = pg and pg:FindFirstChild("TopBar")
	local side = topGui and topGui:FindFirstChild("Side")
	if side and side:IsA("GuiObject") and side.Visible and side.AbsoluteSize.X > 2 and side.AbsolutePosition.X + side.AbsoluteSize.X > 0 then
		table.insert(out, boxOf(side, origin))
	end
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
	-- a scale this close to 1 draws at exactly 1, so the card's text lands on whole pixels
	if s ~= 1 and math.abs(s - 1) < L.SNAP_ONE then
		local dw1 = math.floor(math.min(maxW, w))
		local need1 = if isDone then doneMetrics(dw1).height else L.CLAIM_MIN_H
		if need1 <= h then
			s = 1
			dw = dw1
		end
	end
	local natural = if isDone then doneMetrics(dw).height else claimMetrics(dw).height
	-- even sizes, so the centred body inside sits on a whole pixel too
	local fw = dw - dw % 2
	local fh = math.floor(math.min(natural, h / s))
	fh -= fh % 2
	return {
		scale = s,
		x = math.floor((box.l + box.r) / 2 - fw * s / 2),
		y = math.floor((box.t + box.b) / 2 - fh * s / 2),
		w = fw,
		h = fh,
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
	-- one window a page; the claim window keeps its yellow plate and CHOOSE YOUR TEAM
	u.claimWin.root.Visible = p == "Claim"
	u.doneWin.root.Visible = p == "Done"
	if p == "Done" then
		renderDone()
	end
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
			faceForward()
		else
			notify(msg or "Couldn't teleport you. Try again.", "Bad")
		end
	end)
end

-- After a teleport home, swing the camera in behind the character so the first thing on screen is
-- the way the spawn faces (along the Dirt Track's main straight), not wherever the camera pointed.
function faceForward()
	task.delay(0.15, function()
		local char = player.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local cam = workspace.CurrentCamera
		if not root or not root:IsA("BasePart") or not cam or cam.CameraType ~= Enum.CameraType.Custom then
			return
		end
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.1 then
			return
		end
		flat = flat.Unit
		local at = root.Position + Vector3.new(0, 1.5, 0)
		cam.CFrame = CFrame.lookAt(at - flat * L.FACE_BACK + Vector3.new(0, L.FACE_UP, 0), at + flat * 6)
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
	player:GetAttributeChangedSignal("RaceFinished"):Connect(update)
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
