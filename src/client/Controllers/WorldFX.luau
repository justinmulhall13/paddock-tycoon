--!strict
-- The living world, client side.
--
--   Showroom   ShowroomTurntable discs turn slowly with their display car. A car tagged
--              ShowroomCar (attribute ShowroomSlot) is used when the server places one;
--              otherwise a local, anchored copy of ReplicatedStorage.Assets.Vehicles.<asset>
--              is parked on the disc. ShowroomPlaque lecterns show the car's name, a spec
--              line and its blurb (Config/Vehicles).
--   BigScreen  Each big screen runs a small broadcast package from the workspace Race*
--              attributes and RaceUpdate / RaceResult: state chip, countdown to the next start,
--              grid / lights / live top three, and the last winner.
--   Fireworks  Pooled rocket bursts over FireworkSpot markers. RaceResult goes to everyone, so
--              every client celebrates a race win; Celebrate ("Record", "RaceWin") only reaches
--              the player concerned, so those shows are local.
--   Palms      Fronds (parts named like "PalmFrond") sway in the wind about their crown, only
--              within SWAY_RANGE of the camera and at most SWAY_RATE times a second.
--
-- Nothing here is a ScreenGui, so the drive HUD and the race timing tower are never covered.
--
-- API: WorldFX.init()
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local Sounds = require(Shared.Config.Sounds)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Parent.UI.Kit)
local State = require(script.Parent.Parent.State)

local WorldFX = {}

local player = Players.LocalPlayer
local C = Kit.Colors
local S = Races.States
local rgb = Color3.fromRGB

-- showroom
local SPIN_PERIOD = 48 -- seconds per turn
local SPIN_RANGE = 320 -- only turn while the camera is this close
local CAR_RETRY = 5 -- seconds between attempts to find the car template
local CAR_TRIES = 24

-- screens
local SCREEN_RATE = 4 -- Hz
local SCREEN_CANVAS = 480 -- target canvas width in pixels
local SCREEN_FADE = TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local GUI_WAIT = 3 -- seconds to wait for a builder's SurfaceGui that replicates after its part

-- fireworks
local POOL = 12
local RISE = { 0.85, 1.25 } -- seconds from launch to burst
local LAUNCH_DROP = 58 -- rockets start this far below the spot
local SHELL_LIFE = 3.2 -- seconds a shell stays busy after its burst
local FLASH_TIME = 0.35
local FLASH_BRIGHTNESS = 6
local SHOW_COOLDOWN = 8
-- A plot track record (per track, so it comes often early on) gets a small show at most this
-- often: the record moment is kept quiet (owner, 2026-11-22); the Grand Prix record keeps its show.
local PLOT_RECORD_COOLDOWN = 45
local SPARK = "rbxasset://textures/particles/sparkles_main.dds"

-- palms
local SWAY_RANGE = 250
local SWAY_RATE = 20
local SWAY_REFRESH = 0.5
local CROWN_MATCH = 10 -- fronds join the nearest crown within this distance
local ORPHAN_AFTER = 3 -- seconds before a frond without a crown sways about its own root
local CELL = 16
local LEAN = math.rad(0.8) -- steady lean downwind
local SWAY_AMP = math.rad(1.6)
local SWAY_W = 2 * math.pi * 0.21
local GUST_AMP = math.rad(0.9)
local GUST_W = 2 * math.pi * 0.07
local FLUTTER_AMP = math.rad(2.6)
local FLUTTER_W = 2 * math.pi * 0.55

local started = false
local fxFolder: Folder? = nil
local rng = Random.new()

------------------------------------------------------------------------------------------------
-- Small helpers

local function num(v: any): number?
	if type(v) == "number" and v == v and v < math.huge and v > -math.huge then
		return v
	end
	return nil
end

local function str(v: any): string?
	return if type(v) == "string" then v else nil
end

-- Writes only on a change: a Kit Scaled label refits its whole TextSize on each Text change.
local function setText(label: TextLabel, text: string)
	if label.Text ~= text then
		label.Text = text
	end
end

local function clockText(seconds: number): string
	local t = math.max(0, math.ceil(seconds))
	return string.format("%d:%02d", t // 60, t % 60)
end

local function sfxVolume(): number
	local settings = State.get("settings")
	local v = if type(settings) == "table" then num(settings.sfx) else nil
	return math.clamp(v or 1, 0, 1)
end

-- The shared "Sfx" SoundGroup from UI/Sfx (it follows settings.sfx), loaded protected.
local sfxModule: any = nil
local sfxTried = false
local function sfxGroup(): SoundGroup?
	if not sfxTried then
		sfxTried = true
		local ui = script.Parent.Parent:FindFirstChild("UI")
		local mod = ui and ui:FindFirstChild("Sfx")
		if mod and mod:IsA("ModuleScript") then
			local ok, res = pcall(require, mod)
			if ok and type(res) == "table" and type(res.group) == "function" then
				sfxModule = res
				-- Sfx.init() is idempotent; without it the group never follows settings.sfx
				if type(res.init) == "function" then
					pcall(res.init)
				end
			end
		end
	end
	if sfxModule then
		local ok, g = pcall(sfxModule.group)
		if ok and typeof(g) == "Instance" and g:IsA("SoundGroup") then
			return g
		end
	end
	return nil
end

local function faceSize(size: Vector3, face: Enum.NormalId): Vector2
	if face == Enum.NormalId.Left or face == Enum.NormalId.Right then
		return Vector2.new(size.Z, size.Y)
	elseif face == Enum.NormalId.Top or face == Enum.NormalId.Bottom then
		return Vector2.new(size.X, size.Z)
	end
	return Vector2.new(size.X, size.Y)
end

local function plotsFolder(): Instance?
	local content = workspace:FindFirstChild("Content")
	return content and content:FindFirstChild("Plots")
end

local function plotModelOf(inst: Instance): Instance?
	local plots = plotsFolder()
	if not plots then
		return nil
	end
	local a = inst.Parent
	while a and a ~= workspace do
		if a.Parent == plots then
			return a
		end
		a = a.Parent
	end
	return nil
end

local function teamOf(id: any): Teams.Team?
	return if type(id) == "string" then Teams.ById[id] else nil
end

local function watchTag(tag: string, add: (Instance) -> (), remove: (Instance) -> ())
	CollectionService:GetInstanceAddedSignal(tag):Connect(add)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(remove)
	for _, inst in CollectionService:GetTagged(tag) do
		add(inst)
	end
end

-- Runs `build` once the part's own SurfaceGui (the builder's label) has replicated, or after
-- GUI_WAIT without one, so a replacement GUI never ends up stacked on the original's face.
local function withBuilderGui(inst: BasePart, tag: string, build: (BasePart) -> ())
	if inst:FindFirstChildWhichIsA("SurfaceGui") then
		build(inst)
		return
	end
	task.spawn(function()
		local t0 = os.clock()
		while inst.Parent and not inst:FindFirstChildWhichIsA("SurfaceGui") and os.clock() - t0 < GUI_WAIT do
			task.wait(0.1)
		end
		if inst.Parent and CollectionService:HasTag(inst, tag) then
			build(inst)
		end
	end)
end

