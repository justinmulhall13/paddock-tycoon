--!nocheck
-- Driver input on each device (Controllers/DriveInput): the REAL controller, with stand-ins for
-- Kit, the Roblox input services and the gui instances it builds. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/drive_input.luau -a "$(cat src/client/Controllers/DriveInput.luau)"
--
-- Checks:
--   1. A short gamepad B press (B is held to get out) says how to get out instead of doing nothing;
--      a full hold gets out with no toast; nothing is said where getting out is refused.
--   2. The helicopter's touch pad: no GEAR + / GEAR - with Manual saved, and its flight button says
--      START ROTORS / STOP ROTORS like the keyboard and gamepad card (never LAND on the skids).
--   3. TILT keeps no neutral angle from an earlier drive: each drive centres on how the phone is
--      held when it starts.
--   4. The touch drive controls show on a touch-only phone, and on a touchscreen laptop or a tablet
--      with a controller only while touch is the input in use; hidden controls let go of every
--      held button and TILT does not steer then.
--   5. Only touch, keyboard and mouse, and gamepad inputs count: the window getting focus back
--      (Focus), typing (TextInput) and the tilt sensors keep the touch controls up and a held
--      pedal down (Controllers/InputDevice).
--   6. An open chat window or input bar over the pedal cluster is turned off while the touch
--      controls show, and back on when they go; one clear of the pedals stays.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local FreeLook = require("../../src/client/Controllers/FreeLook")
local InputDevice = require("../../src/client/Controllers/InputDevice")

local USAGE = 'luau tools/services/drive_input.luau -a "$(cat src/client/Controllers/DriveInput.luau)"'
local HOOK = "DriveInput._test = { setTouch = setTouch, touchUI = function() return touchUI end }"
local source = SvcLoad.source((...), "DriveInput", USAGE, HOOK)
local C = SvcLoad.checker("drive_input")
local check = C.check
local V3 = Shim.Vector3

------------------------------------------------------------------------------------------------
-- A small gui instance stand-in: properties are plain fields, Parent keeps a child list (for
-- FindFirstChild), events are signals made on first use.

local EVENTS = { InputBegan = true, InputEnded = true, InputChanged = true, MouseButton1Click = true, Activated = true }

local function newInstance(sched, cls)
	local props = { ClassName = cls, Name = cls }
	local children = {}
	local signals = {}
	local inst
	local methods = {}
	function methods.FindFirstChild(_, name)
		for _, c in children do
			if c.Name == name then
				return c
			end
		end
		return nil
	end
	function methods.FindFirstChildOfClass(_, cl)
		for _, c in children do
			if c.ClassName == cl then
				return c
			end
		end
		return nil
	end
	function methods.WaitForChild(self, name)
		local found = methods.FindFirstChild(self, name)
		if found then
			return found
		end
		local made = newInstance(sched, name)
		made.Name = name
		made.Parent = inst
		return made
	end
	function methods.IsA(_, what)
		return what == cls or what == "GuiObject" or what == "GuiBase2d" or what == "Instance"
	end
	function methods.GetPropertyChangedSignal(_, _prop)
		return SvcLoad.signal(sched)
	end
	function methods.GetChildren()
		return table.clone(children)
	end
	inst = setmetatable({}, {
		__index = function(_, k)
			local v = props[k]
			if v ~= nil then
				return v
			end
			local m = methods[k]
			if m then
				return m
			end
			if EVENTS[k] then
				local s = signals[k] or SvcLoad.signal(sched)
				signals[k] = s
				return s
			end
			return nil
		end,
		__newindex = function(_, k, v)
			if k == "Parent" then
				local old = props.Parent
				if old then
					old._remove(inst)
				end
				if v then
					v._add(inst)
				end
			end
			props[k] = v
		end,
	})
	methods._add = function(c)
		table.insert(children, c)
	end
	methods._remove = function(c)
		local i = table.find(children, c)
		if i then
			table.remove(children, i)
		end
	end
	return inst
end

local function fromProps(sched, cls, p)
	local inst = newInstance(sched, cls)
	local parent = nil
	for k, v in p do
		if k == "Parent" then
			parent = v
		else
			inst[k] = v
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local UDim2 = {
	new = function(xs, xo, ys, yo)
		return { X = { Scale = xs or 0, Offset = xo or 0 }, Y = { Scale = ys or 0, Offset = yo or 0 } }
	end,
}
UDim2.fromOffset = function(x, y)
	return UDim2.new(0, x, 0, y)
