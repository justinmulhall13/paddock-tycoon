--!strict
-- Ambient sound, client side.
--
--   Music  Two zones, each a shuffled playlist (Util/Playlist): Sounds.MusicPaddock around the
--          plots, promenades and plaza; Sounds.MusicRace while a race is on (RaceState
--          Grid..Finishing) for entrants and for anyone inside the circuit zone. The zones
--          cross-fade (equal power, MUSIC_FADE seconds) through a "Music" SoundGroup whose volume
--          follows settings.music; ducked a little while driving. Within a zone, each track
--          cross-fades into the next as it ends (TRACK_FADE), never the same track twice running.
--          A track that has not loaded after LOAD_TIMEOUT seconds is skipped for the session. A
--          zone that falls silent pauses where it is; back within RESUME_WINDOW it resumes,
--          after longer it moves on to its next track (the rotation carries on, it never
--          restarts from the first track).
--   Crowd  Sounds.Crowd from every grandstand in Config/Circuit.Stands (the data
--          Build/Circuit builds the stands from). Each stand is a line source: its emitter
--          slides along the seating to the point nearest the listener. A murmur between races,
--          a roar during them, and a swell at lights out and at the flag.
--   Drone  A distant engine drone during races: two filtered engine loops that ride with the
--          race leader and the middle of the pack along the circuit (RaceUpdate), pitched by
--          their speed and faded out close up, where the cars' own engines take over.
--
-- Crowd and drone play through the shared Sfx SoundGroup (settings.sfx) when UI/Sfx exists;
-- otherwise they scale by settings.sfx themselves.
--
-- API: Ambience.init()
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Sounds = require(Shared.Config.Sounds)
local World = require(Shared.Config.World)
local TrackPath = require(Shared.Track.TrackPath)
local Playlist = require(Shared.Util.Playlist)
local Net = require(Shared.Net.Net)
local State = require(script.Parent.Parent.State)
local DayNight = require(script.Parent.DayNight)

local Ambience = {}

local player = Players.LocalPlayer
local S = Races.States

local RATE = 10 -- Hz

local MUSIC_FADE = 3 -- seconds for a full cross-fade between the zones
local PADDOCK_LEVEL = 0.4
local RACE_LEVEL = 0.42
local TRACK_FADE = 4 -- seconds: one track into the next within a zone
local LOAD_TIMEOUT = 12 -- seconds a track may take to load before it is skipped
local RETRY_ALL = 90 -- seconds before a zone whose every track failed tries them all again
local RESUME_WINDOW = 25 -- a zone silent for longer moves on to its next track
local DRIVE_DUCK = 0.7
local DEFAULT_MUSIC = 0.5
local CIRCUIT_MARGIN = 20 -- studs past the circuit zone that still count as "at the race" ...
local CIRCUIT_EXIT = 45 -- ... and how far past it the listener must go before the paddock music returns
-- (the main grandstands' back rows sit at |z| ~373, so a seated spectator's camera is often just
-- outside |z| 375; the margin and the hysteresis keep the race music from flapping there)

local CROWD_IDLE = 0.2
local CROWD_RACE = 0.5
local CROWD_SWELL = 0.45
local SWELL_TIME = 2.5 -- e-folding time of a swell, seconds
local CROWD_NIGHT = 0.85
local CROWD_MIN = 30
local CROWD_MAX = 420
local CROWD_HEIGHT = 11
local CROWD_SLEW = 0.6 -- volume units per second

local DRONE_LOW = 0.5
local DRONE_HIGH = 0.26
local DRONE_NEAR = 70 -- silent closer than this to the emitter ...
local DRONE_FAR = 240 -- ... full beyond this
local DRONE_MIN = 90
local DRONE_MAX = 1700
local DRONE_STALE = 3 -- seconds without RaceUpdate before the drone fades
local DRONE_FADE = 0.5 -- level units per second
local DRONE_EXTRAPOLATE = 0.75
local DRONE_REF_SPEED = 150 -- studs/s that maps to the top of the pitch range
local DRONE_OWN_RACE = 0.5 -- level while the listener is racing (their own engine is loud)

