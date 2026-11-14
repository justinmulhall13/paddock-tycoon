--!strict
-- The shared world: an island with Paddock Boulevard between the two rows of plots, the central
-- plaza (spawn, trophy monument, leaderboards, Robux showroom, daily-reward kiosk), quay walls
-- around the island and the sea. Deterministic; rebuilt at server start.
--
-- World frame: boulevard along X (z -90..90 between the plot fences), plaza at x -130..130,
-- north plots face -Z (yaw 0), south plots +Z (yaw 180). Plot ground top y = 0.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local World = require(Shared.Config.World)
local Palette = require(script.Parent.Palette)
local Decor = require(script.Parent.Decor)
local Teams = require(Shared.Config.Teams)

local WorldHub = {}

local HALF_X = World.PLOT_SIZE_X / 2
local ROW_EDGE = World.BOULEVARD_HALF_WIDTH + World.PLOT_GAP / 2 -- 90: plot fences
local ISLAND_X = World.Plots[3].x + HALF_X + 40 -- 1040
local ISLAND_Z = ROW_EDGE + World.PLOT_SIZE_Z + 2 -- 592: quay just past the plots' back fences
local PLAZA_X = World.PLAZA_HALF_LENGTH -- 130
local WALK_Y = 0.3 -- promenade / plaza top
local MEDIAN = 6 -- planted median half-width
local CROSS = 20 -- half-width of the paved median crossing at each owner door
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

-- Owner-door x positions along the boulevard (world). South plots are yawed 180, mirroring x.
local DOORS = {}
for _, s in World.Plots do
	table.insert(DOORS, s.x + (if s.yaw == 0 then World.DOOR_LOCAL_X else -World.DOOR_LOCAL_X))
end

local function nearDoor(x: number, pad: number): boolean
	for _, dx in DOORS do
		if math.abs(x - dx) < pad then
			return true
		end
	end
	return false
end

-- ─────────────────────────────── ground and quay ───────────────────────────────
local function ground(m: Model)
	-- lawn under the gaps between plots (top -0.2, below the plot slabs and the promenade)
	for _, sx in { -1, 1 } do
		-- runs 1 stud into the quay walls so its edges never share a plane with the promenade or quay ends
		-- split at x = 10 so the seam never lines up with the quay seam at x = 0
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
		-- bollards on the east/west quays (the plot harbours carry their own)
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

local function lamp(m: Model, base: Vector3, facing: Vector3, team: Teams.Team?)
	local cf = CFrame.lookAt(base, base + facing)
	local steel = { Color = STEEL, Material = Enum.Material.Metal, Name = "LampPole" }
	P(m, Vector3.new(1.4, 0.6, 1.4), cf * CFrame.new(0, 0.3, 0), { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "LampBase" })
	Geometry.cylinder(m, 13.4, 0.5, cf * CFrame.new(0, 6.7, 0) * CFrame.Angles(0, 0, math.rad(90)), steel)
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
			Decor.label(banner, face, team.code, Color3.fromHex(team.accent), { pps = 20 })
		end
		for _, y in { 12.1, 6.9 } do
			P(m, Vector3.new(0.15, 0.15, 2.8), cf * CFrame.new(0, y, -1.6), steel)
		end
	end
end

local function bench(m: Model, cf: CFrame)
	-- `cf` at floor level; the sitter faces -Z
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

local function cafeTable(m: Model, pos: Vector3, canopy: Color3)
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
	vcyl(m, 26, 0.5, base + Vector3.new(0, 13, 0), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "FlagPole" })
	Geometry.ball(m, 0.9, CFrame.new(base + Vector3.new(0, 26.3, 0)), { Color = GOLD, Material = Enum.Material.Metal, Name = "FlagFinial" })
	local flag = P(m, Vector3.new(7, 4.4, 0.12), CFrame.new(base + Vector3.new(3.8, 23.2, 0)), {
		Color = Color3.fromHex(team.primary),
		Material = Enum.Material.Fabric,
		CanCollide = false,
		Name = "Flag",
	})
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		Decor.label(flag, face, team.code, Color3.fromHex(team.accent), { pps = 20 })
	end
