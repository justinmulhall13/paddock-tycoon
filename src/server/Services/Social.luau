--!strict
-- The friend bonus and the Premium perk (DESIGN "Social bonuses"). Both are multipliers in
-- Economy.globalMult, so they reach lap cash, AI driver pay, race prizes and everything else paid
-- from the income rate, exactly like 2x Cash, VIP and the group bonus (PlayerData.setBonus).
--
--   * Friend bonus (Economy.FRIEND_MULT): on while at least one of your Roblox friends is in the
--     same server. Each pair of players is looked up once (Player:IsFriendsWith, pcall'd) and
--     cached by user ids; a failed lookup is not "not friends": it is tried again after
--     Social.FRIEND_RETRY_SECONDS, up to Social.FRIEND_TRIES times while both stay. Everyone's
--     bonus is worked out again when a lookup answers, a save loads and a player leaves.
--   * Premium perk (Economy.PREMIUM_MULT): Player.MembershipType is Premium, read when the save
--     loads and again on Players.PlayerMembershipChanged (bought or lapsed mid-session).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local SocialConfig = require(Shared.Config.Social)
local PlayerData = require(script.Parent.PlayerData)

local Social = {}

-- [lowId .. ":" .. highId] = true / false once answered, "pending" while a lookup runs
local pairCache: { [string]: boolean | string } = {}
local leaving: { [Player]: boolean } = {} -- PlayerRemoving has fired (GetPlayers can still list them)

local function pairKey(a: number, b: number): string
	if a > b then
		a, b = b, a
	end
	return tostring(a) .. ":" .. tostring(b)
end

local function present(p: Player): boolean
	return p.Parent ~= nil and not leaving[p]
end

-- A friend of `player` is in the server now (answered lookups only).
local function friendHere(player: Player): boolean
	for _, other in Players:GetPlayers() do
		if other ~= player and present(other) and pairCache[pairKey(player.UserId, other.UserId)] == true then
			return true
		end
	end
	return false
end

local function refresh(player: Player)
	if present(player) then
		PlayerData.setBonus(player, "friend", friendHere(player))
	end
end

local function refreshAll()
	for _, p in Players:GetPlayers() do
		refresh(p)
	end
end

local function lookup(a: Player, b: Player, tries: number?)
	local key = pairKey(a.UserId, b.UserId)
	if a == b or pairCache[key] ~= nil then
		return
	end
	pairCache[key] = "pending" -- one lookup per pair at a time
	local try = (tries or 0) + 1
	task.spawn(function()
		local ok, res = pcall(function()
			return a:IsFriendsWith(b.UserId)
		end)
		if ok then
			pairCache[key] = res == true
			refresh(a)
			refresh(b)
			return
		end
		-- a web error is not an answer: ask again later while both are here
		task.wait(SocialConfig.FRIEND_RETRY_SECONDS)
		if pairCache[key] == "pending" then
			pairCache[key] = nil
			if try < SocialConfig.FRIEND_TRIES and present(a) and present(b) then
				lookup(a, b, try)
			end
		end
	end)
end

local function onJoin(player: Player)
	leaving[player] = nil
	for _, other in Players:GetPlayers() do
		if other ~= player and present(other) then
			lookup(player, other)
		end
	end
end

local function onLeave(player: Player)
	leaving[player] = true
	-- forget this player's pairs: a rejoin asks again, and the cache stays as small as the server
	local id = tostring(player.UserId)
	for key in pairCache do
		local lo, hi = string.match(key, "^(%d+):(%d+)$")
		if lo == id or hi == id then
			pairCache[key] = nil
		end
	end
	for _, other in Players:GetPlayers() do
		if other ~= player then
			refresh(other)
		end
	end
	task.defer(function()
		leaving[player] = nil
	end)
end

local function isPremium(player: Player): boolean
	return player.MembershipType == Enum.MembershipType.Premium
end

function Social.init()
	Players.PlayerAdded:Connect(onJoin)
	Players.PlayerRemoving:Connect(onLeave)
	for _, p in Players:GetPlayers() do
		task.spawn(onJoin, p)
	end
	-- the session exists from here on: set both bonuses now (lookups may have answered already)
	PlayerData.Loaded:Connect(function(player: Player)
		PlayerData.setBonus(player, "premium", isPremium(player))
		refresh(player)
	end)
	Players.PlayerMembershipChanged:Connect(function(player: Player)
		PlayerData.setBonus(player, "premium", isPremium(player))
	end)
end

-- For tests and the admin panel: whether a friend of `player` is in the server now.
Social.friendHere = friendHere
Social.refreshAll = refreshAll

return Social
