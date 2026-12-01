--!strict
-- Lap cash, passive income and save migration checks. Run: luau tools/test_lap_cash.luau
-- (from the repo root). Exits with an error when a check fails.
--   * the HUD's per-second figure (Progress.aiRate) is 0 until an AI driver is hired, and then it
--     is exactly what the drivers pay (drivers x AI lap cash / AI lap time)
--   * every upgrade with fans, sponsors or prestige raises the lap payout by its pad's
--     "+$x PER LAP" (Progress.lapGain), at every point of a greedy season
--   * Progress.incomeRate (race prizes, products) is unchanged by the refactor
--   * no purchase lowers the AI drivers' pay or the income estimate
--   * the v4 save migrations: lap bests per track (best across cars), vault paid into cash once
--   * the Grand Prix Motorbike (2026-12-01): a save past it gets it (no cash moves, once), a save
--     before it doesn't, and such a save's plot stays complete; the GP-1 trophy still asks for the
--     GP-1; the Grand Prix leaderboard's lap codes are the ones saved before the motorbike
--   * the Third, Fourth and Fifth Drivers (2026-12-01): a plot complete before them, in any season,
--     is given them and stays complete; a plot short of another item, or one that hired them, is not
local P = require("../src/shared/Config/Progress")
local Catalog = require("../src/shared/Config/Catalog")
local Economy = require("../src/shared/Config/Economy")
local Tracks = require("../src/shared/Config/Tracks")
local Vehicles = require("../src/shared/Config/Vehicles")
local Shop = require("../src/shared/Config/Shop")
local SaveMigrate = require("../src/shared/Util/SaveMigrate")

local failures = 0
local function check(ok: boolean, msg: string)
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end
local function near(a: number, b: number): boolean
	return math.abs(a - b) <= 1e-6 * math.max(1, math.abs(a), math.abs(b))
end

-- The pre-refactor income estimate, kept verbatim as the reference.
local function oldIncomeRate(derived: P.Derived, globalMult: number): number
	local track = Tracks.byTier(derived.trackTier)
	local footSpeed = P.runSpeed(derived.walkSpeed, derived.canSprint, true)
	local footT = P.footLapTime(footSpeed, derived.trackTier)
	local best = Economy.lapCash(track.lapBase, 1, derived.bonusPct, globalMult, 1) / footT
	local lapT = footT
	local mult = 1
	if derived.bestVehicle then
		local v = Vehicles.ById[derived.bestVehicle]
		local t = P.lapTime(v.id, derived.trackTier)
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

-- Walk a greedy season (cheapest buyable item first, like tools/sim) over every season, checking
-- each purchase.
local gainItems, sawDriver, sawFive = 0, false, false
for rebirths = 0, Catalog.MAX_GATED_REBIRTH do
	local owned: { [string]: boolean } = {}
	local gm = Economy.rebirthMult(rebirths, Catalog.REBIRTH_MULT_STEP) * Economy.VIP_MULT
	while true do
		local list = P.nextItems(owned, rebirths)
		local it = list[1]
		if not it then
			break
		end
		local before = P.derive(owned)
		check(near(P.incomeRate(before, gm), oldIncomeRate(before, gm)), "incomeRate changed before " .. it.id)
		-- passive rate: nothing until a driver is hired, then exactly the drivers' pay
		local ai = P.aiRate(before, gm)
		if before.aiDrivers <= 0 then
			check(ai == 0, ("aiRate %.2f with no AI driver (before %s)"):format(ai, it.id))
		else
			sawDriver = true
			sawFive = sawFive or before.aiDrivers >= Economy.MAX_AI_DRIVERS
			local best = before.bestVehicle :: string
			local want = math.min(Economy.MAX_AI_DRIVERS, before.aiDrivers) * (P.aiLapCash(before, gm) :: number)
				/ (P.lapTime(best, before.trackTier) * Economy.AI_LAP_SLOWDOWN)
			check(ai > 0 and near(ai, want), ("aiRate %.3f, drivers pay %.3f (before %s)"):format(ai, want, it.id))
		end
		-- the pad's "+$x PER LAP" is what the lap payout goes up by
		local gain = P.lapGain(it.id, before, gm)
		owned[it.id] = true
		local after = P.derive(owned)
		-- a purchase never lowers the AI drivers' pay or the income estimate (prizes, gifts): a
		-- new best car must also out-earn the old one per second on the current track
		check(P.aiRate(after, gm) >= P.aiRate(before, gm) - 1e-9, ("buying %s lowers the AI drivers' pay"):format(it.id))
		check(P.incomeRate(after, gm) >= P.incomeRate(before, gm) - 1e-9, ("buying %s lowers the income estimate"):format(it.id))
		local e = it.effects
		local pts = (e.fans or 0) + (e.sponsors or 0) + (e.prestige or 0)
		if pts > 0 then
			gainItems += 1
			check(gain > 0, it.id .. " has bonus points but no lap gain")
			if after.trackTier == before.trackTier and after.bestVehicle == before.bestVehicle then
				local rise = P.lapPayout(after, gm) - P.lapPayout(before, gm)
				check(near(rise, gain), ("%s: pad says +%.3f per lap, payout rose %.3f"):format(it.id, gain, rise))
			end
		else
			check(gain == 0, it.id .. " has no bonus points but shows a lap gain")
		end
	end
