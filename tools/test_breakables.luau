--!strict
-- Breakable props (Config/Breakables): the speed a car gives up by prop and car weight, and the
-- server's hit checks. From the repo root: luau tools/test_breakables.luau
local B = require("../src/shared/Config/Breakables")

local failures = 0
local checks = 0
local function check(ok: boolean, what: string)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. what)
	end
end
local function near(a: number, b: number, tol: number): boolean
	return math.abs(a - b) <= tol
end

-- the owner's picks: a Rental Kart (165 kg with its driver) loses about 1 % on a bush, 5 % on a
-- bench and 15 % on a lamp post; heavier cars lose less
local KART, F1 = 165, 798
check(near(B.speedLoss(KART, "Bush"), 0.01, 0.004), ("kart bush %.3f"):format(B.speedLoss(KART, "Bush")))
check(near(B.speedLoss(KART, "Hedge"), 0.01, 0.004), "kart hedge")
check(near(B.speedLoss(KART, "Bench"), 0.05, 0.01), ("kart bench %.3f"):format(B.speedLoss(KART, "Bench")))
check(near(B.speedLoss(KART, "Lamp"), 0.15, 0.01), ("kart lamp %.3f"):format(B.speedLoss(KART, "Lamp")))
for kind in B.Kinds do
	check(B.speedLoss(F1, kind) < B.speedLoss(KART, kind), "heavier car loses less: " .. kind)
	check(B.speedLoss(KART, kind) > 0 and B.speedLoss(KART, kind) < 0.2, "loss in range: " .. kind)
end
check(B.speedLoss(KART, "Nothing") == 0, "unknown kind loses nothing")
check(B.speedLoss(KART, "Lamp") > B.speedLoss(KART, "Bench") and B.speedLoss(KART, "Bench") > B.speedLoss(KART, "Bush"), "lamp > bench > bush")

-- server checks: near enough, fast enough, honest speed
local CAP = 50 * 1.35 + 20 -- the Rental Kart's speed-guard cap
check((B.plausible(4, 1, 30, 30, CAP)), "a plain hit passes")
check(not (B.plausible(4, 1, 30, B.MIN_SPEED * 0.5, CAP)), "too slow is refused")
check(not (B.plausible(4, 1, 30, CAP + 1, CAP)), "a claim over the car's speed cap is refused")
check((B.plausible(12.5, 1, 0, 37, CAP)), "a car the server still sees stopped (lag) may hit at 37 (seen in Studio)")
check(not (B.plausible(200, 1, 30, 30, CAP)), "a prop far from the car is refused")
check((B.plausible(1 + B.REACH + 30 * B.LAG - 0.1, 1, 30, 30, CAP)), "the reach allows half a second of travel")
check(not (B.plausible(0 / 0, 1, 30, 30, CAP)), "NaN is refused")
-- the reach comes from the server's speed: a made-up claim cannot stretch it (a parked or
-- creeping car with a claimed 250 studs/s breaking props 150 studs away)
local FAST_CAP = 185 * 1.35 + 20
check(not (B.plausible(100, 2, 0, 250, FAST_CAP)), "a stopped car claiming 250 cannot reach 100 studs")
check(not (B.plausible(60, 2, 5, 250, FAST_CAP)), "a car creeping at 5 claiming 250 cannot reach 60 studs")
check(not (B.plausible(2 + B.REACH + (5 + B.LAG_GAIN) * B.LAG + 0.1, 2, 5, 250, FAST_CAP)), "the claim adds at most LAG_GAIN to the reach")
check((B.plausible(2 + B.REACH + (5 + B.LAG_GAIN) * B.LAG - 0.1, 2, 5, 250, FAST_CAP)), "a car speeding up still gets LAG_GAIN of its claim")
check((B.plausible(2 + B.REACH + 180 * B.LAG - 0.1, 2, 180, 185, FAST_CAP)), "a car the server sees at speed keeps its full reach")
-- the server's speed is held to the cap too: a client owns its chassis and can write any velocity
check(not (B.plausible(500, 2, 1e5, 9, FAST_CAP)), "a server speed of 100000 (a written velocity) cannot reach 500 studs")
check(not (B.plausible(2 + B.REACH + FAST_CAP * B.LAG + 1, 2, 5000, 9, FAST_CAP)), "the reach stops at the car's speed cap")
check((B.plausible(2 + B.REACH + FAST_CAP * B.LAG - 1, 2, 5000, 9, FAST_CAP)), "a car at its cap keeps the cap's reach")

-- the speed the server saw the car cover (trackSpeed): samples every TRACK_PERIOD, oldest first
local function track(from: { number }, vel: { number }, now: number): B.Track
	local out: B.Track = {}
	local t = now - B.TRACK_KEEP
	while t < now - 1e-9 do
		local dt = t - (now - B.TRACK_KEEP)
		table.insert(out, { t = t, p = { X = from[1] + vel[1] * dt, Y = from[2] + vel[2] * dt, Z = from[3] + vel[3] * dt } :: any })
		t += B.TRACK_PERIOD
	end
	return out
