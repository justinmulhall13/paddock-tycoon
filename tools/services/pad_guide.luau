--!nocheck
-- The pad guide on demand (Controllers/PadGuide): the REAL controller with the real PadGuidePick,
-- World and Format, loose mock Instances, and stand-ins for State, Net, Notify, TopBar and the
-- services it uses. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/pad_guide.luau -a "$(cat src/client/Controllers/PadGuide.luau)"
--
-- 2026-12-03, the owner: the trail of lights to the next affordable pad was always on and too much;
-- it should only come up once a FIND NEXT button is pressed. Checks:
--   * FIND NEXT is on the side menu (TopBar.registerButton) and DPadLeft is bound to it
--   * with a pad affordable and nothing pressed, no trail, ring or arrow ever shows
--   * a press shows them at once and lights the button; a second press takes them away
--   * walking onto the pad (it buys) ends the lead, and the next affordable pad does not light up
--   * the lead ends on its own after PadGuidePick.TIMEOUT, and on entering a race
--   * nothing affordable: a press draws nothing and one Info toast says how much more cash
--   * the gamepad key does what the button does, but passes on while a panel, the how-to-play cards
--     or the gamepad's menu selection has it (there DPadLeft moves the selection)
--   * a press right after buying a pad by walking onto it (before PadSpots drop it) leads to the next
--     pad and keeps leading there, not back to the bought pad underfoot
--   * a Grand Prix finisher let go at the leaderboards (RaceFinished) may use FIND NEXT again
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3, CFrame = Shim.Vector3, Shim.CFrame
local Pick = require("../../src/client/Controllers/PadGuidePick")
local World = require("../../src/shared/Config/World")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/pad_guide.luau -a "$(cat src/client/Controllers/PadGuide.luau)"'
local HOOK = "PadGuide._test = { look = function() return { shown = shown, asked = asked, folder = folder, target = targetId } end }"
local source = SvcLoad.source((...), "PadGuide", USAGE, HOOK)
local C = SvcLoad.checker("pad_guide")
local check = C.check

-- Loose Instances: any property can be set and read back; the few methods the guide calls.
local function inst(class)
	local o = { ClassName = class, Name = class, children = {} }
	return setmetatable(o, {
		__index = function(_, k)
			if k == "IsA" then
				return function(self, c)
					return self.ClassName == c or (c == "BasePart" and self.ClassName == "Part")
						or (c == "GuiObject" and self.ClassName == "Frame")
				end
			elseif k == "FindFirstChild" then
				return function(self, n)
					return self.children[n]
				end
			elseif k == "FindFirstChildOfClass" then
				return function(self, c)
					for _, ch in self.children do
						if ch.ClassName == c then
							return ch
						end
					end
					return nil
				end
			elseif k == "WaitForChild" then
				return function(self, n)
					return self.children[n]
				end
			end
			return nil
		end,
	})
end

local function world(): any
	local spot = World.Plots[1]
	return CFrame.new(spot.x, World.GROUND_Y, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0)
end