end

local function roundPlanter(m: Model, pos: Vector3, rng: Random)
	vcyl(m, 1.4, 12, pos + Vector3.new(0, 0.7, 0), { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "PlanterCurb" })
	vcyl(m, 1.4, 11, pos + Vector3.new(0, 0.8, 0), { Color = Palette.Grass, Material = Enum.Material.Grass, Name = "PlanterGrass" })
	palm(m, pos + Vector3.new(0, 1.5, 0), rng)
end

-- ─────────────────────────────── boulevard ───────────────────────────────
local function boulevard(m: Model, rng: Random)
	local paver = { Color = PAVER, Material = Enum.Material.Pavement, Name = "Promenade" }
	for _, sx in { -1, 1 } do
		local cx, lx = sx * (PLAZA_X + ISLAND_X) / 2, ISLAND_X - PLAZA_X
		for _, sz in { -1, 1 } do
			P(m, Vector3.new(lx, 1, ROW_EDGE - MEDIAN), CFrame.new(cx, WALK_Y - 0.5, sz * (MEDIAN + ROW_EDGE) / 2), paver)
		end
	end
	-- median: planters with palms, paved crossings opposite each owner door
	local curb = { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "PlanterCurb" }
	local soil = { Color = Palette.Grass, Material = Enum.Material.Grass, Name = "PlanterGrass" }
	local crossing = { Color = PLAZA_STONE, Material = Enum.Material.Pavement, Name = "Crossing" }
	for _, sx in { -1, 1 } do
		local doors = {}
		for _, dx in DOORS do
			if dx * sx > PLAZA_X then
				table.insert(doors, math.abs(dx))
			end
		end
		table.sort(doors)
		local x = PLAZA_X
		local function planter(a: number, b: number)
			local len, cx = b - a, sx * (a + b) / 2
			P(m, Vector3.new(len, 1.1, 2 * MEDIAN), CFrame.new(cx, 0.25, 0), curb) -- top 0.8
			P(m, Vector3.new(len - 1.2, 1.1, 2 * MEDIAN - 1.2), CFrame.new(cx, 0.35, 0), soil) -- top 0.9
			local count = math.max(1, math.floor(len / 30))
			for k = 0, count - 1 do
				palm(m, Vector3.new(sx * (a + (k + 0.5) * len / count), 0.9, rng:NextNumber(-1.5, 1.5)), rng)
			end
		end
		for _, d in doors do
			planter(x, d - CROSS)
			P(m, Vector3.new(2 * CROSS, 1, 2 * MEDIAN), CFrame.new(sx * d, WALK_Y - 0.5, 0), crossing)
			x = d + CROSS
		end
		planter(x, ISLAND_X)
	end
	-- lamps (with team banners) along the fence edge, granite bands across the paving under
	-- them, hedges between them; benches backing onto the planters
	local band = { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "PaverBand" }
	local hedge = { Color = Color3.fromRGB(52, 98, 44), Material = Enum.Material.Grass, Name = "Hedge" }
	local k = 0
	for x = -ISLAND_X + 30, ISLAND_X - 30, 60 do
		if math.abs(x) > PLAZA_X + 20 then
			for _, sz in { -1, 1 } do
				P(m, Vector3.new(2, 0.2, ROW_EDGE - MEDIAN - 0.4), CFrame.new(x, WALK_Y, sz * (MEDIAN + ROW_EDGE) / 2), band)
			end
		end
		if math.abs(x) > PLAZA_X + 20 and not nearDoor(x, CROSS + 4) then
			for _, sz in { -1, 1 } do
				k += 1
				lamp(m, Vector3.new(x, WALK_Y, sz * (ROW_EDGE - 5)), Vector3.new(0, 0, -sz), Teams.List[k % #Teams.List + 1])
			end
		end
		-- hedge from this lamp to the next, clear of doors, the gantries and the island edge
		local h0, h1 = x + 6, x + 54
		local mid = (h0 + h1) / 2
		if math.min(math.abs(h0), math.abs(h1)) > PLAZA_X + 20 and math.max(math.abs(h0), math.abs(h1)) < ISLAND_X - 4 and not nearDoor(mid, 24 + 24) then
			for _, sz in { -1, 1 } do
				P(m, Vector3.new(h1 - h0, 2.2, 2.6), CFrame.new(mid, WALK_Y + 1.1, sz * (ROW_EDGE - 1.8)), hedge)
			end
		end
		local bx = x + 30
		if math.abs(bx) > PLAZA_X + 20 and math.abs(bx) < ISLAND_X - 10 and not nearDoor(bx, CROSS + 6) then
			for _, sz in { -1, 1 } do
				local p = Vector3.new(bx, WALK_Y, sz * (MEDIAN + 3.2))
				bench(m, CFrame.lookAt(p, p + Vector3.new(0, 0, sz)))
			end
		end
	end
	-- food trucks with a couple of cafe tables each, hatches facing the open promenade
	for i, t in { { 330, -1 }, { -330, 1 }, { 690, 1 }, { -690, -1 } } do
		local x, sz = t[1], t[2]
		local sp = Decor.sponsor(i * 3)
		local p = Vector3.new(x, WALK_Y, sz * (MEDIAN + 22))
		foodTruck(m, CFrame.lookAt(p, p + Vector3.new(0, 0, sz)), sp)
		for _, dx in { -7, 7 } do
			cafeTable(m, Vector3.new(x + dx, WALK_Y, sz * (MEDIAN + 36)), sp[2])
		end
	end
	-- railings and benches where the boulevard meets the sea
	local rail = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "QuayRail" }
	for _, sx in { -1, 1 } do
		local x = sx * (ISLAND_X + 1)
		P(m, Vector3.new(0.4, 0.3, 2 * ROW_EDGE), CFrame.new(x, 3.4, 0), rail)
		P(m, Vector3.new(0.12, 0.12, 2 * ROW_EDGE), CFrame.new(x, 1.8, 0), rail)
		for z = -ROW_EDGE + 3, ROW_EDGE - 3, 6 do
			P(m, Vector3.new(0.2, 3.3, 0.2), CFrame.new(x, 1.65, z), rail)
		end
		for _, z in { -30, 30 } do
			local p = Vector3.new(sx * (ISLAND_X - 5), WALK_Y, z)
			bench(m, CFrame.lookAt(p, p + Vector3.new(-sx, 0, 0)))
		end
	end
end

-- Full-width gantry over the boulevard at each plaza entrance.
local function gantries(m: Model)
	for _, sx in { -1, 1 } do
		local x = sx * (PLAZA_X + 12)
		for _, sz in { -1, 1 } do
			local z = sz * (ROW_EDGE - 10)
			P(m, Vector3.new(3, 23, 3), CFrame.new(x, WALK_Y + 12.5, z), { Color = INK, Material = SMOOTH, Name = "GantryPillar" })
			P(m, Vector3.new(4, 1, 4), CFrame.new(x, WALK_Y + 0.5, z), { Color = STONE_DARK, Material = Enum.Material.Concrete, Name = "GantryFoot" })
			P(m, Vector3.new(3.4, 0.6, 3.4), CFrame.new(x, WALK_Y + 24.3, z), { Color = GOLD, Material = Enum.Material.Metal, Name = "GantryCap" })
		end
		local span = 2 * (ROW_EDGE - 10) - 3
		P(m, Vector3.new(2.6, 4.4, span), CFrame.new(x, WALK_Y + 19, 0), { Color = INK, Material = SMOOTH, Name = "GantryBeam" })
		-- sign plates on both faces (short GUIs stay sharp; one 157-stud GUI does not render)
		for _, side in { -1, 1 } do
			for _, z in { -46, 0, 46 } do
				local plate = P(m, Vector3.new(0.3, 3.4, 30), CFrame.new(x + side * 1.45, WALK_Y + 19, z), { Color = INK, Material = SMOOTH, Name = "GantrySign" })
				Decor.label(plate, if side > 0 then Enum.NormalId.Right else Enum.NormalId.Left, "PADDOCK BOULEVARD", GOLD, { pps = 14, glow = true, bg = INK })
			end
		end
		-- a row of lamps under the beam
		for k = -4, 4 do
			local lampPart = vcyl(m, 0.3, 1.4, Vector3.new(x, WALK_Y + 16.65, k * 14), { Color = Color3.fromRGB(255, 236, 200), Material = Enum.Material.Neon, Name = "GantryLamp" })
			CollectionService:AddTag(lampPart, "NightNeon")
		end
	end
end

-- ─────────────────────────────── plaza ───────────────────────────────
local function plazaFloor(m: Model)
	P(m, Vector3.new(2 * PLAZA_X, 1, 2 * ROW_EDGE), CFrame.new(0, WALK_Y - 0.5, 0), {
		Color = PLAZA_STONE,
		Material = Enum.Material.Pavement,
		Name = "PlazaFloor",
	})
	-- inlaid dark border, 0.1 proud of the floor
	local band = { Color = STONE_DARK, Material = Enum.Material.Slate, Name = "PlazaBand" }
	local bx, bz = PLAZA_X - 5, ROW_EDGE - 10
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(2 * bx + 1.2, 0.2, 1.2), CFrame.new(0, WALK_Y, sz * bz), band)
	end
	for _, sx in { -1, 1 } do
		P(m, Vector3.new(1.2, 0.2, 2 * bz - 1.2), CFrame.new(sx * bx, WALK_Y, 0), band)
	end
	local rng = Random.new(11)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			roundPlanter(m, Vector3.new(sx * 40, WALK_Y, sz * 62), rng)
		end
	end
	-- team flags framing the monument on the far side from the spawn
	for i, a in { -165, -145, -125, -55, -35, -15 } do
		local r = math.rad(a)
		flagpole(m, Vector3.new(math.cos(r) * 36, WALK_Y, math.sin(r) * 36), Teams.List[i])
	end
	-- corner lamps
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			lamp(m, Vector3.new(sx * (PLAZA_X - 14), WALK_Y, sz * (ROW_EDGE - 4)), Vector3.new(-sx, 0, -sz).Unit)
		end
	end
