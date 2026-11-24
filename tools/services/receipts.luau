--!nocheck
-- Robux receipts in Services/Monetization (ProcessReceipt): the REAL source, with the REAL
-- Purchases behind the Season Fee, the real Shop (given test ids), Progress and Format, and
-- stand-ins for MarketplaceService, Players, PlayerData, SaveStore, RewardService and Net.
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/receipts.luau -a "$(cat src/server/Services/Monetization.luau)" "$(cat src/server/Services/Purchases.luau)"
--
-- Checks the grant count and the ProductPurchaseDecision for: each product kind; the same
-- PurchaseId twice (granted once); a failed save (not acknowledged, and the retry does not grant
-- again); a receipt that arrives before the save has loaded (waits for it) or whose save never
-- loads; a player not in the server; an unknown product id (never acknowledged); a grant that
-- throws (nothing recorded, the retry grants once); the Season Fee with a complete plot (one New
-- Season, no credit), without one (one credit), and with every season left already covered or at
-- the final season (no credit, income cash instead). Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shop = require("../../src/shared/Config/Shop")
local Catalog = require("../../src/shared/Config/Catalog")
local Land = require("../../src/shared/Config/Land")
local Progress = require("../../src/shared/Config/Progress")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/receipts.luau -a "$(cat src/server/Services/Monetization.luau)" "$(cat src/server/Services/Purchases.luau)"'
local args = { ... }
local monetizationSource = SvcLoad.source(args[1], "Monetization", USAGE)
local purchasesSource = SvcLoad.source(args[2], "Purchases", USAGE)
local C = SvcLoad.checker("receipts")
local check = C.check

-- the shop with ids (the real one keeps 0 until the products are created after publishing)
local TestShop = table.clone(Shop)
TestShop.Passes, TestShop.Products, TestShop.ProductById, TestShop.ProductByKey = {}, {}, {}, {}
for i, p in Shop.Passes do
	local q = table.clone(p)
	q.id = 500 + i
	table.insert(TestShop.Passes, q)
end
for i, p in Shop.Products do
	local q = table.clone(p)
	q.id = 1000 + i
	table.insert(TestShop.Products, q)
	TestShop.ProductById[q.id] = q
	TestShop.ProductByKey[q.key] = q
end
local function productId(key)
	return assert(TestShop.ProductByKey[key], "no product " .. key).id
end

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	owned = {},
	rebirths = 0,
	seasonCredit = 0,
	raceBoosts = 0,
	boostSeconds = 0,
	receipts = {},
	daily = { streak = 0, lastDay = 0, saved = false },
})
-- PlayerData.wait as the real one: poll until the session exists, the player leaves or time is up
function PD.wait(player, timeout)
	local t0 = sched.os.clock()
	while player.Parent and not PD.sessions[player] and sched.os.clock() - t0 < (timeout or 60) do
		sched.task.wait(0.1)
	end
	return PD.sessions[player]
end

local saves = { ok = true, calls = 0 }
local streakSaves = 0
local byUserId = {}
local plots = {}
local market = {
	PromptGamePassPurchaseFinished = SvcLoad.signal(sched),
	UserOwnsGamePassAsync = function()
		return false
	end,
}
local players = {
	GetPlayerByUserId = function(_, id)
		return byUserId[id]
	end,
	GetPlayers = function()
		return {}
	end,
	PlayerRemoving = SvcLoad.signal(sched),
	PlayerAdded = SvcLoad.signal(sched),
}
local rewardStub = {
	check = function() end,
	saveStreak = function(player)
		streakSaves += 1
		local s = PD.get(player)
		if s then
			s.data.daily.saved = true
		end
	end,
}
local Purchases = SvcLoad.load(purchasesSource, "Purchases", {
	sched = sched,
	services = { Players = players },
	stubs = {
		["Shared.Config.Catalog"] = Catalog,
		["Shared.Config.Land"] = Land,
		["Shared.Config.Progress"] = Progress,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
		["Services.Plots"] = {
			of = function(p)
				return plots[p]
			end,
		},
		["Services.PlotBuild"] = { rebuild = function() end },
		["Services.RewardService"] = rewardStub,
	},
})
local Monetization = SvcLoad.load(monetizationSource, "Monetization", {
	sched = sched,
	quiet = true,
	services = { MarketplaceService = market, Players = players },
	stubs = {
		["Shared.Config.Shop"] = TestShop,
		["Shared.Config.Progress"] = Progress,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
		["Services.SaveStore"] = {
			save = function(_userId)
				saves.calls += 1
				return saves.ok
			end,
		},
		["Services.Purchases"] = Purchases,
		["Services.RewardService"] = rewardStub,
	},
})
Monetization.init()
local processReceipt = market.ProcessReceipt
assert(type(processReceipt) == "function", "Monetization.init did not set ProcessReceipt")

