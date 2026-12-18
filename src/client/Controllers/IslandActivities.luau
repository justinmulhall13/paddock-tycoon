--!strict
-- Island activities, client side (DESIGN.md "Island activities"): the Golden Wrenches you have not
-- found yet, the time trial gates, and the run clock. Everything here is local to this client (no
-- server parts): the server (Services/IslandActivities) does the timing, the checks and the pay.
--
--   * Wrenches: each one you have not found (State island.wrenches) is built within Pickup.show of
--     you as a small spinning gold wrench (3 parts); within Pickup.clientRadius of your character
--     the client asks IslandCollect, and the server checks your recent positions. A ground wrench
--     waits for the island shape (IslandShape.ready, IslandFX starts it).
--   * Gates: every trial's start gate within Gate.showStart (two posts, a banner and the trial's
--     name), and while a run is on, the next checkpoint and the finish (glowing, no collision).
--   * Run clock: a plate at the top centre (under the region banner, and under the waypoint guide
--     when UI/IslandMap shows one: the LocalPlayer attribute IslandGuideH) with the trial's name,
--     the clock from the server's start time and CHECKPOINT n OF m; the finish time or why a run
--     ended stays a few seconds. Hidden on a racer's screen (UI/RaceCalm).
--
--   IslandActivities.init()
--   IslandActivities.records() -> { [trialId] = { time, name } }   the island records (server)
--   IslandActivities.RecordsChanged                                RBXScriptSignal
--   IslandActivities.startOf(trialId) -> (x, y, z)?                a trial's start gate
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config.IslandPlay)
local Net = require(Shared.Net.Net)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Parent.UI.Kit)
local RaceCalm = require(script.Parent.Parent.UI.RaceCalm)
local State = require(script.Parent.Parent.State)

-- the island modules are loaded protected: an error there turns the activities off, nothing else
local Activities: any = nil
local IslandShape: any = nil
do
	local ok, err = pcall(function()
		Activities = require(Shared.Island.Activities) :: any
		IslandShape = require(Shared.Island.IslandShape) :: any
	end)
	if not ok then
		Activities, IslandShape = nil, nil
		warn("[IslandActivities] island modules failed to load: " .. tostring(err))
	end
end

local IslandActivities = {}

local player = Players.LocalPlayer
local C = Kit.Colors
local G = Config.Gate
local P = Config.Pickup

local GOLD = Color3.fromRGB(255, 196, 46)
local GOLD_DARK = Color3.fromRGB(196, 132, 20)
local GATE_START = Color3.fromRGB(255, 212, 46)
local GATE_NEXT = Color3.fromRGB(40, 230, 150)
local GATE_FINISH = Color3.fromRGB(255, 255, 255)
local SCAN = 0.25 -- seconds between nearby scans
local HUD_TOP = 150 -- design px: under the region banner (IslandFX: top 64, 78 tall)
local HUD_W, HUD_H = 300, 92
local HOLD_RESULT = 5 -- seconds the finish time or the void reason stays

local recordsChanged = Instance.new("BindableEvent")
IslandActivities.RecordsChanged = recordsChanged.Event

local records: { [string]: { time: number, name: string } } = {}
local folder: Folder? = nil

type Built = { model: Model, spin: BasePart?, base: CFrame? }
local wrenchModels: { [string]: Built } = {}
local asking: { [string]: number } = {} -- id -> os.clock of the last request
local startGates: { [string]: Model } = {}
local runGates: { Model } = {}

type Run = { trial: string, name: string, t0: number, gate: number, gates: number } -- gate: checkpoints passed
local run: Run? = nil
local resultUntil = 0

type Hud = { gui: ScreenGui, holder: Frame, scale: UIScale, name: TextLabel, clock: TextLabel, info: TextLabel }
local hud: Hud? = nil

------------------------------------------------------------------------------------------------
-- Helpers

local function root(): BasePart?
	local char = player.Character
	local r = char and char:FindFirstChild("HumanoidRootPart")
	return if r and r:IsA("BasePart") then r else nil
end

