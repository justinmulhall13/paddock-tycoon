--!strict
-- Lap timing for owners on their own track, on foot or in a vehicle (Mode "Plot" only; GP circuit
-- laps are timed by RaceService). Progress is tracked as
-- in-order advancement along the track spline (10 Hz): a jump ahead or wandering far off the
-- track voids the lap, and a lap that left the track (past the edge, cuts included) still pays but
-- is not clean, so it keeps no streak and sets no lap or sector best.
-- Also owns character setup: run speed from shoes/passes and the "Character" collision group, and
-- on the Dirt Track the cornering cap on foot (Track/FootPace).
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Economy = require(Shared.Config.Economy)
local LapTimes = require(Shared.Config.LapTimes)
local Progress = require(Shared.Config.Progress)
local Vehicles = require(Shared.Config.Vehicles)
local TrackPath = require(Shared.Track.TrackPath)
local FootPace = require(Shared.Track.FootPace)
local LapRecord = require(Shared.Util.LapRecord)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local PlotBuild = require(script.Parent.PlotBuild)
local RewardService = require(script.Parent.RewardService)

local Laps = {}

local TICK = 0.1
local WRAP_WINDOW = 18 -- frames either side of the line that count as "at the line"
local MIN_PROGRESS = 0.9 -- fraction of the lap that must be covered in order
local CLEAN_MARGIN = 3 -- studs past the track edge before a lap stops being clean
-- On foot round the Dirt Track, FootPace's limits replace CLEAN_MARGIN. They start once the
-- runner has been on the dirt since the line (the spawn and the pads sit off it, so crossing the
-- line from the spawn or walking past it is not a lap off the track). A runner who never gets on
-- the dirt before the first bend has left the track all the same.
local LOST_MARGIN = 2.5 -- times the track width before tracking pauses
-- FootPace's cornering cap: under PACE_MIN_SPEED (studs/s), or moving across the track rather
-- than along it (under PACE_ALONG of the speed), the runner is left alone.
local PACE_MIN_SPEED = 4
local PACE_ALONG = 0.6
local LAP_FLOOR = 0.75 -- fastest countable lap, as a fraction of the ideal (skill 1) lap

type State = {
	path: TrackPath.Path?,
	idx: number?,
	mode: string, -- "Foot" or a vehicle id
	timing: boolean,
	lapStart: number,
	progress: number,
	valid: boolean,
	clean: boolean,
	onDirt: boolean, -- on foot round the Dirt Track: been on the dirt since the line
	offFor: number, -- ... seconds of the current step off the dirt (FootPace.buffer)
	offTotal: number, -- ... seconds off the dirt this lap
	streak: number,
	splits: { number },
	sectorBest: { [string]: { number } },
	pace: number?, -- the cornering cap's run speed while it holds a runner back, else nil
}

local states: { [Player]: State } = {}

local function newState(): State
	return {
		path = nil,
		idx = nil,
		mode = "Foot",
		timing = false,
		lapStart = 0,
		progress = 0,
		valid = true,
		clean = true,
		onDirt = false,
		offFor = 0,
		offTotal = 0,
		streak = 0,
		splits = {},
		sectorBest = {},
		pace = nil,
	}
end

-- The thing being timed: the player's own vehicle if seated in it, else the character root.
-- On foot the top speed is the sprint speed once it is unlocked: the client sets the sprinting
-- WalkSpeed locally (it never replicates), so sprinted laps must not read as cuts or exploits.
-- It comes from the shoes, not the walk speed the cornering cap may have lowered for a bend.
local function subject(player: Player, derived: Progress.Derived): (BasePart?, string, number)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not hum or not root or hum.Health <= 0 then
		return nil, "Foot", 0
	end
	local seat = hum.SeatPart
	if seat then
		local vehicle = seat:FindFirstAncestorWhichIsA("Model")
		-- only plot driving is timed here; race cars belong to RaceService
		if
			vehicle
			and vehicle:GetAttribute("IsVehicle")
			and vehicle:GetAttribute("OwnerUserId") == player.UserId
			and vehicle:GetAttribute("Mode") == "Plot"
		then
			local id = vehicle:GetAttribute("VehicleId") :: string
			local v = Vehicles.ById[id]
			local chassis = vehicle.PrimaryPart
			-- (the helicopter never laps: it flies over the track, it doesn't race round it; nor does
			-- the flying car in flight, which could skim the bends: only its laps on the ground count)
			if v and chassis and not v.heli and vehicle:GetAttribute("Flying") ~= true then
				return chassis, id, v.vmax
			end
		end
		return nil, "Foot", 0
	end
	return root, "Foot", Progress.runSpeed(math.max(hum.WalkSpeed, Laps.walkSpeed(player)), derived.canSprint, true)
