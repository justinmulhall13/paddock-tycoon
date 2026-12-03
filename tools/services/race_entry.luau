--!nocheck
-- Entering a Grand Prix before the lights in Services/RaceService: the REAL joinRace (JoinRace),
-- leaveRace (LeaveRace) while entries are open, and the PlayerRemoving handler RaceService.init
-- connects, with the real Races, Vehicles and Catalog, and stand-ins for VehicleService, Plots,
-- Lobby, PitService, CircuitPath, PitLane, Net and PlayerData. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/race_entry.luau -a "$(cat src/server/Services/RaceService.luau)"
--
-- Checks the entry count (RaceEntrants, which the grid is built from) and the RaceEntered /
-- RaceVehicle attributes (they gate free roam, the shop and the HQ) through:
--   * entering, then switching car (still one entrant), then withdrawing (none, attributes clear)
--   * JoinRace and LeaveRace sharing one cooldown
--   * a flying car, a car not owned, a pass car without the pass: refused, nothing changes
--   * a full grid (Races.MAX_GRID): the next driver is refused, a driver already in can switch car
--   * entering, then leaving the game: the count drops and the driver is off the entry list
--   * entries closed (the grid is out): JoinRace refused, LeaveRace says the race has started
--   * the grid's teams (entrantTeams): a paddock owner races for their own team; an entrant with no
--     paddock yet takes a team no paddock owner holds and no other entrant races for, never the
--     Red owner's colour, crew and box
--   * the AI rivals' cars (ladder, Races.aiVehicle): the ladder holds no Robux pass car or flyer;
--     a rival drives a Robux car only when drawn round an entrant in that very car, so a Heritage
--     '76 entrant is never lapped by an AI Apex Hypercar in a Feature Race; a Hypercar entrant
--     races the top of the cash ladder or Hypercars, not the bicycles
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Vector3 = require("../lib/rbxshim").Vector3
local Races = require("../../src/shared/Config/Races")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Catalog = require("../../src/shared/Config/Catalog")
local LapTimes = require("../../src/shared/Config/LapTimes")
local Teams = require("../../src/shared/Config/Teams")

local USAGE = 'luau tools/services/race_entry.luau -a "$(cat src/server/Services/RaceService.luau)"'
local HOOK = [[RaceService.__t = {
	joinRace = joinRace,
	leaveRace = leaveRace,
	entered = entered,
	entrantTeams = entrantTeams,
	count = function() return enteredCount end,
	lastCall = lastCall,
	ladder = ladder,
}]]
local source = SvcLoad.source((...), "RaceService", USAGE, HOOK)
local C = SvcLoad.checker("race_entry")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { cash = 0, owned = {}, race = { started = 0 } })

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

local VS = {}
function VS.active()
	return nil
end
function VS.despawn() end
function VS.occupied()
	return false
end

-- the six paddocks, one per team (Services/Plots), and who owns which
local plotOf = {}
local plotList = {}
for i, t in Teams.List do
	plotList[i] = { index = i, team = t, owner = nil }
end

local stubs = {
	["Shared.Config.Races"] = Races,
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Config.Catalog"] = Catalog,
	["Shared.Config.LapTimes"] = LapTimes,
	["Shared.Config.Teams"] = Teams,
	["Shared.Config.Shop"] = { ProductByKey = {} },
	["Shared.Config.Tyres"] = { PIT_LIMIT = 80 },
	["Shared.Track.CircuitPath"] = {
		get = function()
			return { frames = {}, spacing = 4, length = 1000, track = { width = 44 } }
		end,
		gridSlot = function()
			return { Position = Vector3.new(0, 0, 0) }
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
		-- plotOf[player] is their paddock (nil: none yet); list is every paddock, with its owner
		of = function(p)
			return plotOf[p]
		end,
		list = plotList,
	},
	["Services.Lobby"] = {
		spawnCFrame = function()
			return "lobby"
		end,
		boardsCFrame = function()
			return "boards"
		end,
	},
	["Services.PitService"] = {
		init = function() end,
		reset = function() end,
		done = function() end,
		cancelJack = function() end,
	},
	["Services.RewardService"] = { check = function() end },
}
for _, name in { "Shared.Config.Circuit", "Shared.Vehicle.VehicleSpecs", "Shared.Util.Format", "Shared.Track.TrackPath", "Shared.Track.SpeedProfile", "Services.Leaderboards" } do
	stubs[name] = {}