-- Config/Circuit is owned by the circuit builder; load it protected so a broken edit there
-- only costs the fallback firework positions.
local circuitConfig: any = nil
local circuitTried = false
local function circuit(): any
	if not circuitTried then
		circuitTried = true
		local config = Shared:FindFirstChild("Config")
		local mod = config and config:FindFirstChild("Circuit")
		if mod and mod:IsA("ModuleScript") then
			local ok, res = pcall(require, mod)
			if ok and type(res) == "table" then
				circuitConfig = res
			end
		end
	end
	return circuitConfig
end

------------------------------------------------------------------------------------------------
-- Race data shared by the screens and the fireworks

local standings: any = nil -- last valid RaceUpdate payload
local lastWinner: { name: string, car: string?, raceId: number? }? = nil

local function validStandings(s: any): boolean
	if type(s) ~= "table" or type(s.cars) ~= "table" or #s.cars > Races.MAX_GRID + 4 then
		return false
	end
	for _, car in s.cars do
		if type(car) ~= "table" or type(car.name) ~= "string" or type(car.id) ~= "string" then
			return false
		end
	end
	return true
end

local function carById(id: string): any
	local s = standings
	if s then
		for _, car in s.cars do
			if car.id == id then
				return car
			end
		end
	end
	return nil
end

------------------------------------------------------------------------------------------------
-- Showroom: turntables and display cars

type Turntable = {
	part: BasePart,
	slot: string,
	centre: Vector3,
	rel: CFrame, -- the disc relative to the unturned spin frame
	phase: number,
	car: Model?,
	ownCar: boolean,
	carParts: { BasePart },
	carRel: { CFrame },
	carCFs: { CFrame }, -- reused BulkMoveTo buffer
	tries: number,
}

local turntables: { [BasePart]: Turntable } = {}
local SPIN_SPEED = 2 * math.pi / SPIN_PERIOD

local function topOf(part: BasePart): number
	local cf, s = part.CFrame, part.Size
	local half = (math.abs(cf.RightVector.Y) * s.X + math.abs(cf.UpVector.Y) * s.Y + math.abs(cf.LookVector.Y) * s.Z) / 2
	return part.Position.Y + half
end

local function releaseCar(tt: Turntable)
	local car = tt.car
	if car then
		if tt.ownCar then
			car:Destroy()
		elseif car.Parent then
			-- a server car: put it back where the server left it
			local frame = CFrame.new(tt.centre)
			for i, p in tt.carParts do
				if p.Parent then
					p.CFrame = frame * tt.carRel[i]
				end
			end
		end
	end
	tt.car = nil
	tt.ownCar = false
	table.clear(tt.carParts)
	table.clear(tt.carRel)
	table.clear(tt.carCFs)
end

local function adoptCar(tt: Turntable, car: Model, own: boolean)
	releaseCar(tt)
	tt.car = car
	tt.ownCar = own
	local inverse = CFrame.new(tt.centre):Inverse()
	for _, d in car:GetDescendants() do
		if d:IsA("BasePart") and d.Anchored then
			table.insert(tt.carParts, d)
			table.insert(tt.carRel, inverse * d.CFrame)
			table.insert(tt.carCFs, d.CFrame)
		end
	end
end

local function cloneDisplayCar(tt: Turntable): Model?
	local v = Vehicles.ById[tt.slot]
	local folder = fxFolder
	if not v or not folder then
		return nil
	end
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local lib = assets and assets:FindFirstChild("Vehicles")
	local template = lib and lib:FindFirstChild(v.asset)
	if not (template and template:IsA("Model")) then
		return nil
	end
	local car = template:Clone()
	car.Name = "Showroom_" .. tt.slot
	for _, d in car:GetDescendants() do
		if
			d:IsA("Seat")
			or d:IsA("VehicleSeat")
			or d:IsA("BaseScript")
			or d:IsA("ModuleScript")
			or d:IsA("ProximityPrompt")
			or d:IsA("ClickDetector")
			or d:IsA("Sound")
		then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
	-- templates are not authored at their ladder length; scale like GhostCars does
	car:PivotTo(CFrame.new())
	local ext = car:GetExtentsSize()
	if ext.Z > 0.5 and math.abs(ext.Z - v.length) / v.length > 0.2 then
		car:ScaleTo(car:GetScale() * v.length / ext.Z)
	end
	-- centre it on the disc and stand it on the top surface, whatever the template's pivot
	local top = topOf(tt.part)
	car:PivotTo(CFrame.new(tt.centre.X, top, tt.centre.Z))
	local box, size = car:GetBoundingBox()
	local shift = Vector3.new(tt.centre.X - box.Position.X, top + 0.05 - (box.Position.Y - size.Y / 2), tt.centre.Z - box.Position.Z)
	car:PivotTo(car:GetPivot() + shift)
	car.Parent = folder
	return car
end

local function findServerCar(slot: string): Model?
	for _, inst in CollectionService:GetTagged("ShowroomCar") do
		if inst:IsA("Model") and inst:GetAttribute("ShowroomSlot") == slot then
			return inst
		end
	end
	return nil
end

local function tryBuildCar(tt: Turntable)
	if turntables[tt.part] ~= tt or tt.car then
		return
	end
	local serverCar = findServerCar(tt.slot)
	if serverCar then
		adoptCar(tt, serverCar, false)
		return
	end
	local car = cloneDisplayCar(tt)
	if car then
		adoptCar(tt, car, true)
		return
	end
	tt.tries += 1
	if tt.tries < CAR_TRIES then
		task.delay(CAR_RETRY, tryBuildCar, tt)
	end
end

local function addTurntable(inst: Instance)
	if not inst:IsA("BasePart") or turntables[inst] then
		return
	end
	local slot = str(inst:GetAttribute("ShowroomSlot")) or ""
	local centre = inst.Position
	local tt: Turntable = {
		part = inst,
		slot = slot,
		centre = centre,
		rel = CFrame.new(centre):Inverse() * inst.CFrame,
		phase = (centre.X * 0.37 + centre.Z * 0.11) % (2 * math.pi),
		car = nil,
		ownCar = false,
		carParts = {},
		carRel = {},
		carCFs = {},
		tries = 0,
	}
	turntables[inst] = tt
	tryBuildCar(tt)
end

local function removeTurntable(inst: Instance)
	local tt = turntables[inst :: BasePart]
	if not tt then
		return
	end
	turntables[inst :: BasePart] = nil
	releaseCar(tt)
	if inst.Parent then
		tt.part.CFrame = CFrame.new(tt.centre) * tt.rel
	end
end

local function onShowroomCar(inst: Instance)
	if not inst:IsA("Model") then
		return
	end
	local slot = inst:GetAttribute("ShowroomSlot")
	for _, tt in turntables do
		if tt.slot == slot and tt.car ~= inst then
			adoptCar(tt, inst, false)
		end
	end
end

local function onShowroomCarRemoved(inst: Instance)
	for _, tt in turntables do
		if tt.car == inst then
			releaseCar(tt)
			tt.tries = 0
			tryBuildCar(tt)
		end
	end
end