local started = false
local rng = Random.new()

------------------------------------------------------------------------------------------------
-- Helpers

local function num(v: any): number?
	if type(v) == "number" and v == v and v < math.huge and v > -math.huge then
		return v
	end
	return nil
end

local function smoothstep(e0: number, e1: number, x: number): number
	local t = math.clamp((x - e0) / (e1 - e0), 0, 1)
	return t * t * (3 - 2 * t)
end

local function approach(v: number, target: number, step: number): number
	if v < target then
		return math.min(v + step, target)
	end
	return math.max(v - step, target)
end

local function raceState(): string
	local s = workspace:GetAttribute("RaceState")
	return if type(s) == "string" then s else S.Idle
end

local function isRaceOn(s: string): boolean
	return s == S.Grid or s == S.Lights or s == S.Racing or s == S.Finishing
end

local function entered(): boolean
	local id = workspace:GetAttribute("RaceId")
	local mine = player:GetAttribute("RaceEntered")
	return id ~= nil and mine ~= nil and mine == id
end

local function listener(): Vector3
	local cam = workspace.CurrentCamera
	return if cam then cam.CFrame.Position else Vector3.zero
end

local function inCircuitZone(p: Vector3, margin: number): boolean
	return math.abs(p.X) <= World.CIRCUIT_HALF_X + margin and math.abs(p.Z) <= World.CIRCUIT_HALF_Z + margin
end

-- settings.music / settings.sfx from the replicated profile (0..1)
local musicSetting = DEFAULT_MUSIC
local sfxSetting = 1
local function readSettings()
	local settings = State.get("settings")
	if type(settings) == "table" then
		musicSetting = math.clamp(num(settings.music) or DEFAULT_MUSIC, 0, 1)
		sfxSetting = math.clamp(num(settings.sfx) or 1, 0, 1)
	end
end

-- Modules owned by other builders, loaded protected so their failures never silence the world.
local function tryRequire(parent: Instance?, name: string): any
	local mod = parent and parent:FindFirstChild(name)
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and type(res) == "table" then
			return res
		end
	end
	return nil
end

local driveModule: any = nil
local driveTried = false
local function driving(): boolean
	if not driveTried then
		driveTried = true
		driveModule = tryRequire(script.Parent, "DriveController")
	end
	if driveModule and type(driveModule.active) == "function" then
		local ok, res = pcall(driveModule.active)
		return ok and res == true
	end
	return false
end

local circuitModule: any = nil
local circuitTried = false
local circuitPath: TrackPath.Path? = nil
local function circuit(): any
	if not circuitTried then
		circuitTried = true
		circuitModule = tryRequire(Shared:FindFirstChild("Track"), "CircuitPath")
		if circuitModule and type(circuitModule.get) == "function" then
			local ok, path = pcall(circuitModule.get)
			if ok and type(path) == "table" then
				circuitPath = path :: TrackPath.Path
			end
		end
	end
	return circuitModule
end

local function sfxGroup(): SoundGroup?
	local sfx = tryRequire(script.Parent.Parent:FindFirstChild("UI"), "Sfx")
	if sfx and type(sfx.group) == "function" then
		-- Sfx.init() is idempotent; without it the group never follows settings.sfx
		if type(sfx.init) == "function" then
			pcall(sfx.init)
		end
		local ok, g = pcall(sfx.group)
		if ok and typeof(g) == "Instance" and g:IsA("SoundGroup") then
			return g
		end
	end
	return nil
end

local function newSound(name: string, id: string, parent: Instance, group: SoundGroup?): Sound
	local s = Instance.new("Sound")
	s.Name = name
	s.SoundId = id
	s.Looped = true
	s.Volume = 0
	s.SoundGroup = group
	s.Parent = parent
	return s
end

local function setPlaying(s: Sound, on: boolean)
	if on and not s.IsPlaying then
		if s.IsPaused then
			s:Resume()
		else
			s:Play()
		end
	elseif not on and s.IsPlaying then
		s:Pause()
	end
end

