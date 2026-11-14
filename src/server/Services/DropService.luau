--!strict
-- Shared drops on the public boulevard: timed rolls (cash bag, sponsor crate, golden wheel nut),
-- natural and bought Cash Rain. First non-AFK player to reach one gets it. Pickup is a server
-- distance check (Drop Magnet triples the radius). Clients animate anything tagged "Drop".
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Drops = require(Shared.Config.Drops)
local Shop = require(Shared.Config.Shop)
local Geometry = require(Shared.Util.Geometry)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local RewardService = require(script.Parent.RewardService)

local DropService = {}

local HOVER = 2.4 -- item centre above the floor
local RAIN_KEY = "Rain"

type Active = {
	model: Model,
	rarity: string,
	position: Vector3,
	expires: number,
	seconds: number,
	boostMinutes: number?,
	minimum: number,
}

local active: { Active } = {}
local folder: Folder
local zones: { BasePart } = {}
local rng = Random.new()
local nextId = 0
local lastPos: { [Player]: Vector3 } = {}

local function hex(s: string): Color3
	return Color3.fromHex(s)
end

local DROP_PROPS = {
	Anchored = true,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	CastShadow = false,
	CollisionGroup = "Drop",
}

local function props(extra: { [string]: any }): any
	local t = table.clone(DROP_PROPS) :: { [string]: any }
	for k, v in extra do
		t[k] = v
	end
	return t
end

-- Item visuals, built around the origin (client spins and bobs the "Item" model).
local function cashBag(item: Model)
	-- two banded bundles of notes, the top one turned a little
	local note = Color3.fromRGB(86, 168, 104)
	local band = Color3.fromRGB(242, 236, 218)
	for k, yaw in { 0, 14 } do
		local cf = CFrame.new(0, (k - 1.5) * 0.6, 0) * CFrame.Angles(0, math.rad(yaw), 0)
		local brick = Geometry.part(item, Vector3.new(2.4, 0.6, 1.2), cf, props({ Color = note, Material = Enum.Material.SmoothPlastic, Name = "Notes" }))
		Geometry.part(item, Vector3.new(0.5, 0.8, 1.4), cf, props({ Color = band, Material = Enum.Material.SmoothPlastic, Name = "Band" }))
		if k == 2 then
			for _, face in { Enum.NormalId.Top, Enum.NormalId.Bottom } do
				local g = Instance.new("SurfaceGui")
				g.Face = face
				g.CanvasSize = Vector2.new(240, 120)
				g.LightInfluence = 0.4
				g.Parent = brick
				for _, x in { 0.04, 0.68 } do
					local t = Instance.new("TextLabel")
					t.BackgroundTransparency = 1
					t.Position = UDim2.fromScale(x, 0.1)
					t.Size = UDim2.fromScale(0.28, 0.8)
					t.Text = "$"
					t.Font = Enum.Font.GothamBlack
					t.TextScaled = true
					t.TextColor3 = Color3.fromRGB(226, 246, 230)
					t.Parent = g
				end
			end
		end
	end
end

local function crate(item: Model)
	local body = Color3.fromRGB(40, 44, 52)
	local trim = Color3.fromRGB(79, 163, 255)
	Geometry.part(item, Vector3.new(2.4, 2.4, 2.4), CFrame.new(), props({ Color = body, Material = Enum.Material.Metal, Name = "Box" }))
	-- edge rails sit 0.1 proud of every face they cross
	for _, axis in { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis } do
		for _, a in { -1, 1 } do
			for _, b in { -1, 1 } do
				local o1 = if axis == Vector3.xAxis then Vector3.yAxis else Vector3.xAxis
				local o2 = axis:Cross(o1)
				local pos = (o1 * a + o2 * b) * 1.2
				local size = axis * 2.6 + (Vector3.one - axis) * 0.32
				Geometry.part(item, size, CFrame.new(pos), props({ Color = trim, Material = Enum.Material.Neon, Name = "Rail" }))
			end
		end
	end
end

local function goldenNut(item: Model)
	local gold = Color3.fromRGB(255, 199, 44)
	local flat = 2.6
	local side = flat / math.sqrt(3)
	for k = 0, 2 do
		Geometry.part(item, Vector3.new(flat, side, 1.0), CFrame.Angles(0, 0, math.rad(60 * k)), props({ Color = gold, Material = Enum.Material.Metal, Reflectance = 0.15, Name = "Hex" }))
	end
	Geometry.cylinder(item, 1.2, 1.15, CFrame.Angles(0, math.pi / 2, 0), props({ Color = Color3.fromRGB(70, 54, 12), Material = Enum.Material.Metal, Name = "Bore" }))
end

