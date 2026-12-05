--!strict
-- The FEEDBACK panel (owner, 2026-12-05: "a tab somewhere to report bugs or suggestions" before
-- the game goes public). A small free side-menu button (TopBar FEEDBACK, a speech bubble, after
-- FIND NEXT) opens a Kit.window in the middle of the screen:
--   * BUG and SUGGESTION: two toggle buttons, one picked at a time (red or green while picked);
--   * a multi-line box, at most 500 characters (longer text is cut as it is typed), with a live
--     "N / 500" counter beside SEND;
--   * SEND: checks the same rules as the server (Util/FeedbackRules: a kind, 10 to 500 characters)
--     and says what is missing, else calls SendFeedback with the kind, the text and the device in
--     use (Touch, Gamepad or Keyboard); the server's answer shows on the note line under it, which
--     otherwise reads "Thanks! The developer reads every report.". A sent report clears the box.
-- Input: mouse and touch tap. Gamepad: BUG is selected on open, the D-pad moves between the
-- toggles, the box and SEND (A on the box opens the on-screen keyboard, and SEND is selected when
-- it closes), B closes. Keyboard: click the box and type; Escape opens the Roblox menu, which
-- closes the panel.
-- It closes on the X, gamepad B, the Roblox menu opening, another panel opening (the shared
-- LocalPlayer attribute OpenPanel, "Feedback" while it is open) and a race screen coming up for
-- this player (UI/RaceCalm: the side menu is hidden for the race anyway). DisplayOrder 7: over the
-- side menu (6), under Notify's toasts (8).
--
-- API: Feedback.init(), Feedback.open(), Feedback.close(), Feedback.toggle()
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net.Net)
local Rules = require(Shared.Util.FeedbackRules)
local Kit = require(script.Parent.Kit)
local RaceCalm = require(script.Parent.RaceCalm)
local InputDevice = require(script.Parent.Parent.Controllers.InputDevice)

local Feedback = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local BUTTON_NAME = "FEEDBACK"
local PANEL_NAME = "Feedback" -- shared LocalPlayer attribute "OpenPanel": one panel open at a time
local CLOSE_ACTION = "PaddockFeedbackClose"
local DISPLAY_ORDER = 7
local NOTE = "Thanks! The developer reads every report."

-- design px; one UIScale fits the card to the screen
local L = {
	W = 460,
	HEADER = 48,
	PLATE_W = 200,
	PAD = 14, -- Kit.window's body padding
	GAP = 8,
	PROMPT_H = 22,
	TOGGLE_H = 44,
	BOX_H = 132,
	BOX_PAD = 10,
	ROW_H = 44,
	SEND_W = 150,
	NOTE_H = 40, -- two lines of 16 px for a longer answer from the server
	TEXT = 18,
	SMALL = 16, -- the smallest text: the counter and the note
	MARGIN = 12,
}
local BODY_H = L.PROMPT_H + L.GAP + L.TOGGLE_H + L.GAP + L.BOX_H + L.GAP + L.ROW_H + L.GAP + L.NOTE_H

