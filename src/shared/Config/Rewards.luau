--!strict
-- Trophies, daily streak and playtime gifts. Cash values are seconds of the player's income.

-- noBonus: a trophy for show that adds no cash bonus (the season trophies from Season 5 on)
export type Trophy = { id: string, name: string, desc: string, stat: string, goal: number, tier: string, noBonus: boolean? }
export type Trim = { season: number, name: string, color: string }

local Rewards = {}

-- stat keys: laps, vehicleOrder (highest ladder order owned), trackTier, rebirths,
-- races (Grands Prix started), podiums, raceWins
Rewards.Trophies = {
	{ id = "lap1", name = "First Lap", desc = "Complete a lap.", stat = "laps", goal = 1, tier = "Bronze" },
	{ id = "lap50", name = "Regular", desc = "Complete 50 laps.", stat = "laps", goal = 50, tier = "Bronze" },
	{ id = "lap250", name = "Iron Man", desc = "Complete 250 laps.", stat = "laps", goal = 250, tier = "Silver" },
	{ id = "lap1000", name = "Endurance", desc = "Complete 1,000 laps.", stat = "laps", goal = 1000, tier = "Gold" },
	{ id = "bike", name = "On Two Wheels", desc = "Buy your first bicycle.", stat = "vehicleOrder", goal = 1, tier = "Bronze" },
	{ id = "engine", name = "Engine On", desc = "Buy your first kart.", stat = "vehicleOrder", goal = 3, tier = "Bronze" },
	{ id = "wings", name = "Wings & Slicks", desc = "Buy your first single-seater.", stat = "vehicleOrder", goal = 5, tier = "Silver" },
	-- (goal 9: the GP-1's ladder order since the Grand Prix Motorbike, order 8, came in before it)
	{ id = "gp1", name = "The Pinnacle", desc = "Buy the GP-1.", stat = "vehicleOrder", goal = 9, tier = "Gold" },
	{ id = "club", name = "Club Racing", desc = "Build the Club Circuit.", stat = "trackTier", goal = 2, tier = "Bronze" },
	{ id = "gp", name = "Championship Host", desc = "Build the Championship Circuit.", stat = "trackTier", goal = 4, tier = "Gold" },
	{ id = "season2", name = "Second Season", desc = "Start a New Season.", stat = "rebirths", goal = 1, tier = "Silver" },
	{ id = "season4", name = "Dynasty", desc = "Reach Season 4.", stat = "rebirths", goal = 3, tier = "Gold" },
	{ id = "race1", name = "Lights Out", desc = "Start a Grand Prix.", stat = "races", goal = 1, tier = "Bronze" },
	{ id = "podium1", name = "On the Podium", desc = "Finish a Grand Prix in the top three.", stat = "podiums", goal = 1, tier = "Silver" },
	{ id = "win1", name = "Race Winner", desc = "Win a Grand Prix.", stat = "raceWins", goal = 1, tier = "Gold" },
	{ id = "win10", name = "World Champion", desc = "Win 10 Grands Prix.", stat = "raceWins", goal = 10, tier = "Gold" },
} :: { Trophy }

-- Season trims (seasons 5 to 10 add no new content, so each New Season from 5 on brings one): a
-- colour for the Accent paint of every car you own (wing endplates, fins, pinstripes and the
-- helmet; VehicleService.tint and Garage.livery), picked in the REWARDS panel or left on the team
-- colours. Reaching the season unlocks it, equips it, and gives its season trophy (noBonus: the
-- season trophies add no cash, so the economy and tools/sim.luau stay as they were).
Rewards.FIRST_TRIM_SEASON = 5
Rewards.SeasonTrims = {
	{ season = 5, name = "Copper", color = "#C8743A" },
	{ season = 6, name = "Jade", color = "#2FBF8A" },
	{ season = 7, name = "Violet", color = "#8C5CF0" },
	{ season = 8, name = "Glacier", color = "#8FD8F2" },
	{ season = 9, name = "Platinum", color = "#DCE2EA" },
	{ season = 10, name = "Champion", color = "#F2C230" },
} :: { Trim }

Rewards.TrimBySeason = {} :: { [number]: Trim }
for _, trim in Rewards.SeasonTrims do
	Rewards.TrimBySeason[trim.season] = trim
	table.insert(Rewards.Trophies, {
		id = "season" .. trim.season,
		name = trim.name .. " Season",
		desc = ("Reach Season %d. Unlocks the %s trim."):format(trim.season, trim.name),
		stat = "rebirths",
		goal = trim.season - 1,
		tier = if trim.season >= 10 then "Gold" else "Silver",
		noBonus = true,
	})
end

-- The trim a save may paint with: its chosen season when that season is reached, else nil (the
-- team's own accent). `rebirths` is the save's rebirth count (season = rebirths + 1).
function Rewards.trimFor(chosen: any, rebirths: number): Trim?
	if type(chosen) ~= "number" or chosen ~= math.floor(chosen) then
		return nil
	end
	local trim = Rewards.TrimBySeason[chosen]
	if trim and chosen <= rebirths + 1 then
		return trim
	end
	return nil
end

Rewards.TrophyById = {} :: { [string]: Trophy }
for _, t in Rewards.Trophies do
	Rewards.TrophyById[t.id] = t
end

-- Trophies that add the cash bonus (Economy.TROPHY_BONUS each) among a save's earned ones.
function Rewards.bonusCount(trophies: { [string]: any }): number
	local n = 0
	for id in trophies do
		local t = Rewards.TrophyById[id]
		if not (t and t.noBonus) then
			n += 1
		end
	end
	return n
end

-- Daily streak (day index 1..7, then loops at 7). Seconds of income, minimum cash.
Rewards.Daily = {
	{ seconds = 60, min = 100 },
	{ seconds = 120, min = 200 },
	{ seconds = 180, min = 400 },
	{ seconds = 300, min = 700 },
	{ seconds = 420, min = 1000 },
	{ seconds = 600, min = 1500 },
	{ seconds = 900, min = 2500, boostMinutes = 15 },
}

-- Playtime gifts in minutes of the session, each worth seconds of income.
Rewards.Playtime = {
	{ minute = 2, seconds = 30 },
	{ minute = 5, seconds = 45 },
	{ minute = 10, seconds = 75 },
	{ minute = 15, seconds = 90 },
	{ minute = 20, seconds = 120 },
	{ minute = 30, seconds = 150 },
	{ minute = 45, seconds = 200, boostMinutes = 5 },
	{ minute = 60, seconds = 300, boostMinutes = 10 },
}

return Rewards
