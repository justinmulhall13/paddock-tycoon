--!strict
-- Lap timing for owners on their own track, on foot or in a vehicle (Mode "Plot" only; GP circuit
-- laps are timed by RaceService). Progress is tracked as
-- in-order advancement along the track spline (10 Hz), so cutting the infield voids the lap.
-- Also owns character setup: run speed from shoes/passes and the "Character" collision group.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Economy = require(Shared.Config.Economy)
local LapTimes = require(Shared.Config.LapTimes)
local Progress = require(Shared.Config.Progress)
local Vehicles = require(Shared.Config.Vehicles)
local TrackPath = require(Shared.Track.TrackPath)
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
local LOST_MARGIN = 2.5 -- times the track width before tracking pauses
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
	streak: number,
	splits: { number },
	sectorBest: { [string]: { number } },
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
		streak = 0,
		splits = {},
		sectorBest = {},
	}
end

-- The thing being timed: the player's own vehicle if seated in it, else the character root.
-- On foot the top speed is the sprint speed once it is unlocked: the client sets the sprinting
-- WalkSpeed locally (it never replicates), so sprinted laps must not read as cuts or exploits.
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
			if v and chassis then
				return chassis, id, v.vmax
			end
		end
		return nil, "Foot", 0
	end
	return root, "Foot", Progress.runSpeed(hum.WalkSpeed, derived.canSprint, true)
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
	st.splits = {}
end

local function trackKey(path: TrackPath.Path, mode: string): string
	return path.track.id .. "/" .. mode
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
	local key = trackKey(path, st.mode)
	local prev = d.bestLaps[key]
	local isBest = prev == nil or t < prev
	if isBest then
		d.bestLaps[key] = t
		PlayerData.patch(player, "bestLaps")
	end
	-- track record across every vehicle on this layout
	local record = true
	for k, bt in d.bestLaps do
		if k ~= key and string.sub(k, 1, #path.track.id + 1) == path.track.id .. "/" and bt <= t then
			record = false
		end
	end
	record = record and isBest
	PlayerData.patch(player, "stats")
	Net.event("Lap"):FireClient(player, {
		time = t,
		cash = math.floor(cash + 0.5),
		best = d.bestLaps[key],
		delta = if prev then t - prev else nil,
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
		st.idx = nil
		resetLap(st)
		return
	end
	local pos = part.Position
	if not Plots.contains(plot, pos) then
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
	if dist > width * LOST_MARGIN then
		-- wandered off into the infield or paddock: the lap in progress is void
		st.idx = nil
		st.valid = false
		return
	end
	if dist > width / 2 + CLEAN_MARGIN then
		st.clean = false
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
		elseif st.timing and not st.valid then
			Net.event("Notify"):FireClient(player, "Lap not counted: stay on the track!", "Bad")
			st.streak = 0
		end
		st.timing = true
		st.lapStart = now
		st.progress = idx - 1
		st.valid = true
		st.clean = true
		st.splits = {}
		return
	end
	-- sector splits
	if st.timing and st.valid then
		for k, si in path.sectorIndex do
			if #st.splits == k - 1 and st.progress >= si - 1 then
				local split = now - st.lapStart
				local bestKey = trackKey(path, mode)
				local bests = st.sectorBest[bestKey]
				if not bests then
					bests = {}
					st.sectorBest[bestKey] = bests
				end
				local sectorTime = split - (st.splits[k - 1] or 0)
				local prevBest = bests[k]
				if prevBest == nil or sectorTime < prevBest then
					bests[k] = sectorTime
				end
				table.insert(st.splits, split)
				Net.event("Sector"):FireClient(player, {
					index = k,
					time = sectorTime,
					delta = if prevBest then sectorTime - prevBest else nil,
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