local POP_IN = TweenInfo.new(0.3, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local POP_FROM = 0.86

type Kind = "Bug" | "Suggestion"

type Ui = {
	gui: ScreenGui,
	holder: Frame,
	fit: UIScale,
	pop: UIScale,
	win: Kit.Window,
	toggles: { [Kind]: TextButton },
	well: ScrollingFrame,
	box: TextBox,
	counter: TextLabel,
	send: TextButton,
	note: TextLabel,
}

local TOGGLE_COLOR: { [Kind]: Color3 } = { Bug = C.Red, Suggestion = C.Green }

local ui: Ui? = nil
local isOpen = false
local kind: Kind? = nil
local sending = false
local token = 0
local conns: { RBXScriptConnection } = {}

------------------------------------------------------------------------------------------------
-- Helpers

local function topBar(): any
	local ok, api = pcall(require, script.Parent.TopBar)
	return if ok and type(api) == "table" then api else nil
end

local function setActive(on: boolean)
	local tb = topBar()
	if tb and type(tb.setActive) == "function" then
		pcall(tb.setActive, BUTTON_NAME, on)
	end
end

-- The device hint the server stores: the one last used, else what the device has.
local function platform(): string
	local d = InputDevice.last()
	if d == "touch" then
		return "Touch"
	elseif d == "gamepad" then
		return "Gamepad"
	elseif d == "keyboard" then
		return "Keyboard"
	end
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return "Touch"
	end
	return if UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled then "Gamepad" else "Keyboard"
end

local function usingGamepad(): boolean
	local d = InputDevice.last()
	return d == "gamepad" or (d == nil and UserInputService.GamepadEnabled)
end

local function setNote(text: string, color: Color3)
	local u = ui
	if u then
		u.note.Text = text
		u.note.TextColor3 = color
	end
end

local function refreshCounter()
	local u = ui
	if not u then
		return
	end
	local n = Rules.length(u.box.Text)
	u.counter.Text = ("%d / %d"):format(n, Rules.MAX_LEN)
	u.counter.TextColor3 = if n >= Rules.MAX_LEN then C.Yellow else C.SubText
end

local function setKind(k: Kind?)
	kind = k
	local u = ui
	if not u then
		return
	end
	for name, b in u.toggles do
		local fill = if name == k then TOGGLE_COLOR[name] else C.PanelDark
		b.BackgroundColor3 = fill
		b:SetAttribute("BaseColor", fill)
		local edge = b:FindFirstChild("Edge")
		if edge and edge:IsA("UIStroke") then
			edge.Color = if name == k then C.White else C.Outline
		end
	end
end

local function setSending(on: boolean)
	sending = on
	local u = ui
	if u then
		u.send.Text = if on then "SENDING" else "SEND"
		Kit.setButtonEnabled(u.send, not on)
	end
end

-- Cuts the box to MAX_LEN characters (a TextBox has no length limit of its own) and keeps the
-- caret in view while typing at the end.
local function onText()
	local u = ui
	if not u then
		return
	end
	local text = u.box.Text
	local n = utf8.len(text)
	if n and n > Rules.MAX_LEN then
		local cut = utf8.offset(text, Rules.MAX_LEN + 1)
		if cut then
			u.box.Text = string.sub(text, 1, cut - 1)
			return -- the change comes back here
		end
	end
	refreshCounter()
	if u.box.CursorPosition < 0 or u.box.CursorPosition > #text then
		task.defer(function()
			u.well.CanvasPosition = Vector2.new(0, 1e6) -- clamped to the bottom
		end)
	end
end

------------------------------------------------------------------------------------------------
-- Send

local function send()
	local u = ui
	if not u or sending then
		return
	end
	local ok, res = Rules.validate(kind, u.box.Text, platform())
	if not ok then
		setNote(res, C.Yellow)
		return
	end
	setSending(true)
	local mine = token
	local k = kind
	local text = u.box.Text
	task.spawn(function()
		local okCall, good, msg = pcall(function()
			return Net.func("SendFeedback"):InvokeServer(k, text, platform())
		end)
		setSending(false)
		if not okCall then
			setNote("The report could not be sent. Please try again.", C.Red)
			return
		end
		setNote(tostring(msg or ""), if good == true then C.Cash else C.Red)
		if good == true and token == mine and u.box.Text == text then
			u.box.Text = ""
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Open and close

local function bindClose(on: boolean)
	if on then
		-- above DriveInput (High + 100), which sinks B while seated
		ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_, state: Enum.UserInputState)
			if state == Enum.UserInputState.Begin then
				Feedback.close()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(CLOSE_ACTION)
	end
end

local function fitCard(u: Ui)
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return
	end
	local cam = workspace.CurrentCamera
	local h = u.holder.Size.Y.Offset
	local s = Kit.hudScale(if cam then cam.ViewportSize else size)
	s = math.min(s, (size.X - L.MARGIN * 2) / L.W, (size.Y - L.MARGIN * 2) / h)
	u.fit.Scale = Kit.safeScale(s, L.SMALL)
end

function Feedback.close()
	local u = ui
	if not u or not isOpen then
		return
	end
	isOpen = false
	token += 1
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	bindClose(false)
	setActive(false)
	if u.box:IsFocused() then
		u.box:ReleaseFocus()
	end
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

local function watch()
	table.insert(conns, player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		if player:GetAttribute("OpenPanel") ~= PANEL_NAME then
			Feedback.close() -- another panel opened
		end
	end))
	table.insert(conns, GuiService.MenuOpened:Connect(Feedback.close))
	local function raceCheck()
		if RaceCalm.view() then
			Feedback.close()
		end
	end
	for _, attr in { "RaceState", "RaceId" } do
		table.insert(conns, workspace:GetAttributeChangedSignal(attr):Connect(raceCheck))
	end
	table.insert(conns, player:GetAttributeChangedSignal("RaceEntered"):Connect(raceCheck))
	table.insert(conns, UserInputService.LastInputTypeChanged:Connect(function(t: Enum.UserInputType)
		-- picked up a gamepad while the panel is up: select something so A works straight away
		local u = ui
		local sel = GuiService.SelectedObject
		if u and InputDevice.kind(t.Name) == "gamepad" and not (sel and sel:IsDescendantOf(u.gui)) then
			GuiService.SelectedObject = u.toggles.Bug
		end
	end))
