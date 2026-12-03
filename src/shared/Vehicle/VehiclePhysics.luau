--!strict
--!native
--[[
VehiclePhysics: the realistic vehicle model (spec §6). Pure simulation: it reads a Body snapshot,
casts for each wheel through the supplied Cast function and returns the world-space force (at the
centre of mass) and torque (about it) to apply this frame, in Roblox units, INCLUDING the
counter-gravity term (the car feels 9.81 m/s² while workspace.Gravity stays 196.2).

	local sim = VehiclePhysics.new(VehicleSpecs.get(id), mounts, { assists = "Standard", gearbox = "Auto" })
	-- every RunService.PreSimulation:
	local force, torque = sim:step(dt, input, body, cast)
	Chassis.Force.Force, Chassis.Torque.Torque = force, torque
	-- sim.telemetry is filled in place every step (same tables every frame)

Units: forces are computed in SI with the spec mass, then converted:
	F_rbx = F_SI / (spec.massKg * S) * body.mass, torque = r_studs × F_rbx (S = 0.448 m/stud).

REST POSE AND WHEEL GEOMETRY (contract with VehicleService and DriveController)
	Mount.offset is the chassis-local wheel CENTRE in the rest pose: the car standing on flat
	ground under 9.81 m/s² with every tyre touching the ground. VehicleService places Mount_<W>
	attachments there (tyre bottom at ground level, chassis centred on the CoM, cogHeight up).
	Let up = chassis UpVector, r = Mount.radius (studs), T = suspension.travel / S (studs).
	* Cast (per wheel, per frame):
		centre  = chassis.CFrame:PointToWorldSpace(Mount.offset)
		origin  = centre + up * (T + 0.5 * r)
		direction = -up * (2 * T + 0.5 * r)        -- cast length
		radius  = r
	  Hit.distance must be how far the sphere centre travelled along direction before touching.
	  For a Raycast fallback (sphere started inside geometry) pass (ray distance - r); it may be
	  negative. Hit.normal is the surface normal, Hit.position the contact point.
	* Wheel travel: offset = (T + 0.5 * r) - Hit.distance  (studs, + = wheel pushed UP towards
	  the chassis). offset = 0 is the rest pose, -T is full droop (no contact beyond that), +T is
	  full bump (bump stop from 0.75 T). Springs carry a preload equal to the static corner load,
	  so at rest the offset is 0 and the wheel sits exactly at Mount.offset.
	* telemetry.wheels[W].offset is that value (eased to -T while airborne). The visual wheel is
	  at Mount.offset + (0, offset, 0) in chassis space:
		Joint.Transform = CFrame.new(0, w.offset, 0) * CFrame.Angles(0, w.steer, 0) * CFrame.Angles(w.angle, 0, 0)
	  with the joint frame X = axle (car right), Y = up, Z = backwards (spec §5).
	  w.steer is the road-wheel angle as a rotation about the joint's +Y (Roblox sense: + = toward
	  the car's LEFT), so a right turn gives a negative w.steer. On a four-wheel-steered car (the
	  Apex Hypercar, spec.steering.rear) every wheel has its own angle, the rear ones included.
	  w.angle is the accumulated rolling angle about the joint's +X, wrapped to [0, 2π); it
	  DECREASES when rolling forward. w.spin is the visual angular speed (rad/s, + = forward) at
	  Mount.radius, so the tread never appears to slip unless the tyre really does.
	* Physics uses spec.wheelRadiusFront/Rear as the rolling radius (gearing, slip). Mount.radius
	  is only used for the cast and the visual spin.
	* Bikes: two mounts (F, R) on the centreline. A roll stabiliser holds the chassis upright and
	  the rider keeps the bike planted at every assist level: a grip-limited lock (BIKE_LOCK_*),
	  a yaw-rate balance toward the kinematic rate (BIKE_YAW_*), TC/ABS on the combined slip with a
	  friction-ellipse drive cap, and brakes the rider holds under what the tyres can take
	  (BIKE_BRAKE_RHO: per-tyre friction ellipse, and never so much braking that the pitch leaves
	  the rear too little load for the bend). Braking, pedalling or coasting, the tyres stay
	  planted. The telemetry.lean is the VISUAL lean, + = leaning to the right (into a right turn):
		BodyJoint.Transform = CFrame.Angles(0, 0, -lean)
	Steering: VehiclePhysics applies the speed-sensitive lock itself in Full and Standard
	(lock = lockDeg * (1 - speedReduction * |v| / vmax); Pro steers the full lock at any speed,
	except a bike, whose rider keeps that lock and the grip-limited one at every level), so
	DriveInput should only smooth the keyboard steer, not scale it by speed again.
	Four-wheel steering (spec.steering.rear, the Apex Hypercar): the rear wheels turn against the
	front ones at low speed (VehicleSpecs.rearSteer: a share of the front angle, fading out with
	speed) and every wheel points round the one turning centre (Ackermann, VehicleSpecs.wheelSteer),
	so a long car turns a kart's circle without its tyres scrubbing; the yaw-rate assists take the
	front angle less the rear one as the kinematic steering.

MODEL (per step; wheel spin, tyre and drivetrain states are substepped at ~480 Hz, 4..16 per frame)
	* Suspension: spring + damper per corner (corner frequency and damping ratio from the spec),
	  preloaded to the static corner load, progressive bump stop from 0.75 T, anti-roll bar between
	  the wheels of an axle, damping evaluated predictively and capped for frame-rate stability.
	  Weight transfer is not scripted: it comes out of the springs and the body's pitch and roll.
	* Tyres: Pacejka magic formula, lateral (slip angle) and longitudinal (slip ratio), combined by
	  normalising both slips to their peaks (friction circle in slip space). Peak force =
	  mu * grip * Fz * (Fz / Fz0)^-loadSensitivity, lateral; the longitudinal peak is that times
	  tyre.longGrip (friction ellipse). grip = Hit.grip, else SURFACE_GRIP[material]; rolling drag
	  from Hit.drag / SURFACE_DRAG. Slip denominators use max(|v|, 1.5 m/s) and the slip angle
	  follows a relaxation length, so nothing jitters at a standstill. The wheel spin is integrated
	  implicitly against the tyre's slip stiffness and a planar prediction of the body motion.
	* Drivetrain: torque curve from the spec, engine inertia, engine braking off-throttle, a rev
	  limiter, an auto clutch that slips at engine.launchRpm from rest, auto or manual gearbox with
	  shiftTime of torque cut (the auto box shifts at upRpm/downRpm, never in a slide, and does not
	  undo a shift it has just made), reverse after 0.3 s of brake at a standstill (then the brake
	  pedal drives and the throttle brakes; throttle at a standstill selects 1st), open diff (equal
	  torque split) or locked axle (karts), AWD with spec.frontShare.
	* Brakes: spec.brakes.torque split by bias; handbrake on the rear axle; Hold = full brakes,
	  drive cut, the engine revs freely with the throttle.
	* Aero: drag (cdA) at the CoM and downforce (clA) split front/rear at the axles by balance.
	* Assists: Pro none; Standard TC (feed-forward drive cap at the driven tyres' grip, trimmed by a
	  slip-ratio feedback loop) + ABS (per-wheel brake release above peak slip); Full adds the
	  stability assist (yaw-rate damping toward the kinematic yaw rate), a grip-limited steering
	  lock with mild auto counter-steer, and forces the auto gearbox.
	* Bikes: the rider is the engine (constant power plus a sprint that fades with speed, capped by
	  crank torque, cadence 0..limiterRpm, freewheel, telemetry.unit = "CADENCE"); the rider also
	  keeps the drive acceleration under VehicleSpecs.WHEELIE_USE of the wheelie limit.
	* Flight (setFlight(true), spec.flight only; wheels stay as they are and just hang at droop):
	  no suspension or tyres; thrust along the nose, drag capping the speed at flight.maxSpeed, a
	  horizontal side force that carries the velocity round with the heading, lift that tracks a
	  climb rate (input.lift, plus the nose angle × ground speed) and holds the altitude when lift
	  and pitch are centred, the ceiling from opts.flightCeiling (default 420); attitude from a PD
	  on yaw (steer × turnRate), pitch (input.pitch) and bank (from steer).
	* Helicopter (spec.heli, the Sky Shuttle; always this model, setFlight = the engine on): the
	  rotor spools up over heli.spoolUp with the engine on (down over spoolDown on the ground) and
	  can't lift the weight below heli.liftOff of its speed. Its thrust acts along the body's up,
	  set by a climb-rate loop: input.lift climbs or descends, centred it holds the height it
	  levels off at, on the skids with no lift asked for it idles; the descent eases to
	  HELI_TOUCH_RATE near the ground (a probe straight down from the CoM) so it settles on its
	  skids. The cyclic is a speed loop: throttle - brake - pitch asks for a share of maxSpeed
	  (let go, it slows to a hover) and noses down up to pitchMax, quadratic drag caps the level
	  speed there; steer turns the heading (its rate eased with speed to what bankMax can carry)
	  and the bank follows the turn and kills sideslip. Attitude is a PD on that frame (soft on the
	  skids). Engine off in the air: it brakes to a hover and lands itself, then spools down.
	  Four skid contacts (the mounts: spring preloaded to the static load, damped, friction up to
	  heli.skidMu × load) carry it on the ground. telemetry.rotor is the spool (0..1) and rpm runs
	  idle..redline with it; telemetry.altitude is the skids' height over the ground (m),
	  read with a longer probe once the flight model's HELI_PROBE no longer reaches it.
]]
local VehicleSpecs = require("./VehicleSpecs")

local VehiclePhysics = {}

export type Assist = "Full" | "Standard" | "Pro"
export type GearboxMode = "Auto" | "Manual"
export type Options = { assists: Assist, gearbox: GearboxMode, flightCeiling: number? }

export type Input = {
	throttle: number,
	brake: number, -- 0..1 (analog)
	steer: number, -- -1..1, + = right
	handbrake: boolean,
	hold: boolean?, -- race grid: brakes on, drive cut, engine may rev
	shiftUp: boolean,
	shiftDown: boolean, -- edge events this frame (manual gearbox)
	pitch: number?,
	lift: number?, -- flight only: -1..1 (pitch + = nose up, lift + = climb)
}
export type Mount = {
	name: string,
	offset: Vector3, -- chassis-local wheel centre at rest (studs)
	radius: number,
	width: number,
	steer: boolean,
	drive: boolean,
	front: boolean,
}
export type Body = {
	cframe: CFrame,
	com: Vector3,
	velocity: Vector3,
	angularVelocity: Vector3,
	mass: number,
	worldGravity: number,
}
export type Hit = {
	position: Vector3,
	normal: Vector3,
	distance: number,
	material: string?,
	grip: number?,
	drag: number?,
}
export type Cast = (origin: Vector3, direction: Vector3, radius: number) -> Hit?
export type WheelTelemetry = {
	contact: boolean,
	position: Vector3?, -- contact point (world)
	offset: number, -- studs, + up from rest
	compression: number, -- offset / travel, -1 (droop) .. 1 (bump)
	load: number, -- N
	slipRatio: number,
	slipAngle: number, -- rad
	spin: number, -- rad/s visual, + = rolling forward
	angle: number, -- rad, see header
	steer: number, -- rad, see header
	skid: number, -- 0..1 for squeal / marks / smoke
	surface: string?,
}
export type Telemetry = {
	rpm: number,
	idleRpm: number,
	redlineRpm: number,
	maxRpm: number,
	gear: number, -- -1 R, 0 N, 1..n
	gearCount: number,
	speed: number, -- studs/s forward
	kmh: number,
	throttle: number,
	brake: number,
	steer: number,
	limiter: boolean,
	shiftLight: number, -- 0..1 fill of the rev-light strip
	tc: boolean,
	abs: boolean,
	grounded: number,
	flying: boolean,
	unit: "RPM" | "CADENCE",
	lean: number, -- radians (bikes: visual lean; cars 0)
	pedal: number, -- 0..1 drive effort: riders while pushing on the pedals (0 coasting), else throttle
	gForce: Vector3, -- chassis-local (lateral + right, vertical + up, longitudinal + forward), g
	rotor: number, -- helicopters: rotor speed share 0..1 (0 on everything else)
	altitude: number, -- helicopters: skids over the ground below, m (0 on everything else)
	wheels: { [string]: WheelTelemetry },
}

local S = VehicleSpecs.METERS_PER_STUD
local G = VehicleSpecs.G
local RHO = VehicleSpecs.AIR_DENSITY
local G_STUDS = G / S
local DISPLAY_SCALE = 1.6
local RAD_TO_RPM = 30 / math.pi
local RPM_TO_RAD = math.pi / 30
local TAU = 2 * math.pi

