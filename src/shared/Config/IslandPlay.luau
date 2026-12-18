--!strict
-- Things to do on Emberfrost Island (DESIGN.md "Island activities" and "Island map"): the checkpoint
-- time trials, the Golden Wrenches hidden round the island, the map's points of interest and the
-- rewards. Pure data; the rules that read it are in Island/Activities (pure, tested offline by
-- tools/test_island_play.luau), the server is Services/IslandPlay, the client UI/IslandMap and
-- Controllers/IslandPlay.
--
-- Positions are given against the island's own data so they follow a refit:
--   * road = id, s = station, q = lateral offset (left +): on the road surface (RoadPath.surfaceY);
--   * pad = id, u, v: on a pad's top, in the pad's rotated frame (Island.Pads);
--   * x, y, z: a fixed spot (the pier deck);
--   * x, z, ground = true: on the island ground (IslandShape.height, once it is ready).
-- Every item hovers `lift` studs over that surface.
local IslandPlay = {}

export type Trial = {
	id: string,
	name: string,
	road: string, -- Island.Roads id
	s0: number, -- start gate station
	s1: number, -- finish gate station
	every: number, -- a checkpoint about this far apart along the road
}

export type Spot = {
	id: string,
	near: string, -- where it is, for the found list ("Windward Bridge")
	road: string?,
	s: number?,
	q: number?,
	pad: string?,
	u: number?,
	v: number?,
	x: number?,
	y: number?,
	z: number?,
	ground: boolean?,
}

-- Checkpoint time trials along good roads. Driven in a ground vehicle in free roam: through the
-- start gate in the road's direction starts the clock, then every checkpoint in order, then the
-- finish gate.
IslandPlay.Trials = {
	{ id = "Brightwater", name = "Brightwater Sprint", road = "brightwater", s0 = 60, s1 = 3700, every = 520 },
	{ id = "Frostcrown", name = "Frostcrown Hill Climb", road = "frostcrown", s0 = 80, s1 = 11330, every = 560 },
	{ id = "Anvil", name = "Anvil Climb", road = "anvil_climb", s0 = 60, s1 = 3200, every = 450 },
	{ id = "Crater", name = "Emberhold Crater Run", road = "crater", s0 = 60, s1 = 10630, every = 560 },
	{ id = "Glasswater", name = "Glasswater Dash", road = "coast", s0 = 10200, s1 = 13200, every = 500 },
} :: { Trial }

-- Gates and the timing rules (Island/Activities reads these).
IslandPlay.Gate = {
	margin = 10, -- a gate reaches this far past the road's kerb edge
	height = 30, -- and this far over or under the road surface at the gate (stacked hairpin legs are further apart)
	startDot = 0.3, -- the start counts only heading along the road (cos of at most about 72 degrees off)
	tick = 0.1, -- the server samples each driver's car this often
	speedFactor = 1.3, -- minimum plausible time: the checkpoint chords over this times the car's top speed
	jumpSpeed = 1.35, -- a car that covers more than (jumpSpeed * top speed + jumpPad) per second between samples was reset or moved: the run is void
	jumpPad = 40,
	timeoutBase = 120, -- seconds: a run is void after timeoutBase + its road length over (timeoutShare * top speed)
	timeoutShare = 0.15,
	postPad = 4, -- the client's gate posts stand this far past the kerb edge
	postHeight = 20, -- client gate posts and banner, studs over the road surface
	showStart = 700, -- the client builds a start gate within this distance
}

