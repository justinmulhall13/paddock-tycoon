--!strict
-- Shared economy-sim core used by tools/sim.luau and tools/calibrate.luau.
local Tracks = require("../src/shared/Config/Tracks")
local Vehicles = require("../src/shared/Config/Vehicles")
local Catalog = require("../src/shared/Config/Catalog")
local Economy = require("../src/shared/Config/Economy")

local Core = {}
Core.Tracks, Core.Vehicles, Core.Catalog, Core.Economy = Tracks, Vehicles, Catalog, Economy
Core.PLAYER_EFFICIENCY = 0.82
Core.BUY_OVERHEAD = 4
Core.DROP_SHARE = 0.06
Core.AVG_STREAK = 1.15

local function v(x, z) return { x = x, z = z } end
local function sub(a, b) return v(a.x - b.x, a.z - b.z) end
local function add(a, b) return v(a.x + b.x, a.z + b.z) end
local function mul(a, s) return v(a.x * s, a.z * s) end
local function len(a) return math.sqrt(a.x * a.x + a.z * a.z) end
local function catmull(p0, p1, p2, p3, u)
	local function tj(ti, a, b) return ti + math.sqrt(math.max(len(sub(b, a)), 1e-4)) end
	local t0 = 0; local t1 = tj(t0, p0, p1); local t2 = tj(t1, p1, p2); local t3 = tj(t2, p2, p3)
	local t = t1 + (t2 - t1) * u
	local a1 = add(mul(p0, (t1 - t) / (t1 - t0)), mul(p1, (t - t0) / (t1 - t0)))
	local a2 = add(mul(p1, (t2 - t) / (t2 - t1)), mul(p2, (t - t1) / (t2 - t1)))
	local a3 = add(mul(p2, (t3 - t) / (t3 - t2)), mul(p3, (t - t2) / (t3 - t2)))
	local b1 = add(mul(a1, (t2 - t) / (t2 - t0)), mul(a2, (t - t0) / (t2 - t0)))
	local b2 = add(mul(a2, (t3 - t) / (t3 - t1)), mul(a3, (t - t1) / (t3 - t1)))
	return add(mul(b1, (t2 - t) / (t2 - t1)), mul(b2, (t - t1) / (t2 - t1)))
end
function Core.trackLength(pts)
	local P = {}
	for _, p in pts do table.insert(P, v(p[1], p[2])) end
	local n = #P
	local total, prev, first = 0, nil, nil
	for i = 1, n do
		local p0, p1, p2, p3 = P[((i - 2) % n) + 1], P[i], P[(i % n) + 1], P[((i + 1) % n) + 1]
		for s = 0, 31 do
			local q = catmull(p0, p1, p2, p3, s / 32)
			if prev then total += len(sub(q, prev)) else first = q end
			prev = q
		end
	end
	return total + len(sub(first, prev))
end
Core.lengths = {}
for _, t in Tracks.Tiers do
	local P = Tracks.expand(t)
	local total = 0
	for i = 1, #P do
		local q = P[(i % #P) + 1]
		total += math.sqrt((q[1] - P[i][1]) ^ 2 + (q[2] - P[i][2]) ^ 2)
	end
	Core.lengths[t.tier] = total
end

function Core.fmt(sec)
	return string.format("%3d:%02d", sec // 60, math.floor(sec % 60))
end
function Core.money(n)
	if n >= 1e9 then return string.format("%.2fB", n / 1e9) end
	if n >= 1e6 then return string.format("%.2fM", n / 1e6) end
	if n >= 1e3 then return string.format("%.1fK", n / 1e3) end
	return string.format("%.0f", n)
end

function Core.newState()
	return { cash = 0, owned = {}, rebirths = 0, t = 0 }
end

function Core.effective(state)
	local walk, tier, ai = 16, 0, 0
	local bestV = nil
	for id in state.owned do
		local e = Catalog.ById[id].effects
		if e.walkSpeed and e.walkSpeed > walk then walk = e.walkSpeed end
		if e.trackTier and e.trackTier > tier then tier = e.trackTier end
		if e.aiDrivers and e.aiDrivers > ai then ai = e.aiDrivers end
	end
	for id in state.owned do
		local vid = Catalog.ById[id].effects.vehicle
		if vid then
			local veh = Vehicles.ById[vid]
			if veh.minTrackTier <= tier and (bestV == nil or veh.lapMult > bestV.lapMult) then bestV = veh end
		end
	end
	return walk, tier, ai, bestV
end

-- returns total $/s, player $/s, ai $/s, lap cash, lap time
function Core.incomeRate(state)
	local walk, tier, ai, bestV = Core.effective(state)
	local track = Tracks.byTier(tier)
	local length = Core.lengths[tier]
	local bonus = Economy.bonusPct(Economy.bonusFromOwned(Catalog, state.owned, 0))
	local gm = Economy.rebirthMult(state.rebirths, Catalog.REBIRTH_MULT_STEP)
	local footTime = Economy.lapTime(length, walk, Vehicles.FOOT_CORNER_FACTOR)
	local footCash = Economy.lapCash(track.lapBase, 1, bonus, gm, Core.AVG_STREAK)
	local best = footCash / footTime
	local lapT, lapC = footTime, footCash
	if bestV then
		local vt = Economy.lapTime(length, bestV.vmax, bestV.cornerFactor)
		local vc = Economy.lapCash(track.lapBase, bestV.lapMult, bonus, gm, Core.AVG_STREAK)
		if vc / vt > best then best, lapT, lapC = vc / vt, vt, vc end
	end
	local aiRate = 0
	if ai > 0 then
		local aiCash = Economy.lapCash(track.lapBase, bestV and bestV.lapMult or 1, bonus, gm, 1) * Economy.AI_SHARE
		aiRate = ai * aiCash / (lapT * Economy.AI_LAP_SLOWDOWN)
	end
	return best * Core.PLAYER_EFFICIENCY * (1 + Core.DROP_SHARE) + aiRate, best, aiRate, lapC, lapT
end

function Core.available(state, it)
	if state.owned[it.id] then return false end
	if it.rebirth > state.rebirths then return false end
	for _, r in it.requires do if not state.owned[r] then return false end end
	return true
end

return Core
