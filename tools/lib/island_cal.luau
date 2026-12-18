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
-- railing every verge over a steep or tall fall (RoadBuild.railFalls), running a rail that stops
-- short of a viaduct on to its abutment, turned in to the parapet over its last 12 and 4 along it,
-- railing the pad edges the ground falls away from (the Frostcrown Summit's south and east edges,
-- a corner of Anvil Brink), standing direction and region signs on the right of travel, and
-- leaving out only the skirt wedges buried SKIRT_BURIED (0.25) under the lower triangulation of the
-- terrain, merging runs of one-box asphalt, kerb and skirt strips into one Part up to 256 long
-- (Roads mergeRuns), naming each suspension bridge on a sign on both its pads and finding the Ember
-- Basin Road (Lava Track) and Anvil Road (Anvil Climb) direction signs a spot nearer their tees; the
-- roads fitted from control points keep their VERSION 5 fit: 63,590 island parts (Roads 47,358,
-- Bridges 5,600, Landmarks 9,747 of which 9,000 dressing, Silhouettes 885). The
-- split strips and the rail turns are not in the rule counts: the road scales carry them, and the
-- pad scale the pad rails. The mock's Random is not Roblox's: the dressing circles are the mock's
-- scatter, not a real server's.
local CAL = {
	-- segment parts (Road, Kerb, Skirt, Line, RailPost, Rail, Collider, Chevron, ChevronBar,
	-- Parapet, Girder, Pier, Abutment, TrailApron) per rule count, by road and (for a new road) by class
	road = {
		bayshore_w = 1.066,
		bayshore_e = 1.058,
		ember_basin = 1.054,
		harebell = 1.212,
		frostcrown = 1.247,
		ladder = 1.468,
		anvil = 1.240,
		anvil_climb = 1.144,
		sentinel = 1.023,
		coast = 1.092,
		brightwater = 0.982,
		crater = 1.206,
		sunrise = 1.162,
	} :: { [string]: number },
	class = { ring = 1.062, basin = 1.071, mountain = 1.282, coast = 1.068, express = 0.982 } :: { [string]: number },
	walls = 1.169, -- CribWall, Coping and Pilaster per rule count
	pads = 1.864, -- pad parts outside the landmark rectangles per rule count (with the rails on falling edges)
	plazas = 1.270, -- the two gate plazas per rule count (with the walkers' walls along their rails)
	flare = 7.962, -- Flare and Mouth parts per tee mouth corner flare
	armour = 16.600, -- Armour rocks per 64 studs of causeway (6 to 10 a side)
	signs = 290, -- direction, region and structure signs and plaques beside the roads (SignPost, SignBoard, Plaque)
	bridge = { windward = 1.085, emberline = 1.168, kestrel = 0.842 } :: { [string]: number },
	landmarks = 747, -- landmark parts besides the dressing
	silhouettes = 885, -- Persistent: they never stream out, so every circle holds them
	dressingCircle = 1048, -- the densest 1024-stud circle of dressing
	landmarkCircle = 299, -- the densest 1024-stud circle of landmark parts (the Wind Farm, 3072, 640)
	-- inside each gate circle: the dressing, and the hub's own parts (WorldHub)
	-- hub: promenade hedges in breakable sections (2026-11-20); the Grand Prix circuit's eased corners
	-- (2026-12-03: longer arcs, so more kerb, verge and tyre-wall pieces round the west end) +250 / +30
	gates = { { dressing = 522, world = 6497 }, { dressing = 49, world = 5451 } },
	-- what tools/measure_island.luau counted (circle: the densest 1024-stud circle of island parts,
	-- the Persistent ones left out; gates: the island parts in the West and East Gate circles)
	measured = {
		total = 63590,
		circle = 10289,
		circleX = -3584,
		circleZ = 3328,
		gates = { 1963, 1445 },
		by = {
			armour = 332,
			bridges = 5600,
			dressing = 9000,
			flares = 207,
			footbridges = 108,
			landmarks = 9747,
			other = 220,
			pads = 412,
			plazas = 650,
			roads = 47358,
			segments = 44883,
			silhouettes = 885,
			walls = 256,
		} :: { [string]: number },
		roads = {
			CarBridges = 12,
			anvil = 1518,
			anvil_climb = 1550,
			bayshore_e = 2986,
			bayshore_w = 2898,
			brightwater = 852,
			coast = 6657,
			crater = 6363,
			ember_basin = 2667,
			frostcrown = 6096,
			harebell = 2132,
			ladder = 7336,
			sentinel = 3285,
			sunrise = 531,
		} :: { [string]: number },
		bridges = { emberline = 2333, kestrel = 219, windward = 3048 } :: { [string]: number },
	},
	drift = 0.03, -- the model may leave the measured total by this fraction
	fit = 0.01, -- a scale may leave measured parts per rule count by this fraction (a warning)
	margin = 300, -- the part total may come no closer than this to Island.Budget.parts
}
return CAL
