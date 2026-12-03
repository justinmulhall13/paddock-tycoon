--!strict
-- Driving HUD: a broadcast-style tachometer in the bottom-right corner while the local player
-- drives (DriveController.active()).
--
--   * 270 degree dial: a tick per 1000 rpm (labels x1000; every 2000 when more than MAX_LABELS
--     numbers would crowd the 164 px dial), half ticks, a red zone from redlineRpm, a dotted outer
--     arc that lights up to the needle, a smoothed needle and a big gear numeral (R / N / 1..8)
--     over "x1000" in the centre. Bicycles show CADENCE on a 0..140 scale.
--   * Speed in km/h under the gear, an F1-style 15-LED rev strip above (5 green, 5 red, 5 blue,
--     filled by telemetry.shiftLight, flashing at the limiter).
--   * A side panel with throttle / brake bars, TRACTION and ANTI-LOCK lamps, the gearbox
--     (AUTOMATIC / MANUAL) and the assist level. Not in a race car (Mode "Race"): a racer gets the
--     dial and the rev lights alone (owner, 2026-12-03: too much on the race screen).
--   * Bicycles (telemetry.unit "CADENCE") get their own small panel instead: no tacho, no gears,
--     no rev lights. A drawn bike icon, a big speed number, one PEDAL / COAST / BRAKE effort bar,
--     the cadence in RPM (0 while coasting) and an "E  GET OFF" key hint over its corner (Y on a
--     gamepad, hidden on touch, where DriveInput shows its own button). The tacho has the same
--     "E  GET OUT" hint over its top-right corner (hold B on a gamepad), shown only while
--     DriveController.canExit() (not in a race before the flag, not in flight).
--   * The helicopter keeps the tacho (the needle follows the rotor) with its height over the
--     ground in whole metres in place of the gear, over "METRES" (14 px like every unit: the
--     bezel is too narrow for a longer word at that size).
--   * Both are compact and sit tight in the corner, drawn at whole-number scale (Kit.hudScale)
--     so the 14 px text is crisp; only small windows and touch screens shrink the tacho.
--
-- Everything is built once in init(). The dial is re-laid (no new instances) when the vehicle
-- changes. The PreRender update never allocates: label refs are cached and a property is only
-- written when its value changes.
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Teams = require(Shared.Config.Teams)
local Kit = require(script.Parent.Kit)
local DriveController = require(script.Parent.Parent.Controllers.DriveController)
local DriveInput = require(script.Parent.Parent.Controllers.DriveInput)
local InputDevice = require(script.Parent.Parent.Controllers.InputDevice)

local DriveHud = {}

-- The subset of VehiclePhysics.Telemetry the HUD reads.
type Telemetry = {
	rpm: number,
	redlineRpm: number,
	maxRpm: number,
	gear: number,
	kmh: number,
	throttle: number,
	brake: number,
	limiter: boolean,
	shiftLight: number,
	tc: boolean,
	abs: boolean,
	flying: boolean,
	unit: string,
	pedal: number?, -- bikes: 0..1 drive effort (0 coasting)
	altitude: number?, -- the helicopter: metres over the ground under it
}

------------------------------------------------------------------------------------------------
-- Layout (design pixels at Kit.hudScale; small windows and touch screens shrink the tacho)

local ROOT_W, ROOT_H = 286, 188
local DIAL = 164
local BEZEL = 68 -- gear bezel diameter
local DIAL_X, DIAL_Y = ROOT_W - DIAL, 24
-- The side panel left of the dial: one item per row, every word spelled out (no "THR" / "TC" / "A").
-- It fills the column beside the dial, which the rev strip (centred over the dial) leaves free.
local SIDE_W, SIDE_H = 116, 176
local SIDE_X, SIDE_TEXT_W = 14, SIDE_W - 26 -- row inset and width (the accent stripe is at 5..10)
local MARGIN = 10
local SMALL_H = 600 -- viewports shorter than this shrink the tacho to fit

