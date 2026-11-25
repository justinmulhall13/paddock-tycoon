--!strict
-- Engine voices: every engine vehicle's sound is data in its spec (VehicleSpecs `sound`, a
-- Profile), played by VehicleFX from the two engine loops in Config/Sounds (EngineLow,
-- EngineHigh). No other asset is used: the character comes from how the loops are played.
--
-- Three layers per car:
--   low   EngineLow, the body of the sound at low rpm
--   high  EngineHigh, cross-faded in between crossFrom and crossTo of the rpm span
--   edge  EngineHigh again, pitch-shifted by edgeOctave (2 = an octave up: a kart's buzz, a GP
--         car's scream; 0.5 = an octave down: a hypercar's sub rumble), fading in from edgeFrom
-- PlaybackSpeed runs idlePitch -> redlinePitch along the rpm span shaped by `curve` (above 1 holds
-- low, then screams near the top; below 1 rises early, a lazy big engine). On the low and high
-- layers: an EqualizerSoundEffect (eqLow / eqMid / eqHigh dB), a DistortionSoundEffect
-- (distortion, the rasp), a PitchShiftSoundEffect (pitchShift: the size of the engine without
-- changing how fast it revs) and a TremoloSoundEffect (chop: the putt of a few big cylinders at
-- low rpm, at chopRate Hz per 1000 rpm, capped at 20 Hz, gone by chopFade of the span, except the
-- chopHold share a helicopter's rotor beat keeps at every speed). `volume`
-- scales the whole voice (1 = a formula car), `throttleGain` how much louder the open throttle is.
--
-- Pure Luau (no Roblox types): VehicleFX reads it every frame, tools/test_engine_sound.luau checks
-- every profile is in range and every car sounds different from its neighbours in the ladder.
local EngineVoice = {}

export type Profile = {
	kind: string, -- engine family, for reading the data
	idlePitch: number, -- PlaybackSpeed at idle
	redlinePitch: number, -- PlaybackSpeed at the redline
	curve: number, -- exponent on the rpm fraction for the pitch rise
	volume: number, -- whole-voice level (1 = a formula car; 0 = silent, the bikes)
	throttleGain: number, -- 0..1: how much of the level only comes with the throttle open
	crossFrom: number, -- rpm fraction where the high layer starts taking over ...
	crossTo: number, -- ... and where it has
	edge: number, -- edge layer level at the redline (share of the voice)
	edgeOctave: number, -- PitchShift octave of the edge layer (0.5..2)
	edgeFrom: number, -- rpm fraction where the edge layer starts to come in
	eqLow: number, -- dB on the low and high layers (EqualizerSoundEffect, -20..10 here)
	eqMid: number,
	eqHigh: number,
	distortion: number, -- 0..1 DistortionSoundEffect.Level on the low and high layers
	pitchShift: number, -- PitchShiftSoundEffect.Octave on the low and high layers (1 = none)
	chop: number, -- 0..1 TremoloSoundEffect depth at idle
	chopRate: number, -- tremolo Hz per 1000 rpm (a firing-rate stand-in)
	chopFade: number, -- rpm fraction by which the chop has faded out
	chopHold: number, -- 0..1 share of the chop that never fades (a helicopter's blade beat)
}

-- Every field optional: missing ones take DEFAULT (a smooth, mid-pitched engine).
export type ProfileIn = {
	kind: string,
	idlePitch: number?,
	redlinePitch: number?,
	curve: number?,
	volume: number?,
	throttleGain: number?,
	crossFrom: number?,
	crossTo: number?,
	edge: number?,
	edgeOctave: number?,
	edgeFrom: number?,
	eqLow: number?,
	eqMid: number?,
	eqHigh: number?,
	distortion: number?,
	pitchShift: number?,
	chop: number?,
	chopRate: number?,
	chopFade: number?,
	chopHold: number?,
}

-- One frame's mix (VehicleFX reuses a single table: no per-frame allocation).
export type Mix = {
	pitch: number, -- PlaybackSpeed of the low and high layers
	low: number, -- Sound.Volume of each layer
	high: number,
	edge: number,
	edgePitch: number, -- PlaybackSpeed of the edge layer
	chopDepth: number, -- TremoloSoundEffect.Depth now (its Frequency: EngineVoice.chopHz)
}

local DEFAULT: Profile = {
	kind = "Default",
	idlePitch = 0.6,
	redlinePitch = 1.8,
	curve = 1,
	volume = 1,
	throttleGain = 0.38,
	crossFrom = 0.25,
	crossTo = 0.7,
	edge = 0,
	edgeOctave = 2,
	edgeFrom = 0.5,
	eqLow = 0,
	eqMid = 0,
	eqHigh = 0,
	distortion = 0,
	pitchShift = 1,
	chop = 0,
	chopRate = 0,
	chopFade = 0.5,
	chopHold = 0,
}
EngineVoice.DEFAULT = DEFAULT

-- The local car's voice level at full volume, and a remote car's (as VehicleFX always mixed it).
EngineVoice.LOCAL_LEVEL = 0.55
EngineVoice.REMOTE_LEVEL = 0.42
EngineVoice.MAX_CHOP_HZ = 20 -- TremoloSoundEffect.Frequency's top
EngineVoice.LIMITER_HZ = 18 -- fuel-cut stutter rate
EngineVoice.LIMITER_DIP = 0.4 -- level during the cut half of the stutter
-- Allowed ranges, checked by EngineVoice.problems (and kept inside what the effects accept).
EngineVoice.RANGES = {
	idlePitch = { 0.3, 1.6 },
	redlinePitch = { 0.8, 3 },
	curve = { 0.5, 2 },
	volume = { 0, 1.3 },
	throttleGain = { 0, 0.8 },
	crossFrom = { 0, 0.9 },
	crossTo = { 0.1, 1 },
	edge = { 0, 0.8 },
	edgeOctave = { 0.5, 2 },
	edgeFrom = { 0, 0.95 },
	eqLow = { -20, 10 },
	eqMid = { -20, 10 },
	eqHigh = { -20, 10 },
	distortion = { 0, 0.8 },
	pitchShift = { 0.5, 2 },
	chop = { 0, 0.9 },
	chopRate = { 0, 20 },
	chopFade = { 0.05, 1 },
	chopHold = { 0, 0.9 },
}

local FIELDS = {
	"idlePitch",
	"redlinePitch",
	"curve",
	"volume",
	"throttleGain",
	"crossFrom",
	"crossTo",
	"edge",
	"edgeOctave",
	"edgeFrom",
	"eqLow",
	"eqMid",
	"eqHigh",
	"distortion",
	"pitchShift",
	"chop",
	"chopRate",
	"chopFade",
	"chopHold",
}
EngineVoice.FIELDS = FIELDS

-- A full profile from a partial one (missing fields from DEFAULT).
function EngineVoice.profile(p: ProfileIn): Profile
	local src = p :: any
	local out: any = { kind = p.kind }
	for _, f in FIELDS do
		local v = src[f]
		out[f] = if type(v) == "number" then v else (DEFAULT :: any)[f]
	end
	return out :: Profile
end

-- What is wrong with a profile (empty when it is fine): a field out of its range, or a cross-fade
-- or pitch span the wrong way round.
function EngineVoice.problems(p: Profile): { string }
	local out = {}
	local src = p :: any
	for _, f in FIELDS do
		local r = (EngineVoice.RANGES :: any)[f]
		local v = src[f]
		if type(v) ~= "number" or v ~= v or v < r[1] or v > r[2] then
			table.insert(out, ("%s %s outside %s..%s"):format(f, tostring(v), tostring(r[1]), tostring(r[2])))
		end
	end
	if p.crossTo <= p.crossFrom then
		table.insert(out, "crossTo must be above crossFrom")
	end
	if p.redlinePitch <= p.idlePitch then
		table.insert(out, "redlinePitch must be above idlePitch")
	end
	return out
end

local function smoothstep(a: number, b: number, x: number): number
	local t = math.clamp((x - a) / math.max(b - a, 1e-6), 0, 1)
	return t * t * (3 - 2 * t)
end

function EngineVoice.newMix(): Mix
	return { pitch = 1, low = 0, high = 0, edge = 0, edgePitch = 1, chopDepth = 0 }
end

-- PlaybackSpeed of the low and high layers at rpm fraction x (0 idle, 1 redline, a little over 1
-- at the limiter).
function EngineVoice.pitchAt(p: Profile, x: number): number
	local u = math.max(x, 0) ^ p.curve
	return p.idlePitch + (p.redlinePitch - p.idlePitch) * u
end

-- Fills `out` for rpm fraction x (VehicleFX: (rpm - idle) / (redline - idle), up to 1.08), the
-- throttle (0..1), whether this frame is in the limiter's cut, and whether the car is the local
-- player's. Returns `out`.
function EngineVoice.mix(p: Profile, x: number, throttle: number, cut: boolean, isLocal: boolean, out: Mix): Mix
	local level = (if isLocal then EngineVoice.LOCAL_LEVEL else EngineVoice.REMOTE_LEVEL) * p.volume
	level *= (1 - p.throttleGain) + p.throttleGain * math.clamp(throttle, 0, 1)
	local pitch = EngineVoice.pitchAt(p, x)
	if cut then
		level *= EngineVoice.LIMITER_DIP
		pitch *= 0.97
	end
	local hi = smoothstep(p.crossFrom, p.crossTo, x)
	local edgeIn = smoothstep(p.edgeFrom, 1, x) * p.edge
	local body = level * (1 - edgeIn * 0.75) -- the edge takes most of its room from the body
	out.pitch = pitch
	out.low = body * (1 - hi * 0.85)
	out.high = body * (0.15 + hi * 0.85)
	out.edge = level * edgeIn
	out.edgePitch = pitch
	local fade = math.max(1 - smoothstep(0, p.chopFade, x), p.chopHold)
	out.chopDepth = p.chop * fade
	return out
end

-- Tremolo rate for an engine at `rpm` (Hz, capped at MAX_CHOP_HZ; at least 1 so the effect is valid).
function EngineVoice.chopHz(p: Profile, rpm: number): number
	return math.clamp(p.chopRate * rpm / 1000, 1, EngineVoice.MAX_CHOP_HZ)
end

-- How far apart two voices sound, in "just noticeable" steps: each feature's difference over the
-- step a player hears, combined as a distance. Pitches compare as ratios (semitones), the EQ in dB.
local function semis(a: number, b: number): number
	return 12 * math.abs(math.log(a / b, 2))
end
function EngineVoice.distance(a: Profile, b: Profile): number
	local d = {
		semis(a.idlePitch, b.idlePitch) / 1.0,
		semis(a.redlinePitch, b.redlinePitch) / 1.0,
		math.abs(a.curve - b.curve) / 0.15,
		math.abs(a.volume - b.volume) / 0.12,
		math.abs(a.edge - b.edge) / 0.1,
		(if a.edge > 0 or b.edge > 0 then semis(a.edgeOctave, b.edgeOctave) / 6 else 0),
		math.abs(a.eqLow - b.eqLow) / 3,
		math.abs(a.eqMid - b.eqMid) / 3,
		math.abs(a.eqHigh - b.eqHigh) / 3,
		math.abs(a.distortion - b.distortion) / 0.08,
		semis(a.pitchShift, b.pitchShift) / 1.5,
		math.abs(a.chop - b.chop) / 0.12,
		math.abs(a.chopHold - b.chopHold) / 0.12,
	}
	local s = 0
	for _, v in d do
		s += v * v
	end
	return math.sqrt(s)
end

------------------------------------------------------------------------------------------------
-- Cars this client only sees from the outside (other players' cars, the AI rivals and plot AI
-- drivers): VehicleFX estimates what their physics would report.

-- Whether a car's engine is heard at all: the local car always; any other one only with someone
-- in it (`occupied`: its DriverSeat's Occupant; nil when the seat is not known, heard as before).
-- A parked car is switched off, except a helicopter whose rotor is still spooling down.
function EngineVoice.heard(isLocal: boolean, occupied: boolean?, heli: boolean, rotor: number): boolean
	if isLocal or occupied ~= false then
		return true
	end
	return heli and rotor > 0.01
end

-- Throttle (0..1) estimated from the forward acceleration (studs/s^2) and speed (studs/s): a
-- little on to hold a cruise, none standing still (an idling engine, as the local car's).
function EngineVoice.remoteThrottle(accel: number, speed: number): number
	return math.clamp(accel / 10 + 0.2 * math.clamp(math.abs(speed) / 5, 0, 1), 0, 1)
end

-- Skid (0..1: squeal, marks, smoke) of a tyre seen only as a rigid body: its slip angle from the
-- contact patch's velocity (`lat` across the wheel, `lon` along it, studs/s) over the tyre's peak
-- slip angle (VehicleSpecs.peakSlip(spec.tyre.lat), radians), on the local physics' mapping
-- (VehiclePhysics: (rho - 0.9) / 0.8), so a tyre squeals on every screen at the same point: past
-- its grip, not merely at speed in a bend. `lon` has a floor (the physics' low-speed blend) and
-- a slow sideways creep stays quiet, so replication jitter on a stopped car never squeals.
EngineVoice.SLIP_SPEED_FLOOR = 4 -- studs/s (VehiclePhysics V_LO is 1.5 m/s)
EngineVoice.SLIP_QUIET = 2 -- studs/s sideways below which nothing squeals (full from twice this)
function EngineVoice.remoteSkid(lat: number, lon: number, peakSlip: number): number
	local side = math.abs(lat)
	if side <= EngineVoice.SLIP_QUIET then
		return 0
	end
	local alpha = math.atan2(side, math.max(math.abs(lon), EngineVoice.SLIP_SPEED_FLOOR))
	local skid = (alpha / math.max(peakSlip, 1e-3) - 0.9) / 0.8
	skid *= math.min(1, (side - EngineVoice.SLIP_QUIET) / EngineVoice.SLIP_QUIET)
	return math.clamp(skid, 0, 1)
end

return EngineVoice
