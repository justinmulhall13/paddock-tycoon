--!strict
-- Christmas by date (src/shared/Config/Season.luau). Run from the repo root:
--   luau tools/test_season.luau
-- Checks: on from 1 December to 6 January inclusive by the UTC date (not the local one), off on
-- 30 November and 7 January, across years; the override wins either way; a client follows its
-- server's answer, the override still first; outside Roblox the module decides by today's date.
-- Errors (exit status 1) on any failure.
local Season = require("../src/shared/Config/Season")

local failures = 0
local checks = 0
local function check(ok: boolean, msg: string, ...: any)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

-- a Unix time for a UTC date and time (days from the civil calendar, no local time zone involved)
local function utc(y: number, m: number, d: number, h: number?, mi: number?, sec: number?): number
	local yy = if m <= 2 then y - 1 else y
	local era = (if yy >= 0 then yy else yy - 399) // 400
	local yoe = yy - era * 400
	local mp = (m + 9) % 12
	local doy = (153 * mp + 2) // 5 + d - 1
	local doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
	local days = era * 146097 + doe - 719468
	return days * 86400 + (h or 0) * 3600 + (mi or 0) * 60 + (sec or 0)
end

check(utc(1970, 1, 1) == 0 and utc(2026, 12, 18) == 1797552000, "the test's UTC clock (%d)", utc(2026, 12, 18))

for _, y in { 2026, 2027, 2028, 2031 } do
	check(not Season.byDate(utc(y, 11, 30, 23, 59, 59)), "%d: 30 November 23:59:59 UTC is off", y)
	check(Season.byDate(utc(y, 12, 1)), "%d: 1 December 00:00 UTC is on", y)
	check(Season.byDate(utc(y, 12, 25, 12)), "%d: Christmas Day is on", y)
	check(Season.byDate(utc(y, 12, 31, 23, 59, 59)), "%d: New Year's Eve is on", y)
	check(Season.byDate(utc(y + 1, 1, 1)), "%d: 1 January is on", y + 1)
	check(Season.byDate(utc(y + 1, 1, 6, 23, 59, 59)), "%d: 6 January 23:59:59 UTC is on", y + 1)
	check(not Season.byDate(utc(y + 1, 1, 7)), "%d: 7 January 00:00 UTC is off", y + 1)
	check(not Season.byDate(utc(y + 1, 2, 6)), "%d: 6 February is off", y + 1)
	check(not Season.byDate(utc(y, 7, 15)), "%d: July is off", y)
	check(not Season.byDate(utc(y, 6, 1)), "%d: 1 June is off", y)
end
-- every day of a year: exactly 1 December to 6 January
local on = 0
for day = 0, 364 do
	if Season.byDate(utc(2027, 1, 1) + day * 86400 + 43200) then
		on += 1
	end
end
check(on == 37, "37 days on in 2027 (6 in January, 31 in December): %d", on)

local summer, winter = utc(2027, 7, 1), utc(2026, 12, 18)
check(Season.decide(true, summer, nil) == true, "override true in July: on")
check(Season.decide(false, winter, nil) == false, "override false at Christmas: off")
check(Season.decide(nil, winter, nil) == true and Season.decide(nil, summer, nil) == false, "nil: by date")
check(Season.decide(nil, utc(2027, 1, 7), true) == true, "a client keeps its server's snow (server started 6 January)")
check(Season.decide(nil, winter, false) == false, "a client follows a server that says off")
check(Season.decide(false, winter, true) == false, "the override comes before the server's answer")

check(Season.OVERRIDE == nil, "OVERRIDE is nil (by date) in committed code")
check(Season.Christmas == Season.byDate(os.time()), "outside Roblox, Season.Christmas is today's date")

if failures > 0 then
	error(("test_season: %d of %d checks failed"):format(failures, checks))
end
print(("test_season: all %d checks passed"):format(checks))
