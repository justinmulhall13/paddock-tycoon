--!nocheck
-- Where the owner's vehicles park, in Services/Garage: the REAL relayout (driven through
-- Garage.init's own triggers: the plot's BuiltAt, PlayerData.Changed and the 1.5 s fallback) with
-- the real Catalog, GarageSlots, Land, Progress, Tracks and Vehicles, against a plot-local stand-in
-- for the built plot (floors the rays hit, boxes the overlap query finds) and stand-ins for Plots,
-- PlayerData, VehicleService, BodyKit, Net and Builder. The display and ghost drawing are swapped
-- for counters (a test hook). From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/garage.luau -a "$(cat src/server/Services/Garage.luau)"
--
-- Checks (owner, play-test 2026-12-01: "why tf is the GP-1 over here off to the side. It needs to
-- be in a garage"):
--   S1 the admin grant from mid-game: halfway through the HQ's rebuild (no new lifts yet) the
--      1.5 s fallback lays out and the GP-1 goes to the overflow row; once the garage row is built
--      every owned car is in its own bay, the bikes on their stands, the Sky Shuttle on its
--      helipad, nothing in an overflow row, no "no clean slot" warning, and nothing in the Robux
--      corner but the Robux cars. (Before the fix the GP-1 stayed by the Robux pads: its bay kept
--      clear of the next storey's buy pad, which stands upstairs over it.)
--   S2 buying everything one item at a time, four seasons from an empty save: after every layout
--      each owned car is in its own bay
--   S3 the overflow row is only a fallback: a stray part in the GP-1's bay sends it to the row; once
--      the part is gone the next layout of the same built plot brings it home, and nothing else is
--      drawn again
--   S4 no overflow slot at any HQ stage puts even the widest car in the Robux corner
--   S5 the drive chooser (owner, 2026-12-02: "when you click e on a car it should prompt take to
--      track of take outside for a drive"): E or a click on an owned car or bike only offers the
--      chooser (GarageOffer), never takes it out; the Sky Shuttle flies straight away and a locked
--      Robux car offers nothing; the GarageDrive pick runs Take to track (VehicleService.spawn)
--      or Drive outside (driveOut): a car in its bay on the lane in front of it facing the gate,
--      a bike from its stand at the first free gate spot (the next one when a car stands there);
--      refused: an unknown choice, someone else's display or another player, out of reach,
--      seated, a locked Robux car, the Sky Shuttle, and a second pick inside the rate limit
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3 = Shim.Vector3
local Catalog = require("../../src/shared/Config/Catalog")
local GarageSlots = require("../../src/shared/Config/GarageSlots")
local Land = require("../../src/shared/Config/Land")
local Progress = require("../../src/shared/Config/Progress")
local Shop = require("../../src/shared/Config/Shop")
local Tracks = require("../../src/shared/Config/Tracks")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/garage.luau -a "$(cat src/server/Services/Garage.luau)"'
local HOOK = [[
Garage.__t = { relayout = relayout, stateOf = stateOf, states = states, prepared = prepared, onUse = onUse, onChoice = onChoice }
-- swaps the display and ghost drawing (Instances, billboards, prompts) for the test's stand-ins
function Garage.__t.drawWith(display, ghosts)
	buildDisplay, refreshGhosts = display, ghosts
end]]
local source = SvcLoad.source((...), "Garage", USAGE, HOOK)
local C = SvcLoad.checker("garage")
local check = C.check

-- the Robux corner (GarageSlots.ROBUX_CORNER once it exists)
local CORNER = GarageSlots.ROBUX_CORNER or { x0 = 70, x1 = 118, z0 = -250, z1 = -203 }

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { owned = {}, rebirths = 0 })
local warnings = {}

local function signal()
	return SvcLoad.signal(sched)
end

-- ─────────────────────────────── the built plot ───────────────────────────────
-- Plot-local and world space are the same (the plot's origin is the identity). `built` is what
-- the plot shows: the HQ (its stage) and the garage row (its stage and the cars it has lifts for),
-- which a rebuild brings up to date one layer at a time.
local built = { stage = 0, owned = {}, rowStage = 0, rowOwned = {} }
local floors = {} -- { x0, x1, z0, z1, top }
local obstacles = {} -- { x0, x1, y0, y1, z0, z1 }

local function rectAt(x, z, hx, hz, top)
	return { x0 = x - hx, x1 = x + hx, z0 = z - hz, z1 = z + hz, top = top }
end

local function rebuildFloors()
	floors = { { x0 = -400, x1 = 400, z0 = -400, z1 = 400, top = 0 } }
	local g = math.clamp(built.stage, 0, 2)
	if g == 0 then
		table.insert(floors, { x0 = 2, x1 = 12, z0 = -199, z1 = -178, top = 0.5 }) -- the container
	elseif g == 1 then
		table.insert(floors, { x0 = -28, x1 = 28, z0 = -222, z1 = -170, top = 0.3 }) -- the workshop
	else
		table.insert(floors, { x0 = -70, x1 = 70, z0 = -228, z1 = -170, top = 0.4 }) -- the factory
	end
	local rg = math.clamp(built.rowStage, 0, 2)
	for _, b in GarageSlots.BAYS do
		if built.rowOwned["v_" .. b.vehicle] and GarageSlots.bayBuilt(b.vehicle, built.rowStage, built.rowOwned) then
			if rg == 0 then
				table.insert(floors, rectAt(b.x, GarageSlots.CAR_Z, 5.5, 10, GarageSlots.PALLET_TOP))
			elseif rg == 1 then
				if math.abs(b.x) > 28 then -- a lean-to outside the workshop
					table.insert(floors, { x0 = b.x - 6.6, x1 = b.x + 6.6, z0 = -199.6, z1 = -170, top = 0.3 })
				end
				table.insert(floors, rectAt(b.x, GarageSlots.CAR_Z, 5.5, 10, GarageSlots.floorY(1)))
			elseif b.vehicle ~= "Hypercar" then
				table.insert(floors, rectAt(b.x, GarageSlots.CAR_Z, 5.5, 10, GarageSlots.floorY(2)))
			end
		end
	end
	-- the Aero-Formula's plinth
	table.insert(floors, { x0 = 84, x1 = 106, z0 = -249, z1 = -227, top = 1 })
	if built.owned.f_helipad and built.stage >= GarageSlots.HELIPAD_STAGE then
		local h = GarageSlots.HELIPAD
		table.insert(floors, rectAt(h.x, h.z, 17, 17, GarageSlots.helipadParkY(built.stage)))
	end
end

local function rowSig()
	local flags = {}
	for _, b in GarageSlots.BAYS do
		table.insert(flags, if built.rowOwned["v_" .. b.vehicle] then "1" else "0")
	end
	return "s" .. built.rowStage .. table.concat(flags) .. (if built.rowOwned.f_bay2 then "b" else "")
end

local layers = {
	Name = "Layers",
	GetChildren = function()
		local hqSig, gSig = "s" .. built.stage, rowSig()
		return {
			{
				Name = "HQ",
				GetAttribute = function()
					return hqSig
				end,
			},
			{
				Name = "GarageRow",
				GetAttribute = function()
					return gSig
				end,
			},
		}
	end,
}

local attrs, attrSigs = {}, {}
local function attrSig(name)
	local s = attrSigs[name]
	if not s then
		s = signal()
		attrSigs[name] = s
	end
	return s
end
local plotModel = {
	Name = "Plot_2",
	FindFirstChild = function(_, name)
		return if name == "Layers" then layers else nil
	end,
	GetAttribute = function(_, k)
		return attrs[k]
	end,
	SetAttribute = function(_, k, v)
		attrs[k] = v
		attrSig(k)._fire()
	end,
	GetAttributeChangedSignal = function(_, k)
		return attrSig(k)
	end,
}

local vehiclesFolder = {
	Name = "Vehicles",
	ChildAdded = signal(),
	ChildRemoved = signal(),
}

local function noop() end

local owner = {
	UserId = 11,
	Name = "Owner",
	Parent = true,
	Character = nil,
	GetAttribute = function()
		return nil
	end,
	GetAttributeChangedSignal = function()
		return signal()
	end,
}

local plot = {
	index = 2,
	owner = owner,
	origin = Shim.CFrame.new(),
	team = { id = "Red", primary = "#E10600", secondary = "#15151E", accent = "#FFFFFF" },
	model = plotModel,
}

-- ─────────────────────────────── the mocked Roblox ───────────────────────────────

local workspaceMock = {
	GetServerTimeNow = function()
		return sched.now
	end,
	FindFirstChild = function(_, name)
		return if name == "Vehicles" then vehiclesFolder else nil
	end,
	-- the highest floor top between the ray's start and end whose rect holds it
	Raycast = function(_, from, dir)
		local lo = from.Y + dir.Y
		local best = nil
		for _, f in floors do
			if f.top <= from.Y + 1e-9 and f.top >= lo - 1e-9 and from.X >= f.x0 and from.X <= f.x1 and from.Z >= f.z0 and from.Z <= f.z1 then
				if best == nil or f.top > best then
					best = f.top
				end
			end
		end
		if best == nil then
			return nil
		end
		return { Position = Vector3.new(from.X, best, from.Z) }
	end,
	GetPartBoundsInBox = function(_, cf, size)
		local p = cf.Position
		local ax = cf:VectorToWorldSpace(Vector3.new(size.X / 2, 0, 0))
		local ay = cf:VectorToWorldSpace(Vector3.new(0, size.Y / 2, 0))
		local az = cf:VectorToWorldSpace(Vector3.new(0, 0, size.Z / 2))
		local hx = math.abs(ax.X) + math.abs(ay.X) + math.abs(az.X)
		local hy = math.abs(ax.Y) + math.abs(ay.Y) + math.abs(az.Y)
		local hz = math.abs(ax.Z) + math.abs(ay.Z) + math.abs(az.Z)
		for _, o in obstacles do
			if p.X - hx < o.x1 and o.x0 < p.X + hx and p.Y - hy < o.y1 and o.y0 < p.Y + hy and p.Z - hz < o.z1 and o.z0 < p.Z + hz then
				return {
					{
						Transparency = 0,
						IsDescendantOf = function()
							return false
						end,
					},
				}
			end
		end
		return {}
	end,
}

local function new()
	return {}
end
local color3 = {
	fromRGB = function(r, g, b)
		return { r, g, b }
	end,
	fromHex = function(h)
		return { h }
	end,
	new = function(r, g, b)
		return { r, g, b }
	end,
}

-- what the drive chooser's picks asked VehicleService for (S5)
local vs = { calls = {}, seated = false }

local Garage = SvcLoad.load(source, "Garage", {
	sched = sched,
	warnings = warnings,
	quiet = true,
	stubs = {
		["Shared.Config.Catalog"] = Catalog,
		["Shared.Config.GarageSlots"] = GarageSlots,
		["Shared.Config.Land"] = Land,
		["Shared.Config.Progress"] = Progress,
		["Shared.Config.Rewards"] = require("../../src/shared/Config/Rewards"),
		["Shared.Config.Shop"] = Shop,
		["Shared.Config.Tracks"] = Tracks,
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Util.Format"] = Format,
		["Shared.Net.Net"] = net,
		["Shared.Vehicle.BodyKit"] = { paint = noop },
		[".Build.Builder"] = {
			spots = function()
				return {}
			end,
		},
		["Services.PlayerData"] = PD,
		["Services.Plots"] = {
			list = { plot },
			of = function()
				return plot
			end,
			Released = signal(),
		},
		["Services.VehicleService"] = {
			active = function()
				return nil
			end,
			occupied = function()
				return vs.seated
			end,
			spawn = function(who, id)
				table.insert(vs.calls, { kind = "spawn", who = who, id = id })
				return true, nil
			end,
			driveOut = function(who, id, cf)
				table.insert(vs.calls, { kind = "driveOut", who = who, id = id, cf = cf })
				return true, nil
			end,
			despawn = noop,
		},
	},
	services = {
		CollectionService = { AddTag = noop },
		MarketplaceService = {},
		TextService = {
			GetTextSize = function()
				return { X = 100, Y = 20 }
			end,
		},
		Players = {
			GetPlayers = function()
				return { owner }
			end,
			GetPlayerByUserId = function(_, id)
				return if id == owner.UserId then owner else nil
			end,
			PlayerAdded = signal(),
			PlayerRemoving = signal(),
		},
	},
	globals = {
		workspace = workspaceMock,
		Font = { fromEnum = new, new = new },
		Color3 = color3,
		Vector2 = {
			new = function(x, y)
				return { X = x, Y = y }
			end,
		},
		RaycastParams = { new = new },
		OverlapParams = { new = new },
	},
})
local T = Garage.__t
assert(T and T.states and T.prepared and T.drawWith, "Garage test hook missing")

local drawn = 0
T.drawWith(function()
	drawn += 1
	return {
		Destroy = noop,
		FindFirstChild = function()
			return nil
		end,
	}
end, noop)

-- footprints as Garage.prepare measures the BodyKit templates (2026-12-01): w, l, h
local FOOTPRINT = {
	RentalKart = { 6.10, 6.99, 1.64 },
	RacingKart = { 7.03, 6.60, 1.54 },
	F4 = { 5.65, 12.24, 2.41 },
	F3 = { 6.18, 14.47, 3.23 },
	F2 = { 6.30, 15.18, 3.28 },
	Moto = { 1.93, 6.67, 3.43 },
	F1 = { 6.58, 16.50, 3.28 },
	F1Evo = { 6.58, 16.50, 3.28 },
	F1Champion = { 6.58, 16.50, 3.28 },
	Heritage76 = { 7.14, 12.97, 3.73 },
	Hypercar = { 10.13, 18.99, 4.32 },
}
local WIDEST = FOOTPRINT.Hypercar
for _, v in Vehicles.List do
	local f = FOOTPRINT[v.id]
	if not f then
		local bike = not GarageSlots.BayOf[v.id] and not v.heli and v.id ~= "AeroFormula"
		f = { if bike then 2.2 else 6.6, 0.97 * v.length, 3 }
	end
	T.prepared[v.id] = { id = v.id, cx = 0, cz = 0, w = f[1], l = f[2], h = f[3], contacts = {} }
end

-- ─────────────────────────────── helpers ───────────────────────────────

local s = PD.join(owner, { owned = {}, rebirths = 0 })
local owned = s.data.owned
s.derived = Progress.derive(owned)

local function ps()
	return T.states[plot.index]
end

-- the plot as built from what is owned now, every layer at once (PlotBuild's rebuild), then its
-- BuiltAt stamp
local function buildAll()
	built.stage = s.derived.facilityStage
	built.owned = table.clone(owned)
	built.rowStage = built.stage
	built.rowOwned = table.clone(owned)
	rebuildFloors()
	plotModel:SetAttribute("BuiltAt", sched.now)
end

local function buy(id)
	owned[id] = true
	s.derived = Progress.derive(owned)
	PD.Changed._fire(owner, "owned")
	PD.Changed._fire(owner, "derived")
end

local function slotOf(id)
	local d = ps().displays[id]
	return d and d.placement.slot.key
end

local function overlapsCorner(r)
	return r.x0 < CORNER.x1 and CORNER.x0 < r.x1 and r.z0 < CORNER.z1 and CORNER.z0 < r.z1
end

-- every owned car in its own bay; returns the first one that isn't (and where it is)
local function strayCar()
	for _, v in Vehicles.List do
		if GarageSlots.BayOf[v.id] and not v.pass and owned[Catalog.vehicleItemId(v.id)] then
			local k = slotOf(v.id)
			if k ~= "bay_" .. v.id then
				return v.id, tostring(k)
			end
		end
	end
	return nil, nil
end

local function warned(pattern)
	for _, w in warnings do
		if string.find(w, pattern, 1, true) then
			return w
		end
	end
	return nil
end

-- the checks every finished layout passes
local ROBUX_OK = { corner_Hypercar = true, plinth_AeroFormula = true }
local function checkSettled(label)
	local id, at = strayCar()
	check(id == nil, "%s: the %s is at %s, not in its own bay", label, tostring(id), tostring(at))
	for key, d in ps().displays do
		local sk = d.placement.slot.key
		check(d.placement.slot.kind ~= "Any", "%s: %s stands in the overflow row (%s)", label, key, sk)
		if overlapsCorner(d.placement.rect) then
			check(ROBUX_OK[sk] == true, "%s: %s stands in the Robux corner (%s)", label, key, sk)
		end
		local v = d.vehicle
		if not v.pass and not GarageSlots.BayOf[v.id] and not v.heli and v.id ~= "AeroFormula" then
			check(string.sub(sk, 1, 6) == "stand_", "%s: the bike %s is at %s, not on its stand", label, key, sk)
		end
	end
	if owned.v_Helicopter and owned.f_helipad and s.derived.facilityStage >= GarageSlots.HELIPAD_STAGE then
		check(slotOf("Helicopter") == "helipad_Helicopter", "%s: the Sky Shuttle is at %s, not on its helipad", label, tostring(slotOf("Helicopter")))
	end
	local w = warned("no clean slot")
	check(w == nil, "%s: warned %s", label, tostring(w))
end

-- ─────────────────────────────── S1: the admin grant from mid-game ───────────────────────────────

Garage.init()
sched.advance(0.1)
check(ps() ~= nil, "S1: no plot state after init")

-- buy cheapest first, one rebuild after each, until the Formula 2 is owned
do
	local guard = 0
	while not owned.v_F2 do
		local nxt = Progress.nextItems(owned, 0)[1]
		assert(nxt, "S1: nothing left to buy before the Formula 2")
		buy(nxt.id)
		buildAll()
		sched.advance(0.1)
		guard += 1
		assert(guard < 400, "S1: never reached the Formula 2")
	end
	checkSettled("S1 before the grant")
end

-- the grant: every item of this season at once, then PlotBuild's rebuild, one layer at a time
do
	table.clear(warnings)
	for _, it in Catalog.Items do
		if it.rebirth <= s.data.rebirths then
			owned[it.id] = true
		end
	end
	s.derived = Progress.derive(owned)
	PD.Changed._fire(owner, "owned")
	PD.Changed._fire(owner, "derived")
	sched.advance(1 / 60)
	-- the HQ is rebuilt for the new stage; the garage row (the new cars' lifts) not yet
	built.stage = s.derived.facilityStage
	built.owned = table.clone(owned)
	rebuildFloors()
	sched.advance(1.6) -- the 1.5 s fallback lays out against the half-built plot
	local mid = slotOf("F1")
	check(mid ~= nil and string.sub(mid, 1, 7) == "eastRow", "S1: halfway through the rebuild the GP-1 should be in the overflow row (the fallback layout ran), it is at %s", tostring(mid))
	-- the garage row is built, then BuiltAt
	built.rowStage = built.stage
	built.rowOwned = table.clone(owned)
	rebuildFloors()
	plotModel:SetAttribute("BuiltAt", sched.now)
	sched.advance(1)
	check(s.derived.trackTier == 4 and s.derived.facilityStage == 4, "S1: the grant gave track tier %d and HQ stage %d (expected 4 and 4)", s.derived.trackTier, s.derived.facilityStage)
	check(slotOf("F1") == "bay_F1", "S1: after the grant the GP-1 is at %s, not in its bay", tostring(slotOf("F1")))
	checkSettled("S1 after the grant")
end

-- ─────────────────────────────── S3: the overflow row is only a fallback ───────────────────────────────
-- (on S1's granted, fully built plot)

do
	table.clear(warnings)
	local key0 = ps().layoutKey
	-- a stray part in the GP-1's bay, which no layer's Signature knows about
	table.insert(obstacles, { x0 = 33, x1 = 37, y0 = 4.6, y1 = 6, z0 = -190, z1 = -182 })
	PD.Changed._fire(owner, "passes")
	sched.advance(0.1)
	local out = slotOf("F1")
	check(out ~= nil and string.sub(out, 1, 7) == "eastRow", "S3: with its bay blocked the GP-1 should be in the overflow row, it is at %s", tostring(out))
	check(ps().layoutKey == key0, "S3: the layout key changed with the stray part (it must not)")
	local w = warned("F1 is in the overflow row")
	check(w ~= nil and string.find(w, "bay_F1 box", 1, true) ~= nil, "S3: no overflow warning naming the GP-1's blocked bay (got %s)", tostring(w))
	table.clear(obstacles)
	local before = drawn
	PD.Changed._fire(owner, "passes")
	sched.advance(0.1)
	check(slotOf("F1") == "bay_F1", "S3: the GP-1 stayed at %s after its bay cleared (same built plot)", tostring(slotOf("F1")))
	check(drawn - before == 1, "S3: %d displays drawn again when the GP-1 came home (expected 1)", drawn - before)
	checkSettled("S3 after the bay cleared")
end

-- ─────────────────────────────── S2: buying one item at a time ───────────────────────────────

for rb = 0, 3 do
	table.clear(owned)
	s.data.rebirths = rb
	s.derived = Progress.derive(owned)
	buildAll()
	sched.advance(0.1)
	local count, failedAt = 0, nil
	while true do
		local nxt = Progress.nextItems(owned, rb)[1]
		if not nxt then
			break
		end
		table.clear(warnings)
		buy(nxt.id)
		buildAll()
		sched.advance(0.1)
		count += 1
		local id, at = strayCar()
		if id and not failedAt then
			failedAt = ("+%s (#%d): the %s is at %s"):format(nxt.id, count, id, at)
		end
		local w = warned("no clean slot")
		if w and not failedAt then
			failedAt = ("+%s (#%d): %s"):format(nxt.id, count, w)
		end
		assert(count < 500, "S2: the season never ends")
	end
	check(failedAt == nil, "S2 season %d (rebirth %d): %s", rb + 1, rb, tostring(failedAt))
	check(Progress.isComplete(owned, rb), "S2 season %d: the plot is not complete after %d purchases", rb + 1, count)
	checkSettled(("S2 season %d complete"):format(rb + 1))
end

-- ─────────────────────────────── S4: no overflow slot in the Robux corner ───────────────────────────────

for stage = 0, 6 do
	for _, slot in GarageSlots.overflow(stage) do
		for _, off in slot.slide do
			local x, z = GarageSlots.centre(slot, off, WIDEST[2])
			local r = GarageSlots.rect(x, z, slot.yaw, WIDEST[1], WIDEST[2])
			check(not overlapsCorner(r), "S4: stage %d overflow slot %s (slide %.1f) puts the Hypercar in the Robux corner (x %.1f..%.1f)", stage, slot.key, off, r.x0, r.x1)
		end
	end
end

-- ─────────────────────────────── S5: the drive chooser ───────────────────────────────
-- (on S2's last season, every item owned and built)

do
	local function at(x, y, z)
		return {
			Position = Vector3.new(x, y, z),
			IsA = function(_, c)
				return c == "BasePart"
			end,
		}
	end
	local root = at(0, 0, 0)
	owner.Character = {
		FindFirstChild = function(_, n)
			return if n == "HumanoidRootPart" then root else nil
		end,
	}
	-- stand by a display (where its prompt hangs while the stand-in model has no anchor)
	local function standBy(id)
		local d = ps().displays[id]
		local pl = d.placement
		root.Position = Vector3.new(pl.x + 2, pl.floorY + 1, pl.z)
		return d
	end
	local function later()
		sched.advance(1)
	end
	local function offers()
		return #net.of("GarageOffer", owner)
	end
	local function lastCall()
		return vs.calls[#vs.calls]
	end
	local pick = net.handlers.GarageDrive
	check(type(pick) == "function", "S5: no GarageDrive handler")
	pick = pick or noop

	-- E on the GP-1 in its bay: the chooser is offered, nothing is taken out
	local car = standBy("F1")
	check(car.placement.slot.key == "bay_F1", "S5: the GP-1 is at %s, not in its bay", car.placement.slot.key)
	local n0 = offers()
	T.onUse(ps(), "F1", owner)
	check(offers() == n0 + 1, "S5: E on the GP-1 sent no GarageOffer")
	check(#vs.calls == 0, "S5: E on the GP-1 took it out (%s) instead of offering the chooser", tostring(lastCall() and lastCall().kind))
	local sent = net.of("GarageOffer", owner)[offers()]
	if sent then
		check(sent.args[1] == car.model, "S5: the offer names the wrong display")
		local o = sent.args[2]
		check(type(o) == "table" and o.name == car.vehicle.name and o.ride == false and type(o.reach) == "number", "S5: the GP-1's offer is %s", tostring(o))
	end

	-- Drive outside from the bay: on the lane in front of it, nose to -X (toward the gate)
	later()
	pick(owner, car.model, "Outside")
	local c = lastCall()
	check(c ~= nil and c.kind == "driveOut" and c.id == "F1", "S5: Drive outside on the GP-1 did not drive it out")
	if c and c.cf then
		local bay = GarageSlots.BayOf.F1
		local x, z = Land.driveOutSpot(bay.x)
		local p = c.cf.Position
		check(math.abs(p.X - x) < 1e-6 and math.abs(p.Z - z) < 1e-6, "S5: the GP-1 drove out at (%.1f, %.1f), not on the lane in front of its bay (%.1f, %.1f)", p.X, p.Z, x, z)
		check(c.cf.LookVector.X < -0.99, "S5: the GP-1 drove out facing (%.2f, %.2f), not along the lane toward the gate", c.cf.LookVector.X, c.cf.LookVector.Z)
	end

	-- Take to track: the start line path
	later()
	pick(owner, car.model, "Track")
	c = lastCall()
	check(c ~= nil and c.kind == "spawn" and c.id == "F1", "S5: Take to track on the GP-1 did not call VehicleService.spawn")

	-- a second pick inside the rate limit does nothing
	local before = #vs.calls
	pick(owner, car.model, "Track")
	check(#vs.calls == before, "S5: a second pick at once was not rate limited")

	-- refusals: an unknown choice, a display that is not one, another player, out of reach, seated
	later()
	pick(owner, car.model, "Fly")
	later()
	pick(owner, {}, "Track")
	later()
	pick(owner, nil, "Outside")
	later()
	local stranger = { UserId = 99, Name = "Stranger", Parent = true, Character = owner.Character }
	pick(stranger, car.model, "Track")
	later()
	root.Position = Vector3.new(car.placement.x + 40, 1, car.placement.z)
	pick(owner, car.model, "Outside")
	later()
	standBy("F1")
	vs.seated = true
	pick(owner, car.model, "Outside")
	vs.seated = false
	check(#vs.calls == before, "S5: a refused pick still took a vehicle out (%d calls)", #vs.calls - before)

	-- a click reaches further than the prompt: the chooser it opens (and its pick) reaches as far
	-- as the click came from, capped; E afterwards brings it back to the prompt's reach
	later()
	root.Position = Vector3.new(car.placement.x + 22, car.placement.floorY + 1, car.placement.z)
	local nc = offers()
	T.onUse(ps(), "F1", owner, true)
	local co = net.of("GarageOffer", owner)[offers()]
	check(offers() == nc + 1 and co and co.args[2].reach >= 22, "S5: a click from 22 studs offered a reach of %s", tostring(co and co.args[2].reach))
	later()
	pick(owner, car.model, "Track")
	c = lastCall()
	check(#vs.calls == before + 1 and c and c.kind == "spawn", "S5: the pick after a click from 22 studs was refused")
	before = #vs.calls
	later()
	T.onUse(ps(), "F1", owner)
	later()
	pick(owner, car.model, "Track")
	check(#vs.calls == before, "S5: after E the pick still counted from 22 studs")
	later()
	root.Position = Vector3.new(car.placement.x + 500, car.placement.floorY + 1, car.placement.z)
	T.onUse(ps(), "F1", owner, true)
	co = net.of("GarageOffer", owner)[offers()]
	check(co and co.args[2].reach <= 32 + 20, "S5: a click from 500 studs offered a reach of %s", tostring(co and co.args[2].reach))
	later()
	pick(owner, car.model, "Track")
	check(#vs.calls == before, "S5: a pick from 500 studs counted")
	standBy("F1")

	-- a bike on its stand: "Ride", and Drive outside starts at the first gate spot, nose to the gate
	local bikeId = nil
	for key, d in ps().displays do
		if string.sub(d.placement.slot.key, 1, 6) == "stand_" and not d.locked then
			bikeId = key
			break
		end
	end
	check(bikeId ~= nil, "S5: no bike on a stand")
	if bikeId then
		local bike = standBy(bikeId)
		later()
		local n1 = offers()
		T.onUse(ps(), bikeId, owner)
		local o = net.of("GarageOffer", owner)[offers()]
		check(offers() == n1 + 1 and o and o.args[2].ride == (bike.vehicle.seat == "Bike"), "S5: the bike's offer is missing or not a Ride")
		later()
		pick(owner, bike.model, "Outside")
		c = lastCall()
		local g = Land.GATE_SPOTS[1]
		check(c ~= nil and c.kind == "driveOut" and c.id == bikeId, "S5: Drive outside on the %s did not drive it out", bikeId)
		if c and c.cf then
			local p = c.cf.Position
			check(math.abs(p.X - g.x) < 1e-6 and math.abs(p.Z - g.z) < 1e-6, "S5: the %s drove out at (%.1f, %.1f), not at the first gate spot", bikeId, p.X, p.Z)
			check(c.cf.LookVector.Z < -0.99, "S5: the %s at the gate does not face the gate", bikeId)
		end
		-- a car standing on the first gate spot: the next one
		table.insert(obstacles, { x0 = g.x - 2, x1 = g.x + 2, y0 = 0, y1 = 3, z0 = g.z - 4, z1 = g.z + 4 })
		later()
		pick(owner, bike.model, "Outside")
		c = lastCall()
		local g2 = Land.GATE_SPOTS[2]
		if c and c.cf then
			local p = c.cf.Position
			check(math.abs(p.X - g2.x) < 1e-6 and math.abs(p.Z - g2.z) < 1e-6, "S5: with the first gate spot taken the %s drove out at (%.1f, %.1f), not the second", bikeId, p.X, p.Z)
		end
		table.clear(obstacles)
	end

	-- the Sky Shuttle flies straight away (no chooser) and refuses a pick
	if ps().displays.Helicopter then
		standBy("Helicopter")
		later()
		local n2, k = offers(), #vs.calls
		T.onUse(ps(), "Helicopter", owner)
		check(offers() == n2, "S5: the Sky Shuttle offered the chooser")
		c = lastCall()
		check(#vs.calls == k + 1 and c.kind == "spawn" and c.id == "Helicopter", "S5: Fly did not take the Sky Shuttle out")
		later()
		pick(owner, ps().displays.Helicopter.model, "Outside")
		check(#vs.calls == k + 1, "S5: a pick on the Sky Shuttle took it out")
	end

	-- a locked Robux car (its pass not owned) offers nothing and refuses a pick
	local locked = nil
	for key, d in ps().displays do
		if d.locked then
			locked = key
		end
	end
	check(locked ~= nil, "S5: no locked Robux car on show")
	if locked then
		standBy(locked)
		later()
		local n3, k = offers(), #vs.calls
		T.onUse(ps(), locked, owner)
		later()
		pick(owner, ps().displays[locked].model, "Track")
		check(offers() == n3 and #vs.calls == k, "S5: the locked %s offered the chooser or went out", locked)
	end
end

check(#sched.errors == 0, "task errors: %s", table.concat(sched.errors, " | "))
C.finish()
