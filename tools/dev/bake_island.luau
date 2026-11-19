-- Bake Emberfrost Island's terrain into the open place (Studio, Edit data model, through the sync
-- loader in README / CLAUDE.md; serve the repo on 34999 and run tools/bundle.py first):
--
--   local H = game:GetService("HttpService"); H.HttpEnabled = true
--   loadstring(H:GetAsync("http://127.0.0.1:34999/tools/sync.luau"))()   -- defines _G.sync
--   loadstring(H:GetAsync("http://127.0.0.1:34999/tools/dev/bake_island.luau"))()
--   return _G.islandBake.start()      -- returns at once; the bake runs in a task
--   return _G.islandBake.status()     -- poll: "running 1234 / 10200 chunks, 63 s" ... "done ..."
--   return _G.islandBake.verify()     -- after "done": ReadVoxelChannels checks (see below)
--
-- start(sliceMs?) syncs fresh modules (tools/dev/fresh.luau), then Island/Terrain.generate: clear,
-- every land chunk and the open sea (50 ms slices by default so Studio stays responsive, 0 for none); the
-- Workspace streaming properties (island spec section 6.6); the terrain colours; the stamp
-- (IslandVersion, IslandRoadsVersion, IslandChecksum). Then save the place (MCP save_place).
-- Edit gets no native code: about 4 to 5 minutes on the owner's Mac.
--
-- verify() reads the written voxels back and checks: a 2048 x 2048 block (default round the West
-- Gate) against IslandShape.sample (surface within 0.5, rule yb + 4 o + 2); the hub footprint
-- holds no solid or water; the bed is -14 with water to -3 at the first column outside every quay
-- face; the water surface (rule yb + 4 (solid + liquid), no rise) is on WATER_Y there and at 8 sea,
-- channel, bay, lagoon and gorge points; no terrain within 0.3 of any road top under the paved slabs
-- (every 32 studs of every road); isBaked() is true. Delete workspace.Island (if a preview built
-- one) before saving.
local HttpService = game:GetService("HttpService")
local SSS = game:GetService("ServerScriptService")
local RS = game:GetService("ReplicatedStorage")

-- selene: allow(global_usage)
local G = _G

local state = { phase = "idle", done = 0, total = 0, t0 = 0, seconds = 0, message = "" }

local function modules()
	local Island = require(RS.Shared.Config.Island) :: any
	local IslandShape = require(RS.Shared.Island.IslandShape) :: any
	local RoadPath = require(RS.Shared.Island.RoadPath) :: any
	local Terrain = require(SSS.Server.Island.Terrain) :: any
	return Island, IslandShape, RoadPath, Terrain
end

local function setStreaming(Island: any): string
	local ws = workspace :: any
	local out = {}
	local function set(prop: string, value: any)
		local ok, err = pcall(function()
			ws[prop] = value
		end)
		table.insert(out, if ok then prop else ("%s FAILED (%s)"):format(prop, tostring(err)))
	end
	set("StreamingEnabled", true)
	set("StreamingMinRadius", Island.Streaming.minRadius)
	set("StreamingTargetRadius", Island.Streaming.targetRadius)
	set("StreamOutBehavior", Enum.StreamOutBehavior.Opportunistic)
	set("StreamingIntegrityMode", Enum.StreamingIntegrityMode.PauseOutsideLoadedArea) -- not MinimumRadiusPause: a fast car hit the edge and froze (rubber banding)
	return table.concat(out, ", ")
end

local function start(sliceMs: number?): string
	if state.phase == "running" then
		return "already running"
	end
	loadstring(HttpService:GetAsync("http://127.0.0.1:34999/tools/dev/fresh.luau"))()
	local Island, IslandShape, _, Terrain = modules()
	state.phase, state.done, state.total, state.t0, state.message = "running", 0, 0, os.clock(), ""
	task.spawn(function()
		local ok, err = xpcall(function()
			IslandShape.init()
			Terrain.generate(sliceMs or 50, function(done: number, total: number) -- clears first
				state.done, state.total = done, total
			end)
			local streaming = setStreaming(Island)
			Terrain.applyColors()
			Terrain.stamp()
			state.message = ("streaming: %s; stamp IslandVersion %d, baked %s"):format(streaming, Island.VERSION, tostring(Terrain.isBaked()))
		end, debug.traceback)
		state.seconds = os.clock() - state.t0
		if ok then
			state.phase = "done"
		else
			state.phase = "failed"
			state.message = tostring(err)
		end
	end)
	return "bake started"
