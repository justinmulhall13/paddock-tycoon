--!strict
-- Client drive controller (spec §7). Runs while the local Humanoid sits in the DriverSeat of a
-- vehicle under workspace.Vehicles whose OwnerUserId is the local player. The client owns the
-- chassis physics: every PreSimulation it builds a Body from the Chassis, casts the wheels,
-- steps VehiclePhysics and writes the result to Chassis.Force / Chassis.Torque.
--
-- Public API (used by the HUD):
--   DriveController.init()
--   DriveController.active(): boolean
--   DriveController.vehicle(): Model?
--   DriveController.spec(): VehicleSpecs.Spec?
--   DriveController.telemetry(): VehiclePhysics.Telemetry?
--   DriveController.Changed: RBXScriptSignal -- (model?) on enter / exit
--   DriveController.settings(): { assists: string, gearbox: string, camera: string }
--   DriveController.reset() -- same as R
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Circuit = require(Shared.Config.Circuit)
local World = require(Shared.Config.World)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local VehiclePhysics = require(Shared.Vehicle.VehiclePhysics)
local TrackPath = require(Shared.Track.TrackPath)
local CircuitPath = require(Shared.Track.CircuitPath)
local Net = require(Shared.Net.Net)

local DriveInput = require(script.Parent.DriveInput)
local DriveCamera = require(script.Parent.DriveCamera)
local VehicleFX = require(script.Parent.VehicleFX)
local DevAutopilot = require(script.Parent.DevAutopilot) -- Studio-only test driver

local DriveController = {}

local player = Players.LocalPlayer

local RESET_COOLDOWN = 3
local RESET_HEIGHT = 2
local FLIP_RECOVER_AFTER = 2.5 -- seconds upside down and stopped before an automatic reset
local SETTLE_PERIOD = 0.5 -- seconds between belly checks while (nearly) stopped
local SETTLE_SPEED = 3 -- studs/s: only a stopped car can be sitting on its belly
local SETTLE_SLACK = 0.25 -- studs below the rest height before the car counts as sunk
-- pit-lane speed limiter between the PIT LIMIT and END LIMIT lines (80 km/h; km/h = studs/s x 1.6)
local PIT_LIMIT = 80 / 1.6
local PIT = Circuit.Pit
local ASSIST_LEVELS = { "Full", "Standard", "Pro" }
local HIT_POOL = 32 -- rotating Hit tables handed to the sim (no per-cast allocation)
local MOUNT_WAIT = 5 -- seconds a vehicle still arriving (a first spawn after joining) gets for its wheel mounts

