--!strict
-- Player reports: the FEEDBACK panel's bug reports and suggestions (UI/Feedback), and the owner's
-- REPORTS list in the ADMIN panel (UI/AdminPanel through Services/AdminService "reports").
--
-- SendFeedback (RemoteFunction): (kind, text, platform) -> (ok, message). Everything is checked
-- here by Util/FeedbackRules (Bug or Suggestion, 10 to 500 characters after cleaning, control and
-- invisible characters stripped, platform one of Touch / Gamepad / Keyboard), one request in
-- flight per player, then the rate limit (one report a minute, ten a UTC day per user id, kept in
-- this server's memory). The message is shown in the panel.
--
-- Storage (DESIGN.md "Feedback"):
--   DataStore "Feedback1", key "r_<os.time()>_<userId>", value
--     { kind, text, filtered, userId, name, displayName, time, placeVersion, jobId, platform,
--       team, plot, cash, season }   (team, plot, cash and season when the player has them)
--     filtered: the text through TextService at send time, while the author is in the server
--     (FilterStringAsync as the author, then the broadcast non-chat string); left out when the
--     filter fails, the report is saved all the same.
--     written with the author's user id attached (SetAsync userIds) for data erasure requests.
--   OrderedDataStore "Feedback1Index", same key -> time: the newest first for the REPORTS list.
-- The raw text stays in the DataStore (Creator Hub, Data Stores Manager). The REPORTS list shows
-- the stored filtered text; a report without one (saved before 2026-12-18, or its filter failed)
-- is filtered for the owner when listed, which can fail once its author has left ("(could not
-- filter)").
-- In Studio without Studio Access to API Services every save fails gracefully with a message saying so.
--
-- API: Feedback.init()
--      Feedback.list(admin, mode: "first" | "older"): (ok, message, rows?)   AdminService only
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Admins = require(Shared.Config.Admins)
local Net = require(Shared.Net.Net)
local Rules = require(Shared.Util.FeedbackRules)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)

local Feedback = {}

local STORE_NAME = "Feedback1"
local INDEX_NAME = "Feedback1Index"
local TRIES = 3 -- attempts per DataStore call
local PAGE = 30 -- reports per REPORTS page
local FILTER_TIMEOUT = 20 -- seconds the REPORTS list waits for reads and filtering
local NO_FILTER = "(could not filter)"

export type Row = {
	key: string,
	kind: string,
	name: string,
	age: string,
	text: string,
	platform: string,
	season: number?,
}

local store: DataStore? = nil
local index: OrderedDataStore? = nil
local storesTried = false
local limiter = Rules.limiter()
local busy: { [number]: boolean } = {}
local cache: { [string]: { [string]: any } } = {} -- report key -> its saved value (reports never change)
local pagesFor: { [number]: DataStorePages } = {} -- admin user id -> their REPORTS pages

local function stores(): (DataStore?, OrderedDataStore?)
	if not storesTried then
		storesTried = true
		local ok, err = pcall(function()
			store = DataStoreService:GetDataStore(STORE_NAME)
			index = DataStoreService:GetOrderedDataStore(INDEX_NAME)
		end)
		if not ok then
			warn("[Feedback] DataStores unavailable: " .. tostring(err))
			store, index = nil, nil
		end
	end
	return store, index
end

local function unavailable(): string
	if RunService:IsStudio() then
		return "Reports cannot be saved in Studio until Studio Access to API Services is on (Game Settings, Security)."
	end
	return "The report could not be sent right now. Please try again in a minute."
end

-- fn in pcall, up to TRIES times with a growing pause
local function retry<T>(label: string, fn: () -> T): (boolean, T?)
	local lastErr: any = nil
	for attempt = 1, TRIES do
		local ok, result = pcall(fn)
		if ok then
			return true, result
		end
		lastErr = result
		if attempt < TRIES then
			task.wait(attempt)
		end
	end
	warn(("[Feedback] %s failed after %d attempts: %s"):format(label, TRIES, tostring(lastErr)))
	return false, nil
end

-- What the server already knows about the author: team, plot, cash, season. Best effort.
local function context(player: Player, value: { [string]: any })
	pcall(function()
		local plot = Plots.of(player)
		if plot then
			value.team = plot.team.id
			value.plot = plot.index
		end
		local s = PlayerData.get(player)
		if s then
			value.cash = math.floor(s.data.cash)
			value.season = s.data.rebirths + 1
		end
	end)
end

-- The text filtered at send time for anyone to read (author -> broadcast), or nil if it fails.
local function filterAtSend(text: string, authorId: number): string?
	local ok, result = pcall(function()
		local r = TextService:FilterStringAsync(text, authorId, Enum.TextFilterContext.PublicChat)
		return r:GetNonChatStringForBroadcastAsync()
	end)
	if ok and type(result) == "string" then
		return result
	end
	warn("[Feedback] could not filter a report at send time: " .. tostring(result))
	return nil
end

