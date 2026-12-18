--!nocheck
-- Spelled-out words on the drive HUD, the lap panel, the HQ tablet, the cash panel and the
-- how-to-play cards: a scan of the REAL client sources' string literals (comments skipped). From
-- the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/hud_words.luau -a "$(cat src/client/UI/RaceHud.luau)" \
--     "$(cat src/client/UI/DriveHud.luau)" "$(cat src/client/UI/Tablet.luau)" "$(cat src/client/UI/TopBar.luau)" \
--     "$(cat src/client/UI/Tutorial.luau)" "$(cat src/client/UI/TutorialSteps.luau)" \
--     "$(cat src/client/UI/TabletParts/Base.luau)" ... (the tablet's and RaceHud's parts, in FILES order)
--
-- (tools/test_tutorial.luau checks the cards' words more closely.)
--
-- Visible text has no abbreviations. The first pass spelled out THR / BRK / TC / ABS on the drive
-- HUD, but the lap panel's sector boxes still read "S1 / S2 / S3", the bike panel's cadence unit
-- read "RPM", the garage's assist notes said "ABS", and both cash readouts showed "+$12/s". This
-- fails on any literal that builds those again: an all-capitals unit or aid name (RPM, ABS, THR,
-- BRK, TC, DNF), the bare "S" sector prefix, or a "/s" per-second unit.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")

local C = SvcLoad.checker("hud_words")
local check = C.check

local USAGE = 'luau tools/services/hud_words.luau -a "$(cat src/client/UI/RaceHud.luau)" "$(cat src/client/UI/DriveHud.luau)" "$(cat src/client/UI/Tablet.luau)" "$(cat src/client/UI/TopBar.luau)" "$(cat src/client/UI/Tutorial.luau)" "$(cat src/client/UI/TutorialSteps.luau)"'
local args = { ... }
-- a module's parts (UI/TabletParts, UI/RaceHudParts) after the six modules: each ends with
-- "return <its name>" (or RETURNS)
local FILES = {
	"RaceHud",
	"DriveHud",
	"Tablet",
	"TopBar",
	"Tutorial",
	"TutorialSteps",
	"TabletParts/Base",
	"TabletParts/Grid",
	"TabletParts/Garage",
	"TabletParts/Team",
	"TabletParts/Season",
	"RaceHudParts/Layout",
	"RaceHudParts/Helpers",
	"RaceHudParts/Build",
	"RaceHudParts/Picker",
}
-- a part whose table is not named after its file
local RETURNS: { [string]: string } = { ["RaceHudParts/Build"] = "RaceHudBuild", ["RaceHudParts/Picker"] = "RaceHudPicker" }
-- fewer literals than this in a file means the lexer broke (the short tutorial files have fewer)
local MIN_LITERALS: { [string]: number } = { Tutorial = 20, TutorialSteps = 10, ["TabletParts/Grid"] = 8, ["RaceHudParts/Layout"] = 2, ["RaceHudParts/Helpers"] = 20 }
local DEFAULT_MIN = 50

-- The string literals of a Luau source, comments skipped: { text, line }.
local function literals(src: string): { { text: string, line: number, before: string, after: string } }
	local out = {}
	local i, n, line = 1, #src, 1
	local function longBracket(at: number): (number?, number?)
		-- "[", "=" * k, "[" at `at`: returns k and the index after the opening bracket
		local eq = string.match(src, "^%[(=*)%[", at)
		if eq then
			return #eq, at + #eq + 2
		end
		return nil, nil
	end
	while i <= n do
		local c = string.sub(src, i, i)
		if c == "\n" then
			line += 1
			i += 1
		elseif string.sub(src, i, i + 1) == "--" then
			local k, body = longBracket(i + 2)
			if k then
				local close = "]" .. string.rep("=", k) .. "]"
				local e = string.find(src, close, body, true) or n
				line += select(2, string.gsub(string.sub(src, i, e), "\n", ""))
				i = e + #close
			else
				local e = string.find(src, "\n", i, true) or n + 1
				i = e
			end
		elseif c == '"' or c == "'" or c == "`" then
			local startLine = line
			local j = i + 1
			local buf = {}
			while j <= n do
				local d = string.sub(src, j, j)
				if d == "\\" then
					table.insert(buf, string.sub(src, j, j + 1))
					j += 2
				elseif d == c then
					break
				else
					if d == "\n" then
						line += 1
					end
					table.insert(buf, d)
					j += 1
				end
			end
			table.insert(out, { text = table.concat(buf), line = startLine, before = string.sub(src, math.max(1, i - 24), i - 1), after = string.sub(src, j + 1, j + 24) })
			i = j + 1
		elseif c == "[" then
			local k, body = longBracket(i)
			if k then
				local close = "]" .. string.rep("=", k) .. "]"
				local e = string.find(src, close, body, true) or n
				table.insert(out, { text = string.sub(src, body, e - 1), line = line, before = string.sub(src, math.max(1, i - 24), i - 1), after = string.sub(src, e + #close, e + #close + 23) })
				line += select(2, string.gsub(string.sub(src, i, e), "\n", ""))
				i = e + #close
			else
				i += 1
			end
		else
			i += 1
		end
	end
	return out
end

-- the lexer itself: comments and the "--" inside a string
do
	local got = literals('local a = "S" -- "RPM"\n--[[ "ABS" ]] local b = "--:--" .. [[x]]\n')
	check(#got == 3, "lexer: %d literals, want 3", #got)
	check(got[1] and got[1].text == "S", "lexer: first literal %q", got[1] and got[1].text or "nil")
	check(got[2] and got[2].text == "--:--", "lexer: a string holding -- was read as a comment")
	check(got[3] and got[3].text == "x", "lexer: long string missed")
end

local ABBREVIATIONS = { "RPM", "ABS", "THR", "BRK", "TC", "DNF" }

-- Text the player reads: prose (it has a space or a lower-case letter) or a label's Text. A bare
-- "TC" passed as an Instance name (lamp(side, "TC", "TRACTION", ...)) is not shown.
local function shown(lit): boolean
	return string.find(lit.text, "[%s%l]") ~= nil or string.find(lit.before, "Text%s*=%s*$") ~= nil
		or string.find(lit.before, "setText%([^,]*,%s*$") ~= nil
end

local function problem(lit): string?
	local text = lit.text
	if shown(lit) then
		for _, word in ABBREVIATIONS do
			if string.find(text, "%f[%w]" .. word .. "%f[%W]") then
				return "the abbreviation " .. word
			end
		end
	end
	-- "S" .. k builds S1, S2, S3 (a plural "S" from `if n == 1 then "" else "S"` is not joined on)
	if text == "S" and string.find(lit.after, "^%s*%.%.") then
		return 'the "S" sector prefix ("S" .. k reads S1, S2, S3)'
	end
	if string.find(text, "/s%f[%W]") then
		return 'a "/s" per-second unit'
	end
	return nil
end

-- the rules themselves
do
	local function lit(text, before, after)
		return { text = text, line = 0, before = before or "", after = after or "" }
	end
	check(problem(lit("RPM", "Text = ")) ~= nil, "rule: Text = \"RPM\" passed")
	check(problem(lit("Traction control and ABS.")) ~= nil, "rule: ABS in prose passed")
	check(problem(lit("ABS", "lamp(side, ", ", ")) == nil, "rule: the ABS lamp's Instance name failed")
	check(problem(lit("S", "setText(t, ", " .. k")) ~= nil, "rule: \"S\" .. k passed")
	check(problem(lit("S", "then \"\" else ", ", C")) == nil, "rule: a plural S failed")
	check(problem(lit("/s", "Format.cash(rate) .. ", " else")) ~= nil, "rule: /s passed")
	check(problem(lit("km/h", "Text = ")) == nil, "rule: km/h failed")
end

for idx, name in FILES do
	local src = args[idx]
	if type(src) ~= "string" or not string.find(src, "return " .. (RETURNS[name] or string.match(name, "[^/]+$")), 1, true) then
		print("usage (repo root): " .. USAGE)
		error(("no %s source on the command line (argument %d)"):format(name, idx), 0)
	end
	local lits = literals(src)
	local floor = MIN_LITERALS[name] or DEFAULT_MIN
	check(#lits > floor, "%s: only %d string literals found (lexer broken?)", name, #lits)
	for _, lit in lits do
		local why = problem(lit)
		check(why == nil, "%s.luau:%d %q shows %s", name, lit.line, lit.text, why or "")
	end
end

C.finish()
