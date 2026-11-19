--!strict
-- Calibration of the part model in tools/check_island.luau (section 9) against the real island
-- builders. Pure data, shared by check_island (which scales its rule counts by it and holds the
-- budgets against the larger of its model and CAL.measured) and tools/measure_island.luau (a
-- parts-only offline build of every builder, which fails whenever the build no longer matches
-- CAL.measured).
--
-- After changing a builder (src/server/Island/*) or anything in Config/Island that moves parts:
--   1. python3 tools/lib/islandbundle.py tools/measure_island.luau && luau --codegen build/measure_island.luau
--      On a difference it prints the new `measured` block: paste it below, with signs, landmarks,
--      silhouettes, the two circles and the gate counts it prints beside it.
--   2. luau --codegen tools/check_island.luau -a verbose: the "scale" lines give each group's
--      measured parts per rule count; copy any that the warning names into the scales below.
--
-- Measured with Island.VERSION 6 (master's continuous ground and region materials of VERSION 5,
-- with the winding mountain roads: 8 hairpins, Frostcrown Road through from the West Gate turnoff
-- to the summit and Harebell Pass Road as its branch), the roads builder splitting twisted asphalt
-- strips across the road (RoadBuild.maxSplit), shortening its joints in vertical curves (taken at
-- the inner kerb edge on a tight arc) and across cross-slope warps down to RoadBuild.minVChord,
-- railing every verge over a steep or tall fall (RoadBuild.railFalls), and leaving out only the
-- skirt wedges buried SKIRT_BURIED (0.25) under the lower triangulation of the terrain: 65,287
-- island parts (Roads 49,083, Bridges 5,600, Landmarks 9,747 of which 9,000 dressing, Silhouettes
-- 857). The split strips are not in the rule counts:
-- the road scales carry them. The mock's Random is not Roblox's: the dressing circles are the
-- mock's scatter, not a real server's.
local CAL = {
	-- segment parts (Road, Kerb, Skirt, Line, RailPost, Rail, Collider, Chevron, ChevronBar,
	-- Parapet, Girder, Pier, Abutment) per rule count, by road and (for a new road) by class
	road = {
		bayshore_w = 1.091,
		bayshore_e = 1.066,
		ember_basin = 1.154,
		harebell = 1.232,
		frostcrown = 1.278,
		ladder = 1.487,
		anvil = 1.321,
		anvil_climb = 1.179,
		sentinel = 1.052,
		coast = 1.179,
		brightwater = 1.101,
		crater = 1.220,
		sunrise = 1.307,
	} :: { [string]: number },
	class = { ring = 1.078, basin = 1.176, mountain = 1.308, coast = 1.136, express = 1.101 } :: { [string]: number },
	walls = 1.119, -- CribWall, Coping and Pilaster per rule count
	pads = 1.656, -- pad parts outside the landmark rectangles per rule count
	plazas = 1.117, -- the two gate plazas per rule count
	flare = 7.615, -- Flare and Mouth parts per tee mouth corner flare
	armour = 16.600, -- Armour rocks per 64 studs of causeway (6 to 10 a side)
	signs = 289, -- direction, region and structure signs and plaques beside the roads (SignPost, SignBoard, Plaque)
	bridge = { windward = 1.085, emberline = 1.168, kestrel = 0.842 } :: { [string]: number },
	landmarks = 747, -- landmark parts besides the dressing
	silhouettes = 857, -- Persistent: they never stream out, so every circle holds them
	dressingCircle = 1088, -- the densest 1024-stud circle of dressing
	landmarkCircle = 299, -- the densest 1024-stud circle of landmark parts (the Wind Farm, 3072, 640)
	-- inside each gate circle: the dressing, and the hub's own parts (WorldHub)
	gates = { { dressing = 586, world = 3519 }, { dressing = 53, world = 3121 } },
	-- what tools/measure_island.luau counted (circle: the densest 1024-stud circle of island parts,
	-- the Persistent ones left out; gates: the island parts in the West and East Gate circles)
	measured = {
		total = 65287,
		circle = 10356,
		circleX = -3584,
		circleZ = 3328,
		gates = { 1954, 1359 },
		by = {
			armour = 332,
			bridges = 5600,
			dressing = 9000,
			flares = 198,
			footbridges = 80,
			landmarks = 9747,
			other = 24,
			pads = 366,
			plazas = 572,
			roads = 49083,
			segments = 46940,
			silhouettes = 857,
			walls = 282,
		} :: { [string]: number },
		roads = {
			anvil = 1617,
			anvil_climb = 1597,
			bayshore_e = 3211,
			bayshore_w = 3109,
			brightwater = 900,
			coast = 7368,
			crater = 6439,
			ember_basin = 2892,
			frostcrown = 6248,
			harebell = 2168,
			ladder = 7435,
			sentinel = 3387,
			sunrise = 569,
		} :: { [string]: number },
		bridges = { emberline = 2333, kestrel = 219, windward = 3048 } :: { [string]: number },
	},
	drift = 0.03, -- the model may leave the measured total by this fraction
	fit = 0.01, -- a scale may leave measured parts per rule count by this fraction (a warning)
	margin = 300, -- the part total may come no closer than this to Island.Budget.parts
}
return CAL
