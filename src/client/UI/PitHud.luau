--!strict
-- Grand Prix tyres and pit stops on screen, for the local driver (Config/Tyres has the rules):
--   * the TYRES gauge: tyre grip left, in a small chip right under RaceHud's top stack (its
--     visible panels are measured every frame, so it follows wherever RaceHud puts them); it steps
--     aside while you drive down the pit lane and wait in your box, so PIT LANE sits right under
--     the lap panel and the arrow over the box has room below the HUD. On a short screen (a phone)
--     where even the arrow's lowest chevron would sit behind PIT LANE, PIT LANE steps aside too
--     until the car is in the box (CREW BUSY and PIT STOP still show);
--   * BOX BOX under it while the team calls the car in (PitCall);
--   * your team's box, only from the run up to the pit entry on the lap you are called in and
--     while you are on the pit lane: a bobbing arrow in team colours over it, facing the camera,
--     settling lower as you near the box and kept below these panels on screen (never lower than
--     just over a car in the box), with a YOUR BAY board that fades out rather than pass under
--     them, and a small pointer at the screen edge while the box is off screen;
--   * on the pit lane: PIT LANE, CREW BUSY, then PIT STOP with the crew's progress and GO GO GO
--     on release with new tyres.
-- Everything reads the race car's attributes (RaceService writes them: TyreWear, PitCall,
-- PitState, PitAt, PitServed, PitTeam; a pedal bicycle gets none of them, so it has none of
-- this; the Grand Prix Motorbike gets them all and pits like a car). The
-- arrow is client-only geometry, seen by this player only.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Teams = require(Shared.Config.Teams)
local Tyres = require(Shared.Config.Tyres)
local CircuitPath = require(Shared.Track.CircuitPath)
local PitLane = require(Shared.Track.PitLane)
local TrackPath = require(Shared.Track.TrackPath)
local Kit = require(script.Parent.Kit)

local PitHud = {}

local C = Kit.Colors
local F = Kit.Fonts
local player = Players.LocalPlayer

local COL_W = 240 -- design px
-- The tyre gauge, compact (owner, 2026-12-03: too much on the race screen): 180 x 28 with 16 px
-- text, was 240 x 36 at 18 px. Its caption is TYRES, not TRACTION: it is the grip left in the
-- tyres, and DriveHud's traction-control lamp had the same word for something else.
local GAUGE_W = 180
local GAUGE_H = 28
local GAUGE_LIP = 3
local GAUGE_TEXT = 16
local GAUGE_PLATE_W = 74 -- the TYRES plate's rake (racing trim, as the NEXT RACE chip; TYRES at 16 px is 50 px)
local CALL_H = 52
local GAP = 6
local BAR_W = 40
-- the edge pointer (design px): a pill with YOUR BAY and a chevron just outside it, the chevron
-- this far in from the screen edge (further from the top, clear of the Roblox buttons)
local POINTER_W, POINTER_H = 112, 32
local CHEVRON = 28
local EDGE_SIDE = 20
local EDGE_TOP = 72
local GO_TIME = 1.6 -- seconds GO GO GO stays up after the release
-- the arrow's tip (where the chevron's arms meet) over the box, in studs: ARROW_HEIGHT from afar,
-- easing down to ARROW_LOW over the last LOW_FAR to LOW_NEAR studs of the run in. The chase lens
-- sits about 8 studs up, so at any distance that height lands on the horizon band about a third of
-- the way down the screen, where the HUD panels end on a window up to about 720 px tall: each frame
-- the tip is also capped so the shaft's top (ARROW_TOP over the tip), at the top of its bob, stays
-- ARROW_CLEAR px (design, scaled with the HUD) under any panel it would pass behind. It eases to
-- the new height so it never pops: down quickly (ARROW_DROP, 1/s), so it keeps up with a cap that
-- falls as the car closes in and stays clear, and up gently (ARROW_EASE). The bob never takes the
-- tip under ARROW_FLOOR, which clears a GP-1 and its seated driver waiting in the box (the crew
-- stand beside the box, not under it). Where even the chevron at the floor (its top, CHEVRON_TOP
-- over the tip, at the middle of the bob) is behind PIT LANE and nothing above it, PIT LANE steps
-- aside for the rest of the run in, but only while the car is more than ASIDE_FAR from the box:
-- closer, CREW BUSY or PIT STOP is about to take its place, so hiding it would only read as a
-- flicker (on a desktop window, 600 px tall or more, it never steps aside).
local ARROW_HEIGHT = 11
local ARROW_LOW = 7.5
local LOW_FAR, LOW_NEAR = 60, 12
local ARROW_FLOOR = 5.5
local BOB = 0.8 -- studs either way
local SHAFT_Y, SHAFT_H = 3.4, 4.6 -- the shaft's centre over the tip, and its length
local ARROW_TOP = SHAFT_Y + SHAFT_H / 2
local ARM_LEN, ARM_ANGLE = 4.2, 0.75 -- the chevron's arms (1.4 thick), and their angle off upright
local CHEVRON_TOP = math.cos(ARM_ANGLE) * ARM_LEN + 0.7 * math.sin(ARM_ANGLE) -- the arms' top over the tip
local ARROW_HALF_W = 3.4 -- the chevron's half width (studs, arms and their thickness)
local ARROW_CLEAR = 8
local ARROW_EASE = 6
local ARROW_DROP = 20
local ASIDE_FAR = 30
local SWAY = 0.2 -- rad: the arrow faces the camera, swaying this much either way so it shows depth
local BOARD_RANGE = 400 -- studs: the YOUR BAY label shows this close to the box
local BOARD_W, BOARD_H = 150, 40 -- px
local BOARD_LIFT = 4.8 -- studs from the shaft's centre to the board's (just over the top of the shaft)
-- the board fades out this close (px) to the HUD panels at the top of the screen instead of passing
-- under them, and back in once it is BOARD_BACK clear (the gap stops it flickering as it bobs)
local BOARD_CLEAR, BOARD_BACK = 36, 52
local BOARD_FADE = 8 -- 1/s
local APPROACH = 320 -- studs of lap before the pit entry over which a called car is shown its box
local FALLBACK_TOP = 64

