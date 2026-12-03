--!strict
-- The how-to-play cards: a few short cards the first time a player joins, right after they claim a
-- team colour. The words, the show/wait rule and the card placement are in UI/TutorialSteps.
--
--   * Shown once per save (PlayerData tutorialSeen; old saves see it once too). Finishing or
--     skipping fires TutorialDone and the server saves it. An admin reset turns the flag back to
--     false and the cards play again; the admin panel's SHOW TUTORIAL (and /tutorial) replays
--     them on this client without touching the save.
--   * It waits for a quiet moment: a paddock claimed, the claim screen and its TEAM ... IS YOURS
--     confirmation closed, no panel holding OpenPanel, not driving, not in a race under way, no
--     results card or celebration. A card that has to make way (the HQ tablet opened, a drive, a
--     race) hides and comes back on the same step.
--   * One small Kit.window (the pit header: the title on a raked plate in the team colour, speed
--     slashes, a carbon end-cap holding the red X, which is SKIP; the kerb under it; the plate is
--     the same width on every step) beside what it talks about, NEXT with white ">>>",
--     with a soft yellow ring round the real HUD element (the cash panel, PADDOCK, NEXT RACE, HQ
--     and SHOP). A ring whose target is hidden (the side menu slides out in a race, NEXT RACE
--     hides while a race runs) is left out; the words still say where to look.
--   * Never in the way of play: no world dim, no GuiService selection (the stick keeps walking),
--     clear of the touch thumbstick and jump, DisplayOrder 7 under Notify and every panel.
--     NEXT and SKIP by mouse and touch; Return or gamepad Y is NEXT, gamepad B is SKIP, bound only
--     while a card is up. While a ProximityPrompt on the same key is on screen (the bike's Ride and
--     the garage's Take to track are gamepad Y) the key is left to the prompt and its picture leaves
--     the card's button.
--   * The LocalPlayer attribute TutorialOpen is true while the cards are due or showing (it does
--     not take OpenPanel). Offers holds the Starter Pack popup and the cash card back while it
--     is set; any future popup that opens by itself should too.
--
--   Tutorial.init()
--   Tutorial.replay()          show the cards again from the first step (admin)
--   Tutorial.isOpen(): boolean a card is on screen
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local TopBar = require(script.Parent.TopBar)
local Lobby = require(script.Parent.Lobby)
local TutorialSteps = require(script.Parent.TutorialSteps)
local State = require(script.Parent.Parent.State)
local InputDevice = require(script.Parent.Parent.Controllers.InputDevice)

-- Soft dependency (as in Lobby): the cards still work on foot if the drive stack fails.
local driveOk, driveModule = pcall(require, script.Parent.Parent.Controllers.DriveController)
local DriveController: any = if driveOk then driveModule else nil

local Tutorial = {}

type Step = TutorialSteps.Step
type Target = TutorialSteps.Target
type Box = TutorialSteps.Box

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_ATTR = "TutorialOpen" -- LocalPlayer attribute: the cards are due or showing
local NEXT_ACTION = "TutorialNext"
local SKIP_ACTION = "TutorialSkip"
local DISPLAY_ORDER = 7 -- over TopBar (6), under Notify (8): toasts and every panel draw on top

-- Layout in design px (one UIScale fits the card to the screen). Kept in a table: a Luau function
-- has 200 registers.
local L = {
	TICK = 0.25, -- the gate is read this often
	SETTLE = 1.5, -- seconds of quiet before a card shows (the teleport home and the camera settle)
	PLACE_EVERY = 0.2, -- seconds between re-placing a shown card (targets slide, toasts come and go)
	CARD_W = 400,
	HEADER = 48, -- Kit.window header (24 px title; pit header and kerb: Kit.windowBodyTop)
	PLATE_W = 238, -- the title plate's rake: one width for every step, and room for the X's
	-- carbon end-cap (Kit: plate + 76 + 74 + 8 <= CARD_W). Long titles fit their size to it.
	TITLE_TEXT = 24,
	PAD = 14, -- Kit.window's body padding
	GAP = 12,
	TEXT = 16, -- body copy and the step counter: never under 14 px at MIN_SCALE
	BUTTON_TEXT = 20,
	BUTTON_H = 44,
	NEXT_W = 150,
	SKIP_W = 104,
	BUTTON_GAP = 8,
	GLYPH = 26, -- gamepad button picture
	GLYPH_ROOM = 32, -- the button text moves over this far when the picture shows
	MARK_RIGHT = 10, -- NEXT's ">>>" (Kit.chevrons): px from its right edge ...
	MARK_ROOM = 8, -- ... and kept clear of the centred text
	MARGIN = 12,
	MIN_SCALE = 0.88, -- 16 px text never renders under 14 px (Kit.safeScale)
	TOUCH_SCALE = 0.88, -- phones: a smaller card
	PHONE_H = 600, -- a touch screen shorter than this (gui px) is a phone
	TOUCH_RESERVE = 0.4, -- share of the screen height kept clear for the thumbstick and jump
	RING_PAD = 6,
	RING_STROKE = 3,
	RING_RADIUS = 12,
	RINGS = 2, -- at most two targets on one card (HQ and SHOP)
}

local POP_IN = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local RING_PULSE = TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)

