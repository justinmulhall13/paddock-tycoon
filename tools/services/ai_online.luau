--!nocheck
-- Online AI driver pay in Services/AIDrivers: the REAL 1 Hz lap clock (tickPlot) started by
-- AIDrivers.init, with the real Economy, Format and Vehicles and stand-ins for PlayerData
-- (SvcLoad.fakePlayerData with a globalMult), Plots, Progress, TrackPath, SpeedProfile and Net.
-- From the repo root (tools/test_services.sh runs it):
--
--   luau tools/services/ai_online.luau -a "$(cat src/server/Services/AIDrivers.luau)"
--
-- Checks:
--   * the first tick pays nothing and sets AIDrivers / AIVehicle / AILapTime / AIEpoch / AITier
--   * two drivers, the second half a lap ahead: over N laps they pay 2N laps (2N + 1 once the
--     second is half a lap on) at aiLapCash with globalMult
--   * a server hitch of several laps pays every lap it missed, once
--   * a new car or a new track tier restarts the clock (new epoch and lap time) without paying
--     the old run's laps twice or the new run's first tick
--   * five drivers (Economy.MAX_AI_DRIVERS) a fifth of a lap apart (Economy.aiStagger) pay 5N laps
--     over N laps; six hired drivers pay as five; one driver pays alone
--   * no drivers, no owner, Plots.Released and PlayerRemoving clear the plot's AI attributes, and
--     a plot taken again starts a fresh clock (no back pay for the time away)
--   * no '[AIDrivers]' warnings and no task errors
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Economy = require("../../src/shared/Config/Economy")
local Format = require("../../src/shared/Util/Format")
local Vehicles = require("../../src/shared/Config/Vehicles")

local USAGE = 'luau tools/services/ai_online.luau -a "$(cat src/server/Services/AIDrivers.luau)"'
local source = SvcLoad.source((...), "AIDrivers", USAGE)
local C = SvcLoad.checker("ai_online")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { cash = 0, lastOnline = 0, boostSeconds = 0 })
local MULT = 3 -- every owner's globalMult here (passes, boosts, rebirths)
function PD.globalMult(player)
	return if PD.sessions[player] then MULT else 1
end

local PER_LAP = 100 -- one AI lap's cash at a multiplier of 1
local PROFILE = { RustyBike = 40, RoadBike = 30 } -- the car's ideal lap, seconds
local function lapOf(vehicle)
	return PROFILE[vehicle] * Economy.AI_LAP_SLOWDOWN
end

-- a plot model that keeps its attributes
local function model()
	local m = { attrs = {} }
	function m.SetAttribute(_, k, v)
		m.attrs[k] = v
	end
	return m
end
local plot = { index = 1, origin = "origin", owner = nil, model = model() }
local empty = { index = 2, origin = "origin2", owner = nil, model = model() }

-- the server clock; `skew` jumps it ahead to stand in for a server hitch
local skew = 0
local function serverNow()
	return sched.now + skew
end
local workspaceMock = {
	GetServerTimeNow = function()
		return serverNow()
	end,
}

local released = SvcLoad.signal(sched)
local removing = SvcLoad.signal(sched)
local stubs = {
	["Shared.Config.Economy"] = Economy,
	["Shared.Config.Progress"] = {
		aiLapCash = function(_derived, mult)
			return PER_LAP * mult
		end,
	},
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Util.Format"] = Format,
	["Shared.Track.TrackPath"] = {
		get = function()
			return { length = 1000 }
		end,
	},
	["Shared.Track.SpeedProfile"] = {
		build = function(_path, vehicle)
			return { lapTime = PROFILE[vehicle] }
		end,
	},
	["Shared.Net.Net"] = net,
	["Services.PlayerData"] = PD,
	["Services.Plots"] = {
		list = { plot, empty },
		of = function(p)
			return p.plot
		end,
		Released = released,
	},
}
local warnings = {}
local AIDrivers = SvcLoad.load(source, "AIDrivers", {
	sched = sched,
	stubs = stubs,
	warnings = warnings,
	quiet = true,
	services = {
		Players = {
			GetPlayers = function()
				return {}
			end,
			PlayerRemoving = removing,
		},
	},
	globals = { workspace = workspaceMock },
})
AIDrivers.init()
sched.advance(0.5) -- half way between ticks (they fall on whole seconds)

