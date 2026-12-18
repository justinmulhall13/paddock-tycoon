--!strict
-- VehicleService's car model (split out of Services/VehicleService, which requires it): the visual
-- body cloned from ReplicatedStorage.Assets.Vehicles.<asset> (or a placeholder box), its wheels found
-- and stood on y = 0, the chassis with its Force / Torque, the wheel, crank and rotor joints, the
-- team paint (tint, the Gold Livery and the season trim) and the get-back-in prompt. build makes
-- the whole anchored model; VehicleService places, seats and polices it.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Teams = require(Shared.Config.Teams)
local Rewards = require(Shared.Config.Rewards)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local BodyKit = require(Shared.Vehicle.BodyKit)
local PlayerData = require(script.Parent.Parent.PlayerData)
local Plots = require(script.Parent.Parent.Plots)

local Body = {}

export type Mode = "Plot" | "Race" | "Roam"

local S = VehicleSpecs.METERS_PER_STUD

local MASS_PER_KG = 0.1 -- Roblox mass units per spec kg (forces scale with AssemblyMass, so only ratios matter)
local HELI_BOOM_L = 8.6 -- the helicopter's tail boom collider, behind its cabin box
local HELI_BOOM_UP = 0.85 -- its centre over the cabin box's centre
local GOLD_LIVERY = Color3.fromHex("#D4AF37")
local PLACEHOLDER_TYRE = Color3.fromRGB(32, 32, 35)
local PLACEHOLDER_BODY = Color3.fromRGB(230, 230, 230)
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

Body.build = build
Body.makePrompt = makePrompt
Body.tint = tint
Body.hasGold = hasGold
Body.trimOf = trimOf

return Body
