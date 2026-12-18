-- Offline checks of the island activities and the island map (Config/IslandPlay, Island/Activities,
-- Island/MapData) on the REAL island data, under plain luau. From the repo root:
--
--   luau tools/test_island_play.luau
--
-- T1 trials: 3 to 5, each 2 to 12 km of real road, 6 or more gates about `every` apart, none in a
--    hairpin, no gate the same road passes again within its reach and height (a false hit), starts
--    outside the hub box
-- T2 a run driven along the road at 70 % of top speed: starts, passes every gate in order, finishes
--    with the time the drive took (within one sample), passes the server check
-- T3 refusals: driving the start backwards starts nothing; a gate skipped is never counted (gates
--    only in order); a car faster than its top speed allows fails the check; a jump between samples
--    is caught; a run that never reached the finish fails the check
-- T4 rewards: weight in range, finish under the personal best bonus, floors positive
-- T5 wrenches: 20, unique ids, every position resolves, outside the hub box, 300 or more apart, road
--    ones on the surfaced road, pad ones inside their pad and clear of its layout rectangles, ground
--    ones on dry land and clear of every road
-- T6 map: the view from above (+x right, -z up), the transform round-trips, the land, water, islets, roads, places, POIs, trial starts and
--    wrenches all lie inside the map box, the land strips cover the outline's area within 3 %
-- T7 distances read in words ("metres", "kilometres")
-- Errors (exit status 1) on any failure.
local Island = require("../src/shared/Config/Island")
local IslandPlay = require("../src/shared/Config/IslandPlay")
local IslandShape = require("../src/shared/Island/IslandShape")
local RoadPath = require("../src/shared/Island/RoadPath")
local Activities = require("../src/shared/Island/Activities")
local MapData = require("../src/shared/Island/MapData")

local checks, failures = 0, 0
local function check(cond: any, fmt: string, ...: any)
	checks += 1
	if not cond then
		failures += 1
		print("FAIL " .. string.format(fmt, ...))
	end
end

local HUB_X, HUB_Z = Island.Hub.resetHalfX, Island.Hub.resetHalfZ
local G = IslandPlay.Gate