-- The sim's frame time is capped at MAX_DT, raised toward MAX_HELD_DT only while a low frame rate
-- lasts (dtSus, tracked over DT_SUS_TAU). Roblox holds a frame's force for up to 1/15 s of physics:
-- at a steady 15 fps a 1/20 s sim under-predicted the springs and the tyres for the time the force
-- really acted, and the Motorbike porpoised 2.9 studs and lost a fifth of its top speed. A short
-- hitch (a few 1/15 s frames) keeps the 1/20 s cap, which damps it best.
local MAX_DT = 1 / 20
local MAX_HELD_DT = 1 / 15
local DT_SUS_TAU = 1.0 -- s
local SUB_H = 1 / 480 -- target substep for wheel/tyre states
local MIN_SUB, MAX_SUB = 4, 16
local V_LO = 1.5 -- m/s floor for slip denominators (low-speed blend)
local V_RELAX = 2 -- m/s floor for the relaxation speed
local CAST_MARGIN = 0.5 -- cast starts this many wheel radii above full bump
-- (omega dt)^2 limit for the stiffest suspension mode. 1.6 still let the karts' short, stiff
-- suspension go unstable under drive torque at 20-24 fps: all four wheels left the road on a cycle.
local STAB_K = 1.0
local STAB_C = 1.3 -- damping limit, in units of modal mass / dt
-- The stiffness cap scales only the spring's swing about XREF: a compression tracked over this
-- time constant. Scaling the whole spring dropped the static support on a long frame (a 1/15 s
-- hitch at speed, where downforce holds the springs well compressed), so the car sank and bounced.
-- The static part uses the cap of a slowly tracked frame time, so a short hitch (a few frames
-- of up to 1/15 s) keeps the full support while a lasting low frame rate is capped as before.
local XREF_TAU = 0.25 -- s
local DT_SLOW_TAU = 1.0 -- s
local BUMP_START = 0.75 -- fraction of travel where the bump stop begins
-- The bump stop gives back only this share of its force while the wheel extends again (faded in
-- over BUMP_FADE m/s of extension speed, so a car that downforce holds in the stop never chatters):
-- a stop that returned all of it threw a car dropped 5 studs or more straight back up.
local BUMP_RETURN = 0.1
local BUMP_FADE = 0.5 -- m/s
-- A wheel that goes past its whole travel between two frames, or will within this one even at the
-- force cap (a drop onto the road at a low frame rate), is on its hard stop, which Roblox's
-- collision of the chassis takes mid-frame: from then on until it is back inside its travel, it
-- lifts its corner out at no more than LAND_RETURN (m/s) a frame. The spring and bump stop held for a whole 1/24 s frame after the chassis had stopped the
-- fall threw a car dropped 10 to 20 studs back up 1.2 to 5.3 studs at 15 to 24 fps.
local LAND_RETURN = 1.0
local DEFAULT_CEILING = 420
-- The flight zone's sides (edge, |x| and |z| <= edge; DriveController sets it in free roam): a
-- flyer eases to a stop EDGE_STOP inside it. From EDGE_EASE out the outward speed is held under
-- EDGE_GAIN per stud of room left (studs/s): faster than that, the edge alone sets the force on
-- that axis and pulls the speed down at EDGE_PULL per second (at most EDGE_MAX_G); slower, the
-- flyer's own outward push fades over the last EDGE_FADE studs. Inward and along the edge it flies
-- as ever. The server's clamp past the edge stays the backstop.
local EDGE_STOP = 20
local EDGE_EASE = 260
local EDGE_GAIN = 0.6
local EDGE_PULL = 6
local EDGE_MAX_G = 4
local EDGE_FADE = 40
local FLIGHT_SIDE_GAIN = 2.5 -- 1/s: horizontal sideslip damping while flying
local FLIGHT_SIDE_G = 3.5 -- cap on that side force, in g
-- helicopters (heliStep)
local HELI_SKID_DAMPING = 0.9 -- skid spring damping ratio
local HELI_SKID_GRIP = 8 -- 1/s: skid friction toward rest, per unit of the contact's static mass
local HELI_PROBE = 80 -- studs: the ground probe straight down from the CoM
local HELI_FAR_PROBE = 1500 -- studs: the height readout's probe once that misses (past any ceiling)
-- studs per shapecast: Roblox refuses a Spherecast longer than 1,024 studs (it errors, the step
-- fails and the driver's client drops every force for that frame), so a longer probe is cast in
-- pieces. A single 1,500-stud cast did exactly that above HELI_PROBE: the Sky Shuttle lost its
-- thrust every frame there, fell, caught itself and climbed again (owner, 2026-11-24:
-- "rubber banding and glitching really bad").
local CAST_MAX = 1000
local HELI_AIR = 0.35 -- m: skids this high with none touching = in the air
local HELI_SUB_LIFT = 0.9 -- weights of thrust a rotor below liftOff can make
local HELI_IDLE_LIFT = 0.3 -- weights of thrust idling on the skids at full rotor speed
local HELI_HOLD_GAIN = 1.2 -- 1/s: height error -> climb rate
local HELI_VY_GAIN = 3 -- 1/s: climb-rate error -> vertical acceleration
local HELI_TOUCH_RATE = 0.8 -- m/s: the fastest descent at the skids' height ...
local HELI_TOUCH_SLOPE = 0.6 -- ... plus this per metre over the ground
local HELI_HORIZ_GAIN = 1.8 -- the rotor's forward pull per unit tilt over a real one's (arcade agility)
local HELI_SIDE_PULL = 2.5 -- and its pull across the heading (turns at speed)
local HELI_SPEED_GAIN = 0.8 -- 1/s: forward speed error -> commanded acceleration
local HELI_BACK_SPEED = 0.25 -- share of maxSpeed it backs up at
local HELI_SIDE_GAIN = 1.2 -- 1/s: sideslip -> commanded lateral acceleration
local HELI_SIDE_DAMP = 0.4 -- 1/s: direct sideslip damping in the air
local HELI_VERT_DRAG = 0.1 -- 1/s: vertical damping in the air
local HELI_YAW_LEAD = 0.5 -- rad: the held heading never leads the nose by more
local HELI_KP, HELI_KD = 18, 7 -- attitude PD (1/s², 1/s)
local HELI_GROUND_ATTITUDE = 0.15 -- share of the attitude stiffness on the skids (times the rotor)
local KART_JACK_ANGLE = math.rad(6) -- steering angle where the inside rear is fully jacked
local KART_JACK = 0.85 -- share of the inside rear load moved at full jacking
local ROLL_KP, ROLL_KD = 81, 16 -- bike roll stabiliser: 1/s², 1/s (about 9 rad/s, ζ ≈ 0.9)
-- The tyre curves are tabulated against the normalised combined slip rho (1 = peak) so the
-- substep loop does table lookups instead of atan/sin/cos; beyond LUT_N * LUT_STEP the curves are
-- flat (they have reached their sliding value).
local LUT_STEP = 1 / 64
local LUT_INV = 64
local LUT_N = 1024

local SURFACE_GRIP = VehicleSpecs.SURFACE_GRIP
local SURFACE_DRAG = VehicleSpecs.SURFACE_DRAG
local DEFAULT_GRIP = VehicleSpecs.DEFAULT_GRIP
local OFFROAD = VehicleSpecs.OFFROAD_RESISTANCE
local RIDER_DRIVE_PITCH = VehicleSpecs.RIDER_DRIVE_PITCH
local RIDER_BRAKE_PITCH = VehicleSpecs.RIDER_BRAKE_PITCH
-- Bikes: the rider's grip-limited steering lock, at every assist level (VehicleSpecs holds the
-- numbers, so the envelope's bends match). The lock lets the bike corner on BIKE_LOCK_USE_FAST of
-- the tyre friction (kinematically) where that needs only a small angle (fast bends) and
-- BIKE_LOCK_USE_SLOW where it needs a large one (slow hairpins, where the steered front tyre also
-- drags the bike back), blended between the two angles below.
local BIKE_LOCK_USE_FAST, BIKE_LOCK_USE_SLOW = VehicleSpecs.BIKE_LOCK_USE_FAST, VehicleSpecs.BIKE_LOCK_USE_SLOW
local BIKE_LOCK_BLEND_FROM, BIKE_LOCK_BLEND_TO = VehicleSpecs.BIKE_LOCK_BLEND_FROM, VehicleSpecs.BIKE_LOCK_BLEND_TO
local BIKE_LOCK_SLIP = VehicleSpecs.BIKE_LOCK_SLIP -- lock beyond the kinematic angle, as a share of the peak slip angle
local BIKE_LOCK_BRAKE = 0.7 -- full brake takes this share off the grip the lock may use
local BIKE_REAR_SLIP = 0.5 -- rear slip angle (share of the peak) where the rider eases the lock
local BIKE_REAR_SLIP_GAIN = 2 -- lock eased per radian of rear slip beyond that
local BIKE_LOCK_FLOOR_USE = 0.5 -- the eased lock's floor at speed: the angle that corners on this share of the grip
-- front slip angle (share of the peak) where the rider stops turning the bars in: a quick
-- turn-in at low speed outruns the bike's yaw and would scrub the front tyre
local BIKE_FRONT_SLIP = 0.8
local BIKE_FRONT_SLIP_GAIN = 2 -- bars eased back per radian of front slip beyond that
local CAR_FULL_SLACK = 0.85 -- Full's grip-limited lock: front slip allowed, in peak slips
local CAR_STD_YAW_GAIN = 4 -- Standard's stability control: yaw accel (rad/s²) per rad/s of oversteer
local CAR_STD_YAW_ACCEL = 5 -- and its cap (rad/s²)
-- Bikes: the rider's balance holds the yaw rate to the steering's kinematic rate: gain (1/s),
-- largest correction (rad/s²), and the yaw-rate ceiling as a share of the tyre friction.
local BIKE_YAW_GAIN, BIKE_YAW_ACCEL, BIKE_YAW_GRIP = 12, 40, 1.05
-- Bikes: traction control and ABS act on the combined (cornering + drive/brake) slip from this
-- share of the peak.
local BIKE_TC_RHO, BIKE_ABS_RHO = 0.9, 0.9
local CAR_TC_RHO = 0.85
-- Bikes: the rider's brakes, at every assist level (feed-forward, so the rear never locks at the
-- start of a stop). Each tyre brakes on at most this share of what its cornering force leaves
-- (friction ellipse), and the total braking never moves so much load off the rear (the braking
-- pitch) that the rear tyre would need more than this share of its friction to hold the bend.
local BIKE_BRAKE_RHO = VehicleSpecs.BIKE_BRAKE_RHO

local sqrt, atan, abs, min, max, floor = math.sqrt, math.atan, math.abs, math.min, math.max, math.floor
local sin, cos = math.sin, math.cos

type Wheel = {
	name: string,
	offsetV: Vector3,
	ox: number,
	oy: number,
	oz: number,
	visRadius: number, -- studs
	visRadiusM: number,
	radius: number, -- m (rolling)
	front: boolean,
	steers: boolean,
	driven: boolean,
	steerNow: number, -- rad, + = right: this wheel's own angle on a four-wheel-steered car
	partner: number,
	travel: number, -- studs
	castUp: number,
	castLen: number,
	-- constants (SI)
	share: number, -- static load fraction
	fz0: number,
	aeroShare: number, -- this wheel's share of the downforce (its axle's by the aero balance)
	k: number,
	c: number,
	kArb: number,
	kBump: number,
	mStab: number,
	inertia: number,
	driveShare: number,
	brakeShare: number,
	hbShare: number,
	invRelax: number,
	-- state
	omega: number,
	angle: number,
	alpha: number,
	absMod: number,
	offset: number,
	-- per frame
	contact: boolean,
	compRate: number,
	xRef: number, -- slow-tracked spring compression (SI): the stability cap acts only around it
	refLive: boolean, -- xRef holds a value from this contact
	xPrev: number, -- last frame's compression (m)
	landing: boolean, -- went past its travel in one frame: on its hard stop (LAND_RETURN)
	fz: number,
	d: number, -- mu * Fz (lateral peak)
	dx: number, -- longitudinal peak (d * tyre.longGrip, friction ellipse)
	rr: number,
	tb: number,
	vx0: number,
	vy0: number,
	aR: number,
	aL: number,
	aW: number,
	bR: number,
	bL: number,
	bW: number,
	fwx: number,
	fwy: number,
	fwz: number,
	swx: number,
	swy: number,
	swz: number,
	dpx: number,
	dpy: number,
	dpz: number, -- contact point - com (studs)
	dcx: number,
	dcy: number,
	dcz: number, -- wheel centre - com (studs)
	nx: number,
	ny: number,
	nz: number,
	-- substep
	fx: number,
	fy: number,
	cx: number, -- dFx/d(slip velocity), N per m/s
	fxN: number, -- implicit longitudinal force this substep
	invMx: number,
	kappa: number,
	rho: number,
	fxAcc: number,
	fyAcc: number,
	tele: WheelTelemetry,
}

type SimData = {
	spec: VehicleSpecs.Spec,
	telemetry: Telemetry,
	wheels: { Wheel },
	nWheels: number,
	assists: Assist,
	gearboxPref: GearboxMode,
	flying: boolean,
	ceiling: number,
	floor: number, -- absolute Y a flying vehicle eases to a stop at (and climbs back to): over the
	-- Grand Prix circuit, which is flown over but never landed or driven on (DriveController sets it)
	edge: number, -- the flight zone's half size (|x|, |z|), eased to a stop EDGE_STOP inside it
	-- (DriveController sets it in free roam; math.huge = no sides)
	-- constants
	bike: boolean,
	kartJack: boolean,
	rider: boolean,
	lockedDiff: boolean,
	mass: number,
	invMass: number,
	iYaw: number, -- kg m² estimate
	iRollPM: number,
	iPitchPM: number,
	iYawPM: number, -- inertia per unit mass, studs² (for Roblox torques)
	wheelbaseM: number,
	frontArmM: number, -- m, CoM to the front axle
	frontAxleY: number,
	frontAxleZ: number,
	rearAxleY: number,
	rearAxleZ: number,
	wheelieAccel: number, -- bikes: drive acceleration (m/s²) the rider holds the front wheel down at
	bikeBrakeK: number, -- bikes: braking force (N) per m/s² of grip the bend leaves the rear tyre
	kp: number,
	ap: number,
	invKp: number,
	invAp: number,
	bx: number,
	cxp: number,
	ex: number,
	by: number,
	cy: number,
	ey: number,
	bcx: number,
	bcy: number,
	lutX: { number }, -- magic formula vs normalised combined slip rho (see LUT_STEP)
	lutY: { number },
	lutS: { number }, -- d(lutX)/d(slip ratio) per unit peak, for the implicit wheel solve
	mu: number,
	assistGrip: number, -- VehicleSpecs.assistGrip: Full and Standard lateral grip factor
	latAssist: number, -- lateral grip factor of the assists (ASSIST_LAT_GRIP on Full and Standard cars)
	gripScale: number, -- tyre wear: multiplies mu (Grand Prix traction, Config/Tyres; 1 = fresh)
	rearMu: number, -- rear lateral grip over the front's (1 + tyre.rearBias: wider rears, a planted balance)
	ls: number,
	longGrip: number,
	driveRadius: number,
	torque: { number },
	torqueStep: number,
	idleW: number,
	redW: number,
	limW: number,
	launchW: number,
	upRpm: number,
	downRpm: number,
	braking: number,
	engInertia: number,
	revRate: number,
	ratios: { number },
	final: number,
	reverseRatio: number,
	eff: number,
	nGears: number,
	shiftTime: number,
	brakeTorque: number,
	handbrakeTorque: number,
	cdA: number,
	clA: number,
	balance: number,
	lockRad: number,
	speedReduction: number,
	steerSlack: number, -- Standard's grip-limited lock: slip allowed past the peak, in peak slips
	rearSteer: boolean, -- four-wheel steering (spec.steering.rear, VehicleSpecs.rearSteer)
	vmax: number,
	maxLean: number,
	-- state
	gear: number,
	shiftTimer: number,
	upGuard: number, -- auto box: s until another upshift is allowed
	downGuard: number, -- auto box: s until a downshift is allowed
	clutchLocked: boolean,
	we: number,
	limiterCut: boolean,
	dtSlow: number, -- frame time tracked over DT_SLOW_TAU (0 = no frame yet): sets the static spring's cap
	dtSus: number, -- the raw frame time tracked over DT_SUS_TAU: a lasting low frame rate raises the dt cap
	revTimer: number,
	steerAngle: number,
	tcMod: number,
	sliding: boolean,
	rearSlip: number,
	frontSlip: number, -- last frame's mean front slip angle (radians)
	bikeMu: number, -- bikes: last frame's tyre friction coefficient (surface, wear and load included)
	gLat: number,
	gVert: number,
	gLong: number,
	lean: number,
	flightYaw: number,
	flightAlt: number, -- altitude (studs) the flight lift holds while lift/pitch are centred
	flightInit: boolean,
	flightRpm: number,
	-- helicopters (spec.heli)
	heliRotor: number, -- rotor speed share 0..1
	heliYaw: number, -- held heading
	heliAlt: number, -- held height (studs)
	heliInit: boolean,
	heliDrop: number, -- studs from the CoM down to the skids' bottom
}

local Sim = {}
Sim.__index = Sim
export type Sim = typeof(setmetatable({} :: SimData, Sim))

local function num(x: any, lo: number, hi: number): number
	if type(x) ~= "number" or x ~= x then
		return 0
	end
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

local function magic(b: number, c: number, e: number, x: number): number
	local bx = b * x
	return sin(c * atan(bx - e * (bx - atan(bx))))
end

local function magicSlope(b: number, c: number, e: number, x: number): number
	local bx = b * x
	local phi = bx - e * (bx - atan(bx))
	local dphi = b - e * (b - b / (1 + bx * bx))
	return cos(c * atan(phi)) * c / (1 + phi * phi) * dphi
end

local function newWheelTelemetry(): WheelTelemetry
	return {
		contact = false,
		position = nil,
		offset = 0,
		compression = 0,
		load = 0,
		slipRatio = 0,
		slipAngle = 0,
		spin = 0,
		angle = 0,
		steer = 0,
		skid = 0,
		surface = nil,
	}
end

