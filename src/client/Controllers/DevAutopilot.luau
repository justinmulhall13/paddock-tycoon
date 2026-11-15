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
-- Off the circuit it does nothing. Never active outside Studio.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local CircuitPath = require(Shared.Track.CircuitPath)
local TrackPath = require(Shared.Track.TrackPath)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local VehiclePhysics = require(Shared.Vehicle.VehiclePhysics)

local DevAutopilot = {}

local IN_STUDIO = RunService:IsStudio()
local player = Players.LocalPlayer

local STEER_GAIN = 2.2 -- steer input per radian of heading error to the pursuit point
local LOOK_MIN, LOOK_MAX, LOOK_TIME = 14, 70, 0.55 -- pursuit distance: speed * LOOK_TIME, clamped
local BRAKE_LOOK = 0.35 -- seconds of speed-profile anticipation for braking

local hint: number? = nil
local lastDist: number? = nil
local lapStart: number? = nil
local laps = 0
local worstOff = 0
local wasOn = false

function DevAutopilot.active(): boolean
	local on = IN_STUDIO and player:GetAttribute("DevAutopilot") == true
	if on ~= wasOn then
		wasOn = on
		hint, lastDist, lapStart, laps, worstOff = nil, nil, nil, 0, 0
	end
	return on
end

-- Overwrites throttle / brake / steer in `input` for this frame.
function DevAutopilot.drive(input: VehiclePhysics.Input, cf: CFrame, speed: number, vehicleId: string)
	local pos = cf.Position
	if not CircuitPath.contains(pos, 8) then
		return
	end
	if CircuitPath.onPitLane(pos) then
		-- pit lane: follow its centreline to the exit at a steady 70 km/h (under the limiter)
		local lane = CircuitPath.pitLane()
		local best, bi = math.huge, 1
		for j, f in lane do
			local d = (f.position - pos).Magnitude
			if d < best then
				best, bi = d, j
			end
		end
		local ahead = lane[math.min(#lane, bi + math.max(3, math.floor(math.abs(speed) * LOOK_TIME / 4)))]
		local rel = cf:PointToObjectSpace(ahead.position)
		input.steer = math.clamp(math.atan2(rel.X, -rel.Z) * STEER_GAIN, -1, 1)
		local err = 70 / 1.6 - speed
		input.throttle = math.clamp(err / 4, 0, 1)
		input.brake = math.clamp(-err / 6, 0, 1)
		input.handbrake = false
		return
	end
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
	local now = os.clock()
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
	local heading = math.atan2(rel.X, -rel.Z)
	input.steer = math.clamp(heading * STEER_GAIN, -1, 1)

	-- pedals: chase the (anticipated) profile speed
	local want = k * math.min(SpeedProfile.speedAt(profile, dist), SpeedProfile.speedAt(profile, dist + math.abs(speed) * BRAKE_LOOK))
	local err = want - speed
	input.throttle = math.clamp(err / 4, 0, 1)
	input.brake = math.clamp(-err / 6, 0, 1)
	input.handbrake = false
end

return DevAutopilot
