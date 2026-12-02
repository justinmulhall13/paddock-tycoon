--!strict
-- Plot land and where things stand on it. Pure Luau (no Roblox types) so tools/sim.luau and the
-- tests can run it.
--
-- A team starts on the Starter Yard (the Dirt Track, the camp and the owner door) and buys the rest
-- of the plot one lot at a time: Land items in Config/Catalog (effects.land = the level here).
-- Everything outside the owned rect is wasteland behind the team fence. Plot-local space is the
-- same as Config/Tracks: X across (-320..320), Z away from the promenade (-250..250). Every land
-- rect starts at the promenade fence (Z -250) and each level contains the one before it.
--
-- A track tier needs the smallest level whose rect holds the whole layout with MARGIN studs of
-- run-off round it (DIRT_MARGIN on the Dirt Track) (Land.trackLevel); the track item requires that
-- land item in the catalog and tools/test_progress.luau checks the two agree. Annexes outside the yard (wind tunnel, museum)
-- require their land the same way.
--
-- Also here, because they depend on the land, the track tier and the HQ stage: the spawn spot by
-- the start line (Land.spawn), the paddock road (Land.garageLane, Land.trackLink, Land.driveway)
-- and the walk-around buy pads (Land.padLayout): every upgrade has a fixed home where it belongs
-- (track items by the track, the running shoes at the shoe cart by the spawn, each vehicle in front
-- of its ghost in its bay or at the bike rack, land at the fence...) and the Robux pads stand
-- together in the Robux corner by the Aero-Formula's plinth (Land.robuxHomes).
local Catalog = require("./Catalog")
local GarageSlots = require("./GarageSlots")
local Tracks = require("./Tracks")

export type Rect = { x0: number, x1: number, z0: number, z1: number }
export type Tier = {
	level: number,
	id: string?, -- catalog item that buys this level (nil for the Starter Yard)
	name: string,
	rect: Rect,
	pad: { number }?, -- {x, z}: buy pad, just inside the fence of the level before
	sign: { number }?, -- {x, z}: "LAND FOR SALE" sign out on the lot itself
}
export type Spot = { x: number, z: number, y: number } -- pad centre; y = floor height under it
-- A reserved structure spot (Builder.SpotRequests), plot-local: centre, unit axis along the
-- track, half length along it and half depth across it.
export type SpotRect = { x: number, z: number, ax: number, az: number, hl: number, hd: number }

local Land = {}

Land.FRONT_Z = -250
Land.HALF_X = 320
Land.HALF_Z = 250
Land.MARGIN = 30 -- track edge -> land edge, at least (barriers, boards and floodlights fit inside)
-- The Dirt Track has no boards or floodlights: its hay bales reach about 13 studs past the dirt
-- edge round the oval's bends (15.8 round a bend tighter than r 17, where they stand out past a
-- berm: Build/TrackLayers), so 16 is enough there.
Land.DIRT_MARGIN = 16

local function R(x0: number, x1: number, z1: number): Rect
	return { x0 = x0, x1 = x1, z0 = Land.FRONT_Z, z1 = z1 }
end

Land.Tiers = {
	-- the Dirt Track's land pads stand in the yard's lawns, clear of its hay and props: the Back
	-- Field's on the back lawn behind the oval, the West and East Lots' in the corners either side
	-- of the start straight
	{ level = 0, id = nil, name = "Starter Yard", rect = R(-120, 120, -10) },
	{ level = 1, id = "l_back", name = "Back Field", rect = R(-120, 120, 75), pad = { -40, -17 }, sign = { -40, 8 } },
	{ level = 2, id = "l_west", name = "West Lot", rect = R(-190, 120, 75), pad = { -110, -150 }, sign = { -132, -140 } },
	{ level = 3, id = "l_east", name = "East Lot", rect = R(-190, 165, 75), pad = { 108, -156 }, sign = { 132, -140 } },
	{ level = 4, id = "l_farm", name = "Old Farm", rect = R(-280, 280, 170), pad = { 0, 68 }, sign = { 0, 88 } },
	{ level = 5, id = "l_hill", name = "Hillside", rect = R(-300, 300, 205), pad = { 0, 163 }, sign = { 0, 186 } },
	{ level = 6, id = "l_estate", name = "The Whole Estate", rect = R(-320, 320, 250), pad = { 0, 198 }, sign = { 0, 228 } },
} :: { Tier }
Land.MAX_LEVEL = #Land.Tiers - 1

Land.ById = {} :: { [string]: Tier }
for i, t in Land.Tiers do
	assert(t.level == i - 1, "land levels must count up from 0")
	if t.id then
		Land.ById[t.id] = t
	end
	if i > 1 then
		local a, b = Land.Tiers[i - 1].rect, t.rect
		assert(b.x0 <= a.x0 and b.x1 >= a.x1 and b.z1 >= a.z1, t.name .. " must contain the level before it")
	end
end

function Land.rect(level: number): Rect
	return Land.Tiers[math.clamp(level, 0, Land.MAX_LEVEL) + 1].rect
end

-- Land level an owned set gives: the best Land item owned, or what the owned track tier and
-- annexes need (saves from before land existed own those without the land items).
function Land.level(owned: { [string]: any }): number
	local level = 0
	for id in owned do
		local t = Land.ById[id]
		if t and t.level > level then
			level = t.level
		end
		local it = Catalog.ById[id]
		if it then
			for _, r in it.requires do
				local need = Land.ById[r]
				if need and need.level > level then
					level = need.level
				end
			end
		end
	end
	return level
end

function Land.ownedRect(owned: { [string]: any }): Rect
	return Land.rect(Land.level(owned))
end

function Land.inside(r: Rect, x: number, z: number, margin: number?): boolean
	local m = margin or 0
	return x >= r.x0 + m and x <= r.x1 - m and z >= r.z0 + m and z <= r.z1 - m
end

-- Smallest level that holds track tier `tier` (layout + half width + MARGIN); the whole estate
-- holds the Championship Circuit, which runs nearer the plot edge than MARGIN.
local trackLevels: { [number]: number } = {}
for _, t in Tracks.Tiers do
	local hw = t.width / 2
	local x0, x1, z1 = math.huge, -math.huge, -math.huge
	for _, p in Tracks.expand(t) do
		x0, x1, z1 = math.min(x0, p[1]), math.max(x1, p[1]), math.max(z1, p[2])
	end
	local level = Land.MAX_LEVEL
	local margin = if t.tier == 0 then Land.DIRT_MARGIN else Land.MARGIN
	for _, lt in Land.Tiers do
		local r = lt.rect
		if r.x0 <= x0 - hw - margin and r.x1 >= x1 + hw + margin and r.z1 >= z1 + hw + margin then
			level = lt.level
			break
		end
	end
	local r = Land.rect(level)
	assert(r.x0 <= x0 - hw - 10 and r.x1 >= x1 + hw + 10 and r.z1 >= z1 + hw + 10, t.id .. " does not fit the estate")
	trackLevels[t.tier] = level
end

function Land.trackLevel(tier: number): number
	return trackLevels[tier] or Land.MAX_LEVEL
end

-- The rect a track tier is guaranteed to own (track items require the land).
function Land.forTrack(tier: number): Rect
	return Land.rect(Land.trackLevel(tier))
end

-- Land item that comes next for an owned set (nil once the whole estate is owned).
function Land.nextTier(owned: { [string]: any }): Tier?
	return Land.Tiers[Land.level(owned) + 2]
end

-- ─────────────────────────────── spawn ───────────────────────────────
-- Beside the start line on the paddock side of the main straight, a few studs off the track,
-- facing along it (+X). On the Dirt Track it stands 9 off the edge, so the spawn mat (radius 4.5,
-- Build/Base) clears the 4-stud verge that slopes off the dirt (Build/TrackLayers). From the
-- National Circuit on the paddock side is the pit lane, so the spawn moves onto its working lane,
-- clear of the pit boxes (Trackside). Returns x, z and the height of the ground there (the pit
-- lane surface sits 0.6 up).
Land.PIT_SURFACE_Y = 0.6
function Land.spawn(tier: number, pitLane: boolean?): (number, number, number)
	local hw = Tracks.byTier(tier).width / 2
	local edge = Tracks.MAIN_STRAIGHT_Z - hw
	if tier >= 3 then
		return -4, edge - 9, if pitLane then Land.PIT_SURFACE_Y else 0
	end
	return -8, edge - (if tier == 0 then 9 else 6), 0