function VehiclePhysics.new(spec: VehicleSpecs.Spec, mounts: { Mount }, opts: Options): Sim
	assert(#mounts >= 2, "VehiclePhysics needs at least 2 wheel mounts")
	local mass = spec.massKg
	local bike = spec.kind == "Bike"
	local susp = spec.suspension
	local tyre = spec.tyre
	local eng = spec.engine
	local gb = spec.gearbox

	-- axle geometry from the mounts (chassis origin = centre of mass)
	local zF: number, zR: number, nF: number, nR: number = 0, 0, 0, 0
	local yF: number, yR: number = 0, 0
	local minX: number, maxX: number = math.huge, -math.huge
	for _, m in mounts do
		if m.front then
			zF += m.offset.Z
			yF += m.offset.Y
			nF += 1
		else
			zR += m.offset.Z
			yR += m.offset.Y
			nR += 1
		end
		-- separate statements: the new type solver widens the last value of a multi-assignment
		-- from a call to number?
		minX = min(minX, m.offset.X)
		maxX = max(maxX, m.offset.X)
	end
	if nF == 0 or nR == 0 then
		error("VehiclePhysics: mounts need front and rear wheels")
	end
	zF, zR, yF, yR = zF / nF, zR / nR, yF / nF, yR / nR
	-- local -Z is forward: front axle has the smaller Z
	local wbStuds = max(zR - zF, 0.5)
	local frontFrac = math.clamp(zR / wbStuds, 0.05, 0.95)
	local wheelbaseM = wbStuds * S
	-- a rider eases off before the front wheel lifts: drive accel <= WHEELIE_USE * g * b / h
	local wheelieAccel = math.huge
	local bikeBrakeK = 0
	if bike then
		local rr, n = 0, 0
		for _, m in mounts do
			if not m.front then
				rr += m.radius
				n += 1
			end
		end
		local hCog = max(rr / n - yR, 0.2) -- CoM height above the ground, studs (yR is the axle mean)
		wheelieAccel = VehicleSpecs.WHEELIE_USE * G * max(zR, 0.1) / hCog
		-- a braking force F moves F·h·RIDER_BRAKE_PITCH/L of load off the rear, whose static load
		-- is m·g·(1 - frontFrac) and whose share of the cornering force is m·aLat·(1 - frontFrac)
		bikeBrakeK = mass * (1 - frontFrac) * wbStuds / (hCog * RIDER_BRAKE_PITCH)
	end

	-- inertia estimate of the chassis box (width = track + tyre, length = 1.5 wheelbase, 0.6 studs)
	local widthStuds = if bike then 0.4 * wbStuds else (maxX - minX) + spec.wheelWidth / S
	local hStuds, lStuds = 0.6, 1.5 * wbStuds
	local iRollPM = (widthStuds ^ 2 + hStuds ^ 2) / 12
	local iPitchPM = (hStuds ^ 2 + lStuds ^ 2) / 12
	local iYawPM = (widthStuds ^ 2 + lStuds ^ 2) / 12
	local heliDrop = 0
	local hs = spec.heli
	if hs then
		-- a helicopter's chassis is its hull box (VehicleService), centred on the CoM
		iRollPM = (hs.hullW ^ 2 + hs.hullH ^ 2) / 12
		iPitchPM = (hs.hullH ^ 2 + hs.hullL ^ 2) / 12
		iYawPM = (hs.hullW ^ 2 + hs.hullL ^ 2) / 12
		for _, m in mounts do
			heliDrop = max(heliDrop, m.radius - m.offset.Y)
		end
	end
	local iRollSI = mass * iRollPM * S * S
	local iPitchSI = mass * iPitchPM * S * S
	local iYawSI = mass * iYawPM * S * S
	local sumY2: number, sumZ2: number = 0, 0
	for _, m in mounts do
		sumY2 += (m.offset.X * S) ^ 2
		sumZ2 += (m.offset.Z * S) ^ 2
	end

	local driven = 0
	local nDrivenF, nDrivenR = 0, 0
	for _, m in mounts do
		if m.drive then
			driven += 1
			if m.front then
				nDrivenF += 1
			else
				nDrivenR += 1
			end
		end
	end

	local wheels: { Wheel } = {}
	local telemetryWheels: { [string]: WheelTelemetry } = {}
	for i, m in mounts do
		local axleN = if m.front then nF else nR
		local share = (if m.front then frontFrac else 1 - frontFrac)
		if axleN > 1 then
			-- split the axle load by lateral position
			local axL: number, axR: number = math.huge, -math.huge
			for _, o in mounts do
				if o.front == m.front then
					axL = min(axL, o.offset.X)
					axR = max(axR, o.offset.X)
				end
			end
			if axR - axL > 1e-3 then
				local side = if m.offset.X <= (axL + axR) * 0.5 then axR / (axR - axL) else -axL / (axR - axL)
				share *= math.clamp(side, 0.05, 0.95)
			else
				share /= axleN
			end
		end
		local fz0 = mass * G * share
		local mCorner = mass * share
		local freq = if m.front then susp.freqFront else susp.freqRear
		local omegaN = TAU * freq
		local k = mCorner * omegaN * omegaN
		local c = 2 * susp.damping * math.sqrt(k * mCorner)
		local travel = max(susp.travel / S, 0.02)
		local r = m.radius
		-- modal mass of the stiffest suspension mode this wheel takes part in
		local mStab = mCorner
		if sumY2 > 1e-4 and abs(m.offset.X) * S > 0.05 then
			mStab = min(mStab, iRollSI / sumY2)
		end
		if sumZ2 > 1e-4 then
			mStab = min(mStab, iPitchSI / sumZ2)
		end
		local driveShare = 0
		if m.drive then
			if nDrivenF > 0 and nDrivenR > 0 then
				driveShare = if m.front then spec.frontShare / nDrivenF else (1 - spec.frontShare) / nDrivenR
			else
				driveShare = 1 / driven
			end
		end
		local tele = newWheelTelemetry()
		telemetryWheels[m.name] = tele
		local w: Wheel = {
			name = m.name,
			offsetV = m.offset,
			ox = m.offset.X,
			oy = m.offset.Y,
			oz = m.offset.Z,
			visRadius = r,
			visRadiusM = r * S,
			radius = if m.front then spec.wheelRadiusFront else spec.wheelRadiusRear,
			front = m.front,
			steers = m.steer,
			driven = m.drive,
			steerNow = 0,
			partner = 0,
			travel = travel,
			castUp = travel + CAST_MARGIN * r,
			castLen = 2 * travel + CAST_MARGIN * r,
			share = share,
			fz0 = fz0,
			aeroShare = (if m.front then spec.aero.balance else 1 - spec.aero.balance) / axleN,
			k = k,
			c = c,
			kArb = k * susp.antiRoll,
			kBump = 4 * k / (travel * (1 - BUMP_START) * S),
			mStab = mStab,
			inertia = spec.wheelInertia,
			driveShare = driveShare,
			brakeShare = if m.front then spec.brakes.bias / nF else (1 - spec.brakes.bias) / nR,
			hbShare = if m.front then 0 else 1 / nR,
			invRelax = 1 / max(tyre.relax or 0.3, 0.05),
			omega = 0,
			angle = 0,
			alpha = 0,
			absMod = 1,
			offset = 0,
			contact = false,
			compRate = 0,
			xRef = 0,
			refLive = false,
			xPrev = 0,
			landing = false,
			fz = 0,
			d = 0,
			dx = 0,
			rr = tyre.rolling,
			tb = 0,
			vx0 = 0,
			vy0 = 0,
			aR = 0,
			aL = 0,
			aW = 0,
			bR = 0,
			bL = 0,
			bW = 0,
			fwx = 0,
			fwy = 0,
			fwz = 0,
			swx = 0,
			swy = 0,
			swz = 0,
			dpx = 0,
			dpy = 0,
			dpz = 0,
			dcx = 0,
			dcy = 0,
			dcz = 0,
			nx = 0,
			ny = 1,
			nz = 0,
			fx = 0,
			fy = 0,
			cx = 0,
			fxN = 0,
			invMx = 0,
			kappa = 0,
			rho = 0,
			fxAcc = 0,
			fyAcc = 0,
			tele = tele,
		}
		wheels[i] = w
	end
	-- anti-roll bar partners: same axle, opposite sides
	for i, w in wheels do
		for j, o in wheels do
			if i ~= j and o.front == w.front and o.ox * w.ox < 0 and w.partner == 0 then
				w.partner = j
			end
		end
	end

	-- dense full-throttle torque table (engines; riders use it as the crank-torque cap)
	local limiter = eng.limiterRpm
	local steps = 96
	local stepRpm = limiter * 1.1 / steps
	local tq = table.create(steps + 2, 0)
	for i = 0, steps + 1 do
		tq[i + 1] = VehicleSpecs.torqueAt(spec, i * stepRpm, nil)
	end
	if eng.rider then
		for i = 0, steps + 1 do
			-- crank-torque cap only; power is applied per frame (it depends on road speed)
			local rpm = i * stepRpm
			local t = 0
			local curve = eng.torque
			for j = 2, #curve do
				local a, b = curve[j - 1], curve[j]
				if rpm <= b[1] then
					t = a[2] + (b[2] - a[2]) * (rpm - a[1]) / (b[1] - a[1])
					break
				end
			end
			tq[i + 1] = max(t, 0)
		end
	end
	local peakT = 0
	for _, t in tq do
		peakT = max(peakT, t)
	end

	local kp = VehicleSpecs.peakSlip(tyre.long)
	local ap = VehicleSpecs.peakSlip(tyre.lat)
	local lutX = table.create(LUT_N + 2, 0)
	local lutY = table.create(LUT_N + 2, 0)
	local lutS = table.create(LUT_N + 2, 0)
	do
		local lo, la = tyre.long, tyre.lat
		for i = 0, LUT_N + 1 do
			local r = i * LUT_STEP
			lutX[i + 1] = magic(lo.B, lo.C, lo.E, r * kp)
			lutY[i + 1] = magic(la.B, la.C, la.E, r * ap)
			lutS[i + 1] = if i <= LUT_N then magicSlope(lo.B, lo.C, lo.E, r * kp) else 0
		end
		lutS[LUT_N + 1] = 0
	end
	local ratios = table.clone(gb.ratios)

	local telemetry: Telemetry = {
		rpm = eng.idleRpm,
		idleRpm = eng.idleRpm,
		redlineRpm = eng.redlineRpm,
		maxRpm = eng.limiterRpm,
		gear = 1,
		gearCount = #ratios,
		speed = 0,
		kmh = 0,
		throttle = 0,
		brake = 0,
		steer = 0,
		limiter = false,
		shiftLight = 0,
		tc = false,
		abs = false,
		grounded = 0,
		flying = false,
		unit = if eng.rider then "CADENCE" else "RPM",
		pedal = 0,
		lean = 0,
		gForce = Vector3.new(0, 1, 0),
		rotor = 0,
		altitude = 0,
		wheels = telemetryWheels,
	}

	local data: SimData = {
		spec = spec,
		telemetry = telemetry,
		wheels = wheels,
		nWheels = #wheels,
		assists = "Standard",
		gearboxPref = "Auto",
		flying = false,
		ceiling = opts.flightCeiling or DEFAULT_CEILING,
		floor = -math.huge,
		edge = math.huge,
		bike = bike,
		kartJack = spec.kind == "Kart" and spec.diff == "Locked",
		rider = eng.rider == true,
		lockedDiff = spec.diff == "Locked",
		mass = mass,
		invMass = 1 / mass,
		iYaw = iYawSI,
		iRollPM = iRollPM,
		iPitchPM = iPitchPM,
		iYawPM = iYawPM,
		wheelbaseM = wheelbaseM,
		frontArmM = wheelbaseM * (1 - spec.weightFront),
		frontAxleY = yF,
		frontAxleZ = zF,
		rearAxleY = yR,
		rearAxleZ = zR,
		wheelieAccel = wheelieAccel,
		bikeBrakeK = bikeBrakeK,
		kp = kp,
		ap = ap,
		invKp = 1 / kp,
		invAp = 1 / ap,
		bx = tyre.long.B,
		cxp = tyre.long.C,
		ex = tyre.long.E,
		by = tyre.lat.B,
		cy = tyre.lat.C,
		ey = tyre.lat.E,
		bcx = tyre.long.B * tyre.long.C,
		bcy = tyre.lat.B * tyre.lat.C,
		lutX = lutX,
		lutY = lutY,
		lutS = lutS,
		mu = tyre.mu,
		gripScale = 1,
		latAssist = 1,
		assistGrip = VehicleSpecs.assistGrip(spec),
		rearMu = 1 + (tyre.rearBias or 0),
		ls = tyre.loadSensitivity,
		longGrip = tyre.longGrip or 1,
		driveRadius = if spec.drive == "AWD"
			then (spec.wheelRadiusFront * spec.frontShare + spec.wheelRadiusRear * (1 - spec.frontShare))
			else spec.wheelRadiusRear,
		torque = tq,
		torqueStep = stepRpm,
		idleW = eng.idleRpm * RPM_TO_RAD,
		redW = eng.redlineRpm * RPM_TO_RAD,
		limW = eng.limiterRpm * RPM_TO_RAD,
		launchW = (eng.launchRpm or eng.limiterRpm * 0.62) * RPM_TO_RAD,
		upRpm = gb.upRpm,
		downRpm = gb.downRpm,
		braking = eng.braking,
		engInertia = eng.inertia,
		revRate = math.clamp(peakT / max(eng.inertia, 1e-3) / max(eng.limiterRpm * RPM_TO_RAD, 1), 3, 20),
		ratios = ratios,
		final = gb.final,
		reverseRatio = gb.reverse,
		eff = gb.efficiency or VehicleSpecs.DRIVELINE_EFFICIENCY,
		nGears = #ratios,
		shiftTime = gb.shiftTime,
		brakeTorque = spec.brakes.torque,
		handbrakeTorque = spec.brakes.torque * 0.6,
		cdA = spec.aero.cdA,
		clA = spec.aero.clA,
		balance = spec.aero.balance,
		lockRad = math.rad(spec.steering.lockDeg),
		speedReduction = spec.steering.speedReduction,
		steerSlack = spec.steering.slack,
		rearSteer = spec.steering.rear ~= nil,
		vmax = spec.vmax,
		maxLean = math.rad(if spec.bike then spec.bike.maxLeanDeg else 0),
		gear = 1,
		shiftTimer = 0,
		upGuard = 0,
		downGuard = 0,
		clutchLocked = false,
		we = eng.idleRpm * RPM_TO_RAD,
		limiterCut = false,
		dtSlow = 0,
		dtSus = 1 / 60,
		revTimer = 0,
		steerAngle = 0,
		tcMod = 1,
		sliding = false,
		rearSlip = 0,
		frontSlip = 0,
		bikeMu = tyre.mu,
		gLat = 0,
		gVert = 1,
		gLong = 0,
		lean = 0,
		flightYaw = 0,
		flightAlt = 0,
		flightInit = false,
		flightRpm = 0,
		heliRotor = 0,
		heliYaw = 0,
		heliAlt = 0,
		heliInit = false,
		heliDrop = heliDrop,
	}
	local self = setmetatable(data, Sim)
	self:setAssists(opts.assists)
	self:setGearbox(opts.gearbox)
	return self
end

function Sim.setAssists(self: Sim, level: Assist)
	local l: Assist = "Standard"
	if level == "Full" then
		l = "Full"
	elseif level == "Pro" then
		l = "Pro"
	end
	self.assists = l
	-- assisted cars (Full, Standard) get the arcade grip (VehicleSpecs.ASSIST_LAT_GRIP); Pro and
	-- bikes keep the real tyres
	self.latAssist = if l ~= "Pro" and not self.bike then self.assistGrip else 1
end

-- Tyre wear: the share of the tyres' fresh grip left (Grand Prix traction, Config/Tyres).
function Sim.setGripScale(self: Sim, k: number)
	self.gripScale = math.clamp(k, 0.2, 1.5)
end

function Sim.setGearbox(self: Sim, mode: GearboxMode)
	self.gearboxPref = if mode == "Manual" then "Manual" else "Auto"
end

function Sim.setFlight(self: Sim, on: boolean)
	local want = on == true and self.spec.flight ~= nil
	if want ~= self.flying then
		self.flying = want
		self.flightInit = false
	end
end

function Sim.reset(self: Sim)
	for _, w in self.wheels do
		w.omega = 0
		w.alpha = 0
		w.absMod = 1
		w.offset = 0
		w.fxAcc = 0
		w.fyAcc = 0
		w.contact = false
		w.refLive = false
		w.landing = false
	end
	self.gear = 1
	self.shiftTimer = 0
	self.upGuard = 0
	self.downGuard = 0
	self.clutchLocked = false
	self.we = self.idleW
	self.limiterCut = false
	self.revTimer = 0
	self.steerAngle = 0
	self.tcMod = 1
	self.sliding = false
	self.rearSlip = 0
	self.frontSlip = 0
	self.gLat, self.gVert, self.gLong, self.lean = 0, 1, 0, 0
	self.flightInit = false
	self.heliInit = false
end

local function overallRatio(self: Sim, gear: number): number
	if gear > 0 then
		return self.ratios[gear] * self.final
	elseif gear == -1 then
		return self.reverseRatio * self.final
	end
	return 0
end

-- A fresh contact for a car that keeps its speed (the client's safety net lifting it out of a
-- streaming hole, a snap it did not stop for, play resuming after a streaming pause): the tyres
-- and springs start fresh, but the wheels roll at the road speed and the automatic box takes the
-- gear that suits it, with the engine at the matching speed. reset() left it in first with the
-- wheels stopped: the car was dragged down on the limiter, and the Motorbike sat in first for 3 s.
-- The manual box keeps the driver's gear. Flight and the helicopter keep their state.
function Sim.resync(self: Sim, body: Body)
	local vel = body.velocity
	local vF = vel:Dot(body.cframe.LookVector) * S -- m/s
	for _, w in self.wheels do
		w.omega = vF / w.radius
		w.alpha = 0
		w.absMod = 1
		w.offset = 0
		w.fxAcc = 0
		w.fyAcc = 0
		w.contact = false
		w.refLive = false
		w.landing = false
	end
	local auto = self.bike or self.assists == "Full" or self.gearboxPref == "Auto"
	local wRoad = abs(vF) / self.driveRadius -- carrier speed, rad/s
	if auto then
		local g = 1
		if vF < -0.7 then
			g = -1
		else
			local n = self.nGears
			local base = wRoad * self.final * RAD_TO_RPM
			while g < n and base * self.ratios[g] > self.upRpm * 0.92 do
				g += 1
			end
		end
		self.gear = g
	end
	local we = wRoad * abs(overallRatio(self, self.gear))
	self.we = math.clamp(we, self.idleW, self.redW)
	self.clutchLocked = not self.rider and self.gear ~= 0 and we >= self.idleW
	self.shiftTimer = 0
	self.upGuard = 0
	self.downGuard = 0
	self.limiterCut = false
	self.revTimer = 0
	self.tcMod = 1
	self.sliding = false
	self.rearSlip = 0
	self.frontSlip = 0
end

-- Full-throttle crank torque at engine speed w (rad/s), from the dense table.
-- Lateral acceleration (m/s²) the tyres hold at forward speed vF (m/s) on asphalt: tyre mu, wear and
-- the downforce at that speed, with the tyres' load sensitivity. The grip-limited steering lock and
-- the stability assist aim at this, so a winged car can use its aero grip in fast bends.
local function latGrip(self: Sim, vF: number): number
	local ratio = 1 + 0.5 * RHO * self.clA * vF * vF / (self.mass * G)
	return self.mu * self.gripScale * self.latAssist * G * ratio ^ (1 - self.ls)
end

local function fullTorque(self: Sim, w: number): number
	local idx = w * RAD_TO_RPM / self.torqueStep
	if idx <= 0 then
		return self.torque[1]
	end
	local i = floor(idx)
	local tq = self.torque
	local n = #tq
	if i + 2 > n then
		return tq[n]
	end
	local f = idx - i
	return tq[i + 1] + (tq[i + 2] - tq[i + 1]) * f
end

-- Engine torque at the crank for a pedal position (engine braking with the pedal shut).
local function engineTorque(self: Sim, w: number, pedal: number): number
	if self.limiterCut then
		pedal = 0
	end
	local span = self.redW - self.idleW
	local brakeT = 0
	if span > 0 then
		brakeT = self.braking * math.clamp((w - self.idleW) / span, 0, 1)
	end
	return pedal * fullTorque(self, w) - (1 - pedal) * brakeT
end

local function shiftTo(self: Sim, gear: number)
	if gear == self.gear then
		return
	end
	local timed = gear > 0 and self.gear > 0
	self.gear = gear
	self.shiftTimer = if timed then self.shiftTime else 0
	if not self.rider then
		self.clutchLocked = false
	end
end

-- The flight zone's soft sides on one horizontal axis: p the position (studs), v the velocity
-- (studs/s), f the flyer's own force on that axis (SI, N). Returns the force to use instead.
local function edgeAxis(self: Sim, p: number, v: number, f: number, mass: number): number
	local room = self.edge - EDGE_STOP - abs(p)
	if room >= EDGE_EASE then
		return f
	end
	local sgn = if p >= 0 then 1 else -1
	local over = sgn * v - max(room, 0) * EDGE_GAIN
	if over > 0 then
		-- faster out than the room allows: the edge takes over this axis and slows it
		return -sgn * mass * min(over * S * EDGE_PULL, EDGE_MAX_G * G)
	end
	if sgn * f > 0 then
		f *= math.clamp(room / EDGE_FADE, 0, 1)
	end
	return f
end

local function flightStep(self: Sim, dt: number, input: Input, body: Body): (Vector3, Vector3)
	local fl = self.spec.flight
	assert(fl, "flight spec")
	local tel = self.telemetry
	local cf = body.cframe
	local M = body.mass
	local mass = self.mass
	local scale = M / (mass * S)
	local R, U, L = cf.RightVector, cf.UpVector, cf.LookVector
	local vel = body.velocity
	local av = body.angularVelocity
	local vxs, vys, vzs = vel.X * S, vel.Y * S, vel.Z * S
	if not self.flightInit then
		self.flightYaw = math.atan2(-L.X, -L.Z)
		self.flightAlt = min(cf.Position.Y, self.ceiling)
		self.flightInit = true
	end
	local steer = num(input.steer, -1, 1)
	local thr = num(input.throttle, 0, 1)
	local brk = num(input.brake, 0, 1)
	local pitchIn = num(input.pitch, -1, 1)
	local liftIn = num(input.lift, -1, 1)
	self.flightYaw = (self.flightYaw - steer * fl.turnRate * dt) % TAU
	-- target attitude = Angles(0, yaw, 0) * Angles(pitch, 0, 0) * Angles(0, 0, bank), written out
	-- as its axes so no CFrame is allocated per frame
	local ca, sa = cos(self.flightYaw), sin(self.flightYaw)
	local cb, sb = cos(pitchIn * 0.45), sin(pitchIn * 0.45)
	local cc, sc = cos(-steer * 0.6), sin(-steer * 0.6)
	local tRx, tRy, tRz = ca * cc + sa * sb * sc, cb * sc, -sa * cc + ca * sb * sc
	local tUx, tUy, tUz = -ca * sc + sa * sb * cc, cb * cc, sa * sc + ca * sb * cc
	local tLx, tLy, tLz = -sa * cb, sb, -ca * cb
	-- rotation error (world), small-angle: 0.5 * sum(current × target)
	local ex = 0.5 * ((R.Y * tRz - R.Z * tRy) + (U.Y * tUz - U.Z * tUy) + (L.Y * tLz - L.Z * tLy))
	local ey = 0.5 * ((R.Z * tRx - R.X * tRz) + (U.Z * tUx - U.X * tUz) + (L.Z * tLx - L.X * tLz))
	local ez = 0.5 * ((R.X * tRy - R.Y * tRx) + (U.X * tUy - U.Y * tUx) + (L.X * tLy - L.Y * tLx))
	local kpA, kdA = 18, 7
	local ax, ay, az = kpA * ex - kdA * av.X, kpA * ey - kdA * av.Y, kpA * ez - kdA * av.Z
	local aR = ax * R.X + ay * R.Y + az * R.Z
	local aU = ax * U.X + ay * U.Y + az * U.Z
	local aL = ax * L.X + ay * L.Y + az * L.Z
	local tRoll, tPitch, tYaw = aL * M * self.iRollPM, aR * M * self.iPitchPM, aU * M * self.iYawPM
	local torque = R * tPitch + U * tYaw + L * tRoll

	-- linear forces (SI). The horizontal plane: thrust along the nose, quadratic drag that caps
	-- the speed at maxSpeed, and a horizontal side force that turns the velocity with the heading.
	-- The vertical axis belongs to the lift, which tracks a climb rate (lift input, plus the nose
	-- angle times the ground speed) and holds the altitude when both are centred.
	local vmag = sqrt(vxs * vxs + vys * vys + vzs * vzs)
	local kd = fl.thrust / (fl.maxSpeed * fl.maxSpeed)
	local thrust = thr * fl.thrust
	local fx, fy, fz = L.X * thrust, 0, L.Z * thrust
	if vmag > 0.05 then
		local drag = kd * vmag * vmag + brk * fl.thrust * 0.8
		if vmag > fl.maxSpeed * 1.03 then
			drag += mass * (vmag - fl.maxSpeed) * 4
		end
		fx -= vxs / vmag * drag
		fy -= vys / vmag * drag
		fz -= vzs / vmag * drag
	end
	local hl = sqrt(L.X * L.X + L.Z * L.Z)
	local hx, hz = 0, -1 -- horizontal heading
	if hl > 1e-3 then
		hx, hz = L.X / hl, L.Z / hl
	end
	local vSide = vxs * -hz + vzs * hx -- along the horizontal right vector (-hz, 0, hx)
	local side = math.clamp(-vSide * FLIGHT_SIDE_GAIN, -FLIGHT_SIDE_G * G, FLIGHT_SIDE_G * G) * mass
	fx += -hz * side
	fz += hx * side
	if self.edge < math.huge then
		local p = cf.Position
		fx = edgeAxis(self, p.X, vel.X, fx, mass)
		fz = edgeAxis(self, p.Z, vel.Z, fz, mass)
	end
	local climb = 0.2 * fl.maxSpeed
	local alt = cf.Position.Y
	local aMax = fl.lift / mass
	local vyT
	if abs(liftIn) > 0.05 or abs(pitchIn) > 0.05 then
		local vh = sqrt(vxs * vxs + vzs * vzs)
		local nose = if hl > 1e-3 then L.Y / hl else 0
		vyT = math.clamp(liftIn * climb + nose * vh, -2 * climb, 2 * climb)
		-- level off where a firm stop would end up, so letting go never overshoots
		self.flightAlt = alt + vys * abs(vys) / (1.6 * aMax) / S
	else
		vyT = math.clamp((self.flightAlt - alt) * S * 1.5, -climb, climb)
	end
	local room = (self.ceiling - alt) * S
	if room < 20 then
		vyT = min(vyT, room * 0.5)
	end
	if self.flightAlt > self.ceiling then
		self.flightAlt = self.ceiling
	end
	-- the floor, as the ceiling upside down: the descent eases to a stop on it, and under it the
	-- target is a climb back up to it
	local over = (alt - self.floor) * S
	if over < 20 then
		vyT = max(vyT, -over * 0.5)
	end
	if self.flightAlt < self.floor then
		self.flightAlt = self.floor
	end
	local ayCmd = math.clamp((vyT - vys) * 3, -aMax, aMax)
	fy += mass * (G + ayCmd)

	local force = Vector3.new(fx * scale, fy * scale + M * (body.worldGravity - G_STUDS), fz * scale)

	-- telemetry
	local wantRpm = self.spec.engine.idleRpm + thr * (self.spec.engine.redlineRpm - self.spec.engine.idleRpm)
	self.flightRpm += (wantRpm - self.flightRpm) * min(1, dt * 6)
	self.we = self.flightRpm * RPM_TO_RAD
	local fwd = vel.X * L.X + vel.Y * L.Y + vel.Z * L.Z
	tel.rpm = self.flightRpm
	tel.speed = fwd
	tel.kmh = abs(fwd) * DISPLAY_SCALE
	tel.throttle = thr
	tel.brake = brk
	tel.steer = steer
	tel.limiter = false
	tel.shiftLight = 0
	tel.tc = false
	tel.abs = false
	tel.grounded = 0
	tel.flying = true
	tel.lean = 0
	tel.gear = self.gear
	tel.gForce = Vector3.new(0, 1, 0)
	for _, w in self.wheels do
		w.contact = false
		w.offset += (-w.travel - w.offset) * min(1, dt * 10)
		w.omega *= max(0, 1 - dt * 0.5)
		local t = w.tele
		t.contact = false
		t.position = nil
		t.offset = w.offset
		t.compression = w.offset / w.travel
		t.load = 0
		t.slipRatio = 0
		t.slipAngle = 0
		t.spin = w.omega * w.radius / w.visRadiusM
		w.angle = (w.angle - t.spin * dt) % TAU
		t.angle = w.angle
		t.steer = 0
		t.skid = 0
		t.surface = nil
	end
	return force, torque
end

-- Helicopter (spec.heli): the rotor's thrust along the body's up, an attitude PD and four skid
-- contacts. See the header ("Helicopter") for the model.
local function heliStep(self: Sim, dt: number, input: Input, body: Body, cast: Cast): (Vector3, Vector3)
	local hp = self.spec.heli
	assert(hp, "heli spec")
	local tel = self.telemetry
	local cf = body.cframe
	local M = body.mass
	local mass = self.mass
	local scale = M / (mass * S)
	local R, U, L = cf.RightVector, cf.UpVector, cf.LookVector
	local vel = body.velocity
	local av = body.angularVelocity
	local com = body.com
	local vxs, vys, vzs = vel.X * S, vel.Y * S, vel.Z * S
	local steer = num(input.steer, -1, 1)
	local thr = num(input.throttle, 0, 1)
	local brk = num(input.brake, 0, 1)
	local pitchIn = num(input.pitch, -1, 1)
	local liftIn = num(input.lift, -1, 1)
	local alt = cf.Position.Y

	-- skids: a preloaded spring and damper at each contact point along the ground normal (the
	-- static load at rest, nothing at full droop), friction toward rest capped at skidMu × load
	local Fx, Fy, Fz = 0, M * (body.worldGravity - G_STUDS), 0
	local Tx, Ty, Tz = 0, 0, 0
	local contacts = 0
	local load = 0
	for _, w in self.wheels do
		local mount = cf:PointToWorldSpace(w.offsetV)
		local hit = cast(mount + U * w.castUp, U * -w.castLen, w.visRadius)
		local t = w.tele
		local touching = false
		if hit then
			local n = hit.normal
			local off = w.castUp - hit.distance
			if off >= -w.travel and off == off and n.Y > 0.3 then
				touching = true
				contacts += 1
				if off > w.travel * 3 then
					off = w.travel * 3
				end
				w.offset = off
				local p = hit.position
				local dx, dy, dz = p.X - com.X, p.Y - com.Y, p.Z - com.Z
				-- contact point velocity (studs/s), then SI
				local pvx = vel.X + av.Y * dz - av.Z * dy
				local pvy = vel.Y + av.Z * dx - av.X * dz
				local pvz = vel.Z + av.X * dy - av.Y * dx
				local vn = (pvx * n.X + pvy * n.Y + pvz * n.Z) * S
				local mC = mass * w.share
				local fs = mC * G -- static load
				local k = fs / (w.travel * S)
				local c = 2 * HELI_SKID_DAMPING * sqrt(k * mC)
				local x = (off + w.travel) * S
				local N = k * x - c * vn
				if off > w.travel then
					N += 3 * k * (off - w.travel) * S -- the skid's stop
				end
				N = math.clamp(N, 0, 6 * fs)
				load += N
				-- tangential velocity (m/s) and the friction that stops it
				local tx, ty, tz = pvx * S - n.X * vn, pvy * S - n.Y * vn, pvz * S - n.Z * vn
				local fr = mC * HELI_SKID_GRIP
				local ftx, fty, ftz = -tx * fr, -ty * fr, -tz * fr
				local fm = sqrt(ftx * ftx + fty * fty + ftz * ftz)
				local cap = hp.skidMu * N
				if fm > cap and fm > 0 then
					local k2 = cap / fm
					ftx, fty, ftz = ftx * k2, fty * k2, ftz * k2
				end
				local fx = (n.X * N + ftx) * scale
				local fy = (n.Y * N + fty) * scale
				local fz = (n.Z * N + ftz) * scale
				Fx += fx
				Fy += fy
				Fz += fz
				Tx += dy * fz - dz * fy
				Ty += dz * fx - dx * fz
				Tz += dx * fy - dy * fx
				t.position = p
				t.surface = hit.material
				t.load = N
			end
		end
		if not touching then
			w.offset += (-w.travel - w.offset) * min(1, dt * 10)
			t.position = nil
			t.surface = nil
			t.load = 0
		end
		t.contact = touching
		w.contact = touching
		t.offset = w.offset
		t.compression = w.offset / w.travel
		t.slipRatio = 0
		t.slipAngle = 0
		t.spin = 0
		t.angle = 0
		t.steer = 0
		t.skid = 0
	end

	-- height of the skids over the ground straight below
	local probe = cast(com, Vector3.new(0, -HELI_PROBE, 0), 0.5)
	local agl = HELI_PROBE * S
	-- the readout (telemetry.altitude): the same height while the probe reaches the ground;
	-- higher up a longer probe, cast only then, so the HUD keeps counting past HELI_PROBE
	local shownAgl = agl
	if probe then
		agl = max(0, (probe.distance + 0.5 - self.heliDrop) * S)
		shownAgl = agl
	else
		-- HELI_FAR_PROBE in pieces of at most CAST_MAX (each starts where the last one ended)
		local farDist: number? = nil
		local reach = HELI_PROBE -- the short probe already found nothing above this
		while reach < HELI_FAR_PROBE do
			local len = min(CAST_MAX, HELI_FAR_PROBE - reach)
			local far = cast(com - Vector3.new(0, reach, 0), Vector3.new(0, -len, 0), 0.5)
			if far then
				farDist = reach + far.distance
				break
			end
			reach += len
		end
		shownAgl = if farDist then max(agl, (farDist + 0.5 - self.heliDrop) * S) else HELI_FAR_PROBE * S
	end
	local grounded = contacts > 0
	local airborne = not grounded and agl > HELI_AIR
	-- the pilot flies while the engine is on; with it off in the air the autopilot lands it
	local landing = not grounded and not self.flying

	-- rotor: spools up while the engine is on (or the aircraft is in the air), down on the ground
	local want = if self.flying or airborne then 1 else 0
	if self.heliRotor < want then
		self.heliRotor = min(want, self.heliRotor + dt / hp.spoolUp)
	elseif self.heliRotor > want then
		self.heliRotor = max(want, self.heliRotor - dt / hp.spoolDown)
	end
	local rotor = self.heliRotor
	local maxT = hp.liftG * mass * G * rotor * rotor
	if rotor < hp.liftOff then
		maxT = min(maxT, HELI_SUB_LIFT * mass * G) -- not spooled up: it can't leave the ground
	end

	local hl = sqrt(L.X * L.X + L.Z * L.Z)
	local hx, hz = 0, -1 -- horizontal heading
	if hl > 1e-3 then
		hx, hz = L.X / hl, L.Z / hl
	end
	local heading = math.atan2(-hx, -hz)
	if not self.heliInit then
		self.heliYaw = heading
		self.heliAlt = alt
		self.heliInit = true
	end

	-- collective: a climb rate (lift input), the held height, or the autopilot's descent; eased
	-- to a touchdown near the ground; idle on the skids with no lift asked for
	local thrust = 0
	-- (on its skids under the flight floor, over the GP circuit, it lifts off by itself)
	local flyMode = (not grounded or liftIn > 0.05 or (self.flying and alt < self.floor)) and rotor > 0
	if flyMode then
		local aStop = max(hp.liftG * G * rotor * rotor - G, 1)
		local vyT
		if abs(liftIn) > 0.05 and not landing then
			vyT = liftIn * (if liftIn > 0 then hp.climb else hp.descend)
			-- level off where a firm stop ends up, so letting go never overshoots
			self.heliAlt = alt + vys * abs(vys) / (1.6 * min(aStop, G)) / S
		elseif landing then
			vyT = -hp.descend
			self.heliAlt = alt
		else
			vyT = math.clamp((self.heliAlt - alt) * S * HELI_HOLD_GAIN, -hp.descend, hp.climb)
		end
		if vyT < 0 then
			vyT = max(vyT, -(HELI_TOUCH_RATE + HELI_TOUCH_SLOPE * agl))
		end
		local room = (self.ceiling - alt) * S
		if room < 20 then
			vyT = min(vyT, room * 0.5)
		end
		if self.heliAlt > self.ceiling then
			self.heliAlt = self.ceiling
		end
		local over = (alt - self.floor) * S -- the floor (above): ease to a stop on it, climb back to it
		if over < 20 then
			vyT = max(vyT, -over * 0.5)
		end
		if self.heliAlt < self.floor then
			self.heliAlt = self.floor
		end
		local ayCmd = math.clamp((vyT - vys) * HELI_VY_GAIN, -0.8 * G, 0.8 * G)
		thrust = math.clamp(mass * (G + ayCmd) / max(U.Y, 0.5), 0, maxT)
	else
		thrust = HELI_IDLE_LIFT * mass * G * rotor * rotor
		self.heliAlt = alt
	end

	-- cyclic: the speed the stick asks for (W / S and the pitch keys; 0 when let go, so it slows to
	-- a hover by itself) sets the nose angle, the turn and any sideslip set the bank
	local rx, rz = -hz, hx -- horizontal right
	local vf = vxs * hx + vzs * hz
	local vs = vxs * rx + vzs * rz
	local vh = sqrt(vxs * vxs + vzs * vzs)
	local pm, bm = hp.pitchMax, hp.bankMax
	local kd = HELI_HORIZ_GAIN * mass * G * math.tan(pm) / (hp.maxSpeed * hp.maxSpeed)
	local pitchT, bankT, yawCmd = 0, 0, 0
	if flyMode and not grounded then
		local fwd = if landing then 0 else math.clamp(thr - brk - pitchIn, -1, 1)
		local vfT = fwd * (if fwd >= 0 then hp.maxSpeed else hp.maxSpeed * HELI_BACK_SPEED)
		local aF = (vfT - vf) * HELI_SPEED_GAIN + kd * vf * abs(vf) / mass
		pitchT = -math.clamp(atan(aF / (HELI_HORIZ_GAIN * G)), -pm, pm)
		-- the pedal turn's rate eases with speed to what the bank can carry the velocity round at
		local aLat = HELI_SIDE_PULL * G * math.tan(bm) * 0.85
		local yawLim = min(hp.yawRate, aLat / max(abs(vf), 1))
		yawCmd = if landing then 0 else -steer * yawLim -- + = to the left
		local aS = -vf * yawCmd - vs * HELI_SIDE_GAIN
		bankT = -math.clamp(atan(aS / (HELI_SIDE_PULL * G)), -bm, bm)
		self.heliYaw = (self.heliYaw + yawCmd * dt) % TAU
		-- never let the held heading run away from a nose that is held back (a wall)
		local err = math.atan2(sin(self.heliYaw - heading), cos(self.heliYaw - heading))
		if abs(err) > HELI_YAW_LEAD then
			self.heliYaw = heading + (if err > 0 then HELI_YAW_LEAD else -HELI_YAW_LEAD)
		end
	else
		self.heliYaw = heading
	end

	-- attitude: Angles(0, yaw, 0) * Angles(pitch, 0, 0) * Angles(0, 0, bank) as its axes, a PD on
	-- the small-angle error (soft on the skids, where the ground holds it)
	local ca, sa = cos(self.heliYaw), sin(self.heliYaw)
	local cb, sb = cos(pitchT), sin(pitchT)
	local cc, sc = cos(bankT), sin(bankT)
	local tRx, tRy, tRz = ca * cc + sa * sb * sc, cb * sc, -sa * cc + ca * sb * sc
	local tUx, tUy, tUz = -ca * sc + sa * sb * cc, cb * cc, sa * sc + ca * sb * cc
	local tLx, tLy, tLz = -sa * cb, sb, -ca * cb
	local ex = 0.5 * ((R.Y * tRz - R.Z * tRy) + (U.Y * tUz - U.Z * tUy) + (L.Y * tLz - L.Z * tLy))
	local ey = 0.5 * ((R.Z * tRx - R.X * tRz) + (U.Z * tUx - U.X * tUz) + (L.Z * tLx - L.X * tLz))
	local ez = 0.5 * ((R.X * tRy - R.Y * tRx) + (U.X * tUy - U.Y * tUx) + (L.X * tLy - L.Y * tLx))
	-- past 90 degrees off upright the small-angle error fades: right it about the shortest axis
	if U.Y < 0.2 then
		local kx, kz = -U.Z, U.X -- U × up, the axis that lifts the up vector back
		local km = sqrt(kx * kx + kz * kz)
		if km > 1e-4 then
			ex, ez = kx / km * 1.5, kz / km * 1.5
		end
	end
	local gain = if grounded then HELI_GROUND_ATTITUDE * rotor else 1
	local kpA, kdA = HELI_KP * gain, HELI_KD * max(gain, if grounded then 0.3 else 1)
	local ax, ay, az = kpA * ex - kdA * av.X, kpA * ey - kdA * av.Y, kpA * ez - kdA * av.Z
	local aR = ax * R.X + ay * R.Y + az * R.Z
	local aU = ax * U.X + ay * U.Y + az * U.Z
	local aL = ax * L.X + ay * L.Y + az * L.Z
	local tRoll, tPitch, tYaw = aL * M * self.iRollPM, aR * M * self.iPitchPM, aU * M * self.iYawPM
	Tx += R.X * tPitch + U.X * tYaw + L.X * tRoll
	Ty += R.Y * tPitch + U.Y * tYaw + L.Y * tRoll
	Tz += R.Z * tPitch + U.Z * tYaw + L.Z * tRoll

	-- rotor thrust along the body's up (its horizontal pull boosted: HELI_HORIZ_GAIN along the
	-- heading, HELI_SIDE_PULL across it), quadratic
	-- drag that caps the level speed at maxSpeed with the nose at pitchMax, a little sideslip damping
	local uF, uS = U.X * hx + U.Z * hz, U.X * rx + U.Z * rz -- the tilt along the heading and across it
	local fF, fS = uF * thrust * HELI_HORIZ_GAIN, uS * thrust * HELI_SIDE_PULL
	local fx = hx * fF + rx * fS
	local fy = U.Y * thrust
	local fz = hz * fF + rz * fS
	if vh > 0.05 then
		local drag = kd * vh
		if vh > hp.maxSpeed * 1.02 then
			drag += mass * (vh - hp.maxSpeed) * 4 / vh
		end
		fx -= vxs * drag
		fz -= vzs * drag
	end
	if not grounded then
		local side = -vs * HELI_SIDE_DAMP * mass
		fx += rx * side
		fz += rz * side
		fy -= vys * HELI_VERT_DRAG * mass
		if self.edge < math.huge then
			fx = edgeAxis(self, cf.Position.X, vel.X, fx, mass)
			fz = edgeAxis(self, cf.Position.Z, vel.Z, fz, mass)
		end
	end
	Fx += fx * scale
	Fy += fy * scale
	Fz += fz * scale

	-- telemetry: the rotor is the "engine" (rpm idle..redline over its spool), the collective the
	-- throttle, so the voice beats with the rotor and swells as it pulls
	local eng = self.spec.engine
	tel.rpm = eng.idleRpm + rotor * (eng.redlineRpm - eng.idleRpm)
	self.we = tel.rpm * RPM_TO_RAD
	local fwdS = vel.X * L.X + vel.Y * L.Y + vel.Z * L.Z
	tel.speed = fwdS
	tel.kmh = vh / S * DISPLAY_SCALE
	tel.throttle = math.clamp(thrust / (hp.liftG * mass * G), 0, 1)
	tel.brake = brk
	tel.steer = steer
	tel.limiter = false
	tel.shiftLight = 0
	tel.tc = false
	tel.abs = false
	tel.grounded = contacts
	tel.flying = self.flying or airborne
	tel.rotor = rotor
	tel.altitude = shownAgl
	tel.lean = 0
	tel.pedal = tel.throttle
	tel.gear = 1
	tel.gForce = Vector3.new(0, 1, 0)
	if grounded and load > 0 then
		tel.gForce = Vector3.new(0, load / (mass * G), 0)
	end
	return Vector3.new(Fx, Fy, Fz), Vector3.new(Tx, Ty, Tz)
