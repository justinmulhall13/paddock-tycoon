--!strict
-- Grand Prix race UI, in the style of a TV timing package (docs/specs/grand-prix.md §8).
--
--   * Registration banner (RaceState Open): event, countdown to lights out, JOIN / LEAVE and the
--     car you would race.
--   * Next-race chip (top right, Idle): countdown plus a PRACTICE button. Non-entrants see a
--     LIVE chip while a race runs.
--   * Start lights: five big red light pairs for entrants, and the world's RaceLight parts
--     (tag RaceLight, attribute Index) for everyone.
--   * Timing tower (left) during Racing / Finishing: position, team bar, name, gap.
--   * Lap panel (top centre): race laps, GP-circuit practice laps and the owner's plot laps
--     (Lap / Sector events), with sector boxes and a purple flash on a race-fastest lap.
--   * Results card for entrants (count-up prize, fastest-lap and record badges) and a compact
--     podium toast for everyone else.
--   * Practice-lap popup.
--
-- Lap timers run on the client from local start-line crossings (instant feedback); the server's
-- Lap / PracticeLap / RaceUpdate payloads are authoritative for every recorded time.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Teams = require(Shared.Config.Teams)
local Vehicles = require(Shared.Config.Vehicles)
local Sounds = require(Shared.Config.Sounds)
local World = require(Shared.Config.World)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local State = require(script.Parent.Parent.State)

-- Soft dependency: registration, start lights, the tower and results keep working (on foot)
-- even if the drive stack fails to load.
local driveOk, driveModule = pcall(require, script.Parent.Parent.Controllers.DriveController)
local DriveController: any = if driveOk then driveModule else nil
if not driveOk then
	warn("[RaceHud] DriveController unavailable, lap timing limited to on-foot: " .. tostring(driveModule))
end

local function drivenVehicle(): Model?
	if not DriveController then
		return nil
	end
	local ok, v = pcall(DriveController.vehicle)
	return if ok and typeof(v) == "Instance" and v:IsA("Model") then v else nil
end

local function seated(): boolean
	if not DriveController then
		return false
	end
	local ok, on = pcall(DriveController.active)
	return ok and on == true
end

local RaceHud = {}

local player = Players.LocalPlayer
local MY_ID = "p" .. player.UserId

local C = Kit.Colors
local BOX_IDLE = Color3.fromRGB(40, 42, 54)
local ROW_BG = Color3.fromRGB(16, 17, 24)
local ROW_MINE = Color3.fromRGB(52, 55, 72)
local LAMP_OFF = Color3.fromRGB(48, 10, 12)
local LAMP_ON = Color3.fromRGB(255, 34, 34)
local GAIN = Color3.fromRGB(30, 150, 70)
local LOSS = Color3.fromRGB(170, 34, 34)
local DIM_TEXT = Color3.fromRGB(110, 114, 132)

