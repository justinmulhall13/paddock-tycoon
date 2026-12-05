--!strict
-- Visual and audio effects for every car under workspace.Vehicles (local and remote).
--
-- Wheels: Motor6D "Joint".Transform = suspension offset * (bike lean) * steer * spin, in the joint
--         frame of spec §5 (X = axle to the car's right, Y = up, Z = backwards). Conventions follow
--         VehiclePhysics telemetry: steer is a rotation about +Y (+ = toward the car's left) and
--         the rolling angle about +X decreases when rolling forward.
-- Bikes:  BodyJoint.Transform leans the body about the ground line under the chassis. The crank
--         (CrankJoint) turns with the rider's cadence and the pedals (PedalJoint) stay level; the
--         seated rider is posed procedurally (Shared/Vehicle/RiderRig: hips on the saddle, hands on
--         the grips, feet on the turning pedals) for every nearby bike, local or remote. A remote
--         rider's pedalling is inferred from the bike's acceleration against its coasting drag;
--         the local one comes from telemetry (cadence, pedal effort). Legs stop when coasting.
--         Every bike joint (wheels, body, crank, pedals and the rider) is written in PreSimulation,
--         after the Animator: upgraded avatar joints (AnimationConstraint) ignore a Transform
--         written in PreRender, and one pass keeps the rider, the body and the pedals on the same
--         lean and crank angle.
-- Local car: driven by VehiclePhysics telemetry. Remote cars: spin from forward speed, steer from
--         yaw rate, suspension from one cheap ray per wheel (nearby cars only).
-- Audio:  a small pool of engine "voices" assigned to the nearest cars within AUDIO_RANGE with
--         someone in them (a parked car, Parked attribute from VehicleService, is switched off),
--         and to the nearest AI rivals and plot AI drivers (GhostCars: client-only, their rpm from
--         the speed they are posed at). Each car's voice is its spec's sound profile
--         (Vehicle/EngineVoice): EngineLow and EngineHigh cross-faded by rpm plus an "edge" layer
--         (EngineHigh pitch-shifted an octave up or down), shaped per car by PlaybackSpeed curves, EqualizerSoundEffect, DistortionSoundEffect,
--         PitchShiftSoundEffect and TremoloSoundEffect (set when a voice is given to a car), with
--         the limiter stutter and the tyre squeal on top. Bikes have no
--         engine: a low tyre-roll / wind loop, the freewheel ratchet ticking while coasting and
--         soft chain ticks while pedalling.
-- FX:     pooled skid-mark Trails, tyre smoke / dust (ParticleEmitter:Emit by slip), landing
--         sparks, subtle upshift pops on GP cars, and flight thrusters + underglow for the
--         Aero-Formula.
-- Rotors: the Aero-Formula's wheels turn into ducted fans in flight (DESIGN "Aero-Formula
--         transform"). Following the model's Flying attribute, each wheel swings 90 degrees about
--         the car's length on a hinge at its inner top edge (outward and up, mirrored left and
--         right) over FOLD_TIME, lying flat beside the bodywork with its axle vertical. Past
--         FAN_SWAP of the fold the tyre, band, rim and lugs hide and the wheel's hidden fan parts
--         (BodyKit: duct, hub, blades) show, and the wheel spins about its now vertical axle as a
--         rotor, diagonal pairs turning opposite ways. Once the fold is nearly done a carbon arm
--         from the upright and a spindle into the fan hub show under each rotor (local parts
--         placed every frame, as the thrusters are). Landing plays it backwards.
-- Helicopter: the main rotor (RotorJoint, about the body's Y) and the tail rotor (TailRotorJoint,
--         about X) turn with the rotor speed: the local one's telemetry.rotor, a remote one's
--         spooled from its Flying attribute (or its skids off the ground) at the spec's spool
--         times. Past HELI_FADE_FROM the blades fade (LocalTransparencyModifier) into a faint disc
--         (one local Part per helicopter, made with it and placed every frame), so the blades never
--         strobe. No skid marks, smoke, sparks or thrusters; its voice (EngineVoice "TurbineRotor":
--         the rotor's chop over the turbine's whine) rises from silence as the rotor spools.
-- Every effect instance is created once (pools) and reused; nothing is created per frame.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Sounds = require(Shared.Config.Sounds)
local Teams = require(Shared.Config.Teams)
local Season = require(Shared.Config.Season)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local VehiclePhysics = require(Shared.Vehicle.VehiclePhysics)
local EngineVoice = require(Shared.Vehicle.EngineVoice)
local RiderRig = require(Shared.Vehicle.RiderRig)

-- the AI rivals and plot AI drivers (protected: a ghost failure never takes the car effects down)
type GhostSource = { forEach: (fn: (model: Model, root: BasePart, vehicleId: string, speed: number) -> ()) -> () }
local okGhosts, ghostModule = pcall(require, script.Parent:WaitForChild("GhostCars"))
local Ghosts: GhostSource? = if okGhosts and type(ghostModule) == "table" then ghostModule :: any else nil

local VehicleFX = {}

local S = VehicleSpecs.METERS_PER_STUD
local G_STUDS = VehicleSpecs.G / S -- real gravity in studs/s^2

local FULL_RANGE = 240 -- suspension rays, skids, smoke, sparks
local SPIN_RANGE = 650 -- beyond this remote wheels are left alone
local AUDIO_RANGE = 300
local MAX_VOICES = 6
local MAX_SKID_RIGS = 28
local SKID_LIFETIME = 6 -- Trail.Lifetime of a skid mark
local MAX_SPARK_RIGS = 3
local MAX_POP_RIGS = 3
local MAX_THRUSTERS = 4
local FOLD_TIME = 0.8 -- s for the Aero-Formula's wheels to swing flat (or back down)
local FAN_SWAP = 0.6 -- fold past which the tyre shows as its ducted fan
local ROTOR_SPIN = 14 -- rad/s of a hovering rotor (a full throttle adds ROTOR_SPIN_THROTTLE)
local ROTOR_SPIN_THROTTLE = 8
local ARM_SHOW = 0.95 -- eased fold past which the rotor arms show (earlier they'd cut the swinging wheel)
local HELI_SPIN = 26 -- rad/s of the main rotor at full speed, as drawn (the disc takes over)
local HELI_TAIL_SPIN = 64 -- the tail rotor's
local HELI_FADE_FROM, HELI_FADE_TO = 0.45, 0.85 -- rotor speed over which the blades fade into the disc
local HELI_BLADE_FADE = 0.8 -- the blades' LocalTransparencyModifier at full speed
local HELI_DISC_SEE = 0.82 -- the disc's transparency at full speed (1 = gone)
local HELI_DISC_R = 10 -- BodyKit HELI_ROTOR_R
local HELI_VOICE_FROM = 0.3 -- rotor speed by which the voice reaches its full level
local VOICE_PERIOD = 0.2
local SETUP_WAIT = 5 -- seconds a car still arriving (a first spawn after joining) gets to arrive whole
local SETUP_POLL = 0.1

local TEX_SMOKE = "rbxasset://textures/particles/smoke_main.dds"
local TEX_SPARK = "rbxasset://textures/particles/sparkles_main.dds"
local TEX_FIRE = "rbxasset://textures/particles/fire_main.dds"
local WIND_ID = "rbxasset://sounds/action_falling.ogg" -- built-in soft wind loop
-- built-in plastic footstep, played fast and cut to its first click: a freewheel / chain tick
local TICK_ID = "rbxasset://sounds/action_footsteps_plastic.mp3"
local TICK_LEN = 0.04
local TICK_MAX_RATE = 22 -- ticks per second (above this a Sound cannot retrigger cleanly)
local BIKE_COAST_SETTLE = 0.4 -- s of coasting before the cranks drift to level
-- built-in explosion sample, played fast and cut short (POP_LEN) it reads as an exhaust crack
local POP_FALLBACK = "rbxasset://sounds/impact_explosion_03.mp3"
local POP_LEN = 0.14
local POP_VOLUME = 0.3
-- Optional ids from Config/Sounds (TyreSqueal is set; Backfire falls back to POP_FALLBACK, Wind to WIND_ID).
local OPTIONAL = Sounds :: any
local SQUEAL_ID: string? = if type(OPTIONAL.TyreSqueal) == "string" then OPTIONAL.TyreSqueal else nil
local POP_ID: string = if type(OPTIONAL.Backfire) == "string" then OPTIONAL.Backfire else POP_FALLBACK
local WIND_SOUND: string = if type(OPTIONAL.Wind) == "string" then OPTIONAL.Wind else WIND_ID

-- surface classes for marks and smoke
local LOOSE: { [string]: string } = {
	Grass = "Grass",
	LeafyGrass = "Grass",
	Ground = "Dust",
	Sand = "Dust",
	Pebble = "Dust",
	Mud = "Dust",
	Salt = "Dust",
	Snow = "Snow",
	Limestone = "Dust",
	Sandstone = "Dust",
}
if Season.Christmas then
	-- the terrain's grass reads as snow (Config/Season): kick up snow, not green-brown grass
	LOOSE.Grass = "Snow"
	LOOSE.LeafyGrass = "Snow"
end

local SMOKE_COLOR: { [string]: ColorSequence } = {
	Tyre = ColorSequence.new(Color3.fromRGB(228, 228, 232), Color3.fromRGB(200, 200, 206)),
	Dust = ColorSequence.new(Color3.fromRGB(184, 158, 118), Color3.fromRGB(160, 140, 108)),
	Grass = ColorSequence.new(Color3.fromRGB(132, 122, 88), Color3.fromRGB(118, 112, 84)),
	Snow = ColorSequence.new(Color3.fromRGB(244, 247, 255), Color3.fromRGB(220, 228, 242)),
}
local TRAIL_COLOR: { [string]: ColorSequence } = {
	Tyre = ColorSequence.new(Color3.fromRGB(20, 20, 22)),
	Dust = ColorSequence.new(Color3.fromRGB(96, 78, 56)),
	Grass = ColorSequence.new(Color3.fromRGB(62, 66, 36)),
	Snow = ColorSequence.new(Color3.fromRGB(150, 160, 178)),
}

type SkidRig = {
	a0: Attachment,
	a1: Attachment,
	center: Attachment,
	trail: Trail,
	smoke: ParticleEmitter,
	class: string,
	freeAt: number, -- os.clock() when released (its marks fade over SKID_LIFETIME)
}

-- The effects on one engine layer (created once per voice, set by applyProfile).
type LayerFX = {
	eq: EqualizerSoundEffect,
	dist: DistortionSoundEffect,
	shift: PitchShiftSoundEffect,
	trem: TremoloSoundEffect?, -- the low and high layers only
}

type Voice = {
	anchor: Attachment,
	low: Sound,
	high: Sound,
	edge: Sound, -- EngineHigh again, pitch-shifted (EngineVoice edge layer)
	lowFX: LayerFX,
	highFX: LayerFX,
	edgeFX: LayerFX,
	profile: EngineVoice.Profile?, -- the profile the effects are set for
	squeal: Sound?,
	wind: Sound,
	tick: Sound, -- bikes: freewheel / chain ticks
	tickAcc: number,
	tickLeft: number,
	car: Car?,
}

type FlashRig = {
	anchor: Attachment,
	emitter: ParticleEmitter,
	light: PointLight?,
	sound: Sound?,
	timer: number,
	soundTimer: number, -- seconds left before the pop sound is faded out and stopped
}

type Thruster = {
	left: Attachment,
	right: Attachment,
	glow: Attachment,
	jetL: ParticleEmitter,
	jetR: ParticleEmitter,
	light: PointLight,
	car: Car?,
}

type Wheel = {
	name: string,
	joint: Motor6D?,
	offset: Vector3, -- chassis-local mount (wheel centre at rest)
	radius: number,
	width: number,
	steers: boolean,
	front: boolean,
	angle: number, -- rolling angle about the joint +X (decreases rolling forward)
	susp: number,
	steer: number, -- road-wheel angle about the joint +Y (+ = left)
	skid: number,
	contact: boolean,
	contactPos: Vector3,
	surface: string,
	rig: SkidRig?,
	rigIdle: number,
	smokeAcc: number,
	-- Aero-Formula rotor (empty / unused on every other car)
	solid: { BasePart }, -- tyre, band, rim, lugs: hidden while the wheel is a fan
	solidBase: { number }, -- their own Transparency
	fan: { BasePart }, -- BodyKit's hidden fan parts (attribute Fan)
	rotorAngle: number, -- spin about the axle while folded
	rotorDir: number, -- +1 / -1: diagonal pairs turn opposite ways
	arm: BasePart?, -- local: from the upright to under the fan hub
	spindle: BasePart?, -- local: up into the fan hub
}

type PedalJoint = {
	joint: Motor6D,
	side: number, -- -1 left, +1 right
}

export type Car = {
	model: Model,
	chassis: BasePart,
	id: string,
	spec: VehicleSpecs.Spec?,
	cfg: Vehicles.Vehicle?,
	wheels: { Wheel },
	bodyJoint: Motor6D?,
	leanPivot: Vector3,
	leanAxis: Vector3,
	bike: boolean,
	-- a pedal bike (the rider is the engine): cranks, chain ticks and wind only, no engine voice.
	-- The Grand Prix Motorbike is a bike (lean, rider) with an engine voice like the cars'.
	pedal: boolean,
	gp: boolean,
	travel: number,
	wheelbase: number,
	lock: number,
	maxLean: number,
	lean: number,
	steerEst: number,
	rpm: number,
	idleRpm: number,
	redlineRpm: number,
	limiter: boolean,
	gear: number,
	throttle: number,
	prevSpeed: number,
	prevVy: number,
	landCooldown: number,
	squeal: number,
	peakSlip: number, -- the tyres' peak slip angle (rad), for a remote car's skid estimate
	ghost: boolean, -- an AI rival or plot AI driver (GhostCars): engine voice only
	dist: number,
	full: boolean,
	wantVoice: boolean,
	voice: Voice?,
	thruster: Thruster?,
	rotors: boolean, -- its wheels carry fan parts (the Aero-Formula)
	fold: number, -- 0 wheels down .. 1 flat rotors (linear in time; eased when applied)
	fanShown: boolean,
	flyingAttr: boolean,
	flying: boolean,
	teamColor: Color3,
	exhaust: Vector3,
	groundY: number, -- chassis-local height of the ground under the car at rest
	seat: BasePart?,
	riderJoint: RiderRig.Joint?, -- the seated rider's root joint (bikes lean the rider too)
	riderWritten: CFrame?, -- Transform we last wrote, to tell it apart from the Animator's
	riderBase: CFrame,
	-- bikes
	crankJoint: Motor6D?,
	pedals: { PedalJoint },
	crankRest: number, -- right arm angle as modelled (BodyKit CrankRest)
	crankRadius: number,
	crank: number, -- right arm angle now; arm direction (0, cos, -sin) in BodyRoot space
	cadence: number, -- crank rad/s while pedalling
	effort: number, -- 0..1 smoothed pedal effort
	coast: number, -- seconds since the rider last pushed
	accelSmooth: number, -- remote: smoothed forward acceleration, studs/s^2
	riderGeom: RiderRig.Geometry?,
	rider: RiderRig.Rig?, -- the procedural pose (nil: not bound, the old root lean is used)
	riderChar: Model?,
	bindRetry: number,
	posed: boolean, -- bikes: in range this frame, so PreSimulation writes the bike joints and rider
	-- the helicopter
	heli: boolean,
	rotor: number, -- 0..1 rotor speed
	rotorAngle: number,
	tailAngle: number,
	rotorJoint: Motor6D?,
	tailJoint: Motor6D?,
	blades: { BasePart }, -- main and tail blades (they fade at speed)
	disc: Part?, -- the local blur disc
	conns: { RBXScriptConnection },
}

local cars: { Car } = {}
local restoreRider: (car: Car) -> ()
local carByModel: { [Model]: Car } = {}
local pending: { [Model]: boolean } = {}

local localModel: Model? = nil
local localTelemetry: (() -> VehiclePhysics.Telemetry?)? = nil

local castParams = RaycastParams.new()
castParams.FilterType = Enum.RaycastFilterType.Exclude
castParams.RespectCanCollide = true
castParams.CollisionGroup = "Car" -- only what cars can touch: no characters, ghosts or other cars
castParams.IgnoreWater = true

local holder: Instance = workspace.Terrain

------------------------------------------------------------------------------------------------
-- Pools

local skidFree: { SkidRig } = {}
local skidCount = 0
local voices: { Voice } = {}
local sparks: { FlashRig } = {}
local pops: { FlashRig } = {}
local thrusters: { Thruster } = {}
local sparkNext, popNext = 1, 1

local function attachment(name: string): Attachment
	local a = Instance.new("Attachment")
	a.Name = name
	a.Parent = holder
	return a
end

local function newSkidRig(): SkidRig
	local a0 = attachment("SkidA")
	local a1 = attachment("SkidB")
	local center = attachment("SkidSmoke")
	local trail = Instance.new("Trail")
	trail.Name = "SkidMark"
	trail.Attachment0 = a0
	trail.Attachment1 = a1
	trail.FaceCamera = false
	trail.Lifetime = SKID_LIFETIME
	trail.MinLength = 0.15
	trail.LightInfluence = 1
	trail.LightEmission = 0
	trail.Color = TRAIL_COLOR.Tyre
	trail.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.35),
		NumberSequenceKeypoint.new(0.75, 0.6),
		NumberSequenceKeypoint.new(1, 1),
	})
	trail.Enabled = false
	trail.Parent = a0
	local smoke = Instance.new("ParticleEmitter")
	smoke.Name = "TyreSmoke"
	smoke.Texture = TEX_SMOKE
	smoke.Rate = 0
	smoke.Enabled = true
	smoke.Color = SMOKE_COLOR.Tyre
	smoke.LightInfluence = 0.7
	smoke.LightEmission = 0
	smoke.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(1, 5.5),
	})
	smoke.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.55),
		NumberSequenceKeypoint.new(0.6, 0.8),
		NumberSequenceKeypoint.new(1, 1),
	})
	smoke.Lifetime = NumberRange.new(1.1, 2.2)
	smoke.Speed = NumberRange.new(1.5, 4)
	smoke.SpreadAngle = Vector2.new(35, 35)
	smoke.EmissionDirection = Enum.NormalId.Top
	smoke.Acceleration = Vector3.new(0, 1.8, 0)
	smoke.Drag = 1.5
	smoke.RotSpeed = NumberRange.new(-40, 40)
	smoke.Rotation = NumberRange.new(0, 360)
	smoke.Parent = center
	return { a0 = a0, a1 = a1, center = center, trail = trail, smoke = smoke, class = "Tyre", freeAt = 0 }