end

-- Bare apron between the start line and the HQ, kept free of trackside structures (Builder spot
-- search) so the spawn, its pads and the walk to the HQ stay open.
function Land.plaza(tier: number): Rect
	local hw = Tracks.byTier(tier).width / 2
	return { x0 = -30, x1 = 22, z0 = -170, z1 = Tracks.MAIN_STRAIGHT_Z - hw - 1 }
end

-- ─────────────────────────────── the paddock road ───────────────────────────────
-- Owner, 2026-11-22: "a road that starts in front of where all the cars live in their respective
-- garages so I can drive them out to the open road to roam or straight to the track". Three
-- pieces, all flush with the ground (Build/Base builds them 0.08 proud, ramps where they meet
-- something higher):
--   * the garage lane along the mouths of the garage row (Z LANE_Z0..LANE_Z1), from the east end
--     of the row to the driveway: the corridor between the vault and the garage row at the camp and
--     the workshop, or on round the north of the vault to the West Lot's driveway once that is
--     owned (Land.driveway, which runs on through the gate onto the promenade road and the island);
--   * the track link from the lane across the lawn to the main straight, west of the spawn
--     (X LINK_X0..LINK_X1, inside the bare apron the Dirt Track keeps clear), so a car joins the
--     straight 15 to 26 studs before the start/finish line (X 0) heading +X and its first crossing
--     starts a lap (owner, play-test 2026-11-23: it used to join just past the line, so the first
--     lap was wasted): onto the dirt verge on
--     the Dirt Track, up a ramp onto the asphalt (Build/TrackLayers leaves a gap in the armco
--     there), or up a ramp onto the pit lane from the National Circuit on.
Land.LANE_Z0 = -170 -- the bay openings (GarageSlots.BAY_Z1)
Land.LANE_Z1 = -162.5 -- the paddock's edge kerb is at -162 (Build/Base)
Land.LINK_X0 = -26
Land.LINK_X1 = -15 -- 7 studs west of the spawn (X -8 to tier 2, -4 on the pit lane)
Land.LINK_RAMP = 6 -- studs of ramp up to a raised surface at the link's end
Land.VERGE_IN = 3.2 -- Dirt Track: the link stops this far past the dirt edge, where the verge rises past it

local function stageGroup(stage: number): number
	return math.clamp(stage, 0, 2) + 1
end

-- The lane along the garage row's mouths.
function Land.garageLane(tier: number, stage: number): Rect
	local west = if tier >= 1 or stageGroup(stage) == 3 then -142 else -96
	return { x0 = west, x1 = 71, z0 = Land.LANE_Z0, z1 = Land.LANE_Z1 }
end

export type Link = { rect: Rect, rampZ: number?, topY: number } -- rampZ: the ramp starts here (nil = none; it may start back in the lane)
-- The track link for a track tier; `pitLane`: the pit lane is built (tier 3 on), so it ends on the
-- pit lane's outer edge. Its far end meets a surface `topY` up (TrackPath.SURFACE_Y on asphalt
-- and the pit lane; the lawn under the Dirt Track's verge).
function Land.trackLink(tier: number, pitLane: boolean?): Link
	local hw = Tracks.byTier(tier).width / 2
	local edge = Tracks.MAIN_STRAIGHT_Z - hw
	local z1, rampZ, topY
	if tier == 0 then
		z1, rampZ, topY = edge - Land.VERGE_IN, nil, 0
	elseif tier >= 3 and pitLane then
		-- the pit lane's outer edge (Build/Trackside); on the Championship Circuit the strip is 3.5
		-- deep, so the ramp starts back in the garage lane
		z1 = edge - 13
		rampZ, topY = z1 - Land.LINK_RAMP, Land.PIT_SURFACE_Y
	else
		z1 = edge
		rampZ, topY = z1 - Land.LINK_RAMP, Land.PIT_SURFACE_Y
	end
	return { rect = { x0 = Land.LINK_X0, x1 = Land.LINK_X1, z0 = Land.LANE_Z1, z1 = z1 }, rampZ = rampZ, topY = topY }
end