end
UDim2.fromScale = function(x, y)
	return UDim2.new(x, 0, y, 0)
end
local Vector2 = {
	new = function(x, y)
		return { X = x or 0, Y = y or 0 }
	end,
}
Vector2.zero = Vector2.new(0, 0)

-- Enum.X.Y reads as the string "Y", except the action priorities DriveInput adds to.
local Enum = setmetatable({}, {
	__index = function(_, group)
		if group == "ContextActionPriority" then
			return { Low = { Value = 1000 }, Medium = { Value = 2000 }, High = { Value = 3000 } }
		end
		return setmetatable({}, {
			__index = function(_, k)
				return k
			end,
		})
	end,
})

-- A fresh DriveInput on a device. dev: touch, keyboard, gamepad, accel (booleans), last (the last
-- input type). Returns the module, the device (dev.last can change), the bound actions, the
-- toasts and the exits fired.
local function device(dev)
	local sched = SvcLoad.sched()
	local sig = function()
		return SvcLoad.signal(sched)
	end
	local uis = {
		TouchEnabled = dev.touch == true,
		KeyboardEnabled = dev.keyboard == true,
		GamepadEnabled = dev.gamepad == true,
		AccelerometerEnabled = dev.accel == true,
		MouseBehavior = "Default",
		GetLastInputType = function()
			return { Name = dev.last }
		end,
		GetFocusedTextBox = function()
			return nil
		end,
		WindowFocusReleased = sig(),
		TextBoxFocused = sig(),
		InputChanged = sig(),
		InputEnded = sig(),
		TouchStarted = sig(),
		TouchMoved = sig(),
		TouchEnded = sig(),
		DeviceGravityChanged = sig(),
		LastInputTypeChanged = sig(),
	}
	local actions = {}
	local cas = {
		BindActionAtPriority = function(_, name, fn)
			actions[name] = fn
		end,
		UnbindAction = function(_, name)
			actions[name] = nil
		end,
	}
	local playerGui = newInstance(sched, "PlayerGui")
	playerGui.Name = "PlayerGui"
	local player = newInstance(sched, "Player")
	playerGui.Parent = player
	local any = setmetatable({}, {
		__index = function()
			return "any"
		end,
	})
	local Kit = {
		Colors = any,
		Fonts = any,
		accent = "accent",
		corner = function() end,
		padding = function() end,
		stroke = function(parent)
			local s = newInstance(sched, "UIStroke")
			s.Parent = parent
			return s
		end,
		list = function(parent)
			local l = newInstance(sched, "UIListLayout")
			l.Parent = parent
			return l
		end,
		panel = function(p)
			return fromProps(sched, "Frame", p)
		end,
		text = function(p)
			return fromProps(sched, "TextLabel", p)
		end,
	}
	local camera = { ViewportSize = Vector2.new(844, 390), GetPropertyChangedSignal = sig }
	-- the real InputDevice's rule over this device's last input type (its last() reads Roblox)
	local current = nil
	local inputDevice = {
		kind = InputDevice.kind,
		step = InputDevice.step,
		last = function()
			current = InputDevice.step(current, dev.last)
			return current
		end,
	}
	-- TextChatService's window and input bar: closed (no size) until a test opens them
	local chatWindow = { Enabled = true, AbsolutePosition = Vector2.new(0, 0), AbsoluteSize = Vector2.new(0, 0) }
	local chatBar = { Enabled = true, AbsolutePosition = Vector2.new(0, 0), AbsoluteSize = Vector2.new(0, 0) }
	local textChat = {
		FindFirstChildOfClass = function(_, cls)
			if cls == "ChatWindowConfiguration" then
				return chatWindow
			elseif cls == "ChatInputBarConfiguration" then
				return chatBar
			end
			return nil
		end,
	}
	local DriveInput, env = SvcLoad.load(source, "DriveInput", {
		sched = sched,
		stubs = {
			["Shared.Vehicle.VehiclePhysics"] = {},
			[".UI.Kit"] = Kit,
			["Services.FreeLook"] = FreeLook,
			["Services.InputDevice"] = inputDevice,
		},
		services = {
			ContextActionService = cas,
			UserInputService = uis,
			GuiService = {
				TouchControlsEnabled = true,
				MenuOpened = sig(),
				GetGuiInset = function()
					return Vector2.new(0, 36), Vector2.new(0, 0)
				end,
			},
			TextChatService = textChat,
			TweenService = {
				Create = function()
					return { Play = function() end, Completed = sig() }
				end,
			},
			Players = { LocalPlayer = player },
		},
		globals = {
			Enum = Enum,
			UDim2 = UDim2,
			Vector2 = Vector2,
			Vector3 = V3,
			TweenInfo = { new = function() return {} end },
			Instance = {
				new = function(cls)
					return newInstance(sched, cls)
				end,
			},
			workspace = { CurrentCamera = camera },
		},
	})
	local toasts, exits = {}, { n = 0 }
	DriveInput.toast = function(text)
		table.insert(toasts, text)
	end
	DriveInput.init()
	local function handlers()
		local nop = function() end
		return {
			camera = nop,
			reset = nop,
			assists = nop,
			gearbox = nop,
			flight = nop,
			exit = function()
				exits.n += 1
			end,
		}
	end
	return {
		DI = DriveInput,
		env = env,
		sched = sched,
		uis = uis,
		dev = dev,
		actions = actions,
		toasts = toasts,
		exits = exits,
		handlers = handlers,
		chatWindow = chatWindow,
		chatBar = chatBar,
	}
