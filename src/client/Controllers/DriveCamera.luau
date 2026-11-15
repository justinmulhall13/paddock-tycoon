--!strict
-- Driving camera: chase, far chase, cockpit and bumper views.
--
-- Chase views follow a critically damped spring (yaw, position and look target are smoothed
-- separately, so suspension bumps don't shake the view), widen the FOV with speed, lean the look
-- target into corners and pull in when a wall or building gets between the car and the lens.
-- Cockpit and bumper views ride the car with lightly smoothed pitch/roll. The default camera is
-- restored on stop().
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local DriveInput = require(script.Parent.DriveInput)

local DriveCamera = {}

export type Mode = "Chase" | "Far" | "Cockpit" | "Bumper"
local MODES: { Mode } = { "Chase", "Far", "Cockpit", "Bumper" }

local BIND = "PaddockDriveCamera"

local mode: Mode = "Chase"
local running = false

local chassis: BasePart? = nil
local seat: BasePart? = nil
local character: Model? = nil
local head: BasePart? = nil
local vmax = 100
local carLength = 10
local carHeight = 2
local isBike = false

-- spring state
local yaw = 0
local yawVel = 0
local followPos = Vector3.zero
local followVel = Vector3.zero
local lookPos = Vector3.zero
local lookVel = Vector3.zero
local lookAheadVel = Vector3.zero
local lookAhead = Vector3.zero
local upVec = Vector3.yAxis
local upVel = Vector3.zero
local cornerOffset = 0
local pull = 1 -- fraction of the desired boom length currently free of obstacles
local fov = 70
local lastVy = 0
local impact = 0
local clock = 0
local hiddenParts: { BasePart | Decal } = {}
local charHidden = false

local castParams = RaycastParams.new()
castParams.FilterType = Enum.RaycastFilterType.Exclude
castParams.RespectCanCollide = true
castParams.CollisionGroup = "Character" -- ignores cars, invisible car barriers and ghosts
castParams.IgnoreWater = true

local function smoothDamp(cur: number, target: number, vel: number, smoothTime: number, dt: number): (number, number)
	local omega = 2 / math.max(smoothTime, 1e-4)
	local x = omega * dt
	local e = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
	local change = cur - target
	local temp = (vel + omega * change) * dt
	return target + (change + temp) * e, (vel - omega * temp) * e
end

local function smoothDampV(cur: Vector3, target: Vector3, vel: Vector3, smoothTime: number, dt: number): (Vector3, Vector3)
	local omega = 2 / math.max(smoothTime, 1e-4)
	local x = omega * dt
	local e = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
	local change = cur - target
	local temp = (vel + change * omega) * dt
	return target + (change + temp) * e, (vel - temp * omega) * e
end

local function wrapAngle(a: number): number
	return (a + math.pi) % (2 * math.pi) - math.pi
end

local function headingOf(v: Vector3): number
	return math.atan2(-v.X, -v.Z)
end

local function setCharacterHidden(hidden: boolean)
	if hidden == charHidden then
		return
	end
	charHidden = hidden
	if hidden then
		table.clear(hiddenParts)
		local char = character
		if char then
			for _, d in char:GetDescendants() do
				if d:IsA("BasePart") or d:IsA("Decal") then
					table.insert(hiddenParts, d)
				end
			end
		end
	else
		for _, p in hiddenParts do
			p.LocalTransparencyModifier = 0
		end
		table.clear(hiddenParts)
	end
end

local function chaseRig(): (number, number, number)
	-- boom length, height, yaw smoothing time
	local far = mode == "Far"
	-- bikes: a closer boom than the cars' (about 7.7 studs back instead of 9.6) so the rider fills
	-- the frame and the speed reads. It sits about a stud over the rider's head and looks down
	-- ~18 degrees at the bike: any lower and the rider's head covers the road ahead.
	local dist = if isBike then carLength * 0.55 + 4.8 else carLength * 0.7 + 7.5
	local height = carHeight + (if isBike then 4.0 else 1.6) + carLength * 0.06
	if far then
		dist *= 1.75
		height *= 1.7
	end
	return dist, height, if far then 0.24 else 0.16
end

local function update(dt: number)
	local part = chassis
	local cam = workspace.CurrentCamera
	if not part or not cam or not part.Parent then
		return
	end
	dt = math.min(dt, 1 / 15)
	clock += dt
	if cam.CameraType ~= Enum.CameraType.Scriptable then
		cam.CameraType = Enum.CameraType.Scriptable
	end

	local cf = part.CFrame
	local pos = cf.Position
	local vel = part.AssemblyLinearVelocity
	local speed = vel.Magnitude
	local frac = math.clamp(speed / math.max(vmax, 1), 0, 1.25)
	local look = cf.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		flat = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	end
	flat = flat.Unit
	local yawRate = part.AssemblyAngularVelocity.Y

	-- landing / impact kick from a sudden vertical velocity change
	local dvy = vel.Y - lastVy
	lastVy = vel.Y
	if dvy > 22 then
		impact = math.max(impact, math.min(dvy / 260, 0.45))
	end
	impact *= math.exp(-7 * dt)

	local lookYaw = DriveInput.look()
	local fovTarget: number

	if mode == "Chase" or mode == "Far" then
		setCharacterHidden(false)
		local dist, height, yawTime = chaseRig()
		-- heading: the car's nose, eased toward the direction of travel at speed so slides show
		local heading = headingOf(flat)
		local flatVel = Vector3.new(vel.X, 0, vel.Z)
		if flatVel.Magnitude > 12 and flatVel:Dot(flat) > 0 then
			local velHeading = headingOf(flatVel.Unit)
			heading += wrapAngle(velHeading - heading) * 0.35
		end
		local target = heading - lookYaw -- look() > 0 = look right; heading grows to the left
		local delta = wrapAngle(target - yaw)
		yaw, yawVel = smoothDamp(yaw, yaw + delta, yawVel, yawTime, dt)
		yaw = wrapAngle(yaw)
		local dir = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
		local right = Vector3.new(-dir.Z, 0, dir.X)

		-- follow point: horizontal tracks tightly, vertical is softer (kills suspension jitter)
		local fx, fvx = smoothDamp(followPos.X, pos.X, followVel.X, 0.02, dt)
		local fz, fvz = smoothDamp(followPos.Z, pos.Z, followVel.Z, 0.02, dt)
		local fy, fvy = smoothDamp(followPos.Y, pos.Y, followVel.Y, 0.09, dt)
		followPos = Vector3.new(fx, fy, fz)
		followVel = Vector3.new(fvx, fvy, fvz)

		local boom = dist * (1 + 0.18 * math.min(frac, 1))
		-- cars dip the lens at speed; a bike keeps it over the rider's head
		local lift = height * (1 - (if isBike then 0 else 0.12) * math.min(frac, 1))
		local focus = followPos + Vector3.new(0, lift * 0.45, 0)
		local desired = focus - dir * boom + Vector3.new(0, lift * 0.55, 0)

		-- collision-aware pull-in: snap in fast, ease back out
		local offset = desired - focus
		local hit = workspace:Raycast(focus, offset, castParams)
		local free = 1
		if hit then
			free = math.clamp((hit.Distance - 0.8) / math.max(offset.Magnitude, 0.1), 0.15, 1)
		end
		if free < pull then
			pull += (free - pull) * (1 - math.exp(-25 * dt))
		else
			pull += (free - pull) * (1 - math.exp(-2.5 * dt))
		end
		local camPos = focus + offset * pull

		-- look target: ahead of the car, leaning into the corner (yawRate > 0 = turning left)
		local cornerTarget = math.clamp(-yawRate * carLength * 0.22 * math.min(frac * 2, 1), -carLength * 0.45, carLength * 0.45)
		cornerOffset += (cornerTarget - cornerOffset) * (1 - math.exp(-3 * dt))
		-- bikes aim a little ahead of the front wheel at hip height (the ~18 degree look-down)
		local ahead = carLength * (if isBike then 0.8 else 0.55)
		local aim = followPos + dir * ahead + right * cornerOffset + Vector3.new(0, height * (if isBike then 0.24 else 0.42), 0)
		lookPos, lookVel = smoothDampV(lookPos, aim, lookVel, 0.035, dt)

		-- speed shake (very light) + impacts
		local amp = 0.012 * frac * frac * (carLength / 10) + impact
		local shake = Vector3.new(math.noise(clock * 22, 0.3), math.noise(1.7, clock * 22), 0) * amp
		cam.CFrame = CFrame.lookAt(camPos + shake, lookPos + shake * 0.5)
		-- a Scriptable camera keeps its last Focus otherwise: the default TransparencyController
		-- (which still runs) would fade the driver whenever the car passes that old point, and
		-- LOD/detail would stay centred there
		cam.Focus = CFrame.new(lookPos)
		fovTarget = 70 + 20 * math.min(frac, 1) ^ 1.3 + impact * 10
	else
		-- cockpit / bumper: ride the car, with smoothed up vector so kerbs don't rattle the view
		setCharacterHidden(true)
		for _, p in hiddenParts do
			p.LocalTransparencyModifier = 1
		end
		local eye: Vector3
		if mode == "Cockpit" then
			local h = head
			if h and h.Parent then
				eye = h.Position + cf.UpVector * 0.25 + look * 0.15
			else
				local s = seat
				eye = (if s then s.Position else pos) + cf.UpVector * (if isBike then 3 else 1.9)
			end
		else
			eye = cf:PointToWorldSpace(Vector3.new(0, part.Size.Y * 0.5 + 0.55, -carLength * 0.47))
		end
		local wantLook = (CFrame.fromAxisAngle(cf.UpVector, -lookYaw)):VectorToWorldSpace(look)
		lookAhead, lookAheadVel = smoothDampV(lookAhead, wantLook, lookAheadVel, 0.03, dt)
		local wantUp = cf.UpVector:Lerp(Vector3.yAxis, if mode == "Cockpit" then 0.55 else 0.35)
		upVec, upVel = smoothDampV(upVec, wantUp, upVel, 0.12, dt)
		local la = if lookAhead.Magnitude > 0.01 then lookAhead.Unit else look
		local up = if upVec.Magnitude > 0.01 then upVec.Unit else Vector3.yAxis
		local shake = Vector3.new(math.noise(clock * 30, 0.3), math.noise(1.7, clock * 30), 0) * (0.006 * frac * frac + impact * 0.4)
		cam.CFrame = CFrame.lookAt(eye + shake, eye + la * 20, up)
		cam.Focus = CFrame.new(eye + la * 8)
		-- keep the chase springs primed so switching back doesn't swoop
		yaw = headingOf(flat)
		yawVel = 0
		followPos, followVel = pos, Vector3.zero
		lookPos, lookVel = pos + flat * carLength * 0.55, Vector3.zero
		fovTarget = (if mode == "Cockpit" then 76 else 74) + 16 * math.min(frac, 1) ^ 1.2 + impact * 6
	end

	fov += (fovTarget - fov) * (1 - math.exp(-4 * dt))
	cam.FieldOfView = fov
end

-- Start following a car. `vehicleVmax` (studs/s) scales the speed effects; the car's length and
-- height come from the chassis box (car length x 0.9, spec §5).
function DriveCamera.start(model: Model, chassisPart: BasePart, driverSeat: BasePart?, vehicleVmax: number, bike: boolean)
	DriveCamera.stop()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	chassis = chassisPart
	seat = driverSeat
	vmax = vehicleVmax
	isBike = bike
	carLength = math.max(chassisPart.Size.Z / 0.9, 3)
	carHeight = math.max(chassisPart.Size.Y, 0.6)
	local player = Players.LocalPlayer
	character = player.Character
	head = if character then character:FindFirstChild("Head") :: BasePart? else nil
	local exclude: { Instance } = { model }
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(exclude, vehicles)
	end
	if character then
		table.insert(exclude, character)
	end
	castParams.FilterDescendantsInstances = exclude

	-- prime the springs on the car (the look target eases in from the current view)
	local cf = chassisPart.CFrame
	local flat = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	yaw = headingOf(if flat.Magnitude > 0.05 then flat.Unit else Vector3.new(0, 0, -1))
	yawVel = 0
	followPos = cf.Position
	followVel = Vector3.zero
	lookPos = cam.CFrame.Position + cam.CFrame.LookVector * 10
	lookVel = Vector3.zero
	lookAhead = cf.LookVector
	lookAheadVel = Vector3.zero
	upVec = cf.UpVector
	upVel = Vector3.zero
	cornerOffset = 0
	pull = 1
	fov = cam.FieldOfView
	lastVy = chassisPart.AssemblyLinearVelocity.Y
	impact = 0
	cam.CameraType = Enum.CameraType.Scriptable
	running = true
	RunService:BindToRenderStep(BIND, Enum.RenderPriority.Camera.Value + 1, update)
end

function DriveCamera.stop()
	if not running then
		return
	end
	running = false
	RunService:UnbindFromRenderStep(BIND)
	setCharacterHidden(false)
	chassis = nil
	seat = nil
	local cam = workspace.CurrentCamera
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		cam.FieldOfView = 70
		local char = Players.LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			cam.CameraSubject = hum
		end
	end
	character = nil
	head = nil
end

function DriveCamera.mode(): Mode
	return mode
end

function DriveCamera.setMode(m: string)
	for _, name in MODES do
		if name == m then
			mode = name
			return
		end
	end
end

-- Next view in the cycle Chase -> Far -> Cockpit -> Bumper. Returns the new mode.
function DriveCamera.cycle(): Mode
	local idx = table.find(MODES, mode) or 1
	mode = MODES[(idx % #MODES) + 1]
	return mode
end

function DriveCamera.running(): boolean
	return running
end

return DriveCamera
