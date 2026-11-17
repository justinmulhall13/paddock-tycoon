--!strict
-- Drive free-look and touch-routing checks with mocked input events.
-- Run: luau tools/test_touch_look.luau   (from the repo root). Errors when a check fails.
--
-- src/client/Controllers/FreeLook.luau holds the free-look offset (mouse and touch) and who owns
-- each finger (a drive button or the drag-look). DriveInput wires it to Roblox like the `Screen`
-- mock below: UserInputService.TouchStarted / TouchMoved / TouchEnded / InputEnded, and each drive
-- button's InputBegan, which DriveInput turns into setTouch(id, down). The mock hit-tests a phone
-- layout (844 x 390, the touch UI at its 0.62 scale), marks a touch that starts on a button as
-- gameProcessedEvent, and fires the button's InputBegan before or after TouchStarted (Roblox
-- gives no order). One-shot buttons (CAMERA, RESET, GET OFF) count their presses, so a stray
-- GET OFF shows up as an extra exit.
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

type Rect = { id: string, x: number, y: number, w: number, h: number }
type Touch = { name: string, x: number, y: number } -- stands in for the touch's InputObject

local W = 844 -- by 390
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
}
local THUMBSTICK: Rect = { id = "Thumbstick", x = 0, y = 130, w = 338, h = 260 } -- on-foot only

local function hit(r: Rect, x: number, y: number): boolean
	return x >= r.x and x <= r.x + r.w and y >= r.y and y <= r.y + r.h
end

local function buttonAt(x: number, y: number): string?
	for _, r in BUTTONS do
		if hit(r, x, y) then
			return r.id
		end
	end
	return nil
end

type Screen = {
	look: FreeLook.State,
	held: { [string]: boolean }, -- buttons DriveInput holds down (setTouch true / false)
	fired: { [string]: number }, -- presses of one-shot buttons
	thumbstick: boolean, -- the default touch controls are on screen
	buttonFirst: boolean, -- the button's InputBegan arrives before TouchStarted
}

local ONE_SHOT = { Camera = true, Reset = true, Exit = true }

local function newScreen(): Screen
	return { look = FreeLook.new(), held = {}, fired = {}, thumbstick = false, buttonFirst = false }
end

-- DriveInput.setTouch, reduced to what the checks read
local function setTouch(sc: Screen, id: string, down: boolean)
	if ONE_SHOT[id] then
		if down then
			sc.fired[id] = (sc.fired[id] or 0) + 1
		end
	else
		sc.held[id] = down
	end
end

-- hookButton
local function buttonBegan(sc: Screen, t: Touch, id: string, began: boolean)
	local ok, prev = FreeLook.pressButton(sc.look, t, id, began)
	if prev then
		setTouch(sc, prev, false)
	end
	if ok then
		setTouch(sc, id, true)
	end
end

-- touchBlocked
local function blocked(sc: Screen, x: number, y: number): boolean
	return buttonAt(x, y) ~= nil or (sc.thumbstick and hit(THUMBSTICK, x, y))
end

local function down(sc: Screen, name: string, x: number, y: number, processed: boolean?): Touch
	local t: Touch = { name = name, x = x, y = y }
	local id = buttonAt(x, y)
	local gp = processed == true or id ~= nil -- a GuiButton takes the touch: gameProcessedEvent
	if id and sc.buttonFirst then
		buttonBegan(sc, t, id, true)
	end
	FreeLook.touchStarted(sc.look, t, x, y, W, gp, blocked(sc, x, y))
	if id and not sc.buttonFirst then
		buttonBegan(sc, t, id, true)
	end
	return t
end

-- `slideBegins`: also fire InputBegan on a button the finger slides onto (with the Change state,
-- or with Begin when `asBegin`), the worst case of what Roblox might send
local function move(sc: Screen, t: Touch, x: number, y: number, slideBegins: boolean?, asBegin: boolean?)
	local was = buttonAt(t.x, t.y)
	t.x, t.y = x, y
	local now = buttonAt(x, y)
	if slideBegins and now and now ~= was then
		buttonBegan(sc, t, now, asBegin == true)
	end
	FreeLook.touchMoved(sc.look, t, x, y)
	-- InputChanged: a held pedal follows the finger
