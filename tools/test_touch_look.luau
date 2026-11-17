--!strict
-- Drive free-look and touch-routing checks with mocked input events.
-- Run: luau tools/test_touch_look.luau   (from the repo root). Errors when a check fails.
--
-- src/client/Controllers/FreeLook.luau holds the free-look offset (mouse and touch) and who owns
-- each finger (a drive button or the drag-look). DriveInput wires it to Roblox like the `Screen`
-- mock below: UserInputService.TouchStarted / TouchMoved / TouchEnded / InputEnded, and each drive
-- button's InputBegan, which DriveInput turns into setTouch(id, down). The mock hit-tests a phone
-- layout (844 x 390, the touch UI at its 0.62 scale), marks a touch that starts on a button as
-- gameProcessedEvent and fires the button's InputBegan before or after TouchStarted (Roblox gives
-- no order). On a slide it can also fire InputBegan on the button the finger reaches, before or
-- after TouchMoved (whether Roblox does is not known). With `deferred` the handlers run only at
-- flush(), in the order their events fired, and read the touch's live position, as with
-- Workspace.SignalBehavior Deferred. Every press is counted, so a stray GET OFF shows up as an
-- extra exit.
local FreeLook = require("../src/client/Controllers/FreeLook")

local failures = 0
local function check(ok: boolean, msg: string)
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end

local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

------------------------------------------------------------------------------------------------
-- Mock screen

type Rect = { id: string, x: number, y: number, w: number, h: number, car: boolean? }
type Touch = { name: string, x: number, y: number } -- stands in for the InputObject; x, y is its live Position

local W = 844 -- by 390
local MARGIN = FreeLook.GRAB_MARGIN * 0.62 -- DriveInput scales it with the layout
local SLOP = FreeLook.LOOK_SLOP
local YAW = FreeLook.TOUCH_YAW_RATE
local PITCH = FreeLook.TOUCH_PITCH_RATE

-- DriveInput's layout on this screen (design px x 0.62, rounded): steering bottom left, pedals
-- on the right above the tachometer, the toolbar at the bottom centre (bike: no FLY, no TILT)
local BUTTONS: { Rect } = {
	{ id = "SteerLeft", x = 28, y = 278, w = 84, h = 84 },
	{ id = "SteerRight", x = 122, y = 278, w = 84, h = 84 },
	{ id = "Gas", x = 752, y = 112, w = 68, h = 130 },
	{ id = "Brake", x = 675, y = 149, w = 68, h = 93 },
	{ id = "Camera", x = 340, y = 351, w = 46, h = 25 },
	{ id = "Reset", x = 391, y = 351, w = 46, h = 25 },
	{ id = "Exit", x = 442, y = 351, w = 46, h = 25 }, -- GET OFF on a bike: on the drag-look half
	-- a car's extras (its toolbar then has more buttons and shifts; the car checks keep off it)
	{ id = "Handbrake", x = 607, y = 205, w = 59, h = 37, car = true },
	{ id = "GearUp", x = 675, y = 110, w = 68, h = 31, car = true },
	{ id = "GearDown", x = 607, y = 166, w = 59, h = 31, car = true },
}
local THUMBSTICK: Rect = { id = "Thumbstick", x = 0, y = 130, w = 338, h = 260 } -- on-foot only

type Screen = {
	look: FreeLook.State,
	held: { [string]: boolean }, -- buttons DriveInput holds down (setTouch true / false)
	fired: { [string]: number }, -- presses of each button
	driving: boolean, -- the drive screen is up (DriveInput enabled)
	car: boolean, -- the car layout's extra buttons are on screen
	thumbstick: boolean, -- the default touch controls are on screen
	buttonFirst: boolean, -- a button's InputBegan fires before TouchStarted
	slideBegins: boolean, -- a finger reaching a button fires its InputBegan
	slideFirst: boolean, -- and that fires before TouchMoved
	deferred: boolean, -- handlers wait for flush()
	queue: { () -> () },
}

local function newScreen(): Screen
	return {
		look = FreeLook.new(),
		held = {},
		fired = {},
		driving = true,
		car = false,
		thumbstick = false,
		buttonFirst = false,
		slideBegins = false,
		slideFirst = false,
		deferred = false,
		queue = {},
	}
