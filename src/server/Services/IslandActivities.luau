--!strict
-- Island activities (DESIGN.md "Island activities"): the checkpoint time trials and the Golden
-- Wrenches, server side. The rules are pure (Island/Activities, Config/IslandPlay); this service
-- samples every driver, times runs, checks pickups, pays and saves.
--
-- Time trials. Every Gate.tick (0.1 s) the service reads each player's free-roam car (VehicleService
-- .roamCar, seated, a ground vehicle, not flying). A move through a trial's start gate heading along
-- the road starts a run (the crossing time is interpolated inside the sample); then each gate in
-- order; the finish ends it. A run is void when the driver gets out, the car stops being a Roam car,
-- takes off, or jumps further than any car could between two samples (a reset, a teleport), and
-- after its timeout. A finished run is checked (Activities.check: every gate, the time against the
-- car's top speed, each split against its chord) before it counts. Personal bests are saved in
-- PlayerData island.trials [trial id] = seconds (to the millisecond); a finish pays
-- Rewards.finishSeconds of income times the trial's weight (once per trial every finishCooldown), a
-- new personal best (the first finish too) bestSeconds on top. The global best per trial lives in
-- an OrderedDataStore (Config/IslandPlay.STORE_PREFIX .. id .. STORE_SUFFIX, key user id, value whole
-- milliseconds, smaller better): every call pcall'd and budget-checked, written with UpdateAsync
-- that keeps the better value, read in turn every READ_EVERY seconds, and stored times under the
-- fastest car's floor are ignored. Records go to every client as ("records", { [id] = { time, name } }).
--
-- Golden Wrenches. IslandCollect(id) from the client: a known wrench, not yet found, and one of the
-- player's positions over the last Pickup.history seconds (sampled each tick) within
-- Pickup.serverRadius across and Pickup.serverHeight in height (when the ground there is known)
-- of it. Saved in island.wrenches [id] = true; pays wrenchSeconds of income, the last one allSeconds
-- on top.
--
-- Client messages (ServerEvent IslandPlay, (kind, data)): "start" { trial, t0, gates }, "cp"
-- { trial, gate, split }, "finish" { trial, time, best, previous, cash, record }, "void"
-- { trial, reason }, "records" { [trial] = { time, name } }.
local DataStoreService = game:GetService("DataStoreService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config.IslandPlay)
local Vehicles = require(Shared.Config.Vehicles)
local Activities = require(Shared.Island.Activities)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local VehicleService = require(script.Parent.VehicleService)

-- the ground height for wrenches on terrain (loaded protected: an island module error only drops
-- the height part of the pickup check)
local IslandShape: any = nil
do
	local ok, mod = pcall(function()
		return require(Shared.Island.IslandShape) :: any
	end)
	IslandShape = if ok then mod else nil
end

local IslandActivities = {}

type Sample = { t: number, x: number, y: number, z: number }
type State = {
	hist: { Sample },
	car: Model?,
	last: Sample?,
	run: Activities.Run?,
	deadline: number,
	paidAt: { [string]: number },
	collectAt: number,
}
type Record = { ms: number, userId: number, name: string }

local G = Config.Gate
local P = Config.Pickup
local R = Config.Rewards
local READ_EVERY = 30 -- seconds between store reads (one trial each time, in turn)
local WRITE_DEBOUNCE = 7 -- per key write cooldown
local COLLECT_GAP = 0.25 -- seconds between pickup requests from one player

local states: { [Player]: State } = {}
local records: { [string]: Record } = {}
local stores: { [string]: OrderedDataStore } = {}
local pending: { [string]: { [number]: number } } = {} -- trial -> user -> ms waiting to be written
local lastWrite: { [string]: { [number]: number } } = {}
local warned: { [string]: boolean } = {}

local function warnOnce(key: string, msg: string)
	if not warned[key] then
		warned[key] = true
		warn("[IslandActivities] " .. msg)
	end
end

local function now(): number
	return workspace:GetServerTimeNow()
end

local function send(player: Player, kind: string, data: any)
	Net.event("IslandPlay"):FireClient(player, kind, data)
end

local function notify(player: Player, text: string, kind: string)
	Net.event("Notify"):FireClient(player, text, kind)
end

local function state(player: Player): State
	local s = states[player]
	if not s then
		s = { hist = {}, car = nil, last = nil, run = nil, deadline = 0, paidAt = {}, collectAt = -math.huge }
		states[player] = s
	end
	return s
end

-- the save's island table (PlayerData migrates it; a stand-in keeps a broken one from erroring)
local function island(player: Player): any
	local s = PlayerData.get(player)
	if not s then
		return nil
	end
	local d = s.data :: any
	if type(d.island) ~= "table" then
		d.island = { trials = {}, wrenches = {} }
	end
	if type(d.island.trials) ~= "table" then
		d.island.trials = {}
	end
	if type(d.island.wrenches) ~= "table" then
		d.island.wrenches = {}
	end
	return d.island
end

-- Records -------------------------------------------------------------------------------------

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
local READ_BUDGET = { "GetSortedAsync", "OrderedList" }
local WRITE_BUDGET = { "SetIncrementSortedAsync", "OrderedWrite" }

-- the fastest any ground car could legally do each trial, in whole ms (stored times under it are ignored)
local floorMs: { [string]: number } = {}
local function floorOf(id: string): number
	local f = floorMs[id]
	if f then
		return f
	end
	local geo = Activities.trial(id)
	local fastest = 1
	for _, v in Vehicles.List do
		if not v.flying then
			fastest = math.max(fastest, v.vmax)
		end
	end
	f = if geo then math.floor(Activities.minTime(geo, fastest) * 1000) else 1
	floorMs[id] = f
	return f
end

local function recordsPayload(): { [string]: { time: number, name: string } }
	local out = {}
	for id, r in records do
		out[id] = { time = r.ms / 1000, name = r.name }
	end
	return out
end

local function broadcastRecords()
	Net.event("IslandPlay"):FireAllClients("records", recordsPayload())
end

-- a better time for the trial (this server's own or a store read): true when it changed
local function offerRecord(id: string, ms: number, userId: number, name: string): boolean
	if ms < floorOf(id) then
		return false
	end
	local cur = records[id]
	if cur and cur.ms <= ms then
		return false
	end
	records[id] = { ms = ms, userId = userId, name = name }
	return true
end

local function openStores()
	if game.GameId == 0 then
		warnOnce("unpublished", "place is not published: trial records are kept on this server only")
		return
	end
	for _, t in Config.Trials do
		local ok, store = pcall(function()
			return DataStoreService:GetOrderedDataStore(Config.STORE_PREFIX .. t.id .. Config.STORE_SUFFIX)
		end)
		if ok and store then
			stores[t.id] = store
		else
			warnOnce("open", "trial record stores unavailable: " .. tostring(store))
		end
	end
end

local function readOne(id: string)
	local store = stores[id]
	if not store or budget(READ_BUDGET) < 1 then
		return
	end
	local ok, page = pcall(function()
		return store:GetSortedAsync(true, 5, floorOf(id)):GetCurrentPage()
	end)
	if not ok then
		warnOnce("read", "reading trial records failed: " .. tostring(page))
		return
	end
	for _, item in page :: { any } do
		local userId = tonumber(item.key)
		local value = item.value
		if userId and userId > 0 and type(value) == "number" and value >= floorOf(id) then
			local cur = records[id]
			if not cur or value < cur.ms then
				local name = "Player " .. tostring(userId)
				local p = Players:GetPlayerByUserId(userId)
				if p then
					name = p.Name
				else
					local okName, n = pcall(function()
						return Players:GetNameFromUserIdAsync(userId)
					end)
					if okName and type(n) == "string" then
						name = n
					end
				end
				if offerRecord(id, value, userId, name) then
					broadcastRecords()
				end
			end
			break -- the page is sorted: the first plausible one is the best
		end
	end
end

local function writeOne(id: string, userId: number, ms: number): boolean
	local store = stores[id]
	if not store or budget(WRITE_BUDGET) < 1 then
		return false
	end
	local ok, err = pcall(function()
		store:UpdateAsync(tostring(userId), function(old: any): number?
			if type(old) == "number" and old > 0 and old <= ms then
				return nil -- the store already holds a better time
			end
			return ms
		end)
	end)
	if not ok then
		warnOnce("write", "writing a trial record failed: " .. tostring(err))
	end
	return ok
end

local function writeTick()
	local t = os.clock()
	for id, list in pending do
		for userId, ms in list do
			local lw = lastWrite[id][userId] or -math.huge
			if t - lw >= WRITE_DEBOUNCE then
				lastWrite[id][userId] = t
				if writeOne(id, userId, ms) then
					list[userId] = nil
				end
			end
		end
	end
end

-- Runs ----------------------------------------------------------------------------------------

local function void(player: Player, st: State, reason: string)
	local run = st.run
	if not run then
		return
	end
	st.run = nil
	send(player, "void", { trial = run.geo.trial.id, reason = reason })
end

local function finish(player: Player, st: State, run: Activities.Run, tCross: number)
	st.run = nil
	local trial = run.geo.trial
	local t = tCross - run.t0
	local ok, why = Activities.check(run, t)
	if not ok then
		send(player, "void", { trial = trial.id, reason = why or "The run did not count." })
		return
	end
	local time = math.floor(t * 1000 + 0.5) / 1000
	local data = island(player)
	if not data then
		return
	end
	local previous = data.trials[trial.id]
	local best = type(previous) ~= "number" or time < previous
	local cash = 0
	local nowT = now()
	if best then
		local fs, fm = Activities.finishReward(run.geo)
		local bs, bm = Activities.bestReward(run.geo)
		cash = PlayerData.incomeSeconds(player, fs, fm) + PlayerData.incomeSeconds(player, bs, bm)
		data.trials[trial.id] = time
		st.paidAt[trial.id] = nowT
	elseif nowT - (st.paidAt[trial.id] or -math.huge) >= R.finishCooldown then
		local fs, fm = Activities.finishReward(run.geo)
		cash = PlayerData.incomeSeconds(player, fs, fm)
		st.paidAt[trial.id] = nowT
	end
	cash = math.floor(cash + 0.5)
	if cash > 0 then
		PlayerData.addCash(player, cash)
	end
	if best then
		PlayerData.patch(player, "island")
	end
	local ms = math.floor(time * 1000 + 0.5)
	local record = false
	if best and player.UserId > 0 then
		pending[trial.id] = pending[trial.id] or {}
		lastWrite[trial.id] = lastWrite[trial.id] or {}
		pending[trial.id][player.UserId] = ms
	end
	if offerRecord(trial.id, ms, player.UserId, player.Name) then
		record = true
		broadcastRecords()
	end
	send(player, "finish", {
		trial = trial.id,
		time = time,
		best = best,
		previous = if type(previous) == "number" then previous else nil,
		cash = cash,
		record = record,
	})
	local words = ("%s: %s"):format(trial.name, Format.lapTime(time))
	if record then
		words ..= ", a new island record!"
	elseif best then
		words ..= ", a new personal best!"
	end
	if cash > 0 then
		words ..= " " .. Format.cash(cash)
	end
	notify(player, words, if record or best then "Gold" else "Good")
end

-- the free-roam car the player is driving, if it can run a trial
local function trialCar(player: Player): (Model?, Vehicles.Vehicle?)
	local car = VehicleService.roamCar(player)
	if not car or not VehicleService.occupied(player) then
		return nil, nil
	end
	local v = Vehicles.ById[car:GetAttribute("VehicleId") :: any]
	if not v or v.flying or car:GetAttribute("Flying") == true or car:GetAttribute("Mode") ~= "Roam" then
		return nil, nil
	end
	return car, v
end

local function stepPlayer(player: Player, st: State, t: number)
	-- the character's position for the pickup check (a seated character rides the car)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		local p = root.Position
		table.insert(st.hist, { t = t, x = p.X, y = p.Y, z = p.Z })
	end
	while #st.hist > 0 and t - st.hist[1].t > P.history do
		table.remove(st.hist, 1)
	end

	local car, v = trialCar(player)
	if not car or not v then
		if st.run then
			void(player, st, "The run ended: you left the car.")
		end
		st.car, st.last = nil, nil
		return
	end
	local p = car:GetPivot().Position
	local cur: Sample = { t = t, x = p.X, y = p.Y, z = p.Z }
	local last = st.last
	st.last = cur
	if car ~= st.car or not last then
		if st.run then
			void(player, st, "The run ended: the car changed.")
		end
		st.car = car
		return
	end
	local dx, dy, dz = cur.x - last.x, cur.y - last.y, cur.z - last.z
	if Activities.jumped(math.sqrt(dx * dx + dy * dy + dz * dz), t - last.t, v.vmax) then
		void(player, st, "The run ended: the car was reset.")
		return
	end
	local run = st.run
	if run and t > st.deadline then
		void(player, st, "The run ended: out of time.")
		run = nil
	end
	if run then
		local ev, tc = Activities.step(run, last.x, last.y, last.z, cur.x, cur.y, cur.z, last.t, cur.t)
		if ev == "finish" then
			finish(player, st, run, tc)
			return
		elseif ev == "cp" then
			send(player, "cp", { trial = run.geo.trial.id, gate = run.nextGate - 1, split = tc - run.t0 })
			return
		end
	end
	-- a start gate (the run's own one restarts it)
	for _, geo in Activities.trials() do
		if not run or run.geo == geo then
			local hit, f = Activities.startHit(geo, last.x, last.y, last.z, cur.x, cur.y, cur.z)
			if hit then
				local t0 = last.t + (cur.t - last.t) * f
				st.run = Activities.newRun(geo, v.vmax, t0)
				st.deadline = t0 + Activities.timeout(geo, v.vmax)
				send(player, "start", { trial = geo.trial.id, t0 = t0, gates = #geo.gates })
				return
			end
		end
	end
end

local function tick()
	local t = now()
	for player in PlayerData.all() do
		local ok, err = pcall(stepPlayer, player, state(player), t)
		if not ok then
			warnOnce("step", "trial step failed: " .. tostring(err))
		end
	end
end

-- Wrenches ------------------------------------------------------------------------------------

-- IslandShape.height once the island shape is built (nil before: the pickup check is then across only)
local function heightFn(): ((number, number) -> number)?
	local shape = IslandShape
	if shape and shape.ready() then
		return function(x: number, z: number): number
			return shape.height(x, z)
		end
	end
	return nil
end

local function collect(player: Player, id: any): (boolean, any)
	local st = state(player)
	local t = now()
	if t - st.collectAt < COLLECT_GAP then
		return false, "Too fast."
	end
	st.collectAt = t
	local spot = Activities.wrench(id)
	if not spot then
		return false, "No such wrench."
	end
	local data = island(player)
	if not data then
		return false, "Your data is still loading."
	end
	if data.wrenches[spot.id] == true then
		return false, "You already found this one."
	end
	local wx, wz = Activities.wrenchXZ(spot)
	local _, wy = Activities.wrenchPos(spot, heightFn())
	local near = false
	for _, h in st.hist do
		local d = math.sqrt((h.x - wx) ^ 2 + (h.z - wz) ^ 2)
		if d <= P.serverRadius and (wy == nil or math.abs(h.y - (wy :: number)) <= P.serverHeight) then
			near = true
			break
		end
	end
	if not near then
		return false, "Too far away."
	end
	data.wrenches[spot.id] = true
	local count = 0
	for _, w in Config.Wrenches do
		if data.wrenches[w.id] == true then
			count += 1
		end
	end
	local total = #Config.Wrenches
	local cash = PlayerData.incomeSeconds(player, R.wrenchSeconds, R.wrenchMin)
	if count >= total then
		cash += PlayerData.incomeSeconds(player, R.allSeconds, R.allMin)
	end
	cash = math.floor(cash + 0.5)
	PlayerData.addCash(player, cash)
	PlayerData.patch(player, "island")
	local words = if count >= total
		then ("You found every %s! %s"):format(Config.WRENCH, Format.cash(cash))
		else ("%s found: %d of %d. %s"):format(Config.WRENCH, count, total, Format.cash(cash))
	notify(player, words, "Gold")
	return true, count
end

-- Public ---------------------------------------------------------------------------------------

function IslandActivities.records(): { [string]: { time: number, name: string } }
	return recordsPayload()
end

function IslandActivities.init()
	Activities.trials() -- build the gates now, not on the first sample
	openStores()
	Net.func("IslandCollect").OnServerInvoke = function(player: Player, id: any)
		local ok, a, b = pcall(collect, player, id)
		if not ok then
			warnOnce("collect", "pickup failed: " .. tostring(a))
			return false, "Something went wrong."
		end
		return a, b
	end
	Net.event("Ready").OnServerEvent:Connect(function(player: Player)
		send(player, "records", recordsPayload())
	end)
	Players.PlayerRemoving:Connect(function(player: Player)
		states[player] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(G.tick)
			tick()
		end
	end)
	if next(stores) == nil then
		return
	end
	task.spawn(function()
		local i = 0
		task.wait(5)
		while true do
			i = i % #Config.Trials + 1
			readOne(Config.Trials[i].id)
			task.wait(READ_EVERY)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(2)
			local ok, err = pcall(writeTick)
			if not ok then
				warnOnce("tick", "write loop error: " .. tostring(err))
			end
		end
	end)
	game:BindToClose(function()
		local left = 0
		for id, list in pending do
			for userId, ms in list do
				left += 1
				task.spawn(function()
					writeOne(id, userId, ms)
					left -= 1
				end)
			end
		end
		local t0 = os.clock()
		while left > 0 and os.clock() - t0 < 8 do
			task.wait(0.1)
		end
	end)
end

return IslandActivities