end

local function up(sc: Screen, t: Touch, touchEndedFirst: boolean?)
	if touchEndedFirst then
		FreeLook.touchEnded(sc.look, t)
	end
	local id = FreeLook.liftButton(sc.look, t) -- InputEnded
	if id then
		setTouch(sc, id, false)
	end
	FreeLook.touchEnded(sc.look, t)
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
	check(FreeLook.owns(sc.look, t), "a touch on open screen on the right half drives the look")
	move(sc, t, 700, 200)
	check(near(sc.look.yaw, 100 * FreeLook.TOUCH_YAW_RATE), "100 px right turns the view right " .. sc.look.yaw)
	check(sc.look.yaw > 0, "dragging right looks right (DriveInput.look > 0), the mouse's sign")
	move(sc, t, 700, 230)
	check(near(sc.look.pitch, 30 * FreeLook.TOUCH_PITCH_RATE), "30 px down tips the view down " .. sc.look.pitch)
	-- the finger wanders onto the left half and over the tachometer: still the look finger
	move(sc, t, 300, 230)
	check(near(sc.look.yaw, -300 * FreeLook.TOUCH_YAW_RATE), "the look finger keeps looking on the left half")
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

-- the mouse and touch share the ease: the same offset decays identically
do
	local a, b = FreeLook.new(), FreeLook.new()
	a.mouseHeld = true
	FreeLook.mouseMoved(a, 150, 30)
	a.mouseHeld = false
	FreeLook.touchStarted(b, "f", 500, 100, W, false, false)
	FreeLook.touchMoved(b, "f", 500 + 150 * FreeLook.MOUSE_RATE / FreeLook.TOUCH_YAW_RATE, 100 + 30 * FreeLook.MOUSE_RATE / FreeLook.TOUCH_PITCH_RATE)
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
	FreeLook.touchStarted(s, "f", 430, 10, W, false, false)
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
	check(not FreeLook.touchStarted(sc.look, "blocked", 600, 200, W, false, true), "a blocked touch on the right half never looks")
	check(FreeLook.touchStarted(sc.look, "open", 600, 200, W, false, false), "the same spot unblocked looks")
	FreeLook.touchEnded(sc.look, "open")
	check(FreeLook.touchStarted(sc.look, "edge", W / 2, 200, W, false, false), "the middle line counts as the right half")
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
	check(sc.look.yaw == 0, "sliding off a pedal does not look")
	up(sc, t)
	check(sc.held.Gas == false, "GAS released on lift")
end

-- 4. One finger looks at a time; steering and pedals work alongside it
do
	local sc = newScreen()
	local steer = down(sc, "steer", 60, 320)
	local look = down(sc, "look", 560, 120)
	local second = down(sc, "second", 600, 140)
	check(sc.held.SteerLeft == true, "steering held while looking")
	check(FreeLook.owns(sc.look, look) and not FreeLook.owns(sc.look, second), "a second finger on the right half is ignored")
	move(sc, second, 700, 140)
	check(sc.look.yaw == 0, "the ignored finger does not turn the view")
	move(sc, look, 600, 120)
	check(near(sc.look.yaw, 40 * FreeLook.TOUCH_YAW_RATE), "the first finger still turns it")
	up(sc, look)
	check(not FreeLook.held(sc.look), "the second finger does not take over when the first lifts")
	up(sc, second)
	up(sc, steer)
	check(sc.held.SteerLeft == false, "steering released")
end

------------------------------------------------------------------------------------------------
-- 5. The touch GET OFF button