-- Where the garage's "Drive outside" (Services/Garage, the drive chooser) puts a car parked in its
-- bay: on the garage lane in front of the bay's mouth, across the lane's middle, nose along it to
-- the west, the way to the gate (the lane's west end meets the driveway at every stage). "Take to
-- track" puts the car on the start line instead, so no bay faces the track link any more.
-- Plot-local x, z and the heading (yaw, as GarageSlots: 180 = nose to the track, 90 = nose to -X,
-- -90 = nose to +X, 0 = nose to the promenade fence).
function Land.driveOutSpot(bayX: number): (number, number, number)
	return bayX, (Land.LANE_Z0 + Land.LANE_Z1) / 2, 90
end

-- "Drive outside" for every vehicle not parked in its own bay (the bike rack and the stands, the
-- overflow rows, the Robux corner, the Aero-Formula's plinth): one shared spot in the driveway's
-- throat behind the gate (Land.gateDriveway's first rect, X -113..-77, Z -250..-199), nose to the
-- gate, so the car drives straight out onto the promenade road. Three lanes side by side, tried in
-- order (Services/Garage takes the first with no vehicle standing in it); each holds the widest
-- and longest car (the Apex Hypercar, 10.2 x 19) inside the throat and through the 28-wide gate.
-- Buy pads, light poles and displays keep out of the driveway, so nothing else stands there.
Land.GATE_SPOTS = {
	{ x = -95, z = -224, yaw = 0 },
	{ x = -103, z = -224, yaw = 0 },
	{ x = -87, z = -224, yaw = 0 },
} :: { { x: number, z: number, yaw: number } }

-- ─────────────────────────────── by the start line ───────────────────────────────
-- Owner, 2026-11-22: "the running shoes are out of the way and not obvious to buy... move a small
-- running shoe cart out by the start". While the track has no pit lane (tiers 0..2) a janky shoe
-- cart (Build/Facility ShoeCart) stands just ahead and to the left of the spawn, its buy pad in
-- front of it (the shoes take turns on it: Running Shoes, Trail Runners, Carbon Spikes); from the
-- National Circuit on the pit lane takes that ground and the shoes go back inside the HQ.
-- The pit crews from the National Circuit on (Build/Trackside pitCrew): on the pit lane at the two
-- east pit boxes (X 17 and 51), the lollipop man at the box's centre and the six round the car
-- stepped out toward the box's outer end (`dx`), clear of the track link's end on the pit lane
-- (X LINK_X0..LINK_X1, west of the line since 2026-11-23) and of the spawn (X -4).
Land.PIT_CREW = { boxes = { 17, 51 }, dx = { -1.6, 0.7, 3, 5.3, 7.6, 9.9 }, halfWidth = 0.8 }
function Land.pitCrewXs(): { number }
	local out: { number } = {}
	for _, gx in Land.PIT_CREW.boxes do
		local side = if gx > 0 then 1 else -1
		table.insert(out, gx) -- the lollipop man
		for _, dx in Land.PIT_CREW.dx do
			table.insert(out, gx + side * dx)
		end
	end
	return out
end

Land.SHOE_MAX_TIER = 2
Land.SHOE_CART = { x = -3, z = -160.25, w = 6.4, d = 2.5, yaw = 0 } -- centre, size; faces +Z (the track)
Land.SHOE_PAD = { -3, -154 }

-- Fixed things by the start line at a track tier (the track link, the bike rack, the shoe cart),
-- as plot-local rects: structure spots, trackside dressing, pads and light poles keep off them.
function Land.frontRects(tier: number): { Rect }
	local out: { Rect } = {}
	table.insert(out, Land.trackLink(tier).rect)
	if tier <= GarageSlots.FRONT_MAX_TIER then
		table.insert(out, GarageSlots.standRect(GarageSlots.standsFor(tier)))
	end
	if tier <= Land.SHOE_MAX_TIER then
		local c = Land.SHOE_CART
		table.insert(out, { x0 = c.x - c.w / 2, x1 = c.x + c.w / 2, z0 = c.z - c.d / 2, z1 = c.z + c.d / 2 })
	end
	return out
end

-- Is plot-local (x, z) within `pad` studs of one of the front rects (track link, bike rack, shoe
-- cart)? Trackside dressing (boards, banners, floodlights) and the structure spots keep off them.
function Land.onFront(tier: number, x: number, z: number, pad: number): boolean
	for _, r in Land.frontRects(tier) do
		if x > r.x0 - pad and x < r.x1 + pad and z > r.z0 - pad and z < r.z1 + pad then
			return true
		end
	end
	return false
end

-- Is plot-local (x, z) within `pad` studs of the paddock road or one of the front rects?
function Land.onRoad(tier: number, stage: number, x: number, z: number, pad: number): boolean
	for _, r in Land.driveway(tier, stage) do
		if x > r.x0 - pad and x < r.x1 + pad and z > r.z0 - pad and z < r.z1 + pad then
			return true
		end
	end
	for _, r in Land.frontRects(tier) do
		if x > r.x0 - pad and x < r.x1 + pad and z > r.z0 - pad and z < r.z1 + pad then
			return true
		end
	end
	return false
end

-- ─────────────────────────────── floors ───────────────────────────────
-- Floor tops inside the enterable HQ buildings (Build/Facility builds them at these heights and
-- pads inside stand on them).
Land.FLOOR_TRAILER = 0.4
Land.FLOOR_CONTAINER = 0.5
Land.FLOOR_WORKSHOP = 0.3
Land.FLOOR_FACTORY = 0.4

-- ─────────────────────────────── buy pad homes ───────────────────────────────
-- Fixed homes per HQ stage group (0 = container camp, 1 = workshop, 2 = factory and up). Items
-- that share a home are a strict requirement chain, so only one of them is ever up at a time
-- (t_junk -> t_startline -> t_kart, t_cones -> t_hay, a_driver1 -> ... -> a_driver5, ...).
type Home = { number } -- {x, z, y}
local FT, FW, FF = Land.FLOOR_TRAILER, Land.FLOOR_WORKSHOP, Land.FLOOR_FACTORY

local ROLE: { [string]: string } = {
	shoes1 = "shoes",
	shoes2 = "shoes",
	shoes3 = "shoes",
	a_driver1 = "driver",
	a_driver2 = "driver",
	a_driver3 = "driver",
	a_driver4 = "driver",
	a_driver5 = "driver",
	t_crew = "crew",
}

-- Vehicles have no stage home: each car's pad stands in the mouth of its own bay of the fixed
-- garage row and each bike's in front of its stand (Config/GarageSlots), at every stage (see
-- vehicleHome below). The shoes stand at the shoe cart while it is up (SHOE_CART).
local STAGE_HOMES: { [string]: { Home } } = {
	-- stage 0: inside the trailer (shoe shelf, driver desk). Stage 1: the workshop's back room.
	-- Stage 2+: the factory hall, on the lines of the garage partitions so the walk from the
	-- entrance and every bay's open back stays clear.
	shoes = { { -48, -215, FT }, { -22, -206, FW }, { -56, -206, FF } },
	driver = { { -29, -214, FT }, { -11, -206, FW }, { -42, -206, FF } },
	crew = { { 106, -189, 0 }, { 19, -206, FW }, { -28, -206, FF } }, -- camp: east of the garage row
	-- facility kit, where it is built: the chairs and the lamp east of the garage row (the garage
	-- lane runs along the bays' mouths), the tools under the camp gazebo (toward its open front, the
	-- rim clear of the folding table's legs at Z -213.4, Build/Facility), then east of the row
	f_chair = { { 79.5, -179, 0 }, { 79.5, -179, 0 }, { 79.5, -179, 0 } },
	f_lamp = { { 96, -178, 0 }, { 96, -178, 0 }, { 96, -178, 0 } },
	f_tools = { { 27, -208.5, 0 }, { 78, -166, 0 }, { 78, -166, 0 } },
	f_workshop = { { -6, -212, 0 }, { -6, -212, 0 }, { -6, -212, 0 } },
	f_bay2 = { { -35, -205, 0 }, { -35, -205, 0 }, { -84, -184, 0 } }, -- behind the bay it builds
	f_emblem = { { 8, -206, FW }, { 8, -206, FW }, { -14, -206, FF } },
	f_factory = { { -16, -216, FW }, { -16, -216, FW }, { -16, -216, FW } },
	-- the building itself: floor 2 -> glass -> floor 3 -> floor 4 -> sky lounge, and the roof's
	-- hospitality deck and helipad: on the floor directly under what they build (BUILDING_HOMES
	-- below; owner, play-test 2026-11-23: "pads on the ground floor sell third-floor items").
	f_lobby = { { 0, -243, 0 }, { 0, -243, 0 }, { 0, -243, 0 } },
	f_ribbon = { { 28, -206, FF }, { 28, -206, FF }, { 28, -206, FF } },
	f_lake = { { 0, -243, 0 }, { 0, -243, 0 }, { 0, -243, 0 } },
	-- inside the gate, east of the driveway's throat
	f_door = { { -73, -242, 0 }, { -73, -242, 0 }, { -73, -242, 0 } },
	-- annexes: in front of (track side of) where each one is built
	f_sim = { { 88, -192, 0 }, { 88, -192, 0 }, { 88, -192, 0 } }, -- by the doorway (X 93.5..98.5)
	f_windtunnel = { { 160, -182, 0 }, { 160, -182, 0 }, { 160, -182, 0 } },
	f_museum = { { 258, -178, 0 }, { 258, -178, 0 }, { 258, -178, 0 } },
}

-- The building's pads from the factory on (stage 2+), each on the floor directly under what it
-- builds, so the owner climbs to the top to grow the building (play-test 2026-11-23):
--   * the next storey (floor 2, the glass for the storeys, floor 3, floor 4, the sky lounge) on
--     the current top floor: the factory hall's pad in the dead-end pocket under the stair core's
--     first landing (Build/Facility keeps it empty), each storey's in its lobby room at NEXT_PAD,
--     north of the stair's arrival (Build/Facility lobbyRoom: clear of the reception desk, the
--     lounge's rug and sofas and the walk out of the arrival at X 50..61, Z -209.6..-201);
--   * the rooftop hospitality deck and the helipad on the top storey too, at ROOF_PAD beside it.
-- Never on the walk to the stair's foot at X 12..21 (tools/test_facility checks every one stands
-- clear of anything that collides, on a floor the stairs reach). Pad y is the carpet's top.
local NEXT_PAD = { 42, -190 }
local ROOF_PAD = { 53, -190 }
local POCKET = { 56.15, -214.55 }
-- Upper storeys at an HQ stage (Build/Facility storeys: stage 2 is the hall alone, stage 6's sky
-- lounge stands on floor 4's roof).
function Land.hqStoreys(stage: number): number
	return math.clamp(stage - 2, 0, 3)
end
-- The carpet top of upper storey f (1 = floor 2), as Build/Facility storey builds it.
function Land.storeyFloorY(f: number): number
	return GarageSlots.HQ_GROUND_H + (f - 1) * GarageSlots.HQ_FLOOR_H + 0.9
end
local NEXT_FLOOR: { [string]: boolean } = { f_floor2 = true, f_glass = true, f_floor3 = true, f_floor4 = true, f_skylounge = true }
local ROOFTOP: { [string]: boolean } = { f_hospitality = true, f_helipad = true }
local function buildingHome(id: string, stage: number): Spot?
	if not (NEXT_FLOOR[id] or ROOFTOP[id]) then
		return nil
	end
	local n = Land.hqStoreys(stage)
	if n == 0 then
		-- the factory hall alone (floor 2 is the only one for sale; it needs the factory, and the
		-- rooftop items need floor 3): the hall's pocket
		return { x = POCKET[1], z = POCKET[2], y = Land.FLOOR_FACTORY }
	end
	local p = if ROOFTOP[id] then ROOF_PAD else NEXT_PAD
	return { x = p[1], z = p[2], y = Land.storeyFloorY(n) }
end
Land.buildingHome = buildingHome

-- A vehicle's pad: in its bay's mouth, in front of the car's ghost (on the building's floor where
-- the building covers the bay, on the ground where the bay is only staked out), or on the track
-- side of its bike stand; the Sky Shuttle's on the rooftop helipad. The layout doesn't know what is
-- owned, so a car pad's y here is the
-- building's alone: BuyPads stands it on GarageSlots.vehiclePadY with the owned set (the Second
-- Garage Bay's lean-to floor under the Formula 2's pad), the rule the ghost uses too.
local function vehicleHome(vehicle: string, stage: number, tier: number): Spot?
	if vehicle == "Helicopter" then
		-- the Sky Shuttle's pad stands on the rooftop helipad (BuyPads shows it once the helipad
		-- is built), from the stage it can stand
		if stage < GarageSlots.HELIPAD_STAGE then
			return nil
		end
		local x, z, y = GarageSlots.helipadPad(stage)
		return { x = x, z = z, y = y }
	end
	local bay = GarageSlots.BayOf[vehicle]
	if bay then
		return { x = bay.x, z = GarageSlots.PAD_Z, y = GarageSlots.vehiclePadY(vehicle, stage, nil) }
	end
	local row = GarageSlots.rowOf(vehicle, tier)
	local st = GarageSlots.standOf(vehicle, tier)
	if row and st then
		return { x = st.x, z = row.padZ, y = 0 }
	end
	return nil