end

function Sim.step(self: Sim, dtIn: number, input: Input, body: Body, cast: Cast): (Vector3, Vector3)
	local dt = dtIn
	if not (dt > 0) then
		dt = 1 / 60
	elseif dt > MAX_HELD_DT then
		dt = MAX_HELD_DT
	end
	local dtSus = self.dtSus
	dtSus += (dt - dtSus) * min(1, dt / DT_SUS_TAU)
	self.dtSus = dtSus
	local dtCap = math.clamp(dtSus, MAX_DT, MAX_HELD_DT)
	if dt > dtCap then
		dt = dtCap
	end
	if self.spec.heli then
		return heliStep(self, dt, input, body, cast)
	end
	if self.flying then
		return flightStep(self, dt, input, body)
	end
	local tel = self.telemetry
	local wheels = self.wheels
	local nW = self.nWheels
	local cf = body.cframe
	local M = body.mass
	local mass = self.mass
	local invMass = self.invMass
	local scale = M / (mass * S)
	local R, U, L = cf.RightVector, cf.UpVector, cf.LookVector
	local rx, ry, rz = R.X, R.Y, R.Z
	local ux, uy, uz = U.X, U.Y, U.Z
	local lx, ly, lz = L.X, L.Y, L.Z
	local pos = cf.Position
	local com = body.com
	local cx, cy, cz = com.X, com.Y, com.Z
	local vel = body.velocity
	local vx, vy, vz = vel.X, vel.Y, vel.Z
	local av = body.angularVelocity
	local wx, wy, wz = av.X, av.Y, av.Z
	local fwd = vx * lx + vy * ly + vz * lz -- studs/s
	local vF = fwd * S
	local vLat = (vx * rx + vy * ry + vz * rz) * S
	local yawRate = wx * ux + wy * uy + wz * uz -- + = turning left

	-- inputs
	local throttle = num(input.throttle, 0, 1)
	local brakeIn = num(input.brake, 0, 1)
	local steerIn = num(input.steer, -1, 1)
	local hold = input.hold == true
	-- a bicycle has no handbrake and no gear lever: the rider's box always shifts itself
	local handbrake = input.handbrake == true and not self.bike
	local assists = self.assists
	-- a rider never spins the rear wheel out of a bend or locks it under braking: bikes keep
	-- traction control and ABS at every assist level
	local tcOn = assists ~= "Pro" or self.bike
	local absOn = tcOn and not hold
	local auto = self.bike or assists == "Full" or self.gearboxPref == "Auto"

	-- steering: speed-sensitive lock in Full/Standard (spec §7; Pro steers the raw lock, except on
	-- a bike), a grip cap in both (downforce and worn tyres included: Full holds the tyres just past
	-- their peak, Standard lets them run spec.steering.slack peak slips, more on the lower cars, so
	-- a kart slides a little and a GP-1 stays planted), counter-steer in Full, rate limited
	local speedFrac = if assists == "Pro" and not self.bike then 0 else math.clamp(abs(fwd) / self.vmax, 0, 1)
	local lock = self.lockRad * (1 - self.speedReduction * speedFrac)
	local target = steerIn * lock
	if assists ~= "Pro" and vF > 3 and not self.bike then
		-- the front wheels point the allowed slip past the way the front axle is actually moving
		-- (from the body's own motion, so no tyre lag: a cap fed from the lagged tyre slip fought
		-- the chassis and set up a yaw wobble). Full lock then always means the front tyres at their
		-- grip, however the car is balanced; the rear is held by the stability assist below
		local slack = if assists == "Full" then CAR_FULL_SLACK else self.steerSlack
		local dir = if steerIn >= 0 then 1 else -1
		local thetaF = atan((vLat - yawRate * self.frontArmM) / vF) -- right +
		local cap = max(dir * thetaF + self.ap * slack, math.rad(1))
		if cap < lock then
			-- a clamp, not a scale: a part-way stick still steers what it asks for
			target = math.clamp(target, -cap, cap)
		end
	end
	if assists == "Full" and vF > 3 then
		local excess = abs(self.rearSlip) - 0.8 * self.ap
		if excess > 0 then
			local cs = min(excess * 0.8, 0.35 * lock)
			target += if self.rearSlip > 0 then cs else -cs
		end
		-- counter-steer never turns the wheels past the mechanical lock
		target = math.clamp(target, -self.lockRad, self.lockRad)
	end
	if self.bike and vF > 1 then
		-- the rider's grip-limited lock (every assist level): the kinematic angle that uses the
		-- chosen share of the tyre friction at this speed, less under braking, eased off while the
		-- rear tyre runs past BIKE_REAR_SLIP of its peak slip, and held (eased back) while the front
		-- tyre runs past BIKE_FRONT_SLIP of its peak during a quick turn-in
		-- (a motorbike's winglets add their downforce to the grip; the bicycles have none, clA 0)
		local gDf = G + 0.5 * RHO * self.clA * vF * vF / self.mass
		local kGrip = self.wheelbaseM * self.bikeMu * gDf / (vF * vF)
		local k = kGrip * (1 - BIKE_LOCK_BRAKE * brakeIn)
		local capFast = atan(k * BIKE_LOCK_USE_FAST)
		local capSlow = atan(k * BIKE_LOCK_USE_SLOW)
		local wSlow = math.clamp((capFast - BIKE_LOCK_BLEND_FROM) / (BIKE_LOCK_BLEND_TO - BIKE_LOCK_BLEND_FROM), 0, 1)
		local cap = capFast + (capSlow - capFast) * wSlow + BIKE_LOCK_SLIP * self.ap
		-- the easing below never takes the bars under a degree, or under the angle that corners on
		-- half the grip where that is less (only at a motorbike's speeds: a bicycle's 1 degree
		-- stays under it to about 55 studs/s, past its top speed; at 130 studs/s 1 degree would
		-- ask a motorbike for three times its grip)
		local floor = min(math.rad(1), atan(BIKE_LOCK_FLOOR_USE * kGrip))
		local excess = abs(self.rearSlip) - BIKE_REAR_SLIP * self.ap
		if excess > 0 then
			-- eased from whichever binds, the grip lock or (slow, pedalling hard) the mechanical one
			cap = max(min(cap, lock) - excess * BIKE_REAR_SLIP_GAIN, floor)
		end
		local frontExcess = abs(self.frontSlip) - BIKE_FRONT_SLIP * self.ap
		if frontExcess > 0 then
			cap = min(cap, max(abs(self.steerAngle) - frontExcess * BIKE_FRONT_SLIP_GAIN, floor))
		end
		target = math.clamp(target, -cap, cap)
	end
	local maxStep = self.lockRad * 5 * dt
	local steerAngle = self.steerAngle + math.clamp(target - self.steerAngle, -maxStep, maxStep)
	self.steerAngle = steerAngle
	local cosd, sind = cos(steerAngle), sin(steerAngle)
	-- four-wheel steering: the rear wheels turn against the front ones at low speed (the turning
	-- circle of a much shorter car), straightening as the speed rises (VehicleSpecs.rearSteer)
	local rearSteer = self.rearSteer
	local rearAngle = if rearSteer then VehicleSpecs.rearSteer(self.spec, steerAngle, fwd) else 0
	-- tan of the kinematic steering: front angle less rear angle (the yaw-rate assists' reference)
	local tanSteer = math.tan(steerAngle) - math.tan(rearAngle)
	if rearSteer then
		-- every wheel of a four-wheel-steered car points round the one turning centre (true
		-- Ackermann): at full lock the circle is tighter than the track is wide, so parallel wheels
		-- would scrub and stall the car (VehicleSpecs.wheelSteer)
		local k = tanSteer / self.wheelbaseM * S -- 1/studs: the turning centre's curvature
		for i = 1, nW do
			local w = wheels[i]
			w.steerNow = if w.front then VehicleSpecs.wheelSteer(steerAngle, w.ox, k) else VehicleSpecs.wheelSteer(rearAngle, w.ox, k)
		end
	end

	-- gear selection
	local stopped = abs(vF) < 0.7
	if hold then
		if self.gear <= 0 then
			shiftTo(self, 1)
		end
		self.revTimer = 0
	elseif self.gear ~= -1 then
		if stopped and brakeIn > 0.2 and throttle < 0.05 and (auto or self.gear <= 1) then
			self.revTimer += dt
			if self.revTimer >= 0.3 then
				shiftTo(self, -1)
				self.revTimer = 0
			end
		else
			self.revTimer = 0
		end
	elseif stopped and throttle > 0.2 and brakeIn < 0.05 then
		shiftTo(self, 1)
	end
	local carrier0 = 0
	for i = 1, nW do
		local w = wheels[i]
		if w.driven then
			carrier0 += w.driveShare * w.omega
		end
	end
	local rpmIn = carrier0 * overallRatio(self, self.gear) * RAD_TO_RPM * (if self.gear == -1 then -1 else 1)
	if self.upGuard > 0 then
		self.upGuard -= dt
	end
	if self.downGuard > 0 then
		self.downGuard -= dt
	end
	if auto then
		if self.gear == 0 then
			-- neutral left over from the manual box (G or Full assists switched mid-drive): take
			-- the gear that suits the road speed, or the auto box would never leave N
			local n = self.nGears
			local g = 1
			local wRoad = abs(vF) / self.driveRadius * self.final * RAD_TO_RPM
			while g < n and wRoad * self.ratios[g] > self.upRpm * 0.92 do
				g += 1
			end
			shiftTo(self, g)
		end
		if self.gear >= 1 and self.shiftTimer <= 0 and not hold and not self.sliding then
			local n = self.nGears
			-- downshifts follow the road speed (or the engine when the wheels spin faster), so a
			-- momentary dip in wheel speed after an upshift (pitch, torque cut) never makes the box
			-- hunt; guards keep the box from undoing a shift it has just made
			local rpmRoad = abs(vF) / self.driveRadius * overallRatio(self, self.gear) * RAD_TO_RPM
			local rpmDown = max(rpmIn, rpmRoad)
			if rpmIn >= self.upRpm and self.gear < n and (self.upGuard <= 0 or rpmIn >= self.spec.engine.redlineRpm) then
				shiftTo(self, self.gear + 1)
				self.downGuard = self.shiftTime + 0.5
			elseif self.gear > 1 and self.downGuard <= 0 and rpmDown <= self.downRpm then
				local after = rpmDown * self.ratios[self.gear - 1] / self.ratios[self.gear]
				if after < self.upRpm * 0.92 then
					shiftTo(self, self.gear - 1)
					self.upGuard = self.shiftTime + 0.3
					self.downGuard = self.shiftTime + 0.08
				end
			end
		end
	else
		if input.shiftUp then
			if self.gear == -1 then
				shiftTo(self, 0)
			elseif self.gear < self.nGears then
				shiftTo(self, self.gear + 1)
			end
		elseif input.shiftDown then
			if self.gear > 1 then
				local after = rpmIn * self.ratios[self.gear - 1] / self.ratios[self.gear]
				if after < self.spec.engine.limiterRpm then
					shiftTo(self, self.gear - 1)
				end
			elseif self.gear == 1 then
				shiftTo(self, 0)
			elseif self.gear == 0 and stopped then
				shiftTo(self, -1)
			end
		end
	end
	local gear = self.gear
	local reverse = gear == -1
	local dir = if reverse then -1 else 1
	local Gr = overallRatio(self, gear)
	local drive = if reverse then brakeIn else throttle
	local brakePedal = if reverse then throttle else brakeIn
	local revPedal = throttle
	local declutch = hold or handbrake
	if hold then
		drive = 0
		brakePedal = 1
	end

	-- aero (SI)
	local vms2 = (vx * vx + vy * vy + vz * vz) * S * S
	local vmag = sqrt(vms2)
	local dragK = 0.5 * RHO * self.cdA * vmag -- N per (m/s)
	local df = 0
	if vF > 0 then
		df = 0.5 * RHO * self.clA * vF * vF
	end

	-- accumulators: world force (Roblox units) and torque about the CoM; specific force (SI)
	local Fx, Fy, Fz = 0, M * (body.worldGravity - G_STUDS), 0
	local Tx, Ty, Tz = 0, 0, 0
	local sfx, sfy, sfz = 0, 0, 0
	local nrx, nry, nrz = 0, 0, 0

	-- 1. wheels: cast, contact frame, suspension
	local grounded = 0
	for i = 1, nW do
		local w = wheels[i]
		local mount = cf:PointToWorldSpace(w.offsetV)
		local hit = cast(mount + U * w.castUp, U * -w.castLen, w.visRadius)
		local contact = false
		if hit then
			local n = hit.normal
			local nx, ny, nz = n.X, n.Y, n.Z
			local nu = nx * ux + ny * uy + nz * uz
			local off = w.castUp - hit.distance
			if nu > 0.45 and off >= -w.travel and off == off then
				contact = true
				grounded += 1
				if off > w.travel + CAST_MARGIN * w.visRadius then
					off = w.travel + CAST_MARGIN * w.visRadius
				end
				w.offset = off
				w.nx, w.ny, w.nz = nx, ny, nz
				nrx += nx
				nry += ny
				nrz += nz
				-- wheel centre relative to the CoM and the rate its offset changes (the cast runs
				-- along -up to the contact plane: the velocity into the plane over up's share of the
				-- normal). Along up alone, a car pitched nose down at speed read its forward speed
				-- as the wheels extending, and the damper took the load off the springs.
				local dcx = mount.X + ux * off - cx
				local dcy = mount.Y + uy * off - cy
				local dcz = mount.Z + uz * off - cz
				w.dcx, w.dcy, w.dcz = dcx, dcy, dcz
				local pvx = vx + (wy * dcz - wz * dcy)
				local pvy = vy + (wz * dcx - wx * dcz)
				local pvz = vz + (wx * dcy - wy * dcx)
				w.compRate = -(pvx * nx + pvy * ny + pvz * nz) / nu * S
				-- contact patch
				local p = hit.position
				local dpx, dpy, dpz = p.X - cx, p.Y - cy, p.Z - cz
				w.dpx, w.dpy, w.dpz = dpx, dpy, dpz
				-- tyre axes in the contact plane
				local hx, hy, hz = lx, ly, lz
				if rearSteer then
					local a = w.steerNow
					local ca, sa = cos(a), sin(a)
					hx = lx * ca + rx * sa
					hy = ly * ca + ry * sa
					hz = lz * ca + rz * sa
				elseif w.steers then
					hx = lx * cosd + rx * sind
					hy = ly * cosd + ry * sind
					hz = lz * cosd + rz * sind
				end
				local hn = hx * nx + hy * ny + hz * nz
				hx, hy, hz = hx - nx * hn, hy - ny * hn, hz - nz * hn
				local hl = sqrt(hx * hx + hy * hy + hz * hz)
				if hl < 1e-6 then
					hx, hy, hz, hl = lx, ly, lz, 1
				end
				hx, hy, hz = hx / hl, hy / hl, hz / hl
				local sx, sy, sz = hy * nz - hz * ny, hz * nx - hx * nz, hx * ny - hy * nx
				w.fwx, w.fwy, w.fwz = hx, hy, hz
				w.swx, w.swy, w.swz = sx, sy, sz
				local ppx = vx + (wy * dpz - wz * dpy)
				local ppy = vy + (wz * dpx - wx * dpz)
				local ppz = vz + (wx * dpy - wy * dpx)
				w.vx0 = (ppx * hx + ppy * hy + ppz * hz) * S
				w.vy0 = (ppx * sx + ppy * sy + ppz * sz) * S
				-- how the planar body prediction (dvR, dvL, dYaw) moves this patch
				local ucx = (uy * dpz - uz * dpy) * S
				local ucy = (uz * dpx - ux * dpz) * S
				local ucz = (ux * dpy - uy * dpx) * S
				w.aR = hx * rx + hy * ry + hz * rz
				w.aL = hx * lx + hy * ly + hz * lz
				w.aW = ucx * hx + ucy * hy + ucz * hz
				w.bR = sx * rx + sy * ry + sz * rz
				w.bL = sx * lx + sy * ly + sz * lz
				w.bW = ucx * sx + ucy * sy + ucz * sz
				-- surface
				local mat = hit.material
				local grip: number = hit.grip or (if mat then SURFACE_GRIP[mat] or DEFAULT_GRIP else 1)
				local dragMul: number = hit.drag or (if mat then SURFACE_DRAG[mat] or 1 else 1)
				w.rr = self.spec.tyre.rolling * dragMul + OFFROAD * max(0, dragMul - 1)
				w.d = grip -- grip multiplier for now; becomes mu*Fz below
				w.tele.surface = mat
				w.tele.position = p
			end
		end
		w.contact = contact
		if not contact then
			w.refLive = false
			w.landing = false
			w.fz = 0
			w.d = 0
			w.dx = 0
			w.offset += (-w.travel - w.offset) * min(1, dt * 12)
			w.tele.surface = nil
			w.tele.position = nil
		end
	end

	-- suspension forces (SI) with preload, predictive damping and a frame-rate stability cap
	local dt2 = dt * dt
	local dtSlow = self.dtSlow
	if dtSlow <= 0 then
		dtSlow = dt
	else
		dtSlow += (dt - dtSlow) * min(1, dt / DT_SLOW_TAU)
	end
	self.dtSlow = dtSlow
	local dtSlow2 = dtSlow * dtSlow
	local bikeEarly = self.bike
	for i = 1, nW do
		local w = wheels[i]
		if w.contact then
			local x = w.offset * S
			local xd = w.compRate
			local k = w.k
			local karb = 0
			local partner = if w.partner > 0 then wheels[w.partner] else nil
			if partner and partner.contact then
				karb = w.kArb
			end
			local xb = w.travel * BUMP_START * S
			local bumpF, bumpK = 0, 0
			if x > xb then
				local e = x - xb
				bumpF = w.kBump * e * e
				bumpK = 2 * w.kBump * e
				if xd < 0 then
					-- extending out of the stop: it gives back little of what it took
					bumpF *= math.clamp(1 + xd / BUMP_FADE, BUMP_RETURN, 1)
				end
			end
			local kTot = k + bumpK + 2 * karb
			local sK = 1
			local kLim = STAB_K * w.mStab / dt2
			if kTot > kLim then
				sK = kLim / kTot
			end
			local sKs = 1 -- the cap at the slow frame time (never looser than now's: dtSlow <= dt in a hitch)
			local kLimS = STAB_K * w.mStab / dtSlow2
			if kTot > kLimS then
				sKs = kLimS / kTot
			end
			if sKs < sK then
				sKs = sK
			end
			local cMax = STAB_C * w.mStab / dt - sK * kTot * dt * 0.5
			local c = w.c
			if c > cMax then
				c = max(cMax, 0)
			end
			local held = w.refLive -- in contact last frame too
			if not held then
				w.xRef = x
				w.refLive = true
			end
			local xRef = w.xRef
			-- sKs * k * xRef + sK * k * (x - xRef): the static support at the slow frame time's cap,
			-- the swing about it at this frame's. The downforce the cap leaves the spring short of
			-- is fed straight in, like the preload: at a lasting low frame rate (sKs = sK, far
			-- under 1 once the bump stop's stiffness counts) the downforce sank a Grand Prix car
			-- through its travel onto its chassis box, and it scraped along the road at 15-24 fps.
			-- The swing about the ride height stays capped, so this costs no stability.
			local spring = w.fz0 + (1 - sKs) * df * w.aeroShare + (sKs - sK) * k * xRef + sK * (k * x + bumpF + (k + bumpK) * xd * dt * 0.5)
			w.xRef = xRef + (x - xRef) * min(1, dt / XREF_TAU)
			if partner and partner.contact then
				local px = partner.offset * S
				spring += sK * karb * ((x - px) + (xd - partner.compRate) * dt * 0.5)
			end
			-- the cap holds the spring (and bump stop) part only, then the damper acts on top: capped
			-- after the damper, a wheel deep in the stop pushed at the cap all the way back out
			-- with no damping and a hard landing bounced straight back up
			local fCap = 12 * w.fz0
			if spring > fCap then
				spring = fCap
			end
			local f = spring + c * xd
			if f < 0 then
				f = 0
			elseif f > fCap then
				f = fCap
			end
			-- on the hard stop: past the travel since the last frame, or passing it within this one
			-- even at the force cap (11 g on the corner)
			local xHard = w.travel * S
			if x > xHard then
				if not held or w.xPrev <= xb then
					w.landing = true
				end
			else
				w.landing = x + (xd - 11 * G * dt) * dt > xHard
			end
			w.xPrev = x
			if w.landing then
				-- (fz0 / G: the corner's mass; a closing speed counts as stopped by the chassis)
				local fHard = w.fz0 + df * w.aeroShare + w.fz0 / G * (LAND_RETURN + min(xd, 0)) / dt
				if f > fHard then
					f = max(fHard, 0)
				end
			end
			w.fz = f
		end
	end
	-- kart chassis jacking: steering lock twists the stiff frame (caster), unloading the inside
	-- rear wheel so the solid axle can turn; the load moves diagonally (no net roll or pitch)
	if self.kartJack and grounded == nW and nW == 4 then
		local jack = abs(steerAngle) / KART_JACK_ANGLE
		if jack > 1 then
			jack = 1
		end
		jack *= KART_JACK
		if jack > 0.001 then
			local right = steerAngle > 0 -- right turn: the inside is +X
			local dF = 0
			for i = 1, nW do
				local w = wheels[i]
				if not w.front and (w.ox > 0) == right then
					dF = jack * w.fz
				end
			end
			for i = 1, nW do
				local w = wheels[i]
				if w.front and (w.ox > 0) ~= right then
					dF = min(dF, w.fz) -- the outside front gives up the same load
				end
			end
			for i = 1, nW do
				local w = wheels[i]
				local inner = (w.ox > 0) == right
				if w.front == inner then
					w.fz += dF
				else
					w.fz -= dF
				end
			end
		end
	end
	for i = 1, nW do
		local w = wheels[i]
		if w.contact then
			local f = w.fz
			-- tyre peak force with load sensitivity and surface grip
			local ratio = math.clamp(f / w.fz0, 0.1, 6)
			local d = self.mu * self.gripScale * w.d * ratio ^ -self.ls * f
			w.d = (if w.front then d else d * self.rearMu) * self.latAssist
			w.dx = d * self.longGrip
			-- the tyre's normal load acts along the contact normal, at the wheel centre (so a
			-- pitched or rolled chassis does not push itself sideways on flat ground)
			local nx, ny, nz = w.nx, w.ny, w.nz
			local Fr = f * scale
			local fux, fuy, fuz = nx * Fr, ny * Fr, nz * Fr
			Fx += fux
			Fy += fuy
			Fz += fuz
			local tx = w.dcy * fuz - w.dcz * fuy
			local ty = w.dcz * fux - w.dcx * fuz
			local tz = w.dcx * fuy - w.dcy * fux
			if bikeEarly then
				-- single track: the roll stabiliser alone decides the roll attitude
				local tl = tx * lx + ty * ly + tz * lz
				tx, ty, tz = tx - tl * lx, ty - tl * ly, tz - tl * lz
			end
			Tx += tx
			Ty += ty
			Tz += tz
			sfx += nx * f
			sfy += ny * f
			sfz += nz * f
		end
	end
	if self.bike then
		-- friction coefficient the tyres offer this frame, for the rider's lock and balance
		local dSum, fSum = 0, 0
		for i = 1, nW do
			local w = wheels[i]
			if w.contact then
				dSum += w.d
				fSum += w.fz
			end
		end
		if fSum > 0 then
			self.bikeMu = dSum / fSum
		end
	end

	-- brake torques this frame
	local tbTotal = brakePedal * self.brakeTorque
	local bikeBrake = self.bike and absOn
	if bikeBrake and tbTotal > 0 then
		-- the rider's brakes: no more braking force than leaves the rear tyre the load it needs to
		-- hold the bend at this yaw rate (in a straight line that is the full brake torque, within
		-- 1 % for both bikes)
		-- (downforce adds to the rear tyre's load: none on the bicycles, clA 0)
		local room = G + 0.5 * RHO * self.clA * vF * vF / self.mass - abs(yawRate * vF) / (BIKE_BRAKE_RHO * self.bikeMu)
		local cap = if room > 0 then self.bikeBrakeK * room * self.driveRadius else 0
		if tbTotal > cap then
			tbTotal = cap
		end
	end
	for i = 1, nW do
		local w = wheels[i]
		local tb = tbTotal * w.brakeShare
		if hold then
			tb = self.brakeTorque * 0.5
		elseif handbrake and w.hbShare > 0 then
			tb = max(tb, self.handbrakeTorque * w.hbShare)
		elseif bikeBrake then
			-- and each tyre brakes only on what its cornering force leaves (friction ellipse); an
			-- unloaded or airborne wheel is not braked, so it never lands locked
			local cap = 0
			if w.contact and w.d > 0 then
				local u = abs(w.fy) / w.d
				cap = BIKE_BRAKE_RHO * w.dx * w.radius * sqrt(max(0, 1 - u * u))
			end
			if tb > cap then
				tb = cap
			end
		end
		w.tb = tb
		w.fxAcc = 0
		w.fyAcc = 0
	end

	-- external accelerations along the chassis right/look axes for the body prediction (m/s²)
	-- gravity enters through its component in the ground plane (the normal loads carry the rest)
	local gpx, gpy, gpz = 0, -G, 0
	if grounded > 0 then
		local nl = sqrt(nrx * nrx + nry * nry + nrz * nrz)
		local nx, ny, nz = nrx / nl, nry / nl, nrz / nl
		gpx, gpy, gpz = G * ny * nx, G * ny * ny - G, G * ny * nz
	end
	local extR = gpx * rx + gpy * ry + gpz * rz - dragK * vLat * invMass
	local extL = gpx * lx + gpy * ly + gpz * lz - dragK * vF * invMass

	-- 2. substeps: drivetrain, tyres, wheel spin, planar body prediction
	local nSub = math.clamp(math.ceil(dt / SUB_H), MIN_SUB, MAX_SUB)
	local h = dt / nSub
	local dvR, dvL, dW = 0, 0, 0
	local invIyaw = 1 / self.iYaw
	for i = 1, nW do
		local w = wheels[i]
		-- inverse effective mass of the planar body seen along this tyre's rolling direction
		w.invMx = (w.aR * w.aR + w.aL * w.aL) * invMass + w.aW * w.aW * invIyaw
	end
	local lockedDiffEarly = self.lockedDiff
	-- traction control: the drive torque at the wheels is capped at what the driven tyres can
	-- take (feed-forward, so a launch never flares the wheels), scaled by tcMod, which a slip
	-- feedback loop trims to hold the driven tyres just under peak slip
	local tcMod = self.tcMod
	local tcSlip = self.kp * (if assists == "Full" then 0.95 else 1.05)
	-- bikes, and cars on Full or Standard: the drive slip is read as the combined slip, scaled so
	-- TC acts from BIKE_TC_RHO (cars CAR_TC_RHO: under where the tyre squeals, so the unloaded
	-- inside rear never spins up out of a bend)
	local bikeTc: number? = if self.bike then tcSlip / BIKE_TC_RHO elseif assists ~= "Pro" then tcSlip / CAR_TC_RHO else nil
	local tcCap = math.huge
	if tcOn then
		local capLocked, capOpen = 0, math.huge
		for i = 1, nW do
			local w = wheels[i]
			if w.driven and w.contact then
				local c = w.dx * w.radius
				if (self.bike or assists ~= "Pro") and w.d > 0 then
					-- friction ellipse: only what the cornering force leaves is there for drive
					-- (bikes, and cars on Full or Standard: cornering traction control)
					local u = abs(w.fy) / w.d
					c *= sqrt(max(0.1, 1 - u * u))
				end
				capLocked += c
				local cs = c / w.driveShare
				if cs < capOpen then
					capOpen = cs
				end
			end
		end
		if capLocked > 0 then
			tcCap = if lockedDiffEarly then capLocked else capOpen
		end
	end
	-- the drivetrain's own inertia has to be spun up too: allow for it at the current acceleration
	local aEst = self.gLong * G
	if aEst < 0 then
		aEst = 0
	end
	local inertiaAllow = 0
	local wheelieCap = math.huge
	if tcCap < math.huge or self.bike then
		local iw = 0
		for i = 1, nW do
			local w = wheels[i]
			if w.driven then
				iw += w.inertia / w.radius
			end
		end
		inertiaAllow = iw * aEst
		if self.bike then
			wheelieCap = mass * self.wheelieAccel * self.driveRadius + inertiaAllow
		end
	end
	local absSlip = self.kp * 1.15
	local absGain = 3 / self.kp
	local bcx, bcy = self.bcx, self.bcy
	local lutX, lutY, lutS = self.lutX, self.lutY, self.lutS
	local kp = self.kp
	local invKp, invAp = self.invKp, self.invAp
	local tcActive, absActive = false, false
	local lockedDiff = self.lockedDiff
	local eff = self.eff
	local rider = self.rider
	local speedMs = abs(vF)
	local riderPower = if rider then VehicleSpecs.riderPower(self.spec, speedMs) else 0
	for _ = 1, nSub do
		-- engine / clutch
		local carrier = 0
		for i = 1, nW do
			local w = wheels[i]
			if w.driven then
				carrier += w.driveShare * w.omega
			end
		end
		local wIn = carrier * Gr * dir
		local tClutch = 0
		local iEng = 0
		local shifting = self.shiftTimer > 0
		if shifting then
			self.shiftTimer -= h
		end
		local we = self.we
		if rider then
			if gear ~= 0 and not shifting and drive > 0 and not declutch then
				we = max(wIn, 0)
				local t = fullTorque(self, we)
				local pt = riderPower / max(we, 0.5)
				if pt < t then
					t = pt
				end
				tClutch = t * drive
				iEng = self.engInertia
				self.clutchLocked = true
			else
				we += (0 - we) * min(1, h * 4)
				self.clutchLocked = false
			end
		elseif gear == 0 or shifting or declutch or Gr == 0 then
			self.clutchLocked = false
			local tgt
			if shifting then
				tgt = max(wIn, self.idleW)
			else
				tgt = self.idleW + revPedal * (self.limW * 0.985 - self.idleW)
			end
			we += (tgt - we) * min(1, h * self.revRate)
		else
			if self.clutchLocked and wIn < self.idleW * 0.92 then
				self.clutchLocked = false
			end
			if not self.clutchLocked then
				local tgt = self.idleW + drive * (self.launchW - self.idleW)
				if drive <= 0.02 and wIn > tgt then
					-- off the throttle in gear (after a downshift under braking): the engine
					-- follows the road speed instead of dropping to idle at speed
					tgt = wIn
				end
				we += (tgt - we) * min(1, h * self.revRate)
				if drive > 0.02 then
					if wIn >= we then
						self.clutchLocked = true
					else
						tClutch = max(0, engineTorque(self, we, drive))
					end
				elseif brakePedal < 0.05 and wIn >= self.idleW then
					-- coasting in gear above idle: the clutch bites again (engine braking)
					self.clutchLocked = true
				end
			end
			if self.clutchLocked then
				we = wIn
				tClutch = engineTorque(self, we, drive)
				iEng = self.engInertia
			end
		end
		-- rev limiter (hard cut with hysteresis; the torque curve already fades to zero)
		if we >= self.limW then
			self.limiterCut = true
			if not self.clutchLocked then
				we = self.limW
			end
		elseif self.limiterCut and we < self.limW * 0.97 then
			self.limiterCut = false
		end
		self.we = we
		local tOut = tClutch * Gr * dir
		if tClutch > 0 then
			tOut *= eff
			local spinUp = iEng * Gr * Gr * aEst / self.driveRadius
			local cap = tcCap * tcMod + inertiaAllow + spinUp
			if tOut > cap then
				tOut = cap
				tcActive = true
			elseif tOut < -cap then
				tOut = -cap
				tcActive = true
			end
			if tOut > wheelieCap + spinUp then
				tOut = wheelieCap + spinUp
			end
		end
		local iRefl = iEng * Gr * Gr

		-- tyre forces from the predicted patch velocities
		local maxDriveSlip = 0
		for i = 1, nW do
			local w = wheels[i]
			if w.contact then
				local vxp = w.vx0 + w.aR * dvR + w.aL * dvL + w.aW * dW
				local vyp = w.vy0 + w.bR * dvR + w.bL * dvL + w.bW * dW
				local r = w.radius
				local avx = abs(vxp)
				local vden = if avx > V_LO then avx else V_LO
				local kappa = (w.omega * r - vxp) / vden
				local alphaKin = atan(vyp / vden)
				local vrel = sqrt(vxp * vxp + vyp * vyp)
				if vrel < V_RELAX then
					vrel = V_RELAX
				end
				local rk = h * vrel * w.invRelax
				if rk > 1 then
					rk = 1
				end
				local alpha = w.alpha + (alphaKin - w.alpha) * rk
				w.alpha = alpha
				-- combined slip: normalised slip vector (friction circle in slip space), lateral
				-- peak d, longitudinal peak dx (friction ellipse)
				local d, dx = w.d, w.dx
				local nx = kappa * invKp
				local ny = alpha * invAp
				local rho = sqrt(nx * nx + ny * ny)
				local fx, fy, dfdk
				if rho < 1e-5 then
					fx = dx * bcx * kappa
					fy = -d * bcy * alpha
					dfdk = dx * bcx
				else
					local mx, my, ms
					local fi = rho * LUT_INV
					if fi < LUT_N then
						local i0 = floor(fi)
						local f = fi - i0
						local a = i0 + 1
						local x0, y0, s0 = lutX[a], lutY[a], lutS[a]
						mx = x0 + (lutX[a + 1] - x0) * f
						my = y0 + (lutY[a + 1] - y0) * f
						ms = s0 + (lutS[a + 1] - s0) * f
					else
						mx, my, ms = lutX[LUT_N + 1], lutY[LUT_N + 1], 0
					end
					fx = dx * mx * nx / rho
					fy = -d * my * ny / rho
					local c2 = nx * nx / (rho * rho)
					dfdk = dx * (ms * c2 + mx / (rho * kp) * (1 - c2))
					if dfdk < 0 then
						dfdk = 0
					end
				end
				w.fx = fx
				w.fy = fy
				w.fxN = fx
				w.cx = dfdk / vden
				w.kappa = kappa
				w.rho = rho
				if w.driven then
					local s = kappa * dir
					if bikeTc and s > 0 then
						-- bikes: the combined slip (cornering included) is what the rider feels
						s = rho * bikeTc
					end
					if s > maxDriveSlip then
						maxDriveSlip = s
					end
				end
				-- ABS
				if absOn and w.tb > 0 then
					local s = if vxp >= 0 then -kappa else kappa
					if self.bike then
						-- bikes: braking never takes the grip a lean needs (combined slip)
						s = max(s, rho * absSlip / BIKE_ABS_RHO)
					end
					local want = 1
					if s > absSlip then
						want = max(0.05, 1 - (s - absSlip) * absGain)
					end
					local rate = if want < w.absMod then 50 else 14
					w.absMod += (want - w.absMod) * min(1, h * rate)
					if w.absMod < 0.97 then
						absActive = true
					end
				else
					w.absMod = 1
				end
			else
				w.fx = 0
				w.fy = 0
				w.fxN = 0
				w.cx = 0
				w.kappa = 0
				w.rho = 0
				w.absMod = 1
			end
		end
		-- traction control
		if tcOn and drive > 0 and maxDriveSlip > tcSlip then
			local e = (maxDriveSlip - tcSlip) * invKp
			tcMod -= h * 6 * (if e > 2 then 2 else e)
			if tcMod < 0.25 then
				tcMod = 0.25
			end
		elseif tcMod < 1 then
			tcMod += h * 3
			if tcMod > 1 then
				tcMod = 1
			end
		end

		-- planar body accelerations from this substep's forces (rotating chassis frame)
		local sumR, sumL, sumM = 0, 0, 0
		for i = 1, nW do
			local w = wheels[i]
			if w.contact then
				local fx, fy = w.fx, w.fy
				sumR += fx * w.aR + fy * w.bR
				sumL += fx * w.aL + fy * w.bL
				sumM += fx * w.aW + fy * w.bW
			end
		end
		local yr = yawRate + dW
		local uF = vF + dvL
		local uR = vLat + dvR
		local qR = sumR * invMass + extR + yr * uF
		local qL = sumL * invMass + extL - yr * uR
		local qW = sumM * invIyaw

		-- wheel spin, implicit in the tyre's longitudinal stiffness AND in the patch's own motion:
		-- the slip-velocity change over the substep is x = r·dω - dv, where the patch moves by
		-- dv = h·ax (all current forces) + h·invMx·(F_new - F) (this tyre's own force change).
		-- With F_new = F + C'·x this gives x = (r·dω - h·ax) / (1 + h·invMx·C').
		if lockedDiff then
			local tSum, iSum, kSum, bSum = tOut, iRefl, 0, 0
			local om, nd = 0, 0
			for i = 1, nW do
				local w = wheels[i]
				if w.driven then
					local r = w.radius
					local rrT = w.rr * w.fz * r * math.clamp(w.omega * r / 0.3, -1, 1)
					tSum -= w.fx * r + rrT
					iSum += w.inertia
					bSum += w.tb * w.absMod
					om += w.omega
					nd += 1
					if w.contact then
						local ck = w.cx
						local bb = h * (w.aR * qR + w.aL * qL + w.aW * qW)
						local cc = 1 + h * w.invMx * ck
						tSum += r * ck * bb / cc
						kSum += r * r * ck / cc
					end
				end
			end
			if nd > 0 then
				om /= nd
				local denom = iSum + h * kSum
				local om1 = om + h * tSum / denom
				local dw = h * bSum / denom
				if om1 > dw then
					om1 -= dw
				elseif om1 < -dw then
					om1 += dw
				else
					om1 = 0
				end
				for i = 1, nW do
					local w = wheels[i]
					if w.driven then
						if w.contact then
							local ck = w.cx
							local bb = h * (w.aR * qR + w.aL * qL + w.aW * qW)
							local cc = 1 + h * w.invMx * ck
							local fxN = w.fx + ck * (w.radius * (om1 - w.omega) - bb) / cc
							local d = w.dx
							w.fxN = if fxN > d then d elseif fxN < -d then -d else fxN
						end
						w.omega = om1
					end
				end
			end
		end
		for i = 1, nW do
			local w = wheels[i]
			if not (lockedDiff and w.driven) then
				local r = w.radius
				local rrT = w.rr * w.fz * r * math.clamp(w.omega * r / 0.3, -1, 1)
				local t = -w.fx * r - rrT
				local inertia = w.inertia
				if w.driven then
					t += tOut * w.driveShare
					inertia += iRefl * w.driveShare
				end
				local ck = w.cx
				local bb, cc, kk = 0, 1, 0
				if w.contact then
					bb = h * (w.aR * qR + w.aL * qL + w.aW * qW)
					cc = 1 + h * w.invMx * ck
					t += r * ck * bb / cc
					kk = r * r * ck / cc
				end
				local denom = inertia + h * kk
				local om0 = w.omega
				local om = om0 + h * t / denom
				local tb = w.tb * w.absMod
				if tb > 0 then
					local dw = h * tb / denom
					if om > dw then
						om -= dw
					elseif om < -dw then
						om += dw
					else
						om = 0
					end
				end
				w.omega = om
				if w.contact then
					local fxN = w.fx + ck * (r * (om - om0) - bb) / cc
					local d = w.dx
					w.fxN = if fxN > d then d elseif fxN < -d then -d else fxN
				end
			end
		end

		-- integrate the planar body prediction with the implicit longitudinal forces
		sumR, sumL, sumM = 0, 0, 0
		for i = 1, nW do
			local w = wheels[i]
			if w.contact then
				local fx, fy = w.fxN, w.fy
				sumR += fx * w.aR + fy * w.bR
				sumL += fx * w.aL + fy * w.bL
				sumM += fx * w.aW + fy * w.bW
				w.fxAcc += fx
				w.fyAcc += fy
			end
		end
		dvR += h * (sumR * invMass + extR + yr * uF)
		dvL += h * (sumL * invMass + extL - yr * uR)
		dW += h * sumM * invIyaw
	end
	self.tcMod = tcMod

	-- 3. apply averaged tyre forces at the contact patches
	local invN = 1 / nSub
	local bike = self.bike
	local maxSlipDriven, rearSlipSum, rearN = 0, 0, 0
	local frontSlipSum, frontN = 0, 0
	for i = 1, nW do
		local w = wheels[i]
		local t = w.tele
		if w.contact then
			local fxA, fyA = w.fxAcc * invN, w.fyAcc * invN
			local lonx, lony, lonz = w.fwx * fxA, w.fwy * fxA, w.fwz * fxA
			local latx, laty, latz = w.swx * fyA, w.swy * fyA, w.swz * fyA
			sfx += lonx + latx
			sfy += lony + laty
			sfz += lonz + latz
			local s = scale
			lonx, lony, lonz = lonx * s, lony * s, lonz * s
			latx, laty, latz = latx * s, laty * s, latz * s
			Fx += lonx + latx
			Fy += lony + laty
			Fz += lonz + latz
			local dpx, dpy, dpz = w.dpx, w.dpy, w.dpz
			if bike then
				-- single track: only the part of the tyre force along the chassis acts at the
				-- patch (braking/drive pitch); everything sideways, including the side component
				-- of a steered front tyre's braking force, acts at CoM height, so the tyres never
				-- roll the chassis (the roll stabiliser alone holds it upright)
				-- (the rider's weight shift cancels part of that pitch: RIDER_BRAKE_PITCH of the
				-- braking tyre force reaches the tyres while braking, RIDER_DRIVE_PITCH otherwise, and
				-- RIDER_DRIVE_PITCH of a steered front tyre's drag, so the drag of a full-lock turn
				-- never unloads the rear)
				local flo = lonx * lx + lony * ly + lonz * lz
				local fla = latx * lx + laty * ly + latz * lz
				local fl = flo + fla
				local alx, aly, alz = lx * fl, ly * fl, lz * fl
				local fp = flo * (if brakeIn > 0.05 then RIDER_BRAKE_PITCH else RIDER_DRIVE_PITCH) + fla * RIDER_DRIVE_PITCH
				Tx += (dpy * lz - dpz * ly) * fp
				Ty += (dpz * lx - dpx * lz) * fp
				Tz += (dpx * ly - dpy * lx) * fp
				latx, laty, latz = lonx + latx - alx, lony + laty - aly, lonz + latz - alz
				local du = dpx * ux + dpy * uy + dpz * uz
				dpx, dpy, dpz = dpx - ux * du, dpy - uy * du, dpz - uz * du
			else
				Tx += dpy * lonz - dpz * lony
				Ty += dpz * lonx - dpx * lonz
				Tz += dpx * lony - dpy * lonx
			end
			Tx += dpy * latz - dpz * laty
			Ty += dpz * latx - dpx * latz
			Tz += dpx * laty - dpy * latx
			-- telemetry
			local slipA = w.alpha
			if not w.front then
				rearSlipSum += slipA
				rearN += 1
			else
				frontSlipSum += slipA
				frontN += 1
			end
			if w.driven then
				maxSlipDriven = max(maxSlipDriven, abs(w.kappa))
			end
			t.contact = true
			t.load = w.fz
			t.slipRatio = w.kappa
			t.slipAngle = slipA
			-- a nearly unloaded tyre scrubbing (a kart's jacked inside rear on its solid axle) makes
			-- no squeal or marks: the skid fades out under 40 % of the tyre's static load
			-- a kart's solid axle scrubs the inside rear through every bend: only its cornering
			-- slip squeals and marks
			local rhoFx = if self.lockedDiff and w.driven then abs(slipA) * self.invAp else w.rho
			local skid = (rhoFx - 0.9) / 0.8 * min(1, w.fz / (0.4 * w.fz0))
			t.skid = if skid <= 0 then 0 elseif skid >= 1 then 1 else skid
		else
			t.contact = false
			t.load = 0
			t.slipRatio = 0
			t.slipAngle = 0
			t.skid = 0
			w.alpha *= max(0, 1 - dt * 10)
		end
		t.offset = w.offset
		t.compression = math.clamp(w.offset / w.travel, -1, 1)
		local spin = w.omega * w.radius / w.visRadiusM
		t.spin = spin
		w.angle = (w.angle - spin * dt) % TAU
		t.angle = w.angle
		t.steer = if rearSteer then -w.steerNow elseif w.steers then -steerAngle else 0
	end
	self.rearSlip = if rearN > 0 then rearSlipSum / rearN else 0
	self.frontSlip = if frontN > 0 then frontSlipSum / frontN else 0
	self.sliding = speedMs > 4 and (maxSlipDriven > 0.3 or abs(self.rearSlip) > 0.25)

	-- 4. aero: drag at the CoM, downforce split front/rear at the axles
	if vmag > 0.01 then
		-- dragK = ½ρ·CdA·|v| (N per m/s), so F_SI = -dragK · v_ms = -dragK · v_studs · S
		local dfx, dfy, dfz = -dragK * vx * S, -dragK * vy * S, -dragK * vz * S
		sfx += dfx
		sfy += dfy
		sfz += dfz
		Fx += dfx * scale
		Fy += dfy * scale
		Fz += dfz * scale
	end
	if df > 0 then
		local bal = self.balance
		local px, py, pz = pos.X - cx, pos.Y - cy, pos.Z - cz
		for a = 1, 2 do
			local share = if a == 1 then bal else 1 - bal
			local ay = if a == 1 then self.frontAxleY else self.rearAxleY
			local az = if a == 1 then self.frontAxleZ else self.rearAxleZ
			-- chassis-local (0, ay, az): world = pos + U*ay - L*az
			local ddx = px + ux * ay - lx * az
			local ddy = py + uy * ay - ly * az
			local ddz = pz + uz * ay - lz * az
			local f = -df * share
			sfx += ux * f
			sfy += uy * f
			sfz += uz * f
			local fr = f * scale
			local ffx, ffy, ffz = ux * fr, uy * fr, uz * fr
			Fx += ffx
			Fy += ffy
			Fz += ffz
			Tx += ddy * ffz - ddz * ffy
			Ty += ddz * ffx - ddx * ffz
			Tz += ddx * ffy - ddy * ffx
		end
	end

	-- 5. stability assist: yaw-rate damping toward the kinematic yaw rate. Bikes have it at every
	-- level as the rider's balance (firmer, up to the tyres' friction); cars only in Full.
	if bike and grounded >= 2 and vF > 1 then
		local rk = -vF * tanSteer / self.wheelbaseM
		local rmax = BIKE_YAW_GRIP * self.bikeMu * (G + 0.5 * RHO * self.clA * vF * vF / self.mass) / vF
		rk = math.clamp(rk, -rmax, rmax)
		local alphaCmd = math.clamp((rk - yawRate) * BIKE_YAW_GAIN, -BIKE_YAW_ACCEL, BIKE_YAW_ACCEL)
		local tq = alphaCmd * M * self.iYawPM
		Tx += ux * tq
		Ty += uy * tq
		Tz += uz * tq
	elseif assists == "Full" and grounded >= 2 and vF > 4 and not bike then
		local rk = -vF * tanSteer / self.wheelbaseM
		local rmax = 0.85 * latGrip(self, vF) / vF
		rk = math.clamp(rk, -rmax, rmax)
		local alphaCmd = math.clamp((rk - yawRate) * 3, -4, 4)
		local tq = alphaCmd * M * self.iYawPM
		Tx += ux * tq
		Ty += uy * tq
		Tz += uz * tq
	elseif assists == "Standard" and grounded >= 2 and vF > 4 and not bike and not self.kartJack and not handbrake then
		-- stability control: only yaw past the kinematic rate (oversteer, a snap back after the
		-- wheel straightens) is damped, so the car turns as hard as its tyres let it but the rear
		-- never swings it round. Karts go without (their solid axle slides a little, and the
		-- lower cars' larger slack lets them run wide a little)
		local rk = -vF * tanSteer / self.wheelbaseM
		local rmax = latGrip(self, vF) / vF
		rk = math.clamp(rk, -rmax, rmax)
		local over = yawRate - rk
		if over * yawRate > 0 and abs(yawRate) > abs(rk) then
			local alphaCmd = math.clamp(-over * CAR_STD_YAW_GAIN, -CAR_STD_YAW_ACCEL, CAR_STD_YAW_ACCEL)
			local tq = alphaCmd * M * self.iYawPM
			Tx += ux * tq
			Ty += uy * tq
			Tz += uz * tq
		end
	end

	-- 6. bike roll stabiliser: hold the chassis upright about its forward axis
	if bike then
		local nx, ny, nz = 0, 1, 0
		if grounded > 0 then
			local nl = sqrt(nrx * nrx + nry * nry + nrz * nrz)
			nx, ny, nz = nrx / nl, nry / nl, nrz / nl
		end
		local ex = uy * nz - uz * ny
		local ey = uz * nx - ux * nz
		local ez = ux * ny - uy * nx
		local eRoll = ex * lx + ey * ly + ez * lz
		local rollRate = wx * lx + wy * ly + wz * lz
		-- implicit ("stable") PD, evaluated against the end-of-frame state: the torque is held for
		-- the whole frame and the chassis' real roll inertia is only estimated (VehicleService's
		-- narrow bike chassis has ~1/3 of it), so the explicit form flips a bike at 20 fps
		local kpR, kdR = ROLL_KP, ROLL_KD
		local alphaCmd = (kpR * eRoll - (kdR + kpR * dt) * rollRate) / (1 + kdR * dt + kpR * dt * dt)
		local tq = alphaCmd * M * self.iRollPM
		Tx += lx * tq
		Ty += ly * tq
		Tz += lz * tq
	end

	-- NaN guard: never hand the engine a NaN
	if Fx ~= Fx or Fy ~= Fy or Fz ~= Fz or Tx ~= Tx or Ty ~= Ty or Tz ~= Tz then
		for i = 1, nW do
			local w = wheels[i]
			w.omega, w.alpha, w.absMod = 0, 0, 1
		end
		self.we = self.idleW
		self.tcMod = 1
		Fx, Fy, Fz = 0, M * (body.worldGravity - G_STUDS), 0
		Tx, Ty, Tz = 0, 0, 0
		sfx, sfy, sfz = 0, mass * G, 0
	end

	-- 7. telemetry
	local rpm = self.we * RAD_TO_RPM
	if rider and not self.clutchLocked then
		rpm = self.we * RAD_TO_RPM
	end
	local fl = min(1, dt * 12)
	local gx = (sfx * rx + sfy * ry + sfz * rz) * invMass / G
	local gy = (sfx * ux + sfy * uy + sfz * uz) * invMass / G
	local gz = (sfx * lx + sfy * ly + sfz * lz) * invMass / G
	self.gLat += (gx - self.gLat) * fl
	self.gVert += (gy - self.gVert) * fl
	self.gLong += (gz - self.gLong) * fl
	if bike then
		local leanT = math.clamp(atan(self.gLat), -self.maxLean, self.maxLean)
		if grounded == 0 then
			leanT = self.lean
		end
		self.lean += (leanT - self.lean) * min(1, dt * 8)
	end
	local up = self.upRpm
	local idle = self.spec.engine.idleRpm
	local band = 0.3 * (up - idle)
	tel.rpm = rpm
	tel.gear = gear
	tel.speed = fwd
	tel.kmh = abs(fwd) * DISPLAY_SCALE
	tel.throttle = throttle
	tel.brake = brakeIn
	tel.pedal = if rider then (if self.clutchLocked then drive else 0) else throttle
	tel.steer = if self.lockRad > 0 then steerAngle / self.lockRad else 0
	tel.limiter = self.limiterCut or rpm >= (self.spec.engine.redlineRpm + self.spec.engine.limiterRpm) * 0.5
	tel.shiftLight = if band > 0 then math.clamp((rpm - (up - band)) / band, 0, 1) else 0
	tel.tc = tcActive
	tel.abs = absActive
	tel.grounded = grounded
	tel.flying = false
	tel.lean = self.lean
	tel.gForce = Vector3.new(self.gLat, self.gVert, self.gLong)

	return Vector3.new(Fx, Fy, Fz), Vector3.new(Tx, Ty, Tz)
end

return VehiclePhysics
