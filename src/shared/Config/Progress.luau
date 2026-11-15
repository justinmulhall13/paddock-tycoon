--!strict
-- Derived progression state from a set of owned item ids. Pure Luau: shared by server, client
-- and tools/econ_core.luau, so the HUD, the server and the simulator always agree.
local Catalog = require("./Catalog")
local Vehicles = require("./Vehicles")
local Tracks = require("./Tracks")
local Economy = require("./Economy")
local LapTimes = require("./LapTimes")

local Progress = {}

export type Derived = {
	walkSpeed: number,
	trackTier: number,
	aiDrivers: number,
	facilityStage: number,
	vehicles: { string }, -- owned vehicle ids, ladder order
	bestVehicle: string?, -- highest-earning owned vehicle usable on the current track
	bonusPct: number,
}

Progress.BASE_WALK = 16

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
		if v.minTrackTier <= tier and (best == nil or v.lapMult > Vehicles.ById[best].lapMult) then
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
	}
end

-- Can this item be bought right now (ignoring cash)?
function Progress.available(owned: { [string]: any }, rebirths: number, itemId: string): (boolean, string?)
	local it = Catalog.ById[itemId]
	if not it then return false, "Unknown item" end
	if owned[itemId] then return false, "Already owned" end
	if it.rebirth > rebirths then return false, ("Unlocks in Season %d"):format(it.rebirth + 1) end
	for _, r in it.requires do
		if not owned[r] then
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
	for _, it in Catalog.Items do
		if it.rebirth <= rebirths and not owned[it.id] then
			return false
		end
	end
	return true
end

function Progress.seasonFee(rebirths: number): number
	return math.floor(Catalog.REBIRTH_CASH_BASE * Catalog.REBIRTH_CASH_GROWTH ^ rebirths)
end

-- lapMult for a vehicle id (Robux cars use the owner's best earned car); "Foot" = 1.
function Progress.lapMult(vehicleId: string?, derived: Derived): number
	if vehicleId == nil or vehicleId == "Foot" then return 1 end
	local v = Vehicles.ById[vehicleId]
	if not v then return 1 end
	if v.lapMult == 0 then
		return if derived.bestVehicle then Vehicles.ById[derived.bestVehicle].lapMult else 1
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

-- Estimated income per second for race prize / product scaling: best of foot and best vehicle, plus AI.
function Progress.incomeRate(derived: Derived, globalMult: number): number
	local track = Tracks.byTier(derived.trackTier)
	local length = track.approxLength
	local footT = Economy.lapTime(length, derived.walkSpeed, Vehicles.FOOT_CORNER_FACTOR)
	local best = Economy.lapCash(track.lapBase, 1, derived.bonusPct, globalMult, 1) / footT
	local lapT = footT
	local mult = 1
	if derived.bestVehicle then
		local v = Vehicles.ById[derived.bestVehicle]
		local t = Progress.lapTime(v.id, derived.trackTier)
		local r = Economy.lapCash(track.lapBase, v.lapMult, derived.bonusPct, globalMult, 1) / t
		if r > best then
			best, lapT, mult = r, t, v.lapMult
		end
	end
	local ai = 0
	if derived.aiDrivers > 0 then
		ai = derived.aiDrivers * Economy.lapCash(track.lapBase, mult, derived.bonusPct, globalMult, 1) * Economy.AI_SHARE
			/ (lapT * Economy.AI_LAP_SLOWDOWN)
	end
	return best + ai
end

return Progress
