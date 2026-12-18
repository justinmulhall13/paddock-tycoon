--!nocheck
-- Daily challenges: the pure rules in Config/Challenges and Services/ChallengeService's REAL source
-- with the real Challenges, Catalog, Progress and Format, stand-ins for PlayerData and Net, and a
-- fake calendar (os.time). From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/challenges.luau -a "$(cat src/server/Services/ChallengeService.luau)"
--
-- Checks: who gets which challenges (a new save: laps, clean laps, earn and buy, no race before a
-- vehicle, no podium before a finish, no buy on a finished plot, an AI driver only when one is in
-- reach); three distinct ones a day from a seed, the same seed the same three; goals round to two
-- figures; damaged saved lists are refused. The service rolls on join and at the UTC day turn (a
-- damaged list too), counts each stat's rise since the last read (laps, cash earned, upgrades
-- bought), never past the goal, never down (a New Season's empty plot, an admin reset), and patches
-- at most once a tick; ClaimChallenge pays seconds of income once a challenge is done, not before,
-- once only, refuses bad indexes (0, 4, fractions, NaN, strings), a stale day and a quick second
-- call, and its own reward never counts toward an earn challenge. Errors (exit status 1) on any
-- failure.
local SvcLoad = require("../lib/svcload")
local Challenges = require("../../src/shared/Config/Challenges")
local Catalog = require("../../src/shared/Config/Catalog")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/challenges.luau -a "$(cat src/server/Services/ChallengeService.luau)"'
local source = SvcLoad.source((...), "ChallengeService", USAGE)
local C = SvcLoad.checker("challenges")
local check = C.check

local function ids(list)
	local out = {}
	for _, e in list do
		out[e.id] = e.goal
	end
	return out
end
local function ctx(over)
	local c = { owned = {}, rebirths = 0, cash = 0, rate = 10, raceFinishes = 0, vehicles = 0 }
	for k, v in over or {} do
		c[k] = v
	end
	return c
end

-- 1. the pure rules ---------------------------------------------------------------------------
do
	local fresh = ids(Challenges.eligible(ctx()))
	check(fresh.laps == Challenges.LAPS and fresh.cleanLaps == Challenges.CLEAN_LAPS, "new save: no lap challenges")
	check(fresh.earn == Challenges.roundGoal(10 * Challenges.EARN_SECONDS), "new save: earn goal %s", tostring(fresh.earn))
	local broke = ids(Challenges.eligible(ctx({ rate = 0 })))
	check(broke.earn == Challenges.EARN_MIN, "no income: earn goal %s, wanted the minimum %d", tostring(broke.earn), Challenges.EARN_MIN)
	check(fresh.buy == Challenges.BUYS, "new save: buy goal %s", tostring(fresh.buy))
	check(fresh.raceFinish == nil and fresh.racePodium == nil and fresh.hireDriver == nil, "new save: a race or driver challenge with no vehicle")
	local racer = ids(Challenges.eligible(ctx({ vehicles = 1 })))
	check(racer.raceFinish == 1 and racer.racePodium == nil, "first vehicle: finish %s podium %s", tostring(racer.raceFinish), tostring(racer.racePodium))
	local finisher = ids(Challenges.eligible(ctx({ vehicles = 1, raceFinishes = 2 })))
	check(finisher.racePodium == 1, "after a finish: no podium challenge")
	local all = {}
	for _, it in Catalog.Items do
		all[it.id] = true
	end
	local maxed = ids(Challenges.eligible(ctx({ owned = all, rebirths = 9, vehicles = 10, raceFinishes = 5, rate = 1e6 })))
	check(maxed.buy == nil and maxed.hireDriver == nil, "finished plot: buy %s driver %s", tostring(maxed.buy), tostring(maxed.hireDriver))
	check(maxed.earn == Challenges.roundGoal(1e6 * Challenges.EARN_SECONDS), "finished plot: earn goal %s", tostring(maxed.earn))
	-- an AI driver: the first one's requirements met, within reach of cash and an hour of income
	local d1 = Catalog.ById.a_driver1
	local owned = {}
	for _, r in d1.requires do
		owned[r] = true
	end
	local reach = ids(Challenges.eligible(ctx({ owned = owned, cash = d1.price, vehicles = 1 })))
	check(reach.hireDriver == 1, "driver in reach: no hire challenge")
	local far = ids(Challenges.eligible(ctx({ owned = owned, cash = 0, rate = 0, vehicles = 1 })))
	check(far.hireDriver == nil, "driver out of reach: a hire challenge")
	-- picks: three distinct, valid, the same for the same seed
	for seed = 1, 200 do
		local a = Challenges.pick(ctx({ vehicles = 1, raceFinishes = 1 }), seed * 7919 + 20500)
		local b = Challenges.pick(ctx({ vehicles = 1, raceFinishes = 1 }), seed * 7919 + 20500)
		local seen = {}
		local distinct = #a == 3
		for i, e in a do
			distinct = distinct and not seen[e.id] and b[i].id == e.id
			seen[e.id] = true
		end
		check(distinct and Challenges.valid(a), "pick seed %d: not three distinct valid repeatable challenges", seed)
	end
	check(Challenges.roundGoal(12345) == 13000 and Challenges.roundGoal(1000) == 1000 and Challenges.roundGoal(999) == 1000, "roundGoal")
	check(Challenges.roundGoal(0 / 0) == 0 and Challenges.roundGoal(-5) == 0, "roundGoal of NaN or a negative")
	local good = { id = "laps", goal = 10, progress = 3, claimed = false }
	local function with(over)
		local e = table.clone(good)
		for k, v in over do
			e[k] = v
		end
		return { e }
	end
	check(Challenges.valid({ good }), "valid: a good list refused")
	check(not Challenges.valid({}), "valid: an empty list")
	check(not Challenges.valid("x"), "valid: a string")
	check(not Challenges.valid({ good, good }), "valid: the same challenge twice")
	check(not Challenges.valid({ good, with({ id = "earn" })[1], with({ id = "buy" })[1], with({ id = "cleanLaps" })[1] }), "valid: four challenges")
	check(not Challenges.valid(with({ id = "nope" })), "valid: an unknown id")
	check(not Challenges.valid(with({ goal = 2.5 })), "valid: a fractional goal")
	check(not Challenges.valid(with({ goal = 0 })), "valid: a zero goal")
	check(not Challenges.valid(with({ progress = 11 })), "valid: progress past the goal")
	check(not Challenges.valid(with({ progress = 0 / 0 })), "valid: NaN progress")
	check(not Challenges.valid(with({ claimed = "yes" })), "valid: a string claimed flag")
	check(Challenges.text("racePodium", 1) == "Finish a Grand Prix in the top three", "text: podium")
	check(Challenges.text("buy", 1) == "Buy an upgrade" and Challenges.text("buy", 3) == "Buy 3 upgrades", "text: buy")
end

-- 2. the service -------------------------------------------------------------------------------
local DAY = 86400
local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	rebirths = 0,
	owned = {},
	stats = { laps = 0, cleanLaps = 0 },
	race = { finishes = 0, podiums = 0 },
	challenges = { day = 0, list = {} },
})
function PD.incomeRate()
	return PD.rate
