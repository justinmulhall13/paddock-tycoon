--!strict
-- The shared world: the island with the two promenades in front of the plot rows, the central
-- Grand Prix circuit between them (Build/Circuit), the south viewing terrace behind the grid, the
-- infield plaza reached over the two footbridges (the hub: the spawn and race lobby on its RACE
-- LOBBY pad, the trophy monument, the leaderboards, the Robux showroom, the daily-reward kiosk),
-- quay walls round the island and the sea. Deterministic; rebuilt at server start.
--
-- World frame: promenades along X at |z| 380..430 in front of the plot fences, circuit zone
-- |x| <= 960, |z| <= 375, plaza at x -130..130, z -90..90 in the infield. North plots face -Z
-- (yaw 0), south plots +Z (yaw 180). Plot ground top y = 0.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local World = require(Shared.Config.World)
local Circuit = require(Shared.Config.Circuit)
local Teams = require(Shared.Config.Teams)
local Palette = require(script.Parent.Palette)
local Decor = require(script.Parent.Decor)
local Breakable = require(script.Parent.Breakable)
local Breakables = require(Shared.Config.Breakables)
local Season = require(Shared.Config.Season)
local CircuitBuild = require(script.Parent.Circuit)

local WorldHub = {}

local ROW_EDGE = World.ROW_EDGE -- 430: plot fences
local PROM_IN = World.PROMENADE_INNER -- 380: circuit side of the promenades
local ISLAND_X = World.ISLAND_X -- 1040
local ISLAND_Z = World.ISLAND_Z -- 932
local PLAZA_X = Circuit.Plaza.x1 -- 130
local PLAZA_Z = Circuit.Plaza.z1 -- 90
local WALK_Y = 0.3 -- promenade paving top (level with the circuit turf)
local PY = 0.5 -- infield plaza paving top
local PATH_Y = 0.4 -- infield footpaths
local LAWN_Y = -0.2 -- the island lawn's top (the quay strips beside the outer paddocks)
WorldHub.WATER_Y = -3
WorldHub.ISLAND_X = ISLAND_X
WorldHub.ISLAND_Z = ISLAND_Z

local SMOOTH = Enum.Material.SmoothPlastic
local PAVER = Color3.fromRGB(172, 164, 152)
local PLAZA_STONE = Color3.fromRGB(198, 192, 182)
local STONE_DARK = Color3.fromRGB(150, 146, 140)
local GOLD = Color3.fromRGB(222, 182, 64)
local WHITE = Color3.fromRGB(240, 240, 238)
local INK = Color3.fromRGB(24, 26, 30)
local STEEL = Color3.fromRGB(46, 48, 54)
local CYAN = Color3.fromRGB(0, 170, 255)

local function P(parent: Instance, size: Vector3, cf: CFrame, props: Geometry.PartProps): Part
	return Geometry.part(parent, size, cf, props)
end

local function vcyl(parent: Instance, h: number, d: number, pos: Vector3, props: Geometry.PartProps): Part
	return Geometry.cylinder(parent, h, d, CFrame.new(pos) * CFrame.Angles(0, 0, math.rad(90)), props)
end

local function nightLight(class: string, parent: Instance, props: { [string]: any }): Light
	local l = Instance.new(class) :: Light
	l.Name = "NightLight"
	l.Shadows = false
	for k, v in props do
		(l :: any)[k] = v
	end
	l.Parent = parent
	CollectionService:AddTag(l, "NightLight")
	return l
end

-- Owner-door x positions on each promenade (north doors on the north promenade only). South
-- plots are yawed 180, mirroring the plot-local door x.
local DOORS: { [number]: { number } } = { [1] = {}, [-1] = {} }
for _, s in World.Plots do
	local north = s.yaw == 0
	table.insert(DOORS[if north then 1 else -1], s.x + (if north then World.DOOR_LOCAL_X else -World.DOOR_LOCAL_X))
end

-- Footbridge x per promenade side (the low wall opens for the stairs there).
local BRIDGE_X: { [number]: { number } } = { [1] = {}, [-1] = {} }
for _, b in Circuit.Bridges do
	table.insert(BRIDGE_X[if b.footOut > 0 then 1 else -1], b.x)
end

local function near(list: { number }, x: number, pad: number): boolean
	for _, v in list do
		if math.abs(x - v) < pad then
			return true
		end
	end
	return false
end

-- ─────────────────────────────── ground and quay ───────────────────────────────
local function ground(m: Model)
	-- lawn under everything (top -0.2, below the plot slabs, promenades and the circuit turf);
	-- runs 1 stud into the quay walls; split at x = 10 so the seam never lines up with the quay
	-- seam at x = 0
	for _, sx in { -1, 1 } do
		local a, b = if sx < 0 then -ISLAND_X - 1 else 10, if sx < 0 then 10 else ISLAND_X + 1
		P(m, Vector3.new(b - a, 4, 2 * ISLAND_Z + 2), CFrame.new((a + b) / 2, -2.2, 0), {
			Color = Palette.GrassDark,
			Material = Enum.Material.Grass,
			Name = "IslandLawn",
		})
	end
	-- quay: white cap on a stone wall down to the sea bed (-15)
	local cap = { Color = WHITE, Material = Enum.Material.Limestone, Name = "QuayCap" }
	local face = { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "QuayWall" }
	local function quay(cx: number, cz: number, lx: number, lz: number)
		P(m, Vector3.new(lx, 1, lz), CFrame.new(cx, -0.5, cz), cap)
		P(m, Vector3.new(lx, 14, lz), CFrame.new(cx, -8, cz), face)
	end
	for _, sz in { -1, 1 } do
		for _, sx in { -1, 1 } do
			quay(sx * (ISLAND_X + 2) / 2, sz * (ISLAND_Z + 1), ISLAND_X + 2, 2)
		end
	end
	for _, sx in { -1, 1 } do
		quay(sx * (ISLAND_X + 1), 0, 2, 2 * ISLAND_Z)
		-- bollards on the east/west quays beside the plots (the plot harbours carry their own)
		for z = -ISLAND_Z + 30, ISLAND_Z - 30, 40 do
			if math.abs(z) > ROW_EDGE + 4 then
				vcyl(m, 1.2, 1.3, Vector3.new(sx * (ISLAND_X + 1.2), 0.6, z), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "Bollard" })
			end
		end
	end
end

-- ─────────────────────────────── street furniture ───────────────────────────────
local function palm(m: Model, base: Vector3, rng: Random)
	local h = rng:NextNumber(17, 23)
	local lean = rng:NextNumber(0.04, 0.12)
	local yaw0 = rng:NextNumber(0, math.pi * 2)
	local dir = Vector3.new(math.cos(yaw0), 0, math.sin(yaw0))
	local trunk = { Color = Color3.fromRGB(140, 110, 80), Material = Enum.Material.Wood, Name = "PalmTrunk" }
	local prev = base - Vector3.new(0, 0.3, 0)
	for k = 1, 5 do
		local t = k / 5
		local p = base + Vector3.new(0, h * t, 0) + dir * (lean * h * t * t)
		local len = (p - prev).Magnitude
		-- each segment slightly thinner than the last so the overlaps never share a surface
		Geometry.cylinder(m, len + 0.4, 1.5 - 0.12 * k, CFrame.lookAt((prev + p) / 2, p) * CFrame.Angles(0, math.rad(90), 0), trunk)
		prev = p
	end
	local top = prev
	-- crown hides where the frond roots overlap
	Geometry.ball(m, 2.2, CFrame.new(top), { Color = Color3.fromRGB(96, 104, 52), Material = Enum.Material.Grass, Name = "PalmCrown" })
	local leaf = { Color = Color3.fromRGB(60, 128, 58), Material = Enum.Material.Grass, Name = "PalmFrond" }
	for k = 0, 7 do
		local yaw = (k / 8) * math.pi * 2 + rng:NextNumber(-0.15, 0.15)
		local out = Vector3.new(math.cos(yaw), 0, math.sin(yaw))
		local rise = rng:NextNumber(0.4, 1.2)
		local p1 = top + out * 3.2 + Vector3.new(0, rise, 0)
		local p2 = p1 + out * 3.6 + Vector3.new(0, -2.2, 0)
		local side = out:Cross(Vector3.yAxis)
		local root = top + out * 0.5 -- opposite fronds never overlap; the crown covers the gap
		P(m, Vector3.new(1.6, 0.15, (p1 - root).Magnitude + 0.3), CFrame.lookAt((root + p1) / 2, p1, side:Cross(p1 - root).Unit), leaf)
		P(m, Vector3.new(1.1, 0.14, (p2 - p1).Magnitude + 0.3), CFrame.lookAt((p1 + p2) / 2, p2, side:Cross(p2 - p1).Unit), leaf)
	end
	for k = 0, 2 do
		local a = k * 2.1
		Geometry.ball(m, 0.9, CFrame.new(top + Vector3.new(math.cos(a) * 0.75, -0.6, math.sin(a) * 0.75)), {
			Color = Color3.fromRGB(110, 80, 40),
			Material = SMOOTH,
			Name = "Coconut",
		})
	end
