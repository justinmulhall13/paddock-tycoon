--!nocheck
-- Cash purchases and the New Season in Services/Purchases: the REAL source with the real Catalog,
-- Land, Progress and Format, and stand-ins for PlayerData, Plots, PlotBuild, RewardService and Net.
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/purchases.luau -a "$(cat src/server/Services/Purchases.luau)"
--
-- Checks buy (bad id, still loading, no paddock, the throttle, too little cash with the right
-- message and no grant, the Sky Shuttle's price message, success, already owned, a missing
-- requirement, the "Plot complete!" note only on the completing buy and never pointing at a New
-- Season in the final one) and newSeason (incomplete plot, paying the fee, too
-- little cash, a season credit, a prepaid fee that leaves credits alone, the final-season cap),
-- checking cash, owned, rebirths and seasonCredit after each. Errors (exit status 1) on failure.
local SvcLoad = require("../lib/svcload")
local Catalog = require("../../src/shared/Config/Catalog")
local Land = require("../../src/shared/Config/Land")
local Progress = require("../../src/shared/Config/Progress")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/purchases.luau -a "$(cat src/server/Services/Purchases.luau)"'
local source = SvcLoad.source((...), "Purchases", USAGE)
local C = SvcLoad.checker("purchases")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { cash = 0, lifetimeCash = 0, owned = {}, rebirths = 0, seasonCredit = 0 })
local plots = {}
local rebuilds, rewardChecks = 0, 0
local Purchases = SvcLoad.load(source, "Purchases", {
	sched = sched,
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
		["Services.PlotBuild"] = {
			rebuild = function()
				rebuilds += 1
			end,
		},
		["Services.RewardService"] = {
			check = function()
				rewardChecks += 1
			end,
		},
	},
})
Purchases.init()
local hooks = 0
Purchases.onNewSeason(function()
	hooks += 1
end)

-- every item a complete plot needs at `rebirths` (no luxury)
local function complete(rebirths)
	local owned = {}
	for _, it in Catalog.Items do
		if it.rebirth <= rebirths and not it.luxury then
			owned[it.id] = true
		end
	end
	return owned
end

local n = 0
local function newPlayer(data, withPlot)
	n += 1
	local p = { UserId = n, Name = "P" .. n, Parent = true }
	PD.join(p, data)
	if withPlot ~= false then
		plots[p] = { id = n }
	end
	return p
end
local function buy(p, id)
	sched.advance(1) -- past the throttle
	return Purchases.buy(p, id)
end
local function notes(p)
	local out = {}
	for _, s in net.of("Notify", p) do
		table.insert(out, s.args[1])
	end
	return out
end

-- the cheapest item a new team can buy
local first = Progress.nextItems({}, 0)[1]
assert(first and first.price > 0, "no first item")

-- buy: refused requests
do
	local p = newPlayer({ cash = first.price - 1 })
	check(select(2, buy(p, 5)) == "Bad item", "buy: a non-string id was not refused")
	local ok, why = buy(p, first.id)
	check(not ok and why == ("Need %s more"):format(Format.cash(1)), "buy: short by $1 gave %s", tostring(why))
	check(not PD.get(p).data.owned[first.id] and PD.get(p).data.cash == first.price - 1, "buy: a failed buy changed owned or cash")
	local none = newPlayer({ cash = 1e12 }, false)
	check(select(2, buy(none, first.id)) == "Claim a paddock first", "buy: no paddock not refused")
	local ghost = { UserId = 999, Parent = true }
	plots[ghost] = { id = 999 }
	check(select(2, buy(ghost, first.id)) == "Still loading", "buy: no session not refused")
	check(select(2, buy(p, "no_such_item")) == "Unknown item", "buy: an unknown item not refused")
end

