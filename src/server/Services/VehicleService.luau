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
--             An empty plot car is removed; an empty bike parks where it stopped with a "Ride"
--             prompt (E), until its owner spawns something else or leaves.
--   Race      a Grand Prix car (spawned by RaceService, held on the grid until lights out).
--             Leaving it starts a REENTER_SECONDS window (a "Get in" prompt); after that the car
--             is removed and RaceService retires the driver.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Catalog = require(Shared.Config.Catalog)
local World = require(Shared.Config.World)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local BodyKit = require(Shared.Vehicle.BodyKit)
local TrackPath = require(Shared.Track.TrackPath)
local CircuitPath = require(Shared.Track.CircuitPath)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local VehicleService = {}

export type Mode = "Plot" | "Race"

local S = VehicleSpecs.METERS_PER_STUD
local MASS_PER_KG = 0.1 -- Roblox mass units per spec kg (forces scale with AssemblyMass, so only ratios matter)
local SPAWN_COOLDOWN = 1.5
local EXIT_COOLDOWN = 0.3
local FLIGHT_COOLDOWN = 0.4
local ASSIST_COOLDOWN = 0.3
local EXIT_GRACE = 0.3 -- Plot: an empty car is removed after this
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
local PARK_PROBE = 14 -- studs under a bike left mid-air or mid-lean searched for ground to stand it on
local STREAM_RADIUS = 150 -- spawns farther than this from the character stream the target area first
local STREAM_TIMEOUT = 6 -- seconds RequestStreamAroundAsync may wait
local CIRCUIT_KEEP_OUT = 6 -- studs past the circuit zone the flying car may not come down to
local CIRCUIT_LIFT = 60 -- height above the circuit surface the flying car is lifted to
local GOLD_LIVERY = Color3.fromHex("#D4AF37")
local PLACEHOLDER_TYRE = Color3.fromRGB(32, 32, 35)
local PLACEHOLDER_BODY = Color3.fromRGB(230, 230, 230)
local ASSIST_LEVELS = { Full = true, Standard = true, Pro = true }
local CAR_WHEELS = { "FL", "FR", "RL", "RR" }
local BIKE_WHEELS = { "F", "R" }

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
	vacantSince: number?,
	strikes: number,
	strikePos: Vector3?, -- where the current run of speed strikes began
	lastPos: Vector3?,
	lastCheck: number,
	destroyed: boolean,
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
	if checkTier and v.minTrackTier > s.derived.trackTier then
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

-- Team paint: Paint = Primary takes the livery (team primary, or gold with the Gold Livery pass),
-- Secondary / Accent the team's other colours. The placeholder box is painted all over.
local function tint(player: Player, body: Model, placeholder: boolean)
	local plot = Plots.of(player)
	local team = plot and plot.team
	local s = PlayerData.get(player)
	local primary = if s and s.passes.GoldLivery then GOLD_LIVERY elseif team then Color3.fromHex(team.primary) else nil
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
	BodyKit.paint(body, primary, if team then Color3.fromHex(team.secondary) else nil, if team then Color3.fromHex(team.accent) else nil)
end

local function build(player: Player, v: Vehicles.Vehicle, mode: Mode): (Model, BasePart, Seat, ProximityPrompt?)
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
	local chassisCF = CFrame.new(0, cog, comZ)

	local model = Instance.new("Model")
	model.Name = "Vehicle_" .. player.UserId
	-- the driver always has their own car (they simulate it); everyone else streams it whole
	model.ModelStreamingMode = Enum.ModelStreamingMode.PersistentPerPlayer
	model:AddPersistentPlayer(player)
	model:SetAttribute("IsVehicle", true)
	model:SetAttribute("VehicleId", v.id)
	model:SetAttribute("OwnerUserId", player.UserId)
	local plot = Plots.of(player)
	local teamId = if plot then plot.team.id else player:GetAttribute("TeamId")
	if type(teamId) == "string" and Teams.ById[teamId] then
		model:SetAttribute("TeamId", teamId)
	end
	model:SetAttribute("Mode", mode)
	model:SetAttribute("Flying", false)
	model:SetAttribute("Hold", mode == "Race")

	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = Vector3.new(math.max(0.6, width * 0.9), math.clamp(2 * (cog - 0.15), 0.2, 0.7), math.max(2, length * 0.9))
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

	-- body: every remaining part welded to BodyRoot
	tint(player, body, not fromAsset)
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") and not moving[d] then
			visual(d)
			weld(bodyRoot, d, "BodyWeld")
		end
	end
	body.Parent = model

	local seat = Instance.new("Seat")
	seat.Name = "DriverSeat"
	seat.Size = Vector3.new(1.4, 0.4, 1.4)
	seat.CFrame = seatCF
	seat.Transparency = 1
	visual(seat)
	seat.Parent = model
	weld(chassis, seat, "SeatMount")

	-- the get-back-in prompt: a parked race car, and any bike (E gets off, so E gets back on)
	local prompt: ProximityPrompt? = nil
	local bike = v.seat == "Bike"
	if mode == "Race" or bike then
		local pp = Instance.new("ProximityPrompt")
		pp.Name = "Reenter"
		pp.ActionText = if bike then "Ride" else "Get in"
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
		prompt = pp
	end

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