end

local function lamp(parent: Model, base: Vector3, facing: Vector3, team: Teams.Team?)
	local cf = CFrame.lookAt(base, base + facing)
	-- breakable: snaps over its base block and topples (Config/Breakables)
	local m = Breakable.new(parent, "Lamp", cf)
	local steel = { Color = STEEL, Material = Enum.Material.Metal, Name = "LampPole" }
	Breakable.stay(P(m, Vector3.new(1.4, 0.6, 1.4), cf * CFrame.new(0, 0.3, 0), { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "LampBase" }))
	Breakable.pole(Geometry.cylinder(m, 13.1, 0.5, cf * CFrame.new(0, 6.85, 0) * CFrame.Angles(0, 0, math.rad(90)), steel)) -- foot buried in the base
	P(m, Vector3.new(0.35, 0.35, 3.2), cf * CFrame.new(0, 13.2, -1.6), steel)
	P(m, Vector3.new(1.4, 0.5, 2.4), cf * CFrame.new(0, 13.2, -3.6), steel)
	local bulb = P(m, Vector3.new(1.1, 0.2, 2), cf * CFrame.new(0, 12.85, -3.6), {
		Color = Color3.fromRGB(255, 236, 200),
		Material = Enum.Material.Neon,
		CastShadow = false,
		Name = "LampBulb",
	})
	CollectionService:AddTag(bulb, "NightNeon")
	nightLight("SpotLight", bulb, { Face = Enum.NormalId.Bottom, Angle = 120, Range = 32, Brightness = 2, Color = Color3.fromRGB(255, 228, 190) })
	if team then
		-- team banner on two brackets, hanging on the arm side of the pole
		local banner = P(m, Vector3.new(0.12, 5, 2.6), cf * CFrame.new(0, 9.5, -1.65), {
			Color = Color3.fromHex(team.primary),
			Material = Enum.Material.Fabric,
			CanCollide = false,
			Name = "LampBanner",
		})
		for _, face in { Enum.NormalId.Left, Enum.NormalId.Right } do
			Decor.label(banner, face, string.upper(team.name), Color3.fromHex(team.accent), { pps = 20 })
		end
		for _, y in { 12.1, 6.9 } do
			P(m, Vector3.new(0.15, 0.15, 2.8), cf * CFrame.new(0, y, -1.6), steel)
		end
	end
end

local function bench(parent: Model, cf: CFrame)
	-- `cf` at floor level; the sitter faces -Z. Breakable: splinters into planks.
	local m = Breakable.new(parent, "Bench", cf)
	local wood = { Color = Color3.fromRGB(150, 104, 64), Material = Enum.Material.WoodPlanks, Name = "BenchSlat" }
	local iron = { Color = STEEL, Material = Enum.Material.Metal, Name = "BenchFrame" }
	P(m, Vector3.new(6, 0.25, 1.6), cf * CFrame.new(0, 1.625, 0), wood)
	P(m, Vector3.new(6, 1.3, 0.25), cf * CFrame.new(0, 2.6, 0.9), wood)
	for _, x in { -2.6, 2.6 } do
		P(m, Vector3.new(0.3, 1.5, 1.4), cf * CFrame.new(x, 0.75, 0), iron)
		P(m, Vector3.new(0.3, 2.1, 0.3), cf * CFrame.new(x, 2.15, 1.1), iron)
	end
end

-- Food truck at ground level; length along local X, serving hatch on the -Z side.
local function foodTruck(m: Model, cf: CFrame, sp: Decor.Sponsor)
	local body = { Color = sp[2], Material = SMOOTH, Name = "TruckBody" }
	P(m, Vector3.new(13, 7, 6.4), cf * CFrame.new(-1.5, 5.5, 0), body) -- box x -8..5, y 2..9
	P(m, Vector3.new(4, 4.6, 6.2), cf * CFrame.new(7, 4.3, 0), body) -- cab x 5..9, y 2..6.6
	P(m, Vector3.new(16.2, 0.8, 5), cf * CFrame.new(0.5, 1.6, 0), { Color = INK, Material = SMOOTH, Name = "TruckChassis" })
	P(m, Vector3.new(13, 0.6, 6.6), cf * CFrame.new(-1.6, 3.0, 0), { Color = WHITE, Material = SMOOTH, Name = "TruckStripe" })
	local glassProps = { Color = Color3.fromRGB(30, 40, 50), Material = Enum.Material.Glass, Reflectance = 0.3, Name = "TruckGlass" }
	P(m, Vector3.new(0.2, 2.2, 5.6), cf * CFrame.new(9.1, 5.2, 0), glassProps)
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(2.4, 1.8, 0.2), cf * CFrame.new(7, 5.3, sz * 3.2), glassProps)
	end
	for _, x in { -5.5, 6.6 } do
		for _, sz in { -1, 1 } do
			Geometry.cylinder(m, 0.8, 2.6, cf * CFrame.new(x, 1.3, sz * 2.9) * CFrame.Angles(0, math.rad(90), 0), { Color = Palette.Tyre, Material = SMOOTH, Name = "TruckWheel" })
		end
	end
	-- serving hatch, counter and awning
	P(m, Vector3.new(8, 3, 0.2), cf * CFrame.new(-1.5, 6, -3.3), { Color = INK, Material = SMOOTH, Name = "TruckHatch" })
	P(m, Vector3.new(8.4, 0.3, 1.4), cf * CFrame.new(-1.5, 4.35, -3.9), { Color = Color3.fromRGB(190, 192, 196), Material = Enum.Material.Metal, Name = "TruckCounter" })
	P(m, Vector3.new(9, 0.2, 3), cf * CFrame.new(-1.5, 8.2, -4.55) * CFrame.Angles(math.rad(-18), 0, 0), { Color = sp[3], Material = Enum.Material.Fabric, Name = "TruckAwning" })
	local sign = P(m, Vector3.new(10, 2, 0.4), cf * CFrame.new(-1.5, 10, 0), { Color = sp[2], Material = SMOOTH, Name = "TruckSign" })
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		Decor.label(sign, face, sp[1], sp[3], { pps = 16 })
	end
end

local function cafeTable(parent: Model, pos: Vector3, canopy: Color3)
	local m = Breakable.new(parent, "Cafe", CFrame.new(pos)) -- breakable: tips over
	local white = { Color = WHITE, Material = SMOOTH, Name = "CafeTable" }
	local steel = { Color = STEEL, Material = Enum.Material.Metal, Name = "CafeFrame" }
	vcyl(m, 0.2, 3.6, pos + Vector3.new(0, 2.6, 0), white)
	vcyl(m, 2.5, 0.35, pos + Vector3.new(0, 1.25, 0), steel)
	vcyl(m, 0.15, 1.8, pos + Vector3.new(0, 0.075, 0), steel)
	vcyl(m, 5.6, 0.2, pos + Vector3.new(0, 2.7 + 2.8, 0), steel)
	vcyl(m, 0.25, 8, pos + Vector3.new(0, 8.1, 0), { Color = canopy, Material = Enum.Material.Fabric, Name = "Parasol" })
	vcyl(m, 0.45, 4.6, pos + Vector3.new(0, 8.45, 0), { Color = canopy, Material = Enum.Material.Fabric, Name = "Parasol" })
	for _, dx in { -2.7, 2.7 } do
		vcyl(m, 1.7, 1.3, pos + Vector3.new(dx, 0.85, 0), { Color = canopy, Material = SMOOTH, Name = "Stool" })
	end
end