end
local RaceService, env = SvcLoad.load(source, "RaceService", { sched = sched, stubs = stubs, services = { Players = players } })
local T = RaceService.__t
assert(T and T.joinRace and T.leaveRace and T.entered and T.count, "RaceService test hook missing")
local workspace = env.workspace
RaceService.init() -- connects PlayerRemoving; the first race cycle waits minutes for registration

-- two ground cars bought with cash, a pass car and a flyer
local ground = {}
local passCar, flyer
for _, v in Vehicles.List or {} do
	if v.flying then
		flyer = flyer or v
	elseif v.pass then
		passCar = passCar or v
	else
		table.insert(ground, v)
	end
end
assert(#ground >= 2 and passCar and flyer, "Vehicles: need two cash cars, a pass car and a flyer")
local CAR, CAR2 = ground[1].id, ground[2].id

local n = 0
local function newPlayer(owns)
	n += 1
	local p = attrs({ UserId = n, Name = "P" .. n, Parent = true })
	local s = PD.join(p, { owned = {} })
	for _, id in owns or { CAR, CAR2 } do
		s.data.owned[Catalog.vehicleItemId(id)] = true
	end
	return p, s
end

local function open()
	workspace:SetAttribute("RaceId", 3)
	workspace:SetAttribute("RaceState", Races.States.Open)
end
local function entrants()
	return workspace:GetAttribute("RaceEntrants")
end
local function cooled()
	sched.advance(0.6) -- past the JoinRace / LeaveRace cooldown
end
local function isIn(p, vid, name)
	check(p:GetAttribute("RaceEntered") == 3, "%s: RaceEntered %s, wanted 3", name, tostring(p:GetAttribute("RaceEntered")))
	check(p:GetAttribute("RaceVehicle") == vid, "%s: RaceVehicle %s, wanted %s", name, tostring(p:GetAttribute("RaceVehicle")), vid)
	check(T.entered[p] == vid, "%s: server list has %s, wanted %s", name, tostring(T.entered[p]), vid)
end
local function isOut(p, name)
	check(p:GetAttribute("RaceEntered") == nil, "%s: still RaceEntered", name)
	check(p:GetAttribute("RaceVehicle") == nil, "%s: still RaceVehicle", name)
	check(T.entered[p] == nil, "%s: still on the server's entry list", name)
end
local function count(want, name)
	check(T.count() == want and entrants() == want, "%s: %s entrants (attribute %s), wanted %d", name, tostring(T.count()), tostring(entrants()), want)
end

open()
count(0, "start")

-- enter, switch car, withdraw
do
	local p = newPlayer()
	local ok, msg = T.joinRace(p, CAR)
	check(ok == true, "enter: refused (%s)", tostring(msg))
	isIn(p, CAR, "enter")
	count(1, "enter")
	-- JoinRace and LeaveRace share the cooldown
	local quick, why = T.leaveRace(p)
	check(quick == false and why == "One moment", "cooldown: LeaveRace right after JoinRace answered %s", tostring(why))
	isIn(p, CAR, "cooldown")
	cooled()
	ok = T.joinRace(p, CAR2)
	check(ok == true, "switch car: refused")
	isIn(p, CAR2, "switch car")
	count(1, "switch car")
	cooled()
	local left, said = T.leaveRace(p)
	check(left == true and said == "You've withdrawn from the race", "withdraw: answered %s", tostring(said))
	isOut(p, "withdraw")
	count(0, "withdraw")
	cooled()
	local again, why2 = T.leaveRace(p)
	check(again == false and why2 == "You're not entered", "withdraw twice: answered %s", tostring(why2))
	count(0, "withdraw twice")
end

-- refused entries change nothing
do
	local p, s = newPlayer({ CAR, flyer.id, passCar.id })
	if flyer.pass then
		s.passes[flyer.pass] = true -- owned: refused for flying, not for ownership
	end
	local ok, why = T.joinRace(p, flyer.id)
	check(ok == false and string.find(tostring(why), "can't race", 1, true) ~= nil, "flying car: answered %s", tostring(why))
	cooled()
	ok = T.joinRace(p, CAR2) -- not owned
	check(ok == false, "car not owned: entered")
	cooled()
	ok = T.joinRace(p, passCar.id) -- bought pass cars go by the pass, not the item
	check(ok == false, "pass car without the pass: entered")
	cooled()
	ok = T.joinRace(p, "NoSuchCar")
	check(ok == false, "unknown car: entered")
	cooled()
	ok = T.joinRace(p, 5)
	check(ok == false, "not a car id: entered")
	isOut(p, "refused")
	count(0, "refused")
	-- the pass car with the pass is fine
	cooled()
	s.passes[passCar.pass] = true
	ok = T.joinRace(p, passCar.id)
	check(ok == true, "pass car with the pass: refused")
	cooled()
	T.leaveRace(p)
	count(0, "pass car withdrawn")
end

-- a full grid
do
	local grid = {}
	for i = 1, Races.MAX_GRID do
		local p = newPlayer()
		grid[i] = p
		check(T.joinRace(p, CAR) == true, "full grid: entrant %d refused", i)
	end
	count(Races.MAX_GRID, "full grid")
	local late = newPlayer()
	local ok, why = T.joinRace(late, CAR)
	check(ok == false and why == "The grid is full", "full grid: one more answered %s", tostring(why))
	isOut(late, "full grid, one more")
	count(Races.MAX_GRID, "full grid, one more")
	cooled()
	-- a driver already in can still switch car on a full grid
	check(T.joinRace(grid[1], CAR2) == true, "full grid: switching car refused")
	count(Races.MAX_GRID, "full grid, switch")
	-- one leaves the game: a place opens
	players.PlayerRemoving._fire(grid[2])
	grid[2].Parent = nil
	PD.sessions[grid[2]] = nil
	count(Races.MAX_GRID - 1, "left the game")
	check(T.entered[grid[2]] == nil, "left the game: still on the entry list (the grid would seat them)")
	check(T.lastCall[grid[2]] == nil, "left the game: cooldown kept")
	check(T.joinRace(late, CAR) == true, "a place opened: refused")
	count(Races.MAX_GRID, "a place opened")
	-- everyone withdraws: back to none, never below
	cooled()
	for i, p in grid do
		if i ~= 2 then
			T.leaveRace(p)
		end
	end
	T.leaveRace(late)
	count(0, "all withdrawn")
	players.PlayerRemoving._fire(grid[3]) -- not entered: the count stays
	count(0, "not entered left")
end

-- entries closed (the grid is out)
do
	local p = newPlayer()
	T.joinRace(p, CAR)
	count(1, "before the grid")
	workspace:SetAttribute("RaceState", Races.States.Grid)
	cooled()
	local ok, why = T.joinRace(newPlayer(), CAR)
	check(ok == false and why == "Entries are closed", "closed: JoinRace answered %s", tostring(why))
	local left, why2 = T.leaveRace(p)
	check(left == false and why2 == "The race has started", "closed: LeaveRace answered %s", tostring(why2))
	isIn(p, CAR, "closed")
	count(1, "closed")
end

-- the grid's teams: nobody shares a team, a colour, a crew and a box
do
	local red, blue = newPlayer(), newPlayer()
	plotOf[red], plotList[1].owner = plotList[1], red -- Red (Vesuvio)
	plotOf[blue], plotList[4].owner = plotList[4], blue -- Blue (Tempest)
	local fresh1, fresh2 = newPlayer(), newPlayer() -- no paddock yet
	local teams = T.entrantTeams({ fresh1, red, fresh2, blue })
	check(teams[red] == "Vesuvio" and teams[blue] == "Tempest", "paddock owners race for their own teams (%s, %s)", tostring(teams[red]), tostring(teams[blue]))
	check(teams[fresh1] ~= nil and teams[fresh2] ~= nil and teams[fresh1] ~= teams[fresh2], "two entrants with no paddock get different teams (%s, %s)", tostring(teams[fresh1]), tostring(teams[fresh2]))
	for _, p in { fresh1, fresh2 } do
		local t = teams[p]
		check(t ~= "Vesuvio" and t ~= "Tempest", "an entrant with no paddock never takes an owner's team (%s)", tostring(t))
	end
	-- a paddock owned by someone not in the race is not taken either
	local away = newPlayer()
	plotOf[away], plotList[2].owner = plotList[2], away -- Orange (Kestrel), not racing
	local t2 = T.entrantTeams({ fresh1, red })
	check(t2[fresh1] ~= "Vesuvio" and t2[fresh1] ~= "Kestrel", "no paddock: not the team of an owner sitting the race out (%s)", tostring(t2[fresh1]))
	-- alone, with no paddock, on a server where nobody holds one: a team all the same
	for _, plot in plotList do
		plot.owner = nil
	end
	table.clear(plotOf)
	local t3 = T.entrantTeams({ fresh1 })
	check(t3[fresh1] ~= nil, "no paddock, nobody holds one: still a team (%s)", tostring(t3[fresh1]))
end

-- the AI rivals' cars: drawn one rung either side of an entrant's car on the cash ladder, a Robux
-- car counting as the rung above its top (Races.aiVehicle)
do
	check(type(T.ladder) == "function", "RaceService test hook: ladder missing")
	check(type(Races.aiVehicle) == "function", "Races.aiVehicle missing")
	if type(T.ladder) == "function" and type(Races.aiVehicle) == "function" then
		local lad = T.ladder()
		for _, v in lad do
			check(not v.pass, "AI ladder holds the Robux pass car %s", v.id)
			check(not v.flying, "AI ladder holds the flyer %s", v.id)
		end
		local function rivals(base)
			local out = {}
			for d = -1, 1 do
				table.insert(out, Vehicles.ById[Races.aiVehicle(lad, base, d)])
			end
			return out
		end
		local feature = 0
		for _, e in Races.Events do
			feature = math.max(feature, e.laps)
		end
		-- a cash car's rivals are its ladder neighbours, never a Robux car
		for i, car in lad do
			for d, v in rivals(car.id) do
				local want = lad[math.clamp(i + d - 2, 1, #lad)]
				check(v == want, "%s entrant, step %d: AI rival %s, wanted %s", car.id, d - 2, v and v.id or "nil", want.id)
			end
		end
		-- a Heritage '76 entrant (cheap, from the Kart Circuit) is never lapped at equal skill: its
		-- rivals are the top cash car or the Heritage '76 itself, never an Apex Hypercar
		local mine = LapTimes.GP.Heritage76
		for _, v in rivals("Heritage76") do
			check(v.id ~= "Hypercar" and (not v.pass or v.id == "Heritage76"), "Heritage '76 entrant drew the AI rival %s", v.id)
			local t = LapTimes.GP[v.id]
			check(t and feature * (mine - t) < t, "Heritage '76 entrant lapped by an AI %s in a %d-lap race (%.2f vs %.2f s a lap)", v.id, feature, mine, t or -1)
		end
		-- a Hypercar entrant races the fastest cash car or Hypercars (Races.aiSkill: rivals that can
		-- reach its pace), not the bicycles
		local hyper = rivals("Hypercar")
		check(hyper[1] == lad[#lad], "Hypercar entrant, one rung down: AI rival %s, wanted the top cash car %s", hyper[1].id, lad[#lad].id)
		check(hyper[2].id == "Hypercar" and hyper[3].id == "Hypercar", "Hypercar entrant: AI rivals %s and %s, wanted the Hypercar", hyper[2].id, hyper[3].id)
	end
end

check(sched.now < 170, "the test ran into the race cycle's own registration (%.1f s)", sched.now)
check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
