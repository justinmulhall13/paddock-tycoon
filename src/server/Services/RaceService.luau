--!strict
-- Grand Prix races on the central circuit (spec §10). The circuit is only driven in these races.
--
-- One state machine on workspace attributes: RaceState, RaceAt (server time of lights out),
-- RaceEvent, RaceLaps, RaceId, RaceEntrants and RaceLit (0..5 red lights, -1 = out).
--   Idle -> Open (JoinRace / LeaveRace) -> Grid (cars placed, Hold = true) -> Lights -> Racing
--   -> Finishing (after the first car takes the flag) -> Results -> Idle.
--
-- The server owns all timing and classification. Every car is tracked at 10 Hz along
-- CircuitPath.get() with in-order progress (the Laps approach): a jump along the lap is a cut,
-- which voids the lap for timing and is not credited as distance. The pit lane is part of the
-- lap (it runs beside the main straight). AI rivals run their SpeedProfile from a standing
-- start. Standings go to everyone at 4 Hz; the gap is the time behind the leader at the same
-- distance (every car's time is kept at each 50-stud checkpoint).
--
-- Tyres (Config/Tyres): every car's traction wears with distance and cornering load at the race
-- tick. Players' cars carry it as attributes (TyreGrip, TyreWear, PitCall, PitState; the drive
-- controller applies the grip). Stopping in your team's box on the pit lane starts a stop: the
-- crew come out (PitService), the car is held and jacked up, and STOP_TIME later it goes on full
-- traction. AI rivals pace by their traction (TyrePace) and stop once in any race where their
-- tyres go under the BOX call with a lap still to go (Tyres.stopLap), driving the pit lane at the
-- limit and stopping at their own box (queued short of it while the crew serve a team-mate), so
-- the stop is a fair choice.
--
-- Entry: while Open, a player presses GO TO RACE (teleported to the hub, the race lobby on the
-- infield plaza: Services/Lobby), picks one of their own ground cars and is placed on the grid in
-- that car.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Circuit = require(Shared.Config.Circuit)
local Vehicles = require(Shared.Config.Vehicles)
local Catalog = require(Shared.Config.Catalog)
local Teams = require(Shared.Config.Teams)
local Shop = require(Shared.Config.Shop)
local LapTimes = require(Shared.Config.LapTimes)
local Tyres = require(Shared.Config.Tyres)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local CircuitPath = require(Shared.Track.CircuitPath)
local PitLane = require(Shared.Track.PitLane)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local RewardService = require(script.Parent.RewardService)
local VehicleService = require(script.Parent.VehicleService)
local Leaderboards = require(script.Parent.Leaderboards)
local Lobby = require(script.Parent.Lobby)
local PitService = require(script.Parent.PitService)

local RaceService = {}

local States = Races.States
local TICK = 0.1
local BROADCAST_EVERY = 0.25
local CHECKPOINT = 50 -- studs between gap checkpoints
local LOST_MARGIN = 2.5 -- x track width from the centreline: tracking pauses (the lap is void)
local TRACK_LIMIT = 5 -- studs past the track edge (car centre) that void a lap for timing
local SPEED_SLACK = 1.35 -- most a car can advance along the lap, as a multiple of its vmax
-- The allowance builds up over real time, banked up to BURST seconds of it (as Laps does for plot
-- laps): while a car's position stalls on the server for a moment (a replication hiccup: the car is
-- simulated by its driver's client) and then catches up, the jump is not a cut and loses nothing.
local BURST = 0.6
local JOIN_COOLDOWN = 0.5
local GRID_RETRY = 1.5
local GRID_STREAM_TIMEOUT = 6 -- seconds each entrant's grid box may take to stream in (all at once)
local LAUNCH_STEP = 0.05 -- AI standing-start samples
local LAUNCH_SUBSTEP = 0.01
local LAUNCH_MAX = 25
local RESPAWN_REENTER_DELAY = 0.6
local RACE_DAY_MULT = (Shop.ProductByKey.RaceDay and Shop.ProductByKey.RaceDay.amount) or 3
local PIT_SUBSTEP = 0.05 -- seconds per step of an AI rival's pit run
local AI_BOX_WAIT = 8 -- seconds an AI rival waits at its box for a busy crew before going without
-- studs short of its box centre an AI rival holds while its crew finish a team-mate's stop (the
-- box is 2 x PitLane's BOX_HALF 20 long): it queues behind the car being served, not on top of it
local AI_QUEUE_GAP = 26
local ENV_STEP = 2 -- studs/s between samples of an AI rival's acceleration and braking envelope
local RUN_OUT_YIELD = 200 -- race ticks of the AI run-out (runOutAI) between yields
local BOARDS_STREAM_TIMEOUT = 4 -- seconds the finish arrival at the leaderboards may take to stream in
local BOARDS_SEAT_WAIT = 0.5 -- seconds the finish arrival waits for the race seat to let go
local BOARDS_MOVE_TRIES = 4 -- moves to the leaderboards before giving up (the client may undo one)
local BOARDS_MOVE_GAP = 0.25 -- seconds between those checks
local BOARDS_ARRIVED = 20 -- studs from the arrival point that count as there

-- An AI rival's run through the pit lane, by race distance. Phases use the players' PitState
-- names: "Lane" (in, braking for the limit and then its box), "Wait" (at the box, crew busy),
-- "Service", "Out" (accelerating away until it is back on its profile past the lane exit).
type PitRun = {
	phase: string,
	d: number,
	v: number, -- studs/s
	at: number, -- server time the phase started
	box: number, -- race distance of its box
	limitIn: number,
	limitOut: number,
	exit: number,
	bay: PitLane.Bay,
	heldAt: number?, -- server time it started holding short of its box for a busy crew
}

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
	budget: number, -- studs the advance check still allows (refills with time, up to BURST)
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
	slotPos: Vector3?, -- where the server placed the car on the grid (lap distance starts here)
	jumpRef: Vector3?, -- the jump-start reference: the grid box, moved only by a server reset
	jumpResetAt: any, -- the model's ResetAt at jumpRef (a server reset moves the reference)
	jumped: boolean,
	newRecord: boolean,
	disqualified: boolean,
	paid: number?, -- players: settled before the results (took the flag, then left the game)
	paidFastest: boolean?, -- that settlement included the fastest-lap bonus
	atBoards: boolean, -- players: sent to the leaderboards (sendToBoards): cleanup leaves them there
	-- tyres and pit stops
	traction: number, -- % of a fresh tyre's grip left (Config/Tyres)
	bicycle: boolean, -- a pedal bicycle: its tyres never wear (Tyres.BIKE_WEAR), it never pits
	pits: number, -- stops made
	pitState: string?, -- players: the PitState attribute (nil | "Lane" | "Wait" | "Service" | "Out")
	pitAt: number, -- players: server time the current stop started
	pitPos: Vector3?, -- players: where the car stopped
	sentWear: number, -- players: TyreWear last written to the car
	sentCall: boolean, -- players: PitCall last written to the car
	-- AI only
	profile: SpeedProfile.Profile?,
	skill: number,
	launch: { number }, -- distance from the grid every LAUNCH_STEP s of the standing start
	launchTime: number,
	joinTime: number, -- profile time where the launch meets the profile
	react: number,
	d0: number, -- grid distance (negative behind the line)
	clock: number?, -- profile seconds driven, once the standing start has met the profile
	clockAt: number, -- server time of the last clock step
	wearPerLap: number, -- traction % a lap at its profile
	pitLap: number?, -- the lap at whose end it stops (nil: no stop planned)
	pitLaps: { [number]: boolean }, -- laps whose stop loses at most Tyres.AI_SPREAD of a lap more than its best
	run: PitRun?, -- on its pit run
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
	quiet: boolean, -- the AI run-out after the last player retired (runOutAI): no toasts, no crews
}

local path: TrackPath.Path
local frames: { any }
local frameCount = 0
local spacing = 4
local lapLength = 1
local trackWidth = 44
local pitWindow: PitLane.Window = { entry = 0, limitIn = 0, limitOut = 0, exit = 0 }

local race: Race? = nil
local devNext: { event: Races.Event?, at: number }? = nil -- Studio: the next race brought forward
local devToken = 0 -- bumped by a Studio start, so the slot being waited for gives way
local entered: { [Player]: string } = {} -- entrant -> the car they picked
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

