--!nocheck
-- Whole Grand Prix slots in Services/RaceService: the REAL race cycle (runCycle, buildGrid,
-- spawnRacer, the grid filter at the lights, lightsOut, the race tick, runOutAI, results and
-- cleanup) started by RaceService.init on a fake clock, with entries through the real JoinRace and
-- LeaveRace remotes. The real Races, Vehicles, Catalog, Teams, Shop, LapTimes and Format; stand-ins
-- for VehicleService, Plots, Lobby, PitService, Tyres, CircuitPath (a straight 1000-stud lap),
-- TrackPath, PitLane, Net and PlayerData. The AI's driving (its speed profile, launch and pit
-- plan) is swapped through a test hook for a steady AI_SPEED from lights out, so the field takes
-- the flag at a known time; the lap counting, the flag, the grace and the results stay real.
-- From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_cycle.luau -a "$(cat src/server/Services/RaceService.luau)"
--
-- Checks, over three slots:
--   1. nobody seated (the one entrant's save is not loaded at the grid): one "No entries for the
--      ... Next race in 15 minutes" toast, the entrant off the list (RaceEntered cleared by the
--      end-of-slot sweep), RaceEntrants 0, no race, back to Idle
--   2. three entrants, each race car placed for its driver's race team: one quits on the grid
--      (QUIT RACE) and takes out a plot car, one is never
--      placed (no car can be spawned). At the lights both are off the grid; the quitter gets no
--      "You couldn't make the grid" toast and keeps their plot car, the other gets one. The last
--      driver quits mid-race: the AI field runs the rest of the race out at once (runOutAI) and
--      the results show every AI car finished
--   3. a driver who sits in the race car without driving: the AI take the flag, the grace runs
--      out, the results go out and cleanup takes the race car away and sends the driver home
--   After every slot: RaceEntered and RaceVehicle cleared for every entrant, RaceEntrants 0, the
--   race gone, RaceLit 0; no '[RaceService]' warnings and no task errors.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Vector3 = require("../lib/rbxshim").Vector3
local Races = require("../../src/shared/Config/Races")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Catalog = require("../../src/shared/Config/Catalog")
local LapTimes = require("../../src/shared/Config/LapTimes")
local Teams = require("../../src/shared/Config/Teams")
local Shop = require("../../src/shared/Config/Shop")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/race_cycle.luau -a "$(cat src/server/Services/RaceService.luau)"'
local HOOK = [[RaceService.__t = {
	entered = entered,
	getRace = function() return race end,
	-- the AI's driving: (prepareAI, aiDistance, aiTimeAt) stand-ins
	useAI = function(prep, dist, timeAt) prepareAI, aiDistance, aiTimeAt = prep, dist, timeAt end,
}]]
local source = SvcLoad.source((...), "RaceService", USAGE, HOOK)
local C = SvcLoad.checker("race_cycle")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, {
	cash = 0,
	lifetimeCash = 0,
	owned = {},
	raceBoosts = 0,
	race = { started = 0, finishes = 0, wins = 0, podiums = 0, gpBest = 0, gpBestVehicle = "" },
})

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

-- VehicleService: one active car per player; spawnAt fails for a player with noSpawn
local models = {}
local VS = {}
function VS.active(p)
	return models[p]
end
function VS.despawn(p)
	models[p] = nil
end
function VS.occupied()
	return false -- nobody drives here: a race car's driver never moves it
end
function VS.fastestGround()
	return nil