local function coin(item: Model)
	Geometry.cylinder(item, 0.28, 1.8, CFrame.Angles(0, math.pi / 2, 0), props({ Color = Color3.fromRGB(255, 199, 44), Material = Enum.Material.Metal, Reflectance = 0.2, Name = "Coin" }))
	Geometry.cylinder(item, 0.48, 1.2, CFrame.Angles(0, math.pi / 2, 0), props({ Color = Color3.fromRGB(232, 170, 30), Material = Enum.Material.Metal, Name = "Face" }))
end

local function makeDrop(rarity: string, floor: Vector3, colour: Color3, lifetime: number): Model
	nextId += 1
	local m = Instance.new("Model")
	m.Name = "Drop_" .. nextId
	m:SetAttribute("Rarity", rarity)
	m:SetAttribute("SpawnedAt", workspace:GetServerTimeNow())
	m:SetAttribute("Expires", workspace:GetServerTimeNow() + lifetime)
	local item = Instance.new("Model")
	item.Name = "Item"
	item.Parent = m
	if rarity == "Cash" then
		cashBag(item)
	elseif rarity == "Crate" then
		crate(item)
	elseif rarity == "GoldenNut" then
		goldenNut(item)
	else
		coin(item)
	end
	item:PivotTo(CFrame.new(floor + Vector3.new(0, if rarity == RAIN_KEY then 1.4 else HOVER, 0)))
	if rarity ~= RAIN_KEY then
		-- light pillar and ground ring
		Geometry.cylinder(m, 60, 1.4, CFrame.new(floor + Vector3.new(0, 30.2, 0)) * CFrame.Angles(0, 0, math.pi / 2), props({ Color = colour, Material = Enum.Material.Neon, Transparency = 0.78, Name = "Pillar" }))
		Geometry.cylinder(m, 0.1, 5, CFrame.new(floor + Vector3.new(0, 0.05, 0)) * CFrame.Angles(0, 0, math.pi / 2), props({ Color = colour, Material = Enum.Material.Neon, Transparency = 0.35, Name = "Ring" }))
	end
	local light = Instance.new("PointLight")
	light.Color = colour
	light.Range = if rarity == RAIN_KEY then 6 else 14
	light.Brightness = 2
	light.Parent = item:FindFirstChildWhichIsA("BasePart")
	m.PrimaryPart = item:FindFirstChildWhichIsA("BasePart")
	CollectionService:AddTag(m, "Drop")
	m.Parent = folder
	return m
end

-- A random walkable point in a drop zone: lands on the floor, not on a bench, truck or planter.
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Include

local function randomFloor(awayFromPlayers: boolean): Vector3?
	if #zones == 0 then
		return nil
	end
	local total = 0
	for _, z in zones do
		total += z.Size.X * z.Size.Z
	end
	for _ = 1, 12 do
		local pick = rng:NextNumber() * total
		local zone = zones[1]
		for _, z in zones do
			pick -= z.Size.X * z.Size.Z
			if pick <= 0 then
				zone = z
				break
			end
		end
		local local_ = Vector3.new(rng:NextNumber(-0.5, 0.5) * zone.Size.X, 0, rng:NextNumber(-0.5, 0.5) * zone.Size.Z)
		local top = zone.CFrame:PointToWorldSpace(local_) + Vector3.new(0, 40, 0)
		local hit = workspace:Raycast(top, Vector3.new(0, -60, 0), params)
		local floorY = zone.Position.Y - zone.Size.Y / 2
		if hit and math.abs(hit.Position.Y - floorY) < 0.4 then
			local ok = true
			if awayFromPlayers then
				for _, p in Players:GetPlayers() do
					local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
					if root and (root.Position - hit.Position).Magnitude < Drops.MIN_SPAWN_DISTANCE then
						ok = false
						break
					end
				end
			end
			if ok then
				return hit.Position
			end
		end
	end
	return nil
end

local function roll(): Drops.Rarity
	local total = 0
	for _, r in Drops.Rarities do
		total += r.weight
	end
	local pick = rng:NextNumber() * total
	for _, r in Drops.Rarities do
		pick -= r.weight
		if pick <= 0 then
			return r
		end
	end
	return Drops.Rarities[1]
end

local function spawnTimed()
	if #active >= Drops.MAX_ACTIVE or #Players:GetPlayers() == 0 then
		return
	end
	local r = roll()
	local floor = randomFloor(true)
	if not floor then
		return
	end
	local m = makeDrop(r.key, floor, hex(r.beam), r.lifetime)
	table.insert(active, {
		model = m,
		rarity = r.key,
		position = floor,
		expires = workspace:GetServerTimeNow() + r.lifetime,
		seconds = r.seconds,
		boostMinutes = r.boostMinutes,
		minimum = Drops.MIN_VALUE,
	})
end

local raining = false

