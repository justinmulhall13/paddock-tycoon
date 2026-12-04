--!strict
-- Grand Prix tyres and pit stops. Pure data and small pure functions, shared by the server
-- (RaceService wears every race car and runs the stops, PitService the crews), the client
-- (PitHud, PitCrew, GhostCars) and tools.
--
-- Traction is tyre life, FULL (100 %) down to FLOOR (PitHud's TRACTION gauge shows it). It wears with
-- distance and with cornering load: every 1,000 studs cost BASE_WEAR, plus LOAD_WEAR for each g of
-- lateral load (speed^2 x path curvature at the 10 Hz race tick). Pedal bicycles don't wear
-- (BIKE_WEAR 0): a bicycle has to stay planted, and a stop never paid on one. The Grand Prix
-- Motorbike (2026-12-01) is no bicycle: it wears, loses grip and pits like a single-seater
-- (RaceService keys the rule on the Bicycle class, not the Bike seat).
--
-- 2026-12-03 (owner: "theres not benefit to pitting right now make it more necessary once you get
-- like under 60% traction and make other AI drivers pit as well"). Measured on the Grand Prix
-- circuit with RaceService's own prepareAI and pitStep (tools/test_race_launch.luau): a stop
-- costs 9-10 s in a kart and 13.5-15 s in a single-seater or the Hypercar (the lane at PIT_LIMIT,
-- braking into the box, STOP_TIME and back up to speed), but the old curve lost only 1-3 s a lap
-- in a kart and 6-12 s in a single-seater at 60-70 % and the old wear (9-18 % a lap) left a
-- 3-lap Grand Prix at 55-75 %, so a stop lost 5-9 s there and never paid in a kart even in the
-- Feature. Now:
--   * wear is mostly distance (BASE_WEAR), so every class meets the same strategy: 24-25 % a lap in
--     a kart and 25-27 % in a single-seater or the Hypercar at 0.62-0.95 of the ideal profile
--     (faster drivers still wear a little more through the cornering term). A One-Lap Shootout
--     ends near 75 %; a Sprint crosses 60 % late on its final lap and ends at 47-51 % (no stop:
--     the call never comes on the final lap, and the part lap below the knee costs a few seconds);
--     a Grand Prix and a Feature cross it on lap 2, a fifth of a lap or more before its pit entry
--     even on distance alone (review fix the same day: at first the cornering term alone took a
--     slow car under it there);
--   * grip stays close to new down to KNEE (60 %: GRIP_AT_KNEE 0.95 there, a single-seater about
--     2 s a lap slower), then falls away to the vehicle's floor grip at FLOOR (40 %). A car under
--     60 % with a lap or more to go loses more than a stop costs over that lap (it keeps wearing
--     into the floor), one whose tyres stay above 60 % to the flag loses a second or two a lap at
--     most and a stop never pays;
--   * BOX_CALL is the knee: the team calls BOX BOX under 60 % while a stop can still come before
--     the final lap, and AI rivals plan their stop by the same rule (Tyres.stopLap) in any race,
--     moving it only to a lap that costs little more (AI_SPREAD, Tyres.raceLoss).
-- Karts lose little time a lap per unit of grip (low power, little speed to lose in the bends), so
-- their floor grip is lower (GRIP_FLOOR_BY_VEHICLE) for a stop to pay on them too.
--
-- Race cars carry the state as model attributes (RaceService writes them, DriveController and
-- PitHud read them):
--   TyreGrip  tyre friction multiplier, Tyres.grip(traction)
--   TyreWear  100 - traction (%)
--   PitLimit  pit-lane speed limit (studs/s)
--   PitCall   true while the team calls the car in (traction under BOX_CALL and a stop can still
--             come before the final lap: this lap's pit entry is ahead, or the next lap is not the last)
--   PitState  nil | "Lane" (on the pit lane) | "Wait" (in the box, crew busy) | "Service" | "Out"
--   PitAt     server time the current stop started (PitState "Service")
--   PitServed set as PitState turns "Out": true when the stop fitted new tyres, false when it was
--             abandoned
local TyrePace = require("./TyrePace")

local Tyres = {}

Tyres.FULL = 100
Tyres.FLOOR = 40 -- traction never falls below this
-- Distance alone takes a car under BOX_CALL well before lap 2's pit entry (85 % of the way round,
-- about 56 % on a 4,916-stud lap, 57 % on one 3 % shorter), so the slowest driver, whose cornering
-- load adds next to nothing, still gets the call there with a fifth of a lap to spare (2026-12-03
-- review: at 4.3 distance left 60.9 % at that entry and a slow kart missed its only stop).
Tyres.BASE_WEAR = 5.0 -- traction % per 1,000 studs (24 % of the eased 4,869-stud Grand Prix lap; lap 2's pit entry at 55 %, 56 % on a lap 3 % shorter)
Tyres.LOAD_WEAR = 0.75 -- traction % per 1,000 studs per g of lateral load
Tyres.LOAD_CAP = 5 -- g: a sample above this (a bad speed sample) counts as this
Tyres.BIKE_WEAR = 0 -- pedal bicycles don't wear: a bicycle has to stay planted, and a stop never paid on one
Tyres.KNEE = 60 -- traction where the tyres go off (Tyres.grip)
Tyres.GRIP_AT_KNEE = 0.95 -- grip left at KNEE
Tyres.GRIP_FLOOR = 0.45 -- grip left at FLOOR
-- Karts lose little time a lap per unit of grip (low power, little speed to lose in the bends), so
-- their tyres go further off for a stop to pay on them too (TyrePace: a Rental Kart at 0.5 grip is
-- only 5 % slower, at 0.3 grip about 20 %). Raised from 0.2 / 0.25 (owner 2026-12-03: softer for
-- beginners who skip BOX BOX): 0.3 is the most that still lets a Rental Kart stop pay at 58 %.
Tyres.GRIP_FLOOR_BY_VEHICLE = { RentalKart = 0.3, RacingKart = 0.3 } :: { [string]: number }
Tyres.BIKE_GRIP_AT_KNEE = 0.95 -- pedal bicycles
Tyres.BIKE_GRIP_FLOOR = 0.85
Tyres.BOX_CALL = 60 -- traction under which the team calls BOX BOX (only while a stop can still come before the final lap)

-- Pit lane and the stop
Tyres.PIT_LIMIT = 100 / 1.6 -- studs/s between the PIT LIMIT and END LIMIT lines (100 km/h)
Tyres.STOP_SPEED = 2 -- studs/s: slower than this inside your box starts the stop
Tyres.BOX_SLACK = 2 -- studs outside the painted box that still count as in it
Tyres.LEAVE_DISTANCE = 3 -- a car this far from where it stopped has left: the stop is cancelled
Tyres.STOP_TIME = 5 -- seconds from the stop starting to the release
-- the stop's timeline (seconds from its start), shared by the server's jack and the crew animation
Tyres.JACK_UP = { 0.45, 0.75 } -- the front jack lifts the car
Tyres.WHEEL_OFF = 1.35 -- old wheels come off
Tyres.WHEEL_ON = 2.55 -- new wheels go on
Tyres.JACK_DOWN = { 4.15, 4.45 } -- the car is let down
Tyres.SIGNAL = 4.55 -- the lollipop goes up; the car goes at STOP_TIME
Tyres.JACK_LIFT = 0.45 -- studs a car is lifted
Tyres.BIKE_LIFT = 0.3 -- studs a motorbike is lifted on its paddock stand

-- AI rivals (one stop at most, planned by Tyres.stopLap, in any race long enough for it)
Tyres.AI_EARLY = 0.25 -- chance an AI rival that stops goes in a lap earlier than its tyres ask (not before lap 1)
Tyres.AI_LATE = 0.15 -- chance it goes a lap later (never at the end of the final lap)
Tyres.AI_BRAKE = 0.55 -- share of its braking limit an AI rival uses into the pit lane and its box
-- An AI rival moves its stop off its best lap (for variety, to split team-mates or for a busy
-- crew) only to a lap whose stop loses at most this share of a lap more on worn tyres
-- (Tyres.raceLoss). In a 4-lap Feature a stop at the end of lap 1 or 3 leaves a stint of three
-- laps that runs into the floor (10-35 s lost, 2026-12-03 review), so there it stays on lap 2.
Tyres.AI_SPREAD = 0.03
Tyres.LOSS_STEPS = 40 -- slices a lap in Tyres.raceLoss

local G_STUDS = 9.81 / 0.448 -- 1 g in studs/s^2 (VehicleSpecs.METERS_PER_STUD)

-- Traction lost over `distance` studs at `speed` studs/s on a path of `curvature` (1/studs);
-- `bike` is a pedal bicycle (none lost).
function Tyres.wear(distance: number, speed: number, curvature: number, bike: boolean): number
	if distance <= 0 then
		return 0
	end
	local g = math.min(Tyres.LOAD_CAP, speed * speed * math.abs(curvature) / G_STUDS)
	local w = distance / 1000 * (Tyres.BASE_WEAR + Tyres.LOAD_WEAR * g)
	return if bike then w * Tyres.BIKE_WEAR else w
end

-- Tyre friction multiplier for a traction (%): FULL to KNEE loses a little, KNEE to FLOOR the rest
-- (down to the vehicle's own floor when `vehicleId` has one; `bike` a pedal bicycle's curve).
function Tyres.grip(traction: number, bike: boolean?, vehicleId: string?): number
	local t = math.clamp(traction, Tyres.FLOOR, Tyres.FULL)
	local knee = if bike then Tyres.BIKE_GRIP_AT_KNEE else Tyres.GRIP_AT_KNEE
	if t >= Tyres.KNEE then
		return 1 - (1 - knee) * (Tyres.FULL - t) / (Tyres.FULL - Tyres.KNEE)
	end
	local floor = if bike
		then Tyres.BIKE_GRIP_FLOOR
		else (vehicleId and Tyres.GRIP_FLOOR_BY_VEHICLE[vehicleId]) or Tyres.GRIP_FLOOR
	return knee - (knee - floor) * (Tyres.KNEE - t) / (Tyres.KNEE - Tyres.FLOOR)
end

-- The lap at whose end a car wearing `wearPerLap` traction % a lap stops in a race of `laps` laps:
-- the first lap whose pit entry (`entryShare` of the way round it) it reaches under BOX_CALL,
-- which is when the team calls it in. Nil when that is the final lap or later (no stop pays: the
-- tyres stay above the knee to the pit entry of the last lap that can end in a stop).
function Tyres.stopLap(wearPerLap: number, laps: number, entryShare: number): number?
	if wearPerLap <= 0 then
		return nil
	end
	for k = 1, laps - 1 do
		if Tyres.FULL - wearPerLap * (k - 1 + entryShare) < Tyres.BOX_CALL then
			return k
		end
	end
	return nil
end

-- Seconds a car lapping in `lapTime` on fresh tyres and wearing `wearPerLap` traction % a lap
-- loses to worn tyres over a race of `laps` laps with one stop at the end of lap `stopLap` (nil: no
-- stop), the stop itself left out. It compares the laps a stop could come on (RaceService planStops
-- and startPit): the tyres come off at the end of the stop lap and the new set wears from there.
function Tyres.raceLoss(wearPerLap: number, lapTime: number, vehicleId: string, laps: number, stopLap: number?): number
	local n = Tyres.LOSS_STEPS
	local slice = lapTime / n
	local loss = 0
	for i = 1, laps * n do
		local x = (i - 0.5) / n -- laps driven at the middle of the slice
		local since = if stopLap and x > stopLap then x - stopLap else x
		local traction = math.max(Tyres.FLOOR, Tyres.FULL - wearPerLap * since)
		loss += slice * (Tyres.lapFactor(vehicleId, Tyres.grip(traction, false, vehicleId)) - 1)
	end
	return loss
end

-- Lap time on tyres at `grip` over the fresh lap (TyrePace; an unknown vehicle takes the F4's).
function Tyres.lapFactor(vehicleId: string, grip: number): number
	local row = TyrePace.LAP[vehicleId] or TyrePace.LAP.F4
	local grips = TyrePace.GRIPS
	if not row or #row ~= #grips then
		return 1
	end
	local g = math.clamp(grip, grips[#grips], grips[1])
	for i = 1, #grips - 1 do
		local a, b = grips[i], grips[i + 1]
		if g >= b then
			local u = if a > b then (a - g) / (a - b) else 0
			return row[i] + (row[i + 1] - row[i]) * u
		end
	end
	return row[#row]
end

-- How far the jack has the car up (0..1) at `elapsed` seconds into a stop.
function Tyres.jack(elapsed: number): number
	local up, down = Tyres.JACK_UP, Tyres.JACK_DOWN
	local function ease(u: number): number
		local c = math.clamp(u, 0, 1)
		return c * c * (3 - 2 * c)
	end
	if elapsed <= up[1] or elapsed >= down[2] then
		return 0
	end
	if elapsed < up[2] then
		return ease((elapsed - up[1]) / (up[2] - up[1]))
	end
	if elapsed > down[1] then
		return 1 - ease((elapsed - down[1]) / (down[2] - down[1]))
	end
	return 1
end

return Tyres
