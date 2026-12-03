--!strict
-- Acceptance tests for the realistic vehicle model (docs/specs/grand-prix.md §6).
--
--   cd <repo> && luau tools/test_physics.luau            -- every vehicle, every test
--   luau tools/test_physics.luau -a F1 RentalKart         -- only these vehicles
--   luau tools/test_physics.luau -a specs                 -- print spec / envelope numbers only
--   luau tools/test_physics.luau -a quick F1              -- skip the behaviour/stress/flight tests
--   luau tools/test_physics.luau -a circle Hypercar       -- cars' full-lock circles, pads, held lock
--
-- Each vehicle is a 6-DOF box integrated at 240 Hz by tools/lib/rbxshim.luau under world gravity
-- 196.2, with VehiclePhysics forces updated once per frame (60 fps unless a test says otherwise),
-- like RunService.PreSimulation in Roblox. Ground is a flat asphalt plane at y = 0.
-- Box: width = track + tyre width (bikes 0.4 × wheelbase), length = 1.5 × wheelbase, height
-- 0.6 studs, centred at the CoM, mass = spec mass / 7.3 (any Roblox mass works, this one checks
-- the unit conversion). VehicleService's chassis (0.9 × car width, ≤ 0.7 high, 0.9 × car
-- length) is within ~25 % of that for cars, but a placeholder bike's is only 0.6 studs wide (about
-- a third of the roll inertia), so the stress test also runs on serviceBox(). Mounts sit where
-- VehicleService puts them: the wheel centres at rest, tyre bottoms on the ground, the CoM
-- weightFront between the axles and cogHeight up.
--
-- Per vehicle: settle (30/60/144 fps), 0-target and top speed (60 and 30 fps), 100-0 braking,
-- a 60-stud skidpad, a fast skidpad near 70 % vmax (cars), envelope agreement for all of those,
-- then Hold, reverse, manual box, neutral -> auto, rpm on downshifts, steering sign, a gravel
-- trap, and slalom/brake stress at 30, 144 and jittery frame rates plus 20 fps on VehicleService's
-- chassis box (bikes: the chassis must stay upright), a hitch at 75 % vmax (four 1/15 s frames: no
-- bounce or pitch after it), flat out at a steady 30, 24, 20, 17 and 15 fps on the asset-length
-- chassis box (no hop, no wheel off the road, top speed kept, the chassis box at least 0.1 studs off
-- the road and never touching it) and on the folded open-world road at 30, 20 and 15 fps (the box
-- never under it), drops of 3 to 20 studs at 60, 30, 24, 20 and 15 fps (no bounce back up, no tipping) and Sim:resync at top speed (no slowdown, no drop to first gear);
-- AeroFormula also flies. The Apex Hypercar must beat its old numbers (HYPER_WAS) and the GP-1
-- Champion and turn a tighter circle than the Rental Kart. The helicopter is tools/test_heli.luau's. The script errors
-- (non-zero exit) when any check fails.
local Shim = require("./lib/rbxshim")
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")
local VehiclePhysics = require("../src/shared/Vehicle/VehiclePhysics")
local Vehicles = require("../src/shared/Config/Vehicles")
local Tracks = require("../src/shared/Config/Tracks")
local Catalog = require("../src/shared/Config/Catalog")
local Progress = require("../src/shared/Config/Progress")
local LapTimes = require("../src/shared/Config/LapTimes")

Shim.install(VehiclePhysics.new)

local Vector3: any = Shim.Vector3
local CFrame: any = Shim.CFrame
local S = VehicleSpecs.METERS_PER_STUD
local KMH = 1.6
local WORLD_G = 196.2
local PHYS_H = 1 / 240
local G_STUDS = VehicleSpecs.G / S

local args = { ... }
local TRACE: number? = nil

------------------------------------------------------------------------------------------------
-- Rig: one vehicle on the shim rigid body

type Rig = {
	id: string,
	spec: VehicleSpecs.Spec,
	sim: VehiclePhysics.Sim,
	body: Shim.RigidBody,
	mounts: { VehiclePhysics.Mount },
	cog: number,
	cast: VehiclePhysics.Cast,
	input: VehiclePhysics.Input,
	snap: VehiclePhysics.Body,
	physAcc: number,
	time: number,
	stepTime: number,
	steps: number,
	maxStep: number,
	bad: string?,
}

-- The chassis box VehicleService builds around placeholder wheels and body: 0.9 × the footprint,
-- min(0.7, 2·(cog − 0.15)) high. A bike's is far narrower than the harness box (about a third of
-- the roll inertia VehiclePhysics estimates), so the stress test also runs on this one.
local function serviceBox(spec: VehicleSpecs.Spec): any
	local v = Vehicles.ById[spec.id]
	local bike = spec.kind == "Bike"
	local L = spec.wheelbase / S
	local rF, rR = spec.wheelRadiusFront / S, spec.wheelRadiusRear / S
	local track = math.max(spec.trackFront, spec.trackRear) / S
	-- a bicycle's frame is about 0.5 across; the motorbike's chassis takes its fairing's width
	-- (BodyKit motoBody: 1.9 across the fairing and winglets, so 1.6 is on the narrow side)
	local bodyW = if bike then (if spec.engine.rider then 0.5 else 1.6) else track * 0.55
	local width = math.max(bodyW, (if bike then 0 else track) + spec.wheelWidth / S)
	local length = math.max(v.length * 0.8, L + rF + rR)
	local cog = math.max(0.3, spec.cogHeight / S)
	return Vector3.new(math.max(0.6, width * 0.9), math.clamp(2 * (cog - 0.15), 0.2, 0.7), math.max(2, length * 0.9))
end

-- The chassis box as VehicleService builds it round a real body: 0.9 x the asset's length (about
-- Vehicles length), not serviceBox's 0.8. The longer box is what let a Shifter Kart hop at 24 fps.
local function assetBox(spec: VehicleSpecs.Spec): any
	local box = serviceBox(spec)
	local v = Vehicles.ById[spec.id]
	local L = spec.wheelbase / S
	local length = math.max(v.length, L + (spec.wheelRadiusFront + spec.wheelRadiusRear) / S)
	return Vector3.new(box.X, box.Y, math.max(2, length * 0.9))
end

local function makeRig(id: string, assists: VehiclePhysics.Assist?, gearbox: VehiclePhysics.GearboxMode?, cast: VehiclePhysics.Cast?, box: any?): Rig
	local spec = VehicleSpecs.get(id)
	local bike = spec.kind == "Bike"
	local L = spec.wheelbase / S
	local a = L * (1 - spec.weightFront) -- CoM to front axle
	local b = L * spec.weightFront -- CoM to rear axle
	local cog = spec.cogHeight / S
	local rF, rR = spec.wheelRadiusFront / S, spec.wheelRadiusRear / S
	local ww = spec.wheelWidth / S
	local awd = spec.drive == "AWD"
	local mounts: { VehiclePhysics.Mount } = {}
	local width
	if bike then
		mounts[1] = { name = "F", offset = Vector3.new(0, rF - cog, -a), radius = rF, width = ww, steer = true, drive = false, front = true }
		mounts[2] = { name = "R", offset = Vector3.new(0, rR - cog, b), radius = rR, width = ww, steer = false, drive = true, front = false }
		width = 0.4 * L
	else
		local tf, tr = spec.trackFront / S * 0.5, spec.trackRear / S * 0.5
		mounts[1] = { name = "FL", offset = Vector3.new(-tf, rF - cog, -a), radius = rF, width = ww, steer = true, drive = awd, front = true }
		mounts[2] = { name = "FR", offset = Vector3.new(tf, rF - cog, -a), radius = rF, width = ww, steer = true, drive = awd, front = true }
		mounts[3] = { name = "RL", offset = Vector3.new(-tr, rR - cog, b), radius = rR, width = ww, steer = false, drive = true, front = false }
		mounts[4] = { name = "RR", offset = Vector3.new(tr, rR - cog, b), radius = rR, width = ww, steer = false, drive = true, front = false }
		width = 2 * math.max(tf, tr) + ww
	end
	-- an arbitrary Roblox assembly mass, so the unit conversion is exercised
	local M = spec.massKg / 7.3
	local body = Shim.rigidBody(box or Vector3.new(width, 0.6, 1.5 * L), M, CFrame.new(0, cog, 0))
	local sim = VehiclePhysics.new(spec, mounts, { assists = assists or "Standard", gearbox = gearbox or "Auto" })
	local cf = Shim.cframeOf(body)
	return {
		id = id,
		spec = spec,
		sim = sim,
		body = body,
		mounts = mounts,
		cog = cog,
		cast = cast or Shim.flatGround(),
		input = {
			throttle = 0,
			brake = 0,
			steer = 0,
			handbrake = false,
			hold = false,
			shiftUp = false,
			shiftDown = false,
			pitch = 0,
			lift = 0,
		},
		snap = {
			cframe = cf,
			com = cf.Position,
			velocity = Vector3.new(0, 0, 0),
			angularVelocity = Vector3.new(0, 0, 0),
			mass = M,
			worldGravity = WORLD_G,
		},
		physAcc = 0,
		time = 0,
		stepTime = 0,
		steps = 0,
		maxStep = 0,
		bad = nil,
	}
end

local function place(rig: Rig, x: number, y: number, z: number, yaw: number, speed: number?)
	local b = rig.body
	local cf = CFrame.new(x, y, z) * CFrame.Angles(0, yaw, 0)
	b.px, b.py, b.pz = x, y, z
	local r = b.r
	r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9] = cf.R00, cf.R01, cf.R02, cf.R10, cf.R11, cf.R12, cf.R20, cf.R21, cf.R22
	local v = speed or 0
	local look = cf.LookVector
	b.vx, b.vy, b.vz = look.X * v, 0, look.Z * v
	Shim.setAngularVelocity(b, 0, 0, 0)
end

local function frame(rig: Rig, dt: number)
	local b = rig.body
	local cf = Shim.cframeOf(b)
	local snap = rig.snap
	snap.cframe = cf
	snap.com = cf.Position
	snap.velocity = Vector3.new(b.vx, b.vy, b.vz)
	snap.angularVelocity = Vector3.new(b.wx, b.wy, b.wz)
	local t0 = os.clock()
	local f, tq = rig.sim:step(dt, rig.input, snap, rig.cast)
	local el = os.clock() - t0
	rig.stepTime += el
	rig.steps += 1
	if el > rig.maxStep then
		rig.maxStep = el
	end
	rig.input.shiftUp = false
	rig.input.shiftDown = false
	local fx, fy, fz, tx, ty, tz = f.X, f.Y, f.Z, tq.X, tq.Y, tq.Z
	if fx ~= fx or fy ~= fy or fz ~= fz or tx ~= tx or ty ~= ty or tz ~= tz then
		rig.bad = rig.bad or string.format("NaN force at t=%.2f", rig.time)
		fx, fy, fz, tx, ty, tz = 0, 0, 0, 0, 0, 0
	end
	rig.physAcc += dt
	while rig.physAcc >= PHYS_H * 0.999 do
		Shim.step(b, PHYS_H, fx, fy, fz, tx, ty, tz, WORLD_G)
		rig.physAcc -= PHYS_H
	end
	rig.time += dt
	if b.px ~= b.px or b.py ~= b.py or b.vx ~= b.vx then
		rig.bad = rig.bad or string.format("NaN state at t=%.2f", rig.time)
	elseif b.r[5] < 0.25 then
		rig.bad = rig.bad or string.format("flipped at t=%.2f (up.Y %.2f)", rig.time, b.r[5])
	end
end

local function forwardSpeed(rig: Rig): number
	local b = rig.body
	-- LookVector = -column 3
	return -(b.vx * b.r[3] + b.vy * b.r[6] + b.vz * b.r[9])
end

local function horizontalSpeed(rig: Rig): number
	local b = rig.body
	return math.sqrt(b.vx * b.vx + b.vz * b.vz)
end

local function setInput(rig: Rig, throttle: number, brake: number, steer: number)
	local i = rig.input
	i.throttle, i.brake, i.steer = throttle, brake, steer
end

------------------------------------------------------------------------------------------------
-- Envelope integrals

local function envTime(id: string, v0: number, v1: number): number
	local t, dv = 0, 0.05
	local v = v0
	while v < v1 do
		local a = VehicleSpecs.envelope(id, v + dv * 0.5)
		if a <= 1e-3 then
			return math.huge
		end
		t += dv / a
		v += dv
	end
	return t
end

local function envBrake(id: string, v0: number): number
	local d, dv = 0, 0.05
	local v = 0
	while v < v0 do
		local _, dec = VehicleSpecs.envelope(id, v + dv * 0.5)
		d += (v + dv * 0.5) * dv / dec
		v += dv
	end
	return d -- studs
end

------------------------------------------------------------------------------------------------
-- Tests

local failures: { string } = {}
local function check(id: string, ok: boolean, what: string)
	if not ok then
		table.insert(failures, id .. ": " .. what)
	end
	return ok
end

-- A pedal bike (the rider is the engine); the Grand Prix Motorbike is a Bike with an engine, so it
-- takes the cars' tests where a bicycle's are about a rider's legs
local function isPedal(spec: VehicleSpecs.Spec): boolean
	return spec.kind == "Bike" and spec.engine.rider == true
end

local function testTarget(spec: VehicleSpecs.Spec): (number, string)
	if isPedal(spec) then
		return 30 / KMH, "0-30"
	elseif spec.kind == "Kart" then
		return 60 / KMH, "0-60"
	end
	return 100 / KMH, "0-100"
end

-- Accept windows for the 0-target time (s)
local ACCEL_TARGET: { [string]: number } = {
	F4 = 4.0,
	F3 = 3.5,
	F2 = 3.1,
	F1 = 2.7,
	F1Evo = 2.55,
	F1Champion = 2.4,
	AeroFormula = 2.7,
	Hypercar = 1.5, -- the most overpowered car: 1100 kW through all four wheels
	Heritage76 = 3.6,
	Moto = 2.6, -- wheelie-limited off the line, then the quickest up to 100 below the GP cars
}

type Result = {
	id: string,
	settle: string,
	top: number,
	topEnv: number,
	t0: number,
	t0Env: number,
	tMid: number,
	tMidEnv: number,
	label: string,
	brake: number,
	brakeEnv: number,
	lat60: number,
	lat60Env: number,
	lat60Limited: boolean,
	latFast: number,
	latFastEnv: number,
	fastR: number,
	us: number,
	ok: boolean,
}

