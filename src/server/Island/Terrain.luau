--!strict
--!native
-- Emberfrost Island terrain (server): writes IslandShape.sample into workspace.Terrain.
--
--   Terrain.CHUNK                     128 (studs per chunk side, 32 x 32 columns)
--   Terrain.checksum()                64 IslandShape.sample heights beside the roads (the bake stamp)
--   Terrain.isBaked()                 IslandVersion, IslandRoadsVersion and IslandChecksum all match
--   Terrain.clear()                   workspace.Terrain:Clear()
--   Terrain.ensureSea()               no stamp of this version: clear, then lay a flat interim sea in a
--                                     task; true if so
--   Terrain.chunks(step?)             land chunk origins: inside +-2048 first, then hub-outward
--   Terrain.writeChunk(origin, ms?)   one chunk (yields between rows when ms is given)
--   Terrain.generate(ms, progress?)   the whole island, centre-outward; clears first (see below)
--   Terrain.stamp()                   the bake stamp (tools/dev/bake_island.luau only)
--   Terrain.applyColors()             the island's terrain material colours (WorldHub.lighting, the bake)
--
-- Layout. "Land chunks" are the 128-stud chunks with any column within LAND_REACH of the coast
-- (or under an islet): there the sea bed still slopes, so every column is written as voxels. Past
-- that the bed is flat at OPEN_BED, and the open sea goes in as 512-stud FillBlock tiles. Chunks
-- wholly inside the hub's Air footprint are never written, and nothing solid or wet is ever
-- written inside it (|x| < Hub.airX, |z| < Hub.airZ, both on voxel faces).
--
-- Per chunk: RoadPath.piecesIn per row (each column keeps the pieces whose box is within reach);
-- IslandShape.sample on a 34 x 34 grid (the 32 x 32 columns plus a one-column border, so the slope
-- is the central difference of the four neighbours at +-4) one row at a time; one FillBlock of solid from BEDROCK_Y up to the band; the band
-- [min - 8, max + 4] (up to 0 where there is water) through WriteVoxelChannels in y-slabs of at
-- most 65,536 voxels, built one x-strip at a time. Strips whose voxels are all full, all air or all
-- water share read-only rows. Shoreline voxels hold sand and water together.
--
-- Voxel rule (docs/research/island/terrain-tech.md, measured in Studio): over a full voxel the
-- rendered surface of solid terrain sits at yb + 4 o + 2, so a column of height h writes
-- o = clamp((h - 2 - yb) / 4, 0, 1) and its surface lands on h; a solid FillBlock's top sits 2 under
-- the surface it makes (sand tops at the bed - 2). Water has no such rise (measured in Studio
-- 2026-11-17 by raycast: FillBlock water topped at 0 reads 0.00; liquid 0.25 / 0.5 / 0.75 over a
-- full voxel reads yb + 1 / 2 / 3, less 0.02): its surface is at yb + 4 (solid + liquid) of the
-- topmost wet voxel. So water lands on WATER_Y when a voxel's solid plus liquid fill is
-- clamp((WATER_Y - yb) / 4, 0, 1), and water FillBlocks top out at WATER_Y itself.
--
-- Boot (not baked): WorldHub.sea -> ensureSea clears and starts the interim sea (water everywhere
-- outside the hub at once, harbour bed -14, open bed -46), so the hub never stands dry; then
-- IslandBuild runs generate(8), which waits for that sea, writes the land chunks over it (each
-- chunk rewrites its columns from BEDROCK_Y to the band top) and skips the open-sea tiles the
-- interim sea already laid. Called without ensureSea (the bake), generate clears first and lays
-- the open sea last. Only the bake stamps.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Island = require(Shared.Config.Island)
local IslandRoads = require(Shared.Config.IslandRoads)
local IslandShape = require(Shared.Island.IslandShape)
local RoadPath = require(Shared.Island.RoadPath)

local Terrain = {}

