--!strict
-- Emberfrost Island, client side (island spec §6.7, §8.4): the region banner and the island's
-- moving parts. Everything the builders tag is optional: a tag that never arrives costs nothing.
--
--   * Coast grids: IslandShape.init runs in a task with a frame yield (about 1 s interpreted on a
--     desktop, 2 to 4 s on a phone, spread over frames), then RoadPath is warmed. It starts
--     START_DELAY seconds after join (the join itself stays smooth) or at once when the player
--     leaves the hub. Nothing here or in DriveController calls height, isWater or regionAt before
--     IslandShape.ready().
--   * Region banner: IslandShape.regionAt at the player's position 4 times a second. A new region
--     that holds for REGION_HOLD seconds slides a NOW ENTERING banner down at the top centre, under
--     RaceHud's top panels and clear of its next-race chip, and back up after BANNER_SHOW seconds.
--     The region you join in is taken silently, and a region shown in the last REGION_REPEAT
--     seconds is taken silently too, so driving along a border never flickers banners.
--   * Rotors (tag IslandRotor, attribute Rpm, default 12) turn about their pivot's look axis
--     (attribute Axis "X" | "Y" | "Z" picks another local axis), within ROTOR_RANGE of the camera.
--   * The lighthouse lamp (tag IslandBeam, attribute Rpm, default 6) turns about its pivot's up axis.
--   * Lava glow (tag IslandLava: a Light, or a part holding Lights) flickers round its brightness.
--   * Silhouettes (tag IslandSilhouette: parts, or models of parts) are hidden locally
--     (LocalTransparencyModifier) inside the streamed radius the far view measures round the
--     player (Controllers/IslandFar; before it has, within Island.Streaming.silhouetteHide of the
--     camera), where the real terrain and models stream in. A silhouette model with a ShowBeyond
--     attribute (the suspension bridges) hides only within that distance of the camera: a client
--     at Automatic graphics quality culls the real bridge's small parts from about 540 on.
--   * The far view (Controllers/IslandFar): the island mesh, the far sea and the hub stand-in
--     where the real terrain has streamed out.
--   * Headlights at night: a local SpotLight on the front of the player's car and the nearest
--     other cars (HEAD_MAX), pooled, shadows off.
--   * High air: Atmosphere Density and Haze thin with the camera's height (Island.HighAir),
--     and indoors: inside a part tagged IndoorVolume (the HQ's floors, Build/Facility) the haze
--     eases off so a long room does not fade to white.
--   Moving parts are anchored and server-owned, so the local CFrames never replicate.
--
--   IslandFX.init()
--   IslandFX.ready(): boolean           coast grids built and roads warmed
--   IslandFX.region(): Island.Region?   the region the player is in (nil until ready)
--   IslandFX.RegionChanged              RBXScriptSignal (region: Island.Region)
local CollectionService = game:GetService("CollectionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Island = require(Shared.Config.Island)
local Kit = require(script.Parent.Parent.UI.Kit)
local RaceCalm = require(script.Parent.Parent.UI.RaceCalm)
local IslandFar = require(script.Parent.IslandFar)

local IslandFX = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local START_DELAY = 4 -- seconds after init before the coast grids are built (sooner off the hub)
local YIELD_SLICE = 0.004 -- seconds of grid building between frame yields
local REGION_RATE = 0.25 -- seconds between region samples (4 Hz)
local REGION_HOLD = 0.5 -- a new region must hold this long before its banner shows
local REGION_REPEAT = 20 -- a region shown this recently is entered again silently
local BANNER_SHOW = 3.2 -- seconds the banner stays down
local ROTOR_RANGE = 1500 -- studs from the camera
local BEAM_RANGE = 4000
local LAVA_RANGE = 1400
local LAVA_RATE = 0.1 -- seconds between flicker steps
local SILHOUETTE_RATE = 0.5 -- seconds between silhouette distance passes
local HIDE = Island.Streaming.silhouetteHide
local TRUSS_SHOW_BEYOND = 560 -- past the real truss's cull at Automatic quality (about 540)
local TRUSS_HIGH_QUALITY = 8 -- manual graphics quality from which the real lattice renders throughout
local AIR = Island.HighAir
local AIR_RATE = 0.1 -- seconds between atmosphere steps
local HUB_X, HUB_Z = Island.Hub.resetHalfX, Island.Hub.resetHalfZ

-- Banner (design px, drawn at Kit.hudScale)
local B = {
	TOP = 64, -- below the Roblox top bar strip, level with RaceHud's top stack
	GAP = 8, -- clear of RaceHud's panels and chip
	H = 78,
	STRIPE_X = 12,
	STRIPE_W = 10,
	TEXT_X = 34,
	PAD_R = 24,
	MIN_W = 260,
	MAX_W = 560,
	SIDE = 16, -- screen px kept clear at the left and right
	CAPTION = 16,
	NAME = 34,
	NAME_MIN = 22,
}

local SLIDE_IN = TweenInfo.new(0.45, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local SLIDE_OUT = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In)

-- Banner stripe colours by region: bay water blue, snow ice, volcano ember, mesa sandstone, coast
-- teal, green lands green.
local WATER = Color3.fromRGB(36, 146, 255)
local SNOW = Color3.fromRGB(170, 222, 255)
local EMBER = Color3.fromRGB(255, 96, 40)
local SANDSTONE = Color3.fromRGB(240, 168, 84)
local COAST = Color3.fromRGB(32, 206, 196)
local GREEN = C.Green
local REGION_COLOR: { [string]: Color3 } = {
	PaddockBay = WATER,
	WindwardStrait = WATER,
	EmberlineNarrows = WATER,
	EmberBasin = WATER,
	OpenSea = WATER,
	Frostcrown = SNOW,
	Palehorn = SNOW,
	Emberhold = EMBER,
	LavaCoast = EMBER,
	Cinder = EMBER,
	Anvil = SANDSTONE,
	Stormhorn = SANDSTONE,
	Harebell = GREEN,
	HarebellPass = GREEN,
	Kestrel = GREEN,
	Brightwater = GREEN,
	Saltback = GREEN,
	Sunrise = GREEN,
	Driftwood = COAST,
	Sentinel = COAST,
	Northwind = COAST,
	Glasswater = COAST,
	Beacon = COAST,
}

local regionEvent = Instance.new("BindableEvent")
IslandFX.RegionChanged = regionEvent.Event

------------------------------------------------------------------------------------------------
-- Shared island modules, loaded lazily and protected: a broken island module never takes the
-- rest of the client down with it.

local shapeMod: any = nil
local roadsMod: any = nil
local loadTried = false
local function modules(): (any, any)
	if not loadTried then
		loadTried = true
		local ok, shape, roads = pcall(function(): (any, any)
			local folder = Shared:WaitForChild("Island", 10)
			assert(folder, "ReplicatedStorage.Shared.Island is missing")
			local a = require(folder:WaitForChild("IslandShape") :: ModuleScript) :: any
			local b = require(folder:WaitForChild("RoadPath") :: ModuleScript) :: any
			return a, b
		end)
		if ok then
			shapeMod, roadsMod = shape, roads
		else
			warn("[IslandFX] island modules failed to load:", shape)
		end
	end
	return shapeMod, roadsMod
end

local islandReady = false
local building = false

local function focusPosition(): Vector3?
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return root.Position -- a seated character rides the car
	end
	local cam = workspace.CurrentCamera
	return if cam then cam.Focus.Position else nil
end

local function offHub(p: Vector3): boolean
	return math.abs(p.X) >= HUB_X or math.abs(p.Z) >= HUB_Z
end

------------------------------------------------------------------------------------------------
-- Region banner

type Banner = {
	gui: ScreenGui,
	holder: Frame,
	scale: UIScale,
	stripe: Frame,
	caption: TextLabel,
	name: TextLabel,
}

local banner: Banner? = nil
local bannerToken = 0
local bannerShown = false
local currentRegion: Island.Region? = nil
local candidate: Island.Region? = nil
local candidateSince = 0
local lastShown: { [string]: number } = {}

local function textWidth(text: string, size: number): number
	return math.ceil(TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
end

local function even(n: number): number
	local r = math.ceil(n)
	return if r % 2 == 0 then r else r + 1
end

local function buildBanner(): Banner
	local gui = Instance.new("ScreenGui")
	gui.Name = "IslandFX"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 5 -- over the race panels (3) and the drive HUD (4), under the side menu (6)

	local holder = Instance.new("Frame")
	holder.Name = "RegionBanner"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(B.MIN_W, B.H)
	holder.Position = UDim2.fromOffset(0, -B.H - 20)
	holder.Visible = false
	holder.Parent = gui
	local scale = Instance.new("UIScale")
	scale.Parent = holder

	local plate = Kit.frame({
		Name = "Plate",
		Color = C.Carbon,
		Radius = 14,
		Size = UDim2.fromScale(1, 1),
		ZIndex = 2,
		Parent = holder,
	})
	Kit.stroke(plate, C.Outline, 3, 0)
	Kit.bevel(plate, 4)
	local stripe = Kit.frame({
		Name = "Stripe",
		Color = WATER,
		Radius = 5,
		Position = UDim2.fromOffset(B.STRIPE_X, 12),
		Size = UDim2.fromOffset(B.STRIPE_W, B.H - 24),
		ZIndex = 3,
		Parent = plate,
	})
	Kit.stroke(stripe, C.Outline, 2, 0)
	local caption = Kit.text({
		Name = "Caption",
		Text = "NOW ENTERING",
		Font = Kit.Fonts.Title,
		TextSize = B.CAPTION,
		Color = C.Yellow,
		Position = UDim2.fromOffset(B.TEXT_X, 10),
		Size = UDim2.new(1, -(B.TEXT_X + B.PAD_R), 0, 18),
		ZIndex = 3,
		Parent = plate,
	})
	local name = Kit.text({
		Name = "Region",
		Text = "",
		Font = Kit.Fonts.Title,
		TextSize = B.NAME,
		Color = C.Text,
		Position = UDim2.fromOffset(B.TEXT_X, 30),
		Size = UDim2.new(1, -(B.TEXT_X + B.PAD_R), 0, 38),
		Outline = true,
		ZIndex = 3,
		Parent = plate,
	})
	name.TextTruncate = Enum.TextTruncate.AtEnd
	gui.Parent = player:WaitForChild("PlayerGui")
	return { gui = gui, holder = holder, scale = scale, stripe = stripe, caption = caption, name = name }
end

-- The banner's top edge (gui px): under the Roblox top bar, RaceHud's visible top panels and, where
-- they overlap it, the next-race chip and podium toast in the top-right corner.
local function bannerTop(b: Banner, left: number, right: number, s: number): number
	local origin = b.gui.AbsolutePosition
	local top = B.TOP * s
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local hud = pg and pg:FindFirstChild("RaceHud")
	if not hud then
		return top
	end
	local stack = hud:FindFirstChild("TopStack")
	if stack and stack:IsA("GuiObject") and stack.Visible then
		for _, child in stack:GetChildren() do
			if child:IsA("GuiObject") and child.Visible and child.AbsoluteSize.Y > 0 then
				top = math.max(top, child.AbsolutePosition.Y + child.AbsoluteSize.Y - origin.Y + B.GAP * s)
			end
		end
	end
	for _, name in { "ChipHolder", "ResultToastHolder" } do
		local g = hud:FindFirstChild(name, true)
		if g and g:IsA("GuiObject") and g.Visible and g.AbsoluteSize.Y > 0 then
			local gl = g.AbsolutePosition.X - origin.X
			local gr = gl + g.AbsoluteSize.X
			if gl < right and gr > left then
				top = math.max(top, g.AbsolutePosition.Y + g.AbsoluteSize.Y - origin.Y + B.GAP * s)
			end
		end
	end
	return top
end

local function showBanner(region: Island.Region)
	local b = banner
	if not b then
		b = buildBanner()
		banner = b
	end
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	local area = b.gui.AbsoluteSize
	if area.X < 50 or area.Y < 50 then
		area = vp
	end
	local s = Kit.hudScale(vp)
	local room = math.floor(math.min(B.MAX_W, area.X / s - 2 * B.SIDE))
	-- the name at the largest whole size from NAME down to NAME_MIN that fits the room
	local text = region.name
	local size = B.NAME
	local inner = room - B.TEXT_X - B.PAD_R
	while size > B.NAME_MIN and textWidth(text, size) > inner do
		size -= 1
	end
	local w = math.clamp(even(B.TEXT_X + math.max(textWidth(text, size), textWidth(b.caption.Text, B.CAPTION)) + B.PAD_R), B.MIN_W, math.max(B.MIN_W, room))
	b.name.Text = text
	b.name.TextSize = size
	b.stripe.BackgroundColor3 = REGION_COLOR[region.id] or Kit.accent
	b.scale.Scale = s
	b.holder.Size = UDim2.fromOffset(w, B.H)
	local x = math.floor((area.X - w * s) / 2)
	local y = math.floor(bannerTop(b, x, x + w * s, s))
	local hidden = UDim2.fromOffset(x, -math.ceil(B.H * s) - 12)
	local shown = UDim2.fromOffset(x, y)

	bannerToken += 1
	local token = bannerToken
	if not bannerShown then
		b.holder.Position = hidden
	else
		b.holder.Position = UDim2.fromOffset(x, b.holder.Position.Y.Offset)
	end
	bannerShown = true
	b.holder.Visible = true
	TweenService:Create(b.holder, SLIDE_IN, { Position = shown }):Play()
	task.delay(BANNER_SHOW, function()
		if token ~= bannerToken then
			return -- a newer region took the banner
		end
		local out = TweenService:Create(b.holder, SLIDE_OUT, { Position = hidden })
		out.Completed:Once(function()
			if token == bannerToken then
				b.holder.Visible = false
				bannerShown = false
			end
		end)
		out:Play()
	end)
end

local function sampleRegion()
	local shape = shapeMod
	if not islandReady or not shape then
		return
	end
	local p = focusPosition()
	if not p then
		return
	end
	local ok, r = pcall(shape.regionAt, p.X, p.Z)
	if not ok or type(r) ~= "table" then
		return
	end
	local region = r :: Island.Region
	local now = os.clock()
	if currentRegion == nil then
		currentRegion = region -- where the player joined: no banner
		lastShown[region.id] = now
		regionEvent:Fire(region)
		return
	end
	if region.id == (currentRegion :: Island.Region).id then
		candidate = nil
		return
	end
	if candidate == nil or (candidate :: Island.Region).id ~= region.id then
		candidate = region
		candidateSince = now
		return
	end
	if now - candidateSince < REGION_HOLD then
		return
	end
	candidate = nil
	currentRegion = region
	regionEvent:Fire(region)
	local seen = lastShown[region.id]
	lastShown[region.id] = now
	-- no banner on a racer's calm screen (UI/RaceCalm): the grid teleport into Paddock Bay put
	-- it over the start lights (Studio review 2026-12-18)
	if (seen == nil or now - seen > REGION_REPEAT) and not RaceCalm.view() then
		showBanner(region)
	end
end

------------------------------------------------------------------------------------------------
-- Moving parts: rotors, the lighthouse lamp, lava glow, silhouettes

type Spinner = { inst: PVInstance, base: CFrame, axis: Vector3, rate: number, angle: number, range: number }
type Flicker = { light: Light, base: number, seed: number }
-- near: a silhouette (the bridges') that shows from this far from the camera on, whatever the
-- streamed radius (attribute ShowBeyond on the tagged model)
-- truss: a bridge silhouette's solid truss girder (attribute TrussShade), which shows only where the
-- real lattice is culled: past TRUSS_SHOW_BEYOND at Automatic or a low quality, and like a plain
-- silhouette (past the streamed radius) at a high manual quality, where the lattice renders throughout
type Shade = { part: BasePart, hidden: boolean, near: number?, truss: boolean }

local spinners: { [Instance]: Spinner } = {}
local flickers: { [Light]: Flicker } = {}
local shades: { [BasePart]: Shade } = {}
local modelShades: { [Instance]: { RBXScriptConnection } } = {}

local AXES: { [string]: Vector3 } = { X = Vector3.xAxis, Y = Vector3.yAxis, Z = Vector3.zAxis }

local function pivotOf(inst: Instance): CFrame?
	if inst:IsA("Model") then
		return inst:GetPivot()
	elseif inst:IsA("BasePart") then
		return inst.CFrame
	end
	return nil
end

local function addSpinner(inst: Instance, defaultRpm: number, defaultAxis: string, range: number)
	if spinners[inst] or not (inst:IsA("Model") or inst:IsA("BasePart")) then
		return
	end
	local base = pivotOf(inst)
	if not base then
		return
	end
	local rpmAttr = inst:GetAttribute("Rpm")
	local rpm = if type(rpmAttr) == "number" and rpmAttr == rpmAttr then math.clamp(rpmAttr, -120, 120) else defaultRpm
	local axisAttr = inst:GetAttribute("Axis")
	local axis = AXES[if type(axisAttr) == "string" then string.upper(axisAttr) else defaultAxis] or AXES[defaultAxis] or Vector3.zAxis
	spinners[inst] = {
		inst = inst :: PVInstance,
		base = base,
		axis = axis,
		rate = rpm * math.pi / 30, -- rad/s
		angle = 0,
		range = range,
	}
end

local function addFlickerLight(light: Instance)
	if light:IsA("Light") and not flickers[light] then
		flickers[light] = { light = light, base = light.Brightness, seed = math.random() * 100 }
	end
end

local function addLava(inst: Instance)
	if inst:IsA("Light") then
		addFlickerLight(inst)
		return
	end
	for _, d in inst:GetDescendants() do
		addFlickerLight(d)
	end
end

local function removeLava(inst: Instance)
	if inst:IsA("Light") then
		flickers[inst] = nil
		return
	end
	for light, rec in flickers do
		if not light:IsDescendantOf(game) or light:IsDescendantOf(inst) then
			flickers[light] = nil
			rec.light.Brightness = rec.base
		end
	end
end

local function addShadePart(p: Instance, near: number?)
	if p:IsA("BasePart") and not shades[p] then
		local truss = p:GetAttribute("TrussShade") == true
		shades[p] = { part = p, hidden = false, near = if truss and near then TRUSS_SHOW_BEYOND else near, truss = truss }
	end
end

local function addSilhouette(inst: Instance)
	local nearAttr = inst:GetAttribute("ShowBeyond")
	local near = if type(nearAttr) == "number" then nearAttr else nil
	if inst:IsA("BasePart") then
		addShadePart(inst, near)
		return
	end
	if modelShades[inst] then
		return
	end
	for _, d in inst:GetDescendants() do
		addShadePart(d, near)
	end
	modelShades[inst] = {
		inst.DescendantAdded:Connect(function(d: Instance)
			addShadePart(d, near)
		end),
		inst.DescendantRemoving:Connect(function(d: Instance)
			if d:IsA("BasePart") then
				shades[d] = nil
			end
		end),
	}
end

local function removeSilhouette(inst: Instance)
	if inst:IsA("BasePart") then
		shades[inst] = nil
		return
	end
	local conns = modelShades[inst]
	if conns then
		for _, c in conns do
			c:Disconnect()
		end
		modelShades[inst] = nil
	end
	for part in shades do
		if part:IsDescendantOf(inst) or not part:IsDescendantOf(game) then
			shades[part] = nil
		end
	end
end

local function watchTag(tag: string, added: (Instance) -> (), removed: (Instance) -> ())
	for _, inst in CollectionService:GetTagged(tag) do
		added(inst)
	end
	CollectionService:GetInstanceAddedSignal(tag):Connect(added)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(removed)
end

local lavaAge = 0
local shadeAge = 0
local clock = 0

local function stepSpinners(dt: number, cam: Vector3)
	for inst, sp in spinners do
		if not inst.Parent then
			spinners[inst] = nil
		else
			sp.angle = (sp.angle + sp.rate * dt) % (2 * math.pi)
			if (sp.base.Position - cam).Magnitude <= sp.range then
				local cf = sp.base * CFrame.fromAxisAngle(sp.axis, sp.angle)
				if inst:IsA("Model") then
					inst:PivotTo(cf)
				elseif inst:IsA("BasePart") then
					inst.CFrame = cf
				end
			end
		end
	end
end

local function stepLava(cam: Vector3)
	for light, f in flickers do
		local parent = light.Parent
		if not parent then
			flickers[light] = nil
		else
			local at = if parent:IsA("BasePart") then parent.Position elseif parent:IsA("Attachment") then parent.WorldPosition else nil
			if at == nil or (at - cam).Magnitude <= LAVA_RANGE then
				-- two slow noise bands: a lazy swell with a quicker shimmer on top
				local n = math.noise(clock * 0.7, f.seed) * 0.6 + math.noise(clock * 2.3, f.seed + 31) * 0.4
				light.Brightness = f.base * math.clamp(0.85 + 0.45 * n, 0.55, 1.15)
			end
		end
	end
end

-- A silhouette hides where the real terrain has streamed in round the player (the far view's
-- probed radius: a phone that holds only 256 studs keeps the silhouettes from there on); until
-- the far view has measured it, within HIDE of the camera. Silhouettes lie under the real ground,
-- so the rule only saves drawing them where they cannot be seen.
-- distance from p to the nearest point of a part's box
local function nearest(part: BasePart, p: Vector3): number
	local q = part.CFrame:PointToObjectSpace(p)
	local h = part.Size / 2
	local c = Vector3.new(math.clamp(q.X, -h.X, h.X), math.clamp(q.Y, -h.Y, h.Y), math.clamp(q.Z, -h.Z, h.Z))
	return (q - c).Magnitude
end

local function stepShades(cam: Vector3)
	local farR, farAt = IslandFar.hideRadius(), IslandFar.focus()
	local useFar = farAt ~= nil
	local q = UserSettings():GetService("UserGameSettings").SavedQualityLevel
	local highQ = q ~= Enum.SavedQualitySetting.Automatic and q.Value >= TRUSS_HIGH_QUALITY
	local at = if farAt then farAt else cam
	local r2 = HIDE * HIDE
	for part, sh in shades do
		if not part.Parent then
			shades[part] = nil
		else
			local d = part.Position - at
			local hide
			if sh.truss then
				-- a girder runs hundreds of studs: hide it once its nearest point is where the real
				-- lattice draws (centre distances left a long girder's near end showing as a plate)
				if highQ then
					hide = nearest(part, at) < (if useFar then farR else HIDE)
				else
					-- and only where the real bridge has streamed in: a phone that holds 256 studs
					-- keeps the girder from there on, not from TRUSS_SHOW_BEYOND
					hide = nearest(part, cam) < (sh.near or TRUSS_SHOW_BEYOND) and (not useFar or nearest(part, at) < farR)
				end
			elseif sh.near then
				-- within `near` of the camera, and (as a plain silhouette) wholly inside the streamed
				-- radius, so a low-memory client sees no gap between its streamed edge and `near`
				local dc = part.Position - cam
				hide = dc.X * dc.X + dc.Y * dc.Y + dc.Z * dc.Z < sh.near * sh.near
					and (not useFar or d.Magnitude + part.Size.Magnitude / 2 < farR)
			elseif useFar then
				hide = d.Magnitude + part.Size.Magnitude / 2 < farR
			else
				hide = d.X * d.X + d.Y * d.Y + d.Z * d.Z < r2
			end
			if hide ~= sh.hidden then
				sh.hidden = hide
				part.LocalTransparencyModifier = if hide then 1 else 0
			end
		end
	end
end

------------------------------------------------------------------------------------------------
-- Headlights at night: the island roads are lit only at plazas, pads, bridges and the causeway,
-- so at night the local car (and the nearest other cars) carry a local SpotLight at the front of
-- the body. Pooled (HEAD_MAX rigs, created once), shadows off, removed by day.

local HEAD_MAX = 4
local HEAD_RANGE = 350 -- other cars this close to the camera get one
local HEAD_RATE = 0.5 -- seconds between assignments
local HEAD_COLOR = Color3.fromRGB(255, 240, 214)

type HeadRig = { att: Attachment, light: SpotLight, glow: PointLight, model: Model? }
local headRigs: { HeadRig } = {}
local headAge = 0
local dayNight: any = nil
local dayNightTried = false

local function isNight(): boolean
	if not dayNightTried then
		dayNightTried = true
		local ok, mod = pcall(function(): any
			local m = script.Parent:FindFirstChild("DayNight")
			return if m and m:IsA("ModuleScript") then require(m) :: any else nil
		end)
		dayNight = if ok then mod else nil
	end
	if dayNight and type(dayNight.isNight) == "function" then
		return dayNight.isNight() == true
	end
	local attr = workspace:GetAttribute("Night")
	return attr == true
end

local function newHeadRig(): HeadRig
	local att = Instance.new("Attachment")
	att.Name = "IslandHeadlight"
	local light = Instance.new("SpotLight")
	light.Face = Enum.NormalId.Front
	light.Range = 60
	light.Angle = 80
	light.Brightness = 4
	light.Color = HEAD_COLOR
	light.Shadows = false
	light.Parent = att
	-- a short soft glow round the nose so the car itself reads in the dark
	local glow = Instance.new("PointLight")
	glow.Range = 12
	glow.Brightness = 0.6
	glow.Color = HEAD_COLOR
	glow.Shadows = false
	glow.Parent = att
	return { att = att, light = light, glow = glow, model = nil }
end

local function carNose(model: Model): (BasePart?, CFrame?)
	local chassis = model.PrimaryPart
	if not chassis then
		return nil, nil
	end
	local ok, cf, size = pcall(function()
		return model:GetBoundingBox()
	end)
	if not ok then
		return nil, nil
	end
	-- the front of the box (-Z is forward), a little in and up from the bottom of the body
	local nose = (cf :: CFrame) * CFrame.new(0, -(size :: Vector3).Y * 0.2, -(size :: Vector3).Z / 2 + 0.4)
	return chassis, chassis.CFrame:ToObjectSpace(nose)
end

-- Detach a rig; one whose car was destroyed (the attachment went with it) is rebuilt.
local function releaseHead(rig: HeadRig)
	rig.model = nil
	if not pcall(function()
		rig.att.Parent = nil
	end) then
		local fresh = newHeadRig()
		rig.att, rig.light, rig.glow = fresh.att, fresh.light, fresh.glow
	end
end

local function assignHeadlights(cam: Vector3)
	if #headRigs == 0 then
		for _ = 1, HEAD_MAX do
			table.insert(headRigs, newHeadRig())
		end
	end
	local night = isNight()
	local vehicles = workspace:FindFirstChild("Vehicles")
	local want: { Model } = {}
	if night and vehicles then
		local char = player.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local seat = hum and hum.SeatPart
		local mine = seat and seat:FindFirstAncestorOfClass("Model")
		local others: { { any } } = {}
		for _, m in vehicles:GetChildren() do
			if m:IsA("Model") and m.PrimaryPart then
				if m == mine then
					table.insert(want, 1, m)
				else
					local dist = (m.PrimaryPart.Position - cam).Magnitude
					if dist < HEAD_RANGE then
						table.insert(others, { dist, m })
					end
				end
			end
		end
		table.sort(others, function(a, b)
			return a[1] < b[1]
		end)
		for _, o in others do
			if #want >= HEAD_MAX then
				break
			end
			table.insert(want, o[2])
		end
	end
	local keep: { [Model]: boolean } = {}
	for _, m in want do
		keep[m] = true
	end
	local free: { HeadRig } = {}
	local has: { [Model]: boolean } = {}
	for _, rig in headRigs do
		local m = rig.model
		if m and keep[m] and m.Parent and rig.att.Parent then
			has[m] = true
		else
			releaseHead(rig)
			table.insert(free, rig)
		end
	end
	for _, m in want do
		if not has[m] then
			local rig = table.remove(free)
			if not rig then
				break
			end
			local chassis, offset = carNose(m)
			if chassis and offset then
				rig.att.CFrame = offset
				rig.att.Parent = chassis
				rig.model = m
			end
		end
	end
end

------------------------------------------------------------------------------------------------
-- High air: thinner atmosphere the higher the camera (Island.HighAir), written locally over the
-- ground-level values DayNight keeps in the Atmosphere's BaseDensity and BaseHaze attributes.
-- A server write (DayNight steps Density and Haze about 5 times a second through dusk and dawn)
-- is taken over again in the same frame (watchAir), not on the next step, so the haze never
-- flashes to the full ground value high up or indoors. Inside a part tagged IndoorVolume the haze
-- and density ease down to INDOOR_HAZE and INDOOR_DENSITY of that.

local airAge = 0
local atmosphere: Atmosphere? = nil
local airDensityK, airHazeK = 1, 1 -- the last step's scales of the ground-level values
local airConns: { RBXScriptConnection } = {}
local INDOOR_TAG = "IndoorVolume"
local INDOOR_DENSITY, INDOOR_HAZE = 0.25, 0.2
local INDOOR_EASE = 0.25 -- of the way per atmosphere step
local indoor = 0

local function insideIndoor(cam: Vector3): boolean
	for _, inst in CollectionService:GetTagged(INDOOR_TAG) do
		if inst:IsA("BasePart") then
			local p = inst.CFrame:PointToObjectSpace(cam)
			local h = inst.Size / 2
			if math.abs(p.X) <= h.X and math.abs(p.Y) <= h.Y and math.abs(p.Z) <= h.Z then
				return true
			end
		end
	end
	return false
end

-- Writes the ground-level values times the last step's scales (no-op when they already stand).
local function applyAir(atm: Atmosphere)
	local bd, bh = atm:GetAttribute("BaseDensity"), atm:GetAttribute("BaseHaze")
	if type(bd) ~= "number" or type(bh) ~= "number" then
		return
	end
	local density, haze = bd * airDensityK, bh * airHazeK
	if math.abs(atm.Density - density) > 1e-3 then
		atm.Density = density
	end
	if math.abs(atm.Haze - haze) > 1e-3 then
		atm.Haze = haze
	end
end

-- Reapplies the local values whenever the server's replicate over them (or the ground values move).
local function watchAir(atm: Atmosphere)
	for _, c in airConns do
		c:Disconnect()
	end
	table.clear(airConns)
	local function reapply()
		if atmosphere == atm then
			applyAir(atm)
		end
	end
	table.insert(airConns, atm:GetPropertyChangedSignal("Density"):Connect(reapply))
	table.insert(airConns, atm:GetPropertyChangedSignal("Haze"):Connect(reapply))
	table.insert(airConns, atm:GetAttributeChangedSignal("BaseDensity"):Connect(reapply))
	table.insert(airConns, atm:GetAttributeChangedSignal("BaseHaze"):Connect(reapply))
end

local function stepAir(cam: Vector3)
	local camY = cam.Y
	local atm = atmosphere
	if not atm or atm.Parent ~= Lighting then
		atm = Lighting:FindFirstChildOfClass("Atmosphere")
		atmosphere = atm
		if atm then
			watchAir(atm)
		end
	end
	if not atm then
		return
	end
	local t = math.clamp((camY - AIR.from) / (AIR.to - AIR.from), 0, 1)
	t = t * t * (3 - 2 * t)
	indoor += ((if insideIndoor(cam) then 1 else 0) - indoor) * INDOOR_EASE
	airDensityK = (1 + (AIR.density - 1) * t) * (1 + (INDOOR_DENSITY - 1) * indoor)
	airHazeK = (1 + (AIR.haze - 1) * t) * (1 + (INDOOR_HAZE - 1) * indoor)
	applyAir(atm)
end

local function onRender(dt: number)
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local cam = camera.CFrame.Position
	clock += dt
	if next(spinners) ~= nil then
		stepSpinners(dt, cam)
	end
	lavaAge += dt
	if lavaAge >= LAVA_RATE then
		lavaAge = 0
		if next(flickers) ~= nil then
			stepLava(cam)
		end
	end
	headAge += dt
	if headAge >= HEAD_RATE then
		headAge = 0
		assignHeadlights(cam)
	end
	airAge += dt
	if airAge >= AIR_RATE then
		airAge = 0
		stepAir(cam)
	end
	shadeAge += dt
	if shadeAge >= SILHOUETTE_RATE then
		shadeAge = 0
		if next(shades) ~= nil then
			stepShades(cam)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Coast grids

local function buildIsland()
	if building or islandReady then
		return
	end
	building = true
	task.spawn(function()
		local shape, roads = modules()
		if not shape or not roads then
			return
		end
		local last = os.clock()
		local ok, err = pcall(shape.init, function()
			if os.clock() - last >= YIELD_SLICE then
				task.wait()
				last = os.clock()
			end
		end)
		if not ok then
			warn("[IslandFX] IslandShape.init failed:", err)
			return
		end
		task.wait()
		local okRoads, errRoads = pcall(roads.all) -- the reset and safety-net queries build it otherwise
		if not okRoads then
			warn("[IslandFX] RoadPath failed to build:", errRoads)
		end
		islandReady = shape.ready() == true
	end)
end

------------------------------------------------------------------------------------------------
-- Public API

function IslandFX.ready(): boolean
	return islandReady
end

function IslandFX.region(): Island.Region?
	return currentRegion
end

local started = false

function IslandFX.init()
	if started then
		return
	end
	started = true
	watchTag("IslandRotor", function(inst: Instance)
		addSpinner(inst, 12, "Z", ROTOR_RANGE)
	end, function(inst: Instance)
		spinners[inst] = nil
	end)
	watchTag("IslandBeam", function(inst: Instance)
		addSpinner(inst, 6, "Y", BEAM_RANGE)
	end, function(inst: Instance)
		spinners[inst] = nil
	end)
	watchTag("IslandLava", addLava, removeLava)
	watchTag("IslandSilhouette", addSilhouette, removeSilhouette)
	RunService.RenderStepped:Connect(onRender)
	IslandFar.init()

	task.spawn(function()
		local waited = 0
		while not building and waited < START_DELAY do
			local p = focusPosition()
			if p and offHub(p) then
				break
			end
			waited += task.wait(0.25)
		end
		buildIsland()
		while true do
			task.wait(REGION_RATE)
			sampleRegion()
		end
	end)
end

return IslandFX