end

local function monument(m: Model)
	local marble = { Color = WHITE, Material = Enum.Material.Marble, Name = "Dais" }
	local y = WALK_Y
	for _, d in { 48, 38, 28 } do
		vcyl(m, 0.8, d, Vector3.new(0, y + 0.4, 0), marble)
		y += 0.8
	end
	-- night: uplights on the middle ring wash the plinth lettering (short range, so the gold cup
	-- never gets point-light hotspots), and a warm ring glows around the plinth
	for k = 0, 3 do
		local a = k * math.pi / 2
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local p = dir * 16.5 + Vector3.new(0, WALK_Y + 1.6, 0)
		local fixture = vcyl(m, 0.5, 1.2, p + Vector3.new(0, 0.25, 0), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "Uplight" })
		local att = Instance.new("Attachment")
		att.Name = "Aim"
		att.Parent = fixture
		att.WorldCFrame = CFrame.lookAt(p + Vector3.new(0, 0.5, 0), dir * 7 + Vector3.new(0, y + 2.5, 0))
		nightLight("SpotLight", att, { Face = Enum.NormalId.Front, Angle = 60, Range = 16, Brightness = 2, Color = Color3.fromRGB(255, 226, 170) })
	end
	local ring = vcyl(m, 0.15, 21, Vector3.new(0, y + 0.075, 0), { Color = Color3.fromRGB(255, 214, 140), Material = Enum.Material.Neon, CastShadow = false, Name = "DaisGlow" })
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
		P(m, Vector3.new(1.4, 6, 1.4), cf * CFrame.new(x, WALK_Y + 3, 0), { Color = STEEL, Material = Enum.Material.Metal, Name = "BoardLeg" })
	end
	local frame = P(m, Vector3.new(24, 18, 1.4), cf * CFrame.new(0, WALK_Y + 15, 0), { Color = INK, Material = SMOOTH, Name = "BoardFrame" })
	Decor.label(frame, Enum.NormalId.Back, title, GOLD, { pps = 12 })
	P(m, Vector3.new(24.4, 0.6, 2), cf * CFrame.new(0, WALK_Y + 24.1, 0), { Color = GOLD, Material = Enum.Material.Metal, Name = "BoardCap" })
	local screen = P(m, Vector3.new(22.6, 16.6, 0.2), cf * CFrame.new(0, WALK_Y + 15, -0.8), { Color = Color3.fromRGB(12, 14, 18), Material = SMOOTH, Name = "BoardScreen" })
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
		cell("Name", "-", 0.14, 0.56, Enum.TextXAlignment.Left, Color3.new(1, 1, 1))
		cell("Value", "", 0.7, 0.27, Enum.TextXAlignment.Right, Color3.fromRGB(143, 211, 244))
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
	P(m, Vector3.new(w, 1, d), CFrame.new(cx, WALK_Y + 0.5, 0), { Color = INK, Material = Enum.Material.Granite, Name = "ShowroomFloor" })
	local fy = WALK_Y + 1
	local gx, gz = x0 + 0.6, z1 - 0.6 -- glass planes, inset from the floor edge
	local postX1 = x1 - 0.6
	local glass = { Color = Color3.fromRGB(150, 196, 220), Material = Enum.Material.Glass, Transparency = 0.55, Name = "ShowroomGlass" }
	-- solid feature wall at the back so the cars read against a dark backdrop
	-- wall and glass are sunk into the floor slab and stop short of the post tops, so no face
	-- shares a plane with a post or the floor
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
	local glow = { Color = CYAN, Material = Enum.Material.Neon, CastShadow = false, Name = "ShowroomGlow" }
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(rw, 0.3, 0.3), CFrame.new(rcx, fy + H - 0.15, sz * (rz - 0.15)), glow)
	end
	local fascia = P(m, Vector3.new(0.6, 3, 2 * rz), CFrame.new(rx1 + 0.3, fy + H + 0.6, 0), { Color = INK, Material = SMOOTH, Name = "ShowroomFascia" })
	Decor.label(fascia, Enum.NormalId.Right, "ROBUX SHOWROOM", GOLD, { pps = 14, glow = true, bg = INK })
	for _, sz in { -1, 1 } do
		P(m, Vector3.new(0.9, H, 0.9), CFrame.new(rx1 - 0.9, fy + H / 2, sz * (rz - 0.9)), frame)
		-- these posts stand beyond the floor slab, so give them a foot block down to the plaza
		P(m, Vector3.new(1.3, 1, 1.3), CFrame.new(rx1 - 0.9, WALK_Y + 0.5, sz * (rz - 0.9)), { Color = INK, Material = Enum.Material.Granite, Name = "ShowroomFoot" })
	end
	-- turntables; the Shop service parks the showcase vehicles on top (y = fy + 0.8)
	for i, slot in { "AeroFormula", "Hypercar" } do
		local z = if i == 1 then -18 else 18
		local c = Vector3.new(cx + 2, fy, z)
		vcyl(m, 0.4, 26, c + Vector3.new(0, 0.2, 0), { Color = STEEL, Material = Enum.Material.Metal, Name = "TurntableRing" })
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
	local cf = CFrame.lookAt(Vector3.new(0, WALK_Y, -62), Vector3.new(0, WALK_Y, 0))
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

