--!strict
-- Grand Prix races on the central circuit. Pure data + types (no Roblox instances), shared by the
-- server (RaceService), the client HUD and tools/sim.
--
-- Rhythm: a race every 15 minutes. Registration opens OPEN_SECONDS before the start; players who
-- joined are placed on the grid in their fastest ground car (slowest cars start at the front), the
-- five red lights go out and it is lights to flag. Cash is paid by finishing position, measured in
-- seconds of each driver's own income so a race is worth the same effort at every stage.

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
Races.OPEN_SECONDS = 75 -- registration window before the start
Races.GRID_SECONDS = 12 -- cars sit on the grid (engines can rev, no drive) before the lights
Races.LIGHT_INTERVAL = 1.0 -- seconds between each red light
Races.LIGHTS_OUT_DELAY = { 0.6, 2.4 } -- random hold with all five lit
Races.FINISH_GRACE = 50 -- after the winner finishes, others have this long to cross the line
Races.MAX_DURATION = 9 * 60 -- hard cap from lights out
Races.RESULTS_SECONDS = 14 -- results shown before cars are cleared
Races.JUMP_START_PENALTY = 5
Races.JUMP_START_DISTANCE = 2.5 -- studs moved before lights out = jump start

Races.MAX_GRID = 12
Races.AI_FILL_TO = 8 -- AI rivals fill the grid up to this many cars when players are few
Races.AI_SKILL = { 0.9, 0.985 } -- fraction of the ideal speed profile each AI rival drives at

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
Races.PRIZE_SECONDS = { 720, 480, 360, 270, 220, 180 }
Races.PRIZE_FLOOR = { 2500, 1700, 1200, 900, 700, 600 }
Races.PRIZE_FINISHER = { seconds = 150, floor = 500 }
Races.PRIZE_DNF = { seconds = 60, floor = 200 } -- started and covered at least one lap
Races.FASTEST_LAP_BONUS = { seconds = 120, floor = 400 }
Races.RECORD_BONUS = { seconds = 300, floor = 1000 } -- new all-time circuit lap record

-- Hot laps between races: timed and recorded, but they pay no cash (cash comes from racing).
Races.PRACTICE_PAYS = false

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

return Races
