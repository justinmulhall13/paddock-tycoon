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
-- Measured with Island.VERSION 4 and the roads builder leaving out only the skirt wedges buried
-- SKIRT_BURIED (0.25) under the lower triangulation of the terrain: 74,444 island parts (Roads
-- 57,540, Bridges 6,338, Landmarks 9,737 of which 9,000 dressing, Silhouettes 829). The mock's
-- Random is not Roblox's: the dressing circles are the mock's scatter, not a real server's.
local CAL = {
	-- segment parts (Road, Kerb, Skirt, Line, RailPost, Rail, Collider, Chevron, ChevronBar,
	-- Parapet, Girder, Pier, Abutment) per rule count, by road and (for a new road) by class
	road = {
		bayshore_w = 1.089,
		bayshore_e = 1.044,
		ember_basin = 1.108,
		harebell = 1.331,
		frostcrown = 1.321,
		ladder = 1.537,
		anvil = 1.377,
		sentinel = 1.051,
		coast = 1.156,
		brightwater = 0.982,
		anvil_descent = 1.303,
		crater = 1.395,
		sunrise = 1.394,
	} :: { [string]: number },
	class = { ring = 1.066, basin = 1.149, mountain = 1.382, coast = 1.121, express = 0.982 } :: { [string]: number },
	walls = 1.049, -- CribWall, Coping and Pilaster per rule count
	pads = 1.670, -- pad parts outside the landmark rectangles per rule count
	plazas = 0.945, -- the two gate plazas per rule count
	flare = 10.67, -- Flare and Mouth parts per tee mouth corner flare
	armour = 16.6, -- Armour rocks per 64 studs of causeway (6 to 10 a side)
	signs = 305, -- direction, region and structure signs and plaques beside the roads (SignPost, SignBoard, Plaque)
	bridge = { windward = 1.227, emberline = 1.338, kestrel = 0.842 } :: { [string]: number },
	landmarks = 737, -- landmark parts besides the dressing
	silhouettes = 829, -- Persistent: they never stream out, so every circle holds them
	dressingCircle = 915, -- the densest 1024-stud circle of dressing (round 4352, -1152)
	landmarkCircle = 299, -- the densest 1024-stud circle of landmark parts (the Wind Farm, 3072, 640)
	-- inside each gate circle: the dressing, and the hub's own parts (WorldHub)
	gates = { { dressing = 343, world = 3519 }, { dressing = 38, world = 3121 } },
	-- what tools/measure_island.luau counted (circle: the densest 1024-stud circle of island parts,
	-- the Persistent ones left out; gates: the island parts in the West and East Gate circles)
	measured = {
		total = 74444,
		circle = 11867,
		circleX = -2816,
		circleZ = 3072,
		gates = { 1670, 1285 },
		by = {
			armour = 332,
			bridges = 6338,
			dressing = 9000,
			flares = 256,
			footbridges = 80,
			landmarks = 9737,
			other = 24,
			pads = 369,
			plazas = 484,
			roads = 57540,
			segments = 54098,
			silhouettes = 829,
			walls = 1592,
		} :: { [string]: number },
		roads = {
			anvil = 3522,
			anvil_descent = 3791,
			bayshore_e = 3021,
			bayshore_w = 2944,
			brightwater = 798,
			coast = 7174,
			crater = 8350,
			ember_basin = 2755,
			frostcrown = 4960,
			harebell = 6472,
			ladder = 6469,
			sentinel = 3248,
			sunrise = 594,
		} :: { [string]: number },
		bridges = { emberline = 2673, kestrel = 219, windward = 3446 } :: { [string]: number },
	},
	drift = 0.03, -- the model may leave the measured total by this fraction
	fit = 0.01, -- a scale may leave measured parts per rule count by this fraction (a warning)
	margin = 300, -- the part total may come no closer than this to Island.Budget.parts
}
return CAL
