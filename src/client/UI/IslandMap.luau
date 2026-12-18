--!strict
-- The island map (DESIGN.md "Island map"). A free MAP button in the side menu (TopBar, after
-- FEEDBACK; hidden in races like the rest of the menu) opens a full-screen Kit.window:
--   * the map, a square on the left (on top on a tall screen): Emberfrost Island as seen from above,
--     drawn once from the island data (Island/MapData) with plain Frames: the land as horizontal
--     strips, the lagoon and the gorge, the islets as circles, every road as rotated thin frames
--     (the bridges wider and pale, the Lava Track brown), the paddocks and the gate plazas as
--     blocks; points of interest as round markers (Config/IslandPlay.Places and Island.POIs), each
--     trial's start as a yellow marker; the Golden Wrenches you found as small gold dots; you as a
--     white arrow turned to your heading, kept up to date while the map is open;
--   * a side panel: Golden Wrenches found (n of 20), the time trials (your best and the island
--     record; a row sets a waypoint to its start), and the waypoint with CLEAR WAYPOINT.
-- Tap or click a marker (gamepad: move with the stick or D-pad, A) to set it as the waypoint, again
-- to clear it. Hovering or selecting a marker names it on the map.
-- Waypoint guide (while one is set, the map open or not): a plate at the top centre under the
-- region banner with an arrow turned toward it from where the camera looks and its name and
-- distance in words ("2.4 kilometres"), and a tall glowing pillar at the spot (one local part).
-- Within Map.arrive of it the waypoint clears with a toast. Hidden on a racer's screen
-- (UI/RaceCalm). The plate's height goes on the LocalPlayer attribute IslandGuideH, so the trial
-- clock (Controllers/IslandActivities) sits under it.
-- Closes on the X, gamepad B, the Roblox menu, another panel opening (OpenPanel) and a race screen.
-- DisplayOrder 7 like the other panels.
--
-- API: IslandMap.init(), open(), close(), toggle(), setWaypoint(name, x, z), clearWaypoint()
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config.IslandPlay)
local Island = require(Shared.Config.Island)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Kit)
local RaceCalm = require(script.Parent.RaceCalm)
local State = require(script.Parent.Parent.State)
local InputDevice = require(script.Parent.Parent.Controllers.InputDevice)
local IslandActivities = require(script.Parent.Parent.Controllers.IslandActivities)

local MapData: any = nil
local Activities: any = nil
local IslandShape: any = nil
do
	local ok, err = pcall(function()
		MapData = require(Shared.Island.MapData) :: any
		Activities = require(Shared.Island.Activities) :: any
		IslandShape = require(Shared.Island.IslandShape) :: any
	end)
	if not ok then
		MapData, Activities, IslandShape = nil, nil, nil
		warn("[IslandMap] island modules failed to load: " .. tostring(err))
	end
end

local IslandMap = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local BUTTON_NAME = "MAP"
local PANEL_NAME = "IslandMap"
local CLOSE_ACTION = "PaddockIslandMapClose"
local DISPLAY_ORDER = 7

local L = {
	MARGIN = 8,
	HEADER = 44,
	PAD = 14,
	GAP = 10,
	SIDE_W = 270,
	SIDE_MIN = 210,
	MARKER = 30, -- touch target
	DOT = 14,
	ROW_H = 66,
	GUIDE_TOP = 150, -- design px: under the region banner (IslandFX: top 64, 78 tall)
	GUIDE_H = 52,
	GUIDE_W = 300,
}

local SEA = Color3.fromRGB(46, 116, 196)
local LAND = Color3.fromRGB(122, 176, 92)
local HUB = Color3.fromRGB(176, 176, 184)
local ROAD = Color3.fromRGB(70, 70, 80)
local BRIDGE = Color3.fromRGB(236, 236, 240)
local TRAIL = Color3.fromRGB(150, 104, 64)
local GOLD = Color3.fromRGB(255, 196, 46)
local KIND_COLOR: { [string]: Color3 } = {
	hub = C.Orange,
	gate = C.Blue,
	pad = C.Blue,
	poi = C.White,
	trial = C.Yellow,
}

