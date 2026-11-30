--!nocheck
-- Session locking in Services/SaveStore, where lost progress would come from. Runs the REAL
-- source on an in-memory DataStore (UpdateAsync with a transform; it can fail or take time) and a
-- fake clock. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/savestore.luau -a "$(cat src/server/Services/SaveStore.luau)"
--
-- Checks: a first join locks a fresh save; another server's fresh lock blocks the load (nothing
-- written) until LOCK_WAIT_SECONDS, then is taken with its data; a stale lock is taken at once; a
-- stolen lock makes save() return false and leaves the other server's data alone; release writes
-- and clears the lock; a quick rejoin during the final write reads what it wrote (a new profile,
-- not the released one); leaving mid-load frees the lock; failing requests are retried, and a load
-- that keeps failing kicks; a slow save still retrying never lands over the final write (or a
-- rejoin's session); a load still retrying or waiting when its player leaves never takes the lock
-- from a rejoin on this server; a final write landing after another server took, saved and released
-- the save never overwrites it; BindToClose releases everyone at once, inside 30 s, even behind a slow save. Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")

local USAGE = 'luau tools/services/savestore.luau -a "$(cat src/server/Services/SaveStore.luau)"'
local source = SvcLoad.source((...), "SaveStore", USAGE)
local C = SvcLoad.checker("savestore")
local check = C.check

local LOCK_WAIT_SECONDS = 30
local LOCK_EXPIRE_SECONDS = 60 * 30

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

local sched = SvcLoad.sched()

-- In-memory DataStore: values are copied in and out as if serialised.
local store = { entries = {}, writes = {}, fail = {}, latency = 0 } -- fail[key]: requests left to fail
function store:UpdateAsync(key, transform)
	if self.latency > 0 then
		sched.task.wait(self.latency)
	end
	if (self.fail[key] or 0) > 0 then
		self.fail[key] -= 1
		error("mock DataStore: request failed")
	end
	local new = transform(deepCopy(self.entries[key]))
	if new ~= nil then
		self.entries[key] = deepCopy(new)
		self.writes[key] = (self.writes[key] or 0) + 1
	end
	return new
end

local closeFn = nil
local warnings = {}
local SaveStore = SvcLoad.load(source, "SaveStore", {
	sched = sched,
	quiet = true,
	warnings = warnings,
	game = {
		JobId = "jobA",
		GameId = 1,
		BindToClose = function(_, fn)
			closeFn = fn
		end,
	},
	services = {
		DataStoreService = {
			GetDataStore = function()
				return store
			end,
		},
		HttpService = {
			GenerateGUID = function()
				return "guid"
			end,
		},
	},
})

local migrated = 0
local leaveDuringMigrate = nil -- a player who leaves after the lock is taken, before load returns
SaveStore.configure({ cash = 0, owned = {}, stats = { laps = 0, cleanLaps = 0 } }, function(data)
	migrated += 1
	data.migratedOnce = true
	if leaveDuringMigrate then
		leaveDuringMigrate.Parent = nil
		leaveDuringMigrate = nil
	end
end)

local playersIn = {}
local function newPlayer(userId)
	local p = { UserId = userId, Name = "P" .. userId, Parent = playersIn, kicked = nil }
	function p:Kick(msg)
		self.kicked = msg
		self.Parent = nil
	end
	return p
end
local function entry(userId)
	return store.entries["player_" .. userId]
end

-- 1. first join: a fresh save, filled from the template, migrated, locked by this server
do
	local p = newPlayer(1)
	local profile = sched.run(SaveStore.load, p)
	check(profile ~= nil, "first join: no profile")
	check(profile and profile.data.cash == 0 and profile.data.stats.cleanLaps == 0, "first join: template not filled")
	check(profile and profile.data.migratedOnce == true and migrated == 1, "first join: migrator not run once")
	check(entry(1) and entry(1).lock and entry(1).lock.job == "jobA", "first join: entry not locked by this server")
	check(SaveStore.get(p) == profile and SaveStore.getById(1) == profile, "first join: profile not registered")
	check(sched.run(SaveStore.load, p) == profile, "same session loading again does not hand back its profile")
end

-- 2. a save missing a nested key is reconciled; unknown keys are kept
do
	store.entries.player_2 = { data = { cash = 77, stats = { laps = 3 }, extra = "kept" } }
	local profile = sched.run(SaveStore.load, newPlayer(2))
	check(profile and profile.data.cash == 77 and profile.data.stats.laps == 3, "reconcile: saved values lost")
	check(profile and profile.data.stats.cleanLaps == 0 and type(profile.data.owned) == "table", "reconcile: missing keys not filled")
	check(profile and profile.data.extra == "kept", "reconcile: an unknown key was dropped")
end

-- 3. another server's fresh lock blocks the load, then is taken after LOCK_WAIT_SECONDS
do
	store.entries.player_3 = { data = { cash = 500 }, lock = { job = "jobB", time = sched.os.time() } }
	local t0 = sched.now
	local h = sched.start(SaveStore.load, newPlayer(3))
	sched.advance(LOCK_WAIT_SECONDS - 5)
	check(not h.done, "fresh foreign lock: load finished before the wait was over")
	check(entry(3).lock.job == "jobB" and (store.writes.player_3 or 0) == 0, "fresh foreign lock: written while blocked")
	sched.advance(15)
	local profile = h.done and h.result[1]
	check(profile ~= nil, "fresh foreign lock: never taken")
	check(profile and profile.data.cash == 500, "fresh foreign lock: the other server's data was not read")
	check(entry(3).lock.job == "jobA", "fresh foreign lock: not taken over")
	check(sched.now - t0 >= LOCK_WAIT_SECONDS, "fresh foreign lock: taken too early")
	local took = false
	for _, w in warnings do
		if string.find(w, "took over session lock for 3 from jobB", 1, true) then
			took = true
		end
	end
	check(took, "fresh foreign lock: the takeover was not logged")
end

-- 4. a stale lock (a dead server) is taken at once
do
	store.entries.player_4 = { data = { cash = 9 }, lock = { job = "jobB", time = sched.os.time() - LOCK_EXPIRE_SECONDS - 1 } }
	local t0 = sched.now
	local profile = sched.run(SaveStore.load, newPlayer(4))
	check(profile and profile.data.cash == 9, "stale lock: data not loaded")
	check(sched.now - t0 < 1, "stale lock: waited %.1f s", sched.now - t0)
	check(entry(4).lock.job == "jobA", "stale lock: not taken")
end

-- 5. save writes; a stolen lock makes save() false and leaves the other server's data alone
do
	local profile = SaveStore.getById(1)
	profile.data.cash = 1234
	check(sched.run(SaveStore.save, 1) == true, "save: returned false")
	check(entry(1).data.cash == 1234 and entry(1).lock.job == "jobA", "save: not written with the lock kept")
	entry(1).lock = { job = "jobB", time = sched.os.time() }
	entry(1).data.cash = 999999
	profile.data.cash = 1
	check(sched.run(SaveStore.save, 1) == false, "stolen lock: save() reported success")
	check(entry(1).data.cash == 999999 and entry(1).lock.job == "jobB", "stolen lock: overwrote the other server's data")
	-- the release of a stolen session writes nothing either
	sched.run(SaveStore.release, 1)
	check(entry(1).data.cash == 999999 and entry(1).lock.job == "jobB", "stolen lock: release overwrote the other server")
	check(SaveStore.getById(1) == nil, "stolen lock: profile kept after release")
end

-- 6. release writes and clears the lock; a released profile no longer saves
do
	local profile = SaveStore.getById(2)
	profile.data.cash = 88
	sched.run(SaveStore.release, 2)
	check(entry(2).lock == nil and entry(2).data.cash == 88, "release: lock not cleared or data not written")
	check(SaveStore.getById(2) == nil, "release: profile still registered")
	check(sched.run(SaveStore.save, 2) == false, "release: save() after release reported success")
	-- release with another player as owner leaves the profile alone
	local p = newPlayer(5)
	local prof = sched.run(SaveStore.load, p)
	sched.run(SaveStore.release, 5, newPlayer(5))
	check(SaveStore.getById(5) == prof and not prof.released, "release: another session's owner released this one")
	sched.run(SaveStore.release, 5, p)
	check(SaveStore.getById(5) == nil, "release: the owner's release did not free it")
end

-- 7. a quick rejoin into this server while the final write is landing reads what it wrote
do
	local p1 = newPlayer(6)
	local first = sched.run(SaveStore.load, p1)
	first.data.cash = 4242
	store.latency = 2
	p1.Parent = nil
	local rel = sched.start(SaveStore.release, 6, p1)
	local p2 = newPlayer(6)
	local second = sched.run(SaveStore.load, p2)
	store.latency = 0
	check(rel.done, "rejoin: load returned before the old session's final write")
	check(second ~= nil and second ~= first, "rejoin: handed back the released profile")
	check(second and second.data.cash == 4242, "rejoin: did not read the final write (cash %s)", tostring(second and second.data.cash))
	check(second and not second.released and second.player == p2, "rejoin: the new profile is not live")
	check(entry(6).lock and entry(6).lock.job == "jobA", "rejoin: the new session holds no lock")
	-- the new session saves
	second.data.cash = 5000
	check(sched.run(SaveStore.save, 6) == true and entry(6).data.cash == 5000, "rejoin: the new session does not save")
end

-- 8. a rejoin whose old session never released (its owner left without one) frees it first
do
	local p1 = newPlayer(7)
	local first = sched.run(SaveStore.load, p1)
	first.data.cash = 70
	p1.Parent = nil -- left, no release
	local second = sched.run(SaveStore.load, newPlayer(7))
	check(second ~= nil and second ~= first and second.data.cash == 70, "orphaned session: rejoin did not get the old session's data")
end

-- 9. leaving mid-load frees the lock and registers nothing
do
	store.latency = 1
	local p = newPlayer(8)
	local h = sched.start(SaveStore.load, p)
	p.Parent = nil
	sched.advance(10)
	store.latency = 0
	check(h.done and h.result[1] == nil, "left mid-load: a profile was returned")
	check(SaveStore.getById(8) == nil, "left mid-load: a profile stayed registered")
	check(entry(8) == nil or entry(8).lock == nil, "left mid-load: the save was left locked")
	-- left just after the lock was taken: the lock is freed again
	local q = newPlayer(17)
	leaveDuringMigrate = q
	local none = sched.run(SaveStore.load, q)
	check(none == nil and SaveStore.getById(17) == nil, "left after locking: a profile was returned or kept")
	check(entry(17) and entry(17).lock == nil, "left after locking: the lock was not freed")
end

-- 10. failing requests are retried; a load that keeps failing kicks and returns nil
do
	store.fail.player_9 = 2
	local profile = sched.run(SaveStore.load, newPlayer(9))
	check(profile ~= nil and entry(9).lock.job == "jobA", "retry: two failures then success did not load")
	store.fail.player_10 = 5
	local p = newPlayer(10)
	local none = sched.run(SaveStore.load, p)
	check(none == nil and p.kicked ~= nil, "retry: five failures did not kick")
	check(SaveStore.getById(10) == nil, "retry: a failed load registered a profile")
end

-- 11. a slow save still retrying when the player leaves never lands over the final write
do
	local p = newPlayer(15)
	local profile = sched.run(SaveStore.load, p)
	profile.data.cash = 100
	store.latency, store.fail.player_15 = 3, 4 -- this save takes about 45 s (four failures, backoff)
	local slow = sched.start(SaveStore.save, 15)
	sched.advance(1)
	profile.data.cash = 500
	p.Parent = nil
	sched.run(SaveStore.release, 15, p)
	sched.advance(120)
	store.latency = 0
	check(slow.done and slow.result[1] == true, "slow save: did not finish, or reported a failure though the final write holds its data")
	check(entry(15).data.cash == 500, "slow save: the older snapshot overwrote the final write (cash %s)", tostring(entry(15).data.cash))
	check(entry(15).lock == nil and SaveStore.getById(15) == nil, "slow save: the save was locked again after the release")
	-- an old session's slow save does not land over the next session (a rejoin into this server)
	local p1 = newPlayer(16)
	local first = sched.run(SaveStore.load, p1)
	first.data.cash = 1
	store.latency, store.fail.player_16 = 3, 4
	local old = sched.start(SaveStore.save, 16)
	sched.advance(1)
	store.latency = 0
	p1.Parent = nil
	sched.run(SaveStore.release, 16, p1)
	local second = sched.run(SaveStore.load, newPlayer(16))
	second.data.cash = 2
	sched.run(SaveStore.save, 16)
	sched.advance(120)
	check(old.done and entry(16).data.cash == 2, "rejoin: the old session's slow save overwrote the new one (cash %s)", tostring(entry(16).data.cash))
	check(entry(16).lock and entry(16).lock.session == second.session, "rejoin: the new session lost its lock")
end

-- 11b. an old session's load that lands late never takes the lock from a rejoin on this server
do
	-- the old load is in its retry backoff (requests failing) when the player leaves and rejoins
	store.fail.player_30 = 3 -- attempts at 0, 2 and 6 s fail; the 4th would land at 14 s
	local p1 = newPlayer(30)
	local h1 = sched.start(SaveStore.load, p1)
	sched.advance(3)
	p1.Parent = nil
	sched.advance(7)
	local p2 = newPlayer(30)
	local second = sched.run(SaveStore.load, p2)
	check(second ~= nil, "late old load: the rejoin did not load")
	sched.advance(30)
	check(h1.done and h1.result[1] == nil, "late old load: the left player's load returned a profile")
	check(entry(30).lock and second and entry(30).lock.session == second.session, "late old load: took the lock from the rejoin (lock session %s)", tostring(entry(30).lock and entry(30).lock.session))
	second.data.cash = 300
	check(sched.run(SaveStore.save, 30) == true and entry(30).data.cash == 300, "late old load: the rejoin's autosave was skipped")
	sched.run(SaveStore.release, 30, p2)
	check(entry(30).lock == nil and entry(30).data.cash == 300, "late old load: the rejoin's final write was skipped")
	check(SaveStore.getById(30) == nil, "late old load: a profile stayed registered")

	-- the old load is waiting out another server's fresh lock when the player leaves; that lock
	-- is freed, the player rejoins and loads, then the old load wakes up
	store.entries.player_31 = { data = { cash = 40 }, lock = { job = "jobB", time = sched.os.time() } }
	local q1 = newPlayer(31)
	local g1 = sched.start(SaveStore.load, q1)
	sched.advance(1)
	q1.Parent = nil
	entry(31).lock = nil
	local q2 = newPlayer(31)
	local next2 = sched.run(SaveStore.load, q2)
	check(next2 ~= nil and next2.data.cash == 40, "blocked old load: the rejoin did not load")
	sched.advance(30)
	check(g1.done and g1.result[1] == nil, "blocked old load: the left player's load returned a profile")
	check(entry(31).lock and next2 and entry(31).lock.session == next2.session, "blocked old load: took the lock from the rejoin")
	next2.data.cash = 50
	check(sched.run(SaveStore.save, 31) == true and entry(31).data.cash == 50, "blocked old load: the rejoin's save was skipped")
	sched.run(SaveStore.release, 31, q2)
	check(entry(31).lock == nil and entry(31).data.cash == 50, "blocked old load: the rejoin's final write was skipped")
end

-- 11c. this server's final write that lands after another server took the save, played on it and
-- released it never overwrites that newer save (its Robux receipts included)
do
	local p = newPlayer(50)
	local profile = sched.run(SaveStore.load, p)
	profile.data.cash = 100
	store.latency, store.fail.player_50 = 3, 4 -- the autosave is still retrying (about 45 s)
	local slow = sched.start(SaveStore.save, 50)
	sched.advance(1)
	p.Parent = nil
	local rel = sched.start(SaveStore.release, 50, p)
	-- meanwhile server B waits out the lock, takes it, saves a purchase and releases
	store.entries.player_50 = { data = { cash = 5000, receipts = { R1 = 1 } }, writer = { job = "jobB", session = 1, seq = 3 } }
	sched.advance(120)
	store.latency = 0
	check(slow.done and rel.done, "late release: the autosave or the release never finished")
	check(entry(50).data.cash == 5000 and entry(50).data.receipts and entry(50).data.receipts.R1 == 1, "late release: the old snapshot overwrote the other server's newer save (cash %s)", tostring(entry(50).data.cash))
	check(entry(50).lock == nil and entry(50).writer.job == "jobB", "late release: the released save was locked or rewritten")
	check(SaveStore.getById(50) == nil, "late release: the profile stayed registered")
end

-- 12. BindToClose releases every session, without waiting behind a slow save, inside 30 s
do
	local a = sched.run(SaveStore.load, newPlayer(11))
	local b = sched.run(SaveStore.load, newPlayer(12))
	local c = sched.run(SaveStore.load, newPlayer(14))
	a.data.cash, b.data.cash, c.data.cash = 11, 12, 100
	store.latency, store.fail.player_14 = 3, 4
	local slow = sched.start(SaveStore.save, 14)
	sched.advance(1)
	c.data.cash = 500
	check(closeFn ~= nil, "BindToClose: nothing bound")
	local t0 = sched.now
	sched.run(closeFn)
	local took = sched.now - t0
	sched.advance(120)
	store.latency = 0
	check(took < 25, "BindToClose: took %.1f s (it gives up at 25)", took)
	check(next({ SaveStore.getById(11), SaveStore.getById(12), SaveStore.getById(14) }) == nil, "BindToClose: sessions still registered")
	check(entry(11).lock == nil and entry(11).data.cash == 11, "BindToClose: session 11 not written and released")
	check(entry(12).lock == nil and entry(12).data.cash == 12, "BindToClose: session 12 not written and released")
	check(slow.done and entry(14).data.cash == 500 and entry(14).lock == nil, "BindToClose: a slow save kept the final write out (cash %s)", tostring(entry(14).data.cash))
	-- a load that finishes after the server started closing frees its lock at once
	local late = sched.run(SaveStore.load, newPlayer(13))
	check(late == nil and SaveStore.getById(13) == nil and entry(13).lock == nil, "closing: a late load kept its lock")
end

check(#sched.errors == 0, "%d task errors", #sched.errors)
C.finish()
