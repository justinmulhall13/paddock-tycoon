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
-- the final season (no credit, income cash instead); the Celebrate send after a granted product.
-- Game passes (refreshPasses): an owner's passes applied after the check, a 0 id never sent; a
-- check failing twice leaves the pass unknown (not false) and passesChecked false, and is retried
-- until it answers (stopping once it does or the player leaves); an income pack replayed on join
-- waits for the check (2x Cash counts), or pays without it after the wait; a purchase during a
-- slow check is not taken away and celebrates; a faked purchase signal grants nothing, a purchase
-- whose ownership answer lags still unlocks; DevAllPasses only in Studio. Errors (exit status
-- 1) on any failure.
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
local function passOf(key)
	for _, q in TestShop.Passes do
		if q.key == key then
			return q
		end
	end
	error("no pass " .. key)
end
local function passId(key)
	return passOf(key).id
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

-- income counts 2x Cash, as the real incomeRate does (so a pack paid before the pass check shows)
function PD.incomeSeconds(player, seconds, minimum)
	local s = PD.sessions[player]
	local mult = if s and s.passes.CashX2 == true then 2 else 1
	return math.max(minimum or 0, PD.rate * mult * seconds)
end

local saves = { ok = true, calls = 0 }
local streakSaves = 0
local byUserId = {}
local plots = {}
-- game-pass ownership: owned[userId][passId]; failing[userId] = true (every pass) or { [passId] = true }
-- throws; delay makes each check yield that long; calls lists the pass ids asked about
local passMarket = { owned = {}, failing = {}, delay = 0, calls = {} }
-- (the answer is what was true when the check was asked: a slow check can answer stale)
local function ownsPassAsync(_, userId, passId)
	table.insert(passMarket.calls, passId)
	local f = passMarket.failing[userId]
	local fails = f == true or (type(f) == "table" and f[passId])
	local answer = (passMarket.owned[userId] or {})[passId] == true
	if passMarket.delay > 0 then
		sched.task.wait(passMarket.delay)
	end
	if fails then
		error("HTTP 503 (Service Unavailable)")
	end
	return answer
