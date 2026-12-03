--!strict
-- The pad guide: on demand, when the player presses FIND NEXT (a side-menu button, UI/TopBar; or
-- the gamepad's DPadLeft, when no panel or menu selection has it), a trail of yellow lights on the ground leads from them to the next buy
-- pad they can pay for, a chasing light running along the trail toward the pad, and the pad gets a
-- pulsing yellow ring and a bouncing arrow over its card. Nothing shows until then (2026-12-03, the
-- owner: the always-on trail was too much). The lead ends once walking onto that pad buys it, on a
-- second press, after PadGuidePick.TIMEOUT seconds, when nothing is affordable any more, or on
-- entering a race; the button wears its white outline while a lead is on. With nothing affordable a
-- press draws nothing and a short toast says how much more cash the cheapest pad needs.
-- Walk-over pads are unchanged (Services/BuyPads still buys when you step on one); the guide only
-- cuts the time to find the next one and the walk to it (docs/TIME_TO_MAX.md, fix 4).
--
-- Which pad: Controllers/PadGuidePick.choose (an affordable pad right beside you first, else the
-- one already led to, else the cheapest affordable one). Never a pad you can't afford (it would not
-- buy when you got there), never a locked vehicle pad, never a Robux pad.
--
-- Where the pads are: the server sends the owner's unlocked item pads (plot-local spot and price)
-- as "PadSpots" whenever they change and again on Ready (Services/BuyPads). The pads themselves
-- may be streamed out; the guide never reads them.
--
-- The route: PathfindingService from the player to the pad (so it goes round the garages, in at
-- the HQ's door and up its stairs to a pad on an upper floor), worked out again when the pad
-- changes or moves (a re-laid plot keeps ids), when the player is OFF_ROUTE studs off it (at most every REPATH_MIN s) and every
-- REPATH_EVERY s (geometry streams in). With no path (the pad's floor not streamed in yet, or from
-- inside a car), a straight line along the ground. The trail shows the next MAX_LIGHTS lights
-- ahead (SPACING studs apart); the arrow over the pad shows through walls, so a pad far off or
-- upstairs can be seen from anywhere on the plot.
--
-- While a lead is on it hides in a Grand Prix (RaceEntered, which also ends it, until let go at the
-- leaderboards past the flag: RaceFinished), while a panel is open (OpenPanel) and off the player's
-- own plot, and goes once they have walked onto the pad (it buys). On foot and
-- in a vehicle alike: a pad buys only when walked onto (Services/BuyPads), so a driver who parks on
-- it, or a player on a pad that turns affordable or comes up under them, still sees the ring round
-- their feet until they step off and back on (PadGuidePick.bought).
--
-- Cost: one 0.1 s loop (with no lead on, only the pad underfoot is checked; while leading: choose, project onto the route, one BulkMoveTo of at most MAX_LIGHTS
-- parts), one path at most every REPATH_MIN s, two looping tweens. Every part is client-only,
-- CanCollide / CanQuery / CanTouch off (rays, PadFX's label sight checks and the cars pass
-- through them).
--
-- API: PadGuide.init()
--      PadGuide.find()   what FIND NEXT does (the button and DPadLeft call it)
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net.Net)
local World = require(Shared.Config.World)
local Format = require(Shared.Util.Format)
local State = require(script.Parent.Parent.State)
local Pick = require(script.Parent.PadGuidePick)
local Notify = require(script.Parent.Parent.UI.Notify)

local PadGuide = {}

