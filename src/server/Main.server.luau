--!strict
-- Server entry. Boots every service in dependency order (docs/specs/grand-prix.md §11).
-- Each step runs protected: a service that fails to load or init warns loudly with a traceback
-- and the rest of the server still starts. PlayerData starts last so every Loaded listener is
-- connected before the first profile loads.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Server = script.Parent
local Services = Server:WaitForChild("Services")
local Build = Server:WaitForChild("Build")
local Shared = ReplicatedStorage:WaitForChild("Shared")

local bootStart = os.clock()
local failed: { string } = {}

-- require(folder[name])[method](...) inside xpcall. Returns the method's first result (or nil).
local function call(folder: Instance, name: string, method: string, ...: any): any
	local args = table.pack(...)
	local result: any = nil
	local ok, err = xpcall(function()
		local module = folder:FindFirstChild(name)
		if not module or not module:IsA("ModuleScript") then
			error(("module %s.%s not found"):format(folder.Name, name), 0)
		end
		local api = require(module :: ModuleScript) :: any
		local fn = api[method]
		if type(fn) ~= "function" then
			error(("%s has no function %s"):format(name, method), 0)
		end
		result = fn(table.unpack(args, 1, args.n))
	end, debug.traceback)
	if not ok then
		local label = name .. "." .. method
		table.insert(failed, label)
		warn(("[Main] %s FAILED, continuing without it:\n%s"):format(label, tostring(err)))
	end
	return result
end

local function content(): Folder
	local existing = workspace:FindFirstChild("Content")
	if existing and existing:IsA("Folder") then
		return existing
	end
	if existing then
		warn(("[Main] workspace.Content is a %s, expected a Folder; using it anyway"):format(existing.ClassName))
		return existing :: any
	end
	local folder = Instance.new("Folder")
	folder.Name = "Content"
	folder.Parent = workspace
	return folder
end

-- 0. workspace.Vehicles first: the world build takes seconds and the client controllers wait for
-- this folder from their first frame. VehicleService.init reuses it.
if not workspace:FindFirstChild("Vehicles") then
	local vehicles = Instance.new("Folder")
	vehicles.Name = "Vehicles"
	vehicles.Parent = workspace
end

-- 1. Remotes and collision groups
call(Shared:WaitForChild("Net"), "Net", "init")
call(Services, "Physics", "init")

-- 2. The world: hub, promenades and the Grand Prix circuit (WorldHub.build also builds the circuit)
call(Build, "WorldHub", "build")
call(Build, "WorldHub", "lighting")
call(Services, "DayNight", "init") -- after lighting(): snapshots the daytime values
call(Build, "WorldHub", "sea") -- the island sea (Island/Terrain.ensureSea; nothing to do when baked)

-- 2b. Emberfrost Island round the hub (island spec §7.4). One non-blocking task: roads,
-- bridges and landmarks in 8 ms slices, then the terrain fallback when the bake stamp differs,
-- then workspace IslandReady. Builder errors are caught and warned inside; the hub runs regardless.
local IslandFolder = Server:FindFirstChild("Island")
if IslandFolder then
	call(IslandFolder, "IslandBuild", "start")
else
	table.insert(failed, "IslandBuild.start")
	warn("[Main] ServerScriptService.Server.Island is missing: the island is not built and free roam stays closed")
end

-- 3. Plots, then the services that hang off them
call(Services, "Plots", "init", content())
call(Services, "PlotBuild", "init")
call(Services, "Purchases", "init")
call(Services, "BuyPads", "init") -- walk-over buy pads where each upgrade belongs, plus the Robux pads
call(Services, "Laps", "init")
call(Services, "RewardService", "init")
call(Services, "ChallengeService", "init") -- daily challenges on the REWARDS panel's DAILY tab
call(Build, "Festive", "build") -- Christmas decorations (Config/Season.Christmas; nothing when off; island pads after IslandReady)

-- 4. Driving, racing and the platform
-- vehicle bodies: procedural templates in ReplicatedStorage.Assets.Vehicles (BodyKit)
call(Shared:WaitForChild("Vehicle"), "BodyKit", "publish", ReplicatedStorage)
call(Services, "VehicleService", "init")
call(Services, "AIDrivers", "init")
call(Services, "Leaderboards", "init")
call(Services, "RaceService", "init")
call(Services, "Lobby", "init") -- the hub (spawn, race lobby, finish) and its teleports (GoToPlot); GoToRace lives in RaceService
call(Services, "Monetization", "init")
call(Services, "Trails", "init") -- Neon Trails pass visuals
call(Services, "Breakables", "init") -- breakable street furniture: hit checks and respawns
call(Services, "Garage", "init") -- parked vehicles on each plot: the Drive prompt and click (the drive chooser)
call(Services, "DevHook", "init") -- Studio only: ServerStorage.DevHook test commands
call(Services, "AdminService", "init") -- the owner's admin commands (Config/Admins), live servers too
call(Services, "IslandActivities", "init") -- island time trials and Golden Wrenches (after VehicleService)
call(Services, "Feedback", "init") -- the FEEDBACK panel's bug reports and suggestions (DataStore Feedback1)
call(Services, "Analytics", "init") -- AnalyticsService: onboarding funnel, Cash sources and sinks, custom events
call(Services, "Social", "init") -- the friend bonus and the Premium perk (PlayerData.setBonus)

-- 5. Player data last: every Loaded listener above is connected before the first profile loads
call(Services, "PlayerData", "init")

if #failed > 0 then
	warn(("[Main] server started with %d failure(s): %s"):format(#failed, table.concat(failed, ", ")))
else
	print(("[Main] server ready in %.2fs"):format(os.clock() - bootStart))
end
