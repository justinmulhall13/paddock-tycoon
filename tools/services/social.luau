--!nocheck
-- The friend bonus, the Premium perk and the group bonus: the REAL Services/Social on top of the
-- REAL Services/PlayerData (real Catalog, Economy, Progress, Races, Vehicles, SaveMigrate and
-- Config/Social; stand-ins for SaveStore, Net, CircuitPath and Players). From the repo root
-- (tools/test_services.sh runs it):
--
--   luau tools/services/social.luau -a "$(cat src/server/Services/Social.luau)" "$(cat src/server/Services/PlayerData.luau)"
--
-- Checks:
--   * Config/Social: groupId (the owning group, else a whole positive GROUP_ID, else none) and the
--     chip text; Economy.globalMult stacks FRIEND_MULT and PREMIUM_MULT with 2x Cash, VIP, the
--     group, Seasons and a boost (and leaves them out when off or missing)
--   * alone: no friend bonus; two friends join: both get it (FriendBonus attribute, globalMult
--     x1.1, an incomeRate patch); a stranger does not; the last friend leaving takes it away
--   * one IsFriendsWith lookup per pair; a failed lookup is retried after FRIEND_RETRY_SECONDS (not
--     cached as "not friends"), at most FRIEND_TRIES times
--   * a lookup that answers before the save loads still gives the bonus once it loads
--   * Premium on join, and turned on and off by PlayerMembershipChanged; stacks with the friend bonus
--   * the group check: a group-owned game asks about its own group; a user-owned game asks about
--     Config/Social.GROUP_ID when it is set and never when it is nil; GroupBonus attribute and x1.1
--   * no task errors
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Catalog = require("../../src/shared/Config/Catalog")
local Economy = require("../../src/shared/Config/Economy")
local Progress = require("../../src/shared/Config/Progress")
local Races = require("../../src/shared/Config/Races")
local Vehicles = require("../../src/shared/Config/Vehicles")
local SaveMigrate = require("../../src/shared/Util/SaveMigrate")
local SocialConfig = require("../../src/shared/Config/Social")

local USAGE = 'luau tools/services/social.luau -a "$(cat src/server/Services/Social.luau)" "$(cat src/server/Services/PlayerData.luau)"'
local socialSource = SvcLoad.source((select(1, ...)), "Social", USAGE)
local pdSource = SvcLoad.source((select(2, ...)), "PlayerData", USAGE)
local C = SvcLoad.checker("social")
local check = C.check

local function near(a, b)
	return math.abs(a - b) < 1e-9
end

local function deepCopy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end

-- 1. the pure parts ------------------------------------------------------------------------------
do
	check(SocialConfig.GROUP_ID == nil, "Config/Social.GROUP_ID must ship as nil")
	check(SocialConfig.groupId(true, 777, nil) == 777, "groupId: a group-owned game did not use its own group")
	check(SocialConfig.groupId(true, 777, 555) == 777, "groupId: GROUP_ID overrode the owning group")
	check(SocialConfig.groupId(false, 42, 555) == 555, "groupId: a user-owned game ignored GROUP_ID")
	check(SocialConfig.groupId(false, 42, nil) == nil, "groupId: a user-owned game with no GROUP_ID got a group")
	check(SocialConfig.groupId(true, 0, nil) == nil, "groupId: an unpublished place (CreatorId 0) got a group")
	check(SocialConfig.groupId(false, 42, 0) == nil and SocialConfig.groupId(false, 42, 1.5) == nil and SocialConfig.groupId(false, 42, -3) == nil, "groupId: a bad GROUP_ID was used")
	local f, p = Economy.FRIEND_MULT, Economy.PREMIUM_MULT
	check(SocialConfig.chipText(false, false, f, p) == nil, "chip: shown with no bonus")
	check(SocialConfig.chipText(true, false, f, p) == "FRIEND BONUS +10%", "chip: friend text %s", tostring(SocialConfig.chipText(true, false, f, p)))
	check(SocialConfig.chipText(false, true, f, p) == "PREMIUM BONUS +10%", "chip: Premium text %s", tostring(SocialConfig.chipText(false, true, f, p)))
	check(SocialConfig.chipText(true, true, f, p) == "FRIEND AND PREMIUM BONUS +21%", "chip: both text %s", tostring(SocialConfig.chipText(true, true, f, p)))
	local base = { rebirths = 2, rebirthStep = 0.5, cashPass = true, vip = true, group = true, boostMult = 2 }
	local without = Economy.globalMult(base)
	check(near(without, 2 * 2 * 1.2 * 1.1 * 2), "globalMult without the new bonuses changed: %s", tostring(without))
	local all = table.clone(base)
	all.friend, all.premium = true, true
	check(near(Economy.globalMult(all), without * f * p), "globalMult: friend and Premium did not stack")
	check(f == 1.1 and p == 1.1, "FRIEND_MULT / PREMIUM_MULT are not +10%%")
