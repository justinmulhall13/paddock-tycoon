--!strict
-- Grand Prix tyres and pit stops. Pure data and small pure functions, shared by the server
-- (RaceService wears every race car and runs the stops, PitService the crews), the client
-- (PitHud, PitCrew, GhostCars) and tools.
--
-- Traction is tyre life, FULL (100 %) down to FLOOR (PitHud's TRACTION gauge shows it). It wears with
-- distance and with cornering load: every 1,000 studs cost BASE_WEAR, plus LOAD_WEAR for each g of
-- lateral load (speed^2 x path curvature at the 10 Hz race tick). Driven at 0.85 of the ideal
-- profile on the Grand Prix circuit that is about 25 % a lap on the Rental Kart, 29 % on the Racing
-- Kart and 30-31 % in a single-seater, so the tyres hit the floor during lap 2. Bikes don't wear
-- (BIKE_WEAR 0): a bike has to stay planted, and a stop never paid on one.
--
-- Grip follows traction on a curve (Tyres.grip): the tyres feel close to new down to KNEE, then
-- fall away to the grip floor: GRIP_AT_KNEE (90 %) at the knee, GRIP_FLOOR (50 %) at the floor, 45 %
-- on the Racing Kart and 40 % on the Rental Kart (karts lose less time per unit of grip).
--
-- A stop costs about 13 s in a kart and 15-18 s in a single-seater (the pit lane at PIT_LIMIT
-- between limitIn and limitOut, braking into the box, STOP_TIME and back up to speed). Estimated
-- gain of one stop against none at 0.85 skill (TyrePace worn-lap factors, one car, no traffic):
--   * Sprint (2 laps): about even (Rental Kart -7 s, F4 0 s, F1 +3 s): no call, AI rivals stay out.
--   * Grand Prix (3 laps): +4.5 s Rental Kart, +5.5 s Racing Kart, +7 s F4, +12 s F2 / F1.
--   * Feature (4 laps): +13 to +21 s in every car.
-- A driver who slides about on worn tyres loses more than the ideal profile does, so for a player
-- the stop pays more than this.
--
-- Race cars carry the state as model attributes (RaceService writes them, DriveController and
-- PitHud read them):
--   TyreGrip  tyre friction multiplier, Tyres.grip(traction)
--   TyreWear  100 - traction (%)
--   PitLimit  pit-lane speed limit (studs/s)
--   PitCall   true while the team calls the car in (traction under BOX_CALL, not on the final lap)
--   PitState  nil | "Lane" (on the pit lane) | "Wait" (in the box, crew busy) | "Service" | "Out"
--   PitAt     server time the current stop started (PitState "Service")
--   PitServed set as PitState turns "Out": true when the stop fitted new tyres, false when it was
--             abandoned
local TyrePace = require("./TyrePace")

local Tyres = {}

Tyres.FULL = 100
Tyres.FLOOR = 50 -- traction never falls below this
Tyres.BASE_WEAR = 1.8 -- traction % per 1,000 studs
Tyres.LOAD_WEAR = 13.7 -- traction % per 1,000 studs per g of lateral load
Tyres.LOAD_CAP = 5 -- g: a sample above this (a bad speed sample) counts as this
Tyres.BIKE_WEAR = 0 -- bikes don't wear: a bike has to stay planted, and a stop never paid on one
Tyres.KNEE = 75 -- traction where the tyres go off (Tyres.grip)
Tyres.GRIP_AT_KNEE = 0.9 -- grip left at KNEE
Tyres.GRIP_FLOOR = 0.5 -- grip left at FLOOR
-- Karts lose less time a lap per unit of grip (low power, little speed to lose in the bends), so
-- their tyres go further off for a stop to pay on them too.
Tyres.GRIP_FLOOR_BY_VEHICLE = { RentalKart = 0.4, RacingKart = 0.45 } :: { [string]: number }
Tyres.BIKE_GRIP_AT_KNEE = 0.95
Tyres.BIKE_GRIP_FLOOR = 0.85
Tyres.BOX_CALL = 75 -- traction under which the team calls BOX BOX (never on the final lap)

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
Tyres.BIKE_LIFT = 0.3 -- studs a bike is lifted on its stand

-- AI rivals
Tyres.AI_STOP_LAPS = 3 -- AI rivals stop once (and players are called in) in races this long or longer
Tyres.AI_EARLY = 0.3 -- chance an AI rival stops a lap earlier than its tyres ask (not before lap 1)
Tyres.AI_BRAKE = 0.55 -- share of its braking limit an AI rival uses into the pit lane and its box

local G_STUDS = 9.81 / 0.448 -- 1 g in studs/s^2 (VehicleSpecs.METERS_PER_STUD)

-- Traction lost over `distance` studs at `speed` studs/s on a path of `curvature` (1/studs).
function Tyres.wear(distance: number, speed: number, curvature: number, bike: boolean): number
	if distance <= 0 then
		return 0
	end
	local g = math.min(Tyres.LOAD_CAP, speed * speed * math.abs(curvature) / G_STUDS)
	local w = distance / 1000 * (Tyres.BASE_WEAR + Tyres.LOAD_WEAR * g)
	return if bike then w * Tyres.BIKE_WEAR else w
end

-- Tyre friction multiplier for a traction (%): FULL to KNEE loses a little, KNEE to FLOOR the rest
-- (down to the vehicle's own floor when `vehicleId` has one).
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
