--!nocheck
-- The plot lap validator in Services/Laps (the anti-cheat that pays lap cash): the REAL source,
-- driven tick by tick (its own 10 Hz step, reached through a test hook) with a fake player whose
-- character root or car chassis follows the real TrackPath frames. The real Economy, LapTimes,
-- Progress, Vehicles, FootPace and LapRecord; stand-ins for PlayerData, Plots, PlotBuild,
-- RewardService and Net. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/laps.luau -a "$(cat src/server/Services/Laps.luau)"
--
-- Checks that cash and stats change only for valid laps: a clean car lap pays the right cash
-- (and the streak grows), an untidy one pays without the clean count, a record moves the best;
-- and every void path pays nothing: a jump ahead (teleport or cut), wandering off the track,
-- driving back and forth over the line (no lap and no "not counted" spam), a lap 1 ms under the
-- floor (the ideal lap x LAP_FLOOR for a car; Economy.minLapTime for a flying-car or foot lap,
-- which have no LapTimes row) while 1 ms over it counts, leaving the plot mid-lap and getting out
-- of the car mid-lap (the lap resets). Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Spline = require("../../src/shared/Util/Spline")
local TrackPath = require("../../src/shared/Track/TrackPath")
local FootPace = require("../../src/shared/Track/FootPace")
local Economy = require("../../src/shared/Config/Economy")
local LapTimes = require("../../src/shared/Config/LapTimes")
local Progress = require("../../src/shared/Config/Progress")
local Vehicles = require("../../src/shared/Config/Vehicles")
local LapRecord = require("../../src/shared/Util/LapRecord")

local USAGE = 'luau tools/services/laps.luau -a "$(cat src/server/Services/Laps.luau)"'
local HOOK = "Laps.__t = { step = step, newState = newState }"
local source = SvcLoad.source((...), "Laps", USAGE, HOOK)
local C = SvcLoad.checker("laps")
local check = C.check

Shim.install(Spline.frames)
Shim.install(TrackPath.get)
Shim.install(FootPace.ahead)
do
	-- TrackPath keys its cache on the origin's yaw; the shim CFrame has no ToOrientation
	local mt = getmetatable(Shim.CFrame.new())
	local old = mt.__index
	mt.__index = function(t, k)
		if k == "ToOrientation" then
			return function(c)
				local lv = c.LookVector
				return 0, math.atan2(-lv.X, -lv.Z), 0
			end
		end
		if type(old) == "function" then
			return old(t, k)
		end
		return old[k]
	end
end
local V3 = Shim.Vector3

local LAP_FLOOR = 0.75 -- Services/Laps
local WRAP = 18 -- Services/Laps WRAP_WINDOW
local TIER = 1 -- the Kart Circuit: on foot there it is a plain lap (no Dirt Track cornering cap)
local CAR = "F4"

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	stats = { laps = 0, cleanLaps = 0, playSeconds = 0 },
	bestLaps = {},
	bestLapCars = {},
})
local onPlot = {} -- [player] = false to stand them off the plot
local current = nil -- the player being stepped (Plots.contains reads their flag)
local plot = { origin = Shim.CFrame.new(), model = { SetAttribute = function() end } }
local towers = 0
local Laps = SvcLoad.load(source, "Laps", {
	sched = sched,
	stubs = {
		["Shared.Config.Economy"] = Economy,
		["Shared.Config.LapTimes"] = LapTimes,
		["Shared.Config.Progress"] = Progress,
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Track.TrackPath"] = TrackPath,
		["Shared.Track.FootPace"] = FootPace,
		["Shared.Util.LapRecord"] = LapRecord,
		["Shared.Net.Net"] = net,
		["Services.PlayerData"] = PD,
		["Services.Plots"] = {
			of = function(_p)
				return plot
			end,
			contains = function(_plot, _pos)
				return onPlot[current] ~= false
			end,
		},
		["Services.PlotBuild"] = {
			writeTower = function()
				towers += 1
			end,
		},
		["Services.RewardService"] = { check = function() end },
	},
})
local T = Laps.__t
assert(T and T.step and T.newState, "Laps test hook missing")
local path = TrackPath.get(Shim.CFrame.new(), TIER)
assert(TrackPath.get(Shim.CFrame.new(), TIER) == path, "TrackPath.get is not cached")
local frames = path.frames
local n = #frames
local width = path.track.width

local flyer
for _, v in Vehicles.List do
	if v.flying and not v.heli then
		flyer = v
	end
