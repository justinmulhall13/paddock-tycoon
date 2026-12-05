--!strict
-- Falling snow, client side (Config/Season.Christmas; nothing at all when it is off).
--
-- One ParticleEmitter filling an invisible, anchored box that nothing collides with, queries or
-- touches, in a client-only folder under the camera. Flakes are born anywhere in the box (so the
-- air is full as soon as it snows) and fall out of it. Every frame the box's middle moves to
-- Snowfall.height over the camera, led Snowfall.lead seconds along the camera's own motion (capped
-- at leadMax), so a fast car or a flying car drives into falling snow instead of out of it. The
-- flakes are soft (the built-in smoke puff, shrunk), fall slowly, drift with a light wind and spin.
--
-- Rate: Snowfall.rate, or Snowfall.lowRate on a phone (touch, no keyboard) and at graphics quality
-- 1 to 3 (UserGameSettings.SavedQualityLevel, followed live). Cover: every Snowfall.coverEvery
-- seconds a ray goes up from the camera; while it meets something solid within `cover` studs (a
-- roof, a grandstand, a bridge deck) no new flakes are born, and once it has stayed covered for
-- coverClear seconds the ones in the air are cleared, so it never snows indoors (a quick pass
-- under a footbridge only pauses it). Characters, vehicles and anything that does not take queries are
-- ignored (decorations, glass marked CanQuery false).
--
-- API: Snowfall.init()
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Season = require(Shared.Config.Season)

local Snowfall = {}

local CFG = Season.Snowfall
local TEXTURE = "rbxasset://textures/particles/smoke_main.dds"

local player = Players.LocalPlayer
local folder: Folder? = nil
local carrier: Part? = nil
local emitter: ParticleEmitter? = nil
local covered = false

local function lowEnd(): boolean
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		return true
	end
	local ok, level = pcall(function()
		return UserSettings():GetService("UserGameSettings").SavedQualityLevel
	end)
	if ok and typeof(level) == "EnumItem" then
		local v = (level :: EnumItem).Value
		return v >= 1 and v <= 3 -- Automatic is 0
	end
	return false
end

local function applyRate()
	if emitter then
		emitter.Rate = if lowEnd() then CFG.lowRate else CFG.rate
	end
end

local function build(cam: Camera)
	if folder then
		folder:Destroy()
	end
	local f = Instance.new("Folder")
	f.Name = "ClientSnow"
	local p = Instance.new("Part")
	p.Name = "SnowCloud"
	p.Size = Vector3.new(CFG.area, CFG.depth, CFG.area)
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.CFrame = cam.CFrame + Vector3.new(0, CFG.height, 0)
	p.Parent = f
	local e = Instance.new("ParticleEmitter")
	e.Name = "Snow"
	e.Texture = TEXTURE
	e.EmissionDirection = Enum.NormalId.Bottom
	e.Orientation = Enum.ParticleOrientation.FacingCamera
	e.Shape = Enum.ParticleEmitterShape.Box
	e.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
	e.Lifetime = NumberRange.new(CFG.lifetime[1], CFG.lifetime[2])
	e.Speed = NumberRange.new(CFG.speed[1], CFG.speed[2])
	e.SpreadAngle = Vector2.new(10, 10)
	e.Acceleration = Vector3.new(CFG.wind[1], CFG.wind[2], CFG.wind[3])
	e.Drag = 0.15
	e.Rotation = NumberRange.new(0, 360)
	e.RotSpeed = NumberRange.new(-60, 60)
	e.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, CFG.size[1], 0),
		NumberSequenceKeypoint.new(0.5, CFG.size[2], 0.05),
		NumberSequenceKeypoint.new(1, CFG.size[1], 0),
	})
	-- fade in at the top and out at the bottom, so no flake pops in or out
	e.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.12, 0.05),
		NumberSequenceKeypoint.new(0.85, 0.15),
		NumberSequenceKeypoint.new(1, 1),
	})
	e.Color = ColorSequence.new(Color3.fromRGB(250, 252, 255))
	e.LightEmission = 0.25
	e.LightInfluence = 0.75
	e.Parent = p
	emitter = e
	carrier = p
	folder = f
	f.Parent = cam
	applyRate()
end

local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true

local coveredFor = 0
local cleared = false

local function updateCover(pos: Vector3, dt: number)
	local ignore: { Instance } = {}
	if player.Character then
		table.insert(ignore, player.Character)
	end
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(ignore, vehicles)
	end
	if folder then
		table.insert(ignore, folder)
	end
	rayParams.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(pos, Vector3.new(0, CFG.cover, 0), rayParams)
	local now = hit ~= nil
	local e = emitter
	if now ~= covered then
		covered = now
		coveredFor = 0
		cleared = false
		if e then
			e.Enabled = not now
		end
	elseif now then
		coveredFor += dt
		if not cleared and coveredFor >= CFG.coverClear and e then
			e:Clear()
			cleared = true
		end
	end
end

function Snowfall.init()
	if not Season.Christmas then
		return
	end
	local cam = workspace.CurrentCamera
	if cam then
		build(cam)
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		local c = workspace.CurrentCamera
		if c then
			build(c)
		end
	end)
	pcall(function()
		local settings = UserSettings():GetService("UserGameSettings")
		settings:GetPropertyChangedSignal("SavedQualityLevel"):Connect(applyRate)
	end)

	local last: Vector3? = nil
	local vel = Vector3.zero
	local coverClock = 0
	RunService.RenderStepped:Connect(function(dt: number)
		local c = workspace.CurrentCamera
		local p = carrier
		if not c or not p then
			return
		end
		local pos = c.CFrame.Position
		if last and dt > 0 then
			local v = (pos - last) / dt
			if v.Magnitude > 2000 then
				v = Vector3.zero -- a teleport, not motion
			end
			vel = vel:Lerp(Vector3.new(v.X, 0, v.Z), math.min(1, dt * 3))
		end
		last = pos
		local lead = vel * CFG.lead
		if lead.Magnitude > CFG.leadMax then
			lead = lead.Unit * CFG.leadMax
		end
		p.CFrame = CFrame.new(pos.X + lead.X, pos.Y + CFG.height, pos.Z + lead.Z)
		coverClock += dt
		if coverClock >= CFG.coverEvery then
			updateCover(pos, coverClock)
			coverClock = 0
		end
	end)
end

return Snowfall
