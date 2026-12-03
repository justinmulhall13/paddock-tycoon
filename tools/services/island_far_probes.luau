--!nocheck
-- The far view's terrain probes (Controllers/IslandFar probePass; outdoor audit PERF-3,
-- 2026-12-02): the REAL controller on a mock terrain that counts every Terrain:ReadVoxels call,
-- the voxels it reads and the tables its answer is made of, every Region3, and every function
-- handed to pcall. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/island_far_probes.luau -a "$(cat src/client/Controllers/IslandFar.luau)"
--
-- The far mesh is FarView's grid (256-stud cells over |x|, |z| <= 7424) with ground heights at
-- every fraction of a voxel (among them 4k + 2.1, where reading the voxel over the probe point
-- would find nothing) and deep sea vertices. The mock terrain holds the ground and the water
-- round each vertex within the streamed radius of the player (vertex by vertex), nothing past it,
-- with Terrain.writeSlab's voxel rule: a column of height h has solid o = clamp((h - 2 - yb) / 4)
-- (the 2-stud rise), water fills to WATER_Y where the column is under it. Each column's height is
-- sampled at its centre on a plane through the vertex, flat or sloping: falling toward +x+z by 1
-- and 4 studs across the 2.8 studs to the +x/+z column's centre (the island's hills fall up to
-- about 3.8 there), falling toward +x by 2.8 across 2, and rising toward +x+z.
-- Checks, on the island at (2500, 0), the Windward Ladder summit (-3584, 3328), the hub and
-- Driftwood Cove (-5480, -900), with 1100 studs streamed (a desktop), 300 (a phone) and nothing
-- (a high flight), on each ground slope:
--   F1 what shows is unchanged: every vertex reads as the terrain holds it (loaded ground and
--      water never read as missing), the hidden cells and the hide radius are as a full read
--      gives them (the hide radius at most the streamed target radius plus a cell and a half); a
--      one- or two-voxel read of the column at the probe point fails this on the slopes
--   F2 the cost of a pass at most 130 reads (the old code read about 400, every vertex within
--      3000 studs, past the streamed terrain), at most 4 voxels a read in one column (it read 4
--      to 8 in a two-by-two block), one
--      Region3 a read and no ExpandToGrid (it made two), one function handed to pcall in the
--      whole pass (it made a closure a probe), nothing read past 1536 studs
--   F3 the per-frame budget: at most 40 reads between frame yields (it read 120)
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3 = Shim.Vector3
local Island = require("../../src/shared/Config/Island")

local USAGE = 'luau tools/services/island_far_probes.luau -a "$(cat src/client/Controllers/IslandFar.luau)"'
local HOOK = "IslandFar._test = { probePass = probePass, cellParts = cellParts, cellShown = cellShown, state = state }"
local source = SvcLoad.source((...), "IslandFar", USAGE, HOOK)
local C = SvcLoad.checker("island_far_probes")
local check = C.check

local sched = SvcLoad.sched()