local function flagpole(m: Model, base: Vector3, team: Teams.Team)
	vcyl(m, 0.6, 1.8, base + Vector3.new(0, 0.3, 0), { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "FlagFoot" })
	vcyl(m, 25.7, 0.5, base + Vector3.new(0, 13.15, 0), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "FlagPole" }) -- foot buried in the base
	Geometry.ball(m, 0.9, CFrame.new(base + Vector3.new(0, 26.3, 0)), { Color = GOLD, Material = Enum.Material.Metal, Name = "FlagFinial" })
	local flag = P(m, Vector3.new(7, 4.4, 0.12), CFrame.new(base + Vector3.new(3.8, 23.2, 0)), {
		Color = Color3.fromHex(team.primary),
		Material = Enum.Material.Fabric,
		CanCollide = false,
		Name = "Flag",
	})
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		Decor.label(flag, face, string.upper(team.name), Color3.fromHex(team.accent), { pps = 20 })
	end
end

local function roundPlanter(m: Model, pos: Vector3, rng: Random)
	vcyl(m, 1.4, 12, pos + Vector3.new(0, 0.7, 0), { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "PlanterCurb" })
	vcyl(m, 1.4, 11, pos + Vector3.new(0, 0.8, 0), { Color = Palette.Grass, Material = Enum.Material.Grass, Name = "PlanterGrass" })
	palm(m, pos + Vector3.new(0, 1.5, 0), rng)
end

