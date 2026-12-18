--!nocheck
-- Save migration in Services/PlayerData (the migrator it hands SaveStore.configure): the REAL
-- source with the real Catalog, Economy, Progress, Races, Vehicles and Util/SaveMigrate, and
-- stand-ins for SaveStore, Net and CircuitPath (only its length is read, for vehicles with no
-- Grand Prix row). From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/migrate.luau -a "$(cat src/server/Services/PlayerData.luau)"
--
-- Checks that damaged saves load cleanly without losing progress: a wrong type or NaN in every
-- repaired field (top level and the nested stats, race, settings and daily) takes the default
-- while good values are kept; the settings enums; raceBoosts floored at 0; a v1 or v2 save with
-- items gets the Owner Door (f_door), one with nothing owned does not, a v3 save does not; a GP
-- best under the lap floor (faked) is dropped and a real one kept; a v5 GP best (the layout before the
-- corners were eased) is cleared and its pace kept as gpPriorSkill; receipts older than 90 days
-- (or not a time) are pruned; owned ids missing from the Catalog are dropped; a save from a
-- newer build is left alone (version, unknown items and settings kept); a v4 plot complete before the
-- Third, Fourth and Fifth Drivers is given them, a v5 one is not. The how-to-play flag
-- (tutorialSeen): a bad value and an old save without it read false (seen once), a good true is
-- kept, the join Sync carries it, and TutorialDone sets it once with one Patch. Errors (exit
-- status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Catalog = require("../../src/shared/Config/Catalog")
local Economy = require("../../src/shared/Config/Economy")
local Progress = require("../../src/shared/Config/Progress")
local Races = require("../../src/shared/Config/Races")
local Vehicles = require("../../src/shared/Config/Vehicles")
local LapTimes = require("../../src/shared/Config/LapTimes")
local SaveMigrate = require("../../src/shared/Util/SaveMigrate")
local Social = require("../../src/shared/Config/Social")

local USAGE = 'luau tools/services/migrate.luau -a "$(cat src/server/Services/PlayerData.luau)"'
local source = SvcLoad.source((...), "PlayerData", USAGE)
local C = SvcLoad.checker("migrate")
local check = C.check

local sched = SvcLoad.sched()
local migrate, template = nil, nil
local nextProfile, released = nil, {}
local net = SvcLoad.fakeNet()
net.event("Ready").OnServerEvent = SvcLoad.signal(sched)
net.event("TutorialDone").OnServerEvent = SvcLoad.signal(sched)
local players = {
	GetPlayers = function()
		return {}
	end,
	PlayerAdded = SvcLoad.signal(sched),
	PlayerRemoving = SvcLoad.signal(sched),
}
local PlayerData = SvcLoad.load(source, "PlayerData", {
	sched = sched,
	stubs = {
		["Shared.Config.Catalog"] = Catalog,
		["Shared.Config.Economy"] = Economy,
		["Shared.Config.Progress"] = Progress,
		["Shared.Config.Races"] = Races,
		["Shared.Config.Rewards"] = require("../../src/shared/Config/Rewards"),
		["Shared.Config.Vehicles"] = Vehicles,
		["Shared.Track.CircuitPath"] = {
			get = function()
				return { length = 4915 }
			end,
		},
		["Shared.Net.Net"] = net,
		["Shared.Util.SaveMigrate"] = SaveMigrate,
		["Shared.Config.Social"] = Social,
		["Services.SaveStore"] = {
			configure = function(default, fn)
				template, migrate = default, fn
			end,
			load = function()
				return nextProfile
			end,
			release = function(userId)
				released[userId] = true
			end,
		},
	},
	services = { Players = players },
	game = { CreatorType = "User", CreatorId = 0 },
})
assert(type(migrate) == "function" and template == PlayerData.DEFAULT, "PlayerData did not configure SaveStore with its migrator")
local DEFAULT = PlayerData.DEFAULT
local DAY = 86400

local function deepCopy(t)
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t do
		out[k] = deepCopy(v)
	end
	return out
end
-- a save as SaveStore hands it over: the template's missing keys filled in first (reconcile)
local function reconcile(data, tmpl)
	for k, v in tmpl do
		if data[k] == nil then
			data[k] = deepCopy(v)
		elseif type(v) == "table" and type(data[k]) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(data[k], v)
		end
	end
end
local function load(data)
	reconcile(data, DEFAULT)
	migrate(data)
	return data
end
local defaultsBefore = deepCopy(DEFAULT)

local someItem = Catalog.Items[1].id
assert(someItem ~= "f_door", "pick another item")

-- 1. wrong types and NaN take the default; good values stay
do
	local nan = 0 / 0
	local d = load({
		version = 4,
		cash = "abc",
		lifetimeCash = nan,
		rebirths = 2,
		boostSeconds = nan,
		lastOnline = "yesterday",
		owned = 7,
		trophies = "none",
		bestLaps = { [someItem] = nil },
		bestLapCars = 3,
		receipts = false,
		stats = "broken",
		race = { started = 4, finishes = "x", wins = nan, podiums = 1, gpBest = "fast", gpBestVehicle = 12 },
		settings = 5,
		daily = { streak = "seven", lastDay = 20000, saved = "yes" },
		raceBoosts = "two",
		seasonCredit = nan,
		adminTested = "yes",
		tutorialSeen = "yes",
	})
	check(d.cash == 0 and d.lifetimeCash == 0 and d.boostSeconds == 0 and d.lastOnline == 0, "types: a bad top-level number was kept")
	check(d.rebirths == 2, "types: a good rebirths value was lost")
	check(type(d.owned) == "table" and type(d.trophies) == "table" and type(d.bestLapCars) == "table" and type(d.receipts) == "table", "types: a bad dictionary was kept")
	check(type(d.stats) == "table" and d.stats.laps == 0 and d.stats.cleanLaps == 0, "types: stats not repaired")
	check(d.race.started == 4 and d.race.podiums == 1, "types: good race stats lost")
	check(d.race.finishes == 0 and d.race.wins == 0 and d.race.gpBest == 0 and d.race.gpBestVehicle == "", "types: bad race fields kept")
	check(type(d.settings) == "table" and d.settings.assists == "Standard" and d.settings.music == 0.5, "types: settings not repaired")
	check(d.daily.streak == 0 and d.daily.lastDay == 20000 and d.daily.saved == false, "types: daily not repaired field by field")
	check(d.raceBoosts == 0 and d.seasonCredit == 0, "types: raceBoosts or seasonCredit kept bad")
	check(d.adminTested == false, "types: a bad adminTested was kept")
	check(load({}).adminTested == false, "types: an old save without adminTested did not get false")
	check(d.tutorialSeen == false, "types: a bad tutorialSeen was kept")
	check(load({}).tutorialSeen == false, "types: an old save without tutorialSeen did not get false (it would never see the how-to-play cards)")
	check(d.version == PlayerData.VERSION, "types: version not brought up to date")
	-- the repairs copied the defaults: changing the save leaves PlayerData.DEFAULT alone
	d.settings.music = 0.1
	d.stats.laps = 50
	d.daily.streak = 9
	check(DEFAULT.settings.music == defaultsBefore.settings.music and DEFAULT.stats.laps == 0 and DEFAULT.daily.streak == 0, "types: a repaired field shares its table with DEFAULT")
end

-- 2. the settings enums
do
	local d = load({ settings = { door = "Open", music = 0.2, sfx = 0.7, assists = "Cheat", gearbox = "Paddles", camera = "Drone" } })
	check(d.settings.door == "Open" and d.settings.music == 0.2 and d.settings.sfx == 0.7, "settings: good values lost")
	check(d.settings.assists == "Standard" and d.settings.gearbox == "Auto" and d.settings.camera == "Chase", "settings: unknown enum values kept")
	local e = load({ settings = { door = "Wide", assists = "Pro", gearbox = "Manual", camera = "Cockpit" } })
	check(e.settings.door == "Locked" and e.settings.assists == "Pro" and e.settings.gearbox == "Manual" and e.settings.camera == "Cockpit", "settings: enums wrongly reset")
end

-- 3. raceBoosts: whole and never negative
do
	check(load({ raceBoosts = -3 }).raceBoosts == 0, "raceBoosts: negative kept")
	check(load({ raceBoosts = 2.7 }).raceBoosts == 2, "raceBoosts: not floored")
	check(load({ raceBoosts = 4 }).raceBoosts == 4, "raceBoosts: a good count changed")
end

-- 4. the Owner Door: granted to a v1 or v2 team that had started, not to an empty save or a v3 one
do
	local v1 = load({ version = 1, owned = { [someItem] = true }, stats = { laps = 3, playSeconds = 0, cleanLaps = 0, drops = 5 } })
	check(v1.owned.f_door == true and v1.owned[someItem] == true, "door: a v1 save with items did not get the Owner Door")
	check(v1.stats.drops == nil and v1.stats.laps == 3, "v1: random drops not removed (or laps lost)")
	check(load({ version = 2, owned = { [someItem] = true } }).owned.f_door == true, "door: a v2 save with items did not get the Owner Door")
	check(load({ version = 1, owned = {} }).owned.f_door == nil, "door: an empty v1 save got the Owner Door")
	check(load({ version = 3, owned = { [someItem] = true } }).owned.f_door == nil, "door: a v3 save got the Owner Door again")
	check(load({ version = "old", owned = { [someItem] = true } }).owned.f_door == true, "door: a save with a broken version is not treated as v1")
end

-- 5. a GP best under the lap floor (faked before the floor existed) is dropped; a real one kept
-- (current saves: an older one's best is from the layout before the corners were eased, 5b)
do
	local V = PlayerData.VERSION
	local floor = Races.minLap("F1", Vehicles.ById.F1.vmax, 4869)
	local faked = load({ version = V, race = { started = 1, finishes = 1, wins = 0, podiums = 0, gpBest = floor * 0.5, gpBestVehicle = "F1" } })
	check(faked.race.gpBest == 0 and faked.race.gpBestVehicle == "", "gpBest: a faked best was kept")
	check(faked.race.started == 1 and faked.race.finishes == 1, "gpBest: dropping it lost the race stats")
	local real = LapTimes.GP.F1 * 1.04
	local kept = load({ version = V, race = { started = 1, finishes = 1, wins = 1, podiums = 1, gpBest = real, gpBestVehicle = "F1" } })
	check(kept.race.gpBest == real and kept.race.gpBestVehicle == "F1", "gpBest: a real best was dropped")
	local edge = load({ version = V, race = { started = 1, finishes = 1, wins = 0, podiums = 0, gpBest = floor, gpBestVehicle = "F1" } })
	check(edge.race.gpBest == floor, "gpBest: a best exactly on the floor was dropped")
end

-- 5b. v6: a best from before the corners were eased (2026-12-03) is cleared, and the pace it showed
-- there (old ideal over best) kept as gpPriorSkill for the AI; a faked old best, or one in a car
-- with no old ideal, keeps no pace; a current save's best and prior pace are left alone
do
	local OLD = SaveMigrate.GP_IDEAL_4915
	check(OLD.F1 > LapTimes.GP.F1, "v6: the old F1 ideal (%.2f) is not slower than the eased one (%.2f)", OLD.F1, LapTimes.GP.F1)
	for id in LapTimes.GP do
		check(OLD[id] ~= nil, "v6: no old-layout ideal for %s", id)
	end
	local d = load({ version = 5, race = { started = 3, finishes = 3, wins = 1, podiums = 2, gpBest = 62.0, gpBestVehicle = "F1" } })
	check(d.version == PlayerData.VERSION, "v6: version not raised")
	check(d.race.gpBest == 0 and d.race.gpBestVehicle == "", "v6: an old-layout best was kept (%s)", tostring(d.race.gpBest))
	check(math.abs(d.race.gpPriorSkill - OLD.F1 / 62.0) < 1e-9, "v6: prior pace %.4f, want %.4f", d.race.gpPriorSkill, OLD.F1 / 62.0)
	check(d.race.started == 3 and d.race.wins == 1 and d.race.podiums == 2, "v6: the race stats were lost")
	local faked = load({ version = 5, race = { started = 1, finishes = 1, wins = 0, podiums = 0, gpBest = OLD.F1 * (Races.LAP_FLOOR - 0.02), gpBestVehicle = "F1" } })
	check(faked.race.gpBest == 0 and faked.race.gpPriorSkill == 0, "v6: a best under the old floor kept a pace (%.3f)", faked.race.gpPriorSkill)
	local unknown = load({ version = 5, race = { started = 1, finishes = 1, wins = 0, podiums = 0, gpBest = 60, gpBestVehicle = "NoSuchCar" } })
	check(unknown.race.gpBest == 0 and unknown.race.gpPriorSkill == 0, "v6: a best in an unknown car kept a pace")
	check(load({ version = 5 }).race.gpPriorSkill == 0, "v6: a save with no best got a pace")
	local cur = load({ version = PlayerData.VERSION, race = { started = 1, finishes = 1, wins = 0, podiums = 0, gpBest = 60, gpBestVehicle = "F1", gpPriorSkill = 0.9 } })
	check(cur.race.gpBest == 60 and cur.race.gpPriorSkill == 0.9, "v6: a current save's best or prior pace changed")
	check(load({ version = PlayerData.VERSION, race = { gpPriorSkill = "x" } }).race.gpPriorSkill == 0, "types: a bad gpPriorSkill was kept")
end

-- 6. receipts older than 90 days (or not a time) are pruned
do
	local now = sched.os.time()
	local d = load({ receipts = { fresh = now - 89 * DAY, old = now - 91 * DAY, bad = "x" } })
	check(d.receipts.fresh ~= nil, "receipts: an 89-day receipt was pruned")
	check(d.receipts.old == nil, "receipts: a 91-day receipt was kept")
	check(d.receipts.bad == nil, "receipts: a receipt without a time was kept")
end

-- 7. owned ids missing from the Catalog are dropped; the rest kept
do
	local d = load({ version = 4, owned = { [someItem] = true, renamed_item = true } })
	check(d.owned[someItem] == true, "owned: a catalog item was dropped")
	check(d.owned.renamed_item == nil, "owned: an unknown id was kept")
end

-- 8. a good current save comes through unchanged
do
	local good = deepCopy(DEFAULT)
	good.cash, good.rebirths, good.raceBoosts, good.seasonCredit = 12345, 1, 2, 1
	good.owned = { [someItem] = true, f_door = true }
	good.daily = { streak = 4, lastDay = 20500, saved = true }
	good.adminTested = true
	good.tutorialSeen = true
	local d = load(deepCopy(good))
	check(d.tutorialSeen == true, "good save: tutorialSeen was lost (the how-to-play cards would show again)")
	check(d.adminTested == true, "good save: the admin-tested mark was lost (it would reach the global boards)")
	check(d.cash == 12345 and d.rebirths == 1 and d.raceBoosts == 2 and d.seasonCredit == 1, "good save: numbers changed")
	check(d.owned[someItem] and d.owned.f_door and d.daily.streak == 4 and d.daily.saved == true, "good save: owned or daily changed")
end

-- 8b. v5: a v4 save whose plot was complete before the Third, Fourth and Fifth Drivers is given
-- them (and the motorbike) so it stays complete; a v5 save missing only them buys them as normal
do
	local NEW = { v_Moto = true, a_driver3 = true, a_driver4 = true, a_driver5 = true }
	local function oldComplete()
		local set = { f_door = true }
		for _, it in Catalog.Items do
			if it.rebirth == 0 and not it.luxury and not NEW[it.id] then
				set[it.id] = true
			end
		end
		return set
	end
	local d = load({ version = 4, rebirths = 0, owned = oldComplete() })
	check(d.owned.a_driver3 and d.owned.a_driver4 and d.owned.a_driver5 and d.owned.v_Moto, "v5: a complete v4 plot was not given the new drivers and the motorbike")
	check(Progress.isComplete(d.owned, 0), "v5: a complete v4 plot is not complete after the migration")
	local fresh = oldComplete()
	fresh.v_Moto = true
	local e = load({ version = PlayerData.VERSION, rebirths = 0, owned = fresh })
	check(e.owned.a_driver3 == nil and not Progress.isComplete(e.owned, 0), "v5: a current save was given drivers it never hired")
end

-- 9. a save from a newer build (an older server loaded it) is left exactly as it was
do
	local newer = PlayerData.VERSION + 1
	local d = load({
		version = newer,
		owned = { [someItem] = true, x_newitem = true },
		settings = { door = "Open", music = 0.5, sfx = 1, assists = "Standard", gearbox = "Auto", camera = "Drone" },
		race = { started = 1, finishes = 1, wins = 0, podiums = 0, gpBest = 1, gpBestVehicle = "F1" },
		receipts = { old = sched.os.time() - 400 * DAY },
	})
	check(d.version == newer, "newer save: version turned back to %s", tostring(d.version))
	check(d.owned.x_newitem == true and d.owned[someItem] == true, "newer save: an item this build does not know was dropped")
	check(d.settings.camera == "Drone", "newer save: an unknown setting was reset")
	check(d.race.gpBest == 1, "newer save: the GP best was dropped")
end

-- 10. joining: a newer build's save is not played here; saves keep the loaded lastOnline until
-- the offline driver pay has run (a quick leave or a shutdown still pays the time away next join)
do
	PlayerData.init()
	local function join(userId, data)
		local p = { UserId = userId, Name = "P" .. userId, Parent = {}, attrs = {} }
		function p:Kick(msg)
			self.kicked = msg
			self.Parent = nil
		end
		function p:SetAttribute(k, v)
			self.attrs[k] = v
		end
		nextProfile = { userId = userId, player = p, data = load(data), released = false }
		players.PlayerAdded._fire(p)
		sched.advance(1)
		return p, nextProfile
	end
	local p, profile = join(21, { version = PlayerData.VERSION + 1, owned = { x_newitem = true } })
	check(p.kicked ~= nil and released[21] and PlayerData.get(p) == nil, "newer save: the player was not sent to rejoin (or a session started)")
	check(profile.stamp == nil, "newer save: a stamp was set")
	local away = sched.os.time() - 12 * 3600
	local q, prof = join(22, { lastOnline = away })
	local s = PlayerData.get(q)
	check(s ~= nil and s.offlinePaid == false, "join: no session, or offline pay marked done before it ran")
	local snap = deepCopy(prof.data)
	prof.stamp(snap)
	check(snap.lastOnline == away, "join: a save before the offline pay ran reset lastOnline")
	s.offlinePaid = true
	sched.advance(5)
	snap = deepCopy(prof.data)
	prof.stamp(snap)
	check(snap.lastOnline == sched.os.time(), "join: a save after the offline pay did not stamp lastOnline")
	check(prof.data.lastOnline == away, "join: the stamp changed the live lastOnline")
	-- the admin-tested mark: mirrored on join, set (saved) by markAdminTested
	check(q.attrs.AdminTested == false, "join: AdminTested attribute not mirrored from the save")
	local t = join(23, { adminTested = true })
	check(t.attrs.AdminTested == true, "join: an admin-tested save joined without its AdminTested attribute")
	PlayerData.markAdminTested(q)
	check(s.data.adminTested == true and q.attrs.AdminTested == true, "markAdminTested: the save or the attribute was not marked")
	-- the how-to-play cards: the join Sync says they are unseen; TutorialDone saves them as seen,
	-- once, with one Patch
	local syncs = net.of("Sync", q)
	local last = syncs[#syncs]
	check(last ~= nil and last.args[1].tutorialSeen == false, "tutorial: the join Sync did not carry tutorialSeen = false")
	local function tutorialPatches()
		local n = 0
		for _, e in net.of("Patch", q) do
			if e.args[1] == "tutorialSeen" then
				check(e.args[2] == true, "tutorial: patched tutorialSeen to %s", tostring(e.args[2]))
				n += 1
			end
		end
		return n
	end
	check(tutorialPatches() == 0, "tutorial: patched before TutorialDone")
	net.events.TutorialDone.OnServerEvent._fire(q)
	sched.advance(0.1)
	check(s.data.tutorialSeen == true, "tutorial: TutorialDone did not save tutorialSeen")
	check(tutorialPatches() == 1, "tutorial: %d tutorialSeen patches after TutorialDone, want 1", tutorialPatches())
	net.events.TutorialDone.OnServerEvent._fire(q)
	sched.advance(0.1)
	check(tutorialPatches() == 1, "tutorial: a second TutorialDone patched again")
	net.events.TutorialDone.OnServerEvent._fire({ UserId = 99, Name = "Stranger" })
	sched.advance(0.1)
	check(#sched.errors == 0, "tutorial: TutorialDone from a player with no session errored")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