local TICK = 0.1 -- seconds between updates
local SPACING = 3.5 -- studs between the trail's lights
local MAX_LIGHTS = 36 -- 126 studs of trail ahead of the player
local END_GAP = 5 -- no light within this many studs of the pad's centre (the ring is there)
local LIFT = 0.15 -- a light's centre above the ground under it
local LIGHT_D = 1.3 -- a light's diameter
local OFF_ROUTE = 10 -- studs off the route that ask for a new one
local REPATH_MIN = 1 -- seconds between routes, at least
local REPATH_EVERY = 4 -- seconds between routes, at most, while the guide shows
local CHASE = 4 -- one light in every CHASE is the bright head of the chase
-- each light's transparency by its place behind the chase's head (0 = the head)
local CHASE_FADE = { [0] = 0, [1] = 0.7, [2] = 0.55, [3] = 0.3 }
local LABEL_UP = 4.6 -- Services/BuyPads: the pad card's centre above the floor
local RING_D0, RING_D1 = 9.4, 12 -- the pulsing ring round the pad (its rim is 8 across)
local GUIDE = Color3.fromRGB(255, 212, 46) -- UI/Kit Colors.Yellow: reads on grass, tarmac and dirt
local INK = Color3.fromRGB(20, 20, 30) -- UI/Kit Colors.Outline
local UP = CFrame.Angles(0, 0, math.pi / 2) -- a cylinder's axis (X) pointing up
local MENU_MARGIN = 6 -- screen px kept between the arrow and the side menu (Controllers/PadFX's rule)
local BUTTON = "FIND NEXT" -- the side-menu button (UI/TopBar: its icon, colour and place)
local BUTTON_ICON = "Find"
local PAD_KEY = Enum.KeyCode.DPadLeft -- free on foot and in every vehicle (DriveInput binds Up and Down)
local ACTION = "PadGuideFind"

local player = Players.LocalPlayer

-- ─────────────────────────────── state ───────────────────────────────

local spotsPlot: number? = nil -- the plot the last PadSpots were for
local rawSpots: { any } = {} -- as sent: plot-local { id, x, y, z, price }
local pads: { Pick.Pad } = {} -- the same in world space, for the player's plot
local padsPlot: number? = nil -- the plot `pads` were placed on
local origin: CFrame? = nil -- the player's plot's frame

local targetId: string? = nil
-- FIND NEXT's lead: on, since when, and the pad led to (its id, to see it go when bought)
local asked = false
local askedAt = 0
local ledId: string? = nil
-- the pad the press left out (just bought by walking onto it, still listed until PadSpots come):
-- kept out of every choice while this lead lasts, or step's choose would pick it under the feet
local skipId: string? = nil
local topBar: any = nil -- UI/TopBar, once the button is on it
local ringAt: Vector3? = nil -- where the ring stands now

-- the pad under the player (PadGuidePick.over / bought)
local overId: string? = nil
local overBought = false
local appeared: { [string]: boolean } = {} -- pads new or moved since the last tick

-- the route (world space), from the player to the target
local rx: { number }, ry: { number }, rz: { number }, rcum: { number } = {}, {}, {}, {}
local rn = 0
local rTotal = 0
local routeFor: string? = nil -- the target id the route leads to
local routeGoal: Vector3? = nil -- and where that pad stood (a re-laid plot moves a pad, same id)
local routedAt = -math.huge
local routing = false
local routeToken = 0
-- each light's height on the route, by its step k along it: the route's own height moved onto the
-- surface right under it (a stair's treads stand above the invisible ramp the path follows, so a
-- light at the ramp's height sank into a tread; the path starts at the player's waist, so the
-- first lights hung in the air). Worked out once per route, as lights come up.
local snapY: { [number]: number } = {}
local SNAP_UP = 1.5 -- studs above the route a surface may lift a light (a stair step, not a bench)
local SNAP_DOWN = 4 -- studs below the route a light may drop (the waist-high start of a path)

local shown = false
local phase = 0

-- instances
local folder: Folder
local lights: { BasePart } = {}
local lightAlpha: { number } = {}
local ring: BasePart
local ringTween: Tween
local arrowTween: Tween
local arrowGui: ScreenGui
local menuWatch: RBXScriptConnection? = nil
local moveParts: { BasePart } = {}
local moveCFrames: { CFrame } = {}

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true

local path = PathfindingService:CreatePath({
	AgentRadius = 1.5,
	AgentHeight = 5,
	AgentCanJump = true,
	AgentCanClimb = false,
	WaypointSpacing = SPACING,
})

-- ─────────────────────────────── building ───────────────────────────────

-- entered in a Grand Prix and not yet let go at the leaderboards past the flag (as Races.held)
local function raceHeld(): boolean
	local entry = player:GetAttribute("RaceEntered")
	return entry ~= nil and player:GetAttribute("RaceFinished") ~= entry
end

local function plain(p: BasePart)
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Locked = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
end

local function bar(parent: Instance, w: number, h: number, cx: number, cy: number, rot: number, color: Color3, z: number)
	local f = Instance.new("Frame")
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromOffset(cx, cy)
	f.Size = UDim2.fromOffset(w, h)
	f.Rotation = rot
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.ZIndex = z
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 4)
	c.Parent = f
	f.Parent = parent
