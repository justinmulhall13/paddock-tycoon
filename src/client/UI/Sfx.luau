--!strict
-- Small sound-effect helper for the UI: pooled one-shot Sounds under SoundService, played
-- through one SoundGroup whose volume follows settings.sfx from State.
--
--   Sfx.init()                          connect to State (call once from Main.client)
--   Sfx.play(name, volume?, pitch?)     play Config/Sounds[name]; returns the Sound (or nil when
--                                       muted, unknown or throttled)
--   Sfx.stop(sound, fade?)              stop a sound returned by play, optionally fading out
--   Sfx.group(): SoundGroup             the shared "Sfx" SoundGroup (others may route sounds here)
--   Sfx.volume(): number                current settings.sfx level (0..1)
--
-- `volume` multiplies the per-sound mix level below (1 = normal); `pitch` is PlaybackSpeed.
-- Each name gets a pool of up to POOL_SIZE Sounds, created on first use and reused.
local SoundService = game:GetService("SoundService")
local ContentProvider = game:GetService("ContentProvider")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Sounds = require(Shared.Config.Sounds)
local State = require(script.Parent.Parent.State)

local Sfx = {}

local POOL_SIZE = 4
local MIN_GAP = 0.045 -- seconds between two plays of the same name (stops stacking)
local DEFAULT_MIX = 0.5

-- Mix level per sound so that volume = 1 sits right in the mix.
local MIX: { [string]: number } = {
	CashRegister = 0.55,
	CashSmall = 0.4,
	Pickup = 0.55,
	Click = 0.35,
	StartBeep = 0.45,
	Fireworks = 0.5,
	Crowd = 0.32,
}

-- Preloaded at init: the ones the HUD shell uses straight away.
local PRELOAD = { "CashRegister", "CashSmall", "Pickup", "Click", "Fireworks", "Crowd" }

type Pool = { name: string, id: string, sounds: { Sound }, nextIndex: number, lastPlay: number }

local pools: { [string]: Pool } = {}
local fades: { [Sound]: Tween } = {}
local groupInst: SoundGroup? = nil
local level = 1
local started = false

local function soundId(name: string): string?
	local id = (Sounds :: any)[name]
	if type(id) == "string" and #id > 0 then
		return id
	end
	return nil
end

function Sfx.group(): SoundGroup
	local g = groupInst
	if g and g.Parent then
		return g
	end
	local existing = SoundService:FindFirstChild("Sfx")
	local ng: SoundGroup
	if existing and existing:IsA("SoundGroup") then
		ng = existing
	else
		ng = Instance.new("SoundGroup")
		ng.Name = "Sfx"
		ng.Parent = SoundService
	end
	ng.Volume = level
	groupInst = ng
	return ng
end

function Sfx.volume(): number
	return level
end

local function newSound(p: Pool): Sound
	local s = Instance.new("Sound")
	s.Name = p.name
	s.SoundId = p.id
	s.Looped = false
	s.RollOffMode = Enum.RollOffMode.InverseTapered
	s.SoundGroup = Sfx.group()
	s.Parent = Sfx.group()
	table.insert(p.sounds, s)
	return s
end

local function poolFor(name: string): Pool?
	local p = pools[name]
	if p then
		return p
	end
	local id = soundId(name)
	if not id then
		return nil
	end
	local np: Pool = { name = name, id = id, sounds = {}, nextIndex = 1, lastPlay = -math.huge }
	pools[name] = np
	newSound(np)
	return np
end

local function cancelFade(s: Sound)
	local t = fades[s]
	if t then
		fades[s] = nil
		t:Cancel()
	end
end

-- An idle Sound from the pool, growing it up to POOL_SIZE; else the next one round-robin.
local function pick(p: Pool): Sound
	local n = #p.sounds
	for i = 0, n - 1 do
		local idx = (p.nextIndex - 1 + i) % n + 1
		local s = p.sounds[idx]
		if not s.IsPlaying and fades[s] == nil then
			p.nextIndex = idx % n + 1
			return s
		end
	end
	if n < POOL_SIZE then
		return newSound(p)
	end
	local s = p.sounds[p.nextIndex]
	p.nextIndex = p.nextIndex % n + 1
	return s
end

function Sfx.play(name: string, volume: number?, pitch: number?): Sound?
	if level <= 0.001 then
		return nil
	end
	local p = poolFor(name)
	if not p then
		return nil
	end
	local now = os.clock()
	if now - p.lastPlay < MIN_GAP then
		return nil
	end
	p.lastPlay = now
	local s = pick(p)
	cancelFade(s)
	local v = volume or 1
	local sp = pitch or 1
	s.Volume = (MIX[name] or DEFAULT_MIX) * math.clamp(if v == v then v else 1, 0, 4)
	s.PlaybackSpeed = math.clamp(if sp == sp then sp else 1, 0.25, 4)
	s.TimePosition = 0
	s:Play()
	return s
end

function Sfx.stop(sound: Sound?, fade: number?)
	if not sound then
		return
	end
	cancelFade(sound)
	if not fade or fade <= 0 or not sound.IsPlaying then
		sound:Stop()
		return
	end
	local t = TweenService:Create(sound, TweenInfo.new(fade, Enum.EasingStyle.Quad, Enum.EasingDirection.In), { Volume = 0 })
	fades[sound] = t
	t.Completed:Once(function(state: Enum.PlaybackState)
		if fades[sound] == t then
			fades[sound] = nil
		end
		if state == Enum.PlaybackState.Completed then
			sound:Stop()
		end
	end)
	t:Play()
end

local function applySettings()
	local settings = State.get("settings")
	local v = if type(settings) == "table" then settings.sfx else nil
	level = if type(v) == "number" and v == v then math.clamp(v, 0, 1) else 1
	Sfx.group().Volume = level
end

function Sfx.init()
	if started then
		return
	end
	started = true
	applySettings()
	State.Changed:Connect(function(key: string)
		if key == "settings" then
			applySettings()
		end
	end)
	task.spawn(function()
		local list: { Instance } = {}
		for _, name in PRELOAD do
			local p = poolFor(name)
			if p then
				table.insert(list, p.sounds[1])
			end
		end
		pcall(function()
			ContentProvider:PreloadAsync(list)
		end)
	end)
end

return Sfx