-- Settle from a small drop; returns final height error, bounce (peak-to-peak over the last
-- second) and the worst |wheel offset| at rest.
local function settle(id: string, fps: number, secs: number): (number, number, number, string?)
	local rig = makeRig(id)
	place(rig, 0, rig.cog + 0.15, 0, 0)
	local dt = 1 / fps
	local lo, hi = math.huge, -math.huge
	local n = math.floor(secs * fps + 0.5)
	for i = 1, n do
		setInput(rig, 0, 0, 0)
		;(VehiclePhysics :: any)._debug = TRACE and fps == 60 and i >= 120 and i < 123
		frame(rig, dt)
		if TRACE and i % math.floor(fps / 10) == 0 then
			local w = rig.sim.telemetry.wheels
			print(string.format("settle t %.2f y %.3f z %.3f vz %.4f pitch %.4f wy %.4f slipF %.4f slipR %.4f", rig.time, rig.body.py - rig.cog, rig.body.pz, rig.body.vz, rig.body.r[8], rig.body.wx, (w.FL or w.F).slipRatio, (w.RL or w.R).slipRatio))
		end
		if i > n - fps then
			lo = math.min(lo, rig.body.py)
			hi = math.max(hi, rig.body.py)
		end
	end
	local worst = 0
	for _, w in rig.sim.telemetry.wheels do
		worst = math.max(worst, math.abs(w.offset))
	end
	local drift = math.sqrt(rig.body.px ^ 2 + rig.body.pz ^ 2)
	if drift > 0.2 then
		rig.bad = rig.bad or string.format("crept %.2f studs at rest", drift)
	end
	return rig.body.py - rig.cog, hi - lo, worst, rig.bad
end

-- Full throttle from rest: time to the test speed, mid-range time and top speed.
local function accelRun(id: string, fps: number, targetSpeed: number, midLo: number, midHi: number, maxT: number)
	local rig = makeRig(id)
	place(rig, 0, rig.cog, 0, 0)
	local dt = 1 / fps
	for _ = 1, fps do
		setInput(rig, 0, 0, 0)
		frame(rig, dt)
	end
	local t0, tTarget, tLo, tHi = rig.time, -1, -1, -1
	local history = {}
	local hist = 0
	local topSpeed = 0
	local shifts, lastGear = 0, 1
	while rig.time - t0 < maxT do
		setInput(rig, 1, 0, 0)
		frame(rig, dt)
		local v = forwardSpeed(rig)
		local t = rig.time - t0
		if tTarget < 0 and v >= targetSpeed then
			tTarget = t
		end
		if tLo < 0 and v >= midLo then
			tLo = t
		end
		if tHi < 0 and v >= midHi then
			tHi = t
		end
		local g = rig.sim.telemetry.gear
		if g ~= lastGear then
			shifts += 1
			lastGear = g
		end
		local trace = TRACE -- local copy: the new solver does not refine the upvalue
		if trace and t < trace then
			local tel = rig.sim.telemetry
			local rl = tel.wheels.RL or tel.wheels.R
			local ws = (rig.sim :: any).wheels
			local fsum, dsum = 0, 0
			for _, w in ws do
				fsum += w.fxAcc / math.clamp(math.ceil(480 / fps), 4, 16)
				dsum += w.d
			end
			local ea = VehicleSpecs.envelope(id, v)
			print(string.format("t %.3f v %.2f g %d rpm %.0f tc %s tcm %.3f slip %.3f load %.0f Fx %.0f D %.0f a %.2f env %.2f", t, v, tel.gear, tel.rpm, tostring(tel.tc), (rig.sim :: any).tcMod, rl.slipRatio, rl.load, fsum, dsum, (v - (history[hist] or 0)) * fps * 0.448, ea * 0.448))
		end
		hist += 1
		history[hist] = v
		topSpeed = math.max(topSpeed, v)
		-- settled: speed changed less than 0.03 studs/s over the last 3 s
		if hist > 3 * fps and t > 10 then
			local old = history[hist - 3 * fps]
			if math.abs(v - old) < 0.03 then
				break
			end
		end
		if rig.bad then
			break
		end
	end
	-- top speed = mean over the last second
	local sum, cnt = 0, 0
	for i = math.max(1, hist - fps + 1), hist do
		sum += history[i]
		cnt += 1
	end
	return {
		rig = rig,
		tTarget = tTarget,
		tMid = if tLo >= 0 and tHi >= 0 then tHi - tLo else -1,
		top = sum / math.max(cnt, 1),
		peak = topSpeed,
		shifts = shifts,
		gear = rig.sim.telemetry.gear,
		rpm = rig.sim.telemetry.rpm,
	}
end

-- Accelerate to v0, then full brakes: stopping distance (studs) from v0.
local function brakeRun(id: string, v0: number, assists: VehiclePhysics.Assist?): (number, string?, boolean)
	local rig = makeRig(id, assists)
	place(rig, 0, rig.cog, 0, 0)
	local dt = 1 / 60
	while forwardSpeed(rig) < v0 + 0.5 and rig.time < 60 do
		setInput(rig, 1, 0, 0)
		frame(rig, dt)
	end
	local startZ: number? = nil
	local absSeen = false
	local t = 0
	while t < 30 do
		setInput(rig, 0, 1, 0)
		frame(rig, dt)
		t += dt
		local v = forwardSpeed(rig)
		if not startZ and v <= v0 then
			startZ = rig.body.pz
		end
		if rig.sim.telemetry.abs then
			absSeen = true
		end
		if v < 0.2 or rig.bad then
			break
		end
	end
	local dist = math.abs(rig.body.pz - (startZ or rig.body.pz))
	return dist, rig.bad, absSeen
end


-- Held full lock at a steady speed in Standard, the way a keyboard steers (the grip-limited lock,
-- VehiclePhysics): the mean lateral acceleration (g) from 1.5 to 3 s, the end speed and whether the
-- car spun (its forward speed fell under 0.3 of its speed).
-- With fullThrottle, the driver just holds W through the bend (the keyboard way) and the 4th
-- return is the steadiness: the lowest yaw rate over the mean in the last 1.5 s (1 = steady).
local function heldLock(id: string, v0: number, fullThrottle: boolean?): (number, number, boolean, number, number)
	local rig = makeRig(id, "Standard", nil, nil)
	place(rig, 0, rig.cog, 0, 0)
	local dt = 1 / 60
	while horizontalSpeed(rig) < v0 and rig.time < 60 do
		setInput(rig, 1, 0, 0)
		frame(rig, dt)
	end
	local t0 = rig.time
	local lat, n, spun = 0, 0, false
	local yawSum, yawMin, skidMax = 0, math.huge, 0
	while rig.time < t0 + 3 do
		local v = horizontalSpeed(rig)
		setInput(rig, if fullThrottle then 1 else math.clamp(0.3 + (v0 - v) * 0.3, 0, 1), 0, 1)
		frame(rig, dt)
		if rig.time > t0 + 1.5 then
			local b = rig.body
			local yaw = math.abs(b.wx * b.r[2] + b.wy * b.r[5] + b.wz * b.r[8])
			lat += yaw * v
			yawSum += yaw
			yawMin = math.min(yawMin, yaw)
			for _, wt in (rig.sim :: any).telemetry.wheels do
				skidMax = math.max(skidMax, wt.skid)
			end
			n += 1
			if -(b.vx * b.r[3] + b.vz * b.r[9]) < 0.3 * v then
				spun = true
			end
		end
	end
	return lat / math.max(n, 1) / G_STUDS, horizontalSpeed(rig), spun, yawMin / math.max(yawSum / math.max(n, 1), 1e-6), skidMax
end

-- Hitch: flat out on a straight at 75 % of vmax at 60 fps, then four frames of 1/15 s (the
-- longest step Roblox simulates in one frame, as a Studio hitch logs it) and back to 60 fps.
-- Returns the worst vertical speed (studs/s) and pitch/roll rate (rad/s) in the second after.
-- Scaling the whole spring by the stability cap made a GP-1 bounce at 3 studs/s after a hitch.
local function hitchRun(id: string): (number, number, string?)
	local rig = makeRig(id)
	place(rig, 0, rig.cog, 0, 0, rig.spec.vmax * 0.75)
	local peakVy, peakW = 0, 0
	for i = 1, 60 * 4 do
		setInput(rig, 1, 0, 0)
		frame(rig, if i >= 120 and i < 124 then 1 / 15 else 1 / 60)
		if i >= 120 and i < 180 then
			local b = rig.body
			peakVy = math.max(peakVy, math.abs(b.vy))
			-- pitch and roll: the angular velocity off the body's up axis
			local up = b.wx * b.r[2] + b.wy * b.r[5] + b.wz * b.r[8]
			peakW = math.max(peakW, math.sqrt(math.max(0, b.wx * b.wx + b.wy * b.wy + b.wz * b.wz - up * up)))
		end
		if rig.bad then
			break
		end
	end
	return peakVy, peakW, rig.bad
end

