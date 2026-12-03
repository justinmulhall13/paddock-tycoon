--!strict
-- Derived progression state from a set of owned item ids. Pure Luau: shared by server, client
-- and tools/econ_core.luau, so the HUD, the server and the simulator always agree.
local Catalog = require("./Catalog")
local Vehicles = require("./Vehicles")
local Tracks = require("./Tracks")
local Economy = require("./Economy")
local LapTimes = require("./LapTimes")
local Shop = require("./Shop")
local Land = require("./Land")

local Progress = {}

export type Derived = {
	walkSpeed: number,
	trackTier: number,
	aiDrivers: number,
	facilityStage: number,
	vehicles: { string }, -- owned vehicle ids, ladder order
	bestVehicle: string?, -- highest-earning owned vehicle usable on the current track
	bonusPct: number,
	canSprint: boolean, -- Running Shoes owned: hold to sprint on foot
	land: number, -- Config/Land level owned (the fence and the wasteland follow it)
}

Progress.BASE_WALK = 16
-- Sprinting multiplies the walk speed once Running Shoes are owned. Round the Dirt Track's bends
-- the server caps a runner's speed (Track/FootPace), so even a Carbon Spikes sprint (33.8 studs/s)
-- laps the 300-stud oval in about 11.9 s on the centreline and 10.7 s on the quickest clean line,
-- against the Rusty Roadster's 9.4 s ideal lap; with its x1.25 laps the bike earns ~38 % more per
-- second than a Turbo Shoes sprint (tools/check_tracks.luau checks the pace). Every sprint stays well under the bikes'
-- top speeds (41 / 47). It still feels big: a Running Shoes sprint (25.7) beats walking in
-- Carbon Spikes (25).
Progress.SPRINT_MULT = 1.35
Progress.SPRINT_UNLOCK = "shoes1" -- Running Shoes

function Progress.canSprint(owned: { [string]: any }): boolean
	return owned[Progress.SPRINT_UNLOCK] ~= nil
end

-- Walk speed on foot (studs/s): the best shoes owned, times the Turbo Shoes pass. The server sets
-- this as Humanoid.WalkSpeed.
function Progress.walkSpeed(derived: Derived, turboShoes: boolean): number
	return derived.walkSpeed * (if turboShoes then Shop.TURBO_SHOES_MULT else 1)
end

-- Run speed for a walk speed: SPRINT_MULT faster while sprint is held, once it is unlocked. The
-- client sets it while sprinting (local only), so the server's foot lap checks use it too.
-- `cap` (studs/s) is the Dirt Track's cornering cap when one holds the runner back: the server
-- puts it on the Humanoid as the PACE_ATTR attribute (Services/Laps) and the client's sprint
-- (Controllers/Sprint) never runs faster than it, sprinting or walking.
Progress.PACE_ATTR = "PaceCap"
function Progress.runSpeed(walk: number, canSprint: boolean, sprinting: boolean, cap: number?): number
	local run = if canSprint and sprinting then walk * Progress.SPRINT_MULT else walk
	return if cap and cap > 0 then math.min(run, cap) else run
end

function Progress.derive(owned: { [string]: any }, trophyCount: number?): Derived
	local walk, tier, ai, stage = Progress.BASE_WALK, 0, 0, 0
	local vehicles = {}
	for id in owned do
		local it = Catalog.ById[id]
		if it then
			local e = it.effects
			if e.walkSpeed and e.walkSpeed > walk then
				walk = e.walkSpeed
			end
			if e.trackTier and e.trackTier > tier then
				tier = e.trackTier
			end
			if e.aiDrivers and e.aiDrivers > ai then
				ai = e.aiDrivers
			end
			if e.facilityStage and e.facilityStage > stage then
				stage = e.facilityStage
			end
			if e.vehicle then
				table.insert(vehicles, e.vehicle)
			end
		end
	end
	table.sort(vehicles, function(a, b)
		return Vehicles.ById[a].order < Vehicles.ById[b].order
	end)
	local best: string? = nil
	for _, vid in vehicles do
		local v = Vehicles.ById[vid]
		if v.minTrackTier <= tier and not v.flying and (best == nil or v.lapMult > Vehicles.ById[best].lapMult) then
			best = vid
		end
	end
	return {
		walkSpeed = walk,
		trackTier = tier,
		aiDrivers = ai,
		facilityStage = stage,
		vehicles = vehicles,
		bestVehicle = best,
		bonusPct = Economy.bonusPct(Economy.bonusFromOwned(Catalog, owned, trophyCount or 0)),
		canSprint = Progress.canSprint(owned),
		land = Land.level(owned),
	}
