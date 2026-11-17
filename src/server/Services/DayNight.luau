--!strict
-- Day-night cycle, server side (DESIGN.md "Time of day").
--
-- One cycle lasts 18 minutes: about 13 minutes of daylight and 5 of night. The clock runs at a
-- steady rate through the day, eases up to a faster rate through dusk, runs the night quickly and
-- eases back down through dawn, so the sun never jumps and the golden hours stay on screen.
--
-- RATE times a second the server writes Lighting.ClockTime and blends Lighting (ambients,
-- Brightness, ExposureCompensation, EnvironmentDiffuseScale, ColorShift_Top), Atmosphere,
-- ColorCorrection ("Grade"), Bloom and SunRays between a day look (the values WorldHub.lighting()
-- set), a warm dusk look and a clear moonlit night look. The night stays playable without any
-- lights: a bright blue-grey ambient and moonlight keep the ground, tracks, buildings and players
-- readable (about 40% of their daytime on-screen brightness), while the dark blue sky, the stars
-- and the moon (WorldHub's Sky), glowing lamps and neon still say night. Lighting replicates, so
-- every client sees the same sky. Clients also get these workspace attributes:
--   Night      boolean  true from dusk to dawn: night lights, neon and LED effects are on
--   DayPhase   0..1     position in the cycle; 0 = dawn (Night clears), DAY_FRACTION = dusk
--   Daylight   0..1     1 in full day, 0 in full night, smooth through dusk and dawn
--   DayEpoch   number   server time (workspace:GetServerTimeNow()) of a dawn
--   DayLength  number   seconds per cycle (phase = ((now - DayEpoch) % DayLength) / DayLength)
-- In Studio, set the workspace attribute DevClock (hours 0..24) to jump the clock.
--
-- API: DayNight.init(), DayNight.clock(), DayNight.phase(), DayNight.isNight(),
--      DayNight.setClock(hours)
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local DayNight = {}

DayNight.CYCLE = 18 * 60 -- seconds per day-night cycle
DayNight.DAY_SECONDS = 13 * 60 -- of which Night = false
DayNight.DAWN_CLOCK = 6.2 -- ClockTime when Night clears (sun just above the horizon)
DayNight.DUSK_CLOCK = 17.8 -- ClockTime when Night sets
DayNight.START_CLOCK = 9.5 -- a fresh server boots into mid-morning
DayNight.DAY_FRACTION = DayNight.DAY_SECONDS / DayNight.CYCLE

local CYCLE = DayNight.CYCLE
local DAY = DayNight.DAY_SECONDS
local DAWN = DayNight.DAWN_CLOCK
local DUSK = DayNight.DUSK_CLOCK
local RAMP = 100 -- seconds over which the clock eases between the day and night rates
local RATE = 5 -- lighting updates per second
local SAMPLES = CYCLE -- clock table resolution: one sample per second
local ATTRIBUTE_PERIOD = 1 -- DayPhase / Daylight refresh (seconds)

------------------------------------------------------------------------------------------------
-- Clock warp: cumulative clock hours per second of the cycle (x = 0 is dawn).

local hours: { number } = table.create(SAMPLES + 1, 0)

local function ease(x: number, boundary: number): number
	local u = math.clamp((x - boundary + RAMP / 2) / RAMP, 0, 1)
	return (1 - math.cos(math.pi * u)) / 2
end

-- 0 by day, 1 by night, with cosine ramps centred on dusk (x = DAY) and dawn (x = 0 = CYCLE).
local function nightWeight(x: number): number
	return ease(x, DAY) - ease(x, CYCLE) + (1 - ease(x, 0))
end

-- Fills `hours` with the running integral of a clock rate that is 1 by day and k by night.
local function integrate(k: number)
	hours[1] = 0
	local step = CYCLE / SAMPLES
	for i = 1, SAMPLES do
		local x = (i - 0.5) * step
		hours[i + 1] = hours[i] + (1 + (k - 1) * nightWeight(x)) * step
	end
end

-- Find the night rate that puts dusk exactly at DUSK_CLOCK, then scale the table to 24 hours.
do
	local dayIndex = math.floor(DAY / (CYCLE / SAMPLES)) + 1
	local want = (DUSK - DAWN) / 24
	local lo, hi = 1, 40
	for _ = 1, 48 do
		local k = (lo + hi) / 2
		integrate(k)
		if hours[dayIndex] / hours[SAMPLES + 1] > want then
			lo = k -- the day still takes too much of the clock: run the night faster
		else
			hi = k
		end
	end
	integrate((lo + hi) / 2)
	local scale = 24 / hours[SAMPLES + 1]
	for i = 1, SAMPLES + 1 do
		hours[i] *= scale
	end
end

-- ClockTime at second `x` of the cycle.
local function clockAt(x: number): number
	local f = (x % CYCLE) / (CYCLE / SAMPLES)
	local i = math.floor(f)
	local u = f - i
	local a = hours[i + 1]
	local b = hours[math.min(i + 2, SAMPLES + 1)]
	return (DAWN + a + (b - a) * u) % 24
end

-- Second of the cycle at which the clock shows `clock`.
local function phaseFor(clock: number): number
	local h = (clock - DAWN) % 24
	local lo, hi = 1, SAMPLES + 1
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if hours[mid] <= h then
			lo = mid
		else
			hi = mid
		end
	end
	local a, b = hours[lo], hours[hi]
	local u = if b > a then (h - a) / (b - a) else 0
	return ((lo - 1) + u) * (CYCLE / SAMPLES)
end

------------------------------------------------------------------------------------------------
-- Looks

type Look = {
	ambient: Color3,
	outdoor: Color3,
	brightness: number,
	exposure: number,
	envDiffuse: number,
	colorShift: Color3,
	atmDensity: number,
	atmOffset: number,
	atmColor: Color3,
	atmDecay: Color3,
	atmGlare: number,
	atmHaze: number,
	ccSaturation: number,
	ccContrast: number,
	ccBrightness: number,
	ccTint: Color3,
	bloomIntensity: number,
	bloomThreshold: number,
	rays: number,
}

local rgb = Color3.fromRGB

-- Matches WorldHub.lighting(); replaced at init by the live values when that has already run.
local DAY_LOOK: Look = {
	ambient = rgb(70, 72, 80),
	outdoor = rgb(116, 118, 128),
	brightness = 2.8,
	exposure = -0.1,
	envDiffuse = 1,
	colorShift = rgb(0, 0, 0),
	atmDensity = 0.3,
	atmOffset = 0.2,
	atmColor = rgb(196, 214, 232),
	atmDecay = rgb(104, 112, 128),
	atmGlare = 0.25,
	atmHaze = 1.4,
	ccSaturation = 0.08,
	ccContrast = 0.06,
	ccBrightness = 0.01,
	ccTint = rgb(255, 255, 255),
	bloomIntensity = 0.55,
	bloomThreshold = 1.5,
	rays = 0.05,
}

-- Golden hour: warm haze, long glare, a touch more saturation.
local DUSK_LOOK: Look = {
	ambient = rgb(92, 76, 74),
	outdoor = rgb(150, 120, 112),
	brightness = 2.1,
	exposure = 0,
	envDiffuse = 1,
	colorShift = rgb(0, 0, 0),
	atmDensity = 0.31,
	atmOffset = 0.14,
	atmColor = rgb(255, 180, 132),
	atmDecay = rgb(150, 94, 90),
	atmGlare = 0.7,
	atmHaze = 1.7,
	ccSaturation = 0.14,
	ccContrast = 0.08,
	ccBrightness = 0,
	ccTint = rgb(255, 234, 216),
	bloomIntensity = 0.7,
	bloomThreshold = 1.35,
	rays = 0.12,
}

-- Clear moonlit night: blue-grey ambient bright enough to ride and drive by with no lights at all
-- (dirt and grass about 40% of their daytime on-screen brightness, the bare track about 28%), a
-- stronger moon with a cool top light, and a thin, light blue atmosphere so the far side of the map
-- stays in view. Environment diffuse drops at night (the dark sky would add nothing but could stand
-- in for the outdoor ambient). Floodlights, lamps and neon still read brighter than anything else.
local NIGHT_LOOK: Look = {
	ambient = rgb(72, 80, 108),
	outdoor = rgb(96, 108, 146),
	brightness = 2,
	exposure = 0.5,
	envDiffuse = 0.3,
	colorShift = rgb(22, 28, 46),
	atmDensity = 0.22,
	atmOffset = 0.1,
	atmColor = rgb(92, 108, 152),
	atmDecay = rgb(50, 60, 96),
	atmGlare = 0,
	atmHaze = 0.63,
	ccSaturation = -0.06,
	ccContrast = 0.02,
	ccBrightness = 0.03,
	ccTint = rgb(222, 230, 255),
	bloomIntensity = 0.9,
	bloomThreshold = 1.2,
	rays = 0,
}

local function newLook(): Look
	return table.clone(DAY_LOOK)
end

local blended = newLook()
local mixed = newLook()

local function lerp(a: number, b: number, t: number): number
	return a + (b - a) * t
end

local function blend(a: Look, b: Look, t: number, out: Look)
	out.ambient = a.ambient:Lerp(b.ambient, t)
	out.outdoor = a.outdoor:Lerp(b.outdoor, t)
	out.brightness = lerp(a.brightness, b.brightness, t)
	out.exposure = lerp(a.exposure, b.exposure, t)
	out.envDiffuse = lerp(a.envDiffuse, b.envDiffuse, t)
	out.colorShift = a.colorShift:Lerp(b.colorShift, t)
	out.atmDensity = lerp(a.atmDensity, b.atmDensity, t)
	out.atmOffset = lerp(a.atmOffset, b.atmOffset, t)
	out.atmColor = a.atmColor:Lerp(b.atmColor, t)
	out.atmDecay = a.atmDecay:Lerp(b.atmDecay, t)
	out.atmGlare = lerp(a.atmGlare, b.atmGlare, t)
	out.atmHaze = lerp(a.atmHaze, b.atmHaze, t)
	out.ccSaturation = lerp(a.ccSaturation, b.ccSaturation, t)
	out.ccContrast = lerp(a.ccContrast, b.ccContrast, t)
	out.ccBrightness = lerp(a.ccBrightness, b.ccBrightness, t)
	out.ccTint = a.ccTint:Lerp(b.ccTint, t)
	out.bloomIntensity = lerp(a.bloomIntensity, b.bloomIntensity, t)
	out.bloomThreshold = lerp(a.bloomThreshold, b.bloomThreshold, t)
	out.rays = lerp(a.rays, b.rays, t)
end

local function smoothstep(e0: number, e1: number, x: number): number
	local t = math.clamp((x - e0) / (e1 - e0), 0, 1)
	return t * t * (3 - 2 * t)
end

------------------------------------------------------------------------------------------------
-- Instances (owned and created by WorldHub.lighting(); looked up, never created here)

local atmosphere: Atmosphere? = nil
local grade: ColorCorrectionEffect? = nil
local bloom: BloomEffect? = nil
local rays: SunRaysEffect? = nil

local function find(name: string, class: string): Instance?
	local named = Lighting:FindFirstChild(name)
	if named and named:IsA(class) then
		return named
	end
	return Lighting:FindFirstChildOfClass(class)
end

local function refreshInstances()
	if not atmosphere or atmosphere.Parent ~= Lighting then
		atmosphere = find("Atmosphere", "Atmosphere") :: Atmosphere?
	end
	if not grade or grade.Parent ~= Lighting then
		grade = find("Grade", "ColorCorrectionEffect") :: ColorCorrectionEffect?
	end
	if not bloom or bloom.Parent ~= Lighting then
		bloom = find("Bloom", "BloomEffect") :: BloomEffect?
	end
	if not rays or rays.Parent ~= Lighting then
		rays = find("SunRays", "SunRaysEffect") :: SunRaysEffect?
	end
end

-- Read the day look from the live instances when WorldHub.lighting() has already run.
local function snapshotDay()
	refreshInstances()
	local atm = atmosphere
	if not atm or atm.Name ~= "Atmosphere" then
		return
	end
	DAY_LOOK.ambient = Lighting.Ambient
	DAY_LOOK.outdoor = Lighting.OutdoorAmbient
	DAY_LOOK.brightness = Lighting.Brightness
	DAY_LOOK.exposure = Lighting.ExposureCompensation
	DAY_LOOK.envDiffuse = Lighting.EnvironmentDiffuseScale
	DAY_LOOK.colorShift = Lighting.ColorShift_Top
	DAY_LOOK.atmDensity = atm.Density
	DAY_LOOK.atmOffset = atm.Offset
	DAY_LOOK.atmColor = atm.Color
	DAY_LOOK.atmDecay = atm.Decay
	DAY_LOOK.atmGlare = atm.Glare
	DAY_LOOK.atmHaze = atm.Haze
	local cc = grade
	if cc then
		DAY_LOOK.ccSaturation = cc.Saturation
		DAY_LOOK.ccContrast = cc.Contrast
		DAY_LOOK.ccBrightness = cc.Brightness
		DAY_LOOK.ccTint = cc.TintColor
	end
	local b = bloom
	if b then
		DAY_LOOK.bloomIntensity = b.Intensity
		DAY_LOOK.bloomThreshold = b.Threshold
	end
	local r = rays
	if r then
		DAY_LOOK.rays = r.Intensity
	end
end

-- Writes only when the value moved, so a still midday sends nothing but ClockTime.
local function setNumber(inst: Instance, prop: string, v: number)
	local cur = (inst :: any)[prop]
	if type(cur) ~= "number" or math.abs(cur - v) > 1e-3 then
		(inst :: any)[prop] = v
	end
end

local function setColor(inst: Instance, prop: string, v: Color3)
	local cur = (inst :: any)[prop]
	if typeof(cur) ~= "Color3" or math.abs(cur.R - v.R) + math.abs(cur.G - v.G) + math.abs(cur.B - v.B) > 1 / 512 then
		(inst :: any)[prop] = v
	end
end

local function apply(look: Look)
	setColor(Lighting, "Ambient", look.ambient)
	setColor(Lighting, "OutdoorAmbient", look.outdoor)
	setNumber(Lighting, "Brightness", look.brightness)
	setNumber(Lighting, "ExposureCompensation", look.exposure)
	setNumber(Lighting, "EnvironmentDiffuseScale", look.envDiffuse)
	setColor(Lighting, "ColorShift_Top", look.colorShift)
	local atm = atmosphere
	if atm then
		setNumber(atm, "Density", look.atmDensity)
		setNumber(atm, "Offset", look.atmOffset)
		setColor(atm, "Color", look.atmColor)
		setColor(atm, "Decay", look.atmDecay)
		setNumber(atm, "Glare", look.atmGlare)
		setNumber(atm, "Haze", look.atmHaze)
	end
	local cc = grade
	if cc then
		setNumber(cc, "Saturation", look.ccSaturation)
		setNumber(cc, "Contrast", look.ccContrast)
		setNumber(cc, "Brightness", look.ccBrightness)
		setColor(cc, "TintColor", look.ccTint)
	end
	local b = bloom
	if b then
		setNumber(b, "Intensity", look.bloomIntensity)
		setNumber(b, "Threshold", look.bloomThreshold)
	end
	local r = rays
	if r then
		setNumber(r, "Intensity", look.rays)
	end
end

------------------------------------------------------------------------------------------------
-- Cycle

local epoch = 0 -- server time of a dawn
local started = false
local lastNight: boolean? = nil
local lastAttributes = -math.huge
local daylight = 1

local function now(): number
	return workspace:GetServerTimeNow()
end

local function cycleSeconds(): number
	return (now() - epoch) % CYCLE
end

function DayNight.clock(): number
	return clockAt(cycleSeconds())
end

function DayNight.phase(): number
	return cycleSeconds() / CYCLE
end

function DayNight.isNight(): boolean
	return cycleSeconds() >= DAY
end

-- Sun height (-1..1). Lighting:GetSunDirection() accounts for GeographicLatitude.
local function sunHeight(clock: number): number
	local ok, dir = pcall(Lighting.GetSunDirection, Lighting)
	if ok and typeof(dir) == "Vector3" then
		return dir.Y
	end
	return math.sin((clock - 6) / 12 * math.pi) * 0.88
end

local function publishEpoch()
	workspace:SetAttribute("DayEpoch", epoch)
	workspace:SetAttribute("DayLength", CYCLE)
end

local function step()
	local x = cycleSeconds()
	local clock = clockAt(x)
	Lighting.ClockTime = clock
	refreshInstances()

	local sun = sunHeight(clock)
	daylight = smoothstep(-0.12, 0.2, sun)
	local twilight = smoothstep(0, 1, 1 - math.abs(sun - 0.03) / 0.22)
	blend(NIGHT_LOOK, DAY_LOOK, daylight, blended)
	blend(blended, DUSK_LOOK, twilight * 0.8, mixed)
	apply(mixed)

	local night = x >= DAY
	if night ~= lastNight then
		lastNight = night
		workspace:SetAttribute("Night", night)
	end
	local t = os.clock()
	if t - lastAttributes >= ATTRIBUTE_PERIOD then
		lastAttributes = t
		workspace:SetAttribute("DayPhase", math.floor(x / CYCLE * 1000 + 0.5) / 1000)
		workspace:SetAttribute("Daylight", math.floor(daylight * 100 + 0.5) / 100)
	end
end

-- Jump the clock to `hours` (0..24). The cycle continues from there.
function DayNight.setClock(clock: number)
	if type(clock) ~= "number" or clock ~= clock then
		return
	end
	epoch = now() - phaseFor(clock % 24)
	publishEpoch()
	lastAttributes = -math.huge
	if started then
		step()
	end
end

function DayNight.init()
	if started then
		return
	end
	snapshotDay()
	epoch = now() - phaseFor(DayNight.START_CLOCK)
	publishEpoch()
	started = true
	step()

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < 1 / RATE then
			return
		end
		acc = 0
		step()
	end)

	if RunService:IsStudio() then
		workspace:GetAttributeChangedSignal("DevClock"):Connect(function()
			local v = workspace:GetAttribute("DevClock")
			if type(v) == "number" then
				DayNight.setClock(v)
			end
		end)
	end
end

return DayNight
