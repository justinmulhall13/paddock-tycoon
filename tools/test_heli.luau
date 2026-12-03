--!strict
-- The Sky Shuttle (the rooftop helipad's helicopter): its flight model and its price.
--   luau tools/test_heli.luau          (from the repo root)
--
-- Flight: VehiclePhysics heliStep (spec.heli) on the shim's 6-DOF box, the hull VehicleService
-- builds as the chassis (its centre the CoM), integrated at 240 Hz under world gravity 196.2 with
-- the forces updated once per frame, like tools/test_physics.luau does the cars. The skid contacts
-- sit where BodyKit's template puts them. Checks: it sits still on its skids with the engine off;
-- the rotor must spool up before it can lift off; it climbs at the climb rate, holds its height
-- hands off, descends; flies forward to its top speed and no further; turns; lands upright and
-- softly on its skids (asked to, and by itself when the engine is cut in the air); never flips or
-- goes NaN under full inputs at 30, 60 and 144 fps.
-- Price: the cash price renders as $100B (no scientific notation), the item needs the helipad,
-- isn't sold for Robux, and is never part of a complete plot or the economy sim's shopping list.
local Shim = require("./lib/rbxshim")
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")
local VehiclePhysics = require("../src/shared/Vehicle/VehiclePhysics")
local Vehicles = require("../src/shared/Config/Vehicles")
local Catalog = require("../src/shared/Config/Catalog")
local Progress = require("../src/shared/Config/Progress")
local LapTimes = require("../src/shared/Config/LapTimes")
local Format = require("../src/shared/Util/Format")
local Core = require("./econ_core")

Shim.install(VehiclePhysics.new)

local Vector3: any = Shim.Vector3
local CFrame: any = Shim.CFrame
local S = VehicleSpecs.METERS_PER_STUD
local WORLD_G = 196.2
local PHYS_H = 1 / 240
local ID = "Helicopter"

local failures: { string } = {}
local function check(ok: boolean, what: string, ...: any)
	if not ok then
		table.insert(failures, string.format(what, ...))
	end
end

------------------------------------------------------------------------------------------------
-- rig

local spec = VehicleSpecs.get(ID)
local hp = spec.heli :: VehicleSpecs.Heli
assert(hp, "the Helicopter spec has no heli table")
-- the skid contacts of BodyKit's template, relative to the hull centre (the CoM)
local SKID_X, SKID_ZF, SKID_ZR, SKID_R = 2.7, -3.4, 3.2, 0.25

type Rig = {
	sim: VehiclePhysics.Sim,
	body: Shim.RigidBody,
	cast: VehiclePhysics.Cast,
	input: VehiclePhysics.Input,
	snap: VehiclePhysics.Body,
	acc: number,
	time: number,
	bad: string?,
	minUp: number,
}

local function makeRig(): Rig
	local mounts: { VehiclePhysics.Mount } = {}
	for _, m in { { "FL", -1, SKID_ZF, true }, { "FR", 1, SKID_ZF, true }, { "RL", -1, SKID_ZR, false }, { "RR", 1, SKID_ZR, false } } do
		table.insert(mounts, {
			name = m[1] :: string,
			offset = Vector3.new((m[2] :: number) * SKID_X, SKID_R - hp.hullY, (m[3] :: number) - hp.hullZ),
			radius = SKID_R,
			width = 0.3,
			steer = m[4] :: boolean,
			drive = false,
			front = m[4] :: boolean,
		})
	end
	local M = spec.massKg / 7.3 -- any Roblox mass works: this one checks the unit conversion
	local body = Shim.rigidBody(Vector3.new(hp.hullW, hp.hullH, hp.hullL), M, CFrame.new(0, hp.hullY, 0))
	local sim = VehiclePhysics.new(spec, mounts, { assists = "Standard", gearbox = "Auto" })
	local cf = Shim.cframeOf(body)
	return {
		sim = sim,
		body = body,
		cast = Shim.flatGround(),
		input = { throttle = 0, brake = 0, steer = 0, handbrake = false, hold = false, shiftUp = false, shiftDown = false, pitch = 0, lift = 0 },
		snap = { cframe = cf, com = cf.Position, velocity = Vector3.new(0, 0, 0), angularVelocity = Vector3.new(0, 0, 0), mass = M, worldGravity = WORLD_G },
		acc = 0,
		time = 0,
		bad = nil,
		minUp = 1,
	}
end

local function frame(rig: Rig, dt: number)
	local b = rig.body
	local cf = Shim.cframeOf(b)
	local snap = rig.snap
	snap.cframe = cf
	snap.com = cf.Position
	snap.velocity = Vector3.new(b.vx, b.vy, b.vz)
	snap.angularVelocity = Vector3.new(b.wx, b.wy, b.wz)
	local f, tq = rig.sim:step(dt, rig.input, snap, rig.cast)
	local fx, fy, fz, tx, ty, tz = f.X, f.Y, f.Z, tq.X, tq.Y, tq.Z
	if fx ~= fx or fy ~= fy or fz ~= fz or tx ~= tx or ty ~= ty or tz ~= tz then
		rig.bad = rig.bad or string.format("NaN force at t=%.2f", rig.time)
		fx, fy, fz, tx, ty, tz = 0, 0, 0, 0, 0, 0
	end
	rig.acc += dt
	while rig.acc >= PHYS_H * 0.999 do
		Shim.step(b, PHYS_H, fx, fy, fz, tx, ty, tz, WORLD_G)
		rig.acc -= PHYS_H
	end
	rig.time += dt
	rig.minUp = math.min(rig.minUp, b.r[5])
	if b.px ~= b.px or b.py ~= b.py or b.vx ~= b.vx then
		rig.bad = rig.bad or string.format("NaN state at t=%.2f", rig.time)
	elseif b.r[5] < 0.25 then
		rig.bad = rig.bad or string.format("flipped at t=%.2f (up.Y %.2f)", rig.time, b.r[5])
	end
end

local function run(rig: Rig, seconds: number, dt: number, each: ((Rig) -> ())?)
	local n = math.floor(seconds / dt + 0.5)
	for _ = 1, n do
		frame(rig, dt)
		if each then
			each(rig)
		end
	end
end

local function set(rig: Rig, throttle: number, brake: number, steer: number, lift: number, pitch: number?)
	local i = rig.input
	i.throttle, i.brake, i.steer, i.lift, i.pitch = throttle, brake, steer, lift, pitch or 0
end

local function height(rig: Rig): number
	return rig.body.py - hp.hullY -- skids' bottom over the ground when level
end

local function hspeed(rig: Rig): number
	local b = rig.body
	return math.sqrt(b.vx * b.vx + b.vz * b.vz)
end

local function heading(rig: Rig): number
	local r = rig.body.r
	return math.atan2(r[3], r[9]) -- LookVector = -column 3: atan2(-lx, -lz)
end

-- a rig flying level at `h` studs over the ground, rotor up to speed
local function airborne(h: number): Rig
	local rig = makeRig()
	rig.sim:setFlight(true)
	set(rig, 0, 0, 0, 0)
	run(rig, hp.spoolUp + 0.5, 1 / 60)
	set(rig, 0, 0, 0, 1)
	run(rig, 60, 1 / 60, function(r)
		if height(r) >= h then
			set(r, 0, 0, 0, 0)
		end
	end)
	set(rig, 0, 0, 0, 0)
	run(rig, 4, 1 / 60)
	return rig
end

local DT = 1 / 60

------------------------------------------------------------------------------------------------
-- 1. parked: engine off, it sits on its four skids, level and still

do
	local rig = makeRig()
	run(rig, 4, DT)
	local tel = rig.sim.telemetry
	check(tel.grounded == 4, "parked: %d skid contacts, want 4", tel.grounded)
	check(math.abs(height(rig)) < 0.3, "parked: skids %.2f studs off the ground", height(rig))
	check(rig.body.r[5] > 0.995, "parked: not level (up.Y %.3f)", rig.body.r[5])
	check(math.abs(rig.body.vy) < 0.2 and hspeed(rig) < 0.2, "parked: still moving (vy %.2f, h %.2f)", rig.body.vy, hspeed(rig))
	check(tel.rotor == 0, "parked: rotor turning (%.2f)", tel.rotor)
	check(rig.bad == nil, "parked: %s", tostring(rig.bad))
end

------------------------------------------------------------------------------------------------
-- 2. spool-up: lift held from the moment the engine starts, it stays down until the rotor is up

local liftOffAt = -1
do
	local rig = makeRig()
	rig.sim:setFlight(true)
	set(rig, 0, 0, 0, 1)
	run(rig, 12, DT, function(r)
		if liftOffAt < 0 and height(r) > 1 then
			liftOffAt = r.time
		end
	end)
	local spool = hp.spoolUp * hp.liftOff
	check(liftOffAt > spool * 0.9, "spool-up: lifted off at %.2f s, before the rotor was up (%.2f s)", liftOffAt, spool)
	check(liftOffAt > 0 and liftOffAt < hp.spoolUp + 2, "spool-up: no lift-off within %.1f s (%.2f)", hp.spoolUp + 2, liftOffAt)
	check(rig.sim.telemetry.rotor > 0.99, "spool-up: rotor %.2f after 12 s", rig.sim.telemetry.rotor)
	check(rig.bad == nil, "spool-up: %s", tostring(rig.bad))
end

------------------------------------------------------------------------------------------------
-- 3. climb, hover, descend

local climbRate, hoverDrift, hoverVy, descentRate = 0, 0, 0, 0
do
	local rig = makeRig()
	rig.sim:setFlight(true)
	run(rig, hp.spoolUp + 0.5, DT)
	set(rig, 0, 0, 0, 1)
	run(rig, 6, DT)
	climbRate = rig.body.vy * S
	check(math.abs(climbRate - hp.climb) < 0.6, "climb: %.2f m/s, want %.1f", climbRate, hp.climb)
	-- let go: it levels off and holds
	set(rig, 0, 0, 0, 0)
	run(rig, 4, DT)
	local h0 = height(rig)
	local worst = 0
	run(rig, 20, DT, function(r)
		worst = math.max(worst, math.abs(height(r) - h0), 0)
		hoverVy = math.max(hoverVy, math.abs(r.body.vy))
	end)
	hoverDrift = worst
	check(worst < 0.5, "hover: height drifted %.2f studs in 20 s", worst)
	check(hspeed(rig) < 0.3, "hover: drifting %.2f studs/s", hspeed(rig))
	check(rig.body.r[5] > 0.995, "hover: not level (up.Y %.3f)", rig.body.r[5])
	-- descend
	set(rig, 0, 0, 0, -1)
	local before = height(rig)
	run(rig, 3, DT)
	descentRate = -rig.body.vy * S
	check(height(rig) < before - 20, "descend: only %.1f studs down in 3 s", before - height(rig))
	check(math.abs(descentRate - hp.descend) < 0.8, "descend: %.2f m/s, want %.1f", descentRate, hp.descend)
	check(rig.bad == nil, "climb/hover/descend: %s", tostring(rig.bad))
end

-- the flight floor (DriveController over the Grand Prix circuit, 2026-11-24): Q held all the way
-- down stops on it, never under it; on its skids under a floor with the engine on it lifts off
-- by itself and settles on it
do
	local rig = airborne(60)
	local sd = rig.sim :: any
	local floorY = rig.body.py - 40
	sd.floor = floorY
	local lowest = math.huge
	set(rig, 0, 0, 0, -1)
	run(rig, 15, DT, function(r)
		lowest = math.min(lowest, r.body.py)
	end)
	check(lowest >= floorY - 0.5, "floor: Q held went %.2f studs under it", floorY - lowest)
	check(math.abs(rig.body.py - floorY) < 1, "floor: settled %.2f studs off it", rig.body.py - floorY)

	local parked = makeRig()
	run(parked, 2, DT)
	local pd = parked.sim :: any
	pd.floor = parked.body.py + 12
	parked.sim:setFlight(true)
	set(parked, 0, 0, 0, 0)
	run(parked, hp.spoolUp + 12, DT)
	check(math.abs(parked.body.py - pd.floor) < 1.5, "floor: from the skids it rose to %.1f, want %.1f", parked.body.py, pd.floor)
	check(parked.bad == nil and rig.bad == nil, "floor: %s", tostring(parked.bad or rig.bad))
end

-- the flight zone's sides (sim.edge, DriveController in free roam): flat out at a side it eases to
-- a stop about 20 studs inside it and never reaches it (the server's clamp past it stopped it
-- dead and moved it back); flying along the side it keeps its speed
do
	local rig = airborne(60)
	local sd = rig.sim :: any
	local b = rig.body
	local lz = -b.r[9]
	local sgn = if lz < 0 then -1 else 1 -- the side it is heading for
	local edge = math.abs(b.pz) + 700
	sd.edge = edge
	set(rig, 1, 0, 0, 0)
	local closest = math.huge
	run(rig, 30, DT, function(r)
		closest = math.min(closest, edge - math.max(math.abs(r.body.px), math.abs(r.body.pz)))
	end)
	local stop = edge - math.max(math.abs(rig.body.px), math.abs(rig.body.pz))
	check(math.abs(lz) > 0.9, "flight zone side: fixture heading along z (%.2f)", lz)
	check(closest >= 5, "flight zone side: came within %.1f studs of it", closest)
	check(stop >= 5 and stop <= 40, "flight zone side: stopped %.1f studs inside it, want about 20", stop)
	check(sgn * rig.body.pz > 0, "flight zone side: went the wrong way")
	check(rig.bad == nil, "flight zone side: %s", tostring(rig.bad))
	-- along it: hovering 60 studs inside the +x side, flat out along z for 8 s, as fast as with no sides
	local function alongRun(withEdge: boolean): (number, Rig)
		local r = airborne(60)
		r.body.px += 1940
		if withEdge then
			(r.sim :: any).edge = 2000
		end
		set(r, 1, 0, 0, 0)
		run(r, 8, DT)
		return math.abs(r.body.vz) * S, r
	end
	local free = alongRun(false)
	local vz, along = alongRun(true)
	check(vz >= free * 0.97 and free > hp.maxSpeed * 0.5, "flight zone side: along it at %.1f m/s, %.1f with no sides", vz, free)
	check(math.abs(along.body.px) <= 1980.5, "flight zone side: drifted to x %.1f along it", along.body.px)
	check(along.bad == nil, "flight zone side: %s", tostring(along.bad))
end

-- the height readout keeps counting past the flight model's ground probe (80 studs)
do
	local rig = airborne(300)
	local h = height(rig)
	local shown = rig.sim.telemetry.altitude
	check(h > 250, "high hover: only %.0f studs up", h)
	check(math.abs(shown - h * S) < 1, "height readout at %.0f studs: %.1f m, want %.1f m", h, shown, h * S)
end

------------------------------------------------------------------------------------------------
-- 4. landing: Q all the way down, softly onto the skids, upright

local touchSpeed = 0
do
	local rig = airborne(60)
	set(rig, 0, 0, 0, -1)
	local landed = false
	run(rig, 40, DT, function(r)
		local tel = r.sim.telemetry
		if not landed and tel.grounded > 0 then
			landed = true
			touchSpeed = -r.body.vy * S
		end
	end)
	set(rig, 0, 0, 0, 0)
	run(rig, 3, DT)
	local tel = rig.sim.telemetry
	check(landed, "landing: never touched down")
	check(touchSpeed < 1.6, "landing: touched down at %.2f m/s (want a soft landing under 1.6)", touchSpeed)
	check(tel.grounded == 4, "landing: %d skids down, want 4", tel.grounded)
	check(rig.body.r[5] > 0.995, "landing: not upright (up.Y %.3f)", rig.body.r[5])
	check(math.abs(height(rig)) < 0.3, "landing: skids %.2f studs off the ground", height(rig))
	-- engine off on the ground: the rotor winds down
	rig.sim:setFlight(false)
	run(rig, hp.spoolDown + 1, DT)
	check(rig.sim.telemetry.rotor == 0, "landing: rotor still turning after shut-down (%.2f)", rig.sim.telemetry.rotor)
	check(rig.bad == nil, "landing: %s", tostring(rig.bad))
end

------------------------------------------------------------------------------------------------
-- 5. forward flight: top speed reached and never passed, height held; then a turn

local topSpeed, heightLost, turnRate = 0, 0, 0
do
	local rig = airborne(80)
	local h0 = height(rig)
	set(rig, 1, 0, 0, 0)
	local worst = 0
	run(rig, 40, DT, function(r)
		topSpeed = math.max(topSpeed, hspeed(r) * S)
		worst = math.max(worst, math.abs(height(r) - h0))
	end)
	heightLost = worst
	local vmax = hp.maxSpeed
	check(topSpeed <= vmax * 1.03, "top speed: %.1f m/s over the bound %.1f", topSpeed, vmax * 1.03)
	check(hspeed(rig) * S >= vmax * 0.9, "top speed: only %.1f m/s after 40 s (want 90 %% of %.1f)", hspeed(rig) * S, vmax)
	check(worst < 12, "forward flight: height wandered %.1f studs", worst)
	check(rig.body.r[5] > 0.9, "forward flight: tilted too far (up.Y %.3f)", rig.body.r[5])
	-- a turn at speed: the heading comes round and the velocity follows it
	local a0 = heading(rig)
	set(rig, 1, 0, 1, 0)
	run(rig, 5, DT)
	local a1 = heading(rig)
	local turned = math.atan2(math.sin(a1 - a0), math.cos(a1 - a0))
	turnRate = math.abs(turned) / 5
	check(turned < -0.5, "turn: steering right turned the heading %.2f rad in 5 s (want < -0.5)", turned)
	local b = rig.body
	local lx, lz = -b.r[3], -b.r[9]
	local along = (b.vx * lx + b.vz * lz) / math.max(hspeed(rig), 1e-3)
	check(along > 0.9, "turn: the velocity doesn't follow the nose (cos %.2f)", along)
	-- let go of everything: it slows to a hover by itself
	set(rig, 0, 0, 0, 0)
	run(rig, 25, DT)
	check(hspeed(rig) < 1.5, "let go: still %.1f studs/s after 25 s", hspeed(rig))
	check(rig.bad == nil, "forward flight: %s", tostring(rig.bad))
end

------------------------------------------------------------------------------------------------
-- 6. autoland: the engine cut at speed in the air, it slows, comes down and sits upright

do
	local rig = airborne(50)
	set(rig, 1, 0, 0, 0)
	run(rig, 8, DT)
	rig.sim:setFlight(false)
	set(rig, 0, 0, 0, 0)
	local landed, touch = false, 0
	run(rig, 60, DT, function(r)
		if not landed and r.sim.telemetry.grounded > 0 then
			landed = true
			touch = -r.body.vy * S
		end
	end)
	check(landed, "autoland: never came down")
	check(touch < 1.6, "autoland: touched down at %.2f m/s", touch)
	check(rig.body.r[5] > 0.995 and rig.sim.telemetry.grounded == 4, "autoland: not sitting on its skids (up.Y %.3f, %d down)", rig.body.r[5], rig.sim.telemetry.grounded)
	check(hspeed(rig) < 0.3, "autoland: still sliding %.2f studs/s", hspeed(rig))
	check(rig.sim.telemetry.rotor < 0.05, "autoland: rotor %.2f long after landing", rig.sim.telemetry.rotor)
	check(rig.bad == nil, "autoland: %s", tostring(rig.bad))
end

------------------------------------------------------------------------------------------------
-- 7. abuse: every input at full, flicking, at 30 / 60 / 144 fps and a jittery frame rate

local worstUp = 1
for _, fps in { 30, 60, 144, -1 } do
	local rig = airborne(40)
	local seed = 7
	local t = 0
	local function dt(): number
		if fps < 0 then
			seed = (seed * 1103515245 + 12345) % 2147483648
			return 1 / (20 + seed % 125)
		end
		return 1 / fps
	end
	while t < 30 do
		local phase = math.floor(t / 1.5) % 6
		if phase == 0 then
			set(rig, 1, 0, 1, 1, -1)
		elseif phase == 1 then
			set(rig, 1, 0, -1, -1, 1)
		elseif phase == 2 then
			set(rig, 0, 1, 1, 1, 1)
		elseif phase == 3 then
			set(rig, 1, 1, -1, 1, -1)
		elseif phase == 4 then
			set(rig, 1, 0, if math.floor(t * 4) % 2 == 0 then 1 else -1, -1, -1)
		else
			set(rig, 0, 0, 1, -1, 0)
		end
		local h = dt()
		frame(rig, h)
		t += h
	end
	worstUp = math.min(worstUp, rig.minUp)
	check(rig.bad == nil, "full inputs at %s fps: %s", if fps < 0 then "jittery" else tostring(fps), tostring(rig.bad))
	check(rig.minUp > 0.5, "full inputs at %s fps: tipped to up.Y %.2f", if fps < 0 then "jittery" else tostring(fps), rig.minUp)
	check(hspeed(rig) * S <= hp.maxSpeed * 1.05 + 1, "full inputs: %.1f m/s past the top speed", hspeed(rig) * S)
end

------------------------------------------------------------------------------------------------
-- 8. the price and where it is sold

local v = Vehicles.ById[ID]
local it = Catalog.ById[Catalog.vehicleItemId(ID)]
check(v ~= nil and v.heli == true and v.flying == true, "Vehicles: the Helicopter must be a flying heli")
check(v ~= nil and v.pass == nil, "Vehicles: the Helicopter is not sold for Robux")
check(it ~= nil, "Catalog: no v_Helicopter")
if it then
	check(it.price == 100_000_000_000, "Catalog: price %s, want 100 billion (owner, 2026-11-23)", tostring(it.price))
	check(it.price < 2 ^ 53 and it.price == math.floor(it.price), "Catalog: the price is not exact in a double")
	check(table.find(it.requires, "f_helipad") ~= nil, "Catalog: v_Helicopter must require the helipad")
	check(it.luxury == true, "Catalog: v_Helicopter must be luxury")
	check(it.effects.vehicle == ID, "Catalog: v_Helicopter unlocks %s", tostring(it.effects.vehicle))
	local shown = Format.cash(it.price)
	check(shown == "$100B", "Format.cash(price) = %s, want $100B", shown)
	check(not string.find(shown, "e", 1, true), "Format.cash(price) in scientific notation: %s", shown)
	check(Format.commas(it.price) == "100,000,000,000", "Format.commas(price) = %s", Format.commas(it.price))
	-- a complete plot never needs it, and the economy sim never buys it
	local owned: { [string]: any } = {}
	for _, c in Catalog.Items do
		if c.rebirth == 0 and not c.luxury then
			owned[c.id] = true
		end
	end
	check(Progress.isComplete(owned, 0), "Progress: a plot with everything but the Sky Shuttle isn't complete")
	local ok = Progress.available(owned, 0, it.id)
	check(ok, "Progress: the Sky Shuttle can't be bought with the helipad owned")
	local without = table.clone(owned)
	without.f_helipad = nil
	check(not Progress.available(without, 0, it.id), "Progress: the Sky Shuttle can be bought without the helipad")
	local state = Core.newState()
	for id in owned do
		state.owned[id] = true
	end
	check(not Core.available(state, it), "econ_core: the sim would buy the Sky Shuttle")
	-- owning it never makes it the lap car
	owned[it.id] = true
	local d = Progress.derive(owned)
	check(d.bestVehicle ~= ID, "Progress: the Sky Shuttle became the best lap vehicle")
end
-- no lap tables, races or AI for it
check(LapTimes.GP[ID] == nil, "LapTimes: the Helicopter has a Grand Prix lap")
for tier, row in LapTimes.Plot do
	check(row[ID] == nil, "LapTimes: the Helicopter has a plot lap on tier %s", tostring(tier))
end

print(string.format("lift-off at %.2f s (rotor up at %.2f s); climb %.2f m/s, descent %.2f m/s; hover drift %.2f studs, |vy| %.2f studs/s", liftOffAt, hp.spoolUp * hp.liftOff, climbRate, descentRate, hoverDrift, hoverVy))
print(string.format("top speed %.1f m/s (%.0f km/h, bound %.1f); height held within %.1f studs; turn %.2f rad/s at speed; touchdown %.2f m/s; worst up.Y under full inputs %.2f", topSpeed, topSpeed / S * Vehicles.DISPLAY_SPEED_SCALE, hp.maxSpeed * 1.03, heightLost, turnRate, touchSpeed, worstUp))
if #failures > 0 then
	print(#failures .. " check(s) FAILED:")
	for _, f in failures do
		print("  " .. f)
	end
	error("helicopter tests failed")
end
print("all helicopter tests passed")