end

-- Owned, counting land a save from before land existed holds implicitly (its track tier and
-- annexes need it; Config/Land.level).
local function has(owned: { [string]: any }, id: string, landLevel: number): boolean
	if owned[id] then
		return true
	end
	local lt = Land.ById[id]
	return lt ~= nil and lt.level <= landLevel
end

-- Can this item be bought right now (ignoring cash)?
function Progress.available(owned: { [string]: any }, rebirths: number, itemId: string): (boolean, string?)
	local it = Catalog.ById[itemId]
	if not it then return false, "Unknown item" end
	local landLevel = Land.level(owned)
	if has(owned, itemId, landLevel) then return false, "Already owned" end
	if it.rebirth > rebirths then return false, ("Unlocks in Season %d"):format(it.rebirth + 1) end
	for _, r in it.requires do
		if not has(owned, r, landLevel) then
			return false, "Requires " .. Catalog.ById[r].name
		end
	end
	return true, nil
end

-- Items that could be bought now (requirements met), cheapest first.
function Progress.nextItems(owned: { [string]: any }, rebirths: number): { Catalog.Item }
	local list = {}
	for _, it in Catalog.Items do
		if Progress.available(owned, rebirths, it.id) then
			table.insert(list, it)
		end
	end
	table.sort(list, function(a, b)
		return a.price < b.price
	end)
	return list
end

function Progress.isComplete(owned: { [string]: any }, rebirths: number): boolean
	local landLevel = Land.level(owned)
	for _, it in Catalog.Items do
		-- a luxury item (the Sky Shuttle) is never needed for a complete plot
		if it.rebirth <= rebirths and not it.luxury and not has(owned, it.id, landLevel) then
			return false
		end
	end
	return true
end

function Progress.seasonFee(rebirths: number): number
	return math.floor(Catalog.REBIRTH_CASH_BASE * Catalog.REBIRTH_CASH_GROWTH ^ rebirths)
end

