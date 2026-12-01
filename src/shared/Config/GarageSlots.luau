--!strict
-- Where the owner's vehicles stand parked on their plot (Services/Garage), plot-local, per HQ
-- stage group (0 = container camp, 1 = workshop, 2+ = factory). Every number here comes from the
-- layout documented at the top of Build/Facility.luau and the pad homes in Config/Land. Pure Luau
-- (no Roblox types) so the placement maths can be checked offline.
--
-- A slot is an anchor, a heading and an alignment. `align` says which end of the vehicle's
-- footprint sits on the anchor along the nose axis ("nose", "tail" or "centre"); across it the
-- footprint is centred on the anchor. `slide` lists offsets along the nose axis (+ = toward the
-- nose) tried in order, so a long car slides out of a bay until it clears the bay's pad. Garage
-- checks each candidate against the built plot (a flat floor, no wall or prop inside the box), the
-- buy pads that can still appear, the Land keep-outs, the owned land and the other displays, and
-- takes the first that passes. A slot that never passes is skipped, so a changed HQ moves a
-- vehicle on to its next slot rather than into a wall.
--
-- yaw (degrees) turns the template, whose nose points to -Z: 0 = nose to the promenade (-Z),
-- 180 = nose to the track (+Z), 90 = nose to -X, -90 = nose to +X. Headings stay on the plot axes.
--
-- Every car has ONE fixed spot for the life of the plot (see "the fixed garage row" below): its own
-- bay, the Aero-Formula its plinth. Only the floor under it changes with the HQ stage (the camp's
-- pallets, the workshop's low lift, the factory's raised lift). The bikes stand on a rack by the
-- start line while the track has no pit lane (the Dirt Track to the Club Circuit), then on stands
-- in front of the HQ (`standsFor`); the Grand Prix Motorbike on its own paddock stand beside them
-- (STANDS_MOTO) at every tier. The overflow rows are only a temporary fallback for a vehicle
-- whose spot is blocked: Garage sends it back as soon as its own spot passes again, and the east
-- row starts past the Robux corner, where nothing but the Robux cars ever stands.
--
-- A vehicle not owned yet shows a see-through ghost of itself in its spot (Services/Garage) with
-- its buy pad in front of it: in the bay's mouth (PAD_Z) or on the track side of its stand.

export type Slot = {
	key: string,
	kind: string, -- "Bike" | "Car" | "Heli": which vehicles it is for ("Any" in the overflow rows)
	x: number,
	z: number,
	y: number, -- nominal floor top (Garage finds the real one with rays)
	yaw: number,
	align: string, -- "nose" | "tail" | "centre"
	slide: { number },
	maxLength: number?,
	maxWidth: number?,
	home: { number }?, -- {x, z} inside the building it belongs to: Land keep-outs holding it are skipped
	door: boolean?, -- across a doorway: an owned vehicle may park there, the locked showcase never
	-- the prompt's anchor stands at least this high above the floor (it is normally just over the
	-- vehicle), to see it over something between the slot and the side its owner walks up from
	promptY: number?,
	-- the name tag's centre stands at least this high above the floor (it is normally just over the
	-- prompt), to clear the tag of the vehicle parked in front of it on the same sight line
	labelY: number?,
	-- the name tag stands this far toward the nose from the vehicle's centre (at most to half a
	-- stud inside the nose), nearer the side it is read from
	labelAhead: number?,
	-- the name tag draws only whole: client PadFX draws it at the largest of its sizes that no solid
	-- part in front of it and no nearer card cuts, or hides it (Controllers/LabelSight)
	labelWhole: boolean?,
	-- on the roof (the helipad): nothing on the ground below counts against it (Garage skips the
	-- plan checks against the ground's pads, keep-outs and displays), and it takes no ground room
	roof: boolean?,
}

export type Rect = { x0: number, x1: number, z0: number, z1: number }

local GarageSlots = {}

local FW, FF = 0.3, 0.4 -- Land.FLOOR_WORKSHOP / _FACTORY
GarageSlots.PAD_CLEAR = 4.75 -- buy pad radius (4) and a margin: no footprint comes closer to a pad centre
GarageSlots.KEEP_SHRINK = 1.5 -- Land keep-outs pad buildings by about a stud; a parked car may come that close
GarageSlots.GAP = 0.4 -- between two displays' footprints
GarageSlots.LAND_MARGIN = 2 -- inside the team fence
GarageSlots.TRACK_CLEAR = 8 -- overflow rows: footprint to track edge, at least

