--!strict
-- Engine voices (Vehicle/EngineVoice, the `sound` profile in every VehicleSpecs spec):
--   luau tools/test_engine_sound.luau
-- The owner (2026-11-22): "The Go Kart sounds like a Bugatti not a go kart. Each car should have a
-- slightly different sound." Checks that every profile is in range, that every engine vehicle
-- sounds noticeably different from its neighbours in the ladder (and from every other one), and the
-- character each was given: karts small, buzzy, raspy and quiet; the junior formulas smoother up the
-- ladder; the GP cars screaming higher up it; the Hypercar deep and big; the bicycles silent; the
-- Grand Prix Motorbike a high-revving four-cylinder (revs past every car but the GP-1 Champion,
-- rasp over the smooth formula cars, unlike the Formula 4's mellow four); the Sky Shuttle a rotor
-- beat (its chop held at full rotor speed) over a turbine whine.
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")
local EngineVoice = require("../src/shared/Vehicle/EngineVoice")
local Vehicles = require("../src/shared/Config/Vehicles")

local NEIGHBOUR_MIN = 3 -- just-noticeable steps between ladder neighbours
local PAIR_MIN = 2 -- and between any two engine vehicles

local failures: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failures, what)
	end
end

local engines: { string } = {}
local P: { [string]: EngineVoice.Profile } = {}
for _, v in Vehicles.List do
	local spec = VehicleSpecs.get(v.id)
	local p = spec.sound
	P[v.id] = p
	for _, why in EngineVoice.problems(p) do
		check(false, ("%s: %s"):format(v.id, why))
	end
	if spec.kind == "Bike" and spec.engine.rider then
		check(p.volume == 0, ("%s: a bicycle has no engine, its voice must be silent (volume %.2f)"):format(v.id, p.volume))
	else
		table.insert(engines, v.id)
	end
end

-- distinct voices
local lines: { string } = {}
for i, id in engines do
	local nxt = engines[i + 1]
	if nxt then
		local d = EngineVoice.distance(P[id], P[nxt])
		check(d >= NEIGHBOUR_MIN, ("%s and %s sound too alike: %.1f steps (want %d)"):format(id, nxt, d, NEIGHBOUR_MIN))
		table.insert(lines, ("%s-%s %.1f"):format(id, nxt, d))
	end
	for j = i + 1, #engines do
		local other = engines[j]
		local d = EngineVoice.distance(P[id], P[other])
		check(d >= PAIR_MIN, ("%s and %s sound too alike: %.1f steps (want %d)"):format(id, other, d, PAIR_MIN))
	end
end

-- character
local karts: { string }, cars: { string } = {}, {}
for _, id in engines do
	if VehicleSpecs.get(id).kind == "Kart" then
		table.insert(karts, id)
	elseif VehicleSpecs.get(id).heli then
		-- the helicopter has its own character (below), not a car's
		local p = P[id]
		check(p.chopHold > 0.4 and p.chop > 0.5, ("%s: a rotor beats at every speed (chop %.2f, held %.2f)"):format(id, p.chop, p.chopHold))
		check(p.edge > 0.2 and p.edgeOctave > 1 and p.edgeFrom < 0.2, ("%s: the turbine whines an octave up from the start"):format(id))
		local hz = EngineVoice.chopHz(p, VehicleSpecs.get(id).engine.redlineRpm)
		check(hz >= 10 and hz <= EngineVoice.MAX_CHOP_HZ, ("%s: blade beat %.1f Hz at full rotor speed (want 10..20)"):format(id, hz))
	else
		table.insert(cars, id)
	end
end
for _, k in karts do
	local pk = P[k]
	check(pk.eqLow < 0 and pk.distortion >= 0.4 and pk.pitchShift > 1 and pk.edgeOctave > 1, ("%s: a kart is light (lows cut), raspy (distortion 0.4+) and small (pitched up)"):format(k))
	for _, c in cars do
		local pc = P[c]
		check(pk.volume < pc.volume, ("%s should be quieter than %s (%.2f vs %.2f)"):format(k, c, pk.volume, pc.volume))
		check(pk.idlePitch > pc.idlePitch, ("%s should idle higher than %s"):format(k, c))
		check(pk.distortion > pc.distortion, ("%s should be raspier than %s"):format(k, c))
	end