end

-- A chunky down arrow (48 x 60 px: a shaft and a V), yellow with the dark outline, drawn above the
-- pad's card. It is a screen overlay placed over the pad every frame (not an always-on-top
-- BillboardGui: those did not draw in Studio's screenshots, so nobody could check the arrow), so it
-- is fixed pixels and shows through walls: as easy to see across the plot as up close. The box
-- (BOX_W x BOX_H, the arrow with its outline and its bounce) hangs with its bottom ARROW_CLEAR px
-- above the card's centre, so even at the bottom of the bounce the tip clears the tallest card
-- (a vehicle card is up to 101 px tall) and never covers the pad's name.
local BOX_W, BOX_H = 56, 80
local ARROW_CLEAR = 54
local arrowBox: Frame
local function buildArrow(): Frame
	local gui = Instance.new("ScreenGui")
	gui.Name = "PadGuideArrow"
	gui.ResetOnSpawn = false
	-- the side menu's space (UI/TopBar): what WorldToScreenPoint and AbsolutePosition measure in
	gui.IgnoreGuiInset = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 1 -- under the race panels (3), the drive HUD (4), the side menu (6) and every window
	gui.Enabled = false
	local box = Instance.new("Frame")
	box.Name = "Box"
	box.AnchorPoint = Vector2.new(0.5, 1)
	box.BackgroundTransparency = 1
	box.Size = UDim2.fromOffset(BOX_W, BOX_H)
	box.Parent = gui
	arrowBox = box
	local arrow = Instance.new("Frame")
	arrow.Name = "Arrow"
	arrow.BackgroundTransparency = 1
	arrow.Size = UDim2.fromOffset(48, 60)
	arrow.Position = UDim2.fromOffset(4, 3)
	arrow.Parent = box
	-- the V's arms meet at the tip (24, 56); each arm's centre sits half an arm back from it
	local L, T = 30, 12
	local back = (L / 2 - T / 2) * math.sqrt(0.5)
	for layer = 1, 2 do
		local grow = if layer == 1 then 6 else 0 -- the outline: everything 3 px bigger all round
		local color = if layer == 1 then INK else GUIDE
		bar(arrow, 12 + grow, 48 + grow, 24, 26, 0, color, layer)
		bar(arrow, L + grow, T + grow, 24 - back, 56 - back, 45, color, layer)
		bar(arrow, L + grow, T + grow, 24 + back, 56 - back, -45, color, layer)
	end
	gui.Parent = player:WaitForChild("PlayerGui")
	arrowGui = gui
	return arrow
end

-- The side menu (UI/TopBar "Side"): the arrow hides while its box on screen overlaps it, as the
-- pad labels do (Controllers/PadFX), so it never draws under the cash panel or the buttons.
local side: GuiObject? = nil
local function findSide(): GuiObject?
	local s = side
	if s and s.Parent then
		return s
	end
	side = nil
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local gui = pg and pg:FindFirstChild("TopBar")
	local f = gui and gui:FindFirstChild("Side")
	if f and f:IsA("GuiObject") then
		side = f
	end
	return side
end

-- Whether the arrow's box, its bottom centre at screen point (x, y), overlaps the side menu.
local function underMenu(x: number, y: number): boolean
	local f = findSide()
	local top = f and f.Parent
	if not (f and f.Visible and top and top:IsA("ScreenGui") and top.Enabled) then
		return false
	end
	local p, s = f.AbsolutePosition, f.AbsoluteSize
	if s.X <= 0 or s.Y <= 0 or p.X + s.X <= 0 then
		return false -- slid out (in a race) or not laid out
	end
	local hw = BOX_W / 2 + MENU_MARGIN
	local top, bottom = y - BOX_H - MENU_MARGIN, y + MENU_MARGIN
	return x - hw < p.X + s.X and x + hw > p.X and top < p.Y + s.Y and bottom > p.Y
