--!strict
-- Emberfrost Island on the server: builds everything round the central complex after the hub is up
-- (island spec §7.4). Main calls start() once, right after WorldHub.sea.
--
--   IslandBuild.start()      spawns ONE task and returns at once
--   IslandBuild.ready()      true once the island can be driven (workspace attribute IslandReady)
--   IslandBuild.whenReady()  yields until then (for ever when the build failed: see IslandError)
--   IslandBuild.progress()   0..1 (workspace attribute IslandProgress, in the closed-roam toasts)
--
-- The task:
--   1. workspace.Island (a Model; a leftover one from Edit is replaced) with Silhouettes
--      (ModelStreamingMode Persistent). Roads.build, Bridges.build and Landmarks.build each create
--      their own model under workspace.Island and return it; a builder that is missing or fails
--      gets an empty placeholder of that name, so the four children always exist.
--   2. The three builders run interleaved, each in its own thread with its share of
--      Island.Budget.sliceMs (SHARE: about in proportion to the work each has, so they finish
--      together), so together they never take more than sliceMs (8 ms) of a Heartbeat. Each one
--      builds nearest the hub first.
--   2b. The far view mesh (Island/FarView.compute, sliced): ReplicatedStorage.IslandFar, which the
--      clients turn into the distant island, sea and hub where the real terrain has streamed out.
--   3. If workspace.Terrain's bake stamp does not match (Terrain.isBaked), Terrain.generate(sliceMs)
--      runs the runtime fallback: clear, the ±2048 square, then the rest. It never stamps; only the
--      Edit-mode bake (tools/dev/bake_island.luau) does.
--   4. IslandReady = true when the roads (gate plazas included) and the terrain are there. A
--      Bridges or Landmarks failure only warns (IslandError names it beside IslandReady). Otherwise
--      IslandError says what is missing and IslandReady stays false: free roam stays
--      closed (VehicleService keeps cars on their plots and refuses island spawns until then).
-- Every step runs protected: an error warns with a traceback and the hub keeps running. The
-- summary line and the attributes on each model (Parts, Lights, SurfaceGuis, BuildSeconds) are
-- the numbers to check against Island.Budget.
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Island = require(Shared.Config.Island)

local IslandBuild = {}

local SLICE_MS = Island.Budget.sliceMs
local BUILDERS = { "Roads", "Bridges", "Landmarks" }
-- each builder's share of the 8 ms slice, about in proportion to its CPU (measured offline: roads
-- 2.2 s, landmarks 1.6 s, bridges 0.2 s), so all three finish at about the same time instead of
-- the roads running on alone at a third of the slice
local SHARE: { [string]: number } = { Roads = 0.55, Bridges = 0.07, Landmarks = 0.38 }
local PARTS_SHARE = 0.05 -- progress share of the part build when the terrain is generated as well
local COUNT_BATCH = 4000 -- instances counted per slice in the summary pass

local started = false
local isReady = false
local progressNow = 0
local progressShown = -1

local function setProgress(p: number)
	progressNow = math.clamp(p, 0, 1)
	-- 0.5 % steps: at most 200 attribute changes over a whole terrain fallback
	local shown = math.floor(progressNow * 200) / 200
	if shown ~= progressShown then
		progressShown = shown
		workspace:SetAttribute("IslandProgress", shown)
	end
end

-- Yields once `ms` of work has run since the last yield (for loops that call it often).
local function slicer(ms: number): () -> ()
	local t0 = os.clock()
	return function()
		if (os.clock() - t0) * 1000 >= ms then
			task.wait()
			t0 = os.clock()
		end
	end
end

local function load(name: string): any
	local module = script.Parent:FindFirstChild(name)
	if not module or not module:IsA("ModuleScript") then
		warn(("[IslandBuild] module Island.%s is missing"):format(name))
		return nil
	end
	local ok, api = xpcall(function()
		return require(module :: ModuleScript)
	end, debug.traceback)
	if not ok then
		warn(("[IslandBuild] Island.%s failed to load:\n%s"):format(name, tostring(api)))
		return nil
	end
	return api
end

local function container(parent: Instance, name: string, mode: Enum.ModelStreamingMode?): Model
	local m = Instance.new("Model")
	m.Name = name
	if mode then
		m.ModelStreamingMode = mode
	end
	m.Parent = parent
	return m
end

type Counts = { parts: number, lights: number, guis: number }

