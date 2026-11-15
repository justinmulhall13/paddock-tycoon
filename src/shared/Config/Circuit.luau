--!strict
-- The central Grand Prix circuit: layout and placement data. Pure data (no Roblox types) so
-- tools/check_circuit.luau can validate it under plain Luau.
--
-- World space, Y up. The circuit zone is |x| <= World.CIRCUIT_HALF_X, |z| <= World.CIRCUIT_HALF_Z.
-- The lap runs clockwise seen from above with the infield on the right of the driver:
-- main straight along the south side (z = -310) heading +X, start/finish line at x = 0.
-- Points are fillet-polygon vertices {x, z, r} in the same format as Config/Tracks: the
-- centreline runs straight between vertices and rounds each one with a circular arc of radius r.
local Tracks = require("./Tracks")

local Circuit = {}

Circuit.WIDTH = 44
Circuit.SURFACE_Y = 0.6 -- top of the racing surface (matches the plot tracks)
Circuit.RUNOFF = 24 -- design minimum of kerb + grass between separate sections (validation)
Circuit.STRAIGHT_Z = -310 -- main straight centreline
Circuit.START = { 0, -310 } -- start/finish line

-- Layout: T1 ends a 1,330-stud straight (heavy braking); fast esses climb the east side; a
-- right-hander leads onto the back straight, which ends in a bus-stop chicane; a fast sweeper
-- drops onto the west straight; the hairpin and the tight left at the top of the "V" make the
-- slow final sector before the last corner.
Circuit.Points = {
	{ 850, -310, 45 }, -- 1  T1: heavy braking, 90 right
	{ 850, -190, 80 }, -- 2  T2: fast right into the esses
	{ 590, 0, 90 }, -- 3  T3: long left
	{ 830, 160, 100 }, -- 4  T4: fast right
	{ 830, 300, 70 }, -- 5  T5: right onto the back straight
	{ -380, 300, 40 }, -- 6  T6-T9: bus-stop chicane at the end of the back straight
	{ -420, 260, 40 }, -- 7
	{ -480, 260, 40 }, -- 8
	{ -520, 300, 40 }, -- 9
	{ -880, 300, 150 }, -- 10 T10: fast sweeper onto the west straight
	{ -890, -270, 40 }, -- 11 T11-T12: the hairpin
	{ -800, -290, 40 }, -- 12
	{ -730, -40, 45 }, -- 13 T13: tight left at the top of the "V"
	{ -560, -310, 70 }, -- 14 T14: last corner onto the main straight
}

-- Corner furniture by vertex: gravel traps on the outside (escape) of the big stops, wider
-- grass elsewhere. `gravel` is the trap depth beyond the kerb; `pre`/`post` extend it along
-- the lap before/after the arc (studs).
export type CornerInfo = { name: string, gravel: number?, pre: number?, post: number? }
Circuit.Corners = {
	[1] = { name = "T1", gravel = 30, pre = 0, post = 40 },
	[2] = { name = "T2" },
	[3] = { name = "T3" },
	[4] = { name = "T4" },
	[5] = { name = "T5" },
	[6] = { name = "T6", gravel = 26, pre = 50, post = 0 },
	[7] = { name = "T7" },
	[8] = { name = "T8" },
	[9] = { name = "T9" },
	[10] = { name = "T10" },
	[11] = { name = "T11", gravel = 30, pre = 60, post = 0 },
	[12] = { name = "T12", gravel = 30, pre = 0, post = 30 },
	[13] = { name = "T13", gravel = 28, pre = 30, post = 10 },
	[14] = { name = "T14" },
} :: { [number]: CornerInfo }

-- Barrier line (armco / tyre wall / catch fence) distance from the track edge.
Circuit.BARRIER_STRAIGHT = 8 -- track edge -> armco on straights and corner insides
Circuit.BARRIER_CORNER = 14 -- track edge -> barrier on the outside of corners without gravel

-- Barrier chords: from the start of corner `from`'s arc to the end of corner `to`'s, the barrier on
-- `side` (+1 right of travel, -1 left) runs straight instead of following the track. The bus stop
-- gets an escape road: its outside barrier runs straight behind the chicane (north, the driver's
-- left on the back straight). CircuitPath.contains widens the drivable zone there to match.
export type BarrierChord = { from: number, to: number, side: number }
Circuit.BarrierChords = {
	{ from = 6, to = 9, side = -1 },
} :: { BarrierChord }
-- Track edge -> furthest drivable point inside a barrier chord. The chicane chord starts on the
-- T6 gravel trap's tyre wall, so its barrier face reaches 58.9 from the nearest track edge
-- (measured from the built colliders); 62 keeps every car there inside contains(pos, 0).
Circuit.CHORD_ZONE = 62

Circuit.Track = {
	id = "PaddockGP",
	tier = -1,
	name = "Paddock Grand Prix",
	width = Circuit.WIDTH,
	surface = "Asphalt",
	lapBase = 0,
	approxLength = 4915, -- refreshed by tools/check_circuit.luau
	points = Circuit.Points,
	-- sector lines: on the back straight at x = 600 and on the west straight at z = 0
	sectors = { 0.366, 0.721 },
} :: Tracks.TrackTier

