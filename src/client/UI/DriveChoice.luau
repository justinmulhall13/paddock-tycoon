--!strict
-- The drive chooser (owner, 2026-12-02: "when you click e on a car it should prompt take to track
-- of take outside for a drive"). E, the gamepad's prompt button, a tap or a click on one of your
-- own garage displays (Services/Garage) makes the server send GarageOffer; this opens a small
-- Kit.window in the middle of the screen, titled with the vehicle's name (the pit header and kerb
-- in the team colour, the red X), with two big buttons:
--   1  TAKE TO TRACK  (green, a chequered flag): you start on your track's start line
--   2  DRIVE OUTSIDE  (orange, ">>>"; RIDE OUTSIDE on a bike): you get in on the paddock road
--      facing the gate and drive out onto the island
-- The pick goes back on GarageDrive and the server checks it again. No Robux anything here.
--
-- Input: mouse and touch press a button. Keyboard: 1 or 2, or the arrow keys then Return (the
-- picked button wears a yellow outline and a key cap shows its number while the keyboard is in
-- use). Gamepad: the first button is selected, the D-pad moves, A picks, B closes.
--
-- It closes on a pick, the X, Escape (or the Roblox menu opening), gamepad B, walking out of the
-- reach the server sent (the prompt's, or as far as the click came from), the display going (taken out, moved, streamed away), the character dying or
-- respawning, getting into any vehicle (a race grid included), entering a race, and another panel
-- opening. While open it holds the shared LocalPlayer attribute OpenPanel ("DriveChoice"), so an
-- open panel closes for it and the how-to-play cards wait. DisplayOrder 7: Notify's toasts (8)
-- (a refusal such as "Needs a bigger track") draw over it. Nothing runs while it is closed.
--
-- API: DriveChoice.init()
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local InputDevice = require(script.Parent.Parent.Controllers.InputDevice)

local DriveChoice = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_NAME = "DriveChoice" -- shared LocalPlayer attribute "OpenPanel": one panel open at a time
local KEYS_ACTION = "DriveChoiceKeys"
local DISPLAY_ORDER = 7 -- over TopBar (6), under Notify (8)

-- design px; one UIScale fits the card to the screen
local L = {
	CARD_W = 380,
	HEADER = 48,
	PLATE_W = 222, -- the title plate's rake: plate + 76 + 74 + 8 <= CARD_W (room for the X's end-cap)
	TITLE_TEXT = 24,
	PAD = 14, -- Kit.window's body padding
	GAP = 12,
	BUTTON_H = 84,
	BUTTON_TEXT = 22,
	CAP = 24, -- the key cap on a button (keyboard only)
	CAP_TEXT = 16,
	CAP_INSET = 7,
	MARGIN = 12,
	Y = 0.58, -- the card's centre, as a share of the screen height (the car stays in view above it)
	SLACK = 1.5, -- studs past the prompt's reach before walking away closes it
	POLL = 0.1, -- seconds between reach checks
}

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local POP_FROM = 0.86

type Offer = { name: string, ride: boolean, reach: number }
type Pick = "Track" | "Outside"

type Ui = {
	gui: ScreenGui,
	holder: Frame, -- centred on the screen; FitScale sizes it
	fit: UIScale,
	pop: UIScale, -- on the card inside the holder: the pop in and out
	win: Kit.Window,
	buttons: { TextButton },
	caps: { Frame },
	picks: { Pick },
}

local ui: Ui? = nil
local display: Model? = nil -- the display the open card is for
local reach = 10
local focus = 1
local token = 0 -- bumped on every open and close: a late callback from an old card does nothing
local conns: { RBXScriptConnection } = {}

local function cardH(u: Ui): number
	return u.win.bodyTop + L.PAD * 2 + L.BUTTON_H
end

local function fitCard(u: Ui)
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return
	end
	local cam = workspace.CurrentCamera
	local s = Kit.hudScale(if cam then cam.ViewportSize else size)
	s = math.min(s, (size.X - L.MARGIN * 2) / L.CARD_W, (size.Y - L.MARGIN * 2) / cardH(u))
	u.fit.Scale = Kit.safeScale(s, L.CAP_TEXT)