type Marker = { id: string, name: string, kind: string, x: number, z: number, button: TextButton, ring: Frame }
type TrialRow = { id: string, button: TextButton, best: TextLabel, record: TextLabel }
type Ui = {
	gui: ScreenGui,
	holder: Frame,
	scale: UIScale,
	win: Kit.Window,
	map: Frame,
	draw: Frame,
	tip: TextLabel,
	me: Frame,
	side: ScrollingFrame,
	wrenchText: TextLabel,
	waypointText: TextLabel,
	clear: TextButton,
	markers: { Marker },
	rows: { TrialRow },
	dots: { [string]: Frame },
	drawn: boolean,
}
type Guide = { gui: ScreenGui, plate: Frame, scale: UIScale, arrow: Frame, name: TextLabel, dist: TextLabel }
type Waypoint = { name: string, x: number, z: number, id: string? }

local ui: Ui? = nil
local guide: Guide? = nil
local waypoint: Waypoint? = nil
local pillar: Part? = nil
local isOpen = false
local conns: { RBXScriptConnection } = {}

------------------------------------------------------------------------------------------------
-- Helpers

local function topBar(): any
	local ok, api = pcall(require, script.Parent.TopBar)
	return if ok and type(api) == "table" then api else nil
end

local function setActive(on: boolean)
	local tb = topBar()
	if tb and type(tb.setActive) == "function" then
		pcall(tb.setActive, BUTTON_NAME, on)
	end
end

local function notify(text: string, kind: string)
	local ok, api = pcall(require, script.Parent.Notify)
	if ok and type(api) == "table" and type(api.show) == "function" then
		api.show(text, kind)
	end
end

local function usingGamepad(): boolean
	local d = InputDevice.last()
	return d == "gamepad" or (d == nil and UserInputService.GamepadEnabled and not UserInputService.KeyboardEnabled)
end

local function rootPart(): BasePart?
	local char = player.Character
	local r = char and char:FindFirstChild("HumanoidRootPart")
	return if r and r:IsA("BasePart") then r else nil
end

local function trialName(id: string): string
	for _, t in Config.Trials do
		if t.id == id then
			return t.name
		end
	end
	return id
end

------------------------------------------------------------------------------------------------
-- Waypoint

local function placePillar(w: Waypoint?)
	if pillar then
		pillar:Destroy()
		pillar = nil
	end
	if not w then
		return
	end
	local base = 0
	local shape = IslandShape
	if shape and shape.ready() then
		local ok, h = pcall(shape.height, w.x, w.z)
		if ok and type(h) == "number" then
			base = math.max(h, Island.WATER_Y)
		end
	end
	local p = Instance.new("Part")
	p.Name = "IslandWaypoint"
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Shape = Enum.PartType.Cylinder
	p.Material = Enum.Material.Neon
	p.Color = C.Yellow
	p.Transparency = 0.45
	local height = 600
	p.Size = Vector3.new(height, 6, 6)
	-- a cylinder's axis is its X: stand it up, its foot 10 into the ground
	p.CFrame = CFrame.new(w.x, base - 10 + height / 2, w.z) * CFrame.Angles(0, 0, math.rad(90))
	p.Parent = workspace
	pillar = p
end

local function refreshSide()
	local u = ui
	if not u then
		return
	end
	local w = waypoint
	if w then
		local r = rootPart()
		local dist = if r then Activities.distanceText(math.sqrt((r.Position.X - w.x) ^ 2 + (r.Position.Z - w.z) ^ 2)) else ""
		u.waypointText.Text = ("Waypoint: %s\n%s away"):format(w.name, dist)
		u.clear.Visible = true
	else
		u.waypointText.Text = "Tap a place on the map to set a waypoint."
		u.clear.Visible = false
	end
	for _, m in u.markers do
		m.ring.Visible = w ~= nil and w.id == m.id
	end
end

function IslandMap.setWaypoint(name: string, x: number, z: number, id: string?)
	waypoint = { name = name, x = x, z = z, id = id }
	placePillar(waypoint)
	refreshSide()
end

function IslandMap.clearWaypoint()
	waypoint = nil
	placePillar(nil)
	player:SetAttribute("IslandGuideH", nil)
	refreshSide()
end

