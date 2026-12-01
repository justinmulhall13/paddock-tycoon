--!strict
-- The device in use (Controllers/InputDevice), which the touch drive controls, the tachometer's
-- get-out tag and the flight controls card follow. Run from the repo root:
--   luau tools/test_input_device.luau
--
-- Only touch, keyboard and mouse, and gamepad inputs change the device. The window getting focus
-- back (Focus), typing (TextInput) and the tilt sensors (Accelerometer, Gyro) used to count as
-- "not touch": on a touchscreen laptop or a tablet with a keyboard an alt-tab hid the touch
-- pedals, let go of a held GAS and stopped TILT steering, and a controller player's cards turned
-- to keyboard caps.
local InputDevice = require("../src/client/Controllers/InputDevice")

local failures = 0
local function check(ok: boolean, msg: string)
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end

-- the device after a run of input types (Enum.UserInputType names), from `start`
local function after(start: InputDevice.Kind?, types: { string }): InputDevice.Kind?
	local d = start
	for _, t in types do
		d = InputDevice.step(d, t)
	end
	return d
end

check(InputDevice.kind("Touch") == "touch", "Touch is touch")
for _, t in { "Keyboard", "MouseButton1", "MouseButton2", "MouseButton3", "MouseWheel", "MouseMovement" } do
	check(InputDevice.kind(t) == "keyboard", t .. " is the keyboard and mouse")
end
for i = 1, 8 do
	check(InputDevice.kind("Gamepad" .. i) == "gamepad", "Gamepad" .. i .. " is a gamepad")
end
for _, t in { "Focus", "TextInput", "Accelerometer", "Gyro", "InputMethod", "None" } do
	check(InputDevice.kind(t) == nil, t .. " is no device")
end

-- alt-tab back to a touch drive, typing, tilting: still touch
check(after(nil, { "Touch", "Focus" }) == "touch", "an alt-tab back keeps the touch controls")
check(after(nil, { "Touch", "TextInput", "Accelerometer", "Gyro", "Focus" }) == "touch", "typing and tilting keep touch")
-- a controller player alt-tabs: still the gamepad's button pictures
check(after(nil, { "Gamepad1", "Focus" }) == "gamepad", "an alt-tab back keeps the gamepad")
-- real switches still switch
check(after("touch", { "Keyboard" }) == "keyboard", "a key press leaves touch")
check(after("touch", { "MouseMovement" }) == "keyboard", "the mouse leaves touch")
check(after("keyboard", { "Gamepad2" }) == "gamepad", "a pad press leaves the keyboard")
check(after("gamepad", { "Focus", "Touch" }) == "touch", "a touch after focus is touch")
check(after(nil, { "Focus" }) == nil, "nothing known before a real input")

if failures > 0 then
	error(("%d input device check(s) failed"):format(failures))
end
print("input device checks passed")
