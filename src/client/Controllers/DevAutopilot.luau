--!strict
-- Studio-only test driver. When the local player has the attribute DevAutopilot = true (set from
-- the Studio MCP or the command bar), DriveController hands each frame's input to this module,
-- which replaces the pedals and steering with a pure-pursuit driver that follows the Grand Prix
-- circuit centreline at DevAutopilotPace (default 0.85) of the vehicle's ideal SpeedProfile speed.
-- It drives the real VehiclePhysics in the engine, so automated tests can run whole laps.
-- Results go on player attributes the test reads back from the client:
--   DevAutopilotLap   seconds of the last full lap (line to line)
--   DevAutopilotLaps  laps completed since it was switched on
--   DevAutopilotOff   worst distance from the centreline (studs) on the last lap
-- Off the circuit it does nothing, unless the player also has DevAutopilotRoad = a road id from
-- Config/IslandRoads: then it follows that free-roam road's centreline (DevAutopilotDir +1 or -1
-- along it), flat out where the road is straight and at sqrt(DevAutopilotGrip * radius) into
-- bends, and stops with DevAutopilotRoadEnd = true at the road's end. Never active outside Studio.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CircuitPath = require(Shared.Track.CircuitPath)
local TrackPath = require(Shared.Track.TrackPath)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local VehiclePhysics = require(Shared.Vehicle.VehiclePhysics)
local RoadPath = require(Shared.Island.RoadPath)

local DevAutopilot = {}

local IN_STUDIO = RunService:IsStudio()
local player = Players.LocalPlayer

local STEER_GAIN = 2.2 -- steer input per radian of heading error to the pursuit point
local LOOK_MIN, LOOK_MAX, LOOK_TIME = 14, 70, 0.55 -- pursuit distance: speed * LOOK_TIME, clamped
local BRAKE_LOOK = 0.35 -- seconds of speed-profile anticipation for braking
local STEER_RATE = 4 -- steer input change per second (a quick pad thumb, not an instant flick)
local SLIP_LIFT = 0.12 -- rad of body slip at which it lifts off the throttle to catch a slide

local hint: number? = nil
local lastPos: Vector3? = nil
local lastClock = 0
local steerOut = 0
local laneMode = false
local lastDist: number? = nil
local lapStart: number? = nil
local laps = 0
local worstOff = 0
local wasOn = false
local roadHint: number? = nil -- sample index on the followed free-roam road
local roadId: string? = nil

function DevAutopilot.active(): boolean
	local on = IN_STUDIO and player:GetAttribute("DevAutopilot") == true
	if on ~= wasOn then
		wasOn = on
		hint, lastDist, lapStart, laps, worstOff = nil, nil, nil, 0, 0
		lastPos, steerOut, laneMode = nil, 0, false
		roadHint, roadId = nil, nil
	end
	return on
end