------------------------------------------------------------------------------------------------
-- Music

-- A zone's two decks: the current track and the one fading out behind it.
type Deck = {
	sound: Sound,
	track: number?, -- playlist index loaded on this deck
	gain: number, -- 0..1 track fade, shaped equal-power into the volume
	target: number,
	waiting: boolean, -- loading; plays once loaded
	waited: number, -- seconds spent loading while the zone was audible
	ended: boolean,
}
type Channel = {
	tracks: { string },
	list: Playlist.Playlist,
	decks: { Deck },
	cur: number, -- index into decks
	silent: boolean,
	silentFor: number,
	retry: number, -- seconds until every failed track is tried again (when none is playable)
}

local musicGroup: SoundGroup? = nil
local paddock: Channel? = nil
local raceChannel: Channel? = nil
local mix = 0 -- 0 = paddock music, 1 = race music
local duck = 1
local atRace = false -- listener counts as at the circuit (with hysteresis)

local function trackList(v: any): { string }
	local out = {}
	if type(v) == "table" then
		for _, id in v do
			if type(id) == "string" and id ~= "" then
				table.insert(out, id)
			end
		end
	elseif type(v) == "string" then
		table.insert(out, v)
	end
	return out
end

local function newChannel(name: string, tracks: { string }, group: SoundGroup): Channel
	local decks = {}
	for k = 1, 2 do
		local s = newSound(name .. k, "", group, group)
		s.Looped = false
		local deck: Deck = { sound = s, track = nil, gain = 0, target = 0, waiting = false, waited = 0, ended = false }
		s.Ended:Connect(function()
			deck.ended = true
		end)
		table.insert(decks, deck)
	end
	return {
		tracks = tracks,
		list = Playlist.new(#tracks, function(n: number): number
			return rng:NextInteger(1, n)
		end),
		decks = decks,
		cur = 1,
		silent = true,
		silentFor = math.huge,
		retry = 0,
	}
end

-- Load the zone's next track onto deck d (it plays once loaded).
local function load(ch: Channel, d: Deck)
	d.sound:Stop()
	d.gain, d.target, d.ended, d.waited = 0, 0, false, 0
	local i = Playlist.next(ch.list)
	d.track = i
	d.waiting = i ~= nil
	if i then
		d.sound.SoundId = ch.tracks[i]
	else
		d.sound.SoundId = ""
		ch.retry = RETRY_ALL
	end
end

-- Move on: the current track fades out behind the next one, dealt onto the idle deck.
local function advance(ch: Channel)
	ch.decks[ch.cur].target = 0
	ch.cur = 3 - ch.cur
	load(ch, ch.decks[ch.cur])
end

-- The current track did not load: drop it for the session and load the next in its place (the
-- other deck may still be fading out the track before it).
local function skip(ch: Channel, d: Deck)
	if d.track then
		Playlist.markFailed(ch.list, d.track)
	end
	load(ch, d)
end

