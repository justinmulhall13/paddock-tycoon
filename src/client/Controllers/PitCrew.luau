--!strict
-- Pit crews for Grand Prix stops: six little mechanics per team garage, in team overalls and
-- helmets. They wait in the garage, run out to the box when one of their cars comes down the pit
-- lane (State "Ready"), and on a stop (State "Service") work the timeline in Config/Tyres: the
-- jack goes under the car, the wheel guns go on, the old wheels come off and the new ones go on,
-- the car comes down and the lollipop goes up. Then they walk back in with the old wheels.
--
-- The car pulls out of its box forward and across to the fast lane, so nobody stands ahead of it
-- on that side: the front jack man and the lollipop man wait on the garage side, the fast-lane
-- wheel men wait further out, and anyone crossing to the other side of the car goes round its
-- tail. At the release the fast-lane wheel men walk back round the tail at once; everyone else
-- holds until the car has gone.
--
-- Server/PitService publishes each crew's state under ReplicatedStorage.PitStops (one
-- Configuration per team). Every client draws and animates the crews itself: client-only anchored
-- parts in workspace.PitCrews, nothing collides, is queried or touched. While a wheel is off, the
-- car's own wheel is hidden locally (LocalTransparencyModifier) and a loose wheel is drawn in the
-- mechanic's hands. A player's car is lifted on the jack by the server; an AI rival's ghost car by
-- GhostCars. Crews are built only while the camera is near their garage, hold still when it is far
-- away, and are not redrawn at all once they are standing in the garage with nothing to do.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Circuit = require(Shared.Config.Circuit)
local Teams = require(Shared.Config.Teams)
local Tyres = require(Shared.Config.Tyres)
local Vehicles = require(Shared.Config.Vehicles)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local PitLane = require(Shared.Track.PitLane)

local PitCrew = {}

local FOLDER_NAME = "PitCrews"
local STOPS_NAME = "PitStops"
local BUILD_RANGE = 480 -- studs from the camera to a garage before its crew is built
local DROP_RANGE = 620 -- ... and dropped again past this
local ANIMATE_RANGE = 360 -- crews further away than this hold still
local RUN = 17 -- studs/s out to the box
local WALK = 10 -- studs/s back into the garage
local TURN = 9 -- 1/s heading follow
local ARRIVED = 0.35 -- studs from the target that count as there
local SIDESTEP = 1.5 -- a move shorter than this is a step: he keeps facing the way he will stand
local PUT_DOWN = 0.35 -- seconds to put a wheel down or pick one up
local JACK_OUT = 0.2 -- seconds to pull the jack out once the car is down
local HOLD_MAX = 3 -- seconds after a release before the crew walk in whatever the car did
local SETTLE = 1 -- seconds a crew stands in its garage before it is no longer redrawn
local LANE_Y = Circuit.Pit.surfaceY + 0.1 -- the crew's ground: level with the top of the lane lines
local FLOOR_Y = Circuit.SURFACE_Y
local STUDS_PER_METER = 1 / VehicleSpecs.METERS_PER_STUD
local HIDDEN_AWAY = CFrame.new(0, -200, 0)

-- the body (studs): a mechanic a little over five studs tall, built from blocks
local THIGH = Vector3.new(0.78, 1.06, 0.78)
local THIGH_TOP = 0.12 -- thigh top above the hip joint (hidden inside the torso)
local THIGH_LEN = 0.94 -- hip joint to knee joint
local SHIN = Vector3.new(0.72, 0.78, 0.72)
local SHIN_TOP = 0.06 -- shin top above the knee joint (inside the thigh)
local SHIN_LEN = 0.94 -- knee joint to ankle; the shin ends inside the boot, short of the ankle
local ANKLE = 0.03 -- ankle above the sole
local SOLE_CLEAR = 0.02 -- the lowest point of the legs sits this far above the ground
local KNEEL_FRONT = 1.18 -- down on one knee: the front thigh forward and its knee bent this far (rad)
local KNEEL_KNEE = 1.86 -- ... the back thigh straight down, its knee bent this far
local KNEEL_TOES = -1.4 -- ... and its boot pitched up onto the toes
local HIP_X = 0.48
local TORSO = Vector3.new(1.9, 2.0, 1.0)
local BELT = Vector3.new(2.0, 0.32, 1.1)
local ARM = Vector3.new(0.58, 1.9, 0.58)
local ARM_TOP = 0.25 -- arm top above the shoulder joint
local SHOULDER = Vector3.new(TORSO.X / 2 + ARM.X / 2 + 0.03, TORSO.Y - 0.3, 0)
local GLOVE = Vector3.new(0.68, 0.42, 0.68)
local BOOT = Vector3.new(0.9, 0.46, 1.08)
local HELMET = 1.4 -- diameter
local NECK = TORSO.Y + HELMET / 2 + 0.02
local VISOR = Vector3.new(1.0, 0.42, 0.34)
local GUN = Vector3.new(0.42, 0.42, 1.1)
local STICK = 3.0
local DISC = 2.7

local DARK = Color3.fromRGB(28, 29, 34)
local GLASS = Color3.fromRGB(18, 22, 30)
local METAL = Color3.fromRGB(128, 132, 140)
local TYRE = Color3.fromRGB(24, 24, 26)
local RIM = Color3.fromRGB(176, 180, 188)
local WHITE = Color3.fromRGB(245, 245, 245)

-- crew members, in order: four wheel men (one per corner; on a bike FL works the front wheel, RL
-- the rear and FR / RR stand by on the far side), the jack man and the lollipop man
local ROLES = { "Wheel", "Wheel", "Wheel", "Wheel", "Jack", "Lollipop" }
local CORNERS = { "FL", "FR", "RL", "RR" }
-- idle spots across the garage (+x is the way out of the box): the fast-lane wheel men toward the
-- tail end, which they go round; the jack man and the lollipop man toward the nose end
local GARAGE_X = { -9.5, 5.7, -13.3, 1.9, 13.3, 9.5 }
local GARAGE_Z = { 9.5, 7, 7, 9.5, 7, 5 } -- ... in from the door line

-- stations (see "Stations" below)
local WORK_GAP = 1.8 -- a wheel man works this far out from his tyre's outer face
local READY_GAP = 2.4 -- ... and waits this far out
local READY_GAP_LEFT = 3.0 -- ... on the fast-lane side, room to turn round with a wheel in his arms
-- the fast-lane side crew stand within LEFT_STAND of the car's centre line (a car passing in the
-- fast lane clears their backs) and run out along it within LEFT_REACH (... and their arms and the
-- spare; the last step out to the spot is short enough that they take it facing the car)
local LEFT_STAND = 6.5
local LEFT_REACH = 5.2
-- while the car comes in, the fast-lane rear wheel man waits this far behind the front axle, where
-- the car has already swung in from the fast lane (it would clip him by his own wheel)
local WAIT_AHEAD = 3.8
local WHEEL_GAP = 0.3 -- a wheel on the ground lies this far outside the car's tyres
local BOOT_ROOM = 0.4 -- ... and this far along the car clear of the wheel man's boots
local REAR_GAP = 2.5 -- crew cross behind the car this far past its tail
local BIKE_REAR_GAP = 8 -- ... behind a bike, past its jack man and his stand
local ASIDE_X = 4.4 -- the front jack man waits on the garage-side edge of the box, this far out
local BIKE_JACK_X = 3.4 -- a bike's jack man waits behind it this far out on the garage side
local BIKE_JACK_GAP = 4 -- ... and works this far behind its tail, clear of the rear wheel man and his spare
-- the rider's knees, elbows and hands reach well out past a bike's thin tyres, so its crew stand
-- further out than at a car: the wheel men kneel BIKE_WORK_X from the centre line and BIKE_SHIFT
-- along the bike past their hub, toward their end of it (the inner hand then reaches the hub between
-- the rider's knee and the bars); the other two stand by on the fast-lane side BIKE_STANDBY_X out
-- and BIKE_STANDBY_SHIFT past the hubs
local BIKE_WORK_X = 3.0
local BIKE_SHIFT = 1.3
local BIKE_STANDBY_X = 2.9
local BIKE_STANDBY_SHIFT = 0.8
local KNEEL_REACH = 1.9 -- room behind a kneeling wheel man for his back leg

type Wheel = {
	offset: Vector3, -- hub in the car's frame (pivot space; nose is -Z)
	radius: number,
	width: number,
	parts: { BasePart }, -- the car's own wheel parts (empty when the car isn't loaded)
	merged: boolean, -- the tyre is part of the body mesh (its parts are all invisible): nothing to hide
}