-- Sim interface as specified in §6 (typed locally so a small drift in Builder A's exported
-- types can't break this file).
type Sim = {
	telemetry: VehiclePhysics.Telemetry,
	step: (self: Sim, dt: number, input: VehiclePhysics.Input, body: VehiclePhysics.Body, cast: VehiclePhysics.Cast) -> (Vector3, Vector3),
	setAssists: (self: Sim, level: string) -> (),
	setGearbox: (self: Sim, mode: string) -> (),
	setFlight: (self: Sim, on: boolean) -> (),
	setGripScale: (self: Sim, k: number) -> (),
	reset: (self: Sim) -> (),
}

type Session = {
	model: Model,
	chassis: BasePart,
	seat: BasePart, -- the DriverSeat (a Seat per spec §5)
	force: VectorForce,
	torque: Torque,
	spec: VehicleSpecs.Spec,
	vehicle: Vehicles.Vehicle,
	sim: Sim,
	hold: boolean,
	flying: boolean,
	canFly: boolean,
	lastPos: Vector3,
	conns: { RBXScriptConnection },
}

local changedEvent = Instance.new("BindableEvent")
DriveController.Changed = changedEvent.Event

local current: Session? = nil
local humanoid: Humanoid? = nil
local enterToken = 0
-- seated in a vehicle that arrived without its wheel mounts: try again when one turns up
local mountRetry: RBXScriptConnection? = nil

local function clearMountRetry()
	local c = mountRetry
	if c then
		mountRetry = nil
		c:Disconnect()
	end
end

local settingsTable = { assists = "Standard", gearbox = "Auto", camera = "Chase" }
local assistLevel = "Standard"
local gearboxChoice = "Auto"

local lastReset = -math.huge
local lastExit = -math.huge
local lastAssist = -math.huge
-- T / G / C choices: a local choice is pending until the server confirms it, so echoes of older
-- calls never undo it, and only the latest choice is sent (the server throttles both remotes).
local settingsPending = false -- assists / gearbox not yet accepted by SetAssists
local settingsVersion = 0 -- bumped on every T / G choice
local gearboxDirty = false -- a G press not saved yet (a T alone leaves the saved gearbox alone)
local gearboxVersion = 0 -- bumped by each G press
local SAVE_TRIES = 4 -- refusals in a row before a choice is given up
local SAVE_RETRY = 0.35 -- seconds between SetAssists calls (the server allows one per 0.3 s)
local pendingCamera: string? = nil -- a C choice whose Camera echo has not come back yet
local cameraToken = 0
local lastCameraSend = -math.huge
local CAMERA_SETTLE = 0.3 -- quiet seconds after a C press before the choice is sent
local CAMERA_SPACING = 0.5 -- seconds between sends (the server drops calls under 0.25 s apart)
local CAMERA_CONFIRM = 2 -- seconds the guard waits for the echo (none comes for an unchanged view)
local lastFlight = -math.huge
local flippedFor = 0
local inPitLimit = false
local resetHint: number? = nil
local stepFailed = false

------------------------------------------------------------------------------------------------
-- Casting: cached params + a rotating pool of Hit tables

local castParams = RaycastParams.new()
castParams.FilterType = Enum.RaycastFilterType.Exclude
castParams.RespectCanCollide = true
castParams.CollisionGroup = "Car" -- skips characters (and ghosts), which cars never collide with
castParams.IgnoreWater = true

local hits: { VehiclePhysics.Hit } = {}
for _ = 1, HIT_POOL do
	table.insert(hits, { position = Vector3.zero, normal = Vector3.yAxis, distance = 0, material = nil, grip = nil, drag = nil })
end
local hitIndex = 0

-- Grip/Drag attributes per part, refreshed every couple of seconds.
local gripCache: { [Instance]: number | false } = {}
local dragCache: { [Instance]: number | false } = {}
local cacheAge = 0

local function partNumber(cache: { [Instance]: number | false }, inst: Instance, attr: string): number?
	local v = cache[inst]
	if v == nil then
		local a = inst:GetAttribute(attr)
		v = if type(a) == "number" then a else false
		cache[inst] = v
	end
	return if v == false then nil else v :: number
end

local function refreshFilter()
	local list: { Instance } = {}
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(list, vehicles)
	end
	local ghosts = workspace:FindFirstChild("GhostCars")
	if ghosts then
		table.insert(list, ghosts)
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(list, p.Character)
		end
	end
	castParams.FilterDescendantsInstances = list
end

local function cast(origin: Vector3, direction: Vector3, radius: number): VehiclePhysics.Hit?
	local res = workspace:Spherecast(origin, radius, direction, castParams)
	local distance = if res then res.Distance else math.huge
	-- Spherecast ignores anything the sphere starts inside. A buried wheel (a low car settles on
	-- its belly before the driver's sim starts) would then "see" the ground under the road, read
	-- the suspension as drooped and never lift the car. A ray down the sphere's axis finds that
	-- road; report the equivalent sphere-centre travel (ray distance - r, negative when buried,
	-- which VehiclePhysics expects) whenever it is nearer than the sphere's hit.
	local len = direction.Magnitude
	if len >= 1e-4 then
		local ray = workspace:Raycast(origin, direction * ((len + radius) / len), castParams)
		if ray and ray.Distance - radius < distance - 1e-3 then
			res = ray
			distance = ray.Distance - radius
		end
	end
	if not res then
		return nil
	end
	local r = res :: RaycastResult
	local inst = r.Instance
	if inst:IsA("BasePart") and inst.CollisionGroup == "CarBarrier" then
		return nil -- invisible containment walls are not road
	end
	hitIndex = (hitIndex % HIT_POOL) + 1
	local h = hits[hitIndex]
	h.position = r.Position
	h.normal = r.Normal
	h.distance = distance
	h.material = r.Material.Name
	h.grip = partNumber(gripCache, inst, "Grip")
	h.drag = partNumber(dragCache, inst, "Drag")
	return h
end

------------------------------------------------------------------------------------------------
-- Helpers

local body: VehiclePhysics.Body = {
	cframe = CFrame.identity,
	com = Vector3.zero,
	velocity = Vector3.zero,
	angularVelocity = Vector3.zero,
	mass = 1,
	worldGravity = 196.2,
}

local function validLevel(v: any): string?
	if v == "Full" or v == "Standard" or v == "Pro" then
		return v
	end
	return nil
end

-- Full assists and bicycles always use the automatic box (a bike has no gear lever; the saved
-- choice stays untouched for the next car).
local function effectiveGearbox(): string
	local s = current
	if assistLevel == "Full" or (s ~= nil and s.spec.kind == "Bike") then
		return "Auto"
	end
	return gearboxChoice
end

local function syncSettings()
	settingsTable.assists = assistLevel
	settingsTable.gearbox = effectiveGearbox()
	settingsTable.camera = DriveCamera.mode()
	local s = current
	DriveInput.setMode(settingsTable.gearbox == "Manual", s ~= nil and s.flying, s ~= nil and s.canFly)
end

local function zeroForces(s: Session)
	if s.force.Parent then
		s.force.Force = Vector3.zero
	end
	if s.torque.Parent then
		s.torque.Torque = Vector3.zero
	end
end

local ORDER: { [string]: number } = { FL = 1, FR = 2, RL = 3, RR = 4, F = 5, R = 6 }

local function buildMounts(chassis: BasePart): { VehiclePhysics.Mount }
	local mounts: { VehiclePhysics.Mount } = {}
	for _, a in chassis:GetChildren() do
		if a:IsA("Attachment") and string.sub(a.Name, 1, 6) == "Mount_" then
			local radius = a:GetAttribute("Radius")
			local width = a:GetAttribute("Width")
			table.insert(mounts, {
				name = string.sub(a.Name, 7),
				offset = a.Position,
				radius = if type(radius) == "number" then radius else 1,
				width = if type(width) == "number" then width else 0.8,
				steer = a:GetAttribute("Steer") == true,
				drive = a:GetAttribute("Drive") == true,
				front = a:GetAttribute("Front") == true,
			})
		end
	end
	table.sort(mounts, function(x, y)
		return (ORDER[x.name] or 99) < (ORDER[y.name] or 99)
	end)
	return mounts
end

local function countMounts(chassis: Instance): number
	local n = 0
	for _, a in chassis:GetChildren() do
		if a:IsA("Attachment") and string.sub(a.Name, 1, 6) == "Mount_" then
			n += 1
		end
	end
	return n
end

-- Mount_ attachments the server built (VehicleService stamps Mounts): 2 on a bike, 4 on a car.
local function expectedMounts(model: Model): number
	local n = model:GetAttribute("Mounts")
	if type(n) == "number" and n >= 2 then
		return n
	end
	local id = model:GetAttribute("VehicleId")
	local ok, spec = pcall(VehicleSpecs.get, if type(id) == "string" then id else "")
	return if ok and spec and spec.kind == "Bike" then 2 else 4
end

local function ownPlotPath(): TrackPath.Path?
	local content = workspace:FindFirstChild("Content")
	local plots = content and content:FindFirstChild("Plots")
	if not plots then
		return nil
	end
	for _, plot in plots:GetChildren() do
		if plot:GetAttribute("OwnerUserId") == player.UserId then
			local origin = plot:GetAttribute("Origin")
			if typeof(origin) ~= "CFrame" then
				return nil
			end
			local tierAttr = player:GetAttribute("TrackTier")
			local tier = if type(tierAttr) == "number" then math.clamp(math.floor(tierAttr), 0, 4) else 0
			local ok, path = pcall(TrackPath.get, origin :: CFrame, tier)
			return if ok then path else nil
		end
	end
	return nil
end

local function uprightAt(pos: Vector3, look: Vector3): CFrame
	local flat = Vector3.new(look.X, 0, look.Z)
	if flat.Magnitude < 0.05 then
		flat = Vector3.new(0, 0, -1)
	end
	return CFrame.lookAt(pos, pos + flat.Unit)
end

-- Where R puts the car: 2 studs above the nearest road point, facing the direction of travel.
local function resetTarget(s: Session): CFrame
	local cf = s.chassis.CFrame
	local pos = s.model:GetPivot().Position
	if s.flying then
		return uprightAt(pos + Vector3.new(0, RESET_HEIGHT, 0), cf.LookVector)
	end
	local mode = s.model:GetAttribute("Mode")
	local path: TrackPath.Path? = nil
	if mode == "Race" then
		if CircuitPath.onPitLane(pos) then
			-- stay in the pit lane rather than jumping over the pit wall: the nearest lane frame,
			-- facing the direction of travel (a spun car must not be left facing backwards)
			local best: CircuitPath.LaneFrame? = nil
			local bestD = math.huge
			for _, lf in CircuitPath.pitLane() do
				local dx, dz = lf.position.X - pos.X, lf.position.Z - pos.Z
				local d = dx * dx + dz * dz
				if d < bestD then
					best, bestD = lf, d
				end
			end
			if best then
				return uprightAt(best.position + Vector3.new(0, RESET_HEIGHT, 0), best.forward)
			end
			return uprightAt(Vector3.new(pos.X, CircuitPath.SURFACE_Y + RESET_HEIGHT, pos.Z), cf.LookVector)
		end
		path = CircuitPath.get()
	else
		path = ownPlotPath()
	end
	if not path then
		return uprightAt(pos + Vector3.new(0, RESET_HEIGHT, 0), cf.LookVector)
	end
	local idx, dist = TrackPath.nearest(path, pos, resetHint)
	if s.canFly and dist > 150 then
		-- the Aero-Formula can land anywhere: just set it back on its wheels
		return uprightAt(pos + Vector3.new(0, RESET_HEIGHT, 0), cf.LookVector)
	end
	resetHint = idx
	local f = path.frames[idx]
	return uprightAt(f.position + Vector3.new(0, RESET_HEIGHT, 0), f.forward)
end

------------------------------------------------------------------------------------------------
-- Session lifecycle

local function stop()
	local s = current
	if not s then
		return
	end
	current = nil
	inPitLimit = false
	for _, c in s.conns do
		c:Disconnect()
	end
	zeroForces(s)
	DriveInput.disable()
	DriveCamera.stop()
	VehicleFX.setLocal(nil, nil)
	flippedFor = 0
	resetHint = nil
	changedEvent:Fire(nil)
end

local function getTelemetry(): VehiclePhysics.Telemetry?
	local s = current
	return if s then s.sim.telemetry else nil
end

-- The chassis is the car's only collider (the wheels are casts), so between the server
-- unanchoring a new car and this client's sim taking over, a car falls onto its belly. Karts and
-- bikes sit so high on their wheels (bikes 3.5 studs) that their wheel casts then start under
-- the road and never find it, and the car is stuck. A stopped car whose chassis is below its rest
-- height (cogHeight over the road beneath it) is lifted back to it.
local settleAge = 0
local function settle(s: Session)
	local chassis = s.chassis
	local cf = chassis.CFrame
	if cf.UpVector.Y < 0.5 then
		return -- on its side: the flip recovery handles it
	end
	local rest = math.max(0.3, s.spec.cogHeight / VehicleSpecs.METERS_PER_STUD)
	local hit = workspace:Raycast(cf.Position, Vector3.new(0, -(rest + 2), 0), castParams)
	if not hit then
		return
	end
	local h = cf.Position.Y - hit.Position.Y
	if h < rest - SETTLE_SLACK then
		s.model:PivotTo(s.model:GetPivot() + Vector3.new(0, rest - h, 0))
		local v = chassis.AssemblyLinearVelocity
		chassis.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
		s.lastPos = chassis.Position
		s.sim:reset()
	end
end

local function onStep(dt: number)
	local s = current
	if not s then
		return
	end
	local chassis = s.chassis
	if not chassis.Parent or chassis.Anchored then
		return
	end
	cacheAge += dt
	if cacheAge > 2 then
		cacheAge = 0
		table.clear(gripCache)
		table.clear(dragCache)
	end

	local cf = chassis.CFrame
	-- teleported (server reset, door bounce): start the tyres and springs fresh
	local moved = (cf.Position - s.lastPos).Magnitude
	s.lastPos = cf.Position
	if moved > 40 + chassis.AssemblyLinearVelocity.Magnitude * dt * 3 then
		s.sim:reset()
	end
	body.cframe = cf
	body.com = chassis.AssemblyCenterOfMass
	body.velocity = chassis.AssemblyLinearVelocity
	body.angularVelocity = chassis.AssemblyAngularVelocity
	body.mass = chassis.AssemblyMass
	body.worldGravity = workspace.Gravity

	local speed = body.velocity:Dot(cf.LookVector)
	settleAge += dt
	if settleAge >= SETTLE_PERIOD then
		settleAge = 0
		if not s.flying and body.velocity.Magnitude < SETTLE_SPEED then
			settle(s)
		end
	end
	local input = DriveInput.read(dt, speed, assistLevel, s.flying)
	input.hold = s.hold
	if DevAutopilot.active() and not s.flying then
		DevAutopilot.drive(input, cf, speed, s.vehicle.id, body.velocity)
	end

	-- Grand Prix tyres: the grip left on worn tyres and the pit-lane limit (RaceService sets both)
	local tyreGrip = s.model:GetAttribute("TyreGrip")
	s.sim:setGripScale(if type(tyreGrip) == "number" then tyreGrip else 1)
	local limitAttr = s.model:GetAttribute("PitLimit")
	local pitLimit = if type(limitAttr) == "number" and limitAttr > 0 then limitAttr else PIT_LIMIT

	-- pit limiter: the lane between the limit lines is straight along x at PIT.laneZ
	local p = cf.Position
	local pit = not s.flying
		and p.X >= PIT.limitIn
		and p.X <= PIT.limitOut
		and math.abs(p.Z - PIT.laneZ) <= PIT.width / 2
		and p.Y < PIT.surfaceY + 12
	if pit ~= inPitLimit then
		inPitLimit = pit
		DriveInput.toast(if pit then ("Pit limiter on: %d km/h"):format(math.floor(pitLimit * 1.6 + 0.5)) else "Pit limiter off")
	end
	if pit and speed > pitLimit then
		input.throttle = 0
		if speed > pitLimit + 2 then
			input.brake = math.max(input.brake, math.clamp((speed - pitLimit) / 12, 0.25, 1))
		end
	end

	hitIndex = 0
	local ok, f, t = pcall(s.sim.step, s.sim, dt, input, body, cast)
	if not ok then
		if not stepFailed then
			stepFailed = true
			warn("[DriveController] VehiclePhysics step failed:", f)
		end
		zeroForces(s)
		return
	end
	local force = f :: Vector3
	local torque = t :: Vector3
	-- never hand the solver a NaN
	if force ~= force or torque ~= torque then
		zeroForces(s)
		s.sim:reset()
		return
	end
	s.force.Force = force
	s.torque.Torque = torque

	-- upside down and stuck: recover automatically (never on the race grid: see reset())
	if not s.flying and not s.hold and cf.UpVector.Y < 0.2 and body.velocity.Magnitude < 6 then
		flippedFor += dt
		if flippedFor > FLIP_RECOVER_AFTER then
			flippedFor = 0
			lastReset = -math.huge
			DriveController.reset()
		end
	else
		flippedFor = 0
	end
end

local function exitVehicle()
	local now = os.clock()
	if now - lastExit < 0.75 then
		return
	end
	lastExit = now
	Net.event("ExitVehicle"):FireServer()
end

-- Saves the latest T / G choice. One saver runs at a time and keeps sending the newest values
-- until the server accepts them, spaced past its throttle (a T right after a G is refused once).
local function saveSettings()
	settingsVersion += 1
	if settingsPending then
		return -- the running saver sends the newer choice next
	end
	settingsPending = true
	task.spawn(function()
		local refused = 0
		while true do
			local version, gbVersion = settingsVersion, gearboxVersion
			-- Full drives an automatic and the server would save "Auto" over the choice, so the
			-- gearbox waits for the next send at another level
			local sendGearbox = gearboxDirty and assistLevel ~= "Full"
			local ok, accepted = pcall(function()
				return Net.func("SetAssists"):InvokeServer(assistLevel, if sendGearbox then gearboxChoice else nil)
			end)
			if ok and accepted == true then
				if sendGearbox and gbVersion == gearboxVersion then
					gearboxDirty = false
				end
				if version == settingsVersion then
					break
				end
				refused = 0
			else
				refused += 1
				if refused >= SAVE_TRIES then
					break
				end
			end
			task.wait(SAVE_RETRY)
		end
		settingsPending = false
		if refused >= SAVE_TRIES then
			-- the server kept refusing: fall back to the assists it has on record
			local level = validLevel(player:GetAttribute("Assists")) or "Standard"
			if level ~= assistLevel then
				assistLevel = level
				local cur = current
				if cur then
					cur.sim:setAssists(level)
					cur.sim:setGearbox(effectiveGearbox())
				end
				syncSettings()
				DriveInput.toast("Couldn't save the assists: back to " .. level)
			end
		end
	end)
end

local function cycleAssists()
	local now = os.clock()
	if now - lastAssist < 0.5 then
		return
	end
	lastAssist = now
	local idx = table.find(ASSIST_LEVELS, assistLevel) or 2
	local nextLevel = ASSIST_LEVELS[(idx % #ASSIST_LEVELS) + 1]
	assistLevel = nextLevel
	local s = current
	if s then
		s.sim:setAssists(nextLevel)
		s.sim:setGearbox(effectiveGearbox())
	end
	syncSettings()
	DriveInput.toast("Assists: " .. nextLevel)
	saveSettings()
end

local function toggleGearbox()
	local cur = current
	if cur and cur.spec.kind == "Bike" then
		return -- DriveInput never sends G on a bike; the tablet switch only changes the saved choice
	end
	if assistLevel == "Full" then
		DriveInput.toast("Full assists use the automatic gearbox")
		return
	end
	gearboxChoice = if gearboxChoice == "Auto" then "Manual" else "Auto"
	local s = current
	if s then
		s.sim:setGearbox(gearboxChoice)
	end
	-- mirror locally (the tablet reads it) and save it with the current assist level
	player:SetAttribute("Gearbox", gearboxChoice)
	gearboxDirty = true
	gearboxVersion += 1
	saveSettings()
	syncSettings()
	DriveInput.toast(if gearboxChoice == "Manual" then "Gearbox: Manual" else "Gearbox: Automatic")
end

local function toggleFlight()
	local s = current
	if not s or not s.canFly then
		return
	end
	local now = os.clock()
	if now - lastFlight < 0.6 then
		return
	end
	lastFlight = now
	Net.event("Flight"):FireServer(not s.flying)
end

-- SetCamera has no reply, so the Camera echo confirms it. Only the last of a quick run of presses
-- is sent, and the guard lapses on its own if no echo comes.
local function cycleCamera()
	local m = DriveCamera.cycle()
	syncSettings()
	DriveInput.toast("Camera: " .. m)
	pendingCamera = m
	cameraToken += 1
	local token = cameraToken
	task.delay(math.max(CAMERA_SETTLE, lastCameraSend + CAMERA_SPACING - os.clock()), function()
		if token ~= cameraToken then
			return -- a newer press sends instead
		end
		lastCameraSend = os.clock()
		Net.event("SetCamera"):FireServer(m) -- saved with the profile
		task.delay(CAMERA_CONFIRM, function()
			if token == cameraToken then
				pendingCamera = nil
			end
		end)
	end)
end

local handlers: DriveInput.Handlers = {
	camera = cycleCamera,
	reset = function()
		DriveController.reset()
	end,
	assists = cycleAssists,
	gearbox = toggleGearbox,
	flight = toggleFlight,
	exit = exitVehicle,
}

local function start(model: Model, seat: BasePart, chassis: BasePart, force: VectorForce, torque: Torque)
	local idAttr = model:GetAttribute("VehicleId")
	local vid = if type(idAttr) == "string" then idAttr else ""
	local vehicle = Vehicles.ById[vid]
	local okSpec, spec = pcall(VehicleSpecs.get, vid)
	if not vehicle or not okSpec or not spec then
		warn("[DriveController] no spec for vehicle", vid)
		return
	end
	local mounts = buildMounts(chassis)
	if #mounts < 2 then
		warn("[DriveController] vehicle has no wheel mounts", model:GetFullName())
		return
	end
	-- assists / gearbox: the server's values until the player changes them this session (a choice
	-- still being saved wins over them)
	if not settingsPending then
		assistLevel = validLevel(player:GetAttribute("Assists")) or assistLevel
		-- the Gearbox attribute is the source of truth (server on load, tablet / G press locally)
		local gb = player:GetAttribute("Gearbox")
		if gb == "Auto" or gb == "Manual" then
			gearboxChoice = gb
		end
	end
	local opts = { assists = assistLevel, gearbox = effectiveGearbox(), flightCeiling = World.FLIGHT_CEILING }
	local okSim, made = pcall(VehiclePhysics.new, spec, mounts, opts :: any)
	if not okSim then
		warn("[DriveController] could not build the vehicle sim:", made)
		return
	end
	local sim = (made :: any) :: Sim

	local s: Session = {
		model = model,
		chassis = chassis,
		seat = seat,
		force = force,
		torque = torque,
		spec = spec,
		vehicle = vehicle,
		sim = sim,
		hold = model:GetAttribute("Hold") == true,
		flying = false,
		canFly = vehicle.flying == true and spec.flight ~= nil,
		lastPos = chassis.Position,
		conns = {},
	}
	local function applyFlying()
		local on = s.canFly and model:GetAttribute("Flying") == true
		if on ~= s.flying then
			s.flying = on
			sim:setFlight(on)
			if current == s then
				syncSettings()
			end
		end
	end
	applyFlying()
	stepFailed = false
	refreshFilter()

	table.insert(
		s.conns,
		model:GetAttributeChangedSignal("Hold"):Connect(function()
			s.hold = model:GetAttribute("Hold") == true
		end)
	)
	table.insert(s.conns, model:GetAttributeChangedSignal("Flying"):Connect(applyFlying))
	-- the server guard stamps ResetAt when it moves the car back: drop stale wheel/tyre state
	table.insert(
		s.conns,
		model:GetAttributeChangedSignal("ResetAt"):Connect(function()
			sim:reset()
			zeroForces(s)
		end)
	)
	table.insert(
		s.conns,
		model.AncestryChanged:Connect(function()
			if not model:IsDescendantOf(workspace) and current == s then
				stop()
			end
		end)
	)
	table.insert(
		s.conns,
		chassis.AncestryChanged:Connect(function()
			if not chassis:IsDescendantOf(workspace) and current == s then
				stop()
			end
		end)
	)
	table.insert(
		s.conns,
		player:GetAttributeChangedSignal("Assists"):Connect(function()
			-- while a T / G press is still being confirmed, an older echo must not undo the newer choice
			if settingsPending then
				return
			end
			local level = validLevel(player:GetAttribute("Assists"))
			if level and level ~= assistLevel and current == s then
				assistLevel = level
				sim:setAssists(level)
				sim:setGearbox(effectiveGearbox())
				syncSettings()
			end
		end)
	)
	-- the tablet's gearbox switch (or the server's save echo) while driving
	table.insert(
		s.conns,
		player:GetAttributeChangedSignal("Gearbox"):Connect(function()
			if settingsPending then
				return
			end
			local g = player:GetAttribute("Gearbox")
			if (g == "Auto" or g == "Manual") and g ~= gearboxChoice and current == s then
				gearboxChoice = g
				sim:setGearbox(effectiveGearbox())
				syncSettings()
			end
		end)
	)
	table.insert(s.conns, RunService.PreSimulation:Connect(onStep))

	current = s
	flippedFor = 0
	settleAge = SETTLE_PERIOD -- check the rest height on the first step
	resetHint = nil
	DriveInput.enable(handlers, {
		vmax = vehicle.vmax,
		canFly = s.canFly,
		bike = spec.kind == "Bike", -- pedal / brake / steer only; VehiclePhysics shifts a bike itself
	})
	syncSettings()
	DriveCamera.start(model, chassis, seat, vehicle.vmax, spec.kind == "Bike")
	VehicleFX.setLocal(model, getTelemetry)
	changedEvent:Fire(model)
end

-- The humanoid's seat changed: start or stop driving.
local function evaluate()
	clearMountRetry()
	local hum = humanoid
	local seatPart = if hum then hum.SeatPart else nil
	local s = current
	if s and s.seat == seatPart and hum and hum.Health > 0 then
		return
	end
	if s then
		stop()
	end
	if not hum or hum.Health <= 0 or not seatPart or seatPart.Name ~= "DriverSeat" then
		return
	end
	local model = seatPart.Parent
	if not model or not model:IsA("Model") then
		return
	end
	if model:GetAttribute("IsVehicle") ~= true or model:GetAttribute("OwnerUserId") ~= player.UserId then
		return
	end
	enterToken += 1
	local token = enterToken
	local seat = seatPart :: BasePart
	task.spawn(function()
		local chassis = model:WaitForChild("Chassis", 5)
		local force = chassis and chassis:WaitForChild("Force", 5)
		local torque = chassis and chassis:WaitForChild("Torque", 5)
		if token ~= enterToken or current ~= nil then
			return
		end
		if not (chassis and chassis:IsA("BasePart") and force and force:IsA("VectorForce") and torque and torque:IsA("Torque")) then
			warn("[DriveController] vehicle is missing Chassis/Force/Torque", model:GetFullName())
			return
		end
		-- a vehicle still arriving (a first spawn just after joining) can show its seat before
		-- all its wheel mounts: wait for as many as the server built
		local ch = chassis :: BasePart
		local want = expectedMounts(model)
		local t0 = os.clock()
		while countMounts(ch) < want and os.clock() - t0 < MOUNT_WAIT do
			task.wait()
			local h = humanoid
			if token ~= enterToken or current ~= nil or not h or h.SeatPart ~= seat or h.Health <= 0 then
				return
			end
		end
		local h = humanoid
		if token ~= enterToken or current ~= nil or not h or h.SeatPart ~= seat or h.Health <= 0 then
			return
		end
		if countMounts(ch) < 2 then
			-- still short: start as soon as a mount arrives (the seat alone never re-runs this)
			warn("[DriveController] vehicle has no wheel mounts yet", model:GetFullName())
			clearMountRetry()
			mountRetry = ch.ChildAdded:Connect(function(d: Instance)
				local hh = humanoid
				if d:IsA("Attachment") and string.sub(d.Name, 1, 6) == "Mount_" and current == nil and hh and hh.SeatPart == seat then
					evaluate() -- clears this watcher first
				end
			end)
			return
		end
		start(model, seat, ch, force :: VectorForce, torque :: Torque)
	end)
end

local charConns: { RBXScriptConnection } = {}

-- The race "Reenter" prompt (on a parked race car's DriverSeat) replicates to every client, but
-- only the owner may use it. Hide it everywhere else: the server sets MaxActivationDistance once
-- at build and only toggles Enabled afterwards, so the local 0 sticks.
local function hideForeignPrompt(d: Instance)
	if not d:IsA("ProximityPrompt") or d.Name ~= "Reenter" then
		return
	end
	local seat = d.Parent
	local model = seat and seat.Parent
	if model and model:GetAttribute("OwnerUserId") ~= player.UserId then
		d.MaxActivationDistance = 0
	end
end

local function watchPrompts()
	-- a timeout keeps the 5 s "Infinite yield" warning quiet while the server boots
	local folder = workspace:WaitForChild("Vehicles", math.huge) :: Instance
	for _, d in folder:GetDescendants() do
		hideForeignPrompt(d)
	end
	folder.DescendantAdded:Connect(hideForeignPrompt)
end

local function bindCharacter(char: Model?)
	for _, c in charConns do
		c:Disconnect()
	end
	table.clear(charConns)
	clearMountRetry()
	stop()
	humanoid = nil
	enterToken += 1
	if not char then
		return
	end
	task.spawn(function()
		local hum = char:WaitForChild("Humanoid", 10)
		if not hum or not hum:IsA("Humanoid") or player.Character ~= char then
			return
		end
		humanoid = hum
		table.insert(charConns, hum:GetPropertyChangedSignal("SeatPart"):Connect(evaluate))
		table.insert(charConns, hum.Seated:Connect(function()
			evaluate()
		end))
		table.insert(charConns, hum.Died:Connect(function()
			stop()
		end))
		evaluate()
	end)
end

------------------------------------------------------------------------------------------------
-- Public API

local initialised = false

function DriveController.init()
	if initialised then
		return
	end
	initialised = true
	DriveInput.init()
	VehicleFX.init()
	local level = validLevel(player:GetAttribute("Assists"))
	if level then
		assistLevel = level
	end
	local function applySavedCamera()
		local cam = player:GetAttribute("Camera")
		if pendingCamera then
			-- an echo of an older C press must not undo the newer choice
			if cam == pendingCamera then
				pendingCamera = nil
			end
			return
		end
		if type(cam) == "string" then
			DriveCamera.setMode(cam)
			settingsTable.camera = DriveCamera.mode()
		end
	end
	applySavedCamera()
	player:GetAttributeChangedSignal("Camera"):Connect(applySavedCamera) -- the profile can load after init
	syncSettings()
	task.spawn(watchPrompts)
	player.CharacterAdded:Connect(bindCharacter)
	player.CharacterRemoving:Connect(function()
		bindCharacter(nil)
	end)
	Players.PlayerAdded:Connect(function(p: Player)
		p.CharacterAdded:Connect(function()
			if current then
				refreshFilter()
			end
		end)
	end)
	for _, p in Players:GetPlayers() do
		if p ~= player then
			p.CharacterAdded:Connect(function()
				if current then
					refreshFilter()
				end
			end)
		end
	end
	if player.Character then
		bindCharacter(player.Character)
	end
end

function DriveController.active(): boolean
	return current ~= nil
end

function DriveController.vehicle(): Model?
	local s = current
	return if s then s.model else nil
end

function DriveController.spec(): VehicleSpecs.Spec?
	local s = current
	return if s then s.spec else nil
end

function DriveController.telemetry(): VehiclePhysics.Telemetry?
	return getTelemetry()
end

function DriveController.settings(): { assists: string, gearbox: string, camera: string }
	settingsTable.camera = DriveCamera.mode()
	return settingsTable
end

-- Put the car back on the road (R / D-pad down / RESET). The client owns the chassis, so the
-- pivot replicates; the server guard accepts it because the target is on the track.
function DriveController.reset()
	local s = current
	if not s then
		return
	end
	if s.hold then
		-- held on the race grid (a reset would be a jump start) or in the pit box for a stop
		DriveInput.toast(if s.model:GetAttribute("PitState") == "Service"
			then "Reset is off during a pit stop"
			else "Reset is off on the grid")
		return
	end
	local now = os.clock()
	local remaining = RESET_COOLDOWN - (now - lastReset)
	if remaining > 0 then
		DriveInput.toast(string.format("Reset ready in %d s", math.ceil(remaining)))
		return
	end
	if not s.chassis.Parent or s.chassis.Anchored then
		return
	end
	lastReset = now
	local target = resetTarget(s)
	zeroForces(s)
	s.model:PivotTo(target)
	s.chassis.AssemblyLinearVelocity = Vector3.zero
	s.chassis.AssemblyAngularVelocity = Vector3.zero
	s.lastPos = s.chassis.Position
	s.sim:reset()
end

return DriveController
