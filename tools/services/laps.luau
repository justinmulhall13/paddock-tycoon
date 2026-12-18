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
-- and the save's first ever lap gets one FirstLap moment with the cash it paid; and every void path pays nothing: a jump ahead (teleport or cut), wandering off the track,
-- driving back and forth over the line (no lap and no "not counted" spam), a lap 1 ms under the
-- floor (the ideal lap x LAP_FLOOR for a car; the quickest ground car's for the flying car, which
-- has no LapTimes row; Progress.footLapTime x LAP_FLOOR on foot, at least Economy.minLapTime)
-- while 1 ms over it counts, leaving the plot mid-lap and getting out
-- of the car mid-lap (the lap resets), and the flying car in flight (never timed; a flight mid-lap
-- resets the lap). A lap that cut the bends pays but sets no lap or sector best;
-- a void lap resets the streak and tells the HUD (LapVoid), and so does an untidy lap given up
-- (reversed back over the line, out of the car) while a clean one given up keeps it. A fast car
-- whose position stalls on the server for up to 0.8 s and then catches up keeps a clean lap, while
-- a teleport is still void. On foot round the Dirt Track: the
-- step-off buffer (short steps off count but are not clean; long or added-up steps, a hard cut
-- or never reaching the dirt void the lap; crossing the line from the spawn mat is fine) and the
-- cornering-cap floor (a sprint hacked past the cap is not paid). Running the Dirt Track the wrong
-- way pays nothing but says so (a toast a quarter lap in, at most every 30 s); a short reverse over
-- the line or a walk along the paddock off the dirt says nothing.
-- Errors (exit status 1) on any failure.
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
local TIER = 1 -- the Kart Circuit: on foot there it is a plain lap (no Dirt Track cornering cap)
local CLEAN_MARGIN = 3 -- Services/Laps
-- the tier the rigs' plots have (case 14 switches to the Dirt Track, tier 0)
local tier = TIER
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
	derived.trackTier = tier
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
-- ticks where the route crosses the line forward (as Laps sees it: a forward step that wraps)
local function crossings(r)
	local out = {}
	for k = 2, #r do
		local a, b = r[k - 1].idx, r[k].idx
		if b < a and a - b > n / 2 then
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
-- the Celebrate sends of one kind ("Record", "FirstLap")
local function celebrations(rig, kind)
	local out = {}
	for _, s in net.of("Celebrate", rig.player) do
		if s.args[1] == kind then
			table.insert(out, s)
		end
	end
	return out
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
local WRONG_WAY = "Wrong way! Laps count the other way round" -- Services/Laps WRONG_WAY_TEXT
local function wrongWay(rig)
	local c = 0
	for _, s in net.of("Notify", rig.player) do
		if s.args[1] == WRONG_WAY then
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
	check(#celebrations(rig, "Record") == 1, "record: no celebration")
	-- the first lap a save ever completes has its own moment with the cash it paid, once
	local first = celebrations(rig, "FirstLap")
	check(#first == 1 and first[1].args[2] == tostring(expectedCash(rig, CAR, 1)), "first lap: %d FirstLap moments (%s), wanted one with %d", #first, first[1] and tostring(first[1].args[2]) or "-", expectedCash(rig, CAR, 1))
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
	check(d.bestLaps[path.track.id] == nil and laps(rig)[1].args[1].record == false, "untidy lap: a first lap off the track was saved as the best")
end

-- 3. a jump ahead (teleport across the infield): void, and it says so
do
	local rig = newRig(CAR)
	local half = ticksPerLap // 2
	local r = timeRoute(route(start, { { fpt, half }, { 40, 1 }, { fpt, ticksPerLap - half - 20 + 6 } }), ideal)
	drive(rig, r)
	check(#laps(rig) == 0 and rig.s.data.cash == 0 and rig.s.data.stats.laps == 0, "teleport: the lap paid")
	check(notCounted(rig) == 1, "teleport: %d not-counted notes, wanted 1", notCounted(rig))
	check(#net.of("LapVoid", rig.player) == 1, "teleport: the HUD was not told the lap was void")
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
	check(#net.of("LapVoid", rig.player) == 0, "back and forth: told the HUD a lap was void")
	check(wrongWay(rig) == 0, "back and forth: %d wrong-way notes for a short reverse", wrongWay(rig))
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

-- the floor of a foot lap at run speed `run` on the rigs' current track
local function footFloor(run)
	return math.max(Progress.footLapTime(run, tier) * LAP_FLOOR, Economy.minLapTime(path.length, run))
end

-- 8. a flying-car lap (no LapTimes row) uses the quickest ground car's floor; a foot lap the foot
-- ideal's
do
	local quickest = math.huge
	for _, t in LapTimes.Plot[TIER] do
		quickest = math.min(quickest, t)
	end
	local flyFloor = quickest * LAP_FLOOR
	check(flyFloor > Economy.minLapTime(path.length, flyer.vmax) * 2, "flying car: its floor %.2f s is the straight-line one", flyFloor)
	local under = newRig(flyer.id)
	drive(under, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), flyFloor - 0.001))
	check(#laps(under) == 0 and under.s.data.cash == 0, "flying car: a lap under its floor paid")
	local over = newRig(flyer.id)
	drive(over, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), flyFloor + 0.001))
	check(#laps(over) == 1 and over.s.data.cash == expectedCash(over, flyer.id, 1), "flying car: a lap over its floor did not pay right")

	local walker = newRig(nil)
	local run = Progress.runSpeed(Progress.BASE_WALK, false, true)
	local slow = timeRoute(route(start, { { 1, n + 12 } }), footFloor(run) - 0.001)
	drive(walker, slow)
	check(#laps(walker) == 0 and walker.s.data.cash == 0, "on foot: a lap under the floor paid")
	local runner = newRig(nil)
	drive(runner, timeRoute(route(start, { { 1, n + 12 } }), footFloor(run) + 0.001))
	check(#laps(runner) == 1 and laps(runner)[1].args[1].vehicle == "Foot", "on foot: a lap over the floor did not count")
	check(runner.s.data.cash == expectedCash(runner, "Foot", 1), "on foot: cash %d", runner.s.data.cash)

	-- the flying car in flight is not timed: a lap flown round the plot track pays nothing, and
	-- taking off mid-lap resets the lap (no "not counted" note); landed, the next lap counts
	local aloft = newRig(flyer.id)
	aloft.car.attrs.Flying = true
	drive(aloft, timeRoute(route(start, { { fpt, 2 * ticksPerLap + 6 } }), flyFloor + 0.001))
	check(#laps(aloft) == 0 and aloft.s.data.cash == 0 and aloft.s.data.stats.laps == 0, "flying car: a lap flown in the air paid")
	local hop = newRig(flyer.id)
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), flyFloor + 0.001)
	r[ticksPerLap // 2].before = function(g)
		g.car.attrs.Flying = true
	end
	r[ticksPerLap // 2 + 3].before = function(g)
		g.car.attrs.Flying = false
	end
	drive(hop, r)
	check(#laps(hop) == 0 and hop.s.data.cash == 0, "flying car: a lap with a flight in it paid")
	check(notCounted(hop) == 0, "flying car: a lap with a flight in it was reported as voided")
	drive(hop, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), flyFloor + 0.001))
	check(#laps(hop) == 1 and hop.s.data.cash == expectedCash(hop, flyer.id, 1), "flying car: a ground lap after landing did not pay")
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

-- 12. a lap that cut the bends (past the edge, inside the lost margin) is quicker but no record:
-- it pays without the streak; the best, its car and the sector bests stay; nothing celebrates
do
	local rig = newRig(CAR)
	drive(rig, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal))
	local d = rig.s.data
	local key = path.track.id
	local best, bestCar = d.bestLaps[key], d.bestLapCars[key]
	local sectorBests = table.clone(rig.st.sectorBest[key])
	local cash0 = d.cash
	local r = timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal * 0.9)
	for k = 10, ticksPerLap - 4 do
		r[k].lat = width / 2 + CLEAN_MARGIN + 3
	end
	drive(rig, r)
	local got = laps(rig)
	local cut = got[2] and got[2].args[1]
	check(#got == 2 and cut ~= nil, "cut lap: %d laps counted, wanted 2", #got)
	if cut then
		check(cut.clean == false and cut.record == false and cut.streak == 0, "cut lap: clean %s record %s streak %s", tostring(cut.clean), tostring(cut.record), tostring(cut.streak))
		check(cut.best == best and cut.delta ~= nil and cut.delta < 0, "cut lap: best %s delta %s, wanted the old best %s", tostring(cut.best), tostring(cut.delta), tostring(best))
	end
	check(d.bestLaps[key] == best and d.bestLapCars[key] == bestCar, "cut lap: the saved best moved to %s", tostring(d.bestLaps[key]))
	check(d.cash - cash0 == expectedCash(rig, CAR, 0), "cut lap: paid %d, wanted %d", d.cash - cash0, expectedCash(rig, CAR, 0))
	check(#celebrations(rig, "Record") == 0, "cut lap: celebrated as a record")
	for k, b in sectorBests do
		check(rig.st.sectorBest[key][k] == b, "cut lap: sector %d best moved", k)
	end
	for _, sct in net.of("Sector", rig.player) do
		if sct.args[1].index == 2 then
			-- (the second lap's sector 2 is off the track)
			check(sct.args[1].clean ~= nil, "cut lap: sector splits carry no clean flag")
		end
	end
	-- and a clean lap after it still beats the old best and is the record
	drive(rig, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal * 0.95))
	check(#laps(rig) == 3 and laps(rig)[3].args[1].record == true and d.bestLaps[key] < best, "cut lap: the clean lap after it is no record")
end

-- 13. a void lap after clean ones puts the streak back to 0, and tells the HUD
do
	local rig = newRig(CAR)
	drive(rig, timeRoute(route(start, { { fpt, 2 * ticksPerLap + 6 } }), ideal))
	check(rig.st.streak == 2, "void after clean: streak %d before, wanted 2", rig.st.streak)
	local half = ticksPerLap // 2
	drive(rig, timeRoute(route(start, { { fpt, half }, { 40, 1 }, { fpt, ticksPerLap - half - 20 + 6 } }), ideal))
	check(rig.st.streak == 0 and #net.of("LapVoid", rig.player) == 1, "void after clean: streak %d, %d void notes", rig.st.streak, #net.of("LapVoid", rig.player))
	drive(rig, timeRoute(route(start, { { fpt, ticksPerLap + 6 } }), ideal))
	local got = laps(rig)
	check(#got == 3 and got[3].args[1].streak == 1, "void after clean: the next clean lap is not streak 1")
end

-- 14. a short network stall on a fast car: the server's copy of the chassis freezes for k ticks,
-- then jumps to where the car really is. The lap stays clean and counts; a teleport still voids.
do
	local CHAMP = "F1Champion"
	local champFloor = LapTimes.Plot[TIER][CHAMP] * LAP_FLOOR
	-- 4 frames a tick at 0.1 s a tick is 160 studs/s; a long stop early on keeps the lap over the floor
	local stopTicks = math.ceil(champFloor / 0.1) - math.ceil(n / 4) + 10
	local stallAt = math.floor(n * 0.6 / 4)
	local function stallLap(k, jump)
		local rig = newRig(CHAMP)
		local r = route(start, {
			{ 4, 4 },
			{ 0, stopTicks },
			{ 4, stallAt },
			{ 0, k },
			{ jump or 4 * (k + 1), 1 },
			{ 4, math.ceil(n / 4) - stallAt + 4 },
		})
		drive(rig, timeRoute(r, nil))
		return rig
	end
	for _, k in { 2, 3, 4, 5, 8 } do
		local rig = stallLap(k)
		local got = laps(rig)
		check(#got == 1 and got[1].args[1].clean == true and notCounted(rig) == 0, "%.1f s network stall at 160 studs/s: %d laps (clean %s), %d not-counted notes; wanted 1 clean lap", (k + 1) * 0.1, #got, tostring(got[1] and got[1].args[1].clean), notCounted(rig))
	end
	-- a jump of 60 frames (240 studs) in one tick is more than the banked allowance
	local rig = stallLap(0, 60)
	check(#laps(rig) == 0 and notCounted(rig) == 1, "F1 Champion teleported 240 studs ahead: the lap counted")
	-- the stall over the start line, at several phases: the catch-up jump lands well past the 18
	-- frames either side of the line the old check looked at. The lap still counts (with no
	-- not-counted note), and the next lap is timed as one lap, with its sector splits.
	for _, case in { { 7, 30 }, { 7, 24 }, { 7, 8 }, { 5, 21 }, { 5, 3 }, { 2, 6 } } do
		local k, before = case[1], case[2] -- stall ticks, frames short of the line when it starts
		local rig = newRig(CHAMP)
		local toGo = (n - before) - 10 -- from frame 10 (start + 4 ticks of 4) to n - before
		local legs = { { 4, 4 }, { 0, stopTicks }, { 4, toGo // 4 } }
		if toGo % 4 > 0 then
			table.insert(legs, { toGo % 4, 1 })
		end
		table.insert(legs, { 0, k })
		table.insert(legs, { 4 * (k + 1), 1 })
		table.insert(legs, { 0, stopTicks })
		table.insert(legs, { 4, math.ceil(n / 4) + 2 })
		local r = route(start, legs)
		drive(rig, timeRoute(r, nil))
		local got = laps(rig)
		local a, b = got[1] and got[1].args[1], got[2] and got[2].args[1]
		local label = string.format("%.1f s stall over the line from %d frames short", (k + 1) * 0.1, before)
		check(#got == 2 and a.clean and b.clean and notCounted(rig) == 0, "%s: %d laps, %d not-counted notes; wanted 2 clean laps", label, #got, notCounted(rig))
		if a and b then
			check(b.time < a.time * 1.2, "%s: the next lap took %.2f s against %.2f s (timed as two laps?)", label, b.time, a.time)
			check(#b.sectors == #path.sectorIndex, "%s: the next lap has %d sector splits, wanted %d", label, #b.sectors, #path.sectorIndex)
		end
	end
	-- TrackPath.nearest follows a jump past its search window instead of stopping at its edge
	for _, jump in { 13, 20, 30 } do
		local from = 40
		local i, d = TrackPath.nearest(path, frames[from + jump].position, from)
		check(i == from + jump and d < 1e-6, "TrackPath.nearest after a %d-frame jump: frame %d at %.1f studs, wanted %d", jump, i, d, from + jump)
	end
end

-- 15. a lap given up after leaving the track (reversed back over the line, out of the car, off the
-- plot) costs the clean streak as finishing it would have; a clean lap given up keeps it, and so
-- does one given up before its first sector line (a player who stops lapping: off to roam, to the
-- paddock or a buy pad, just after the line)
do
	-- two clean laps, then from just past the line: `fwd` ticks forward (`wide`: off the track on
	-- ticks 3 to 8), `fwd` + 6 back over the line and a full lap, with `edit(r)` applied; returns
	-- the full lap's streak, the LapVoid notes, the laps and the not-counted notes
	local function giveUp(wide, fwd, edit)
		local rig = newRig(CAR)
		drive(rig, timeRoute(route(start, { { fpt, 2 * ticksPerLap + 6 } }), ideal))
		check(rig.st.streak == 2, "given-up lap: streak %d before, wanted 2", rig.st.streak)
		local r = timeRoute(route(rig.st.idx, { { fpt, fwd }, { -fpt, fwd + 6 }, { fpt, ticksPerLap + 6 } }), ideal)
		if wide then
			for k = 3, 8 do
				r[k].lat = width / 2 + 6
			end
		end
		if edit then
			edit(r)
		end
		drive(rig, r)
		local got = laps(rig)
		return got[3] and got[3].args[1].streak, #net.of("LapVoid", rig.player), #got, notCounted(rig)
	end
	-- out of the car at tick `at`, back in 2 ticks later; off the plot the same way
	local function hopOut(at)
		return function(r)
			r[at].before = function(g)
				g.sit(false)
			end
			r[at + 2].before = function(g)
				g.sit(true)
			end
		end
	end
	local function offPlot(at)
		return function(r)
			r[at].before = function(g)
				onPlot[g.player] = false
			end
			r[at + 2].before = function(g)
				onPlot[g.player] = nil
			end
		end
	end
	local near = 8 -- ticks: 16 frames, well short of the first sector line
	local far = math.ceil(path.sectorIndex[1] / fpt) + 4 -- past the first sector line
	local streak, voids, count, notes = giveUp(true, far)
	check(count == 3 and streak == 1 and voids == 1 and notes == 0, "untidy lap reversed over the line: next lap streak %s, %d LapVoid, %d laps, %d notes; wanted 1, 1, 3, 0", tostring(streak), voids, count, notes)
	streak, voids, count = giveUp(false, far)
	check(count == 3 and streak == 3 and voids == 0, "clean lap reversed over the line: next lap streak %s, %d LapVoid; wanted 3, 0", tostring(streak), voids)
	streak, voids, count = giveUp(true, far, hopOut(far))
	check(count == 3 and streak == 1 and voids == 1, "untidy lap, out of the car: next lap streak %s, %d LapVoid; wanted 1, 1", tostring(streak), voids)
	streak, voids, count = giveUp(true, far, offPlot(far))
	check(count == 3 and streak == 1 and voids == 1, "untidy lap, off the plot: next lap streak %s, %d LapVoid; wanted 1, 1", tostring(streak), voids)
	-- stopped just after the line: off the track, then back over the line, out of the car or off
	-- the plot. No botched lap was run: the streak stays
	streak, voids, count = giveUp(true, near)
	check(count == 3 and streak == 3 and voids == 0, "off the track just after the line, back over it: next lap streak %s, %d LapVoid; wanted 3, 0", tostring(streak), voids)
	streak, voids, count = giveUp(true, near, hopOut(10))
	check(count == 3 and streak == 3 and voids == 0, "off the track just after the line, out of the car: next lap streak %s, %d LapVoid; wanted 3, 0", tostring(streak), voids)
	streak, voids, count = giveUp(true, near, offPlot(10))
	check(count == 3 and streak == 3 and voids == 0, "off the track just after the line, off the plot: next lap streak %s, %d LapVoid; wanted 3, 0", tostring(streak), voids)
	-- wandering off past the lost margin just after the line (void, not merely untidy) and away
	streak, voids, count = giveUp(false, near, function(r)
		for k = 3, 10 do
			r[k].lat = width * 3
		end
		offPlot(11)(r)
	end)
	check(count == 3 and streak == 3 and voids == 0, "wandered off just after the line, off the plot: next lap streak %s, %d LapVoid; wanted 3, 0", tostring(streak), voids)
end

-- 16. on foot round the Dirt Track (tier 0): FootPace's step-off buffer in the real Laps.step.
-- The rigs run 1 frame a tick at a lap time well over the foot floor; `over` is studs past the
-- dirt edge, on the outside of the bends (or either side on the straights) or the inside of bend 1.
tier = 0
path = TrackPath.get(Shim.CFrame.new(), 0)
frames = path.frames
n = #frames
width = path.track.width
do
	local footLap = Economy.minLapTime(path.length, Progress.runSpeed(Progress.BASE_WALK, false, true)) * 1.5
	local fstart = n - 6 -- the route crosses the line on its 8th tick, frame idx is on tick 7 + idx
	local bend = n
	for i, f in frames do
		if math.abs(f.curvature) > FootPace.BEND then
			bend = i
			break
		end
	end
	local mid = n // 2
	local function outLat(idx, over)
		local c = frames[idx].curvature
		local side = if math.abs(c) > FootPace.BEND then -math.sign(c) else 1
		return side * (width / 2 + over)
	end
	local function inLat(_idx, over)
		return math.sign(frames[bend].curvature) * (width / 2 + over)
	end
	for i = bend, bend + 4 do
		assert(math.abs(frames[i].curvature) > FootPace.BEND and math.sign(frames[i].curvature) == math.sign(frames[bend].curvature), "Dirt Track: bend 1 is under 5 frames long")
	end
	-- a foot lap with `edit(r)` applied to the route; returns laps counted, the first lap's clean
	-- flag and the not-counted notes
	local function footRun(laps_, edit)
		local rig = newRig(nil)
		local r = timeRoute(route(fstart, { { 1, laps_ * n + 12 } }), footLap)
		if edit then
			edit(r)
		end
		drive(rig, r)
		local got = laps(rig)
		return #got, got[1] and got[1].args[1].clean, notCounted(rig)
	end
	local function off(r, fromIdx, ticks, lat)
		for k = 7 + fromIdx, 7 + fromIdx + ticks - 1 do
			r[k].lat = lat(r[k].idx)
		end
	end
	local function expect(name, wantLaps, wantClean, wantNotes, got, clean, notes)
		check(got == wantLaps and notes == wantNotes and (wantClean == nil or clean == wantClean), "Dirt Track on foot, %s: %d laps (clean %s), %d not-counted notes; wanted %d (clean %s), %d", name, got, tostring(clean), notes, wantLaps, tostring(wantClean), wantNotes)
	end
	expect("centreline", 2, true, 0, footRun(2))

	-- the wrong way round: no lap and no pay, but it says so (once a quarter lap in, then at most
	-- every 30 s); a walk the same way along the paddock, off the dirt, says nothing
	local back = newRig(nil)
	drive(back, timeRoute(route(fstart, { { -1, n // 4 + 2 } }), nil))
	check(#laps(back) == 0 and back.s.data.cash == 0, "Dirt Track the wrong way: paid")
	check(wrongWay(back) == 1, "Dirt Track the wrong way: %d wrong-way notes a quarter lap in, wanted 1", wrongWay(back))
	local wrongAt = net.of("Notify", back.player)[1]
	check(wrongAt and wrongAt.args[2] == "Info", "Dirt Track the wrong way: the note is not an Info toast")
	drive(back, timeRoute(route(back.st.idx, { { -1, 2 * n } }), nil)) -- 15 s more
	check(wrongWay(back) == 1, "Dirt Track the wrong way: %d wrong-way notes inside 30 s, wanted 1", wrongWay(back))
	drive(back, timeRoute(route(back.st.idx, { { -1, 3 * n } }), nil)) -- 22.5 s more
	check(wrongWay(back) == 2, "Dirt Track the wrong way: %d wrong-way notes after 30 s, wanted 2", wrongWay(back))
	check(#laps(back) == 0 and back.s.data.cash == 0, "Dirt Track the wrong way: paid")
	local paddock = newRig(nil)
	local pr = timeRoute(route(fstart, { { -1, n } }), nil)
	for _, e in pr do
		e.lat = outLat(e.idx, 15)
	end
	drive(paddock, pr)
	check(wrongWay(paddock) == 0, "walking back past the dirt, off it: %d wrong-way notes", wrongWay(paddock))
	-- turned round after the note: the next lap the right way counts
	local turned = newRig(nil)
	drive(turned, timeRoute(route(fstart, { { -1, n // 4 + 2 }, { 1, n // 4 + 2 + 12 + n } }), footLap))
	check(wrongWay(turned) == 1 and #laps(turned) == 1, "turned round after the note: %d notes, %d laps; wanted 1, 1", wrongWay(turned), #laps(turned))
	expect("0.5 s 4 studs off the outside", 1, false, 0, footRun(1, function(r)
		off(r, mid, 5, function(i) return outLat(i, 4) end)
	end))
	expect("1.5 s 4 studs off the outside", 0, nil, 1, footRun(1, function(r)
		off(r, mid, 15, function(i) return outLat(i, 4) end)
	end))
	expect("0.5 s 2 studs into bend 1", 1, false, 0, footRun(1, function(r)
		off(r, bend, 5, function(i) return inLat(i, 2) end)
	end))
	expect("0.2 s 4 studs into bend 1", 0, nil, 1, footRun(1, function(r)
		off(r, bend, 2, function(i) return inLat(i, 4) end)
	end))
	expect("one tick 9 studs out", 0, nil, 1, footRun(1, function(r)
		off(r, mid, 1, function(i) return outLat(i, 9) end)
	end))
	expect("four 0.9 s steps off", 0, nil, 1, footRun(1, function(r)
		for s = 0, 3 do
			off(r, 12 + s * 14, 9, function(i) return outLat(i, 4) end)
		end
	end))
	-- from the spawn mat (9 studs off at the line) onto the dirt before bend 1: a clean lap
	expect("from the spawn mat", 1, true, 0, footRun(1, function(r)
		for k = 1, 7 + 5 do
			r[k].lat = outLat(r[k].idx, 9)
		end
	end))
	-- never on the dirt before bend 1: void
	expect("never on the dirt", 0, nil, 1, footRun(1, function(r)
		for k = 1, 7 + bend + 5 do
			r[k].lat = outLat(r[k].idx, 9)
		end
	end))

	-- the floor is the lap at the cornering cap (LapTimes.Foot), not the straight-line one: a sprint
	-- hacked past the cap (run 33.75 studs/s) round the centreline in 6.9 s is not paid and sets no
	-- record; a lap just over the capped floor counts
	local function sprinter()
		local rig = newRig(nil)
		rig.s.derived.walkSpeed = 25
		rig.s.derived.canSprint = true
		rig.hum.WalkSpeed = 25
		return rig
	end
	local run = Progress.runSpeed(25, true, true)
	local floor = footFloor(run)
	check(floor > Economy.minLapTime(path.length, run) * 1.2, "Dirt Track on foot: floor %.2f s is the straight-line one", floor)
	local hacked = sprinter()
	drive(hacked, timeRoute(route(fstart, { { 1, n + 12 } }), 6.9))
	check(#laps(hacked) == 0 and hacked.s.data.cash == 0 and hacked.s.data.bestLaps[path.track.id] == nil, "Dirt Track on foot: a 6.9 s lap past the cornering cap paid or set the record")
	local fair = sprinter()
	drive(fair, timeRoute(route(fstart, { { 1, n + 12 } }), floor + 0.001))
	check(#laps(fair) == 1, "Dirt Track on foot: a lap 1 ms over the capped floor did not count")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