local function updateChannel(ch: Channel, dt: number, volume: number)
	if volume <= 0.002 then
		for _, d in ch.decks do
			d.sound.Volume = 0
			if d.sound.IsPlaying then
				d.sound:Pause()
			end
		end
		if not ch.silent then
			ch.silent = true
			ch.silentFor = 0
		end
		ch.silentFor += dt
		return
	end
	if ch.silent then
		ch.silent = false
		if ch.decks[ch.cur].track == nil or ch.silentFor > RESUME_WINDOW then
			-- back after a long break: the next track from its start, the old one dropped
			for _, d in ch.decks do
				d.sound:Stop()
				d.gain, d.target = 0, 0
			end
			advance(ch)
		end
	end

	local d = ch.decks[ch.cur]
	if d.track == nil then
		ch.retry -= dt
		if ch.retry <= 0 and #ch.tracks > 0 then
			Playlist.resetFailed(ch.list)
			advance(ch)
			d = ch.decks[ch.cur]
		end
	end
	if d.waiting then
		local fresh = d.waited == 0 -- the SoundId was set this tick; IsLoaded may not have reset yet
		d.waited += dt
		if not fresh and d.sound.IsLoaded then
			if d.sound.TimeLength > 0 then
				d.waiting = false
				d.target = 1
				d.sound.TimePosition = 0
				d.sound:Play()
			else
				skip(ch, d)
			end
		elseif d.waited > LOAD_TIMEOUT then
			skip(ch, d)
		end
	elseif d.track ~= nil then
		local len = d.sound.TimeLength
		if d.ended or (len > TRACK_FADE * 3 and d.sound.TimePosition >= len - TRACK_FADE) then
			advance(ch)
		end
	end

	for k, deck in ch.decks do
		deck.gain = approach(deck.gain, deck.target, dt / TRACK_FADE)
		local current = k == ch.cur
		local want = not deck.waiting and not deck.ended and deck.track ~= nil and (current or deck.gain > 0)
		deck.sound.Volume = volume * math.sin(deck.gain * math.pi / 2)
		if want and not deck.sound.IsPlaying then
			if deck.sound.IsPaused then
				deck.sound:Resume()
			else
				deck.sound:Play()
			end
		elseif not want and not current and deck.sound.IsPlaying then
			deck.sound:Stop()
		end
	end
end

local function buildMusic()
	local existing = SoundService:FindFirstChild("Music")
	local group: SoundGroup
	if existing and existing:IsA("SoundGroup") then
		group = existing
	else
		group = Instance.new("SoundGroup")
		group.Name = "Music"
		group.Parent = SoundService
	end
	musicGroup = group
	paddock = newChannel("MusicPaddock", trackList(Sounds.MusicPaddock), group)
	raceChannel = newChannel("MusicRace", trackList(Sounds.MusicRace), group)
end

local function updateMusic(dt: number, state: string, here: Vector3)
	local group, a, b = musicGroup, paddock, raceChannel
	if not group or not a or not b then
		return
	end
	local raceOn = isRaceOn(state)
	atRace = raceOn and inCircuitZone(here, if atRace then CIRCUIT_EXIT else CIRCUIT_MARGIN)
	local wantRace = raceOn and (entered() or atRace)
	mix = approach(mix, if wantRace then 1 else 0, dt / MUSIC_FADE)
	duck = approach(duck, if driving() then DRIVE_DUCK else 1, dt / 1.5)
	group.Volume = musicSetting
	local muted = musicSetting <= 0.001
	local va = if muted then 0 else math.cos(mix * math.pi / 2) * PADDOCK_LEVEL * duck
	local vb = if muted then 0 else math.sin(mix * math.pi / 2) * RACE_LEVEL * duck
	updateChannel(a, dt, va)
	updateChannel(b, dt, vb)
end

------------------------------------------------------------------------------------------------
-- Crowd

type Stand = { a: Vector3, b: Vector3, att: Attachment, sound: Sound, volume: number }
local stands: { Stand } = {}
local excite = 0
local lastState = ""

local function addStand(a: Vector3, b: Vector3, group: SoundGroup?)
	local att = Instance.new("Attachment")
	att.Name = "Crowd"
	att.Parent = workspace.Terrain
	att.WorldPosition = (a + b) / 2
	local s = newSound("Crowd", Sounds.Crowd, att, group)
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.RollOffMinDistance = CROWD_MIN
	s.RollOffMaxDistance = CROWD_MAX
	s.PlaybackSpeed = rng:NextNumber(0.95, 1.05)
	table.insert(stands, { a = a, b = b, att = att, sound = s, volume = 0 })
end

local function buildCrowd(group: SoundGroup?)
	local cfg = tryRequire(Shared:FindFirstChild("Config"), "Circuit")
	if cfg and type(cfg.Stands) == "table" then
		for _, s in cfg.Stands do
			local x = if type(s) == "table" then num(s.x) else nil
			local z = if type(s) == "table" then num(s.z) else nil
			local length = if type(s) == "table" then num(s.length) else nil
			if x and z and length then
				local fx, fz = num(s.fx) or 0, num(s.fz) or 1
				local depth = num(s.depth) or 25
				local facing = Vector3.new(fx, 0, fz)
				local along = Vector3.new(fz, 0, -fx)
				local centre = Vector3.new(x, CROWD_HEIGHT, z) - facing * (depth / 2)
				addStand(centre - along * (length / 2), centre + along * (length / 2), group)
			end
		end
	end
	if #stands == 0 then
		-- the main straight's south side, per the spec, if the circuit config is unavailable
		addStand(Vector3.new(-700, CROWD_HEIGHT, -360), Vector3.new(700, CROWD_HEIGHT, -360), group)
	end
