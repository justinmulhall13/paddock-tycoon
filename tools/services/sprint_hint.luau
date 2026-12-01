--!nocheck
-- The sprint hint (Controllers/Sprint): the REAL controller's derived watcher, with stand-ins for
-- State, Kit, Notify and UserInputService. From the repo root (tools/test_services.sh runs every
-- service test):
--
--   luau tools/services/sprint_hint.luau -a "$(cat src/client/Controllers/Sprint.luau)"
--
-- Running Shoes unlock sprinting, but nothing on screen used to say how (the only "hold Shift"
-- was a Catalog desc the purchase strip never shows). Checks that buying them during play shows
-- one Info toast for the input in use: Shift on a keyboard, the left stick on a gamepad, nothing
-- on touch (the RUN button shows there); never on joining with the shoes already owned, and only
-- once a session.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Progress = require("../../src/shared/Config/Progress")

local USAGE = 'luau tools/services/sprint_hint.luau -a "$(cat src/client/Controllers/Sprint.luau)"'
local HOOK = "Sprint._test = { onDerived = onDerived }"
local source = SvcLoad.source((...), "Sprint", USAGE, HOOK)
local C = SvcLoad.checker("sprint_hint")
local check = C.check

-- A fresh controller on a device: last = the last input type, keyboard/gamepad/touch = what it has.
local function device(last, keyboard, gamepad, touch)
	local sched = SvcLoad.sched()
	local toasts = {}
	local uis = {
		KeyboardEnabled = keyboard,
		GamepadEnabled = gamepad,
		TouchEnabled = touch,
		GetLastInputType = function()
			return last
		end,
	}
	local Sprint = SvcLoad.load(source, "Sprint", {
		sched = sched,
		stubs = {
			["Shared.Config.Progress"] = Progress,
			[".State"] = { watch = function() end },
			[".UI.Kit"] = { Colors = {}, Fonts = {} },
			[".UI.Notify"] = {
				show = function(text, kind)
					table.insert(toasts, { text = text, kind = kind })
				end,
			},
		},
		services = {
			GuiService = {},
			UserInputService = uis,
			Players = { LocalPlayer = {} },
		},
	})
	return Sprint._test, sched, toasts
end

local function texts(toasts)
	local out = {}
	for _, t in toasts do
		table.insert(out, ("%s (%s)"):format(t.text, tostring(t.kind)))
	end
	return table.concat(out, " | ")
end

local NO, YES = { canSprint = false }, { canSprint = true }

-- 1. keyboard: joins without shoes, buys them: one toast about Shift, after the purchase strip
do
	local t, sched, toasts = device("Keyboard", true, false, false)
	t.onDerived(NO)
	t.onDerived(YES)
	check(#toasts == 0, "keyboard: the hint waits for the purchase strip, got %s", texts(toasts))
	sched.advance(3)
	check(#toasts == 1 and string.find(toasts[1].text, "Shift", 1, true) ~= nil and toasts[1].kind == "Info", "keyboard: one Info toast about Shift, got %s", texts(toasts))
	-- a later derived change (another purchase) or losing and regaining the shoes: no repeat
	t.onDerived(YES)
	t.onDerived(NO)
	t.onDerived(YES)
	sched.advance(3)
	check(#toasts == 1, "keyboard: the hint shows once a session, got %s", texts(toasts))
end

-- 2. mouse movement last on a keyboard device: still Shift
do
	local t, sched, toasts = device("MouseMovement", true, false, false)
	t.onDerived(NO)
	t.onDerived(YES)
	sched.advance(3)
	check(#toasts == 1 and string.find(toasts[1].text, "Shift", 1, true) ~= nil, "mouse: a toast about Shift, got %s", texts(toasts))
end

-- 3. gamepad: the left stick, never Shift (a gamepad on a PC with a keyboard too)
do
	local t, sched, toasts = device("Gamepad1", true, true, false)
	t.onDerived(NO)
	t.onDerived(YES)
	sched.advance(3)
	check(#toasts == 1 and string.find(toasts[1].text, "left stick", 1, true) ~= nil and not string.find(toasts[1].text, "Shift", 1, true), "gamepad: a toast about the left stick, got %s", texts(toasts))
end

-- 4. touch: nothing (the RUN button shows)
do
	local t, sched, toasts = device("Touch", false, false, true)
	t.onDerived(NO)
	t.onDerived(YES)
	sched.advance(3)
	check(#toasts == 0, "touch: no toast, got %s", texts(toasts))
end

-- 5. joining with the shoes already owned: no toast
do
	local t, sched, toasts = device("Keyboard", true, false, false)
	t.onDerived(YES)
	t.onDerived(YES)
	sched.advance(3)
	check(#toasts == 0, "joined with shoes: no toast, got %s", texts(toasts))
end

-- 6. no UI text abbreviations or emoji: plain ASCII words
do
	local t, sched, toasts = device("Keyboard", true, false, false)
	t.onDerived(NO)
	t.onDerived(YES)
	local t2, sched2, toasts2 = device("Gamepad1", false, true, false)
	t2.onDerived(NO)
	t2.onDerived(YES)
	sched.advance(3)
	sched2.advance(3)
	for _, list in { toasts, toasts2 } do
		for _, m in list do
			check(not string.find(m.text, "[^%w%s%.,!']"), "plain text only: %q", m.text)
			check(not string.find(m.text, "%f[%w]L3%f[%W]") and not string.find(m.text, "%f[%w]LS%f[%W]"), "no button abbreviations: %q", m.text)
		end
	end
end

C.finish()
