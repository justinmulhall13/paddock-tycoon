--!strict
-- Util/Format time readouts: visible text has no abbreviations, so countdowns and session time use
-- a clock ("1:05:00", "12:05") instead of unit letters ("1h 5m", "12m 5s"). Run from the repo root:
--   luau tools/test_format.luau
local Format = require("../src/shared/Util/Format")

local failures = 0
local function check(ok: boolean, msg: string, ...: any)
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

local cases: { { number | string } } = {
	{ 0, "0:00" },
	{ -5, "0:00" },
	{ 9, "0:09" },
	{ 9.4, "0:09" },
	{ 9.6, "0:10" },
	{ 59.6, "1:00" },
	{ 125, "2:05" },
	{ 3599, "59:59" },
	{ 3600, "1:00:00" },
	{ 3725, "1:02:05" },
	{ 86399, "23:59:59" },
	{ 36000, "10:00:00" },
}
for _, c in cases do
	local got = Format.clock(c[1] :: number)
	check(got == c[2], "Format.clock(%s) = %q, want %q", tostring(c[1]), got, c[2] :: string)
end

-- no unit letters anywhere in the range a boost or a daily countdown can show
for t = 0, 2 * 86400, 37 do
	local got = Format.clock(t)
	check(not got:find("%a"), "Format.clock(%d) = %q has letters", t, got)
end

-- race places read as places ("3RD"), never "P3"
local places: { { number | string } } = {
	{ 1, "1ST" },
	{ 2, "2ND" },
	{ 3, "3RD" },
	{ 4, "4TH" },
	{ 10, "10TH" },
	{ 11, "11TH" },
	{ 12, "12TH" },
	{ 13, "13TH" },
	{ 21, "21ST" },
	{ 22, "22ND" },
	{ 101, "101ST" },
	{ 111, "111TH" },
}
local ordinal = (Format :: any).ordinal :: ((number) -> string)? -- loosely, so a missing function fails rather than crashes
for _, c in places do
	local got: string = if ordinal then ordinal(c[1] :: number) else "(missing)"
	check(got == c[2], "Format.ordinal(%s) = %q, want %q", tostring(c[1]), got, c[2] :: string)
end

-- short waits ("Reset ready in 5 seconds", "lights in 12 seconds") spell the unit out
local waits: { { number | string } } = {
	{ 1, "1 second" },
	{ 0.4, "1 second" },
	{ 1.2, "2 seconds" },
	{ 5, "5 seconds" },
	{ 12, "12 seconds" },
	{ 0, "0 seconds" },
}
local secondsText = (Format :: any).seconds :: ((number) -> string)?
for _, c in waits do
	local got: string = if secondsText then secondsText(c[1] :: number) else "(missing)"
	check(got == c[2], "Format.seconds(%s) = %q, want %q", tostring(c[1]), got, c[2] :: string)
end

-- passive income spells its unit out ("+$12 a second", never "+$12/s"), on the TopBar and the HQ tablet
local rates: { { number | string } } = {
	{ 12, "+$12 a second" },
	{ 1250, "+$1.25K a second" },
	{ 3400000, "+$3.4M a second" },
}
local perSecond = (Format :: any).perSecond :: ((number) -> string)?
for _, c in rates do
	local got: string = if perSecond then perSecond(c[1] :: number) else "(missing)"
	check(got == c[2], "Format.perSecond(%s) = %q, want %q", tostring(c[1]), got, c[2] :: string)
end

-- the abbreviated form is gone, so nothing can show "1h 5m" again
check((Format :: any).duration == nil, "Format.duration still exists (abbreviated units)")

if failures > 0 then
	print(("test_format: %d failure(s)"):format(failures))
	error("test_format failed")
end
print("test_format: ok")