end

local function updateCrowd(dt: number, state: string, here: Vector3)
	if state ~= lastState then
		if state == S.Finishing or (state == S.Results and lastState ~= S.Finishing) then
			excite = math.max(excite, 0.9)
		end
		lastState = state
	end
	excite *= math.exp(-dt / SWELL_TIME)
	local racing = state == S.Racing or state == S.Finishing
	local base = if racing then CROWD_RACE elseif isRaceOn(state) then (CROWD_IDLE + CROWD_RACE) / 2 else CROWD_IDLE
	local target = (base + excite * CROWD_SWELL) * (if DayNight.isNight() then CROWD_NIGHT else 1)
	local scale = if stands[1] and stands[1].sound.SoundGroup then 1 else sfxSetting
	for _, st in stands do
		local ab = st.b - st.a
		local t = math.clamp((here - st.a):Dot(ab) / ab:Dot(ab), 0, 1)
		local p = st.a + ab * t
		st.att.WorldPosition = p
		local audible = (p - here).Magnitude < CROWD_MAX + 60 and scale > 0.001
		st.volume = approach(st.volume, if audible then target else 0, CROWD_SLEW * dt)
		st.sound.Volume = st.volume * scale
		setPlaying(st.sound, st.volume > 0.002)
	end
end

------------------------------------------------------------------------------------------------
-- Engine drone

type Drone = {
	att: Attachment,
	low: Sound,
	high: Sound,
	dist: number,
	speed: number,
	at: number, -- os.clock() of the last distance sample
	known: boolean,
	level: number,
	wobble: number,
}
local drones: { Drone } = {}
local droneRace: number? = nil
local lastUpdate = -math.huge
local gridPos: Vector3? = nil -- where the grid revs before lights out

local function gridPosition(): Vector3?
	if gridPos then
		return gridPos
	end
	local mod = circuit()
	if mod and type(mod.gridSlot) == "function" then
		local ok, cf = pcall(mod.gridSlot, 4)
		if ok and typeof(cf) == "CFrame" then
			gridPos = cf.Position + Vector3.new(0, 3, 0)
		end
	end
	return gridPos
end

local function filtered(s: Sound)
	local eq = Instance.new("EqualizerSoundEffect")
	eq.LowGain = 3
	eq.MidGain = -5
	eq.HighGain = -16
	eq.Parent = s
end

local function buildDrones(group: SoundGroup?)
	for k = 1, 2 do
		local att = Instance.new("Attachment")
		att.Name = "EngineDrone" .. k
		att.Parent = workspace.Terrain
		local low = newSound("DroneLow", Sounds.EngineLow, att, group)
		local high = newSound("DroneHigh", Sounds.EngineHigh, att, group)
		for _, s in { low, high } do
			s.RollOffMode = Enum.RollOffMode.InverseTapered
			s.RollOffMinDistance = DRONE_MIN
			s.RollOffMaxDistance = DRONE_MAX
			filtered(s)
		end
		table.insert(drones, {
			att = att,
			low = low,
			high = high,
			dist = 0,
			speed = 0,
			at = 0,
			known = false,
			level = 0,
			wobble = rng:NextNumber(0, 2 * math.pi),
		})
	end
end

local function sample(d: Drone, distance: number, now: number)
	if d.known then
		local dt = now - d.at
		if dt > 0.05 then
			local v = (distance - d.dist) / dt
			if v >= 0 and v < 400 then
				d.speed += (v - d.speed) * 0.5
			end
		end
	end
	d.dist = distance
	d.at = now
	d.known = true
