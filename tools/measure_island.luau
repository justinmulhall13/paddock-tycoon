--!nocheck
-- Island part measurement: builds every island part offline with the REAL builders and counts
-- them against the budgets and against the calibration that tools/check_island.luau's part model
-- is scaled by (tools/lib/island_cal.luau). From the repo root:
--
--   python3 tools/lib/islandbundle.py tools/measure_island.luau && luau --codegen build/measure_island.luau
--
-- (islandbundle.py bundles this file with WorldHub, IslandBuild, the Roads, Bridges and Landmarks
-- builders and everything they require, on the mocked Roblox runtime in tools/lib/rbxmock.luau;
-- about 15 s and 1 GB.) It boots as Main.server.luau does on a baked place: WorldHub.build, then
-- IslandBuild.start with workspace.Terrain stamped as baked, so the builders make parts only and
-- read the ground from IslandShape. Then it counts:
--   * every island part by builder (Roads, Bridges, Landmarks, Silhouettes) and, for the roads, by
--     the groups check_island's rules count (segments, crib walls, tee flares, causeway armour,
--     signs, pads, plazas, footbridges, the rest);
--   * the Persistent parts (models with ModelStreamingMode Persistent), the dressing and the other
--     landmark parts;
--   * the densest 1024-stud circle of island parts (128-stud cells counted at their centres, the
--     Persistent parts left out: every circle holds them), of dressing and of landmark parts, and
--     the two gate circles with WorldHub's parts there;
--   * lights and SurfaceGuis, in all and per circle;
--   * the skirt wedges the roads builder left out as buried (Roads SKIRT_BURIED): each must lie
--     wholly under the ground whichever diagonal the engine meshes a terrain cell with (the two
--     triangulations of the 4-stud column heights bracket the bilinear surface);
--   * the asphalt folds as built;
--   * the direction and region signs as built: every turn arrow points the way its road goes and
--     every board stands on its reader's right (the reader heads -LookVector; right = heading x Up);
--   * a CarBarrier over every fall beside a road or a pad edge (the rail rule, RoadBuild.railFalls);
--   * the steps in the drivable surface as built: across every joint line of every paved road and
--     over every flared tee mouth (see "steps in the drivable surface" below);
--   * the ends of every viaduct and the arch: no face square to the kerb lane or the verge;
--     no road's abutment in another road's run-off; every trail's mouth flush with the kerb; no
--     CarBarrier in a trail's verge by its mouth.
-- Fails (exit status 1) when a count is over its Island.Budget cap, when the part total comes within
-- CAL.margin of the cap, when a left-out skirt wedge rises above the lower triangulation, when a
-- road folds by more than FOLD_CAP times its class fold, on a wrong sign arrow or more than
-- SIGN_LEFT_MAX boards on the left, on a fall with no CarBarrier, on a step in a joint or a tee
-- mouth over its limit, on a square deck end, a stray abutment, a trail mouth's lip or a barrier
-- in a trail's verge, or when any
-- count differs from
-- CAL.measured: a builder or Config/Island change moved it. Then refit the
-- scales in tools/lib/island_cal.luau (CAL.measured.by lists the measured groups; check_island -a
-- verbose prints the rule counts per road) and paste the block printed here as CAL.measured.
--
-- The mock's Random is not Roblox's, so the dressing scatter (and with it the dressing circles)
-- lands elsewhere than on a real server; the counts the scatter thins to are the same.
local Island = REQ("src/shared/Config/Island")
local IslandRoads = REQ("src/shared/Config/IslandRoads")
local IslandShape = REQ("src/shared/Island/IslandShape")
local WorldHub = REQ("src/server/Build/WorldHub")
local IslandBuild = REQ("src/server/Island/IslandBuild")
local Terrain = REQ("src/server/Island/Terrain")
local CAL = REQ("tools/lib/island_cal")
-- IslandBuild loads its builders with script.Parent:FindFirstChild(name): bundle them too
REQ("src/server/Island/Roads")
REQ("src/server/Island/Bridges")
REQ("src/server/Island/Landmarks")

local B = Island.Budget
local failures: { string } = {}
local function fail(fmt: string, ...: any)
	table.insert(failures, fmt:format(...))
end

-- the skirt wedges the roads builder destroys (left out as buried), recorded before they go
local dropped: { { size: any, cf: any, path: string } } = {}
local baseDestroy = methods.Destroy
function methods.Destroy(t: any)
	if rawget(t, "_class") == "WedgePart" and rawget(t, "_p").Name == "Skirt" then
		table.insert(dropped, { size = t.Size, cf = t.CFrame, path = t:GetFullName() })
	end
	baseDestroy(t)
end

-- ---------------------------------------------------------------------------------------------
-- boot, as Main.server.luau on a baked place
-- ---------------------------------------------------------------------------------------------
local t0 = os.clock()
IslandShape.init()
do
	local t = workspace.Terrain
	t:SetAttribute("IslandVersion", Island.VERSION)
	t:SetAttribute("IslandRoadsVersion", IslandRoads.VERSION)
	t:SetAttribute("IslandChecksum", Terrain.checksum())
end
local okHub, world = xpcall(function()
	return WorldHub.build()
end, debug.traceback)
if not okHub then
	fail("WorldHub.build: %s", tostring(world))
	world = nil
end
IslandBuild.start()
local frames = runFrames(3000000)
print(("build: %d frames, %.1f s; IslandReady %s, IslandError %s; task errors %d, warnings %d"):format(
	frames,
	os.clock() - t0,
	tostring(workspace:GetAttribute("IslandReady")),
	tostring(workspace:GetAttribute("IslandError")),
	#Sched.errors,
	#WARNINGS
))
if workspace:GetAttribute("IslandReady") ~= true then
	fail("the island build did not finish (IslandError %s)", tostring(workspace:GetAttribute("IslandError")))
