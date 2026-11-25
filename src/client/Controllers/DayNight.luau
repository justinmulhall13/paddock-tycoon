--!strict
-- Night-only visuals, client side. Follows the server's workspace attribute Night (or, when the
-- server cycle is not running, Lighting.ClockTime) and fades each fixture with a small
-- position-based stagger, so the island lights up lamp by lamp instead of all at once.
--
--   NightLight  tag (and any Light named "NightLight", as the plot work lamps are)
--               Light.Enabled at night; brightness fades in and out; Enabled = false by day.
--   NightNeon   tag on BaseParts the builders make Neon. Night: Neon in the builder colour.
--               Day: unlit SmoothPlastic in a muted version of that colour (a frosted lens).
--   LEDBoard    tag on sponsor boards with glowing SurfaceGuis: brighter at night so they bloom.
--   ArchLED     tag on the arch's Neon strips (attribute Step 0..23): at night a light chase
--               climbs both legs to the apex; by day the builder's steady accent colour.
--
-- Tagged instances that arrive later (plot rebuilds, streaming) are picked up through
-- CollectionService signals and set to the current state straight away.
--
-- API: DayNight.init(), DayNight.isNight(): boolean, DayNight.Changed (night: boolean),
--      DayNight.refresh(light): boolean
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local RunService = game:GetService("RunService")

local DayNight = {}

local FADE = 1.4 -- seconds for one fixture to fade fully
local FADE_RATE = 20 -- Hz while a fade runs
local STAGGER = 3.5 -- fixtures start their fade up to this long after the switch
local STEPS = 12 -- fade quantisation (property writes only when the step changes)
local BOARD_BOOST = 0.45 -- LED board SurfaceGui brightness gain at night
local BOARD_WAIT = 3 -- seconds to wait for a board's SurfaceGuis that replicate after the part
local DUSK_CLOCK = 17.8 -- fallbacks when the server publishes no Night attribute
local DAWN_CLOCK = 6.2

local ARCH_STEPS = 24 -- segments per arch ring (Trackside.arch)
local ARCH_SPEED = 9 -- chase speed, steps per second
local ARCH_TAIL = 4 -- length of the lit tail, steps
local ARCH_GAP = 5 -- dark pause between chases, steps
local ARCH_LEVELS = 4 -- brightness levels in the tail
local ARCH_RANGE = 450 -- only animate arches this close to the camera
local ARCH_RATE = 15 -- Hz
local ARCH_REFRESH = 1 -- seconds between near-list rebuilds

local MUTED = Color3.fromRGB(140, 142, 148)
local WHITE = Color3.new(1, 1, 1)

type LightRec = { light: Light, base: number, enabled: boolean, delay: number, step: number }
type NeonRec = {
	part: BasePart,
	on: Color3,
	dim: Color3,
	off: Color3,
	onMaterial: Enum.Material,
	offMaterial: Enum.Material,
	origMaterial: Enum.Material,
	delay: number,
	step: number,
}
type BoardRec = { part: BasePart, guis: { SurfaceGui }, bases: { number }, delay: number, step: number }
type ArchRec = { part: BasePart, base: Color3, rank: number, palette: { Color3 }, level: number }

local lights: { [Light]: LightRec } = {}
local neons: { [BasePart]: NeonRec } = {}
local boards: { [BasePart]: BoardRec } = {}
local boardWaiting: { [BasePart]: boolean } = {}
local arches: { [BasePart]: ArchRec } = {}
local nearArches: { ArchRec } = {}
local palettes: { [string]: { Color3 } } = {}

local night = false
local fadeFrom = -math.huge -- os.clock() of the last switch
local fadeConn: RBXScriptConnection? = nil
local archConn: RBXScriptConnection? = nil
local started = false

local changedEvent = Instance.new("BindableEvent")
DayNight.Changed = changedEvent.Event -- (night: boolean)

function DayNight.isNight(): boolean
	return night
end

------------------------------------------------------------------------------------------------
-- Helpers