local CHUNK = 128
local N = 32 -- columns per chunk side
local G = N + 2 -- sampled grid side (one border column each way, for the slope)
local VOX = Island.VOXEL
local W = Island.WATER_Y
local BEDROCK = Island.BEDROCK_Y
local SEA_HALF = Island.SEA_HALF
local SEA_TILE = 512
local SLAB = 64 -- voxels per y-slab: 32 x 64 x 32 = 65,536 per write
local BASE_MAX = 384 -- studs per base FillBlock: 32 x 96 x 32 voxels
local LIFT = 2 -- solid terrain's rendered surface sits this far over a full voxel's fill (water: 0)
local HUB_X, HUB_Z = Island.Hub.airX, Island.Hub.airZ
local BOX_X, BOX_Z = Island.Hub.waterHalfX, Island.Hub.waterHalfZ
local COAST = Island.Coast
local OPEN_BED = W - COAST.shelfDrop - COAST.deepDrop -- -46: the bed is flat this far out
local LAND_REACH = COAST.deepWidth + 100 -- coast distance (with margin) inside which the bed slopes
local NEAR = Island.Budget.nearHub -- 2048: this square is written first
local PIECE_REACH = IslandShape.CUT_REACH + 40 -- 220: IslandShape.sample's own piece search
local NONE_T = -1e8 -- IslandShape.sample returns -1e9 for hub Air columns
local WRITE_S_PER_VOXEL = 60e-9 -- engine write cost on a server (30 ns measured in Studio, x2)
local CLASSIFY_S = 100e-6 -- one cell's land test on a server (9 coast distances, about 50 us here)

Terrain.CHUNK = CHUNK
Terrain.OPEN_BED = OPEN_BED

local function terrain(): Terrain
	return workspace.Terrain
end

local AIR = Enum.Material.Air
local MAT: { [string]: Enum.Material } = {}
local function material(name: string): Enum.Material
	local m = MAT[name]
	if m == nil then
		m = (Enum.Material :: any)[name] :: Enum.Material
		MAT[name] = m
	end
	return m
end

-- ---------------------------------------------------------------------------------------------
-- Time slices: a step function yields once the work since the last yield (plus the cost of what
-- comes next) would pass the budget. No budget (nil or 0): never yields.
-- ---------------------------------------------------------------------------------------------
type Step = (cost: number?) -> ()

local function newStep(ms: number?): Step
	if ms == nil or ms <= 0 then
		return function(_cost: number?) end
	end
	local budget = ms / 1000
	local start = os.clock()
	return function(cost: number?)
		if os.clock() - start + (cost or 0) > budget then
			task.wait()
			start = os.clock()
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Rectangles {x0, z0, x1, z1} on the voxel grid, and FillBlock
-- ---------------------------------------------------------------------------------------------
type Rect = { number }

-- a minus b, as up to four rectangles
local function minus(a: Rect, b: Rect): { Rect }
	local ax0, az0, ax1, az1 = a[1], a[2], a[3], a[4]
	local bx0, bz0 = math.max(ax0, b[1]), math.max(az0, b[2])
	local bx1, bz1 = math.min(ax1, b[3]), math.min(az1, b[4])
	if bx0 >= bx1 or bz0 >= bz1 then
		return { a }
	end
	local out: { Rect } = {}
	if bx0 > ax0 then
		table.insert(out, { ax0, az0, bx0, az1 })
	end
	if bx1 < ax1 then
		table.insert(out, { bx1, az0, ax1, az1 })
	end
	if bz0 > az0 then
		table.insert(out, { bx0, az0, bx1, bz0 })
	end
	if bz1 < az1 then
		table.insert(out, { bx0, bz1, bx1, az1 })
	end
	return out
end

local AIR_RECT: Rect = { -HUB_X, -HUB_Z, HUB_X, HUB_Z }
local BOX_RECT: Rect = { -BOX_X, -BOX_Z, BOX_X, BOX_Z }

local function fill(r: Rect, y0: number, y1: number, mat: Enum.Material)
	if r[3] <= r[1] or r[4] <= r[2] or y1 <= y0 then
		return
	end
	terrain():FillBlock(
		CFrame.new((r[1] + r[3]) / 2, (y0 + y1) / 2, (r[2] + r[4]) / 2),
		Vector3.new(r[3] - r[1], y1 - y0, r[4] - r[2]),
		mat
	)