type Ui = {
	gui: ScreenGui,
	col: Frame,
	scale: UIScale,
	gauge: Frame,
	gaugeFill: Frame,
	gaugePct: TextLabel,
	call: Frame,
	status: Frame,
	statusTitle: TextLabel,
	statusSub: TextLabel,
	statusBar: Frame,
	statusFill: Frame,
	pointer: Frame,
	pointerScale: UIScale,
	pointerArrow: Frame,
	pointerLabel: TextLabel,
}

type Arrow = {
	model: Model,
	parts: { BasePart },
	offsets: { CFrame },
	board: BillboardGui,
	pill: Frame,
	pillStroke: UIStroke?,
	label: TextLabel,
	team: string,
	yaw: number, -- last heading toward the camera
	height: number?, -- the tip's height over the box (before the bob), eased; nil until placed
	blocked: boolean, -- this frame, PIT LANE alone hides the chevron at the floor (ASIDE_FAR out or more)
	shown: number, -- board opacity, 0..1
	clear: boolean, -- the board is clear of the HUD (fading in), else fading out
}

local ui: Ui? = nil
local arrow: Arrow? = nil
local stack: GuiObject? = nil
local lastState: string? = nil
local aside = false -- PIT LANE has stepped aside for the arrow this time down the lane
local goUntil = 0
local callShown = false
local pathHint: number? = nil -- last nearest lap frame of the car (TrackPath.nearest)

local function str(v: any): string?
	return if type(v) == "string" then v else nil
end

local function num(v: any): number?
	return if type(v) == "number" and v == v then v else nil
end

------------------------------------------------------------------------------------------------
-- Building

local function chip(parent: Instance, name: string, h: number, color: Color3, order: number, w: number?): Frame
	local f = Kit.frame({
		Name = name,
		Size = UDim2.fromOffset(w or COL_W, h),
		Color = color,
		Radius = 10,
		Stroke = true,
		Parent = parent,
		LayoutOrder = order,
	})
	Kit.bevel(f, if h >= 44 then 4 else 2)
	f.Visible = false
	return f