-- Golden Wrenches: one of each per player, ever. 20 spots: plazas and lookouts, the big
-- structures, a pass, a hairpin, the lava causeway, the pier and two quiet corners.
IslandPlay.WRENCH = "Golden Wrench"
IslandPlay.Wrenches = {
	{ id = "w01", near = "Frostcrown Summit", pad = "SUMMIT", u = -40, v = -30 },
	{ id = "w02", near = "Anvil Brink", pad = "BRINK", u = 30, v = -30 },
	{ id = "w03", near = "Driftwood Cove", pad = "DC", u = 50, v = -50 },
	{ id = "w04", near = "Windward West Plaza", pad = "AW", u = -64, v = -46 },
	{ id = "w05", near = "Driftwood Pier", x = -5851, y = 4, z = -900 },
	{ id = "w06", near = "Windward Bridge", road = "windward", s = 1700, q = 18 },
	{ id = "w07", near = "Emberline Bridge", road = "emberline", s = 1200, q = -18 },
	{ id = "w08", near = "Glasswater Causeway", road = "coast", s = 11680, q = 6 },
	{ id = "w09", near = "Kestrel Gorge Arch", road = "coast", s = 19032, q = -6 },
	{ id = "w10", near = "Frostcrown East Face Viaduct", road = "frostcrown", s = 8500, q = 6 },
	{ id = "w11", near = "Frostcrown Highlands Viaduct", road = "sentinel", s = 8660, q = -6 },
	{ id = "w12", near = "Harebell Pass", road = "harebell", s = 60, q = 0 },
	{ id = "w13", near = "Windward Ladder", road = "ladder", s = 3020, q = 6 },
	{ id = "w14", near = "Mount Emberhold", road = "crater", s = 5112, q = 0 },
	{ id = "w15", near = "Paddock Bay Viaduct", road = "bayshore_w", s = 5900, q = 6 },
	{ id = "w16", near = "Sentinel Coast Viaduct", road = "sentinel", s = 4100, q = -6 },
	{ id = "w17", near = "Lava Track", road = "lava_track", s = 900, q = 0 },
	{ id = "w18", near = "Anvil Road", road = "anvil", s = 1800, q = -6 },
	{ id = "w19", near = "Anvil Wind Farm", x = 3500, z = 1080, ground = true },
	{ id = "w20", near = "Beacon Point", x = 4730, z = -3690, ground = true },
} :: { Spot }

IslandPlay.Pickup = {
	lift = 3.5, -- a wrench hovers this far over its surface
	clientRadius = 12, -- the client asks for it within this distance of the character
	serverRadius = 30, -- the server accepts it when one of the player's recent positions is this close
	serverHeight = 30, -- and this close in height (when the height is known)
	history = 3, -- seconds of positions the server keeps for that check
	show = 450, -- the client builds a wrench within this distance
}

-- Cash, in seconds of the player's income (PlayerData.incomeSeconds), with a floor. Modest on
-- purpose: free roam earns no lap or race cash, and these are the only island rewards.
IslandPlay.Rewards = {
	finishSeconds = 8, -- a finished run, times the trial's weight
	finishMin = 40,
	bestSeconds = 30, -- a new personal best (the first finish too), times the weight, on top
	bestMin = 150,
	weightPer = 4000, -- weight = road length / weightPer, clamped
	weightMin = 0.75,
	weightMax = 2.5,
	finishCooldown = 120, -- seconds: one paid finish per trial in this long (a personal best always pays)
	wrenchSeconds = 45,
	wrenchMin = 200,
	allSeconds = 300, -- the last wrench found: a bonus on top
	allMin = 1500,
}

-- The global best per trial: OrderedDataStore STORE_PREFIX .. trial id, key = user id, value = whole
-- milliseconds (smaller is better).
IslandPlay.STORE_PREFIX = "LB_Trial_"
IslandPlay.STORE_SUFFIX = "_v1"

-- Map: the box of the island it draws (seen from above: +x right, -z up; Island/MapData), and the extra points of interest beyond
-- Island.POIs (lookout pads, the gate plazas and the hub).
IslandPlay.Map = {
	cx = 0,
	cz = -650,
	half = 6900,
	landRows = 120, -- the land is drawn as this many horizontal strips
	roadTolerance = 30, -- road polylines are simplified to within this many studs
	arrive = 60, -- a waypoint closer than this is reached and cleared
}

export type Place = { id: string, name: string, kind: string, x: number, z: number }
IslandPlay.Places = {
	{ id = "Hub", name = "The Paddocks", kind = "hub", x = 0, z = 0 },
	{ id = "WestGate", name = "West Gate", kind = "gate", x = -1425, z = 0 },
	{ id = "EastGate", name = "East Gate", kind = "gate", x = 1425, z = 0 },
	{ id = "Driftwood", name = "Driftwood Cove", kind = "pad", x = -5480, z = -900 },
	{ id = "WindwardWest", name = "Windward West Plaza", kind = "pad", x = -1780, z = 3500 },
	{ id = "WindwardEast", name = "Windward East Plaza", kind = "pad", x = 1780, z = 3500 },
	{ id = "EmberlineWest", name = "Emberline West Plaza", kind = "pad", x = -1300, z = -2350 },
	{ id = "EmberlineEast", name = "Emberline East Plaza", kind = "pad", x = 1300, z = -2350 },
} :: { Place }

return IslandPlay