-- ─────────────────────────────── viewing terrace ───────────────────────────────
-- World.Terrace: an opening in the south promenade wall, a GRAND PRIX sign beam across the gap
-- between the two main grandstands and a paved viewing terrace in that gap, right behind the
-- starting grid. Until 2026-12-03 it was the race lobby with the spawn pad on it; the owner wanted
-- one hub ("the race lobby should be the same spot where u spawn in which should eb the same spot
-- as the main place with all the trophies and leaderboards"), so the pad and the spawn moved to the
-- infield plaza (hubPad, Config/Circuit Hub) and this stays a place to watch the grid from.
-- The beam spans the gap at the stands' back line, its ends in the stands' end walls, with no
-- posts. As an arch on two pillars over the promenade wall's opening, 6.8 in front of the stands'
-- back banners, the pillars stood between the promenade and the banners' ends from almost
-- everywhere on it (MAIN GRANDSTAN and VAFUEL from the old pad); pillars at the stands' back line
-- would stand in front of the end walls' banners instead (from 30 of 63 promenade eyes). Behind
-- the back banners' plane, and above the end walls' lettering (to 14), no sight line from the
-- promenade to either crosses the beam.
local TERRACE = World.Terrace
local TERRACE_DEPTH = 2.4 -- the beam's depth
local TERRACE_CUT_X = { TERRACE.x - 30, TERRACE.x + 30 } -- -170 / -110: the promenade wall's opening, in line with the stands' ends
local TERRACE_WALL_Z = -(PROM_IN + 0.5) -- the promenade wall's centre line
-- the stand end walls' faces on the gap (Circuit's stand(): 0.6 thick past MainWest's end at -170
-- and MainEast's at -110); the beam's ends stand 0.1 into them
local TERRACE_END_X = { -169.4, -110.6 }
-- the beam's front face: 0.3 behind the stands' back banners (their back face at -373.7) and 0.1
-- in front of the end walls' ends (-373.3), so no face of the beam shares a plane with theirs
local TERRACE_BEAM_Z = -373.4 + TERRACE_DEPTH / 2
local TERRACE_BEAM_Y = 14.3 -- underside of the beam
local TERRACE_PAVING = { x0 = -169.2, x1 = -110.8, z0 = -380, z1 = -341.4 } -- stand end walls / barrier back, inset 0.2

local function viewingTerrace(m: Model)
	-- viewing terrace: 0.1 proud of the turf and the promenade paving it meets
	local t = TERRACE_PAVING
	P(m, Vector3.new(t.x1 - t.x0, 0.2, t.z1 - t.z0), CFrame.new((t.x0 + t.x1) / 2, WALK_Y, (t.z0 + t.z1) / 2), {
		Color = PLAZA_STONE,
		Material = Enum.Material.Pavement,
		Name = "ViewingTerrace",
	})
	for _, x in { TERRACE.x - 15, TERRACE.x + 15 } do
		local p = Vector3.new(x, WALK_Y + 0.1, -356)
		bench(m, CFrame.lookAt(p, p + Vector3.zAxis)) -- sitters face the grid
	end

	-- the sign beam between the end walls, a team-colour band beneath it. GRAND PRIX on both faces:
	-- the promenade face read RACE LOBBY while the lobby was here, and no sign may point at a lobby
	-- that is now on the infield plaza.
	local x0, x1 = TERRACE_END_X[1] - 0.1, TERRACE_END_X[2] + 0.1
	local beam = P(m, Vector3.new(x1 - x0, 4.2, TERRACE_DEPTH), CFrame.new((x0 + x1) / 2, TERRACE_BEAM_Y + 2.1, TERRACE_BEAM_Z), {
		Color = INK,
		Material = SMOOTH,
		Name = "TerraceBeam",
	})
	Decor.label(beam, Enum.NormalId.Back, "GRAND PRIX", WHITE, { pps = 16, glow = true, name = "TerraceSign" })
	Decor.label(beam, Enum.NormalId.Front, "GRAND PRIX", WHITE, { pps = 16, glow = true, name = "TerraceSign" })
	local w = (x1 - x0) / #Teams.List
	for i, team in Teams.List do
		local x = x0 + (i - 0.5) * w
		-- dark team colours (navy Blue, deep Green) would read as black in neon: lift the value,
		-- keep the hue
		local h, sat, v = Color3.fromHex(team.primary):ToHSV()
		P(m, Vector3.new(w, 0.5, TERRACE_DEPTH + 0.2), CFrame.new(x, TERRACE_BEAM_Y - 0.25, TERRACE_BEAM_Z), {
			Color = Color3.fromHSV(h, sat, math.max(v, 0.55)),
			Material = Enum.Material.Neon,
			Name = "TerraceBand",
		})
	end
	nightLight("PointLight", beam, { Range = 36, Brightness = 1.4, Color = Color3.fromRGB(255, 244, 228) })
end

-- ─────────────────────────────── hub pad ───────────────────────────────
-- The RACE LOBBY pad at the hub (Config/Circuit Hub) on the infield plaza, between the monument's
-- team flags and the leaderboards: dark rim, white ring, dark centre painted RACE LOBBY under a
-- chequered strip. Every session starts on it (the SpawnLocation sits on it), GO TO RACE and the
-- chequered flag bring players back to it. Each disc starts inside the one below it, so no two faces
-- share a plane. It is turned with the hub's facing, so the paint reads the same way to a player
-- arriving on it as it did on the terrace (where they faced +Z).
local HUB = Circuit.Hub
local HUB_PAD_TOP = PY + 0.3

local function hubPad(m: Model)
	local pc = Vector3.new(HUB.x, 0, HUB.z)
	local facing = Vector3.new(HUB.lookX - HUB.x, 0, HUB.lookZ - HUB.z).Unit
	-- facing +Z this is CFrame.Angles(0, 90 degrees, 0), the terrace pad's turn
	local turn = CFrame.lookAt(Vector3.zero, facing) * CFrame.Angles(0, math.rad(-90), 0)
	local up = CFrame.Angles(0, 0, math.rad(90)) -- cylinder axis vertical: the top cap is Right
	local function disc(d: number, y0: number, y1: number, color: Color3, name: string): Part
		return Geometry.cylinder(m, y1 - y0, d, CFrame.new(pc.X, (y0 + y1) / 2, pc.Z) * turn * up, {
			Color = color,
			Material = SMOOTH,
			Name = name,
		})
	end
	disc(2 * HUB.padRadius, PY, PY + 0.2, INK, "HubPadRim")
	disc(2 * HUB.padRadius - 2, PY + 0.05, PY + 0.25, WHITE, "HubPadRing")
	local top = disc(2 * HUB.padRadius - 3.4, PY + 0.1, HUB_PAD_TOP, Color3.fromRGB(34, 36, 42), "HubPad")
	local gui = Instance.new("SurfaceGui")
	gui.Name = "HubPaint"
	gui.Face = Enum.NormalId.Right
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0.4
	local word = Instance.new("TextLabel")
	word.Name = "Word"
	word.AnchorPoint = Vector2.new(0.5, 0)
	word.Position = UDim2.fromScale(0.5, 0.5)
	word.Size = UDim2.fromScale(0.72, 0.16)
	word.BackgroundTransparency = 1
	word.FontFace = Decor.FONT
	word.Text = "RACE LOBBY"
	word.TextScaled = true
	word.TextColor3 = WHITE
	word.Parent = gui
	local cheq = Instance.new("Frame")
	cheq.Name = "Chequer"
	cheq.AnchorPoint = Vector2.new(0.5, 1)
	cheq.Position = UDim2.fromScale(0.5, 0.44)
	cheq.Size = UDim2.fromScale(0.6, 0.1)
	cheq.BackgroundTransparency = 1
	cheq.Parent = gui
	local cols, rows = 12, 2
	for r = 0, rows - 1 do
		for c = 0, cols - 1 do
			local sq = Instance.new("Frame")
			sq.BorderSizePixel = 0
			sq.Position = UDim2.fromScale(c / cols, r / rows)
			sq.Size = UDim2.fromScale(1 / cols, 1 / rows)
			sq.BackgroundColor3 = if (r + c) % 2 == 0 then WHITE else INK
			sq.Parent = cheq
		end
	end
	gui.Parent = top
end

-- ─────────────────────────────── promenades ───────────────────────────────
-- Each promenade carries the paddock road (World.PaddockRoad) down its middle, flush with the paving:
-- the circuit-side sidewalk (the low wall, benches, the footbridge stair feet), the road (asphalt,
-- edge lines, a dashed centre line, zebra crossings at the stair feet and the viewing terrace) and the
-- fence-side sidewalk (lamps with team banners, hedges, the paved aprons at the paddock gates). The
-- road runs out over the quay at both ends onto the car bridges (Island Roads). The palms and the
-- food trucks stand on the quay strips beside the outer paddocks.
local ROAD = World.PaddockRoad
local ASPHALT = { Color = Palette.Asphalt, Material = Enum.Material.Asphalt, Name = "PaddockRoad" }
local PAINT = { Color = WHITE, Material = SMOOTH, CanCollide = false, CanQuery = false, CastShadow = false, Name = "RoadPaint" }

-- 1D intervals [a, b] minus a list of gaps {lo, hi}
local function cutRuns(a: number, b: number, gaps: { { number } }): { { number } }
	local out: { { number } } = { { a, b } }
	for _, gp in gaps do
		local nxt: { { number } } = {}
		for _, iv in out do
			if gp[2] <= iv[1] or gp[1] >= iv[2] then
				table.insert(nxt, iv)
			else
				if gp[1] > iv[1] then
					table.insert(nxt, { iv[1], gp[1] })
				end
				if gp[2] < iv[2] then
					table.insert(nxt, { gp[2], iv[2] })
				end
			end
		end
		out = nxt
	end
	return out
end

local function promenades(m: Model, rng: Random)
	local paver = { Color = PAVER, Material = Enum.Material.Pavement, Name = "Promenade" }
	local band = { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "PaverBand" }
	local apron = { Color = PLAZA_STONE, Material = Enum.Material.Pavement, CanCollide = false, CanQuery = false, CastShadow = false, Name = "DoorApron" }
	local hedge = { Color = Color3.fromRGB(52, 98, 44), Material = Enum.Material.Grass, Name = "Hedge" }
	local wallProps = { Color = Color3.fromRGB(214, 212, 206), Material = Enum.Material.Concrete, Name = "PromenadeWall" }
	local coping = { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "PromenadeCoping" }
	local fenceDepth = ROW_EDGE - ROAD.outer
	local fenceMid = (ROW_EDGE + ROAD.outer) / 2
	local k = 0
	for _, sz in { 1, -1 } do
		local doors, bridges = DOORS[sz], BRIDGE_X[sz]
		-- paving and road: three bands between the circuit and the plot fences, each in two parts
		-- (one would pass the 2048-stud part limit), split at x = 40 clear of the lawn/turf/quay seams
		for _, r in { { -ISLAND_X, 40 }, { 40, ISLAND_X } } do
			local cx, lx = (r[1] + r[2]) / 2, r[2] - r[1]
			P(m, Vector3.new(lx, 1, ROAD.inner - PROM_IN), CFrame.new(cx, WALK_Y - 0.5, sz * (PROM_IN + ROAD.inner) / 2), paver)
			P(m, Vector3.new(lx, 1, ROAD.outer - ROAD.inner), CFrame.new(cx, WALK_Y - 0.5, sz * ROAD.z), ASPHALT)
			P(m, Vector3.new(lx, 1, fenceDepth), CFrame.new(cx, WALK_Y - 0.5, sz * fenceMid), paver)
		end
		-- zebra crossings: at the footbridge stair feet and, on the south side, the viewing terrace
		local crossings: { number } = {}
		for _, bx in bridges do
			table.insert(crossings, bx)
		end
		if sz == -1 then
			table.insert(crossings, TERRACE.x)
		end
		local ZW = 12 -- crossing width along the road
		local gaps: { { number } } = {}
		for _, cx in crossings do
			table.insert(gaps, { cx - ZW / 2 - 1, cx + ZW / 2 + 1 })
			for zb = ROAD.inner + 2, ROAD.outer - 3, 4 do
				P(m, Vector3.new(ZW, 0.04, 2), CFrame.new(cx, WALK_Y + 0.02, sz * (zb + 1)), PAINT)
			end
		end
		-- edge lines 1 in from each road edge, and the dashed centre line, broken at the crossings
		for _, ez in { ROAD.inner + 1.2, ROAD.outer - 1.2 } do
			for _, run in cutRuns(-ISLAND_X, ISLAND_X, gaps) do
				local a, b = run[1], run[2]
				-- (the 2048 part limit again: in pieces of at most 1000)
				local n = math.ceil((b - a) / 1000)
				for q = 0, n - 1 do
					local qa, qb = a + (b - a) * q / n, a + (b - a) * (q + 1) / n
					P(m, Vector3.new(qb - qa, 0.04, 0.4), CFrame.new((qa + qb) / 2, WALK_Y + 0.02, sz * ez), PAINT)
				end
			end
		end
		for x = -ISLAND_X + 4, ISLAND_X - 10, 14 do
			local clear = true
			for _, gp in gaps do
				if x + 6 > gp[1] and x < gp[2] then
					clear = false
				end
			end
			if clear then
				P(m, Vector3.new(6, 0.04, 0.4), CFrame.new(x + 3, WALK_Y + 0.02, sz * ROAD.z), PAINT)
			end
		end
		-- a paler apron in front of every paddock gate on the fence-side sidewalk, inset 0.2 from
		-- its edges: laid on like the road paint (0.04, no collision, no queries), so a car leaving
		-- the gate rolls straight from the gate sill onto the paving and the road (2026-12-02: it
		-- was a 0.1 step proud of the paving)
		for _, dx in doors do
			P(m, Vector3.new(36, 0.04, fenceDepth - 0.4), CFrame.new(dx, WALK_Y + 0.02, sz * fenceMid), apron)
		end
		-- low wall along the circuit edge; it opens for the footbridge stairs and, on the south
		-- side, onto the viewing terrace (the cut ends are buried in two low piers)
		local cuts = { -ISLAND_X }
		for _, bx in bridges do
			table.insert(cuts, bx - Circuit.BRIDGE_WIDTH / 2 - 1)
			table.insert(cuts, bx + Circuit.BRIDGE_WIDTH / 2 + 1)
		end
		if sz == -1 then
			for _, x in TERRACE_CUT_X do
				table.insert(cuts, x)
				-- wider, deeper and taller than the wall and its coping, its foot 0.1 into the paving;
				-- at 2.1 it stays under every sight line from the promenade to the stands' banners
				P(m, Vector3.new(1.6, 1.9, 1.8), CFrame.new(x, WALK_Y - 0.1 + 0.95, TERRACE_WALL_Z), { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "TerracePier" })
			end
		end
		table.insert(cuts, ISLAND_X)
		table.sort(cuts)
		for i = 1, #cuts - 1, 2 do
			local a, b = cuts[i], cuts[i + 1]
			local wz = sz * (PROM_IN + 0.5)
			P(m, Vector3.new(b - a, 1.2, 1), CFrame.new((a + b) / 2, WALK_Y + 0.6, wz), wallProps)
			P(m, Vector3.new(b - a, 0.25, 1.4), CFrame.new((a + b) / 2, WALK_Y + 1.325, wz), coping)
		end
		-- lamps with team banners along the fence side, granite bands across that sidewalk under
		-- them, hedges between them (gaps at the gates), benches facing the circuit
		for x = -ISLAND_X + 30, ISLAND_X - 30, 60 do
			local doorHere = near(doors, x, 24)
			if not doorHere then
				P(m, Vector3.new(2, 0.2, fenceDepth - 0.4), CFrame.new(x, WALK_Y, sz * fenceMid), band)
				k += 1
				lamp(m, Vector3.new(x, WALK_Y + 0.1, sz * (ROW_EDGE - 5)), Vector3.new(0, 0, -sz), Teams.List[k % #Teams.List + 1])
			end
			local h0, h1 = x + 6, x + 54
			if h1 < ISLAND_X - 4 and not near(doors, (h0 + h1) / 2, 48) then
				-- in sections, each its own breakable bush (knocked flat by a car)
				local n = math.max(1, math.floor((h1 - h0) / Breakables.HEDGE_SECTION + 0.5))
				local len = (h1 - h0) / n
				for q = 0, n - 1 do
					local hx = h0 + (q + 0.5) * len
					local hz = sz * (ROW_EDGE - 1.8)
					local b = Breakable.new(m, "Hedge", CFrame.new(hx, WALK_Y, hz))
					P(b, Vector3.new(len, 2.2, 2.6), CFrame.new(hx, WALK_Y + 1.1, hz), hedge)
				end
			end
			local bx = x + 30
			local terraceHere = sz == -1 and math.abs(bx - TERRACE.x) < 40
			if not terraceHere and bx < ISLAND_X - 10 and not near(doors, bx, 26) and not near(bridges, bx, 12) then
				local p = Vector3.new(bx, WALK_Y, sz * (PROM_IN + 6.5))
				bench(m, CFrame.lookAt(p, p + Vector3.new(0, 0, -sz)))
			end
		end
		task.wait()
	end
	-- on the quay strips beside the outer paddocks (|x| 1000..1040): palms in round planters, and
	-- the food trucks with a couple of cafe tables each, hatches facing the paddocks
	local stripX = (World.PLOT_SIZE_X * 1.5 + World.PLOT_GAP + ISLAND_X) / 2 -- 1020
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			for _, az in { 700, 840 } do
				roundPlanter(m, Vector3.new(sx * stripX, LAWN_Y, sz * az), rng)
			end
		end
	end
	local trucks = { { -1, 600 }, { 1, 560 }, { -1, -560 }, { 1, -600 } }
	for i, t in trucks do
		local sx, z = t[1], t[2]
		local sp = Decor.sponsor(i * 3)
		local p = Vector3.new(sx * (ISLAND_X - 10), LAWN_Y, z)
		-- hatch (local -Z) toward the paddocks, length along the quay
		foodTruck(m, CFrame.lookAt(p, p + Vector3.new(-sx, 0, 0)), sp)
		for _, dz in { -7, 7 } do
			cafeTable(m, Vector3.new(sx * (stripX - 8), LAWN_Y, z + dz), sp[2])
		end
	end
	-- sea railings where the promenades and the circuit band meet the east and west quays, open
	-- across the car bridges' mouths
	local rail = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "QuayRail" }
	local glass = { Color = Color3.fromRGB(150, 196, 220), Material = Enum.Material.Glass, Transparency = 0.5, CanCollide = false, Name = "QuayGlass" }
	local mouthHalf = 17 -- Config/Island CarBridges.width / 2
	for _, sx in { -1, 1 } do
		local x = sx * (ISLAND_X + 1)
		for _, run in cutRuns(-ROW_EDGE, ROW_EDGE, { { -ROAD.z - mouthHalf, -ROAD.z + mouthHalf }, { ROAD.z - mouthHalf, ROAD.z + mouthHalf } }) do
			local a, b = run[1], run[2]
			local len = b - a
			local cz = (a + b) / 2
			P(m, Vector3.new(0.4, 0.3, len), CFrame.new(x, 3.45, cz), rail)
			P(m, Vector3.new(0.3, 0.25, len), CFrame.new(x, 0.125, cz), rail)
			P(m, Vector3.new(0.12, 3.05, len - 0.4), CFrame.new(x, 1.775, cz), glass)
			local posts = math.max(1, math.floor(len / 40 + 0.5))
			for j = 0, posts do
				-- posts sunk into the quay cap and capped 0.15 above the top rail
				P(m, Vector3.new(0.5, 4.05, 0.5), CFrame.new(x, 1.725, a + 0.25 + j * (len - 0.5) / posts), rail)
			end
		end
	end
end

-- ─────────────────────────────── plaza ───────────────────────────────
local function plazaFloor(m: Model, rng: Random)
	P(m, Vector3.new(2 * PLAZA_X, 1, 2 * PLAZA_Z), CFrame.new(0, PY - 0.5, 0), {
		Color = PLAZA_STONE,
		Material = Enum.Material.Pavement,
		Name = "PlazaFloor",
	})
	-- inlaid dark border, 0.1 proud of the floor
	local band = { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "PlazaBand" }
	local bx, bz = PLAZA_X - 5, PLAZA_Z - 10
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(2 * bx + 1.2, 0.2, 1.2), CFrame.new(0, PY, sz * bz), band)
	end
	for _, sx in { -1, 1 } do
		P(m, Vector3.new(1.2, 0.2, 2 * bz - 1.2), CFrame.new(sx * bx, PY, 0), band)
	end
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			roundPlanter(m, Vector3.new(sx * 40, PY, sz * 62), rng)
		end
	end
	-- team flags framing the monument's south side (the hub pad is east of them, Config/Circuit Hub)
	for i, a in { -165, -145, -125, -55, -35, -15 } do
		local r = math.rad(a)
		flagpole(m, Vector3.new(math.cos(r) * 36, PY, math.sin(r) * 36), Teams.List[i])
	end
	-- corner lamps
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			lamp(m, Vector3.new(sx * (PLAZA_X - 14), PY, sz * (PLAZA_Z - 4)), Vector3.new(-sx, 0, -sz).Unit)
		end
	end
end

-- Footpaths across the infield turf: north bridge -> plaza, south bridge -> plaza, plaza ->
-- paddock. Rectangles meeting edge to edge, 0.1 below the plaza paving.
local function paths(m: Model, rng: Random)
	local props = { Color = PAVER, Material = Enum.Material.Pavement, Name = "InfieldPath" }
	local w = Circuit.BRIDGE_WIDTH
	local function rect(x0: number, x1: number, z0: number, z1: number)
		P(m, Vector3.new(x1 - x0, 1, z1 - z0), CFrame.new((x0 + x1) / 2, PATH_Y - 0.5, (z0 + z1) / 2), props)
	end
	for _, b in Circuit.Bridges do
		if b.footIn > 0 then
			rect(b.x - w / 2, b.x + w / 2, PLAZA_Z, b.footIn)
		else
			-- south: down from the bridge, then west into the plaza's east side
			local zTurn = -80
			rect(b.x - w / 2, b.x + w / 2, b.footIn, zTurn)
			rect(PLAZA_X, b.x + w / 2, zTurn, zTurn + w)
		end
	end
	-- plaza -> paddock behind the pit building
	local paddockZ = Circuit.Pit.garageFront + Circuit.Pit.garageDepth + 30
	rect(-w / 2, w / 2, paddockZ, -PLAZA_Z)
	-- palms along the paths
	for _, z in { 130, 175 } do
		for _, sx in { -1, 1 } do
			palm(m, Vector3.new(sx * 14, 0.3, z), rng)
		end
	end
	for _, z in { -130, -170 } do
		palm(m, Vector3.new(345, 0.3, z), rng)
	end
	for _, x in { 190, 260 } do
		palm(m, Vector3.new(x, 0.3, -96), rng)
	end
end

local function monument(m: Model)
	local marble = { Color = WHITE, Material = Enum.Material.Marble, Name = "Dais" }
	local y = PY
	for _, d in { 48, 38, 28 } do
		vcyl(m, 0.8, d, Vector3.new(0, y + 0.4, 0), marble)
		y += 0.8
	end
	-- night: uplights on the middle ring wash the plinth lettering (short range, so the gold cup
	-- never gets point-light hotspots), and a warm ring glows around the plinth
	for k = 0, 3 do
		local a = k * math.pi / 2
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local p = dir * 16.5 + Vector3.new(0, PY + 1.6, 0)
		local fixture = vcyl(m, 0.5, 1.2, p + Vector3.new(0, 0.25, 0), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "Uplight" })
		local att = Instance.new("Attachment")
		att.Name = "Aim"
		att.Parent = fixture
		att.WorldCFrame = CFrame.lookAt(p + Vector3.new(0, 0.5, 0), dir * 7 + Vector3.new(0, y + 2.5, 0))
		nightLight("SpotLight", att, { Face = Enum.NormalId.Front, Angle = 60, Range = 16, Brightness = 2, Color = Color3.fromRGB(255, 226, 170) })
	end
	local ring = vcyl(m, 0.12, 21, Vector3.new(0, y + 0.09, 0), { Color = Color3.fromRGB(255, 214, 140), Material = Enum.Material.Neon, CastShadow = false, Name = "DaisGlow" })
	CollectionService:AddTag(ring, "NightNeon")
	local plinth = P(m, Vector3.new(14, 5, 14), CFrame.new(0, y + 2.5, 0), { Color = Color3.fromRGB(34, 36, 40), Material = Enum.Material.Granite, Name = "Plinth" })
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back, Enum.NormalId.Left, Enum.NormalId.Right } do
		Decor.label(plinth, face, "PADDOCK TYCOON", GOLD, { pps = 16 })
	end
	y += 5
	-- giant trophy (y0 = plinth top)
	local y0 = y
	local gold = { Color = GOLD, Material = Enum.Material.Metal, Reflectance = 0.2, Name = "Trophy" }
	vcyl(m, 2.4, 11, Vector3.new(0, y0 + 1.2, 0), gold)
	vcyl(m, 1.2, 7, Vector3.new(0, y0 + 3.0, 0), gold)
	vcyl(m, 6.4, 2.4, Vector3.new(0, y0 + 6.4, 0), gold)
	Geometry.ball(m, 4.4, CFrame.new(0, y0 + 8.2, 0), gold)
	local cupC = y0 + 17.5
	Geometry.ball(m, 16, CFrame.new(0, cupC, 0), gold)
	vcyl(m, 8.5, 16, Vector3.new(0, cupC + 4.25, 0), gold)
	vcyl(m, 0.8, 16.8, Vector3.new(0, cupC + 8.5, 0), gold)
	vcyl(m, 0.4, 14.4, Vector3.new(0, cupC + 8.8, 0), { Color = Color3.fromRGB(150, 116, 30), Material = Enum.Material.Metal, Name = "TrophyInner" })
	for _, sx in { -1, 1 } do
		P(m, Vector3.new(4.6, 1.2, 1.2), CFrame.new(sx * 9.8, cupC + 6.5, 0), gold)
		P(m, Vector3.new(1.4, 7.4, 1.4), CFrame.new(sx * 11.5, cupC + 3.5, 0), gold)
		P(m, Vector3.new(4.6, 1.2, 1.2), CFrame.new(sx * 9.8, cupC + 0.5, 0), gold)
	end
