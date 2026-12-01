--!strict
-- Driver input for the client drive controller: keyboard, gamepad and touch, merged into one
-- VehiclePhysics.Input table that is reused every frame (no per-frame allocation).
--
-- Bindings use ContextActionService above every default PlayerModule binding and sink what they
-- handle, so Space / gamepad A never make the seated character jump out of the car.
--
-- Steering is smoothed here with a speed-dependent build rate; the speed-sensitive lock itself is
-- applied by VehiclePhysics.
--
-- Keyboard: W/Up throttle, S/Down brake, A/D/Left/Right steer, Space handbrake, E get out (X
--           too), Left Shift / Left Control (or Q) shift up / down with the manual gearbox,
--           C camera, R reset, T assists, G gearbox, F flight.
--           While flying: E/Q climb/dive (so E never gets out in the air), Up/Down pitch.
--           The helicopter (Options.heli): F starts and stops the rotors; while they turn E/Q
--           climb/descend and W/S fly forward/back; E gets out once it stands with them off.
--           Space (gamepad A) gets out of the Aero-Formula and the helicopter, in the air too
--           (the server sets them down first); they have no Space handbrake (gamepad X still is).
--           On a bike (Options.bike: the bicycles and the motorbike): W pedal (gas on the
--           motorbike), S brake, A/D steer, E (or X) get off; no handbrake, no shifting and no
--           gearbox toggle (the box shifts itself: the rider's, the motorbike's quickshifter).
--           Whether getting out is allowed (never in a race before the flag: QUIT RACE is the way
--           out; never in flight) is the exit handler's call (DriveController).
-- Gamepad:  RT/LT throttle/brake, left stick steer, X handbrake, RB/LB shift (climb/dive while
--           flying), right stick look around (its up/down pitches the car while flying), Y camera
--           (on a bike: get off), right stick click camera, hold B exit (a short tap says to
--           hold it), D-pad up flight, D-pad down reset.
-- Mouse:    hold the right button and drag to look around (round and up or down); it eases back
--           when let go.
-- Touch:    steer buttons (or tilt), analog pedals, handbrake, gear +/-, camera, reset, fly, and
--           GET OUT (GET OFF on a bike), hidden while getting out is not allowed (setExit).
--           Bikes: PEDAL / BRAKE only (no handbrake, no gear buttons); the helicopter: START
--           ROTORS / STOP ROTORS, no gear buttons on the ground.
--           On a device that also has a keyboard or gamepad they show only while touch is the
--           input in use (touchActive).
--           An open chat window (top right, Main.client) would lie over the pedal cluster and take
--           its touches (CoreGui draws above this gui): while the controls show it is closed
--           whenever it reaches the cluster, and comes back on getting out (followChat).
--           A drag on the right half of the screen that does not start on or just beside a button
--           looks around like the mouse once it has moved a few pixels, and eases back when the
--           finger lifts (FreeLook). A button only takes a touch that starts on it (or, for a
--           pedal, steer button or the handbrake, just beside it); a finger on one of those can
--           slide onto another of them.
-- Getting on a parked bike is VehicleService's "Ride" prompt (E / gamepad Y / tap).
local ContextActionService = game:GetService("ContextActionService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TextChatService = game:GetService("TextChatService")
local TweenService = game:GetService("TweenService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local VehiclePhysics = require(Shared.Vehicle.VehiclePhysics)
local Kit = require(script.Parent.Parent.UI.Kit)
local FreeLook = require(script.Parent.FreeLook)
local InputDevice = require(script.Parent.InputDevice)

local DriveInput = {}

export type Handlers = {
	camera: () -> (),
	reset: () -> (),
	assists: () -> (),
	gearbox: () -> (),
	flight: () -> (),
	exit: () -> (),
}

export type Options = {
	vmax: number, -- studs/s, for the speed-dependent steer rate
	canFly: boolean,
	bike: boolean?, -- a bicycle or the motorbike: gas, brake, steer only (the box shifts itself)
	pedal: boolean?, -- a bicycle: the touch gas button reads PEDAL
	heli: boolean?, -- the helicopter: CLIMB / DESCEND (not DIVE) while its rotors turn
}

local PRIORITY = Enum.ContextActionPriority.High.Value + 100
local ACTION_KEYS = "PaddockDriveKeys"
local ACTION_PAD = "PaddockDrivePad"
local ACTION_MOUSE = "PaddockDriveMouse"

local PAD_DEADZONE = 0.12
local TRIGGER_DEADZONE = 0.03
local EXIT_HOLD = 0.6 -- seconds B must be held on a gamepad
local TILT_RANGE = math.rad(32) -- device roll for full lock
local LOOK_UP = FreeLook.LOOK_UP -- free look: the most the view tips up (chase lens swings down)
local LOOK_DOWN = FreeLook.LOOK_DOWN -- and down (chase lens swings up over the car)

-- Pedal ramps for digital inputs (units per second).
local THROTTLE_UP, THROTTLE_DOWN = 5.5, 9
local BRAKE_UP, BRAKE_DOWN = 7, 12
-- Digital steering: build rate falls with speed; return-to-centre is always quick.
local STEER_BUILD_LOW, STEER_BUILD_HIGH = 5.5, 2.2
local STEER_RETURN = 7.5
local STEER_ANALOG = 14

local input: VehiclePhysics.Input = {
	throttle = 0,
	brake = 0,
	steer = 0,
	handbrake = false,
	hold = false,
	shiftUp = false,
	shiftDown = false,
	pitch = 0,
	lift = 0,
}

local enabled = false
local flyingNow = false -- setMode: E and Q climb and dive instead
local exitShown = true -- setExit: the touch GET OUT button is on screen
local handlers: Handlers? = nil
local options: Options = { vmax = 100, canFly = false }

-- raw device state
local keys: { [Enum.KeyCode]: boolean } = {}
local padThrottle, padBrake = 0, 0
local padSteer, padLookX, padLookY = 0, 0, 0
local padHandbrake = false
local padLiftUp, padLiftDown = false, false
local padExitAt: number? = nil
local shiftUpQueued, shiftDownQueued = false, false
local freeLook = FreeLook.new() -- right-mouse and touch drag-look, and which finger owns what
local lookFlying = false -- the right stick's up/down is the flight pitch while flying

-- touch state
local touchSteerLeft, touchSteerRight = false, false
local touchThrottle, touchBrake = 0, 0
local touchHandbrake = false
local touchLiftUp, touchLiftDown = false, false
local tiltOn = false
local tiltSteer = 0
local tiltNeutral: number? = nil

-- smoothed outputs
local digitalThrottle, digitalBrake = 0, 0
local shownGas, shownBrake = -1, -1 -- last pedal fill drawn (twentieths)

local defaultTouchControls: boolean? = nil

------------------------------------------------------------------------------------------------
-- Touch UI (built once, only on touch devices)

type TouchUI = {
	gui: ScreenGui,
	root: Frame,
	scales: { UIScale },
	steerL: TextButton,
	steerR: TextButton,
	gas: TextButton,
	gasFill: Frame,
	brake: TextButton,
	brakeFill: Frame,
	handbrake: TextButton,
	right: Frame, -- the pedal cluster
	gearUp: TextButton,
	gearDown: TextButton,
	tilt: TextButton,
	fly: TextButton,
	toolbar: Frame,
}

local touchUI: TouchUI? = nil
local toastGui: ScreenGui? = nil
local toastLabel: TextLabel? = nil
local toastScale: UIScale? = nil
local toastToken = 0
local toastHiding = false
local TOAST_IN = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local TOAST_OUT = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local TOAST_SECONDS = 1.6

local touchButtons: { [string]: TextButton } = {}
local touchScale = 1 -- the touch layout's UIScale (layoutTouch)

local IDLE_BG = Kit.Colors.Carbon
local IDLE_T = 0.35
local PRESS_T = 0.05
local FILL_CLEAR = 44 -- px at the top of a pedal kept free for its label (design size)

local function setPressedLook(b: TextButton, pressed: boolean)
	b.BackgroundColor3 = if pressed then Kit.accent else IDLE_BG
	b.BackgroundTransparency = if pressed then PRESS_T else IDLE_T
end

local function chevron(parent: GuiObject, pointRight: boolean)
	-- two rotated bars make a clean arrow without relying on font glyphs
	for i = 0, 1 do
		local bar = Instance.new("Frame")
		bar.Name = "Chevron" .. i
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Size = UDim2.fromScale(0.12, 0.42)
		local dx = if pointRight then 0.04 else -0.04
		bar.Position = UDim2.fromScale(0.5 - dx * 0.25, if i == 0 then 0.36 else 0.64)
		local tilt = if i == 0 then -35 else 35
		bar.Rotation = if pointRight then tilt else -tilt
		bar.BackgroundColor3 = Kit.Colors.Text
		bar.BorderSizePixel = 0
		bar.ZIndex = 3
		Kit.corner(bar, 3)
		bar.Parent = parent
	end
end

local function makeButton(id: string, parent: Instance, text: string, size: UDim2, pos: UDim2, anchor: Vector2, textSize: number?): TextButton
	local b = Instance.new("TextButton")
	b.Name = id
	b.AutoButtonColor = false
	b.Text = text
	b.FontFace = Kit.Fonts.Black
	b.TextSize = textSize or 18
	b.TextColor3 = Kit.Colors.Text
	b.Size = size
	b.Position = pos
	b.AnchorPoint = anchor
	b.BorderSizePixel = 0
	b.ZIndex = 2
	b.Selectable = false
	setPressedLook(b, false)
	Kit.corner(b, 14)
	Kit.stroke(b) -- solid dark 3 px outline
	b.Parent = parent
	touchButtons[id] = b
	return b
end

local function fillBar(parent: GuiObject): Frame
	local f = Instance.new("Frame")
	f.Name = "Fill"
	f.AnchorPoint = Vector2.new(0.5, 1)
	f.Position = UDim2.new(0.5, 0, 1, -6)
	f.Size = UDim2.new(1, -12, 0, 0)
	f.BackgroundColor3 = Kit.Colors.Text
	f.BackgroundTransparency = 0.75
	f.BorderSizePixel = 0
	f.ZIndex = 1
	Kit.corner(f, 10)
	f.Parent = parent
	return f
end

local function pedalAmount(b: GuiObject, pos: Vector3): number
	-- higher on the pedal = more; the bottom third still gives a firm half press
	local top = b.AbsolutePosition.Y
	local h = math.max(1, b.AbsoluteSize.Y)
	local u = 1 - math.clamp((pos.Y - top) / h, 0, 1)
	return math.clamp(0.45 + 0.75 * u, 0.45, 1)
end

local function setTouch(id: string, down: boolean, pos: Vector3?)
	if id == "SteerLeft" then
		touchSteerLeft = down
	elseif id == "SteerRight" then
		touchSteerRight = down
	elseif id == "Gas" then
		local b = touchButtons.Gas
		touchThrottle = if down and pos then pedalAmount(b, pos) elseif down then 1 else 0
	elseif id == "Brake" then
		local b = touchButtons.Brake
		touchBrake = if down and pos then pedalAmount(b, pos) elseif down then 1 else 0
	elseif id == "Handbrake" then
		touchHandbrake = down
	elseif id == "GearUp" then
		touchLiftUp = down
		if down then
			shiftUpQueued = true
		end
	elseif id == "GearDown" then
		touchLiftDown = down
		if down then
			shiftDownQueued = true
		end
	elseif down then
		local h = handlers
		if not h then
			return
		end
		if id == "Camera" then
			h.camera()
		elseif id == "Reset" then
			h.reset()
		elseif id == "Exit" then
			h.exit()
		elseif id == "Fly" then
			h.flight()
		elseif id == "Tilt" then
			tiltOn = not tiltOn
			tiltNeutral = nil
			tiltSteer = 0
			local ui = touchUI
			if ui then
				ui.tilt.Text = if tiltOn then "TILT ON" else "TILT"
				ui.steerL.Visible = not tiltOn
				ui.steerR.Visible = not tiltOn
			end
		end
	end
	local b = touchButtons[id]
	if b then
		setPressedLook(b, down or (id == "Tilt" and tiltOn))
	end
end

local function hookButton(b: TextButton)
	b.InputBegan:Connect(function(io: InputObject)
		if not enabled then
			return
		end
		local t = io.UserInputType
		if t == Enum.UserInputType.Touch or t == Enum.UserInputType.MouseButton1 then
			-- only a press that starts here: never the drag-look finger passing over (GET OFF and
			-- EXIT sit on the drag-look half) and never a finger slid in, except from one held
			-- button onto another. FreeLook decides from what it has seen of the touch, not from
			-- io.UserInputState: with deferred signals that is live and may already read Change or
			-- End for a touch that moved or lifted in the frame it began.
			local ok, prev = FreeLook.pressButton(freeLook, io, b.Name)
			if prev then
				setTouch(prev, false, nil)
			end
			if ok then
				setTouch(b.Name, true, io.Position)
			end
		end
	end)
end

local function inside(g: GuiObject, x: number, y: number): boolean
	local p, size = g.AbsolutePosition, g.AbsoluteSize
	return x >= p.X and x <= p.X + size.X and y >= p.Y and y <= p.Y + size.Y
end

-- The visible drive button nearest (x, y), counting a touch up to FreeLook.GRAB_MARGIN (scaled
-- with the layout) off its edge, or nil. A touch that starts there never drives the look, and
-- just beside a held button it presses that button (FreeLook.touchStarted). Absolute positions
-- and touch positions share one screen space (pedalAmount relies on it too).
local function nearButton(x: number, y: number): string?
	local ui = touchUI
	if not (ui and ui.gui.Enabled) then
		return nil
	end
	local margin = FreeLook.GRAB_MARGIN * touchScale
	local best, bestDistance = nil, math.huge
	for id, b in touchButtons do
		if b.Visible then
			local p, size = b.AbsolutePosition, b.AbsoluteSize
			local d = FreeLook.distance(x, y, p.X, p.Y, size.X, size.Y)
			if d <= margin and d < bestDistance then
				best, bestDistance = id, d
			end
		end
	end
	return best
end

-- The visible held button (FreeLook.SLIDE_BUTTONS) under (x, y), or nil: a finger pressing one
-- that slides onto another presses that one instead.
local function slideButtonAt(x: number, y: number): string?
	for id in FreeLook.SLIDE_BUTTONS do
		local b = touchButtons[id]
		if b and b.Visible and inside(b, x, y) then
			return id
		end
	end
	return nil
end

local THUMBSTICK_FRAMES = { "DynamicThumbstickFrame", "ThumbstickFrame" }

-- A touch that starts on the default move thumbstick, if it is on screen (enable() turns the
-- default touch controls off while driving), never drives the look.
local function onThumbstick(x: number, y: number): boolean
	if not GuiService.TouchControlsEnabled then
		return false
	end
	local pg = Players.LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local tg = pg and pg:FindFirstChild("TouchGui")
	local frame = if tg and tg:IsA("ScreenGui") and tg.Enabled then tg:FindFirstChild("TouchControlFrame") else nil
	if not frame then
		return false
	end
	for _, name in THUMBSTICK_FRAMES do
		local f = frame:FindFirstChild(name)
		if f and f:IsA("GuiObject") and f.Visible and inside(f, x, y) then
			return true
		end
	end
	return false
end

local function layoutTouch()
	local ui = touchUI
	if not ui then
		return
	end
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	-- design size 1280x720; phones land around 0.6
	local k = math.clamp(math.min(vp.X / 1280, vp.Y / 720) * 1.15, 0.55, 1.25)
	touchScale = k
	for _, sc in ui.scales do
		sc.Scale = k
	end
end

local function buildTouchUI(): TouchUI
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "DriveTouch"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 5
	gui.Enabled = false

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui

	-- Left: steering. Each half of the screen scales from its own outer corner.
	local left = Instance.new("Frame")
	left.Name = "Left"
	left.BackgroundTransparency = 1
	left.AnchorPoint = Vector2.new(0, 1)
	left.Position = UDim2.new(0, 28, 1, -28)
	left.Size = UDim2.fromOffset(300, 150)
	left.Parent = root
	local scale = Instance.new("UIScale")
	scale.Parent = left
	local steerL = makeButton("SteerLeft", left, "", UDim2.fromOffset(136, 136), UDim2.fromOffset(0, 150), Vector2.new(0, 1))
	chevron(steerL, false)
	local steerR = makeButton("SteerRight", left, "", UDim2.fromOffset(136, 136), UDim2.fromOffset(152, 150), Vector2.new(0, 1))
	chevron(steerR, true)

	-- Right: pedals. They sit above the bottom-right corner, which the tachometer uses.
	local right = Instance.new("Frame")
	right.Name = "Right"
	right.BackgroundTransparency = 1
	right.AnchorPoint = Vector2.new(1, 1)
	right.Position = UDim2.new(1, -24, 0.62, 0)
	right.Size = UDim2.fromOffset(350, 230)
	right.Parent = root
	local scaleR = Instance.new("UIScale")
	scaleR.Parent = right
	local gas = makeButton("Gas", right, "GAS", UDim2.fromOffset(110, 210), UDim2.fromScale(1, 1), Vector2.new(1, 1), 20)
	gas.TextYAlignment = Enum.TextYAlignment.Top
	Kit.padding(gas, 0, 12)
	local gasFill = fillBar(gas)
	local brake = makeButton("Brake", right, "BRAKE", UDim2.fromOffset(110, 150), UDim2.new(1, -124, 1, 0), Vector2.new(1, 1), 18)
	brake.TextYAlignment = Enum.TextYAlignment.Top
	Kit.padding(brake, 0, 12)
	local brakeFill = fillBar(brake)
	local handbrake = makeButton("Handbrake", right, "HANDBRAKE", UDim2.fromOffset(96, 60), UDim2.new(1, -248, 1, 0), Vector2.new(1, 1), 14)
	local gearUp = makeButton("GearUp", right, "GEAR +", UDim2.fromOffset(110, 50), UDim2.new(1, -124, 1, -162), Vector2.new(1, 1), 15)
	local gearDown = makeButton("GearDown", right, "GEAR -", UDim2.fromOffset(96, 50), UDim2.new(1, -248, 1, -72), Vector2.new(1, 1), 15)

	-- Bottom centre: utility row (kept clear of the top-centre lap panel and the side panels).
	local toolbar = Instance.new("Frame")
	toolbar.Name = "Toolbar"
	toolbar.BackgroundTransparency = 1
	toolbar.AnchorPoint = Vector2.new(0.5, 1)
	toolbar.Position = UDim2.new(0.5, 0, 1, -14)
	toolbar.Size = UDim2.fromOffset(420, 46)
	toolbar.Parent = root
	local scaleT = Instance.new("UIScale")
	scaleT.Parent = toolbar
	local list = Kit.list(toolbar, 8, true, Enum.HorizontalAlignment.Center)
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	local function tool(id: string, text: string, order: number): TextButton
		local b = makeButton(id, toolbar, text, UDim2.fromOffset(74, 40), UDim2.new(), Vector2.zero, 14)
		b.LayoutOrder = order
		return b
	end
	tool("Camera", "CAMERA", 1)
	tool("Reset", "RESET", 2)
	local tilt = tool("Tilt", "TILT", 3)
	local fly = tool("Fly", "FLY", 4)
	fly.TextWrapped = true -- the helicopter's START ROTORS / STOP ROTORS take two lines
	tool("Exit", "GET OUT", 5)
	tilt.Visible = UserInputService.AccelerometerEnabled

	gui.Parent = player:WaitForChild("PlayerGui")

	local ui: TouchUI = {
		gui = gui,
		root = root,
		scales = { scale, scaleR, scaleT },
		steerL = steerL,
		steerR = steerR,
		gas = gas,
		gasFill = gasFill,
		brake = brake,
		brakeFill = brakeFill,
		handbrake = handbrake,
		right = right,
		gearUp = gearUp,
		gearDown = gearDown,
		tilt = tilt,
		fly = fly,
		toolbar = toolbar,
	}
	for _, b in touchButtons do
		hookButton(b)
	end
	return ui
end

local function releaseAllTouches()
	for _, id in FreeLook.releaseTouches(freeLook) do
		setTouch(id, false, nil)
	end
	touchSteerLeft, touchSteerRight = false, false
	touchThrottle, touchBrake = 0, 0
	touchHandbrake = false
	touchLiftUp, touchLiftDown = false, false
end

------------------------------------------------------------------------------------------------
-- Toast (all devices): short confirmations such as "Assists: Standard".

local function ensureToast(): TextLabel
	local label = toastLabel
	if label then
		return label
	end
	local gui = Instance.new("ScreenGui")
	gui.Name = "DriveToast"
	gui.ResetOnSpawn = false
	gui.DisplayOrder = 6
	gui.Enabled = true
	local panel = Kit.panel({
		Name = "Toast",
		Size = UDim2.fromOffset(300, 44),
		Position = UDim2.fromScale(0.5, 0.3),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Parent = gui,
	})
	panel.Visible = false
	panel.AutomaticSize = Enum.AutomaticSize.X
	Kit.padding(panel, 18, 0)
	-- the padding also moves Kit's accent stripe; put it back on the panel edge so it never
	-- sits on the first letter
	local stripe = panel:FindFirstChild("AccentStripe")
	if stripe and stripe:IsA("GuiObject") then
		stripe.Position = UDim2.fromOffset(-18, 8)
	end
	local scale = Instance.new("UIScale")
	scale.Name = "PopScale"
	scale.Parent = panel
	toastScale = scale
	local t = Kit.text({
		Name = "Text",
		Text = "",
		Size = UDim2.fromScale(0, 1),
		Font = Kit.Fonts.Bold,
		TextSize = 20,
		XAlign = Enum.TextXAlignment.Center,
		AutoX = true,
		Parent = panel,
	})
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
	toastGui = gui
	toastLabel = t
	return t
end

-- Own pop tweens (not Kit.popIn/popOut): a toast that arrives while the previous one is popping
-- out must cancel the hide instead of vanishing with it.
function DriveInput.toast(text: string)
	local label = ensureToast()
	local panel = label.Parent :: GuiObject
	local scale = toastScale :: UIScale
	label.Text = text
	toastToken += 1
	local token = toastToken
	if not panel.Visible or toastHiding then
		toastHiding = false
		if not panel.Visible then
			scale.Scale = 0.85
			panel.Visible = true
		end
		TweenService:Create(scale, TOAST_IN, { Scale = 1 }):Play()
	end
	task.delay(TOAST_SECONDS, function()
		if toastToken ~= token or not panel.Visible then
			return
		end
		toastHiding = true
		local out = TweenService:Create(scale, TOAST_OUT, { Scale = 0.85 })
		out.Completed:Once(function()
			if toastToken == token and toastHiding then
				toastHiding = false
				panel.Visible = false
				scale.Scale = 1
			end
		end)
		out:Play()
	end)
end

------------------------------------------------------------------------------------------------
-- Device handlers

local function fire(name: string)
	local h = handlers
	if not h then
		return
	end
	if name == "camera" then
		h.camera()
	elseif name == "reset" then
		h.reset()
	elseif name == "assists" then
		h.assists()
	elseif name == "gearbox" then
		h.gearbox()
	elseif name == "flight" then
		h.flight()
	elseif name == "exit" then
		h.exit()
	end
end

local KEY_EVENTS: { [Enum.KeyCode]: string } = {
	[Enum.KeyCode.C] = "camera",
	[Enum.KeyCode.R] = "reset",
	[Enum.KeyCode.T] = "assists",
	[Enum.KeyCode.G] = "gearbox",
	[Enum.KeyCode.F] = "flight",
	[Enum.KeyCode.X] = "exit",
}

local DRIVE_KEYS = {
	Enum.KeyCode.W,
	Enum.KeyCode.A,
	Enum.KeyCode.S,
	Enum.KeyCode.D,
	Enum.KeyCode.Up,
	Enum.KeyCode.Down,
	Enum.KeyCode.Left,
	Enum.KeyCode.Right,
	Enum.KeyCode.Space,
	Enum.KeyCode.E,
	Enum.KeyCode.Q,
	Enum.KeyCode.C,
	Enum.KeyCode.R,
	Enum.KeyCode.T,
	Enum.KeyCode.G,
	Enum.KeyCode.F,
	Enum.KeyCode.X,
	Enum.KeyCode.LeftShift, -- manual gearbox: shift up (no sprint while seated)
	Enum.KeyCode.LeftControl, -- manual gearbox: shift down
}

local PAD_KEYS = {
	Enum.KeyCode.ButtonR2,
	Enum.KeyCode.ButtonL2,
	Enum.KeyCode.Thumbstick1,
	Enum.KeyCode.Thumbstick2,
	Enum.KeyCode.ButtonX,
	Enum.KeyCode.ButtonR1,
	Enum.KeyCode.ButtonL1,
	Enum.KeyCode.ButtonY,
	Enum.KeyCode.ButtonB,
	Enum.KeyCode.ButtonA, -- sunk: A is jump, which would unseat the driver
	Enum.KeyCode.ButtonR3,
	Enum.KeyCode.DPadUp,
	Enum.KeyCode.DPadDown,
}

local function onKey(_: string, state: Enum.UserInputState, io: InputObject): Enum.ContextActionResult
	local down = state == Enum.UserInputState.Begin
	if state == Enum.UserInputState.Change then
		return Enum.ContextActionResult.Sink
	end
	local code = io.KeyCode
	if UserInputService:GetFocusedTextBox() then
		keys[code] = false
		return Enum.ContextActionResult.Pass
	end
	keys[code] = down
	if down then
		if code == Enum.KeyCode.E then
			-- E gets out of every vehicle (VehicleService parks it where it stopped), except in
			-- flight, where E (held, read in DriveInput.read) climbs
			if options.bike or not flyingNow then
				fire("exit")
			end
		elseif code == Enum.KeyCode.Space then
			if options.canFly or options.heli then
				fire("exit")
			end
		elseif code == Enum.KeyCode.Q then
			shiftDownQueued = not options.bike and not flyingNow
		elseif code == Enum.KeyCode.LeftShift then
			shiftUpQueued = not options.bike
		elseif code == Enum.KeyCode.LeftControl then
			shiftDownQueued = not options.bike
		else
			local ev = KEY_EVENTS[code]
			if ev and not (options.bike and ev == "gearbox") then
				fire(ev)
			end
		end
	end
	return Enum.ContextActionResult.Sink
end

local function shapeStick(v: number): number
	local a = math.abs(v)
	if a < PAD_DEADZONE then
		return 0
	end
	local u = (a - PAD_DEADZONE) / (1 - PAD_DEADZONE)
	return math.sign(v) * math.min(1, u ^ 1.35)
end

local function onPad(_: string, state: Enum.UserInputState, io: InputObject): Enum.ContextActionResult
	local code = io.KeyCode
	local released = state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel
	local began = state == Enum.UserInputState.Begin
	if code == Enum.KeyCode.ButtonR2 then
		padThrottle = if released then 0 else io.Position.Z
	elseif code == Enum.KeyCode.ButtonL2 then
		padBrake = if released then 0 else io.Position.Z
	elseif code == Enum.KeyCode.Thumbstick1 then
		padSteer = if released then 0 else shapeStick(io.Position.X)
	elseif code == Enum.KeyCode.Thumbstick2 then
		padLookX = if released then 0 else shapeStick(io.Position.X)
		padLookY = if released then 0 else shapeStick(io.Position.Y)
	elseif code == Enum.KeyCode.ButtonX then
		padHandbrake = not released
	elseif code == Enum.KeyCode.ButtonR1 then
		padLiftUp = not released
		if began then
			shiftUpQueued = not options.bike
		end
	elseif code == Enum.KeyCode.ButtonL1 then
		padLiftDown = not released
		if began then
			shiftDownQueued = not options.bike
		end
	elseif code == Enum.KeyCode.ButtonY then
		-- Y toggles a bike (the "Ride" prompt gets back on with Y too); in a car it is the camera
		if began then
			fire(if options.bike then "exit" else "camera")
		end
	elseif code == Enum.KeyCode.ButtonR3 then
		if began then
			fire("camera")
		end
	elseif code == Enum.KeyCode.ButtonB then
		local heldSince = padExitAt
		padExitAt = if began then os.clock() else nil
		-- let go before EXIT_HOLD: say how it works instead of doing nothing (only where getting
		-- out is allowed; a hold in a race gets DriveController's own reason). No button letters:
		-- B, Y and A are Circle, Triangle and Cross on a PlayStation controller (the HUD's hint
		-- tag and controls card show the platform's own button pictures). Only a real let-go: a
		-- Cancel (a panel binding B over this mid-press, or the controls unbound as the car is left)
		-- is not a tap.
		local letGo = state == Enum.UserInputState.End and enabled
		if letGo and heldSince and os.clock() - heldSince < EXIT_HOLD and exitShown then
			DriveInput.toast(if options.bike
				then "Press the button shown next to GET OFF"
				elseif options.canFly or options.heli then "Press the jump button to get out"
				else "Hold the button down to get out")
		end
	elseif code == Enum.KeyCode.ButtonA then
		-- A (Jump) gets out of the flying vehicles; in every other vehicle it stays sunk
		if began and (options.canFly or options.heli) then
			fire("exit")
		end
	elseif code == Enum.KeyCode.DPadUp then
		if began then
			fire("flight")
		end
	elseif code == Enum.KeyCode.DPadDown then
		if began then
			fire("reset")
		end
	end
	return Enum.ContextActionResult.Sink
end

local function onMouse(_: string, state: Enum.UserInputState, _io: InputObject): Enum.ContextActionResult
	if state == Enum.UserInputState.Begin then
		freeLook.mouseHeld = true
		UserInputService.MouseBehavior = Enum.MouseBehavior.LockCurrentPosition
	elseif state == Enum.UserInputState.End or state == Enum.UserInputState.Cancel then
		freeLook.mouseHeld = false
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
	return Enum.ContextActionResult.Sink
end

-- Forget every held key / button / stick. Also used when the window loses focus or a TextBox
-- takes the keyboard, since the key-up events then never reach the bindings (stuck throttle).
local function releaseHeld()
	table.clear(keys)
	padThrottle, padBrake, padSteer, padLookX, padLookY = 0, 0, 0, 0, 0
	padHandbrake, padLiftUp, padLiftDown = false, false, false
	padExitAt = nil
	if freeLook.mouseHeld then
		freeLook.mouseHeld = false
		UserInputService.MouseBehavior = Enum.MouseBehavior.Default
	end
end

local function clearDevices()
	releaseHeld()
	shiftUpQueued, shiftDownQueued = false, false
	digitalThrottle, digitalBrake = 0, 0
	FreeLook.reset(freeLook)
	lookFlying = false
	input.throttle, input.brake, input.steer = 0, 0, 0
	input.handbrake, input.hold, input.shiftUp, input.shiftDown = false, false, false, false
	input.pitch, input.lift = 0, 0
	releaseAllTouches()
	-- TILT stays on from drive to drive, but each drive takes its centre from how the phone is
	-- held when it starts (the next DeviceGravityChanged), not from an earlier car
	tiltNeutral = nil
	tiltSteer = 0
end

-- The touch drive controls show on a touch-only device, and on one that also has a keyboard or
-- a gamepad (a touchscreen laptop, a tablet with a controller) only while touch is the input in
-- use, like Roblox's own touch controls (InputDevice: the window getting focus back, typing or the
-- tilt sensors never count as leaving touch).
local function touchActive(): boolean
	if not UserInputService.TouchEnabled then
		return false
	end
	if not (UserInputService.KeyboardEnabled or UserInputService.GamepadEnabled) then
		return true
	end
	return InputDevice.last() == "touch"
end

-- The chat window and its input bar (TextChatService) this module turned off, to turn back on.
local hiddenChatWindow: ChatWindowConfiguration? = nil
local hiddenChatBar: ChatInputBarConfiguration? = nil
local CHAT_POLL = 0.25

-- Whether a screen rect (the chat's, measured below the top-bar inset) overlaps the pedal cluster
-- (this gui ignores the inset).
local function overPedals(ui: TouchUI, pos: Vector2, size: Vector2): boolean
	if size.X <= 0 or size.Y <= 0 then
		return false
	end
	local r = ui.right
	local a, b = r.AbsolutePosition, r.AbsoluteSize
	local y = pos.Y + GuiService:GetGuiInset().Y
	return pos.X < a.X + b.X and pos.X + size.X > a.X and y < a.Y + b.Y and y + size.Y > a.Y
end

local function restoreChat()
	local win, bar = hiddenChatWindow, hiddenChatBar
	hiddenChatWindow, hiddenChatBar = nil, nil
	if win then
		win.Enabled = true
	end
	if bar then
		bar.Enabled = true
	end
end

-- While the touch controls show, an open chat window or input bar over the pedals is turned off
-- (the gas, brake and GEAR + would not take a touch under it; its input bar would bring up the
-- keyboard mid-corner). Bubble chat over heads stays. Back on when the controls go.
local function followChat()
	task.spawn(function()
		while true do
			task.wait(CHAT_POLL)
			local ui = touchUI
			if enabled and ui and ui.gui.Enabled then
				local win = TextChatService:FindFirstChildOfClass("ChatWindowConfiguration")
				local bar = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
				local covered = (win ~= nil and win.Enabled and overPedals(ui, win.AbsolutePosition, win.AbsoluteSize))
					or (bar ~= nil and bar.Enabled and overPedals(ui, bar.AbsolutePosition, bar.AbsoluteSize))
				if covered then
					if win and win.Enabled then
						win.Enabled = false
						hiddenChatWindow = win
					end
					if bar and bar.Enabled then
						bar.Enabled = false
						hiddenChatBar = bar
					end
				end
			elseif hiddenChatWindow or hiddenChatBar then
				restoreChat()
			end
		end
	end)
end

-- Shows or hides the built touch controls while driving; hiding lets go of every held button.
local function showTouch(on: boolean)
	local ui = touchUI
	if not ui or ui.gui.Enabled == on then
		return
	end
	if not on then
		releaseAllTouches()
		restoreChat()
	end
	ui.gui.Enabled = on
	if on then
		layoutTouch()
	end
end

------------------------------------------------------------------------------------------------
-- Public API

local initialised = false

function DriveInput.init()
	if initialised then
		return
	end
	initialised = true
	InputDevice.last() -- starts following the device in use
	if UserInputService.TouchEnabled then
		followChat()
	end
	-- a touchscreen laptop or a tablet with a controller: the touch controls follow the input in use
	UserInputService.LastInputTypeChanged:Connect(function()
		if enabled then
			showTouch(touchActive())
		end
	end)
	UserInputService.WindowFocusReleased:Connect(function()
		if enabled then
			releaseHeld()
			-- leaving the app (or pulling down the notification shade) mid-press can swallow the
			-- touch ends too: a held pedal or steer button would stay down
			releaseAllTouches()
		end
	end)
	-- the Roblox menu (the top-left button) can swallow the key, button and touch ends the same way
	GuiService.MenuOpened:Connect(function()
		if enabled then
			releaseHeld()
			releaseAllTouches()
		end
	end)
	UserInputService.TextBoxFocused:Connect(function()
		if enabled then
			releaseHeld()
		end
	end)
	UserInputService.InputChanged:Connect(function(io: InputObject)
		if not enabled then
			return
		end
		if io.UserInputType == Enum.UserInputType.MouseMovement and freeLook.mouseHeld then
			FreeLook.mouseMoved(freeLook, io.Delta.X, io.Delta.Y)
			return
		end
		local id = FreeLook.buttonOf(freeLook, io)
		if id == "Gas" or id == "Brake" then
			setTouch(id, true, io.Position)
		end
	end)
	UserInputService.InputEnded:Connect(function(io: InputObject)
		local id = FreeLook.liftButton(freeLook, io)
		if id then
			setTouch(id, false, nil)
		end
		FreeLook.touchEnded(freeLook, io) -- TouchEnded below does it too; either may come first
	end)
	-- touch drag-look: a finger that starts on the right half, not on or beside a button or on the
	-- thumbstick. Every touch is noted, so FreeLook can tell a button's press from a slide-in.
	UserInputService.TouchStarted:Connect(function(io: InputObject, processed: boolean)
		if not enabled then
			FreeLook.touchStartedOff(freeLook, io)
			return
		end
		local cam = workspace.CurrentCamera
		local width = if cam then cam.ViewportSize.X else 0
		local p = io.Position
		local near = if processed then nil else nearButton(p.X, p.Y)
		local _, grabbed = FreeLook.touchStarted(freeLook, io, p.X, p.Y, width, processed, near, onThumbstick(p.X, p.Y))
		if grabbed then
			setTouch(grabbed, true, p) -- started just beside a held button
		end
	end)
	UserInputService.TouchMoved:Connect(function(io: InputObject, _processed: boolean)
		local p = io.Position
		FreeLook.touchMoved(freeLook, io, p.X, p.Y) -- every finger, also while not driving
		if not enabled then
			return
		end
		-- a finger on a held button that reaches another held button presses that one instead
		local cur = FreeLook.buttonOf(freeLook, io)
		if cur and FreeLook.SLIDE_BUTTONS[cur] then
			local now = slideButtonAt(p.X, p.Y)
			if now and now ~= cur then
				local prev = FreeLook.slideTo(freeLook, io, now)
				if prev then
					setTouch(prev, false, nil)
					setTouch(now, true, p)
				end
			end
		end
	end)
	UserInputService.TouchEnded:Connect(function(io: InputObject, _processed: boolean)
		FreeLook.touchEnded(freeLook, io)
	end)
	UserInputService.DeviceGravityChanged:Connect(function(g: InputObject)
		if not (enabled and tiltOn) then
			return
		end
		-- roll of the device around the screen normal, relative to how it was held when tilt was
		-- switched on (works in either landscape orientation)
		local p = g.Position
		local angle = math.atan2(p.X, -p.Y)
		local neutral = tiltNeutral
		if neutral == nil then
			tiltNeutral = angle
			neutral = angle
		end
		local d = angle - (neutral :: number)
		d = (d + math.pi) % (2 * math.pi) - math.pi
		tiltSteer = math.clamp(-d / TILT_RANGE, -1, 1)
	end)
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(layoutTouch)
	end
end

function DriveInput.enable(h: Handlers, opts: Options)
	handlers = h
	options = opts
	flyingNow = false -- setMode follows straight after
	exitShown = true
	clearDevices()
	if enabled then
		return
	end
	enabled = true
	ContextActionService:BindActionAtPriority(ACTION_KEYS, onKey, false, PRIORITY, table.unpack(DRIVE_KEYS))
	ContextActionService:BindActionAtPriority(ACTION_PAD, onPad, false, PRIORITY, table.unpack(PAD_KEYS))
	ContextActionService:BindActionAtPriority(ACTION_MOUSE, onMouse, false, PRIORITY, Enum.UserInputType.MouseButton2)
	if UserInputService.TouchEnabled then
		if not touchUI then
			touchUI = buildTouchUI()
		end
		local ui = touchUI :: TouchUI
		layoutTouch()
		ui.gui.Enabled = touchActive()
		ui.fly.Visible = opts.canFly
		local bike = opts.bike == true
		ui.gas.Text = if opts.pedal == true then "PEDAL" else "GAS"
		ui.handbrake.Visible = not bike
		if bike then
			ui.gearUp.Visible = false
			ui.gearDown.Visible = false
		end
		local exitButton = ui.toolbar:FindFirstChild("Exit")
		if exitButton and exitButton:IsA("TextButton") then
			exitButton.Text = if bike then "GET OFF" else "GET OUT"
			exitButton.Visible = exitShown
		end
		if defaultTouchControls == nil then
			defaultTouchControls = GuiService.TouchControlsEnabled
		end
		GuiService.TouchControlsEnabled = false
	end
end

function DriveInput.disable()
	if not enabled then
		return
	end
	enabled = false
	handlers = nil
	ContextActionService:UnbindAction(ACTION_KEYS)
	ContextActionService:UnbindAction(ACTION_PAD)
	ContextActionService:UnbindAction(ACTION_MOUSE)
	clearDevices()
	local ui = touchUI
	if ui then
		ui.gui.Enabled = false
	end
	restoreChat()
	if defaultTouchControls ~= nil then
		GuiService.TouchControlsEnabled = defaultTouchControls
		defaultTouchControls = nil
	end
	local tg = toastGui
	if tg then
		local panel = tg:FindFirstChild("Toast") :: GuiObject?
		if panel then
			toastToken += 1 -- drops any pending hide
			toastHiding = false
			panel.Visible = false
		end
	end
end

function DriveInput.enabled(): boolean
	return enabled
end

-- Whether the touch drive controls are the ones in use (touch-only device, or touch last used):
-- DriveHud keeps the tachometer under the pedals only then.
DriveInput.touchActive = touchActive

-- Touch layout follows the gearbox and flight state (shift buttons become climb/dive).
function DriveInput.setMode(manual: boolean, flying: boolean, canFly: boolean)
	options.canFly = canFly
	flyingNow = flying
	local ui = touchUI
	if not ui then
		return
	end
	ui.fly.Visible = canFly
	-- the helicopter's button says what the keyboard and gamepad card says (it is on its skids
	-- while the rotors spool up, so LAND would be wrong); two lines in the toolbar slot
	ui.fly.Text = if options.heli
		then (if flying then "STOP ROTORS" else "START ROTORS")
		elseif flying then "LAND"
		else "FLY"
	-- the helicopter has a single gear: no GEAR + / GEAR - even with Manual saved
	local shifts = flying or (manual and not options.bike and not options.heli)
	ui.gearUp.Visible = shifts
	ui.gearDown.Visible = shifts
	ui.gearUp.Text = if flying then "CLIMB" else "GEAR +"
	ui.gearDown.Text = if flying then (if options.heli then "DESCEND" else "DIVE") else "GEAR -"
end

-- Whether getting out is allowed now (DriveController: not in a race before the flag, not in
-- flight): the touch GET OUT / GET OFF button only shows while it is.
function DriveInput.setExit(allowed: boolean)
	exitShown = allowed
	local ui = touchUI
	if not ui then
		return
	end
	local exitButton = ui.toolbar:FindFirstChild("Exit")
	if exitButton and exitButton:IsA("GuiObject") then
		exitButton.Visible = allowed
	end
end

-- Look-around yaw offset (radians) from the right stick, a right-mouse drag or a touch drag;
-- 0 = straight.
function DriveInput.look(): number
	if math.abs(padLookX) > 0 then
		return padLookX * math.rad(150)
	end
	return freeLook.yaw
end

-- Look-around pitch offset (radians) from the right stick, a right-mouse drag or a touch drag:
-- > 0 tips the view down (the chase lens swings up over the car), < 0 up; 0 = the rest view.
-- While flying the stick's up/down pitches the car instead, so only a drag moves the view then.
function DriveInput.lookPitch(): number
	if padLookY ~= 0 and not lookFlying then
		return if padLookY > 0 then -padLookY * LOOK_UP else -padLookY * LOOK_DOWN
	end
	return freeLook.pitch
end

local function approach(cur: number, target: number, rate: number, dt: number): number
	local d = target - cur
	local step = rate * dt
	if d > step then
		return cur + step
	elseif d < -step then
		return cur - step
	end
	return target
end

-- Build this frame's input. `speed` is the forward speed in studs/s, `assists` the current level.
-- Edge events (shiftUp/shiftDown) are consumed here, so call it once per simulation frame.
function DriveInput.read(dt: number, speed: number, assists: string, flying: boolean): VehiclePhysics.Input
	if not enabled then
		input.throttle, input.brake, input.steer = 0, 0, 0
		input.handbrake, input.shiftUp, input.shiftDown = false, false, false
		input.pitch, input.lift = 0, 0
		return input
	end
	local frac = math.clamp(math.abs(speed) / math.max(options.vmax, 1), 0, 1)
	lookFlying = flying
	FreeLook.ease(freeLook, dt) -- let go (mouse and touch): swing back to straight ahead

	-- keyboard pedals (arrows pitch the nose while flying)
	local kThrottle = keys[Enum.KeyCode.W] or (not flying and keys[Enum.KeyCode.Up]) or false
	local kBrake = keys[Enum.KeyCode.S] or (not flying and keys[Enum.KeyCode.Down]) or false
	digitalThrottle = approach(digitalThrottle, if kThrottle then 1 else 0, if kThrottle then THROTTLE_UP else THROTTLE_DOWN, dt)
	digitalBrake = approach(digitalBrake, if kBrake then 1 else 0, if kBrake then BRAKE_UP else BRAKE_DOWN, dt)

	local throttle = digitalThrottle
	if padThrottle > TRIGGER_DEADZONE then
		throttle = math.max(throttle, padThrottle)
	end
	if touchThrottle > 0 then
		throttle = math.max(throttle, touchThrottle)
	end
	local brake = digitalBrake
	if padBrake > TRIGGER_DEADZONE then
		brake = math.max(brake, padBrake)
	end
	if touchBrake > 0 then
		brake = math.max(brake, touchBrake)
	end
	input.throttle = math.clamp(throttle, 0, 1)
	input.brake = math.clamp(brake, 0, 1)

	-- steering. VehiclePhysics already narrows the lock with speed (and adds steering help in
	-- Full), so this only smooths: digital steer builds more slowly at speed, which keeps keyboard
	-- and touch drivers from snapping the wheel at 300 km/h; Pro builds at the low-speed rate.
	local rateFrac = if assists == "Pro" then 0 else frac
	local steer = input.steer
	if padSteer ~= 0 then
		steer = approach(steer, padSteer, STEER_ANALOG, dt)
	elseif tiltOn and touchUI ~= nil and touchUI.gui.Enabled then
		-- (while the touch controls are hidden for the keyboard or a gamepad, they steer)
		steer = approach(steer, tiltSteer, STEER_ANALOG, dt)
	else
		local left = keys[Enum.KeyCode.A] or keys[Enum.KeyCode.Left] or touchSteerLeft
		local right = keys[Enum.KeyCode.D] or keys[Enum.KeyCode.Right] or touchSteerRight
		local target = (if right then 1 else 0) - (if left then 1 else 0)
		local building = target ~= 0 and (steer == 0 or math.sign(target) == math.sign(steer)) and math.abs(target) > math.abs(steer)
		local rate = if building then STEER_BUILD_LOW + (STEER_BUILD_HIGH - STEER_BUILD_LOW) * rateFrac else STEER_RETURN
		steer = approach(steer, target, rate, dt)
	end
	input.steer = math.clamp(steer, -1, 1)

	-- a bicycle has no handbrake (and no gear lever, below)
	local spaceBrake = keys[Enum.KeyCode.Space] == true and not (options.canFly or options.heli) -- Space gets out of those
	input.handbrake = not options.bike and (spaceBrake or padHandbrake or touchHandbrake)

	-- shifting (edges) or, in the air, climb/dive and pitch
	if flying then
		input.shiftUp, input.shiftDown = false, false
		local up = keys[Enum.KeyCode.E] or padLiftUp or touchLiftUp
		local down = keys[Enum.KeyCode.Q] or padLiftDown or touchLiftDown
		input.lift = (if up then 1 else 0) - (if down then 1 else 0)
		local pitch = (if keys[Enum.KeyCode.Up] then 1 else 0) - (if keys[Enum.KeyCode.Down] then 1 else 0)
		if padLookY ~= 0 then
			pitch = padLookY
		end
		input.pitch = pitch
	else
		input.shiftUp = shiftUpQueued and not options.bike
		input.shiftDown = shiftDownQueued and not options.bike
		input.lift, input.pitch = 0, 0
	end
	shiftUpQueued, shiftDownQueued = false, false

	-- gamepad: hold B to exit
	local exitAt = padExitAt
	if exitAt and os.clock() - exitAt >= EXIT_HOLD then
		padExitAt = nil
		fire("exit")
	end

	-- touch pedal fill bars
	local ui = touchUI
	if ui and ui.gui.Enabled then
		local g = math.floor(input.throttle * 20 + 0.5)
		local b = math.floor(input.brake * 20 + 0.5)
		-- fill = fraction of the pedal below its label (top 44 px), so it never covers the text
		if g ~= shownGas then
			shownGas = g
			ui.gasFill.Size = UDim2.new(1, -12, g / 20, -FILL_CLEAR * g / 20)
		end
		if b ~= shownBrake then
			shownBrake = b
			ui.brakeFill.Size = UDim2.new(1, -12, b / 20, -FILL_CLEAR * b / 20)
		end
	end
	return input
end

return DriveInput
