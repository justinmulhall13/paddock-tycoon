--!strict
-- Global leaderboards: MOST SEASONS, TOP EARNERS and FASTEST LAP in the infield plaza, plus the
-- LAP RECORD board beside the start/finish straight. OrderedDataStores hold the global lists;
-- every call is budget-checked and wrapped in pcall. A board is any instance tagged "Leaderboard"
-- with a Stat attribute ("Seasons" | "Money" | "GPLap") and a SurfaceGui holding Row1..Row10
-- (TextLabels Rank, Name, Value and optionally Car). Boards show the global top 10 merged with
-- live in-server values, so they stay current between refreshes, work in Studio without API
-- access and keep working when DataStores error. A save the owner's admin tools have touched
-- (PlayerData "adminTested", mirrored as the player attribute AdminTested) never reaches MOST
-- SEASONS or TOP EARNERS: test cash would sit at the top of every server's board for good.
local CollectionService = game:GetService("CollectionService")
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Races = require(Shared.Config.Races)
local CircuitPath = require(Shared.Track.CircuitPath)
local Format = require(Shared.Util.Format)
local PlayerData = require(script.Parent.PlayerData)

local Leaderboards = {}

export type Record = { seconds: number, name: string, vehicle: string } -- vehicle = Vehicles id

type StatDef = {
	key: string,
	store: string,
	ascending: boolean, -- true: smaller is better (lap times)
	debounce: number, -- minimum seconds between writes of one player's key
}
type Entry = { userId: number, value: number } -- value as stored (GPLap: ms * 100 + vehicle order)
type Row = { rank: TextLabel?, name: TextLabel?, value: TextLabel?, car: TextLabel? }
type Board = { stat: string, rows: { Row } }

local TAG = "Leaderboard"
local ROWS = 10
local PAGE_SIZE = 15 -- a few spare rows in case some keys are unreadable
local REFRESH_SECONDS = 60 -- each store is read once a minute, the three reads staggered
local WRITE_TICK = 2
local WRITES_PER_TICK = 4
local LIVE_TICK = 5 -- collect in-server values and redraw changed boards
local NAME_RETRY_SECONDS = 300
local MAX_STORED = 9e15 -- OrderedDataStore values are integers; stay inside exact doubles
local MIN_LAP, MAX_LAP = 5, 3600 -- seconds; anything outside is a bad call, not a lap

local STATS: { StatDef } = {
	{ key = "Seasons", store = "LB_Seasons_v1", ascending = false, debounce = 120 },
	{ key = "Money", store = "LB_Money_v1", ascending = false, debounce = 120 },
	-- written when the lap improves; 7 s respects the per-key write cooldown
	{ key = "GPLap", store = "LB_GPLap_v1", ascending = true, debounce = 7 },
}
local DEF: { [string]: StatDef } = {}
for _, d in STATS do
	DEF[d.key] = d
end
-- Older board builds used these Stat names.
local ALIAS: { [string]: string } = { Earned = "Money", Rebirths = "Seasons", FastestLap = "GPLap", LapRecord = "GPLap" }

-- a stored lap names its car by the car's fixed code (Vehicles.LAP_CODE), never by its ladder order
local CODE_TO_ID: { [number]: string } = {}
for id, code in Vehicles.LAP_CODE do
	CODE_TO_ID[code] = id
end

local stores: { [string]: OrderedDataStore } = {}
local anyStore = false
local global: { [string]: { Entry } } = {} -- last good read per stat
local live: { [string]: { [number]: number } } = {} -- in-server value per user (everyone seen here)
local pending: { [string]: { [number]: number } } = {} -- value waiting to be written
local written: { [string]: { [number]: number } } = {}
local lastWrite: { [string]: { [number]: number } } = {}
local dirty: { [string]: boolean } = {}
for _, d in STATS do
	live[d.key], pending[d.key], written[d.key], lastWrite[d.key] = {}, {}, {}, {}
	dirty[d.key] = true
end

local names: { [number]: string } = {}
local nameFailedAt: { [number]: number } = {}
local boards: { [Instance]: Board } = {}
local warned: { [string]: boolean } = {}
local recordValue: number? = nil
local recordUser: number? = nil

local function warnOnce(key: string, msg: string)
	if not warned[key] then
		warned[key] = true
		warn("[Leaderboards] " .. msg)
	end
