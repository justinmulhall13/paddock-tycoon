--!strict
-- Progression and plot-land checks. Run: luau tools/test_progress.luau   (from the repo root)
-- Exits with an error when a check fails. The pad layout is checked here without Builder's
-- structure spots (those need Roblox types); every spot-holding item then takes a generic home,
-- which must still fit.
local P = require("../src/shared/Config/Progress")
local Catalog = require("../src/shared/Config/Catalog")
local Land = require("../src/shared/Config/Land")

local failures = 0
local function check(ok: boolean, msg: string)
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end

-- The Dirt Track's hand-placed yard (Config/Land): every prop, junk pile, Yard Lights pole and pad
-- home stands clear of the lap, its footprint at least CLEAR studs from the centreline (past the
-- verge, the tyre markers and the tape; TrackLayers keeps the hay off them), and the lap poles
-- at least 16 (Land.yardLights drops a pole any closer, silently).
do
	local Tracks = require("../src/shared/Config/Tracks")
	local t0 = Tracks.byTier(0)
	local pts = Tracks.expand(t0)
	local hw = t0.width / 2
	local CLEAR = hw + 7
	local function dist(x: number, z: number): number
		local best = math.huge
		for k = 1, #pts do
			local a, b = pts[k], pts[k % #pts + 1]
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local l2 = dx * dx + dz * dz
			local u = if l2 > 0 then math.clamp(((x - a[1]) * dx + (z - a[2]) * dz) / l2, 0, 1) else 0
			best = math.min(best, math.sqrt((x - a[1] - u * dx) ^ 2 + (z - a[2] - u * dz) ^ 2))
		end
		return best
	end
	local function clear(name: string, x: number, z: number, r: number, need: number)
		local g = dist(x, z) - r
		check(g >= need, string.format("Dirt Track yard: %s at (%g, %g) reaches %.1f from the centreline (needs %.1f)", name, x, z, g, need))
	end
	for name, p in Land.DirtProps do
		clear("prop " .. name, p.x, p.z, p.r, CLEAR)
	end
	for k, j in Land.DirtJunk do
		clear("junk " .. k .. " (" .. j.kind .. ")", j.x, j.z, j.r, CLEAR)
	end
	for k, p in Land.DirtPoles do
		clear("lap pole " .. k, p[1], p[2], 0, 16)
	end
	for id, h in Land.DirtHomes do
		clear("pad home " .. id, h[1], h[2], 4, CLEAR)
	end
	for _, t in Land.Tiers do
		if t.pad and t.level <= 3 then
			clear("land pad " .. t.name, t.pad[1], t.pad[2], 4, CLEAR)
		end
	end
end

-- the Aero-Formula sits the Kart Circuit out (the GP-1 body can't turn tightly enough for its
-- hairpins) and drives every other tier; the Apex Hypercar's four-wheel steering turns a tighter
-- circle than the Rental Kart's (2026-12-03, tools/test_physics), so it drives every tier
do
	local Vehicles = require("../src/shared/Config/Vehicles")
	local aero = Vehicles.ById.AeroFormula
	check(Vehicles.allowedOn(aero, 0) and not Vehicles.allowedOn(aero, 1) and Vehicles.allowedOn(aero, 2) and Vehicles.allowedOn(aero, 4), "AeroFormula: allowed on every plot track but the Kart Circuit")
	local hyper = Vehicles.ById.Hypercar
	for tier = 0, 4 do
		check(Vehicles.allowedOn(hyper, tier) and not Vehicles.tooBigFor(hyper, tier), ("Hypercar: allowed on the tier-%d plot track"):format(tier))
	end
	-- the Cigar Classic laps the Kart Circuit (owner, play-test 2026-12-01); the Formula 3 and up don't
	check(
		Vehicles.allowedOn(Vehicles.ById.RentalKart, 1)
			and Vehicles.allowedOn(Vehicles.ById.RacingKart, 1)
			and Vehicles.allowedOn(Vehicles.ById.F4, 1)
			and not Vehicles.allowedOn(Vehicles.ById.F3, 1),
		"Kart Circuit: karts and the Cigar Classic yes, Formula 3 not yet"
	)
end

-- Robux cars earn like the owner's best earned car, never more (fun, not pay-to-win): on every plot
-- track and with every earned car as the best, the Apex Hypercar (the fastest car, 2026-12-03) pays
-- no more per lap and no more per second than that car would. The Aero-Formula still pays the best
-- car's lapMult per lap.
do
	local Vehicles = require("../src/shared/Config/Vehicles")
	for tier = 0, 4 do
		for _, best in Vehicles.List do
			if best.lapMult > 0 and not best.flying and Vehicles.allowedOn(best, tier) then
				local d: any = { trackTier = tier, bestVehicle = best.id }
				local m = P.lapMult("Hypercar", d)
				local perSec, bestPerSec = m / P.lapTime("Hypercar", tier), best.lapMult / P.lapTime(best.id, tier)
				check(m <= best.lapMult + 1e-9, ("tier %d, best %s: the Hypercar pays x%.2f a lap, more than x%.2f"):format(tier, best.id, m, best.lapMult))
				check(perSec <= bestPerSec * 1.0001, ("tier %d, best %s: the Hypercar earns %.0f%% more a second than the best earned car"):format(tier, best.id, (perSec / bestPerSec - 1) * 100))
				check(perSec >= bestPerSec * 0.95 or m == best.lapMult, ("tier %d, best %s: the Hypercar earns %.0f%% less a second than the best earned car"):format(tier, best.id, (1 - perSec / bestPerSec) * 100))
				-- the lap is paid at the track it was driven on, not the owner's own track's tier
				local other: any = { trackTier = (tier + 1) % 5, bestVehicle = best.id }
				check(math.abs(P.lapMult("Hypercar", other, tier) - m) < 1e-9, ("tier %d, best %s: lapMult ignores the lap's track"):format(tier, best.id))
				local a = P.lapMult("AeroFormula", d)
				check(a <= best.lapMult + 1e-9 and a > 0, ("tier %d, best %s: the Aero-Formula pays x%.2f a lap"):format(tier, best.id, a))
			end
		end
	end
	check(P.lapMult("Hypercar", { trackTier = 0 } :: any) == 1, "the Hypercar with no earned car pays x1")
end

local d = P.derive({ v_RustyBike = true, t_junk = true })
print(d.bestVehicle, d.bonusPct, P.incomeRate(d, 1))
print(#P.nextItems({}, 0), P.seasonFee(0), P.available({}, 0, "v_RoadBike"))

-- everything `id` requires, directly or through its requirements
local function closure(id: string, out: { [string]: boolean }?): { [string]: boolean }
	local acc: { [string]: boolean } = out or {}
	for _, r in Catalog.ById[id].requires do
		if not acc[r] then
			acc[r] = true
			closure(r, acc)
		end
	end
	return acc
end

-- Buyable means drivable: every car for sale in the shop (the Robux pass cars aside) needs, somewhere
-- in its requirements, a track it is allowed on. The Formula 3 needs the Club Circuit as well as the
-- Cigar Classic now that the Cigar Classic is on sale with the Kart Circuit (owner, 2026-12-01).
do
	local Vehicles = require("../src/shared/Config/Vehicles")
	local LapTimes = require("../src/shared/Config/LapTimes")
	for _, it in Catalog.Items do
		local vid = it.effects.vehicle
		local v = vid and Vehicles.ById[vid]
		if v and not v.pass then
			local top = 0
			for r in closure(it.id) do
				local t = Catalog.ById[r].effects.trackTier
				if t and t > top then
					top = t
				end
			end
			check(top >= v.minTrackTier, ("%s is for sale before the track it needs (tier %d < %d)"):format(it.id, top, v.minTrackTier))
		end
	end

	-- the Cigar Classic: on sale with the Kart Circuit and the Shifter Kart, no Club Circuit needed
	local function own(ids: { string }): { [string]: boolean }
		local o: { [string]: boolean } = {}
		for _, id in ids do
			o[id] = true
			closure(id, o)
		end
		return o
	end
	local kartDays = own({ "v_RentalKart", "t_kart" })
	check(not kartDays.t_club and not kartDays.v_RacingKart, "the Rental Kart and Kart Circuit must not need the Club Circuit or the Shifter Kart")
	local ok, why = P.available(kartDays, 0, "v_F4")
	check(not ok and why == "Requires Shifter Kart", ("Cigar Classic without the Shifter Kart: %s, %s"):format(tostring(ok), tostring(why)))
	local withShifter = own({ "v_RentalKart", "t_kart", "v_RacingKart" })
	check(not withShifter.t_club, "the Shifter Kart must not need the Club Circuit")
	ok, why = P.available(withShifter, 0, "v_F4")
	check(ok, "Cigar Classic must be for sale with the Kart Circuit and the Shifter Kart: " .. tostring(why))
	local withCigar = own({ "v_RentalKart", "t_kart", "v_RacingKart", "v_F4" })
	ok, why = P.available(withCigar, 0, "v_F3")
	check(not ok and why == "Requires Club Circuit", ("Formula 3 on the Kart Circuit: %s, %s"):format(tostring(ok), tostring(why)))
	local dShifter, dCigar = P.derive(withShifter), P.derive(withCigar)
	check(dCigar.trackTier == 1 and dCigar.bestVehicle == "F4", ("best car on the Kart Circuit with the Cigar Classic is %s"):format(tostring(dCigar.bestVehicle)))
	check(P.incomeRate(dCigar, 1) > P.incomeRate(dShifter, 1), ("the Cigar Classic must raise income on the Kart Circuit (%.1f vs %.1f per second)"):format(P.incomeRate(dCigar, 1), P.incomeRate(dShifter, 1)))
	-- and by the lap table the economy pays by, it out-earns the Shifter Kart there per second
	local f4, kart = Vehicles.ById.F4, Vehicles.ById.RacingKart
	check(f4.lapMult / LapTimes.Plot[1].F4 > kart.lapMult / LapTimes.Plot[1].RacingKart, "Cigar Classic must out-earn the Shifter Kart per second on the Kart Circuit")
end

local function landId(level: number): string
	return Land.Tiers[level + 1].id :: string
end

-- 1. Land items and Land.Tiers agree
for _, t in Land.Tiers do
	local id = t.id
	if id then
		local it = Catalog.ById[id]
		check(it ~= nil and it.effects.land == t.level, ("%s must be a catalog item with effects.land = %d"):format(id, t.level))
		check(it ~= nil and it.branch == "Track", id .. " must sit in the Track branch")
		if t.level > 1 then
			check(closure(id)[landId(t.level - 1)] == true, ("%s must require %s"):format(id, landId(t.level - 1)))
		end
	end
end
for _, it in Catalog.Items do
	local lv = it.effects.land
	if lv then
		check(Land.ById[it.id] ~= nil and Land.ById[it.id].level == lv, it.id .. " has effects.land but no matching Land tier")
	end
end
check(P.available({}, 0, "l_back") == true, "Back Field must be buyable from the start")

-- The 2026-12-02 pacing pass (docs/TIME_TO_MAX.md) with the owner's 2026-12-03 order: the Running
-- Shoes are the very first buy of every season (on sale from the start and strictly cheaper than
-- anything else then), the Rusty Roadster needs them and is the next buy (strictly cheaper than
-- anything else on sale once the shoes are owned), and the Reserve Driver comes before the Shifter
-- Kart, so passive income starts right after the Kart Circuit.
check(closure("v_RustyBike").shoes1 == true, "the Rusty Roadster must require the Running Shoes")
for r = 0, 9 do
	local first = P.nextItems({}, r)
	check(first[1] ~= nil and first[1].id == "shoes1", ("season %d: the first buy is %s, not the Running Shoes"):format(r + 1, if first[1] then first[1].id else "nothing"))
	check(first[2] == nil or first[2].price > first[1].price, ("season %d: %s costs no more than the Running Shoes"):format(r + 1, if first[2] then first[2].id else ""))
	local second = P.nextItems({ shoes1 = true }, r)
	check(second[1] ~= nil and second[1].id == "v_RustyBike", ("season %d: after the shoes the next buy is %s, not the Rusty Roadster"):format(r + 1, if second[1] then second[1].id else "nothing"))
	check(second[2] == nil or second[2].price > second[1].price, ("season %d: %s costs no more than the Rusty Roadster"):format(r + 1, if second[2] then second[2].id else ""))
end
check(Catalog.ById.a_driver1.price < Catalog.ById.v_RacingKart.price, "the Reserve Driver must cost less than the Shifter Kart")

-- 2. every track tier requires the land that holds it (with Land.MARGIN of run-off)
check(Land.trackLevel(0) == 0, "the Dirt Track must fit the Starter Yard")
for _, it in Catalog.Items do
	local tier = it.effects.trackTier
	if tier then
		local need = Land.trackLevel(tier)
		if need > 0 then
			check(closure(it.id)[landId(need)] == true, ("%s (track tier %d) must require %s"):format(it.id, tier, landId(need)))
		end
		-- legacy saves: owning the track implies its land
		local owned = { [it.id] = true }
		check(Land.level(owned) >= need, it.id .. " must imply its land for saves from before land")
		if need > 0 then
			local ok, why = P.available(owned, 0, landId(need))
			check(not ok and why == "Already owned", it.id .. ": its implied land must read as owned")
		end
	end
end

-- 3. annexes outside the Starter Yard require the land under them (footprints from Build/Facility)
local ANNEX: { [string]: Land.Rect } = {
	f_sim = { x0 = 72, x1 = 104, z0 = -223, z1 = -197 },
	f_windtunnel = { x0 = 121, x1 = 199, z0 = -213, z1 = -187 },
	f_museum = { x0 = 220, x1 = 296, z0 = -227, z1 = -183 },
}
for id, r in ANNEX do
	local need: number? = nil
	for lv = 0, Land.MAX_LEVEL do
		local lr = Land.rect(lv)
		if r.x0 >= lr.x0 and r.x1 <= lr.x1 and r.z0 >= lr.z0 and r.z1 <= lr.z1 then
			need = lv
			break
		end
	end
	check(need ~= nil, id .. " does not fit the plot")
	if need and need > 0 then
		check(closure(id)[landId(need)] == true, ("%s must require %s"):format(id, landId(need)))
		check(Land.level({ [id] = true }) >= need, id .. " must imply its land")
	end
end

-- 4. spawn and pads: inside the land owned when they show, and never on top of each other
local PAD_R = 4
local GAP = 10.5
local GarageSlotsP = require("../src/shared/Config/GarageSlots")
for tier = 0, 4 do
	local trackLand = Land.trackLevel(tier)
	local sx, sz = Land.spawn(tier)
	check(Land.inside(Land.rect(trackLand), sx, sz, -2), ("tier %d spawn (%d, %d) is off the owned land"):format(tier, sx, sz))
	for stage = 0, 6 do
		local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
		type Entry = { id: string, x: number, z: number }
		local list: { Entry } = { { id = "SPAWN", x = sx, z = sz } }
		for _, it in Catalog.Items do
			-- (every vehicle's pad stands from the start, locked until it can be bought; the Sky
			-- Shuttle's stands only on the helipad, once the HQ has a roof to carry one)
			local roofOnly = it.luxury == true and stage < GarageSlotsP.HELIPAD_STAGE
			if (Land.canShow(it.id, tier, stage) or it.effects.vehicle) and not roofOnly then
				local p = L.items[it.id]
				check(p ~= nil, ("t%d s%d: %s has no pad"):format(tier, stage, it.id))
				if p then
					-- the land guaranteed while it is buyable
					local lt = Land.ById[it.id]
					local have = math.max(trackLand, Land.level(closure(it.id)))
					if lt then
						have = math.max(have, lt.level - 1)
					end
					check(Land.inside(Land.rect(have), p.x, p.z, -PAD_R), ("t%d s%d: %s pad (%.0f, %.0f) is off the land owned when it shows"):format(tier, stage, it.id, p.x, p.z))
					table.insert(list, { id = it.id, x = p.x, z = p.z, y = p.y or 0 })
				end
			end
		end
		for i, r in L.robux do
			check(Land.inside(Land.rect(trackLand), r.x, r.z, -PAD_R), ("t%d s%d: Robux pad %d is off the owned land"):format(tier, stage, i))
			table.insert(list, { id = "ROBUX" .. i, x = r.x, z = r.z, y = r.y or 0 })
		end
		check(#L.robux >= 4, ("t%d s%d: only %d Robux pads"):format(tier, stage, #L.robux))
		for i = 1, #list do
			for j = i + 1, #list do
				local a, b = list[i], list[j]
				local dist = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
				-- pads on different floors of the HQ (a storey is 12 up) never meet
				if dist < GAP and math.abs(a.y - b.y) < 4 then
					-- a requirement chain may share one home (only one of them is ever buyable)
					local ca, cb = Catalog.ById[a.id], Catalog.ById[b.id]
					local chain = ca ~= nil and cb ~= nil and (closure(a.id)[b.id] == true or closure(b.id)[a.id] == true)
					check(chain and dist < 0.01, ("t%d s%d: %s and %s pads %.1f apart"):format(tier, stage, a.id, b.id, dist))
				end
			end
		end
	end
end

-- 5. the paddock layout of 2026-11-22: the Robux corner, the shoe cart and the bike rack by the
-- start line, a pad in front of every vehicle's ghost, and the paddock road (garage lane, track
-- link, driveway) kept clear of every pad, prop and light pole
do
	local GarageSlots = require("../src/shared/Config/GarageSlots")
	local Tracks = require("../src/shared/Config/Tracks")
	local Vehicles = require("../src/shared/Config/Vehicles")
	local function inRect(r: Land.Rect, x: number, z: number, pad: number): boolean
		return x > r.x0 - pad and x < r.x1 + pad and z > r.z0 - pad and z < r.z1 + pad
	end
	local function overlap(a: Land.Rect, b: Land.Rect): boolean
		return a.x0 < b.x1 and b.x0 < a.x1 and a.z0 < b.z1 and b.z0 < a.z1
	end
	-- the Dirt Track's lap clearance for the new things by the start line (as section 0's)
	local t0 = Tracks.byTier(0)
	local pts0 = Tracks.expand(t0)
	local function lapDist(x: number, z: number): number
		local best = math.huge
		for k = 1, #pts0 do
			local a, b = pts0[k], pts0[k % #pts0 + 1]
			local dx, dz = b[1] - a[1], b[2] - a[2]
			local l2 = dx * dx + dz * dz
			local u = if l2 > 0 then math.clamp(((x - a[1]) * dx + (z - a[2]) * dz) / l2, 0, 1) else 0
			best = math.min(best, math.sqrt((x - a[1] - u * dx) ^ 2 + (z - a[2] - u * dz) ^ 2))
		end
		return best
	end
	local CLEAR0 = t0.width / 2 + 7
	check(lapDist(Land.SHOE_PAD[1], Land.SHOE_PAD[2]) - 4 >= CLEAR0, "shoe pad too near the Dirt Track")
	local c = Land.SHOE_CART
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			check(lapDist(c.x + sx * c.w / 2, c.z + sz * c.d / 2) >= CLEAR0, "shoe cart corner too near the Dirt Track")
		end
	end
	local front = GarageSlots.STANDS_FRONT
	for _, st in front.stands do
		check(lapDist(st.x, front.padZ) - 4 >= CLEAR0, st.vehicle .. " pad too near the Dirt Track")
	end
	local sr = GarageSlots.standRect(front)
	check(lapDist(sr.x0, sr.z1) >= CLEAR0 and lapDist(sr.x1, sr.z1) >= CLEAR0, "bike rack too near the Dirt Track")
	-- a pad's rim (radius 4) never runs under the cart or the rack it is sold from
	local function rectDist(r: Land.Rect, x: number, z: number): number
		local dx = math.max(r.x0 - x, 0, x - r.x1)
		local dz = math.max(r.z0 - z, 0, z - r.z1)
		return math.sqrt(dx * dx + dz * dz)
	end
	local cartRect = { x0 = c.x - c.w / 2, x1 = c.x + c.w / 2, z0 = c.z - c.d / 2, z1 = c.z + c.d / 2 }
	check(rectDist(cartRect, Land.SHOE_PAD[1], Land.SHOE_PAD[2]) >= 4, "the shoe pad runs under the shoe cart")
	for _, st in front.stands do
		check(rectDist(sr, st.x, front.padZ) >= 4, st.vehicle .. " pad runs under the bike rack")
	end
	check(not overlap(cartRect, sr), "the shoe cart and the bike rack overlap")
	local STRAIGHT_BARRIER = 5 -- Build/TrackLayers: track edge -> armco on a straight (the boards stand 0.9..1.6 behind it)
	for tier = 0, GarageSlots.FRONT_MAX_TIER do
		local sx, sz = Land.spawn(tier)
		local row = GarageSlots.standsFor(tier)
		local rr = GarageSlots.standRect(row)
		for _, r in Land.frontRects(tier) do
			check(rectDist(r, sx, sz) >= 4.5, ("t%d: the spawn mat runs into a front rect"):format(tier))
		end
		check(not overlap(Land.trackLink(tier).rect, cartRect) and not overlap(Land.trackLink(tier).rect, rr), ("t%d: the track link runs into the cart or the rack"):format(tier))
		check(row.front and not overlap(cartRect, rr), ("t%d: the rack must stand by the start line, clear of the cart"):format(tier))
		check(rr.z0 >= Land.LANE_Z1 + 0.5, ("t%d: the bike rack runs onto the garage lane"):format(tier))
		-- the bike pads' rims stay 2 studs short of the armco line and the sponsor boards behind it
		-- (Trackside keeps its boards off the rack only), at every tier the rack stands
		local edge = Tracks.MAIN_STRAIGHT_Z - Tracks.byTier(tier).width / 2
		for _, st in row.stands do
			check(row.padZ + 4 <= edge - STRAIGHT_BARRIER - 2, ("t%d: %s pad rim at Z %.1f runs under the armco or the boards (Z %.1f)"):format(tier, st.vehicle, row.padZ + 4, edge - STRAIGHT_BARRIER))
			check(rectDist(rr, st.x, row.padZ) >= 4, ("t%d: %s pad runs under the bike rack"):format(tier, st.vehicle))
			check(st.z == row.nose, ("t%d: %s stand off the rack's line"):format(tier, st.vehicle))
		end
		-- and so does the track upgrade's pad by the start line (Start-Light Gantry, then the
		-- National Circuit, on the Club Circuit)
		if tier >= 1 then
			local L = Land.padLayout({ tier = tier, stage = 0, spots = {} })
			local up = L.items[if tier == 1 then "t_club" else "t_national"]
			check(up ~= nil and up.z + 4 <= edge - STRAIGHT_BARRIER - 2, ("t%d: the track upgrade pad's rim runs under the armco or the boards (Z %.1f)"):format(tier, edge - STRAIGHT_BARRIER))
		end
	end

	-- the Apex Hypercar (a Robux car) shows in the Robux corner, never in front of the garages: its
	-- showcase fits the corner beside the Aero-Formula's plinth on the Starter Yard's land, and its
	-- bay is neither the building's nor staked out before the factory
	do
		local hc = GarageSlots.HYPER_CORNER
		local hr = { x0 = hc.x - hc.w / 2, x1 = hc.x + hc.w / 2, z0 = hc.z - hc.l / 2, z1 = hc.z + hc.l / 2 }
		local l0 = Land.rect(0)
		check(hr.x0 >= l0.x0 + 2 and hr.x1 <= l0.x1 - 2 and hr.z0 >= l0.z0 + 1 and hr.z1 <= l0.z1, "the Hypercar's corner spot is off the Starter Yard's land")
		check(hc.w - 1 >= 10.1 and hc.l - 1 >= 19, "the Hypercar's corner spot is too small for it (10.1 x 19)")
		local a = GarageSlots.AERO
		check(hr.x1 <= a.x - (a.d + 1) / 2 - 0.5, "the Hypercar's corner spot runs into the Aero-Formula's plinth")
		check(hr.x0 >= 71 and hr.z1 <= -223, "the Hypercar's corner spot runs into the factory or the sim room")
		for _, p in Land.ROBUX_CORNER do
			check(rectDist(hr, p[1], p[2]) >= 6, "a Robux pad runs into the Hypercar's corner spot")
		end
		check(math.abs(hc.x - a.x) <= 25 and math.abs(hc.z - a.z) <= 5, "the Hypercar must stand beside the Aero-Formula, in the corner")
		for stage = 0, 6 do
			local locked = GarageSlots.forVehicle("Hypercar", stage, 0, true)
			check(#locked == 1 and locked[1].x == hc.x and locked[1].z == hc.z, ("s%d: the locked Hypercar must stand only in the Robux corner"):format(stage))
			local mine = GarageSlots.forVehicle("Hypercar", stage, 0, false)
			local wantBay = stage >= 2
			check(#mine >= 1 and (mine[1].key == "bay_Hypercar") == wantBay, ("s%d: the bought Hypercar must park in its factory bay, or the corner before it"):format(stage))
			if wantBay then
				check(mine[1].y == Land.FLOOR_FACTORY and mine[#mine].key == "corner_Hypercar", ("s%d: the Hypercar's factory bay has no lift (its floor), the corner after it"):format(stage))
			end
			check((GarageSlots.buildingBays(stage).Hypercar == true) == (stage >= 2), ("s%d: the Hypercar's bay is the building's only in the factory"):format(stage))
			for _, tier in { 0, 2, 4 } do
				local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
				for id, p in L.items do
					check(rectDist(hr, p.x, p.z) >= 4, ("t%d s%d: %s pad runs into the Hypercar's corner spot"):format(tier, stage, id))
				end
			end
		end
	end

	-- one floor rule for a car's pad and its ghost: the Second Garage Bay's lean-to (stage 1) puts
	-- the workshop floor under the Formula 2's, the layout alone (no owned set) the ground
	do
		local owned = { f_bay2 = true }
		check(GarageSlots.vehiclePadY("F2", 1, owned) == Land.FLOOR_WORKSHOP and GarageSlots.vehicleGhostY("F2", 1, owned) == Land.FLOOR_WORKSHOP, "the Formula 2's pad and ghost must stand on the lean-to's floor")
		local home = Land.vehicleHome("F2", 1, 0)
		check(GarageSlots.vehiclePadY("F2", 1, {}) == 0 and home ~= nil and home.y == 0, "the Formula 2's pad stands on the ground before the lean-to")
		for _, b in GarageSlots.BAYS do
			for stage = 0, 3 do
				for _, o in { {}, owned } do
					local built = GarageSlots.bayBuilt(b.vehicle, stage, o)
					check((GarageSlots.vehiclePadY(b.vehicle, stage, o) > 0) == (built and stage >= 1), ("s%d: %s pad floor disagrees with its bay"):format(stage, b.vehicle))
				end
			end
		end
	end

	-- the pit crews (tier 3 on) keep off the track link's end on the pit lane
	for _, x in Land.pitCrewXs() do
		local hw = Land.PIT_CREW.halfWidth
		check(x + hw <= Land.LINK_X0 - 1 or x - hw >= Land.LINK_X1 + 1, ("a pit crew member at X %.1f stands in the track link (X %g..%g)"):format(x, Land.LINK_X0, Land.LINK_X1))
	end

	-- Drive outside (the garage's drive chooser): a car in its own bay starts on the garage lane in
	-- front of it, nose along the lane to the west (the way to the gate), its length inside the
	-- lane's run; the lane's middle keeps 4.5 studs (a car 9 wide) from the rack and the cart
	-- beside it
	for _, b in GarageSlots.BAYS do
		local v = Vehicles.ById[b.vehicle]
		local x, z, yaw = Land.driveOutSpot(b.x)
		check(x == b.x and z > Land.LANE_Z0 and z < Land.LANE_Z1, ("%s: Drive outside must start on the lane in front of its bay"):format(b.vehicle))
		check(yaw == 90, ("%s: Drive outside must face along the lane toward the gate (yaw 90), not %s"):format(b.vehicle, tostring(yaw)))
		for tier = 0, 4 do
			for _, stage in { 0, 1, 3 } do
				local lane = Land.garageLane(tier, stage)
				check(x - v.length / 2 >= lane.x0 - 0.5 and x + v.length / 2 <= lane.x1 + 1, ("t%d s%d: %s leaves the lane driving out"):format(tier, stage, b.vehicle))
				-- the lane's west end meets the rest of the driveway, so the car can reach the gate
				local joined = false
				for _, r in Land.gateDriveway(tier, stage) do
					if r.x0 <= lane.x0 + 1 and r.x1 >= lane.x0 and r.z0 < lane.z1 and r.z1 > lane.z0 then
						joined = true
					end
				end
				check(joined, ("t%d s%d: the garage lane's west end does not meet the driveway to the gate"):format(tier, stage))
				local link = Land.trackLink(tier).rect -- road too: a car may sit across its mouth
				for _, r in Land.frontRects(tier) do
					if r.x0 ~= link.x0 and r.x0 < x + v.length / 2 and r.x1 > x - v.length / 2 and r.z0 > z then
						check(r.z0 - z >= 4.5, ("t%d: %s drives out into a front rect"):format(tier, b.vehicle))
					end
				end
			end
		end
	end
	-- Drive outside from every other spot (the bike rack and stands, the overflow rows, the Robux
	-- corner, the plinth): the gate spots in the driveway's throat, nose to the gate. The widest and
	-- longest car (the Apex Hypercar, 10.2 x 19) fits inside the throat and the Starter Yard, drives
	-- straight out between the gate posts, and keeps clear of every buy pad (rim 4), the land pads
	-- and every keep-out that is not the driveway itself, at every track tier and HQ stage
	do
		local World = require("../src/shared/Config/World")
		local HW, HL = 10.2 / 2, 19 / 2
		local gx0 = World.DOOR_LOCAL_X - World.DOOR_WIDTH / 2 + 0.6 -- inside the gate posts
		local gx1 = World.DOOR_LOCAL_X + World.DOOR_WIDTH / 2 - 0.6
		local function same(a: Land.Rect, b: Land.Rect): boolean
			return a.x0 == b.x0 and a.x1 == b.x1 and a.z0 == b.z0 and a.z1 == b.z1
		end
		check(#Land.GATE_SPOTS >= 1, "no gate spots for Drive outside")
		for i, g in Land.GATE_SPOTS do
			check(g.yaw == 0, ("gate spot %d must face the gate (yaw 0)"):format(i))
			local car = { x0 = g.x - HW, x1 = g.x + HW, z0 = g.z - HL, z1 = g.z + HL }
			check(car.x0 >= gx0 and car.x1 <= gx1, ("gate spot %d: the widest car does not fit between the gate posts (X %.1f..%.1f)"):format(i, car.x0, car.x1))
			check(car.z0 - Land.FRONT_Z >= 12, ("gate spot %d stands too near the fence"):format(i))
			check(Land.inside(Land.rect(0), g.x, g.z, -HL), ("gate spot %d is off the Starter Yard"):format(i))
			for _, t in Land.Tiers do
				if t.pad then
					check(rectDist(car, t.pad[1], t.pad[2]) >= PAD_R, ("gate spot %d runs onto the %s pad"):format(i, t.name))
				end
			end
			for tier = 0, 4 do
				for stage = 0, 6 do
					local throat = Land.gateDriveway(tier, stage)[1]
					check(car.x0 >= throat.x0 and car.x1 <= throat.x1 and car.z0 >= throat.z0 and car.z1 <= throat.z1, ("t%d s%d: gate spot %d leaves the driveway's throat"):format(tier, stage, i))
					local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
					for id, p in L.items do
						check(rectDist(car, p.x, p.z) >= PAD_R, ("t%d s%d: gate spot %d runs onto the %s pad"):format(tier, stage, i, id))
					end
					for k, p in L.robux do
						check(rectDist(car, p.x, p.z) >= PAD_R, ("t%d s%d: gate spot %d runs onto Robux pad %d"):format(tier, stage, i, k))
					end
					local road = Land.driveway(tier, stage)
					for _, r in Land.keepOuts(tier, stage) do
						local isRoad = false
						for _, d in road do
							isRoad = isRoad or same(r, d)
						end
						if not isRoad then
							check(not overlap(car, r), ("t%d s%d: gate spot %d runs into a keep-out (X %g..%g, Z %g..%g)"):format(tier, stage, i, r.x0, r.x1, r.z0, r.z1))
						end
					end
				end
			end
		end
	end
	-- a camp pad in a bay's mouth stands on the ground (the pallets and the container end short of
	-- it); a ghost stands on the container floor, a bay floor or the ground
	check(GarageSlots.padFloorY(0) == 0 and GarageSlots.PAD_Z - 4 >= -178, "the camp's bay pads must stand on the ground in front of the pallets and the container")
	check(GarageSlots.ghostFloorY("RentalKart", 0) == GarageSlots.PALLET_TOP and GarageSlots.ghostFloorY("RacingKart", 0) == 0, "camp ghosts: the container floor for the Rental Kart, the ground under a carport")
	-- the Dirt Track's props, junk and lap poles stay off the paddock road and the front rects
	for _, stage in { 0, 3 } do
		local roads = Land.driveway(0, stage)
		for _, r in Land.frontRects(0) do
			table.insert(roads, r)
		end
		for name, p in Land.DirtProps do
			for _, r in roads do
				check(not inRect(r, p.x, p.z, p.r), ("s%d: Dirt Track prop %s stands on the paddock road or by the start line"):format(stage, name))
			end
		end
		for k, j in Land.DirtJunk do
			for _, r in roads do
				check(not inRect(r, j.x, j.z, j.r), ("s%d: junk pile %d (%s) stands on the paddock road or by the start line"):format(stage, k, j.kind))
			end
		end
	end

	for tier = 0, 4 do
		local sx, sz = Land.spawn(tier)
		local hw = Tracks.byTier(tier).width / 2
		local edge = Tracks.MAIN_STRAIGHT_Z - hw
		-- the track link reaches the track (or the pit lane) west of the spawn mat, inside the bare
		-- apron, just before the start/finish line (X 0, the race runs +X): close enough that the
		-- line is the first thing a car crosses (play-test 2026-11-23)
		for _, pit in { false, true } do
			local link = Land.trackLink(tier, pit and tier >= 3)
			local r = link.rect
			check(not inRect(r, sx, sz, 4.5 + 1) and r.x0 >= Land.plaza(tier).x0 and r.x1 < 0, ("t%d: track link X %g..%g must clear the spawn mat and stay in the bare apron before the line"):format(tier, r.x0, r.x1))
			check(r.x0 >= -30, ("t%d: track link X %g..%g joins too far before the line"):format(tier, r.x0, r.x1))
			check(r.z0 == Land.LANE_Z1, ("t%d: track link must start at the garage lane"):format(tier))
			local want = if tier == 0 then edge - Land.VERGE_IN elseif pit and tier >= 3 then edge - 13 else edge
			check(math.abs(r.z1 - want) < 1e-6, ("t%d: track link ends at %.1f, not at the track side %.1f"):format(tier, r.z1, want))
			if link.rampZ then
				check(link.rampZ >= Land.LANE_Z0 and link.rampZ < r.z1 and (r.z1 - link.rampZ) / link.topY >= 6, ("t%d: track link ramp too steep or outside the paddock road"):format(tier))
			end
		end
		for stage = 0, 6 do
			local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
			local roads = Land.driveway(tier, stage)
			local lane = Land.garageLane(tier, stage)
			-- the lane runs along every bay's mouth and joins the way to the gate
			check(lane.x0 <= -70 and lane.x1 >= 70 and lane.z0 == GarageSlots.BAY_Z1, ("t%d s%d: the garage lane must run along all ten bay mouths"):format(tier, stage))
			local joined = false
			for _, r in roads do
				if r ~= lane and r.z0 <= -199 and overlap(r, { x0 = lane.x0 - 0.5, x1 = lane.x0 + 0.5, z0 = lane.z0, z1 = lane.z1 }) then
					joined = true
				end
			end
			check(joined, ("t%d s%d: the garage lane's west end must meet the driveway to the gate"):format(tier, stage))
			local fronts = Land.frontRects(tier)
			-- every pad stays off the road and the front rects (a pad's rim is solid: no bumps)
			local function padClear(name: string, p: Land.Spot)
				for _, r in roads do
					check(not inRect(r, p.x, p.z, 4), ("t%d s%d: %s pad (%.1f, %.1f) is on the paddock road"):format(tier, stage, name, p.x, p.z))
				end
				for _, r in fronts do
					check(not inRect(r, p.x, p.z, 4), ("t%d s%d: %s pad (%.1f, %.1f) is on a front rect (link, rack or cart)"):format(tier, stage, name, p.x, p.z))
				end
			end
			for id, p in L.items do
				padClear(id, p)
			end
			for i, p in L.robux do
				padClear("Robux " .. i, p)
			end
			check(not inRect(lane, sx, sz, 4.5) and not inRect(Land.trackLink(tier).rect, sx, sz, 4.5), ("t%d: the spawn mat is on the paddock road"):format(tier))
			-- the Robux pads: all in the corner by the Aero-Formula's plinth, none in front of the garages
			for i, p in L.robux do
				check(p.x >= GarageSlots.AERO.x + GarageSlots.AERO.d / 2 and p.z <= -200, ("t%d s%d: Robux pad %d (%.0f, %.0f) is out of the Robux corner"):format(tier, stage, i, p.x, p.z))
			end
			-- the Robux pads: one per corner spot, rims apart
			check(#L.robux == #Land.ROBUX_CORNER, ("t%d s%d: %d Robux pads, not %d"):format(tier, stage, #L.robux, #Land.ROBUX_CORNER))
			for i = 1, #L.robux do
				for j = i + 1, #L.robux do
					local a, b = L.robux[i], L.robux[j]
					check(math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) >= 8.5, ("t%d s%d: Robux pads %d and %d overlap"):format(tier, stage, i, j))
				end
			end
			-- every vehicle's pad: in its bay's mouth in front of its ghost, or on the track side of its stand
			local building = GarageSlots.buildingBays(stage)
			for _, v in Vehicles.List do
				if v.heli then
					-- the Sky Shuttle: sold on the helipad's deck once the HQ is tall enough to carry one,
					-- parked (its ghost, its home) on the helipad's centre, never in a bay or at a stand
					local p = L.items[Catalog.vehicleItemId(v.id)]
					local gx, gz = GarageSlots.ghostSpot(v.id, stage, tier, v.length)
					if stage < GarageSlots.HELIPAD_STAGE then
						check(p == nil and gx == nil, ("t%d s%d: the %s is sold or parked before the helipad"):format(tier, stage, v.id))
					else
						local hx, hz, hy = GarageSlots.helipadPad(stage)
						check(p ~= nil and p.x == hx and p.z == hz and p.y == hy, ("t%d s%d: the %s pad is not on the helipad's deck"):format(tier, stage, v.id))
						check(gx == GarageSlots.HELIPAD.x and gz == GarageSlots.HELIPAD.z, ("t%d s%d: the %s ghost is not on the helipad"):format(tier, stage, v.id))
						check(p ~= nil and math.sqrt((p.x - GarageSlots.HELIPAD.x) ^ 2 + (p.z - GarageSlots.HELIPAD.z) ^ 2) >= GarageSlots.HELIPAD.padR - 0.01, ("t%d s%d: the %s pad is under its rotor"):format(tier, stage, v.id))
					end
				elseif not v.pass then
					local p = L.items[Catalog.vehicleItemId(v.id)]
					local bay = GarageSlots.BayOf[v.id]
					-- every vehicle is buyable somewhere obvious, at every tier and stage
					check(p ~= nil, ("t%d s%d: %s has no buy pad"):format(tier, stage, v.id))
					if p and bay then
						local want = if building[v.id] then GarageSlots.padFloorY(stage) else 0
						check(p.y == want, ("t%d s%d: %s pad at y %.2f, its floor is %.2f"):format(tier, stage, v.id, p.y, want))
						-- the ghost stands inside its bay
						local gx, gz = GarageSlots.ghostSpot(v.id, stage, tier, v.length)
						check(gx ~= nil and gz ~= nil and (gz :: number) - v.length / 2 >= GarageSlots.BAY_Z0 + 1 and (gz :: number) + v.length / 2 <= GarageSlots.BAY_Z1, ("t%d s%d: %s ghost leaves its bay"):format(tier, stage, v.id))
					end
					if p and bay then
						local gx, gz = GarageSlots.ghostSpot(v.id, stage, tier, v.length)
						check(p.x == bay.x and gx == bay.x and p.z > (gz :: number) + 19 / 2 - 4 and p.z + 4 <= GarageSlots.BAY_Z1, ("t%d s%d: %s pad must stand in its bay's mouth"):format(tier, stage, v.id))
					elseif p then
						local st = GarageSlots.standOf(v.id, tier)
						-- (the motorbike's own stand row at every tier: GarageSlots.rowOf)
						local row = GarageSlots.rowOf(v.id, tier) or GarageSlots.standsFor(tier)
						check(st ~= nil and p.x == (st :: any).x, ("t%d s%d: %s pad must stand at its own stand"):format(tier, stage, v.id))
						local gx, gz = GarageSlots.ghostSpot(v.id, stage, tier, v.length)
						if row.front then
							check(gx ~= nil and gz ~= nil and math.abs((gz :: number) - p.z) >= v.length / 2 + 4, ("t%d s%d: %s pad overlaps its bike"):format(tier, stage, v.id))
							-- by the start line: near the spawn and the track (the rack stands west of the
							-- track link since 2026-11-23, so the far stand is up to 37 studs off)
							check(math.sqrt((p.x - sx) ^ 2 + (p.z - sz) ^ 2) <= 38 and math.abs(p.z - edge) <= 15, ("t%d: %s pad is not by the start line"):format(tier, v.id))
						end
					end
				end
			end
			-- the shoes: at the cart by the spawn while it stands
			if tier <= Land.SHOE_MAX_TIER then
				for _, id in { "shoes1", "shoes2", "shoes3" } do
					local p = L.items[id]
					if p then
						check(p.x == Land.SHOE_PAD[1] and p.z == Land.SHOE_PAD[2], ("t%d s%d: %s must be sold at the shoe cart"):format(tier, stage, id))
						check(math.sqrt((p.x - sx) ^ 2 + (p.z - sz) ^ 2) <= 16, ("t%d: the shoe cart must stand by the spawn"):format(tier))
					end
				end
			end
		end
		-- the light poles keep off the road (Land.yardLights drops one that doesn't, so a dropped
		-- paddock pole shows up as a count here)
		local y = Land.yardLights({ tier = tier, stage = 0, spots = {} })
		for _, q in y.poles do
			for _, r in Land.driveway(tier, 0) do
				check(not inRect(r, q.x, q.z, 1.2), ("t%d: light pole (%.0f, %.0f) on the paddock road"):format(tier, q.x, q.z))
			end
		end
		check(#y.strings == 1, ("t%d: the paddock string of bulbs lost a pole"):format(tier))
	end
end

-- AI drivers (owner, 2026-12-01): five seats, all from the kart days on. The first unlocks with the
-- Shifter Kart (the same requirements, so another lane moving the Shifter Kart moves it too); each
-- next one needs only the one before, so their pads share one HQ home and only one is ever up.
do
	local Economy = require("../src/shared/Config/Economy")
	local MAX = Economy.MAX_AI_DRIVERS
	check(MAX == 5, ("Economy.MAX_AI_DRIVERS is %d, wanted 5"):format(MAX))
	local levels: { [number]: string } = {}
	local count = 0
	for _, it in Catalog.Items do
		local n = it.effects.aiDrivers
		if n then
			count += 1
			check(levels[n] == nil, ("two driver items give aiDrivers = %d"):format(n))
			levels[n] = it.id
			check(it.id == "a_driver" .. n, ("%s gives aiDrivers = %d (wanted id a_driver%d: saves keep the ids)"):format(it.id, n, n))
			check(it.rebirth == 0, it.id .. " must be a season-one item")
		end
	end
	check(count == MAX, ("%d driver items, wanted %d"):format(count, MAX))
	local function sameSet(a: { string }, b: { string }): boolean
		local set: { [string]: boolean } = {}
		for _, r in a do
			set[r] = true
		end
		for _, r in b do
			if not set[r] then
				return false
			end
			set[r] = nil
		end
		return next(set) == nil
	end
	local d1, kart = Catalog.ById.a_driver1, Catalog.ById.v_RacingKart
	check(d1 ~= nil and kart ~= nil and sameSet(d1.requires, kart.requires), "a_driver1 must need exactly what the Shifter Kart needs")
	for k = 2, MAX do
		local it = Catalog.ById["a_driver" .. k]
		check(it ~= nil and #it.requires == 1 and it.requires[1] == "a_driver" .. (k - 1), ("a_driver%d must need only a_driver%d"):format(k, k - 1))
		check(it == nil or it.price > Catalog.ById["a_driver" .. (k - 1)].price, ("a_driver%d must cost more than the one before"):format(k))
	end
	for k = 1, MAX do
		local id = "a_driver" .. k
		check(Land.canShow(id, 1, 0), id .. " must be able to show on the Kart Circuit with the container camp")
		-- every driver pad that shows sits on the one driver home of that tier and stage
		for tier = 1, 4 do
			for stage = 0, 6 do
				local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
				local p1 = L.items.a_driver1
				local p = L.items[id]
				if p and p1 then
					check(math.abs(p.x - p1.x) < 0.01 and math.abs(p.z - p1.z) < 0.01, ("t%d s%d: %s pad is not on the driver home"):format(tier, stage, id))
				end
			end
		end
	end
	-- walking the chain, the shop never offers two drivers at once
	local owned: { [string]: boolean } = closure("a_driver1")
	for k = 1, MAX do
		local offered = {}
		for _, it in P.nextItems(owned, 0) do
			if it.effects.aiDrivers then
				table.insert(offered, it.id)
			end
		end
		check(#offered == 1 and offered[1] == "a_driver" .. k, ("with %d drivers the shop offers %s"):format(k - 1, table.concat(offered, ", ")))
		owned["a_driver" .. k] = true
	end
end

-- Item descriptions show on every device (the shop, the purchase celebration), so none names a
-- keyboard key: a phone has no Shift. Device-specific "how to" lines are the controllers' own
-- toasts (Sprint's hint, DriveInput's).
do
	local KEYS = { "Shift", "Ctrl", "Control", "Space", "Spacebar", "Enter", "Tab", "Alt" }
	for _, it in Catalog.Items do
		for _, k in KEYS do
			check(
				string.find(it.desc, "%f[%a]" .. k .. "%f[%A]") == nil,
				('%s: its description names the %s key: "%s"'):format(it.id, k, it.desc)
			)
		end
		check(
			string.find(it.desc, "%(hold ") == nil and string.find(it.desc, "%(press ") == nil,
			('%s: its description names a key: "%s"'):format(it.id, it.desc)
		)
	end
end

-- The Grand Prix Motorbike (owner, 2026-12-01: "I want at the end as well moto bikes, add it before
-- GP-1"): bought after the Formula 2 on the National Circuit, needed for the GP-1, and parked on
-- its own paddock stand in front of the HQ at every tier and stage (never an overflow row): the
-- stand clear of every other keep-out (the bicycles' stands, the buildings, the reflecting pool,
-- the Robux corner), on the starter land, its pad under the stand.
do
	local GarageSlots = require("../src/shared/Config/GarageSlots")
	local Vehicles = require("../src/shared/Config/Vehicles")
	local moto = Vehicles.ById.Moto
	check(moto ~= nil and moto.class == "Motorbike" and moto.seat == "Bike", "the Grand Prix Motorbike must be a Motorbike-class bike")
	if moto then
		check(moto.minTrackTier >= 3, "the motorbike is ridden from the National Circuit on")
		check(moto.order > Vehicles.ById.F2.order and moto.order < Vehicles.ById.F1.order, "the motorbike sits between the Formula 2 and the GP-1")
		check(moto.vmax > Vehicles.ById.F2.vmax and moto.vmax < Vehicles.ById.F1.vmax, "the motorbike's top speed sits between the Formula 2's and the GP-1's")
		check(moto.lapMult > Vehicles.ById.F2.lapMult and moto.lapMult < Vehicles.ById.F1.lapMult, "the motorbike's lap pay sits between the Formula 2's and the GP-1's")
	end
	local item = Catalog.ById.v_Moto
	check(item ~= nil and item.effects.vehicle == "Moto", "v_Moto sells the motorbike")
	if item then
		check(item.price >= 500000 and item.price <= 3500000, ("the motorbike costs %d (wanted 500,000 .. 3,500,000)"):format(item.price))
		check(item.price > Catalog.ById.v_F2.price and item.price < Catalog.ById.v_F1.price, "the motorbike's price sits between the Formula 2's and the GP-1's")
		local req: { [string]: boolean } = {}
		for _, r in item.requires do
			req[r] = true
		end
		check(req.v_F2 == true and req.t_national == true, "the motorbike needs the Formula 2 and the National Circuit")
		local gp = Catalog.ById.v_F1
		local gpReq: { [string]: boolean } = {}
		for _, r in gp.requires do
			gpReq[r] = true
		end
		check(gpReq.v_Moto == true and gpReq.t_gp == true, "the GP-1 needs the motorbike and the Grand Prix circuit")
		-- buyable once the Formula 2 and the National Circuit are owned, not before
		local owned: { [string]: any } = {}
		for id in closure("v_F2") do
			owned[id] = true
		end
		owned.v_F2 = true
		local without = table.clone(owned)
		without.t_national = nil
		check(not P.available(without, 0, "v_Moto"), "the motorbike is buyable before the National Circuit")
		for id in closure("t_national") do
			owned[id] = true
		end
		owned.t_national = true
		check(P.available(owned, 0, "v_Moto"), "the motorbike is not buyable with the Formula 2 and the National Circuit")
		check(not P.available(owned, 0, "v_F1"), "the GP-1 is buyable without the motorbike")
	end
	-- its stand: one spot at every tier, its own row
	local row = GarageSlots.STANDS_MOTO
	local mr = GarageSlots.standRect(row)
	check(mr.x0 >= GarageSlots.standRect(GarageSlots.STANDS_HQ).x1 + 2, "the motorbike's stand runs into the bicycles' stands")
	local rc = GarageSlots.ROBUX_CORNER
	check(mr.x1 <= rc.x0 - 2, "the motorbike's stand runs into the Robux corner")
	check(Land.inside(Land.rect(0), mr.x0, mr.z0, 4) and Land.inside(Land.rect(0), mr.x1, mr.z1, 4), "the motorbike's stand is off the starter land")
	for tier = 0, 4 do
		local st = GarageSlots.standOf("Moto", tier)
		check(GarageSlots.rowOf("Moto", tier) == row and st ~= nil and st.x == row.stands[1].x and st.z == row.nose, ("t%d: the motorbike is not on its own stand"):format(tier))
		for stage = 0, 6 do
			local slots = GarageSlots.forVehicle("Moto", stage, tier)
			check(#slots == 1 and slots[1].kind == "Bike" and slots[1].key == "stand_Moto", ("t%d s%d: the motorbike has no stand slot"):format(tier, stage))
			local home = Land.vehicleHome("Moto", tier, stage)
			check(home ~= nil and home.x == st.x and home.z == row.padZ and home.z < row.nose and home.z > mr.z0, ("t%d s%d: the motorbike's pad is not under its stand"):format(tier, stage))
			-- its ghost: nose on the stand's nose line, the body behind it, inside the stand's rect
			local gx, gz, yaw = GarageSlots.ghostSpot("Moto", stage, tier, 6.67)
			check(gx == st.x and yaw == 180 and gz ~= nil and math.abs((gz :: number) + 6.67 / 2 - row.nose) < 0.01 and (gz :: number) - 6.67 / 2 > mr.z0, ("t%d s%d: the motorbike's ghost leaves its stand"):format(tier, stage))
			-- every other keep-out stays off the stand behind its nose line (its own is the stand plus 1
			-- all round; the name plate ahead of the nose stands against the factory's glazing like the
			-- bicycles' plates)
			for _, k in Land.keepOuts(tier, stage) do
				local own = math.abs(k.x0 - (mr.x0 - 1)) < 1e-6 and math.abs(k.z0 - (mr.z0 - 1)) < 1e-6
				if not own then
					local hit = k.x0 < mr.x1 and mr.x0 < k.x1 and k.z0 < row.nose and mr.z0 < k.z1
					check(not hit, ("t%d s%d: keep-out X %.0f..%.0f Z %.0f..%.0f runs into the motorbike's stand"):format(tier, stage, k.x0, k.x1, k.z0, k.z1))
				end
			end
		end
	end
end

if failures > 0 then
	error(("%d progression check(s) failed"):format(failures))
end
print("progression checks passed")