end

-- A released rig is only moved to another wheel once its old marks have faded: a Trail that is
-- re-enabled somewhere else could otherwise join its last segment to the new spot (a long streak
-- across the track). The free list is FIFO, so index 1 is the rig released longest ago.
local function acquireSkid(): SkidRig?
	local oldest = skidFree[1]
	if oldest and os.clock() - oldest.freeAt >= SKID_LIFETIME then
		table.remove(skidFree, 1)
		return oldest
	end
	if skidCount < MAX_SKID_RIGS then
		skidCount += 1
		return newSkidRig()
	end
	if oldest then
		-- pool exhausted: recycle the oldest and drop its remaining marks
		table.remove(skidFree, 1)
		oldest.trail:Clear()
		return oldest
	end
	return nil
end

local function releaseSkid(rig: SkidRig)
	rig.trail.Enabled = false
	rig.freeAt = os.clock()
	table.insert(skidFree, rig)
end

local function newSound(name: string, id: string, parent: Instance, maxDist: number): Sound
	local s = Instance.new("Sound")
	s.Name = name
	s.SoundId = id
	s.Looped = true
	s.Volume = 0
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance = 12
	s.RollOffMaxDistance = maxDist
	s.Parent = parent
	return s
end

-- Effects run PitchShift, then Distortion, then the EQ, then the Tremolo (higher Priority first).
local function layerFX(s: Sound, tremolo: boolean): LayerFX
	local shift = Instance.new("PitchShiftSoundEffect")
	shift.Priority = 4
	shift.Enabled = false
	shift.Parent = s
	local dist = Instance.new("DistortionSoundEffect")
	dist.Priority = 3
	dist.Enabled = false
	dist.Parent = s
	local eq = Instance.new("EqualizerSoundEffect")
	eq.Priority = 2
	eq.Enabled = false
	eq.Parent = s
	local trem: TremoloSoundEffect? = nil
	if tremolo then
		local t = Instance.new("TremoloSoundEffect")
		t.Priority = 1
		t.Duty = 0.5
		t.Enabled = false
		t.Parent = s
		trem = t
	end
	return { eq = eq, dist = dist, shift = shift, trem = trem }
