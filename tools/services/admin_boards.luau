--!nocheck
-- Admin test progress and the global boards: the REAL Services/Leaderboards, AdminService and
-- DevHook, with the real Catalog, Progress, Shop, Format, Vehicles and Races, and stand-ins for
-- PlayerData (SvcLoad.fakePlayerData plus markAdminTested), Net, Plots, PlotBuild, Purchases,
-- VehicleService and the DataStores. From the repo root (tools/test_services.sh runs it):
--
--   luau tools/services/admin_boards.luau -a "$(cat src/server/Services/Leaderboards.luau)" "$(cat src/server/Services/AdminService.luau)" "$(cat src/server/Services/DevHook.luau)"
--
-- Checks: a player's seasons and lifetime cash are queued for MOST SEASONS and TOP EARNERS; the
-- admin cash, setcash, next, grant, pass on and passes on commands mark the save admin-tested,
-- while race, wear, time and pass off do not; an admin-tested player's values never reach the
-- stores or this server's live boards (also on leaving), while the GP lap board still takes
-- their laps; an admin reset clears the mark, turns admin-enabled passes back off (only owned passes
-- return) and the next real values are queued again; DevHook
-- grant, upto, cash, setcash and pass mark the save too, and grant and upto patch "owned" before
-- refreshing (the client's lists and the Owner Door follow "owned"). Errors (exit status 1) on
-- any failure.
local SvcLoad = require("../lib/svcload")
local Catalog = require("../../src/shared/Config/Catalog")
local Progress = require("../../src/shared/Config/Progress")
local Shop = require("../../src/shared/Config/Shop")
local Format = require("../../src/shared/Util/Format")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Races = require("../../src/shared/Config/Races")
local LapTimes = require("../../src/shared/Config/LapTimes")

local USAGE = 'luau tools/services/admin_boards.luau -a "$(cat src/server/Services/Leaderboards.luau)" "$(cat src/server/Services/AdminService.luau)" "$(cat src/server/Services/DevHook.luau)"'
local args = { ... }
local HOOK = "Leaderboards._test = { collect = collect, live = live, pending = pending, stores = stores, written = written }"
local lbSource = SvcLoad.source(args[1], "Leaderboards", USAGE, HOOK)
local adminSource = SvcLoad.source(args[2], "AdminService", USAGE)
local devSource = SvcLoad.source(args[3], "DevHook", USAGE)
local C = SvcLoad.checker("admin_boards")
local check = C.check

local OWNER = 11997307865
local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()

local function makePlayer(userId, name)
	local p = { UserId = userId, Name = name, attrs = {}, Parent = {} }
	function p.GetAttribute(_, k)
		return p.attrs[k]
	end
	function p.SetAttribute(_, k, v)
		p.attrs[k] = v
	end
	function p.IsA(_, cls)
		return cls == "Player"
	end
	p.Chatted = SvcLoad.signal(sched)
	return p
end
local playerList = {}
local players = {
	GetPlayers = function()
		return playerList
	end,
	GetPlayerByUserId = function(_, id)
		for _, p in playerList do
			if p.UserId == id then
				return p
			end
		end
		return nil
	end,
	PlayerAdded = SvcLoad.signal(sched),
	PlayerRemoving = SvcLoad.signal(sched),
}

-- PlayerData: the shared fake, with the save mark and DEFAULT the admin reset copies
local DEFAULT = { cash = 0, lifetimeCash = 0, owned = {}, rebirths = 0, adminTested = false, settings = {}, receipts = {}, lastOnline = 0 }
local PD = SvcLoad.fakePlayerData(sched, DEFAULT)
PD.DEFAULT = DEFAULT
PD.order = {} -- "patch:<key>" / "refresh" in call order
local basePatch = PD.patch
function PD.patch(player, key)
	table.insert(PD.order, "patch:" .. key)
	basePatch(player, key)
end
function PD.refresh(_player)
	table.insert(PD.order, "refresh")
end
function PD.sync(_player) end
function PD.markAdminTested(player)
	local s = PD.sessions[player]
	if s then
		s.data.adminTested = true
	end
	player:SetAttribute("AdminTested", true)
end

local stubs = {
	["Shared.Config.Catalog"] = Catalog,
	["Shared.Config.Progress"] = Progress,
	["Shared.Config.Shop"] = Shop,
	["Shared.Config.Vehicles"] = Vehicles,
	["Shared.Config.Races"] = Races,
	["Shared.Config.Admins"] = {
		is = function(p)
			return p.UserId == OWNER
		end,
	},
	["Shared.Track.CircuitPath"] = {
		get = function()
			return { length = 4915 }
		end,
	},
	["Shared.Util.Format"] = Format,
	["Shared.Net.Net"] = net,
	["Services.PlayerData"] = PD,
	["Services.Plots"] = {
		of = function()
			return nil
		end,
	},
	["Services.PlotBuild"] = { rebuild = function() end },
	["Services.Purchases"] = {
		buy = function(p, id)
			local s = PD.sessions[p]
			local it = Catalog.ById[id]
			if not s or not it or s.data.cash < it.price then
				return false, "no"
			end
			s.data.cash -= it.price
			s.data.owned[id] = true
			return true
		end,
	},
	["Services.VehicleService"] = { despawn = function() end },
	["Services.RaceService"] = {
		devRace = function()
			return true, "ok"
		end,
		devWear = function()
			return true, "ok"
		end,
	},
	["Services.DayNight"] = { setClock = function() end },
	-- Monetization's join check, asked again by reset: the player really owns only the first pass
	["Services.Monetization"] = {
		refreshPasses = function(p)
			local s = PD.sessions[p]
			if s then
				for i, pass in Shop.Passes do
					s.passes[pass.key] = i == 1
				end
			end
		end,
	},
}
local collection = {
	GetInstanceAddedSignal = function()
		return SvcLoad.signal(sched)
	end,
	GetInstanceRemovedSignal = function()
		return SvcLoad.signal(sched)
	end,
	GetTagged = function()
		return {}
	end,
}
local devHookFn = nil
local services = {
	Players = players,
	CollectionService = collection,
	DataStoreService = {},
	ServerStorage = {
		FindFirstChild = function()
			return nil
		end,
	},
	RunService = {
		IsStudio = function()
			return true
		end,
		IsServer = function()
			return true
		end,
		Heartbeat = SvcLoad.signal(sched),
	},
}
local instanceGlobal = {
	new = function(cls)
		if cls == "BindableFunction" then
			devHookFn = { ClassName = cls }
			return devHookFn
		end
		return { ClassName = cls }
	end,
}

local function typeOf(v)
	return if type(v) == "table" and v.IsA then "Instance" else type(v)
end
local Leaderboards = SvcLoad.load(lbSource, "Leaderboards", { sched = sched, stubs = stubs, services = services, globals = { typeof = typeOf } })
local AdminService = SvcLoad.load(adminSource, "AdminService", {
	sched = sched,
	stubs = stubs,
	services = services,
	globals = { print = function() end }, -- its "[Admin] ..." log lines
})
local DevHook = SvcLoad.load(devSource, "DevHook", { sched = sched, stubs = stubs, services = services, globals = { Instance = instanceGlobal } })
local T = Leaderboards._test
-- stand-in stores: want() only checks a store exists for the stat
T.stores.Seasons, T.stores.Money, T.stores.GPLap = {}, {}, {}

AdminService.init()
local adminCall = net.funcs.Admin.OnServerInvoke
assert(type(adminCall) == "function", "AdminService did not set the Admin OnServerInvoke")

local function join(userId, name, data)
	local p = makePlayer(userId, name)
	table.insert(playerList, p)
	local s = PD.join(p, data)
	s.derived = { bestVehicle = "Foot", trackTier = 0, aiDrivers = 0, facilityStage = 0, vehicles = {} }
	p:SetAttribute("AdminTested", s.data.adminTested == true)
	return p, s
end
local function admin(p, cmd, a, b)
	sched.advance(1) -- past the 0.2 s gap between admin calls
	return adminCall(p, cmd, a, b)
end

-- 1. a normal player's seasons and lifetime cash are queued for the stores
local fan, fanS = join(501, "Fan", { rebirths = 2, lifetimeCash = 123456 })
T.collect(fan, fanS.data.rebirths, fanS.data.lifetimeCash)
check(T.pending.Seasons[501] == 2 and T.pending.Money[501] == 123456, "a normal player's seasons or cash were not queued")

-- 2. admin commands mark the save; marked progress never reaches the stores or the live boards
local owner, ownerS = join(OWNER, "Owner", { rebirths = 0, lifetimeCash = 500 })
for _, cmd in { { "race", "GrandPrix", 0 }, { "wear", 40 }, { "time", "night" }, { "pass", Shop.Passes[1].key, "off" }, { "passes", "off" } } do
	admin(owner, cmd[1], cmd[2], cmd[3])
	check(owner.attrs.AdminTested == false, "admin %s marked the save admin-tested", cmd[1])
end
local ok, msg = admin(owner, "cash", 1e10)
check(ok == true, "admin cash failed: %s", tostring(msg))
check(owner.attrs.AdminTested == true and ownerS.data.adminTested == true, "admin cash did not mark the save")
T.collect(owner, ownerS.data.rebirths, ownerS.data.lifetimeCash)
check(T.pending.Money[OWNER] == nil and T.live.Money[OWNER] == nil, "admin test cash reached TOP EARNERS (%s)", tostring(T.pending.Money[OWNER]))
ownerS.data.rebirths = 5 -- grant and New Season a few times
T.collect(owner, ownerS.data.rebirths, ownerS.data.lifetimeCash)
check(T.pending.Seasons[OWNER] == nil and T.live.Seasons[OWNER] == nil, "admin test seasons reached MOST SEASONS")
-- the leave path collects from the player's attributes: still kept off
owner:SetAttribute("Rebirths", 5)
owner:SetAttribute("LifetimeCash", ownerS.data.lifetimeCash)
players.PlayerRemoving._fire(owner)
sched.advance(0.1)
check(T.pending.Money[OWNER] == nil and T.pending.Seasons[OWNER] == nil, "leaving queued the admin-tested values")
-- laps are skill, not admin cash: the lap board still takes them
local lap = LapTimes.GP.F1 * 1.05
Leaderboards.submitLap(owner, lap, "F1")
check(T.pending.GPLap[OWNER] ~= nil, "an admin-tested player's real GP lap was kept off FASTEST LAP")

-- 3. each money/unlock command marks a fresh save
for _, cmd in { { "setcash", 1000 }, { "next" }, { "grant" }, { "pass", Shop.Passes[1].key, "on" }, { "passes", "on" } } do
	local p, s = join(600 + #playerList, "Tester", { cash = 0 })
	p.UserId = OWNER -- Admins.is reads the UserId
	if cmd[1] == "next" then
		s.data.cash = 0
	end
	admin(p, cmd[1], cmd[2], cmd[3])
	check(p.attrs.AdminTested == true and s.data.adminTested == true, "admin %s did not mark the save", cmd[1])
end

-- 4. an admin reset starts a clean save: real progress is queued again, and passes turned on for
-- testing go off (only the passes Roblox says the player owns come back)
do
	ok, msg = admin(owner, "passes", "on")
	check(ok == true, "admin passes on failed: %s", tostring(msg))
	ok, msg = admin(owner, "reset")
	check(ok == true, "admin reset failed: %s", tostring(msg))
	check(owner.attrs.AdminTested == false and ownerS.data.adminTested == false, "reset kept the admin-tested mark")
	sched.advance(0.1)
	for i, pass in Shop.Passes do
		local want = i == 1
		check(ownerS.passes[pass.key] == want, "after passes on and reset, pass %s is %s (owned: %s)", pass.key, tostring(ownerS.passes[pass.key]), tostring(want))
	end
	PD.addCash(owner, 2500)
	T.collect(owner, ownerS.data.rebirths, ownerS.data.lifetimeCash)
	check(T.pending.Money[OWNER] == 2500, "after a reset, real cash was not queued (%s)", tostring(T.pending.Money[OWNER]))
end

-- 5. DevHook (Studio): every progress command marks the save; grant and upto patch "owned"
DevHook.init()
assert(devHookFn and type(devHookFn.OnInvoke) == "function", "DevHook did not create its BindableFunction")
local function dev(cmd, ...)
	return devHookFn.OnInvoke(cmd, ...)
end
local function freshFirst()
	table.clear(playerList)
	PD.sessions = {}
	local p, s = join(700, "Dev", { cash = 0 })
	table.clear(PD.order)
	return p, s
end
for _, cmd in { { "grant" }, { "upto", 5e6 }, { "cash", 1000 }, { "setcash", 1000 }, { "pass", Shop.Passes[1].key, true } } do
	local p, s = freshFirst()
	dev(cmd[1], cmd[2], cmd[3])
	check(p.attrs.AdminTested == true and s.data.adminTested == true, "DevHook %s did not mark the save", cmd[1])
	if cmd[1] == "grant" or cmd[1] == "upto" then
		local owned = table.find(PD.order, "patch:owned")
		local refresh = table.find(PD.order, "refresh")
		check(owned ~= nil, "DevHook %s never patched owned (the client and the Owner Door go stale)", cmd[1])
		check(owned ~= nil and refresh ~= nil and owned < refresh, "DevHook %s patched owned after the refresh", cmd[1])
		check(next(s.data.owned) ~= nil, "DevHook %s owned nothing", cmd[1])
	end
end
do
	local p = freshFirst()
	dev("pass", Shop.Passes[1].key, false)
	check(p.attrs.AdminTested == false, "DevHook pass off marked the save")
end

check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