end
Land.vehicleHome = vehicleHome

-- Track structures with a reserved spot: the pad stands on the spot itself (kept clear until the
-- structure is bought, then the structure appears right there).
local SPOT_OF: { [string]: string } = {
	t_chairs = "chairs",
	t_sign1 = "sign1",
	t_bleach1 = "bleach1",
	t_stand1 = "stand1",
	t_stand2 = "stand2",
	t_stand3 = "stand3",
	t_screen = "screen",
	t_tower = "tower",
}

-- Other track items stand on the infield beside the lap, at these lap fractions (0 = start line).
-- Close to the start/finish first so the walk from the spawn stays short.
local LAP_AT: { [string]: number } = {
	t_kerbs = 0.06,
	t_tyrewall = 0.94,
	t_boards1 = 0.12,
	t_gravel = 0.88,
	t_armco = 0.18,
	t_lights = 0.03,
	t_banners = 0.82,
	t_pitlane = 0.97,
	t_runoff = 0.24,
	t_led = 0.76,
	t_foam = 0.3,
	t_flood = 0.7,
	t_bridge = 0.09,
	t_fence = 0.36,
	t_podium = 0.91,
	t_nightrig = 0.64,
	t_arch = 0.42,
	t_harbour = 0.58,
}

-- When an item can be up for sale: track tier and HQ stage bounds from the requirement chains
-- (an item needing the Kart Circuit shows from tier 1; one the Club Circuit needs, only below 2).
type Bounds = { t0: number, t1: number, s0: number, s1: number }
local bounds: { [string]: Bounds } = {}
do
	local lo: { [string]: { number } } = {}
	local function minOf(id: string): { number }
		local hit = lo[id]
		if hit then
			return hit
		end
		local t, st = 0, 0
		for _, r in Catalog.ById[id].requires do
			local e = Catalog.ById[r].effects
			local m = minOf(r)
			t = math.max(t, m[1], e.trackTier or 0)
			st = math.max(st, m[2], e.facilityStage or 0)
		end
		lo[id] = { t, st }
		return lo[id]
	end
	for _, it in Catalog.Items do
		local m = minOf(it.id)
		bounds[it.id] = { t0 = m[1], t1 = 4, s0 = m[2], s1 = 6 }
	end
	-- an item with trackTier T (or facilityStage S) is bought below it, and so is everything it needs
	local function cap(id: string, t: number, st: number)
		local b = bounds[id]
		if t < b.t1 or st < b.s1 then
			b.t1, b.s1 = math.min(b.t1, t), math.min(b.s1, st)
			for _, r in Catalog.ById[id].requires do
				cap(r, b.t1, b.s1)
			end
		end
	end
	for _, it in Catalog.Items do
		local e = it.effects
		if e.trackTier then
			cap(it.id, e.trackTier - 1, 6)
		end
		if e.facilityStage then
			cap(it.id, 4, e.facilityStage - 1)
		end
	end
end

-- Can `id` be up for sale on a plot at this track tier and HQ stage?
function Land.canShow(id: string, tier: number, stage: number): boolean
	local b = bounds[id]
	return b ~= nil and tier >= b.t0 and tier <= b.t1 and stage >= b.s0 and stage <= b.s1
end

-- The track upgrade's pad by the spawn first sells one of the items that upgrade needs.
local TRACK_UP_LEAD: { [number]: string } = { [1] = "t_kerbs", [2] = "t_lights", [3] = "t_foam" }

-- The pit lane (National Circuit on) has a grass verge falling from its paddock-side edge to the
-- lawn over PIT_VERGE studs (Build/TrackEdge VERGE_W), so a car can drive up onto it anywhere. A
-- fixed home whose pad would stand on that verge steps back toward the paddock until its rim
-- (PAD_R) clears the verge's foot (tools/check_tracks.luau checks every pad beside the lane).
local PIT_VERGE = 4.5
-- Plot-local |X| of the pit lane's entry and exit taper tips: Build/TrackEdge PIT_HALF + PIT_TAPER
-- (shared config cannot require the server module; tools/check_tracks.luau asserts they match).
Land.PIT_REACH = 176
local PAD_R = 4.5
local function laneOuterZ(tier: number): number
	return Tracks.MAIN_STRAIGHT_Z - Tracks.byTier(tier).width / 2 - 13 -- pit lane outer edge (Build/Trackside)
end
local function offPitVerge(tier: number, s: Spot): Spot
	local foot = laneOuterZ(tier) - PIT_VERGE - PAD_R
	if tier >= 3 and s.z > foot and s.z < laneOuterZ(tier) then
		return { x = s.x, z = foot, y = s.y }
	end
	return s
end