local function range(a: number, b: number, step: number): { number }
	local out = {}
	local n = math.floor((b - a) / step + 1e-6)
	for i = 0, n do
		table.insert(out, a + i * step)
	end
	return out
end

local function slot(key: string, kind: string, x: number, z: number, y: number, yaw: number, align: string, slide: { number }?, extra: { [string]: any }?): Slot
	local s: Slot = {
		key = key,
		kind = kind,
		x = x,
		z = z,
		y = y,
		yaw = yaw,
		align = align,
		slide = slide or { 0 },
		maxLength = nil,
		maxWidth = nil,
		home = nil,
		door = nil,
		promptY = nil,
		labelY = nil,
		labelAhead = nil,
		labelWhole = nil,
		roof = nil,
	}
	if extra then
		s.maxLength = extra.maxLength
		s.maxWidth = extra.maxWidth
		s.home = extra.home
		s.door = extra.door
		s.promptY = extra.promptY
		s.labelY = extra.labelY
		s.labelAhead = extra.labelAhead
		s.labelWhole = extra.labelWhole
		s.roof = extra.roof
	end
	return s
end

-- ─────────────────────────────── the fixed garage row ───────────────────────────────
-- Every ground car has its own bay and every bike its own stand, at one fixed spot on the plot
-- for good: a later HQ stage builds more bays round them and a better building over them, but
-- never moves one. The bays stand side by side along the HQ's track-side face (Z -200..-170),
-- BAY_W wide, the karts in the middle and the ladder growing outward, alternating sides:
--
--   X -70     -56     -42     -28     -14      0      14      28      42      56      70
--     | Hyper  | Evo    | F2     | F3     | Shifter| Rental | F4     | GP-1   | Champ  | H76    |
-- The camp (stage 0) has the two kart bays (the Rental Kart in the old
-- shipping container, the Shifter Kart under a tarp carport on pallets); the workshop (stage 1)
-- covers the middle four; the factory (stage 2+) all ten, each a pit garage with a scissor lift.
-- Any bay whose car is owned is built at every stage, in that stage's style, even outside the
-- current building (Build/Facility GarageRow). A bay the building doesn't cover yet is staked out on
-- the ground (painted lines and a name board) from the start, so every car can be found: its ghost
-- stands where it will park and its buy pad in the bay's mouth, toward the track and the garage
-- lane (Config/Land.garageLane), clear of the longest ghost's nose (CAR_Z + 9.5).
-- The Apex Hypercar is a Robux car: nothing Robux stands in front of the garages (owner,
-- 2026-11-22: "add the flying car green disk and the other robux stuff in the corner of the
-- paddock. Move the actual preview of the cars as well"), so its locked showcase stands in the
-- Robux corner beside the Aero-Formula (HYPER_CORNER). Its bay is never staked out (it has no ghost
-- or buy pad); the factory builds it with the others (no lift: the plot build doesn't know the
-- pass), and once the car is bought it parks there, or in the corner before the factory stands.
GarageSlots.BAY_W = 14
GarageSlots.BAY_Z0 = -200 -- back of the bays (the hall or the back room behind)
GarageSlots.BAY_Z1 = -170 -- the openings, toward the track
GarageSlots.CAR_Z = -186 -- where the car's footprint is centred (on the lift's deck)
GarageSlots.PAD_Z = -174 -- the car's buy pad, in the bay's mouth (its rim ends on the opening's line, at the garage lane)
GarageSlots.DECK_W = 11 -- lift deck (and pallet deck) across and along the car (the Hypercar is 10.1 x 19)
GarageSlots.DECK_L = 20

export type Bay = { vehicle: string, x: number, index: number }
GarageSlots.BAYS = {} :: { Bay }
do
	-- ladder order; the X of each bay's centre
	local list = {
		{ "RentalKart", 7 },
		{ "RacingKart", -7 },
		{ "F4", 21 },
		{ "F3", -21 },
		{ "F2", -35 },
		{ "F1", 35 },
		{ "F1Evo", -49 },
		{ "F1Champion", 49 },
		{ "Heritage76", 63 },
		{ "Hypercar", -63 }, -- the west end, on the walk in from the owner door
	}
	for i, e in list do
		table.insert(GarageSlots.BAYS, { vehicle = e[1] :: any, x = e[2] :: any, index = i })
	end
end
GarageSlots.BayOf = {} :: { [string]: Bay }
for _, b in GarageSlots.BAYS do
	GarageSlots.BayOf[b.vehicle] = b
end

-- Bays the building of an HQ stage group has whether or not their cars are owned.
function GarageSlots.buildingBays(stage: number): { [string]: boolean }
	local g = math.clamp(stage, 0, 2)
	local out: { [string]: boolean } = {}
	if g == 0 then
		out.RentalKart, out.RacingKart = true, true
	elseif g == 1 then
		out.RentalKart, out.RacingKart, out.F4, out.F3 = true, true, true, true
	else
		for _, b in GarageSlots.BAYS do
			out[b.vehicle] = true
		end
	end
	return out
end

-- Does a car's bay stand built (not just staked out) at this HQ stage, for this owned set? The
-- building's bays, an owned car's bay, and from the workshop the Second Garage Bay's lean-to annex
-- for the Formula 2 (Build/Facility garageRow). `owned` nil: only the building's own bays.
function GarageSlots.bayBuilt(id: string, stage: number, owned: { [string]: any }?): boolean
	if GarageSlots.buildingBays(stage)[id] then
		return true
	end
	if not owned then
		return false
	end
	return owned["v_" .. id] == true or (math.clamp(stage, 0, 2) == 1 and id == "F2" and owned.f_bay2 == true)
end

-- Floor the car stands on in its bay: the container floor or the pallet deck at the camp, a low
-- scissor lift in the workshop, a raised one in the factory.
GarageSlots.LIFT_LOW = 2 -- workshop deck top above the floor
GarageSlots.LIFT_HIGH = 4 -- factory deck top above the floor
GarageSlots.PALLET_TOP = 0.5 -- camp pallet deck top (the container's floor is the same height)
function GarageSlots.floorY(stage: number): number
	local g = math.clamp(stage, 0, 2)
	if g == 0 then
		return GarageSlots.PALLET_TOP
	elseif g == 1 then
		return FW + GarageSlots.LIFT_LOW
	end
	return FF + GarageSlots.LIFT_HIGH
end
-- Floor a car's ghost stands on in a bay that is built (no lift until the car is bought): the
-- container floor at the camp (a carport lays its pallets only under a bought car, so the ground
-- there), the workshop or factory floor after. A staked-out bay has no floor: its ghost stands on
-- the ground (0).
function GarageSlots.ghostFloorY(id: string, stage: number): number
	local g = math.clamp(stage, 0, 2)
	if g == 0 then
		return if id == "RentalKart" then GarageSlots.PALLET_TOP else 0
	end
	return if g == 1 then FW else FF
end
-- Floor a buy pad in a built bay's mouth (PAD_Z) stands on: the ground at the camp (the pallets
-- and the container end short of the mouth), the workshop or factory floor after.
function GarageSlots.padFloorY(stage: number): number
	local g = math.clamp(stage, 0, 2)
	return if g == 0 then 0 elseif g == 1 then FW else FF
end
-- The one rule for a car's buy pad and its ghost: the floor of its bay where the bay is built
-- (bayBuilt, the lean-to annex included), the ground where it is only staked out.
function GarageSlots.vehiclePadY(id: string, stage: number, owned: { [string]: any }?): number
	return if GarageSlots.bayBuilt(id, stage, owned) then GarageSlots.padFloorY(stage) else 0
end
function GarageSlots.vehicleGhostY(id: string, stage: number, owned: { [string]: any }?): number
	return if GarageSlots.bayBuilt(id, stage, owned) then GarageSlots.ghostFloorY(id, stage) else 0
end

-- Bike stands. While the track has no pit lane (tiers 0..2) the bikes stand on a rack by the start
-- line, west of the spawn (owner, 2026-11-22: "the bikes are off in the back"), nose to the paddock
-- (yaw 0) with their buy pads on the track side of them, the pads' rims at least 2 studs short of
-- the armco line and the sponsor boards behind it (track edge - 5, Build/TrackLayers
-- STRAIGHT_BARRIER): the Club Circuit's wider track brings that line 4 studs nearer, so there the
-- rack stands 2 studs further back with its pads 3 studs nearer the bikes (STANDS_CLUB); from the
-- National Circuit the pit lane
-- takes that ground, so they stand in front of the HQ's promenade face, east of the entrance (the
-- factory's glazing is at Z -228.4), nose to the building, their pads under them (the ghost
-- stands over its pad there). `nose` is the Z of each bike's nose, `yaw` its heading, `padZ` its
-- buy pad's Z.
export type Stand = { vehicle: string, x: number, z: number }
export type StandRow = {
	stands: { Stand },
	nose: number,
	yaw: number,
	padZ: number,
	front: boolean,
	length: number?, -- nose to the stand's back end (default 5.8: a bicycle)
}
GarageSlots.STANDS_FRONT = {
	stands = {
		{ vehicle = "RustyBike", x = -33, z = -158 }, -- west of the track link (Config/Land, 2026-11-23)
		{ vehicle = "RoadBike", x = -44, z = -158 },
	},
	nose = -158,
	yaw = 0,
	padZ = -146.5,
	front = true,
} :: StandRow
GarageSlots.STANDS_CLUB = {
	stands = {
		{ vehicle = "RustyBike", x = -33, z = -160 },
		{ vehicle = "RoadBike", x = -44, z = -160 },
	},
	nose = -160,
	yaw = 0,
	padZ = -149.5,
	front = true,
} :: StandRow
GarageSlots.STANDS_HQ = {
	stands = {
		{ vehicle = "RustyBike", x = 25, z = -229.3 },
		{ vehicle = "RoadBike", x = 36, z = -229.3 },
	},
	nose = -229.3,
	yaw = 180,
	padZ = -232, -- under where the bike stands (the reflecting pool fills the ground behind it)
	front = false,
} :: StandRow
GarageSlots.FRONT_MAX_TIER = 2 -- the last track tier with the rack by the start line
-- The Grand Prix Motorbike's paddock stand, east of the bicycles' stands in front of the HQ (the
-- RoadBike's is 12 west), nose to the building like them, its pad under it: at every track tier
-- and HQ stage (it is bought from the National Circuit on, but its spot is marked from the start
-- like every bay), clear of the reflecting pool (Z -239 and on), the Robux corner (X 70 and on)
-- and the camp's and the workshop's buildings. A motorbike is longer than a bicycle (6.7 nose to
-- tail), and the stand's rear bar stands behind its tail.
GarageSlots.STANDS_MOTO = {
	stands = {
		{ vehicle = "Moto", x = 48, z = -229.3 },
	},
	nose = -229.3,
	yaw = 180,
	padZ = -232.6, -- under the bike, its rim clear of the factory's glazing (Z -228.4)
	front = false,
	length = 7.1,
} :: StandRow

function GarageSlots.standsFor(tier: number): StandRow
	if tier > GarageSlots.FRONT_MAX_TIER then
		return GarageSlots.STANDS_HQ
	end
	return if tier >= 2 then GarageSlots.STANDS_CLUB else GarageSlots.STANDS_FRONT
end

-- The stand row a bike stands in at a track tier: the bicycles' row of that tier, or the
-- motorbike's own stand (every tier).
function GarageSlots.rowOf(vehicle: string, tier: number): StandRow?
	for _, row in { GarageSlots.standsFor(tier), GarageSlots.STANDS_MOTO } do
		for _, st in row.stands do
			if st.vehicle == vehicle then
				return row
			end
		end
	end
	return nil
end

-- The stand of a bike at a track tier.
function GarageSlots.standOf(vehicle: string, tier: number): Stand?
	local row = GarageSlots.rowOf(vehicle, tier)
	if row then
		for _, st in row.stands do
			if st.vehicle == vehicle then
				return st
			end
		end
	end
	return nil
end

-- Plot-local footprint of a stand row (rails, plates and parked bikes), for the Land keep-outs.
function GarageSlots.standRect(row: StandRow): Rect
	local x0: number, x1: number = math.huge, -math.huge
	for _, st in row.stands do
		x0 = math.min(x0, st.x - 2)
		x1 = math.max(x1, st.x + 2)
	end
	-- the rail and plate stand up to 1 stud ahead of the nose, a bike reaches `length` (a bicycle
	-- 5.8) behind it
	local back = if row.yaw == 0 then 1 else -1 -- +Z behind the nose when it points to -Z
	local za, zb = row.nose - back * 1.2, row.nose + back * ((row.length or 5.8) + 0.2)
	return { x0 = x0, x1 = x1, z0 = math.min(za, zb), z1 = math.max(za, zb) }
end

-- The Aero-Formula's turntable plinth by the promenade fence, east of the HQ (it flies, so it has
-- no bay): the locked Robux showcase or the owned car, at every stage.
GarageSlots.AERO = { x = 95, z = -238, y = 1, d = 22 }
-- The Apex Hypercar's showcase in the Robux corner, west of the Aero-Formula's plinth (between it
-- and the factory's east wall, south of the sim room), nose to the promenade like the Aero-Formula:
-- the locked car with its Robux card at every stage, and the bought car until the factory builds
-- its bay. `w`, `l`: the ground it keeps (Config/Land keep-outs) round the longest footprint.
GarageSlots.HYPER_CORNER = { x = 77, z = -237.5, yaw = 0, w = 12, l = 22 }
-- The Robux corner: the Hypercar's showcase, the Aero-Formula's plinth and the Robux pads with
-- their rims (Config/Land ROBUX_CORNER, X 113, radius 4). Only the Robux cars' own spots stand in
-- it; no overflow slot reaches it (owner, play-test 2026-12-01: a GP-1 parked by the Robux pads).
GarageSlots.ROBUX_CORNER = { x0 = 70, x1 = 118, z0 = -250, z1 = -203 } :: Rect

-- The rooftop helipad (Build/Facility helipad, built with the Rooftop Helipad, which needs Floor 3:
-- HQ stage 4 and up): the deck's centre, its top PAD_RISE over the main roof, the H's top 0.3 over
-- that. The Sky Shuttle parks on it (the HelicopterSpot), nose to the promenade, its mast over the
-- H; its buy pad stands on the deck PAD_R from the centre at PAD_AT degrees (from plot +X toward
-- +Z: on the promenade side, clear of the rotor's tips and of the steps' landing at 200).
GarageSlots.HELIPAD = { x = 52, z = -186, rise = 2.8, clear = 17, padAt = 240, padR = 13 }
GarageSlots.HELIPAD_STAGE = 4
GarageSlots.HQ_GROUND_H = 16 -- Build/Facility GROUND_H: the ground floor's height
GarageSlots.HQ_FLOOR_H = 12 -- and each storey's
-- Top of the helipad's deck (plot-local y) at an HQ stage: the main roof (ground floor plus up to
-- three storeys, its slab 0.6 thick) plus the rise.
function GarageSlots.helipadTop(stage: number): number
	local storeys = math.clamp(stage - 2, 0, 3)
	return GarageSlots.HQ_GROUND_H + storeys * GarageSlots.HQ_FLOOR_H + 0.6 + GarageSlots.HELIPAD.rise