end

-- a world: players, the real PlayerData and (optionally) the real Social ----------------------------
local function boot(opts)
	local sched = SvcLoad.sched()
	local net = SvcLoad.fakeNet()
	net.event("Ready").OnServerEvent = SvcLoad.signal(sched)
	net.event("TutorialDone").OnServerEvent = SvcLoad.signal(sched)
	local list = {}
	local players = {
		GetPlayers = function()
			return table.clone(list)
		end,
		PlayerAdded = SvcLoad.signal(sched),
		PlayerRemoving = SvcLoad.signal(sched),
		PlayerMembershipChanged = SvcLoad.signal(sched),
	}
	local template, migrate
	local W = { sched = sched, net = net, list = list, players = players, friends = {}, lookups = 0, failFor = {}, groupAsked = {}, groups = {}, loadDelay = {} }
	local PlayerData = SvcLoad.load(pdSource, "PlayerData", {
		sched = sched,
		stubs = {
			["Shared.Config.Catalog"] = Catalog,
			["Shared.Config.Economy"] = Economy,
			["Shared.Config.Progress"] = Progress,
			["Shared.Config.Races"] = Races,
			["Shared.Config.Rewards"] = require("../../src/shared/Config/Rewards"),
			["Shared.Config.Vehicles"] = Vehicles,
			["Shared.Track.CircuitPath"] = {
				get = function()
					return { length = 4915 }
				end,
			},
			["Shared.Net.Net"] = net,
			["Shared.Util.SaveMigrate"] = SaveMigrate,
			["Shared.Config.Social"] = opts.social or SocialConfig,
			["Services.SaveStore"] = {
				configure = function(default, fn)
					template, migrate = default, fn
				end,
				load = function(p)
					local d = W.loadDelay[p.UserId]
					if d then
						sched.task.wait(d)
					end
					local data = deepCopy(template)
					migrate(data)
					return { userId = p.UserId, player = p, data = data, released = false }
				end,
				release = function() end,
			},
		},
		services = { Players = players },
		game = { CreatorType = opts.creatorType or "User", CreatorId = opts.creatorId or 0 },
	})
	W.PD = PlayerData
	if opts.withSocial ~= false then
		W.Social = SvcLoad.load(socialSource, "Social", {
			sched = sched,
			stubs = { ["Shared.Config.Social"] = SocialConfig, ["Services.PlayerData"] = PlayerData },
			services = { Players = players },
		})
		W.Social.init()
	end
	PlayerData.init()
	function W.friend(a, b)
		W.friends[a .. ":" .. b] = true
		W.friends[b .. ":" .. a] = true
	end
	function W.join(userId, membership)
		local p = { UserId = userId, Name = "P" .. userId, Parent = {}, attrs = {}, MembershipType = membership or "None" }
		function p:SetAttribute(k, v)
			self.attrs[k] = v
		end
		function p:GetAttribute(k)
			return self.attrs[k]
		end
		function p:Kick()
			self.Parent = nil
		end
		function p:IsFriendsWith(other)
			W.lookups += 1
			sched.task.wait(0.2) -- a web call
			local n = W.failFor[self.UserId .. ":" .. other] or W.failFor[other .. ":" .. self.UserId]
			if n and n > 0 then
				W.failFor[self.UserId .. ":" .. other] = n - 1
				W.failFor[other .. ":" .. self.UserId] = n - 1
				error("HTTP 500 (web error)")
			end
			return W.friends[self.UserId .. ":" .. other] == true
		end
		function p:IsInGroup(gid)
			table.insert(W.groupAsked, gid)
			return W.groups[self.UserId] == gid
		end
		table.insert(list, p)
		players.PlayerAdded._fire(p)
		sched.advance(1)
		return p
	end
	function W.leave(p)
		players.PlayerRemoving._fire(p)
		sched.advance(0.05)
		table.remove(list, table.find(list, p))
		p.Parent = nil
		sched.advance(1)
	end
	function W.incomePatches(p)
		local n = 0
		for _, e in net.of("Patch", p) do
			if e.args[1] == "incomeRate" then
				n += 1
			end
		end
		return n
	end
	return W