end

local function onRaceUpdate(s: any)
	if type(s) ~= "table" or type(s.cars) ~= "table" then
		return
	end
	local cars = s.cars
	local n = #cars
	if n == 0 or n > Races.MAX_GRID + 4 then
		return
	end
	local raceId = num(s.raceId)
	if raceId ~= droneRace then
		droneRace = raceId
		for _, d in drones do
			d.known = false
			d.speed = 0
		end
	end
	local now = os.clock()
	local leader = cars[1]
	if type(leader) == "table" and num(leader.distance) then
		sample(drones[1], leader.distance, now)
	end
	local mid = if n >= 3 then cars[math.ceil(n / 2) + 1] else nil
	if type(mid) == "table" and num(mid.distance) then
		sample(drones[2], mid.distance, now)
	else
		drones[2].known = false
	end
	lastUpdate = now
end

local function updateDrones(dt: number, state: string, here: Vector3)
	local now = os.clock()
	local racing = (state == S.Racing or state == S.Finishing) and now - lastUpdate < DRONE_STALE
	local onGrid = state == S.Grid or state == S.Lights
	local path = circuitPath
	if (racing or onGrid) and not path then
		circuit()
		path = circuitPath
	end
	local scale = if drones[1] and drones[1].low.SoundGroup then 1 else sfxSetting
	local own = if entered() and driving() then DRONE_OWN_RACE else 1
	for k, d in drones do
		local target = 0
		local pos: Vector3? = nil
		if racing and d.known and path then
			local ahead = d.speed * math.min(now - d.at, DRONE_EXTRAPOLATE)
			pos = TrackPath.sample(path, d.dist + ahead).Position + Vector3.new(0, 3, 0)
			target = 1
		elseif onGrid and k == 1 then
			pos = gridPosition()
			if pos then
				target = 0.45
			end
			d.speed = 0
		end
		if pos then
			d.att.WorldPosition = pos
		end
		d.level = approach(d.level, target, DRONE_FADE * dt)
		local away = (d.att.WorldPosition - here).Magnitude
		local v = d.level * smoothstep(DRONE_NEAR, DRONE_FAR, away) * own * scale
		local norm = math.clamp(d.speed / DRONE_REF_SPEED, 0, 1.25)
		local rev = if onGrid then 0.12 * math.max(0, math.sin(now * 2.6 + d.wobble)) else 0
		local wobble = 0.02 * math.sin(now * 1.7 + d.wobble)
		d.low.PlaybackSpeed = 0.6 + 0.35 * norm + rev + wobble
		d.high.PlaybackSpeed = 0.72 + 0.42 * norm + rev + wobble
		d.low.Volume = DRONE_LOW * v
		d.high.Volume = DRONE_HIGH * v * (0.4 + 0.6 * math.min(norm, 1))
		setPlaying(d.low, v > 0.002)
		setPlaying(d.high, v > 0.002)
	end
end

------------------------------------------------------------------------------------------------
-- Init

function Ambience.init()
	if started then
		return
	end
	started = true
	readSettings()
	State.Changed:Connect(function(key: string)
		if key == "settings" then
			readSettings()
		end
	end)

	-- joining mid-race (or during the results) must not read as a fresh swell
	lastState = raceState()

	local group = sfxGroup()
	buildMusic()
	buildCrowd(group)
	buildDrones(group)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < 1 / RATE then
			return
		end
		local step = math.min(acc, 0.5)
		acc = 0
		local state = raceState()
		local here = listener()
		updateMusic(step, state, here)
		updateCrowd(step, state, here)
		updateDrones(step, state, here)
	end)

	task.spawn(function()
		Net.event("RaceUpdate").OnClientEvent:Connect(onRaceUpdate)
		Net.event("RaceLights").OnClientEvent:Connect(function(lit: any)
			if lit == -1 then
				excite = 1 -- lights out
			end
		end)
		Net.event("RaceResult").OnClientEvent:Connect(function()
			excite = math.max(excite, 0.8)
		end)
	end)
end

return Ambience