end
if #Sched.errors > 0 then
	fail("%d task errors in the build (printed above)", #Sched.errors)
end
local root = workspace:FindFirstChild("Island")
assert(root, "no workspace.Island after the build")

-- ---------------------------------------------------------------------------------------------
-- counts
-- ---------------------------------------------------------------------------------------------
local GROUP: { [string]: string } = {}
for _, n in { "Road", "Kerb", "Skirt", "Line", "RailPost", "Rail", "Collider", "Chevron", "ChevronBar", "Parapet", "Girder", "Pier", "Abutment", "TrailApron" } do
	GROUP[n] = "segments"
end
for _, n in { "CribWall", "Coping", "Pilaster" } do
	GROUP[n] = "walls"
end
GROUP.Flare, GROUP.Mouth = "flares", "flares"
GROUP.Armour = "armour"
GROUP.SignPost, GROUP.SignBoard, GROUP.Plaque = "signs", "signs", "signs"
local SITE: { [string]: string } = { Pads = "pads", Plazas = "plazas", Footbridges = "footbridges" }

local PERSISTENT = Enum.ModelStreamingMode.Persistent
local builders: { [string]: number } = {}
local roadGroups: { [string]: number } = {}
local byRoad: { [string]: number } = {} -- segment parts per road
local byBridge: { [string]: number } = {} -- Bridges parts per bridge model
local other: { [string]: number } = {} -- road parts outside the groups, by name
local total, persistent, dressing, landmarks = 0, 0, 0, 0
local CELL, RADIUS = 128, 1024
type Cells = { [number]: number }
local cells: { island: Cells, dressing: Cells, landmarks: Cells, lights: Cells, guis: Cells } =
	{ island = {}, dressing = {}, landmarks = {}, lights = {}, guis = {} }
local function addCell(map: Cells, x: number, z: number)
	local key = (math.floor(x / CELL) + 1000) * 10000 + (math.floor(z / CELL) + 1000)
	map[key] = (map[key] or 0) + 1
end
local lights, guis = 0, 0
local asphalt: { [string]: { any } } = {} -- the asphalt parts ("Road") of each road, for the folds
local signBoards: { { part: any, road: string } } = {} -- sign boards in the road models, for the sign check
local colliders: { [string]: { any } } = {} -- CarBarrier colliders by road model (and pad), for the rail check
local plazaRails: { { part: any, plaza: string } } = {} -- the gate plazas' rail beams, for the walkers' wall check
local plazaWalls: { [string]: { any } } = {} -- the gate plazas' FootBarrier walls by plaza

local function walk(node: any, chain: { string }, persist: boolean)
	for _, c in rawget(node, "_kids") do
		local cls = rawget(c, "_class")
		local name = c.Name
		local p = persist or (cls == "Model" and c.ModelStreamingMode == PERSISTENT)
		if c:IsA("BasePart") then
			total += 1
			local builder = chain[1] or name
			builders[builder] = (builders[builder] or 0) + 1
			local pos = c.CFrame.Position
			if p then
				persistent += 1
			else
				addCell(cells.island, pos.X, pos.Z)
			end
			if builder == "Landmarks" and not p then
				if table.find(chain, "Dressing") then
					dressing += 1
					addCell(cells.dressing, pos.X, pos.Z)
				else
					landmarks += 1
					addCell(cells.landmarks, pos.X, pos.Z)
				end
			elseif builder == "Landmarks" then
				landmarks += 1
			elseif builder == "Bridges" then
				local b = chain[2] or name
				byBridge[b] = (byBridge[b] or 0) + 1
			elseif builder == "Roads" then
				local site = SITE[chain[2] or ""]
				local g = site or GROUP[name] or "other"
				roadGroups[g] = (roadGroups[g] or 0) + 1
				if site == "plazas" and name == "Rail" then
					table.insert(plazaRails, { part = c, plaza = chain[3] or "" })
				elseif site == "plazas" and c.CollisionGroup == "FootBarrier" then
					local list = plazaWalls[chain[3] or ""]
					if list == nil then
						list = {}
						plazaWalls[chain[3] or ""] = list
					end
					table.insert(list, c)
				end
				if name == "SignBoard" and site == nil and chain[2] ~= nil then
					table.insert(signBoards, { part = c, road = chain[2] })
				end
				if name == "Collider" then
					local key = if site == "pads" then "pad:" .. (chain[3] or "") else chain[2] or ""
					local list = colliders[key]
					if list == nil then
						list = {}
						colliders[key] = list
					end
					table.insert(list, c)
				end
				if g == "segments" then
					byRoad[chain[2]] = (byRoad[chain[2]] or 0) + 1
					if name == "Road" then
						local list = asphalt[chain[2]]
						if list == nil then
							list = {}
							asphalt[chain[2]] = list
						end
						table.insert(list, { wedge = cls == "WedgePart", size = c.Size, cf = c.CFrame })
					end
				elseif g == "other" then
					other[name] = (other[name] or 0) + 1
				end
			end
		elseif c:IsA("Light") or c:IsA("SurfaceGui") then
			local host = rawget(c, "_parent")
			local pos = if host and host:IsA("BasePart") then host.CFrame.Position else Vector3.zero
			if c:IsA("Light") then
				lights += 1
				addCell(cells.lights, pos.X, pos.Z)
			else
				guis += 1
				addCell(cells.guis, pos.X, pos.Z)
			end
		end
		local sub = table.clone(chain)
		table.insert(sub, name)
		walk(c, sub, p)
	end
end
walk(root, {}, false)

local function decode(map: Cells): { { number } }
	local list = {}
	for key, n in map do
		local i, k = key // 10000 - 1000, key % 10000 - 1000
		table.insert(list, { (i + 0.5) * CELL, (k + 0.5) * CELL, n })
	end
	return list
end
local function circleAt(list: { { number } }, cx: number, cz: number): number
	local s = 0
	for _, q in list do
		if (q[1] - cx) ^ 2 + (q[2] - cz) ^ 2 < RADIUS * RADIUS then
			s += q[3]
		end
	end
	return s
end
local function densest(map: Cells): (number, number, number)
	local list = decode(map)
	local best, bx, bz = 0, 0, 0
	for cx = -7168, 7168, CELL do
		for cz = -7168, 7168, CELL do
			local s = circleAt(list, cx, cz)
			if s > best then
				best, bx, bz = s, cx, cz
			end
		end
	end
	return best, bx, bz
end
local circle, circleX, circleZ = densest(cells.island)
local dressingCircle = densest(cells.dressing)
local landmarkCircle = densest(cells.landmarks)
local lightCircle = densest(cells.lights)
local guiCircle = densest(cells.guis)

-- the gate circles (1024 round each gate's spawn bays): island parts there, the dressing among them,
-- and WorldHub's own parts there
local hubPos: { any } = {}
if world then
	for _, d in world:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(hubPos, d.CFrame.Position)
		end
	end
end
local gates = {}
do
	local il, dl = decode(cells.island), decode(cells.dressing)
	for gi, gt in Island.Gates do
		local bx = gt.sign * gt.bayX
		local h = 0
		for _, p in hubPos do
			if (p.X - bx) ^ 2 + p.Z ^ 2 < RADIUS * RADIUS then
				h += 1
			end
		end
		gates[gi] = { island = circleAt(il, bx, 0), dressing = circleAt(dl, bx, 0), world = h }
	end
end

-- ---------------------------------------------------------------------------------------------
-- the left-out skirt wedges against both triangulations of the terrain cells
-- ---------------------------------------------------------------------------------------------
local colCache: { [number]: number } = {}
local function colH(i: number, k: number): number
	local key = (i + 4096) * 8192 + (k + 4096)
	local h = colCache[key]
	if h == nil then
		h = (IslandShape.sample(4 * i + 2, 4 * k + 2))
		colCache[key] = h
	end
	return h
end
-- the bilinear surface (the roads builder's model) and the lower of the two triangulations
local function ground(x: number, z: number): (number, number)
	local fx, fz = (x - 2) / 4, (z - 2) / 4
	local i, k = math.floor(fx), math.floor(fz)
	local u, v = fx - i, fz - k
	local a, b, c, d = colH(i, k), colH(i + 1, k), colH(i, k + 1), colH(i + 1, k + 1)
	local bil = (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
	-- diagonal a-d, and diagonal b-c
	local t1 = if u >= v then a + (b - a) * u + (d - b) * v else a + (c - a) * v + (d - c) * u
	local t2 = if u + v <= 1 then a + (b - a) * u + (c - a) * v else d + (c - d) * (1 - u) + (b - d) * (1 - v)
	return bil, math.min(t1, t2)
end
local worstBil, worstLow, worstAt = -math.huge, -math.huge, "-"
for _, e in dropped do
	local k = { e.cf:GetComponents() }
	local px, py, pz = k[1], k[2], k[3]
	local hx, hy, hz = e.size.X / 2, e.size.Y / 2, e.size.Z / 2
	-- the wedge's triangular side faces lie at x = +-hx; the top one is the side the X axis points up to
	local sx = if k[7] >= 0 then hx else -hx
	local function W(lx: number, ly: number, lz: number): { number }
		return {
			px + k[4] * lx + k[5] * ly + k[6] * lz,
			py + k[7] * lx + k[8] * ly + k[9] * lz,
			pz + k[10] * lx + k[11] * ly + k[12] * lz,
		}
	end
	local a, b, c = W(sx, -hy, -hz), W(sx, -hy, hz), W(sx, hy, hz)
	local n = 24
	for i = 0, n do
		for j = 0, n - i do
			local uu, vv = i / n, j / n
			local x = a[1] + (b[1] - a[1]) * uu + (c[1] - a[1]) * vv
			local y = a[2] + (b[2] - a[2]) * uu + (c[2] - a[2]) * vv
			local z = a[3] + (b[3] - a[3]) * uu + (c[3] - a[3]) * vv
			local bil, low = ground(x, z)
			worstBil = math.max(worstBil, y - bil)
			if y - low > worstLow then
				worstLow = y - low
				worstAt = ("%s at (%.1f, %.1f, %.1f)"):format(e.path, x, y, z)
			end
		end
	end
end
if #dropped > 0 then
	print(("skirt wedges left out as buried: %d; their tops lie at most %.3f above the bilinear ground and %.3f above the lower triangulation (%s)"):format(#dropped, worstBil, worstLow, worstAt))
	if worstLow > 0 then
		fail("a left-out skirt wedge rises %.3f above the lower triangulation of the terrain (%s): a gap may show", worstLow, worstAt)
	end
else
	print("skirt wedges left out as buried: 0")
end

-- ---------------------------------------------------------------------------------------------
-- folds between the asphalt parts as built
-- ---------------------------------------------------------------------------------------------
-- Each asphalt part's top face (a Part's upward face, a wedge's triangular side face that points
-- up) is a facet. Across every facet edge, at a quarter, half and three quarters of its length and
-- 0.05 out, the facet on top there (if any, of the same road) is its neighbour, and the angle
-- between their normals is the fold of the joint or crease between them. Reported per road (the
-- largest, where, and how many edges fold by more than the class fold, Island.RoadClasses); fails
-- when any fold is over FOLD_CAP times its class fold (0.03 on the ring, coast and express roads,
-- 0.05 on the mountain and basin roads; DESIGN.md "Folds as built" and the island spec, section
-- 3.7, give the measured figures and why a few places exceed the class fold).
local FOLD_CAP = 2
local RoadPath = REQ("src/shared/Island/RoadPath")
local function facetOf(part: any): any
	local k = { part.cf:GetComponents() }
	local px, py, pz = k[1], k[2], k[3]
	local hx, hy, hz = part.size.X / 2, part.size.Y / 2, part.size.Z / 2
	local function W(lx: number, ly: number, lz: number): { number }
		return {
			px + k[4] * lx + k[5] * ly + k[6] * lz,
			py + k[7] * lx + k[8] * ly + k[9] * lz,
			pz + k[10] * lx + k[11] * ly + k[12] * lz,
		}
	end
	local pts, n
	if part.wedge then
		local sx = if k[7] >= 0 then hx else -hx
		pts = { W(sx, -hy, -hz), W(sx, -hy, hz), W(sx, hy, hz) }
		local sg = if k[7] >= 0 then 1 else -1
		n = { k[4] * sg, k[7] * sg, k[10] * sg }
	else
		-- the face whose normal points most nearly up
		local best, axis, sg = -2, 1, 1
		for a = 1, 3 do
			local ny = k[6 + a]
			for _, sgn in { 1, -1 } do
				if ny * sgn > best then
					best, axis, sg = ny * sgn, a, sgn
				end
			end
		end
		local h = { hx, hy, hz }
		local function L(u: number, v: number): { number }
			local l = { 0, 0, 0 }
			l[axis] = sg * h[axis]
			local o1, o2 = axis % 3 + 1, (axis + 1) % 3 + 1
			l[o1], l[o2] = u * h[o1], v * h[o2]
			return W(l[1], l[2], l[3])
		end
		pts = { L(-1, -1), L(1, -1), L(1, 1), L(-1, 1) }
		n = { k[3 + axis] * sg, k[6 + axis] * sg, k[9 + axis] * sg }
	end
	local x0, x1, z0, z1 = math.huge, -math.huge, math.huge, -math.huge
	for _, q in pts do
		x0, x1 = math.min(x0, q[1]), math.max(x1, q[1])
		z0, z1 = math.min(z0, q[3]), math.max(z1, q[3])
	end
	return { pts = pts, n = n, x0 = x0, x1 = x1, z0 = z0, z1 = z1 }
end
-- the facet's height over (x, z) if (x, z) lies inside its plan outline (edges included), else nil
local function facetY(f: any, x: number, z: number): number?
	if x < f.x0 - 1e-6 or x > f.x1 + 1e-6 or z < f.z0 - 1e-6 or z > f.z1 + 1e-6 then
		return nil
	end
	local pts = f.pts
	local m = #pts
	local sgn = 0
	for i = 1, m do
		local a, b = pts[i], pts[i % m + 1]
		local cr = (b[1] - a[1]) * (z - a[3]) - (b[3] - a[3]) * (x - a[1])
		if math.abs(cr) > 1e-7 then
			local c = if cr > 0 then 1 else -1
			if sgn == 0 then
				sgn = c
			elseif c ~= sgn then
				return nil
			end
		end
	end
	local n, a = f.n, pts[1]
	if math.abs(n[2]) < 1e-9 then
		return nil
	end
	return a[2] - (n[1] * (x - a[1]) + n[3] * (z - a[3])) / n[2]
end
local FCELL = 8
local foldRows: { string } = {}
local foldFails = 0
local foldWorst, foldWorstAt = 0, "-"
local roadIds: { string } = {}
for id in asphalt do
	table.insert(roadIds, id)
end
table.sort(roadIds)
for _, id in roadIds do
	local path = RoadPath.get(id)
	if path == nil or path.kind ~= "paved" then
		continue
	end
	local cls = Island.RoadClasses[path.class]
	local grid: { [number]: { any } } = {}
	for _, part in asphalt[id] do
		local f = facetOf(part)
		for i = math.floor(f.x0 / FCELL), math.floor(f.x1 / FCELL) do
			for j = math.floor(f.z0 / FCELL), math.floor(f.z1 / FCELL) do
				local key = (i + 4096) * 8192 + (j + 4096)
				local list = grid[key]
				if list == nil then
					list = {}
					grid[key] = list
				end
				table.insert(list, f)
			end
		end
	end
	local function top(x: number, z: number): any
		local list = grid[(math.floor(x / FCELL) + 4096) * 8192 + (math.floor(z / FCELL) + 4096)]
		if list == nil then
			return nil
		end
		local best, by = nil, -math.huge
		for _, f in list do
			local y = facetY(f, x, z)
			if y ~= nil and y > by then
				best, by = f, y
			end
		end
		return best
	end
	local function angle(a: any, b: any): number
		local n1, n2 = a.n, b.n
		local d = n1[1] * n2[1] + n1[2] * n2[2] + n1[3] * n2[3]
		local l = math.sqrt(n1[1] ^ 2 + n1[2] ^ 2 + n1[3] ^ 2) * math.sqrt(n2[1] ^ 2 + n2[2] ^ 2 + n2[3] ^ 2)
		return math.acos(math.clamp(d / l, -1, 1))
	end
	local worst, worstAt = 0, "-"
	local over, edges = 0, 0
	for _, part in asphalt[id] do
		local f = facetOf(part)
		local pts = f.pts
		local m = #pts
		-- the centroid in plan, to step outward across each edge
		local cx, cz = 0, 0
		for _, v in pts do
			cx += v[1] / m
			cz += v[3] / m
		end
		for i = 1, m do
			local a, b = pts[i], pts[i % m + 1]
			local ex, ez = b[1] - a[1], b[3] - a[3]
			local el = math.sqrt(ex * ex + ez * ez)
			if el > 0.2 then
				local nx, nz = ez / el, -ex / el
				local mx, mz = (a[1] + b[1]) / 2, (a[3] + b[3]) / 2
				if (mx - cx) * nx + (mz - cz) * nz < 0 then
					nx, nz = -nx, -nz
				end
				local fl = 0
				for _, t in { 0.25, 0.5, 0.75 } do
					local x = a[1] + ex * t + nx * 0.05
					local z = a[3] + ez * t + nz * 0.05
					local o = top(x, z)
					if o ~= nil and o ~= f then
						fl = math.max(fl, angle(f, o))
					end
				end
				edges += 1
				if fl > cls.fold + 1e-4 then
					over += 1
				end
				if fl > worst then
					worst, worstAt = fl, ("(%.0f, %.0f)"):format(mx, mz)
				end
			end
		end
	end
	table.insert(foldRows, ("%s %.3f at %s (class %.3f; %d of %d edges over it)"):format(id, worst, worstAt, cls.fold, over, edges))
	if worst > FOLD_CAP * cls.fold then
		foldFails += 1
	end
	if worst > foldWorst then
		foldWorst, foldWorstAt = worst, ("%s at %s"):format(id, worstAt)
	end
end
print(("asphalt folds as built (largest per road): %s"):format(table.concat(foldRows, "; ")))
print(("largest asphalt fold: %.3f rad (%s)"):format(foldWorst, foldWorstAt))
if foldFails > 0 then
	fail("%d roads have an asphalt fold over %d times their class fold (listed above)", foldFails, FOLD_CAP)
end

-- ---------------------------------------------------------------------------------------------
-- direction and region signs as built: their arrows and the side of the road they stand on
-- ---------------------------------------------------------------------------------------------
-- A board's front face (its LookVector, where its SurfaceGui is) faces its reader, so the reader
-- heads -LookVector and their right is that heading x Up. A direction sign with one ahead arrow (0)
-- stands on a through road: it belongs to the nearest tee ahead of its reader, and its turn arrow
-- (90 right, -90 left) must point to the side the branch leaves on (the branch 60 in from its end,
-- from the tee point). One with two turn arrows stands on a branch by the tee it ends on: each
-- line naming one end of the through road must point the way the through road runs to it there.
-- Region signs ("Now entering") are checked for their side only. Fails on a wrong arrow, a sign
-- with no tee, and a board on the reader's left beyond SIGN_LEFT_MAX (the builder's fallback where
-- the right of travel has no clear spot; each is listed).
local SIGN_LEFT_MAX = 4
local roadDefs: { [string]: any } = {}
for _, d in IslandRoads.Roads do
	roadDefs[d.id] = d
end
local function endName(p: any, atEnd: boolean): string
	local rec = if atEnd then roadDefs[p.id].to else roadDefs[p.id].from
	if rec.kind == "pad" then
		for _, pd in Island.Pads do
			if pd.id == rec.pad then
				return pd.name
			end
		end
	end
	local x, z = RoadPath.planAt(p, if atEnd then p.length else 0)
	for _, g in Island.Gates do
		if math.abs(x - g.sign * 1540) < 120 and math.abs(z) < 120 then
			return g.name
		end
	end
	local through = RoadPath.get(rec.road)
	return if through then through.name else p.name
end
local function nearestS(p: any, x: number, z: number): number
	local best, bs = math.huge, 0
	local s = 0
	while s <= p.length do
		local px, pz = RoadPath.planAt(p, s)
		local d = (px - x) ^ 2 + (pz - z) ^ 2
		if d < best then
			best, bs = d, s
		end
		s += 4
	end
	for _ = 1, 8 do
		local px, pz, tx, tz = RoadPath.planAt(p, bs)
		bs = math.clamp(bs + (x - px) * tx + (z - pz) * tz, 0, p.length)
	end
	return bs
end
local function signLines(board: any): { { text: string, arrow: number? } }
	local out = {}
	for _, g in rawget(board, "_kids") do
		if rawget(g, "_class") == "SurfaceGui" then
			local pending: number? = nil
			for _, c in rawget(g, "_kids") do
				local cls = rawget(c, "_class")
				if cls == "Frame" then
					pending = c.Rotation
				elseif cls == "TextLabel" then
					table.insert(out, { text = c.Text, arrow = pending })
					pending = nil
				end
			end
		end
	end
	return out
end
local signCount = { through = 0, branch = 0, region = 0 }
local wrongArrows: { string } = {}
local leftBoards: { string } = {}
for _, sb in signBoards do
	local p = RoadPath.get(sb.road)
	if p == nil then
		continue
	end
	local lines = signLines(sb.part)
	local turns, aheads = 0, 0
	for _, l in lines do
		if l.arrow == 0 then
			aheads += 1
		elseif l.arrow ~= nil then
			turns += 1
		end
	end
	local kind = if turns == 1 and aheads == 1
		then "through"
		elseif turns == 2 and aheads == 0 then "branch"
		elseif #lines > 0 and lines[1].text == "Now entering" then "region"
		else nil
	if kind == nil then
		continue
	end
	signCount[kind] += 1
	local cf = sb.part.CFrame
	local pos = cf.Position
	local lv = cf.LookVector
	local hl = math.sqrt(lv.X * lv.X + lv.Z * lv.Z)
	local hx, hz = -lv.X / hl, -lv.Z / hl -- the reader's heading
	local rx, rz = -hz, hx -- heading x Up: the reader's right
	local s = nearestS(p, pos.X, pos.Z)
	local cx, cz, tx, tz = RoadPath.planAt(p, s)
	local travel = if hx * tx + hz * tz > 0 then 1 else -1
	local where = ("%s sign on %s s %.0f at (%.1f, %.1f)"):format(kind, p.id, s, pos.X, pos.Z)
	if (pos.X - cx) * rx + (pos.Z - cz) * rz < 0 then
		table.insert(leftBoards, where)
	end
	if kind == "through" then
		local best, bj = math.huge, nil
		for _, j in IslandRoads.Junctions do
			if j.kind == "tee" and j.road == p.id then
				local d = (j.s - s) * travel
				if d > 0 and d < best then
					best, bj = d, j
				end
			end
		end
		if bj == nil or best > 400 then
			table.insert(wrongArrows, where .. ": no tee ahead of its reader within 400")
			continue
		end
		local br = RoadPath.get(bj.branch) :: any
		local bx, bz = RoadPath.planAt(br, if bj.at == "end" then br.length - 60 else 60)
		local want = if (bx - bj.x) * rx + (bz - bj.z) * rz > 0 then 90 else -90
		for _, l in lines do
			if l.arrow ~= nil and l.arrow ~= 0 and l.arrow ~= want then
				table.insert(wrongArrows, ("%s: %s arrow %d, the %s leaves to the %s"):format(where, l.text, l.arrow, bj.branch, if want > 0 then "right" else "left"))
			end
		end
	elseif kind == "branch" then
		local atEnd = s > p.length / 2
		local bj = nil
		for _, j in IslandRoads.Junctions do
			if j.kind == "tee" and j.branch == p.id and (j.at == "end") == atEnd then
				bj = j
			end
		end
		if bj == nil or travel ~= (if atEnd then 1 else -1) then
			table.insert(wrongArrows, where .. ": not facing drivers coming up to a tee on its own road")
			continue
		end
		local th = RoadPath.get(bj.road) :: any
		local _, _, ttx, ttz = RoadPath.planAt(th, bj.s)
		local plusRight = ttx * rx + ttz * rz > 0
		local fwd, back = endName(th, true), endName(th, false)
		for _, l in lines do
			local want = if l.text == fwd then (if plusRight then 90 else -90) elseif l.text == back then (if plusRight then -90 else 90) else nil
			if want == nil or l.arrow ~= want then
				table.insert(wrongArrows, ("%s: %s arrow %s, want %s"):format(where, l.text, tostring(l.arrow), tostring(want)))
			end
		end
	end
end
print(("signs as built: %d through-road and %d branch direction signs, %d region signs; %d wrong arrows; %d boards on the reader's left%s"):format(
	signCount.through,
	signCount.branch,
	signCount.region,
	#wrongArrows,
	#leftBoards,
	if #leftBoards > 0 then " (" .. table.concat(leftBoards, "; ") .. ")" else ""
))
if #wrongArrows > 0 then
	fail("%d direction sign arrows point the wrong way: %s", #wrongArrows, table.concat(wrongArrows, "; "))
end
if #leftBoards > SIGN_LEFT_MAX then
	fail("%d sign boards stand on their reader's left (at most %d)", #leftBoards, SIGN_LEFT_MAX)
end

-- ---------------------------------------------------------------------------------------------
-- CarBarriers over the falls beside the roads and pads, as built
-- ---------------------------------------------------------------------------------------------
-- Every 8 studs on each side of every paved road, and every 4 along every pad edge, where the
-- ground 6 or 10 out is more than 4 under the kerb edge or further out falls by more than
-- RoadBuild.railFalls (the rail rule), a CarBarrier collider of that road or pad must stand within
-- 6 of the kerb edge (a band from the edge to 6 out, 1 to 3 over the kerb edge, inside a collider
-- grown by 0.25). Left out: lifted structures (their parapets), tee mouths and branch ends (the
-- flares, out to the branch half + 26 + 4), pad ends, the gate plazas, the landmarks rectangles'
-- pad edges and the pad mouths. Fails on any uncovered fall.
local RBc = Island.RoadBuild
local function inCollider(c: any, x: number, y: number, z: number): boolean
	local cf, sz = c.CFrame, c.Size
	local d = Vector3.new(x, y, z) - cf.Position
	local r, u, l = cf.RightVector, cf.UpVector, cf.LookVector
	return math.abs(d:Dot(r)) <= sz.X / 2 + 0.25 and math.abs(d:Dot(u)) <= sz.Y / 2 + 0.25 and math.abs(d:Dot(l)) <= sz.Z / 2 + 0.25
end
local function gridOf(list: { any }): { [number]: { any } }
	local g: { [number]: { any } } = {}
	for _, c in list do
		local p = c.CFrame.Position
		local key = (math.floor(p.X / 64) + 1000) * 10000 + (math.floor(p.Z / 64) + 1000)
		g[key] = g[key] or {}
		table.insert(g[key], c)
	end
	return g
end
local function covered(g: { [number]: { any } }, x: number, y: number, z: number): boolean
	local i0, k0 = math.floor(x / 64), math.floor(z / 64)
	for i = i0 - 1, i0 + 1 do
		for k = k0 - 1, k0 + 1 do
			for _, c in g[(i + 1000) * 10000 + (k + 1000)] or {} do
				if inCollider(c, x, y, z) then
					return true
				end
			end
		end
	end
	return false
end
-- (x, z) the centre (a pad edge point: half 0), (nx, nz) the outward unit normal; sampled as the
-- builders do, at x + n * (half + e): IslandShape.height has hairline cracks on the station lines
-- of piece ends beside a lifted span (no terrain column lies in one), which another rounding of
-- the same point can find
local function falls(x: number, z: number, half: number, nx: number, nz: number, y: number, verge: number): boolean
	for _, e in { verge, 10 } do
		if IslandShape.height(x + nx * (half + e), z + nz * (half + e)) < y - 4 then
			return true
		end
	end
	for _, d in RBc.railFalls do
		if IslandShape.height(x + nx * (half + d[1]), z + nz * (half + d[1])) < y - d[2] then
			return true
		end
	end
	return false
end
local function bandCovered(g: { [number]: { any } }, x0: number, z0: number, nx: number, nz: number, y: number): boolean
	for e = 0.5, 6, 0.5 do
		for _, dy in { 1, 2, 3 } do
			if covered(g, x0 + nx * e, y + dy, z0 + nz * e) then
				return true
			end
		end
	end
	return false
end
local uncovered: { string } = {}
local fallStations = 0
for _, p in RoadPath.all() do
	if p.kind ~= "paved" then
		continue
	end
	local g = gridOf(colliders[p.id] or {})
	local def = roadDefs[p.id]
	for _, side in { -1, 1 } do
		local s = 0
		while s <= p.length do
			local skip = false
			local st = RoadPath.structureAt(p, s)
			if st ~= nil and st.lift then
				skip = true
			end
			for _, j in IslandRoads.Junctions do
				if j.kind == "tee" then
					local br = RoadPath.get(j.branch) :: any
					local reach = br.width / 2 + br.kerb + RBc.flare + 10
					if j.road == p.id and j.side == side and math.abs(s - j.s) <= reach then
						skip = true
					end
					if j.branch == p.id and ((j.at == "end" and s > p.length - RBc.flare - 10) or (j.at == "start" and s < RBc.flare + 10)) then
						skip = true
					end
				end
			end
			if (def.from.kind == "pad" and s < 8) or (def.to.kind == "pad" and s > p.length - 8) then
				skip = true
			end
			local x, z, tx, tz = RoadPath.planAt(p, s)
			for _, gt in Island.Gates do
				if (p.id == "bayshore_w" or p.id == "bayshore_e") and math.abs(z) <= gt.halfZ + 16 and math.abs(x - gt.sign * 1540) < 200 then
					-- the side whose kerb edge points at the hub
					if -tz * side * -gt.sign > 0 then
						skip = true
					end
				end
			end
			if not skip then
				local half = RoadPath.halfAt(p, s)
				local nx, nz = -tz * side, tx * side
				local y = RoadPath.heightAt(p, s) + RoadPath.warpSlope(p, s) * side * half
				local x0, z0 = x + nx * half, z + nz * half
				if falls(x, z, half, nx, nz, y, p.verge) then
					fallStations += 1
					if not bandCovered(g, x0, z0, nx, nz, y) then
						table.insert(uncovered, ("%s s %.0f side %d (%.0f, %.0f)"):format(p.id, s, side, x0, z0))
					end
				end
			end
			s += 8
		end
	end
end
local padFalls = 0
for _, pd in Island.Pads do
	local g = gridOf(colliders["pad:" .. pd.id] or {})
	local a = math.rad(pd.rot or 0)
	local ux, uz = math.cos(a), math.sin(a)
	local vx, vz = -uz, ux
	local holes = {}
	for _, r in (Island.PadLayouts[pd.id] or {}) :: { any } do
		if r.owner == "landmarks" then
			table.insert(holes, r)
		end
	end
	local pm = {}
	for _, j in IslandRoads.Junctions do
		if j.kind == "pad" and j.pad == pd.id then
			local br = RoadPath.get(j.branch) :: any
			local bx, bz = RoadPath.planAt(br, if j.at == "end" then br.length else 0)
			local ru, rv = (bx - pd.x) * ux + (bz - pd.z) * uz, -(bx - pd.x) * uz + (bz - pd.z) * ux
			local w = if br.kind == "bridge" then (Island.BridgeDeck.slabHalf or 33) else RoadPath.halfAt(br, if j.at == "end" then br.length else 0)
			table.insert(pm, { edge = j.edge, off = if j.edge == "N" or j.edge == "S" then ru else rv, w = w })
		end
	end
	for _, e in { { "N", 0, 1 }, { "S", 0, -1 }, { "E", 1, 0 }, { "W", -1, 0 } } do
		local id, du, dv = e[1], e[2], e[3]
		local len = if du ~= 0 then pd.hz else pd.hx
		for t = -len + 2, len - 2, 4 do
			local u0 = if du ~= 0 then du * pd.hx else t
			local v0 = if du ~= 0 then t else dv * pd.hz
			local skip = false
			for _, mo in pm do
				if mo.edge == id and math.abs(t - mo.off) < mo.w + 8 then
					skip = true
				end
			end
			for _, h in holes do
				local near = (id == "N" and h.v1 >= pd.hz - 1.5) or (id == "S" and h.v0 <= -pd.hz + 1.5) or (id == "E" and h.u1 >= pd.hx - 1.5) or (id == "W" and h.u0 <= -pd.hx + 1.5)
				local lo, hi = if du ~= 0 then h.v0 else h.u0, if du ~= 0 then h.v1 else h.u1
				if near and t >= lo - 8 and t <= hi + 8 then
					skip = true
				end
			end
			if not skip then
				local x0 = pd.x + ux * u0 + vx * v0
				local z0 = pd.z + uz * u0 + vz * v0
				local nx, nz = ux * du + vx * dv, uz * du + vz * dv
				if falls(x0, z0, 0, nx, nz, pd.y, 6) then
					padFalls += 1
					if not bandCovered(g, x0, z0, nx, nz, pd.y) then
						table.insert(uncovered, ("pad %s %s edge at %.0f (%.0f, %.0f)"):format(pd.id, id, t, x0, z0))
					end
				end
			end
		end
	end
end
print(("CarBarriers over falls: %d road stations and %d pad-edge samples fall away; %d uncovered%s"):format(
	fallStations,
	padFalls,
	#uncovered,
	if #uncovered > 0 then " (" .. table.concat(uncovered, "; ", 1, math.min(#uncovered, 40)) .. ")" else ""
))
if #uncovered > 0 then
	fail("%d falls beside a road or pad edge have no CarBarrier (listed above)", #uncovered)
end

-- ---------------------------------------------------------------------------------------------
-- walkers' walls along the gate plazas' quay and end rails: the rail and its CarBarrier let
-- characters through (Services/Physics), so every stretch of rail beam must stand inside a
-- FootBarrier wall reaching from under the beam to WALL_OVER above it (past a jump), or a walker
-- steps off the quay into the channel
-- ---------------------------------------------------------------------------------------------
local WALL_OVER = 7.5
local railSamples, openRail = 0, {}
for _, r in plazaRails do
	local cf, len = r.part.CFrame, r.part.Size.Z
	local n = math.max(1, math.ceil(len / 2))
	local walls = plazaWalls[r.plaza] or {}
	for k = 0, n do
		local p = cf:PointToWorldSpace(Vector3.new(0, 0, -len / 2 + 0.05 + (len - 0.1) * k / n))
		railSamples += 1
		local inside = false
		for _, w in walls do
			local lp = w.CFrame:PointToObjectSpace(p)
			local sz = w.Size
			if math.abs(lp.X) <= sz.X / 2 and math.abs(lp.Z) <= sz.Z / 2 + 0.01 and lp.Y >= -sz.Y / 2 + 1 and lp.Y <= sz.Y / 2 - WALL_OVER then
				inside = true
				break
			end
		end
		if not inside then
			table.insert(openRail, ("%s (%.1f, %.1f, %.1f)"):format(r.plaza, p.X, p.Y, p.Z))
		end
	end
end
print(("plaza walkers' walls: %d rail beams, %d samples; %d outside a wall%s"):format(
	#plazaRails,
	railSamples,
	#openRail,
	if #openRail > 0 then " (" .. table.concat(openRail, "; ", 1, math.min(#openRail, 20)) .. ")" else ""
))
if #plazaRails == 0 then
	fail("no gate plaza rail beams found")
elseif #openRail > 0 then
	fail("%d samples of the gate plazas' rail beams have no walkers' wall (FootBarrier) round them: walkers step off into the channel", #openRail)
end

-- ---------------------------------------------------------------------------------------------
-- steps in the drivable surface as built (tools/lib/surface: the top a wheel cast meets)
-- ---------------------------------------------------------------------------------------------
-- 1. Joint lines: on every interior joint of every paved road, every 0.25 across the road (clear
-- of the asphalt and kerb edges), the surface 0.06 before and after the joint, each against
-- RoadPath.surfaceY there: the two deviations may differ by at most SURF_TOL (Roads, 0.045) plus
-- 0.005 where both sides are the same part kind, and by SURF_TOL + KERB_SINK (0.065: the kerb sits
-- 0.02 low by design) between a kerb and an asphalt or mouth strip.
-- 2. Tee mouths: every 0.25 over a square 22 out from each flared tee point, the step between two
-- neighbouring samples of the road, kerb, mouth and flare tops (less the slope coming in, and only
-- where it holds for two samples: a sliver under 0.25 wide is no step to a wheel, and a pinhole
-- under both its neighbours is left out) may be at most SURF_TOL + KERB_SINK.
local Surf = REQ("tools/lib/surface")
Surf.EPS = 1e-4 -- the seams between a triangle's two wedges are no hole to a wheel
local Roads = REQ("src/server/Island/Roads")
local SURF_TOL, KERB_SINK = 0.045, 0.02
local DRIVE = { Road = true, Kerb = true, Mouth = true, Flare = true }
local function onRoad(rec: any): boolean
	return DRIVE[rec.name] == true and Surf.drivable(rec)
end
local roadRoot = root:FindFirstChild("Roads")
-- every part a wheel cast can meet near the roads (the top one must be a road, kerb, mouth or
-- flare for a sample to count: a skirt or a wall on top is the surface's edge)
local sIdx = Surf.index(Surf.collect(roadRoot, function(d)
	return d.CanCollide and d.CanQuery and (d.CollisionGroup == nil or d.CollisionGroup == "Default")
end))
local function projectS(p: any, x: number, z: number, guess: number): number
	local s = guess
	for _ = 1, 12 do
		local px, pz, tx, tz = RoadPath.planAt(p, s)
		local ds = (x - px) * tx + (z - pz) * tz
		s = math.clamp(s + ds, 0, p.length)
		if math.abs(ds) < 1e-5 then
			break
		end
	end
	return s
end
local jointLips: { string } = {}
local jointWorst, jointSamples = { 0, "" }, 0
for _, p in RoadPath.all() do
	if p.kind ~= "paved" then
		continue
	end
	local lines = Roads.jointLines(p.id)
	local worstHere = 0
	for k = 2, #lines - 1 do
		local L = lines[k]
		local st = RoadPath.structureAt(p, L.s)
		if st ~= nil and st.lift then
			continue
		end
		local t0x, t0z, ttx, ttz = RoadPath.planAt(p, L.s)
		local half = RoadPath.halfAt(p, L.s)
		local hs = half - p.kerb
		local q = -half + 0.15
		while q <= half - 0.15 do
			if math.abs(math.abs(q) - hs) > 0.15 then
				local jx, jz
				if L.u then
					jx, jz = t0x + L.u.X * q * L.lam, t0z + L.u.Z * q * L.lam
				else
					jx, jz = t0x - ttz * q, t0z + ttx * q
				end
				local sj = projectS(p, jx, jz, L.s)
				local px, pz, tx, tz = RoadPath.planAt(p, sj)
				local qq = (jx - px) * -tz + (jz - pz) * tx
				local dev: { number } = {}
				local kind: { string } = {}
				for i, ds in { -0.06, 0.06 } do
					local s2 = sj + ds
					local x2, z2, tx2, tz2 = RoadPath.planAt(p, s2)
					x2, z2 = x2 - tz2 * qq, z2 + tx2 * qq
					local design = RoadPath.surfaceY(p, s2, qq)
					local y, rec = Surf.surface(sIdx, x2, z2, design + 0.4)
					if y ~= nil and y > design - 0.4 and onRoad(rec) then
						dev[i] = y - design
						kind[i] = rec.name
					end
				end
				if dev[1] and dev[2] then
					jointSamples += 1
					local step = math.abs(dev[2] - dev[1])
					local mixed = (kind[1] == "Kerb") ~= (kind[2] == "Kerb")
					local limit = if mixed then SURF_TOL + KERB_SINK else SURF_TOL + 0.005
					if step > worstHere then
						worstHere = step
					end
					if step > jointWorst[1] then
						jointWorst = { step, ("%s s %.1f q %.1f (%.1f, %.1f) %s to %s"):format(p.id, sj, qq, jx, jz, kind[1], kind[2]) }
					end
					if step > limit then
						table.insert(jointLips, ("%s s %.1f q %.1f (%.1f, %.1f): %.3f, %s to %s"):format(p.id, sj, qq, jx, jz, step, kind[1], kind[2]))
					end
				end
			end
			q += 0.25
		end
	end
end
print(("joint lines: %d samples; largest step %.3f at %s; %d over the limit%s"):format(
	jointSamples,
	jointWorst[1],
	jointWorst[2],
	#jointLips,
	if #jointLips > 0 then " (" .. table.concat(jointLips, "; ", 1, math.min(#jointLips, 20)) .. ")" else ""
))
if #jointLips > 0 then
	fail("%d joint samples step more than SURF_TOL (SURF_TOL + KERB_SINK beside a kerb): listed above", #jointLips)
end

local teeLips: { string } = {}
local teeWorst = { 0, "" }
local teeLargest = { 0, "-" }
local TEE_R, TEE_D, TEE_LIMIT = 22, 0.25, SURF_TOL + KERB_SINK
for _, f in RoadPath.flares() do
	local n = math.floor(2 * TEE_R / TEE_D)
	local y0 = RoadPath.surfaceY(f.road, f.s, 0)
	local H: { { any } } = {}
	local Nm: { { string } } = {}
	for i = 0, n do
		H[i], Nm[i] = {}, {}
		for k = 0, n do
			local x, z = f.x - TEE_R + i * TEE_D, f.z - TEE_R + k * TEE_D
			local y, rec = Surf.surface(sIdx, x, z, y0 + 3)
			H[i][k] = if y ~= nil and y > y0 - 6 and onRoad(rec) then y else false
			Nm[i][k] = if rec then rec.name else ""
		end
	end
	-- pinholes and slivers: one sample off both its neighbours on a line, which agree with each
	-- other (a cast slipping through a crack where parts meet, or onto a seam's sliver under 0.25
	-- wide: no step to a wheel, which spans it); left out
	local PIN = 0.03
	local pins = {}
	for i = 1, n - 1 do
		for k = 1, n - 1 do
			local h = H[i][k]
			if h then
				for _, d in { { 1, 0 }, { 0, 1 } } do
					local l, r = H[i - d[1]][k - d[2]], H[i + d[1]][k + d[2]]
					if l and r and math.abs(l - r) < PIN and math.abs((l + r) / 2 - h) > PIN then
						table.insert(pins, { i, k })
						break
					end
				end
			end
		end
	end
	for _, pk in pins do
		H[pk[1]][pk[2]] = false
	end
	local worst, wAt, count = 0, "", 0
	for i = 1, n - 2 do
		for k = 1, n - 2 do
			local h = H[i][k]
			if h then
				for _, d in { { 1, 0 }, { 0, 1 } } do
					local a = H[i - d[1]][k - d[2]]
					local b = H[i + d[1]][k + d[2]]
					local c = H[i + 2 * d[1]][k + 2 * d[2]]
					if a and b and c then
						-- off the slope coming in, at the next sample and still at the one after
						local slope = h - a
						local step = (b - h) - slope
						local held = (c - h) - 2 * slope
						if step * held > 0 then
							step = if math.abs(held) < math.abs(step) then held else step
							if math.abs(step) > teeLargest[1] then
								teeLargest = { math.abs(step), ("%s to %s (%.2f, %.2f)"):format(f.road.id, f.branch.id, f.x - TEE_R + i * TEE_D, f.z - TEE_R + k * TEE_D) }
							end
						end
						if math.abs(step) > TEE_LIMIT and math.abs(held) > TEE_LIMIT and step * held > 0 then
							count += 1
							if math.abs(step) > worst then
								worst = math.abs(step)
								wAt = ("(%.2f, %.2f) %s to %s %+.3f"):format(f.x - TEE_R + i * TEE_D, f.z - TEE_R + k * TEE_D, Nm[i][k], Nm[i + d[1]][k + d[2]], step)
							end
						end
					end
				end
			end
		end
	end
	if worst > teeWorst[1] then
		teeWorst = { worst, ("%s to %s %s"):format(f.road.id, f.branch.id, wAt) }
	end
	if count > 0 then
		table.insert(teeLips, ("%s to %s side %+d: %d over, worst %s"):format(f.road.id, f.branch.id, f.side, count, wAt))
	end
end
print(("tee mouths: %d tees; largest step %.3f at %s; %d tees with steps over %.3f%s"):format(
	#RoadPath.flares(),
	teeLargest[1],
	teeLargest[2],
	#teeLips,
	TEE_LIMIT,
	if #teeLips > 0 then " (" .. table.concat(teeLips, "; ") .. ")" else ""
))
if #teeLips > 0 then
	fail("%d tee mouths have steps over SURF_TOL + KERB_SINK: listed above", #teeLips)
end

-- 3. Deck ends: at both ends of every viaduct and the arch, on both sides, lines along the road
-- every 0.25 across from the deck's asphalt edge (a viaduct's: the approach kerb runs into it)
-- out to 4.4 past the kerb edge (inside the guard rail's line), each from 40 before the abutment
-- line to 6 onto the deck: where the first thing a car collides with (Default or CarBarrier) stands
-- 0.5 to 2 over the road's plane. Each line one 0.25 further out must meet it at least 0.25
-- earlier (a face at 45 degrees to the lane or gentler, like the rail's turn in): fails on a face
-- square to the lane, like a parapet or pylon end with no rail turned in ahead of it.
local cIdx = Surf.index(Surf.collect(root, function(d)
	return d.CanCollide and (d.CollisionGroup == nil or d.CollisionGroup == "Default" or d.CollisionGroup == "CarBarrier")
end))
local blocks = function(_: any): boolean
	return true
end
local blunt: { string } = {}
local endSides, endLines = 0, 0
for _, p in RoadPath.all() do
	for _, st in p.structures do
		if st.kind ~= "viaduct" and st.kind ~= "arch" then
			continue
		end
		for _, e in { { st.s0, -1 }, { st.s1, 1 } } do
			local se, dir = e[1], e[2]
			for _, side in { -1, 1 } do
				endSides += 1
				local half = RoadPath.halfAt(p, se)
				local qa = if st.kind == "viaduct" then half - p.kerb else half
				local onset: { number | false } = {}
				local qs: { number } = {}
				local q = qa + 0.1
				while q <= half + 4.4 do
					table.insert(qs, q)
					local function blocked(d: number): boolean
						local s = se + dir * d
						if s < 0 or s > p.length then
							return false
						end
						local px, pz, tx, tz = RoadPath.planAt(p, s)
						local x, z = px - tz * side * q, pz + tx * side * q
						local y = RoadPath.surfaceY(p, s, side * math.min(q, half))
						return #Surf.column(cIdx, x, z, y + 0.5, y + 2, blocks) > 0
					end
					-- every 0.5, then the last 0.5 again every 0.01 (nothing here is thinner than 0.3)
					local hit: number | false = false
					local d = 40
					while d >= -6 do
						if blocked(d) then
							hit = d
							local g = math.min(d + 0.5, 40)
							while g >= d do
								if blocked(g) then
									hit = g
									break
								end
								g -= 0.01
							end
							break
						end
						d -= 0.5
					end
					table.insert(onset, hit)
					endLines += 1
					q += 0.25
				end
				local worst, wq = math.huge, 0
				for i = 1, #qs - 1 do
					local a, b = onset[i], onset[i + 1]
					if a and b and (a :: number) < 39.95 then
						local g = ((b :: number) - (a :: number)) / (qs[i + 1] - qs[i])
						if g < worst then
							worst, wq = g, qs[i]
						end
					end
				end
				if worst < 1 then
					table.insert(blunt, ("%s %s %s side %+d: lines %.2f and %.2f past the centre meet it %.2f and %.2f before the line"):format(
						p.id, st.name or st.kind, if dir < 0 then "start" else "end", side, wq, wq + 0.25,
						(onset[table.find(qs, wq) :: number] :: number), (onset[(table.find(qs, wq) :: number) + 1] :: number)))
				end
			end
		end
	end
end
print(("deck ends: %d end-sides, %d lines; %d square to the lane%s"):format(
	endSides,
	endLines,
	#blunt,
	if #blunt > 0 then " (" .. table.concat(blunt, "; ") .. ")" else ""
))
if #blunt > 0 then
	fail("%d viaduct or arch end-sides stand square to the kerb lane or the verge: listed above", #blunt)
end

-- 4. Another road's abutments: no Abutment part (a viaduct's or the arch's footing and wing walls)
-- of one road stands 0.4 to 5 over the ground within 8 past the kerb edge of another (its run-off),
-- every 1 along every paved road off its bridges.
local aIdx = Surf.index(Surf.collect(roadRoot, function(d)
	return d.Name == "Abutment" and d.CanCollide
end))
local function roadOf(rec: any): string
	local m = rec.part
	while m.Parent and m.Parent ~= roadRoot do
		m = m.Parent
	end
	return m.Name
end
local strayAbut: { string } = {}
local strayAt: { [string]: boolean } = {}
for _, p in RoadPath.all() do
	if p.kind ~= "paved" then
		continue
	end
	local s = 0
	while s <= p.length do
		local st = RoadPath.structureAt(p, s)
		if st == nil or not st.lift then
			local px, pz, tx, tz = RoadPath.planAt(p, s)
			local half = RoadPath.halfAt(p, s)
			for _, side in { -1, 1 } do
				local q = half + 0.25
				while q <= half + 8 do
					local x, z = px - tz * side * q, pz + tx * side * q
					local here = Surf.column(aIdx, x, z, -math.huge, math.huge)
					local g = if #here > 0 then IslandShape.height(x, z) else 0
					for _, hit in here do
						if hit.hi < g + 0.4 or hit.lo > g + 5 then
							continue
						end
						local owner = roadOf(hit.rec)
						if owner ~= p.id then
							local key = p.id .. hit.rec.part:GetFullName()
							if not strayAt[key] then
								strayAt[key] = true
								table.insert(strayAbut, ("%s's %s at %s s %.0f side %+d, %.2f past the kerb edge (%.1f, %.1f), %.2f over the ground"):format(owner, hit.rec.name, p.id, s, side, q - half, x, z, hit.hi - g))
							end
						end
					end
					q += 0.5
				end
			end
		end
		s += 1
	end
end
print(("abutments in another road's run-off: %d%s"):format(#strayAbut, if #strayAbut > 0 then " (" .. table.concat(strayAbut, "; ") .. ")" else ""))
if #strayAbut > 0 then
	fail("%d abutment parts stand in another road's run-off: listed above", #strayAbut)
end

-- 5. Trail mouths: a trail's mouth is terrain, which cannot step at the through road's kerb line
-- (the ground under the road lies PAD_UNDER under its top). Across the trail's whole width, every
-- 0.05 from 0.3 inside the kerb edge out 4.5 (where the voxels blend), the top a wheel cast meets
-- among the parts must exist and lie from TRAIL_UNDER under to SURF_TOL over the line from the
-- kerb's top to the trail's ground TRAIL_OUT out (the apron sinks under the trail's ground as it
-- reaches it), with no step over TrackEdge.MAX_STEP between samples.
local MAX_STEP = REQ("src/server/Build/TrackEdge").MAX_STEP
local TRAIL_OUT, TRAIL_UNDER = 6, 0.2
local trailBad: { string } = {}
local trailLines = 0
for _, j in IslandRoads.Junctions do
	local branch = RoadPath.get(j.branch)
	if j.kind ~= "tee" or branch == nil or branch.kind ~= "trail" then
		continue
	end
	local through = RoadPath.get(j.road) :: any
	local hb = branch.width / 2 + branch.kerb
	local half = RoadPath.halfAt(through, j.s)
	-- the mouth along the kerb: the trail's end edge corners, projected (as Roads does)
	local bx, bz, btx, btz = RoadPath.planAt(branch, if j.at == "end" then branch.length else 0)
	local lo = projectS(through, bx - btz * hb, bz + btx * hb, j.s)
	local hi = projectS(through, bx + btz * hb, bz - btx * hb, j.s)
	lo, hi = math.min(lo, hi), math.max(lo, hi)
	local s = lo + 0.5
	while s <= hi - 0.5 do
		trailLines += 1
		local px, pz, tx, tz = RoadPath.planAt(through, s)
		local sd = j.side
		local function point(q: number): (number, number)
			return px - tz * sd * q, pz + tx * sd * q
		end
		local kx, kz = point(half - 0.3)
		local kerbTop = Surf.surface(sIdx, kx, kz, RoadPath.surfaceY(through, s, sd * half) + 0.4)
		local ox, oz = point(half + TRAIL_OUT)
		local outY = IslandShape.height(ox, oz)
		local prev: number? = nil
		local bad: string? = nil
		local q = half - 0.3
		while q <= half + 4.5 do
			local x, z = point(q)
			local line = if q <= half or kerbTop == nil then kerbTop else (kerbTop :: number) + (outY - (kerbTop :: number)) * (q - half) / TRAIL_OUT
			local y, rec = Surf.surface(sIdx, x, z, (line or outY) + 0.4)
			if y == nil or line == nil then
				bad = ("no part surface %.2f past the kerb edge"):format(q - half)
				break
			end
			if y - line > SURF_TOL or line - y > TRAIL_UNDER then
				bad = ("%.2f past the kerb edge the top (%s) lies %.3f off the line from the kerb's top to the trail"):format(q - half, rec.name, y - line)
				break
			end
			if prev ~= nil and math.abs(y - (prev :: number)) > MAX_STEP then
				bad = ("a %.3f step %.2f past the kerb edge"):format(y - (prev :: number), q - half)
				break
			end
			prev = y
			q += 0.05
		end
		if bad ~= nil then
			table.insert(trailBad, ("%s on %s at s %.1f: %s"):format(branch.id, through.id, s, bad :: string))
		end
		s += 1
	end
end
print(("trail mouths: %d lines; %d bad%s"):format(trailLines, #trailBad, if #trailBad > 0 then " (" .. table.concat(trailBad, "; ", 1, math.min(#trailBad, 12)) .. ")" else ""))
if #trailBad > 0 then
	fail("%d lines across trail mouths dip or step at the kerb: listed above", #trailBad)
end

-- 6. Barriers by trail mouths: no CarBarrier corner (any part in the CarBarrier group, a rail's or a
-- parapet's, every corner of its box) off the through road's asphalt stands within the trail's
-- half + verge + TRAIL_ROOM of the trail's centreline over the trail's first TRAIL_NEAR from its
-- mouth, from 1 under to 6 over the trail there: a kart cutting in early or running the trail's
-- edge must not meet the back or the end of a rail in the trail's verge (2026-12-02: rails stopped
-- 2 short of the Lava Track's edge at Ember Basin Road, their ends 12.3 to 13.1 from its centre).
local TRAIL_ROOM, TRAIL_NEAR = 2, 40
local bRecs = Surf.collect(roadRoot, function(d)
	return d.CollisionGroup == "CarBarrier" and d.CanCollide
end)
local barrierBad: { string } = {}
local barrierMouths, barrierCorners = 0, 0
for _, j in IslandRoads.Junctions do
	local branch = RoadPath.get(j.branch) :: any
	if j.kind ~= "tee" or branch == nil or branch.kind ~= "trail" then
		continue
	end
	barrierMouths += 1
	local through = RoadPath.get(j.road) :: any
	local sEnd = if j.at == "end" then branch.length else 0
	local bdir = if j.at == "end" then -1 else 1 -- along the trail away from the mouth
	local ex, ez = RoadPath.planAt(branch, sEnd)
	local worst: { any }? = nil
	for _, rec in bRecs do
		if (rec.px - ex) ^ 2 + (rec.pz - ez) ^ 2 > (TRAIL_NEAR + 60) ^ 2 then
			continue
		end
		local R = rec.r
		for _, sx in { -1, 1 } do
			for _, sy in { -1, 1 } do
				for _, sz in { -1, 1 } do
					local lx, ly, lz = sx * rec.hx, sy * rec.hy, sz * rec.hz
					local x = rec.px + R[1] * lx + R[2] * ly + R[3] * lz
					local y = rec.py + R[4] * lx + R[5] * ly + R[6] * lz
					local z = rec.pz + R[7] * lx + R[8] * ly + R[9] * lz
					-- over the through road's asphalt (its own parapets, its far side): not in the trail's way
					local ts = projectS(through, x, z, j.s)
					local tx0, tz0, ttx, ttz = RoadPath.planAt(through, ts)
					if math.abs(-(x - tx0) * ttz + (z - tz0) * ttx) < RoadPath.halfAt(through, ts) then
						continue
					end
					barrierCorners += 1
					-- the nearest point of the trail's centreline over its first TRAIL_NEAR, every 0.5
					local best, bs = math.huge, sEnd
					local d = 0
					while d <= TRAIL_NEAR do
						local s = sEnd + bdir * d
						local bx, bz = RoadPath.planAt(branch, s)
						local dd = (x - bx) ^ 2 + (z - bz) ^ 2
						if dd < best then
							best, bs = dd, s
						end
						d += 0.5
					end
					best = math.sqrt(best)
					local by = RoadPath.heightAt(branch, bs)
					local limit = RoadPath.halfAt(branch, bs) + branch.verge + TRAIL_ROOM
					if best < limit and y > by - 1 and y < by + 6 and (worst == nil or best < (worst :: { any })[1]) then
						worst = {
							best,
							("%s %s at (%.1f, %.1f), %.2f from %s's centre (limit %.2f)"):format(
								rec.part.Parent and rec.part.Parent.Name or "?",
								rec.name,
								x,
								z,
								best,
								branch.id,
								limit
							),
						}
					end
				end
			end
		end
	end
	if worst ~= nil then
		table.insert(barrierBad, ("%s mouth on %s: %s"):format(branch.id, through.id, (worst :: { any })[2]))
	end
end
print(("barriers by trail mouths: %d mouths, %d corners off the asphalt; %d too close%s"):format(
	barrierMouths,
	barrierCorners,
	#barrierBad,
	if #barrierBad > 0 then " (" .. table.concat(barrierBad, "; ") .. ")" else ""
))
if #barrierBad > 0 then
	fail("%d trail mouths have a CarBarrier in the trail's verge: listed above", #barrierBad)
end

-- ---------------------------------------------------------------------------------------------
-- report and budgets
-- ---------------------------------------------------------------------------------------------
local function sorted(t: { [string]: number }): string
	local keys = {}
	for k in t do
		table.insert(keys, k)
	end
	table.sort(keys)
	local s = {}
	for _, k in keys do
		table.insert(s, ("%s %d"):format(k, t[k]))
	end
	return table.concat(s, ", ")
end
print(("parts: %d (cap %d): %s"):format(total, B.parts, sorted(builders)))
print(("  roads by group: %s"):format(sorted(roadGroups)))
print(("  road parts outside the groups: %s"):format(sorted(other)))
print(("  segment parts by road: %s"):format(sorted(byRoad)))
print(("  bridges by model: %s"):format(sorted(byBridge)))
print(("  Persistent %d (cap %d), dressing %d (cap %d), other landmark parts %d"):format(persistent, B.persistentParts, dressing, B.dressingParts, landmarks))
print(("densest 1024-stud circle: %d island parts at (%d, %d) + Persistent %d = %d (cap %d); dressing %d (cap %d); landmarks %d"):format(
	circle,
	circleX,
	circleZ,
	persistent,
	circle + persistent,
	B.partsPerCircle,
	dressingCircle,
	B.dressingPerCircle,
	landmarkCircle
))
for gi, g in gates do
	print(("gate circle %s: island %d (dressing %d) + Persistent %d + hub %d = %d (cap %d)"):format(
		Island.Gates[gi].name,
		g.island,
		g.dressing,
		persistent,
		g.world,
		g.island + persistent + g.world,
		B.partsPerCircle
	))
	if g.island + persistent + g.world > B.partsPerCircle then
		fail("parts in the %s circle: %d > %d", Island.Gates[gi].name, g.island + persistent + g.world, B.partsPerCircle)
	end
end
print(("lights %d (cap %d), densest circle %d (cap %d); SurfaceGuis %d (cap %d), densest circle %d (cap %d)"):format(lights, B.lights, lightCircle, B.lightsPerCircle, guis, B.surfaceGuis, guiCircle, B.surfaceGuisPerCircle))

local function over(what: string, n: number, cap: number)
	if n > cap then
		fail("%s: %d > %d", what, n, cap)
	end
end
over("island parts", total, B.parts)
if total <= B.parts and total > B.parts - CAL.margin then
	fail("island parts: %d is within %d of the cap %d (CAL.margin): make room before adding more", total, CAL.margin, B.parts)
end
over("parts per circle", circle + persistent, B.partsPerCircle)
over("Persistent parts", persistent, B.persistentParts)
over("dressing parts", dressing, B.dressingParts)
over("dressing in one circle", dressingCircle, B.dressingPerCircle)
over("lights", lights, B.lights)
over("lights in one circle", lightCircle, B.lightsPerCircle)
over("SurfaceGuis", guis, B.surfaceGuis)
over("SurfaceGuis in one circle", guiCircle, B.surfaceGuisPerCircle)

-- ---------------------------------------------------------------------------------------------
-- against the calibration
-- ---------------------------------------------------------------------------------------------
local measured = {
	total = total,
	circle = circle,
	circleX = circleX,
	circleZ = circleZ,
	gates = { gates[1].island, gates[2].island },
	by = {
		roads = builders.Roads or 0,
		bridges = builders.Bridges or 0,
		landmarks = builders.Landmarks or 0,
		silhouettes = builders.Silhouettes or 0,
		segments = roadGroups.segments or 0,
		walls = roadGroups.walls or 0,
		pads = roadGroups.pads or 0,
		plazas = roadGroups.plazas or 0,
		footbridges = roadGroups.footbridges or 0,
		flares = roadGroups.flares or 0,
		armour = roadGroups.armour or 0,
		other = roadGroups.other or 0,
		dressing = dressing,
	},
	roads = byRoad,
	bridges = {} :: { [string]: number },
}
for name, n in byBridge do
	local id = name
	for cid in CAL.bridge do
		if string.sub(string.lower(name), 1, #cid) == cid then
			id = cid
		end
	end
	measured.bridges[id] = (measured.bridges[id] or 0) + n
end
local M = CAL.measured
local drift: { string } = {}
local function same(what: string, now: number, cal: number)
	if now ~= cal then
		table.insert(drift, ("%s %d (CAL %d)"):format(what, now, cal))
	end
end
same("total", measured.total, M.total)
same("circle", measured.circle, M.circle)
for gi = 1, 2 do
	same(Island.Gates[gi].name .. " circle", measured.gates[gi], M.gates[gi])
	same(Island.Gates[gi].name .. " dressing", gates[gi].dressing, CAL.gates[gi].dressing)
	same(Island.Gates[gi].name .. " hub", gates[gi].world, CAL.gates[gi].world)
end
local function sameAll(what: string, now: { [string]: number }, cal: { [string]: number })
	for k, v in now do
		same(what .. " " .. k, v, cal[k] or 0)
	end
	for k, v in cal do
		if now[k] == nil then
			same(what .. " " .. k, 0, v)
		end
	end
end
sameAll("parts", measured.by, M.by)
sameAll("segment parts", measured.roads, M.roads)
sameAll("bridge parts", measured.bridges, M.bridges)
same("signs", roadGroups.signs or 0, CAL.signs)
same("landmarks", landmarks, CAL.landmarks)
same("Persistent", persistent, CAL.silhouettes)
same("densest dressing circle", dressingCircle, CAL.dressingCircle)
same("densest landmark circle", landmarkCircle, CAL.landmarkCircle)
if #drift > 0 then
	fail("the build differs from tools/lib/island_cal.luau: %s. Refit the scales and update CAL (block below)", table.concat(drift, "; "))
	print("CAL.measured from this build:")
	print(("	measured = { total = %d, circle = %d, circleX = %d, circleZ = %d, gates = { %d, %d },"):format(measured.total, measured.circle, measured.circleX, measured.circleZ, measured.gates[1], measured.gates[2]))
	local function luaTable(t: { [string]: number }): string
		local keys = {}
		for k in t do
			table.insert(keys, k)
		end
		table.sort(keys)
		local s = {}
		for _, k in keys do
			table.insert(s, ("%s = %d"):format(k, t[k]))
		end
		return "{ " .. table.concat(s, ", ") .. " }"
	end
	print("		by = " .. luaTable(measured.by) .. ",")
	print("		roads = " .. luaTable(measured.roads) .. ",")
	print("		bridges = " .. luaTable(measured.bridges) .. ",")
	print("	},")
	print(("	signs %d, landmarks %d, silhouettes %d, dressingCircle %d, landmarkCircle %d, gates { dressing %d, world %d } { dressing %d, world %d }"):format(
		roadGroups.signs or 0,
		landmarks,
		persistent,
		dressingCircle,
		landmarkCircle,
		gates[1].dressing,
		gates[1].world,
		gates[2].dressing,
		gates[2].world
	))
else
	print("matches tools/lib/island_cal.luau (CAL.measured)")
end

if #failures > 0 then
	for _, f in failures do
		print("FAIL " .. f)
	end
	error(("island measurement: %d failures"):format(#failures), 0)
end
print("island measurement passed")
