--!strict
-- Price calibrator. Run: luau tools/calibrate.luau   (from the repo root)
-- Walks the catalog in order and prices each item so a typical player reaches the anchor
-- milestones below (cumulative seconds into season 1). Prints "id price" lines that
-- tools/apply_prices.py writes back into Config/Catalog.luau. Validate with tools/sim.luau.
local Core = require("./econ_core")
local Catalog = Core.Catalog

local ANCHORS = { -- item id -> cumulative seconds in season 1
	{ "t_junk", 20 },
	{ "v_RustyBike", 150 },
	{ "v_RoadBike", 330 },
	{ "v_RentalKart", 600 },
	{ "t_kart", 720 },
	{ "a_driver1", 1200 },
	{ "t_club", 1800 },
	{ "v_F4", 2000 },
	{ "t_national", 2900 },
	{ "v_F2", 3350 },
	{ "t_gp", 3900 },
	{ "v_F1", 4100 },
	{ "t_crew", 5400 },
}
-- Rebirth-gated items: seconds of that season's end-of-run income each one costs.
local GATED_SECONDS = 170
local REBIRTH_WAIT_SECONDS = 150 -- the "New Season" fee, in seconds of end-of-season income

local MANTISSAS = { 10, 11, 12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 25, 27, 30, 33, 35, 38, 40, 45, 50, 55, 60, 65, 70, 75, 80, 85, 90, 95 }
local function nice(x: number): number
	if x < 20 then return math.max(5, math.floor(x + 0.5)) end
	if x < 100 then return math.floor(x / 5 + 0.5) * 5 end
	local e = 10 ^ (math.floor(math.log10(x)) - 1)
	local m = x / e
	local best = MANTISSAS[1]
	for _, c in MANTISSAS do
		if math.abs(c - m) < math.abs(best - m) then best = c end
	end
	if math.abs(100 - m) < math.abs(best - m) then best = 100 end
	return best * e
end

-- index anchors by catalog order
local anchorAt = {}
for _, a in ANCHORS do
	local it = Catalog.ById[a[1]]
	assert(it and it.rebirth == 0, "bad anchor " .. a[1])
	anchorAt[it.order] = a[2]
end

local season = {}
for _, it in Catalog.Items do
	if it.rebirth == 0 and not it.luxury then table.insert(season, it) end
end

-- target cumulative time per season item: linear between anchors
local target = {}
local lastIdx, lastT = 0, 0
for i, it in season do
	if anchorAt[it.order] then
		local t = anchorAt[it.order]
		for j = lastIdx + 1, i do
			target[j] = lastT + (t - lastT) * (j - lastIdx) / (i - lastIdx)
		end
		lastIdx, lastT = i, t
	end
end
assert(lastIdx == #season, "last season item must be an anchor")

local state = Core.newState()
local prices = {}
local prevPrice = 0
for i, it in season do
	local rate = Core.incomeRate(state)
	local gap = math.max(6, target[i] - state.t - Core.BUY_OVERHEAD)
	local p = nice(math.max(rate * gap, prevPrice * 1.04))
	if p <= prevPrice then p = nice(prevPrice * 1.08) end
	prices[it.id] = p
	prevPrice = p
	state.t += p / rate + Core.BUY_OVERHEAD
	state.owned[it.id] = true
end
local endRate = Core.incomeRate(state)
print("#", ("season 1 projected %s, end income $%s/s\n"):format(Core.fmt(state.t), Core.money(endRate)))

-- gated items: priced off the end-of-season rate at the rebirth count that unlocks them
for r = 1, Catalog.MAX_GATED_REBIRTH do
	local st = Core.newState()
	for _, it in Catalog.Items do
		if it.rebirth < r then st.owned[it.id] = true end
	end
	st.rebirths = r
	local prev = 0
	for _, it in Catalog.Items do
		if it.rebirth == r then
			local rate = Core.incomeRate(st)
			local p = nice(math.max(rate * GATED_SECONDS, prev * 1.1))
			prices[it.id] = p
			prev = p
			st.owned[it.id] = true
		end
	end
end
for _, it in Catalog.Items do
	print(it.id, prices[it.id])
end
print("REBIRTH_CASH_BASE", nice(endRate * REBIRTH_WAIT_SECONDS))
