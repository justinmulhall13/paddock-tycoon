--!strict
-- Session-locked DataStore wrapper (UpdateAsync based), with retries, autosave and BindToClose.
-- One profile per player. Profiles are plain tables; callers mutate `profile.data` directly
-- and the store persists it on autosave / leave / shutdown.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")

local SaveStore = {}

local STORE_NAME = "PaddockTycoon_v1"
local AUTOSAVE_SECONDS = 90
local LOCK_EXPIRE_SECONDS = 60 * 30 -- a dead server's lock is ignored after this
local LOCK_WAIT_SECONDS = 30 -- a fresh lock from another server is taken after this (its last write gets time to land)
local LOCK_RETRY_SECONDS = 3
local RELEASE_WAIT_SECONDS = 60 -- a rejoin waits this long for this server's last write of the old session
local MAX_RETRIES = 5

export type Profile = {
	userId: number,
	player: Player, -- the session's owner; a rejoin is a new Player and gets a fresh profile
	data: { [string]: any },
	loadedAt: number,
	lastSave: number,
	released: boolean,
	saving: boolean,
	usingFallback: boolean, -- true when DataStores are unavailable (unpublished place); nothing is saved
	stamp: ((snapshot: { [string]: any }) -> ())?, -- set by PlayerData: adds live session fields to each write
}

local jobId = if game.JobId ~= "" then game.JobId else ("studio-" .. HttpService:GenerateGUID(false))
local profiles: { [number]: Profile } = {}
local template: { [string]: any } = {}
local migrate: ((data: { [string]: any }) -> ())? = nil
local closing = false -- set by BindToClose: a load that finishes after this frees its lock at once

local store: DataStore? = nil
if game.GameId == 0 then
	warn("[SaveStore] place is not published: running without saves")
else
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok then
		store = result
	else
		warn("[SaveStore] DataStores unavailable, progress will not save:", result)
	end
end

local function deepCopy<T>(t: T): T
	if type(t) ~= "table" then
		return t
	end
	local out = {}
	for k, v in t :: any do
		out[k] = deepCopy(v)
	end
	return (out :: any) :: T
end

-- Fill missing keys from template (recursively for nested dictionaries).
local function reconcile(data: { [string]: any }, tmpl: { [string]: any })
	for k, v in tmpl do
		if data[k] == nil then
			data[k] = deepCopy(v)
		elseif type(v) == "table" and type(data[k]) == "table" and next(v) ~= nil and #v == 0 then
			reconcile(data[k], v)
		end
	end
end

local function retry<T>(label: string, fn: () -> T): (boolean, T?)
	local lastErr
	for attempt = 1, MAX_RETRIES do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		task.wait(math.min(2 ^ attempt, 16))
	end
	warn(("[SaveStore] %s failed after %d attempts: %s"):format(label, MAX_RETRIES, tostring(lastErr)))
	return false, nil
end

function SaveStore.configure(defaultData: { [string]: any }, migrator: ((data: { [string]: any }) -> ())?)
	template = defaultData
	migrate = migrator
end

local function key(userId: number): string
	return "player_" .. userId
end

-- Loads (and locks) a profile. Returns nil if the player left during loading or the lock could not be taken.
function SaveStore.load(player: Player): Profile?
	local userId = player.UserId
	-- A quick rejoin into this server waits for the old session's final write, then reads what it
	-- wrote (handing back the released profile would mean nothing from the new session saves).
	local t0 = os.clock()
	while true do
		local existing = profiles[userId]
		if not existing then
			break
		elseif not existing.released then
			if existing.player == player then
				return existing
			elseif existing.player.Parent == nil then
				task.spawn(SaveStore.release, userId) -- its owner left without a release
			end
		end
		if not player.Parent then
			return nil
		elseif os.clock() - t0 > RELEASE_WAIT_SECONDS then
			player:Kick("Could not load your save data. Please rejoin in a moment.")
			return nil
		end
		task.wait(0.1)
	end

	local profile: Profile = {
		userId = userId,
		player = player,
		data = deepCopy(template),
		loadedAt = os.time(),
		lastSave = os.time(),
		released = false,
		saving = false,
		usingFallback = store == nil,
		stamp = nil,
	}

	if store then
		local stolenFrom: string? = nil
		local blocked = false
		-- Another server's fresh lock usually means its last write is still landing: ask again for
		-- a while before taking it. Studio takes it at once.
		local deadline = os.clock() + (if RunService:IsStudio() then 0 else LOCK_WAIT_SECONDS)
		local ok: boolean, loaded: any = false, nil
		repeat
			local force = os.clock() >= deadline
			ok, loaded = retry("load " .. userId, function()
				local result
				(store :: DataStore):UpdateAsync(key(userId), function(old)
					old = old or { data = deepCopy(template), lock = nil }
					local lock = old.lock
					blocked, stolenFrom, result = false, nil, nil
					if lock and lock.job ~= jobId and os.time() - (lock.time or 0) < LOCK_EXPIRE_SECONDS then
						if not force then
							blocked = true
							return nil -- leave it alone and ask again shortly
						end
						stolenFrom = lock.job -- waited long enough: take it (logged below)
					end
					old.lock = { job = jobId, time = os.time() }
					result = old
					return old
				end)
				return result
			end)
			local waiting = ok and blocked and player.Parent ~= nil and not closing
			if waiting then
				task.wait(LOCK_RETRY_SECONDS)
			end
		until not waiting
		if (not ok or not loaded) and RunService:IsStudio() then
			warn("[SaveStore] load failed in Studio, continuing without saves")
			loaded = { data = deepCopy(template) }
			profile.usingFallback = true
		elseif not ok or not loaded then
			if player.Parent then
				player:Kick("Could not load your save data. Please rejoin in a moment.")
			end
			return nil
		end
		if stolenFrom then
			warn(("[SaveStore] took over session lock for %d from %s"):format(userId, tostring(stolenFrom)))
		end
		profile.data = loaded.data or deepCopy(template)
	else
		profile.usingFallback = true
	end

	reconcile(profile.data, template)
	if migrate then
		migrate(profile.data)
	end

	if not player.Parent or closing then
		-- left while loading (or the server is closing): free the lock again, unless another
		-- session for this user holds the entry by now
		if profiles[userId] == nil then
			profiles[userId] = profile
			SaveStore.release(userId)
		end
		return nil
	end

	profiles[userId] = profile
	return profile