-- Track items with a home of their own at a tier: the pit lane by the east end of the strip
-- between the garage lane and the straight, the podium and the footbridge where they are built.
local TIER_HOMES: { [string]: { [number]: { number } } } = {
	t_pitlane = { [3] = { 100, -161 } },
	t_podium = { [4] = { -130, -176 } },
	t_bridge = { [4] = { 130, -166 } },
	-- Yard Lights: by the east paddock pole they put up (the Dirt Track's is in DIRT_HOMES), off the
	-- garage lane; east of the garage row once the pit lane takes the strip. On the Kart and Club
	-- Circuits the Folding Chairs' spot (Build/Builder) reaches down to Z -153, so the pad stands
	-- back against the paddock's edge kerb (Z -162), its rim clear of the chairs
	-- (tools/test_trackside_pads.luau checks every fixed home against the real spots).
	t_yardlights = { [1] = { 32, -158 }, [2] = { 32, -158 }, [3] = { 109, -177 }, [4] = { 108, -174 } },
}

-- The track upgrade pad's Z by the start line on the Kart and Club Circuits: its rim (4) two studs
-- short of the armco line (track edge - 5).
function Land.trackUpZ(tier: number): number
	return Tracks.MAIN_STRAIGHT_Z - Tracks.byTier(tier).width / 2 - 5 - 2 - 4
end

local function spawnPads(tier: number): { [string]: Spot }
	local out: { [string]: Spot } = {}
	-- (none on the Dirt Track: its pads have homes round the yard, DIRT_HOMES)
	if tier >= 1 and tier <= 2 then
		-- x 18: clear of the Club Circuit's sponsor banner, which stands in the plaza (Build/Trackside);
		-- its rim 2 studs short of the armco line and the sponsor boards behind it (track edge - 5,
		-- Build/TrackLayers STRAIGHT_BARRIER), like the bike pads (tools/test_progress.luau)
		out.trackUp = { x = 18, z = Land.trackUpZ(tier), y = 0 }
	elseif tier >= 3 then
		-- east of the garage row, by the east end of the strip (the garage lane takes the rest)
		out.trackUp = offPitVerge(tier, { x = 111, z = -162, y = 0 })
	end
	return out
end

-- The buy pads by the start line while the bike rack stands there (Kart and Club Circuits and the
-- Dirt Track): the track upgrade's, the bikes' and the shoe cart's. Build/Trackside keeps its
-- boards and banners off them. Plot-local {x, z}.
local frontPadCache: { [number]: { { number } } } = {}
function Land.frontPads(tier: number): { { number } }
	local hit = frontPadCache[tier]
	if hit then
		return hit
	end
	local out: { { number } } = {}
	if tier <= GarageSlots.FRONT_MAX_TIER then
		local up = spawnPads(tier).trackUp
		if up then
			table.insert(out, { up.x, up.z })
		end
		local row = GarageSlots.standsFor(tier)
		for _, st in row.stands do
			table.insert(out, { st.x, row.padZ })
		end
	end
	if tier <= Land.SHOE_MAX_TIER then
		table.insert(out, { Land.SHOE_PAD[1], Land.SHOE_PAD[2] })
	end
	frontPadCache[tier] = out
	return out
end

-- Robux pads: all of them together in the Robux corner (owner, 2026-11-22: "add the flying car
-- green disk and the other robux stuff in the corner of the paddock"), the south-east corner of
-- the paddock by the promenade fence, beside the Aero-Formula on its plinth (GarageSlots.AERO):
-- a column of four along the fence-side edge of the walk down past the sim room, the same at every
-- track tier and HQ stage, with the Robux cars' showcases beside them (the Aero-Formula's plinth,
-- the Apex Hypercar west of it: GarageSlots.HYPER_CORNER). None in front of the garages or on the
-- walk to the HQ.
Land.ROBUX_CORNER = { { 113, -241 }, { 113, -230 }, { 113, -219 }, { 113, -208 } }
function Land.robuxHomes(_tier: number, _stage: number): { Spot }
	local list: { Spot } = {}
	for _, p in Land.ROBUX_CORNER do
		table.insert(list, { x = p[1], z = p[2], y = 0 })
	end
	return list
end

-- ─────────────────────────────── keep-outs ───────────────────────────────
-- Plot-local rects pads must stay out of for a (tier, stage): buildings (owned or not, so a
-- purchase never moves a pad), the door approach, the old vault spot, the pit lane and its crew.
local function rect(x0: number, x1: number, z0: number, z1: number): Rect
	return { x0 = x0, x1 = x1, z0 = z0, z1 = z1 }
end

-- The driveway: the way a car takes from the apron by the track to the gate in the promenade
-- fence (the owner door, World.DOOR_LOCAL_X) and out onto the promenade road. Kept clear of pads,
-- Yard Lights poles and parked displays. The throat runs from the gate to Z -199 (clear of the
-- old vault spot and the garage row); from the apron a car reaches it between the old vault spot
-- and the garage row while the camp or the workshop stands, or round the west of the old vault
-- spot on the West Lot (the
-- factory's tyre store fills the gap by the garage row, so the Factory Floor requires the West
-- Lot, and every circuit from the Kart Circuit on owns it). The garage lane and the track link (see
-- the paddock road above) are part of it; `Land.gateDriveway` is the rest (from the gate to the
-- garage apron).
function Land.gateDriveway(tier: number, stage: number): { Rect }
	local out: { Rect } = {
		rect(-113, -77, -250, -199), -- the throat behind the gate
	}
	local g = stageGroup(stage)
	if g <= 2 then
		table.insert(out, rect(-96, -71, -201, -158)) -- between the old vault spot and the garage row
	end
	if tier >= 1 or g == 3 then
		table.insert(out, rect(-186, -113, -234, -201)) -- along the front, west of the throat
		table.insert(out, rect(-186, -142, -201, -158)) -- west of the old vault spot and the podium
	end
	return out
end

function Land.driveway(tier: number, stage: number): { Rect }
	local out = Land.gateDriveway(tier, stage)
	table.insert(out, Land.garageLane(tier, stage)) -- along the bays' mouths
	table.insert(out, Land.trackLink(tier).rect) -- to the track
	return out
end

function Land.keepOuts(tier: number, stage: number): { Rect }
	local out: { Rect } = {
		rect(-116, -100, -194, -173), -- the old Team Vault spot: empty since 2026-11-22, kept so no pad moves
		rect(72, 104, -223, -197), -- simulator room
		rect(121, 199, -213, -187), -- wind tunnel
		rect(220, 296, -227, -183), -- museum
	}
	-- the fixed garage row (a bay can stand anywhere on it at any stage), the bike stands (the
	-- motorbike's at every tier), the shoe cart and the track link by the start line, and the
	-- Aero-Formula's plinth
	table.insert(out, rect(-71, 71, -201, -169))
	if tier > GarageSlots.FRONT_MAX_TIER then
		local sr = GarageSlots.standRect(GarageSlots.STANDS_HQ)
		table.insert(out, rect(sr.x0 - 1, sr.x1 + 1, sr.z0 - 1, sr.z1 + 1))
	end
	local ms = GarageSlots.standRect(GarageSlots.STANDS_MOTO) -- the motorbike's, at every tier
	table.insert(out, rect(ms.x0 - 1, ms.x1 + 1, ms.z0 - 1, ms.z1 + 1))
	for _, r in Land.frontRects(tier) do
		table.insert(out, r)
	end
	local a = GarageSlots.AERO
	table.insert(out, rect(a.x - a.d / 2 - 1, a.x + a.d / 2 + 1, -250, a.z + a.d / 2 + 1))
	local hc = GarageSlots.HYPER_CORNER -- the Apex Hypercar's showcase in the Robux corner
	table.insert(out, rect(hc.x - hc.w / 2, hc.x + hc.w / 2, hc.z - hc.l / 2, hc.z + hc.l / 2))
	local g = stageGroup(stage)
	if g == 1 then
		table.insert(out, rect(-59, -21, -223, -205)) -- trailer
		table.insert(out, rect(19, 35, -217, -203)) -- gazebo (the tool station)
	elseif g == 2 then
		table.insert(out, rect(-29, 29, -223, -169)) -- workshop
	else
		table.insert(out, rect(-71, 71, -229, -169)) -- factory
		table.insert(out, rect(-19, 19, -239, -228)) -- lobby
		table.insert(out, rect(-67, -21, -248, -238)) -- reflecting pool
		table.insert(out, rect(21, 67, -248, -238))
		table.insert(out, rect(-97, -70, -199, -169)) -- tyre store (the second bay's annex)
	end
	for _, r in Land.driveway(tier, stage) do
		table.insert(out, r)
	end
	-- pit-side kit east of the garage row (chairs, lamp, then the tools)
	table.insert(out, rect(75, 85, -183, -177))
	table.insert(out, rect(93, 99, -181, -175))
	if g >= 2 then
		table.insert(out, rect(71, 85, -169, -164)) -- tools
	end
	if tier >= 3 then
		local hw = Tracks.byTier(tier).width / 2
		local ze = Tracks.MAIN_STRAIGHT_Z - hw
		-- pit lane and wall, and the entry and exit tapers (the pit crews stand on their boxes)
		table.insert(out, rect(-(Land.PIT_REACH + 2), Land.PIT_REACH + 2, ze - 14, ze + 1))
	end
	if tier >= 4 then
		table.insert(out, rect(-141, -119, -181, -171)) -- podium
		local hw = Tracks.byTier(tier).width / 2
		table.insert(out, rect(140, 160, Tracks.MAIN_STRAIGHT_Z - hw - 22, Tracks.MAIN_STRAIGHT_Z + hw + 16)) -- footbridge
	end
	return out
end

-- ─────────────────────────────── layout ───────────────────────────────
local PAD_R = 4 -- buy pad radius (BuyPads PAD_D / 2)
local PAD_GAP = 11 -- centre to centre, at least
local TRACK_CLEAR = 30 -- generic pads: studs beyond the track edge (clears barriers, boards, lights)

type Track = { pts: { { number } }, cum: { number }, length: number, hw: number }
local trackCache: { [number]: Track } = {}
local function trackOf(tier: number): Track
	local hit = trackCache[tier]
	if hit then
		return hit
	end
	local t = Tracks.byTier(tier)
	local pts = Tracks.expand(t)
	local cum = { 0 }
	for i = 2, #pts + 1 do
		local a, b = pts[i - 1], pts[(i - 1) % #pts + 1]
		cum[i] = cum[i - 1] + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
	end
	local tr = { pts = pts, cum = cum, length = cum[#cum], hw = t.width / 2 }
	trackCache[tier] = tr
	return tr
end

-- Distance from (x, z) to the track centreline (polyline segments).
function Land.distToTrack(tier: number, x: number, z: number): number
	local tr = trackOf(tier)
	local pts = tr.pts
	local best = math.huge
	for i = 1, #pts do
		local a, b = pts[i], pts[i % #pts + 1]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local vx, vz = x - a[1], z - a[2]
		local dd = dx * dx + dz * dz
		local u = if dd < 1e-9 then 0 else math.clamp((vx * dx + vz * dz) / dd, 0, 1)
		local ex, ez = vx - dx * u, vz - dz * u
		local d = ex * ex + ez * ez
		if d < best then
			best = d
		end
	end
	return math.sqrt(best)
end

-- Point `frac` of the way round the lap, its unit direction of travel.
local function lapPoint(tier: number, frac: number): (number, number, number, number)
	local tr = trackOf(tier)
	local d = (frac % 1) * tr.length
	local pts, cum = tr.pts, tr.cum
	for i = 1, #pts do
		if cum[i + 1] >= d then
			local a, b = pts[i], pts[i % #pts + 1]
			local seg = cum[i + 1] - cum[i]
			local u = if seg > 1e-9 then (d - cum[i]) / seg else 0
			local dx, dz = (b[1] - a[1]) / math.max(seg, 1e-9), (b[2] - a[2]) / math.max(seg, 1e-9)
			return a[1] + (b[1] - a[1]) * u, a[2] + (b[2] - a[2]) * u, dx, dz
		end
	end
	local p = pts[1]
	return p[1], p[2], 1, 0
end

local function inRect(r: Rect, x: number, z: number, pad: number): boolean
	return x > r.x0 - pad and x < r.x1 + pad and z > r.z0 - pad and z < r.z1 + pad
end

local function inSpot(s: SpotRect, x: number, z: number, pad: number): boolean
	local dx, dz = x - s.x, z - s.z
	local along = dx * s.ax + dz * s.az
	local across = -dx * s.az + dz * s.ax
	return math.abs(along) < s.hl + pad and math.abs(across) < s.hd + pad
end

-- ─────────────────────────────── Dirt Track yard ───────────────────────────────
-- Fixed props round the Dirt Track (Build/TrackLayers builds them here): plot-local centre and
-- the radius they fill. Every one is clear of the track's dressing (hay, tyre markers, berms,
-- tape) and of the land the next lots add.
export type DirtProp = { x: number, z: number, r: number }
Land.DirtProps = {
	sign = { x = -34, z = -95, r = 6 }, -- the yard's hand-painted sign in the west bend's infield, facing the spawn
	announcer = { x = -16, z = -40, r = 4.5 }, -- scaffold announcer stand behind the back straight
	tabletop = { x = -90, z = -36, r = 12 }, -- dirt tabletop jump in the back lawn, off the oval
	puddle = { x = -6, z = -84, r = 3 }, -- in the infield
	-- broken picket fence, in two halves, by the west fence: clear of the driveway (Land.driveway)
	-- and over a stud off the West Lot pad's rim (tools/test_trackside_pads)
	fenceW = { x = -113.5, z = -156.5, r = 5.5 },
	fenceE = { x = -102.5, z = -156.5, r = 5.5 },
	marshalNE = { x = 74, z = -136, r = 2.5 }, -- marshal posts outside the bends, past the hay: turn 1's entry and exit
	marshalSE = { x = 74, z = -54, r = 2.5 },
	marshalNW = { x = -74, z = -136, r = 2.5 }, -- and the last bend's exit
} :: { [string]: DirtProp }

-- The junk on the yard until Clear the Junk: centre, radius, heading and what is dumped there.
-- Two infield piles stand where the Folding Chairs go later, clear of their pad.
export type DirtJunk = { x: number, z: number, r: number, yaw: number, kind: string }
Land.DirtJunk = {
	{ x = -6, z = -104, r = 4.5, yaw = 20, kind = "tyres" },
	{ x = -22, z = -106, r = 3.5, yaw = 35, kind = "trolley" },
	{ x = -86, z = -95, r = 4, yaw = 0, kind = "drums" },
	{ x = -100, z = -20, r = 3.5, yaw = 15, kind = "door" },
	{ x = 60, z = -50, r = 3, yaw = 90, kind = "bags" },
	{ x = -74, z = -51, r = 3, yaw = 60, kind = "loose" },
	{ x = 48, z = -156, r = 4, yaw = 10, kind = "drum" }, -- (east of the Yard Lights' pad)
	{ x = -60, z = -153, r = 5.5, yaw = -25, kind = "pallet" }, -- (west of the bike rack)
	{ x = 80, z = -151, r = 3.5, yaw = 40, kind = "door" },
	{ x = -60, z = -22, r = 3, yaw = -30, kind = "bags" },
} :: { DirtJunk }

-- Yard Lights (t_yardlights, Build/YardLights) on the Dirt Track: where its poles and generator
-- stand. A pole is {x, z, facing x, facing z}: its two lamp heads face that point and away from
-- it. The lap poles stand in the infield near the two bend centres, outside both bends (on the
-- drums' and the bags' old spots: the lights need the junk cleared), behind the back straight and
-- in the back lawn, every one at least 16 studs from the centreline (clear of the tape, tyre
-- markers and hay); the paddock poles either side of the plaza, the generator by the east one. Land.yardLights checks them again, and they count as
-- yard props (Land.DirtLights) so the dressing, the spots and the pads keep off them.
local DIRT_POLES: { { number } } = {
	{ -22, -95, -45, -95 }, -- the infield, near the centres of the two bends
	{ 26, -95, 45, -95 },
	{ -86, -95, -70, -95 }, -- outside the west bend, where the drums were
	{ 86, -95, 70, -95 }, -- outside the east bend
	{ 60, -50, 48, -62 }, -- off the back straight's east end, where the bags were
	{ 16, -46, 16, -62 }, -- behind the back straight, by the announcer
	{ -60, -22, -62, -42 }, -- the back lawn by the tabletop, where the other bags were
}
-- Paddock poles up to the Club Circuit: west and east of the plaza, then by the old Team Vault spot and out
-- by the East Lot's pad. From the National Circuit: on the strip between the pit lane and the HQ,
-- clear of the pads on it.
-- (2026-11-22: off the garage lane and the track link, west of the bike rack; from the National
-- Circuit on, with the pit lane right in front of the garage lane, the string runs east of the
-- garage row and the west pole stands only where the strip is deep enough)
local PADDOCK_LOW: { { number } } = { { -52, -158, -52, -140 }, { 26, -158, 26, -140 }, { -90, -155, -90, -140 }, { 84, -160, 84, -140 } }
local PADDOCK_HIGH: { { number } } = { { -66, -159.2, -66, -140 }, { 88, -165.5, 88, -150 }, { 114, -184, 100, -170 } }
-- the generator: by the east paddock pole (from the National Circuit on, south-east of it, its
-- pallet clear of the Pit Lane pad's home at (100, -164): tools/test_trackside_pads)
local GEN_LOW, GEN_HIGH = { 20, -157.5 }, { 92, -169 }
local CAMP_POLE = { 6, -214, -20, -214 } -- behind the kart bays, between the trailer and the gazebo, while the camp stands
local POLE_R, GEN_R = 1.2, 2.2 -- footprint radius: the post and its sandbags; the generator on its pallet

Land.DirtLights = {} :: { DirtProp }
for _, p in DIRT_POLES do
	table.insert(Land.DirtLights, { x = p[1], z = p[2], r = POLE_R })
end
for _, p in PADDOCK_LOW do
	table.insert(Land.DirtLights, { x = p[1], z = p[2], r = POLE_R })
end
table.insert(Land.DirtLights, { x = GEN_LOW[1], z = GEN_LOW[2], r = GEN_R })

-- Dirt Track pad homes, spread round the yard so the next upgrade takes a walk to find. Items
-- that share one are a requirement chain: Clear the Junk among the junk in the infield, the
-- start line (then the Kart Circuit) by the spawn, the cones (then the hay) out past the east bend.
-- The chairs and the sponsor sign stand on their Builder spots; their homes here are only for a
-- plot whose spots could not be found.
local DIRT_HOMES: { [string]: { number } } = {
	t_junk = { 8, -96 },
	t_startline = { 22, -147 }, -- east of the track link
	t_kart = { 22, -147 },
	t_cones = { 78, -70 },
	t_hay = { 78, -70 },
	t_chairs = { -100, -59 },
	t_sign1 = { -76, -20 },
	t_yardlights = { 32, -153 },
}

Land.DirtHomes = DIRT_HOMES -- read-only: tools/test_progress.luau checks them against the track
Land.DirtPoles = DIRT_POLES

-- True when plot-local (x, z) is within `pad` studs of a Dirt Track prop, Yard Lights pole, junk
-- pile or pad (the homes above and the land pads up to the East Lot). Build/TrackLayers keeps its dressing off
-- them. Build/Builder keeps the structure spots off them too, all but the junk and the Clear the
-- Junk pad (`spots`): both are gone before the chairs or the sponsor sign can be bought.
function Land.nearDirtProp(x: number, z: number, pad: number, spots: boolean?): boolean
	local function near(px: number, pz: number, r: number): boolean
		return (x - px) ^ 2 + (z - pz) ^ 2 < (r + pad) ^ 2
	end
	for _, p in Land.DirtProps do
		if near(p.x, p.z, p.r) then
			return true
		end
	end
	for _, p in Land.DirtLights do
		if near(p.x, p.z, p.r) then
			return true
		end
	end
	if not spots then
		for _, j in Land.DirtJunk do
			if near(j.x, j.z, j.r) then
				return true
			end
		end
	end
	for id, h in DIRT_HOMES do
		if not (spots and id == "t_junk") and near(h[1], h[2], PAD_R) then
			return true
		end
	end
	for _, t in Land.Tiers do
		local p = t.pad
		if p and t.level <= 3 and near(p[1], p[2], PAD_R) then
			return true
		end
	end
	-- the things by the start line, their pads and the paddock road (the West Lot's way round too)
	for _, r in Land.frontRects(0) do
		if x > r.x0 - pad and x < r.x1 + pad and z > r.z0 - pad and z < r.z1 + pad then
			return true
		end
	end
	local lane = Land.garageLane(1, 0)
	if x > lane.x0 - pad and x < lane.x1 + pad and z > lane.z0 - pad and z < lane.z1 + pad then
		return true
	end
	if near(Land.SHOE_PAD[1], Land.SHOE_PAD[2], PAD_R) then
		return true
	end
	for _, st in GarageSlots.STANDS_FRONT.stands do
		if near(st.x, GarageSlots.STANDS_FRONT.padZ, PAD_R) then
			return true
		end
	end
	return false
end

-- Free-placed pads on the Dirt Track's yard keep off its props, junk and pad homes.
local function inDressing(tier: number, x: number, z: number): boolean
	return tier == 0 and Land.nearDirtProp(x, z, PAD_R)
end

export type LayoutInput = {
	tier: number,
	stage: number,
	spots: { [string]: SpotRect }, -- Builder spots for this tier, plot-local
}
export type Layout = {
	items: { [string]: Spot }, -- item id -> pad
	robux: { Spot }, -- Robux pad spots, in order
}

-- Where every pad goes for a (tier, stage). Deterministic, and independent of what is owned, so a
-- pad never moves while the tier and HQ stage stay the same.
function Land.padLayout(input: LayoutInput): Layout
	local tier, stage = input.tier, input.stage
	local g = stageGroup(stage)
	local land = Land.forTrack(tier)
	local keep = Land.keepOuts(tier, stage)
	local hw = trackOf(tier).hw
	local sx, sz = Land.spawn(tier)
	local placed: { Spot } = {}
	local items: { [string]: Spot } = {}

	local function clearOfPads(x: number, z: number): boolean
		for _, p in placed do
			if (p.x - x) ^ 2 + (p.z - z) ^ 2 < PAD_GAP * PAD_GAP then
				return false
			end
		end
		return (sx - x) ^ 2 + (sz - z) ^ 2 >= PAD_GAP * PAD_GAP
	end

	local function free(x: number, z: number, trackClear: number): boolean
		if not Land.inside(land, x, z, PAD_R + 3) then
			return false
		end
		if Land.distToTrack(tier, x, z) < hw + trackClear then
			return false
		end
		if inDressing(tier, x, z) then
			return false
		end
		for _, r in keep do
			if inRect(r, x, z, PAD_R) then
				return false
			end
		end
		for _, s in input.spots do
			if inSpot(s, x, z, PAD_R + 3) then
				return false
			end
		end
		return clearOfPads(x, z)
	end

	-- nearest free point to (x, z) on growing rings (deterministic order)
	local function nudge(x: number, z: number, trackClear: number): (number?, number?)
		if free(x, z, trackClear) then
			return x, z
		end
		for ring = 1, 12 do
			local r = ring * 5
			local n = 8 + ring * 4
			for k = 0, n - 1 do
				local a = k / n * 2 * math.pi
				local px, pz = x + math.cos(a) * r, z + math.sin(a) * r
				if free(px, pz, trackClear) then
					return px, pz
				end
			end
		end
		return nil, nil
	end

	local fixed = spawnPads(tier)
	local function home(it: Catalog.Item): (Spot?, boolean) -- spot, trusted
		local e = it.effects
		local lt = Land.ById[it.id]
		if lt then
			local p = lt.pad :: { number }
			return { x = p[1], z = p[2], y = 0 }, true
		end
		local dirt = if tier == 0 then DIRT_HOMES[it.id] else nil
		if dirt and not SPOT_OF[it.id] then
			return { x = dirt[1], z = dirt[2], y = 0 }, true
		end
		if fixed.trackUp and (e.trackTier or TRACK_UP_LEAD[tier] == it.id) then
			return fixed.trackUp, true
		end
		local th = TIER_HOMES[it.id]
		local tp = th and th[tier]
		if tp then
			return offPitVerge(tier, { x = tp[1], z = tp[2], y = 0 }), true
		end
		local spotKey = SPOT_OF[it.id]
		if spotKey then
			local s = input.spots[spotKey]
			if s then
				return { x = s.x, z = s.z, y = 0 }, true
			end
			if dirt then
				return { x = dirt[1], z = dirt[2], y = 0 }, true
			end
		end
		if e.vehicle then
			local vh = vehicleHome(e.vehicle, stage, tier)
			if vh then
				return vh, true
			end
		end
		if ROLE[it.id] == "shoes" and tier <= Land.SHOE_MAX_TIER then
			return { x = Land.SHOE_PAD[1], z = Land.SHOE_PAD[2], y = 0 }, true
		end
		local bh = buildingHome(it.id, stage)
		if bh then
			return bh, true
		end
		local role = ROLE[it.id] or it.id
		local h = STAGE_HOMES[role]
		if h then
			local p = h[g]
			return offPitVerge(tier, { x = p[1], z = p[2], y = p[3] }), true
		end
		return nil, false
	end

	-- 1. fixed homes, as designed (checked offline, see tools/test_progress.luau). Every vehicle has
	-- its pad whatever the tier: a car or bike not buyable yet still shows (locked) in front of its
	-- ghost, so the whole ladder can be found from the start (BuyPads).
	local generic: { Catalog.Item } = {}
	for _, it in Catalog.Items do
		local h, trusted = home(it)
		if not Land.canShow(it.id, tier, stage) and not it.effects.vehicle then
			continue
		elseif h and trusted then
			items[it.id] = h
			-- shared homes (requirement chains) are fine; only distinct spots count as placed
			local dup = false
			for _, p in placed do
				if p.x == h.x and p.z == h.z then
					dup = true
				end
			end
			if not dup then
				table.insert(placed, h)
			end
		elseif it.branch == "Track" then
			table.insert(generic, it)
		end
	end
	-- 2. Robux pads by the spawn and on the walk to the HQ
	local robux: { Spot } = {}
	for _, p in Land.robuxHomes(tier, stage) do
		local x, z = nudge(p.x, p.z, 6)
		if x and z then
			local s = { x = x, z = z, y = p.y }
			table.insert(robux, s)
			table.insert(placed, s)
		end
	end
	-- 3. the rest of the track items: on the infield beside the lap, at their lap fraction
	for i, it in generic do
		local frac = LAP_AT[it.id] or (0.05 + 0.9 * (i / (#generic + 1)))
		local found: Spot? = nil
		-- infield first (left of travel: +Z on the main straight), then the outside of the lap
		for _, side in { 1, -1 } do
			for shift = 0, 30 do
				local f = frac + (if shift % 2 == 0 then 1 else -1) * math.floor((shift + 1) / 2) * 0.01
				local cx, cz, dx, dz = lapPoint(tier, f)
				for _, off in { 2, 14, 26 } do
					local lat = side * (hw + TRACK_CLEAR + off)
					local px, pz = cx - dz * lat, cz + dx * lat
					if free(px, pz, TRACK_CLEAR) then
						found = { x = math.floor(px + 0.5), z = math.floor(pz + 0.5), y = 0 }
						break
					end
				end
				if found then
					break
				end
			end
			if found then
				break
			end
		end
		if not found then
			local x, z = nudge(0, Tracks.MAIN_STRAIGHT_Z + hw + TRACK_CLEAR + 4, TRACK_CLEAR)
			if x and z then
				found = { x = x, z = z, y = 0 }
			end
		end
		if found then
			items[it.id] = found
			table.insert(placed, found)
		end
	end
	return { items = items, robux = robux }
end

-- ─────────────────────────────── Yard Lights ───────────────────────────────
-- Where Yard Lights (t_yardlights, Build/YardLights) put their poles for a (tier, stage): the
-- paddock poles (PADDOCK_LOW / PADDOCK_HIGH) with a string of bulbs between two of them and the
-- generator, the camp pole while the camp stands, and the poles round the lap: DIRT_POLES on the
-- Dirt Track, then LAP_POLES spread round the lap LAP_CLEAR studs or more past the half width (the
-- barriers, boards and banners end by hw + 19.5). `flood`: the Floodlight Pylons are up, so the lap
-- poles come down (the pylons stand where they would and light the lap properly).
--
-- Every pole is checked against the land, the track, the HQ keep-outs, the Builder spots, every pad
-- that can show (bar the Yard Lights' own, gone once they are bought), the spawn mat and the other
-- poles, and is left out if it fails, so a changed layout drops a pole instead of clipping one.
export type YardPole = { x: number, z: number, fx: number, fz: number, range: number } -- base, the point its heads face
-- strings: {first pole, second pole, lights on it}
export type YardLights = { poles: { YardPole }, strings: { { number } }, generator: { number }? }

local LAP_POLES: { [number]: number } = { [1] = 9, [2] = 10, [3] = 10, [4] = 10 }
local MAX_LIGHTS = 16 -- per plot: a light per pole, one per 50 studs of string (rounded up)
local STRING_SPAN = 50
local LAP_CLEAR = 23
local PADDOCK_CLEAR = 15 -- paddock poles: studs past the half width (the main straight's banners end at 12.5)
local DIRT_CLEAR = 6.5 -- Dirt Track poles: the 4-stud verge, then the tape and the tyre markers
local SPAWN_R = 4.5 -- spawn mat (Build/Base)
local POLE_GAP = 6 -- studs between two pole footprints at least
local LAP_GAP = 36 -- lap poles: centre to centre, at least
local PADDOCK_Z = -157 -- lap poles stand on the track side of this line
local LAP_STEP = 8 -- studs between the lap points the lap poles are spread over
local LAP_LIT = 32 -- a lap point this close to a pole counts as lit

function Land.yardLights(input: LayoutInput, flood: boolean?): YardLights
	local tier, stage = input.tier, input.stage
	local land = Land.forTrack(tier)
	local keep = Land.keepOuts(tier, stage)
	local hw = trackOf(tier).hw
	local sx, sz = Land.spawn(tier)
	local layout = Land.padLayout(input)
	local pads: { Spot } = {}
	for id, p in layout.items do
		if id ~= "t_yardlights" then
			table.insert(pads, p)
		end
	end
	for _, p in layout.robux do
		table.insert(pads, p)
	end
	local poles: { YardPole } = {}

	local function fits(x: number, z: number, r: number, trackClear: number, gap: number): boolean
		if not Land.inside(land, x, z, r + 4) or Land.distToTrack(tier, x, z) < hw + trackClear + r then
			return false
		end
		for _, k in keep do
			if inRect(k, x, z, r + 1.5) then
				return false
			end
		end
		for _, sp in input.spots do
			if inSpot(sp, x, z, r + 2.5) then
				return false
			end
		end
		for _, p in pads do
			if (p.x - x) ^ 2 + (p.z - z) ^ 2 < (PAD_R + r + 2) ^ 2 then
				return false
			end
		end
		if (sx - x) ^ 2 + (sz - z) ^ 2 < (SPAWN_R + r + 3) ^ 2 then
			return false
		end
		for _, q in poles do
			if (q.x - x) ^ 2 + (q.z - z) ^ 2 < gap * gap then
				return false
			end
		end
		return true
	end
	local function add(p: { number }, range: number, trackClear: number, gap: number?): number?
		if fits(p[1], p[2], POLE_R, trackClear, gap or 2 * POLE_R + POLE_GAP) then
			table.insert(poles, { x = p[1], z = p[2], fx = p[3], fz = p[4], range = range })
			return #poles
		end
		return nil
	end

	-- paddock, string and generator
	local strings: { { number } } = {}
	local high = tier >= 3
	local paddock = if high then PADDOCK_HIGH else PADDOCK_LOW
	local ids: { number? } = {}
	for i, p in paddock do
		ids[i] = add(p, 50, PADDOCK_CLEAR)
	end
	local a, b = if high then ids[2] else ids[1], if high then ids[3] else ids[2]
	local stringLights = 0
	if a and b then
		local pa, pb = poles[a], poles[b]
		stringLights = math.ceil(math.sqrt((pa.x - pb.x) ^ 2 + (pa.z - pb.z) ^ 2) / STRING_SPAN)
		table.insert(strings, { a, b, stringLights })
	end
	local gen = if high then GEN_HIGH else GEN_LOW
	local generator: { number }? = if fits(gen[1], gen[2], GEN_R, PADDOCK_CLEAR, GEN_R + POLE_R + 1) then gen else nil
	if stageGroup(stage) == 1 then
		add(CAMP_POLE, 40, PADDOCK_CLEAR)
	end

	-- round the lap
	if tier == 0 then
		for _, p in DIRT_POLES do
			add(p, 60, DIRT_CLEAR)
		end
	elseif not flood then
		-- one at a time by the darkest bit of the lap (farthest from every pole so far), infield
		-- first (left of travel), then the outside; a bit with no room is passed over
		local tr = trackOf(tier)
		type Sample = { x: number, z: number, dx: number, dz: number }
		local samples: { Sample } = {}
		for d = 0, tr.length - 1, LAP_STEP do
			local cx, cz, dx, dz = lapPoint(tier, d / tr.length)
			table.insert(samples, { x = cx, z = cz, dx = dx, dz = dz })
		end
		local tried: { [number]: boolean } = {}
		local left = math.min(LAP_POLES[tier] or 8, MAX_LIGHTS - #poles - stringLights)
		while left > 0 do
			local worst, wi = LAP_LIT * LAP_LIT, nil
			for i, c in samples do
				if not tried[i] then
					local d = math.huge
					for _, q in poles do
						d = math.min(d, (q.x - c.x) ^ 2 + (q.z - c.z) ^ 2)
					end
					if d > worst then
						worst, wi = d, i
					end
				end
			end
			if not wi then
				break
			end
			tried[wi] = true
			local c = samples[wi]
			for _, side in { 1, -1 } do
				local placed = false
				for _, off in { LAP_CLEAR + 2, LAP_CLEAR + 8 } do
					local lat = side * (hw + off)
					local px, pz = math.floor(c.x - c.dz * lat + 0.5), math.floor(c.z + c.dx * lat + 0.5)
					-- (the paddock below PADDOCK_Z has its own poles)
					if pz > PADDOCK_Z and add({ px, pz, c.x, c.z }, 60, LAP_CLEAR, LAP_GAP) then
						placed = true
						break
					end
				end
				if placed then
					left -= 1
					break
				end
			end
		end
	end
	return { poles = poles, strings = strings, generator = generator }
end

return Land
