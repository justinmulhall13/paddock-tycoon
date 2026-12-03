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
--   DriveController.flying(): boolean -- its flight is on (the Flying attribute)
--   DriveController.telemetry(): VehiclePhysics.Telemetry?
--   DriveController.Changed: RBXScriptSignal -- (model?) on enter / exit
--   DriveController.settings(): { assists: string, gearbox: string, camera: string }
--   DriveController.reset() -- same as R
--   DriveController.canExit(): (boolean, string?) -- E / X / GET OUT would get out now (else why not)
--
-- Getting out (E on every vehicle, X too, hold B or the touch GET OUT / GET OFF button): never in a
-- race before the flag (QUIT RACE is the way out of a race; the server refuses it too), and never
-- while flying (E and Q climb and dive then: land first).
--
-- The helicopter (Vehicles heli, VehiclePhysics heliStep): F / FLY starts the rotors, LAND stops
-- them (in the air it then lands itself). With the rotors on, E climbs and Q descends (the rotors
-- spool up on the pad first); W / S fly forward and back, A / D turn. Getting out waits until it
-- stands on its skids with the rotors off (`airborne` tracks the skids from the telemetry); R sets
-- it upright where it is (it never goes back to a track).
--
-- Free roam on Emberfrost Island (model attribute Mode "Roam", island spec §6.4 to §6.7):
--   * R / D-pad down / RESET / flip recovery: the nearest road within ROAM_ROAD_REACH, on its
--     surface (RoadPath.surfaceY) at the car's own side of the centreline, facing whichever way
--     along the road is closer to the car's heading; with no road that near, the nearest pad
--     (all pads are depots) at top + ROAM_PAD_LIFT; with no pad within ROAM_PAD_REACH either, the
--     player's gate bay. In the hub (the promenades, off the plots) the nearest paddock road
--     (Config/World PaddockRoad) takes the car, on its right-hand lane. An Aero-Formula over land
--     and far from any road is just set upright. A reset that moves the car more than
--     Island.Streaming.farReset asks the server to stream the target in first (the car holds on
--     its brakes meanwhile).
--   * Flight ceiling: Island.FLIGHT_CEILING everywhere (plots included) once the island is ready
--     and the player is not in a Grand Prix; else World.FLIGHT_CEILING. Checked at 10 Hz.
--   * Safety net (10 Hz, once IslandShape.ready()): every wheel cast missing and the chassis under
--     the island ground (a streaming hole) lifts the car to the ground or the nearest road
--     (RoadPath.nearest within NET_ROAD_REACH), whichever is higher, plus its rest height. It
--     keeps its speed, so the sim is resynced to it (Sim.resync: the wheels rolling, the gear for
--     the road speed), not reset to first gear with the wheels stopped.
--   * Flight zone: the flyers ease to a stop 20 studs inside Island.FLIGHT_HALF (VehiclePhysics
--     edge); the server's clamp past it is the backstop.
--   * Streaming: over STREAM_AHEAD_SPEED the client asks for the world ahead of the car itself
--     (RequestStreamAroundAsync, one request at a time, at most every STREAM_AHEAD_EVERY). While
--     Roblox pauses the player's physics for the world to load (GameplayPaused) no force is
--     written and the sim is not stepped; on resume it is resynced to the car's real velocity.
-- Hill-hold (every mode, ground vehicles): a car stopped on a slope with no throttle holds on its
-- brakes through input.hold. A brake held since the car was moving keeps the hold (no reverse);
-- a fresh press at a standstill goes through, so VehiclePhysics selects reverse as it always has.
-- With the manual gearbox in neutral or reverse the driver's choice wins and nothing holds.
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
local Format = require(Shared.Util.Format)

local DriveInput = require(script.Parent.DriveInput)
local DriveCamera = require(script.Parent.DriveCamera)
local VehicleFX = require(script.Parent.VehicleFX)
local DevAutopilot = require(script.Parent.DevAutopilot) -- Studio-only test driver

-- Emberfrost Island modules, loaded on first use by a Roam car. Protected: a missing or broken
-- island module leaves plot and race driving untouched (the Roam rules then fall back to the
-- plain ones: World.FLIGHT_CEILING and an upright reset in place).
type IslandMods = { config: any, shape: any, roads: any }
local islandMods: IslandMods? = nil
local islandTried = false
local function island(): IslandMods?
	if not islandTried then
		islandTried = true
		local ok, res = pcall(function(): IslandMods
			local folder = Shared:FindFirstChild("Island")
			local configFolder = Shared:FindFirstChild("Config")
			local config = configFolder and configFolder:FindFirstChild("Island")
			local shape = folder and folder:FindFirstChild("IslandShape")
			local roads = folder and folder:FindFirstChild("RoadPath")
			assert(config and shape and roads, "the island modules are missing")
			return {
				config = require(config :: ModuleScript) :: any,
				shape = require(shape :: ModuleScript) :: any,
				roads = require(roads :: ModuleScript) :: any,
			}
		end)
		if ok then
			islandMods = res
		else
			warn("[DriveController] island modules unavailable:", res)
		end
	end
	return islandMods
