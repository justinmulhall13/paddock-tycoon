--!strict
-- Trophies (permanent, each adds bonus %), the daily login streak and session playtime gifts.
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
local lastClaim: { [string]: { [Player]: number } } = { Daily = {}, Playtime = {} }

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

-- Award any trophies whose goal is now met.
function RewardService.check(player: Player)
	local s = PlayerData.get(player)
	if not s then
		return
	end
	local gained = false
	for _, t in Rewards.Trophies do
		if not s.data.trophies[t.id] and statValue(s, t.stat) >= t.goal then
			s.data.trophies[t.id] = os.time()
			gained = true
			Net.event("Celebrate"):FireClient(player, "Trophy", t.id)
			Net.event("Notify"):FireClient(player, ("Trophy unlocked: %s"):format(t.name), "Gold")
		end
	end
	if gained then
		PlayerData.patch(player, "trophies")
		PlayerData.refresh(player) -- trophies add bonus %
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
	PlayerData.addCash(player, cash)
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
	PlayerData.addCash(player, cash)
	if gift.boostMinutes then
		PlayerData.addBoost(player, gift.boostMinutes)
	end
	PlayerData.patch(player, "playtimeClaimed")
	return true, ("Gift: %s"):format(Format.cash(cash))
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
	PlayerData.Loaded:Connect(function(player: Player)
		task.defer(RewardService.check, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		for _, times in lastClaim do
			times[player] = nil
		end
	end)
end

return RewardService
