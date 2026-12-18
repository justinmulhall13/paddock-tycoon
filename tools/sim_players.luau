--!strict
-- Time to max for real players: a Monte Carlo over player archetypes.
-- Run: luau tools/sim_players.luau [-a SEEDS [COHORT_SEEDS [guide]]]   (from the repo root; defaults 200 / 1000)
--      (`guide`: the pad guide's assumed effect, notice + walk x GUIDE_FACTOR; see ARCHES below)
--      luau tools/sim_players.luau -a sens [SEEDS]          (sensitivity: one input moved at a time; 60)
--
-- tools/sim.luau is one greedy, perfect player who laps without stopping. This plays the live
-- rules instead, second by second (DT), through the same shared config the server runs on:
--   income      Progress.derive (trophies count) / bestLap / aiRate / incomeRate, Economy.lapCash and
--               globalMult (free group bonus, timed 2x boosts); no Robux passes or products
--   sessions    real session lengths, sessions a day and days played, a join overhead, time off
--               the plot (free roam, menus, garage), lap times slower than ideal, void laps
--   buying      only on walk-over pads (Services/BuyPads): a delay to notice, a walk to the pad
--               (shorter for the next pad straight after), cheapest-first or not, kids who save
--               for the next car and ignore cheaper pads
--   races       a race every Races.INTERVAL on the server's clock; joined or not; lobby, drive
--               (capped at MAX_DURATION, classified on half distance), results and the trip home;
--               prize = RaceService payout (seconds of PlayerData.incomeRate, floors, prizeMult,
--               DNF, fastest lap); podium / win trophies
--   rewards     daily streak (Rewards.Daily, day 7 boost) and per-session playtime gifts
--   AI drivers  pay while the owner is in the server (walks, races, idle included), half a lap
--               lost when their clock restarts (AIDrivers.tickPlot), offline 25% capped at 8 h
--               paid on join (AIDrivers.offline); left-running clients idle-kicked at 20 min
--               unless an auto-clicker keeps them in
--   seasons     New Season at the Team Office (fee Progress.seasonFee, cash wiped) up to
--               Season 10 (Services/Purchases.FINAL_REBIRTH); Season 4 complete = all content
--
-- Two modes per archetype. HABIT: the player keeps their play pattern until Season 10 is
-- complete (time-to-milestone distributions). COHORT: the same player with churn (day-return
-- odds, early bail-outs), to show who ever gets there.
local Core = require("./econ_core")
local Catalog, Economy, Races, Tracks, Vehicles = Core.Catalog, Core.Economy, Core.Races, Core.Tracks, Core.Vehicles
local Progress = require("../src/shared/Config/Progress")
local Rewards = require("../src/shared/Config/Rewards")
local LapTimes = require("../src/shared/Config/LapTimes")

local args = { ... }
local SEEDS = tonumber(args[1]) or 200
local COHORT_SEEDS = tonumber(args[2]) or 1000

-- Services/Purchases.FINAL_REBIRTH (a server module, so not required here): Season 10 is the last
local FINAL_REBIRTH = Catalog.MAX_GATED_REBIRTH + 6
local IDLE_KICK = 20 * 60 -- Roblox disconnects an idle client after 20 minutes
local DT = 2
local DAY = 86400
local HABIT_MAX_DAYS = 730
local COHORT_DAYS = 60

-- ───────────── random helpers ─────────────
local function uniform(a: number, b: number): number
	return a + (b - a) * math.random()
end
local function bern(p: number): boolean
	return math.random() < p
end
local function normal(): number
	local u = math.max(1e-12, math.random())
	return math.sqrt(-2 * math.log(u)) * math.cos(2 * math.pi * math.random())
end
-- lognormal with this median and 90th percentile
local function logn(median: number, p90: number): number
	if median <= 0 then
		return 0
	end
	return median * math.exp(normal() * math.log(p90 / median) / 1.2816)
end
local function expo(mean: number): number
	return -mean * math.log(1 - math.random())
end

-- ───────────── archetypes ─────────────
-- Anchored on GameAnalytics' 2025 Roblox benchmarks (per-player session P50 6.6 min, P75 14.5,
-- P90 26.4; daily playtime per game P50 16.8 min, P90 65; D1 ~10%, D7 ~1.6%, D30 ~0.5%) and the
-- Roblox age split (about a third of DAU under 13). Everything here is an assumption the output
-- inherits; change it here, not in the engine.
type Arch = {
	key: string,
	name: string,
	share: number, -- of new players (for the blended cohort line)
	sessionMed: number, -- minutes of play per session (median, 90th percentile)
	sessionP90: number,
	sessions: () -> number, -- sessions on a day played
	startHour: number, -- first session of the day, and hours between sessions
	spacing: number,
	habitDay: (day: number) -> number, -- chance of playing on day `day` (0 = first day, always played)
	cohortDay: (day: number) -> number,
	eff: number, -- ideal lap / their lap (crashes and resets included)
	streak: number, -- average clean-lap streak multiplier (Economy.streakMult)
	void: number, -- share of laps voided (wandered off, Laps.luau) that pay nothing
	explore: number, -- share of in-session time off the plot laps (roam, garage, menus, avatar)
	exploreMean: number, -- seconds per spell
	notice: number, -- seconds from affordable to heading for the pad (median; p90 = 3x)
	walk: number, -- seconds to reach the pad and step on it (the next pad straight after: 40%)
	-- (both set before the pad guide, client Controllers/PadGuide; GUIDE_FACTOR below)
	cheapest: number, -- chance they buy the cheapest affordable pad (else a random affordable one)
	fixate: number, -- chance, at each buy, that they save for the next car and ignore cheaper pads
	raceJoin: number, -- races entered of those that open while they play
	raceSkill: number, -- GP laps at this fraction of the ideal (LapTimes.GP)
	posMean: number, -- finishing position on an 8-car grid (mean, spread)
	posSd: number,
	dnf: number,
	fastestLap: number,
	raceReturn: number, -- seconds from being sent home to lapping the plot again
	giftClaim: number, -- chance each playtime gift is claimed
	dailyClaim: number,
	group: number, -- chance they are in the creator group (x1.1, free)
	leaveRunning: number, -- chance a session ends with the client left open (idle-kicked at 20 min)
	autoClicker: number, -- chance (per player) an auto-clicker keeps a left-open client in
	autoHours: { number }, -- how long an auto-clicked client stays in
	afterEvery: boolean, -- leaves the client open after every session (the AFK idler)
	firstBail: number, -- COHORT: chance the first session ends inside 5 minutes
	dryQuit: number, -- COHORT: chance per 2 minutes without a purchase of leaving the session
	quitNoVehicle: boolean, -- COHORT: never returns if the first session ends with no vehicle
	quitNoDriver: boolean, -- COHORT: never returns if there is no AI driver after session 2
	quitAtSeason2: number, -- COHORT: chance of quitting at the first New Season (it feels like a reset)
}

