--!strict
-- Daily challenges (DESIGN.md "Daily challenges"): three a UTC day per player, drawn from the ones
-- the player can do at their stage, each paying seconds of their income once it is done and
-- claimed. Pure Luau: Services/ChallengeService rolls, tracks and pays them; UI/Rewards shows them
-- on the DAILY tab; tools/services/challenges.luau checks both offline.
--
-- A challenge counts up a stat from the moment it is rolled (Services/ChallengeService reads the
-- save after every change): plot laps, clean plot laps, cash earned (lifetime cash, not counting
-- the challenge rewards themselves), upgrades bought (items owned), Grands Prix finished, podiums
-- (a finish in the top three) and AI drivers hired.
local Catalog = require("./Catalog")
local Progress = require("./Progress")
local Format = require("../Util/Format")

local Challenges = {}

Challenges.PER_DAY = 3
Challenges.DAY = 86400

-- stat: the counter it reads (ChallengeService.readStats); seconds of income paid, at least min.
export type Def = { id: string, stat: string, seconds: number, min: number }
-- One rolled challenge as saved (data.challenges.list) and replicated.
export type Entry = { id: string, goal: number, progress: number, claimed: boolean }
-- What the roll looks at.
export type Context = {
	owned: { [string]: any },
	rebirths: number,
	cash: number,
	rate: number, -- $/s (PlayerData.incomeRate)
	raceFinishes: number,
	vehicles: number, -- vehicles owned (a Grand Prix needs one)
}

Challenges.Defs = {
	{ id = "laps", stat = "laps", seconds = 120, min = 240 },
	{ id = "cleanLaps", stat = "cleanLaps", seconds = 120, min = 240 },
	{ id = "earn", stat = "cash", seconds = 150, min = 300 },
	{ id = "buy", stat = "buys", seconds = 120, min = 240 },
	{ id = "raceFinish", stat = "raceFinishes", seconds = 180, min = 360 },
	{ id = "racePodium", stat = "racePodiums", seconds = 240, min = 480 },
	{ id = "hireDriver", stat = "aiDrivers", seconds = 150, min = 300 },
} :: { Def }

Challenges.ById = {} :: { [string]: Def }
for _, d in Challenges.Defs do
	Challenges.ById[d.id] = d
end

Challenges.LAPS = 10
Challenges.CLEAN_LAPS = 5
Challenges.BUYS = 3
Challenges.EARN_SECONDS = 900 -- the earn goal: 15 minutes of income...
Challenges.EARN_MIN = 1000 -- ...at least this much
Challenges.DRIVER_REACH = 3600 -- an AI driver whose price is within cash + an hour of income

-- Rounds up to two significant figures ($12,345 -> $13,000), so goals read cleanly.
function Challenges.roundGoal(n: number): number
	if n ~= n or n <= 0 or n == math.huge then
		return 0
	end
	local mag = 10 ^ math.max(0, math.floor(math.log10(n)) - 1)
	return math.ceil(n / mag) * mag
end

-- The cheapest AI driver that can be hired now, if its price is within reach.
local function nextDriver(ctx: Context): Catalog.Item?
	local best: Catalog.Item? = nil
	for _, it in Catalog.Items do
		if it.effects.aiDrivers and Progress.available(ctx.owned, ctx.rebirths, it.id) then
			if best == nil or it.price < best.price then
				best = it
			end
		end
	end
	if best and best.price <= ctx.cash + ctx.rate * Challenges.DRIVER_REACH then
		return best
	end
	return nil
end

