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
assert(T and T.prepareAI and T.pitStep and T.usePath, "RaceService test hook missing")
local path = CircuitPath.get()
T.usePath(path)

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

C.finish()
