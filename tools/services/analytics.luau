--!nocheck
-- Services/Analytics on the REAL source, behind the REAL PlayerData (loaded as in migrate.luau,
-- with stand-ins for SaveStore, Net and CircuitPath), a fake Plots and a fake AnalyticsService
-- that records every call. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/analytics.luau -a "$(cat src/server/Services/Analytics.luau)" "$(cat src/server/Services/PlayerData.luau)"
--
-- Checks the pure helpers (transaction types, the balance before a change, the step mask, a fresh
-- save, seeding an old save); the funnel: a fresh save logs Joined, the team claim, the first lap,
-- vehicle, Grand Prix finish and AI driver once each, a rejoin logs none again, an old save logs only
-- new progress, a claim while the save loads waits for the seed; the economy: lap and AI driver cash
-- summed and sent once a minute and as the player leaves, sent before any other change at the balance
-- before it, pad purchases (Shop, the item id), the season fee, Robux products (IAP), the balance
-- after each; cash without a sku (the admin tools) and adminTested saves never logged; custom events
-- with CustomField01; a failing AnalyticsService call is caught; Studio sends nothing without the
-- AnalyticsDebug attribute. Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Catalog = require("../../src/shared/Config/Catalog")
local Economy = require("../../src/shared/Config/Economy")
local Progress = require("../../src/shared/Config/Progress")
local Races = require("../../src/shared/Config/Races")
local Vehicles = require("../../src/shared/Config/Vehicles")
local SaveMigrate = require("../../src/shared/Util/SaveMigrate")

local USAGE = 'luau tools/services/analytics.luau -a "$(cat src/server/Services/Analytics.luau)" "$(cat src/server/Services/PlayerData.luau)"'
local args = table.pack(...)
local analyticsSource = SvcLoad.source(args[1], "Analytics", USAGE)
local playerDataSource = SvcLoad.source(args[2], "PlayerData", USAGE)
local C = SvcLoad.checker("analytics")
local check = C.check

local sched = SvcLoad.sched()

-- ── the real PlayerData ────────────────────────────────────────────────────────────────────
local migrate, template = nil, nil
local nextProfile = nil
local net = SvcLoad.fakeNet()
net.event("Ready").OnServerEvent = SvcLoad.signal(sched)
net.event("TutorialDone").OnServerEvent = SvcLoad.signal(sched)
local players = {
	GetPlayers = function()
		return {}
	end,
	PlayerAdded = SvcLoad.signal(sched),
	PlayerRemoving = SvcLoad.signal(sched),
}
local PlayerData = SvcLoad.load(playerDataSource, "PlayerData", {
	sched = sched,
	stubs = {
		["Shared.Config.Catalog"] = Catalog,
		["Shared.Config.Economy"] = Economy,
		["Shared.Config.Progress"] = Progress,
		["Shared.Config.Races"] = Races,
		["Shared.Config.Rewards"] = require("../../src/shared/Config/Rewards"),
		["Shared.Config.Social"] = require("../../src/shared/Config/Social"),
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Track.CircuitPath"] = {
			get = function()
				return { length = 4915 }
			end,
		},
		["Shared.Net.Net"] = net,
		["Shared.Util.SaveMigrate"] = SaveMigrate,
		["Services.SaveStore"] = {
			configure = function(default, fn)
				template, migrate = default, fn
			end,
			load = function()
				return nextProfile
			end,
			release = function() end,
		},
	},
	services = { Players = players },
	game = { CreatorType = "User" },
})

-- ── fakes for Analytics ─────────────────────────────────────────────────────────────────────
local calls = {} -- { method, args }
local failNext = false
local function recorder(method)
	return function(_self, ...)
		if failNext then
			failNext = false
			error("AnalyticsService is down")
		end
		table.insert(calls, { method = method, args = table.pack(...) })
	end
end
local service = {
	LogEconomyEvent = recorder("LogEconomyEvent"),
	LogOnboardingFunnelStepEvent = recorder("LogOnboardingFunnelStepEvent"),
	LogCustomEvent = recorder("LogCustomEvent"),
}
local plotOf = {}
local Plots = {
	of = function(p)
		return plotOf[p]
	end,
	Claimed = SvcLoad.signal(sched),
}
local warnings = {}
local Analytics = SvcLoad.load(analyticsSource, "Analytics", {
	sched = sched,
	stubs = { ["Shared.Config.Catalog"] = Catalog, ["Services.PlayerData"] = PlayerData, ["Services.Plots"] = Plots },
	services = { Players = players, AnalyticsService = service },
	warnings = warnings,
	quiet = true,
})