local function pick(m: Marker)
	local w = waypoint
	if w and w.id == m.id then
		IslandMap.clearWaypoint()
	else
		IslandMap.setWaypoint(m.name, m.x, m.z, m.id)
	end
end

------------------------------------------------------------------------------------------------
-- Map drawing (once)

local function block(parent: Instance, name: string, u0: number, v0: number, u1: number, v1: number, color: Color3, z: number): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.Position = UDim2.fromScale(u0, v0)
	f.Size = UDim2.new(u1 - u0, 0, v1 - v0, 1) -- 1 px more, so strips never leave a gap
	f.ZIndex = z
	f.Parent = parent
	return f
end

local function segment(parent: Instance, a: { number }, b: { number }, thick: number, color: Color3, z: number)
	local du, dv = b[1] - a[1], b[2] - a[2]
	local len = math.sqrt(du * du + dv * dv)
	if len < 1e-5 then
		return
	end
	local f = Instance.new("Frame")
	f.Name = "Road"
	f.BorderSizePixel = 0
	f.BackgroundColor3 = color
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale((a[1] + b[1]) / 2, (a[2] + b[2]) / 2)
	f.Size = UDim2.new(len, thick, 0, thick) -- the map is square, so a share of its width is a share of its height
	f.Rotation = math.deg(math.atan2(dv, du))
	f.ZIndex = z
	f.Parent = parent
end

local function drawMap(u: Ui)
	if u.drawn or not MapData then
		return
	end
	u.drawn = true
	local d = u.draw
	for _, s in MapData.land() do
		block(d, "Land", s.u0, s.v0, s.u1, s.v1, LAND, 3)
	end
	for _, s in MapData.water() do
		block(d, "Water", s.u0, s.v0, s.u1, s.v1, SEA, 4)
	end
	for _, i in MapData.islets() do
		local f = block(d, "Islet", i[1] - i[3], i[2] - i[3], i[1] + i[3], i[2] + i[3], LAND, 3)
		f.Size = UDim2.fromScale(i[3] * 2, i[3] * 2)
		Kit.corner(f, 100)
	end
	-- the paddocks and the gate plazas
	local hu0, hv0 = MapData.toMap(-Island.Hub.halfX, -Island.Hub.halfZ)
	local hu1, hv1 = MapData.toMap(Island.Hub.halfX, Island.Hub.halfZ)
	block(d, "Paddocks", math.min(hu0, hu1), math.min(hv0, hv1), math.max(hu0, hu1), math.max(hv0, hv1), HUB, 5)
	for _, g in Island.Gates do
		local a0, b0 = MapData.toMap(g.sign * g.quayX, -g.halfZ)
		local a1, b1 = MapData.toMap(g.sign * g.kerbX, g.halfZ)
		block(d, "Plaza", math.min(a0, a1), math.min(b0, b1), math.max(a0, a1), math.max(b0, b1), HUB, 5)
	end
	for _, line in MapData.roads() do
		local thick = if line.bridge then 4 else 3
		local color = if line.bridge then BRIDGE elseif line.kind == "trail" then TRAIL else ROAD
		for i = 2, #line.pts do
			segment(d, line.pts[i - 1], line.pts[i], thick, color, 6)
		end
	end
end

