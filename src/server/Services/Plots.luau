--!strict
-- Plot ownership, the owner door and spawn-at-home. Each plot is one team, named by its colour.
--
-- Nobody owns a plot on joining: the first spawn of a session is the hub on the infield plaza (the
-- race lobby, Services/Lobby), where the claim screen (ClaimPlot) picks a free team colour. Walking
-- into a free paddock claims it too. Once a player owns a plot, every respawn puts them by its
-- start line (Config/Land.spawn), ready to run; before that they respawn at the hub.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local World = require(Shared.Config.World)
local Land = require(Shared.Config.Land)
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
local CLAIM_COOLDOWN = 0.5
local lastClaim: { [Player]: number } = {}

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

-- Beside the start line of the owner's track, facing along the main straight (+X) so the first
-- thing a player does is run; the spawn mat (Build/Base) marks it. The camp and its buy pads are a
-- short walk behind, on the right.
function Plots.spawnCFrame(plot: Plot): CFrame
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	local tier = if s then s.derived.trackTier else 0
	local pit = s ~= nil and tier >= 3 and s.data.owned.t_pitlane == true
	local x, z, y = Land.spawn(tier, pit)
	return plot.origin * CFrame.new(x, y + 4, z) * CFrame.Angles(0, -math.pi / 2, 0)
end

-- Just outside the owner door on the boulevard, facing the boulevard (away from the plot, -Z).
function Plots.doorOutsideCFrame(plot: Plot): CFrame
	return plot.origin * CFrame.new(World.DOOR_LOCAL_X, 4, -HALF_Z - 14)
end

-- The door rule a plot runs: the owner's setting once the Owner Door (f_door) is bought; before
-- that the gap in the fence is a rusty gate anyone walks or drives through ("Open").
local function doorMode(player: Player): string
	local s = PlayerData.get(player)
	if not s or s.data.owned.f_door == nil then
		return "Open"
	end
	return s.data.settings.door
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

-- A flyer (its vehicle's Flying attribute on) this high over a plot's ground is flying over it,
-- never in it: the door rule only stops landing in a closed paddock (DESIGN Flight). The HQ's top
-- (the sky lounge and the rooftop helipad) is under 80, so 120 leaves room for a hovering
-- helicopter over the roof.
Plots.FLYOVER_HEIGHT = 120

local function flyingOver(plot: Plot, player: Player, root: BasePart): boolean
	local hum = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	local vehicle = seat and seat:FindFirstAncestorWhichIsA("Model")
	if not vehicle or vehicle:GetAttribute("IsVehicle") ~= true or vehicle:GetAttribute("Flying") ~= true then
		return false
	end
	return root.Position.Y - plot.origin.Position.Y > Plots.FLYOVER_HEIGHT
end

-- A walker the door does not let in is sent out to the promenade, told at most once every
-- EJECT_TOAST_GAP seconds. A seated driver is VehicleService's: its guard moves the car the way
-- it moves every car (frozen and server-owned while it moves, the driver's client told to reset),
-- which a PivotTo here on a car the driver's client owns does not.
local EJECT_TOAST_GAP = 3
local lastEjectToast: { [Player]: number } = {}
local function eject(plot: Plot, player: Player)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not hum or not root then
		return
	end
	local seat = hum.SeatPart
	if seat then
		local vehicle = seat:FindFirstAncestorWhichIsA("Model")
		if vehicle and vehicle:GetAttribute("IsVehicle") then
			return
		end
	end
	local target = Plots.doorOutsideCFrame(plot)
	char:PivotTo(target)
	root.AssemblyLinearVelocity = target.LookVector * 30 + Vector3.new(0, 20, 0)
	local now = os.clock()
	local last = lastEjectToast[player]
	if last == nil or now - last >= EJECT_TOAST_GAP then
		lastEjectToast[player] = now
		Net.event("Notify"):FireClient(player, "That's the " .. plot.team.name .. " team's paddock. Owners only!", "Bad")
	end
end

-- Give `plot` (a free one) to a loaded player who has none yet.
local function claimPlot(player: Player, plot: Plot): Plot
	plot.owner = player
	plot.friendCache = {}
	byPlayer[player] = plot
	plot.model:SetAttribute("OwnerUserId", player.UserId)
	plot.model:SetAttribute("OwnerName", player.DisplayName)
	player:SetAttribute("PlotIndex", plot.index)
	player:SetAttribute("TeamId", plot.team.id)
	plot.model:SetAttribute("DoorMode", doorMode(player))
	claimedEvent:Fire(plot, player)
	return plot
end

-- Remote "ClaimPlot": a free team colour (nil = the first free one).
local function claimRemote(player: Player, teamId: any): (boolean, string?, number?)
	if teamId ~= nil and type(teamId) ~= "string" then
		return false, "Bad team", nil
	end
	local c = os.clock()
	local last = lastClaim[player]
	if last and c - last < CLAIM_COOLDOWN then
		return false, "One moment", nil
	end
	lastClaim[player] = c
	local mine = byPlayer[player]
	if mine then
		return true, nil, mine.index
	end
	if not PlayerData.get(player) then
		return false, "Still loading", nil
	end
	for _, plot in Plots.list do
		if plot.owner == nil and (teamId == nil or plot.team.id == teamId) then
			claimPlot(player, plot)
			return true, nil, plot.index
		end
	end
	return false, if teamId then "That team was just taken. Pick another colour" else "Every paddock is taken", nil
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
		if #Players:GetPlayers() > #Plots.list then
			player:Kick("This server is full. Please join another one!")
			return
		end
		-- the character already here is the session's first spawn (the hub); every later
		-- one goes home once the player owns a plot
		player.CharacterAdded:Connect(function(char: Model)
			task.defer(function()
				local root = char:WaitForChild("HumanoidRootPart", 5)
				local plot = byPlayer[player]
				if root and plot then
					char:PivotTo(Plots.spawnCFrame(plot))
				end
			end)
		end)
	end)
	Players.PlayerRemoving:Connect(function(player)
		release(player)
		lastClaim[player] = nil
		lastEjectToast[player] = nil
	end)
	Net.func("ClaimPlot").OnServerInvoke = claimRemote
	-- buying the Owner Door (or a season reset selling it) switches the plot's door rule
	PlayerData.Changed:Connect(function(player: Player, key: string)
		local plot = byPlayer[player]
		if key == "owned" and plot then
			plot.model:SetAttribute("DoorMode", doorMode(player))
		end
	end)

	Net.func("SetDoor").OnServerInvoke = function(player: Player, mode: any)
		if mode ~= "Locked" and mode ~= "Friends" and mode ~= "Open" then
			return false, "Bad mode"
		end
		local plot = byPlayer[player]
		local s = PlayerData.get(player)
		if not plot or not s then
			return false, "No plot"
		end
		if s.data.owned.f_door == nil then
			return false, "Buy the Owner Door first"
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
					if plot and plot.owner == nil and byPlayer[player] == nil and PlayerData.get(player) then
						-- classic tycoon: walking into a free paddock claims it (flying high over
						-- one does not; landing in it does)
						if not flyingOver(plot, player, root) then
							claimPlot(player, plot)
						end
					elseif plot and not isAllowed(plot, player) and not flyingOver(plot, player, root) then
						eject(plot, player)
					end
				end
			end
		end
	end)
end

return Plots