local A = plot.model.attrs
local function attrsCleared()
	return A.AIDrivers == nil and A.AIVehicle == nil and A.AILapTime == nil and A.AIEpoch == nil and A.AITier == nil
end
-- laps driver k (of `drivers`) has done at server time `t` on a clock started at `epoch`
local function laps(t, epoch, lap, k, drivers)
	return math.floor((t - epoch) / lap + Economy.aiStagger(k, drivers))
end
-- the cash a run owes at server time `t`
local function owed(t, epoch, lap, drivers)
	local n = 0
	for k = 1, drivers do
		n += math.max(0, laps(t, epoch, lap, k, drivers))
	end
	return n * PER_LAP * MULT
end
-- the server time of the last tick (ticks fall on whole seconds of the fake clock)
local function lastTick()
	return math.floor(sched.now) + skew
end
-- advances to `seconds` after the clock's epoch plus half a second
local function toLaps(epoch, lapsIn)
	local target = epoch + lapsIn - skew
	if target > sched.now then
		sched.advance(target - sched.now)
	end
end

local p = { UserId = 1, Name = "Owner" }
p.plot = plot
local s = PD.join(p, { cash = 0 })
s.derived.aiDrivers = 2
s.derived.bestVehicle = "RustyBike"
s.derived.trackTier = 0
plot.owner = p

-- the first tick: attributes set, nothing paid
sched.advance(1)
local LAP = lapOf("RustyBike")
local epoch = A.AIEpoch
check(epoch == lastTick(), "first tick: AIEpoch %s, wanted %s", tostring(epoch), tostring(lastTick()))
check(A.AIDrivers == 2 and A.AIVehicle == "RustyBike" and A.AITier == 0, "first tick: attributes %s %s %s", tostring(A.AIDrivers), tostring(A.AIVehicle), tostring(A.AITier))
check(A.AILapTime == LAP, "first tick: AILapTime %s, wanted %s", tostring(A.AILapTime), tostring(LAP))
check(s.data.cash == 0, "first tick: paid %d", s.data.cash)

-- two drivers, the second half a lap ahead
toLaps(epoch, 0.4 * LAP)
check(s.data.cash == 0, "0.4 laps in: paid %d", s.data.cash)
toLaps(epoch, 0.5 * LAP + 1.5)
check(s.data.cash == PER_LAP * MULT, "half a lap in: paid %d, wanted one lap (%d)", s.data.cash, PER_LAP * MULT)
toLaps(epoch, LAP + 1.5)
check(s.data.cash == 2 * PER_LAP * MULT, "one lap in: paid %d, wanted two laps", s.data.cash)
local N = 10
toLaps(epoch, N * LAP + 1.5)
check(s.data.cash == 2 * N * PER_LAP * MULT, "%d laps in: paid %d, wanted %d", N, s.data.cash, 2 * N * PER_LAP * MULT)
toLaps(epoch, (N + 0.5) * LAP + 1.5)
check(s.data.cash == (2 * N + 1) * PER_LAP * MULT, "%d and a half laps in: paid %d, wanted %d", N, s.data.cash, (2 * N + 1) * PER_LAP * MULT)
check(s.data.cash == owed(lastTick(), epoch, LAP, 2), "the clock's pay does not match the laps run")

