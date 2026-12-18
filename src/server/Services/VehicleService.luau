--!strict
-- Builds, seats and polices every driven vehicle (spec §5).
--
-- The server builds the car anchored from ReplicatedStorage.Assets.Vehicles.<asset>, seats the
-- driver, unanchors it and hands the physics to the driver's client (network owner), whose
-- DriveController writes Chassis.Force / Chassis.Torque every frame. The server only checks it:
-- bounds per mode (own plot, GP circuit, or the world box when flying) and speed, with resets.
--
-- Modes:
--   Plot      ground cars on the owner's own track; the Aero-Formula anywhere in the world
--             except the GP circuit, which is only driven in races (it is lifted off in flight).
--             A left plot car or bike parks where it stopped (stood on the ground under it if it was
--             left in the air or tipped over) with a "Drive" or "Ride" prompt (E), until its owner
--             spawns something else or leaves (Garage sends it back after a while away from it).
--   Race      a Grand Prix car (spawned by RaceService, held on the grid until lights out).
--             ExitVehicle is refused until the flag (QUIT RACE, RaceService's LeaveRace, is the way
--             out of a race). Leaving it another way (a respawn) starts a REENTER_SECONDS window (a
--             "Get in" prompt); after that the car is removed and RaceService retires the driver.
--   Roam      free driving off the owner's plot: the promenade roads, the car bridges over the
--             channels and Emberfrost Island (island spec §6). There is no ROAM button: a Plot car
--             that leaves its owner's plot box (PLOT_LEAVE outside it) turns into a Roam car once free
--             roam is open, keeping its driver, network owner and speed, and a Roam car that comes
--             PLOT_ENTER inside its owner's plot box turns back into a Plot car (until free roam is
--             open, or while the player is entered in a Grand Prix, a Plot car is put back on its
--             track with the reason). SpawnVehicle away from the player's own plot builds the car
--             on the nearest road beside them in Roam mode (the flying car takes off where they
--             stand). Leaving a Roam car parks it with a "Drive" prompt (E) until its owner spawns
--             anything else, goes home (PADDOCK: Lobby calls endRoam), leaves, or is away from it
--             for ROAM_PARK_SECONDS. The guard (4 Hz) puts a ground car that drives onto the Grand
--             Prix circuit zone back on the promenade road; puts one that sat in the water for a
--             second, left the map or touched the lava back on the nearest road (lava: the crater
--             causeway; no road within 600: the nearest depot pad); lifts a flying car off the
--             circuit; keeps the flying car inside |x|, |z| <= 7000 under the 1200 ceiling (the
--             one ceiling everywhere), at least 10 over the ground or the sea; and measures speed
--             on the horizontal only. Another team's paddock follows its door rule: the guard
--             puts a car the door does not let in out on the promenade road (paddockEject; Plots
--             only sends out walkers). A reset that moves a car more than
--             Island.Streaming.farReset streams the target in first, in its own task. Roam earns
--             no lap or race cash (Laps counts Mode "Plot" only).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Catalog = require(Shared.Config.Catalog)
local World = require(Shared.Config.World)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local Rewards = require(Shared.Config.Rewards)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local BodyKit = require(Shared.Vehicle.BodyKit)
local Helmet = require(Shared.Vehicle.Helmet)
local TrackPath = require(Shared.Track.TrackPath)
local CircuitPath = require(Shared.Track.CircuitPath)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

-- Emberfrost Island data, height function and roads (free roam only). Loaded protected so an island
-- module error closes free roam but never Plot or Race driving.
local Island: any = nil
local IslandShape: any = nil
local RoadPath: any = nil
do
	local ok, err = pcall(function()
		local island = require(Shared.Config.Island) :: any
		local shape = require(Shared.Island.IslandShape) :: any
		local road = require(Shared.Island.RoadPath) :: any
		Island, IslandShape, RoadPath = island, shape, road
	end)
	if not ok then
		Island, IslandShape, RoadPath = nil, nil, nil
		warn("[VehicleService] island modules failed to load, free roam is off: " .. tostring(err))
	end
end

local VehicleService = {}

export type Mode = "Plot" | "Race" | "Roam"

local S = VehicleSpecs.METERS_PER_STUD
local MASS_PER_KG = 0.1 -- Roblox mass units per spec kg (forces scale with AssemblyMass, so only ratios matter)
local SPAWN_COOLDOWN = 1.5
local EXIT_COOLDOWN = 0.3
local FLIGHT_COOLDOWN = 0.4
local ASSIST_COOLDOWN = 0.3
local GUARD_PERIOD = 0.25
local SPEED_STRIKES = 4
local REENTER_SECONDS = Races.REENTER_SECONDS
local REENTER_HANDOFF = 0.25 -- seconds a parked car stays anchored after its driver gets back in
local OWNER_RETURN_DELAY = 0.2
local SIT_CHECK = 1.5 -- seconds after a spawn by which the driver must be seated
local SIT_RETRY = 0.2 -- seconds between Sit attempts inside that window
local EXIT_SEAT_WAIT = 0.5 -- seconds an exit waits for the driver's seat to clear before moving them
local EXIT_BOX = Vector3.new(2.6, 4.6, 2.6) -- room a character needs at an exit spot (centred 3 up)
local EXIT_RISE = 1 -- studs an exit floor may sit above the ground under the car (more = on top of something)
local EXIT_LOW = 1.2 -- height above the car's ground of the low path ray to an exit spot (above any EXIT_RISE step)
local EXIT_AIR = 1.5 -- studs the car's own ground (its pivot) may sit above the floor found under it
local EXIT_HEAD_FROM = 0.5 -- the head-room ray starts this far over an exit floor ...
local EXIT_HEAD = 4.8 -- ... and reaches this far up (to the top of EXIT_BOX)
local PARK_PROBE = 14 -- studs under a vehicle left mid-air or tipped over searched for ground to stand it on
local PARK_UPRIGHT = 0.8 -- a parked car whose up vector is lower than this (Y) is stood back up
local STREAM_RADIUS = 150 -- spawns farther than this from the character stream the target area first
local STREAM_TIMEOUT = 6 -- seconds RequestStreamAroundAsync may wait
local HELI_BOOM_L = 8.6 -- the helicopter's tail boom collider, behind its cabin box
local HELI_BOOM_UP = 0.85 -- its centre over the cabin box's centre
local HELI_EXIT_DROP = 1.5 -- nothing this far under a helicopter's skids: it is still in the air
local AIR_EXIT_PROBE = 1500 -- studs searched under a flying vehicle for ground to set it down on (ceiling 1,200)
local AIR_EXIT_FLAT = 0.7 -- the ground a flying vehicle is set down on must face up at least this much (normal Y)
local CIRCUIT_KEEP_OUT = 6 -- studs past the circuit zone the flying car may not come down to
local CIRCUIT_LIFT = 60 -- height above the circuit surface the flying car is lifted to
local GOLD_LIVERY = Color3.fromHex("#D4AF37")
local PLACEHOLDER_TYRE = Color3.fromRGB(32, 32, 35)
local PLACEHOLDER_BODY = Color3.fromRGB(230, 230, 230)
local ASSIST_LEVELS = { Full = true, Standard = true, Pro = true }
local CAR_WHEELS = { "FL", "FR", "RL", "RR" }
local BIKE_WHEELS = { "F", "R" }
-- free roam (island spec §6.2-6.5; the map numbers are in Config/Island)
local ROAM_WATER_SECONDS = 1.0 -- a ground car this long in the water is put back on a road
-- wet: a non-flying chassis under WATER_Y + this over isWater ground (a car afloat rides its chassis
-- about 2 over the surface and bobs to about 3, measured in Studio; the bridges over water are over
-- 60 up, the lowest road top is 6 (Coast Road by the Glasswater Causeway, never over isWater ground)
-- and the Driftwood Pier deck is at 4, so nothing driven over water comes this low) ...
local ROAM_WATER_OVER = 4
local ROAM_WATER_UNDER = 4 -- ... or under WATER_Y - this anywhere outside the hub box (backup)
local ROAM_ROAD_REACH = 600 -- resets look for a road this close, else the nearest depot pad
local ROAM_RESET_LIFT = 2 -- reset targets: this far over the road or pad top (like the circuit)
local ROAM_FLIGHT_SLACK = 20 -- flying: above FLIGHT_CEILING + this is out of the flight box
local ROAM_FLIGHT_EDGE_SLACK = 50 -- flying: past FLIGHT_HALF + this on a side is out of the flight box
local ROAM_FLIGHT_FLOOR = 10 -- a clamped flying car stays this high over the ground or the sea
local ROAM_CAUSEWAY_END = 20 -- lava resets land at least this far inside the causeway ends
local ROAM_PARK_SECONDS = 120 -- a parked Roam car is removed after its owner is away this long
local ROAM_PARK_REACH = 60 -- "away": no character, or farther than this from the parked car
local ROAM_PARK_POLL = 1
local SPAWN_ROAD_REACH = 200 -- SpawnVehicle off the own plot: the nearest road this close to the player
-- the Plot / Roam handover at the owner's plot box (Plots.contains margins: + is inside the box)
local PLOT_LEAVE = -4 -- a Plot car this far outside its plot box turns into a Roam car
local PLOT_ENTER = 4 -- a Roam car this far inside its owner's plot box turns back into a Plot car

type Wheel = {
	name: string, -- FL/FR/RL/RR or F/R
	part: BasePart?, -- from the asset; nil = build a placeholder cylinder
	extras: { BasePart }, -- rims/hubs that spin with it
	source: Instance?, -- the matched asset instance (a Model wrapper is removed after use)
	pos: Vector3, -- model-space centre at rest (wheel touching the ground)
	rot: CFrame, -- model-space orientation, axle snapped to the model X axis
	radius: number,
	width: number,
	front: boolean,
}

type Car = {
	player: Player,
	model: Model,
	chassis: BasePart,
	seat: Seat,
	vehicle: Vehicles.Vehicle,
	mode: Mode,
	prompt: ProximityPrompt?,
	connections: { RBXScriptConnection },
	massless: { [BasePart]: boolean }, -- seated character parts -> original Massless
	charConn: RBXScriptConnection?,
	helmetChar: Model?, -- the character wearing this car's helmet (Helmet), while seated
	helmetConn: RBXScriptConnection?, -- hides a head accessory that arrives while it is on
	vacantSince: number?,
	strikes: number,
	streamAt: number?, -- when streamAhead last asked (os.clock)
	strikePos: Vector3?, -- where the current run of speed strikes began
	-- the speed guard's last sample: where the car was and when (os.clock). Always written as a
	-- pair (a guard tick that skips the sample leaves both, so the next one spans the real time)
	lastPos: Vector3?,
	lastCheck: number,
	destroyed: boolean,
	-- Race only: the team RaceService entered it for (a driver with no paddock races for a free
	-- team); its paint and TeamId come from it, the Gold Livery repaint too
	team: string?,
	-- Roam only
	wetSince: number?, -- os.clock() when the chassis first sat in the water (cleared when dry)
	resetting: boolean, -- a far reset is streaming its target in: the guard leaves the car alone
}

local active: { [Player]: Car } = {}
local busy: { [Player]: boolean } = {}
local lastCall: { [Player]: { [string]: number } } = {}
local folder: Folder

local function throttled(player: Player, key: string, cooldown: number): boolean
	local now = os.clock()
	local t = lastCall[player]
	if not t then
		t = {}
		lastCall[player] = t
	end
	local last = t[key]
	if last and now - last < cooldown then
		return true
	end
	t[key] = now
	return false
end

local function notify(player: Player, text: string, kind: string)
	Net.event("Notify"):FireClient(player, text, kind)
end

local function aliveHumanoid(player: Player): (Model?, Humanoid?, BasePart?)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not hum or not root or hum.Health <= 0 then
		return nil, nil, nil
	end
	return char, hum, root
end

local function owns(s: PlayerData.Session, v: Vehicles.Vehicle): boolean
	if v.pass then
		return s.passes[v.pass] == true
	end
	return s.data.owned[Catalog.vehicleItemId(v.id)] == true
end

local function canUse(player: Player, v: Vehicles.Vehicle, checkTier: boolean): (boolean, string?)
	local s = PlayerData.get(player)
	if not s then
		return false, "Still loading"
	end
	if not owns(s, v) then
		if v.pass then
			return false, "Get the " .. v.name .. " in the shop"
		end
		return false, "You don't own the " .. v.name
	end
	if checkTier and not Vehicles.allowedOn(v, s.derived.trackTier) then
		if Vehicles.tooBigFor(v, s.derived.trackTier) then
			return false, "Too big for this track"
		end
		return false, "Needs a bigger track"
	end
	return true, nil
end

-- ─────────────────────────────── model building ───────────────────────────────

local function visual(p: BasePart)
	p.Anchored = false
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Massless = true
	p.CollisionGroup = "Car"
end

local function weld(part0: BasePart, part1: BasePart, name: string): Weld
	local w = Instance.new("Weld")
	w.Name = name
	w.Part0 = part0
	w.Part1 = part1
	w.C0 = part0.CFrame:Inverse() * part1.CFrame
	w.C1 = CFrame.identity
	w.Parent = part1
	return w
end

local function volume(p: BasePart): number
	local s = p.Size
	return s.X * s.Y * s.Z
end

