--!strict
-- Grand Prix races on the central circuit. Pure data + types (no Roblox instances), shared by the
-- server (RaceService), the client HUD and tools/sim.
--
-- Rhythm: a race every 15 minutes. GO TO RACE opens ENTRY_LEAD (one minute) before lights out:
-- players go to the hub (the race lobby on the infield plaza), pick one of their own ground cars
-- and are placed on the grid in it (every car in a random box), the five red lights go out and it
-- is lights to flag. The circuit is driven only in these races. Cash is paid by finishing position, measured in
-- seconds of each driver's own income so a race is worth the same effort at every stage.
local LapTimes = require("./LapTimes")
local Economy = require("./Economy")
local Vehicles = require("./Vehicles")

export type Event = {
	key: string,
	name: string,
	laps: number,
	weight: number, -- relative chance this event is picked for a slot
	prizeMult: number,
}

export type Standing = {
	id: string, -- "p<UserId>" for players, "ai<n>" for AI rivals
	userId: number?, -- nil for AI
	name: string,
	team: string, -- Teams id (players: their plot team; AI: a rival team)
	vehicle: string, -- Vehicles id
	pos: number, -- 1-based running position
	lap: number, -- laps completed
	distance: number, -- total studs covered since the start line (laps * length + progress)
	gap: number?, -- seconds behind the leader (nil for the leader)
	best: number?, -- best lap so far, seconds
	last: number?, -- last lap, seconds
	finished: boolean,
	time: number?, -- total race time when finished (penalties included)
	penalty: number, -- seconds added (jump start)
}

export type Standings = {
	raceId: number,
	event: string, -- Event key
	laps: number,
	state: string, -- RaceState attribute value
	startedAt: number?, -- server time of lights out
	leaderLap: number,
	fastest: { id: string, time: number }?, -- fastest lap of the race so far
	cars: { Standing }, -- sorted by pos
}

export type Award = {
	id: string,
	userId: number?,
	name: string,
	pos: number,
	cash: number, -- 0 for AI
	finished: boolean,
	dnf: boolean, -- retired (or disqualified)
	classified: boolean, -- took the flag, or still running with half the laps done (paid by position)
	time: number?,
	best: number?,
	fastestLap: boolean,
	newRecord: boolean, -- set a new all-time circuit lap record during the race
}

export type Result = {
	raceId: number,
	event: string,
	laps: number,
	awards: { Award }, -- sorted by pos
}

local Races = {}

Races.INTERVAL = 15 * 60 -- seconds between race starts
Races.FIRST_DELAY = 4 * 60 -- the first race after a server starts
Races.ENTRY_LEAD = 60 -- GO TO RACE opens this long before lights out (registration + grid + lights)
Races.GRID_SECONDS = 12 -- cars sit on the grid (engines can rev, no drive) before the lights
Races.LIGHT_INTERVAL = 1.0 -- seconds between each red light
-- entries close (the grid forms) this long before lights out: the grid, then the five lights (17 s).
-- GO TO RACE and the car picker count down to this, not to lights out.
Races.ENTRIES_CLOSE_LEAD = Races.GRID_SECONDS + 5 * Races.LIGHT_INTERVAL
-- registration window: what is left of the lead after the grid and the five lights (43 s)
Races.OPEN_SECONDS = Races.ENTRY_LEAD - Races.ENTRIES_CLOSE_LEAD
Races.LIGHTS_OUT_DELAY = { 0.6, 2.4 } -- random hold with all five lit
Races.FINISH_GRACE = 50 -- after the winner finishes, others have this long to cross the line
Races.MAX_DURATION = 9 * 60 -- hard cap from lights out
-- results shown, then the race lets everyone go (2026-11-23: was 14). A driver who took the flag, or was
-- still running when the race closed, is already at the leaderboards (RaceService sendToBoards,
-- 2026-12-03) and stays there; only a driver still in a race car, on foot at the circuit or a
-- classified driver elsewhere on foot away from their plot goes home to their paddock.
Races.RESULTS_SECONDS = 10
Races.JUMP_START_PENALTY = 5
Races.JUMP_START_DISTANCE = 2.5 -- studs moved before lights out = jump start
-- Fastest believable GP lap as a fraction of the car's ideal lap (LapTimes.GP). A racing line beats
-- the centreline profile a little, never by this much.
Races.LAP_FLOOR = 0.8

-- Server floor for one GP-circuit lap (races and the lap board): anything faster is an
-- exploit. The flying car can't race (the circuit is closed to it); lap-board entries it set
-- before then are held to the GP-1's floor, the car it is built on. Anything else without an
-- ideal lap keeps the top-speed floor.
function Races.minLap(vehicleId: string, vmax: number, length: number): number
	local ideal = LapTimes.GP[vehicleId]
	local v = Vehicles.ById[vehicleId]
	if ideal == nil and v and v.flying then
		ideal = LapTimes.GP.F1
	end
	if type(ideal) == "number" and ideal > 0 then
		return ideal * Races.LAP_FLOOR
	end
	return Economy.minLapTime(length, math.max(vmax, 1))