end
-- Where the Sky Shuttle's skids stand: the top of the H painted on the deck.
function GarageSlots.helipadParkY(stage: number): number
	return GarageSlots.helipadTop(stage) + 0.3
end
-- The Sky Shuttle's buy pad on the deck (plot-local x, z), standing on the deck's centre disc.
function GarageSlots.helipadPad(stage: number): (number, number, number)
	local h = GarageSlots.HELIPAD
	local a = math.rad(h.padAt)
	return h.x + math.cos(a) * h.padR, h.z + math.sin(a) * h.padR, GarageSlots.helipadTop(stage) + 0.25
end

local function hyperCorner(): Slot
	local h = GarageSlots.HYPER_CORNER
	return slot("corner_Hypercar", "Car", h.x, h.z, 0, h.yaw, "centre", { 0, 0.5, -0.5 }, { home = { h.x, h.z }, maxWidth = h.w - 1, maxLength = h.l - 1 })
end

-- The fixed slots of a vehicle (its bay, stand or plinth) at an HQ stage and track tier, in the
-- order tried. `locked`: a Robux car the owner doesn't have (its showcase).
function GarageSlots.forVehicle(id: string, stage: number, tier: number?, locked: boolean?): { Slot }
	local bay = GarageSlots.BayOf[id]
	if id == "Hypercar" and bay then
		-- the Robux corner while locked or before the factory; its factory bay has no lift
		if locked or math.clamp(stage, 0, 2) < 2 then
			return { hyperCorner() }
		end
		return {
			slot("bay_" .. id, "Car", bay.x, GarageSlots.CAR_Z, FF, 180, "centre", { 0, 0.5, -0.5, 1, -1 }, { home = { bay.x, GarageSlots.CAR_Z }, maxWidth = GarageSlots.BAY_W - 3, maxLength = GarageSlots.DECK_L }),
			hyperCorner(),
		}
	end
	if bay then
		local y = GarageSlots.floorY(stage)
		return {
			slot("bay_" .. id, "Car", bay.x, GarageSlots.CAR_Z, y, 180, "centre", { 0, 0.5, -0.5, 1, -1 }, { home = { bay.x, GarageSlots.CAR_Z }, maxWidth = GarageSlots.BAY_W - 3, maxLength = GarageSlots.DECK_L }),
		}
	end
	local row = GarageSlots.rowOf(id, tier or 0)
	local st = GarageSlots.standOf(id, tier or 0)
	if row and st then
		-- the slot's home: just behind the nose, inside the row's keep-out
		local back = if row.yaw == 0 then 2 else -2
		return { slot("stand_" .. id, "Bike", st.x, st.z, 0, row.yaw, "nose", { 0, -0.2 }, { home = { st.x, st.z + back }, maxWidth = 2.9 }) }
	end
	if id == "AeroFormula" then
		local a = GarageSlots.AERO
		return { slot("plinth_" .. id, "Car", a.x, a.z, a.y, 0, "centre", { 0 }, { home = { a.x, a.z } }) }
	end
	if id == "Helicopter" then
		-- on the helipad's H (Garage centres the rotor mast, not the footprint, on the anchor)
		if stage < GarageSlots.HELIPAD_STAGE then
			return {}
		end
		local h = GarageSlots.HELIPAD
		return { slot("helipad_" .. id, "Heli", h.x, h.z, GarageSlots.helipadParkY(stage), 0, "centre", { 0 }, { home = { h.x, h.z }, roof = true }) }
	end
	return {}
