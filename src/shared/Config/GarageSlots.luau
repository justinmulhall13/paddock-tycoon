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
--   stage 0 camp
--     bikes    in the bike rack (Facility bikeRack: a ground rail along X at Z -189 with a hoop every
--              3 studs from X 29.5): each bike between two hoops with its front tyre at the rail, on
--              the container side first (the bike buy pad stands on the track side). Garage reads
--              the hoops off the built rack (GarageSlots.rack) and falls back to the layout here.
--              Their prompts stand over the rack's sign, which is between them and the track side.
--     cars     inside the container (X 24..52, Z -208..-196, open at +X), nose to the open end,
--              clear of the workbench legs (Z -207.7..-205.2): the first one in the lane between
--              them and the toolbox (drawer fronts at Z -198.75), the second one short of the
--              toolbox pad (X 45, Z -202) and, once the toolbox and tyres (Z -199.1..-196.5, to
--              X 39.2) are in, past the tyres toward the open end
--     overflow the alley between the gazebo (X 2..16) and the container, nose to the track; then
--              the row along the promenade fence east of the HQ; then a row behind the camp
--   stage 1 workshop (X -32..32, Z -204..-170, bays X -25..-7 and 7..25 on the track side)
--     bikes    outside against the east end wall (X 32), nose to the wall, by the bike pad (X 44)
--     cars     karts nose out in each bay, clear of the bay's pad (X -16 / 16, Z -186); then the west
--              side between the workbench (X -28.6) and bay 1's pad; then the longer cars across a
--              bay just inside its roller door (door slots, which shut that bay's opening, so never
--              the locked showcase); karts also fit by the east tyre racks and behind each bay's
--              pad, between the pads at Z -197. The Team Office kiosk on the pier between the bays
--              (X -2.1..2.1) and the floor in front of it stay clear: the door slots end 4.4 studs
--              short of it
--     overflow a row in front of the workshop's promenade wall either side of its door (X -2..2),
--              then the row along the fence east of the HQ
--   stage 2+ factory (hall X -70..70, Z -228..-170, garages X -64..-38 / -30..-4 / 4..30 / 38..64)
--     bikes    inside the hall along its promenade wall, either side of the entrance (X -5..5),
--              clear of the parts racks (X 32..52) and the pads at Z -213
--     cars     on the four lifts (posts 6.5 either side of each garage centre at Z -200, beam 5.6 up),
--              then either side of each garage's pad (Z -186), nose to the opening; the two by the
--              middle pier end 2.5 or more off the Team Office kiosk on it (X -2.3..2.3) and its mat
--     overflow the row along the fence east of the reflecting pools (X 21..67)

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

local FC, FW, FF = 0.5, 0.3, 0.4 -- Land.FLOOR_CONTAINER / _WORKSHOP / _FACTORY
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

-- ─────────────────────────────── stage 0: the camp ───────────────────────────────
GarageSlots.RACK_Z = -189 -- bike rack rail line (Facility bikeRack)
GarageSlots.RACK_HOOPS = { 29.5, 32.5, 35.5, 38.5 } -- hoop X positions when the built rack can't be read
local RAIL_HALF = 0.2 -- the rail is 0.4 deep
local TYRE_GAP = 0.15 -- front tyre to the rail
-- The rack's sign (X 32..36) and its posts stand on the rail line up to Y 3.8, between the bikes
-- and the track side their owner walks up from. Just over a bike (Y 3.2..3.5) the prompt is lower
-- than their top, so a level camera at head height loses it behind them from most of the track
-- side; half a stud over their top, every camera from head height up sees it over them.
local RACK_PROMPT_Y = 3.8 + 0.5

