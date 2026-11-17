--!strict
-- Free-look state for the drive camera, shared by the mouse and touch (DriveInput feeds it and
-- DriveCamera reads it through DriveInput.look / lookPitch), plus who owns each finger on the
-- drive screen: one of DriveInput's touch buttons, or the drag-look.
--
--   Mouse: hold the right button and drag (mouseMoved while mouseHeld).
--   Touch: a drag that starts on the right half of the screen, not on a drive button, a GUI
--          element that took the touch (gameProcessedEvent) or the on-foot thumbstick, swings the
--          view the same way the mouse does. One finger looks at a time; it keeps the look while
--          it moves anywhere on the screen and lets go when it lifts.
--   Once nothing holds the look it eases back to straight ahead, the same rate for both.
--   A finger presses a drive button only when the touch starts on that button: a finger slid in
--   from the drag-look or from another button never presses it (so a drag-look never gets you
--   off the bike), and a finger that somehow lands on a second button lets go of the first.
--
-- No Roblox globals: positions are plain numbers and fingers are opaque keys (the touch's
-- InputObject, which Roblox keeps for the whole touch), so tools/test_touch_look.luau drives it
-- offline with mocked input events.
local FreeLook = {}

FreeLook.LOOK_UP = math.rad(20) -- the most the view tips up (chase lens swings down)
FreeLook.LOOK_DOWN = math.rad(45) -- and down (chase lens swings up over the car)
FreeLook.YAW_LIMIT = math.pi -- look straight back, either way
FreeLook.MOUSE_RATE = 0.006 -- radians per pixel of a right-mouse drag
-- radians per pixel of a touch drag: a 350 px swipe (most of a phone's right half) looks straight
-- back; up and down matches the mouse
FreeLook.TOUCH_YAW_RATE = 0.009
FreeLook.TOUCH_PITCH_RATE = 0.006
FreeLook.EASE_RATE = 5 -- per second, once let go
FreeLook.SNAP = 0.002 -- radians: closer than this to straight ahead snaps to it

export type State = {
	yaw: number, -- > 0 looks right
	pitch: number, -- > 0 tips the view down (the chase lens swings up), < 0 up
	mouseHeld: boolean,
	lookTouch: any?, -- the finger doing the drag-look
	lastX: number,
	lastY: number,
	buttons: { [any]: string }, -- finger -> the drive button it is pressing
}

function FreeLook.new(): State
	return { yaw = 0, pitch = 0, mouseHeld = false, lookTouch = nil, lastX = 0, lastY = 0, buttons = {} }
end

local function add(s: State, dYaw: number, dPitch: number)
	s.yaw = math.clamp(s.yaw + dYaw, -FreeLook.YAW_LIMIT, FreeLook.YAW_LIMIT)
	s.pitch = math.clamp(s.pitch + dPitch, -FreeLook.LOOK_UP, FreeLook.LOOK_DOWN)
end

-- A mouse movement of (dx, dy) pixels; counts only while the right button is held.
function FreeLook.mouseMoved(s: State, dx: number, dy: number)
	if s.mouseHeld then
		add(s, dx * FreeLook.MOUSE_RATE, dy * FreeLook.MOUSE_RATE)
	end
end

------------------------------------------------------------------------------------------------
-- Touch: the drag-look

-- UserInputService.TouchStarted. `processed` is its gameProcessedEvent (a GUI element took the
-- touch), `blocked` says the touch starts on a drive button or the thumbstick (DriveInput hit
-- tests them, since the order of the button's own InputBegan and this event is not fixed).
-- Returns true when this finger now drives the look.
function FreeLook.touchStarted(s: State, touch: any, x: number, y: number, screenWidth: number, processed: boolean, blocked: boolean): boolean
	if s.lookTouch == touch then
		s.lookTouch = nil -- the same input object again: its end never arrived, so this is a new touch
	end
	if s.lookTouch ~= nil or processed or blocked or s.buttons[touch] ~= nil then
		return false
	end
	if x < screenWidth * 0.5 then
		return false -- the left half steers
	end
	s.lookTouch = touch
	s.lastX, s.lastY = x, y
	return true
end

-- UserInputService.TouchMoved. Only the look finger counts, wherever it has moved to (its
-- gameProcessedEvent may turn true over a GUI element on the way; the start decided).
function FreeLook.touchMoved(s: State, touch: any, x: number, y: number): boolean
	if touch == nil or touch ~= s.lookTouch then
		return false
	end
	add(s, (x - s.lastX) * FreeLook.TOUCH_YAW_RATE, (y - s.lastY) * FreeLook.TOUCH_PITCH_RATE)
	s.lastX, s.lastY = x, y
	return true
end

-- UserInputService.TouchEnded (and InputEnded: either may come first). Returns true when the look
-- finger let go.
function FreeLook.touchEnded(s: State, touch: any): boolean
	if touch ~= nil and touch == s.lookTouch then
		s.lookTouch = nil
		return true
	end
	return false
end

function FreeLook.owns(s: State, touch: any): boolean
	return touch ~= nil and touch == s.lookTouch
end

------------------------------------------------------------------------------------------------
-- Touch: the drive buttons

-- A drive button's InputBegan. `began` is UserInputState.Begin (the touch starts here). Returns
-- whether the button takes the press, and a button this finger was still pressing (release it
-- first) or nil.
function FreeLook.pressButton(s: State, touch: any, id: string, began: boolean): (boolean, string?)
	if not began or touch == nil or touch == s.lookTouch then
		return false, nil
	end
	local prev = s.buttons[touch]
	if prev == id then
		return false, nil -- already pressed: never fire a one-shot button twice
	end
	s.buttons[touch] = id
	return true, prev
end

-- The drive button this finger is pressing, or nil.
function FreeLook.buttonOf(s: State, touch: any): string?
	return if touch == nil then nil else s.buttons[touch]
end

-- The finger lifted (InputEnded): the button it was pressing, or nil.
function FreeLook.liftButton(s: State, touch: any): string?
	if touch == nil then
		return nil
	end
	local id = s.buttons[touch]
	s.buttons[touch] = nil
	return id
end

-- Drop every finger (the drive ended, or the window lost focus and their ends may never
-- arrive): returns the buttons that were pressed, to release. The look offset is kept and eases
-- back.
function FreeLook.releaseTouches(s: State): { string }
	local ids: { string } = {}
	for touch, id in s.buttons do
		s.buttons[touch] = nil
		table.insert(ids, id)
	end
	s.lookTouch = nil
	return ids
end

------------------------------------------------------------------------------------------------
-- Per frame

function FreeLook.held(s: State): boolean
	return s.mouseHeld or s.lookTouch ~= nil
end

-- Once let go, swing back to straight ahead.
function FreeLook.ease(s: State, dt: number)
	if FreeLook.held(s) or (s.yaw == 0 and s.pitch == 0) then
		return
	end
	local k = math.exp(-FreeLook.EASE_RATE * dt)
	s.yaw *= k
	s.pitch *= k
	if math.abs(s.yaw) < FreeLook.SNAP then
		s.yaw = 0
	end
	if math.abs(s.pitch) < FreeLook.SNAP then
		s.pitch = 0
	end
end

-- Straight ahead at once (a new drive).
function FreeLook.reset(s: State)
	s.yaw, s.pitch = 0, 0
end

return FreeLook
