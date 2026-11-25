--!strict
-- Neon Trails pass: team-colour light trails behind the owner's car (from each rear tyre) and their
-- shoes. Built on the server so every client sees them; a 1 Hz sweep adds and removes them as the
-- pass, the character and the active car change (a handful of players, so polling is cheap). The
-- shoe trails show on foot only: in a seat (a car, a bike, the helicopter) they switch off at once.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Teams = require(Shared.Config.Teams)
local PlayerData = require(script.Parent.PlayerData)

local Trails = {}

local TAG = "NeonTrail"
local FOOT_PARTS = { "LeftFoot", "RightFoot", "Left Leg", "Right Leg" }
local FALLBACK_TEAM = "Argent"

local function teamOf(player: Player): Teams.Team
	local id = player:GetAttribute("TeamId")
	return Teams.ById[if type(id) == "string" then id else FALLBACK_TEAM] or Teams.List[1]
end

local function colours(player: Player): (Color3, Color3)
	local team = teamOf(player)
	return Color3.fromHex(team.accent), Color3.fromHex(team.primary)
end

local function hasPass(player: Player): boolean
	local s = PlayerData.get(player)
	return s ~= nil and s.passes.NeonTrails == true
end

-- One trail between two attachments `half` studs above and below `at` (in `part` space).
local function addTrail(part: BasePart, at: CFrame, half: number, lifetime: number, a: Color3, b: Color3)
	local top = Instance.new("Attachment")
	top.Name = TAG .. "Top"
	top.CFrame = at * CFrame.new(0, half, 0)
	top.Parent = part
	local bottom = Instance.new("Attachment")
	bottom.Name = TAG .. "Bottom"
	bottom.CFrame = at * CFrame.new(0, -half, 0)
	bottom.Parent = part
	local trail = Instance.new("Trail")
	trail.Name = TAG
	trail.Attachment0 = top
	trail.Attachment1 = bottom
	trail.Lifetime = lifetime
	trail.MinLength = 0.2
	trail.FaceCamera = true
	trail.LightEmission = 1
	trail.LightInfluence = 0
	trail.Brightness = 2
	trail.Color = ColorSequence.new(a, b)
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.15),
		NumberSequenceKeypoint.new(0.6, 0.55),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.WidthScale = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 0.25),
	})
	trail.Parent = part
end

local function strip(root: Instance)
	for _, d in root:GetDescendants() do
		if d.Name == TAG or d.Name == TAG .. "Top" or d.Name == TAG .. "Bottom" then
			d:Destroy()
		end
	end
end

-- The tag holds the team id the trails were coloured with, so a team change recolours them.
local function marked(root: Instance): string?
	local v = root:GetAttribute(TAG)
	return if type(v) == "string" then v else nil
end

local function decorateCharacter(player: Player, char: Model)
	local a, b = colours(player)
	for _, name in FOOT_PARTS do
		local foot = char:FindFirstChild(name)
		if foot and foot:IsA("BasePart") then
			-- R15 feet are short; R6 legs are 2 studs tall, so trail from their bottom
			local y = if name:find("Foot") then 0 else -foot.Size.Y / 2 + 0.25
			addTrail(foot, CFrame.new(0, y, 0), 0.18, 0.45, a, b)
		end
	end
	char:SetAttribute(TAG, teamOf(player).id)
end

local function decorateCar(player: Player, car: Model)
	local chassis = car:FindFirstChild("Chassis")
	if not chassis or not chassis:IsA("BasePart") then
		return
	end
	local a, b = colours(player)
	for _, m in chassis:GetChildren() do
		if m:IsA("Attachment") and m.Name:sub(1, 6) == "Mount_" and m:GetAttribute("Front") ~= true then
			local r = m:GetAttribute("Radius")
			local radius = if type(r) == "number" then r else 1
			-- just behind the tyre, low enough to read as a light streak on the road (+Z is the rear)
			local at = CFrame.new(m.Position + Vector3.new(0, -radius * 0.55, radius * 1.05))
			addTrail(chassis, at, math.max(0.15, radius * 0.22), 0.6, a, b)
		end
	end
	car:SetAttribute(TAG, teamOf(player).id)
end

-- Shoe trails on only while the character is out of any seat.
local function syncFeet(char: Model)
	local hum = char:FindFirstChildOfClass("Humanoid")
	local onFoot = hum == nil or hum.SeatPart == nil
	for _, name in FOOT_PARTS do
		local foot = char:FindFirstChild(name)
		if foot then
			for _, d in foot:GetChildren() do
				if d:IsA("Trail") and d.Name == TAG then
					d.Enabled = onFoot
				end
			end
		end
	end
end

local watched: { [Humanoid]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function carsOf(player: Player): { Model }
	local out = {}
	local folder = workspace:FindFirstChild("Vehicles")
	if not folder then
		return out
	end
	for _, m in folder:GetChildren() do
		if m:IsA("Model") and m:GetAttribute("OwnerUserId") == player.UserId then
			table.insert(out, m)
		end
	end
	return out
end

local function sweep(player: Player)
	local on = hasPass(player)
	local team = teamOf(player).id
	local function refresh(root: Model, decorate: (Player, Model) -> ())
		local tag = marked(root)
		if tag and (not on or tag ~= team) then
			strip(root)
			root:SetAttribute(TAG, nil)
			tag = nil
		end
		if on and not tag then
			decorate(player, root)
		end
	end
	local char = player.Character
	if char then
		refresh(char, decorateCharacter)
		syncFeet(char)
		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum and not watched[hum] then
			watched[hum] = true
			local c = char
			hum:GetPropertyChangedSignal("SeatPart"):Connect(function()
				syncFeet(c)
			end)
		end
	end
	for _, car in carsOf(player) do
		refresh(car, decorateCar)
	end
end

function Trails.init()
	task.spawn(function()
		while true do
			task.wait(1)
			for _, player in Players:GetPlayers() do
				local ok, err = pcall(sweep, player)
				if not ok then
					warn("[Trails] " .. tostring(err))
				end
			end
		end
	end)
end

return Trails