end

local function setLayer(fx: LayerFX, eqLow: number, eqMid: number, eqHigh: number, distortion: number, octave: number)
	fx.eq.LowGain, fx.eq.MidGain, fx.eq.HighGain = eqLow, eqMid, eqHigh
	fx.eq.Enabled = eqLow ~= 0 or eqMid ~= 0 or eqHigh ~= 0
	fx.dist.Level = distortion
	fx.dist.Enabled = distortion > 0
	fx.shift.Octave = octave
	fx.shift.Enabled = math.abs(octave - 1) > 1e-3
end

-- Sets a voice's effects for a car's profile (once, when the voice is given to the car). The edge
-- layer carries the profile's octave on top of its pitch shift, its rasp, and its EQ without the
-- low cut (the sub octave of a big engine keeps its weight).
local function applyProfile(v: Voice, p: EngineVoice.Profile)
	if v.profile == p then
		return
	end
	v.profile = p
	setLayer(v.lowFX, p.eqLow, p.eqMid, p.eqHigh, p.distortion, p.pitchShift)
	setLayer(v.highFX, p.eqLow, p.eqMid, p.eqHigh, p.distortion, p.pitchShift)
	local edgeOctave = math.clamp(p.edgeOctave * p.pitchShift, 0.5, 2)
	setLayer(v.edgeFX, math.max(p.eqLow, 0), p.eqMid, p.eqHigh, math.min(p.distortion * 1.2, 1), edgeOctave)
	for _, fx in { v.lowFX, v.highFX } do
		local t = fx.trem
		if t then
			t.Enabled = p.chop > 0
			t.Depth = 0
		end
	end
end

-- The tremolo's putt for this frame (written only when it moves, like every other per-frame value).
local function setChop(fx: LayerFX, depth: number, hz: number)
	local t = fx.trem
	if t then
		if math.abs(t.Depth - depth) > 1e-3 then
			t.Depth = depth
		end
		if math.abs(t.Frequency - hz) > 0.05 then
			t.Frequency = hz
		end
	end
end

local function buildVoices()
	for i = 1, MAX_VOICES do
		local anchor = attachment("EngineVoice" .. i)
		local squeal: Sound? = nil
		local squealId = SQUEAL_ID
		if squealId then
			squeal = newSound("TyreSqueal", squealId, anchor, 160)
		end
		local tick = newSound("BikeTick", TICK_ID, anchor, 60)
		tick.Looped = false
		local low = newSound("EngineLow", Sounds.EngineLow, anchor, AUDIO_RANGE)
		local high = newSound("EngineHigh", Sounds.EngineHigh, anchor, AUDIO_RANGE)
		local edge = newSound("EngineEdge", Sounds.EngineHigh, anchor, AUDIO_RANGE)
		table.insert(voices, {
			anchor = anchor,
			low = low,
			high = high,
			edge = edge,
			lowFX = layerFX(low, true),
			highFX = layerFX(high, true),
			edgeFX = layerFX(edge, false),
			profile = nil,
			squeal = squeal,
			wind = newSound("Wind", WIND_SOUND, anchor, 90),
			tick = tick,
			tickAcc = 0,
			tickLeft = 0,
			car = nil,
		})
	end
end

local function flashRig(kind: "Spark" | "Pop"): FlashRig
	local anchor = attachment(kind)
	local e = Instance.new("ParticleEmitter")
	e.Name = kind
	e.Rate = 0
	e.Enabled = true
	e.LightEmission = 1
	e.LightInfluence = 0
	local light: PointLight? = nil
	local sound: Sound? = nil
	if kind == "Spark" then
		e.Texture = TEX_SPARK
		e.Color = ColorSequence.new(Color3.fromRGB(255, 226, 150), Color3.fromRGB(255, 140, 40))
		e.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.35),
			NumberSequenceKeypoint.new(1, 0.05),
		})
		e.Lifetime = NumberRange.new(0.25, 0.55)
		e.Speed = NumberRange.new(18, 40)
		e.SpreadAngle = Vector2.new(70, 70)
		e.EmissionDirection = Enum.NormalId.Top
		e.Acceleration = Vector3.new(0, -70, 0)
		e.Drag = 2.5
	else
		e.Texture = TEX_FIRE
		e.Color = ColorSequence.new(Color3.fromRGB(255, 210, 120), Color3.fromRGB(255, 96, 24))
		e.Size = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.55),
			NumberSequenceKeypoint.new(1, 0.1),
		})
		e.Transparency = NumberSequence.new(0.15, 1)
		e.Lifetime = NumberRange.new(0.06, 0.14)
		e.Speed = NumberRange.new(6, 11)
		e.SpreadAngle = Vector2.new(14, 14)
		e.EmissionDirection = Enum.NormalId.Back
		local l = Instance.new("PointLight")
		l.Color = Color3.fromRGB(255, 150, 60)
		l.Range = 7
		l.Brightness = 3
		l.Shadows = false
		l.Enabled = false
		l.Parent = anchor
		light = l
		do
			local s = Instance.new("Sound")
			s.Name = "Pop"
			s.SoundId = POP_ID
			s.Volume = POP_VOLUME
			s.RollOffMode = Enum.RollOffMode.InverseTapered
			s.RollOffMinDistance = 8
			s.RollOffMaxDistance = 140
			s.Parent = anchor
			sound = s
		end
	end
	e.Parent = anchor
	return { anchor = anchor, emitter = e, light = light, sound = sound, timer = 0, soundTimer = 0 }
end

local function buildFlashRigs()
	for _ = 1, MAX_SPARK_RIGS do
		table.insert(sparks, flashRig("Spark"))
	end
	for _ = 1, MAX_POP_RIGS do
		table.insert(pops, flashRig("Pop"))
	end
end

local function jet(parent: Attachment): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = "Thruster"
	e.Texture = TEX_FIRE
	e.Color = ColorSequence.new(Color3.fromRGB(210, 240, 255), Color3.fromRGB(90, 170, 255))
	e.LightEmission = 1
	e.LightInfluence = 0
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.7),
		NumberSequenceKeypoint.new(1, 0.08),
	})
	e.Transparency = NumberSequence.new(0.1, 1)
	e.Lifetime = NumberRange.new(0.1, 0.18)
	e.Speed = NumberRange.new(14, 22)
	e.SpreadAngle = Vector2.new(6, 6)
	e.EmissionDirection = Enum.NormalId.Back
	e.Rate = 80
	e.Enabled = false
	e.Parent = parent
	return e
end

local function newThruster(): Thruster
	local left = attachment("ThrusterL")
	local right = attachment("ThrusterR")
	local glow = attachment("Underglow")
	local light = Instance.new("PointLight")
	light.Range = 14
	light.Brightness = 2.2
	light.Shadows = false
	light.Enabled = false
	light.Parent = glow
	return { left = left, right = right, glow = glow, jetL = jet(left), jetR = jet(right), light = light, car = nil }
end

------------------------------------------------------------------------------------------------
-- Car records

-- Hand the rider's joints back to the Animator.
restoreRider = function(car: Car)
	local rig = car.rider
	if rig then
		car.rider = nil
		pcall(RiderRig.release, rig)
	end
	local j = car.riderJoint
	if j and car.riderWritten and RiderRig.getTransform(j) == car.riderWritten then
		RiderRig.setTransform(j, car.riderBase)
	end
	car.riderJoint = nil
	car.riderWritten = nil
end

-- Pose the seated character procedurally; without a usable rig (unknown rig type, parts still
-- streaming in) fall back to leaning its root joint with the bike.
local function bindRiderRig(car: Car)
	local char = car.riderChar
	if not char or not char.Parent then
		return
	end
	local geom = car.riderGeom
	if geom then
		local ok, rig = pcall(RiderRig.bind, char, geom)
		if ok and rig then
			car.rider = rig
			car.riderJoint = nil
			car.riderWritten = nil
			return
		end
	end
	if not car.riderJoint then
		car.riderJoint = RiderRig.rootJoint(char)
	end
end

local function releaseRigs(car: Car)
	for _, w in car.wheels do
		local rig = w.rig
		if rig then
			w.rig = nil
			releaseSkid(rig)
		end
		w.smokeAcc = 0
	end
end

local function stopVoice(v: Voice)
	v.car = nil
	v.low.Volume, v.high.Volume, v.edge.Volume, v.wind.Volume = 0, 0, 0, 0
	v.low:Stop()
	v.high:Stop()
	v.edge:Stop()
	v.wind:Stop()
	v.tick:Stop()
	v.tickAcc, v.tickLeft = 0, 0
	local sq = v.squeal
	if sq then
		sq.Volume = 0
		sq:Stop()
	end
end

local function releaseThruster(car: Car)
	local t = car.thruster
	if t then
		car.thruster = nil
		t.car = nil
		t.jetL.Enabled = false
		t.jetR.Enabled = false
		t.light.Enabled = false
	end
end

