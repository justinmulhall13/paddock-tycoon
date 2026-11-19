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
--     triangulations of the 4-stud column heights bracket the bilinear surface).
-- Fails (exit status 1) when a count is over its Island.Budget cap, when the part total comes within
-- CAL.margin of the cap, when a left-out skirt wedge rises above the lower triangulation, or when
-- any count differs from CAL.measured: a builder or Config/Island change moved it. Then refit the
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
for _, n in { "Road", "Kerb", "Skirt", "Line", "RailPost", "Rail", "Collider", "Chevron", "ChevronBar", "Parapet", "Girder", "Pier", "Abutment" } do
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