end

local function hit(r: Rect, x: number, y: number): boolean
	return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

local function shown(sc: Screen, r: Rect): boolean
	return sc.driving and (sc.car or not r.car)
end

-- the GuiButton under a point, which takes the touch (gameProcessedEvent)
local function buttonAt(sc: Screen, x: number, y: number): string?
	for _, r in BUTTONS do
		if shown(sc, r) and hit(r, x, y) then
			return r.id
		end
	end
	return nil
end

-- DriveInput.nearButton
local function nearButton(sc: Screen, x: number, y: number): string?
	local best, bestDistance = nil, math.huge
	for _, r in BUTTONS do
		if shown(sc, r) then
			local d = FreeLook.distance(x, y, r.x, r.y, r.w, r.h)
			if d <= MARGIN and d < bestDistance then
				best, bestDistance = r.id, d
			end
		end
	end
	return best
end

-- DriveInput.slideButtonAt
local function slideButtonAt(sc: Screen, x: number, y: number): string?
	local id = buttonAt(sc, x, y)
	return if id and FreeLook.SLIDE_BUTTONS[id] then id else nil
end

-- DriveInput.setTouch, reduced to what the checks read
local function setTouch(sc: Screen, id: string, down: boolean)
	if down then
		sc.fired[id] = (sc.fired[id] or 0) + 1
	end
	sc.held[id] = down
end

-- DriveInput's handlers --------------------------------------------------------------------

local function onButtonBegan(sc: Screen, t: Touch, id: string) -- hookButton
	if not sc.driving then
		return
	end
	local ok, prev = FreeLook.pressButton(sc.look, t, id)
	if prev then
		setTouch(sc, prev, false)
	end
	if ok then
		setTouch(sc, id, true)
	end
end

local function onTouchStarted(sc: Screen, t: Touch, processed: boolean)
	if not sc.driving then
		FreeLook.touchStartedOff(sc.look, t)
		return
	end
	local nearId = if processed then nil else nearButton(sc, t.x, t.y)
	local onStick = sc.thumbstick and hit(THUMBSTICK, t.x, t.y)
	local _, grabbed = FreeLook.touchStarted(sc.look, t, t.x, t.y, W, processed, nearId, onStick)
	if grabbed then
		setTouch(sc, grabbed, true)
	end
end

local function onTouchMoved(sc: Screen, t: Touch)
	FreeLook.touchMoved(sc.look, t, t.x, t.y)
	if not sc.driving then
		return
	end
	local cur = FreeLook.buttonOf(sc.look, t)
	if cur and FreeLook.SLIDE_BUTTONS[cur] then
		local now = slideButtonAt(sc, t.x, t.y)
		if now and now ~= cur then
			local prev = FreeLook.slideTo(sc.look, t, now)
			if prev then
				setTouch(sc, prev, false)
				setTouch(sc, now, true)
			end
		end
	end
end

local function onInputEnded(sc: Screen, t: Touch)
	local id = FreeLook.liftButton(sc.look, t)
	if id then
		setTouch(sc, id, false)
	end
	FreeLook.touchEnded(sc.look, t)
end

-- releaseAllTouches (focus lost, the Roblox menu opened, a drive starting or ending)
local function releaseAll(sc: Screen)
	for _, id in FreeLook.releaseTouches(sc.look) do
		setTouch(sc, id, false)
	end
end

-- The engine's events -----------------------------------------------------------------------

local function fire(sc: Screen, handler: () -> ())
	if sc.deferred then
		table.insert(sc.queue, handler)
	else
		handler()
	end
end

-- run the queued handlers in the order their events fired
local function flush(sc: Screen)
	local q = sc.queue
	sc.queue = {}
	for _, handler in q do
		handler()
	end
end

local function down(sc: Screen, name: string, x: number, y: number, processed: boolean?): Touch
	local t: Touch = { name = name, x = x, y = y }
	local id = buttonAt(sc, x, y)
	local gp = processed == true or id ~= nil
	local function began()
		if id then
			onButtonBegan(sc, t, id)
		end
	end
	if sc.buttonFirst then
		fire(sc, began)
	end
	fire(sc, function()
		onTouchStarted(sc, t, gp)
	end)
	if not sc.buttonFirst then
		fire(sc, began)
	end
	return t
