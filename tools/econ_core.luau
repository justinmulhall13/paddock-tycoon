--!strict
-- Shared economy-sim core used by tools/sim.luau and tools/calibrate.luau.
local Tracks = require("../src/shared/Config/Tracks")
local Vehicles = require("../src/shared/Config/Vehicles")
local Catalog = require("../src/shared/Config/Catalog")
local Economy = require("../src/shared/Config/Economy")
local Races = require("../src/shared/Config/Races")
local LapTimes = require("../src/shared/Config/LapTimes")
local Progress = require("../src/shared/Config/Progress")

local Core = {}
Core.Tracks, Core.Vehicles, Core.Catalog, Core.Economy, Core.Races = Tracks, Vehicles, Catalog, Economy, Races
Core.PLAYER_EFFICIENCY = 0.82
Core.BUY_OVERHEAD = 4
Core.AVG_STREAK = 1.15

-- Grand Prix model. A typical player enters RACE_JOIN of the races (one every Races.INTERVAL)
-- once they own a vehicle and racing beats staying on the plot. While away they earn no plot lap
-- cash (the AI drivers keep earning). Finishing positions are spread evenly over the grid.
Core.RACE_JOIN = 0.5
Core.GP_LAP_LENGTH = 5000 -- studs, middle of the spec's 4,500-5,500 range
Core.RACE_OVERHEAD = 100 -- seconds per race spent walking over, on the grid and on results
Core.RACE_GRID = Races.AI_FILL_TO -- typical field size (AI rivals fill small grids)
Core.RACE_FASTEST_LAP_CHANCE = 1 / Races.AI_FILL_TO

local function v(x, z)
	return { x = x, z = z }
end
local function sub(a, b)
	return v(a.x - b.x, a.z - b.z)
end
local function add(a, b)
	return v(a.x + b.x, a.z + b.z)
end
local function mul(a, s)
	return v(a.x * s, a.z * s)
end
local function len(a)
	return math.sqrt(a.x * a.x + a.z * a.z)
end
local function catmull(p0, p1, p2, p3, u)
	local function tj(ti, a, b)
		return ti + math.sqrt(math.max(len(sub(b, a)), 1e-4))
	end
	local t0 = 0
	local t1 = tj(t0, p0, p1)
	local t2 = tj(t1, p1, p2)
	local t3 = tj(t2, p2, p3)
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
	for _, p in pts do
		table.insert(P, v(p[1], p[2]))
	end
	local n = #P
	local total, prev, first = 0, nil, nil
	for i = 1, n do
		local p0, p1, p2, p3 = P[((i - 2) % n) + 1], P[i], P[(i % n) + 1], P[((i + 1) % n) + 1]
		for s = 0, 31 do
			local q = catmull(p0, p1, p2, p3, s / 32)
			if prev then
				total += len(sub(q, prev))
			else
				first = q
			end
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
	if n >= 1e9 then
		return string.format("%.2fB", n / 1e9)
	end
	if n >= 1e6 then
		return string.format("%.2fM", n / 1e6)
	end
	if n >= 1e3 then
		return string.format("%.1fK", n / 1e3)
	end
	return string.format("%.0f", n)
end

-- `trophies` is the trophy count (each adds Economy.TROPHY_BONUS bonus points, as
-- PlayerData.refresh does). tools/sim.luau and tools/calibrate.luau leave it at 0, the baseline
-- the prices were tuned on; tools/sim_players.luau counts them.
function Core.newState()
	return { cash = 0, owned = {}, rebirths = 0, t = 0, trophies = 0 }
end

function Core.effective(state)
	local walk, tier, ai = Progress.BASE_WALK, 0, 0
	local bestV = nil
	for id in state.owned do
		local e = Catalog.ById[id].effects
		if e.walkSpeed and e.walkSpeed > walk then
			walk = e.walkSpeed
		end
		if e.trackTier and e.trackTier > tier then
			tier = e.trackTier
		end
		if e.aiDrivers and e.aiDrivers > ai then
			ai = e.aiDrivers
		end
	end
	for id in state.owned do
		local vid = Catalog.ById[id].effects.vehicle
		if vid then
			local veh = Vehicles.ById[vid]
			-- (flyers never lap the plot track: Progress.derive skips them the same way)
			if veh.minTrackTier <= tier and not veh.flying and (bestV == nil or veh.lapMult > bestV.lapMult) then
				bestV = veh
			end
		end
	end
	return walk, tier, ai, bestV
end

local function prize(rate, seconds, floor, mult)
	return math.max(floor * mult, rate * seconds * mult)
end

