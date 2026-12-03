--!strict
-- Ideal speed profile of one vehicle around a closed track path: the fastest speed at every
-- frame given the corner limit (lateral grip at that speed, downforce included), how hard the car
-- can accelerate out of corners and how late it can brake into them. Used by the server for AI
-- rival lap times and race positions, and by clients to animate ghost cars between updates.
--
-- Method: corner speeds from frame curvature (the tyres' limit, the steering's reach and the
-- speed the vehicle can hold against the bend's tyre drag), then a forward pass (acceleration,
-- friction circle, tyre drag in bends) twice round from the slowest corner and a backward pass
-- (braking), so the closed loop is consistent, then integrate time. The track's surface counts:
-- a dirt track (Ground) adds rolling resistance, as the vehicle physics does. All numbers in studs
-- and seconds. Pure Luau (Vector3 only).
local VehicleSpecs = require("../Vehicle/VehicleSpecs")
local Vehicles = require("../Config/Vehicles")
local TrackPath = require("./TrackPath")

export type Profile = {
	speeds: { number }, -- studs/s at each frame (frame 1 = the start/finish line)
	times: { number }, -- seconds from the line to each frame (times[1] = 0)
	lapTime: number, -- seconds for one flying lap
	length: number, -- studs per lap
}

local SpeedProfile = {}

SpeedProfile.MIN_SPEED = 4 -- studs/s floor (no frame is ever slower than this)

local CURVE_SPAN = 2 -- frames either side used to measure curvature (smooths arc joins)
local STRAIGHT_CURVATURE = 1e-5 -- per stud; below this a frame counts as straight
local MIN_LONG_FACTOR = 0.1 -- friction circle never removes all acceleration/braking
local ENVELOPE_STEP = 2 -- studs/s between envelope samples
local CORNER_ITERATIONS = 8

type Envelope = {
	top: number,
	accel: { number },
	decel: { number },
	lateral: { number },
	bend: VehicleSpecs.Bend,
}

-- rolling drag multiplier of each track surface (TrackLayers builds dirt from Ground with a Grip
-- attribute of 1.0, so only the drag differs from asphalt)
local SURFACE_DRAG: { [string]: number } = {
	Dirt = VehicleSpecs.SURFACE_DRAG.Ground,
}

local envelopes: { [string]: Envelope } = {}
local cache: { [TrackPath.Path]: { [string]: Profile } } = setmetatable({}, { __mode = "k" }) :: any

local function topSpeed(vehicleId: string): number
	local top = VehicleSpecs.topSpeed(vehicleId)
	if type(top) ~= "number" or top ~= top or top <= 0 then
		local v = Vehicles.ById[vehicleId]
		top = if v then v.vmax else 60
	end
	return top
end

-- Envelope sampled once per vehicle and surface drag so a profile build only does table lookups.
local function envelopeFor(vehicleId: string, drag: number): Envelope
	local key = string.format("%s|%.3f", vehicleId, drag)
	local hit = envelopes[key]
	if hit then
		return hit
	end
	local top = topSpeed(vehicleId)
	local count = math.ceil(top * 1.15 / ENVELOPE_STEP) + 2
	local accel: { number } = table.create(count, 0)
	local decel: { number } = table.create(count, 0)
	local lateral: { number } = table.create(count, 0)
	for k = 1, count do
		local a, d, l = VehicleSpecs.envelope(vehicleId, (k - 1) * ENVELOPE_STEP, drag)
		accel[k] = a
		decel[k] = math.max(1, d)
		lateral[k] = math.max(1, l)
	end
	local env: Envelope = { top = top, accel = accel, decel = decel, lateral = lateral, bend = VehicleSpecs.bend(vehicleId) }
	envelopes[key] = env
	return env
end

local function lookup(list: { number }, speed: number): number
	local f = math.max(0, speed) / ENVELOPE_STEP
	local i = math.floor(f)
	local n = #list
	if i >= n - 1 then
		return list[n]
	end
	local u = f - i
	return list[i + 1] + (list[i + 2] - list[i + 1]) * u
end