end

function Laps.walkSpeed(player: Player): number
	local s = PlayerData.get(player)
	if not s then
		return Progress.BASE_WALK
	end
	return Progress.walkSpeed(s.derived, s.passes.TurboShoes == true)
end

local function applyWalkSpeed(player: Player)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if hum then
		hum.WalkSpeed = Laps.walkSpeed(player)
	end
end

local function resetLap(st: State)
	st.timing = false
	st.progress = 0
	st.valid = true
	st.clean = true
	st.onDirt = false
	st.offFor, st.offTotal = 0, 0
	st.splits = {}
end

-- Frame index of the first bend after the start line (FootPace.BEND), per path.
local firstBends: { [TrackPath.Path]: number } = setmetatable({}, { __mode = "k" }) :: any
local function firstBend(path: TrackPath.Path): number
	local hit = firstBends[path]
	if hit then
		return hit
	end
	local at = #path.frames
	for i, f in path.frames do
		if math.abs(f.curvature) > FootPace.BEND then
			at = i
			break
		end
	end
	firstBends[path] = at
	return at
end

-- Gives a runner held back by the cornering cap their full run speed again.
local function releasePace(player: Player, st: State)
	if st.pace then
		st.pace = nil
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			hum:SetAttribute(Progress.PACE_ATTR, nil)
		end
	end
end

