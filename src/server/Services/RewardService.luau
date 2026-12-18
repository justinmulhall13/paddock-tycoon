--!strict
-- Trophies (permanent, each adds bonus %; the season trophies from Season 5 on add none), the
-- season trims they unlock (SetTrim), the daily login streak and session playtime gifts.
-- RaceService calls RewardService.check after each Grand Prix (race trophies read data.race).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Rewards = require(Shared.Config.Rewards)
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)

local RewardService = {}

local DAY = 86400
local CLAIM_COOLDOWN = 0.5 -- seconds between requests to one claim remote per player (rate limit)

-- One limiter per remote, so claiming the daily reward never blocks a playtime gift.
local lastClaim: { [string]: { [Player]: number } } = { Daily = {}, Playtime = {}, Trim = {} }

local function throttled(kind: string, player: Player): boolean
	local now = os.clock()
	local times = lastClaim[kind]
	local last = times[player]
	if last and now - last < CLAIM_COOLDOWN then
		return true
	end
	times[player] = now
	return false
end

local function statValue(s: PlayerData.Session, stat: string): number
	local d = s.data
	if stat == "laps" then
		return d.stats.laps
	elseif stat == "races" then
		return d.race.started
	elseif stat == "podiums" then
		return d.race.podiums
	elseif stat == "raceWins" then
		return d.race.wins
	elseif stat == "rebirths" then
		return d.rebirths
	elseif stat == "trackTier" then
		return s.derived.trackTier
	elseif stat == "vehicleOrder" then
		local best = 0
		for _, vid in s.derived.vehicles do
			local v = Vehicles.ById[vid]
			if v and not v.pass and v.order > best then
				best = v.order
			end
		end
		return best
	end
	return 0
end

-- One message per burst of trophies (Studio play check, 2026-12-02: three "Trophy unlocked"
-- toasts stacked up on a race's first lap, one per trophy, as check ran again with each stat that
-- ticked). The trophy is written and its bonus counted at once; the player hears about it once
-- the burst settles: TROPHY_QUIET seconds with no new trophy, or TROPHY_MAX_WAIT after its first,
-- as ONE Celebrate("Trophy", best, count) (UI/Celebrate draws one strip, "+2 MORE"). There is
-- no toast beside it: the strip names the trophy, and the Rewards window lists it.
--
-- A race entrant's trophies go out at once instead, with any burst still waiting (review,
-- 2026-12-02): UI/Celebrate holds an entrant's moments from the grid to the flag and merges every
-- trophy into the one held strip, and the finish trophies (Podium, Race Winner, written by the
-- payout in the same frame as RaceWin) must reach that strip before it plays on the results.
-- Held back TROPHY_QUIET seconds they came after it, a second strip. The test is the client's own
-- (UI/Celebrate entered()): RaceEntered is this race's RaceId and the race is on the grid, racing
-- or on its results. A retired driver is off the entry list and back to the quiet window.
local TROPHY_QUIET = 4
local TROPHY_MAX_WAIT = 10
local TIER_RANK: { [string]: number } = { Bronze = 1, Silver = 2, Gold = 3 }
local RACE_HELD: { [string]: boolean } = { Grid = true, Lights = true, Racing = true, Finishing = true, Results = true }

type Burst = { best: string, count: number, first: number, last: number }
local bursts: { [Player]: Burst } = {}

local function trophyRank(id: string): number
	local t = Rewards.TrophyById[id]
	return if t then TIER_RANK[t.tier] or 0 else 0
end

local function settle(player: Player, b: Burst)
	if bursts[player] ~= b then
		return -- the player left
	end
	local now = os.clock()
	local due = math.min(b.last + TROPHY_QUIET, b.first + TROPHY_MAX_WAIT)
	if now < due then
		task.delay(due - now, settle, player, b)
		return
	end
	bursts[player] = nil
	if player.Parent then
		Net.event("Celebrate"):FireClient(player, "Trophy", b.best, b.count)
	end
end

-- Whether the player's screen belongs to a race (UI/Celebrate holds and merges their trophies).
local function inRace(player: Player): boolean
	local id = workspace:GetAttribute("RaceId")
	local state = workspace:GetAttribute("RaceState")
	return id ~= nil and type(state) == "string" and RACE_HELD[state] == true and player:GetAttribute("RaceEntered") == id
end

-- Adds a trophy to the player's burst (the highest tier leads it, the latest of equals).
local function announce(player: Player, id: string)
	local now = os.clock()
	local b = bursts[player]
	if b then
		b.count += 1
		b.last = now
		if trophyRank(id) >= trophyRank(b.best) then
			b.best = id
		end
	else
		b = { best = id, count = 1, first = now, last = now }
		bursts[player] = b
		task.delay(TROPHY_QUIET, settle, player, b)
	end
end

-- A race entrant hears about the burst now (the client holds and merges it); the pending settle
-- finds the burst gone and stops.
local function flushForRace(player: Player)
	local b = bursts[player]
	if b and player.Parent and inRace(player) then
		bursts[player] = nil
		Net.event("Celebrate"):FireClient(player, "Trophy", b.best, b.count)
	end
end