local TICK = 0.1 -- lap clock / countdown rate
local WRAP_WINDOW = 18 -- frames either side of the line that count as "at the line" (matches Laps)
local LOST_MARGIN = 2.5 -- track widths off the centreline before the local clock stops
local MIN_PROGRESS = 0.9 -- fraction of the lap covered in order before a crossing completes it (Laps)
local SAME_CROSSING = 2 -- seconds: a second report of a crossing this soon is the same crossing
local SECTOR_HOLD = 3 -- seconds the last lap's sectors stay up after the line
local LIGHTS_OUT_SHOW = 1.6
local RESULT_SHOW = Races.RESULTS_SECONDS + 4
-- Timing tower placement. On touch screens it moves up and shrinks so it ends above the
-- drive controls (DriveInput's steering cluster starts about 68 % down a phone screen).
local TOWER_W = 284
local TOWER_H = 42 + Races.MAX_GRID * 30
local TOWER_TOP = 150
local TOWER_TOP_TOUCH = 64
local TOUCH_CONTROLS_TOP = 0.66
local TOAST_SHOW = 10
local TOAST_TOP = 160
local TOAST_TOP_TOUCH = 64 -- the chip's slot
-- Touch floor (TopBar and Tablet keep one too): on touch screens the top panels stay at
-- TOUCH_SCALE unless the lap panel and the chip would meet, and the buttons and result rows grow
-- in design px so they still reach a 44 px target and 12 px text where their panel has room.
local TOUCH_SCALE = 0.75
local TOUCH_TARGET = 44
local TOUCH_TEXT = 12
local LAP_W, CHIP_W, TOAST_W = 480, 260, 300 -- design widths sharing the top of the screen
local MAX_ROWS = Races.MAX_GRID
local BUTTON_COOLDOWN = 0.75

local POP_IN = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FLASH = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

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

local function teamOf(id: any): Teams.Team?
	return if type(id) == "string" then Teams.ById[id] else nil
end

local function teamColor(id: any): Color3
	local t = teamOf(id)
	return if t then Color3.fromHex(t.primary) else C.Line
end

local function myTeamColor(): Color3
	local t = teamOf(player:GetAttribute("TeamId"))
	return if t then Color3.fromHex(t.primary) else Kit.accent
end

local function clockText(seconds: number): string
	local t = math.max(0, math.ceil(seconds))
	local h = t // 3600
	local m = (t % 3600) // 60
	local s = t % 60
	if h > 0 then
		return string.format("%d:%02d:%02d", h, m, s)
	end
	return string.format("%d:%02d", m, s)
end

local function liveTime(tenths: number): string
	local m = tenths // 600
	local s = (tenths % 600) // 10
	return string.format("%d:%02d.%d", m, s, tenths % 10)
end

local function sectorTime(seconds: number): string
	if seconds >= 60 then
		return Format.lapTime(seconds)
	end
	return string.format("%.3f", math.floor(seconds * 1000 + 0.5) / 1000)
end

local function setText(label: TextLabel, text: string)
	if label.Text ~= text then
		label.Text = text
	end
end

local function serverNow(): number
	return workspace:GetServerTimeNow()
end

local function raceState(): string
	return str(workspace:GetAttribute("RaceState")) or Races.States.Idle
end

local function eventOf(key: any): Races.Event?
	return if type(key) == "string" then Races.EventByKey[key] else nil
end

local function entered(): boolean
	local id = workspace:GetAttribute("RaceId")
	local mine = player:GetAttribute("RaceEntered")
	return id ~= nil and mine ~= nil and mine == id
end

local function isRacing(s: string): boolean
	return s == Races.States.Racing or s == Races.States.Finishing
end

-- CircuitPath is loaded lazily and protected: the rest of the race UI still works without it.
local circuitModule: any = nil
local circuitTried = false
local circuitCache: TrackPath.Path? = nil
local function circuitPath(): TrackPath.Path?
	if circuitCache then
		return circuitCache
	end
	if not circuitTried then
		circuitTried = true
		local track = Shared:FindFirstChild("Track")
		local mod = track and track:FindFirstChild("CircuitPath")
		if mod and mod:IsA("ModuleScript") then
			local ok, res = pcall(require, mod)
			if ok then
				circuitModule = res
			else
				warn("[RaceHud] CircuitPath failed to load: " .. tostring(res))
			end
		end
	end
	if circuitModule then
		local ok, path = pcall(circuitModule.get)
		if ok and type(path) == "table" then
			circuitCache = path :: TrackPath.Path
		end
	end
	return circuitCache
end

-- Highest-vmax owned ground vehicle (mirrors VehicleService.fastestGround).
local function fastestGround(): Vehicles.Vehicle?
	local best: Vehicles.Vehicle? = nil
	local function consider(id: any)
		local v = if type(id) == "string" then Vehicles.ById[id] else nil
		if v and not v.flying and (best == nil or v.vmax > (best :: Vehicles.Vehicle).vmax) then
			best = v
		end
	end
	local derived = State.get("derived")
	if type(derived) == "table" and type(derived.vehicles) == "table" then
		for _, id in derived.vehicles do
			consider(id)
		end
	end
	local passes = State.get("passes")
	if type(passes) == "table" then
		for _, v in Vehicles.List do
			if v.pass and passes[v.pass] == true then
				consider(v.id)
			end
		end
	end
	return best
end

------------------------------------------------------------------------------------------------
-- Show / hide with a pop, safe against overlapping tweens

local shownState: { [GuiObject]: boolean } = {}
local showToken: { [GuiObject]: number } = {}

local function popScale(gui: GuiObject): UIScale
	local s = gui:FindFirstChild("PopScale")
	if s and s:IsA("UIScale") then
		return s
	end
	local ns = Instance.new("UIScale")
	ns.Name = "PopScale"
	ns.Parent = gui
	return ns
end

-- `plain` skips the pop: for frames whose own UIScale is the viewport fit (a GuiObject honours
-- only one UIScale, so a second "PopScale" would fight it).
local function setShown(gui: GuiObject, on: boolean, plain: boolean?)
	if (shownState[gui] == true) == on then
		return
	end
	shownState[gui] = on
	local token = (showToken[gui] or 0) + 1
	showToken[gui] = token
	if plain then
		gui.Visible = on
		return
	end
	local scale = popScale(gui)
	if on then
		if not gui.Visible then
			scale.Scale = 0.86
		end
		gui.Visible = true
		TweenService:Create(scale, POP_IN, { Scale = 1 }):Play()
	else
		local t = TweenService:Create(scale, POP_OUT, { Scale = 0.86 })
		t.Completed:Once(function()
			if showToken[gui] == token then
				gui.Visible = false
				scale.Scale = 1
			end
		end)
		t:Play()
	end
end

------------------------------------------------------------------------------------------------
-- UI types

type LapUi = {
	root: Frame,
	panel: Frame,
	flash: Frame,
	title: TextLabel,
	tag: TextLabel,
	lapValue: TextLabel,
	timer: TextLabel,
	lastValue: TextLabel,
	delta: TextLabel,
	bestValue: TextLabel,
	strip: Frame,
	sectors: { Frame },
	sectorText: { TextLabel },
}

type LightsUi = { root: Frame, caption: TextLabel, lamps: { Frame }, glows: { UIStroke } }
type PopupUi = { root: Frame, caption: TextLabel, time: TextLabel, badge: Frame, badgeText: TextLabel }
type BannerUi = {
	root: Frame,
	caption: TextLabel,
	title: TextLabel,
	sub: TextLabel,
	countCaption: TextLabel,
	count: TextLabel,
	button: TextButton,
}
type ChipUi = { root: Frame, scale: UIScale, caption: TextLabel, value: TextLabel, button: TextButton, hit: TextButton, note: TextLabel }
type TowerRow = {
	root: Frame,
	pos: TextLabel,
	bar: Frame,
	name: TextLabel,
	gap: TextLabel,
	tag: Frame,
	tagText: TextLabel,
	chequer: Frame,
	id: string?,
	flash: Tween?,
}
type TowerUi = { root: Frame, scale: UIScale, title: TextLabel, rows: { TowerRow } }
type ResultRow = {
	root: Frame,
	pos: TextLabel,
	bar: Frame,
	name: TextLabel,
	time: TextLabel,
	best: TextLabel,
	badge: Frame,
	badgeText: TextLabel,
}
type ResultsUi = {
	holder: Frame,
	scale: UIScale,
	root: Frame,
	heads: { TextLabel },
	title: TextLabel,
	sub: TextLabel,
	rows: { ResultRow },
	footer: Frame,
	myPos: TextLabel,
	prize: TextLabel,
	flBadge: Frame,
	recBadge: Frame,
	close: TextButton,
}
type ToastUi = { holder: Frame, scale: UIScale, root: Frame, title: TextLabel, names: { TextLabel }, times: { TextLabel } }

type Ui = {
	gui: ScreenGui,
	scales: { UIScale },
	stackScale: UIScale,
	stripes: { Frame },
	lap: LapUi,
	lights: LightsUi,
	popup: PopupUi,
	banner: BannerUi,
	chip: ChipUi,
	tower: TowerUi,
	results: ResultsUi,
	toast: ToastUi,
}

local ui: Ui? = nil

------------------------------------------------------------------------------------------------
-- Builders

local function label(parent: Instance, name: string, text: string, x: number, y: number, w: number, h: number, font: Font, size: number, color: Color3?, align: Enum.TextXAlignment?): TextLabel
	return Kit.text({
		Name = name,
		Text = text,
		Font = font,
		TextSize = size,
		Color = color or C.Text,
		XAlign = align or Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		ZIndex = 3,
		Parent = parent,
	})
end

local function box(parent: Instance, name: string, x: number, y: number, w: number, h: number, color: Color3, radius: number?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.Position = UDim2.fromOffset(x, y)
	f.Size = UDim2.fromOffset(w, h)
	f.ZIndex = 2
	if radius and radius > 0 then
		Kit.corner(f, radius)
	end
	f.Parent = parent
	return f
end

local function pill(parent: Instance, name: string, x: number, y: number, w: number, h: number, text: string, color: Color3, textColor: Color3?): (Frame, TextLabel)
	local f = box(parent, name, x, y, w, h, color, 4)
	f.ZIndex = 3
	local t = Kit.text({
		Name = "Text",
		Text = text,
		Font = Kit.Fonts.Black,
		TextSize = math.min(14, h - 6),
		Color = textColor or C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 4,
		Parent = f,
	})
	return f, t
end

local function panel(stripes: { Frame }, props: Kit.FrameProps): Frame
	local p = Kit.panel({
		Name = props.Name,
		Size = props.Size,
		Position = props.Position,
		AnchorPoint = props.AnchorPoint,
		Radius = props.Radius or 6,
		LayoutOrder = props.LayoutOrder,
		Accent = myTeamColor(),
		Parent = props.Parent,
	})
	local stripe = p:FindFirstChild("AccentStripe")
	if stripe and stripe:IsA("Frame") then
		table.insert(stripes, stripe)
	end
	return p
end

local function buildLap(stack: Frame, stripes: { Frame }): LapUi
	local root = Instance.new("Frame")
	root.Name = "LapPanel"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromOffset(480, 124)
	root.LayoutOrder = 1
	root.Visible = false
	root.Parent = stack

	local p = panel(stripes, { Name = "Panel", Size = UDim2.fromOffset(480, 94), Parent = root })
	local flash = box(p, "Flash", 0, 0, 480, 94, C.Purple, 6)
	flash.BackgroundTransparency = 1
	flash.ZIndex = 1
	flash.Size = UDim2.fromScale(1, 1)

	local title = label(p, "Title", "", 16, 6, 300, 16, Kit.Fonts.Black, 13, C.SubText)
	local tag = label(p, "Tag", "", 0, 6, 190, 16, Kit.Fonts.Black, 13, C.Text, Enum.TextXAlignment.Right)
	tag.AnchorPoint = Vector2.new(1, 0)
	tag.Position = UDim2.new(1, -14, 0, 6)
	label(p, "LapCaption", "LAP", 16, 28, 80, 14, Kit.Fonts.SemiBold, 12, C.SubText)
	local lapValue = label(p, "LapValue", "1", 16, 40, 92, 40, Kit.Fonts.Number, 30)
	box(p, "Div1", 112, 32, 1, 50, C.Line).ZIndex = 3
	local timer = label(p, "Timer", "0:00.0", 126, 30, 190, 52, Kit.Fonts.Number, 40)
	box(p, "Div2", 326, 32, 1, 50, C.Line).ZIndex = 3
	label(p, "LastCaption", "LAST", 340, 28, 40, 20, Kit.Fonts.SemiBold, 12, C.SubText)
	local lastValue = label(p, "LastValue", "--:--.---", 378, 28, 88, 20, Kit.Fonts.NumberMedium, 17, C.Text, Enum.TextXAlignment.Right)
	local delta = label(p, "Delta", "", 378, 48, 88, 18, Kit.Fonts.NumberMedium, 15, C.SubText, Enum.TextXAlignment.Right)
	label(p, "BestCaption", "BEST", 340, 68, 40, 20, Kit.Fonts.SemiBold, 12, C.SubText)
	local bestValue = label(p, "BestValue", "--:--.---", 378, 68, 88, 20, Kit.Fonts.NumberMedium, 17, C.Purple, Enum.TextXAlignment.Right)

	local strip = Instance.new("Frame")
	strip.Name = "Sectors"
	strip.BackgroundTransparency = 1
	strip.Position = UDim2.fromOffset(0, 100)
	strip.Size = UDim2.fromOffset(480, 24)
	strip.Parent = root
	local sectors: { Frame } = {}
	local sectorText: { TextLabel } = {}
	for k = 1, 3 do
		local b = box(strip, "S" .. k, (k - 1) * 162, 0, 156, 24, BOX_IDLE, 4)
		b.BackgroundTransparency = 0.1
		local t = Kit.text({
			Name = "Text",
			Text = "S" .. k,
			Font = Kit.Fonts.NumberMedium,
			TextSize = 14,
			Color = C.SubText,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 3,
			Parent = b,
		})
		sectors[k] = b
		sectorText[k] = t
	end
	return {
		root = root,
		panel = p,
		flash = flash,
		title = title,
		tag = tag,
		lapValue = lapValue,
		timer = timer,
		lastValue = lastValue,
		delta = delta,
		bestValue = bestValue,
		strip = strip,
		sectors = sectors,
		sectorText = sectorText,
	}
end

local function buildLights(stack: Frame, stripes: { Frame }): LightsUi
	local root = panel(stripes, { Name = "StartLights", Size = UDim2.fromOffset(470, 180), LayoutOrder = 2, Parent = stack })
	root.Visible = false
	local caption = label(root, "Caption", "", 0, 8, 470, 20, Kit.Fonts.Black, 16, C.Text, Enum.TextXAlignment.Center)
	local lamps: { Frame } = {}
	local glows: { UIStroke } = {}
	local x0 = (470 - (5 * 64 + 4 * 18)) // 2
	for col = 1, 5 do
		local housing = box(root, "Pod" .. col, x0 + (col - 1) * 82, 36, 64, 132, Color3.fromRGB(10, 10, 14), 12)
		Kit.stroke(housing, Color3.new(1, 1, 1), 1, 0.9)
		for row = 1, 2 do
			local lamp = Instance.new("Frame")
			lamp.Name = "Lamp" .. row
			lamp.BackgroundColor3 = LAMP_OFF
			lamp.BorderSizePixel = 0
			lamp.Position = UDim2.fromOffset(8, 10 + (row - 1) * 62)
			lamp.Size = UDim2.fromOffset(48, 48)
			lamp.ZIndex = 3
			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(0.5, 0)
			c.Parent = lamp
			local glow = Instance.new("UIStroke")
			glow.Color = Color3.fromRGB(255, 70, 60)
			glow.Thickness = 5
			glow.Transparency = 1
			glow.Parent = lamp
			lamp.Parent = housing
			table.insert(lamps, lamp)
			table.insert(glows, glow)
		end
	end
	return { root = root, caption = caption, lamps = lamps, glows = glows }
end

local function buildPopup(stack: Frame, stripes: { Frame }): PopupUi
	local root = panel(stripes, { Name = "PracticePopup", Size = UDim2.fromOffset(420, 62), LayoutOrder = 3, Parent = stack })
	root.Visible = false
	local caption = label(root, "Caption", "PRACTICE LAP", 16, 6, 220, 14, Kit.Fonts.Black, 12, C.SubText)
	local time = label(root, "Time", "", 16, 20, 220, 36, Kit.Fonts.Number, 30)
	local badge, badgeText = pill(root, "Badge", 0, 0, 180, 30, "", C.Green, C.Carbon)
	badge.AnchorPoint = Vector2.new(1, 0.5)
	badge.Position = UDim2.new(1, -14, 0.5, 0)
	return { root = root, caption = caption, time = time, badge = badge, badgeText = badgeText }
end

local function buildBanner(stack: Frame, stripes: { Frame }, onButton: () -> ()): BannerUi
	local root = panel(stripes, { Name = "Registration", Size = UDim2.fromOffset(600, 96), LayoutOrder = 4, Parent = stack })
	root.Visible = false
	-- the left column ends before the divider at x = 314 (long event names shrink to fit)
	local caption = label(root, "Caption", "REGISTRATION OPEN", 18, 8, 284, 16, Kit.Fonts.Black, 13, C.Yellow)
	local title = label(root, "Title", "", 18, 24, 284, 32, Kit.Fonts.Black, 26)
	title.TextScaled = true
	local fit = Instance.new("UITextSizeConstraint")
	fit.MaxTextSize = 26
	fit.MinTextSize = 14
	fit.Parent = title
	local sub = label(root, "Sub", "", 18, 60, 284, 20, Kit.Fonts.SemiBold, 14, C.SubText)
	sub.TextTruncate = Enum.TextTruncate.AtEnd
	box(root, "Div", 600 - 286, 16, 1, 64, C.Line).ZIndex = 3
	local countCaption = label(root, "CountCaption", "LIGHTS OUT IN", 600 - 272, 16, 120, 14, Kit.Fonts.SemiBold, 12, C.SubText)
	local count = label(root, "Count", "0:00", 600 - 272, 30, 120, 44, Kit.Fonts.Number, 36)
	local button = Kit.button({
		Name = "Join",
		Text = "JOIN",
		Size = UDim2.fromOffset(124, 50),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -16, 0.5, 0),
		Color = C.Green,
		TextSize = 22,
		Radius = 6,
		ZIndex = 3,
		OnClick = onButton,
		Parent = root,
	})
	return { root = root, caption = caption, title = title, sub = sub, countCaption = countCaption, count = count, button = button }
end

local function buildChip(gui: ScreenGui, stripes: { Frame }, scales: { UIScale }, onButton: () -> ()): ChipUi
	local holder = Instance.new("Frame")
	holder.Name = "ChipHolder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(1, 0)
	holder.Position = UDim2.new(1, -16, 0, 64)
	holder.Size = UDim2.fromOffset(260, 90)
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	table.insert(scales, scale)
	local root = panel(stripes, { Name = "NextRace", Size = UDim2.fromOffset(260, 64), Parent = holder })
	root.Visible = false
	local caption = label(root, "Caption", "NEXT RACE", 16, 8, 140, 14, Kit.Fonts.Black, 12, C.SubText)
	caption.TextTruncate = Enum.TextTruncate.AtEnd
	local value = label(root, "Value", "", 16, 22, 140, 34, Kit.Fonts.Number, 28)
	local button = Kit.button({
		Name = "Practice",
		Text = "PRACTICE",
		Size = UDim2.fromOffset(104, 40),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		TextSize = 16,
		Radius = 6,
		ZIndex = 3,
		OnClick = onButton,
		Parent = root,
	})
	-- touch: an invisible strip behind the button that reaches the 44 px target where the chip
	-- itself is too short (fitScales sizes it); the button keeps its own presses
	local hit = Instance.new("TextButton")
	hit.Name = "PracticeHit"
	hit.Text = ""
	hit.BackgroundTransparency = 1
	hit.AutoButtonColor = false
	hit.AnchorPoint = button.AnchorPoint
	hit.Position = button.Position
	hit.Size = button.Size
	hit.ZIndex = 2
	hit.Parent = root
	hit.Activated:Connect(function()
		if button.Visible and button.Active then
			onButton()
		end
	end)
	local note = label(holder, "Note", "", 0, 68, 260, 18, Kit.Fonts.SemiBold, 13, C.Yellow, Enum.TextXAlignment.Right)
	note.TextWrapped = true
	note.AutomaticSize = Enum.AutomaticSize.Y -- long server messages wrap onto a second line
	note.Visible = false
	return { root = root, scale = scale, caption = caption, value = value, button = button, hit = hit, note = note }
end

local function chequer(parent: Instance, x: number, y: number): Frame
	local f = Instance.new("Frame")
	f.Name = "Chequer"
	f.BackgroundTransparency = 1
	f.Position = UDim2.fromOffset(x, y)
	f.Size = UDim2.fromOffset(14, 14)
	f.ZIndex = 3
	f.Visible = false
	f.Parent = parent
	for i = 0, 3 do
		local cx, cy = i % 2, i // 2
		local sq = Instance.new("Frame")
		sq.Name = "Sq" .. i
		sq.BorderSizePixel = 0
		sq.BackgroundColor3 = if (cx + cy) % 2 == 0 then Color3.new(1, 1, 1) else Color3.new(0, 0, 0)
		sq.Position = UDim2.fromOffset(cx * 7, cy * 7)
		sq.Size = UDim2.fromOffset(7, 7)
		sq.ZIndex = 4
		sq.Parent = f
	end
	return f
end

-- The tower stays a direct child of the ScreenGui named TimingTower (Shop and Celebrate measure
-- it). Its UIScale is the viewport fit, set by fitScales (touch screens get their own rule), so
-- it is shown without the pop.
local function buildTower(gui: ScreenGui, stripes: { Frame }): TowerUi
	local root = Instance.new("Frame")
	root.Name = "TimingTower"
	root.BackgroundTransparency = 1
	root.Position = UDim2.fromOffset(16, TOWER_TOP)
	root.Size = UDim2.fromOffset(TOWER_W, TOWER_H)
	root.Visible = false
	root.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = root
	local header = panel(stripes, { Name = "Header", Size = UDim2.fromOffset(284, 38), Parent = root })
	local title = label(header, "Title", "", 14, 0, 256, 38, Kit.Fonts.Black, 17)
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local rows: { TowerRow } = {}
	for i = 1, MAX_ROWS do
		local r = box(root, "Row" .. i, 0, 42 + (i - 1) * 30, 284, 28, ROW_BG, 4)
		r.BackgroundTransparency = 0.12
		r.Visible = false
		local posBox = box(r, "PosBox", 0, 0, 28, 28, C.Text, 4)
		posBox.ZIndex = 3
		local pos = Kit.text({
			Name = "Pos",
			Text = tostring(i),
			Font = Kit.Fonts.Number,
			TextSize = 16,
			Color = C.Carbon,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 4,
			Parent = posBox,
		})
		local bar = box(r, "TeamBar", 34, 4, 4, 20, C.Line, 2)
		bar.ZIndex = 3
		local name = label(r, "Name", "", 44, 0, 126, 28, Kit.Fonts.Bold, 15)
		name.TextTruncate = Enum.TextTruncate.AtEnd
		local tag, tagText = pill(r, "Tag", 172, 5, 30, 18, "", C.Purple)
		tag.Visible = false
		local cq = chequer(r, 180, 7)
		local gap = label(r, "Gap", "", 204, 0, 72, 28, Kit.Fonts.NumberMedium, 14, C.Text, Enum.TextXAlignment.Right)
		rows[i] = { root = r, pos = pos, bar = bar, name = name, gap = gap, tag = tag, tagText = tagText, chequer = cq, id = nil, flash = nil }
	end
	return { root = root, scale = scale, title = title, rows = rows }
end

local function buildResults(gui: ScreenGui, stripes: { Frame }, scales: { UIScale }, onClose: () -> ()): ResultsUi
	local holder = Instance.new("Frame")
	holder.Name = "ResultsHolder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(0.5, 0.5)
	holder.Position = UDim2.fromScale(0.5, 0.5)
	holder.Size = UDim2.fromOffset(660, 600)
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	table.insert(scales, scale)
	local root = panel(stripes, {
		Name = "Results",
		Size = UDim2.fromOffset(660, 600),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Radius = 8,
		Parent = holder,
	})
	root.Visible = false
	label(root, "Caption", "CLASSIFICATION", 24, 14, 300, 16, Kit.Fonts.Black, 13, C.Yellow)
	local title = label(root, "Title", "", 24, 30, 420, 34, Kit.Fonts.Black, 28)
	local sub = label(root, "Sub", "", 0, 36, 200, 24, Kit.Fonts.SemiBold, 16, C.SubText, Enum.TextXAlignment.Right)
	sub.AnchorPoint = Vector2.new(1, 0)
	sub.Position = UDim2.new(1, -24, 0, 36)
	local heads = {
		label(root, "HPos", "POS", 24, 74, 40, 18, Kit.Fonts.SemiBold, 12, C.SubText),
		label(root, "HName", "DRIVER", 72, 74, 160, 18, Kit.Fonts.SemiBold, 12, C.SubText),
		label(root, "HTime", "TIME", 314, 74, 140, 18, Kit.Fonts.SemiBold, 12, C.SubText, Enum.TextXAlignment.Right),
		label(root, "HBest", "BEST LAP", 464, 74, 110, 18, Kit.Fonts.SemiBold, 12, C.SubText, Enum.TextXAlignment.Right),
	}
	local rows: { ResultRow } = {}
	for i = 1, MAX_ROWS do
		local r = box(root, "Row" .. i, 24, 96 + (i - 1) * 32, 612, 30, ROW_BG, 4)
		r.BackgroundTransparency = if i % 2 == 0 then 0.35 else 0.15
		r.Visible = false
		local posBox = box(r, "PosBox", 0, 0, 30, 30, C.Text, 4)
		posBox.ZIndex = 3
		local pos = Kit.text({
			Name = "Pos",
			Text = tostring(i),
			Font = Kit.Fonts.Number,
			TextSize = 16,
			Color = C.Carbon,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(1, 1),
			ZIndex = 4,
			Parent = posBox,
		})
		local bar = box(r, "TeamBar", 38, 5, 4, 20, C.Line, 2)
		bar.ZIndex = 3
		local name = label(r, "Name", "", 48, 0, 220, 30, Kit.Fonts.Bold, 16)
		name.TextTruncate = Enum.TextTruncate.AtEnd
		local time = label(r, "Time", "", 290, 0, 140, 30, Kit.Fonts.NumberMedium, 15, C.Text, Enum.TextXAlignment.Right)
		local best = label(r, "Best", "", 440, 0, 110, 30, Kit.Fonts.NumberMedium, 15, C.SubText, Enum.TextXAlignment.Right)
		local badge, badgeText = pill(r, "Badge", 560, 6, 46, 18, "", C.Purple)
		badge.Visible = false
		rows[i] = { root = r, pos = pos, bar = bar, name = name, time = time, best = best, badge = badge, badgeText = badgeText }
	end
	local footer = box(root, "Footer", 24, 0, 612, 84, C.PanelLight, 6)
	footer.BackgroundTransparency = 0.15
	footer.Visible = false
	label(footer, "Caption", "YOUR RESULT", 16, 8, 100, 14, Kit.Fonts.SemiBold, 12, C.SubText)
	local myPos = label(footer, "MyPos", "", 16, 22, 96, 56, Kit.Fonts.Number, 46)
	label(footer, "PrizeCaption", "PRIZE", 124, 8, 100, 14, Kit.Fonts.SemiBold, 12, C.SubText)
	local prize = label(footer, "Prize", "", 124, 24, 200, 50, Kit.Fonts.Number, 40, C.Cash)
	local flBadge = pill(footer, "FastestLap", 336, 14, 128, 26, "FASTEST LAP", C.Purple)
	local recBadge = pill(footer, "Record", 336, 46, 128, 26, "LAP RECORD", C.Gold, C.Carbon)
	local close = Kit.button({
		Name = "Close",
		Text = "CLOSE",
		Size = UDim2.fromOffset(104, 42),
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -14, 0.5, 0),
		Color = C.PanelLight,
		TextSize = 18,
		Radius = 6,
		ZIndex = 3,
		OnClick = onClose,
		Parent = footer,
	})
	return {
		holder = holder,
		scale = scale,
		root = root,
		heads = heads,
		title = title,
		sub = sub,
		rows = rows,
		footer = footer,
		myPos = myPos,
		prize = prize,
		flBadge = flBadge,
		recBadge = recBadge,
		close = close,
	}
