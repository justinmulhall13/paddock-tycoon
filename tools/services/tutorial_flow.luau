--!nocheck
-- The how-to-play cards' flow (UI/Tutorial): the REAL client module with the REAL TutorialSteps
-- and Races, and stand-ins for Kit, TopBar, Lobby, State, InputDevice, DriveController, Net and
-- the Roblox services. The card's look is not drawn here (a fake card stands in for build()).
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/tutorial_flow.luau -a "$(cat src/client/UI/Tutorial.luau)"
--
-- Checks: nothing before the team claim and nothing over the TEAM ... IS YOURS confirmation, but
-- TutorialOpen is set (the Starter Pack waits); the first card after a quiet moment; NEXT moves
-- on; a panel, a drive or a race hides the card and it comes back on the same step; Return
-- while typing in the chat is left alone; gamepad Y / Return / B bound only while a card shows
-- and never the selection; the last NEXT (or SKIP, or B) finishes: TutorialOpen cleared, one
-- TutorialDone, never again this session; an admin reset (tutorialSeen true then false) plays
-- it again from the first step; the owner's replay; an older server (no tutorialSeen) never
-- shows it; the ring round the cash panel and the card beside it; a ProximityPrompt on gamepad Y
-- (the bike's Ride, Take to track) keeps Y and the card's Y picture goes while it is up.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local TutorialSteps = require("../../src/client/UI/TutorialSteps")
local Races = require("../../src/shared/Config/Races")

local USAGE = 'luau tools/services/tutorial_flow.luau -a "$(cat src/client/UI/Tutorial.luau)"'
local HOOK = [[Tutorial._test = {
	tick = tick,
	onSeen = onSeen,
	setUi = function(u) ui = u end,
	get = function() return step, shown, due end,
	next = function() onNext() end,
	skip = function() onSkip() end,
	prompt = onPrompt,
}]]
local source = SvcLoad.source((...), "Tutorial", USAGE, HOOK)
local C = SvcLoad.checker("tutorial_flow")
local check = C.check

-- small Roblox value types -----------------------------------------------------------------------
local V2 = {}
V2.__index = V2
V2.__sub = function(a, b)
	return V2.new(a.X - b.X, a.Y - b.Y)
end
function V2.new(x, y)
	return setmetatable({ X = x or 0, Y = y or 0 }, V2)
end
local UDim2 = {
	new = function(xs, xo, ys, yo)
		return { X = { Scale = xs or 0, Offset = xo or 0 }, Y = { Scale = ys or 0, Offset = yo or 0 } }
	end,
}
function UDim2.fromOffset(x, y)
	return UDim2.new(0, x, 0, y)
end
function UDim2.fromScale(x, y)
	return UDim2.new(x, 0, y, 0)
end
local Enum = setmetatable({
	ContextActionPriority = { High = { Value = 2000 } },
}, {
	__index = function(_, _group)
		return setmetatable({}, {
			__index = function(_, k)
				return k
			end,
		})
	end,
})

-- a fresh client -----------------------------------------------------------------------------------
local function client(opts)
	opts = opts or {}
	local sched = SvcLoad.sched()
	local w = {
		attrs = {},
		data = { tutorialSeen = if opts.noFlag then nil else false },
		lobbyOpen = false,
		driving = false,
		focused = nil,
		bound = {},
		fired = 0,
		device = opts.device or "keyboard",
	}
	local player = {
		GetAttribute = function(_, k)
			return w.attrs[k]
		end,
		SetAttribute = function(_, k, v)
			w.attrs[k] = v
		end,
		FindFirstChildOfClass = function()
			return nil -- no PlayerGui: RaceHud, Notify and the side menu are not on screen
		end,
		WaitForChild = function()
			return {}
		end,
	}
	local cash = { Visible = true, AbsoluteSize = V2.new(176, 52), AbsolutePosition = V2.new(8, 50) }
	local paddock = { Visible = true, AbsoluteSize = V2.new(44, 44), AbsolutePosition = V2.new(30, 150) }
	local tween = {
		Play = function() end,
		Cancel = function() end,
		Completed = {
			Once = function(_, f)
				f()
			end,
		},
	}
	local Kit = setmetatable({
		Colors = setmetatable({}, {
			__index = function(_, k)
				return k
			end,
		}),
		Fonts = {},
		accent = "accent",
		tween = function()
			return tween
		end,
		crisp = function(g)
			return g
		end,
		playClick = function() end,
		hudScale = function()
			return 1
		end,
		safeScale = function(scale, smallest)
			return math.max(scale, 14 / smallest)
		end,
	}, {
		__index = function(_, k)
			error("Tutorial used Kit." .. tostring(k) .. " outside build()")
		end,
	})
	local Tutorial, env = SvcLoad.load(source, "Tutorial", {
		sched = sched,
		quiet = true,
		stubs = {
			["Shared.Config.Races"] = Races,
			["Shared.Net.Net"] = {
				event = function(name)
					return {
						FireServer = function()
							if name == "TutorialDone" then
								w.fired += 1
							end
						end,
					}
				end,
			},
			["Services.Kit"] = Kit,
			["Services.TopBar"] = {
				cashPanel = function()
					return cash
				end,
				button = function(name)
					return if name == "PADDOCK" then paddock else nil
				end,
			},
			["Services.Lobby"] = {
				isOpen = function()
					return w.lobbyOpen
				end,
			},
			["Services.TutorialSteps"] = TutorialSteps,
			[".State"] = {
				get = function(k)
					return w.data[k]
				end,
				watch = function() end,
				ready = function()
					return true
				end,
			},
			[".Controllers.InputDevice"] = {
				last = function()
					return w.device
				end,
			},
			[".Controllers.DriveController"] = {
				active = function()
					return w.driving
				end,
			},
		},
		services = {
			Players = { LocalPlayer = player },
			RunService = { RenderStepped = SvcLoad.signal(sched) },
			TweenService = {
				Create = function()
					return tween
				end,
			},
			TextService = {
				GetTextSize = function(_, text, size, _font, box)
					local perLine = math.max(1, math.floor(box.X / (size * 0.55)))
					return V2.new(box.X, math.ceil(#text / perLine) * size * 1.25)
				end,
			},
			UserInputService = {
				TouchEnabled = false,
				GetFocusedTextBox = function()
					return w.focused
				end,
				GetImageForKeyCode = function(_, code)
					return "rbxasset://pad/" .. tostring(code)
				end,
				LastInputTypeChanged = SvcLoad.signal(sched),
			},
			ContextActionService = {
				BindActionAtPriority = function(_, name, fn, _touch, priority, ...)
					w.bound[name] = { fn = fn, priority = priority, keys = { ... } }
				end,
				UnbindAction = function(_, name)
					w.bound[name] = nil
				end,
			},
			ProximityPromptService = {
				PromptShown = SvcLoad.signal(sched),
				PromptHidden = SvcLoad.signal(sched),
			},
			-- no GuiService: setting the gamepad selection would fail the load or the call
		},
		globals = {
			Enum = Enum,
			Vector2 = V2,
			UDim2 = UDim2,
			UDim = {
				new = function(s, o)
					return { Scale = s, Offset = o }
				end,
			},
			TweenInfo = {
				new = function()
					return {}
				end,
			},
		},
	})
	local t = Tutorial._test
	-- the card build() would make: plain tables that take any property
	local function sink()
		return {}
	end
	local function button()
		local b = sink()
		b.FindFirstChild = function()
			return nil
		end
		return b
	end
	local u = {
		gui = { AbsoluteSize = V2.new(1280, 720), AbsolutePosition = V2.new(0, 0) },
		holder = sink(),
		fitScale = sink(),
		popScale = sink(),
		win = { title = sink(), header = sink(), root = sink() },
		body = sink(),
		footer = sink(),
		counter = sink(),
		nextButton = button(),
		skipButton = button(),
		nextGlyph = sink(),
		skipGlyph = sink(),
		rings = { { frame = sink(), stroke = sink() }, { frame = sink(), stroke = sink() } },
	}
	t.setUi(u)
	t.onSeen(w.data.tutorialSeen)
	-- n ticks of the gate loop, a quarter second apart
	function w.run(n)
		for _ = 1, n do
			t.tick()
			sched.advance(0.25)
		end
	end
	function w.press(action, key, state)
		local b = w.bound[action]
		if not b then
			return nil
		end
		return b.fn(action, state or "Begin", { KeyCode = key })
	end
	w.module = Tutorial
	w.workspace = env.workspace
	return t, w, u, sched
end

local STEPS = #TutorialSteps.steps(Races.INTERVAL)
local SETTLE_TICKS = 8 -- 2 s: over the 1.5 s settle

-- 1. the claim screen comes first; the cards follow a quiet moment
do
	local t, w, u = client()
	w.run(SETTLE_TICKS)
	local step, shown = t.get()
	check(not shown, "claim: a card showed before the team claim")
	check(w.attrs.TutorialOpen == true, "claim: TutorialOpen not set while the cards are due (the Starter Pack would go first)")
	-- claimed: the TEAM ... IS YOURS confirmation holds OpenPanel
	w.attrs.PlotIndex = 2
	w.attrs.OpenPanel = "Lobby"
	w.lobbyOpen = true
	w.run(SETTLE_TICKS)
	_, shown = t.get()
	check(not shown, "claim: a card covered the TEAM ... IS YOURS confirmation")
	w.attrs.OpenPanel = nil
	w.lobbyOpen = false
	w.run(2)
	_, shown = t.get()
	check(not shown, "claim: a card showed before the quiet moment settled")
	w.run(SETTLE_TICKS)
	step, shown = t.get()
	check(shown and step == 1, "first card: shown %s at step %s", tostring(shown), tostring(step))
	check(u.holder.Visible == true, "first card: the card is not visible")
	check(u.win.title.Text == "EARN CASH", "first card: title %q", tostring(u.win.title.Text))
	check(u.counter.Text == TutorialSteps.counter(1, STEPS), "first card: counter %q", tostring(u.counter.Text))
	-- keys: Y and Return are NEXT, B is SKIP, above the drive input; A and the stick stay free
	local nb, sb = w.bound.TutorialNext, w.bound.TutorialSkip
	check(nb ~= nil and sb ~= nil, "keys: NEXT or SKIP not bound while a card shows")
	if nb and sb then
		check(table.find(nb.keys, "ButtonY") and table.find(nb.keys, "Return") and #nb.keys == 2, "keys: NEXT is bound to %s", table.concat(nb.keys, ", "))
		check(#sb.keys == 1 and sb.keys[1] == "ButtonB", "keys: SKIP is bound to %s", table.concat(sb.keys, ", "))
		check(nb.priority == 2200 and sb.priority == 2200, "keys: priority %s, want High + 200", tostring(nb.priority))
	end
	-- the ring round the cash panel, the card beside it (no side menu on screen here)
	local ring = u.rings[1].frame
	check(ring.Visible == true, "ring: no ring round the cash panel")
	check(ring.Position and ring.Position.X.Offset == 8 - 6 and ring.Position.Y.Offset == 50 - 6, "ring: not round the cash panel")
	check(u.rings[2].frame.Visible ~= true, "ring: a second ring on a one-target step")
	local pos = u.holder.Position
	check(pos and pos.X.Offset == 8 + 176 + 12 and pos.Y.Offset == 50, "card: at %s, %s, want right of the cash panel", tostring(pos and pos.X.Offset), tostring(pos and pos.Y.Offset))
	check(u.fitScale.Scale == 1, "card: scale %s on a desktop", tostring(u.fitScale.Scale))
	check(u.nextGlyph.Visible == false, "card: a gamepad picture on a keyboard")

	-- 2. NEXT, then the HQ tablet: the card makes way and comes back on the same step
	t.next()
	step = t.get()
	check(step == 2 and u.win.title.Text == "BUILD YOUR PADDOCK", "next: step %s %q", tostring(step), tostring(u.win.title.Text))
	check(u.rings[1].frame.Visible ~= true, "next: the cash ring stayed on a step with no target")
	w.attrs.OpenPanel = "Tablet"
	w.run(1)
	step, shown = t.get()
	check(not shown and step == 2, "panel: card still shown (%s) or step lost (%s)", tostring(shown), tostring(step))
	check(w.bound.TutorialNext == nil and w.bound.TutorialSkip == nil, "panel: keys still bound under the HQ tablet (B is its close)")
	check(w.attrs.TutorialOpen == true, "panel: TutorialOpen cleared while the cards are still due")
	w.attrs.OpenPanel = nil
	w.run(SETTLE_TICKS)
	step, shown = t.get()
	check(shown and step == 2, "panel closed: shown %s at step %s, want step 2", tostring(shown), tostring(step))
	-- a drive the same way
	w.driving = true
	w.run(1)
	_, shown = t.get()
	check(not shown, "driving: the card stayed up")
	w.driving = false
	w.run(SETTLE_TICKS)
	step, shown = t.get()
	check(shown and step == 2, "after the drive: shown %s at step %s", tostring(shown), tostring(step))
	-- and a Grand Prix you are entered in, from the grid on
	w.workspace:SetAttribute("RaceId", 7)
	w.workspace:SetAttribute("RaceState", Races.States.Grid)
	w.attrs.RaceEntered = 7
	w.run(1)
	_, shown = t.get()
	check(not shown, "race: the card stayed up on the grid")
	w.workspace:SetAttribute("RaceState", Races.States.Idle)
	w.attrs.RaceEntered = nil
	w.run(SETTLE_TICKS)
	step, shown = t.get()
	check(shown and step == 2, "after the race: shown %s at step %s", tostring(shown), tostring(step))
	-- someone else's race does not hide it
	w.workspace:SetAttribute("RaceState", Races.States.Racing)
	w.run(2)
	_, shown = t.get()
	check(shown, "race: someone else's race hid the card")
	w.workspace:SetAttribute("RaceState", Races.States.Idle)
	-- the last NEXT finishes; Return while typing in the chat is left alone
	t.next() -- 3
	w.focused = {}
	local r = w.press("TutorialNext", "Return")
	step = t.get()
	check(r == "Pass" and step == 3, "chat: Return while typing moved the card (%s, step %s)", tostring(r), tostring(step))
	w.focused = nil
	r = w.press("TutorialNext", "ButtonY")
	step = t.get()
	check(r == "Sink" and step == 4, "gamepad Y: %s, step %s, want step 4", tostring(r), tostring(step))
	check(u.win.title.Text == "GRAND PRIX", "step 4 title %q", tostring(u.win.title.Text))
	check(u.rings[1].frame.Visible ~= true, "step 4: a ring with no NEXT RACE pill on screen")
	local x = u.holder.Position.X.Offset
	check(x == (1280 - 400) // 2, "step 4: no pill on screen, card at x %s, want centred", tostring(x))
	w.press("TutorialNext", "Return") -- 5
	check(u.nextButton.Text == TutorialSteps.DONE, "last step: NEXT reads %q", tostring(u.nextButton.Text))
	check(w.fired == 0, "TutorialDone fired before the end")
	t.next()
	w.run(1)
	_, shown = t.get()
	check(not shown, "finish: the card stayed up")
	check(w.attrs.TutorialOpen == nil, "finish: TutorialOpen still set (the Starter Pack would never come)")
	check(w.fired == 1, "finish: TutorialDone fired %d times, want 1", w.fired)
	check(w.bound.TutorialNext == nil and w.bound.TutorialSkip == nil, "finish: keys still bound")
	-- the save still says false until the Patch lands: never again this session
	w.run(SETTLE_TICKS * 2)
	_, shown = t.get()
	check(not shown and w.attrs.TutorialOpen == nil, "finish: shown again before the server's Patch")
	-- a stale Sync that still says false re-arms nothing
	t.onSeen(false)
	w.run(SETTLE_TICKS)
	_, shown = t.get()
	check(not shown, "finish: a stale false re-armed the cards")
	-- the Patch, then an admin reset: the cards play again from the first step
	w.data.tutorialSeen = true
	t.onSeen(true)
	w.run(SETTLE_TICKS)
	w.data.tutorialSeen = false
	t.onSeen(false)
	w.run(SETTLE_TICKS)
	step, shown = t.get()
	check(shown and step == 1, "admin reset: shown %s at step %s, want the first step again", tostring(shown), tostring(step))
	-- gamepad B skips
	r = w.press("TutorialSkip", "ButtonB")
	w.run(1)
	_, shown = t.get()
	check(r == "Sink" and not shown and w.fired == 2, "B: %s, shown %s, %d TutorialDone", tostring(r), tostring(shown), w.fired)
end

-- 3. the owner's replay: shows over a seen save, once
do
	local t, w = client()
	w.data.tutorialSeen = true
	t.onSeen(true)
	w.attrs.PlotIndex = 1
	w.run(SETTLE_TICKS)
	local step, shown = t.get()
	check(not shown and w.attrs.TutorialOpen == nil, "seen: the cards showed (or were due) on a seen save")
	-- the admin panel closes, then the replay waits for a quiet moment like the first time
	w.attrs.OpenPanel = "Shop"
	w.module.replay()
	w.run(SETTLE_TICKS)
	_, shown = t.get()
	check(not shown and w.attrs.TutorialOpen == true, "replay: shown over the shop (%s) or not due", tostring(shown))
	w.attrs.OpenPanel = nil
	w.run(SETTLE_TICKS)
	step, shown = t.get()
	check(shown and step == 1 and w.module.isOpen() == true, "replay: shown %s at step %s", tostring(shown), tostring(step))
	t.skip()
	w.run(SETTLE_TICKS)
	_, shown = t.get()
	check(not shown and w.attrs.TutorialOpen == nil and w.fired == 1, "replay: SKIP did not end it (shown %s, %d TutorialDone)", tostring(shown), w.fired)
end

-- 4. an older server that never sends tutorialSeen: never shown, never due
do
	local t, w = client({ noFlag = true })
	w.attrs.PlotIndex = 1
	w.run(SETTLE_TICKS)
	local _, shown = t.get()
	check(not shown and w.attrs.TutorialOpen == nil, "older server: the cards showed or were due without the flag")
end

-- 5. a gamepad: the button pictures show beside NEXT and SKIP
do
	local t, w, u = client({ device = "gamepad" })
	w.attrs.PlotIndex = 1
	w.run(SETTLE_TICKS)
	local _, shown = t.get()
	check(shown, "gamepad: no card")
	check(u.nextGlyph.Visible == true and u.skipGlyph.Visible == true, "gamepad: no Y / B pictures")
	check(u.nextGlyph.Image == "rbxasset://pad/ButtonY" and u.skipGlyph.Image == "rbxasset://pad/ButtonB", "gamepad: pictures %s / %s", tostring(u.nextGlyph.Image), tostring(u.skipGlyph.Image))
end

-- 6. a prompt on gamepad Y (the bike's Ride, the garage's Take to track) keeps Y: the card's Y does
-- nothing and its picture goes while the prompt is up; Return, B and the buttons still work
do
	local t, w, u = client({ device = "gamepad" })
	w.attrs.PlotIndex = 1
	w.run(SETTLE_TICKS)
	local step, shown = t.get()
	check(shown and step == 1, "prompt: no card (shown %s, step %s)", tostring(shown), tostring(step))
	local ride = { Parent = {}, Enabled = true, GamepadKeyCode = "ButtonY", KeyboardKeyCode = "E", ActionText = "Ride" }
	local drive = { Parent = {}, Enabled = true, GamepadKeyCode = "ButtonX", KeyboardKeyCode = "E", ActionText = "Drive" }
	t.prompt(drive, true)
	check(u.nextGlyph.Visible == true, "prompt: a ButtonX prompt hid the Y picture")
	local r = w.press("TutorialNext", "ButtonY")
	step = t.get()
	check(r == "Sink" and step == 2, "prompt: Y with only a ButtonX prompt up: %s, step %s, want step 2", tostring(r), tostring(step))
	t.prompt(ride, true)
	check(u.nextGlyph.Visible == false, "prompt: the Y picture stayed beside NEXT while Ride shows Y")
	check(u.skipGlyph.Visible == true, "prompt: the B picture went with a Y prompt up")
	r = w.press("TutorialNext", "ButtonY")
	local r2 = w.press("TutorialNext", "ButtonY", "End")
	step = t.get()
	check(r == "Pass" and r2 == "Pass" and step == 2, "prompt: Y under a Ride prompt: %s / %s, step %s, want Pass and step 2", tostring(r), tostring(r2), tostring(step))
	-- Return still turns the card; on the last card a Y under the prompt never finishes the guide
	for _ = step, STEPS - 1 do
		w.press("TutorialNext", "Return")
	end
	step = t.get()
	check(step == STEPS, "prompt: Return did not reach the last card (step %s)", tostring(step))
	r = w.press("TutorialNext", "ButtonY")
	w.run(1)
	_, shown = t.get()
	check(r == "Pass" and shown and w.fired == 0, "prompt: Y on LET'S GO under a Ride prompt finished the guide (%s, shown %s, %d TutorialDone)", tostring(r), tostring(shown), w.fired)
	-- a prompt destroyed while shown no longer holds the key
	ride.Parent = nil
	r = w.press("TutorialNext", "ButtonY")
	check(r == "Sink" and w.fired == 1, "prompt: a destroyed prompt still held Y (%s, %d TutorialDone)", tostring(r), w.fired)
	-- hidden again: the picture comes back on the next card
	local t2, w2, u2 = client({ device = "gamepad" })
	w2.attrs.PlotIndex = 1
	w2.run(SETTLE_TICKS)
	local take = { Parent = {}, Enabled = true, GamepadKeyCode = "ButtonY", KeyboardKeyCode = "F", ActionText = "Take to track" }
	t2.prompt(take, true)
	check(u2.nextGlyph.Visible == false, "prompt: Take to track left the Y picture beside NEXT")
	t2.prompt(take, false)
	check(u2.nextGlyph.Visible == true, "prompt: the Y picture did not come back when Take to track hid")
	r = w2.press("TutorialNext", "ButtonY")
	step = t2.get()
	check(r == "Sink" and step == 2, "prompt: Y after the prompt hid: %s, step %s", tostring(r), tostring(step))
end

C.finish()