local ARC_START = -135 -- degrees, clockwise from 12 o'clock
local ARC_SWEEP = 270
local SEGMENTS = 90 -- outer dotted arc, one dot per 3 degrees
local MAJOR_POOL = 21
local MINOR_POOL = 21
local MAX_LABELS = 11 -- more than this and the numbers go every 2000 rpm (they'd crowd the dial)
local LABEL_R = 47 -- dial number radius, px
local LED_COUNT = 15
local LED_SIZE = 8
local LED_GAP, LED_GROUP_GAP, LED_PAD = 2, 3, 5

-- bike panel (design pixels)
local BIKE_W, BIKE_H = 240, 80
local BIKE_MIN_TEXT = 14 -- smallest text on the bike panel: its UIScale never shrinks it
local ICON_K = 0.6 -- the bike icon is drawn on a 92 x 60 grid at this scale
-- get on / off (DriveInput's binding) and get out of a car (B is held): a keyboard cap, or on a
-- gamepad the platform's own button picture (Triangle and Circle on a PlayStation controller), the
-- letter only when no picture comes back
local HINT_KEYS = { keyboard = "E", gamepad = "Y" }
local CAR_HINT_KEYS = { keyboard = "E", gamepad = "B" }
local HINT_PAD = Enum.KeyCode.ButtonY
local CAR_HINT_PAD = Enum.KeyCode.ButtonB
local CAR_HINT_ACTION = { keyboard = "GET OUT", gamepad = "HOLD TO GET OUT" }
local HINT_W, HINT_H, HINT_ACTION_W = 98, 26, 64 -- the key hint tag and its action label (design px)

local NEEDLE_RATE = 22 -- 1/s, needle smoothing
local SETTINGS_POLL = 0.25

local C = Kit.Colors
local LED_GREEN = Color3.fromRGB(40, 222, 96)
local LED_RED = Color3.fromRGB(240, 32, 32)
local LED_BLUE = Color3.fromRGB(52, 130, 255)
local LED_OFF = Color3.fromRGB(38, 40, 50)
local ARC_IDLE = Color3.fromRGB(60, 62, 78)
local ARC_LIT = Color3.fromRGB(240, 242, 248)
local ARC_RED_IDLE = Color3.fromRGB(104, 26, 30)
local ARC_RED_LIT = Color3.fromRGB(255, 44, 44)
local TICK_MAJOR = Color3.fromRGB(232, 234, 242)
local TICK_MINOR = Color3.fromRGB(130, 134, 152)
local NEEDLE = Color3.fromRGB(255, 84, 36)
local LAMP_IDLE_BG = Color3.fromRGB(40, 42, 54)
local LAMP_ON_BG = Color3.fromRGB(255, 184, 28)
local LAMP_ON_TEXT = Color3.fromRGB(20, 20, 24)
local THROTTLE = Color3.fromRGB(40, 222, 96)
local BRAKE = Color3.fromRGB(240, 40, 40)

local GEAR_TEXT: { [number]: string } = { [-1] = "R", [0] = "N" }
for g = 1, 12 do
	GEAR_TEXT[g] = tostring(g)
end

-- Speed strings are made once so the speed readout never formats at runtime.
local SPEED_TEXT: { string } = table.create(1000)
for i = 0, 999 do
	SPEED_TEXT[i + 1] = tostring(i)
end

local GEAR_SIZE, HEIGHT_SIZE = 44, 30 -- the bezel's numeral: a gear, or the helicopter's height
local UNIT_SIZE = 14

local ASSIST_TEXT: { [string]: string } = { Full = "FULL", Standard = "STANDARD", Pro = "PRO" }

------------------------------------------------------------------------------------------------
-- Built UI

type BikeUi = {
	root: Frame,
	scale: UIScale,
	speed: TextLabel,
	caption: TextLabel,
	fill: Frame,
	cadence: TextLabel,
	hint: Frame,
	hintKey: TextLabel,
}

type Ui = {
	gui: ScreenGui,
	root: Frame,
	scale: UIScale,
	segments: { Frame },
	majors: { Frame },
	minors: { Frame },
	labels: { TextLabel },
	needle: Frame,
	bezelStroke: UIStroke,
	gear: TextLabel,
	unitLabel: TextLabel,
	speed: TextLabel,
	speedUnit: TextLabel,
	leds: { Frame },
	ledColor: { Color3 },
	throttleFill: Frame,
	brakeFill: Frame,
	tcLamp: Frame,
	tcText: TextLabel,
	absLamp: Frame,
	absText: TextLabel,
	assistValue: TextLabel,
	boxLetter: TextLabel,
	side: Frame, -- pedals, lamps, gearbox and assists (hidden in a race car: raceTrim)
	sideStripe: Frame?,
	sideKerb: Frame, -- the team kerb across the side panel's top edge
	bike: BikeUi,
	carHint: Frame, -- "E  GET OUT" over the tacho's top-right corner
	carHintKey: TextLabel,
	controls: Frame, -- the flight keys, left of the tacho (flying cars and the helicopter)
}

local ui: Ui? = nil
local bikeMode = false -- the bike panel is the one on screen

-- dial configuration (per vehicle)
local cfgUnit: string? = nil
local cfgMaxRpm = -1
local cfgRedline = -1
local dialMax = 1
local segmentRed: { boolean } = table.create(SEGMENTS, false)

-- last written values (only write on change)
local wanted = false
local shownFrac = 0
local lastRotation = math.huge
local litSegments = 0
local lastGear: string? = nil
local lastSpeed = -1
local lastThrottle = -1
local sideShown = true -- the side panel is up (not in a race car)
local lastBrake = -1
local lastLedState = -1
local lastTc: boolean? = nil
local lastAbs: boolean? = nil
local lastAssists: string? = nil
local lastGearbox: string? = nil
local lastFlying: boolean? = nil
local lastHeli: boolean? = nil
local settingsClock = 0
local slideTween: Tween? = nil
local lastBikeSpeed = -1
local lastEffort = -1
local lastEffortState = -1
local lastCadence = -1
-- The rider's drive drops to 0 for a frame or two while the bike changes gear, so the effort
-- holds its last pedal stroke this long before it shows COAST (no PEDAL / COAST flicker).
local PEDAL_HOLD = 0.3
local pushAt = -math.huge
local pushQ = 0

local SHOWN_POS = UDim2.new(1, -MARGIN, 1, -MARGIN)
local HIDDEN_POS = UDim2.new(1, ROOT_W + 160, 1, -MARGIN)

-- Off the right edge for a panel `w` design px wide at its current UIScale (2 on 4K screens).
local function hiddenPos(w: number, scale: UIScale): UDim2
	return UDim2.new(1, math.ceil(w * scale.Scale) + 160, 1, -MARGIN)
end
local SLIDE_IN = TweenInfo.new(0.42, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local SLIDE_OUT = TweenInfo.new(0.26, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

-- Telemetry from a diverging sim can be NaN or infinite: read it as 0 so the needle smoothing and
-- the cached readouts recover on the next good frame.
local function finite(x: number?): number
	if x == nil or x ~= x or x == math.huge or x == -math.huge then
		return 0
	end
	return x
end

local function polar(r: number, deg: number): UDim2
	local a = math.rad(deg)
	return UDim2.fromScale(0.5 + r * math.sin(a), 0.5 - r * math.cos(a))
end

-- Whole-pixel point on the dial (for text, which blurs on half pixels).
local function polarPx(r: number, deg: number): UDim2
	local a = math.rad(deg)
	return UDim2.fromOffset(math.round(DIAL / 2 + r * math.sin(a)), math.round(DIAL / 2 - r * math.cos(a)))
end

local function angleFor(frac: number): number
	return ARC_START + ARC_SWEEP * frac
end

local function teamAccent(): Color3
	local id = Players.LocalPlayer:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	return if team then Color3.fromHex(team.accent) else Kit.accent
end

local function teamPrimary(): Color3
	local id = Players.LocalPlayer:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	return if team then Color3.fromHex(team.primary) else Kit.accent
end

-- The team kerb's bars: the team's mark on white (its primary, or for Silver its accent), red
-- before a team is claimed.
local function teamKerb(): Color3
	local id = Players.LocalPlayer:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	return if team then Kit.teamMark(team) else C.KerbRed
end

-- Repaint a kerb's bars (Kit.kerbTape names them "Bar"); only on a change.
local function paintKerb(kerb: Frame, color: Color3)
	for _, d in kerb:GetDescendants() do
		if d:IsA("Frame") and d.Name == "Bar" and d.BackgroundColor3 ~= color then
			d.BackgroundColor3 = color
		end
	end
end

local function circle(parent: Instance, name: string, size: UDim2, color: Color3, transparency: number, z: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(0.5, 0.5)
	f.Size = size
	f.BackgroundColor3 = color
	f.BackgroundTransparency = transparency
	f.BorderSizePixel = 0
	f.ZIndex = z
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0.5, 0)
	c.Parent = f
	f.Parent = parent
	return f
end

local function bar(parent: Instance, name: string, size: UDim2, color: Color3, z: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Size = size
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.ZIndex = z
	f.Parent = parent
	return f
end

-- A pedal: its name on one line (y is the label's top), the bar just under it.
local function pedalBar(parent: Instance, name: string, label: string, y: number, color: Color3): Frame
	Kit.text({
		Name = name .. "Label",
		Text = label,
		Font = Kit.Fonts.Bold,
		TextSize = 14,
		Color = C.SubText,
		Size = UDim2.fromOffset(SIDE_TEXT_W, 16),
		Position = UDim2.fromOffset(SIDE_X, y),
		Parent = parent,
	})
	local track = Instance.new("Frame")
	track.Name = name .. "Track"
	track.BackgroundColor3 = LAMP_IDLE_BG
	track.BorderSizePixel = 0
	track.Size = UDim2.fromOffset(SIDE_TEXT_W, 6)
	track.Position = UDim2.fromOffset(SIDE_X, y + 19)
	track.ZIndex = 2
	Kit.corner(track, 3)
	track.Parent = parent
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.BackgroundColor3 = color
	fill.BorderSizePixel = 0
	fill.Size = UDim2.fromScale(0, 1)
	fill.ZIndex = 3
	Kit.corner(fill, 3)
	fill.Parent = track
	return fill
end

local function lamp(parent: Instance, name: string, text: string, y: number): (Frame, TextLabel)
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = LAMP_IDLE_BG
	f.BorderSizePixel = 0
	f.Size = UDim2.fromOffset(SIDE_TEXT_W, 18)
	f.Position = UDim2.fromOffset(SIDE_X, y)
	f.ZIndex = 2
	Kit.corner(f, 4)
	f.Parent = parent
	local t = Kit.text({
		Name = "Text",
		Text = text,
		Font = Kit.Fonts.Black,
		TextSize = 14,
		Color = C.SubText,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 3,
		Parent = f,
	})
	return f, t
end

-- Bike icon pieces, given on the 92 x 60 design grid and drawn at ICON_K: a white tube between
-- two points, a white ring (wheel), a hub dot. Even sizes under the centre anchors.
local function tube(parent: Instance, x0: number, y0: number, x1: number, y1: number)
	x0, y0, x1, y1 = x0 * ICON_K, y0 * ICON_K, x1 * ICON_K, y1 * ICON_K
	local dx, dy = x1 - x0, y1 - y0
	local len = math.sqrt(dx * dx + dy * dy) + 2 -- + thickness: the rounded ends overlap at joints
	local f = Instance.new("Frame")
	f.Name = "Tube"
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset(math.round((x0 + x1) / 2), math.round((y0 + y1) / 2))
	f.Size = UDim2.fromOffset(2 * math.round(len / 2), 2)
	f.Rotation = math.deg(math.atan2(dy, dx))
	f.BackgroundColor3 = C.White
	f.BorderSizePixel = 0
	f.ZIndex = 4
	Kit.corner(f, 1)
	f.Parent = parent
end

local function wheel(parent: Instance, cx: number, cy: number)
	local x, y = math.round(cx * ICON_K), math.round(cy * ICON_K)
	local ring = circle(parent, "Wheel", UDim2.fromOffset(18, 18), C.White, 1, 4)
	ring.Position = UDim2.fromOffset(x, y)
	local st = Instance.new("UIStroke")
	st.Color = C.White
	st.Thickness = 3
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = ring
	local hub = circle(parent, "Hub", UDim2.fromOffset(4, 4), C.White, 0, 5)
	hub.Position = UDim2.fromOffset(x, y)
end

-- "E  GET OFF" over the bike panel's top-right corner: a white key cap and the action, on a dark
-- tag (refreshHint picks the key and hides it on touch).
local function buildHint(parent: Instance, action: string): (Frame, TextLabel)
	local hint = Kit.frame({
		Name = "KeyHint",
		Color = C.Carbon,
		Size = UDim2.fromOffset(HINT_W, HINT_H),
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, 0, 0, -8),
		Radius = 8,
		ZIndex = 4,
		Parent = parent,
	})
	Kit.stroke(hint, C.Outline, 2, 0)
	local cap = Kit.frame({
		Name = "Key",
		Color = C.White,
		Size = UDim2.fromOffset(18, 18),
		Position = UDim2.fromOffset(4, 4),
		Radius = 4,
		ZIndex = 5,
		Parent = hint,
	})
	Kit.stroke(cap, C.Outline, 2, 0)
	local key = Kit.text({
		Name = "Letter",
		Text = HINT_KEYS.keyboard,
		Font = Kit.Fonts.Title,
		TextSize = 14,
		Color = C.Ink,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 6,
		Parent = cap,
	})
	local pic = Instance.new("ImageLabel") -- the gamepad's button picture, in place of the cap
	pic.Name = "Pad"
	pic.BackgroundTransparency = 1
	pic.Size = UDim2.fromOffset(22, 22)
	pic.Position = UDim2.fromOffset(2, 2)
	pic.ZIndex = 6
	pic.Visible = false
	pic.Parent = hint
	Kit.text({
		Name = "Action",
		Text = action,
		Font = Kit.Fonts.Title,
		TextSize = 14,
		Color = C.Text,
		Position = UDim2.fromOffset(28, 0),
		Size = UDim2.fromOffset(HINT_ACTION_W, HINT_H),
		ZIndex = 5,
		Parent = hint,
	})
	return hint, key
end

-- The flight keys card (owner, 2026-11-23: show which buttons lift and switch modes): a dark
-- panel left of the tacho, bottom-aligned, one row per control (key caps, then the action).
-- refreshControls fills it for the vehicle, its mode and the last input device.
local CONTROL_ROW_H = 26
local function buildControls(parent: Instance): Frame
	local card = Kit.frame({
		Name = "FlightControls",
		Color = C.Carbon,
		Size = UDim2.fromOffset(0, 0),
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(0, -10, 1, 0),
		Radius = 10,
		ZIndex = 4,
		Parent = parent,
	})
	card.AutomaticSize = Enum.AutomaticSize.XY
	card.Visible = false
	Kit.stroke(card, C.Outline, 2, 0)
	Kit.padding(card, 8, 6)
	Kit.list(card, 4, false, Enum.HorizontalAlignment.Left)
	return card
end

-- The bicycle panel: no tacho, no gears. Icon, speed and cadence on top, the effort bar under
-- them, the get-off key hint over the top-right corner.
local function buildBike(gui: ScreenGui): BikeUi
	local root = Kit.frame({
		Name = "Bike",
		Size = UDim2.fromOffset(BIKE_W, BIKE_H),
		AnchorPoint = Vector2.new(1, 1),
		Position = HIDDEN_POS,
		Color = C.Panel,
		Radius = 14,
		Stroke = true,
		Parent = gui,
	})
	root.Visible = false
	Kit.bevel(root, 6)
	local scale = Instance.new("UIScale")
	scale.Parent = root

	-- icon well with a side-on bicycle drawn from frames
	local well = Kit.frame({
		Name = "Icon",
		Size = UDim2.fromOffset(56, 36),
		Position = UDim2.fromOffset(10, 7),
		Color = C.PanelDark,
		Radius = 8,
		ZIndex = 2,
		Parent = root,
	})
	wheel(well, 22, 38)
	wheel(well, 70, 38)
	tube(well, 22, 38, 44, 38) -- chainstay
	tube(well, 22, 38, 37, 18) -- seat stay
	tube(well, 44, 38, 36, 13) -- seat tube and post
	tube(well, 44, 38, 64, 22) -- down tube
	tube(well, 37, 18, 63, 17) -- top tube
	tube(well, 63, 16, 70, 38) -- head tube and fork
	tube(well, 31, 12, 41, 12) -- saddle
	tube(well, 63, 17, 61, 10) -- stem
	tube(well, 57, 10, 66, 10) -- bars

	-- speed, right-aligned so "km/h" stays put; its baseline matches the 36 px number
	local speed = Kit.text({
		Name = "Speed",
		Text = "0",
		Font = Kit.Fonts.Number,
		TextSize = 36,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Right,
		Position = UDim2.fromOffset(70, 2),
		Size = UDim2.fromOffset(62, 42),
		Outline = true,
		ZIndex = 3,
		Parent = root,
	})
	Kit.text({
		Name = "SpeedUnit",
		Text = "km/h",
		Font = Kit.Fonts.Title,
		TextSize = BIKE_MIN_TEXT,
		Color = C.SubText,
		Position = UDim2.fromOffset(135, 23),
		Size = UDim2.fromOffset(36, 16),
		ZIndex = 3,
		Parent = root,
	})

	local cadence = Kit.text({
		Name = "Cadence",
		Text = "0",
		Font = Kit.Fonts.Number,
		TextSize = 22,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(172, 4),
		Size = UDim2.fromOffset(60, 24),
		Outline = true,
		ZIndex = 3,
		Parent = root,
	})
	Kit.text({
		Name = "CadenceUnit",
		Text = "CADENCE",
		Font = Kit.Fonts.Title,
		TextSize = BIKE_MIN_TEXT,
		Color = C.SubText,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(172, 27),
		Size = UDim2.fromOffset(60, 14),
		ZIndex = 3,
		Parent = root,
	})

	-- effort: PEDAL / COAST / BRAKE caption beside one bar
	local caption = Kit.text({
		Name = "EffortCaption",
		Text = "COAST",
		Font = Kit.Fonts.Title,
		TextSize = BIKE_MIN_TEXT,
		Color = C.Text,
		Position = UDim2.fromOffset(12, 50),
		Size = UDim2.fromOffset(52, 18),
		ZIndex = 3,
		Parent = root,
	})
	local track = Kit.frame({
		Name = "EffortTrack",
		Size = UDim2.fromOffset(162, 16),
		Position = UDim2.fromOffset(66, 51),
		Color = C.Carbon,
		Radius = 8,
		ZIndex = 2,
		Parent = root,
	})
	Kit.stroke(track, C.Outline, 2, 0)
	local fill = Kit.frame({
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		Color = C.Green,
		Radius = 8,
		ZIndex = 3,
		Parent = track,
	})
	Kit.bevel(fill, 3)

	local hint, hintKey = buildHint(root, "GET OFF")
	-- racing trim: a red and white kerb across the bottom edge
	Kit.kerbTape(root, 14, BIKE_H, BIKE_W - 28, { Name = "Kerb" })

	Kit.crisp(speed)
	Kit.crisp(caption)
	Kit.crisp(cadence)
	Kit.crisp(hint, true)
	return {
		root = root,
		scale = scale,
		speed = speed,
		caption = caption,
		fill = fill,
		cadence = cadence,
		hint = hint,
		hintKey = hintKey,
	}
end

local function build(): Ui
	local player = Players.LocalPlayer
	local gui = Instance.new("ScreenGui")
	gui.Name = "DriveHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 4
	gui.Enabled = false

	local root = Instance.new("Frame")
	root.Name = "Tach"
	root.BackgroundTransparency = 1
	root.AnchorPoint = Vector2.new(1, 1)
	root.Size = UDim2.fromOffset(ROOT_W, ROOT_H)
	root.Position = HIDDEN_POS
	root.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = root

	-- Rev-light strip --------------------------------------------------------------------
	local strip = Instance.new("Frame")
	strip.Name = "RevLights"
	strip.BackgroundColor3 = C.Carbon
	strip.BackgroundTransparency = 0.12
	strip.BorderSizePixel = 0
	-- 164 x 16, as wide as the dial and centred over it (placed by its left edge: whole pixels)
	local stripW = 2 * LED_PAD + LED_COUNT * LED_SIZE + (LED_COUNT - 1) * LED_GAP + 2 * LED_GROUP_GAP
	local stripH = LED_SIZE + 8
	strip.Position = UDim2.fromOffset(DIAL_X + DIAL // 2 - stripW // 2, 2)
	strip.Size = UDim2.fromOffset(stripW, stripH)
	Kit.corner(strip, 8)
	Kit.stroke(strip, C.Outline, 2, 0)
	Kit.gradient(strip, Color3.new(1, 1, 1), Color3.fromRGB(180, 180, 192), 90)
	strip.Parent = root
	local leds: { Frame } = table.create(LED_COUNT)
	local ledColor: { Color3 } = table.create(LED_COUNT)
	for i = 1, LED_COUNT do
		local group = (i - 1) // 5
		local x = LED_PAD + (i - 1) * (LED_SIZE + LED_GAP) + group * LED_GROUP_GAP
		local led = Instance.new("Frame")
		led.Name = "Led" .. i
		led.BackgroundColor3 = LED_OFF
		led.BorderSizePixel = 0
		led.Position = UDim2.fromOffset(x, (stripH - LED_SIZE) // 2)
		led.Size = UDim2.fromOffset(LED_SIZE, LED_SIZE)
		led.ZIndex = 3
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0.5, 0)
		c.Parent = led
		local ring = Instance.new("UIStroke")
		ring.Color = C.Outline
		ring.Thickness = 1
		ring.Parent = led
		led.Parent = strip
		leds[i] = led
		ledColor[i] = if group == 0 then LED_GREEN elseif group == 1 then LED_RED else LED_BLUE
	end

	-- Dial ---------------------------------------------------------------------------------
	local dial = Instance.new("Frame")
	dial.Name = "Dial"
	dial.BackgroundTransparency = 1
	dial.Size = UDim2.fromOffset(DIAL, DIAL)
	dial.Position = UDim2.fromOffset(DIAL_X, DIAL_Y)
	dial.Parent = root

	local face = circle(dial, "Face", UDim2.fromScale(1, 1), C.Carbon, 0.1, 1)
	Kit.gradient(face, Color3.fromRGB(255, 255, 255), Color3.fromRGB(150, 150, 165), 90)
	Kit.stroke(face) -- solid dark 3 px rim

	-- outer dotted arc (static positions; colours change)
	local segments: { Frame } = table.create(SEGMENTS)
	for j = 1, SEGMENTS do
		local deg = ARC_START + (j - 0.5) * (ARC_SWEEP / SEGMENTS)
		local s = bar(dial, "Seg" .. j, UDim2.fromOffset(4, 8), ARC_IDLE, 2)
		s.Position = polar(0.462, deg)
		s.Rotation = deg
		segments[j] = s
	end

	-- tick and label pools (laid out per vehicle in configure)
	local majors: { Frame } = table.create(MAJOR_POOL)
	for i = 1, MAJOR_POOL do
		local t = bar(dial, "Major" .. i, UDim2.fromOffset(2, 10), TICK_MAJOR, 3)
		t.Visible = false
		majors[i] = t
	end
	local minors: { Frame } = table.create(MINOR_POOL)
	for i = 1, MINOR_POOL do
		local t = bar(dial, "Minor" .. i, UDim2.fromOffset(2, 6), TICK_MINOR, 3)
		t.Visible = false
		minors[i] = t
	end
	local labels: { TextLabel } = table.create(MAJOR_POOL)
	for i = 1, MAJOR_POOL do
		local l = Kit.text({
			Name = "Num" .. i,
			Font = Kit.Fonts.Bold,
			TextSize = 14,
			Color = C.SubText,
			XAlign = Enum.TextXAlignment.Center,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Size = UDim2.fromOffset(26, 16),
			ZIndex = 3,
			Parent = dial,
		})
		l.Visible = false
		labels[i] = l
	end

	-- needle: a full-size spoke rotated about the dial centre, the bar sits on its upper half
	local spoke = Instance.new("Frame")
	spoke.Name = "NeedleSpoke"
	spoke.BackgroundTransparency = 1
	spoke.Size = UDim2.fromScale(1, 1)
	spoke.Rotation = ARC_START
	spoke.ZIndex = 4
	spoke.Parent = dial
	local glow = Instance.new("Frame")
	glow.Name = "Glow"
	glow.AnchorPoint = Vector2.new(0.5, 1)
	glow.Position = UDim2.fromScale(0.5, 0.25)
	glow.Size = UDim2.new(0, 8, 0.225, 0)
	glow.BackgroundColor3 = NEEDLE
	glow.BackgroundTransparency = 0.78
	glow.BorderSizePixel = 0
	glow.ZIndex = 4
	Kit.corner(glow, 4)
	glow.Parent = spoke
	local needleBar = Instance.new("Frame")
	needleBar.Name = "Needle"
	needleBar.AnchorPoint = Vector2.new(0.5, 1)
	needleBar.Position = UDim2.fromScale(0.5, 0.25)
	needleBar.Size = UDim2.new(0, 4, 0.22, 0)
	needleBar.BackgroundColor3 = NEEDLE
	needleBar.BorderSizePixel = 0
	needleBar.ZIndex = 5
	Kit.corner(needleBar, 2)
	needleBar.Parent = spoke

	-- gear bezel and numeral (offset sizes: whole pixels inside the 164 px dial)
	local bezel = circle(dial, "Bezel", UDim2.fromOffset(BEZEL, BEZEL), C.PanelLight, 0.25, 6)
	Kit.gradient(bezel, Color3.fromRGB(255, 255, 255), Color3.fromRGB(165, 165, 180), 90)
	local bezelStroke = Instance.new("UIStroke")
	bezelStroke.Color = teamAccent()
	bezelStroke.Thickness = 3
	bezelStroke.Parent = bezel
	local gear = Kit.text({
		Name = "Gear",
		Text = "N",
		Font = Kit.Fonts.Black,
		TextSize = GEAR_SIZE,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(BEZEL // 2, 29),
		Size = UDim2.fromOffset(BEZEL, 56),
		ZIndex = 7,
		Parent = bezel,
	})
	local unitLabel = Kit.text({
		Name = "Unit",
		Text = "x1000",
		Font = Kit.Fonts.SemiBold,
		TextSize = UNIT_SIZE,
		Color = C.SubText,
		XAlign = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(BEZEL // 2, 55),
		Size = UDim2.fromOffset(BEZEL, 16),
		ZIndex = 7,
		Parent = bezel,
	})

	-- speed (in the open bottom of the dial)
	local speed = Kit.text({
		Name = "Speed",
		Text = "0",
		Font = Kit.Fonts.Number,
		TextSize = 28,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 120),
		Size = UDim2.fromOffset(72, 30),
		ZIndex = 6,
		Parent = dial,
	})
	local speedUnit = Kit.text({
		Name = "SpeedUnit",
		Text = "km/h",
		Font = Kit.Fonts.Bold,
		TextSize = 14,
		Color = C.SubText,
		XAlign = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 150),
		Size = UDim2.fromOffset(72, 14),
		ZIndex = 6,
		Parent = dial,
	})

	-- Side panel: pedals, lamps, assists, gearbox -----------------------------------------------
	local side = Kit.panel({
		Name = "Side",
		Size = UDim2.fromOffset(SIDE_W, SIDE_H),
		Position = UDim2.fromOffset(0, ROOT_H - SIDE_H - 4),
		Radius = 6,
		Accent = teamPrimary(),
		Parent = root,
	})
	-- racing trim: a kerb in the team's colour across the side panel's top edge
	local sideKerb = Kit.kerbTape(root, 10, ROOT_H - SIDE_H - 4, SIDE_W - 20, { Name = "SideKerb", Bar = teamKerb(), ZIndex = 4 })
	local throttleFill = pedalBar(side, "Throttle", "THROTTLE", 8, THROTTLE)
	local brakeFill = pedalBar(side, "Brake", "BRAKE", 38, BRAKE)
	local tcLamp, tcText = lamp(side, "TC", "TRACTION", 70)
	local absLamp, absText = lamp(side, "ABS", "ANTI-LOCK", 92)
	Kit.text({
		Name = "AssistCaption",
		Text = "ASSISTS",
		Font = Kit.Fonts.Black, -- white and heavy like the rows above it, not a small grey caption
		TextSize = 14,
		Color = C.Text,
		Size = UDim2.fromOffset(SIDE_TEXT_W, 16),
		Position = UDim2.fromOffset(SIDE_X, 138),
		Parent = side,
	})
	local assistValue = Kit.text({
		Name = "AssistValue",
		Text = "STANDARD",
		Font = Kit.Fonts.Black,
		TextSize = 14,
		Color = C.Text,
		Size = UDim2.fromOffset(SIDE_TEXT_W, 16),
		Position = UDim2.fromOffset(SIDE_X, 154),
		Parent = side,
	})
	-- the gearbox chip: AUTOMATIC or MANUAL, white like the old letter box
	local box = Instance.new("Frame")
	box.Name = "Gearbox"
	box.BackgroundColor3 = C.Text
	box.BorderSizePixel = 0
	box.Size = UDim2.fromOffset(SIDE_TEXT_W, 18)
	box.Position = UDim2.fromOffset(SIDE_X, 114)
	box.ZIndex = 2
	Kit.corner(box, 4)
	box.Parent = side
	local boxLetter = Kit.text({
		Name = "Letter",
		Text = "AUTOMATIC",
		Font = Kit.Fonts.Black,
		TextSize = 14,
		Color = C.Carbon,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 3,
		Parent = box,
	})

	local bike = buildBike(gui)
	local carHint, carHintKey = buildHint(root, "GET OUT")
	Kit.crisp(carHint, true)
	local controls = buildControls(root)

	gui.Parent = player:WaitForChild("PlayerGui")

	return {
		gui = gui,
		root = root,
		scale = scale,
		segments = segments,
		majors = majors,
		minors = minors,
		labels = labels,
		needle = spoke,
		bezelStroke = bezelStroke,
		gear = gear,
		unitLabel = unitLabel,
		speed = speed,
		speedUnit = speedUnit,
		leds = leds,
		ledColor = ledColor,
		throttleFill = throttleFill,
		brakeFill = brakeFill,
		tcLamp = tcLamp,
		tcText = tcText,
		absLamp = absLamp,
		absText = absText,
		assistValue = assistValue,
		boxLetter = boxLetter,
		side = side,
		sideStripe = side:FindFirstChild("AccentStripe") :: Frame?,
		sideKerb = sideKerb,
		bike = bike,
		carHint = carHint,
		carHintKey = carHintKey,
		controls = controls,
	}
end

------------------------------------------------------------------------------------------------
-- Dial configuration (once per vehicle; repositions pooled instances only)

local function configure(u: Ui, tel: Telemetry)
	cfgUnit = tel.unit
	cfgMaxRpm = finite(tel.maxRpm)
	cfgRedline = finite(tel.redlineRpm)
	local cadence = tel.unit == "CADENCE"
	local majorStep: number, minorStep: number, labelDiv: number
	if cadence then
		dialMax, majorStep, minorStep, labelDiv = 140, 20, 10, 1
	else
		local top = math.max(2000, cfgMaxRpm, cfgRedline * 1.05)
		dialMax = math.ceil(top / 1000) * 1000
		majorStep, minorStep, labelDiv = 1000, 500, 1000
		if dialMax / majorStep + 1 > MAX_LABELS then
			majorStep, minorStep = 2000, 1000
			-- the scale must end on a major tick, or the last tick and label fall past the arc
			dialMax = math.ceil(top / majorStep) * majorStep
		end
	end
	local redline = cfgRedline
	if redline <= 0 or redline >= dialMax then
		redline = math.huge -- no red zone (e.g. a bike whose cadence limit is off the scale)
	end

	local majorCount = math.floor(dialMax / majorStep + 0.5) + 1
	for i = 1, MAJOR_POOL do
		local tick = u.majors[i]
		local label = u.labels[i]
		if i <= majorCount then
			local value = (i - 1) * majorStep
			local deg = angleFor(value / dialMax)
			local red = value >= redline
			tick.Position = polar(0.385, deg)
			tick.Rotation = deg
			tick.BackgroundColor3 = if red then ARC_RED_LIT else TICK_MAJOR
			tick.Visible = true
			label.Position = polarPx(LABEL_R, deg)
			label.Text = tostring(math.floor(value / labelDiv + 0.5))
			label.TextColor3 = if red then ARC_RED_LIT else C.SubText
			label.Visible = true
		else
			tick.Visible = false
			label.Visible = false
		end
	end
	local minorIndex = 0
	local v = minorStep
	while v < dialMax and minorIndex < MINOR_POOL do
		if v % majorStep ~= 0 then
			minorIndex += 1
			local tick = u.minors[minorIndex]
			local deg = angleFor(v / dialMax)
			tick.Position = polar(0.398, deg)
			tick.Rotation = deg
			tick.BackgroundColor3 = if v >= redline then ARC_RED_IDLE else TICK_MINOR
			tick.Visible = true
		end
		v += minorStep
	end
	for i = minorIndex + 1, MINOR_POOL do
		u.minors[i].Visible = false
	end
	for j = 1, SEGMENTS do
		local red = (j - 0.5) / SEGMENTS * dialMax >= redline
		segmentRed[j] = red
		u.segments[j].BackgroundColor3 = if red then ARC_RED_IDLE else ARC_IDLE
	end
	litSegments = 0
	u.unitLabel.Text = if cadence then "CADENCE" else "x1000"
	lastFlying = nil
end

------------------------------------------------------------------------------------------------
-- Per-frame update (PreRender). No allocation: compare, then write.

local function setLeds(u: Ui, state: number)
	-- state 0..15 = lit count; 16 = all lit (limiter flash on); 17 = all dark (flash off)
	for i = 1, LED_COUNT do
		local on = if state == 16 then true elseif state == 17 then false else i <= state
		u.leds[i].BackgroundColor3 = if on then u.ledColor[i] else LED_OFF
	end
end

local function setLamp(f: Frame, t: TextLabel, active: boolean, available: boolean)
	f.BackgroundColor3 = if active then LAMP_ON_BG else LAMP_IDLE_BG
	t.TextColor3 = if active then LAMP_ON_TEXT elseif available then C.SubText else C.Disabled
end

local function pollSettings(u: Ui)
	local ok, s = pcall(DriveController.settings)
	if not ok or type(s) ~= "table" then
		return
	end
	local settings = s :: any
	local assists = if type(settings.assists) == "string" then settings.assists else "Standard"
	local gearbox = if type(settings.gearbox) == "string" then settings.gearbox else "Auto"
	if assists ~= lastAssists then
		lastAssists = assists
		u.assistValue.Text = ASSIST_TEXT[assists] or string.upper(assists)
		lastTc, lastAbs = nil, nil -- availability changed: redraw the lamps
	end
	if gearbox ~= lastGearbox then
		lastGearbox = gearbox
		u.boxLetter.Text = if gearbox == "Manual" then "MANUAL" else "AUTOMATIC"
	end
end

local function updateBike(b: BikeUi, tel: Telemetry)
	local kmh = math.clamp(math.floor(math.abs(finite(tel.kmh)) + 0.5), 0, 999)
	if kmh ~= lastBikeSpeed then
		lastBikeSpeed = kmh
		b.speed.Text = SPEED_TEXT[kmh + 1]
	end
	-- one bar: pedal effort (green), or the brake (red) while braking; empty = coasting
	local brake = math.clamp(finite(tel.brake), 0, 1)
	local pedal = math.clamp(finite(tel.pedal), 0, 1)
	local braking = brake > 0.05
	local q = math.floor((if braking then brake else pedal) * 40 + 0.5)
	if not braking then
		local now = os.clock()
		if q > 0 then
			pushAt, pushQ = now, q
		elseif now - pushAt < PEDAL_HOLD then
			q = pushQ -- a gear change, not the rider stopping: keep the stroke
		end
	else
		pushAt = -math.huge
	end
	local state = if braking then 2 elseif q > 0 then 1 else 0
	if state ~= lastEffortState then
		lastEffortState = state
		b.caption.Text = if state == 2 then "BRAKE" elseif state == 1 then "PEDAL" else "COAST"
		b.fill.BackgroundColor3 = if state == 2 then C.Red else C.Green
	end
	if q ~= lastEffort then
		lastEffort = q
		b.fill.Size = UDim2.fromScale(q / 40, 1)
	end
	-- cadence only while the legs turn (the freewheel spins on its own)
	local cad = if state == 1 then math.clamp(math.floor(finite(tel.rpm) + 0.5), 0, 999) else 0
	if cad ~= lastCadence then
		lastCadence = cad
		b.cadence.Text = SPEED_TEXT[cad + 1]
	end
end

-- Swap between the tacho and the bike panel in place (telemetry disagreed with the spec).
local function switchMode(u: Ui, bike: boolean)
	bikeMode = bike
	if slideTween then
		slideTween:Cancel()
		slideTween = nil
	end
	u.root.Visible = not bike
	u.bike.root.Visible = bike
	if bike then
		u.bike.root.Position = SHOWN_POS
		u.root.Position = hiddenPos(ROOT_W, u.scale)
	else
		u.root.Position = SHOWN_POS
		u.bike.root.Position = hiddenPos(BIKE_W, u.bike.scale)
	end
end

local exitOk = false -- DriveController.canExit(), polled for the car and the bike hint alike
local exitClock = 0
local refreshHint: () -> () -- defined with the scale code below
local refreshControls: (heli: boolean, flying: boolean) -> () -- defined with the hints below

local function update(dt: number)
	local u = ui
	if not u or not wanted then
		return
	end
	local raw = DriveController.telemetry()
	if raw == nil then
		return
	end
	local tel = (raw :: any) :: Telemetry

	local bike = tel.unit == "CADENCE"
	if bike ~= bikeMode then
		switchMode(u, bike)
	end
	-- the E hint shows only while E would get out (not in a race before the flag, not in flight)
	exitClock -= dt
	if exitClock <= 0 then
		exitClock = SETTINGS_POLL
		local ok = DriveController.canExit()
		if ok ~= exitOk then
			exitOk = ok
			refreshHint()
		end
	end
	if bike then
		updateBike(u.bike, tel)
		return
	end

	if tel.unit ~= cfgUnit or finite(tel.maxRpm) ~= cfgMaxRpm or finite(tel.redlineRpm) ~= cfgRedline then
		configure(u, tel)
	end

	settingsClock -= dt
	if settingsClock <= 0 then
		settingsClock = SETTINGS_POLL
		pollSettings(u)
	end

	-- needle and lit arc
	local target = math.clamp(finite(tel.rpm) / dialMax, 0, 1.015)
	shownFrac += (target - shownFrac) * (1 - math.exp(-dt * NEEDLE_RATE))
	if shownFrac ~= shownFrac then
		shownFrac = 0
	end
	local rotation = angleFor(shownFrac)
	if math.abs(rotation - lastRotation) > 0.05 then
		lastRotation = rotation
		u.needle.Rotation = rotation
	end
	local lit = math.clamp(math.floor(shownFrac * SEGMENTS + 0.5), 0, SEGMENTS)
	if lit ~= litSegments then
		local a, b = math.min(lit, litSegments), math.max(lit, litSegments)
		for j = a + 1, b do
			local on = j <= lit
			local red = segmentRed[j]
			u.segments[j].BackgroundColor3 = if red then (if on then ARC_RED_LIT else ARC_RED_IDLE)
				else (if on then ARC_LIT else ARC_IDLE)
		end
		litSegments = lit
	end

	-- gear numeral (the helicopter: its height over the ground)
	local spec = DriveController.spec()
	local heli = spec ~= nil and spec.heli ~= nil
	local flying = tel.flying == true and not heli
	local gearText: string
	if heli then
		gearText = SPEED_TEXT[math.clamp(math.floor(finite(tel.altitude or 0) + 0.5), 0, 999) + 1]
	else
		gearText = if flying then "F" else (GEAR_TEXT[tel.gear] or "N")
	end
	if gearText ~= lastGear then
		lastGear = gearText
		u.gear.Text = gearText
		u.gear.TextColor3 = if tel.gear == -1 and not flying and not heli then Kit.Colors.Yellow else C.Text
	end
	if heli ~= lastHeli then
		lastHeli = heli
		lastFlying = nil
		u.gear.TextSize = if heli then HEIGHT_SIZE else GEAR_SIZE
	end
	-- (the helicopter's rows follow its rotors, as its keys do: still in the air with them off it
	-- shows START ROTORS and GET OUT, not the in-flight rows)
	refreshControls(heli, if heli then DriveController.flying() else tel.flying == true)
	if flying ~= lastFlying then
		lastFlying = flying
		u.unitLabel.Text = if heli then "METRES"
			elseif flying then "FLIGHT"
			elseif cfgUnit == "CADENCE" then "CADENCE"
			else "x1000"
	end

	-- speed
	local kmh = math.clamp(math.floor(math.abs(finite(tel.kmh)) + 0.5), 0, 999)
	if kmh ~= lastSpeed then
		lastSpeed = kmh
		u.speed.Text = SPEED_TEXT[kmh + 1]
	end

	-- The side panel (THROTTLE, BRAKE, TRACTION, ANTI-LOCK, the gearbox, ASSISTS) stays off in a
	-- race car (owner, 2026-12-03: too much on the race screen): a racer reads the gear and the
	-- speed, and the tyre gauge (PitHud) is the race's one grip readout. Free roam keeps it. While
	-- it is off nothing in it is written; the cached values still match what it last showed.
	local car = DriveController.vehicle()
	local side = not (car ~= nil and car:GetAttribute("Mode") == "Race")
	if side ~= sideShown then
		sideShown = side
		u.side.Visible = side
		u.sideKerb.Visible = side
	end

	-- pedals (quantised to 1/40 so the bars only redraw on a visible change)
	local thr = math.floor(math.clamp(finite(tel.throttle), 0, 1) * 40 + 0.5)
	if side and thr ~= lastThrottle then
		lastThrottle = thr
		u.throttleFill.Size = UDim2.fromScale(thr / 40, 1)
	end
	local brk = math.floor(math.clamp(finite(tel.brake), 0, 1) * 40 + 0.5)
	if side and brk ~= lastBrake then
		lastBrake = brk
		u.brakeFill.Size = UDim2.fromScale(brk / 40, 1)
	end

	-- rev lights
	local ledState: number
	if tel.limiter then
		ledState = if (os.clock() % 0.14) < 0.07 then 16 else 17
	else
		ledState = math.clamp(math.floor(finite(tel.shiftLight) * LED_COUNT + 0.5), 0, LED_COUNT)
	end
	if ledState ~= lastLedState then
		lastLedState = ledState
		setLeds(u, ledState)
	end

	-- assist lamps
	local tc, abs = tel.tc == true, tel.abs == true
	if side and (tc ~= lastTc or abs ~= lastAbs) then
		lastTc, lastAbs = tc, abs
		local available = lastAssists ~= "Pro"
		setLamp(u.tcLamp, u.tcText, tc, available)
		setLamp(u.absLamp, u.absText, abs, available)
	end
end

------------------------------------------------------------------------------------------------
-- Show / hide and screen fit

local function fitScale()
	local u = ui
	local camera = workspace.CurrentCamera
	if not u or not camera then
		return
	end
	local vp = camera.ViewportSize
	-- whole-number scale (crisp text); only windows shorter than SMALL_H shrink the tacho
	local s = Kit.hudScale(vp)
	if vp.Y < SMALL_H then
		s = math.clamp(vp.Y / SMALL_H, 0.42, 1)
	end
	if DriveInput.touchActive() then
		-- the touch pedals sit above the bottom 38 % of the screen: stay below them (a touchscreen
		-- laptop driven with the keyboard hides them, so the tacho keeps its size)
		s = math.min(s, (vp.Y * 0.36 - MARGIN) / ROOT_H)
		s = math.max(s, 0.3)
	end
	u.scale.Scale = s
	-- the bike panel (80 px tall) fits under the touch pedals at scale 1, so it never shrinks
	u.bike.scale.Scale = Kit.safeScale(Kit.hudScale(vp), BIKE_MIN_TEXT)
end

-- Whether the touch controls and whether a gamepad are the input in use (InputDevice: the window
-- getting focus back or typing keeps the device it was).
local function inputInUse(): (boolean, boolean)
	local device = InputDevice.last()
	local touchOnly = UserInputService.TouchEnabled
		and not UserInputService.KeyboardEnabled
		and not UserInputService.GamepadEnabled
	return device == "touch" or touchOnly, device == "gamepad"
end

-- A hint tag's key: the letter cap, or the gamepad's button picture when the platform has one.
local function setHintKey(letter: TextLabel, pad: boolean, code: Enum.KeyCode, keys: { keyboard: string, gamepad: string })
	local cap = letter.Parent
	local hint = cap and cap.Parent
	local pic = hint and hint:FindFirstChild("Pad")
	local image = if pad then UserInputService:GetImageForKeyCode(code) else ""
	local showPic = image ~= ""
	if pic and pic:IsA("ImageLabel") then
		if pic.Image ~= image then
			pic.Image = image
		end
		if pic.Visible ~= showPic then
			pic.Visible = showPic
		end
	end
	if cap and cap:IsA("GuiObject") and cap.Visible == showPic then
		cap.Visible = not showPic
	end
	local key = if pad then keys.gamepad else keys.keyboard
	if letter.Text ~= key then
		letter.Text = key
	end
end

-- The get-off and get-out hints: the key for the last input device; hidden on touch (DriveInput's
-- button), and the car's while getting out is not allowed.
function refreshHint()
	local u = ui
	if not u then
		return
	end
	local touch, pad = inputInUse()
	local b = u.bike
	local bikeShown = exitOk and not touch
	if b.hint.Visible ~= bikeShown then
		b.hint.Visible = bikeShown
	end
	setHintKey(b.hintKey, pad, HINT_PAD, HINT_KEYS)
	-- the flying vehicles list Space / A in their controls card instead (E climbs in the air)
	local spec = DriveController.spec()
	local flyer = DriveController.canFly() or (spec ~= nil and spec.heli ~= nil)
	local carShown = exitOk and not touch and not flyer
	if u.carHint.Visible ~= carShown then
		u.carHint.Visible = carShown
	end
	setHintKey(u.carHintKey, pad, CAR_HINT_PAD, CAR_HINT_KEYS)
	-- B has to be held (DriveInput EXIT_HOLD): the gamepad tag says so, and widens to fit
	local carAction = if pad then CAR_HINT_ACTION.gamepad else CAR_HINT_ACTION.keyboard
	local action = u.carHint:FindFirstChild("Action")
	if action and action:IsA("TextLabel") and action.Text ~= carAction then
		action.Text = carAction
		local w = math.ceil(TextService:GetTextSize(carAction, 14, Enum.Font.FredokaOne, Vector2.new(1000, 100)).X) + 2
		w = math.max(HINT_ACTION_W, w)
		action.Size = UDim2.fromOffset(w, HINT_H)
		u.carHint.Size = UDim2.fromOffset(HINT_W - HINT_ACTION_W + w, HINT_H)
	end
end

-- Flight controls: what each row shows, by vehicle and mode. Keyboard caps are words; a gamepad
-- shows the platform's own button pictures (UserInputService:GetImageForKeyCode).
type ControlRow = { keys: { Enum.KeyCode }, pad: { Enum.KeyCode }, action: string }
local K = Enum.KeyCode
local KEY_WORDS: { [Enum.KeyCode]: string } = {
	[K.E] = "E",
	[K.Q] = "Q",
	[K.F] = "F",
	[K.W] = "W",
	[K.S] = "S",
	[K.Up] = "UP",
	[K.Down] = "DOWN",
	[K.Space] = "SPACE",
}
local GET_OUT_ROW: ControlRow = { keys = { K.Space }, pad = { K.ButtonA }, action = "GET OUT" }
local function modeRows(heli: boolean, flying: boolean): { ControlRow }
	if heli then
		if not flying then
			return { { keys = { K.F }, pad = { K.DPadUp }, action = "START ROTORS" } }
		end
		return {
			{ keys = { K.E }, pad = { K.ButtonR1 }, action = "CLIMB" },
			{ keys = { K.Q }, pad = { K.ButtonL1 }, action = "DESCEND" },
			{ keys = { K.W }, pad = { K.ButtonR2 }, action = "FORWARD" },
			{ keys = { K.S }, pad = { K.ButtonL2 }, action = "BACK" },
			{ keys = { K.F }, pad = { K.DPadUp }, action = "STOP ROTORS" },
		}
	end
	if not flying then
		return { { keys = { K.F }, pad = { K.DPadUp }, action = "FLY" } }
	end
	return {
		{ keys = { K.E }, pad = { K.ButtonR1 }, action = "CLIMB" },
		{ keys = { K.Q }, pad = { K.ButtonL1 }, action = "DIVE" },
		{ keys = { K.Up, K.Down }, pad = { K.Thumbstick2 }, action = "NOSE UP AND DOWN" },
		{ keys = { K.F }, pad = { K.DPadUp }, action = "DRIVE" },
	}
end

-- The mode's rows, then Space / A to get out (it sets the vehicle down first in the air).
local function controlRows(heli: boolean, flying: boolean): { ControlRow }
	local rows = modeRows(heli, flying)
	table.insert(rows, GET_OUT_ROW)
	return rows
end

local function keyCap(parent: Instance, code: Enum.KeyCode, pad: boolean, order: number)
	local image = if pad then UserInputService:GetImageForKeyCode(code) else ""
	if image ~= "" then
		local pic = Instance.new("ImageLabel")
		pic.Name = "Key"
		pic.BackgroundTransparency = 1
		pic.Image = image
		pic.Size = UDim2.fromOffset(22, 22)
		pic.LayoutOrder = order
		pic.ZIndex = 6
		pic.Parent = parent
		return
	end
	local cap = Kit.frame({ Name = "Key", Color = C.White, Size = UDim2.fromOffset(0, 20), Radius = 4, ZIndex = 5, Parent = parent })
	cap.AutomaticSize = Enum.AutomaticSize.X
	cap.LayoutOrder = order
	Kit.stroke(cap, C.Outline, 2, 0)
	Kit.padding(cap, 5, 0)
	Kit.text({
		Name = "Letter",
		Text = KEY_WORDS[code] or string.upper(code.Name),
		Font = Kit.Fonts.Title,
		TextSize = 14,
		Color = C.Ink,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(0, 1),
		AutoX = true,
		ZIndex = 6,
		Parent = cap,
	})
end

local controlsShape = "" -- the card's last contents (vehicle kind, mode, device); "" = hidden

-- Shows the flight keys for a flying car or the helicopter (not on touch: DriveInput's FLY /
-- CLIMB / DIVE buttons say it); rebuilds the rows only when what they say changes.
function refreshControls(heli: boolean, flying: boolean)
	local u = ui
	if not u then
		return
	end
	local touch, pad = inputInUse()
	local show = not touch and not bikeMode and (heli or DriveController.canFly())
	local shape = if show
		then table.concat({ if heli then "heli" else "car", if flying then "air" else "ground", if pad then "pad" else "keys" }, ",")
		else ""
	if shape == controlsShape then
		return
	end
	controlsShape = shape
	refreshHint() -- the tacho's E hint is off in the flying vehicles
	local card = u.controls
	for _, child in card:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	card.Visible = show
	if not show then
		return
	end
	for i, row in controlRows(heli, flying) do
		local line = Instance.new("Frame")
		line.Name = "Row" .. i
		line.BackgroundTransparency = 1
		line.Size = UDim2.fromOffset(0, CONTROL_ROW_H)
		line.AutomaticSize = Enum.AutomaticSize.X
		line.LayoutOrder = i
		line.ZIndex = 5
		line.Parent = card
		Kit.list(line, 6, true, Enum.HorizontalAlignment.Left).VerticalAlignment = Enum.VerticalAlignment.Center
		for j, code in if pad then row.pad else row.keys do
			keyCap(line, code, pad, j)
		end
		local act = Kit.text({
			Name = "Action",
			Text = row.action,
			Font = Kit.Fonts.Title,
			TextSize = 14,
			Color = C.Text,
			Size = UDim2.fromOffset(0, CONTROL_ROW_H),
			AutoX = true,
			ZIndex = 5,
			Parent = line,
		})
		act.LayoutOrder = 100
	end
end

local function resetReadouts()
	shownFrac = 0
	lastRotation = math.huge
	lastGear = nil
	lastSpeed = -1
	lastThrottle = -1
	lastBrake = -1
	lastLedState = -1
	lastTc, lastAbs = nil, nil
	lastAssists, lastGearbox = nil, nil
	lastFlying = nil
	lastHeli = nil
	settingsClock = 0
	exitClock = 0
	cfgUnit = nil
	cfgMaxRpm = -1
	cfgRedline = -1
	lastBikeSpeed = -1
	lastEffort = -1
	lastEffortState = -1
	lastCadence = -1
	pushAt = -math.huge
end

-- A bicycle (the rider pedals): the bike panel. The motorbike has an engine, so it keeps the
-- tacho, the gears and the rev lights.
local function specIsBike(): boolean
	local spec = DriveController.spec()
	return spec ~= nil and spec.kind == "Bike" and spec.engine.rider == true
end

local function setShown(on: boolean)
	local u = ui
	if not u or on == wanted then
		return
	end
	wanted = on
	if slideTween then
		slideTween:Cancel()
		slideTween = nil
	end
	if on then
		resetReadouts()
		bikeMode = specIsBike()
		u.root.Visible = not bikeMode
		u.bike.root.Visible = bikeMode
		fitScale()
		u.root.Position = hiddenPos(ROOT_W, u.scale)
		u.bike.root.Position = hiddenPos(BIKE_W, u.bike.scale)
		u.gui.Enabled = true
		local t = TweenService:Create(if bikeMode then u.bike.root else u.root, SLIDE_IN, { Position = SHOWN_POS })
		slideTween = t
		t:Play()
	else
		local t = TweenService:Create(if bikeMode then u.bike.root else u.root, SLIDE_OUT, {
			Position = if bikeMode then hiddenPos(BIKE_W, u.bike.scale) else hiddenPos(ROOT_W, u.scale),
		})
		slideTween = t
		t.Completed:Once(function(state)
			if state == Enum.PlaybackState.Completed and not wanted then
				u.gui.Enabled = false
			end
		end)
		t:Play()
	end
end

local function refreshTeamColours()
	local u = ui
	if not u then
		return
	end
	u.bezelStroke.Color = teamAccent()
	paintKerb(u.sideKerb, teamKerb())
	if u.sideStripe then
		u.sideStripe.BackgroundColor3 = teamPrimary()
	end
end

function DriveHud.init()
	if ui then
		return
	end
	ui = build()
	fitScale()
	refreshHint()
	UserInputService.LastInputTypeChanged:Connect(function()
		refreshHint()
		fitScale() -- the touch pedals come and go with the input in use (DriveInput.touchActive)
	end)

	local function bindCamera()
		local camera = workspace.CurrentCamera
		if camera then
			camera:GetPropertyChangedSignal("ViewportSize"):Connect(fitScale)
		end
		fitScale()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(bindCamera)
	bindCamera()

	Players.LocalPlayer:GetAttributeChangedSignal("TeamId"):Connect(refreshTeamColours)
	DriveController.Changed:Connect(function()
		setShown(DriveController.active())
	end)
	setShown(DriveController.active())
	RunService.PreRender:Connect(update)
end

-- For other UI: whether the tachometer is on screen (e.g. to move things out of its corner).
function DriveHud.visible(): boolean
	return wanted
end

return DriveHud