local n = 0
local function newPlayer(data, loaded)
	n += 1
	local p = { UserId = 100 + n, Name = "P" .. n, Parent = true }
	byUserId[p.UserId] = p
	plots[p] = { id = n }
	if loaded ~= false then
		PD.join(p, data)
	end
	return p
end
local purchaseSeq = 0
local function receipt(p, key, purchaseId)
	purchaseSeq += 1
	return {
		PlayerId = p.UserId,
		ProductId = if type(key) == "number" then key else productId(key),
		PurchaseId = purchaseId or ("purchase-" .. purchaseSeq),
		CurrencySpent = 1,
	}
end
local function process(info)
	return sched.run(processReceipt, info)
end
local GRANTED, LATER = "PurchaseGranted", "NotProcessedYet"
local function complete(rebirths)
	local owned = {}
	for _, it in Catalog.Items do
		if it.rebirth <= rebirths and not it.luxury then
			owned[it.id] = true
		end
	end
	return owned
end

-- every product kind grants what it says, records the receipt and saves before acknowledging
do
	local p = newPlayer({ cash = 0 })
	local d = PD.get(p).data
	local info = receipt(p, "Income10")
	local before = saves.calls
	check(process(info) == GRANTED, "Income10: not granted")
	check(d.cash == math.max(500, PD.rate * 600), "Income10: cash %d", d.cash)
	check(d.receipts[info.PurchaseId] ~= nil, "Income10: receipt not recorded")
	check(saves.calls == before + 1, "Income10: not saved before acknowledging")

	d.cash = 0
	check(process(receipt(p, "StarterPack")) == GRANTED, "StarterPack: not granted")
	check(d.cash == math.max(2500, PD.rate * 1800) and d.boostSeconds == 30 * 60, "StarterPack: cash %d, boost %d s", d.cash, d.boostSeconds)

	d.boostSeconds = 0
	check(process(receipt(p, "Boost15")) == GRANTED and d.boostSeconds == 15 * 60, "Boost15: boost %d s", d.boostSeconds)
	check(process(receipt(p, "RaceDay")) == GRANTED and d.raceBoosts == 1, "RaceDay: raceBoosts %d", d.raceBoosts)
	check(process(receipt(p, "StreakSave")) == GRANTED and d.daily.saved == true and streakSaves == 1, "StreakSave: streak not saved")
end

-- the same PurchaseId twice grants once
do
	local p = newPlayer({ cash = 0 })
	local d = PD.get(p).data
	local info = receipt(p, "RaceDay", "dup-1")
	check(process(info) == GRANTED, "duplicate: first not granted")
	check(process(table.clone(info)) == GRANTED, "duplicate: replay not acknowledged")
	check(d.raceBoosts == 1, "duplicate: granted %d times", d.raceBoosts)
end

-- a failed save is not acknowledged; the retry (save working again) does not grant again
do
	local p = newPlayer({ cash = 0 })
	local d = PD.get(p).data
	local info = receipt(p, "RaceDay", "savefail-1")
	saves.ok = false
	check(process(info) == LATER, "save failure: acknowledged anyway")
	check(d.raceBoosts == 1 and d.receipts["savefail-1"] ~= nil, "save failure: grant not kept with its receipt")
	check(process(info) == LATER and d.raceBoosts == 1, "save failure: second try granted again")
	saves.ok = true
	check(process(info) == GRANTED, "save failure: retry not acknowledged")
	check(d.raceBoosts == 1, "save failure: retry granted again (%d)", d.raceBoosts)
end

-- a receipt that arrives before the save has loaded waits for it
do
	local p = newPlayer(nil, false)
	local info = receipt(p, "RaceDay")
	local h = sched.start(processReceipt, info)
	sched.advance(5)
	check(not h.done, "late save: answered before the save loaded")
	PD.join(p, nil)
	sched.advance(1)
	check(h.done and h.result[1] == GRANTED, "late save: not granted once loaded")
	check(PD.get(p).data.raceBoosts == 1, "late save: raceBoosts %d", PD.get(p).data.raceBoosts)
	-- a save that never loads: not acknowledged, nothing granted
	local q = newPlayer(nil, false)
	local h2 = sched.start(processReceipt, receipt(q, "RaceDay"))
	sched.advance(61)
	check(h2.done and h2.result[1] == LATER, "never loaded: acknowledged")
	-- left the game: not acknowledged (retried when they are back)
	local gone = { UserId = 9999, Parent = true }
	check(process(receipt(gone, "RaceDay")) == LATER, "player not in the server: acknowledged")