end

-- Flat sea over r: sand from bedrock to the bed, water from the bed to WATER_Y (the sand's top 2
-- under the bed it makes, the water's top on the surface itself: voxel rule).
local function seaFill(r: Rect, bed: number, step: Step)
	local area = (r[3] - r[1]) * (r[4] - r[2]) / (VOX * VOX)
	step(area * (bed - LIFT - BEDROCK) / VOX * WRITE_S_PER_VOXEL)
	fill(r, BEDROCK, bed - LIFT, Enum.Material.Sand)
	step(area * (W - bed + LIFT) / VOX * WRITE_S_PER_VOXEL)
	fill(r, bed - LIFT, W, Enum.Material.Water)
end

-- ---------------------------------------------------------------------------------------------
-- Chunks
-- ---------------------------------------------------------------------------------------------
local function cellKey(x0: number, z0: number): number
	return math.floor((x0 + SEA_HALF) / CHUNK) * 1024 + math.floor((z0 + SEA_HALF) / CHUNK)
end

local function hubChunk(x0: number, z0: number): boolean
	return x0 >= -HUB_X and x0 + CHUNK <= HUB_X and z0 >= -HUB_Z and z0 + CHUNK <= HUB_Z
end

-- a chunk is written as voxels if any column may lie within LAND_REACH of the coast (max of the
-- coast distance on a 3 x 3 lattice; the field changes by at most about 1.5 per stud) or near an islet
local function landChunk(x0: number, z0: number): boolean
	for a = 0, 2 do
		for b = 0, 2 do
			if IslandShape.landSD(x0 + a * CHUNK / 2, z0 + b * CHUNK / 2) > -LAND_REACH then
				return true
			end
		end
	end
	for _, il in Island.Islets do
		local ex = math.max(x0 - il.x, il.x - (x0 + CHUNK), 0)
		local ez = math.max(z0 - il.z, il.z - (z0 + CHUNK), 0)
		if ex * ex + ez * ez < (il.r * 2.2 + 8) ^ 2 then
			return true
		end
	end
	return false
end

-- distance from the hub's quay walls (so the harbour ring comes first, then the gate plazas)
local function hubDist(x: number, z: number): number
	local ex = math.max(math.abs(x) - HUB_X, 0)
	local ez = math.max(math.abs(z) - HUB_Z, 0)
	return math.sqrt(ex * ex + ez * ez)
end

local chunkList: { Vector2 }? = nil
local landSet: { [number]: boolean } = {}
local hubSet: { [number]: boolean } = {}

function Terrain.chunks(step: Step?): { Vector2 }
	if chunkList ~= nil then
		return chunkList
	end
	-- one number per land chunk, so a plain numeric sort orders them: inside +-NEAR first, then by
	-- distance from the hub (1/16 stud), then x, then z (the cell indices ride in the low 14 bits)
	local keys: { number } = {}
	for x0 = -SEA_HALF, SEA_HALF - CHUNK, CHUNK do
		for z0 = -SEA_HALF, SEA_HALF - CHUNK, CHUNK do
			if step ~= nil then
				step(CLASSIFY_S) -- up to 9 coast distances per cell
			end
			if hubChunk(x0, z0) then
				hubSet[cellKey(x0, z0)] = true
			elseif landChunk(x0, z0) then
				landSet[cellKey(x0, z0)] = true
				local near = x0 >= -NEAR and x0 + CHUNK <= NEAR and z0 >= -NEAR and z0 + CHUNK <= NEAR
				local d = math.floor(hubDist(x0 + CHUNK / 2, z0 + CHUNK / 2) * 16 + 0.5)
				local xi, zi = (x0 + SEA_HALF) // CHUNK, (z0 + SEA_HALF) // CHUNK
				table.insert(keys, (((if near then 0 else 2 ^ 20) + d) * 128 + xi) * 128 + zi)
			end
		end
	end
	if step ~= nil then
		step(#keys * 2e-6) -- the sort
	end
	table.sort(keys)
	local list: { Vector2 } = table.create(#keys)
	for i, key in keys do
		list[i] = Vector2.new((key // 128) % 128 * CHUNK - SEA_HALF, key % 128 * CHUNK - SEA_HALF)
	end
	chunkList = list
	return list
end

-- the open sea: every 128-stud cell of the +-SEA_HALF square that is neither a land chunk nor a
-- hub chunk, merged into runs along x inside each 512-stud tile; tiles hub-outward
local function openSeaRuns(step: Step?): { Rect }
	Terrain.chunks(step)
	type Tile = { x: number, z: number, d: number }
	local tiles: { Tile } = {}
	for x0 = -SEA_HALF, SEA_HALF - SEA_TILE, SEA_TILE do
		for z0 = -SEA_HALF, SEA_HALF - SEA_TILE, SEA_TILE do
			table.insert(tiles, { x = x0, z = z0, d = hubDist(x0 + SEA_TILE / 2, z0 + SEA_TILE / 2) })
		end
	end
	table.sort(tiles, function(a: Tile, b: Tile): boolean
		if a.d ~= b.d then
			return a.d < b.d
		elseif a.x ~= b.x then
			return a.x < b.x
		end
		return a.z < b.z
	end)
	local runs: { Rect } = {}
	local per = SEA_TILE / CHUNK
	for _, t in tiles do
		for j = 0, per - 1 do
			local z0 = t.z + j * CHUNK
			local start: number? = nil
			for i = 0, per do
				local x0 = t.x + i * CHUNK
				local free = i < per and not landSet[cellKey(x0, z0)] and not hubSet[cellKey(x0, z0)]
				if free and start == nil then
					start = x0
				elseif not free and start ~= nil then
					table.insert(runs, { start, z0, x0, z0 + CHUNK })
					start = nil
				end
			end
		end
	end
	return runs
end
Terrain.openSeaRuns = openSeaRuns

-- ---------------------------------------------------------------------------------------------
-- Voxel writes
-- ---------------------------------------------------------------------------------------------
local ONES: { number } = table.create(N, 1)
local ZEROS: { number } = table.create(N, 0)
local AIRS: { Enum.Material } = table.create(N, AIR)
table.freeze(ONES)
table.freeze(ZEROS)
table.freeze(AIRS)

local useChannels = true

local function write(region: Region3, mats: { any }, occ: { any }, liq: { any })
	local t = terrain()
	if useChannels then
		local ok, err = pcall(function()
			t:WriteVoxelChannels(region, VOX, { SolidMaterial = mats, SolidOccupancy = occ, LiquidOccupancy = liq })
		end)
		if ok then
			return
		end
		useChannels = false
		warn("[IslandTerrain] WriteVoxelChannels failed, falling back to WriteVoxels: " .. tostring(err))
	end
	-- one material per voxel: water where a voxel holds more water than solid
	local m2, o2 = table.create(#mats), table.create(#mats)
	for i, mx in mats do
		local ox, lx = occ[i], liq[i]
		local mi, oi = table.create(#mx), table.create(#mx)
		for j, mz in mx do
			local oz, lz = ox[j], lx[j]
			local mm, om = table.create(N), table.create(N)
			for k = 1, N do
				if lz[k] > oz[k] then
					mm[k], om[k] = Enum.Material.Water, lz[k] + oz[k]
				else
					mm[k], om[k] = mz[k], oz[k]
				end
			end
			mi[j], oi[j] = mm, om
		end
		m2[i], o2[i] = mi, oi
	end
	t:WriteVoxels(region, VOX, m2, o2)
end

-- One y-slab [ya, yb) of a chunk. colH / colM: the chunk's 32 x 32 column heights (NONE in the
-- hub) and materials, strip-major (index (i - 1) * N + k, i along x, k along z).
local function writeSlab(x0: number, z0: number, ya: number, yb: number, colH: { number }, colM: { Enum.Material }, step: Step)
	local ny = math.floor((yb - ya) / VOX + 0.5)
	local mats: { any } = table.create(N)
	local occ: { any } = table.create(N)
	local liq: { any } = table.create(N)
	local stripCost = 0
	for i = 1, N do
		step(stripCost)
		local t0 = os.clock()
		local base = (i - 1) * N
		local smin, smax = math.huge, -math.huge
		local anyHub, allWet, anyWet = false, true, false
		for k = 1, N do
			local h = colH[base + k]
			if h <= NONE_T then
				anyHub = true
				allWet = false
			else
				if h < smin then
					smin = h
				end
				if h > smax then
					smax = h
				end
				if h < W then
					anyWet = true
				else
					allWet = false
				end
			end
		end
		local stripMats: { Enum.Material } = table.create(N)
		for k = 1, N do
			stripMats[k] = colM[base + k]
		end
		local mx: { any } = table.create(ny)
		local ox: { any } = table.create(ny)
		local lx: { any } = table.create(ny)
		for j = 1, ny do
			local yv = ya + VOX * (j - 1)
			if not anyHub and yv <= smin - 2 - VOX then
				-- every column is full here
				mx[j], ox[j], lx[j] = stripMats, ONES, ZEROS
			elseif yv >= smax - 2 and (yv >= W or not anyWet) then
				-- above every surface and above the water: air
				mx[j], ox[j], lx[j] = AIRS, ZEROS, ZEROS
			elseif yv >= smax - 2 and allWet and yv <= W - VOX then
				-- above every surface, all under water
				mx[j], ox[j], lx[j] = AIRS, ZEROS, ONES
			else
				local mz: { Enum.Material } = table.create(N)
				local oz: { number } = table.create(N)
				local lz: { number } = table.create(N)
				-- water has no 2-stud rise (voxel rule): its surface is at yv + 4 (solid + liquid)
				local lw = math.clamp((W - yv) / VOX, 0, 1)
				for k = 1, N do
					local h = colH[base + k]
					if h <= NONE_T then
						mz[k], oz[k], lz[k] = AIR, 0, 0
					else
						local o = math.clamp((h - 2 - yv) / VOX, 0, 1)
						mz[k] = if o > 0 then stripMats[k] else AIR
						oz[k] = o
						-- solid plus liquid fill up to the water line, only where the column is under water
						lz[k] = if h < W and lw > o then lw - o else 0
					end
				end
				mx[j], ox[j], lx[j] = mz, oz, lz
			end
		end
		mats[i], occ[i], liq[i] = mx, ox, lx
		stripCost = os.clock() - t0
	end
	step(N * N * ny * WRITE_S_PER_VOXEL)
	write(Region3.new(Vector3.new(x0, ya, z0), Vector3.new(x0 + CHUNK, yb, z0 + CHUNK)), mats, occ, liq)
end

-- slope in degrees from the four neighbours at +-4 (one-sided beside the hub's Air)
local function slopeDeg(h: number, hw: number, he: number, hs: number, hn: number): number
	local gx, gz = 0, 0
	if hw > NONE_T and he > NONE_T then
		gx = (he - hw) / (2 * VOX)
	elseif he > NONE_T then
		gx = (he - h) / VOX
	elseif hw > NONE_T then
		gx = (h - hw) / VOX
	end
	if hs > NONE_T and hn > NONE_T then
		gz = (hn - hs) / (2 * VOX)
	elseif hn > NONE_T then
		gz = (hn - h) / VOX
	elseif hs > NONE_T then
		gz = (h - hs) / VOX
	end
	return math.deg(math.atan(math.sqrt(gx * gx + gz * gz)))
end

-- Road piece boxes (minx, maxx, minz, maxz per piece id, flat), rebuilt from RoadPath.all() in
-- RoadPath's own piece order (PIECE_N samples a piece, ids in path order) and checked piece by
-- piece against RoadPath.pieceNearest. nil when they do not match: then every column of a row
-- takes the row's whole list (the same heights, only slower).
local PIECE_N = 8
local REACH2 = PIECE_REACH * PIECE_REACH
local boxes: { number }? = nil
local boxesTried = false
local function pieceBoxes(step: Step?): { number }?
	if boxesTried then
		return boxes
	end
	boxesTried = true
	local out: { number } = {}
	local id = 0
	local ok = true
	for _, p in RoadPath.all() do
		if step ~= nil then
			step(p.n / PIECE_N * 20e-6)
		end
		local xs, zs, ss = p.xs, p.zs, p.ss
		local i0 = 1
		while i0 < p.n do
			local i1 = math.min(i0 + PIECE_N, p.n)
			local minx, maxx, minz, maxz = math.huge, -math.huge, math.huge, -math.huge
			for k = i0, i1 do
				minx, maxx = math.min(minx, xs[k]), math.max(maxx, xs[k])
				minz, maxz = math.min(minz, zs[k]), math.max(maxz, zs[k])
			end
			id += 1
			local b = (id - 1) * 4
			out[b + 1], out[b + 2], out[b + 3], out[b + 4] = minx, maxx, minz, maxz
			local pa, sa = RoadPath.pieceNearest(id, xs[i0], zs[i0])
			local pb, sb = RoadPath.pieceNearest(id, xs[i1], zs[i1])
			if pa ~= p or pb ~= p or math.abs(sa - ss[i0]) > 1e-3 or math.abs(sb - ss[i1]) > 1e-3 then
				ok = false
			end
			i0 = i1
		end
	end
	if ok and pcall(RoadPath.pieceNearest, id + 1, 0, 0) then
		ok = false -- RoadPath has more pieces than rebuilt
	end
	if ok then
		boxes = out
	else
		warn("[IslandTerrain] road piece boxes do not match RoadPath's pieces; using whole row lists")
	end
	return boxes
end
Terrain.pieceBoxes = pieceBoxes

-- the most a 34-column row of heights has cost lately (falls by 10 % a row; a new peak at once)
local rowEst = 0

local function writeChunkWith(x0: number, z0: number, step: Step)
	-- heights on the 34 x 34 grid, one z row at a time. Each column gets the pieces whose box lies
	-- within PIECE_REACH (a subset of IslandShape.sample's own search that holds every piece that
	-- can reach the column, in the same order), from the row's list.
	local chunkPieces = RoadPath.piecesIn(x0, z0, x0 + CHUNK, z0 + CHUNK, PIECE_REACH + VOX)
	local perRow = #chunkPieces > 8
	local bx = pieceBoxes()
	local H: { number } = table.create(G * G, 0)
	local Zn: { number } = table.create(G * G, 0)
	local Dd: { number } = table.create(G * G, 0)
	local col: { number } = {}
	local colN = 0
	for k = 0, G - 1 do
		step(rowEst * 1.25) -- with a margin: the next row can cost more than the last ones
		local t0 = os.clock()
		local z = z0 - 2 + VOX * k
		local pieces = if perRow then RoadPath.piecesIn(x0 - 2, z, x0 + CHUNK + 2, z, PIECE_REACH) else chunkPieces
		local row = k * G
		for i = 0, G - 1 do
			local x = x0 - 2 + VOX * i
			local use = pieces
			if bx ~= nil and #pieces > 0 then
				local n = 0
				for _, id in pieces do
					local b = (id - 1) * 4
					local ex = math.max(bx[b + 1] - x, x - bx[b + 2], 0)
					local ez = math.max(bx[b + 3] - z, z - bx[b + 4], 0)
					if ex * ex + ez * ez <= REACH2 then
						n += 1
						col[n] = id
					end
				end
				for j = n + 1, colN do
					col[j] = nil
				end
				colN = n
				use = col
			end
			local h, zone, d = IslandShape.sample(x, z, use)
			H[row + i + 1], Zn[row + i + 1], Dd[row + i + 1] = h, zone, d
		end
		rowEst = math.max(os.clock() - t0, rowEst * 0.9)
	end
	step(0)

	-- column materials, the band and the hub
	local colH: { number } = table.create(N * N, 0)
	local colM: { Enum.Material } = table.create(N * N, AIR)
	local hmin, hmax, wet = math.huge, -math.huge, false
	for i = 1, N do
		step(rowEst / 4) -- a strip of 32 materials costs about a quarter of a row of heights
		local x = x0 - 2 + VOX * i
		for k = 1, N do
			local g = k * G + i + 1
			local h = H[g]
			local c = (i - 1) * N + k
			colH[c] = h
			if h > NONE_T then
				local slope = slopeDeg(h, H[g - 1], H[g + 1], H[g - G], H[g + G])
				colM[c] = material(IslandShape.material(Zn[g], h, slope, x, z0 - 2 + VOX * k, Dd[g]))
				if h < hmin then
					hmin = h
				end
				if h > hmax then
					hmax = h
				end
				if h < W then
					wet = true
				end
			end
		end
	end
	if hmax < hmin then
		return -- all hub Air
	end
	local top = if wet then math.max(hmax, W) else hmax
	local yBot = math.max(BEDROCK, math.floor((hmin - 8) / VOX) * VOX)
	local yTop = math.ceil((top + 4) / VOX) * VOX

	-- the solid base under the band (never inside the hub's Air), in blocks of at most BASE_MAX
	-- studs so no single FillBlock outlasts a slice (about 4 ms on a server at the research rate)
	if yBot > BEDROCK then
		local baseMat = if hmax >= W then Enum.Material.Rock else Enum.Material.Sand
		for _, r in minus({ x0, z0, x0 + CHUNK, z0 + CHUNK }, AIR_RECT) do
			local ya = BEDROCK
			while ya < yBot do
				local yb = math.min(yBot, ya + BASE_MAX)
				step(N * N * (yb - ya) / VOX * WRITE_S_PER_VOXEL)
				fill(r, ya, yb, baseMat)
				ya = yb
			end
		end
	end
	local ya = yBot
	while ya < yTop do
		local yb = math.min(yTop, ya + SLAB * VOX)
		writeSlab(x0, z0, ya, yb, colH, colM, step)
		ya = yb
	end
end

function Terrain.writeChunk(origin: Vector2, sliceMs: number?)
	writeChunkWith(origin.X, origin.Y, newStep(sliceMs))
end

-- ---------------------------------------------------------------------------------------------
-- Sea, generation, stamp
-- ---------------------------------------------------------------------------------------------
-- the stamp's island and road versions match this build (the cheap half of isBaked)
local function stampVersions(): boolean
	local t = terrain()
	return t:GetAttribute("IslandVersion") == Island.VERSION and t:GetAttribute("IslandRoadsVersion") == IslandRoads.VERSION
end

type SeaState = "none" | "writing" | "done"
local seaState: SeaState = "none"
local seaComplete = false

function Terrain.clear()
	terrain():Clear()
end

-- The interim sea: water everywhere outside the hub's Air at once, so the hub's harbours and the
-- bay are wet while the land chunks are written over it. The harbour ring inside the water box
-- gets the harbour bed (the quay walls sink into it); the rest the open-sea bed.
local function interimSea(step: Step)
	for _, r in minus(BOX_RECT, AIR_RECT) do
		seaFill(r, Island.Hub.bedTop, step)
	end
	type Tile = { r: Rect, d: number }
	local tiles: { Tile } = {}
	for x0 = -SEA_HALF, SEA_HALF - SEA_TILE, SEA_TILE do
		for z0 = -SEA_HALF, SEA_HALF - SEA_TILE, SEA_TILE do
			table.insert(tiles, { r = { x0, z0, x0 + SEA_TILE, z0 + SEA_TILE }, d = hubDist(x0 + SEA_TILE / 2, z0 + SEA_TILE / 2) })
		end
	end
	table.sort(tiles, function(a: Tile, b: Tile): boolean
		if a.d ~= b.d then
			return a.d < b.d
		elseif a.r[1] ~= b.r[1] then
			return a.r[1] < b.r[1]
		end
		return a.r[2] < b.r[2]
	end)
	for _, t in tiles do
		for _, r in minus(t.r, BOX_RECT) do
			seaFill(r, OPEN_BED, step)
		end
	end
end

-- No bake stamp for this island and road version: clear the old terrain (an old bake, the old
-- WorldHub sea) and lay the interim sea in a task (8 ms slices, about 10 s of server CPU). Returns
-- true when it started. Only the two version attributes are read here, so the boot never waits for
-- the height function; a stamp whose checksum then fails (IslandBuild's isBaked) is regenerated by
-- generate, which clears first in that case.
function Terrain.ensureSea(): boolean
	if seaState ~= "none" or stampVersions() then
		return false
	end
	Terrain.clear()
	seaState = "writing"
	task.spawn(function()
		local ok, err = pcall(interimSea, newStep(Island.Budget.sliceMs))
		if not ok then
			warn("[IslandTerrain] interim sea failed: " .. tostring(err))
		end
		seaComplete = ok
		seaState = "done"
	end)
	return true
end

-- The whole island in chunk order. After ensureSea it builds on the interim sea (no second clear,
-- no open-sea tiles); otherwise it clears first and lays the open sea last. sliceMs 0: no yields.
function Terrain.generate(sliceMs: number, onProgress: ((done: number, total: number) -> ())?)
	local step = newStep(sliceMs)
	local onInterim = seaState ~= "none"
	if onInterim then
		while seaState == "writing" do
			task.wait()
		end
	else
		Terrain.clear()
	end
	local list = Terrain.chunks(step)
	local runs = if onInterim and seaComplete then {} else openSeaRuns(step)
	pieceBoxes(step)
	local total = #list + #runs
	for i, origin in list do
		writeChunkWith(origin.X, origin.Y, step)
		if onProgress ~= nil then
			onProgress(i, total)
		end
	end
	for j, r in runs do
		seaFill(r, OPEN_BED, step)
		if onProgress ~= nil then
			onProgress(#list + j, total)
		end
	end
end

-- 64 heights: IslandShape.sample at 4 stations per road (s = (k + 0.5) / 4 of its length), 10
-- studs beyond its left verge edge, clamped to at least -100, "%.1f", joined with ","
local checksumCache: string? = nil
function Terrain.checksum(): string
	if checksumCache ~= nil then
		return checksumCache
	end
	local out: { string } = {}
	for _, path in RoadPath.all() do
		for k = 0, 3 do
			local s = (k + 0.5) / 4 * path.length
			local x, _, z, tx, tz = RoadPath.eval(path, s)
			local q = RoadPath.halfAt(path, s) + path.verge + 10
			local h = IslandShape.sample(x - tz * q, z + tx * q)
			table.insert(out, string.format("%.1f", math.max(h, -100)))
		end
	end
	local sum = table.concat(out, ",")
	checksumCache = sum
	return sum
end

-- the same 64 values (each within 0.15: a last-digit rounding flip between the Edit bake and a
-- server is not a different island)
local function sameChecksum(a: string, b: string): boolean
	if a == b then
		return true
	end
	local pa, pb = string.split(a, ","), string.split(b, ",")
	if #pa ~= #pb then
		return false
	end
	for i = 1, #pa do
		local va, vb = tonumber(pa[i]), tonumber(pb[i])
		if va == nil or vb == nil or math.abs(va - vb) > 0.15 then
			return false
		end
	end
	return true
end

function Terrain.isBaked(): boolean
	if not stampVersions() then
		return false
	end
	local stored = terrain():GetAttribute("IslandChecksum")
	return type(stored) == "string" and sameChecksum(stored, Terrain.checksum())
end

function Terrain.stamp()
	local t = terrain()
	t:SetAttribute("IslandVersion", Island.VERSION)
	t:SetAttribute("IslandRoadsVersion", IslandRoads.VERSION)
	t:SetAttribute("IslandChecksum", Terrain.checksum())
end

-- ---------------------------------------------------------------------------------------------
-- Material colours: bright, readable Roblox-game tints (terrain only; parts keep their own)
-- ---------------------------------------------------------------------------------------------
Terrain.MATERIAL_COLORS = Island.MaterialColors -- Config/Island (the client far view uses them too)

function Terrain.applyColors()
	local t = terrain()
	for name, c in Terrain.MATERIAL_COLORS do
		t:SetMaterialColor(material(name), Color3.fromRGB(c[1], c[2], c[3]))
	end
end

return Terrain