end

-- Every frame while the guide shows: the arrow over the pad's card, or hidden while the card is
-- behind the camera or the arrow would sit under the side menu.
local function placeArrow()
	local cam = workspace.CurrentCamera
	local on = false
	if cam then
		local sp = cam:WorldToScreenPoint(ring.Position + Vector3.new(0, LABEL_UP, 0))
		if sp.Z > 0 then
			local x, y = math.round(sp.X), math.round(sp.Y) - ARROW_CLEAR
			on = not underMenu(x, y)
			if on then
				local at = UDim2.fromOffset(x, y)
				if arrowBox.Position ~= at then
					arrowBox.Position = at
				end
			end
		end
	end
	if arrowGui.Enabled ~= on then
		arrowGui.Enabled = on
	end
end

local function build()
	folder = Instance.new("Folder")
	folder.Name = "PadGuide"
	for i = 1, MAX_LIGHTS do
		local p = Instance.new("Part")
		p.Name = "Light"
		p.Shape = Enum.PartType.Cylinder
		p.Size = Vector3.new(0.2, LIGHT_D, LIGHT_D)
		p.Material = Enum.Material.Neon
		p.Color = GUIDE
		p.Transparency = 1
		plain(p)
		p.Parent = folder
		lights[i] = p
		lightAlpha[i] = 1
	end
	local r = Instance.new("Part")
	r.Name = "Ring"
	r.Shape = Enum.PartType.Cylinder
	r.Size = Vector3.new(0.2, RING_D0, RING_D0)
	r.Material = Enum.Material.Neon
	r.Color = GUIDE
	r.Transparency = 0.15
	plain(r)
	r.Parent = folder
	ring = r
	local arrow = buildArrow()
	local pulse = TweenInfo.new(0.7, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
	ringTween = TweenService:Create(r, pulse, { Size = Vector3.new(0.2, RING_D1, RING_D1), Transparency = 0.75 })
	local bounce = TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, -1, true)
	arrowTween = TweenService:Create(arrow, bounce, { Position = UDim2.fromOffset(4, 17) })
end

-- ─────────────────────────────── pads ───────────────────────────────

local function plotOrigin(idx: number): CFrame?
	local spot = World.Plots[idx]
	if not spot then
		return nil
	end
	-- as Services/Plots builds it
	return CFrame.new(spot.x, World.GROUND_Y, spot.z) * CFrame.Angles(0, math.rad(spot.yaw), 0)
end

-- Places the last PadSpots on the player's plot (world space), when they are for it.
local function placePads()
	local idx = player:GetAttribute("PlotIndex")
	local o = if type(idx) == "number" and idx == spotsPlot then plotOrigin(idx) else nil
	local before: { [string]: Vector3 } = {}
	for _, p in pads do
		before[p.id] = Vector3.new(p.x, p.y, p.z)
	end
	table.clear(pads)
	origin = if type(idx) == "number" then plotOrigin(idx) else nil
	padsPlot = if o then idx else nil
	if not o then
		return
	end
	for _, s in rawSpots do
		if type(s) == "table" and type(s.id) == "string" and type(s.x) == "number" and type(s.y) == "number"
			and type(s.z) == "number" and type(s.price) == "number" then
			local w = o:PointToWorldSpace(Vector3.new(s.x, s.y, s.z))
			table.insert(pads, { id = s.id, x = w.X, y = w.Y, z = w.Z, price = s.price })
			local was = before[s.id]
			if not was or (was - w).Magnitude > 0.5 then
				appeared[s.id] = true -- under the player now, it would not buy (Services/BuyPads)
			end
		end
	end
end

local function onSpots(plotIndex: any, spots: any)
	if type(plotIndex) ~= "number" or type(spots) ~= "table" then
		return
	end
	spotsPlot = plotIndex
	rawSpots = spots
	placePads()
end

