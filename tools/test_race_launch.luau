--!nocheck
-- The AI rivals' standing start and pit exit in the REAL Services/RaceService (owner, 2026-12-03:
-- "make the other npcs better drivers"; 2026-12-03 review: tools/test_race_ai.luau re-implements
-- the start and tools/services/race_cycle.luau swaps prepareAI out, so nothing ran RaceService's
-- own prepareAI and pitStep). RaceService is loaded with svcload on the real circuit, the real
-- SpeedProfile, VehicleSpecs, Tyres and Config/Races (stand-ins for the services and Net) and a
-- seeded Random; a test hook reaches prepareAI and pitStep. tools/test_services.sh bundles and runs
-- it:
--   python3 tools/lib/clibundle.py . tools/test_race_launch.luau build/test_race_launch.luau
--   luau build/test_race_launch.luau -a "$(cat src/server/Services/RaceService.luau)"
-- Checks, in the Rental Kart, the GP-1 and the Hypercar at skill 0.85 (the old code fails them):
--   * prepareAI: 300 rivals' reactions all inside Races.AI_REACTION and spread across it (the old
--     0.18-0.45 s fails)
--   * prepareAI: the launch samples follow Races.AI_LAUNCH x the car's acceleration (the distance
--     after one second within 0.5% of that run; the old launch at the skill's share falls ~12% short)
--     and cover the first 100 studs within 0.25 s of the ideal launch (old: 0.26-0.33 s behind)
--   * pitStep: one second out of the pit box (past END LIMIT) covers the distance of Races.AI_LAUNCH
--     x the car's acceleration within 2% (pitStep used the skill's share until 2026-12-03)
-- Tyres and stops (owner, 2026-12-03: "theres not benefit to pitting right now make it more
-- necessary once you get like under 60% traction and make other AI drivers pit as well"), in the
-- Rental Kart, the Formula 2, the GP-1 and the Hypercar at skill 0.75, 0.85 and 0.95, with the real
-- prepareAI wear, pitStep and Config/Tyres (the old tuning fails the stop checks: a stop lost 5-9 s
-- in a Grand Prix and never paid in a kart):
--   * wear: 20-28 % a lap; a One-Lap Shootout ends above the BOX call; a Grand Prix reaches its
--     lap-2 pit entry under it (a lap still to go)
--   * the full cost of a stop (the lane from its entry to back on the profile, against the profile
--     over the same distance): 8-12 s in a kart, 12-17 s otherwise, never over PIT_LIMIT between
--     PIT LIMIT and END LIMIT
--   * a stop pays from the pit entry under 60 % (58, 55, 50 and 45 %) with the final lap still
--     ahead, and never with tyres that stay above 60 % to the flag (one lap or two to go)
--   * whole races on the real aiDistance (the profile clock on worn tyres, startPit and pitStep at
--     the 10 Hz race tick): in a Grand Prix and a Feature the stop Tyres.stopLap plans beats no stop;
--     in a Sprint a stop at the end of lap 1 loses; the car drives in, stops once and rejoins
--   * planStops (the real one, seeded): no AI stop in a Shootout or a Sprint; in a Grand Prix at
--     least half the field stops (all at the end of lap 1 or 2), in a Feature at least
--     three quarters (laps 1-3); never at the end of the final lap; team-mates on different laps
--   * syncTyres (BOX BOX, PitCall): under 60 % on lap 2 of 3 before its pit entry, or on lap 1
--     past it; not past lap 2's pit entry, not on the final lap, not at 61 %, never in a Shootout
-- Errors (exit status 1) on any failure.
--# selene: allow(undefined_variable)
local SvcLoad = REQ("tools/lib/svcload")
local Races = REQ("src/shared/Config/Races")
local Vehicles = REQ("src/shared/Config/Vehicles")
local SpeedProfile = REQ("src/shared/Track/SpeedProfile")
local VehicleSpecs = REQ("src/shared/Vehicle/VehicleSpecs")
local CircuitPath = REQ("src/shared/Track/CircuitPath")
local Tyres = REQ("src/shared/Config/Tyres")

local USAGE = 'luau build/test_race_launch.luau -a "$(cat src/server/Services/RaceService.luau)"'
local HOOK = [[RaceService.__t = {
	usePath = function(p)
		path = p
		frames = p.frames
		frameCount = #p.frames
		spacing = p.spacing
		lapLength = p.length
	end,
	prepareAI = prepareAI,
	pitStep = pitStep,
	aiDistance = aiDistance,
	planStops = planStops,
	syncTyres = syncTyres,
	window = function()
		pitWindow = PitLane.window()
		return pitWindow
	end,
}]]
local source = SvcLoad.source((...), "RaceService", USAGE, HOOK)
local C = SvcLoad.checker("race_launch")
local check = C.check

local sched = SvcLoad.sched()
local seed = 20261203
local function unit(): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end
local SeededRandom = {
	new = function()
		return {
			NextNumber = function(_, a, b)
				local lo, hi = a or 0, b or 1
				return lo + (hi - lo) * unit()
			end,
			NextInteger = function(_, a, b)
				return a + math.floor(unit() * (b - a + 1))
			end,
		}
	end,
}
local stubs = {
	["Shared.Config.Races"] = Races,
	["Shared.Config.Circuit"] = REQ("src/shared/Config/Circuit"),
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Config.Catalog"] = REQ("src/shared/Config/Catalog"),
	["Shared.Config.Teams"] = REQ("src/shared/Config/Teams"),
	["Shared.Config.Shop"] = REQ("src/shared/Config/Shop"),
	["Shared.Config.LapTimes"] = REQ("src/shared/Config/LapTimes"),
	["Shared.Config.Tyres"] = Tyres,
	["Shared.Vehicle.VehicleSpecs"] = VehicleSpecs,
	["Shared.Util.Format"] = REQ("src/shared/Util/Format"),
	["Shared.Track.TrackPath"] = REQ("src/shared/Track/TrackPath"),
	["Shared.Track.CircuitPath"] = CircuitPath,
	["Shared.Track.PitLane"] = REQ("src/shared/Track/PitLane"),
	["Shared.Track.SpeedProfile"] = SpeedProfile,
	["Shared.Net.Net"] = SvcLoad.fakeNet(),
	["Services.PlayerData"] = {},
	["Services.Plots"] = {},
	["Services.RewardService"] = {},
	["Services.VehicleService"] = {},
	["Services.Leaderboards"] = {},
	["Services.Lobby"] = {},
	["Services.PitService"] = {},
}
local RaceService = SvcLoad.load(source, "RaceService", {
	-- the circuit's Vector3 / CFrame (the bundle's shim) for anything RaceService builds
	globals = { Random = SeededRandom, Vector3 = Vector3, CFrame = CFrame },
	sched = sched,
	stubs = stubs,
	quiet = true,
})
local T = RaceService.__t
assert(T and T.prepareAI and T.pitStep and T.usePath and T.aiDistance and T.planStops and T.syncTyres, "RaceService test hook missing")
local path = CircuitPath.get()
T.usePath(path)
local W = T.window()