-- Award any trophies whose goal is now met.
function RewardService.check(player: Player)
	local s = PlayerData.get(player)
	if not s then
		return
	end
	local gained = false
	local newTrim = 0
	for _, t in Rewards.Trophies do
		if not s.data.trophies[t.id] and statValue(s, t.stat) >= t.goal then
			s.data.trophies[t.id] = os.time()
			gained = true
			announce(player, t.id)
			-- a season trophy from Season 5 on unlocks its trim, worn at once (SetTrim changes it)
			local season = t.goal + 1
			if t.stat == "rebirths" and Rewards.TrimBySeason[season] and season > newTrim then
				newTrim = season
			end
		end
	end
	if newTrim > 0 and newTrim > s.data.seasonTrim then
		s.data.seasonTrim = newTrim
		PlayerData.patch(player, "seasonTrim")
	end
	if gained then
		PlayerData.patch(player, "trophies")
		PlayerData.refresh(player) -- trophies add bonus %
		flushForRace(player)
	end
end

local function today(): number
	return os.time() // DAY
end

-- Which day of the 7-day cycle the next claim is, and whether it can be claimed now.
function RewardService.dailyState(s: PlayerData.Session): (number, boolean)
	local d = s.data.daily
	local t = today()
	if d.lastDay == t then
		return d.streak, false
	end
	local continues = d.lastDay == t - 1 or (d.saved == true and d.lastDay >= t - 2)
	local nextStreak = if continues then d.streak + 1 else 1
	return nextStreak, true
end

local function claimDaily(player: Player): (boolean, string?)
	if throttled("Daily", player) then
		return false, "Slow down"
	end
	local s = PlayerData.get(player)
	if not s then
		return false, "Still loading"
	end
	local streak, can = RewardService.dailyState(s)
	if not can then
		return false, "Come back tomorrow"
	end
	local reward = Rewards.Daily[((streak - 1) % #Rewards.Daily) + 1]
	local cash = PlayerData.incomeSeconds(player, reward.seconds, reward.min)
	local d = s.data.daily
	-- A save bought ahead of time is spent only when it carries the streak over a missed day.
	local usedSave = d.saved == true and d.lastDay == today() - 2
	d.streak = streak
	d.lastDay = today()
	if usedSave then
		d.saved = false
	end
	PlayerData.addCash(player, cash, "DailyReward")
	if reward.boostMinutes then
		PlayerData.addBoost(player, reward.boostMinutes)
	end
	PlayerData.patch(player, "daily")
	Net.event("Celebrate"):FireClient(player, "Daily", tostring(streak))
	return true, ("Day %d reward: %s"):format(streak, Format.cash(cash))
end

local function claimPlaytime(player: Player, index: any): (boolean, string?)
	if throttled("Playtime", player) then
		return false, "Slow down"
	end
	local s = PlayerData.get(player)
	if not s or type(index) ~= "number" then
		return false, "Bad request"
	end
	local gift = Rewards.Playtime[index]
	if not gift then
		return false, "Bad request"
	end
	if s.playtimeClaimed[index] then
		return false, "Already claimed"
	end
	local minutes = (workspace:GetServerTimeNow() - s.joinedAt) / 60
	if minutes < gift.minute then
		return false, "Not yet"
	end
	s.playtimeClaimed[index] = true
	local cash = PlayerData.incomeSeconds(player, gift.seconds, 50)
	PlayerData.addCash(player, cash, "PlaytimeGift")
	if gift.boostMinutes then
		PlayerData.addBoost(player, gift.boostMinutes)
	end
	PlayerData.patch(player, "playtimeClaimed")
	return true, ("Gift: %s"):format(Format.cash(cash))
end

-- The season trim on your cars: 0 for the team colours, or a season reached from Season 5 on.
local function setTrim(player: Player, season: any): (boolean, string?)
	if throttled("Trim", player) then
		return false, "Slow down"
	end
	local s = PlayerData.get(player)
	if not s or type(season) ~= "number" or season ~= math.floor(season) then
		return false, "Bad request"
	end
	if season ~= 0 and not Rewards.trimFor(season, s.data.rebirths) then
		local trim = Rewards.TrimBySeason[season]
		return false, if trim then ("The %s trim unlocks in Season %d"):format(trim.name, season) else "Bad request"
	end
	if s.data.seasonTrim ~= season then
		s.data.seasonTrim = season
		PlayerData.patch(player, "seasonTrim")
	end
	local trim = Rewards.TrimBySeason[season]
	return true, if trim then ("%s trim on every car"):format(trim.name) else "Team colours on every car"
end

-- Dev product: protect the streak through one missed day.
function RewardService.saveStreak(player: Player)
	local s = PlayerData.get(player)
	if s then
		s.data.daily.saved = true
		PlayerData.patch(player, "daily")
	end
end

function RewardService.init()
	Net.func("ClaimDaily").OnServerInvoke = claimDaily
	Net.func("ClaimPlaytime").OnServerInvoke = claimPlaytime
	Net.func("SetTrim").OnServerInvoke = setTrim
	PlayerData.Loaded:Connect(function(player: Player)
		task.defer(RewardService.check, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		for _, times in lastClaim do
			times[player] = nil
		end
		bursts[player] = nil -- the trophies are saved; nobody is left to tell
	end)
end

return RewardService