end

local function move(sc: Screen, t: Touch, x: number, y: number)
	local was = buttonAt(sc, t.x, t.y)
	t.x, t.y = x, y
	local now = buttonAt(sc, x, y)
	local slide = sc.slideBegins and now ~= nil and now ~= was
	local function slidIn()
		if slide and now then
			onButtonBegan(sc, t, now)
		end
	end
	if sc.slideFirst then
		fire(sc, slidIn)
	end
	fire(sc, function()
		onTouchMoved(sc, t)
	end)
	if not sc.slideFirst then
		fire(sc, slidIn)
	end
end

local function up(sc: Screen, t: Touch, touchEndedFirst: boolean?)
	local function inputEnded()
		onInputEnded(sc, t)
	end
	local function touchEnded()
		FreeLook.touchEnded(sc.look, t)
	end
	if touchEndedFirst then
		fire(sc, touchEnded)
		fire(sc, inputEnded)
	else
		fire(sc, inputEnded)
		fire(sc, touchEnded)
	end
end

local function frames(sc: Screen, n: number, dt: number)
	for _ = 1, n do
		FreeLook.ease(sc.look, dt)
	end
end

------------------------------------------------------------------------------------------------
-- 1. A drag on the right half swings the view, like the mouse, and stays while held

do
	local sc = newScreen()
	local t = down(sc, "look", 600, 200)
	check(FreeLook.owns(sc.look, t), "a touch on open screen on the right half is the look finger")
	move(sc, t, 700, 200)
	check(near(sc.look.yaw, (100 - SLOP) * YAW), "100 px right turns the view right, less the slop " .. sc.look.yaw)
	check(sc.look.yaw > 0, "dragging right looks right (DriveInput.look > 0), the mouse's sign")
	move(sc, t, 700, 230)
	check(near(sc.look.pitch, 30 * PITCH), "30 px down tips the view down " .. sc.look.pitch)
	-- the finger wanders onto the left half and over the tachometer: still the look finger
	move(sc, t, 300, 230)
	check(near(sc.look.yaw, (-300 - SLOP) * YAW), "the look finger keeps looking on the left half")
	move(sc, t, 700, 230)
	local yaw, pitch = sc.look.yaw, sc.look.pitch
	frames(sc, 60, 1 / 60)
	check(sc.look.yaw == yaw and sc.look.pitch == pitch, "a held finger holds the look (no ease)")
	check(FreeLook.held(sc.look), "held while the finger is down")

	-- 2. let go: eases back at the desktop rate
	up(sc, t)
	check(not FreeLook.held(sc.look), "let go when the finger lifts")
	frames(sc, 12, 1 / 60) -- 0.2 s
	check(near(sc.look.yaw, yaw * math.exp(-5 * 0.2), 1e-9), "eases back at exp(-5 t) " .. sc.look.yaw)
	frames(sc, 108, 1 / 60) -- 2 s in all
	check(sc.look.yaw == 0 and sc.look.pitch == 0, "back to straight ahead after 2 s")
end

-- a resting thumb neither turns nor holds the view; past LOOK_SLOP the view follows without a jump
do
	local sc = newScreen()
	sc.look.yaw = 0.5 -- an earlier look still easing back
	local t = down(sc, "rest", 600, 200)
	move(sc, t, 603, 204) -- 5 px of wobble
	move(sc, t, 597, 197)
	check(near(sc.look.yaw, 0.5) and sc.look.pitch == 0, "a thumb moving under LOOK_SLOP does not turn the view")
	check(not FreeLook.held(sc.look), "and does not hold it")
	frames(sc, 12, 1 / 60)
	check(sc.look.yaw < 0.5, "so the view eases back under a resting thumb")
	-- a second finger takes over from a look finger that never started moving
	local t2 = down(sc, "second", 650, 150)
	check(FreeLook.owns(sc.look, t2) and not FreeLook.owns(sc.look, t), "a new finger takes over from a resting one")
	local yaw = sc.look.yaw
	move(sc, t, 700, 204)
	check(sc.look.yaw == yaw, "the replaced finger no longer turns the view")
	move(sc, t2, 650, 156) -- 6 px
	check(sc.look.yaw == yaw and sc.look.pitch == 0, "6 px does nothing")
	move(sc, t2, 650, 170) -- 20 px from the start
	check(near(sc.look.pitch, (20 - SLOP) * PITCH), "past LOOK_SLOP the view follows from the slop circle " .. sc.look.pitch)
	check(FreeLook.held(sc.look), "and the finger holds it")
	local t3 = down(sc, "third", 700, 120)
	check(not FreeLook.owns(sc.look, t3), "a finger that is looking is not taken over")
	up(sc, t3)
	up(sc, t2)
	up(sc, t)
	check(not FreeLook.held(sc.look), "all lifted")