local function spin()
	if next(turntables) == nil then
		return
	end
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	local base = os.clock() * SPIN_SPEED
	for part, tt in turntables do
		if (tt.centre - camPos).Magnitude < SPIN_RANGE then
			local frame = CFrame.new(tt.centre) * CFrame.Angles(0, base + tt.phase, 0)
			part.CFrame = frame * tt.rel
			local n = #tt.carParts
			if n > 0 then
				local cfs, rel = tt.carCFs, tt.carRel
				for i = 1, n do
					cfs[i] = frame * rel[i]
				end
				local ok = pcall(workspace.BulkMoveTo, workspace, tt.carParts, cfs, Enum.BulkMoveMode.FireCFrameChanged)
				if not ok then
					-- a part of a server car left the world: re-collect what is still there
					local car = tt.car
					if car and car.Parent and not tt.ownCar then
						adoptCar(tt, car, false)
					else
						releaseCar(tt)
						tt.tries = 0
						tryBuildCar(tt)
					end
				end
			end
		end
	end
end

------------------------------------------------------------------------------------------------
-- Showroom: plaques

type Plaque = { gui: SurfaceGui, original: SurfaceGui? }
local plaques: { [BasePart]: Plaque } = {}

local function specLine(v: Vehicles.Vehicle): string
	local kind = if v.pass then "GAME PASS" else string.upper(Vehicles.className(v))
	if v.flying then
		return kind .. "  •  FLIES ANYWHERE"
	end
	return string.format("%s  •  %d km/h", kind, math.floor(v.vmax * Vehicles.DISPLAY_SPEED_SCALE + 0.5))
end

local function buildPlaque(inst: BasePart)
	if plaques[inst] then
		return
	end
	local slot = inst:GetAttribute("ShowroomSlot")
	local v = if type(slot) == "string" then Vehicles.ById[slot] else nil
	if not v then
		return
	end
	local original = inst:FindFirstChildWhichIsA("SurfaceGui")
	local face = if original then original.Face else Enum.NormalId.Right
	local dims = faceSize(inst.Size, face)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "PlaqueFX"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = math.clamp(math.floor(320 / math.max(dims.X, 0.5)), 20, 200)
	gui.LightInfluence = 0
	gui.Brightness = 1.2
	gui.MaxDistance = 160

	local card = Kit.frame({ Name = "Card", Color = C.Carbon, Radius = 0, Parent = gui })
	Kit.gradient(card, Color3.new(1, 1, 1), rgb(176, 178, 190), 90)
	Kit.frame({ Name = "Stripe", Color = C.Gold, Radius = 0, Size = UDim2.fromScale(0.022, 0.84), Position = UDim2.fromScale(0.035, 0.08), Parent = card })
	Kit.text({
		Name = "Name",
		Text = string.upper(v.name),
		Font = Kit.Fonts.Black,
		Color = C.Gold,
		Scaled = true,
		MaxSize = 48,
		Outline = true,
		Size = UDim2.fromScale(0.86, 0.3),
		Position = UDim2.fromScale(0.09, 0.07),
		Parent = card,
	})
	Kit.text({
		Name = "Spec",
		Text = specLine(v),
		Font = Kit.Fonts.SemiBold,
		Color = C.SubText,
		Scaled = true,
		MaxSize = 20,
		Outline = true,
		Size = UDim2.fromScale(0.86, 0.13),
		Position = UDim2.fromScale(0.09, 0.39),
		Parent = card,
	})
	Kit.frame({ Name = "Rule", Color = C.Line, Radius = 0, Size = UDim2.new(0.86, 0, 0, 2), Position = UDim2.fromScale(0.09, 0.57), Parent = card })
	Kit.text({
		Name = "Blurb",
		Text = v.blurb,
		Font = Kit.Fonts.Regular,
		Color = C.Text,
		Scaled = true,
		MaxSize = 24,
		Wrapped = true,
		Outline = true,
		YAlign = Enum.TextYAlignment.Top,
		Size = UDim2.fromScale(0.86, 0.32),
		Position = UDim2.fromScale(0.09, 0.62),
		Parent = card,
	})

	if original then
		original.Enabled = false
	end
	gui.Parent = inst
	plaques[inst] = { gui = gui, original = original }
end

local function addPlaque(inst: Instance)
	if inst:IsA("BasePart") and not plaques[inst] then
		withBuilderGui(inst, "ShowroomPlaque", buildPlaque)
	end
end

local function removePlaque(inst: Instance)
	local p = plaques[inst :: BasePart]
	if not p then
		return
	end
	plaques[inst :: BasePart] = nil
	p.gui:Destroy()
	local original = p.original
	if original and original.Parent then
		original.Enabled = true
	end
end

------------------------------------------------------------------------------------------------
-- Big screens

type Row = { frame: Frame, pos: TextLabel, bar: Frame, name: TextLabel, gap: TextLabel }
type Screen = {
	part: BasePart,
	gui: SurfaceGui,
	original: SurfaceGui?,
	chip: Frame,
	chipText: TextLabel,
	kicker: TextLabel,
	big: TextLabel,
	sub: TextLabel,
	rows: Frame,
	row: { Row },
	lights: Frame,
	lamps: { Frame },
	winner: TextLabel,
	lastChip: string,
}

type RowView = { show: boolean, pos: string, name: string, gap: string, color: Color3 }
type View = {
	chip: string,
	chipColor: Color3,
	chipText: Color3, -- dark on the bright green / gold chips, white on red / grey
	kicker: string,
	big: string,
	sub: string,
	mode: string, -- "text" | "rows" | "lights"
	lit: number,
	winner: string,
	rows: { RowView },
}

local screens: { [BasePart]: Screen } = {}
local LAMP_OFF = rgb(48, 10, 12)
local LAMP_ON = rgb(255, 34, 34)

local view: View = {
	chip = "NEXT RACE",
	chipColor = C.PanelLight,
	chipText = C.Text,
	kicker = "",
	big = "",
	sub = "",
	mode = "text",
	lit = 0,
	winner = "NONE YET",
	rows = {
		{ show = false, pos = "", name = "", gap = "", color = C.Line },
		{ show = false, pos = "", name = "", gap = "", color = C.Line },
		{ show = false, pos = "", name = "", gap = "", color = C.Line },
	},
}

local function screenAccent(part: BasePart): Color3
	local plot = plotModelOf(part)
	local team = plot and teamOf(plot:GetAttribute("TeamId"))
	return if team then Color3.fromHex(team.primary) else C.Red
end

local function label(parent: Instance, name: string, font: Font, color: Color3, pos: UDim2, size: UDim2, align: Enum.TextXAlignment?): TextLabel
	return Kit.text({
		Name = name,
		Text = "",
		Font = font,
		Color = color,
		Scaled = true,
		Outline = true, -- light text at 18 px and up; off on the dark chip ink and under 18 px
		XAlign = align,
		Position = pos,
		Size = size,
		Parent = parent,
	})
end