end

local function buildToast(gui: ScreenGui, stripes: { Frame }, scales: { UIScale }): ToastUi
	local holder = Instance.new("Frame")
	holder.Name = "ResultToastHolder"
	holder.BackgroundTransparency = 1
	holder.AnchorPoint = Vector2.new(1, 0)
	holder.Position = UDim2.new(1, -16, 0, TOAST_TOP)
	holder.Size = UDim2.fromOffset(300, 108)
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	table.insert(scales, scale)
	local root = panel(stripes, { Name = "ResultToast", Size = UDim2.fromOffset(300, 108), Parent = holder })
	root.Visible = false
	local title = label(root, "Title", "", 16, 8, 270, 14, Kit.Fonts.Black, 12, C.Yellow)
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local names: { TextLabel } = {}
	local times: { TextLabel } = {}
	for i = 1, 3 do
		local y = 26 + (i - 1) * 26
		local n = label(root, "Name" .. i, "", 16, y, 180, 24, Kit.Fonts.Bold, 15)
		n.TextTruncate = Enum.TextTruncate.AtEnd
		names[i] = n
		times[i] = label(root, "Time" .. i, "", 196, y, 90, 24, Kit.Fonts.NumberMedium, 14, C.SubText, Enum.TextXAlignment.Right)
	end
	return { holder = holder, scale = scale, root = root, title = title, names = names, times = times }