-- A fresh controller: the player on plot 1 standing at plot-local (lx, lz), `cash` in hand.
local function boot(cash)
	local sched = SvcLoad.sched()
	local toasts, active, buttons, binds, warnings = {}, {}, {}, {}, {}
	local attrs = { PlotIndex = 1 }
	local attrSignals = {}
	local function attrSignal(k)
		attrSignals[k] = attrSignals[k] or SvcLoad.signal(sched)
		return attrSignals[k]
	end
	local root = inst("Part")
	root.Name = "HumanoidRootPart"
	root.Position = world():PointToWorldSpace(Vector3.new(0, 3, 0))
	local hum = inst("Humanoid")
	local char = inst("Model")
	char.children.HumanoidRootPart = root
	char.children.Humanoid = hum
	local playerGui = inst("PlayerGui")
	local player = inst("Player")
	player.Character = char
	player.children.PlayerGui = playerGui
	player.GetAttribute = function(_, k)
		return attrs[k]
	end
	player.GetAttributeChangedSignal = function(_, k)
		return attrSignal(k)
	end
	local gui = { SelectedObject = nil }
	local spotsEvent = SvcLoad.signal(sched)
	local state = { synced = true, cash = cash }
	local ws = {
		Raycast = function()
			return nil
		end,
		BulkMoveTo = function() end,
		FindFirstChild = function()
			return nil
		end,
		CurrentCamera = nil,
	}
	local path = { Status = "NoPath" }
	function path.ComputeAsync() end
	function path.GetWaypoints()
		return {}
	end
	local PadGuide, env = SvcLoad.load(source, "PadGuide", {
		sched = sched,
		warnings = warnings,
		quiet = true,
		stubs = {
			["Shared.Net.Net"] = {
				event = function(name)
					assert(name == "PadSpots", "unexpected event " .. name)
					return { OnClientEvent = spotsEvent }
				end,
			},
			["Shared.Config.World"] = World,
			["Shared.Util.Format"] = Format,
			[".State"] = setmetatable({
				get = function(k)
					return state[k]
				end,
			}, {
				__index = function(_, k)
					if k == "synced" then
						return state.synced
					end
					return nil
				end,
			}),
			["Services.PadGuidePick"] = Pick,
			[".UI.Notify"] = {
				show = function(text, kind)
					table.insert(toasts, { text = text, kind = kind })
				end,
			},
			[".UI.TopBar"] = {
				registerButton = function(name, icon, cb)
					buttons[name] = { icon = icon, cb = cb }
					return inst("TextButton")
				end,
				setActive = function(name, on)
					active[name] = on
				end,
			},
		},
		services = {
			Players = { LocalPlayer = player },
			PathfindingService = {
				CreatePath = function()
					return path
				end,
			},
			TweenService = {
				Create = function()
					return { Play = function() end, Pause = function() end }
				end,
			},
			RunService = { RenderStepped = SvcLoad.signal(sched) },
			GuiService = gui,
			ContextActionService = {
				BindAction = function(_, name, fn, touch, ...)
					binds[name] = { fn = fn, touch = touch, keys = { ... } }
				end,
			},
		},
		globals = {
			Instance = { new = inst },
			RaycastParams = {
				new = function()
					return {}
				end,
			},
			TweenInfo = {
				new = function()
					return {}
				end,
			},
			Color3 = {
				fromRGB = function(r, g, b)
					return { r, g, b }
				end,
			},
			UDim2 = {
				fromOffset = function(x, y)
					return { x, y }
				end,
			},
			UDim = {
				new = function(a, b)
					return { a, b }
				end,
			},
			Vector2 = {
				new = function(x, y)
					return { x, y }
				end,
			},
		},
	})
	env.workspace.Raycast = ws.Raycast
	env.workspace.BulkMoveTo = ws.BulkMoveTo
	env.workspace.FindFirstChild = ws.FindFirstChild
	sched.run(PadGuide.init)
	local h = {
		sched = sched,
		t = PadGuide._test,
		ws = env.workspace,
		toasts = toasts,
		active = active,
		buttons = buttons,
		binds = binds,
		warnings = warnings,
		state = state,
		attrs = attrs,
		gui = gui,
	}
	function h.spots(list)
		spotsEvent._fire(1, list)
		sched.advance(0)
	end
	function h.at(lx, lz)
		root.Position = world():PointToWorldSpace(Vector3.new(lx, 3, lz))
	end
	function h.press()
		sched.run(function()
			buttons["FIND NEXT"].cb()
		end)
	end
	function h.drawn()
		local look = h.t.look()
		return look.shown and look.folder.Parent == env.workspace
	end
	function h.setAttr(k, v)
		attrs[k] = v
		if attrSignals[k] then
			attrSignals[k]._fire()
		end
	end
	return h
end

local SPOTS = {
	{ id = "Shoes", x = 30, y = 0.4, z = 0, price = 25 },
	{ id = "Roadster", x = -60, y = 0.4, z = 40, price = 40 },
}