end

function Feedback.open()
	local u = ui
	if not u or isOpen then
		return
	end
	if RaceCalm.view() then
		return -- the side menu is hidden for the race; nothing opens it then
	end
	isOpen = true
	token += 1
	u.win.header.BackgroundColor3 = Kit.accent
	setNote(NOTE, C.SubText)
	refreshCounter()
	player:SetAttribute("OpenPanel", PANEL_NAME) -- the open panel closes itself
	fitCard(u)
	u.pop.Scale = POP_FROM
	u.holder.Visible = true
	TweenService:Create(u.pop, POP_IN, { Scale = 1 }):Play()
	bindClose(true)
	setActive(true)
	watch()
	if usingGamepad() then
		GuiService.SelectedObject = if kind then u.toggles[kind] else u.toggles.Bug
	end
end

function Feedback.toggle()
	if isOpen then
		Feedback.close()
	else
		Feedback.open()
	end
end

------------------------------------------------------------------------------------------------
-- Build

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "Feedback"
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
	holder.Size = UDim2.fromOffset(L.W, 400)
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
		Title = "FEEDBACK",
		HeaderHeight = L.HEADER,
		PlateW = L.PLATE_W,
		ZIndex = 2,
		OnClose = function()
			Feedback.close()
		end,
		Parent = card,
	})
	win.root.Active = true -- a click on the card never reaches the world behind it
	local body = win.body
	local innerW = L.W - L.PAD * 2
	local y = 0

	Kit.text({
		Name = "Prompt",
		Text = "Is it a bug or a suggestion?",
		Font = Kit.Fonts.BodyHeavy,
		TextSize = L.TEXT,
		Size = UDim2.fromOffset(innerW, L.PROMPT_H),
		Position = UDim2.fromOffset(0, y),
		Outline = true,
		ZIndex = 4,
		Parent = body,
	})
	y += L.PROMPT_H + L.GAP

	local tw = (innerW - L.GAP) // 2
	local toggles: { [Kind]: TextButton } = {} :: any
	for i, spec in { { k = "Bug" :: Kind, text = "BUG" }, { k = "Suggestion" :: Kind, text = "SUGGESTION" } } do
		local k = spec.k
		toggles[k] = Kit.button({
			Name = "Kind_" .. k,
			Text = spec.text,
			TextSize = 20,
			Color = C.PanelDark,
			Size = UDim2.fromOffset(tw, L.TOGGLE_H),
			Position = UDim2.fromOffset((i - 1) * (tw + L.GAP), y),
			ZIndex = 4,
			OnClick = function()
				setKind(k)
				if ui and (ui :: Ui).note.TextColor3 == C.Yellow then
					setNote(NOTE, C.SubText)
				end
			end,
			Parent = body,
		})
	end
	y += L.TOGGLE_H + L.GAP

	-- the box: white with dark ink, scrolling once the text runs past it
	local well = Instance.new("ScrollingFrame")
	well.Name = "Well"
	well.BackgroundColor3 = C.White
	well.BorderSizePixel = 0
	well.Size = UDim2.fromOffset(innerW, L.BOX_H)
	well.Position = UDim2.fromOffset(0, y)
	well.CanvasSize = UDim2.new()
	well.AutomaticCanvasSize = Enum.AutomaticSize.Y
	well.ScrollingDirection = Enum.ScrollingDirection.Y
	well.ScrollBarThickness = 6
	well.ScrollBarImageColor3 = C.Carbon
	well.Selectable = false
	well.ZIndex = 4
	well.Parent = body
	Kit.corner(well, 10)
	Kit.stroke(well, C.Outline, 3, 0)
	Kit.padding(well, L.BOX_PAD, L.BOX_PAD - 2)
	local box = Instance.new("TextBox")
	box.Name = "Text"
	box.BackgroundTransparency = 1
	-- at least the well's inside height, growing with the text (room on the right for the scroll bar)
	box.Size = UDim2.new(1, -8, 0, L.BOX_H - (L.BOX_PAD - 2) * 2)
	box.AutomaticSize = Enum.AutomaticSize.Y
	box.FontFace = Kit.Fonts.BodyMedium
	box.TextSize = L.TEXT
	box.TextColor3 = C.Ink
	box.PlaceholderText = "Tell us what went wrong, or what you would like to see."
	box.PlaceholderColor3 = C.Disabled
	box.Text = ""
	box.MultiLine = true
	box.ClearTextOnFocus = false
	box.TextWrapped = true
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.TextYAlignment = Enum.TextYAlignment.Top
	box.ZIndex = 5
	box.Parent = well
	y += L.BOX_H + L.GAP

	local counter = Kit.text({
		Name = "Counter",
		Text = "0 / " .. Rules.MAX_LEN,
		Font = Kit.Fonts.BodyHeavy,
		TextSize = L.SMALL,
		Color = C.SubText,
		Size = UDim2.fromOffset(innerW - L.SEND_W - L.GAP, L.ROW_H),
		Position = UDim2.fromOffset(0, y),
		Outline = true,
		ZIndex = 4,
		Parent = body,
	})
	local sendButton = Kit.button({
		Name = "Send",
		Text = "SEND",
		TextSize = 22,
		Color = C.Green,
		Size = UDim2.fromOffset(L.SEND_W, L.ROW_H),
		Position = UDim2.fromOffset(innerW - L.SEND_W, y),
		ZIndex = 4,
		OnClick = send,
		Parent = body,
	})
	y += L.ROW_H + L.GAP

	local note = Kit.text({
		Name = "Note",
		Text = NOTE,
		Font = Kit.Fonts.BodyHeavy,
		TextSize = L.SMALL,
		Color = C.SubText,
		Size = UDim2.fromOffset(innerW, L.NOTE_H),
		Position = UDim2.fromOffset(0, y),
		YAlign = Enum.TextYAlignment.Top,
		Wrapped = true,
		Outline = true,
		ZIndex = 4,
		Parent = body,
	})

	-- gamepad: toggles, then the box, then SEND
	local bug, sugg = toggles.Bug, toggles.Suggestion
	bug.NextSelectionRight = sugg
	sugg.NextSelectionLeft = bug
	bug.NextSelectionDown = box
	sugg.NextSelectionDown = box
	box.NextSelectionUp = bug
	box.NextSelectionDown = sendButton
	sendButton.NextSelectionUp = box
	sendButton.NextSelectionLeft = box

	local u: Ui = {
		gui = gui,
		holder = holder,
		fit = fit,
		pop = pop,
		win = win,
		toggles = toggles,
		well = well,
		box = box,
		counter = counter,
		send = sendButton,
		note = note,
	}
	holder.Size = UDim2.fromOffset(L.W, win.bodyTop + L.PAD * 2 + BODY_H)
	Kit.crisp(holder, true)
	box:GetPropertyChangedSignal("Text"):Connect(onText)
	box.FocusLost:Connect(function()
		if isOpen and usingGamepad() then
			GuiService.SelectedObject = sendButton -- the on-screen keyboard closed: SEND is next
		end
	end)
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		fitCard(u)
	end)
	gui.Parent = player:WaitForChild("PlayerGui")
	return u
end

function Feedback.init()
	ui = build()
	setKind(nil)
	local tb = topBar()
	if not tb or type(tb.registerButton) ~= "function" then
		warn("[Feedback] TopBar.registerButton is not available")
		return
	end
	local ok, err = pcall(tb.registerButton, BUTTON_NAME, "Feedback", Feedback.toggle)
	if not ok then
		warn("[Feedback] TopBar.registerButton failed: " .. tostring(err))
	end
end

return Feedback
