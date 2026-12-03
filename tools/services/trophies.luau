--!nocheck
-- Trophy messages in Services/RewardService: the REAL source with the real Rewards, Vehicles and
-- Format, stand-ins for PlayerData, Net and Players, and the fake clock. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/trophies.luau -a "$(cat src/server/Services/RewardService.luau)"
--
-- Studio play check, 2026-12-02: three "Trophy unlocked" messages stacked up on a race's first
-- lap (check fired a Celebrate and a Notify toast per trophy, and ran again as each stat ticked).
-- Checks:
--   T1 a race's first lap: three trophies from three check calls 1.5 s apart (Lights Out, First
--      Lap, a Silver one) are each written and patched and the bonus refreshed at once, but the
--      player gets ONE Celebrate("Trophy", <the Silver one>, 3) after the burst settles, none
--      before it, and no "Trophy" toast at all
--   T2 a check with nothing new sends nothing; a trophy long after the burst is its own message
--   T3 a steady trickle (one every 3 s, never quiet) is still told within TROPHY_MAX_WAIT of its
--      first trophy, every trophy is counted once across the messages
--   T4 a player who leaves mid-burst: the trophies are saved, nothing is sent, nothing errors
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Rewards = require("../../src/shared/Config/Rewards")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/trophies.luau -a "$(cat src/server/Services/RewardService.luau)"'
local source = SvcLoad.source((...), "RewardService", USAGE)
local C = SvcLoad.checker("trophies")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	boostSeconds = 0,
	trophies = {},
	rebirths = 0,
	stats = { laps = 0 },
	race = { started = 0, podiums = 0, wins = 0 },
	daily = { streak = 0, lastDay = 0, saved = false },
})
local refreshes = 0
function PD.refresh(_player)
	refreshes += 1
end
local removing = SvcLoad.signal(sched)
local RewardService = SvcLoad.load(source, "RewardService", {
	sched = sched,
	stubs = {
		["Shared.Config.Rewards"] = Rewards,
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
	},
	services = {
		Players = {
			GetPlayers = function()
				return {}
			end,
			PlayerAdded = SvcLoad.signal(sched),
			PlayerRemoving = removing,
		},
	},
})
RewardService.init()

local n = 0
local function newPlayer()
	n += 1
	local p = { UserId = n, Name = "P" .. n, Parent = true }
	PD.join(p, {
		trophies = {},
		rebirths = 0,
		stats = { laps = 0 },
		race = { started = 0, podiums = 0, wins = 0 },
	})
	return p
end
local function trophySends(p)
	local out = {}
	for _, s in net.of("Celebrate", p) do
		if s.args[1] == "Trophy" then
			table.insert(out, s)
		end
	end
	return out
end
local function trophyToasts(p)
	local k = 0
	for _, s in net.of("Notify", p) do
		if type(s.args[1]) == "string" and string.find(string.lower(s.args[1]), "trophy", 1, true) then
			k += 1
		end
	end
	return k
end
local function patchesOf(p)
	local k = 0
	for _, e in PD.patches do
		if e.player == p and e.key == "trophies" then
			k += 1
		end
	end
	return k
end
local function count(send)
	local c = send.args[3]
	return if type(c) == "number" then c else 1
end

-- T1: a race's first lap
do
	local p = newPlayer()
	local s = PD.get(p)
	local r0 = refreshes
	s.data.race.started = 1 -- lights out
	RewardService.check(p)
	check(s.data.trophies.race1 ~= nil, "T1 Lights Out not written at once")
	check(patchesOf(p) == 1 and refreshes == r0 + 1, "T1 the first trophy was not patched and refreshed at once")
	sched.advance(1.5)
	s.data.stats.laps = 1 -- the first lap
	RewardService.check(p)
	check(s.data.trophies.lap1 ~= nil, "T1 First Lap not written at once")
	sched.advance(1.5)
	s.data.rebirths = 1 -- a Silver one in the same burst
	RewardService.check(p)
	check(s.data.trophies.season2 ~= nil, "T1 Second Season not written at once")
	check(patchesOf(p) == 3 and refreshes == r0 + 3, "T1 each gain should patch and refresh at once (%d patches, %d refreshes)", patchesOf(p), refreshes - r0)
	sched.advance(1)
	check(#trophySends(p) == 0, "T1 a message went out mid-burst (%d)", #trophySends(p))
	sched.advance(20)
	local sends = trophySends(p)
	check(#sends == 1, "T1 %d trophy messages for one burst, wanted 1", #sends)
	if sends[1] then
		check(sends[1].args[2] == "season2", "T1 the message leads with %s, wanted the Silver season2", tostring(sends[1].args[2]))
		check(count(sends[1]) == 3, "T1 the message counts %d trophies, wanted 3", count(sends[1]))
	end
	check(trophyToasts(p) == 0, "T1 %d trophy toasts beside the strip, wanted none", trophyToasts(p))
end

-- T2: nothing new sends nothing; a later trophy is its own message
do
	local p = newPlayer()
	local s = PD.get(p)
	RewardService.check(p)
	sched.advance(20)
	check(#trophySends(p) == 0 and #net.of("Notify", p) == 0, "T2 a check with nothing new sent something")
	s.data.stats.laps = 1
	RewardService.check(p)
	sched.advance(20)
	s.data.stats.laps = 50
	RewardService.check(p)
	sched.advance(20)
	local sends = trophySends(p)
	check(#sends == 2, "T2 two trophies a minute apart gave %d messages, wanted 2", #sends)
	check(sends[1] and sends[1].args[2] == "lap1" and count(sends[1]) == 1, "T2 the first message is not First Lap alone")
	check(sends[2] and sends[2].args[2] == "lap50" and count(sends[2]) == 1, "T2 the second message is not Regular alone")
end

-- T3: a steady trickle is told within the max wait, every trophy counted once
do
	local p = newPlayer()
	local s = PD.get(p)
	local steps = {
		function()
			s.data.stats.laps = 1
		end,
		function()
			s.data.stats.laps = 50
		end,
		function()
			s.data.stats.laps = 250
		end,
		function()
			s.data.stats.laps = 1000
		end,
		function()
			s.derived.trackTier = 2
		end,
		function()
			s.derived.trackTier = 4
		end,
	}
	local firstSentAt = nil
	local t0 = sched.now
	for _, step in steps do
		step()
		RewardService.check(p)
		for _ = 1, 30 do
			sched.advance(0.1)
			if not firstSentAt and #trophySends(p) > 0 then
				firstSentAt = sched.now
			end
		end
	end
	sched.advance(20)
	local sends = trophySends(p)
	local total = 0
	for _, x in sends do
		total += count(x)
	end
	check(total == #steps, "T3 the messages count %d trophies, wanted %d", total, #steps)
	check(#sends < #steps, "T3 a trickle 3 s apart gave a message per trophy (%d)", #sends)
	-- TROPHY_MAX_WAIT (10 s) after the first, to the 0.1 s the loop looks
	check(firstSentAt ~= nil and firstSentAt - t0 <= 10.15, "T3 the first message came %s s after the first trophy, past the max wait", tostring(firstSentAt and firstSentAt - t0))
end

-- T4: leaving mid-burst
do
	local p = newPlayer()
	local s = PD.get(p)
	s.data.stats.laps = 1
	RewardService.check(p)
	check(s.data.trophies.lap1 ~= nil, "T4 the trophy was not saved")
	removing._fire(p)
	p.Parent = nil
	sched.advance(30)
	check(#trophySends(p) == 0, "T4 a message went to a player who left")
end

check(#sched.errors == 0, "a task errored: %s", tostring(sched.errors[1]))
C.finish()