-- The open-world road's folds: its slope turns by FOLD_ANGLE every FOLD_SEG studs, up then down
-- (RoadPath's segments). Returns the road height and slope (dy/dz) at z.
local FOLD_ANGLE, FOLD_SEG = 0.015, 27
local function foldHeight(z: number): (number, number)
	local k = math.floor(z / FOLD_SEG)
	local u = z - k * FOLD_SEG
	if k % 2 == 0 then
		return FOLD_ANGLE * 0.5 * u, FOLD_ANGLE * 0.5
	end
	return FOLD_ANGLE * 0.5 * (FOLD_SEG - u), -FOLD_ANGLE * 0.5
end

-- A Spherecast against the folded road (the plane under the cast's origin)
local function foldCast(origin: any, direction: any, radius: number): any
	local len = direction.Magnitude
	if len <= 0 then
		return nil
	end
	local h0, s = foldHeight(origin.Z)
	local nl = math.sqrt(1 + s * s)
	local ny, nz = 1 / nl, -s / nl
	local dn = (direction.Y * ny + direction.Z * nz) / len
	if dn > -1e-6 then
		return nil
	end
	local od = (origin.Y - h0) * ny
	local t = (od - radius) / -dn
	if t > len then
		return nil
	end
	if t < 0 then
		local tr = od / -dn
		if tr > len + radius then
			return nil
		end
		t = tr - radius
	end
	local cx = origin.X + direction.X / len * t
	local cy = origin.Y + direction.Y / len * t - radius * ny
	local cz = origin.Z + direction.Z / len * t
	return { position = Vector3.new(cx, cy, cz), normal = Vector3.new(0, ny, nz), distance = t, material = "Asphalt" }
end

-- The lowest corner of the chassis box over the road under it
local function boxClearance(rig: Rig, folded: boolean): number
	local b = rig.body
	local r = b.r
	local hx, hy, hz = b.size[1] * 0.5, b.size[2] * 0.5, b.size[3] * 0.5
	local lo = math.huge
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				local oy = r[4] * sx * hx + r[5] * sy * hy + r[6] * sz * hz
				local oz = r[7] * sx * hx + r[8] * sy * hy + r[9] * sz * hz
				local ground = if folded then foldHeight(b.pz + oz) else b.groundY
				lo = math.min(lo, b.py + oy - ground)
			end
		end
	end
	return lo
end

-- Flat out on a straight at a steady frame rate (from 85 % vmax, 10 s), on the asset-length chassis
-- box. Returns the worst |vy| after 4 s, frames with a wheel off the road after 4 s, the ride-height
-- swing over the last 3 s (about its straight-line trend: downforce still settles the car as it
-- gathers speed), the top speed, the physics steps with the chassis box on the road after 4 s and
-- its lowest clearance after 4 s. Phones sit at 15-24 fps in the open world: the karts hopped
-- off the road there (the springs' stability cap) and the Motorbike porpoised and lost a fifth of
-- its top speed at 15 fps (the 1/20 s dt cap against Roblox's 1/15 s held force), and the
-- downforce sank the Grand Prix cars onto their chassis box (the cap on the static support).
-- `folded` drives along the folded road instead (heading +z).
local function lowFpsStraight(id: string, fps: number, folded: boolean?): (number, number, number, number, number, number, string?)
	local spec = VehicleSpecs.get(id)
	local rig = makeRig(id, nil, nil, if folded then foldCast else nil, assetBox(spec))
	place(rig, 0, rig.cog, 0, if folded then math.pi else 0, spec.vmax * 0.85)
	local vy, off, top = 0, 0, 0
	local bottomed0, clearance = 0, math.huge
	local ts, ys = {}, {}
	local nW = #rig.mounts
	while rig.time < 10 and not rig.bad do
		setInput(rig, 1, 0, 0)
		if folded then
			rig.body.groundY = foldHeight(rig.body.pz)
		end
		frame(rig, 1 / fps)
		top = math.max(top, forwardSpeed(rig))
		if rig.time > 4 then
			vy = math.max(vy, math.abs(rig.body.vy))
			if rig.sim.telemetry.grounded < nW then
				off += 1
			end
			clearance = math.min(clearance, boxClearance(rig, folded == true))
		else
			bottomed0 = rig.body.bottomed
		end
		if rig.time > 7 then
			table.insert(ts, rig.time)
			table.insert(ys, rig.body.py)
		end
	end
	-- least-squares line through the ride height, then the spread about it
	local n = #ts
	local mt, my = 0, 0
	for i = 1, n do
		mt += ts[i] / n
		my += ys[i] / n
	end
	local stt, sty = 0, 0
	for i = 1, n do
		stt += (ts[i] - mt) ^ 2
		sty += (ts[i] - mt) * (ys[i] - my)
	end
	local slope = if stt > 0 then sty / stt else 0
	local lo, hi = math.huge, -math.huge
	for i = 1, n do
		local r = ys[i] - my - slope * (ts[i] - mt)
		lo = math.min(lo, r)
		hi = math.max(hi, r)
	end
	return vy, off, if n > 0 then hi - lo else math.huge, top, rig.body.bottomed - bottomed0, clearance, rig.bad
end

-- A drop of h studs onto flat ground, standing still, on the asset-length chassis box. Returns the
-- highest the CoM goes over its rest height after the first wheel touches, and the lowest up.Y.
-- A hard landing deep in the bump stop used to throw the car most of the way back up.
local function dropRun(id: string, h: number, fps: number): (number, number, string?)
	local spec = VehicleSpecs.get(id)
	local rig = makeRig(id, nil, nil, nil, assetBox(spec))
	place(rig, 0, rig.cog + h, 0, 0)
	local landed, peak, minUp = false, -math.huge, 1
	while rig.time < 4 and not rig.bad do
		setInput(rig, 0, 0, 0)
		frame(rig, 1 / fps)
		if rig.sim.telemetry.grounded > 0 then
			landed = true
		end
		if landed then
			peak = math.max(peak, rig.body.py - rig.cog)
		end
		minUp = math.min(minUp, rig.body.r[5])
	end
	return peak, minUp, rig.bad
end

-- Flat out at top speed, then Sim:resync (the client's safety net lifting the car out of a streaming
-- hole, play resuming after a streaming pause) with the throttle held for 1.5 s. Returns the speed
-- before, the lowest speed after, and the gears before and after. reset() there left the car in
-- first with the wheels stopped: the Motorbike dropped from 151 to 77 studs/s stuck in first.
local function resyncRun(id: string): (number, number, number, number)
	local spec = VehicleSpecs.get(id)
	local rig = makeRig(id)
	place(rig, 0, rig.cog, 0, 0, spec.vmax * 0.9)
	while rig.time < 8 do
		setInput(rig, 1, 0, 0)
		frame(rig, 1 / 60)
	end
	local v0, g0 = forwardSpeed(rig), rig.sim.telemetry.gear
	local b = rig.body
	local cf = Shim.cframeOf(b)
	if (rig.sim :: any).resync == nil then
		return v0, 0, g0, 0 -- (no Sim.resync: fails the checks)
	end
	rig.sim:resync({
		cframe = cf,
		com = cf.Position,
		velocity = Vector3.new(b.vx, b.vy, b.vz),
		angularVelocity = Vector3.new(b.wx, b.wy, b.wz),
		mass = rig.snap.mass,
		worldGravity = WORLD_G,
	})
	local vMin, gMin = math.huge, math.huge
	local t0 = rig.time
	while rig.time - t0 < 1.5 do
		setInput(rig, 1, 0, 0)
		frame(rig, 1 / 60)
		vMin = math.min(vMin, forwardSpeed(rig))
		gMin = math.min(gMin, rig.sim.telemetry.gear)
	end
	return v0, vMin, g0, gMin
end

-- Skidpad: pure-pursuit steering on a right-hand circle of radius R, speed ramped slowly until
-- the car can no longer hold the line. Returns the best 1 s average of v²/r (studs/s²) while on
-- the line, the speed at which it was reached and whether the car ran out of speed first.
-- Returns the best 1 s average lateral acceleration on the line, its speed, whether the vehicle
-- ran out of power before grip, the failure (if any), the estimated limit speed, and the highest
-- tyre skid telemetry (VehicleFX's input) seen in that best window.
local function skidpad(id: string, R: number, assists: VehiclePhysics.Assist?, fps: number?, cast: VehiclePhysics.Cast?): (number, number, boolean, string?, number, number)
	local rig = makeRig(id, assists, nil, cast)
	local spec = rig.spec
	local frameRate = fps or 60
	local dt = 1 / frameRate
	place(rig, 0, rig.cog, 0, 0)
	local cx, cz = R, 0 -- centre to the right of a car facing -Z
	local _, _, latEnv = VehicleSpecs.envelope(id, math.sqrt(1.5 * G_STUDS * R))
	local vLim = math.sqrt(math.max(latEnv, 2) * R)
	-- a better estimate with downforce: iterate v = sqrt(lat(v) R)
	for _ = 1, 6 do
		local _, _, l = VehicleSpecs.envelope(id, vLim)
		vLim = math.sqrt(l * R)
	end
	local vTarget = 0
	local vStart = 0.6 * vLim
	local ramp = 0.012 * vLim -- studs/s per second
	local L = spec.wheelbase / S
	local lockRad = math.rad(spec.steering.lockDeg)
	local window = frameRate -- 1 s
	local buf = table.create(window, 0)
	local skidBuf = table.create(window, 0)
	local bi, bn, bsum = 0, 0, 0
	local best, bestV, bestSkid = 0, 0, 0
	local offLine = 0
	local limited = false
	local pinned, pinnedV = 0, 0
	local tEnd = 260
	local integ = 0
	while rig.time < tEnd do
		local b = rig.body
		local dx, dz = b.px - cx, b.pz - cz
		local r = math.sqrt(dx * dx + dz * dz)
		local err = r - R
		-- pursuit target ahead on the circle (clockwise seen from above = right turn)
		local v = horizontalSpeed(rig)
		local ld = math.max(6, 0.45 * v)
		local phi = ld / R
		-- driving along -Z from (0, 0) with the centre at +X, the polar angle about the centre grows
		local ang = math.atan2(dz, dx) + phi
		local tx, tz = cx + R * math.cos(ang), cz + R * math.sin(ang)
		local lookX, lookZ = -b.r[3], -b.r[9]
		local rightX, rightZ = b.r[1], b.r[7]
		local qx, qz = tx - b.px, tz - b.pz
		local fwdD = qx * lookX + qz * lookZ
		local sideD = qx * rightX + qz * rightZ
		local eta = math.atan2(sideD, fwdD)
		local delta = math.atan(2 * L * math.sin(eta) / ld)
		integ = math.clamp(integ + err * dt * 0.002, -0.05, 0.05)
		delta += integ
		local lock = lockRad * (1 - spec.steering.speedReduction * math.clamp(math.abs(forwardSpeed(rig)) / spec.vmax, 0, 1))
		local steer = math.clamp(delta / lock, -1, 1)
		-- speed control
		if vTarget < vStart then
			vTarget = math.min(vStart, vTarget + 0.4 * G_STUDS * dt)
		else
			vTarget += ramp * dt
		end
		-- slow vehicles: the target never runs far ahead of what the vehicle can do
		vTarget = math.min(vTarget, v + 3)
		local e = vTarget - v
		local thr = math.clamp(0.25 + e * 0.35, 0, 1)
		local brk = if e < -1.5 then math.clamp(-e * 0.05, 0, 0.4) else 0
		setInput(rig, thr, brk, steer)
		frame(rig, dt)
		if TRACE and math.floor(rig.time * 4) ~= math.floor((rig.time - dt) * 4) then
			local tel = rig.sim.telemetry
			local w1 = tel.wheels[rig.mounts[1].name]
			local w2 = tel.wheels[rig.mounts[#rig.mounts].name]
			print(string.format("pad t %.2f v %.2f vT %.2f err %.2f steer %.2f thr %.2f gear %d rpm %.0f aF %.3f aR %.3f kR %.3f lean %.2f upY %.3f", rig.time, v, vTarget, err, steer, thr, tel.gear, tel.rpm, w1.slipAngle, w2.slipAngle, w2.slipRatio, tel.lean, rig.body.r[5]))
		end
		if rig.bad then
			break
		end
		-- centripetal acceleration on the line
		local ac = v * v / math.max(r, 1)
		if vTarget >= vStart then
			if math.abs(err) < 2.5 then
				bi = bi % window + 1
				bsum += ac - buf[bi]
				buf[bi] = ac
				local sk = 0
				for _, w in rig.sim.telemetry.wheels do
					sk = math.max(sk, w.skid)
				end
				skidBuf[bi] = sk
				bn = math.min(bn + 1, window)
				if bn == window and bsum / window > best then
					best = bsum / window
					bestV = v
					bestSkid = 0
					for k = 1, window do
						bestSkid = math.max(bestSkid, skidBuf[k])
					end
				end
				offLine = 0
			else
				offLine += dt
				bn, bsum = 0, 0
				table.clear(buf)
				for k = 1, window do
					buf[k] = 0
					skidBuf[k] = 0
				end
				if offLine > 1.5 then
					break
				end
			end
			if thr >= 0.999 and e > 1 then
				if pinned == 0 then
					pinnedV = v
				end
				pinned += dt
				if pinned > 4 then
					if v - pinnedV < 0.5 then
						limited = true -- flat out and no longer gaining speed
						break
					end
					pinned = 0
				end
			else
				pinned = 0
			end
			if v > spec.vmax * 0.985 then
				limited = true
			end
		end
	end
	return best, bestV, limited, rig.bad, vLim, bestSkid
end

-- One flying lap of a plot track's centre line (Config/Tracks) on a surface. Pure-pursuit
-- steering and a speed target from the curvature ahead (grip use x the vehicle's envelope lateral
-- limit, braking at 0.8 of its envelope deceleration). Returns the lap time (s), the worst distance
-- off the centre line, the highest tyre skid telemetry over the lap (braking included), the lap
-- length and the failure (if any).
local function trackLap(id: string, tier: number, cast: VehiclePhysics.Cast, gripUse: number): (number, number, number, number, string?)
	local pts = Tracks.expand(Tracks.byTier(tier))
	local n = #pts
	local cum = table.create(n + 1, 0)
	for i = 2, n + 1 do
		local a, b = pts[i - 1], pts[(i - 1) % n + 1]
		cum[i] = cum[i - 1] + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
	end
	local total = cum[n + 1]
	-- speed profile: curvature from three points, then a backward braking pass (twice round)
	local spec = VehicleSpecs.get(id)
	local vmax = spec.vmax
	local prof = table.create(n, vmax)
	for i = 1, n do
		local p0, p1, p2 = pts[(i - 2) % n + 1], pts[i], pts[i % n + 1]
		local ax, az, bx, bz = p1[1] - p0[1], p1[2] - p0[2], p2[1] - p1[1], p2[2] - p1[2]
		local cross = ax * bz - az * bx
		local la, lb, lc = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz), math.sqrt((p2[1] - p0[1]) ^ 2 + (p2[2] - p0[2]) ^ 2)
		local k = if la * lb * lc > 0 then 2 * math.abs(cross) / (la * lb * lc) else 0
		if k > 1e-4 then
			local v = vmax
			for _ = 1, 4 do
				local _, _, lat = VehicleSpecs.envelope(id, v)
				v = math.min(vmax, math.sqrt(gripUse * lat / k))
			end
			prof[i] = v
		end
	end
	for _ = 1, 2 do
		for j = n, 1, -1 do
			local nxt = j % n + 1
			local ds = (if nxt == 1 then total else cum[nxt]) - cum[j]
			local _, dec = VehicleSpecs.envelope(id, prof[nxt])
			prof[j] = math.min(prof[j], math.sqrt(prof[nxt] ^ 2 + 2 * 0.8 * dec * ds))
		end
	end
	local rig = makeRig(id, nil, nil, cast)
	local dt = 1 / 60
	-- start 60 studs before the line, at the profile speed
	local i0 = n
	while i0 > 1 and total - cum[i0] < 60 do
		i0 -= 1
	end
	local s0, s1 = pts[i0], pts[i0 % n + 1]
	place(rig, s0[1], rig.cog, s0[2], math.atan2(-(s1[1] - s0[1]), -(s1[2] - s0[2])), prof[i0])
	local L = spec.wheelbase / S
	local lockRad = math.rad(spec.steering.lockDeg)
	local near = i0
	local lapStart: number? = nil
	local lastS = cum[i0]
	local worstOff, maxSkid = 0, 0
	while rig.time < 4 * total / math.max(vmax * 0.3, 5) do
		local b = rig.body
		-- nearest segment, searched forward from the last one
		local bestD, bestI, bestT = math.huge, near, 0
		for k = 0, 12 do
			local j = (near + k - 1) % n + 1
			local a, c = pts[j], pts[j % n + 1]
			local ex, ez = c[1] - a[1], c[2] - a[2]
			local l2 = ex * ex + ez * ez
			local t = if l2 > 0 then math.clamp(((b.px - a[1]) * ex + (b.pz - a[2]) * ez) / l2, 0, 1) else 0
			local d = math.sqrt((a[1] + ex * t - b.px) ^ 2 + (a[2] + ez * t - b.pz) ^ 2)
			if d < bestD then
				bestD, bestI, bestT = d, j, t
			end
		end
		near = bestI
		local segLen = (if bestI == n then total else cum[bestI + 1]) - cum[bestI]
		local sNow = cum[bestI] + bestT * segLen
		if rig.time > 0.5 then
			worstOff = math.max(worstOff, bestD)
		end
		if bestD > 12 then
			return 0, worstOff, maxSkid, total, "lost the track"
		end
		if sNow < lastS - total * 0.5 then
			-- crossed the line
			if lapStart then
				return rig.time - lapStart, worstOff, maxSkid, total, rig.bad
			end
			lapStart = rig.time
			worstOff, maxSkid = bestD, 0
		end
		lastS = sNow
		local v = horizontalSpeed(rig)
		-- pursuit target ld ahead along the line
		local ld = math.max(6, 0.4 * v)
		local sT = (sNow + ld) % total
		local j = near
		while not (cum[j] <= sT and sT < (if j == n then total else cum[j + 1])) do
			j = j % n + 1
		end
		local a, c = pts[j], pts[j % n + 1]
		local f = (sT - cum[j]) / math.max((if j == n then total else cum[j + 1]) - cum[j], 1e-6)
		local tx, tz = a[1] + (c[1] - a[1]) * f, a[2] + (c[2] - a[2]) * f
		local qx, qz = tx - b.px, tz - b.pz
		local eta = math.atan2(qx * b.r[1] + qz * b.r[7], qx * -b.r[3] + qz * -b.r[9])
		local delta = math.atan(2 * L * math.sin(eta) / ld)
		local lock = lockRad * (1 - spec.steering.speedReduction * math.clamp(math.abs(forwardSpeed(rig)) / vmax, 0, 1))
		local steer = math.clamp(delta / lock, -1, 1)
		-- speed target a short way ahead
		local vt = math.min(prof[near % n + 1], prof[(near + 1) % n + 1])
		local e = vt - v
		local thr = math.clamp(0.5 + e * 0.5, 0, 1)
		local brk = if e < -0.5 then math.clamp(-e * 0.25, 0, 1) else 0
		setInput(rig, thr, brk, steer)
		frame(rig, dt)
		if rig.bad then
			break
		end
		for _, w in rig.sim.telemetry.wheels do
			maxSkid = math.max(maxSkid, w.skid)
		end
	end
	return 0, worstOff, maxSkid, total, rig.bad or "no lap"
end

-- DriveInput's input ramps (units per second): the brake key; the steer keys, whose build rate
-- falls from STEER_BUILD_LOW at rest to STEER_BUILD_HIGH at vmax (Pro: always the low rate); and
-- the smoothing of an analog stick, so a stick flicked to full lock gets there at STEER_ANALOG
local KEY_BRAKE_UP = 7
local STEER_BUILD_LOW, STEER_BUILD_HIGH = 5.5, 2.2
local STEER_ANALOG = 14

local function approach(cur: number, target: number, rate: number, dt: number): number
	if cur < target then
		return math.min(target, cur + rate * dt)
	end
	return math.max(target, cur - rate * dt)
end

-- the rate the steering builds at on this rig: the keys' (by speed and assist level) or a stick's
local function steerRate(rig: Rig, assists: VehiclePhysics.Assist, stick: boolean): number
	if stick then
		return STEER_ANALOG
	end
	local frac = if assists == "Pro" then 0 else math.clamp(math.abs(forwardSpeed(rig)) / rig.spec.vmax, 0, 1)
	return STEER_BUILD_LOW + (STEER_BUILD_HIGH - STEER_BUILD_LOW) * frac
end

-- Bikes: a rolling start at v0. A bicycle is placed at v0 and pedals to hold it for 0.6 s. The
-- motorbike rides up to v0 from rest first: placed at speed, its wheels start still and the rear
-- one, geared to the engine, takes over a second to spin up (a drivetrain the rider never meets on
-- the road), so its own launch is the honest rolling start.
local function rollTo(rig: Rig, v0: number)
	local dt = 1 / 60
	if rig.spec.engine.rider then
		place(rig, 0, rig.cog, 0, 0, v0)
	else
		place(rig, 0, rig.cog, 0, 0)
		while forwardSpeed(rig) < v0 and rig.time < 30 and not rig.bad do
			setInput(rig, 1, 0, 0)
			frame(rig, dt)
		end
	end
	local t0 = rig.time
	while rig.time - t0 < 0.6 do
		setInput(rig, if forwardSpeed(rig) < v0 then 1 else 0, 0, 0)
		frame(rig, dt)
	end
end

-- Bikes: the rider holds full steering from a rolling start at v0 (built at the keys' rate, or a
-- stick flicked to full lock), pedalling, coasting or braking hard (the brake fully on at once,
-- like a slammed trigger), for up to 3 s. Returns the largest rear-tyre slip angle (degrees), the
-- largest tyre skid telemetry and whether the bike turned round (forward speed below zero while
-- still moving). Braking stops at 3 studs/s, before the brake key would reverse.
local function bikeFullLock(id: string, cast: VehiclePhysics.Cast, v0: number, pedal: "pedal" | "coast" | "brake", assists: VehiclePhysics.Assist, stick: boolean): (number, number, boolean, string?)
	local rig = makeRig(id, assists, nil, cast)
	local dt = 1 / 60
	rollTo(rig, v0)
	local t, steer = 0, 0
	local maxSlip, maxSkid, spun = 0, 0, false
	while t < 3 do
		steer = approach(steer, 1, steerRate(rig, assists, stick), dt)
		setInput(rig, if pedal == "pedal" then 1 else 0, if pedal == "brake" then 1 else 0, steer)
		frame(rig, dt)
		t += dt
		if rig.bad then
			break
		end
		local fwd = forwardSpeed(rig)
		if pedal == "brake" and fwd < 3 then
			break
		end
		if fwd < 0 and horizontalSpeed(rig) > 1 then
			spun = true
		end
		local tel = rig.sim.telemetry
		maxSlip = math.max(maxSlip, math.abs(tel.wheels.R.slipAngle))
		for _, w in tel.wheels do
			maxSkid = math.max(maxSkid, w.skid)
		end
	end
	return math.deg(maxSlip), maxSkid, spun, rig.bad
end

-- Bikes: the tightest steady circle at speed v0. The rider holds full lock with the keys (built at
-- the keys' rate) and pedals to hold v0, for 4 s; over the last 2 s the turning radius is the speed
-- over the yaw rate. Returns the mean radius (studs), the largest tyre skid telemetry and the
-- largest rear-tyre slip angle (degrees) while circling.
local function bikeCircle(id: string, cast: VehiclePhysics.Cast, v0: number): (number, number, number, string?)
	local rig = makeRig(id, "Standard", nil, cast)
	local dt = 1 / 60
	place(rig, 0, rig.cog, 0, 0, v0)
	while rig.time < 0.6 do
		setInput(rig, if forwardSpeed(rig) < v0 then 1 else 0, 0, 0)
		frame(rig, dt)
	end
	local t, steer = 0, 0
	local rSum, n, maxSkid, maxSlip = 0, 0, 0, 0
	while t < 4 do
		steer = approach(steer, 1, steerRate(rig, "Standard", false), dt)
		local v = horizontalSpeed(rig)
		setInput(rig, math.clamp(0.3 + (v0 - v) * 0.4, 0, 1), 0, steer)
		frame(rig, dt)
		t += dt
		if rig.bad then
			break
		end
		if t > 2 then
			local b = rig.body
			local yaw = math.abs(b.wx * b.r[2] + b.wy * b.r[5] + b.wz * b.r[8])
			rSum += v / math.max(yaw, 1e-3)
			n += 1
			local tel = rig.sim.telemetry
			maxSlip = math.max(maxSlip, math.abs(tel.wheels.R.slipAngle))
			for _, w in tel.wheels do
				maxSkid = math.max(maxSkid, w.skid)
			end
		end
	end
	return rSum / math.max(n, 1), maxSkid, math.deg(maxSlip), rig.bad
end

-- Cars and karts: the tightest circle at a crawl or a steady speed v0 on asphalt, Standard. The
-- car drives up to v0 from rest, the driver holds full lock with the keys (built at the keys'
-- rate) and a throttle that holds v0, for 5 s; over the last 2.5 s the turning circle is the
-- CoM's path radius (speed over yaw rate). Returns the mean radius (studs), the mean lateral g,
-- the largest tyre skid telemetry, whether it spun, the lowest up.Y (a tip) and the failure.
local function carCircle(id: string, v0: number): (number, number, number, boolean, number, string?)
	local rig = makeRig(id, "Standard", nil, nil)
	local dt = 1 / 60
	place(rig, 0, rig.cog, 0, 0)
	while forwardSpeed(rig) < v0 and rig.time < 30 and not rig.bad do
		setInput(rig, 1, 0, 0)
		frame(rig, dt)
	end
	local t, steer = 0, 0
	local rSum, gSum, n, maxSkid, spun, minUp = 0, 0, 0, 0, false, 1
	while t < 5 do
		steer = approach(steer, 1, steerRate(rig, "Standard", false), dt)
		local v = horizontalSpeed(rig)
		setInput(rig, math.clamp(0.25 + (v0 - v) * 0.3, 0, 1), if v > v0 + 2 then 0.2 else 0, steer)
		frame(rig, dt)
		t += dt
		if rig.bad then
			break
		end
		minUp = math.min(minUp, rig.body.r[5])
		if forwardSpeed(rig) < 0.3 * v then
			spun = true
		end
		if t > 2.5 then
			local b = rig.body
			local yaw = math.abs(b.wx * b.r[2] + b.wy * b.r[5] + b.wz * b.r[8])
			rSum += v / math.max(yaw, 1e-3)
			gSum += v * yaw / G_STUDS
			n += 1
			for _, w in rig.sim.telemetry.wheels do
				maxSkid = math.max(maxSkid, w.skid)
			end
		end
	end
	return rSum / math.max(n, 1), gSum / math.max(n, 1), maxSkid, spun, minUp, rig.bad
end

-- Bikes: a stop from v0 on `cast`, the brake building at brakeRate units/s (KEY_BRAKE_UP for the
-- keyboard, math.huge for a slammed trigger) while the steer keys build towards `steer`. With
-- settle > 0 the bike first rides the bend at v0 for that long, so the brake comes on at full
-- lean; with settle = 0 brake and steer go on together from a straight line (a late turn-in).
-- Stops at 3 studs/s. Returns the largest tyre skid telemetry, the largest rear-tyre slip angle
-- (degrees), whether the bike turned round, the stopping distance (studs) and the failure.
local function bikeBrakeStop(id: string, cast: VehiclePhysics.Cast, assists: VehiclePhysics.Assist, v0: number, steer: number, settle: number, brakeRate: number): (number, number, boolean, number, string?)
	local rig = makeRig(id, assists, nil, cast)
	local dt = 1 / 60
	rollTo(rig, v0)
	local s, t = 0, 0
	while t < settle do
		s = approach(s, steer, steerRate(rig, assists, false), dt)
		setInput(rig, if forwardSpeed(rig) < v0 then 1 else 0, 0, s)
		frame(rig, dt)
		t += dt
	end
	local brake, dist = 0, 0
	local maxSkid, maxSlip, spun = 0, 0, false
	local b = rig.body
	local px, pz = b.px, b.pz
	t = 0
	while t < 5 and not rig.bad do
		s = approach(s, steer, steerRate(rig, assists, false), dt)
		brake = approach(brake, 1, brakeRate, dt)
		setInput(rig, 0, brake, s)
		frame(rig, dt)
		t += dt
		dist += math.sqrt((b.px - px) ^ 2 + (b.pz - pz) ^ 2)
		px, pz = b.px, b.pz
		local fwd = forwardSpeed(rig)
		if fwd < 3 then
			break
		end
		if fwd < 0 and horizontalSpeed(rig) > 1 then
			spun = true
		end
		local tel = rig.sim.telemetry
		maxSlip = math.max(maxSlip, math.abs(tel.wheels.R.slipAngle))
		for _, w in tel.wheels do
			maxSkid = math.max(maxSkid, w.skid)
		end
	end
	return maxSkid, math.deg(maxSlip), spun, dist, rig.bad
end

-- Hold, reverse, manual gearbox, Full assists and 30/144 fps behaviour on one car.
local function behaviour(id: string): { string }
	local notes: { string } = {}
	local spec = VehicleSpecs.get(id)
	-- Hold: brakes on, drive cut, engine may rev
	do
		local rig = makeRig(id)
		place(rig, 0, rig.cog, 0, 0)
		rig.input.hold = true
		for _ = 1, 180 do
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
		end
		local moved = math.sqrt(rig.body.px ^ 2 + rig.body.pz ^ 2)
		local tel = rig.sim.telemetry
		check(id, moved < 0.3, string.format("hold: moved %.2f studs", moved))
		if not spec.engine.rider then
			check(id, tel.rpm > spec.engine.idleRpm * 1.5, string.format("hold: engine did not rev (%.0f rpm)", tel.rpm))
		end
		rig.input.hold = false
		for _ = 1, 60 do
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
		end
		check(id, forwardSpeed(rig) > 3, "hold: no launch after release")
		check(id, rig.bad == nil, "hold: " .. tostring(rig.bad))
	end
	-- Reverse: stopped + brake 0.3 s -> R; brake drives backwards; throttle at rest -> 1st
	do
		local rig = makeRig(id)
		place(rig, 0, rig.cog, 0, 0)
		for _ = 1, 30 do
			setInput(rig, 0, 0, 0)
			frame(rig, 1 / 60)
		end
		for _ = 1, 30 do
			setInput(rig, 0, 1, 0)
			frame(rig, 1 / 60)
		end
		check(id, rig.sim.telemetry.gear == -1, "reverse: did not engage R after 0.5 s of brake")
		for _ = 1, 120 do
			setInput(rig, 0, 1, 0)
			frame(rig, 1 / 60)
		end
		local v = forwardSpeed(rig)
		check(id, v < -1, string.format("reverse: speed %.2f after 2 s", v))
		-- throttle now brakes; then at rest it selects 1st
		for _ = 1, 240 do
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
			if rig.sim.telemetry.gear == 1 then
				break
			end
		end
		check(id, rig.sim.telemetry.gear == 1, "reverse: throttle at rest did not select 1st")
		check(id, rig.bad == nil, "reverse: " .. tostring(rig.bad))
	end
	-- Manual gearbox
	if #spec.gearbox.ratios > 1 then
		local rig = makeRig(id, "Standard", "Manual")
		place(rig, 0, rig.cog, 0, 0)
		local maxGear = 1
		for i = 1, 60 * 12 do
			local tel = rig.sim.telemetry
			setInput(rig, 1, 0, 0)
			if tel.rpm > spec.gearbox.upRpm and i % 6 == 0 then
				rig.input.shiftUp = true
			end
			frame(rig, 1 / 60)
			maxGear = math.max(maxGear, rig.sim.telemetry.gear)
		end
		check(id, maxGear >= math.min(3, #spec.gearbox.ratios), "manual: shift-up edges did not change gear")
		-- Full assists force the auto box
		rig.sim:setAssists("Full")
		local g0 = rig.sim.telemetry.gear
		for _ = 1, 600 do
			setInput(rig, 0, 1, 0)
			frame(rig, 1 / 60)
		end
		check(id, rig.sim.telemetry.gear < g0 or g0 <= 1, "manual: Full assists did not force auto downshifts")
		check(id, rig.bad == nil, "manual: " .. tostring(rig.bad))
	end
	-- Neutral left in the manual box, then the auto box (G, or Full assists): it must drive off
	do
		local rig = makeRig(id, "Standard", "Manual")
		place(rig, 0, rig.cog, 0, 0)
		for _ = 1, 30 do
			setInput(rig, 0, 0, 0)
			frame(rig, 1 / 60)
		end
		rig.input.shiftDown = true
		frame(rig, 1 / 60)
		if spec.kind == "Bike" then
			-- a bicycle has no gear lever and no neutral: the rider's box ignores shift edges
			check(id, rig.sim.telemetry.gear >= 1, string.format("bike: shift down from 1st gave gear %d (a bike has no neutral)", rig.sim.telemetry.gear))
		else
			check(id, rig.sim.telemetry.gear == 0, string.format("neutral: shift down from 1st gave gear %d", rig.sim.telemetry.gear))
		end
		rig.sim:setGearbox("Auto")
		for _ = 1, 120 do
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
		end
		check(id, rig.sim.telemetry.gear >= 1 and forwardSpeed(rig) > 3, string.format("neutral: auto box stayed in gear %d (%.1f studs/s)", rig.sim.telemetry.gear, forwardSpeed(rig)))
	end
	-- Off the throttle the engine keeps following the road: braking down through the gears the
	-- rpm (tachometer, engine audio) must not sink to idle while a higher gear is still engaged
	if not spec.engine.rider and #spec.gearbox.ratios > 2 then
		local rig = makeRig(id)
		place(rig, 0, rig.cog, 0, 0)
		while forwardSpeed(rig) < 0.8 * spec.vmax and rig.time < 60 do
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
		end
		local floorRpm = spec.engine.idleRpm + 0.2 * (spec.engine.redlineRpm - spec.engine.idleRpm)
		local low, lowGear = math.huge, 0
		local t0 = rig.time
		while forwardSpeed(rig) > 2 and rig.time - t0 < 30 do
			setInput(rig, 0, 0.6, 0)
			frame(rig, 1 / 60)
			local tel = rig.sim.telemetry
			if tel.gear >= 2 and rig.time - t0 > 0.3 and tel.rpm < low then
				low, lowGear = tel.rpm, tel.gear
			end
		end
		check(id, low >= floorRpm, string.format("downshift: rpm fell to %.0f in gear %d while braking (floor %.0f)", low, lowGear, floorRpm))
	end
	-- Steering sign: + steer turns right (heading towards +X from -Z)
	do
		local rig = makeRig(id)
		place(rig, 0, rig.cog, 0, 0)
		local v = math.min(spec.vmax * 0.35, 25)
		while forwardSpeed(rig) < v and rig.time < 30 do
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
		end
		for _ = 1, 90 do
			setInput(rig, 0.3, 0, 0.6)
			frame(rig, 1 / 60)
			if -rig.body.r[3] > 0.5 then
				break -- turned right far enough (agile bikes would carry on past 180 degrees)
			end
		end
		local lookX = -rig.body.r[3]
		check(id, lookX > 0.3, string.format("steer: +steer should turn right (look.X %.2f)", lookX))
		local wt = rig.sim.telemetry.wheels[rig.mounts[1].name]
		check(id, wt.steer < 0, "steer: wheel telemetry steer for a right turn should be negative")
		if spec.kind == "Bike" then
			check(id, rig.sim.telemetry.lean > 0.05, string.format("bike: lean %.2f should be + into a right turn", rig.sim.telemetry.lean))
		end
		check(id, rig.bad == nil, "steer: " .. tostring(rig.bad))
	end
	-- Speed-sensitive lock (spec §7): Standard trims the lock with speed, Pro steers the full lock
	if spec.steering.speedReduction > 0.05 then
		local function lockAt(assists: VehiclePhysics.Assist): number
			local rig = makeRig(id, assists)
			place(rig, 0, rig.cog, 0, 0)
			local v = 0.6 * spec.vmax
			while forwardSpeed(rig) < v and rig.time < 40 do
				setInput(rig, 1, 0, 0)
				frame(rig, 1 / 60)
			end
			for _ = 1, 15 do
				setInput(rig, 0, 0, 1)
				frame(rig, 1 / 60)
			end
			return rig.sim.telemetry.steer
		end
		local std, pro = lockAt("Standard"), lockAt("Pro")
		if spec.kind == "Bike" then
			-- the rider's grip-limited lock applies at every assist level
			check(id, math.abs(std - pro) < 0.02 and pro < 0.9, string.format("lock: a bike's Standard %.2f and Pro %.2f should both be grip-limited at speed", std, pro))
		else
			check(id, std < 0.97 * pro, string.format("lock: Standard %.2f should be under Pro %.2f at speed", std, pro))
			check(id, pro > 0.9, string.format("lock: Pro should reach the full lock at speed (%.2f)", pro))
		end
	end
	-- Surfaces: a gravel trap (Pebble, Grip 0.45, Drag 2.5, as the circuit builds them) slows a
	-- coasting vehicle harder than asphalt, and it can still drive out
	do
		local vGate = 0.5 * spec.vmax
		local function run(gravelFrom: number?): (number, number, number, string?)
			local cast = if gravelFrom
				then Shim.flatGround({ { x0 = -1e6, x1 = 1e6, z0 = -1e6, z1 = gravelFrom, material = "Pebble", grip = 0.45, drag = 2.5 } })
				else nil
			local rig = makeRig(id, nil, nil, cast)
			place(rig, 0, rig.cog, 0, 0)
			while forwardSpeed(rig) < vGate and rig.time < 60 and not rig.bad do
				setInput(rig, 1, 0, 0)
				frame(rig, 1 / 60)
			end
			local gateZ = rig.body.pz
			for _ = 1, 60 do
				setInput(rig, 0, 0, 0)
				frame(rig, 1 / 60)
			end
			local coasted = forwardSpeed(rig)
			for _ = 1, 120 do
				setInput(rig, 1, 0, 0)
				frame(rig, 1 / 60)
			end
			return coasted, forwardSpeed(rig), gateZ, rig.bad
		end
		local vAsphalt, _, gateZ = run(nil)
		-- the trap starts just past the front wheels at the gate, so the run-up is all asphalt
		local vGravel, vOut, _, bad = run(gateZ - spec.wheelbase / S - 1)
		local lostA, lostG = vGate - vAsphalt, vGate - vGravel
		check(id, bad == nil, "gravel: " .. tostring(bad))
		check(id, lostG > lostA + 0.08 * G_STUDS, string.format("gravel: lost %.1f studs/s coasting 1 s vs %.1f on asphalt", lostG, lostA))
		-- engines pull out of it; riders settle at a slow crawl but never get stuck
		check(id, vOut > math.min(vGravel + 1, 0.2 * spec.vmax), string.format("gravel: could not drive on (%.1f -> %.1f studs/s)", vGravel, vOut))
		table.insert(notes, string.format("gravel coast 1 s from %.0f studs/s: -%.1f (asphalt -%.1f), drives on to %.1f", vGate, lostG, lostA, vOut))
	end
	-- Stress at 30 fps, 144 fps, a jittery frame rate (1/144..1/20 s) and 20 fps (the dt clamp) on
	-- VehicleService's own chassis box: slalom at speed, then brake hard while turning, then settle
	local stressCases = {
		{ fps = 30, box = nil :: any, label = "30 fps" },
		{ fps = 144, box = nil :: any, label = "144 fps" },
		{ fps = 0, box = nil :: any, label = "jitter fps" },
		{ fps = 20, box = serviceBox(spec), label = "20 fps service chassis" },
	}
	for _, case in stressCases do
		local fps = case.fps
		local rig = makeRig(id, nil, nil, nil, case.box)
		place(rig, 0, rig.cog, 0, 0)
		local seed = 12345
		local function nextDt(): number
			if fps > 0 then
				return 1 / fps
			end
			seed = (seed * 1103515245 + 12345) % 2147483648
			return 1 / 144 + (1 / 20 - 1 / 144) * (seed / 2147483648)
		end
		local label = case.label
		local maxRoll = 0
		while rig.time < 25 and not rig.bad do
			local t = rig.time
			if t < 12 then
				setInput(rig, 1, 0, 0.7 * math.sin(t * 1.7))
			elseif t < 17 then
				setInput(rig, 0, 1, 0.5)
			else
				setInput(rig, 0, 0, 0)
			end
			frame(rig, nextDt())
			maxRoll = math.max(maxRoll, math.abs(rig.body.r[4])) -- RightVector.Y = sin(roll)
		end
		if spec.kind == "Bike" then
			-- the tyres never roll a single-track chassis; only the visual lean tilts the rider
			check(id, maxRoll < 0.15, string.format("%s stress: bike chassis rolled to %.0f deg", label, math.deg(math.asin(math.min(1, maxRoll)))))
		end
		local lo, hi = math.huge, -math.huge
		local t0 = rig.time
		while rig.time - t0 < 2 do
			setInput(rig, 0, 1, 0)
			frame(rig, nextDt())
			if rig.time - t0 > 1 then
				lo = math.min(lo, rig.body.py)
				hi = math.max(hi, rig.body.py)
			end
		end
		check(id, rig.bad == nil, string.format("%s stress: %s", label, tostring(rig.bad)))
		check(id, hi - lo < 0.5, string.format("%s stress: bounce %.2f studs at rest", label, hi - lo))
		check(id, math.abs((lo + hi) * 0.5 - rig.cog) < 0.2, string.format("%s stress: rest height off by %.2f", label, (lo + hi) * 0.5 - rig.cog))
	end
	return notes
end

-- The flight zone's sides (sim.edge, DriveController in free roam): flying flat out at a side,
-- the craft eases to a stop EDGE_STOP (20) inside it and never reaches it (the server's clamp
-- past it stopped it dead and moved it back up to 48 studs). Starting `z0` along z, heading `yaw`,
-- full throttle for `secs`. Returns the closest it came to a side, how far inside one it ended,
-- and its final speed along x.
local function edgeRun(id: string, yaw: number, edge: number, z0: number, secs: number): (number, number, number, string?)
	local rig = makeRig(id)
	local fl = rig.spec.flight
	assert(fl, "flight spec")
	place(rig, 0, 80, z0, yaw, fl.maxSpeed / S * 0.95)
	rig.sim:setFlight(true)
	;(rig.sim :: any).edge = edge
	local closest = math.huge
	while rig.time < secs and not rig.bad do
		setInput(rig, 1, 0, 0)
		frame(rig, 1 / 60)
		local b = rig.body
		closest = math.min(closest, edge - math.max(math.abs(b.px), math.abs(b.pz)))
	end
	local b = rig.body
	return closest, edge - math.max(math.abs(b.px), math.abs(b.pz)), math.abs(b.vx), rig.bad
end

-- Flight: take off, climb, hold altitude, cruise at the cap, respect the ceiling.
local function flightTest(id: string): string
	local rig = makeRig(id)
	local spec = rig.spec
	local fl = spec.flight
	assert(fl, "flight spec")
	place(rig, 0, rig.cog, 0, 0)
	for _ = 1, 30 do
		frame(rig, 1 / 60)
	end
	rig.sim:setFlight(true)
	local inp = rig.input
	-- climb to ~60 studs
	while rig.body.py < 60 and rig.time < 30 do
		inp.lift = 1
		setInput(rig, 0.5, 0, 0)
		frame(rig, 1 / 60)
	end
	check(id, rig.body.py >= 60, string.format("flight: did not climb (y %.1f)", rig.body.py))
	-- hold altitude at full thrust for 20 s, with some turning
	local yLo, yHi, vMax = rig.body.py, rig.body.py, 0
	for i = 1, 60 * 20 do
		inp.lift = 0
		setInput(rig, 1, 0, if i > 600 then 0.5 else 0)
		frame(rig, 1 / 60)
		if i == 121 then
			yLo, yHi = rig.body.py, rig.body.py -- 2 s to level off after letting go of climb
		elseif i > 121 then
			yLo = math.min(yLo, rig.body.py)
			yHi = math.max(yHi, rig.body.py)
		end
		local v = math.sqrt(rig.body.vx ^ 2 + rig.body.vy ^ 2 + rig.body.vz ^ 2)
		vMax = math.max(vMax, v)
	end
	local capStuds = fl.maxSpeed / S
	check(id, yHi - yLo < 12, string.format("flight: altitude wandered %.1f studs", yHi - yLo))
	check(id, vMax <= capStuds * 1.06, string.format("flight: speed %.1f over cap %.1f", vMax, capStuds))
	check(id, vMax >= capStuds * 0.85, string.format("flight: speed %.1f well under cap %.1f", vMax, capStuds))
	-- climb to the ceiling
	for _ = 1, 60 * 40 do
		inp.lift = 1
		setInput(rig, 0.6, 0, 0)
		frame(rig, 1 / 60)
	end
	local ceilingY = rig.body.py
	check(id, ceilingY <= 420 + 6 and ceilingY >= 420 - 30, string.format("flight: ceiling not held (y %.1f)", ceilingY))
	local w = rig.sim.telemetry.wheels.FL
	check(id, w.offset < -0.5 * spec.suspension.travel / S, "flight: wheels should hang at droop")
	check(id, rig.sim.telemetry.flying, "flight: telemetry.flying false")
	check(id, rig.bad == nil, "flight: " .. tostring(rig.bad))
	-- the flight floor (over the Grand Prix circuit): a full dive, nose down, stops on it
	do
		local sd = rig.sim :: any
		local floorY = rig.body.py - 100
		sd.floor = floorY
		local lowest = math.huge
		for _ = 1, 60 * 15 do
			inp.lift = -1
			inp.pitch = -1
			setInput(rig, 1, 0, 0)
			frame(rig, 1 / 60)
			lowest = math.min(lowest, rig.body.py)
		end
		inp.pitch = 0
		check(id, lowest >= floorY - 1, string.format("flight: dove %.1f studs under the floor", floorY - lowest))
		sd.floor = -math.huge
	end
	-- land: switch off and fall back to the ground, wheels take the load
	rig.sim:setFlight(false)
	rig.body.py = rig.cog + 4
	rig.body.vx, rig.body.vy, rig.body.vz = 0, 0, 0
	for _ = 1, 60 * 4 do
		inp.lift = 0
		setInput(rig, 0, 1, 0)
		frame(rig, 1 / 60)
	end
	check(id, math.abs(rig.body.py - rig.cog) < 0.2, string.format("flight: landing rest height off %.2f", rig.body.py - rig.cog))
	check(id, rig.bad == nil, "landing: " .. tostring(rig.bad))
	-- hard landing: Flight switched off while cruising in a turn 60+ studs up, at 20 fps on the
	-- service chassis (the car free-falls and slams in at ~70 studs/s, still yawing)
	local hard = makeRig(id, nil, nil, nil, serviceBox(spec))
	place(hard, 0, hard.cog, 0, 0)
	for _ = 1, 20 do
		frame(hard, 1 / 20)
	end
	hard.sim:setFlight(true)
	while hard.body.py < 60 and hard.time < 30 do
		hard.input.lift = 1
		setInput(hard, 0.6, 0, 0)
		frame(hard, 1 / 20)
	end
	for _ = 1, 20 * 8 do
		hard.input.lift = 0
		setInput(hard, 1, 0, 0.5)
		frame(hard, 1 / 20)
	end
	hard.sim:setFlight(false)
	local hardUp = 1
	for _ = 1, 20 * 6 do
		setInput(hard, 0, 1, 0)
		frame(hard, 1 / 20)
		hardUp = math.min(hardUp, hard.body.r[5])
	end
	check(id, hard.bad == nil, "hard landing: " .. tostring(hard.bad))
	check(id, hardUp > 0.5, string.format("hard landing: rolled to up.Y %.2f", hardUp))
	check(id, math.abs(hard.body.py - hard.cog) < 0.2, string.format("hard landing: rest height off %.2f", hard.body.py - hard.cog))
	return string.format("flight: climb ok, alt band %.1f studs, vmax %.1f/%.1f studs/s, ceiling y %.0f, hard landing up.Y >= %.2f", yHi - yLo, vMax, capStuds, ceilingY, hardUp)
end

------------------------------------------------------------------------------------------------
-- Specs probe

local function printSpecs()
	print(string.format("%-11s %6s %5s %6s %6s %5s %5s %6s %6s %5s %5s %5s %5s", "id", "kg", "kW", "top", "vmax", "err%", "cdA", "clA", "0-X", "brk m", "lat0", "latV", "gears"))
	for _, v in Vehicles.List do
		if v.heli then
			continue -- the helicopter flies on its rotor (tools/test_heli.luau)
		end
		local spec = VehicleSpecs.get(v.id)
		local top = VehicleSpecs.topSpeed(v.id)
		local target = testTarget(spec)
		local _, _, lat0 = VehicleSpecs.envelope(v.id, 10)
		local _, _, latV = VehicleSpecs.envelope(v.id, spec.vmax * 0.8)
		print(
			string.format(
				"%-11s %6.0f %5.1f %6.1f %6.0f %5.1f %5.2f %6.2f %6.2f %5.1f %5.2f %5.2f %5d",
				v.id,
				spec.massKg,
				(spec.engine.powerW or 0) / 1000,
				top,
				spec.vmax,
				(top / spec.vmax - 1) * 100,
				spec.aero.cdA,
				spec.aero.clA,
				envTime(v.id, 0, target),
				envBrake(v.id, target) * S,
				lat0 / G_STUDS,
				latV / G_STUDS,
				#spec.gearbox.ratios
			)
		)
	end
end

------------------------------------------------------------------------------------------------
-- Main

local only: { [string]: boolean } = {}
local mode = "all"
for _, a in args do
	if a == "specs" then
		mode = "specs"
	elseif a == "quick" then
		mode = "quick"
	elseif a == "circle" then
		mode = "circle"
	elseif string.sub(a, 1, 6) == "trace=" then
		TRACE = tonumber(string.sub(a, 7))
	else
		only[a] = true
	end
end

-- every id in Vehicles.List must have a spec
for _, v in Vehicles.List do
	check(v.id, VehicleSpecs.find(v.id) ~= nil, "missing spec")
end

if mode == "specs" then
	printSpecs()
	return
end
if mode == "circle" then
	for _, v in Vehicles.List do
		local spec = VehicleSpecs.get(v.id)
		if (next(only) == nil or only[v.id]) and spec.kind ~= "Bike" and not v.heli then
			local parts = {}
			for _, v0 in { 6, 10, 16, 30 } do
				local r, g, sk, sp, up, bad = carCircle(v.id, v0)
				table.insert(parts, string.format("%d: R %.2f %.2fg sk %.2f%s up %.3f%s", v0, r, g, sk, if sp then " SPUN" else "", up, if bad then " " .. bad else ""))
			end
			local b60, v60 = skidpad(v.id, 60)
			local vT = 0.7 * spec.vmax
			local _, _, lt = VehicleSpecs.envelope(v.id, vT)
			local Rf = vT * vT / lt
			local bf, vf = skidpad(v.id, Rf)
			local g75, e75 = heldLock(v.id, spec.vmax * 0.75)
			print(string.format("%-11s %s | pad60 %.2fg @%.0f | fast R%.0f %.2fg @%.0f | lock75 %.2fg end %.0f", v.id, table.concat(parts, "; "), b60 / G_STUDS, v60, Rf, bf / G_STUDS, vf, g75, e75))
		end
	end
	return
end

local results: { Result } = {}
-- tier-0 Dirt Track lap times by vehicle id (bikes and the Rental Kart), for the ladder
local dirtLaps: { [string]: number } = {}
local dirtLen = 0 -- its length, studs
-- the tier-0 Dirt Track's surface: Ground with a Grip attribute of 1.0 (TrackLayers)
local DIRT = Shim.flatGround({ { x0 = -1e6, x1 = 1e6, z0 = -1e6, z1 = 1e6, material = "Ground", grip = 1.0 } })
local PLAIN_GROUND = Shim.flatGround({ { x0 = -1e6, x1 = 1e6, z0 = -1e6, z1 = 1e6, material = "Ground" } })
-- the runs on foot (reported beside the tier-0 lap): every shoe's walk speed x Progress.SPRINT_MULT,
-- in shop order, timed on the centreline at the server's cornering cap (Progress.footLapTime, from
-- Config/LapTimes.Foot; tools/check_tracks.luau checks the quickest clean line).
local SPRINTS: { { name: string, speed: number } } = {}
for _, it in Catalog.Items do
	local walk = it.effects.walkSpeed
	if walk then
		table.insert(SPRINTS, { name = it.name, speed = walk * Progress.SPRINT_MULT })
	end
end
local BEND_RADII = { 12, 15, 20, 25, 29 }
-- VehicleFX starts skid marks at 0.4 skid telemetry
local SKID_MARK = 0.4
-- Bikes' full-lock circles on dirt (bikeCircle), radius in studs before the 2026-11-22 tightening
-- (BIKE_LOCK_USE_SLOW 0.7, the mechanical lock as Config/Vehicles has it). The new lock must land
-- between BIKE_CIRCLE_MIN and BIKE_CIRCLE_MAX of these: a tiny bit tighter, never a big change.
-- At 24 studs/s and up the old circle already ran the tyres near their grip (1.4-1.6 g), so there
-- the radius may only stay the same (BIKE_CIRCLE_SAME) or shrink: a tighter one would skid.
local BIKE_CIRCLE_SPEEDS = { 6, 12, 18, 24, 30 }
local BIKE_CIRCLE_WAS: { [string]: { [number]: number } } = {
	RustyBike = { [6] = 5.26, [12] = 5.95, [18] = 12.61, [24] = 18.38, [30] = 25.6 },
	RoadBike = { [6] = 5.38, [12] = 5.9, [18] = 12.54, [24] = 18.1, [30] = 25.89 },
}
local BIKE_CIRCLE_TIGHTER = { [6] = true, [12] = true, [18] = true }
local BIKE_CIRCLE_MIN, BIKE_CIRCLE_MAX = 0.86, 0.94
local BIKE_CIRCLE_SAME = 1.01
-- The Apex Hypercar (owner, play-test 2026-12-03: it turns too wide, and "they are paying for that
-- car, it should be ridiculously over powered"). Its numbers before (playtest/1203-shoes-first:
-- 175 studs/s, 1250 kg, 500 kW, tyre mu 1.5, 26 degrees of front lock and no rear steering),
-- measured by these same helpers: the full-lock circle (carCircle) at 6, 10 and 16 studs/s, the
-- 60-stud pad and the pad on its old fast radius (246 studs: best 1 s of g and the speed it held),
-- held full lock at 75 % of vmax, top speed, 0-100 and 100-0.
local HYPER_WAS = {
	circle = { [6] = 24.65, [10] = 25.11, [16] = 25.82 } :: { [number]: number },
	pad60 = 2.06,
	pad60V = 52,
	fastR = 246,
	fast = 2.66,
	fastV = 121,
	lock75 = 2.87,
	top = 175.6,
	t100 = 2.25,
	brake = 24.6,
}
local HYPER_CIRCLE_SPEEDS = { 6, 10, 16 }
local totalStep, totalSteps, worstStep = 0, 0, 0
local behaviourNotes: { string } = {}
local hitchNotes: { string } = {} -- id |vy|/pitch-roll after four 1/15 s frames
local rideNotes: { string } = {} -- low frame rates, drops and resync per vehicle

for _, v in Vehicles.List do
	local id = v.id
	if (next(only) and not only[id]) or v.heli then
		continue -- (the helicopter has no wheels to drive on: tools/test_heli.luau flies it)
	end
	local spec = VehicleSpecs.get(id)
	local target, label = testTarget(spec)
	local res: Result = {
		id = id,
		settle = "",
		top = 0,
		topEnv = VehicleSpecs.topSpeed(id),
		t0 = 0,
		t0Env = envTime(id, 0, target),
		tMid = 0,
		tMidEnv = envTime(id, 0.35 * spec.vmax, 0.8 * spec.vmax),
		label = label,
		brake = 0,
		brakeEnv = envBrake(id, target) * S,
		lat60 = 0,
		lat60Env = 0,
		lat60Limited = false,
		latFast = 0,
		latFastEnv = 0,
		fastR = 0,
		us = 0,
		ok = true,
	}
	local before = #failures

	-- 1. settle at 30, 60 and 144 fps
	local settleText = {}
	for _, fps in { 30, 60, 144 } do
		local dh, bounce, worst, bad = settle(id, fps, 4)
		check(id, bad == nil, string.format("settle %d fps: %s", fps, tostring(bad)))
		check(id, math.abs(dh) < 0.06, string.format("settle %d fps: rest height off %.3f studs", fps, dh))
		check(id, bounce < 0.02, string.format("settle %d fps: still bouncing %.3f studs", fps, bounce))
		check(id, worst < 0.06, string.format("settle %d fps: wheel offset %.3f at rest", fps, worst))
		table.insert(settleText, string.format("%.3f", bounce))
	end
	res.settle = table.concat(settleText, "/")

	-- 2. acceleration and top speed (60 fps), and frame-rate independence (30 fps)
	local run = accelRun(id, 60, target, 0.35 * spec.vmax, 0.8 * spec.vmax, 150)
	res.top, res.t0, res.tMid = run.top, run.tTarget, run.tMid
	totalStep += run.rig.stepTime
	totalSteps += run.rig.steps
	worstStep = math.max(worstStep, run.rig.maxStep)
	check(id, run.rig.bad == nil, "accel: " .. tostring(run.rig.bad))
	check(id, math.abs(run.top / spec.vmax - 1) <= 0.05, string.format("top speed %.1f vs vmax %d", run.top, spec.vmax))
	check(id, math.abs(run.top / res.topEnv - 1) <= 0.05, string.format("top speed %.1f vs VehicleSpecs.topSpeed %.1f", run.top, res.topEnv))
	if isPedal(spec) then
		check(id, run.tTarget >= 1.5 and run.tTarget <= 3.5, string.format("%s %.2f s (bikes 1.5-3.5 s)", label, run.tTarget))
	elseif spec.kind == "Kart" then
		check(id, run.tTarget >= 2.5 and run.tTarget <= 5.5, string.format("%s %.2f s (karts 3-5 s)", label, run.tTarget))
	else
		local want = ACCEL_TARGET[id] or 3
		check(id, run.tTarget > 0 and math.abs(run.tTarget / want - 1) <= 0.2, string.format("%s %.2f s (target %.1f s)", label, run.tTarget, want))
	end
	check(id, run.tTarget > 0 and math.abs(run.tTarget / res.t0Env - 1) <= 0.12, string.format("envelope %s %.2f s vs sim %.2f s", label, res.t0Env, run.tTarget))
	if res.tMid > 0 then
		check(id, math.abs(res.tMid / res.tMidEnv - 1) <= 0.12, string.format("envelope 35-80%% vmax %.2f s vs sim %.2f s", res.tMidEnv, res.tMid))
	end
	local run30 = accelRun(id, 30, target, 0.35 * spec.vmax, 0.8 * spec.vmax, 40)
	check(id, run30.rig.bad == nil, "accel 30 fps: " .. tostring(run30.rig.bad))
	check(id, run30.tTarget > 0 and math.abs(run30.tTarget / run.tTarget - 1) <= 0.08, string.format("30 fps %s %.2f s vs 60 fps %.2f s", label, run30.tTarget, run.tTarget))

	-- 3. braking from the test speed (Standard: ABS)
	local dist, bad, absSeen = brakeRun(id, target)
	res.brake = dist * S
	check(id, bad == nil, "brake: " .. tostring(bad))
	local lo, hi
	if isPedal(spec) then
		lo, hi = 3.5, 12
	elseif spec.kind == "Bike" then
		lo, hi = 18, 28 -- the motorbike from 100 km/h: about 1.7 g, the front tyre doing it all
	elseif spec.kind == "Kart" then
		lo, hi = 6, 18
	else
		lo, hi = 14, 35
	end
	check(id, res.brake >= lo and res.brake <= hi, string.format("braking %.1f m (window %g-%g)", res.brake, lo, hi))
	check(id, math.abs(res.brake / res.brakeEnv - 1) <= 0.12, string.format("envelope braking %.1f m vs sim %.1f m", res.brakeEnv, res.brake))
	local _ = absSeen

	-- 4. skidpad, radius 60 studs
	local best, bestV, limited, sbad = skidpad(id, 60)
	res.lat60 = best / G_STUDS
	res.lat60Limited = limited
	local _, _, envLat = VehicleSpecs.envelope(id, bestV)
	res.lat60Env = envLat / G_STUDS
	check(id, sbad == nil, "skidpad: " .. tostring(sbad))
	if isPedal(spec) then
		check(id, res.lat60 <= 1.6 and (limited or res.lat60 >= 0.9), string.format("skidpad %.2f g (bikes 0.9-1.6)", res.lat60))
	elseif spec.kind == "Bike" then
		check(id, res.lat60 >= 1.6 and res.lat60 <= 3.2, string.format("skidpad %.2f g (the motorbike 1.6-3.2)", res.lat60))
	elseif spec.kind == "Kart" then
		check(id, res.lat60 >= 1.4 and res.lat60 <= 2.2, string.format("skidpad %.2f g (karts 1.4-2.2)", res.lat60))
	else
		check(id, res.lat60 >= 1.3 and res.lat60 <= 3.2, string.format("skidpad %.2f g (cars at 60 studs 1.3-3.2)", res.lat60))
	end
	if not limited then
		check(id, math.abs(res.lat60 / res.lat60Env - 1) <= 0.12, string.format("envelope lateral %.2f g vs sim %.2f g at %.0f studs/s", res.lat60Env, res.lat60, bestV))
	end

	-- 4b. the tier-0 Dirt Track (the r 30 oval) and tight bends on its surface (radii 12-29):
	-- bikes hold the line without a skid, and the Rental Kart sets the ladder above them
	if mode ~= "quick" and (isPedal(spec) or id == "RentalKart") then
		local speeds: { [number]: number } = {}
		local parts: { string } = {}
		local lapT, lapOff, lapSkid, lapLen, lapBad = trackLap(id, 0, DIRT, 0.95)
		dirtLaps[id] = lapT
		check(id, lapBad == nil and lapT > 0, "tier-0 lap: " .. tostring(lapBad))
		dirtLen = lapLen
		if spec.kind == "Bike" then
			check(id, lapOff <= 5, string.format("tier-0 lap: %.1f studs off the centre line (bikes hold within 5)", lapOff))
			check(id, lapSkid <= SKID_MARK, string.format("tier-0 lap: skid %.2f, braking included (planted bikes stay under %.1f)", lapSkid, SKID_MARK))
		end
		table.insert(parts, string.format("tier-0 lap %.2f s (%.0f studs, off %.1f, skid %.2f)", lapT, lapLen, lapOff, lapSkid))
		for _, R in BEND_RADII do
			local bb, bv, blim, bbad, _, bskid = skidpad(id, R, nil, nil, DIRT)
			speeds[R] = bv
			check(id, bbad == nil, string.format("dirt bend R %d: %s", R, tostring(bbad)))
			if spec.kind == "Bike" then
				check(id, bskid <= SKID_MARK, string.format("dirt bend R %d: skid %.2f at %.1f studs/s (planted bikes stay under %.1f)", R, bskid, bv, SKID_MARK))
				check(id, blim or bb / G_STUDS >= 1.0, string.format("dirt bend R %d: %.2f g at %.1f studs/s (bikes hold 1.0 g or run out of power)", R, bb / G_STUDS, bv))
			end
			table.insert(parts, string.format("R%d %.1f%s %.2fg skid %.2f", R, bv, if blim then "*" else "", bb / G_STUDS, bskid))
		end
		if spec.kind == "Bike" then
			check(id, speeds[29] >= 30, string.format("dirt bend R 29: %.1f studs/s (bikes hold 30, far over a runner's bend cap of about 22 there)", speeds[29]))
			local _, gv = skidpad(id, 29, nil, nil, PLAIN_GROUND)
			table.insert(parts, string.format("plain Ground R29 %.1f", gv))
			-- full-lock circles (the owner, 2026-11-22: "for turning with the bikes the radius needs
			-- to be a little bit smaller, like tinily"): about 9 % under the old radii, still planted
			local circles: { string } = {}
			for _, v0 in BIKE_CIRCLE_SPEEDS do
				local r, cskid, cslip, cbad = bikeCircle(id, DIRT, v0)
				local was = (BIKE_CIRCLE_WAS[id] or {})[v0]
				check(id, cbad == nil and cskid <= SKID_MARK and cslip <= 8, string.format("full-lock circle at %d studs/s: skid %.2f, rear slip %.1f deg%s", v0, cskid, cslip, if cbad then ", " .. cbad else ""))
				if was and BIKE_CIRCLE_TIGHTER[v0] then
					check(id, r <= was * BIKE_CIRCLE_MAX and r >= was * BIKE_CIRCLE_MIN, string.format("full-lock circle at %d studs/s: radius %.2f studs, want %.0f-%.0f %% of the old %.2f", v0, r, BIKE_CIRCLE_MIN * 100, BIKE_CIRCLE_MAX * 100, was))
				elseif was then
					check(id, r <= was * BIKE_CIRCLE_SAME, string.format("full-lock circle at %d studs/s: radius %.2f studs, wider than the old %.2f", v0, r, was))
				end
				table.insert(circles, string.format("%d: R %.2f%s", v0, r, if was then string.format(" (%.0f %%)", r / was * 100) else ""))
			end
			table.insert(parts, "full-lock circles " .. table.concat(circles, ", "))
			-- at every assist level the rider keeps both tyres planted: full steering from speed
			-- with the keys or a flicked stick (pedalling, coasting or braking hard), and keyboard or
			-- slammed-trigger stops in a straight line, at full lean in a settled bend, and turning
			-- in while braking
			for _, level in { "Standard", "Pro", "Full" } :: { VehiclePhysics.Assist } do
				for _, stick in { false, true } do
					local how = if stick then "stick" else "keys"
					for _, v0 in { 10, 20, 30, 40 } do
						for _, pedal in { "pedal", "coast" } :: { "pedal" | "coast" } do
							local slip, skid, spun, lbad = bikeFullLock(id, DIRT, v0, pedal, level, stick)
							check(id, lbad == nil and not spun and slip <= 8 and skid <= SKID_MARK, string.format("%s: full lock (%s) from %d studs/s (%s): rear slip %.1f deg, skid %.2f%s%s", level, how, v0, pedal, slip, skid, if spun then ", turned round" else "", if lbad then ", " .. lbad else ""))
						end
					end
					for _, v0 in { 20, 35 } do
						local slip, skid, spun, lbad = bikeFullLock(id, DIRT, v0, "brake", level, stick)
						check(id, lbad == nil and not spun and slip <= 8 and skid <= SKID_MARK, string.format("%s: full lock (%s) braking from %d studs/s: rear slip %.1f deg, skid %.2f%s%s", level, how, v0, slip, skid, if spun then ", turned round" else "", if lbad then ", " .. lbad else ""))
					end
				end
				local stops: { string } = {}
				for _, v0 in { 20, 30, 38 } do
					for _, rate in { KEY_BRAKE_UP, math.huge } do
						for _, case in { "straight", "full lean", "turn-in" } do
							local steer, leanFirst = if case == "straight" then 0 else 1, if case == "full lean" then 1 else 0
							local skid, slip, spun, stopDist, stopBad = bikeBrakeStop(id, DIRT, level, v0, steer, leanFirst, rate)
							local how = if rate == KEY_BRAKE_UP then "key" else "trigger"
							check(id, stopBad == nil and not spun and slip <= 8 and skid <= SKID_MARK, string.format("%s: %s stop from %d studs/s (%s): skid %.2f, rear slip %.1f deg%s%s", level, case, v0, how, skid, slip, if spun then ", turned round" else "", if stopBad then ", " .. stopBad else ""))
							if level == "Standard" and v0 == 38 and rate == KEY_BRAKE_UP then
								table.insert(stops, string.format("%s %.0f", case, stopDist))
							end
						end
					end
				end
				if #stops > 0 then
					table.insert(parts, "key stops from 38 (studs): " .. table.concat(stops, ", "))
				end
			end
		end
		table.insert(behaviourNotes, id .. ": on dirt (bend speeds in studs/s, * = out of power): " .. table.concat(parts, " | "))
	end

	-- 4c. the Grand Prix Motorbike: on asphalt (it never laps the Dirt Track) the rider keeps both
	-- tyres planted at every assist level, as on the bicycles but at its own speeds: full steering
	-- from speed with the keys or a flicked stick (on the throttle, coasting or braking hard), and
	-- keyboard or slammed-trigger stops in a straight line, at full lean in a settled bend and
	-- turning in while braking
	if mode ~= "quick" and spec.kind == "Bike" and not isPedal(spec) then
		local ASPHALT = Shim.flatGround()
		local parts: { string } = {}
		for _, level in { "Standard", "Pro", "Full" } :: { VehiclePhysics.Assist } do
			for _, stick in { false, true } do
				local how = if stick then "stick" else "keys"
				for _, v0 in { 20, 45, 70, 100 } do
					for _, pedal in { "pedal", "coast" } :: { "pedal" | "coast" } do
						local slip, skid, spun, lbad = bikeFullLock(id, ASPHALT, v0, pedal, level, stick)
						check(id, lbad == nil and not spun and slip <= 8 and skid <= SKID_MARK, string.format("%s: full lock (%s) from %d studs/s (%s): rear slip %.1f deg, skid %.2f%s%s", level, how, v0, pedal, slip, skid, if spun then ", turned round" else "", if lbad then ", " .. lbad else ""))
					end
				end
				for _, v0 in { 45, 100 } do
					local slip, skid, spun, lbad = bikeFullLock(id, ASPHALT, v0, "brake", level, stick)
					check(id, lbad == nil and not spun and slip <= 8 and skid <= SKID_MARK, string.format("%s: full lock (%s) braking from %d studs/s: rear slip %.1f deg, skid %.2f%s%s", level, how, v0, slip, skid, if spun then ", turned round" else "", if lbad then ", " .. lbad else ""))
				end
			end
			local stops: { string } = {}
			for _, v0 in { 45, 90, 135 } do
				for _, rate in { KEY_BRAKE_UP, math.huge } do
					for _, case in { "straight", "full lean", "turn-in" } do
						local steer, leanFirst = if case == "straight" then 0 else 1, if case == "full lean" then 1 else 0
						local skid, slip, spun, stopDist, stopBad = bikeBrakeStop(id, ASPHALT, level, v0, steer, leanFirst, rate)
						local how = if rate == KEY_BRAKE_UP then "key" else "trigger"
						check(id, stopBad == nil and not spun and slip <= 8 and skid <= SKID_MARK, string.format("%s: %s stop from %d studs/s (%s): skid %.2f, rear slip %.1f deg%s%s", level, case, v0, how, skid, slip, if spun then ", turned round" else "", if stopBad then ", " .. stopBad else ""))
						if level == "Standard" and v0 == 135 and rate == KEY_BRAKE_UP then
							table.insert(stops, string.format("%s %.0f", case, stopDist))
						end
					end
				end
			end
			if #stops > 0 then
				table.insert(parts, "key stops from 135 (studs): " .. table.concat(stops, ", "))
			end
		end
		table.insert(behaviourNotes, id .. ": on asphalt: " .. table.concat(parts, " | "))
	end

	-- 5. fast skidpad for cars (and the motorbike): the radius where the limit sits near 70 % of vmax
	if spec.kind == "Car" or (spec.kind == "Bike" and not isPedal(spec)) then
		local vT = 0.7 * spec.vmax
		local _, _, lt = VehicleSpecs.envelope(id, vT)
		local R = vT * vT / lt
		res.fastR = R
		local fb, fv, flim, fbad = skidpad(id, R)
		res.latFast = fb / G_STUDS
		local _, _, le = VehicleSpecs.envelope(id, fv)
		res.latFastEnv = le / G_STUDS
		check(id, fbad == nil, "fast skidpad: " .. tostring(fbad))
		check(id, res.latFast >= 2.0 and res.latFast <= 5.5, string.format("fast skidpad %.2f g (cars 2-5.5)", res.latFast))
		if not flim then
			check(id, math.abs(res.latFast / res.latFastEnv - 1) <= 0.12, string.format("envelope lateral %.2f g vs sim %.2f g at %.0f studs/s (R %.0f)", res.latFastEnv, res.latFast, fv, R))
		end
	end

	-- 5a. the Apex Hypercar is the most overpowered car in the game: a turning circle as tight as the
	-- Rental Kart's at walking pace (four-wheel steering), and more grip, speed, launch and braking
	-- than the GP-1 Champion, all far past its own old numbers (HYPER_WAS)
	if id == "Hypercar" then
		local champ = Vehicles.ById.F1Champion
		local parts: { string } = {}
		for _, v0 in HYPER_CIRCLE_SPEEDS do
			local r, g, sk, spun, up, cbad = carCircle(id, v0)
			local kart = carCircle("RentalKart", v0)
			local was = HYPER_WAS.circle[v0]
			check(id, cbad == nil and not spun and up > 0.95, string.format("full-lock circle at %d studs/s: spun %s, up.Y %.3f, %s", v0, tostring(spun), up, tostring(cbad)))
			check(id, sk <= 0.15, string.format("full-lock circle at %d studs/s skids (%.2f, want at most 0.15)", v0, sk))
			check(id, r <= kart, string.format("full-lock circle at %d studs/s: radius %.2f studs, wider than the Rental Kart's %.2f", v0, r, kart))
			check(id, r <= was * 0.4, string.format("full-lock circle at %d studs/s: radius %.2f studs, want at most 40 %% of the old %.2f", v0, r, was))
			table.insert(parts, string.format("circle at %d: R %.2f (kart %.2f, was %.2f, %.2f g)", v0, r, kart, was, g))
		end
		local cPad, cPadV = skidpad("F1Champion", 60)
		check(id, res.lat60 >= HYPER_WAS.pad60 * 1.3 and res.lat60 > cPad / G_STUDS * 1.1, string.format("60-stud pad %.2f g: want 1.3 x the old %.2f and 1.1 x the GP-1 Champion's %.2f", res.lat60, HYPER_WAS.pad60, cPad / G_STUDS))
		local _, padV = skidpad(id, 60)
		local fG, fV, _, fBad = skidpad(id, HYPER_WAS.fastR)
		local cG, cV = skidpad("F1Champion", HYPER_WAS.fastR)
		check(id, fBad == nil, "pad on the old fast radius: " .. tostring(fBad))
		check(id, fV >= HYPER_WAS.fastV * 1.2 and fV > cV * 1.05 and fG > cG, string.format("R %d pad %.0f studs/s at %.2f g: want 1.2 x the old %.0f and past the GP-1 Champion's %.0f at %.2f g", HYPER_WAS.fastR, fV, fG / G_STUDS, HYPER_WAS.fastV, cV, cG / G_STUDS))
		local g75, v75, spun75 = heldLock(id, spec.vmax * 0.75)
		check(id, not spun75 and g75 >= HYPER_WAS.lock75 * 1.5, string.format("held full lock at 75 %% vmax: %.2f g, want 1.5 x the old %.2f", g75, HYPER_WAS.lock75))
		check(id, spec.vmax > champ.vmax and res.top > champ.vmax * 1.05 and res.top >= HYPER_WAS.top * 1.1, string.format("top speed %.1f: want past the GP-1 Champion's %d by 5 %% and 1.1 x the old %.1f", res.top, champ.vmax, HYPER_WAS.top))
		local quickest = math.huge
		for other, t in ACCEL_TARGET do
			if other ~= id then
				quickest = math.min(quickest, t)
			end
		end
		check(id, run.tTarget < quickest * 0.8 and run.tTarget <= HYPER_WAS.t100 * 0.75, string.format("0-100 %.2f s: want 0.8 x the quickest other car's target %.2f and 0.75 x the old %.2f", run.tTarget, quickest, HYPER_WAS.t100))
		check(id, res.brake < HYPER_WAS.brake * 0.8 and res.brake < envBrake("F1Champion", target) * S, string.format("100-0 in %.1f m: want 0.8 x the old %.1f and under the GP-1 Champion's", res.brake, HYPER_WAS.brake))
		table.insert(parts, string.format("60-stud pad %.2f g at %.0f studs/s (was %.2f at %d; GP-1 Champion %.2f at %.0f)", res.lat60, padV, HYPER_WAS.pad60, HYPER_WAS.pad60V, cPad / G_STUDS, cPadV))
		table.insert(parts, string.format("R %d pad %.2f g at %.0f (was %.2f at %d; GP-1 Champion %.2f at %.0f)", HYPER_WAS.fastR, fG / G_STUDS, fV, HYPER_WAS.fast, HYPER_WAS.fastV, cG / G_STUDS, cV))
		table.insert(parts, string.format("full lock at 75 %% %.2f g at %.0f (was %.2f)", g75, v75, HYPER_WAS.lock75))
		table.insert(parts, string.format("top %.1f (was %.1f), 0-100 %.2f s (was %.2f), 100-0 %.1f m (was %.1f)", res.top, HYPER_WAS.top, run.tTarget, HYPER_WAS.t100, res.brake, HYPER_WAS.brake))
		table.insert(behaviourNotes, id .. ": " .. table.concat(parts, " | "))
	end

	-- 5b. held full lock (Standard) at 35, 55 and 75 % of vmax: no car or kart spins, and the
	-- formula cars hold their grip (2026-11-19: the GP-1 used to slide wide at about 1.5 g)
	if spec.kind ~= "Bike" and not spec.flight then
		for _, f in { 0.35, 0.55, 0.75 } do
			local g, vEnd, spun = heldLock(id, spec.vmax * f)
			check(id, not spun, string.format("held full lock at %.0f%% vmax spun", f * 100))
			if string.sub(id, 1, 2) == "F1" then
				-- at 3-4 g (the assisted grip) the cornering drag costs more than the engine gives back,
				-- so the held lock may bleed a little speed: 85 % (it was 90 % at 1.8 g)
				check(id, g >= 1.7 and vEnd >= 0.85 * spec.vmax * f, string.format("held full lock at %.0f%% vmax: %.2f g, %.0f of %.0f studs/s (want 1.7 g, 85 %%)", f * 100, g, vEnd, spec.vmax * f))
			end
			-- holding W through it: no spin, and a steady turn (the old slip-fed lock collapsed and
			-- gave back the steering over and over, a yaw wobble)
			local _, _, spunW, steady, skidW = heldLock(id, spec.vmax * f, true)
			-- the owner: "no skidding unless I press the handbrake" (squeal and marks start at 0.9
			-- of the peak slip; Standard holds the front at 0.85 and TC the driven tyres too)
			check(id, skidW <= 0.15, string.format("held full lock and full throttle at %.0f%% vmax skids (%.2f, want at most 0.15)", f * 100, skidW))
			check(id, not spunW, string.format("held full lock and full throttle at %.0f%% vmax spun", f * 100))
			if spec.kind ~= "Kart" then
				check(id, steady >= 0.7, string.format("held full lock and full throttle at %.0f%% vmax: yaw dips to %.0f%% of its mean (want 70 %%)", f * 100, steady * 100))
			end
		end
	end

	-- 6. a hitch at speed (four 1/15 s frames) must not bounce or pitch the car
	if mode ~= "quick" then
		local vy, w, bad = hitchRun(id)
		check(id, bad == nil, string.format("hitch: %s", tostring(bad)))
		check(id, vy <= 1.0, string.format("hitch: bounced at %.2f studs/s", vy))
		check(id, w <= 0.15, string.format("hitch: pitched or rolled at %.2f rad/s", w))
		if TRACE then
			print(string.format("%s hitch: |vy| %.2f studs/s, pitch/roll %.3f rad/s", id, vy, w))
		end
		table.insert(hitchNotes, string.format("%s %.2f/%.3f", id, vy, w))
	end

	-- 7. ride: flat out at steady low frame rates, hard landings, and a resync at top speed
	if mode ~= "quick" then
		local lowNotes = {}
		local _, _, _, top60, _, clear60 = lowFpsStraight(id, 60)
		for _, fps in { 30, 24, 20, 17, 15 } do
			local vy, off, swing, top, bottomed, clear, bad = lowFpsStraight(id, fps)
			check(id, bad == nil, string.format("flat out at %d fps: %s", fps, tostring(bad)))
			check(id, off == 0, string.format("flat out at %d fps: a wheel left the road in %d frames", fps, off))
			check(id, vy < 1.0, string.format("flat out at %d fps: hopping at %.2f studs/s", fps, vy))
			check(id, swing < 0.1, string.format("flat out at %d fps: ride height swings %.2f studs", fps, swing))
			-- (0.99: a chassis scraping the road at 0.2 friction costs about 2 %)
			check(id, top >= top60 * 0.99, string.format("flat out at %d fps: top speed %.1f, %.1f at 60 fps", fps, top, top60))
			check(id, bottomed == 0, string.format("flat out at %d fps: the chassis box touched the road in %d physics steps", fps, bottomed))
			check(id, clear >= 0.1, string.format("flat out at %d fps: chassis box %.2f studs off the road (%.2f at 60 fps)", fps, clear, clear60))
			table.insert(lowNotes, string.format("%d fps %.2f/%.2f/%.0f/%.2f", fps, vy, swing, top, clear))
		end
		-- the open-world road's folds: the chassis box never goes under the road
		for _, fps in { 30, 20, 15 } do
			local _, _, _, _, _, clear, bad = lowFpsStraight(id, fps, true)
			check(id, bad == nil, string.format("folded road at %d fps: %s", fps, tostring(bad)))
			check(id, clear > 0, string.format("folded road at %d fps: chassis box %.2f studs into the road", fps, -clear))
			table.insert(lowNotes, string.format("folded %d fps %.2f", fps, clear))
		end
		local dropNotes = {}
		for _, fps in { 60, 30, 24, 20, 15 } do
			for _, h in { 3, 5, 10, 20 } do
				local peak, minUp, bad = dropRun(id, h, fps)
				check(id, bad == nil, string.format("drop %d studs at %d fps: %s", h, fps, tostring(bad)))
				check(id, peak < 0.35, string.format("drop %d studs at %d fps: bounced %.2f studs over its rest height", h, fps, peak))
				check(id, minUp > 0.8, string.format("drop %d studs at %d fps: tipped to up.Y %.2f", h, fps, minUp))
				table.insert(dropNotes, string.format("%d@%d %.2f", h, fps, peak))
			end
		end
		local v0, vMin, g0, gMin = resyncRun(id)
		check(id, vMin >= v0 * 0.97, string.format("resync at %.0f studs/s: slowed to %.0f", v0, vMin))
		check(id, gMin >= g0 - 1, string.format("resync in gear %d: dropped to gear %d", g0, gMin))
		table.insert(rideNotes, string.format("%s: flat out |vy|/swing/top %s; drop rebound %s; resync %.0f -> min %.0f (gear %d -> %d)", id, table.concat(lowNotes, ", "), table.concat(dropNotes, ", "), v0, vMin, g0, gMin))
	end

	-- 8. behaviour checks and stress at 30/144 fps
	if mode ~= "quick" then
		for _, n in behaviour(id) do
			table.insert(behaviourNotes, id .. ": " .. n)
		end
		if spec.flight then
			table.insert(behaviourNotes, id .. ": " .. flightTest(id))
			local edgeNotes = {}
			-- straight at the -z side, straight at the +x side
			for _, case in { { 0, "-z" }, { -math.pi / 2, "+x" } } do
				local closest, stop, _, bad = edgeRun(id, case[1], 900, 0, 15)
				check(id, bad == nil, string.format("flight zone side (%s): %s", case[2], tostring(bad)))
				check(id, closest >= 5, string.format("flight zone side (%s): came within %.1f studs of it", case[2], closest))
				check(id, stop >= 5 and stop <= 40, string.format("flight zone side (%s): stopped %.1f studs inside it, want about 20", case[2], stop))
				table.insert(edgeNotes, string.format("%s closest %.1f, stopped %.1f in", case[2], closest, stop))
			end
			-- along the -z side, 60 studs inside it: flies on at full speed
			local fl = spec.flight :: any
			local _, _, along, bad = edgeRun(id, math.pi / 2, 900, -840, 4)
			check(id, bad == nil and along >= fl.maxSpeed / S * 0.9, string.format("flight zone side: along it at %.0f studs/s (%s)", along, tostring(bad)))
			table.insert(edgeNotes, string.format("along it %.0f studs/s", along))
			table.insert(behaviourNotes, id .. ": flight zone sides: " .. table.concat(edgeNotes, "; "))
		end
	end

	res.us = run.rig.stepTime / math.max(run.rig.steps, 1) * 1e6
	res.ok = #failures == before
	table.insert(results, res)
	print(string.format("[%s] %s", if res.ok then "ok" else "FAIL", id))
	for i = before + 1, #failures do
		print("    " .. failures[i])
	end
end

print("")
print(
	string.format(
		"%-11s %-17s %6s %6s %5s %7s %6s %6s %6s %6s %6s %6s %6s %6s %5s",
		"vehicle",
		"top st/s (km/h)",
		"vmax",
		"err%",
		"test",
		"time s",
		"env s",
		"brk m",
		"env m",
		"lat60g",
		"env g",
		"fastg",
		"env g",
		"R",
		"us"
	)
)
for _, r in results do
	print(
		string.format(
			"%-11s %6.1f (%5.1f)    %6d %+5.1f%% %5s %7.2f %6.2f %6.1f %6.1f %5.2f%s %6.2f %6.2f %6.2f %6.0f %5.0f",
			r.id,
			r.top,
			r.top * KMH,
			VehicleSpecs.get(r.id).vmax,
			(r.top / VehicleSpecs.get(r.id).vmax - 1) * 100,
			r.label,
			r.t0,
			r.t0Env,
			r.brake,
			r.brakeEnv,
			r.lat60,
			if r.lat60Limited then "*" else " ",
			r.lat60Env,
			r.latFast,
			r.latFastEnv,
			r.fastR,
			r.us
		)
	)
end
print("(* = speed-limited on the 60-stud pad; settle bounce 30/60/144 fps in the log)")
-- the ladder on the tier-0 Dirt Track: the Rental Kart laps faster than either bike
local kartLap = dirtLaps.RentalKart
if kartLap and kartLap > 0 then
	for bikeId, t in dirtLaps do
		if bikeId ~= "RentalKart" then
			check(bikeId, kartLap < t, string.format("tier-0 lap: the Rental Kart %.2f s should beat this bike's %.2f s", kartLap, t))
		end
	end
end
-- every car allowed on the Dirt Track and the Kart Circuit (Vehicles.allowedOn: the Aero-Formula
-- and the Formula 3 and up are kept off the Kart Circuit, whose hairpins they can't turn tightly
-- enough for; the Cigar Classic laps it since the 2026-12-01 play-test and the Apex Hypercar since
-- its four-wheel steering, 2026-12-03) laps it at 0.95 of
-- the grip without losing the track, its centre never past the track edge
if mode ~= "quick" then
	for _, tc in { { tier = 0, cast = DIRT }, { tier = 1, cast = Shim.flatGround() } } do
		local rows: { string } = {}
		for _, v in Vehicles.List do
			if (next(only) == nil or only[v.id]) and Vehicles.allowedOn(v, tc.tier) and not v.heli then
				local t, off, _, _, bad = trackLap(v.id, tc.tier, tc.cast, 0.95)
				check(v.id, bad == nil and t > 0, string.format("tier-%d lap (allowed there): %s", tc.tier, tostring(bad)))
				check(v.id, off <= Tracks.byTier(tc.tier).width / 2, string.format("tier-%d lap runs %.1f off the centreline, past the track edge", tc.tier, off))
				table.insert(rows, string.format("%s %.2f (off %.1f)", v.id, t, off))
			end
		end
		print(string.format("tier-%d laps by every allowed car: %s", tc.tier, table.concat(rows, ", ")))
	end
end
-- the Grand Prix Motorbike (owner, 2026-12-01: "add it before GP-1") laps every plot track it is
-- allowed on with the rider's lock (6-DOF, 0.95 of the grip): it never loses the track, its centre
-- stays on the asphalt and the tyres never mark. Where its ladder rung is, it laps between the
-- Formula 2 and the GP-1 driven the same way, and Config/LapTimes puts it between them on every
-- one of those tracks and the Grand Prix circuit. (This simple driver laps the winged cars about
-- 9 % over the table on these tracks and the motorbike the same, so the 6-DOF lap is checked
-- against its neighbours, not against the table.)
if mode ~= "quick" then
	for _, v in Vehicles.List do
		local spec = VehicleSpecs.get(v.id)
		if (next(only) == nil or only[v.id]) and spec.kind == "Bike" and not isPedal(spec) then
			local rows: { string } = {}
			for tier = 0, #Tracks.Tiers - 1 do
				if Vehicles.allowedOn(v, tier) then
					local t, off, skid, _, bad = trackLap(v.id, tier, Shim.flatGround(), 0.95)
					local ref = LapTimes.Plot[tier][v.id]
					check(v.id, bad == nil and t > 0, string.format("tier-%d lap (allowed there): %s", tier, tostring(bad)))
					check(v.id, off <= Tracks.byTier(tier).width / 2, string.format("tier-%d lap runs %.1f off the centreline, past the track edge", tier, off))
					check(v.id, skid <= SKID_MARK, string.format("tier-%d lap: skid %.2f (a planted rider never marks the track)", tier, skid))
					local f2, gp1 = LapTimes.Plot[tier].F2, LapTimes.Plot[tier].F1
					check(v.id, ref < f2 and ref > gp1, string.format("tier-%d: Config/LapTimes %.2f s should sit between the Formula 2 %.2f and the GP-1 %.2f", tier, ref, f2, gp1))
					local t2 = trackLap("F2", tier, Shim.flatGround(), 0.95)
					local t1 = trackLap("F1", tier, Shim.flatGround(), 0.95)
					check(v.id, t < t2 and t > t1, string.format("tier-%d lap %.2f s should sit between the Formula 2's %.2f and the GP-1's %.2f (6-DOF)", tier, t, t2, t1))
					table.insert(rows, string.format("tier %d %.2f (Formula 2 %.2f, GP-1 %.2f; table %.2f, off %.1f, skid %.2f)", tier, t, t2, t1, ref, off, skid))
				end
			end
			local g = LapTimes.GP
			check(v.id, g[v.id] < g.F2 and g[v.id] > g.F1, string.format("Grand Prix circuit: Config/LapTimes %.2f s should sit between the Formula 2 %.2f and the GP-1 %.2f", g[v.id], g.F2, g.F1))
			print(string.format("%s laps (6-DOF): %s; Grand Prix table %.2f (Formula 2 %.2f, GP-1 %.2f)", v.id, table.concat(rows, ", "), g[v.id], g.F2, g.F1))
		end
	end
end
-- the lap table the economy pays by (Config/LapTimes, tools/gen_laptimes.luau) stays near these
-- 6-DOF laps (3-4 % slower today, at 0.95 of the grip): a physics or track change that moves them
-- further needs the table regenerated
for id, t in dirtLaps do
	local ref = LapTimes.Plot[0][id]
	if ref and t > 0 then
		check(id, t >= ref * 0.97 and t <= ref * 1.08, string.format("tier-0 lap %.2f s is %+.1f %% off Config/LapTimes (%.2f s): regenerate it", t, (t / ref - 1) * 100, ref))
	end
end
for _, n in behaviourNotes do
	print(n)
end
for _, n in rideNotes do
	print(n)
end
if #hitchNotes > 0 then
	print("hitch at 75 % vmax (four 1/15 s frames), |vy| studs/s / pitch-roll rad/s: " .. table.concat(hitchNotes, ", "))
end
-- the runs on foot beside it, reported but not checked (a sprint's speed comes from the shoes,
-- Progress.SPRINT_MULT and the FootPace cap, outside the vehicle model): a NOTE names every sprint
-- that out-laps a bike
if dirtLen > 0 then
	local rows: { string } = {}
	for _, sp in SPRINTS do
		table.insert(rows, string.format("%s sprint %.2f", sp.name, Progress.footLapTime(sp.speed, 0)))
	end
	for _, v in Vehicles.List do
		local t = dirtLaps[v.id]
		if t and t > 0 then
			table.insert(rows, string.format("%s %.2f", v.id, t))
		end
	end
	print(string.format("tier-0 ladder (%.0f studs, lap s): %s", dirtLen, table.concat(rows, ", ")))
	for _, v in Vehicles.List do
		local t = dirtLaps[v.id]
		if t and t > 0 and VehicleSpecs.get(v.id).kind == "Bike" then
			for _, sp in SPRINTS do
				local ft = Progress.footLapTime(sp.speed, 0)
				if ft < t then
					print(string.format("NOTE (not checked): a %s sprint (%.2f s) out-laps %s (%.2f s) on the tier-0 track", sp.name, ft, v.id, t))
				end
			end
		end
	end
end
if totalSteps > 0 then
	print(string.format("Sim:step cost under the luau CLI + shim: mean %.1f us, worst %.1f us over %d steps", totalStep / totalSteps * 1e6, worstStep * 1e6, totalSteps))
end

if #failures > 0 then
	print("")
	print(string.format("%d check(s) FAILED:", #failures))
	for _, f in failures do
		print("  " .. f)
	end
	error("physics acceptance tests failed")
end
print("all physics acceptance tests passed")
