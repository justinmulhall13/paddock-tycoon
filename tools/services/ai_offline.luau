--!nocheck
-- Offline AI driver pay in Services/AIDrivers: the REAL Loaded handler and offline() with the real
-- Economy, Format and Vehicles, and stand-ins for PlayerData (SvcLoad.fakePlayerData, with a
-- globalMult that counts the 2x Cash pass and a running boost like the real one), Plots,
-- Progress, TrackPath, SpeedProfile and Net. From the repo root (tools/test_services.sh runs it):
--
--   luau tools/services/ai_offline.luau -a "$(cat src/server/Services/AIDrivers.luau)"
--
-- Checks:
--   * the pay waits for the pass check: done 10 seconds in, it pays then, with 2x Cash counted
--   * the time away is counted from the join, not from when the pay lands
--   * no pass check at all: paid once the 30-second wait runs out, without the pass
--   * leaving 2 seconds in pays nothing and leaves offlinePaid false (the save keeps lastOnline)
--   * leaving and rejoining: only the new session is paid, once
--   * away under a minute, no drivers, no car, a first join: nothing paid, offlinePaid still set
--   * a running boost does not double offline pay
--   * one driver earns half of two; five (Economy.MAX_AI_DRIVERS) earn five times one; six pay as five
--   * the time away is capped at Economy.OFFLINE_CAP_SECONDS
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Economy = require("../../src/shared/Config/Economy")
local Format = require("../../src/shared/Util/Format")
local Vehicles = require("../../src/shared/Config/Vehicles")

local USAGE = 'luau tools/services/ai_offline.luau -a "$(cat src/server/Services/AIDrivers.luau)"'
local source = SvcLoad.source((...), "AIDrivers", USAGE)
local C = SvcLoad.checker("ai_offline")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { cash = 0, lastOnline = 0, boostSeconds = 0 })
-- like PlayerData.globalMult: the 2x Cash pass and a running boost each double it
function PD.globalMult(player)
	local s = PD.sessions[player]
	if not s then
		return 1
	end
	return (if s.passes.CashX2 then 2 else 1) * (if s.data.boostSeconds > 0 then 2 else 1)
end

local PER_LAP = 100 -- one AI lap's cash at a multiplier of 1
local PROFILE_LAP = 40 -- seconds, the car's ideal lap on the layout
local LAP = PROFILE_LAP * Economy.AI_LAP_SLOWDOWN

local plot = { index = 1, origin = "origin", owner = nil, model = { SetAttribute = function() end } }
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
		build = function()
			return { lapTime = PROFILE_LAP }
		end,
	},
	["Shared.Net.Net"] = net,
	["Services.PlayerData"] = PD,
	["Services.Plots"] = {
		list = { plot },
		of = function(p)
			return p.plot
		end,
		Released = SvcLoad.signal(sched),
	},
}
local AIDrivers = SvcLoad.load(source, "AIDrivers", { sched = sched, stubs = stubs })
AIDrivers.init()

local function expected(away, mult, drivers)
	away = math.min(away, Economy.OFFLINE_CAP_SECONDS)
	return math.floor(PER_LAP * mult * math.min(Economy.MAX_AI_DRIVERS, drivers) * (away / LAP) * Economy.OFFLINE_SHARE)
end

local n = 0
local function newPlayer()
	n += 1
	return { UserId = n, Name = "P" .. n, plot = plot }
end

-- a session `away` seconds after the last save, with `drivers` hired; fires PlayerData.Loaded
local function join(p, away, opts)
	opts = opts or {}
	-- the service's os.time() is the fake clock's: sched.base + whole seconds
	local s = PD.join(p, { cash = 0, lastOnline = if away then sched.base + math.floor(sched.now) - away else 0, boostSeconds = opts.boost or 0 })
	s.derived.aiDrivers = if opts.drivers == nil then 2 else opts.drivers
	s.derived.bestVehicle = if opts.noCar then nil else "RustyBike"
	s.passesChecked = opts.checked == true
	s.offlinePaid = false
	PD.Loaded._fire(p, s)
	return s
end

local function notes(p)
	return #net.of("Notify", p)
end

-- the pass check lands 10 seconds in, with 2x Cash: paid then, with the pass, from the join
do
	local p = newPlayer()
	local away = 3 * 3600
	local s = join(p, away)
	sched.advance(10)
	check(s.data.cash == 0 and not s.offlinePaid, "slow pass check: paid before the check (cash %d)", s.data.cash)
	s.passes.CashX2 = true
	s.passesChecked = true
	sched.advance(1)
	local want = expected(away, 2, 2)
	check(s.offlinePaid, "slow pass check: offlinePaid not set")
	check(s.data.cash == want, "slow pass check: paid %d, wanted %d (2x Cash, time away from the join)", s.data.cash, want)
	check(s.data.cash ~= expected(away + 10, 2, 2), "slow pass check: time away counted to the pay, not the join")
	check(notes(p) == 1, "slow pass check: %d toasts, wanted 1", notes(p))
	sched.advance(60)
	check(s.data.cash == want, "slow pass check: paid twice")
	PD.sessions[p] = nil
