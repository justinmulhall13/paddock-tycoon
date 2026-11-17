--!strict
-- Free-look state for the drive camera, shared by the mouse and touch (DriveInput feeds it and
-- DriveCamera reads it through DriveInput.look / lookPitch), plus who owns each finger on the
-- drive screen: one of DriveInput's touch buttons, or the drag-look.
--
--   Mouse: hold the right button and drag (mouseMoved while mouseHeld).
--   Touch: a finger that starts on the right half of the screen, not on or just beside a drive
--          button, a GUI element that took the touch (gameProcessedEvent) or the on-foot
--          thumbstick, is the look finger. Once it has moved LOOK_SLOP px it swings the view the
--          same way the mouse does, so a resting thumb neither jitters the view nor holds it. It
--          keeps the look while it moves anywhere on the screen and lets go when it lifts. One
--          finger looks at a time; a new finger takes over from one that never started moving.
--   Once nothing holds the look it eases back to straight ahead, the same rate for both.
--   Buttons: a finger presses a drive button only when the touch starts on it, or starts within
--   GRAB_MARGIN of a held button's edge (a thumb in the gap between the pedals presses the nearer
--   one). The look finger never presses anything, so a drag-look never gets you off the bike. A
--   finger on a held button (SLIDE_BUTTONS: pedals, steering, handbrake) can slide onto another
--   held button, which lets go of the first; every other slide presses nothing.
--   Whether a button's InputBegan is the start of its touch is decided from what this module has
--   seen of the touch (it started on open screen, or it has moved), never from the InputObject's
--   live UserInputState: with deferred signals that already reads Change or End for a touch that
--   moved or lifted in the frame it began.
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
FreeLook.LOOK_SLOP = 8 -- px the look finger moves before it turns the view
FreeLook.EASE_RATE = 5 -- per second, once let go
FreeLook.SNAP = 0.002 -- radians: closer than this to straight ahead snaps to it

-- Design px round a drive button's edge that still counts as on it for a touch's start
-- (DriveInput scales it with the touch layout: about 7 px on a phone, which covers the 9 px gap
-- between BRAKE and GAS). Starting just off a held button presses it; just off any other button
-- presses nothing, but the finger does not look either.
FreeLook.GRAB_MARGIN = 12

-- Held buttons a finger can slide between (a thumb rocking from GAS to BRAKE, or across the
-- steer buttons). The rest (CAMERA, RESET, TILT, FLY, GET OFF / EXIT and the gear or climb / dive
-- buttons, which shift on the press) only take a touch that starts on them.
FreeLook.SLIDE_BUTTONS = {
	SteerLeft = true,
	SteerRight = true,
	Gas = true,
	Brake = true,
	Handbrake = true,
} :: { [string]: boolean }

export type State = {
	yaw: number, -- > 0 looks right
	pitch: number, -- > 0 tips the view down (the chase lens swings up), < 0 up
	mouseHeld: boolean,
	lookTouch: any?, -- the look finger
	looking: boolean, -- it has moved LOOK_SLOP px: it turns the view and holds it
	startX: number,
	startY: number,
	lastX: number,
	lastY: number,
	buttons: { [any]: string }, -- finger -> the drive button it is pressing
	-- fingers a drive button's InputBegan can no longer be the start of: they started on open
	-- screen or have moved (weak keys: a touch whose end never arrived drops out by itself)
	late: { [any]: boolean },
}

local WEAK_KEYS = { __mode = "k" }

function FreeLook.new(): State
	return {
		yaw = 0,
		pitch = 0,
		mouseHeld = false,
		lookTouch = nil,
		looking = false,
		startX = 0,
		startY = 0,
		lastX = 0,
		lastY = 0,
		buttons = {},
		late = setmetatable({}, WEAK_KEYS),
	}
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