local SKILL = 0.85
local STEP = 0.01 -- prepareAI's launch substep (LAUNCH_SUBSTEP)
local SAMPLE = 0.05 -- its sample spacing (LAUNCH_STEP)

-- distance after `secs` from a standstill on `share` of the car's acceleration (no profile cap),
-- in steps of `h` seconds (prepareAI's launch substep, or pitStep's PIT_SUBSTEP)
local function run(vehicle: string, share: number, secs: number, h: number?): number
	local dt = h or STEP
	local v, d = 0, 0
	for _ = 1, math.floor(secs / dt + 0.5) do
		v += math.max(0, (VehicleSpecs.envelope(vehicle, v))) * share * dt
		d += v * dt
	end
	return d
end

-- seconds to the first 100 studs from a standstill: `share` of the acceleration until the
-- profile's speed, then the profile
local function first100(vehicle: string, profile: any, share: number): number
	local v, d, t = 0, 0, 0
	while d < 100 do
		local a = VehicleSpecs.envelope(vehicle, v)
		v = math.min(v + math.max(0, a) * share * STEP, math.max(v, SpeedProfile.speedAt(profile, d)))
		d += v * STEP
		t += STEP
	end
	return t
end

-- seconds to the first 100 studs on prepareAI's launch samples (then its profile)
local function launch100(car: any): number
	local s = car.launch
	for i = 2, #s do
		if s[i] >= 100 then
			local a, b = s[i - 1], s[i]
			return (i - 2 + (100 - a) / (b - a)) * SAMPLE
		end
	end
	return car.launchTime + SpeedProfile.timeAt(car.profile, car.d0 + 100) - car.joinTime
