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
--   * Start lights: a small row of five lamps for entrants while they light in sequence, and the
--     world's RaceLight parts (tag RaceLight, attribute Index) for everyone.
--   * Timing tower (left edge) for entrants during Racing / Finishing: five rows (UI/RaceCalm
--     towerRows: the leader and the run around you), position, team swatch, name (the surname
--     alone when the whole name is too long) and gap.
--   * Lap panel (a compact strip, top centre): race laps and the owner's plot laps (Lap / Sector
--     events), with sector boxes and a purple flash on a race-fastest lap. In a race the sector
--     slot under it is left free for PitHud's tyre gauge.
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
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Vehicles = require(Shared.Config.Vehicles)
local Sounds = require(Shared.Config.Sounds)
local World = require(Shared.Config.World)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local RaceCalm = require(script.Parent.RaceCalm)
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
-- The racing trim and the panels' sizes: RaceHudParts/Layout.
local Layout = require(script.Parent.RaceHudParts.Layout)
local Paint = Layout.Paint
local TOWER_W = Layout.TOWER_W
local TOWER_ROW_H = Layout.TOWER_ROW_H
local TOWER_COL = Layout.TOWER_COL
local TOWER_H = Layout.TOWER_H
local TOWER_TOP = Layout.TOWER_TOP
local TOWER_TOP_TOUCH = Layout.TOWER_TOP_TOUCH
local TOUCH_CONTROLS_TOP = Layout.TOUCH_CONTROLS_TOP
local TOAST_SHOW = Layout.TOAST_SHOW
local TOAST_TOP = Layout.TOAST_TOP
local TOAST_TOP_TOUCH = Layout.TOAST_TOP_TOUCH
local TOUCH_SCALE = Layout.TOUCH_SCALE
local TOUCH_TARGET = Layout.TOUCH_TARGET
local TOUCH_TEXT = Layout.TOUCH_TEXT
local SMALLEST_TEXT = Layout.SMALLEST_TEXT
local DESKTOP_MIN_W = Layout.DESKTOP_MIN_W
local DESKTOP_MIN_H = Layout.DESKTOP_MIN_H
local LAP_W = Layout.LAP_W
local TOAST_W = Layout.TOAST_W
local STACK_W = Layout.STACK_W
local MAX_ROWS = Layout.MAX_ROWS
local BUTTON_COOLDOWN = Layout.BUTTON_COOLDOWN
local LAP_PANEL_H = Layout.LAP_PANEL_H
local SECTOR_Y = Layout.SECTOR_Y
local SECTOR_H = Layout.SECTOR_H
local CHIP_H = Layout.CHIP_H
local CHIP_LIP = Layout.CHIP_LIP
local CHIP_MAX_W = Layout.CHIP_MAX_W
local CHIP_CAPTION = Layout.CHIP_CAPTION
local CHIP_VALUE = Layout.CHIP_VALUE
local BANNER_H = Layout.BANNER_H
local BANNER_TEXT_W = Layout.BANNER_TEXT_W
local RES_W = Layout.RES_W
local Body = Layout.Body
local RES_ROW_STEP = Layout.RES_ROW_STEP
local RES_FOOT_H = Layout.RES_FOOT_H
local RES_BOOST_H = Layout.RES_BOOST_H
local PANEL_NAME = Layout.PANEL_NAME
local FLASH = Layout.FLASH

local TICK = 0.1 -- lap clock / countdown rate
local WRAP_WINDOW = 18 -- frames either side of the line that count as "at the line" (Laps counts any wrapped step)
local LOST_MARGIN = 2.5 -- track widths off the centreline before the local clock stops
local MIN_PROGRESS = 0.9 -- fraction of the lap covered in order before a crossing completes it (Laps)
local SAME_CROSSING = 2 -- seconds: a second report of a crossing this soon is the same crossing
local SECTOR_HOLD = 3 -- seconds the last lap's sectors stay up after the line
local RESULT_SHOW = Races.RESULTS_SECONDS + 4

-- Small helpers, show / hide and the Robux shortcuts: RaceHudParts/Helpers.
local Helpers = require(script.Parent.RaceHudParts.Helpers)
local num = Helpers.num
local str = Helpers.str
local Trim = Helpers.Trim
local myTeamColor = Helpers.myTeamColor
local clockText = Helpers.clockText
local liveTime = Helpers.liveTime
local sectorTime = Helpers.sectorTime
local setText = Helpers.setText
local serverNow = Helpers.serverNow
local raceState = Helpers.raceState
local eventOf = Helpers.eventOf
local entered = Helpers.entered
local isRacing = Helpers.isRacing
local circuitPath = Helpers.circuitPath
local ownedGround = Helpers.ownedGround
local shownState = Helpers.shownState
local setShown = Helpers.setShown
local Robux = Helpers.Robux

