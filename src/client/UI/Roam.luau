--!strict
-- ROAM: free roam on Emberfrost Island (island spec §6.2).
--
--   * The ROAM side button (TopBar.registerButton("ROAM", "Car", cb)), right after PADDOCK. While
--     workspace IslandReady is not true its caption shows the island's progress ("64 %") and a
--     tap only says "The island is still forming: 64 %" (from workspace IslandProgress). If the
--     server gives up instead (workspace IslandError set while IslandReady is not true: the island
--     could not be built), the caption reads CLOSED and a tap says free roam is closed on this
--     server. Both texts come from Config/Island's RoamText, the one place for the server's
--     refusals too. Once the island is ready the caption reads ROAM and a "!" badge shows until
--     the picker is first opened this session.
--   * The picker (FREE ROAM): the player's own cars, the one driving now (or last driven) first,
--     then by top speed; cars their track is too small for are LOCKED ("Needs the Club
--     Circuit"); the Robux cars they don't own yet follow with their price (a tap prompts the
--     pass). Tapping a car invokes RoamVehicle(vehicleId): the server builds it on a free spawn
--     bay of the player's gate plaza and seats them. A refusal shows on the picker's note line.
--   * One panel at a time (LocalPlayer attribute "OpenPanel" = "Roam"); the red X, gamepad B and
--     ROAM again close it. It never opens during a race the player is entered in or in a car
--     going faster than walking pace, and it closes when either happens.
--
--   Roam.init()
--   Roam.open() / Roam.close() / Roam.isOpen(): boolean
local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Races = require(Shared.Config.Races)
local Tracks = require(Shared.Config.Tracks)
local ShopConfig = require(Shared.Config.Shop)
local Kit = require(script.Parent.Kit)
local State = require(script.Parent.Parent.State)

-- Soft dependency (as in Lobby): the button works even if the drive stack failed to load.
local driveOk, driveModule = pcall(require, script.Parent.Parent.Controllers.DriveController)
local DriveController: any = if driveOk then driveModule else nil

local Roam = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_NAME = "Roam" -- shared LocalPlayer attribute "OpenPanel": one panel open at a time
local TOPBAR_NAME = "ROAM"
local TOPBAR_ICON = "Car"
local TOPBAR_ORDER = 10.5 -- right after PADDOCK (10), before HQ (11)
local BACK_ACTION = "RoamPickerBack"
local ROAM_COLOR = Color3.fromRGB(16, 186, 206) -- bright sea teal: the island button and header

-- Layout in design px; one UIScale fits the window to the screen. Kept in a table: a Luau
-- function (this chunk included) has 200 registers.
local L = {
	W = 560,
	HEAD = 56, -- Kit.window header ...
	HEAD_EDGE = 3, -- ... and the outline under it
	PAD = 14, -- Kit.window's body padding
	INFO_H = 28,
	SUB_Y = 30,
	SUB_H = 22,
	LIST_Y = 62, -- inside the body
	CARD_H = 72,
	CARD_GAP = 8,
	INSET = 6, -- room inside the scroller for a card's outline
	BAR = 6, -- scroll bar
	ROWS = 4, -- cards shown before the list scrolls
	EMPTY_H = 72,
	FOOT_GAP = 10,
	FOOT_H = 24,
	TAG_W = 124,
	TAG_H = 34,
	SPEED_W = 120,
	SMALLEST_TEXT = 16, -- every label here is 16 px or more, so the floor scale is 0.875
	MARGIN = 12, -- screen px kept clear round the window
	TOP_FALLBACK = 64, -- the Roblox topbar strip when GuiService.TopbarInset is unknown
	SNAP = 0.08, -- fit scales this close to a whole number draw at it
	DISPLAY_ORDER = 7, -- above the HUD and TopBar (6), below Notify (8)
	SHADE_ORDER = 1, -- the world dim sits under every HUD layer
	SHADE_ALPHA = 0.5,
	TICK = 0.25,
	OPEN_SPEED = 5, -- studs/s: in a car the picker opens below this
	CLOSE_SPEED = 12, -- studs/s: an open picker closes once the car passes this
	REPLY_TIMEOUT = 14, -- RoamVehicle streams the gate plaza in before it builds the car (up to 6 s)
	REMOTE_WAIT = 4, -- seconds to wait for the RoamVehicle remote to replicate
	NOTE_SHOW = 4,
}

local POP_IN = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FADE = TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

-- An entrant's screen belongs to the race from the grid to the end of the results.
local RACE_LOCKED: { [string]: boolean } = {
	[Races.States.Grid] = true,
	[Races.States.Lights] = true,
	[Races.States.Racing] = true,
	[Races.States.Finishing] = true,
	[Races.States.Results] = true,
}