end

-- 2. friends ------------------------------------------------------------------------------------
do
	local W = boot({})
	local PD = W.PD
	W.friend(1, 2)
	local a = W.join(1)
	check(PD.get(a) ~= nil, "friends: no session for A")
	check(PD.get(a).friend == false and a.attrs.FriendBonus ~= true, "friends: alone and given the friend bonus")
	check(near(PD.globalMult(a), 1), "friends: alone, globalMult %s", tostring(PD.globalMult(a)))
	check(a.attrs.GroupBonus == false, "group: GroupBonus not mirrored as false on a user-owned game")
	local before = W.incomePatches(a)
	local b = W.join(2)
	check(PD.get(a).friend and PD.get(b).friend, "friends: two friends in one server did not both get the bonus")
	check(a.attrs.FriendBonus == true and b.attrs.FriendBonus == true, "friends: FriendBonus attribute not set")
	check(near(PD.globalMult(a), Economy.FRIEND_MULT) and near(PD.globalMult(b), Economy.FRIEND_MULT), "friends: globalMult not x1.1")
	check(W.incomePatches(a) > before, "friends: no incomeRate patch when the bonus came on")
	check(W.lookups == 1, "friends: %d lookups for one pair, want 1", W.lookups)
	local c = W.join(3)
	check(PD.get(c).friend == false, "friends: a stranger got the friend bonus")
	check(W.lookups == 3, "friends: %d lookups after a third player, want 3", W.lookups)
	local patches = W.incomePatches(a)
	W.Social.refreshAll()
	check(W.incomePatches(a) == patches, "friends: a refresh with nothing changed patched again")
	W.leave(b)
	check(PD.get(a).friend == false and a.attrs.FriendBonus == false, "friends: the bonus stayed after the only friend left")
	check(near(PD.globalMult(a), 1), "friends: globalMult after the friend left %s", tostring(PD.globalMult(a)))
	-- a rejoin asks again (the pair was forgotten) and gives the bonus back
	local b2 = W.join(2)
	check(PD.get(a).friend and PD.get(b2).friend, "friends: a friend rejoining did not give the bonus back")
	check(W.lookups == 5, "friends: %d lookups after a rejoin, want 5", W.lookups)
	check(#W.sched.errors == 0, "friends: %d task errors", #W.sched.errors)
end

-- 3. failed lookups, and a lookup that answers before the save loads ----------------------------------
do
	local W = boot({})
	local PD = W.PD
	W.friend(1, 2)
	W.failFor["2:1"] = 1 -- the first lookup errors
	local a = W.join(1)
	local b = W.join(2)
	check(not PD.get(a).friend and not PD.get(b).friend, "retry: a failed lookup gave the bonus")
	W.sched.advance(SocialConfig.FRIEND_RETRY_SECONDS + 1)
	check(PD.get(a).friend and PD.get(b).friend, "retry: no bonus after the retry (a web error was cached as 'not friends')")
	check(W.lookups == 2, "retry: %d lookups, want 2", W.lookups)
	-- always failing: at most FRIEND_TRIES lookups
	W.friend(1, 3)
	W.failFor["3:1"] = 99
	W.failFor["3:2"] = 99
	local before = W.lookups
	local c = W.join(3)
	W.sched.advance((SocialConfig.FRIEND_RETRY_SECONDS + 1) * (SocialConfig.FRIEND_TRIES + 3))
	check(W.lookups - before == 2 * SocialConfig.FRIEND_TRIES, "retry: %d lookups for two failing pairs, want %d", W.lookups - before, 2 * SocialConfig.FRIEND_TRIES)
	check(not PD.get(c).friend, "retry: a pair that never answered gave the bonus")
	-- the lookup answers while the save is still loading
	W.friend(1, 4)
	W.loadDelay[4] = 5
	local d = W.join(4)
	check(PD.get(d) == nil, "late save: loaded early (the test needs it to load after the lookup)")
	W.sched.advance(6)
	check(PD.get(d) ~= nil and PD.get(d).friend == true and d.attrs.FriendBonus == true, "late save: the lookup answered before the save loaded and the bonus was lost")
	check(#W.sched.errors == 0, "retry: %d task errors", #W.sched.errors)
end

-- 4. Premium ------------------------------------------------------------------------------------
do
	local W = boot({})
	local PD = W.PD
	local p = W.join(10, "Premium")
	check(PD.get(p).premium == true and p.attrs.PremiumBonus == true, "premium: a Premium member did not get the perk on join")
	check(near(PD.globalMult(p), Economy.PREMIUM_MULT), "premium: globalMult %s", tostring(PD.globalMult(p)))
	local q = W.join(11)
	check(PD.get(q).premium == false, "premium: a free account got the perk")
	q.MembershipType = "Premium"
	W.players.PlayerMembershipChanged._fire(q)
	W.sched.advance(0.1)
	check(PD.get(q).premium == true and q.attrs.PremiumBonus == true, "premium: buying Premium mid-session did not turn the perk on")
	W.friend(10, 11)
	W.Social.refreshAll() -- (no lookup was made before the friendship existed: join a friend instead)
	local r = W.join(12, "Premium")
	W.friend(12, 10)
	p.MembershipType = "None"
	W.players.PlayerMembershipChanged._fire(p)
	W.sched.advance(0.1)
	check(PD.get(p).premium == false and p.attrs.PremiumBonus == false, "premium: a lapsed membership kept the perk")
	check(near(PD.globalMult(r), Economy.PREMIUM_MULT), "premium: globalMult %s", tostring(PD.globalMult(r)))
	-- friend and Premium together
	W.friend(13, 12)
	local s = W.join(13)
	check(near(PD.globalMult(r), Economy.PREMIUM_MULT * Economy.FRIEND_MULT), "premium: friend and Premium did not stack (%s)", tostring(PD.globalMult(r)))
	check(near(PD.globalMult(s), Economy.FRIEND_MULT), "premium: the friend's own globalMult %s", tostring(PD.globalMult(s)))
	check(#W.sched.errors == 0, "premium: %d task errors", #W.sched.errors)
end

-- 5. the group check ----------------------------------------------------------------------------
do
	-- a group-owned game: its own group
	local W = boot({ creatorType = "Group", creatorId = 777, withSocial = false })
	W.groups[20] = 777
	local m = W.join(20)
	local n = W.join(21)
	check(W.groupAsked[1] == 777 and W.groupAsked[2] == 777, "group: a group-owned game did not ask about its own group")
	check(W.PD.get(m).group == true and m.attrs.GroupBonus == true, "group: a member got no group bonus")
	check(W.PD.get(n).group == false and n.attrs.GroupBonus == false, "group: a non-member got the group bonus")
	check(near(W.PD.globalMult(m), Economy.GROUP_MULT), "group: member globalMult %s", tostring(W.PD.globalMult(m)))
	-- a user-owned game with GROUP_ID set
	local cfg = table.clone(SocialConfig)
	cfg.GROUP_ID = 555
	local W2 = boot({ creatorType = "User", creatorId = 42, social = cfg, withSocial = false })
	W2.groups[30] = 555
	local u = W2.join(30)
	check(W2.groupAsked[1] == 555, "group: a user-owned game did not ask about GROUP_ID")
	check(W2.PD.get(u).group == true, "group: a GROUP_ID member got no group bonus")
	-- a user-owned game without it: never asked
	local W3 = boot({ creatorType = "User", creatorId = 42, withSocial = false })
	local v = W3.join(31)
	check(#W3.groupAsked == 0, "group: a user-owned game with no GROUP_ID asked IsInGroup")
	check(W3.PD.get(v).group == false, "group: bonus with no group")
	check(#W.sched.errors + #W2.sched.errors + #W3.sched.errors == 0, "group: task errors")
end

C.finish()