end

local function leaderboard(m: Model, cf: CFrame, title: string, stat: string)
	for _, x in { -10, 10 } do
		P(m, Vector3.new(1.4, 6, 1.4), cf * CFrame.new(x, PY + 3, 0), { Color = STEEL, Material = Enum.Material.Metal, Name = "BoardLeg" })
	end
	local frame = P(m, Vector3.new(24, 18, 1.4), cf * CFrame.new(0, PY + 15, 0), { Color = INK, Material = SMOOTH, Name = "BoardFrame" })
	Decor.label(frame, Enum.NormalId.Back, title, GOLD, { pps = 12 })
	P(m, Vector3.new(24.4, 0.6, 2), cf * CFrame.new(0, PY + 24.3, 0), { Color = GOLD, Material = Enum.Material.Metal, Name = "BoardCap" })
	local screen = P(m, Vector3.new(22.6, 16.6, 0.2), cf * CFrame.new(0, PY + 15, -0.8), { Color = Color3.fromRGB(12, 14, 18), Material = SMOOTH, Name = "BoardScreen" })
	local withCar = stat == "GPLap"
	local gui = Instance.new("SurfaceGui")
	gui.Name = "Leaderboard"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 20
	gui.LightInfluence = 0
	gui.Brightness = 1.3
	local list = Instance.new("UIListLayout")
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Parent = gui
	local head = Instance.new("TextLabel")
	head.Name = "Title"
	head.LayoutOrder = 0
	head.Size = UDim2.fromScale(1, 0.14)
	head.BackgroundColor3 = GOLD
	head.BorderSizePixel = 0
	head.FontFace = Decor.FONT
	head.Text = title
	head.TextScaled = true
	head.TextColor3 = INK
	head.Parent = gui
	for r = 1, 10 do
		local row = Instance.new("Frame")
		row.Name = "Row" .. r
		row.LayoutOrder = r
		row.Size = UDim2.fromScale(1, 0.086)
		row.BackgroundColor3 = if r % 2 == 0 then Color3.fromRGB(30, 32, 38) else Color3.fromRGB(20, 22, 27)
		row.BorderSizePixel = 0
		row.Parent = gui
		local function cell(name: string, text: string, x: number, w: number, align: Enum.TextXAlignment, color: Color3)
			local t = Instance.new("TextLabel")
			t.Name = name
			t.BackgroundTransparency = 1
			t.Position = UDim2.fromScale(x, 0.1)
			t.Size = UDim2.fromScale(w, 0.8)
			t.FontFace = Decor.FONT
			t.Text = text
			t.TextScaled = true
			t.TextXAlignment = align
			t.TextColor3 = color
			t.Parent = row
		end
		cell("Rank", tostring(r), 0.02, 0.1, Enum.TextXAlignment.Center, if r <= 3 then GOLD else Color3.fromRGB(180, 184, 192))
		if withCar then
			cell("Name", "-", 0.14, 0.34, Enum.TextXAlignment.Left, Color3.new(1, 1, 1))
			cell("Car", "", 0.49, 0.25, Enum.TextXAlignment.Left, Color3.fromRGB(200, 204, 212))
			cell("Value", "", 0.75, 0.23, Enum.TextXAlignment.Right, Color3.fromRGB(143, 211, 244))
		else
			cell("Name", "-", 0.14, 0.56, Enum.TextXAlignment.Left, Color3.new(1, 1, 1))
			cell("Value", "", 0.7, 0.27, Enum.TextXAlignment.Right, Color3.fromRGB(143, 211, 244))
		end
	end
	gui.Parent = screen
	screen:SetAttribute("Stat", stat)
	CollectionService:AddTag(screen, "Leaderboard")