end

for _, vehicle in { "RentalKart", "F1", "Hypercar" } do
	-- 1. reactions
	local lo, hi = math.huge, -math.huge
	local inside = true
	local car
	for _ = 1, 300 do
		car = { vehicle = vehicle, skill = SKILL, d0 = 0, bicycle = false, traction = Tyres.FULL }
		T.prepareAI(car)
		lo, hi = math.min(lo, car.react), math.max(hi, car.react)
		inside = inside and car.react >= Races.AI_REACTION[1] and car.react <= Races.AI_REACTION[2]
	end
	local span = Races.AI_REACTION[2] - Races.AI_REACTION[1]
	check(inside, "%s: a reaction outside AI_REACTION (%.2f-%.2f s seen)", vehicle, lo, hi)
	check(lo < Races.AI_REACTION[1] + 0.1 * span and hi > Races.AI_REACTION[2] - 0.1 * span, "%s: reactions %.2f-%.2f s do not span AI_REACTION", vehicle, lo, hi)

	-- 2. the launch: AI_LAUNCH x the envelope, close to the ideal over the first 100 studs
	check(car.launchTime > 1, "%s: the launch joins the profile after %.2f s (the test reads it at 1 s)", vehicle, car.launchTime)
	local at1 = car.launch[math.floor(1 / SAMPLE + 0.5) + 1] or 0
	local want = run(vehicle, Races.AI_LAUNCH, 1)
	check(math.abs(at1 - want) <= want * 0.005, "%s: launch distance after 1 s %.2f studs, AI_LAUNCH x the envelope gives %.2f", vehicle, at1, want)
	local ideal = first100(vehicle, SpeedProfile.build(path, vehicle, 1), 1)
	local mine = launch100(car)
	check(mine - ideal < 0.25, "%s: prepareAI's launch takes %.2f s over the first 100 studs, the ideal %.2f", vehicle, mine, ideal)
	print(("  %-10s reaction %.2f-%.2f s, 1 s launch %.1f studs (AI_LAUNCH run %.1f), first 100 studs %.2f s (ideal %.2f)"):format(
		vehicle, lo, hi, at1, want, mine, ideal))

	-- 3. the pit exit: from a standstill in the box past END LIMIT, one second on the straight
	local profile = car.profile
	local best, bestI = 0, 1
	for i, v in profile.speeds do
		if v > best then
			best, bestI = v, i
		end
	end
	local D = (bestI - 1) * path.spacing - 200
	local pitCar = { vehicle = vehicle, skill = SKILL, profile = profile, traction = Tyres.FULL, bicycle = false, team = "Red", id = "AI1" }
	local pitRun = { phase = "Out", d = D, v = 0, at = 0, box = D, limitIn = D, limitOut = D, exit = D + 5000, bay = { box = 1 } }
	local d = T.pitStep(pitCar, pitRun, 0, 1, true)
	local out = d - D
	local pitWant = run(vehicle, Races.AI_LAUNCH, 1, 0.05)
	check(math.abs(out - pitWant) <= pitWant * 0.02, "%s: one second out of the pit box covers %.2f studs, AI_LAUNCH x the envelope gives %.2f", vehicle, out, pitWant)
	print(("  %-10s pit exit: 1 s out of the box %.1f studs (AI_LAUNCH run %.1f)"):format(vehicle, out, pitWant))
end