local function restoreCharacter(car: Car)
	local conn = car.charConn
	if conn then
		conn:Disconnect()
		car.charConn = nil
	end
	for part, was in car.massless do
		if part.Parent then
			part.Massless = was
		end
	end
	table.clear(car.massless)
end

-- The seated driver must not move the centre of mass.
local function makeMassless(car: Car, char: Instance)
	restoreCharacter(car)
	local function add(d: Instance)
		if d:IsA("BasePart") and car.massless[d] == nil then
			car.massless[d] = d.Massless
			d.Massless = true
		end
	end
	for _, d in char:GetDescendants() do
		add(d)
	end
	car.charConn = char.DescendantAdded:Connect(add)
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

-- A bike left at speed, leaned over or in the air stands upright on the ground under it, facing
-- the way it went (the model's pivot is the ground under its centre), instead of freezing in
-- whatever pose it had. No ground within PARK_PROBE: it stays where it is.
local function standBike(car: Car)
	local cf = car.model:GetPivot()
	local look = Vector3.new(cf.LookVector.X, 0, cf.LookVector.Z)
	if look.Magnitude < 0.1 then
		return
	end
	local ignore: { Instance } = { car.model }
	for _, p in Players:GetPlayers() do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	local hit = workspace:Raycast(cf.Position + Vector3.new(0, 3, 0), Vector3.new(0, -(PARK_PROBE + 3), 0), params)
	if hit and hit.Normal.Y > 0.7 then
		car.model:PivotTo(CFrame.lookAt(hit.Position, hit.Position + look.Unit))
	end
end

local function onVacant(car: Car)
	car.player:SetAttribute("Vehicle", nil)
	local stamp = os.clock()
	car.vacantSince = stamp
	local bike = car.vehicle.seat == "Bike"
	if car.mode ~= "Race" and not bike then
		task.delay(EXIT_GRACE, function()
			if car.vacantSince == stamp and car.seat.Occupant == nil then
				destroyCar(car)
			end
		end)
		return
	end
	-- race car or bike: park it where it stopped and give the driver a way back in
	car.chassis.AssemblyLinearVelocity = Vector3.zero
	car.chassis.AssemblyAngularVelocity = Vector3.zero
	car.chassis.Anchored = true
	if bike then
		standBike(car)
	end
	local prompt = car.prompt
	if prompt then
		prompt.Enabled = true
	end
	if car.mode ~= "Race" then
		return -- a plot bike stays parked (Ride prompt) until its owner spawns something else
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
		car.vacantSince = nil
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
local function place(player: Player, v: Vehicles.Vehicle, cf: CFrame, mode: Mode): Model?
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
		pcall(function()
			player:RequestStreamAroundAsync(cf.Position, STREAM_TIMEOUT)
		end)
	end
	local _, hum2 = aliveHumanoid(player)
	if not player.Parent or hum2 ~= hum or active[player] then
		busy[player] = nil
		return nil
	end
	local car: Car? = nil
	local ok, err = pcall(function()
		local model, chassis, seat, prompt = build(player, v, mode)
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
			vacantSince = nil,
			strikes = 0,
			strikePos = nil,
			lastPos = nil,
			lastCheck = os.clock(),
			destroyed = false,
		}
		car = c
		active[player] = c
		table.insert(c.connections, seat:GetPropertyChangedSignal("Occupant"):Connect(function()
			onOccupant(c)
		end))
		if prompt then
			table.insert(c.connections, prompt.Triggered:Connect(function(who: Player)
				if who == player and active[player] == c and seat.Occupant == nil then
					local _, h = aliveHumanoid(player)
					if h then
						seatDriver(c, h)
					end
				end
			end))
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

local function resetCar(car: Car, cf: CFrame, reason: string)
	local chassis = car.chassis
	-- held anchored while the server owns it: server-side the car has no downforce or suspension
	-- forces, so an unanchored car would drop from the reset height at full gravity
	local wasAnchored = chassis.Anchored
	pcall(function()
		chassis:SetNetworkOwner(nil) -- (errors on an already anchored car, which the server owns)
	end)
	chassis.Anchored = true
	car.model:PivotTo(cf)
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	car.lastPos = cf.Position
	car.strikes = 0
	car.strikePos = nil
	car.model:SetAttribute("ResetAt", workspace:GetServerTimeNow())
	notify(car.player, reason, "Bad")
	task.delay(OWNER_RETURN_DELAY, function()
		-- a parked race car or bike (driver out) stays anchored, as onVacant left it
		if car.destroyed or wasAnchored or ((car.mode == "Race" or car.vehicle.seat == "Bike") and car.vacantSince ~= nil) then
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

-- The Aero-Formula off a race: the GP circuit is closed, so a car that lands on it (or flies
-- low over it) is lifted clear of the zone in flight mode, keeping its heading.
local function liftOffCircuit(car: Car, pos: Vector3)
	local look = car.chassis.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = if flat.Magnitude < 0.1 then Vector3.new(0, 0, -1) else flat.Unit
	local p = Vector3.new(pos.X, CircuitPath.SURFACE_Y + CIRCUIT_LIFT, pos.Z)
	local s = PlayerData.get(car.player)
	if s and s.passes.FlyingCar then
		car.model:SetAttribute("Flying", true)
	end
	resetCar(car, CFrame.lookAt(p, p + flat), "The Grand Prix circuit is closed between races")
end

-- 4 Hz per car: bounds for the mode, speed, ownership, dead drivers.
local function guardCar(car: Car, now: number)
	if car.destroyed or car.chassis.Anchored or not car.model.Parent then
		return
	end
	local occ = car.seat.Occupant
	if occ and occ.Health <= 0 then
		unseat(car.seat)
		return
	end
	local chassis = car.chassis
	local pos = chassis.Position
	local flying = car.model:GetAttribute("Flying") == true
	local plot = Plots.of(car.player)
	local inside: boolean
	if flying then
		inside = insideWorld(pos, true)
		if inside and car.mode == "Plot" and CircuitPath.contains(pos, CIRCUIT_KEEP_OUT) then
			liftOffCircuit(car, pos)
			car.lastCheck = now
			return
		end
	elseif car.mode == "Plot" then
		if car.vehicle.flying then
			inside = insideWorld(pos, true)
			if inside and CircuitPath.contains(pos, CIRCUIT_KEEP_OUT) then
				liftOffCircuit(car, pos)
				car.lastCheck = now
				return
			end
		else
			inside = plot ~= nil and Plots.contains(plot, pos, -4) and pos.Y > -20
		end
	else
		inside = CircuitPath.contains(pos, 8) and pos.Y > -20
	end
	if not inside then
		local cf = resetCFrame(car, pos, true)
		if cf then
			resetCar(car, cf, if car.mode == "Plot" and not flying then "Back to the track!" else "Back on the circuit!")
		end
		car.lastCheck = now
		return
	end
	local dt = math.max(1e-3, now - car.lastCheck)
	local prev = car.lastPos
	local moved = if prev then (pos - prev).Magnitude / dt else 0
	car.lastPos = pos
	car.lastCheck = now
	if math.max(chassis.AssemblyLinearVelocity.Magnitude, moved) > speedLimit(car, flying) then
		if car.strikes == 0 then
			car.strikePos = prev or pos -- the last sample before the run
		end
		car.strikes += 1
		if car.strikes >= SPEED_STRIKES then
			local cf = resetCFrame(car, pos, false, car.strikePos)
			if cf then
				resetCar(car, cf, "Speed limit exceeded")
			end
		end
	elseif car.strikes > 0 then
		-- decay, not clear: fast bursts split by single slow samples still add up
		car.strikes -= 1
		if car.strikes == 0 then
			car.strikePos = nil
		end
	end
	if occ then
		local okOwner, owner = pcall(function()
			return chassis:GetNetworkOwner()
		end)
		if okOwner and owner ~= car.player then
			giveOwnership(car)
		end
	end
end

-- ─────────────────────────────── public API ───────────────────────────────

-- Remote "SpawnVehicle": own plot grid, or anywhere for the flying car.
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
	local ok, why = canUse(player, v, true)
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
	if not plot then
		return false, "Claim a paddock first"
	end
	if not s or not char or not root then
		return false, "Not ready"
	end
	local at: CFrame
	if Plots.contains(plot, root.Position) then
		at = plotGrid(plot, s.derived.trackTier, 0)
	elseif v.flying and CircuitPath.contains(root.Position, CIRCUIT_KEEP_OUT + 8) then
		return false, "The Grand Prix circuit is only open for races"
	elseif v.flying then
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = if flat.Magnitude < 0.1 then Vector3.new(0, 0, -1) else flat.Unit
		local spot = root.Position + flat * 8
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = { folder, char }
		params.RespectCanCollide = true
		local hit = workspace:Raycast(spot + Vector3.new(0, 6, 0), Vector3.new(0, -60, 0), params)
		local ground = if hit then hit.Position + Vector3.new(0, 0.2, 0) else spot - Vector3.new(0, 3, 0)
		at = CFrame.lookAt(ground, ground + flat)
	else
		return false, "Go to your own track to drive"
	end
	if not place(player, v, at, "Plot") then
		return false, "Couldn't spawn the car"
	end
	return true, nil
end

-- Race cars on the GP circuit (RaceService). They start with Hold = true.
function VehicleService.spawnAt(player: Player, vehicleId: string, cf: CFrame, mode: Mode): Model?
	local v = Vehicles.ById[vehicleId]
	if not v or mode ~= "Race" then
		return nil
	end
	if not canUse(player, v, false) then
		return nil
	end
	return place(player, v, cf, mode)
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
-- pivot): the car is in the air (flying, jumping) or on a prop spatial queries can't see
-- (CanQuery off, such as the dirt tabletop), whose top the old spot clears.
-- Known limit: a CanQuery-off prop beside the car (Rock, Crate, GateBox, Scaffold, SignPost) is
-- invisible to the floor ray and the room check, so a spot on one is not rejected.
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
	local room = OverlapParams.new()
	room.FilterType = Enum.RaycastFilterType.Exclude
	room.FilterDescendantsInstances = exclude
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
					and #workspace:GetPartBoundsInBox(CFrame.new(stand), EXIT_BOX, room) == 0
				then
					return stand
				end
			end
		end
	end
	return fallback
end

local function exitRemote(player: Player)
	if throttled(player, "exit", EXIT_COOLDOWN) then
		return
	end
	local car = active[player]
	if not car or car.destroyed then
		return
	end
	local char = player.Character
	-- beside the car in world space (left of its heading, above its centre, upright), so a
	-- flipped or rolled car never puts the driver into the ground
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
	if car.mode == "Race" or car.vehicle.seat == "Bike" then
		-- a race car waits REENTER_SECONDS for its driver; a bike stays parked (Ride prompt)
		unseat(car.seat)
	else
		destroyCar(car)
	end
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
			if char.Parent then
				char:PivotTo(CFrame.lookAt(side, side + look))
			end
		end)
	end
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
	if car.mode ~= "Plot" then
		notify(player, "Flight is off on the Grand Prix circuit", "Info")
		return
	end
	if not s.passes.FlyingCar then
		notify(player, "Flight needs the Aero-Formula pass", "Bad")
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
	-- a new season can take away the car being driven on the plot
	PlayerData.Changed:Connect(function(player: Player, key: string)
		if key ~= "owned" and key ~= "derived" and key ~= "passes" then
			return
		end
		local car = active[player]
		if car and not car.destroyed and car.mode == "Plot" and not canUse(player, car.vehicle, true) then
			destroyCar(car)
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
		end
	end)
end

return VehicleService