-- Vehicles.class in full words (no abbreviations on screen).
local CLASS_NAME: { [string]: string } = {
	Bicycle = "BICYCLE",
	Kart = "KART",
	Formula = "FORMULA",
	GP = "GRAND PRIX",
	Hyper = "HYPERCAR",
	Aero = "FLYING CAR",
}

------------------------------------------------------------------------------------------------
-- Types and state

type Look = "None" | "Driving" | "Last" | "Flies" | "Locked" | "Busy" | "Robux"

type Card = {
	root: TextButton,
	stroke: UIStroke,
	name: TextLabel,
	class: TextLabel,
	speedCaption: TextLabel,
	speed: TextLabel,
	tag: Frame,
	tagText: TextLabel,
	id: string?,
	pass: string?,
	price: number?,
	locked: number?, -- the track tier the car needs, when the player's is smaller
	look: Look,
	hover: boolean,
	shining: boolean,
}

type Ui = {
	gui: ScreenGui,
	origin: Frame,
	shade: Frame,
	holder: Frame,
	fitScale: UIScale,
	popScale: UIScale,
	window: Kit.Window,
	info: TextLabel,
	sub: TextLabel,
	list: ScrollingFrame,
	empty: TextLabel,
	note: TextLabel,
	cards: { Card },
}

type Note = { text: string, color: Color3, untilAt: number }

local ui: Ui? = nil
local shown = false
local popToken = 0
local busy: string? = nil -- the car whose RoamVehicle is in flight
local note: Note? = nil
local lastDriven: string? = nil -- the car the player last sat in this session
local renderKey = ""
local cardCount = -1 -- cards at the last fit
local topBar: any = nil
local opened = false -- the picker was opened this session (clears the "!" badge)

------------------------------------------------------------------------------------------------
-- Small helpers

local function num(v: any): number?
	return if type(v) == "number" and v == v then v else nil
end

local function even(n: number): number
	local r = math.ceil(n)
	return if r % 2 == 0 then r else r + 1
end

local function setText(l: TextLabel, text: string)
	if l.Text ~= text then
		l.Text = text
	end
end

local function kmh(vmax: number): number
	return math.floor(vmax * Vehicles.DISPLAY_SPEED_SCALE + 0.5)
end

local function trackName(tier: number): string
	local t = Tracks.byTier(tier)
	return if t then t.name else "a bigger circuit"
end

local function trackTier(): number
	local d = State.get("derived")
	local tier = if type(d) == "table" then num(d.trackTier) else nil
	return if tier then math.floor(tier) else 0
end

-- The island's config, required on first use so a missing island never breaks the HUD.
local islandConfig: any = nil
local islandTried = false
local function island(): any
	if not islandTried then
		islandTried = true
		local config = Shared:FindFirstChild("Config")
		local mod = config and config:FindFirstChild("Island")
		if mod and mod:IsA("ModuleScript") then
			local ok, res = pcall((require :: any), mod)
			if ok and type(res) == "table" then
				islandConfig = res
			end
		end
	end
	return islandConfig
end

local function islandReady(): boolean
	return workspace:GetAttribute("IslandReady") == true
end

local function islandPercent(): number
	local p = num(workspace:GetAttribute("IslandProgress")) or 0
	return math.floor(math.clamp(p, 0, 1) * 100)
end

-- Why free roam is shut: Config/Island's RoamText, the one place for the server's refusals too.
-- Without the island's config the server has no island either, and refuses free roam as closed.
local NO_ISLAND_TEXT = "Free roam is closed on this server."
local function roamText(key: string): string
	local cfg = island()
	local t = if cfg and type(cfg.RoamText) == "table" then cfg.RoamText[key] else nil
	return if type(t) == "string" then t else NO_ISLAND_TEXT
end

local function formingText(): string
	local t = roamText("forming")
	return if t == NO_ISLAND_TEXT then t else t:format(islandPercent())
end

-- The server gave up building the island (IslandBuild sets IslandError and never IslandReady):
-- free roam stays closed on this server. An IslandError beside IslandReady only names an optional
-- part that is missing (the bridges or the landmarks); free roam is open then.
local function islandClosed(): boolean
	local err = workspace:GetAttribute("IslandError")
	return not islandReady() and type(err) == "string" and err ~= ""
end

local CLOSED_LABEL = "CLOSED"

local function raceLocked(): boolean
	local id = workspace:GetAttribute("RaceId")
	local s = workspace:GetAttribute("RaceState")
	return id ~= nil and player:GetAttribute("RaceEntered") == id and type(s) == "string" and RACE_LOCKED[s] == true
end

local function driving(): boolean
	local dc = DriveController
	if not dc then
		return false
	end
	local ok, on = pcall(dc.active)
	return ok and on == true
end

local function carSpeed(): number
	local dc = DriveController
	if not dc or not driving() then
		return 0
	end
	local ok, tel = pcall(dc.telemetry)
	if ok and type(tel) == "table" then
		local s = num(tel.speed)
		if s then
			return math.abs(s)
		end
	end
	return 0