end
assert(flyer, "no flying car")
assert(LapTimes.Plot[TIER][flyer.id] == nil, "the flying car has a LapTimes row: the floor test needs another")

-- a fake player: Character with Humanoid and HumanoidRootPart, and a car they can sit in
local userSeq = 0
local function newRig(vehicleId)
	userSeq += 1
	local hum = { Health = 100, WalkSpeed = Progress.BASE_WALK, SeatPart = nil, attrs = {} }
	function hum:GetAttribute(k)
		return self.attrs[k]
	end
	function hum:SetAttribute(k, v)
		self.attrs[k] = v
	end
	local char = { attrs = {} }
	local root = { Position = V3.new(0, 0, 0), AssemblyLinearVelocity = V3.new(0, 0, 0), Parent = char }
	char.Humanoid, char.HumanoidRootPart = hum, root
	function char:FindFirstChildOfClass(cls)
		return if cls == "Humanoid" then hum else nil
	end
	function char:FindFirstChild(name)
		return if name == "HumanoidRootPart" then root elseif name == "Humanoid" then hum else nil
	end
	local player = { UserId = userSeq, Name = "P" .. userSeq, Parent = true, Character = char }
	local chassis = { Position = V3.new(0, 0, 0) }
	local car = { PrimaryPart = chassis, attrs = { IsVehicle = true, OwnerUserId = player.UserId, Mode = "Plot", VehicleId = vehicleId } }
	function car:GetAttribute(k)
		return self.attrs[k]
	end
	local seat = {
		FindFirstAncestorWhichIsA = function()
			return car
		end,
	}
	local rig = { player = player, hum = hum, root = root, car = car, seat = seat, st = T.newState() }
	function rig.sit(on)
		hum.SeatPart = if on then seat else nil
	end
	rig.sit(vehicleId ~= nil)
	local derived = Progress.derive({}, 0)
	derived.trackTier = TIER
	local s = PD.join(player, nil)
	s.derived = derived
	rig.s = s
	return rig
end

-- frame index after moving `k` frames on from `i` (1-based, wrapping)
local function wrap(i)
	return ((i - 1) % n) + 1
end

-- A route: one entry per tick { idx, lat, t }. `moves` is a list of { frames per tick, ticks }
-- legs (negative to reverse); times step by `dt` (0.1 s) except where a lap's time is fixed.
local function route(startIdx, moves)
	local out = {}
	local idx = startIdx
	table.insert(out, { idx = idx, lat = 0 })
	for _, leg in moves do
		for _ = 1, leg[2] do
			idx = wrap(idx + leg[1])
			table.insert(out, { idx = idx, lat = 0 })
		end
	end
	return out
end
-- ticks where the route crosses the line forward (as Laps sees it)
local function crossings(r)
	local out = {}
	for k = 2, #r do
		local a, b = r[k - 1].idx, r[k].idx
		if a > n - WRAP and b <= WRAP then
			table.insert(out, k)
		end
	end
	return out
end
-- times: 0.1 s a tick, except that each lap between two forward crossings takes `lapTime`
local clock = 1000
local function timeRoute(r, lapTime)
	local cs = crossings(r)
	local t = clock
	r[1].t = t
	for i = 2, #r do
		local dt = 0.1
		if lapTime then
			for j = 1, #cs - 1 do
				if i > cs[j] and i <= cs[j + 1] then
					dt = lapTime / (cs[j + 1] - cs[j])
				end
			end
		end
		t += dt
		r[i].t = t
	end
	clock = t + 10
	return r
end
local function drive(rig, r)
	current = rig.player
	for _, e in r do
		if e.before then
			e.before(rig)
		end
		local f = frames[e.idx]
		local pos = f.position + f.right * (e.lat or 0)
		if rig.hum.SeatPart then
			rig.car.PrimaryPart.Position = pos
		end
		rig.root.Position = pos
		T.step(rig.player, rig.st, e.t)
	end
end
local function laps(rig)
	return net.of("Lap", rig.player)
end
local function notCounted(rig)
	local c = 0
	for _, s in net.of("Notify", rig.player) do
		if s.args[1] == "Lap not counted: stay on the track!" then
			c += 1
		end
	end
	return c
end
local function expectedCash(rig, mode, streak)
	local d = rig.s.derived
	return math.floor(Economy.lapCash(path.track.lapBase, Progress.lapMult(mode, d), d.bonusPct, 1, Economy.streakMult(streak)) + 0.5)
end

local ideal = LapTimes.Plot[TIER][CAR]
local carFloor = ideal * LAP_FLOOR
local fpt = 2 -- frames a tick: well under the per-tick limit of every car
local ticksPerLap = math.ceil(n / fpt)
local start = n - 3 * fpt

