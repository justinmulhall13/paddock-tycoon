--!strict
-- Spawns the owner's vehicles. Ground vehicles appear on the grid of the owner's own track and
-- may never leave the plot; the Aero-Formula (flying pass) can spawn and fly anywhere inside
-- the world bounds, but owner doors still bounce it (Plots door enforcement).
--
-- Physics model: an invisible "Chassis" box carries a LinearVelocity and an AlignOrientation that
-- the driver's client drives (network owner = driver). The visual body is a welded, massless,
-- non-colliding clone of ReplicatedStorage.Assets.Vehicles.<asset> (pivot on the ground under the
-- car's centre, nose toward -Z). If the asset is missing, a plain placeholder body is used.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Catalog = require(Shared.Config.Catalog)
local World = require(Shared.Config.World)
local TrackPath = require(Shared.Track.TrackPath)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local VehicleService = {}

local active: { [Player]: Model } = {}
local folder: Folder

local function canUse(player: Player, v: Vehicles.Vehicle): (boolean, string?)
	local s = PlayerData.get(player)
	if not s then
		return false, "Still loading"
	end
	if v.pass then
		if not s.passes[v.pass] then
			return false, "Get the " .. v.name .. " in the shop"
		end
	elseif not s.data.owned[Catalog.vehicleItemId(v.id)] then
		return false, "You don't own the " .. v.name
	end
	if v.minTrackTier > s.derived.trackTier then
		return false, "Needs a bigger track"
	end
	return true, nil
end

local function bodyFor(v: Vehicles.Vehicle): Model
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local lib = assets and assets:FindFirstChild("Vehicles")
	local template = lib and lib:FindFirstChild(v.asset)
	if template and template:IsA("Model") then
		return template:Clone()
	end
	-- placeholder: a simple wedge-nosed body so the systems can run before the meshes ship
	local m = Instance.new("Model")
	m.Name = v.asset
	local w = if v.seat == "Bike" then 1.2 else v.length * 0.4
	local body = Instance.new("Part")
	body.Name = "Body"
	body.Size = Vector3.new(w, 1.2, v.length)
	body.CFrame = CFrame.new(0, 1.2, 0)
	body.Color = Color3.fromRGB(230, 230, 230)
	body.Material = Enum.Material.SmoothPlastic
	body.Parent = m
	m.PrimaryPart = body
	m.WorldPivot = CFrame.new()
	return m
end

local function seatOffset(v: Vehicles.Vehicle, body: Model): CFrame
	local att = body:FindFirstChild("Seat", true)
	if att and att:IsA("Attachment") then
		return att.WorldCFrame
	end
	if v.seat == "Bike" then
		return CFrame.new(0, 2.2, 0.6)
	elseif v.seat == "Kart" then
		return CFrame.new(0, 0.9, 0.6)
	end
	return CFrame.new(0, 0.8, v.length * 0.08)
end

local function destroy(player: Player)
	local m = active[player]
	active[player] = nil
	if m then
		m:Destroy()
	end
end

local function buildVehicle(player: Player, v: Vehicles.Vehicle, at: CFrame): Model
	local plot = Plots.of(player)
	local model = Instance.new("Model")
	model.Name = "Vehicle_" .. player.UserId
	model:SetAttribute("IsVehicle", true)
	model:SetAttribute("VehicleId", v.id)
	model:SetAttribute("OwnerUserId", player.UserId)
	model:SetAttribute("Flying", v.flying == true)
	if plot then
		model:SetAttribute("TeamId", plot.team.id)
	end
	local body = bodyFor(v)
	body.Name = "Body"
	body:PivotTo(CFrame.new())
	-- chassis box: footprint of the car, sitting at ride height
	local ext = body:GetExtentsSize()
	local chassis = Instance.new("Part")
	chassis.Name = "Chassis"
	chassis.Size = Vector3.new(math.max(1, ext.X * 0.9), 1, math.max(2, ext.Z * 0.9))
	chassis.CFrame = CFrame.new(0, v.handling.rideHeight + 0.5, 0)
	chassis.Transparency = 1
	chassis.CanCollide = true
	chassis.CanTouch = false
	chassis.CollisionGroup = "Car"
	chassis.CustomPhysicalProperties = PhysicalProperties.new(0.7, 0.3, 0, 1, 1)
	chassis.Parent = model
	model.PrimaryPart = chassis
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			d.CollisionGroup = "Car"
			local weld = Instance.new("WeldConstraint")
			weld.Part0 = chassis
			weld.Part1 = d
			weld.Parent = d
		end
	end
	body.Parent = model
	-- driver seat
	local seat = Instance.new("Seat")
	seat.Name = "DriverSeat"
	seat.Size = Vector3.new(1.4, 0.4, 1.4)
	seat.CFrame = seatOffset(v, body)
	seat.Transparency = 1
	seat.CanCollide = false
	seat.Massless = true
	seat.CollisionGroup = "Car"
	seat.Parent = model
	local sw = Instance.new("WeldConstraint")
	sw.Part0 = chassis
	sw.Part1 = seat
	sw.Parent = seat
	-- client-driven movers
	local att = Instance.new("Attachment")
	att.Name = "Drive"
	att.Parent = chassis
	local lv = Instance.new("LinearVelocity")
	lv.Name = "Drive"
	lv.Attachment0 = att
	lv.RelativeTo = Enum.ActuatorRelativeTo.World
	lv.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	lv.MaxForce = 0 -- the client raises this once it takes control
	lv.Parent = chassis
	local ao = Instance.new("AlignOrientation")
	ao.Name = "Steer"
	ao.Mode = Enum.OrientationAlignmentMode.OneAttachment
	ao.Attachment0 = att
	ao.MaxTorque = 0
	ao.Responsiveness = 60
	ao.Parent = chassis
	model:PivotTo(at)
	CollectionService:AddTag(model, "Vehicle")
	model.Parent = folder
	return model
end

local function gridCFrame(plot: Plots.Plot, tier: number, slot: number): CFrame
	local path = TrackPath.get(plot.origin, tier)
	local n = #path.frames
	local back = 4 + slot * 3
	local f = path.frames[((n - back - 1) % n) + 1]
	local lateral = (if slot % 2 == 0 then -1 else 1) * path.track.width * 0.2
	local pos = f.position + f.right * lateral + Vector3.new(0, 0.1, 0)
	return CFrame.lookAt(pos, pos + f.forward)
end

local function spawn(player: Player, vehicleId: any): (boolean, string?)
	if type(vehicleId) ~= "string" then
		return false, "Bad vehicle"
	end
	local v = Vehicles.ById[vehicleId]
	if not v then
		return false, "Bad vehicle"
	end
	local ok, why = canUse(player, v)
	if not ok then
		return false, why
	end
	local plot = Plots.of(player)
	local s = PlayerData.get(player)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not plot or not s or not hum or not root or hum.Health <= 0 then
		return false, "Not ready"
	end
	local at: CFrame
	if Plots.contains(plot, root.Position) then
		at = gridCFrame(plot, s.derived.trackTier, 0)
	elseif v.flying then
		local look = root.CFrame.LookVector
		local flat = Vector3.new(look.X, 0, look.Z)
		if flat.Magnitude < 0.1 then
			flat = Vector3.new(0, 0, -1)
		end
		local pos = root.Position + flat.Unit * 8
		at = CFrame.lookAt(pos, pos + flat.Unit)
	else
		return false, "Go to your own track to drive"
	end
	destroy(player)
	if hum.SeatPart then
		hum.Sit = false
		task.wait()
	end
	local model = buildVehicle(player, v, at)
	active[player] = model
	local chassis = model.PrimaryPart :: BasePart
	pcall(function()
		chassis:SetNetworkOwner(player)
	end)
	local seat = model:FindFirstChild("DriverSeat") :: Seat
	seat:Sit(hum)
	seat:GetPropertyChangedSignal("Occupant"):Connect(function()
		if seat.Occupant == nil and active[player] == model then
			task.delay(0.3, function()
				if active[player] == model and seat.Occupant == nil then
					destroy(player)
				end
			end)
		end
	end)
	player:SetAttribute("Vehicle", v.id)
	model.Destroying:Connect(function()
		if player:GetAttribute("Vehicle") == v.id and active[player] == nil then
			player:SetAttribute("Vehicle", nil)
		end
	end)
	return true, nil
end

local function exitVehicle(player: Player)
	local m = active[player]
	if not m then
		return
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local chassis = m.PrimaryPart
	destroy(player)
	player:SetAttribute("Vehicle", nil)
	if hum and chassis and char then
		hum.Sit = false
		local side = chassis.CFrame * CFrame.new(-(chassis.Size.X / 2 + 3), 3, 0)
		char:PivotTo(CFrame.lookAt(side.Position, side.Position + chassis.CFrame.LookVector))
	end
end

function VehicleService.active(player: Player): Model?
	return active[player]
end

-- Hard reset (bounds / speed violations): back onto the grid with no velocity.
local function reset(player: Player, model: Model, reason: string)
	local plot = Plots.of(player)
	local s = PlayerData.get(player)
	local chassis = model.PrimaryPart
	if not plot or not s or not chassis then
		return
	end
	model:PivotTo(gridCFrame(plot, s.derived.trackTier, 0))
	chassis.AssemblyLinearVelocity = Vector3.zero
	chassis.AssemblyAngularVelocity = Vector3.zero
	Net.event("Notify"):FireClient(player, reason, "Bad")
end

local function guard()
	local strikes: { [Player]: number } = {}
	while true do
		task.wait(0.25)
		for player, model in active do
			local chassis = model.PrimaryPart
			local plot = Plots.of(player)
			local v = Vehicles.ById[model:GetAttribute("VehicleId") :: string]
			if not chassis or not plot or not v or not model.Parent then
				continue
			end
			local pos = chassis.Position
			if v.flying then
				-- world box and flight ceiling
				local hx, hz = World.WORLD_HALF_X, World.WORLD_HALF_Z
				if math.abs(pos.X) > hx or math.abs(pos.Z) > hz or pos.Y > World.FLIGHT_CEILING + 20 or pos.Y < -40 then
					local clamped = Vector3.new(math.clamp(pos.X, -hx + 10, hx - 10), math.clamp(pos.Y, 10, World.FLIGHT_CEILING), math.clamp(pos.Z, -hz + 10, hz - 10))
					model:PivotTo(CFrame.lookAt(clamped, clamped + Vector3.new(-pos.X, 0, -pos.Z).Unit))
					chassis.AssemblyLinearVelocity = Vector3.zero
				end
			elseif not Plots.contains(plot, pos, -4) or pos.Y < -20 then
				reset(player, model, "Back to the track!")
			end
			local speed = chassis.AssemblyLinearVelocity.Magnitude
			if speed > v.vmax * 1.6 + 20 then
				strikes[player] = (strikes[player] or 0) + 1
				if strikes[player] >= 4 then
					strikes[player] = 0
					reset(player, model, "Speed limit exceeded")
				end
			else
				strikes[player] = 0
			end
		end
	end
end

function VehicleService.init()
	folder = Instance.new("Folder")
	folder.Name = "Vehicles"
	folder.Parent = workspace
	Net.func("SpawnVehicle").OnServerInvoke = spawn
	Net.event("ExitVehicle").OnServerEvent:Connect(exitVehicle)
	Players.PlayerRemoving:Connect(destroy)
	-- losing the vehicle that unlocked a ground car (new season) parks it
	PlayerData.Changed:Connect(function(player: Player, key: string)
		if key == "owned" or key == "derived" then
			local m = active[player]
			local id = m and m:GetAttribute("VehicleId")
			local v = id and Vehicles.ById[id :: string]
			if m and v and not canUse(player, v) then
				exitVehicle(player)
			end
		end
	end)
	task.spawn(guard)
end

return VehicleService