end

local function drivingId(): string?
	if not driving() then
		return nil
	end
	local id = player:GetAttribute("Vehicle")
	return if type(id) == "string" then id else nil
end

-- The gate the player's Roam cars start from: their plot's own side, else West Gate first.
local function gateName(): string
	local cfg = island()
	local gates = if cfg and type(cfg.Gates) == "table" then cfg.Gates else nil
	if not gates or #gates == 0 then
		return "the gate plaza"
	end
	local idx = player:GetAttribute("PlotIndex")
	if type(idx) == "number" then
		for _, gate in gates do
			if type(gate.plots) == "table" and table.find(gate.plots, idx) then
				return gate.name
			end
		end
	end
	return gates[1].name
end

local function islandName(): string
	local cfg = island()
	return if cfg and type(cfg.NAME) == "string" then cfg.NAME else "the island"
end

-- Notify, required on first use so a missing or broken module never breaks the button.
local notifyApi: any = nil
local function notify(text: string, kind: string)
	if notifyApi == nil then
		notifyApi = false
		local mod = script.Parent:FindFirstChild("Notify")
		if mod and mod:IsA("ModuleScript") then
			local ok, api = pcall((require :: any), mod)
			if ok and type(api) == "table" then
				notifyApi = api
			end
		end
	end
	local api = notifyApi
	if api and type(api.show) == "function" then
		pcall(api.show, text, kind)
	end
end

local function topBarCall(method: string, value: any)
	local tb = topBar
	local fn = if tb then tb[method] else nil
	if type(fn) == "function" then
		local ok, err = pcall(fn, TOPBAR_NAME, value)
		if not ok then
			warn(("[Roam] TopBar.%s failed: %s"):format(method, tostring(err)))
		end
	end
end

------------------------------------------------------------------------------------------------
-- Robux cars (Config/Shop keys through the Shop module; no ids here)

local Robux = {}
do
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
		return if pass then pass.price else nil
	end

	-- The Shop's purchase prompt, else the shop on its passes tab. False when neither was there.
	function Robux.prompt(key: string): boolean
		local api = shop()
		if not api then
			return false
		end
		if type(api.prompt) == "function" and pcall(api.prompt, key) then
			return true
		end
		if type(api.open) == "function" then
			return (pcall(api.open, "Passes"))
		end
		return false
	end
end

------------------------------------------------------------------------------------------------
-- The car list

type Entry = { v: Vehicles.Vehicle, robux: boolean, locked: number? }

-- Owned cars (bought on the ladder, or Robux passes), the one driving now or last driven first,
-- then the ones the track allows, then by top speed; then the Robux cars not owned yet.
local function entries(): ({ Entry }, number)
	local owned: { Entry } = {}
	local seen: { [string]: boolean } = {}
	local tier = trackTier()
	local function consider(id: any)
		local v = if type(id) == "string" then Vehicles.ById[id] else nil
		if v and not seen[v.id] then
			seen[v.id] = true
			table.insert(owned, { v = v, robux = false, locked = if v.minTrackTier > tier then v.minTrackTier else nil })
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
	local first = drivingId() or lastDriven
	table.sort(owned, function(a: Entry, b: Entry): boolean
		local fa, fb = a.v.id == first, b.v.id == first
		if fa ~= fb then
			return fa
		end
		local la, lb = a.locked ~= nil, b.locked ~= nil
		if la ~= lb then
			return lb
		end
		if a.v.vmax ~= b.v.vmax then
			return a.v.vmax > b.v.vmax
		end
		return a.v.order > b.v.order
	end)
	local list: { Entry } = table.clone(owned)
	local extras: { Entry } = {}
	for _, v in Vehicles.List do
		if v.pass and not seen[v.id] then
			table.insert(extras, { v = v, robux = true, locked = nil })
		end
	end
	table.sort(extras, function(a: Entry, b: Entry): boolean
		return a.v.vmax > b.v.vmax
	end)
	for _, e in extras do
		table.insert(list, e)
	end
	return list, #owned
end

------------------------------------------------------------------------------------------------
-- Building

local onCard: (Card) -> ()