local function submit(player: Player, kind: any, text: any, platform: any): (boolean, string)
	local uid = player.UserId
	if busy[uid] then
		return false, "Still sending your last report."
	end
	local ok, cleaned, plat = Rules.validate(kind, text, platform)
	if not ok then
		return false, cleaned
	end
	local now = os.time()
	local allowed, why = Rules.check(limiter, uid, now)
	if not allowed then
		return false, why or "Please wait a moment."
	end
	local ds, ix = stores()
	if not ds or not ix then
		return false, unavailable()
	end
	busy[uid] = true
	local key = ("r_%d_%d"):format(now, uid)
	local value: { [string]: any } = {
		kind = kind,
		text = cleaned,
		userId = uid,
		name = player.Name,
		displayName = player.DisplayName,
		time = now,
		placeVersion = game.PlaceVersion,
		jobId = game.JobId,
		platform = plat,
	}
	value.filtered = filterAtSend(cleaned, uid)
	context(player, value)
	local saved = retry("save " .. key, function()
		return (ds :: DataStore):SetAsync(key, value, { uid })
	end)
	if not saved then
		busy[uid] = nil
		return false, unavailable()
	end
	Rules.record(limiter, uid, now)
	cache[key] = value
	-- the index lists it for the owner; the report itself is already safe if this fails
	retry("index " .. key, function()
		return (ix :: OrderedDataStore):SetAsync(key, now)
	end)
	busy[uid] = nil
	print(("[Feedback] %s from %s (%d): %d characters"):format(tostring(kind), player.Name, uid, Rules.length(cleaned)))
	return true, "Thanks! Your report was sent. The developer reads every one."
end

-- The text filtered for the owner's eyes now (TextService, author -> owner), or NO_FILTER: for
-- reports without a send-time filtered text.
local function filtered(text: string, authorId: number, ownerId: number): string
	local ok, result = pcall(function()
		local r = TextService:FilterStringAsync(text, authorId, Enum.TextFilterContext.PublicChat)
		return r:GetNonChatStringForUserAsync(ownerId)
	end)
	if ok and type(result) == "string" then
		return result
	end
	return NO_FILTER
end

-- One REPORTS row for a key: the saved value (cached), its text as filtered at send time, or
-- filtered for the owner now when the report has none.
local function row(key: string, ownerId: number, now: number): Row?
	local value = cache[key]
	if not value then
		local ds = store
		if not ds then
			return nil
		end
		local ok, got = retry("read " .. key, function()
			return (ds :: DataStore):GetAsync(key)
		end)
		if not ok or type(got) ~= "table" then
			return nil
		end
		value = got :: any
		cache[key] = value
	end
	local v = value :: { [string]: any }
	local text = if type(v.text) == "string" then v.text else ""
	local authorId = tonumber(v.userId) or 0
	local shown: string
	if type(v.filtered) == "string" and v.filtered ~= "" then
		shown = v.filtered
	elseif text ~= "" and authorId > 0 then
		shown = filtered(text, authorId, ownerId)
	else
		shown = NO_FILTER
	end
	local time = tonumber(v.time) or now
	return {
		key = key,
		kind = tostring(v.kind or "Bug"),
		name = tostring(v.name or "?"),
		age = Rules.ageText(now - time),
		text = shown,
		platform = tostring(v.platform or ""),
		season = tonumber(v.season),
	}
end

-- The newest PAGE reports ("first"), or the PAGE after the last ones listed ("older").
function Feedback.list(admin: Player, mode: any): (boolean, string, { Row }?)
	if not Admins.is(admin) then
		return false, "Not allowed", nil
	end
	local _, ix = stores()
	if not ix then
		return false, unavailable(), nil
	end
	local uid = admin.UserId
	local pages: DataStorePages? = nil
	if mode == "older" and pagesFor[uid] then
		local current = pagesFor[uid]
		if current.IsFinished then
			return false, "No older reports", nil
		end
		local ok = retry("next page", function()
			current:AdvanceToNextPageAsync()
			return true
		end)
		if not ok then
			return false, unavailable(), nil
		end
		pages = current
	else
		local ok, got = retry("newest", function()
			return (ix :: OrderedDataStore):GetSortedAsync(false, PAGE)
		end)
		if not ok or not got then
			return false, unavailable(), nil
		end
		pages = got
		pagesFor[uid] = got
	end
	local entries = (pages :: DataStorePages):GetCurrentPage() :: { { key: string, value: number } }
	if #entries == 0 then
		return true, if mode == "older" then "No older reports" else "No reports yet", {}
	end
	-- read and filter every row at once, in order
	local now = os.time()
	local rows: { Row? } = table.create(#entries)
	local left = #entries
	local done = Instance.new("BindableEvent")
	for i, e in entries do
		task.spawn(function()
			local ok, r = pcall(row, e.key, uid, now)
			rows[i] = if ok then r else nil
			left -= 1
			if left == 0 then
				done:Fire()
			end
		end)
	end
	if left > 0 then
		task.delay(FILTER_TIMEOUT, function()
			if left > 0 then
				left = -1
				done:Fire()
			end
		end)
		done.Event:Wait()
	end
	done:Destroy()
	local out: { Row } = {}
	for i = 1, #entries do
		local r = rows[i]
		if r then
			table.insert(out, r)
		end
	end
	local finished = (pages :: DataStorePages).IsFinished
	return true, ("%d %s%s"):format(#out, if #out == 1 then "report" else "reports", if finished then ", the oldest" else ""), out
end

function Feedback.init()
	Net.func("SendFeedback").OnServerInvoke = function(player: Player, kind: any, text: any, platform: any)
		local ok, res, msg = pcall(submit, player, kind, text, platform)
		if not ok then
			busy[player.UserId] = nil
			warn("[Feedback] " .. tostring(res))
			return false, "Something went wrong. Please try again."
		end
		return res, msg
	end
	Players.PlayerRemoving:Connect(function(p: Player)
		busy[p.UserId] = nil
		pagesFor[p.UserId] = nil
	end)
end

return Feedback