-- lapMult for a vehicle id on the plot track at `tier` (default: the player's own); "Foot" = 1.
-- Robux cars (lapMult 0) earn like the owner's best earned car, fun and not pay-to-win: its lapMult,
-- scaled down when the Robux car laps faster (the Apex Hypercar), so it never earns more per lap
-- nor more per second than the best earned car would on that track.
function Progress.lapMult(vehicleId: string?, derived: Derived, tier: number?): number
	if vehicleId == nil or vehicleId == "Foot" then return 1 end
	local v = Vehicles.ById[vehicleId]
	if not v then return 1 end
	if v.lapMult == 0 then
		local best = derived.bestVehicle
		if not best then
			return 1
		end
		local t = tier or derived.trackTier
		local ratio = Progress.lapTime(vehicleId, t) / Progress.lapTime(best, t)
		return Vehicles.ById[best].lapMult * math.min(1, ratio)
	end
	return v.lapMult
end

-- Clean lap time of a vehicle on the plot track at `tier`: the real physics SpeedProfile lap
-- (Config/LapTimes, generated) with the old corner-factor estimate as a fallback for vehicles the
-- table doesn't cover (the flying car).
function Progress.lapTime(vehicleId: string, tier: number): number
	local row = LapTimes.Plot[tier]
	local t = row and row[vehicleId]
	if t then
		return t
	end
	local v = Vehicles.ById[vehicleId]
	return Economy.lapTime(Tracks.byTier(tier).approxLength, v.vmax, v.cornerFactor)
end

-- Clean lap time on foot at run speed `speed` (studs/s) on the plot track at `tier`: the generated
-- centreline lap where the server caps runners in the bends (Config/LapTimes.Foot, the Dirt
-- Track), else the length at FOOT_CORNER_FACTOR of the speed.
function Progress.footLapTime(speed: number, tier: number): number
	local rows = LapTimes.Foot[tier]
	if rows and #rows > 0 then
		if speed <= rows[1][1] then
			return rows[1][2] * rows[1][1] / math.max(1, speed)
		end
		for i = 2, #rows do
			local b = rows[i]
			if speed <= b[1] then
				local a = rows[i - 1]
				return a[2] + (b[2] - a[2]) * (speed - a[1]) / (b[1] - a[1])
			end
		end
		return rows[#rows][2]
	end
	return Economy.lapTime(Tracks.byTier(tier).approxLength, speed, Vehicles.FOOT_CORNER_FACTOR)
end

-- The player's best way round the plot track right now: on foot (sprinting once it is unlocked)
-- or the best owned vehicle, whichever earns more per second. Returns its lap cash multiplier
-- and clean lap time.
function Progress.bestLap(derived: Derived): (number, number)
	local footSpeed = Progress.runSpeed(derived.walkSpeed, derived.canSprint, true)
	local lapT = Progress.footLapTime(footSpeed, derived.trackTier)
	local mult = 1
	if derived.bestVehicle then
		local v = Vehicles.ById[derived.bestVehicle]
		local t = Progress.lapTime(v.id, derived.trackTier)
		if v.lapMult / t > mult / lapT then
			lapT, mult = t, v.lapMult
		end
	end
	return mult, lapT
end

-- Cash for one clean lap (no streak) of the plot track in the player's best way round it: the
-- lap payout the Team Office shows.
function Progress.lapPayout(derived: Derived, globalMult: number): number
	local mult = Progress.bestLap(derived)
	return Economy.lapCash(Tracks.byTier(derived.trackTier).lapBase, mult, derived.bonusPct, globalMult, 1)
end

-- How much more one lap pays once `itemId` is owned (its fans, sponsors and prestige points), in
-- the player's best way round the current track. Bonus points add up, so this does not depend on
-- the other upgrades owned. 0 for an item with no bonus points. Buy pads show it ("+$3 PER LAP").
function Progress.lapGain(itemId: string, derived: Derived, globalMult: number): number
	local it = Catalog.ById[itemId]
	if not it then
		return 0
	end
	local e = it.effects
	local pts = (e.fans or 0) + (e.sponsors or 0) + (e.prestige or 0)
	if pts <= 0 then
		return 0
	end
	local mult = Progress.bestLap(derived)
	return Tracks.byTier(derived.trackTier).lapBase * mult * (pts / 100) * globalMult
end

-- Cash one AI driver's lap pays: AI_SHARE of a clean lap in the owner's best car. Nil before the
-- team owns a car (AI drivers race the best car, so they wait for one).
function Progress.aiLapCash(derived: Derived, globalMult: number): number?
	local best = derived.bestVehicle
	if not best then
		return nil
	end
	local track = Tracks.byTier(derived.trackTier)
	return Economy.lapCash(track.lapBase, Progress.lapMult(best, derived), derived.bonusPct, globalMult, 1) * Economy.AI_SHARE
end

-- Passive income per second: what the hired AI drivers (at most Economy.MAX_AI_DRIVERS) pay straight into cash
-- (Services/AIDrivers: each laps the best car's clean lap x AI_LAP_SLOWDOWN). 0 until a driver is
-- hired. This is the only per-second figure the HUD shows.
function Progress.aiRate(derived: Derived, globalMult: number): number
	local drivers = math.min(Economy.MAX_AI_DRIVERS, derived.aiDrivers)
	local perLap = Progress.aiLapCash(derived, globalMult)
	local best = derived.bestVehicle
	if drivers <= 0 or not perLap or not best then
		return 0
	end
	return drivers * perLap / (Progress.lapTime(best, derived.trackTier) * Economy.AI_LAP_SLOWDOWN)
end

-- Estimated income per second for race prize / product scaling: best of foot and best vehicle, plus AI.
-- Foot laps assume sprinting once it is unlocked (holding a key costs nothing, so players do).
-- The HUD never shows it as a rate (that is Progress.aiRate, the passive income).
function Progress.incomeRate(derived: Derived, globalMult: number): number
	local track = Tracks.byTier(derived.trackTier)
	local mult, lapT = Progress.bestLap(derived)
	local best = Economy.lapCash(track.lapBase, mult, derived.bonusPct, globalMult, 1) / lapT
	local ai = 0
	if derived.aiDrivers > 0 then
		ai = math.min(Economy.MAX_AI_DRIVERS, derived.aiDrivers) * Economy.lapCash(track.lapBase, mult, derived.bonusPct, globalMult, 1) * Economy.AI_SHARE
			/ (lapT * Economy.AI_LAP_SLOWDOWN)
	end
	return best + ai
end

return Progress