for _, first in { false, true } do
	local sc = newScreen()
	sc.buttonFirst = first
	local t = down(sc, "tap", 460, 360)
	check(sc.fired.Exit == 1, "a tap on GET OFF gets off once (button event first: " .. tostring(first) .. ")")
	check(not FreeLook.owns(sc.look, t), "the GET OFF finger never looks")
	buttonBegan(sc, t, "Exit", true) -- a repeated InputBegan for the same touch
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
for _, asBegin in { false, true } do
	local sc = newScreen()
	local t = down(sc, "look", 520, 300)
	check(FreeLook.owns(sc.look, t), "a drag starting beside GET OFF looks")
	move(sc, t, 470, 362, true, asBegin)
	move(sc, t, 410, 362, true, asBegin)
	move(sc, t, 360, 362, true, asBegin)
	check((sc.fired.Exit or 0) == 0, "passing over GET OFF does not get off (as Begin: " .. tostring(asBegin) .. ")")
	check((sc.fired.Reset or 0) == 0 and (sc.fired.Camera or 0) == 0, "nor RESET or CAMERA")
	up(sc, t)
end

-- a finger on GAS that slides onto BRAKE: never both held, nothing stuck
for _, asBegin in { false, true } do
	local sc = newScreen()
	local t = down(sc, "pedal", 780, 200)
	move(sc, t, 700, 200, true, asBegin)
	if asBegin then
		check(sc.held.Gas == false and sc.held.Brake == true, "a slide that begins BRAKE lets go of GAS first")
	else
		check(sc.held.Gas == true and sc.held.Brake == nil, "a slide onto BRAKE keeps GAS (no new press)")
	end
	up(sc, t)
	check(sc.held.Gas == false and sc.held.Brake ~= true, "nothing stays held after the lift (as Begin: " .. tostring(asBegin) .. ")")
end

------------------------------------------------------------------------------------------------
-- 6. Focus lost, a drive ending, a reused input object

do
	local sc = newScreen()
	local gas = down(sc, "gas", 780, 150)
	local look = down(sc, "look", 560, 120)
	move(sc, look, 660, 120)
	-- the app loses focus and the ends never arrive: DriveInput's releaseAllTouches
	for _, id in FreeLook.releaseTouches(sc.look) do
		setTouch(sc, id, false)
	end
	check(sc.held.Gas == false, "focus lost: GAS released")
	check(not FreeLook.held(sc.look), "focus lost: the look lets go")
	frames(sc, 120, 1 / 60)
	check(sc.look.yaw == 0, "and eases back")
	move(sc, look, 760, 120)
	check(sc.look.yaw == 0, "a move from the dropped finger does nothing")
	up(sc, gas)
	up(sc, look)

	-- the same input object starts again after its end was lost: a new touch
	local s = FreeLook.new()
	FreeLook.touchStarted(s, "obj", 600, 100, W, false, false)
	check(FreeLook.touchStarted(s, "obj", 300, 100, W, false, false) == false, "a reused object on the left half does not look")
	check(not FreeLook.held(s), "and the lost touch no longer holds the look")
	check(FreeLook.touchStarted(s, "obj", 600, 100, W, false, false), "a reused object on the right half looks again")

	-- a new drive starts straight ahead
	FreeLook.touchMoved(s, "obj", 650, 100)
	FreeLook.releaseTouches(s)
	FreeLook.reset(s)
	check(s.yaw == 0 and s.pitch == 0 and not FreeLook.held(s), "reset: straight ahead, nothing held")
end

-- mouse and touch together: the look stays held until both let go
do
	local s = FreeLook.new()
	s.mouseHeld = true
	FreeLook.mouseMoved(s, 100, 0)
	FreeLook.touchStarted(s, "f", 600, 100, W, false, false)
	FreeLook.touchMoved(s, "f", 650, 100)
	s.mouseHeld = false
	local yaw = s.yaw
	FreeLook.ease(s, 0.1)
	check(s.yaw == yaw, "still held by the finger after the mouse button lifts")
	FreeLook.touchEnded(s, "f")
	FreeLook.ease(s, 0.1)
	check(s.yaw < yaw, "eases once both let go")
end

if failures > 0 then
	error(("%d touch-look check(s) failed"):format(failures))
end
print("touch look: all checks passed")