-- buy: success, the throttle, already owned, a missing requirement
do
	local p = newPlayer({ cash = first.price + 100 })
	local before = rebuilds
	local ok = buy(p, first.id)
	check(ok == true, "buy: affordable first item refused")
	local d = PD.get(p).data
	check(d.owned[first.id] == true and d.cash == 100, "buy: owned %s cash %s", tostring(d.owned[first.id]), tostring(d.cash))
	check(rebuilds == before + 1, "buy: the plot was not rebuilt")
	check(#net.of("Celebrate", p) == 1, "buy: no Purchase celebration")
	local again, why = Purchases.buy(p, first.id) -- at once: throttled before anything else
	check(not again and why == "Slow down", "buy: the throttle let a second buy through (%s)", tostring(why))
	check(select(2, buy(p, first.id)) == "Already owned", "buy: an owned item bought again")
	-- an item whose requirement is not owned
	local needy
	for _, it in Catalog.Items do
		if it.rebirth == 0 and #it.requires > 0 and not d.owned[it.requires[1]] and not it.luxury then
			needy = it
			break
		end
	end
	if needy then
		d.cash = needy.price * 2
		local ok2, why2 = buy(p, needy.id)
		check(not ok2 and string.sub(why2 or "", 1, 9) == "Requires ", "buy: %s bought without its requirement (%s)", needy.id, tostring(why2))
		check(d.cash == needy.price * 2, "buy: a refused buy took cash")
	end
end

-- buy: the luxury Sky Shuttle names its price instead of offering a cash pack
do
	local lux
	for _, it in Catalog.Items do
		if it.luxury then
			lux = it
		end
	end
	if lux then
		local p = newPlayer({ cash = 0, owned = complete(lux.rebirth), rebirths = lux.rebirth })
		local ok, why = buy(p, lux.id)
		check(not ok and why == ("The %s costs $%s"):format(lux.name, Format.commas(lux.price)), "buy: Sky Shuttle message %s", tostring(why))
		check(not PD.get(p).data.owned[lux.id], "buy: Sky Shuttle granted without cash")
	else
		check(false, "no luxury item in the catalog")
	end
end

-- buy: the last item of the plot says the plot is complete
do
	local owned = complete(0)
	local last
	for id in owned do
		local it = Catalog.ById[id]
		local trial = table.clone(owned)
		trial[id] = nil
		if Land.level(trial) == Land.level(owned) and Progress.available(trial, 0, id) and (last == nil or it.price > last.price) then
			last = it
		end
	end
	assert(last, "no buyable last item")
	owned[last.id] = nil
	local p = newPlayer({ cash = last.price, owned = owned })
	check(buy(p, last.id) == true, "buy: the last item was refused")
	local said = false
	for _, t in notes(p) do
		if string.find(t, "Plot complete!", 1, true) then
			said = true
		end
	end
	check(said, "buy: no Plot complete note after the last item")
	check(Progress.isComplete(PD.get(p).data.owned, 0), "buy: plot not complete after the last item")
end

-- after the plot is complete, the Sky Shuttle buy does not repeat the note (a New Season would
-- take the Shuttle away); in the final season the note does not point at a New Season
do
	local lux
	for _, it in Catalog.Items do
		if it.luxury then
			lux = it
		end
	end
	local function said(p, text)
		for _, t in notes(p) do
			if string.find(t, text, 1, true) then
				return true
			end
		end
		return false
	end
	local p = newPlayer({ cash = lux.price, owned = complete(lux.rebirth), rebirths = lux.rebirth })
	check(buy(p, lux.id) == true, "buy: Sky Shuttle refused with enough cash")
	check(not said(p, "Plot complete!"), "buy: the Sky Shuttle repeated the Plot complete note")

	local cap = Purchases.FINAL_REBIRTH
	check(cap == Catalog.MAX_GATED_REBIRTH + 6, "FINAL_REBIRTH %s", tostring(cap))
	local owned = complete(cap)
	local last
	for id in owned do
		local trial = table.clone(owned)
		trial[id] = nil
		if Land.level(trial) == Land.level(owned) and Progress.available(trial, cap, id) then
			last = Catalog.ById[id]
			break
		end
	end
	assert(last, "no buyable last item in the final season")
	owned[last.id] = nil
	local q = newPlayer({ cash = last.price, owned = owned, rebirths = cap })
	check(buy(q, last.id) == true, "buy: final-season last item refused")
	check(said(q, "Plot complete!") and not said(q, "New Season"), "buy: final-season note points at a New Season")
end

-- newSeason
local fee0 = Progress.seasonFee(0)
local function seasonCase(name, data, prepaid, want)
	local p = newPlayer(data)
	local spentBefore = #PD.spent
	local hooksBefore = hooks
	local ok, why = Purchases.newSeason(p, prepaid)
	sched.advance(1)
	local d = PD.get(p).data
	check(ok == want.ok, "%s: newSeason returned %s (%s)", name, tostring(ok), tostring(why))
	if want.why then
		check(why == want.why, "%s: message %s, wanted %s", name, tostring(why), want.why)
	end
	check(d.rebirths == want.rebirths, "%s: rebirths %d, wanted %d", name, d.rebirths, want.rebirths)
	check(d.cash == want.cash, "%s: cash %s, wanted %s", name, tostring(d.cash), tostring(want.cash))
	check(d.seasonCredit == want.credit, "%s: seasonCredit %d, wanted %d", name, d.seasonCredit, want.credit)
	check(#PD.spent - spentBefore == (want.charged and 1 or 0), "%s: charged %d times", name, #PD.spent - spentBefore)
	if want.charged then
		check(PD.spent[#PD.spent] == want.charged, "%s: charged %s, wanted %s", name, tostring(PD.spent[#PD.spent]), tostring(want.charged))
	end
	check(hooks - hooksBefore == (if ok then 1 else 0), "%s: season hooks ran %d times", name, hooks - hooksBefore)
	if ok then
		check(next(d.owned) == nil, "%s: owned not cleared", name)
	else
		check(next(d.owned) ~= nil or next(data.owned or {}) == nil, "%s: a refused season cleared owned", name)
	end
	return p
end

seasonCase("incomplete plot", { cash = fee0 * 2, owned = { [first.id] = true } }, false, { ok = false, why = "Finish every upgrade first", rebirths = 0, cash = fee0 * 2, credit = 0 })
seasonCase("pays the fee", { cash = fee0 + 10, owned = complete(0) }, false, { ok = true, rebirths = 1, cash = 0, credit = 0, charged = fee0 })
seasonCase("too little cash", { cash = fee0 - 5, owned = complete(0) }, false, { ok = false, why = ("Need %s more"):format(Format.cash(5)), rebirths = 0, cash = fee0 - 5, credit = 0 })
seasonCase("season credit", { cash = fee0 * 3, owned = complete(0), seasonCredit = 2 }, false, { ok = true, rebirths = 1, cash = 0, credit = 1 })
seasonCase("prepaid (Robux)", { cash = 50, owned = complete(0), seasonCredit = 1 }, true, { ok = true, rebirths = 1, cash = 0, credit = 1 })
seasonCase("prepaid, no credit", { cash = 0, owned = complete(0) }, true, { ok = true, rebirths = 1, cash = 0, credit = 0 })
local cap = Catalog.MAX_GATED_REBIRTH + 6
seasonCase("final season", { cash = 1e15, owned = complete(cap), rebirths = cap, seasonCredit = 1 }, false, { ok = false, why = "You've reached the final season", rebirths = cap, cash = 1e15, credit = 1 })
local feeLast = Progress.seasonFee(cap - 1)
seasonCase("last season allowed", { cash = feeLast, owned = complete(cap - 1), rebirths = cap - 1 }, false, { ok = true, rebirths = cap, cash = 0, credit = 0, charged = feeLast })
do
	local none = newPlayer({ cash = 1e15, owned = complete(0) }, false)
	check(select(2, Purchases.newSeason(none, true)) == "Claim a paddock first", "newSeason: no paddock not refused")
end

-- the client remotes: Buy is refused outright, NewSeason is never prepaid
do
	local ok, why = net.func("Buy").OnServerInvoke(newPlayer({ cash = 1e12 }), first.id)
	check(ok == false and type(why) == "string", "Buy remote: not refused")
	local p = newPlayer({ cash = 0, owned = complete(0) })
	local ok2 = net.func("NewSeason").OnServerInvoke(p)
	check(ok2 == false and PD.get(p).data.rebirths == 0, "NewSeason remote: a season without the fee")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
