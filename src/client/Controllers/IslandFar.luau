--!strict
-- Emberfrost Island far view, client side (Island/FarView). With StreamingEnabled the terrain and
-- the parts past the streaming radius (1024 on a desktop, as little as 256 on a phone) are not on
-- the client, so a summit, a bridge or a high flight would look out over a void. This module fills
-- that view with local parts that never replicate and never collide:
--
--   * The island mesh: the server's FarView data (ReplicatedStorage.IslandFar) as WedgeParts in the
--     terrain's material colours, about 2,500 triangles on a 256-stud grid. It lies under the real
--     ground and under the sea everywhere, so where the real terrain is loaded it hides the mesh.
--   * The far sea: flat tiles 5 under the water surface, everywhere outside the streamed disk round
--     the player (a quadtree down to 128-stud tiles at its edge, rebuilt as the player moves).
--   * The hub: a slab in the plots' grass colour inside WorldHub's base slab, with the circuit as a
--     dark strip, the promenades and the infield plaza as pale ones (all inside the base slab, so
--     hidden while the hub is loaded), and the four grandstands as low-detail blocks inside the
--     real stands' seating, roof and back wall, tagged IslandSilhouette (IslandFX hides them inside
--     the streamed radius). From the mountains the hub reads as a stadium, not a placeholder slab.
--   * Far land colours: each triangle in its terrain material's colour, Snow where the mesh stands
--     over the snow line and Rock on steep triangles, so distant peaks keep their silhouette.
--
-- Which parts show is decided by probing the client's own terrain: every PROBE_RATE seconds the
-- mesh vertices within the probe range of the player are read with Terrain:ReadVoxels (the one
-- 4-stud voxel column at the vertex, three or four voxels deep: under the ground, or in the water;
-- deep enough that a hillside falling away from the vertex across the column still reads).
-- A mesh cell whose four corners all have terrain is hidden (it is under loaded ground and costs
-- nothing); the far sea leaves out the disk out to the nearest vertex without terrain. So a phone
-- that holds only 256 studs still sees the far view from 256 on, and a high flight (where the
-- ground below streams out) sees the whole island.
-- The probe range is FarView.probeRange capped at the streaming target radius plus two cells
-- (1536): the place streams out Opportunistic (default.project.json), so terrain past about that
-- is gone and a probe there would only read nothing; a vertex past the range counts as without
-- terrain, which shows a mesh cell that lies under any ground still loaded there. A pass is about
-- 110 one-column reads, PROBES_PER_FRAME a frame, and allocates no closure or table of its own
-- (outdoor audit PERF-3, 2026-12-02: it was about 400 reads of 4 to 8 voxels, 120 a frame).
--
--   IslandFar.init()                 waits for the data in a background task, builds, then runs
--   IslandFar.hideRadius(): number   streamed radius round the player (0 until known)
--   IslandFar.focus(): Vector3?      where it was measured from
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local CollectionService = game:GetService("CollectionService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Island = require(Shared.Config.Island)
local Circuit = require(Shared.Config.Circuit)
local World = require(Shared.Config.World)
local Geometry = require(Shared.Util.Geometry)
local CircuitPath = require(Shared.Track.CircuitPath)

local IslandFar = {}

local player = Players.LocalPlayer
local CFG = Island.FarView
local PROBE_RANGE = CFG.probeRange
local STREAM_RADIUS = Island.Streaming.targetRadius -- default.project.json StreamingTargetRadius
local PROBE_RATE = CFG.probeRate
local MIN_TILE = CFG.minTile
local PROBES_PER_FRAME = 40
local PROBE_DEPTH = 9 -- a probe reads its voxel column from this far under the probe point (1 + 8 for hillsides)
local BUILD_SLICE = 0.004 -- seconds of part building between frame yields
local SEA_HALF = 8192 -- the far sea reaches |x|, |z| <= this
local ROOT_TILE = 2048 -- largest part edge Roblox allows
local SEA_MOVE = 64 -- rebuild the sea tiles when the player moves this far or the disk changes this much
local HUB_X, HUB_Z = Island.Hub.airX - 10, Island.Hub.airZ - 10 -- inside the base slab's edges
local HUB_SLAB_TOP = -2.0 -- inside WorldHub's base slab (-4.2 .. -0.2)
local HUB_STRIP_TOP = -1.0 -- the circuit and paving strips, over the slab and still inside the base slab
local SNOW_FROM = Island.Materials.snowLine - 60 -- far triangles whose mesh stands over this are Snow
local ROCK_SLOPE = 34 -- far triangles steeper than this (degrees) are Rock or Basalt
local WATER = Island.WATER_Y

local function rgb(c: { number }): Color3
	return Color3.fromRGB(c[1], c[2], c[3])
end

local FAR_PROPS = {
	Material = Enum.Material.SmoothPlastic,
	CanCollide = false,
	CanQuery = false,
	CanTouch = false,
	CastShadow = false,
}

type FarMod = {
	CELL: number,
	HALF: number,
	N: number,
	SEA_Y: number,
	MATERIALS: { string },
	decode: (string) -> any,
	vertex: (any, number, number) -> (number, number, number),
	drawn: (any, number, number) -> boolean,
}

local folder: Folder? = nil
local cellParts: { [number]: { BasePart } } = {} -- cell index (cj * N + ci) -> its wedges
local cellShown: { [number]: boolean } = {}
local hideR = 0
local focusAt: Vector3? = nil
local seaParts: { [string]: BasePart } = {}
local seaPool: { BasePart } = {}
local seaFocus: Vector3? = nil
local seaR = -1
local started = false

function IslandFar.hideRadius(): number
	return hideR
end

function IslandFar.focus(): Vector3?
	return focusAt
end

local function focusPosition(): Vector3?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position
	end
	local cam = workspace.CurrentCamera
	return if cam then cam.CFrame.Position else nil
end

------------------------------------------------------------------------------------------------
-- Building

local SNOW = rgb(Island.MaterialColors.Snow)
local ROCK = rgb(Island.MaterialColors.Rock)
local BASALT = rgb(Island.MaterialColors.Basalt)

-- a far triangle's colour: its material's, Snow over the snow line, Rock (Basalt on the volcano's
-- materials) where it is steep; water, sand and lava keep their own
local function bandColor(name: string, a: Vector3, b: Vector3, c: Vector3, base: Color3): Color3
	if name == "Sand" or name == "CrackedLava" or name == "Asphalt" then
		return base
	end
	local n = (b - a):Cross(c - a)
	local slope = if n.Magnitude > 1e-6 then math.deg(math.acos(math.clamp(math.abs(n.Unit.Y), 0, 1))) else 0
	if (a.Y + b.Y + c.Y) / 3 > SNOW_FROM and name ~= "Basalt" and name ~= "Ground" then
		return SNOW
	end
	if slope > ROCK_SLOPE and name ~= "Snow" then
		return if name == "Basalt" or name == "Ground" then BASALT else ROCK
	end
	return base
end

local function hubProps(color: Color3, name: string): any
	local props = table.clone(FAR_PROPS) :: any
	props.Color = color
	props.Name = name
	return props
end

-- The hub's far detail. Strips (inside the base slab): the circuit centreline as chords that stay
-- within CHORD_TOL of the lap, the promenades and the infield plaza. Blocks (tagged silhouettes):
-- each grandstand's seating as a block and a wedge under its step line, its back wall's core and
-- its roof's core, all inside the real stand.
local CHORD_TOL = 3
local TRACK_DARK = Color3.fromRGB(58, 60, 66)
local PAVING = Color3.fromRGB(176, 170, 160)
local STAND_GREY = Color3.fromRGB(150, 154, 162)
local ROOF_GREY = Color3.fromRGB(168, 174, 184)

local function buildHubDetail(parent: Folder)
	local frames = CircuitPath.get().frames
	local pts: { Vector3 } = {}
	for i = 1, #frames, 2 do
		local q = frames[i].position
		table.insert(pts, Vector3.new(q.X, 0, q.Z))
	end
	table.insert(pts, pts[1])
	local width = Circuit.WIDTH
	local k, i = 0, 1
	while i < #pts do
		local j = i + 1
		while j + 1 <= #pts do
			local a, b = pts[i], pts[j + 1]
			local ab = b - a
			if ab.Magnitude > 1900 then
				break
			end
			local ok = true
			for m = i + 1, j do
				local ap = pts[m] - a
				local t = math.clamp(ap:Dot(ab) / ab:Dot(ab), 0, 1)
				if (ap - ab * t).Magnitude > CHORD_TOL then
					ok = false
					break
				end
			end
			if not ok then
				break
			end
			j += 1
		end
		local a, b = pts[i], pts[j]
		local len = (b - a).Magnitude
		if len > 0.5 then
			-- alternate two heights so the chords' overlapping ends never share a top face
			local top = HUB_STRIP_TOP - (if k % 2 == 0 then 0 else 0.12)
			local mid = (a + b) / 2
			Geometry.part(parent, Vector3.new(width, 0.6, len + width * 0.5), CFrame.lookAt(Vector3.new(mid.X, top - 0.3, mid.Z), Vector3.new(b.X, top - 0.3, b.Z)), hubProps(TRACK_DARK, "FarHubTrack"))
			k += 1
		end
		i = j
	end
	-- promenades (|z| 380..430) and the infield plaza, a little under the track strips
	local paveTop = HUB_STRIP_TOP - 0.3
	for _, sz in { -1, 1 } do
		local zc = sz * (World.PROMENADE_INNER + World.ROW_EDGE) / 2
		for _, sx in { -1, 1 } do
			Geometry.part(parent, Vector3.new(HUB_X, 0.5, World.ROW_EDGE - World.PROMENADE_INNER), CFrame.new(sx * HUB_X / 2, paveTop - 0.25, zc), hubProps(PAVING, "FarHubPaving"))
		end
	end
	local PZ = Circuit.Plaza
	Geometry.part(parent, Vector3.new(PZ.x1 - PZ.x0, 0.5, PZ.z1 - PZ.z0), CFrame.new((PZ.x0 + PZ.x1) / 2, paveTop - 0.25, (PZ.z0 + PZ.z1) / 2), hubProps(PAVING, "FarHubPaving"))
	-- grandstands (Build/Circuit's stand(): rows 1.4 + 2.2 per row high, roof at the top row + 9)
	for _, st in Circuit.Stands do
		local front = Vector3.new(st.x, 0, st.z)
		local cf = CFrame.lookAt(front, front + Vector3.new(st.fx, 0, st.fz)) -- +Z is the stand's back
		local L, D, R = st.length, st.depth, st.rows
		local topLast = 1.4 + R * 2.2
		local lowF = 1.4 + 2.2 - 2.2 - 0.3 -- the step line through each row's back corner, 0.3 under it
		local hiB = 1.4 + R * 2.2 - 0.3
		local function piece(p: BasePart)
			CollectionService:AddTag(p, "IslandSilhouette")
		end
		-- seating: a block to the step line's front height, a wedge from there to the back
		piece(Geometry.part(parent, Vector3.new(L - 1, lowF + 0.5, D - 0.6), cf * CFrame.new(0, (lowF - 0.5) / 2, (D - 0.6) / 2 + 0.3), hubProps(STAND_GREY, "FarStand")))
		local wedgeH = hiB - lowF - (hiB - lowF) * (0.3 / D) -- stays under the step line to z = D - 0.3
		local back = (cf.LookVector * -1) -- the stand frame's +Z in world
		local wc = cf * CFrame.new(0, lowF + wedgeH / 2, (D - 0.3) / 2)
		local up = Vector3.new(0, 1, 0)
		piece(Geometry.wedge(parent, Vector3.new(L - 1, wedgeH, D - 0.3), CFrame.fromMatrix(wc.Position, up:Cross(back), up, back), hubProps(STAND_GREY, "FarStand")))
		-- back wall core (the wall is 0.6 thick at z D..D + 0.6, topLast + 4.4 high)
		local backH = topLast + 4.4 - 0.6
		piece(Geometry.part(parent, Vector3.new(L - 1, backH, 0.2), cf * CFrame.new(0, 0.3 + backH / 2, D + 0.3), hubProps(STAND_GREY, "FarStand")))
		-- roof core (the roof is 0.8 thick at topLast + 9, from z -3 to D + 2.3)
		local ry = topLast + 9
		piece(Geometry.part(parent, Vector3.new(L + 2, 0.3, D + 4.3), cf * CFrame.new(0, ry + 0.4, (D + 2.3 - 3) / 2), hubProps(ROOF_GREY, "FarStand")))
	end
end

local function buildMesh(F: FarMod, d: any, parent: Folder)
	local N = F.N
	local colors: { Color3 } = {}
	for i, name in F.MATERIALS do
		colors[i] = rgb(Island.MaterialColors[name] or Island.MaterialColors.Grass)
	end
	local last = os.clock()
	for cj = 0, N - 1 do
		for ci = 0, N - 1 do
			if F.drawn(d, ci, cj) then
				local ax, ay, az = F.vertex(d, ci, cj)
				local bx, by, bz = F.vertex(d, ci + 1, cj)
				local cx, cy, cz = F.vertex(d, ci, cj + 1)
				local dx, dy, dz = F.vertex(d, ci + 1, cj + 1)
				local A, B, Cv, D = Vector3.new(ax, ay, az), Vector3.new(bx, by, bz), Vector3.new(cx, cy, cz), Vector3.new(dx, dy, dz)
				local parts: { BasePart } = {}
				for t = 1, 2 do
					local p1, p2, p3 = A, B, D
					if t == 2 then
						p1, p2, p3 = A, D, Cv
					end
					-- a triangle wholly at or under the far sea plane would lie in its top face
					if math.max(p1.Y, p2.Y, p3.Y) > F.SEA_Y + 0.05 then
						local m = d.mats[(cj * N + ci) * 2 + t]
						local props = table.clone(FAR_PROPS) :: any
						props.Color = bandColor(F.MATERIALS[m] or "Grass", p1, p2, p3, colors[m] or colors[1])
						props.Name = "FarLand"
						local w1, w2 = Geometry.triangle(nil, p1, p2, p3, 2, props)
						if w1 then
							table.insert(parts, w1)
						end
						if w2 then
							table.insert(parts, w2)
						end
					end
				end
				local key = cj * N + ci
				cellParts[key] = parts
				cellShown[key] = true
				for _, p in parts do
					p.Parent = parent
				end
				if os.clock() - last > BUILD_SLICE then
					task.wait()
					last = os.clock()
				end
			end
		end
	end
	-- the hub stand-in: two halves (a part is at most 2048 long), butted at x = 0
	for _, sx in { -1, 1 } do
		local props = table.clone(FAR_PROPS) :: any
		props.Color = rgb(CFG.hubColor)
		props.Name = "FarHub"
		Geometry.part(parent, Vector3.new(HUB_X, 2, 2 * HUB_Z), CFrame.new(sx * HUB_X / 2, HUB_SLAB_TOP - 1, 0), props)
	end
	local okHub, errHub = pcall(buildHubDetail, parent)
	if not okHub then
		warn("[IslandFar] hub stand-ins failed:", errHub)
	end
end

------------------------------------------------------------------------------------------------
-- Streaming probes

local terrainObj = workspace.Terrain
local readVoxels = terrainObj.ReadVoxels

-- How far from the player vertices are probed: FarView.probeRange, capped at the streamed radius
-- plus two cells (terrain past that has streamed out, see the header).
local function probeRange(cell: number): number
	return math.min(PROBE_RANGE, STREAM_RADIUS + 2 * cell)
end

local function probeVertex(F: FarMod, d: any, i: number, j: number): boolean?
	local x, _, z = F.vertex(d, i, j)
	if math.abs(x) < Island.Hub.airX + 8 and math.abs(z) < Island.Hub.airZ + 8 then
		return nil -- the hub has no terrain
	end
	local NV = F.N + 1
	local gy = d.ground[j * NV + i + 1]
	local y = if gy > WATER - 4 then gy - 2 else WATER - 2.5 -- in the ground, or in the water over a deep bed
	-- one voxel column, the one on the +x/+z side of (x, z): from the grid line at or under
	-- y - PROBE_DEPTH to the one at or over y + 1 (three or four voxels). The column's ground is
	-- sampled at its centre (x + 2, z + 2), which on a hillside falling toward +x+z sits a few studs
	-- under the vertex, so the window reaches 8 studs further down than the probe point. Terrain is
	-- solid from BEDROCK_Y up in a loaded column, so the deeper read only finds what is loaded; never
	-- a voxel wholly over the probe point. One Region3, no closure (pcall calls the method itself).
	local vx, vz = 4 * math.floor(x / 4), 4 * math.floor(z / 4)
	local region = Region3.new(
		Vector3.new(vx, 4 * math.floor((y - PROBE_DEPTH) / 4), vz),
		Vector3.new(vx + 4, 4 * math.ceil((y + 1) / 4), vz + 4)
	)
	local ok, _, occ = pcall(readVoxels, terrainObj, region, 4)
	if not ok or type(occ) ~= "table" then
		return false
	end
	-- the result is a 3D array that also carries a Size key (a Vector3): walk it by index
	local grid = occ :: any
	local size = grid.Size :: Vector3
	for xi = 1, size.X do
		local plane = grid[xi]
		for yi = 1, size.Y do
			local row = plane[yi]
			for zi = 1, size.Z do
				if row[zi] > 0.1 then
					return true
				end
			end
		end
	end
	return false
end

local function setCell(key: number, show: boolean)
	if cellShown[key] == show then
		return
	end
	cellShown[key] = show
	local parent = if show then folder else nil
	for _, p in cellParts[key] do
		p.Parent = parent
	end
end

-- One probe pass (spread over frames): the vertices near the player, then the cells and the hide
-- radius. A vertex is HAS (terrain under it), MISSING (none, or past the probe range) or HUB (no
-- terrain is ever there). A cell hides when each corner has terrain or is in the hub, and at
-- least one has terrain.
local HAS, MISSING, HUB = 1, 0, 2
local state: { [number]: number } = {}

local function probePass(F: FarMod, d: any)
	local at = focusPosition()
	if not at then
		return
	end
	local N, C, HALF = F.N, F.CELL, F.HALF
	local NV = N + 1
	local range = probeRange(C)
	local range2 = range * range
	local nearestMissing = range
	local n = 0
	table.clear(state)
	-- only the columns and rows that can be in range
	local i0, i1 = math.max(0, math.ceil((at.X - range + HALF) / C)), math.min(N, math.floor((at.X + range + HALF) / C))
	local j0, j1 = math.max(0, math.ceil((at.Z - range + HALF) / C)), math.min(N, math.floor((at.Z + range + HALF) / C))
	for j = j0, j1 do
		local dz = -HALF + j * C - at.Z
		if dz * dz <= range2 then
			for i = i0, i1 do
				local dx = -HALF + i * C - at.X
				local dist2 = dx * dx + dz * dz
				if dist2 <= range2 then
					local r = probeVertex(F, d, i, j)
					local k = j * NV + i + 1
					if r == nil then
						state[k] = HUB
					elseif r then
						state[k] = HAS
					else
						state[k] = MISSING
						nearestMissing = math.min(nearestMissing, math.sqrt(dist2))
					end
					n += 1
					if n % PROBES_PER_FRAME == 0 then
						task.wait()
					end
				end
			end
		end
	end
	focusAt = at
	-- the streamed disk ends half a cell inside the nearest vertex without terrain
	hideR = math.max(0, nearestMissing - C / 2)
	for key in cellParts do
		local ci, cj = key % N, key // N
		local k = cj * NV + ci + 1 -- the four corners: k, k + 1, k + NV, k + NV + 1 (no table a cell)
		local a, b, c, e = state[k] or MISSING, state[k + 1] or MISSING, state[k + NV] or MISSING, state[k + NV + 1] or MISSING
		local has = a == HAS or b == HAS or c == HAS or e == HAS
		local all = a ~= MISSING and b ~= MISSING and c ~= MISSING and e ~= MISSING
		setCell(key, not (has and all))
	end
end

------------------------------------------------------------------------------------------------
-- The far sea

local function seaKey(x0: number, z0: number, size: number): string
	return ("%d,%d,%d"):format(x0, z0, size)
end

local function placeSea(F: FarMod, tiles: { { number } })
	local want: { [string]: { number } } = {}
	for _, t in tiles do
		want[seaKey(t[1], t[2], t[3])] = t
	end
	for key, part in seaParts do
		if not want[key] then
			part.Parent = nil
			seaParts[key] = nil
			table.insert(seaPool, part)
		end
	end
	for key, t in want do
		if not seaParts[key] then
			local part = table.remove(seaPool)
			if not part then
				local props = table.clone(FAR_PROPS) :: any
				props.Color = rgb(CFG.seaColor)
				props.Reflectance = 0.15
				props.Name = "FarSea"
				part = Geometry.part(nil, Vector3.one, CFrame.identity, props)
			end
			local p = part :: BasePart
			local size = t[3]
			p.Size = Vector3.new(size, 1, size)
			p.CFrame = CFrame.new(t[1] + size / 2, F.SEA_Y - 0.5, t[2] + size / 2)
			p.Parent = folder
			seaParts[key] = p
		end
	end
end

-- Tiles covering |x|, |z| <= SEA_HALF outside the disk (at, r), finest at the disk's edge.
local function seaTiles(at: Vector3, r: number): { { number } }
	local out: { { number } } = {}
	local fx, fz = at.X, at.Z
	local r2 = r * r
	local function visit(x0: number, z0: number, size: number)
		local x1, z1 = x0 + size, z0 + size
		local farX = math.max(math.abs(x0 - fx), math.abs(x1 - fx))
		local farZ = math.max(math.abs(z0 - fz), math.abs(z1 - fz))
		if farX * farX + farZ * farZ <= r2 then
			return -- wholly inside the streamed disk: the real water is there
		end
		if x0 >= -HUB_X and x1 <= HUB_X and z0 >= -HUB_Z and z1 <= HUB_Z then
			return -- under the hub slab
		end
		local nx = math.max(x0 - fx, 0, fx - x1)
		local nz = math.max(z0 - fz, 0, fz - z1)
		if nx * nx + nz * nz < r2 and size > MIN_TILE then
			local h = size / 2
			visit(x0, z0, h)
			visit(x0 + h, z0, h)
			visit(x0, z0 + h, h)
			visit(x0 + h, z0 + h, h)
			return
		end
		table.insert(out, { x0, z0, size })
	end
	for x0 = -SEA_HALF, SEA_HALF - ROOT_TILE, ROOT_TILE do
		for z0 = -SEA_HALF, SEA_HALF - ROOT_TILE, ROOT_TILE do
			visit(x0, z0, ROOT_TILE)
		end
	end
	return out
end

local function updateSea(F: FarMod)
	local at = focusAt
	if not at then
		return
	end
	local moved = if seaFocus then (Vector3.new(at.X, 0, at.Z) - Vector3.new(seaFocus.X, 0, seaFocus.Z)).Magnitude else math.huge
	if moved < SEA_MOVE and math.abs(hideR - seaR) < SEA_MOVE then
		return
	end
	seaFocus, seaR = at, hideR
	placeSea(F, seaTiles(at, hideR))
end

------------------------------------------------------------------------------------------------
-- Start

function IslandFar.init()
	if started or not RunService:IsClient() then
		return
	end
	started = true
	task.spawn(function()
		local okMod, mod = pcall(function(): any
			local fv = Shared:WaitForChild("Island"):WaitForChild("FarView")
			return require(fv :: ModuleScript)
		end)
		if not okMod then
			warn("[IslandFar] FarView module unavailable:", mod)
			return
		end
		local F = mod :: FarMod
		-- the server publishes it after the island parts, well past the 5 s "Infinite yield"
		-- warning: a timeout keeps that quiet (as round 4 did for workspace.Vehicles)
		local value = ReplicatedStorage:WaitForChild("IslandFar", math.huge) :: Instance
		if not value:IsA("StringValue") then
			return
		end
		local d = F.decode((value :: StringValue).Value)
		if not d then
			warn("[IslandFar] far view data does not match this version")
			return
		end
		local f = Instance.new("Folder")
		f.Name = "IslandFarView"
		f.Parent = workspace
		folder = f
		local okBuild, err = pcall(buildMesh, F, d, f)
		if not okBuild then
			warn("[IslandFar] far view build failed:", err)
			return
		end
		while true do
			local okPass, errPass = pcall(probePass, F, d)
			if not okPass then
				warn("[IslandFar] probe pass failed:", errPass)
			end
			pcall(updateSea, F)
			task.wait(PROBE_RATE)
		end
	end)
end

return IslandFar