end

local function status(): string
	local t = if state.phase == "running" then os.clock() - state.t0 else state.seconds
	return ("%s %d / %d, %.0f s %s"):format(state.phase, state.done, state.total, t, state.message)
end

-- the surface of one column from the voxels: the topmost voxel holding solid over a full one
local function surfaceOf(occ: any, i: number, k: number, ny: number, y0: number): number?
	for j = ny, 1, -1 do
		local o = occ[i][j][k]
		if o > 0 then
			return y0 + 4 * (j - 1) + 4 * o + 2
		end
	end
	return nil
end

-- the water surface of one column: the topmost voxel holding water, at yb + 4 (solid + liquid)
-- (water has no 2-stud rise); nil when the column holds no water
local function waterOf(solid: any, liquid: any, i: number, k: number, ny: number, y0: number): number?
	for j = ny, 1, -1 do
		local l = liquid[i][j][k]
		if l > 0 then
			return y0 + 4 * (j - 1) + 4 * math.min(1, l + solid[i][j][k])
		end
	end
	return nil
end

local function verify(x0: number?, z0: number?): string
	local Island, IslandShape, RoadPath, Terrain = modules()
	local T = workspace.Terrain
	local lines = {}
	-- 1. a 2048 x 2048 block against IslandShape.sample
	local bx, bz = x0 or -2304, z0 or -1024
	local n, worst, bad = 0, 0, 0
	for cx = bx, bx + 2048 - 128, 128 do
		for cz = bz, bz + 2048 - 128, 128 do
			local hs = table.create(32 * 32)
			local lo, hi = math.huge, -math.huge
			for i = 1, 32 do
				for k = 1, 32 do
					local h = IslandShape.sample(cx + 4 * i - 2, cz + 4 * k - 2)
					hs[(i - 1) * 32 + k] = h
					if h > -1e8 then
						lo, hi = math.min(lo, h), math.max(hi, h)
					end
				end
			end
			if hi >= lo then
				local y0 = math.floor((lo - 12) / 4) * 4
				local y1 = math.ceil((hi + 12) / 4) * 4
				local ch = T:ReadVoxelChannels(Region3.new(Vector3.new(cx, y0, cz), Vector3.new(cx + 128, y1, cz + 128)), 4, { "SolidOccupancy" })
				local ny = (y1 - y0) / 4
				for i = 1, 32 do
					for k = 1, 32 do
						local h = hs[(i - 1) * 32 + k]
						if h > -1e8 then
							local s = surfaceOf(ch.SolidOccupancy, i, k, ny, y0)
							n += 1
							local e = if s then math.abs(s - h) else math.huge
							worst = math.max(worst, e)
							if e > 0.5 then
								bad += 1
							end
						end
					end
				end
			end
			task.wait()
		end
	end
	table.insert(lines, ("block (%d, %d) +2048: %d columns, worst %.3f, %d over 0.5"):format(bx, bz, n, worst, bad))
	-- 2. the hub footprint holds nothing
	local HX, HZ = Island.Hub.airX, Island.Hub.airZ
	local solid, wet = 0, 0
	for x = -HX, HX - 1, 256 do
		for z = -HZ, HZ - 1, 256 do
			local x1, z1 = math.min(x + 256, HX), math.min(z + 256, HZ)
			local ch = T:ReadVoxelChannels(Region3.new(Vector3.new(x, -64, z), Vector3.new(x1, 64, z1)), 4, { "SolidOccupancy", "LiquidOccupancy" })
			for _, plane in ch.SolidOccupancy do
				for _, row in plane do
					for _, o in row do
						if o > 0 then
							solid += 1
						end
					end
				end
			end
			for _, plane in ch.LiquidOccupancy do
				for _, row in plane do
					for _, o in row do
						if o > 0 then
							wet += 1
						end
					end
				end
			end
			task.wait()
		end
	end
	table.insert(lines, ("hub footprint: %d solid voxels, %d water voxels (want 0, 0)"):format(solid, wet))
	-- 3. the harbour bed at the first column outside each quay face, and the water surface there
	local worstBed, dry, worstWater = 0, 0, 0
	local function quay(x: number, z: number)
		local ch = T:ReadVoxelChannels(Region3.new(Vector3.new(x - 2, -32, z - 2), Vector3.new(x + 2, 4, z + 2)), 4, { "SolidOccupancy", "LiquidOccupancy" })
		local s = surfaceOf(ch.SolidOccupancy, 1, 1, 9, -32)
		worstBed = math.max(worstBed, if s then math.abs(s - Island.Hub.bedTop) else math.huge)
		local w = waterOf(ch.SolidOccupancy, ch.LiquidOccupancy, 1, 1, 9, -32)
		if w == nil then
			dry += 1
		else
			worstWater = math.max(worstWater, math.abs(w - Island.WATER_Y))
		end
	end
	for z = -930, 930, 40 do
		quay(1042, z)
		quay(-1042, z)
	end
	for x = -1038, 1038, 40 do
		quay(x, 934)
		quay(x, -934)
	end
	table.insert(lines, ("quay columns: bed off -14 by at most %.3f, %d without water, water off WATER_Y by at most %.3f"):format(worstBed, dry, worstWater))
	-- 3b. the water surface (voxel rule for water: yb + 4 (solid + liquid), no rise) on WATER_Y in
	-- the open sea, a gate channel, Paddock Bay, Glasswater Lagoon and Kestrel Gorge
	local worstSea, missing = 0, 0
	for _, at in { { 6000, 0 }, { -7000, 7000 }, { 300, 7600 }, { 1180, 0 }, { -1180, 400 }, { 1600, 1200 }, { 3400, -4300 }, { 5300, 2050 } } do
		local x, z = math.floor(at[1] / 4) * 4 + 2, math.floor(at[2] / 4) * 4 + 2
		local ch = T:ReadVoxelChannels(Region3.new(Vector3.new(x - 2, -32, z - 2), Vector3.new(x + 2, 4, z + 2)), 4, { "SolidOccupancy", "LiquidOccupancy" })
		local w = waterOf(ch.SolidOccupancy, ch.LiquidOccupancy, 1, 1, 9, -32)
		if w == nil then
			missing += 1
		else
			worstSea = math.max(worstSea, math.abs(w - Island.WATER_Y))
		end
	end
	table.insert(lines, ("water surface at 8 sea, channel, bay, lagoon and gorge points: off WATER_Y by at most %.3f, %d dry"):format(worstSea, missing))
	-- 4. no terrain within 0.3 of a road top under the paved slabs
	local pokes, cols = 0, 0
	for _, path in RoadPath.all() do
		if path.kind ~= "trail" then
			local s = 16
			while s < path.length - 16 do
				local st = RoadPath.structureAt(path, s)
				if st == nil or not st.lift then
					local x, _, z = RoadPath.eval(path, s)
					local cx, cz = math.floor(x / 4) * 4 + 2, math.floor(z / 4) * 4 + 2
					local p, _, dist, y = RoadPath.nearest(cx, cz, 40)
					if p == path and dist < path.width / 2 then
						local ch = T:ReadVoxelChannels(Region3.new(Vector3.new(cx - 2, math.floor((y - 12) / 4) * 4, cz - 2), Vector3.new(cx + 2, math.floor((y - 12) / 4) * 4 + 24, cz + 2)), 4, { "SolidOccupancy" })
						local sfc = surfaceOf(ch.SolidOccupancy, 1, 1, 6, math.floor((y - 12) / 4) * 4)
						cols += 1
						if sfc and sfc > y - 0.3 then
							pokes += 1
						end
					end
				end
				s += 32
			end
			task.wait()
		end
	end
	table.insert(lines, ("road slabs: %d columns, %d with terrain within 0.3 of the top"):format(cols, pokes))
	table.insert(lines, ("isBaked %s"):format(tostring(Terrain.isBaked())))
	return table.concat(lines, "\n")
end

G.islandBake = { start = start, status = status, verify = verify }
return "islandBake ready: _G.islandBake.start(), .status(), .verify()"