local function buildScreen(inst: BasePart)
	if screens[inst] then
		return
	end
	local original = inst:FindFirstChildWhichIsA("SurfaceGui")
	local face = if original then original.Face else Enum.NormalId.Front
	local dims = faceSize(inst.Size, face)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "BroadcastFX"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = math.clamp(math.floor(SCREEN_CANVAS / math.max(dims.X, 1)), 6, 80)
	gui.LightInfluence = 0
	gui.Brightness = if original then math.max(original.Brightness, 1.2) else 1.4

	local bg = Kit.frame({ Name = "Background", Color = C.Carbon, Radius = 0, Parent = gui })
	Kit.gradient(bg, Color3.new(1, 1, 1), rgb(150, 152, 168), 90)

	local header = Kit.frame({ Name = "Header", Color = C.Panel, Radius = 0, Size = UDim2.fromScale(1, 0.2), Parent = bg })
	local title = label(header, "Title", Kit.Fonts.BlackItalic, C.Text, UDim2.fromScale(0.035, 0.18), UDim2.fromScale(0.6, 0.64))
	title.Text = "PADDOCK GRAND PRIX"
	local chip = Kit.frame({
		Name = "Chip",
		Color = C.PanelLight,
		Radius = 6,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.fromScale(0.965, 0.18),
		Size = UDim2.fromScale(0.28, 0.64),
		Parent = header,
	})
	local chipText = label(chip, "Text", Kit.Fonts.Black, C.Text, UDim2.fromScale(0.06, 0.14), UDim2.fromScale(0.88, 0.72), Enum.TextXAlignment.Center)
	Kit.frame({ Name = "Accent", Color = screenAccent(inst), Radius = 0, Position = UDim2.fromScale(0, 0.2), Size = UDim2.fromScale(1, 0.018), Parent = bg })

	local kicker = label(bg, "Kicker", Kit.Fonts.SemiBold, C.SubText, UDim2.fromScale(0.045, 0.265), UDim2.fromScale(0.91, 0.095))
	local big = label(bg, "Big", Kit.Fonts.Number, C.Text, UDim2.fromScale(0.045, 0.37), UDim2.fromScale(0.91, 0.27))
	local sub = label(bg, "Sub", Kit.Fonts.Bold, C.SubText, UDim2.fromScale(0.045, 0.665), UDim2.fromScale(0.91, 0.08))

	local rows = Kit.frame({ Name = "Rows", Transparency = 1, Radius = 0, Position = UDim2.fromScale(0.045, 0.37), Size = UDim2.fromScale(0.91, 0.395), Parent = bg })
	rows.Visible = false
	local row: { Row } = {}
	for k = 1, 3 do
		local f = Kit.frame({
			Name = "Row" .. k,
			Color = C.PanelLight,
			Transparency = 0.35,
			Radius = 4,
			Position = UDim2.fromScale(0, (k - 1) * 0.345),
			Size = UDim2.fromScale(1, 0.31),
			Parent = rows,
		})
		local bar = Kit.frame({ Name = "Team", Color = C.Line, Radius = 0, Position = UDim2.fromScale(0.105, 0.15), Size = UDim2.fromScale(0.012, 0.7), Parent = f })
		table.insert(row, {
			frame = f,
			pos = label(f, "Pos", Kit.Fonts.Number, C.Text, UDim2.fromScale(0.02, 0.12), UDim2.fromScale(0.07, 0.76), Enum.TextXAlignment.Center),
			bar = bar,
			name = label(f, "Name", Kit.Fonts.Bold, C.Text, UDim2.fromScale(0.14, 0.14), UDim2.fromScale(0.55, 0.72)),
			gap = label(f, "Gap", Kit.Fonts.NumberMedium, C.SubText, UDim2.fromScale(0.71, 0.16), UDim2.fromScale(0.27, 0.68), Enum.TextXAlignment.Right),
		})
	end

	local lights = Kit.frame({ Name = "Lights", Transparency = 1, Radius = 0, Position = UDim2.fromScale(0.2, 0.39), Size = UDim2.fromScale(0.6, 0.26), Parent = bg })
	lights.Visible = false
	local lamps: { Frame } = {}
	for k = 1, 5 do
		local lamp = Kit.frame({
			Name = "Lamp" .. k,
			Color = LAMP_OFF,
			Radius = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale((k - 0.5) / 5, 0.5),
			Size = UDim2.fromScale(0.15, 0.9),
			Parent = lights,
		})
		local aspect = Instance.new("UIAspectRatioConstraint")
		aspect.AspectRatio = 1
		aspect.Parent = lamp
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(0.5, 0)
		round.Parent = lamp
		table.insert(lamps, lamp)
	end

	local footer = Kit.frame({ Name = "Footer", Color = C.Panel, Radius = 0, Position = UDim2.fromScale(0, 0.8), Size = UDim2.fromScale(1, 0.2), Parent = bg })
	local winTitle = label(footer, "Title", Kit.Fonts.Black, C.Gold, UDim2.fromScale(0.035, 0.24), UDim2.fromScale(0.24, 0.52))
	winTitle.Text = "LAST WINNER"
	local winner = label(footer, "Winner", Kit.Fonts.Bold, C.Text, UDim2.fromScale(0.3, 0.22), UDim2.fromScale(0.665, 0.56))

	if original then
		original.Enabled = false
	end
	gui.Parent = inst
	screens[inst] = {
		part = inst,
		gui = gui,
		original = original,
		chip = chip,
		chipText = chipText,
		kicker = kicker,
		big = big,
		sub = sub,
		rows = rows,
		row = row,
		lights = lights,
		lamps = lamps,
		winner = winner,
		lastChip = "",
	}
end

local function addScreen(inst: Instance)
	if inst:IsA("BasePart") and not screens[inst] then
		withBuilderGui(inst, "BigScreen", buildScreen)
	end
end

local function removeScreen(inst: Instance)
	local s = screens[inst :: BasePart]
	if not s then
		return
	end
	screens[inst :: BasePart] = nil
	s.gui:Destroy()
	local original = s.original
	if original and original.Parent then
		original.Enabled = true
	end
end

local function eventLine(ev: Races.Event?, laps: number?): string
	local name = if ev then string.upper(ev.name) else "GRAND PRIX"
	local n = laps or (if ev then ev.laps else nil)
	if n then
		return string.format("%s  •  %d %s", name, n, if n == 1 then "LAP" else "LAPS")
	end
	return name
end

-- The last RaceUpdate, but only while it belongs to the current race.
local function liveStandings(): any
	local s = standings
	if s and s.raceId == num(workspace:GetAttribute("RaceId")) then
		return s
	end
	return nil
end

local function winnerName(): string?
	local w = lastWinner
	if w and w.raceId == num(workspace:GetAttribute("RaceId")) then
		return w.name
	end
	local s = liveStandings()
	local first = s and s.cars[1]
	return if first then first.name else nil
end

local function fillRows(): boolean
	local s = liveStandings()
	if not s or #s.cars == 0 then
		return false
	end
	for k, rv in view.rows do
		local car = s.cars[k]
		rv.show = car ~= nil
		if car then
			local team = teamOf(car.team)
			rv.pos = tostring(num(car.pos) or k)
			rv.name = string.upper(car.name)
			rv.color = if team then Color3.fromHex(team.primary) else C.Line
			if car.dnf == true then
				rv.gap = "RETIRED"
			elseif k == 1 then
				rv.gap = if car.finished == true then "FINISHED" else "LEADER"
			else
				local gap = num(car.gap)
				rv.gap = if gap then Format.delta(gap) else ""
			end
		end
	end
	return true
end