local function paintCard(c: Card)
	local look = c.look
	local locked = look == "Locked"
	local robux = look == "Robux"
	c.root.BackgroundColor3 = if locked then C.PanelDark elseif c.hover then C.PanelDark else C.PanelLight
	c.stroke.Color = if look == "Driving" then C.Green elseif look == "Last" then C.Yellow elseif robux then C.Robux else C.Outline
	c.name.TextColor3 = if locked then C.SubText else C.Text
	c.tag.Visible = look ~= "None"
	local fill, ink, text = C.PanelLight, C.Text, ""
	if look == "Driving" then
		fill, ink, text = C.Green, C.Ink, "DRIVING"
	elseif look == "Last" then
		fill, ink, text = C.Yellow, C.Ink, "LAST DRIVEN"
	elseif look == "Flies" then
		fill, ink, text = ROAM_COLOR, C.Ink, "FLIES"
	elseif locked then
		fill, ink, text = C.Disabled, C.Text, "LOCKED"
	elseif look == "Busy" then
		fill, ink, text = C.PanelLight, C.Text, "..."
	elseif robux then
		fill, ink, text = C.Robux, C.Text, Kit.robuxRich(c.price)
	end
	c.tag.BackgroundColor3 = fill
	c.tagText.TextColor3 = ink
	setText(c.tagText, text)
	-- the Robux price shines (attention restarts its phase, so only on a change)
	if robux ~= c.shining then
		c.shining = robux
		if robux then
			Kit.attention(c.tag, "shine", { Delay = 0.4 })
		else
			Kit.stopAttention(c.tag, "shine")
		end
	end
end

local function label(parent: Instance, name: string, text: string, font: Font, size: number, color: Color3, align: Enum.TextXAlignment?): TextLabel
	return Kit.text({
		Name = name,
		Text = text,
		Font = font,
		TextSize = size,
		Color = color,
		XAlign = align or Enum.TextXAlignment.Left,
		Outline = true, -- the Kit strokes light text at 18 px and up only
		ZIndex = 4,
		Parent = parent,
	})
end

-- One car: the whole card is the button. Its text hangs off the card's vertical centre.
local function makeCard(u: Ui, index: number): Card
	local root = Instance.new("TextButton")
	root.Name = "Car" .. index
	root.Text = ""
	root.AutoButtonColor = false
	root.BackgroundColor3 = C.PanelLight
	root.BorderSizePixel = 0
	root.Size = UDim2.new(1, 0, 0, L.CARD_H)
	root.LayoutOrder = index
	root.ZIndex = 3
	root.Selectable = true
	Kit.corner(root, 12)
	local stroke = Kit.stroke(root, C.Outline, 3, 0)
	stroke.Name = "Edge"
	local right = L.TAG_W + 12 + 12 + L.SPEED_W + 12 -- tag, gaps and the speed column
	local name = label(root, "Name", "", Kit.Fonts.Title, 22, C.Text)
	name.Position = UDim2.new(0, 16, 0.5, -28)
	name.Size = UDim2.new(1, -(16 + right), 0, 30)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local class = label(root, "Class", "", Kit.Fonts.Body, 16, C.SubText)
	class.Position = UDim2.new(0, 16, 0.5, 4)
	class.Size = UDim2.new(1, -(16 + right), 0, 22)
	class.TextTruncate = Enum.TextTruncate.AtEnd
	local speedCaption = label(root, "SpeedCaption", "TOP SPEED", Kit.Fonts.Body, 16, C.SubText, Enum.TextXAlignment.Right)
	speedCaption.AnchorPoint = Vector2.new(1, 0)
	speedCaption.Position = UDim2.new(1, -(L.TAG_W + 24), 0.5, -26)
	speedCaption.Size = UDim2.fromOffset(L.SPEED_W, 22)
	local speed = label(root, "Speed", "", Kit.Fonts.Number, 20, C.Text, Enum.TextXAlignment.Right)
	speed.AnchorPoint = Vector2.new(1, 0)
	speed.Position = UDim2.new(1, -(L.TAG_W + 24), 0.5, -4)
	speed.Size = UDim2.fromOffset(L.SPEED_W, 28)
	local tag = Instance.new("Frame")
	tag.Name = "Tag"
	tag.AnchorPoint = Vector2.new(1, 0.5)
	tag.Position = UDim2.new(1, -12, 0.5, 0)
	tag.Size = UDim2.fromOffset(L.TAG_W, L.TAG_H)
	tag.BorderSizePixel = 0
	tag.ZIndex = 4
	tag.Visible = false
	Kit.corner(tag, 8)
	Kit.stroke(tag, C.Outline, 2, 0).Name = "Edge"
	tag.Parent = root
	local tagText = Kit.text({
		Name = "Text",
		Text = "",
		Font = Kit.Fonts.Title,
		TextSize = 16,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		RichText = true, -- a Robux price carries the glyph in BuilderSans
		ZIndex = 5,
		Parent = tag,
	})
	local c: Card = {
		root = root,
		stroke = stroke,
		name = name,
		class = class,
		speedCaption = speedCaption,
		speed = speed,
		tag = tag,
		tagText = tagText,
		id = nil,
		pass = nil,
		price = nil,
		locked = nil,
		look = "None",
		hover = false,
		shining = false,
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
		if c.id or c.pass then
			Kit.playClick()
			onCard(c)
		end
	end)
	root.Parent = u.list
	u.cards[index] = c
	return c
