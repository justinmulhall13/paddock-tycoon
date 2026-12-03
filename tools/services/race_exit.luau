--!nocheck
-- Leaving a Grand Prix early in Services/RaceService: the REAL retire, leaveRace (QUIT RACE),
-- spawnRacer and raceCrossing (reached through a test hook) with the real Races, and stand-ins for
-- VehicleService, Plots, Lobby, PitService, CircuitPath, Net and PlayerData. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_exit.luau -a "$(cat src/server/Services/RaceService.luau)"
--
-- Checks that a driver whose race is over is never stuck:
--   * QUIT RACE mid-race: car removed, sent home, off the entry list (RaceEntered cleared, so free
--     roam, the shop, the HQ and the claim panel open again, and off the server's own list, so a
--     second QUIT RACE does not answer "The race has started"), still in the results
--   * disqualified for an impossible lap: the same (out of the car, home, off the list)
--   * the race car removed (the re-entry window ran out): off the list
--   * retired with the race car still there: RaceDone set (E gets out), and LeaveRace still takes
--     the driver out and home
--   * retired with the race car still there, then the car removed: off the list on the next tick
--   * QUIT RACE on the grid before the car was placed: the grid retry never spawns one
--   * QUIT RACE while the grid car is still being placed: the car that lands is removed
--   * a race car's tyre rule: only a pedal bicycle keeps fresh tyres; the Grand Prix Motorbike and
--     the cars wear and pit (a motorbike on fresh tyres beat the GP-1 over a race)
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Vector3 = require("../lib/rbxshim").Vector3
local Races = require("../../src/shared/Config/Races")
local Vehicles = require("../../src/shared/Config/Vehicles")
local LapTimes = require("../../src/shared/Config/LapTimes")

local USAGE = 'luau tools/services/race_exit.luau -a "$(cat src/server/Services/RaceService.luau)"'
local HOOK = [[RaceService.__t = {
	retire = retire,
	leaveRace = leaveRace,
	spawnRacer = spawnRacer,
	raceCrossing = raceCrossing,
	trackPlayer = trackPlayer,
	entered = entered,
	setRace = function(r) race = r end,
	newCar = newCar,
}]]
local source = SvcLoad.source((...), "RaceService", USAGE, HOOK)
local C = SvcLoad.checker("race_exit")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { cash = 0, race = { started = 0 } })

local function attrs(o)
	o.attrs = o.attrs or {}
	function o.SetAttribute(self, k, v)
		self.attrs[k] = v
	end
	function o.GetAttribute(self, k)
		return self.attrs[k]
	end
	return o
end

-- VehicleService: one active car per player
local models = {}
local spawned = 0
local VS = {}
function VS.active(p)
	return models[p]
end
function VS.despawn(p)
	models[p] = nil
end
function VS.occupied(p)
	return models[p] ~= nil
end
function VS.spawnAt(p, vehicle, _cf, mode)
	spawned += 1
	local m = attrs({ Name = vehicle, PrimaryPart = { Position = Vector3.new(0, 0, 0) } })
	m:SetAttribute("Mode", mode)
	models[p] = m
	return m
end

local HOME, HUB = "home", "hub" -- HUB: the spawn, the race lobby and the finish arrival in one
local stubs = {
	["Shared.Config.Races"] = Races,
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Config.LapTimes"] = LapTimes,
	["Shared.Config.Shop"] = { ProductByKey = {} },
	["Shared.Config.Tyres"] = { PIT_LIMIT = 80 },
	["Shared.Track.CircuitPath"] = {
		gridSlot = function()
			return { Position = Vector3.new(0, 0, 0) }
		end,
	},
	["Shared.Net.Net"] = net,
	["Services.PlayerData"] = PD,
	["Services.VehicleService"] = VS,
	["Services.Plots"] = {
		of = function(p)
			return p.plot
		end,
		spawnCFrame = function()
			return HOME
		end,
	},
	["Services.Lobby"] = {
		spawnCFrame = function()
			return HUB
		end,
	},
	["Services.PitService"] = {
		done = function() end,
		cancelJack = function() end,
	},
	["Services.RewardService"] = { check = function() end },
}
for _, name in { "Shared.Config.Circuit", "Shared.Config.Catalog", "Shared.Config.Teams", "Shared.Vehicle.VehicleSpecs", "Shared.Util.Format", "Shared.Track.TrackPath", "Shared.Track.PitLane", "Shared.Track.SpeedProfile", "Services.Leaderboards" } do
	stubs[name] = {}
end
local RaceService, env = SvcLoad.load(source, "RaceService", { sched = sched, stubs = stubs })
local T = RaceService.__t
assert(T and T.retire and T.leaveRace and T.spawnRacer and T.raceCrossing and T.trackPlayer and T.setRace, "RaceService test hook missing")
local workspace = env.workspace