end

------------------------------------------------------------------------------------------------
-- Open and close

local function unbindKeys()
	ContextActionService:UnbindAction(KEYS_ACTION)
end

local function close()
	local u = ui
	if not u or not display then
		return
	end
	token += 1
	display = nil
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	unbindKeys()
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(u.gui) then
		GuiService.SelectedObject = nil
	end
	if player:GetAttribute("OpenPanel") == PANEL_NAME then
		player:SetAttribute("OpenPanel", nil)
	end
	local mine = token
	local t = TweenService:Create(u.pop, POP_OUT, { Scale = POP_FROM })
	t.Completed:Once(function()
		if token == mine then
			u.holder.Visible = false
		end
	end)
	t:Play()
end

local function choose(i: number)
	local u = ui
	local model = display
	if not u or not model then
		return
	end
	local pick = u.picks[i]
	if not pick then
		return
	end
	Net.event("GarageDrive"):FireServer(model, pick)
	close()
end

-- The keyboard's picked button: a yellow outline, and the number caps, while the keyboard is in use.
local function showFocus()
	local u = ui
	if not u then
		return
	end
	local keys = InputDevice.last() == "keyboard"
	for i, b in u.buttons do
		local edge = b:FindFirstChild("Edge")
		if edge and edge:IsA("UIStroke") then
			local on = keys and i == focus
			edge.Color = if on then C.Yellow else C.Outline
			edge.Thickness = if on then 4 else 3
		end
		u.caps[i].Visible = keys
	end
end

local function onKey(_: string, state: Enum.UserInputState, input: InputObject): Enum.ContextActionResult
	if UserInputService:GetFocusedTextBox() ~= nil then
		return Enum.ContextActionResult.Pass -- typing in the chat
	end
	if state ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Sink
	end
	local k = input.KeyCode
	if k == Enum.KeyCode.One or k == Enum.KeyCode.KeypadOne then
		Kit.playClick()
		choose(1)
	elseif k == Enum.KeyCode.Two or k == Enum.KeyCode.KeypadTwo then
		Kit.playClick()
		choose(2)
	elseif k == Enum.KeyCode.Left or k == Enum.KeyCode.Up then
		focus = 1
		showFocus()
	elseif k == Enum.KeyCode.Right or k == Enum.KeyCode.Down then
		focus = 2
		showFocus()
	elseif k == Enum.KeyCode.Return or k == Enum.KeyCode.KeypadEnter then
		Kit.playClick()
		choose(focus)
	elseif k == Enum.KeyCode.ButtonB then
		close()
	end
	return Enum.ContextActionResult.Sink
end

local function bindKeys()
	ContextActionService:BindActionAtPriority(
		KEYS_ACTION,
		onKey,
		false,
		Enum.ContextActionPriority.High.Value + 250, -- above DriveInput and the how-to-play cards
		Enum.KeyCode.One,
		Enum.KeyCode.Two,
		Enum.KeyCode.KeypadOne,
		Enum.KeyCode.KeypadTwo,
		Enum.KeyCode.Left,
		Enum.KeyCode.Right,
		Enum.KeyCode.Up,
		Enum.KeyCode.Down,
		Enum.KeyCode.Return,
		Enum.KeyCode.KeypadEnter,
		Enum.KeyCode.ButtonB
	)
end

-- Where the display's prompt hangs: its box's PromptAnchor (Services/Garage), else the model.
local function promptPoint(model: Model): Vector3?
	local box = model.PrimaryPart or model:FindFirstChild("Hitbox")
	local anchor = box and box:FindFirstChild("PromptAnchor")
	if anchor and anchor:IsA("Attachment") then
		return anchor.WorldPosition
	end
	if model.Parent then
		return model:GetPivot().Position
	end
	return nil
end

-- Within r (and a little) of the display's prompt, and the display still there?
local function inReach(model: Model, r: number): boolean
	if not model:IsDescendantOf(workspace) then
		return false
	end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local at = promptPoint(model)
	if not root or not root:IsA("BasePart") or not at then
		return false
	end
	return (root.Position - at).Magnitude <= r + L.SLACK
