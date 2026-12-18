--!nocheck
-- The calm race screen (src/client/UI/RaceCalm.luau; owner's play-test 2026-12-03: "Theres too
-- much going on on the screen during races like im getting face fucked. Get rid of name tags while
-- racing and the start lights are way too OD."): who gets it, what a toast does on it, which rows
-- the compact timing tower lists; then, on the real sources, that the start lights are a small row
-- of lamps (no START SEQUENCE panel) and that GhostCars, TopBar and Notify follow RaceCalm.
-- tools/services/race_tags.luau runs the real GhostCars on a racer's screen.
-- Run (repo root; tools/test_services.sh runs it):
--   luau tools/test_race_calm.luau -a "$(cat src/client/UI/RaceHud.luau)" "$(cat src/client/Controllers/GhostCars.luau)" "$(cat src/client/UI/TopBar.luau)" "$(cat src/client/UI/Notify.luau)" "$(cat src/client/UI/DriveHud.luau)" \
--     "$(cat src/client/UI/RaceHudParts/Layout.luau)" "$(cat src/client/UI/RaceHudParts/Helpers.luau)" "$(cat src/client/UI/RaceHudParts/Build.luau)" "$(cat src/client/UI/RaceHudParts/Picker.luau)"
-- (RaceHud's four parts, UI/RaceHudParts, come last: the RaceHud checks read the module and its
-- parts as one text.)
-- Errors (exit status 1) on any failure.
local RaceCalm = require("../src/client/UI/RaceCalm")

local raceHud, ghostCars, topBar, notify, driveHud = ...
local raceHudParts = table.pack(select(6, ...))
local failures, checks = 0, 0
local function check(ok: boolean, msg: string, ...)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

------------------------------------------------------------------------------------------------
-- racer: grid to flag, held by the race, or sitting in a race car not let go

for _, s in { "Grid", "Lights", "Racing", "Finishing" } do
	check(RaceCalm.racer(s, true, nil, nil), "%s, entered: a racer", s)
	check(not RaceCalm.racer(s, false, nil, nil), "%s, not entered, on foot: a spectator", s)
	check(RaceCalm.racer(s, false, "Race", nil), "%s, seated in a race car not let go: a racer (the safety net)", s)
	check(not RaceCalm.racer(s, false, "Race", true), "%s, in a race car the race let go (RaceDone): not a racer", s)
	check(not RaceCalm.racer(s, false, "Plot", nil), "%s, in a plot car: not a racer", s)
end
for _, s in { "Idle", "Open", "Results", 7, nil } do
	check(not RaceCalm.racer(s, true, "Race", nil), "%s: never a racer's screen", tostring(s))
end

------------------------------------------------------------------------------------------------
-- toasts

local function fate(kind, tag, racer)
	return RaceCalm.toast(kind, tag, racer)
end
for _, k in { "Info", "Good", "Bad", "Gold" } do
	check(fate(k, nil, false) == "show", "off the race screen a %s toast shows", k)
	check(fate(k, "RaceNews", false) == "show", "off the race screen race news (%s) shows", k)
	check(fate(k, "Race", true) == "show", "racing: a toast the race sends on purpose (%s) shows", k)
	check(fate(k, "RaceNews", true) == "drop", "racing: race news (%s) is dropped", k)
end
check(fate("Bad", nil, true) == "show", "racing: a refusal or a penalty (Bad) shows")
check(fate("Info", nil, true) == "show", "racing: an answer to the driver (Info: Use QUIT RACE to leave the race) shows")
check(fate("Gold", nil, true) == "hold", "racing: money (Gold: your drivers earned ...) waits")
check(fate("Good", nil, true) == "hold", "racing: a thank-you (Good) waits")
check(RaceCalm.TOAST_RACING == 1, "racing: one toast at a time (%d)", RaceCalm.TOAST_RACING)

------------------------------------------------------------------------------------------------
-- the compact tower

local function same(a, b)
	if #a ~= #b then
		return false
	end
	for i = 1, #a do
		if a[i] ~= b[i] then
			return false
		end
	end
	return true
end
local function show(t)
	return "{" .. table.concat(t, ", ") .. "}"
end
local cases = {
	{ n = 3, mine = 3, want = { 1, 2, 3 } },
	{ n = 12, mine = nil, want = { 1, 2, 3, 4, 5 } },
	{ n = 12, mine = 1, want = { 1, 2, 3, 4, 5 } },
	{ n = 12, mine = 3, want = { 1, 2, 3, 4, 5 } },
	{ n = 12, mine = 4, want = { 1, 2, 3, 4, 5 } },
	{ n = 12, mine = 6, want = { 1, 4, 5, 6, 7 } },
	{ n = 12, mine = 11, want = { 1, 9, 10, 11, 12 } },
	{ n = 12, mine = 12, want = { 1, 9, 10, 11, 12 } },
	{ n = 6, mine = 6, want = { 1, 3, 4, 5, 6 } },
}
for _, c in cases do
	local got = RaceCalm.towerRows(c.n, c.mine)
	check(same(got, c.want), "tower of %d, you P%s: rows %s (want %s)", c.n, tostring(c.mine), show(got), show(c.want))
end
for n = 1, 12 do
	for mine = 1, n do
		local rows = RaceCalm.towerRows(n, mine)
		local has1, hasMe, ahead, behind = false, false, mine == 1, mine == n
		for i, p in rows do
			has1 = has1 or p == 1
			hasMe = hasMe or p == mine
			ahead = ahead or p == mine - 1
			behind = behind or p == mine + 1
			check(i == 1 or p > rows[i - 1], "tower %d / P%d: positions in order", n, mine)
			check(p >= 1 and p <= n, "tower %d / P%d: P%d is in the field", n, mine, p)
		end
		check(#rows == math.min(n, RaceCalm.TOWER_ROWS), "tower %d / P%d: %d rows", n, mine, #rows)
		check(has1 and hasMe and ahead and behind, "tower %d / P%d: the leader, you, the car ahead and the car behind", n, mine)
	end
end
local TOWER_OLD, TOWER_NEW = 28 + 4 + 12 * 26, 28 + 4 + RaceCalm.TOWER_ROWS * 26
print(("tower: 272 x %d px, was 272 x %d on a full grid"):format(TOWER_NEW, TOWER_OLD))
check(TOWER_NEW <= TOWER_OLD / 2, "the tower is at most half its old height (%d px, was %d)", TOWER_NEW, TOWER_OLD)

------------------------------------------------------------------------------------------------
-- the sources

if type(raceHud) ~= "string" or type(ghostCars) ~= "string" or type(topBar) ~= "string" or type(notify) ~= "string" or type(driveHud) ~= "string" then
	print("usage: see the header (the sources go on the command line)")
	error("no sources on the command line", 0)
end
check(raceHudParts.n == 4, "RaceHud's four parts (UI/RaceHudParts) follow the five sources (%d given)", raceHudParts.n)
for i = 1, raceHudParts.n do
	raceHud ..= "\n" .. tostring(raceHudParts[i])
end
-- the start lights: Build.lights' sizes
local lampD, gap, pad = string.match(raceHud, "function Build%.lights.-local lampD, gap, pad = (%d+), (%d+), (%d+)")
lampD, gap, pad = tonumber(lampD), tonumber(gap), tonumber(pad)
check(lampD ~= nil, "RaceHud: Build.lights has its lamp sizes")
if lampD then
	local w, h = 5 * lampD + 4 * gap + 2 * pad, lampD + 16
	local old = 352 * 156
	print(("start lights: %d x %d px (%d px2), was 352 x 156 (%d px2): %.0f %%"):format(w, h, w * h, old, 100 * w * h / old))
	check(w * h <= old / 4, "the start lights take at most a quarter of the old panel (%d of %d px2)", w * h, old)
	check(lampD >= 20, "the lamps stay readable (%d px)", lampD)
end
for _, word in { "START SEQUENCE", "FORMING THE GRID", "LIGHTS OUT", "tagsUnderGantry" } do
	check(not string.find(raceHud, '"' .. word .. '"', 1, true) and not string.find(raceHud, word .. "(", 1, true), "RaceHud: no %s any more", word)
end
check(string.find(raceHud, "s == Races.States.Lights and litNow >= 0", 1, true) ~= nil, "RaceHud: the lights show only while lit in sequence (not on the grid, not after lights out)")
check(string.find(ghostCars, "calmStep(RaceCalm.view(), scanned)", 1, true) ~= nil, "GhostCars: every frame follows RaceCalm.view()")
check(string.find(ghostCars, "if not calmOn and (next(raceGhosts)", 1, true) ~= nil, "GhostCars: no tag stacking on a racer's screen")
check(string.find(topBar, "if RaceCalm.view() then\n\t\treturn true", 1, true) ~= nil, "TopBar: the column slides out for a racer from the grid")
check(string.find(notify, "RaceCalm.toast(k, tag, lookRacing())", 1, true) ~= nil, "Notify: every toast goes through RaceCalm.toast")
check(string.find(notify, "if racing then RaceCalm.TOAST_RACING else MAX_VISIBLE", 1, true) ~= nil, "Notify: one toast at a time while racing")
check(string.find(driveHud, 'car:GetAttribute("Mode") == "Race"', 1, true) ~= nil, "DriveHud: the side panel follows the race car")

print(("race_calm: %d checks, %d failures"):format(checks, failures))
if failures > 0 then
	error(("%d race_calm check(s) failed"):format(failures), 0)
end
