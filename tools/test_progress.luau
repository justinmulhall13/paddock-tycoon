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

-- the Robux pass cars sit the Kart Circuit out (too big for its hairpins) and drive every other tier
do
	local Vehicles = require("../src/shared/Config/Vehicles")
	for _, id in { "Hypercar", "AeroFormula" } do
		local v = Vehicles.ById[id]
		check(Vehicles.allowedOn(v, 0) and not Vehicles.allowedOn(v, 1) and Vehicles.allowedOn(v, 2) and Vehicles.allowedOn(v, 4), id .. ": allowed on every plot track but the Kart Circuit")
	end
	check(Vehicles.allowedOn(Vehicles.ById.RentalKart, 1) and not Vehicles.allowedOn(Vehicles.ById.F4, 1), "Kart Circuit: karts yes, Formula Junior not yet")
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
for tier = 0, 4 do
	local trackLand = Land.trackLevel(tier)
	local sx, sz = Land.spawn(tier)
	check(Land.inside(Land.rect(trackLand), sx, sz, -2), ("tier %d spawn (%d, %d) is off the owned land"):format(tier, sx, sz))
	for stage = 0, 6 do
		local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
		type Entry = { id: string, x: number, z: number }
		local list: { Entry } = { { id = "SPAWN", x = sx, z = sz } }
		for _, it in Catalog.Items do
			-- (every vehicle's pad stands from the start, locked until it can be bought)
			if Land.canShow(it.id, tier, stage) or it.effects.vehicle then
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
					table.insert(list, { id = it.id, x = p.x, z = p.z })
				end
			end
		end
		for i, r in L.robux do
			check(Land.inside(Land.rect(trackLand), r.x, r.z, -PAD_R), ("t%d s%d: Robux pad %d is off the owned land"):format(tier, stage, i))
			table.insert(list, { id = "ROBUX" .. i, x = r.x, z = r.z })
		end
		check(#L.robux >= 4, ("t%d s%d: only %d Robux pads"):format(tier, stage, #L.robux))
		for i = 1, #list do
			for j = i + 1, #list do
				local a, b = list[i], list[j]
				local dist = math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2)
				if dist < GAP then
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
	for tier = 0, GarageSlots.FRONT_MAX_TIER do
		local sx, sz = Land.spawn(tier)
		for _, r in Land.frontRects(tier) do
			check(rectDist(r, sx, sz) >= 4.5, ("t%d: the spawn mat runs into a front rect"):format(tier))
		end
		check(not overlap(Land.trackLink(tier).rect, cartRect) and not overlap(Land.trackLink(tier).rect, sr), ("t%d: the track link runs into the cart or the rack"):format(tier))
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
		-- the track link reaches the track (or the pit lane) east of the spawn mat, inside the bare apron
		for _, pit in { false, true } do
			local link = Land.trackLink(tier, pit and tier >= 3)
			local r = link.rect
			check(not inRect(r, sx, sz, 4.5 + 1) and r.x0 > 0 and r.x1 <= 16, ("t%d: track link X %g..%g must clear the spawn mat and stay in the bare apron"):format(tier, r.x0, r.x1))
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
				if not v.pass then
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
						local row = GarageSlots.standsFor(tier)
						check(st ~= nil and p.x == (st :: any).x, ("t%d s%d: %s pad must stand at its own stand"):format(tier, stage, v.id))
						local gx, gz = GarageSlots.ghostSpot(v.id, stage, tier, v.length)
						if row.front then
							check(gx ~= nil and gz ~= nil and math.abs((gz :: number) - p.z) >= v.length / 2 + 4, ("t%d s%d: %s pad overlaps its bike"):format(tier, stage, v.id))
							-- by the start line: near the spawn and the track
							check(math.sqrt((p.x - sx) ^ 2 + (p.z - sz) ^ 2) <= 30 and math.abs(p.z - edge) <= 15, ("t%d: %s pad is not by the start line"):format(tier, v.id))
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

if failures > 0 then
	error(("%d progression check(s) failed"):format(failures))
end
print("progression checks passed")