-- Pit lane: inside the main straight, entry on the right of the run down to the last corner,
-- exit blending back into the straight after the line. Open fillet polyline {x, z, r}; the first
-- and last points lie under the racing surface. The lane top sits 0.1 below the racing surface
-- so the overlap at the entry and exit never z-fights.
Circuit.Pit = {
	width = 22,
	surfaceY = 0.5,
	laneZ = -272, -- lane centreline along the straight (38 right of the track centreline)
	wallZ = -285, -- pit wall centreline between the track (edge -288) and the lane (edge -283)
	fastLane = 12, -- the fast lane is next to the pit wall; the working lane is by the garages
	points = {
		{ -653.97, -145.74, 0 },
		{ -569.97, -222.84, 80 },
		{ -539.0, -272, 32 },
		{ 440, -272, 80 },
		{ 562, -300, 0 },
	} :: { { number } },
	wallFrom = -539, -- x where the straight part of the pit wall starts (the wall follows the lane before it)
	wallTo = 440,
	limitIn = -470, -- pit speed-limit lines (x)
	limitOut = 410,
	spawn = { 395, -277 }, -- practice spawn on the fast lane at the exit, facing +X
	-- garages: six bays in the pit building behind the working lane
	garageX0 = -186, -- west end of the first bay
	garageBay = 62, -- bay width (wall to wall)
	garageFront = -261, -- building front (lane edge)
	garageDepth = 34,
}

-- Grid: 12 boxes, 2 per row, staggered. Slot i's front bar is FRONT + (i - 1) * PITCH behind the
-- line; odd slots on the right (pit side, inside of T1), even on the left.
Circuit.Grid = {
	slots = 12,
	front = 6,
	pitch = 12,
	lateral = 8,
	carBack = 6.5, -- car centre behind its box's front bar
}

Circuit.Gantry = {
	x = 0,
	southZ = -344.6, -- leg behind the catch fence
	northZ = -285, -- leg on the pit wall
	beamY = 17.5, -- beam centre (3.2 deep: underside at 15.9)
	lightY = 13.7, -- light pod centres: 4.4-tall pods hung from the beam's underside
}

-- Grandstands: front edge centre (x, z), length along the front, depth back from it, facing
-- direction (unit x/z). Rows rise away from the track.
export type Stand = { name: string, x: number, z: number, length: number, depth: number, fx: number, fz: number, rows: number }
Circuit.Stands = {
	{ name = "MainWest", x = -320, z = -348, length = 300, depth = 25, fx = 0, fz = 1, rows = 9 },
	{ name = "MainEast", x = 80, z = -348, length = 380, depth = 25, fx = 0, fz = 1, rows = 9 },
	{ name = "TurnOne", x = 580, z = -348, length = 360, depth = 25, fx = 0, fz = 1, rows = 9 },
	{ name = "Chicane", x = -455, z = 208, length = 240, depth = 24, fx = 0, fz = 1, rows = 8 },
} :: { Stand }

-- Pedestrian footbridges: x, the promenade-side stair foot, the deck ends and the infield-side
-- stair foot (z). Deck top at deckY; stairs rise at about 33 degrees.
export type Bridge = { name: string, x: number, footOut: number, deckOut: number, deckIn: number, footIn: number, deckY: number }
Circuit.Bridges = {
	{ name = "NorthBridge", x = 0, footOut = 388, deckOut = 359, deckIn = 255, footIn = 226, deckY = 19 },
	{ name = "SouthBridge", x = 330, footOut = -388, deckOut = -359, deckIn = -253, footIn = -224, deckY = 19 },
} :: { Bridge }
Circuit.BRIDGE_WIDTH = 10

-- The infield plaza (WorldHub builds it) and the paths to the bridges.
Circuit.Plaza = { x0 = -130, z0 = -90, x1 = 130, z1 = 90 }

-- LAP RECORD board beside the start/finish straight (behind the pit lane, facing the stands).
Circuit.RecordBoard = { x = -330, z = -249, width = 44, height = 26, legs = 13 }

-- Marshal posts: lap fraction and side (+1 right of travel, -1 left), behind the barrier.
Circuit.Marshals = {
	{ 0.05, -1 }, { 0.14, -1 }, { 0.21, 1 }, { 0.30, -1 }, { 0.40, -1 }, { 0.50, -1 }, { 0.585, -1 },
	{ 0.64, -1 }, { 0.72, -1 }, { 0.80, -1 }, { 0.87, 1 }, { 0.95, -1 },
}

-- Floodlight pylons (lap fraction, side) for the night races.
Circuit.Floodlights = {
	{ 0.02, -1 }, { 0.11, -1 }, { 0.19, -1 }, { 0.27, 1 }, { 0.36, -1 }, { 0.45, -1 }, { 0.54, -1 },
	{ 0.62, 1 }, { 0.70, -1 }, { 0.78, -1 }, { 0.85, -1 }, { 0.93, 1 },
}

-- Braking boards before T1 (distance to the corner, studs).
Circuit.BrakeBoards = { 300, 200, 100 }

return Circuit