end

-- the mouse and touch share the ease: the same offset decays identically
do
	local a, b = FreeLook.new(), FreeLook.new()
	a.mouseHeld = true
	FreeLook.mouseMoved(a, 150, 30)
	a.mouseHeld = false
	FreeLook.touchStarted(b, "f", 500, 100, W, false, nil, false)
	FreeLook.touchMoved(b, "f", 500 + SLOP, 100) -- exactly the slop: the look starts here
	check(b.yaw == 0 and FreeLook.held(b), "the look starts at the slop circle without moving the view")
	FreeLook.touchMoved(b, "f", 500 + SLOP + 150 * FreeLook.MOUSE_RATE / YAW, 100 + 30 * FreeLook.MOUSE_RATE / PITCH)
	FreeLook.touchEnded(b, "f")
	check(near(a.yaw, b.yaw, 1e-9) and near(a.pitch, b.pitch, 1e-9), "mouse and touch set up the same offset")
	for _ = 1, 30 do
		FreeLook.ease(a, 1 / 45)
		FreeLook.ease(b, 1 / 45)
		check(near(a.yaw, b.yaw, 1e-9) and near(a.pitch, b.pitch, 1e-9), "mouse and touch ease back alike")
	end
	local m = FreeLook.new()
	FreeLook.mouseMoved(m, 200, 50)
	check(m.yaw == 0 and m.pitch == 0, "mouse movement without the right button does nothing")
end

-- limits
do
	local s = FreeLook.new()
	FreeLook.touchStarted(s, "f", 430, 10, W, false, nil, false)
	FreeLook.touchMoved(s, "f", 430 + 2000, 10 + 2000)
	check(near(s.yaw, math.pi) and near(s.pitch, FreeLook.LOOK_DOWN), "yaw stops at straight back, pitch at 45 degrees down")
	FreeLook.touchMoved(s, "f", 430 - 4000, 10 - 4000)
	check(near(s.yaw, -math.pi) and near(s.pitch, -FreeLook.LOOK_UP), "and the other way: 20 degrees up")
end

------------------------------------------------------------------------------------------------
-- 3. Touches that never look

do
	local sc = newScreen()
	local t = down(sc, "left", 300, 150)
	move(sc, t, 400, 150)
	check(not FreeLook.owns(sc.look, t) and sc.look.yaw == 0, "a touch on the left half (steering side) never looks")
	up(sc, t)

	local g = down(sc, "gui", 600, 60, true)
	move(sc, g, 700, 60)
	check(sc.look.yaw == 0, "a touch a GUI element took (gameProcessedEvent) never looks")
	up(sc, g)

	sc.thumbstick = true
	local th = down(sc, "stick", 330, 200)
	check(not FreeLook.owns(sc.look, th), "a touch on the thumbstick never looks")
	up(sc, th)
	sc.thumbstick = false

	-- whatever DriveInput's hit test blocks never looks, even on the right half
	check(not FreeLook.touchStarted(sc.look, "blocked", 600, 200, W, false, nil, true), "a blocked touch on the right half never looks")
	check(FreeLook.touchStarted(sc.look, "open", 600, 200, W, false, nil, false), "the same spot unblocked looks")
	FreeLook.touchEnded(sc.look, "open")
	check(FreeLook.touchStarted(sc.look, "edge", W / 2, 200, W, false, nil, false), "the middle line counts as the right half")
	FreeLook.touchEnded(sc.look, "edge")
end