end

-- Where a vehicle not owned yet shows its ghost: plot-local centre of its footprint for a template
-- `length` long, and its heading. Cars stand on the bay floor (no lift until bought), bikes on
-- their stands.
function GarageSlots.ghostSpot(id: string, stage: number, tier: number, length: number): (number?, number?, number?)
	local bay = GarageSlots.BayOf[id]
	if bay then
		return bay.x, GarageSlots.CAR_Z, 180
	end
	if id == "Helicopter" then
		-- over the H, from the stage the helipad can stand (Garage shows it only once it does);
		-- this is the rotor mast's spot, not the footprint's centre
		if stage < GarageSlots.HELIPAD_STAGE then
			return nil, nil, nil
		end
		return GarageSlots.HELIPAD.x, GarageSlots.HELIPAD.z, 0
	end
	local list = GarageSlots.forVehicle(id, stage, tier)
	local s = list[1]
	if s and s.kind == "Bike" then
		local x, z = GarageSlots.centre(s, 0, length)
		return x, z, s.yaw
	end
	return nil, nil, nil
end

-- ─────────────────────────────── overflow ───────────────────────────────
-- Tails on a line along the promenade fence (Z -250), noses toward the HQ: only for a vehicle
-- whose own spot is blocked (something left standing in it), and only until it passes again
-- (Services/Garage tries the own spot first on every layout). The east row starts at X 134, so
-- even the widest car (the Hypercar, 10.1 across) stays 10 studs clear of the Robux corner.
local FENCE_ROW_Z = -244
local function fenceRow(prefix: string, xs: { number }): { Slot }
	local out: { Slot } = {}
	for i, x in xs do
		table.insert(out, slot(prefix .. i, "Any", x, FENCE_ROW_Z, 0, 180, "tail", { 0, 0.5, 1 }))
	end
	return out
