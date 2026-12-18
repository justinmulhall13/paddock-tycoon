--!strict
-- Hired AI drivers (up to Economy.MAX_AI_DRIVERS, five; the first from the Shifter Kart point, each
-- next one needs only the one before) lap the owner's track in the owner's best car, spread evenly
-- round the lap (Economy.aiStagger), and pay each lap straight into the owner's cash (there is no vault to collect; owner, 2026-11-22). The server only runs a
-- lap clock (AILapTime = the car's SpeedProfile lap on this layout x Economy.AI_LAP_SLOWDOWN);
-- clients animate ghost cars from the plot attributes AIDrivers / AIVehicle / AILapTime / AIEpoch /
-- AITier, so every client sees the same positions. Offline drivers earn a share, capped, paid in
-- on join. The cash panel's "+$x a second" is their rate (Progress.aiRate, PlayerData.passiveRate).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Economy = require(Shared.Config.Economy)
local Progress = require(Shared.Config.Progress)
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local AIDrivers = {}

type Run = {
	key: string, -- config signature; a change restarts the clock
	drivers: number,
	vehicle: string,
	lapTime: number,
	epoch: number,
	paid: { number }, -- laps paid per driver
}

local runs: { [number]: Run } = {}

-- Cash one AI lap pays right now for this owner (Progress.aiLapCash: the same number the HUD's
-- passive rate is built from).
local function aiLapCash(player: Player, s: PlayerData.Session): number
	return Progress.aiLapCash(s.derived, PlayerData.globalMult(player)) or 0
end

-- Lap time from the car's ideal speed profile on this layout, slowed down a touch (AI drivers are
-- a little off a clean player lap). Falls back to the old corner-factor estimate if the profile
-- can't be built, so the drivers keep paying.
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

-- AI winnings go straight into cash as they are earned.
local function pay(player: Player, amount: number, sku: string)
	if amount > 0 then
		PlayerData.addCash(player, amount, sku)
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
	local drivers = math.min(Economy.MAX_AI_DRIVERS, s.derived.aiDrivers)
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
	-- driver k starts Economy.aiStagger(k, n) of a lap ahead so the cars are spread out (the ghost
	-- cars in Controllers/GhostCars run on the same clock)
	local due = 0
	for k = 1, run.drivers do
		local laps = math.floor((now - run.epoch) / run.lapTime + Economy.aiStagger(k, run.drivers))
		if laps > run.paid[k] then
			due += laps - run.paid[k]
			run.paid[k] = laps
		end
	end
	if due > 0 then
		pay(owner, due * aiLapCash(owner, s), "AIDrivers")
	end
end

-- Offline earnings: paid into cash on join, once the pass check is done (2x Cash and VIP count).
local OFFLINE_DELAY = 4 -- seconds after the save loads
local PASS_WAIT = 30 -- longest wait after that for the pass check before paying without it
local function offline(player: Player, s: PlayerData.Session, joinedAt: number)
	-- settled from here on (nothing below yields): saves may stamp lastOnline now
	s.offlinePaid = true
	local last = s.data.lastOnline
	local vehicle = s.derived.bestVehicle
	if last <= 0 or s.derived.aiDrivers <= 0 or not vehicle then
		return
	end
	local away = math.min(joinedAt - last, Economy.OFFLINE_CAP_SECONDS)
	if away < 60 then
		return
	end
	local plot = Plots.of(player) or Plots.list[1]
	local lapTime = aiLapTime(plot, s.derived.trackTier, vehicle)
	local perLap = aiLapCash(player, s)
	if s.data.boostSeconds > 0 then
		perLap /= 2 -- boosts only count while online
	end
	local earned = math.floor(perLap * math.min(Economy.MAX_AI_DRIVERS, s.derived.aiDrivers) * (away / lapTime) * Economy.OFFLINE_SHARE)
	if earned <= 0 then
		return
	end
	pay(player, earned, "AIDriversOffline")
	Net.event("Notify"):FireClient(player, ("Your drivers earned %s while you were away"):format(Format.cash(earned)), "Gold")
end

function AIDrivers.init()
	PlayerData.Loaded:Connect(function(player: Player, s: PlayerData.Session)
		local joinedAt = os.time()
		task.spawn(function()
			task.wait(OFFLINE_DELAY)
			local t0 = os.clock()
			while not s.passesChecked and os.clock() - t0 < PASS_WAIT and PlayerData.get(player) == s do
				task.wait(0.5)
			end
			if PlayerData.get(player) == s then
				offline(player, s, joinedAt)
			end
		end)
	end)
	Plots.Released:Connect(clear)
	-- lap clock (1 Hz)
	task.spawn(function()
		while true do
			task.wait(1)
			local now = workspace:GetServerTimeNow()
			for _, plot in Plots.list do
				local ok, err = pcall(tickPlot, plot, now)
				if not ok then
					warn("[AIDrivers] " .. tostring(err))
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