-- a pedal: pressed, never the look, in either event order
for _, first in { false, true } do
	local sc = newScreen()
	sc.buttonFirst = first
	local t = down(sc, "gas", 780, 150)
	check(sc.held.Gas == true, "GAS pressed (button event first: " .. tostring(first) .. ")")
	check(not FreeLook.owns(sc.look, t), "a pedal finger never looks (button event first: " .. tostring(first) .. ")")
	move(sc, t, 600, 120) -- slides off the pedal: still the pedal, no look
	check(sc.look.yaw == 0 and sc.held.Gas == true, "sliding off a pedal keeps it pressed and does not look")
	up(sc, t)
	check(sc.held.Gas == false, "GAS released on lift")
end

-- 4. One finger looks at a time; steering and pedals work alongside it
do
	local sc = newScreen()
	local steer = down(sc, "steer", 60, 320)
	local look = down(sc, "look", 560, 120)
	move(sc, look, 580, 120) -- 20 px: looking
	local second = down(sc, "second", 600, 140)
	check(sc.held.SteerLeft == true, "steering held while looking")
	check(FreeLook.owns(sc.look, look) and not FreeLook.owns(sc.look, second), "a second finger on the right half is ignored")
	local yaw = sc.look.yaw
	move(sc, second, 700, 140)
	check(sc.look.yaw == yaw, "the ignored finger does not turn the view")
	move(sc, look, 620, 120)
	check(near(sc.look.yaw, (60 - SLOP) * YAW), "the first finger still turns it")
	up(sc, look)
	check(not FreeLook.held(sc.look), "the second finger does not take over when the first lifts")
	up(sc, second)
	up(sc, steer)
	check(sc.held.SteerLeft == false, "steering released")
end

------------------------------------------------------------------------------------------------
-- 5. The touch GET OFF button, and what a slide can press

for _, first in { false, true } do
	local sc = newScreen()
	sc.buttonFirst = first
	local t = down(sc, "tap", 460, 360)
	check(sc.fired.Exit == 1, "a tap on GET OFF gets off once (button event first: " .. tostring(first) .. ")")
	check(not FreeLook.owns(sc.look, t), "the GET OFF finger never looks")
	onButtonBegan(sc, t, "Exit") -- a repeated InputBegan for the same touch
	check(sc.fired.Exit == 1, "a repeated InputBegan does not get off twice")
	move(sc, t, 600, 300)
	check(sc.look.yaw == 0, "dragging away from GET OFF does not look")
	up(sc, t, first)
	check(FreeLook.buttonOf(sc.look, t) == nil, "lifted")
	local again = down(sc, "tap2", 450, 365)
	check(sc.fired.Exit == 2, "the next tap gets off again")
	up(sc, again)
end

-- a drag-look that passes over GET OFF, RESET and CAMERA never presses them, whatever Roblox sends
for _, cfg in { { false, false }, { true, false }, { false, true }, { true, true } } do
	local sc = newScreen()
	sc.slideBegins, sc.slideFirst, sc.deferred = true, cfg[1], cfg[2]
	local label = " (slide event first: " .. tostring(cfg[1]) .. ", deferred: " .. tostring(cfg[2]) .. ")"
	local t = down(sc, "look", 520, 300)
	flush(sc)
	check(FreeLook.owns(sc.look, t), "a drag starting beside GET OFF looks" .. label)
	for _, p in { { 470, 362 }, { 410, 362 }, { 360, 362 } } do
		move(sc, t, p[1], p[2])
		flush(sc)
	end
	check((sc.fired.Exit or 0) == 0, "passing over GET OFF does not get off" .. label)
	check((sc.fired.Reset or 0) == 0 and (sc.fired.Camera or 0) == 0, "nor RESET or CAMERA" .. label)
	up(sc, t)
	-- a finger from the steering side, which never looks, slides over CAMERA: nothing either
	local s = down(sc, "steerSide", 300, 362)
	move(sc, s, 360, 362)
	flush(sc)
	check((sc.fired.Camera or 0) == 0, "a finger slid in from the left half does not press CAMERA" .. label)
	up(sc, s)
	-- a finger that starts on CAMERA and slides onto RESET: CAMERA once, never RESET
	local c = down(sc, "camera", 360, 362)
	move(sc, c, 410, 362)
	flush(sc)
	check(sc.fired.Camera == 1 and (sc.fired.Reset or 0) == 0, "CAMERA slid onto RESET presses CAMERA only" .. label)
	up(sc, c)
	flush(sc)
