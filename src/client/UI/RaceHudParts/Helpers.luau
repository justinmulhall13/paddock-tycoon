--!strict
-- The race HUD's helpers (split out of UI/RaceHud, which requires it, as does the car picker):
-- reading untrusted State and workspace values, the team trim, clock text, the race state, the
-- circuit path, owned cars, the show / hide pop and the Robux shortcuts.
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local ShopConfig = require(Shared.Config.Shop)
local Teams = require(Shared.Config.Teams)
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local TrackPath = require(Shared.Track.TrackPath)
local Kit = require(script.Parent.Parent.Kit)
local State = require(script.Parent.Parent.Parent.State)
local player = Players.LocalPlayer
local C = Kit.Colors
local Layout = require(script.Parent.Layout)
local POP_IN = Layout.POP_IN
local POP_OUT = Layout.POP_OUT

local Helpers = {}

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
			local mod = script.Parent.Parent:FindFirstChild("Shop") -- (UI/Shop, beside UI/RaceHud)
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

Helpers.num = num
Helpers.str = str
Helpers.Trim = Trim
Helpers.myTeamColor = myTeamColor
Helpers.clockText = clockText
Helpers.liveTime = liveTime
Helpers.sectorTime = sectorTime
Helpers.setText = setText
Helpers.serverNow = serverNow
Helpers.raceState = raceState
Helpers.eventOf = eventOf
Helpers.entered = entered
Helpers.isRacing = isRacing
Helpers.circuitPath = circuitPath
Helpers.ownedGround = ownedGround
Helpers.kmh = kmh
Helpers.shownState = shownState
Helpers.setShown = setShown
Helpers.Robux = Robux

return Helpers