end

local function watch(model: Model)
	local mine = token
	local function closeIfMine()
		if token == mine then
			close()
		end
	end
	table.insert(conns, model.AncestryChanged:Connect(function()
		if not model:IsDescendantOf(workspace) then
			closeIfMine()
		end
	end))
	table.insert(conns, player:GetAttributeChangedSignal("Vehicle"):Connect(function()
		if player:GetAttribute("Vehicle") ~= nil then
			closeIfMine() -- got in (a race grid too)
		end
	end))
	table.insert(conns, player:GetAttributeChangedSignal("RaceVehicle"):Connect(function()
		if player:GetAttribute("RaceVehicle") ~= nil then
			closeIfMine() -- entered a race
		end
	end))
	table.insert(conns, player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		if player:GetAttribute("OpenPanel") ~= PANEL_NAME then
			closeIfMine() -- another panel opened
		end
	end))
	table.insert(conns, player.CharacterRemoving:Connect(closeIfMine))
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		table.insert(conns, hum.Died:Connect(closeIfMine))
	end
	table.insert(conns, GuiService.MenuOpened:Connect(closeIfMine))
	table.insert(conns, UserInputService.InputBegan:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.Escape then
			closeIfMine()
		end
	end))
	table.insert(conns, UserInputService.LastInputTypeChanged:Connect(function(kind: Enum.UserInputType)
		showFocus()
		-- picked up a gamepad while the card is up: select a button so A works straight away
		local u = ui
		local sel = GuiService.SelectedObject
		if u and InputDevice.kind(kind.Name) == "gamepad" and not (sel and sel:IsDescendantOf(u.gui)) then
			GuiService.SelectedObject = u.buttons[focus]
		end
	end))
	local waited = 0
	table.insert(conns, RunService.Heartbeat:Connect(function(dt: number)
		waited += dt
		if waited < L.POLL then
			return
		end
		waited = 0
		if not inReach(model, reach) then
			closeIfMine()
		end
	end))
end

local function open(model: Model, offer: Offer)
	local u = ui
	if not u then
		return
	end
	if display == model then
		-- E again (or a click) while it is open: it stays, with the reach the server now counts
		-- (the reach check closes it if that is shorter than where the player stands)
		reach = offer.reach
		return
	end
	if player:GetAttribute("Vehicle") ~= nil or not inReach(model, offer.reach) then
		return
	end
	if display then
		close()
	end
	token += 1
	display = model
	reach = offer.reach
	focus = 1
	u.win.header.BackgroundColor3 = Kit.accent
	u.win.title.Text = string.upper(offer.name)
	u.buttons[2].Text = if offer.ride then "RIDE\nOUTSIDE" else "DRIVE\nOUTSIDE"
	player:SetAttribute("OpenPanel", PANEL_NAME) -- the open panel closes itself
	fitCard(u)
	u.pop.Scale = POP_FROM
	u.holder.Visible = true
	TweenService:Create(u.pop, POP_IN, { Scale = 1 }):Play()
	showFocus()
	bindKeys()
	watch(model)
	if InputDevice.last() == "gamepad" or (InputDevice.last() == nil and UserInputService.GamepadEnabled) then
		GuiService.SelectedObject = u.buttons[1]
	end
end

------------------------------------------------------------------------------------------------
-- Build

local function keyCap(parent: TextButton, text: string): Frame
	local cap = Kit.frame({
		Name = "KeyCap",
		Size = UDim2.fromOffset(L.CAP, L.CAP),
		Position = UDim2.fromOffset(L.CAP_INSET, L.CAP_INSET),
		Color = C.White,
		Radius = 6,
		ZIndex = parent.ZIndex + 2,
		Parent = parent,
	})
	Kit.stroke(cap, C.Outline, 2, 0)
	Kit.text({
		Name = "Key",
		Text = text,
		Font = Kit.Fonts.Title,
		TextSize = L.CAP_TEXT,
		Color = C.Ink,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = parent.ZIndex + 3,
		Parent = cap,
	})
	cap.Visible = false
	return cap