type Layout = {
	cf: CFrame, -- the car on the lane: flat, facing the way out
	bike: boolean,
	half: number, -- half length
	hx: number, -- half track (outer hub x)
	outer: number, -- outer face of the widest tyres (x)
	inner: boolean, -- room between the axles for two wheels lying on the ground on each side
	wheels: { [string]: Wheel }, -- by corner (FL FR RL RR, or F R)
	model: Model?,
	lift: number,
}

type Proxy = { tyre: BasePart, rim: BasePart, shown: boolean }

type Member = {
	index: number,
	role: string,
	corner: string,
	-- torso belt helmet visor armL armR gloveL gloveR thighL thighR shinL shinR bootL bootR
	parts: { BasePart },
	gun: BasePart?,
	stick: BasePart?,
	discRim: BasePart?,
	discFace: BasePart?,
	newWheel: Proxy?,
	oldWheel: Proxy?,
	carry: Proxy?, -- the wheel he takes back into the garage
	placed: boolean, -- the spare is on the ground at the box
	pos: Vector3, -- ground point under the hips
	yaw: number,
	stride: number,
	moving: boolean,
	still: number, -- seconds since he last moved
	route: { Vector3 }, -- waypoints (world) before his target
	released: boolean, -- walking back in after the release
	tool: number, -- 0..1: a wheel man's gun from his hip onto the hub; the lollipop held out on the arm
	seed: number,
}

type Pose = {
	crouch: number, -- 0 standing .. 1 down on one knee
	lean: number, -- torso pitch forward (rad)
	armL: number, -- arm raise forward (rad): 0 down, pi/2 straight ahead, pi straight up
	armR: number,
	look: number, -- head turn (rad)
}

type Crew = {
	bay: PitLane.Bay,
	team: Teams.Team,
	folder: Model,
	members: { Member },
	jackBase: BasePart,
	jackPad: BasePart,
	jackHandle: BasePart,
	jackPos: Vector3, -- trolley ground point
	parts: { BasePart },
	cfs: { CFrame },
	slot: { [BasePart]: number },
	-- the published state
	seq: number,
	state: string,
	at: number,
	vehicle: string,
	owner: number,
	ghost: string,
	carCF: CFrame,
	layout: Layout?,
	release: Layout?, -- the car just released (or the stop called off), until the crew are back in
	releaseAt: number, -- os.clock() of the release
	cleared: boolean, -- ... and the car has gone
	settled: boolean, -- standing in the garage: not redrawn until the state changes
	homeFor: number, -- seconds the whole crew has stood in the garage
	hidden: { BasePart },
	lastStep: number,
}

local folder: Folder? = nil
local crews: { [string]: Crew } = {}

local function num(v: any): number?
	return if type(v) == "number" and v == v then v else nil
end

local function str(v: any): string?
	return if type(v) == "string" then v else nil
end

local function smooth(u: number): number
	local c = math.clamp(u, 0, 1)
	return c * c * (3 - 2 * c)
end

-- 0 before `a`, 1 after `b`, eased between.
local function span(e: number, a: number, b: number): number
	return smooth((e - a) / math.max(1e-3, b - a))
end

local function crewFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local existing = workspace:FindFirstChild(FOLDER_NAME)
	if existing and existing:IsA("Folder") then
		folder = existing
		return existing
	end
	local nf = Instance.new("Folder")
	nf.Name = FOLDER_NAME
	nf.Parent = workspace
	folder = nf
	return nf
end

------------------------------------------------------------------------------------------------
-- Building