-- 4. tyres and stops
local PitLane = REQ("src/shared/Track/PitLane")
local L = path.length
local N = #path.frames
local entryShare = (L + W.entry) / L
local TICK = 0.1 -- the race tick

-- the full cost of a stop at the end of lap 1 from the lane entry: time until back on the profile,
-- less the profile's time over the same distance; also the top speed between the limit lines
local function stopCost(car: any): (number, number)
	local bay = PitLane.bay("Argent")
	local pc = { vehicle = car.vehicle, skill = car.skill, profile = car.profile, traction = Tyres.FULL, bicycle = false, team = "Argent", id = "AI1", pits = 0 }
	local d0 = L + W.entry
	local run = { phase = "Lane", d = d0, v = SpeedProfile.speedAt(car.profile, d0), at = 0, box = L + bay.lap, limitIn = L + W.limitIn, limitOut = L + W.limitOut, exit = L + W.exit, bay = bay }
	pc.run = run
	local t, d, rest, top = 0, d0, 0, 0
	while pc.run do
		local before = d
		d, rest = T.pitStep(pc, run, t, TICK, true)
		t += TICK
		if before >= L + W.limitIn and d <= L + W.limitOut then
			top = math.max(top, (d - before) / TICK)
		end
		assert(t < 300, "pit run never ended")
	end
	return (t - rest) - (SpeedProfile.timeAt(car.profile, d) - SpeedProfile.timeAt(car.profile, d0)), top
end

-- seconds from the pit entry at lap distance `from` with `traction` to the flag `laps` lines later
-- (the profile at Tyres.lapFactor, wearing as the race tick does), with a stop there of cost `stop`
-- or none
local function toFlag(car: any, traction: number, laps: number, stop: number?): number
	local prof = car.profile
	local tr = traction
	local total = 0
	if stop then
		total, tr = stop, Tyres.FULL
	end
	local first = math.floor((L + W.entry) / path.spacing) + 1
	local i, left = first, (N - first + 1) + laps * N
	while left > 0 do
		local a = SpeedProfile.timeAt(prof, (i - 1) * path.spacing)
		local b = SpeedProfile.timeAt(prof, i * path.spacing)
		total += (b - a) * Tyres.lapFactor(car.vehicle, Tyres.grip(tr, false, car.vehicle))
		tr = math.max(Tyres.FLOOR, tr - Tyres.wear(path.spacing, prof.speeds[i] or 0, path.frames[i].curvature or 0, false))
		i = i % N + 1
		left -= 1
	end
	return total
end

-- a whole race on the real aiDistance at the race tick: the finishing time, the stops made and
-- whether the stop was served (PitState "Service" seen)
local function race(car0: any, laps: number, pitLap: number?): (number, number, boolean)
	local car = table.clone(car0)
	car.traction, car.pits, car.team, car.id = Tyres.FULL, 0, "Argent", "AI1"
	car.t = { distance = car.d0, lastT = 0 }
	car.clock, car.run, car.pitLap = nil, nil, pitLap
	local r = { laps = laps, lightsOut = 0, quiet = true, state = "Racing" }
	local at, d, served = 0, car.d0, false
	while d < laps * L do
		at += TICK
		local d1 = T.aiDistance(r, car, at)
		if car.run and car.run.phase == "Service" then
			served = true
		end
		if d1 > d then
			local idx = (math.floor((d1 % L) / path.spacing) % N) + 1
			local speed = (d1 - d) / TICK
			car.traction = math.max(Tyres.FLOOR, car.traction - Tyres.wear(d1 - d, speed, path.frames[idx].curvature or 0, false))
		end
		car.t.distance = d1
		d = d1
		assert(at < laps * 400, "race never finished")
	end
	return at, car.pits, served
end