local function decay(d1: number, d7: number, d30: number, tail: number): (day: number) -> number
	return function(day: number): number
		if day <= 1 then
			return d1
		elseif day <= 7 then
			return d1 * (d7 / d1) ^ ((day - 1) / 6)
		elseif day <= 30 then
			return d7 * (d30 / d7) ^ ((day - 7) / 23)
		end
		return tail
	end
end
local function const(p: number): (day: number) -> number
	return function(_day: number): number
		return p
	end
end

local ARCHES: { Arch } = {
	{
		key = "casual",
		name = "Casual kid (8-12, phone/tablet, ~55%)",
		share = 0.55,
		sessionMed = 10,
		sessionP90 = 16,
		sessions = function()
			return if bern(0.3) then 2 else 1
		end,
		startHour = 16,
		spacing = 3,
		habitDay = const(0.45),
		cohortDay = function(day: number): number
			return if day <= 1 then 0.15 elseif day <= 7 then 0.06 elseif day <= 30 then 0.015 else 0.01
		end,
		eff = 0.58,
		streak = 1.02,
		void = 0.05,
		explore = 0.25,
		exploreMean = 90,
		notice = 12,
		walk = 22,
		cheapest = 0.3,
		fixate = 0.25,
		raceJoin = 0.4,
		raceSkill = 0.65,
		posMean = 6,
		posSd = 1.6,
		dnf = 0.25,
		fastestLap = 0.03,
		raceReturn = 30,
		giftClaim = 0.7,
		dailyClaim = 0.85,
		group = 0.2,
		leaveRunning = 0,
		autoClicker = 0,
		autoHours = { 0, 0 },
		afterEvery = false,
		firstBail = 0.5,
		dryQuit = 0.5,
		quitNoVehicle = true,
		quitNoDriver = false,
		quitAtSeason2 = 0.3,
	},
	{
		key = "regular",
		name = "Regular (11-15, PC/mixed, ~30%)",
		share = 0.30,
		sessionMed = 20,
		sessionP90 = 30,
		sessions = function()
			local r = math.random()
			return if r < 0.25 then 1 elseif r < 0.75 then 2 else 3
		end,
		startHour = 16,
		spacing = 3,
		habitDay = function(day: number): number
			return if day < 7 then 0.57 else 0.43
		end,
		cohortDay = decay(0.35, 0.20, 0.06, 0.03),
		eff = 0.72,
		streak = 1.08,
		void = 0.02,
		explore = 0.12,
		exploreMean = 60,
		notice = 5,
		walk = 16,
		cheapest = 0.8,
		fixate = 0.15,
		raceJoin = 0.75,
		raceSkill = 0.75,
		posMean = 4,
		posSd = 1.6,
		dnf = 0.10,
		fastestLap = 0.10,
		raceReturn = 20,
		giftClaim = 0.9,
		dailyClaim = 0.95,
		group = 0.4,
		leaveRunning = 0.15,
		autoClicker = 0,
		autoHours = { 0, 0 },
		afterEvery = false,
		firstBail = 0.15,
		dryQuit = 0,
		quitNoVehicle = false,
		quitNoDriver = false,
		quitAtSeason2 = 0.3,
	},
	{
		key = "grinder",
		name = "Grinder (12-16, PC, core user, ~10%)",
		share = 0.10,
		sessionMed = 45,
		sessionP90 = 75,
		sessions = function()
			return 3
		end,
		startHour = 11,
		spacing = 4,
		habitDay = const(0.93),
		cohortDay = function(day: number): number
			return 0.93 * (0.5 / 0.93) ^ (math.min(day, 60) / 30)
		end,
		eff = 0.88,
		streak = 1.2,
		void = 0,
		explore = 0.05,
		exploreMean = 45,
		notice = 2,
		walk = 10,
		cheapest = 1,
		fixate = 0,
		raceJoin = 1,
		raceSkill = 0.88,
		posMean = 2,
		posSd = 1.2,
		dnf = 0.03,
		fastestLap = 0.30,
		raceReturn = 12,
		giftClaim = 1,
		dailyClaim = 1,
		group = 0.7,
		leaveRunning = 0,
		autoClicker = 0.2, -- macro users: the last session of the day is left running 2-4 h
		autoHours = { 2, 4 },
		afterEvery = false,
		firstBail = 0,
		dryQuit = 0,
		quitNoVehicle = false,
		quitNoDriver = false,
		quitAtSeason2 = 0.05,
	},
	{
		key = "afk",
		name = "AFK idler (9-14, ~5%)",
		share = 0.05,
		sessionMed = 15,
		sessionP90 = 20,
		sessions = function()
			return 3
		end,
		startHour = 15,
		spacing = 3,
		habitDay = const(0.71),
		cohortDay = decay(0.6, 0.4, 0.15, 0.1),
		eff = 0.65,
		streak = 1.05,
		void = 0.03,
		explore = 0.10,
		exploreMean = 60,
		notice = 6,
		walk = 16,
		cheapest = 0.8,
		fixate = 0.2,
		raceJoin = 0.5,
		raceSkill = 0.7,
		posMean = 5,
		posSd = 1.6,
		dnf = 0.15,
		fastestLap = 0.05,
		raceReturn = 25,
		giftClaim = 0.9,
		dailyClaim = 0.95,
		group = 0.4,
		leaveRunning = 1,
		autoClicker = 0.3,
		autoHours = { 4, 6 },
		afterEvery = true,
		firstBail = 0,
		dryQuit = 0,
		quitNoVehicle = false,
		quitNoDriver = true,
		quitAtSeason2 = 0.2,
	},
}