-- Overwrites throttle / brake / steer in `input` for this frame.
function DevAutopilot.drive(input: VehiclePhysics.Input, cf: CFrame, speed: number, vehicleId: string, velocity: Vector3)
	local pos = cf.Position
	local now = os.clock()
	local dt = math.clamp(now - lastClock, 1 / 240, 0.1)
	lastClock = now
	-- a respawn or reset moves the car: the old frame hint would aim the pursuit behind it
	if lastPos and (pos - lastPos).Magnitude > 30 then
		hint, lastDist, lapStart, laneMode, steerOut = nil, nil, nil, false, 0
	end
	lastPos = pos
	-- body slip angle (positive: the car is sliding to its right)
	local vLocal = cf:VectorToObjectSpace(velocity)
	local slip = if speed > 5 then math.atan2(vLocal.X, -vLocal.Z) else 0
	local roadAttr = player:GetAttribute("DevAutopilotRoad")
	local road = if type(roadAttr) == "string" then RoadPath.get(roadAttr) else nil
	if road then
		DevAutopilot.followRoad(input, road, cf, speed, slip, dt)
		return
	end
	if not CircuitPath.contains(pos, 8) then
		return
	end

	local steer, want
	local lane = CircuitPath.pitLane()
	if CircuitPath.onPitLane(pos) then
		laneMode = true
	end
	if laneMode then
		-- pit lane: follow its centreline right to its end (it merges inside the track edge, so the
		-- circuit pursuit only takes over there) at a steady 70 km/h, under the limiter
		local best, bi = math.huge, 1
		for j, f in lane do
			local d = (f.position - pos).Magnitude
			if d < best then
				best, bi = d, j
			end
		end
		if bi >= #lane - 1 or best > 12 then
			laneMode = false
			hint = nil -- rejoin the circuit with a fresh nearest-frame search
		else
			local ahead = lane[math.min(#lane, bi + math.max(3, math.floor(math.abs(speed) * LOOK_TIME / 4)))]
			local rel = cf:PointToObjectSpace(ahead.position)
			steer = math.atan2(rel.X, -rel.Z) * STEER_GAIN
			want = 70 / 1.6
		end
	end
	if not laneMode then
		local path = CircuitPath.get()
		local i, off = TrackPath.nearest(path, pos, hint)
		hint = i
		local dist = (i - 1) * path.spacing
		local okP, profile = pcall(SpeedProfile.build, path, vehicleId, 1)
		if not okP then
			return
		end
		local pace = player:GetAttribute("DevAutopilotPace")
		local k = if type(pace) == "number" then math.clamp(pace, 0.3, 1.05) else 0.85

		-- lap bookkeeping: distance wraps from ~length back to ~0 at the line
		worstOff = math.max(worstOff, off)
		if lastDist and lastDist > path.length * 0.8 and dist < path.length * 0.2 then
			if lapStart then
				laps += 1
				player:SetAttribute("DevAutopilotLap", now - lapStart)
				player:SetAttribute("DevAutopilotLaps", laps)
				player:SetAttribute("DevAutopilotOff", worstOff)
			end
			lapStart = now
			worstOff = 0
		end
		lastDist = dist

		-- steering: head for a point on the centreline ahead
		local look = math.clamp(math.abs(speed) * LOOK_TIME, LOOK_MIN, LOOK_MAX)
		local target = TrackPath.sample(path, dist + look).Position
		local rel = cf:PointToObjectSpace(target)
		steer = math.atan2(rel.X, -rel.Z) * STEER_GAIN
		-- pedals: chase the (anticipated) profile speed
		want = k * math.min(SpeedProfile.speedAt(profile, dist), SpeedProfile.speedAt(profile, dist + math.abs(speed) * BRAKE_LOOK))
	end

	-- a slide: steer into it and lift, the way a driver catches the rear
	local sliding = math.abs(slip) > SLIP_LIFT and speed > 8
	if sliding then
		steer += slip * STEER_GAIN
	end
	steer = math.clamp(steer, -1, 1)
	local step = STEER_RATE * dt
	steerOut += math.clamp(steer - steerOut, -step, step)
	input.steer = steerOut

	local err = want - speed
	input.throttle = if sliding then 0 else math.clamp(err / 4, 0, 1)
	input.brake = math.clamp(-err / 6, 0, 1)
	input.handbrake = false
end

-- Free-roam road follower (DevAutopilotRoad): pure pursuit along the road centreline.
function DevAutopilot.followRoad(input: VehiclePhysics.Input, road: RoadPath.Path, cf: CFrame, speed: number, slip: number, dt: number)
	local pos = cf.Position
	local dirAttr = player:GetAttribute("DevAutopilotDir")
	local dir = if dirAttr == -1 then -1 else 1
	if roadId ~= road.id or (lastPos and (pos - lastPos).Magnitude > 30) then
		roadId, roadHint = road.id, nil
	end
	-- nearest sample: a full search the first time, then a window round the last one
	local n = road.n
	local i0, i1 = 1, n
	if roadHint then
		i0, i1 = math.max(1, roadHint - 12), math.min(n, roadHint + 12)
	end
	local best, bi = math.huge, i0
	for k = i0, i1 do
		local dx, dz = road.xs[k] - pos.X, road.zs[k] - pos.Z
		local d = dx * dx + dz * dz
		if d < best then
			best, bi = d, k
		end
	end
	if roadHint and best > 40 * 40 then
		-- left the window (a long reset or a run off the road): search the whole road again
		roadHint = nil
		return
	end
	roadHint = bi
	local s = road.ss[bi]
	if (dir > 0 and s > road.length - 40) or (dir < 0 and s < 40) then
		player:SetAttribute("DevAutopilotRoadEnd", true)
		input.throttle, input.brake, input.steer, input.handbrake = 0, 1, 0, false
		return
	end
	player:SetAttribute("DevAutopilotRoadS", math.floor(s))
	local look = math.clamp(math.abs(speed) * LOOK_TIME, LOOK_MIN, LOOK_MAX)
	local sx = math.clamp(s + dir * look, 0, road.length)
	local tx, _, tz = RoadPath.eval(road, sx)
	local rel = cf:PointToObjectSpace(Vector3.new(tx, pos.Y, tz))
	local steer = math.atan2(rel.X, -rel.Z) * STEER_GAIN
	-- pace: the tightest bend in the next 1.5 s (plus braking room) sets the speed
	local gripAttr = player:GetAttribute("DevAutopilotGrip")
	local grip = if type(gripAttr) == "number" then gripAttr else 150
	local want = math.huge
	local reach = math.abs(speed) * 1.5 + 60
	local d = 0
	while d <= reach do
		local _, _, _, _, curv = RoadPath.planAt(road, math.clamp(s + dir * d, 0, road.length))
		local k = math.abs(curv)
		if k > 1e-4 then
			-- the speed allowed there, raised by what braking (about grip/2) can shed before it
			local vBend = math.sqrt(grip / k)
			want = math.min(want, math.sqrt(vBend * vBend + grip * d))
		end
		d += 8
	end
	local sliding = math.abs(slip) > SLIP_LIFT and speed > 8
	if sliding then
		steer += slip * STEER_GAIN
	end
	steer = math.clamp(steer, -1, 1)
	local step = STEER_RATE * 1.5 * dt
	steerOut += math.clamp(steer - steerOut, -step, step)
	input.steer = steerOut
	local err = want - speed
	input.throttle = if sliding then 0 else math.clamp(err / 4, 0, 1)
	input.brake = math.clamp(-err / 6, 0, 1)
	input.handbrake = false
end

return DevAutopilot