-- 1. two clean laps at the ideal pace: both pay, the streak grows, the first sets the best
do
	local rig = newRig(CAR)
	drive(rig, timeRoute(route(start, { { fpt, 2 * ticksPerLap + 6 } }), ideal))
	local got = laps(rig)
	check(#got == 2, "clean laps: %d laps counted, wanted 2", #got)
	local d = rig.s.data
	check(d.stats.laps == 2 and d.stats.cleanLaps == 2, "clean laps: stats %d / %d", d.stats.laps, d.stats.cleanLaps)
	local want = expectedCash(rig, CAR, 1) + expectedCash(rig, CAR, 2)
	check(d.cash == want, "clean laps: cash %d, wanted %d", d.cash, want)
	check(got[1] and math.abs(got[1].args[1].time - ideal) < 0.002, "clean laps: lap time %s, wanted %.3f", got[1] and tostring(got[1].args[1].time) or "-", ideal)
	check(got[2] and got[2].args[1].streak == 2 and got[2].args[1].clean == true, "clean laps: streak not 2")
	check(d.bestLaps[path.track.id] ~= nil and d.bestLapCars[path.track.id] == CAR, "clean laps: best lap not saved per track")
	check(#net.of("Sector", rig.player) == 2 * #path.sectorIndex, "clean laps: %d sector splits, wanted %d", #net.of("Sector", rig.player), 2 * #path.sectorIndex)
	-- a faster lap is a record
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal * 0.9)
	drive(rig, r)
	local after = laps(rig)
	check(#after == 3 and after[3].args[1].record == true, "record: a faster lap is not a record")
	check(#net.of("Celebrate", rig.player) == 1, "record: no celebration")
end

-- 2. an untidy lap (past the edge, within the lost margin) pays, but not as clean
do
	local rig = newRig(CAR)
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal)
	for k = 60, 80 do
		r[k].lat = width / 2 + 6
	end
	drive(rig, r)
	local d = rig.s.data
	check(#laps(rig) == 1 and d.stats.laps == 1 and d.stats.cleanLaps == 0, "untidy lap: laps %d clean %d", d.stats.laps, d.stats.cleanLaps)
	check(laps(rig)[1] and laps(rig)[1].args[1].clean == false and laps(rig)[1].args[1].streak == 0, "untidy lap: counted as clean")
	check(d.cash == expectedCash(rig, CAR, 0), "untidy lap: cash %d", d.cash)
end

-- 3. a jump ahead (teleport across the infield): void, and it says so
do
	local rig = newRig(CAR)
	local half = ticksPerLap // 2
	local r = timeRoute(route(start, { { fpt, half }, { 40, 1 }, { fpt, ticksPerLap - half - 20 + 6 } }), ideal)
	drive(rig, r)
	check(#laps(rig) == 0 and rig.s.data.cash == 0 and rig.s.data.stats.laps == 0, "teleport: the lap paid")
	check(notCounted(rig) == 1, "teleport: %d not-counted notes, wanted 1", notCounted(rig))
end

-- 4. teleporting every tick (a client warping its root round the lap) never pays
do
	local rig = newRig(CAR)
	drive(rig, timeRoute(route(start, { { 60, 3 * n // 60 } }), ideal))
	check(rig.s.data.cash == 0 and #laps(rig) == 0, "warping every tick: paid")
end

-- 5. wandering off the track (past the lost margin) voids the lap
do
	local rig = newRig(CAR)
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal)
	for k = 100, 104 do
		r[k].lat = width * 3
	end
	drive(rig, r)
	check(#laps(rig) == 0 and rig.s.data.cash == 0, "wandered off: the lap paid")
	check(notCounted(rig) == 1, "wandered off: no not-counted note")
end

-- 6. back and forth over the line: no lap, no not-counted note, no cash
do
	local rig = newRig(CAR)
	local moves = {}
	for _ = 1, 6 do
		table.insert(moves, { fpt, 12 })
		table.insert(moves, { -fpt, 12 })
	end
	drive(rig, timeRoute(route(start, moves), nil))
	check(#laps(rig) == 0 and rig.s.data.cash == 0, "back and forth: paid")
	check(notCounted(rig) == 0, "back and forth: %d not-counted notes", notCounted(rig))
	-- over the line, back over it, then a full lap: reversing undid the start, so the first
	-- forward crossing after it only restarts the lap and the full lap after it counts once
	local rig2 = newRig(CAR)
	drive(rig2, timeRoute(route(start, { { fpt, 6 }, { -fpt, 6 }, { fpt, ticksPerLap + 12 } }), ideal))
	check(#laps(rig2) == 1, "reversed over the line: %d laps, wanted 1", #laps(rig2))
	check(laps(rig2)[1] and math.abs(laps(rig2)[1].args[1].time - ideal) < 0.002, "reversed over the line: the lap was not timed from the restart")
	check(notCounted(rig2) == 0, "reversed over the line: reported as a voided lap")
end

-- 7. the floor: a car lap 1 ms under ideal x LAP_FLOOR is ignored, 1 ms over counts
do
	local under = newRig(CAR)
	drive(under, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), carFloor - 0.001))
	check(#laps(under) == 0 and under.s.data.cash == 0 and under.s.data.stats.laps == 0, "car floor: a lap 1 ms under the floor paid")
	check(notCounted(under) == 0, "car floor: an impossible lap is ignored silently")
	local over = newRig(CAR)
	drive(over, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), carFloor + 0.001))
	check(#laps(over) == 1 and over.s.data.cash > 0, "car floor: a lap 1 ms over the floor did not pay")
end

-- 8. a flying-car lap (no LapTimes row) and a foot lap use Economy.minLapTime
do
	local flyFloor = Economy.minLapTime(path.length, flyer.vmax)
	local under = newRig(flyer.id)
	drive(under, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), flyFloor - 0.001))
	check(#laps(under) == 0 and under.s.data.cash == 0, "flying car: a lap under its floor paid")
	local over = newRig(flyer.id)
	drive(over, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), flyFloor + 0.001))
	check(#laps(over) == 1 and over.s.data.cash == expectedCash(over, flyer.id, 1), "flying car: a lap over its floor did not pay right")

	local walker = newRig(nil)
	local run = Progress.runSpeed(Progress.BASE_WALK, false, true)
	local footFloor = Economy.minLapTime(path.length, run)
	local slow = timeRoute(route(start, { { 1, n + 12 } }), footFloor - 0.001)
	drive(walker, slow)
	check(#laps(walker) == 0 and walker.s.data.cash == 0, "on foot: a lap under the floor paid")
	local runner = newRig(nil)
	drive(runner, timeRoute(route(start, { { 1, n + 12 } }), footFloor + 0.001))
	check(#laps(runner) == 1 and laps(runner)[1].args[1].vehicle == "Foot", "on foot: a lap over the floor did not count")
	check(runner.s.data.cash == expectedCash(runner, "Foot", 1), "on foot: cash %d", runner.s.data.cash)
end

-- 9. getting out of the car mid-lap resets the lap: crossing the line on foot is no lap
do
	local rig = newRig(CAR)
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal)
	r[ticksPerLap // 2].before = function(g)
		g.sit(false)
	end
	drive(rig, r)
	check(#laps(rig) == 0 and rig.s.data.cash == 0, "out of the car mid-lap: a lap was paid")
	check(notCounted(rig) == 0, "out of the car mid-lap: reported as a voided lap")
	-- and back in: the next lap counts from its own crossing
	rig.sit(true)
	drive(rig, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal))
	check(#laps(rig) == 1, "back in the car: the next lap did not count")
end

-- 10. leaving the plot mid-lap resets the lap
do
	local rig = newRig(CAR)
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal)
	r[ticksPerLap // 2].before = function(g)
		onPlot[g.player] = false
	end
	r[ticksPerLap // 2 + 3].before = function(g)
		onPlot[g.player] = nil
	end
	drive(rig, r)
	check(#laps(rig) == 0 and rig.s.data.cash == 0, "left the plot mid-lap: a lap was paid")
end

-- 11. the per-tick limit is what a car can do: the ideal lap of the fastest car never trips it
do
	local fastest, fv = nil, 0
	for id, t in LapTimes.Plot[TIER] do
		local v = Vehicles.ById[id]
		if v and v.vmax > fv then
			fastest, fv = id, v.vmax
		end
	end
	local maxAdvance = math.ceil((fv * 1.6 * 0.1) / path.spacing) + 4
	local perTick = math.ceil(fv * 0.1 / path.spacing)
	local rig = newRig(fastest)
	drive(rig, timeRoute(route(start, { { perTick, math.ceil(n / perTick) + 6 } }), LapTimes.Plot[TIER][fastest]))
	check(perTick <= maxAdvance and #laps(rig) == 1, "%s at top speed (%d frames a tick, limit %d): the lap did not count", fastest, perTick, maxAdvance)
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
