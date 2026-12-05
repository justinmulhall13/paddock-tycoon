--!strict
-- The player report rules (src/shared/Util/FeedbackRules.luau: the FEEDBACK panel and
-- Services/Feedback). Run from the repo root:
--   luau tools/test_feedback.luau
-- Checks: only Bug and Suggestion; a platform outside Touch, Gamepad and Keyboard becomes
-- Keyboard; text must be a valid UTF-8 string of 10 to 500 characters after cleaning; control and
-- invisible characters go, line breaks stay (one empty line at most), ends trimmed; one report a
-- minute and ten a UTC day per user, the day count resets at midnight UTC, users apart; the
-- REPORTS list's age words. Errors (exit status 1) on any failure.
local Rules = require("../src/shared/Util/FeedbackRules")

local failures = 0
local checks = 0
local function check(ok: boolean, msg: string, ...: any)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

local GOOD = "The car falls through the bridge."

-- kinds
for _, k in { "Bug", "Suggestion" } do
	local ok, text = Rules.validate(k, GOOD, "Touch")
	check(ok and text == GOOD, "%s is a kind", k)
end
for _, k in { "bug", "Other", "", 1, true, {} } do
	local ok, why = Rules.validate(k :: any, GOOD, "Touch")
	check(not ok and why == "Pick Bug or Suggestion first.", "%s is not a kind", tostring(k))
end

-- platforms
for _, p in { "Touch", "Gamepad", "Keyboard" } do
	local _, _, plat = Rules.validate("Bug", GOOD, p)
	check(plat == p, "%s is a platform", p)
end
for _, p in { "Console", "touch", 3, nil, "" } do
	local ok, _, plat = Rules.validate("Bug", GOOD, p :: any)
	check(ok and plat == "Keyboard", "%s becomes Keyboard", tostring(p))
end

-- text types and lengths
for _, t in { 42, true, {}, nil } do
	local ok = Rules.validate("Bug", t :: any, "Touch")
	check(not ok, "%s is not text", typeof(t))
end
check(not (Rules.validate("Bug", "\255\254 broken bytes here", "Touch")), "invalid UTF-8 is refused")
check(not (Rules.validate("Bug", string.rep("a", 5000), "Touch")), "a huge string is refused unread")
check(not (Rules.validate("Bug", "too short", "Touch")), "9 characters is too short")
check((Rules.validate("Bug", "ten chars!", "Touch")), "10 characters is enough")
check(not (Rules.validate("Bug", "   short   \n\n  ", "Touch")), "padding does not count")
check((Rules.validate("Bug", string.rep("b", 500), "Touch")), "500 characters is allowed")
check(not (Rules.validate("Bug", string.rep("b", 501), "Touch")), "501 characters is too long")
-- 500 characters of 2-byte letters is 1000 bytes: still allowed (characters count, not bytes)
local e = utf8.char(0xE9)
check((Rules.validate("Suggestion", string.rep(e, 500), "Touch")), "500 accented letters are allowed")
check(Rules.length(string.rep(e, 7)) == 7, "length counts characters")

-- cleaning
local function cleaned(s: string): string?
	return Rules.clean(s)
end
check(cleaned("  hello there  ") == "hello there", "trimmed")
check(cleaned("a\tb") == "a b", "tab to space")
check(cleaned("line one\r\nline two") == "line one\nline two", "CR dropped")
check(cleaned("a\0b\1c\27d\127e") == "abcde", "control characters dropped")
check(cleaned("one\n\n\n\n\ntwo") == "one\n\ntwo", "at most one empty line")
check(cleaned("one   \ntwo") == "one\ntwo", "spaces before a line break go")
check(cleaned("ab" .. utf8.char(0x202E) .. "cd" .. utf8.char(0x200B) .. "ef" .. utf8.char(0xFEFF)) == "abcdef", "invisible characters dropped")
check(cleaned("caf" .. e .. " ok") == "caf" .. e .. " ok", "accents kept")
check(cleaned("\n\n  \n") == "", "only spaces is empty")
local okClean, ctext = Rules.validate("Bug", "\0\0" .. GOOD .. "\0", "Gamepad")
check(okClean and ctext == GOOD, "validate returns the cleaned text")

-- rate limit
local lim = Rules.limiter()
local t0 = 20000 * 86400 + 3600 -- 01:00 UTC
local A, B = 111, 222
check((Rules.check(lim, A, t0)), "first report allowed")
Rules.record(lim, A, t0)
local ok1, why1 = Rules.check(lim, A, t0 + 10)
check(not ok1 and why1 == "Thanks! Please wait 50 seconds before sending another report.", "10 s later: wait 50 seconds (%s)", tostring(why1))
local _, why2 = Rules.check(lim, A, t0 + 59)
check(why2 == "Thanks! Please wait 1 second before sending another report.", "59 s later: 1 second (%s)", tostring(why2))
check((Rules.check(lim, B, t0 + 10)), "another user is not held")
check((Rules.check(lim, A, t0 + 60)), "60 s later allowed")
for i = 2, 10 do
	local t = t0 + (i - 1) * 60
	check((Rules.check(lim, A, t)), "report %d of the day allowed", i)
	Rules.record(lim, A, t)
end
local okDay, whyDay = Rules.check(lim, A, t0 + 3600)
check(not okDay and string.find(whyDay or "", "most reports for today", 1, true) ~= nil, "the 11th report of the day is refused")
check((Rules.check(lim, B, t0 + 3600)), "the other user still can")
local midnight = (t0 // 86400 + 1) * 86400
check(not (Rules.check(lim, A, midnight - 1)), "still refused one second before midnight UTC")
check((Rules.check(lim, A, midnight)), "a new UTC day resets the count")
Rules.record(lim, A, midnight)
check(lim.count[A] == 1, "the count restarts at 1")

-- ages
check(Rules.ageText(0) == "just now", "0 s")
check(Rules.ageText(-5) == "just now", "clock skew")
check(Rules.ageText(59) == "just now", "59 s")
check(Rules.ageText(60) == "1 minute ago", "60 s")
check(Rules.ageText(150) == "2 minutes ago", "150 s")
check(Rules.ageText(3600) == "1 hour ago", "1 h")
check(Rules.ageText(86400 * 3 + 5) == "3 days ago", "3 days")

-- the visible words: no emoji, plain ASCII
for _, s in { Rules.ageText(120), (select(2, Rules.validate("x", "", nil))), (select(2, Rules.check(lim, A, midnight + 1))) } do
	check(string.find(s or "", "[\128-\255]") == nil, "plain ASCII: %s", tostring(s))
end

if failures > 0 then
	error(("test_feedback: %d of %d checks failed"):format(failures, checks))
end
print(("test_feedback: all %d checks passed"):format(checks))
