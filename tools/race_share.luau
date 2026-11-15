--!strict
-- Prints how much of a typical player's income comes from Grand Prix races at each season-1
-- milestone (tools/econ_core model). Run: luau tools/race_share.luau
local Core = require("./econ_core")
local Catalog = Core.Catalog
local state = Core.newState()
local marks = { v_RentalKart = true, a_driver1 = true, v_F4 = true, v_F2 = true, v_F1 = true, t_crew = true }
for _, it in Catalog.Items do
	if it.rebirth == 0 then
		state.owned[it.id] = true
		if marks[it.id] then
			local total, best, ai, _, lapT, race = Core.incomeRate(state)
			local plot = total - ai - race
			print(("%-14s total $%-8s plot %3.0f%%  ai %3.0f%%  races %3.0f%%  (plot lap %.1fs, race $/s %s)"):format(
				it.id, Core.money(total), 100 * plot / total, 100 * ai / total, 100 * race / total, lapT, Core.money(race)))
			local _ = best
		end
	end
end