end

local function showroom(m: Model)
	-- glass pavilion on the plaza's west side, open toward the monument (+X)
	local x0, x1, z0, z1 = -124, -62, -40, 40
	local cx, w, d = (x0 + x1) / 2, x1 - x0, z1 - z0
	local H = 14
	P(m, Vector3.new(w, 1, d), CFrame.new(cx, PY + 0.5, 0), { Color = INK, Material = Enum.Material.Granite, Name = "ShowroomFloor" })
	local fy = PY + 1
	local gx, gz = x0 + 0.6, z1 - 0.6 -- glass planes, inset from the floor edge
	local postX1 = x1 - 0.6
	local glass = { Color = Color3.fromRGB(150, 196, 220), Material = Enum.Material.Glass, Transparency = 0.55, Name = "ShowroomGlass" }
	-- solid feature wall at the back so the cars read against a dark backdrop; wall and glass
	-- are sunk into the floor slab and stop short of the post tops, so no face shares a plane
	-- with a post or the floor
	local wall = P(m, Vector3.new(0.6, H + 0.3, 2 * gz), CFrame.new(gx, fy - 0.5 + (H + 0.3) / 2, 0), { Color = INK, Material = SMOOTH, Name = "ShowroomWall" })
	Decor.label(wall, Enum.NormalId.Right, "R$ EXCLUSIVES", GOLD, { pps = 10 })
	P(m, Vector3.new(0.8, 0.3, 2 * gz - 1.2), CFrame.new(gx, fy + 0.55, 0), { Color = CYAN, Material = Enum.Material.Neon, CastShadow = false, Name = "ShowroomGlow" })
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(postX1 - gx, H + 0.2, 0.4), CFrame.new((gx + postX1) / 2, fy - 0.3 + (H + 0.2) / 2, sz * gz), glass)
	end
	local frame = { Color = Color3.fromRGB(40, 42, 48), Material = Enum.Material.Metal, Name = "ShowroomFrame" }
	for _, sz in { -1, 1 } do
		for _, x in { gx, (gx + postX1) / 2, postX1 } do
			P(m, Vector3.new(0.9, H, 0.9), CFrame.new(x, fy + H / 2, sz * gz), frame)
		end
	end
	-- roof with an overhang toward the plaza, neon edge lines under the lip
	local rx0, rx1, rz = x0, x1 + 8, d / 2 + 2
	local rcx, rw = (rx0 + rx1) / 2, rx1 - rx0
	P(m, Vector3.new(rw, 1.2, 2 * rz), CFrame.new(rcx, fy + H + 0.6, 0), { Color = WHITE, Material = SMOOTH, Name = "ShowroomRoof" })
	-- the exterior edge lines follow the day/night cycle; the display lighting inside (wall strip,
	-- turntable rings, ceiling spots) stays on around the clock, like a real showroom's
	local glow = { Color = CYAN, Material = Enum.Material.Neon, CastShadow = false, Name = "ShowroomGlow" }
	for _, sz in { -1, 1 } do
		local edge = P(m, Vector3.new(rw, 0.3, 0.3), CFrame.new(rcx, fy + H - 0.15, sz * (rz - 0.15)), glow)
		CollectionService:AddTag(edge, "NightNeon")
	end
	local fascia = P(m, Vector3.new(0.6, 3, 2 * rz), CFrame.new(rx1 + 0.3, fy + H + 0.6, 0), { Color = INK, Material = SMOOTH, Name = "ShowroomFascia" })
	Decor.label(fascia, Enum.NormalId.Right, "ROBUX SHOWROOM", GOLD, { pps = 14, glow = true, bg = INK })
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(0.9, H, 0.9), CFrame.new(rx1 - 0.9, fy + H / 2, sz * (rz - 0.9)), frame)
		-- these posts stand beyond the floor slab, so give them a foot block down to the plaza
		P(m, Vector3.new(1.3, 1, 1.3), CFrame.new(rx1 - 0.9, PY + 0.5, sz * (rz - 0.9)), { Color = INK, Material = Enum.Material.Granite, Name = "ShowroomFoot" })
	end
	-- ceiling lights (owner 2026-12-03: "theres also no lights currently in the pavalion"): two
	-- warm strips under the roof, one each side of the turntables' spots, lighting the whole
	-- floor and the feature wall around the clock (display lighting, like the spots)
	for _, lx in { gx + 9, postX1 - 6 } do
		local strip = P(m, Vector3.new(1.2, 0.2, 2 * gz - 12), CFrame.new(lx, fy + H - 0.1, 0), { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CastShadow = false, CanCollide = false, Name = "ShowroomCeilingLight" })
		for _, lz in { -24, 0, 24 } do
			local a = Instance.new("Attachment")
			a.Position = Vector3.new(0, -0.1, lz)
			a.Parent = strip
			local l = Instance.new("PointLight")
			l.Range = 26
			l.Brightness = 1.2
			l.Color = Color3.fromRGB(255, 236, 206)
			l.Parent = a
		end
	end
	-- turntables; the Shop service parks the showcase vehicles on top (y = fy + 0.8)
	for i, slot in { "AeroFormula", "Hypercar" } do
		local z = if i == 1 then -18 else 18
		local c = Vector3.new(cx + 2, fy, z)
		vcyl(m, 0.38, 26, c + Vector3.new(0, 0.21, 0), { Color = STEEL, Material = Enum.Material.Metal, Name = "TurntableRing" })
		vcyl(m, 0.15, 24.8, c + Vector3.new(0, 0.475, 0), { Color = CYAN, Material = Enum.Material.Neon, CastShadow = false, Name = "TurntableGlow" })
		local top = vcyl(m, 0.8, 24, c + Vector3.new(0, 0.4, 0), { Color = Color3.fromRGB(16, 16, 18), Material = SMOOTH, Reflectance = 0.15, Name = "Turntable" })
		top:SetAttribute("ShowroomSlot", slot)
		CollectionService:AddTag(top, "ShowroomTurntable")
		-- ceiling spot over the turntable (always on: it is a display light)
		local spot = vcyl(m, 0.6, 2.2, Vector3.new(cx + 2, fy + H - 0.3, z), { Color = INK, Material = Enum.Material.Metal, Name = "ShowroomSpot" })
		local l = Instance.new("SpotLight")
		l.Face = Enum.NormalId.Bottom
		l.Angle = 70
		l.Range = 20
		l.Brightness = 2.5
		l.Color = Color3.fromRGB(255, 246, 232)
		l.Parent = spot
		-- name plaque on a lectern at the plaza side of the turntable; the Shop service fills it
		local px = cx + 2 + 15
		P(m, Vector3.new(0.6, 3, 0.6), CFrame.new(px, fy + 1.5, z), { Color = STEEL, Material = Enum.Material.Metal, Name = "PlaqueStand" })
		local plaque = P(m, Vector3.new(0.2, 2, 3.2), CFrame.new(px + 0.06, fy + 3.1, z) * CFrame.Angles(0, 0, math.rad(55)), { Color = INK, Material = SMOOTH, Name = "ShowroomPlaque" })
		plaque:SetAttribute("ShowroomSlot", slot)
		CollectionService:AddTag(plaque, "ShowroomPlaque")
		Decor.label(plaque, Enum.NormalId.Right, if slot == "AeroFormula" then "AERO-FORMULA" else "HYPERCAR", GOLD, { pps = 30, glow = true, bg = INK, name = "Plaque" })
	end