end

------------------------------------------------------------------------------------------------
-- Runtime state

type Clock = {
	mode: string?, -- "Plot" | "Practice" | "Race"
	path: TrackPath.Path?,
	vehicle: Model?,
	idx: number?,
	timing: boolean,
	lapStart: number, -- os.clock() at the last line crossing
	laps: number, -- laps completed in this stint
	progress: number,
	splits: { number },
	lastCross: number,
}

local clock: Clock = {
	mode = nil,
	path = nil,
	vehicle = nil,
	idx = nil,
	timing = false,
	lapStart = 0,
	laps = 0,
	progress = 0,
	splits = {},
	lastCross = -math.huge,
}

type RaceTrack = {
	raceId: number?,
	lapsSeen: number,
	best: number?,
	fastest: number?,
	startedAt: number?,
	me: { [string]: any }?,
	laps: number,
	event: string?,
	finishedShown: boolean,
}

local race: RaceTrack = {
	raceId = nil,
	lapsSeen = 0,
	best = nil,
	fastest = nil,
	startedAt = nil,
	me = nil,
	laps = 0,
	event = nil,
	finishedShown = false,
}

local standings: { [string]: any }? = nil -- last validated RaceUpdate
local standingsAt = -math.huge
local teamById: { [string]: string } = {} -- race car id -> Teams id (for the results card)
local prevPos: { [string]: number } = {}
local lapMode: string? = nil
local lastTenths = -1
local sectorClearAt: number? = nil
local practiceSectorBest: { [string]: { number } } = {}
local plotS3Best: { [string]: number } = {}
local plotLast: { [string]: any } = {} -- last lap / best for the plot panel, per track+mode
local practiceLast: { time: number?, best: number?, delta: string?, deltaColor: Color3? } = {}
local tagOverride: { text: string, color: Color3, untilAt: number }? = nil
local litNow = 0
local lightsOutAt = -math.huge
local beep: Sound? = nil
local lastBannerSecond = -1
local lastChipSecond = -1
local buttonReadyAt = 0
local chipNoteToken = 0
local resultsToken = 0
local toastToken = 0
local tickAccum = 0
-- Unlit look of a world start light: the OffColor attribute the circuit stamps on each lamp (only
-- this client lights them). Capturing the part's look on first sight is unreliable under
-- streaming: a lamp can reach this client while it is already painted, and would stay lit.
local function offLook(part: BasePart): (Color3, Enum.Material)
	local c = part:GetAttribute("OffColor")
	return if typeof(c) == "Color3" then c else Color3.fromRGB(70, 6, 6), Enum.Material.SmoothPlastic
end

------------------------------------------------------------------------------------------------
-- World start lights

local function paintLight(part: BasePart, lit: number)
	local index = num(part:GetAttribute("Index")) or 0
	local on = lit > 0 and index >= 1 and index <= lit
	if on then
		part.Material = Enum.Material.Neon
		part.Color = LAMP_ON
	else
		part.Color, part.Material = offLook(part)
	end
	for _, child in part:GetChildren() do
		if child:IsA("Light") and not CollectionService:HasTag(child, "NightLight") then
			child.Enabled = on
		end
	end
end

local function paintAllLights(lit: number)
	for _, inst in CollectionService:GetTagged("RaceLight") do
		if inst:IsA("BasePart") then
			paintLight(inst, lit)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Lap panel

local function setSector(k: number, seconds: number?, color: Color3?)
	local u = ui
	if not u then
		return
	end
	local b = u.lap.sectors[k]
	local t = u.lap.sectorText[k]
	if not b or not t then
		return
	end
	if seconds then
		b.BackgroundColor3 = color or BOX_IDLE
		setText(t, "S" .. k .. "   " .. sectorTime(seconds))
		t.TextColor3 = if color then C.Carbon else C.Text
	else
		b.BackgroundColor3 = BOX_IDLE
		setText(t, "S" .. k)
		t.TextColor3 = C.SubText
	end
end

local function clearSectors()
	for k = 1, 3 do
		setSector(k, nil, nil)
	end
	sectorClearAt = nil
end

local function deltaColor(delta: number?, purple: boolean): Color3
	if purple then
		return C.Purple
	end
	if delta == nil or delta < 0 then
		return C.Green
	end
	return C.Yellow
end

local function flashPurple()
	local u = ui
	if not u then
		return
	end
	u.lap.flash.BackgroundTransparency = 0.25
	TweenService:Create(u.lap.flash, FLASH, { BackgroundTransparency = 1 }):Play()
end

local function setTagOverride(text: string, color: Color3, seconds: number)
	tagOverride = { text = text, color = color, untilAt = os.clock() + seconds }
end

local function trackKey(path: TrackPath.Path, vehicle: Model?): string
	local id = vehicle and str(vehicle:GetAttribute("VehicleId")) or "Foot"
	return path.track.id .. "/" .. id
end

-- Fill the lap panel for the current mode (10 Hz; text writes only on change).
local function renderLapPanel()
	local u = ui
	if not u then
		return
	end
	local lap = u.lap
	local mode = lapMode
	if not mode then
		return
	end
	local override = tagOverride
	if override and os.clock() > override.untilAt then
		tagOverride = nil
		override = nil
	end
	if mode == "Race" then
		local ev = eventOf(race.event)
		setText(lap.title, string.upper(if ev then ev.name else "Grand Prix"))
		local me = race.me
		local lapsDone = me and num(me.lap) or 0
		local total = math.max(1, race.laps)
		setText(lap.lapValue, string.format("%d/%d", math.min(lapsDone + 1, total), total))
		if override then
			setText(lap.tag, override.text)
			lap.tag.TextColor3 = override.color
		else
			local pos = me and num(me.pos)
			setText(lap.tag, if pos then "P" .. pos else "")
			lap.tag.TextColor3 = C.Text
		end
		lap.strip.Visible = false
	elseif mode == "Practice" then
		local path = clock.path
		setText(lap.title, "PRACTICE  " .. (if path then string.upper(path.track.name) else ""))
		setText(lap.lapValue, tostring(clock.laps + 1))
		local v = clock.vehicle and Vehicles.ById[str(clock.vehicle:GetAttribute("VehicleId")) or ""]
		if override then
			setText(lap.tag, override.text)
			lap.tag.TextColor3 = override.color
		else
			setText(lap.tag, if v then string.upper(v.name) else "")
			lap.tag.TextColor3 = C.SubText
		end
		lap.strip.Visible = true
	else
		local path = clock.path
		setText(lap.title, if path then string.upper(path.track.name) else "")
		setText(lap.lapValue, tostring(clock.laps + 1))
		local key = if path then trackKey(path, clock.vehicle) else ""
		local last = plotLast[key]
		if override then
			setText(lap.tag, override.text)
			lap.tag.TextColor3 = override.color
		else
			local streak = last and num(last.streak) or 0
			setText(lap.tag, if streak > 0 then "CLEAN STREAK " .. streak else "")
			lap.tag.TextColor3 = C.SubText
		end
		lap.strip.Visible = true
	end
end

local function setLastBest(last: number?, deltaText: string?, dColor: Color3?, best: number?)
	local u = ui
	if not u then
		return
	end
	setText(u.lap.lastValue, if last then Format.lapTime(last) else "--:--.---")
	setText(u.lap.delta, deltaText or "")
	u.lap.delta.TextColor3 = dColor or C.SubText
	setText(u.lap.bestValue, if best then Format.lapTime(best) else "--:--.---")
end

-- Called whenever the lap panel switches mode: repaint the static parts once.
local function enterLapMode(mode: string?)
	local u = ui
	if not u then
		return
	end
	lapMode = mode
	lastTenths = -1
	tagOverride = nil
	if not mode then
		setShown(u.lap.root, false)
		return
	end
	clearSectors()
	if mode == "Race" then
		local me = race.me
		setLastBest(me and num(me.last), nil, nil, me and num(me.best))
	elseif mode == "Practice" then
		local stats = State.get("race")
		local saved = if type(stats) == "table" then num(stats.gpBest) else nil
		local best = practiceLast.best or (if saved and saved > 0 then saved else nil)
		setLastBest(practiceLast.time, practiceLast.delta, practiceLast.deltaColor, best)
	else
		local path = clock.path
		local key = if path then trackKey(path, clock.vehicle) else ""
		local last = plotLast[key]
		local saved = State.get("bestLaps")
		local best = if type(saved) == "table" then num(saved[key]) else nil
		if last then
			setLastBest(num(last.time), str(last.deltaText), last.deltaColor, num(last.best) or best)
		else
			setLastBest(nil, nil, nil, best)
		end
	end
	renderLapPanel()
	setShown(u.lap.root, true)
end

------------------------------------------------------------------------------------------------
-- Local lap clock (start-line crossings, 10 Hz)

local function ownPlotModel(): Instance?
	local idx = player:GetAttribute("PlotIndex")
	if type(idx) ~= "number" then
		return nil
	end
	local content = workspace:FindFirstChild("Content")
	local plots = content and content:FindFirstChild("Plots")
	return plots and plots:FindFirstChild("Plot_" .. idx)
end

local function insidePlot(origin: CFrame, pos: Vector3): boolean
	local l = origin:PointToObjectSpace(pos)
	return math.abs(l.X) <= World.PLOT_SIZE_X / 2 and math.abs(l.Z) <= World.PLOT_SIZE_Z / 2
end

local function currentTier(): number
	local t = num(player:GetAttribute("TrackTier"))
	if t then
		return t
	end
	local derived = State.get("derived")
	return if type(derived) == "table" and type(derived.trackTier) == "number" then derived.trackTier else 0
end

local function subject(): (Vector3?, Model?)
	local vehicle = drivenVehicle()
	if vehicle then
		local pp = vehicle.PrimaryPart
		if pp then
			return pp.Position, vehicle
		end
	end
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position, nil
	end
	return nil, nil
end

local function resetClock(mode: string?, path: TrackPath.Path?, vehicle: Model?)
	clock.mode = mode
	clock.path = path
	clock.vehicle = vehicle
	clock.idx = nil
	clock.timing = false
	clock.laps = 0
	clock.progress = 0
	table.clear(clock.splits)
	clock.lastCross = -math.huge
end