local function dropZones(m: Model)
	-- invisible rectangles the Drops service samples from
	local folder = Instance.new("Folder")
	folder.Name = "DropZones"
	local props = { Transparency = 1, CanCollide = false, CanQuery = false, CanTouch = false, Name = "DropZone" }
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			local x0, x1 = PLAZA_X + 24, ISLAND_X - 30
			local z0, z1 = MEDIAN + 10, ROW_EDGE - 14
			P(folder, Vector3.new(x1 - x0, 1, z1 - z0), CFrame.new(sx * (x0 + x1) / 2, WALK_Y + 0.5, sz * (z0 + z1) / 2), props)
		end
	end
	P(folder, Vector3.new(50, 1, 40), CFrame.new(-10, WALK_Y + 0.5, 0), props)
	folder.Parent = m
end

-- ─────────────────────────────── sea ───────────────────────────────
-- Fills the sea around the island; skipped when the water is already there.
function WorldHub.sea(): boolean
	local terrain = workspace.Terrain
	local probe = Region3.new(Vector3.new(0, -12, ISLAND_Z + 40), Vector3.new(4, -8, ISLAND_Z + 44)):ExpandToGrid(4)
	local mats = terrain:ReadVoxels(probe, 4)
	if mats[1][1][1] == Enum.Material.Water then
		return false
	end
	local EXT_X, EXT_Z, CH = 3000, 2400, 512
	local top, bed = WorldHub.WATER_Y, -15
	for x = -EXT_X, EXT_X - 1, CH do
		for z = -EXT_Z, EXT_Z - 1, CH do
			local inside = x >= -ISLAND_X and x + CH <= ISLAND_X and z >= -ISLAND_Z and z + CH <= ISLAND_Z
			if not inside then
				local cx, cz = x + CH / 2, z + CH / 2
				terrain:FillBlock(CFrame.new(cx, (top + bed) / 2, cz), Vector3.new(CH, top - bed, CH), Enum.Material.Water)
				terrain:FillBlock(CFrame.new(cx, bed - 2, cz), Vector3.new(CH, 4, CH), Enum.Material.Sand)
				task.wait()
			end
		end
	end
	-- no water or sand inside the island footprint
	local hx, hz = ISLAND_X + 2, ISLAND_Z + 2
	terrain:FillBlock(CFrame.new(0, (top + bed - 4) / 2, 0), Vector3.new(2 * hx, top - bed + 4, 2 * hz), Enum.Material.Air)
	return true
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
	local atm = get("Atmosphere", "Atmosphere", Lighting) :: Atmosphere
	atm.Density = 0.3
	atm.Offset = 0.2
	atm.Color = Color3.fromRGB(196, 214, 232)
	atm.Decay = Color3.fromRGB(104, 112, 128)
	atm.Glare = 0.25
	atm.Haze = 1.4
	local bloom = get("BloomEffect", "Bloom", Lighting) :: BloomEffect
	bloom.Intensity = 0.55
	bloom.Size = 24
	bloom.Threshold = 1.5
	local cc = get("ColorCorrectionEffect", "Grade", Lighting) :: ColorCorrectionEffect
	cc.Saturation = 0.08
	cc.Contrast = 0.06
	cc.Brightness = 0.01
	local rays = get("SunRaysEffect", "SunRays", Lighting) :: SunRaysEffect
	rays.Intensity = 0.05
	rays.Spread = 0.6
	local clouds = get("Clouds", "Clouds", workspace.Terrain) :: Clouds
	clouds.Cover = 0.55
	clouds.Density = 0.55
	clouds.Color = Color3.fromRGB(245, 246, 250)
	local terrain = workspace.Terrain
	terrain.WaterColor = Color3.fromRGB(22, 112, 132)
	terrain.WaterReflectance = 0.7
	terrain.WaterTransparency = 0.45
	terrain.WaterWaveSize = 0.12
	terrain.WaterWaveSpeed = 8
end

-- Builds workspace.World (replacing any previous one).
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
	plazaFloor(m)
	monument(m)
	showroom(m)
	dailyKiosk(m)
	gantries(m)
	dropZones(m)
	boulevard(m, rng)
	leaderboard(m, CFrame.lookAt(Vector3.new(100, 0, -36), Vector3.new(20, 0, -10)), "MOST LAPS", "Laps")
	leaderboard(m, CFrame.lookAt(Vector3.new(108, 0, 0), Vector3.new(0, 0, 0)), "TOP EARNERS", "Earned")
	leaderboard(m, CFrame.lookAt(Vector3.new(100, 0, 36), Vector3.new(20, 0, 10)), "MOST SEASONS", "Seasons")
	-- spawn: invisible pad north of the monument, players face the trophy
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "PlazaSpawn"
	spawn.Size = Vector3.new(16, 1, 16)
	spawn.CFrame = CFrame.lookAt(Vector3.new(0, WALK_Y + 0.5, 50), Vector3.new(0, WALK_Y + 0.5, 0))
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
	m.Parent = target
	return m
end

return WorldHub
