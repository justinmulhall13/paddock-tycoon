--!strict
-- Plot assignment, ownership, the owner door and spawn-at-home. Each plot is one fictional team.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local World = require(Shared.Config.World)
local Teams = require(Shared.Config.Teams)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)

local Plots = {}

export type Plot = {
	index: number,
	team: Teams.Team,
	origin: CFrame,
	model: Model,
	owner: Player?,
	friendCache: { [number]: boolean | "pending" },
}

Plots.list = {} :: { Plot }
local byPlayer: { [Player]: Plot } = {}

local claimedEvent = Instance.new("BindableEvent")
local releasedEvent = Instance.new("BindableEvent")
Plots.Claimed = claimedEvent.Event -- (plot, player)
Plots.Released = releasedEvent.Event -- (plot, player)

local HALF_X = World.PLOT_SIZE_X / 2
local HALF_Z = World.PLOT_SIZE_Z / 2
local FRIEND_RETRY_SECONDS = 10 -- a failed friend lookup is asked again after this

function Plots.of(player: Player): Plot?
	return byPlayer[player]
end

function Plots.toWorld(plot: Plot, x: number, y: number, z: number): Vector3
	return plot.origin:PointToWorldSpace(Vector3.new(x, y, z))
end

function Plots.toLocal(plot: Plot, pos: Vector3): Vector3
	return plot.origin:PointToObjectSpace(pos)
end

-- Is a world position inside the plot fence? `margin` shrinks (+) or grows (-) the box.
function Plots.contains(plot: Plot, pos: Vector3, margin: number?): boolean
	local l = plot.origin:PointToObjectSpace(pos)
	local m = margin or 0
	return math.abs(l.X) <= HALF_X - m and l.Z >= -HALF_Z + m and l.Z <= HALF_Z - m
end

function Plots.at(pos: Vector3): Plot?
	for _, plot in Plots.list do
		if Plots.contains(plot, pos) then
			return plot
		end
	end
	return nil
end

function Plots.spawnCFrame(plot: Plot): CFrame
	-- Inside the door, facing the walk-over buy pads (BuyPads, local -X); the plot track is to the left.
	return plot.origin * CFrame.new(-235, 4, -205) * CFrame.Angles(0, math.pi / 2, 0)
end

-- Just outside the owner door on the boulevard, facing the boulevard (away from the plot, -Z).
function Plots.doorOutsideCFrame(plot: Plot): CFrame
	return plot.origin * CFrame.new(World.DOOR_LOCAL_X, 4, -HALF_Z - 14)
end

local function isAllowed(plot: Plot, player: Player): boolean
	local owner = plot.owner
	if owner == nil then
		return true -- unclaimed plots are open to look around
	end
	if owner == player then
		return true
	end
	local mode = plot.model:GetAttribute("DoorMode") or "Locked"
	if mode == "Open" then
		return true
	end
	if mode == "Friends" then
		local id = player.UserId
		local cache = plot.friendCache
		local cached = cache[id]
		if cached == nil then
			cache[id] = "pending" -- one lookup at a time
			task.spawn(function()
				local ok, res = pcall(function()
					return player:IsFriendsWith(owner.UserId)
				end)
				if ok then
					cache[id] = res == true
				else
					task.wait(FRIEND_RETRY_SECONDS) -- a web error is not an answer: ask again later
					if cache[id] == "pending" then
						cache[id] = nil
					end
				end
			end)
		end
		return cached ~= false -- give the benefit of the doubt while the lookup runs
	end
	return false
end

Plots.isAllowed = isAllowed

local function eject(plot: Plot, player: Player)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not hum or not root then
		return
	end
	local target = Plots.doorOutsideCFrame(plot)
	local seat = hum.SeatPart
	if seat then
		local vehicle = seat:FindFirstAncestorWhichIsA("Model")
		if vehicle and vehicle:GetAttribute("IsVehicle") then
			vehicle:PivotTo(target + Vector3.new(0, 6, 0))
			for _, p in vehicle:GetDescendants() do
				if p:IsA("BasePart") then
					p.AssemblyLinearVelocity = Vector3.zero
				end
			end
			Net.event("Notify"):FireClient(player, "That's the " .. plot.team.name .. " team's paddock. Owners only!", "Bad")
			return
		end
	end
	char:PivotTo(target)
	root.AssemblyLinearVelocity = target.LookVector * 30 + Vector3.new(0, 20, 0)
	Net.event("Notify"):FireClient(player, "That's the " .. plot.team.name .. " team's paddock. Owners only!", "Bad")