-- An entrant's screen belongs to the race from the grid to the end of the results (as Lobby).
local RACE_LOCKED: { [string]: boolean } = {
	[Races.States.Grid] = true,
	[Races.States.Lights] = true,
	[Races.States.Racing] = true,
	[Races.States.Finishing] = true,
	[Races.States.Results] = true,
}

local STEPS: { Step } = TutorialSteps.steps(Races.INTERVAL)

------------------------------------------------------------------------------------------------
-- Types and state

type Ring = { frame: Frame, stroke: UIStroke, pulse: Tween? }

type Ui = {
	gui: ScreenGui,
	holder: Frame, -- top-left anchored on a whole pixel; FitScale sizes it to the screen
	fitScale: UIScale,
	popScale: UIScale,
	win: Kit.Window,
	body: TextLabel,
	footer: Frame,
	counter: TextLabel,
	nextButton: TextButton,
	skipButton: TextButton,
	nextGlyph: ImageLabel,
	skipGlyph: ImageLabel,
	rings: { Ring },
}

local ui: Ui? = nil
local started = false
local step = 1
local replaying = false -- the owner asked to see the cards again
local finishedHere = false -- finished or skipped this session (before the server's Patch lands)
local lastSeen: any = nil -- the last tutorialSeen State reported
local shown = false -- a card is on screen
local due = false -- PANEL_ATTR is set
local quietSince: number? = nil
local popToken = 0
local cardH = 0 -- design px of the card at the current step
local bodyTop = L.HEADER + 16 -- the window's body offset (Kit.windowBodyTop), read from it in build()
local lastPlace = 0
local placeKey = ""
local renderConn: RBXScriptConnection? = nil
local deviceConn: RBXScriptConnection? = nil
-- ProximityPrompts on screen now (PromptShown / PromptHidden). The bike's Ride and the garage's
-- Take to track use gamepad Y: while one is up, Y is theirs, not NEXT's.
local promptsUp: { [ProximityPrompt]: boolean } = {}

------------------------------------------------------------------------------------------------
-- Game state the gate reads (copies of Lobby's step-aside checks)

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

local function playerGui(): PlayerGui?
	return player:FindFirstChildOfClass("PlayerGui")
end

local function shownChild(root: Instance?, ...: string): GuiObject?
	local node = root
	for _, name in { ... } do
		node = node and node:FindFirstChild(name)
	end
	if node and node:IsA("GuiObject") and node.Visible then
		return node
	end
	return nil
end

-- RaceHud's results card outlasts RaceEntered by a few seconds
local function resultsUp(): boolean
	return shownChild(playerGui(), "RaceHud", "ResultsHolder", "Results") ~= nil
end

local function celebrating(): boolean
	return shownChild(playerGui(), "Celebrate", "Root", "Band") ~= nil
end

local function lobbyOpen(): boolean
	local ok, open = pcall(Lobby.isOpen)
	return ok and open == true
end

local function seenFlag(): boolean?
	if finishedHere then
		return true
	end
	local v = State.get("tutorialSeen")
	return if type(v) == "boolean" then v else nil
end

local function verdict(): TutorialSteps.Verdict
	local open = player:GetAttribute("OpenPanel")
	return TutorialSteps.gate({
		seen = seenFlag(),
		replay = replaying,
		plot = player:GetAttribute("PlotIndex") ~= nil,
		openPanel = if type(open) == "string" then open else nil,
		lobbyOpen = lobbyOpen(),
		driving = driving(),
		raceLocked = raceLocked(),
		resultsUp = resultsUp(),
		celebrating = celebrating(),
	})
end

------------------------------------------------------------------------------------------------
-- Targets and the boxes to keep clear of (screen px in this gui's frame, as Lobby measures)

local function boxOf(g: GuiObject, origin: Vector2): Box
	local p = g.AbsolutePosition - origin
	local s = g.AbsoluteSize
	return { l = p.X, t = p.Y, r = p.X + s.X, b = p.Y + s.Y }
end

-- A target worth a ring: shown, a real size, its middle on screen and not scrolled out of the
-- side menu.
local function usable(g: GuiObject?, origin: Vector2, size: Vector2): Box?
	if not g or not g.Visible or g.AbsoluteSize.X < 4 or g.AbsoluteSize.Y < 4 then
		return nil
	end
	local box = boxOf(g, origin)
	local cx, cy = (box.l + box.r) / 2, (box.t + box.b) / 2
	if cx < 0 or cy < 0 or cx > size.X or cy > size.Y then
		return nil
	end
	local parent = g.Parent
	if parent and parent:IsA("ScrollingFrame") then
		local view = boxOf(parent, origin)
		if cx < view.l or cx > view.r or cy < view.t or cy > view.b then
			return nil
		end
	end
	return box
end

local function targetObject(t: Target): GuiObject?
	if t == "cash" then
		local ok, g = pcall(TopBar.cashPanel)
		return if ok then g else nil
	elseif t == "nextRace" then
		local pg = playerGui()
		local hud = pg and pg:FindFirstChild("RaceHud")
		if not hud or not hud:IsA("ScreenGui") or not hud.Enabled then
			return nil
		end
		if not shownChild(hud, "ChipHolder") then
			return nil
		end
		return shownChild(hud, "ChipHolder", "NextRace")
	end
	local ok, g = pcall(TopBar.button, t)
	return if ok then g else nil
end

-- What the card keeps clear of: the side menu, RaceHud's top panels and next-race pill, and the
-- toasts on screen.
local function avoidBoxes(origin: Vector2): { Box }
	local out: { Box } = {}
	local pg = playerGui()
	local side = shownChild(pg and pg:FindFirstChild("TopBar"), "Side")
	if side and side.AbsoluteSize.X > 2 and side.AbsolutePosition.X + side.AbsoluteSize.X > 0 then
		table.insert(out, boxOf(side, origin))
	end
	local function children(holder: GuiObject?)
		if not holder then
			return
		end
		for _, c in holder:GetChildren() do
			if c:IsA("GuiObject") and c.Visible and c.AbsoluteSize.X > 2 and c.AbsoluteSize.Y > 2 then
				table.insert(out, boxOf(c, origin))
			end
		end
	end
	local hud = pg and pg:FindFirstChild("RaceHud")
	if hud and hud:IsA("ScreenGui") and hud.Enabled then
		children(shownChild(hud, "TopStack"))
		children(shownChild(hud, "ChipHolder"))
	end
	local notify = pg and pg:FindFirstChild("Notify")
	if notify and notify:IsA("ScreenGui") and notify.Enabled then
		children(shownChild(notify, "Stack"))
	end
	return out
end

------------------------------------------------------------------------------------------------
-- Build

local function textHeight(text: string, size: number, width: number): number
	-- body copy is BuilderSans Bold, measured with Gotham Bold (a touch wider: never short)
	local ok, v = pcall(function()
		return TextService:GetTextSize(text, size, Enum.Font.GothamBold, Vector2.new(math.max(20, width), 10000))
	end)
	if ok then
		return math.ceil(v.Y) + 4
	end
	local w = #text * size * 0.6
	return math.ceil(w / math.max(1, width)) * math.ceil(size * 1.25) + 4
end

local function glyph(parent: TextButton, name: string): ImageLabel
	local pic = Instance.new("ImageLabel")
	pic.Name = name
	pic.BackgroundTransparency = 1
	pic.AnchorPoint = Vector2.new(1, 0.5)
	-- inside the button's content box, which moves right by GLYPH_ROOM while the picture shows
	pic.Position = UDim2.new(0, -4, 0.5, 0)
	pic.Size = UDim2.fromOffset(L.GLYPH, L.GLYPH)
	pic.Visible = false
	pic.ZIndex = parent.ZIndex + 2
	pic.Parent = parent
	return pic
end

local function newRing(parent: Instance): Ring
	local f = Instance.new("Frame")
	f.Name = "Ring"
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Visible = false
	f.ZIndex = 1
	f.Parent = parent
	Kit.corner(f, L.RING_RADIUS)
	local stroke = Kit.stroke(f, C.Yellow, L.RING_STROKE, 0)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	return { frame = f, stroke = stroke, pulse = nil }
end

local onNext: () -> ()
local onSkip: () -> ()

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "Tutorial"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = DISPLAY_ORDER

	local rings: { Ring } = {}
	for _ = 1, L.RINGS do
		table.insert(rings, newRing(gui))
	end

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.Position = UDim2.fromOffset(0, 0)
	holder.Size = UDim2.fromOffset(L.CARD_W, 200)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Name = "FitScale"
	fitScale.Parent = holder

	local cardBody = Instance.new("Frame")
	cardBody.Name = "Body"
	cardBody.BackgroundTransparency = 1
	cardBody.AnchorPoint = Vector2.new(0.5, 0.5)
	cardBody.Position = UDim2.fromScale(0.5, 0.5)
	cardBody.Size = UDim2.fromScale(1, 1)
	cardBody.ZIndex = 2
	cardBody.Parent = holder
	local popScale = Instance.new("UIScale")
	popScale.Name = "PopScale"
	popScale.Parent = cardBody

	local win = Kit.window({
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		Accent = Kit.accent,
		Title = STEPS[1].title,
		HeaderHeight = L.HEADER,
		PlateW = L.PLATE_W,
		ZIndex = 2,
		OnClose = function()
			onSkip()
		end,
		Parent = cardBody,
	})
	win.root.Active = true -- a click on the card never reaches the world behind it
	bodyTop = win.bodyTop
	Kit.fitText(win.title, L.TITLE_TEXT) -- BUILD YOUR PADDOCK takes a smaller size on the fixed plate

	local body = Kit.text({
		Name = "Text",
		Text = STEPS[1].body,
		Font = Kit.Fonts.Body,
		TextSize = L.TEXT,
		Color = C.Text,
		Wrapped = true,
		YAlign = Enum.TextYAlignment.Top,
		ZIndex = 4,
		Parent = win.body,
	})

	local footer = Instance.new("Frame")
	footer.Name = "Footer"
	footer.BackgroundTransparency = 1
	footer.Size = UDim2.new(1, 0, 0, L.BUTTON_H)
	footer.ZIndex = 4
	footer.Parent = win.body

	local counter = Kit.text({
		Name = "Counter",
		Text = TutorialSteps.counter(1, #STEPS),
		Font = Kit.Fonts.Title, -- white and heavy, as every caption that stays (no light caps)
		TextSize = L.TEXT,
		Color = C.Text,
		Size = UDim2.new(1, -(L.NEXT_W + L.SKIP_W + L.BUTTON_GAP * 2), 1, 0),
		ZIndex = 4,
		Parent = footer,
	})
	counter.TextTruncate = Enum.TextTruncate.AtEnd

	local nextButton = Kit.button({
		Name = "Next",
		Text = TutorialSteps.NEXT,
		Color = C.Green,
		TextColor = C.Text,
		TextSize = L.BUTTON_TEXT,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(L.NEXT_W, L.BUTTON_H),
		ZIndex = 5,
		OnClick = function()
			onNext()
		end,
		Parent = footer,
	})
	local skipButton = Kit.button({
		Name = "Skip",
		Text = TutorialSteps.SKIP,
		Color = C.PanelLight,
		TextColor = C.Text,
		TextSize = L.BUTTON_TEXT,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -(L.NEXT_W + L.BUTTON_GAP), 0, 0),
		Size = UDim2.fromOffset(L.SKIP_W, L.BUTTON_H),
		ZIndex = 5,
		OnClick = function()
			onSkip()
		end,
		Parent = footer,
	})
	-- the stick and A stay on the character: the buttons never take the gamepad selection
	nextButton.Selectable = false
	skipButton.Selectable = false
	-- ">>>" go marks at NEXT's right end (refreshMarks shows them while the text fits beside them)
	local marks = Kit.chevrons(nextButton, 0, 0, 3, C.White, 10)
	marks.Name = "GoMarks"
	marks.Visible = false

	gui.Parent = player:WaitForChild("PlayerGui")
	return {
		gui = gui,
		holder = holder,
		fitScale = fitScale,
		popScale = popScale,
		win = win,
		body = body,
		footer = footer,
		counter = counter,
		nextButton = nextButton,
		skipButton = skipButton,
		nextGlyph = glyph(nextButton, "PadY"),
		skipGlyph = glyph(skipButton, "PadB"),
		rings = rings,
	}
end

------------------------------------------------------------------------------------------------
-- Layout

-- NEXT's ">>>" while its text, centred, still clears them (the gamepad picture takes room on the
-- left; LET'S GO is too long for them). The button's "Lip" padding moves the text over.
local function refreshMarks(u: Ui)
	local b = u.nextButton
	local found = b:FindFirstChild("GoMarks")
	local pad = b:FindFirstChild("Lip")
	if not found or not found:IsA("Frame") or not pad or not pad:IsA("UIPadding") then
		return
	end
	local marks = found :: Frame
	local lip = pad :: UIPadding
	local mw, mh = marks.Size.X.Offset, marks.Size.Y.Offset
	local room = mw + L.MARK_RIGHT + L.MARK_ROOM
	local ok, bounds = pcall(function()
		return TextService:GetTextSize(b.Text, b.TextSize, Enum.Font.FredokaOne, Vector2.new(10000, 10000))
	end)
	local textW = if ok then math.ceil(bounds.X) else L.NEXT_W
	local show = textW + L.MARK_ROOM <= L.NEXT_W - lip.PaddingLeft.Offset - room
	marks.Visible = show
	lip.PaddingRight = UDim.new(0, if show then room else 0)
	-- the lip padding moves children too: offset it back so the marks sit at the button's edge
	marks.Position = UDim2.new(1, (if show then room else 0) - mw - L.MARK_RIGHT, 0.5, -mh // 2)
end

-- The card's words and height for the current step (design px).
local function render(u: Ui)
	local s = STEPS[step]
	if not s then
		return
	end
	u.win.title.Text = s.title
	u.win.header.BackgroundColor3 = Kit.accent
	u.body.Text = s.body
	u.counter.Text = TutorialSteps.counter(step, #STEPS)
	u.nextButton.Text = if step >= #STEPS then TutorialSteps.DONE else TutorialSteps.NEXT
	refreshMarks(u)
	local inner = L.CARD_W - L.PAD * 2
	local textH = textHeight(s.body, L.TEXT, inner)
	u.body.Size = UDim2.new(1, 0, 0, textH)
	u.footer.Position = UDim2.fromOffset(0, textH + L.GAP)
	cardH = bodyTop + L.PAD + textH + L.GAP + L.BUTTON_H + L.PAD
	cardH += cardH % 2 -- even, so the centred pop body sits on a whole pixel
	u.holder.Size = UDim2.fromOffset(L.CARD_W, cardH)
	Kit.crisp(u.holder, true)
	placeKey = ""
end

-- The gamepad's own button picture (as DriveHud's key caps) beside a button while a controller
-- is in use; the button's text moves over to make room.
local function setGlyph(button: TextButton, pic: ImageLabel, code: Enum.KeyCode, pad: boolean)
	local image = ""
	if pad then
		local ok, got = pcall(function()
			return UserInputService:GetImageForKeyCode(code)
		end)
		image = if ok and type(got) == "string" then got else ""
	end
	pic.Image = image
	pic.Visible = image ~= ""
	local lip = button:FindFirstChild("Lip")
	if lip and lip:IsA("UIPadding") then
		lip.PaddingLeft = UDim.new(0, if pic.Visible then L.GLYPH_ROOM else 0)
	end
end

-- A ProximityPrompt on screen answers to this key (gamepad or keyboard): the card leaves the key
-- to it, so one press never gets on the bike and turns the card too.
local function promptUses(code: Enum.KeyCode): boolean
	for prompt in promptsUp do
		if prompt.Parent == nil then
			promptsUp[prompt] = nil -- destroyed while shown
		elseif prompt.Enabled and (prompt.GamepadKeyCode == code or prompt.KeyboardKeyCode == code) then
			return true
		end
	end
	return false
end

local function refreshGlyphs(u: Ui)
	local pad = InputDevice.last() == "gamepad"
	setGlyph(u.nextButton, u.nextGlyph, Enum.KeyCode.ButtonY, pad and not promptUses(Enum.KeyCode.ButtonY))
	setGlyph(u.skipButton, u.skipGlyph, Enum.KeyCode.ButtonB, pad and not promptUses(Enum.KeyCode.ButtonB))
	refreshMarks(u)
end

local function touchLayout(): boolean
	local last = InputDevice.last()
	return last == "touch" or (last == nil and UserInputService.TouchEnabled)
end

local function cardScale(size: Vector2, touch: boolean): number
	local cam = workspace.CurrentCamera
	local s = Kit.hudScale(if cam then cam.ViewportSize else size)
	if touch and size.Y < L.PHONE_H then
		s = L.TOUCH_SCALE
	end
	-- a narrow screen shrinks the card, never its text under 14 px
	s = math.min(s, (size.X - L.MARGIN * 2) / L.CARD_W)
	return Kit.safeScale(math.max(s, L.MIN_SCALE), L.TEXT)
end

-- The rings round every usable target of the step (every frame while a card is up: the side menu
-- slides in and out). Returns the targets' boxes.
local function trackRings(u: Ui, origin: Vector2, size: Vector2): { Box }
	local s = STEPS[step]
	local boxes: { Box } = {}
	if s then
		for _, t in s.targets do
			local box = usable(targetObject(t), origin, size)
			if box then
				table.insert(boxes, box)
			end
		end
	end
	for i, ring in u.rings do
		local box = boxes[i]
		if box then
			local x = math.floor(box.l - L.RING_PAD)
			local y = math.floor(box.t - L.RING_PAD)
			ring.frame.Position = UDim2.fromOffset(x, y)
			ring.frame.Size = UDim2.fromOffset(math.ceil(box.r + L.RING_PAD) - x, math.ceil(box.b + L.RING_PAD) - y)
			if not ring.frame.Visible then
				ring.frame.Visible = true
				ring.stroke.Transparency = 0
				local pulse = TweenService:Create(ring.stroke, RING_PULSE, { Transparency = 0.45 })
				ring.pulse = pulse
				pulse:Play()
			end
		elseif ring.frame.Visible then
			ring.frame.Visible = false
			local pulse = ring.pulse
			if pulse then
				pulse:Cancel()
				ring.pulse = nil
			end
		end
	end
	return boxes
end

-- Rings, then the card beside the step's first usable target (re-placed when the answer moves).
local function place(u: Ui, force: boolean, ringsOnly: boolean?)
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return
	end
	local origin = u.gui.AbsolutePosition
	local boxes = trackRings(u, origin, size)
	if ringsOnly then
		return
	end

	local touch = touchLayout()
	local scale = cardScale(size, touch)
	local w, h = math.ceil(L.CARD_W * scale), math.ceil(cardH * scale)
	local reserve = if touch then math.floor(size.Y * L.TOUCH_RESERVE) else 0
	-- the card points at the first target; the second ring (SHOP beside HQ) is kept clear too
	local avoid = avoidBoxes(origin)
	for i = 2, #boxes do
		table.insert(avoid, boxes[i])
	end
	local x, y = TutorialSteps.place(size.X, size.Y, w, h, boxes[1], avoid, reserve, L.MARGIN)
	local key = ("%d|%d|%.3f|%d|%d"):format(size.X, size.Y, scale, x, y)
	if key == placeKey and not force then
		return
	end
	placeKey = key
	u.fitScale.Scale = scale
	u.holder.Position = UDim2.fromOffset(x, y)
end

------------------------------------------------------------------------------------------------
-- Show / hide

local function setDue(on: boolean)
	if due == on then
		return
	end
	due = on
	player:SetAttribute(PANEL_ATTR, if on then true else nil)
end

local function bindKeys(on: boolean)
	if on then
		local priority = Enum.ContextActionPriority.High.Value + 200 -- above DriveInput, as the panels
		ContextActionService:BindActionAtPriority(NEXT_ACTION, function(_, inputState: Enum.UserInputState, input: InputObject)
			if input.KeyCode == Enum.KeyCode.Return and UserInputService:GetFocusedTextBox() ~= nil then
				return Enum.ContextActionResult.Pass -- typing in the chat
			end
			if promptUses(input.KeyCode) then
				return Enum.ContextActionResult.Pass -- the bike's Ride or Take to track: their press
			end
			if inputState == Enum.UserInputState.Begin then
				Kit.playClick()
				onNext()
			end
			return Enum.ContextActionResult.Sink
		end, false, priority, Enum.KeyCode.ButtonY, Enum.KeyCode.Return)
		ContextActionService:BindActionAtPriority(SKIP_ACTION, function(_, inputState: Enum.UserInputState, input: InputObject)
			if promptUses(input.KeyCode) then
				return Enum.ContextActionResult.Pass
			end
			if inputState == Enum.UserInputState.Begin then
				Kit.playClick()
				onSkip()
			end
			return Enum.ContextActionResult.Sink
		end, false, priority, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(NEXT_ACTION)
		ContextActionService:UnbindAction(SKIP_ACTION)
	end
end

local function hideRings(u: Ui)
	for _, ring in u.rings do
		ring.frame.Visible = false
		local pulse = ring.pulse
		if pulse then
			pulse:Cancel()
			ring.pulse = nil
		end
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
		render(u)
		refreshGlyphs(u)
		place(u, true)
		u.popScale.Scale = 0.86
		u.holder.Visible = true
		Kit.tween(u.popScale, POP_IN, { Scale = 1 })
		bindKeys(true)
		lastPlace = os.clock()
		renderConn = RunService.RenderStepped:Connect(function()
			local now = os.clock()
			local again = now - lastPlace >= L.PLACE_EVERY
			if again then
				lastPlace = now
			end
			place(u, false, not again)
		end)
		deviceConn = UserInputService.LastInputTypeChanged:Connect(function()
			refreshGlyphs(u)
			placeKey = "" -- a phone's reserve comes and goes with the touch controls
		end)
	else
		bindKeys(false)
		local conn = renderConn
		if conn then
			conn:Disconnect()
			renderConn = nil
		end
		local dconn = deviceConn
		if dconn then
			dconn:Disconnect()
			deviceConn = nil
		end
		hideRings(u)
		Kit.tween(u.popScale, POP_OUT, { Scale = 0.86 }).Completed:Once(function()
			if popToken == token then
				u.holder.Visible = false
				u.popScale.Scale = 1
			end
		end)
	end
end

local function finish()
	setShown(false)
	setDue(false)
	quietSince = nil
	replaying = false
	finishedHere = true
	step = 1
	task.spawn(function()
		-- (the remote is waited for on this thread: an older server without it never answers)
		local ok, err = pcall(function()
			Net.event("TutorialDone"):FireServer()
		end)
		if not ok then
			warn("[Tutorial] could not save the tutorial as seen: " .. tostring(err))
		end
	end)
end

onNext = function()
	local u = ui
	if not u or not shown then
		return
	end
	if step >= #STEPS then
		finish()
		return
	end
	step += 1
	render(u)
	place(u, true)
end

onSkip = function()
	if not shown then
		return
	end
	finish()
end

local function tick()
	local v = verdict()
	if v == "never" then
		quietSince = nil
		setShown(false)
		setDue(false)
		return
	end
	setDue(true) -- due: the Starter Pack popup and the cash card wait for the cards
	if v == "wait" then
		quietSince = nil
		setShown(false) -- the step is kept: it comes back where it was
		return
	end
	local now = os.clock()
	local since = quietSince
	if not since then
		quietSince = now
	elseif not shown and now - since >= L.SETTLE then
		setShown(true)
	end
end

-- An admin reset turns tutorialSeen back to false: the cards play again from the first step. (A
-- Sync that still says false before the Patch of a finish lands changes nothing: only true to
-- false re-arms.)
local function onSeen(value: any)
	if lastSeen == true and value == false then
		finishedHere = false
		step = 1
	end
	lastSeen = value
end

local function onPrompt(prompt: ProximityPrompt, up: boolean)
	promptsUp[prompt] = if up then true else nil
	local u = ui
	if u and shown then
		refreshGlyphs(u) -- the Y picture leaves NEXT while a Y prompt is up
	end
end

------------------------------------------------------------------------------------------------
-- API

function Tutorial.isOpen(): boolean
	return shown
end

function Tutorial.replay()
	replaying = true
	step = 1
	local u = ui
	if u and shown then
		render(u)
		place(u, true)
	end
end

function Tutorial.init()
	if started then
		return
	end
	started = true
	ui = build()
	State.watch("tutorialSeen", onSeen)
	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
		onPrompt(prompt, true)
	end)
	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		onPrompt(prompt, false)
	end)
	task.spawn(function()
		State.ready(60)
		while true do
			local ok, err = pcall(tick)
			if not ok then
				warn("[Tutorial] " .. tostring(err))
			end
			task.wait(L.TICK)
		end
	end)
end

return Tutorial