-- The cornering cap on foot round the Dirt Track (Track/FootPace). The server works out the run
-- speed allowed and puts it on the Humanoid (Progress.PACE_ATTR); the client's sprint
-- (Controllers/Sprint) runs at the walk speed, or the sprint speed while Shift is held, never above
-- that cap. Only while on the dirt or just off it and running along the track. The cap can drop at
-- once (it already brakes ahead of each bend) but rises again at FootPace.ACCEL.
-- (Until 2026-11-22 the server lowered the walk speed instead and guessed from the runner's speed
-- whether they were sprinting. Under the cap a sprint and a walk run at the same speed, so the
-- guess flipped every tick round each bend and the walk speed it wrote flipped with it: holding
-- Shift surged in and out of the sprint, the owner's "goes in and out of it".)
local function footPace(player: Player, st: State, hum: Humanoid, root: BasePart, path: TrackPath.Path, idx: number, lat: number, over: number, canSprint: boolean)
	local walk = Laps.walkSpeed(player)
	local top = Progress.runSpeed(walk, canSprint, true)
	local v = root.AssemblyLinearVelocity
	local flat = Vector3.new(v.X, 0, v.Z)
	local speed = flat.Magnitude
	local f = path.frames[idx]
	local along = flat:Dot(f.forward)
	local limit = math.huge
	if over <= FootPace.VOID and speed > PACE_MIN_SPEED and math.abs(along) >= PACE_ALONG * speed then
		limit = FootPace.ahead(path.frames, idx, if along >= 0 then 1 else -1, lat, speed, path.spacing)
	end
	local pace = math.min(top, limit, (st.pace or top) + FootPace.ACCEL * TICK)
	if pace >= top - 0.05 then
		releasePace(player, st)
		return
	end
	st.pace = pace
	local shown = hum:GetAttribute(Progress.PACE_ATTR)
	if type(shown) ~= "number" or math.abs(shown - pace) > 0.05 then
		hum:SetAttribute(Progress.PACE_ATTR, pace)
	end
end

-- Lap bests, records and sector bests are kept per track layout, whatever the vehicle (owner,
-- 2026-11-22: "the track record should be per track not per car").
local function trackKey(path: TrackPath.Path): string
	return path.track.id
end

local function completeLap(player: Player, st: State, path: TrackPath.Path, now: number, vmax: number)
	local s = PlayerData.get(player)
	local plot = Plots.of(player)
	if not s or not plot then
		return
	end
	local t = now - st.lapStart
	-- the generated ideal lap where the table has one; Foot and the flying car keep the vmax floor
	local row = if st.mode ~= "Foot" then LapTimes.Plot[path.tier] else nil
	local ideal = row and row[st.mode]
	local minTime = if ideal then ideal * LAP_FLOOR else Economy.minLapTime(path.length, math.max(vmax, 1))
	if t < minTime then
		return -- impossible lap (teleport or exploit): ignore silently
	end
	st.streak = if st.clean then st.streak + 1 else 0
	local streakMult = Economy.streakMult(st.streak)
	local cash = Economy.lapCash(path.track.lapBase, Progress.lapMult(st.mode, s.derived), s.derived.bonusPct, PlayerData.globalMult(player), streakMult)
	PlayerData.addCash(player, cash)
	local d = s.data
	d.stats.laps += 1
	if st.clean then
		d.stats.cleanLaps += 1
	end
	local key = trackKey(path)
	local prev = d.bestLaps[key]
	-- the track record on this layout, in any vehicle or on foot, judged in the whole milliseconds
	-- the HUD shows (Util/LapRecord): the lap that is a record is the one that changes the best.
	-- Only a clean lap can be one: the insides of the bends are open, so a lap that cut them over
	-- the kerbs and grass (still inside LOST_MARGIN) is shorter and must not hold the record.
	local verdict = LapRecord.judge(prev, t)
	local record = st.clean and verdict.record
	if record then
		d.bestLaps[key] = verdict.time
		d.bestLapCars[key] = st.mode
		PlayerData.patch(player, "bestLapCars")
		PlayerData.patch(player, "bestLaps")
	end
	PlayerData.patch(player, "stats")
	Net.event("Lap"):FireClient(player, {
		time = verdict.time,
		cash = math.floor(cash + 0.5),
		best = d.bestLaps[key],
		delta = verdict.delta,
		streak = st.streak,
		clean = st.clean,
		sectors = st.splits,
		record = record,
		vehicle = st.mode,
	})
	if record and prev ~= nil then
		Net.event("Celebrate"):FireClient(player, "Record", path.track.id)
		plot.model:SetAttribute("RecordAt", workspace:GetServerTimeNow())
	end
	PlotBuild.writeTower(plot)
	RewardService.check(player)
end

local function step(player: Player, st: State, now: number)
	local plot = Plots.of(player)
	local s = PlayerData.get(player)
	if not plot or not s then
		return
	end
	local part, mode, vmax = subject(player, s.derived)
	if not part then
		releasePace(player, st)
		st.idx = nil
		resetLap(st)
		return
	end
	local pos = part.Position
	if not Plots.contains(plot, pos) then
		releasePace(player, st)
		st.idx = nil
		resetLap(st)
		return
	end
	local path = TrackPath.get(plot.origin, s.derived.trackTier)
	if st.path ~= path or st.mode ~= mode then
		st.path = path
		st.mode = mode
		st.idx = nil
		resetLap(st)
	end
	local n = #path.frames
	local idx, dist = TrackPath.nearest(path, pos, st.idx)
	local width = path.track.width
	local footDirt = mode == "Foot" and path.tier == 0
	if dist > width * LOST_MARGIN then
		-- wandered off into the infield or paddock: the lap in progress is void
		releasePace(player, st)
		st.idx = nil
		st.valid = false
		return
	end
	if not footDirt and dist > width / 2 + CLEAN_MARGIN then
		st.clean = false
	end
	local footOver: number? = nil
	if footDirt then
		local f = path.frames[idx]
		local lat = (pos - f.position):Dot(f.right)
		local over = math.abs(lat) - width / 2
		footOver = over
		local hum = part.Parent and part.Parent:FindFirstChildOfClass("Humanoid")
		if hum then
			footPace(player, st, hum, part, path, idx, lat, over, s.derived.canSprint)
		end
		-- +curvature turns right, towards +right: the inside of the bend
		local inside = math.abs(f.curvature) > FootPace.BEND and lat * f.curvature > 0
		if over <= FootPace.CLEAN then
			st.onDirt = true
		end
		if st.onDirt and over > FootPace.CLEAN then
			st.clean = false
		end
		-- void: off the dirt (into a bend's infield past INSIDE, or past VOID once on it) for longer
		-- than the step-off buffer allows, a real cut past the hard limits, or never on the dirt
		-- after the line
		local off, hard = FootPace.offTrack(over, inside)
		if not inside and not st.onDirt then
			off, hard = false, false -- (the spawn and the pads sit off the dirt: see `never`)
		end
		local void
		st.offFor, st.offTotal, void = FootPace.buffer(st.offFor, st.offTotal, off, hard, TICK)
		local never = not st.onDirt and st.timing and st.progress > firstBend(path)
		if void or never then
			st.valid = false
		end
	else
		releasePace(player, st)
	end
	local last = st.idx
	st.idx = idx
	if not last then
		return
	end
	local delta = idx - last
	if delta > n / 2 then
		delta -= n
	elseif delta < -n / 2 then
		delta += n
	end
	-- the most a legit runner/driver can advance in one tick (with slack for frame snapping)
	local maxAdvance = math.ceil((vmax * 1.6 * TICK) / path.spacing) + 4
	if delta > maxAdvance then
		st.valid = false -- jumped ahead along the lap: a cut or a teleport
	end
	local crossed = last > n - WRAP_WINDOW and idx <= WRAP_WINDOW and delta > 0
	local crossedBack = idx > n - WRAP_WINDOW and last <= WRAP_WINDOW and delta < 0
	if crossedBack then
		st.progress -= n -- reversing over the line undoes the lap
	end
	st.progress += delta
	if crossed then
		if st.timing and st.valid and st.progress >= n * MIN_PROGRESS then
			completeLap(player, st, path, now, vmax)
		elseif st.timing and not st.valid and st.progress >= n * MIN_PROGRESS then
			-- only a lap that really went round; walking back and forth over the line is not one
			Net.event("Notify"):FireClient(player, "Lap not counted: stay on the track!", "Bad")
			st.streak = 0
			Net.event("LapVoid"):FireClient(player) -- the HUD's clean streak goes back to 0 too
		end
		st.timing = true
		st.lapStart = now
		st.progress = idx - 1
		st.valid = true
		st.clean = true
		st.onDirt = footOver ~= nil and footOver <= FootPace.CLEAN
		st.offFor, st.offTotal = 0, 0
		st.splits = {}
		return
	end
	-- sector splits
	if st.timing and st.valid then
		for k, si in path.sectorIndex do
			if #st.splits == k - 1 and st.progress >= si - 1 then
				local split = now - st.lapStart
				local bestKey = trackKey(path)
				local bests = st.sectorBest[bestKey]
				if not bests then
					bests = {}
					st.sectorBest[bestKey] = bests
				end
				local sectorTime = split - (st.splits[k - 1] or 0)
				local prevBest = bests[k]
				-- (a sector run off the track, a cut included, is timed but is no best)
				if st.clean and (prevBest == nil or sectorTime < prevBest) then
					bests[k] = sectorTime
				end
				table.insert(st.splits, split)
				Net.event("Sector"):FireClient(player, {
					index = k,
					time = sectorTime,
					delta = if prevBest then sectorTime - prevBest else nil,
					clean = st.clean,
				})
			end
		end
	end
end

local function setupCharacter(player: Player, char: Model)
	for _, d in char:GetDescendants() do
		if d:IsA("BasePart") then
			d.CollisionGroup = "Character"
		end
	end
	char.DescendantAdded:Connect(function(d)
		if d:IsA("BasePart") then
			d.CollisionGroup = "Character"
		end
	end)
	local hum = char:WaitForChild("Humanoid", 5) :: Humanoid?
	if hum then
		hum.WalkSpeed = Laps.walkSpeed(player)
	end
	local st = states[player]
	if st then
		-- the new humanoid starts at the full run speed (no cap on it)
		st.pace = nil
		st.idx = nil
		resetLap(st)
	end
end

function Laps.init()
	local function onPlayer(player: Player)
		states[player] = newState()
		player.CharacterAdded:Connect(function(char)
			setupCharacter(player, char)
		end)
		if player.Character then
			task.spawn(setupCharacter, player, player.Character)
		end
	end
	Players.PlayerAdded:Connect(onPlayer)
	for _, p in Players:GetPlayers() do
		onPlayer(p)
	end
	Players.PlayerRemoving:Connect(function(p)
		states[p] = nil
	end)
	PlayerData.Changed:Connect(function(player: Player, key: string)
		if key == "derived" or key == "passes" then
			applyWalkSpeed(player)
		end
	end)
	PlayerData.Loaded:Connect(function(player: Player)
		applyWalkSpeed(player)
	end)
	task.spawn(function()
		while true do
			task.wait(TICK)
			local now = workspace:GetServerTimeNow()
			for player, st in states do
				local ok, err = pcall(step, player, st, now)
				if not ok then
					warn("[Laps] " .. tostring(err))
				end
			end
		end
	end)
end

return Laps
