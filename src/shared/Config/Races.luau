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
-- AI rivals are set around the entrants' own pace so a race stays close at every level. An
-- entrant's skill is the ideal lap / their best lap on the circuit (LapTimes.GP of the car the
-- best was set in), or AI_SKILL_DEFAULT before they have one. The field spreads over
-- AI_SKILL_SPREAD around the median entrant and stays inside AI_SKILL. Skill is the fraction of
-- the ideal speed profile an AI drives at (a human on a keyboard drives ~0.7-0.9 of it).
Races.AI_SKILL = { 0.62, 0.985 } -- hard band for any AI rival
Races.AI_SKILL_DEFAULT = 0.8 -- an entrant with no circuit best yet
Races.AI_SKILL_SPREAD = { -0.09, 0.02 } -- AI field relative to the median entrant's skill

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
--   dnf: retired (left the server, or out of the car for REENTER_SECONDS). The HUD shows "DNF".
export type StandingFlags = { dnf: boolean }

return Races