-- ─────────────────────────────── route ───────────────────────────────

local function rootPart(): BasePart?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- The ground under a point of the straight line: down to below the plot's ground, so a line from a
-- flying vehicle lies on the ground and roofs, not in the air.
local function groundY(x: number, y: number, z: number): number
	local depth = math.max(12, y + 3 - (World.GROUND_Y - 10))
	local hit = workspace:Raycast(Vector3.new(x, y + 3, z), Vector3.new(0, -depth, 0), rayParams)
	return if hit then hit.Position.Y else y
end

local function excludeList(): { Instance }
	local list: { Instance } = { folder }
	local char = player.Character
	if char then
		table.insert(list, char)
	end
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(list, vehicles)
	end
	return list
end

-- A new route to the target: the path when there is one, else a straight line along the ground.
local function reroute(from: Vector3, to: Pick.Pad)
	routing = true
	routedAt = os.clock()
	routeToken += 1
	local token = routeToken
	local id = to.id
	local spot = Vector3.new(to.x, to.y, to.z)
	local goal = Vector3.new(to.x, to.y + 0.5, to.z)
	task.spawn(function()
		local xs: { number }, ys: { number }, zs: { number } = {}, {}, {}
		local ok = pcall(function()
			path:ComputeAsync(from, goal)
		end)
		if ok and path.Status == Enum.PathStatus.Success then
			for _, wp in path:GetWaypoints() do
				local p = wp.Position
				table.insert(xs, p.X)
				table.insert(ys, p.Y)
				table.insert(zs, p.Z)
			end
		end
		if token ~= routeToken then
			return -- a newer route was asked for
		end
		if #xs < 2 then
			-- straight, every SPACING studs, each point dropped onto what is under it
			table.clear(xs)
			table.clear(ys)
			table.clear(zs)
			rayParams.FilterDescendantsInstances = excludeList()
			local fromY = from.Y - 3 -- the root stands ~3 studs above the feet
			local flat = Vector3.new(goal.X - from.X, 0, goal.Z - from.Z)
			local steps = math.max(1, math.ceil(flat.Magnitude / SPACING))
			for i = 0, steps do
				local t = i / steps
				local x, z = from.X + flat.X * t, from.Z + flat.Z * t
				local y = fromY + (to.y - fromY) * t
				table.insert(xs, x)
				table.insert(ys, if i == steps then to.y else groundY(x, y, z))
				table.insert(zs, z)
			end
		end
		rx, ry, rz = xs, ys, zs
		rn = #xs
		table.clear(snapY)
		rayParams.FilterDescendantsInstances = excludeList()
		rcum = table.create(rn, 0)
		rTotal = Pick.measure(rx, ry, rz, rn, rcum)
		routeFor = id
		routeGoal = spot
		routing = false
	end)
end

-- ─────────────────────────────── showing ───────────────────────────────

local function setShown(on: boolean)
	if on == shown then
		return
	end
	shown = on
	if on then
		folder.Parent = workspace
		ringTween:Play()
		arrowTween:Play()
		if not menuWatch then
			menuWatch = RunService.RenderStepped:Connect(placeArrow)
		end
	else
		folder.Parent = nil
		arrowGui.Enabled = false
		ringTween:Pause()
		arrowTween:Pause()
		local w = menuWatch
		if w then
			w:Disconnect()
			menuWatch = nil
		end
	end
end

local function setAlpha(i: number, a: number)
	if lightAlpha[i] ~= a then
		lightAlpha[i] = a
		lights[i].Transparency = a
	end
end