-- Distance in px from (x, y) to the edge of a rectangle, 0 inside it (DriveInput's and the
-- test's hit tests for GRAB_MARGIN).
function FreeLook.distance(x: number, y: number, left: number, top: number, width: number, height: number): number
	local dx = math.max(left - x, 0, x - (left + width))
	local dy = math.max(top - y, 0, y - (top + height))
	return math.sqrt(dx * dx + dy * dy)
end

------------------------------------------------------------------------------------------------
-- Touch: the drag-look

-- UserInputService.TouchStarted while driving. `processed` is its gameProcessedEvent (a GUI
-- element took the touch: a drive button or anything else). `near` is the visible drive button
-- nearest (x, y) within the scaled GRAB_MARGIN (0 inside it), or nil, and `blocked` says it
-- starts on the thumbstick; DriveInput hit tests both. A button's own InputBegan and this event
-- come in no fixed order. Returns whether this finger is now the look finger, and a held button
-- it grabbed by starting just off it (press it) or nil.
function FreeLook.touchStarted(
	s: State,
	touch: any,
	x: number,
	y: number,
	screenWidth: number,
	processed: boolean,
	near: string?,
	blocked: boolean
): (boolean, string?)
	if s.lookTouch == touch then
		-- the same input object again: its end never arrived, so this is a new touch
		s.lookTouch, s.looking = nil, false
	end
	if s.buttons[touch] ~= nil then
		return false, nil -- the button's InputBegan came first: this finger is pressing it
	end
	if processed then
		-- a GUI element took it: when that is a drive button, its InputBegan is this touch's start
		s.late[touch] = nil
		return false, nil
	end
	-- started where no button took it: a drive button's InputBegan for it can only be a slide-in
	s.late[touch] = true
	if near ~= nil then
		if FreeLook.SLIDE_BUTTONS[near] then
			s.buttons[touch] = near
			return false, near
		end
		return false, nil -- just off a one-shot button: a near miss does nothing
	end
	if blocked or x < screenWidth * 0.5 then
		return false, nil -- the left half steers
	end
	if s.lookTouch ~= nil and s.looking then
		return false, nil -- one finger looks at a time
	end
	-- (this replaces a look finger that never started moving)
	s.lookTouch, s.looking = touch, false
	s.startX, s.startY = x, y
	s.lastX, s.lastY = x, y
	return true, nil
end

-- UserInputService.TouchStarted while not driving: the drive buttons are hidden, so the touch
-- cannot start on one, and it never presses one even if it is still down when a drive starts.
function FreeLook.touchStartedOff(s: State, touch: any)
	if s.lookTouch == touch then
		s.lookTouch, s.looking = nil, false
	end
	s.late[touch] = true
end

-- UserInputService.TouchMoved, for every finger (also while not driving): a finger that has moved
-- can no longer start a press. Only the look finger turns the view, wherever it has moved to (its
-- gameProcessedEvent may turn true over a GUI element on the way; the start decided), and only
-- once it is LOOK_SLOP px from where it started. Returns whether the view moved.
function FreeLook.touchMoved(s: State, touch: any, x: number, y: number): boolean
	if touch == nil then
		return false
	end
	s.late[touch] = true
	if touch ~= s.lookTouch then
		return false
	end
	if not s.looking then
		local dx, dy = x - s.startX, y - s.startY
		local d = math.sqrt(dx * dx + dy * dy)
		if d < FreeLook.LOOK_SLOP then
			return false
		end
		-- the drag starts from the slop circle, so the view picks up without a jump
		s.looking = true
		local k = FreeLook.LOOK_SLOP / d
		s.lastX, s.lastY = s.startX + dx * k, s.startY + dy * k
	end
	add(s, (x - s.lastX) * FreeLook.TOUCH_YAW_RATE, (y - s.lastY) * FreeLook.TOUCH_PITCH_RATE)
	s.lastX, s.lastY = x, y
	return true
end

-- UserInputService.TouchEnded (and InputEnded: either may come first). Returns true when the look
-- finger let go.
function FreeLook.touchEnded(s: State, touch: any): boolean
	if touch == nil then
		return false
	end
	s.late[touch] = nil
	if touch == s.lookTouch then
		s.lookTouch, s.looking = nil, false
		return true
	end
	return false
end

function FreeLook.owns(s: State, touch: any): boolean
	return touch ~= nil and touch == s.lookTouch
end

------------------------------------------------------------------------------------------------
-- Touch: the drive buttons

-- A finger pressing a held button has reached held button `id` (DriveInput's TouchMoved hit test,
-- or that button's own InputBegan): it presses `id` now. Returns the button to release, or nil
-- when nothing changes (the same button, or either one is not a held button).
function FreeLook.slideTo(s: State, touch: any, id: string): string?
	local prev = if touch == nil then nil else s.buttons[touch]
	if prev == nil or prev == id or not FreeLook.SLIDE_BUTTONS[prev] or not FreeLook.SLIDE_BUTTONS[id] then
		return nil
	end
	s.buttons[touch] = id
	return prev
end

-- A drive button's InputBegan (touch or mouse). Returns whether the button takes the press, and a
-- button this finger was pressing (release it first) or nil. A fresh finger presses it: the
-- InputBegan came with the touch's start, whatever its live state reads by now. The look finger,
-- a finger that started on open screen or has moved (a slide-in) and a second InputBegan for the
-- same press never do, except a slide from one held button onto another.
function FreeLook.pressButton(s: State, touch: any, id: string): (boolean, string?)
	if touch == nil or touch == s.lookTouch then
		return false, nil
	end
	if s.buttons[touch] ~= nil then
		local prev = FreeLook.slideTo(s, touch, id)
		return prev ~= nil, prev
	end
	if s.late[touch] then
		return false, nil
	end
	s.buttons[touch] = id
	return true, nil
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

-- Drop every finger (the drive ended, the window lost focus or the Roblox menu opened, and their
-- ends may never arrive): returns the buttons that were pressed, to release. A dropped finger
-- that is still down presses again only by starting a new touch: its moves make it late (only a
-- resting one whose first move lands on a button may take that button, if the button's
-- InputBegan comes before the move). The look offset is kept and eases back.
function FreeLook.releaseTouches(s: State): { string }
	local ids: { string } = {}
	for touch, id in s.buttons do
		s.buttons[touch] = nil
		table.insert(ids, id)
	end
	s.lookTouch, s.looking = nil, false
	return ids
end

------------------------------------------------------------------------------------------------
-- Per frame

function FreeLook.held(s: State): boolean
	return s.mouseHeld or (s.lookTouch ~= nil and s.looking)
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