local FIELD = { "RentalKart", "F2", "F1", "Hypercar" }
local prepared: { [string]: { [number]: any } } = {}
for _, vehicle in FIELD do
	prepared[vehicle] = {}
	for _, skill in { 0.75, 0.85, 0.95 } do
		local car = { vehicle = vehicle, skill = skill, d0 = 0, bicycle = false, traction = Tyres.FULL }
		T.prepareAI(car)
		prepared[vehicle][skill] = car
		local w = car.wearPerLap
		check(w >= 20 and w <= 28, "%s at %.2f: wear %.1f %% a lap, want 20-28", vehicle, skill, w)
		check(Tyres.FULL - w > Tyres.BOX_CALL, "%s at %.2f: a Shootout ends at %.0f %%, under the BOX call", vehicle, skill, Tyres.FULL - w)
		local atEntry2 = Tyres.FULL - w * (1 + entryShare)
		check(atEntry2 < Tyres.BOX_CALL, "%s at %.2f: lap 2's pit entry at %.0f %%, not under the BOX call", vehicle, skill, atEntry2)
		local cost, top = stopCost(car)
		local kart = vehicle == "RentalKart"
		check(cost >= (if kart then 8 else 12) and cost <= (if kart then 12 else 17), "%s at %.2f: a stop costs %.1f s", vehicle, skill, cost)
		check(top <= Tyres.PIT_LIMIT + 0.5, "%s at %.2f: %.1f studs/s between the limit lines (PIT_LIMIT %.1f)", vehicle, skill, top, Tyres.PIT_LIMIT)
		local held = {}
		local lap = SpeedProfile.timeAt(car.profile, L)
		for _, tr in { 70, 60, 55, 50, 40 } do
			table.insert(held, ("%d%% +%.1f"):format(tr, lap * (Tyres.lapFactor(vehicle, Tyres.grip(tr, false, vehicle)) - 1)))
		end
		local gains = {}
		-- under the knee with the final lap still ahead: the stop pays
		for _, x in { 58, 55, 50, 45 } do
			local gain = toFlag(car, x, 1, nil) - toFlag(car, x, 1, cost)
			check(gain > 0.5, "%s at %.2f: a stop at the pit entry on %d %% with a lap to go gains %.1f s", vehicle, skill, x, gain)
			table.insert(gains, ("%d%% %+.1f"):format(x, gain))
		end
		-- tyres that stay above the knee to the flag: it never pays
		for _, laps in { 1, 2 } do
			local x = Tyres.BOX_CALL + 1 + w * (laps + 1 - entryShare)
			if x <= Tyres.FULL then
				local gain = toFlag(car, x, laps, nil) - toFlag(car, x, laps, cost)
				check(gain < 0, "%s at %.2f: a stop on %.0f %% with %d laps to go (above 60 %% to the flag) gains %.1f s", vehicle, skill, x, laps, gain)
				table.insert(gains, ("%.0f%%/%d %+.1f"):format(x, laps, gain))
			end
		end
		print(("  %-10s %.2f wear %.1f %%/lap, stop %.1f s (lane top %.1f), lap lost %s; stop gain %s"):format(
			vehicle, skill, w, cost, top, table.concat(held, ", "), table.concat(gains, ", ")))
	end
	-- whole races at 0.85
	local car = prepared[vehicle][0.85]
	local lines = {}
	for _, laps in { 2, 3, 4 } do
		local planned = Tyres.stopLap(car.wearPerLap, laps, entryShare)
		local none, pitsNone = race(car, laps, nil)
		check(pitsNone == 0, "%s: %d stops with none planned", vehicle, pitsNone)
		if laps == 2 then
			check(planned == nil, "%s: a Sprint plans a stop at lap %s", vehicle, tostring(planned))
			local forced, pits, served = race(car, laps, 1)
			check(pits == 1 and served, "%s: the Sprint stop at lap 1 was not served", vehicle)
			check(forced > none, "%s: a Sprint stop at lap 1 gains %.1f s", vehicle, none - forced)
			table.insert(lines, ("Sprint %.1f s, a stop %+.1f"):format(none, none - forced))
		else
			check(planned ~= nil and planned < laps, "%s: no stop planned in %d laps", vehicle, laps)
			local stopped, pits, served = race(car, laps, planned)
			check(pits == 1 and served, "%s: the %d-lap stop at lap %s was not served (%d stops)", vehicle, laps, tostring(planned), pits)
			check(stopped < none - 0.5, "%s: the %d-lap stop at lap %s gains %.1f s", vehicle, laps, tostring(planned), none - stopped)
			table.insert(lines, ("%d laps %.1f s, stop at lap %d %+.1f"):format(laps, none, planned :: number, none - stopped))
		end
	end
	print(("  %-10s 0.85 races: %s"):format(vehicle, table.concat(lines, "; ")))