-- Cash Rain over the boulevard for everyone in the server.
function DropService.cashRain(by: string?)
	if raining then
		-- a second purchase during a rain extends it with another full batch
		task.delay(Drops.RAIN_DURATION * 0.6, DropService.cashRain, by)
		return
	end
	raining = true
	Net.event("CashRain"):FireAllClients({ by = by, duration = Drops.RAIN_DURATION })
	if by then
		Net.event("Notify"):FireAllClients(("%s made it rain cash on the boulevard!"):format(by), "Gold")
	end
	local spread = Drops.RAIN_DURATION * 0.75
	for i = 1, Drops.RAIN_PICKUPS do
		task.delay(spread * (i - 1) / Drops.RAIN_PICKUPS, function()
			local floor = randomFloor(false)
			if floor then
				local life = Drops.RAIN_DURATION - spread * (i - 1) / Drops.RAIN_PICKUPS + 8
				local m = makeDrop(RAIN_KEY, floor, Color3.fromRGB(255, 199, 44), life)
				table.insert(active, {
					model = m,
					rarity = RAIN_KEY,
					position = floor,
					expires = workspace:GetServerTimeNow() + life,
					seconds = Drops.RAIN_SECONDS_EACH,
					boostMinutes = nil,
					minimum = math.floor(Drops.MIN_VALUE / 2),
				})
			end
		end)
	end
	task.delay(Drops.RAIN_DURATION, function()
		raining = false
	end)
end

local function award(player: Player, d: Active)
	local cash = PlayerData.incomeSeconds(player, d.seconds, d.minimum)
	PlayerData.addCash(player, cash)
	if d.boostMinutes then
		PlayerData.addBoost(player, d.boostMinutes)
	end
	local s = PlayerData.get(player)
	if s then
		s.data.stats.drops += 1
		PlayerData.patch(player, "stats")
	end
	Net.event("DropTaken"):FireAllClients({
		by = player.DisplayName,
		userId = player.UserId,
		rarity = d.rarity,
		amount = math.floor(cash + 0.5),
		position = d.position,
	})
	RewardService.check(player)
end

local function pickups()
	local now = workspace:GetServerTimeNow()
	local roots: { { player: Player, pos: Vector3, radius: number } } = {}
	for _, p in Players:GetPlayers() do
		local s = PlayerData.get(p)
		local root = p.Character and p.Character:FindFirstChild("HumanoidRootPart") :: BasePart?
		if s and root then
			-- moving counts as input for the AFK check
			local last = lastPos[p]
			if not last or (root.Position - last).Magnitude > 1.5 then
				lastPos[p] = root.Position
				PlayerData.markInput(p)
			end
			if not PlayerData.isAfk(p, Drops.AFK_SECONDS) then
				local radius = Drops.PICKUP_RADIUS * (if s.passes.DropMagnet then Shop.DROP_MAGNET_RADIUS_MULT else 1)
				table.insert(roots, { player = p, pos = root.Position, radius = radius })
			end
		end
	end
	for i = #active, 1, -1 do
		local d = active[i]
		if now >= d.expires or not d.model.Parent then
			d.model:Destroy()
			table.remove(active, i)
			continue
		end
		local best: Player? = nil
		local bestDist = math.huge
		for _, r in roots do
			local dist = (r.pos - (d.position + Vector3.new(0, HOVER, 0))).Magnitude
			if dist <= r.radius and dist < bestDist then
				best, bestDist = r.player, dist
			end
		end
		if best then
			table.remove(active, i)
			d.model:Destroy()
			award(best, d)
		end
	end
end

function DropService.init()
	folder = Instance.new("Folder")
	folder.Name = "Drops"
	folder.Parent = workspace
	local world = workspace:FindFirstChild("World")
	local zf = world and world:FindFirstChild("DropZones")
	if zf then
		for _, z in zf:GetChildren() do
			if z:IsA("BasePart") then
				table.insert(zones, z)
			end
		end
	end
	if world then
		params.FilterDescendantsInstances = { world }
	end
	Players.PlayerRemoving:Connect(function(p)
		lastPos[p] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(rng:NextNumber(Drops.SPAWN_INTERVAL[1], Drops.SPAWN_INTERVAL[2]))
			pcall(spawnTimed)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(rng:NextNumber(Drops.RAIN_EVERY[1], Drops.RAIN_EVERY[2]))
			if #Players:GetPlayers() > 0 then
				DropService.cashRain(nil)
			end
		end
	end)
	task.spawn(function()
		while true do
			task.wait(0.2)
			local ok, err = pcall(pickups)
			if not ok then
				warn("[DropService] " .. tostring(err))
			end
		end
	end)
end

-- Dev/testing helper: spawn one drop of a rarity now.
function DropService.debugSpawn(key: string): boolean
	local r = Drops.ByKey[key]
	local floor = randomFloor(false)
	if not r or not floor then
		return false
	end
	local m = makeDrop(r.key, floor, hex(r.beam), r.lifetime)
	table.insert(active, { model = m, rarity = r.key, position = floor, expires = workspace:GetServerTimeNow() + r.lifetime, seconds = r.seconds, boostMinutes = r.boostMinutes, minimum = Drops.MIN_VALUE })
	return true
end

return DropService
