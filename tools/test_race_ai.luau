--!strict
-- The Grand Prix AI rivals' pace on the real circuit (owner, 2026-12-03: "make the other npcs
-- better drivers"): the old rules (2026-11 to 2026-12-03) against the current ones, side by side,
-- and checks that the current ones hold. Bundled with the real shared modules (tools/test_services.sh
-- runs it):
--   python3 tools/lib/clibundle.py . tools/test_race_ai.luau build/test_race_ai.luau && luau build/test_race_ai.luau
--
-- A race here is RaceService's standing start and profile clock, without tyre wear and pit stops
-- (they slow every car alike): each car reacts, launches from its grid box with its share of the
-- car's acceleration until it meets its speed profile, then drives the profile until it has done
-- the race distance from the line. The AI field is drawn as buildGrid draws it: 7 rivals on cars
-- one rung either side of the player's, skills spread round the player's (ideal lap / their
-- circuit best). The player is modelled as a driver whose race laps are a little off their best,
-- on a profile shaped like a driver's (time lost in the corners), with a 0.25 s reaction and 95%
-- of the car's acceleration off the line.
--   old: every profile frame scaled by skill (80% of top speed down the straights at 0.8),
--        spread -0.09..+0.02 inside 0.62-0.985, 0.8 for a newcomer, reaction 0.18-0.45 s,
--        launch at skill x the car's acceleration, AI boxes slowest car first from the front
--   new: Config/Races (AI_SKILL, AI_SKILL_DEFAULT, AI_SKILL_SPREAD, AI_REACTION, AI_LAUNCH),
--        SpeedProfile.build's shaped profile, every box drawn at random (Races.gridSlots)
-- Checks (the old rules fail them):
--   * the shaped profile laps in the ideal lap / skill, runs near the car's top speed on the
--     straights (at skill 0.85, 90% or more of the ideal's fastest frame; the old rule 85%) and
--     takes the slowest corner at 60% or more of the ideal's
--   * a launch covers the first 100 studs within 0.25 s of the ideal launch
--   * better rivals for everyone (2026-12-03 review: the first cut capped the field at the median
--     entrant's best and left anyone with a circuit best a field no harder than before): in the
--     GP-1 and the Hypercar a decent player (best 0.90, racing at 0.88), the same on a good day
--     (racing at 0.90) and a fast player (best 0.95, racing at 0.94) each win no more often and
--     finish no better on average than against the old field. The Rental Kart is left out of
--     this one: the old field there put rivals in the Racing Kart (an ideal lap 17% quicker) out
--     of reach whatever the player did (old: 3.8-4.2th on average from 0.88 to 0.94, 2% wins),
--     the very thing Races.aiSkill fixed; the kart is held to the "still a race" checks below
--   * still a race: a decent player wins 1% or more, finishes 3rd to 4.5th on average and an AI
--     rival beats them in 80% of races or more; on a good day they win 8% or more and make the
--     podium 70% of the time; a fast player wins 3% or more, averages 3.6th or better and is never
--     lapped; a newcomer (no circuit best, racing at 0.84) is beaten in 80% of races or more and
--     averages 4.5th or better
-- A run prints the numbers (`-a <default> <spread low> <spread high> <races>` tries other values).
-- Errors (exit status 1) on any failure.
--# selene: allow(undefined_variable)
local SpeedProfile = REQ("src/shared/Track/SpeedProfile")
local CircuitPath = REQ("src/shared/Track/CircuitPath")
local TrackPath = REQ("src/shared/Track/TrackPath")
local Vehicles = REQ("src/shared/Config/Vehicles")
local VehicleSpecs = REQ("src/shared/Vehicle/VehicleSpecs")
local LapTimes = REQ("src/shared/Config/LapTimes")
local Races = REQ("src/shared/Config/Races")

local failures = 0
local function check(ok: boolean, msg: string, ...: any)
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

-- deterministic draws (LCG), so the run is the same every time
local seed = 1203
local function unit(): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end
local function between(a: number, b: number): number
	return a + (b - a) * unit()
end
local function pickInt(n: number): number
	return math.floor(unit() * n) + 1
end

local path = CircuitPath.get()
local frames = path.frames
local frameCount = #frames
local spacing = path.spacing
local L = path.length

local function lineDistance(pos: Vector3): number
	local idx = TrackPath.nearest(path, pos, nil)
	local f = frames[idx]
	local frame = if idx > frameCount / 2 then idx - 1 - frameCount else idx - 1
	return frame * spacing + math.clamp((pos - f.position):Dot(f.forward), -spacing, spacing)
end
local slotD: { number } = {}
for i = 1, Races.MAX_GRID do
	slotD[i] = lineDistance(CircuitPath.gridSlot(i).Position)
end

type Profile = SpeedProfile.Profile

-- the old rule: every frame of the ideal scaled by skill
local oldCache: { [string]: Profile } = {}
local function oldProfile(vehicle: string, skill: number): Profile
	local key = ("%s|%.4f"):format(vehicle, skill)
	local hit = oldCache[key]
	if hit then
		return hit
	end
	local ideal = SpeedProfile.build(path, vehicle, 1)
	local n = #ideal.speeds
	local speeds = table.create(n, 0)
	for i = 1, n do
		speeds[i] = math.max(SpeedProfile.MIN_SPEED, ideal.speeds[i] * skill)
	end
	local times = table.create(n, 0)
	local t = 0
	for i = 1, n do
		times[i] = t
		t += spacing / math.max(SpeedProfile.MIN_SPEED, (speeds[i] + speeds[(i % n) + 1]) / 2)
	end
	local p: Profile = { speeds = speeds, times = times, lapTime = t, length = ideal.length }
	oldCache[key] = p
	return p
end

-- the car's full-throttle acceleration by speed, sampled every 0.25 studs/s (VehicleSpecs.envelope
-- is too slow to call at every 0.01 s step of thousands of launches)
local accelTables: { [string]: { number } } = {}
local function accelAt(vehicle: string, v: number): number
	local t = accelTables[vehicle]
	if not t then
		t = {}
		local top = Vehicles.ById[vehicle].vmax * 1.3
		for k = 0, math.ceil(top / 0.25) + 1 do
			t[k + 1] = (VehicleSpecs.envelope(vehicle, k * 0.25))
		end
		accelTables[vehicle] = t
	end
	local f = math.max(0, v) / 0.25
	local i = math.floor(f)
	if i >= #t - 1 then
		return t[#t]
	end
	return t[i + 1] + (t[i + 2] - t[i + 1]) * (f - i)
end

-- RaceService.prepareAI's standing start: (launch seconds, distance, profile time where it joins)
local function launch(vehicle: string, profile: Profile, d0: number, accel: number): (number, number, number)
	local v, d, el = 0, 0, 0
	while el < 25 do
		for _ = 1, 5 do
			local a = accelAt(vehicle, v)
			v += math.max(0, a) * accel * 0.01
			d += v * 0.01
		end
		el += 0.05
		if v >= SpeedProfile.speedAt(profile, d0 + d) then
			break
		end
	end
	return el, d, SpeedProfile.timeAt(profile, d0 + d)
end

-- seconds from lights out to the flag: `laps` laps from the line, the run-up from the box in lap 1
-- (the launch from a box is the same every time for a profile and a launch share: cached)
local launches: { [Profile]: { [string]: number } } = {}
local function raceTime(vehicle: string, profile: Profile, box: number, react: number, accel: number, laps: number): number
	local per = launches[profile]
	if not per then
		per = {}
		launches[profile] = per
	end
	local key = ("%d|%.4f"):format(box, accel)
	local before = per[key]
	if not before then
		local el, _, join = launch(vehicle, profile, slotD[box], accel)
		before = el - join
		per[key] = before
	end
	return react + before + SpeedProfile.timeAt(profile, laps * L)
end

-- seconds to cover the first 100 studs from a standstill (launch, then the profile)
local function first100(vehicle: string, profile: Profile, accel: number): number
	local v, d, t = 0, 0, 0
	while d < 100 do
		local a = accelAt(vehicle, v)
		v = math.min(v + math.max(0, a) * accel * 0.01, math.max(v, SpeedProfile.speedAt(profile, slotD[1] + d)))
		d += v * 0.01
		t += 0.01
	end
	return t
end

-- ground cars in ladder order: the old ladder had every ground car, Robux cars included; the new
-- one is RaceService.ladder's cash ladder (no Robux car), and the rival's car is Races.aiVehicle's
-- (an entrant in a Robux car counts as one rung above the top)
type Ladder = { cars: { Vehicles.Vehicle }, rungOf: { [string]: number } }
local function ladder(cashOnly: boolean): Ladder
	local cars = {}
	for _, v in Vehicles.List do
		if not v.flying and not (cashOnly and v.pass) then
			table.insert(cars, v)
		end
	end
	table.sort(cars, function(a, b)
		return a.order < b.order
	end)
	local rungOf: { [string]: number } = {}
	for i, v in cars do
		rungOf[v.id] = i
	end
	return { cars = cars, rungOf = rungOf }
end

type Rules = {
	name: string,
	band: { number },
	default: number,
	spread: { number },
	react: { number },
	launch: (skill: number) -> number,
	profile: (vehicle: string, skill: number) -> Profile,
	randomAI: boolean,
	ladder: Ladder,
	skill: (drawn: number, vehicle: string, base: string) -> number,
}
local OLD: Rules = {
	name = "old",
	band = { 0.62, 0.985 },
	default = 0.8,
	spread = { -0.09, 0.02 },
	react = { 0.18, 0.45 },
	launch = function(skill: number): number
		return skill
	end,
	profile = oldProfile,
	randomAI = false,
	ladder = ladder(false),
	skill = function(drawn: number, _vehicle: string, _base: string): number
		return math.floor(drawn / 0.005 + 0.5) * 0.005
	end,
}
local args = { ... }
local NEW: Rules = {
	name = "new",
	band = Races.AI_SKILL,
	default = tonumber(args[1]) or Races.AI_SKILL_DEFAULT,
	spread = if args[2] then { tonumber(args[2]) :: number, tonumber(args[3]) :: number } else Races.AI_SKILL_SPREAD,
	react = Races.AI_REACTION,
	launch = function(_skill: number): number
		return Races.AI_LAUNCH
	end,
	profile = function(vehicle: string, skill: number): Profile
		return SpeedProfile.build(path, vehicle, skill)
	end,
	randomAI = true,
	ladder = ladder(true),
	skill = Races.aiSkill,
}

type Outcome = { pos: number, aiBeat: boolean, lapped: boolean }

-- One race: the player (racing at `pace`, circuit best `best` or none) in `vehicle` against 7 AI.
local function race(rules: Rules, vehicle: string, pace: number, best: number?, laps: number): Outcome
	local total = 8
	local mid = if best then math.clamp(best, rules.band[1], rules.band[2]) else rules.default
	local lo = math.clamp(mid + rules.spread[1], rules.band[1], rules.band[2])
	local hi = math.clamp(mid + rules.spread[2], lo, rules.band[2])
	type AI = { vehicle: string, vmax: number, skill: number, tie: number }
	local ais: { AI } = {}
	for _ = 1, total - 1 do
		local lad = rules.ladder
		local v
		if rules.randomAI then
			v = Vehicles.ById[Races.aiVehicle(lad.cars, vehicle, pickInt(3) - 2)]
		else
			v = lad.cars[math.clamp(lad.rungOf[vehicle] + pickInt(3) - 2, 1, #lad.cars)]
		end
		table.insert(ais, { vehicle = v.id, vmax = v.vmax, skill = rules.skill(between(lo, hi), v.id, vehicle), tie = unit() })
	end
	local mine, aiBoxes
	if rules.randomAI then
		mine, aiBoxes = Races.gridSlots(1, total, pickInt)
	else
		-- the player drew a box, the AI took the rest from the front back, slowest car first
		local free = {}
		for i = 1, total do
			table.insert(free, i)
		end
		mine = { table.remove(free, pickInt(#free)) :: number }
		aiBoxes = free
		table.sort(ais, function(a, b)
			if a.vmax ~= b.vmax then
				return a.vmax < b.vmax
			end
			return a.tie < b.tie
		end)
	end
	local myProfile = SpeedProfile.build(path, vehicle, pace)
	local myTime = raceTime(vehicle, myProfile, mine[1], 0.25, 0.95, laps)
	local myLap = myProfile.lapTime
	local pos, aiBeat, lapped = 1, false, false
	for k, a in ais do
		local p = rules.profile(a.vehicle, a.skill)
		local t = raceTime(a.vehicle, p, aiBoxes[k], between(rules.react[1], rules.react[2]), rules.launch(a.skill), laps)
		if t < myTime then
			pos += 1
			aiBeat = true
			-- lapped: the winner is a whole lap of the player's ahead when the player is a lap short
			if myTime - t > myLap then
				lapped = true
			end
		end
	end
	return { pos = pos, aiBeat = aiBeat, lapped = lapped }
end

type Summary = { win: number, podium: number, meanPos: number, beaten: number, lapped: number }
local function summary(rules: Rules, vehicle: string, pace: number, best: number?, laps: number, n: number): Summary
	local s = { win = 0, podium = 0, meanPos = 0, beaten = 0, lapped = 0 }
	for _ = 1, n do
		local o = race(rules, vehicle, pace, best, laps)
		if o.pos == 1 then
			s.win += 1
		end
		if o.pos <= 3 then
			s.podium += 1
		end
		s.meanPos += o.pos
		if o.aiBeat then
			s.beaten += 1
		end
		if o.lapped then
			s.lapped += 1
		end
	end
	return { win = s.win / n, podium = s.podium / n, meanPos = s.meanPos / n, beaten = s.beaten / n, lapped = s.lapped / n }
end

-- 1. the shaped profile: lap time, straights, corners
print("AI profile at each skill on the circuit (ideal lap / its lap):")
print("  car         skill   lap old -> new   fastest frame (share of the ideal's) old -> new   slowest frame old -> new")
for _, vehicle in { "RentalKart", "F4", "F1", "Hypercar" } do
	local ideal = SpeedProfile.build(path, vehicle, 1)
	local top, bottom = 0, math.huge
	for _, v in ideal.speeds do
		top = math.max(top, v)
		bottom = math.min(bottom, v)
	end
	for _, skill in { 0.75, 0.85, 0.95 } do
		local new = SpeedProfile.build(path, vehicle, skill)
		local old = oldProfile(vehicle, skill)
		local nTop, nBottom, oTop, oBottom = 0, math.huge, 0, math.huge
		for i, v in new.speeds do
			nTop = math.max(nTop, v)
			nBottom = math.min(nBottom, v)
			oTop = math.max(oTop, old.speeds[i])
			oBottom = math.min(oBottom, old.speeds[i])
		end
		local want = ideal.lapTime / skill
		check(math.abs(new.lapTime - want) < want * 0.002, "%s at %.2f: laps in %.2f s, wanted %.2f (ideal / skill)", vehicle, skill, new.lapTime, want)
		if skill == 0.85 then
			check(nTop >= 0.9 * top, "%s at 0.85: fastest frame %.0f%% of the ideal's top speed, wanted 90%% or more", vehicle, 100 * nTop / top)
			check(nBottom >= 0.6 * bottom, "%s at 0.85: slowest frame %.0f%% of the ideal's, wanted 60%% or more", vehicle, 100 * nBottom / bottom)
		end
		print(("  %-10s  %.2f   %6.2f -> %6.2f s   %3.0f%% -> %3.0f%%   %3.0f%% -> %3.0f%%"):format(
			vehicle, skill, old.lapTime, new.lapTime, 100 * oTop / top, 100 * nTop / top, 100 * oBottom / bottom, 100 * nBottom / bottom))
	end
	check(math.abs(ideal.lapTime - (LapTimes.GP[vehicle] or ideal.lapTime)) < 0.01, "%s: the ideal profile no longer matches LapTimes.GP", vehicle)
end

-- 2. launches: the first 100 studs from a standstill at a mid-field skill (0.85)
print("first 100 studs from the grid at skill 0.85 (reaction excluded): ideal, old, new")
for _, vehicle in { "RentalKart", "F1" } do
	local ideal = first100(vehicle, SpeedProfile.build(path, vehicle, 1), 1)
	local old = first100(vehicle, oldProfile(vehicle, 0.85), OLD.launch(0.85))
	local new = first100(vehicle, SpeedProfile.build(path, vehicle, 0.85), NEW.launch(0.85))
	check(new - ideal < 0.25, "%s: the AI launch takes %.2f s over the first 100 studs, the ideal %.2f", vehicle, new, ideal)
	print(("  %-10s %.2f s   %.2f s   %.2f s   (mean reaction old %.2f s, new %.2f s)"):format(
		vehicle, ideal, old, new, (OLD.react[1] + OLD.react[2]) / 2, (NEW.react[1] + NEW.react[2]) / 2))
end

-- 3. races: a three-lap Grand Prix, 400 each (-a ... <races> for more), in the Rental Kart, the
-- GP-1 and the Hypercar
local N = tonumber(args[4]) or 400
local GP = Races.EventByKey.GrandPrix.laps
print(("Grand Prix (%d laps), %d races each, 8 cars: the player's win / podium share, mean place, races an AI beat them, races they were lapped"):format(GP, N))
local players = {
	{ name = "newcomer (no best, races at 0.84)", pace = 0.84, best = nil },
	{ name = "decent (best 0.90, races at 0.88)", pace = 0.88, best = 0.90 },
	{ name = "decent on a good day (races at 0.90)", pace = 0.90, best = 0.90 },
	{ name = "fast (best 0.95, races at 0.94)", pace = 0.94, best = 0.95 },
}
local results: { [string]: { [string]: Summary } } = {}
for _, vehicle in { "RentalKart", "F1", "Hypercar" } do
	for _, pl in players do
		for _, rules in { OLD, NEW } do
			local s = summary(rules, vehicle, pl.pace, pl.best, GP, N)
			results[vehicle .. pl.name .. rules.name] = { s = s }
			print(("  %-10s %-36s %s: win %3.0f%%  podium %3.0f%%  mean place %.2f  beaten %3.0f%%  lapped %.0f%%"):format(
				vehicle, pl.name, rules.name, 100 * s.win, 100 * s.podium, s.meanPos, 100 * s.beaten, 100 * s.lapped))
			if rules == NEW then
				local o = results[vehicle .. pl.name .. OLD.name].s
				if pl.best ~= nil and vehicle ~= "RentalKart" then
					check(s.meanPos >= o.meanPos, "%s, %s: mean place %.2f, the old field %.2f (easier than before)", vehicle, pl.name, s.meanPos, o.meanPos)
					check(s.win <= o.win, "%s, %s: wins %.0f%%, the old field %.0f%% (easier than before)", vehicle, pl.name, 100 * s.win, 100 * o.win)
				end
				if pl.best == 0.90 and pl.pace < 0.90 then
					check(s.win >= 0.01, "%s, decent player: wins %.1f%%, wanted 1%% or more", vehicle, 100 * s.win)
					check(s.meanPos >= 3 and s.meanPos <= 4.5, "%s, decent player: mean place %.2f, wanted 3-4.5", vehicle, s.meanPos)
					check(s.beaten >= 0.8, "%s, decent player: an AI rival beats them in only %.0f%% of races", vehicle, 100 * s.beaten)
				elseif pl.best == 0.90 then
					check(s.win >= 0.08 and s.podium >= 0.7, "%s, decent player on a good day: wins %.0f%%, podium %.0f%%", vehicle, 100 * s.win, 100 * s.podium)
				elseif pl.best == nil then
					check(s.meanPos <= 4.5, "%s, newcomer: mean place %.2f", vehicle, s.meanPos)
					check(s.beaten >= 0.8, "%s, newcomer: an AI rival beats them in only %.0f%% of races", vehicle, 100 * s.beaten)
				else
					check(s.win >= 0.03 and s.meanPos <= 3.6 and s.lapped == 0, "%s, fast player: wins %.0f%%, mean place %.2f, lapped %.0f%%", vehicle, 100 * s.win, s.meanPos, 100 * s.lapped)
				end
			end
		end
	end
end
local _ = results

if failures > 0 then
	error(("%d race AI check(s) failed"):format(failures))
end
print("all race AI tests passed")