end
function VS.enter() end
function VS.spawnAt(p, vehicle, _cf, mode, team)
	if p.noSpawn then
		return nil
	end
	local m = attrs({ Name = vehicle, PrimaryPart = { Position = Vector3.new(0, 0, 0) } })
	m:SetAttribute("Mode", mode)
	m.team = team -- the team the car is painted for (spawnRacer passes the driver's race team)
	models[p] = m
	return m
end

-- a straight 1000-stud lap: every position is on frame 1, distance 0
local LAP = 1000
local frames = {}
for i = 1, LAP / 4 do
	frames[i] = { position = Vector3.new((i - 1) * 4, 0, 0), forward = Vector3.new(1, 0, 0), right = Vector3.new(0, 0, 1), curvature = 0 }
end

local plotList = {}
for i, t in Teams.List do
	plotList[i] = { index = i, team = t, owner = nil }
end
local HOME, LOBBY = "home", "lobby"

local players = {
	GetPlayers = function()
		return {}
	end,
	GetPlayerByUserId = function()
		return nil
	end,
	PlayerAdded = SvcLoad.signal(sched),
	PlayerRemoving = SvcLoad.signal(sched),
}

local stubs = {
	["Shared.Config.Races"] = Races,
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Config.Catalog"] = Catalog,
	["Shared.Config.LapTimes"] = LapTimes,
	["Shared.Config.Teams"] = Teams,
	["Shared.Config.Shop"] = Shop,
	["Shared.Util.Format"] = Format,
	["Shared.Config.Tyres"] = {
		FULL = 100,
		FLOOR = 0,
		PIT_LIMIT = 80,
		AI_STOP_LAPS = 99, -- no AI stops (the pit plan is not under test)
		BOX_CALL = 0,
		wear = function()
			return 0
		end,
		grip = function()
			return 1
		end,
		lapFactor = function()
			return 1
		end,
	},
	["Shared.Track.CircuitPath"] = {
		get = function()
			return { frames = frames, spacing = 4, length = LAP, track = { width = 44, id = "gp" } }
		end,
		gridSlot = function()
			return { Position = Vector3.new(0, 0, 0) }
		end,
		contains = function()
			return false
		end,
		onPitLane = function()
			return false
		end,
	},
	["Shared.Track.TrackPath"] = {
		nearest = function()
			return 1, 0
		end,
	},
	["Shared.Track.PitLane"] = {
		window = function()
			return { entry = 0, limitIn = 0, limitOut = 0, exit = 0 }
		end,
	},
	["Shared.Net.Net"] = net,
	["Services.PlayerData"] = PD,
	["Services.VehicleService"] = VS,
	["Services.Plots"] = {
		of = function(p)
			return p.plot
		end,
		list = plotList,
		spawnCFrame = function()
			return HOME
		end,
		contains = function()
			return false
		end,
	},
	["Services.Lobby"] = {
		spawnCFrame = function()
			return LOBBY
		end,
	},
	["Services.PitService"] = {
		init = function() end,
		reset = function() end,
		done = function() end,
		cancelJack = function() end,
	},
	["Services.RewardService"] = { check = function() end },
	["Services.Leaderboards"] = {},
}
for _, name in { "Shared.Config.Circuit", "Shared.Vehicle.VehicleSpecs", "Shared.Track.SpeedProfile" } do
	stubs[name] = {}
end
local warnings = {}
local RaceService, env = SvcLoad.load(source, "RaceService", {
	sched = sched,
	stubs = stubs,
	services = { Players = players },
	warnings = warnings,
	quiet = true,
})
local T = RaceService.__t
assert(T and T.useAI and T.getRace and T.entered, "RaceService test hook missing")
local workspace = env.workspace

-- the AI drive a steady AI_SPEED from lights out
local AI_SPEED = 50 -- studs/s: a lap every 20 s
T.useAI(function(car)
	car.profile = {}
end, function(r, car, at)
	local lo = r.lightsOut
	if not lo then
		return car.t.distance
	end
	return car.d0 + AI_SPEED * math.max(0, at - lo)
end, function(r, car, d)
	local lo = r.lightsOut
	return if lo then lo + (d - car.d0) / AI_SPEED else nil
end)

RaceService.init()

-- a cash ground car every entrant owns
local CAR
for _, v in Vehicles.List or {} do
	if not v.flying and not v.pass then
		CAR = v.id
		break
	end
end
assert(CAR, "Vehicles: need a cash ground car")

local n = 0
local function newPlayer(name)
	n += 1
	local p = attrs({ UserId = n, Name = name, DisplayName = name, Parent = true })
	-- their own paddock (sendHome takes them there), each on its own team
	p.plot = plotList[(n - 1) % #plotList + 1]
	p.plot.owner = p
	p.pivots = {}
	p.Character = {
		Parent = true,
		PivotTo = function(_, cf)
			table.insert(p.pivots, cf)
		end,
		FindFirstChild = function()
			return nil
		end,
		FindFirstChildOfClass = function()
			return nil
		end,
	}
	local s = PD.join(p, { owned = {} })
	s.data.owned[Catalog.vehicleItemId(CAR)] = true
	return p
end

local function join(p)
	sched.advance(0.6) -- past the JoinRace / LeaveRace cooldown
	return net.func("JoinRace").OnServerInvoke(p, CAR)
end
local function leave(p)
	sched.advance(0.6)
	return net.func("LeaveRace").OnServerInvoke(p)
end
local function to(t)
	if t > sched.now then
		sched.advance(t - sched.now)
	end
end
local function toasts(p, text)
	local k = 0
	for _, e in net.of("Notify", p) do
		if e.args[1] == text then
			k += 1
		end
	end
	return k
end
local function toastsAll(pattern)
	local out = {}
	for _, e in net.sent do
		if e.name == "Notify" and e.all and string.find(e.args[1], pattern, 1, true) then
			table.insert(out, e.args[1])
		end
	end
	return out
end
local function results()
	return net.of("RaceResult")
end
local function state()
	return workspace:GetAttribute("RaceState")
end
local function cleared(name, list)
	for _, p in list do
		check(p:GetAttribute("RaceEntered") == nil, "%s: %s still RaceEntered (free roam, the shop and the HQ stay locked)", name, p.Name)
		check(p:GetAttribute("RaceVehicle") == nil, "%s: %s still has RaceVehicle", name, p.Name)
		check(T.entered[p] == nil, "%s: %s still on the server's entry list", name, p.Name)
	end
	check(workspace:GetAttribute("RaceEntrants") == 0, "%s: RaceEntrants %s, wanted 0", name, tostring(workspace:GetAttribute("RaceEntrants")))
	check(T.getRace() == nil, "%s: the race is still held", name)
	check(workspace:GetAttribute("RaceLit") == 0, "%s: RaceLit %s", name, tostring(workspace:GetAttribute("RaceLit")))
end

-- each slot's times (init ran at 0: the first race is FIRST_DELAY in, then every INTERVAL)
local function slot(k)
	local raceAt = Races.FIRST_DELAY + (k - 1) * Races.INTERVAL
	local gridAt = raceAt - Races.ENTRIES_CLOSE_LEAD
	return { raceAt = raceAt, openAt = gridAt - Races.OPEN_SECONDS, gridAt = gridAt, lightsAt = gridAt + Races.GRID_SECONDS }
end

-- 1. nobody seated: the one entrant's save is not loaded when the grid is drawn
do
	local S = slot(1)
	to(S.openAt - 1)
	check(state() == Races.States.Idle, "slot 1: %s before registration, wanted Idle", tostring(state()))
	to(S.openAt + 1)
	check(state() == Races.States.Open, "slot 1: %s once registration opened", tostring(state()))
	local g = newPlayer("Ghost")
	check(join(g) == true, "slot 1: entry refused")
	check(g:GetAttribute("RaceEntered") ~= nil, "slot 1: entered without RaceEntered")
	PD.sessions[g] = nil -- the save went (a reload); the player is still in the server
	to(S.gridAt + 1)
	local key = workspace:GetAttribute("RaceEvent")
	local eventName = tostring(key)
	for _, e in Races.Events do
		if e.key == key then
			eventName = e.name
		end
	end
	local none = toastsAll("No entries")
	local minutes = math.floor((Races.INTERVAL + Races.ENTRIES_CLOSE_LEAD) / 60 + 0.5)
	local want = ("No entries for the %s. Next race in %d minutes"):format(eventName, minutes)
	check(#none == 1 and none[1] == want, "slot 1: 'No entries' toasts %d (%s), wanted one '%s'", #none, tostring(none[1]), want)
	check(state() == Races.States.Idle, "slot 1: %s after an empty grid, wanted Idle", tostring(state()))
	check(#results() == 0, "slot 1: results sent for a race that never ran")
	cleared("slot 1", { g })
	PD.join(g, { owned = {} })
end

-- 2. a quit on the grid, a driver never placed, and the last driver quitting mid-race
local A, Q, F
do
	local S = slot(2)
	to(S.openAt + 1)
	A, Q, F = newPlayer("Stayer"), newPlayer("Quitter"), newPlayer("Unplaced")
	F.noSpawn = true
	for _, p in { A, Q, F } do
		check(join(p) == true, "slot 2: %s's entry refused", p.Name)
	end
	check(workspace:GetAttribute("RaceEntrants") == 3, "slot 2: %s entrants", tostring(workspace:GetAttribute("RaceEntrants")))
	to(S.gridAt + 2)
	local r = T.getRace()
	check(r ~= nil and state() == Races.States.Grid, "slot 2: no grid (%s)", tostring(state()))
	check(models[A] ~= nil and models[Q] ~= nil and models[F] == nil, "slot 2: the grid cars were not placed as expected")
	for _, p in { A, Q } do
		local car, m = r and r.byPlayer[p], models[p]
		check(car ~= nil and m ~= nil and car.team ~= nil and m.team == car.team, "slot 2: %s's race car painted for %s, wanted their race team %s", p.Name, tostring(m and m.team), tostring(car and car.team))
	end
	-- QUIT RACE on the grid, then out in a plot car before the lights
	check(leave(Q) == true, "slot 2: QUIT RACE on the grid refused")
	check(models[Q] == nil and Q.pivots[#Q.pivots] == HOME, "slot 2: the quitter is still in the race car, or not sent home")
	local plotCar = attrs({ Name = CAR, PrimaryPart = { Position = Vector3.new(500, 0, 500) } })
	plotCar:SetAttribute("Mode", "Plot")
	models[Q] = plotCar
	to(S.lightsAt + 0.5)
	check(state() == Races.States.Lights, "slot 2: %s at the lights, wanted Lights", tostring(state()))
	check(r and r.byPlayer[Q] == nil and r.byPlayer[F] == nil and r.byPlayer[A] ~= nil, "slot 2: the grid filter kept the wrong drivers")
	local inCars = {}
	for _, car in r.cars do
		if car.player then
			inCars[car.player] = true
		end
	end
	check(inCars[A] and not inCars[Q] and not inCars[F], "slot 2: a driver off the grid is still among the race cars")
	check(models[Q] == plotCar, "slot 2: the quitter's plot car was taken away at the lights")
	check(toasts(Q, "You couldn't make the grid this time") == 0, "slot 2: the quitter was told they couldn't make the grid")
	check(toasts(Q, "You retired from the race") == 1, "slot 2: the quitter got %d retire toasts, wanted 1", toasts(Q, "You retired from the race"))
	check(toasts(F, "You couldn't make the grid this time") == 1, "slot 2: the unplaced driver got %d 'couldn't make the grid' toasts", toasts(F, "You couldn't make the grid this time"))
	for _, p in { Q, F } do
		check(p:GetAttribute("RaceEntered") == nil and T.entered[p] == nil, "slot 2: %s still entered after the lights", p.Name)
	end
	-- lights out, then the last driver quits two laps short of the flag
	to(S.lightsAt + 5 * Races.LIGHT_INTERVAL + Races.LIGHTS_OUT_DELAY[2] + 0.5)
	check(state() == Races.States.Racing and r.lightsOut ~= nil, "slot 2: not racing after the lights (%s)", tostring(state()))
	local lo = r.lightsOut
	to(lo + 5)
	check(#results() == 0, "slot 2: results before anyone finished")
	check(leave(A) == true, "slot 2: QUIT RACE mid-race refused")
	local quitAt = sched.now
	to(quitAt + 1)
	local res = results()
	check(#res == 1, "slot 2: %d results a second after the last driver quit, wanted 1 at once", #res)
	if res[1] then
		local awards = res[1].args[1].awards
		local ai, aiDone, me = 0, 0, nil
		for _, a in awards do
			if a.userId == nil then
				ai += 1
				if a.finished then
					aiDone += 1
				end
			elseif a.userId == A.UserId then
				me = a
			end
		end
		check(ai > 0 and aiDone == ai, "slot 2: %d of %d AI cars finished in the results (runOutAI)", aiDone, ai)
		check(me ~= nil and me.dnf and not me.finished, "slot 2: the driver who quit is not listed as retired")
		check(#awards == ai + 1, "slot 2: %d cars in the results, wanted the AI and the one driver who started", #awards)
		check(awards[1].userId == nil and awards[1].pos == 1, "slot 2: an AI car does not lead the results")
	end
	check(state() == Races.States.Results, "slot 2: %s after the results, wanted Results", tostring(state()))
	to(quitAt + 1 + Races.RESULTS_SECONDS + 1)
	cleared("slot 2", { A, Q, F })
	check(models[Q] == plotCar, "slot 2: cleanup took the quitter's plot car")
	check(state() == Races.States.Idle, "slot 2: %s after cleanup, wanted Idle", tostring(state()))
end

-- 3. a driver who sits in the race car: the AI take the flag, the grace runs out, cleanup sends
-- them home without the race car
do
	local S = slot(3)
	to(S.openAt + 1)
	local P = newPlayer("Sitter")
	check(join(P) == true, "slot 3: entry refused")
	to(S.lightsAt + 5 * Races.LIGHT_INTERVAL + Races.LIGHTS_OUT_DELAY[2] + 0.5)
	local r = T.getRace()
	check(r ~= nil and state() == Races.States.Racing, "slot 3: not racing (%s)", tostring(state()))
	local lo = r and r.lightsOut or sched.now
	local flag = lo + r.laps * LAP / AI_SPEED
	to(flag + 1)
	check(state() == Races.States.Finishing, "slot 3: %s after the AI took the flag, wanted Finishing", tostring(state()))
	check(#results() == 1, "slot 3: results before the grace ran out")
	to(flag + Races.FINISH_GRACE + 1)
	check(#results() == 2, "slot 3: no results once the grace ran out")
	check(models[P] ~= nil and models[P]:GetAttribute("Mode") == "Race", "slot 3: the race car went before cleanup")
	local pivots = #P.pivots
	to(flag + Races.FINISH_GRACE + 1 + Races.RESULTS_SECONDS + 1)
	check(models[P] == nil, "slot 3: cleanup left the driver in the race car")
	check(#P.pivots == pivots + 1 and P.pivots[#P.pivots] == HOME, "slot 3: cleanup did not send the driver home")
	cleared("slot 3", { P })
	check(state() == Races.States.Idle, "slot 3: %s after cleanup, wanted Idle", tostring(state()))
end

local raceWarns = 0
for _, w in warnings do
	if string.find(w, "[RaceService]", 1, true) then
		raceWarns += 1
		print("warn: " .. w)
	end
end
check(raceWarns == 0, "%d [RaceService] warnings (the race cycle's pcall hides its errors)", raceWarns)
check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