end
local Service = SvcLoad.load(source, "ChallengeService", {
	sched = sched,
	stubs = {
		["Shared.Config.Challenges"] = Challenges,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
	},
})
Service.init()
local claim = net.func("ClaimChallenge").OnServerInvoke
assert(type(claim) == "function", "ChallengeService.init did not set ClaimChallenge")

local T = 20500
sched.base = T * DAY + 12 * 3600
local function patches(p)
	local n = 0
	for _, x in PD.patches do
		if x.player == p and x.key == "challenges" then
			n += 1
		end
	end
	return n
end
local function call(p, index)
	sched.advance(1) -- past the claim throttle (the 1 Hz tick runs too)
	return claim(p, index)
end

local p = { UserId = 42, Name = "P42", Parent = true }
local s = PD.join(p)
s.derived.aiDrivers = 0
PD.Loaded._fire(p, s)
sched.advance(0.1)
local c = s.data.challenges
check(c.day == T and #c.list == 3 and Challenges.valid(c.list), "join: day %s, %d challenges", tostring(c.day), #c.list)
check(patches(p) == 1, "join: %d challenges patches, wanted 1", patches(p))

-- a known list for the rest
c.list = {
	{ id = "laps", goal = 10, progress = 0, claimed = false },
	{ id = "earn", goal = 1000, progress = 0, claimed = false },
	{ id = "buy", goal = 3, progress = 0, claimed = false },
}
Service.track(p) -- rebase on the stats as they are
local d = s.data
d.stats.laps += 4
Service.track(p)
check(c.list[1].progress == 4, "laps: progress %d, wanted 4", c.list[1].progress)
local before = patches(p)
Service.track(p)
check(patches(p) == before, "progress patched before the tick")
sched.advance(1)
check(patches(p) == before + 1, "the tick did not patch the progress once (%d)", patches(p) - before)
sched.advance(3)
check(patches(p) == before + 1, "the tick patched again with nothing new")
local ok, msg = call(p, 1)
check(ok == false and msg == "Not finished yet", "claim before done: %s %s", tostring(ok), tostring(msg))
d.stats.laps += 20
Service.track(p)
check(c.list[1].progress == 10, "laps: progress %d past the goal", c.list[1].progress)
local cash0 = d.cash
ok, msg = call(p, 1)
local want = math.max(Challenges.ById.laps.min, PD.rate * Challenges.ById.laps.seconds)
check(ok == true and d.cash - cash0 == want and c.list[1].claimed == true, "claim: %s %s paid %d, wanted %d", tostring(ok), tostring(msg), d.cash - cash0, want)
check(msg == ("Challenge reward: %s"):format(Format.cash(want)), "claim message %s", tostring(msg))
-- the reward is not counted as cash earned
Service.track(p)
check(c.list[2].progress == 0, "earn: the challenge reward counted (%d)", c.list[2].progress)
ok, msg = call(p, 1)
check(ok == false and msg == "Already claimed", "second claim: %s %s", tostring(ok), tostring(msg))
d.stats.laps += 5
Service.track(p)
check(c.list[1].progress == 10, "a claimed challenge moved")
-- earned cash counts
d.lifetimeCash += 600
d.cash += 600
Service.track(p)
check(c.list[2].progress == 600, "earn: progress %d, wanted 600", c.list[2].progress)
-- bought upgrades count; a New Season's empty plot does not take any away
d.owned.shoes1 = true
d.owned.t_dirt2 = true
Service.track(p)
check(c.list[3].progress == 2, "buy: progress %d, wanted 2", c.list[3].progress)
d.owned = {}
Service.track(p)
check(c.list[3].progress == 2, "buy: a New Season moved it to %d", c.list[3].progress)
d.owned.shoes1 = true
Service.track(p)
check(c.list[3].progress == 3, "buy: progress %d after the season, wanted 3", c.list[3].progress)
-- an admin reset (stats back to 0) takes nothing away and counts from there
d.stats.laps = 0
d.lifetimeCash = 0
Service.track(p)
check(c.list[2].progress == 600, "reset: earn progress moved to %d", c.list[2].progress)
d.lifetimeCash = 100
Service.track(p)
check(c.list[2].progress == 700, "after a reset: earn progress %d, wanted 700", c.list[2].progress)
-- bad requests and the throttle
for _, bad in { 0, 4, 1.5, 0 / 0, "1", math.huge } do
	ok, msg = call(p, bad)
	check(ok == false and msg == "Bad request", "bad index %s: %s %s", tostring(bad), tostring(ok), tostring(msg))
end
ok = call(p, 3)
check(ok == true, "buy claim refused")
ok, msg = claim(p, 2)
check(ok == false and msg == "Slow down", "a quick second call: %s %s", tostring(ok), tostring(msg))
-- a damaged list is rolled again
c.list = { { id = "nope", goal = 1, progress = 0, claimed = false } }
sched.advance(1)
check(Challenges.valid(c.list) and #c.list == 3, "a damaged list was not rolled again")
-- the day turns: new ones on the tick, a claim on the old day refused
c.list[1].progress = c.list[1].goal
sched.base += DAY
c.day = T -- (what the save says until the tick)
ok, msg = claim(p, 1)
sched.advance(1)
check(ok == false and (msg == "New challenges are out" or msg == "Slow down"), "claim on a stale day: %s %s", tostring(ok), tostring(msg))
check(c.day == T + 1 and Challenges.valid(c.list), "the day turned: day %s", tostring(c.day))
local fresh = true
for _, e in c.list do
	fresh = fresh and e.progress == 0 and e.claimed == false
end
check(fresh, "the new day's challenges carry old progress")
-- leaving clears the session state
PD.leave(p)
sched.advance(2)
check(#sched.errors == 0, "task errors: %s", table.concat(sched.errors, " | "))

C.finish()
