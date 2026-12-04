--!nocheck
-- The Grand Prix payout in Services/RaceService: the REAL payout and isClassified (reached through
-- a test hook) with the real Races, Shop and Format, and stand-ins for PlayerData, RewardService
-- and Net (the other modules RaceService loads are empty stand-ins: payout never reads them).
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_payout.luau -a "$(cat src/server/Services/RaceService.luau)"
--
-- Checks cash, raceBoosts and the race stats for: P1 and P3 finishes, a finisher past the prize
-- table, a classified car that did not finish (paid its place, not counted as a finish or
-- podium), a DNF after lap 1 (the DNF prize), an AFK car on lap 0 (nothing, keeps its Race Day
-- boost), a disqualified car (nothing), a player who left, the fastest lap and new record
-- bonuses, the Pit Wall pass, and the Race Day boost used exactly once per paid race. And a winner
-- who leaves the game in the finish grace (others still running): paid P1 and counted as a win as
-- they leave (PlayerData.onLeaving), and listed with that prize, not paid again, in the results.
-- A leaver who took the flag first with a jump-start penalty, while a car a lap down can still come
-- in under their time: settled at the place behind it, so only one winner is paid and counted. A
-- leaver holding the fastest lap while a running car can still beat it: no bonus as they leave,
-- the final holder alone is paid it in the results; with nobody left able to beat it, it is paid:
-- an AI car whose known pace brings it round slower (or after the results), a player on a voided
-- lap, or in a car whose lap floor is slower than it.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Races = require("../../src/shared/Config/Races")
local Shop = require("../../src/shared/Config/Shop")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/race_payout.luau -a "$(cat src/server/Services/RaceService.luau)"'
local HOOK = [[RaceService.__t = {
	payout = payout,
	isClassified = isClassified,
	settleLeaver = settleLeaver,
	results = results,
	setRace = function(r) race = r end,
	setLapLength = function(l) lapLength = l end,
	useAITimeAt = function(f) aiTimeAt = f end,
}]]
local source = SvcLoad.source((...), "RaceService", USAGE, HOOK)
local C = SvcLoad.checker("race_payout")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	raceBoosts = 0,
	race = { started = 0, finishes = 0, wins = 0, podiums = 0, gpBest = 0, gpBestVehicle = "", gpPriorSkill = 0 },
})
PD.rate = 10
local rewardChecks = 0
local stubs = {
	["Shared.Config.Races"] = Races,
	["Shared.Config.Shop"] = Shop,
	["Shared.Util.Format"] = Format,
	["Shared.Net.Net"] = net,
	["Services.PlayerData"] = PD,
	["Services.RewardService"] = {
		check = function()
			rewardChecks += 1
		end,
	},
}
stubs["Services.VehicleService"] = {
	active = function()
		return nil
	end,
}
for _, name in { "Shared.Config.Circuit", "Shared.Config.Vehicles", "Shared.Config.Catalog", "Shared.Config.Teams", "Shared.Config.LapTimes", "Shared.Config.Tyres", "Shared.Vehicle.VehicleSpecs", "Shared.Track.TrackPath", "Shared.Track.CircuitPath", "Shared.Track.PitLane", "Shared.Track.SpeedProfile", "Services.Plots", "Services.Leaderboards", "Services.PitService" } do
	stubs[name] = {}
end
-- the finish arrival at the hub, in front of the leaderboards (RaceService sendToBoards)
stubs["Services.Lobby"] = {
	spawnCFrame = function()
		return "hub"
	end,
}
local RaceService = SvcLoad.load(source, "RaceService", { sched = sched, stubs = stubs })
local T = RaceService.__t
assert(T and T.payout and T.isClassified and T.settleLeaver and T.results, "RaceService test hook missing")
local RACE_DAY = (Shop.ProductByKey.RaceDay and Shop.ProductByKey.RaceDay.amount) or 3

local GP
for _, e in Races.Events do
	if e.key == "GrandPrix" then
		GP = e
	end
end
assert(GP and GP.laps >= 2, "no Grand Prix event of 2+ laps")
local race = { event = GP, laps = GP.laps }