-- `tag` tells the client's calm race screen (UI/RaceCalm.toast) what a toast is: "Race" for news
-- the racer needs mid-race (a jump start, a retirement, an abandoned pit stop: it always shows),
-- "RaceNews" for news to everyone that a driver still running reads off the tower anyway (the
-- chequered flag, a new circuit record: dropped on their screen). Untagged follows the kind.
local function notify(player: Player, text: string, kind: string, tag: string?)
	Net.event("Notify"):FireClient(player, text, kind, tag)
end

local function notifyAll(text: string, kind: string, tag: string?)
	Net.event("Notify"):FireAllClients(text, kind, tag)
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

-- A car this player can race: owned, and a ground car (the circuit is no place for flight).
local function raceable(player: Player, id: any): boolean
	local v = if type(id) == "string" then Vehicles.ById[id] else nil
	return v ~= nil and not v.flying and ownsVehicle(player, v.id)
end

-- Move a player on foot to `cf`, safe against their own client undoing it. The client owns the
-- character, still joined to the race seat on its side for a moment after the car goes: a move
-- made in that same frame is overwritten by the client's next physics update, which left the
-- driver standing where the car stopped (Studio drive 2026-12-03). So wait until the seat has let
-- go, move, then check and move again if the character came back (BOARDS_MOVE_TRIES,
-- BOARDS_MOVE_GAP apart). The first move is made before the first yield when the seat is already
-- clear; the checks run on their own, so the caller goes on at once. A character without a
-- humanoid or root is just moved.
local function moveOnFoot(p: Player, cf: CFrame)
	local char = p.Character
	if not char or not char.Parent then
		return
	end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not root then
		char:PivotTo(cf)
		return
	end
	if hum.SeatPart ~= nil then
		hum.Sit = false
	end
	local t0 = os.clock()
	while hum.SeatPart ~= nil and os.clock() - t0 < BOARDS_SEAT_WAIT do
		task.wait()
	end
	local function gone(): boolean
		return not char.Parent or not root.Parent or hum.Health <= 0 or hum.SeatPart ~= nil
	end
	if gone() then
		return -- died, left, or still seated: left alone
	end
	char:PivotTo(cf)
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
	task.spawn(function()
		for _ = 1, BOARDS_MOVE_TRIES - 1 do
			task.wait(BOARDS_MOVE_GAP)
			if gone() or p.Character ~= char then
				return -- died, left, respawned or got into a vehicle meanwhile: left alone
			end
			if (root.Position - cf.Position).Magnitude <= BOARDS_ARRIVED then
				return
			end
			char:PivotTo(cf)
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end
	end)
end

-- QUIT RACE, disqualified, a car removed: home on foot, the same safe move as the finish (the
-- race car has usually just gone, so the client would undo a same-frame move). Never yields.
local function sendHome(player: Player)
	local plot = Plots.of(player)
	local char = player.Character
	if char and char.Parent then
		-- no paddock claimed yet (every session starts without one): back to the hub
		task.spawn(moveOnFoot, player, if plot then Plots.spawnCFrame(plot) else Lobby.spawnCFrame())
	end
end

-- Off the entry list (withdrawn, refused, retired, or the race is over). The entry count is the
-- caller's (only registration counts it; the grid sets it from the cars).
local function clearEntry(player: Player)
	entered[player] = nil
	player:SetAttribute("RaceEntered", nil)
	player:SetAttribute("RaceFinished", nil)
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
		budget = 0,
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
	t.budget = 0
	t.started = true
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
	if math.abs(rel:Dot(f.right)) > trackWidth / 2 + TRACK_LIMIT and not CircuitPath.onPitLane(pos) then
		t.valid = false -- past the track limits (the pit lane is part of the lap)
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
		local rate = t.vmax * SPEED_SLACK
		-- (a gap in the samples longer than BURST, off in the scenery, allows that whole gap as before)
		t.budget = math.min(t.budget + rate * dt, rate * math.max(BURST, dt))
		local maxAdvance = math.ceil(t.budget / spacing) + 4
		if delta > maxAdvance then
			t.valid = false -- a cut or a teleport: no fastest lap, and no free distance
			delta = maxAdvance
		end
		t.budget = math.max(0, t.budget - math.max(delta, 0) * spacing)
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

-- The fastest believable lap in this car (Races.minLap): every race crossing uses it.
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

-- A valid GP lap by a player in a race: leaderboard, personal best, record fanfare.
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
			d.gpPriorSkill = 0 -- a best on this layout now says the pace (driverSkill)
			PlayerData.patch(player, "race")
		end
	end
	if isRecord then
		Net.event("Celebrate"):FireClient(player, "Record", path.track.id)
		notifyAll(("New circuit record: %s, %s in the %s"):format(player.DisplayName, Format.lapTime(seconds), vehicleName(vehicle)), "Gold", "RaceNews")
	end
	return isRecord, prev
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
		slotPos = nil,
		jumpRef = nil,
		jumpResetAt = nil,
		jumped = false,
		newRecord = false,
		disqualified = false,
		atBoards = false,
		traction = Tyres.FULL,
		-- only a pedal bicycle keeps fresh tyres; the Grand Prix Motorbike wears and pits like a car
		bicycle = Vehicles.ById[vehicle].class == "Bicycle",
		pits = 0,
		pitState = nil,
		pitAt = 0,
		pitPos = nil,
		sentWear = -1,
		sentCall = false,
		profile = nil,
		skill = 1,
		launch = {},
		launchTime = 0,
		joinTime = 0,
		react = 0,
		d0 = 0,
		clock = nil,
		clockAt = 0,
		wearPerLap = 0,
		pitLap = nil,
		pitLaps = {},
		run = nil,
		standing = (standing :: any) :: Races.Standing,
	}
end

-- A player's pit stop that can't go on (retired, finished, race over): crew back in, car let go.
local function endPlayerStop(car: Car)
	PitService.done(car.team, car.id)
	local p = car.player
	local model = if p and p.Parent and not car.bicycle then VehicleService.active(p) else nil
	if p and model and model:GetAttribute("Mode") == "Race" then
		PitService.cancelJack(model, p)
		if car.pitState == "Service" then
			model:SetAttribute("Hold", false)
		end
		model:SetAttribute("PitState", nil)
		model:SetAttribute("PitCall", false)
	end
	car.pitState = nil
end

-- An AI rival's pit run that ends with its race (the flag on the pit lane, or the race closing).
local function endAIStop(car: Car)
	if car.run then
		car.run = nil
		PitService.done(car.team, car.id)
	end
	car.pitLap = nil
end

-- The driver's race is over (flag taken, retired, or classified at the end): leaving the car now
-- is not a retirement, so VehicleService skips its "get back in" warning and E gets out.
local function markDone(car: Car)
	local p = car.player
	local model = if p and p.Parent then VehicleService.active(p) else nil
	if model and model:GetAttribute("Mode") == "Race" then
		model:SetAttribute("RaceDone", true)
	end
end

-- A retired driver whose race car is gone is off the entry list at once (free roam, the shop, the
-- rewards, the HQ and the claim panel open again). The car stays in the race (r.byPlayer), so the
-- results still list and pay it.
local function retire(car: Car, why: string?)
	if car.dnf or car.finished then
		return
	end
	car.dnf = true
	local p = car.player
	if p then
		endPlayerStop(car)
	else
		endAIStop(car)
	end
	if p and p.Parent then
		p:SetAttribute("LapStart", nil)
		notify(p, why or "You retired from the race", "Bad", "Race")
		markDone(car) -- a retired driver can always get out (E), even if the car is still there
		local model = VehicleService.active(p)
		if not model or model:GetAttribute("Mode") ~= "Race" then
			clearEntry(p)
		end
	end
end

-- QUIT RACE or a disqualification: the race car goes away, the driver goes home and is off the
-- entry list. The car stays in the race (r.byPlayer), so the results still list and pay it.
local function sendOff(car: Car)
	local p = car.player
	if not p or not p.Parent then
		return
	end
	markDone(car)
	local model = VehicleService.active(p)
	if model and model:GetAttribute("Mode") == "Race" then
		VehicleService.despawn(p)
	end
	sendHome(p)
	clearEntry(p)
end

