--!strict
-- Studio-only test hook. Plugin code (the command bar, Studio MCP) runs with its own module cache,
-- so it can't reach live server state through require. This BindableFunction in ServerStorage
-- gives it a fixed set of test commands instead. Never created outside Studio. grant, upto,
-- pass, cash and setcash mark the save admin-tested like AdminService does, so Studio test
-- progress never reaches the global MOST SEASONS and TOP EARNERS boards.
--   ServerStorage.DevHook:Invoke("grant")              -- own every season-1 item (+ $50K)
--   ServerStorage.DevHook:Invoke("upto", price)          -- own every season-1 item costing at most
--                                                         price (a mid-game plot for reviews)
--   ServerStorage.DevHook:Invoke("pass", key, on)       -- toggle a Robux pass
--   ServerStorage.DevHook:Invoke("cash", amount)
--   ServerStorage.DevHook:Invoke("setcash", amount)      -- set cash exactly (buy-pad colour tests)
--   ServerStorage.DevHook:Invoke("spawn", vehicleId)    -- spawn on the plot like the garage does
--   ServerStorage.DevHook:Invoke("grid", vehicleId, slot) -- spawn on a GP grid slot like a race does
--   ServerStorage.DevHook:Invoke("state")               -- summary of the first player's session
--   ServerStorage.DevHook:Invoke("race", eventKey, seconds) -- next race brought forward: that event
--                                                         (Races.Events key, nil = the usual draw)
--                                                         with its lights `seconds` from now (min 62)
--   ServerStorage.DevHook:Invoke("wear", pct)           -- tyre wear (%) of the first player's race car
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local PlayerData = require(script.Parent.PlayerData)
local VehicleService = require(script.Parent.VehicleService)
local Plots = require(script.Parent.Plots)
local PlotBuild = require(script.Parent.PlotBuild)

local DevHook = {}

local function first(): Player?
	return Players:GetPlayers()[1]
end

local commands: { [string]: (Player, ...any) -> any } = {
	grant = function(p: Player)
		local s = PlayerData.get(p)
		if not s then
			return "no session"
		end
		PlayerData.markAdminTested(p)
		for _, it in Catalog.Items do
			if it.rebirth <= s.data.rebirths then
				s.data.owned[it.id] = true
			end
		end
		-- "owned" first: the client's lists and the Owner Door rule (Plots) follow it
		PlayerData.patch(p, "owned")
		PlayerData.refresh(p)
		PlayerData.addCash(p, 50000)
		local plot = Plots.of(p)
		if plot then
			task.spawn(PlotBuild.rebuild, plot, true)
		end
		return ("best=%s tier=%d ai=%d"):format(tostring(s.derived.bestVehicle), s.derived.trackTier, s.derived.aiDrivers)
	end,
	upto = function(p: Player, price: any)
		local s = PlayerData.get(p)
		local limit = tonumber(price)
		if not s or not limit then
			return "no session or price"
		end
		PlayerData.markAdminTested(p)
		for _, it in Catalog.Items do
			if it.rebirth <= s.data.rebirths and it.price <= limit and not it.luxury then
				s.data.owned[it.id] = true
			end
		end
		PlayerData.patch(p, "owned")
		PlayerData.refresh(p)
		local plot = Plots.of(p)
		if plot then
			task.spawn(PlotBuild.rebuild, plot, true)
		end
		return ("best=%s tier=%d stage=%d"):format(tostring(s.derived.bestVehicle), s.derived.trackTier, s.derived.facilityStage)
	end,
	pass = function(p: Player, key: any, on: any)
		if on ~= false then
			PlayerData.markAdminTested(p)
		end
		PlayerData.setPass(p, tostring(key), on ~= false)
		return "ok"
	end,
	cash = function(p: Player, amount: any)
		PlayerData.markAdminTested(p)
		PlayerData.addCash(p, tonumber(amount) or 0)
		return "ok"
	end,
	setcash = function(p: Player, amount: any)
		local s = PlayerData.get(p)
		if not s then
			return "no session"
		end
		PlayerData.markAdminTested(p)
		s.data.cash = math.max(0, tonumber(amount) or 0)
		PlayerData.patch(p, "cash")
		return "ok"
	end,
	spawn = function(p: Player, vehicleId: any)
		return { VehicleService.spawn(p, vehicleId) }
	end,
	-- spawn on a Grand Prix grid slot the way RaceService does (errors come back as text)
	grid = function(p: Player, vehicleId: any, slot: any)
		local CircuitPath = require(Shared.Track.CircuitPath)
		local cf = CircuitPath.gridSlot(tonumber(slot) or 1)
		local ok, res = pcall(VehicleService.spawnAt, p, vehicleId, cf, "Race")
		return { ok, tostring(res) }
	end,
	-- Grand Prix tyre and pit tests: start a race soon, then wear the tyres down to get BOX BOX
	race = function(_p: Player, eventKey: any, seconds: any)
		local RaceService = require(script.Parent.RaceService)
		local key = if type(eventKey) == "string" and eventKey ~= "" then eventKey else nil
		return { RaceService.devRace(key, tonumber(seconds)) }
	end,
	wear = function(p: Player, pct: any)
		local RaceService = require(script.Parent.RaceService)
		return { RaceService.devWear(p, tonumber(pct) or 0) }
	end,
	state = function(p: Player)
		local s = PlayerData.get(p)
		if not s then
			return "no session"
		end
		return {
			cash = s.data.cash,
			best = s.derived.bestVehicle,
			tier = s.derived.trackTier,
			income = PlayerData.incomeRate(p),
			passive = PlayerData.passiveRate(p),
			race = s.data.race,
			settings = s.data.settings,
		}
	end,
}

function DevHook.init()
	if not RunService:IsStudio() then
		return
	end
	local old = ServerStorage:FindFirstChild("DevHook")
	if old then
		old:Destroy()
	end
	local fn = Instance.new("BindableFunction")
	fn.Name = "DevHook"
	fn.OnInvoke = function(cmd: any, ...: any)
		local p = first()
		local handler = commands[cmd]
		if not p or not handler then
			return "no player or unknown command"
		end
		return handler(p, ...)
	end
	fn.Parent = ServerStorage
end

return DevHook
