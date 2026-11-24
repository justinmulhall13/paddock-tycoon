--!strict
-- Running round the Dirt Track (tier 0): how fast a runner can take a bend, and how far off the
-- dirt a foot lap stays clean. Pure Luau (track frames are only read for their curvature), shared
-- by Services/Laps, which caps the run speed and judges foot laps, tools/gen_laptimes.luau, which
-- times the foot laps the economy pays for (Config/LapTimes.Foot), and tools/check_tracks.luau,
-- which checks that the bikes still out-lap every sprint.
--
-- A humanoid never slows for a bend by itself, so with a sprint and the inside line the Dirt
-- Track's hairpins were quicker on foot than on a bike. On the loose dirt a runner holds at most
-- LATERAL studs/s^2 round a bend (about 0.46 g at 0.28 m a stud, a firm jog round a tight turn on
-- loose ground):
-- v = sqrt(LATERAL * r), with r the radius of the runner's own line, which is the bend's
-- centreline radius less the runner's offset towards the inside. So the inside of a hairpin is
-- the slow way round on foot. The server starts slowing a runner before a bend at up to BRAKE and
-- lets the speed come back at ACCEL after it.
local Spline = require("../Util/Spline")

local FootPace = {}

FootPace.LATERAL = 16 -- studs/s^2 round a bend
FootPace.BRAKE = 40 -- studs/s^2 slowing for a bend
FootPace.ACCEL = 20 -- studs/s^2 back up to speed after one
FootPace.BEND = 1 / 95 -- curvature (per stud) from which a frame is part of a bend
FootPace.LAG = 0.25 -- seconds from the server seeing a runner to the runner moving at the new speed

-- Studs past the dirt edge, measured straight across the track. Past CLEAN the lap stops being
-- clean. Past INSIDE on the inside of a bend (on top of or behind the tyre markers, Build/TrackLayers)
-- or past VOID anywhere else, it is void.
FootPace.CLEAN = 1
FootPace.INSIDE = 0.8
FootPace.VOID = 3.5
-- The step-off buffer (owner, 2026-11-24: "if I step off while running even slightly it doesn't
-- count the lap"): past INSIDE or VOID the runner is off the track, but the lap only goes void
-- once one step off lasts longer than GRACE, or the steps off in a lap add up to more than
-- GRACE_LAP. Past INSIDE_HARD into a bend's infield, or VOID_HARD anywhere, it is void at once (a
-- real cut across the infield). A short stray step costs nothing; the cornering cap already makes
-- the inside of a bend the slow line, so a moment there gains no time.
FootPace.GRACE = 1.0 -- s
FootPace.GRACE_LAP = 3.0 -- s
FootPace.INSIDE_HARD = 3
FootPace.VOID_HARD = 8

-- A runner `over` studs past the dirt edge (on the inside of a bend or not): off the track
-- (forgiven for a moment), and past the hard limit (void at once).
function FootPace.offTrack(over: number, inside: boolean): (boolean, boolean)
	if inside then
		return over > FootPace.INSIDE, over > FootPace.INSIDE_HARD
	end
	return over > FootPace.VOID, over > FootPace.VOID_HARD
end

-- One tick of the buffer: this step off's length and the lap's total after `dt` more seconds off
-- (or back on: the step ends, the total stays), and whether the lap is now void.
function FootPace.buffer(offFor: number, offTotal: number, off: boolean, hard: boolean, dt: number): (number, number, boolean)
	if hard then
		return offFor, offTotal, true
	end
	if not off then
		return 0, offTotal, false
	end
	offFor += dt
	offTotal += dt
	-- (a hair of slack, so GRACE seconds of ticks are still inside it)
	return offFor, offTotal, offFor > FootPace.GRACE + 1e-6 or offTotal > FootPace.GRACE_LAP + 1e-6
end

-- Radius of a line `lat` studs right of the centreline at a frame with this curvature, or
-- math.huge off the bends. +curvature turns right, so +lat is the inside of a right-hander.
function FootPace.radius(curvature: number, lat: number): number
	if math.abs(curvature) <= FootPace.BEND then
		return math.huge
	end
	return math.max(1, 1 / math.abs(curvature) - lat * math.sign(curvature))
end

-- Fastest run speed (studs/s) a runner can hold on that line, math.huge off the bends.
function FootPace.cap(curvature: number, lat: number): number
	local r = FootPace.radius(curvature, lat)
	return if r == math.huge then math.huge else math.sqrt(FootPace.LATERAL * r)
end

-- Run speed allowed now for a runner at frame `idx`, going `dir` (+1 with the lap, -1 against it)
-- at `speed` studs/s on a line `lat` right of the centreline: the cap there, and every bend within
-- braking reach ahead, braked for at BRAKE from LAG seconds of travel on. math.huge when nothing
-- ahead needs slowing for.
function FootPace.ahead(frames: { Spline.Frame }, idx: number, dir: number, lat: number, speed: number, spacing: number): number
	local n = #frames
	local best = FootPace.cap(frames[idx].curvature, lat)
	local lag = speed * FootPace.LAG
	local reach = speed * speed / (2 * FootPace.BRAKE) + lag
	local k = 1
	while k * spacing <= reach + spacing and k < n do
		local c = FootPace.cap(frames[((idx - 1 + dir * k) % n) + 1].curvature, lat)
		if c < best then
			local d = math.max(0, k * spacing - lag)
			best = math.min(best, math.sqrt(c * c + 2 * FootPace.BRAKE * d))
		end
		k += 1
	end
	return best
end

-- Seconds for one flying lap at run speed `top` on a line `lat` studs right of the centreline
-- (0 = the centreline, the line Config/LapTimes.Foot times): the cap at every frame, slowing at
-- BRAKE and speeding up at ACCEL between them.
function FootPace.lapTime(frames: { Spline.Frame }, spacing: number, top: number, lat: number?): number
	local n = #frames
	local off = lat or 0
	local v = table.create(n, 0)
	for i = 1, n do
		v[i] = math.min(top, FootPace.cap(frames[i].curvature, off))
	end
	for _ = 1, 2 do
		for i = 1, n do
			local j = i % n + 1
			v[j] = math.min(v[j], math.sqrt(v[i] * v[i] + 2 * FootPace.ACCEL * spacing))
		end
		for i = n, 1, -1 do
			local j = i % n + 1
			v[i] = math.min(v[i], math.sqrt(v[j] * v[j] + 2 * FootPace.BRAKE * spacing))
		end
	end
	local t = 0
	for i = 1, n do
		t += spacing * 2 / math.max(1e-3, v[i] + v[i % n + 1])
	end
	return t
end

return FootPace