-- Unsigned curvature (1/studs) at every frame from the heading change across a few frames.
local function curvatures(path: TrackPath.Path): { number }
	local frames = path.frames
	local n = #frames
	local out = table.create(n, 0)
	local span = math.min(CURVE_SPAN, math.max(1, n // 4))
	local arc = 2 * span * path.spacing
	for i = 1, n do
		local a = frames[((i - 1 - span) % n) + 1].forward
		local b = frames[((i - 1 + span) % n) + 1].forward
		local ax, az = a.X, a.Z
		local bx, bz = b.X, b.Z
		local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
		if la > 1e-6 and lb > 1e-6 then
			local cross = (ax * bz - az * bx) / (la * lb)
			local dot = (ax * bx + az * bz) / (la * lb)
			local k = math.abs(math.atan2(cross, dot)) / arc
			out[i] = if k < STRAIGHT_CURVATURE then 0 else k
		end
	end
	return out
end

-- Fraction of the longitudinal envelope left after cornering (friction circle).
local function longFactor(env: Envelope, speed: number, k: number): number
	if k <= 0 then
		return 1
	end
	local used = speed * speed * k / lookup(env.lateral, speed)
	if used >= 1 then
		return MIN_LONG_FACTOR
	end
	return math.max(MIN_LONG_FACTOR, math.sqrt(1 - used * used))
end

-- Full-throttle acceleration at `speed` in a bend of curvature k: the envelope's acceleration
-- through the friction circle, less the tyre drag of holding the bend (negative when the vehicle
-- cannot hold that speed in that bend).
local function bendAccel(env: Envelope, speed: number, k: number): number
	local a = lookup(env.accel, speed)
	if k <= 0 then
		return a
	end
	if a > 0 then
		a *= longFactor(env, speed, k)
	end
	return a - VehicleSpecs.bendDrag(env.bend, speed * speed * k, lookup(env.lateral, speed))
end

local function cornerSpeed(env: Envelope, k: number): number
	if k <= 0 then
		return env.top
	end
	-- lateral grip grows with speed (downforce), so iterate down to the fixed point
	local v = env.top
	for _ = 1, CORNER_ITERATIONS do
		local nv = math.min(env.top, math.sqrt(lookup(env.lateral, v) / k))
		if math.abs(nv - v) < 0.05 then
			v = nv
			break
		end
		v = nv
	end
	-- the steering has to reach the bend at that speed (a bike's rider lock tightens with speed),
	-- and the vehicle has to be able to hold the speed against the bend's tyre drag
	local step = 0.25
	while v > SpeedProfile.MIN_SPEED and not VehicleSpecs.bendReach(env.bend, v, k) do
		v -= step
	end
	if bendAccel(env, v, k) < 0 then
		while v > SpeedProfile.MIN_SPEED and bendAccel(env, v - step, k) < 0 do
			v -= step
		end
		-- between v - step (holds) and v (does not): interpolate the zero crossing
		local a0, a1 = bendAccel(env, v - step, k), bendAccel(env, v, k)
		v -= step * (if a0 - a1 > 1e-6 then math.clamp(-a1 / (a0 - a1), 0, 1) else 1)
	end
	return math.max(SpeedProfile.MIN_SPEED, v)
end

-- Lap time (and the time at every frame) of a speed list.
local function timesOf(speeds: { number }, ds: number): ({ number }, number)
	local n = #speeds
	local times = table.create(n, 0)
	local t = 0
	for i = 1, n do
		times[i] = t
		local v = (speeds[i] + speeds[(i % n) + 1]) / 2
		t += ds / math.max(SpeedProfile.MIN_SPEED, v)
	end
	return times, t
end

-- The fastest the vehicle can drive under `cap` (studs/s at each frame): a forward pass
-- (acceleration, friction circle, tyre drag in bends) twice round from the slowest frame, so a
-- bend the vehicle leaves slower than the slowest frame's cap carries round to the start, and a
-- backward pass (braking), so the closed loop is consistent. Fills `out`.
local function drivable(env: Envelope, k: { number }, cap: { number }, ds: number, out: { number })
	local n = #cap
	local slowest, slowestV = 1, math.huge
	for i = 1, n do
		if cap[i] < slowestV then
			slowest, slowestV = i, cap[i]
		end
	end
	out[slowest] = cap[slowest]
	local prev = slowest
	local minSq = SpeedProfile.MIN_SPEED * SpeedProfile.MIN_SPEED
	for step = 1, 2 * n - 1 do
		local i = ((slowest - 1 + step) % n) + 1
		local vp = out[prev]
		local a = bendAccel(env, vp, k[prev])
		out[i] = math.min(cap[i], math.sqrt(math.max(minSq, vp * vp + 2 * a * ds)))
		prev = i
	end
	local nxt = slowest
	for step = 1, n - 1 do
		local i = ((slowest - 1 - step) % n) + 1
		local vn = out[nxt]
		local d = lookup(env.decel, vn) * longFactor(env, vn, k[nxt])
		out[i] = math.min(out[i], math.sqrt(vn * vn + 2 * d * ds))
		nxt = i
	end
end

-- A driver below the ideal (skill < 1: the ideal lap time over theirs). Their speed at each frame
-- is the ideal times 1 - (1 - c) * (SHAPE_FLAT + (1 - SHAPE_FLAT) * w), where w runs from 0 at the
-- ideal's fastest frame to 1 at its slowest: most of the time is lost in the corners and the
-- braking for them, a little everywhere, and the straights run close to the car's top speed (as a
-- real driver's laps do). Then made drivable (the car accelerates out of the slower corners and
-- brakes earlier for them), and c is found so the lap is exactly the ideal lap / skill. Until
-- 2026-12-03 every frame was scaled by skill, so an AI rival on 0.8 crawled down the straights at
-- 80% of its top speed.
local SHAPE_FLAT = 0.3
local SHAPE_ITERATIONS = 24 -- at most (a few usually do)
local SHAPE_TOLERANCE = 5e-4 -- of the wanted lap time (skills come in steps of 0.005)
local SHAPE_LOW = 0.5 -- the usual bracket's low end (every AI rival above about 0.7 lands in it)

local function shaped(env: Envelope, k: { number }, ideal: { number }, idealLap: number, skill: number, ds: number): { number }
	local n = #ideal
	local hi, lo = 0, math.huge
	for i = 1, n do
		hi = math.max(hi, ideal[i])
		lo = math.min(lo, ideal[i])
	end
	local span = math.max(1e-6, hi - lo)
	local weight = table.create(n, 0)
	for i = 1, n do
		weight[i] = SHAPE_FLAT + (1 - SHAPE_FLAT) * (hi - ideal[i]) / span
	end
	local cap = table.create(n, 0)
	local out = table.create(n, 0)
	local function lapAt(c: number): number
		for i = 1, n do
			cap[i] = math.max(SpeedProfile.MIN_SPEED, ideal[i] * (1 - (1 - c) * weight[i]))
		end
		drivable(env, k, cap, ds, out)
		local _, t = timesOf(out, ds)
		return t
	end
	local want = idealLap / skill
	-- lapAt falls as c rises (c = 1 is the ideal itself): Illinois false position, from a bracket
	-- [SHAPE_LOW, 1] (down to [0, 1] for a driver slower than that)
	local a, b = SHAPE_LOW, 1
	local fa, fb = lapAt(a) - want, idealLap - want
	if fa < 0 then
		a = 0
		fa = lapAt(a) - want
	end
	if fa < 0 then
		-- slower than even the floor of the shape: the old uniform scaling of the ideal
		for i = 1, n do
			out[i] = math.max(SpeedProfile.MIN_SPEED, ideal[i] * skill)
		end
		return out
	end
	local side = 0
	for _ = 1, SHAPE_ITERATIONS do
		local c = if fa ~= fb then (a * fb - b * fa) / (fb - fa) else (a + b) / 2
		local fc = lapAt(c) - want
		if math.abs(fc) < want * SHAPE_TOLERANCE then
			return out
		end
		if (fc > 0) == (fa > 0) then
			a, fa = c, fc
			if side == -1 then
				fb /= 2
			end
			side = -1
		else
			b, fb = c, fc
			if side == 1 then
				fa /= 2
			end
			side = 1
		end
	end
	lapAt(b)
	return out
end

local function profileOf(speeds: { number }, ds: number): Profile
	local times, t = timesOf(speeds, ds)
	return {
		speeds = speeds,
		times = times,
		lapTime = t,
		length = #speeds * ds,
	}
end

-- `ideal`: this path and vehicle's skill-1 profile (built first; a driver's profile starts from it)
local function compute(path: TrackPath.Path, vehicleId: string, skill: number, ideal: Profile?): Profile
	local env = envelopeFor(vehicleId, SURFACE_DRAG[path.track.surface] or 1)
	local n = #path.frames
	local ds = path.spacing
	local k = curvatures(path)
	if ideal then
		local speeds = table.create(n, 0)
		if skill > 1 then
			-- faster than the ideal (a test hook): every frame scaled
			for i = 1, n do
				speeds[i] = math.max(SpeedProfile.MIN_SPEED, ideal.speeds[i] * skill)
			end
		else
			speeds = shaped(env, k, ideal.speeds, ideal.lapTime, skill, ds)
		end
		return profileOf(speeds, ds)
	end
	local limit = table.create(n, 0)
	for i = 1, n do
		limit[i] = cornerSpeed(env, k[i])
	end
	local speeds = table.create(n, 0)
	drivable(env, k, limit, ds, speeds)
	return profileOf(speeds, ds)
end

-- Cached per path + vehicle + skill (skill defaults to 1 = the ideal profile).
function SpeedProfile.build(path: TrackPath.Path, vehicleId: string, skill: number?): Profile
	local s = math.clamp(skill or 1, 0.2, 1.5)
	local key = string.format("%s|%.4f", vehicleId, s)
	local perPath = cache[path]
	if not perPath then
		perPath = {}
		cache[path] = perPath
	end
	local hit = perPath[key]
	if hit then
		return hit
	end
	local ideal = if s ~= 1 then SpeedProfile.build(path, vehicleId, 1) else nil
	local profile = compute(path, vehicleId, s, ideal)
	perPath[key] = profile
	return profile
end

-- Speed (studs/s) at a distance along the lap (any distance; wraps).
function SpeedProfile.speedAt(profile: Profile, distance: number): number
	local speeds = profile.speeds
	local n = #speeds
	local ds = profile.length / n
	local f = (distance % profile.length) / ds
	local i = math.floor(f)
	local u = f - i
	local a = speeds[(i % n) + 1]
	local b = speeds[((i + 1) % n) + 1]
	return a + (b - a) * u
end

-- Seconds from the line to a distance. Distances past a lap (or negative, behind the line) add
-- whole lap times, so timeAt is continuous and increasing over any distance.
function SpeedProfile.timeAt(profile: Profile, distance: number): number
	local times = profile.times
	local n = #times
	local length = profile.length
	local laps = math.floor(distance / length)
	local f = (distance - laps * length) / (length / n)
	local i = math.floor(f)
	local u = f - i
	if i >= n then
		i, u = n - 1, 1
	end
	local t0 = times[i + 1]
	local t1 = if i + 1 < n then times[i + 2] else profile.lapTime
	return laps * profile.lapTime + t0 + (t1 - t0) * u
end

-- Studs since the line after t seconds of driving the profile from the line at speed. Keeps
-- counting past a lap (laps * length + progress); the inverse of timeAt.
function SpeedProfile.distanceAt(profile: Profile, t: number): number
	local times = profile.times
	local n = #times
	local lapTime = profile.lapTime
	local laps = math.floor(t / lapTime)
	local r = t - laps * lapTime
	local lo, hi = 1, n
	while lo < hi do
		local mid = (lo + hi + 1) // 2
		if times[mid] <= r then
			lo = mid
		else
			hi = mid - 1
		end
	end
	local t0 = times[lo]
	local t1 = if lo < n then times[lo + 1] else lapTime
	local u = if t1 > t0 then math.clamp((r - t0) / (t1 - t0), 0, 1) else 0
	return laps * profile.length + (lo - 1 + u) * (profile.length / n)
end

return SpeedProfile
