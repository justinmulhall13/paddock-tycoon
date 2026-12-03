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
--   * wear is mostly distance (BASE_WEAR), so every class meets the same strategy: about 22 % a lap
--     in a kart and 23-26 % in a single-seater or the Hypercar at 0.75-0.95 of the ideal profile
--     (faster drivers still wear a little more through the cornering term). A One-Lap Shootout
--     ends near 77 %; a Sprint crosses 60 % late on its final lap and ends at 48-56 % (no stop:
--     the call never comes on the final lap, and the lap or so below the knee costs 1-3 s); a
--     Grand Prix and a Feature cross it on lap 2, before its pit entry;
--   * grip stays close to new down to KNEE (60 %: GRIP_AT_KNEE 0.95 there, a single-seater about
--     2 s a lap slower), then falls away to the vehicle's floor grip at FLOOR (40 %). A car under
--     60 % with a lap or more to go loses more than a stop costs over that lap (it keeps wearing
--     into the floor), one whose tyres stay above 60 % to the flag loses a second or two a lap at
--     most and a stop never pays;
--   * BOX_CALL is the knee: the team calls BOX BOX under 60 % while a stop can still come before
--     the final lap, and AI rivals plan their stop by the same rule (Tyres.stopLap) in any race.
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
Tyres.BASE_WEAR = 4.3 -- traction % per 1,000 studs (21 % of a 4,916-stud Grand Prix lap)
Tyres.LOAD_WEAR = 1.5 -- traction % per 1,000 studs per g of lateral load
Tyres.LOAD_CAP = 5 -- g: a sample above this (a bad speed sample) counts as this
Tyres.BIKE_WEAR = 0 -- pedal bicycles don't wear: a bicycle has to stay planted, and a stop never paid on one
Tyres.KNEE = 60 -- traction where the tyres go off (Tyres.grip)
Tyres.GRIP_AT_KNEE = 0.95 -- grip left at KNEE
Tyres.GRIP_FLOOR = 0.45 -- grip left at FLOOR
-- Karts lose little time a lap per unit of grip (low power, little speed to lose in the bends), so
-- their tyres go further off for a stop to pay on them too (TyrePace: a Rental Kart at 0.5 grip is
-- only 5 % slower, at 0.2 grip 33 %).
Tyres.GRIP_FLOOR_BY_VEHICLE = { RentalKart = 0.2, RacingKart = 0.25 } :: { [string]: number }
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