end
do
	local still = track({ 0, 2, 0 }, { 0, 0, 0 }, 10)
	local flat, climb = B.trackSpeed(still, { X = 0, Y = 2, Z = 0 } :: any, 10)
	check(flat == 0 and climb == 0, ("a car held in one spot reads as stopped (%.1f, %.1f)"):format(flat, climb))
	local moving = track({ 0, 2, 0 }, { 120, 0, 50 }, 10)
	flat, climb = B.trackSpeed(moving, { X = 120 * B.TRACK_KEEP, Y = 2, Z = 50 * B.TRACK_KEEP } :: any, 10)
	check(near(flat, 130, 0.5) and climb == 0, ("a car at 130 reads 130 (%.1f)"):format(flat))
	local diving = track({ 0, 100, 0 }, { 100, -60, 0 }, 10)
	flat, climb = B.trackSpeed(diving, { X = 100 * B.TRACK_KEEP, Y = 100 - 60 * B.TRACK_KEEP, Z = 0 } :: any, 10)
	check(near(flat, 100, 0.5) and near(climb, 60, 0.5), ("a diving car reads 100 flat, 60 down (%.1f, %.1f)"):format(flat, climb))
	flat, climb = B.trackSpeed(nil, { X = 0, Y = 0, Z = 0 } :: any, 10)
	check(flat == 0 and climb == 0, "no samples reads as stopped")
	flat = B.trackSpeed({ { t = 10, p = { X = 0, Y = 0, Z = 0 } :: any } }, { X = 500, Y = 0, Z = 0 } :: any, 10)
	check(flat == 0, "a sample from this very instant gives no speed")
end

-- height: the chassis must be about level with the prop, unless it really dropped onto it
check(B.plausibleHeight(0, 0, FAST_CAP), "a car level with the prop")
check(B.plausibleHeight(B.CLIMB - 0.1, 0, FAST_CAP), "a tall car's chassis a few studs over a hedge")
check(not B.plausibleHeight(100, 0, FAST_CAP), "a flyer 100 studs over the prop")
check(not B.plausibleHeight(985, 150, FAST_CAP), "a flyer 1000 studs up")
check(B.plausibleHeight(30, 60, FAST_CAP), "a car diving at 60 studs/s from 30 studs over the top")
check(not B.plausibleHeight(30, 0 / 0, FAST_CAP), "NaN climb is refused")

-- the rate limit: a car along a promenade hedge row (a lamp every 60 studs, a 48-stud hedge run
-- in 6-stud sections between them) breaks every prop it clips at speed
local function drive(speed: number, seconds: number): (number, number)
	local events: { { t: number, kind: string } } = {}
	local x = 0
	while x < speed * seconds do
		table.insert(events, { t = x / speed, kind = "Lamp" })
		for q = 0, 7 do
			local hx = x + 6 + (q + 0.5) * 6
			table.insert(events, { t = hx / speed, kind = "Hedge" })
		end
		x += 60
	end
	table.sort(events, function(a, b)
		return a.t < b.t
	end)
	local log: B.RateLog = {}
	local ok, refused = 0, 0
	for _, e in events do
		if e.t <= seconds then
			if B.rateAllow(log, e.t, e.kind) then
				ok += 1
			else
				refused += 1
			end
		end
	end
	return ok, refused
end
-- up to the fastest car in the game (Config/Vehicles: the Apex Hypercar, 200 studs/s since
-- 2026-12-03), and a little over it (the server lets a car run a few percent past its vmax)
local fastest = 0
for _, v in require("../src/shared/Config/Vehicles").List do
	if not v.flying then
		fastest = math.max(fastest, v.vmax)
	end
end
check(fastest >= 200, ("the fastest ground car is %d studs/s"):format(fastest))
for _, speed in { 67, 100, 120, 185, fastest, math.ceil(fastest * 1.05) } do
	local ok, refused = drive(speed, 10)
	check(refused == 0, ("hedge row at %d studs/s: %d refused of %d"):format(speed, refused, ok + refused))
end
-- spam is still refused: lamps over RATE, any kind over RATE_MAX_HITS
do
	local log: B.RateLog = {}
	local n = 0
	for i = 1, 200 do
		if B.rateAllow(log, i * 0.001, "Lamp") then
			n += 1
		end
	end
	check(n == B.RATE, ("lamp spam stops at RATE (%d)"):format(n))
	log = {}
	n = 0
	for i = 1, 400 do
		if B.rateAllow(log, i * 0.001, "Cone") then
			n += 1
		end
	end
	check(n <= B.RATE_MAX_HITS, ("cone spam stops at RATE_MAX_HITS (%d)"):format(n))
	check(B.rateAllow(log, 10, "Lamp"), "the budget comes back after the window")
end

-- timings the owner picked
check(B.DEBRIS_LIFE == 30 and B.RESPAWN == 180, "debris 30 s, back in 3 min")
check(B.MAX_DEBRIS_TOUCH <= B.MAX_DEBRIS, "phones get the smaller debris cap")

if failures > 0 then
	error(("breakables: %d of %d checks failed"):format(failures, checks))
end
print(("breakables: %d checks passed"):format(checks))