end

-- held buttons: a thumb slides from GAS onto BRAKE and back, from whichever event says so
for _, cfg in { { false, false }, { true, false }, { true, true } } do
	local sc = newScreen()
	sc.slideBegins, sc.slideFirst = cfg[1], cfg[2]
	local label = " (slide InputBegan: " .. tostring(cfg[1]) .. ", first: " .. tostring(cfg[2]) .. ")"
	local t = down(sc, "pedal", 780, 200)
	move(sc, t, 760, 200)
	move(sc, t, 747, 200) -- the gap between the pedals: still GAS
	check(sc.held.Gas == true and sc.held.Brake == nil, "GAS stays pressed into the gap" .. label)
	move(sc, t, 700, 200)
	check(sc.held.Gas == false and sc.held.Brake == true, "sliding onto BRAKE lets go of GAS" .. label)
	move(sc, t, 780, 200)
	check(sc.held.Gas == true and sc.held.Brake == false, "and rocks back onto GAS" .. label)
	check(not FreeLook.owns(sc.look, t) and sc.look.yaw == 0, "a pedal thumb never looks" .. label)
	up(sc, t)
	check(sc.held.Gas == false and sc.held.Brake == false, "nothing stays held after the lift" .. label)

	-- steering rocks the same way
	local st = down(sc, "steer", 60, 320)
	move(sc, st, 160, 320)
	check(sc.held.SteerLeft == false and sc.held.SteerRight == true, "a thumb slides from left to right steer" .. label)
	up(sc, st)
	check(sc.held.SteerRight == false, "steer released" .. label)

	-- a held button never slides onto a one-shot one
	local g = down(sc, "gasToCamera", 780, 200)
	move(sc, g, 600, 300)
	move(sc, g, 360, 362)
	check((sc.fired.Camera or 0) == 0 and sc.held.Gas == true, "GAS slid onto CAMERA presses nothing new" .. label)
	up(sc, g)
end

-- a car: BRAKE slides onto HANDBRAKE, GAS never onto GEAR + (it shifts on the press)
for _, slideBegins in { false, true } do
	local sc = newScreen()
	sc.car, sc.slideBegins = true, slideBegins
	local b = down(sc, "brake", 700, 220)
	move(sc, b, 640, 225)
	check(sc.held.Brake == false and sc.held.Handbrake == true, "BRAKE slides onto HANDBRAKE (" .. tostring(slideBegins) .. ")")
	up(sc, b)
	check(sc.held.Handbrake == false, "HANDBRAKE released")
	local g = down(sc, "gas", 780, 200)
	move(sc, g, 760, 130)
	move(sc, g, 700, 125)
	check((sc.fired.GearUp or 0) == 0 and sc.held.Gas == true, "GAS slid onto GEAR + does not shift (" .. tostring(slideBegins) .. ")")
	up(sc, g)
end

------------------------------------------------------------------------------------------------
-- 6. Near misses: a touch that starts just off a button

do
	local sc = newScreen()
	sc.slideBegins = true
	local a = down(sc, "gapBrake", 746, 200) -- the 9 px gap: BRAKE ends at x 743, GAS starts at 752
	check(sc.held.Brake == true and sc.held.Gas == nil, "a thumb in the pedal gap, nearer BRAKE, presses BRAKE")
	check(not FreeLook.owns(sc.look, a), "and never looks")
	move(sc, a, 600, 180)
	check(sc.look.yaw == 0, "nor when it drags away")
	up(sc, a)
	check(sc.held.Brake == false, "BRAKE released")
	local b = down(sc, "gapGas", 750, 200)
	check(sc.held.Gas == true, "nearer GAS, it presses GAS")
	up(sc, b)
	local c = down(sc, "aboveGas", 790, 106) -- GAS starts at y 112
	check(sc.held.Gas == true, "just above GAS presses GAS")
	up(sc, c)
	local r = down(sc, "rightOfGas", 826, 200) -- GAS ends at x 820
	check(sc.held.Gas == true, "just right of GAS presses GAS")
	up(sc, r)
	check(sc.held.Gas == false, "GAS released")

	-- just off a one-shot button: no press, no look, and sliding onto it presses nothing
	local d = down(sc, "besideExit", 493, 360) -- GET OFF ends at x 488
	check((sc.fired.Exit or 0) == 0 and not FreeLook.owns(sc.look, d), "just beside GET OFF presses nothing and does not look")
	move(sc, d, 470, 362)
	check((sc.fired.Exit or 0) == 0, "and sliding onto it does not get off")
	up(sc, d)
	local e = down(sc, "clearOfExit", 500, 360)
	check(FreeLook.owns(sc.look, e), "clear of the margin, the same row looks")
	up(sc, e)