local function local_(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = "IslandActivitiesLocal"
	nf.Parent = workspace
	folder = nf
	return nf
end

local function part(parent: Instance, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material, shape: Enum.PartType?): Part
	local p = Instance.new("Part")
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	if shape then
		p.Shape = shape
	end
	p.Parent = parent
	return p
end

local function found(): { [string]: boolean }
	local isl = State.get("island")
	return if type(isl) == "table" and type(isl.wrenches) == "table" then isl.wrenches else {}
end

local function heightFn(): ((number, number) -> number)?
	local shape = IslandShape
	if shape and shape.ready() then
		return shape.height
	end
	return nil
end

------------------------------------------------------------------------------------------------
-- Wrenches

-- A wrench lying on its side, spinning about the vertical: a handle and an open head (two jaws).
local function buildWrench(id: string, at: Vector3): Built
	local m = Instance.new("Model")
	m.Name = "Wrench_" .. id
	local base = CFrame.new(at)
	local handle = part(m, Vector3.new(0.7, 0.7, 4.2), base, GOLD, Enum.Material.Neon)
	local jawA = part(m, Vector3.new(0.7, 0.7, 1.4), base * CFrame.new(0.75, 0, -2.4), GOLD_DARK, Enum.Material.Metal)
	local jawB = part(m, Vector3.new(0.7, 0.7, 1.4), base * CFrame.new(-0.75, 0, -2.4), GOLD_DARK, Enum.Material.Metal)
	-- the jaws are welded in place by being moved with the handle each frame (spin below)
	m.PrimaryPart = handle
	jawA.Name, jawB.Name = "JawA", "JawB"
	m.Parent = local_()
	return { model = m, spin = handle, base = base }
end

local function scanWrenches(pos: Vector3)
	local A = Activities
	if not A then
		return
	end
	local have = found()
	local h = heightFn()
	for _, spot in A.wrenches() do
		local built = wrenchModels[spot.id]
		if have[spot.id] then
			if built then
				built.model:Destroy()
				wrenchModels[spot.id] = nil
			end
		else
			local wx, wz = A.wrenchXZ(spot)
			local d = math.sqrt((wx - pos.X) ^ 2 + (wz - pos.Z) ^ 2)
			if d <= P.show and not built then
				local x, y, z = A.wrenchPos(spot, h)
				if x and y and z then
					wrenchModels[spot.id] = buildWrench(spot.id, Vector3.new(x, y, z))
				end
			elseif d > P.show + 60 and built then
				built.model:Destroy()
				wrenchModels[spot.id] = nil
			end
		end
	end
end

local function ask(id: string)
	local t = os.clock()
	if t - (asking[id] or -math.huge) < 1 then
		return
	end
	asking[id] = t
	task.spawn(function()
		local ok, good = pcall(function()
			return Net.func("IslandCollect"):InvokeServer(id)
		end)
		if ok and good == true then
			local built = wrenchModels[id]
			if built then
				built.model:Destroy()
				wrenchModels[id] = nil
			end
		end
	end)
end

local spinAngle = 0
local function spinWrenches(dt: number, pos: Vector3?)
	spinAngle = (spinAngle + dt * 2) % (math.pi * 2)
	local bob = math.sin(os.clock() * 2) * 0.4
	for id, b in wrenchModels do
		local base = b.base
		if base then
			local cf = base * CFrame.new(0, bob, 0) * CFrame.Angles(0, spinAngle, math.rad(30))
			b.model:PivotTo(cf)
			if pos and (base.Position - pos).Magnitude <= P.clientRadius then
				ask(id)
			end
		end
	end
end

------------------------------------------------------------------------------------------------
-- Gates

-- Two posts beside the road and a banner across the top, at gate g, in `color`.
local function buildGate(g: any, color: Color3, label: string?): Model
	local m = Instance.new("Model")
	m.Name = "TrialGate"
	local across = Vector3.new(-g.tz, 0, g.tx)
	local half = g.half + G.postPad
	local postH = G.postHeight + 2
	for _, side in { -1, 1 } do
		local foot = Vector3.new(g.x, g.y, g.z) + across * (half * side)
		part(m, Vector3.new(1.2, postH, 1.2), CFrame.lookAt(foot + Vector3.new(0, postH / 2 - 2, 0), foot + Vector3.new(0, postH / 2 - 2, 0) + Vector3.new(g.tx, 0, g.tz)), color, Enum.Material.Neon)
	end
	local top = Vector3.new(g.x, g.y + G.postHeight - 1, g.z)
	local beam = part(m, Vector3.new(half * 2 + 1.2, 2.4, 1.2), CFrame.lookAt(top, top + Vector3.new(g.tx, 0, g.tz)), color, Enum.Material.Neon)
	beam.Transparency = 0.15
	if label then
		local bb = Instance.new("BillboardGui")
		bb.Name = "Label"
		bb.Size = UDim2.fromOffset(240, 48)
		bb.StudsOffsetWorldSpace = Vector3.new(0, 5, 0)
		bb.MaxDistance = 400
		bb.LightInfluence = 0
		bb.Parent = beam
		Kit.text({
			Name = "Caption",
			Text = "TIME TRIAL",
			Font = Kit.Fonts.Title,
			TextSize = 16,
			Color = C.Yellow,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.new(1, 0, 0, 20),
			Outline = true,
			Parent = bb,
		})
		Kit.text({
			Name = "Name",
			Text = label,
			Font = Kit.Fonts.Title,
			TextSize = 20,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Position = UDim2.fromOffset(0, 20),
			Size = UDim2.new(1, 0, 0, 26),
			Outline = true,
			Parent = bb,
		})
	end
	m.Parent = local_()
	return m
end

local function scanStarts(pos: Vector3)
	local A = Activities
	if not A then
		return
	end
	for _, geo in A.trials() do
		local g = geo.gates[1]
		local d = math.sqrt((g.x - pos.X) ^ 2 + (g.z - pos.Z) ^ 2)
		local built = startGates[geo.trial.id]
		if d <= G.showStart and not built then
			startGates[geo.trial.id] = buildGate(g, GATE_START, geo.trial.name)
		elseif d > G.showStart + 100 and built then
			built:Destroy()
			startGates[geo.trial.id] = nil
		end
	end
end

local function clearRunGates()
	for _, m in runGates do
		m:Destroy()
	end
	table.clear(runGates)
end

local function showRunGates()
	clearRunGates()
	local r = run
	local A = Activities
	if not r or not A then
		return
	end
	local geo = A.trial(r.trial)
	if not geo then
		return
	end
	local nextIndex = r.gate + 2 -- gates[1] is the start; r.gate checkpoints passed so far
	local n = #geo.gates
	if nextIndex <= n then
		table.insert(runGates, buildGate(geo.gates[nextIndex], if nextIndex == n then GATE_FINISH else GATE_NEXT, nil))
	end
	if nextIndex < n then
		table.insert(runGates, buildGate(geo.gates[n], GATE_FINISH, nil))
	end
end

------------------------------------------------------------------------------------------------
-- Run clock

local function buildHud(): Hud
	local gui = Instance.new("ScreenGui")
	gui.Name = "IslandRun"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 5
	local holder = Kit.frame({
		Name = "Plate",
		Color = C.Carbon,
		Radius = 14,
		AnchorPoint = Vector2.new(0.5, 0),
		Position = UDim2.new(0.5, 0, 0, HUD_TOP),
		Size = UDim2.fromOffset(HUD_W, HUD_H),
		Parent = gui,
	})
	Kit.stroke(holder, C.Outline, 3, 0)
	holder.Visible = false
	local scale = Instance.new("UIScale")
	scale.Parent = holder
	local name = Kit.text({
		Name = "Trial",
		Text = "",
		Font = Kit.Fonts.Title,
		TextSize = 16,
		Color = C.Yellow,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 8),
		Size = UDim2.new(1, 0, 0, 20),
		Parent = holder,
	})
	local clock = Kit.text({
		Name = "Clock",
		Text = "",
		Font = Kit.Fonts.Title,
		TextSize = 30,
		Color = C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(0, 28),
		Size = UDim2.new(1, 0, 0, 34),
		Outline = true,
		Parent = holder,
	})
	local info = Kit.text({
		Name = "Info",
		Text = "",
		Font = Kit.Fonts.BodyHeavy,
		TextSize = 14,
		Color = C.SubText,
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(8, 64),
		Size = UDim2.new(1, -16, 0, 20),
		Parent = holder,
	})
	info.TextTruncate = Enum.TextTruncate.AtEnd
	gui.Parent = player:WaitForChild("PlayerGui")
	return { gui = gui, holder = holder, scale = scale, name = name, clock = clock, info = info }