-- Rack slots from the hoop positions along the rail (sorted X): the gaps between neighbouring hoops
-- (middle first, under the sign), then one past each end hoop; each on the far side of the rail
-- from the track first, then on the track side.
function GarageSlots.rack(hoops: { number }, z: number): { Slot }
	local xs = table.clone(hoops)
	table.sort(xs)
	local gaps: { number } = {}
	for i = 1, #xs - 1 do
		table.insert(gaps, (xs[i] + xs[i + 1]) / 2)
	end
	local mid = (xs[1] + xs[#xs]) / 2
	table.sort(gaps, function(a: number, b: number): boolean
		local da, db = math.abs(a - mid), math.abs(b - mid)
		if math.abs(da - db) > 1e-6 then
			return da < db
		end
		return a < b
	end)
	local pitch = if #xs > 1 then (xs[#xs] - xs[1]) / (#xs - 1) else 3
	table.insert(gaps, xs[1] - pitch / 2)
	table.insert(gaps, xs[#xs] + pitch / 2)
	local out: { Slot } = {}
	local home = { mid, z }
	-- container side: nose to the track (+Z), front tyre at the rail
	for i, x in gaps do
		table.insert(out, slot("rackBack" .. i, "Bike", x, z - RAIL_HALF - TYRE_GAP, 0, 180, "nose", { 0, -0.3, -0.6 }, { home = home, maxWidth = 2.6, promptY = RACK_PROMPT_Y }))
	end
	-- track side: nose to the promenade (-Z)
	for i, x in gaps do
		table.insert(out, slot("rackFront" .. i, "Bike", x, z + RAIL_HALF + TYRE_GAP, 0, 0, "nose", { 0, -0.3, -0.6 }, { home = home, maxWidth = 2.6, promptY = RACK_PROMPT_Y }))
	end
	return out
end

local CAMP_CARS: { Slot } = {
	-- nose to the open end (+X); the first one's tail at the back wall (inner face X 24.3). Garage's
	-- clearance box is 0.1 bigger than the car all round. The first one is centred in the 6.45-wide
	-- lane between the bench legs (Z -205.2) and the drawer fronts (Z -198.75); its box touches both
	-- at 6.25 wide, so it takes a car up to 6.2 (the Rental Kart is 6.1). That lane only holds for a
	-- car up to 8.9 long: a longer one's box (from X 24.55) reaches tyre stack 1 (Z -199.1, from X
	-- 33.7), which narrows the lane to 6.1 and on this line clears no car wider than 5.55, so once
	-- the toolbox is in a long car goes to the second one. The second one's box touches the leg at
	-- X 35.7 at 7.2 wide while the toolbox pad stands, so it takes a car up to 7.15 (the Shifter
	-- Kart is 7.03); once the tyres are in it slides out past them, where the container's whole
	-- inner width (11.4) is clear.
	-- Both stand on one line seen from the open end (Z -201.975 and -201.5), so the back one's name
	-- tag stands higher. At the karts' height (1.52) a tag's centre is 4.24 over the floor, and from
	-- eyes near that height (first person at the doors, a low camera) the front tag covers the back
	-- one. 6.25 over the floor (Y 6.75, 2 higher) parts the two cards on a 1080-pixel-tall screen from
	-- every first-person eye at the doors and every default camera behind a player standing at X 50
	-- to 60 (zoom 8 to 15, pitch 5 to 25 degrees). A camera above the door header's underside sees
	-- the back of the container only low down, so no height clears both tags for every eye; the tag
	-- stands 3 toward the nose (over the kart's front, 3 studs nearer the doors), which keeps it under
	-- the header from more of the higher cameras and, being nearer, parts it further from the front
	-- tag. Both tags draw only whole (labelWhole: PadFX steps a card down through its smaller sizes
	-- before hiding it), so where the header, the roof or the front card would still cut the back
	-- card it hides, and on a phone, where at full size the side walls cut both, they draw smaller
	-- or hide. The real PadFX on the mocked runtime, against the camp as built (both stages, the
	-- Shifter Kart at its slot and slid 6), over those eyes (930 each): never a cut or overlapping
	-- card; both cards 81.9 % at 1080 pixels, 79.0 % at 720 and 23.6 % on a phone (390), at least
	-- one 99.5 %, 99.0 % and 80.2 % (drawn as they were, the back card was cut 19.0 % at 1080 and
	-- 24.2 % at 720, and on a phone one card or the other was cut or covered 99.9 %).
	slot("containerBack", "Car", 24.65, -201.975, FC, -90, "tail", { 0, 0.25, 0.5, 0.75, 1 }, { home = { 38, -202 }, maxWidth = 6.2, labelY = 6.25, labelAhead = 3, labelWhole = true }),
	slot("containerFront", "Car", 40, -201.5, FC, -90, "nose", { 0, -0.3, -0.6, 0.5, 1, 2, 3, 4, 6, 8, 10 }, { home = { 38, -202 }, maxWidth = 7.15, labelWhole = true }),
}

-- ─────────────────────────────── stage 1: the workshop ───────────────────────────────
local WS_BIKES: { Slot } = {}
for i, z in range(-194, -179, 2.5) do
	table.insert(WS_BIKES, slot("eastWall" .. i, "Bike", 32.45, z, 0, 90, "nose", { 0, -0.3 }, { maxWidth = 2.3 }))
end

local WS_CARS: { Slot } = {
	-- nose at the bay line (the shed floor ends at the back wall's inner face, Z -170.4), sliding
	-- out of the opening while the front tyres stay on the floor: karts
	slot("bay1", "Car", -16, -171.1, FW, 180, "nose", range(0, 3, 0.5), { home = { -16, -180 } }),
	slot("bay2", "Car", 16, -171.1, FW, 180, "nose", range(0, 3, 0.5), { home = { 16, -180 } }),
	-- west side: workbench (X -31.6..-28.6, Z -193..-179) to bay 1's pad circle (X -20.75); takes
	-- a car up to 17 long and leaves most of bay 1's opening (X -21..-7) clear
	slot("west", "Car", -24.7, -170.75, FW, 180, "nose", { 0, -0.5, -1, -1.5 }, { home = { -24.7, -180 }, maxWidth = 7.4 }),
	-- across the bay just inside the roller door, nose to the pier between the bays: the long
	-- cars, side-on to the track (inner face Z -170.4 to the bay pad circle at Z -181.25). A car
	-- here spans the 18-wide opening, so these come after west and never take the showcase.
	slot("bay1side", "Car", -16, -174.35, FW, -90, "centre", { 0, 0.5, -0.5, 1, -1 }, { home = { -16, -180 }, maxWidth = 7.4, door = true }),
	slot("bay2side", "Car", 16, -174.35, FW, 90, "centre", { 0, -0.5, 0.5, -1, 1 }, { home = { 16, -180 }, maxWidth = 7.4, door = true }),
	-- east side, karts only: bay 2's pad (X 20.75) to the tyre racks (X 28.9, Z from -181.7)
	slot("east", "Car", 24.7, -170.75, FW, 180, "nose", { 0, -0.3 }, { home = { 24.7, -176 }, maxWidth = 7.4, maxLength = 10.6 }),
	-- behind each bay's pad: between the pads at Z -197, from the bay pad back toward the door wall
	slot("bay1rear", "Car", -16, -191, FW, 180, "nose", { 0, -0.5, -1 }, { home = { -16, -196 }, maxWidth = 6.2, maxLength = 12.4 }),
	slot("bay2rear", "Car", 16, -191, FW, 180, "nose", { 0, -0.5, -1 }, { home = { 16, -196 }, maxWidth = 6.2, maxLength = 12.4 }),
}

-- ─────────────────────────────── stage 2+: the factory ───────────────────────────────
local GARAGE_X = { -51, -17, 17, 51 }

local FAC_BIKES: { Slot } = {}
do
	local xs = { 8.5, 11.1, 13.7, 16.3, 18.9, 21.5, 24.1, 26.7, -8.5, -11.1, -13.7, -16.3, -18.9, -21.5, -24.1, -26.7 }
	for i, x in xs do
		-- nose to the promenade wall (inner face Z -227.4)
		table.insert(FAC_BIKES, slot("frontWall" .. i, "Bike", x, -227.05, FF, 0, "nose", { 0, -0.3 }, { home = { x, -224 }, maxWidth = 2.5 }))
	end
end

local FAC_CARS: { Slot } = {}
for i, gx in GARAGE_X do
	-- between the lift posts (inner faces 6.1 from the centre), under the beam
	table.insert(FAC_CARS, slot("lift" .. i, "Car", gx, -200, FF, 180, "centre", { 0, 0.5, -0.5, 1, -1, 1.5, -1.5 }, { home = { gx, -195 }, maxWidth = 11.4 }))
end
for i, gx in GARAGE_X do
	for j, side in { -1, 1 } do
		-- beside the garage's pad, nose at the opening (the back wall's inner face is Z -170.6)
		table.insert(FAC_CARS, slot(("side%d%d"):format(i, j), "Car", gx + side * 8.5, -171.2, FF, 180, "nose", { 0, -0.5, -1 }, { home = { gx + side * 8.5, -180 }, maxWidth = 7.4 }))
	end
end

-- ─────────────────────────────── overflow ───────────────────────────────
-- Tails on a line along the promenade fence (Z -250), noses toward the HQ.
local FENCE_ROW_Z = -244
local function fenceRow(prefix: string, xs: { number }): { Slot }
	local out: { Slot } = {}
	for i, x in xs do
		table.insert(out, slot(prefix .. i, "Any", x, FENCE_ROW_Z, 0, 180, "tail", { 0, 0.5, 1 }))
	end
	return out
end

local EAST_ROW = fenceRow("eastRow", range(75, 211, 8))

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
	concat({
		-- the camp alley: gazebo poles at X 16 to the container's end wall at X 24
		slot("alley", "Any", 20.1, -207.6, 0, 180, "tail", { 0, 0.5, 1, 1.5 }, { maxWidth = 7.2 }),
	}, EAST_ROW, fenceRow("campRow", { 0, 8, -8, 16, -16 })),
	concat(fenceRow("shedRow", { 10, -10, 18, -18, 26, -26 }), EAST_ROW),
	EAST_ROW,
}

local function group(stage: number): number
	return math.clamp(stage, 0, 2) + 1
end

-- Garage slots for an HQ stage, in fill order. Stage 0's bikes come from GarageSlots.rack.
function GarageSlots.forStage(stage: number): { Slot }
	local g = group(stage)
	if g == 1 then
		return concat(GarageSlots.rack(GarageSlots.RACK_HOOPS, GarageSlots.RACK_Z), CAMP_CARS)
	elseif g == 2 then
		return concat(WS_BIKES, WS_CARS)
	end
	return concat(FAC_BIKES, FAC_CARS)
end

-- The same without the rack's bikes (Garage adds the ones it reads off the built rack).
function GarageSlots.carsForStage(stage: number): { Slot }
	local g = group(stage)
	if g == 1 then
		return table.clone(CAMP_CARS)
	end
	return GarageSlots.forStage(stage)
end

-- The tidy parking row(s) beside the HQ, for whatever the garage has no room for.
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
