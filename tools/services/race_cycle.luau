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
-- Checks, over four slots and a grid draw:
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
--      out, the results go out and the driver (still running when the race closed) is taken out of
--      the race car to the leaderboards; cleanup leaves them there
--   4. a driver takes the flag with another still running and a third who quit: the finisher is
--      at the leaderboards at once (streamed first, car removed, velocity cleared), still entered,
--      paid, listed and counted at the results exactly as before; the runner goes at the results;
--      the quitter goes home; cleanup sends nobody at the leaderboards home. At the boards a
--      driver is let go (RaceFinished = the race, Races.held false: menus, shop, PADDOCK and free
--      roam open again) while still entered; one who drives off in a car before the results keeps it
--   5. the real buildGrid drawn 3,000 times (every event): entrants in the slowest and fastest cars
--      and the AI in the fastest and slowest cars of each grid all average the middle box, use every
--      box, and the box does not follow car speed; every AI rival's lap time (its car's ideal lap
--      over its skill) is inside the pace window drawn for one of the entrants' cars
--   After every slot: RaceEntered, RaceFinished and RaceVehicle cleared for every entrant,
--   RaceEntrants 0, the race gone, RaceLit 0; no '[RaceService]' warnings and no task errors.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Vector3 = require("../lib/rbxshim").Vector3
local CFrame = require("../lib/rbxshim").CFrame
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
	finish = finish,
	buildGrid = buildGrid,
	driverSkill = driverSkill,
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
	race = { started = 0, finishes = 0, wins = 0, podiums = 0, gpBest = 0, gpBestVehicle = "", gpPriorSkill = 0 },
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
-- the hub (Services/Lobby.spawnCFrame): the spawn, the race lobby and the finish arrival in one
local HOME, HUB = CFrame.new(400, 3, 0), CFrame.new(76, 3, 0)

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
		BOX_CALL = 0,
		wear = function()
			return 0
		end,
		stopLap = function()
			return nil -- no AI stops (the pit plan is not under test: tools/test_race_launch.luau)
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
			return HUB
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
-- the pit building far away from everyone (cleanup's on-foot-at-the-circuit test)
stubs["Shared.Config.Circuit"] = {
	SURFACE_Y = 0,
	Pit = { garageX0 = 1e5, garageBay = 14, wallZ = 1e5, garageFront = 1e5, garageDepth = 30 },
}
for _, name in { "Shared.Vehicle.VehicleSpecs", "Shared.Track.SpeedProfile" } do
	stubs[name] = {}
end
local warnings = {}
-- a seeded random stream (svcload's stand-in always answers the bottom of the range, which would
-- give every grid the same order): the grid draws in slot 5 need real draws
local seed = 20261203
local function unit(): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed / 2147483648
end
local SeededRandom = {
	new = function()
		return {
			NextNumber = function(_, a, b)
				local lo, hi = a or 0, b or 1
				return lo + (hi - lo) * unit()
			end,
			NextInteger = function(_, a, b)
				return a + math.floor(unit() * (b - a + 1))
			end,
		}
	end,
}
local RaceService, env = SvcLoad.load(source, "RaceService", {
	globals = { Random = SeededRandom },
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
	-- on foot, standing (sendToBoards checks the humanoid and clears the root's velocity)
	local hum = { Health = 100, SeatPart = nil, Sit = false }
	local root = { Parent = true, Position = Vector3.new(0, 3, 0), AssemblyLinearVelocity = "moving", AssemblyAngularVelocity = "spinning" }
	p.hum, p.root = hum, root
	p.Character = {
		Parent = true,
		PivotTo = function(_, cf)
			table.insert(p.pivots, cf)
			-- p.undo > 0: the driver's client puts the character back that many times (it owns it)
			if (p.undo or 0) > 0 then
				p.undo -= 1
			else
				root.Position = cf.Position
			end
		end,
		FindFirstChild = function(_, name)
			return if name == "HumanoidRootPart" then root else nil
		end,
		FindFirstChildOfClass = function(_, class)
			return if class == "Humanoid" then hum else nil
		end,
	}
	p.streamed = {}
	function p.RequestStreamAroundAsync(_, pos, timeout)
		table.insert(p.streamed, { pos = pos, timeout = timeout })
	end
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
		check(p:GetAttribute("RaceFinished") == nil, "%s: %s still has RaceFinished", name, p.Name)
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
	local key = workspace:GetAttribute("RaceEvent") -- this slot's (the next slot draws its own at once)
	to(S.gridAt + 1)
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
		-- three entrants make a grid with no AI (Races.aiFill), even though only one is left at the lights
		check(ai == 0 and aiDone == 0, "slot 2: %d AI cars on a grid of three entrants, wanted none", ai)
		check(me ~= nil and me.dnf and not me.finished, "slot 2: the driver who quit is not listed as retired")
		check(#awards == 1, "slot 2: %d cars in the results, wanted only the one driver who started", #awards)
	end
	check(state() == Races.States.Results, "slot 2: %s after the results, wanted Results", tostring(state()))
	to(quitAt + 1 + Races.RESULTS_SECONDS + 1)
	cleared("slot 2", { A, Q, F })
	check(models[Q] == plotCar, "slot 2: cleanup took the quitter's plot car")
	check(state() == Races.States.Idle, "slot 2: %s after cleanup, wanted Idle", tostring(state()))
end

-- 3. a driver who sits in the race car: the AI take the flag, the grace runs out and the results go
-- out: the race closed with them still running, so they go to the leaderboards at once (out of the
-- race car, on foot), and cleanup leaves them there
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
	check(models[P] ~= nil and models[P]:GetAttribute("Mode") == "Race", "slot 3: the race car went while the driver was still running")
	local pivots = #P.pivots
	to(flag + Races.FINISH_GRACE + 1)
	check(#results() == 2, "slot 3: no results once the grace ran out")
	check(models[P] == nil, "slot 3: still in the race car at the results")
	check(#P.pivots == pivots + 1 and P.pivots[#P.pivots] == HUB, "slot 3: not sent to the leaderboards at the results (pivots %s)", tostring(P.pivots[#P.pivots]))
	to(flag + Races.FINISH_GRACE + 1 + Races.RESULTS_SECONDS + 1)
	check(#P.pivots == pivots + 1, "slot 3: cleanup moved the driver away from the leaderboards (to %s)", tostring(P.pivots[#P.pivots]))
	cleared("slot 3", { P })
	check(state() == Races.States.Idle, "slot 3: %s after cleanup, wanted Idle", tostring(state()))
end

-- 4. a driver takes the chequered flag while another is still running: the finisher goes to the
-- leaderboards that moment (the arrival streamed in first, the race car removed, velocity cleared)
-- and is still entered (the results card and the held finish moments), the other is untouched
-- until the results; the finisher is paid, counted and listed exactly as before, cleanup leaves
-- both at the leaderboards. A driver who quits keeps going home.
do
	local S = slot(4)
	to(S.openAt + 1)
	local W, R, Q = newPlayer("Winner"), newPlayer("Runner"), newPlayer("Quitter4")
	for _, p in { W, R, Q } do
		check(join(p) == true, "slot 4: %s's entry refused", p.Name)
	end
	to(S.lightsAt + 5 * Races.LIGHT_INTERVAL + Races.LIGHTS_OUT_DELAY[2] + 0.5)
	local r = T.getRace()
	check(r ~= nil and state() == Races.States.Racing, "slot 4: not racing (%s)", tostring(state()))
	local lo = r.lightsOut
	to(lo + 3)
	-- the quitter's client undoes the first move too (the race car has just gone): moved again
	Q.undo = 1
	local qBefore = #Q.pivots
	check(leave(Q) == true, "slot 4: QUIT RACE refused")
	check(Q.pivots[#Q.pivots] == HOME, "slot 4: the driver who quit was not sent home (%s)", tostring(Q.pivots[#Q.pivots]))
	sched.advance(0.3)
	check(#Q.pivots == qBefore + 2 and (Q.root.Position - HOME.Position).Magnitude < 1, "slot 4: the move home the client undid was not made again (%d moves)", #Q.pivots - qBefore)
	local wCar = r.byPlayer[W]
	local before = #W.pivots
	local cash0 = PD.sessions[W].data.cash
	-- W crosses the line for the last time (raceCrossing calls finish at the flag)
	wCar.lap = r.laps
	-- the driver's client undoes the first move (it still owns the character, joined to the race
	-- seat on its side for a moment: Studio drive 2026-12-03 left the finisher where the car stopped)
	W.undo = 1
	T.finish(r, wCar, sched.now)
	check(state() == Races.States.Finishing, "slot 4: %s after the flag, wanted Finishing", tostring(state()))
	sched.advance(0.1)
	check(models[W] == nil, "slot 4: the finisher is still in the race car after the flag")
	check(#W.pivots == before + 1 and W.pivots[#W.pivots] == HUB, "slot 4: the finisher was not put at the leaderboards (%s)", tostring(W.pivots[#W.pivots]))
	-- the grid box streamed in at the grid (all entrants at once, the hub is far away), then the
	-- hub at the flag, before the move
	check(#W.streamed == 2 and (W.streamed[1].pos - stubs["Shared.Track.CircuitPath"].gridSlot(wCar.slot).Position).Magnitude < 0.01, "slot 4: the finisher's grid box was not streamed in at the grid (%d requests)", #W.streamed)
	check(W.streamed[#W.streamed].pos == HUB.Position, "slot 4: the hub was not streamed in first (%s)", tostring(W.streamed[#W.streamed].pos))
	check(W.root.AssemblyLinearVelocity ~= "moving" and W.root.AssemblyAngularVelocity ~= "spinning", "slot 4: the finisher's velocity was not cleared")
	check(W:GetAttribute("RaceFinished") ~= nil, "slot 4: the finisher was not let go at once (waited on the move checks)")
	sched.advance(0.3)
	check(#W.pivots == before + 2 and (W.root.Position - HUB.Position).Magnitude < 1, "slot 4: the move the client undid was not made again (%d moves, at %s)", #W.pivots - before, tostring(W.root.Position))
	sched.advance(1)
	check(#W.pivots == before + 2, "slot 4: the finisher was moved again once at the leaderboards (%d moves)", #W.pivots - before)
	check(W:GetAttribute("RaceEntered") ~= nil and T.entered[W] ~= nil, "slot 4: the finisher left the entry list at the flag (the results card and the held finish moments need it)")
	-- let go at the boards (2026-12-03 review): RaceFinished = the race, so Races.held is false and
	-- the menus, the shop, PADDOCK and free roam (VehicleService inGrandPrix) open again
	local raceId = workspace:GetAttribute("RaceId")
	check(W:GetAttribute("RaceFinished") == W:GetAttribute("RaceEntered"), "slot 4: the finisher at the boards was not let go (RaceFinished %s, RaceEntered %s)", tostring(W:GetAttribute("RaceFinished")), tostring(W:GetAttribute("RaceEntered")))
	check(not Races.held(raceId, W:GetAttribute("RaceEntered"), W:GetAttribute("RaceFinished")), "slot 4: the race still holds the finisher at the boards")
	check(R:GetAttribute("RaceFinished") == nil and Races.held(raceId, R:GetAttribute("RaceEntered"), R:GetAttribute("RaceFinished")), "slot 4: the driver still running was let go")
	check(models[R] ~= nil and models[R]:GetAttribute("Mode") == "Race" and #R.pivots == 0, "slot 4: the driver still running was moved or lost their car")
	check(PD.sessions[W].data.cash == cash0, "slot 4: paid at the flag, before the results")
	-- let go, the finisher takes a car out at the boards and drives off before the results
	local roam = attrs({ Name = "Roadster", PrimaryPart = { Position = Vector3.new(0, 0, 0) } })
	roam:SetAttribute("Mode", "Roam")
	models[W] = roam
	-- the grace runs out: results, then cleanup
	to(r.finishBy + 1)
	local res = results()
	local last = res[#res] and res[#res].args[1]
	local me, them
	for _, a in (last and last.awards) or {} do
		if a.userId == W.UserId then
			me = a
		elseif a.userId == R.UserId then
			them = a
		end
	end
	check(last ~= nil and last.raceId == r.id, "slot 4: no results for this race")
	check(me ~= nil and me.finished and me.pos == 1 and me.cash > 0, "slot 4: the finisher is not listed first with a prize (%s)", tostring(me and me.pos))
	check(me ~= nil and PD.sessions[W].data.cash == cash0 + me.cash, "slot 4: the finisher was paid %s, the card says %s", tostring(PD.sessions[W].data.cash - cash0), tostring(me and me.cash))
	local d = PD.sessions[W].data.race
	check(d.finishes == 1 and d.wins == 1 and d.podiums == 1, "slot 4: finishes/wins/podiums %d/%d/%d, wanted 1/1/1", d.finishes, d.wins, d.podiums)
	check(them ~= nil and not them.finished and not them.dnf, "slot 4: the driver still running is not listed running")
	check(models[R] == nil and R.pivots[#R.pivots] == HUB, "slot 4: the driver still running was not sent to the leaderboards at the results")
	check(R:GetAttribute("RaceFinished") == R:GetAttribute("RaceEntered") and R:GetAttribute("RaceEntered") ~= nil, "slot 4: the driver taken to the boards at the results was not let go")
	check(#W.pivots == before + 2, "slot 4: the finisher was moved again at the results")
	local wp, rp, qp = #W.pivots, #R.pivots, #Q.pivots
	to(sched.now + Races.RESULTS_SECONDS + 1)
	check(#W.pivots == wp and #R.pivots == rp, "slot 4: cleanup sent a driver at the leaderboards home (%s, %s)", tostring(W.pivots[#W.pivots]), tostring(R.pivots[#R.pivots]))
	check(#Q.pivots == qp, "slot 4: cleanup moved the driver who quit again")
	check(models[W] == roam, "slot 4: cleanup took away the car the finisher drove off in after the flag")
	models[W] = nil
	cleared("slot 4", { W, R, Q })
end

-- 5. the starting order is random for every car, every event: over many grids drawn by the real
-- buildGrid (two entrants in a slow and a fast car, the AI on cars round theirs), each entrant
-- and the AI in the fastest and in the slowest cars average the middle box, every box is used by
-- every kind of car, and the starting box does not follow car speed (until 2026-12-03 the AI
-- filled the boxes left over from the front back, slowest first)
do
	-- two entrants race no AI since 2026-12-05 (Races.aiFill); the draw is still checked on an AI grid
	-- of two entrants by putting the old fill back for this slot only
	local aiFill = Races.aiFill
	Races.aiFill = function(n: number): number
		return math.clamp(Races.AI_FILL_TO - n, 0, Races.MAX_GRID - n)
	end
	check(state() == Races.States.Idle and T.getRace() == nil, "slot 5: not idle before the grid draws (%s)", tostring(state()))
	local slowCar, fastCar
	for _, v in Vehicles.List do
		if not v.flying and not v.pass then
			if slowCar == nil or v.vmax < Vehicles.ById[slowCar].vmax then
				slowCar = v.id
			end
			if fastCar == nil or v.vmax > Vehicles.ById[fastCar].vmax then
				fastCar = v.id
			end
		end
	end
	local Slow, Fast = newPlayer("SlowCar"), newPlayer("FastCar")
	PD.sessions[Slow].data.owned[Catalog.vehicleItemId(slowCar)] = true
	PD.sessions[Fast].data.owned[Catalog.vehicleItemId(fastCar)] = true
	local N = 3000
	local sums: { [string]: number } = { slow = 0, fast = 0, aiFastest = 0, aiSlowest = 0 }
	local counts: { [string]: number } = { slow = 0, fast = 0, aiFastest = 0, aiSlowest = 0 }
	local boxesSeen: { [string]: { [number]: number } } = { slow = {}, fast = {}, ai = {} }
	local sxy, sx, sy, sxx, syy, m = 0, 0, 0, 0, 0, 0 -- box against vmax, every car
	local total = 0
	-- both entrants have no circuit best: the AI pace is drawn round AI_SKILL_DEFAULT as a share of
	-- the ideal lap of one entrant's car, and driven at that lap time in the AI's own car
	local D = Races.AI_SKILL_DEFAULT
	local lo = math.clamp(D + Races.AI_SKILL_SPREAD[1], Races.AI_SKILL[1], Races.AI_SKILL[2])
	local hi = math.clamp(D + Races.AI_SKILL_SPREAD[2], lo, Races.AI_SKILL[2])
	local offPace, aiCount = 0, 0
	for k = 1, N do
		T.entered[Slow] = slowCar
		T.entered[Fast] = fastCar
		local event = Races.Events[(k - 1) % #Races.Events + 1]
		local r = T.buildGrid(1000 + k, event)
		if not r then
			check(false, "slot 5: no grid drawn")
			break
		end
		total = #r.cars
		local aiTop, aiBottom
		for _, car in r.cars do
			local x, y = car.vmax, car.slot
			sxy += x * y
			sx += x
			sy += y
			sxx += x * x
			syy += y * y
			m += 1
			if car.player == Slow then
				sums.slow += car.slot
				counts.slow += 1
				boxesSeen.slow[car.slot] = (boxesSeen.slow[car.slot] or 0) + 1
			elseif car.player == Fast then
				sums.fast += car.slot
				counts.fast += 1
				boxesSeen.fast[car.slot] = (boxesSeen.fast[car.slot] or 0) + 1
			else
				boxesSeen.ai[car.slot] = (boxesSeen.ai[car.slot] or 0) + 1
				aiCount += 1
				local lap = LapTimes.GP[car.vehicle] / car.skill
				local inBand = car.skill >= Races.AI_SKILL[1] and car.skill <= Races.AI_SKILL[2]
				local edge = car.skill <= Races.AI_SKILL[1] + 1e-9 or car.skill >= Races.AI_SKILL[2] - 1e-9
				local matched = false
				for _, base in { slowCar, fastCar } do
					local ref = LapTimes.GP[base]
					if lap >= ref / (hi + 0.003) - 1e-6 and lap <= ref / (lo - 0.003) + 1e-6 then
						matched = true
					end
				end
				if not inBand or not (matched or edge) then
					offPace += 1
				end
				if aiTop == nil or car.vmax > aiTop.vmax then
					aiTop = car
				end
				if aiBottom == nil or car.vmax < aiBottom.vmax then
					aiBottom = car
				end
			end
		end
		if aiTop and aiBottom and aiTop.vmax > aiBottom.vmax then
			sums.aiFastest += aiTop.slot
			counts.aiFastest += 1
			sums.aiSlowest += aiBottom.slot
			counts.aiSlowest += 1
		end
		table.clear(T.entered)
	end
	for _, p in { Slow, Fast } do
		p:SetAttribute("RaceVehicle", nil)
	end
	local middle = (total + 1) / 2
	for key, c in counts do
		local mean = sums[key] / math.max(1, c)
		check(c > N / 4 and math.abs(mean - middle) < 0.25, "slot 5: %s starts in box %.2f on average over %d grids, wanted about %.1f", key, mean, c, middle)
	end
	for key, seen in boxesSeen do
		for box = 1, total do
			check((seen[box] or 0) > 0, "slot 5: %s never starts in box %d", key, box)
		end
	end
	check(offPace == 0, "slot 5: %d of %d AI rivals off the field's pace (lap time not inside the drawn window for an entrant's car, or skill outside %.2f-%.3f)", offPace, aiCount, Races.AI_SKILL[1], Races.AI_SKILL[2])
	local corr = (m * sxy - sx * sy) / math.sqrt(math.max(1e-9, (m * sxx - sx * sx) * (m * syy - sy * sy)))
	check(math.abs(corr) < 0.05, "slot 5: the starting box follows car speed (correlation %.3f)", corr)
	print(("grid draws: %d grids of %d, mean box slow entrant %.2f, fast entrant %.2f, fastest AI %.2f, slowest AI %.2f, box against speed %.3f"):format(
		N, total, sums.slow / math.max(1, counts.slow), sums.fast / math.max(1, counts.fast), sums.aiFastest / math.max(1, counts.aiFastest), sums.aiSlowest / math.max(1, counts.aiSlowest), corr))
	check(T.getRace() == nil, "slot 5: the grid draws left a race behind")
	Races.aiFill = aiFill
end

-- 6. an entrant's pace for the AI field: a best on this layout says it; a best from before the
-- corners were eased (gpPriorSkill, kept by the save migration) stands in until there is one, so a
-- returning player's first race is not drawn against a slower field; neither is the beginner default
do
	local P = newPlayer("Returning")
	local race = PD.sessions[P].data.race
	check(T.driverSkill(P) == Races.AI_SKILL_DEFAULT, "skill: no best and no prior pace is not the default")
	race.gpPriorSkill = 0.908
	check(math.abs(T.driverSkill(P) - 0.908) < 1e-9, "skill: the prior pace was not used (%.4f)", T.driverSkill(P))
	race.gpBest, race.gpBestVehicle = LapTimes.GP.F1 / 0.95, "F1"
	check(math.abs(T.driverSkill(P) - 0.95) < 1e-9, "skill: a best on this layout did not win over the prior pace (%.4f)", T.driverSkill(P))
	race.gpBest, race.gpBestVehicle, race.gpPriorSkill = 0, "", 2
	check(T.driverSkill(P) == Races.AI_SKILL[2], "skill: a prior pace past the band was not clamped")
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
