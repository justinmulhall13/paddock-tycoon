--!strict
-- Breakable props, server side (DESIGN "Breakable props", Config/Breakables). The driver's client
-- sees its car about to hit a tagged prop, breaks it on its own screen at once and reports
-- HitProp(prop, velocity). Here the hit is checked (the player's own car with them in the driver's
-- seat, near enough, fast enough, no faster than the car can go, not too often) and the prop is marked broken for everyone: attributes BrokenAt
-- (workspace:GetServerTimeNow()) and HitVel. Every client draws its own debris from those, so no
-- loose part ever replicates. RESPAWN s later, once no car or walker is on the spot, both
-- attributes clear and the prop stands again. The server's own copy never changes: nothing the
-- server simulates touches street furniture.
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Breakables = require(Shared.Config.Breakables)
local Vehicles = require(Shared.Config.Vehicles)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local Net = require(Shared.Net.Net)

local Service = {}

local broken: { [Instance]: number } = {} -- prop -> server time of the hit
local hits: { [Player]: Breakables.RateLog } = {}

local function pivotOf(prop: Instance): CFrame?
	if prop:IsA("Model") then
		return prop:GetPivot()
	elseif prop:IsA("BasePart") then
		return prop.CFrame
	end
	return nil
end

local function radiusOf(prop: Instance): number
	if prop:IsA("Model") then
		local _, size = prop:GetBoundingBox()
		return math.max(size.X, size.Z) / 2
	elseif prop:IsA("BasePart") then
		return math.max(prop.Size.X, prop.Size.Z) / 2
	end
	return 4
end

-- The player's own car, only while they sit in its driver's seat and it is free to move: a parked
-- (anchored, empty) car breaks nothing.
local function chassisOf(player: Player): BasePart?
	local folder = workspace:FindFirstChild("Vehicles")
	local model = folder and folder:FindFirstChild("Vehicle_" .. player.UserId)
	if not model or model:GetAttribute("OwnerUserId") ~= player.UserId then
		return nil
	end
	local c = model:FindFirstChild("Chassis")
	if not c or not c:IsA("BasePart") or c.Anchored then
		return nil
	end
	local seat = model:FindFirstChild("DriverSeat")
	local character = player.Character
	local hum = character and character:FindFirstChildOfClass("Humanoid")
	if not hum or not seat or not seat:IsA("Seat") or seat.Occupant ~= hum then
		return nil
	end
	return c
end

-- The speed guard's cap for this car (VehicleService speedLimit): top speed x 1.35 + 20, the
-- Aero-Formula's flight speed while it flies.
local function speedCap(chassis: BasePart): number
	local model = chassis.Parent
	local id = model and model:GetAttribute("VehicleId")
	local v = if type(id) == "string" then Vehicles.ById[id] else nil
	local limit = if v then v.vmax else 120
	if v and model and model:GetAttribute("Flying") then
		local ok, spec = pcall(VehicleSpecs.get, v.id)
		local flight = ok and spec and spec.flight
		if flight then
			limit = math.max(limit, flight.maxSpeed / VehicleSpecs.METERS_PER_STUD)
		end
	end
	return limit * 1.35 + 20
end

-- A hedge section costs a quarter of a lamp (Breakables.rateAllow), so a fast car along a
-- promenade hedge row is not refused halfway down it.
local function rateOk(player: Player, kind: string): boolean
	local log = hits[player]
	if not log then
		log = {}
		hits[player] = log
	end
	return Breakables.rateAllow(log, os.clock(), kind)
end

local function onHit(player: Player, prop: any, vel: any)
	if typeof(prop) ~= "Instance" or typeof(vel) ~= "Vector3" then
		return
	end
	local inst = prop :: Instance
	if not CollectionService:HasTag(inst, Breakables.TAG) or not inst:IsDescendantOf(workspace) then
		return
	end
	if broken[inst] or inst:GetAttribute("BrokenAt") ~= nil then
		return
	end
	local chassis = chassisOf(player)
	local pivot = pivotOf(inst)
	if not chassis or not pivot then
		return
	end
	local d = chassis.Position - pivot.Position
	local dist = Vector3.new(d.X, 0, d.Z).Magnitude
	local serverSpeed = chassis.AssemblyLinearVelocity.Magnitude
	local v = vel :: Vector3
	local cap = speedCap(chassis)
	local ok = Breakables.plausible(dist, radiusOf(inst), serverSpeed, v.Magnitude, cap)
	local kind = inst:GetAttribute("Breakable")
	if not ok or not rateOk(player, if type(kind) == "string" then kind else "") then
		return
	end
	local now = workspace:GetServerTimeNow()
	broken[inst] = now
	inst:SetAttribute("HitVel", Breakables.clampVelocity(v, cap))
	inst:SetAttribute("BrokenAt", now)
end

-- Whether any walker or car stands within `r` of `p` (flat distance, 12 studs up or down).
local function occupied(p: Vector3, r: number): boolean
	local function near(q: Vector3): boolean
		local dx, dz = q.X - p.X, q.Z - p.Z
		return dx * dx + dz * dz < r * r and math.abs(q.Y - p.Y) < 12
	end
	for _, plr in Players:GetPlayers() do
		local ch = plr.Character
		local root = ch and ch:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") and near(root.Position) then
			return true
		end
	end
	local folder = workspace:FindFirstChild("Vehicles")
	if folder then
		for _, m in folder:GetChildren() do
			local c = m:FindFirstChild("Chassis")
			if c and c:IsA("BasePart") and near(c.Position) then
				return true
			end
		end
	end
	return false
end

local function respawnLoop()
	while true do
		task.wait(Breakables.RESPAWN_RETRY)
		local now = workspace:GetServerTimeNow()
		for prop, at in broken do
			if not prop:IsDescendantOf(workspace) then
				broken[prop] = nil
			elseif now - at >= Breakables.RESPAWN then
				local pivot = pivotOf(prop)
				if pivot and not occupied(pivot.Position, radiusOf(prop) + Breakables.RESPAWN_CLEAR) then
					broken[prop] = nil
					prop:SetAttribute("BrokenAt", nil)
					prop:SetAttribute("HitVel", nil)
				end
			end
		end
	end
end

function Service.init()
	Net.event("HitProp").OnServerEvent:Connect(onHit)
	Players.PlayerRemoving:Connect(function(p: Player)
		hits[p] = nil
	end)
	task.spawn(respawnLoop)
end

-- Admin and dev tools: every broken prop stands again now.
function Service.restoreAll(): number
	local n = 0
	for prop in broken do
		prop:SetAttribute("BrokenAt", nil)
		prop:SetAttribute("HitVel", nil)
		n += 1
	end
	table.clear(broken)
	return n
end

return Service