end
check(sawDriver, "the greedy season never hired an AI driver")
check(sawFive, "the greedy season never filled all five AI driver seats (Economy.MAX_AI_DRIVERS)")
-- every small trackside upgrade raises lap cash
for _, id in { "t_junk", "t_cones", "t_hay", "t_yardlights", "t_startline", "t_chairs", "t_sign1", "t_tyrewall", "t_kerbs", "t_bleach1", "t_boards1" } do
	local it = Catalog.ById[id]
	local e = it and it.effects
	check(e ~= nil and ((e.fans or 0) + (e.sponsors or 0) + (e.prestige or 0)) > 0, id .. " does not raise lap cash")
end

-- the Auto-Collect Vault pass is retired with the vault
check(Shop.PassByKey.AutoCollect == nil, "the Auto-Collect pass is still on sale")

-- save migration: lap bests per track, best across cars
do
	local data: { [string]: any } = {
		bestLaps = {
			["DirtOval/RustyBike"] = 9.8,
			["DirtOval/RoadBike"] = 9.4,
			["DirtOval/Foot"] = 11.2,
			["KartCircuit/RentalKart"] = 30.5,
			["KartCircuit/RacingKart"] = 0 / 0, -- NaN: dropped
			["ClubCircuit/F4"] = -1, -- dropped
			["NationalCircuit"] = 50.0, -- already per track: kept
		},
		bestLapCars = { NationalCircuit = "F3" },
		cash = 100,
		lifetimeCash = 1000,
		vault = 1234.4,
	}
	SaveMigrate.bestLaps(data)
	check(data.bestLaps.DirtOval == 9.4 and data.bestLapCars.DirtOval == "RoadBike", "Dirt Oval best not merged to the Carbon Sprint 9.4")
	check(data.bestLaps.KartCircuit == 30.5 and data.bestLapCars.KartCircuit == "RentalKart", "Kart Circuit best lost its only valid time")
	check(data.bestLaps.ClubCircuit == nil, "a negative time survived")
	check(data.bestLaps.NationalCircuit == 50.0 and data.bestLapCars.NationalCircuit == "F3", "a per-track best was not kept")
	local n = 0
	for k in data.bestLaps do
		n += 1
		check(string.find(k, "/", 1, true) == nil, "old per-car key left: " .. k)
	end
	check(n == 3, ("expected 3 tracks, got %d"):format(n))
	-- running it again changes nothing
	SaveMigrate.bestLaps(data)
	check(data.bestLaps.DirtOval == 9.4 and data.bestLapCars.DirtOval == "RoadBike", "second migration changed the Dirt Oval best")
	-- the vault pays into cash once
	local paid = SaveMigrate.vaultToCash(data)
	check(paid == 1234 and data.cash == 1334 and data.lifetimeCash == 2234 and data.vault == nil, "vault not paid into cash")
	check(SaveMigrate.vaultToCash(data) == 0 and data.cash == 1334, "vault paid twice")
	local empty: { [string]: any } = { cash = 5, lifetimeCash = 5, vault = 0 }
	check(SaveMigrate.vaultToCash(empty) == 0 and empty.cash == 5 and empty.vault == nil, "an empty vault changed cash")
	local fresh: { [string]: any } = { cash = 5, lifetimeCash = 5, bestLaps = {}, bestLapCars = {} }
	SaveMigrate.bestLaps(fresh)
	check(next(fresh.bestLaps) == nil and SaveMigrate.vaultToCash(fresh) == 0, "a fresh save changed")
end