end

Races.MAX_GRID = 12
Races.AI_FILL_TO = 8 -- AI rivals fill the grid up to this many cars when players are few

-- AI rivals on a grid of `players` entrants (owner, 2026-12-05: the Grand Prix "should be only
-- against AIs if there are no other racers ... against real people if they join"): a lone entrant
-- races AI filling the grid to AI_FILL_TO; two or more entrants race each other with no AI at all.
function Races.aiFill(players: number): number
	if players >= 2 then
		return 0
	end
	return math.clamp(Races.AI_FILL_TO - players, 0, Races.MAX_GRID - players)
end

-- Grid boxes for a race of `players` entrants and `total` cars: the whole starting order is drawn
-- at random every race, in every event (owner, 2026-11-23: "the player always starts first";
-- 2026-12-03: "make the starting position in the races random"). Every entrant and every AI rival
-- draws a box anywhere from pole to the back: no order by car speed, entry order or skill. (Until
-- 2026-12-03 the AI filled the boxes left over from the front back, slowest car first.)
-- `pick(n)` returns a whole number in 1..n (RaceService passes its Random). Returns the entrants'
-- boxes (in entrant order) and the AI boxes (in AI order), together every box 1..total once.
function Races.gridSlots(players: number, total: number, pick: (n: number) -> number): ({ number }, { number })
	local free = table.create(total)
	for i = 1, total do
		table.insert(free, i)
	end
	-- a Fisher-Yates draw: each car in turn takes one of the boxes still free
	local mine = table.create(players)
	for _ = 1, math.min(players, total) do
		table.insert(mine, table.remove(free, pick(#free)) :: number)
	end
	local ai = table.create(#free)
	while #free > 0 do
		table.insert(ai, table.remove(free, pick(#free)) :: number)
	end
	return mine, ai
end

-- AI rivals are set around the entrants' own pace so a race stays close at every level. An
-- entrant's skill is the ideal lap / their best lap on the circuit (LapTimes.GP of the car the
-- best was set in), or AI_SKILL_DEFAULT before they have one. Each rival draws a pace over
-- AI_SKILL_SPREAD round the median entrant's skill, as a share of the ideal lap of the entrant's
-- car it was drawn round (rivals race cars one rung either side of the entrants'), and drives
-- that lap time in its own car (Races.aiSkill), so a rival a rung up is not out of reach and one a
-- rung down is no pushover. An AI rival's skill is the same ratio for its own laps: ideal lap /
-- its lap (SpeedProfile.build shapes the profile so the time goes in the corners and the braking,
-- as a driver's does, and the straights run near the car's top speed). A human on a keyboard
-- drives about 0.7-0.9 of the ideal lap.
-- 2026-12-03 (owner: "make the other npcs better drivers"): until then the field was 9% slower to
-- 2% faster than the median entrant in whatever car it drew, 0.8 for a newcomer, every profile
-- frame scaled (an AI on 0.8 drove the straights at 80% of its top speed), launching at its
-- skill's share of the car's acceleration after 0.18-0.45 s. tools/test_race_ai.luau compares the
-- two on the real circuit.
Races.AI_SKILL = { 0.62, 0.985 } -- hard band for any AI rival in its own car
Races.AI_SKILL_DEFAULT = 0.86 -- an entrant with no circuit best yet
-- AI pace relative to the median entrant's skill: the quickest rivals up to 2% quicker than the
-- median entrant's best (as the old field), the slowest 7% slower (was 9%). 2026-12-03 review: a
-- first cut topped out at their best, which left anyone with a circuit best a field no harder than
-- before; with this window every GP-1 and Hypercar row of tools/test_race_ai.luau is harder than
-- the old rules and a decent driver still wins now and then.
Races.AI_SKILL_SPREAD = { -0.07, 0.02 }
Races.AI_REACTION = { 0.12, 0.3 } -- seconds from lights out to an AI rival's first move
Races.AI_LAUNCH = 0.97 -- share of the car's acceleration an AI rival uses off the grid and out of its box

-- Whether race `raceId` still holds a player: entered in it (the player attribute RaceEntered) and
-- not yet past the flag (RaceFinished: RaceService sets it to the race's id once a finisher stands
-- at the leaderboards, owner 2026-12-03: "as soon as I finish race boot me back to the hub"). A
-- finisher is free of the race's locks (the menus, the shop, PADDOCK, getting a car out) while the
-- standings tower, the held finish moments and the results card still treat them as an entrant
-- (those read RaceEntered alone). Pass the entry itself as `raceId` for "any race".
function Races.held(raceId: any, entered: any, finished: any): boolean
	return raceId ~= nil and entered == raceId and finished ~= entered
end

-- An AI rival's skill in its own car `vehicle` for a pace `drawn` (a share of the ideal lap) in
-- the car `base` it was drawn round: the same lap time, rounded to 0.005 (the speed profiles are
-- cached by skill) and kept inside AI_SKILL.
function Races.aiSkill(drawn: number, vehicle: string, base: string): number
	local own, ref = LapTimes.GP[vehicle], LapTimes.GP[base]
	local s = drawn
	if type(own) == "number" and type(ref) == "number" and own > 0 and ref > 0 then
		s = drawn * own / ref
	end
	return math.clamp(math.floor(s / 0.005 + 0.5) * 0.005, Races.AI_SKILL[1], Races.AI_SKILL[2])
end

-- The car an AI rival drives when drawn round an entrant's car `base`, `step` rungs (-1, 0 or 1)
-- from it on the cash ladder `lad` (RaceService.ladder: ground cars in ladder order, no Robux
-- car). An entrant in a car off that ladder (a Robux car: the Apex Hypercar, the Heritage '76)
-- counts as the rung above its top, as on the top rung: a rival one rung down drives the fastest
-- cash car, the rest the entrant's own car. So no AI rival ever drives a Robux car its entrant is
-- not in (a Heritage '76 entrant is never lapped by an AI Hypercar), and a Hypercar entrant still
-- meets rivals who can reach its pace (Races.aiSkill keeps a rival inside AI_SKILL of its own car's
-- ideal lap, and a GP-1 Champion at its best is slower than a decent Hypercar driver; 2026-12-03
-- integration of the Hypercar and race lanes).
function Races.aiVehicle(lad: { Vehicles.Vehicle }, base: string, step: number): string
	local n = #lad
	for i, v in lad do
		if v.id == base then
			return lad[math.clamp(i + step, 1, n)].id
		end
	end
	if step >= 0 or n == 0 then
		return base
	end
	return lad[n].id
end

Races.Events = {
	{ key = "Sprint", name = "Sprint Race", laps = 2, weight = 4, prizeMult = 1.0 },
	{ key = "GrandPrix", name = "Grand Prix", laps = 3, weight = 5, prizeMult = 1.4 },
	{ key = "Feature", name = "Feature Race", laps = 4, weight = 2, prizeMult = 1.8 },
	{ key = "Shootout", name = "One-Lap Shootout", laps = 1, weight = 2, prizeMult = 0.8 },
} :: { Event }

Races.EventByKey = {} :: { [string]: Event }
for _, e in Races.Events do
	Races.EventByKey[e.key] = e
end

-- Prize by finishing position, in seconds of the driver's own income, with a cash floor.
-- Index = position; positions past the table use PRIZE_FINISHER. DNF = PRIZE_DNF.
Races.PRIZE_SECONDS = { 2400, 1600, 1200, 900, 720, 600 } -- a win = 40 min of income
Races.PRIZE_FLOOR = { 3000, 2000, 1500, 1100, 900, 750 }
Races.PRIZE_FINISHER = { seconds = 450, floor = 600 }
Races.PRIZE_DNF = { seconds = 120, floor = 250 } -- started and covered at least one lap
Races.FASTEST_LAP_BONUS = { seconds = 360, floor = 500 }
Races.RECORD_BONUS = { seconds = 900, floor = 1500 } -- new all-time circuit lap record

-- RaceState attribute values on workspace (with RaceAt = server time of the next start).
Races.States = {
	Idle = "Idle", -- waiting for the next registration window
	Open = "Open", -- registration open (JoinRace)
	Grid = "Grid", -- entrants on the grid
	Lights = "Lights", -- red lights sequence
	Racing = "Racing",
	Finishing = "Finishing", -- winner has finished, grace period
	Results = "Results",
}

-- Fictional AI rival drivers. RaceService draws names without repeats within a race.
Races.AI_NAMES = {
	"Teo Ashcombe",
	"Rhea Lindqvist",
	"Dario Venn",
	"Ines Moreau",
	"Kofi Asante-Reid",
	"Bruno Castellan",
	"Aled Penhallow",
	"Noor Haddad",
	"Oskar Brekke",
	"Tomas Ferreiro",
	"Leon Achterberg",
	"Cass Delaney",
	"Priya Raman",
	"Felix Okoro",
	"Zara Quinlan",
	"Matteo Lunardi",
	"Elsa Norberg",
	"Diego Arancibia",
	"Ren Okabe",
	"Sacha Morel",
} :: { string }

-- An entrant out of their car during a race has this long to get back in before they retire.
Races.REENTER_SECONDS = 10

-- Extra runtime field RaceService sets on every Standing in RaceUpdate payloads:
--   dnf: retired (left the server, or out of the car for REENTER_SECONDS). The HUD shows "OUT" / "RETIRED".
export type StandingFlags = { dnf: boolean }

return Races
