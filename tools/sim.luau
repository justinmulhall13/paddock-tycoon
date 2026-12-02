--!strict
-- Economy simulator. Run: luau tools/sim.luau [-a -v]   (from the repo root; -a passes -v to the script)
-- Greedy player: always buys the cheapest available item, laps continuously in the best vehicle
-- allowed on the current track, and earns AI-driver income as it comes in. Prints milestone timings.
local Core = require("./econ_core")
local Catalog, Tracks = Core.Catalog, Core.Tracks
local VERBOSE = (...) == "-v"

for _, t in Tracks.Tiers do
	print(("track %-18s length %5.0f studs (config approx %d)"):format(t.name, Core.lengths[t.tier], t.approxLength))
end

local state = Core.newState()
local function mark(name)
	print(("  >> %-30s at %s"):format(name, Core.fmt(state.t)))
end

local function runSeason()
	while true do
		local nextItem = nil
		for _, it in Catalog.Items do
			if Core.available(state, it) and (nextItem == nil or it.price < nextItem.price) then nextItem = it end
		end
		if not nextItem then break end
		local rate, _, aiRate, lapC, lapT = Core.incomeRate(state)
		local wait = math.max(0, nextItem.price - state.cash) / rate
		state.t += wait + Core.BUY_OVERHEAD
		state.cash = math.max(0, state.cash + wait * rate - nextItem.price)
		state.owned[nextItem.id] = true
		if VERBOSE then
			print(("%s R%d %-28s $%-7s wait %4.0fs  $%s/s (ai %s) lap $%s / %.1fs"):format(Core.fmt(state.t), state.rebirths,
				nextItem.name, Core.money(nextItem.price), wait, Core.money(rate), Core.money(aiRate), Core.money(lapC), lapT))
		end
		local e = nextItem.effects
		if nextItem.order == 1 or e.vehicle or e.trackTier or e.aiDrivers or e.land then
			mark(("R%d %s"):format(state.rebirths, nextItem.name))
		end
	end
end

for r = 0, Catalog.MAX_GATED_REBIRTH do
	local runStart = state.t
	runSeason()
	local rate = Core.incomeRate(state)
	print(("season R%d done at %s (season %s), income $%s/s"):format(r, Core.fmt(state.t), Core.fmt(state.t - runStart), Core.money(rate)))
	if r < Catalog.MAX_GATED_REBIRTH then
		local need = Catalog.REBIRTH_CASH_BASE * Catalog.REBIRTH_CASH_GROWTH ^ r
		local wait = math.max(0, need - state.cash) / rate
		state.t += wait
		print(("  New Season %d fee $%s, waited %s -> rebirth at %s"):format(r + 1, Core.money(need), Core.fmt(wait), Core.fmt(state.t)))
		state.cash, state.owned = 0, {}
		state.rebirths += 1
	end
end
print(("PLOT MAXED at %s (%.2f h)"):format(Core.fmt(state.t), state.t / 3600))