-- The driver's race is over (took the flag, or still running when the race closed): out of the
-- race car and on foot at the hub on the infield plaza, in front of the leaderboards (owner,
-- 2026-12-03: "as soon as I finish race boot me back to the hub. Like where the leaderboards are";
-- Lobby.spawnCFrame: the same hub as the spawn and the race lobby). The arrival streams in first while the driver still has the car (this
-- yields: callers spawn it), then the race car is removed (its seat with it, so the client's
-- drive camera lets go and the camera follows the character again), the character is moved and
-- its velocity cleared, so it lands standing. Place, prize, trophies and the results card are the
-- race's as before; RaceEntered stays until cleanup (UI/Celebrate holds an entrant's finish
-- moments for the results card, the standings tower stays up). Once they stand there the race
-- lets go of them (RaceFinished = the race's id, Races.held): the menus, the shop, PADDOCK and
-- getting a car out work again while the others finish (2026-12-03 review: a finisher used to
-- stand locked at the boards for up to FINISH_GRACE + RESULTS_SECONDS). A driver who died or left
-- meanwhile is left alone (and let go); cleanup no longer sends a driver who is at the boards home
-- to their paddock.
local function moveToBoards(p: Player, cf: CFrame)
	local model = VehicleService.active(p)
	if model and model:GetAttribute("Mode") == "Race" then
		VehicleService.despawn(p)
	elseif model then
		return -- already away in another vehicle: left alone
	end
	local char = p.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not char or not char.Parent or not hum or not root or hum.Health <= 0 then
		return
	end
	moveOnFoot(p, cf) -- yields while the seat lets go
end

local function sendToBoards(car: Car)
	local p = car.player
	if not p or not p.Parent or car.atBoards or car.dnf or car.disqualified then
		return
	end
	car.atBoards = true
	local cf = Lobby.spawnCFrame()
	pcall(function()
		p:RequestStreamAroundAsync(cf.Position, BOARDS_STREAM_TIMEOUT)
	end)
	if not p.Parent then
		return
	end
	moveToBoards(p, cf)
	-- still this race's entrant (cleanup has not run meanwhile): let go (RaceEntered's value)
	local id = workspace:GetAttribute("RaceId")
	if id ~= nil and entered[p] ~= nil and race ~= nil and race.byPlayer[p] == car then
		p:SetAttribute("RaceFinished", id)
	end
end

local function finish(r: Race, car: Car, tc: number)
	car.finished = true
	car.time = tc - (r.lightsOut or tc) + car.penalty
	r.finishers += 1
	car.finishOrder = r.finishers
	local p = car.player
	if p then
		endPlayerStop(car) -- took the flag on the pit lane: the crew go back in
	else
		endAIStop(car)
	end
	if p and p.Parent then
		p:SetAttribute("LapStart", nil)
		markDone(car)
		task.spawn(sendToBoards, car) -- the moment they take the flag: to the leaderboards
	end
	if r.state == States.Racing then
		if r.quiet then
			-- the AI run-out (runOutAI) runs ahead of the clock, with nobody left to tell:
			-- results() publishes the state
			r.finishBy = tc + Races.FINISH_GRACE
			r.state = States.Finishing
		else
			r.finishBy = now() + Races.FINISH_GRACE
			setState(States.Finishing)
			notifyAll(("Chequered flag: %s crosses the line first"):format(car.name), "Gold", "RaceNews")
		end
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
		sendOff(car) -- out of the race car and home, as QUIT RACE does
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

-- ─────────────────────────────── tyres and pit stops ───────────────────────────────

local function wearTyres(car: Car, dd: number, speed: number, idx: number?)
	if dd <= 0 then
		return
	end
	local f = if idx then frames[idx] else nil
	local k = if f then f.curvature or 0 else 0
	car.traction = math.max(Tyres.FLOOR, car.traction - Tyres.wear(dd, speed, k, car.bicycle))
end

local function setPit(car: Car, model: Model, state: string?)
	car.pitState = state
	model:SetAttribute("PitState", state)
end

local function stopInfo(car: Car, cf: CFrame): PitService.Stop
	return { vehicle = car.vehicle, car = cf, owner = car.userId or 0, ghost = if car.player then "" else car.id }
end

-- The tyre attributes on a player's car: wear (to 0.1 %), the grip the drive controller applies,
-- and BOX BOX while traction is under the call, a stop can still come before the final lap and
-- nobody has taken the flag yet (from then on every car finishes at the line). The stop ends the
-- lap it is made on: this lap if its pit entry is still ahead, else the next one, and neither may
-- be the final lap (a call there would only send the car down the lane on its way to the flag).
local function syncTyres(r: Race, car: Car, model: Model)
	if car.bicycle then
		return -- bicycles don't wear (Tyres.BIKE_WEAR): no gauge, no call
	end
	local wear = math.floor((Tyres.FULL - car.traction) * 10 + 0.5) / 10
	if wear ~= car.sentWear then
		car.sentWear = wear
		model:SetAttribute("TyreWear", wear)
		model:SetAttribute("TyreGrip", Tyres.grip(Tyres.FULL - wear, car.bicycle, car.vehicle))
	end
	local t = car.t
	local stopLap = car.lap + 1
	if t.distance > t.nextLine * lapLength + pitWindow.entry then
		stopLap += 1 -- past this lap's pit entry: the next chance ends the next lap
	end
	local call = car.traction < Tyres.BOX_CALL
		and stopLap < r.laps
		and r.state ~= States.Finishing
		and car.pitState == nil
	if call ~= car.sentCall then
		car.sentCall = call
		model:SetAttribute("PitCall", call)
	end
end