end

-- an unknown product id and a malformed receipt are never acknowledged
do
	local p = newPlayer({ cash = 0 })
	local before = saves.calls
	local info = receipt(p, 424242)
	check(process(info) == LATER, "unknown product: acknowledged")
	check(PD.get(p).data.receipts[info.PurchaseId] == nil and saves.calls == before, "unknown product: recorded or saved")
	check(process({ PlayerId = p.UserId, ProductId = productId("RaceDay") }) == LATER, "receipt without a PurchaseId: acknowledged")
	check(PD.get(p).data.raceBoosts == 0, "malformed receipt: granted")
end

-- a grant that throws records nothing; the retry grants once
do
	local p = newPlayer({ cash = 0 })
	local d = PD.get(p).data
	local realAddBoost = PD.addBoost
	PD.addBoost = function()
		error("boom")
	end
	local info = receipt(p, "Boost60", "throws-1")
	check(process(info) == LATER, "throwing grant: acknowledged")
	check(d.receipts["throws-1"] == nil, "throwing grant: receipt recorded")
	PD.addBoost = realAddBoost
	check(process(info) == GRANTED and d.boostSeconds == 60 * 60, "throwing grant: retry boost %d s", d.boostSeconds)
	check(process(info) == GRANTED and d.boostSeconds == 60 * 60, "throwing grant: replay granted again")
end

-- the Season Fee: with a complete plot it starts the New Season once (no credit); without, one credit
do
	local p = newPlayer({ cash = 777, owned = complete(0) })
	local d = PD.get(p).data
	local info = receipt(p, "SeasonFee", "season-1")
	check(process(info) == GRANTED, "SeasonFee complete: not granted")
	check(d.rebirths == 1 and d.seasonCredit == 0 and d.cash == 0 and next(d.owned) == nil, "SeasonFee complete: rebirths %d credit %d cash %d", d.rebirths, d.seasonCredit, d.cash)
	check(#PD.spent == 0, "SeasonFee complete: the fee was also charged in cash")
	check(process(info) == GRANTED and d.rebirths == 1 and d.seasonCredit == 0, "SeasonFee complete: replay ran another season")

	local q = newPlayer({ cash = 5, owned = {} })
	local e = PD.get(q).data
	check(process(receipt(q, "SeasonFee")) == GRANTED, "SeasonFee incomplete: not granted")
	check(e.seasonCredit == 1 and e.rebirths == 0 and e.cash == 5, "SeasonFee incomplete: credit %d rebirths %d", e.seasonCredit, e.rebirths)
end

-- the Season Fee when the credits held already cover every season left (or at the final season):
-- no dead credit, two hours of income instead
do
	local cap = Purchases.FINAL_REBIRTH
	local want = math.max(500, PD.rate * 120 * 60)
	local p = newPlayer({ cash = 0, owned = {}, rebirths = cap - 1, seasonCredit = 1 })
	local d = PD.get(p).data
	check(process(receipt(p, "SeasonFee")) == GRANTED, "SeasonFee covered: not granted")
	check(d.seasonCredit == 1 and d.rebirths == cap - 1 and d.cash == want, "SeasonFee covered: credit %d rebirths %d cash %s", d.seasonCredit, d.rebirths, tostring(d.cash))

	local q = newPlayer({ cash = 0, owned = complete(cap), rebirths = cap })
	local e = PD.get(q).data
	check(process(receipt(q, "SeasonFee")) == GRANTED, "SeasonFee final: not granted")
	check(e.seasonCredit == 0 and e.rebirths == cap and e.cash == want and next(e.owned) ~= nil, "SeasonFee final: credit %d rebirths %d cash %s", e.seasonCredit, e.rebirths, tostring(e.cash))

	local r = newPlayer({ cash = 0, owned = {}, rebirths = cap - 2, seasonCredit = 1 })
	local f = PD.get(r).data
	check(process(receipt(r, "SeasonFee")) == GRANTED and f.seasonCredit == 2 and f.cash == 0, "SeasonFee one season left uncovered: credit %d", f.seasonCredit)
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