-- the far mesh (Island/FarView's grid)
local CELL, HALF = 256, 7424
local N = 2 * HALF // CELL
local NV = N + 1
local WATER = Island.WATER_Y
local HUB_X, HUB_Z = Island.Hub.airX + 8, Island.Hub.airZ + 8
local ground = {}
local FRACS = { 0, 0.1, 1, 2, 2.1, 3, 3.9, 1.5, 0.5 }
local seed = 7
for j = 0, N do
	for i = 0, N do
		seed = (seed * 1103515245 + 12345) % 2147483648
		local k = j * NV + i + 1
		if seed % 7 == 0 then
			ground[k] = -30 - (seed % 11) -- a deep sea bed: probed in the water
		else
			ground[k] = 4 * (seed % 60) + FRACS[(seed // 7) % #FRACS + 1] -- every fraction of a voxel
		end
	end
end
local d = { ground = ground }
local F = {
	CELL = CELL,
	HALF = HALF,
	N = N,
	SEA_Y = -8,
	MATERIALS = {},
	vertex = function(dd, i, j)
		return -HALF + i * CELL, dd.ground[j * NV + i + 1] - 6, -HALF + j * CELL
	end,
}

local function isHub(i, j)
	local x, z = -HALF + i * CELL, -HALF + j * CELL
	return math.abs(x) < HUB_X and math.abs(z) < HUB_Z
end

-- counters
local cnt = { reads = 0, voxels = 0, maxVoxels = 0, maxColumns = 0, tables = 0, regions = 0, expands = 0, frameReads = 0, maxFrameReads = 0, farthest = 0 }
local pcallFns = {}
local function resetCounts()
	for k in cnt do
		cnt[k] = 0
	end
	table.clear(pcallFns)
end

-- Region3
local R3 = {}
local R3mt = { __index = R3 }
local Region3 = {}
function Region3.new(a, b)
	cnt.regions += 1
	return setmetatable({ min = a, max = b }, R3mt)
end
function R3.ExpandToGrid(self, res)
	cnt.expands += 1
	local a, b = self.min, self.max
	return Region3.new(
		Vector3.new(math.floor(a.X / res) * res, math.floor(a.Y / res) * res, math.floor(a.Z / res) * res),
		Vector3.new(math.ceil(b.X / res) * res, math.ceil(b.Y / res) * res, math.ceil(b.Z / res) * res)
	)
end

-- the mock terrain: around each vertex within `streamR` of `focus`, solid up to its ground (or the
-- water surface over a deep bed)
local focus = Vector3.new(0, 0, 0)
local streamR = 1100
local slopeX, slopeZ = 0, 0 -- studs the ground falls per stud toward +x and +z
local terrain = {}
function terrain.ReadVoxels(_self, region, res)
	assert(res == 4, "ReadVoxels resolution 4")
	local a, b = region.min, region.max
	local sx, sy, sz = (b.X - a.X) / 4, (b.Y - a.Y) / 4, (b.Z - a.Z) / 4
	assert(sx >= 1 and sy >= 1 and sz >= 1 and sx % 1 == 0 and sy % 1 == 0 and sz % 1 == 0, "ReadVoxels needs a region on the 4-stud grid")
	cnt.reads += 1
	cnt.frameReads += 1
	local vox = sx * sy * sz
	cnt.voxels += vox
	cnt.maxVoxels = math.max(cnt.maxVoxels, vox)
	cnt.maxColumns = math.max(cnt.maxColumns, sx * sz)
	cnt.tables += 2 * (1 + sx + sx * sy) -- materials and occupancy, each [x][y][z]
	local size = Vector3.new(sx, sy, sz)
	local mats, occ = { Size = size }, { Size = size }
	for xi = 1, sx do
		mats[xi], occ[xi] = {}, {}
		for yi = 1, sy do
			mats[xi][yi], occ[xi][yi] = {}, {}
			for zi = 1, sz do
				local cx, y0, cz = a.X + (xi - 0.5) * 4, a.Y + (yi - 1) * 4, a.Z + (zi - 0.5) * 4
				local i, j = math.floor((cx + HALF) / CELL + 0.5), math.floor((cz + HALF) / CELL + 0.5)
				local vx, vz = -HALF + i * CELL, -HALF + j * CELL
				local dist = math.sqrt((vx - focus.X) ^ 2 + (vz - focus.Z) ^ 2)
				cnt.farthest = math.max(cnt.farthest, dist)
				local o = 0
				if dist <= streamR and i >= 0 and i <= N and j >= 0 and j <= N then
					-- the column's height at its centre, on the plane through the vertex
					local h = ground[j * NV + i + 1] - slopeX * (cx - vx) - slopeZ * (cz - vz)
					o = math.clamp((h - 2 - y0) / 4, 0, 1) -- Terrain.writeSlab: solid has a 2-stud rise
					if h < WATER then
						o = math.max(o, math.clamp((WATER - y0) / 4, 0, 1)) -- water to WATER_Y, no rise
					end
				end
				mats[xi][yi][zi] = if o > 0 then "Grass" else "Air"
				occ[xi][yi][zi] = o
			end
		end
	end
	return mats, occ
end

local rootPart = {
	Position = focus,
	IsA = function(_, c)
		return c == "BasePart"
	end,
}
local player = {
	Character = {
		FindFirstChild = function(_, n)
			return if n == "HumanoidRootPart" then rootPart else nil
		end,
	},
}

local taskMock = table.clone(sched.task)
taskMock.wait = function(t)
	cnt.maxFrameReads = math.max(cnt.maxFrameReads, cnt.frameReads)
	cnt.frameReads = 0
	return sched.task.wait(t)
end

local IslandFar = SvcLoad.load(source, "IslandFar", {
	sched = sched,
	stubs = {
		["Shared.Config.Island"] = Island,
		["Shared.Config.Circuit"] = {},
		["Shared.Config.World"] = {},
		["Shared.Util.Geometry"] = {},
		["Shared.Track.CircuitPath"] = {},
	},
	services = {
		Players = { LocalPlayer = player },
		RunService = {
			IsClient = function()
				return true
			end,
		},
		CollectionService = {},
	},
	globals = {
		workspace = { Terrain = terrain },
		Region3 = Region3,
		Color3 = {
			fromRGB = function(r, g, b)
				return { r, g, b }
			end,
		},
		task = taskMock,
		pcall = function(fn, ...)
			pcallFns[fn] = true
			return pcall(fn, ...)
		end,
	},
	quiet = true,
})
local T = IslandFar._test

-- every far cell outside the hub has a part (the real mesh leaves out some sea cells: no matter)
for cj = 0, N - 1 do
	for ci = 0, N - 1 do
		if not (isHub(ci, cj) and isHub(ci + 1, cj) and isHub(ci, cj + 1) and isHub(ci + 1, cj + 1)) then
			local key = cj * N + ci
			T.cellParts[key] = { {} }
			T.cellShown[key] = true
		end
	end
end

local RANGE = math.min(Island.FarView.probeRange, Island.Streaming.targetRadius + 2 * CELL)

-- what a full read gives: vertex states, hide radius and shown cells
local function reference()
	local st = {}
	local nearest = RANGE
	for j = 0, N do
		for i = 0, N do
			local x, z = -HALF + i * CELL, -HALF + j * CELL
			local dist = math.sqrt((x - focus.X) ^ 2 + (z - focus.Z) ^ 2)
			local k = j * NV + i + 1
			if dist <= RANGE then
				if isHub(i, j) then
					st[k] = 2
				elseif dist <= streamR then
					st[k] = 1
				else
					st[k] = 0
					nearest = math.min(nearest, dist)
				end
			end
		end
	end
	return st, math.max(0, nearest - CELL / 2)
end

local function pass(x, z, r, slope, label)
	focus = Vector3.new(x, 20, z)
	rootPart.Position = focus
	streamR = r
	slopeX, slopeZ = slope[1], slope[2]
	resetCounts()
	sched.run(T.probePass, F, d)
	cnt.maxFrameReads = math.max(cnt.maxFrameReads, cnt.frameReads)
	-- F1
	local st, hideRef = reference()
	local wrong = 0
	for j = 0, N do
		for i = 0, N do
			local k = j * NV + i + 1
			local x, z = -HALF + i * CELL, -HALF + j * CELL
			-- within the probe range (past it a vertex counts as missing whatever it holds)
			if (x - focus.X) ^ 2 + (z - focus.Z) ^ 2 <= RANGE * RANGE and (st[k] or 0) ~= (T.state[k] or 0) then
				wrong += 1
			end
		end
	end
	check(wrong == 0, ("F1 %s: every vertex reads as the terrain holds it (%d wrong)"):format(label, wrong))
	local hideR = IslandFar.hideRadius()
	check(math.abs(hideR - hideRef) < 1e-6, ("F1 %s: hide radius %.0f (a full read gives %.0f)"):format(label, hideR, hideRef))
	check(hideR <= Island.Streaming.targetRadius + 1.5 * CELL, ("F1 %s: hide radius %.0f within the streamed target and a cell and a half"):format(label, hideR))
	local cellsWrong = 0
	for key in T.cellParts do
		local ci, cj = key % N, key // N
		local has, all = false, true
		for _, k in { cj * NV + ci + 1, cj * NV + ci + 2, (cj + 1) * NV + ci + 1, (cj + 1) * NV + ci + 2 } do
			local v = st[k] or 0
			if v == 1 then
				has = true
			elseif v == 0 then
				all = false
			end
		end
		if T.cellShown[key] ~= not (has and all) then
			cellsWrong += 1
		end
	end
	check(cellsWrong == 0, ("F1 %s: the far cells hidden under loaded ground are as a full read gives (%d wrong)"):format(label, cellsWrong))
	-- F2, F3
	local nfns = 0
	for _ in pcallFns do
		nfns += 1
	end
	print(
		("  %s: %d reads, %d voxels (at most %d a read), %d result tables, %d Region3, %d ExpandToGrid, %d functions to pcall, at most %d reads a frame, read out to %.0f"):format(
			label,
			cnt.reads,
			cnt.voxels,
			cnt.maxVoxels,
			cnt.tables,
			cnt.regions,
			cnt.expands,
			nfns,
			cnt.maxFrameReads,
			cnt.farthest
		)
	)
	check(cnt.reads <= 130, ("F2 %s: at most 130 reads a pass (%d)"):format(label, cnt.reads))
	check(cnt.maxVoxels <= 4 and cnt.maxColumns <= 1, ("F2 %s: at most 4 voxels a read, one column (%d voxels, %d columns)"):format(label, cnt.maxVoxels, cnt.maxColumns))
	check(cnt.regions == cnt.reads and cnt.expands == 0, ("F2 %s: one Region3 a read, no ExpandToGrid (%d Region3, %d expands, %d reads)"):format(label, cnt.regions, cnt.expands, cnt.reads))
	check(nfns <= 1, ("F2 %s: one function handed to pcall in the pass, no closure a probe (%d)"):format(label, nfns))
	check(cnt.farthest <= RANGE + 8, ("F2 %s: nothing read past %d studs (%.0f)"):format(label, RANGE, cnt.farthest))
	check(cnt.maxFrameReads <= 40, ("F3 %s: at most 40 reads a frame (%d)"):format(label, cnt.maxFrameReads))
end

local SLOPES = {
	{ 0, 0, "flat" },
	{ 0.25, 0.25, "falls 1 toward +x+z" },
	{ 1, 1, "falls 4 toward +x+z" },
	{ 1.4, 0, "falls 2.8 toward +x" },
	{ -1, -1, "rises 4 toward +x+z" },
}
for _, at in { { 2500, 0, "(2500, 0)" }, { -3584, 3328, "Windward Ladder summit" }, { 0, 0, "the hub" }, { -5480, -900, "Driftwood Cove" } } do
	for _, r in { { 1100, "desktop" }, { 300, "phone" }, { -1, "high flight" } } do
		for _, sl in SLOPES do
			pass(at[1], at[2], r[1], sl, ("%s, %s, %s"):format(at[3], r[2], sl[3]))
		end
	end
end

C.finish()