end

-- The flight ceiling (absolute Y): one ceiling everywhere (Island.FLIGHT_CEILING) while free roam
-- is open to this player, the server's rule (VehicleService guardCar); World.FLIGHT_CEILING in a
-- race, while entered in the Grand Prix (until let go at the leaderboards past the flag:
-- RaceFinished, as Races.held), or before the island is ready.
local function flightCeiling(model: Model): number
	local entry = Players.LocalPlayer:GetAttribute("RaceEntered")
	local held = entry ~= nil and Players.LocalPlayer:GetAttribute("RaceFinished") ~= entry
	if model:GetAttribute("Mode") == "Race" or held then
		return World.FLIGHT_CEILING
	end
	if workspace:GetAttribute("IslandReady") ~= true then
		return World.FLIGHT_CEILING
	end
	local m = island()
	return if m then m.config.FLIGHT_CEILING else World.FLIGHT_CEILING
end

-- Over the Grand Prix circuit (outside a race) the flying vehicles fly but never land or drive
-- (owner, 2026-11-24): a floor CIRCUIT_FLOOR studs over the surface that the flight model eases
-- to a stop on, wherever the circuit zone (CircuitPath.contains, at surface height, plus
-- CIRCUIT_FLOOR_MARGIN) is under the vehicle. -math.huge elsewhere.
local CIRCUIT_FLOOR = 12 -- studs over the circuit surface (the fences are 9)
local CIRCUIT_FLOOR_MARGIN = 6 -- studs past the circuit zone (the server's CIRCUIT_KEEP_OUT)
local function overCircuit(pos: Vector3): boolean
	return CircuitPath.contains(Vector3.new(pos.X, CircuitPath.SURFACE_Y, pos.Z), CIRCUIT_FLOOR_MARGIN)
end
-- Over the open sea (free roam) the same floor SEA_FLOOR over the surface: the descent eases to
-- a stop over the water instead of diving in, where the server would pop it back up ("That's the
-- edge of the flying zone"; its clamp, VehicleService flightClamp, stays the backstop). Open sea
-- is the server's overSea test: isWater ground with the water itself, the seabed under it or
-- nothing straight under the vehicle. A deck over the water (the harbour quays, the car bridges,
-- the footbridges) is ground, landed on like any other.
local SEA_FLOOR = 10 -- studs over the sea surface (the server's ROAM_FLIGHT_FLOOR)
local SEA_PROBE = 1500 -- studs searched under the vehicle (the server's AIR_EXIT_PROBE)
local SEA_BARRIERS = 4 -- invisible CarBarrier walls a probe goes on through
local seaParams = RaycastParams.new() -- the wheel casts' filter (refreshFilter), with the water
seaParams.FilterType = Enum.RaycastFilterType.Exclude
seaParams.RespectCanCollide = true
seaParams.CollisionGroup = "Car"
seaParams.IgnoreWater = false
local function openSeaUnder(pos: Vector3, waterY: number): boolean
	local origin = pos
	local reach = SEA_PROBE
	for _ = 1, SEA_BARRIERS do
		local hit = workspace:Raycast(origin, Vector3.new(0, -reach, 0), seaParams)
		if not hit then
			return true
		end
		local inst = hit.Instance
		if not (inst:IsA("BasePart") and inst.CollisionGroup == "CarBarrier") then
			return hit.Material == Enum.Material.Water or hit.Position.Y < waterY + 0.5
		end
		-- (a ray that starts inside a part never hits it: on down through the wall)
		reach -= origin.Y - hit.Position.Y + 0.05
		origin = hit.Position - Vector3.new(0, 0.05, 0)
		if reach <= 0 then
			return true
		end
	end
	return true
end
local function flightFloor(model: Model, pos: Vector3): number
	if model:GetAttribute("Mode") == "Race" then
		return -math.huge
	end
	if overCircuit(pos) then
		return CircuitPath.SURFACE_Y + CIRCUIT_FLOOR
	end
	-- (only once IslandFX has built the coast grids: before that isWater would build them here,
	-- in one frame, a hitch of a second or more on a phone)
	local m = if workspace:GetAttribute("IslandReady") == true then island() else nil
	if m and m.shape.ready() and m.shape.isWater(pos.X, pos.Z) and openSeaUnder(pos, m.config.WATER_Y) then
		return m.config.WATER_Y + SEA_FLOOR
	end
	return -math.huge
end

-- The flight zone's sides (Island.FLIGHT_HALF, VehicleService Roam.rule): a free-roam flyer eases
-- to a stop just inside them (VehiclePhysics edge) instead of flying on until the server's guard
-- moves it back and stops it dead. math.huge (no sides) off free roam or before the island is up.
local function flightEdge(model: Model): number
	if model:GetAttribute("Mode") ~= "Roam" or workspace:GetAttribute("IslandReady") ~= true then
		return math.huge
	end
	local m = island()
	return if m then m.config.FLIGHT_HALF else math.huge
end

local DriveController = {}

local player = Players.LocalPlayer

local RESET_COOLDOWN = 3
local RESET_HEIGHT = 2
local HELI_AIR = 0.5 -- the helicopter is in the air past this height (metres) with no skid down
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
-- Free roam resets (island spec §6.4)
local ROAM_ROAD_REACH = 600 -- studs: the nearest road this close takes the car
local ROAM_PAD_REACH = 3000 -- else the nearest pad this close, else the gate bay
local ROAM_PAD_LIFT = 3 -- studs over the pad top
local ROAM_KERB_CLEAR = 6 -- a reset car stands at least this far inside the kerb edge
local ROAM_FLY_FREE = 150 -- an Aero-Formula this far from any road (over land) resets in place
-- Safety net (island spec §6.7)
local NET_PERIOD = 0.1 -- seconds (10 Hz): the safety net and the flight ceiling
local NET_BELOW = 2 -- the chassis this far under the island ground counts as fallen through
local NET_ROAD_REACH = 40
local NET_LIFT = 0.5 -- extra studs over the rest height, so the wheel casts start above the ground
-- Streaming ahead (Roam): the server's own request (VehicleService streamAhead) sees the car about
-- 0.3 s late and asks at most every 0.75 s, so the client asks too, from where the car really is
local STREAM_AHEAD_SPEED = 60 -- studs/s over the ground
local STREAM_AHEAD_EVERY = 0.3 -- s between requests (one at a time)
local STREAM_AHEAD_TIMEOUT = 2 -- s a request may wait
local STREAM_MIN_RADIUS = 256 -- Island.Streaming.minRadius when the island config is not loaded
-- Hill-hold
local HILL_ON_SPEED = 1 -- studs/s: below this, on a slope, with no throttle, the car holds
local HILL_OFF_SPEED = 6 -- a held car sliding faster than this (a slope too steep to hold) lets go
-- contact normal more than 0.5 % off vertical (rise over run): low enough that an idle car holds on
-- the 1.55 % gate plazas (it crept 60 studs in 40 s at 2 %); a held car lets go under half of it
local HILL_SLOPE = 0.005
local HILL_PEDAL = 0.05 -- pedal travel that counts as pressed
local HILL_HINT_AFTER = 1.5 -- seconds of brake held into a hold before the reverse hint shows
local HILL_AIR_GRACE = 0.3 -- seconds a held car may bounce clear of the ground and stay held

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
	resync: (self: Sim, body: VehiclePhysics.Body) -> (),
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
	heli: boolean, -- the helicopter
	airborne: boolean, -- the helicopter has no skid on the ground (from the last step)
	lastPos: Vector3,
	conns: { RBXScriptConnection },
	roam: boolean, -- Mode "Roam": free roam on Emberfrost Island
	rest: number, -- chassis height over the ground at rest (studs)
	slope: number, -- contact plane tilt from the last step's wheel casts (rise over run)
	hillOn: boolean, -- hill-hold is holding the car
	hillAir: number, -- seconds the held car has had no wheel on the ground
	brakeDown: boolean,
	brakeFresh: boolean, -- the brake press began at a standstill (it may select reverse)
	brakeHeldFor: number, -- seconds the brake has been held into a hill-hold
	netAge: number, -- seconds since the last safety-net check
	ceilAge: number, -- seconds since the flight ceiling was last checked
	resetting: boolean, -- a far reset waits for its target to stream in
	resetToken: number,
	paused: boolean, -- GameplayPaused: Roblox holds the car while the world loads
	streamAt: number, -- os.clock of the last stream-ahead request
	streaming: boolean, -- a stream-ahead request is on its way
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
local hillHinted = false -- the hill-hold reverse hint shows once per play session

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
-- sum of the ground normals the wheel casts found this step (hill-hold's slope)
local normalX, normalY, normalZ = 0, 0, 0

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
	seaParams.FilterDescendantsInstances = list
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
	local n = r.Normal
	if n.Y > 0.45 then -- ground a wheel can stand on (VehiclePhysics' own contact limit)
		normalX += n.X
		normalY += n.Y
		normalZ += n.Z
	end
	h.position = r.Position
	h.normal = n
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

local function readBody(chassis: BasePart)
	body.cframe = chassis.CFrame
	body.com = chassis.AssemblyCenterOfMass
	body.velocity = chassis.AssemblyLinearVelocity
	body.angularVelocity = chassis.AssemblyAngularVelocity
	body.mass = chassis.AssemblyMass
	body.worldGravity = workspace.Gravity
end

-- The car keeps moving through a change the sim did not see (lifted out of a hole, a resume after
-- a streaming pause): fresh tyres and springs, the wheels and the gearbox matched to its speed.
local function resyncSim(s: Session)
	readBody(s.chassis)
	s.sim:resync(body)
end

local function validLevel(v: any): string?
	if v == "Full" or v == "Standard" or v == "Pro" then
		return v
	end
	return nil
end

-- Full assists and bikes always use the automatic box (a bicycle has no gear lever and the
-- motorbike's quickshifter shifts itself; the saved choice stays untouched for the next car).
local function effectiveGearbox(): string
	local s = current
	if assistLevel == "Full" or (s ~= nil and s.spec.kind == "Bike") then
		return "Auto"
	end
	return gearboxChoice
end

-- Whether getting out is allowed right now, and the reason when it is not.
local function canExit(): (boolean, string?)
	local s = current
	if not s then
		return false, nil
	end
	if s.model:GetAttribute("Mode") == "Race" and s.model:GetAttribute("RaceDone") ~= true then
		return false, "Use QUIT RACE to leave the race"
	end
	-- the Aero-Formula and the Sky Shuttle can get out in the air: the server sets them down on
	-- the ground under them first (VehicleService setDownForExit; E climbs there, so Space, gamepad
	-- A or the GET OUT button does it)
	if (s.flying or s.airborne) and not (s.canFly or s.spec.heli ~= nil) then
		return false, "Land first to get out"
	end
	return true, nil
end

local function syncSettings()
	settingsTable.assists = assistLevel
	settingsTable.gearbox = effectiveGearbox()
	settingsTable.camera = DriveCamera.mode()
	local s = current
	DriveInput.setMode(settingsTable.gearbox == "Manual", s ~= nil and s.flying, s ~= nil and s.canFly)
	DriveInput.setExit((canExit()))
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

-- (tx, tz) or its reverse, whichever is closer to the heading `look`.
local function alongHeading(tx: number, tz: number, look: Vector3): Vector3
	if tx * look.X + tz * look.Z < 0 then
		return Vector3.new(-tx, 0, -tz)
	end
	return Vector3.new(tx, 0, tz)
end

local function inHubBox(m: IslandMods, x: number, z: number): boolean
	local hub = m.config.Hub
	return math.abs(x) < hub.resetHalfX and math.abs(z) < hub.resetHalfZ
end

-- The island road nearest the car within `reach` (horizontal), ranked by the 3D distance to its
-- surface so a car on a road under an overpass stays on its own road. Returns the reset frame on
-- the car's own side of the centreline (at least ROAM_KERB_CLEAR inside the kerb), facing the
-- way along the road closer to the car's heading, and the horizontal distance (math.huge: none).
local function roadReset(m: IslandMods, pos: Vector3, look: Vector3, reach: number): (CFrame?, number)
	local roads = m.roads
	local best: any = nil
	local bestS, bestQ, bestD, bestScore = 0, 0, math.huge, math.huge
	for _, id in roads.piecesNear(pos.X, pos.Z, reach) do
		local p, st, d, y, _, _, q = roads.pieceNearest(id, pos.X, pos.Z)
		if p and d <= reach then
			local dy = pos.Y - y
			local score = d * d + dy * dy
			if score < bestScore then
				best, bestS, bestQ, bestD, bestScore = p, st, q, d, score
			end
		end
	end
	if best == nil then
		return nil, math.huge
	end
	local inner = math.max(0, roads.halfAt(best, bestS) - ROAM_KERB_CLEAR)
	local q = math.clamp(bestQ, -inner, inner)
	local cx, _, cz, tx, tz = roads.eval(best, bestS)
	local x, z = cx - tz * q, cz + tx * q -- the left normal is (-tz, tx)
	if inHubBox(m, x, z) then
		return nil, math.huge -- the hub's own rule (hubReset) covers the hub box
	end
	local y = roads.surfaceY(best, bestS, q) + RESET_HEIGHT
	return uprightAt(Vector3.new(x, y, z), alongHeading(tx, tz, look)), bestD
end

-- The nearest depot pad within ROAM_PAD_REACH, its top + ROAM_PAD_LIFT, keeping the heading.
local function padReset(m: IslandMods, pos: Vector3, look: Vector3): CFrame?
	local best: any = nil
	local bestD = ROAM_PAD_REACH * ROAM_PAD_REACH
	for _, pad in m.config.Pads do
		if pad.depot then
			local dx, dz = pad.x - pos.X, pad.z - pos.Z
			local d = dx * dx + dz * dz
			if d <= bestD then
				best, bestD = pad, d
			end
		end
	end
	if best == nil then
		return nil
	end
	return uprightAt(Vector3.new(best.x, best.y + ROAM_PAD_LIFT, best.z), look)
end

-- The player's gate bay: the gate of their plot (middle plots and no plot: West Gate first), the
-- first bay with no other vehicle within 20 studs, trying the other gate when every bay is taken.
local function gateReset(s: Session, m: IslandMods): CFrame
	local gates = m.config.Gates
	local idx = player:GetAttribute("PlotIndex")
	local own = if type(idx) == "number" then m.shape.gateForPlot(idx) else nil
	local order: { number } = {}
	if type(own) == "number" and gates[own] then
		table.insert(order, own)
	end
	for g = 1, #gates do
		if g ~= own then
			table.insert(order, g)
		end
	end
	local others: { Vector3 } = {}
	local folder = workspace:FindFirstChild("Vehicles")
	if folder then
		for _, v in folder:GetChildren() do
			if v ~= s.model and v:IsA("Model") then
				table.insert(others, v:GetPivot().Position)
			end
		end
	end
	local function frameAt(g: number, b: number): CFrame
		local x, y, z, heading = m.shape.gateBay(g, b)
		local h = math.rad(heading)
		return uprightAt(Vector3.new(x, y + RESET_HEIGHT, z), Vector3.new(math.cos(h), 0, math.sin(h)))
	end
	for _, g in order do
		for b = 1, #gates[g].bayZ do
			local cf = frameAt(g, b)
			local free = true
			for _, o in others do
				local dx, dz = o.X - cf.Position.X, o.Z - cf.Position.Z
				if dx * dx + dz * dz < 400 then
					free = false
					break
				end
			end
			if free then
				return cf
			end
		end
	end
	return frameAt(order[1] or 1, 1)
end

-- In the hub: the nearest paddock road point, the right-hand lane's centre (driving on the right),
-- facing along the road the way closer to the heading. VehicleService's Roam.hubTarget, the
-- server's own reset there, is the same rule.
local function hubReset(m: IslandMods, pos: Vector3, look: Vector3): CFrame
	local road = World.PaddockRoad
	local zc = (if pos.Z < 0 then -1 else 1) * road.z
	local kx = m.config.Gates[1].kerbX - road.lane
	local px = math.clamp(pos.X, -kx, kx)
	local dx = if look.X < 0 then -1 else 1
	local B = m.config.CarBridges
	local ax = math.abs(px)
	local y = road.y
	if ax > B.xGate then
		local g = m.config.Gates[1]
		y = g.yQuay + (g.yKerb - g.yQuay) * math.clamp((ax - g.quayX) / (g.kerbX - g.quayX), 0, 1)
	elseif ax > B.xHub then
		y = B.yHub + (B.yGate - B.yHub) * (ax - B.xHub) / (B.xGate - B.xHub)
	end
	return uprightAt(Vector3.new(px, y + RESET_HEIGHT, zc + dx * road.lane / 2), Vector3.new(dx, 0, 0))
end

-- Roam reset (island spec §6.4): in the hub, the paddock road (hubReset); the nearest road within ROAM_ROAD_REACH; else the nearest pad
-- within ROAM_PAD_REACH; else the gate bay. An Aero-Formula over land and more than ROAM_FLY_FREE
-- from any road is set upright where it is (it can take off from anywhere).
local function roamTarget(s: Session, m: IslandMods, pos: Vector3, look: Vector3): CFrame
	if inHubBox(m, pos.X, pos.Z) then
		return hubReset(m, pos, look)
	end
	local road, dist = roadReset(m, pos, look, ROAM_ROAD_REACH)
	if s.canFly and dist > ROAM_FLY_FREE and m.shape.ready() and not m.shape.isWater(pos.X, pos.Z) then
		local ground = m.shape.height(pos.X, pos.Z)
		return uprightAt(Vector3.new(pos.X, math.max(pos.Y, ground) + RESET_HEIGHT, pos.Z), look)
	end
	if road then
		return road
	end
	return padReset(m, pos, look) or gateReset(s, m)
end

-- Where R puts the car: 2 studs above the nearest road point, facing the direction of travel.
local function resetTarget(s: Session): CFrame
	local cf = s.chassis.CFrame
	local pos = s.model:GetPivot().Position
	if s.flying or s.heli then
		-- (the helicopter lands anywhere and has no track: upright where it is)
		return uprightAt(pos + Vector3.new(0, RESET_HEIGHT, 0), cf.LookVector)
	end
	if s.roam then
		local m = island()
		if m then
			local ok, target = pcall(roamTarget, s, m, pos, cf.LookVector)
			if ok then
				return target
			end
			warn("[DriveController] Roam reset failed:", target)
		end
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

-- Hill-hold (island spec §6.7, every mode, ground vehicles): stopped on a slope with no throttle,
-- the car holds on its brakes (input.hold: full brakes, drive cut). A brake held since the car was
-- moving keeps the hold, so the car never drops into reverse by itself; a fresh press at a
-- standstill lets go, and VehiclePhysics selects reverse after 0.3 s as on flat ground. The
-- manual gearbox in neutral or reverse is left alone (a hold would put it back in first).
local function hillHold(s: Session, dt: number, input: VehiclePhysics.Input, speed: number): boolean
	local tel = s.sim.telemetry
	local brakeDown = input.brake > HILL_PEDAL
	if brakeDown and not s.brakeDown then
		s.brakeFresh = math.abs(speed) < HILL_ON_SPEED
	end
	s.brakeDown = brakeDown
	local gearOk = effectiveGearbox() == "Auto" or tel.gear >= 1
	local pedals = not s.flying and gearOk and input.throttle <= HILL_PEDAL and not (brakeDown and s.brakeFresh)
	local grounded = tel.grounded
	local want: boolean
	if s.hillOn then
		-- held: keeps holding through a bounce (a moment with no wheel on the ground) and a slow slide
		s.hillAir = if grounded == 0 then s.hillAir + dt else 0
		want = pedals
			and math.abs(speed) < HILL_OFF_SPEED
			and s.hillAir <= HILL_AIR_GRACE
			and (grounded == 0 or s.slope > HILL_SLOPE * 0.5)
	else
		s.hillAir = 0
		want = pedals and math.abs(speed) < HILL_ON_SPEED and grounded >= 2 and s.slope > HILL_SLOPE
	end
	s.hillOn = want
	if want and brakeDown then
		s.brakeHeldFor += dt
		if s.brakeHeldFor > HILL_HINT_AFTER and not hillHinted then
			hillHinted = true
			DriveInput.toast("Hill hold is on. Let go of the brake and press it again to reverse.")
		end
	else
		s.brakeHeldFor = 0
	end
	return want
end

-- Safety net (island spec §6.7, Roam, 10 Hz once IslandShape is ready): every wheel cast missed
-- and the chassis is under the island ground (a streaming hole, or a fall through a seam). The car
-- goes up to the ground or the nearest road within NET_ROAD_REACH, whichever is higher, plus its
-- rest height, with its vertical velocity zeroed.
local function safetyNet(s: Session)
	local m = island()
	if not m or not m.shape.ready() then
		return
	end
	local chassis = s.chassis
	local p = chassis.Position
	local ok, lift = pcall(function(): number?
		local ground = m.shape.height(p.X, p.Z)
		if p.Y >= ground - NET_BELOW then
			return nil
		end
		local top = ground
		local path, _, _, roadY = m.roads.nearest(p.X, p.Z, NET_ROAD_REACH)
		if path then
			top = math.max(top, roadY)
		end
		return top + s.rest + NET_LIFT - p.Y
	end)
	if not ok then
		warn("[DriveController] safety net failed:", lift)
		return
	end
	if lift == nil or lift <= 0 then
		return
	end
	s.model:PivotTo(s.model:GetPivot() + Vector3.new(0, lift, 0))
	local v = chassis.AssemblyLinearVelocity
	chassis.AssemblyLinearVelocity = Vector3.new(v.X, 0, v.Z)
	s.lastPos = chassis.Position
	-- it keeps its speed: the wheels and the gearbox follow it (reset() left it in first with the
	-- wheels stopped, dragged down on the limiter: a Motorbike stuck in first for 3 s)
	resyncSim(s)
end

-- Free roam at speed: ask for the world ahead of the car, from where it really is (the server's
-- request runs on its view of the car, about 0.3 s behind), far enough ahead to cover the
-- high-priority streaming radius with half a second to spare.
local function streamAhead(s: Session, pos: Vector3, vel: Vector3)
	if s.streaming or not workspace.StreamingEnabled then
		return
	end
	local flat = Vector3.new(vel.X, 0, vel.Z)
	local speed = flat.Magnitude
	if speed < STREAM_AHEAD_SPEED then
		return
	end
	local now = os.clock()
	if now - s.streamAt < STREAM_AHEAD_EVERY then
		return
	end
	s.streamAt = now
	s.streaming = true
	local m = island()
	local radius = if m then m.config.Streaming.minRadius else STREAM_MIN_RADIUS
	local at = pos + flat * math.clamp(radius / speed + 0.5, 1.5, 3)
	task.spawn(function()
		pcall(function()
			player:RequestStreamAroundAsync(at, STREAM_AHEAD_TIMEOUT)
		end)
		s.streaming = false
	end)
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
	-- Roblox holds the car while the world around it loads: no force builds up meanwhile, and the
	-- sim (wheel spin, gear, traction control) is not stepped against a car that is not moving
	if player.GameplayPaused then
		if not s.paused then
			s.paused = true
			zeroForces(s)
		end
		return
	end
	if s.paused then
		s.paused = false
		s.lastPos = chassis.Position
		resyncSim(s)
	end
	cacheAge += dt
	if cacheAge > 2 then
		cacheAge = 0
		table.clear(gripCache)
		table.clear(dragCache)
	end

	local cf = chassis.CFrame
	readBody(chassis)
	-- teleported (server reset, door bounce): start the tyres and springs fresh; a car moved while
	-- it keeps its speed gets its wheels and gear matched to it (every server move stops the car)
	local moved = (cf.Position - s.lastPos).Magnitude
	s.lastPos = cf.Position
	if moved > 40 + body.velocity.Magnitude * dt * 3 then
		if body.velocity.Magnitude > SETTLE_SPEED then
			s.sim:resync(body)
		else
			s.sim:reset()
		end
	end

	local speed = body.velocity:Dot(cf.LookVector)
	settleAge += dt
	if settleAge >= SETTLE_PERIOD then
		settleAge = 0
		-- (not the helicopter: its skids hold it at its rest height, and a reset would stop its rotor)
		if not s.flying and not s.heli and body.velocity.Magnitude < SETTLE_SPEED then
			settle(s)
		end
	end
	local input = DriveInput.read(dt, speed, assistLevel, s.flying)
	input.hold = s.hold
	if DevAutopilot.active() and not s.flying and not s.heli then
		DevAutopilot.drive(input, cf, speed, s.vehicle.id, body.velocity)
	end
	-- the race grid / pit box hold, a far reset waiting for its target, or hill-hold
	local hill = hillHold(s, dt, input, speed)
	input.hold = s.hold or s.resetting or hill

	-- Grand Prix tyres: the grip left on worn tyres and the pit-lane limit (RaceService sets both)
	local tyreGrip = s.model:GetAttribute("TyreGrip")
	s.sim:setGripScale(if type(tyreGrip) == "number" then tyreGrip else 1)
	local limitAttr = s.model:GetAttribute("PitLimit")
	local pitLimit = if type(limitAttr) == "number" and limitAttr > 0 then limitAttr else PIT_LIMIT

	-- pit limiter: the lane between the limit lines is straight along x at PIT.laneZ
	local p = cf.Position
	local pit = not s.flying
		and not s.heli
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
	normalX, normalY, normalZ = 0, 0, 0
	local ok, f, t = pcall(s.sim.step, s.sim, dt, input, body, cast)
	s.slope = if normalY > 1e-3 then math.sqrt(normalX * normalX + normalZ * normalZ) / normalY else 0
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
		-- (a fresh start: stopped, so reset()'s first gear and still wheels match the car)
		zeroForces(s)
		chassis.AssemblyLinearVelocity = Vector3.zero
		chassis.AssemblyAngularVelocity = Vector3.zero
		s.sim:reset()
		return
	end
	s.force.Force = force
	s.torque.Torque = torque

	if s.heli then
		-- off its skids or back on them: the exit (E, GET OUT) follows
		local tel = s.sim.telemetry
		local air = tel.grounded == 0 and tel.altitude > HELI_AIR
		if air ~= s.airborne then
			s.airborne = air
			syncSettings()
		end
	end

	if s.canFly then
		s.ceilAge += dt
		if s.ceilAge >= NET_PERIOD then
			s.ceilAge = 0
			-- VehiclePhysics reads its ceiling field every step (a lower one clamps the hold altitude)
			local sd = s.sim :: any
			sd.ceiling = flightCeiling(s.model)
			sd.floor = flightFloor(s.model, cf.Position)
			sd.edge = flightEdge(s.model)
		end
	end
	if s.roam then
		streamAhead(s, cf.Position, body.velocity)
	end
	if s.roam and not s.flying then
		s.netAge += dt
		if s.netAge >= NET_PERIOD then
			s.netAge = 0
			if s.sim.telemetry.grounded == 0 then
				safetyNet(s)
			end
		end
	end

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
	local ok, why = canExit()
	if not ok then
		if why then
			DriveInput.toast(why)
		end
		return
	end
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
	-- (the server refuses it too)
	if s.flying and s.model:GetAttribute("Mode") ~= "Race" and overCircuit(s.chassis.Position) then
		DriveInput.toast("You can't land on the Grand Prix circuit")
		return
	end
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
	local roam = model:GetAttribute("Mode") == "Roam"
	local ceiling = flightCeiling(model)
	local opts = { assists = assistLevel, gearbox = effectiveGearbox(), flightCeiling = ceiling }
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
		heli = spec.heli ~= nil,
		airborne = false,
		lastPos = chassis.Position,
		conns = {},
		roam = roam,
		rest = math.max(0.3, spec.cogHeight / VehicleSpecs.METERS_PER_STUD),
		slope = 0,
		hillOn = false,
		hillAir = 0,
		brakeDown = false,
		brakeFresh = false,
		brakeHeldFor = 0,
		netAge = 0,
		ceilAge = 0,
		resetting = false,
		resetToken = 0,
		paused = false,
		streamAt = -math.huge,
		streaming = false,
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
	-- a car turns into a Roam car when it leaves its owner's plot (and back into a Plot car when it
	-- comes home): the Roam rules follow the model's Mode
	table.insert(
		s.conns,
		model:GetAttributeChangedSignal("Mode"):Connect(function()
			s.roam = model:GetAttribute("Mode") == "Roam"
			if current == s then
				syncSettings()
			end
		end)
	)
	-- RaceService stamps RaceDone at the flag: from then on the driver may get out
	table.insert(
		s.conns,
		model:GetAttributeChangedSignal("RaceDone"):Connect(function()
			if current == s then
				syncSettings()
			end
		end)
	)
	-- the server guard stamps ResetAt when it moves the car back: drop stale wheel/tyre state
	table.insert(
		s.conns,
		model:GetAttributeChangedSignal("ResetAt"):Connect(function()
			-- the server's move wins over a far reset still waiting for its target to stream in
			s.resetToken += 1
			s.resetting = false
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
		bike = spec.kind == "Bike", -- gas / brake / steer only; VehiclePhysics shifts a bike itself
		pedal = spec.kind == "Bike" and spec.engine.rider == true, -- a bicycle: PEDAL on the gas button
		heli = spec.heli ~= nil, -- CLIMB / DESCEND on the touch buttons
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
	-- streaming holds the player's own physics while the area around them loads: in the output,
	-- with the vehicle and its speed, so a "rubber banding" report can be matched to a pause
	-- (onStep holds the forces and resyncs the sim on resume)
	player:GetPropertyChangedSignal("GameplayPaused"):Connect(function()
		local s = current
		local speed = if s then s.chassis.AssemblyLinearVelocity.Magnitude else 0
		print(("[DriveController] gameplay %s (%s at %.0f studs/s%s)"):format(
			if player.GameplayPaused then "paused while the world loads" else "resumed",
			if s then s.vehicle.id else "on foot",
			speed,
			if s and s.flying then ", flying" else ""
		))
	end)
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

-- Its flight is on (the Flying attribute, what the keys act on: DriveInput's flying mode). The
-- helicopter's telemetry says flying while it is still in the air with its rotors off.
function DriveController.flying(): boolean
	local s = current
	return s ~= nil and s.flying
end

-- The vehicle in use can take off (the Aero-Formula; not the helicopter, whose rotors are its engine).
function DriveController.canFly(): boolean
	local s = current
	return s ~= nil and s.canFly
end

function DriveController.telemetry(): VehiclePhysics.Telemetry?
	return getTelemetry()
end

function DriveController.canExit(): (boolean, string?)
	return canExit()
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
		DriveInput.toast("Reset ready in " .. Format.seconds(remaining))
		return
	end
	if not s.chassis.Parent or s.chassis.Anchored then
		return
	end
	if s.resetting then
		return -- a far reset is already on its way
	end
	lastReset = now
	local target = resetTarget(s)
	local function place()
		zeroForces(s)
		s.model:PivotTo(target)
		s.chassis.AssemblyLinearVelocity = Vector3.zero
		s.chassis.AssemblyAngularVelocity = Vector3.zero
		s.lastPos = s.chassis.Position
		s.sim:reset()
	end
	local m = if s.roam then island() else nil
	local far = if m then m.config.Streaming.farReset else math.huge
	if (target.Position - s.chassis.Position).Magnitude <= far then
		place()
		return
	end
	-- a far Roam reset (island spec §6.4): stream the target in first so the car never lands on
	-- ground that is not there yet; the car holds on its brakes meanwhile
	s.resetting = true
	s.resetToken += 1
	local token = s.resetToken
	DriveInput.toast("Resetting the car. One moment.")
	local timeout = if m then m.config.Streaming.requestTimeout else 6
	task.spawn(function()
		pcall(function()
			player:RequestStreamAroundAsync(target.Position, timeout)
		end)
		if current ~= s or s.resetToken ~= token then
			return -- the car is gone, or the server moved it meanwhile
		end
		s.resetting = false
		if s.chassis.Parent and not s.chassis.Anchored then
			place()
		end
	end)
end

return DriveController