end

-- planStops: a seeded field of 16 (two a team) at skills across the AI window
local function field(): { any }
	local cars = {}
	for k = 1, 16 do
		local vehicle = FIELD[(k - 1) % #FIELD + 1]
		local skill = 0.79 + 0.09 * ((k * 7) % 16) / 15
		local car = { vehicle = vehicle, skill = skill, d0 = 0, bicycle = false, traction = Tyres.FULL, team = "team" .. ((k - 1) % 8 + 1), id = "ai" .. k }
		T.prepareAI(car)
		table.insert(cars, car)
	end
	return cars
end
for _, ev in { { "Shootout", 1 }, { "Sprint", 2 }, { "Grand Prix", 3 }, { "Feature", 4 } } do
	local name, laps = ev[1], ev[2]
	local counts = {}
	local stops, total, sameLap = 0, 0, 0
	for _ = 1, 20 do
		local r = { laps = laps, cars = field() }
		T.planStops(r)
		local byTeam = {}
		for _, car in r.cars do
			total += 1
			local lap = car.pitLap
			if lap then
				stops += 1
				counts[lap] = (counts[lap] or 0) + 1
				check(lap >= 1 and lap < laps, "%s: a stop planned at the end of lap %d of %d", name, lap, laps)
				local key = car.team .. ":" .. lap
				if byTeam[key] then
					sameLap += 1
				end
				byTeam[key] = true
			end
		end
	end
	local share = stops / total
	if laps <= 2 then
		check(stops == 0, "%s: %d AI stops planned", name, stops)
	elseif laps == 3 then
		check(share >= 0.5, "%s: only %.0f %% of the AI field stops", name, share * 100)
	else
		check(share >= 0.75, "%s: only %.0f %% of the AI field stops", name, share * 100)
	end
	if laps >= 3 then
		check(sameLap == 0, "%s: %d team-mates planned on the same lap", name, sameLap)
	end
	local parts = {}
	for lap = 1, laps do
		if counts[lap] then
			table.insert(parts, ("lap %d: %d"):format(lap, counts[lap]))
		end
	end
	print(("  planStops %-10s %.0f %% of the field stops (%s)"):format(name, share * 100, if #parts > 0 then table.concat(parts, ", ") else "none"))
end

-- syncTyres: BOX BOX
local function called(laps: number, lap: number, into: number, traction: number, state: string?): boolean
	local attrs = {}
	local model = { SetAttribute = function(_, k, v)
		attrs[k] = v
	end }
	local car = { traction = traction, lap = lap, bicycle = false, vehicle = "F1", t = { distance = lap * L + into, nextLine = lap + 1 } }
	T.syncTyres({ laps = laps, state = state or "Racing" }, car, model)
	return attrs.PitCall == true
end
local before = L + W.entry - 50 -- studs into the lap, short of its pit entry
local after = L + W.entry + 50
check(called(3, 1, before, 55), "no BOX BOX on lap 2 of 3 at 55 %% before its pit entry")
check(called(3, 0, after, 55), "no BOX BOX on lap 1 of 3 at 55 %% past its pit entry (lap 2 can end in a stop)")
check(not called(3, 1, after, 55), "BOX BOX on lap 2 of 3 past its pit entry (only the final lap left)")
check(not called(3, 2, before, 45), "BOX BOX on the final lap")
check(not called(3, 1, before, 61), "BOX BOX at 61 %%")
check(not called(1, 0, before, 45), "BOX BOX in a Shootout")
check(not called(4, 1, before, 55, "Finishing"), "BOX BOX after the flag")
check(called(4, 2, before, 59), "no BOX BOX on lap 3 of 4 at 59 %% before its pit entry")

C.finish()
