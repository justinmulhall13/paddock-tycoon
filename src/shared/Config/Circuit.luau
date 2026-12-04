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

-- Layout: T1 ends a 1,310-stud straight (heavy braking); fast esses climb the east side; a
-- right-hander leads onto the back straight, which ends in a bus-stop chicane; a fast sweeper
-- drops onto the west straight; the hairpin and the tight left at the top of the "V" make the
-- slow final sector before the last corner. Owner, 2026-12-03: "too many super sharp turns ease up
-- the turns slightly": T1, the chicane, the hairpin and T13 went from r 40-45 to r 52-59 (radii
-- only, every vertex where it was). No corner may go under r 52 (tools/check_circuit.luau); wider
-- than this and the Grand Prix Motorbike, which gains in slow corners, no longer out-laps the
-- Formula 2 here.
Circuit.Points = {
	{ 850, -310, 59 }, -- 1  T1: heavy braking, 90 right
	{ 850, -190, 80 }, -- 2  T2: fast right into the esses
	{ 590, 0, 90 }, -- 3  T3: long left
	{ 830, 160, 100 }, -- 4  T4: fast right
	{ 830, 300, 70 }, -- 5  T5: right onto the back straight
	{ -380, 300, 52 }, -- 6  T6-T9: bus-stop chicane at the end of the back straight
	{ -420, 260, 52 }, -- 7
	{ -480, 260, 52 }, -- 8
	{ -520, 300, 52 }, -- 9
	{ -880, 300, 150 }, -- 10 T10: fast sweeper onto the west straight
	{ -890, -270, 52 }, -- 11 T11-T12: the hairpin
	{ -800, -290, 52 }, -- 12
	{ -730, -40, 59 }, -- 13 T13: tight left at the top of the "V"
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
	approxLength = 4868, -- refreshed by tools/check_circuit.luau
	points = Circuit.Points,
	-- sector lines: on the back straight at x = 600 and on the west straight at z = 0
	sectors = { 0.369, 0.726 },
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
	limitIn = -300, -- pit speed-limit lines (x): close round the garages, so a stop costs less
	limitOut = 290,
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

-- The three leaderboards on the plaza's east side (WorldHub): each stands at `at` (x, z) with its
-- screen facing `face`, toward the trophy monument at the plaza's centre.
export type PlazaBoard = { title: string, stat: string, at: { number }, face: { number } }
Circuit.PlazaBoards = {
	{ title = "MOST SEASONS", stat = "Seasons", at = { 100, -36 }, face = { 20, -10 } },
	{ title = "TOP EARNERS", stat = "Money", at = { 108, 0 }, face = { 0, 0 } },
	{ title = "FASTEST LAP", stat = "GPLap", at = { 100, 36 }, face = { 20, 10 } },
} :: { PlazaBoard }

-- The hub: one spot on the infield plaza that is every session's first spawn (Build/WorldHub's
-- SpawnLocation on the RACE LOBBY pad), the race lobby GO TO RACE brings players to, and where a
-- driver lands on foot the moment they take the chequered flag. Owner, 2026-12-03: "the race lobby
-- should be the same spot where u spawn in which should eb the same spot as the main place with all
-- the trophies and leaderboards" (and before that, of the finish: "boot me back to the hub. Like
-- where the leaderboards are"). Open paving between the monument's team flags (36 from the centre)
-- and the boards: arrivals land at a random point within `spread` of (x, z), on the pad
-- (`padRadius`, its rim), facing (lookX, lookZ), TOP EARNERS, with MOST SEASONS and FASTEST LAP
-- either side and the trophy monument 76 behind. No spot on the plaza frames the monument and the
-- boards together (the boards face the monument), so the facing favours the boards.
-- tools/check_circuit.luau keeps the pad clear of the plaza props and on the paving. Services/Lobby
-- counts the whole plaza (Circuit.Plaza) as "already in the lobby".
Circuit.Hub = { x = 76, z = 0, spread = 6, lookX = 108, lookZ = 0, padRadius = 11 }

