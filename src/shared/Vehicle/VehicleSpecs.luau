--!strict
-- Physical vehicle specs for the realistic driving model (VehiclePhysics) and the AI/ghost speed
-- envelope (SpeedProfile). Pure Luau, no Roblox types, so tools/test_physics.luau can run it.
--
-- Units: SI (kg, m, s, N, N·m, W, rad, m²). Dynamics run at METERS_PER_STUD = 0.448, so
-- studs/s × 1.6 is a real km/h and Vehicles.vmax (studs/s) is a real top speed.
--
-- Scale: the car models were built at roughly 0.28 m/stud, so at 0.448 m/stud each model is
-- 1.35-1.8x the size of the real car. Every length here (wheelbase, track, wheel radius, CoG
-- height, suspension travel, tyre relaxation length) and the wheel inertia are the real car's
-- values scaled up to the model's length (Vehicles.length), so this fallback geometry matches
-- what VehicleService builds from the assets. Masses, powers, tyre friction and drag are
-- real-world values, tuned so each car's flat-ground top speed matches vmax.
--
-- Downforce: the ladder caps top speeds well below the real cars' (an F4 tops out at 146 km/h
-- here), so a real car's lift coefficient would leave the junior formulas, the Heritage car and
-- the hypercar with almost no aero grip at the speeds they actually reach. Their clA is raised so
-- each makes roughly its real share of downforce at its ladder speeds: every formula car pulls
-- 2+ g in fast corners, and the GP-1 Champion about 4.5 g lateral and 5 g braking near vmax.
--
-- Top speed: every engine car is geared so the limiter in top gear sits 3 % above vmax. The
-- torque curve fades from redline to zero at the limiter, so the car settles just under it
-- (a soft governor, no limiter bounce). Bikes spin out the same way at their cadence limit.
--
-- Bikes: riders are power-limited (sustained power plus a sprint bonus that fades with speed),
-- with cadence-based gearing that always shifts itself. The ladder wants a bike clearly faster
-- than a sprinting runner and still slower than the Rental Kart, so the rider power is a game
-- value, not a real human's 250-400 W: RustyBike 4 kW (vmax 41 studs/s, 66 km/h), RoadBike
-- 5.2 kW (vmax 47, 75 km/h). Only RIDER_DRIVE_PITCH of the drive force's pitch moment reaches
-- the tyres, so the front still steers while the rider stamps on the pedals.
--
-- Bike grip is a game value too. The Dirt Track oval's bends cap every lap (runners are capped
-- in them too, Track/FootPace), so the bikes corner far harder than a real bicycle: about 1.52 g
-- lateral on asphalt for RustyBike's fat balloon tyres and 1.56 g for RoadBike's skinny slicks,
-- well under the Rental Kart's 1.77 g, so a bike never out-laps the kart (on the 300-stud oval
-- the kart's grip has to make up for the bikes' quicker launches out of the bends).
-- Only the lateral peak moves: tyre.longGrip keeps the longitudinal peak at 1.45 /
-- 1.52, so braking stays endo-limited and launches wheelie-limited as before, and the 20 fps
-- stress test keeps the narrow chassis upright (a full-mu raise made it hop and roll on hard
-- braking near a standstill).
local Vehicles = require("../Config/Vehicles")
local EngineVoice = require("./EngineVoice")

export type Kind = "Car" | "Kart" | "Bike"
export type Curve = { { number } } -- { rpm, value }
export type Engine = {
	idleRpm: number,
	redlineRpm: number,
	limiterRpm: number, -- torque is zero here (fuel cut / cadence limit)
	torque: Curve, -- full-throttle crank torque { rpm, N·m }
	inertia: number, -- kg·m² at the crank
	braking: number, -- N·m engine braking at redline with the throttle shut (0 for riders)
	powerW: number?, -- rated peak power (rider: sustained power)
	rider: boolean?, -- human-powered: rpm = cadence, freewheel, no engine braking
	launchRpm: number?, -- auto-clutch slip target at full throttle from standstill
	sprintW: number?, -- rider: extra power at standstill, fading to 0 at sprintFade
	sprintFade: number?, -- rider: m/s where the sprint bonus is gone
}
export type Gearbox = {
	ratios: { number }, -- gearbox ratios (overall = ratio × final)
	reverse: number, -- positive ratio, applied backwards
	final: number,
	shiftTime: number, -- s of torque cut per shift
	upRpm: number, -- auto upshift point
	downRpm: number, -- auto downshift point
	efficiency: number?, -- driveline efficiency (default 0.92)
}
export type Pacejka = { B: number, C: number, E: number }
export type Tyre = {
	mu: number, -- peak friction at nominal (static) load on dry asphalt
	loadSensitivity: number, -- mu ∝ (Fz / Fz0) ^ -loadSensitivity
	lat: Pacejka, -- slip angle in radians
	long: Pacejka, -- slip ratio
	rolling: number, -- rolling resistance coefficient on asphalt
	relax: number?, -- relaxation length, m
	longGrip: number?, -- longitudinal peak as a fraction of the lateral peak (friction ellipse, default 1)
	rearBias: number?, -- extra lateral grip on the rear tyres (rear peak x (1 + b); wider rears, a planted balance)
}
-- A helicopter's flight model (VehiclePhysics heliStep; SI unless marked studs). The geometry is
-- BodyKit's template: the Hull box is the collision chassis VehicleService builds (its centre is
-- the centre of mass) and the four skid contacts are its Wheel_ points.
export type Heli = {
	liftG: number, -- rotor thrust at full rotor speed, in weights
	liftOff: number, -- rotor speed share (0..1) below which the rotor can't lift the weight
	maxSpeed: number, -- m/s, level flight with the nose at pitchMax
	climb: number, -- m/s, full climb
	descend: number, -- m/s, full descent (eased near the ground)
	yawRate: number, -- rad/s, full pedal
	pitchMax: number, -- rad, nose down at full speed (and up braking)
	bankMax: number, -- rad
	spoolUp: number, -- s from a stopped rotor to flight speed
	spoolDown: number, -- s from flight speed to a stop
	skidMu: number, -- skid friction on the ground
	hullW: number, -- studs: the collision box (and the inertia the attitude control assumes)
	hullH: number,
	hullL: number,
	hullY: number, -- studs: its centre above the skids' bottom
	hullZ: number, -- studs: its centre along the template (nose -Z)
}

export type RearSteer = { share: number, from: number, to: number }

export type Spec = {
	id: string,
	kind: Kind,
	vmax: number, -- studs/s, copied from Config/Vehicles (the design ladder)
	massKg: number, -- incl. driver
	cogHeight: number, -- m
	weightFront: number, -- static fraction on the front axle
	wheelbase: number,
	trackFront: number,
	trackRear: number, -- m (fallback geometry)
	wheelRadiusFront: number,
	wheelRadiusRear: number,
	wheelWidth: number, -- m
	wheelInertia: number, -- kg·m² per wheel (incl. tyre)
	engine: Engine,
	gearbox: Gearbox,
	drive: "RWD" | "AWD",
	diff: "Open" | "Locked", -- karts run a solid axle
	frontShare: number, -- AWD: share of drive torque to the front axle (0 for RWD)
	tyre: Tyre,
	brakes: { torque: number, bias: number }, -- total max brake torque N·m, front share
	aero: { cdA: number, clA: number, balance: number }, -- m², m², front share of downforce
	suspension: {
		freqFront: number, -- Hz, sprung corner frequency at static load
		freqRear: number,
		damping: number, -- damping ratio
		travel: number, -- m of bump (and of droop) from the rest pose
		antiRoll: number, -- anti-roll bar rate as a fraction of the wheel rate
	},
	-- lock at 0 km/h; fraction removed at vmax; slack: slip the Standard assist's grip-limited lock lets
	-- the front tyres run past their peak, in peak slips (1.2 planted GP-1 Champion to 2 on the karts)
	-- rear: four-wheel steering (the Apex Hypercar only; nil = the rear wheels never steer). The rear
	-- wheels turn against the front ones by `share` of the front angle up to `from` studs/s, fading
	-- to nothing at `to` studs/s (VehicleSpecs.rearSteer), and every wheel follows Ackermann
	steering: { lockDeg: number, speedReduction: number, slack: number, rear: RearSteer? },
	bike: { maxLeanDeg: number }?,
	flight: { thrust: number, lift: number, maxSpeed: number, turnRate: number }?, -- N, N, m/s, rad/s
	heli: Heli?, -- a helicopter (the Sky Shuttle): VehiclePhysics flies it on its rotor
	sound: EngineVoice.Profile, -- engine voice (VehicleFX); the bikes' is silent (volume 0)
}

local VehicleSpecs = {}