-- ── pure helpers ────────────────────────────────────────────────────────────────────────────
check(Analytics.transactionType("Source", "Lap") == "Gameplay", "lap is Gameplay")
check(Analytics.transactionType("Source", "DailyReward") == "TimedReward", "daily is TimedReward")
check(Analytics.transactionType("Source", "PlaytimeGift") == "TimedReward", "playtime gift is TimedReward")
check(Analytics.transactionType("Source", "RobuxIncome60") == "IAP", "Robux product is IAP")
check(Analytics.transactionType("Sink", "v_F4") == "Shop", "pad purchase is Shop")
check(Analytics.transactionType("Sink", "SeasonFee") == "Gameplay", "season fee is Gameplay")
check(Analytics.balanceBefore("Source", 30, 100) == 70, "balance before a source")
check(Analytics.balanceBefore("Sink", 30, 100) == 130, "balance before a sink")
check(Analytics.balanceBefore("Source", 300, 100) == 0, "balance before never negative")
local m = Analytics.withStep(Analytics.withStep(0, 1), 4)
check(Analytics.hasStep(m, 1) and Analytics.hasStep(m, 4) and not Analytics.hasStep(m, 2), "step mask")
check(Analytics.withStep(m, 4) == m, "a step marked twice is the same mask")
check(#Analytics.STEPS == 6, "six funnel steps")
for i, s in Analytics.STEPS do
	check(s.step == i and not string.find(s.name, "%u%u"), "step %d numbered in order, no abbreviation", i)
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
local function reconcile(data, tmpl)
	for k, v in tmpl do
		if data[k] == nil then
			data[k] = deepCopy(v)
		elseif type(v) == "table" and type(data[k]) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(data[k], v)
		end
	end
end
local function save(data)
	data = data or {}
	reconcile(data, template)
	migrate(data)
	return data
end
check(PlayerData.DEFAULT.onboarding == 0, "the save has an onboarding mask, 0 by default")
check(Analytics.isFresh(save()), "a new save is fresh")
check(not Analytics.isFresh(save({ stats = { laps = 0, playSeconds = 40, cleanLaps = 0 } })), "a save that played is not fresh")
local oldSave = save({ lifetimeCash = 900, stats = { laps = 12, playSeconds = 600, cleanLaps = 3 }, owned = { v_RustyBike = true } })
oldSave.onboarding = nil
local seededMask = Analytics.seed(oldSave)
check(Analytics.hasStep(seededMask, 1) and Analytics.hasStep(seededMask, 2) and Analytics.hasStep(seededMask, 3) and Analytics.hasStep(seededMask, 4), "old save: joined, claim, lap, vehicle marked")
check(not Analytics.hasStep(seededMask, 5) and not Analytics.hasStep(seededMask, 6), "old save: no Grand Prix finish or driver yet")
check(Analytics.seed(save()) == 0, "a fresh save seeds nothing")
check(Analytics.hasStep(Analytics.seed(save({ rebirths = 1, lifetimeCash = 9 })), 6), "a later season has hired a driver")
local damaged = save({ onboarding = "x" })
check(damaged.onboarding == 0, "a damaged mask loads as 0")

-- ── joins ───────────────────────────────────────────────────────────────────────────────────
Analytics.init()
PlayerData.init()

local nextId = 100
local function join(data)
	nextId += 1
	local p = { UserId = nextId, Name = "P" .. nextId, Parent = {}, attrs = {} }
	function p:Kick()
		self.Parent = nil
	end
	function p:SetAttribute(k, v)
		self.attrs[k] = v
	end
	nextProfile = { userId = nextId, player = p, data = data, released = false }
	players.PlayerAdded._fire(p)
	sched.advance(0.1)
	return p, data
end
local function leave(p)
	players.PlayerRemoving._fire(p)
	sched.advance(0.1)
end
local function of(method, p)
	local out = {}
	for _, c in calls do
		if c.method == method and (p == nil or c.args[1] == p) then
			table.insert(out, c)
		end
	end
	return out
end
local function steps(p)
	local out = {}
	for _, c in of("LogOnboardingFunnelStepEvent", p) do
		table.insert(out, c.args[2])
	end
	return table.concat(out, ",")
end

-- a new player
local p1, d1 = join(save())
check(steps(p1) == "1", "fresh join logs Joined only (got %s)", steps(p1))
check(of("LogOnboardingFunnelStepEvent", p1)[1].args[3] == "Joined", "step name")
plotOf[p1] = {}
Plots.Claimed._fire({}, p1)
sched.advance(0.1)
check(steps(p1) == "1,2", "team claim logs step 2 (got %s)", steps(p1))
Plots.Claimed._fire({}, p1)
sched.advance(0.1)
check(steps(p1) == "1,2", "a second claim logs nothing")

-- laps: summed, sent once a minute
for _ = 1, 3 do
	PlayerData.addCash(p1, 10, "Lap")
end
d1.stats.laps = 3
PlayerData.patch(p1, "stats")
sched.advance(0.1)
check(steps(p1) == "1,2,3", "first lap logs step 3 (got %s)", steps(p1))
check(#of("LogEconomyEvent", p1) == 0, "lap cash waits for the minute")
sched.advance(61)
local econ = of("LogEconomyEvent", p1)
check(#econ == 1, "one summed lap event a minute (got %d)", #econ)
if econ[1] then
	local a = econ[1].args
	check(a[2] == "Source" and a[3] == "Cash" and a[4] == 30 and a[5] == 30 and a[6] == "Gameplay" and a[7] == "Lap", "lap event: Source Cash 30, balance 30, Gameplay, Lap (got %s %s %s %s %s %s)", tostring(a[2]), tostring(a[3]), tostring(a[4]), tostring(a[5]), tostring(a[6]), tostring(a[7]))
end
sched.advance(61)
check(#of("LogEconomyEvent", p1) == 1, "nothing pending: nothing sent")

-- a pad purchase after more lap cash: the laps first, at the balance before the purchase
PlayerData.addCash(p1, 20, "Lap") -- cash 50
check(PlayerData.spend(p1, 40, "v_RustyBike"), "bike bought") -- cash 10
d1.owned.v_RustyBike = true
PlayerData.patch(p1, "owned")
sched.advance(0.1)
econ = of("LogEconomyEvent", p1)
check(#econ == 3, "pending laps then the purchase (got %d)", #econ)
if econ[3] then
	check(econ[2].args[7] == "Lap" and econ[2].args[4] == 20 and econ[2].args[5] == 50, "pending laps at the balance before the purchase")
	local a = econ[3].args
	check(a[2] == "Sink" and a[4] == 40 and a[5] == 10 and a[6] == "Shop" and a[7] == "v_RustyBike", "pad purchase: Sink 40, balance 10, Shop, item id")
end
check(steps(p1) == "1,2,3,4", "first vehicle logs step 4 (got %s)", steps(p1))
check(not PlayerData.spend(p1, 999, "v_RoadBike"), "too dear")
check(#of("LogEconomyEvent", p1) == 3, "a refused purchase logs nothing")

-- admin cash: no sku, never logged
PlayerData.addCash(p1, 5000)
sched.advance(61)
check(#of("LogEconomyEvent", p1) == 3, "admin cash (no sku) is not logged")

-- AI drivers: summed; sent as the player leaves
PlayerData.addCash(p1, 7, "AIDrivers")
PlayerData.addCash(p1, 8, "AIDrivers")
PlayerData.addCash(p1, 100, "RobuxIncome10")
econ = of("LogEconomyEvent", p1)
check(#econ == 5 and econ[4].args[7] == "AIDrivers" and econ[4].args[4] == 15 and econ[5].args[6] == "IAP", "AI driver sum flushed before a Robux product (IAP)")
PlayerData.addCash(p1, 9, "AIDrivers")
d1.race.finishes = 1
PlayerData.patch(p1, "race")
PlayerData.logEvent(p1, "GrandPrixFinish", 2, "GrandPrix")
sched.advance(0.1)
check(steps(p1) == "1,2,3,4,5", "first Grand Prix finish logs step 5 (got %s)", steps(p1))
local custom = of("LogCustomEvent", p1)
check(#custom == 1 and custom[1].args[2] == "GrandPrixFinish" and custom[1].args[3] == 2 and custom[1].args[4].CustomField01 == "GrandPrix", "custom event with CustomField01")
leave(p1)
econ = of("LogEconomyEvent", p1)
check(#econ == 6 and econ[6].args[7] == "AIDrivers" and econ[6].args[4] == 9, "pending AI driver cash sent as the player leaves")
check(d1.onboarding == Analytics.withStep(Analytics.withStep(Analytics.withStep(Analytics.withStep(Analytics.withStep(0, 1), 2), 3), 4), 5), "the save keeps steps 1 to 5")

-- rejoin: nothing logged again
d1.stats.playSeconds = 300
local p2 = join(d1)
plotOf[p2] = {}
Plots.Claimed._fire({}, p2)
PlayerData.patch(p2, "stats")
PlayerData.patch(p2, "race")
sched.advance(0.1)
check(steps(p2) == "", "a rejoin logs no step again (got %s)", steps(p2))
d1.owned.a_driver1 = true
PlayerData.patch(p2, "owned")
sched.advance(0.1)
check(steps(p2) == "6", "hiring the first driver logs step 6 (got %s)", steps(p2))
leave(p2)

-- an old save from before the funnel: only new progress
local old = save({ lifetimeCash = 900, stats = { laps = 12, playSeconds = 600, cleanLaps = 3 }, owned = { v_RustyBike = true } })
local p3 = join(old)
plotOf[p3] = {}
Plots.Claimed._fire({}, p3)
PlayerData.patch(p3, "owned")
sched.advance(0.1)
check(steps(p3) == "", "an old save logs nothing it already did (got %s)", steps(p3))
old.race.finishes = 1
PlayerData.patch(p3, "race")
sched.advance(0.1)
check(steps(p3) == "5", "an old save logs its first Grand Prix finish (got %s)", steps(p3))
leave(p3)

-- a team claimed while the save loads (before the seed): an old save still logs nothing
local early = save({ lifetimeCash = 50, stats = { laps = 1, playSeconds = 60, cleanLaps = 0 } })
nextId += 1
local p4 = { UserId = nextId, Name = "P4", Parent = {}, attrs = {} }
function p4:SetAttribute(k, v)
	self.attrs[k] = v
end
plotOf[p4] = {}
Plots.Claimed._fire({}, p4)
nextProfile = { userId = nextId, player = p4, data = early, released = false }
players.PlayerAdded._fire(p4)
sched.advance(0.1)
check(steps(p4) == "", "an early claim on an old save logs nothing (got %s)", steps(p4))
leave(p4)

-- adminTested saves: nothing at all
local adminSave = save({ adminTested = true })
local p5 = join(adminSave)
PlayerData.addCash(p5, 50, "GrandPrix")
PlayerData.logEvent(p5, "NewSeason", 2, "Cash")
plotOf[p5] = {}
Plots.Claimed._fire({}, p5)
sched.advance(61)
check(#of("LogOnboardingFunnelStepEvent", p5) + #of("LogEconomyEvent", p5) + #of("LogCustomEvent", p5) == 0, "an adminTested save is never logged")
leave(p5)

-- a failing AnalyticsService call is caught
local p6 = join(save())
failNext = true
PlayerData.addCash(p6, 10, "DailyReward")
check(#warnings > 0 and string.find(warnings[#warnings], "AnalyticsService is down") ~= nil, "a failing call warns")
PlayerData.addCash(p6, 10, "DailyReward")
check(#of("LogEconomyEvent", p6) == 1, "and the next call still goes out")
leave(p6)

-- Studio: nothing sent without AnalyticsDebug
local studioCalls = 0
local studioService = setmetatable({}, {
	__index = function()
		return function()
			studioCalls += 1
		end
	end,
})
local fakePD = SvcLoad.fakePlayerData(sched, { cash = 0, adminTested = false, owned = {}, rebirths = 0, lifetimeCash = 0, stats = { laps = 0, playSeconds = 0 }, race = { finishes = 0 } })
local hooks = nil
function fakePD.setAnalytics(h)
	hooks = h
end
local StudioAnalytics = SvcLoad.load(analyticsSource, "Analytics", {
	sched = sched,
	stubs = { ["Shared.Config.Catalog"] = Catalog, ["Services.PlayerData"] = fakePD, ["Services.Plots"] = Plots },
	services = {
		Players = players,
		AnalyticsService = studioService,
		RunService = {
			IsStudio = function()
				return true
			end,
		},
	},
	quiet = true,
})
StudioAnalytics.init()
local sp = { UserId = 1 }
fakePD.join(sp)
if hooks then
	hooks.cash(sp, "Source", 10, 10, "GrandPrix")
	hooks.event(sp, "NewSeason", 2, "Cash")
end
check(studioCalls == 0, "Studio sends nothing without AnalyticsDebug (got %d)", studioCalls)

check(#sched.errors == 0, "no task errors (%d)", #sched.errors)
C.finish()