-- Deterministic 0..1 from a position, so every client staggers the same fixture the same way.
local function hash01(pos: Vector3): number
	local h = math.sin(pos.X * 12.9898 + pos.Z * 78.233 + pos.Y * 37.719) * 43758.5453
	return h - math.floor(h)
end

local function worldPosition(inst: Instance): Vector3
	local p = inst.Parent
	if p and p:IsA("BasePart") then
		return p.Position
	elseif p and p:IsA("Attachment") then
		return p.WorldPosition
	elseif inst:IsA("BasePart") then
		return inst.Position
	end
	return Vector3.zero
end

-- 0..1 "on" level at time `now` (os.clock) for a fixture with this stagger delay.
local function levelFor(delay: number, now: number): number
	local f = math.clamp((now - fadeFrom - delay) / FADE, 0, 1)
	return if night then f else 1 - f
end

local function quantise(level: number): number
	return math.floor(level * STEPS + 0.5)
end

------------------------------------------------------------------------------------------------
-- Appliers

local function applyLight(r: LightRec, step: number)
	r.step = step
	local f = step / STEPS
	r.light.Brightness = r.base * f
	-- a broken lamp (Controllers/Breakables, local attribute Smashed) stays dark, but keeps its
	-- brightness in step so it lights properly once it stands again
	r.light.Enabled = f > 0 and not r.light:GetAttribute("Smashed")
end

local function applyNeon(r: NeonRec, step: number)
	r.step = step
	local part = r.part
	if step <= 0 then
		part.Material = r.offMaterial
		part.Color = r.off
	else
		part.Material = r.onMaterial
		part.Color = if step >= STEPS then r.on else r.dim:Lerp(r.on, step / STEPS)
	end
end

local function applyBoard(r: BoardRec, step: number)
	r.step = step
	local gain = 1 + BOARD_BOOST * step / STEPS
	for i, gui in r.guis do
		gui.Brightness = r.bases[i] * gain
	end
end

local function updateAll(): boolean
	local busy = false
	local now = os.clock()
	for _, r in lights do
		local s = quantise(levelFor(r.delay, now))
		if s ~= r.step then
			applyLight(r, s)
		end
		if s ~= 0 and s ~= STEPS then
			busy = true
		end
	end
	for _, r in neons do
		local s = quantise(levelFor(r.delay, now))
		if s ~= r.step then
			applyNeon(r, s)
		end
		if s ~= 0 and s ~= STEPS then
			busy = true
		end
	end
	for _, r in boards do
		local s = quantise(levelFor(r.delay, now))
		if s ~= r.step then
			applyBoard(r, s)
		end
		if s ~= 0 and s ~= STEPS then
			busy = true
		end
	end
	return busy
end

-- Puts a light DayNight manages back to the current day or night look (a lamp that stood up
-- again after it was smashed). False when DayNight does not manage it.
function DayNight.refresh(light: Light): boolean
	local r = lights[light]
	if not r then
		return false
	end
	applyLight(r, quantise(levelFor(r.delay, os.clock())))
	return true
end

------------------------------------------------------------------------------------------------
-- Registration

local function addLight(inst: Instance)
	if not inst:IsA("Light") or lights[inst] then
		return
	end
	local r: LightRec = {
		light = inst,
		base = inst.Brightness,
		enabled = inst.Enabled,
		delay = hash01(worldPosition(inst)) * STAGGER,
		step = -1,
	}
	lights[inst] = r
	applyLight(r, quantise(levelFor(r.delay, os.clock())))
end

-- Hands back the builder's settings: the instance may only be moving, and must not come back
-- with the dimmed day brightness read as its base.
local function removeLight(inst: Instance)
	local r = lights[inst :: Light]
	if not r then
		return
	end
	lights[inst :: Light] = nil
	r.light.Brightness = r.base
	r.light.Enabled = r.enabled
end