end

local function widthFor(text: string, size: number): number
	return TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(2000, 100)).X
end

local function updateHud()
	local h = hud
	if not h then
		return
	end
	local r = run
	local showing = (r ~= nil or os.clock() < resultUntil) and not RaceCalm.view()
	h.holder.Visible = showing
	if not showing then
		return
	end
	local cam = workspace.CurrentCamera
	local s = Kit.hudScale(if cam then cam.ViewportSize else Vector2.new(1280, 720))
	h.scale.Scale = s
	local guideH = player:GetAttribute("IslandGuideH")
	local top = HUD_TOP + (if type(guideH) == "number" and guideH > 0 then guideH + 8 else 0)
	h.holder.Position = UDim2.new(0.5, 0, 0, top * s)
	if r then
		h.clock.Text = Format.lapTime(math.max(0.001, workspace:GetServerTimeNow() - r.t0))
		h.info.Text = if r.gate >= r.gates - 2 then "FINISH NEXT" else ("CHECKPOINT %d OF %d"):format(r.gate + 1, r.gates - 2)
	end
	local need = math.max(widthFor(h.name.Text, 16), widthFor(h.clock.Text, 30), widthFor(h.info.Text, 14)) + 32
	local w = math.max(HUD_W, math.ceil(need / 2) * 2)
	if h.holder.Size.X.Offset ~= w then
		h.holder.Size = UDim2.fromOffset(w, HUD_H)
	end