end

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "DriveChoice"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = DISPLAY_ORDER

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, L.Y)
	holder.Size = UDim2.fromOffset(L.CARD_W, 200)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local fit = Instance.new("UIScale")
	fit.Name = "FitScale"
	fit.Parent = holder
	local card = Instance.new("Frame")
	card.Name = "Pop"
	card.BackgroundTransparency = 1
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromScale(1, 1)
	card.ZIndex = 2
	card.Parent = holder
	local pop = Instance.new("UIScale")
	pop.Name = "PopScale"
	pop.Parent = card

	local win = Kit.window({
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		Accent = Kit.accent,
		Title = "GARAGE",
		HeaderHeight = L.HEADER,
		PlateW = L.PLATE_W,
		ZIndex = 2,
		OnClose = function()
			close()
		end,
		Parent = card,
	})
	win.root.Active = true -- a click on the card never reaches the world behind it
	Kit.fitText(win.title, L.TITLE_TEXT) -- GRAND PRIX MOTORBIKE takes a smaller size on the fixed plate

	local bw = (L.CARD_W - L.PAD * 2 - L.GAP) / 2
	local buttons: { TextButton } = {}
	local caps: { Frame } = {}
	local specs = {
		{ name = "TakeToTrack", text = "TAKE TO\nTRACK", color = C.Green },
		{ name = "DriveOutside", text = "DRIVE\nOUTSIDE", color = C.Orange },
	}
	for i, spec in specs do
		local b = Kit.button({
			Name = spec.name,
			Text = spec.text,
			TextSize = L.BUTTON_TEXT,
			Color = spec.color,
			Size = UDim2.fromOffset(bw, L.BUTTON_H),
			Position = UDim2.fromOffset((i - 1) * (bw + L.GAP), 0),
			ZIndex = 4,
			OnClick = function()
				choose(i)
			end,
			Parent = win.body,
		})
		b.LineHeight = 0.95
		if i == 1 then
			Kit.chequer(b, 4, 3, 5, { Name = "Flag", Position = UDim2.new(1, -(20 + L.CAP_INSET), 0, L.CAP_INSET + 2), ZIndex = b.ZIndex + 2 })
		else
			local marks = Kit.chevrons(b, 0, L.CAP_INSET, 3, C.White, 10)
			marks.Position = UDim2.new(1, -(marks.Size.X.Offset + L.CAP_INSET), 0, L.CAP_INSET)
		end
		table.insert(caps, keyCap(b, tostring(i)))
		table.insert(buttons, b)
	end
	buttons[1].NextSelectionRight = buttons[2]
	buttons[2].NextSelectionLeft = buttons[1]

	local u: Ui = {
		gui = gui,
		holder = holder,
		fit = fit,
		pop = pop,
		win = win,
		buttons = buttons,
		caps = caps,
		picks = { "Track", "Outside" },
	}
	holder.Size = UDim2.fromOffset(L.CARD_W, cardH(u))
	Kit.crisp(holder)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		fitCard(u)
	end)
	gui.Parent = player:WaitForChild("PlayerGui")
	return u
end

------------------------------------------------------------------------------------------------

-- The offer as sent (Services/Garage), or nil when it is not one.
local function readOffer(model: any, offer: any): (Model?, Offer?)
	if typeof(model) ~= "Instance" or not (model :: Instance):IsA("Model") or type(offer) ~= "table" then
		return nil, nil
	end
	local name, ride, r = offer.name, offer.ride, offer.reach
	if type(name) ~= "string" or type(r) ~= "number" then
		return nil, nil
	end
	return model :: Model, { name = name, ride = ride == true, reach = r }
end

function DriveChoice.init()
	ui = build()
	Net.event("GarageOffer").OnClientEvent:Connect(function(model: any, offer: any)
		local m, o = readOffer(model, offer)
		if m and o then
			open(m, o)
		end
	end)
end

return DriveChoice