-- Every challenge the player can do now, with its goal, in Defs order.
function Challenges.eligible(ctx: Context): { Entry }
	local out: { Entry } = {}
	local function add(id: string, goal: number)
		table.insert(out, { id = id, goal = goal, progress = 0, claimed = false })
	end
	add("laps", Challenges.LAPS)
	add("cleanLaps", Challenges.CLEAN_LAPS)
	add("earn", Challenges.roundGoal(math.max(Challenges.EARN_MIN, ctx.rate * Challenges.EARN_SECONDS)))
	local buyable = #Progress.nextItems(ctx.owned, ctx.rebirths)
	if buyable > 0 then
		add("buy", math.min(Challenges.BUYS, buyable))
	end
	if ctx.vehicles > 0 then
		add("raceFinish", 1)
		if ctx.raceFinishes > 0 then
			add("racePodium", 1) -- only once they have finished a race
		end
	end
	if nextDriver(ctx) then
		add("hireDriver", 1)
	end
	return out
end

-- Today's challenges: PER_DAY distinct ones drawn from eligible(ctx) by `seed` (a whole number;
-- ChallengeService passes the user id and the day, so a rejoin the same day rolls the same ones
-- if the save was lost). A small LCG keeps this pure and the same on every machine.
function Challenges.pick(ctx: Context, seed: number): { Entry }
	local pool = Challenges.eligible(ctx)
	local x = math.floor(math.abs(seed)) % 2147483647
	local out: { Entry } = {}
	while #out < Challenges.PER_DAY and #pool > 0 do
		x = (x * 1103515245 + 12345) % 2147483648
		local i = (x // 65536) % #pool + 1
		table.insert(out, table.remove(pool, i) :: Entry)
	end
	-- the order they show in: Defs order, so a day's list reads the same way each time
	local order: { [string]: number } = {}
	for i, d in Challenges.Defs do
		order[d.id] = i
	end
	table.sort(out, function(a, b)
		return order[a.id] < order[b.id]
	end)
	return out
end

-- A saved list is usable: up to PER_DAY known, distinct challenges with whole positive goals,
-- progress between 0 and the goal and a claimed flag. Anything else is rolled again.
function Challenges.valid(list: any): boolean
	if type(list) ~= "table" or #list < 1 or #list > Challenges.PER_DAY then
		return false
	end
	local seen: { [string]: boolean } = {}
	for i = 1, #list do
		local e = list[i]
		if type(e) ~= "table" or type(e.id) ~= "string" or not Challenges.ById[e.id] or seen[e.id] then
			return false
		end
		seen[e.id] = true
		local goal, progress = e.goal, e.progress
		if type(goal) ~= "number" or goal ~= math.floor(goal) or goal < 1 or goal == math.huge then
			return false
		end
		if type(progress) ~= "number" or progress ~= progress or progress < 0 or progress > goal then
			return false
		end
		if type(e.claimed) ~= "boolean" then
			return false
		end
	end
	return true
end

-- Cash a challenge pays at income `rate` ($/s): PlayerData.incomeSeconds(def.seconds, def.min).
function Challenges.reward(id: string, rate: number): number
	local d = Challenges.ById[id]
	if not d then
		return 0
	end
	return math.max(d.min, rate * d.seconds)
end

-- What the challenge asks, in words ("Drive 10 laps on your plot track").
function Challenges.text(id: string, goal: number): string
	if id == "laps" then
		return ("Drive %d laps on your plot track"):format(goal)
	elseif id == "cleanLaps" then
		return ("Drive %d clean laps on your plot track"):format(goal)
	elseif id == "earn" then
		return ("Earn %s"):format(Format.cash(goal))
	elseif id == "buy" then
		return if goal == 1 then "Buy an upgrade" else ("Buy %d upgrades"):format(goal)
	elseif id == "raceFinish" then
		return "Finish a Grand Prix"
	elseif id == "racePodium" then
		return "Finish a Grand Prix in the top three"
	elseif id == "hireDriver" then
		return "Hire an AI driver"
	end
	return "Daily challenge"
end

-- Progress in words ("4 / 10", "$5.2K / $13K").
function Challenges.progressText(id: string, progress: number, goal: number): string
	local p = math.min(math.floor(progress), goal)
	if id == "earn" then
		return ("%s / %s"):format(Format.cash(p), Format.cash(goal))
	end
	return ("%s / %s"):format(Format.commas(p), Format.commas(goal))
end

return Challenges