-- the Grand Prix Motorbike came in before the GP-1, which now needs it
do
	local Rewards = require("../src/shared/Config/Rewards")
	check(table.find(Catalog.ById.v_F1.requires, "v_Moto") ~= nil, "the GP-1 should need the Grand Prix Motorbike")
	check(table.find(Catalog.ById.v_Moto.requires, "v_F2") ~= nil, "the Grand Prix Motorbike should need the Formula 2")
	-- a season-1 save complete before 2026-12-01 (every item then: no motorbike, no Third, Fourth or
	-- Fifth Driver) is given the motorbike and the three drivers, and its plot is complete again
	local NEW = { v_Moto = true, a_driver3 = true, a_driver4 = true, a_driver5 = true }
	local function oldComplete(rebirths: number): { [string]: boolean }
		local set: { [string]: boolean } = {}
		for _, it in Catalog.Items do
			if it.rebirth <= rebirths and not it.luxury and not NEW[it.id] then
				set[it.id] = true
			end
		end
		return set
	end
	local owned = oldComplete(0)
	local data: { [string]: any } = { cash = 77, lifetimeCash = 88, owned = owned, rebirths = 0 }
	check(not P.isComplete(owned, 0), "a plot without the motorbike and the new drivers should not be complete")
	check(SaveMigrate.grantMotorbike(data) == true and owned.v_Moto == true, "a save that owns the GP-1 was not given the motorbike")
	check(not P.isComplete(owned, 0), "the motorbike alone should not complete a plot without the new drivers")
	check(SaveMigrate.grantDrivers(data) == true, "a complete plot was not given the new drivers")
	for _, id in SaveMigrate.NEW_DRIVERS do
		check(owned[id] == true, id .. " was not granted to a complete plot")
	end
	check(data.cash == 77 and data.lifetimeCash == 88, "granting the motorbike or the drivers moved cash")
	check(P.isComplete(owned, 0), "a complete season-1 save is complete again once the motorbike and drivers are granted")
	check(SaveMigrate.grantMotorbike(data) == false and owned.v_Moto == true, "the motorbike grant ran twice")
	check(SaveMigrate.grantDrivers(data) == false, "the driver grant ran twice")
	-- every season: a plot complete before them (the final season's maxed plot too) stays complete
	for rebirths = 1, Catalog.MAX_GATED_REBIRTH do
		local set = oldComplete(rebirths)
		local d: { [string]: any } = { owned = set, rebirths = rebirths }
		SaveMigrate.grantMotorbike(d)
		SaveMigrate.grantDrivers(d)
		check(P.isComplete(set, rebirths), ("a plot complete in season %d before the new drivers is not complete after the migration"):format(rebirths + 1))
	end
	-- a save still short of another item buys the drivers like anyone else
	local short = oldComplete(0)
	short.v_Moto, short.t_crew = true, nil
	check(SaveMigrate.grantDrivers({ owned = short, rebirths = 0 }) == false and short.a_driver3 == nil, "a plot short of the Pit Crew was given the new drivers")
	-- a save that already hired them keeps them and nothing changes
	local hired = oldComplete(0)
	hired.v_Moto, hired.a_driver3, hired.a_driver4, hired.a_driver5 = true, true, true, true
	check(SaveMigrate.grantDrivers({ owned = hired, rebirths = 0 }) == false, "a save that owns every driver was granted them again")
	check(SaveMigrate.grantDrivers({}) == false and SaveMigrate.grantDrivers({ owned = 5 }) == false, "a damaged save broke the driver grant")
	-- a save only up to the Formula 2 buys the motorbike like anyone else
	local early: { [string]: any } = { owned = { v_F2 = true, v_F3 = true } }
	check(SaveMigrate.grantMotorbike(early) == false and early.owned.v_Moto == nil, "a save with only the Formula 2 was given the motorbike")
	for _, id in SaveMigrate.PAST_MOTORBIKE do
		local past: { [string]: any } = { owned = { [id] = true } }
		check(SaveMigrate.grantMotorbike(past) and past.owned.v_Moto == true, id .. " owner was not given the motorbike")
	end
	check(SaveMigrate.grantMotorbike({}) == false and SaveMigrate.grantMotorbike({ owned = 5 }) == false, "a damaged save broke the grant")
	-- the GP-1 trophy is the GP-1's order (the motorbike sits one under it)
	local gp1 = Rewards.TrophyById.gp1
	check(gp1.goal == Vehicles.ById.F1.order and Vehicles.ById.Moto.order < gp1.goal, "the GP-1 trophy should need the GP-1, not the motorbike")
	-- the leaderboard's lap codes: the codes saved before the motorbike are unchanged
	local was = { RustyBike = 1, RoadBike = 2, RentalKart = 3, RacingKart = 4, F4 = 5, F3 = 6, F2 = 7, F1 = 8, F1Evo = 9, F1Champion = 10, Heritage76 = 11, Hypercar = 20, AeroFormula = 21, Helicopter = 22 }
	for id, code in was do
		check(Vehicles.LAP_CODE[id] == code, ("%s's lap code moved from %d"):format(id, code))
	end
end

print(("lap cash: %d upgrades with a per-lap gain checked"):format(gainItems))
if failures > 0 then
	error(("%d lap cash check(s) failed"):format(failures))
end
print("lap cash checks passed")