-- Parts, Lights and SurfaceGuis under a model, counted in slices (child by child, so no single
-- GetDescendants call lists a whole builder's 57,000 instances in one frame).
local function count(root: Instance): Counts
	local c: Counts = { parts = 0, lights = 0, guis = 0 }
	local n = 0
	local function tally(d: Instance)
		if d:IsA("BasePart") then
			c.parts += 1
		elseif d:IsA("Light") then
			c.lights += 1
		elseif d:IsA("SurfaceGui") then
			c.guis += 1
		end
		n += 1
		if n % COUNT_BATCH == 0 then
			task.wait()
		end
	end
	for _, child in root:GetChildren() do
		tally(child)
		for _, d in child:GetDescendants() do
			tally(d)
		end
	end
	return c
end

local function thousands(n: number): string
	local s = tostring(math.floor(n))
	local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end

local function run()
	local t0 = os.clock()
	local problems: { string } = {}

	-- 1. containers
	local old = workspace:FindFirstChild("Island")
	if old then
		old:Destroy()
		task.wait()
	end
	local root = Instance.new("Model")
	root.Name = "Island"
	root:SetAttribute("Version", Island.VERSION)
	root.Parent = workspace
	local silhouettes = container(root, "Silhouettes", Enum.ModelStreamingMode.Persistent)

	-- the shared height function's coast grids, spread over frames (the builders and the guard use them)
	local okInit, errInit = xpcall(function()
		local IslandShape = require(Shared.Island.IslandShape) :: any
		IslandShape.init(slicer(SLICE_MS))
	end, debug.traceback)
	if not okInit then
		warn("[IslandBuild] IslandShape.init failed:\n" .. tostring(errInit))
	end
	-- Every builder require below compiles a --!native module (measured in Studio on a server: Roads
	-- about 75 ms, Landmarks 6, Bridges 5; Terrain is already loaded by WorldHub.sea, and isBaked
	-- costs about 6 ms): one frame each, never two in one Heartbeat. The rest of a build-start frame
	-- is not the island's: the 190 ms frame right after IslandBuild.start is Main booting the other
	-- services (the island's share of it is about 10 ms, up to IslandShape.init's first slice).
	task.wait()

	local Terrain = load("Terrain")
	local needTerrain = true
	if Terrain then
		local okBaked, baked = xpcall(Terrain.isBaked, debug.traceback)
		if not okBaked then
			warn("[IslandBuild] Terrain.isBaked failed:\n" .. tostring(baked))
		end
		needTerrain = not (okBaked and baked == true)
	end
	local partsShare = if needTerrain then PARTS_SHARE else 1
	task.wait()

	-- 2. roads, bridges and landmarks, interleaved
	local mods: { [string]: any } = {}
	for _, name in BUILDERS do
		mods[name] = load(name)
		task.wait()
	end
	local okBuild: { [string]: boolean } = {}
	local seconds: { [string]: number } = {}
	local pending = 0
	local done = 0
	for _, name in BUILDERS do
		local api = mods[name]
		local fn = api and api.build
		if type(fn) ~= "function" then
			okBuild[name] = false
			if api then
				warn(("[IslandBuild] Island.%s has no build function"):format(name))
			end
			continue
		end
		pending += 1
		task.spawn(function()
			local tb = os.clock()
			local slice = SLICE_MS * (SHARE[name] or 1 / #BUILDERS)
			local ok, res = xpcall(function(): any
				if name == "Roads" then
					return fn(root, slice)
				end
				return fn(root, silhouettes, slice)
			end, debug.traceback)
			seconds[name] = os.clock() - tb
			if ok then
				if typeof(res) == "Instance" then
					local model = res :: Instance
					model.Name = name
					if model.Parent ~= root then
						model.Parent = root
					end
				end
			else
				warn(("[IslandBuild] %s.build failed:\n%s"):format(name, tostring(res)))
			end
			okBuild[name] = ok
			pending -= 1
			done += 1
			setProgress(partsShare * done / #BUILDERS)
		end)
	end
	while pending > 0 do
		task.wait()
	end
	for _, name in BUILDERS do
		if not root:FindFirstChild(name) then
			container(root, name, nil) -- placeholder: the four children always exist
		end
		if not okBuild[name] then
			table.insert(problems, name)
		end
	end
	setProgress(partsShare)
	local partsSeconds = os.clock() - t0

	-- 2b. the far view mesh for the clients (Island/FarView, Controllers/IslandFar), published as
	-- the StringValue ReplicatedStorage.IslandFar (about 28 k characters)
	local tf = os.clock()
	local okFar, farErr = xpcall(function()
		local FarView = require(Shared.Island.FarView) :: any
		local data = FarView.compute(slicer(SLICE_MS))
		local old = ReplicatedStorage:FindFirstChild("IslandFar")
		if old then
			old:Destroy()
		end
		local value = Instance.new("StringValue")
		value.Name = "IslandFar"
		value.Value = FarView.encode(data)
		value.Parent = ReplicatedStorage
	end, debug.traceback)
	local farSeconds = os.clock() - tf
	if not okFar then
		warn("[IslandBuild] far view failed (the island still works, without the distant view):\n" .. tostring(farErr))
	end

	-- 3. terrain fallback when the bake stamp differs
	local terrainOk = not needTerrain
	local terrainSeconds = 0
	if needTerrain then
		if Terrain and type(Terrain.generate) == "function" then
			local tt = os.clock()
			warn(
				"[IslandBuild] the island terrain is not baked into this place: generating it now "
					.. "(3 to 8 minutes of server time; free roam opens after). Bake it in Edit with "
					.. "tools/dev/bake_island.luau and save the place so servers start with it."
			)
			local ok, err = xpcall(Terrain.generate, debug.traceback, SLICE_MS, function(n: number, total: number)
				if total > 0 then
					setProgress(partsShare + (1 - partsShare) * math.clamp(n / total, 0, 1))
				end
			end)
			terrainSeconds = os.clock() - tt
			terrainOk = ok
			if not ok then
				warn("[IslandBuild] Terrain.generate failed:\n" .. tostring(err))
			end
		end
		if not terrainOk then
			table.insert(problems, "Terrain")
		end
	end

	-- 4. ready (the roads carry the gate plazas every Roam car starts on)
	local roadsOk = okBuild.Roads == true
	local readyNow = roadsOk and terrainOk
	local summary: { string } = {}
	for _, name in BUILDERS do
		local model = root:FindFirstChild(name)
		if model then
			local c = count(model)
			model:SetAttribute("Parts", c.parts)
			model:SetAttribute("Lights", c.lights)
			model:SetAttribute("SurfaceGuis", c.guis)
			model:SetAttribute("BuildSeconds", math.floor((seconds[name] or 0) * 100 + 0.5) / 100)
			table.insert(summary, ("%s %s parts %d lights %d signs (%.1f s)"):format(name, thousands(c.parts), c.lights, c.guis, seconds[name] or 0))
		end
	end
	local sc = count(silhouettes)
	silhouettes:SetAttribute("Parts", sc.parts)
	table.insert(summary, ("Silhouettes %s parts"):format(thousands(sc.parts)))
	root:SetAttribute("PartsSeconds", math.floor(partsSeconds * 100 + 0.5) / 100)
	root:SetAttribute("TerrainSeconds", math.floor(terrainSeconds * 100 + 0.5) / 100)
	root:SetAttribute("FarSeconds", math.floor(farSeconds * 100 + 0.5) / 100)
	print(
		("[IslandBuild] parts in %.1f s, far view in %.1f s, terrain %s, %s"):format(
			partsSeconds,
			farSeconds,
			if needTerrain then ("generated in %.1f s"):format(terrainSeconds) else "baked",
			table.concat(summary, ", ")
		)
	)

	if readyNow then
		isReady = true
		setProgress(1)
		-- IslandReady first: a client that sees IslandError while IslandReady is still false shows
		-- free roam as closed (UI/Roam)
		workspace:SetAttribute("IslandReady", true)
		workspace:SetAttribute("IslandError", if #problems > 0 then "Missing: " .. table.concat(problems, ", ") else nil)
		print(("[IslandBuild] island ready %.1f s after the build started"):format(os.clock() - t0))
	else
		workspace:SetAttribute("IslandError", "Missing: " .. table.concat(problems, ", "))
		warn(("[IslandBuild] the island is not drivable (%s); free roam stays closed"):format(table.concat(problems, ", ")))
	end
end

function IslandBuild.start()
	if started or not RunService:IsServer() then
		return
	end
	started = true
	workspace:SetAttribute("IslandReady", false)
	workspace:SetAttribute("IslandError", nil)
	setProgress(0)
	task.spawn(function()
		local ok, err = xpcall(run, debug.traceback)
		if not ok then
			workspace:SetAttribute("IslandError", "Build error")
			warn("[IslandBuild] build failed:\n" .. tostring(err))
		end
	end)
end

function IslandBuild.ready(): boolean
	return isReady
end

function IslandBuild.whenReady()
	while not isReady do
		workspace:GetAttributeChangedSignal("IslandReady"):Wait()
	end
end

function IslandBuild.progress(): number
	return progressNow
end

return IslandBuild