-- a ground car with a GP lap time (its lap floor is LapTimes.GP x LAP_FLOOR)
local VID
for _, v in Vehicles.List or {} do
	if not v.flying and type(LapTimes.GP[v.id]) == "number" then
		VID = v.id
		break
	end
end
if not VID then
	for id, v in Vehicles.ById do
		if not v.flying and type(LapTimes.GP[id]) == "number" then
			VID = id
			break
		end
	end
end
assert(VID, "no ground car with a GP lap time")

local RACE_ID = 7
local n = 0
local function newDriver(opts)
	n += 1
	local where = {}
	local char = {
		Parent = true,
		PivotTo = function(_, cf)
			table.insert(where, cf)
		end,
		-- no humanoid or root here: sendHome's safe move just moves the model
		FindFirstChild = function()
			return nil
		end,
		FindFirstChildOfClass = function()
			return nil
		end,
	}
	local p = attrs({ UserId = n, Name = "P" .. n, Parent = true, Character = char, plot = if opts.noPlot then nil else {} })
	p.where = where
	PD.join(p, nil)
	p:SetAttribute("RaceEntered", RACE_ID)
	p:SetAttribute("RaceVehicle", VID)
	T.entered[p] = VID
	local car = {
		id = "p" .. n,
		player = p,
		name = p.Name,
		team = "Red",
		vehicle = VID,
		vmax = Vehicles.ById[VID].vmax,
		slot = n,
		t = { lapStart = nil, valid = true },
		lap = 0,
		checkpoints = {},
		cpNext = 0,
		finished = false,
		finishOrder = 0,
		penalty = 0,
		dnf = false,
		left = false,
		spawned = false,
		jumped = false,
		newRecord = false,
		disqualified = false,
		traction = 100,
		bicycle = false,
		pits = 0,
		pitAt = 0,
		sentWear = 0,
		sentCall = false,
	}
	if opts.inCar then
		VS.spawnAt(p, VID, nil, "Race")
		car.spawned = true
	end
	return p, car
end

local function newRace(state, cars)
	local r = { id = RACE_ID, state = state, laps = 4, cars = cars, byPlayer = {}, fastest = nil, standings = { state = state } }
	for _, car in cars do
		r.byPlayer[car.player] = car
	end
	workspace:SetAttribute("RaceId", RACE_ID)
	workspace:SetAttribute("RaceState", state)
	T.setRace(r)
	return r
end

local function offList(p, name)
	check(p:GetAttribute("RaceEntered") == nil, "%s: still entered (RaceEntered %s)", name, tostring(p:GetAttribute("RaceEntered")))
	check(p:GetAttribute("RaceVehicle") == nil, "%s: RaceVehicle still set", name)
	check(T.entered[p] == nil, "%s: still on the server's entry list", name)