local function computeView()
	local state = str(workspace:GetAttribute("RaceState")) or S.Idle
	local at = num(workspace:GetAttribute("RaceAt"))
	local evKey = workspace:GetAttribute("RaceEvent")
	local ev = if type(evKey) == "string" then Races.EventByKey[evKey] else nil
	local laps = num(workspace:GetAttribute("RaceLaps"))
	local remaining = if at then at - workspace:GetServerTimeNow() else nil
	view.mode = "text"
	if state == S.Open then
		view.chip, view.chipColor, view.chipText = "ENTRIES OPEN", C.Green, C.Carbon
		view.kicker = "LIGHTS OUT IN"
		view.big = if remaining then clockText(remaining) else "--:--"
		view.sub = eventLine(ev, laps) .. "  •  PRESS GO TO RACE"
	elseif state == S.Grid then
		view.chip, view.chipColor, view.chipText = "LIVE", C.Red, C.Text
		view.kicker = "FORMING ON THE GRID"
		view.big = if ev then string.upper(ev.name) else "GRAND PRIX"
		local n = laps or (if ev then ev.laps else nil)
		view.sub = if n then string.format("%d %s", n, if n == 1 then "LAP" else "LAPS") else ""
		-- the whole grid (AI rivals included) once RaceUpdate arrives; RaceEntrants counts players only
		local s = liveStandings()
		local cars = if s then #s.cars else 0
		local players = num(workspace:GetAttribute("RaceEntrants")) or 0
		local count, noun = cars, if cars == 1 then "DRIVER" else "DRIVERS"
		if cars == 0 then
			count, noun = players, if players == 1 then "PLAYER" else "PLAYERS"
		end
		if count > 0 then
			view.sub ..= string.format("%s%d %s", if #view.sub > 0 then "  •  " else "", count, noun)
		end
	elseif state == S.Lights then
		view.chip, view.chipColor, view.chipText = "LIVE", C.Red, C.Text
		view.kicker = "LIGHTS"
		view.mode = "lights"
		view.lit = num(workspace:GetAttribute("RaceLit")) or 0
		view.sub = eventLine(ev, laps)
	elseif state == S.Racing or state == S.Finishing then
		view.chip, view.chipColor, view.chipText = "LIVE", C.Red, C.Text
		local s = liveStandings()
		local total = math.max(1, laps or (if ev then ev.laps else 1))
		local leaderLap = if s then num(s.leaderLap) else nil
		if state == S.Finishing then
			view.kicker = "CHEQUERED FLAG"
		elseif leaderLap then
			-- leaderLap is the leader's current lap, 1-based and capped by the server
			view.kicker = string.format("LAP %d / %d", math.clamp(leaderLap, 1, total), total)
		else
			view.kicker = "RACE"
		end
		if fillRows() then
			view.mode = "rows"
		else
			view.big = if ev then string.upper(ev.name) else "GRAND PRIX"
			view.sub = eventLine(ev, laps)
		end
	elseif state == S.Results then
		view.chip, view.chipColor, view.chipText = "RESULTS", C.Gold, C.Carbon
		view.kicker = "RACE WINNER"
		local name = winnerName()
		view.big = if name then string.upper(name) else "--"
		view.sub = eventLine(ev, laps)
	else
		-- Idle already carries the next race's RaceAt / RaceEvent / RaceLaps, so count down to it
		view.chip, view.chipColor, view.chipText = "NEXT RACE", C.PanelLight, C.Text
		view.kicker = "LIGHTS OUT IN"
		view.big = if remaining and remaining > 0 then clockText(remaining) else "--:--"
		local opensIn = if remaining then remaining - Races.ENTRY_LEAD else nil
		view.sub = if opensIn and opensIn > 0 then eventLine(ev, laps) .. "  •  ENTRIES OPEN IN " .. clockText(opensIn) else eventLine(ev, laps)
	end

	-- this session's RaceResult first; else the optional RaceWinner / RaceWinnerCar attributes
	-- (so a player who joined after the last race still sees who won it)
	local w = lastWinner
	local fallback = str(workspace:GetAttribute("RaceWinner"))
	if w then
		view.winner = if w.car then string.upper(w.name) .. "  •  " .. string.upper(w.car) else string.upper(w.name)
	elseif fallback and #fallback > 0 then
		local carAttr = str(workspace:GetAttribute("RaceWinnerCar"))
		local vehicle = if carAttr then Vehicles.ById[carAttr] else nil
		local carName = if vehicle then vehicle.name else carAttr
		view.winner = if carName and #carName > 0 then string.upper(fallback) .. "  •  " .. string.upper(carName) else string.upper(fallback)
	else
		view.winner = "NONE YET"
	end
end

local function paintScreen(s: Screen)
	if s.lastChip ~= view.chip then
		-- a new race phase: the body text fades in instead of snapping
		s.lastChip = view.chip
		for _, l in { s.kicker, s.big, s.sub } do
			l.TextTransparency = 1
			Kit.tween(l, SCREEN_FADE, { TextTransparency = 0 })
		end
	end
	setText(s.chipText, view.chip)
	if s.chip.BackgroundColor3 ~= view.chipColor then
		s.chip.BackgroundColor3 = view.chipColor
	end
	if s.chipText.TextColor3 ~= view.chipText then
		s.chipText.TextColor3 = view.chipText
	end
	setText(s.kicker, view.kicker)
	setText(s.winner, view.winner)
	local mode = view.mode
	s.big.Visible = mode == "text"
	s.sub.Visible = mode ~= "rows"
	s.rows.Visible = mode == "rows"
	s.lights.Visible = mode == "lights"
	if mode == "text" then
		setText(s.big, view.big)
		setText(s.sub, view.sub)
	elseif mode == "lights" then
		setText(s.sub, view.sub)
		for k, lamp in s.lamps do
			local c = if view.lit > 0 and k <= view.lit then LAMP_ON else LAMP_OFF
			if lamp.BackgroundColor3 ~= c then
				lamp.BackgroundColor3 = c
			end
		end
	else
		for k, r in s.row do
			local rv = view.rows[k]
			r.frame.Visible = rv.show
			if rv.show then
				setText(r.pos, rv.pos)
				setText(r.name, rv.name)
				setText(r.gap, rv.gap)
				if r.bar.BackgroundColor3 ~= rv.color then
					r.bar.BackgroundColor3 = rv.color
				end
			end
		end
	end
end

local function updateScreens()
	if next(screens) == nil then
		return
	end
	computeView()
	for _, s in screens do
		paintScreen(s)
	end
end

------------------------------------------------------------------------------------------------
-- Fireworks

type Burst = { seq: ColorSequence, flash: Color3 }
type Shell = {
	att: Attachment,
	trail: ParticleEmitter,
	burst: ParticleEmitter,
	glitter: ParticleEmitter,
	flash: PointLight,
	sound: Sound,
	busy: boolean,
	burstDone: boolean,
	from: Vector3,
	to: Vector3,
	t0: number,
	rise: number,
	burstAt: number,
}

local pool: { Shell } = {}
local active: { Shell } = {}
local shellConn: RBXScriptConnection? = nil
local GENERIC: { Burst } = {}
local TEAM: { [string]: { Burst } } = {}
local GOLD: { Burst } = {}
local lastRaceShow = -math.huge
local lastRecordShow = -math.huge

local function burstOf(a: Color3, b: Color3): Burst
	return {
		seq = ColorSequence.new({ ColorSequenceKeypoint.new(0, a), ColorSequenceKeypoint.new(0.5, b), ColorSequenceKeypoint.new(1, b) }),
		flash = a,
	}
end

-- Team colours lifted to full brightness so navy or racing green still read against the sky.
local function vivid(c: Color3): Color3
	local h, s, v = c:ToHSV()
	return Color3.fromHSV(h, math.min(s, 0.9), math.max(v, 0.92))
end

local function buildPalettes()
	GENERIC = {
		burstOf(rgb(255, 216, 96), rgb(255, 140, 40)),
		burstOf(rgb(255, 255, 255), rgb(170, 200, 255)),
		burstOf(rgb(255, 72, 72), rgb(255, 196, 128)),
		burstOf(rgb(84, 220, 255), rgb(64, 112, 255)),
		burstOf(rgb(124, 255, 144), rgb(236, 255, 120)),
		burstOf(rgb(214, 124, 255), rgb(255, 124, 204)),
	}
	GOLD = { burstOf(rgb(255, 226, 120), rgb(255, 170, 40)), burstOf(rgb(255, 255, 240), rgb(255, 206, 90)) }
	for _, team in Teams.List do
		local p = vivid(Color3.fromHex(team.primary))
		local a = vivid(Color3.fromHex(team.accent))
		TEAM[team.id] = { burstOf(p, a), burstOf(a, p), burstOf(rgb(255, 255, 255), p) }
	end
end

local function numberSeq(points: { { number } }): NumberSequence
	local kps = {}
	for _, pt in points do
		table.insert(kps, NumberSequenceKeypoint.new(pt[1], pt[2]))
	end
	return NumberSequence.new(kps)
end

local function emitter(parent: Instance, name: string): ParticleEmitter
	local e = Instance.new("ParticleEmitter")
	e.Name = name
	e.Texture = SPARK
	e.Enabled = false
	e.LightEmission = 1
	e.LightInfluence = 0
	e.LockedToPart = false
	e.Parent = parent
	return e
end

local function buildPool()
	local glitterColor = ColorSequence.new(rgb(255, 244, 210), rgb(255, 200, 90))
	local group = sfxGroup()
	for k = 1, POOL do
		local att = Instance.new("Attachment")
		att.Name = "Firework" .. k
		att.Parent = workspace.Terrain

		local trail = emitter(att, "Trail")
		trail.Rate = 80
		trail.EmissionDirection = Enum.NormalId.Bottom
		trail.Lifetime = NumberRange.new(0.35, 0.6)
		trail.Speed = NumberRange.new(1, 3)
		trail.SpreadAngle = Vector2.new(12, 12)
		trail.Size = numberSeq({ { 0, 0.9 }, { 1, 0 } })
		trail.Transparency = numberSeq({ { 0, 0.1 }, { 1, 1 } })
		trail.Color = ColorSequence.new(rgb(255, 214, 150), rgb(255, 130, 60))
		trail.Acceleration = Vector3.new(0, -4, 0)

		local burst = emitter(att, "Burst")
		burst.Rate = 0
		burst.Lifetime = NumberRange.new(1.3, 2)
		burst.Speed = NumberRange.new(52, 70)
		burst.SpreadAngle = Vector2.new(180, 180)
		burst.Drag = 2.4
		burst.Acceleration = Vector3.new(0, -12, 0)
		burst.Size = numberSeq({ { 0, 3.2 }, { 0.5, 2.2 }, { 1, 0 } })
		burst.Transparency = numberSeq({ { 0, 0 }, { 0.75, 0.15 }, { 1, 1 } })
		burst.Brightness = 2

		local glitter = emitter(att, "Glitter")
		glitter.Rate = 0
		glitter.Lifetime = NumberRange.new(2, 2.8)
		glitter.Speed = NumberRange.new(30, 58)
		glitter.SpreadAngle = Vector2.new(180, 180)
		glitter.Drag = 1.7
		glitter.Acceleration = Vector3.new(0, -7, 0)
		glitter.Size = numberSeq({ { 0, 1.4 }, { 1, 0.2 } })
		glitter.Transparency = numberSeq({ { 0, 0 }, { 0.2, 0.6 }, { 0.3, 0 }, { 0.5, 0.7 }, { 0.6, 0.1 }, { 0.8, 0.8 }, { 1, 1 } })
		glitter.Color = glitterColor

		local flash = Instance.new("PointLight")
		flash.Name = "Flash"
		flash.Range = 70
		flash.Brightness = 0
		flash.Shadows = false
		flash.Enabled = false
		flash.Parent = att

		local sound = Instance.new("Sound")
		sound.Name = "Bang"
		sound.SoundId = Sounds.Fireworks
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance = 80
		sound.RollOffMaxDistance = 1600
		sound.SoundGroup = group
		sound.Parent = att

		table.insert(pool, {
			att = att,
			trail = trail,
			burst = burst,
			glitter = glitter,
			flash = flash,
			sound = sound,
			busy = false,
			burstDone = false,
			from = Vector3.zero,
			to = Vector3.zero,
			t0 = 0,
			rise = 1,
			burstAt = 0,
		})
	end
end

local function explode(sh: Shell, now: number)
	sh.burstDone = true
	sh.burstAt = now
	sh.trail.Enabled = false
	sh.att.WorldPosition = sh.to
	sh.burst:Emit(rng:NextInteger(95, 125))
	sh.glitter:Emit(rng:NextInteger(36, 52))
	sh.flash.Brightness = FLASH_BRIGHTNESS
	sh.flash.Enabled = true
	-- routed through the Sfx group when it exists (it applies settings.sfx), else scaled here
	local vol = if sh.sound.SoundGroup then 1 else sfxVolume()
	if vol > 0 then
		sh.sound.Volume = 0.75 * vol
		sh.sound.PlaybackSpeed = rng:NextNumber(0.92, 1.08)
		sh.sound.TimePosition = 0
		sh.sound:Play()
	end
end

local function stepShells()
	local now = os.clock()
	for i = #active, 1, -1 do
		local sh = active[i]
		if not sh.burstDone then
			local u = math.min((now - sh.t0) / sh.rise, 1)
			local e = 1 - (1 - u) * (1 - u)
			sh.att.WorldPosition = sh.from:Lerp(sh.to, e)
			if u >= 1 then
				explode(sh, now)
			end
		else
			local ft = now - sh.burstAt
			if ft < FLASH_TIME then
				sh.flash.Brightness = FLASH_BRIGHTNESS * (1 - ft / FLASH_TIME)
			elseif sh.flash.Enabled then
				sh.flash.Enabled = false
			end
			if ft > SHELL_LIFE then
				sh.busy = false
				active[i] = active[#active]
				active[#active] = nil
			end
		end
	end
	if #active == 0 then
		local conn = shellConn
		if conn then
			conn:Disconnect()
			shellConn = nil
		end
	end
end

local function launch(spot: Vector3, burst: Burst)
	local sh: Shell? = nil
	for _, s in pool do
		if not s.busy then
			sh = s
			break
		end
	end
	if not sh then
		return
	end
	local shell = sh :: Shell
	shell.busy = true
	shell.burstDone = false
	shell.to = spot + Vector3.new(rng:NextNumber(-16, 16), rng:NextNumber(-6, 12), rng:NextNumber(-16, 16))
	shell.from = Vector3.new(shell.to.X + rng:NextNumber(-5, 5), math.max(spot.Y - LAUNCH_DROP, 2), shell.to.Z + rng:NextNumber(-5, 5))
	shell.t0 = os.clock()
	shell.rise = rng:NextNumber(RISE[1], RISE[2])
	shell.att.WorldPosition = shell.from
	shell.burst.Color = burst.seq
	shell.flash.Color = burst.flash
	shell.trail.Enabled = true
	table.insert(active, shell)
	if not shellConn then
		shellConn = RunService.Heartbeat:Connect(stepShells)
	end
end

local function show(spots: { Vector3 }, palette: { Burst }, count: number, duration: number)
	if #spots == 0 or #palette == 0 then
		return
	end
	for i = 1, count do
		local spot = spots[(i - 1) % #spots + 1]
		local burst = palette[rng:NextInteger(1, #palette)]
		task.delay((i - 1) / count * duration + rng:NextNumber(0, 0.3), launch, spot, burst)
	end
end

-- FireworkSpot markers: inside the given plot (`userId`), or outside every plot (nil).
local function taggedSpots(userId: number?): { Vector3 }
	local out = {}
	for _, inst in CollectionService:GetTagged("FireworkSpot") do
		if inst:IsA("BasePart") and inst.Parent then
			local plot = plotModelOf(inst)
			local wanted = if userId == nil then plot == nil else plot ~= nil and plot:GetAttribute("OwnerUserId") == userId
			if wanted then
				table.insert(out, inst.Position)
			end
		end
	end
	return out
end

-- Over the circuit: world spots, else behind the main-straight grandstands.
local function circuitSpots(): { Vector3 }
	local spots = taggedSpots(nil)
	if #spots > 0 then
		return spots
	end
	local cfg = circuit()
	if cfg and type(cfg.Stands) == "table" then
		for _, s in cfg.Stands do
			if type(s) == "table" and num(s.x) and num(s.z) and s.name ~= "Chicane" then
				local fz = num(s.fz) or 1
				local depth = num(s.depth) or 25
				table.insert(spots, Vector3.new(s.x, 85, s.z - fz * (depth + 45)))
			end
		end
	end
	if #spots == 0 then
		spots = { Vector3.new(-320, 85, -418), Vector3.new(80, 85, -418), Vector3.new(600, 85, -418) }
	end
	return spots
end

-- Over the local player's own plot: its harbour spots, else above the plot's sea edge.
local function ownPlotSpots(): { Vector3 }
	local spots = taggedSpots(player.UserId)
	if #spots > 0 then
		return spots
	end
	local plots = plotsFolder()
	if plots then
		for _, plot in plots:GetChildren() do
			local origin = plot:GetAttribute("Origin")
			if plot:GetAttribute("OwnerUserId") == player.UserId and typeof(origin) == "CFrame" then
				for _, x in { -160, 0, 160 } do
					table.insert(spots, origin:PointToWorldSpace(Vector3.new(x, 70, 300)))
				end
			end
		end
	end
	if #spots == 0 then
		local cam = workspace.CurrentCamera
		if cam then
			local look = cam.CFrame.LookVector
			local flat = Vector3.new(look.X, 0, look.Z)
			local ahead = if flat.Magnitude > 0.1 then flat.Unit else Vector3.zAxis
			local p = cam.CFrame.Position + ahead * 180
			spots = { Vector3.new(p.X, 85, p.Z) }
		end
	end
	return spots
end

local function paletteFor(teamId: any): { Burst }
	local team = teamOf(teamId)
	return if team then TEAM[team.id] else GENERIC
end

local function raceShow(teamId: any)
	if os.clock() - lastRaceShow < SHOW_COOLDOWN then
		return
	end
	lastRaceShow = os.clock()
	show(circuitSpots(), paletteFor(teamId), 14, 5)
end

local function onCelebrate(kind: any, id: any)
	if kind == "Record" then
		local onCircuit = id == "PaddockGP"
		if os.clock() - lastRecordShow < (if onCircuit then SHOW_COOLDOWN else PLOT_RECORD_COOLDOWN) then
			return
		end
		lastRecordShow = os.clock()
		if onCircuit then
			show(circuitSpots(), GOLD, 8, 3.2)
		else
			show(ownPlotSpots(), GOLD, 2, 0.8)
		end
	elseif kind == "RaceWin" then
		raceShow(player:GetAttribute("TeamId"))
	end
end

local function onRaceResult(result: any)
	if type(result) ~= "table" or type(result.awards) ~= "table" then
		return
	end
	local first = result.awards[1]
	if type(first) ~= "table" or type(first.name) ~= "string" or type(first.id) ~= "string" then
		return
	end
	local car = carById(first.id)
	local vehicle = car and Vehicles.ById[car.vehicle]
	lastWinner = { name = first.name, car = if vehicle then vehicle.name else nil, raceId = num(result.raceId) }
	local record = false
	for _, a in result.awards do
		if type(a) == "table" and a.newRecord == true then
			record = true
		end
	end
	raceShow(car and car.team)
	if record then
		task.delay(5.5, show, circuitSpots(), GOLD, 6, 2.5)
	end
	updateScreens()
end

local function onRaceUpdate(s: any)
	if validStandings(s) then
		standings = s
	end
end

------------------------------------------------------------------------------------------------
-- Palm sway

type Palm = {
	pivot: Vector3,
	phase: number,
	parts: { BasePart },
	rel: { CFrame }, -- frond CFrame with the pivot subtracted
	axis: { Vector3 }, -- across each frond, horizontal (its flutter axis)
	flutter: { number }, -- per-frond phase; both segments of a frond share it
	active: boolean,
}

local palms: { [any]: Palm } = {}
local frondPalm: { [BasePart]: Palm } = {}
local crownPalm: { [BasePart]: Palm } = {}
local crownCells: { [number]: { BasePart } } = {}
local pending: { [BasePart]: number } = {}
local bulkParts: { BasePart } = {}
local bulkCFs: { CFrame } = {}
local bulkCount = 0
local UP = Vector3.new(0, 1, 0)
local windAxis = UP:Cross(Vector3.new(0.8, 0, 0.6))
local windScale = 1

local function cellKey(x: number, z: number): number
	return math.floor(x / CELL) * 65536 + math.floor(z / CELL)
end

local function isFrond(inst: Instance): boolean
	local n = inst.Name
	return (string.find(n, "Frond", 1, true) ~= nil or string.find(n, "frond", 1, true) ~= nil) and inst:IsA("BasePart")
end

local function newPalm(pivot: Vector3): Palm
	return {
		pivot = pivot,
		phase = (pivot.X * 0.131 + pivot.Z * 0.173) % (2 * math.pi),
		parts = {},
		rel = {},
		axis = {},
		flutter = {},
		active = false,
	}
end

local function attach(palm: Palm, part: BasePart)
	local offset = part.Position - palm.pivot
	local out = Vector3.new(offset.X, 0, offset.Z)
	local axis = if out.Magnitude > 0.05 then out.Unit:Cross(UP) else Vector3.xAxis
	table.insert(palm.parts, part)
	table.insert(palm.rel, part.CFrame - palm.pivot)
	table.insert(palm.axis, axis)
	table.insert(palm.flutter, math.floor(math.atan2(out.Z, out.X) * 100 + 0.5) / 50)
	frondPalm[part] = palm
end

local function restorePalm(palm: Palm)
	for i, part in palm.parts do
		if part.Parent then
			part.CFrame = palm.rel[i] + palm.pivot
		end
	end
end

local function detach(part: BasePart)
	pending[part] = nil
	local palm = frondPalm[part]
	if not palm then
		return
	end
	frondPalm[part] = nil
	local i = table.find(palm.parts, part)
	if i then
		local last = #palm.parts
		palm.parts[i], palm.rel[i], palm.axis[i], palm.flutter[i] = palm.parts[last], palm.rel[last], palm.axis[last], palm.flutter[last]
		palm.parts[last], palm.rel[last], palm.axis[last], palm.flutter[last] = nil, nil, nil, nil
	end
	if #palm.parts == 0 then
		for key, p in palms do
			if p == palm and not crownPalm[key] then
				palms[key] = nil
			end
		end
	end
end

local function addCrown(part: BasePart)
	if crownPalm[part] then
		return
	end
	local palm = newPalm(part.Position)
	crownPalm[part] = palm
	palms[part] = palm
	local key = cellKey(part.Position.X, part.Position.Z)
	local list = crownCells[key]
	if not list then
		list = {}
		crownCells[key] = list
	end
	table.insert(list, part)
end

local function removeCrown(part: BasePart)
	local palm = crownPalm[part]
	if not palm then
		return
	end
	crownPalm[part] = nil
	local list = crownCells[cellKey(palm.pivot.X, palm.pivot.Z)]
	local i = list and table.find(list, part)
	if list and i then
		list[i] = list[#list]
		list[#list] = nil
	end
	if #palm.parts == 0 then
		palms[part] = nil
	end
end

local function nearestCrown(pos: Vector3): Palm?
	local cx, cz = math.floor(pos.X / CELL), math.floor(pos.Z / CELL)
	local best, bestD = nil :: Palm?, CROWN_MATCH
	for dx = -1, 1 do
		for dz = -1, 1 do
			local list = crownCells[(cx + dx) * 65536 + (cz + dz)]
			if list then
				for _, crown in list do
					local d = (crown.Position - pos).Magnitude
					if d < bestD then
						best, bestD = crownPalm[crown], d
					end
				end
			end
		end
	end
	return best
end

local function onDescendantAdded(inst: Instance)
	if inst.Name == "PalmCrown" and inst:IsA("BasePart") then
		addCrown(inst)
	elseif isFrond(inst) then
		pending[inst :: BasePart] = os.clock()
	end
end

local function onDescendantRemoving(inst: Instance)
	if not inst:IsA("BasePart") then
		return
	end
	if crownPalm[inst] then
		removeCrown(inst)
	elseif frondPalm[inst] or pending[inst] then
		detach(inst)
	end
end

local function refreshPalms()
	local now = os.clock()
	for part, seen in pending do
		if part.Parent == nil then
			pending[part] = nil
		else
			local palm = nearestCrown(part.Position)
			if not palm and now - seen > ORPHAN_AFTER then
				-- no crown: sway about the frond's own root end
				palm = newPalm(part.Position - part.CFrame.LookVector * (part.Size.Z / 2))
				palms[part] = palm
			end
			if palm then
				pending[part] = nil
				attach(palm, part)
			end
		end
	end

	local wind = workspace.GlobalWind
	local flat = Vector3.new(wind.X, 0, wind.Z)
	if flat.Magnitude > 0.5 then
		windAxis = UP:Cross(flat.Unit)
		windScale = math.clamp(flat.Magnitude / 20, 0.6, 1.6)
	end

	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	local camPos = cam.CFrame.Position
	for _, palm in palms do
		local near = (palm.pivot - camPos).Magnitude < SWAY_RANGE
		if near ~= palm.active then
			palm.active = near
			if not near then
				restorePalm(palm)
			end
		end
	end
end

local function swayPalms()
	local t = os.clock()
	local n = 0
	for _, palm in palms do
		if palm.active then
			local sway = (LEAN + SWAY_AMP * math.sin(t * SWAY_W + palm.phase) + GUST_AMP * math.sin(t * GUST_W + palm.phase * 0.37)) * windScale
			local palmRot = CFrame.fromAxisAngle(windAxis, sway)
			local rot = palmRot
			local lastFlutter = math.huge
			local rel, axis, flutter, pivot = palm.rel, palm.axis, palm.flutter, palm.pivot
			for i, part in palm.parts do
				local f = flutter[i]
				if f ~= lastFlutter then
					lastFlutter = f
					rot = palmRot * CFrame.fromAxisAngle(axis[i], FLUTTER_AMP * windScale * math.sin(t * FLUTTER_W + palm.phase + f))
				end
				n += 1
				bulkParts[n] = part
				bulkCFs[n] = rot * rel[i] + pivot
			end
		end
	end
	for i = bulkCount, n + 1, -1 do
		bulkParts[i] = nil
		bulkCFs[i] = nil
	end
	bulkCount = n
	if n > 0 then
		local ok = pcall(workspace.BulkMoveTo, workspace, bulkParts, bulkCFs, Enum.BulkMoveMode.FireCFrameChanged)
		if not ok then
			-- a frond left the world between refreshes: drop the stale ones now
			for i = n, 1, -1 do
				local part = bulkParts[i]
				if part.Parent == nil then
					detach(part)
				end
			end
		end
	end
end

------------------------------------------------------------------------------------------------
-- Init

function WorldFX.init()
	if started then
		return
	end
	started = true

	local folder = Instance.new("Folder")
	folder.Name = "WorldFX"
	folder.Parent = workspace
	fxFolder = folder

	buildPalettes()
	buildPool()

	watchTag("ShowroomTurntable", addTurntable, removeTurntable)
	watchTag("ShowroomCar", onShowroomCar, onShowroomCarRemoved)
	watchTag("ShowroomPlaque", addPlaque, removePlaque)
	watchTag("BigScreen", addScreen, removeScreen)

	workspace.DescendantAdded:Connect(onDescendantAdded)
	workspace.DescendantRemoving:Connect(onDescendantRemoving)
	for _, inst in workspace:GetDescendants() do
		onDescendantAdded(inst)
	end

	RunService.PreRender:Connect(spin)

	local swayAcc, refreshAcc, screenAcc = 0, math.huge, math.huge
	RunService.Heartbeat:Connect(function(dt: number)
		refreshAcc += dt
		if refreshAcc >= SWAY_REFRESH then
			refreshAcc = 0
			refreshPalms()
		end
		swayAcc += dt
		if swayAcc >= 1 / SWAY_RATE then
			swayAcc = 0
			swayPalms()
		end
		screenAcc += dt
		if screenAcc >= 1 / SCREEN_RATE then
			screenAcc = 0
			updateScreens()
		end
	end)

	task.spawn(function()
		Net.event("RaceUpdate").OnClientEvent:Connect(onRaceUpdate)
		Net.event("RaceResult").OnClientEvent:Connect(onRaceResult)
		Net.event("Celebrate").OnClientEvent:Connect(onCelebrate)
	end)
end

return WorldFX
