--!strict
-- Grand Prix tyres and pit stops. Pure data and small pure functions, shared by the server
-- (RaceService wears every race car and runs the stops, PitService the crews), the client
-- (PitHud, PitCrew, GhostCars) and tools.
--
-- Traction is tyre life, FULL (100 %) down to FLOOR (PitHud's TRACTION gauge shows it). It wears with
-- distance and with cornering load: every 1,000 studs cost BASE_WEAR, plus LOAD_WEAR for each g of
-- lateral load (speed^2 x path curvature at the 10 Hz race tick); bikes wear BIKE_WEAR of that.
-- Driven at 0.85 of the ideal profile on the Grand Prix circuit that is about 14 % a lap on a
-- bike, 19 % on the Rental Kart, 22 % on the Racing Kart and 23-24 % in a single-seater.
--
-- Grip follows traction on a curve (Tyres.grip): the tyres feel close to new down to KNEE, where
-- the team calls BOX BOX, then fall away to the grip floor. A car keeps GRIP_AT_KNEE (90 %) of its
-- grip at the call and GRIP_FLOOR (60 %) at the floor; a bike 95 % and 85 % (two tyres and no
-- downforce: a bike on worn tyres would be hard to hold up). A driver who pits when called never
-- drives on less than about 85 % grip; a single-seater at the floor laps about 30 % slower
-- (TyrePace).
--
-- With the 9-20 s a stop costs (pit lane at the limit plus STOP_TIME) and the worn-tyre lap times
-- in TyrePace, one stop (RaceService's AI rivals at 0.85 skill, stop against no stop):
--   * Sprint (2 laps): never pays.
--   * Grand Prix (3 laps): about even in a car (+0.5 to +1.7 s in a single-seater, -2 s on the
--     Rental Kart); it costs a bike about 9 s.
--   * Feature (4 laps): +14 s in an F2 or F1 (a stop at half distance), +7 s on the Racing Kart,
--     about even in the F4 and on the Rental Kart; it costs a bike about 7 s.
-- A driver who slides about on worn tyres loses more than the ideal profile does, so for a player
-- the stop pays more than this, most of all past the call.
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
Tyres.BASE_WEAR = 1.4 -- traction % per 1,000 studs
Tyres.LOAD_WEAR = 10.5 -- traction % per 1,000 studs per g of lateral load
Tyres.LOAD_CAP = 5 -- g: a sample above this (a bad speed sample) counts as this
Tyres.BIKE_WEAR = 0.75 -- two narrow tyres at low load: bikes wear this share of a car's rate
Tyres.KNEE = 75 -- traction where the tyres go off (Tyres.grip)
Tyres.GRIP_AT_KNEE = 0.9 -- grip left at KNEE
Tyres.GRIP_FLOOR = 0.6 -- grip left at FLOOR
Tyres.BIKE_GRIP_AT_KNEE = 0.95
Tyres.BIKE_GRIP_FLOOR = 0.85
Tyres.BOX_CALL = 75 -- traction under which the team calls BOX BOX (never on the final lap)

-- Pit lane and the stop
Tyres.PIT_LIMIT = 80 / 1.6 -- studs/s between the PIT LIMIT and END LIMIT lines (80 km/h)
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
Tyres.AI_STOP_LAPS = 3 -- AI rivals stop once in races this long or longer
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

-- Tyre friction multiplier for a traction (%): FULL to KNEE loses a little, KNEE to FLOOR the rest.
function Tyres.grip(traction: number, bike: boolean?): number
	local t = math.clamp(traction, Tyres.FLOOR, Tyres.FULL)
	local knee = if bike then Tyres.BIKE_GRIP_AT_KNEE else Tyres.GRIP_AT_KNEE
	if t >= Tyres.KNEE then
		return 1 - (1 - knee) * (Tyres.FULL - t) / (Tyres.FULL - Tyres.KNEE)
	end
	local floor = if bike then Tyres.BIKE_GRIP_FLOOR else Tyres.GRIP_FLOOR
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
