--!nocheck
-- Season rewards from Season 5 on: Config/Rewards' season trims and trophies and RewardService's
-- REAL source (the trophy check and SetTrim), with the real Rewards, Vehicles and Format and
-- stand-ins for PlayerData and Net. From the repo root (tools/test_services.sh runs every one):
--
--   luau tools/services/season_trims.luau -a "$(cat src/server/Services/RewardService.luau)"
--
-- Checks: one trim and one season trophy for each of Seasons 5 to 10, the trophies add no cash
-- bonus (Rewards.bonusCount) while every older trophy still does; trimFor only gives a reached
-- season's trim. Reaching Season 5 writes its trophy and wears its trim at once (one seasonTrim
-- patch); an old save already in Season 10 gets every season trophy and wears the Champion trim;
-- a trim picked by hand stays until the next season brings a new one. SetTrim: team colours (0), a
-- reached trim, a season not reached ("unlocks in Season n"), bad values (3, 5.5, NaN, a string,
-- nil) and a quick second call. Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Rewards = require("../../src/shared/Config/Rewards")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/season_trims.luau -a "$(cat src/server/Services/RewardService.luau)"'
local source = SvcLoad.source((...), "RewardService", USAGE)
local C = SvcLoad.checker("season_trims")
local check = C.check

-- the config
check(#Rewards.SeasonTrims == 6, "%d season trims, wanted 6 (Seasons 5 to 10)", #Rewards.SeasonTrims)
for season = 5, 10 do
	local trim = Rewards.TrimBySeason[season]
	local trophy = Rewards.TrophyById["season" .. season]
	check(trim ~= nil and string.match(trim.color, "^#%x%x%x%x%x%x$") ~= nil, "Season %d: no trim or a bad colour", season)
	check(trophy ~= nil and trophy.stat == "rebirths" and trophy.goal == season - 1 and trophy.noBonus == true, "Season %d: trophy wrong", season)
end
local all = {}
local older = 0
for _, t in Rewards.Trophies do
	all[t.id] = 1
	if not t.noBonus then
		older += 1
	end
end
check(older == 16 and Rewards.bonusCount(all) == 16, "bonus trophies: %d of %d, wanted 16", Rewards.bonusCount(all), #Rewards.Trophies)
check(Rewards.bonusCount({ lap1 = 1, season5 = 1, gone = 1 }) == 2, "bonusCount: an unknown id should still count, a season trophy not")
check(Rewards.trimFor(5, 4) ~= nil and Rewards.trimFor(6, 4) == nil, "trimFor: Season 5 at rebirth 4")
check(Rewards.trimFor(0, 9) == nil and Rewards.trimFor(5.5, 9) == nil and Rewards.trimFor("5", 9) == nil, "trimFor: bad values")

-- the service
local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	boostSeconds = 0,
	rebirths = 0,
	seasonTrim = 0,
	trophies = {},
	stats = { laps = 0 },
	race = { started = 0, podiums = 0, wins = 0 },
	daily = { streak = 0, lastDay = 0, saved = false },
})
local Service = SvcLoad.load(source, "RewardService", {
	sched = sched,
	stubs = {
		["Shared.Config.Rewards"] = Rewards,
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
	},
})
Service.init()
local setTrim = net.func("SetTrim").OnServerInvoke
assert(type(setTrim) == "function", "RewardService.init did not set SetTrim")
local function trimPatches(p)
	local n = 0
	for _, x in PD.patches do
		if x.player == p and x.key == "seasonTrim" then
			n += 1
		end
	end
	return n
end
local function call(p, v)
	sched.advance(1)
	return setTrim(p, v)
end

local a = { UserId = 1, Name = "A", Parent = true }
local s = PD.join(a)
s.data.rebirths = 3
Service.check(a)
check(s.data.seasonTrim == 0 and s.data.trophies.season5 == nil, "Season 4: a trim or season trophy already")
s.data.rebirths = 4 -- the New Season into Season 5
Service.check(a)
check(s.data.trophies.season5 ~= nil and s.data.seasonTrim == 5 and trimPatches(a) == 1, "Season 5: trophy %s trim %s patches %d", tostring(s.data.trophies.season5), tostring(s.data.seasonTrim), trimPatches(a))
local ok, msg = call(a, 0)
check(ok == true and s.data.seasonTrim == 0 and msg == "Team colours on every car", "SetTrim 0: %s %s", tostring(ok), tostring(msg))
ok, msg = call(a, 6)
check(ok == false and msg == "The Jade trim unlocks in Season 6" and s.data.seasonTrim == 0, "SetTrim 6 in Season 5: %s %s", tostring(ok), tostring(msg))
ok, msg = call(a, 5)
check(ok == true and s.data.seasonTrim == 5 and msg == "Copper trim on every car", "SetTrim 5: %s %s", tostring(ok), tostring(msg))
for _, bad in { 3, 5.5, 0 / 0, "5", nil, math.huge } do
	ok, msg = call(a, bad)
	check(ok == false and msg == "Bad request" and s.data.seasonTrim == 5, "SetTrim %s: %s %s", tostring(bad), tostring(ok), tostring(msg))
end
ok, msg = setTrim(a, 0)
check(ok == false and msg == "Slow down", "a quick second SetTrim: %s %s", tostring(ok), tostring(msg))
-- picked by hand: stays until the next season's trim comes
sched.advance(1)
call(a, 0)
Service.check(a)
check(s.data.seasonTrim == 0, "a check with no new season changed the pick")
s.data.rebirths = 5
Service.check(a)
check(s.data.seasonTrim == 6, "Season 6: trim %s, wanted 6", tostring(s.data.seasonTrim))

-- an old save already in Season 10
local b = { UserId = 2, Name = "B", Parent = true }
local sb = PD.join(b, { rebirths = 9 })
Service.check(b)
local got = 0
for season = 5, 10 do
	if sb.data.trophies["season" .. season] then
		got += 1
	end
end
check(got == 6 and sb.data.seasonTrim == 10, "Season 10 save: %d season trophies, trim %s", got, tostring(sb.data.seasonTrim))
sched.advance(15)
check(#sched.errors == 0, "task errors: %s", table.concat(sched.errors, " | "))

C.finish()