-- a server hitch: the clock jumps five laps between two ticks; every lap is paid, once
do
	local before = s.data.cash
	skew += 5 * LAP
	sched.advance(1)
	check(s.data.cash == owed(lastTick(), epoch, LAP, 2), "hitch: paid %d, wanted %d", s.data.cash, owed(lastTick(), epoch, LAP, 2))
	check(s.data.cash - before >= 10 * PER_LAP * MULT, "hitch: only %d paid for five laps of two drivers", s.data.cash - before)
	local after = s.data.cash
	sched.advance(3)
	check(s.data.cash == after, "hitch: the missed laps were paid twice")
end

-- a new car restarts the clock: no pay on that tick, nothing of the old run paid again
do
	local before = s.data.cash
	local owedOld = owed(lastTick(), epoch, LAP, 2)
	check(before == owedOld, "before the car change: paid %d, owed %d", before, owedOld)
	s.derived.bestVehicle = "RoadBike"
	sched.advance(1)
	local LAP2 = lapOf("RoadBike")
	check(A.AIEpoch == lastTick() and A.AIEpoch ~= epoch, "new car: AIEpoch not restarted")
	check(A.AIVehicle == "RoadBike" and A.AILapTime == LAP2, "new car: AIVehicle %s AILapTime %s", tostring(A.AIVehicle), tostring(A.AILapTime))
	check(s.data.cash == before, "new car: the restart tick paid %d", s.data.cash - before)
	local epoch2 = A.AIEpoch
	toLaps(epoch2, 0.4 * LAP2)
	check(s.data.cash == before, "new car: paid %d before a new lap was done", s.data.cash - before)
	toLaps(epoch2, 3 * LAP2 + 1.5)
	check(s.data.cash - before == owed(lastTick(), epoch2, LAP2, 2), "new car: paid %d, wanted %d", s.data.cash - before, owed(lastTick(), epoch2, LAP2, 2))
	epoch, LAP = epoch2, LAP2
end

-- a new track tier restarts it too
do
	local before = s.data.cash
	s.derived.trackTier = 1
	sched.advance(1)
	check(A.AITier == 1 and A.AIEpoch == lastTick(), "new tier: AITier %s, epoch not restarted", tostring(A.AITier))
	check(s.data.cash == before, "new tier: the restart tick paid %d", s.data.cash - before)
	local epoch3 = A.AIEpoch
	toLaps(epoch3, 2 * LAP + 1.5)
	check(s.data.cash - before == owed(lastTick(), epoch3, LAP, 2), "new tier: paid %d, wanted %d", s.data.cash - before, owed(lastTick(), epoch3, LAP, 2))
end

-- five drivers (Economy.MAX_AI_DRIVERS), a fifth of a lap apart: a new count restarts the clock
do
	local MAX = Economy.MAX_AI_DRIVERS
	check(MAX == 5, "Economy.MAX_AI_DRIVERS is %d, wanted 5 (the owner's five seats)", MAX)
	local old = A.AIEpoch
	local before = s.data.cash
	s.derived.aiDrivers = MAX
	sched.advance(1)
	local e = A.AIEpoch
	check(A.AIDrivers == MAX and e == lastTick() and e ~= old, "five hired: AIDrivers %s, clock restarted %s", tostring(A.AIDrivers), tostring(e ~= old))
	check(s.data.cash == before, "five hired: the restart tick paid %d", s.data.cash - before)
	toLaps(e, 0.15 * LAP)
	check(s.data.cash == before, "five hired: paid %d at 0.15 of a lap (the fifth car starts 0.8 ahead)", s.data.cash - before)
	toLaps(e, 0.2 * LAP + 1.5)
	check(s.data.cash - before == PER_LAP * MULT, "five hired: paid %d a fifth of a lap in, wanted one lap", s.data.cash - before)
	toLaps(e, 0.8 * LAP + 1.5)
	check(s.data.cash - before == 4 * PER_LAP * MULT, "five hired: paid %d at 0.8 of a lap, wanted four laps", s.data.cash - before)
	local N = 6
	toLaps(e, N * LAP + 1.5)
	check(s.data.cash - before == 5 * N * PER_LAP * MULT, "five hired: paid %d over %d laps, wanted %d", s.data.cash - before, N, 5 * N * PER_LAP * MULT)
	check(s.data.cash - before == owed(lastTick(), e, LAP, MAX), "five hired: the clock's pay does not match the laps run")
	-- the stagger is the one in Economy (the ghost cars draw on it too)
	for k = 1, MAX do
		check(Economy.aiStagger(k, MAX) == (k - 1) / MAX, "Economy.aiStagger(%d, %d) is %s", k, MAX, tostring(Economy.aiStagger(k, MAX)))
	end