end

local EAST_ROW = fenceRow("eastRow", range(134, 206, 8))

local function concat(...: { Slot }): { Slot }
	local out: { Slot } = {}
	for _, list in { ... } do
		for _, s in list do
			table.insert(out, s)
		end
	end
	return out
end

local OVERFLOW: { { Slot } } = {
	concat(fenceRow("campRow", { 0, 8, -8, 16, -16 }), EAST_ROW),
	concat(fenceRow("shedRow", { 10, -10, -18, -26, -34 }), EAST_ROW),
	EAST_ROW,
}

local function group(stage: number): number
	return math.clamp(stage, 0, 2) + 1
end

-- The tidy parking row(s) by the HQ, for whatever cannot stand on its own spot.
function GarageSlots.overflow(stage: number): { Slot }
	return OVERFLOW[group(stage)]
end

-- ─────────────────────────────── placement maths ───────────────────────────────

-- Unit nose direction (plot-local x, z) for a yaw.
function GarageSlots.noseDir(yaw: number): (number, number)
	local a = math.rad(yaw)
	local x, z = -math.sin(a), -math.cos(a)
	-- headings stay on the plot axes: snap away float noise
	return math.floor(x * 1e6 + 0.5) / 1e6, math.floor(z * 1e6 + 0.5) / 1e6
