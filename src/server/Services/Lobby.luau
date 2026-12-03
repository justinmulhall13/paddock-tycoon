--!strict
-- The hub (Config/Circuit Hub) on the infield plaza, by the trophy monument and the three
-- leaderboards: it is the race lobby. Every session's first spawn (WorldHub builds the
-- SpawnLocation there), where GO TO RACE brings players, where a driver lands on foot at the
-- chequered flag (RaceService sendToBoards) and where a player with no paddock goes home to; and the
-- safe teleport all of them use. Owns the GoToPlot remote: the claim screen's "teleport to my
-- paddock" and the top bar's PADDOCK button.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Circuit = require(Shared.Config.Circuit)
local Net = require(Shared.Net.Net)
local Plots = require(script.Parent.Plots)
local VehicleService = require(script.Parent.VehicleService)

local Lobby = {}

local HUB = Circuit.Hub
local PLAZA = Circuit.Plaza
local PAD_TOP = 0.8 -- the RACE LOBBY pad's top (WorldHub: plaza paving 0.5, the pad 0.3 proud)
local STREAM_TIMEOUT = 6
local TELEPORT_COOLDOWN = 2
local PLAZA_CEILING = 60 -- "on the plaza" stops here (the trophy's rim is at about 35)

local lastTeleport: { [Player]: number } = {}

-- A hub arrival: a random point within HUB.spread of the pad's centre (arrivals never stack),
-- standing on the pad, facing the leaderboards. First spawn, GO TO RACE, the finish and a
-- paddock-less trip home all land here.
function Lobby.spawnCFrame(): CFrame
	local a = math.random() * math.pi * 2
	local r = math.random() * HUB.spread
	local p = Vector3.new(HUB.x + math.cos(a) * r, PAD_TOP + 3, HUB.z + math.sin(a) * r)
	return CFrame.lookAt(p, Vector3.new(HUB.lookX, p.Y, HUB.lookZ))
end

-- Already at the hub: anywhere on the infield plaza (GO TO RACE then has nothing to move).
function Lobby.contains(pos: Vector3): boolean
	return pos.X >= PLAZA.x0 and pos.X <= PLAZA.x1 and pos.Z >= PLAZA.z0 and pos.Z <= PLAZA.z1 and pos.Y < PLAZA_CEILING
end

-- Move a player's character on foot to `cf`. A plot car they are driving is put away first, and
-- free roam ends (VehicleService.endRoam: the Roam car, driven or parked, is removed); a race car
-- can't be left this way. Streams the target in before the move.
function Lobby.teleport(player: Player, cf: CFrame): (boolean, string?)
	local c = os.clock()
	local last = lastTeleport[player]
	if last and c - last < TELEPORT_COOLDOWN then
		return false, "One moment"
	end
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not hum or not root or hum.Health <= 0 then
		return false, "Not ready yet"
	end
	local model = VehicleService.active(player)
	if model then
		local mode = model:GetAttribute("Mode")
		if mode == "Race" then
			return false, "You're in a race"
		end
		if mode == "Roam" then
			VehicleService.endRoam(player)
		else
			VehicleService.despawn(player)
		end
	end
	local seat = hum.SeatPart
	if seat then
		local weld = seat:FindFirstChild("SeatWeld")
		if weld then
			weld:Destroy()
		end
		hum.Sit = false
	end
	lastTeleport[player] = c
	pcall(function()
		player:RequestStreamAroundAsync(cf.Position, STREAM_TIMEOUT)
	end)
	if char.Parent == nil or player.Character ~= char or hum.Health <= 0 then
		return false, "Not ready yet"
	end
	-- a car placed while we streamed (the grid at the Open -> Grid edge) must not be dragged along
	local spawned = VehicleService.active(player)
	if spawned then
		return false, if spawned:GetAttribute("Mode") == "Race" then "You're in a race" else "Not ready yet"
	end
	char:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	return true, nil
end

function Lobby.init()
	-- PADDOCK: from anywhere, the island included. Lobby.teleport ends free roam (endRoam) first.
	Net.func("GoToPlot").OnServerInvoke = function(player: Player): (boolean, string?)
		local plot = Plots.of(player)
		if not plot then
			return false, "Claim a paddock first"
		end
		local ok, why = Lobby.teleport(player, Plots.spawnCFrame(plot))
		if not ok then
			return false, why
		end
		return true, nil
	end
	Players.PlayerRemoving:Connect(function(player)
		lastTeleport[player] = nil
	end)
end

return Lobby