end

local CAR = { vmax = 90, canFly = false }
local BIKE = { vmax = 15, canFly = false, bike = true }
local HELI = { vmax = 60, canFly = true, heli = true }
local AERO = { vmax = 120, canFly = true }

-- loosely, so a missing function fails rather than crashes
local function touchActive(t)
	local f = t.DI.touchActive
	return if f then f() else "missing"
end

local function pad(t, code, state)
	t.actions.PaddockDrivePad("PaddockDrivePad", state, { KeyCode = code, Position = V3.new(0, 0, 0) })
end

local function key(t, code, state)
	t.actions.PaddockDriveKeys("PaddockDriveKeys", state, { KeyCode = code })
end

------------------------------------------------------------------------------------------------
-- 1. gamepad B: a tap says to hold it, a hold gets out

do
	local t = device({ keyboard = true, gamepad = true, last = "Gamepad1" })
	t.DI.enable(t.handlers(), table.clone(CAR))
	t.DI.setMode(false, false, false)
	t.DI.setExit(true)
	pad(t, "ButtonB", "Begin")
	t.sched.advance(0.2)
	t.DI.read(0.2, 0, "Standard", false)
	pad(t, "ButtonB", "End")
	check(
		#t.toasts == 1 and t.toasts[1] == "Hold the button down to get out",
		"car, B tapped: one 'Hold the button down to get out' toast, got %q",
		table.concat(t.toasts, " | ")
	)
	check(t.exits.n == 0, "car, B tapped: no exit, got %d", t.exits.n)

	-- held past EXIT_HOLD: out, no toast
	table.clear(t.toasts)
	pad(t, "ButtonB", "Begin")
	t.sched.advance(0.7)
	t.DI.read(0.7, 0, "Standard", false)
	pad(t, "ButtonB", "End")
	check(t.exits.n == 1, "car, B held 0.7 seconds: one exit, got %d", t.exits.n)
	check(#t.toasts == 0, "car, B held: no toast, got %q", table.concat(t.toasts, " | "))

	-- getting out refused (a race before the flag): a tap says nothing
	table.clear(t.toasts)
	t.DI.setExit(false)
	pad(t, "ButtonB", "Begin")
	t.sched.advance(0.1)
	pad(t, "ButtonB", "End")
	check(#t.toasts == 0, "car, exit refused: no toast, got %q", table.concat(t.toasts, " | "))

	-- a B End with no Begin (a panel took the press and closed): nothing
	t.DI.setExit(true)
	pad(t, "ButtonB", "End")
	check(#t.toasts == 0, "B released without a press: no toast, got %q", table.concat(t.toasts, " | "))

	-- a press cancelled (a popup binding B over the drive keys mid-press): not a tap, nothing
	pad(t, "ButtonB", "Begin")
	t.sched.advance(0.1)
	pad(t, "ButtonB", "Cancel")
	check(#t.toasts == 0, "B press cancelled: no toast, got %q", table.concat(t.toasts, " | "))
	t.DI.disable()

	-- a bike gets off with Y (shown on the GET OFF tag), the flyers with A (jump)
	t.DI.enable(t.handlers(), table.clone(BIKE))
	t.DI.setExit(true)
	pad(t, "ButtonB", "Begin")
	t.sched.advance(0.1)
	pad(t, "ButtonB", "End")
	check(
		t.toasts[#t.toasts] == "Press the button shown next to GET OFF",
		"bike, B tapped: 'Press the button shown next to GET OFF', got %q",
		tostring(t.toasts[#t.toasts])
	)
	t.DI.disable()
	t.DI.enable(t.handlers(), table.clone(HELI))
	t.DI.setMode(false, false, true)
	t.DI.setExit(true)
	pad(t, "ButtonB", "Begin")
	t.sched.advance(0.1)
	pad(t, "ButtonB", "End")
	check(
		t.toasts[#t.toasts] == "Press the jump button to get out",
		"helicopter, B tapped: 'Press the jump button to get out', got %q",
		tostring(t.toasts[#t.toasts])
	)
	t.DI.disable()
	for _, text in t.toasts do
		check(not string.find(text, "[^%w%s]"), "plain words only: %q", text)
		-- Xbox letters are Circle, Triangle and Cross on a PlayStation controller
		check(not string.find(text, "%f[%w][ABXY]%f[%W]"), "no gamepad button letters: %q", text)
	end
end

------------------------------------------------------------------------------------------------
-- 2. the helicopter's touch pad

do
	local t = device({ touch = true, last = "Touch" })
	t.DI.enable(t.handlers(), table.clone(HELI))
	local ui = t.DI._test.touchUI()
	check(ui ~= nil, "phone: the touch pad is built")
	-- Manual saved (Standard assists): rotors off on the skids
	t.DI.setMode(true, false, true)
	check(ui.gearUp.Visible == false and ui.gearDown.Visible == false, "helicopter, Manual, rotors off: no GEAR + / GEAR -")
	check(ui.fly.Visible == true and ui.fly.Text == "START ROTORS", "helicopter, rotors off: the button says START ROTORS, got %q", tostring(ui.fly.Text))
	check(ui.fly.TextWrapped == true, "helicopter: the flight button wraps onto two lines")
	-- rotors on (Flying, still on the skids while they spool)
	t.DI.setMode(true, true, true)
	check(ui.fly.Text == "STOP ROTORS", "helicopter, rotors on: the button says STOP ROTORS, got %q", tostring(ui.fly.Text))
	check(ui.gearUp.Visible and ui.gearUp.Text == "CLIMB" and ui.gearDown.Text == "DESCEND", "helicopter, rotors on: CLIMB / DESCEND")
	t.DI.disable()

	-- a car with Manual keeps its gear buttons; the Aero-Formula keeps FLY / LAND
	t.DI.enable(t.handlers(), table.clone(CAR))
	t.DI.setMode(true, false, false)
	check(ui.gearUp.Visible and ui.gearUp.Text == "GEAR +", "car, Manual: GEAR + shows")
	t.DI.setMode(false, false, false)
	check(not ui.gearUp.Visible, "car, Automatic: no GEAR +")
	t.DI.disable()
	t.DI.enable(t.handlers(), table.clone(AERO))
	t.DI.setMode(false, false, true)
	check(ui.fly.Text == "FLY", "Aero-Formula on the ground: FLY, got %q", tostring(ui.fly.Text))
	t.DI.setMode(false, true, true)
	check(ui.fly.Text == "LAND", "Aero-Formula flying: LAND, got %q", tostring(ui.fly.Text))
	t.DI.disable()
end

------------------------------------------------------------------------------------------------
-- 3. TILT: each drive takes its own centre

local function gravity(t, roll)
	t.uis.DeviceGravityChanged._fire({ Position = V3.new(math.sin(roll), -math.cos(roll), 0) })
end

do
	local t = device({ touch = true, accel = true, last = "Touch" })
	t.DI.enable(t.handlers(), table.clone(CAR))
	t.DI.setMode(false, false, false)
	t.DI._test.setTouch("Tilt", true)
	t.DI._test.setTouch("Tilt", false)
	gravity(t, math.rad(12)) -- switched on held a little tilted: that is this drive's centre
	local steer = t.DI.read(1, 0, "Standard", false).steer
	check(math.abs(steer) < 1e-6, "tilt: the first reading is the centre, steer %.3f", steer)
	t.DI.disable()

	-- the next car, phone held level: straight ahead, not 12 degrees off
	t.DI.enable(t.handlers(), table.clone(CAR))
	t.DI.setMode(false, false, false)
	gravity(t, 0)
	steer = t.DI.read(1, 0, "Standard", false).steer
	check(math.abs(steer) < 1e-6, "tilt, next drive held level: steer 0, got %.3f (the old drive's centre)", steer)
	gravity(t, math.rad(-10))
	steer = t.DI.read(1, 0, "Standard", false).steer
	check(steer > 0.1, "tilt, next drive: tilting still steers, got %.3f", steer)
	t.DI.disable()
end

------------------------------------------------------------------------------------------------
-- 4. touch controls follow the input in use

do
	-- a phone: always shown (its last input can be anything before the first tap)
	local t = device({ touch = true, last = "None" })
	t.DI.enable(t.handlers(), table.clone(CAR))
	local ui = t.DI._test.touchUI()
	check(ui.gui.Enabled == true, "phone: the touch controls show")
	t.DI.disable()
	check(ui.gui.Enabled == false, "phone: hidden after getting out")
end

do
	-- a touchscreen laptop driven with the keyboard
	local dev = { touch = true, keyboard = true, accel = true, last = "Keyboard" }
	local t = device(dev)
	t.DI.enable(t.handlers(), table.clone(CAR))
	local ui = t.DI._test.touchUI()
	check(ui ~= nil, "touch laptop: the touch pad is built")
	check(ui.gui.Enabled == false, "touch laptop on the keyboard: no touch controls over the screen")
	check(touchActive(t) == false, "touch laptop on the keyboard: touchActive is false")
	-- a tap on the screen brings them up
	dev.last = "Touch"
	t.uis.LastInputTypeChanged._fire("Touch")
	check(ui.gui.Enabled == true, "touch laptop, touched: the touch controls show")
	check(touchActive(t) == true, "touch laptop, touched: touchActive is true")
	-- GAS held, then back to the keyboard: hidden, and the pedal is let go
	t.DI._test.setTouch("Gas", true)
	check(t.DI.read(1 / 60, 0, "Standard", false).throttle > 0.4, "touch laptop: GAS pressed gives throttle")
	dev.last = "Keyboard"
	t.uis.LastInputTypeChanged._fire("Keyboard")
	check(ui.gui.Enabled == false, "touch laptop, keyboard again: the touch controls hide")
	local throttle = t.DI.read(1 / 60, 0, "Standard", false).throttle
	check(throttle < 0.2, "touch laptop: hiding the touch controls lets go of GAS, throttle %.2f", throttle)
	-- TILT left on does not steer while the keyboard drives
	dev.last = "Touch"
	t.uis.LastInputTypeChanged._fire("Touch")
	t.DI._test.setTouch("Tilt", true)
	gravity(t, 0)
	gravity(t, math.rad(20))
	dev.last = "Keyboard"
	t.uis.LastInputTypeChanged._fire("Keyboard")
	key(t, "D", "Begin")
	local steer = 0
	for _ = 1, 60 do
		steer = t.DI.read(1 / 60, 0, "Standard", false).steer
	end
	check(steer > 0.5, "touch laptop, TILT on but the keyboard drives: D steers right, got %.2f", steer)
	key(t, "D", "End")
	t.DI.disable()
end

do
	-- a tablet with a controller
	local dev = { touch = true, gamepad = true, last = "Gamepad1" }
	local t = device(dev)
	t.DI.enable(t.handlers(), table.clone(CAR))
	local ui = t.DI._test.touchUI()
	check(ui.gui.Enabled == false, "tablet on a gamepad: no touch controls")
	dev.last = "Touch"
	t.uis.LastInputTypeChanged._fire("Touch")
	check(ui.gui.Enabled == true, "tablet, touched: the touch controls show")
	t.DI.disable()
	-- not driving: an input change shows nothing
	dev.last = "Touch"
	t.uis.LastInputTypeChanged._fire("Touch")
	check(ui.gui.Enabled == false, "tablet, not driving: no touch controls")
end

do
	-- a PC with no touch screen: nothing built
	local t = device({ keyboard = true, last = "Keyboard" })
	t.DI.enable(t.handlers(), table.clone(CAR))
	check(t.DI._test.touchUI() == nil, "PC: no touch pad")
	check(touchActive(t) == false, "PC: touchActive is false")
	t.DI.disable()
end

------------------------------------------------------------------------------------------------
-- 5. focus, typing and the tilt sensors are not a device change

do
	local dev = { touch = true, keyboard = true, accel = true, last = "Touch" }
	local t = device(dev)
	t.DI.enable(t.handlers(), table.clone(CAR))
	local ui = t.DI._test.touchUI()
	check(ui.gui.Enabled == true, "touch laptop, touched: the touch controls show")
	t.DI._test.setTouch("Gas", true)
	for _, other in { "Focus", "TextInput", "Accelerometer", "Gyro" } do
		dev.last = other
		t.uis.LastInputTypeChanged._fire(other)
		check(ui.gui.Enabled == true, "touch laptop, then %s: the touch controls stay", other)
		check(touchActive(t) == true, "touch laptop, then %s: touchActive stays true", other)
	end
	local throttle = t.DI.read(1 / 60, 0, "Standard", false).throttle
	check(throttle > 0.4, "touch laptop, alt-tab and back: GAS is still held, throttle %.2f", throttle)
	-- the mouse is a real switch
	dev.last = "MouseMovement"
	t.uis.LastInputTypeChanged._fire("MouseMovement")
	check(ui.gui.Enabled == false, "touch laptop, mouse moved: the touch controls hide")
	t.DI.disable()
end

------------------------------------------------------------------------------------------------
-- 6. the chat window over the pedals

local function setRect(o, x, y, w, h)
	o.AbsolutePosition = Vector2.new(x, y)
	o.AbsoluteSize = Vector2.new(w, h)
end

do
	local dev = { touch = true, keyboard = true, last = "Touch" }
	local t = device(dev)
	t.DI.enable(t.handlers(), table.clone(CAR))
	local ui = t.DI._test.touchUI()
	-- an 844 x 390 phone: the pedal cluster at its 0.62 scale, 99 to 242 px down the right side
	setRect(ui.right, 602, 99, 218, 143)
	t.sched.advance(0.6)
	check(t.chatWindow.Enabled and t.chatBar.Enabled, "chat closed: left alone")
	-- open top right below the 36 px top bar: the window to 164 px, its input bar to 208 px
	setRect(t.chatWindow, 480, 8, 356, 120)
	setRect(t.chatBar, 480, 132, 356, 40)
	t.sched.advance(0.6)
	check(not t.chatWindow.Enabled and not t.chatBar.Enabled, "chat open over GAS and GEAR +: turned off while driving")
	-- back to the keyboard: the pedals hide, the chat comes back
	dev.last = "Keyboard"
	t.uis.LastInputTypeChanged._fire("Keyboard")
	check(t.chatWindow.Enabled and t.chatBar.Enabled, "touch controls hidden: the chat is back")
	dev.last = "Touch"
	t.uis.LastInputTypeChanged._fire("Touch")
	t.sched.advance(0.6)
	check(not t.chatWindow.Enabled, "touched again: off again")
	t.DI.disable()
	check(t.chatWindow.Enabled and t.chatBar.Enabled, "out of the car: the chat is back")
	-- a short chat window clear of the pedals stays open
	t.DI.enable(t.handlers(), table.clone(CAR))
	setRect(ui.right, 602, 99, 218, 143)
	setRect(t.chatWindow, 480, 0, 356, 50) -- 36 to 86 px
	setRect(t.chatBar, 0, 0, 0, 0)
	t.sched.advance(0.6)
	check(t.chatWindow.Enabled, "chat clear of the pedals: stays open")
	t.DI.disable()
end

C.finish()