VehicleSpecs.METERS_PER_STUD = 0.448
VehicleSpecs.G = 9.81
VehicleSpecs.AIR_DENSITY = 1.225
VehicleSpecs.DRIVELINE_EFFICIENCY = 0.92
-- Extra rolling resistance per unit of surface drag above 1 (grass, gravel, sand): the rolling
-- coefficient on a surface is tyre.rolling × drag + OFFROAD_RESISTANCE × (drag − 1).
VehicleSpecs.OFFROAD_RESISTANCE = 0.12
-- Envelope calibration: how much of the ideal friction the simulated assists actually use.
VehicleSpecs.TRACTION_USE = 0.96 -- TC holds the driven tyres just past peak slip
VehicleSpecs.BRAKE_USE = 0.93 -- ABS cycles around peak slip
VehicleSpecs.LATERAL_USE = 0.94 -- steady cornering never has both axles exactly at peak
-- Full and Standard cars get arcade grip (2026-11-19, the owner: "super grippy, no skidding unless
-- I press the handbrake"): the lateral tyre force is ASSIST_LAT_GRIP times the real tyre's, but
-- never past ASSIST_ROLL of the static rollover limit (half track over CoG height), so a narrow,
-- tall kart keeps its real tyres and never tips over. Pro and bikes keep the real tyres. The
-- envelope (AI pace, lap-time tables, the economy) uses the assisted grip, like Standard.
VehicleSpecs.ASSIST_LAT_GRIP = 1.3
VehicleSpecs.ASSIST_ROLL = 0.85
-- Standard's grip-limited lock lets the front tyres run this share of their peak slip: just under
-- where they squeal and mark (VehiclePhysics skid from 0.9), so a held lock never skids
local STEER_SLACK = 0.85
-- Share of the tyres' slip-angle drag a steady bend costs (VehicleSpecs.bendDrag). A leaned bike
-- corners partly on camber, so its tyres drag less for the same cornering force; both shares
-- were measured against the vehicle physics on a circle (full throttle at a held radius).
VehicleSpecs.BEND_DRAG = 1.0
VehicleSpecs.BEND_DRAG_BIKE = 0.6
-- Bikes: the rider holds the drive acceleration under this share of the wheelie limit g·b/h
-- (b = CoM to rear axle, h = CoM height), in the simulation and the envelope alike.
VehicleSpecs.WHEELIE_USE = 0.8
-- Bikes: under drive the rider shifts forward over the bars, so only this share of the drive
-- force's pitch moment (rear load transfer) reaches the tyres. Keeps the front tyre loaded
-- enough to steer while pedalling hard through a corner. The same share applies while coasting
-- and to a steered front tyre's drag, so a full-lock turn never unloads the rear.
VehicleSpecs.RIDER_DRIVE_PITCH = 0.35
-- Bikes: while braking the rider braces back, so this share of the braking force's pitch moment
-- reaches the tyres (keeps the rear loaded, and planted, under hard braking in a bend).
VehicleSpecs.RIDER_BRAKE_PITCH = 0.8
-- Bikes: the rider's brakes hold each tyre to this share of what its cornering force leaves
-- (VehiclePhysics; the motorbike's envelope brakes on it too, so its laps match the physics).
VehicleSpecs.BIKE_BRAKE_RHO = 0.85
-- Bikes: the rider's grip-limited steering lock (VehiclePhysics), at every assist level. The lock
-- lets the bike corner on BIKE_LOCK_USE_FAST of the tyre friction (kinematically) where that needs
-- only a small angle (fast bends) and BIKE_LOCK_USE_SLOW where it needs a large one (slow hairpins,
-- where the steered front tyre also drags the bike back), blended between the two angles, plus
-- BIKE_LOCK_SLIP of the peak slip angle. The envelope's bends (VehicleSpecs.bend) use the same lock.
-- 2026-11-22 (the owner: the bikes' turning radius "a little bit smaller, like tinily"): USE_SLOW
-- went from 0.7 to 0.77 and the mechanical lock got BIKE_MECH_TIGHTEN, so the full-lock circles
-- up to about 18 studs/s are about 9 % tighter (tools/test_physics.luau bikeCircle). USE_FAST is
-- unchanged: in fast bends the circle already runs the tyres near their grip.
VehicleSpecs.BIKE_LOCK_USE_FAST = 0.95
VehicleSpecs.BIKE_LOCK_USE_SLOW = 0.77
VehicleSpecs.BIKE_LOCK_BLEND_FROM = math.rad(6)
VehicleSpecs.BIKE_LOCK_BLEND_TO = math.rad(14)
VehicleSpecs.BIKE_LOCK_SLIP = 0.1
-- Bikes: the mechanical lock (Config/Vehicles steerLow / steerHigh) is tightened by this factor on
-- its tangent, so the low-speed full-lock circle (wheelbase / tan(lock)) shrinks by 1 - 1/factor.
VehicleSpecs.BIKE_MECH_TIGHTEN = 1.1

local S = VehicleSpecs.METERS_PER_STUD
local G = VehicleSpecs.G
local RHO = VehicleSpecs.AIR_DENSITY

-- Enum.Material name -> grip multiplier on tyre mu. A hit part's "Grip" attribute replaces it.
VehicleSpecs.SURFACE_GRIP = {
	Asphalt = 1.0,
	Concrete = 0.97,
	Pavement = 0.95,
	Slate = 0.93,
	Basalt = 0.93,
	Granite = 0.92,
	Limestone = 0.85,
	Sandstone = 0.85,
	Brick = 0.88,
	Cobblestone = 0.8,
	SmoothPlastic = 0.9,
	Plastic = 0.9,
	Neon = 0.9,
	Metal = 0.75,
	DiamondPlate = 0.82,
	CorrodedMetal = 0.78,
	Wood = 0.8,
	WoodPlanks = 0.8,
	Marble = 0.7,
	Glass = 0.65,
	Fabric = 0.8,
	Foil = 0.75,
	Rock = 0.8,
	CrackedLava = 0.8,
	Salt = 0.7,
	Grass = 0.6,
	LeafyGrass = 0.6,
	Ground = 0.9,
	Pebble = 0.5,
	Sand = 0.45,
	Mud = 0.4,
	Snow = 0.35,
	Glacier = 0.2,
	Ice = 0.15,
	Water = 0.3,
} :: { [string]: number }

-- Enum.Material name -> rolling drag multiplier (1 = asphalt). A hit part's "Drag" attribute
-- replaces it. See OFFROAD_RESISTANCE for how it turns into resistance.
VehicleSpecs.SURFACE_DRAG = {
	Grass = 1.6,
	LeafyGrass = 1.7,
	Ground = 1.3,
	Pebble = 2.5,
	Sand = 3.0,
	Mud = 3.0,
	Snow = 2.2,
	Glacier = 1.2,
	Ice = 1.0,
	Water = 3.0,
	Cobblestone = 1.15,
	Rock = 1.3,
} :: { [string]: number }

VehicleSpecs.DEFAULT_GRIP = 0.9
VehicleSpecs.DEFAULT_DRAG = 1.0

function VehicleSpecs.rollingCoefficient(spec: Spec, drag: number): number
	return spec.tyre.rolling * drag + VehicleSpecs.OFFROAD_RESISTANCE * math.max(0, drag - 1)
end

-- Pacejka magic formula, normalised so the peak is 1.
function VehicleSpecs.magic(p: Pacejka, x: number): number
	local bx = p.B * x
	return math.sin(p.C * math.atan(bx - p.E * (bx - math.atan(bx))))
end

-- Slip (angle or ratio) where the normalised magic formula peaks.
function VehicleSpecs.peakSlip(p: Pacejka): number
	local best, bestX = -1, 0.1
	local x = 0.002
	while x < 1.5 do
		local m = VehicleSpecs.magic(p, x)
		if m > best then
			best, bestX = m, x
		end
		x += 0.002
	end
	return bestX
end

local function interp(curve: Curve, x: number): number
	local n = #curve
	if x <= curve[1][1] then
		return curve[1][2]
	end
	for i = 2, n do
		local b = curve[i]
		if x <= b[1] then
			local a = curve[i - 1]
			local t = (x - a[1]) / (b[1] - a[1])
			return a[2] + (b[2] - a[2]) * t
		end
	end
	return curve[n][2]
end

-- Rider power available at a road speed (m/s): sustained power plus a sprint that fades with speed.
function VehicleSpecs.riderPower(spec: Spec, speedMs: number): number
	local e = spec.engine
	local p = e.powerW or 250
	local sw, fade = e.sprintW or 0, e.sprintFade or 1
	if sw > 0 and speedMs < fade then
		p += sw * (1 - math.max(speedMs, 0) / fade)
	end
	return p
end

-- Full-throttle crank torque (N·m) at rpm. Riders also need the road speed (sprint bonus).
function VehicleSpecs.torqueAt(spec: Spec, rpm: number, speedMs: number?): number
	local e = spec.engine
	local t = interp(e.torque, rpm)
	if e.rider then
		local w = math.max(rpm, 1) * math.pi / 30
		t = math.min(t, VehicleSpecs.riderPower(spec, speedMs or 0) / w)
	end
	return math.max(t, 0)
end

------------------------------------------------------------------------------------------------
-- Builders

type Real = {
	length: number, -- m, real overall length (the model length / this = scale)
	wheelbase: number,
	trackFront: number,
	trackRear: number,
	rFront: number,
	rRear: number,
	width: number, -- tyre width
	cog: number,
	wheelInertia: number,
}

type EngineIn = {
	family: string,
	powerW: number,
	idle: number,
	redline: number,
	limiter: number,
	inertia: number,
	braking: number,
	launch: number?, -- fraction of the limiter
	-- riders
	rider: boolean?,
	sprintW: number?,
	sprintFade: number?, -- fraction of vmax
	crankTorque: number?,
}

type GearsIn = {
	count: number,
	first: number, -- 1st-gear limiter speed as a fraction of vmax
	final: number,
	shiftTime: number,
	up: number, -- fraction of limiter
	down: number, -- fraction of limiter
	reverse: number, -- reverse-gear limiter speed as a fraction of vmax
	efficiency: number?,
	spread: number?, -- progression exponent (<1 = wider low gears)
}

type Params = {
	id: string,
	kind: Kind,
	real: Real,
	massKg: number,
	weightFront: number,
	engine: EngineIn,
	gears: GearsIn,
	drive: "RWD" | "AWD",
	diff: "Open" | "Locked",
	frontShare: number?,
	tyre: Tyre,
	brakeG: number, -- brake torque capacity as a deceleration in g
	bias: number,
	cdA: number?, -- if nil, solved so the sustained power holds dragMargin × vmax (bikes)
	dragMargin: number?,
	clA: number,
	balance: number,
	suspension: { freqFront: number, freqRear: number, damping: number, travel: number, antiRoll: number },
	maxLeanDeg: number?,
	rearSteer: RearSteer?, -- four-wheel steering (Spec.steering.rear)
	flight: { thrustG: number, liftG: number, speedFrac: number, turnRate: number }?,
	heli: Heli?,
	sound: EngineVoice.ProfileIn, -- engine voice (Vehicle/EngineVoice), filled with its defaults
}

-- Torque shapes: { rpm / limiter, torque / peak torque }. The last point is the limiter (0).
local SHAPES: { [string]: Curve } = {
	Kart4T = { { 0, 0.62 }, { 0.45, 0.86 }, { 0.65, 1.0 }, { 0.85, 0.95 }, { 0.959, 0.86 }, { 1, 0 } },
	Kart2T = { { 0, 0.3 }, { 0.3, 0.46 }, { 0.55, 0.76 }, { 0.75, 0.95 }, { 0.85, 1.0 }, { 0.93, 0.95 }, { 0.964, 0.88 }, { 1, 0 } },
	Inline4 = { { 0, 0.56 }, { 0.35, 0.8 }, { 0.55, 0.95 }, { 0.72, 1.0 }, { 0.85, 0.96 }, { 0.966, 0.86 }, { 1, 0 } },
	V6 = { { 0, 0.55 }, { 0.35, 0.78 }, { 0.55, 0.93 }, { 0.75, 1.0 }, { 0.88, 0.97 }, { 0.966, 0.88 }, { 1, 0 } },
	V6Turbo = { { 0, 0.45 }, { 0.3, 0.74 }, { 0.45, 0.97 }, { 0.6, 1.0 }, { 0.8, 0.98 }, { 0.969, 0.86 }, { 1, 0 } },
	HybridV6 = { { 0, 0.62 }, { 0.33, 0.86 }, { 0.5, 0.97 }, { 0.7, 1.0 }, { 0.85, 0.96 }, { 0.967, 0.9 }, { 1, 0 } },
	V8 = { { 0, 0.5 }, { 0.3, 0.72 }, { 0.5, 0.88 }, { 0.7, 0.98 }, { 0.8, 1.0 }, { 0.9, 0.97 }, { 0.963, 0.9 }, { 1, 0 } },
	HybridV8 = { { 0, 0.85 }, { 0.3, 0.95 }, { 0.5, 1.0 }, { 0.75, 0.98 }, { 0.966, 0.88 }, { 1, 0 } },
}

local function engineFrom(e: EngineIn, vmaxMs: number): Engine
	if e.rider then
		local tq = e.crankTorque or 100
		return {
			idleRpm = 0,
			redlineRpm = e.redline,
			limiterRpm = e.limiter,
			torque = { { 0, tq }, { e.redline, tq }, { e.limiter, 0 } },
			inertia = e.inertia,
			braking = 0,
			powerW = e.powerW,
			rider = true,
			sprintW = e.sprintW or 0,
			sprintFade = (e.sprintFade or 0.75) * vmaxMs,
		}
	end
	local shape = SHAPES[e.family]
	assert(shape, "unknown engine family " .. e.family)
	-- peak torque so the curve's peak power equals powerW
	local best = 0
	for i = 0, 400 do
		local f = i / 400
		local w = f * e.limiter * math.pi / 30
		best = math.max(best, interp(shape, f) * w)
	end
	local peak = e.powerW / best
	local torque: Curve = {}
	for _, pt in shape do
		table.insert(torque, { math.floor(pt[1] * e.limiter + 0.5), math.floor(pt[2] * peak * 10 + 0.5) / 10 })
	end
	torque[1][1] = 0
	return {
		idleRpm = e.idle,
		redlineRpm = e.redline,
		limiterRpm = e.limiter,
		torque = torque,
		inertia = e.inertia,
		braking = e.braking,
		powerW = e.powerW,
		launchRpm = math.floor((e.launch or 0.62) * e.limiter + 0.5),
	}
end

local function round(x: number, places: number): number
	local m = 10 ^ places
	return math.floor(x * m + 0.5) / m
end

-- The mechanical steering lock (degrees) the physics uses for a Config/Vehicles lock: a bike's is
-- tightened by BIKE_MECH_TIGHTEN on its tangent.
local function mechLock(kind: Kind, deg: number): number
	if kind ~= "Bike" then
		return deg
	end
	return round(math.deg(math.atan(math.tan(math.rad(deg)) * VehicleSpecs.BIKE_MECH_TIGHTEN)), 2)
end

local TOP_GEAR_MARGIN = 1.03

local function build(p: Params): Spec
	local v = Vehicles.ById[p.id]
	assert(v, "VehicleSpecs: no Vehicles entry for " .. p.id)
	local vmaxMs = v.vmax * S
	local real = p.real
	local k = v.length * S / real.length -- model scale over the real car
	local rF, rR = real.rFront * k, real.rRear * k
	local rDrive = rR
	local engine = engineFrom(p.engine, vmaxMs)
	local wLim = engine.limiterRpm * math.pi / 30
	local gi = p.gears
	-- overall ratios: top gear reaches the limiter at TOP_GEAR_MARGIN × vmax (the driven tyres
	-- slip ~1-2 % at top speed, and the torque fades to zero at the limiter), 1st at gi.first × vmax
	local gTop = wLim * rDrive / (TOP_GEAR_MARGIN * vmaxMs)
	local g1 = wLim * rDrive / (gi.first * vmaxMs)
	local ratios = {}
	local spread = gi.spread or 0.88
	for i = 1, gi.count do
		local t = if gi.count > 1 then ((i - 1) / (gi.count - 1)) ^ spread else 1
		local g = g1 * (gTop / g1) ^ t
		ratios[i] = round(g / gi.final, 3)
	end
	local gRev = wLim * rDrive / (gi.reverse * vmaxMs)
	local eff = gi.efficiency or VehicleSpecs.DRIVELINE_EFFICIENCY
	local m = p.massKg
	local cdA = p.cdA
	if cdA == nil then
		-- solve the drag so the sustained power holds dragMargin × vmax on asphalt
		local vd = (p.dragMargin or 1.08) * vmaxMs
		local pw = (engine.powerW or 0) * eff
		local roll = p.tyre.rolling * m * G * vd
		cdA = math.max(0.02, (pw - roll) / (0.5 * RHO * vd ^ 3))
	end
	local h = v.handling
	local lockLow = mechLock(p.kind, h.steerLow)
	local lockHigh = mechLock(p.kind, h.steerHigh)
	local spec: Spec = {
		id = p.id,
		kind = p.kind,
		vmax = v.vmax,
		massKg = m,
		cogHeight = round(real.cog * k, 3),
		weightFront = p.weightFront,
		wheelbase = round(real.wheelbase * k, 3),
		trackFront = round(real.trackFront * k, 3),
		trackRear = round(real.trackRear * k, 3),
		wheelRadiusFront = round(rF, 3),
		wheelRadiusRear = round(rR, 3),
		wheelWidth = round(real.width * k, 3),
		wheelInertia = round(real.wheelInertia * k * k, 3),
		engine = engine,
		gearbox = {
			ratios = ratios,
			reverse = round(gRev / gi.final, 3),
			final = gi.final,
			shiftTime = gi.shiftTime,
			upRpm = math.floor(gi.up * engine.limiterRpm + 0.5),
			downRpm = math.floor(gi.down * engine.limiterRpm + 0.5),
			efficiency = eff,
		},
		drive = p.drive,
		diff = p.diff,
		frontShare = if p.drive == "AWD" then p.frontShare or 0.4 else 0,
		tyre = {
			mu = p.tyre.mu,
			loadSensitivity = p.tyre.loadSensitivity,
			lat = p.tyre.lat,
			long = p.tyre.long,
			rolling = p.tyre.rolling,
			relax = round((p.tyre.relax or 0.3) * k, 3),
			longGrip = p.tyre.longGrip or 1,
			rearBias = p.tyre.rearBias,
		},
		brakes = {
			torque = math.floor(p.brakeG * m * G * (rF + rR) * 0.5 + 0.5),
			bias = p.bias,
		},
		aero = { cdA = round(cdA :: number, 3), clA = p.clA, balance = p.balance },
		suspension = {
			freqFront = p.suspension.freqFront,
			freqRear = p.suspension.freqRear,
			damping = p.suspension.damping,
			travel = round(p.suspension.travel * k, 3),
			antiRoll = p.suspension.antiRoll,
		},
		steering = {
			lockDeg = lockLow,
			speedReduction = round(1 - lockHigh / lockLow, 3),
			slack = STEER_SLACK,
			rear = p.rearSteer,
		},
		bike = if p.maxLeanDeg then { maxLeanDeg = p.maxLeanDeg } else nil,
		flight = if p.flight
			then {
				thrust = math.floor(p.flight.thrustG * m * G + 0.5),
				lift = math.floor(p.flight.liftG * m * G + 0.5),
				maxSpeed = round(p.flight.speedFrac * vmaxMs, 2),
				turnRate = p.flight.turnRate,
			}
			else nil,
		heli = p.heli,
		sound = EngineVoice.profile(p.sound),
	}
	return spec
end

------------------------------------------------------------------------------------------------
-- The ladder

local SLICK_LAT: Pacejka = { B = 11, C = 1.45, E = 0.2 }
local SLICK_LONG: Pacejka = { B = 14, C = 1.6, E = 0.3 }
local KART_LAT: Pacejka = { B = 11, C = 1.4, E = 0.1 }
local KART_LONG: Pacejka = { B = 14, C = 1.6, E = 0.2 }
-- stiff in cornering (peak at about 5 degrees of slip): a planted bike corners on small slip
-- angles, so a bend costs the rider little power in tyre drag and the tyres never look loose
local BIKE_LAT: Pacejka = { B = 22, C = 1.3, E = 0 }
local BIKE_LONG: Pacejka = { B = 12, C = 1.6, E = 0 }
local CROSSPLY_LAT: Pacejka = { B = 9, C = 1.4, E = 0 }
local CROSSPLY_LONG: Pacejka = { B = 12, C = 1.6, E = 0.1 }

local REAR_BIAS = 0.08 -- open-wheelers: wide rears (a planted balance under power)
local function formula(id: string, power: number, mu: number, cdA: number, clA: number, brakeG: number): Params
	-- shared open-wheel template; F4..F2 override geometry and engines below
	return {
		id = id,
		kind = "Car",
		real = {
			length = 5.6,
			wheelbase = 3.6,
			trackFront = 1.6,
			trackRear = 1.55,
			rFront = 0.36,
			rRear = 0.36,
			width = 0.37,
			cog = 0.28,
			wheelInertia = 1.2,
		},
		massKg = 798,
		weightFront = 0.45,
		engine = {
			family = "HybridV6",
			powerW = power,
			idle = 4000,
			redline = 11800,
			limiter = 12200,
			inertia = 0.06,
			braking = 55,
			launch = 0.6,
		},
		gears = { count = 8, first = 0.31, final = 3.0, shiftTime = 0.03, up = 0.955, down = 0.6, reverse = 0.12 },
		drive = "RWD",
		diff = "Open",
		tyre = { mu = mu, loadSensitivity = 0.12, lat = SLICK_LAT, long = SLICK_LONG, rolling = 0.013, relax = 0.3, rearBias = REAR_BIAS },
		brakeG = brakeG,
		bias = 0.57,
		cdA = cdA,
		clA = clA,
		balance = 0.44,
		suspension = { freqFront = 3.4, freqRear = 3.6, damping = 0.5, travel = 0.05, antiRoll = 0.5 },
		-- the GP-1 (F1): a hybrid V6 that rises to a clean scream, the edge an octave up over the top
		sound = {
			kind = "HybridV6",
			idlePitch = 0.55,
			redlinePitch = 2.1,
			curve = 1.1,
			volume = 1,
			edge = 0.32,
			edgeFrom = 0.45,
			eqLow = 0,
			eqMid = -2,
			eqHigh = 4,
			distortion = 0.05,
		},
	}
end

local PARAMS: { Params } = {}

local rustyBike: Params = {
	id = "RustyBike",
	kind = "Bike",
	real = {
		length = 1.75,
		wheelbase = 1.06,
		trackFront = 0,
		trackRear = 0,
		rFront = 0.335,
		rRear = 0.335,
		width = 0.045,
		cog = 0.78,
		wheelInertia = 0.12,
	},
	massKg = 95,
	weightFront = 0.48,
	engine = {
		family = "Rider",
		rider = true,
		powerW = 4000,
		sprintW = 1200,
		sprintFade = 0.6,
		crankTorque = 560,
		idle = 0,
		redline = 124,
		limiter = 128,
		inertia = 0.08,
		braking = 0,
	},
	gears = { count = 7, first = 0.22, final = 1, shiftTime = 0.09, up = 0.74, down = 0.53, reverse = 0.12, efficiency = 0.95 },
	drive = "RWD",
	diff = "Open",
	-- fat balloon tyres: lateral peak 1.62, longitudinal 1.62 x 0.895 = 1.45
	tyre = { mu = 1.62, loadSensitivity = 0.05, lat = BIKE_LAT, long = BIKE_LONG, rolling = 0.008, relax = 0.15, longGrip = 0.895 },
	brakeG = 0.8,
	bias = 0.6,
	dragMargin = 1.08,
	clA = 0,
	balance = 0.5,
	suspension = { freqFront = 3.0, freqRear = 3.0, damping = 0.55, travel = 0.03, antiRoll = 0 },
	maxLeanDeg = 48,
	sound = { kind = "Rider", idlePitch = 1, redlinePitch = 1.01, volume = 0 }, -- no engine (VehicleFX plays tyre roll and ticks)
}
table.insert(PARAMS, rustyBike)

local roadBike: Params = {
	id = "RoadBike",
	kind = "Bike",
	real = {
		length = 1.72,
		wheelbase = 0.99,
		trackFront = 0,
		trackRear = 0,
		rFront = 0.335,
		rRear = 0.335,
		width = 0.028,
		cog = 0.76,
		wheelInertia = 0.08,
	},
	massKg = 80,
	weightFront = 0.48,
	engine = {
		family = "Rider",
		rider = true,
		powerW = 5200,
		sprintW = 1500,
		sprintFade = 0.6,
		crankTorque = 700,
		idle = 0,
		redline = 124,
		limiter = 128,
		inertia = 0.06,
		braking = 0,
	},
	gears = { count = 11, first = 0.22, final = 1, shiftTime = 0.06, up = 0.74, down = 0.55, reverse = 0.1, efficiency = 0.97 },
	drive = "RWD",
	diff = "Open",
	-- skinny slicks: lateral peak 1.66, longitudinal 1.66 x 0.916 = 1.52
	tyre = { mu = 1.66, loadSensitivity = 0.05, lat = BIKE_LAT, long = BIKE_LONG, rolling = 0.005, relax = 0.15, longGrip = 0.916 },
	brakeG = 0.85,
	bias = 0.62,
	dragMargin = 1.08,
	clA = 0,
	balance = 0.5,
	suspension = { freqFront = 3.0, freqRear = 3.0, damping = 0.55, travel = 0.03, antiRoll = 0 },
	maxLeanDeg = 50,
	sound = { kind = "Rider", idlePitch = 1, redlinePitch = 1.01, volume = 0 }, -- no engine (VehicleFX plays tyre roll and ticks)
}
table.insert(PARAMS, roadBike)

local rentalKart: Params = {
	id = "RentalKart",
	kind = "Kart",
	real = {
		length = 1.9,
		wheelbase = 1.06,
		trackFront = 1.0,
		trackRear = 1.15,
		rFront = 0.13,
		rRear = 0.14,
		width = 0.18,
		cog = 0.26,
		wheelInertia = 0.05,
	},
	massKg = 165,
	weightFront = 0.42,
	engine = {
		family = "Kart4T",
		powerW = 9500,
		idle = 1700,
		redline = 3500,
		limiter = 3650,
		inertia = 0.03,
		braking = 3,
		launch = 0.85,
	},
	-- a three-step automatic standing in for the rental kart's CVT
	gears = { count = 3, first = 0.5, final = 1, shiftTime = 0.1, up = 0.97, down = 0.6, reverse = 0.25 },
	drive = "RWD",
	diff = "Locked",
	-- grippier than both bikes so neither ever out-laps it (1.77 g), just under the Shifter Kart
	tyre = { mu = 1.95, loadSensitivity = 0.08, lat = KART_LAT, long = KART_LONG, rolling = 0.02, relax = 0.12, rearBias = 0.2 },
	brakeG = 1.4,
	bias = 0.3, -- hydraulic brakes on all four wheels, rear-biased
	cdA = 0.62,
	clA = 0,
	balance = 0.5,
	suspension = { freqFront = 4.0, freqRear = 4.0, damping = 0.5, travel = 0.025, antiRoll = 0 },
	-- a small four-stroke single: light, buzzy and raspy, high-pitched, much quieter than a car.
	-- Played fast and pitch-shifted up (a small engine), the lows cut, distorted, with the putt of
	-- its one cylinder (firing every other turn: rpm / 120 Hz) chopping it at low rpm
	sound = {
		kind = "Single",
		idlePitch = 1.05,
		redlinePitch = 2.2,
		curve = 0.9,
		volume = 0.5,
		throttleGain = 0.5,
		crossFrom = 0.15,
		crossTo = 0.55,
		edge = 0.4,
		edgeOctave = 2,
		edgeFrom = 0.1,
		eqLow = -14,
		eqMid = 2,
		eqHigh = 4,
		distortion = 0.45,
		pitchShift = 1.25,
		chop = 0.55,
		chopRate = 8.3,
		chopFade = 0.7,
	},
}
table.insert(PARAMS, rentalKart)

local racingKart: Params = {
	id = "RacingKart",
	kind = "Kart",
	real = {
		length = 1.85,
		wheelbase = 1.04,
		trackFront = 1.06,
		trackRear = 1.22,
		rFront = 0.13,
		rRear = 0.14,
		width = 0.2,
		cog = 0.24,
		wheelInertia = 0.05,
	},
	massKg = 175,
	weightFront = 0.42,
	engine = {
		family = "Kart2T",
		powerW = 20000,
		idle = 3500,
		redline = 13300,
		limiter = 13800,
		inertia = 0.012,
		braking = 4,
		launch = 0.7,
	},
	gears = { count = 6, first = 0.48, final = 6, shiftTime = 0.06, up = 0.955, down = 0.62, reverse = 0.2 },
	drive = "RWD",
	diff = "Locked",
	tyre = { mu = 1.95, loadSensitivity = 0.08, lat = KART_LAT, long = KART_LONG, rolling = 0.018, relax = 0.12, rearBias = 0.2 },
	brakeG = 1.5,
	bias = 0.3,
	cdA = 0.55,
	clA = 0,
	balance = 0.5,
	suspension = { freqFront = 4.2, freqRear = 4.2, damping = 0.5, travel = 0.025, antiRoll = 0 },
	-- a revvy two-stroke: higher and buzzier still (it fires every turn, too fast to putt), a
	-- ring-ding rasp that climbs a long way up the rpm, a little louder than the Rental Kart
	sound = {
		kind = "TwoStroke",
		idlePitch = 0.95,
		redlinePitch = 2.6,
		curve = 1.15,
		volume = 0.6,
		throttleGain = 0.55,
		crossFrom = 0.2,
		crossTo = 0.6,
		edge = 0.55,
		edgeOctave = 2,
		edgeFrom = 0.05,
		eqLow = -16,
		eqMid = 0,
		eqHigh = 6,
		distortion = 0.55,
		pitchShift = 1.4,
		chop = 0.15,
		chopRate = 16.7,
		chopFade = 0.3,
	},
}
table.insert(PARAMS, racingKart)

do
	local f4 = formula("F4", 120000, 1.6, 0.85, 3.4, 3.0)
	f4.real = {
		length = 4.4,
		wheelbase = 2.75,
		trackFront = 1.5,
		trackRear = 1.45,
		rFront = 0.3,
		rRear = 0.31,
		width = 0.28,
		cog = 0.3,
		wheelInertia = 0.9,
	}
	f4.massKg = 570
	f4.weightFront = 0.42
	f4.engine = {
		family = "Inline4",
		powerW = 120000,
		idle = 2500,
		redline = 7050,
		limiter = 7300,
		inertia = 0.12,
		braking = 25,
		launch = 0.65,
	}
	f4.gears = { count = 6, first = 0.4, final = 3.6, shiftTime = 0.06, up = 0.955, down = 0.6, reverse = 0.15 }
	f4.bias = 0.6
	f4.balance = 0.42
	f4.suspension = { freqFront = 2.8, freqRear = 3.0, damping = 0.5, travel = 0.05, antiRoll = 0.4 }
	-- the junior formulas get smoother up the ladder: the F4's four-cylinder is the roughest, a
	-- grainy mid-range bark with a little chop at idle
	f4.sound = {
		kind = "Inline4",
		idlePitch = 0.62,
		redlinePitch = 1.7,
		curve = 0.95,
		volume = 0.8,
		edge = 0.12,
		edgeFrom = 0.6,
		eqLow = -3,
		eqMid = 4,
		eqHigh = 0,
		distortion = 0.28,
		chop = 0.18,
		chopRate = 4,
		chopFade = 0.35,
	}
	table.insert(PARAMS, f4)

	local f3 = formula("F3", 280000, 1.52, 1.0, 4.5, 3.8)
	f3.real = {
		length = 4.97,
		wheelbase = 3.0,
		trackFront = 1.55,
		trackRear = 1.5,
		rFront = 0.3,
		rRear = 0.32,
		width = 0.3,
		cog = 0.29,
		wheelInertia = 1.0,
	}
	f3.massKg = 673
	f3.weightFront = 0.43
	f3.engine = {
		family = "V6",
		powerW = 280000,
		idle = 3000,
		redline = 8500,
		limiter = 8800,
		inertia = 0.1,
		braking = 35,
		launch = 0.62,
	}
	f3.gears = { count = 6, first = 0.38, final = 3.4, shiftTime = 0.05, up = 0.955, down = 0.6, reverse = 0.14 }
	f3.bias = 0.58
	f3.balance = 0.43
	f3.suspension = { freqFront = 3.0, freqRear = 3.2, damping = 0.5, travel = 0.05, antiRoll = 0.45 }
	-- F3: a naturally aspirated V6, rounder and less gritty than the F4, a touch higher at the top
	f3.sound = {
		kind = "V6",
		idlePitch = 0.6,
		redlinePitch = 1.85,
		curve = 1,
		volume = 0.88,
		edge = 0.2,
		edgeFrom = 0.55,
		eqLow = 0,
		eqMid = 1,
		eqHigh = 2,
		distortion = 0.15,
		chop = 0.06,
		chopRate = 4,
		chopFade = 0.3,
	}
	table.insert(PARAMS, f3)

	local f2 = formula("F2", 455000, 1.62, 1.15, 4.3, 4.5)
	f2.real = {
		length = 5.22,
		wheelbase = 3.135,
		trackFront = 1.53,
		trackRear = 1.5,
		rFront = 0.33,
		rRear = 0.34,
		width = 0.33,
		cog = 0.29,
		wheelInertia = 1.1,
	}
	f2.massKg = 795
	f2.weightFront = 0.44
	f2.engine = {
		family = "V6Turbo",
		powerW = 455000,
		idle = 3000,
		redline = 9300,
		limiter = 9600,
		inertia = 0.09,
		braking = 45,
		launch = 0.6,
	}
	f2.gears = { count = 6, first = 0.36, final = 3.3, shiftTime = 0.045, up = 0.955, down = 0.6, reverse = 0.13 }
	f2.suspension = { freqFront = 3.2, freqRear = 3.4, damping = 0.5, travel = 0.05, antiRoll = 0.5 }
	-- F2: a turbo V6, smooth and muffled by the turbo (softer mids, fuller lows), with a whistle
	-- on the edge layer through the whole rev range
	f2.sound = {
		kind = "V6Turbo",
		idlePitch = 0.52,
		redlinePitch = 1.95,
		curve = 1,
		volume = 0.92,
		edge = 0.18,
		edgeFrom = 0.15,
		eqLow = 4,
		eqMid = -5,
		eqHigh = 2,
		distortion = 0.08,
		pitchShift = 0.95,
	}
	table.insert(PARAMS, f2)

	-- the Grand Prix Motorbike (owner, play-test 2026-12-01: "I want at the end as well moto
	-- bikes, add it before GP-1"): a prototype race bike, the rider tucked behind the screen. A
	-- single-track vehicle like the bicycles (kind "Bike": two mounts, the rider's lean, lock and
	-- brakes), but with an engine: a 17,500 rpm four-cylinder through a six-speed box that shifts
	-- itself (a quickshifter: no clutch, no gear lever, like a bicycle's). Real geometry: 2.05 m
	-- long, 1.45 m wheelbase, 17-inch slicks, 157 kg plus the rider. The slicks' grip and the
	-- winglets' downforce are game values (like the formula cars' raised clA): enough to sit between
	-- the Formula 2 and the GP-1 on every lap it may drive (tools/test_physics). Braking is
	-- stoppie-limited (VehicleSpecs.RIDER_BRAKE_PITCH), launches wheelie-limited (WHEELIE_USE).
	local moto: Params = {
		id = "Moto",
		kind = "Bike",
		real = {
			length = 2.05,
			wheelbase = 1.45,
			trackFront = 0,
			trackRear = 0,
			rFront = 0.3,
			rRear = 0.32,
			width = 0.16,
			cog = 0.42,
			wheelInertia = 0.5,
		},
		massKg = 235,
		weightFront = 0.52,
		engine = {
			family = "Inline4",
			powerW = 190000,
			idle = 4500,
			redline = 17500,
			limiter = 18000,
			inertia = 0.012,
			braking = 20,
			launch = 0.45,
		},
		gears = { count = 6, first = 0.3, final = 2.6, shiftTime = 0.02, up = 0.955, down = 0.6, reverse = 0.12 },
		drive = "RWD",
		diff = "Open",
		tyre = { mu = 2.05, loadSensitivity = 0.05, lat = BIKE_LAT, long = BIKE_LONG, rolling = 0.012, relax = 0.2, longGrip = 1.0 },
		brakeG = 2.6,
		bias = 0.75,
		cdA = 0.3,
		clA = 0.5,
		balance = 0.5,
		suspension = { freqFront = 3.0, freqRear = 3.2, damping = 0.5, travel = 0.04, antiRoll = 0 },
		maxLeanDeg = 62,
		-- a screaming four-cylinder that revs higher than anything below the GP cars: idles high,
		-- holds low then howls near the top, a bright edge an octave up from mid revs, a little
		-- rasp (smoother than the karts, rougher than the formula cars above the Cigar Classic)
		sound = {
			kind = "Inline4",
			idlePitch = 0.8,
			redlinePitch = 2.5,
			curve = 1.2,
			volume = 0.95,
			throttleGain = 0.5,
			crossFrom = 0.2,
			crossTo = 0.6,
			edge = 0.5,
			edgeOctave = 2,
			edgeFrom = 0.35,
			eqLow = -4,
			eqMid = 3,
			eqHigh = 6,
			distortion = 0.22,
			pitchShift = 1.2,
			chop = 0.08,
			chopRate = 4,
			chopFade = 0.25,
		},
	}
	table.insert(PARAMS, moto)

	table.insert(PARAMS, formula("F1", 680000, 1.7, 1.3, 3.7, 5.5))

	local evo = formula("F1Evo", 710000, 1.76, 1.35, 4.0, 5.8)
	-- the GP-2 (F1Evo): higher and cleaner than the GP-1, more of the scream
	evo.sound = {
		kind = "HybridV6",
		idlePitch = 0.6,
		redlinePitch = 2.35,
		curve = 1.15,
		volume = 1.02,
		edge = 0.45,
		edgeFrom = 0.4,
		eqLow = -1,
		eqMid = -3,
		eqHigh = 7,
		distortion = 0.02,
		pitchShift = 1.06,
	}
	table.insert(PARAMS, evo)

	local champ = formula("F1Champion", 746000, 1.84, 1.4, 4.2, 6.0)
	-- the GP-3 Champion: the top of the ladder screams highest of all, almost no grit
	champ.sound = {
		kind = "HybridV6",
		idlePitch = 0.64,
		redlinePitch = 2.65,
		curve = 1.25,
		volume = 1.06,
		edge = 0.6,
		edgeFrom = 0.3,
		eqLow = -3,
		eqMid = -4,
		eqHigh = 9,
		distortion = 0,
		pitchShift = 1.15,
	}
	table.insert(PARAMS, champ)

	local h76 = formula("Heritage76", 360000, 1.62, 1.05, 2.6, 2.6)
	h76.real = {
		length = 4.4,
		wheelbase = 2.5,
		trackFront = 1.42,
		trackRear = 1.52,
		rFront = 0.3,
		rRear = 0.33,
		width = 0.4,
		cog = 0.33,
		wheelInertia = 1.2,
	}
	h76.massKg = 650
	h76.weightFront = 0.42
	h76.engine = {
		family = "V8",
		powerW = 360000,
		idle = 3000,
		redline = 10400,
		limiter = 10800,
		inertia = 0.14,
		braking = 40,
		launch = 0.6,
	}
	h76.gears = { count = 5, first = 0.44, final = 4.0, shiftTime = 0.18, up = 0.955, down = 0.6, reverse = 0.15 }
	-- tall crossply tyres: lots of cornering grip, less in traction and braking (friction ellipse)
	h76.tyre = {
		mu = 1.62,
		loadSensitivity = 0.06,
		lat = CROSSPLY_LAT,
		long = CROSSPLY_LONG,
		rolling = 0.015,
		relax = 0.4,
		longGrip = 0.84,
		rearBias = REAR_BIAS,
	}
	h76.bias = 0.6
	h76.balance = 0.42
	h76.suspension = { freqFront = 2.4, freqRear = 2.6, damping = 0.42, travel = 0.08, antiRoll = 0.3 }
	-- Heritage 76: an old V8, a gritty howl with a burble (its big cylinders chop the idle)
	h76.sound = {
		kind = "V8",
		idlePitch = 0.5,
		redlinePitch = 1.75,
		curve = 0.9,
		volume = 1.05,
		edge = 0.2,
		edgeFrom = 0.55,
		eqLow = 5,
		eqMid = 2,
		eqHigh = -1,
		distortion = 0.32,
		pitchShift = 0.95,
		chop = 0.22,
		chopRate = 4,
		chopFade = 0.4,
	}
	table.insert(PARAMS, h76)

	-- Apex Hypercar, the Robux car (owner, 2026-12-03: "they are paying for that car, it should be
	-- ridiculously over powered"): the most overpowered car in the game. It turned a 24.7-stud
	-- circle at a crawl (26 degrees of front lock on a GP-length wheelbase) and cornered like a
	-- Formula 2 (1250 kg on mu 1.5 tyres, its CoG capping the assisted grip). Now four-wheel steering
	-- (rearSteer, Ackermann on every wheel: an 8.6-stud circle, under the Rental Kart's 9.5), 1050 kg,
	-- 1100 kW to all four wheels, mu 2.1 slicks with the CoG low enough for the full assisted grip,
	-- clA 6.0 on stiffer springs, 6.5 g brakes and 200 studs/s (tools/test_physics HYPER_WAS)
	local hyper = formula("Hypercar", 1100000, 2.1, 1.1, 6.0, 6.5)
	hyper.real = {
		length = 4.9,
		wheelbase = 3.15,
		trackFront = 1.65,
		trackRear = 1.6,
		rFront = 0.36,
		rRear = 0.36,
		width = 0.33,
		cog = 0.27,
		wheelInertia = 1.3,
	}
	hyper.massKg = 1050
	hyper.weightFront = 0.47
	hyper.engine = {
		family = "HybridV8",
		powerW = 1100000,
		idle = 2000,
		redline = 8500,
		limiter = 8800,
		inertia = 0.2,
		braking = 50,
		launch = 0.55,
	}
	hyper.gears = { count = 7, first = 0.32, final = 3.2, shiftTime = 0.06, up = 0.955, down = 0.6, reverse = 0.12 }
	hyper.drive = "AWD"
	hyper.frontShare = 0.35
	hyper.tyre = { mu = 2.1, loadSensitivity = 0.1, lat = SLICK_LAT, long = SLICK_LONG, rolling = 0.013, relax = 0.3 }
	hyper.bias = 0.55
	hyper.balance = 0.45
	hyper.rearSteer = { share = 0.65, from = 20, to = 55 }
	hyper.suspension = { freqFront = 3.3, freqRear = 3.5, damping = 0.5, travel = 0.07, antiRoll = 0.55 }
	-- Hypercar: deep and big. Played slow and pitch-shifted down, the lows pushed up, and its edge
	-- an octave DOWN (a sub rumble under the engine), loudest of the road-going ladder
	hyper.sound = {
		kind = "HybridV8",
		idlePitch = 0.42,
		redlinePitch = 1.45,
		curve = 0.85,
		volume = 1.15,
		throttleGain = 0.45,
		crossFrom = 0.3,
		crossTo = 0.8,
		edge = 0.3,
		edgeOctave = 0.5,
		edgeFrom = 0,
		eqLow = 8,
		eqMid = 1,
		eqHigh = -4,
		distortion = 0.2,
		pitchShift = 0.85,
		chop = 0.1,
		chopRate = 4,
		chopFade = 0.3,
	}
	table.insert(PARAMS, hyper)

	local aero = formula("AeroFormula", 680000, 1.7, 1.3, 3.7, 5.5)
	aero.massKg = 820
	aero.flight = { thrustG = 1.0, liftG = 1.1, speedFrac = 0.95, turnRate = 1.3 }
	-- Aero-Formula: the GP-1's engine with a fan whine riding on top at every rpm (its edge layer
	-- comes in from idle), brighter and lighter in the lows
	aero.sound = {
		kind = "HybridV6Fan",
		idlePitch = 0.66,
		redlinePitch = 2.0,
		curve = 1,
		volume = 0.95,
		edge = 0.5,
		edgeFrom = 0,
		eqLow = -5,
		eqMid = 0,
		eqHigh = 5,
		distortion = 0.03,
		pitchShift = 1.1,
	}
	table.insert(PARAMS, aero)

	-- Sky Shuttle: a light turbine helicopter (owner, 2026-11-22: "a helicopter that actually
	-- works"). The car fields only feed VehiclePhysics.new's bookkeeping (VehiclePhysics flies it on
	-- spec.heli, never on wheels): the "wheels" are the four skid contacts of the BodyKit template
	-- (x ±2.7, z -3.4 / +3.2, 0.25 radius, studs), the travel is the skids' give, the centre of mass
	-- the hull centre (weightFront from the contacts), and the "engine" rpm is the rotor's spool
	-- (VehicleFX reads it as the voice's rpm).
	local heli = formula("Helicopter", 500000, 0.8, 1.2, 0, 1.0)
	local hk = S -- the template is built in studs: k = 1, so these are the model's own metres
	heli.real = {
		length = 22 * hk,
		wheelbase = 6.6 * hk,
		trackFront = 5.4 * hk,
		trackRear = 5.4 * hk,
		rFront = 0.25 * hk,
		rRear = 0.25 * hk,
		width = 0.3 * hk,
		cog = 4.175 * hk,
		wheelInertia = 0.05,
	}
	heli.massKg = 1400
	heli.weightFront = 0.606
	heli.engine = { family = "V6", powerW = 500000, idle = 2000, redline = 6000, limiter = 6200, inertia = 0.3, braking = 10, launch = 0.6 }
	heli.gears = { count = 1, first = 1.0, final = 1.0, shiftTime = 0.1, up = 0.99, down = 0.5, reverse = 0.3 }
	heli.suspension = { freqFront = 1.5, freqRear = 1.5, damping = 0.8, travel = 0.12, antiRoll = 0 }
	heli.flight = { thrustG = 0.4, liftG = 1.8, speedFrac = 1, turnRate = 1.3 }
	heli.heli = {
		liftG = 1.8,
		liftOff = 0.9,
		maxSpeed = 110 * S, -- the Vehicles vmax: 176 km/h
		climb = 8,
		descend = 6,
		yawRate = 1.3,
		pitchMax = 0.3,
		bankMax = 0.6,
		spoolUp = 4.5,
		spoolDown = 6,
		skidMu = 0.8,
		hullW = 5,
		hullH = 4.85,
		hullL = 9.2,
		hullY = 4.175,
		hullZ = -0.8,
	}
	-- the rotor's beat on a deep turbine: slow and low in the body, the chop held at every rotor
	-- speed (chopHold: blade passes, not cylinders), the whine an octave up from the start
	heli.sound = {
		kind = "TurbineRotor",
		idlePitch = 0.5,
		redlinePitch = 1.15,
		curve = 0.8,
		volume = 1.05,
		throttleGain = 0.3,
		crossFrom = 0.2,
		crossTo = 0.85,
		edge = 0.4,
		edgeOctave = 2,
		edgeFrom = 0.05,
		eqLow = 5,
		eqMid = -3,
		eqHigh = 1,
		distortion = 0.12,
		pitchShift = 0.75,
		chop = 0.8,
		chopRate = 2.4, -- 14 Hz at the rotor's full speed (6000 "rpm"), under 5 Hz spooling up
		chopFade = 1,
		chopHold = 0.65,
	}
	table.insert(PARAMS, heli)
end

local BY_ID: { [string]: Spec } = {}
for _, p in PARAMS do
	BY_ID[p.id] = build(p)
end
for _, v in Vehicles.List do
	assert(BY_ID[v.id], "VehicleSpecs: missing spec for " .. v.id)
end

VehicleSpecs.ById = BY_ID

function VehicleSpecs.find(id: string): Spec?
	return BY_ID[id]
end

function VehicleSpecs.get(id: string): Spec
	local s = BY_ID[id]
	if not s then
		error("VehicleSpecs: unknown vehicle " .. tostring(id))
	end
	return s
end

------------------------------------------------------------------------------------------------
-- Envelope: quasi-static performance on flat dry asphalt with Standard assists (TC + ABS),
-- mirroring the simulation's drivetrain, tyre and aero model. Used by SpeedProfile.

type Env = {
	spec: Spec,
	m: number,
	wf: number,
	h: number,
	L: number,
	rF: number,
	rR: number,
	nF: number,
	nR: number,
	fz0F: number,
	fz0R: number,
	shareF: number, -- roll stiffness share of the front axle
	tF: number,
	tR: number,
	assist: number, -- VehicleSpecs.assistGrip: the Standard lateral grip factor
	overall: { number },
	band: { number }, -- m/s of road speed each gear covers in the auto box (upshift to upshift)
	eff: number,
	launch: number,
	up: number,
	kp: number,
	top: number?,
}

local envCache: { [string]: Env } = {}

local function env(id: string): Env
	local cached = envCache[id]
	if cached then
		return cached
	end
	local spec = VehicleSpecs.get(id)
	local bike = spec.kind == "Bike"
	local nF, nR = if bike then 1 else 2, if bike then 1 else 2
	local m = spec.massKg
	local wf = spec.weightFront
	local overall = {}
	for i, r in spec.gearbox.ratios do
		overall[i] = r * spec.gearbox.final
	end
	local band: { number } = {}
	local upW = spec.gearbox.upRpm * math.pi / 30
	local prev = 0
	for i, g in overall do
		local vUp = upW / g * spec.wheelRadiusRear
		band[i] = math.max(vUp - prev, 0.1)
		prev = vUp
	end
	local susp = spec.suspension
	local kF = (m * wf / nF) * (2 * math.pi * susp.freqFront) ^ 2
	local kR = (m * (1 - wf) / nR) * (2 * math.pi * susp.freqRear) ^ 2
	local rollF = kF * spec.trackFront ^ 2 * (0.5 + susp.antiRoll)
	local rollR = kR * spec.trackRear ^ 2 * (0.5 + susp.antiRoll)
	local e: Env = {
		spec = spec,
		m = m,
		wf = wf,
		h = spec.cogHeight,
		L = spec.wheelbase,
		rF = spec.wheelRadiusFront,
		rR = spec.wheelRadiusRear,
		nF = nF,
		nR = nR,
		fz0F = m * G * wf / nF,
		fz0R = m * G * (1 - wf) / nR,
		shareF = if rollF + rollR > 0 then rollF / (rollF + rollR) else 0.5,
		tF = spec.trackFront,
		tR = spec.trackRear,
		assist = VehicleSpecs.assistGrip(spec),
		overall = overall,
		band = band,
		eff = spec.gearbox.efficiency or VehicleSpecs.DRIVELINE_EFFICIENCY,
		launch = spec.engine.launchRpm or (spec.engine.limiterRpm * 0.62),
		up = spec.gearbox.upRpm,
		kp = VehicleSpecs.peakSlip(spec.tyre.long),
	}
	envCache[id] = e
	return e
end

local function wheelGrip(spec: Spec, fz: number, fz0: number): number
	if fz <= 0 then
		return 0
	end
	local ratio = math.clamp(fz / fz0, 0.1, 6)
	return spec.tyre.mu * ratio ^ -spec.tyre.loadSensitivity * fz
end

-- Engine force at the contact patches (N) at a road speed, in the gear the auto box would hold,
-- the drivetrain inertia that force has to spin up (as an equivalent mass, kg) and that gear.
local function engineForce(e: Env, vms: number, slip: number): (number, number, number)
	local spec = e.spec
	local eng = spec.engine
	local r = e.rR / (1 + slip) -- the driven wheels turn (1 + slip) times faster than they roll
	local n = #e.overall
	local gear = n
	for i = 1, n do
		local rpm = vms / r * e.overall[i] * 30 / math.pi
		if rpm < e.up then
			gear = i
			break
		end
	end
	local g = e.overall[gear]
	local rpm = vms / r * g * 30 / math.pi
	local engineMass = eng.inertia * (g / r) ^ 2
	if eng.rider then
		return VehicleSpecs.torqueAt(spec, rpm, vms) * g * e.eff / r, engineMass, gear
	end
	if rpm < e.launch then
		rpm = e.launch -- auto clutch slipping at the launch rpm: the engine is decoupled
		engineMass = 0
	end
	return VehicleSpecs.torqueAt(spec, rpm) * g * e.eff / r, engineMass, gear
end

-- `rc` is the rolling coefficient of the surface (VehicleSpecs.rollingCoefficient; asphalt if nil).
local function accelMs(e: Env, vms: number, rc: number?): number
	local spec = e.spec
	local m = e.m
	local q = 0.5 * RHO * vms * vms
	local drag = q * spec.aero.cdA
	local df = q * spec.aero.clA
	local bal = spec.aero.balance
	local roll = (rc or spec.tyre.rolling) * (m * G + df)
	-- rotating inertia: every wheel, plus the engine through the gearbox when it drives
	local nWheels = e.nF + e.nR
	local wheelMass = spec.wheelInertia / (e.rR * e.rR)
	local nFree = if spec.drive == "AWD" then 0 else e.nF
	local mTraction = m + nFree * wheelMass
	local a = 0
	local slip = 0
	local gear = 1
	local slope = spec.tyre.long.B * spec.tyre.long.C -- dF/dslip per unit of peak force
	local lg = spec.tyre.longGrip or 1
	-- fixed point in (accel, slip), relaxed: weight transfer feeds back strongly on bikes
	for i = 1, 12 do
		local fe, engineMass, g = engineForce(e, vms, slip)
		gear = g
		local mEngine = m + nWheels * wheelMass + engineMass
		local transfer = m * a * e.h / e.L
		if e.nF == 1 and a > 0 then
			transfer *= VehicleSpecs.RIDER_DRIVE_PITCH
		end
		local fzF = math.max(0, m * G * e.wf + df * bal - transfer)
		local fzR = math.max(0, m * G * (1 - e.wf) + df * (1 - bal) + transfer)
		local limF = e.nF * wheelGrip(spec, fzF / e.nF, e.fz0F) * lg
		local limR = e.nR * wheelGrip(spec, fzR / e.nR, e.fz0R) * lg
		local lim, capacity
		if spec.drive == "AWD" then
			local fs = spec.frontShare
			lim = math.min(limF / fs, limR / (1 - fs))
			capacity = limF + limR
		else
			lim = limR
			capacity = limR
		end
		if e.nF == 1 then
			-- single track: the rider keeps the front wheel down
			lim = math.min(lim, VehicleSpecs.WHEELIE_USE * m * G * e.wf * e.L / e.h / VehicleSpecs.TRACTION_USE)
		end
		local drive = math.min(fe, VehicleSpecs.TRACTION_USE * lim)
		local aNew = math.min((fe - drag - roll) / mEngine, (VehicleSpecs.TRACTION_USE * lim - drag - roll) / mTraction)
		a = if i == 1 then aNew else a + (aNew - a) * 0.5
		slip = if capacity > 0 then math.min(e.kp, drive / (capacity * slope)) else 0
	end
	-- the shift at the end of this gear: shiftTime with no drive while drag and rolling
	-- resistance slow the car, spread over the gear's speed band
	if a > 0 and gear < #e.overall then
		local resist = (drag + roll) / m
		a /= 1 + spec.gearbox.shiftTime * (a + resist) / e.band[gear]
	end
	return a
end

local function decelMs(e: Env, vms: number, rc: number?): number
	local spec = e.spec
	local m = e.m
	local q = 0.5 * RHO * vms * vms
	local drag = q * spec.aero.cdA
	local df = q * spec.aero.clA
	local bal = spec.aero.balance
	local roll = (rc or spec.tyre.rolling) * (m * G + df)
	local tb = spec.brakes.torque
	local capF = tb * spec.brakes.bias / e.rF
	local capR = tb * (1 - spec.brakes.bias) / e.rR
	local use = VehicleSpecs.BRAKE_USE * (spec.tyre.longGrip or 1)
	local motorbike = e.nF == 1 and not spec.engine.rider
	if motorbike then
		-- the motorbike's rider brakes each tyre on BIKE_BRAKE_RHO of its grip (VehiclePhysics)
		use = VehicleSpecs.BIKE_BRAKE_RHO * (spec.tyre.longGrip or 1)
	end
	local a = 0
	for i = 1, 12 do
		local transfer = m * a * e.h / e.L
		local fzF = math.max(0, m * G * e.wf + df * bal + transfer)
		local fzR = math.max(0, m * G * (1 - e.wf) + df * (1 - bal) - transfer)
		local limF = e.nF * wheelGrip(spec, fzF / e.nF, e.fz0F) * use
		local limR = e.nR * wheelGrip(spec, fzR / e.nR, e.fz0R) * use
		local f = math.min(capF, limF) + math.min(capR, limR)
		if motorbike then
			-- a motorbike's brakes can lift the rear (a stoppie): the rider holds the braking force
			-- to what leaves the rear its load, as VehiclePhysics does (bikeBrakeK, the braking
			-- pitch RIDER_BRAKE_PITCH), downforce included. The bicycles' brakes never get there.
			f = math.min(f, (m * G + df) * (1 - e.wf) * e.L / (e.h * VehicleSpecs.RIDER_BRAKE_PITCH))
		end
		local aNew = (f + drag + roll) / m
		a = if i == 1 then aNew else a + (aNew - a) * 0.5
	end
	return a
end

local function axleGrip(spec: Spec, n: number, fzAxle: number, fz0: number, transfer: number): number
	if n == 1 then
		return wheelGrip(spec, fzAxle, fz0)
	end
	local half = fzAxle * 0.5
	local outer = half + transfer
	local inner = math.max(0, half - transfer)
	if inner <= 0 then
		outer = fzAxle
	end
	return wheelGrip(spec, outer, fz0) + wheelGrip(spec, inner, fz0)
end

local function lateralMs(e: Env, vms: number): number
	local spec = e.spec
	local m = e.m
	local q = 0.5 * RHO * vms * vms
	local df = q * spec.aero.clA
	local bal = spec.aero.balance
	local fzF = m * G * e.wf + df * bal
	local fzR = m * G * (1 - e.wf) + df * (1 - bal)
	local a = 0
	for i = 1, 8 do
		local moment = m * a * e.h
		local trF = if e.nF > 1 then moment * e.shareF / e.tF else 0
		local trR = if e.nR > 1 then moment * (1 - e.shareF) / e.tR else 0
		local gF = axleGrip(spec, e.nF, fzF, e.fz0F, trF)
		local gR = axleGrip(spec, e.nR, fzR, e.fz0R, trR)
		local aNew = math.min(gF / (m * e.wf), gR / (m * (1 - e.wf))) * VehicleSpecs.LATERAL_USE * e.assist
		a = if i == 1 then aNew else (a + aNew) * 0.5
	end
	return a
end

-- (accel, decel, lateral) in studs/s² at `speed` studs/s on flat dry asphalt, Standard assists.
-- accel is full-throttle acceleration (negative above top speed), decel the maximum braking
-- deceleration (positive), lateral the steady-state cornering limit. `drag` is the surface's
-- rolling drag multiplier (VehicleSpecs.SURFACE_DRAG; 1 = asphalt): loose ground adds rolling
-- resistance, which costs acceleration and adds a little braking.
function VehicleSpecs.assistGrip(spec: Spec): number
	if spec.kind == "Bike" then
		return 1
	end
	local roll = VehicleSpecs.ASSIST_ROLL * spec.trackFront / (2 * spec.cogHeight) / spec.tyre.mu
	return math.clamp(roll, 1, VehicleSpecs.ASSIST_LAT_GRIP)
end

function VehicleSpecs.envelope(id: string, speed: number, drag: number?): (number, number, number)
	local e = env(id)
	local vms = math.max(0, speed) * S
	local rc = if drag and drag ~= 1 then VehicleSpecs.rollingCoefficient(e.spec, drag) else nil
	return accelMs(e, vms, rc) / S, decelMs(e, vms, rc) / S, lateralMs(e, vms) / S
end

-- Steady bends. A bend of curvature k (1/studs) held at a speed costs more than the friction
-- circle: the tyres run at a slip angle, so the cornering force drags the vehicle back
-- (aLat × tan(slip angle) for a small angle), and a few vehicles meet a limit before the tyres do.
-- `bend` gathers what VehicleSpecs.bendReach and VehicleSpecs.bendDrag need per vehicle.
export type Bend = {
	id: string,
	bike: boolean,
	wheelbase: number, -- studs
	muG: number, -- studs/s², tyre mu × g: the bike lock's grip reference
	-- 1/studs: the downforce's share of that reference per (studs/s)² (tyre mu × the winglets'
	-- downforce per unit mass); 0 for everything without downforce (the bicycles)
	dfMu: number,
	lockSlip: number, -- rad: the bike lock's margin past the kinematic angle
	lat: Pacejka, -- cornering curve
	latPeak: number, -- rad
}

local bendCache: { [string]: Bend } = {}

function VehicleSpecs.bend(id: string): Bend
	local hit = bendCache[id]
	if hit then
		return hit
	end
	local spec = VehicleSpecs.get(id)
	local ap = VehicleSpecs.peakSlip(spec.tyre.lat)
	local b: Bend = {
		id = id,
		bike = spec.kind == "Bike",
		wheelbase = spec.wheelbase / S,
		muG = spec.tyre.mu * G / S,
		dfMu = spec.tyre.mu * 0.5 * RHO * spec.aero.clA / spec.massKg * S,
		lockSlip = VehicleSpecs.BIKE_LOCK_SLIP * ap,
		lat = spec.tyre.lat,
		latPeak = ap,
	}
	bendCache[id] = b
	return b
end

-- Whether a bike's rider lock (VehiclePhysics: the grip-limited lock every assist level keeps)
-- reaches a bend of curvature k (1/studs) at `speed` studs/s: the bend's kinematic angle
-- atan(wheelbase × k) against the lock at that speed. Always true for cars and karts, whose
-- tyres can turn them tighter than the kinematic angle. A motorbike's winglets add their downforce
-- to the grip the lock may use, as in VehiclePhysics.
function VehicleSpecs.bendReach(b: Bend, speed: number, k: number): boolean
	if not b.bike or speed <= 1 then
		return true
	end
	local base = b.wheelbase * (b.muG + b.dfMu * speed * speed) / (speed * speed)
	local capFast = math.atan(base * VehicleSpecs.BIKE_LOCK_USE_FAST)
	local capSlow = math.atan(base * VehicleSpecs.BIKE_LOCK_USE_SLOW)
	local from, to = VehicleSpecs.BIKE_LOCK_BLEND_FROM, VehicleSpecs.BIKE_LOCK_BLEND_TO
	local wSlow = math.clamp((capFast - from) / (to - from), 0, 1)
	return math.atan(b.wheelbase * k) <= capFast + (capSlow - capFast) * wSlow + b.lockSlip
end

-- Tyre drag (studs/s²) of holding `aLat` studs/s² of cornering when the tyres' steady limit is
-- `limit` studs/s² (the envelope lateral): each tyre runs at the slip angle where its normalised
-- cornering force equals aLat / limit, scaled to the tyres' peak by LATERAL_USE (bikes take
-- BEND_DRAG_BIKE of that drag, everything else BEND_DRAG).
function VehicleSpecs.bendDrag(b: Bend, aLat: number, limit: number): number
	if aLat <= 0 or limit <= 0 then
		return 0
	end
	local u = math.min(1, aLat / limit * VehicleSpecs.LATERAL_USE)
	-- the magic formula rises monotonically to its peak: bisect for the slip angle
	local lo, hi = 0, b.latPeak
	for _ = 1, 18 do
		local mid = (lo + hi) * 0.5
		if VehicleSpecs.magic(b.lat, mid) < u then
			lo = mid
		else
			hi = mid
		end
	end
	return aLat * math.tan((lo + hi) * 0.5) * (if b.bike then VehicleSpecs.BEND_DRAG_BIKE else VehicleSpecs.BEND_DRAG)
end

-- The rear road-wheel angle (rad, + = right, like the front's) of a four-wheel-steered car for a
-- front angle `front` (rad) at `speed` studs/s: against the front at low speed (the turning circle of
-- a car with a much shorter wheelbase), easing linearly to straight from Spec.steering.rear.from to
-- .to, so a fast bend is the front wheels' alone. 0 for every car without rear steering.
-- VehiclePhysics steers the rear tyres with it and VehicleFX turns the rear wheels on other
-- players' cars.
function VehicleSpecs.rearSteer(spec: Spec, front: number, speed: number): number
	local r = spec.steering.rear
	if r == nil then
		return 0
	end
	local fade = math.clamp((r.to - math.abs(speed)) / (r.to - r.from), 0, 1)
	return -front * r.share * fade
end

-- One wheel's angle (rad, + = right) on a four-wheel-steered car: its axle's centre angle `axle`
-- turned so the wheel points round the same turning centre as the rest of the car (Ackermann).
-- `x` is the wheel's lateral offset (studs, + = right) and `k` the turning centre's curvature
-- (1/studs: (tan front - tan rear) / wheelbase, + = a right turn), so the inside wheels turn more.
function VehicleSpecs.wheelSteer(axle: number, x: number, k: number): number
	return math.atan(math.tan(axle) / math.max(1 - x * k, 0.2))
end

-- Flat-ground top speed (studs/s) from the power, drag and gearing model.
function VehicleSpecs.topSpeed(id: string): number
	local e = env(id)
	local cached = e.top
	if cached then
		return cached
	end
	local lo, hi = 0.5, 0.5
	while hi < 400 and accelMs(e, hi * S) > 0 do
		lo = hi
		hi += 2
	end
	for _ = 1, 40 do
		local mid = (lo + hi) * 0.5
		if accelMs(e, mid * S) > 0 then
			lo = mid
		else
			hi = mid
		end
	end
	e.top = lo
	return lo
end

return VehicleSpecs
