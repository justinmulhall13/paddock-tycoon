--!nocheck
-- The daily streak and the Streak Save in Services/RewardService: the REAL source with the real
-- Rewards, Vehicles and Format, stand-ins for PlayerData and Net, and a fake calendar (os.time).
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/daily.luau -a "$(cat src/server/Services/RewardService.luau)"
--
-- Checks: the first claim is day 1; a second claim the same day is refused; the next day carries
-- the streak on and keeps an unused save; a missed day without a save resets to day 1; a missed
-- day with a save carries the streak and uses the save; two or more missed days reset and keep
-- the save; the 7-day rewards wrap; the claim throttle; dailyState agrees with each claim.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Rewards = require("../../src/shared/Config/Rewards")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/daily.luau -a "$(cat src/server/Services/RewardService.luau)"'
local source = SvcLoad.source((...), "RewardService", USAGE)
local C = SvcLoad.checker("daily")
local check = C.check

local DAY = 86400
local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	boostSeconds = 0,
	trophies = {},
	daily = { streak = 0, lastDay = 0, saved = false },
})
local RewardService = SvcLoad.load(source, "RewardService", {
	sched = sched,
	stubs = {
		["Shared.Config.Rewards"] = Rewards,
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
	},
})
RewardService.init()
local claim = net.func("ClaimDaily").OnServerInvoke
assert(type(claim) == "function", "RewardService.init did not set ClaimDaily")

-- the calendar: puts the clock at `hour` o'clock of day `day` (days since the epoch)
local function setDay(day, hour)
	sched.advance(1) -- past the claim throttle
	sched.base = day * DAY + (hour or 12) * 3600 - math.floor(sched.now)
end

local T = 20500 -- a day number in 2026
local n = 0
local function newPlayer(daily)
	n += 1
	local p = { UserId = n, Name = "P" .. n, Parent = true }
	PD.join(p, { daily = daily or { streak = 0, lastDay = 0, saved = false } })
	return p
end
local function reward(streak)
	local r = Rewards.Daily[((streak - 1) % #Rewards.Daily) + 1]
	return math.max(r.min, PD.rate * r.seconds), r
end
-- claims and checks the day, cash, boost and save afterwards
local function claimDay(name, p, wantStreak, wantSaved)
	local s = PD.get(p)
	local shown, can = RewardService.dailyState(s)
	check(can and shown == wantStreak, "%s: dailyState says day %s (can %s), wanted day %d", name, tostring(shown), tostring(can), wantStreak)
	local cash0, boost0 = s.data.cash, s.data.boostSeconds
	local ok, msg = claim(p)
	local want, r = reward(wantStreak)
	check(ok == true, "%s: claim refused (%s)", name, tostring(msg))
	check(s.data.daily.streak == wantStreak, "%s: streak %d, wanted %d", name, s.data.daily.streak, wantStreak)
	check(s.data.cash - cash0 == want, "%s: paid %d, wanted %d", name, s.data.cash - cash0, want)
	check(s.data.boostSeconds - boost0 == (r.boostMinutes or 0) * 60, "%s: boost %d s", name, s.data.boostSeconds - boost0)
	check(msg == ("Day %d reward: %s"):format(wantStreak, Format.cash(want)), "%s: message %s", name, tostring(msg))
	check(s.data.daily.saved == wantSaved, "%s: saved is %s, wanted %s", name, tostring(s.data.daily.saved), tostring(wantSaved))
	check(s.data.daily.lastDay == (sched.os.time() // DAY), "%s: lastDay not today", name)
end

-- the first claim, a second the same day, then the next day
do
	local p = newPlayer()
	setDay(T, 9)
	claimDay("first claim", p, 1, false)
	setDay(T, 23)
	local cash = PD.get(p).data.cash
	local ok, msg = claim(p)
	check(not ok and msg == "Come back tomorrow" and PD.get(p).data.cash == cash, "same day: second claim not refused (%s)", tostring(msg))
	check(select(2, RewardService.dailyState(PD.get(p))) == false, "same day: dailyState says claimable")
	setDay(T + 1, 0)
	claimDay("next day", p, 2, false)
end

-- the throttle: two claims within the cooldown
do
	local p = newPlayer({ streak = 3, lastDay = T - 1, saved = false })
	setDay(T)
	local q = newPlayer({ streak = 3, lastDay = T - 1, saved = false })
	check(claim(p) == true, "throttle: first claim refused")
	local ok, msg = claim(p)
	check(not ok and msg == "Slow down", "throttle: second claim at once gave %s", tostring(msg))
	check(claim(q) == true, "throttle: another player's claim was blocked")
end

-- a missed day without a save resets; with a save it carries on and uses the save
do
	local p = newPlayer({ streak = 4, lastDay = T - 2, saved = false })
	setDay(T)
	claimDay("missed day, no save", p, 1, false)

	local q = newPlayer({ streak = 4, lastDay = T - 2, saved = false })
	RewardService.saveStreak(q) -- the Streak Save product
	check(PD.get(q).data.daily.saved == true, "saveStreak: not saved")
	claimDay("missed day, saved", q, 5, false)
	-- the save is gone: the next miss resets
	setDay(T + 2)
	claimDay("missed again after the save was used", q, 1, false)
end

-- a save bought ahead of time is kept through next-day claims
do
	local p = newPlayer({ streak = 2, lastDay = T - 1, saved = true })
	setDay(T)
	claimDay("next day with a save", p, 3, true)
	setDay(T + 1)
	claimDay("next day again", p, 4, true)
	setDay(T + 3)
	claimDay("missed day, save kept from before", p, 5, false)
end

-- two or more missed days reset to day 1 and keep the save
do
	local p = newPlayer({ streak = 6, lastDay = T - 3, saved = true })
	setDay(T)
	claimDay("two missed days with a save", p, 1, true)
	local q = newPlayer({ streak = 6, lastDay = T - 30, saved = true })
	claimDay("a month away with a save", q, 1, true)
end

-- the 7-day rewards wrap: day 7 pays the big one, day 8 pays day 1's again
do
	local p = newPlayer({ streak = 5, lastDay = T - 1, saved = false })
	setDay(T)
	claimDay("day 6", p, 6, false)
	setDay(T + 1)
	claimDay("day 7", p, 7, false)
	setDay(T + 2)
	claimDay("day 8", p, 8, false)
	check(reward(8) == reward(1), "day 8 does not pay day 1's reward")
end

-- not loaded yet
do
	local ghost = { UserId = 999, Parent = true }
	setDay(T)
	check(select(2, claim(ghost)) == "Still loading", "no session: claim not refused")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