end

-- Footprint centre (plot-local x, z) for a vehicle `length` long on `s` at slide `offset`.
function GarageSlots.centre(s: Slot, offset: number, length: number): (number, number)
	local nx, nz = GarageSlots.noseDir(s.yaw)
	local along = offset
	if s.align == "nose" then
		along -= length / 2
	elseif s.align == "tail" then
		along += length / 2
	end
	return s.x + nx * along, s.z + nz * along
end

-- Plot-local rect of a footprint `width` across and `length` along the nose, centred at (x, z).
function GarageSlots.rect(x: number, z: number, yaw: number, width: number, length: number): Rect
	local nx = GarageSlots.noseDir(yaw)
	local alongX = math.abs(nx) > 0.5
	local hx = if alongX then length / 2 else width / 2
	local hz = if alongX then width / 2 else length / 2
	return { x0 = x - hx, x1 = x + hx, z0 = z - hz, z1 = z + hz }
end

-- Does the vehicle fit the slot's size limits at all?
function GarageSlots.fits(s: Slot, width: number, length: number): boolean
	return (s.maxWidth == nil or width <= s.maxWidth) and (s.maxLength == nil or length <= s.maxLength)
end

local function distToRect(r: Rect, x: number, z: number): number
	local dx = math.max(r.x0 - x, 0, x - r.x1)
	local dz = math.max(r.z0 - z, 0, z - r.z1)
	return math.sqrt(dx * dx + dz * dz)