-- LAP RECORD board beside the start/finish straight (behind the pit lane, facing the stands).
Circuit.RecordBoard = { x = -330, z = -249, width = 44, height = 26, legs = 13 }

-- Marshal posts: lap fraction and side (+1 right of travel, -1 left), behind the barrier.
Circuit.Marshals = {
	{ 0.051, -1 }, { 0.142, -1 }, { 0.211, 1 }, { 0.302, -1 }, { 0.403, -1 }, { 0.504, -1 }, { 0.59, -1 },
	{ 0.645, -1 }, { 0.726, -1 }, { 0.805, -1 }, { 0.869, 1 }, { 0.95, -1 },
}

-- Floodlight pylons (lap fraction, side) for the night races.
Circuit.Floodlights = {
	{ 0.021, -1 }, { 0.112, -1 }, { 0.191, -1 }, { 0.272, 1 }, { 0.363, -1 }, { 0.454, -1 }, { 0.544, -1 },
	{ 0.625, 1 }, { 0.706, -1 }, { 0.786, -1 }, { 0.849, -1 }, { 0.93, 1 },
}

-- Extra lap masts (lap distance in studs, side: 1 = the track's right, -1 its left) placed before the
-- automatic coverage pass. The lap masts favour the inside of tight corners, which leaves the
-- outside of Turn One, where the cars run wide out of the braking zone, far from every bank.
export type FloodlightExtra = { d: number, side: number }
Circuit.FloodlightExtras = {
	{ d = 816, side = -1 },
	{ d = 859, side = -1 },
	{ d = 926, side = -1 },
} :: { FloodlightExtra }

-- Braking boards before T1 (distance to the corner, studs).
Circuit.BrakeBoards = { 300, 200, 100 }

-- ─────────────── venue dressing (brand ids are Build/Decor.BRANDS keys) ───────────────
-- Sponsor zones by lap distance (studs from the start line; `from > to` wraps past the line):
-- every wall, hoarding and screen in a zone carries its brand. Neighbours always differ in hue.
export type BrandZone = { from: number, to: number, brand: string }
Circuit.BrandZones = {
	{ from = 4256, to = 4699, brand = "novafuel" }, -- T14 exit and the run onto the straight
	{ from = 4699, to = 272, brand = "solvanta" }, -- the start line, grid and spawn view (title sponsor)
	{ from = 272, to = 402, brand = "zephyra" }, -- the south footbridge
	{ from = 402, to = 996, brand = "voltrix" }, -- the braking zone, T1 and T2
	{ from = 996, to = 1676, brand = "torqua" }, -- the esses
	{ from = 1676, to = 2146, brand = "korvex" }, -- back straight, east half
	{ from = 2146, to = 2676, brand = "lumenta" }, -- back straight, west half and the north footbridge
	{ from = 2676, to = 3094, brand = "fizzlo" }, -- the chicane
	{ from = 3094, to = 3494, brand = "pixelwave" }, -- T10
	{ from = 3494, to = 3947, brand = "brakewell" }, -- the west straight and the hairpin stop
	{ from = 3947, to = 4256, brand = "stratova" }, -- T13 and the run to the last corner
} :: { BrandZone }
Circuit.TYRE_BRAND = "halcyra" -- every tyre-wall belt
Circuit.TIMING_BRAND = "stratova" -- the start gantry

-- Naming rights per grandstand (brand and the name it shows) and the footbridges' brands.
Circuit.StandBrands = { MainWest = "novafuel", MainEast = "solvanta", TurnOne = "voltrix", Chicane = "fizzlo" } :: { [string]: string }
Circuit.StandNames = {
	MainWest = "MAIN GRANDSTAND",
	MainEast = "MAIN GRANDSTAND",
	TurnOne = "TURN ONE GRANDSTAND",
	Chicane = "CHICANE GRANDSTAND",
} :: { [string]: string }
Circuit.BridgeBrands = { NorthBridge = "lumenta", SouthBridge = "zephyra" } :: { [string]: string }

-- Giant video screens: ground centre (x, z), facing (unit x/z), screen size, clearance under the
-- frame and the brand on the frame back and header.
export type Screen = { name: string, x: number, z: number, fx: number, fz: number, width: number, height: number, clearance: number, brand: string }
Circuit.Screens = {
	-- Turn One infield, facing the TurnOne stand, in line with the two infield masts either side
	-- (their feet at x about 504 and 603, z -266 / -274) and between their banks (the header 10
	-- clear of the lenses), 8 behind the infield catch fence. Standing level with the masts rather
	-- than 40 behind them, no mast comes between the screen and the stand or the braking zone: set
	-- back at z -232, the mast at x 504 crossed it from the straight (a third of it hidden from x 400
	-- to 460) and both masts from the stand's ends. 16:9 and big enough for the title strip and the
	-- team chips to read from mid-stand; kept low (a taller clearance puts its top under the stand's
	-- own roof line from the back rows). From the back row (eye 25 at z -371) the roof's glow strip
	-- cuts the sightline at y 39 on the screen, so the panel (13.3-40.3) shows whole but the VOLTRIX
	-- header (41.2-43.8) does not. At clearance 10 it is still all hidden; only 7 or less shows it,
	-- and that puts the catch fences' top rails across the bottom of the panel from the front three
	-- rows (rail-hidden share 3.7% to 10.9%) and the braking zone, so the header is given up there.
	{ name = "TurnOneScreen", x = 553, z = -271, fx = 0, fz = -1, width = 48, height = 27, clearance = 12, brand = "voltrix" },
	-- behind the chicane's catch fence, facing the Chicane stand
	{ name = "ChicaneScreen", x = -490, z = 368, fx = 0, fz = -1, width = 30, height = 16, clearance = 12, brand = "fizzlo" },
} :: { Screen }

-- TV camera towers: lap distance and side (+1 right of travel, -1 left), 10 behind the barrier.
-- A candidate that is not clear of everything else is skipped.
Circuit.CameraTowers = {
	{ d = 762, side = 1 }, -- inside, before T1, facing the braking zone
	{ d = 1196, side = -1 }, -- outside the esses
	{ d = 1996, side = 1 }, -- back straight infield
	{ d = 2776, side = -1 }, -- behind the chicane tyre wall
	{ d = 3274, side = -1 }, -- outside T10
	{ d = 3851, side = -1 }, -- outside the hairpin
} :: { { d: number, side: number } }

-- Trackside hoardings `back` studs behind the barrier line, only where the barrier is armco without
-- a catch fence. Each board stands on the turf; its branded band (`height` tall, both faces) starts
-- `lift` above the turf, clear of the double armco in front (rail tops 2.58 above the ground), and
-- the face below the band is plain brand colour. Brand from the zone. Priority 2 = should, 3 = if
-- budget.
export type Hoarding = { from: number, to: number, side: number, height: number, lift: number, back: number, priority: number }
Circuit.Hoardings = {
	{ from = 996, to = 1436, side = -1, height = 2.8, lift = 2.5, back = 3.0, priority = 2 }, -- outside the esses
	{ from = 3967, to = 4039, side = -1, height = 2.8, lift = 2.5, back = 3.0, priority = 3 }, -- T13
	{ from = 4084, to = 4216, side = -1, height = 2.8, lift = 2.5, back = 3.0, priority = 3 },
} :: { Hoarding }

-- Share of grandstand seats with a fan in them.
Circuit.FanOccupancy = { MainWest = 0.18, MainEast = 0.2, TurnOne = 0.18, Chicane = 0.12 } :: { [string]: number }

-- Podium balcony on the pit building's first-floor terrace, over the pit lane: centre x and the
-- deck's width and depth (it reaches 0.6 back into the first-floor slab). Centred on the fourth
-- bay, half a bay off the start line, so the start gantry's pit-side leg (x 0) never stands in
-- front of it from the start line or the middle of the main grandstand.
Circuit.Podium = { x = 31, width = 24, depth = 8 }
-- Team motorhomes on the paddock apron, one per bay (length along x, depth, front face z).
Circuit.Motorhomes = { length = 34, depth = 10, front = -210 }

return Circuit