-- A player's pit stop. On the pit lane the crew come out to the box; stopping in the box (under
-- Tyres.STOP_SPEED) starts the stop: the car is held and jacked up, the wheels are changed and
-- STOP_TIME later it is released on full traction. Getting out or leaving the box cancels it
-- without new tyres. One stop per visit to the lane. A bicycle never stops (its tyres don't wear):
-- it rides the lane like any car, with no crew, no PitState and no stop.
local function playerPit(car: Car, p: Player, model: Model, chassis: BasePart, at: number)
	local bay = PitLane.bay(car.team)
	if not bay or car.bicycle then
		return
	end
	local pos = chassis.Position
	local state = car.pitState
	if state == "Service" then
		local base = car.pitPos or pos
		local moved = Vector3.new(pos.X - base.X, 0, pos.Z - base.Z).Magnitude
		if not VehicleService.occupied(p) or moved > Tyres.LEAVE_DISTANCE then
			PitService.cancelJack(model, p)
			PitService.done(car.team, car.id)
			model:SetAttribute("Hold", false)
			model:SetAttribute("PitServed", false) -- before PitState: PitHud reads it on the change
			setPit(car, model, "Out")
			notify(p, "Pit stop abandoned: no new tyres", "Bad", "Race")
		elseif at - car.pitAt >= Tyres.STOP_TIME then
			car.traction = Tyres.FULL
			car.pits += 1
			PitService.done(car.team, car.id)
			model:SetAttribute("Hold", false)
			model:SetAttribute("PitServed", true)
			setPit(car, model, "Out")
		end
		return
	end
	local inBox = PitLane.inBox(bay, pos, Tyres.BOX_SLACK)
	if not inBox and not CircuitPath.onPitLane(pos) then
		if state == "Lane" or state == "Wait" then
			PitService.unready(car.team, car.id)
		end
		if state ~= nil then
			setPit(car, model, nil)
		end
		return
	end
	if state == "Out" then
		return -- served on this visit already
	end
	if state == nil then
		state = "Lane"
		setPit(car, model, "Lane")
	end
	-- the crew wait at the box while their car is on the lane (unless busy with a team-mate)
	PitService.ready(car.team, car.id, stopInfo(car, bay.box))
	if inBox and chassis.AssemblyLinearVelocity.Magnitude < Tyres.STOP_SPEED and VehicleService.occupied(p) then
		if PitService.begin(car.team, car.id, stopInfo(car, model:GetPivot())) then
			car.pitAt = at
			car.pitPos = pos
			model:SetAttribute("Hold", true)
			model:SetAttribute("PitAt", at)
			setPit(car, model, "Service")
			-- the motorbike goes up on its paddock stand (PitCrew draws the same height), a car on the jacks
			local onStand = Vehicles.ById[car.vehicle].seat == "Bike"
			PitService.jack(model, p, at, if onStand then Tyres.BIKE_LIFT else Tyres.JACK_LIFT)
		elseif state ~= "Wait" then
			setPit(car, model, "Wait")
		end
	elseif state == "Wait" then
		setPit(car, model, "Lane")
	end
end

local function trackPlayer(r: Race, car: Car, at: number)
	local p = car.player
	if not p or car.finished then
		return
	end
	if car.dnf then
		-- retired while the race car was still there: once that car is gone (they got out and the
		-- re-entry window ran out), off the entry list, so QUIT RACE, free roam and the shop work again
		if p.Parent and entered[p] then
			local left = VehicleService.active(p)
			if not left or left:GetAttribute("Mode") ~= "Race" then
				clearEntry(p)
			end
		end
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
		if chassis and car.pitState == "Service" then
			playerPit(car, p, model, chassis, at) -- got out mid-stop: abandoned
		end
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
		wearTyres(car, t.distance - d0, t.speed, t.idx)
		raceProgress(r, car, d0, t0, at)
	end
	if not car.finished and not car.dnf then
		playerPit(car, p, model, chassis, at)
		syncTyres(r, car, model)
	end
end

-- Acceleration and braking (studs/s^2) by speed, sampled once per vehicle for the AI pit runs.
type Envelope = { accel: { number }, decel: { number } }
local envelopes: { [string]: Envelope } = {}

local function envelopeFor(vehicle: string): Envelope
	local hit = envelopes[vehicle]
	if hit then
		return hit
	end
	local top = Vehicles.ById[vehicle].vmax
	local count = math.ceil(top * 1.3 / ENV_STEP) + 2
	local accel, decel = table.create(count, 1), table.create(count, 1)
	for k = 1, count do
		local a, d = VehicleSpecs.envelope(vehicle, (k - 1) * ENV_STEP)
		accel[k] = math.max(0.5, a)
		decel[k] = math.max(1, d)
	end
	local env = { accel = accel, decel = decel }
	envelopes[vehicle] = env
	return env
end

local function envelopeAt(list: { number }, v: number): number
	local f = math.max(0, v) / ENV_STEP
	local i = math.floor(f)
	if i >= #list - 1 then
		return list[#list]
	end
	return list[i + 1] + (list[i + 2] - list[i + 1]) * (f - i)
end

-- Profile seconds an AI rival drives per real second on its current tyres.
local function aiPace(car: Car): number
	return 1 / Tyres.lapFactor(car.vehicle, Tyres.grip(car.traction, car.bicycle, car.vehicle))
end

-- The planned stop is due (the lane leaves the track ahead of the line that ends lap pitLap).
local function startPit(r: Race, car: Car, d: number, at: number)
	local lap = car.pitLap :: number
	local profile = car.profile :: SpeedProfile.Profile
	car.pitLap = nil
	if r.state == States.Finishing then
		return -- the flag is out: this car finishes at the line instead
	end
	local bay = PitLane.bay(car.team)
	if not bay then
		if lap + 1 < r.laps then
			car.pitLap = lap + 1
		end
		return
	end
	-- the crew are out for a team-mate: try again next lap when a stop there costs little more
	-- (planStops' pitLaps), else go in and queue behind the team-mate (pitStep). Deferring a stop
	-- the tyres can't wait for (lap 2 to 3 in a Feature) drove the car into the floor. The quiet
	-- run-out has no crews: every stop goes ahead.
	if not r.quiet and PitService.busy(car.team, car.id) and lap + 1 < r.laps and car.pitLaps[lap + 1] then
		car.pitLap = lap + 1
		return
	end
	local base = lap * lapLength
	car.run = {
		phase = "Lane",
		d = d,
		v = SpeedProfile.speedAt(profile, d) * aiPace(car),
		at = at,
		box = base + bay.lap,
		limitIn = base + pitWindow.limitIn,
		limitOut = base + pitWindow.limitOut,
		exit = base + pitWindow.exit,
		bay = bay,
	}
	if not r.quiet then
		PitService.ready(car.team, car.id, stopInfo(car, bay.box))
	end
end

-- One AI pit run step of `dt` seconds from server time `t0`: in at the profile until it has to
-- brake for the limit line, the limit to its box, the stop, then the limit to END LIMIT and the
-- envelope back up to its profile. Returns the race distance and, when it got back on its profile
-- part-way through the step, the seconds of the step left over (0 otherwise). `quiet` (the AI
-- run-out): no crew, the stop is served at once.
local function pitStep(car: Car, run: PitRun, t0: number, dt: number, quiet: boolean): (number, number)
	local profile = car.profile :: SpeedProfile.Profile
	local env = envelopeFor(car.vehicle)
	local n = math.max(1, math.ceil(dt / PIT_SUBSTEP - 1e-6))
	local h = dt / n
	local limit = Tyres.PIT_LIMIT
	for k = 1, n do
		local tk = t0 + k * h
		local phase = run.phase
		if phase == "Lane" or phase == "Out" then
			local d, v = run.d, run.v
			local vp = SpeedProfile.speedAt(profile, d) * aiPace(car)
			local brake = envelopeAt(env.decel, v) * Tyres.AI_BRAKE
			local target = vp
			-- the crew are still on a team-mate's stop: hold short of the box, queued behind it
			local queue = run.box - AI_QUEUE_GAP
			local held = phase == "Lane" and not quiet and d < queue + 0.5 and PitService.busy(car.team, car.id)
			if phase == "Lane" then
				local toLine = if d < run.limitIn then math.sqrt(limit * limit + 2 * brake * (run.limitIn - d)) else limit
				local toBox = math.sqrt(2 * brake * math.max(0, (if held then queue else run.box) - d))
				target = math.min(vp, toLine, if held then toBox else math.max(toBox, 1.5))
			elseif d < run.limitOut then
				target = math.min(vp, limit)
			end
			if v < target then
				v = math.min(target, v + envelopeAt(env.accel, v) * Races.AI_LAUNCH * h)
			else
				v = math.max(target, v - brake / Tyres.AI_BRAKE * h)
			end
			d += v * h
			if held and d >= queue - 0.2 then
				d, v = math.min(d, queue), 0
				local since = run.heldAt or tk
				run.heldAt = since
				if tk - since > AI_BOX_WAIT then
					run.phase, run.at = "Out", tk -- the crew are stuck with another car: go without
				end
			elseif phase == "Lane" and d >= run.box - 0.2 then
				d, v = run.box, 0
				run.phase, run.at = "Wait", tk
			elseif phase == "Out" and d >= run.exit and v >= vp * 0.98 then
				-- back on its profile: it carries on from the profile time of this distance
				car.clock = SpeedProfile.timeAt(profile, d)
				car.run = nil
				return d, (n - k) * h
			end
			run.d, run.v = d, v
		elseif phase == "Wait" then
			if quiet or PitService.begin(car.team, car.id, stopInfo(car, run.bay.box)) then
				run.phase, run.at = "Service", tk
			elseif tk - run.at > AI_BOX_WAIT then
				run.phase, run.at = "Out", tk -- the crew are stuck with another car: go without
			end
		elseif phase == "Service" and tk - run.at >= Tyres.STOP_TIME then
			car.traction = Tyres.FULL
			car.pits += 1
			if not quiet then
				PitService.done(car.team, car.id)
			end
			run.phase, run.at = "Out", tk
		end
	end
	return run.d, 0
end

-- AI distance at `at`: a standing start (accelerating with the envelope) until it meets the
-- profile, then the profile clock, which runs slower as the tyres wear (Tyres.lapFactor), and its
-- pit run when it stops. Steps on from the last call (the race tick, or the projection at the end).
local function aiDistance(r: Race, car: Car, at: number): number
	local profile = car.profile
	local lo = r.lightsOut
	if not profile or not lo then
		return car.t.distance
	end
	local el = at - lo - car.react
	if el <= 0 then
		return car.d0
	end
	local clock = car.clock
	if clock == nil then
		if el < car.launchTime then
			local f = el / LAUNCH_STEP
			local i = math.floor(f)
			local a = car.launch[i + 1] or 0
			local b = car.launch[i + 2] or a
			return car.d0 + a + (b - a) * (f - i)
		end
		local start = car.joinTime + (el - car.launchTime)
		car.clock = start
		car.clockAt = at
		return SpeedProfile.distanceAt(profile, start)
	end
	local dt = at - car.clockAt
	if dt <= 0 then
		return car.t.distance
	end
	car.clockAt = at
	local run = car.run
	if run then
		local d, rest = pitStep(car, run, at - dt, dt, r.quiet)
		if car.run or rest <= 0 then
			return d
		end
		-- back on its profile part-way through the step: the rest of it on the clock
		clock = car.clock :: number
		dt = rest
	end
	clock += dt * aiPace(car)
	car.clock = clock
	local d = SpeedProfile.distanceAt(profile, clock)
	local lap = car.pitLap
	if lap and d >= lap * lapLength + pitWindow.entry then
		startPit(r, car, d, at)
	end
	return d
end

-- When an AI car reaches total distance `d` at its current pace (nil without a profile, or while
-- it is on its pit run).
local function aiTimeAt(r: Race, car: Car, d: number): number?
	local profile = car.profile
	local lo = r.lightsOut
	if not profile or not lo or car.run then
		return nil
	end
	local clock = car.clock
	if clock ~= nil then
		local need = SpeedProfile.timeAt(profile, d) - clock
		return car.clockAt + math.max(0, need) / aiPace(car)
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
	if d1 > d0 then
		wearTyres(car, d1 - d0, t.speed, (math.floor((d1 % lapLength) / spacing) % frameCount) + 1)
	end
	raceProgress(r, car, d0, t0, at)
end

local function prepareAI(car: Car)
	local profile = SpeedProfile.build(path, car.vehicle, car.skill)
	car.profile = profile
	car.react = rng:NextNumber(Races.AI_REACTION[1], Races.AI_REACTION[2])
	local samples = { 0 }
	local v, d, el = 0, 0, 0
	local per = math.max(1, math.floor(LAUNCH_STEP / LAUNCH_SUBSTEP + 0.5))
	while el < LAUNCH_MAX do
		for _ = 1, per do
			local a = VehicleSpecs.envelope(car.vehicle, v)
			v += math.max(0, a) * Races.AI_LAUNCH * LAUNCH_SUBSTEP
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
	-- traction it loses a lap at its profile (plans its stop)
	local wear = 0
	for i, f in frames do
		wear += Tyres.wear(spacing, profile.speeds[i] or 0, f.curvature or 0, car.bicycle)
	end
	car.wearPerLap = wear
end

-- AI rivals stop once in any race where their tyres go under the BOX call with a lap still to go
-- (Tyres.stopLap: at the end of the first lap whose pit entry they reach under it, as a player is
-- called in), 2026-12-03 (owner: "make other AI drivers pit as well"; until then only in races of
-- 4 laps). For variety AI_EARLY of them go a lap early and AI_LATE a lap late, and team-mates take
-- different laps (one crew a team), but only onto a lap in pitLaps: one whose stop loses at most
-- Tyres.AI_SPREAD of a lap more on worn tyres than the best (Tyres.raceLoss). A Grand Prix has two
-- such laps; a Feature only lap 2 (a stop on lap 1 or 3 leaves a three-lap stint into the floor,
-- 2026-12-03 review), so there team-mates share it and the second queues behind the first
-- (startPit, pitStep). Never at the end of the final lap. AI bicycles run without a stop (their
-- tyres don't wear, Config/Tyres); an AI motorbike stops like a car.
local function planStops(r: Race)
	local entryShare = (lapLength + pitWindow.entry) / lapLength
	local taken: { [string]: { [number]: boolean } } = {}
	for _, car in r.cars do
		car.pitLaps = {}
		local profile = car.profile
		if car.player or not profile or car.bicycle then
			continue
		end
		local lap = Tyres.stopLap(car.wearPerLap, r.laps, entryShare)
		if not lap then
			continue
		end
		local lapTime = SpeedProfile.timeAt(profile, lapLength)
		local losses: { number } = {}
		local best = 1
		for k = 1, r.laps - 1 do
			losses[k] = Tyres.raceLoss(car.wearPerLap, lapTime, car.vehicle, r.laps, k)
			if losses[k] < losses[best] then
				best = k
			end
		end
		local slack = losses[best] + Tyres.AI_SPREAD * lapTime
		for k, loss in losses do
			car.pitLaps[k] = loss <= slack
		end
		local fits = car.pitLaps
		if not fits[lap] then
			lap = best
		end
		local roll = rng:NextNumber()
		if roll < Tyres.AI_EARLY and fits[lap - 1] then
			lap -= 1
		elseif roll >= Tyres.AI_EARLY and roll < Tyres.AI_EARLY + Tyres.AI_LATE and fits[lap + 1] then
			lap += 1
		end
		local used = taken[car.team]
		if not used then
			used = {}
			taken[car.team] = used
		end
		if used[lap] then
			for _, alt in { lap - 1, lap + 1, lap - 2, lap + 2 } do
				if fits[alt] and not used[alt] then
					lap = alt
					break
				end
			end
		end
		used[lap] = true
		car.pitLap = lap
	end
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
		flags.tyre = math.floor(car.traction + 0.5) -- traction %
		flags.pits = car.pits
		local run = car.run
		flags.pit = if run then run.phase else car.pitState -- nil | "Lane" | "Wait" | "Service" | "Out"
		flags.v = if run then run.v else car.t.speed -- studs/s along the race (ghost cars on the pit lane)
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

-- The race closes as soon as no player is still running, so nobody is kept waiting. AI cars on
-- track take the flag at the moment their (deterministic) run would cross the line, if that falls
-- inside the grace period, so the results show them finished rather than frozen a few seconds
-- short. When the last player retires before anyone has the flag, runOutAI first runs the AI field
-- through the rest of the race.
local function projectAI(r: Race)
	local by = r.finishBy
	if r.state ~= States.Finishing or not by then
		return
	end
	for _, car in r.cars do
		if not car.player and not car.finished and not car.dnf and car.t.lapStart then
			-- on its pit run there is no closed form: step it on until it is back on its profile
			local at = car.t.lastT
			while car.run and not car.finished and at < by do
				at = math.min(by, at + TICK)
				trackAI(r, car, at)
			end
			if car.finished then
				continue
			end
			local tc = aiTimeAt(r, car, car.t.nextLine * lapLength)
			if tc and tc <= by then
				trackAI(r, car, tc + 1e-3)
			end
		end
	end
end

-- The last player retired (or left) while the race was still on: the AI field drives the rest of
-- it out at once, tick by tick as the race tick would (wear, stops, the flag and the grace
-- period), so the results show the race it would have run, not the field frozen part-way. Quiet:
-- no toasts, no pit crews, no standings broadcast and no race tick meanwhile (r.quiet); the
-- results then go out as usual. Stops at MAX_DURATION from lights out like the live race.
local function runOutAI(r: Race)
	local lo = r.lightsOut
	if not lo then
		return
	end
	r.quiet = true
	PitService.reset() -- the crews go back in: the stops from here on are run without them
	local stopAt = lo + Races.MAX_DURATION
	local at = lo
	for _, car in r.cars do
		if not car.player and not car.finished and not car.dnf then
			at = math.max(at, car.t.lastT)
		end
	end
	local ticks = 0
	while true do
		at += TICK
		local by = if r.state == States.Finishing then r.finishBy else nil
		if at > stopAt or (by and at > by) then
			break
		end
		local running = false
		for _, car in r.cars do
			if not car.player and not car.finished and not car.dnf then
				trackAI(r, car, at)
				running = running or not car.finished
			end
		end
		if not running then
			break
		end
		ticks += 1
		if ticks % RUN_OUT_YIELD == 0 then
			task.wait()
		end
	end
end

local function raceTick(r: Race, at: number)
	-- Jump starts: Hold is only enforced by the driver's client, so the server measures from the
	-- spot each car was placed on (spawnRacer), through the whole grid wait and the lights. The
	-- only thing that legitimately moves a held car sideways is the server's own guard (a reset
	-- to the centreline after it fell through unstreamed track, 8 studs from the box): that
	-- stamps the model's ResetAt, and the reference moves with it instead of counting as a jump.
	-- Lap distance still starts from the server's grid box (slotPos, lightsOut).
	if r.state == States.Grid or r.state == States.Lights then
		for _, car in r.cars do
			local p = car.player
			local ref = car.jumpRef
			if p and ref and not car.jumped and not car.dnf then
				local model = VehicleService.active(p)
				local chassis = model and model.PrimaryPart
				if model and chassis then
					local resetAt = model:GetAttribute("ResetAt")
					if resetAt ~= car.jumpResetAt then
						car.jumpResetAt = resetAt
						car.jumpRef = chassis.Position
					else
						local d = chassis.Position - ref
						if Vector3.new(d.X, 0, d.Z).Magnitude > Races.JUMP_START_DISTANCE then
							car.jumped = true
							car.penalty += Races.JUMP_START_PENALTY
							notify(p, ("Jump start: %d second penalty"):format(Races.JUMP_START_PENALTY), "Bad", "Race")
						end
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
-- set in over that best. A player whose best was on a retired layout (the corners were eased
-- 2026-12-03) keeps the pace it showed there (gpPriorSkill, SaveMigrate.easedCornersBest) until they
-- set one here, so their first race after a layout change is not drawn against a slower field.
-- Entrants with neither get the beginner default.
local function driverSkill(player: Player): number
	local s = PlayerData.get(player)
	local race = s and s.data.race
	if race and race.gpBest > 0 then
		local ideal = LapTimes.GP[race.gpBestVehicle]
		if type(ideal) == "number" then
			return math.clamp(ideal / race.gpBest, Races.AI_SKILL[1], Races.AI_SKILL[2])
		end
	end
	if race and race.gpPriorSkill > 0 then
		return math.clamp(race.gpPriorSkill, Races.AI_SKILL[1], Races.AI_SKILL[2])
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

-- Ground cash vehicles in ladder order (AI cars are drawn from the entrants' cars and their
-- neighbours, Races.aiVehicle). The Robux pass cars are off it: an AI rival only drives a paid car
-- when drawn round an entrant in that very car, so a Heritage '76 entrant never draws an Apex
-- Hypercar that would lap them.
local function ladder(): { Vehicles.Vehicle }
	local list = {}
	for _, v in Vehicles.List do
		if not v.flying and not v.pass then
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
	if not p or not p.Parent or car.spawned or car.dnf then
		return car.spawned -- a driver who quit on the grid is never put back in a race car
	end
	local ok, model = pcall(VehicleService.spawnAt, p, car.vehicle, CircuitPath.gridSlot(car.slot), "Race", car.team)
	if ok and model and (car.dnf or not p.Parent or entered[p] == nil) then
		-- placing the car yields (streaming the grid in): a driver who quit, or left, meanwhile is
		-- not left in a held race car that nothing would ever release
		VehicleService.despawn(p)
		if p.Parent then
			sendHome(p)
		end
		return false
	end
	if ok and model then
		car.spawned = true
		-- the pit-lane limit (bicycles too), and for the rest fresh tyres and the pit details the drive
		-- controller and PitHud read. A bicycle gets no tyre attributes: PitHud shows it no gauge, no
		-- BOX BOX and no box (it never pits).
		model:SetAttribute("PitLimit", Tyres.PIT_LIMIT)
		if not car.bicycle then
			model:SetAttribute("TyreGrip", 1)
			model:SetAttribute("TyreWear", 0)
			model:SetAttribute("PitCall", false)
			model:SetAttribute("PitTeam", car.team)
			model:SetAttribute("PitState", nil)
			model:SetAttribute("PitServed", nil)
		end
		car.sentWear = 0
		car.sentCall = false
		local chassis = model.PrimaryPart
		car.slotPos = if chassis then chassis.Position else nil -- lap distance starts here (lightsOut)
		-- the jump-start reference starts at the box too (raceTick), with the model's reset stamp
		car.jumpRef = car.slotPos
		car.jumpResetAt = model:GetAttribute("ResetAt")
		return true
	end
	return false
end

-- The team each entrant races for (car colours, pit crew and box): their paddock's. One with no
-- paddock yet (fresh at the hub) takes a team that no paddock owner holds and no other
-- entrant races for, so two drivers never share a colour, a crew and a box. There is always one:
-- one team per plot, and Plots turns players away past the last plot.
local function entrantTeams(entrants: { Player }): { [Player]: string }
	local teams: { [Player]: string } = {}
	local taken: { [string]: boolean } = {}
	for _, p in entrants do
		local plot = Plots.of(p)
		if plot then
			teams[p] = plot.team.id
			taken[plot.team.id] = true
		end
	end
	local held: { [string]: boolean } = {}
	for _, plot in Plots.list do
		if plot.owner ~= nil then
			held[plot.team.id] = true
		end
	end
	for _, p in entrants do
		if teams[p] == nil then
			local pick: string? = nil
			for _, t in Teams.List do
				if not taken[t.id] and not held[t.id] then
					pick = t.id
					break
				end
			end
			if pick == nil then
				for _, t in Teams.List do
					if not taken[t.id] then
						pick = t.id
						break
					end
				end
			end
			local team = pick or Teams.List[1].id
			teams[p] = team
			taken[team] = true
		end
	end
	return teams
end

local function buildGrid(id: number, event: Races.Event): Race?
	type Entry = { player: Player, vehicle: string, vmax: number, tie: number }
	local list: { Entry } = {}
	for p, picked in entered do
		if p.Parent and PlayerData.get(p) then
			-- the car they picked; if it was lost since (a new season), their fastest one
			local vid = if raceable(p, picked) then picked else VehicleService.fastestGround(p)
			if vid then
				table.insert(list, { player = p, vehicle = vid, vmax = Vehicles.ById[vid].vmax, tie = rng:NextNumber() })
				p:SetAttribute("RaceVehicle", vid)
			else
				clearEntry(p)
				notify(p, "You need a car or a bike to race", "Bad")
			end
		end
	end
	if #list == 0 then
		return nil -- no race this slot
	end
	for p in entered do
		p:SetAttribute("LapStart", nil)
	end
	-- who keeps a place when the grid is over-full: the slower cars (boxes are drawn below)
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
		quiet = false,
	}
	-- AI rivals fill the grid to AI_FILL_TO cars, in rival team colours, on cars near the entrants'
	-- (Races.aiFill: AI = cars - players)
	local aiCount = Races.aiFill(#list)
	-- every car draws a random grid box, entrants and AI alike (Races.gridSlots)
	local mySlots, aiSlots = Races.gridSlots(#list, #list + aiCount, function(n: number): number
		return rng:NextInteger(1, n)
	end)
	local usedTeams: { [string]: boolean } = {}
	local drivers: { Player } = {}
	for _, e in list do
		table.insert(drivers, e.player)
	end
	local teamOf = entrantTeams(drivers)
	for i, e in list do
		local team = teamOf[e.player]
		usedTeams[team] = true
		local car = newCar("p" .. e.player.UserId, e.player, e.player.DisplayName, team, e.vehicle, mySlots[i])
		table.insert(r.cars, car)
		r.byPlayer[e.player] = car
		e.player:SetAttribute("RaceVehicle", e.vehicle)
	end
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
		type AI = { name: string, team: string, vehicle: string, base: string }
		local ais: { AI } = {}
		for k = 1, aiCount do
			local base = list[rng:NextInteger(1, #list)].vehicle
			local vehicle = Races.aiVehicle(lad, base, rng:NextInteger(-1, 1))
			table.insert(ais, {
				name = names[((k - 1) % #names) + 1],
				team = rivals[((k - 1) % #rivals) + 1],
				vehicle = vehicle,
				base = base,
			})
		end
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
			local slot = aiSlots[k]
			local car = newCar("ai" .. k, nil, a.name, a.team, a.vehicle, slot)
			-- its pace is drawn as a share of the ideal lap in the car it was drawn round, and driven
			-- at that lap time in its own car (Races.aiSkill)
			car.skill = Races.aiSkill(rng:NextNumber(lo, hi), a.vehicle, a.base)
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
	planStops(r)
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
			startTracker(car.t, car.slotPos or CircuitPath.gridSlot(car.slot).Position, at)
			-- a server reset on the grid (ResetAt) is not the driver's: it doesn't void lap 1
			car.t.resetAt = model:GetAttribute("ResetAt")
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
		PlayerData.addCash(p, cash, "GrandPrix")
	end
	local d = s.data.race
	if car.finished then
		PlayerData.logEvent(p, "GrandPrixFinish", pos, e.key)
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
	-- a place in words ("3rd place", never "P3"); a driver who retired already had "You retired
	-- from the race" when it happened, so the results only toast them a prize
	local place = Format.ordinal(pos):lower() .. " place"
	local headline = if car.finished then ("%s in the %s"):format(place, e.name)
		elseif car.dnf then "Retired from the " .. e.name
		elseif classified then ("Classified %s in the %s"):format(place, e.name)
		else "Not classified in the " .. e.name
	if not car.dnf or cash > 0 then
		notify(p, if cash > 0 then ("%s: +%s"):format(headline, Format.cash(cash)) else headline, if car.finished and pos <= 3 then "Gold" else "Info")
	end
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
			-- the race closed while they were still running: their race is over too, so the
			-- leaderboards as at the flag (a retired or disqualified driver is not moved)
			task.spawn(sendToBoards, car)
		end
		local cash = 0
		if car.paid ~= nil then
			cash = car.paid -- took the flag and left before the results: paid as they left
		else
			local ok, res = pcall(payout, r, car, pos, fastestLap)
			if ok then
				cash = res
			else
				warn("[RaceService] payout: " .. tostring(res))
			end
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
			fastestLap = if car.paid ~= nil then car.paidFastest == true else fastestLap,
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

-- A driver who took the flag and leaves the game before the results (the finish grace while others
-- are still running) is paid as they leave, while their save is still loaded (PlayerData.onLeaving).
-- results() then lists what they got. What the cars still running can yet do counts against them:
-- every car still running takes the flag at its next crossing, so one a lap down whose race time
-- (penalty included) could still come in under theirs may yet finish ahead (they took the flag
-- first with a jump-start penalty), and they are settled at that worst place; and the fastest lap
-- is paid only if no car still running can beat it on the lap it is on (else the results pay the
-- final holder, and the leaver forfeits it).

-- Can this car still running beat a `best` lap on the lap it is on (its last, as someone has the
-- flag)? Not if it is already `best` into it. An AI car's pace is known: its next crossing is at
-- aiTimeAt, and it must come before the results (finishBy). A player's lap can't beat it if it was
-- voided, if their car's lap floor (Races.minLap: anything quicker is disqualified) is not under it,
-- or if the rest of the lap at the tracker's speed allowance (SPEED_SLACK x vmax, plus the BURST
-- bank) still takes them past it. (Until 2026-11-30 any car less than `best` into its lap counted,
-- which is nearly every car still running: a leaver almost never got the bonus, and when nobody
-- went on to beat the lap, nobody was paid it.)
local function couldBeatLap(r: Race, other: Car, best: number): boolean
	local t = other.t
	local start = t.lapStart
	if start == nil then
		return true
	end
	if t.lastT - start >= best then
		return false
	end
	local line = t.nextLine * lapLength
	if other.player then
		if not t.valid or minLap(other.vehicle, other.vmax) >= best then
			return false
		end
		local rate = math.max(other.vmax, 1) * SPEED_SLACK
		local earliest = t.lastT + math.max(0, line - t.distance - rate * BURST) / rate
		return earliest - start < best
	end
	local tc = aiTimeAt(r, other, line)
	if tc == nil then
		return true -- on its pit run (or not driving to a profile): no closed form, assume it can
	end
	local by = r.finishBy
	if by and tc > by then
		return false -- the results go out before it gets round
	end
	return tc - start < best + TICK -- (its crossing is interpolated between 10 Hz samples)
end

local function settleLeaver(player: Player)
	local r = race
	local car = r and r.byPlayer[player]
	if not r or not car or not car.finished or car.paid ~= nil then
		return
	end
	if r.state ~= States.Racing and r.state ~= States.Finishing then
		return -- the results already paid them (or the race never started)
	end
	refreshStandings(r)
	local sorted = table.find(r.cars, car) or #r.cars
	local pos = sorted
	local fastest = r.fastest
	local hasFastest = fastest ~= nil and fastest.id == car.id
	local lo = r.lightsOut or 0
	local mine = car.time or math.huge
	for i, other in r.cars do
		if other.finished or other.dnf then
			continue
		end
		local t = other.t
		local since = t.lastT -- its next crossing comes after its last sample
		if i > sorted and (other.lap >= car.lap or (other.lap + 1 == car.lap and since - lo + other.penalty < mine)) then
			pos += 1
		end
		if hasFastest and fastest and couldBeatLap(r, other, fastest.time) then
			hasFastest = false
		end
	end
	car.paidFastest = hasFastest
	car.paid = payout(r, car, pos, hasFastest)
end

-- The pit building and the paddock apron behind it (Build/Circuit lays the apron PADDOCK_DEPTH
-- deep), from the pit wall back. The circuit zone stops part-way into the garages, so a driver who
-- got out on the pit lane and walked into a garage or out the back is still at the circuit.
local PADDOCK_DEPTH = 30
local function inPitComplex(pos: Vector3): boolean
	local P = Circuit.Pit
	local x0 = P.garageX0 - 4
	local x1 = P.garageX0 + #Teams.List * P.garageBay + 4
	return pos.X >= x0
		and pos.X <= x1
		and pos.Z >= P.wallZ
		and pos.Z <= P.garageFront + P.garageDepth + PADDOCK_DEPTH
		and math.abs(pos.Y - Circuit.SURFACE_Y) < 40
end

-- On foot (not seated anywhere) at the circuit: on the track or its runoff, on the pit lane, or
-- in the pit building and its paddock.
local function onFootAtCircuit(player: Player): boolean
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not root or hum.SeatPart ~= nil then
		return false
	end
	local pos = root.Position
	return CircuitPath.contains(pos, 8) or inPitComplex(pos)
end

-- On foot (not seated in anything) and not already standing on their own plot.
local function awayOnFoot(player: Player): boolean
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not root or hum.Health <= 0 or hum.SeatPart ~= nil then
		return false
	end
	local plot = Plots.of(player)
	return not (plot and Plots.contains(plot, root.Position))
end

-- Race over (or aborted), once the results have shown: clear the race cars and send the entrants
-- home to their paddock (owner, 2026-11-23: "automatically teleport the player back"): everyone
-- in their race car, out of it with the car still parked (the get-back-in countdown), on foot at
-- the circuit after the car was removed, and every classified driver on foot anywhere away from
-- their plot (the stands, the podium) who was not sent to the leaderboards. A driver who took the
-- flag, or was still running when the race closed, is already at the leaderboards (sendToBoards,
-- owner 2026-12-03) and stays there unless they wandered back onto the circuit. A retired driver
-- who already left, or anyone who has since got into another vehicle, is left alone.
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
				local classified = not car.dnf and not car.disqualified
				if inRaceCar or onFootAtCircuit(p) or (classified and not car.atBoards and awayOnFoot(p)) then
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
	PitService.reset()
end

local function runCycle()
	local dev = devNext
	devNext = nil
	local event = if dev and dev.event then dev.event else pickEvent()
	raceId += 1
	local id = raceId
	local lightsSeq = 5 * Races.LIGHT_INTERVAL
	local lead = lightsSeq + Races.GRID_SECONDS + Races.OPEN_SECONDS
	if dev then
		slotAt = dev.at -- Studio: this race at the time asked for; the rhythm carries on from it
	end
	while slotAt - lead < now() do
		slotAt += Races.INTERVAL
	end
	local raceAt = slotAt
	slotAt += Races.INTERVAL
	local gridAt = raceAt - Races.ENTRIES_CLOSE_LEAD -- the grid, then the five lights
	local openAt = gridAt - Races.OPEN_SECONDS

	workspace:SetAttribute("RaceId", id)
	workspace:SetAttribute("RaceEvent", event.key)
	workspace:SetAttribute("RaceLaps", event.laps)
	workspace:SetAttribute("RaceAt", raceAt)
	workspace:SetAttribute("RaceLit", 0)
	setEntrants(0)
	setState(States.Idle)
	local token = devToken
	while now() < openAt do
		if devToken ~= token then
			return -- a Studio start (RaceService.devRace): this slot gives way to it
		end
		task.wait(math.clamp(openAt - now(), 0.03, 0.25))
	end

	table.clear(entered)
	setEntrants(0)
	setState(States.Open)
	notifyAll(("Registration is open for the %s (%d laps)"):format(event.name, event.laps), "Info")
	waitUntil(gridAt)

	local r = buildGrid(id, event)
	if not r then
		local minutes = math.max(1, math.floor((slotAt - now()) / 60 + 0.5))
		notifyAll(("No entries for the %s. Next race in %d %s"):format(event.name, minutes, if minutes == 1 then "minute" else "minutes"), "Info")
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
	-- Every human entrant's grid box streams in at once: they wait at the hub, 300 to 400 studs
	-- away, past StreamingMinRadius, so spawnAt would otherwise wait up to its timeout for each
	-- driver in turn and one slow connection could leave the drivers after it off the grid.
	for _, car in r.cars do
		local p = car.player
		if p then
			local at = CircuitPath.gridSlot(car.slot).Position
			task.spawn(pcall, function()
				p:RequestStreamAroundAsync(at, GRID_STREAM_TIMEOUT)
			end)
		end
	end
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

	-- anyone who quit on the grid, or is still without a car, does not start
	for i = #r.cars, 1, -1 do
		local car = r.cars[i]
		local p = car.player
		if p and (car.dnf or not car.spawned or not p.Parent or VehicleService.active(p) == nil) then
			table.remove(r.cars, i)
			r.byPlayer[p] = nil
			-- a held race car left behind is never released once its driver is off the grid
			local held = VehicleService.active(p)
			if held and held:GetAttribute("Mode") == "Race" then
				VehicleService.despawn(p)
			end
			if p.Parent then
				clearEntry(p)
				if not car.dnf then -- a driver who quit was already told
					notify(p, "You couldn't make the grid this time", "Bad")
				end
			end
		end
	end
	if not playerRunning(r) then
		cleanup(r)
		return
	end

	setState(States.Lights)
	-- a car spawnRacer couldn't take a reference for (no chassis yet) is measured from here on;
	-- everyone else keeps the one from their grid box (raceTick)
	for _, car in r.cars do
		local p = car.player
		if p and not car.jumpRef then
			local model = VehicleService.active(p)
			local chassis = model and model.PrimaryPart
			car.jumpRef = if chassis then chassis.Position else nil
			car.jumpResetAt = if model then model:GetAttribute("ResetAt") else nil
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
	if r.state == States.Racing and not playerRunning(r) and not allDone(r) then
		runOutAI(r) -- the last player retired before the flag: the AI field finishes the race
	end
	projectAI(r)
	results(r)
	task.wait(Races.RESULTS_SECONDS)
	cleanup(r)
end

-- ─────────────────────────────── remotes ───────────────────────────────

-- Remote "JoinRace": enter (or switch car) with one of your own ground cars while Open.
local function joinRace(player: Player, vehicleId: any): (boolean, string?)
	if type(vehicleId) ~= "string" then
		return false, "Pick a car"
	end
	if throttled(player, "join", JOIN_COOLDOWN) then
		return false, "One moment"
	end
	if workspace:GetAttribute("RaceState") ~= States.Open then
		return false, "Entries are closed"
	end
	if not PlayerData.get(player) then
		return false, "Still loading"
	end
	local v = Vehicles.ById[vehicleId]
	if not v then
		return false, "Bad vehicle"
	end
	if v.flying then
		return false, "The " .. v.name .. " can't race. Pick a ground car"
	end
	if not ownsVehicle(player, vehicleId) then
		return false, "You don't own the " .. v.name
	end
	if entered[player] then
		entered[player] = vehicleId
		player:SetAttribute("RaceVehicle", vehicleId)
		return true, ("You'll race the %s"):format(v.name)
	end
	if enteredCount >= Races.MAX_GRID then
		return false, "The grid is full"
	end
	entered[player] = vehicleId
	setEntrants(enteredCount + 1)
	player:SetAttribute("RaceEntered", workspace:GetAttribute("RaceId"))
	player:SetAttribute("RaceVehicle", vehicleId)
	return true, ("You're in! You'll race the %s"):format(v.name)
end

-- Remote "GoToRace": entries are open, so take the player to the hub, the race lobby on the
-- infield plaza (on foot; a plot car is put away), where they pick their car. Already on the
-- plaza: nothing to move.
local function goToRace(player: Player): (boolean, string?)
	if workspace:GetAttribute("RaceState") ~= States.Open then
		return false, "Entries are closed"
	end
	if not PlayerData.get(player) then
		return false, "Still loading"
	end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local model = VehicleService.active(player)
	if root and not model and Lobby.contains(root.Position) then
		return true, nil
	end
	return Lobby.teleport(player, Lobby.spawnCFrame())
end

local function leaveRace(player: Player): (boolean, string?)
	if throttled(player, "join", JOIN_COOLDOWN) then
		return false, "One moment"
	end
	-- on the grid or racing: QUIT RACE retires the driver, removes the race car and sends them home
	local r = race
	local car = r and r.byPlayer[player]
	if r and car and not car.dnf and not car.finished and r.state ~= States.Results then
		retire(car, "You retired from the race")
		sendOff(car)
		return true, nil
	end
	-- a retired driver who still has a race car (it was never taken away): out and home
	local model = VehicleService.active(player)
	if r and car and car.dnf and model and model:GetAttribute("Mode") == "Race" then
		sendOff(car)
		return true, nil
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

-- ─────────────────────────────── Studio test hooks ───────────────────────────────

-- Studio only (DevHook "race"): the next race is `eventKey` (nil: the usual draw) with its lights
-- `seconds` from now (at least ENTRY_LEAD + 2, so registration still opens). Only while Idle.
-- Studio, or an admin anywhere (force, from Services/AdminService).
function RaceService.devRace(eventKey: string?, seconds: number?, force: boolean?): (boolean, string)
	if not RunService:IsStudio() and not force then
		return false, "Studio only"
	end
	if workspace:GetAttribute("RaceState") ~= States.Idle or race ~= nil then
		return false, "A race is already open or running"
	end
	local event: Races.Event? = nil
	if eventKey ~= nil then
		for _, e in Races.Events do
			if e.key == eventKey then
				event = e
			end
		end
		if not event then
			return false, "No such event: " .. tostring(eventKey)
		end
	end
	local lead = Races.ENTRY_LEAD + 2
	local wait = math.max(lead, if type(seconds) == "number" then seconds else lead)
	devNext = { event = event, at = now() + wait }
	devToken += 1
	return true, ("%s: lights in %s"):format(if event then event.name else "Next race", Format.seconds(math.floor(wait + 0.5)))
end

-- Studio, or an admin anywhere (DevHook / AdminService "wear"): sets the tyre wear (%) of `player`'s race car
-- (refused on a bicycle: bicycles never wear).
function RaceService.devWear(player: Player, pct: number, force: boolean?): (boolean, string)
	if not RunService:IsStudio() and not force then
		return false, "Studio only"
	end
	local r = race
	local car = r and r.byPlayer[player]
	if not r or not car or car.dnf or car.finished then
		return false, "Not in a race"
	end
	if car.bicycle then
		return false, "Bicycles don't wear their tyres" -- Tyres.BIKE_WEAR: no traction to set
	end
	car.traction = math.clamp(Tyres.FULL - pct, Tyres.FLOOR, Tyres.FULL)
	local model = VehicleService.active(player)
	if model and model:GetAttribute("Mode") == "Race" then
		syncTyres(r, car, model)
	end
	return true, ("Traction %d%%"):format(math.floor(car.traction + 0.5))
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

	pitWindow = PitLane.window()
	PitService.init()

	workspace:SetAttribute("RaceState", States.Idle)
	workspace:SetAttribute("RaceLit", 0)
	setEntrants(0)

	Net.func("JoinRace").OnServerInvoke = joinRace
	Net.func("LeaveRace").OnServerInvoke = leaveRace
	Net.func("GoToRace").OnServerInvoke = goToRace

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
	PlayerData.onLeaving(settleLeaver)
	Players.PlayerRemoving:Connect(function(player)
		if entered[player] then
			entered[player] = nil
			setEntrants(math.max(0, enteredCount - 1))
		end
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
		firstDelay = math.max(devFirst, Races.ENTRY_LEAD + 10)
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
			local r = race
			-- (not during the AI run-out, which drives the cars ahead of the clock: runOutAI)
			if r and not r.quiet then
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