end

local function dailyKiosk(m: Model)
	local cf = CFrame.lookAt(Vector3.new(0, PY, -62), Vector3.new(0, PY, 0))
	local white = { Color = WHITE, Material = SMOOTH, Name = "Kiosk" }
	local counter = P(m, Vector3.new(14, 3.6, 4), cf * CFrame.new(0, 1.8, -1), { Color = INK, Material = SMOOTH, Name = "KioskCounter" })
	CollectionService:AddTag(counter, "DailyKiosk")
	P(m, Vector3.new(14.4, 0.4, 4.4), cf * CFrame.new(0, 3.8, -1), { Color = GOLD, Material = Enum.Material.Metal, Name = "KioskTop" })
	local back = P(m, Vector3.new(14, 10, 0.6), cf * CFrame.new(0, 5, 4), white)
	Decor.label(back, Enum.NormalId.Back, "DAILY REWARD", GOLD, { pps = 16 })
	for _, x in { -7.4, 7.4 } do
		P(m, Vector3.new(0.8, 10, 0.8), cf * CFrame.new(x, 5, -3.6), { Color = STEEL, Material = Enum.Material.Metal, Name = "KioskPost" })
	end
	P(m, Vector3.new(16, 0.8, 9), cf * CFrame.new(0, 10.4, 0.2), white)
	local sign = P(m, Vector3.new(14, 2.4, 0.4), cf * CFrame.new(0, 12, -3.6), { Color = INK, Material = SMOOTH, Name = "KioskSign" })
	Decor.label(sign, Enum.NormalId.Front, "DAILY REWARD", GOLD, { pps = 16, glow = true, bg = INK })
	-- gift box on the counter
	local box = cf * CFrame.new(0, 4.0 + 1.3, -1)
	P(m, Vector3.new(2.6, 2.6, 2.6), box, { Color = Color3.fromRGB(200, 30, 40), Material = SMOOTH, Name = "Gift" })
	P(m, Vector3.new(2.8, 2.8, 0.5), box, { Color = GOLD, Material = SMOOTH, Name = "GiftRibbon" })
	P(m, Vector3.new(0.5, 3.0, 3.0), box, { Color = GOLD, Material = SMOOTH, Name = "GiftRibbon" })
	Geometry.ball(m, 1.1, box * CFrame.new(0, 1.7, 0), { Color = GOLD, Material = SMOOTH, Name = "GiftBow" })