end

-- the pass check never comes: paid without it after 4 + 30 seconds
do
	local p = newPlayer()
	local away = 3600
	local s = join(p, away)
	sched.advance(33)
	check(s.data.cash == 0 and not s.offlinePaid, "no pass check: paid before the wait ran out")
	sched.advance(2)
	local want = expected(away, 1, 2)
	check(s.offlinePaid and s.data.cash == want, "no pass check: paid %d, wanted %d", s.data.cash, want)
	PD.sessions[p] = nil
end

-- the pass check already done: paid 4 seconds in
do
	local p = newPlayer()
	local s = join(p, 3600, { checked = true })
	sched.advance(3.9)
	check(s.data.cash == 0, "quick join: paid before the delay")
	sched.advance(0.2)
	check(s.data.cash == expected(3600, 1, 2), "quick join: paid %d, wanted %d", s.data.cash, expected(3600, 1, 2))
	PD.sessions[p] = nil
end

-- leaving 2 seconds in: nothing paid, offlinePaid stays false (the save keeps lastOnline)
do
	local p = newPlayer()
	local s = join(p, 3600, { checked = true })
	sched.advance(2)
	PD.sessions[p] = nil
	sched.advance(40)
	check(s.data.cash == 0, "quick leave: paid %d after leaving", s.data.cash)
	check(not s.offlinePaid, "quick leave: offlinePaid set, so the time away would be lost")
	check(notes(p) == 0, "quick leave: toasted a player who left")
end

-- leaving and rejoining before the first pay: only the new session is paid, once
do
	local p = newPlayer()
	local old = join(p, 3600)
	sched.advance(2)
	PD.sessions[p] = nil
	local new = join(p, 3600, { checked = true })
	sched.advance(40)
	check(old.data.cash == 0 and not old.offlinePaid, "rejoin: the old session was paid")
	check(new.data.cash == expected(3600, 1, 2), "rejoin: new session paid %d, wanted %d (once)", new.data.cash, expected(3600, 1, 2))
	check(notes(p) == 1, "rejoin: %d toasts, wanted 1", notes(p))
	PD.sessions[p] = nil
end

-- nothing due: still settled, so saves stamp lastOnline from now on
for _, case in
	{
		{ name = "away under a minute", away = 50, opts = { checked = true } },
		{ name = "no drivers", away = 3600, opts = { checked = true, drivers = 0 } },
		{ name = "no car", away = 3600, opts = { checked = true, noCar = true } },
		{ name = "first join", away = nil, opts = { checked = true } },
	}
do
	local p = newPlayer()
	local s = join(p, case.away, case.opts)
	sched.advance(5)
	check(s.offlinePaid, "%s: offlinePaid not set", case.name)
	check(s.data.cash == 0 and notes(p) == 0, "%s: paid %d", case.name, s.data.cash)
	PD.sessions[p] = nil
end

-- a running boost (globalMult doubled) does not double offline pay
do
	local p = newPlayer()
	local s = join(p, 3600, { checked = true, boost = 600 })
	sched.advance(5)
	check(s.data.cash == expected(3600, 1, 2), "boost: paid %d, wanted %d (boosts count online only)", s.data.cash, expected(3600, 1, 2))
	PD.sessions[p] = nil
end

-- one driver earns half of two
do
	local p = newPlayer()
	local s = join(p, 3600, { checked = true, drivers = 1 })
	sched.advance(5)
	check(s.data.cash == expected(3600, 1, 1), "one driver: paid %d, wanted %d", s.data.cash, expected(3600, 1, 1))
	PD.sessions[p] = nil
end

-- five drivers (Economy.MAX_AI_DRIVERS) earn five times one; six hired pay as five
do
	check(Economy.MAX_AI_DRIVERS == 5, "Economy.MAX_AI_DRIVERS is %d, wanted 5", Economy.MAX_AI_DRIVERS)
	local one = expected(3600, 1, 1)
	local p = newPlayer()
	local s = join(p, 3600, { checked = true, drivers = 5 })
	sched.advance(5)
	check(s.data.cash == expected(3600, 1, 5), "five drivers: paid %d, wanted %d", s.data.cash, expected(3600, 1, 5))
	check(math.abs(s.data.cash - 5 * one) <= 5, "five drivers: paid %d, not five times one driver's %d", s.data.cash, one)
	PD.sessions[p] = nil

	p = newPlayer()
	s = join(p, 3600, { checked = true, drivers = 6 })
	sched.advance(5)
	check(s.data.cash == expected(3600, 1, 5), "six hired: paid %d, wanted %d (five drivers)", s.data.cash, expected(3600, 1, 5))
	PD.sessions[p] = nil
end

-- the time away is capped
do
	local p = newPlayer()
	local s = join(p, 10 * Economy.OFFLINE_CAP_SECONDS, { checked = true })
	sched.advance(5)
	local want = expected(Economy.OFFLINE_CAP_SECONDS, 1, 2)
	check(s.data.cash == want, "cap: paid %d, wanted %d", s.data.cash, want)
	PD.sessions[p] = nil
end

check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