-- RaceService stamps LapStart (server time of the current lap's start) on practice and race
-- crossings, and at lights out. The local detector resets the timer first for responsiveness;
-- this pulls it onto the server's clock so the live time matches the recorded one, and starts it
-- if the local detector missed the line (or the clock was reset mid-lap: back in the car after a
-- respawn, a new character).
local function onLapStart()
	local at = num(player:GetAttribute("LapStart"))
	if not at or (clock.mode ~= "Practice" and clock.mode ~= "Race") then
		return
	end
	local age = serverNow() - at
	if age < -1 or age > 900 then
		return
	end
	local now = os.clock()
	if not clock.timing or now - clock.lastCross > SAME_CROSSING then
		-- the local detector has not seen this crossing (lag, or it is still a tick away): take
		-- the server's word; a local report of the same crossing is then ignored
		if clock.timing then
			clock.laps += 1
		end
		clock.timing = true
		clock.lastCross = now
		clock.progress = 0
		table.clear(clock.splits)
		sectorClearAt = now + SECTOR_HOLD
	end
	clock.lapStart = now - math.max(0, age)
end

local function localSector(k: number, seconds: number)
	-- practice only: the server sends sectors with the lap, the panel shows them live
	local vehicle = clock.vehicle
	local key = vehicle and str(vehicle:GetAttribute("VehicleId")) or "?"
	local bests = practiceSectorBest[key]
	if not bests then
		bests = {}
		practiceSectorBest[key] = bests
	end
	local prev = bests[k]
	local color = if prev == nil or seconds < prev then C.Green else C.Yellow
	setSector(k, seconds, color)
end

local function tickClock()
	local pos, vehicle = subject()
	local mode: string? = nil
	local path: TrackPath.Path? = nil
	if pos then
		local vmode = vehicle and vehicle:GetAttribute("Mode")
		if vmode == "Practice" or vmode == "Race" then
			path = circuitPath()
			mode = if path then vmode :: string else nil
		else
			local model = ownPlotModel()
			local origin = model and model:GetAttribute("Origin")
			if typeof(origin) == "CFrame" and insidePlot(origin, pos) then
				path = TrackPath.get(origin, currentTier())
				mode = "Plot"
			end
		end
	end
	if mode ~= clock.mode or path ~= clock.path or vehicle ~= clock.vehicle then
		resetClock(mode, path, vehicle)
		if mode == "Practice" or mode == "Race" then
			-- a lap may already be running on the server (back in the car mid-race): adopt it
			-- rather than showing the race total / OUT LAP until the next line
			onLapStart()
		end
	end
	if not mode or not path or not pos then
		return
	end
	local frames = path.frames
	local n = #frames
	local idx, dist = TrackPath.nearest(path, pos, clock.idx)
	if dist > path.track.width * LOST_MARGIN then
		if mode == "Plot" then
			clock.idx = nil
			clock.timing = false -- the server voids this lap too
		end
		-- Practice / Race: keep the last frame, so the distance covered while off in the
		-- scenery still counts on rejoining (RaceService's in-order progress does the same)
		return
	end
	local last = clock.idx
	clock.idx = idx
	if not last then
		return
	end
	local delta = idx - last
	if delta > n / 2 then
		delta -= n
	elseif delta < -n / 2 then
		delta += n
	end
	local now = os.clock()
	local crossed = last > n - WRAP_WINDOW and idx <= WRAP_WINDOW and delta > 0
	local crossedBack = idx > n - WRAP_WINDOW and last <= WRAP_WINDOW and delta < 0
	if crossedBack and mode == "Plot" then
		clock.progress -= n -- reversing over the line undoes the lap (as Laps does)
	end
	clock.progress += delta
	if crossed then
		local complete = clock.progress >= n * MIN_PROGRESS
		if mode ~= "Plot" and clock.timing and not complete then
			-- back over the line and forward again: RaceService's in-order lap keeps running
			return
		end
		if clock.timing and now - clock.lastCross < SAME_CROSSING then
			-- already restarted for this crossing (the server's LapStart got here first)
			clock.progress = idx - 1
			return
		end
		-- Race lap 1 runs from lights out (RaceService stamps LapStart then): the line just ahead
		-- of the grid is not complete, so the return above keeps that lap running. A crossing seen
		-- before the clock is timing (LapStart not here yet) starts it, and the attribute then
		-- pulls it back onto the server's start time.
		if clock.timing and complete then
			clock.laps += 1
		end
		clock.timing = true
		clock.lapStart = now
		clock.lastCross = now
		clock.progress = idx - 1
		table.clear(clock.splits)
		sectorClearAt = now + SECTOR_HOLD
		return
	end
	if clock.timing and mode == "Practice" then
		for k, si in path.sectorIndex do
			if #clock.splits == k - 1 and clock.progress >= si - 1 then
				local split = now - clock.lapStart
				local prevSplit = clock.splits[k - 1] or 0
				table.insert(clock.splits, split)
				if sectorClearAt then
					clearSectors()
				end
				localSector(k, split - prevSplit)
			end
		end
	end
end

------------------------------------------------------------------------------------------------
-- Server lap events

local function onPlotLap(info: any)
	if type(info) ~= "table" then
		return
	end
	local t = num(info.time)
	if not t then
		return
	end
	local path = clock.path
	if clock.mode ~= "Plot" or not path then
		return
	end
	local now = os.clock()
	if now - clock.lastCross > SAME_CROSSING then
		-- the local clock missed this crossing (lag): restart it from the server's word
		clock.timing = true
		clock.lapStart = now
		clock.lastCross = now
		clock.progress = 0
		sectorClearAt = now + SECTOR_HOLD
	end
	local key = trackKey(path, clock.vehicle)
	local d = num(info.delta)
	-- Laps flags the first lap on a layout as a record too, but only celebrates a beaten time
	local record = info.record == true and d ~= nil
	local dText = if record then "TRACK RECORD" elseif d then Format.delta(d) else "PERSONAL BEST"
	local dColor = deltaColor(d, record)
	plotLast[key] = {
		time = t,
		best = num(info.best),
		deltaText = dText,
		deltaColor = dColor,
		streak = num(info.streak) or 0,
	}
	setLastBest(t, dText, dColor, num(info.best))
	if record or d == nil or d < 0 then
		flashPurple()
	end
	-- third sector from the lap time and the S2 split
	local splits = info.sectors
	if type(splits) == "table" then
		local s2 = num(splits[2])
		if s2 and t > s2 then
			local s3 = t - s2
			local prev = plotS3Best[key]
			plotS3Best[key] = if prev then math.min(prev, s3) else s3
			setSector(3, s3, if prev == nil or s3 < prev then C.Purple else C.Yellow)
		end
	end
	local cash = num(info.cash)
	if cash and cash > 0 then
		setTagOverride("+" .. Format.cash(cash), C.Cash, 3)
	end
	renderLapPanel()
end

local function onPlotSector(info: any)
	if type(info) ~= "table" or clock.mode ~= "Plot" then
		return
	end
	local k = num(info.index)
	local t = num(info.time)
	if not k or not t or k < 1 or k > 2 then
		return
	end
	if sectorClearAt then
		clearSectors()
	end
	local d = num(info.delta)
	setSector(k, t, if d == nil then C.Green elseif d < 0 then C.Purple else C.Yellow)
end

local popupToken = 0

local function showPopup(timeText: string, badgeText: string, badgeColor: Color3, badgeTextColor: Color3)
	local u = ui
	if not u then
		return
	end
	local p = u.popup
	p.time.Text = timeText
	p.badgeText.Text = badgeText
	p.badge.BackgroundColor3 = badgeColor
	p.badgeText.TextColor3 = badgeTextColor
	setShown(p.root, true)
	popupToken += 1
	local token = popupToken
	task.delay(4.5, function()
		if popupToken == token then
			setShown(p.root, false)
		end
	end)
end

local function onPracticeLap(info: any)
	if type(info) ~= "table" then
		return
	end
	local t = num(info.time)
	if not t then
		return
	end
	local valid = info.valid ~= false
	local best = num(info.best)
	local record = info.record == true and valid
	local pb = valid and best ~= nil and t <= best + 1e-6
	local dText, dColor, badge, badgeColor, badgeTextColor
	if not valid then
		dText, dColor = "DELETED", C.Red
		badge, badgeColor, badgeTextColor = "LAP DELETED", C.Red, C.Text
	elseif record then
		dText, dColor = "LAP RECORD", C.Purple
		badge, badgeColor, badgeTextColor = "NEW LAP RECORD", C.Gold, C.Carbon
	elseif pb or best == nil then
		dText, dColor = "PERSONAL BEST", C.Green
		badge, badgeColor, badgeTextColor = "PERSONAL BEST", C.Green, C.Carbon
	else
		local d = t - (best :: number)
		dText, dColor = Format.delta(d), C.Yellow
		badge, badgeColor, badgeTextColor = Format.delta(d), C.Yellow, C.Carbon
	end
	practiceLast.time = t
	practiceLast.best = best or practiceLast.best
	practiceLast.delta = dText
	practiceLast.deltaColor = dColor
	if lapMode == "Practice" then
		setLastBest(t, dText, dColor, practiceLast.best)
		if record or pb then
			flashPurple()
		end
		-- authoritative sectors from the server's splits
		local splits = info.sectors
		if valid and type(splits) == "table" then
			local vehicle = clock.vehicle
			local key = vehicle and str(vehicle:GetAttribute("VehicleId")) or "?"
			local bests = practiceSectorBest[key] or {}
			practiceSectorBest[key] = bests
			local prevSplit = 0
			for k = 1, 3 do
				local split = if k == 3 then t else num(splits[k])
				if split and split > prevSplit then
					local s = split - prevSplit
					local prev = bests[k]
					bests[k] = if prev then math.min(prev, s) else s
					setSector(k, s, if prev == nil or s < prev then C.Purple else C.Yellow)
					prevSplit = split
				end
			end
		end
	end
	showPopup(Format.lapTime(t), badge, badgeColor, badgeTextColor)
end

------------------------------------------------------------------------------------------------
-- Start lights overlay

local function setOverlayLamps(lit: number)
	local u = ui
	if not u then
		return
	end
	for i, lamp in u.lights.lamps do
		local col = (i + 1) // 2
		local on = lit > 0 and col <= lit
		lamp.BackgroundColor3 = if on then LAMP_ON else LAMP_OFF
		u.lights.glows[i].Transparency = if on then 0.35 else 1
	end
end

local function playBeep(speed: number)
	local s = beep
	if s then
		s.PlaybackSpeed = speed
		SoundService:PlayLocalSound(s)
	end
end

local function setLit(lit: number)
	if lit == litNow then
		return
	end
	litNow = lit
	paintAllLights(lit)
	local u = ui
	if not u then
		return
	end
	local mine = entered() or (race.me ~= nil and race.raceId == num(workspace:GetAttribute("RaceId")))
	setOverlayLamps(lit)
	if lit == -1 then
		lightsOutAt = os.clock()
		u.lights.caption.Text = "LIGHTS OUT"
		u.lights.caption.TextColor3 = C.Green
		if mine then
			playBeep(1.5)
		end
	elseif lit > 0 then
		u.lights.caption.Text = "START SEQUENCE"
		u.lights.caption.TextColor3 = C.Text
		if mine then
			playBeep(1)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Timing tower

local function gapText(car: { [string]: any }, leader: { [string]: any }, total: number, length: number?): (string, Color3)
	if car.dnf == true then
		return "DNF", DIM_TEXT
	end
	if car == leader then
		if car.finished == true then
			return "FINISH", C.Text
		end
		return string.format("LAP %d/%d", math.min((num(car.lap) or 0) + 1, total), total), C.Text
	end
	local behind = (num(leader.distance) or 0) - (num(car.distance) or 0)
	if length and length > 0 and behind >= length and car.finished ~= true then
		local laps = math.floor(behind / length)
		return string.format("+%d LAP%s", laps, if laps > 1 then "S" else ""), C.SubText
	end
	local gap = num(car.gap)
	if gap then
		return Format.delta(gap), C.Text
	end
	return "", C.Text
end

local function renderTower(st: { [string]: any })
	local u = ui
	if not u then
		return
	end
	local tower = u.tower
	local cars = st.cars :: { { [string]: any } }
	local leader = cars[1]
	local total = num(st.laps) or 1
	local ev = eventOf(st.event)
	setText(tower.title, string.upper(if ev then ev.name else "Grand Prix"))
	local path = circuitPath()
	local length = if path then path.length else nil
	local fastest = st.fastest
	local fastestId = if type(fastest) == "table" then str(fastest.id) else nil
	for i, row in tower.rows do
		local car = cars[i]
		if not car then
			row.root.Visible = false
			row.id = nil
			continue
		end
		row.root.Visible = true
		local id = car.id :: string
		local mine = id == MY_ID
		setText(row.pos, tostring(i))
		row.bar.BackgroundColor3 = teamColor(car.team)
		setText(row.name, string.upper(str(car.name) or "?"))
		local gap, gapColor = gapText(car, leader, total, length)
		setText(row.gap, gap)
		row.gap.TextColor3 = gapColor
		row.name.TextColor3 = if car.dnf == true then DIM_TEXT else C.Text
		row.chequer.Visible = car.finished == true
		local penalty = num(car.penalty) or 0
		if car.finished ~= true and penalty > 0 then
			row.tag.Visible = true
			row.tag.BackgroundColor3 = C.Yellow
			row.tagText.TextColor3 = C.Carbon
			setText(row.tagText, string.format("+%ds", math.floor(penalty + 0.5)))
		elseif car.finished ~= true and fastestId == id then
			row.tag.Visible = true
			row.tag.BackgroundColor3 = C.Purple
			row.tagText.TextColor3 = C.Text
			setText(row.tagText, "FL")
		else
			row.tag.Visible = false
		end
		-- position change flash (green gained, red lost); steady highlight for the local player
		local base = if mine then ROW_MINE else ROW_BG
		local before = prevPos[id]
		if row.id ~= id then
			-- a flash still running for the previous car would settle on that car's colour
			local running = row.flash
			if running then
				running:Cancel()
				row.flash = nil
			end
			if before ~= nil and before ~= i and row.id ~= nil then
				-- a different car moved into this row: flash, then settle on this car's colour
				row.root.BackgroundColor3 = if before > i then GAIN else LOSS
				local t = TweenService:Create(row.root, FLASH, { BackgroundColor3 = base })
				row.flash = t
				t:Play()
			else
				row.root.BackgroundColor3 = base
			end
		end
		row.root.BackgroundTransparency = if mine then 0 else 0.12
		row.id = id
	end
	table.clear(prevPos)
	for i, car in cars do
		prevPos[car.id :: string] = i
	end
end

------------------------------------------------------------------------------------------------
-- RaceUpdate

local function cleanStandings(raw: any): { [string]: any }?
	if type(raw) ~= "table" or type(raw.cars) ~= "table" then
		return nil
	end
	local cars = {}
	for _, car in raw.cars do
		if type(car) == "table" and type(car.id) == "string" and type(car.name) == "string" then
			table.insert(cars, car)
		end
		if #cars >= MAX_ROWS then
			break
		end
	end
	table.sort(cars, function(a, b)
		return (num(a.pos) or math.huge) < (num(b.pos) or math.huge)
	end)
	return {
		raceId = num(raw.raceId),
		event = str(raw.event),
		laps = num(raw.laps) or 1,
		state = str(raw.state),
		startedAt = num(raw.startedAt),
		leaderLap = num(raw.leaderLap) or 0,
		fastest = if type(raw.fastest) == "table" then raw.fastest else nil,
		cars = cars,
	}
end

local function onRaceUpdate(raw: any)
	local st = cleanStandings(raw)
	if not st then
		return
	end
	standings = st
	standingsAt = os.clock()
	if st.raceId ~= race.raceId then
		race.raceId = st.raceId
		race.lapsSeen = 0
		race.best = nil
		race.fastest = nil
		race.me = nil
		race.finishedShown = false
		table.clear(teamById)
		table.clear(prevPos)
		practiceLast.time = nil
	end
	race.startedAt = st.startedAt
	race.laps = st.laps
	race.event = st.event
	for _, car in st.cars do
		if type(car.team) == "string" then
			teamById[car.id] = car.team
		end
	end
	local me: { [string]: any }? = nil
	for _, car in st.cars do
		if car.id == MY_ID then
			me = car
			break
		end
	end
	race.me = me
	if me then
		local lapsDone = num(me.lap) or 0
		if lapsDone > race.lapsSeen then
			local last = num(me.last)
			if last and lapMode == "Race" then
				local prev = race.best
				local d = if prev then last - prev else nil
				setLastBest(last, if d then Format.delta(d) else nil, deltaColor(d, false), num(me.best))
			end
			race.lapsSeen = lapsDone
		end
		race.best = num(me.best) or race.best
		local fastest = st.fastest
		local ft = if type(fastest) == "table" then num(fastest.time) else nil
		if ft and fastest.id == MY_ID and ft ~= race.fastest and lapMode == "Race" then
			flashPurple()
			setTagOverride("FASTEST LAP", C.Purple, 4)
			local u = ui
			if u then
				u.lap.delta.Text = "FASTEST LAP"
				u.lap.delta.TextColor3 = C.Purple
			end
		end
		race.fastest = ft or race.fastest
	end
	if isRacing(raceState()) then
		renderTower(st)
	end
end

------------------------------------------------------------------------------------------------
-- Results

local function sortedAwards(raw: any): { { [string]: any } }
	local awards = {}
	if type(raw) == "table" and type(raw.awards) == "table" then
		for _, a in raw.awards do
			if type(a) == "table" and type(a.id) == "string" and type(a.name) == "string" then
				table.insert(awards, a)
			end
			if #awards >= MAX_ROWS then
				break
			end
		end
	end
	table.sort(awards, function(a, b)
		return (num(a.pos) or math.huge) < (num(b.pos) or math.huge)
	end)
	return awards
end

-- Took the flag, or still running with half the laps done when the race was called (the server
-- pays these by position). Without the server's classified flag only a finish counts.
local function classified(a: { [string]: any }): boolean
	return a.finished == true or (a.classified == true and a.dnf ~= true)
end

local function resultTime(a: { [string]: any }, winnerTime: number?, isWinner: boolean): (string, Color3)
	if a.finished ~= true then
		return if classified(a) then "CLASSIFIED" else "DNF", DIM_TEXT
	end
	local t = num(a.time)
	if not t then
		return "", C.Text
	end
	if isWinner or not winnerTime then
		return Format.lapTime(t), C.Text
	end
	return Format.delta(t - winnerTime), C.Text
end

local function hideResults()
	local u = ui
	if u then
		resultsToken += 1
		setShown(u.results.root, false)
	end
end

------------------------------------------------------------------------------------------------
-- Viewport fit and the touch floor

-- Built text size and size of each control the touch floor resizes, so a refit starts from them.
local builtText: { [GuiObject]: number } = {}
local builtSize: { [GuiObject]: Vector2 } = {}

-- The viewport fit every panel shares, the gui's safe area and whether this is a touch screen.
local function viewFit(u: Ui): (number, Vector2, boolean)
	local camera = workspace.CurrentCamera
	local vp = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local area = u.gui.AbsoluteSize
	if area.X < 50 or area.Y < 50 then
		area = vp
	end
	return math.clamp(math.min(vp.X / 1600, vp.Y / 920), 0.45, 1), area, UserInputService.TouchEnabled
end

-- A button drawn at `scale`: on touch at least TOUCH_TARGET px tall where `room` (design px)
-- allows, its label towards TOUCH_TEXT px (the button widens with it). Buttons here are anchored
-- at their vertical centre, so they grow both ways.
local function floorButton(b: TextButton, scale: number, touch: boolean, room: number)
	local size = builtSize[b] or Vector2.new(b.Size.X.Offset, b.Size.Y.Offset)
	builtSize[b] = size
	local text = builtText[b] or b.TextSize
	builtText[b] = text
	if not touch then
		b.Size = UDim2.fromOffset(size.X, size.Y)
		b.TextSize = text
		return
	end
	local t = math.clamp(math.ceil(TOUCH_TEXT / scale), text, math.floor(text * 1.25))
	b.TextSize = t
	local h = math.clamp(math.ceil(TOUCH_TARGET / scale), size.Y, math.max(size.Y, room))
	b.Size = UDim2.fromOffset(math.ceil(size.X * t / text), h)
end

-- A label drawn at `scale`: on touch its text grows towards TOUCH_TEXT px, never past `room`.
local function floorText(l: TextLabel, scale: number, touch: boolean, room: number)
	local text = builtText[l] or l.TextSize
	builtText[l] = text
	l.TextSize = if touch then math.clamp(math.ceil(TOUCH_TEXT / scale), text, math.max(text, room)) else text
end

-- The results card. On touch screens it fits the screen height (it grows with the grid), and its
-- CLOSE button and timing rows keep the touch floor.
local function fitResults(u: Ui, s: number, area: Vector2, touch: boolean)
	local res = u.results
	local scale = s
	-- on foot only: while seated the card shares the screen with DriveInput's toolbar and pedals
	if touch and not seated() then
		local fit = math.min((area.Y - 24) / math.max(1, res.holder.Size.Y.Offset), (area.X - 24) / math.max(1, res.holder.Size.X.Offset))
		scale = math.clamp(fit, s, math.max(s, TOUCH_SCALE))
	end
	res.scale.Scale = scale
	floorButton(res.close, scale, touch, 76)
	for _, h in res.heads do
		floorText(h, scale, touch, 22)
	end
	for _, row in res.rows do
		floorText(row.pos, scale, touch, 26)
		floorText(row.name, scale, touch, 26)
		floorText(row.time, scale, touch, 26)
		floorText(row.best, scale, touch, 26)
	end
end

local function showCard(u: Ui, awards: { { [string]: any } }, mine: { [string]: any }, eventKey: any, laps: number)
	local res = u.results
	local ev = eventOf(eventKey)
	res.title.Text = string.upper(if ev then ev.name else "Grand Prix")
	res.sub.Text = string.format("%d LAP%s", laps, if laps == 1 then "" else "S")
	local winner = awards[1]
	local winnerTime = winner and num(winner.time)
	for i, row in res.rows do
		local a = awards[i]
		if not a then
			row.root.Visible = false
			continue
		end
		row.root.Visible = true
		local isMine = a.id == MY_ID
		row.root.BackgroundColor3 = if isMine then ROW_MINE else ROW_BG
		row.pos.Text = tostring(num(a.pos) or i)
		row.bar.BackgroundColor3 = teamColor(teamById[a.id])
		row.name.Text = string.upper(a.name)
		local tText, tColor = resultTime(a, winnerTime, i == 1)
		row.time.Text = tText
		row.time.TextColor3 = tColor
		local best = num(a.best)
		row.best.Text = if best then Format.lapTime(best) else ""
		row.best.TextColor3 = if a.fastestLap == true then C.Purple else C.SubText
		if a.newRecord == true then
			row.badge.Visible = true
			row.badge.BackgroundColor3 = C.Gold
			row.badgeText.Text = "REC"
			row.badgeText.TextColor3 = C.Carbon
		elseif a.fastestLap == true then
			row.badge.Visible = true
			row.badge.BackgroundColor3 = C.Purple
			row.badgeText.Text = "FL"
			row.badgeText.TextColor3 = C.Text
		else
			row.badge.Visible = false
		end
	end
	local n = math.min(#awards, MAX_ROWS)
	local footerY = 96 + n * 32 + 8
	res.footer.Position = UDim2.fromOffset(24, footerY)
	res.footer.Visible = true
	local pos = num(mine.pos)
	res.myPos.Text = if classified(mine) and pos then "P" .. pos else "DNF"
	res.flBadge.Visible = mine.fastestLap == true
	res.recBadge.Visible = mine.newRecord == true
	local height = footerY + 84 + 18
	res.root.Size = UDim2.fromOffset(660, height)
	local holder = res.root.Parent
	if holder and holder:IsA("Frame") then
		holder.Size = UDim2.fromOffset(660, height)
	end
	fitResults(u, viewFit(u))
	local cash = math.max(0, math.floor((num(mine.cash) or 0) + 0.5))
	res.prize.Text = Format.cash(0)
	setShown(res.root, true)
	if cash > 0 then
		task.delay(0.35, function()
			Kit.countTo(res.prize, 0, cash, 1.8, Format.cash)
		end)
	end
	resultsToken += 1
	local token = resultsToken
	task.delay(RESULT_SHOW, function()
		if resultsToken == token then
			hideResults()
		end
	end)
end

local function showToast(u: Ui, awards: { { [string]: any } }, eventKey: any)
	local t = u.toast
	local ev = eventOf(eventKey)
	t.title.Text = "RESULT  " .. string.upper(if ev then ev.name else "Grand Prix")
	local winner = awards[1]
	local winnerTime = winner and num(winner.time)
	for i = 1, 3 do
		local a = awards[i]
		if a then
			t.names[i].Text = string.format("%d   %s", i, string.upper(a.name))
			local text, color = resultTime(a, winnerTime, i == 1)
			t.times[i].Text = text
			t.times[i].TextColor3 = if color == C.Text then C.SubText else color
		else
			t.names[i].Text = ""
			t.times[i].Text = ""
		end
	end
	setShown(t.root, true)
	toastToken += 1
	local token = toastToken
	task.delay(TOAST_SHOW, function()
		if toastToken == token then
			setShown(t.root, false)
		end
	end)
end

local function onRaceResult(raw: any)
	local u = ui
	if not u then
		return
	end
	local awards = sortedAwards(raw)
	if #awards == 0 then
		return
	end
	local mine: { [string]: any }? = nil
	for _, a in awards do
		if a.id == MY_ID then
			mine = a
			break
		end
	end
	local laps = num(raw.laps) or race.laps
	if mine then
		showCard(u, awards, mine, raw.event, laps)
	else
		showToast(u, awards, raw.event)
	end
end

------------------------------------------------------------------------------------------------
-- Buttons

local bannerNote: { text: string, untilAt: number }? = nil

type ButtonLook = { text: string, color: Color3, enabled: boolean }
local buttonLook: { [TextButton]: ButtonLook } = {}

-- Restyle a Kit button only when its look changes (called at 10 Hz).
local function styleButton(b: TextButton, text: string, color: Color3, enabled: boolean)
	local look = buttonLook[b]
	if look and look.text == text and look.color == color and look.enabled == enabled then
		return
	end
	if not look then
		look = { text = text, color = color, enabled = enabled }
		buttonLook[b] = look
	end
	look.text, look.color, look.enabled = text, color, enabled
	b.Text = text
	b:SetAttribute("BaseColor", color)
	Kit.setButtonEnabled(b, enabled)
end

local function invoke(name: string, ...: any): (boolean, string?)
	local args = table.pack(...)
	local ok, res, msg = pcall(function()
		return Net.func(name):InvokeServer(table.unpack(args, 1, args.n))
	end)
	if not ok then
		return false, "Couldn't reach the race office. Try again."
	end
	return res == true, if type(msg) == "string" then msg else nil
end

local function chipNote(text: string)
	local u = ui
	if not u then
		return
	end
	chipNoteToken += 1
	local token = chipNoteToken
	u.chip.note.Text = text
	u.chip.note.Visible = true
	task.delay(3.5, function()
		if chipNoteToken == token then
			u.chip.note.Visible = false
		end
	end)
end

local function onJoinButton()
	local now = os.clock()
	if now < buttonReadyAt then
		return
	end
	buttonReadyAt = now + BUTTON_COOLDOWN
	local leaving = entered()
	task.spawn(function()
		local ok, msg = invoke(if leaving then "LeaveRace" else "JoinRace")
		if msg or not ok then
			bannerNote = {
				text = msg or (if leaving then "Couldn't withdraw." else "Couldn't enter this race."),
				untilAt = os.clock() + 4,
			}
		elseif not leaving then
			bannerNote = { text = "You're in! Get ready for the grid.", untilAt = os.clock() + 4 }
		end
	end)
end

local function inRaceCar(): boolean
	local v = drivenVehicle()
	local mode = v and v:GetAttribute("Mode")
	return mode == "Race" or mode == "Practice"
end

local function onPracticeButton()
	local now = os.clock()
	if now < buttonReadyAt then
		return
	end
	-- the button reads ON TRACK (disabled) while practising; a stray press would respawn the car
	-- at the pit exit and throw the lap away
	if inRaceCar() then
		return
	end
	buttonReadyAt = now + BUTTON_COOLDOWN
	task.spawn(function()
		local ok, msg = invoke("Practice")
		if not ok then
			chipNote(msg or "Practice isn't available right now.")
		elseif msg then
			chipNote(msg)
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Periodic refresh (10 Hz): banner, chip, overlays, panel modes

local function refreshBanner(u: Ui, s: string, now: number)
	local open = s == Races.States.Open
	setShown(u.banner.root, open)
	if not open then
		lastBannerSecond = -1
		return
	end
	local b = u.banner
	local ev = eventOf(workspace:GetAttribute("RaceEvent"))
	local laps = num(workspace:GetAttribute("RaceLaps")) or (if ev then ev.laps else 0)
	setText(b.title, string.format("%s  ·  %d LAP%s", string.upper(if ev then ev.name else "Grand Prix"), laps, if laps == 1 then "" else "S"))
	local joined = entered()
	-- Once entered, the server's pick (RaceVehicle) is authoritative; before that, mirror it.
	local enteredId = if joined then player:GetAttribute("RaceVehicle") else nil
	local car = (if type(enteredId) == "string" then Vehicles.ById[enteredId] else nil) or fastestGround()
	local note = bannerNote
	if note and os.clock() > note.untilAt then
		bannerNote = nil
		note = nil
	end
	local entrants = num(workspace:GetAttribute("RaceEntrants"))
	local sub
	if note then
		sub = note.text
		b.sub.TextColor3 = C.Yellow
	else
		b.sub.TextColor3 = C.SubText
		if car then
			sub = (if joined then "Entered in your " else "Your car: ") .. car.name
		else
			sub = "Buy a bike or a car at your HQ to race"
		end
		if entrants and entrants > 0 then
			sub ..= string.format("  ·  %d entered", entrants)
		end
	end
	setText(b.sub, sub)
	setText(b.caption, if joined then "YOU ARE ENTERED" else "REGISTRATION OPEN")
	b.caption.TextColor3 = if joined then C.Green else C.Yellow
	if joined then
		styleButton(b.button, "LEAVE", C.Red, true)
	else
		styleButton(b.button, "JOIN", C.Green, car ~= nil)
	end
	local at = num(workspace:GetAttribute("RaceAt"))
	local left = if at then math.max(0, at - now) else 0
	local second = math.ceil(left)
	if second ~= lastBannerSecond then
		lastBannerSecond = second
		b.count.Text = clockText(left)
		b.count.TextColor3 = if left <= 10 then C.Yellow else C.Text
	end
end

local CHIP_TEXT_W = 140 -- beside the PRACTICE button
local CHIP_TEXT_W_WIDE = 232

local function setChipTextWidth(chip: ChipUi, w: number)
	if chip.caption.Size.X.Offset ~= w then
		chip.caption.Size = UDim2.fromOffset(w, chip.caption.Size.Y.Offset)
		chip.value.Size = UDim2.fromOffset(w, chip.value.Size.Y.Offset)
	end
end

local function refreshChip(u: Ui, s: string, now: number, mine: boolean)
	local chip = u.chip
	local live = s == Races.States.Grid or s == Races.States.Lights or isRacing(s)
	local show = (s == Races.States.Idle) or (live and not mine)
	setShown(chip.root, show)
	if not show then
		lastChipSecond = -1
		return
	end
	if s == Races.States.Idle then
		setText(chip.caption, "NEXT RACE")
		chip.caption.TextColor3 = C.SubText
		chip.button.Visible = true
		chip.hit.Visible = true
		setChipTextWidth(chip, CHIP_TEXT_W)
		local driving = inRaceCar()
		styleButton(chip.button, if driving then "ON TRACK" else "PRACTICE", Kit.accent, not driving)
		local at = num(workspace:GetAttribute("RaceAt"))
		local left = if at then math.max(0, at - now) else 0
		local second = math.ceil(left)
		if second ~= lastChipSecond then
			lastChipSecond = second
			chip.value.Text = clockText(left)
		end
	else
		lastChipSecond = -1
		local ev = eventOf(workspace:GetAttribute("RaceEvent"))
		setText(chip.caption, "LIVE  ·  " .. string.upper(if ev then ev.name else "Grand Prix"))
		chip.caption.TextColor3 = C.Red
		chip.button.Visible = false
		chip.hit.Visible = false
		setChipTextWidth(chip, CHIP_TEXT_W_WIDE) -- no button: use the whole chip
		if isRacing(s) then
			local st = standings
			local total = math.max(1, num(workspace:GetAttribute("RaceLaps")) or (if st then num(st.laps) else nil) or 1)
			-- leaderLap is the leader's current lap (1-based, already capped by the server).
			local leaderLap = if st then num(st.leaderLap) or 1 else 1
			setText(chip.value, string.format("LAP %d/%d", math.clamp(leaderLap, 1, total), total))
		else
			setText(chip.value, "ON THE GRID")
		end
	end
end

local function refreshLights(u: Ui, s: string, mine: boolean)
	local recentOut = os.clock() - lightsOutAt < LIGHTS_OUT_SHOW
	local show = mine and (s == Races.States.Grid or s == Races.States.Lights or recentOut)
	setShown(u.lights.root, show)
	if show and not recentOut and litNow <= 0 then
		setText(u.lights.caption, if s == Races.States.Grid then "FORMING THE GRID" else "START SEQUENCE")
		u.lights.caption.TextColor3 = C.Text
	end
end

local function refreshTower(u: Ui, s: string)
	local st = standings
	local current = num(workspace:GetAttribute("RaceId"))
	local show = isRacing(s) and st ~= nil and os.clock() - standingsAt < 5 and (current == nil or st.raceId == current)
	if show and not u.tower.root.Visible and st then
		renderTower(st)
	end
	setShown(u.tower.root, show, true)
end

local function decideLapMode(s: string): string?
	local current = num(workspace:GetAttribute("RaceId"))
	if race.me and isRacing(s) and (current == nil or race.raceId == current) then
		return "Race"
	end
	if clock.mode == "Practice" then
		return "Practice"
	end
	if clock.mode == "Plot" and clock.timing then
		return "Plot"
	end
	return nil
end

local function refresh()
	local u = ui
	if not u then
		return
	end
	local s = raceState()
	local now = serverNow()
	local current = num(workspace:GetAttribute("RaceId"))
	local mine = entered() or (race.me ~= nil and current ~= nil and race.raceId == current)
	refreshBanner(u, s, now)
	refreshChip(u, s, now, mine)
	refreshLights(u, s, mine)
	refreshTower(u, s)
	if s == Races.States.Open and shownState[u.results.root] then
		hideResults()
	end
	local mode = decideLapMode(s)
	if mode ~= lapMode then
		enterLapMode(mode)
	elseif mode then
		renderLapPanel()
	end
	if sectorClearAt and os.clock() > sectorClearAt then
		clearSectors()
	end
end

-- Every frame: the live lap timer (text only changes ten times a second).
local function renderTimer()
	local u = ui
	local mode = lapMode
	if not u or not mode then
		return
	end
	local timer = u.lap.timer
	local elapsed: number
	if mode == "Race" then
		local me = race.me
		if me and me.finished == true then
			local total = num(me.time)
			setText(timer, if total then Format.lapTime(total) else "FINISHED")
			lastTenths = -2
			return
		end
		if me and me.dnf == true then
			setText(timer, "RETIRED")
			lastTenths = -4
			return
		end
		if clock.mode == "Race" and clock.timing then
			elapsed = os.clock() - clock.lapStart
		elseif race.startedAt then
			elapsed = serverNow() - race.startedAt
		else
			elapsed = 0
		end
	else
		if not clock.timing then
			setText(timer, "OUT LAP")
			lastTenths = -3
			return
		end
		elapsed = os.clock() - clock.lapStart
	end
	local tenths = math.floor(math.max(0, elapsed) * 10)
	if tenths ~= lastTenths then
		lastTenths = tenths
		timer.Text = liveTime(tenths)
	end
end

local function step(dt: number)
	renderTimer()
	tickAccum += dt
	if tickAccum < TICK then
		return
	end
	tickAccum = 0
	local ok, err = pcall(tickClock)
	if not ok then
		warn("[RaceHud] lap clock: " .. tostring(err))
	end
	refresh()
end

------------------------------------------------------------------------------------------------
-- Init

local function fitScales()
	local u = ui
	local camera = workspace.CurrentCamera
	if not u or not camera then
		return
	end
	local vp = camera.ViewportSize
	local s, area, touch = viewFit(u)
	for _, sc in u.scales do
		sc.Scale = s
	end
	-- touch floor for the top panels, as large as the centred lap panel and a top-right panel
	-- `w` wide allow side by side (16 px edge, 8 px gap)
	local function topFit(w: number): number
		return math.max(s, math.min(TOUCH_SCALE, (area.X / 2 - 24) / (LAP_W / 2 + w)))
	end
	local panelScale = if touch then topFit(CHIP_W) else s
	u.stackScale.Scale = panelScale
	-- the chip and the podium toast share the top right with DriveInput's pedals while seated
	local onFoot = not seated()
	local chipScale = if touch and onFoot then panelScale else s
	u.chip.scale.Scale = chipScale
	u.toast.scale.Scale = if touch and onFoot then topFit(TOAST_W) else s
	floorButton(u.banner.button, panelScale, touch, 84)
	local chipButton = u.chip.button
	floorButton(chipButton, chipScale, touch, 60)
	local bh = chipButton.Size.Y.Offset
	u.chip.hit.Size = UDim2.fromOffset(chipButton.Size.X.Offset, if touch then math.max(bh, math.ceil(TOUCH_TARGET / chipScale)) else bh)
	fitResults(u, s, area, touch)
	-- the tower: on touch screens higher up and small enough to end above the drive controls
	local top, towerScale = TOWER_TOP, s
	if touch then
		top = TOWER_TOP_TOUCH
		towerScale = math.clamp((vp.Y * TOUCH_CONTROLS_TOP - top - 8) / TOWER_H, 0.3, s)
	end
	u.tower.root.Position = UDim2.fromOffset(16, top)
	u.tower.scale.Scale = towerScale
	-- the podium toast: on touch screens it would sit under DriveInput's pedal cluster (top
	-- right, ending 62 % down, drawn above this gui), so it moves up into the chip's slot (the
	-- chip is hidden in Results, which outlasts the toast)
	u.toast.holder.Position = UDim2.new(1, -16, 0, if touch then TOAST_TOP_TOUCH else TOAST_TOP)
end

local function refreshTeamColours()
	local u = ui
	if not u then
		return
	end
	local c = myTeamColor()
	for _, stripe in u.stripes do
		stripe.BackgroundColor3 = c
	end
end

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "RaceHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 3

	local scales: { UIScale } = {}
	local stripes: { Frame } = {}

	local stack = Instance.new("Frame")
	stack.Name = "TopStack"
	stack.BackgroundTransparency = 1
	stack.AnchorPoint = Vector2.new(0.5, 0)
	stack.Position = UDim2.new(0.5, 0, 0, 64) -- below the Roblox topbar strip, level with the chip
	stack.Size = UDim2.fromOffset(620, 560)
	stack.Parent = gui
	local stackScale = Instance.new("UIScale")
	stackScale.Parent = stack
	table.insert(scales, stackScale)
	Kit.list(stack, 8, false, Enum.HorizontalAlignment.Center)

	local lap = buildLap(stack, stripes)
	local lights = buildLights(stack, stripes)
	local popup = buildPopup(stack, stripes)
	local banner = buildBanner(stack, stripes, onJoinButton)
	local chip = buildChip(gui, stripes, scales, onPracticeButton)
	local tower = buildTower(gui, stripes)
	local results = buildResults(gui, stripes, scales, hideResults)
	local toast = buildToast(gui, stripes, scales)

	gui.Parent = player:WaitForChild("PlayerGui")
	return {
		gui = gui,
		scales = scales,
		stackScale = stackScale,
		stripes = stripes,
		lap = lap,
		lights = lights,
		popup = popup,
		banner = banner,
		chip = chip,
		tower = tower,
		results = results,
		toast = toast,
	}
end

function RaceHud.init()
	if ui then
		return
	end
	local built = build()
	ui = built

	local s = Instance.new("Sound")
	s.Name = "RaceStartBeep"
	s.SoundId = Sounds.StartBeep
	s.Volume = 0.55
	s.Parent = SoundService
	beep = s

	local function bindCamera()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScales)
		end
		fitScales()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	bindCamera()
	built.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitScales) -- the safe area can settle late
	player:GetAttributeChangedSignal("TeamId"):Connect(refreshTeamColours)
	refreshTeamColours()

	-- world start lights (also for parts that stream in later)
	CollectionService:GetInstanceAddedSignal("RaceLight"):Connect(function(inst)
		if inst:IsA("BasePart") then
			paintLight(inst, litNow)
		end
	end)

	Net.event("RaceUpdate").OnClientEvent:Connect(onRaceUpdate)
	Net.event("RaceLights").OnClientEvent:Connect(function(lit: any)
		local n = num(lit)
		if n and n >= -1 and n <= 5 then
			setLit(math.floor(n))
		end
	end)
	Net.event("RaceResult").OnClientEvent:Connect(onRaceResult)
	Net.event("PracticeLap").OnClientEvent:Connect(onPracticeLap)
	Net.event("Lap").OnClientEvent:Connect(onPlotLap)
	Net.event("Sector").OnClientEvent:Connect(onPlotSector)

	workspace:GetAttributeChangedSignal("RaceLit"):Connect(function()
		local n = num(workspace:GetAttribute("RaceLit"))
		if n and n >= -1 and n <= 5 then
			setLit(math.floor(n))
		end
	end)
	for _, attr in { "RaceState", "RaceAt", "RaceEvent", "RaceLaps", "RaceId", "RaceEntrants" } do
		workspace:GetAttributeChangedSignal(attr):Connect(refresh)
	end
	player:GetAttributeChangedSignal("RaceEntered"):Connect(refresh)
	player:GetAttributeChangedSignal("LapStart"):Connect(onLapStart)
	State.Changed:Connect(function(key: string)
		if key == "derived" or key == "passes" then
			refresh()
		end
	end)
	if DriveController then
		DriveController.Changed:Connect(function()
			pcall(tickClock)
			fitScales() -- the toast's touch floor depends on being seated
			refresh()
		end)
	end

	local lit = num(workspace:GetAttribute("RaceLit"))
	litNow = 0
	if lit and lit > 0 then
		setLit(math.floor(lit))
	else
		paintAllLights(0)
	end
	refresh()
	RunService.Heartbeat:Connect(step)
end

return RaceHud
