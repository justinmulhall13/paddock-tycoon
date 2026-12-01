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
-- Playtime gifts (ClaimPlaytime): refused before their minute of the session, paid once after
-- it with their boost and a playtimeClaimed patch, then "Already claimed"; bad indexes (0, out
-- of range, fractions, NaN, strings) give "Bad request"; a call at once gives "Slow down".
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

-- playtime gifts (ClaimPlaytime): measured from the session's join, once each, guarded
do
	local claimGift = net.func("ClaimPlaytime").OnServerInvoke
	check(type(claimGift) == "function", "RewardService.init did not set ClaimPlaytime")
	sched.advance(1)
	local p = newPlayer()
	local s = PD.get(p)
	local function gift(index)
		sched.advance(1) -- past the claim throttle
		return claimGift(p, index)
	end
	local function patches()
		local k = 0
		for _, pt in PD.patches do
			if pt.player == p and pt.key == "playtimeClaimed" then
				k += 1
			end
		end
		return k
	end

	-- every gift is refused before its minute and pays once after it
	for i, g in Rewards.Playtime do
		local cash0, boost0, patch0 = s.data.cash, s.data.boostSeconds, patches()
		local wait = s.joinedAt + g.minute * 60 - 3 - sched.now
		if wait > 0 then
			sched.advance(wait)
		end
		local ok, msg = gift(i) -- two seconds short of the minute
		check(not ok and msg == "Not yet", "gift %d: claimed before minute %d (%s)", i, g.minute, tostring(msg))
		check(s.data.cash == cash0 and not s.playtimeClaimed[i], "gift %d: paid before its minute", i)
		sched.advance(2)
		ok, msg = gift(i)
		local want = math.max(50, PD.rate * g.seconds)
		check(ok == true, "gift %d: refused at minute %d (%s)", i, g.minute, tostring(msg))
		check(s.data.cash - cash0 == want, "gift %d: paid %d, wanted %d", i, s.data.cash - cash0, want)
		check(msg == ("Gift: %s"):format(Format.cash(want)), "gift %d: message %s", i, tostring(msg))
		check(s.data.boostSeconds - boost0 == (g.boostMinutes or 0) * 60, "gift %d: boost %d s", i, s.data.boostSeconds - boost0)
		check(s.playtimeClaimed[i] == true and patches() == patch0 + 1, "gift %d: playtimeClaimed not set and sent", i)
		local cash1 = s.data.cash
		ok, msg = gift(i)
		check(not ok and msg == "Already claimed" and s.data.cash == cash1, "gift %d: second claim gave %s", i, tostring(msg))
	end
	check(#Rewards.Playtime >= 2 and Rewards.Playtime[#Rewards.Playtime].boostMinutes ~= nil, "the last gift no longer adds boost")

	-- bad indexes, from a fresh player an hour in (every gift due)
	local q = newPlayer()
	sched.advance(3600)
	local cash0 = PD.get(q).data.cash
	for _, bad in { 0, -1, #Rewards.Playtime + 1, 1.5, 0 / 0, math.huge, "1", true, {} } do
		sched.advance(1)
		local ok, msg = claimGift(q, bad)
		check(not ok and msg == "Bad request", "index %s: gave %s", tostring(bad), tostring(msg))
	end
	check(PD.get(q).data.cash == cash0 and next(PD.get(q).playtimeClaimed) == nil, "a bad index paid or marked a gift")

	-- the throttle: a second call at once is refused, then works after the cooldown
	sched.advance(1)
	check(claimGift(q, 1) == true, "playtime throttle: first claim refused")
	local ok, msg = claimGift(q, 2)
	check(not ok and msg == "Slow down" and not PD.get(q).playtimeClaimed[2], "playtime throttle: claim at once gave %s", tostring(msg))
	sched.advance(1)
	check(claimGift(q, 2) == true, "playtime throttle: claim after the cooldown refused")
	-- the daily limiter is separate: a daily claim right after a gift goes through
	local d = newPlayer()
	sched.advance(3600)
	check(claimGift(d, 1) == true and claim(d) == true, "a gift then a daily claim at once: one was throttled")

	-- not loaded yet
	sched.advance(1)
	check(select(2, claimGift({ UserId = 998, Parent = true }, 1)) == "Bad request", "playtime without a session: not refused")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