end

local function claim(player: Player): Plot?
	if byPlayer[player] then
		return byPlayer[player]
	end
	for _, plot in Plots.list do
		if plot.owner == nil then
			plot.owner = player
			plot.friendCache = {}
			byPlayer[player] = plot
			plot.model:SetAttribute("OwnerUserId", player.UserId)
			plot.model:SetAttribute("OwnerName", player.DisplayName)
			player:SetAttribute("PlotIndex", plot.index)
			player:SetAttribute("TeamId", plot.team.id)
			local s = PlayerData.get(player)
			plot.model:SetAttribute("DoorMode", s and s.data.settings.door or "Locked")
			claimedEvent:Fire(plot, player)
			return plot
		end
	end
	return nil
end

local function release(player: Player)
	local plot = byPlayer[player]
	if not plot then
		return
	end
	byPlayer[player] = nil
	plot.owner = nil
	plot.model:SetAttribute("OwnerUserId", nil)
	plot.model:SetAttribute("OwnerName", nil)
	plot.model:SetAttribute("DoorMode", "Open")
	releasedEvent:Fire(plot, player)
end

function Plots.init(contentFolder: Folder)
	local folder = contentFolder:FindFirstChild("Plots") or Instance.new("Folder")
	folder.Name = "Plots"
	folder.Parent = contentFolder
	for i, spot in World.Plots do
		local team = Teams.List[i]
		local model = folder:FindFirstChild("Plot_" .. i) :: Model?
		if not model then
			local m = Instance.new("Model")
			m.Name = "Plot_" .. i
			m.Parent = folder
			model = m
		end
		local origin = CFrame.new(spot.x, World.GROUND_Y, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0)
		local plotModel = model :: Model
		plotModel:SetAttribute("Index", i)
		plotModel:SetAttribute("TeamId", team.id)
		plotModel:SetAttribute("Origin", origin)
		plotModel:SetAttribute("DoorMode", "Open")
		table.insert(Plots.list, {
			index = i,
			team = team,
			origin = origin,
			model = plotModel,
			owner = nil,
			friendCache = {},
		})
	end

	PlayerData.Loaded:Connect(function(player: Player)
		local plot = claim(player)
		if not plot then
			player:Kick("This server is full. Please join another one!")
			return
		end
		local function onCharacter(char: Model)
			task.defer(function()
				local root = char:WaitForChild("HumanoidRootPart", 5)
				if root and byPlayer[player] == plot then
					char:PivotTo(Plots.spawnCFrame(plot))
				end
			end)
		end
		player.CharacterAdded:Connect(onCharacter)
		if player.Character then
			onCharacter(player.Character)
		end
	end)
	Players.PlayerRemoving:Connect(release)

	Net.func("SetDoor").OnServerInvoke = function(player: Player, mode: any)
		if mode ~= "Locked" and mode ~= "Friends" and mode ~= "Open" then
			return false, "Bad mode"
		end
		local plot = byPlayer[player]
		local s = PlayerData.get(player)
		if not plot or not s then
			return false, "No plot"
		end
		s.data.settings.door = mode
		plot.model:SetAttribute("DoorMode", mode)
		PlayerData.patch(player, "settings")
		return true, nil
	end

	-- Owner door enforcement (4 Hz).
	task.spawn(function()
		while true do
			task.wait(0.25)
			for _, player in Players:GetPlayers() do
				local char = player.Character
				local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
				if root then
					local plot = Plots.at(root.Position)
					if plot and not isAllowed(plot, player) then
						eject(plot, player)
					end
				end
			end
		end
	end)
end

return Plots
