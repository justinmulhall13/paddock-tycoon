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
-- Every vehicle has ONE fixed spot for the life of the plot (see "the fixed garage row" below): a
-- car its own bay, a bike its own stand, the Aero-Formula its plinth. Only the floor under it
-- changes with the HQ stage (the camp's pallets, the workshop's low lift, the factory's raised
-- lift). The overflow rows are only for a vehicle whose spot is blocked.

export type Slot = {
	key: string,
	kind: string, -- "Bike" | "Car": which vehicles it is for ("Any" in the overflow rows)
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
-- current building (Build/Facility GarageRow), and the Hypercar's bay always stands: it shows the
-- locked car with a Robux card until it is bought. Each car's buy pad stands in its own bay.
GarageSlots.BAY_W = 14
GarageSlots.BAY_Z0 = -200 -- back of the bays (the hall or the back room behind)
GarageSlots.BAY_Z1 = -170 -- the openings, toward the track
GarageSlots.CAR_Z = -186 -- where the car's footprint is centred (on the lift's deck)
GarageSlots.PAD_Z = -188 -- the car's buy pad, in its bay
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
		table.insert(GarageSlots.BAYS, { vehicle = e[1], x = e[2], index = i })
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
	out.Hypercar = true -- the Robux showcase bay
	return out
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
-- Floor a buy pad in the bay stands on (no lift until the car is bought).
function GarageSlots.padFloorY(stage: number): number
	local g = math.clamp(stage, 0, 2)
	return if g == 0 then GarageSlots.PALLET_TOP elseif g == 1 then FW else FF
end

-- Bike stands: in front of the HQ's promenade face, east of the entrance (the factory's glazing
-- is at Z -228.4), each bike nose to the building against its own stand, 11 apart so each bike's
-- buy pad stands on its own stand's spot.
export type Stand = { vehicle: string, x: number, z: number }
GarageSlots.STAND_NOSE_Z = -229.3
GarageSlots.STANDS = {
	{ vehicle = "RustyBike", x = 25, z = -229.3 },
	{ vehicle = "RoadBike", x = 36, z = -229.3 },
} :: { Stand }
GarageSlots.StandOf = {} :: { [string]: Stand }
for _, st in GarageSlots.STANDS do
	GarageSlots.StandOf[st.vehicle] = st
end
GarageSlots.STAND_PAD_Z = -232

-- The Aero-Formula's turntable plinth by the promenade fence, east of the HQ (it flies, so it has
-- no bay): the locked Robux showcase or the owned car, at every stage.
GarageSlots.AERO = { x = 95, z = -238, y = 1, d = 22 }

-- The fixed slots of a vehicle (its bay, stand or plinth) at an HQ stage, in the order tried.
function GarageSlots.forVehicle(id: string, stage: number): { Slot }
	local bay = GarageSlots.BayOf[id]
	if bay then
		local y = GarageSlots.floorY(stage)
		return {
			slot("bay_" .. id, "Car", bay.x, GarageSlots.CAR_Z, y, 180, "centre", { 0, 0.5, -0.5, 1, -1 }, { home = { bay.x, GarageSlots.CAR_Z }, maxWidth = GarageSlots.BAY_W - 3, maxLength = GarageSlots.DECK_L }),
		}
	end
	local st = GarageSlots.StandOf[id]
	if st then
		return { slot("stand_" .. id, "Bike", st.x, st.z, 0, 180, "nose", { 0, -0.2 }, { home = { st.x, st.z - 2 }, maxWidth = 2.9 }) }
	end
	if id == "AeroFormula" then
		local a = GarageSlots.AERO
		return { slot("plinth_" .. id, "Car", a.x, a.z, a.y, 0, "centre", { 0 }, { home = { a.x, a.z } }) }
	end
	return {}
end

-- ─────────────────────────────── overflow ───────────────────────────────
-- Tails on a line along the promenade fence (Z -250), noses toward the HQ: only for a vehicle
-- whose own spot is blocked (something left standing in it).
local FENCE_ROW_Z = -244
local function fenceRow(prefix: string, xs: { number }): { Slot }
	local out: { Slot } = {}
	for i, x in xs do
		table.insert(out, slot(prefix .. i, "Any", x, FENCE_ROW_Z, 0, 180, "tail", { 0, 0.5, 1 }))
	end
	return out
end

local EAST_ROW = fenceRow("eastRow", range(114, 210, 8))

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
