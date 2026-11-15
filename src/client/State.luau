--!strict
-- Client mirror of the replicated profile. The server sends one full Sync when the profile loads
-- (and again after the client fires Ready), then a Patch for every top-level field that changes.
--
--   State.data            the latest snapshot ({} until the first Sync)
--   State.get(key)        one top-level field (cash, owned, derived, passes, race, settings, ...)
--   State.Changed         fires (key) after a Patch, and once per key after every Sync
--   State.Synced          fires () after every full Sync
--   State.ready()         yields until the first Sync has arrived (returns false on timeout)
--   State.watch(key, fn)  calls fn(value) now (if known) and on every change of that key
--
-- Values are passed by key only: listeners read State.data[key], so tables are never copied.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net.Net)

local State = {}

State.data = {} :: { [string]: any }
State.synced = false

local changedEvent = Instance.new("BindableEvent")
local syncedEvent = Instance.new("BindableEvent")
State.Changed = changedEvent.Event -- (key: string)
State.Synced = syncedEvent.Event -- ()

local MAX_KEY_LENGTH = 64
local started = false

function State.get(key: string): any
	return State.data[key]
end

-- Yields until the first Sync. Returns true once synced, false if `timeout` seconds pass first.
function State.ready(timeout: number?): boolean
	if State.synced then
		return true
	end
	local limit = timeout or math.huge
	local t0 = os.clock()
	while not State.synced and os.clock() - t0 < limit do
		task.wait(0.05)
	end
	return State.synced
end

-- Calls fn(value) for the current value (when one is known) and after every change of `key`.
function State.watch(key: string, fn: (any) -> ()): RBXScriptConnection
	local conn = changedEvent.Event:Connect(function(k: string)
		if k == key then
			fn(State.data[key])
		end
	end)
	if State.data[key] ~= nil then
		task.spawn(fn, State.data[key])
	end
	return conn
end

local function onSync(snapshot: any)
	if type(snapshot) ~= "table" then
		return
	end
	local data: { [string]: any } = {}
	for k, v in snapshot do
		if type(k) == "string" then
			data[k] = v
		end
	end
	State.data = data
	State.synced = true
	syncedEvent:Fire()
	for k in data do
		changedEvent:Fire(k)
	end
end

local function onPatch(key: any, value: any)
	if type(key) ~= "string" or #key == 0 or #key > MAX_KEY_LENGTH then
		return
	end
	State.data[key] = value
	changedEvent:Fire(key)
end

function State.init()
	if started then
		return
	end
	started = true
	Net.event("Sync").OnClientEvent:Connect(onSync)
	Net.event("Patch").OnClientEvent:Connect(onPatch)
end

return State