local function addNeon(inst: Instance)
	if not inst:IsA("BasePart") or neons[inst] then
		return
	end
	local builtNeon = inst.Material == Enum.Material.Neon
	local on = inst.Color
	local r: NeonRec = {
		part = inst,
		on = on,
		dim = on:Lerp(Color3.new(0, 0, 0), 0.65),
		off = if builtNeon then on:Lerp(MUTED, 0.4) else on,
		onMaterial = Enum.Material.Neon,
		offMaterial = if builtNeon then Enum.Material.SmoothPlastic else inst.Material,
		origMaterial = inst.Material,
		delay = hash01(inst.Position) * STAGGER,
		step = -1,
	}
	neons[inst] = r
	applyNeon(r, quantise(levelFor(r.delay, os.clock())))
end

local function removeNeon(inst: Instance)
	local r = neons[inst :: BasePart]
	if not r then
		return
	end
	neons[inst :: BasePart] = nil
	r.part.Material = r.origMaterial
	r.part.Color = r.on
end

local function addBoard(inst: Instance)
	if not inst:IsA("BasePart") or boards[inst] then
		return
	end
	if not inst:FindFirstChildWhichIsA("SurfaceGui") then
		-- a board's SurfaceGuis can replicate after the tagged part: look again once they land
		if not boardWaiting[inst] then
			boardWaiting[inst] = true
			local part = inst
			task.spawn(function()
				local t0 = os.clock()
				while part.Parent and not part:FindFirstChildWhichIsA("SurfaceGui") and os.clock() - t0 < BOARD_WAIT do
					task.wait(0.1)
				end
				task.wait(0.2) -- let a second face's label land too
				boardWaiting[part] = nil
				if part.Parent and part:FindFirstChildWhichIsA("SurfaceGui") and CollectionService:HasTag(part, "LEDBoard") then
					addBoard(part)
				end
			end)
		end
		return
	end
	local guis: { SurfaceGui } = {}
	local bases: { number } = {}
	for _, child in inst:GetChildren() do
		if child:IsA("SurfaceGui") and child.LightInfluence < 1 then
			table.insert(guis, child)
			table.insert(bases, child.Brightness)
		end
	end
	if #guis == 0 then
		return
	end
	local r: BoardRec = { part = inst, guis = guis, bases = bases, delay = hash01(inst.Position) * STAGGER, step = -1 }
	boards[inst] = r
	applyBoard(r, quantise(levelFor(r.delay, os.clock())))
end

local function removeBoard(inst: Instance)
	local r = boards[inst :: BasePart]
	if not r then
		return
	end
	boards[inst :: BasePart] = nil
	applyBoard(r, 0)
end

local function paletteFor(base: Color3): { Color3 }
	local key = base:ToHex()
	local p = palettes[key]
	if not p then
		p = table.create(ARCH_LEVELS + 1)
		for k = 0, ARCH_LEVELS do
			p[k + 1] = base:Lerp(WHITE, 0.8 * k / ARCH_LEVELS)
		end
		palettes[key] = p
	end
	return p
end

local function addArch(inst: Instance)
	if not inst:IsA("BasePart") or arches[inst] then
		return
	end
	local stepAttr = inst:GetAttribute("Step")
	local s = if type(stepAttr) == "number" then math.clamp(math.floor(stepAttr), 0, ARCH_STEPS - 1) else 0
	arches[inst] = {
		part = inst,
		base = inst.Color,
		rank = math.min(s, ARCH_STEPS - 1 - s), -- 0 at both feet, highest at the apex
		palette = paletteFor(inst.Color),
		level = 0,
	}
end