end

local close: () -> ()

local function build(): Ui
	local playerGui = player:WaitForChild("PlayerGui")

	-- World dim behind the window: its own ScreenGui under the HUD, a plain Frame (never takes
	-- input). It also holds the screen origin the fit measures the topbar inset from.
	local shadeGui = Instance.new("ScreenGui")
	shadeGui.Name = "RoamShade"
	shadeGui.ResetOnSpawn = false
	shadeGui.IgnoreGuiInset = true
	shadeGui.ScreenInsets = Enum.ScreenInsets.None
	shadeGui.DisplayOrder = L.SHADE_ORDER
	local origin = Instance.new("Frame")
	origin.Name = "Origin"
	origin.BackgroundTransparency = 1
	origin.Size = UDim2.fromOffset(0, 0)
	origin.Parent = shadeGui
	local shade = Instance.new("Frame")
	shade.Name = "Shade"
	shade.BackgroundColor3 = Color3.new(0, 0, 0)
	shade.BackgroundTransparency = 1
	shade.BorderSizePixel = 0
	shade.Size = UDim2.fromScale(1, 1)
	shade.Visible = false
	shade.Parent = shadeGui
	shadeGui.Parent = playerGui

	local gui = Instance.new("ScreenGui")
	gui.Name = "RoamPicker"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = L.DISPLAY_ORDER

	-- top-left anchored on a whole pixel (the fit floors it); the body inside pops from its centre
	local holder = Instance.new("Frame")
	holder.Name = "Holder"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(L.W, 400)
	holder.Visible = false
	holder.Parent = gui
	local fitScale = Instance.new("UIScale")
	fitScale.Name = "FitScale"
	fitScale.Parent = holder
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.BackgroundTransparency = 1
	body.AnchorPoint = Vector2.new(0.5, 0.5)
	body.Position = UDim2.fromScale(0.5, 0.5)
	body.Size = UDim2.fromScale(1, 1)
	body.Parent = holder
	local popScale = Instance.new("UIScale")
	popScale.Name = "PopScale"
	popScale.Parent = body

	local window = Kit.window({
		Name = "Window",
		Size = UDim2.fromScale(1, 1),
		Accent = ROAM_COLOR,
		Title = "FREE ROAM",
		HeaderHeight = L.HEAD,
		ZIndex = 2,
		OnClose = function()
			close()
		end,
		Parent = body,
	})
	window.root.Active = true -- clicks on the window never reach the world behind it
	local content = window.body

	local info = label(content, "Info", "", Kit.Fonts.Title, 20, C.Text)
	info.Size = UDim2.new(1, 0, 0, L.INFO_H)
	info.TextTruncate = Enum.TextTruncate.AtEnd
	local sub = label(content, "Sub", "", Kit.Fonts.Body, 16, C.SubText)
	sub.Position = UDim2.fromOffset(0, L.SUB_Y)
	sub.Size = UDim2.new(1, 0, 0, L.SUB_H)
	sub.TextTruncate = Enum.TextTruncate.AtEnd

	local list = Instance.new("ScrollingFrame")
	list.Name = "Cars"
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.Position = UDim2.fromOffset(-L.INSET, L.LIST_Y)
	list.Size = UDim2.new(1, 2 * L.INSET, 0, 200)
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.ScrollBarThickness = L.BAR
	list.ScrollBarImageColor3 = C.White
	list.ScrollBarImageTransparency = 0.3
	list.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	list.Selectable = false
	list.ZIndex = 3
	list.Parent = content
	Kit.list(list, L.CARD_GAP)
	Kit.padding(list, L.INSET)

	local empty = label(content, "Empty", "No car yet. Buy one on its pad in your paddock.", Kit.Fonts.Body, 18, C.Text, Enum.TextXAlignment.Center)
	empty.Position = UDim2.fromOffset(0, L.LIST_Y)
	empty.Size = UDim2.new(1, 0, 0, L.EMPTY_H)
	empty.TextWrapped = true
	empty.Visible = false

	local noteLabel = label(content, "Note", "", Kit.Fonts.Body, 16, C.SubText)
	noteLabel.Size = UDim2.new(1, 0, 0, L.FOOT_H)
	noteLabel.TextTruncate = Enum.TextTruncate.AtEnd

	gui.Parent = playerGui
	Kit.crisp(window.root, true)
	return {
		gui = gui,
		origin = origin,
		shade = shade,
		holder = holder,
		fitScale = fitScale,
		popScale = popScale,
		window = window,
		info = info,
		sub = sub,
		list = list,
		empty = empty,
		note = noteLabel,
		cards = {},
	}
end

------------------------------------------------------------------------------------------------
-- Fit: one UIScale, whole-pixel placement, the smallest text never under 14 px