local function addMarker(u: Ui, id: string, name: string, kind: string, x: number, z: number): Marker
	local mu, mv = MapData.toMap(x, z)
	local b = Instance.new("TextButton")
	b.Name = "Marker_" .. id
	b.Text = ""
	b.AutoButtonColor = false
	b.BackgroundTransparency = 1
	b.AnchorPoint = Vector2.new(0.5, 0.5)
	b.Position = UDim2.fromScale(mu, mv)
	b.Size = UDim2.fromOffset(L.MARKER, L.MARKER)
	b.ZIndex = 10
	b.Selectable = true
	b.Parent = u.draw
	local dot = Kit.frame({
		Name = "Dot",
		Color = KIND_COLOR[kind] or C.White,
		Radius = if kind == "trial" then 3 else 100,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(L.DOT, L.DOT),
		ZIndex = 11,
		Parent = b,
	})
	Kit.stroke(dot, C.Outline, 2, 0)
	if kind == "trial" then
		dot.Rotation = 45
	end
	local ring = Kit.frame({
		Name = "Ring",
		Transparency = 1,
		Radius = 100,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(L.MARKER, L.MARKER),
		ZIndex = 12,
		Parent = b,
	})
	Kit.stroke(ring, C.White, 3, 0)
	ring.Visible = false
	local m: Marker = { id = id, name = name, kind = kind, x = x, z = z, button = b, ring = ring }
	local function showTip()
		u.tip.Text = name
		u.tip.Position = UDim2.new(mu, 0, mv, -L.MARKER // 2 - 2)
		u.tip.Visible = true
	end
	local function hideTip()
		if u.tip.Text == name then
			u.tip.Visible = false
		end
	end
	b.MouseEnter:Connect(showTip)
	b.MouseLeave:Connect(hideTip)
	b.SelectionGained:Connect(showTip)
	b.SelectionLost:Connect(hideTip)
	b.Activated:Connect(function()
		Kit.playClick()
		pick(m)
	end)
	table.insert(u.markers, m)
	return m
end

local function addMarkers(u: Ui)
	if #u.markers > 0 or not MapData then
		return
	end
	for _, p in Config.Places do
		addMarker(u, p.id, p.name, p.kind, p.x, p.z)
	end
	for _, p in Island.POIs do
		addMarker(u, p.id, p.name, "poi", p.x, p.z)
	end
	for _, t in Config.Trials do
		local x, _, z = IslandActivities.startOf(t.id)
		if x and z then
			addMarker(u, "trial_" .. t.id, "Time trial: " .. t.name, "trial", x, z)
		end
	end
end

local function refreshDots(u: Ui)
	if not Activities then
		return
	end
	local isl = State.get("island")
	local have = if type(isl) == "table" and type(isl.wrenches) == "table" then isl.wrenches else {}
	local n = 0
	for _, spot in Activities.wrenches() do
		local on = have[spot.id] == true
		if on then
			n += 1
		end
		local dot = u.dots[spot.id]
		if on and not dot then
			local x, z = Activities.wrenchXZ(spot)
			local du, dv = MapData.toMap(x, z)
			local f = Kit.frame({
				Name = "Wrench_" .. spot.id,
				Color = GOLD,
				Radius = 100,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromScale(du, dv),
				Size = UDim2.fromOffset(10, 10),
				ZIndex = 9,
				Parent = u.draw,
			})
			Kit.stroke(f, C.Outline, 2, 0)
			u.dots[spot.id] = f
		end
	end
	u.wrenchText.Text = ("%s: %d of %d found"):format(Config.WRENCH .. "es", n, #Config.Wrenches)
end

local function refreshRows(u: Ui)
	local isl = State.get("island")
	local bests = if type(isl) == "table" and type(isl.trials) == "table" then isl.trials else {}
	local recs = IslandActivities.records()
	for _, row in u.rows do
		local b = bests[row.id]
		row.best.Text = if type(b) == "number" then "Your best: " .. Format.lapTime(b) else "Your best: no time yet"
		local r = recs[row.id]
		row.record.Text = if r and type(r.time) == "number" then ("Island record: %s, %s"):format(Format.lapTime(r.time), tostring(r.name)) else "Island record: none yet"
	end
end

------------------------------------------------------------------------------------------------
-- Layout

local function layout(u: Ui)
	local size = u.gui.AbsoluteSize
	if size.X < 50 or size.Y < 50 then
		return
	end
	local cam = workspace.CurrentCamera
	local s = Kit.hudScale(if cam then cam.ViewportSize else size)
	u.scale.Scale = s
	local W, H = math.floor(size.X / s), math.floor(size.Y / s)
	local winW, winH = W - L.MARGIN * 2, H - L.MARGIN * 2
	u.holder.Position = UDim2.fromOffset(L.MARGIN * s, L.MARGIN * s)
	u.holder.Size = UDim2.fromOffset(winW, winH)
	local innerW = winW - L.PAD * 2
	local innerH = winH - u.win.bodyTop - L.PAD * 2
	local mapS: number
	if innerW >= innerH + L.SIDE_MIN + L.GAP then
		-- side by side
		mapS = math.min(innerH, innerW - L.SIDE_MIN - L.GAP)
		local sideW = math.min(L.SIDE_W + 120, innerW - mapS - L.GAP)
		u.map.Position = UDim2.fromOffset(0, 0)
		u.side.Position = UDim2.fromOffset(mapS + L.GAP, 0)
		u.side.Size = UDim2.fromOffset(sideW, innerH)
		-- a wide, short screen leaves room past the panel: shrink the window to its content and
		-- centre it (Studio review 2026-12-18: a third of the window was empty at 1271 x 588)
		local spare = innerW - (mapS + L.GAP + sideW)
		if spare > 0 then
			winW -= spare
			u.holder.Size = UDim2.fromOffset(winW, winH)
			u.holder.Position = UDim2.fromOffset(math.floor((L.MARGIN + spare / 2) * s), L.MARGIN * s)
		end
	else
		-- the map on top, the panel under it
		mapS = math.max(120, math.min(innerW, innerH - 150 - L.GAP))
		u.map.Position = UDim2.fromOffset(math.floor((innerW - mapS) / 2), 0)
		u.side.Position = UDim2.fromOffset(0, mapS + L.GAP)
		u.side.Size = UDim2.fromOffset(innerW, math.max(60, innerH - mapS - L.GAP))
	end
	u.map.Size = UDim2.fromOffset(mapS, mapS)
end

------------------------------------------------------------------------------------------------
-- Open and close

local function bindClose(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority(CLOSE_ACTION, function(_, state: Enum.UserInputState)
			if state == Enum.UserInputState.Begin then
				IslandMap.close()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(CLOSE_ACTION)
	end
end

local function updateMe(u: Ui)
	local r = rootPart()
	if not r then
		u.me.Visible = false
		return
	end
	local p = r.Position
	local mu, mv = MapData.toMap(p.X, p.Z)
	u.me.Visible = mu > 0 and mu < 1 and mv > 0 and mv < 1
	u.me.Position = UDim2.fromScale(mu, mv)
	local look = r.CFrame.LookVector
	-- on the map, x is right and z is down: clockwise from up is atan2(x, -z)
	u.me.Rotation = math.deg(math.atan2(look.X, -look.Z))
end

function IslandMap.close()
	local u = ui
	if not u or not isOpen then
		return
	end
	isOpen = false
	for _, c in conns do
		c:Disconnect()
	end
	table.clear(conns)
	bindClose(false)
	setActive(false)
	local sel = GuiService.SelectedObject
	if sel and sel:IsDescendantOf(u.gui) then
		GuiService.SelectedObject = nil
	end
	if player:GetAttribute("OpenPanel") == PANEL_NAME then
		player:SetAttribute("OpenPanel", nil)
	end
	u.holder.Visible = false
	u.tip.Visible = false
end

function IslandMap.open()
	local u = ui
	if not u or isOpen or not MapData then
		return
	end
	if RaceCalm.view() then
		return
	end
	isOpen = true
	u.win.header.BackgroundColor3 = Kit.accent
	drawMap(u)
	addMarkers(u)
	refreshDots(u)
	refreshRows(u)
	refreshSide()
	layout(u)
	updateMe(u)
	player:SetAttribute("OpenPanel", PANEL_NAME)
	u.holder.Visible = true
	bindClose(true)
	setActive(true)
	table.insert(conns, player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		if player:GetAttribute("OpenPanel") ~= PANEL_NAME then
			IslandMap.close()
		end
	end))
	table.insert(conns, GuiService.MenuOpened:Connect(IslandMap.close))
	local function raceCheck()
		if RaceCalm.view() then
			IslandMap.close()
		end
	end
	for _, attr in { "RaceState", "RaceId" } do
		table.insert(conns, workspace:GetAttributeChangedSignal(attr):Connect(raceCheck))
	end
	table.insert(conns, player:GetAttributeChangedSignal("RaceEntered"):Connect(raceCheck))
	table.insert(conns, State.Changed:Connect(function(key: string)
		if key == "island" then
			refreshDots(u)
			refreshRows(u)
		end
	end))
	table.insert(conns, IslandActivities.RecordsChanged:Connect(function()
		refreshRows(u)
	end))
	table.insert(conns, RunService.RenderStepped:Connect(function()
		updateMe(u)
	end))
	table.insert(conns, u.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		layout(u)
	end))
	if usingGamepad() and u.markers[1] then
		GuiService.SelectedObject = u.markers[1].button
	end
end

function IslandMap.toggle()
	if isOpen then
		IslandMap.close()
	else
		IslandMap.open()
	end
end

------------------------------------------------------------------------------------------------
-- Build

local function sideText(parent: Instance, name: string, text: string, size: number, color: Color3, h: number, order: number, font: Font?): TextLabel
	local t = Kit.text({
		Name = name,
		Text = text,
		Font = font or Kit.Fonts.BodyHeavy,
		TextSize = size,
		Color = color,
		Size = UDim2.new(1, -8, 0, h),
		Wrapped = true,
		YAlign = Enum.TextYAlignment.Top,
		Outline = size >= 18,
		LayoutOrder = order,
		ZIndex = 4,
		Parent = parent,
	})
	return t
end

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "IslandMap"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = DISPLAY_ORDER

	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(600, 400)
	holder.Visible = false
	holder.ZIndex = 2
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder

	local win = Kit.window({
		Name = "Card",
		Size = UDim2.fromScale(1, 1),
		Accent = Kit.accent,
		Title = "ISLAND MAP",
		HeaderHeight = L.HEADER,
		Pit = false,
		ZIndex = 2,
		OnClose = function()
			IslandMap.close()
		end,
		Parent = holder,
	})
	win.root.Active = true

	local map = Kit.frame({
		Name = "Map",
		Color = SEA,
		Radius = 10,
		Size = UDim2.fromOffset(300, 300),
		ZIndex = 2,
		Parent = win.body,
	})
	Kit.stroke(map, C.Outline, 3, 0)
	map.ClipsDescendants = true
	local draw = Instance.new("Frame")
	draw.Name = "Draw"
	draw.BackgroundTransparency = 1
	draw.Size = UDim2.fromScale(1, 1)
	draw.ZIndex = 3
	draw.Parent = map

	local tip = Kit.text({
		Name = "Tip",
		Text = "",
		Font = Kit.Fonts.Title,
		TextSize = 16,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(0.5, 1),
		Size = UDim2.fromOffset(240, 20),
		Outline = true,
		ZIndex = 20,
		Parent = draw,
	})
	tip.Visible = false

	-- you: a white disc with a nose, turned to your heading
	local me = Instance.new("Frame")
	me.Name = "You"
	me.BackgroundTransparency = 1
	me.AnchorPoint = Vector2.new(0.5, 0.5)
	me.Size = UDim2.fromOffset(22, 22)
	me.ZIndex = 15
	me.Parent = draw
	local nose = Kit.frame({
		Name = "Nose",
		Color = C.White,
		Radius = 2,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 3),
		Size = UDim2.fromOffset(12, 12),
		ZIndex = 15,
		Parent = me,
	})
	nose.Rotation = 45
	Kit.stroke(nose, C.Outline, 2, 0)
	local disc = Kit.frame({
		Name = "Disc",
		Color = C.White,
		Radius = 100,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0.5, 2),
		Size = UDim2.fromOffset(16, 16),
		ZIndex = 16,
		Parent = me,
	})
	Kit.stroke(disc, C.Outline, 2, 0)
	Kit.frame({
		Name = "Centre",
		Color = Kit.accent,
		Radius = 100,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(6, 6),
		ZIndex = 17,
		Parent = disc,
	})

	local side = Instance.new("ScrollingFrame")
	side.Name = "Side"
	side.BackgroundTransparency = 1
	side.BorderSizePixel = 0
	side.CanvasSize = UDim2.new()
	side.AutomaticCanvasSize = Enum.AutomaticSize.Y
	side.ScrollingDirection = Enum.ScrollingDirection.Y
	side.ScrollBarThickness = 6
	side.ScrollBarImageColor3 = C.Carbon
	side.Selectable = false
	side.ZIndex = 3
	side.Parent = win.body
	Kit.list(side, 6)

	local wrenchText = sideText(side, "Wrenches", "", 18, C.Yellow, 24, 1, Kit.Fonts.Title)
	sideText(side, "WrenchHint", "They are hidden round the island. The ones you found show on the map in gold.", 14, C.SubText, 36, 2)
	sideText(side, "TrialsTitle", "TIME TRIALS", 18, C.Text, 24, 3, Kit.Fonts.Title)

	local u: Ui
	local rows: { TrialRow } = {}
	for i, t in Config.Trials do
		local b = Instance.new("TextButton")
		b.Name = "Trial_" .. t.id
		b.Text = ""
		b.AutoButtonColor = false
		b.BackgroundColor3 = C.PanelDark
		b.BorderSizePixel = 0
		b.Size = UDim2.new(1, -8, 0, L.ROW_H)
		b.LayoutOrder = 3 + i
		b.ZIndex = 4
		b.Selectable = true
		b.Parent = side
		Kit.corner(b, 10)
		Kit.stroke(b, C.Outline, 2, 0)
		Kit.text({
			Name = "Name",
			Text = t.name,
			Font = Kit.Fonts.Title,
			TextSize = 16,
			Color = C.Yellow,
			Position = UDim2.fromOffset(10, 6),
			Size = UDim2.new(1, -20, 0, 18),
			ZIndex = 5,
			Parent = b,
		})
		local best = Kit.text({
			Name = "Best",
			Text = "",
			Font = Kit.Fonts.BodyHeavy,
			TextSize = 14,
			Color = C.Text,
			Position = UDim2.fromOffset(10, 25),
			Size = UDim2.new(1, -20, 0, 17),
			ZIndex = 5,
			Parent = b,
		})
		local record = Kit.text({
			Name = "Record",
			Text = "",
			Font = Kit.Fonts.BodyHeavy,
			TextSize = 14,
			Color = C.SubText,
			Position = UDim2.fromOffset(10, 43),
			Size = UDim2.new(1, -20, 0, 17),
			ZIndex = 5,
			Parent = b,
		})
		best.TextTruncate = Enum.TextTruncate.AtEnd
		record.TextTruncate = Enum.TextTruncate.AtEnd
		local id = t.id
		b.Activated:Connect(function()
			Kit.playClick()
			local x, _, z = IslandActivities.startOf(id)
			if x and z then
				IslandMap.setWaypoint("Time trial: " .. trialName(id), x, z, "trial_" .. id)
			end
		end)
		table.insert(rows, { id = t.id, button = b, best = best, record = record })
	end

	local waypointText = sideText(side, "Waypoint", "", 16, C.Text, 40, 20, Kit.Fonts.Title)
	local clear = Kit.button({
		Name = "Clear",
		Text = "CLEAR WAYPOINT",
		TextSize = 18,
		Color = C.Red,
		Size = UDim2.new(1, -8, 0, 40),
		LayoutOrder = 21,
		ZIndex = 4,
		OnClick = function()
			IslandMap.clearWaypoint()
		end,
		Parent = side,
	})

	u = {
		gui = gui,
		holder = holder,
		scale = scale,
		win = win,
		map = map,
		draw = draw,
		tip = tip,
		me = me,
		side = side,
		wrenchText = wrenchText,
		waypointText = waypointText,
		clear = clear,
		markers = {},
		rows = rows,
		dots = {},
		drawn = false,
	}
	gui.Parent = player:WaitForChild("PlayerGui")
	return u