end
local smooth = { "F4", "F3", "F2", "F1", "F1Evo", "F1Champion" }
for i = 2, #smooth do
	local a, b = P[smooth[i - 1]], P[smooth[i]]
	check(b.distortion < a.distortion or (b.distortion == 0 and a.distortion == 0), ("%s should be smoother than %s"):format(smooth[i], smooth[i - 1]))
	check(b.redlinePitch > a.redlinePitch, ("%s should rev higher than %s"):format(smooth[i], smooth[i - 1]))
end
local champ = P.F1Champion
local hyper = P.Hypercar
for _, c in cars do
	if c ~= "F1Champion" then
		check(champ.redlinePitch > P[c].redlinePitch, ("F1Champion should scream highest (%s %.2f)"):format(c, P[c].redlinePitch))
	end
	if c ~= "Hypercar" then
		check(hyper.redlinePitch < P[c].redlinePitch and hyper.idlePitch < P[c].idlePitch, ("Hypercar should be the deepest (%s)"):format(c))
		check(hyper.eqLow > P[c].eqLow and hyper.volume > P[c].volume, ("Hypercar should be the biggest and loudest (%s)"):format(c))
	end
end
check(hyper.edgeOctave < 1, "Hypercar: its edge layer is a sub octave")
-- the motorbike's screaming four: revs higher than the GP-1 and the Formula 2 either side of it on
-- the ladder, raspier than both, and well apart from the Formula 4's four-cylinder
local moto = P.Moto
if moto then
	for _, c in { "F2", "F1", "F4" } do
		check(moto.redlinePitch > P[c].redlinePitch, ("Moto should rev higher than %s (%.2f vs %.2f)"):format(c, moto.redlinePitch, P[c].redlinePitch))
	end
	check(moto.distortion > P.F2.distortion and moto.distortion > P.F1.distortion, "Moto should be raspier than the Formula 2 and the GP-1")
	check(EngineVoice.distance(moto, P.F4) >= 2 * NEIGHBOUR_MIN, ("Moto and F4 (both four-cylinders) sound too alike: %.1f steps"):format(EngineVoice.distance(moto, P.F4)))
	check(moto.volume > 0, "Moto: a motorbike has an engine, its voice must not be silent")
end

-- the mix every frame: levels in range, pitch on its curve, the chop gone at high rpm
local mix = EngineVoice.newMix()
for _, id in engines do
	local p = P[id]
	local last = -math.huge
	for i = 0, 27 do
		local x = i / 25
		for _, thr in { 0, 1 } do
			EngineVoice.mix(p, x, thr, false, true, mix)
			check(mix.low >= 0 and mix.high >= 0 and mix.edge >= 0, ("%s: negative level at x %.2f"):format(id, x))
			check(mix.low + mix.high + mix.edge <= 1.3 * EngineVoice.LOCAL_LEVEL * p.volume + 1e-6, ("%s: too loud at x %.2f"):format(id, x))
		end
		check(mix.pitch >= last - 1e-9, ("%s: pitch falls as the revs rise (x %.2f)"):format(id, x))
		last = mix.pitch
	end
	EngineVoice.mix(p, 1, 1, false, true, mix)
	check(math.abs(mix.pitch - p.redlinePitch) < 1e-6, ("%s: pitch at the redline %.3f, want %.3f"):format(id, mix.pitch, p.redlinePitch))
	if p.chopHold > 0 then
		check(math.abs(mix.chopDepth - p.chop * p.chopHold) < 1e-6, ("%s: the held chop at the redline is %.2f"):format(id, mix.chopDepth))
	else
		check(mix.chopDepth < 1e-6, ("%s: still chopping at the redline"):format(id))
	end
	local full, cut = EngineVoice.mix(p, 1.05, 1, false, true, EngineVoice.newMix()), EngineVoice.mix(p, 1.05, 1, true, true, EngineVoice.newMix())
	check(cut.low + cut.high < full.low + full.high, ("%s: the limiter cut must dip the level"):format(id))
	check(EngineVoice.chopHz(p, 1e6) <= EngineVoice.MAX_CHOP_HZ and EngineVoice.chopHz(p, 0) >= 1, ("%s: tremolo rate out of range"):format(id))
