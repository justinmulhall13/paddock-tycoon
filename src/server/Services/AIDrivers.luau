--!strict
-- Hired AI drivers (max 2) lap the owner's track in the owner's best car and pay into the Team
-- Vault. The server only runs a lap clock (AILapTime = the car's SpeedProfile lap on this layout
-- x Economy.AI_LAP_SLOWDOWN); clients animate ghost cars from the plot attributes
-- AIDrivers / AIVehicle / AILapTime / AIEpoch / AITier, so every client sees the same positions.
-- Auto-Collect sends winnings straight to the wallet. Offline drivers earn a share, capped.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Economy = require(Shared.Config.Economy)
local Progress = require(Shared.Config.Progress)
local Tracks = require(Shared.Config.Tracks)
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local AIDrivers = {}

local PAD_RADIUS = 5 -- standing on the vault pad collects
local REMOTE_RADIUS = 24 -- the Collect button works this close to the vault

type Run = {
	key: string, -- config signature; a change restarts the clock
	drivers: number,
	vehicle: string,
	lapTime: number,
	epoch: number,
	paid: { number }, -- laps paid per driver
}

local runs: { [number]: Run } = {}

-- Cash one AI lap pays right now for this owner.
local function aiLapCash(player: Player, s: PlayerData.Session, vehicle: string): number
	local track = Tracks.byTier(s.derived.trackTier)
	return Economy.lapCash(track.lapBase, Progress.lapMult(vehicle, s.derived), s.derived.bonusPct, PlayerData.globalMult(player), 1)
		* Economy.AI_SHARE
end

-- Lap time from the car's ideal speed profile on this layout, slowed down a touch (AI drivers are
-- a little off a clean player lap). Falls back to the old corner-factor estimate if the profile
-- can't be built, so the vault keeps paying.
local function aiLapTime(plot: Plots.Plot, tier: number, vehicle: string): number
	local path = TrackPath.get(plot.origin, tier)
	local ok, profile = pcall(SpeedProfile.build, path, vehicle, nil)
	if ok and profile and profile.lapTime > 0 then
		return profile.lapTime * Economy.AI_LAP_SLOWDOWN
	end
	warn("[AIDrivers] speed profile failed for " .. vehicle .. ": " .. tostring(profile))
	local v = Vehicles.ById[vehicle]
	return Economy.lapTime(path.length, v.vmax, v.cornerFactor) * Economy.AI_LAP_SLOWDOWN
end

local function clear(plot: Plots.Plot)
	runs[plot.index] = nil
	for _, a in { "AIDrivers", "AIVehicle", "AILapTime", "AIEpoch", "AITier" } do
		plot.model:SetAttribute(a, nil)
	end
end

local function pay(player: Player, amount: number)
	local s = PlayerData.get(player)
	if not s or amount <= 0 then
		return
	end
	if s.passes.AutoCollect then
		PlayerData.addCash(player, amount)
	else
		s.data.vault += math.floor(amount + 0.5)
		PlayerData.patch(player, "vault")
		Net.event("Vault"):FireClient(player, s.data.vault)
	end
end

local function tickPlot(plot: Plots.Plot, now: number)
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	if not owner or not s or s.derived.aiDrivers <= 0 or not s.derived.bestVehicle then
		if runs[plot.index] then
			clear(plot)
		end
		return
	end
	local vehicle = s.derived.bestVehicle :: string
	local tier = s.derived.trackTier
	local drivers = math.min(2, s.derived.aiDrivers)
	local key = ("%d/%s/%d"):format(drivers, vehicle, tier)
	local run = runs[plot.index]
	if not run or run.key ~= key then
		local lapTime = aiLapTime(plot, tier, vehicle)
		run = { key = key, drivers = drivers, vehicle = vehicle, lapTime = lapTime, epoch = now, paid = table.create(drivers, 0) }
		runs[plot.index] = run
		plot.model:SetAttribute("AIDrivers", drivers)
		plot.model:SetAttribute("AIVehicle", vehicle)
		plot.model:SetAttribute("AILapTime", lapTime)
		plot.model:SetAttribute("AITier", tier)
		plot.model:SetAttribute("AIEpoch", now)
		return
	end
	-- driver k starts (k-1)/drivers of a lap behind the line so the two cars are spread out
	local due = 0
	for k = 1, run.drivers do
		local laps = math.floor((now - run.epoch) / run.lapTime + (k - 1) / run.drivers)
		if laps > run.paid[k] then
			due += laps - run.paid[k]
			run.paid[k] = laps
		end
	end
	if due > 0 then
		pay(owner, due * aiLapCash(owner, s, vehicle))
	end