local function removeCar(model: Model)
	local known = carByModel[model]
	if known then
		restoreRider(known)
	end
	pending[model] = nil
	local car = carByModel[model]
	if not car then
		return
	end
	carByModel[model] = nil
	local idx = table.find(cars, car)
	if idx then
		cars[idx] = cars[#cars]
		cars[#cars] = nil
	end
	releaseRigs(car)
	local v = car.voice
	if v then
		car.voice = nil
		stopVoice(v)
	end
	releaseThruster(car)
	local disc = car.disc
	if disc then
		car.disc = nil
		disc:Destroy()
	end
	for _, w in car.wheels do
		if w.arm then
			w.arm:Destroy()
		end
		if w.spindle then
			w.spindle:Destroy()
		end
	end
	for _, c in car.conns do
		c:Disconnect()
	end
end

local function findJoint(part: Instance, name: string, part1: Instance?, chassis: BasePart): Motor6D?
	local j = part:FindFirstChild(name)
	if j and j:IsA("Motor6D") then
		return j
	end
	local c = chassis:FindFirstChild(name)
	if c and c:IsA("Motor6D") and (part1 == nil or c.Part1 == part1) then
		return c
	end
	for _, d in chassis:GetChildren() do
		if d:IsA("Motor6D") and part1 ~= nil and d.Part1 == part1 then
			return d
		end
	end
	return nil
end

local function attrNumber(inst: Instance, name: string, default: number): number
	local v = inst:GetAttribute(name)
	return if type(v) == "number" then v else default
end

-- Rider points of a BodyKit bike (template attachments RiderSaddle / RiderBarL / RiderBarR /
-- RiderCrank) in BodyRoot space.
local function readGeometry(body: Instance, bodyRoot: BasePart): RiderRig.Geometry?
	local found: { [string]: Vector3 } = {}
	for _, d in body:GetDescendants() do
		if d:IsA("Attachment") and string.sub(d.Name, 1, 5) == "Rider" then
			found[d.Name] = bodyRoot.CFrame:PointToObjectSpace(d.WorldPosition)
		end
	end
	local saddle, barL, barR, crank = found.RiderSaddle, found.RiderBarL, found.RiderBarR, found.RiderCrank
	if not (saddle and barL and barR and crank) then
		return nil
	end
	return {
		saddle = saddle,
		barL = barL,
		barR = barR,
		crank = crank,
		crankRadius = attrNumber(body, "CrankRadius", 0.42),
		pedalHalf = attrNumber(body, "PedalHalf", 0.56),
		pedalTop = attrNumber(body, "PedalTop", 0.04),
	}
end

-- Everything setupCar reads once has arrived: every Mount_, every Motor6D (wheel joints, the
-- body joint, a bike's crank and pedals) and a bike's rider points, as many as VehicleService
-- built (it stamps Mounts / Joints / RiderPoints). A car can reach a client in pieces.
local function arrived(model: Model, chassis: BasePart, bike: boolean): boolean
	local mounts = 0
	for _, a in chassis:GetChildren() do
		if a:IsA("Attachment") and string.sub(a.Name, 1, 6) == "Mount_" then
			mounts += 1
		end
	end
	if mounts < attrNumber(model, "Mounts", if bike then 2 else 4) or not model:FindFirstChild("Wheels") then
		return false
	end
	if bike and not model:FindFirstChild("Body") then
		return false
	end
	local joints, riders = 0, 0
	for _, d in model:GetDescendants() do
		if d:IsA("Motor6D") then
			joints += 1
		elseif d:IsA("Attachment") and string.sub(d.Name, 1, 5) == "Rider" then
			riders += 1
		end
	end
	return joints >= attrNumber(model, "Joints", mounts + 1) and riders >= attrNumber(model, "RiderPoints", if bike then 4 else 0)
end

local function setupCar(model: Model)
	local chassis = model:WaitForChild("Chassis", 10)
	if not chassis or not chassis:IsA("BasePart") or not model.Parent or carByModel[model] then
		pending[model] = nil
		return
	end
	local id = model:GetAttribute("VehicleId")
	local vid = if type(id) == "string" then id else ""
	local cfg = Vehicles.ById[vid]
	local okSpec, spec = pcall(VehicleSpecs.get, vid)
	local sp: VehicleSpecs.Spec? = if okSpec then spec else nil
	local bike = (sp ~= nil and sp.kind == "Bike") or (cfg ~= nil and cfg.class == "Bicycle")
	local pedal = bike and (sp == nil or sp.engine.rider == true)
	-- the rest of the car, for up to SETUP_WAIT (then whatever is there, as before)
	local t0 = os.clock()
	while not arrived(model, chassis, bike) and os.clock() - t0 < SETUP_WAIT do
		task.wait(SETUP_POLL)
		if not pending[model] or not model.Parent then
			return
		end
	end
	if not pending[model] or not model.Parent then
		return
	end
	pending[model] = nil
	local wheelsFolder = model:FindFirstChild("Wheels")

	local wheels: { Wheel } = {}
	local frontZ, rearZ, nf, nr = 0, 0, 0, 0
	local groundY = math.huge
	for _, a in chassis:GetChildren() do
		if a:IsA("Attachment") and string.sub(a.Name, 1, 6) == "Mount_" then
			local name = string.sub(a.Name, 7)
			local wheelPart = if wheelsFolder then wheelsFolder:FindFirstChild("Wheel_" .. name) else nil
			local joint = if wheelPart then findJoint(wheelPart, "Joint", wheelPart, chassis) else nil
			local radius = attrNumber(a, "Radius", if wheelPart and wheelPart:IsA("BasePart") then wheelPart.Size.Y * 0.5 else 1)
			local front = a:GetAttribute("Front") == true
			local offset = a.Position
			if front then
				frontZ += offset.Z
				nf += 1
			else
				rearZ += offset.Z
				nr += 1
			end
			groundY = math.min(groundY, offset.Y - radius)
			table.insert(wheels, {
				name = name,
				joint = joint,
				offset = offset,
				radius = radius,
				width = attrNumber(a, "Width", 0.8),
				steers = a:GetAttribute("Steer") == true,
				front = front,
				angle = 0,
				susp = 0,
				steer = 0,
				skid = 0,
				contact = false,
				contactPos = chassis.Position,
				surface = "Asphalt",
				rig = nil,
				rigIdle = 0,
				smokeAcc = 0,
				solid = {},
				solidBase = {},
				fan = {},
				rotorAngle = 0,
				rotorDir = (if front then 1 else -1) * (if offset.X >= 0 then 1 else -1),
			})
			local w = wheels[#wheels]
			if wheelPart and wheelPart:IsA("BasePart") then
				for _, d in wheelPart:GetDescendants() do
					if d:IsA("BasePart") and d:GetAttribute("Fan") == true then
						table.insert(w.fan, d)
					end
				end
				if #w.fan > 0 then
					table.insert(w.solid, wheelPart)
					for _, d in wheelPart:GetDescendants() do
						if d:IsA("BasePart") and d:GetAttribute("Fan") ~= true then
							table.insert(w.solid, d)
						end
					end
					for i, d in w.solid do
						w.solidBase[i] = d.Transparency
					end
				end
			end
		end
	end
	if groundY == math.huge then
		groundY = -chassis.Size.Y * 0.5
	end
	local wheelbase = if nf > 0 and nr > 0 then math.abs(frontZ / nf - rearZ / nr) else chassis.Size.Z / 0.9 * 0.6

	local bodyRoot = model:FindFirstChild("BodyRoot")
	local bodyJoint = if bodyRoot then findJoint(bodyRoot, "BodyJoint", bodyRoot, chassis) else nil
	local leanPivot, leanAxis = Vector3.new(0, groundY, 0), Vector3.zAxis
	if bodyJoint then
		leanPivot = bodyJoint.C0:PointToObjectSpace(Vector3.new(0, groundY, 0))
		leanAxis = bodyJoint.C0:VectorToObjectSpace(Vector3.zAxis)
	end

	local team = model:GetAttribute("TeamId")
	local t = if type(team) == "string" then Teams.ById[team] else nil
	local crankJoint: Motor6D? = nil
	local pedals: { PedalJoint } = {}
	local geom: RiderRig.Geometry? = nil
	local crankRest, crankRadius = math.pi / 2, 0.42
	if bike then
		local body = model:FindFirstChild("Body")
		if body and bodyRoot and bodyRoot:IsA("BasePart") then
			for _, d in body:GetDescendants() do
				if d:IsA("Motor6D") then
					local p1 = d.Part1
					if d.Name == "CrankJoint" then
						crankJoint = d
					elseif d.Name == "PedalJoint" and p1 then
						table.insert(pedals, { joint = d, side = if p1.Name == "PedalL" then -1 else 1 })
					end
				end
			end
			crankRest = attrNumber(body, "CrankRest", crankRest)
			crankRadius = attrNumber(body, "CrankRadius", crankRadius)
			geom = readGeometry(body, bodyRoot)
		end
	end
	local car: Car = {
		model = model,
		chassis = chassis,
		id = vid,
		spec = sp,
		cfg = cfg,
		wheels = wheels,
		bodyJoint = bodyJoint,
		leanPivot = leanPivot,
		leanAxis = leanAxis,
		bike = bike,
		pedal = pedal,
		-- (the Grand Prix Motorbike's quickshifter pops on its upshifts too)
		gp = cfg ~= nil and (cfg.class == "GP" or cfg.class == "Aero" or cfg.class == "Motorbike"),
		travel = if sp then math.max(sp.suspension.travel / S, 0.05) else 0.35,
		wheelbase = math.max(wheelbase, 1),
		lock = math.rad(if sp then sp.steering.lockDeg else 25),
		maxLean = math.rad(if sp and sp.bike then sp.bike.maxLeanDeg else 40),
		lean = 0,
		steerEst = 0,
		rpm = if sp then sp.engine.idleRpm else 1000,
		idleRpm = if sp then sp.engine.idleRpm else 1000,
		redlineRpm = if sp then sp.engine.redlineRpm else 8000,
		limiter = false,
		gear = 1,
		throttle = 0,
		prevSpeed = 0,
		prevVy = 0,
		landCooldown = 0,
		squeal = 0,
		peakSlip = if sp then VehicleSpecs.peakSlip(sp.tyre.lat) else 0.2,
		ghost = false,
		dist = math.huge,
		full = false,
		wantVoice = false,
		voice = nil,
		thruster = nil,
		rotors = false,
		fold = 0,
		fanShown = false,
		flyingAttr = model:GetAttribute("Flying") == true,
		flying = false,
		teamColor = if t then Color3.fromHex(t.primary) else Color3.fromRGB(90, 200, 255),
		exhaust = Vector3.new(0, chassis.Size.Y * 0.5 + 0.25, chassis.Size.Z * 0.5 + 0.2),
		groundY = groundY,
		seat = nil,
		riderJoint = nil,
		riderWritten = nil,
		riderBase = CFrame.identity,
		crankJoint = crankJoint,
		pedals = pedals,
		crankRest = crankRest,
		crankRadius = crankRadius,
		crank = crankRest,
		cadence = 0,
		effort = 0,
		coast = 10,
		accelSmooth = 0,
		riderGeom = geom,
		rider = nil,
		riderChar = nil,
		bindRetry = 0,
		posed = false,
		heli = sp ~= nil and sp.heli ~= nil,
		rotor = if model:GetAttribute("Flying") == true then 1 else 0,
		rotorAngle = 0,
		tailAngle = 0,
		rotorJoint = nil,
		tailJoint = nil,
		blades = {},
		disc = nil,
		conns = {},
	}
	if car.heli then
		local rj = model:FindFirstChild("RotorJoint", true)
		local tj = model:FindFirstChild("TailRotorJoint", true)
		car.rotorJoint = if rj and rj:IsA("Motor6D") then rj else nil
		car.tailJoint = if tj and tj:IsA("Motor6D") then tj else nil
		for _, d in model:GetDescendants() do
			if d:IsA("BasePart") and (d.Name == "Blade" or d.Name == "BladeTip" or d.Name == "TailBlade") then
				table.insert(car.blades, d)
			end
		end
		local disc = Instance.new("Part")
		disc.Name = "RotorDisc"
		disc.Shape = Enum.PartType.Cylinder
		disc.Size = Vector3.new(0.04, HELI_DISC_R * 2, HELI_DISC_R * 2)
		disc.Color = Color3.fromRGB(40, 42, 48)
		disc.Material = Enum.Material.SmoothPlastic
		disc.Transparency = 1
		disc.Anchored = true
		disc.CanCollide = false
		disc.CanQuery = false
		disc.CanTouch = false
		disc.CastShadow = false
		disc.Parent = holder
		car.disc = disc
	end
	for _, w in wheels do
		if #w.fan > 0 then
			car.rotors = true
		end
	end
	-- a car that arrives already flying shows its rotors at once
	if car.rotors and car.flyingAttr then
		car.fold = 1
	end
	local seat = model:FindFirstChild("DriverSeat")
	if bike and seat and seat:IsA("BasePart") then
		car.seat = seat
		local function bindRider()
			restoreRider(car)
			local occ = (seat :: any).Occupant
			local char = if typeof(occ) == "Instance" and occ:IsA("Humanoid") then occ.Parent else nil
			car.riderChar = if char and char:IsA("Model") then char else nil
			car.bindRetry = 0.5
			bindRiderRig(car)
		end
		table.insert(car.conns, seat:GetPropertyChangedSignal("Occupant"):Connect(bindRider))
		bindRider()
	end
	table.insert(
		car.conns,
		model:GetAttributeChangedSignal("Flying"):Connect(function()
			car.flyingAttr = model:GetAttribute("Flying") == true
		end)
	)
	carByModel[model] = car
	table.insert(cars, car)
end

local function addCar(child: Instance)
	if not child:IsA("Model") or carByModel[child] or pending[child] then
		return
	end
	pending[child] = true
	task.spawn(setupCar, child)
end

------------------------------------------------------------------------------------------------
-- Per-frame simulation of the visuals

local function wrap(a: number): number
	return a % (2 * math.pi)
end

local function approach(cur: number, target: number, k: number, dt: number): number
	return cur + (target - cur) * (1 - math.exp(-k * dt))
end

local function smoothstep(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / (b - a), 0, 1)
	return t * t * (3 - 2 * t)
end

-- The Aero-Formula's fold toward its Flying attribute, and the rotors' spin while folded (from
-- the wheel's rolling angle, so the spin-up is continuous).
local function stepRotors(car: Car, dt: number)
	local target = if car.flyingAttr then 1 else 0
	local was = car.fold
	if was ~= target then
		car.fold = math.clamp(was + (if target > was then dt else -dt) / FOLD_TIME, 0, 1)
	end
	if car.fold <= 0 then
		return
	end
	local rate = (ROTOR_SPIN + ROTOR_SPIN_THROTTLE * math.clamp(car.throttle, 0, 1)) * car.fold * car.fold
	for _, w in car.wheels do
		if was <= 0 then
			w.rotorAngle = w.angle
		end
		w.rotorAngle = wrap(w.rotorAngle + w.rotorDir * rate * dt)
	end
end

local function popAt(car: Car)
	local rig = pops[popNext]
	popNext = (popNext % #pops) + 1
	local cf = car.chassis.CFrame
	rig.anchor.CFrame = cf.Rotation + cf:PointToWorldSpace(car.exhaust)
	rig.emitter:Emit(4)
	local l = rig.light
	if l then
		l.Enabled = true
	end
	rig.timer = 0.06
	local s = rig.sound
	if s then
		s.PlaybackSpeed = 1.9 + math.random() * 0.5
		s.Volume = POP_VOLUME
		s.TimePosition = 0
		s:Play()
		rig.soundTimer = POP_LEN
	end
end

local function sparkAt(pos: Vector3, count: number)
	local rig = sparks[sparkNext]
	sparkNext = (sparkNext % #sparks) + 1
	rig.anchor.Position = pos
	rig.emitter:Emit(count)
end

-- Remote rpm estimate from wheel speed and the spec gearbox (auto-box style shift points).
local function estimateEngine(car: Car, speed: number, accel: number, dt: number)
	local sp = car.spec
	if not sp or car.pedal then
		return
	end
	if car.heli then
		-- the turbine follows the rotor (VehiclePhysics: idle + rotor x (redline - idle))
		car.rpm = car.idleRpm + car.rotor * (car.redlineRpm - car.idleRpm)
		car.limiter = false
		car.throttle = approach(car.throttle, car.rotor * 0.6, 4, dt)
		return
	end
	local gb = sp.gearbox
	local n = #gb.ratios
	if n == 0 then
		return
	end
	local omega = math.abs(speed) * S / math.max(sp.wheelRadiusRear, 0.1) -- rad/s at the wheel
	local wheelRpm = omega * 60 / (2 * math.pi)
	local g = math.clamp(car.gear, 1, n)
	local rpm = wheelRpm * gb.ratios[g] * gb.final
	if rpm > gb.upRpm and g < n then
		g += 1
		if car.gp and accel > 2 and car.full then
			popAt(car)
		end
	elseif rpm < gb.downRpm and g > 1 then
		g -= 1
	end
	car.gear = g
	rpm = math.max(wheelRpm * gb.ratios[g] * gb.final, sp.engine.idleRpm)
	car.rpm = approach(car.rpm, math.min(rpm, sp.engine.limiterRpm), 12, dt)
	car.limiter = rpm >= sp.engine.limiterRpm * 0.995
	car.throttle = approach(car.throttle, EngineVoice.remoteThrottle(accel, speed), 6, dt)
end

local function stepRemote(car: Car, dt: number)
	local chassis = car.chassis
	local cf = chassis.CFrame
	local look, up, right = cf.LookVector, cf.UpVector, cf.RightVector
	local vel = chassis.AssemblyLinearVelocity
	local ang = chassis.AssemblyAngularVelocity
	local vf = vel:Dot(look)
	local yawRate = ang:Dot(up) -- > 0 = turning left
	local accel = (vf - car.prevSpeed) / math.max(dt, 1e-3)
	car.prevSpeed = vf

	-- front steer from the turn radius the car is actually following (+ = left, like telemetry); a
	-- four-wheel-steered car (the Apex Hypercar) shares that turn with its rear wheels, which point
	-- the other way at low speed (VehicleSpecs.rearSteer), every wheel round the one centre
	local sp4 = car.spec
	local rear4 = sp4 ~= nil and sp4.steering.rear ~= nil
	local steerTarget = 0
	if math.abs(vf) > 1.5 then
		local k = yawRate * car.wheelbase / vf
		if sp4 and rear4 then
			k /= 1 - VehicleSpecs.rearSteer(sp4, 1, vf)
		end
		steerTarget = math.clamp(math.atan(k), -car.lock, car.lock)
	end
	local steer = approach(car.steerEst, steerTarget, 10, dt)
	car.steerEst = steer
	-- the right-positive angles VehicleSpecs works in: front, rear and the turning centre's curvature
	local front4, rearA4, k4 = -steer, 0, 0
	if sp4 and rear4 then
		rearA4 = VehicleSpecs.rearSteer(sp4, front4, vf)
		k4 = (math.tan(front4) - math.tan(rearA4)) / car.wheelbase
	end

	if car.bike then
		local lat = -vf * yawRate -- lateral acceleration, + = right
		car.lean = approach(car.lean, math.clamp(math.atan(lat / G_STUDS), -car.maxLean, car.maxLean), 8, dt)
		car.accelSmooth = approach(car.accelSmooth, math.clamp(accel, -60, 60), 4, dt)
	end

	local pos = chassis.Position
	local maxSkid = 0
	for _, w in car.wheels do
		w.angle = wrap(w.angle - vf / math.max(w.radius, 0.1) * dt)
		if rear4 then
			w.steer = -VehicleSpecs.wheelSteer(if w.front then front4 else rearA4, w.offset.X, k4)
		else
			w.steer = if w.steers then steer else 0
		end
		if car.full then
			local mount = cf:PointToWorldSpace(w.offset)
			local reach = car.travel * 2 + w.radius + 0.5
			local hit = workspace:Raycast(mount + up * car.travel, up * -reach, castParams)
			local target = -car.travel
			if hit then
				target = math.clamp(car.travel + w.radius - hit.Distance, -car.travel, car.travel)
				w.contact = true
				w.contactPos = hit.Position
				w.surface = hit.Material.Name
			else
				w.contact = false
			end
			w.susp = approach(w.susp, target, 30, dt)
			-- slip estimate from the rigid-body velocity at the contact patch
			if w.contact then
				local pv = vel + ang:Cross(mount - pos)
				local wr, wl = right, look
				if w.steer ~= 0 then
					-- the wheel's axle and rolling directions after turning by w.steer about up (+ = left)
					local c, s = math.cos(w.steer), math.sin(w.steer)
					wr = right * c + look * s
					wl = look * c - right * s
				end
				-- its slip angle against the tyre's peak, as the local physics squeals
				w.skid = EngineVoice.remoteSkid(pv:Dot(wr), pv:Dot(wl), car.peakSlip)
			else
				w.skid = 0
			end
		else
			w.susp = approach(w.susp, 0, 6, dt)
			w.contact = false
			w.skid = 0
		end
		if w.skid > maxSkid and not LOOSE[w.surface] then
			maxSkid = w.skid
		end
	end
	car.squeal = maxSkid
	local sp = car.spec
	car.flying = car.flyingAttr and sp ~= nil and sp.flight ~= nil
	local hp = if sp then sp.heli else nil
	if hp then
		-- rotors on, or still in the air (no skid down, it lands itself): spooled at the spec's rates
		local down = false
		for _, w in car.wheels do
			down = down or w.contact
		end
		local want = car.flyingAttr or (car.full and not down)
		car.rotor = math.clamp(car.rotor + (if want then dt / hp.spoolUp else -dt / hp.spoolDown), 0, 1)
	end
	estimateEngine(car, vf, accel, dt)
end

local function stepLocal(car: Car, tel: VehiclePhysics.Telemetry)
	local cf = car.chassis.CFrame
	local maxSkid = 0
	local wheelsTel = tel.wheels
	for _, w in car.wheels do
		local wt = wheelsTel[w.name]
		if wt then
			w.susp = wt.offset
			-- (VehiclePhysics: 0 on a wheel that never steers; a four-wheel-steered car's rear wheels too)
			w.steer = wt.steer
			w.angle = wt.angle
			w.contact = wt.contact
			w.skid = math.clamp(wt.skid, 0, 1)
			w.surface = wt.surface or "Asphalt"
			local p = wt.position
			w.contactPos = if p then p else cf:PointToWorldSpace(w.offset - Vector3.new(0, w.radius - wt.offset, 0))
		end
		if w.contact and w.skid > maxSkid and not LOOSE[w.surface] then
			maxSkid = w.skid
		end
	end
	car.squeal = maxSkid
	car.lean = tel.lean
	if car.gp and tel.gear > car.gear and car.gear >= 1 and tel.throttle > 0.5 then
		popAt(car)
	end
	car.gear = tel.gear
	car.rpm = tel.rpm
	car.idleRpm = tel.idleRpm
	car.redlineRpm = tel.redlineRpm
	car.limiter = tel.limiter
	car.throttle = tel.throttle
	car.flying = tel.flying
	car.prevSpeed = tel.speed
	car.rotor = math.clamp(tel.rotor, 0, 1)
end

-- The helicopter's rotors: spin with the rotor speed, the blades fading into the disc at speed.
local function stepHeli(car: Car, dt: number)
	local r = car.rotor
	car.rotorAngle = wrap(car.rotorAngle + HELI_SPIN * r * dt)
	car.tailAngle = wrap(car.tailAngle + HELI_TAIL_SPIN * r * dt)
	local rj, tj = car.rotorJoint, car.tailJoint
	if rj then
		rj.Transform = CFrame.Angles(0, car.rotorAngle, 0)
	end
	if tj then
		tj.Transform = CFrame.Angles(car.tailAngle, 0, 0)
	end
	local fade = smoothstep(HELI_FADE_FROM, HELI_FADE_TO, r)
	for _, b in car.blades do
		b.LocalTransparencyModifier = fade * HELI_BLADE_FADE
	end
	local disc = car.disc
	if disc then
		local hub = if rj then rj.Part1 else nil
		if hub and fade > 0 then
			disc.Transparency = 1 - (1 - HELI_DISC_SEE) * fade
			-- BodyKit builds the hub as a cylinder along the mast, so the hub's own X axis is
			-- already the mast: the disc (a cylinder, axis X) takes the hub's frame as it is and
			-- lies flat in the rotor's plane (tools/test_facility checks the hub's X is up)
			disc.CFrame = hub.CFrame
		elseif disc.Transparency < 1 then
			disc.Transparency = 1
		end
	end
end

-- The Aero-Formula's wheels between road and rotor: show the fan once the fold passes FAN_SWAP.
local function showFans(car: Car, on: boolean)
	if car.fanShown == on then
		return
	end
	car.fanShown = on
	for _, w in car.wheels do
		for i, p in w.solid do
			p.Transparency = if on then 1 else w.solidBase[i]
		end
		for _, p in w.fan do
			p.Transparency = if on then 0 else 1
		end
	end
end

-- A rotor arm or spindle: a local, non-colliding cylinder the step places every frame.
local function rotorPart(diameter: number, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = "RotorArm"
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(1, diameter, diameter)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Color = color
	p.Material = material
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end

-- A cylinder part (axis = its X) laid from a to b (world).
local function span(p: BasePart, a: Vector3, b: Vector3)
	local d = b - a
	local len = d.Magnitude
	if len < 1e-3 then
		return
	end
	p.Size = Vector3.new(len, p.Size.Y, p.Size.Z)
	local x = d / len
	local helper = if math.abs(x.Y) < 0.9 then Vector3.yAxis else Vector3.zAxis
	local z = x:Cross(helper).Unit
	p.CFrame = CFrame.fromMatrix((a + b) / 2, x, z:Cross(x), z)
end

-- The arms under the folded rotors, in chassis space from each wheel's mount (hub at rest):
-- the arm from the upright's top (just inside the inner tyre face, where the upper wishbone ends)
-- to under the flat fan's hub, and the spindle from there up into the hub.
local function placeArms(car: Car, fold: number)
	local show = fold >= ARM_SHOW
	local cf = car.chassis.CFrame
	for _, w in car.wheels do
		if #w.fan == 0 then
			continue
		end
		local arm, spindle = w.arm, w.spindle
		if not show then
			if arm and arm.Parent then
				arm.Parent = nil
			end
			if spindle and spindle.Parent then
				spindle.Parent = nil
			end
			continue
		end
		if not arm or not spindle then
			arm = rotorPart(0.14, Color3.fromRGB(30, 31, 35), Enum.Material.SmoothPlastic)
			spindle = rotorPart(0.2, Color3.fromRGB(196, 199, 205), Enum.Material.Metal)
			w.arm, w.spindle = arm, spindle
		end
		local a, b = arm :: BasePart, spindle :: BasePart
		local side = if w.offset.X >= 0 then 1 else -1
		local r, half = w.radius, w.width / 2
		local o = w.offset
		local hubX = o.X + side * (r - half) -- the flat fan's centre line
		span(a, cf:PointToWorldSpace(o + Vector3.new(-side * (half + 0.2), 0.22, 0)), cf:PointToWorldSpace(Vector3.new(hubX, o.Y + r - 0.07, o.Z)))
		span(b, cf:PointToWorldSpace(Vector3.new(hubX, o.Y + r - 0.12, o.Z)), cf:PointToWorldSpace(Vector3.new(hubX, o.Y + r + w.width * 0.2, o.Z)))
		if a.Parent ~= car.model then
			a.Parent = car.model
			b.Parent = car.model
		end
	end
end

local function applyJoints(car: Car)
	local lean = if car.bike then car.lean else 0
	local fold = if car.rotors then smoothstep(0, 1, car.fold) else 0
	if car.rotors then
		showFans(car, fold >= FAN_SWAP)
		placeArms(car, fold)
	end
	for _, w in car.wheels do
		local j = w.joint
		if j then
			if fold > 0 then
				-- hinge at the wheel's inner top edge (joint frame: X = to the car's right, Y = up),
				-- turned about the car's length so the outer face swings up: the axle ends vertical
				local side = if w.offset.X >= 0 then 1 else -1
				local hx, hy = -side * w.width / 2, w.radius
				local t = CFrame.new(hx, hy + w.susp * (1 - fold), 0) * CFrame.Angles(0, 0, side * fold * math.pi / 2) * CFrame.new(-hx, -hy, 0)
				j.Transform = t * CFrame.Angles(0, w.steer * (1 - fold), 0) * CFrame.Angles(w.rotorAngle, 0, 0)
				continue
			end
			local t = CFrame.new(0, w.susp, 0)
			if lean ~= 0 then
				local r = w.radius
				t = t * CFrame.new(0, -r, 0) * CFrame.Angles(0, 0, -lean) * CFrame.new(0, r, 0)
			end
			-- the VehiclePhysics header formula: offset * steer (about +Y) * roll (about +X)
			j.Transform = t * CFrame.Angles(0, w.steer, 0) * CFrame.Angles(w.angle, 0, 0)
		end
	end
	local bj = car.bodyJoint
	if bj and car.bike then
		local p = car.leanPivot
		bj.Transform = CFrame.new(p) * CFrame.fromAxisAngle(car.leanAxis, -lean) * CFrame.new(-p)
	end
	local rj = car.riderJoint
	if rj and car.bike and not car.rider and RiderRig.jointAlive(rj) then
		-- the Animator rewrites Transform each frame; if it didn't, reuse the last pose so the
		-- lean never compounds
		local now = RiderRig.getTransform(rj)
		local base = if car.riderWritten ~= nil and now == car.riderWritten then car.riderBase else now
		car.riderBase = base
		local cf = car.chassis.CFrame
		local c0 = rj.part0.CFrame * rj.c0 -- joint frame in world space
		local p = c0:PointToObjectSpace(cf:PointToWorldSpace(Vector3.new(0, car.groundY, 0)))
		local axis = c0:VectorToObjectSpace(cf.ZVector)
		local written = CFrame.new(p) * CFrame.fromAxisAngle(axis, -lean) * CFrame.new(-p) * base
		RiderRig.setTransform(rj, written)
		car.riderWritten = written
	end
end

------------------------------------------------------------------------------------------------
-- Bikes: crank, pedals and the procedural rider

-- Freewheeling deceleration (studs/s^2, negative) from drag and asphalt rolling resistance.
local function coastAccel(car: Car, speed: number): number
	local sp = car.spec
	if not sp then
		return -1.5
	end
	local vms = math.abs(speed) * S
	local f = 0.5 * VehicleSpecs.AIR_DENSITY * sp.aero.cdA * vms * vms + sp.tyre.rolling * sp.massKg * VehicleSpecs.G
	return -f / sp.massKg / S
end

-- Remote cadence (crank rad/s) in the gear the rider's auto box would hold at this speed.
local function estimateCadence(car: Car, speed: number): number
	local sp = car.spec
	local omega = math.abs(speed) * S / math.max(if sp then sp.wheelRadiusRear else 0.45, 0.05)
	if not sp then
		return omega * 0.6
	end
	local gb = sp.gearbox
	local n = #gb.ratios
	if n == 0 then
		return omega
	end
	local g = math.clamp(car.gear, 1, n)
	local rpm = omega * gb.ratios[g] * gb.final * 30 / math.pi
	if rpm > gb.upRpm and g < n then
		g += 1
	elseif rpm < gb.downRpm and g > 1 then
		g -= 1
	end
	car.gear = g
	return omega * gb.ratios[g] * gb.final
end

local TAU = 2 * math.pi

local function stepCrank(car: Car, dt: number, tel: VehiclePhysics.Telemetry?)
	local speed = car.prevSpeed
	local pushing, effort, cadence = false, 0, 0
	if tel then
		effort = tel.pedal
		pushing = effort > 0.02 and tel.speed > 0.3
		cadence = tel.rpm * math.pi / 30
	elseif speed > 1 then
		local coast = coastAccel(car, speed)
		pushing = car.accelSmooth > coast * 0.5
		effort = math.clamp((car.accelSmooth - coast) / 8, 0.15, 1)
		cadence = estimateCadence(car, speed)
	end
	car.cadence = if pushing then cadence else 0
	if pushing then
		car.coast = 0
		car.crank = (car.crank + cadence * dt) % TAU
	else
		car.coast += dt
		if car.coast > BIKE_COAST_SETTLE then
			-- freewheeling: the cranks drift to level (pedals at 3 and 9 o'clock) and stay there
			local target = math.pi / 2 + math.floor((car.crank - math.pi / 2) / math.pi + 0.5) * math.pi
			car.crank = approach(car.crank, target, 3, dt) % TAU
		end
	end
	car.effort = approach(car.effort, if pushing then effort else 0, 6, dt)
	local cj = car.crankJoint
	if cj then
		cj.Transform = CFrame.Angles(-(car.crank - car.crankRest), 0, 0)
	end
	local r = car.crankRadius
	for _, p in car.pedals do
		local a = if p.side > 0 then car.crank else car.crank + math.pi
		local a0 = if p.side > 0 then car.crankRest else car.crankRest + math.pi
		p.joint.Transform = CFrame.new(0, r * (math.cos(a) - math.cos(a0)), -r * (math.sin(a) - math.sin(a0)))
	end
end

local function poseRider(car: Car, dt: number)
	local rig = car.rider
	if not rig then
		if car.riderChar then
			car.bindRetry -= dt
			if car.bindRetry <= 0 then
				-- characters stream in after the seat: keep trying until the rig binds
				car.bindRetry = 1
				bindRiderRig(car)
			end
		end
		return
	end
	local bj = car.bodyJoint
	local bodyRoot = if bj then car.chassis.CFrame * bj.C0 * bj.Transform * bj.C1:Inverse() else car.chassis.CFrame
	local ok = pcall(RiderRig.apply, rig, bodyRoot, car.crank, car.effort)
	if not ok or not RiderRig.alive(rig) then
		-- avatar refreshed or reset mid-ride: drop the rig and bind again next retry
		car.rider = nil
		pcall(RiderRig.release, rig)
		car.bindRetry = 0.25
	end
end

local function wheelFX(car: Car, dt: number)
	local chassis = car.chassis
	local cf = chassis.CFrame
	local right, up = cf.RightVector, cf.UpVector
	local speed = chassis.AssemblyLinearVelocity.Magnitude
	for _, w in car.wheels do
		local class = LOOSE[w.surface] or "Tyre"
		local loose = class ~= "Tyre"
		local eff = if w.contact then w.skid else 0
		if loose and w.contact and speed > 18 then
			-- dust from speed alone (a car; smoke from 0.5). On a bike it stays under the rig
			-- threshold (0.3), so a planted bike holds no pooled rig and draws marks and dust only
			-- from a real skid
			eff = math.max(eff, math.min(0.55 * math.min(speed / 60, 1), if car.bike then 0.28 else 1))
		end
		local rig = w.rig
		if not rig and eff > 0.3 then
			rig = acquireSkid()
			w.rig = rig
			w.rigIdle = 0
		end
		if rig then
			local p = w.contactPos + up * 0.06
			local half = right * (w.width * 0.5)
			rig.a0.Position = p + half
			rig.a1.Position = p - half
			rig.center.Position = p + up * 0.25
			if rig.class ~= class then
				rig.class = class
				rig.trail.Color = TRAIL_COLOR[class]
				rig.smoke.Color = SMOKE_COLOR[class]
			end
			local marking = w.contact and eff > 0.4 and speed > 3
			if rig.trail.Enabled ~= marking then
				rig.trail.Enabled = marking
			end
			if w.contact and eff > 0.5 then
				local rate = (eff - 0.45) * (if loose then 30 else 46) * math.clamp(speed / 20, 0.6, 1.6)
				w.smokeAcc += rate * dt
				local n = math.floor(w.smokeAcc)
				if n > 0 then
					w.smokeAcc -= n
					rig.smoke:Emit(n)
				end
			end
			if eff < 0.2 then
				w.rigIdle += dt
				if w.rigIdle > 0.4 then
					w.rig = nil
					releaseSkid(rig)
				end
			else
				w.rigIdle = 0
			end
		end
	end
end

local function landing(car: Car, dt: number)
	local vy = car.chassis.AssemblyLinearVelocity.Y
	local prev = car.prevVy
	car.prevVy = vy
	car.landCooldown -= dt
	if not car.full or car.landCooldown > 0 or car.flying then
		return
	end
	if vy - prev > 30 and prev < -18 then
		-- only metal-on-tarmac makes sparks; grass and gravel just thud
		local hard = false
		for _, w in car.wheels do
			if w.contact and not LOOSE[w.surface] then
				hard = true
				break
			end
		end
		if hard then
			car.landCooldown = 0.35
			local cf = car.chassis.CFrame
			local pos = cf.Position - cf.UpVector * (car.chassis.Size.Y * 0.5)
			sparkAt(pos, math.clamp(math.floor(-prev * 0.8), 10, 48))
		end
	end
end

local function updateThruster(car: Car)
	if not car.flying then
		releaseThruster(car)
		return
	end
	local t = car.thruster
	if not t then
		for _, th in thrusters do
			if th.car == nil then
				t = th
				break
			end
		end
		if not t and #thrusters < MAX_THRUSTERS then
			t = newThruster()
			table.insert(thrusters, t)
		end
		if not t then
			return
		end
		t.car = car
		car.thruster = t
		t.light.Color = car.teamColor
		t.jetL.Enabled = true
		t.jetR.Enabled = true
		t.light.Enabled = true
	end
	local th = t :: Thruster
	local chassis = car.chassis
	local cf = chassis.CFrame
	local rot = cf.Rotation
	local half = chassis.Size * 0.5
	th.left.CFrame = rot + cf:PointToWorldSpace(Vector3.new(-half.X * 0.45, half.Y * 0.4, half.Z + 0.15))
	th.right.CFrame = rot + cf:PointToWorldSpace(Vector3.new(half.X * 0.45, half.Y * 0.4, half.Z + 0.15))
	th.glow.Position = cf:PointToWorldSpace(Vector3.new(0, -half.Y - 0.6, 0))
end

------------------------------------------------------------------------------------------------
-- Audio

local ranked: { Car } = {}
local voiceMix = EngineVoice.newMix() -- reused by every updateVoice
local DEFAULT_VOICE = EngineVoice.profile({ kind = "Default", idlePitch = 0.8, redlinePitch = 2 })

local function byDistance(a: Car, b: Car): boolean
	return a.dist < b.dist
end

-- AI rivals and plot AI drivers (GhostCars), by model: engine voices only.
local ghostByModel: { [Model]: Car } = {}

local function ghostCar(model: Model, root: BasePart, vid: string): Car
	local cfg = Vehicles.ById[vid]
	local okSpec, spec = pcall(VehicleSpecs.get, vid)
	local sp: VehicleSpecs.Spec? = if okSpec then spec else nil
	return {
		model = model,
		chassis = root,
		id = vid,
		spec = sp,
		cfg = cfg,
		wheels = {},
		bodyJoint = nil,
		leanPivot = Vector3.zero,
		leanAxis = Vector3.zAxis,
		bike = (sp ~= nil and sp.kind == "Bike") or (cfg ~= nil and cfg.class == "Bicycle"),
		pedal = (cfg ~= nil and cfg.class == "Bicycle") or (sp ~= nil and sp.kind == "Bike" and sp.engine.rider == true),
		gp = cfg ~= nil and (cfg.class == "GP" or cfg.class == "Aero" or cfg.class == "Motorbike"),
		travel = 0.35,
		wheelbase = 1,
		lock = 0,
		maxLean = 0,
		lean = 0,
		steerEst = 0,
		rpm = if sp then sp.engine.idleRpm else 1000,
		idleRpm = if sp then sp.engine.idleRpm else 1000,
		redlineRpm = if sp then sp.engine.redlineRpm else 8000,
		limiter = false,
		gear = 1,
		throttle = 0,
		prevSpeed = 0,
		prevVy = 0,
		landCooldown = 0,
		squeal = 0,
		peakSlip = 0.2,
		ghost = true,
		dist = math.huge,
		full = false, -- never: no upshift pops (they need the car's own parts)
		wantVoice = false,
		voice = nil,
		thruster = nil,
		rotors = false,
		fold = 0,
		fanShown = false,
		flyingAttr = false,
		flying = false,
		teamColor = Color3.new(1, 1, 1),
		exhaust = Vector3.zero,
		groundY = 0,
		seat = nil,
		riderJoint = nil,
		riderWritten = nil,
		riderBase = CFrame.identity,
		crankJoint = nil,
		pedals = {},
		crankRest = 0,
		crankRadius = 0,
		crank = 0,
		cadence = 0,
		effort = 0,
		coast = 10,
		accelSmooth = 0,
		riderGeom = nil,
		rider = nil,
		riderChar = nil,
		bindRetry = 0,
		posed = false,
		heli = sp ~= nil and sp.heli ~= nil,
		rotor = 0,
		rotorAngle = 0,
		tailAngle = 0,
		rotorJoint = nil,
		tailJoint = nil,
		blades = {},
		disc = nil,
		conns = {},
	}
end

local ghostDt, ghostCam = 0, Vector3.zero

local function stepGhost(model: Model, root: BasePart, vid: string, speed: number)
	if not model.Parent then
		return
	end
	local car = ghostByModel[model]
	if not car then
		car = ghostCar(model, root, vid)
		ghostByModel[model] = car
	end
	local c = car :: Car
	if c.pedal or c.heli or not c.spec then
		c.dist = math.huge -- no engine (pedal bikes), or nothing to drive it from
		return
	end
	c.dist = (root.Position - ghostCam).Magnitude
	if c.dist <= AUDIO_RANGE then
		local accel = (speed - c.prevSpeed) / math.max(ghostDt, 1e-3)
		estimateEngine(c, speed, accel, ghostDt)
	end
	c.prevSpeed = speed
end

local function stepGhosts(dt: number, camPos: Vector3)
	for model, car in ghostByModel do
		if not model.Parent then
			ghostByModel[model] = nil
			local v = car.voice
			if v then
				car.voice = nil
				stopVoice(v)
			end
		end
	end
	local src = Ghosts
	if src then
		ghostDt, ghostCam = dt, camPos
		src.forEach(stepGhost)
	end
end

local function consider(car: Car)
	car.wantVoice = false
	local isLocal = car.model == localModel
	if car.dist > AUDIO_RANGE and not isLocal then
		return
	end
	-- a parked car is switched off (a helicopter still spooling down is heard to the end)
	if EngineVoice.heard(isLocal, car.ghost or car.model:GetAttribute("Parked") ~= true, car.heli, car.rotor) then
		table.insert(ranked, car)
	end
end

local function assignVoices()
	table.clear(ranked)
	for _, car in cars do
		consider(car)
	end
	for _, car in ghostByModel do
		consider(car)
	end
	table.sort(ranked, byDistance)
	for i = 1, math.min(#ranked, MAX_VOICES) do
		ranked[i].wantVoice = true
	end
	for _, v in voices do
		local c = v.car
		if c and not c.wantVoice then
			c.voice = nil
			stopVoice(v)
		end
	end
	for i = 1, math.min(#ranked, MAX_VOICES) do
		local car = ranked[i]
		if not car.voice then
			for _, v in voices do
				if v.car == nil then
					v.car = car
					car.voice = v
					if car.pedal then
						v.wind:Play()
					else
						local sp = car.spec
						applyProfile(v, if sp then sp.sound else DEFAULT_VOICE)
						v.low:Play()
						v.high:Play()
						v.edge:Play()
						v.wind:Play()
					end
					local sq = v.squeal
					if sq then
						sq:Play()
					end
					break
				end
			end
		end
	end
end

local clock = 0

local function updateVoice(v: Voice, dt: number)
	local car = v.car :: Car
	local chassis = car.chassis
	v.anchor.Position = chassis.Position
	local speed = chassis.AssemblyLinearVelocity.Magnitude
	local isLocal = car.model == localModel
	if car.pedal then
		-- tyre roll / wind: a low rush that grows with speed (louder on loose ground)
		local f = math.clamp(speed / 45, 0, 1)
		local w1 = car.wheels[1]
		local loose = w1 ~= nil and LOOSE[w1.surface] ~= nil
		local roll = if speed < 0.5 then 0 else (0.03 + 0.3 * f) * (if loose then 1.3 else 1)
		v.wind.Volume = approach(v.wind.Volume, roll * (if isLocal then 1 else 0.75), 6, dt)
		v.wind.PlaybackSpeed = 0.5 + 0.45 * f
		-- freewheel ratchet while coasting, soft chain ticks (twice a crank turn) while pedalling
		local rate, vol = 0, 0
		if speed > 0.8 then
			if car.cadence <= 0 then
				local w = car.wheels[#car.wheels]
				local rev = speed / (TAU * (if w then w.radius else 1))
				rate, vol = math.min(rev * 6, TICK_MAX_RATE), 0.1
			else
				rate, vol = car.cadence / math.pi, 0.04 + 0.04 * car.effort
			end
		end
		v.tickAcc += rate * dt
		if v.tickAcc >= 1 then
			v.tickAcc = math.min(v.tickAcc - 1, 1)
			local t = v.tick
			t.Volume = vol * (if isLocal then 1 else 0.7)
			t.PlaybackSpeed = 2.3 + math.random() * 0.3
			t.TimePosition = 0
			t:Play()
			v.tickLeft = TICK_LEN
		end
		if v.tickLeft > 0 then
			v.tickLeft -= dt
			if v.tickLeft <= 0 then
				v.tick:Stop()
			end
		end
		return
	end
	local sp = car.spec
	local p = if sp then sp.sound else DEFAULT_VOICE
	local span = math.max(car.redlineRpm - car.idleRpm, 1)
	local x = math.clamp((car.rpm - car.idleRpm) / span, 0, 1.08)
	-- fuel-cut stutter (EngineVoice.LIMITER_HZ) while on the limiter
	local cut = car.limiter and math.floor(clock * EngineVoice.LIMITER_HZ) % 2 == 0
	local m = EngineVoice.mix(p, x, car.throttle, cut, isLocal, voiceMix)
	-- the helicopter is silent with its rotor stopped and comes up as it spools
	local gain = if car.heli then smoothstep(0, HELI_VOICE_FROM, car.rotor) else 1
	v.low.Volume = m.low * gain
	v.high.Volume = m.high * gain
	v.edge.Volume = m.edge * gain
	v.low.PlaybackSpeed = m.pitch
	v.high.PlaybackSpeed = m.pitch
	v.edge.PlaybackSpeed = m.edgePitch
	if p.chop > 0 then
		local hz = EngineVoice.chopHz(p, car.rpm)
		setChop(v.lowFX, m.chopDepth, hz)
		setChop(v.highFX, m.chopDepth, hz)
	end
	-- a whisper of wind in fast cars, mostly for the cockpit view
	local f = math.clamp(speed / 160, 0, 1)
	v.wind.Volume = if isLocal then 0.18 * f * f else 0
	v.wind.PlaybackSpeed = 0.8 + 0.4 * f
	local sq = v.squeal
	if sq then
		local s = if car.heli then 0 else math.clamp((car.squeal - 0.3) / 0.5, 0, 1)
		sq.Volume = approach(sq.Volume, 0.55 * s, 14, dt)
		sq.PlaybackSpeed = 0.92 + 0.16 * s
	end
end

------------------------------------------------------------------------------------------------
-- Frame loop

local voiceTimer = 0

local function step(dt: number)
	dt = math.min(dt, 0.1)
	clock += dt
	local cam = workspace.CurrentCamera
	local camPos = if cam then cam.CFrame.Position else Vector3.zero
	local getter = localTelemetry
	local tel = if getter then getter() else nil

	for _, rig in pops do
		if rig.timer > 0 then
			rig.timer -= dt
			if rig.timer <= 0 then
				local l = rig.light
				if l then
					l.Enabled = false
				end
			end
		end
		local s = rig.sound
		if s and rig.soundTimer > 0 then
			rig.soundTimer -= dt
			-- hold the crack, then fade it fast so the long sample tail never plays
			s.Volume = POP_VOLUME * math.clamp(rig.soundTimer / (POP_LEN * 0.5), 0, 1)
			if rig.soundTimer <= 0 then
				s:Stop()
			end
		end
	end

	for _, car in cars do
		local chassis = car.chassis
		if not chassis.Parent then
			-- streamed out: out of range, so its voice goes at the next assignVoices
			car.dist = math.huge
			continue
		end
		local isLocal = car.model == localModel
		if car.rotors then
			stepRotors(car, dt)
		end
		car.dist = if isLocal then -1 else (chassis.Position - camPos).Magnitude
		if car.dist > SPIN_RANGE then
			car.full = false
			releaseRigs(car)
			releaseThruster(car)
			local disc = car.disc
			if disc and disc.Transparency < 1 then
				disc.Transparency = 1
			end
			if car.posed then
				-- out of range: hand the rider back to the Animator until it comes back
				car.posed = false
				local rig = car.rider
				if rig then
					pcall(RiderRig.release, rig)
				end
			end
			-- keep the frame-to-frame baselines fresh, so a car coming back into range doesn't
			-- read a stale speed / vertical velocity as a landing (sparks) or an upshift (pop)
			local v = chassis.AssemblyLinearVelocity
			car.prevVy = v.Y
			car.prevSpeed = v:Dot(chassis.CFrame.LookVector)
			continue
		end
		car.full = isLocal or car.dist <= FULL_RANGE
		if isLocal and tel then
			stepLocal(car, tel)
		else
			stepRemote(car, dt)
		end
		if car.bike then
			car.posed = true -- the joints follow in PreSimulation (poseBikes)
		else
			applyJoints(car)
		end
		if car.heli then
			-- rotors, no tyre marks, sparks or thrusters
			stepHeli(car, dt)
			releaseRigs(car)
			continue
		end
		if car.full then
			wheelFX(car, dt)
		else
			releaseRigs(car)
		end
		landing(car, dt)
		updateThruster(car)
	end
	stepGhosts(dt, camPos)

	voiceTimer += dt
	if voiceTimer >= VOICE_PERIOD then
		voiceTimer = 0
		assignVoices()
	end
	for _, v in voices do
		if v.car then
			updateVoice(v, dt)
		end
	end
end

-- Bikes: wheels, body lean, crank, pedals and the rider, written after the Animator has stepped
-- (see the header) from the state step() worked out in PreRender.
local function poseBikes(dt: number)
	dt = math.min(dt, 0.1)
	local getter = localTelemetry
	local tel = if getter then getter() else nil
	for _, car in cars do
		if car.bike and car.posed and car.chassis.Parent then
			applyJoints(car)
			if car.pedal then
				stepCrank(car, dt, if car.model == localModel then tel else nil)
			end
			poseRider(car, dt)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Public API

local initialised = false

function VehicleFX.init()
	if initialised then
		return
	end
	initialised = true
	buildVoices()
	buildFlashRigs()
	task.spawn(function()
		-- a timeout keeps the 5 s "Infinite yield" warning quiet while the server boots
		local folder = workspace:WaitForChild("Vehicles", math.huge) :: Instance
		local exclude: { Instance } = { folder }
		castParams.FilterDescendantsInstances = exclude
		folder.ChildAdded:Connect(addCar)
		folder.ChildRemoved:Connect(function(child: Instance)
			if child:IsA("Model") then
				removeCar(child)
			end
		end)
		for _, child in folder:GetChildren() do
			addCar(child)
		end
	end)
	RunService.PreRender:Connect(step)
	RunService.PreSimulation:Connect(poseBikes)
	Players.LocalPlayer.CharacterRemoving:Connect(function()
		localModel = nil
		localTelemetry = nil
	end)
end

-- The car the local player is driving; its visuals follow the physics telemetry.
function VehicleFX.setLocal(model: Model?, telemetry: (() -> VehiclePhysics.Telemetry?)?)
	localModel = model
	localTelemetry = telemetry
	if model and not carByModel[model] then
		addCar(model)
	end
end

return VehicleFX