local n = 0
local function newCar(opts, data)
	n += 1
	local p = { UserId = n, Name = "P" .. n, Parent = true }
	local s = PD.join(p, data)
	if opts.pitWall then
		s.passes.PitWall = true
	end
	local car = {
		id = "car" .. n,
		player = p,
		finished = opts.finished == true,
		dnf = opts.dnf == true,
		disqualified = opts.disqualified == true,
		lap = opts.lap or 0,
		newRecord = opts.newRecord == true,
	}
	return car, s
end
-- the prize rules as Config/Races states them (income seconds and floor, times the event's mult)
local function income(seconds, floor)
	return math.max(floor, PD.rate * seconds)
end
local function placePrize(pos, mult)
	local sec = Races.PRIZE_SECONDS[pos] or Races.PRIZE_FINISHER.seconds
	local fl = Races.PRIZE_FLOOR[pos] or Races.PRIZE_FINISHER.floor
	return income(sec * mult, fl * mult)
end
local function pay(car, pos, fastest, r)
	return T.payout(r or race, car, pos, fastest == true)
end
local function stats(s)
	local d = s.data.race
	return d.finishes, d.wins, d.podiums
end
local function same(s, f, w, p, name)
	local a, b, c = stats(s)
	check(a == f and b == w and c == p, "%s: finishes/wins/podiums %d/%d/%d, wanted %d/%d/%d", name, a, b, c, f, w, p)
end
local half = math.max(1, math.ceil(GP.laps / 2))

-- P1 and P3 finishes
do
	local car, s = newCar({ finished = true, lap = GP.laps })
	local cash = pay(car, 1)
	local want = math.floor(placePrize(1, GP.prizeMult) + 0.5)
	check(cash == want and s.data.cash == want, "P1: paid %d, wanted %d", s.data.cash, want)
	same(s, 1, 1, 1, "P1")
	check(#net.of("Celebrate", car.player) == 1 and net.of("Celebrate", car.player)[1].args[1] == "RaceWin", "P1: no win celebration")

	local car3, s3 = newCar({ finished = true, lap = GP.laps })
	pay(car3, 3)
	check(s3.data.cash == math.floor(placePrize(3, GP.prizeMult) + 0.5), "P3: paid %d", s3.data.cash)
	same(s3, 1, 0, 1, "P3")
	check(net.of("Celebrate", car3.player)[1] and net.of("Celebrate", car3.player)[1].args[1] == "Podium", "P3: no podium celebration")

	local car9, s9 = newCar({ finished = true, lap = GP.laps })
	pay(car9, #Races.PRIZE_SECONDS + 3)
	check(s9.data.cash == math.floor(income(Races.PRIZE_FINISHER.seconds * GP.prizeMult, Races.PRIZE_FINISHER.floor * GP.prizeMult) + 0.5), "past the prize table: paid %d", s9.data.cash)
	same(s9, 1, 0, 0, "past the prize table")
end

-- classified but not finished (running at the end with half the distance): paid its place, not a finish
do
	local car, s = newCar({ finished = false, lap = half })
	check(T.isClassified(race, car), "classified: half the distance is not classified")
	pay(car, 2)
	check(s.data.cash == math.floor(placePrize(2, GP.prizeMult) + 0.5), "classified: paid %d", s.data.cash)
	same(s, 0, 0, 0, "classified, not finished")
	check(#net.of("Celebrate", car.player) == 0, "classified, not finished: celebrated a podium")
	local short = newCar({ finished = false, lap = half - 1 })
	check(half - 1 < 1 or not T.isClassified(race, short), "classified: under half the distance is classified")
end

-- a DNF after lap 1: the DNF prize; a DNF is never classified even with laps done
do
	local car, s = newCar({ dnf = true, lap = 1 })
	pay(car, 4)
	check(s.data.cash == math.floor(income(Races.PRIZE_DNF.seconds * GP.prizeMult, Races.PRIZE_DNF.floor * GP.prizeMult) + 0.5), "DNF after lap 1: paid %d", s.data.cash)
	same(s, 0, 0, 0, "DNF")
	local late = newCar({ dnf = true, lap = GP.laps - 1 })
	check(not T.isClassified(race, late), "DNF: a retired car is classified")
end

-- an AFK car on lap 0: nothing, and it keeps its Race Day boost
do
	local car, s = newCar({ lap = 0 }, { raceBoosts = 1 })
	local cash = pay(car, 6)
	check(cash == 0 and s.data.cash == 0, "AFK on lap 0: paid %d", s.data.cash)
	check(s.data.raceBoosts == 1, "AFK on lap 0: the Race Day boost was used")
	same(s, 0, 0, 0, "AFK")
end

-- disqualified: nothing, boost kept, no stats; a player who left: nothing
do
	local car, s = newCar({ finished = true, lap = GP.laps, disqualified = true }, { raceBoosts = 1 })
	check(pay(car, 1) == 0 and s.data.cash == 0 and s.data.raceBoosts == 1, "disqualified: paid or used the boost")
	same(s, 0, 0, 0, "disqualified")
	local gone, gs = newCar({ finished = true, lap = GP.laps })
	gone.player.Parent = nil
	check(pay(gone, 1) == 0 and gs.data.cash == 0, "left the game: paid")
end

-- the fastest lap and new record bonuses (on top of the place; not tripled by Race Day)
do
	local car, s = newCar({ finished = true, lap = GP.laps, newRecord = true })
	pay(car, 2, true)
	local want = placePrize(2, GP.prizeMult) + income(Races.FASTEST_LAP_BONUS.seconds, Races.FASTEST_LAP_BONUS.floor) + income(Races.RECORD_BONUS.seconds, Races.RECORD_BONUS.floor)
	check(s.data.cash == math.floor(want + 0.5), "bonuses: paid %d, wanted %d", s.data.cash, math.floor(want + 0.5))
	-- an AFK car with the fastest lap flag gets only the bonus
	local afk, as = newCar({ lap = 0 })
	pay(afk, 7, true)
	check(as.data.cash == math.floor(income(Races.FASTEST_LAP_BONUS.seconds, Races.FASTEST_LAP_BONUS.floor) + 0.5), "fastest lap on lap 0: paid %d", as.data.cash)
end

-- the Pit Wall pass multiplies the position prize
do
	local car, s = newCar({ finished = true, lap = GP.laps, pitWall = true })
	pay(car, 1)
	check(s.data.cash == math.floor(placePrize(1, GP.prizeMult) * Shop.PIT_WALL_PRIZE_MULT + 0.5), "Pit Wall: paid %d", s.data.cash)
end

-- Race Day: each paid race uses exactly one boost and triples the place prize
do
	local car, s = newCar({ finished = true, lap = GP.laps, pitWall = true }, { raceBoosts = 2 })
	pay(car, 1, true)
	local want = placePrize(1, GP.prizeMult) * Shop.PIT_WALL_PRIZE_MULT * RACE_DAY + income(Races.FASTEST_LAP_BONUS.seconds, Races.FASTEST_LAP_BONUS.floor)
	check(s.data.cash == math.floor(want + 0.5), "Race Day: paid %d, wanted %d", s.data.cash, math.floor(want + 0.5))
	check(s.data.raceBoosts == 1, "Race Day: %d boosts left after one race, wanted 1", s.data.raceBoosts)
	-- the next race (a DNF after lap 1, still a paid prize) uses the second
	local car2 = newCar({ dnf = true, lap = 1 })
	car2.player = car.player
	pay(car2, 5)
	check(s.data.raceBoosts == 0, "Race Day: the second paid race did not use the second boost")
	-- and with none left nothing goes negative
	local car3 = newCar({ finished = true, lap = GP.laps })
	car3.player = car.player
	pay(car3, 1)
	check(s.data.raceBoosts == 0, "Race Day: boosts went below 0")
end

-- a one-lap Shootout classifies after one lap
do
	local shoot
	for _, e in Races.Events do
		if e.laps == 1 then
			shoot = e
		end
	end
	if shoot then
		local r = { event = shoot, laps = 1 }
		local car, s = newCar({ lap = 1 })
		check(T.isClassified(r, car), "Shootout: one lap is not classified")
		pay(car, 1, false, r)
		check(s.data.cash == math.floor(placePrize(1, shoot.prizeMult) + 0.5), "Shootout: paid %d", s.data.cash)
		same(s, 0, 0, 0, "Shootout running at the end")
	end
end

-- took the flag, then left the game during the finish grace while another driver is still running:
-- settled as they leave (their save still loaded), and the results list it without paying twice
do
	T.setLapLength(1000)
	PD.onLeaving(T.settleLeaver) -- as RaceService.init does
	local function standing(car)
		car.standing = { id = car.id, pos = 0, lap = car.lap, distance = 0, finished = car.finished, penalty = 0, dnf = car.dnf }
		car.t = { distance = car.lap * 1000, speed = 50, lastT = 301, lapStart = 250, valid = true, nextLine = car.lap + 1 }
		car.vehicle = car.vehicle or "F1"
		car.vmax = 185
		car.checkpoints = {}
		car.slot = 1
		car.penalty = 0
		car.traction = 100
		car.pits = 0
		car.name = car.player.Name
	end
	local winner, ws = newCar({ finished = true, lap = GP.laps }, { raceBoosts = 1 })
	winner.time, winner.finishOrder = 300, 1
	local other, os_ = newCar({ lap = GP.laps - 1 })
	other.finishOrder = 0
	standing(winner)
	standing(other)
	local r = {
		id = 99,
		event = GP,
		laps = GP.laps,
		state = Races.States.Finishing,
		cars = { other, winner },
		byPlayer = { [winner.player] = winner, [other.player] = other },
		finishers = 1,
		standings = { raceId = 99, state = Races.States.Finishing, cars = {} },
	}
	T.setRace(r)
	PD.leave(winner.player) -- PlayerRemoving: the player is still parented while it runs
	winner.player.Parent = nil
	local want = math.floor(placePrize(1, GP.prizeMult) * RACE_DAY + 0.5)
	check(ws.data.cash == want, "left in the grace: paid %d, wanted %d", ws.data.cash, want)
	same(ws, 1, 1, 1, "left in the grace")
	check(ws.data.raceBoosts == 0, "left in the grace: the Race Day boost was not used")
	check(os_.data.cash == 0, "left in the grace: the driver still running was paid early")
	-- the race ends: the leaver is listed P1 with that prize, the other driver is paid their place
	other.finished, other.time, other.finishOrder = true, 400, 2
	other.lap = GP.laps
	T.results(r)
	local result = net.of("RaceResult")[1]
	local award
	for _, a in (result and result.args[1].awards) or {} do
		if a.id == winner.id then
			award = a
		end
	end
	check(award ~= nil and award.pos == 1 and award.cash == want, "left in the grace: results list %s", if award then ("P%d $%d"):format(award.pos, award.cash) else "nothing")
	check(ws.data.cash == want, "left in the grace: paid twice (%d)", ws.data.cash)
	check(os_.data.cash == math.floor(placePrize(2, GP.prizeMult) + 0.5), "left in the grace: P2 paid %d", os_.data.cash)
	-- a driver who leaves while still running is not settled early (they retire: DNF prize at the end)
	local runner, rs = newCar({ lap = 1 })
	standing(runner)
	local r2 = { id = 100, event = GP, laps = GP.laps, state = Races.States.Racing, cars = { runner }, byPlayer = { [runner.player] = runner }, finishers = 0, standings = { cars = {} } }
	T.setRace(r2)
	PD.leave(runner.player)
	check(rs.data.cash == 0 and runner.paid == nil, "left while running: settled as a finisher")

	local FL = income(Races.FASTEST_LAP_BONUS.seconds, Races.FASTEST_LAP_BONUS.floor)
	local LO = 1000
	-- the leaver has the flag (time `time`, penalty `pen`, best lap `best`); `other` is still on
	-- its last lap (or `down` laps down), last sampled `since` seconds after lights out, on a lap
	-- begun at `lapAt` seconds after lights out
	local function grace(o)
		local leaver, ls = newCar({ finished = true, lap = GP.laps })
		local runner2, os2 = newCar({ lap = GP.laps - (o.down or 1) })
		standing(leaver)
		standing(runner2)
		leaver.time, leaver.penalty, leaver.finishOrder, leaver.best = o.time, o.pen or 0, 1, o.best
		runner2.finishOrder = 0
		runner2.t.lastT, runner2.t.lapStart = LO + o.since, LO + (o.lapAt or o.since)
		runner2.best = o.otherBest
		if o.vehicle then
			runner2.vehicle = o.vehicle
		end
		if o.void then
			runner2.t.valid = false
		end
		if o.aiLap then -- an AI car: its next crossing `aiLap` seconds after it began this lap
			runner2.player = nil
			T.useAITimeAt(function(_, car, d)
				assert(car == runner2 and d == runner2.t.nextLine * 1000, "aiTimeAt asked about the wrong car or distance")
				return runner2.t.lapStart + o.aiLap
			end)
		end
		local r = {
			id = 200 + n,
			event = GP,
			laps = GP.laps,
			state = Races.States.Finishing,
			cars = { runner2, leaver },
			byPlayer = { [leaver.player] = leaver },
			lightsOut = LO,
			finishers = 1,
			finishBy = if o.by then LO + o.by else nil,
			fastest = if o.best then { id = leaver.id, time = o.best } else nil,
			standings = { raceId = 200 + n, state = Races.States.Finishing, cars = {} },
		}
		if runner2.player then
			r.byPlayer[runner2.player] = runner2
		end
		T.setRace(r)
		PD.leave(leaver.player)
		leaver.player.Parent = nil
		return r, leaver, ls, runner2, os2
	end
	local function awardOf(r, car)
		local all = net.of("RaceResult")
		for _, ev in all do
			local res = ev.args[1]
			if res.raceId == r.id then
				for _, a in res.awards do
					if a.id == car.id then
						return a
					end
				end
			end
		end
		return nil
	end
	-- took the flag first with a 5 s jump-start penalty (time 305); the other driver, on their last
	-- lap at 301 s, can still come in under it: the leaver is settled P2, and when the other crosses
	-- at 302 they alone are paid and counted the win
	do
		local r, leaver, ls, other2, os2 = grace({ time = 305, pen = 5, since = 301 })
		local p2 = math.floor(placePrize(2, GP.prizeMult) + 0.5)
		check(ls.data.cash == p2, "penalised leaver: paid %d, wanted the P2 prize %d", ls.data.cash, p2)
		same(ls, 1, 0, 1, "penalised leaver")
		other2.finished, other2.time, other2.finishOrder, other2.lap = true, 302, 2, GP.laps
		T.results(r)
		check(os2.data.cash == math.floor(placePrize(1, GP.prizeMult) + 0.5), "penalised leaver: the winner paid %d", os2.data.cash)
		same(os2, 1, 1, 1, "the driver who beat the penalised leaver")
		local a = awardOf(r, leaver)
		check(a ~= nil and a.pos == 2 and a.cash == p2, "penalised leaver: results list %s", if a then ("P%d $%d"):format(a.pos, a.cash) else "nothing")
	end
	-- the same, but the other driver is already past 305 s on their last lap, or a lap further
	-- down: they cannot beat the leaver, who is paid P1
	do
		local _, _, ls = grace({ time = 305, pen = 5, since = 306 })
		check(ls.data.cash == math.floor(placePrize(1, GP.prizeMult) + 0.5), "penalised leaver, unbeatable: paid %d", ls.data.cash)
		same(ls, 1, 1, 1, "penalised leaver, unbeatable")
		local _, _, ls2 = grace({ time = 305, pen = 5, since = 250, down = 2 })
		check(ls2.data.cash == math.floor(placePrize(1, GP.prizeMult) + 0.5), "penalised leaver, other a lap down: paid %d", ls2.data.cash)
	end
	-- the leaver holds the fastest lap (60 s) but the other driver began their last lap 11 s ago:
	-- no bonus as they leave; the other then laps in 55 s and the results pay them the bonus alone
	do
		local r, leaver, ls, other2, os2 = grace({ time = 300, best = 60, since = 301, lapAt = 290 })
		local p1 = math.floor(placePrize(1, GP.prizeMult) + 0.5)
		check(ls.data.cash == p1, "fastest-lap leaver: paid %d, wanted the P1 prize %d without the bonus", ls.data.cash, p1)
		r.fastest = { id = other2.id, time = 55 }
		other2.best, other2.finished, other2.time, other2.finishOrder, other2.lap = 55, true, 345, 2, GP.laps
		T.results(r)
		check(os2.data.cash == math.floor(placePrize(2, GP.prizeMult) + FL + 0.5), "fastest-lap leaver: the new holder paid %d", os2.data.cash)
		local a, b = awardOf(r, leaver), awardOf(r, other2)
		check(a ~= nil and a.fastestLap == false and a.cash == p1, "fastest-lap leaver: listed with the fastest lap or the wrong prize")
		check(b ~= nil and b.fastestLap == true, "fastest-lap leaver: the new holder not listed with the fastest lap")
	end
	-- the other driver began their last lap 61 s ago: they cannot beat 60 s, so it is paid as the
	-- leaver goes, listed in the results and not paid to anyone else
	do
		local r, leaver, ls, other2, os2 = grace({ time = 300, best = 60, since = 301, lapAt = 240 })
		check(ls.data.cash == math.floor(placePrize(1, GP.prizeMult) + FL + 0.5), "fastest-lap leaver, unbeatable: paid %d", ls.data.cash)
		other2.finished, other2.time, other2.finishOrder, other2.lap = true, 345, 2, GP.laps
		T.results(r)
		check(os2.data.cash == math.floor(placePrize(2, GP.prizeMult) + 0.5), "fastest-lap leaver, unbeatable: the other paid %d", os2.data.cash)
		local a = awardOf(r, leaver)
		check(a ~= nil and a.fastestLap == true, "fastest-lap leaver, unbeatable: not listed with the fastest lap")
	end
	-- the leaver holds 60 s and an AI car began its last lap 11 s ago at 64 s pace: it cannot beat
	-- it, so the bonus is paid as they leave and they are listed with it
	do
		local r, leaver, ls, ai = grace({ time = 300, best = 60, since = 301, lapAt = 290, aiLap = 64, by = 400 })
		check(ls.data.cash == math.floor(placePrize(1, GP.prizeMult) + FL + 0.5), "fastest-lap leaver, slower AI: paid %d without the bonus", ls.data.cash)
		ai.finished, ai.time, ai.finishOrder, ai.lap = true, 354, 2, GP.laps
		T.results(r)
		local a = awardOf(r, leaver)
		check(a ~= nil and a.fastestLap == true, "fastest-lap leaver, slower AI: not listed with the fastest lap")
	end
	-- an AI car at 58 s pace can beat it: no bonus as they leave; one at 58 s pace that only gets
	-- round after the results (finishBy) cannot
	do
		local _, _, ls = grace({ time = 300, best = 60, since = 301, lapAt = 290, aiLap = 58, by = 350 })
		check(ls.data.cash == math.floor(placePrize(1, GP.prizeMult) + 0.5), "fastest-lap leaver, quicker AI: paid %d", ls.data.cash)
		local _, _, ls2 = grace({ time = 300, best = 60, since = 301, lapAt = 290, aiLap = 58, by = 340 })
		check(ls2.data.cash == math.floor(placePrize(1, GP.prizeMult) + FL + 0.5), "fastest-lap leaver, AI after the results: paid %d", ls2.data.cash)
	end
	-- a player still running on a voided lap, or in a car whose lap floor is slower than 60 s (the
	-- Rusty Bike): neither can beat it, so it is paid
	do
		local _, _, ls = grace({ time = 300, best = 60, since = 301, lapAt = 290, void = true })
		check(ls.data.cash == math.floor(placePrize(1, GP.prizeMult) + FL + 0.5), "fastest-lap leaver, other lap void: paid %d", ls.data.cash)
		local _, _, ls2 = grace({ time = 300, best = 60, since = 301, lapAt = 290, vehicle = "RustyBike" })
		check(ls2.data.cash == math.floor(placePrize(1, GP.prizeMult) + FL + 0.5), "fastest-lap leaver, slow car: paid %d", ls2.data.cash)
	end
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