end

local function collect(player: Player): boolean
	local s = PlayerData.get(player)
	local plot = Plots.of(player)
	if not s or not plot or s.data.vault <= 0 then
		return false
	end
	local amount = s.data.vault
	s.data.vault = 0
	PlayerData.patch(player, "vault")
	PlayerData.addCash(player, amount)
	Net.event("Vault"):FireClient(player, 0)
	Net.event("Celebrate"):FireClient(player, "Vault", tostring(amount))
	return true
end

local function padOf(plot: Plots.Plot): BasePart?
	local layers = plot.model:FindFirstChild("Layers")
	local vault = layers and layers:FindFirstChild("Vault")
	local pad = vault and vault:FindFirstChild("VaultPad", true)
	return if pad and pad:IsA("BasePart") then pad else nil
end

local function distanceToPad(player: Player, plot: Plots.Plot): number
	local pad = padOf(plot)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not pad or not root then
		return math.huge
	end
	local d = root.Position - pad.Position
	return Vector3.new(d.X, 0, d.Z).Magnitude
end

-- Offline earnings: credited into the vault on join.
local function offline(player: Player, s: PlayerData.Session)
	local last = s.data.lastOnline
	local vehicle = s.derived.bestVehicle
	if last <= 0 or s.derived.aiDrivers <= 0 or not vehicle then
		return
	end
	local away = math.min(os.time() - last, Economy.OFFLINE_CAP_SECONDS)
	if away < 60 then
		return
	end
	local plot = Plots.of(player) or Plots.list[1]
	local lapTime = aiLapTime(plot, s.derived.trackTier, vehicle)
	local perLap = aiLapCash(player, s, vehicle)
	if s.data.boostSeconds > 0 then
		perLap /= 2 -- boosts only count while online
	end
	local earned = math.floor(perLap * math.min(2, s.derived.aiDrivers) * (away / lapTime) * Economy.OFFLINE_SHARE)
	if earned <= 0 then
		return
	end
	pay(player, earned)
	Net.event("Notify"):FireClient(player, ("Your drivers earned %s while you were away"):format(Format.cash(earned)), "Gold")
end

function AIDrivers.init()
	Net.event("CollectVault").OnServerEvent:Connect(function(player: Player)
		local plot = Plots.of(player)
		if plot and distanceToPad(player, plot) <= REMOTE_RADIUS then
			collect(player)
		end
	end)
	PlayerData.Loaded:Connect(function(player: Player, s: PlayerData.Session)
		task.delay(4, offline, player, s)
	end)
	Plots.Released:Connect(clear)
	-- lap clock (1 Hz) and the vault pad (5 Hz)
	task.spawn(function()
		local n = 0
		while true do
			task.wait(0.2)
			n += 1
			local now = workspace:GetServerTimeNow()
			for _, plot in Plots.list do
				local owner = plot.owner
				if n % 5 == 0 then
					local ok, err = pcall(tickPlot, plot, now)
					if not ok then
						warn("[AIDrivers] " .. tostring(err))
					end
				end
				if owner and distanceToPad(owner, plot) <= PAD_RADIUS then
					collect(owner)
				end
			end
		end
	end)
	Players.PlayerRemoving:Connect(function(player)
		local plot = Plots.of(player)
		if plot then
			clear(plot)
		end
	end)
end

return AIDrivers