-- Expected cash for one race entered, at the in-game income rate `rate` (PlayerData.incomeRate).
function Core.racePrize(rate)
	local totalWeight, cash = 0, 0
	for _, e in Races.Events do
		local sum = 0
		for pos = 1, Core.RACE_GRID do
			if Races.PRIZE_SECONDS[pos] then
				sum += prize(rate, Races.PRIZE_SECONDS[pos], Races.PRIZE_FLOOR[pos], e.prizeMult)
			else
				sum += prize(rate, Races.PRIZE_FINISHER.seconds, Races.PRIZE_FINISHER.floor, e.prizeMult)
			end
		end
		-- the fastest-lap bonus is not scaled by the event (RaceService payout: incomeSeconds(p,
		-- FASTEST_LAP_BONUS.seconds, .floor) after the position prize)
		local fl = Races.FASTEST_LAP_BONUS
		local perRace = sum / Core.RACE_GRID + Core.RACE_FASTEST_LAP_CHANCE * prize(rate, fl.seconds, fl.floor, 1)
		cash += e.weight * perRace
		totalWeight += e.weight
	end
	return cash / totalWeight
end

-- Expected seconds away from the plot for one race entered in vehicle `veh`.
function Core.raceSeconds(veh)
	local totalWeight, secs = 0, 0
	for _, e in Races.Events do
		local lap = LapTimes.GP[veh.id] or Core.GP_LAP_LENGTH / math.max(1, veh.vmax * veh.cornerFactor)
		local drive = e.laps * lap / Core.PLAYER_EFFICIENCY
		secs += e.weight * (math.min(drive, Races.MAX_DURATION) + Core.RACE_OVERHEAD)
		totalWeight += e.weight
	end
	return secs / totalWeight
end

-- Highest-vmax owned ground vehicle (VehicleService.fastestGround): races ignore the plot track tier.
function Core.raceVehicle(state)
	local best = nil
	for id in state.owned do
		local vid = Catalog.ById[id].effects.vehicle
		local veh = vid and Vehicles.ById[vid]
		if veh and not veh.flying and (best == nil or veh.vmax > best.vmax) then
			best = veh
		end
	end
	return best
end

-- returns total $/s, player $/s, ai $/s, lap cash, lap time, race $/s (net of plot time lost)
function Core.incomeRate(state)
	local walk, tier, ai, bestV = Core.effective(state)
	local track = Tracks.byTier(tier)
	local bonus = Economy.bonusPct(Economy.bonusFromOwned(Catalog, state.owned, state.trophies or 0))
	local gm = Economy.rebirthMult(state.rebirths, Catalog.REBIRTH_MULT_STEP)
	-- foot laps are sprinted once Running Shoes unlock it (holding a key costs nothing)
	local footSpeed = Progress.runSpeed(walk, Progress.canSprint(state.owned), true)
	local footTime = Progress.footLapTime(footSpeed, tier)
	local footCash = Economy.lapCash(track.lapBase, 1, bonus, gm, Core.AVG_STREAK)
	local best = footCash / footTime
	local lapT, lapC = footTime, footCash
	if bestV then
		local vt = Progress.lapTime(bestV.id, tier)
		local vc = Economy.lapCash(track.lapBase, bestV.lapMult, bonus, gm, Core.AVG_STREAK)
		if vc / vt > best then
			best, lapT, lapC = vc / vt, vt, vc
		end
	end
	local aiRate = 0
	if ai > 0 then
		local aiCash = Economy.lapCash(track.lapBase, bestV and bestV.lapMult or 1, bonus, gm, 1) * Economy.AI_SHARE
		aiRate = math.min(Economy.MAX_AI_DRIVERS, ai) * aiCash / (lapT * Economy.AI_LAP_SLOWDOWN)
	end
	local playerRate = best * Core.PLAYER_EFFICIENCY
	local raceRate = 0
	local raceV = Core.raceVehicle(state)
	if raceV then
		-- prizes scale off the in-game estimate (Progress.incomeRate: no streak, no efficiency)
		local gain = Core.racePrize(best / Core.AVG_STREAK + aiRate)
		local loss = Core.raceSeconds(raceV) * playerRate
		if gain > loss then
			raceRate = Core.RACE_JOIN * (gain - loss) / Races.INTERVAL
		end
	end
	return playerRate + aiRate + raceRate, best, aiRate, lapC, lapT, raceRate
end

function Core.available(state, it)
	if state.owned[it.id] or it.luxury then
		return false -- (a luxury item, the Sky Shuttle, is out of reach on purpose: never bought)
	end
	if it.rebirth > state.rebirths then
		return false
	end
	for _, r in it.requires do
		if not state.owned[r] then
			return false
		end
	end
	return true
end

return Core