end

-- ─────────────────────────────── sea ───────────────────────────────
-- The sea is Emberfrost Island's (Island/Terrain): nothing to do when the island terrain is baked
-- into the place; otherwise Terrain.ensureSea clears the old terrain and lays the interim sea (water
-- out to +-8192 round the hub, the harbour bed -14) in a task, before IslandBuild writes the island
-- over it. Returns true when it started that sea. No water or sand is ever written inside the hub.
function WorldHub.sea(): boolean
	local Terrain = require(script.Parent.Parent.Island.Terrain) :: any
	return Terrain.ensureSea()
end

-- ─────────────────────────────── lighting ───────────────────────────────
-- Static look; the client drives ClockTime (day-night) from server time.
function WorldHub.lighting()
	local Lighting = game:GetService("Lighting")
	Lighting.Ambient = Color3.fromRGB(70, 72, 80)
	Lighting.OutdoorAmbient = Color3.fromRGB(116, 118, 128)
	Lighting.Brightness = 2.8
	Lighting.ExposureCompensation = -0.1
	Lighting.EnvironmentDiffuseScale = 1
	Lighting.EnvironmentSpecularScale = 1
	Lighting.ColorShift_Top = Color3.fromRGB(0, 0, 0) -- Services/DayNight adds a cool moonlight tint at night
	Lighting.GlobalShadows = true
	Lighting.ShadowSoftness = 0.2
	Lighting.GeographicLatitude = 28
	Lighting.ClockTime = 14
	local function get(class: string, name: string, parent: Instance): Instance
		local inst = parent:FindFirstChild(name)
		if not inst then
			inst = Instance.new(class)
			inst.Name = name
			inst.Parent = parent
		end
		return inst :: Instance
	end
	-- thinner and lifted, so Emberfrost Island's mountains 5 km out still read (DayNight's dusk and
	-- night looks scale by the same ratios)
	local atm = get("Atmosphere", "Atmosphere", Lighting) :: Atmosphere
	atm.Density = 0.26
	atm.Offset = 0.25
	atm.Color = Color3.fromRGB(196, 214, 232)
	atm.Decay = Color3.fromRGB(104, 112, 128)
	atm.Glare = 0.25
	atm.Haze = 1.1
	-- Christmas (Config/Season): a colder, crisper day over the snow; DayNight snapshots these as
	-- its day look below, so its dusk and night still blend from them
	local winter = if Season.Christmas then Season.Lighting else nil
	local function rgb3(c: { number }): Color3
		return Color3.fromRGB(c[1], c[2], c[3])
	end
	if winter then
		Lighting.OutdoorAmbient = rgb3(winter.outdoor)
		Lighting.ExposureCompensation = winter.exposure
		atm.Density = winter.atmDensity
		atm.Color = rgb3(winter.atmColor)
		atm.Decay = rgb3(winter.atmDecay)
		atm.Haze = winter.atmHaze
	end
	-- ground-level values; the client thins Density and Haze locally with height (IslandFX) and
	-- DayNight keeps these in step with its looks
	atm:SetAttribute("BaseDensity", atm.Density)
	atm:SetAttribute("BaseHaze", atm.Haze)
	local bloom = get("BloomEffect", "Bloom", Lighting) :: BloomEffect
	bloom.Intensity = 0.55
	bloom.Size = 24
	bloom.Threshold = 1.5
	local cc = get("ColorCorrectionEffect", "Grade", Lighting) :: ColorCorrectionEffect
	cc.Saturation = 0.08
	cc.Contrast = 0.06
	cc.Brightness = 0.01
	cc.TintColor = if winter then rgb3(winter.ccTint) else Color3.new(1, 1, 1)
	if winter then
		cc.Saturation = winter.ccSaturation
	end
	local rays = get("SunRaysEffect", "SunRays", Lighting) :: SunRaysEffect
	rays.Intensity = 0.05
	rays.Spread = 0.6
	-- the default sky with a fuller star field, so the night reads as a clear, moonlit one
	-- (Services/DayNight blends everything else between day, dusk and night). The moon stays at
	-- Roblox's default size: at 18 degrees it drew far too large.
	local sky = (Lighting:FindFirstChildOfClass("Sky") or get("Sky", "Sky", Lighting)) :: Sky
	sky.CelestialBodiesShown = true
	sky.StarCount = 4000
	sky.MoonAngularSize = 11
	local clouds = get("Clouds", "Clouds", workspace.Terrain) :: Clouds
	clouds.Cover = 0.55
	clouds.Density = 0.55
	clouds.Color = Color3.fromRGB(245, 246, 250)
	local terrain = workspace.Terrain
	terrain.WaterColor = Color3.fromRGB(22, 112, 132)
	terrain.WaterReflectance = 0.7
	terrain.WaterTransparency = 0.3 -- the deep straits read dark over the Mud bed, not milky
	terrain.WaterWaveSize = 0.12
	terrain.WaterWaveSpeed = 8
	-- no green grass blades poking through the snow (the place file's Decoration flag is the
	-- fallback: if the engine refuses the write, untick Terrain.Decoration in Studio)
	-- (the place file has it unticked since 2026-12-05, so this only warns on a place that does not)
	local okRead, decorated = pcall(function()
		return (terrain :: any).Decoration
	end)
	if Season.Christmas and not (okRead and decorated == false) then
		local okDeco, errDeco = pcall(function()
			(terrain :: any).Decoration = false
		end)
		if not okDeco then
			warn("[WorldHub] Terrain.Decoration not set: " .. tostring(errDeco))
		end
	end
	-- the island's terrain material colours (Island/Terrain.MATERIAL_COLORS; the bake saves them too)
	local okColors, errColors = pcall(function()
		(require(script.Parent.Parent.Island.Terrain) :: any).applyColors()
	end)
	if not okColors then
		warn("[WorldHub] island terrain colours not applied: " .. tostring(errColors))
	end
end

-- Builds workspace.World (replacing any previous one): island, promenades, infield plaza and
-- the Grand Prix circuit. Yields while the circuit builds; World is parented first so the
-- circuit streams in under it.
function WorldHub.build(parent: Instance?): Model
	local target = parent or workspace
	local old = target:FindFirstChild("World")
	if old then
		old:Destroy()
	end
	local m = Instance.new("Model")
	m.Name = "World"
	local rng = Random.new(7)
	ground(m)
	local hub = Instance.new("Model")
	hub.Name = "Hub"
	plazaFloor(hub, rng)
	monument(hub)
	showroom(hub)
	dailyKiosk(hub)
	for _, b in Circuit.PlazaBoards do
		leaderboard(hub, CFrame.lookAt(Vector3.new(b.at[1], 0, b.at[2]), Vector3.new(b.face[1], 0, b.face[2])), b.title, b.stat)
	end
	paths(hub, rng)
	-- spawn: invisible, on the hub's RACE LOBBY pad (Config/Circuit Hub) on the plaza, facing the
	-- leaderboards. Every session starts here; respawns after a claim go to the plot (Plots), those
	-- before one come back here. The square fits inside the pad's dark centre, and the join streams
	-- in around it like any SpawnLocation.
	hubPad(hub)
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "HubSpawn"
	spawn.Size = Vector3.new(2 * HUB.spread, 1, 2 * HUB.spread)
	local lp = Vector3.new(HUB.x, HUB_PAD_TOP + 0.5, HUB.z)
	spawn.CFrame = CFrame.lookAt(lp, Vector3.new(HUB.lookX, lp.Y, HUB.lookZ))
	spawn.Anchored = true
	spawn.Transparency = 1
	spawn.CanCollide = false
	spawn.CanQuery = false
	spawn.CanTouch = false
	spawn.Neutral = true
	spawn.Duration = 0
	local decal = spawn:FindFirstChildOfClass("Decal")
	if decal then
		decal:Destroy()
	end
	spawn.Parent = m
	hub.Parent = m
	local prom = Instance.new("Model")
	prom.Name = "Promenades"
	promenades(prom, rng)
	prom.Parent = m
	local terrace = Instance.new("Model")
	terrace.Name = "ViewingTerrace"
	viewingTerrace(terrace)
	terrace.Parent = m
	m.Parent = target
	task.wait()
	CircuitBuild.build(m)
	return m
end

return WorldHub