end

local function trialName(id: string): string
	for _, t in Config.Trials do
		if t.id == id then
			return t.name
		end
	end
	return id
end

local function onEvent(kind: string, data: any)
	if kind == "records" then
		if type(data) == "table" then
			records = data
			recordsChanged:Fire()
		end
		return
	end
	if type(data) ~= "table" or type(data.trial) ~= "string" then
		return
	end
	local h = hud
	if kind == "start" then
		run = { trial = data.trial, name = trialName(data.trial), t0 = tonumber(data.t0) or workspace:GetServerTimeNow(), gate = 0, gates = tonumber(data.gates) or 2 }
		resultUntil = 0
		if h then
			h.name.Text = string.upper(trialName(data.trial))
			h.clock.TextColor3 = C.Text
		end
		showRunGates()
	elseif kind == "cp" then
		local r = run
		if r and r.trial == data.trial then
			-- data.gate is the index of the gate passed (gates[1] is the start)
			r.gate = (tonumber(data.gate) or (r.gate + 2)) - 1
			showRunGates()
		end
	elseif kind == "finish" then
		run = nil
		clearRunGates()
		if h then
			h.clock.Text = Format.lapTime(tonumber(data.time) or 0)
			h.clock.TextColor3 = if data.record then C.Purple elseif data.best then C.Green else C.Text
			h.info.Text = if data.record then "NEW ISLAND RECORD" elseif data.best then "NEW PERSONAL BEST" else "FINISHED"
		end
		resultUntil = os.clock() + HOLD_RESULT
	elseif kind == "void" then
		run = nil
		clearRunGates()
		if h then
			h.clock.Text = "RUN ENDED"
			h.clock.TextColor3 = C.Red
			h.info.Text = tostring(data.reason or "")
		end
		resultUntil = os.clock() + HOLD_RESULT
	end
end

------------------------------------------------------------------------------------------------
-- Public

function IslandActivities.records(): { [string]: { time: number, name: string } }
	return records
end

function IslandActivities.startOf(id: string): (number?, number?, number?)
	local A = Activities
	local geo = A and A.trial(id)
	if not geo then
		return nil, nil, nil
	end
	local g = geo.gates[1]
	return g.x, g.y, g.z
end

function IslandActivities.init()
	if not Activities then
		return
	end
	hud = buildHud()
	Net.event("IslandPlay").OnClientEvent:Connect(onEvent)
	-- a found wrench disappears as soon as the save says so
	State.watch("island", function()
		local have = found()
		for id, b in wrenchModels do
			if have[id] then
				b.model:Destroy()
				wrenchModels[id] = nil
			end
		end
	end)
	task.spawn(function()
		while true do
			task.wait(SCAN)
			local r = root()
			if r then
				local ok, err = pcall(function()
					scanWrenches(r.Position)
					scanStarts(r.Position)
				end)
				if not ok then
					warn("[IslandActivities] scan: " .. tostring(err))
					task.wait(5)
				end
			end
		end
	end)
	RunService.RenderStepped:Connect(function(dt: number)
		local r = root()
		if next(wrenchModels) ~= nil then
			spinWrenches(dt, if r then r.Position else nil)
		end
		updateHud()
	end)
end

return IslandActivities