-- Model-space bounding box of every part (the body's pivot sits at the origin).
local function bounds(root: Instance): (Vector3, Vector3)
	local lo = Vector3.new(math.huge, math.huge, math.huge)
	local hi = -lo
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") then
			local cf, half = d.CFrame, d.Size / 2
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local c = cf:PointToWorldSpace(Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
						lo = lo:Min(c)
						hi = hi:Max(c)
					end
				end
			end
		end
	end
	if lo.X > hi.X then
		return Vector3.zero, Vector3.zero
	end
	return lo, hi
end

local function placeholderBody(v: Vehicles.Vehicle, spec: VehicleSpecs.Spec): Model
	local m = Instance.new("Model")
	m.Name = "Body"
	local bike = spec.kind == "Bike"
	local w = if bike then 0.5 else math.max(spec.trackFront, spec.trackRear) / S * 0.55
	local body = Instance.new("Part")
	body.Name = "Shell"
	body.Size = Vector3.new(w, if bike then 0.6 else 1.0, v.length * 0.8)
	body.CFrame = CFrame.new(0, (if bike then 2.0 else spec.cogHeight / S + 0.3), 0)
	body.Color = PLACEHOLDER_BODY
	body.Material = Enum.Material.SmoothPlastic
	body.TopSurface = Enum.SurfaceType.Smooth
	body.BottomSurface = Enum.SurfaceType.Smooth
	body.Parent = m
	m.WorldPivot = CFrame.identity
	m:SetAttribute("Placeholder", true) -- tint paints it all over (a repaint must know)
	return m
end

-- The visual body: a clone of the asset with its own joints, seats and scripts stripped, pivot at
-- the origin (nose towards -Z). Templates are not authored at their ladder length, so the body is
-- scaled exactly like GhostCars and the showroom do (only when it is more than 20 % off), and
-- every client sees the same size. `build` then stands it on its tyres (the template pivot height
-- is not reliable).
local function cloneBody(v: Vehicles.Vehicle, spec: VehicleSpecs.Spec): (Model, boolean)
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local lib = assets and assets:FindFirstChild("Vehicles")
	local template = lib and lib:FindFirstChild(v.asset)
	if not (template and template:IsA("Model")) then
		return placeholderBody(v, spec), false
	end
	local body = template:Clone()
	body.Name = "Body"
	for _, d in body:GetDescendants() do
		if d:IsA("JointInstance") or d:IsA("WeldConstraint") or d:IsA("Constraint") or d:IsA("BaseScript") or d:IsA("ModuleScript") then
			d:Destroy()
		end
	end
	body:PivotTo(CFrame.identity)
	local ext = body:GetExtentsSize()
	if ext.Z > 0.5 and math.abs(ext.Z - v.length) / v.length > 0.2 then
		local ok, err = pcall(function()
			body:ScaleTo(body:GetScale() * v.length / ext.Z)
			body:PivotTo(CFrame.identity)
		end)
		if not ok then
			warn("[VehicleService] could not scale " .. v.asset .. ": " .. tostring(err))
		end
	end
	body.PrimaryPart = nil
	body.WorldPivot = CFrame.identity
	return body, true
end

-- Move the body so its modelled tyres stand on y = 0 and the wheel track is centred on x = 0 (the
-- chassis and the centre of mass sit on the centreline). Without separable wheels the bounding
-- box bottom (the merged tyres) is the ground.
local function ground(body: Model, wheels: { Wheel }?, bike: boolean)
	local dx, dy = 0, 0
	if wheels and #wheels > 0 then
		for _, w in wheels do
			local part = w.part
			if part then
				dx += part.Position.X
				dy += part.Position.Y - w.radius
			end
		end
		dx /= #wheels
		dy /= #wheels
	else
		local lo, hi = bounds(body)
		dx, dy = (lo.X + hi.X) / 2, lo.Y
	end
	if math.abs(dx) < 1e-3 and math.abs(dy) < 1e-3 then
		return
	end
	body:PivotTo(CFrame.new(-dx, -dy, 0))
	body.WorldPivot = CFrame.identity
	if wheels then
		for _, w in wheels do
			w.pos = Vector3.new(if bike then 0 else w.pos.X - dx, w.radius, w.pos.Z)
		end
	end
end

-- Cockpit/saddle position: an Attachment (or a seat part) named Seat/DriverSeat in the asset,
-- else a per-class default. Seats from the asset are removed so nobody can sit in them.
local function takeSeat(body: Model, v: Vehicles.Vehicle): CFrame
	local found: CFrame? = nil
	for _, d in body:GetDescendants() do
		if d:IsA("Attachment") and (d.Name == "Seat" or d.Name == "DriverSeat") and not found then
			found = d.WorldCFrame
		end
	end
	for _, d in body:GetDescendants() do
		if d:IsA("Seat") or d:IsA("VehicleSeat") then
			if not found then
				found = (d :: BasePart).CFrame
			end
			d:Destroy()
		end
	end
	if found then
		return found
	end
	if v.seat == "Bike" then
		return CFrame.new(0, 1.92, 0.5) -- seat part top at saddle height (BodyKit bikes)
	elseif v.seat == "Kart" then
		return CFrame.new(0, 0.9, 0.6)
	end
	return CFrame.new(0, 0.8, v.length * 0.08)
end

-- Name keywords for wheel parts, tried in order. The BodyKit templates name every wheel
-- Wheel_FL/FR/RL/RR (bikes Wheel_F/R), so the first set always matches; the list stays a list so a
-- looser fallback can be added for imported assets.
local WHEEL_WORDS = {
	{ "wheel", "tyre", "tire" },
}

local function isWheelName(name: string, words: { string }): boolean
	local l = string.lower(name)
	if string.find(l, "steer", 1, true) then
		return false
	end
	for _, w in words do
		if string.find(l, w, 1, true) then
			return true
		end
	end
	return false
end

-- The part that spins for a matched instance, plus the parts that ride along with it.
local function resolveWheel(inst: Instance): (BasePart?, { BasePart })
	local extras = {}
	local main: BasePart? = nil
	if inst:IsA("BasePart") then
		main = inst
	elseif inst:IsA("Model") then
		main = inst.PrimaryPart
		if not main then
			local best = -1
			for _, d in inst:GetDescendants() do
				if d:IsA("BasePart") and volume(d) > best then
					main, best = d, volume(d)
				end
			end
		end
	end
	if not main then
		return nil, extras
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") and d ~= main then
			table.insert(extras, d)
		end
	end
	return main, extras
end

-- Radius, width and local axle axis. The axle is the part's smallest size axis; when the part is
-- nearly cubic (a tyre merged with its hub or suspension arms, or a very wide 1970s rear tyre) the
-- smallest axis says nothing, so the local axis that lies closest to the model X axis (the car's
-- right, assets face -Z) is the axle instead.
local function wheelShape(part: BasePart): (number, number, Vector3)
	local s = part.Size
	local axle: Vector3
	if s.X <= s.Y and s.X <= s.Z then
		axle = Vector3.xAxis
	elseif s.Y <= s.Z then
		axle = Vector3.yAxis
	else
		axle = Vector3.zAxis
	end
	local small = math.min(s.X, s.Y, s.Z)
	local middle = s.X + s.Y + s.Z - small - math.max(s.X, s.Y, s.Z)
	if small > middle * 0.8 then
		local cf = part.CFrame
		local ax, ay, az = math.abs(cf.RightVector.X), math.abs(cf.UpVector.X), math.abs(-cf.LookVector.X)
		if ax >= ay and ax >= az then
			axle = Vector3.xAxis
		elseif ay >= az then
			axle = Vector3.yAxis
		else
			axle = Vector3.zAxis
		end
	end
	if axle == Vector3.xAxis then
		return math.max(s.Y, s.Z) / 2, s.X, axle
	elseif axle == Vector3.yAxis then
		return math.max(s.X, s.Z) / 2, s.Y, axle
	end
	return math.max(s.X, s.Y) / 2, s.Z, axle
end

-- A matched Model is one wheel (tyre + rim + hub) only when its parts sit together; a model that
-- groups several wheels (e.g. "Wheels") is looked into instead.
local function isOneWheel(main: BasePart, extras: { BasePart }): boolean
	local r = wheelShape(main)
	for _, e in extras do
		if (e.Position - main.Position).Magnitude > r * 1.5 then
			return false
		end
	end
	return true
end

-- Wheel orientation with its axle turned onto the model X axis (keeps spin true on the joint).
local function snapAxle(rot: CFrame, axleLocal: Vector3): CFrame
	local d = rot:VectorToWorldSpace(axleLocal)
	local target = if d.X < 0 then -Vector3.xAxis else Vector3.xAxis
	local axis = d:Cross(target)
	if axis.Magnitude < 1e-5 then
		return rot
	end
	local angle = math.acos(math.clamp(d:Dot(target), -1, 1))
	return CFrame.fromAxisAngle(axis.Unit, angle) * rot
end

local function wheelFrom(name: string, part: BasePart, extras: { BasePart }, source: Instance, bike: boolean): Wheel
	local radius, width, axle = wheelShape(part)
	local c = part.Position
	return {
		name = name,
		part = part,
		extras = extras,
		source = source,
		pos = Vector3.new(if bike then 0 else c.X, radius, c.Z),
		rot = snapAxle(part.CFrame.Rotation, axle),
		radius = radius,
		width = width,
		front = string.sub(name, 1, 1) == "F",
	}
end

-- Wheels named Wheel_<W> in the asset; else the parts whose names contain wheel/tyre/tire,
-- classified by position. nil when the asset has fewer wheels than the vehicle needs.
local function findWheels(body: Model, names: { string }, bike: boolean): { Wheel }?
	local exact: { Wheel } = {}
	for _, w in names do
		local inst = body:FindFirstChild("Wheel_" .. w, true)
		if not inst then
			break
		end
		local part, extras = resolveWheel(inst)
		if not part then
			break
		end
		table.insert(exact, wheelFrom(w, part, extras, inst, bike))
	end
	if #exact == #names then
		return exact
	end
	-- fuzzy match: outermost matching instances only (a wheel model's tyre/rim parts ride along),
	-- trying the stricter keywords first
	type Candidate = { inst: Instance, part: BasePart, extras: { BasePart } }
	local candidates: { Candidate } = {}
	for _, words in WHEEL_WORDS do
		table.clear(candidates)
		local matched: { [Instance]: boolean } = {}
		for _, d in body:GetDescendants() do
			if (d:IsA("BasePart") or d:IsA("Model")) and isWheelName(d.Name, words) then
				local inner = false
				local a = d.Parent
				while a and a ~= body do
					if matched[a] then
						inner = true
						break
					end
					a = a.Parent
				end
				if not inner then
					local part, extras = resolveWheel(d)
					if part and (not d:IsA("Model") or isOneWheel(part, extras)) then
						matched[d] = true
						table.insert(candidates, { inst = d, part = part, extras = extras })
					end
				end
			end
		end
		if #candidates >= #names then
			break
		end
	end
	if #candidates < #names then
		return nil
	end
	table.sort(candidates, function(a, b)
		return volume(a.part) > volume(b.part)
	end)
	local chosen: { Candidate } = {}
	for i = 1, #names do
		chosen[i] = candidates[i]
	end
	-- smaller matches close to a chosen wheel (rims, hubs) ride along with it
	for i = #names + 1, #candidates do
		local c = candidates[i]
		for _, w in chosen do
			local r = wheelShape(w.part)
			if (c.part.Position - w.part.Position).Magnitude <= r then
				table.insert(w.extras, c.part)
				for _, e in c.extras do
					table.insert(w.extras, e)
				end
				break
			end
		end
	end
	table.sort(chosen, function(a, b)
		return a.part.Position.Z < b.part.Position.Z -- nose is -Z: front first
	end)
	local out: { Wheel } = {}
	if bike then
		table.insert(out, wheelFrom("F", chosen[1].part, chosen[1].extras, chosen[1].inst, true))
		table.insert(out, wheelFrom("R", chosen[2].part, chosen[2].extras, chosen[2].inst, true))
		return out
	end
	for axle = 0, 1 do
		local a, b = chosen[axle * 2 + 1], chosen[axle * 2 + 2]
		if a.part.Position.X > b.part.Position.X then
			a, b = b, a
		end
		local prefix = if axle == 0 then "F" else "R"
		table.insert(out, wheelFrom(prefix .. "L", a.part, a.extras, a.inst, false))
		table.insert(out, wheelFrom(prefix .. "R", b.part, b.extras, b.inst, false))
	end
	return out
end

local function placeholderWheels(spec: VehicleSpecs.Spec, names: { string }, bike: boolean): { Wheel }
	local wb = spec.wheelbase / S
	local rf, rr = spec.wheelRadiusFront / S, spec.wheelRadiusRear / S
	local width = spec.wheelWidth / S
	local out: { Wheel } = {}
	for _, name in names do
		local front = string.sub(name, 1, 1) == "F"
		local track = (if front then spec.trackFront else spec.trackRear) / S
		local side = if bike then 0 elseif string.sub(name, 2, 2) == "L" then -0.5 else 0.5
		local r = if front then rf else rr
		table.insert(out, {
			name = name,
			part = nil,
			extras = {},
			source = nil,
			pos = Vector3.new(side * track, r, if front then -wb / 2 else wb / 2),
			rot = CFrame.identity, -- placeholder cylinders spin about their own X axis
			radius = r,
			width = width,
			front = front,
		})
	end
	return out
end

local function hasGold(player: Player): boolean
	local s = PlayerData.get(player)
	return s ~= nil and s.passes.GoldLivery == true
end

-- The season trim's colour the player wears on their cars' Accent paint (Config/Rewards
-- SeasonTrims, from Season 5 on), or nil for the team's own accent; its season, 0 for none.
local function trimOf(player: Player): (Color3?, number)
	local s = PlayerData.get(player)
	local trim = if s then Rewards.trimFor(s.data.seasonTrim, s.data.rebirths) else nil
	if trim then
		return Color3.fromHex(trim.color), trim.season
	end
	return nil, 0
end

-- The team a car is painted for: the one RaceService gave a race car (a driver with no paddock
-- races for a free team), else the owner's paddock team.
local function teamFor(player: Player, teamId: string?): Teams.Team?
	local given = if teamId then Teams.ById[teamId] else nil
	if given then
		return given
	end
	local plot = Plots.of(player)
	return if plot then plot.team else nil
end

-- Team paint: Paint = Primary takes the livery (team primary, or gold with the Gold Livery pass),
-- Secondary / Accent the team's other colours (Accent takes the season trim when one is worn).
-- The placeholder box is painted all over.
local function tint(player: Player, body: Model, placeholder: boolean, teamId: string?)
	local team = teamFor(player, teamId)
	local primary = if hasGold(player) then GOLD_LIVERY elseif team then Color3.fromHex(team.primary) else nil
	local trim = trimOf(player)
	if placeholder then
		if primary then
			for _, d in body:GetDescendants() do
				if d:IsA("BasePart") then
					d.Color = primary
				end
			end
		end
		return
	end
	BodyKit.paint(body, primary, if team then Color3.fromHex(team.secondary) else nil, trim or if team then Color3.fromHex(team.accent) else nil)
end

-- Gold Livery bought (or gone), or another season trim picked, while a car is out: repaint its
-- body now, as Garage repaints the parked displays, instead of only on the next spawn.
local function refreshLivery(car: Car)
	local gold = hasGold(car.player)
	local _, trimSeason = trimOf(car.player)
	if car.model:GetAttribute("GoldLivery") == gold and (car.model:GetAttribute("SeasonTrim") or 0) == trimSeason then
		return
	end
	local body = car.model:FindFirstChild("Body")
	if body and body:IsA("Model") then
		tint(car.player, body, body:GetAttribute("Placeholder") == true, car.team)
	end
	car.model:SetAttribute("GoldLivery", gold)
	car.model:SetAttribute("SeasonTrim", trimSeason)
end

-- The get-back-in prompt on the seat (disabled until the car is left): "Ride" on a bike, "Drive"
-- on a plot or Roam car, "Get in" on a race car.
local function makePrompt(seat: BasePart, v: Vehicles.Vehicle, mode: Mode): ProximityPrompt
	local bike = v.seat == "Bike"
	local pp = Instance.new("ProximityPrompt")
	pp.Name = "Reenter"
	pp.ActionText = if bike then "Ride" elseif mode == "Race" then "Get in" else "Drive"
	pp.ObjectText = v.name
	pp.KeyboardKeyCode = Enum.KeyCode.E
	if bike then
		pp.GamepadKeyCode = Enum.KeyCode.ButtonY
	end
	pp.HoldDuration = 0
	pp.MaxActivationDistance = 12
	pp.RequiresLineOfSight = false
	pp.Enabled = false
	pp.Parent = seat
	return pp
end

local function build(player: Player, v: Vehicles.Vehicle, mode: Mode, raceTeam: string?): (Model, BasePart, Seat, ProximityPrompt?)
	local spec = VehicleSpecs.get(v.id)
	local bike = spec.kind == "Bike"
	local names = if bike then BIKE_WHEELS else CAR_WHEELS
	local body, fromAsset = cloneBody(v, spec)
	local found = if fromAsset then findWheels(body, names, bike) else nil
	if fromAsset then
		ground(body, found, bike)
	end
	local seatCF = takeSeat(body, v)
	local wheels: { Wheel } = if found then found else placeholderWheels(spec, names, bike)

	-- footprint: the asset (wheels included) or the placeholder wheels
	local lo, hi = bounds(body)
	for _, w in wheels do
		lo = lo:Min(w.pos - Vector3.new(w.width / 2, w.radius, w.radius))
		hi = hi:Max(w.pos + Vector3.new(w.width / 2, w.radius, w.radius))
	end
	local width = hi.X - lo.X
	local length = hi.Z - lo.Z

	-- centre of mass: weightFront between the axles, cogHeight above the ground
	local zf, zr, nf, nr = 0, 0, 0, 0
	for _, w in wheels do
		if w.front then
			zf += w.pos.Z
			nf += 1
		else
			zr += w.pos.Z
			nr += 1
		end
	end
	zf /= math.max(1, nf)
	zr /= math.max(1, nr)
	local comZ = zf + (1 - spec.weightFront) * (zr - zf)
	local cog = math.max(0.3, spec.cogHeight / S)
	-- a helicopter's chassis is its cabin box (BodyKit "Hull", centred on the centre of mass): the
	-- skids hang under it and the rotor disc and the tail boom stay out of its footprint
	local hullPart = if spec.heli then body:FindFirstChild("Hull", true) else nil
	local hullSize: Vector3? = nil
	if hullPart and hullPart:IsA("BasePart") then
		comZ, cog = hullPart.Position.Z, hullPart.Position.Y
		hullSize = hullPart.Size
		hullPart:Destroy()
	end
	local chassisCF = CFrame.new(0, cog, comZ)

	local model = Instance.new("Model")
	model.Name = "Vehicle_" .. player.UserId
	-- the driver always has their own car (they simulate it); everyone else streams it whole
	model.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
	model:AddPersistentPlayer(player)
	model:SetAttribute("IsVehicle", true)
	model:SetAttribute("VehicleId", v.id)
	model:SetAttribute("OwnerUserId", player.UserId)
	local team = teamFor(player, raceTeam)
	local teamId = if team then team.id else player:GetAttribute("TeamId")
	if type(teamId) == "string" and Teams.ById[teamId] then
		model:SetAttribute("TeamId", teamId)
	end
	model:SetAttribute("Mode", mode)
	model:SetAttribute("Flying", false)
	model:SetAttribute("Hold", mode == "Race")

	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = hullSize or Vector3.new(math.max(0.6, width * 0.9), math.clamp(2 * (cog - 0.15), 0.2, 0.7), math.max(2, length * 0.9))
	chassis.CFrame = chassisCF
	chassis.Transparency = 1
	chassis.Anchored = true
	chassis.CanCollide = true
	chassis.CanTouch = false
	chassis.Massless = false
	chassis.RootPriority = 127
	chassis.CollisionGroup = "Car"
	local vol = chassis.Size.X * chassis.Size.Y * chassis.Size.Z
	chassis.CustomPhysicalProperties = PhysicalProperties.new(math.clamp(spec.massKg * MASS_PER_KG / vol, 0.01, 100), 0.2, 0, 1, 1)
	chassis.PivotOffset = chassisCF:Inverse() -- pivot = ground under the car centre
	chassis.Parent = model
	model.PrimaryPart = chassis
	if hullSize then
		-- the tail boom collides too (massless, so the mass and the inertia stay the cabin's)
		local boom = Instance.new("Part")
		boom.Name = "BoomHull"
		boom.Size = Vector3.new(0.9, 1.1, HELI_BOOM_L)
		boom.CFrame = CFrame.new(0, cog + HELI_BOOM_UP, comZ + hullSize.Z / 2 + HELI_BOOM_L / 2)
		boom.Transparency = 1
		boom.Anchored = false
		boom.CanCollide = true
		boom.CanTouch = false
		boom.Massless = true
		boom.CollisionGroup = "Car"
		boom.Parent = model
		weld(chassis, boom, "BoomMount")
	end

	local com = Instance.new("Attachment")
	com.Name = "COM"
	com.Parent = chassis
	local force = Instance.new("VectorForce")
	force.Name = "Force"
	force.Attachment0 = com
	force.RelativeTo = Enum.ActuatorRelativeTo.World
	force.ApplyAtCenterOfMass = true
	force.Force = Vector3.zero
	force.Parent = chassis
	local torque = Instance.new("Torque")
	torque.Name = "Torque"
	torque.Attachment0 = com
	torque.RelativeTo = Enum.ActuatorRelativeTo.World
	torque.Torque = Vector3.zero
	torque.Parent = chassis

	for _, w in wheels do
		local mount = Instance.new("Attachment")
		mount.Name = "Mount_" .. w.name
		mount.CFrame = CFrame.new(w.pos - chassisCF.Position)
		mount:SetAttribute("Radius", w.radius)
		mount:SetAttribute("Width", w.width)
		mount:SetAttribute("Steer", w.front)
		mount:SetAttribute("Drive", spec.drive == "AWD" or not w.front)
		mount:SetAttribute("Front", w.front)
		mount.Parent = chassis
	end

	-- BodyRoot sits on the ground under the centre of mass, so bike lean pivots on the tyres
	local bodyRoot = Instance.new("Part")
	bodyRoot.Name = "BodyRoot"
	bodyRoot.Size = Vector3.new(0.4, 0.4, 0.4)
	bodyRoot.CFrame = CFrame.new(0, 0, comZ)
	bodyRoot.Transparency = 1
	visual(bodyRoot)
	bodyRoot.Parent = model
	local bodyJoint = Instance.new("Motor6D")
	bodyJoint.Name = "BodyJoint"
	bodyJoint.Part0 = chassis
	bodyJoint.Part1 = bodyRoot
	bodyJoint.C0 = chassisCF:Inverse() * bodyRoot.CFrame
	bodyJoint.C1 = CFrame.identity
	bodyJoint.Parent = bodyRoot

	-- wheels: out of the body into their own folder, each on a Motor6D (joint X = axle)
	local wheelFolder = Instance.new("Folder")
	wheelFolder.Name = "Wheels"
	for _, w in wheels do
		local part = w.part
		local target = CFrame.new(w.pos) * w.rot
		if part then
			local from = part.CFrame
			for _, e in w.extras do
				e.CFrame = target * (from:Inverse() * e.CFrame)
			end
			part.CFrame = target
			for _, e in w.extras do
				visual(e)
				if not e:IsDescendantOf(part) then
					e.Parent = part
				end
				weld(part, e, "WheelWeld")
			end
		else
			local p = Instance.new("Part")
			p.Shape = Enum.PartType.Cylinder
			p.Size = Vector3.new(w.width, w.radius * 2, w.radius * 2)
			p.CFrame = target
			p.Color = PLACEHOLDER_TYRE
			p.Material = Enum.Material.SmoothPlastic
			p.TopSurface = Enum.SurfaceType.Smooth
			p.BottomSurface = Enum.SurfaceType.Smooth
			-- an asset whose tyres are merged into the body mesh already shows its wheels: the
			-- placeholder only carries the joint, so it must not draw a second set over them
			if fromAsset then
				p.Transparency = 1
				p.CastShadow = false
			end
			part = p
		end
		local wheel = part :: BasePart
		wheel.Name = "Wheel_" .. w.name
		visual(wheel)
		wheel.Parent = wheelFolder
		local source = w.source
		if source and source ~= wheel and source:IsA("Model") then
			source:Destroy()
		end
		local joint = Instance.new("Motor6D")
		joint.Name = "Joint"
		joint.Part0 = chassis
		joint.Part1 = wheel
		joint.C0 = CFrame.new(w.pos - chassisCF.Position)
		joint.C1 = w.rot:Inverse()
		joint.Parent = wheel
	end
	wheelFolder.Parent = model

	-- bikes: the crank (BodyKit model "Crank", PrimaryPart CrankAxle) turns on a Motor6D about
	-- BodyRoot's X axis and each pedal rides its own Motor6D so it stays level; VehicleFX drives
	-- them. The joint frames are axis-aligned with BodyRoot (C0 a translation only).
	local moving: { [BasePart]: boolean } = {}
	if bike then
		local crank = body:FindFirstChild("Crank")
		local axle = if crank then crank:FindFirstChild("CrankAxle") else nil
		if crank and axle and axle:IsA("BasePart") then
			visual(axle)
			moving[axle] = true
			local cj = Instance.new("Motor6D")
			cj.Name = "CrankJoint"
			cj.Part0 = bodyRoot
			cj.Part1 = axle
			cj.C0 = bodyRoot.CFrame:Inverse() * CFrame.new(axle.Position)
			cj.C1 = axle.CFrame:Inverse() * CFrame.new(axle.Position)
			cj.Parent = axle
			for _, d in crank:GetDescendants() do
				if d:IsA("BasePart") and d ~= axle then
					visual(d)
					moving[d] = true
					weld(axle, d, "CrankWeld")
				end
			end
		end
		for _, name in { "PedalL", "PedalR" } do
			local pedal = body:FindFirstChild(name)
			if pedal and pedal:IsA("BasePart") then
				visual(pedal)
				moving[pedal] = true
				local pj = Instance.new("Motor6D")
				pj.Name = "PedalJoint"
				pj.Part0 = bodyRoot
				pj.Part1 = pedal
				pj.C0 = bodyRoot.CFrame:Inverse() * CFrame.new(pedal.Position)
				pj.C1 = pedal.CFrame:Inverse() * CFrame.new(pedal.Position)
				pj.Parent = pedal
			end
		end
	end

	-- helicopters: the main rotor (BodyKit model "MainRotor", PrimaryPart RotorHub) turns on a
	-- Motor6D about BodyRoot's Y axis and the tail rotor ("TailRotor", PrimaryPart TailHub) about
	-- its X axis; VehicleFX drives them from the rotor speed. Axis-aligned joint frames, as the crank's.
	if spec.heli then
		for _, r in { { "MainRotor", "RotorHub", "RotorJoint" }, { "TailRotor", "TailHub", "TailRotorJoint" } } do
			local rotor = body:FindFirstChild(r[1])
			local hub = if rotor then rotor:FindFirstChild(r[2]) else nil
			if rotor and hub and hub:IsA("BasePart") then
				visual(hub)
				moving[hub] = true
				local rj = Instance.new("Motor6D")
				rj.Name = r[3]
				rj.Part0 = bodyRoot
				rj.Part1 = hub
				rj.C0 = bodyRoot.CFrame:Inverse() * CFrame.new(hub.Position)
				rj.C1 = hub.CFrame:Inverse() * CFrame.new(hub.Position)
				rj.Parent = hub
				for _, d in rotor:GetDescendants() do
					if d:IsA("BasePart") and d ~= hub then
						visual(d)
						moving[d] = true
						weld(hub, d, "RotorWeld")
					end
				end
			end
		end
	end

	-- body: every remaining part welded to BodyRoot
	tint(player, body, not fromAsset, raceTeam)
	model:SetAttribute("GoldLivery", hasGold(player)) -- the livery it was painted with (refreshLivery)
	model:SetAttribute("SeasonTrim", (select(2, trimOf(player)))) -- and the season trim
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") and not moving[d] then
			visual(d)
			weld(bodyRoot, d, "BodyWeld")
		end
	end
	body.Parent = model

	local seat = Instance.new("Seat")
	seat.Name = "DriverSeat"
	seat.Size = BodyKit.SEAT_SIZE
	seat.CFrame = seatCF
	seat.Transparency = 1
	visual(seat)
	seat.Parent = model
	weld(chassis, seat, "SeatMount")

	-- the get-back-in prompt on every vehicle (E gets out, so E gets back in)
	local prompt = makePrompt(seat, v, mode)

	-- the model can reach a client in pieces (a first spawn just after joining), and the clients
	-- read it once: these counts say when it has all arrived (DriveController, VehicleFX)
	local joints, riders = 0, 0
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			joints += 1
		elseif d:IsA("Attachment") and string.sub(d.Name, 1, 5) == "Rider" then
			riders += 1
		end
	end
	model:SetAttribute("Mounts", #wheels)
	model:SetAttribute("Joints", joints)
	model:SetAttribute("RiderPoints", riders)

	CollectionService:AddTag(model, "Vehicle")
	return model, chassis, seat, prompt
end

-- ─────────────────────────────── seating ───────────────────────────────

-- The helmet comes off with everything else restoreCharacter undoes: the seat emptied (getting
-- out, a death, a respawn), the car removed, or a new sit (which puts it back on).
local function takeHelmet(car: Car)
	local conn = car.helmetConn
	if conn then
		conn:Disconnect()
		car.helmetConn = nil
	end
	local char = car.helmetChar
	if char then
		car.helmetChar = nil
		Helmet.remove(char)
	end
end

-- The driver's helmet in the car's own paint (the team livery or the Gold Livery as painted, so
-- the driver matches the car), the BodyKit defaults on a placeholder body.
local function helmetColours(car: Car): Helmet.Colours
	local found: { [string]: Color3 } = {}
	local body = car.model:FindFirstChild("Body")
	if body then
		for _, d in body:GetDescendants() do
			if d:IsA("BasePart") then
				local paint = d:GetAttribute("Paint")
				if type(paint) == "string" and found[paint] == nil then
					found[paint] = d.Color
				end
			end
		end
	end
	return {
		primary = found.Primary or BodyKit.DEFAULT_PRIMARY,
		secondary = found.Secondary or BodyKit.DEFAULT_SECONDARY,
		accent = found.Accent or BodyKit.DEFAULT_ACCENT,
	}
end

local function giveHelmet(car: Car, char: Model)
	takeHelmet(car)
	if not Helmet.wears(car.vehicle.class) or not Helmet.put(char, helmetColours(car)) then
		return
	end
	car.helmetChar = char
	car.helmetConn = char.ChildAdded:Connect(function(d: Instance)
		-- an accessory's Handle and weld can arrive a moment after it
		task.defer(function()
			local head = char:FindFirstChild("Head")
			if car.helmetChar == char and head and head:IsA("BasePart") and Helmet.onHead(d, head) then
				Helmet.hide(d)
			end
		end)
	end)
end

local function restoreCharacter(car: Car)
	takeHelmet(car)
	local conn = car.charConn
	if conn then
		conn:Disconnect()
		car.charConn = nil
	end
	for part, was in car.massless do
		if part.Parent then
			part.Massless = was
			part.CollisionGroup = "Character" -- as Laps.setupCharacter gives every character part
		end
	end
	table.clear(car.massless)
end

-- The seated driver must not move the centre of mass, nor catch on anything the car passes
-- through: in the Driver group (Physics) a boulder or a tyre stack (FootBarrier) never meets the
-- driver's head or torso and stops or flips the car around them.
local function makeMassless(car: Car, char: Instance)
	restoreCharacter(car)
	local function add(d: Instance)
		if d:IsA("BasePart") and car.massless[d] == nil then
			car.massless[d] = d.Massless
			d.Massless = true
			d.CollisionGroup = "Driver"
		end
	end
	for _, d in char:GetDescendants() do
		add(d)
	end
	car.charConn = char.DescendantAdded:Connect(function(d: Instance)
		add(d)
		-- Laps.setupCharacter's own DescendantAdded may run after this one and put it back
		task.defer(function()
			if d:IsA("BasePart") and car.massless[d] ~= nil then
				d.CollisionGroup = "Driver"
			end
		end)
	end)
end

local function destroyCar(car: Car)
	if car.destroyed then
		return
	end
	car.destroyed = true
	local player = car.player
	if active[player] == car then
		active[player] = nil
		player:SetAttribute("Vehicle", nil)
	end
	restoreCharacter(car)
	for _, c in car.connections do
		c:Disconnect()
	end
	car.model:Destroy()
end

local function destroyActive(player: Player)
	local car = active[player]
	if car then
		destroyCar(car)
	end
end

local function unseat(seat: Seat)
	local sw = seat:FindFirstChild("SeatWeld")
	if sw then
		sw:Destroy()
	end
	local occ = seat.Occupant
	if occ then
		occ.Sit = false
	end
end

local function giveOwnership(car: Car)
	if car.destroyed or car.chassis.Anchored or not car.player.Parent then
		return
	end
	pcall(function()
		car.chassis:SetNetworkOwner(car.player)
	end)
end

local GROUND_BARRIERS = 8 -- CarBarrier walls a ground ray may pass through before it gives up

-- The ground a vehicle would stand on, straight down from `origin` for `reach` studs: what a car
-- collides with (the Car group: never another vehicle or a character), and never one of the
-- invisible CarBarrier walls along the rails and the circuit (DriveController.cast: they are not
-- road), which the ray goes on through. Water counts (the callers refuse it themselves). `own` is
-- the vehicle's model when it already stands in the world (it is never its own ground).
local function groundRayFrom(own: Instance?, origin: Vector3, reach: number): RaycastResult?
	local ignore: { Instance } = {}
	if own then
		table.insert(ignore, own)
	end
	for _, name in { "Vehicles", "GhostCars" } do
		local f = workspace:FindFirstChild(name)
		if f then
			table.insert(ignore, f)
		end
	end
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.CollisionGroup = "Car"
	params.IgnoreWater = false
	for _ = 1, GROUND_BARRIERS do
		params.FilterDescendantsInstances = ignore
		local hit = workspace:Raycast(origin, Vector3.new(0, -reach, 0), params)
		if not hit or hit.Instance.CollisionGroup ~= "CarBarrier" then
			return hit
		end
		table.insert(ignore, hit.Instance)
	end
	return nil
end

local function groundRay(car: Car, origin: Vector3, reach: number): RaycastResult?
	return groundRayFrom(car.model, origin, reach)
end

-- No ground within PARK_PROBE under the vehicle's pivot (the ground under its centre): it is high
-- in the air (off a jump or a bridge, flying, or dropping after LAND).
local function farAboveGround(car: Car): boolean
	return groundRay(car, car.model:GetPivot().Position + Vector3.new(0, 3, 0), PARK_PROBE + 3) == nil
end

-- A bike left at speed, leaned over or in the air stands upright on the ground under it, facing
-- the way it went (the model's pivot is the ground under its centre), instead of freezing in
-- whatever pose it had. A car is only moved when it was left in the air (its pivot more than
-- EXIT_AIR over the ground) or tipped past PARK_UPRIGHT: one sitting on its wheels, on a slope
-- or a bank too, stays exactly where it stopped. Returns false when there is no ground within
-- PARK_PROBE, only ground too steep to stand on with the vehicle in the air over it, or ground no
-- vehicle is left on (noParking: the sea, the closed GP circuit, a locked paddock); onVacant then
-- sets it down with the long probe, or sends it back.
-- A parked vehicle's frame with its pivot (the ground under its centre) at `p`, facing the flat
-- unit `look`, on ground facing `normal`: its look tilted into the slope so neither the nose nor
-- the tail sinks into a hill; a car also rolls with a side slope (up = the normal), a bike stays
-- upright (no lean).
local function groundFrame(p: Vector3, look: Vector3, normal: Vector3, bike: boolean): CFrame
	local n = if normal.Magnitude > 1e-3 and normal.Y > 0.05 then normal.Unit else Vector3.yAxis
	local along = look - n * look:Dot(n)
	if along.Magnitude < 1e-3 then
		return CFrame.lookAt(p, p + look)
	end
	along = along.Unit
	return CFrame.lookAt(p, p + along, if bike then Vector3.yAxis else n)
end

-- (below: why a vehicle may not stand on the ground `hit` found under it, nil when it may)
local noParking: (car: Car, hit: RaycastResult) -> string?

local function standParked(car: Car): boolean
	local cf = car.model:GetPivot()
	local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	if look.Magnitude < 0.1 then
		-- nose straight up or down: the roof points back or forward
		local up = if cf.LookVector.Y > 0 then -cf.UpVector else cf.UpVector
		look = Vector3.new(up.X, 0, up.Z)
		if look.Magnitude < 0.1 then
			return true
		end
	end
	local bike = car.vehicle.seat == "Bike"
	local hit = groundRay(car, cf.Position + Vector3.new(0, 3, 0), PARK_PROBE + 3)
	if not hit or noParking(car, hit) ~= nil then
		-- (the sea, the closed GP circuit or a locked paddock under a flyer left hovering at its
		-- flight floor there: never parked on it; setDownForExit refuses it too, so it goes back)
		return false
	end
	if hit.Normal.Y <= AIR_EXIT_FLAT then
		-- too steep to stand a vehicle on: one already resting on it stays as it is; one left in
		-- the air over it (off a crest onto a cliff face) goes to setDownForExit like one with
		-- nothing under it, never left anchored in mid-air
		return cf.Position.Y - hit.Position.Y <= EXIT_AIR
	end
	if not bike and cf.UpVector.Y >= PARK_UPRIGHT and cf.Position.Y - hit.Position.Y <= EXIT_AIR then
		return true -- on its wheels
	end
	car.model:PivotTo(groundFrame(hit.Position, look.Unit, hit.Normal, bike))
	return true
end

-- (below: sets a vehicle down on the ground under it with the long probe, flight off)
local setDownForExit: (car: Car) -> string?

-- A parked Roam car stays until its owner has been away from it (no character, or farther than
-- ROAM_PARK_REACH) for ROAM_PARK_SECONDS in a row; getting back in ends the watch.
local function watchRoamPark(car: Car, stamp: number)
	task.spawn(function()
		local awaySince: number? = nil
		while not car.destroyed and car.vacantSince == stamp do
			task.wait(ROAM_PARK_POLL)
			if car.destroyed or car.vacantSince ~= stamp then
				return
			end
			local _, _, root = aliveHumanoid(car.player)
			local near = root ~= nil and (root.Position - car.chassis.Position).Magnitude <= ROAM_PARK_REACH
			if near then
				awaySince = nil
			else
				local now = os.clock()
				local since = awaySince or now
				awaySince = since
				if now - since >= ROAM_PARK_SECONDS then
					destroyCar(car)
					return
				end
			end
		end
	end)
end

local function onVacant(car: Car)
	car.player:SetAttribute("Vehicle", nil)
	-- nobody in it: every client switches its engine sound off (VehicleFX) until someone gets back in
	car.model:SetAttribute("Parked", true)
	local stamp = os.clock()
	car.vacantSince = stamp
	car.wetSince = nil
	local bike = car.vehicle.seat == "Bike"
	-- every vehicle parks where it stopped and gives the driver a way back in (E), as a bike always
	-- did; a race car on the grid or circuit stays as it is
	car.chassis.AssemblyLinearVelocity = Vector3.zero
	car.chassis.AssemblyAngularVelocity = Vector3.zero
	car.chassis.Anchored = true
	if car.vehicle.flying or car.vehicle.heli then
		-- left without the Exit remote (a reset or a death in flight): flight off, so a parked
		-- flyer never keeps its rotors spinning or its wheels folded as fans; it takes off again
		-- from the ground when its driver gets back in and presses F
		car.model:SetAttribute("Flying", false)
	end
	if car.mode ~= "Race" and not standParked(car) then
		-- nothing under it within PARK_PROBE (a driver who died in flight, one who got out of a car
		-- falling off a bridge): set it down on the ground straight under it, flight off, rather
		-- than leave it anchored in the sky; over the sea or a cliff face it goes back instead
		if setDownForExit(car) ~= nil then
			destroyCar(car)
			return
		end
	end
	local prompt = car.prompt
	if prompt then
		prompt.Enabled = true
	end
	if car.mode == "Roam" then
		watchRoamPark(car, stamp)
		return
	end
	if car.mode ~= "Race" then
		return -- a plot car or bike stays parked (Drive / Ride prompt) until Garage sends it back
	end
	-- RaceService stamps RaceDone once the driver has taken the flag (or the race is classified)
	if car.player.Parent and car.model:GetAttribute("RaceDone") ~= true then
		local back = if bike then "Get back on your bike" else "Get back in your car"
		notify(car.player, ("%s within %d seconds or you retire from the race"):format(back, REENTER_SECONDS), "Bad")
	end
	task.delay(REENTER_SECONDS, function()
		if car.vacantSince == stamp and car.seat.Occupant == nil then
			destroyCar(car)
		end
	end)
end

local function onOccupant(car: Car)
	if car.destroyed then
		return
	end
	local occ = car.seat.Occupant
	if occ then
		local char = occ.Parent
		if char ~= car.player.Character then
			unseat(car.seat) -- only the owner drives (seats are CanTouch = false, so this is a backstop)
			return
		end
		makeMassless(car, char :: Instance)
		if char and char:IsA("Model") then
			giveHelmet(car, char)
		end
		car.vacantSince = nil
		car.model:SetAttribute("Parked", nil)
		local prompt = car.prompt
		if prompt then
			prompt.Enabled = false
		end
		car.player:SetAttribute("Vehicle", car.vehicle.id)
	else
		restoreCharacter(car)
		onVacant(car)
	end
end

-- Seat the owner in their car (spawn, or re-entry during a race). Yields briefly if they sit elsewhere.
local function seatDriver(car: Car, hum: Humanoid): boolean
	if hum.SeatPart and hum.SeatPart ~= car.seat then
		local other = hum.SeatPart
		if other and other:IsA("Seat") then
			unseat(other)
		else
			hum.Sit = false
		end
		task.wait()
	end
	if car.destroyed or hum.Health <= 0 or hum.Parent ~= car.player.Character then
		return false
	end
	car.seat:Sit(hum)
	car.lastPos = nil
	car.lastCheck = os.clock()
	car.strikes = 0
	car.strikePos = nil
	-- A parked car is anchored where it stopped. Let go at once, it falls onto its belly (the
	-- chassis is its only collider) in the frames before the driver's client starts driving it,
	-- and the client's settle pivots it back up to its ride height: a 0.5-0.8 stud hop. Held for
	-- REENTER_HANDOFF, the release reaches the client that long after the seat weld, so its drive
	-- session is already running and holds the car up from the first free step.
	if car.chassis.Anchored then
		task.wait(REENTER_HANDOFF)
		if car.destroyed or car.seat.Occupant ~= hum then
			return false -- got out again, or never sat: it stays parked
		end
	end
	car.chassis.Anchored = false
	giveOwnership(car)
	return true
end

-- Build, place and seat (spec §5 order: build anchored → PivotTo → parent → Sit → unanchor → owner).
-- The owner (only) gets back in through the car's prompt.
local function bindPrompt(c: Car, prompt: ProximityPrompt)
	table.insert(c.connections, prompt.Triggered:Connect(function(who: Player)
		if who == c.player and active[c.player] == c and c.seat.Occupant == nil then
			-- a parked plot or island car is only driven while the owner may still use it on
			-- this track (PlayerData.Changed already sends it back on a New Season; a backstop)
			if c.mode == "Plot" or c.mode == "Roam" then
				local ok, why = canUse(c.player, c.vehicle, true)
				if not ok then
					notify(c.player, why or "You can't drive this here", "Bad")
					destroyCar(c)
					return
				end
			end
			local _, h = aliveHumanoid(c.player)
			if h then
				seatDriver(c, h)
			end
		end
	end))
end

-- Roam cars carry the gate (and spawn bay) they belong to.
local function place(player: Player, v: Vehicles.Vehicle, cf: CFrame, mode: Mode, team: string?): Model?
	if busy[player] then
		return nil
	end
	local _, hum = aliveHumanoid(player)
	if not hum then
		return nil
	end
	busy[player] = true
	destroyActive(player)
	local seatPart = hum.SeatPart
	if seatPart then
		if seatPart:IsA("Seat") then
			unseat(seatPart)
		else
			hum.Sit = false
		end
		task.wait()
	end
	-- StreamingEnabled: the client simulates the car (network owner), so the ground under a far
	-- spawn (the GP grid is 600+ studs from the plots) must be streamed in before the seat, or the
	-- car falls through unloaded track and the driver is thrown out
	local root = hum.RootPart
	if workspace.StreamingEnabled and (not root or (root.Position - cf.Position).Magnitude > STREAM_RADIUS) then
		local timeout = if mode == "Roam" and Island then Island.Streaming.requestTimeout else STREAM_TIMEOUT
		pcall(function()
			player:RequestStreamAroundAsync(cf.Position, timeout)
		end)
	end
	local _, hum2 = aliveHumanoid(player)
	if not player.Parent or hum2 ~= hum or active[player] then
		busy[player] = nil
		return nil
	end
	local car: Car? = nil
	local ok, err = pcall(function()
		local model, chassis, seat, prompt = build(player, v, mode, team)
		model:PivotTo(cf)
		model.Parent = folder
		local c: Car = {
			player = player,
			model = model,
			chassis = chassis,
			seat = seat,
			vehicle = v,
			mode = mode,
			prompt = prompt,
			connections = {},
			massless = {},
			charConn = nil,
			helmetChar = nil,
			helmetConn = nil,
			vacantSince = nil,
			strikes = 0,
			strikePos = nil,
			lastPos = nil,
			lastCheck = os.clock(),
			destroyed = false,
			team = team,
			wetSince = nil,
			resetting = false,
		}
		car = c
		active[player] = c
		table.insert(c.connections, seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			onOccupant(c)
		end))
		if prompt then
			bindPrompt(c, prompt)
		end
		seat:Sit(hum)
		chassis.Anchored = false
		giveOwnership(c)
		player:SetAttribute("Vehicle", v.id)
		-- A humanoid that was just pulled out of another car (the race grid from a plot car)
		-- can ignore the first Sit while it leaves its old seat, so
		-- ask again until it takes. If it never does (humanoid busy, character swapped), the
		-- Occupant signal never fires: treat it as an exit so the empty car is cleared (or parked).
		task.spawn(function()
			local deadline = os.clock() + SIT_CHECK
			while os.clock() < deadline do
				task.wait(SIT_RETRY)
				if c.destroyed or active[player] ~= c or seat.Occupant ~= nil or c.vacantSince ~= nil then
					return
				end
				local _, h = aliveHumanoid(player)
				if h then
					if h.SeatPart then
						h.Sit = false -- still linked to the old (destroyed) seat
					end
					seat:Sit(h)
				end
			end
			if not c.destroyed and active[player] == c and seat.Occupant == nil and c.vacantSince == nil then
				onVacant(c)
			end
		end)
	end)
	busy[player] = nil
	if not ok then
		warn("[VehicleService] spawn failed: " .. tostring(err))
		local c = car
		if c then
			destroyCar(c)
		end
		return nil
	end
	local c = car
	return if c then c.model else nil
end

-- ─────────────────────────────── positions ───────────────────────────────

local function plotGrid(plot: Plots.Plot, tier: number, slot: number): CFrame
	local path = TrackPath.get(plot.origin, tier)
	local n = #path.frames
	local back = 4 + slot * 3
	local f = path.frames[((n - back - 1) % n) + 1]
	local lateral = (if slot % 2 == 0 then -1 else 1) * path.track.width * 0.2
	local pos = f.position + f.right * lateral + Vector3.new(0, 0.1, 0)
	return CFrame.lookAt(pos, pos + f.forward)
end

-- `from`: where a speed run began. The reset goes back there when it is up to a quarter lap
-- behind (never forward, and never so far that lap progress would read it as a wrap).
local function circuitReset(pos: Vector3, from: Vector3?): CFrame
	local path = CircuitPath.get()
	local n = #path.frames
	local idx = TrackPath.nearest(path, pos, nil)
	if from then
		local back = TrackPath.nearest(path, from, nil)
		if (idx - back) % n <= n / 4 then
			idx = back
		end
	end
	local f = path.frames[idx]
	local p = f.position + Vector3.new(0, 2, 0)
	return CFrame.lookAt(p, p + f.forward)
end

local function insideWorld(pos: Vector3, ceiling: boolean): boolean
	return math.abs(pos.X) <= World.WORLD_HALF_X
		and math.abs(pos.Z) <= World.WORLD_HALF_Z
		and pos.Y >= -20
		and (not ceiling or pos.Y <= World.FLIGHT_CEILING + 20)
end

local function clampedWorld(pos: Vector3): CFrame
	local hx, hz = World.WORLD_HALF_X, World.WORLD_HALF_Z
	local p = Vector3.new(math.clamp(pos.X, -hx + 10, hx - 10), math.clamp(pos.Y, 10, World.FLIGHT_CEILING), math.clamp(pos.Z, -hz + 10, hz - 10))
	local inward = Vector3.new(-p.X, 0, -p.Z)
	if inward.Magnitude < 1 then
		inward = Vector3.new(0, 0, -1)
	end
	return CFrame.lookAt(p, p + inward.Unit)
end

-- Where a reset puts the car (nil = leave it). Race: the nearest circuit frame (to
-- `from` when given). Plot: the plot grid; the flying car is free in the world, so it is only
-- pulled back inside the world box (or, for speed, stopped where it is).
local function resetCFrame(car: Car, pos: Vector3, outOfBounds: boolean, from: Vector3?): CFrame?
	if car.mode == "Race" then
		return circuitReset(pos, from)
	end
	local plot = Plots.of(car.player)
	local s = PlayerData.get(car.player)
	local sank = pos.Y < -20 and car.model:GetAttribute("Flying") ~= true
	if car.vehicle.flying and not sank then
		if outOfBounds then
			return clampedWorld(pos)
		end
		local look = car.chassis.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = if flat.Magnitude < 0.1 then Vector3.new(0, 0, -1) else flat.Unit
		local p = pos + Vector3.new(0, 2, 0)
		return CFrame.lookAt(p, p + flat)
	end
	if not plot or not s then
		return nil
	end
	return plotGrid(plot, s.derived.trackTier, 0)
end

-- Hold the car still on the server (owner nil, anchored, no velocity) where it is.
local function freeze(chassis: BasePart)
	pcall(function()
		chassis:SetNetworkOwner(nil) -- (errors on an already anchored car, which the server owns)
	end)
	chassis.Anchored = true
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
end

-- `before`: the car as it was when this reset began (default: now). A far Roam reset freezes the
-- car while it streams the target, so it passes whether it was anchored and how fast it was going
-- from before that, and says it already told the driver (roamReset tells them at the freeze).
type ResetBefore = { anchored: boolean, speed: number, notified: boolean }
local function resetCar(car: Car, cf: CFrame, reason: string, before: ResetBefore?)
	local chassis = car.chassis
	-- held anchored while the server owns it: server-side the car has no downforce or suspension
	-- forces, so an unanchored car would drop from the reset height at full gravity
	local anchoredBefore = if before then before.anchored else chassis.Anchored
	-- in the output, so a "rubber banding" report can be matched to the server moving the car
	print(("[VehicleService] reset %s (%s, %s%s) at %.0f studs/s: %s"):format(
		car.player.Name,
		car.vehicle.id,
		car.mode,
		if car.model:GetAttribute("Flying") == true then ", flying" else "",
		if before then before.speed else chassis.AssemblyLinearVelocity.Magnitude,
		reason
	))
	freeze(chassis)
	car.model:PivotTo(cf)
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	car.lastPos = cf.Position
	car.lastCheck = os.clock()
	car.strikes = 0
	car.strikePos = nil
	car.wetSince = nil
	car.model:SetAttribute("ResetAt", workspace:GetServerTimeNow())
	if not (before and before.notified) then
		notify(car.player, reason, "Bad")
	end
	task.delay(OWNER_RETURN_DELAY, function()
		-- a parked vehicle (driver out) stays anchored, as onVacant left it
		if car.destroyed or anchoredBefore or car.vacantSince ~= nil then
			return
		end
		chassis.Anchored = false
		giveOwnership(car)
	end)
end

local function speedLimit(car: Car, flying: boolean): number
	local limit = car.vehicle.vmax
	if flying then
		local ok, spec = pcall(VehicleSpecs.get, car.vehicle.id)
		if ok and spec then
			local flight = spec.flight
			if flight then
				limit = math.max(limit, flight.maxSpeed / S) -- spec is m/s
			end
		end
	end
	return limit * 1.35 + 20
end

-- Why the Grand Prix circuit is closed to a car off a race: a race is on it (RaceService's
-- RaceState from the grid to the winner's grace lap), or it is between races.
local RACE_ON = {
	[Races.States.Grid] = true,
	[Races.States.Lights] = true,
	[Races.States.Racing] = true,
	[Races.States.Finishing] = true,
}
local function circuitClosed(): string
	if RACE_ON[workspace:GetAttribute("RaceState")] then
		return "The Grand Prix circuit is closed during the race"
	end
	return "The Grand Prix circuit is closed between races"
end

-- A flying vehicle on its wheels or skids on the closed GP circuit (off a race; nothing is driven
-- there): when it can fly, its flight comes on where it is, with no teleport, and the client's
-- flight floor (DriveController flightFloor) lifts it smoothly to CIRCUIT_FLOOR over the surface
-- (owner, 2026-11-24: fly over it, never drive on it, no snapping). Without the pass it is lifted
-- clear as before (frozen, CIRCUIT_LIFT up, flight off: it comes down off the zone's edge).
local function liftOffCircuit(car: Car, pos: Vector3)
	local s = PlayerData.get(car.player)
	if car.vehicle.heli or (s and s.passes.FlyingCar) then
		if car.model:GetAttribute("Flying") ~= true then
			car.model:SetAttribute("Flying", true)
			notify(car.player, circuitClosed() .. ": fly off it", "Info")
		end
		return
	end
	local look = car.chassis.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude < 0.1 then Vector3.new(0, 0, -1) else flat.Unit
	local p = Vector3.new(pos.X, CircuitPath.SURFACE_Y + CIRCUIT_LIFT, pos.Z)
	resetCar(car, CFrame.lookAt(p, p + flat), circuitClosed())
end

-- Over the Grand Prix circuit zone at any height (its surface-height test, CIRCUIT_KEEP_OUT wider):
-- where a flying vehicle may not land, switch its flight off or set down for an exit.
local function overCircuit(pos: Vector3): boolean
	return CircuitPath.contains(Vector3.new(pos.X, CircuitPath.SURFACE_Y, pos.Z), CIRCUIT_KEEP_OUT)
end

-- Over another team's paddock whose door keeps `player` out (Plots door rule), at any height: a
-- flyer may fly over it but not land, switch its flight off or set down for an exit there (the
-- door would only send it out to the promenade a moment later).
local CLOSED_PADDOCK = "You can't land in that paddock"
local function overClosedPaddock(player: Player, pos: Vector3): boolean
	local plot = Plots.at(pos)
	return plot ~= nil and not Plots.isAllowed(plot, player)
end

-- Over the open sea, where the client's flight floor (DriveController flightFloor) holds a flyer
-- SEA_FLOOR over the water, so nothing can come down there: isWater ground with the water itself
-- (or nothing) straight under the vehicle. A bridge or a deck over the water is ground.
local SEA = "You can't land on the sea"
local function overSea(car: Car): boolean
	local p = car.chassis.Position
	if Island == nil or IslandShape == nil or not IslandShape.isWater(p.X, p.Z) then
		return false
	end
	local hit = groundRay(car, p, AIR_EXIT_PROBE)
	return hit == nil or hit.Material == Enum.Material.Water or hit.Position.Y < Island.WATER_Y + 0.5
end

-- The Sky Shuttle drifting out over the open sea with its rotors off (STOP ROTORS near a coast or
-- on a deck over the water): the flight floor holds it there, so its rotors come back on, as over
-- the circuit. Free roam (guardRoam) and a Plot car off its plot while free roam is shut (guardCar).
-- True when it did.
local function seaDrift(car: Car, flying: boolean): boolean
	if not car.vehicle.heli or flying or not overSea(car) then
		return false
	end
	car.model:SetAttribute("Flying", true)
	notify(car.player, SEA, "Info")
	return true
end

-- Over the crater's lava lake (the ground straight under the vehicle is the lava, not the Crater
-- Road causeway across it): no landing or rotors off there, as no vehicle is parked on it
-- (noParking) and Roam.rule sends anything that touches it back to the causeway.
local LAVA = "You can't land on the lava"
local function overLava(car: Car): boolean
	if IslandShape == nil then
		return false
	end
	local hit = groundRay(car, car.chassis.Position, AIR_EXIT_PROBE)
	if not hit then
		return false
	end
	local p = hit.Position
	return IslandShape.lavaAt(p.X, p.Y + 1, p.Z)
end

-- One speed sample: true once the over-limit samples (with decay) reach SPEED_STRIKES. `flat`
-- measures the horizontal component only (Roam: a long fall off a mountain never strikes).
local function speedStrike(car: Car, pos: Vector3, now: number, flying: boolean, flat: boolean): boolean
	local dt = math.max(1e-3, now - car.lastCheck)
	local prev = car.lastPos
	local vel = car.chassis.AssemblyLinearVelocity
	local speed, moved
	if flat then
		speed = math.sqrt(vel.X * vel.X + vel.Z * vel.Z)
		moved = if prev then math.sqrt((pos.X - prev.X) ^ 2 + (pos.Z - prev.Z) ^ 2) / dt else 0
	else
		speed = vel.Magnitude
		moved = if prev then (pos - prev).Magnitude / dt else 0
	end
	car.lastPos = pos
	car.lastCheck = now
	if math.max(speed, moved) > speedLimit(car, flying) then
		if car.strikes == 0 then
			car.strikePos = prev or pos -- the last sample before the run
		end
		car.strikes += 1
		return car.strikes >= SPEED_STRIKES
	elseif car.strikes > 0 then
		-- decay, not clear: fast bursts split by single slow samples still add up
		car.strikes -= 1
		if car.strikes == 0 then
			car.strikePos = nil
		end
	end
	return false
end

-- A seated driver always simulates their own car.
local function keepOwner(car: Car, occ: Humanoid?)
	if occ then
		local okOwner, owner = pcall(function()
			return car.chassis:GetNetworkOwner()
		end)
		if okOwner and owner ~= car.player then
			giveOwnership(car)
		end
	end
end

-- ─────────────────────────────── free roam ───────────────────────────────
-- The rules are pure (numbers in, a decision or a CFrame out) and live in VehicleService.Roam, so
-- they can be checked offline against the real island data and roads; guardRoam applies them.

export type RoamState = { wetSince: number? }

local Roam = {}
VehicleService.Roam = Roam

local function flatUnit(x: number, z: number): (number, number)
	local m = math.sqrt(x * x + z * z)
	if m < 1e-3 then
		return 0, -1
	end
	return x / m, z / m
end

-- (tx, tz) or its reverse, whichever is closer to the heading (hx, hz).
local function along(tx: number, tz: number, hx: number, hz: number): (number, number)
	if tx * hx + tz * hz < 0 then
		return -tx, -tz
	end
	return tx, tz
end

local function frame(x: number, y: number, z: number, dx: number, dz: number): CFrame
	local p = Vector3.new(x, y, z)
	return CFrame.lookAt(p, p + Vector3.new(dx, 0, dz))
end

-- The hub box (the plots, the circuit, the promenades and the channels round them), any height.
function Roam.inHubBox(x: number, z: number): boolean
	local hub = Island.Hub
	return math.abs(x) < hub.resetHalfX and math.abs(z) < hub.resetHalfZ
end

-- Spawn bay b of gate g: its centre on the deck top, facing out across the plaza to the Bayshore.
function Roam.bayCFrame(g: number, b: number): CFrame
	local x, y, z, heading = IslandShape.gateBay(g, b)
	local h = math.rad(heading)
	return frame(x, y + 0.1, z, math.cos(h), math.sin(h))
end

-- The paddock roads (Config/World PaddockRoad, Config/Island CarBridges): along each promenade's
-- centre line z = +-road.z, from one gate plaza's Bayshore edge to the other's, in three parts: the
-- promenade road (|x| <= road.halfX, top road.y), the car bridge over the channel (rising to the
-- plaza's quay edge) and the lane across the plaza's cross-fall to the Bayshore.
local ROAD = World.PaddockRoad
local function paddockRoadY(ax: number): number
	local B = Island.CarBridges
	if ax <= B.xHub then
		return ROAD.y
	elseif ax <= B.xGate then
		return B.yHub + (B.yGate - B.yHub) * (ax - B.xHub) / (B.xGate - B.xHub)
	end
	local g = Island.Gates[1]
	return g.yQuay + (g.yKerb - g.yQuay) * math.clamp((ax - g.quayX) / (g.kerbX - g.quayX), 0, 1)
end

-- On a paddock road's surface footprint (x, z), any height.
function Roam.onPaddockRoad(x: number, z: number): boolean
	return math.abs(x) <= Island.Gates[1].kerbX and math.abs(math.abs(z) - ROAD.z) <= Island.CarBridges.width / 2
end

-- The nearest paddock road point to (x, z): the right-hand lane's centre (driving on the right),
-- ROAM_RESET_LIFT over the surface, facing along the road the way closer to the heading (hx, hz).
function Roam.hubTarget(x: number, z: number, hx: number, _hz: number): CFrame
	local zc = (if z < 0 then -1 else 1) * ROAD.z
	local kx = Island.Gates[1].kerbX - ROAD.lane
	local px = math.clamp(x, -kx, kx)
	local dx = if hx < 0 then -1 else 1
	-- the right of a driver heading +x is +z
	local pz = zc + dx * ROAD.lane / 2
	return frame(px, paddockRoadY(math.abs(px)) + ROAM_RESET_LIFT, pz, dx, 0)
end

-- On the south viewing terrace (World.Terrace, TERRACE_PAD wider): the opening in the south
-- promenade wall onto it is level with the road, so a car can drive in, and the circuit rule sends
-- it back.
local TERRACE = World.Terrace
local TERRACE_PAD = 4
function Roam.onTerrace(x: number, z: number): boolean
	return x >= TERRACE.gapX0 - TERRACE_PAD and x <= TERRACE.gapX1 + TERRACE_PAD and z >= TERRACE.terraceZ0 - TERRACE_PAD and z <= TERRACE.terraceZ1 + TERRACE_PAD
end

-- What the guard does with a Roam car at (x, y, z) this tick (island spec §6.4, §6.5): nil (nothing),
-- "circuit" (a ground car on the Grand Prix circuit zone, inside the promenade walls: back on the
-- promenade road), "flight" (a flying car clamped back into the flight box), "bounds" (off the map,
-- or under MAP_FLOOR), "lava", or "water" (a ground car wet for ROAM_WATER_SECONDS: under
-- WATER_Y + 4 over water off the paddock roads, or under WATER_Y - 4 anywhere). state.wetSince
-- carries the timer.
function Roam.rule(state: RoamState, x: number, y: number, z: number, flying: boolean, now: number): string?
	local W = Island.WATER_Y
	if flying then
		state.wetSince = nil
		-- (the client eases a flyer to a stop 20 inside the sides: past them plus this slack only
		-- when the client's soft wall did not run)
		local half = Island.FLIGHT_HALF + ROAM_FLIGHT_EDGE_SLACK
		if math.abs(x) > half or math.abs(z) > half or y > Island.FLIGHT_CEILING + ROAM_FLIGHT_SLACK or y < W - ROAM_WATER_UNDER then
			return "flight"
		end
	elseif math.abs(x) > Island.MAP_HALF or math.abs(z) > Island.MAP_HALF or y < Island.MAP_FLOOR then
		state.wetSince = nil
		return "bounds"
	end
	if not flying and math.abs(x) <= World.CIRCUIT_HALF_X and math.abs(z) < World.PROMENADE_INNER - 2 then
		state.wetSince = nil
		return "circuit"
	end
	if IslandShape.lavaAt(x, y, z) then
		state.wetSince = nil
		return "lava"
	end
	if flying then
		return nil
	end
	local wet = y < W - ROAM_WATER_UNDER or (y < W + ROAM_WATER_OVER and not Roam.onPaddockRoad(x, z) and IslandShape.isWater(x, z))
	if not wet then
		state.wetSince = nil
		return nil
	end
	local since = state.wetSince or now
	state.wetSince = since
	if now - since >= ROAM_WATER_SECONDS then
		state.wetSince = nil
		return "water"
	end
	return nil
end

-- The nearest road within `reach` of (x, z): on its centreline at that station, ROAM_RESET_LIFT
-- over the surface, facing along the road the way closer to the heading (hx, hz). nil: none.
function Roam.roadTarget(x: number, z: number, hx: number, hz: number, reach: number): CFrame?
	local path, s = RoadPath.nearest(x, z, reach)
	if not path then
		return nil
	end
	local px, _, pz, tx, tz = RoadPath.eval(path, s)
	local dx, dz = along(tx, tz, hx, hz)
	return frame(px, RoadPath.surfaceY(path, s, 0) + ROAM_RESET_LIFT, pz, dx, dz)
end

-- The nearest depot pad (all Island.Pads are depots): its centre, ROAM_RESET_LIFT over the top.
function Roam.depotTarget(x: number, z: number, hx: number, hz: number): CFrame
	local best: any = nil
	local bd = math.huge
	for _, pad in Island.Pads do
		if pad.depot then
			local d = (pad.x - x) ^ 2 + (pad.z - z) ^ 2
			if d < bd then
				best, bd = pad, d
			end
		end
	end
	if not best then
		return Roam.bayCFrame(1, 1)
	end
	local dx, dz = flatUnit(hx, hz)
	return frame(best.x, best.y + ROAM_RESET_LIFT, best.z, dx, dz)
end

-- Out of bounds, water and speed: in the hub box the paddock road; elsewhere the nearest road
-- within ROAM_ROAD_REACH, else the nearest pad.
function Roam.resetTarget(x: number, z: number, hx: number, hz: number): CFrame
	if Roam.inHubBox(x, z) then
		return Roam.hubTarget(x, z, hx, hz)
	end
	return Roam.roadTarget(x, z, hx, hz, ROAM_ROAD_REACH) or Roam.depotTarget(x, z, hx, hz)
end

-- A car called up away from the player's own plot: the nearest road to (x, z) within `reach`,
-- the paddock roads included. nil: no road that close.
function Roam.spawnTarget(x: number, z: number, hx: number, hz: number, reach: number): CFrame?
	local hub = Roam.hubTarget(x, z, hx, hz)
	local hd = (hub.Position.X - x) ^ 2 + (hub.Position.Z - z) ^ 2
	local road = Roam.roadTarget(x, z, hx, hz, reach)
	local rd = if road then (road.Position.X - x) ^ 2 + (road.Position.Z - z) ^ 2 else math.huge
	if hd <= reach * reach and hd <= rd then
		return hub
	end
	return road
end

-- Sample indices of the Crater Road on the lava causeway, ROAM_CAUSEWAY_END inside its ends. The
-- causeway is the longest run of the road's PVIs locked at Volcano.causewayY (the level anchors
-- over the lake). Found once from the road itself.
local causewayI0: number? = nil
local causewayI1: number? = nil
local function causewaySpan(path: any): (number?, number?)
	if causewayI0 == nil then
		local V = Island.Volcano
		local s0, s1 = math.huge, -math.huge
		local k = 1
		while k <= #path.pvS do
			local j = k
			while j <= #path.pvS and math.abs(path.pvY[j] - V.causewayY) < 1e-3 do
				j += 1
			end
			if j - 1 > k and path.pvS[j - 1] - path.pvS[k] > s1 - s0 then
				s0, s1 = path.pvS[k], path.pvS[j - 1]
			end
			k = math.max(j, k + 1)
		end
		local i0, i1 = 0, -1
		for i = 1, path.n do
			local s = path.ss[i]
			if s >= s0 + ROAM_CAUSEWAY_END and s <= s1 - ROAM_CAUSEWAY_END then
				if i0 == 0 then
					i0 = i
				end
				i1 = i
			end
		end
		causewayI0, causewayI1 = i0, i1
	end
	if causewayI0 == 0 then
		return nil, nil
	end
	return causewayI0, causewayI1
end

-- Lava: the nearest Crater Road station on the causeway (nil if the road has none).
function Roam.lavaTarget(x: number, z: number, hx: number, hz: number): CFrame?
	local path = RoadPath.get("crater")
	if not path then
		return nil
	end
	local i0, i1 = causewaySpan(path)
	if not i0 or not i1 then
		return nil
	end
	local bs, bd = path.ss[i0], math.huge
	for i = i0, i1 do
		local d = (path.xs[i] - x) ^ 2 + (path.zs[i] - z) ^ 2
		if d < bd then
			bs, bd = path.ss[i], d
		end
	end
	local px, _, pz, tx, tz = RoadPath.eval(path, bs)
	local dx, dz = along(tx, tz, hx, hz)
	return frame(px, RoadPath.surfaceY(path, bs, 0) + ROAM_RESET_LIFT, pz, dx, dz)
end

-- A flying car back inside the flight box (terrain-aware): |x|, |z| <= FLIGHT_HALF - 10, y no higher
-- than FLIGHT_CEILING and at least ROAM_FLIGHT_FLOOR over the ground or the sea surface. Pulled in
-- from a side it faces straight back in across that side (both sides at a corner), else it keeps
-- its heading.
function Roam.flightClamp(x: number, y: number, z: number, hx: number, hz: number): CFrame
	local h = Island.FLIGHT_HALF - 10
	local cx, cz = math.clamp(x, -h, h), math.clamp(z, -h, h)
	local ground = math.max(IslandShape.height(cx, cz), Island.WATER_Y)
	local cy = math.max(ground + ROAM_FLIGHT_FLOOR, math.min(y, Island.FLIGHT_CEILING))
	local dx, dz
	if cx ~= x or cz ~= z then
		dx, dz = flatUnit(if cx ~= x then -math.sign(x) else 0, if cz ~= z then -math.sign(z) else 0)
	else
		dx, dz = flatUnit(hx, hz)
	end
	return frame(cx, cy, cz, dx, dz)
end

-- Roam resets: a near one at once; a far one (over Island.Streaming.farReset) freezes the car,
-- tells the driver why at once (not after the wait: a car stopped dead with no word reads as a
-- bug), streams the target in for the driver in its own task for at most ROAM_RESET_STREAM_WAIT,
-- then moves it. The guard skips the car meanwhile (car.resetting). The wait is shorter than a
-- spawn's: PauseOutsideLoadedArea holds the driver if the car lands before the ground has loaded.
local ROAM_RESET_STREAM_WAIT = 3
local function roamReset(car: Car, cf: CFrame, reason: string)
	if car.resetting then
		return
	end
	local far = (cf.Position - car.chassis.Position).Magnitude > Island.Streaming.farReset
	if not far or not workspace.StreamingEnabled then
		resetCar(car, cf, reason)
		return
	end
	car.resetting = true
	local before: ResetBefore = {
		anchored = car.chassis.Anchored,
		speed = car.chassis.AssemblyLinearVelocity.Magnitude,
		notified = true,
	}
	freeze(car.chassis)
	notify(car.player, reason, "Bad")
	task.spawn(function()
		pcall(function()
			car.player:RequestStreamAroundAsync(cf.Position, math.min(ROAM_RESET_STREAM_WAIT, Island.Streaming.requestTimeout))
		end)
		car.resetting = false
		if car.destroyed or active[car.player] ~= car then
			return
		end
		resetCar(car, cf, reason, before)
	end)
end

-- Free roam is open: nil, else why not (Config/Island RoamText).
local function roamClosed(): string?
	if not Island then
		return "Free roam is closed on this server"
	end
	if workspace:GetAttribute("IslandReady") ~= true then
		-- the build gave up (IslandError without IslandReady): closed
		local err = workspace:GetAttribute("IslandError")
		if type(err) == "string" and err ~= "" then
			return Island.RoamText.closed
		end
		local p = workspace:GetAttribute("IslandProgress")
		local pct = if type(p) == "number" then math.floor(math.clamp(p, 0, 1) * 100) else 0
		return Island.RoamText.forming:format(pct)
	end
	return nil
end

-- Registered in, or driving, a Grand Prix: why free roam is refused (nil = free to roam). A
-- driver past the flag (RaceFinished, set at the leaderboards: Races.held) is free again while the
-- race finishes (owner, 2026-12-03: "as soon as I finish race boot me back to the hub").
local function inGrandPrix(player: Player): string?
	local current = active[player]
	if current and not current.destroyed and current.mode == "Race" then
		return "You're in a race"
	end
	local entry = player:GetAttribute("RaceEntered")
	if Races.held(entry, entry, player:GetAttribute("RaceFinished")) then
		return "You're entered in the Grand Prix. Leave the race to roam the island"
	end
	return nil
end

-- The Plot / Roam handover at the owner's plot box (no ROAM button): a Plot car that leaves its
-- owner's plot turns into a Roam car (the "Drive" prompt when it is left, the island's flight box
-- and ceiling, the island rules), and a Roam car that comes home turns back into a Plot car. Each
-- switch only changes the mode: the car keeps moving, its driver and its network owner. The client
-- follows the model attribute Mode.
local MODE_NOTE_GAP = 20 -- seconds between two "welcome" toasts for one car
local function switchMode(car: Car, mode: Mode)
	car.mode = mode
	car.strikes = 0
	car.strikePos = nil
	car.wetSince = nil
	car.lastPos = car.chassis.Position
	car.lastCheck = os.clock()
	if mode == "Roam" then
		local prompt = car.prompt
		if prompt then
			prompt.ActionText = if car.vehicle.seat == "Bike" then "Ride" else "Drive"
		else
			local pp = makePrompt(car.seat, car.vehicle, "Roam")
			car.prompt = pp
			bindPrompt(car, pp)
		end
	end
	car.model:SetAttribute("Mode", mode)
	local now = os.clock()
	local last = car.model:GetAttribute("ModeNoteAt")
	if mode == "Roam" and (type(last) ~= "number" or now - last > MODE_NOTE_GAP) then
		car.model:SetAttribute("ModeNoteAt", now)
		-- (the helicopter never laps: Laps.subject)
		local text = if car.vehicle.heli
			then "Free roam! Fly anywhere on the island"
			elseif car.vehicle.flying then "Free roam! Fly anywhere on the island. Laps pay on your own track"
			else "Free roam! Drive anywhere on the island. Laps pay on your own track"
		notify(car.player, text, "Good")
	end
end

-- Another team's paddock whose door keeps the driver out (Plots' door rule): where the car goes
-- and why, or nil. A flyer more than Plots.FLYOVER_HEIGHT over the plot's ground is flying over
-- it and left alone; lower, or on its wheels, it is sent out onto the promenade road outside the
-- fence (its right-hand lane, facing along the road), a flyer at the height it was flying. The
-- guard moves it with resetCar (frozen and server-owned while it moves, ResetAt for the driver's
-- client, the speed sample, the toast once), so Plots leaves a seated driver to this guard.
local function paddockEject(car: Car, pos: Vector3, flying: boolean): (CFrame?, string?)
	local plot = Plots.at(pos)
	if plot == nil or Plots.isAllowed(plot, car.player) then
		return nil, nil
	end
	if flying and pos.Y - plot.origin.Position.Y > Plots.FLYOVER_HEIGHT then
		return nil, nil
	end
	local cf: CFrame
	if Island then
		local look = car.chassis.CFrame.LookVector
		cf = Roam.hubTarget(pos.X, pos.Z, look.X, look.Z)
	else
		cf = Plots.doorOutsideCFrame(plot) + Vector3.new(0, ROAM_RESET_LIFT, 0)
	end
	if flying and pos.Y > cf.Position.Y then
		cf += Vector3.new(0, pos.Y - cf.Position.Y, 0)
	end
	return cf, "That's the " .. plot.team.name .. " team's paddock. Owners only!"
end

-- 4 Hz for a Roam car (after the dead-driver check): home first, then the rules above, then speed
-- and ownership.
local function guardRoam(car: Car, now: number, pos: Vector3, flying: boolean, occ: Humanoid?)
	if car.resetting then
		return
	end
	local plot = Plots.of(car.player)
	if plot and Plots.contains(plot, pos, PLOT_ENTER) and pos.Y >= -20 then
		switchMode(car, "Plot") -- the plot guard takes it from the next check
		return
	end
	if seaDrift(car, flying) then
		return
	end
	local look = car.chassis.CFrame.LookVector
	local hx, hz = look.X, look.Z
	local rule = Roam.rule(car, pos.X, pos.Y, pos.Z, flying, now)
	if rule == "circuit" and car.vehicle.flying then
		local s = PlayerData.get(car.player)
		local canFly = car.vehicle.heli or (s ~= nil and s.passes.FlyingCar == true)
		if not canFly or overCircuit(pos) then
			-- a flyer on its wheels or skids there: flight on in place, no teleport (liftOffCircuit)
			liftOffCircuit(car, pos)
			return
		end
		-- landed in the stadium off the circuit zone (the infield, a grandstand roof): allowed, the
		-- same no-landing area as LAND, STOP ROTORS and getting out (overCircuit), as the plot guard
		rule = nil
	end
	if rule then
		local cf: CFrame
		local reason: string
		if rule == "circuit" then
			-- (driven in off the promenade road through the terrace's opening: the terrace, not the
			-- circuit)
			cf = Roam.hubTarget(pos.X, pos.Z, hx, hz)
			reason = if Roam.onTerrace(pos.X, pos.Z) then "That's the viewing terrace: cars stay on the road" else circuitClosed()
		elseif rule == "flight" then
			cf, reason = Roam.flightClamp(pos.X, pos.Y, pos.Z, hx, hz), "That's the edge of the flying zone"
		elseif rule == "lava" then
			cf = Roam.lavaTarget(pos.X, pos.Z, hx, hz) or Roam.resetTarget(pos.X, pos.Z, hx, hz)
			reason = "Lava! Back on the causeway"
		elseif rule == "water" then
			cf, reason = Roam.resetTarget(pos.X, pos.Z, hx, hz), "Splash! Back on the road"
		else
			cf, reason = Roam.resetTarget(pos.X, pos.Z, hx, hz), "Back on the road!"
		end
		roamReset(car, cf, reason)
		return
	end
	local ejectTo, ejectWhy = paddockEject(car, pos, flying)
	if ejectTo and ejectWhy then
		roamReset(car, ejectTo, ejectWhy)
		return
	end
	if speedStrike(car, pos, now, flying, true) then
		local cf: CFrame
		if flying then
			-- like the plot flying car: stopped where it is
			local dx, dz = flatUnit(hx, hz)
			cf = frame(pos.X, pos.Y + 2, pos.Z, dx, dz)
		else
			local from = car.strikePos or pos
			cf = Roam.resetTarget(from.X, from.Z, hx, hz)
		end
		roamReset(car, cf, "Speed limit exceeded")
	end
	keepOwner(car, occ)
end

-- On foot in the crater's lava lake (stepped off the Crater Road causeway, or dropped into it):
-- straight back onto the causeway with the car rule's toast (Roam.rule "lava"), no damage. A
-- seated driver is the car guard's.
local WALKER_FEET = 3 -- the HumanoidRootPart's centre over the feet
local function guardWalker(player: Player)
	if IslandShape == nil or RoadPath == nil then
		return
	end
	local char, hum, root = aliveHumanoid(player)
	if not char or not hum or not root or hum.SeatPart ~= nil then
		return
	end
	local p = root.Position
	if not IslandShape.lavaAt(p.X, p.Y - WALKER_FEET, p.Z) then
		return
	end
	local look = root.CFrame.LookVector
	-- as the car rule: the causeway, else (no Crater Road built) the nearest road
	local cf = Roam.lavaTarget(p.X, p.Z, look.X, look.Z) or Roam.resetTarget(p.X, p.Z, look.X, look.Z)
	if not cf then
		return
	end
	root.AssemblyLinearVelocity = Vector3.zero
	char:PivotTo(cf + Vector3.new(0, WALKER_FEET, 0))
	notify(player, "Lava! Back on the causeway", "Bad")
end

-- A fast car streams the world ahead of it in, so the driver never reaches the edge of the
-- loaded area (2026-11-19, the owner: "rubber banding" at speed, the streaming pause). The server
-- side is a backstop (the driver's own client can ask with no lag). The server sees a car the driver's client
-- owns STREAM_VIEW_LAG plus the driver's ping behind where it really is (Breakables measured
-- 0.3 s in Studio Play), so the lead is measured from where the car is now, not from where the
-- server last saw it: STREAM_AHEAD_TIME of travel past that (the GP-1 Champion's 184 studs/s
-- asks 515 ahead), at most STREAM_AHEAD_MAX.
local STREAM_AHEAD_SPEED = 60 -- studs/s
local STREAM_AHEAD_TIME = 2.5 -- s of travel ahead of where the car really is
local STREAM_VIEW_LAG = 0.3 -- s the server's view of a driven car runs behind the driver's
local STREAM_PING_MAX = 0.5 -- s of the driver's ping counted on top
local STREAM_AHEAD_MAX = 1000 -- studs (StreamingTargetRadius is 1,024)
local STREAM_AHEAD_EVERY = 0.75 -- s between requests per car
local function streamAhead(car: Car, occ: Humanoid?)
	if not occ or not workspace.StreamingEnabled then
		return
	end
	local v = car.chassis.AssemblyLinearVelocity
	local speed = v.Magnitude
	if speed < STREAM_AHEAD_SPEED then
		return
	end
	local t = os.clock()
	if car.streamAt and t - car.streamAt < STREAM_AHEAD_EVERY then
		return
	end
	car.streamAt = t
	local player = car.player
	local okPing, ping = pcall(function()
		return player:GetNetworkPing()
	end)
	local lag = STREAM_VIEW_LAG + (if okPing and type(ping) == "number" then math.clamp(ping, 0, STREAM_PING_MAX) else 0)
	local at = car.chassis.Position + v * (math.min(STREAM_AHEAD_TIME + lag, STREAM_AHEAD_MAX / speed))
	task.spawn(function()
		pcall(function()
			player:RequestStreamAroundAsync(at, 2)
		end)
	end)
end

-- 4 Hz per car: bounds for the mode, speed, ownership, dead drivers.
local function guardCar(car: Car, now: number)
	if car.destroyed or car.chassis.Anchored or not car.model.Parent then
		return
	end
	local occ = car.seat.Occupant
	streamAhead(car, occ)
	if occ and occ.Health <= 0 then
		unseat(car.seat)
		return
	end
	local chassis = car.chassis
	local pos = chassis.Position
	local flying = car.model:GetAttribute("Flying") == true
	if car.mode == "Roam" then
		if Island then
			guardRoam(car, now, pos, flying, occ)
		end
		return
	end
	local plot = Plots.of(car.player)
	local inside: boolean
	local closedWhy: string? = nil -- a flying Plot car off its plot while free roam is shut: why
	if car.mode == "Plot" and plot and Island and pos.Y >= -20 and not Plots.contains(plot, pos, PLOT_LEAVE) then
		-- off the owner's plot: free roam (no button), unless it is shut or a Grand Prix holds the
		-- player; then the car goes back to its track with the reason (the flying car, while free
		-- roam is shut, keeps the old world box and plot ceiling below)
		local closed = inGrandPrix(car.player) or roamClosed()
		if closed == nil then
			switchMode(car, "Roam")
			return
		end
		if not car.vehicle.flying then
			local cf = resetCFrame(car, pos, true)
			if cf then
				resetCar(car, cf, closed)
			end
			return
		end
		closedWhy = closed
	end
	if car.mode == "Plot" and seaDrift(car, flying) then
		-- (entered in the Grand Prix, its owner's harbour behind the plot is still in its world box)
		return
	end
	if car.mode == "Plot" then
		-- (the flying car off its plot while free roam is shut: a ground car is already back on
		-- its track by now)
		local ejectTo, ejectWhy = paddockEject(car, pos, flying)
		if ejectTo and ejectWhy then
			resetCar(car, ejectTo, ejectWhy)
			return
		end
	end
	if flying then
		-- flying over the Grand Prix circuit is allowed at any height (owner, 2026-11-24): the
		-- client's flight floor (DriveController flightFloor) keeps it CIRCUIT_FLOOR over the
		-- surface, and landing there is refused (flightRemote, setDownForExit)
		inside = insideWorld(pos, true)
	elseif car.mode == "Plot" then
		if car.vehicle.flying then
			inside = insideWorld(pos, true)
			if inside and CircuitPath.contains(pos, CIRCUIT_KEEP_OUT) then
				liftOffCircuit(car, pos)
				return
			end
		else
			inside = plot ~= nil and Plots.contains(plot, pos, PLOT_LEAVE) and pos.Y > -20
		end
	else
		inside = CircuitPath.contains(pos, 8) and pos.Y > -20
	end
	-- over its own plot with free roam open: one ceiling everywhere (Island.FLIGHT_CEILING)
	local highCeiling = car.mode == "Plot"
		and car.vehicle.flying
		and plot ~= nil
		and Island ~= nil
		and pos.Y >= -20
		and roamClosed() == nil
		and Plots.contains(plot, pos, PLOT_LEAVE)
	if highCeiling then
		inside = pos.Y <= Island.FLIGHT_CEILING + ROAM_FLIGHT_SLACK
	end
	if not inside then
		local cf: CFrame?
		if highCeiling then
			local look = chassis.CFrame.LookVector
			cf = Roam.flightClamp(pos.X, pos.Y, pos.Z, look.X, look.Z)
		else
			cf = resetCFrame(car, pos, true)
		end
		if cf then
			local reason = if car.mode == "Race"
				then "Back on the circuit!"
				elseif not car.vehicle.flying then "Back to the track!"
				else closedWhy or "That's the edge of the flying zone"
			resetCar(car, cf, reason)
		end
		return
	end
	if speedStrike(car, pos, now, flying, false) then
		local cf = resetCFrame(car, pos, false, car.strikePos)
		if cf then
			resetCar(car, cf, "Speed limit exceeded")
		end
	end
	keepOwner(car, occ)
end

-- ─────────────────────────────── public API ───────────────────────────────

-- The helicopter's home: over its owner's HelicopterSpot (Build/Facility, the helipad's centre),
-- facing the way Services/Garage parks it (the plot's yaw 0), its mast over the H. Nil while the
-- plot has no helipad.
local function helipadSpot(plot: Plots.Plot): CFrame?
	local spot = plot.model:FindFirstChild("HelicopterSpot", true)
	if not (spot and spot:IsA("BasePart")) then
		return nil
	end
	-- the spot's centre is 0.1 over the deck; stand the skids 0.15 over it
	local pos = spot.Position + plot.origin.UpVector * 0.05
	return CFrame.new(pos) * plot.origin.Rotation
end

-- Ground a flying car can take off from, straight down from `origin`: what a car stands on
-- (groundRayFrom: through the invisible CarBarrier walls, never on a vehicle or a character), and
-- never the sea (the water, or the seabed under it) or the crater's lava lake.
local function takeOffGround(origin: Vector3, reach: number): Vector3?
	local hit = groundRayFrom(nil, origin, reach)
	if not hit then
		return nil
	end
	local p = hit.Position
	if hit.Material == Enum.Material.Water then
		return nil
	end
	if Island ~= nil and IslandShape ~= nil and p.Y < Island.WATER_Y + 0.5 and IslandShape.isWater(p.X, p.Z) then
		return nil
	end
	if IslandShape ~= nil and IslandShape.lavaAt(p.X, p.Y + 1, p.Z) then
		return nil
	end
	return p
end

-- The flying car takes off where the player stands: on the ground 8 studs ahead, facing ahead.
-- With no such ground there (the sea, a drop past a cliff edge or a bridge rail), on the ground
-- under the player instead; standing on nothing at all, just under their feet.
local function takeOffSpot(root: BasePart): CFrame
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude < 0.1 then Vector3.new(0, 0, -1) else flat.Unit
	local spot = root.Position + flat * 8
	local ground = takeOffGround(spot + Vector3.new(0, 6, 0), 60)
		or takeOffGround(root.Position + Vector3.new(0, 1, 0), 60)
	local p = root.Position
	if not ground and Island ~= nil and IslandShape ~= nil and p.Y < Island.WATER_Y + 3 and IslandShape.isWater(p.X, p.Z) then
		-- swimming in the sea: on the water where the player is, not sunk under them
		ground = Vector3.new(p.X, Island.WATER_Y, p.Z)
	end
	local at = if ground then ground + Vector3.new(0, 0.2, 0) else p - Vector3.new(0, 3, 0)
	return CFrame.lookAt(at, at + flat)
end

-- Remote "SpawnVehicle": on the owner's own plot, its track (Plot mode). Anywhere else, once free
-- roam is open, a Roam car: the flying car takes off where the player stands, a ground car is built
-- on the nearest road within SPAWN_ROAD_REACH (the paddock roads included). Never on the Grand
-- Prix circuit. While free roam is shut the flying car still takes off off the plot in Plot mode.
function VehicleService.spawn(player: Player, vehicleId: any): (boolean, string?)
	if type(vehicleId) ~= "string" then
		return false, "Bad vehicle"
	end
	if throttled(player, "spawn", SPAWN_COOLDOWN) then
		return false, "One moment"
	end
	local v = Vehicles.ById[vehicleId]
	if not v then
		return false, "Bad vehicle"
	end
	-- (the helicopter never runs on a track, so no track is too small for it)
	local ok, why = canUse(player, v, not v.heli)
	if not ok then
		return false, why
	end
	local current = active[player]
	if current and current.mode == "Race" then
		return false, "You're in a race"
	end
	local plot = Plots.of(player)
	local s = PlayerData.get(player)
	local char, _, root = aliveHumanoid(player)
	if not s or not char or not root then
		return false, "Not ready"
	end
	if v.heli then
		-- the helicopter always takes off from its own helipad, on the owner's roof
		local at = if plot then helipadSpot(plot) else nil
		if not at then
			return false, "Build the Rooftop Helipad first"
		end
		-- it takes off from where its parked copy stands (Services/Garage drops that copy once the
		-- helicopter is out): let the copy's box go walk-through first, so the two never meet
		local garage = plot and plot.model:FindFirstChild("Garage")
		local parked = garage and garage:FindFirstChild("Parked_" .. v.id)
		local box = parked and parked:FindFirstChild("Hitbox")
		if box and box:IsA("BasePart") then
			box.CanCollide = false
		end
		if not place(player, v, at, "Plot") then
			if box and box:IsA("BasePart") and box.Parent then
				box.CanCollide = true
			end
			return false, "Couldn't get the helicopter out"
		end
		return true, nil
	end
	if plot and Plots.contains(plot, root.Position) then
		if not place(player, v, plotGrid(plot, s.derived.trackTier, 0), "Plot") then
			return false, "Couldn't spawn the car"
		end
		return true, nil
	end
	if CircuitPath.contains(root.Position, CIRCUIT_KEEP_OUT + 8) then
		return false, "The Grand Prix circuit is only open for races"
	end
	local closed = if Island then inGrandPrix(player) or roamClosed() else "Go to your own track to drive"
	if closed then
		if v.flying and plot and (not Island or Roam.inHubBox(root.Position.X, root.Position.Z)) then
			-- free roam shut: the flying car keeps the old world box over the paddocks
			if not place(player, v, takeOffSpot(root), "Plot") then
				return false, "Couldn't spawn the car"
			end
			return true, nil
		end
		return false, closed
	end
	local at: CFrame?
	if v.flying then
		at = takeOffSpot(root)
	else
		local look = root.CFrame.LookVector
		at = Roam.spawnTarget(root.Position.X, root.Position.Z, look.X, look.Z, SPAWN_ROAD_REACH)
		if not at then
			return false, "Walk to a road to call your car"
		end
	end
	if not place(player, v, at :: CFrame, "Roam") then
		return false, "Couldn't spawn the car"
	end
	return true, nil
end

-- Services/Garage "Drive out": the owner takes a car parked in its bay out onto the garage lane in
-- front of it (`cf`, a world CFrame Garage picks on the owner's own plot), in Plot mode, to drive it
-- onto the track up the track link or out through the gate onto the island's roads (the Plot /
-- Roam handover at the plot box does the rest). The same checks as SpawnVehicle on the own plot.
-- Server only: no remote reaches it.
function VehicleService.driveOut(player: Player, vehicleId: string, cf: CFrame): (boolean, string?)
	if throttled(player, "spawn", SPAWN_COOLDOWN) then
		return false, "One moment"
	end
	local v = Vehicles.ById[vehicleId]
	if not v then
		return false, "Bad vehicle"
	end
	local ok, why = canUse(player, v, true)
	if not ok then
		return false, why
	end
	local current = active[player]
	if current and current.mode == "Race" then
		return false, "You're in a race"
	end
	local plot = Plots.of(player)
	local char, _, root = aliveHumanoid(player)
	if not plot or not char or not root or not Plots.contains(plot, root.Position) or not Plots.contains(plot, cf.Position) then
		return false, "Not ready"
	end
	if not place(player, v, cf, "Plot") then
		return false, "Couldn't spawn the car"
	end
	return true, nil
end

-- Race cars on the GP circuit (RaceService). They start with Hold = true. `team` is the team the
-- driver races for (RaceService entrantTeams): the car is painted and tagged for it, so a driver
-- with no paddock drives their free team's colours, not a bare white car.
function VehicleService.spawnAt(player: Player, vehicleId: string, cf: CFrame, mode: Mode, team: string?): Model?
	local v = Vehicles.ById[vehicleId]
	if not v or mode ~= "Race" then
		return nil
	end
	if not canUse(player, v, false) then
		return nil
	end
	return place(player, v, cf, mode, team)
end

-- Free roam ends: the Roam car (driven or parked) is removed. PADDOCK (Lobby.teleport) calls it.
function VehicleService.endRoam(player: Player)
	local car = active[player]
	if car and not car.destroyed and car.mode == "Roam" then
		destroyCar(car)
	end
end

function VehicleService.roamCar(player: Player): Model?
	local car = active[player]
	return if car and not car.destroyed and car.mode == "Roam" then car.model else nil
end

function VehicleService.despawn(player: Player)
	destroyActive(player)
end

function VehicleService.active(player: Player): Model?
	local car = active[player]
	return if car and not car.destroyed then car.model else nil
end

-- Is the owner sitting in their active car?
function VehicleService.occupied(player: Player): boolean
	local car = active[player]
	return car ~= nil and not car.destroyed and car.seat.Occupant ~= nil
end

-- Put the owner back in their (empty) active car, e.g. after a respawn during a race.
function VehicleService.enter(player: Player): boolean
	local car = active[player]
	if not car or car.destroyed or car.seat.Occupant then
		return false
	end
	local _, hum = aliveHumanoid(player)
	if not hum then
		return false
	end
	return seatDriver(car, hum)
end

-- Highest-vmax owned ground (non-flying) vehicle; Robux cars count when the pass is owned.
function VehicleService.fastestGround(player: Player): string?
	local s = PlayerData.get(player)
	if not s then
		return nil
	end
	local best: Vehicles.Vehicle? = nil
	for _, v in Vehicles.List do
		if not v.flying and owns(s, v) and (best == nil or v.vmax > best.vmax) then
			best = v
		end
	end
	return if best then best.id else nil
end

-- ─────────────────────────────── remotes ───────────────────────────────

-- Where a driver getting out stands (their HumanoidRootPart): the first clear spot left, right,
-- behind or ahead of the car, then the same four further out. A spot needs floor about level
-- with the ground under the car and room for a character, so the driver never lands on a garage
-- display, a wall or anything else solid beside it, and the path from the car to the spot must be
-- clear too (two level rays), so a driver parked against a wall is never put through it. Only what
-- a character collides with counts (not cars, ghosts or the CarBarrier colliders they walk
-- through). `fallback` (beside and above the car, as before) when nothing is clear, when the car
-- has no ground under it, or when the floor found under it is well below the car's own ground (its
-- pivot): the car is in the air (flying, jumping) or on its side or roof. Solid props (the dirt
-- tabletop, crates, rocks) are seen by every check: Roblox only honours CanQuery = false on parts
-- that don't collide. Terrain (the ground beside a Roam car on Emberfrost Island) is left to the
-- rays: the floor ray finds it, the path rays meet a bank or rock between the car and the spot, and
-- a head-room ray meets an overhang. The room box leaves it out, so a spot on open island ground
-- never depends on how a bounds query treats the voxels under it. Water is never a floor.
local function exitSpot(car: Car, look: Vector3, fallback: Vector3): Vector3
	local exclude: { Instance } = { car.model }
	for _, p in Players:GetPlayers() do
		local c = p.Character
		if c then
			table.insert(exclude, c)
		end
	end
	local ray = RaycastParams.new()
	ray.FilterType = Enum.RaycastFilterType.Exclude
	ray.FilterDescendantsInstances = exclude
	ray.RespectCanCollide = true
	ray.CollisionGroup = "Character"
	ray.IgnoreWater = true
	local pos = car.chassis.Position
	local under = workspace:Raycast(pos + Vector3.new(0, 1, 0), Vector3.new(0, -12, 0), ray)
	-- the model pivot is the ground under the car centre (build: chassis.PivotOffset)
	if not under or car.model:GetPivot().Position.Y - under.Position.Y > EXIT_AIR then
		return fallback
	end
	local groundY = under.Position.Y
	local roomExclude = table.clone(exclude)
	table.insert(roomExclude, workspace.Terrain)
	local room = OverlapParams.new()
	room.FilterType = Enum.RaycastFilterType.Exclude
	room.FilterDescendantsInstances = roomExclude
	room.RespectCanCollide = true
	room.CollisionGroup = "Character"
	local right = look:Cross(Vector3.yAxis)
	local halfW, halfL = car.chassis.Size.X / 2, car.chassis.Size.Z / 2
	local units = { -right, right, -look, look } -- left, right, behind, ahead
	local halves = { halfW, halfW, halfL, halfL }
	for _, extra in { 3, 6 } do
		for i, u in units do
			local p = pos + u * (halves[i] + extra)
			local hit = workspace:Raycast(Vector3.new(p.X, groundY + 4, p.Z), Vector3.new(0, -8, 0), ray)
			if hit and hit.Position.Y <= groundY + EXIT_RISE then
				local stand = hit.Position + Vector3.new(0, 3, 0)
				-- nothing solid between the car's centre line and the spot (a thin wall, a display)
				local path = Vector3.new(stand.X - pos.X, 0, stand.Z - pos.Z)
				if
					not workspace:Raycast(Vector3.new(pos.X, stand.Y, pos.Z), path, ray)
					and not workspace:Raycast(Vector3.new(pos.X, groundY + EXIT_LOW, pos.Z), path, ray)
					-- head room over the floor (a terrain overhang, a low roof)
					and not workspace:Raycast(hit.Position + Vector3.new(0, EXIT_HEAD_FROM, 0), Vector3.new(0, EXIT_HEAD, 0), ray)
					and #workspace:GetPartBoundsInBox(CFrame.new(stand), EXIT_BOX, room) == 0
				then
					return stand
				end
			end
		end
	end
	return fallback
end

-- A helicopter with nothing under its skids within HELI_EXIT_DROP (straight down from its cabin).
local function airborne(car: Car): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { car.model, car.player.Character }
	params.RespectCanCollide = true
	local c = car.chassis.Position
	-- the chassis' centre stands its own height over the skids (BodyKit: skids on y = 0)
	local reach = car.chassis.CFrame.Y - car.model:GetPivot().Y + HELI_EXIT_DROP
	return workspace:Raycast(c, Vector3.new(0, -math.max(reach, HELI_EXIT_DROP), 0), params) == nil
end

-- The sea (the water, or the seabed under it), the closed GP circuit (off a race) and a paddock
-- whose door keeps the driver out: no vehicle is set down or left parked there (setDownForExit,
-- standParked). Returns the reason, or nil.
function noParking(car: Car, hit: RaycastResult): string?
	local p = hit.Position
	local sea = Island ~= nil and IslandShape ~= nil and p.Y < Island.WATER_Y + 0.5 and IslandShape.isWater(p.X, p.Z)
	if hit.Material == Enum.Material.Water or sea then
		return "Fly over land to get out"
	end
	if IslandShape ~= nil and IslandShape.lavaAt(p.X, p.Y + 1, p.Z) then
		-- the crater's lava lake: never parked on, nobody steps out onto it
		return "Fly over solid ground to get out"
	end
	if car.mode ~= "Race" and overCircuit(p) then
		return "You can't land on the Grand Prix circuit"
	end
	if car.mode ~= "Race" and overClosedPaddock(car.player, p) then
		return CLOSED_PADDOCK
	end
	return nil
end

-- Getting out in the air (Space or gamepad A in the Aero-Formula or the Sky Shuttle; owner,
-- 2026-11-24): the vehicle is set down on the ground straight under it first (flight off, its
-- pivot on the ground, facing the way it flew, anchored as every parked vehicle is), so the driver
-- always steps out onto the ground or the pad, never in mid-air. Refused, with the reason, over
-- water or ground too steep to stand a vehicle on. Returns nil once it stands there.
-- Also used by onVacant for a vehicle left high in the air, and for a ground car got out of in a
-- fall. The ground ray skips the invisible CarBarrier walls and other vehicles (groundRay).
function setDownForExit(car: Car): string?
	local hit = groundRay(car, car.chassis.Position, AIR_EXIT_PROBE)
	if not hit then
		return "Fly over land to get out"
	end
	local why = noParking(car, hit)
	if why then
		return why
	end
	local p = hit.Position
	if hit.Normal.Y <= AIR_EXIT_FLAT then
		return "Find flatter ground to get out"
	end
	local cf = car.chassis.CFrame
	local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	if look.Magnitude < 0.1 then
		local up = if cf.LookVector.Y > 0 then -cf.UpVector else cf.UpVector
		look = Vector3.new(up.X, 0, up.Z)
	end
	look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
	car.model:SetAttribute("Flying", false)
	car.chassis.AssemblyLinearVelocity = Vector3.zero
	car.chassis.AssemblyAngularVelocity = Vector3.zero
	car.chassis.Anchored = true
	-- the model's pivot is the ground under its centre (build: chassis.PivotOffset), on the slope
	car.model:PivotTo(groundFrame(p, look, hit.Normal, car.vehicle.seat == "Bike"))
	return nil
end

-- In flight, a helicopter still coming down with its rotors off, or any vehicle high in the air
-- (a car off a jump or a bridge, the Aero-Formula dropping after LAND): set it down before the
-- driver gets out, so it never stays anchored in the sky with the driver falling beside it.
local function inTheAir(car: Car): boolean
	return (car.vehicle.flying and car.model:GetAttribute("Flying") == true)
		or (car.vehicle.heli and airborne(car))
		or farAboveGround(car)
end

-- Moves the driver out of the seat: beside the car in world space (left of its heading, above its
-- centre, upright), so a flipped or rolled car never puts the driver into the ground; or to `to`.
local function stepOut(car: Car, to: CFrame?)
	local char = car.player.Character
	local dest = to
	if dest == nil then
		local cf = car.chassis.CFrame
		local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
		if look.Magnitude < 0.1 then
			-- nose straight up or down: the roof points back or forward
			local up = if cf.LookVector.Y > 0 then -cf.UpVector else cf.UpVector
			look = Vector3.new(up.X, 0, up.Z)
		end
		look = if look.Magnitude > 1e-3 then look.Unit else Vector3.new(0, 0, -1)
		-- measured now, while the car is still there
		local left = cf.Position - look:Cross(Vector3.yAxis) * (car.chassis.Size.X / 2 + 3) + Vector3.new(0, 2.5, 0)
		local side = exitSpot(car, look, left)
		dest = CFrame.lookAt(side, side + look)
	end
	-- the car or bike parks where it stopped (onVacant): Drive / Ride / Get in prompt
	unseat(car.seat)
	if char and char.Parent then
		local hum = char:FindFirstChildOfClass("Humanoid")
		task.spawn(function()
			-- the client owns its character: a pivot sent while it still sits is overwritten by
			-- its next physics update (it lands back on a parked car or bike), so wait for the
			-- seat to clear first
			local t0 = os.clock()
			while hum and hum.SeatPart ~= nil and os.clock() - t0 < EXIT_SEAT_WAIT do
				task.wait()
			end
			if char.Parent and dest then
				char:PivotTo(dest)
			end
		end)
	end
end

local function exitRemote(player: Player)
	if throttled(player, "exit", EXIT_COOLDOWN) then
		return
	end
	local car = active[player]
	if not car or car.destroyed or car.seat.Occupant == nil then
		return
	end
	if car.mode == "Race" and car.model:GetAttribute("RaceDone") ~= true then
		-- QUIT RACE (RaceService's LeaveRace) retires the driver properly; E never bypasses it
		notify(player, "Use QUIT RACE to leave the race", "Info")
		return
	end
	if inTheAir(car) then
		local why = setDownForExit(car)
		if why then
			local flyer = car.vehicle.flying == true or car.vehicle.heli == true
			notify(player, if flyer then why else "Land first to get out", "Info")
			return
		end
	end
	stepOut(car)
end

-- The driver lost the vehicle they sit in (a New Season bought from the Robux Shop on the island
-- or in the air, an admin reset): set down and stepped out of like E does, then it goes. Where it
-- cannot be set down (over the sea, the lava, the closed circuit, a locked paddock) the driver is
-- sent home instead, never dropped from the sky.
local function takeAway(car: Car)
	if car.seat.Occupant ~= nil then
		local home: CFrame? = nil
		if inTheAir(car) and setDownForExit(car) ~= nil then
			local plot = Plots.of(car.player)
			home = if plot then Plots.spawnCFrame(plot) else nil
		end
		stepOut(car, home)
	end
	destroyCar(car)
end

local function flightRemote(player: Player, on: any)
	if type(on) ~= "boolean" or throttled(player, "flight", FLIGHT_COOLDOWN) then
		return
	end
	local car = active[player]
	local s = PlayerData.get(player)
	if not car or car.destroyed or not s or not car.vehicle.flying or car.seat.Occupant == nil then
		return
	end
	if car.mode == "Race" then
		notify(player, "Flight is off on the Grand Prix circuit", "Info")
		return
	end
	-- (the helicopter flies on its own; the Aero-Formula needs its pass)
	if not car.vehicle.heli and not s.passes.FlyingCar then
		notify(player, "Flight needs the Aero-Formula pass", "Bad")
		return
	end
	-- the circuit is flown over, never landed on: no landing (or rotors off) anywhere over it
	if not on and overCircuit(car.chassis.Position) then
		notify(player, "You can't land on the Grand Prix circuit", "Info")
		return
	end
	if not on and overClosedPaddock(player, car.chassis.Position) then
		notify(player, CLOSED_PADDOCK, "Info")
		return
	end
	-- nor over the open sea: the flight floor would hold it over the water for good (the Sky
	-- Shuttle with its rotors still turning and its controls dead)
	if not on and overSea(car) then
		notify(player, SEA, "Info")
		return
	end
	-- nor over the crater's lava lake: it would come down on the lava and be sent to the causeway
	if not on and overLava(car) then
		notify(player, LAVA, "Info")
		return
	end
	car.model:SetAttribute("Flying", on)
end

local function setAssists(player: Player, level: any, gearbox: any): (boolean, string?)
	if type(level) ~= "string" or not ASSIST_LEVELS[level] then
		return false, "Bad assist level"
	end
	if gearbox ~= nil and gearbox ~= "Auto" and gearbox ~= "Manual" then
		return false, "Bad gearbox"
	end
	if throttled(player, "assists", ASSIST_COOLDOWN) then
		return false, "One moment"
	end
	local s = PlayerData.get(player)
	if not s then
		return false, "Still loading"
	end
	s.data.settings.assists = level
	player:SetAttribute("Assists", level)
	if gearbox ~= nil then
		local gb = if level == "Full" then "Auto" else gearbox -- Full always drives an automatic
		s.data.settings.gearbox = gb
		player:SetAttribute("Gearbox", gb)
	end
	PlayerData.patch(player, "settings")
	return true, nil
end

local CAMERA_MODES = { Chase = true, Far = true, Cockpit = true, Bumper = true }

local function cameraRemote(player: Player, mode: any)
	if type(mode) ~= "string" or not CAMERA_MODES[mode] or throttled(player, "camera", 0.25) then
		return
	end
	local s = PlayerData.get(player)
	if not s or s.data.settings.camera == mode then
		return
	end
	s.data.settings.camera = mode
	player:SetAttribute("Camera", mode)
	PlayerData.patch(player, "settings")
end

function VehicleService.init()
	local existing = workspace:FindFirstChild("Vehicles")
	if existing and existing:IsA("Folder") then
		folder = existing
	else
		folder = Instance.new("Folder")
		folder.Name = "Vehicles"
		folder.Parent = workspace
	end
	Net.func("SpawnVehicle").OnServerInvoke = function(player: Player, vehicleId: any)
		return VehicleService.spawn(player, vehicleId)
	end
	Net.event("ExitVehicle").OnServerEvent:Connect(exitRemote)
	Net.event("Flight").OnServerEvent:Connect(flightRemote)
	Net.event("SetCamera").OnServerEvent:Connect(cameraRemote)
	Net.func("SetAssists").OnServerInvoke = setAssists
	Players.PlayerRemoving:Connect(function(player)
		destroyActive(player)
		busy[player] = nil
		lastCall[player] = nil
	end)
	-- a new season can take away the car being driven on the plot or the island; a Gold Livery
	-- bought while driving repaints it
	PlayerData.Changed:Connect(function(player: Player, key: string)
		if key ~= "owned" and key ~= "derived" and key ~= "passes" and key ~= "seasonTrim" then
			return
		end
		local car = active[player]
		if car and not car.destroyed and (car.mode == "Plot" or car.mode == "Roam") and not canUse(player, car.vehicle, true) then
			takeAway(car)
		elseif car and not car.destroyed and (key == "passes" or key == "seasonTrim") then
			refreshLivery(car)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(GUARD_PERIOD)
			local now = os.clock()
			for _, car in active do
				local ok, err = pcall(guardCar, car, now)
				if not ok then
					warn("[VehicleService] guard: " .. tostring(err))
				end
			end
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(guardWalker, player)
				if not ok then
					warn("[VehicleService] walker guard: " .. tostring(err))
				end
			end
		end
	end)
end

return VehicleService
