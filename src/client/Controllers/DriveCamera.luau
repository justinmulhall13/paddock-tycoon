--!strict
-- Driving camera: chase, far chase, cockpit and bumper views.
--
-- Chase views follow the car's horizontal position exactly and smooth only what is relative to it:
-- the heading (yaw), the height (a soft spring, so suspension bumps don't shake the view) and the
-- look target, held as an offset from the car in the camera's heading frame. A spring on world
-- positions lagged v x T behind the car, and that lag changed with every change in frame time:
-- the car shimmered on screen at speed and the view lurched after a hitch. They widen the FOV with
-- speed, lean the look target into corners and pull in when a wall or building gets between the
-- car and the lens.
-- The lens hangs on a boom that swings round a pivot over the car (about the driver's head):
-- a right-mouse drag, a touch drag on the right half of the screen or the right stick swings it
-- round and up or down at any time (free look, DriveInput and FreeLook), and once let go it eases
-- back to the rest view behind the car. Every vehicle shares this; the rigs differ only in size
-- (buildRig below). Cockpit and bumper views ride the car with lightly smoothed pitch/roll and
-- look around the same way. The default camera is restored on stop().
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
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
local isHeli = false
local kind: VehicleSpecs.Kind = "Car"

-- Chase boom at rest, in studs from the chassis centre (which sits at the car's centre of mass,
-- about 1 stud up on karts and cars and 2.3 on a bike). Built once per car by buildRig.
type Rig = {
	back: number, -- horizontal distance behind the chassis centre
	up: number, -- lens height over the chassis centre
	pivot: number, -- height of the point the boom swings round
	ahead: number, -- look target lead along the camera heading
	aim: number, -- look target height
	dip: number, -- fraction of the boom height dropped at top speed
	yawTime: number, -- heading smoothing, seconds
}
local function newRig(): Rig
	return { back = 10, up = 4, pivot = 2, ahead = 5, aim = 1, dip = 0, yawTime = 0.16 }
end
local chaseRig: Rig = newRig()
local farRig: Rig = newRig()

-- Rest look-down for karts and cars: 13 degrees puts the horizon a third of the way down the
-- screen at the resting 70 degree FOV (0.5 - 0.5 tan 13 / tan 35 = 0.335); Far looks down 15.5
-- (horizon at 0.30).
local CHASE_PITCH = math.rad(13)
local FAR_PITCH = math.rad(15.5)
-- the helicopter: behind and a little above its 22-stud length, looking down past the nose (its
-- chassis is the cabin box, centred on the centre of mass about 4.2 over the skids)
local HELI_BACK, HELI_UP, HELI_PIVOT, HELI_AHEAD = 26, 10, 5, 12
local HELI_PITCH, HELI_FAR_PITCH = math.rad(16), math.rad(18)
local HELI_LENGTH = 14 -- the corner lean and the shake scale as a car this long
local HELI_NOSE_EYE = Vector3.new(0, 0.4, -6.4) -- bumper view: in the canopy's nose, chassis space
-- free-look limits on the boom's elevation above the pivot, and how close the lens may get to
-- the ground under it
local ELEV_MIN = math.rad(2)
local ELEV_MAX = math.rad(65)
local GROUND_CLEARANCE = 0.6
-- cockpit / bumper look up and down limits
local VIEW_PITCH_UP = math.rad(20)
local VIEW_PITCH_DOWN = math.rad(45)
-- a lens pulled in this close to the driver's head (a wall right behind) fades the driver
local NEAR_FADE = 3

-- spring state
local yaw = 0
local yawVel = 0
local followPos = Vector3.zero
local followVel = Vector3.zero
local lookPos = Vector3.zero
local lookLocal = Vector3.zero -- the look target from the follow point: (ahead, right, up) in the camera's heading frame
local lookLocalVel = Vector3.zero
local lookAheadVel = Vector3.zero
local lookAhead = Vector3.zero
local upVec = Vector3.yAxis
local upVel = Vector3.zero
local cornerOffset = 0
local elev = 0 -- boom elevation over the pivot, radians (rest + free look)
local elevVel = 0
local pull = 1 -- fraction of the desired boom length currently free of obstacles
local fov = 70
local lastVy = 0
local impact = 0
local clock = 0
local hiddenParts: { BasePart | Decal } = {}
local charHidden = false
-- parts that join the character while it is hidden (the server's driver helmet, Shared/Vehicle/
-- Helmet, replicates a moment after the seat weld) are hidden with it: the cockpit view's eye is
-- inside the helmet shell, over the visor band
local hiddenConn: RBXScriptConnection? = nil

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
	if hiddenConn then
		hiddenConn:Disconnect()
		hiddenConn = nil
	end
	if hidden then
		table.clear(hiddenParts)
		local char = character
		if char then
			for _, d in char:GetDescendants() do
				if d:IsA("BasePart") or d:IsA("Decal") then
					table.insert(hiddenParts, d)
				end
			end
			-- (the next frame sets its LocalTransparencyModifier with the rest)
			hiddenConn = char.DescendantAdded:Connect(function(d: Instance)
				if d:IsA("BasePart") or d:IsA("Decal") then
					table.insert(hiddenParts, d)
				end
			end)
		end
	else
		for _, p in hiddenParts do
			p.LocalTransparencyModifier = 0
		end
		table.clear(hiddenParts)
	end
end

local function buildRig(rig: Rig, far: boolean)
	if isHeli then
		local back, up, pitch = HELI_BACK, HELI_UP, HELI_PITCH
		if far then
			back *= 1.6
			up *= 1.5
			pitch = HELI_FAR_PITCH
		end
		rig.back, rig.up, rig.pivot, rig.ahead = back, up, HELI_PIVOT, HELI_AHEAD
		rig.aim = up - (back + rig.ahead) * math.tan(pitch)
		rig.dip = 0
	elseif kind == "Bike" then
		-- bikes (unchanged, the reference view): a close boom, about 7.7 studs back, so the rider
		-- fills the frame and the speed reads. It sits about a stud over the rider's head and looks
		-- down ~18 degrees at the bike: any lower and the rider's head covers the road ahead.
		local h = carHeight + 4.0 + carLength * 0.06
		local dist = carLength * 0.55 + 4.8
		if far then
			dist *= 1.75
			h *= 1.7
		end
		rig.back, rig.up, rig.pivot = dist, h, h * 0.45
		rig.ahead, rig.aim, rig.dip = carLength * 0.8, h * 0.24, 0
	else
		-- karts and cars: a high chase, the lens about 7.8 studs off the ground (8.3 on a GP car),
		-- well over the seated driver's head (about 4.1 in a kart). A kart's height is set by the
		-- avatar, not the kart, so it is a constant; a long car rises with its length so the road
		-- shows over the bodywork. The boom swings round the driver's head height.
		local kart = kind == "Kart"
		local back = if kart then carLength + 6.5 else carLength * 0.75 + 8.5
		local up = if kart then 6.8 else 4 + carLength * 0.2
		local pitch = CHASE_PITCH
		if far then
			back *= 1.7
			up *= 1.6
			pitch = FAR_PITCH
		end
		rig.back, rig.up, rig.pivot = back, up, if kart then 3.0 else 2.6
		rig.ahead = carLength * 0.55
		-- the look target height that gives the rest look-down
		rig.aim = up - (back + rig.ahead) * math.tan(pitch)
		-- cars lower the lens a little at speed; a kart barely does (the driver's head)
		rig.dip = if kart then 0.06 else 0.12
	end
	rig.yawTime = if far then 0.24 else 0.16
end

-- boom elevation over the pivot at rest
local function restElev(rig: Rig): number
	return math.atan2(rig.up - rig.pivot, rig.back)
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
	local lookPitch = DriveInput.lookPitch() -- > 0 = swing the lens up / look down
	local fovTarget: number

	if mode == "Chase" or mode == "Far" then
		local rig = if mode == "Far" then farRig else chaseRig
		-- heading: the car's nose, eased toward the direction of travel at speed so slides show
		local heading = headingOf(flat)
		local flatVel = Vector3.new(vel.X, 0, vel.Z)
		if flatVel.Magnitude > 12 and flatVel:Dot(flat) > 0 then
			local velHeading = headingOf(flatVel.Unit)
			heading += wrapAngle(velHeading - heading) * 0.35
		end
		local target = heading - lookYaw -- look() > 0 = look right; heading grows to the left
		local delta = wrapAngle(target - yaw)
		yaw, yawVel = smoothDamp(yaw, yaw + delta, yawVel, rig.yawTime, dt)
		yaw = wrapAngle(yaw)
		local dir = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
		local right = Vector3.new(-dir.Z, 0, dir.X)

		-- follow point: exactly on the car across the ground, a softer spring on the height (kills
		-- suspension jitter)
		local fy, fvy = smoothDamp(followPos.Y, pos.Y, followVel.Y, 0.09, dt)
		followPos = Vector3.new(pos.X, fy, pos.Z)
		followVel = Vector3.new(0, fvy, 0)

		-- the boom stretches with speed and (cars) dips; free look tips it up or down round the
		-- pivot and eases back as the look input does
		local f = math.min(frac, 1)
		local k = 1 - rig.dip * f
		local back = rig.back * (1 + 0.18 * f)
		local rise = (rig.up - rig.pivot) * k
		local boom = math.sqrt(back * back + rise * rise)
		local elevTarget = math.clamp(math.atan2(rise, back) + lookPitch, ELEV_MIN, ELEV_MAX)
		elev, elevVel = smoothDamp(elev, elevTarget, elevVel, 0.08, dt)
		local focus = followPos + Vector3.new(0, rig.pivot * k, 0)
		-- a roof, bridge or gantry low over the car keeps the pivot under it
		local roof = workspace:Raycast(followPos, focus - followPos + Vector3.new(0, 0.5, 0), castParams)
		if roof then
			focus = followPos + Vector3.new(0, math.max(roof.Distance - 0.5, 0), 0)
		end
		local desired = focus + (Vector3.new(0, math.sin(elev), 0) - dir * math.cos(elev)) * boom

		-- collision-aware pull-in: snap in fast, ease back out
		local offset = desired - focus
		local hit = workspace:Raycast(focus, offset, castParams)
		local free, limit = 1, 1
		if hit then
			local len = math.max(offset.Magnitude, 0.1)
			-- stand off the surface by about 0.3 studs square to it (further along a grazing boom)
			local standOff = 0.3 / math.max(math.abs((offset / len):Dot(hit.Normal)), 0.2)
			-- the 0.15 floor keeps the lens off the driver with a wall right behind, but it never
			-- pushes the lens through what the boom hit (a ceiling just over the driver's head)
			limit = math.max(hit.Distance - standOff, 0) / len
			free = math.min(math.clamp((hit.Distance - math.max(standOff, 0.8)) / len, 0.15, 1), limit)
		end
		if free < pull then
			pull += (free - pull) * (1 - math.exp(-25 * dt))
		else
			pull += (free - pull) * (1 - math.exp(-2.5 * dt))
		end
		pull = math.min(pull, limit)
		local camPos = focus + offset * pull
		-- the pull-in stops short of what the boom hits, but along a grazing boom (a crest behind
		-- the car, or the lens swung down low) that can leave it a hair over the ground: keep it
		-- clear. The probe starts at the lens, so a bridge or gantry overhead never lifts it.
		local below = workspace:Raycast(camPos, Vector3.new(0, -GROUND_CLEARANCE, 0), castParams)
		if below then
			camPos = Vector3.new(camPos.X, below.Position.Y + GROUND_CLEARANCE, camPos.Z)
		end

		-- the lens only comes near the driver's head when a wall pulls it right in: fade them
		local h = head
		local gap = if h and h.Parent then (camPos - h.Position).Magnitude else math.huge
		if gap < NEAR_FADE or (charHidden and gap < NEAR_FADE + 0.3) then
			setCharacterHidden(true)
			local m = math.clamp((NEAR_FADE - gap) / 1.5, 0, 1)
			for _, p in hiddenParts do
				p.LocalTransparencyModifier = m
			end
		else
			setCharacterHidden(false)
		end

		-- look target: ahead of the car, leaning into the corner (yawRate > 0 = turning left).
		-- Bikes aim a little ahead of the front wheel at hip height (the ~18 degree look-down).
		local cornerTarget = math.clamp(-yawRate * carLength * 0.22 * math.min(frac * 2, 1), -carLength * 0.45, carLength * 0.45)
		cornerOffset += (cornerTarget - cornerOffset) * (1 - math.exp(-3 * dt))
		-- (smoothed as an offset from the car in the heading frame, so the car's speed adds no lag)
		local aimLocal = Vector3.new(rig.ahead, cornerOffset, rig.aim)
		lookLocal, lookLocalVel = smoothDampV(lookLocal, aimLocal, lookLocalVel, 0.035, dt)
		lookPos = followPos + dir * lookLocal.X + right * lookLocal.Y + Vector3.new(0, lookLocal.Z, 0)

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
			eye = cf:PointToWorldSpace(if isHeli then HELI_NOSE_EYE else Vector3.new(0, part.Size.Y * 0.5 + 0.55, -carLength * 0.47))
		end
		-- free look: yaw round the car's up axis, then pitch round the view's side axis
		local yawed = CFrame.fromAxisAngle(cf.UpVector, -lookYaw):VectorToWorldSpace(look)
		local side = yawed:Cross(cf.UpVector)
		local tilt = math.clamp(lookPitch, -VIEW_PITCH_UP, VIEW_PITCH_DOWN)
		local wantLook = if side.Magnitude > 1e-3 then CFrame.fromAxisAngle(side.Unit, -tilt):VectorToWorldSpace(yawed) else yawed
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
		lookPos = pos + flat * carLength * 0.55
		lookLocal, lookLocalVel = Vector3.new(carLength * 0.55, 0, 0), Vector3.zero
		elev, elevVel = restElev(chaseRig), 0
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
	local id = model:GetAttribute("VehicleId")
	local spec = if type(id) == "string" then VehicleSpecs.find(id) else nil
	kind = if bike then "Bike" elseif spec then spec.kind else "Car"
	isHeli = spec ~= nil and spec.heli ~= nil
	if isHeli then
		carLength = HELI_LENGTH
	end
	buildRig(chaseRig, false)
	buildRig(farRig, true)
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
	-- (the same point as an offset from the car in the camera's heading frame)
	local toLook = lookPos - followPos
	local dir0 = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
	lookLocal = Vector3.new(toLook:Dot(dir0), toLook:Dot(Vector3.new(-dir0.Z, 0, dir0.X)), toLook.Y)
	lookLocalVel = Vector3.zero
	lookAhead = cf.LookVector
	lookAheadVel = Vector3.zero
	upVec = cf.UpVector
	upVel = Vector3.zero
	cornerOffset = 0
	elev = restElev(if mode == "Far" then farRig else chaseRig)
	elevVel = 0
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