-- Bottom of the Roblox topbar strip (where TopBar lives), in gui-local px.
local function topReserve(u: Ui): number
	local ok, inset = pcall(function(): any
		return (GuiService :: any).TopbarInset
	end)
	local bottom = if ok and typeof(inset) == "Rect" and inset.Height > 0 then inset.Max.Y + 4 else L.TOP_FALLBACK
	return bottom + u.origin.AbsolutePosition.Y - u.gui.AbsolutePosition.Y
end

local function listHeight(n: number, rows: number): number
	return if n == 0 then L.EMPTY_H else rows * (L.CARD_H + L.CARD_GAP) - L.CARD_GAP + 2 * L.INSET
end

local function windowHeight(n: number, rows: number): number
	return even(L.HEAD + L.HEAD_EDGE + L.PAD + L.LIST_Y + listHeight(n, rows) + L.FOOT_GAP + L.FOOT_H + L.PAD)
end

local function fit()
	local u = ui
	if not u then
		return
	end
	local camera = workspace.CurrentCamera
	local vp = if camera then camera.ViewportSize else Vector2.new(1280, 720)
	local area = u.gui.AbsoluteSize
	if area.X < 50 or area.Y < 50 then
		area = vp
	end
	local top = math.max(L.MARGIN, topReserve(u))
	local room = math.max(60, area.Y - top - L.MARGIN)
	local width = math.max(60, area.X - 2 * L.MARGIN)
	local n = math.max(0, cardCount)
	local floor = Kit.safeScale(0, L.SMALLEST_TEXT)
	local base = Kit.hudScale(vp)
	local rows = math.clamp(n, 1, L.ROWS)
	local function scaleFor(r: number): number
		return math.min(base, width / L.W, room / windowHeight(n, r))
	end
	local s = scaleFor(rows)
	while s < floor and rows > 1 do
		rows -= 1 -- a short screen shows fewer cards (the list scrolls) before the text shrinks
		s = scaleFor(rows)
	end
	s = math.max(s, floor)
	local whole = math.round(s)
	if whole >= 1 and whole ~= s and math.abs(s - whole) < L.SNAP and whole * L.W <= width and whole * windowHeight(n, rows) <= room then
		s = whole
	end
	local h = windowHeight(n, rows)
	u.fitScale.Scale = s
	u.holder.Size = UDim2.fromOffset(L.W, h)
	u.holder.Position = UDim2.fromOffset(math.floor((area.X - L.W * s) / 2), math.floor(top + math.max(0, (room - h * s) / 2)))
	local listH = listHeight(n, rows)
	u.list.Size = UDim2.new(1, 2 * L.INSET, 0, listH)
	u.note.Position = UDim2.fromOffset(0, L.LIST_Y + listH + L.FOOT_GAP)
end

------------------------------------------------------------------------------------------------
-- Render

local function setNote(text: string, color: Color3)
	note = { text = text, color = color, untilAt = os.clock() + L.NOTE_SHOW }
end

local function render()
	local u = ui
	if not u then
		return
	end
	local list, ownedCount = entries()
	local driveId = drivingId()
	local tier = trackTier()
	local current = note
	if current and os.clock() >= current.untilAt then
		note = nil
		current = nil
	end
	local noteText = if current then current.text
		elseif busy then "Getting your car ready..."
		elseif ownedCount == 0 then "No car yet. Buy one on its pad in your paddock."
		else "Pick a car to drive it out to the island."
	local noteColor = if current then current.color else C.SubText
	local ids: { string } = {}
	local prices: { number? } = {}
	for i, e in list do
		local price = if e.robux then Robux.price(e.v.pass or "") else nil
		prices[i] = price
		table.insert(ids, ("%s:%s:%s"):format(e.v.id, tostring(e.locked), tostring(price)))
	end
	local key = table.concat(ids, ",") .. "|" .. tostring(driveId) .. "|" .. tostring(lastDriven) .. "|" .. tostring(busy)
		.. "|" .. noteText .. "|" .. tostring(tier) .. "|" .. gateName() .. "|" .. tostring(noteColor)
	if key == renderKey then
		return
	end
	renderKey = key
	setText(u.info, ("Drive anywhere on %s."):format(islandName()))
	setText(u.sub, ("Your car starts at %s. PADDOCK brings you home."):format(gateName()))
	setText(u.note, noteText)
	u.note.TextColor3 = noteColor
	local made = false
	for i, e in list do
		local c = u.cards[i]
		if not c then
			c = makeCard(u, i)
			made = true
		end
		local v = e.v
		c.id = if e.robux then nil else v.id
		c.pass = if e.robux then v.pass else nil
		c.price = prices[i]
		c.locked = e.locked
		c.root.Visible = true
		setText(c.name, v.name)
		local className = CLASS_NAME[v.class] or string.upper(v.class)
		setText(c.class, if e.locked then "Needs the " .. trackName(e.locked) else className)
		setText(c.speed, kmh(v.vmax) .. " km/h")
		local look: Look = "None"
		if busy ~= nil and busy == v.id then
			look = "Busy"
		elseif e.robux then
			look = "Robux"
		elseif e.locked then
			look = "Locked"
		elseif driveId == v.id then
			look = "Driving"
		elseif lastDriven == v.id and driveId == nil then
			look = "Last"
		elseif v.flying then
			look = "Flies"
		end
		c.look = look
		paintCard(c)
	end
	for i = #list + 1, #u.cards do
		local c = u.cards[i]
		c.root.Visible = false
		c.id = nil
		c.pass = nil
	end
	u.list.Visible = #list > 0
	u.empty.Visible = #list == 0
	if made or #list ~= cardCount then
		cardCount = #list
		if made then
			Kit.crisp(u.list, true)
		end
		fit()
	end