local function newPart(parent: Instance, name: string, size: Vector3, color: Color3, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Name = name
	if shape then
		p.Shape = shape
	end
	p.Size = size
	p.Color = color
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.CFrame = HIDDEN_AWAY
	p.Parent = parent
	return p
end

local function register(c: Crew, p: BasePart)
	table.insert(c.parts, p)
	table.insert(c.cfs, HIDDEN_AWAY)
	c.slot[p] = #c.parts
end

local function put(c: Crew, p: BasePart, cf: CFrame)
	local i = c.slot[p]
	if i then
		c.cfs[i] = cf
	end
end

local function newProxy(c: Crew, parent: Instance, name: string): Proxy
	-- the rim is a touch wider than the tyre so their side faces never share a plane
	local tyre = newPart(parent, name .. "Tyre", Vector3.new(1, 2, 2), TYRE, Enum.PartType.Cylinder)
	tyre.Material = Enum.Material.Rubber
	local rim = newPart(parent, name .. "Rim", Vector3.new(1.06, 1.1, 1.1), RIM, Enum.PartType.Cylinder)
	rim.Material = Enum.Material.Metal
	tyre.Transparency = 1
	rim.Transparency = 1
	register(c, tyre)
	register(c, rim)
	return { tyre = tyre, rim = rim, shown = false }
end

local function sizeProxy(p: Proxy, radius: number, width: number)
	p.tyre.Size = Vector3.new(width, radius * 2, radius * 2)
	p.rim.Size = Vector3.new(width + 0.06, radius * 1.15, radius * 1.15)
end

local function showProxy(p: Proxy, on: boolean)
	if p.shown ~= on then
		p.shown = on
		p.tyre.Transparency = if on then 0 else 1
		p.rim.Transparency = if on then 0 else 1
	end
end

local function buildMember(c: Crew, index: number): Member
	local team = c.team
	local suit = Color3.fromHex(team.primary)
	local helmetColor = Color3.fromHex(team.secondary)
	local accent = Color3.fromHex(team.accent)
	local m = Instance.new("Model")
	m.Name = "Mechanic" .. index
	m.Parent = c.folder
	local legColor = suit:Lerp(Color3.new(0, 0, 0), 0.18)
	local parts: { BasePart } = {
		newPart(m, "Torso", TORSO, suit),
		newPart(m, "Belt", BELT, accent),
		newPart(m, "Helmet", Vector3.new(HELMET, HELMET, HELMET), helmetColor, Enum.PartType.Ball),
		newPart(m, "Visor", VISOR, GLASS),
		newPart(m, "ArmL", ARM, suit),
		newPart(m, "ArmR", ARM, suit),
		newPart(m, "GloveL", GLOVE, DARK),
		newPart(m, "GloveR", GLOVE, DARK),
		newPart(m, "ThighL", THIGH, legColor),
		newPart(m, "ThighR", THIGH, legColor),
		newPart(m, "ShinL", SHIN, legColor),
		newPart(m, "ShinR", SHIN, legColor),
		newPart(m, "BootL", BOOT, DARK),
		newPart(m, "BootR", BOOT, DARK),
	}
	parts[4].Reflectance = 0.25
	for _, p in parts do
		register(c, p)
	end
	parts[1].CastShadow = true
	local role = ROLES[index]
	local member: Member = {
		index = index,
		role = role,
		corner = CORNERS[index] or "",
		parts = parts,
		gun = nil,
		stick = nil,
		discRim = nil,
		discFace = nil,
		newWheel = nil,
		oldWheel = nil,
		carry = nil,
		placed = false,
		pos = Vector3.zero,
		yaw = 0,
		stride = 0,
		moving = false,
		still = 0,
		route = {},
		released = true,
		tool = 0,
		seed = index * 1.7,
	}
	if role == "Wheel" then
		local gun = newPart(m, "WheelGun", GUN, DARK)
		gun.Material = Enum.Material.Metal
		register(c, gun)
		member.gun = gun
		member.newWheel = newProxy(c, m, "NewWheel")
		member.oldWheel = newProxy(c, m, "OldWheel")
	elseif role == "Lollipop" then
		local stick = newPart(m, "Stick", Vector3.new(0.18, STICK, 0.18), METAL)
		local rimPart = newPart(m, "SignRim", Vector3.new(0.2, DISC, DISC), WHITE, Enum.PartType.Cylinder)
		local face = newPart(m, "SignFace", Vector3.new(0.26, DISC - 0.4, DISC - 0.4), suit, Enum.PartType.Cylinder)
		register(c, stick)
		register(c, rimPart)
		register(c, face)
		member.stick = stick
		member.discRim = rimPart
		member.discFace = face
	end
	return member
end

local function garageSpot(bay: PitLane.Bay, index: number): Vector3
	return Vector3.new(bay.x + GARAGE_X[index], FLOOR_Y, bay.garageFront + GARAGE_Z[index])
end

local function buildCrew(bay: PitLane.Bay): Crew?
	local team = Teams.ById[bay.team]
	if not team then
		return nil
	end
	local m = Instance.new("Model")
	m.Name = "Crew_" .. bay.team
	m.Parent = crewFolder()
	local c: Crew = {
		bay = bay,
		team = team,
		folder = m,
		members = {},
		jackBase = newPart(m, "JackBase", Vector3.new(1.5, 0.42, 2.1), DARK),
		jackPad = newPart(m, "JackPad", Vector3.new(1.0, 0.24, 0.8), Color3.fromHex(team.accent)),
		jackHandle = newPart(m, "JackHandle", Vector3.new(0.22, 0.22, 3), METAL),
		jackPos = Vector3.zero,
		parts = {},
		cfs = {},
		slot = {},
		seq = -1,
		state = "Idle",
		at = 0,
		vehicle = "",
		owner = 0,
		ghost = "",
		carCF = bay.box,
		layout = nil,
		release = nil,
		releaseAt = 0,
		cleared = true,
		settled = false,
		homeFor = 0,
		hidden = {},
		lastStep = os.clock(),
	}
	c.jackBase.Material = Enum.Material.Metal
	c.jackHandle.Material = Enum.Material.Metal
	register(c, c.jackBase)
	register(c, c.jackPad)
	register(c, c.jackHandle)
	for i = 1, #ROLES do
		local member = buildMember(c, i)
		member.pos = garageSpot(bay, i)
		member.yaw = 0 -- facing -Z: out of the garage toward the lane
		table.insert(c.members, member)
	end
	c.jackPos = garageSpot(bay, 5) + Vector3.new(0, 0, -2)
	return c
end

------------------------------------------------------------------------------------------------
-- The car being worked on

local function carModel(owner: number, ghost: string): Model?
	if owner > 0 then
		local f = workspace:FindFirstChild("Vehicles")
		local m = f and f:FindFirstChild("Vehicle_" .. owner)
		return if m and m:IsA("Model") then m else nil
	end
	if ghost ~= "" then
		local f = workspace:FindFirstChild("GhostCars")
		if f then
			for _, m in f:GetChildren() do
				if m:IsA("Model") and m:GetAttribute("GhostId") == ghost then
					return m
				end
			end
		end
	end
	return nil
end

-- A wheel's own parts: the Wheels folder of a player's car, or a ghost's spin joint and the
-- parts welded to its wheel.
local function wheelParts(model: Model, corner: string): { BasePart }
	local out: { BasePart } = {}
	local wheels = model:FindFirstChild("Wheels")
	if wheels then
		local w = wheels:FindFirstChild("Wheel_" .. corner)
		if w and w:IsA("BasePart") then
			table.insert(out, w)
			for _, d in w:GetDescendants() do
				if d:IsA("BasePart") then
					table.insert(out, d)
				end
			end
		end
		return out
	end
	local root = model.PrimaryPart
	local motor = root and root:FindFirstChild("Spin_Wheel_" .. corner)
	if motor and motor:IsA("Motor6D") then
		local wheel = motor.Part1
		if wheel then
			table.insert(out, wheel)
			for _, d in model:GetDescendants() do
				if d:IsA("WeldConstraint") and d.Part0 == wheel then
					local other = d.Part1
					if other then
						table.insert(out, other)
					end
				end
			end
		end
	end
	return out
end

local function flatFrame(cf: CFrame, y: number): CFrame
	local look = cf.LookVector
	local f = Vector3.new(look.X, 0, look.Z)
	if f.Magnitude < 1e-3 then
		f = Vector3.xAxis
	end
	local p = Vector3.new(cf.Position.X, y, cf.Position.Z)
	return CFrame.lookAt(p, p + f.Unit)
end

-- Wheel layout from the car itself when it is loaded, else from its spec.
local function layoutFor(vehicle: string, carCF: CFrame, owner: number, ghost: string): Layout
	local v = Vehicles.ById[vehicle]
	local bike = v ~= nil and v.seat == "Bike"
	local corners = if bike then { "F", "R" } else CORNERS
	local spec = VehicleSpecs.find(vehicle)
	local half = if v then v.length / 2 else 6
	local lay: Layout = {
		cf = flatFrame(carCF, LANE_Y),
		bike = bike,
		half = half,
		hx = 0,
		outer = 0,
		inner = false,
		wheels = {},
		model = carModel(owner, ghost),
		lift = if bike then Tyres.BIKE_LIFT else Tyres.JACK_LIFT,
	}
	local model = lay.model
	local pivot = if model then model:GetPivot() else nil
	local zFront, zRear, rMax = 0, 0, 0
	for _, corner in corners do
		local front = string.sub(corner, 1, 1) == "F"
		local left = string.sub(corner, 2, 2) == "L"
		local radius, width = 1.2, 1
		local offset: Vector3
		if spec then
			radius = (if front then spec.wheelRadiusFront else spec.wheelRadiusRear) * STUDS_PER_METER
			width = math.max(0.4, spec.wheelWidth * STUDS_PER_METER) -- as VehicleService builds it
			local track = (if front then spec.trackFront else spec.trackRear) * STUDS_PER_METER
			local x = if bike then 0 else (if left then -track / 2 else track / 2)
			local z = spec.wheelbase * STUDS_PER_METER / 2 * (if front then -1 else 1)
			offset = Vector3.new(x, radius, z)
		else
			offset = Vector3.new(if bike then 0 elseif left then -half * 0.35 else half * 0.35, radius, half * 0.6 * (if front then -1 else 1))
		end
		local parts: { BasePart } = {}
		local merged = false
		if model and pivot then
			parts = wheelParts(model, corner)
			local main = parts[1]
			if main then
				offset = pivot:PointToObjectSpace(main.Position)
				local s = main.Size
				radius = math.max(s.X, s.Y, s.Z) / 2
				width = math.max(0.3, math.min(s.X, s.Y, s.Z))
				-- merged only when nothing of the wheel shows: a bike's joint disc is invisible but
				-- carries its visible tyre, rim and spokes, which come off with it
				merged = true
				for _, p in parts do
					if p.Transparency <= 0.98 then
						merged = false
						break
					end
				end
			end
		end
		lay.wheels[corner] = { offset = offset, radius = radius, width = width, parts = parts, merged = merged }
		lay.hx = math.max(lay.hx, math.abs(offset.X))
		lay.outer = math.max(lay.outer, math.abs(offset.X) + width / 2)
		zFront, zRear, rMax = math.min(zFront, offset.Z), math.max(zRear, offset.Z), math.max(rMax, radius)
	end
	-- the old wheels go down between the axles when two of them fit there (restSpots)
	local step = rMax + HIP_X + BOOT.X / 2 + BOOT_ROOM
	lay.inner = (zRear - zFront) - 2 * step - 2 * rMax >= 0.4
	return lay
end

-- The car's frame now: the live car when it is loaded (lifted with it), else the published one.
local function liveFrame(c: Crew, lay: Layout, e: number): CFrame
	local model = lay.model
	if model and model.Parent then
		return model:GetPivot()
	end
	local lift = if c.state == "Service" then lay.lift * Tyres.jack(e) else 0
	return c.carCF + Vector3.new(0, lift, 0)
end

local function setHidden(c: Crew, parts: { BasePart }?)
	for _, p in c.hidden do
		p.LocalTransparencyModifier = 0
	end
	table.clear(c.hidden)
	if parts then
		for _, p in parts do
			p.LocalTransparencyModifier = 1
			table.insert(c.hidden, p)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Posing

local STAND: Pose = { crouch = 0, lean = 0, armL = 0.12, armR = 0.12, look = 0 }

local function pose(crouch: number, lean: number, armL: number, armR: number): Pose
	return { crouch = crouch, lean = lean, armL = armL, armR = armR, look = 0 }
end

local CARRY = pose(0, 0.05, 1.1, 1.1) -- a wheel in both hands
local WAITING = pose(0, 0.05, 0.25, 0.35) -- at the box, ready

-- One leg from its hip joint: the thigh swung `a` forward, the knee bent `k` (the shin back from
-- the thigh) and the boot pitched `b` from level. Returns the thigh, shin and boot frames.
local function legFrames(hip: CFrame, a: number, k: number, b: number): (CFrame, CFrame, CFrame)
	local thigh = hip * CFrame.Angles(a, 0, 0)
	local shin = thigh * CFrame.new(0, -THIGH_LEN, 0) * CFrame.Angles(-k, 0, 0)
	local foot = shin * CFrame.new(0, -SHIN_LEN, 0) * CFrame.Angles(b - (a - k), 0, 0)
	return thigh * CFrame.new(0, THIGH_TOP - THIGH.Y / 2, 0),
		shin * CFrame.new(0, SHIN_TOP - SHIN.Y / 2, 0),
		foot * CFrame.new(0, BOOT.Y / 2 - ANKLE, -0.12)
end

-- Height of the lowest corner of a block of `size` at `cf`.
local function lowest(cf: CFrame, size: Vector3): number
	local x, y, z = cf.RightVector, cf.UpVector, cf.LookVector
	return cf.Position.Y - (math.abs(x.Y) * size.X + math.abs(y.Y) * size.Y + math.abs(z.Y) * size.Z) / 2
end

-- Writes the body parts of a member for its current position, heading, stride and pose; returns
-- the frames of its two hands (tools hang off them) and of its hips. The hips sit at the height that
-- puts the lowest point of the legs just above the ground, so the boots (or a knee and the toes
-- when he kneels) rest on it and nothing goes into it.
local function drawBody(
	c: Crew,
	m: Member,
	p: Pose,
	walk: number,
	t: number,
	breathes: boolean
): (CFrame, CFrame, CFrame)
	local root = CFrame.new(m.pos) * CFrame.Angles(0, m.yaw, 0)
	local swing = math.sin(m.stride) * walk
	local lift = math.cos(m.stride) * walk * 1.2 -- the leg swinging forward bends its knee
	local kneel = p.crouch
	-- down on one knee: the left foot forward and flat, the right knee down with the toes tucked
	local thighL, shinL, bootL = legFrames(
		CFrame.new(-HIP_X, 0, 0),
		swing + KNEEL_FRONT * kneel,
		math.max(0, lift) + KNEEL_FRONT * kneel,
		0
	)
	local thighR, shinR, bootR = legFrames(
		CFrame.new(HIP_X, 0, 0),
		-swing,
		math.max(0, -lift) + KNEEL_KNEE * kneel,
		KNEEL_TOES * kneel * kneel * kneel -- late, once the knee is low enough for the toes
	)
	local low = math.min(
		lowest(thighL, THIGH),
		lowest(shinL, SHIN),
		lowest(bootL, BOOT),
		lowest(thighR, THIGH),
		lowest(shinR, SHIN),
		lowest(bootR, BOOT)
	)
	local hipY = SOLE_CLEAR - low
	-- breathing while standing still
	local breathe = if breathes and walk < 0.05 then math.sin(t * 1.6 + m.seed) * 0.03 else 0
	local pelvis = root * CFrame.new(0, hipY, 0)
	local body = pelvis * CFrame.Angles(-p.lean, 0, 0)
	local parts = m.parts
	put(c, parts[1], body * CFrame.new(0, TORSO.Y / 2 + breathe, 0))
	put(c, parts[2], body * CFrame.new(0, 0.16, 0))
	local head = body * CFrame.new(0, NECK + breathe, 0) * CFrame.Angles(0, p.look, 0)
	put(c, parts[3], head)
	put(c, parts[4], head * CFrame.new(0, 0.06, -HELMET / 2 + 0.12))
	local hands: { CFrame } = {}
	for side = 1, 2 do
		local sx = if side == 1 then -1 else 1
		local raise = if side == 1 then p.armL else p.armR
		local armSwing = if side == 1 then -swing * 0.8 else swing * 0.8
		local shoulder = body * CFrame.new(sx * SHOULDER.X, SHOULDER.Y + breathe, 0)
		local arm = shoulder * CFrame.Angles(raise + armSwing, 0, 0) * CFrame.Angles(0, 0, sx * 0.06)
		put(c, parts[4 + side], arm * CFrame.new(0, ARM_TOP - ARM.Y / 2, 0))
		put(c, parts[6 + side], arm * CFrame.new(0, ARM_TOP - ARM.Y + 0.15, 0))
		hands[side] = arm * CFrame.new(0, ARM_TOP - ARM.Y - 0.05, 0)
	end
	put(c, parts[9], pelvis * thighL)
	put(c, parts[10], pelvis * thighR)
	put(c, parts[11], pelvis * shinL)
	put(c, parts[12], pelvis * shinR)
	put(c, parts[13], pelvis * bootL)
	put(c, parts[14], pelvis * bootR)
	return hands[1], hands[2], pelvis
end

-- The wheel gun hung at the right hip, pointing down (while his hands are busy or free).
local function holster(pelvis: CFrame): CFrame
	return pelvis * CFrame.new(HIP_X + THIGH.X / 2 + GUN.X / 2 + 0.03, -0.6, 0) * CFrame.Angles(math.pi / 2, 0, 0)
end

-- A loose wheel: upright on its hub (axle along `frame`'s X) or lying flat on the ground.
local function wheelAt(c: Crew, p: Proxy, frame: CFrame)
	put(c, p.tyre, frame)
	put(c, p.rim, frame)
end

local function lying(at: Vector3, yaw: CFrame, width: number): CFrame
	return CFrame.new(at.X, at.Y + width / 2 + 0.06, at.Z) * yaw * CFrame.Angles(0, 0, math.pi / 2)
end

-- A wheel carried in front at chest height, face forward.
local function carried(m: Member): CFrame
	return CFrame.new(m.pos) * CFrame.Angles(0, m.yaw, 0) * CFrame.new(0, 2.4, -1.15) * CFrame.Angles(0, math.pi / 2, 0)
end

-- Moves a member toward `target` (and turns it to `yaw` once there, or for the last step); returns
-- the walk amount.
local function moveToward(m: Member, target: Vector3, yaw: number, speed: number, dt: number): number
	local d = target - m.pos
	local flat = Vector3.new(d.X, 0, d.Z)
	local dist = flat.Magnitude
	local walk = 0
	local wantYaw = yaw
	if dist > ARRIVED then
		local step = math.min(dist, speed * dt)
		m.pos += flat.Unit * step
		m.pos = Vector3.new(m.pos.X, m.pos.Y + (target.Y - m.pos.Y) * math.min(1, dt * 6), m.pos.Z)
		m.stride += step / 1.25
		walk = math.clamp(speed / 40, 0.25, 0.42)
		if dist > SIDESTEP then
			wantYaw = math.atan2(-flat.X, -flat.Z)
		end
		m.moving = true
		m.still = 0
	else
		m.pos = Vector3.new(target.X, target.Y, target.Z)
		m.moving = false
		m.still += dt
	end
	local delta = (wantYaw - m.yaw + math.pi) % (2 * math.pi) - math.pi
	m.yaw += delta * math.min(1, dt * TURN)
	return walk
end

local function yawToward(from: Vector3, to: Vector3): number
	local d = to - from
	return math.atan2(-d.X, -d.Z)
end

-- Moves a member along his route (dropping each waypoint as he reaches it), then to `target`.
local function follow(m: Member, target: Vector3, yaw: number, speed: number, dt: number): number
	local route = m.route
	while #route > 0 do
		local wp = Vector3.new(route[1].X, target.Y, route[1].Z)
		if (wp - Vector3.new(m.pos.X, target.Y, m.pos.Z)).Magnitude > ARRIVED * 2 then
			return moveToward(m, wp, yawToward(m.pos, wp), speed, dt)
		end
		table.remove(route, 1)
	end
	return moveToward(m, target, yaw, speed, dt)
end

------------------------------------------------------------------------------------------------
-- Stations (in the car's frame: x to its right, toward the garages; z back, nose at -half)

local function toWorld(lay: Layout, v: Vector3): Vector3
	return lay.cf:PointToWorldSpace(v)
end

-- Which corner a member changes (nil: it has no wheel on this car).
local function cornerOf(lay: Layout, m: Member): string?
	if m.role ~= "Wheel" then
		return nil
	end
	if lay.bike then
		return if m.corner == "FL" then "F" elseif m.corner == "RL" then "R" else nil
	end
	return m.corner
end

-- A wheel man's spot: where he waits (ready) or works (service), and the point he faces.
local function station(lay: Layout, m: Member, working: boolean): (Vector3, Vector3)
	local gap = if working then WORK_GAP else READY_GAP
	if lay.bike then
		-- FL / RL change the wheels from the garage side; FR / RR stand by on the other (see
		-- BIKE_WORK_X), each a step further out before and after, room to turn round clear of it
		local front = m.corner == "FL" or m.corner == "FR"
		local w = lay.wheels[if front then "F" else "R"]
		local hub = if w then w.offset.Z else (if front then -lay.half * 0.6 else lay.half * 0.6)
		local toEnd = if front then -1 else 1
		if m.corner == "FL" or m.corner == "RL" then
			local z = hub + toEnd * BIKE_SHIFT
			return Vector3.new(BIKE_WORK_X + gap - WORK_GAP, 0, z), Vector3.new(0, 0, z)
		end
		local z = hub + toEnd * BIKE_STANDBY_SHIFT
		return Vector3.new(-(BIKE_STANDBY_X + (if working then 0 else 0.7)), 0, z), Vector3.new(0, 0, z)
	end
	local w = lay.wheels[m.corner]
	local sx = if string.sub(m.corner, 2, 2) == "L" then -1 else 1
	local x = if w then math.abs(w.offset.X) + w.width / 2 else lay.hx + 0.5
	local z = if w then w.offset.Z else 0
	local out = x + gap
	if sx < 0 then
		out = math.min(x + (if working then WORK_GAP else READY_GAP_LEFT), LEFT_STAND)
	end
	return Vector3.new(sx * out, 0, z), Vector3.new(sx * x, 0, z)
end

-- Where a wheel man waits while the car comes in: his ready spot, except the fast-lane rear wheel
-- man on a car, who waits further forward (WAIT_AHEAD) and goes back to his wheel once it stops.
local function waitSpot(lay: Layout, m: Member): (Vector3, Vector3)
	local stand, face = station(lay, m, false)
	local front = lay.wheels.FL
	if not lay.bike and m.corner == "RL" and front then
		local z = math.min(stand.Z, front.offset.Z + WAIT_AHEAD)
		return Vector3.new(stand.X, 0, z), Vector3.new(face.X, 0, z)
	end
	return stand, face
end

-- Where a wheel man's spare and the old wheel lie: beside him along the car, just outside its
-- widest tyres, the spare toward his end of the car and the old wheel toward the middle. When the
-- axles are too close for two old wheels between them, the old wheel goes behind him on the
-- garage side (clear of his kneeling leg), or past the spare on the fast-lane side. At a bike the
-- spare goes beside him rather than beside the hub, as he kneels past the hub (BIKE_SHIFT).
local function restSpots(lay: Layout, m: Member, w: Wheel): (Vector3, Vector3)
	local stand = station(lay, m, true)
	local sx = if stand.X < 0 then -1 else 1
	local r = w.radius
	local x = sx * (lay.outer + WHEEL_GAP + r)
	local z = w.offset.Z
	local out = if z < 0 then -1 else 1
	local step = r + HIP_X + BOOT.X / 2 + BOOT_ROOM
	local spare = Vector3.new(x, 0, (if lay.bike then stand.Z else z) + out * step)
	if lay.inner then
		return spare, Vector3.new(x, 0, z - out * step)
	elseif sx > 0 then
		return spare, Vector3.new(stand.X + KNEEL_REACH + BOOT_ROOM + r, 0, z)
	end
	return spare, Vector3.new(x, 0, z + out * (step + 2 * r + 0.4))
end

-- The jack man's spots: where he waits (before and after the stop, off the car's way in and out),
-- the jack in front of him there, where he works, and the jack under the car and pulled clear.
local function jackSpots(lay: Layout): (Vector3, Vector3, Vector3, Vector3, Vector3)
	local half = lay.half
	if lay.bike then
		-- the paddock stand under the tail; he waits behind the bike on the garage side
		local wait = Vector3.new(BIKE_JACK_X, 0, half + 3.4)
		return wait,
			wait + Vector3.new(0, 0, 2),
			Vector3.new(0, 0, half + BIKE_JACK_GAP),
			Vector3.new(0, 0, half - 0.5),
			Vector3.new(0, 0, half + 0.9)
	end
	-- the front jack; he waits well ahead of the car on the garage side, side on to it (facing the
	-- garages, the jack in front of him) so nothing of him reaches into its way
	local wait = Vector3.new(ASIDE_X, 0, -(half + 6.5))
	return wait,
		wait + Vector3.new(2, 0, 0),
		Vector3.new(0, 0, -(half + 2.3)),
		Vector3.new(0, 0, -(half - 0.9)),
		Vector3.new(0, 0, -(half + 0.9))
end

-- The lollipop man: ahead of the car on the garage side, the sign toward the driver. At a bike he
-- stands further out and ahead, the sign held out across the front of it, clear of the rider's
-- hands on the bars.
local function lollipopSpot(lay: Layout): (Vector3, Vector3)
	if lay.bike then
		return Vector3.new(3.4, 0, -lay.half - 5.6), Vector3.new(1, 0, -lay.half)
	end
	return Vector3.new(lay.hx + 1.6, 0, -lay.half - 3.6), Vector3.new(0, 0, -lay.half * 0.15)
end

-- Waypoints (world) from `from` to the car-frame spot `to`: none on the same side of the car;
-- round its tail when crossing from one side to the other. Out to the fast-lane side: behind the
-- tail a little short of the LEFT_REACH line (he faces that way as he crosses), then up along it.
-- Back from it: straight back from where he stands, then behind the tail.
local function routeAround(lay: Layout, from: Vector3, to: Vector3): { Vector3 }
	local a = lay.cf:PointToObjectSpace(from)
	if a.X * to.X >= 0 or math.abs(a.X) < 0.5 or math.abs(to.X) < 0.5 then
		return {}
	end
	local rear = lay.half + (if lay.bike then BIKE_REAR_GAP else REAR_GAP)
	local reach = lay.hx + READY_GAP + 0.6
	local left = math.min(reach, LEFT_REACH)
	if to.X < 0 then
		return {
			toWorld(lay, Vector3.new(reach, 0, math.max(rear, a.Z))),
			toWorld(lay, Vector3.new(-(left - 0.4), 0, rear)),
			toWorld(lay, Vector3.new(-left, 0, to.Z)),
		}
	end
	return {
		toWorld(lay, Vector3.new(-math.max(left, -a.X), 0, math.max(rear, a.Z))),
		toWorld(lay, Vector3.new(reach, 0, rear)),
	}
end

-- Where a member goes for a state of the stop (car frame).
local function targetOf(lay: Layout, m: Member, service: boolean): Vector3
	if m.role == "Wheel" then
		return if service then (station(lay, m, true)) else (waitSpot(lay, m))
	elseif m.role == "Jack" then
		local wait, _, work = jackSpots(lay)
		return if service then work else wait
	end
	return (lollipopSpot(lay))
end

------------------------------------------------------------------------------------------------
-- The timeline

local function readState(c: Crew)
	local stops = ReplicatedStorage:FindFirstChild(STOPS_NAME)
	local cfg = stops and stops:FindFirstChild(c.bay.team)
	if not cfg then
		return
	end
	local seq = num(cfg:GetAttribute("Seq")) or 0
	if seq == c.seq then
		return
	end
	local was = c.state
	c.seq = seq
	c.state = str(cfg:GetAttribute("State")) or "Idle"
	c.at = num(cfg:GetAttribute("At")) or 0
	c.vehicle = str(cfg:GetAttribute("Vehicle")) or ""
	c.owner = num(cfg:GetAttribute("Owner")) or 0
	c.ghost = str(cfg:GetAttribute("Ghost")) or ""
	local car = cfg:GetAttribute("Car")
	c.carCF = if typeof(car) == "CFrame" then car else c.bay.box
	setHidden(c, nil)
	c.settled = false
	c.homeFor = 0
	if c.state == "Idle" then
		-- the car has been released (or the stop called off): back in with the wheels
		c.release = if was ~= "Idle" then c.layout else nil
		c.releaseAt = os.clock()
		c.cleared = c.release == nil
		for _, m in c.members do
			local old, spare = m.oldWheel, m.newWheel
			m.carry = if old and old.shown then old elseif spare and spare.shown then spare else nil
			m.placed = false
			m.route = {}
			m.released = c.release == nil
		end
		return
	end
	c.release = nil
	local lay = layoutFor(c.vehicle, c.carCF, c.owner, c.ghost)
	c.layout = lay
	local service = c.state == "Service"
	for _, m in c.members do
		m.carry = nil
		m.released = false
		if not service then
			m.placed = false
		end
		m.route = routeAround(lay, m.pos, targetOf(lay, m, service))
		local proxy = m.newWheel
		local old = m.oldWheel
		if proxy and old then
			local w = lay.wheels[if lay.bike then (if m.corner == "FL" then "F" else "R") else m.corner]
			local r = if w then w.radius else 1.2
			local width = if w then w.width else 1
			sizeProxy(proxy, r, width)
			sizeProxy(old, r, width)
			showProxy(old, false)
		end
	end
end

-- Idle: back to the garage. After a release anyone on the fast-lane side of the car goes at once,
-- round its tail; everyone else holds where he is until the car has gone. Returns the walk amount
-- and whether he is home.
local function goHome(c: Crew, m: Member, dt: number): (number, boolean)
	local home = garageSpot(c.bay, m.index)
	local rel = c.release
	if rel and not m.released then
		local here = rel.cf:PointToObjectSpace(m.pos)
		if here.X < -0.5 then
			m.released = true
			m.route = routeAround(rel, m.pos, rel.cf:PointToObjectSpace(home))
		elseif c.cleared then
			m.released = true
			m.route = {}
		else
			m.moving = false
			m.still += dt
			return 0, false
		end
	end
	local walk = follow(m, home, 0, WALK, dt)
	return walk, not m.moving
end

-- The released car has gone: well ahead of the box or far out across the lane, still not loaded a
-- second after the release, or HOLD_MAX after the release whatever it did.
local function carGone(c: Crew, rel: Layout): boolean
	local since = os.clock() - c.releaseAt
	if since > HOLD_MAX then
		return true
	end
	local model = rel.model
	if not model or not model.Parent then
		return since > 1
	end
	local at = rel.cf:PointToObjectSpace(model:GetPivot().Position)
	return at.Z < -(2 * rel.half + 9) or math.abs(at.X) > 14
end

local function stepWheelMan(c: Crew, m: Member, lay: Layout?, e: number, dt: number, t: number, live: CFrame)
	local proxy, old, gun = m.newWheel, m.oldWheel, m.gun
	if not proxy or not old or not gun then
		return
	end
	local state = c.state
	if state == "Idle" or not lay then
		-- back in with whichever wheel he has: the old one, or the spare if the stop was called off
		local walk, home = goHome(c, m, dt)
		if home then
			m.carry = nil
		end
		local carry = m.carry
		local _, _, hips = drawBody(c, m, if carry then CARRY else STAND, walk, t, false)
		put(c, gun, holster(hips))
		showProxy(proxy, carry == proxy)
		showProxy(old, carry == old)
		if carry then
			wheelAt(c, carry, carried(m))
		end
		return
	end
	local corner = cornerOf(lay, m)
	local w = if corner then lay.wheels[corner] else nil
	local working = state == "Service"
	-- as the car comes down he picks up the old wheel, then steps back out from the car
	local pickUp = Tyres.JACK_DOWN[1]
	local back = working and e >= pickUp + PUT_DOWN
	local standLocal, faceLocal
	if working then
		standLocal, faceLocal = station(lay, m, not back)
	else
		standLocal, faceLocal = waitSpot(lay, m)
	end
	local spot = toWorld(lay, standLocal)
	local walk = follow(m, spot, yawToward(spot, toWorld(lay, faceLocal)), RUN, dt)
	local yawCF = lay.cf.Rotation
	local sx = if standLocal.X < 0 then -1 else 1
	local width = if w then w.width else 1
	local spareLocal, oldLocal = standLocal, standLocal
	if w then
		spareLocal, oldLocal = restSpots(lay, m, w)
	end
	local rest = lying(toWorld(lay, spareLocal), yawCF, width)
	local oldRest = lying(toWorld(lay, oldLocal), yawCF, width)
	local hub = if w then live * CFrame.new(w.offset) else nil
	local hasOld = not (w and w.merged) -- a tyre that is part of the body mesh is never drawn loose
	if working and e >= Tyres.WHEEL_OFF then
		m.placed = true
	end
	-- the spare stays in his hands until the car has stopped (on the ground on the fast-lane side it
	-- would be run over as the car swings in); at his wheel he puts it down beside him, then kneels
	local putting = 0
	if working and corner and not m.placed and not m.moving then
		putting = math.min(1, m.still / PUT_DOWN)
		if putting >= 1 then
			m.placed = true
		end
	end
	local spareCF = if m.placed then rest else carried(m):Lerp(rest, smooth(putting))
	local lifting = if working then span(e, pickUp, pickUp + PUT_DOWN) else 0

	local p = STAND
	local gunOnHub = false
	if not corner then
		-- on a bike: standing by on the fast-lane side, hands out ready to steady it, until it is let
		-- down (a step clear of the rider's knee and elbow)
		p = if working and not m.moving and e < pickUp then pose(0, 0.1, 0.6, 0.6) else WAITING
	elseif not working then
		p = CARRY -- waiting with the spare
	elseif not m.placed then
		-- the spare in his hands, or going down beside him
		local bend = math.sin(putting * math.pi)
		p = pose(0.45 * bend, 0.05 + 0.2 * bend, 1.1 - 0.8 * putting, 1.1 - 0.8 * putting)
	elseif e >= pickUp and not hasOld then
		p = WAITING
	elseif m.moving then
		p = if e >= pickUp then CARRY else STAND
	elseif e < pickUp then
		-- down on one knee once the spare is down, up again once the new wheel is on
		local down = span(m.still, PUT_DOWN, PUT_DOWN + 0.3)
			* (1 - span(e, Tyres.WHEEL_ON + 0.7, Tyres.WHEEL_ON + 1.05))
		if e < Tyres.WHEEL_OFF then
			p = pose(down, 0.2, 1.0, 1.45)
			gunOnHub = e > Tyres.JACK_UP[1] and m.still > PUT_DOWN + 0.2
		elseif e < Tyres.WHEEL_ON then
			p = pose(down, 0.25, 1.25, 1.25)
		elseif e < Tyres.WHEEL_ON + 0.7 then
			p = pose(down, 0.2, 1.0, 1.45)
			gunOnHub = true
		else
			p = pose(down, 0.05, 0.2, 2.9) -- done: hand up
		end
	else
		-- bending for the old wheel, then holding it
		local bend = math.sin(lifting * math.pi)
		p = pose(0.45 * bend, 0.05 + 0.2 * bend, 0.3 + 0.8 * lifting, 0.3 + 0.8 * lifting)
	end
	local _, _, hips = drawBody(c, m, p, walk, t, true)
	-- the wheel gun: from his hip onto the hub and back again (it buzzes while it runs); it hangs
	-- at his hip while his hands are on a wheel
	m.tool += ((if gunOnHub and hub then 1 else 0) - m.tool) * math.min(1, dt * 14)
	local atHip = holster(hips)
	if hub and m.tool > 0.01 then
		local outward = lay.cf.RightVector * sx
		-- (at a bike a little further out: its hub and fork ends stand out past the thin tyre)
		local clear = if lay.bike then 0.2 else 0.05
		local at = hub.Position + outward * ((if w then w.width / 2 else 0.5) + GUN.Z / 2 + clear)
		local buzz = if gunOnHub then math.sin(t * 90) * 0.04 else 0
		put(c, gun, atHip:Lerp(CFrame.lookAt(at, at - outward) * CFrame.Angles(0, 0, buzz), smooth(m.tool)))
	else
		put(c, gun, atHip)
	end
	-- the wheels
	if not corner or not hub then
		showProxy(proxy, false)
		showProxy(old, false)
		return
	end
	local upright = hub
	if not working or e < Tyres.WHEEL_OFF then
		showProxy(proxy, true)
		wheelAt(c, proxy, spareCF)
		showProxy(old, false)
	elseif e < Tyres.WHEEL_ON then
		-- the old wheel comes off onto the ground, then the new one goes from the ground onto the hub
		local mid = (Tyres.WHEEL_OFF + Tyres.WHEEL_ON) / 2
		local uOld = span(e, Tyres.WHEEL_OFF, mid)
		local uNew = span(e, mid, Tyres.WHEEL_ON - 0.1)
		showProxy(old, hasOld)
		local lift = CFrame.new(0, math.sin(uOld * math.pi) * 0.8, 0)
		wheelAt(c, old, lift * upright:Lerp(oldRest, uOld))
		showProxy(proxy, true)
		local liftNew = CFrame.new(0, math.sin(uNew * math.pi) * 0.8, 0)
		wheelAt(c, proxy, liftNew * rest:Lerp(upright, uNew))
	elseif e < pickUp then
		-- fitted: the car's own wheel is back
		showProxy(proxy, false)
		showProxy(old, hasOld)
		wheelAt(c, old, oldRest)
	else
		-- the old wheel up off the ground into his hands
		showProxy(proxy, false)
		showProxy(old, hasOld)
		local up = CFrame.new(0, math.sin(lifting * math.pi) * 0.4, 0)
		wheelAt(c, old, up * oldRest:Lerp(carried(m), lifting))
	end
end

local function stepJack(c: Crew, m: Member, lay: Layout?, e: number, dt: number, t: number, live: CFrame)
	local state = c.state
	local p = pose(0, 0.12, 0.7, 0.7)
	local walk = 0
	local parked: Vector3? = nil -- where the trolley stands while he does (nil: pushed in front)
	local rel = c.release
	if state == "Idle" or not lay then
		p = pose(0, 0.08, 0.55, 0.55)
		if rel and not m.released and not c.cleared then
			-- off the car's way out until it has gone
			local wait, waitTrolley = jackSpots(rel)
			local spot = toWorld(rel, wait)
			walk = follow(m, spot, yawToward(spot, toWorld(rel, waitTrolley)), RUN, dt)
			if not m.moving then
				parked = toWorld(rel, waitTrolley)
			end
		else
			walk = goHome(c, m, dt)
		end
	else
		local wait, waitTrolley, work, under, rest = jackSpots(lay)
		local spotLocal, faceLocal, trolleyLocal = wait, waitTrolley, waitTrolley
		if state == "Service" and e < Tyres.JACK_DOWN[2] + JACK_OUT then
			-- at the nose (the tail of a bike): the jack in, up, down and pulled clear, then he takes
			-- it back to his wait spot before the release
			local out = span(e, Tyres.JACK_DOWN[2], Tyres.JACK_DOWN[2] + JACK_OUT)
			spotLocal, faceLocal = work, Vector3.zero
			trolleyLocal = rest:Lerp(under, span(e, 0, Tyres.JACK_UP[1]) * (1 - out))
			local push = span(e, Tyres.JACK_UP[1], Tyres.JACK_UP[2]) * (1 - span(e, Tyres.JACK_DOWN[1], Tyres.JACK_DOWN[2]))
			p = pose(0.35 * push, 0.15 + 0.35 * push, 0.75 - 0.35 * push, 0.75 - 0.35 * push)
		end
		local spot = toWorld(lay, spotLocal)
		walk = follow(m, spot, yawToward(spot, toWorld(lay, faceLocal)), RUN, dt)
		if not m.moving then
			parked = toWorld(lay, trolleyLocal)
		end
	end
	local l, r = drawBody(c, m, p, walk, t, state ~= "Idle")
	local facing = CFrame.Angles(0, m.yaw, 0)
	if parked then
		c.jackPos = c.jackPos:Lerp(parked, math.min(1, dt * 20))
	else
		c.jackPos = m.pos + facing.LookVector * 2.0
	end
	local trolleyAt = c.jackPos
	-- the trolley follows the car's height while it is under it
	local lift = 0
	if lay and state == "Service" then
		lift = math.max(0, live.Position.Y - c.carCF.Position.Y)
	end
	local baseCF = CFrame.new(trolleyAt.X, trolleyAt.Y + 0.24, trolleyAt.Z) * facing
	put(c, c.jackBase, baseCF)
	put(c, c.jackPad, baseCF * CFrame.new(0, 0.33 + lift, 0))
	local grip = l.Position:Lerp(r.Position, 0.5)
	local foot = (baseCF * CFrame.new(0, 0.1, 1.0)).Position
	local len = (grip - foot).Magnitude
	c.jackHandle.Size = Vector3.new(0.22, 0.22, math.max(0.5, len))
	put(c, c.jackHandle, CFrame.lookAt(foot:Lerp(grip, 0.5), grip))
end

local function stepLollipop(c: Crew, m: Member, lay: Layout?, e: number, dt: number, t: number)
	local stick, rimPart, face = m.stick, m.discRim, m.discFace
	if not stick or not rimPart or not face then
		return
	end
	local walk = 0
	-- the sign: carried upright (0) or held out on the arm toward the driver (1), then up for go
	local present, up = 0, 0
	if c.state == "Idle" or not lay then
		walk = goHome(c, m, dt)
		up = 1
		if c.release and not m.released then
			present = 1 -- keeps the sign up until the car has gone
		end
	else
		local standLocal, faceLocal = lollipopSpot(lay)
		if c.state == "Service" then
			present = 1
			up = span(e, Tyres.SIGNAL, Tyres.SIGNAL + 0.25)
		end
		standLocal += Vector3.new(0.8 * up, 0, -0.6 * up) -- steps back out of the way
		local spot = toWorld(lay, standLocal)
		walk = follow(m, spot, yawToward(spot, toWorld(lay, faceLocal)), RUN, dt)
		if m.moving then
			present = 0
		end
	end
	m.tool += (present - m.tool) * math.min(1, dt * 6)
	local s = m.tool
	-- the arm held out level, or higher at a bike (the sign level with the rider's eyes)
	local hold = if lay and lay.bike then 1.5 else 1.15
	local p = pose(0, 0.05 * s, 0.12, 0.2 + (hold + (2.65 - hold) * up) * s)
	local _, r = drawBody(c, m, p, walk, t, c.state ~= "Idle")
	local facing = CFrame.Angles(0, m.yaw, 0)
	-- the stick: upright just outside his hand, or out along the arm past it
	local upright = Vector3.yAxis
	local dir = upright:Lerp(-r.UpVector, s).Unit
	local hand = r.Position + facing.RightVector * (0.42 * (1 - s))
	local tip = hand + dir * STICK
	put(c, stick, CFrame.lookAt(hand + dir * (STICK / 2), tip, facing.RightVector) * CFrame.Angles(math.pi / 2, 0, 0))
	local discCF = CFrame.new(tip + dir * (DISC / 2 - 0.1)) * facing * CFrame.Angles(0, math.pi / 2, 0)
	put(c, rimPart, discCF)
	put(c, face, discCF)
end

local function stepCrew(c: Crew, now: number, t: number, animate: boolean)
	readState(c)
	local lay = if c.state ~= "Idle" then c.layout else nil
	local e = now - c.at
	-- the car's own wheels are hidden while they are off, on every client
	if lay and c.state == "Service" then
		local model = lay.model
		if (not model or not model.Parent) and e < Tyres.WHEEL_ON then
			-- the car streamed in after the stop began: pick it up
			local found = carModel(c.owner, c.ghost)
			if found then
				local fresh = layoutFor(c.vehicle, c.carCF, c.owner, c.ghost)
				c.layout = fresh
				lay = fresh
			end
		end
		local off = e >= Tyres.WHEEL_OFF and e < Tyres.WHEEL_ON
		if off and #c.hidden == 0 then
			local parts: { BasePart } = {}
			for _, w in lay.wheels do
				if not w.merged then
					for _, p in w.parts do
						table.insert(parts, p)
					end
				end
			end
			setHidden(c, parts)
		elseif not off and #c.hidden > 0 then
			setHidden(c, nil)
		end
	elseif #c.hidden > 0 then
		setHidden(c, nil)
	end
	if c.settled or not animate then
		c.lastStep = t
		return
	end
	local dt = math.clamp(t - c.lastStep, 0, 0.1)
	c.lastStep = t
	local rel = c.release
	if rel and not c.cleared then
		c.cleared = carGone(c, rel)
	end
	local live = if lay then liveFrame(c, lay, e) else c.carCF
	for _, m in c.members do
		if m.role == "Wheel" then
			stepWheelMan(c, m, lay, e, dt, t, live)
		elseif m.role == "Jack" then
			stepJack(c, m, lay, e, dt, t, live)
		else
			stepLollipop(c, m, lay, e, dt, t)
		end
	end
	workspace:BulkMoveTo(c.parts, c.cfs, Enum.BulkMoveMode.FireCFrameChanged)
	-- a crew standing in its garage with nothing to do is left as it is until the state changes
	if c.state == "Idle" then
		local home = true
		for _, m in c.members do
			if m.moving or m.carry ~= nil or not m.released then
				home = false
				break
			end
		end
		c.homeFor = if home then c.homeFor + dt else 0
		if c.homeFor >= SETTLE then
			c.settled = true
			c.release = nil
		end
	end
end

local function destroyCrew(c: Crew)
	setHidden(c, nil)
	c.folder:Destroy()
end

------------------------------------------------------------------------------------------------

local function step()
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	local now = workspace:GetServerTimeNow()
	local t = os.clock()
	for _, bay in PitLane.bays() do
		local garage = Vector3.new(bay.x, LANE_Y, (bay.z0 + bay.garageFront) / 2)
		local dist = (camPos - garage).Magnitude
		local c = crews[bay.team]
		if not c and dist < BUILD_RANGE then
			c = buildCrew(bay)
			if c then
				crews[bay.team] = c
			end
		elseif c and dist > DROP_RANGE then
			destroyCrew(c)
			crews[bay.team] = nil
			c = nil
		end
		if c then
			local ok, err = pcall(stepCrew, c, now, t, dist < ANIMATE_RANGE or c.seq < 0)
			if not ok then
				warn("[PitCrew] " .. tostring(err))
			end
		end
	end
end

function PitCrew.init()
	RunService.RenderStepped:Connect(step)
end

return PitCrew