end

local function overlaps(a: Rect, b: Rect, gap: number): boolean
	return a.x0 < b.x1 + gap and b.x0 < a.x1 + gap and a.z0 < b.z1 + gap and b.z0 < a.z1 + gap
end

-- Do two plot-local rects overlap (touching edges don't)?
function GarageSlots.overlapsRect(a: Rect, b: Rect): boolean
	return overlaps(a, b, 0)
end

-- Every pad centre ({x, z}) at least PAD_CLEAR from the footprint.
function GarageSlots.clearOfPads(r: Rect, pads: { { number } }): boolean
	for _, p in pads do
		if distToRect(r, p[1], p[2]) < GarageSlots.PAD_CLEAR then
			return false
		end
	end
	return true
end

-- Outside every keep-out (shrunk by KEEP_SHRINK) except the ones holding the slot's home.
function GarageSlots.clearOfKeepOuts(r: Rect, keep: { Rect }, home: { number }?): boolean
	local k = GarageSlots.KEEP_SHRINK
	for _, q in keep do
		local inner = { x0 = q.x0 + k, x1 = q.x1 - k, z0 = q.z0 + k, z1 = q.z1 - k }
		local skip = home ~= nil and home[1] >= q.x0 and home[1] <= q.x1 and home[2] >= q.z0 and home[2] <= q.z1
		if not skip and inner.x0 < inner.x1 and inner.z0 < inner.z1 and overlaps(r, inner, 0) then
			return false
		end
	end
	return true
end

function GarageSlots.insideLand(r: Rect, land: Rect): boolean
	local m = GarageSlots.LAND_MARGIN
	return r.x0 >= land.x0 + m and r.x1 <= land.x1 - m and r.z0 >= land.z0 + m and r.z1 <= land.z1 - m
end

function GarageSlots.clearOfPlaced(r: Rect, placed: { Rect }): boolean
	for _, q in placed do
		if overlaps(r, q, GarageSlots.GAP) then
			return false
		end
	end
	return true
end

return GarageSlots