end

------------------------------------------------------------------------------------------------
-- The server

-- RoamVehicle, waited for briefly: Net.func waits with no timeout, and a server without free roam
-- would hang the call for good.
local function roamRemote(): RemoteFunction?
	local folder = ReplicatedStorage:FindFirstChild("NetRemotes") or ReplicatedStorage:WaitForChild("NetRemotes", L.REMOTE_WAIT)
	if not folder then
		return nil
	end
	local r = folder:FindFirstChild("RoamVehicle") or folder:WaitForChild("RoamVehicle", L.REMOTE_WAIT)
	return if r and r:IsA("RemoteFunction") then r else nil
end

-- Invokes RoamVehicle off-thread and calls done(ok, msg) exactly once.
local function requestRoam(id: string, done: (boolean, string?) -> ())
	local finished = false
	task.spawn(function()
		local remote = roamRemote()
		if not remote then
			if not finished then
				finished = true
				done(false, "Free roam is not open on this server yet.")
			end
			return
		end
		local okCall, a, b = pcall(function()
			return (remote :: RemoteFunction):InvokeServer(id)
		end)
		if finished then
			return
		end
		finished = true
		if not okCall then
			done(false, "Couldn't reach the server. Try again.")
			return
		end
		done(a == true, if type(b) == "string" and #b > 0 then string.sub(b, 1, 140) else nil)
	end)
	task.delay(L.REPLY_TIMEOUT, function()
		if not finished then
			finished = true
			done(false, "No reply from the server. Try again in a moment.")
		end
	end)
end

------------------------------------------------------------------------------------------------
-- Show / hide

local function bindBack(on: boolean)
	if on then
		-- above DriveInput (High + 100), as the shop and the paddock screen do
		ContextActionService:BindActionAtPriority(BACK_ACTION, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				close()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(BACK_ACTION)
	end
end

local function selectDefault(u: Ui)
	if not UserInputService.GamepadEnabled then
		return
	end
	for _, c in u.cards do
		if c.root.Visible then
			GuiService.SelectedObject = c.root
			return
		end
	end
	GuiService.SelectedObject = u.window.close
end

-- Why the picker can't open now, or nil.
local function blocked(): string?
	if islandClosed() then
		return roamText("closed")
	end
	if not islandReady() then
		return formingText()
	end
	if raceLocked() then
		return "Free roam opens again after the race."
	end
	if driving() and carSpeed() >= L.OPEN_SPEED then
		return "Slow down to pick a roam car."
	end
	return nil
end

local function setShown(on: boolean)
	if on == shown then
		return
	end
	local u = ui
	if not u then
		if not on then
			return
		end
		u = build()
		ui = u
	end
	local built = u :: Ui
	shown = on
	popToken += 1
	local token = popToken
	if on then
		renderKey = ""
		render()
		fit()
		if player:GetAttribute("OpenPanel") ~= PANEL_NAME then
			player:SetAttribute("OpenPanel", PANEL_NAME) -- other panels close themselves
		end
		built.popScale.Scale = 0.86
		built.holder.Visible = true
		Kit.tween(built.popScale, POP_IN, { Scale = 1 })
		built.shade.Visible = true
		Kit.tween(built.shade, FADE, { BackgroundTransparency = L.SHADE_ALPHA })
		bindBack(true)
		selectDefault(built)
		if not opened then
			opened = true
			topBarCall("setBadge", false)
		end
		-- while open: close for a race or a car at speed, expire the note
		task.spawn(function()
			while shown and popToken == token do
				if raceLocked() or (driving() and carSpeed() > L.CLOSE_SPEED) then
					close()
					return
				end
				render()
				task.wait(L.TICK)
			end
		end)
	else
		if player:GetAttribute("OpenPanel") == PANEL_NAME then
			player:SetAttribute("OpenPanel", nil)
		end
		bindBack(false)
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(built.gui) then
			GuiService.SelectedObject = nil
		end
		Kit.tween(built.shade, FADE, { BackgroundTransparency = 1 }).Completed:Once(function()
			if popToken == token then
				built.shade.Visible = false
			end
		end)
		Kit.tween(built.popScale, POP_OUT, { Scale = 0.86 }).Completed:Once(function()
			if popToken == token then
				built.holder.Visible = false
				built.popScale.Scale = 1
			end
		end)
	end
	topBarCall("setActive", on)
end

close = function()
	setShown(false)
end

onCard = function(c: Card)
	local pass = c.pass
	if pass then
		if not Robux.prompt(pass) then
			setNote("The shop is not available right now.", C.Yellow)
			render()
		end
		return
	end
	local id = c.id
	if not id or busy then
		return
	end
	local v = Vehicles.ById[id]
	if c.locked and v then
		setNote(("The %s needs the %s on your plot."):format(v.name, trackName(c.locked)), C.Yellow)
		render()
		return
	end
	local why = blocked()
	if why then
		setNote(why, C.Yellow)
		render()
		return
	end
	busy = id
	note = nil
	render()
	requestRoam(id, function(ok: boolean, msg: string?)
		busy = nil
		if ok then
			close()
			notify(msg or "Free roam: drive anywhere. PADDOCK brings you home.", "Good")
		else
			setNote(msg or "Couldn't start free roam. Try again.", C.Yellow)
			render()
		end
	end)
end

------------------------------------------------------------------------------------------------
-- The side button

local function refreshButton()
	if islandReady() then
		topBarCall("setLabel", TOPBAR_NAME)
		topBarCall("setBadge", not opened)
	elseif islandClosed() then
		topBarCall("setLabel", CLOSED_LABEL)
		topBarCall("setBadge", false)
	else
		topBarCall("setLabel", ("%d %%"):format(islandPercent()))
		topBarCall("setBadge", false)
	end
end

local function onButton()
	if shown then
		close()
		return
	end
	local why = blocked()
	if why then
		notify(why, "Info")
		return
	end
	setShown(true)
end

local function registerTopBar()
	local mod = script.Parent:WaitForChild("TopBar", 30)
	if not mod or not mod:IsA("ModuleScript") then
		warn("[Roam] TopBar module not found; no ROAM button")
		return
	end
	local okRequire, api = pcall((require :: any), mod)
	if not okRequire or type(api) ~= "table" or type(api.registerButton) ~= "function" then
		warn("[Roam] TopBar.registerButton is not available: " .. tostring(api))
		return
	end
	if type(api.ORDER) == "table" and api.ORDER[TOPBAR_NAME] == nil then
		api.ORDER[TOPBAR_NAME] = TOPBAR_ORDER
	end
	local ok, button = pcall(api.registerButton, TOPBAR_NAME, TOPBAR_ICON, onButton)
	if not ok then
		warn("[Roam] TopBar.registerButton failed: " .. tostring(button))
		return
	end
	topBar = api
	if typeof(button) == "Instance" and button:IsA("TextButton") then
		-- the island's own colour, so ROAM stands apart from PADDOCK's blue
		button.BackgroundColor3 = ROAM_COLOR
		button:SetAttribute("BaseColor", ROAM_COLOR)
	end
	refreshButton()
	topBarCall("setActive", shown)
end

------------------------------------------------------------------------------------------------
-- Public API

local started = false

function Roam.init()
	if started then
		return
	end
	started = true
	task.spawn(registerTopBar)

	workspace:GetAttributeChangedSignal("IslandReady"):Connect(refreshButton)
	workspace:GetAttributeChangedSignal("IslandProgress"):Connect(refreshButton)
	workspace:GetAttributeChangedSignal("IslandError"):Connect(refreshButton)
	player:GetAttributeChangedSignal("OpenPanel"):Connect(function()
		local open = player:GetAttribute("OpenPanel")
		if shown and open ~= PANEL_NAME then
			close() -- another panel took the screen
		end
	end)
	local function onVehicle()
		local id = player:GetAttribute("Vehicle")
		if type(id) == "string" then
			lastDriven = id
		end
		if shown then
			render()
		end
	end
	onVehicle()
	player:GetAttributeChangedSignal("Vehicle"):Connect(onVehicle)
	player:GetAttributeChangedSignal("PlotIndex"):Connect(function()
		if shown then
			render()
		end
	end)
	for _, key in { "derived", "passes" } do
		State.watch(key, function()
			if shown then
				render()
			end
		end)
	end
	local camera = workspace.CurrentCamera
	if camera then
		camera:GetPropertyChangedSignal("ViewportSize"):Connect(function()
			if shown then
				fit()
			end
		end)
	end
end

function Roam.open()
	if not shown and blocked() == nil then
		setShown(true)
	end
end

function Roam.close()
	setShown(false)
end

function Roam.isOpen(): boolean
	return shown
end

return Roam