end

do
	local sc = newScreen()
	sc.car = true
	local a = down(sc, "underGear", 700, 143) -- GEAR + ends at y 141, BRAKE starts at 149
	check(sc.held.Brake == nil and (sc.fired.GearUp or 0) == 0, "just under GEAR +, which is nearer than BRAKE, presses nothing")
	check(not FreeLook.owns(sc.look, a), "and does not look")
	up(sc, a)
	local b = down(sc, "overBrake", 700, 147)
	check(sc.held.Brake == true, "just above BRAKE, nearer it, presses BRAKE")
	up(sc, b)
end

------------------------------------------------------------------------------------------------
-- 7. Deferred signals: handlers run after the frame and read the touch's live state

for _, first in { false, true } do
	local label = " (button event first: " .. tostring(first) .. ")"
	local sc = newScreen()
	sc.deferred, sc.buttonFirst = true, first
	-- a tap on GET OFF that begins and lifts in one frame (its live state reads End)
	local t = down(sc, "tap", 460, 360)
	up(sc, t)
	flush(sc)
	check(sc.fired.Exit == 1, "a tap that lifts in the frame it began gets off" .. label)
	check(FreeLook.buttonOf(sc.look, t) == nil and sc.held.Exit == false, "and leaves nothing pressed" .. label)
	-- a press on GET OFF that moves off it in the same frame (its live state reads Change)
	local f = down(sc, "flick", 460, 360)
	move(sc, f, 520, 330)
	flush(sc)
	check(sc.fired.Exit == 2, "a press that moves in the frame it began gets off" .. label)
	check(not FreeLook.owns(sc.look, f), "and does not look" .. label)
	move(sc, f, 600, 300)
	flush(sc)
	check(sc.look.yaw == 0, "nor when it drags on" .. label)
	up(sc, f)
	flush(sc)
	-- GAS pressed and moved in its first frame
	local g = down(sc, "gas", 780, 150)
	move(sc, g, 784, 160)
	flush(sc)
	check(sc.held.Gas == true, "a pedal press that moves in its first frame holds the pedal" .. label)
	up(sc, g)
	flush(sc)
	check(sc.held.Gas == false, "and lets go" .. label)
	-- a drag that starts beside GET OFF and reaches it in its first frame
	sc.slideBegins = true
	local d = down(sc, "dragOver", 520, 330)
	move(sc, d, 470, 362)
	flush(sc)
	check(sc.fired.Exit == 2, "a drag that reaches GET OFF in its first frame does not get off" .. label)
	up(sc, d)
	flush(sc)
	-- a look drag: the start frame's motion is lost (both handlers read the later point), then it follows
	local l = down(sc, "look", 600, 200)
	move(sc, l, 610, 200)
	flush(sc)
	check(FreeLook.owns(sc.look, l) and sc.look.yaw == 0, "a look whose first frame moved starts there" .. label)
	move(sc, l, 640, 200)
	flush(sc)
	check(near(sc.look.yaw, (30 - SLOP) * YAW), "then follows the finger" .. label)
	up(sc, l)
	flush(sc)
end

------------------------------------------------------------------------------------------------
-- 8. Focus lost or the menu opened, a drive starting, a reused input object

