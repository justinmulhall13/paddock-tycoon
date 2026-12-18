--!strict
-- Daily challenges (DESIGN.md "Daily challenges"; the pool, goals and words in Config/Challenges).
-- Three a UTC day per player, rolled from the ones they can do at their stage when the saved day is
-- not today (on join, then checked every second, so the day turns over while they play just as the
-- daily streak's does). Progress is server-side only: every PlayerData change to cash, stats, race,
-- owned or derived re-reads the save's counters and adds what each one rose by since the last read
-- (a counter that fell, as owned does at a New Season, just rebases). The list is saved in
-- data.challenges and replicated as "challenges", at most once a second while it moves.
-- ClaimChallenge(index) pays a finished one seconds of current income (PlayerData.incomeSeconds,
-- as the daily reward and the playtime gifts do), once, rate-limited like RewardService's claims.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Challenges = require(Shared.Config.Challenges)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)

local ChallengeService = {}

local CLAIM_COOLDOWN = 0.5 -- seconds between ClaimChallenge requests per player
local TICK = 1 -- seconds between day checks and progress patches
local TRACKED: { [string]: boolean } = { cash = true, stats = true, race = true, owned = true, derived = true }

type Counters = { [string]: number }
local seen: { [Player]: Counters } = {} -- the counters at the last read
local dirty: { [Player]: boolean } = {} -- progress moved since the last patch
local lastClaim: { [Player]: number } = {}

local function today(): number
	return os.time() // Challenges.DAY
end

local function count(t: { [any]: any }): number
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

-- The save's counters, by Def.stat.
function ChallengeService.readStats(s: PlayerData.Session): Counters
	local d = s.data
	return {
		laps = d.stats.laps,
		cleanLaps = d.stats.cleanLaps,
		cash = d.lifetimeCash,
		buys = count(d.owned),
		raceFinishes = d.race.finishes,
		racePodiums = d.race.podiums,
		aiDrivers = s.derived.aiDrivers,
	}
end

local function context(player: Player, s: PlayerData.Session): Challenges.Context
	return {
		owned = s.data.owned,
		rebirths = s.data.rebirths,
		cash = s.data.cash,
		rate = PlayerData.incomeRate(player),
		raceFinishes = s.data.race.finishes,
		vehicles = #s.derived.vehicles,
	}
end

-- Rolls today's challenges when the saved ones are from another day or damaged. True when it rolled.
function ChallengeService.ensure(player: Player): boolean
	local s = PlayerData.get(player)
	if not s then
		return false
	end
	local c = s.data.challenges
	local t = today()
	if c.day == t and Challenges.valid(c.list) then
		return false
	end
	c.day = t
	c.list = Challenges.pick(context(player, s), player.UserId * 7919 + t)
	seen[player] = ChallengeService.readStats(s)
	dirty[player] = nil
	PlayerData.patch(player, "challenges")
	return true
end

-- Adds what each counter rose by since the last read to the challenges that count it.
function ChallengeService.track(player: Player)
	local s = PlayerData.get(player)
	if not s then
		return
	end
	ChallengeService.ensure(player)
	local now = ChallengeService.readStats(s)
	local last = seen[player]
	seen[player] = now
	if not last then
		return
	end
	for _, e in s.data.challenges.list do
		local def = Challenges.ById[e.id]
		local was = last[def.stat]
		local delta = if was then now[def.stat] - was else 0
		if delta > 0 and not e.claimed and e.progress < e.goal then
			e.progress = math.min(e.goal, e.progress + delta)
			dirty[player] = true
		end
	end
end

local function claim(player: Player, index: any): (boolean, string?)
	local t = os.clock()
	local last = lastClaim[player]
	if last and t - last < CLAIM_COOLDOWN then
		return false, "Slow down"
	end
	lastClaim[player] = t
	local s = PlayerData.get(player)
	if not s then
		return false, "Still loading"
	end
	if type(index) ~= "number" or index ~= math.floor(index) then
		return false, "Bad request"
	end
	if ChallengeService.ensure(player) then
		return false, "New challenges are out"
	end
	local e = s.data.challenges.list[index]
	if not e then
		return false, "Bad request"
	end
	if e.claimed then
		return false, "Already claimed"
	end
	if e.progress < e.goal then
		return false, "Not finished yet"
	end
	local def = Challenges.ById[e.id]
	e.claimed = true
	local cash = PlayerData.incomeSeconds(player, def.seconds, def.min)
	-- the reward is not cash earned for an earn challenge: the next read must not count it
	local counters = seen[player]
	if counters then
		counters.cash += math.floor(cash + 0.5)
	end
	PlayerData.addCash(player, cash)
	dirty[player] = nil
	PlayerData.patch(player, "challenges")
	return true, ("Challenge reward: %s"):format(Format.cash(cash))
end
ChallengeService.claim = claim

-- One pass of the 1 Hz loop: the day check for everyone, then the patches progress is waiting on.
function ChallengeService.tick()
	for player in PlayerData.all() do
		ChallengeService.ensure(player)
		if dirty[player] then
			dirty[player] = nil
			PlayerData.patch(player, "challenges")
		end
	end
end

function ChallengeService.init()
	Net.func("ClaimChallenge").OnServerInvoke = claim
	PlayerData.Loaded:Connect(function(player: Player)
		-- deferred: after the other Loaded listeners' grants (Purchases' implied land), so they
		-- never count as upgrades bought
		task.defer(function()
			local s = PlayerData.get(player)
			if s then
				ChallengeService.ensure(player)
				seen[player] = ChallengeService.readStats(s)
			end
		end)
	end)
	PlayerData.Changed:Connect(function(player: Player, key: string)
		if TRACKED[key] and seen[player] then
			ChallengeService.track(player)
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		seen[player] = nil
		dirty[player] = nil
		lastClaim[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(TICK)
			ChallengeService.tick()
		end
	end)
end

return ChallengeService