end
local function wentHome(p, want, name)
	check(p.where[#p.where] == want, "%s: sent to %s, wanted %s", name, tostring(p.where[#p.where]), want)
end
local function leave(p)
	sched.advance(1) -- past the LeaveRace cooldown
	return T.leaveRace(p)
end

-- QUIT RACE mid-race
do
	local p, car = newDriver({ inCar = true })
	local other, ocar = newDriver({ inCar = true })
	local r = newRace(Races.States.Racing, { car, ocar })
	local ok = leave(p)
	check(ok == true, "quit mid-race: LeaveRace refused")
	check(car.dnf, "quit mid-race: not retired")
	check(models[p] == nil, "quit mid-race: race car still there")
	wentHome(p, HOME, "quit mid-race")
	offList(p, "quit mid-race")
	check(r.byPlayer[p] == car, "quit mid-race: dropped from the results")
	check(other:GetAttribute("RaceEntered") == RACE_ID, "quit mid-race: another driver lost their entry")
	check(T.entered[other] == VID, "quit mid-race: another driver left the server's entry list")
	-- QUIT RACE again: not "The race has started" (that was a driver still listed as entered)
	local again, why = leave(p)
	check(again == false and why == "You're not entered", "quit twice: answered %s", tostring(why))
end

-- QUIT RACE with no paddock: the hub, and off the list (the claim panel shows again)
do
	local p, car = newDriver({ inCar = true, noPlot = true })
	newRace(Races.States.Racing, { car })
	leave(p)
	wentHome(p, HUB, "quit without a paddock")
	offList(p, "quit without a paddock")
end

-- disqualified for an impossible lap
do
	local p, car = newDriver({ inCar = true })
	local r = newRace(Races.States.Racing, { car })
	car.t.lapStart = 100
	car.best = 1
	r.fastest = { id = car.id, time = 1 }
	T.raceCrossing(r, car, 101) -- a one-second lap
	check(car.dnf and car.disqualified, "disqualified: not retired and disqualified")
	check(r.fastest == nil, "disqualified: kept the fastest lap")
	check(models[p] == nil, "disqualified: left in the race car")
	wentHome(p, HOME, "disqualified")
	offList(p, "disqualified")
	check(r.byPlayer[p] == car, "disqualified: dropped from the results")
end

-- the race car removed (re-entry window ran out): retired and off the list at once
do
	local p, car = newDriver({ inCar = true })
	newRace(Races.States.Racing, { car })
	models[p] = nil
	T.retire(car, "You retired from the race")
	check(car.dnf, "car removed: not retired")
	offList(p, "car removed")
end

-- retired with the race car still there (missed the start with no chassis): E works (RaceDone),
-- and LeaveRace still takes the driver out and home
do
	local p, car = newDriver({ inCar = true })
	newRace(Races.States.Racing, { car })
	local m = models[p]
	T.retire(car, "You missed the start")
	check(m:GetAttribute("RaceDone") == true, "retired in the car: no RaceDone, so E is refused")
	m:SetAttribute("RaceDone", nil) -- the older trap: a dnf driver in a car never let go
	local ok = leave(p)
	check(ok == true, "retired in the car: LeaveRace refused")
	check(models[p] == nil, "retired in the car: race car still there")
	wentHome(p, HOME, "retired in the car")
	offList(p, "retired in the car")
end

-- retired with the race car still there, then the car is removed (got out, re-entry window ran
-- out): the next tracking tick takes the driver off the list, so QUIT RACE is not "started"
do
	local p, car = newDriver({ inCar = true })
	local other, ocar = newDriver({ inCar = true })
	local r = newRace(Races.States.Racing, { car, ocar })
	T.retire(car, "You missed the start")
	check(p:GetAttribute("RaceEntered") == RACE_ID, "retired then car removed: cleared while still in the car")
	T.trackPlayer(r, car, 10)
	check(T.entered[p] == VID, "retired then car removed: cleared while the race car is still there")
	models[p] = nil
	T.trackPlayer(r, car, 11)
	offList(p, "retired then car removed")
	check(r.byPlayer[p] == car, "retired then car removed: dropped from the results")
	check(T.entered[other] == VID, "retired then car removed: another driver left the entry list")
	local again, why = leave(p)
	check(again == false and why == "You're not entered", "retired then car removed: QUIT RACE answered %s", tostring(why))
end

-- QUIT RACE on the grid before the car was placed: the grid retry never puts them back
do
	local p, car = newDriver({ inCar = false })
	newRace(Races.States.Grid, { car })
	local ok = leave(p)
	check(ok == true, "quit on the grid: LeaveRace refused")
	check(car.dnf, "quit on the grid: not retired")
	offList(p, "quit on the grid")
	local before = spawned
	local placed = T.spawnRacer(car)
	check(placed == false and spawned == before and models[p] == nil, "quit on the grid: the grid retry spawned a race car")
	-- a driver still entered is placed as usual
	local q, qcar = newDriver({ inCar = false })
	newRace(Races.States.Grid, { qcar })
	check(T.spawnRacer(qcar) == true and models[q] ~= nil, "grid: an entered driver was not placed")
end

-- QUIT RACE while the grid car is still being placed (VehicleService.place yields streaming the
-- grid in): the car that lands afterwards is removed, not left held with nothing to release it
do
	local p, car = newDriver({ inCar = false })
	newRace(Races.States.Grid, { car })
	sched.advance(1) -- past the LeaveRace cooldown
	local realSpawnAt = VS.spawnAt
	local quitOk
	VS.spawnAt = function(who, vehicle, cf, mode)
		models[who] = nil -- place() clears the old car first, then yields
		quitOk = T.leaveRace(who)
		return realSpawnAt(who, vehicle, cf, mode)
	end
	local placed = T.spawnRacer(car)
	VS.spawnAt = realSpawnAt
	check(quitOk == true, "quit mid-spawn: LeaveRace refused")
	check(placed == false and not car.spawned, "quit mid-spawn: counted as placed on the grid")
	check(models[p] == nil, "quit mid-spawn: left in a held race car")
	wentHome(p, HOME, "quit mid-spawn")
	offList(p, "quit mid-spawn")
end

-- only a pedal bicycle races on tyres that never wear; the Grand Prix Motorbike wears and pits
do
	for _, v in Vehicles.List do
		if not v.flying then
			local car = T.newCar("tyres_" .. v.id, nil, "AI", "Red", v.id, 1)
			check(car.bicycle == (v.class == "Bicycle"), "%s: race tyre rule bicycle=%s (class %s)", v.id, tostring(car.bicycle), v.class)
		end
	end
	check(not T.newCar("moto", nil, "AI", "Red", "Moto", 1).bicycle, "the Grand Prix Motorbike should wear its tyres and pit like a car")
end

-- run out any delayed work (grid retries, re-entry windows), then: no task raised an error
sched.advance(60)
check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