local function removeArch(inst: Instance)
	local r = arches[inst :: BasePart]
	if not r then
		return
	end
	arches[inst :: BasePart] = nil
	local i = table.find(nearArches, r)
	if i then
		nearArches[i] = nearArches[#nearArches]
		nearArches[#nearArches] = nil
	end
	r.part.Color = r.base
end

local function watchTag(tag: string, add: (Instance) -> (), remove: (Instance) -> ())
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(remove)
	for _, inst in CollectionService:GetTagged(tag) do
		add(inst)
	end
end

------------------------------------------------------------------------------------------------
-- Arch chase

local function resetArches()
	for _, r in arches do
		if r.level ~= 0 then
			r.level = 0
			r.part.Color = r.base
		end
	end
end

local function rebuildNearArches(camPos: Vector3)
	table.clear(nearArches)
	for _, r in arches do
		if (r.part.Position - camPos).Magnitude < ARCH_RANGE then
			table.insert(nearArches, r)
		elseif r.level ~= 0 then
			r.level = 0
			r.part.Color = r.base
		end
	end
end

local function startArchChase()
	if archConn then
		return
	end
	local acc = 0
	local refresh = math.huge
	local cycle = ARCH_STEPS / 2 + ARCH_TAIL + ARCH_GAP
	archConn = RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		refresh += dt
		if acc < 1 / ARCH_RATE then
			return
		end
		acc = 0
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		if refresh >= ARCH_REFRESH then
			refresh = 0
			rebuildNearArches(cam.CFrame.Position)
		end
		local head = (os.clock() * ARCH_SPEED) % cycle
		for _, r in nearArches do
			local d = head - r.rank
			local level = 0
			if d >= 0 and d < ARCH_TAIL then
				level = math.clamp(ARCH_LEVELS - math.floor(d / ARCH_TAIL * ARCH_LEVELS), 1, ARCH_LEVELS)
			end
			if level ~= r.level then
				r.level = level
				r.part.Color = r.palette[level + 1]
			end
		end
	end)
end

local function stopArchChase()
	local conn = archConn
	if conn then
		conn:Disconnect()
		archConn = nil
	end
	table.clear(nearArches)
	resetArches()
end

------------------------------------------------------------------------------------------------
-- Switching

local function startFade()
	if fadeConn then
		return
	end
	local acc = 0
	fadeConn = RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < 1 / FADE_RATE then
			return
		end
		acc = 0
		local busy = updateAll()
		if not busy and os.clock() - fadeFrom > STAGGER + FADE then
			local conn = fadeConn
			if conn then
				conn:Disconnect()
				fadeConn = nil
			end
		end
	end)
end

local function computeNight(): boolean
	local attr = workspace:GetAttribute("Night")
	if type(attr) == "boolean" then
		return attr
	end
	local c = Lighting.ClockTime
	return c >= DUSK_CLOCK or c < DAWN_CLOCK
end

local function setNight(value: boolean, instant: boolean)
	if value == night and not instant then
		return
	end
	night = value
	fadeFrom = if instant then -math.huge else os.clock()
	if instant then
		updateAll()
	else
		startFade()
	end
	if night then
		startArchChase()
	else
		stopArchChase()
	end
	changedEvent:Fire(night)
end

function DayNight.init()
	if started then
		return
	end
	started = true
	night = computeNight()

	watchTag("NightLight", addLight, removeLight)
	watchTag("NightNeon", addNeon, removeNeon)
	watchTag("LEDBoard", addBoard, removeBoard)
	watchTag("ArchLED", addArch, removeArch)

	-- Lights the builders name "NightLight" without tagging them (plot work lamps).
	workspace.DescendantAdded:Connect(function(inst: Instance)
		if inst.Name == "NightLight" and inst:IsA("Light") then
			addLight(inst)
		end
	end)
	workspace.DescendantRemoving:Connect(function(inst: Instance)
		if inst:IsA("Light") and lights[inst] and not CollectionService:HasTag(inst, "NightLight") then
			removeLight(inst) -- tagged lights go through the tag's removed signal
		end
	end)
	for _, inst in workspace:GetDescendants() do
		if inst.Name == "NightLight" and inst:IsA("Light") then
			addLight(inst)
		end
	end

	setNight(night, true)
	workspace:GetAttributeChangedSignal("Night"):Connect(function()
		setNight(computeNight(), false)
	end)
	Lighting:GetPropertyChangedSignal("ClockTime"):Connect(function()
		if workspace:GetAttribute("Night") == nil then
			setNight(computeNight(), false)
		end
	end)
end

return DayNight
