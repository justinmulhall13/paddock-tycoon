--!strict
-- Grand Prix race UI, in the style of a TV timing package (docs/specs/grand-prix.md §8).
--
--   * Registration banner (RaceState Open, the last minute before lights out): event and
--     countdown to lights out with GO TO RACE, or once entered the car you will race and
--     CHANGE CAR.
--   * Car picker (centre): your ground cars, fastest first. A tap enters the race in that car (or
--     switches to it), WITHDRAW leaves. GO TO RACE / CHANGE CAR open it; it closes with entries.
--   * Next-race pill (top-right corner, Idle): one line, NEXT RACE and the countdown. Non-entrants
--     see a LIVE pill while a race runs.
--   * Start lights: five red light pairs for entrants, and the world's RaceLight parts (tag
--     RaceLight, attribute Index) for everyone.
--   * Timing tower (left edge) for entrants during Racing / Finishing: the leader's lap on top,
--     then position, team swatch, name (the surname alone when the whole name is too long) and gap.
--   * Lap panel (a compact strip, top centre): race laps and the owner's plot laps (Lap / Sector
--     events), with sector boxes and a purple flash on a race-fastest lap. In a race the sector
--     slot under it is left free for PitHud's traction gauge.
--   * Results card for entrants (count-up prize, fastest-lap and record badges) and a compact
--     podium toast for everyone else.
--   The play panels are small and sit against the screen edges so the track stays in view; the
--   picker and the results card are the full-size windows.
--
-- Lap timers run on the client from local start-line crossings (instant feedback); the server's
-- Lap / RaceUpdate payloads are authoritative for every recorded time.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local ShopConfig = require(Shared.Config.Shop)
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
-- Racing trim (2026-12-02): bright blue rows and cards (never dark Carbon rows), your own row
-- yellow with dark ink, Carbon only for small wells (sector boxes, light pods, the NEXT RACE chip).
local Paint = {
	BOX_IDLE = C.Carbon, -- a sector box before its time is in (a small well)
	ROW_BG = C.PanelLight, -- timing rows, results rows, picker cards
	ROW_ALT = C.PanelDark, -- every other results row
	ROW_MINE = C.SectorSlower, -- the local player's row: yellow, dark ink
	PICK_HOVER = C.Blue, -- a picker card under the mouse
	PICK_SELECTED = Color3.fromRGB(32, 142, 78), -- the entered car's card
	-- Robux on the race screens (2026-12-02 play check: the Race Day button was the same green as
	-- ENTER RACE and read as the main action). Green here means the free action (ENTER RACE,
	-- READY, SELECTED), so every Robux button on these screens is the neutral blue of a secondary
	-- button (the Tablet's, CHANGE CAR) carrying the glyph and price, and a Robux car's price tag a
	-- small Carbon well; neither is ever the free button's colour (tools/services/race_colours.luau)
	ROBUX_BUTTON = C.Blue,
	ROBUX_TAG = C.Carbon,
	GAIN = Color3.fromRGB(30, 150, 70),
	LOSS = Color3.fromRGB(170, 34, 34),
	DIM_TEXT = Color3.fromRGB(178, 192, 228), -- a retired car on a blue row
}

local TICK = 0.1 -- lap clock / countdown rate
local WRAP_WINDOW = 18 -- frames either side of the line that count as "at the line" (Laps counts any wrapped step)
local LOST_MARGIN = 2.5 -- track widths off the centreline before the local clock stops
local MIN_PROGRESS = 0.9 -- fraction of the lap covered in order before a crossing completes it (Laps)
local SAME_CROSSING = 2 -- seconds: a second report of a crossing this soon is the same crossing
local SECTOR_HOLD = 3 -- seconds the last lap's sectors stay up after the line
local LIGHTS_OUT_SHOW = 1.6
local RESULT_SHOW = Races.RESULTS_SECONDS + 4
-- Timing tower placement: top left, level with the lap panel (the TopBar side menu hides while
-- the tower shows, so that corner is free). On touch screens it also shrinks so it ends above
-- the drive controls (DriveInput's steering cluster starts about 68 % down a phone screen).
local TOWER_W = 272
local TOWER_HEAD = 28
local TOWER_ROW = 26 -- row pitch
local TOWER_ROW_H = 24
local TOWER_PLATE_W = 150 -- the header's raked team plate ("FINAL LAP")
-- Tower row columns (design px): the position plate (gold, silver, bronze, white), the raked team
-- band, the name, then the tag or chequer and the gap against the right edge. The name takes
-- whatever the tag and chequer leave free.
local TOWER_COL = {
	POS_W = 30,
	BAND_X = 32, -- the team band's clip, right of the plate's outline rule
	BAND_W = 24,
	NAME_X = 60,
	GAP_W = 60, -- "+12.345", "+2 LAPS", "LEADER", "OUT"
	CHEQUER_W = 14,
}
local TOWER_H = TOWER_HEAD + 4 + Races.MAX_GRID * TOWER_ROW
local TOWER_TOP = 64
local TOWER_TOP_TOUCH = 64
local TOUCH_CONTROLS_TOP = 0.66
local TOAST_SHOW = 10
local TOAST_TOP = 112 -- under the next-race chip (64 + 38 + 10)
local TOAST_TOP_TOUCH = 64 -- the chip's slot
local TOAST_H = 84
-- Touch floor (TopBar and Tablet keep one too): on touch screens the top panels stay at
-- TOUCH_SCALE unless the lap panel and the chip would meet, and the buttons and result rows grow
-- in design px so they still reach a 44 px target and 14 px text where their panel has room.
local TOUCH_SCALE = 0.75
local TOUCH_TARGET = 44
local TOUCH_TEXT = 14
-- Desktop floor: the smallest design text here is 14 px, so the HUD stays at full size (crisp
-- whole pixels) unless the window is too small to hold it.
local SMALLEST_TEXT = 14
local DESKTOP_MIN_W, DESKTOP_MIN_H = 1120, 620
local LAP_W, CHIP_W, TOAST_W = 360, 200, 236 -- design widths sharing the top of the screen
local STACK_W = 480
local MAX_ROWS = Races.MAX_GRID
local BUTTON_COOLDOWN = 0.75
-- Lap panel (design px): a team-colour strip over the timer, the sector boxes under it. In a
-- race the sector strip is hidden and the panel's root shrinks to LAP_PANEL_H, so PitHud's
-- traction gauge (placed under the TopStack's visible children) sits right under the timer.
-- Under the strip: a raked team plate with the lap, a yellow speed slash, the timer over the
-- delta pill, then LAST and BEST (a purple pill).
local LAP_PANEL_H = 72
local LAP_HEAD_H = 22
local LAP_PLATE_W = 84 -- where the lap plate's rake crosses the panel's middle
local LAP_LIP = 4
local SECTOR_Y = LAP_PANEL_H + 4
local SECTOR_H = 20
-- Next-race chip (top right): a small Carbon chip, the caption on a raked yellow plate, five
-- start lamps that light one a minute over the last five minutes, then the countdown. As wide as
-- its text, at most CHIP_MAX_W.
local CHIP_H = 38
local CHIP_LIP = 4
local CHIP_MAX_W = 300
local CHIP_CAPTION, CHIP_VALUE = 16, 22 -- text px
local CHIP_LAMP, CHIP_LAMP_GAP = 12, 5
-- Registration banner
local BANNER_W, BANNER_H = 480, 80
local BANNER_TEXT_W = 206
-- Results card
local RES_W = 660
local RES_HEAD_H = 52
-- Offsets that hang off Kit's pit header live in one table (each top-level local that is not a
-- plain constant costs a register, and this module sits near Luau's 200 limit).
local Body = {} :: { [string]: number }
Body.RES = Kit.windowBodyTop(RES_HEAD_H) -- under the pit header and its kerb
Body.RES_HEAD_Y = Body.RES + 8
Body.RES_ROW_Y = Body.RES + 30
local RES_ROW_H = 30
local RES_ROW_STEP = 34
local RES_FOOT_H = 88
local RES_BOOST_H = 42 -- the Race Day strip (Robux): small, right-aligned under CLOSE
Body.RES_BOOST_W = 292
-- Car picker (design px). The list scrolls past PICK_ROWS cards, or fewer where the screen is
-- short; on touch a card grows to the 44 px target.
local PICK_W = 560
local PICK_HEAD_H = 56
Body.PICK = Kit.windowBodyTop(PICK_HEAD_H) -- under the pit header and its kerb
Body.PICK_INFO_Y = Body.PICK + 5
local PICK_INFO_H = 36
Body.PICK_LIST_Y = Body.PICK + 49
local PICK_CARD_H = 64
local PICK_CARD_GAP = 8
local PICK_INSET = 4 -- the list's padding: card outlines stay inside its clip
local PICK_SIDE = 20
local PICK_ROWS = 5
local PICK_EMPTY_H = 72
local PICK_FOOT_GAP = 10
local PICK_FOOT_H = 56
local PICK_PAD = 16
local PICK_TOP = 64 -- below the Roblox topbar strip, level with the top stack
local PICK_NOTE_SHOW = 4
-- The picker takes the shared LocalPlayer attribute "OpenPanel" like Tablet, Shop and Lobby: one
-- panel at a time (the paddock claim screen steps aside for it, and it closes for the others).
local PANEL_NAME = "RacePicker"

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

-- A team's swatch on the timing and results rows: its primary colour, lifted to at least 80 %
-- brightness so the dark ones (Blue's navy, Green's racing green) keep their hue and still read
-- on the navy rows. The rows also give the swatch a light rim.
local function teamColor(id: any): Color3
	local t = teamOf(id)
	if not t then
		return C.Line
	end
	local h, s, v = Color3.fromHex(t.primary):ToHSV()
	return Color3.fromHSV(h, s, math.max(v, 0.8))
end

-- The thin slash on a row's raked team band: the team's secondary (white without a team).
-- Racing-trim helpers in one table (this module sits near Luau's 200-register limit for
-- top-level locals). chipPlateColor = the NEXT RACE plate's current colour.
local Trim = { chipPlateColor = nil :: Color3?, prevGap = 0 } -- prevGap: the last tower gap shown (renderTower)

function Trim.teamSecondary(id: any): Color3
	local t = teamOf(id)
	return if t then Color3.fromHex(t.secondary) else C.White
end

-- Paint a row's raked team band (Build's teamBand) for a team id; only on a change.
function Trim.paintBand(band: Frame, band2: Frame, id: any)
	local a, b = teamColor(id), Trim.teamSecondary(id)
	if band.BackgroundColor3 ~= a then
		band.BackgroundColor3 = a
	end
	if band2.BackgroundColor3 ~= b then
		band2.BackgroundColor3 = b
	end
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

-- Owned ground vehicles, the cars JoinRace accepts (the flying car can't race), fastest first.
local function ownedGround(): { Vehicles.Vehicle }
	local list: { Vehicles.Vehicle } = {}
	local seen: { [string]: boolean } = {}
	local function consider(id: any)
		local v = if type(id) == "string" then Vehicles.ById[id] else nil
		if v and not v.flying and not seen[v.id] then
			seen[v.id] = true
			table.insert(list, v)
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
	table.sort(list, function(a: Vehicles.Vehicle, b: Vehicles.Vehicle): boolean
		if a.vmax ~= b.vmax then
			return a.vmax > b.vmax
		end
		return a.order > b.order
	end)
	return list
end

-- Top speed as the Tablet garage shows it.
local function kmh(vmax: number): number
	return math.floor(vmax * Vehicles.DISPLAY_SPEED_SCALE + 0.5)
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
-- Robux shortcuts (Config/Shop keys through the Shop module; no ids here). One table, as are the
-- builders and the paint: this file's top-level locals sit close to Luau's limit of 200.
local Robux = {}
do
	-- The Shop module, required on first use so a missing or broken shop never breaks the race UI.
	local shopApi: any = nil
	local shopTried = false
	local function shop(): any
		if not shopTried then
			shopTried = true
			local mod = script.Parent:FindFirstChild("Shop")
			if mod and mod:IsA("ModuleScript") then
				local ok, res = pcall((require :: any), mod)
				if ok and type(res) == "table" then
					shopApi = res
				end
			end
		end
		return shopApi
	end

	-- The live Robux price (the Shop's), else the config price.
	function Robux.price(key: string): number?
		local api = shop()
		if api and type(api.price) == "function" then
			local ok, n = pcall(api.price, key)
			if ok and type(n) == "number" and n > 0 then
				return n
			end
		end
		local pass = ShopConfig.PassByKey[key]
		if pass then
			return pass.price
		end
		local product = ShopConfig.ProductByKey[key]
		return if product then product.price else nil
	end

	-- The Shop's purchase prompt (it handles unpublished ids and owned passes), else the shop on
	-- the right tab. False when neither was there.
	function Robux.prompt(key: string): boolean
		local api = shop()
		if not api then
			return false
		end
		if type(api.prompt) == "function" and pcall(api.prompt, key) then
			return true
		end
		if type(api.open) == "function" then
			return (pcall(api.open, if ShopConfig.ProductByKey[key] then "Products" else "Passes"))
		end
		return false
	end

	-- Race Day products waiting for the next race (each triples one prize).
	function Robux.boosts(): number
		local n = num(State.get("raceBoosts"))
		return if n then math.max(0, math.floor(n)) else 0
	end

	-- Robux-only ground cars (passes) the player doesn't own yet, fastest first.
	function Robux.cars(owned: { [string]: boolean }): { Vehicles.Vehicle }
		local passes = State.get("passes")
		local list: { Vehicles.Vehicle } = {}
		for _, v in Vehicles.List do
			local pass = v.pass
			if pass and not v.flying and not owned[v.id] and not (type(passes) == "table" and passes[pass] == true) then
				table.insert(list, v)
			end
		end
		table.sort(list, function(a: Vehicles.Vehicle, b: Vehicles.Vehicle): boolean
			return a.vmax > b.vmax
		end)
		return list
	end
end

------------------------------------------------------------------------------------------------
-- UI types

type LapUi = {
	root: Frame,
	panel: Frame,
	flash: Frame,
	title: TextLabel,
	tagWell: Frame,
	tag: TextLabel,
	lapCaption: TextLabel,
	lapValue: TextLabel,
	timer: TextLabel,
	lastValue: TextLabel,
	delta: Kit.Pill, -- green faster or a personal best, yellow slower, purple a record
	best: Kit.Pill, -- purple
	strip: Frame,
	sectors: { Frame },
	sectorText: { TextLabel },
}

type LightsUi = { root: Frame, beam: { Frame }, caption: TextLabel, lamps: { Kit.Lamp } }
type BannerUi = {
	root: Frame,
	plate: Kit.RakedPlate, -- the caption's raked plate: yellow RACE OPEN, green YOU'RE IN
	caption: TextLabel,
	title: TextLabel,
	sub: TextLabel,
	countCaption: TextLabel,
	count: TextLabel,
	button: TextButton,
}
type ChipUi = {
	holder: Frame,
	root: Frame,
	scale: UIScale,
	plate: Kit.RakedPlate,
	caption: TextLabel,
	lamps: Kit.StartLamps,
	value: TextLabel,
}
type TowerRow = {
	root: Frame,
	plate: Kit.PositionPlate,
	band: Frame, -- the team's primary
	band2: Frame, -- the team's secondary
	name: TextLabel,
	gap: TextLabel,
	tag: Kit.Pill, -- BEST (purple) or a time penalty (yellow)
	chequer: Frame,
	id: string?,
	flash: Tween?,
	nameW: number, -- the name's current width (it gives way to the tag or chequer)
}
type TowerUi = { root: Frame, scale: UIScale, title: TextLabel, rows: { TowerRow } }
type ResultRow = {
	root: Frame,
	plate: Kit.PositionPlate,
	pos: TextLabel, -- the plate's number
	band: Frame,
	band2: Frame,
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
	boost: Frame, -- the Race Day strip under the footer
	boostText: TextLabel,
	boostBuy: TextButton,
}
type ToastUi = { holder: Frame, scale: UIScale, root: Frame, title: TextLabel, names: { TextLabel }, times: { TextLabel }, plates: { Frame } }
type PickLook = "Selected" | "Suggested" | "Busy" | "Robux" | "None"
type PickCard = {
	root: TextButton,
	stroke: UIStroke,
	name: TextLabel,
	class: TextLabel,
	speed: TextLabel,
	tag: Frame,
	tagText: TextLabel,
	id: string?,
	pass: string?, -- a Robux car the player doesn't own: a tap prompts the pass
	price: number?,
	look: PickLook,
	hover: boolean,
}
type PickerUi = {
	holder: Frame,
	scale: UIScale,
	root: Frame,
	caption: TextLabel,
	title: TextLabel,
	countCaption: TextLabel,
	count: TextLabel,
	list: ScrollingFrame,
	empty: TextLabel,
	cards: { PickCard },
	footer: Frame,
	note: TextLabel,
	withdraw: TextButton,
	enter: TextButton, -- the big primary button: ENTER RACE (your fastest car), then READY (closes)
	boost: TextButton, -- Race Day (Robux): the next prize x3, small and on the left
	close: TextButton, -- the header's X
}

type Ui = {
	gui: ScreenGui,
	scales: { UIScale },
	stack: Frame,
	stackScale: UIScale,
	stripes: { Frame },
	lap: LapUi,
	lights: LightsUi,
	banner: BannerUi,
	chip: ChipUi,
	tower: TowerUi,
	results: ResultsUi,
	toast: ToastUi,
	picker: PickerUi,
	quit: TextButton,
}

local ui: Ui? = nil

------------------------------------------------------------------------------------------------
-- Builders: the shared Kit look (chunky outlined panels, FredokaOne titles and numbers,
-- BuilderSans copy). Whole text sizes of 14 px and up, even sizes under centre anchors and
-- whole-pixel positions, so text stays crisp.

local function even(n: number): number
	local r = math.ceil(n)
	return if r % 2 == 0 then r else r + 1
end

-- Width (px) of `text` in FredokaOne at `size`.
local function textW(text: string, size: number): number
	return math.ceil(TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
end

-- The largest whole FredokaOne size from maxSize down to minSize at which `text` fits `width`.
local function fitSize(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X > width do
		size -= 1
	end
	return size
end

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
		Outline = true, -- the Kit strokes light text at 18 px and up only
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

-- The solid dark outline.
local function edge(gui: GuiObject, px: number): UIStroke
	local s = Kit.stroke(gui, C.Outline, px, 0)
	s.Name = "Edge"
	return s
end

local function pill(parent: Instance, name: string, x: number, y: number, w: number, h: number, text: string, color: Color3, textColor: Color3?): (Frame, TextLabel)
	local f = box(parent, name, x, y, w, h, color, 6)
	f.ZIndex = 3
	edge(f, 2)
	local t = Kit.text({
		Name = "Text",
		Text = text,
		Font = Kit.Fonts.Title,
		TextSize = if h >= 26 then 16 else 14,
		Color = textColor or C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		RichText = true, -- a Robux price carries the glyph in BuilderSans
		ZIndex = 4,
		Parent = f,
	})
	return f, t
end

local Build = {}
do
	-- A plain Kit panel: solid fill, top-lighter shade and the 3 px dark outline.
	local function hudPanel(props: Kit.PanelProps): Frame
		return Kit.panel({
			Name = props.Name,
			Size = props.Size,
			Position = props.Position,
			AnchorPoint = props.AnchorPoint,
			Color = props.Color or C.Panel,
			Radius = props.Radius or 14,
			LayoutOrder = props.LayoutOrder,
			NoStripe = true,
			Parent = props.Parent,
		})
	end

	-- Text on a team-colour fill: white with its stroke, dark ink on the light team colours (as the
	-- Kit's window titles), kept in step when the team changes.
	local function inkFollows(fill: GuiObject, text: TextLabel)
		local function paint()
			text.TextColor3 = Kit.inkOn(fill.BackgroundColor3, text.TextSize)
		end
		paint()
		fill:GetPropertyChangedSignal("BackgroundColor3"):Connect(paint)
	end

	-- A team-colour strip across the top of `parent` (rounded top, square bottom, a dark rule under
	-- it). The strip and its square-off go in `stripes` (refreshTeamColours).
	local function headStrip(parent: Frame, stripes: { Frame }, h: number, radius: number): Frame
		local c = myTeamColor()
		local head = Kit.frame({ Name = "Head", Color = c, Radius = radius, Size = UDim2.new(1, 0, 0, h), ZIndex = 2, Parent = parent })
		local square = Kit.frame({ Name = "Square", Color = c, Radius = 0, Position = UDim2.new(0, 0, 1, -radius), Size = UDim2.new(1, 0, 0, radius), ZIndex = 2, Parent = head })
		Kit.frame({ Name = "HeadEdge", Color = C.Outline, Radius = 0, Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 3), ZIndex = 2, Parent = head })
		table.insert(stripes, head)
		table.insert(stripes, square)
		return head
	end

	function Build.lap(stack: Frame, stripes: { Frame }): LapUi
		local root = Instance.new("Frame")
		root.Name = "LapPanel"
		root.BackgroundTransparency = 1
		root.Size = UDim2.fromOffset(LAP_W, SECTOR_Y + SECTOR_H)
		root.LayoutOrder = 1
		root.Visible = false
		root.Parent = stack

		local p = hudPanel({ Name = "Panel", Color = C.Panel, Radius = 12, Size = UDim2.fromOffset(LAP_W, LAP_PANEL_H), Parent = root })
		-- the lap plate: team colour raked off at LAP_PLATE_W, a yellow speed slash after it; its
		-- top is under the strip (the strip draws over it), so it reads as the strip's tail
		local plate = Kit.rakedPlate(p, myTeamColor(), LAP_PLATE_W, {
			Name = "Plate",
			PanelWidth = LAP_W,
			PanelHeight = LAP_PANEL_H,
			Radius = 12,
			Lip = LAP_LIP,
			Slash = C.Yellow,
			ZIndex = 1,
		})
		table.insert(stripes, plate.plate)
		local flash = box(p, "Flash", 0, 0, LAP_W, LAP_PANEL_H, C.Purple, 12)
		flash.BackgroundTransparency = 1
		flash.ZIndex = 2
		flash.Size = UDim2.fromScale(1, 1)

		-- the strip: track or event on the left, the tag (position, streak, lap cash) in a dark well
		local head = headStrip(p, stripes, LAP_HEAD_H, 12)
		head.ZIndex = 4
		local title = label(head, "Title", "", 10, 0, 200, LAP_HEAD_H, Kit.Fonts.Title, 16)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		inkFollows(head, title)
		local tagWell = Kit.frame({
			Name = "TagWell",
			Color = C.Carbon,
			Radius = 6,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -4, 0, 3),
			Size = UDim2.fromOffset(0, LAP_HEAD_H - 6),
			ZIndex = 3,
			Parent = head,
		})
		tagWell.AutomaticSize = Enum.AutomaticSize.X
		Kit.padding(tagWell, 8, 0)
		tagWell.Visible = false
		local tag = Kit.text({
			Name = "Tag",
			Text = "",
			Font = Kit.Fonts.Title,
			TextSize = 14,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			ZIndex = 4,
			Parent = tagWell,
		})

		-- under the strip (y0 to the lip): the lap on the plate | timer over the delta pill | LAST
		-- and BEST (a purple pill)
		local y0 = LAP_HEAD_H + 3
		local lapCaption = label(plate.face, "LapCaption", "LAP", 10, y0 + 2, 60, 18, Kit.Fonts.Title, 16)
		inkFollows(plate.plate, lapCaption)
		local lapValue = label(plate.face, "LapValue", "1", 10, y0 + 19, LAP_PLATE_W - 24, 24, Kit.Fonts.Number, 22)
		inkFollows(plate.plate, lapValue)
		local timer = label(p, "Timer", "0:00.0", 116, y0 - 2, 108, 26, Kit.Fonts.Number, 26)
		local delta = Kit.pill(p, "", C.SectorFaster, { Name = "Delta", Height = 18, TextSize = 14, Position = UDim2.fromOffset(116, y0 + 25), ZIndex = 3 })
		delta.root.Visible = false
		box(p, "Div2", 228, y0 + 4, 2, 36, C.Line).ZIndex = 3
		-- the captions in white FredokaOne, as the rest of the HUD (no small grey caps)
		label(p, "LastCaption", "LAST", 236, y0 + 2, 42, 18, Kit.Fonts.Title, 15)
		local lastValue = label(p, "LastValue", "--:--.---", 280, y0 + 2, 70, 18, Kit.Fonts.Number, 15, C.Text, Enum.TextXAlignment.Right)
		label(p, "BestCaption", "BEST", 236, y0 + 23, 42, 18, Kit.Fonts.Title, 15)
		local best = Kit.pill(p, "--:--.---", C.PanelDark, { -- purple once there is a best lap (setLastBest)
			Name = "Best",
			Height = 18,
			TextSize = 14,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromOffset(LAP_W - 8, y0 + 23),
			ZIndex = 3,
		})

		local strip = Instance.new("Frame")
		strip.Name = "Sectors"
		strip.BackgroundTransparency = 1
		strip.Position = UDim2.fromOffset(0, SECTOR_Y)
		strip.Size = UDim2.fromOffset(LAP_W, SECTOR_H)
		strip.Parent = root
		local sectors: { Frame } = {}
		local sectorText: { TextLabel } = {}
		for k = 1, 3 do
			local b = box(strip, "Sector" .. k, (k - 1) * 122, 0, 116, SECTOR_H, Paint.BOX_IDLE, 6)
			edge(b, 2)
			local t = Kit.text({
				Name = "Text",
				Text = "SECTOR " .. k,
				Font = Kit.Fonts.Number,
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
			tagWell = tagWell,
			tag = tag,
			lapCaption = lapCaption,
			lapValue = lapValue,
			timer = timer,
			lastValue = lastValue,
			delta = delta,
			best = best,
			strip = strip,
			sectors = sectors,
			sectorText = sectorText,
		}
	end

	-- The start lights: a yellow gantry beam with the caption and a kerb under it, then five dark
	-- pods of two toy-bulb lamps (Kit.lamp: lit, a glint dot). The pods stay dark so the lamps read.
	function Build.lights(stack: Frame): LightsUi
		local w = 352
		local beamH, kerbH = 28, 8
		local podW, podH, podGap, lampD = 52, 96, 12, 40
		local podsY = beamH + 3 + kerbH + 3 + 8
		local h = podsY + podH + 10
		local root = hudPanel({ Name = "StartLights", Color = C.Panel, Radius = 14, Size = UDim2.fromOffset(w, h), LayoutOrder = 2, Parent = stack })
		root.Visible = false
		local beam = Kit.frame({ Name = "Beam", Color = C.Yellow, Radius = 14, Size = UDim2.new(1, 0, 0, beamH), ZIndex = 2, Parent = root })
		local square = Kit.frame({ Name = "Square", Color = C.Yellow, Radius = 0, Position = UDim2.new(0, 0, 1, -14), Size = UDim2.new(1, 0, 0, 14), ZIndex = 2, Parent = beam })
		local caption = label(beam, "Caption", "", 0, 0, w, beamH, Kit.Fonts.Title, 18, C.Ink, Enum.TextXAlignment.Center)
		box(root, "BeamEdge", 0, beamH, w, 3, C.Outline).ZIndex = 2
		Kit.kerb(root, beamH + 3, kerbH, w, { Pitch = 24, BarWidth = 12, ZIndex = 2, Name = "Kerb" })
		box(root, "KerbEdge", 0, beamH + 3 + kerbH, w, 3, C.Outline).ZIndex = 2
		local lamps: { Kit.Lamp } = {}
		local x0 = (w - (5 * podW + 4 * podGap)) // 2
		for col = 1, 5 do
			local pod = box(root, "Pod" .. col, x0 + (col - 1) * (podW + podGap), podsY, podW, podH, C.Carbon, 10)
			edge(pod, 3)
			for row = 1, 2 do
				local lamp = Kit.lamp(pod, lampD, false, {
					Name = "Lamp" .. row,
					Position = UDim2.fromOffset((podW - lampD) // 2, 6 + (row - 1) * (lampD + 4)),
					ZIndex = 3,
				})
				table.insert(lamps, lamp)
			end
		end
		return { root = root, beam = { beam, square }, caption = caption, lamps = lamps }
	end

	-- Registration: event and countdown on the left, the big green GO TO RACE on the right (it
	-- bounces until you're entered; then it is CHANGE CAR).
	function Build.banner(stack: Frame, onButton: () -> ()): BannerUi
		local root = hudPanel({ Name = "Registration", Radius = 14, Size = UDim2.fromOffset(BANNER_W, BANNER_H), LayoutOrder = 4, Parent = stack })
		root.Visible = false
		-- racing trim, as the lap panel and the chip: the caption on a raked plate with a white
		-- speed slash (the panel's face is flat so the plate's cutter matches it), and a red and
		-- white kerb tape across the bottom edge, as on the cash panel
		Kit.flatLip(root, 4)
		local plate = Kit.rakedPlate(root, C.Yellow, 128, {
			Name = "Plate",
			Height = 26,
			PanelWidth = BANNER_W,
			PanelHeight = BANNER_H,
			Radius = 14,
			Slash = C.White,
			ZIndex = 2,
		})
		Kit.kerbTape(root, 16, BANNER_H, BANNER_W - 32, { Name = "Kerb", ZIndex = 6 })
		-- the left column ends before the divider (refreshBanner fits the event line to it)
		local caption = label(plate.face, "Caption", "RACE OPEN", 14, 0, 110, 26, Kit.Fonts.Title, 18, C.Ink)
		local title = label(root, "Title", "", 14, 26, BANNER_TEXT_W, 28, Kit.Fonts.Title, 22)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		local sub = label(root, "Sub", "", 14, 54, BANNER_TEXT_W, 18, Kit.Fonts.Body, 14, C.SubText)
		sub.TextTruncate = Enum.TextTruncate.AtEnd
		box(root, "Div", 228, 12, 2, 56, C.PanelDark).ZIndex = 3
		local countCaption = label(root, "CountCaption", "CLOSES IN", 238, 10, 84, 18, Kit.Fonts.Title, 15)
		local count = label(root, "Count", "0:00", 238, 28, 80, 40, Kit.Fonts.Number, 32)
		local button = Kit.button({
			Name = "Action",
			Text = "GO TO RACE",
			Size = UDim2.fromOffset(144, 48),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Color = C.Green,
			TextSize = 20,
			Radius = 12,
			ZIndex = 3,
			OnClick = onButton,
			Parent = root,
		})
		return { root = root, plate = plate, caption = caption, title = title, sub = sub, countCaption = countCaption, count = count, button = button }
	end

	-- The next-race chip pinned to the top-right corner: a small Carbon chip with the caption on a
	-- raked yellow plate, five start lamps, then the countdown, as wide as they need (fitChip).
	-- The holder is just the chip (Notify reserves the holder's area).
	function Build.chip(gui: ScreenGui, scales: { UIScale }): ChipUi
		local holder = Instance.new("Frame")
		holder.Name = "ChipHolder"
		holder.BackgroundTransparency = 1
		holder.AnchorPoint = Vector2.new(1, 0)
		holder.Position = UDim2.new(1, -12, 0, 64)
		holder.Size = UDim2.fromOffset(CHIP_W, CHIP_H)
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		table.insert(scales, scale)
		local root = hudPanel({ Name = "NextRace", Color = C.Carbon, Radius = 12, Size = UDim2.fromScale(1, 1), Parent = holder })
		root.Visible = false
		local faceH = CHIP_H - CHIP_LIP
		local plate = Kit.rakedPlate(root, C.Yellow, 100, { Name = "Plate", PanelHeight = CHIP_H, Radius = 12, Lip = CHIP_LIP, ZIndex = 2 })
		local caption = label(plate.face, "Caption", "NEXT RACE", 12, 0, 0, faceH, Kit.Fonts.Title, CHIP_CAPTION, C.Ink)
		caption.Size = UDim2.new(1, -12, 0, faceH)
		caption.TextTruncate = Enum.TextTruncate.AtEnd
		local lamps = Kit.startLamps(root, 5, {
			Name = "Lamps",
			Size = CHIP_LAMP,
			Gap = CHIP_LAMP_GAP,
			OffColor = C.LampDim, -- a lighter unlit red on the dark chip, so five dark lamps read as off
			Position = UDim2.fromOffset(120, (faceH - CHIP_LAMP) // 2),
			ZIndex = 3,
		})
		local value = label(root, "Value", "", 220, 0, 60, faceH, Kit.Fonts.Number, CHIP_VALUE)
		return { holder = holder, root = root, scale = scale, plate = plate, caption = caption, lamps = lamps, value = value }
	end

	-- The raked team band on a tower or results row, in a clip just right of the position plate:
	-- the team's primary (2 px outline) and a thin slash of its secondary.
	local function teamBand(row: Frame, x: number, w: number, h: number): (Frame, Frame)
		local clip = Kit.rakeClip(row, UDim2.fromOffset(x, 0), UDim2.fromOffset(w, h), 3)
		clip.Name = "TeamBand"
		local band = Kit.slash(clip, 3, 8, C.Line, { Height = h, Stroke = 2, Name = "Primary" })
		local band2 = Kit.slash(clip, 15, 3, C.White, { Height = h, Name = "Secondary" })
		return band, band2
	end

	-- The tower stays a direct child of the ScreenGui named TimingTower (Shop and Celebrate measure
	-- it). Its UIScale is the viewport fit, set by fitScales (touch screens get their own rule), so
	-- it is shown without the pop.
	function Build.tower(gui: ScreenGui, stripes: { Frame }): TowerUi
		local root = Instance.new("Frame")
		root.Name = "TimingTower"
		root.BackgroundTransparency = 1
		root.Position = UDim2.fromOffset(12, TOWER_TOP)
		root.Size = UDim2.fromOffset(TOWER_W, TOWER_H)
		root.Visible = false
		root.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = root
		-- the header: a raked team plate with a yellow slash (FINAL LAP or CHEQUERED FLAG on it when
		-- they come; the lap panel beside it has the lap count), then a Carbon and twill end-cap
		-- holding a small chequered flag
		local header = hudPanel({ Name = "Header", Color = C.PanelDark, Radius = 8, Size = UDim2.fromOffset(TOWER_W, TOWER_HEAD), Parent = root })
		Kit.flatLip(header, 0) -- a flat face under the cutter: no seam
		local plate = Kit.rakedPlate(header, myTeamColor(), TOWER_PLATE_W, {
			Name = "Plate",
			PanelWidth = TOWER_W,
			PanelHeight = TOWER_HEAD,
			Radius = 8,
			Slash = C.Yellow,
			TwillEnd = 80,
			Chequer = { cols = 4, rows = 2, size = 6 },
			ZIndex = 2,
		})
		table.insert(stripes, plate.plate)
		local title = label(plate.face, "Title", "", 10, 0, TOWER_PLATE_W - 20, TOWER_HEAD, Kit.Fonts.Title, 16)
		title.Size = UDim2.new(1, -10, 0, TOWER_HEAD)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		inkFollows(plate.plate, title)
		-- row (24 px): position plate | team band | name | tag or chequer | gap. The tag and
		-- chequer sit against the gap column; the name is resized round them as they come and go.
		local gapX = TOWER_W - 6 - TOWER_COL.GAP_W
		local rows: { TowerRow } = {}
		for i = 1, MAX_ROWS do
			local r = box(root, "Row" .. i, 0, TOWER_HEAD + 4 + (i - 1) * TOWER_ROW, TOWER_W, TOWER_ROW_H, Paint.ROW_BG, 7)
			edge(r, 2)
			r.Visible = false
			local plateI = Kit.positionPlate(r, i, { Width = TOWER_COL.POS_W, Radius = 7, TextSize = 14, ZIndex = 3 })
			local band, band2 = teamBand(r, TOWER_COL.BAND_X, TOWER_COL.BAND_W, TOWER_ROW_H)
			local name = label(r, "Name", "", TOWER_COL.NAME_X, 0, gapX - 4 - TOWER_COL.NAME_X, TOWER_ROW_H, Kit.Fonts.BodyHeavy, 14)
			name.TextTruncate = Enum.TextTruncate.AtEnd
			local tag = Kit.pill(r, "", C.SectorRecord, {
				Name = "Tag",
				Height = 18,
				TextSize = 14,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromOffset(gapX - 4, (TOWER_ROW_H - 18) // 2),
				ZIndex = 3,
			})
			tag.root.Visible = false
			local cq = Kit.chequer(r, 2, 2, 7, {
				Position = UDim2.fromOffset(gapX - 4 - TOWER_COL.CHEQUER_W, (TOWER_ROW_H - 14) // 2),
				ZIndex = 3,
				Stroke = 0,
			})
			cq.Visible = false
			local gap = label(r, "Gap", "", gapX, 0, TOWER_COL.GAP_W, TOWER_ROW_H, Kit.Fonts.Number, 14, C.Text, Enum.TextXAlignment.Right)
			rows[i] = {
				root = r,
				plate = plateI,
				band = band,
				band2 = band2,
				name = name,
				gap = gap,
				tag = tag,
				chequer = cq,
				id = nil,
				flash = nil,
				nameW = name.Size.X.Offset,
			}
		end
		return { root = root, scale = scale, title = title, rows = rows }
	end

	-- The results card: a Kit window (team-colour header with the event and laps), the
	-- classification, your place and prize, and the Race Day strip (Robux: the next prize x3).
	function Build.results(gui: ScreenGui, stripes: { Frame }, scales: { UIScale }, onClose: () -> (), onBoost: () -> ()): ResultsUi
		local holder = Instance.new("Frame")
		holder.Name = "ResultsHolder"
		holder.BackgroundTransparency = 1
		holder.Size = UDim2.fromOffset(RES_W, 600) -- fitResults places it (whole-pixel top left)
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		table.insert(scales, scale)
		local win = Kit.window({
			Name = "Results",
			Title = "",
			Accent = myTeamColor(),
			HeaderHeight = RES_HEAD_H,
			Radius = 16,
			Size = UDim2.fromScale(1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = holder,
		})
		local root = win.root
		root.Visible = false
		table.insert(stripes, win.header)
		local title = win.title
		title.TextTruncate = Enum.TextTruncate.AtEnd
		-- the laps sit in the header's clear blue stretch, between the speed slashes and the end-cap
		local sub = label(win.mid or win.header, "Sub", "", 0, 0, 150, RES_HEAD_H, Kit.Fonts.Title, 22, C.Text, Enum.TextXAlignment.Right)
		sub.Size = UDim2.new(1, -10, 1, 0)
		sub.ZIndex = title.ZIndex
		local hy = Body.RES_HEAD_Y
		-- column heads only where a column needs one (the plates and names say place and driver),
		-- white FredokaOne like the rest of the card, not small grey caps
		local heads = {
			label(root, "HTime", "TIME", 304, hy, 130, 18, Kit.Fonts.Title, 15, C.Text, Enum.TextXAlignment.Right),
			label(root, "HBest", "BEST LAP", 440, hy, 110, 18, Kit.Fonts.Title, 15, C.Text, Enum.TextXAlignment.Right),
		}
		local rows: { ResultRow } = {}
		for i = 1, MAX_ROWS do
			local r = box(root, "Row" .. i, 24, Body.RES_ROW_Y + (i - 1) * RES_ROW_STEP, RES_W - 48, RES_ROW_H, if i % 2 == 0 then Paint.ROW_ALT else Paint.ROW_BG, 8)
			edge(r, 2)
			r.Visible = false
			local plate = Kit.positionPlate(r, i, { Width = 30, Radius = 8, TextSize = 16, ZIndex = 3 })
			local band, band2 = teamBand(r, 32, 26, RES_ROW_H)
			local name = label(r, "Name", "", 62, 0, 216, 30, Kit.Fonts.Title, 18)
			name.TextTruncate = Enum.TextTruncate.AtEnd
			local time = label(r, "Time", "", 280, 0, 130, 30, Kit.Fonts.Number, 16, C.Text, Enum.TextXAlignment.Right)
			local best = label(r, "Best", "", 416, 0, 110, 30, Kit.Fonts.Number, 16, C.SubText, Enum.TextXAlignment.Right)
			-- RECORD (a new circuit record) or BEST (the race's fastest lap)
			local badge, badgeText = pill(r, "Badge", 538, 5, 68, 20, "", C.Purple)
			badge.Visible = false
			rows[i] = { root = r, plate = plate, pos = plate.label, band = band, band2 = band2, name = name, time = time, best = best, badge = badge, badgeText = badgeText }
		end
		local footer = Kit.frame({ Name = "Footer", Color = C.PanelDark, Radius = 12, Position = UDim2.fromOffset(24, 0), Size = UDim2.fromOffset(RES_W - 48, RES_FOOT_H), ZIndex = 2, Parent = root })
		edge(footer, 3)
		footer.Visible = false
		label(footer, "Caption", "PLACE", 16, 6, 100, 20, Kit.Fonts.Title, 16)
		local myPos = label(footer, "MyPos", "", 16, 26, 100, 54, Kit.Fonts.Number, 44)
		label(footer, "PrizeCaption", "PRIZE", 128, 6, 100, 20, Kit.Fonts.Title, 16)
		local prize = label(footer, "Prize", "", 128, 26, 200, 54, Kit.Fonts.Number, 40, C.Cash)
		local flBadge = pill(footer, "FastestLap", 336, 12, 128, 28, "FASTEST LAP", C.Purple)
		local recBadge = pill(footer, "Record", 336, 48, 128, 28, "LAP RECORD", C.Gold, C.Ink)
		local close = Kit.button({
			Name = "Close",
			Text = "CLOSE",
			Size = UDim2.fromOffset(116, 48),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -14, 0.5, 0),
			Color = C.Red,
			TextSize = 20,
			Radius = 12,
			ZIndex = 3,
			OnClick = onClose,
			Parent = footer,
		})
		local boost = Kit.frame({ Name = "RaceDay", Color = C.PanelDark, Radius = 10, Position = UDim2.fromOffset(RES_W - 24 - Body.RES_BOOST_W, 0), Size = UDim2.fromOffset(Body.RES_BOOST_W, RES_BOOST_H), ZIndex = 2, Parent = root })
		edge(boost, 3)
		boost.Visible = false
		local boostText = label(boost, "Text", "TRIPLE NEXT PRIZE", 12, 0, Body.RES_BOOST_W - 124, RES_BOOST_H, Kit.Fonts.Title, 16)
		local boostBuy = Kit.robuxButton({
			Name = "Buy",
			Price = nil, -- paintBoost writes the price
			Size = UDim2.fromOffset(96, 32),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -5, 0.5, 0),
			Color = Paint.ROBUX_BUTTON,
			TextSize = 16,
			Radius = 10,
			ZIndex = 3,
			OnClick = onBoost,
			Parent = boost,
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
			boost = boost,
			boostText = boostText,
			boostBuy = boostBuy,
		}
	end

	function Build.toast(gui: ScreenGui, scales: { UIScale }): ToastUi
		local holder = Instance.new("Frame")
		holder.Name = "ResultToastHolder"
		holder.BackgroundTransparency = 1
		holder.AnchorPoint = Vector2.new(1, 0)
		holder.Position = UDim2.new(1, -12, 0, TOAST_TOP)
		holder.Size = UDim2.fromOffset(TOAST_W, TOAST_H)
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		table.insert(scales, scale)
		local root = hudPanel({ Name = "ResultToast", Color = C.Panel, Radius = 12, Size = UDim2.fromOffset(TOAST_W, TOAST_H), Parent = holder })
		root.Visible = false
		local title = label(root, "Title", "", 12, 4, TOAST_W - 24, 20, Kit.Fonts.Title, 14, C.Yellow)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		-- the podium: a gold, silver and bronze position plate, the name, the time
		local names: { TextLabel } = {}
		local times: { TextLabel } = {}
		local plates: { Frame } = {}
		for i = 1, 3 do
			local y = 24 + (i - 1) * 18
			local plate = box(root, "Pos" .. i, 12, y + 1, 22, 16, Kit.positionColor(i), 4)
			plate.ZIndex = 3
			edge(plate, 2)
			label(plate, "Number", tostring(i), 0, 0, 22, 16, Kit.Fonts.Title, 14, C.Ink, Enum.TextXAlignment.Center).ZIndex = 4
			plates[i] = plate
			local n = label(root, "Name" .. i, "", 42, y, 114, 18, Kit.Fonts.BodyHeavy, 14)
			n.TextTruncate = Enum.TextTruncate.AtEnd
			names[i] = n
			times[i] = label(root, "Time" .. i, "", 158, y, 66, 18, Kit.Fonts.Number, 14, C.SubText, Enum.TextXAlignment.Right)
		end
		return { holder = holder, scale = scale, root = root, title = title, names = names, times = times, plates = plates }
	end

	-- The car picker: a centred Kit window (team-colour header, red X). It is a child of the gui, not
	-- the top stack (TopBar and Notify measure the stack). Its holder's UIScale and whole-pixel
	-- position are set by fitPicker; the cards are made on demand (makePickCard) and stacked by a
	-- list in the scrolling frame. The footer: WITHDRAW, a line of help, Race Day (Robux).
	function Build.picker(gui: ScreenGui, stripes: { Frame }, onClose: () -> (), onWithdraw: () -> (), onBoost: () -> (), onEnter: () -> ()): PickerUi
		local holder = Instance.new("Frame")
		holder.Name = "PickerHolder"
		holder.BackgroundTransparency = 1
		holder.Position = UDim2.fromOffset(0, PICK_TOP)
		holder.Size = UDim2.fromOffset(PICK_W, even(Body.PICK_LIST_Y + PICK_CARD_H + PICK_FOOT_GAP + PICK_FOOT_H + PICK_PAD))
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		local win = Kit.window({
			Name = "CarPicker",
			Title = "PICK YOUR CAR",
			Accent = myTeamColor(),
			HeaderHeight = PICK_HEAD_H,
			Radius = 16,
			OnClose = onClose,
			Size = UDim2.fromScale(1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = holder,
		})
		local root = win.root
		table.insert(stripes, win.header)
		root.Visible = false
		root.Active = true -- a tap between the cars lands on the panel, not the world behind it
		local close = assert(win.close, "the picker window has a close button")
		local caption = label(root, "Caption", "", PICK_SIDE, Body.PICK_INFO_Y, PICK_W - 2 * PICK_SIDE - 200, PICK_INFO_H, Kit.Fonts.Title, 18, C.Yellow)
		caption.TextTruncate = Enum.TextTruncate.AtEnd
		local count = label(root, "Count", "0:00", 0, 0, 84, PICK_INFO_H, Kit.Fonts.Number, 30, C.Text, Enum.TextXAlignment.Right)
		count.AnchorPoint = Vector2.new(1, 0)
		count.Position = UDim2.new(1, -PICK_SIDE, 0, Body.PICK_INFO_Y)
		local countCaption = label(root, "CountCaption", "CLOSES IN", 0, 0, 100, PICK_INFO_H, Kit.Fonts.Title, 16, C.Text, Enum.TextXAlignment.Right)
		countCaption.AnchorPoint = Vector2.new(1, 0)
		countCaption.Position = UDim2.new(1, -(PICK_SIDE + 84 + 8), 0, Body.PICK_INFO_Y)

		local list = Instance.new("ScrollingFrame")
		list.Name = "Cars"
		list.BackgroundTransparency = 1
		list.BorderSizePixel = 0
		list.Position = UDim2.fromOffset(PICK_SIDE - PICK_INSET, Body.PICK_LIST_Y - PICK_INSET)
		list.Size = UDim2.fromOffset(PICK_W - 2 * (PICK_SIDE - PICK_INSET), PICK_CARD_H + 2 * PICK_INSET)
		list.CanvasSize = UDim2.new()
		list.AutomaticCanvasSize = Enum.AutomaticSize.Y
		list.ScrollingDirection = Enum.ScrollingDirection.Y
		list.ScrollBarThickness = 6
		list.ScrollBarImageColor3 = C.Carbon
		list.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar -- cards narrow while it shows
		list.ZIndex = 3
		list.Parent = root
		Kit.padding(list, PICK_INSET)
		Kit.list(list, PICK_CARD_GAP)
		local empty = label(root, "Empty", "No car yet. Buy one on its pad in your paddock.", PICK_SIDE, Body.PICK_LIST_Y, PICK_W - 2 * PICK_SIDE, PICK_EMPTY_H, Kit.Fonts.Body, 18, C.SubText, Enum.TextXAlignment.Center)
		empty.TextWrapped = true
		empty.Visible = false

		local footer = Instance.new("Frame")
		footer.Name = "Footer"
		footer.BackgroundTransparency = 1
		footer.Position = UDim2.fromOffset(PICK_SIDE, Body.PICK_LIST_Y + PICK_CARD_H + PICK_FOOT_GAP)
		footer.Size = UDim2.fromOffset(PICK_W - 2 * PICK_SIDE, PICK_FOOT_H)
		footer.Parent = root
		-- The free action is the big green button, bottom right: ENTER RACE, then READY once
		-- entered. Robux stays small, blue and secondary on the left (only before you enter:
		-- WITHDRAW takes the left once you are in).
		local enter = Kit.button({
			Name = "Enter",
			Text = "ENTER RACE",
			Size = UDim2.fromOffset(168, 48),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Color = C.Green,
			TextSize = 20,
			Radius = 12,
			ZIndex = 3,
			OnClick = onEnter,
			Parent = footer,
		})
		local withdraw = Kit.button({
			Name = "Withdraw",
			Text = "WITHDRAW",
			Size = UDim2.fromOffset(128, 40),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Color = C.Red,
			TextSize = 18,
			Radius = 10,
			ZIndex = 3,
			OnClick = onWithdraw,
			Parent = footer,
		})
		withdraw.Visible = false
		local boost = Kit.robuxButton({
			Name = "RaceDay",
			Price = nil, -- paintPicker writes "x3 PRIZE <price>"
			Size = UDim2.fromOffset(136, 34),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Color = Paint.ROBUX_BUTTON,
			TextSize = 16,
			Radius = 10,
			ZIndex = 3,
			OnClick = onBoost,
			Parent = footer,
		})
		-- between the buttons; layoutPickerFooter moves it as the left button comes and goes
		local note = label(footer, "Note", "", 0, 0, 160, PICK_FOOT_H, Kit.Fonts.Body, 15, C.SubText)
		note.TextWrapped = true
		return {
			holder = holder,
			scale = scale,
			root = root,
			caption = caption,
			title = win.title,
			countCaption = countCaption,
			count = count,
			list = list,
			empty = empty,
			cards = {},
			footer = footer,
			note = note,
			withdraw = withdraw,
			enter = enter,
			boost = boost,
			close = close,
		}
	end
end

------------------------------------------------------------------------------------------------
-- Runtime state

type Clock = {
	mode: string?, -- "Plot" | "Race"
	path: TrackPath.Path?,
	vehicle: Model?,
	idx: number?,
	timing: boolean,
	lapStart: number, -- os.clock() at the last line crossing
	laps: number, -- laps completed in this stint
	progress: number,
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
local plotS3Best: { [string]: number } = {}
local plotLast: { [string]: any } = {} -- last lap / best for the plot panel, per track
local tagOverride: { text: string, color: Color3, untilAt: number }? = nil
local litNow = 0
local lightsOutAt = -math.huge
local beep: Sound? = nil
local lastBannerSecond = -1
local lastChipSecond = -1
local buttonReadyAt = 0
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
		part.Color = C.LampOn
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
		b.BackgroundColor3 = color or Paint.BOX_IDLE
		setText(t, sectorTime(seconds)) -- the box's place in the strip says which sector it is
		t.TextColor3 = if color then Kit.inkOn(color, t.TextSize) else C.Text
	else
		b.BackgroundColor3 = Paint.BOX_IDLE
		setText(t, "SECTOR " .. k)
		t.TextColor3 = C.SubText
	end
end

local function clearSectors()
	for k = 1, 3 do
		setSector(k, nil, nil)
	end
	sectorClearAt = nil
end

-- The delta pill's colour: purple a record, green faster or a personal best, yellow slower.
local function deltaColor(delta: number?, purple: boolean): Color3
	if purple then
		return C.SectorRecord
	end
	if delta == nil or delta < 0 then
		return C.SectorFaster
	end
	return C.SectorSlower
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

-- Plot lap bests are per track, whatever the vehicle (Services/Laps keys bestLaps by track id), so
-- the BEST on the lap panel stays put when you swap car.
local function trackKey(path: TrackPath.Path): string
	return path.track.id
end

-- The strip's tag; its dark well shows only with text in it.
local function setTag(lap: LapUi, text: string, color: Color3)
	setText(lap.tag, text)
	lap.tag.TextColor3 = color
	lap.tagWell.Visible = text ~= ""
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
			setTag(lap, override.text, override.color)
		else
			local pos = me and num(me.pos)
			setTag(lap, if pos then Format.ordinal(pos) else "", C.Text)
		end
		lap.strip.Visible = false
		lap.root.Size = UDim2.fromOffset(LAP_W, LAP_PANEL_H)
	else
		local path = clock.path
		setText(lap.title, if path then string.upper(path.track.name) else "")
		setText(lap.lapValue, tostring(clock.laps + 1))
		local key = if path then trackKey(path) else ""
		local last = plotLast[key]
		if override then
			setTag(lap, override.text, override.color)
		else
			local streak = last and num(last.streak) or 0
			setTag(lap, if streak > 0 then "CLEAN STREAK " .. streak else "", C.SubText)
		end
		lap.strip.Visible = true
		lap.root.Size = UDim2.fromOffset(LAP_W, SECTOR_Y + SECTOR_H)
	end
end

local function setLastBest(last: number?, deltaText: string?, dColor: Color3?, best: number?)
	local u = ui
	if not u then
		return
	end
	setText(u.lap.lastValue, if last then Format.lapTime(last) else "--:--.---")
	local d = deltaText or ""
	u.lap.delta.root.Visible = d ~= ""
	if d ~= "" then
		u.lap.delta.setText(d)
		u.lap.delta.setColor(dColor or C.SectorSlower)
	end
	u.lap.best.setText(if best then Format.lapTime(best) else "--:--.---")
	-- purple only once there is a best lap: an empty purple pill read like a record
	u.lap.best.setColor(if best then C.SectorRecord else C.PanelDark)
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
	else
		local path = clock.path
		local key = if path then trackKey(path) else ""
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
	clock.lastCross = -math.huge
end

-- RaceService stamps LapStart (server time of the current lap's start) on race crossings and at
-- lights out. The local detector resets the timer first for responsiveness; this pulls it onto
-- the server's clock so the live time matches the recorded one, and starts it if the local
-- detector missed the line (or the clock was reset mid-lap: back in the car after a respawn, a
-- new character).
local function onLapStart()
	local at = num(player:GetAttribute("LapStart"))
	if not at or clock.mode ~= "Race" then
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
		sectorClearAt = now + SECTOR_HOLD
	end
	clock.lapStart = now - math.max(0, age)
end

local function tickClock()
	local pos, vehicle = subject()
	local mode: string? = nil
	local path: TrackPath.Path? = nil
	if pos then
		local vmode = vehicle and vehicle:GetAttribute("Mode")
		if vmode == "Race" then
			path = circuitPath()
			mode = if path then "Race" else nil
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
		if mode == "Race" then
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
		-- Race: keep the last frame, so the distance covered while off in the scenery still
		-- counts on rejoining (RaceService's in-order progress does the same)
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
		sectorClearAt = now + SECTOR_HOLD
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
	local key = trackKey(path)
	local d = num(info.delta)
	-- a lap off the track (a cut included) pays but sets no best: no green or purple for it
	local clean = info.clean ~= false
	-- Laps flags the first lap on a layout as a record too, but only celebrates a beaten time
	local record = info.record == true and d ~= nil
	local dText = if record then "TRACK RECORD" elseif d then Format.delta(d) elseif clean then "PERSONAL BEST" else ""
	local dColor = if clean then deltaColor(d, record) else C.SectorSlower
	plotLast[key] = {
		time = t,
		best = num(info.best),
		deltaText = dText,
		deltaColor = dColor,
		streak = num(info.streak) or 0,
	}
	setLastBest(t, dText, dColor, num(info.best))
	if record or (clean and (d == nil or d < 0)) then
		flashPurple()
	end
	-- third sector from the lap time and the S2 split; like S1 and S2 (Services/Laps), the first
	-- one on a layout is green (nothing to beat yet) and one run off the track is no best
	local splits = info.sectors
	if type(splits) == "table" then
		local s2 = num(splits[2])
		if s2 and t > s2 then
			local s3 = t - s2
			local prev = plotS3Best[key]
			if clean then
				plotS3Best[key] = if prev then math.min(prev, s3) else s3
			end
			setSector(3, s3, if prev == nil then C.Green elseif clean and s3 < prev then C.Purple else C.Yellow)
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
	setSector(k, t, if d == nil then C.Green elseif d < 0 and info.clean ~= false then C.Purple else C.Yellow)
end

-- A plot lap that went round but was not counted: Laps has put the clean streak back to 0.
-- Also sent for a lap given up by leaving the plot, which the HUD sees first (the clock has left
-- Plot mode by then), so it clears the streak whatever the mode: Laps keeps one streak per player.
local function onPlotLapVoid()
	for _, last in plotLast do
		last.streak = 0
	end
	renderLapPanel()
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
		lamp.setOn(lit > 0 and col <= lit)
	end
end

-- The gantry beam's caption and colour: yellow for the sequence, green at lights out (dark ink).
function Trim.setBeam(lights: LightsUi, text: string, color: Color3)
	setText(lights.caption, text)
	for _, f in lights.beam do
		if f.BackgroundColor3 ~= color then
			f.BackgroundColor3 = color
		end
	end
	lights.caption.TextColor3 = Kit.inkOn(color, lights.caption.TextSize)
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
		Trim.setBeam(u.lights, "LIGHTS OUT", C.Green)
		if mine then
			playBeep(1.5)
		end
	elseif lit > 0 then
		Trim.setBeam(u.lights, "START SEQUENCE", C.Yellow)
		if mine then
			playBeep(1)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Timing tower

local function gapText(car: { [string]: any }, leader: { [string]: any }, length: number?): (string, Color3)
	if car.dnf == true then
		return "OUT", Paint.DIM_TEXT -- retired (the column is too narrow for the word)
	end
	if car == leader then
		Trim.prevGap = 0
		return if car.finished == true then "FINISH" else "LEADER", C.Text
	end
	local behind = (num(leader.distance) or 0) - (num(car.distance) or 0)
	if length and length > 0 and behind >= length and car.finished ~= true then
		local laps = math.floor(behind / length)
		return string.format("+%d LAP%s", laps, if laps > 1 then "S" else ""), C.SubText
	end
	local gap = num(car.gap)
	if gap then
		-- gaps are timed at the last line a car crossed while the order is by distance, so a car
		-- can show a hair less than the one ahead of it (or +0.000): the tower never counts down
		-- the order, each car is at least a thousandth behind the one in front
		gap = math.max(gap, Trim.prevGap + 0.001)
		Trim.prevGap = gap
		return Format.delta(gap), C.Text
	end
	return "", C.Text
end

-- A tower name that fits `width` px at 14 px: the whole name, else (TV style) the driver's
-- surname alone ("ASANTE-REID"), else the whole name cut with an ellipsis by the label.
local towerName: (string, number) -> string
do
	local NAME_FONT = Enum.Font.BuilderSansExtraBold -- Kit.Fonts.BodyHeavy, for measuring
	local fits: { [string]: string } = {} -- "<name>|<width>" -> the text shown

	local function wide(text: string): number
		return TextService:GetTextSize(text, 14, NAME_FONT, Vector2.new(4096, 4096)).X
	end

	function towerName(raw: string, width: number): string
		local key = raw .. "|" .. width
		local hit = fits[key]
		if hit then
			return hit
		end
		local full = string.upper(raw)
		local text = full
		if wide(full) > width then
			local last = string.match(full, "%S+$")
			if last and last ~= full and wide(last) <= width then
				text = last
			end
		end
		fits[key] = text
		return text
	end
end

-- The tower header: a plain team plate (the lap panel right beside it already shows LAP n/n, so
-- the tower does not repeat it); it calls out only FINAL LAP and the CHEQUERED FLAG.
local function towerTitle(leader: { [string]: any }?, total: number): string
	if not leader then
		return ""
	elseif leader.finished == true then
		return "CHEQUERED FLAG"
	end
	local lap = math.min((num(leader.lap) or 0) + 1, total)
	return if lap >= total and total > 1 then "FINAL LAP" else ""
end

local function renderTower(st: { [string]: any })
	local u = ui
	if not u then
		return
	end
	local tower = u.tower
	local cars = st.cars :: { { [string]: any } }
	local leader = cars[1]
	local total = math.max(1, num(st.laps) or 1)
	setText(tower.title, towerTitle(leader, total))
	Trim.prevGap = 0
	local nameMax = TOWER_W - 6 - TOWER_COL.GAP_W - 4 - TOWER_COL.NAME_X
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
		row.plate.setPosition(i)
		Trim.paintBand(row.band, row.band2, car.team)
		local gap, gapColor = gapText(car, leader, length)
		setText(row.gap, gap)
		-- your own row is yellow: dark ink on it
		row.gap.TextColor3 = if mine then C.Ink else gapColor
		row.name.TextColor3 = if mine then C.Ink elseif car.dnf == true then Paint.DIM_TEXT else C.Text
		row.chequer.Visible = car.finished == true
		local penalty = num(car.penalty) or 0
		local tag = row.tag
		if car.finished ~= true and penalty > 0 then
			tag.root.Visible = true
			tag.setColor(C.Yellow)
			tag.setText("+" .. Format.clock(penalty))
		elseif car.finished ~= true and fastestId == id then
			-- the race's fastest lap: purple, as on the lap panel
			tag.root.Visible = true
			tag.setColor(C.SectorRecord)
			tag.setText("BEST")
		else
			tag.root.Visible = false
		end
		-- the name takes the room the tag or chequer leave
		local nameW = nameMax
		if tag.root.Visible then
			nameW -= tag.root.Size.X.Offset + 4
		elseif row.chequer.Visible then
			nameW -= TOWER_COL.CHEQUER_W + 4
		end
		if row.nameW ~= nameW then
			row.nameW = nameW
			row.name.Size = UDim2.fromOffset(nameW, TOWER_ROW_H)
		end
		setText(row.name, towerName(str(car.name) or "?", nameW))
		-- position change flash (green gained, red lost); steady highlight for the local player
		local base = if mine then Paint.ROW_MINE else Paint.ROW_BG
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
				row.root.BackgroundColor3 = if before > i then Paint.GAIN else Paint.LOSS
				local t = TweenService:Create(row.root, FLASH, { BackgroundColor3 = base })
				row.flash = t
				t:Play()
			else
				row.root.BackgroundColor3 = base
			end
		end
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
				u.lap.delta.setText("FASTEST LAP")
				u.lap.delta.setColor(C.SectorRecord)
				u.lap.delta.root.Visible = true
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
		return if classified(a) then "CLASSIFIED" else "RETIRED", Paint.DIM_TEXT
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
-- On desktop the 14 px text never renders smaller (Kit.safeScale: full size, whole pixels)
-- unless the window is too small to hold the HUD at that scale.
local function viewFit(u: Ui): (number, Vector2, boolean)
	local camera = workspace.CurrentCamera
	local vp = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local area = u.gui.AbsoluteSize
	if area.X < 50 or area.Y < 50 then
		area = vp
	end
	local touch = UserInputService.TouchEnabled
	local s = math.clamp(math.min(vp.X / 1600, vp.Y / 920), 0.45, 1)
	if not touch then
		s = math.max(s, math.min(Kit.safeScale(s, SMALLEST_TEXT), area.X / DESKTOP_MIN_W, area.Y / DESKTOP_MIN_H))
	end
	return s, area, touch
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
	local h = even(math.clamp(math.ceil(TOUCH_TARGET / scale), size.Y, math.max(size.Y, room)))
	b.Size = UDim2.fromOffset(even(size.X * t / text), h)
end

-- A label drawn at `scale`: on touch its text grows towards TOUCH_TEXT px, never past `room`.
local function floorText(l: TextLabel, scale: number, touch: boolean, room: number)
	local text = builtText[l] or l.TextSize
	builtText[l] = text
	l.TextSize = if touch then math.clamp(math.ceil(TOUCH_TEXT / scale), text, math.max(text, room)) else text
end

-- The results card, centred on whole pixels. It fits the screen height (it grows with the grid);
-- on touch screens its buttons and timing rows keep the touch floor.
local function fitResults(u: Ui, s: number, area: Vector2, touch: boolean)
	local res = u.results
	local w, h = res.holder.Size.X.Offset, res.holder.Size.Y.Offset
	local fit = math.min((area.Y - 24) / math.max(1, h), (area.X - 24) / math.max(1, w))
	local scale = math.min(s, fit)
	-- on foot only: while seated the card shares the screen with DriveInput's toolbar and pedals
	if touch and not seated() then
		scale = math.clamp(fit, s, math.max(s, TOUCH_SCALE))
	end
	res.scale.Scale = scale
	res.holder.Position = UDim2.fromOffset(math.floor((area.X - w * scale) / 2), math.floor((area.Y - h * scale) / 2))
	floorButton(res.close, scale, touch, 76)
	floorButton(res.boostBuy, scale, touch, RES_BOOST_H - 6)
	floorText(res.boostText, scale, touch, RES_BOOST_H - 8)
	for _, head in res.heads do
		floorText(head, scale, touch, 22)
	end
	for _, row in res.rows do
		floorText(row.pos, scale, touch, 26)
		floorText(row.name, scale, touch, 26)
		floorText(row.time, scale, touch, 26)
		floorText(row.best, scale, touch, 26)
	end
end

-- The results card's Race Day strip: "x3 <price>", and the line says when a boost is waiting.
local function paintBoost(res: ResultsUi)
	local ready = Robux.boosts() > 0
	setText(res.boostText, if ready then "x3 PRIZE READY" else "TRIPLE NEXT PRIZE")
	res.boostText.TextColor3 = if ready then C.Gold else C.Text
	local text = Kit.robuxRich(Robux.price("RaceDay"))
	if res.boostBuy.Text ~= text then
		res.boostBuy.Text = text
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
		row.root.BackgroundColor3 = if isMine then Paint.ROW_MINE elseif i % 2 == 0 then Paint.ROW_ALT else Paint.ROW_BG
		row.plate.setPosition(num(a.pos) or i)
		Trim.paintBand(row.band, row.band2, teamById[a.id])
		row.name.Text = string.upper(a.name)
		row.name.TextColor3 = if isMine then C.Ink else C.Text
		local tText, tColor = resultTime(a, winnerTime, i == 1)
		row.time.Text = tText
		row.time.TextColor3 = if isMine then C.Ink else tColor
		local best = num(a.best)
		row.best.Text = if best then Format.lapTime(best) else ""
		-- the fastest lap reads white (purple text was too dark on the blue rows); its purple BEST
		-- badge marks it
		row.best.TextColor3 = if isMine then C.Ink elseif a.fastestLap == true then C.Text else C.SubText
		if a.newRecord == true then
			row.badge.Visible = true
			row.badge.BackgroundColor3 = C.Gold
			row.badgeText.Text = "RECORD"
			row.badgeText.TextColor3 = C.Carbon
		elseif a.fastestLap == true then
			row.badge.Visible = true
			row.badge.BackgroundColor3 = C.Purple
			row.badgeText.Text = "BEST"
			row.badgeText.TextColor3 = C.Text
		else
			row.badge.Visible = false
		end
	end
	local n = math.min(#awards, MAX_ROWS)
	local footerY = Body.RES_ROW_Y + n * RES_ROW_STEP + 6
	res.footer.Position = UDim2.fromOffset(24, footerY)
	res.footer.Visible = true
	local pos = num(mine.pos)
	res.myPos.Text = if classified(mine) and pos then tostring(pos) else "OUT" -- under the PLACE caption
	res.flBadge.Visible = mine.fastestLap == true
	res.recBadge.Visible = mine.newRecord == true
	local boostY = footerY + RES_FOOT_H + 10
	res.boost.Position = UDim2.fromOffset(RES_W - 24 - Body.RES_BOOST_W, boostY)
	res.boost.Visible = true
	paintBoost(res)
	-- the window fills its holder; an even height keeps its centre on a whole pixel
	res.holder.Size = UDim2.fromOffset(RES_W, even(boostY + RES_BOOST_H + 18))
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
	t.title.Text = "RESULT  ·  " .. string.upper(if ev then ev.name else "Grand Prix")
	local winner = awards[1]
	local winnerTime = winner and num(winner.time)
	for i = 1, 3 do
		local a = awards[i]
		t.plates[i].Visible = a ~= nil
		if a then
			t.names[i].Text = string.upper(a.name)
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

local function eventLine(): string
	local ev = eventOf(workspace:GetAttribute("RaceEvent"))
	local laps = num(workspace:GetAttribute("RaceLaps")) or (if ev then ev.laps else 0)
	return string.format("%s  ·  %d LAP%s", string.upper(if ev then ev.name else "Grand Prix"), laps, if laps == 1 then "" else "S")
end

------------------------------------------------------------------------------------------------
-- Car picker

-- Picker state in one table: this module sits near Luau's 200-register limit for top-level locals.
local Picker: {
	open: boolean,
	busy: string?, -- the car whose JoinRace is in flight
	-- The server's last answer (id = the car it accepted, nil = withdrawn), trusted for a moment
	-- because RaceEntered / RaceVehicle can replicate a little after the invoke returns.
	answer: { id: string?, untilAt: number }?,
	note: { text: string, color: Color3, untilAt: number }?,
	key: string, -- what the cards last showed: repaint only on a change
	count: number, -- cars at the last fit
	cardH: number,
	fitLap: boolean, -- the lap panel was on screen at the last fit
} = {
	open = false,
	busy = nil,
	answer = nil,
	note = nil,
	key = "",
	count = -1,
	cardH = PICK_CARD_H,
	fitLap = false,
}
local lastPickerSecond = -1

local function setPickerNote(text: string, color: Color3)
	Picker.note = { text = text, color = color, untilAt = os.clock() + PICK_NOTE_SHOW }
end

-- The car this player is entered with, or nil when not entered.
local function pickerChoice(): string?
	local answer = Picker.answer
	if answer then
		if os.clock() < answer.untilAt then
			return answer.id
		end
		Picker.answer = nil
	end
	return if entered() then str(player:GetAttribute("RaceVehicle")) else nil
end

-- The footer line sits between the left button (WITHDRAW once entered, else the small Race Day
-- button) and the big ENTER RACE / READY button, all of which the touch floor can widen.
local function layoutPickerFooter(p: PickerUi)
	local w = PICK_W - 2 * PICK_SIDE
	local left = if p.withdraw.Visible then p.withdraw elseif p.boost.Visible then p.boost else nil
	local x = if left then left.Size.X.Offset + 12 else 0
	local right = if p.enter.Visible then p.enter.Size.X.Offset + 12 else 0
	p.note.Position = UDim2.fromOffset(x, 0)
	p.note.Size = UDim2.fromOffset(math.max(40, w - x - right), PICK_FOOT_H)
end

-- Centred (whole pixels) in the room below the top stack's lap panel and clear of the timing tower
-- (both are normally hidden while entries are open, the tower always: it only shows once racing).
-- On touch screens the card keeps the 0.75 floor on foot, its cars and the header's X reach the
-- 44 px target, and a short screen shows fewer rows (the list scrolls) rather than running off
-- the bottom.
local function fitPicker(u: Ui, s: number, area: Vector2, touch: boolean)
	local p = u.picker
	local scale = if touch and not seated() then math.max(s, TOUCH_SCALE) else s
	local side = 16
	local tower = u.tower.root
	if tower.Visible then
		side = math.max(side, tower.AbsolutePosition.X - u.gui.AbsolutePosition.X + tower.AbsoluteSize.X + 8)
	end
	scale = math.max(0.3, math.min(scale, (area.X - 2 * side) / PICK_W))
	Picker.fitLap = shownState[u.lap.root] == true
	local top = PICK_TOP
	if Picker.fitLap then
		top += math.ceil(u.lap.root.Size.Y.Offset * u.stackScale.Scale) + 8
	end
	local room = area.Y - top - 16
	local cardH = if touch then even(math.max(PICK_CARD_H, math.ceil(TOUCH_TARGET / scale))) else PICK_CARD_H
	local n = math.max(0, Picker.count)
	local function listHeight(rows: number): number
		return if n == 0 then PICK_EMPTY_H else rows * (cardH + PICK_CARD_GAP) - PICK_CARD_GAP
	end
	local function height(rows: number): number
		return even(Body.PICK_LIST_Y + listHeight(rows) + PICK_FOOT_GAP + PICK_FOOT_H + PICK_PAD)
	end
	local rows = math.clamp(n, 1, PICK_ROWS)
	while rows > 1 and height(rows) * scale > room do
		rows -= 1
	end
	local h = height(rows)
	if h * scale > room then
		scale = math.max(0.3, room / h) -- not even one row fits at the floor: shrink
	end
	Picker.cardH = cardH
	p.scale.Scale = scale
	p.holder.Size = UDim2.fromOffset(PICK_W, h)
	p.holder.Position = UDim2.fromOffset(math.floor((area.X - PICK_W * scale) / 2), math.floor(top + math.max(0, (room - h * scale) / 2)))
	local listH = listHeight(rows)
	p.list.Size = UDim2.fromOffset(PICK_W - 2 * (PICK_SIDE - PICK_INSET), listH + 2 * PICK_INSET)
	p.footer.Position = UDim2.fromOffset(PICK_SIDE, Body.PICK_LIST_Y + listH + PICK_FOOT_GAP)
	for _, c in p.cards do
		c.root.Size = UDim2.new(1, 0, 0, cardH)
		floorText(c.name, scale, touch, 26)
		floorText(c.class, scale, touch, 20)
		floorText(c.speed, scale, touch, 26)
		floorText(c.tagText, scale, touch, 26)
	end
	floorText(p.caption, scale, touch, PICK_INFO_H)
	floorText(p.countCaption, scale, touch, 20)
	floorText(p.empty, scale, touch, 24)
	floorText(p.note, scale, touch, 18)
	floorButton(p.withdraw, scale, touch, PICK_FOOT_H)
	floorButton(p.enter, scale, touch, PICK_FOOT_H)
	floorButton(p.boost, scale, touch, PICK_FOOT_H)
	-- the header's red X: 42 px, on touch up to the target where the header has room
	local x = if touch then even(math.clamp(math.ceil(TOUCH_TARGET / scale), PICK_HEAD_H - 14, PICK_HEAD_H - 4)) else PICK_HEAD_H - 14
	p.close.Size = UDim2.fromOffset(x, x)
	p.close.Position = UDim2.new(1, -8, 0, (PICK_HEAD_H - x) // 2)
	layoutPickerFooter(p)
end

local function paintCard(c: PickCard)
	local look = c.look
	local selected = look == "Selected"
	local robux = look == "Robux"
	c.root.BackgroundColor3 = if selected then Paint.PICK_SELECTED elseif c.hover then Paint.PICK_HOVER else Paint.ROW_BG
	-- a Robux car keeps the plain outline: a green one read like the SELECTED card
	c.stroke.Color = if selected then C.Green elseif look == "Suggested" then C.Yellow else C.Outline
	c.tag.Visible = look ~= "None"
	if selected then
		c.tag.BackgroundColor3 = C.Green
		c.tagText.TextColor3 = C.Ink
		setText(c.tagText, "SELECTED")
	elseif look == "Suggested" then
		c.tag.BackgroundColor3 = C.Yellow
		c.tagText.TextColor3 = C.Ink
		setText(c.tagText, "FASTEST")
	elseif look == "Busy" then
		c.tag.BackgroundColor3 = C.PanelLight
		c.tagText.TextColor3 = C.Text
		setText(c.tagText, "...")
	elseif robux then
		c.tag.BackgroundColor3 = Paint.ROBUX_TAG
		c.tagText.TextColor3 = C.Text
		setText(c.tagText, Kit.robuxRich(c.price))
	end
	-- the Robux price is a plain, still tag (no shine, like the Shop and Offers)
end

local onPickCar: (string) -> ()
local onRobuxCar: (string) -> ()

-- One car: the whole card is the button. Its text hangs off the card's vertical centre, so a card
-- grown to the touch target stays balanced.
local function makePickCard(p: PickerUi, index: number): PickCard
	local root = Instance.new("TextButton")
	root.Name = "Car" .. index
	root.Text = ""
	root.AutoButtonColor = false
	root.BackgroundColor3 = Paint.ROW_BG
	root.BorderSizePixel = 0
	root.Size = UDim2.new(1, 0, 0, Picker.cardH)
	root.LayoutOrder = index
	root.ZIndex = 3
	Kit.corner(root, 12)
	local stroke = edge(root, 3)
	local name = label(root, "Name", "", 16, 0, 200, 28, Kit.Fonts.Title, 20)
	name.Position = UDim2.new(0, 16, 0.5, -26)
	name.Size = UDim2.new(1, -280, 0, 28)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local class = label(root, "Class", "", 16, 0, 200, 20, Kit.Fonts.Body, 16, C.Text)
	class.Position = UDim2.new(0, 16, 0.5, 4)
	class.Size = UDim2.new(1, -280, 0, 20)
	-- the top speed alone, centred (km/h already says what it is: no TOP SPEED caption)
	local speed = label(root, "Speed", "", 0, 0, 120, 28, Kit.Fonts.Number, 22, C.Text, Enum.TextXAlignment.Right)
	speed.AnchorPoint = Vector2.new(1, 0.5)
	speed.Position = UDim2.new(1, -140, 0.5, 0)
	local tag, tagText = pill(root, "Tag", 0, 0, 116, 32, "", C.Green, C.Ink)
	tag.AnchorPoint = Vector2.new(1, 0.5)
	tag.Position = UDim2.new(1, -12, 0.5, 0)
	tag.Visible = false
	local c: PickCard = {
		root = root,
		stroke = stroke,
		name = name,
		class = class,
		speed = speed,
		tag = tag,
		tagText = tagText,
		id = nil,
		pass = nil,
		price = nil,
		look = "None",
		hover = false,
	}
	-- hover only with a mouse: a tap fires MouseEnter without a matching MouseLeave
	root.MouseEnter:Connect(function()
		c.hover = not UserInputService.TouchEnabled
		paintCard(c)
	end)
	root.MouseLeave:Connect(function()
		c.hover = false
		paintCard(c)
	end)
	root.Activated:Connect(function()
		local pass = c.pass
		local id = c.id
		if pass then
			Kit.playClick()
			onRobuxCar(pass)
		elseif id then
			Kit.playClick()
			onPickCar(id)
		end
	end)
	root.Parent = p.list
	p.cards[index] = c
	return c
end

local function lookFor(id: string, chosen: string?, suggested: string?): PickLook
	if Picker.busy == id then
		return "Busy"
	elseif chosen == id then
		return "Selected"
	elseif suggested == id then
		return "Suggested"
	end
	return "None"
end

-- Fill the cards, fastest first: the entered car SELECTED, otherwise the fastest FASTEST; then the
-- Robux cars the player doesn't own, with their price (a tap prompts the pass). Returns the
-- number of owned cars and the entered car.
local function paintPicker(u: Ui): (number, string?)
	local p = u.picker
	local cars = ownedGround()
	local chosen = pickerChoice()
	local owned: { [string]: boolean } = {}
	local ids: { string } = {}
	for _, v in cars do
		owned[v.id] = true
		table.insert(ids, v.id)
	end
	local extras = Robux.cars(owned)
	local prices: { number? } = {}
	for j, v in extras do
		local price = Robux.price(v.pass or "")
		prices[j] = price
		table.insert(ids, "$" .. v.id .. "=" .. tostring(price))
	end
	local boostText = "x3 PRIZE " .. Kit.robuxRich(Robux.price("RaceDay"))
	local key = table.concat(ids, ",") .. "|" .. (chosen or "") .. "|" .. (Picker.busy or "") .. "|" .. boostText
	if key == Picker.key then
		return #cars, chosen
	end
	Picker.key = key
	local suggested = if chosen == nil and cars[1] then cars[1].id else nil
	local made = false
	local function card(i: number, v: Vehicles.Vehicle): PickCard
		local c = p.cards[i]
		if not c then
			c = makePickCard(p, i)
			made = true
		end
		c.id = v.id
		c.root.Visible = true
		setText(c.name, v.name)
		setText(c.class, Vehicles.className(v))
		setText(c.speed, kmh(v.vmax) .. " km/h")
		return c
	end
	for i, v in cars do
		local c = card(i, v)
		c.pass = nil
		c.price = nil
		c.look = lookFor(v.id, chosen, suggested)
		paintCard(c)
	end
	for j, v in extras do
		local c = card(#cars + j, v)
		c.pass = v.pass
		c.price = prices[j]
		c.look = "Robux"
		paintCard(c)
	end
	local total = #cars + #extras
	for i = total + 1, #p.cards do
		local c = p.cards[i]
		c.root.Visible = false
		c.id = nil
		c.pass = nil
	end
	p.list.Visible = total > 0
	p.empty.Visible = total == 0
	p.withdraw.Visible = chosen ~= nil
	p.boost.Visible = chosen == nil
	p.enter.Visible = chosen ~= nil or #cars > 0
	local enterText = if chosen ~= nil then "READY" else "ENTER RACE"
	if p.enter.Text ~= enterText then
		p.enter.Text = enterText
	end
	if p.boost.Text ~= boostText then
		p.boost.Text = boostText
	end
	if made or total ~= Picker.count then
		Picker.count = total
		fitPicker(u, viewFit(u))
	else
		layoutPickerFooter(p)
	end
	return #cars, chosen
end

-- Gamepad B closes the picker, as it does every other panel (above DriveInput's High + 100).
local PICKER_CLOSE_ACTION = "PaddockPickerClose"
local closePicker: () -> ()

local function bindPickerClose(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority(PICKER_CLOSE_ACTION, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				closePicker()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(PICKER_CLOSE_ACTION)
	end
end

function closePicker()
	Picker.open = false
	bindPickerClose(false)
	if player:GetAttribute("OpenPanel") == PANEL_NAME then
		player:SetAttribute("OpenPanel", nil)
	end
	local u = ui
	if u then
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(u.picker.root) then
			GuiService.SelectedObject = nil
		end
		setShown(u.picker.root, false)
	end
end

-- 10 Hz while open: countdown, cards and the footer line. Entries closing closes it.
local function renderPicker(u: Ui, s: string, now: number)
	if not Picker.open then
		return
	end
	if s ~= Races.States.Open then
		closePicker()
		return
	end
	local p = u.picker
	setText(p.caption, eventLine())
	local at = num(workspace:GetAttribute("RaceAt"))
	local left = if at then math.max(0, at - Races.ENTRIES_CLOSE_LEAD - now) else 0 -- to entries closing
	local second = math.ceil(left)
	if second ~= lastPickerSecond then
		lastPickerSecond = second
		p.count.Text = clockText(left)
		p.count.TextColor3 = if left <= 10 then C.Yellow else C.Text
	end
	if (shownState[u.lap.root] == true) ~= Picker.fitLap then
		fitPicker(u, viewFit(u))
	end
	local count, chosen = paintPicker(u)
	-- the footer line: the last answer for a few seconds, else what a tap does
	local note = Picker.note
	if note and os.clock() > note.untilAt then
		Picker.note = nil
		note = nil
	end
	if note then
		setText(p.note, note.text)
		p.note.TextColor3 = note.color
	else
		-- once entered, a waiting Race Day boost is the news
		local boosted = chosen ~= nil and Robux.boosts() > 0
		local idle = if count == 0
			then (if p.empty.Visible then "" else "No car yet? Buy one on a pad.")
			elseif boosted then "Race Day ready: prize x3"
			elseif chosen then "Tap a car to switch"
			else "Or tap a car"
		setText(p.note, idle)
		p.note.TextColor3 = if boosted then C.Gold else C.SubText
	end
end

local function repaintPicker()
	local u = ui
	if u then
		renderPicker(u, raceState(), serverNow())
	end
end

local function openPicker()
	local u = ui
	if not u or raceState() ~= Races.States.Open then
		return
	end
	local opening = not Picker.open
	if opening then
		Picker.open = true
		Picker.key = ""
		lastPickerSecond = -1
		u.picker.list.CanvasPosition = Vector2.zero
		bindPickerClose(true)
	end
	player:SetAttribute("OpenPanel", PANEL_NAME) -- after Picker.open: our own listener ignores it
	repaintPicker()
	setShown(u.banner.root, false) -- the picker takes the banner's place until it closes
	setShown(u.picker.root, true)
	if opening and UserInputService.GamepadEnabled then
		-- a controller starts on your fastest car, or on the X with none (never on a Robux card,
		-- where a press meant for the list would open a purchase prompt)
		local first = u.picker.cards[1]
		local own = first ~= nil and first.root.Visible and first.pass == nil
		GuiService.SelectedObject = if own and first then first.root else u.picker.close
	end
end

function onPickCar(id: string)
	-- already racing this car, or a pick is on its way
	if Picker.busy or pickerChoice() == id then
		return
	end
	local now = os.clock()
	if now < buttonReadyAt then
		return
	end
	buttonReadyAt = now + BUTTON_COOLDOWN
	local switching = pickerChoice() ~= nil
	Picker.busy = id
	repaintPicker()
	task.spawn(function()
		local ok, msg = invoke("JoinRace", id)
		Picker.busy = nil
		if ok then
			Picker.answer = { id = id, untilAt = os.clock() + 2 }
			local v = Vehicles.ById[id]
			local fallback = if switching and v then "You'll race the " .. v.name else "You're in! Get ready for the grid."
			setPickerNote(msg or fallback, C.Green)
		else
			setPickerNote(msg or "Couldn't enter this race.", C.Yellow)
		end
		repaintPicker()
	end)
end

-- A Robux car's card: the Shop prompts its pass (once bought it joins the cars above).
function onRobuxCar(pass: string)
	local now = os.clock()
	if now < buttonReadyAt then
		return
	end
	buttonReadyAt = now + BUTTON_COOLDOWN
	if not Robux.prompt(pass) then
		setPickerNote("The shop isn't ready yet. Try again in a moment.", C.Yellow)
		repaintPicker()
	end
end

-- Race Day (Robux): triples the prize of the next race. From the picker and the results card.
local function buyRaceDay()
	if not Robux.prompt("RaceDay") then
		setPickerNote("The shop isn't ready yet. Try again in a moment.", C.Yellow)
		repaintPicker()
	end
end

local function onWithdraw()
	local now = os.clock()
	if Picker.busy or now < buttonReadyAt then
		return
	end
	buttonReadyAt = now + BUTTON_COOLDOWN
	task.spawn(function()
		local ok, msg = invoke("LeaveRace")
		if ok then
			Picker.answer = { id = nil, untilAt = os.clock() + 2 }
		end
		setPickerNote(msg or (if ok then "You've withdrawn from the race" else "Couldn't withdraw."), if ok then C.SubText else C.Yellow)
		repaintPicker()
	end)
end

-- The banner's button: GO TO RACE (the server takes you to the hub, the race lobby on the infield
-- plaza, then the picker opens) or, once entered, CHANGE CAR (straight to the picker).
local function onBannerButton()
	local now = os.clock()
	if now < buttonReadyAt then
		return
	end
	buttonReadyAt = now + BUTTON_COOLDOWN
	if pickerChoice() ~= nil then
		openPicker()
		return
	end
	task.spawn(function()
		local ok, msg = invoke("GoToRace")
		if not ok then
			bannerNote = { text = msg or "Couldn't get you to the race.", untilAt = os.clock() + 4 }
			return
		end
		openPicker()
		if msg then
			setPickerNote(msg, C.SubText)
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Periodic refresh (10 Hz): banner, chip, overlays, panel modes

local bannerBouncing = false

local function refreshBanner(u: Ui, s: string, now: number)
	local open = s == Races.States.Open
	-- the picker carries the same event, laps and countdown, so it takes the banner's place; a big
	-- window (Shop, HQ, Rewards) covers it but for a sliver over its header, so it steps out then
	-- too, like the NEXT RACE chip, and comes back when the window closes
	setShown(u.banner.root, open and not Picker.open and not Trim.panelCovers())
	if not open then
		lastBannerSecond = -1
		return
	end
	local b = u.banner
	local line = eventLine()
	if b.title.Text ~= line then
		b.title.Text = line
		b.title.TextSize = fitSize(line, 22, 14, BANNER_TEXT_W)
	end
	-- Once entered, the car is the server's (RaceVehicle); before that, the picker's suggestion.
	local chosen = pickerChoice()
	local joined = chosen ~= nil
	local car: Vehicles.Vehicle? = if chosen then Vehicles.ById[chosen] else ownedGround()[1]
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
		if joined then
			sub = "Entered in your " .. (if car then car.name else "car")
		elseif car then
			sub = "Your fastest: " .. car.name
		else
			sub = "Buy a bike or a car on its pad to race"
		end
		-- the entrant count only when the whole line fits (a long car name keeps its full name)
		if entrants and entrants > 0 then
			local more = sub .. string.format("  ·  %d entered", entrants)
			if TextService:GetTextSize(more, 14, Enum.Font.BuilderSansBold, Vector2.new(4096, 4096)).X <= BANNER_TEXT_W then
				sub = more
			end
		end
	end
	setText(b.sub, sub)
	setText(b.caption, if joined then "YOU'RE IN" else "RACE OPEN")
	local plateColor = if joined then C.Green else C.Yellow
	if b.plate.plate.BackgroundColor3 ~= plateColor then
		b.plate.setColor(plateColor)
	end
	-- GO TO RACE stays live without a car: the picker then says how to get one. It bounces until
	-- you're entered (attention restarts its phase, so only on a change).
	if joined then
		styleButton(b.button, "CHANGE CAR", C.Blue, true)
	else
		styleButton(b.button, "GO TO RACE", C.Green, true)
	end
	if bannerBouncing == joined then
		bannerBouncing = not joined
		if bannerBouncing then
			Kit.attention(b.button, "bounce")
		else
			Kit.stopAttention(b.button, "bounce")
		end
	end
	local at = num(workspace:GetAttribute("RaceAt"))
	local left = if at then math.max(0, at - Races.ENTRIES_CLOSE_LEAD - now) else 0 -- to entries closing
	local second = math.ceil(left)
	if second ~= lastBannerSecond then
		lastBannerSecond = second
		b.count.Text = clockText(left)
		b.count.TextColor3 = if left <= 10 then C.Yellow else C.Text
	end
end

-- The chip's width: the caption's plate (its rake just past the caption), the lamps (Idle), then
-- the value, capped at CHIP_MAX_W (the caption gives way). The value is measured with its digits
-- as zeros, so a ticking countdown never nudges the chip.
local chipShape = ""
Body.CHIP_FACE_IN = math.ceil((CHIP_H - CHIP_LIP) / 2 * math.tan(math.rad(Kit.RAKE))) + 4 -- the plate face stops this far left of the rake
local CHIP_PAST_RAKE = 19 -- the rake's top, its outline and a gap: px from the plate width to what follows
local function fitChip(chip: ChipUi)
	local cap = chip.caption.Text
	local lamps = chip.lamps.root.Visible
	local shape = string.gsub(chip.value.Text, "%d", "0")
	local sig = cap .. "|" .. shape .. "|" .. tostring(lamps)
	if sig == chipShape then
		return
	end
	chipShape = sig
	local pad, gap = 12, 10
	local vw = textW(shape, CHIP_VALUE) + 2
	local lampsW = if lamps then chip.lamps.root.Size.X.Offset + gap else 0
	local rest = CHIP_PAST_RAKE + lampsW + vw + 14 -- right of the plate width
	local cw = math.max(0, math.min(textW(cap, CHIP_CAPTION) + 2, CHIP_MAX_W - rest - pad - Body.CHIP_FACE_IN - 2))
	local plateW = pad + cw + Body.CHIP_FACE_IN + 2
	chip.plate.setWidth(plateW)
	local x = plateW + CHIP_PAST_RAKE
	chip.lamps.root.Position = UDim2.fromOffset(x, chip.lamps.root.Position.Y.Offset)
	chip.value.Position = UDim2.fromOffset(x + lampsW, 0)
	chip.value.Size = UDim2.fromOffset(vw, CHIP_H - CHIP_LIP)
	chip.holder.Size = UDim2.fromOffset(even(plateW + rest), CHIP_H)
end

-- The chip's caption plate: yellow for NEXT RACE, red while a race is live (ink to match).
function Trim.setChipPlate(chip: ChipUi, color: Color3)
	if Trim.chipPlateColor == color then
		return
	end
	Trim.chipPlateColor = color
	chip.plate.setColor(color)
	chip.caption.TextColor3 = Kit.inkOn(color, CHIP_CAPTION)
end

-- The big windows that reach the top-right corner (Shop, HQ, Rewards): the chip steps out while one
-- is open, so no cut-off caption or lamps peek out beside its red X.
Trim.COVERING = { Shop = true, Tablet = true, Rewards = true } :: { [string]: boolean }
function Trim.panelCovers(): boolean
	local open = player:GetAttribute("OpenPanel")
	return type(open) == "string" and Trim.COVERING[open] == true
end

local function refreshChip(u: Ui, s: string, now: number, mine: boolean)
	local chip = u.chip
	local live = s == Races.States.Grid or s == Races.States.Lights or isRacing(s)
	local show = ((s == Races.States.Idle) or (live and not mine)) and not Trim.panelCovers()
	setShown(chip.root, show)
	if not show then
		lastChipSecond = -1
		return
	end
	if s == Races.States.Idle then
		setText(chip.caption, "NEXT RACE")
		Trim.setChipPlate(chip, C.Yellow)
		chip.lamps.root.Visible = true
		local at = num(workspace:GetAttribute("RaceAt"))
		local left = if at then math.max(0, at - now) else 0
		local second = math.ceil(left)
		if second ~= lastChipSecond then
			lastChipSecond = second
			chip.value.Text = clockText(left)
			-- the start lamps: one a minute over the last five minutes, all five in the last
			chip.lamps.setLit(Kit.lampsFor(second))
		end
	else
		lastChipSecond = -1
		local ev = eventOf(workspace:GetAttribute("RaceEvent"))
		setText(chip.caption, "LIVE  ·  " .. string.upper(if ev then ev.name else "Grand Prix"))
		Trim.setChipPlate(chip, C.Red)
		chip.lamps.root.Visible = false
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
	fitChip(chip)
end

-- The rivals' in-world name tags (GhostCars: a BillboardGui "Tag" on each model's root, the AI
-- rivals' in workspace.GhostCars and the other players' race cars' in workspace.Vehicles) hide
-- while they would draw right under the start-lights gantry, so no half-covered name pokes out
-- below it. GhostCars.nameTag sizes each tag to its name and may lift it a row (SizeOffset) off
-- another tag; every size here is read off the tag itself.
local TAG_FOLDERS = { "GhostCars", "Vehicles" }
Trim.hiddenTags = {} :: { [BillboardGui]: boolean }
function Trim.tagsUnderGantry(panel: GuiObject?)
	local cam = workspace.CurrentCamera
	if panel and panel.Visible and cam then
		local p0, size = panel.AbsolutePosition, panel.AbsoluteSize
		for _, name in TAG_FOLDERS do
			local folder = workspace:FindFirstChild(name)
			for _, model in if folder then folder:GetChildren() else {} do
				local root = if model:IsA("Model") then model.PrimaryPart else nil
				local tag = root and root:FindFirstChild("Tag")
				if root and tag and tag:IsA("BillboardGui") then
					-- screen point (gui space, as AbsolutePosition is), not the viewport point
					local at, onScreen = cam:WorldToScreenPoint(root.Position + tag.StudsOffsetWorldSpace)
					local tw, th = tag.Size.X.Offset, tag.Size.Y.Offset
					local cy = at.Y - tag.SizeOffset.Y * th
					local under = onScreen
						and at.X + tw / 2 > p0.X
						and at.X - tw / 2 < p0.X + size.X
						and cy + th / 2 > p0.Y
						and cy - th / 2 < p0.Y + size.Y + 6
					if under ~= (Trim.hiddenTags[tag] == true) then
						tag.Enabled = not under
						Trim.hiddenTags[tag] = if under then true else nil
					end
				end
			end
		end
	elseif next(Trim.hiddenTags) ~= nil then
		for tag in Trim.hiddenTags do
			tag.Enabled = true
		end
		table.clear(Trim.hiddenTags)
	end
end

local function refreshLights(u: Ui, s: string, mine: boolean)
	local recentOut = os.clock() - lightsOutAt < LIGHTS_OUT_SHOW
	local show = mine and (s == Races.States.Grid or s == Races.States.Lights or recentOut)
	setShown(u.lights.root, show)
	Trim.tagsUnderGantry(if show then u.lights.root else nil)
	if show and not recentOut and litNow <= 0 then
		Trim.setBeam(u.lights, if s == Races.States.Grid then "FORMING THE GRID" else "START SEQUENCE", C.Yellow)
	end
end

-- Entrants only: the tower slides the TopBar menu out of that corner, so a player who sat the race
-- out keeps their cash and menu (they get the LIVE lap chip instead).
local function refreshTower(u: Ui, s: string, mine: boolean)
	local st = standings
	local current = num(workspace:GetAttribute("RaceId"))
	local show = mine and isRacing(s) and st ~= nil and os.clock() - standingsAt < 5 and (current == nil or st.raceId == current)
	if show and not u.tower.root.Visible and st then
		renderTower(st)
	end
	setShown(u.tower.root, show, true)
end

local function decideLapMode(s: string): string?
	local current = num(workspace:GetAttribute("RaceId"))
	local me = race.me
	-- a driver whose race is over (retired, quit, disqualified, or took the flag) and back on their
	-- own plot gets the plot lap panel, not RETIRED / FINISHED until the results; one let go at the
	-- leaderboards past the flag (RaceFinished) gets neither: the side menu has that corner back
	local done = me ~= nil and (me.dnf == true or me.finished == true)
	local letGo = current ~= nil and player:GetAttribute("RaceFinished") == current
	if me and isRacing(s) and (current == nil or race.raceId == current) and not (done and (clock.mode == "Plot" or letGo)) then
		return "Race"
	end
	if clock.mode == "Plot" and clock.timing then
		return "Plot"
	end
	return nil
end

-- QUIT RACE (top right, on the grid or racing, still running): the first tap arms it (CONFIRM
-- QUIT), a second within QUIT_ARM seconds retires you (the server removes the race car and sends
-- you home).
local QUIT_ARM = 3
local quitArmedUntil = 0
local quitBusy = false

local function onQuit()
	local now = os.clock()
	if quitBusy or now < buttonReadyAt then
		return
	end
	if now > quitArmedUntil then
		quitArmedUntil = now + QUIT_ARM
		local u = ui
		if u then
			u.quit.Text = "CONFIRM QUIT"
		end
		return
	end
	quitArmedUntil = 0
	quitBusy = true
	buttonReadyAt = now + BUTTON_COOLDOWN
	task.spawn(function()
		local ok, msg = invoke("LeaveRace")
		quitBusy = false
		if not ok and msg then
			tagOverride = { text = msg, color = C.Yellow, untilAt = os.clock() + 3 }
		end
	end)
end

-- QUIT RACE rides the chip's UIScale, which stays at the bare view fit while seated on a touch
-- screen (0.45 on a phone: a 63 x 14 px pill with 6 px text). On touch it is sized in screen px
-- instead, and while your own race hides the chip it takes the chip's slot, so it ends above
-- DriveInput's pedal cluster (GEAR + and GAS start about 100 px down a small phone).
local QUIT_W, QUIT_H, QUIT_TEXT = 140, 32, 14 -- design size (desktop)
local QUIT_TOUCH_W, QUIT_TOUCH_H, QUIT_TOUCH_TEXT = 140, 36, 16 -- screen px on touch
local quitInSlot = false -- your race hides the chip: QUIT RACE sits in its slot (touch)

local function placeQuit(u: Ui)
	local q = u.quit
	local size: UDim2, text: number, pos: UDim2
	if UserInputService.TouchEnabled then
		local k = 1 / math.max(u.chip.scale.Scale, 0.05)
		size = UDim2.fromOffset(even(QUIT_TOUCH_W * k), even(QUIT_TOUCH_H * k))
		text = math.ceil(QUIT_TOUCH_TEXT * k)
		pos = if quitInSlot then UDim2.fromScale(1, 0) else UDim2.new(1, 0, 1, 10)
	else
		size = UDim2.fromOffset(QUIT_W, QUIT_H)
		text = QUIT_TEXT
		pos = UDim2.new(1, 0, 1, 10)
	end
	if q.Size ~= size then
		q.Size = size
	end
	if q.TextSize ~= text then
		q.TextSize = text
	end
	if q.Position ~= pos then
		q.Position = pos
	end
end

local function refreshQuit(u: Ui, s: string, mine: boolean)
	-- in your own race (grid, lights, racing) the chip is hidden (refreshChip)
	if quitInSlot ~= mine then
		quitInSlot = mine
		placeQuit(u)
	end
	local me = race.me
	local running = mine and me ~= nil and me.finished ~= true and me.dnf ~= true
	-- a safety net: sitting in a race car the server has not let go of (no RaceDone, so E is
	-- refused) always offers QUIT RACE, whatever the standings say
	local car = drivenVehicle()
	local held = car ~= nil and car:GetAttribute("Mode") == "Race" and car:GetAttribute("RaceDone") ~= true
	local on = (running or held) and (s == Races.States.Grid or s == Races.States.Lights or isRacing(s))
	u.quit.Visible = on
	if not on then
		quitArmedUntil = 0
	end
	if os.clock() > quitArmedUntil and u.quit.Text ~= "QUIT RACE" then
		u.quit.Text = "QUIT RACE"
	end
end

local function refresh()
	local u = ui
	if not u then
		return
	end
	local s = raceState()
	local now = serverNow()
	local current = num(workspace:GetAttribute("RaceId"))
	-- past the flag and let go at the leaderboards (RaceFinished, Races.held): watched like anyone
	-- else's race (the LIVE lap chip, no tower), so the side menu comes back in that corner; the
	-- results card still comes (it follows the awards, not this)
	local letGo = current ~= nil and player:GetAttribute("RaceFinished") == current
	local mine = not letGo and (entered() or (race.me ~= nil and current ~= nil and race.raceId == current))
	renderPicker(u, s, now) -- first: entries closing closes it before the banner looks
	refreshBanner(u, s, now)
	refreshChip(u, s, now, mine)
	refreshLights(u, s, mine)
	refreshQuit(u, s, mine)
	refreshTower(u, s, mine)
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

-- Roblox's chat window opens in the top right (Main.client), right over the next-race pill and the
-- podium toast. On a desktop screen they drop below the chat window and its input bar while those
-- show (owner, 2026-11-23: chat top right, not middle right). The pill's home is 64 px down.
local CHIP_TOP = 64
local CHAT_GAP = 10
local chatDrop = 0 -- px the top-right panels move down for the chat

-- The legacy chat's window (a place whose ChatVersion is still LegacyChatService), placed top
-- right by Main: its bottom edge in screen pixels, or nil when it is not showing.
local function legacyChatBottom(): number?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local gui = pg and pg:FindFirstChild("Chat")
	if not (gui and gui:IsA("ScreenGui") and gui.Enabled) then
		return nil
	end
	local frame = gui:FindFirstChild("Frame")
	if not (frame and frame:IsA("GuiObject") and frame.Visible and frame.AbsoluteSize.Y > 0) then
		return nil
	end
	local bottom = frame.AbsolutePosition.Y + frame.AbsoluteSize.Y
	return if gui.IgnoreGuiInset then bottom else bottom + GuiService:GetGuiInset().Y
end

-- The bottom of the chat window and its input bar, in screen px (this gui ignores the top-bar
-- inset; the chat's AbsolutePosition is measured below it). nil when no chat window shows;
-- the legacy chat when TextChatService has no window.
local function chatBottom(): number?
	local win = TextChatService:FindFirstChildOfClass("ChatWindowConfiguration")
	if not (win and win.Enabled and win.AbsoluteSize.Y > 0) then
		return legacyChatBottom()
	end
	local bottom = win.AbsolutePosition.Y + win.AbsoluteSize.Y
	local bar = TextChatService:FindFirstChildOfClass("ChatInputBarConfiguration")
	if bar and bar.Enabled and bar.AbsoluteSize.Y > 0 then
		bottom = math.max(bottom, bar.AbsolutePosition.Y + bar.AbsoluteSize.Y)
	end
	local inset = GuiService:GetGuiInset()
	return bottom + inset.Y
end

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
	local panelScale = if touch then topFit(u.chip.holder.Size.X.Offset) else s -- the pill's fitted width
	u.stackScale.Scale = panelScale
	u.stack.Position = UDim2.fromOffset(math.floor((area.X - STACK_W * panelScale) / 2), CHIP_TOP)
	-- the chip and the podium toast share the top right with DriveInput's pedals while seated
	local onFoot = not seated()
	local chipScale = if touch and onFoot then panelScale else s
	u.chip.scale.Scale = chipScale
	placeQuit(u)
	u.toast.scale.Scale = if touch and onFoot then topFit(TOAST_W) else s
	floorButton(u.banner.button, panelScale, touch, BANNER_H - 8)
	fitResults(u, s, area, touch)
	fitPicker(u, s, area, touch)
	-- the tower: on touch screens higher up and as large as the room above the drive controls
	-- allows (up to the touch floor of the top panels, not the bare view fit: 0.58 on a phone)
	local top, towerScale = TOWER_TOP, s
	if touch then
		top = TOWER_TOP_TOUCH
		towerScale = math.clamp((vp.Y * TOUCH_CONTROLS_TOP - top - 8) / TOWER_H, 0.3, math.max(s, TOUCH_SCALE))
	end
	u.tower.root.Position = UDim2.fromOffset(12, top)
	u.tower.scale.Scale = towerScale
	-- the podium toast: on touch screens it would sit under DriveInput's pedal cluster (top
	-- right, ending 62 % down, drawn above this gui), so it moves up into the chip's slot (the
	-- chip is hidden in Results, which outlasts the toast)
	-- on a desktop screen both drop below an open chat window (touch layouts keep their slots)
	local drop = if touch then 0 else chatDrop
	u.chip.holder.Position = UDim2.new(1, -12, 0, CHIP_TOP + drop)
	u.toast.holder.Position = UDim2.new(1, -12, 0, (if touch then TOAST_TOP_TOUCH else TOAST_TOP) + drop)
end

-- Follows the chat window (it opens, closes and resizes on its own; its size has no change signal
-- worth trusting), refitting only when the drop changes.
local function followChat()
	task.spawn(function()
		while true do
			local bottom = chatBottom()
			local drop = if bottom then math.max(0, math.ceil(bottom + CHAT_GAP - CHIP_TOP)) else 0
			if drop ~= chatDrop then
				chatDrop = drop
				fitScales()
			end
			task.wait(0.25)
		end
	end)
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
	stack.Position = UDim2.fromOffset(0, 64) -- below the Roblox topbar strip, level with the chip; fitScales centres it
	stack.Size = UDim2.fromOffset(STACK_W, 560)
	stack.Parent = gui
	local stackScale = Instance.new("UIScale")
	stackScale.Parent = stack
	table.insert(scales, stackScale)
	Kit.list(stack, 8, false, Enum.HorizontalAlignment.Center)

	local lap = Build.lap(stack, stripes)
	local lights = Build.lights(stack)
	local banner = Build.banner(stack, onBannerButton)
	local chip = Build.chip(gui, scales)
	local tower = Build.tower(gui, stripes)
	local results = Build.results(gui, stripes, scales, hideResults, buyRaceDay)
	local toast = Build.toast(gui, scales)
	-- ENTER RACE enters your fastest car (the SUGGESTED one); READY, once entered, closes the picker
	local picker = Build.picker(gui, stripes, closePicker, onWithdraw, buyRaceDay, function()
		if pickerChoice() ~= nil then
			closePicker()
			return
		end
		local first = ownedGround()[1]
		if first then
			onPickCar(first.id)
		end
	end)
	-- top right, under the next-race pill (it rides the pill's holder and scale)
	local quit = Kit.button({
		Name = "QuitRace",
		Text = "QUIT RACE",
		Size = UDim2.fromOffset(140, 32),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 1, 10),
		Color = C.Red,
		TextSize = 14,
		Radius = 8,
		OnClick = onQuit,
		Parent = chip.holder,
	})
	quit.Visible = false

	gui.Parent = player:WaitForChild("PlayerGui")
	return {
		gui = gui,
		scales = scales,
		stack = stack,
		stackScale = stackScale,
		stripes = stripes,
		lap = lap,
		lights = lights,
		banner = banner,
		chip = chip,
		tower = tower,
		results = results,
		toast = toast,
		picker = picker,
		quit = quit,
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
	followChat()
	built.chip.holder:GetPropertyChangedSignal("Size"):Connect(fitScales) -- fitChip resized the pill
	-- a font that finished loading after the pill was sized changes the caption's bounds: refit
	local chipUi = built.chip
	chipUi.caption:GetPropertyChangedSignal("TextBounds"):Connect(function()
		chipShape = ""
		fitChip(chipUi)
	end)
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
	Net.event("Lap").OnClientEvent:Connect(onPlotLap)
	Net.event("Sector").OnClientEvent:Connect(onPlotSector)
	Net.event("LapVoid").OnClientEvent:Connect(onPlotLapVoid)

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
	player:GetAttributeChangedSignal("RaceFinished"):Connect(refresh)
	player:GetAttributeChangedSignal("RaceVehicle"):Connect(refresh) -- the picker's SELECTED card
	player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		local open = player:GetAttribute("OpenPanel")
		if Picker.open and open ~= nil and open ~= PANEL_NAME then
			closePicker() -- another panel opened
		end
	end)
	player:GetAttributeChangedSignal("LapStart"):Connect(onLapStart)
	State.Changed:Connect(function(key: string)
		if key == "raceBoosts" then
			local u = ui
			if u and shownState[u.results.root] then
				paintBoost(u.results)
			end
		end
		if key == "derived" or key == "passes" or key == "raceBoosts" then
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
