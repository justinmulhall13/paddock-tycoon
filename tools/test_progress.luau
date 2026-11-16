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
			if Land.canShow(it.id, tier, stage) then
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

if failures > 0 then
	error(("%d progression check(s) failed"):format(failures))
end
print("progression checks passed")