end

-- six hired drivers race as five: the cap keeps the run's key, so the clock runs on
do
	local MAX = Economy.MAX_AI_DRIVERS
	local e = A.AIEpoch
	local before, owed0 = s.data.cash, owed(lastTick(), e, LAP, MAX)
	s.derived.aiDrivers = MAX + 1
	sched.advance(1)
	check(A.AIDrivers == MAX and A.AIEpoch == e, "six hired: AIDrivers %s (wanted %d), clock restarted %s", tostring(A.AIDrivers), MAX, tostring(A.AIEpoch ~= e))
	sched.advance(6 * LAP)
	local want = owed(lastTick(), e, LAP, MAX) - owed0
	check(s.data.cash - before == want, "six hired: paid %d, wanted %d (five drivers)", s.data.cash - before, want)
end

-- one driver pays alone
do
	s.derived.aiDrivers = 1
	sched.advance(1)
	check(A.AIDrivers == 1, "one hired: AIDrivers %s", tostring(A.AIDrivers))
	local before, e = s.data.cash, A.AIEpoch
	toLaps(e, 0.6 * LAP)
	check(s.data.cash == before, "one hired: paid half a lap in")
	toLaps(e, 4 * LAP + 1.5)
	check(s.data.cash - before == 4 * PER_LAP * MULT, "one hired: paid %d, wanted 4 laps", s.data.cash - before)
	s.derived.aiDrivers = 2
	sched.advance(1)
end

-- no drivers or no owner clears the plot; taking it again starts a fresh clock
do
	s.derived.aiDrivers = 0
	sched.advance(1)
	check(attrsCleared(), "no drivers: AI attributes left on the plot")
	local before = s.data.cash
	sched.advance(5 * LAP)
	check(s.data.cash == before, "no drivers: paid %d", s.data.cash - before)
	s.derived.aiDrivers = 2
	sched.advance(1)
	check(A.AIEpoch == lastTick() and s.data.cash == before, "drivers hired again: no fresh clock, or back pay")

	plot.owner = nil
	sched.advance(1)
	check(attrsCleared(), "no owner: AI attributes left on the plot")
end

-- Plots.Released and PlayerRemoving clear the plot at once, and a plot taken again starts a fresh
-- clock with no back pay for the time it was away
for _, case in { { name = "released", sig = released, arg = plot }, { name = "player leaving", sig = removing, arg = p } } do
	plot.owner = p
	sched.advance(1)
	local e = A.AIEpoch
	check(e ~= nil and A.AIDrivers == 2, "%s: no clock on the plot", case.name)
	toLaps(e, 2 * LAP + 0.2)
	case.sig._fire(case.arg)
	check(attrsCleared(), "%s: AI attributes left on the plot", case.name)
	local before = s.data.cash
	plot.owner = nil
	sched.advance(10 * LAP)
	plot.owner = p
	sched.advance(1)
	check(s.data.cash == before and A.AIEpoch == lastTick(), "%s: plot taken again paid %d of back pay", case.name, s.data.cash - before)
end

check(next(empty.model.attrs) == nil, "the unowned plot got AI attributes")
local aiWarns = 0
for _, w in warnings do
	if string.find(w, "[AIDrivers]", 1, true) then
		aiWarns += 1
		print("warn: " .. w)
	end
end
check(aiWarns == 0, "%d [AIDrivers] warnings (tickPlot errors are hidden by its pcall)", aiWarns)
check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
