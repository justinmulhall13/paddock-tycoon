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
local MAX_RETRIES = 5

export type Profile = {
	userId: number,
	data: { [string]: any },
	loadedAt: number,
	lastSave: number,
	released: boolean,
	saving: boolean,
	usingFallback: boolean, -- true when DataStores are unavailable (unpublished place); nothing is saved
}

local jobId = if game.JobId ~= "" then game.JobId else ("studio-" .. HttpService:GenerateGUID(false))
local profiles: { [number]: Profile } = {}
local template: { [string]: any } = {}
local migrate: ((data: { [string]: any }) -> ())? = nil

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
	if profiles[userId] then
		return profiles[userId]
	end

	local profile: Profile = {
		userId = userId,
		data = deepCopy(template),
		loadedAt = os.time(),
		lastSave = os.time(),
		released = false,
		saving = false,
		usingFallback = store == nil,
	}

	if store then
		local stolenFrom: string? = nil
		local ok, loaded = retry("load " .. userId, function()
			local result
			(store :: DataStore):UpdateAsync(key(userId), function(old)
				old = old or { data = deepCopy(template), lock = nil }
				local lock = old.lock
				if lock and lock.job ~= jobId and os.time() - (lock.time or 0) < LOCK_EXPIRE_SECONDS then
					-- Another server still holds it. Steal after it has had time to save
					-- (rejoin race). We record the steal for logging.
					stolenFrom = lock.job
				end
				old.lock = { job = jobId, time = os.time() }
				result = old
				return old
			end)
			return result
		end)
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

	if not player.Parent then
		-- left while loading: release immediately
		profiles[userId] = profile
		SaveStore.release(userId)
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

function SaveStore.release(userId: number)
	local profile = profiles[userId]
	if not profile or profile.released then
		return
	end
	profile.released = true
	write(profile, true)
	profiles[userId] = nil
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

-- PlayerData calls SaveStore.release on PlayerRemoving after it has written its final fields.

game:BindToClose(function()
	if RunService:IsStudio() and store == nil then
		return
	end
	local pending = 0
	for userId in profiles do
		pending += 1
		task.spawn(function()
			SaveStore.release(userId)
			pending -= 1
		end)
	end
	local t0 = os.clock()
	while pending > 0 and os.clock() - t0 < 25 do
		task.wait(0.1)
	end
end)

return SaveStore