-- Lights along the route from the player's spot on it toward the pad, the chase's head one step
-- further along every tick.
local function drawTrail(root: Vector3, spot: Vector3)
	local count = 0
	local goal = routeGoal
	if rn >= 2 and routeFor == targetId and goal and (goal - spot).Magnitude <= 0.5 then
		local s = Pick.project(rx, ry, rz, rcum, rn, root.X, root.Y - 3, root.Z)
		local first, last = Pick.crumbs(s, rTotal, SPACING, END_GAP, MAX_LIGHTS)
		for k = first, last do
			local x, y, z = Pick.at(rx, ry, rz, rcum, rn, k * SPACING)
			local sy = snapY[k]
			if not sy then
				local hit = workspace:Raycast(Vector3.new(x, y + SNAP_UP, z), Vector3.new(0, -SNAP_UP - SNAP_DOWN, 0), rayParams)
				sy = if hit then hit.Position.Y else y
				snapY[k] = sy
			end
			y = sy
			count += 1
			moveParts[count] = lights[count]
			moveCFrames[count] = CFrame.new(x, y + LIFT, z) * UP
			setAlpha(count, CHASE_FADE[(k - phase) % CHASE])
		end
	end
	for i = #moveParts, count + 1, -1 do
		moveParts[i] = nil
		moveCFrames[i] = nil
	end
	for i = count + 1, MAX_LIGHTS do
		setAlpha(i, 1)
	end
	if count > 0 then
		workspace:BulkMoveTo(moveParts, moveCFrames, Enum.BulkMoveMode.FireCFrameChanged)
	end
end

local function hasPad(id: string?): boolean
	if id == nil then
		return false
	end
	for _, p in pads do
		if p.id == id then
			return true
		end
	end
	return false
end

local function setButton(on: boolean)
	local tb = topBar
	if tb then
		pcall(tb.setActive, BUTTON, on)
	end
end

-- Ends a FIND NEXT lead: the trail, the ring and the arrow go.
local function stopLead()
	asked = false
	ledId = nil
	skipId = nil
	targetId = nil
	setShown(false)
	setButton(false)
end

local function step()
	local idx = player:GetAttribute("PlotIndex")
	local root = rootPart()
	local o = origin
	local plot = type(idx) == "number" and padsPlot == idx and o ~= nil
	local onPlot = false
	if root and o and plot then
		local l = o:PointToObjectSpace(root.Position)
		onPlot = Pick.onPlot(l.X, l.Z)
	end
	local pos = if root then root.Position else Vector3.zero
	local cash = tonumber(State.get("cash")) or 0
	-- the pad underfoot, and whether walking onto it bought it (kept up with no lead on too, so a
	-- press right after a buy leaves that pad out)
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seated = hum ~= nil and hum.SeatPart ~= nil
	local over = if root and plot then Pick.over(pads, pos.X, pos.Y, pos.Z) else nil
	overBought = Pick.bought(overId, overBought, over, over ~= nil and appeared[over.id] == true, seated, cash)
	overId = if over then over.id else nil
	table.clear(appeared)
	if not asked then
		setShown(false)
		return
	end
	if skipId ~= nil and plot and not hasPad(skipId) then
		skipId = nil -- PadSpots came without it: nothing left to skip
	end
	local pick: Pick.Pad? = nil
	if root and plot and onPlot then
		pick = Pick.choose(Pick.without(pads, skipId), cash, pos.X, pos.Y, pos.Z, targetId)
	end
	local race = raceHeld()
	local onTarget = pick ~= nil and over == pick and overBought
	local keep = Pick.keep({
		now = os.clock(),
		since = askedAt,
		race = race,
		onTarget = onTarget,
		gone = plot and not hasPad(ledId),
		lost = plot and onPlot and root ~= nil and pick == nil,
	})
	if not keep then
		stopLead()
		return
	end
	if pick then
		targetId = pick.id
		ledId = pick.id
	end
	local visible = Pick.show({
		asked = asked,
		synced = State.synced,
		plot = plot,
		onPlot = onPlot,
		race = race,
		panel = player:GetAttribute("OpenPanel") ~= nil,
		target = pick ~= nil,
		onTarget = onTarget,
	})
	setShown(visible)
	if not visible or not pick then
		return
	end
	local spot = Vector3.new(pick.x, pick.y, pick.z)
	local at = spot + Vector3.new(0, 0.12, 0)
	if at ~= ringAt then
		ringAt = at
		ring.CFrame = CFrame.new(at) * UP
	end
	-- a new route: a new pad, off the route, or now and then
	local now = os.clock()
	if not routing then
		local since = now - routedAt
		local off = math.huge
		if rn >= 2 and routeFor == targetId then
			local _, d = Pick.project(rx, ry, rz, rcum, rn, pos.X, pos.Y - 3, pos.Z)
			off = d
		end
		local g = routeGoal
		local moved = not g or (g - spot).Magnitude > 0.5 -- the plot was laid out again: same pad, new spot
		if routeFor ~= targetId or moved or since >= REPATH_EVERY or (off > OFF_ROUTE and since >= REPATH_MIN) then
			reroute(pos, pick)
		end
	end
	phase += 1
	drawTrail(pos, spot)
