--!strict
-- Hold to sprint on foot, once Running Shoes are owned (derived.canSprint).
--   Keyboard  hold LeftShift (Shift Lock is off in default.project.json, so the key is free)
--   Gamepad   hold L3 (press in the left stick)
--   Touch     hold the round RUN button that sits above the jump button
-- Seated (driving, or in any seat) and dead characters keep the server's walk speed.
--
-- The WalkSpeed written here is local: it never replicates, so the server works the sprint speed
-- out itself (Progress.runSpeed in Laps) when it checks foot laps. The server stays in charge of
-- the walk speed: a WalkSpeed this module didn't write is taken as the server's new walk speed
-- (shoes, the Turbo Shoes pass, a respawn) and the sprint goes back on top of it once, so the
-- two never fight or loop.
--
-- Round the Dirt Track's bends the server caps a runner's speed (Services/Laps, Track/FootPace)
-- by putting the run speed allowed on the Humanoid (attribute Progress.PACE_ATTR); this module
-- never sets a WalkSpeed above it, sprinting or walking, so the cap needs no guess at whether
-- Shift is held. (It used to: the server lowered the walk speed and guessed the sprint from the
-- runner's speed, which flipped every tick in a bend, so a held Shift surged in and out.)
-- There is no stamina: a held key sprints until it is let go.
--
-- When the shoes are bought (canSprint turns on during play, not on joining with them), a toast
-- says how to sprint on the input in use: Shift on a keyboard, the left stick on a gamepad, and
-- nothing on touch, where the RUN button shows instead. Once per session.
--
-- API: Sprint.init()
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Progress = require(Shared.Config.Progress)
local State = require(script.Parent.Parent.State)
local Kit = require(script.Parent.Parent.UI.Kit)
local Notify = require(script.Parent.Parent.UI.Notify)

local Sprint = {}

local player = Players.LocalPlayer

local KEY = Enum.KeyCode.LeftShift
local PAD = Enum.KeyCode.ButtonL3
local SAME = 1e-3 -- studs/s: a WalkSpeed this close to our last write is our own

-- Touch button, sized off the default jump button (70 px on phones, 120 on tablets).
local BUTTON_SCALE = 0.8
local BUTTON_MIN, BUTTON_MAX = 56, 96 -- px; the floor stays well clear of a 44 px touch target
local BUTTON_GAP = 10 -- px between the button and the top of the jump button
local TEXT_SCALE = 0.26
local MIN_TEXT = 12
-- The PlayerModule rebuilds the jump button when the screen resizes and hides it when touch is
-- not the active input, so the button follows it with a cheap poll instead of signals on an
-- instance that may be replaced.
local FOLLOW_PERIOD = 0.25
local IDLE_T, PRESS_T = 0.35, 0.05
local HINT_DELAY = 1.5 -- s after the shoes are bought: after the purchase strip has landed
local GAMEPAD_INPUT: { [EnumItem]: boolean } = {
	[Enum.UserInputType.Gamepad1] = true,
	[Enum.UserInputType.Gamepad2] = true,
	[Enum.UserInputType.Gamepad3] = true,
	[Enum.UserInputType.Gamepad4] = true,
	[Enum.UserInputType.Gamepad5] = true,
	[Enum.UserInputType.Gamepad6] = true,
	[Enum.UserInputType.Gamepad7] = true,
	[Enum.UserInputType.Gamepad8] = true,
}

local started = false
local canSprint = false
local derivedSeen = false -- the first derived snapshot (what the player joined with) has arrived
local hinted = false
local keyHeld, padHeld = false, false
local touchInput: InputObject? = nil -- the touch holding the RUN button

local humanoid: Humanoid? = nil
local humConns: { RBXScriptConnection } = {}
local serverWalk = Progress.BASE_WALK -- the last walk speed the server set
local written: number? = nil -- the WalkSpeed this module last set, while it is still in place

type TouchUI = {
	gui: ScreenGui,
	root: Frame,
	button: TextButton,
}

local touchUI: TouchUI? = nil

local function onFoot(h: Humanoid): boolean
	return h.Health > 0 and h.SeatPart == nil and not h.Sit
end

local function sprinting(h: Humanoid): boolean
	return canSprint and (keyHeld or padHeld or touchInput ~= nil) and onFoot(h)
end

-- Brings the local WalkSpeed in line with the hold state. Reads the current value first: one we
-- didn't write is the server's, even if its change signal hasn't run yet (deferred signals).
local function apply()
	local h = humanoid
	if not h then
		return
	end
	local now = h.WalkSpeed
	local w = written
	if w == nil or math.abs(now - w) > SAME then
		serverWalk = now
		written = nil
	end
	local cap = h:GetAttribute(Progress.PACE_ATTR)
	local target = Progress.runSpeed(serverWalk, canSprint, sprinting(h), if type(cap) == "number" then cap else nil)
	if math.abs(now - target) > SAME then
		written = target
		h.WalkSpeed = target
	end
end

------------------------------------------------------------------------------------------------
-- Touch button

local function setPressedLook(b: TextButton, pressed: boolean)
	b.BackgroundColor3 = if pressed then Kit.accent else Kit.Colors.Carbon
	b.BackgroundTransparency = if pressed then PRESS_T else IDLE_T
end

-- The default jump button while it is on screen (touch is the active input), else nil.
local function jumpButton(): GuiObject?
	local gui = player:FindFirstChildOfClass("PlayerGui")
	local touchGui = gui and gui:FindFirstChild("TouchGui")
	local frame = if touchGui and touchGui:IsA("ScreenGui") and touchGui.Enabled then touchGui:FindFirstChild("TouchControlFrame") else nil
	local jump = if frame and frame:IsA("GuiObject") and frame.Visible then frame:FindFirstChild("JumpButton") else nil
	if jump and jump:IsA("GuiObject") and jump.Visible and jump.AbsoluteSize.X > 0 then
		return jump
	end
	return nil
end

-- Centred over the jump button, just above it. Absolute positions share one screen space, so
-- the difference is right whatever insets the two ScreenGuis use.
local function layout(ui: TouchUI, jump: GuiObject)
	local size = jump.AbsoluteSize.X
	local origin = ui.root.AbsolutePosition
	local d = math.clamp(math.floor(size * BUTTON_SCALE + 0.5), BUTTON_MIN, BUTTON_MAX)
	local x = jump.AbsolutePosition.X + size / 2 - origin.X
	local bottom = jump.AbsolutePosition.Y - BUTTON_GAP - origin.Y
	local b = ui.button
	b.Size = UDim2.fromOffset(d, d)
	b.Position = UDim2.fromOffset(math.floor(x + 0.5), math.floor(bottom + 0.5))
	b.TextSize = math.max(MIN_TEXT, math.floor(d * TEXT_SCALE + 0.5))
end

local function updateButton()
	local ui = touchUI
	if not ui then
		return
	end
	local h = humanoid
	local jump = if canSprint and h and onFoot(h) and GuiService.TouchControlsEnabled then jumpButton() else nil
	if not jump then
		ui.button.Visible = false
		if touchInput then
			-- a hidden button can't be let go of, so drop its hold
			touchInput = nil
			apply()
		end
		setPressedLook(ui.button, false)
		return
	end
	layout(ui, jump)
	ui.button.Visible = true
	setPressedLook(ui.button, touchInput ~= nil)
end

local function refresh()
	apply()
	updateButton()
end

local function buildTouch(): TouchUI
	local gui = Instance.new("ScreenGui")
	gui.Name = "RunButton"
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 2

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui

	local b = Instance.new("TextButton")
	b.Name = "Run"
	b.AutoButtonColor = false
	b.Selectable = false
	b.Text = "RUN"
	b.FontFace = Kit.Fonts.Black
	b.TextSize = 15
	b.TextColor3 = Kit.Colors.Text
	b.AnchorPoint = Vector2.new(0.5, 1)
	b.Size = UDim2.fromOffset(BUTTON_MIN, BUTTON_MIN)
	b.BorderSizePixel = 0
	b.ZIndex = 2
	b.Visible = false
	setPressedLook(b, false)
	local round = Kit.corner(b)
	round.CornerRadius = UDim.new(0.5, 0)
	Kit.stroke(b, Color3.new(1, 1, 1), 1.5, 0.75)
	b.Parent = root
	b.InputBegan:Connect(function(io: InputObject)
		local t = io.UserInputType
		-- MouseButton1 too, so the Studio device emulator can press it
		if touchInput == nil and (t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1) then
			touchInput = io
			refresh()
		end
	end)

	gui.Parent = player:WaitForChild("PlayerGui")
	return { gui = gui, root = root, button = b }
end

------------------------------------------------------------------------------------------------
-- How to sprint, said once on the input in use (nil on touch: the RUN button shows there)

local function hintText(): string?
	local last = UserInputService:GetLastInputType()
	if GAMEPAD_INPUT[last] then
		return "Press in and hold the left stick to sprint"
	end
	if last == Enum.UserInputType.Touch then
		return nil
	end
	if UserInputService.KeyboardEnabled then
		return "Hold Shift to sprint"
	end
	if UserInputService.GamepadEnabled and not UserInputService.TouchEnabled then
		return "Press in and hold the left stick to sprint"
	end
	return nil
end

local function onDerived(d: any)
	local was = canSprint
	canSprint = type(d) == "table" and d.canSprint == true
	if canSprint and not was and derivedSeen and not hinted then
		hinted = true
		task.delay(HINT_DELAY, function()
			local text = hintText()
			if text then
				Notify.show(text, "Info")
			end
		end)
	end
	derivedSeen = true
	refresh()
end

------------------------------------------------------------------------------------------------
-- Input and character

local function releaseAll()
	keyHeld, padHeld, touchInput = false, false, nil
	refresh()
end

local function onInputBegan(io: InputObject, processed: boolean)
	if processed then
		return -- typing in chat, a focused menu, ...
	end
	if io.KeyCode == KEY then
		keyHeld = true
		refresh()
	elseif io.KeyCode == PAD then
		padHeld = true
		refresh()
	end
end

-- Releases count even when processed: a key let go while a text box has focus is still up.
local function onInputEnded(io: InputObject)
	if io.KeyCode == KEY then
		keyHeld = false
		refresh()
	elseif io.KeyCode == PAD then
		padHeld = false
		refresh()
	elseif io == touchInput then
		touchInput = nil
		refresh()
	end
end

local function unbind()
	for _, c in humConns do
		c:Disconnect()
	end
	table.clear(humConns)
	humanoid = nil
	written = nil
end

local function bindCharacter(char: Model)
	unbind()
	touchInput = nil -- held keys stay held across a respawn, but the RUN button hid while dead
	local found = char:WaitForChild("Humanoid", 10)
	if not found or not found:IsA("Humanoid") or player.Character ~= char then
		return
	end
	local h = found :: Humanoid
	humanoid = h -- written is nil, so apply() takes the new humanoid's WalkSpeed as the server's
	table.insert(humConns, h:GetPropertyChangedSignal("WalkSpeed"):Connect(apply))
	table.insert(humConns, h:GetAttributeChangedSignal(Progress.PACE_ATTR):Connect(apply))
	table.insert(humConns, h:GetPropertyChangedSignal("SeatPart"):Connect(refresh))
	table.insert(humConns, h.Seated:Connect(function()
		refresh()
	end))
	table.insert(humConns, h.Died:Connect(function()
		touchInput = nil
		refresh()
	end))
	refresh()
end

function Sprint.init()
	if started then
		return
	end
	started = true
	State.watch("derived", onDerived)
	UserInputService.InputBegan:Connect(onInputBegan)
	UserInputService.InputEnded:Connect(onInputEnded)
	-- no InputEnded arrives for a key held while the window loses focus
	UserInputService.WindowFocusReleased:Connect(releaseAll)
	UserInputService.TextBoxFocused:Connect(function()
		releaseAll()
	end)
	if UserInputService.TouchEnabled then
		touchUI = buildTouch()
		task.spawn(function()
			while true do
				task.wait(FOLLOW_PERIOD)
				updateButton()
			end
		end)
	end
	player.CharacterAdded:Connect(bindCharacter)
	player.CharacterRemoving:Connect(function(char: Model)
		if humanoid and humanoid:IsDescendantOf(char) then
			unbind()
			updateButton()
		end
	end)
	if player.Character then
		task.spawn(bindCharacter, player.Character)
	end
end

return Sprint
