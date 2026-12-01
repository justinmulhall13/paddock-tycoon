--!strict
-- The device the player last drove or pressed with: "touch", "keyboard" (keyboard and mouse) or
-- "gamepad". Only those inputs change it, like Roblox's own ControlModule: the window getting focus
-- back (UserInputType Focus), typing (TextInput) and the phone's motion sensors (Accelerometer,
-- Gyro) keep the device it was. Reading UserInputService:GetLastInputType() straight would hide the
-- touch drive controls (and let go of a held pedal) on a touchscreen laptop after an alt-tab, and
-- swap a controller player's button pictures for keyboard caps.
--
-- kind() and step() are pure (the input type's Name in, so tools/test_input_device.luau runs them
-- without Roblox); last() follows UserInputService.
local InputDevice = {}

export type Kind = "touch" | "keyboard" | "gamepad"

local KEYBOARD: { [string]: boolean } = {
	Keyboard = true,
	MouseButton1 = true,
	MouseButton2 = true,
	MouseButton3 = true,
	MouseWheel = true,
	MouseMovement = true,
}

-- The device an input type (its Enum.UserInputType Name) belongs to; nil for every other type.
function InputDevice.kind(typeName: string): Kind?
	if typeName == "Touch" then
		return "touch"
	end
	if KEYBOARD[typeName] then
		return "keyboard"
	end
	if string.match(typeName, "^Gamepad%d+$") then
		return "gamepad"
	end
	return nil
end

-- The device after an input of this type: its own, or the one before for any other type.
function InputDevice.step(prev: Kind?, typeName: string): Kind?
	return InputDevice.kind(typeName) or prev
end

local current: Kind? = nil
local service: UserInputService? = nil

-- The device last used, nil until one has been (a desktop that has only had focus so far).
function InputDevice.last(): Kind?
	local uis = service
	if not uis then
		local s = game:GetService("UserInputService")
		service = s
		s.LastInputTypeChanged:Connect(function(t: Enum.UserInputType)
			current = InputDevice.step(current, t.Name)
		end)
		uis = s
	end
	-- also folded in here, so a LastInputTypeChanged handler that runs before the one above reads
	-- the new device
	current = InputDevice.step(current, (uis :: UserInputService):GetLastInputType().Name)
	return current
end

return InputDevice