do
	local sc = newScreen()
	sc.slideBegins = true
	local gas = down(sc, "gas", 780, 150)
	local look = down(sc, "look", 560, 120)
	move(sc, look, 660, 120)
	-- the app loses focus or the Roblox menu opens, and the ends may never arrive
	releaseAll(sc)
	check(sc.held.Gas == false, "focus lost: GAS released")
	check(not FreeLook.held(sc.look), "focus lost: the look lets go")
	frames(sc, 120, 1 / 60)
	check(sc.look.yaw == 0, "and eases back")
	move(sc, look, 760, 120)
	check(sc.look.yaw == 0, "a move from the dropped finger does nothing")
	move(sc, look, 470, 362)
	check((sc.fired.Exit or 0) == 0, "the dropped look finger passing over GET OFF does not get off")
	move(sc, gas, 784, 160)
	check(sc.held.Gas == false, "the dropped GAS finger does not press GAS again")
	move(sc, gas, 700, 200)
	check(sc.held.Brake == nil, "nor BRAKE by sliding onto it")
	up(sc, gas)
	up(sc, look)
	local again = down(sc, "gas2", 780, 150)
	check(sc.held.Gas == true, "a new touch presses GAS")
	up(sc, again)
end

-- a finger that is down when a drive starts (the Ride tap): GET OFF appears under it
do
	local sc = newScreen()
	sc.driving = false
	local t = down(sc, "ride", 460, 360)
	sc.driving = true -- DriveInput.enable: clearDevices
	releaseAll(sc)
	FreeLook.reset(sc.look)
	onButtonBegan(sc, t, "Exit") -- even if Roblox sent GET OFF an InputBegan for it
	check((sc.fired.Exit or 0) == 0, "a finger down before the drive started never presses GET OFF")
	move(sc, t, 600, 300)
	check(not FreeLook.owns(sc.look, t) and sc.look.yaw == 0, "nor looks")
	up(sc, t)
	local tap = down(sc, "tap", 460, 360)
	check(sc.fired.Exit == 1, "a new tap gets off")
	up(sc, tap)
end

do
	-- the same input object starts again after its end was lost: a new touch
	local s = FreeLook.new()
	FreeLook.touchStarted(s, "obj", 600, 100, W, false, nil, false)
	check(FreeLook.touchStarted(s, "obj", 300, 100, W, false, nil, false) == false, "a reused object on the left half does not look")
	check(not FreeLook.owns(s, "obj"), "and the lost touch no longer holds the look")
	check(FreeLook.touchStarted(s, "obj", 600, 100, W, false, nil, false), "a reused object on the right half looks again")
	-- a reused object that now starts on a button presses it
	FreeLook.touchEnded(s, "obj")
	FreeLook.touchStarted(s, "obj", 600, 100, W, false, nil, false)
	FreeLook.touchMoved(s, "obj", 650, 100)
	FreeLook.releaseTouches(s)
	FreeLook.touchStarted(s, "obj", 780, 150, W, true, nil, false)
	check(FreeLook.pressButton(s, "obj", "Gas"), "a reused object that starts on GAS presses it")

	-- a new drive starts straight ahead
	FreeLook.releaseTouches(s)
	FreeLook.reset(s)
	check(s.yaw == 0 and s.pitch == 0 and not FreeLook.held(s), "reset: straight ahead, nothing held")
end

-- mouse and touch together: the look stays held until both let go
do
	local s = FreeLook.new()
	s.mouseHeld = true
	FreeLook.mouseMoved(s, 100, 0)
	FreeLook.touchStarted(s, "f", 600, 100, W, false, nil, false)
	FreeLook.touchMoved(s, "f", 650, 100)
	s.mouseHeld = false
	local yaw = s.yaw
	FreeLook.ease(s, 0.1)
	check(s.yaw == yaw, "still held by the finger after the mouse button lifts")
	FreeLook.touchEnded(s, "f")
	FreeLook.ease(s, 0.1)
	check(s.yaw < yaw, "eases once both let go")
end

-- a mouse click on a touch button is always a start (no touch events mark the mouse late)
do
	local s = FreeLook.new()
	check(FreeLook.pressButton(s, "mouse", "Camera"), "a click presses CAMERA")
	FreeLook.releaseTouches(s) -- focus lost mid-click: the end never arrives
	check(FreeLook.pressButton(s, "mouse", "Camera"), "the next click still presses it")
end

if failures > 0 then
	error(("%d touch-look check(s) failed"):format(failures))
end
print("touch look: all checks passed")
