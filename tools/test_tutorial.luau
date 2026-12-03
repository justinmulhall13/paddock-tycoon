--!strict
-- The how-to-play cards (src/client/UI/TutorialSteps.luau, drawn by UI/Tutorial): the words, when
-- a card may show and where it goes on the screen. Run from the repo root:
--   luau tools/test_tutorial.luau
-- Checks: 4 to 6 short steps in plain ASCII (no emoji); no abbreviations (an all-capitals word is
-- allowed only as the caption of a real button or label it names: PADDOCK, HQ, SHOP, NEXT RACE,
-- GO TO RACE, LET'S GO); the Grand Prix interval comes from Config/Races and is never written into
-- the words; the content the owner asked for (PADDOCK teleports you home, how often races start,
-- NEXT RACE and GO TO RACE, laps pay cash, pads build the paddock and unlock vehicles, HQ and
-- SHOP in one sentence each); the show / wait / never rule (the claim screen and its TEAM ...
-- IS YOURS confirmation are never covered); card placement beside a target, clear of the side
-- menu and the touch controls, on screen and on whole pixels. Errors (exit status 1) on any
-- failure.
local TutorialSteps = require("../src/client/UI/TutorialSteps")
local Races = require("../src/shared/Config/Races")

local failures = 0
local checks = 0
local function check(ok: boolean, msg: string, ...: any)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

type Step = TutorialSteps.Step
type Box = TutorialSteps.Box
type Gate = TutorialSteps.Gate

local steps = TutorialSteps.steps(Races.INTERVAL)

-- (a) a brief tutorial
check(#steps >= 4 and #steps <= 6, "%d steps, want 4 to 6", #steps)

-- (b) short and plain
for i, s in steps do
	check(#s.title > 0 and #s.title <= 24, "step %d: title %q is %d characters (24 at most)", i, s.title, #s.title)
	check(#s.body > 0 and #s.body <= 150, "step %d: body is %d characters (150 at most)", i, #s.body)
	for _, text in { s.title, s.body } do
		check(string.find(text, "[\128-\255]") == nil, "step %d: %q is not plain ASCII (emoji?)", i, text)
	end
	check(type(s.targets) == "table", "step %d: no targets list", i)
end

-- (c) whole words. An all-capitals run of 2 or more letters is an abbreviation (as
-- test_vehicle_words), unless it is the caption of something real on the screen that the words
-- name: the side buttons, the NEXT RACE pill, the GO TO RACE button and this card's own buttons.
local CAPTIONS = { PADDOCK = true, HQ = true, SHOP = true, FIND = true, NEXT = true, RACE = true, GO = true, TO = true, LET = true, S = true }
-- titles and the counter are all capitals by style: plain words only
local TITLE_WORDS = {
	EARN = true,
	CASH = true,
	BUILD = true,
	YOUR = true,
	GET = true,
	HOME = true,
	FAST = true,
	GRAND = true,
	PRIX = true,
	AND = true,
	STEP = true,
	OF = true,
	SKIP = true,
}
local function capsWord(text: string, extra: { [string]: boolean }?): string?
	for word in string.gmatch(text, "%a+") do
		if #word >= 2 and string.upper(word) == word and not CAPTIONS[word] and not (extra and extra[word]) then
			return word
		end
	end
	return nil
end
local BANNED = { "%f[%a]mins?%f[%A]", "%f[%a]secs?%f[%A]", "%f[%a]approx", "etc%.", "e%.g%.", "/s%f[%W]", "%f[%a]GP%f[%A]", "&" }
local function banned(text: string): string?
	local lower = string.lower(text)
	for _, pat in BANNED do
		if string.find(lower, string.lower(pat)) or string.find(text, pat) then
			return pat
		end
	end
	return nil
end
local shown: { string } = { TutorialSteps.NEXT, TutorialSteps.SKIP, TutorialSteps.DONE, TutorialSteps.counter(3, #steps) }
for _, s in steps do
	table.insert(shown, s.body)
	local word = capsWord(s.title, TITLE_WORDS)
	check(word == nil, "title %q: %q is not a plain word", s.title, tostring(word))
end
for _, text in shown do
	local word = capsWord(text, TITLE_WORDS)
	check(word == nil, "%q has the abbreviation %q", text, tostring(word))
	local pat = banned(text)
	check(pat == nil, "%q has a short form (%s)", text, tostring(pat))
end
check(capsWord("Press the GP button") == "GP", "capsWord: GP passed")
check(banned("every 15 mins") ~= nil, "banned: mins passed")
check(banned("km/h") == nil, "banned: km/h failed")

-- (d) the interval is read, never written in
local function joined(list: { Step }): string
	local out = {}
	for _, s in list do
		table.insert(out, s.body)
	end
	return table.concat(out, " ")
end
check(string.find(joined(TutorialSteps.steps(600)), "every 10 minutes", 1, true) ~= nil, "a 10-minute interval does not read every 10 minutes")
check(string.find(joined(TutorialSteps.steps(1200)), "every 20 minutes", 1, true) ~= nil, "a 20-minute interval does not read every 20 minutes")
local want = ("every %d minutes"):format(Races.INTERVAL // 60)
check(string.find(joined(steps), want, 1, true) ~= nil, "the real interval does not read %q", want)
check(TutorialSteps.minutes(60) == "1 minute", "minutes(60) reads %q", TutorialSteps.minutes(60))
check(TutorialSteps.minutes(15 * 60) == "15 minutes", "minutes(900) reads %q", TutorialSteps.minutes(15 * 60))
check(TutorialSteps.minutes(10) == "1 minute", "minutes(10) reads %q (never 0)", TutorialSteps.minutes(10))
check(TutorialSteps.counter(2, 5) == "STEP 2 OF 5", "counter reads %q", TutorialSteps.counter(2, 5))

-- (e) what the owner asked to be told
local function targets(s: Step, t: string): boolean
	for _, x in s.targets do
		if x == t then
			return true
		end
	end
	return false
end
local function stepWith(t: string): Step?
	for _, s in steps do
		if targets(s, t) then
			return s
		end
	end
	return nil
end
local home = stepWith("PADDOCK")
check(home ~= nil, "no step rings PADDOCK")
if home then
	local b = string.lower(home.body)
	check(string.find(b, "teleport", 1, true) ~= nil and string.find(b, "paddock", 1, true) ~= nil, "the PADDOCK step does not say it teleports you to your paddock")
	check(string.find(home.body, "PADDOCK", 1, true) ~= nil, "the PADDOCK step does not name the button")
end
local race = stepWith("nextRace")
check(race ~= nil, "no step rings NEXT RACE")
if race then
	check(string.find(race.body, "NEXT RACE", 1, true) ~= nil, "the race step does not name NEXT RACE")
	check(string.find(race.body, "GO TO RACE", 1, true) ~= nil, "the race step does not say how to join (GO TO RACE)")
	check(string.find(race.body, want, 1, true) ~= nil, "the race step does not say how often races start")
end
local function sentencesWith(word: string): number
	local n = 0
	for _, s in steps do
		for sentence in string.gmatch(s.body, "[^%.]+") do
			if string.find(sentence, "%f[%a]" .. word .. "%f[%A]") then
				n += 1
			end
		end
	end
	return n
end
check(sentencesWith("HQ") == 1, "HQ is in %d sentences, want exactly 1", sentencesWith("HQ"))
check(sentencesWith("SHOP") == 1, "SHOP is in %d sentences, want exactly 1", sentencesWith("SHOP"))
check(stepWith("HQ") ~= nil and stepWith("SHOP") ~= nil, "HQ and SHOP are not ringed")
check(stepWith("cash") ~= nil, "no step rings the cash panel")
local all = string.lower(joined(steps))
check(string.find(all, "lap", 1, true) ~= nil and string.find(all, "cash", 1, true) ~= nil, "no step says laps pay cash")
check(string.find(all, "pads", 1, true) ~= nil and string.find(all, "vehicles", 1, true) ~= nil, "no step says the pads build and unlock vehicles")
local VALID: { [string]: boolean } = { cash = true, PADDOCK = true, HQ = true, SHOP = true, ["FIND NEXT"] = true, nextRace = true }
-- the pad guide is off until FIND NEXT is pressed (Controllers/PadGuide, 2026-12-03): the pads step
-- names the button and rings it
local padsStep = stepWith("FIND NEXT")
check(padsStep ~= nil and string.find(padsStep.body, "FIND NEXT", 1, true) ~= nil and string.find(string.lower(padsStep.body), "pads", 1, true) ~= nil, "the buy pads step does not name and ring FIND NEXT")
for i, s in steps do
	check(#s.targets <= 2, "step %d rings %d targets (the card draws 2 at most)", i, #s.targets)
	for _, t in s.targets do
		check(VALID[t] == true, "step %d: unknown target %q", i, t)
	end
end

-- (f) when a card may show
local function gate(over: { [string]: any }): string
	local g: { [string]: any } = {
		seen = false,
		replay = false,
		plot = true,
		openPanel = nil,
		lobbyOpen = false,
		driving = false,
		raceLocked = false,
		resultsUp = false,
		celebrating = false,
	}
	for k, v in over do
		g[k] = v
	end
	if over.seen == "nil" then
		g.seen = nil
	end
	return TutorialSteps.gate(g :: any)
end
check(gate({}) == "show", "all clear: %s", gate({}))
check(gate({ seen = "nil" }) == "never", "seen nil (an older server): %s", gate({ seen = "nil" }))
check(gate({ seen = true }) == "never", "seen: %s", gate({ seen = true }))
check(gate({ seen = true, replay = true }) == "show", "seen and replayed: %s", gate({ seen = true, replay = true }))
check(gate({ seen = "nil", replay = true }) == "show", "replayed before the flag arrived: %s", gate({ seen = "nil", replay = true }))
check(gate({ plot = false }) == "wait", "no paddock yet (the CHOOSE YOUR TEAM panel): %s", gate({ plot = false }))
check(gate({ openPanel = "Lobby" }) == "wait", "the TEAM ... IS YOURS confirmation: %s", gate({ openPanel = "Lobby" }))
check(gate({ lobbyOpen = true }) == "wait", "the claim panel open: %s", gate({ lobbyOpen = true }))
for _, panel in { "Tablet", "Shop", "Rewards", "Offer", "RacePicker" } do
	check(gate({ openPanel = panel }) == "wait", "%s open: %s", panel, gate({ openPanel = panel }))
end
for _, k in { "driving", "raceLocked", "resultsUp", "celebrating" } do
	check(gate({ [k] = true }) == "wait", "%s: %s", k, gate({ [k] = true }))
	check(gate({ [k] = true, seen = true }) == "never", "%s after seen: %s", k, gate({ [k] = true, seen = true }))
end

-- (g) where the card goes
local function overlaps(a: Box, b: Box): boolean
	return a.l < b.r and a.r > b.l and a.t < b.b and a.b > b.t
end
local function cardAt(x: number, y: number, w: number, h: number): Box
	return { l = x, t = y, r = x + w, b = y + h }
end
local function whole(x: number, y: number): boolean
	return x == math.floor(x) and y == math.floor(y)
end
local function onScreen(c: Box, W: number, H: number, margin: number): boolean
	return c.l >= margin and c.t >= margin and c.r <= W - margin and c.b <= H - margin
end
do -- a side button on a desktop: right of it
	local W, H, w, h = 1280, 720, 400, 190
	local t: Box = { l = 8, t = 150, r = 52, b = 194 }
	local x, y = TutorialSteps.place(W, H, w, h, t, {}, 0, 12)
	local c = cardAt(x, y, w, h)
	check(whole(x, y), "button: not whole pixels (%s, %s)", tostring(x), tostring(y))
	check(x >= t.r and not overlaps(c, t), "button: card at %d, %d is not right of the button", x, y)
	check(y == t.t, "button: card top %d, want level with the button (%d)", y, t.t)
	check(onScreen(c, W, H, 12), "button: card off screen")
end
do -- the same button inside the side menu: the card clears the whole menu
	local W, H, w, h = 1280, 720, 400, 190
	local t: Box = { l = 8, t = 150, r = 52, b = 194 }
	local side: Box = { l = 0, t = 40, r = 190, b = 420 }
	local x, y = TutorialSteps.place(W, H, w, h, t, { side }, 0, 12)
	local c = cardAt(x, y, w, h)
	check(not overlaps(c, side) and not overlaps(c, t), "menu: card at %d, %d covers the side menu", x, y)
	check(x == side.r + 12, "menu: card at x %d, want just right of the menu (%d)", x, side.r + 12)
	check(onScreen(c, W, H, 12), "menu: card off screen")
end
do -- the NEXT RACE pill in the top-right corner: below it, right edges lined up
	local W, H, w, h = 1280, 720, 400, 190
	local t: Box = { l = 1100, t = 64, r = 1268, b = 98 }
	local x, y = TutorialSteps.place(W, H, w, h, t, {}, 0, 12)
	local c = cardAt(x, y, w, h)
	check(whole(x, y), "pill: not whole pixels")
	check(y >= t.b and not overlaps(c, t), "pill: card at %d, %d is not below the pill", x, y)
	check(c.r == t.r, "pill: card right edge %d, want the pill's (%d)", c.r, t.r)
	check(onScreen(c, W, H, 12), "pill: card off screen")
	-- a toast under the pill: the card slides down past it
	local toast: Box = { l = 960, t = 106, r = 1268, b = 170 }
	local x2, y2 = TutorialSteps.place(W, H, w, h, t, { toast }, 0, 12)
	local c2 = cardAt(x2, y2, w, h)
	check(not overlaps(c2, toast) and not overlaps(c2, t) and onScreen(c2, W, H, 12), "pill: card at %d, %d covers a toast or left the screen", x2, y2)
end
do -- a phone: above the thumbstick reserve, or centred, never off screen
	local W, H = 640, 360
	local w, h = math.ceil(400 * 0.88), math.ceil(190 * 0.88)
	local reserve = math.floor(0.4 * H)
	for _, t in { { l = 8, t = 60, r = 52, b = 104 }, { l = 470, t = 20, r = 628, b = 48 } } :: { Box } do
		local x, y = TutorialSteps.place(W, H, w, h, t, {}, reserve, 12)
		local c = cardAt(x, y, w, h)
		check(whole(x, y), "phone: not whole pixels")
		check(onScreen(c, W, H, 12) or (c.l >= 0 and c.t >= 0 and c.r <= W and c.b <= H), "phone: card at %d, %d off screen", x, y)
		check(c.b <= H - reserve - 12 or (x == math.floor((W - w) / 2)), "phone: card at %d, %d sits on the thumbstick without falling back", x, y)
		check(not overlaps(c, t), "phone: card covers its target")
	end
end
do -- no target: centred
	local W, H, w, h = 1280, 720, 400, 190
	local x, y = TutorialSteps.place(W, H, w, h, nil, {}, 0, 12)
	check(x == (W - w) // 2 and y == (H - h) // 2, "no target: card at %d, %d, want centred", x, y)
	local x2, y2 = TutorialSteps.place(1281, 721, 401, 191, nil, {}, 0, 12)
	check(whole(x2, y2), "no target: odd sizes not on whole pixels")
	local _, y3 = TutorialSteps.place(W, H, w, h, nil, {}, 288, 12)
	check(y3 + h <= H - 288, "no target on touch: card at y %d sits on the thumbstick", y3)
end

if failures > 0 then
	print(("test_tutorial: %d of %d checks failed"):format(failures, checks))
	error("test_tutorial failed")
end
print(("test_tutorial: %d checks, 0 failures"):format(checks))
