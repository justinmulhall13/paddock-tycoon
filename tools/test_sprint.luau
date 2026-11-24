--!strict
-- Holding Shift round the Dirt Track oval sprints steadily (the owner, 2026-11-22: "the sprinting
-- feels really weird like when I hold shift it goes in and out of it").
--   luau tools/test_sprint.luau
--
-- Simulates a runner holding sprint round the centreline of the tier-0 oval for three laps, with
-- the server's cornering cap (Track/FootPace, 10 Hz as Services/Laps runs it) reaching the client
-- FootPace.LAG later, and the client's WalkSpeed taken at once. Two ways of applying the cap:
--   old  the server lowered the walk speed and guessed the sprint from the runner's speed (faster
--        than SPRINT_SEEN x the highest walk speed it set over the last three ticks); the client
--        multiplied whatever walk speed it had by SPRINT_MULT. Kept here only as the record of
--        the bug: it must surge.
--   new  the server puts the cap on the Humanoid (Progress.PACE_ATTR) and the client runs at
--        Progress.runSpeed(walk, canSprint, held, cap) (Controllers/Sprint).
-- A surge is the run speed turning from falling to rising (or back) by more than SURGE studs/s
-- within a tick. A steady sprint surges only where each bend starts and ends.
local Shim = require("./lib/rbxshim")
local Spline = require("../src/shared/Util/Spline")
local TrackPath = require("../src/shared/Track/TrackPath")
local FootPace = require("../src/shared/Track/FootPace")
local Progress = require("../src/shared/Config/Progress")
local Catalog = require("../src/shared/Config/Catalog")

Shim.install(Spline.frames)
Shim.install(TrackPath.get)
do
	-- TrackPath keys its cache on the origin's yaw; the shim CFrame has no ToOrientation
	local mt: any = getmetatable(Shim.CFrame.new())
	local old: any = mt.__index
	mt.__index = function(t: any, k: string): any
		if k == "ToOrientation" then
			return function(c: any): (number, number, number)
				local lv = c.LookVector
				return 0, math.atan2(-lv.X, -lv.Z), 0
			end
		end
		if type(old) == "function" then
			return (old :: (any, string) -> any)(t, k)
		end
		return old[k]
	end
end

local path = TrackPath.get(Shim.CFrame.new(), 0)
local frames = path.frames
local n = #frames

local TICK = 0.1 -- Services/Laps
local DT = 1 / 60
local LAPS = 3
local SURGE = 0.5 -- studs/s
local SPRINT_SEEN = 1.15 -- the old guess (Services/Laps before 2026-11-22)
local HUM_ACCEL = 80 -- studs/s^2: a humanoid gets to a new WalkSpeed in a fraction of a second
-- Two networks: Studio (Play solo: what the server writes reaches the client at once, and the
-- server sees the runner's velocity at once) and online (FootPace.LAG to the client, the
-- velocity 0.1 s late). The old guess only broke on the fast one, which is where the owner plays.
type Net = { name: string, deliver: number, velLag: number }
local NETS: { Net } = {
	{ name = "Studio", deliver = 0.03, velLag = 0 },
	{ name = "online", deliver = FootPace.LAG, velLag = 0.1 },
}

-- every bend of the oval turns the same way: +lat towards its inside
local bendSign = 0
for _, f in frames do
	if math.abs(f.curvature) > FootPace.BEND then
		bendSign = if f.curvature > 0 then 1 else -1
		break
	end
end

type Run = { surges: number, maxOver: number, lapTime: number }