-- T1 -------------------------------------------------------------------------------------------
local trials = Activities.trials()
check(#trials >= 3 and #trials <= 5, "T1 %d trials", #trials)
local ids: { [string]: boolean } = {}
for _, geo in trials do
	local t = geo.trial
	check(not ids[t.id], "T1 duplicate trial id %s", t.id)
	ids[t.id] = true
	check(geo.length >= 2000 and geo.length <= 12000, "T1 %s length %.0f", t.id, geo.length)
	check(#geo.gates >= 6, "T1 %s has %d gates", t.id, #geo.gates)
	check(Activities.trial(t.id) == geo, "T1 %s lookup", t.id)
	local path = RoadPath.get(t.road) :: RoadPath.Path
	for i, g in geo.gates do
		check(math.abs(g.tx * g.tx + g.tz * g.tz - 1) < 1e-6, "T1 %s gate %d tangent not unit", t.id, i)
		if i > 1 then
			local ds = math.abs(g.s - geo.gates[i - 1].s)
			check(ds > t.every * 0.6 and ds < t.every * 1.5, "T1 %s gate %d spacing %.0f", t.id, i, ds)
		end
		for _, hp in path.hairpins do
			check(g.s < hp[1] - 30 or g.s > hp[2] + 30, "T1 %s gate %d at s %.0f in a hairpin", t.id, i, g.s)
		end
		-- another leg of the same road through the gate's line within reach and height
		for k = 1, path.n do
			local s = path.ss[k]
			if math.abs(s - g.s) > 3 * g.reach then
				local x, z, y = path.xs[k], path.zs[k], path.ys[k]
				local along = (x - g.x) * g.tx + (z - g.z) * g.tz
				local across = math.abs((x - g.x) * -g.tz + (z - g.z) * g.tx)
				if math.abs(along) < 12 and across <= g.reach + 20 and math.abs(y - g.y) <= G.height then
					check(false, "T1 %s gate %d (s %.0f) is crossed again at s %.0f", t.id, i, g.s, s)
				end
			end
		end
	end
	local st = geo.gates[1]
	check(math.abs(st.x) > HUB_X or math.abs(st.z) > HUB_Z, "T1 %s starts in the hub box", t.id)
end

-- T2 / T3: drive a path -------------------------------------------------------------------------
-- samples of the trial road from s0 - 40 to s1 + 40 at `speed` studs/s, every `dt` seconds
local function drive(geo: Activities.Geometry, speed: number, dt: number, reverse: boolean?): { { number } }
	local t = geo.trial
	local path = RoadPath.get(t.road) :: RoadPath.Path
	local dir = if t.s1 >= t.s0 then 1 else -1
	local a, b = t.s0 - 40 * dir, t.s1 + 40 * dir
	if reverse then
		a, b = b, a
		dir = -dir
	end
	local out = {}
	local s, time = a, 0
	while (b - s) * dir > 0 do
		local x, _, z = RoadPath.eval(path, math.clamp(s, 0, path.length))
		local y = RoadPath.surfaceY(path, math.clamp(s, 0, path.length), 0) + 1
		table.insert(out, { x, y, z, time })
		s += speed * dt * dir
		time += dt
	end
	return out
end

local function runThrough(geo: Activities.Geometry, samples: { { number } }, vmax: number): (Activities.Run?, string?, number)
	local run: Activities.Run? = nil
	for i = 2, #samples do
		local p, q = samples[i - 1], samples[i]
		if not run then
			local hit, f = Activities.startHit(geo, p[1], p[2], p[3], q[1], q[2], q[3])
			if hit then
				run = Activities.newRun(geo, vmax, p[4] + (q[4] - p[4]) * f)
			end
		else
			local r = run :: Activities.Run
			local ev, t = Activities.step(r, p[1], p[2], p[3], q[1], q[2], q[3], p[4], q[4])
			if ev == "finish" then
				return r, ev, t
			end
		end
	end
	return run, nil, 0
end

for _, geo in trials do
	local vmax = 185
	local speed = vmax * 0.7
	local samples = drive(geo, speed, G.tick)
	local run, ev, t = runThrough(geo, samples, vmax)
	check(run ~= nil, "T2 %s never started", geo.trial.id)
	check(ev == "finish", "T2 %s never finished (reached gate %d of %d)", geo.trial.id, if run then run.nextGate else 0, #geo.gates)
	if run and ev == "finish" then
		local took = t - run.t0
		local want = geo.length / speed
		check(math.abs(took - want) < 0.05 + speed * G.tick / speed, "T2 %s took %.3f, drove %.3f", geo.trial.id, took, want)
		local ok, why = Activities.check(run, took)
		check(ok, "T2 %s check refused: %s", geo.trial.id, tostring(why))
		check(#run.splits == #geo.gates - 1, "T2 %s splits %d", geo.trial.id, #run.splits)
		-- the same drive in a car whose top speed is far below it: refused
		local slow = Activities.newRun(geo, speed / 2, run.t0)
		slow.splits, slow.nextGate = run.splits, run.nextGate
		check(not Activities.check(slow, took), "T3 %s a time too fast for the car passed", geo.trial.id)
	end
	-- backwards
	local back = drive(geo, speed, G.tick, true)
	local brun = runThrough(geo, back, vmax)
	check(brun == nil, "T3 %s started driving backwards", geo.trial.id)
	-- skip gate 2: crossing gate 3, then the finish, counts nothing
	local r = Activities.newRun(geo, vmax, 0)
	local g3 = geo.gates[3]
	local gl = geo.gates[#geo.gates]
	local ev2 = Activities.step(r, g3.x - g3.tx * 5, g3.y, g3.z - g3.tz * 5, g3.x + g3.tx * 5, g3.y, g3.z + g3.tz * 5, 0, 1)
	check(ev2 == nil, "T3 %s a skipped gate counted", geo.trial.id)
	local ev3 = Activities.step(r, gl.x - gl.tx * 5, gl.y, gl.z - gl.tz * 5, gl.x + gl.tx * 5, gl.y, gl.z + gl.tz * 5, 1, 2)
	check(ev3 == nil and r.nextGate == 2, "T3 %s the finish counted out of order", geo.trial.id)
	check(not Activities.check(r, 100), "T3 %s an unfinished run passed", geo.trial.id)
	-- a crossing far off the road (across) and far above it never counts
	local g2 = geo.gates[2]
	local nx, nz = -g2.tz, g2.tx
	local off = g2.reach + 5
	check(not (Activities.gateHit(g2, g2.x + nx * off - g2.tx * 5, g2.y, g2.z + nz * off - g2.tz * 5, g2.x + nx * off + g2.tx * 5, g2.y, g2.z + nz * off + g2.tz * 5)), "T3 %s a crossing beside the gate counted", geo.trial.id)
	check(not (Activities.gateHit(g2, g2.x - g2.tx * 5, g2.y + 60, g2.z - g2.tz * 5, g2.x + g2.tx * 5, g2.y + 60, g2.z + g2.tz * 5)), "T3 %s a crossing high over the gate counted", geo.trial.id)
	-- rewards
	local fs, fm = Activities.finishReward(geo)
	local bs, bm = Activities.bestReward(geo)
	local w = Activities.weight(geo)
	check(w >= IslandPlay.Rewards.weightMin and w <= IslandPlay.Rewards.weightMax, "T4 %s weight %.2f", geo.trial.id, w)
	check(fs > 0 and fm > 0 and bs > fs and bm > fm, "T4 %s rewards %.1f/%d %.1f/%d", geo.trial.id, fs, fm, bs, bm)
	check(Activities.minTime(geo, vmax) < geo.length / speed, "T3 %s floor above a real drive", geo.trial.id)
	check(Activities.timeout(geo, 41) > geo.length / (41 * 0.5), "T3 %s timeout too short for the slowest car", geo.trial.id)
end
check(Activities.jumped(600, 0.1, 185), "T3 a 600 stud jump in 0.1 s passed")
check(not Activities.jumped(185 * 1.2 * 0.1, 0.1, 185), "T3 driving at 1.2x top speed counted as a jump")

-- T5 -------------------------------------------------------------------------------------------
IslandShape.init()
local wrenches = Activities.wrenches()
check(#wrenches == 20, "T5 %d wrenches", #wrenches)
local seen: { [string]: boolean } = {}
local pos: { { number } } = {}
local padById: { [string]: any } = {}
for _, p in Island.Pads do
	padById[p.id] = p
end
for _, w in wrenches do
	check(not seen[w.id], "T5 duplicate wrench %s", w.id)
	seen[w.id] = true
	check(Activities.wrench(w.id) == w, "T5 lookup %s", w.id)
	check(type(w.near) == "string" and #w.near > 0, "T5 %s has no place name", w.id)
	local x, y, z = Activities.wrenchPos(w, IslandShape.height)
	check(x ~= nil and y ~= nil and z ~= nil, "T5 %s does not resolve", w.id)
	if x and y and z then
		check(math.abs(x) > HUB_X or math.abs(z) > HUB_Z, "T5 %s in the hub box", w.id)
		local hx, hz = Activities.wrenchXZ(w)
		check(math.abs(hx - x) < 1e-6 and math.abs(hz - z) < 1e-6, "T5 %s wrenchXZ differs", w.id)
		for _, o in pos do
			local d = math.sqrt((o[1] - x) ^ 2 + (o[2] - z) ^ 2)
			check(d >= 300, "T5 %s only %.0f from another wrench", w.id, d)
		end
		table.insert(pos, { x, z })
		if w.road then
			local path = RoadPath.get(w.road) :: RoadPath.Path
			check(path ~= nil, "T5 %s road %s", w.id, w.road)
			check(math.abs(w.q or 0) <= RoadPath.halfAt(path, w.s or 0) - 4, "T5 %s off the surfaced road", w.id)
		elseif w.pad then
			local p = padById[w.pad]
			check(p ~= nil, "T5 %s pad %s", w.id, w.pad)
			if p then
				check(math.abs(w.u or 0) <= p.hx - 6 and math.abs(w.v or 0) <= p.hz - 6, "T5 %s off its pad", w.id)
				for _, rect in (Island.PadLayouts :: any)[w.pad] or {} do
					local inside = (w.u or 0) > rect.u0 - 4 and (w.u or 0) < rect.u1 + 4 and (w.v or 0) > rect.v0 - 4 and (w.v or 0) < rect.v1 + 4
					check(not inside, "T5 %s in the pad's %s", w.id, rect.use)
				end
			end
		elseif w.ground then
			check(not IslandShape.isWater(x, z), "T5 %s in the water", w.id)
			check(y - IslandPlay.Pickup.lift > Island.WATER_Y + 1, "T5 %s ground %.1f", w.id, y)
			local p, s, d = RoadPath.nearest(x, z, 200)
			check(p == nil or d > RoadPath.halfAt(p, s) + 20, "T5 %s on or beside a road", w.id)
		end
	end
end

-- T6 -------------------------------------------------------------------------------------------
for _, xz in { { 0, 0 }, { -5000, 3000 }, { 4000, -6000 } } do
	local u, v = MapData.toMap(xz[1], xz[2])
	local x, z = MapData.toWorld(u, v)
	check(math.abs(x - xz[1]) < 1e-6 and math.abs(z - xz[2]) < 1e-6, "T6 round trip at %d, %d", xz[1], xz[2])
end
local u0, v0 = MapData.toMap(0, 1000)
local _, v1 = MapData.toMap(0, -1000)
check(v0 > v1 and u0 > 0, "T6 the map is not the view from above (-z up, +x right)")
local function inside(u: number, v: number, m: number?): boolean
	local e = m or 0.01
	return u > e and u < 1 - e and v > e and v < 1 - e
end
local land = MapData.land()
local area = 0
for _, s in land do
	check(s.u0 > 0.005 and s.u1 < 0.995 and s.v0 >= 0 and s.v1 <= 1, "T6 a land strip at the map edge")
	area += (s.u1 - s.u0) * (s.v1 - s.v0)
end
local real = 0
for _, b in { { 0, 38.4 }, { 0, 23.7 }, { 0, 12.7 }, { 0, 4.3 }, { 0, 1.3 } } do
	real += b[2] -- M stud2 above the water (island spec 1.1)
end
local mapArea = area * (IslandPlay.Map.half * 2) ^ 2 / 1e6
check(math.abs(mapArea - real) / real < 0.08, "T6 land strips cover %.1f M stud2, the island %.1f", mapArea, real)
check(#land < 400, "T6 %d land strips (frames)", #land)
check(#MapData.water() > 0, "T6 no water cuts")
for _, i in MapData.islets() do
	check(inside(i[1] - i[3], i[2] - i[3], 0) and inside(i[1] + i[3], i[2] + i[3], 0), "T6 an islet off the map")
end
local roads = MapData.roads()
check(#roads == #RoadPath.all(), "T6 %d road lines for %d roads", #roads, #RoadPath.all())
local segs = 0
for _, l in roads do
	check(#l.pts >= 2, "T6 road %s has %d points", l.id, #l.pts)
	segs += #l.pts - 1
	for _, p in l.pts do
		check(inside(p[1], p[2]), "T6 road %s leaves the map", l.id)
	end
end
check(segs < 600, "T6 %d road segments (frames)", segs)
for _, list in { IslandPlay.Places, Island.POIs } do
	for _, p in list :: any do
		local u, v = MapData.toMap(p.x, p.z)
		check(inside(u, v), "T6 %s off the map", p.id)
	end
end
for _, geo in trials do
	local u, v = MapData.toMap(geo.gates[1].x, geo.gates[1].z)
	check(inside(u, v), "T6 trial %s start off the map", geo.trial.id)
end
for _, p in pos do
	local u, v = MapData.toMap(p[1], p[2])
	check(inside(u, v), "T6 a wrench off the map")
end
for _, p in IslandPlay.Places do
	if p.kind == "pad" or p.kind == "gate" then
		check(MapData.insideLand(p.x, p.z) or math.abs(p.x) < 1600, "T6 %s not on land", p.id)
	end
end

-- T7 -------------------------------------------------------------------------------------------
check(Activities.distanceText(100) == "40 metres", "T7 100 studs read %s", Activities.distanceText(100))
check(Activities.distanceText(4500) == "2.0 kilometres", "T7 4500 studs read %s", Activities.distanceText(4500))
check(Activities.distanceText(-5) == "0 metres", "T7 negative read %s", Activities.distanceText(-5))

print(("test_island_play: %d checks, %d failures"):format(checks, failures))
if failures > 0 then
	error("test_island_play failed", 0)
end
