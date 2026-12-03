--!strict
-- The race lobby (World.Lobby): every session's first spawn (WorldHub builds the SpawnLocation
-- there), where GO TO RACE brings players, and the safe teleport both directions use. Owns the
-- GoToPlot remote: the claim screen's "teleport to my paddock" and the top bar's PADDOCK button.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local World = require(Shared.Config.World)
local Circuit = require(Shared.Config.Circuit)
local Net = require(Shared.Net.Net)
local Plots = require(script.Parent.Plots)
local VehicleService = require(script.Parent.VehicleService)

local Lobby = {}

local L = World.Lobby
local WALK_Y = 0.3 -- promenade paving top
local PLAZA_Y = 0.5 -- infield plaza paving top (WorldHub PY)
local STREAM_TIMEOUT = 6
local TELEPORT_COOLDOWN = 2
local SPREAD = 9 -- studs: arrivals land on a ring this wide around the pad so they never stack

local lastTeleport: { [Player]: number } = {}

-- Arrival spot: on the pad (random point within SPREAD), facing the circuit (+Z).
function Lobby.spawnCFrame(): CFrame
	local a = math.random() * math.pi * 2
	local r = math.random() * SPREAD
	local p = Vector3.new(L.x + math.cos(a) * r, WALK_Y + 3, L.spawnZ + math.sin(a) * r)
	return CFrame.lookAt(p, p + Vector3.zAxis)
end

-- The finish arrival (Config/Circuit BoardsArrival): on the infield plaza in front of the three
-- leaderboards, a random point within its spread, facing TOP EARNERS. RaceService puts a driver
-- here the moment they take the chequered flag.
function Lobby.boardsCFrame(): CFrame
	local B = Circuit.BoardsArrival
	local a = math.random() * math.pi * 2
	local r = math.random() * B.spread
	local p = Vector3.new(B.x + math.cos(a) * r, PLAZA_Y + 3, B.z + math.sin(a) * r)
	return CFrame.lookAt(p, Vector3.new(B.lookX, p.Y, B.lookZ))
end

function Lobby.contains(pos: Vector3): boolean
	return pos.X >= L.boxX0 and pos.X <= L.boxX1 and pos.Z >= L.boxZ0 and pos.Z <= L.boxZ1 and pos.Y < 60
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