end

-- FIND NEXT: start a lead to the next pad the player can pay for, stop the one on, or say why
-- there is nothing to lead to.
function PadGuide.find()
	local idx = player:GetAttribute("PlotIndex")
	local root = rootPart()
	local o = origin
	local plot = type(idx) == "number" and padsPlot == idx and o ~= nil
	local onPlot = false
	if root and o and plot then
		local l = o:PointToObjectSpace(root.Position)
		onPlot = Pick.onPlot(l.X, l.Z)
	end
	local pos = if root then root.Position else Vector3.zero
	local cash = tonumber(State.get("cash")) or 0
	local skip = if overBought then overId else nil
	local verdict, pad = Pick.press({
		on = asked,
		synced = State.synced == true,
		claimed = type(idx) == "number",
		plot = plot and root ~= nil,
		onPlot = onPlot,
		race = raceHeld(),
	}, pads, cash, pos.X, pos.Y, pos.Z, skip)
	if verdict == "stop" then
		stopLead()
		return
	end
	if verdict == "lead" and pad then
		asked = true
		askedAt = os.clock()
		targetId = pad.id
		ledId = pad.id
		skipId = skip
		setButton(true)
		local ok, err = pcall(step) -- show it now, not on the next tick
		if not ok then
			warn("[PadGuide] " .. tostring(err))
		end
		return
	end
	local text = Pick.pressText(verdict, pad, cash, Format.cash)
	if text then
		Notify.show(text, "Info")
	end
end

-- The FIND NEXT button on the side menu (UI/TopBar starts first) and DPadLeft on a gamepad (the
-- button is also selectable with the gamepad's menu navigation). DPadLeft passes on while a panel
-- or the how-to-play cards are open or the menu selection is on a button (PadGuidePick.padKey).
local function hookButton()
	-- a TopBar that failed to load leaves the gamepad key (and no button), not a dead guide
	local okRequire, api = pcall(function(): any
		return require(script.Parent.Parent.UI.TopBar) :: any
	end)
	if okRequire and type(api) == "table" and type(api.registerButton) == "function" then
		local ok, err = pcall(api.registerButton, BUTTON, BUTTON_ICON, PadGuide.find)
		if ok then
			topBar = api
		else
			warn("[PadGuide] TopBar.registerButton failed: " .. tostring(err))
		end
	else
		warn("[PadGuide] TopBar.registerButton is not available: " .. tostring(api))
	end
	ContextActionService:BindAction(ACTION, function(_, inputState: Enum.UserInputState): Enum.ContextActionResult
		if inputState ~= Enum.UserInputState.Begin then
			return Enum.ContextActionResult.Pass
		end
		-- a panel or the gamepad's menu selection owns DPadLeft (it moves the selection there)
		if not Pick.padKey({
			selected = GuiService.SelectedObject ~= nil,
			panel = player:GetAttribute("OpenPanel") ~= nil,
			tutorial = player:GetAttribute("TutorialOpen") == true,
		}) then
			return Enum.ContextActionResult.Pass
		end
		task.spawn(PadGuide.find)
		return Enum.ContextActionResult.Sink
	end, false, PAD_KEY)
end

function PadGuide.init()
	build()
	hookButton()
	Net.event("PadSpots").OnClientEvent:Connect(onSpots)
	player:GetAttributeChangedSignal("PlotIndex"):Connect(placePads)
	placePads()
	task.spawn(function()
		while true do
			task.wait(TICK)
			local ok, err = pcall(step)
			if not ok then
				warn("[PadGuide] " .. tostring(err))
			end
		end
	end)
end

return PadGuide
