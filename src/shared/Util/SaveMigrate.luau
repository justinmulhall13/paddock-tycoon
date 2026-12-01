--!strict
-- Pure save migrations that Services/PlayerData runs on every load (pure Luau, so
-- tools/test_lap_cash.luau checks them offline). Each one is safe to run on any save, any number
-- of times.
local Progress = require("../Config/Progress")

local SaveMigrate = {}

local function finite(t: any): boolean
	return type(t) == "number" and t == t and t > 0 and t < math.huge
end

local function asTable(v: any): { [any]: any }
	return if type(v) == "table" then v :: any else {}
end

-- Plot lap bests used to be kept per track and vehicle ("DirtOval/RustyBike" = seconds); they
-- are per track now, whatever the vehicle (owner, 2026-11-22). Each track keeps the fastest time
-- across its old keys, and bestLapCars the vehicle that set it ("Foot" on foot, "" when a key
-- never said). Keys already per track are kept, so a merge never makes a best slower; anything
-- that is not a positive finite time is dropped.
function SaveMigrate.bestLaps(data: { [string]: any })
	local old = asTable(data.bestLaps)
	local cars = asTable(data.bestLapCars)
	local best: { [string]: number } = {}
	local by: { [string]: string } = {}
	for key, t in old do
		if type(key) == "string" and finite(t) then
			local slash = string.find(key, "/", 1, true)
			local track = if slash then string.sub(key, 1, slash - 1) else key
			local car = if slash then string.sub(key, slash + 1) elseif type(cars[key]) == "string" then cars[key] else ""
			if track ~= "" and (best[track] == nil or t < best[track]) then
				best[track], by[track] = t, car
			end
		end
	end
	data.bestLaps, data.bestLapCars = best, by
end

-- The Team Vault is gone (AI drivers pay straight into cash): a balance a save still holds is paid
-- into cash once and the field is dropped. A vault deposit never counted in lifetimeCash (only
-- collecting it did), so it counts now. Returns the amount paid in.
function SaveMigrate.vaultToCash(data: { [string]: any }): number
	local vault = data.vault
	data.vault = nil
	if not finite(vault) then
		return 0
	end
	local amount = math.floor(vault + 0.5)
	data.cash = (if type(data.cash) == "number" then data.cash else 0) + amount
	data.lifetimeCash = (if type(data.lifetimeCash) == "number" then data.lifetimeCash else 0) + amount
	return amount
end

-- The Grand Prix Motorbike came in before the GP-1 (2026-12-01), and the GP-1 now needs it. A save
-- that already got past it (owns the GP-1 or a car after it) is given the motorbike, so its plot
-- stays complete (Progress.isComplete) and the New Season stays open without buying a bike it has
-- outgrown. No cash moves. Returns true when it granted it.
SaveMigrate.PAST_MOTORBIKE = { "v_F1", "v_F1Evo", "v_F1Champion", "v_Heritage76" }
function SaveMigrate.grantMotorbike(data: { [string]: any }): boolean
	local owned = data.owned
	if type(owned) ~= "table" or owned.v_Moto == true then
		return false
	end
	for _, id in SaveMigrate.PAST_MOTORBIKE do
		if owned[id] == true then
			owned.v_Moto = true
			return true
		end
	end
	return false
end

-- The Third, Fourth and Fifth Drivers came in on 2026-12-01 as season items, so a plot that was
-- complete before them would stop being complete and lose the New Season (and the final season's
-- maxed plot) until it bought $23.4M of drivers. A save from before them (PlayerData runs this
-- below save version 5, after grantMotorbike) whose plot is complete once they are counted is given
-- them. A save still short of other items buys them like anyone else. No cash moves. Returns true
-- when it granted them.
SaveMigrate.NEW_DRIVERS = { "a_driver3", "a_driver4", "a_driver5" }
function SaveMigrate.grantDrivers(data: { [string]: any }): boolean
	local owned = data.owned
	if type(owned) ~= "table" then
		return false
	end
	local with = table.clone(owned)
	local missing = false
	for _, id in SaveMigrate.NEW_DRIVERS do
		missing = missing or with[id] ~= true
		with[id] = true
	end
	local rebirths = if type(data.rebirths) == "number" then data.rebirths else 0
	if not missing or not Progress.isComplete(with, rebirths) then
		return false
	end
	for _, id in SaveMigrate.NEW_DRIVERS do
		owned[id] = true
	end
	return true
end

return SaveMigrate