-- 1. the button and the gamepad key are there
do
	local h = boot(100)
	local b = h.buttons["FIND NEXT"]
	check(b ~= nil and type(b.cb) == "function", "no FIND NEXT button on the side menu")
	local bind = h.binds.PadGuideFind
	check(bind ~= nil and bind.touch == false and table.find(bind.keys, "DPadLeft") ~= nil, "DPadLeft is not bound to FIND NEXT (no touch button)")
end

-- 2. off by default: a pad affordable, nothing pressed, nothing shows (the old guide showed at once)
do
	local h = boot(100)
	h.spots(SPOTS)
	h.sched.advance(5)
	check(not h.drawn(), "nothing pressed: the trail shows anyway")
	check(h.t.look().target == nil, "nothing pressed: the guide picked a pad")
	check(#h.toasts == 0, "nothing pressed: a toast")
	check(#h.warnings == 0, "warnings: %s", table.concat(h.warnings, " | "))
end

-- 3. a press leads at once (the cheapest affordable: the shoes), the button lit; a second press stops
do
	local h = boot(100)
	h.spots(SPOTS)
	h.sched.advance(1)
	h.press()
	check(h.drawn(), "pressed: no trail right away")
	check(h.t.look().target == "Shoes", "pressed: led to %s, wanted the cheapest affordable (Shoes)", tostring(h.t.look().target))
	check(h.active["FIND NEXT"] == true, "pressed: the button is not lit")
	h.sched.advance(2)
	check(h.drawn(), "the trail went within 2 s")
	h.press()
	check(not h.drawn(), "pressed again: the trail stays")
	check(h.active["FIND NEXT"] == false, "pressed again: the button stays lit")
	h.sched.advance(3)
	check(not h.drawn(), "stopped: the trail came back on its own")
	check(#h.toasts == 0, "a lead or a stop made a toast: %s", h.toasts[1] and h.toasts[1].text or "")
	check(#h.warnings == 0, "warnings: %s", table.concat(h.warnings, " | "))
end

-- 4. walking onto the pad buys it: the lead ends, and the next affordable pad does not light up
do
	local h = boot(100)
	h.spots(SPOTS)
	h.press()
	h.sched.advance(0.5)
	h.at(30, 0) -- onto the Shoes pad, on foot, with the cash
	h.sched.advance(0.3)
	check(not h.drawn(), "on the pad (it bought): the trail stays")
	h.state.cash = 75
	h.spots({ SPOTS[2] }) -- the server's PadSpots without the shoes
	h.at(20, 0)
	h.sched.advance(3)
	check(not h.drawn() and not h.t.look().asked, "bought: the guide went on to the next pad by itself")
	check(h.active["FIND NEXT"] == false, "bought: the button stays lit")
	-- the next press leads to the Roadster
	h.press()
	check(h.drawn() and h.t.look().target == "Roadster", "the next press: no lead to the Roadster")
end

-- 5. the server takes the pad away first (bought): the lead ends too
do
	local h = boot(100)
	h.spots(SPOTS)
	h.press()
	h.sched.advance(0.5)
	h.spots({ SPOTS[2] })
	h.sched.advance(0.5)
	check(not h.drawn() and not h.t.look().asked, "the led pad is gone: the lead goes on")
end

-- 6. the timeout, and a race
do
	local h = boot(100)
	h.spots(SPOTS)
	h.press()
	h.sched.advance(Pick.TIMEOUT - 1)
	check(h.drawn(), "the lead ended before its timeout")
	h.sched.advance(1.5)
	check(not h.drawn() and h.active["FIND NEXT"] == false, "the lead outlived its timeout")

	local r = boot(100)
	r.spots(SPOTS)
	r.press()
	r.sched.advance(0.5)
	r.setAttr("RaceEntered", "race-1")
	r.sched.advance(0.5)
	check(not r.drawn() and not r.t.look().asked, "entered a race: the lead goes on")
	r.setAttr("RaceEntered", nil)
	r.sched.advance(1)
	check(not r.drawn(), "back from the race: the trail came back by itself")
end

-- 7. a panel open hides it, and it comes back while the lead lasts
do
	local h = boot(100)
	h.spots(SPOTS)
	h.press()
	h.setAttr("OpenPanel", "HQ")
	h.sched.advance(0.5)
	check(not h.drawn(), "a panel open: the trail shows over it")
	h.setAttr("OpenPanel", nil)
	h.sched.advance(0.5)
	check(h.drawn(), "panel closed: the lead did not come back")
end

-- 8. nothing affordable: no trail, one Info toast with how much more the cheapest pad needs
do
	local h = boot(10)
	h.spots(SPOTS)
	h.press()
	h.sched.advance(1)
	check(not h.drawn() and not h.t.look().asked, "nothing affordable: something drawn")
	check(#h.toasts == 1 and h.toasts[1].kind == "Info", "nothing affordable: wanted one Info toast, got %d", #h.toasts)
	local text = h.toasts[1] and h.toasts[1].text or ""
	check(string.find(text, "$15", 1, true) ~= nil, "the toast does not say $15 more (Shoes $25, cash $10): %s", text)
	check(string.find(text, "^Need") == nil, "the toast reads as a failed buy (UI/Notify's cash nudge): %s", text)
	check(h.active["FIND NEXT"] ~= true, "nothing affordable: the button lit")
end

-- 9. off the plot: no trail, a toast saying to go back
do
	local h = boot(100)
	h.spots(SPOTS)
	h.at(0, 400) -- past the fence (plot-local |z| <= 250)
	h.press()
	check(not h.drawn() and #h.toasts == 1 and string.find(h.toasts[1].text, "paddock", 1, true) ~= nil, "off the plot: wanted a toast to go back to the paddock")
end

-- 10. the gamepad key works the button: Begin presses, End passes
do
	local h = boot(100)
	h.spots(SPOTS)
	local fn = h.binds.PadGuideFind.fn
	local r1
	h.sched.run(function()
		r1 = fn("PadGuideFind", "Begin", {})
	end)
	h.sched.advance(0.2)
	check(h.drawn() and r1 == "Sink", "DPadLeft: no lead")
	local r2
	h.sched.run(function()
		r2 = fn("PadGuideFind", "End", {})
	end)
	h.sched.advance(0.2)
	check(h.drawn() and r2 == "Pass", "DPadLeft let go: the lead stopped (only a new press stops it)")
	h.sched.run(function()
		fn("PadGuideFind", "Begin", {})
	end)
	h.sched.advance(0.2)
	check(not h.drawn(), "DPadLeft again: the lead stays")
end

-- 11. DPadLeft passes on while a panel is open, the how-to-play cards are up, or the gamepad's menu
-- selection is on a button: no lead (not even a hidden one), no toast, the selection keeps the key
do
	for _, case in { "panel", "tutorial", "selected" } do
		for _, cash in { 100, 10 } do
			local h = boot(cash)
			h.spots(SPOTS)
			if case == "panel" then
				h.setAttr("OpenPanel", "Shop")
			elseif case == "tutorial" then
				h.setAttr("TutorialOpen", true)
			else
				h.gui.SelectedObject = {}
			end
			local fn = h.binds.PadGuideFind.fn
			local r
			h.sched.run(function()
				r = fn("PadGuideFind", "Begin", {})
			end)
			h.sched.advance(0.3)
			check(r == "Pass", "%s (cash %d): DPadLeft was taken from the menu (%s)", case, cash, tostring(r))
			check(not h.t.look().asked and h.active["FIND NEXT"] ~= true, "%s (cash %d): DPadLeft started a lead behind it", case, cash)
			check(#h.toasts == 0, "%s (cash %d): DPadLeft toasted over it: %s", case, cash, h.toasts[1] and h.toasts[1].text or "")
			-- once it closes, the key works again
			h.setAttr("OpenPanel", nil)
			h.setAttr("TutorialOpen", nil)
			h.gui.SelectedObject = nil
			h.sched.run(function()
				r = fn("PadGuideFind", "Begin", {})
			end)
			h.sched.advance(0.3)
			check(r == "Sink", "%s (cash %d) closed: DPadLeft still passes", case, cash)
			if cash == 100 then
				check(h.drawn(), "%s closed: DPadLeft gave no lead", case)
			else
				check(#h.toasts == 1, "%s closed (cash 10): DPadLeft gave no toast", case)
			end
		end
	end
	-- the button itself still works with the selection on it (the gamepad's A presses it)
	local h = boot(100)
	h.spots(SPOTS)
	h.gui.SelectedObject = {}
	h.press()
	check(h.drawn(), "the button with the menu selection on it: no lead")
end

-- 12. a press right after a walk-on buy, before the server's PadSpots drop that pad: it leads to the
-- next pad (the Roadster), and goes on leading there, not back to the bought pad underfoot
do
	local h = boot(100)
	h.spots(SPOTS)
	h.sched.advance(0.5)
	h.at(30, 0) -- onto the Shoes pad on foot, with the cash: it buys
	h.sched.advance(0.3)
	h.state.cash = 75 -- still enough for the shoes again; PadSpots not resent yet
	h.press()
	local look = h.t.look()
	check(h.drawn() and look.asked and look.target == "Roadster", "pressed on the pad just bought: drawn %s, asked %s, target %s (wanted a lead to the Roadster)", tostring(h.drawn()), tostring(look.asked), tostring(look.target))
	check(h.active["FIND NEXT"] == true, "pressed on the pad just bought: the button is not lit")
	check(#h.toasts == 0, "pressed on the pad just bought: a toast: %s", h.toasts[1] and h.toasts[1].text or "")
	h.sched.advance(0.2)
	look = h.t.look()
	check(h.drawn() and look.target == "Roadster", "0.2 s on: drawn %s, target %s (wanted the Roadster)", tostring(h.drawn()), tostring(look.target))
	-- stepping off the bought pad (still listed, within 16 studs) does not turn the lead back to it
	h.at(20, 0)
	h.sched.advance(0.3)
	look = h.t.look()
	check(h.drawn() and look.target == "Roadster", "stepped off the bought pad: led to %s (wanted the Roadster)", tostring(look.target))
	-- PadSpots come without the shoes: the lead goes on to the Roadster
	h.spots({ SPOTS[2] })
	h.sched.advance(0.5)
	look = h.t.look()
	check(h.drawn() and look.target == "Roadster", "PadSpots came: the lead to the Roadster ended")
	check(#h.warnings == 0, "warnings: %s", table.concat(h.warnings, " | "))
end

-- 13. a Grand Prix finisher let go at the leaderboards (RaceFinished = RaceEntered, Races.held: the
-- race lane, 2026-12-03) is free of the race: FIND NEXT works again (back on their plot it leads);
-- still entered and not let go, a press says to finish the race first
do
	local h = boot(100)
	h.spots(SPOTS)
	h.sched.advance(0.5)
	h.setAttr("RaceEntered", "race-1")
	h.press()
	check(not h.drawn() and not h.t.look().asked, "in a race: FIND NEXT led")
	check(#h.toasts == 1 and h.toasts[1].text == "Finish the race first", "in a race: wanted the toast 'Finish the race first', got %s", h.toasts[1] and h.toasts[1].text or "none")
	h.setAttr("RaceFinished", "race-1")
	h.press()
	h.sched.advance(0.5)
	check(h.drawn() and h.t.look().asked, "let go at the leaderboards: FIND NEXT did not lead")
	check(#h.toasts == 1, "let go at the leaderboards: a second toast: %s", h.toasts[2] and h.toasts[2].text or "")
	-- a newer race entered (RaceEntered moves on): held again, the lead ends
	h.setAttr("RaceEntered", "race-2")
	h.sched.advance(0.5)
	check(not h.drawn() and not h.t.look().asked, "entered the next race: the lead goes on")
end

C.finish()