-- One runner at `walk` (the shoes' walk speed) holding sprint for LAPS laps, `inside` studs to the
-- inside of the centreline. old: the cap the old way (see the header).
local function run(walk: number, inside: number, old: boolean, net: Net): Run
	local top = Progress.runSpeed(walk, true, true)
	local lat = inside * bendSign
	local s, v = 0, walk
	local t, nextTick = 0, 0
	local pace: number? = nil
	local serverWalk = walk -- the walk speed the server has set (old)
	local seen: { number } = {}
	local queue: { { at: number, walk: number, cap: number? } } = {}
	local clientWalk, clientCap: number? = walk, nil
	local history: { number } = {} -- the runner's speed every frame (the server reads it late)
	local surges, lastDelta, tickV = 0, 0, v
	local maxOver = 0
	local length = path.length
	while s < LAPS * length do
		table.insert(history, v)
		if t >= nextTick then
			nextTick += TICK
			local seenV = history[math.max(1, #history - math.floor(net.velLag / DT + 0.5))]
			local idx = math.floor((s % length) / path.spacing) % n + 1
			local limit = FootPace.ahead(frames, idx, 1, lat, seenV, path.spacing)
			local p = math.min(top, limit, (pace or top) + FootPace.ACCEL * TICK)
			if old then
				table.insert(seen, serverWalk)
				if #seen > 3 then
					table.remove(seen, 1)
				end
				local ref = 0
				for _, w in seen do
					ref = math.max(ref, w)
				end
				local sprinting = seenV > ref * SPRINT_SEEN
				if p >= top - 0.05 then
					pace = nil
					serverWalk = walk
				else
					pace = p
					serverWalk = math.min(walk, if sprinting then p / Progress.SPRINT_MULT else p)
				end
				table.insert(queue, { at = t + net.deliver, walk = serverWalk, cap = nil })
			else
				pace = if p >= top - 0.05 then nil else p
				table.insert(queue, { at = t + net.deliver, walk = walk, cap = pace })
			end
			-- surges: the tick-to-tick change in speed turning round
			local d = v - tickV
			if math.abs(d) > SURGE then
				if lastDelta ~= 0 and (d > 0) ~= (lastDelta > 0) then
					surges += 1
				end
				lastDelta = d
			end
			tickV = v
		end
		while queue[1] and queue[1].at <= t do
			local m = table.remove(queue, 1) :: any
			clientWalk, clientCap = m.walk, m.cap
		end
		local target = Progress.runSpeed(clientWalk, true, true, clientCap)
		v += math.clamp(target - v, -HUM_ACCEL * DT, HUM_ACCEL * DT)
		local idx = math.floor((s % length) / path.spacing) % n + 1
		maxOver = math.max(maxOver, v - FootPace.cap(frames[idx].curvature, lat))
		s += v * DT
		t += DT
	end
	return { surges = surges, maxOver = maxOver, lapTime = t / LAPS }
end

local failures: { string } = {}
local function check(ok: boolean, what: string)
	if not ok then
		table.insert(failures, what)
	end
end

type Shoe = { name: string, walk: number }
local shoes: { Shoe } = {}
for _, it in Catalog.Items do
	local w = it.effects.walkSpeed
	if w then -- every pair of shoes (Running Shoes, the first, unlock the sprint)
		table.insert(shoes, { name = it.name, walk = w })
	end
end
table.sort(shoes, function(a: Shoe, b: Shoe): boolean
	return a.walk < b.walk
end)
check(#shoes >= 1, "no sprint shoes found in the catalog")

-- A lap has two bends, each a slow-down and a speed-up; FootPace.ahead's braking curve, stepped
-- frame by frame, adds a small blip or two where a bend starts or ends.
local NEW_MAX = 8 * LAPS
local lines: { string } = {}
local oldWorst = 0
for _, net in NETS do
	for _, sh in shoes do
		local top = Progress.runSpeed(sh.walk, true, true)
		for _, inside in { 0, 2, 4 } do
			local o = run(sh.walk, inside, true, net)
			local nw = run(sh.walk, inside, false, net)
			local what = ("%s, %s, %d studs inside"):format(net.name, sh.name, inside)
			check(nw.surges <= NEW_MAX, ("%s: the sprint surges %d times in %d laps (want at most %d)"):format(what, nw.surges, LAPS, NEW_MAX))
			-- the cap still holds the bends: online (where the old way worked) a lap is no quicker
			-- than it was, and nowhere does the runner get far past the cap (FootPace.LAG lets a
			-- runner into a bend a little fast)
			check(nw.maxOver <= 10, ("%s: %.1f studs/s over the cornering cap"):format(what, nw.maxOver))
			if net.name == "Studio" then
				oldWorst = math.max(oldWorst, o.surges)
			else
				check(nw.lapTime >= o.lapTime * 0.99, ("%s: lap %.2f s, quicker than the old cap's %.2f s"):format(what, nw.lapTime, o.lapTime))
			end
			table.insert(lines, ("%s (walk %.0f, sprint %.1f): surges in %d laps old %d, new %d; lap old %.2f s, new %.2f s"):format(what, sh.walk, top, LAPS, o.surges, nw.surges, o.lapTime, nw.lapTime))
		end
	end
end
-- the record of the bug: in Studio the old way surged over and over round the bends
check(oldWorst > 3 * NEW_MAX, ("the old cap should reproduce the surging in Studio (worst %d in %d laps)"):format(oldWorst, LAPS))
-- the step-off buffer on foot laps (owner, 2026-11-24): Services/Laps runs it at 10 Hz
do
	local TICK = 0.1
	-- one step off `secs` long, `over` studs past the edge, after `before` seconds off this lap
	local function step(secs: number, over: number, inside: boolean, before: number?): boolean
		local offFor, offTotal, void = 0, before or 0, false
		for _ = 1, math.floor(secs / TICK + 0.5) do
			local off, hard = FootPace.offTrack(over, inside)
			local v
			offFor, offTotal, v = FootPace.buffer(offFor, offTotal, off, hard, TICK)
			void = void or v
		end
		return void
	end
	check(not step(0.5, 1.5, true), "buffer: half a second 1.5 studs into a bend's infield counts")
	check(not step(1.0, 5, false), "buffer: a full second 5 studs off the outside counts")
	check(step(1.2, 5, false), "buffer: 1.2 s off the outside is void")
	check(step(0.1, FootPace.INSIDE_HARD + 0.5, true), "buffer: a cut deep into the infield is void at once")
	check(step(0.1, FootPace.VOID_HARD + 0.5, false), "buffer: far off the outside is void at once")
	check(not step(0.9, 2, true, 2.0), "buffer: steps off adding up to 2.9 s count")
	check(step(0.9, 2, true, 2.5), "buffer: steps off adding up to over 3 s are void")
	check(not step(5, FootPace.INSIDE, true) and not step(5, FootPace.VOID, false), "buffer: right on the limits is still on the track")
	table.insert(lines, ("step-off buffer: %.1f s a step, %.1f s a lap, void at once past %d studs inside / %d out"):format(FootPace.GRACE, FootPace.GRACE_LAP, FootPace.INSIDE_HARD, FootPace.VOID_HARD))
end
print(table.concat(lines, "\n"))
if #failures > 0 then
	print(#failures .. " check(s) FAILED:")
	for _, f in failures do
		print("  " .. f)
	end
	error("sprint tests failed")
end
print("all sprint tests passed")
