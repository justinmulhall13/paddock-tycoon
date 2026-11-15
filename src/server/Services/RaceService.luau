--!strict
-- Grand Prix races and practice on the central circuit (spec §10).
--
-- One state machine on workspace attributes: RaceState, RaceAt (server time of lights out),
-- RaceEvent, RaceLaps, RaceId, RaceEntrants and RaceLit (0..5 red lights, -1 = out).
--   Idle -> Open (JoinRace / LeaveRace) -> Grid (cars placed, Hold = true) -> Lights -> Racing
--   -> Finishing (after the first car takes the flag) -> Results -> Idle.
--
-- The server owns all timing and classification. Every car is tracked at 10 Hz along
-- CircuitPath.get() with in-order progress (the Laps approach): a jump along the lap is a cut,
-- which voids the lap for timing and is not credited as distance. AI rivals run their
-- SpeedProfile from a standing start. Standings go to everyone at 4 Hz; the gap is the time
-- behind the leader at the same distance (every car's time is kept at each 50-stud checkpoint).
--
-- Practice (Idle/Open): hot laps from the pit exit, timed the same way, no cash.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Vehicles = require(Shared.Config.Vehicles)
local Catalog = require(Shared.Config.Catalog)
local Teams = require(Shared.Config.Teams)
local Shop = require(Shared.Config.Shop)
local LapTimes = require(Shared.Config.LapTimes)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local CircuitPath = require(Shared.Track.CircuitPath)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local RewardService = require(script.Parent.RewardService)
local VehicleService = require(script.Parent.VehicleService)
local Leaderboards = require(script.Parent.Leaderboards)

local RaceService = {}

local States = Races.States
local TICK = 0.1
local BROADCAST_EVERY = 0.25
local CHECKPOINT = 50 -- studs between gap checkpoints
local LOST_MARGIN = 2.5 -- x track width from the centreline: tracking pauses (the lap is void)
local TRACK_LIMIT = 5 -- studs past the track edge (car centre) that void a lap for timing
local SPEED_SLACK = 1.35 -- most a car can advance per tick, as a multiple of its vmax
local JOIN_COOLDOWN = 0.5
local PRACTICE_COOLDOWN = 3
local GRID_RETRY = 1.5
local AI_REACTION = { 0.18, 0.45 } -- seconds from lights out
local LAUNCH_STEP = 0.05 -- AI standing-start samples
local LAUNCH_SUBSTEP = 0.01
local LAUNCH_MAX = 25
local RESPAWN_REENTER_DELAY = 0.6
local RACE_DAY_MULT = (Shop.ProductByKey.RaceDay and Shop.ProductByKey.RaceDay.amount) or 3

type Tracker = {
	idx: number?, -- last nearest frame
	frame: number, -- in-order progress in frames since the start line (negative behind it)
	distance: number, -- studs since the start line
	lastT: number, -- server time of the last good sample
	speed: number, -- studs/s along the lap (smoothed)
	nextLine: number, -- the next line crossing is at distance nextLine * length
	lapStart: number?, -- server time of the last line crossing (nil before the first)
	valid: boolean, -- the current lap still counts for timing
	vmax: number,
	splits: { number }, -- practice sector splits (cumulative)
	resetAt: any, -- last seen model ResetAt (guard resets void the lap)
	started: boolean, -- has a first sample
}

type Car = {
	id: string,
	player: Player?,
	userId: number?,
	name: string,
	team: string,
	vehicle: string,
	vmax: number,
	slot: number,
	t: Tracker,
	lap: number, -- laps completed
	best: number?,
	last: number?,
	checkpoints: { number }, -- server time at each checkpoint (index k + 1 = distance k * CHECKPOINT)
	cpNext: number,
	finished: boolean,
	time: number?, -- race time incl. penalties
	finishOrder: number,
	penalty: number,
	dnf: boolean,
	left: boolean,
	spawned: boolean,
	gridPos: Vector3?,
	jumped: boolean,
	newRecord: boolean,
	disqualified: boolean,
	-- AI only
	profile: SpeedProfile.Profile?,
	skill: number,
	launch: { number }, -- distance from the grid every LAUNCH_STEP s of the standing start
	launchTime: number,
	joinTime: number, -- profile time where the launch meets the profile
	react: number,
	d0: number, -- grid distance (negative behind the line)
	standing: Races.Standing,
}

type Race = {
	id: number,
	event: Races.Event,
	laps: number,
	state: string,
	cars: { Car },
	byPlayer: { [Player]: Car },
	lightsOut: number?,
	finishBy: number?,
	finishers: number,
	fastest: { id: string, time: number }?,
	standings: Races.Standings,
}

type Hot = { model: Model, vehicle: string, t: Tracker }

local path: TrackPath.Path
local frames: { any }
local frameCount = 0
local spacing = 4
local lapLength = 1
local trackWidth = 44
local sectorDist: { number } = {}

local race: Race? = nil
local practice: { [Player]: Hot } = {}
local entered: { [Player]: boolean } = {}
local enteredCount = 0
local raceId = 0
local slotAt = 0 -- RaceAt of the next scheduled slot
local lastCall: { [Player]: { [string]: number } } = {}
local rng = Random.new()

local function now(): number
	return workspace:GetServerTimeNow()
end

local function throttled(player: Player, key: string, cooldown: number): boolean
	local t = lastCall[player]
	if not t then
		t = {}
		lastCall[player] = t
	end
	local c = os.clock()
	local last = t[key]
	if last and c - last < cooldown then
		return true
	end
	t[key] = c
	return false
end

local function notify(player: Player, text: string, kind: string)
	Net.event("Notify"):FireClient(player, text, kind)
end

local function notifyAll(text: string, kind: string)
	Net.event("Notify"):FireAllClients(text, kind)
end

local function waitUntil(t: number)
	while now() < t do
		task.wait(math.clamp(t - now(), 0.03, 0.25))
	end
end

local function setState(state: string)
	workspace:SetAttribute("RaceState", state)
	local r = race
	if r then
		r.state = state
		r.standings.state = state
	end
end

local function setLit(lit: number)
	workspace:SetAttribute("RaceLit", lit)
	Net.event("RaceLights"):FireAllClients(lit)
end

local function setEntrants(n: number)
	enteredCount = n
	workspace:SetAttribute("RaceEntrants", n)
end

local function vehicleName(id: string): string
	local v = Vehicles.ById[id]
	return if v then v.name else id
end

local function ownsVehicle(player: Player, id: string): boolean
	local s = PlayerData.get(player)
	local v = Vehicles.ById[id]
	if not s or not v then
		return false
	end
	if v.pass then
		return s.passes[v.pass] == true
	end
	return s.data.owned[Catalog.vehicleItemId(id)] == true
end

local function sendHome(player: Player)
	local plot = Plots.of(player)
	local char = player.Character
	if plot and char and char.Parent then
		char:PivotTo(Plots.spawnCFrame(plot))
	end
end

-- Off the entry list (withdrawn, refused, or the race is over).
local function clearEntry(player: Player)
	player:SetAttribute("RaceEntered", nil)
	player:SetAttribute("RaceVehicle", nil)
end

-- ─────────────────────────────── tracking ───────────────────────────────

local function newTracker(vmax: number): Tracker
	return {
		idx = nil,
		frame = 0,
		distance = 0,
		lastT = 0,
		speed = 0,
		nextLine = 0,
		lapStart = nil,
		valid = true,
		vmax = vmax,
		splits = {},
		resetAt = nil,
		started = false,
	}
end

local function along(f: any, pos: Vector3): number
	return math.clamp((pos - f.position):Dot(f.forward), -spacing, spacing)
end

-- Distance of a position from the start line: behind the line (last half of the lap) is negative.
local function lineDistance(pos: Vector3): (number, number)
	local idx = TrackPath.nearest(path, pos, nil)
	local frame = if idx > frameCount / 2 then idx - 1 - frameCount else idx - 1
	return frame * spacing + along(frames[idx], pos), idx
end

local function startTracker(t: Tracker, pos: Vector3, at: number)
	local d, idx = lineDistance(pos)
	t.idx = idx
	t.frame = if idx > frameCount / 2 then idx - 1 - frameCount else idx - 1
	t.distance = d
	t.lastT = at
	t.speed = 0
	t.nextLine = math.floor(d / lapLength) + 1
	t.lapStart = nil
	t.valid = true
	t.started = true
	table.clear(t.splits)
end

-- One 10 Hz sample of a driven car. Returns whether it moved on, with the previous distance/time.
local function advance(t: Tracker, pos: Vector3, at: number): (boolean, number, number)
	local idx, dist = TrackPath.nearest(path, pos, t.idx)
	if dist > trackWidth * LOST_MARGIN then
		t.valid = false -- off in the scenery: the lap is void, progress waits until it rejoins
		return false, t.distance, t.lastT
	end
	local f = frames[idx]
	local rel = pos - f.position
	if math.abs(rel:Dot(f.right)) > trackWidth / 2 + TRACK_LIMIT or CircuitPath.onPitLane(pos) then
		t.valid = false
	end
	local last = t.idx
	t.idx = idx
	local dt = math.max(1e-3, at - t.lastT)
	if last then
		local delta = idx - last
		if delta > frameCount / 2 then
			delta -= frameCount
		elseif delta < -frameCount / 2 then
			delta += frameCount
		end
		local maxAdvance = math.ceil(t.vmax * SPEED_SLACK * dt / spacing) + 4
		if delta > maxAdvance then
			t.valid = false -- a cut or a teleport: no fastest lap, and no free distance
			delta = maxAdvance
		end
		t.frame += delta
	end
	local d0, t0 = t.distance, t.lastT
	local d1 = t.frame * spacing + math.clamp(rel:Dot(f.forward), -spacing, spacing)
	t.distance = d1
	t.lastT = at
	t.speed += ((d1 - d0) / dt - t.speed) * 0.5
	return true, d0, t0
end

local function interp(d0: number, t0: number, d1: number, t1: number, d: number): number
	if d1 - d0 < 1e-6 then
		return t1
	end
	return math.clamp(t0 + (d - d0) / (d1 - d0) * (t1 - t0), t0, t1)
end

-- The fastest believable lap in this car (Races.minLap): race and practice crossings use it.
local function minLap(vehicle: string, vmax: number): number
	return Races.minLap(vehicle, vmax, lapLength)
end

-- Lap times compare at millisecond resolution (the leaderboards store milliseconds).
local function ms(seconds: number): number
	return math.floor(seconds * 1000 + 0.5)
end

local function currentRecord(): { seconds: number, name: string, vehicle: string }?
	local ok, rec = pcall(Leaderboards.record)
	if ok and type(rec) == "table" and type(rec.seconds) == "number" then
		return rec
	end
	return nil
end

-- A valid GP lap by a player (race or practice): leaderboard, personal best, record fanfare.
-- Returns (new all-time record, previous personal best).
local function playerLap(player: Player, seconds: number, vehicle: string): (boolean, number?)
	local rec = currentRecord()
	local isRecord = rec == nil or ms(seconds) < ms(rec.seconds)
	local ok, err = pcall(Leaderboards.submitLap, player, seconds, vehicle)
	if not ok then
		warn("[RaceService] submitLap: " .. tostring(err))
	end
	local prev: number? = nil
	local s = PlayerData.get(player)
	if s then
		local d = s.data.race
		if d.gpBest > 0 then
			prev = d.gpBest
		end
		if d.gpBest <= 0 or ms(seconds) < ms(d.gpBest) then
			d.gpBest = seconds
			d.gpBestVehicle = vehicle
			PlayerData.patch(player, "race")
		end
	end
	if isRecord then
		Net.event("Celebrate"):FireClient(player, "Record", path.track.id)
		notifyAll(("New circuit record: %s, %s in the %s"):format(player.DisplayName, Format.lapTime(seconds), vehicleName(vehicle)), "Gold")
	end
	return isRecord, prev
end

-- ─────────────────────────────── practice ───────────────────────────────

local function practiceCrossing(player: Player, hot: Hot, tc: number)
	local t = hot.t
	local start = t.lapStart
	if start then
		local lapTime = tc - start
		if lapTime >= minLap(hot.vehicle, t.vmax) then -- anything faster is an exploit: ignore it silently
			local valid = t.valid
			local isRecord, prev = false, nil
			if valid then
				isRecord, prev = playerLap(player, lapTime, hot.vehicle)
			else
				local s = PlayerData.get(player)
				prev = if s and s.data.race.gpBest > 0 then s.data.race.gpBest else nil
			end
			local s = PlayerData.get(player)
			local best = if s and s.data.race.gpBest > 0 then s.data.race.gpBest else nil
			Net.event("PracticeLap"):FireClient(player, {
				time = lapTime,
				best = best,
				delta = if prev then lapTime - prev else nil,
				record = isRecord,
				sectors = t.splits,
				valid = valid,
				vehicle = hot.vehicle,
			})
		end
	end
	t.lapStart = tc
	t.valid = true
	table.clear(t.splits)
	player:SetAttribute("LapStart", tc)
end

local function practiceTick(at: number)
	for player, hot in practice do
		local model = VehicleService.active(player)
		if model ~= hot.model or not model or model:GetAttribute("Mode") ~= "Practice" then
			practice[player] = nil
			player:SetAttribute("LapStart", nil)
			continue
		end
		local chassis = model.PrimaryPart
		if not chassis or not VehicleService.occupied(player) then
			continue
		end
		local t = hot.t
		local resetAt = model:GetAttribute("ResetAt")
		if resetAt ~= t.resetAt then
			t.resetAt = resetAt
			t.valid = false
		end
		if not t.started then
			startTracker(t, chassis.Position, at)
			continue
		end
		local moved, d0, t0 = advance(t, chassis.Position, at)
		if not moved then
			continue
		end
		local d1 = t.distance
		local start = t.lapStart
		if start then
			local base = (t.nextLine - 1) * lapLength
			while #t.splits < #sectorDist and d1 - base >= sectorDist[#t.splits + 1] do
				table.insert(t.splits, interp(d0, t0, d1, at, base + sectorDist[#t.splits + 1]) - start)
			end
		end
		while d1 >= t.nextLine * lapLength do
			local tc = interp(d0, t0, d1, at, t.nextLine * lapLength)
			t.nextLine += 1
			practiceCrossing(player, hot, tc)
		end
	end
end

local function stopPractice(player: Player, home: boolean)
	if practice[player] then
		practice[player] = nil
		player:SetAttribute("LapStart", nil)
	end
	local model = VehicleService.active(player)
	if model and model:GetAttribute("Mode") == "Practice" then
		VehicleService.despawn(player)
		if home then
			sendHome(player)
		end
	end
end

-- ─────────────────────────────── race cars ───────────────────────────────

local function newCar(id: string, player: Player?, name: string, team: string, vehicle: string, slot: number): Car
	local vmax = Vehicles.ById[vehicle].vmax
	local standing = {
		id = id,
		userId = if player then player.UserId else nil,
		name = name,
		team = team,
		vehicle = vehicle,
		pos = slot,
		lap = 0,
		distance = 0,
		gap = nil,
		best = nil,
		last = nil,
		finished = false,
		time = nil,
		penalty = 0,
		dnf = false,
	}
	return {
		id = id,
		player = player,
		userId = if player then player.UserId else nil,
		name = name,
		team = team,
		vehicle = vehicle,
		vmax = vmax,
		slot = slot,
		t = newTracker(vmax),
		lap = 0,
		best = nil,
		last = nil,
		checkpoints = {},
		cpNext = 0,
		finished = false,
		time = nil,
		finishOrder = 0,
		penalty = 0,
		dnf = false,
		left = false,
		spawned = player == nil,
		gridPos = nil,
		jumped = false,
		newRecord = false,
		disqualified = false,
		profile = nil,
		skill = 1,
		launch = {},
		launchTime = 0,
		joinTime = 0,
		react = 0,
		d0 = 0,
		standing = (standing :: any) :: Races.Standing,
	}
end

local function retire(car: Car, why: string?)
	if car.dnf or car.finished then
		return
	end
	car.dnf = true
	local p = car.player
	if p and p.Parent then
		p:SetAttribute("LapStart", nil)
		notify(p, why or "You retired from the race", "Bad")
	end
end

-- The driver's race is over (flag taken, or classified at the end): leaving the car now is not a
-- retirement, so VehicleService skips its "get back in" warning.
local function markDone(car: Car)
	local p = car.player
	local model = if p and p.Parent then VehicleService.active(p) else nil
	if model and model:GetAttribute("Mode") == "Race" then
		model:SetAttribute("RaceDone", true)
	end
end

local function finish(r: Race, car: Car, tc: number)
	car.finished = true
	car.time = tc - (r.lightsOut or tc) + car.penalty
	r.finishers += 1
	car.finishOrder = r.finishers
	local p = car.player
	if p and p.Parent then
		p:SetAttribute("LapStart", nil)
		markDone(car)
	end
	if r.state == States.Racing then
		r.finishBy = now() + Races.FINISH_GRACE
		setState(States.Finishing)
		notifyAll(("Chequered flag: %s crosses the line first"):format(car.name), "Gold")
	end
end

local function raceCrossing(r: Race, car: Car, tc: number)
	local t = car.t
	local start = t.lapStart
	if not start then
		t.lapStart = tc -- fallback only: lightsOut normally starts lap 1 for every car
		t.valid = true
		return
	end
	local lapTime = tc - start
	local floor = minLap(car.vehicle, car.vmax)
	if car.player and lapTime < floor then
		-- no real lap is this fast (a client moving its car): it doesn't count, the car is out and
		-- it forfeits everything it earned in this race, the fastest lap included
		retire(car, "Disqualified: that lap was impossibly fast")
		car.disqualified = true
		car.newRecord = false
		local fastest = r.fastest
		if fastest and fastest.id == car.id then
			local best: { id: string, time: number }? = nil
			for _, other in r.cars do
				local b = other.best
				if not other.disqualified and b and (best == nil or b < best.time) then
					best = { id = other.id, time = b }
				end
			end
			r.fastest = best
		end
		return
	end
	car.lap += 1
	car.last = lapTime
	if t.valid and lapTime >= floor then
		local best = car.best
		if best == nil or lapTime < best then
			car.best = lapTime
		end
		local fastest = r.fastest
		if fastest == nil then
			r.fastest = { id = car.id, time = lapTime }
		elseif lapTime < fastest.time then
			fastest.id = car.id
			fastest.time = lapTime
		end
		local p = car.player
		if p and p.Parent then
			local isRecord = playerLap(p, lapTime, car.vehicle)
			if isRecord then
				car.newRecord = true
			end
		end
	end
	t.lapStart = tc
	t.valid = true
	local p = car.player
	if p and p.Parent then
		p:SetAttribute("LapStart", tc)
	end
	if r.state == States.Finishing or car.lap >= r.laps then
		finish(r, car, tc)
	end
end

-- Checkpoint times and line crossings between two samples of a race car.
local function raceProgress(r: Race, car: Car, d0: number, t0: number, at: number)
	local d1 = car.t.distance
	while car.cpNext * CHECKPOINT <= d1 do
		car.checkpoints[car.cpNext + 1] = interp(d0, t0, d1, at, car.cpNext * CHECKPOINT)
		car.cpNext += 1
	end
	local t = car.t
	while not car.finished and not car.dnf and d1 >= t.nextLine * lapLength do
		local tc = interp(d0, t0, d1, at, t.nextLine * lapLength)
		t.nextLine += 1
		raceCrossing(r, car, tc)
	end
end

local function trackPlayer(r: Race, car: Car, at: number)
	local p = car.player
	if not p or car.dnf or car.finished then
		return
	end
	if not p.Parent then
		car.left = true
		retire(car, nil)
		return
	end
	local model = VehicleService.active(p)
	if not model or model:GetAttribute("Mode") ~= "Race" then
		retire(car, "You retired from the race")
		return
	end
	local chassis = model.PrimaryPart
	if not chassis or not VehicleService.occupied(p) then
		car.t.valid = false -- out of the car: the lap can't count
		return
	end
	local t = car.t
	local resetAt = model:GetAttribute("ResetAt")
	if resetAt ~= t.resetAt then
		t.resetAt = resetAt
		t.valid = false
	end
	local moved, d0, t0 = advance(t, chassis.Position, at)
	if moved then
		raceProgress(r, car, d0, t0, at)
	end
end

-- AI distance: a standing start (accelerating with the envelope) that merges into the profile.
local function aiDistance(r: Race, car: Car, at: number): number
	local profile = car.profile
	local el = at - (r.lightsOut or at) - car.react
	if not profile or el <= 0 then
		return car.d0
	end
	if el < car.launchTime then
		local f = el / LAUNCH_STEP
		local i = math.floor(f)
		local a = car.launch[i + 1] or 0
		local b = car.launch[i + 2] or a
		return car.d0 + a + (b - a) * (f - i)
	end
	return SpeedProfile.distanceAt(profile, car.joinTime + (el - car.launchTime))
end

-- The inverse of aiDistance: when an AI car reaches total distance `d` (nil without a profile).
local function aiTimeAt(r: Race, car: Car, d: number): number?
	local profile = car.profile
	local lo = r.lightsOut
	if not profile or not lo then
		return nil
	end
	local rel = d - car.d0
	local launch = car.launch
	local el
	if rel <= 0 then
		el = 0
	elseif rel < (launch[#launch] or 0) then
		el = car.launchTime
		for i = 1, #launch - 1 do
			local a, b = launch[i], launch[i + 1]
			if rel < b then
				el = (i - 1 + (if b > a then (rel - a) / (b - a) else 0)) * LAUNCH_STEP
				break
			end
		end
	else
		el = car.launchTime + SpeedProfile.timeAt(profile, d) - car.joinTime
	end
	return lo + car.react + el
end

local function trackAI(r: Race, car: Car, at: number)
	if car.finished then
		return
	end
	local t = car.t
	local d0, t0 = t.distance, t.lastT
	local d1 = aiDistance(r, car, at)
	t.distance = d1
	t.lastT = at
	t.speed = (d1 - d0) / math.max(1e-3, at - t0)
	raceProgress(r, car, d0, t0, at)
end

local function prepareAI(car: Car)
	local profile = SpeedProfile.build(path, car.vehicle, car.skill)
	car.profile = profile
	car.react = rng:NextNumber(AI_REACTION[1], AI_REACTION[2])
	local samples = { 0 }
	local v, d, el = 0, 0, 0
	local per = math.max(1, math.floor(LAUNCH_STEP / LAUNCH_SUBSTEP + 0.5))
	while el < LAUNCH_MAX do
		for _ = 1, per do
			local a = VehicleSpecs.envelope(car.vehicle, v)
			v += math.max(0, a) * car.skill * LAUNCH_SUBSTEP
			d += v * LAUNCH_SUBSTEP
		end
		el += LAUNCH_STEP
		table.insert(samples, d)
		if v >= SpeedProfile.speedAt(profile, car.d0 + d) then
			break
		end
	end
	car.launch = samples
	car.launchTime = el
	car.joinTime = SpeedProfile.timeAt(profile, car.d0 + d)
end

-- ─────────────────────────────── standings ───────────────────────────────

local function classDistance(car: Car): number
	return if car.finished then car.lap * lapLength else car.t.distance
end

local function ahead(a: Car, b: Car): boolean
	if a.dnf ~= b.dnf then
		return not a.dnf
	end
	if a.finished and b.finished and a.lap == b.lap then
		local ta, tb = a.time or math.huge, b.time or math.huge
		if ta ~= tb then
			return ta < tb
		end
		return a.finishOrder < b.finishOrder
	end
	local da, db = classDistance(a), classDistance(b)
	if da ~= db then
		return da > db
	end
	if a.finished ~= b.finished then
		return a.finished
	end
	return a.slot < b.slot
end

local function refreshStandings(r: Race)
	local running = r.state == States.Racing or r.state == States.Finishing or r.state == States.Results
	if running then
		table.sort(r.cars, ahead)
	end
	local leader = r.cars[1]
	local cars = r.standings.cars
	table.clear(cars)
	for i, car in r.cars do
		local st = car.standing
		st.pos = if running then i else car.slot
		st.lap = car.lap
		st.distance = classDistance(car)
		st.best = car.best
		st.last = car.last
		st.finished = car.finished
		st.time = car.time
		st.penalty = car.penalty
		local flags: any = st
		flags.dnf = car.dnf
		local gap: number? = nil
		if running and i > 1 and leader and not car.dnf then
			if car.finished and leader.finished and car.lap == leader.lap and car.time and leader.time then
				gap = (car.time :: number) - (leader.time :: number)
			else
				local k = math.floor(classDistance(car) / CHECKPOINT)
				local mine = if k >= 0 then car.checkpoints[k + 1] else nil
				local theirs = if k >= 0 then leader.checkpoints[k + 1] else nil
				if mine and theirs then
					gap = math.max(0, mine - theirs)
				else
					gap = math.max(0, classDistance(leader) - classDistance(car)) / math.max(10, leader.t.speed)
				end
			end
		end
		st.gap = gap
		table.insert(cars, st)
	end
	local s = r.standings
	s.state = r.state
	s.startedAt = r.lightsOut
	s.fastest = r.fastest
	if leader and r.lightsOut then
		s.leaderLap = if leader.finished then r.laps else math.min(r.laps, leader.lap + 1)
	else
		s.leaderLap = 0
	end
end

local function broadcast(r: Race)
	refreshStandings(r)
	Net.event("RaceUpdate"):FireAllClients(r.standings)
end

local function playerRunning(r: Race): boolean
	for _, car in r.cars do
		local p = car.player
		if p and p.Parent and not car.dnf and not car.finished then
			return true
		end
	end
	return false
end

local function allDone(r: Race): boolean
	for _, car in r.cars do
		if not car.dnf and not car.finished then
			return false
		end
	end
	return true
end

-- The race closes as soon as no player is still running. AI cars on track take the flag at the
-- moment their (deterministic) run would cross the line, if that falls inside the grace period,
-- so the results show them finished rather than frozen a few seconds short.
local function projectAI(r: Race)
	local by = r.finishBy
	if r.state ~= States.Finishing or not by then
		return
	end
	for _, car in r.cars do
		if not car.player and not car.finished and not car.dnf and car.t.lapStart then
			local tc = aiTimeAt(r, car, car.t.nextLine * lapLength)
			if tc and tc <= by then
				trackAI(r, car, tc + 1e-3)
			end
		end
	end
end

local function raceTick(r: Race, at: number)
	-- Hold is only enforced by the driver's client, so the server measures from the spot each car
	-- was placed on (spawnRacer), through the whole grid wait and the lights
	if r.state == States.Grid or r.state == States.Lights then
		for _, car in r.cars do
			local p = car.player
			local gp = car.gridPos
			if p and gp and not car.jumped and not car.dnf then
				local model = VehicleService.active(p)
				local chassis = model and model.PrimaryPart
				if chassis then
					local d = chassis.Position - gp
					if Vector3.new(d.X, 0, d.Z).Magnitude > Races.JUMP_START_DISTANCE then
						car.jumped = true
						car.penalty += Races.JUMP_START_PENALTY
						notify(p, ("Jump start: %d second penalty"):format(Races.JUMP_START_PENALTY), "Bad")
					end
				end
			end
		end
	elseif r.state == States.Racing or r.state == States.Finishing then
		for _, car in r.cars do
			if car.player then
				trackPlayer(r, car, at)
			else
				trackAI(r, car, at)
			end
		end
	end
end

-- ─────────────────────────────── race flow ───────────────────────────────

-- How close a player drives to the ideal lap: the ideal lap of the car their circuit best was
-- set in over that best. Entrants with no best get the beginner default.
local function driverSkill(player: Player): number
	local s = PlayerData.get(player)
	local race = s and s.data.race
	if race and race.gpBest > 0 then
		local ideal = LapTimes.GP[race.gpBestVehicle]
		if type(ideal) == "number" then
			return math.clamp(ideal / race.gpBest, Races.AI_SKILL[1], Races.AI_SKILL[2])
		end
	end
	return Races.AI_SKILL_DEFAULT
end

local function pickEvent(): Races.Event
	-- Studio play tests can force the event with the workspace attribute DevRaceEvent (an event key)
	local forced = if RunService:IsStudio() then workspace:GetAttribute("DevRaceEvent") else nil
	if type(forced) == "string" then
		for _, e in Races.Events do
			if e.key == forced then
				return e
			end
		end
	end
	local total = 0
	for _, e in Races.Events do
		total += e.weight
	end
	local x = rng:NextNumber(0, total)
	for _, e in Races.Events do
		x -= e.weight
		if x <= 0 then
			return e
		end
	end
	return Races.Events[#Races.Events]
end

local function shuffled<T>(list: { T }): { T }
	local out = table.clone(list)
	for i = #out, 2, -1 do
		local j = rng:NextInteger(1, i)
		out[i], out[j] = out[j], out[i]
	end
	return out
end

-- Ground vehicles in ladder order (AI cars are drawn from the entrants' cars and their neighbours).
local function ladder(): { Vehicles.Vehicle }
	local list = {}
	for _, v in Vehicles.List do
		if not v.flying then
			table.insert(list, v)
		end
	end
	table.sort(list, function(a, b)
		return a.order < b.order
	end)
	return list
end

local function spawnRacer(car: Car): boolean
	local p = car.player
	if not p or not p.Parent or car.spawned then
		return car.spawned
	end
	local ok, model = pcall(VehicleService.spawnAt, p, car.vehicle, CircuitPath.gridSlot(car.slot), "Race")
	if ok and model then
		car.spawned = true
		local chassis = model.PrimaryPart
		car.gridPos = if chassis then chassis.Position else nil -- jump-start reference
		return true
	end
	return false
end

local function buildGrid(id: number, event: Races.Event): Race?
	type Entry = { player: Player, vehicle: string, vmax: number, tie: number }
	local list: { Entry } = {}
	for p in entered do
		if p.Parent and PlayerData.get(p) then
			local vid = VehicleService.fastestGround(p)
			if vid then
				table.insert(list, { player = p, vehicle = vid, vmax = Vehicles.ById[vid].vmax, tie = rng:NextNumber() })
			else
				clearEntry(p)
				notify(p, "You need a car or a bike to race", "Bad")
			end
		end
	end
	if #list == 0 then
		return nil -- no race this slot: practice carries on
	end
	-- practice ends for everyone; non-entrants leave the circuit
	for p in practice do
		if not entered[p] then
			stopPractice(p, true)
		end
	end
	table.clear(practice)
	for p in entered do
		p:SetAttribute("LapStart", nil)
	end
	-- slow cars start at the front
	table.sort(list, function(a, b)
		if a.vmax ~= b.vmax then
			return a.vmax < b.vmax
		end
		return a.tie < b.tie
	end)
	while #list > Races.MAX_GRID do
		local e = table.remove(list) :: Entry
		clearEntry(e.player)
		notify(e.player, "The grid was full this time", "Info")
	end
	local r: Race = {
		id = id,
		event = event,
		laps = event.laps,
		state = States.Grid,
		cars = {},
		byPlayer = {},
		lightsOut = nil,
		finishBy = nil,
		finishers = 0,
		fastest = nil,
		standings = {
			raceId = id,
			event = event.key,
			laps = event.laps,
			state = States.Grid,
			startedAt = nil,
			leaderLap = 0,
			fastest = nil,
			cars = {},
		},
	}
	local usedTeams: { [string]: boolean } = {}
	for i, e in list do
		local plot = Plots.of(e.player)
		local team = if plot then plot.team.id else Teams.List[1].id
		usedTeams[team] = true
		local car = newCar("p" .. e.player.UserId, e.player, e.player.DisplayName, team, e.vehicle, i)
		table.insert(r.cars, car)
		r.byPlayer[e.player] = car
		e.player:SetAttribute("RaceVehicle", e.vehicle)
	end
	-- AI rivals fill small grids, in rival team colours, on cars near the entrants'
	local aiCount = math.clamp(Races.AI_FILL_TO - #list, 0, Races.MAX_GRID - #list)
	if aiCount > 0 then
		local names = shuffled(Races.AI_NAMES)
		local rivals = {}
		for _, t in Teams.List do
			if not usedTeams[t.id] then
				table.insert(rivals, t.id)
			end
		end
		if #rivals == 0 then
			for _, t in Teams.List do
				table.insert(rivals, t.id)
			end
		end
		rivals = shuffled(rivals)
		local lad = ladder()
		local rungOf: { [string]: number } = {}
		for i, v in lad do
			rungOf[v.id] = i
		end
		type AI = { name: string, team: string, vehicle: string, vmax: number, tie: number }
		local ais: { AI } = {}
		for k = 1, aiCount do
			local base = list[rng:NextInteger(1, #list)].vehicle
			local rung = math.clamp((rungOf[base] or 1) + rng:NextInteger(-1, 1), 1, #lad)
			local v = lad[rung]
			table.insert(ais, {
				name = names[((k - 1) % #names) + 1],
				team = rivals[((k - 1) % #rivals) + 1],
				vehicle = v.id,
				vmax = v.vmax,
				tie = rng:NextNumber(),
			})
		end
		table.sort(ais, function(a, b)
			if a.vmax ~= b.vmax then
				return a.vmax < b.vmax
			end
			return a.tie < b.tie
		end)
		-- the field centres on the median entrant's own pace (see Races.AI_SKILL_SPREAD)
		local skills = {}
		for _, e in list do
			table.insert(skills, driverSkill(e.player))
		end
		table.sort(skills)
		local mid = skills[math.ceil(#skills / 2)] or Races.AI_SKILL_DEFAULT
		local lo = math.clamp(mid + Races.AI_SKILL_SPREAD[1], Races.AI_SKILL[1], Races.AI_SKILL[2])
		local hi = math.clamp(mid + Races.AI_SKILL_SPREAD[2], lo, Races.AI_SKILL[2])
		for k, a in ais do
			local slot = #list + k
			local car = newCar("ai" .. k, nil, a.name, a.team, a.vehicle, slot)
			car.skill = math.floor(rng:NextNumber(lo, hi) / 0.005 + 0.5) * 0.005
			car.d0 = lineDistance(CircuitPath.gridSlot(slot).Position)
			car.t.distance = car.d0
			table.insert(r.cars, car)
		end
	end
	for _, car in r.cars do
		car.checkpoints = table.create(math.ceil(r.laps * lapLength / CHECKPOINT) + 8)
		if not car.player then
			local ok, err = pcall(prepareAI, car)
			if not ok then
				warn("[RaceService] AI profile: " .. tostring(err))
			end
		end
	end
	return r
end

local function lightsOut(r: Race)
	local at = now()
	r.lightsOut = at
	workspace:SetAttribute("RaceAt", at)
	setLit(-1)
	for _, car in r.cars do
		local p = car.player
		if p then
			local model = if p.Parent then VehicleService.active(p) else nil
			local chassis = model and model.PrimaryPart
			if not model or not chassis or model:GetAttribute("Mode") ~= "Race" then
				car.left = p.Parent == nil
				retire(car, "You missed the start")
				continue
			end
			model:SetAttribute("Hold", false)
			-- from where the server placed the car, not where the client has it now: a car moved
			-- off the grid early shows as a jump on the first sample (lap void, no free distance)
			startTracker(car.t, car.gridPos or CircuitPath.gridSlot(car.slot).Position, at)
			-- lap 1 is timed from lights out (the run-up from the grid is part of it, as the
			-- RaceHud lap clock shows it): the line just ahead of the grid is not a lap start
			car.t.lapStart = at
			car.t.nextLine = math.max(1, car.t.nextLine)
			car.cpNext = math.max(0, math.floor(car.t.distance / CHECKPOINT) + 1)
			p:SetAttribute("LapStart", car.t.lapStart)
			local s = PlayerData.get(p)
			if s then
				s.data.race.started += 1
				PlayerData.patch(p, "race")
				task.defer(RewardService.check, p)
			end
		else
			local t = car.t
			t.distance = car.d0
			t.lastT = at
			t.nextLine = math.max(1, math.floor(car.d0 / lapLength) + 1)
			t.lapStart = at
			t.started = true
			car.cpNext = math.max(0, math.floor(car.d0 / CHECKPOINT) + 1)
		end
	end
	setState(States.Racing)
end

-- Took the flag, or still running at the end (grace or MAX_DURATION over) with at least half the
-- distance done: classified at its position. Slow grids (bikes) can't finish a long event inside
-- MAX_DURATION, so without this nobody would ever earn a position prize there. Retired cars and
-- cars that barely moved (AFK on the grid) don't qualify. Payout and the results card share it.
local function isClassified(r: Race, car: Car): boolean
	return car.finished or (not car.dnf and car.lap >= math.max(1, math.ceil(r.laps / 2)))
end

local function payout(r: Race, car: Car, pos: number, fastestLap: boolean): number
	local p = car.player
	if not p or not p.Parent then
		return 0
	end
	local s = PlayerData.get(p)
	if not s or car.disqualified then
		return 0
	end
	local e = r.event
	local seconds, floor = 0, 0
	local classified = isClassified(r, car)
	if classified then
		seconds = Races.PRIZE_SECONDS[pos] or Races.PRIZE_FINISHER.seconds
		floor = Races.PRIZE_FLOOR[pos] or Races.PRIZE_FINISHER.floor
	elseif car.lap >= 1 then
		seconds, floor = Races.PRIZE_DNF.seconds, Races.PRIZE_DNF.floor
	end
	local cash = 0
	if seconds > 0 then
		cash = PlayerData.incomeSeconds(p, seconds * e.prizeMult, floor * e.prizeMult)
		if s.passes.PitWall then
			cash *= Shop.PIT_WALL_PRIZE_MULT
		end
		if s.data.raceBoosts > 0 then
			s.data.raceBoosts -= 1
			cash *= RACE_DAY_MULT
			PlayerData.patch(p, "raceBoosts")
			notify(p, "Race Day bonus: prize tripled", "Gold")
		end
	end
	if fastestLap then
		cash += PlayerData.incomeSeconds(p, Races.FASTEST_LAP_BONUS.seconds, Races.FASTEST_LAP_BONUS.floor)
	end
	if car.newRecord then
		cash += PlayerData.incomeSeconds(p, Races.RECORD_BONUS.seconds, Races.RECORD_BONUS.floor)
	end
	cash = math.floor(cash + 0.5)
	if cash > 0 then
		PlayerData.addCash(p, cash)
	end
	local d = s.data.race
	if car.finished then
		d.finishes += 1
		if pos == 1 then
			d.wins += 1
		end
		if pos <= 3 then
			d.podiums += 1
		end
	end
	PlayerData.patch(p, "race")
	if car.finished and pos == 1 then
		Net.event("Celebrate"):FireClient(p, "RaceWin", e.key)
	elseif car.finished and pos <= 3 then
		Net.event("Celebrate"):FireClient(p, "Podium", e.key)
	end
	local headline = if car.finished then ("P%d in the %s"):format(pos, e.name) elseif car.dnf then "Retired from the " .. e.name elseif classified then ("Classified P%d in the %s"):format(pos, e.name) else "Not classified in the " .. e.name
	notify(p, if cash > 0 then ("%s: +%s"):format(headline, Format.cash(cash)) else headline, if car.finished and pos <= 3 then "Gold" else "Info")
	RewardService.check(p)
	return cash
end

local function results(r: Race)
	setState(States.Results)
	refreshStandings(r)
	Net.event("RaceUpdate"):FireAllClients(r.standings)
	local fastest = r.fastest
	local awards: { Races.Award } = {}
	for pos, car in r.cars do
		local fastestLap = fastest ~= nil and fastest.id == car.id
		if car.player then
			markDone(car)
		end
		local cash = 0
		local ok, res = pcall(payout, r, car, pos, fastestLap)
		if ok then
			cash = res
		else
			warn("[RaceService] payout: " .. tostring(res))
		end
		table.insert(awards, {
			id = car.id,
			userId = car.userId,
			name = car.name,
			pos = pos,
			cash = cash,
			finished = car.finished,
			dnf = car.dnf,
			classified = isClassified(r, car),
			time = car.time,
			best = car.best,
			fastestLap = fastestLap,
			newRecord = car.newRecord,
		})
	end
	local result: Races.Result = { raceId = r.id, event = r.event.key, laps = r.laps, awards = awards }
	-- last winner for late joiners (big screens, race chip)
	local winner = r.cars[1]
	if winner then
		workspace:SetAttribute("RaceWinner", winner.name)
		workspace:SetAttribute("RaceWinnerCar", winner.vehicle)
	end
	Net.event("RaceResult"):FireAllClients(result)
end

-- On foot (not seated anywhere) inside the circuit zone.
local function onFootAtCircuit(player: Player): boolean
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	return hum ~= nil and root ~= nil and hum.SeatPart == nil and CircuitPath.contains(root.Position, 8)
end

-- Race over (or aborted): clear the race cars and send the entrants still at the circuit home.
-- Retired drivers who already went back to their plot (maybe driving there) are left alone.
local function cleanup(r: Race?)
	if r then
		for _, car in r.cars do
			local p = car.player
			if p and p.Parent then
				local model = VehicleService.active(p)
				local inRaceCar = model ~= nil and model:GetAttribute("Mode") == "Race"
				if inRaceCar then
					VehicleService.despawn(p)
				end
				if inRaceCar or onFootAtCircuit(p) then
					sendHome(p)
				end
				clearEntry(p)
				p:SetAttribute("LapStart", nil)
			end
		end
	end
	for p in entered do
		if p.Parent then
			clearEntry(p)
		end
	end
	table.clear(entered)
	setEntrants(0)
	race = nil
	setLit(0)
end

local function runCycle()
	local event = pickEvent()
	raceId += 1
	local id = raceId
	local lightsSeq = 5 * Races.LIGHT_INTERVAL
	local lead = lightsSeq + Races.GRID_SECONDS + Races.OPEN_SECONDS
	while slotAt - lead < now() do
		slotAt += Races.INTERVAL
	end
	local raceAt = slotAt
	slotAt += Races.INTERVAL
	local gridAt = raceAt - lightsSeq - Races.GRID_SECONDS
	local openAt = gridAt - Races.OPEN_SECONDS

	workspace:SetAttribute("RaceId", id)
	workspace:SetAttribute("RaceEvent", event.key)
	workspace:SetAttribute("RaceLaps", event.laps)
	workspace:SetAttribute("RaceAt", raceAt)
	workspace:SetAttribute("RaceLit", 0)
	setEntrants(0)
	setState(States.Idle)
	waitUntil(openAt)

	table.clear(entered)
	setEntrants(0)
	setState(States.Open)
	notifyAll(("Registration is open for the %s (%d laps)"):format(event.name, event.laps), "Info")
	waitUntil(gridAt)

	local r = buildGrid(id, event)
	if not r then
		notifyAll(("No entries for the %s. Next race in %s"):format(event.name, Format.duration(slotAt - now())), "Info")
		cleanup(nil)
		return
	end
	race = r
	local players = 0
	for _, car in r.cars do
		if car.player then
			players += 1
		end
	end
	setEntrants(players)
	setState(States.Grid)
	setLit(0)
	-- place everyone, retrying anyone not ready (respawning, mid-sit) until the lights
	local lightsAt = gridAt + Races.GRID_SECONDS
	while true do
		for _, car in r.cars do
			if car.player and not car.spawned then
				spawnRacer(car)
			end
		end
		if now() >= lightsAt - GRID_RETRY then
			break
		end
		task.wait(GRID_RETRY)
	end
	waitUntil(lightsAt)

	-- anyone still without a car does not start
	for i = #r.cars, 1, -1 do
		local car = r.cars[i]
		local p = car.player
		if p and (not car.spawned or not p.Parent or VehicleService.active(p) == nil) then
			table.remove(r.cars, i)
			r.byPlayer[p] = nil
			if p.Parent then
				stopPractice(p, true) -- a practice car left from before the grid has to go too
				clearEntry(p)
				notify(p, "You couldn't make the grid this time", "Bad")
			end
		end
	end
	if not playerRunning(r) then
		cleanup(r)
		return
	end

	setState(States.Lights)
	for _, car in r.cars do
		local p = car.player
		if p and not car.gridPos then
			local model = VehicleService.active(p)
			local chassis = model and model.PrimaryPart
			car.gridPos = if chassis then chassis.Position else nil
		end
	end
	local t0 = now()
	for k = 1, 5 do
		waitUntil(t0 + k * Races.LIGHT_INTERVAL)
		setLit(k)
	end
	local hold = rng:NextNumber(Races.LIGHTS_OUT_DELAY[1], Races.LIGHTS_OUT_DELAY[2])
	waitUntil(t0 + lightsSeq + hold)
	lightsOut(r)

	local started = r.lightsOut or now()
	while true do
		task.wait(TICK)
		local at = now()
		if r.state == States.Finishing and (at >= (r.finishBy or at) or allDone(r)) then
			break
		end
		if at >= started + Races.MAX_DURATION or not playerRunning(r) then
			break
		end
	end
	projectAI(r)
	results(r)
	task.wait(Races.RESULTS_SECONDS)
	cleanup(r)
end

-- ─────────────────────────────── remotes ───────────────────────────────

local function joinRace(player: Player): (boolean, string?)
	if throttled(player, "join", JOIN_COOLDOWN) then
		return false, "One moment"
	end
	if workspace:GetAttribute("RaceState") ~= States.Open then
		return false, "Registration isn't open right now"
	end
	if not PlayerData.get(player) then
		return false, "Still loading"
	end
	if entered[player] then
		return true, "You're already on the entry list"
	end
	local vid = VehicleService.fastestGround(player)
	if not vid then
		return false, "You need a car or a bike to race. Buy one at your HQ!"
	end
	if enteredCount >= Races.MAX_GRID then
		return false, "The grid is full"
	end
	entered[player] = true
	setEntrants(enteredCount + 1)
	player:SetAttribute("RaceEntered", workspace:GetAttribute("RaceId"))
	player:SetAttribute("RaceVehicle", vid)
	return true, ("You're in! You'll race the %s"):format(vehicleName(vid))
end

local function leaveRace(player: Player): (boolean, string?)
	if throttled(player, "join", JOIN_COOLDOWN) then
		return false, "One moment"
	end
	if not entered[player] then
		return false, "You're not entered"
	end
	if workspace:GetAttribute("RaceState") ~= States.Open then
		return false, "The race has started"
	end
	entered[player] = nil
	setEntrants(math.max(0, enteredCount - 1))
	clearEntry(player)
	return true, "You've withdrawn from the race"
end

local function startPractice(player: Player, vehicleId: any): (boolean, string?)
	if vehicleId ~= nil and type(vehicleId) ~= "string" then
		return false, "Bad vehicle"
	end
	if throttled(player, "practice", PRACTICE_COOLDOWN) then
		return false, "One moment"
	end
	local state = workspace:GetAttribute("RaceState")
	if state ~= States.Idle and state ~= States.Open then
		return false, "Practice reopens after the race"
	end
	if not PlayerData.get(player) then
		return false, "Still loading"
	end
	local id = if vehicleId then vehicleId :: string else VehicleService.fastestGround(player)
	if not id then
		return false, "You need a car or a bike to practise. Buy one at your HQ!"
	end
	local v = Vehicles.ById[id]
	if not v then
		return false, "Bad vehicle"
	end
	if not ownsVehicle(player, id) then
		return false, "You don't own the " .. v.name
	end
	local model = VehicleService.spawnAt(player, id, CircuitPath.pitExit(), "Practice")
	if not model then
		return false, "Couldn't start practice. Try again in a moment"
	end
	-- the spawn yields (streaming in the pit exit), and the grid may have formed meanwhile
	local after = workspace:GetAttribute("RaceState")
	if after ~= States.Idle and after ~= States.Open then
		local r = race
		-- an entrant's grid car is still being placed (spawnRacer retries): only send others home
		stopPractice(player, not (r and r.byPlayer[player]))
		return false, "Practice reopens after the race"
	end
	practice[player] = { model = model, vehicle = id, t = newTracker(v.vmax) }
	player:SetAttribute("LapStart", nil)
	return true, "Practice: set your fastest lap"
end

-- ─────────────────────────────── init ───────────────────────────────

function RaceService.inRace(player: Player): boolean
	local r = race
	local car = r and r.byPlayer[player]
	return car ~= nil and not car.dnf
end

function RaceService.init()
	path = CircuitPath.get()
	frames = path.frames
	frameCount = #frames
	spacing = path.spacing
	lapLength = path.length
	trackWidth = path.track.width
	table.clear(sectorDist)
	local sectors = (path :: any).sectorIndex
	if type(sectors) == "table" and #sectors > 0 then
		for _, idx in sectors do
			table.insert(sectorDist, (idx - 1) * spacing)
		end
	else
		for _, frac in path.track.sectors do
			table.insert(sectorDist, frac * lapLength)
		end
	end

	workspace:SetAttribute("RaceState", States.Idle)
	workspace:SetAttribute("RaceLit", 0)
	setEntrants(0)

	Net.func("JoinRace").OnServerInvoke = joinRace
	Net.func("LeaveRace").OnServerInvoke = leaveRace
	Net.func("Practice").OnServerInvoke = startPractice

	local function onPlayer(player: Player)
		-- a racer who died gets back in their waiting car on respawn (within the re-entry window)
		player.CharacterAdded:Connect(function()
			task.delay(RESPAWN_REENTER_DELAY, function()
				local r = race
				local car = r and r.byPlayer[player]
				if car and not car.dnf and not car.finished and r and r.state ~= States.Results then
					local model = VehicleService.active(player)
					if model and model:GetAttribute("Mode") == "Race" and not VehicleService.occupied(player) then
						VehicleService.enter(player)
					end
				end
			end)
		end)
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, p in Players:GetPlayers() do
		onPlayer(p)
	end
	Players.PlayerRemoving:Connect(function(player)
		if entered[player] then
			entered[player] = nil
			setEntrants(math.max(0, enteredCount - 1))
		end
		practice[player] = nil
		lastCall[player] = nil
		local r = race
		local car = r and r.byPlayer[player]
		if car then
			car.left = true
			retire(car, nil) -- shows DNF until the results
		end
	end)

	local firstDelay = Races.FIRST_DELAY
	local devFirst = workspace:GetAttribute("DevFirstRace") -- Studio play tests: seconds to the first start
	if RunService:IsStudio() and type(devFirst) == "number" and devFirst > 0 then
		-- never shorter than registration + grid + lights, or runCycle skips to the next slot
		firstDelay = math.max(devFirst, Races.OPEN_SECONDS + Races.GRID_SECONDS + 5 * Races.LIGHT_INTERVAL + 10)
	end
	slotAt = now() + firstDelay
	task.spawn(function()
		while true do
			local ok, err = pcall(runCycle)
			if not ok then
				warn("[RaceService] race cycle: " .. tostring(err))
				pcall(cleanup, race)
				setState(States.Idle)
				task.wait(5)
			end
		end
	end)
	task.spawn(function()
		local lastBroadcast = 0
		while true do
			task.wait(TICK)
			local at = now()
			local ok, err = pcall(practiceTick, at)
			if not ok then
				warn("[RaceService] practice: " .. tostring(err))
			end
			local r = race
			if r then
				local okR, errR = pcall(raceTick, r, at)
				if not okR then
					warn("[RaceService] race: " .. tostring(errR))
				end
				local live = r.state == States.Grid or r.state == States.Lights or r.state == States.Racing or r.state == States.Finishing
				if live and at - lastBroadcast >= BROADCAST_EVERY then
					lastBroadcast = at
					local okB, errB = pcall(broadcast, r)
					if not okB then
						warn("[RaceService] standings: " .. tostring(errB))
					end
				end
			end
		end
	end)
end

return RaceService