end
EngineVoice.mix(P.RentalKart, 0, 0, false, true, mix)
check(mix.chopDepth > 0.4, "RentalKart: its single cylinder should putt at idle")

-- other players' cars and the AI (VehicleFX estimates from the outside)
check(EngineVoice.heard(true, false, false, 0), "the local car is always heard")
check(EngineVoice.heard(false, true, false, 0), "a car with a driver is heard")
check(EngineVoice.heard(false, nil, false, 0), "a car whose seat is unknown is heard")
check(not EngineVoice.heard(false, false, false, 0), "a parked car with nobody in it must be switched off")
check(EngineVoice.heard(false, false, true, 0.5), "a parked helicopter is heard while its rotor spools down")
check(not EngineVoice.heard(false, false, true, 0), "a parked helicopter is silent once its rotor stops")
check(EngineVoice.remoteThrottle(0, 0) == 0, "a car standing still idles with the throttle shut")
check(math.abs(EngineVoice.remoteThrottle(0, 30) - 0.2) < 1e-9, "a cruising car holds a little throttle")
check(EngineVoice.remoteThrottle(50, 30) == 1, "a hard-accelerating car is flat out")

-- a remote tyre squeals where the local physics' would (VehiclePhysics: skid = (|alpha| / ap -
-- 0.9) / 0.8, alpha = atan(vy / max(|vx|, 1.5 m/s))), whatever the speed
local MPS = VehicleSpecs.METERS_PER_STUD
local function localSkid(alpha: number, ap: number): number
	return math.clamp((math.abs(alpha) / ap - 0.9) / 0.8, 0, 1)
end
for _, id in engines do
	local spec = VehicleSpecs.get(id)
	if not spec.heli then
		local ap = VehicleSpecs.peakSlip(spec.tyre.lat)
		for _, kmh in { 60, 120, 200, 250, 300 } do
			local v = kmh / 3.6 / MPS -- studs/s
			for _, share in { 0.5, 0.7, 0.85, 1.2, 1.6 } do
				local alpha = share * ap
				local lat, lon = v * math.sin(alpha), v * math.cos(alpha)
				local remote = EngineVoice.remoteSkid(lat, lon, ap)
				local want = localSkid(alpha, ap)
				check(
					math.abs(remote - want) < 0.02,
					("%s: at %d km/h and %.2f of the peak slip a remote tyre skids %.2f, its own physics %.2f"):format(id, kmh, share, remote, want)
				)
			end
		end
		check(EngineVoice.remoteSkid(1, 0, ap) == 0, ("%s: a stopped car's jitter must not squeal"):format(id))
		check(EngineVoice.remoteSkid(12, 2, ap) > 0.9, ("%s: a slow sideways slide squeals"):format(id))
	end
end

print("ladder neighbours (just-noticeable steps): " .. table.concat(lines, ", "))
local rows: { string } = {}
for _, id in engines do
	local p = P[id]
	table.insert(rows, ("%-11s %-11s pitch %.2f-%.2f vol %.2f edge %.2fx%.1f eq %+d/%+d/%+d dist %.2f shift %.2f chop %.2f"):format(id, p.kind, p.idlePitch, p.redlinePitch, p.volume, p.edge, p.edgeOctave, p.eqLow, p.eqMid, p.eqHigh, p.distortion, p.pitchShift, p.chop))
end
print(table.concat(rows, "\n"))
if #failures > 0 then
	print(#failures .. " check(s) FAILED:")
	for _, f in failures do
		print("  " .. f)
	end
	error("engine sound tests failed")
end
print("all engine sound tests passed")