end

------------------------------------------------------------------------------------------------
-- Guide

local function buildGuide(): Guide
	local gui = Instance.new("ScreenGui")
	gui.Name = "IslandGuide"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	-- under RaceHud (3): the Grand Prix results card covered by the plate (Studio review 2026-12-18)
	gui.DisplayOrder = 2
	local plate = Kit.frame({
		Name = "Plate",
		Color = C.Carbon,
		Radius = 14,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, L.GUIDE_TOP),
		Size = UDim2.fromOffset(L.GUIDE_W, L.GUIDE_H),
		Parent = gui,
	})
	Kit.stroke(plate, C.Outline, 3, 0)
	plate.Visible = false
	local scale = Instance.new("UIScale")
	scale.Parent = plate
	-- the arrow: a disc with a pointer, turned toward the waypoint
	local arrow = Instance.new("Frame")
	arrow.Name = "Arrow"
	arrow.BackgroundTransparency = 1
	arrow.Position = UDim2.fromOffset(8, 6)
	arrow.Size = UDim2.fromOffset(40, 40)
	arrow.ZIndex = 2
	arrow.Parent = plate
	local shaft = Kit.frame({
		Name = "Shaft",
		Color = C.Yellow,
		Radius = 2,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, 12),
		Size = UDim2.fromOffset(8, 24),
		ZIndex = 3,
		Parent = arrow,
	})
	Kit.stroke(shaft, C.Outline, 2, 0)
	local head = Kit.frame({
		Name = "Head",
		Color = C.Yellow,
		Radius = 2,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0.5, 0, 0, 13),
		Size = UDim2.fromOffset(18, 18),
		ZIndex = 4,
		Parent = arrow,
	})
	head.Rotation = 45
	Kit.stroke(head, C.Outline, 2, 0)
	local name = Kit.text({
		Name = "Name",
		Text = "",
		Font = Kit.Fonts.Title,
		TextSize = 16,
		Color = C.Yellow,
		Position = UDim2.fromOffset(56, 6),
		Size = UDim2.new(1, -64, 0, 20),
		ZIndex = 2,
		Parent = plate,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local dist = Kit.text({
		Name = "Distance",
		Text = "",
		Font = Kit.Fonts.BodyHeavy,
		TextSize = 16,
		Color = C.Text,
		Position = UDim2.fromOffset(56, 27),
		Size = UDim2.new(1, -64, 0, 20),
		ZIndex = 2,
		Parent = plate,
	})
	gui.Parent = player:WaitForChild("PlayerGui")
	return { gui = gui, plate = plate, scale = scale, arrow = arrow, name = name, dist = dist }
end

local lastSide = 0
local function updateGuide()
	local g = guide
	local w = waypoint
	if not g then
		return
	end
	local r = rootPart()
	local cam = workspace.CurrentCamera
	if not w or not r or not cam or RaceCalm.view() then
		if g.plate.Visible then
			g.plate.Visible = false
			player:SetAttribute("IslandGuideH", nil)
		end
		if pillar then
			pillar.Transparency = if w and not RaceCalm.view() then 0.45 else 1
		end
		return
	end
	local p = r.Position
	local dx, dz = w.x - p.X, w.z - p.Z
	local d = math.sqrt(dx * dx + dz * dz)
	if d <= Config.Map.arrive then
		notify(("You reached %s."):format(w.name), "Good")
		IslandMap.clearWaypoint()
		return
	end
	if pillar then
		pillar.Transparency = 0.45
	end
	local s = Kit.hudScale(cam.ViewportSize)
	g.scale.Scale = s
	g.plate.Position = UDim2.new(0.5, 0, 0, L.GUIDE_TOP * s)
	if not g.plate.Visible then
		g.plate.Visible = true
		player:SetAttribute("IslandGuideH", L.GUIDE_H)
	end
	local look, right = cam.CFrame.LookVector, cam.CFrame.RightVector
	local fwd = dx * look.X + dz * look.Z
	local side = dx * right.X + dz * right.Z
	g.arrow.Rotation = math.deg(math.atan2(side, fwd))
	if g.name.Text ~= w.name then
		g.name.Text = w.name
	end
	g.dist.Text = Activities.distanceText(d)
	-- the panel's distance, a few times a second
	if isOpen and os.clock() - lastSide > 0.5 then
		lastSide = os.clock()
		refreshSide()
	end
end

function IslandMap.init()
	if not MapData or not Activities then
		return
	end
	ui = build()
	guide = buildGuide()
	RunService.RenderStepped:Connect(updateGuide)
	local tb = topBar()
	if not tb or type(tb.registerButton) ~= "function" then
		warn("[IslandMap] TopBar.registerButton is not available")
		return
	end
	local ok, err = pcall(tb.registerButton, BUTTON_NAME, "Map", IslandMap.toggle)
	if not ok then
		warn("[IslandMap] TopBar.registerButton failed: " .. tostring(err))
	end
end

return IslandMap