end

-- Request budgets. Roblox reports both the per-method types and the newer per-category ones
-- (Ordered*); take whichever is available so a retired type reporting 0 never blocks the boards.
-- A request over budget is only throttled, and every call is in pcall.
local READ_BUDGET = { "GetSortedAsync", "OrderedList" }
local WRITE_BUDGET = { "SetIncrementSortedAsync", "OrderedWrite" }

local function budget(kinds: { string }): number
	local best = 0
	for _, name in kinds do
		local ok, n = pcall(function()
			return DataStoreService:GetRequestBudgetForRequestType((Enum.DataStoreRequestType :: any)[name])
		end)
		if ok and type(n) == "number" and n > best then
			best = n
		end
	end
	return best
end

local function better(def: StatDef, a: number, b: number): boolean
	return if def.ascending then a < b else a > b
end

local function encodeLap(seconds: number, vehicleId: string): number
	local v = Vehicles.ById[vehicleId]
	return math.floor(seconds * 1000 + 0.5) * 100 + (if v then Vehicles.LAP_CODE[v.id] or 0 else 0)
end

local function decodeLap(value: number): (number, string?)
	return (value // 100) / 1000, CODE_TO_ID[value % 100]
end

-- The race server's floor (Races.minLap): a faked lap, even one already saved or stored, stays off
-- the boards. A vehicle this build doesn't know keeps the plain bound.
local function plausibleLap(seconds: number, vehicleId: string?): boolean
	local v = if vehicleId then Vehicles.ById[vehicleId] else nil
	if not v then
		return seconds >= MIN_LAP
	end
	return seconds >= Races.minLap(v.id, v.vmax, CircuitPath.get().length) - 0.001 -- stored laps are whole ms
end

local function plausibleValue(value: number): boolean
	return plausibleLap(decodeLap(value))
end

-- Lowest stored GP lap value any vehicle could legitimately reach: the sorted read starts there, so
-- old faked laps below every floor can't fill the page and push the real ones out.
local lapFloorValue: number? = nil
local function minLapValue(): number
	local v = lapFloorValue
	if v then
		return v
	end
	local length = CircuitPath.get().length
	local lowest = math.huge
	for _, veh in Vehicles.List do
		lowest = math.min(lowest, Races.minLap(veh.id, veh.vmax, length))
	end
	v = math.max(1, math.floor(lowest * 1000 - 1) * 100)
	lapFloorValue = v
	return v
end

local function displayName(userId: number): string
	return names[userId] or ("Player " .. tostring(userId))
end

local function updateRecord(userId: number, value: number)
	if recordValue == nil or value < (recordValue :: number) then
		recordValue, recordUser = value, userId
	end
end

-- Queue a value for the global store (only when it differs from what was last written). Studio
-- test players have UserIds <= 0; they stay on this server's boards and never reach the stores.
local function want(stat: string, userId: number, value: number)
	if userId > 0 and stores[stat] and written[stat][userId] ~= value then
		pending[stat][userId] = value
	end
end

local function setLive(stat: string, userId: number, value: number)
	if value <= 0 or value ~= value then
		return
	end
	value = math.min(value, MAX_STORED)
	local cur = live[stat][userId]
	if cur == value then
		return
	end
	-- seasons and lifetime cash only grow; laps only improve
	if cur == nil or better(DEF[stat], value, cur) then
		live[stat][userId] = value
		want(stat, userId, value)
		dirty[stat] = true
	end
end

-- Boards ---------------------------------------------------------------------------------------

local function setText(label: TextLabel?, text: string)
	if label and label.Text ~= text then
		label.Text = text
	end
end

local function formatValue(stat: string, value: number): (string, string)
	if stat == "GPLap" then
		local seconds, vid = decodeLap(value)
		local v = if vid then Vehicles.ById[vid] else nil
		return Format.lapTime(seconds), if v then v.name else ""
	elseif stat == "Money" then
		return Format.cash(value), ""
	end
	return Format.commas(value), ""
end

-- Global top list merged with live values: per user the better value, sorted, top ROWS.
local function merged(def: StatDef): { Entry }
	local best: { [number]: number } = {}
	local g = global[def.key]
	if g then
		for _, e in g do
			best[e.userId] = e.value
		end
	end
	for userId, v in live[def.key] do
		local cur = best[userId]
		if cur == nil or better(def, v, cur) then
			best[userId] = v
		end
	end
	local list: { Entry } = {}
	for userId, v in best do
		table.insert(list, { userId = userId, value = v })
	end
	table.sort(list, function(a, b)
		if a.value ~= b.value then
			return better(def, a.value, b.value)
		end
		return a.userId < b.userId
	end)
	for i = #list, ROWS + 1, -1 do
		list[i] = nil
	end
	return list
end

local function drawBoard(board: Board, list: { Entry })
	for i, row in board.rows do
		local e = list[i]
		setText(row.rank, tostring(i))
		if e then
			local text, car = formatValue(board.stat, e.value)
			local name = displayName(e.userId)
			if row.car then
				setText(row.car, car)
				setText(row.name, name)
			else
				setText(row.name, if car ~= "" then ("%s (%s)"):format(name, car) else name)
			end
			setText(row.value, text)
		else
			setText(row.name, "-")
			setText(row.value, "")
			setText(row.car, "")
		end
	end
end

local function redraw(stat: string)
	dirty[stat] = false
	local list = merged(DEF[stat])
	for _, board in boards do
		if board.stat == stat then
			drawBoard(board, list)
		end
	end
end

local function findGui(inst: Instance): Instance?
	if inst:IsA("SurfaceGui") then
		return inst
	end
	return inst:FindFirstChildWhichIsA("SurfaceGui", true)
end

local function label(row: Instance, name: string): TextLabel?
	local l = row:FindFirstChild(name, true)
	return if l and l:IsA("TextLabel") then l else nil
end

local function addBoard(inst: Instance, retried: boolean?)
	if boards[inst] or not inst:IsDescendantOf(workspace) then
		return
	end
	local gui = findGui(inst)
	local raw = inst:GetAttribute("Stat")
	if type(raw) ~= "string" and gui then
		raw = gui:GetAttribute("Stat")
	end
	local stat = if type(raw) == "string" then ALIAS[raw] or raw else nil
	if not stat or not DEF[stat] then
		warnOnce("stat:" .. tostring(raw), ("board %s has unknown Stat %q"):format(inst:GetFullName(), tostring(raw)))
		return
	end
	local rows: { Row } = {}
	if gui then
		for i = 1, ROWS do
			local row = gui:FindFirstChild("Row" .. i, true)
			if not row then
				break
			end
			rows[i] = { rank = label(row, "Rank"), name = label(row, "Name"), value = label(row, "Value"), car = label(row, "Car") }
		end
	end
	if #rows == 0 then
		-- the builder may still be filling the gui in; look once more shortly
		if not retried then
			task.delay(1, addBoard, inst, true)
		else
			warnOnce("rows:" .. inst:GetFullName(), ("board %s has no Row1..Row10"):format(inst:GetFullName()))
		end
		return
	end
	local board: Board = { stat = stat, rows = rows }
	boards[inst] = board
	drawBoard(board, merged(DEF[stat]))
end

-- DataStores -----------------------------------------------------------------------------------

local function openStores()
	if game.GameId == 0 then
		warnOnce("unpublished", "place is not published: boards show in-server data only")
		return
	end
	for _, def in STATS do
		local ok, result = pcall(function()
			return DataStoreService:GetOrderedDataStore(def.store)
		end)
		if ok and result then
			stores[def.key] = result
			anyStore = true
		else
			warnOnce("open:" .. def.key, ("%s unavailable, using in-server data: %s"):format(def.store, tostring(result)))
		end
	end
end

local function readTop(def: StatDef): { Entry }?
	local store = stores[def.key]
	if not store or budget(READ_BUDGET) < 1 then
		return nil
	end
	local ok, page = pcall(function()
		return store:GetSortedAsync(def.ascending, PAGE_SIZE, if def.key == "GPLap" then minLapValue() else 1):GetCurrentPage()
	end)
	if not ok then
		warnOnce("read:" .. def.key, ("reading %s failed, using in-server data: %s"):format(def.store, tostring(page)))
		return nil
	end
	local list: { Entry } = {}
	for _, item in page :: { any } do
		local userId = tonumber(item.key)
		local value = item.value
		if userId and userId > 0 and type(value) == "number" and value > 0 and #list < ROWS then
			if def.key ~= "GPLap" or plausibleValue(value) then -- a faked lap in the store stays off
				table.insert(list, { userId = userId, value = value })
			end
		end
	end
	return list
end

local function resolveNames(list: { Entry })
	for _, e in list do
		local id = e.userId
		local failed = nameFailedAt[id]
		if not names[id] and (failed == nil or os.clock() - failed > NAME_RETRY_SECONDS) then
			local p = Players:GetPlayerByUserId(id)
			if p then
				names[id] = p.Name
			else
				local ok, name = pcall(function()
					return Players:GetNameFromUserIdAsync(id)
				end)
				if ok and type(name) == "string" then
					names[id] = name
				else
					nameFailedAt[id] = os.clock()
				end
			end
		end
	end
end

-- Writes `value` unless the store already holds a better one (an older session, another server,
-- a save that was rolled back), so a board entry never gets worse. Returns whether the request
-- went through and the value the store now holds.
local function writeOne(def: StatDef, userId: number, value: number): (boolean, number?)
	local store = stores[def.key]
	if not store or budget(WRITE_BUDGET) < 1 then
		return false, nil
	end
	local new = math.floor(value)
	local held: number? = nil
	local ok, err = pcall(function()
		store:UpdateAsync(tostring(userId), function(old: any): number?
			if type(old) == "number" and old > 0 and not better(def, new, old) then
				held = old
				return nil -- keep the stored value (cancels the write)
			end
			held = new
			return new
		end)
	end)
	if not ok then
		warnOnce("write:" .. def.key, ("writing %s failed: %s"):format(def.store, tostring(err)))
		return false, nil
	end
	return true, held
end

-- The store holds `stored` for this user: nothing worse needs writing, and the boards show it.
local function settle(def: StatDef, userId: number, stored: number)
	local key = def.key
	written[key][userId] = stored
	local p = pending[key][userId]
	if p ~= nil and not better(def, p, stored) then
		pending[key][userId] = nil
	end
	if key == "GPLap" and not plausibleValue(stored) then
		return -- a faked lap already in the store: never shown, never the record
	end
	local cur = live[key][userId]
	if cur == nil or better(def, stored, cur) then
		live[key][userId] = stored
		dirty[key] = true
		if key == "GPLap" then
			updateRecord(userId, stored)
		end
	end
end

local function writeTick()
	local now = os.clock()
	-- pick the due writes first: the writes yield and other code may queue more meanwhile
	local due: { { def: StatDef, userId: number, value: number } } = {}
	for _, def in STATS do
		local p, w, lw = pending[def.key], written[def.key], lastWrite[def.key]
		for userId, value in p do
			if #due >= WRITES_PER_TICK then
				break
			end
			if w[userId] == value then
				p[userId] = nil
			elseif now - (lw[userId] or -math.huge) >= def.debounce then
				table.insert(due, { def = def, userId = userId, value = value })
			end
		end
	end
	for _, job in due do
		local key = job.def.key
		lastWrite[key][job.userId] = os.clock()
		local ok, stored = writeOne(job.def, job.userId, job.value)
		if ok and stored then
			settle(job.def, job.userId, stored)
		end
		if pending[key][job.userId] == nil and not Players:GetPlayerByUserId(job.userId) then
			written[key][job.userId], lastWrite[key][job.userId] = nil, nil
		end
	end
end

-- In-server data -------------------------------------------------------------------------------

local function collect(player: Player, rebirths: number, lifetimeCash: number)
	names[player.UserId] = player.Name
	if player:GetAttribute("AdminTested") == true then
		return -- admin test progress (AdminService, DevHook) stays off the season and money boards
	end
	setLive("Seasons", player.UserId, rebirths)
	setLive("Money", player.UserId, math.floor(lifetimeCash))
end

local function collectLive()
	for player, s in PlayerData.all() do
		collect(player, s.data.rebirths, s.data.lifetimeCash)
	end
end

local function onLoaded(player: Player, s: PlayerData.Session)
	collect(player, s.data.rebirths, s.data.lifetimeCash)
	local race = s.data.race
	-- same bounds as submitLap: a damaged save must not reach the global board
	if race.gpBest >= MIN_LAP and race.gpBest <= MAX_LAP and Vehicles.ById[race.gpBestVehicle] and plausibleLap(race.gpBest, race.gpBestVehicle) then
		local value = encodeLap(race.gpBest, race.gpBestVehicle)
		setLive("GPLap", player.UserId, value)
		updateRecord(player.UserId, value)
	end
end

-- Public API -----------------------------------------------------------------------------------

-- A valid GP-circuit lap in a race. Written to the global board when it improves.
function Leaderboards.submitLap(player: Player, seconds: number, vehicleId: string)
	if typeof(player) ~= "Instance" or not player:IsA("Player") then
		return
	end
	if type(seconds) ~= "number" or seconds ~= seconds or seconds < MIN_LAP or seconds > MAX_LAP then
		return
	end
	if type(vehicleId) ~= "string" or not Vehicles.ById[vehicleId] or not plausibleLap(seconds, vehicleId) then
		return
	end
	names[player.UserId] = player.Name
	local value = encodeLap(seconds, vehicleId)
	local cur = live.GPLap[player.UserId]
	if cur and cur <= value then
		return
	end
	setLive("GPLap", player.UserId, value)
	updateRecord(player.UserId, value)
	redraw("GPLap")
end

-- The all-time GP-circuit lap record as far as this server knows (global board + this server).
function Leaderboards.record(): Record?
	local value, userId = recordValue, recordUser
	if value == nil or userId == nil then
		return nil
	end
	local seconds, vid = decodeLap(value)
	return { seconds = seconds, name = displayName(userId), vehicle = vid or "" }
end

function Leaderboards.init()
	openStores()

	PlayerData.Loaded:Connect(onLoaded)
	for player, s in PlayerData.all() do
		onLoaded(player, s)
	end
	Players.PlayerRemoving:Connect(function(player)
		-- PlayerData mirrors these on the player, so they are readable whichever handler runs first
		local rebirths = player:GetAttribute("Rebirths")
		local lifetime = player:GetAttribute("LifetimeCash")
		if type(rebirths) == "number" and type(lifetime) == "number" then
			collect(player, rebirths, lifetime)
		end
	end)

	CollectionService:GetInstanceAddedSignal(TAG):Connect(function(inst)
		task.defer(addBoard, inst)
	end)
	CollectionService:GetInstanceRemovedSignal(TAG):Connect(function(inst)
		boards[inst] = nil
	end)
	for _, inst in CollectionService:GetTagged(TAG) do
		task.defer(addBoard, inst)
	end

	-- live values + redraw
	task.spawn(function()
		while true do
			task.wait(LIVE_TICK)
			collectLive()
			for _, def in STATS do
				if dirty[def.key] then
					redraw(def.key)
				end
			end
		end
	end)

	if not anyStore then
		return
	end

	-- global reads, one store every REFRESH_SECONDS / 3. The lap board goes first: until it is read,
	-- record() only knows this server, and RaceService treats a lap that beats it as a new record.
	local readOrder: { StatDef } = { DEF.GPLap, DEF.Seasons, DEF.Money }
	task.spawn(function()
		local i = 0
		task.wait(3)
		while true do
			i = i % #readOrder + 1
			local def = readOrder[i]
			local list = readTop(def)
			if list then
				resolveNames(list)
				global[def.key] = list
				if def.key == "GPLap" and list[1] then
					updateRecord(list[1].userId, list[1].value)
				end
				dirty[def.key] = true
			end
			task.wait(REFRESH_SECONDS / #readOrder)
		end
	end)

	-- debounced writes
	task.spawn(function()
		while true do
			task.wait(WRITE_TICK)
			local ok, err = pcall(writeTick)
			if not ok then
				warnOnce("tick", "write loop error: " .. tostring(err))
			end
		end
	end)

	-- last chance for pending values on shutdown (debounce ignored, budget still checked)
	game:BindToClose(function()
		collectLive()
		local left = 0
		for _, def in STATS do
			for userId, value in pending[def.key] do
				if written[def.key][userId] ~= value then
					left += 1
					task.spawn(function()
						writeOne(def, userId, value)
						left -= 1
					end)
				end
			end
		end
		local t0 = os.clock()
		while left > 0 and os.clock() - t0 < 10 do
			task.wait(0.1)
		end
	end)
end

return Leaderboards