-- The pad guide (client Controllers/PadGuide, 2026-12-02): a trail of lights leads from the player
-- to the next pad they can afford; since 2026-12-03 only when they press FIND NEXT, so the `guide`
-- run is a ceiling (a press before every pad) and the default run the floor (never pressed).
-- Its effect is not measured yet (no play-test data):
-- the assumption is half the time to notice and walk to a pad (docs/TIME_TO_MAX.md, fix 4, which
-- modelled it so). The ARCHES numbers above stay as they were measured before it, so the default
-- run is the game without the guide; `guide` as the third argument runs with it:
--   luau tools/sim_players.luau -a 120 1000 guide
-- (the sensitivity run, -a sens, has it as its own row)
local GUIDE_FACTOR = 0.5
local GUIDE = args[3] == "guide"
if GUIDE then
	for _, a in ARCHES do
		a.notice *= GUIDE_FACTOR
		a.walk *= GUIDE_FACTOR
	end
end

-- The greedy sim's player run through this engine (validation): one endless session, 82%
-- laps, x1.15 streak, half the races, positions spread evenly, 4 s per buy, no time off the plot.
local PERFECT: Arch = table.clone(ARCHES[3])
PERFECT.key, PERFECT.name = "perfect", "Greedy sim player (engine check)"
PERFECT.eff, PERFECT.streak, PERFECT.void, PERFECT.explore = Core.PLAYER_EFFICIENCY, Core.AVG_STREAK, 0, 0
PERFECT.notice, PERFECT.walk, PERFECT.cheapest, PERFECT.fixate = 0, Core.BUY_OVERHEAD, 1, 0
PERFECT.raceJoin, PERFECT.raceSkill, PERFECT.posMean, PERFECT.posSd = Core.RACE_JOIN, Core.PLAYER_EFFICIENCY, 0, 0
PERFECT.dnf, PERFECT.fastestLap, PERFECT.raceReturn = 0, Core.RACE_FASTEST_LAP_CHANCE, 0
PERFECT.giftClaim, PERFECT.dailyClaim, PERFECT.group, PERFECT.autoClicker = 0, 0, 0, 0

-- ───────────── milestones ─────────────
local MILESTONES = {
	{ "vehicle", "First vehicle" },
	{ "kart", "Kart Circuit" },
	{ "driver", "First AI driver" },
	{ "gp1", "GP-1" },
	{ "s1", "Season 1 complete" },
}
for n = 2, FINAL_REBIRTH + 1 do
	table.insert(MILESTONES, { "ns" .. n, ("Season %d starts"):format(n) })
	if n == Catalog.MAX_GATED_REBIRTH + 1 then
		table.insert(MILESTONES, { "s4max", ("Season %d complete (all content)"):format(n) })
	end
end
table.insert(MILESTONES, { "s10max", ("Season %d complete (final)"):format(FINAL_REBIRTH + 1) })

-- ───────────── the engine ─────────────
type Gap = { len: number, label: string, season: number }

local function newPlayer(arch: Arch, cohort: boolean, noTrophies: boolean?): any
	return {
		arch = arch,
		cohort = cohort,
		noTrophies = noTrophies == true,
		t = 0,
		active = 0,
		cash = 0,
		owned = {},
		rebirths = 0,
		trophies = {},
		trophyN = 0,
		laps = 0,
		races = 0,
		podiums = 0,
		wins = 0,
		boost = 0,
		group = bern(arch.group),
		auto = bern(arch.autoClicker),
		lastLeave = -1,
		joinedAt = 0,
		giftNext = 1,
		dailyDay = -10,
		dailyStreak = 0,
		mode = "load",
		modeEnd = 0,
		target = nil,
		noticeAt = 0,
		chain = false,
		fixate = nil,
		lastBuyActive = 0,
		lastEventActive = 0,
		quiet = {}, -- [season] = Gap, no purchase and no race
		quiet3 = 0,
		played = {}, -- [day] = true
		src = {},
		dryMark = 120,
		ms = {},
		longest = {}, -- [season] = Gap
		gaps3 = 0, -- season 1 dry spells over 3 minutes
		sessions = 0,
		done = false,
		quit = false,
		endSession = false,
	}
end