end
local market = {
	PromptGamePassPurchaseFinished = SvcLoad.signal(sched),
	UserOwnsGamePassAsync = ownsPassAsync,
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
local monetizationOpts = {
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
}
local Monetization, monetizationEnv = SvcLoad.load(monetizationSource, "Monetization", monetizationOpts)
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
		PD.join(p, data).passesChecked = true -- (the pass cases below join with it false)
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

-- every Robux product that grants with a thank-you also gets the celebration (product key)
do
	local p = newPlayer({ cash = 0 })
	check(process(receipt(p, "Boost15")) == GRANTED, "celebrate: not granted")
	local c = net.of("Celebrate", p)
	check(#c == 1 and c[1].args[1] == "Purchase" and c[1].args[2] == "Boost15", "celebrate: %d Celebrate sends for a product", #c)
	-- a replay of a recorded receipt does not celebrate again
	local info = receipt(p, "RaceDay", "celebrate-dup")
	process(info)
	process(table.clone(info))
	check(#net.of("Celebrate", p) == 2, "celebrate: a replayed receipt celebrated again")
end

------------------------------------------------------------------------------------------------
-- Game passes: the ownership check on join (refreshPasses), purchases and DevAllPasses

-- joins like PlayerData: passes {} and passesChecked false, then Loaded fires
local function joinChecked(data)
	local p = newPlayer(nil, false)
	local s = PD.join(p, data)
	s.passesChecked = false
	PD.Loaded._fire(p, s)
	return p, s
end

-- an owner's passes are applied after the check; a 0 id is never sent to MarketplaceService
do
	local turbo = passOf("TurboShoes")
	local realTurbo = turbo.id
	turbo.id = 0
	passMarket.calls = {}
	local userId = 100 + n + 1
	passMarket.owned[userId] = { [passId("CashX2")] = true, [passId("FlyingCar")] = true, [realTurbo] = true }
	local p, s = joinChecked({ cash = 0 })
	check(p.UserId == userId, "owner: test setup")
	sched.advance(1)
	check(s.passesChecked == true, "owner: passesChecked not set")
	check(s.passes.CashX2 == true and s.passes.FlyingCar == true, "owner: owned passes not applied")
	check(s.passes.VIP == false and s.passes.Hypercar == false, "owner: unowned passes not false")
	check(s.passes.TurboShoes == false, "owner: a pass with id 0 counted as owned")
	local sentZero = false
	for _, id in passMarket.calls do
		if id == 0 then
			sentZero = true
		end
	end
	check(not sentZero, "owner: a 0 pass id was sent to UserOwnsGamePassAsync")
	turbo.id = realTurbo
end

-- both attempts failing: the pass stays unknown (not false), passesChecked stays false, and the
-- check is retried until it answers; passes that did answer are applied at once
do
	local userId = 100 + n + 1
	passMarket.owned[userId] = { [passId("CashX2")] = true, [passId("FlyingCar")] = true }
	passMarket.failing[userId] = { [passId("CashX2")] = true }
	local p, s = joinChecked({ cash = 0 })
	check(p.UserId == userId, "failing: test setup")
	sched.advance(5)
	check(s.passesChecked ~= true, "failing: passesChecked set although a check failed")
	check(s.passes.CashX2 == nil, "failing: a failed check set the pass to %s", tostring(s.passes.CashX2))
	check(s.passes.FlyingCar == true, "failing: the passes that answered were not applied")
	-- a whole outage, then MarketplaceService comes back
	passMarket.failing[userId] = true
	sched.advance(30)
	check(s.passesChecked ~= true and s.passes.CashX2 == nil, "failing: outage set the pass")
	check(s.passes.FlyingCar == true, "failing: a retry during the outage took a known pass away")
	passMarket.failing[userId] = nil
	sched.advance(130)
	check(s.passesChecked == true, "failing: not retried after MarketplaceService came back")
	check(s.passes.CashX2 == true, "failing: the retry did not apply the pass")
	-- the retry loop has stopped: no more checks
	local calls = #passMarket.calls
	sched.advance(300)
	check(#passMarket.calls == calls, "failing: kept checking after every pass answered")
	-- a player who leaves while failing: the retry loop ends
	passMarket.failing[100 + n + 1] = true
	local q, _ = joinChecked({ cash = 0 })
	sched.advance(5)
	PD.sessions[q] = nil
	sched.advance(3) -- (the check in flight stops at the next pass)
	passMarket.failing[q.UserId] = nil
	calls = #passMarket.calls
	sched.advance(300)
	check(#passMarket.calls == calls, "failing: kept checking after the player left")
end

-- an income pack replayed on join waits for the pass check, so 2x Cash counts
do
	local userId = 100 + n + 1
	passMarket.owned[userId] = { [passId("CashX2")] = true }
	passMarket.delay = 3
	local p, s = joinChecked({ cash = 0 })
	check(p.UserId == userId, "replay: test setup")
	local h = sched.start(processReceipt, receipt(p, "Income10"))
	sched.advance(120)
	passMarket.delay = 0
	check(h.done and h.result[1] == GRANTED, "replay: not granted")
	check(s.passes.CashX2 == true and s.data.cash == PD.rate * 2 * 600, "replay: paid %s, want %s (2x Cash)", tostring(s.data.cash), tostring(PD.rate * 2 * 600))
	-- a check that keeps failing: paid after the wait, without the multiplier
	local qId = 100 + n + 1
	passMarket.owned[qId] = { [passId("CashX2")] = true }
	passMarket.failing[qId] = true
	local q, t = joinChecked({ cash = 0 })
	check(q.UserId == qId, "replay outage: test setup")
	local h2 = sched.start(processReceipt, receipt(q, "Income10"))
	sched.advance(29)
	check(not h2.done, "replay: did not wait for the pass check")
	sched.advance(5)
	check(h2.done and h2.result[1] == GRANTED and t.data.cash == PD.rate * 600, "replay outage: cash %s", tostring(t.data.cash))
	PD.sessions[q] = nil
	passMarket.failing[q.UserId] = nil
	sched.advance(120)
end

-- a purchase during a slow check is not taken away when the check answers "not owned"; it celebrates
do
	passMarket.delay = 3
	local p, s = joinChecked({ cash = 0 })
	sched.advance(1)
	passMarket.owned[p.UserId] = { [passId("FlyingCar")] = true } -- the real purchase
	market.PromptGamePassPurchaseFinished._fire(p, passId("FlyingCar"), true)
	sched.advance(4) -- the ownership check confirming it
	check(s.passes.FlyingCar == true, "bought here: purchase not applied")
	sched.advance(60)
	passMarket.delay = 0
	check(s.passesChecked == true, "bought here: check not done")
	check(s.passes.FlyingCar == true, "bought here: the slow check took the pass away")
	local c = net.of("Celebrate", p)
	check(#c == 1 and c[1].args[1] == "Purchase" and c[1].args[2] == "FlyingCar", "bought here: %d Celebrate sends", #c)
	-- a cancelled prompt grants nothing
	market.PromptGamePassPurchaseFinished._fire(p, passId("VIP"), false)
	check(s.passes.VIP == false, "cancelled prompt: VIP granted")
end

-- a faked purchase-finished signal (wasPurchased true, nothing bought) grants nothing, even after
-- the session's checks; a real purchase whose ownership answer lags a few seconds still unlocks
do
	local p, s = joinChecked({ cash = 0 })
	sched.advance(1)
	check(s.passesChecked == true and s.passes.CashX2 == false, "forged: test setup")
	local calls0 = #passMarket.calls
	market.PromptGamePassPurchaseFinished._fire(p, passId("CashX2"), true)
	market.PromptGamePassPurchaseFinished._fire(p, passId("VIP"), true)
	for _ = 1, 20 do -- a spammed signal asks no more than one confirmation per pass
		market.PromptGamePassPurchaseFinished._fire(p, passId("VIP"), true)
	end
	sched.advance(90)
	check(s.passes.CashX2 == false and s.passes.VIP == false, "forged: an unpaid pass was granted (CashX2 %s, VIP %s)", tostring(s.passes.CashX2), tostring(s.passes.VIP))
	check(#net.of("Celebrate", p) == 0, "forged: celebrated an unpaid pass")
	local asked = #passMarket.calls - calls0
	check(asked > 0 and asked <= 2 * 8, "forged: %d ownership checks for two faked passes", asked)
	-- the same player now really buys VIP, and the ownership answer shows it only 4 s later
	market.PromptGamePassPurchaseFinished._fire(p, passId("VIP"), true)
	sched.advance(2)
	check(s.passes.VIP == false, "lagging: granted before ownership was confirmed")
	passMarket.owned[p.UserId] = { [passId("VIP")] = true }
	sched.advance(10)
	check(s.passes.VIP == true and s.passes.CashX2 == false, "lagging: a confirmed purchase was not applied (VIP %s)", tostring(s.passes.VIP))
	local c = net.of("Celebrate", p)
	check(#c == 1 and c[1].args[2] == "VIP", "lagging: %d Celebrate sends", #c)
	-- a later check never takes the confirmed pass away
	sched.advance(60)
	check(s.passes.VIP == true, "lagging: the pass was taken away")
end

-- DevAllPasses only counts in Studio
do
	monetizationEnv.workspace:SetAttribute("DevAllPasses", true)
	local _, s = joinChecked({ cash = 0 })
	sched.advance(1)
	check(s.passesChecked == true and s.passes.CashX2 == false and s.passes.FlyingCar == false, "DevAllPasses: counted outside Studio")
	monetizationEnv.workspace:SetAttribute("DevAllPasses", nil)

	local studioPD = SvcLoad.fakePlayerData(sched, { cash = 0, receipts = {} })
	local studioMarket = { PromptGamePassPurchaseFinished = SvcLoad.signal(sched), UserOwnsGamePassAsync = ownsPassAsync }
	local opts = table.clone(monetizationOpts)
	opts.services = {
		MarketplaceService = studioMarket,
		Players = players,
		RunService = {
			IsStudio = function()
				return true
			end,
			IsServer = function()
				return true
			end,
		},
	}
	opts.stubs = table.clone(monetizationOpts.stubs)
	opts.stubs["Services.PlayerData"] = studioPD
	local StudioMonetization, studioEnv = SvcLoad.load(monetizationSource, "Monetization", opts)
	StudioMonetization.init()
	check(studioEnv.workspace:GetAttribute("DevAllPasses") == false, "DevAllPasses: toggle not shown in Studio")
	studioEnv.workspace:SetAttribute("DevAllPasses", true)
	local sp = { UserId = 777777, Name = "Studio", Parent = true }
	local ss = studioPD.join(sp, nil)
	ss.passesChecked = false
	passMarket.calls = {}
	studioPD.Loaded._fire(sp, ss)
	sched.advance(1)
	local all = true
	for _, q in TestShop.Passes do
		all = all and ss.passes[q.key] == true
	end
	check(ss.passesChecked == true and all, "DevAllPasses: not every pass owned in Studio")
	check(#passMarket.calls == 0, "DevAllPasses: still asked MarketplaceService")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