end

function SaveStore.get(player: Player): Profile?
	return profiles[player.UserId]
end

function SaveStore.getById(userId: number): Profile?
	return profiles[userId]
end

local function write(profile: Profile, releaseLock: boolean): boolean
	if not store or profile.usingFallback then
		return true
	end
	if profile.saving then
		-- wait for in-flight save to finish
		local t0 = os.clock()
		while profile.saving and os.clock() - t0 < 30 do
			task.wait(0.2)
		end
	end
	profile.saving = true
	local snapshot = deepCopy(profile.data)
	local stamp = profile.stamp
	if stamp then
		local stamped, err = pcall(stamp, snapshot)
		if not stamped then
			warn(("[SaveStore] stamp failed for %d: %s"):format(profile.userId, tostring(err)))
		end
	end
	local lockLost = false
	local ok = retry("save " .. profile.userId, function()
		(store :: DataStore):UpdateAsync(key(profile.userId), function(old)
			old = old or {}
			if old.lock and old.lock.job ~= jobId then
				-- another server stole the session; do not overwrite its newer data
				lockLost = true
				return nil
			end
			lockLost = false
			old.data = snapshot
			old.lock = if releaseLock then nil else { job = jobId, time = os.time() }
			old.savedAt = os.time()
			return old
		end)
		return true
	end)
	profile.saving = false
	if lockLost then
		-- nothing was written (callers such as ProcessReceipt must not treat this as saved)
		warn(("[SaveStore] save skipped for %d: another server holds the session lock"):format(profile.userId))
		return false
	end
	if ok then
		profile.lastSave = os.time()
	end
	return ok
end

function SaveStore.save(userId: number): boolean
	local profile = profiles[userId]
	if not profile or profile.released then
		return false
	end
	return write(profile, false)
end

-- Final write; frees the session lock. With `owner`, only that player's profile is released.
-- The entry stays until the write returns, so a rejoin (load) and BindToClose wait for it.
function SaveStore.release(userId: number, owner: Player?)
	local profile = profiles[userId]
	if not profile or profile.released or (owner ~= nil and profile.player ~= owner) then
		return
	end
	profile.released = true
	write(profile, true)
	if profiles[userId] == profile then
		profiles[userId] = nil
	end
end

-- Autosave loop
task.spawn(function()
	while true do
		task.wait(AUTOSAVE_SECONDS)
		for _, profile in profiles do
			if not profile.released and os.time() - profile.lastSave >= AUTOSAVE_SECONDS - 5 then
				task.spawn(write, profile, false)
				task.wait(0.5) -- spread requests out
			end
		end
	end
end)

-- PlayerData releases on PlayerRemoving; its profile.stamp adds the final fields to every write.

game:BindToClose(function()
	closing = true
	if RunService:IsStudio() and store == nil then
		return
	end
	local ids = {}
	for userId in profiles do
		table.insert(ids, userId)
	end
	for _, userId in ids do
		task.spawn(SaveStore.release, userId)
	end
	-- Entries stay until their write returns, so this also waits for releases PlayerRemoving started.
	local t0 = os.clock()
	while next(profiles) ~= nil and os.clock() - t0 < 25 do
		task.wait(0.1)
	end
end)

return SaveStore