local function stamp(P: any, key: string)
	if not P.ms[key] then
		P.ms[key] = { active = P.active, day = P.t // DAY + 1 }
	end
end

-- Cash in, by source (laps, ai, idle, offline, race, daily, gifts), for the income-mix line.
local function earn(P: any, src: string, amount: number)
	P.cash += amount
	P.src[src] = (P.src[src] or 0) + amount
end

local function recompute(P: any)
	local derived = Progress.derive(P.owned, if P.noTrophies then 0 else P.trophyN)
	local base = Economy.globalMult({
		rebirths = P.rebirths,
		rebirthStep = Catalog.REBIRTH_MULT_STEP,
		cashPass = false,
		vip = false,
		group = P.group,
		boostMult = 1,
	})
	local gm = if P.boost > 0 then base * 2 else base
	local a: Arch = P.arch
	local mult, lapT = Progress.bestLap(derived)
	P.derived = derived
	P.lapT = lapT / a.eff
	P.lapRate = Economy.lapCash(Tracks.byTier(derived.trackTier).lapBase, mult, derived.bonusPct, gm, a.streak) * (1 - a.void) / P.lapT
	P.aiRate = Progress.aiRate(derived, gm)
	P.aiRateBase = Progress.aiRate(derived, base)
	P.incRate = Progress.incomeRate(derived, gm)
	local aiLap = Progress.aiLapCash(derived, gm) or 0
	local key = if P.aiRate > 0 then ("%d/%s/%d"):format(math.min(Economy.MAX_AI_DRIVERS, derived.aiDrivers), derived.bestVehicle or "", derived.trackTier) else ""
	if P.aiKey and key ~= P.aiKey and key ~= "" then
		P.cash = math.max(0, P.cash - 0.5 * aiLap) -- AIDrivers.tickPlot restarts the lap clock
	end
	P.aiKey, P.aiLap = key, aiLap
	P.raceVeh = Core.raceVehicle(P)
end

local function vehicleOrder(P: any): number
	local best = 0
	for id in P.owned do
		local vid = Catalog.ById[id].effects.vehicle
		local v = vid and Vehicles.ById[vid]
		if v and not v.pass and v.order > best then
			best = v.order
		end
	end
	return best
end

local function checkTrophies(P: any)
	local gained = false
	for _, tr in Rewards.Trophies do
		if not P.trophies[tr.id] then
			local s = tr.stat
			local v = if s == "laps" then P.laps
				elseif s == "races" then P.races
				elseif s == "podiums" then P.podiums
				elseif s == "raceWins" then P.wins
				elseif s == "rebirths" then P.rebirths
				elseif s == "trackTier" then P.derived.trackTier
				else vehicleOrder(P)
			if v >= tr.goal then
				P.trophies[tr.id] = true
				if not tr.noBonus then -- (the season trophies from Season 5 on add no cash)
					P.trophyN += 1
				end
				gained = true
			end
		end
	end
	if gained then
		recompute(P)
	end
	-- next lap-count goal, so lapping only re-checks when it is crossed
	P.nextLapGoal = math.huge
	for _, tr in Rewards.Trophies do
		if tr.stat == "laps" and not P.trophies[tr.id] then
			P.nextLapGoal = math.min(P.nextLapGoal, tr.goal)
		end
	end
end

local function refreshAvail(P: any)
	local list = {}
	for _, it in Catalog.Items do
		if Core.available(P, it) then -- (Progress.available without the old-save land rule: far quicker)
			table.insert(list, it)
		end
	end
	table.sort(list, function(a, b)
		return a.price < b.price
	end)
	P.avail = list
	P.complete = Progress.isComplete(P.owned, P.rebirths)
	-- a kid who wants the next car saves for it and walks past cheaper pads
	P.fixate = nil
	if bern(P.arch.fixate) then
		for _, it in list do
			if it.effects.vehicle then
				P.fixate = it
				break
			end
		end
	end
end

local function addBoost(P: any, minutes: number)
	local was = P.boost > 0
	P.boost += minutes * 60
	if not was then
		recompute(P)
	end
end

local function chooseTarget(P: any): any
	if P.complete then
		if P.rebirths >= FINAL_REBIRTH then
			return nil
		end
		local fee = Progress.seasonFee(P.rebirths)
		return if P.cash >= fee then { season = true, price = fee, name = ("New Season %d fee"):format(P.rebirths + 2) } else nil
	end
	if P.fixate then
		return if P.cash >= P.fixate.price then P.fixate else nil
	end
	local n = 0
	for _, it in P.avail do
		if it.price <= P.cash then
			n += 1
		else
			break
		end
	end
	if n == 0 then
		return nil
	end
	return if bern(P.arch.cheapest) then P.avail[1] else P.avail[math.random(1, n)]
end

-- "Nothing happening": no purchase and no race (race time itself is not counted).
local function quietGap(P: any, label: string)
	local len = P.active - P.lastEventActive
	local season = P.rebirths + 1
	local g = P.quiet[season]
	if not g or len > g.len then
		P.quiet[season] = { len = len, label = label, season = season }
	end
	if season == 1 and len > 180 then
		P.quiet3 += 1
	end
	P.lastEventActive = P.active
end

local function recordGap(P: any, label: string)
	local len = P.active - P.lastBuyActive
	local season = P.rebirths + 1
	local g = P.longest[season]
	if not g or len > g.len then
		P.longest[season] = { len = len, label = label, season = season }
	end
	if season == 1 and len > 180 then
		P.gaps3 += 1
	end
	P.lastBuyActive = P.active
	P.dryMark = P.active + 120
	quietGap(P, label)
end

local function buy(P: any, it: any)
	if it.season then
		recordGap(P, it.name)
		P.rebirths += 1
		P.cash, P.owned = 0, {}
		stamp(P, "ns" .. (P.rebirths + 1))
		if P.cohort and P.rebirths == 1 and bern(P.arch.quitAtSeason2) then
			P.quit = true
		end
	else
		recordGap(P, it.name)
		P.cash -= it.price
		P.owned[it.id] = true
		if it.effects.vehicle then
			stamp(P, "vehicle")
		end
		if it.id == "t_kart" then
			stamp(P, "kart")
		elseif it.id == "a_driver1" then
			stamp(P, "driver")
		elseif it.id == "v_F1" then
			stamp(P, "gp1")
		end
	end
	refreshAvail(P)
	recompute(P)
	checkTrophies(P)
	if P.complete then
		if P.rebirths == 0 then
			stamp(P, "s1")
		elseif P.rebirths == Catalog.MAX_GATED_REBIRTH then
			stamp(P, "s4max")
		elseif P.rebirths == FINAL_REBIRTH then
			stamp(P, "s10max")
			P.done = true
		end
	end
end

local EVENT_WEIGHT = 0
for _, e in Races.Events do
	EVENT_WEIGHT += e.weight
end
local function pickEvent(): any
	local r = math.random() * EVENT_WEIGHT
	for _, e in Races.Events do
		r -= e.weight
		if r <= 0 then
			return e
		end
	end
	return Races.Events[1]
end

local function startRace(P: any, lightsOut: number)
	local a: Arch = P.arch
	local veh = P.raceVeh
	local ev = pickEvent()
	local ideal = LapTimes.GP[veh.id] or Core.GP_LAP_LENGTH / math.max(1, veh.vmax * veh.cornerFactor)
	local lap = ideal / a.raceSkill
	local drive = ev.laps * lap
	local capped = drive > Races.MAX_DURATION
	-- classified if the flag falls, or still running at the cap with half the laps done
	local classifiable = not capped or math.floor(Races.MAX_DURATION / lap) >= math.max(1, math.ceil(ev.laps / 2))
	local lobby = math.max(0, lightsOut - P.t)
	local dur = math.min(Races.MAX_DURATION, drive + 15) -- (+ the wait for the last cars over the line)
	P.mode = "race"
	P.modeEnd = P.t + lobby + dur + Races.RESULTS_SECONDS + a.raceReturn
	P.race = { ev = ev, classifiable = classifiable, finished = not capped }
	P.races += 1
	quietGap(P, "a Grand Prix")
end

local function payRace(P: any)
	local a: Arch = P.arch
	local r = P.race
	local e = r.ev
	local pos: number
	if a.posSd == 0 then
		pos = math.random(1, Races.AI_FILL_TO) -- the greedy sim spreads places evenly
	else
		pos = math.clamp(math.floor(a.posMean + a.posSd * normal() + 0.5), 1, Races.AI_FILL_TO)
	end
	local dnf = bern(a.dnf)
	local seconds, floor = 0, 0
	if not dnf and r.classifiable then
		seconds = Races.PRIZE_SECONDS[pos] or Races.PRIZE_FINISHER.seconds
		floor = Races.PRIZE_FLOOR[pos] or Races.PRIZE_FINISHER.floor
		-- (RaceService counts podiums and wins only for cars that took the flag, not those
		-- classified at the MAX_DURATION cap)
		if r.finished and pos <= 3 then
			P.podiums += 1
		end
		if r.finished and pos == 1 then
			P.wins += 1
		end
	elseif bern(0.6) then -- retired after covering a lap
		seconds, floor = Races.PRIZE_DNF.seconds, Races.PRIZE_DNF.floor
	end
	if seconds > 0 then
		earn(P, "race", math.max(floor * e.prizeMult, P.incRate * seconds * e.prizeMult))
	end
	if not dnf and bern(a.fastestLap) then
		earn(P, "race", math.max(Races.FASTEST_LAP_BONUS.floor, P.incRate * Races.FASTEST_LAP_BONUS.seconds))
	end
	P.race = nil
	P.lastEventActive = P.active
	P.dryMark = P.active + 120
	checkTrophies(P)
end

local function tick(P: any)
	local a: Arch = P.arch
	P.t += DT
	P.active += DT
	if P.boost > 0 then
		P.boost -= DT
		if P.boost <= 0 then
			P.boost = 0
			recompute(P)
		end
	end
	earn(P, "ai", P.aiRate * DT)
	-- playtime gifts (per session: s.playtimeClaimed resets every join)
	local gift = Rewards.Playtime[P.giftNext]
	if gift and P.t - P.joinedAt >= gift.minute * 60 then
		P.giftNext += 1
		if bern(a.giftClaim) then
			earn(P, "gifts", math.max(50, P.incRate * gift.seconds))
			if gift.boostMinutes then
				addBoost(P, gift.boostMinutes)
			end
		end
	end
	-- the race clock: GO TO RACE opens ENTRY_LEAD before lights out
	if P.t >= P.nextLights - Races.ENTRY_LEAD then
		local lights = P.nextLights
		P.nextLights += Races.INTERVAL
		if P.raceVeh and P.mode ~= "race" and P.mode ~= "load" and bern(a.raceJoin) then
			if P.mode == "walk" then
				buy(P, P.target) -- (finish the walk to the pad first: a few seconds)
				P.target = nil
				P.mode = "lap"
			end
			if P.raceVeh then -- (a New Season just bought leaves no car to race)
				startRace(P, lights)
				checkTrophies(P)
				return
			end
		end
	end
	local mode = P.mode
	if mode == "lap" then
		earn(P, "laps", P.lapRate * DT)
		P.laps += DT / P.lapT
		if P.laps >= P.nextLapGoal then
			checkTrophies(P)
		end
		if a.explore > 0 and bern(DT * a.explore / (a.exploreMean * (1 - a.explore))) then
			P.mode, P.modeEnd = "explore", P.t + expo(a.exploreMean)
		elseif P.target == nil then
			local tg = chooseTarget(P)
			if tg then
				P.target = tg
				P.noticeAt = if P.chain then P.t else P.t + logn(a.notice, a.notice * 3 + 1)
			else
				P.chain = false
			end
		elseif P.t >= P.noticeAt then
			P.mode = "walk"
			P.modeEnd = P.t + (if P.chain then 0.4 else 1) * logn(a.walk, a.walk * 2 + 1)
		end
	elseif mode == "walk" then
		if P.t >= P.modeEnd then
			buy(P, P.target)
			P.target = nil
			P.mode = "lap"
			P.chain = true
		end
	elseif mode == "race" then
		if P.t >= P.modeEnd then
			payRace(P)
			P.mode = "lap"
		end
	elseif P.t >= P.modeEnd then -- load, explore
		P.mode = "lap"
	end
	-- COHORT: a kid with nothing new for a while may leave
	if P.cohort and a.dryQuit > 0 and P.active >= P.dryMark and (P.mode == "lap" or P.mode == "explore") then
		P.dryMark += 120
		if bern(a.dryQuit) then
			P.endSession = true
		end
	end
end

local function join(P: any, continued: boolean)
	local a: Arch = P.arch
	P.sessions += 1
	if not continued then
		-- offline AI pay, settled on join (AIDrivers.offline: boosts don't count offline)
		if P.lastLeave >= 0 and P.aiRateBase > 0 then
			local away = math.min(P.t - P.lastLeave, Economy.OFFLINE_CAP_SECONDS)
			if away >= 60 then
				earn(P, "offline", P.aiRateBase * away * Economy.OFFLINE_SHARE)
			end
		end
		P.joinedAt = P.t
		P.giftNext = 1
		P.cash = math.max(0, P.cash - 0.5 * (P.aiLap or 0)) -- the AI lap clock starts again
		P.mode = "load"
		local load = if P.sessions == 1 then 150 else 25 -- claim a paddock + tutorial / spawn
		P.modeEnd = P.t + load
		P.nextLights = P.t + uniform(0, Races.INTERVAL) -- a server's race clock, any phase
		-- (COHORT) the dry-spell clock starts once they are on the plot, not during the tutorial
		-- or carried over from the last session
		P.dryMark = P.active + load + 120
	else
		-- back from a left-running client: the races that opened while it idled are gone (without
		-- this, every missed race would start back to back with no lobby)
		while P.nextLights - Races.ENTRY_LEAD < P.t do
			P.nextLights += Races.INTERVAL
		end
	end
	local day = P.t // DAY
	if P.dailyDay < day and bern(a.dailyClaim) then
		P.dailyStreak = if P.dailyDay == day - 1 then P.dailyStreak + 1 else 1
		P.dailyDay = day
		local r = Rewards.Daily[((P.dailyStreak - 1) % #Rewards.Daily) + 1]
		earn(P, "daily", math.max(r.min, P.incRate * r.seconds))
		if r.boostMinutes then
			addBoost(P, r.boostMinutes)
		end
	end
	checkTrophies(P)
end

-- Online but idle (left running): AI pay at the full rate, boosts tick, nothing else.
local function idle(P: any, secs: number)
	if secs <= 0 then
		return
	end
	local boosted = math.min(P.boost, secs)
	earn(P, "idle", P.aiRate * boosted + P.aiRateBase * (secs - boosted))
	P.t += secs
	if boosted > 0 then
		P.boost -= boosted
		if P.boost <= 0 then
			P.boost = 0
			recompute(P)
		end
	end
end

local function playSession(P: any, minutes: number, continued: boolean, nextStart: number, lastOfDay: boolean): boolean
	local a: Arch = P.arch
	join(P, continued)
	local s0 = P.active
	local target = minutes * 60
	P.endSession = false
	while not P.done and not P.quit do
		if (P.active - s0 >= target or P.endSession) and (P.mode == "lap" or P.mode == "explore" or P.mode == "load") then
			break
		end
		tick(P)
	end
	if P.target and P.mode ~= "walk" then
		P.target = nil
	end
	P.mode = "lap"
	-- left running?
	local stay = 0
	if a.afterEvery or bern(a.leaveRunning) then
		stay = if P.auto then uniform(a.autoHours[1], a.autoHours[2]) * 3600 else IDLE_KICK
	elseif P.auto and lastOfDay then
		stay = uniform(a.autoHours[1], a.autoHours[2]) * 3600
	end
	local cont = false
	if stay > 0 and not P.done then
		if P.t + stay >= nextStart then
			stay = math.max(0, nextStart - P.t)
			cont = true
		end
		idle(P, stay)
	end
	P.lastLeave = P.t
	return cont
end

local function runPlayer(arch: Arch, cohort: boolean): any
	local P = newPlayer(arch, cohort)
	refreshAvail(P)
	recompute(P)
	checkTrophies(P)
	local maxDays = if cohort then COHORT_DAYS else HABIT_MAX_DAYS
	local continued = false
	for day = 0, maxDays - 1 do
		if P.quit or (P.done and not cohort) then
			break
		end
		local p = if day == 0 then 1 elseif cohort then arch.cohortDay(day) else arch.habitDay(day)
		if P.done then
			-- (finished: keep counting the days they would still play, for the retention line)
			P.played[day] = bern(p) or nil
		elseif bern(p) then
			P.played[day] = true
			local n = arch.sessions()
			local starts = {}
			for i = 1, n do
				starts[i] = day * DAY + (arch.startHour + (i - 1) * arch.spacing + uniform(-0.5, 0.5)) * 3600
			end
			for i = 1, n do
				if P.done or P.quit then
					break
				end
				local start = math.max(starts[i], P.t)
				if not continued then
					P.t = start
				end
				local minutes = logn(arch.sessionMed, arch.sessionP90)
				if cohort and P.sessions == 0 and bern(arch.firstBail) then
					minutes = uniform(1, 5)
				end
				local nextStart = if i < n then starts[i + 1] else (day + 1) * DAY + arch.startHour * 3600
				continued = playSession(P, minutes, continued, nextStart, i == n)
				if cohort then
					local noVehicle = arch.quitNoVehicle and P.sessions == 1 and not P.ms.vehicle
					local noDriver = arch.quitNoDriver and P.sessions == 2 and not P.ms.driver
					if noVehicle or noDriver then
						P.quit = true
					end
				end
			end
		else
			continued = false
		end
	end
	return P
end

-- One endless session of the greedy player (engine check against tools/sim.luau).
local function runPerfect(noTrophies: boolean, goal: string): any
	local P = newPlayer(PERFECT, false, noTrophies)
	refreshAvail(P)
	recompute(P)
	checkTrophies(P)
	join(P, false)
	P.modeEnd = 0
	while not P.ms[goal] do
		tick(P)
	end
	return P
end

-- ───────────── stats and printing ─────────────
local function pct(list: { number }, q: number): number
	if #list == 0 then
		return 0 / 0
	end
	table.sort(list)
	local i = math.clamp(math.floor(q * (#list - 1) + 0.5) + 1, 1, #list)
	return list[i]
end
local function hm(sec: number): string
	if sec ~= sec then
		return "   -  "
	end
	local m = math.floor(sec / 60 + 0.5)
	return ("%3d:%02d"):format(m // 60, m % 60)
end
local function days(d: number): string
	if d ~= d then
		return "  -"
	end
	return ("%3d"):format(d)
end

-- Sensitivity (luau tools/sim_players.luau -a sens [SEEDS]): HABIT runs with one input moved at a
-- time, p50 active h:mm and calendar day for Season 4 complete and Season 10 complete.
local SENS: { { any } } = {
	{ "base", function(_a: Arch) end },
	{ "sessions x0.5", function(a: Arch)
		a.sessionMed *= 0.5
		a.sessionP90 *= 0.5
	end },
	{ "sessions x1.5", function(a: Arch)
		a.sessionMed *= 1.5
		a.sessionP90 *= 1.5
	end },
	{ "days played x0.5", function(a: Arch)
		local f = a.habitDay
		a.habitDay = function(d: number): number
			return f(d) * 0.5
		end
	end },
	{ "days played x1.5", function(a: Arch)
		local f = a.habitDay
		a.habitDay = function(d: number): number
			return math.min(1, f(d) * 1.5)
		end
	end },
	{ "lap + race skill x0.8", function(a: Arch)
		a.eff *= 0.8
		a.raceSkill *= 0.8
	end },
	{ "lap + race skill x1.2", function(a: Arch)
		a.eff = math.min(0.95, a.eff * 1.2)
		a.raceSkill = math.min(0.95, a.raceSkill * 1.2)
	end },
	{ "race join x0.5", function(a: Arch)
		a.raceJoin *= 0.5
	end },
	{ "race join x1.5", function(a: Arch)
		a.raceJoin = math.min(1, a.raceJoin * 1.5)
	end },
	{ "never races", function(a: Arch)
		a.raceJoin = 0
	end },
	{ "never left running", function(a: Arch)
		a.leaveRunning, a.autoClicker, a.afterEvery = 0, 0, false
	end },
	{ "left running every session", function(a: Arch)
		a.leaveRunning, a.afterEvery = 1, true
	end },
	{ "+ auto-clicker (all)", function(a: Arch)
		a.leaveRunning, a.afterEvery, a.autoClicker = 1, true, 1
		if a.autoHours[2] <= 0 then
			a.autoHours = { 2, 4 }
		end
	end },
	{ "notice + walk x2", function(a: Arch)
		a.notice *= 2
		a.walk *= 2
	end },
	{ "pad guide (notice + walk x0.5)", function(a: Arch)
		a.notice *= GUIDE_FACTOR
		a.walk *= GUIDE_FACTOR
	end },
	{ "time off laps x2", function(a: Arch)
		a.explore = math.min(0.6, a.explore * 2)
	end },
}

local function runSens(seeds: number)
	print(("Sensitivity: HABIT mode, %d seeds per cell, p50 active h:mm / calendar day"):format(seeds))
	for _, base in ARCHES do
		print(("\n== %s =="):format(base.name))
		print(("  %-28s %15s %15s"):format("change", "S4 complete", "S10 complete"))
		for _, v in SENS do
			local a: Arch = table.clone(base)
			a.autoHours = table.clone(base.autoHours)
			v[2](a)
			local A4, D4, A10, D10 = {}, {}, {}, {}
			for seed = 1, seeds do
				math.randomseed(seed * 7919 + #a.key)
				local P = runPlayer(a, false)
				if P.ms.s4max then
					table.insert(A4, P.ms.s4max.active)
					table.insert(D4, P.ms.s4max.day)
				end
				if P.ms.s10max then
					table.insert(A10, P.ms.s10max.active)
					table.insert(D10, P.ms.s10max.day)
				end
			end
			print(("  %-28s %s / d%s   %s / d%s"):format(v[1], hm(pct(A4, 0.5)), days(pct(D4, 0.5)), hm(pct(A10, 0.5)), days(pct(D10, 0.5))))
		end
	end
end

local function greedyCore(trophyCount: number, final: number): (number, number)
	local state = Core.newState()
	state.trophies = trophyCount
	local s4 = 0
	for r = 0, final do
		while true do
			local nextItem = nil
			for _, it in Catalog.Items do
				if Core.available(state, it) and (nextItem == nil or it.price < nextItem.price) then
					nextItem = it
				end
			end
			if not nextItem then
				break
			end
			local rate = Core.incomeRate(state)
			local wait = math.max(0, nextItem.price - state.cash) / rate
			state.t += wait + Core.BUY_OVERHEAD
			state.cash = math.max(0, state.cash + wait * rate - nextItem.price)
			state.owned[nextItem.id] = true
		end
		if r == Catalog.MAX_GATED_REBIRTH then
			s4 = state.t
		end
		if r < final then
			local rate = Core.incomeRate(state)
			state.t += math.max(0, Progress.seasonFee(r) - state.cash) / rate
			state.cash, state.owned = 0, {}
			state.rebirths += 1
		end
	end
	return s4, state.t
end

if args[1] == "sens" then
	runSens(tonumber(args[2]) or 60)
	return
end

print("Paddock Tycoon: time to max for real players (tools/sim_players.luau)")
print(("%d seeds per archetype (habit), %d (cohort). Active = minutes in the game; day 1 = first day played."):format(SEEDS, COHORT_SEEDS))
print(if GUIDE
	then ("With the pad guide: notice + walk to a pad x%g (an assumption, see GUIDE_FACTOR).\n"):format(GUIDE_FACTOR)
	else "Without the pad guide (notice + walk as measured before it; `guide` as the third argument adds it).\n")

do
	print("GREEDY-PERFECT BASELINE (tools/sim.luau's player: cheapest first, 82% laps, nonstop, 4 s a buy, half the races)")
	local s4, s10 = greedyCore(0, FINAL_REBIRTH)
	print(("  tools/sim.luau (econ_core, race cash smoothed into a rate):  Season 4 complete %s (%.2f h), Season 10 complete %s (%.2f h)"):format(
		hm(s4), s4 / 3600, hm(s10), s10 / 3600))
	local t4, t10 = greedyCore(Rewards.bonusCount(Rewards.TrophyById), FINAL_REBIRTH)
	print(("  same, every trophy from the start (lower bound):             Season 4 complete %s (%.2f h), Season 10 complete %s (%.2f h)"):format(
		hm(t4), t4 / 3600, hm(t10), t10 / 3600))
	-- engine check: with no races the two models must agree
	local join = Core.RACE_JOIN
	Core.RACE_JOIN = 0
	local _, n4 = greedyCore(0, 0)
	Core.RACE_JOIN = join
	PERFECT.raceJoin = 0
	math.randomseed(1)
	local e4 = runPerfect(true, "s1").ms.s1.active
	PERFECT.raceJoin = Core.RACE_JOIN
	print(("  engine check, no races, Season 1: econ_core %s, this engine %s"):format(hm(n4), hm(e4)))
	local runs = math.max(10, SEEDS // 10)
	local S1, S4, S10 = {}, {}, {}
	for seed = 1, runs do
		math.randomseed(seed)
		local P = runPerfect(false, "s10max")
		table.insert(S1, P.ms.s1.active)
		table.insert(S4, P.ms.s4max.active)
		table.insert(S10, P.ms.s10max.active)
	end
	print(("  this engine, races paid when they happen, trophies as earned (%d seeds, p50 [p10-p90]):"):format(runs))
	print(("    Season 1 %s [%s-%s]   Season 4 complete %s [%s-%s]   Season 10 complete %s [%s-%s]\n"):format(
		hm(pct(S1, 0.5)), hm(pct(S1, 0.1)), hm(pct(S1, 0.9)), hm(pct(S4, 0.5)), hm(pct(S4, 0.1)), hm(pct(S4, 0.9)),
		hm(pct(S10, 0.5)), hm(pct(S10, 0.1)), hm(pct(S10, 0.9))))
end

-- Per-season longest gaps across runs: { [season key] = { lens, byLabel } }, Seasons 5-10 pooled.
type GapStats = { [number]: { lens: { number }, byLabel: { [string]: number } } }
local function addGaps(stats: GapStats, gaps: { [number]: Gap }): number
	local worst = 0
	for season, g in gaps do
		local key = if season <= 4 then season else 5
		local st = stats[key] or { lens = {}, byLabel = {} }
		stats[key] = st
		table.insert(st.lens, g.len)
		st.byLabel[g.label] = (st.byLabel[g.label] or 0) + 1
		worst = math.max(worst, g.len)
	end
	return worst
end
local function printGaps(title: string, stats: GapStats, worst: { number }, over3: { number })
	print(title)
	for key = 1, 5 do
		local st = stats[key]
		if st then
			local labels = {}
			for label, n in st.byLabel do
				table.insert(labels, { label, n })
			end
			table.sort(labels, function(x, y)
				return x[2] > y[2]
			end)
			local top = {}
			for i = 1, math.min(3, #labels) do
				table.insert(top, ("%s %d%%"):format(labels[i][1], math.floor(100 * labels[i][2] / #st.lens + 0.5)))
			end
			print(("    %-12s p50 %s  p90 %s   ends at: %s"):format(if key <= 4 then ("Season %d"):format(key) else "Seasons 5-10",
				hm(pct(st.lens, 0.5)), hm(pct(st.lens, 0.9)), table.concat(top, ", ")))
		end
	end
	print(("    longest anywhere p50 %s, p90 %s; Season 1 stretches over 3 min: p50 %d, p90 %d"):format(
		hm(pct(worst, 0.5)), hm(pct(worst, 0.9)), pct(over3, 0.5), pct(over3, 0.9)))
end

local REACH = { "vehicle", "kart", "driver", "gp1", "s1", "ns2", "s4max", "s10max" }
local blend: { [string]: number } = {}
local blendRet = { 0, 0, 0 }
for _, arch in ARCHES do
	-- HABIT
	local act: { [string]: { number } } = {}
	local day: { [string]: { number } } = {}
	for _, m in MILESTONES do
		act[m[1]], day[m[1]] = {}, {}
	end
	local buyStats: GapStats, quietStats: GapStats = {}, {}
	local buyWorst, quietWorst, buy3, quiet3 = {}, {}, {}, {}
	local unfinished = 0
	local mix: { [string]: number } = {}
	for seed = 1, SEEDS do
		math.randomseed(seed * 7919 + #arch.key)
		local P = runPlayer(arch, false)
		local total = 0
		for _, v in P.src do
			total += v
		end
		for k, v in P.src do
			mix[k] = (mix[k] or 0) + v / total / SEEDS
		end
		for _, m in MILESTONES do
			local r = P.ms[m[1]]
			if r then
				table.insert(act[m[1]], r.active)
				table.insert(day[m[1]], r.day)
			end
		end
		if not P.ms.s10max then
			unfinished += 1
		end
		table.insert(buyWorst, addGaps(buyStats, P.longest))
		table.insert(quietWorst, addGaps(quietStats, P.quiet))
		table.insert(buy3, P.gaps3)
		table.insert(quiet3, P.quiet3)
	end
	print(("== %s =="):format(arch.name))
	print(("  %d-min sessions (p90 %d), laps at %d%% of ideal, %d%% of time off the laps, %g s to notice + %g s to walk to a pad,"):format(
		arch.sessionMed, arch.sessionP90, math.floor(arch.eff * 100 + 0.5), math.floor(arch.explore * 100 + 0.5), arch.notice, arch.walk))
	print(("  joins %d%% of races, finishes ~P%d (%d%% DNF), group %d%%"):format(math.floor(arch.raceJoin * 100 + 0.5), arch.posMean,
		math.floor(arch.dnf * 100 + 0.5), math.floor(arch.group * 100 + 0.5)))
	print(("  %-34s %7s %7s %7s   %4s %4s %4s"):format("HABIT (keeps playing)  milestone", "active", "p10", "p90", "day", "p10", "p90"))
	for _, m in MILESTONES do
		local A, D = act[m[1]], day[m[1]]
		print(("  %-34s %7s %7s %7s   %4s %4s %4s"):format(m[2], hm(pct(A, 0.5)), hm(pct(A, 0.1)), hm(pct(A, 0.9)),
			days(pct(D, 0.5)), days(pct(D, 0.1)), days(pct(D, 0.9))))
	end
	if unfinished > 0 then
		print(("  (%d of %d runs had not finished Season 10 after %d days)"):format(unfinished, SEEDS, HABIT_MAX_DAYS))
	end
	local mixParts = {}
	for _, k in { "laps", "ai", "idle", "offline", "race", "daily", "gifts" } do
		table.insert(mixParts, ("%s %.0f%%"):format(k, 100 * (mix[k] or 0)))
	end
	print("  cash by source (whole run, mean share): " .. table.concat(mixParts, ", "))
	printGaps("  dead zones, no purchase (races included), longest per season in active h:mm:", buyStats, buyWorst, buy3)
	printGaps("  dead zones, nothing happening (no purchase, no race):", quietStats, quietWorst, quiet3)

	-- COHORT
	local reach: { [string]: number } = {}
	local life: { number } = {}
	local ret = { 0, 0, 0 }
	for seed = 1, COHORT_SEEDS do
		math.randomseed(seed * 104729 + 13 * #arch.key)
		local P = runPlayer(arch, true)
		for _, m in MILESTONES do
			if P.ms[m[1]] then
				reach[m[1]] = (reach[m[1]] or 0) + 1
			end
		end
		for i, d in { 1, 7, 30 } do
			if P.played[d] then
				ret[i] += 1
			end
		end
		table.insert(life, P.active)
	end
	local parts = {}
	for _, k in REACH do
		local share = (reach[k] or 0) / COHORT_SEEDS
		blend[k] = (blend[k] or 0) + arch.share * share
		table.insert(parts, ("%s %.1f%%"):format(k, 100 * share))
	end
	for i = 1, 3 do
		blendRet[i] += arch.share * ret[i] / COHORT_SEEDS
	end
	print(("  COHORT (churn, %d days): D1 %.0f%% D7 %.0f%% D30 %.0f%%; lifetime active play p50 %s, p90 %s"):format(COHORT_DAYS,
		100 * ret[1] / COHORT_SEEDS, 100 * ret[2] / COHORT_SEEDS, 100 * ret[3] / COHORT_SEEDS, hm(pct(life, 0.5)), hm(pct(life, 0.9))))
	print(("    ever reach: %s\n"):format(table.concat(parts, ", ")))
end

local parts = {}
for _, k in REACH do
	table.insert(parts, ("%s %.1f%%"):format(k, 100 * (blend[k] or 0)))
end
print("BLENDED NEW PLAYERS (55% casual, 30% regular, 10% grinder, 5% AFK)")
print(("  implied D1 %.1f%% D7 %.1f%% D30 %.1f%% (GameAnalytics 2025, games with 1M+ MAU: median 10.3 / 1.6 / 0.5, top 1%% 22.2 / 9.1 / 4.7)"):format(
	100 * blendRet[1], 100 * blendRet[2], 100 * blendRet[3]))
print("  ever reach: " .. table.concat(parts, ", "))
print("  (the archetype retention is far above the median game's, so read this line as a best case)")