-- The UI types and the panel builders: RaceHudParts/Build.
local Builders = require(script.Parent.RaceHudParts.Build)
type ChipUi = Builders.ChipUi
type LapUi = Builders.LapUi
type ResultsUi = Builders.ResultsUi
type Ui = Builders.Ui
local even = Builders.even
local textW = Builders.textW
local fitSize = Builders.fitSize
local Build = Builders.Build

local ui: Ui? = nil
-- (the car picker, RaceHudParts/Picker, reads it here)
local function currentUi(): Ui?
	return ui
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
local beep: Sound? = nil
local lastBannerSecond = -1
local lastChipSecond = -1
local buttonReadyAt = 0
local resultsToken = 0
local toastToken = 0
local tickAccum = 0

-- The shared button cooldown, for the car picker's buttons too (RaceHudParts/Picker).
local function buttonCooling(now: number): boolean
	return now < buttonReadyAt
end

local function startButtonCooldown(now: number)
	buttonReadyAt = now + BUTTON_COOLDOWN
end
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
	-- all dark at lights out (lit -1): the go; refreshLights takes the pill away at once
	u.lights.lamps.setLit(math.max(lit, 0))
	if lit == -1 then
		if mine then
			playBeep(1.5)
		end
		setShown(u.lights.root, false)
	elseif lit > 0 then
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
	local myPos: number? = nil
	for i, car in cars do
		if car.id == MY_ID then
			myPos = i
			break
		end
	end
	local shown = RaceCalm.towerRows(#cars, myPos, #tower.rows)
	for slot, row in tower.rows do
		local i = shown[slot]
		local car = if i then cars[i] else nil
		if not i or not car then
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

-- The car picker: RaceHudParts/Picker.
local CarPicker = require(script.Parent.RaceHudParts.Picker)
local Picker = CarPicker.Picker
local setPickerNote = CarPicker.setPickerNote
local pickerChoice = CarPicker.pickerChoice
local fitPicker = CarPicker.fitPicker
local onPickCar = CarPicker.onPickCar
local closePicker = CarPicker.closePicker
local renderPicker = CarPicker.renderPicker
local repaintPicker = CarPicker.repaintPicker
local openPicker = CarPicker.openPicker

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

-- The start lights show to an entrant only while they are lit in sequence (Lights, lit 0..5):
-- not on the grid (the world gantry is there, and nothing needs reading yet) and not after lights
-- out (lit -1): the five lamps going dark is the go, so the pill leaves with them. The racer's
-- tags are GhostCars' business (UI/RaceCalm), not this panel's.
local function refreshLights(u: Ui, s: string, mine: boolean)
	setShown(u.lights.root, mine and s == Races.States.Lights and litNow >= 0)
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
			-- armed: the solid red of a real decision (refreshQuit puts the quiet look back)
			u.quit.Text = "CONFIRM QUIT"
			u.quit.BackgroundColor3 = C.Red
			u.quit.TextColor3 = C.White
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
local QUIT_W, QUIT_H, QUIT_TEXT = 120, 28, 14 -- design size (desktop; "CONFIRM QUIT" is 100 px at 14)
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
		u.quit.BackgroundColor3 = C.Carbon
		u.quit.TextColor3 = C.Red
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
local PHONE_CHIP_SCALE = 0.7 -- the chip's 16 px caption at 11 px in a phone's top bar row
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
	-- on a phone, on foot, the chip goes up into the Roblox top bar's row, compact (owner,
	-- 2026-12-18: "the next race thing up in the top more. Maximize screen space")
	local phoneTop = touch and onFoot and Kit.isPhone(vp)
	local chipScale = if phoneTop then math.min(panelScale, PHONE_CHIP_SCALE) elseif touch and onFoot then panelScale else s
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
	local chipY = CHIP_TOP + drop
	if phoneTop then
		local bar = GuiService:GetGuiInset().Y
		chipY = math.max(4, math.floor((bar - CHIP_H * chipScale) / 2))
	end
	u.chip.holder.Position = UDim2.new(1, -12, 0, chipY)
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
	-- top right, under the next-race pill (it rides the pill's holder and scale). A quiet Carbon
	-- button with a red outline and red text, not a solid red slab: it is there all race and
	-- should not pull the eye (owner, 2026-12-03: too much on the race screen); placeQuit sizes it
	local quit = Kit.button({
		Name = "QuitRace",
		Text = "QUIT RACE",
		Size = UDim2.fromOffset(120, 28),
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 1, 10),
		Color = C.Carbon,
		TextColor = C.Red,
		TextSize = 14,
		Radius = 8,
		OnClick = onQuit,
		Parent = chip.holder,
	})
	local quitEdge = quit:FindFirstChild("Edge")
	if quitEdge and quitEdge:IsA("UIStroke") then
		quitEdge.Color = C.Red
	end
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

CarPicker.bind({
	seated = seated,
	currentUi = currentUi,
	buttonCooling = buttonCooling,
	startButtonCooldown = startButtonCooldown,
	viewFit = viewFit,
	floorButton = floorButton,
	floorText = floorText,
	invoke = invoke,
	eventLine = eventLine,
})

return RaceHud