end

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "PitHud"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 3

	local col = Instance.new("Frame")
	col.Name = "Column"
	col.BackgroundTransparency = 1
	col.Size = UDim2.fromOffset(COL_W, GAUGE_H + GAP + CALL_H + GAP + CALL_H)
	col.Position = UDim2.fromOffset(0, FALLBACK_TOP)
	col.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = col
	Kit.list(col, GAP, false, Enum.HorizontalAlignment.Center)

	-- the tyre gauge: TYRES on a raked yellow plate (like the NEXT RACE chip), a bar, the grip left
	local gauge = chip(col, "Tyres", GAUGE_H, C.Carbon, 1, GAUGE_W)
	local plate = Kit.rakedPlate(gauge, C.Yellow, GAUGE_PLATE_W, {
		Name = "Plate",
		PanelWidth = GAUGE_W,
		PanelHeight = GAUGE_H,
		Radius = 10,
		Lip = GAUGE_LIP,
		ZIndex = 1,
	})
	Kit.text({
		Name = "Title",
		Text = "TYRES",
		Font = F.Title,
		TextSize = GAUGE_TEXT,
		Color = C.Ink,
		Size = UDim2.new(1, -10, 1, 0),
		Position = UDim2.fromOffset(10, 0),
		Outline = true,
		Parent = plate.face,
	})
	local well = Kit.frame({
		Name = "Well",
		Size = UDim2.fromOffset(BAR_W, 12),
		Position = UDim2.fromOffset(GAUGE_PLATE_W + 14, (GAUGE_H - GAUGE_LIP - 12) // 2),
		Color = C.PanelDark,
		Radius = 6,
		ZIndex = 2,
		Parent = gauge,
	})
	local fill = Kit.frame({
		Name = "Fill",
		Size = UDim2.fromScale(1, 1),
		Color = C.Green,
		Radius = 6,
		Parent = well,
	})
	local pct = Kit.text({
		Name = "Percent",
		Text = "100%",
		Font = F.Title,
		TextSize = GAUGE_TEXT,
		Size = UDim2.fromOffset(44, GAUGE_H - GAUGE_LIP),
		Position = UDim2.fromOffset(GAUGE_W - 52, 0),
		XAlign = Enum.TextXAlignment.Right,
		Outline = true,
		Parent = gauge,
	})

	-- BOX BOX: the team calls you in
	local call = chip(col, "BoxBox", CALL_H, C.Red, 2)
	Kit.text({
		Name = "Title",
		Text = "BOX BOX",
		Font = F.Title,
		TextSize = 28,
		Size = UDim2.new(1, 0, 0, 30),
		Position = UDim2.fromOffset(0, 2),
		XAlign = Enum.TextXAlignment.Center,
		Outline = true,
		Parent = call,
	})
	Kit.text({
		Name = "Sub",
		Text = "Pit this lap for new tyres",
		Font = F.Body,
		TextSize = 14,
		Size = UDim2.new(1, 0, 0, 16),
		Position = UDim2.fromOffset(0, 30),
		XAlign = Enum.TextXAlignment.Center,
		Parent = call,
	})
	-- racing trim: white speed chevrons either side of BOX BOX
	Kit.chevrons(call, 12, 8, 3, C.White, 10, { Name = "ChevronsLeft" })
	Kit.chevrons(call, COL_W - 12 - 36, 8, 3, C.White, 10, { Name = "ChevronsRight" })

	-- the stop itself
	local status = chip(col, "PitStatus", CALL_H, C.Panel, 3)
	local statusTitle = Kit.text({
		Name = "Title",
		Text = "PIT LANE",
		Font = F.Title,
		TextSize = 24,
		Size = UDim2.new(1, 0, 0, 28),
		Position = UDim2.fromOffset(0, 2),
		XAlign = Enum.TextXAlignment.Center,
		Outline = true,
		Parent = status,
	})
	local statusSub = Kit.text({
		Name = "Sub",
		Text = "Stop in your box",
		Font = F.Body,
		TextSize = 14,
		Size = UDim2.new(1, 0, 0, 16),
		Position = UDim2.fromOffset(0, 30),
		XAlign = Enum.TextXAlignment.Center,
		Parent = status,
	})
	local statusBar = Kit.frame({
		Name = "Progress",
		Size = UDim2.fromOffset(COL_W - 32, 10),
		Position = UDim2.fromOffset(16, 33),
		Color = C.PanelDark,
		Radius = 5,
		Parent = status,
	})
	local statusFill = Kit.frame({
		Name = "Fill",
		Size = UDim2.fromScale(0, 1),
		Color = C.Yellow,
		Radius = 5,
		Parent = statusBar,
	})
	statusBar.Visible = false

	-- the edge pointer toward your box while it is off screen
	local pointer = Kit.frame({
		Name = "BayPointer",
		Size = UDim2.fromOffset(POINTER_W, POINTER_H),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Color = C.Carbon,
		Radius = 10,
		Stroke = true,
		Parent = gui,
	})
	pointer.Visible = false
	local pointerScale = Instance.new("UIScale")
	pointerScale.Parent = pointer
	local pointerLabel = Kit.text({
		Name = "Label",
		Text = "YOUR BAY",
		Font = F.Title,
		TextSize = 16,
		Size = UDim2.fromScale(1, 1),
		XAlign = Enum.TextXAlignment.Center,
		Outline = true,
		Parent = pointer,
	})
	-- a chevron (two bars) that turns to point at the box; no text on it. GuiObject.Rotation is
	-- clockwise about each bar's centre: the upper bar turned down and the lower one up meet at
	-- the right, so at Rotation 0 the tip points to +X.
	local pointerArrow = Instance.new("Frame")
	pointerArrow.Name = "Arrow"
	pointerArrow.BackgroundTransparency = 1
	pointerArrow.AnchorPoint = Vector2.new(0.5, 0.5)
	pointerArrow.Size = UDim2.fromOffset(CHEVRON, CHEVRON)
	pointerArrow.Parent = pointer
	for k, sign in { -1, 1 } do
		local bar = Kit.frame({
			Name = "Bar" .. k,
			Size = UDim2.fromOffset(16, 6),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromOffset(CHEVRON - 4, CHEVRON / 2 + sign * 5),
			Color = C.Yellow,
			Radius = 3,
			Stroke = true,
			Parent = pointerArrow,
		})
		bar.Rotation = -sign * 40
	end

	Kit.crisp(col, true)
	Kit.crisp(pointer, true)
	gui.Parent = player:WaitForChild("PlayerGui")
	return {
		gui = gui,
		col = col,
		scale = scale,
		gauge = gauge,
		gaugeFill = fill,
		gaugePct = pct,
		call = call,
		status = status,
		statusTitle = statusTitle,
		statusSub = statusSub,
		statusBar = statusBar,
		statusFill = statusFill,
		pointer = pointer,
		pointerScale = pointerScale,
		pointerArrow = pointerArrow,
		pointerLabel = pointerLabel,
	}
end

-- Neon in a dark team colour (Blue, Green) reads as black: lift it to a readable brightness.
local function arrowColor(hex: string): Color3
	local c = Color3.fromHex(hex)
	local h, s, v = c:ToHSV()
	return if v < 0.72 then Color3.fromHSV(h, s, 0.72) else c
end

-- The bobbing arrow over your team's box (client-only parts).
local function buildArrow(teamId: string): Arrow?
	local team = Teams.ById[teamId]
	if not team then
		return nil
	end
	local color = arrowColor(team.primary)
	local model = Instance.new("Model")
	model.Name = "PitBayArrow"
	local parts: { BasePart } = {}
	local offsets: { CFrame } = {}
	local function add(name: string, size: Vector3, offset: CFrame)
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Color = color
		p.Material = Enum.Material.Neon
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Parent = model
		table.insert(parts, p)
		table.insert(offsets, offset)
	end
	-- a down arrow from strokes in its local XY plane, which stepArrow keeps facing the camera:
	-- the shaft and a chevron whose arms meet at the tip (they cross at an angle, so no faces share
	-- a plane). The dark outline keeps a light team colour (Silver) off a bright sky.
	local arm, a = ARM_LEN, ARM_ANGLE
	add("Shaft", Vector3.new(1.4, SHAFT_H, 1.4), CFrame.new(0, SHAFT_Y, 0))
	add("ArmL", Vector3.new(1.4, arm, 1.4), CFrame.new(-math.sin(a) * arm / 2, math.cos(a) * arm / 2, 0) * CFrame.Angles(0, 0, a))
	add("ArmR", Vector3.new(1.4, arm, 1.4), CFrame.new(math.sin(a) * arm / 2, math.cos(a) * arm / 2, 0) * CFrame.Angles(0, 0, -a))
	local hl = Instance.new("Highlight")
	hl.FillTransparency = 1
	hl.OutlineColor = C.Outline
	hl.OutlineTransparency = 0
	hl.DepthMode = Enum.HighlightDepthMode.Occluded
	hl.Parent = model
	model.Parent = workspace

	local board = Instance.new("BillboardGui")
	board.Name = "YourBay"
	board.Size = UDim2.fromOffset(BOARD_W, BOARD_H)
	board.StudsOffsetWorldSpace = Vector3.new(0, BOARD_LIFT, 0)
	board.AlwaysOnTop = false -- hidden behind buildings like the arrow itself
	board.LightInfluence = 0
	board.MaxDistance = BOARD_RANGE
	board.Adornee = parts[1]
	local pillColor = Color3.fromHex(team.primary)
	local pill = Kit.frame({
		Name = "Pill",
		Size = UDim2.fromScale(1, 1),
		Color = pillColor,
		Radius = 12,
		Stroke = true,
		Parent = board,
	})
	local ink = Kit.inkOn(pillColor, 22)
	local label = Kit.text({
		Name = "Label",
		Text = "YOUR BAY",
		Font = F.Title,
		TextSize = 22,
		Size = UDim2.fromScale(1, 1),
		XAlign = Enum.TextXAlignment.Center,
		Color = ink,
		Outline = ink == C.Text,
		Parent = pill,
	})
	board.Parent = model
	return {
		model = model,
		parts = parts,
		offsets = offsets,
		board = board,
		pill = pill,
		pillStroke = pill:FindFirstChildOfClass("UIStroke"),
		label = label,
		team = teamId,
		yaw = 0,
		height = nil,
		blocked = false,
		shown = 1,
		clear = true,
	}
end

local function dropArrow()
	local a = arrow
	if a then
		a.model:Destroy()
		arrow = nil
	end
end

------------------------------------------------------------------------------------------------
-- Every frame

local function myCar(): Model?
	local f = workspace:FindFirstChild("Vehicles")
	local m = f and f:FindFirstChild("Vehicle_" .. player.UserId)
	if m and m:IsA("Model") and m:GetAttribute("Mode") == "Race" then
		return m
	end
	return nil
end

local function racing(): boolean
	local s = workspace:GetAttribute("RaceState")
	return s == Races.States.Racing or s == Races.States.Finishing
end

-- RaceHud's top stack: placed right under its lowest visible panel, at its scale.
local function topStack(): GuiObject?
	local s = stack
	if s and s.Parent then
		return s
	end
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local hud = pg and pg:FindFirstChild("RaceHud")
	local found = hud and hud:FindFirstChild("TopStack")
	if found and found:IsA("GuiObject") then
		stack = found
		return found
	end
	return nil
end

local function layout(u: Ui)
	local origin = u.gui.AbsolutePosition
	local s = topStack()
	local scale = 1
	local x, y = 0, FALLBACK_TOP
	local camera = workspace.CurrentCamera
	local area = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	if s and s.Visible then
		local sc = s:FindFirstChildOfClass("UIScale")
		scale = if sc then sc.Scale else 1
		local bottom = s.AbsolutePosition.Y
		for _, child in s:GetChildren() do
			if child:IsA("GuiObject") and child.Visible then
				bottom = math.max(bottom, child.AbsolutePosition.Y + child.AbsoluteSize.Y)
			end
		end
		x = s.AbsolutePosition.X + s.AbsoluteSize.X / 2 - origin.X
		y = bottom + GAP * scale - origin.Y
	else
		x = area.X / 2
	end
	u.scale.Scale = scale
	u.col.Position = UDim2.fromOffset(math.floor(x - COL_W * scale / 2 + 0.5), math.floor(y + 0.5))
end

-- Green on fresh tyres, yellow and orange as they wear toward the knee (they still grip close to
-- new), red under the BOX call where they go off (Config/Tyres: the knee and the call are 60 %).
local function gaugeColor(traction: number): Color3
	if traction >= 85 then
		return C.Green
	elseif traction >= 72 then
		return C.Yellow
	elseif traction >= Tyres.BOX_CALL then
		return C.Orange
	end
	return C.Red
end

local function setStatus(u: Ui, title: string, sub: string, color: Color3, progress: number?)
	u.status.BackgroundColor3 = color
	if u.statusTitle.Text ~= title then
		u.statusTitle.Text = title
	end
	u.statusSub.Visible = progress == nil
	if u.statusSub.Text ~= sub then
		u.statusSub.Text = sub
	end
	u.statusBar.Visible = progress ~= nil
	if progress then
		u.statusFill.Size = UDim2.fromScale(math.clamp(progress, 0, 1), 1)
	end
	u.status.Visible = true
end

local function smooth(u: number): number
	local c = math.clamp(u, 0, 1)
	return c * c * (3 - 2 * c)
end

-- A viewport point (Camera:WorldToViewportPoint) in this ScreenGui's own coordinates. The gui
-- ignores the top-bar inset, so on a desktop the two are the same; on a phone DeviceSafeInsets
-- trims it to the safe area (taken as even on both sides).
local function toLocal(u: Ui, p: Vector2, vp: Vector2): Vector2
	return p - (vp - u.gui.AbsoluteSize) / 2
end

-- `bottom`, or `b` (a panel's bottom edge, local px) if that is lower and the panel, from `left`
-- to `right`, reaches across any of x0..x1.
local function lowerOf(x0: number, x1: number, bottom: number?, left: number, right: number, b: number): number?
	if x1 <= left or x0 >= right then
		return bottom
	end
	return if bottom and bottom >= b then bottom else b
end

-- The same for `g` if it is a visible panel.
local function lowerEdge(u: Ui, g: GuiObject, x0: number, x1: number, bottom: number?): number?
	if not g.Visible then
		return bottom
	end
	local p = g.AbsolutePosition - u.gui.AbsolutePosition
	local s = g.AbsoluteSize
	return lowerOf(x0, x1, bottom, p.X, p.X + s.X, p.Y + s.Y)
end

-- The lowest bottom edge (local px) of the HUD panels at the top of the screen (this column and
-- RaceHud's top stack, the ones stepBoard keeps the board off) across x0..x1, or nil if none; and
-- the same leaving out the status chip (PIT LANE and the rest), the lowest panel in the column.
-- The status chip's box is worked out from the column (under the gauge and BOX BOX while they
-- show) rather than read: on the frame it pops in, or the gauge above it steps aside, the list
-- layout may not have moved it yet, and one stale frame is enough to set PIT LANE aside for a
-- whole run down the lane.
local function hudBottom(u: Ui, x0: number, x1: number): (number?, number?)
	local bottom = lowerEdge(u, u.gauge, x0, x1, nil)
	bottom = lowerEdge(u, u.call, x0, x1, bottom)
	local s = topStack()
	if s and s.Visible then
		for _, child in s:GetChildren() do
			if child:IsA("GuiObject") then
				bottom = lowerEdge(u, child, x0, x1, bottom)
			end
		end
	end
	if not u.status.Visible then
		return bottom, bottom
	end
	local k = u.scale.Scale
	local p = u.col.AbsolutePosition - u.gui.AbsolutePosition
	local top = p.Y + (if u.gauge.Visible then (GAUGE_H + GAP) * k else 0) + (if u.call.Visible then (CALL_H + GAP) * k else 0)
	return lowerOf(x0, x1, bottom, p.X, p.X + COL_W * k, top + CALL_H * k), bottom
end

-- Where the shaft's top lands on screen (local px) with the tip `h` studs over `box` at the top of
-- its bob, and its depth in front of the camera (not above 0 behind it).
local function shaftTop(u: Ui, camera: Camera, box: Vector3, h: number): (Vector2, number)
	local p = camera:WorldToViewportPoint(box + Vector3.new(0, h + ARROW_TOP + BOB, 0))
	return toLocal(u, Vector2.new(p.X, p.Y), camera.ViewportSize), p.Z
end

-- The highest tip height over `box` (ARROW_FLOOR + BOB up to ARROW_HEIGHT) that keeps the shaft's
-- top, at the top of the bob, ARROW_CLEAR px under the HUD panels the arrow lines up with on
-- screen. ARROW_HEIGHT when no panel is in the way (or the box is behind the camera); the lowest
-- height when even that cannot clear them (into the box, the painted box and the chevron under the
-- panels say enough). A higher point is never lower on screen, so it bisects. Also whether, at that
-- lowest height, the status chip hides the chevron's top (CHEVRON_TOP, the middle of the bob)
-- while the panels above it would not, so stepping it aside would show the chevron.
local function arrowCap(u: Ui, box: Vector3): (number, boolean)
	local camera = workspace.CurrentCamera
	local lo, hi = ARROW_FLOOR + BOB, ARROW_HEIGHT
	if not camera then
		return hi, false
	end
	local high, depthHigh = shaftTop(u, camera, box, hi)
	local low, depthLow = shaftTop(u, camera, box, lo)
	if depthHigh <= 0 or depthLow <= 0 then
		return hi, false
	end
	-- the chevron's half width on screen at that depth (FieldOfView is the vertical one)
	local depth = math.min(depthHigh, depthLow)
	local half = ARROW_HALF_W * camera.ViewportSize.Y / (2 * depth * math.tan(math.rad(camera.FieldOfView) / 2))
	local m = ARROW_CLEAR * u.scale.Scale
	local bottom, above = hudBottom(u, math.min(high.X, low.X) - half - m, math.max(high.X, low.X) + half + m)
	if not bottom then
		return hi, false
	end
	local limit = bottom + m
	local cp = camera:WorldToViewportPoint(box + Vector3.new(0, lo + CHEVRON_TOP, 0))
	local chevron = toLocal(u, Vector2.new(cp.X, cp.Y), camera.ViewportSize).Y
	local blocked = chevron < limit and (above == nil or chevron >= above + m)
	if high.Y >= limit then
		return hi, blocked
	elseif low.Y < limit then
		return lo, blocked
	end
	for _ = 1, 10 do
		local mid = (lo + hi) / 2
		local at = shaftTop(u, camera, box, mid)
		if at.Y >= limit then
			lo = mid
		else
			hi = mid
		end
	end
	return lo, blocked
end

-- The arrow over the box, bobbing and facing the camera (never edge-on), lower as `from` (the car)
-- closes on the box and kept under the HUD panels on screen.
local function stepArrow(u: Ui, show: boolean, teamId: string?, t: number, dt: number, from: Vector3): PitLane.Bay?
	local bay = if show then PitLane.bay(teamId) else nil
	if not bay or not teamId then
		dropArrow()
		return nil
	end
	local a = arrow
	if a and a.team ~= teamId then
		dropArrow()
		a = nil
	end
	if not a then
		a = buildArrow(teamId)
		arrow = a
	end
	if not a then
		return nil
	end
	local box = bay.box.Position
	local gap = Vector3.new(from.X - box.X, 0, from.Z - box.Z).Magnitude
	local want = ARROW_LOW + (ARROW_HEIGHT - ARROW_LOW) * smooth((gap - LOW_NEAR) / (LOW_FAR - LOW_NEAR))
	local cap, blocked = arrowCap(u, box)
	local target = math.max(ARROW_FLOOR + BOB, math.min(want, cap))
	local was = a.height
	local rate = if was and target < was then ARROW_DROP else ARROW_EASE
	local height = if was then was + (target - was) * (1 - math.exp(-rate * dt)) else target
	a.height = height
	a.blocked = blocked and gap > ASIDE_FAR
	local centre = box + Vector3.new(0, height + math.sin(t * 3) * BOB, 0)
	-- its local +Z (the face of the chevron) toward the camera
	local camera = workspace.CurrentCamera
	if camera then
		local d = camera.CFrame.Position - centre
		if d.X * d.X + d.Z * d.Z > 0.01 then
			a.yaw = math.atan2(d.X, d.Z)
		end
	end
	local base = CFrame.new(centre) * CFrame.Angles(0, a.yaw + math.sin(t * 1.3) * SWAY, 0)
	local cfs = table.create(#a.parts, base)
	for i, off in a.offsets do
		cfs[i] = base * off
	end
	workspace:BulkMoveTo(a.parts, cfs, Enum.BulkMoveMode.FireCFrameChanged)
	return bay
end

-- Is the rectangle (local px) within `m` px of `g`, a visible HUD panel at the top of the screen,
-- or above it (in the strip between the panel and the screen's top edge)?
local function nearPanel(u: Ui, g: GuiObject, x0: number, y0: number, x1: number, m: number): boolean
	if not g.Visible then
		return false
	end
	local p = g.AbsolutePosition - u.gui.AbsolutePosition
	local s = g.AbsoluteSize
	return x1 + m > p.X and x0 - m < p.X + s.X and y0 - m < p.Y + s.Y
end

-- The YOUR BAY board fades out instead of passing under the HUD panels at the top of the screen
-- (this column and RaceHud's top stack), which on a window up to about 720 px tall it would for
-- most of the run in (it rides over the arrow, which only just clears them), and
-- stays out while it is above them; the arrow under it and the painted box say enough from there.
local function stepBoard(u: Ui, a: Arrow, dt: number)
	local camera = workspace.CurrentCamera
	local clear = a.clear
	if camera then
		local centre = a.parts[1].Position + Vector3.new(0, BOARD_LIFT, 0)
		local p = camera:WorldToViewportPoint(centre)
		if p.Z > 0 then -- in front of the camera (on screen or not); behind it, nothing changes
			local c = toLocal(u, Vector2.new(p.X, p.Y), camera.ViewportSize)
			local x0, y0, x1 = c.X - BOARD_W / 2, c.Y - BOARD_H / 2, c.X + BOARD_W / 2
			local m = (if a.clear then BOARD_CLEAR else BOARD_BACK) * u.scale.Scale
			local near = nearPanel(u, u.gauge, x0, y0, x1, m) or nearPanel(u, u.call, x0, y0, x1, m) or nearPanel(u, u.status, x0, y0, x1, m)
			local s = topStack()
			if not near and s and s.Visible then
				for _, child in s:GetChildren() do
					if child:IsA("GuiObject") and nearPanel(u, child, x0, y0, x1, m) then
						near = true
						break
					end
				end
			end
			clear = not near
		end
	end
	a.clear = clear
	local target = if clear then 1 else 0
	if a.shown == target then
		return
	end
	local step = BOARD_FADE * dt
	a.shown = if a.shown < target then math.min(target, a.shown + step) else math.max(target, a.shown - step)
	local t = 1 - a.shown
	a.board.Enabled = a.shown > 0
	a.pill.BackgroundTransparency = t
	local stroke = a.pillStroke
	if stroke then
		stroke.Transparency = t
	end
	a.label.TextTransparency = t -- the label's outline follows it (Kit.textStroke)
end

-- The edge pointer, while the box is off screen: the chevron on the screen edge on the box's side
-- (for a box behind the camera, the side to turn to) and the pill just inside it.
local function stepPointer(u: Ui, target: Vector3?, scale: number)
	local camera = workspace.CurrentCamera
	if not target or not camera then
		u.pointer.Visible = false
		return
	end
	local vp = camera.ViewportSize
	local p, onScreen = camera:WorldToViewportPoint(target)
	local rel = camera.CFrame:PointToObjectSpace(target)
	if onScreen and rel.Z < 0 then
		u.pointer.Visible = false
		return
	end
	local centre = vp / 2
	local dir: Vector2
	if rel.Z < 0 then
		dir = Vector2.new(p.X, p.Y) - centre -- ahead, off the side of the screen
	else
		dir = Vector2.new(if rel.X >= 0 then 1 else -1, 0.3) -- behind: the way to turn, a little low
	end
	if dir.Magnitude < 1e-3 then
		dir = Vector2.new(0, 1)
	end
	dir = dir.Unit
	-- the chevron's centre, pushed out along `dir` to the edge margins
	local side = (EDGE_SIDE + CHEVRON / 2) * scale
	local x0, x1 = side, vp.X - side
	local y0, y1 = math.max(EDGE_TOP * scale, side), vp.Y - side
	local k = math.huge
	if dir.X > 1e-3 then
		k = math.min(k, (x1 - centre.X) / dir.X)
	elseif dir.X < -1e-3 then
		k = math.min(k, (x0 - centre.X) / dir.X)
	end
	if dir.Y > 1e-3 then
		k = math.min(k, (y1 - centre.Y) / dir.Y)
	elseif dir.Y < -1e-3 then
		k = math.min(k, (y0 - centre.Y) / dir.Y)
	end
	local at = centre + dir * math.max(0, k)
	-- the pill sits inward of the chevron (design px, scaled by the pointer's UIScale)
	local reach = Vector2.new(dir.X * (POINTER_W / 2 + CHEVRON / 2 + 2), dir.Y * (POINTER_H / 2 + CHEVRON / 2 + 2))
	local pill = toLocal(u, at - reach * scale, vp)
	u.pointerScale.Scale = scale
	u.pointer.Position = UDim2.fromOffset(math.floor(pill.X + 0.5), math.floor(pill.Y + 0.5))
	u.pointerArrow.Rotation = math.deg(math.atan2(dir.Y, dir.X))
	u.pointerArrow.Position = UDim2.new(0.5, math.floor(reach.X + 0.5), 0.5, math.floor(reach.Y + 0.5))
	u.pointer.Visible = true
end

-- The car is on the last APPROACH studs of lap before the pit entry (or just past it, until the
-- server has it on the lane).
local function nearEntry(car: Model): boolean
	local root = car.PrimaryPart
	if not root then
		return false
	end
	local path = CircuitPath.get()
	local idx = TrackPath.nearest(path, root.Position, pathHint)
	pathHint = idx
	local x = PitLane.signed(path.frames[idx].distance)
	local entry = PitLane.window().entry
	return x >= entry - APPROACH and x <= entry + 60
end

local function step(dt: number)
	local u = ui
	if not u then
		return
	end
	local t = os.clock()
	local car = if racing() then myCar() else nil
	if car and car:GetAttribute("TyreWear") == nil then
		car = nil -- a car without tyre attributes (a bicycle) has no gauge and never pits
	end
	if not car then
		u.gauge.Visible = false
		u.call.Visible = false
		u.status.Visible = false
		u.pointer.Visible = false
		callShown = false
		lastState = nil
		aside = false
		dropArrow()
		return
	end
	layout(u)
	-- the gauge
	local wear = num(car:GetAttribute("TyreWear")) or 0
	local traction = math.clamp(Tyres.FULL - wear, 0, Tyres.FULL)
	local shown = math.floor(traction + 0.5)
	local pctText = ("%d%%"):format(shown)
	if u.gaugePct.Text ~= pctText then
		u.gaugePct.Text = pctText
	end
	u.gaugeFill.Size = UDim2.fromScale(traction / Tyres.FULL, 1)
	u.gaugeFill.BackgroundColor3 = gaugeColor(traction)
	-- the call and the stop; on the lane (driving to the box, or waiting in it) the gauge steps
	-- aside so PIT LANE / CREW BUSY sits right under the lap panel, 42 px higher, and the arrow
	-- over the box has room below; it is back for the stop itself and shows the new tyres
	local state = str(car:GetAttribute("PitState"))
	u.gauge.Visible = state ~= "Lane" and state ~= "Wait"
	local call = car:GetAttribute("PitCall") == true and state == nil
	if call ~= callShown then
		callShown = call
		if call then
			u.call.Visible = true
			Kit.attention(u.call, "pulse", { Color = C.Yellow })
		else
			Kit.stopAttention(u.call, "pulse")
			u.call.Visible = false
		end
	end
	-- GO GO GO only for a stop that fitted new tyres (an abandoned one turns "Out" too)
	if lastState == "Service" and state == "Out" and car:GetAttribute("PitServed") == true then
		goUntil = t + GO_TIME
	end
	if state ~= lastState then
		-- (CREW BUSY pops back in if PIT LANE had stepped aside)
		if state == "Lane" or state == "Service" or (state == "Out" and goUntil > t) or (aside and state == "Wait") then
			Kit.popIn(u.status)
		end
		lastState = state
		aside = false
	end
	if state == "Lane" then
		setStatus(u, "PIT LANE", "Stop in your box", C.Panel, nil)
	elseif state == "Wait" then
		setStatus(u, "CREW BUSY", "Wait in your box", C.Orange, nil)
	elseif state == "Service" then
		local at = num(car:GetAttribute("PitAt")) or 0
		local e = workspace:GetServerTimeNow() - at
		setStatus(u, "PIT STOP", "", C.Panel, e / Tyres.STOP_TIME)
	elseif state == "Out" and goUntil > t then
		setStatus(u, "GO GO GO", "Fresh tyres", C.Green, nil)
	else
		u.status.Visible = false
	end
	if aside then
		u.status.Visible = false -- PIT LANE stays aside until the state changes (no flicker as it bobs)
	end

	-- your box: on the pit lane, and on the run up to the pit entry while you are called in
	local wantArrow = state == "Lane" or state == "Wait" or (call and nearEntry(car))
	local bay = stepArrow(u, wantArrow, str(car:GetAttribute("PitTeam")), t, dt, car:GetPivot().Position)
	local a = arrow
	-- on a short screen even the chevron at the floor sits behind PIT LANE: step it aside, so the
	-- arrow only has to clear the lap panel (from the next frame on)
	if state == "Lane" and not aside and a and a.blocked then
		aside = true
		u.status.Visible = false
	end
	if bay and a then
		stepBoard(u, a, dt)
	end
	stepPointer(u, if bay then bay.box.Position + Vector3.new(0, 4, 0) else nil, u.scale.Scale)
end

function PitHud.init()
	if ui then
		return
	end
	ui = build()
	RunService.RenderStepped:Connect(function(dt: number)
		local ok, err = pcall(step, dt)
		if not ok then
			warn("[PitHud] " .. tostring(err))
		end
	end)
end

return PitHud
