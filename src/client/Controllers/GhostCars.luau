--!strict
-- Client-side ghost cars (docs/specs/grand-prix.md §8):
--
--   * AI rivals in Grand Prix races. RaceUpdate (4 Hz) gives each AI car's distance; between
--     updates the car runs along CircuitPath.get() at its SpeedProfile speed, scaled by a pace
--     factor estimated from consecutive updates, with a soft correction toward the server.
--     Before lights out the rivals sit in their grid boxes (CircuitPath.gridSlot).
--     On a pit stop (standings field `pit`, Config/Tyres) a rival follows the server's speed down
--     the pit lane (Track/PitLane), stops in its team's box and is jacked up for the crew
--     (ReplicatedStorage.PitStops, drawn by PitCrew); its model carries GhostId = the race car id.
--     A rival more than 1200 studs from the camera is taken out of the scene (model unparented,
--     not posed; its race state still runs) and put back within 1100 studs.
--   * The plot AI drivers, up to Economy.MAX_AI_DRIVERS (five) per plot (plot attributes AIDrivers /
--     AIVehicle / AILapTime / AIEpoch / AITier), spread evenly round the lap (Economy.aiStagger).
--     Their position is a pure function of server time, so every client agrees: the
--     SpeedProfile of the plot track, scaled so the lap takes exactly AILapTime. Shown only
--     within 900 studs of the camera. The work is spread over frames, one piece a frame (the lap
--     path, the speed profile, then one car clone): the path and profile from 1400 studs, so
--     they are ready before the cars show; the cars one a frame once in range. Past 1000 studs
--     the cars leave the scene (unparented, not posed) and come back as they were; past 1800
--     they are destroyed. So driving the promenade past the plots never builds a plot in a frame.
--
-- Each ghost is a client-only model in workspace.GhostCars: one anchored invisible Root that
-- carries the pose, the body welded to it and the wheels on Motor6Ds (spin + steer through
-- Motor6D.Transform). Nothing collides, is queried or touched (CollisionGroup "Ghost"). Bodies
-- clone ReplicatedStorage.Assets.Vehicles[asset] when it exists, else a tidy placeholder.
-- Updates are throttled by distance from the camera.
-- Their sounds are stripped; VehicleFX gives the nearest ones an engine voice (GhostCars.forEach).
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Vehicles = require(Shared.Config.Vehicles)
local Economy = require(Shared.Config.Economy)
local Teams = require(Shared.Config.Teams)
local Races = require(Shared.Config.Races)
local Geometry = require(Shared.Util.Geometry)
local TrackPath = require(Shared.Track.TrackPath)
local CircuitPath = require(Shared.Track.CircuitPath)
local PitLane = require(Shared.Track.PitLane)
local Tyres = require(Shared.Config.Tyres)
local SpeedProfile = require(Shared.Track.SpeedProfile)
local VehicleSpecs = require(Shared.Vehicle.VehicleSpecs)
local BodyKit = require(Shared.Vehicle.BodyKit)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Parent.UI.Kit)
local RaceCalm = require(script.Parent.Parent.UI.RaceCalm)

local GhostCars = {}

GhostCars.FOLDER_NAME = "GhostCars"

type Profile = SpeedProfile.Profile

local TAU = 2 * math.pi
local METERS_PER_STUD = 0.448 -- VehicleSpecs.METERS_PER_STUD (bike lean from lateral g)
local G = 9.81
local PLOT_BUILD = 900 -- show plot ghosts within this many studs of the camera
local PLOT_DROP = 1000 -- ... and take them out of the scene past this (hysteresis; kept to come back)
local PLOT_WARM = 1400 -- a plot's lap path and speed profile are worked out from this far
local PLOT_FORGET = 1800 -- ... and its ghosts are destroyed past this
local PLOT_SCAN = 0.5 -- seconds between plot scans (and race rival range checks)
local RACE_HIDE = 1200 -- take a race rival out of the scene past this many studs from the camera
local RACE_SHOW = 1100 -- ... and put it back within this (hysteresis)
local SNAP = 140 -- studs of disagreement with the server before a rival snaps
local CORRECT = 2.2 -- 1/s, soft correction toward the server distance
local COOLDOWN = 0.55 -- pace after the flag
local LANE_RATE = 0.45 -- 1/s, drift from the grid box to the rival's racing lane
local STALE = 20 -- seconds without a RaceUpdate before rivals are cleared
local LABEL_DISTANCE = 160 -- studs: race name tags draw out to this (was 240; an F1 car side on is still about 80 px long there on a 1080p screen)
local ACCEL_STEP = 2 -- studs/s between samples of a rival's full-throttle acceleration
local MIN_ACCEL = 2 -- studs/s^2 floor, so a rival with a broken spec still pulls away
local EASE_DECEL = 30 -- studs/s^2 a rival eases off at after the flag
local PIT_SPEED_RATE = 4 -- 1/s, a rival on its pit run follows the server's speed this fast
local PIT_QUIET = 3 -- seconds after a pit run before pace estimates count again

local CARBON = Color3.fromRGB(26, 27, 32)
local TYRE = Color3.fromRGB(22, 22, 24)
local RIM = Color3.fromRGB(74, 76, 86)
local DARK = Color3.fromRGB(16, 16, 20)
local METAL = Color3.fromRGB(122, 124, 132)
local LEGS = Color3.fromRGB(40, 40, 48)
local PAINT_DEFAULT = Color3.fromRGB(226, 226, 232)
local SECOND_DEFAULT = Color3.fromRGB(36, 36, 42)

------------------------------------------------------------------------------------------------
-- Rig: one ghost instance

type Rig = {
	model: Model,
	root: BasePart,
	motors: { Motor6D },
	radii: { number },
	steers: { boolean },
	spins: { number },
	wheelbase: number,
	bike: boolean,
	leanMax: number, -- radians a bike leans at most (a bicycle 0.6; the motorbike its spec's lean)
	phase: number,
	lastPos: Vector3,
	lastRender: number,
	fresh: boolean, -- not posed yet: pose on the next frame whatever the distance
	vehicleId: string,
	speed: number, -- studs/s it was last posed at (VehicleFX's engine voices)
	tag: BillboardGui?, -- the rival's name tag (race rivals only)
}

local folder: Folder? = nil
local prepared: { [string]: Model } = {}
local frameCount = 0
local live: { [Rig]: boolean } = {} -- every rig on screen (GhostCars.forEach)

local function num(v: any): number?
	if type(v) == "number" and v == v and v < math.huge and v > -math.huge then
		return v
	end
	return nil
end

local function str(v: any): string?
	return if type(v) == "string" then v else nil
end

local function ghostFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = GhostCars.FOLDER_NAME
	nf.Parent = workspace
	folder = nf
	return nf
end

------------------------------------------------------------------------------------------------
-- Placeholder bodies (pivot on the ground under the car centre, nose toward -Z, axles along X).
-- Faces that point the same way never share a plane: offsets are at least 0.1 stud, or the
-- touching faces point in opposite directions.

local function props(name: string, color: Color3, material: Enum.Material?): Geometry.PartProps
	return {
		Name = name,
		Color = color,
		Material = material or Enum.Material.SmoothPlastic,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CollisionGroup = "Ghost",
	}
end

local function paint(p: BasePart, which: string): BasePart
	p:SetAttribute("Paint", which)
	return p
end

local function block(m: Model, name: string, size: Vector3, pos: Vector3, color: Color3): Part
	return Geometry.part(m, size, CFrame.new(pos), props(name, color))
end

local function beam(m: Model, name: string, a: Vector3, b: Vector3, w: number, h: number, color: Color3): Part
	local dir = b - a
	local up = if math.abs(dir.Unit.Y) > 0.98 then Vector3.zAxis else Vector3.yAxis
	return Geometry.part(m, Vector3.new(w, h, dir.Magnitude), CFrame.lookAt((a + b) / 2, b, up), props(name, color))
end

-- Tyre + rim + one spoke bar (so the spin reads), all on the wheel's axle (local X).
local function wheel(m: Model, name: string, pos: Vector3, radius: number, width: number)
	Geometry.cylinder(m, width, radius * 2, CFrame.new(pos), props(name, TYRE))
	local rim = Geometry.cylinder(m, width + 0.24, radius * 1.15, CFrame.new(pos), props(name .. "_Rim", RIM))
	rim:SetAttribute("WheelOf", name)
	local spoke = Geometry.part(m, Vector3.new(width + 0.48, radius * 0.2, radius * 0.95), CFrame.new(pos), props(name .. "_Spoke", SECOND_DEFAULT))
	spoke:SetAttribute("WheelOf", name)
	paint(spoke, "Secondary")
end

local function buildCar(m: Model, v: Vehicles.Vehicle)
	local s = v.length / 17
	local r = 1.05 * s
	local fz, rz, tx = -5.3 * s, 5.6 * s, 2.4 * s
	wheel(m, "Wheel_FL", Vector3.new(-tx, r, fz), r, 0.95 * s)
	wheel(m, "Wheel_FR", Vector3.new(tx, r, fz), r, 0.95 * s)
	wheel(m, "Wheel_RL", Vector3.new(-tx, r, rz), r, 1.2 * s)
	wheel(m, "Wheel_RR", Vector3.new(tx, r, rz), r, 1.2 * s)

	block(m, "Floor", Vector3.new(4.0 * s, 0.2 * s, 8.2 * s), Vector3.new(0, 0.45 * s, 0.3 * s), CARBON)
	paint(block(m, "Tub", Vector3.new(2.9 * s, 0.85 * s, 6.4 * s), Vector3.new(0, 0.95 * s, 0.6 * s), PAINT_DEFAULT), "Primary")
	-- wedge: tall face at +Z (joins the tub), slopes down to the nose tip at -Z, which sits into
	-- the front wing (bottom 0.48 s, wing top 0.49 s) instead of floating just above it
	paint(Geometry.wedge(m, Vector3.new(1.2 * s, 0.6 * s, 5.2 * s), CFrame.new(0, 0.78 * s, -5.0 * s), props("Nose", PAINT_DEFAULT)), "Primary")
	local wingHalf, wingDepth = 2.7 * s, 1.1 * s
	paint(block(m, "FrontWing", Vector3.new(wingHalf * 2, 0.14 * s, wingDepth), Vector3.new(0, 0.42 * s, -7.7 * s), SECOND_DEFAULT), "Secondary")
	for side = -1, 1, 2 do
		block(
			m,
			"FrontPlate",
			Vector3.new(0.14, 0.14 * s + 0.4, wingDepth + 0.3),
			Vector3.new(side * (wingHalf + 0.07), 0.42 * s + 0.05, -7.7 * s),
			CARBON
		)
	end
	block(m, "Cockpit", Vector3.new(0.9 * s, 0.3 * s, 1.6 * s), Vector3.new(0, 1.42 * s, -0.6 * s), DARK)
	paint(Geometry.ball(m, 0.85 * s, CFrame.new(0, 1.75 * s, -0.35 * s), props("Helmet", SECOND_DEFAULT)), "Secondary")
	-- engine cover: wedge turned round, tall at the front, sloping down to the gearbox
	paint(
		Geometry.wedge(m, Vector3.new(1.3 * s, 0.9 * s, 3.6 * s), CFrame.new(0, 1.8 * s, 2.1 * s) * CFrame.Angles(0, math.pi, 0), props("EngineCover", PAINT_DEFAULT)),
		"Primary"
	)
	block(m, "Gearbox", Vector3.new(0.9 * s, 0.6 * s, 3.6 * s), Vector3.new(0, 0.95 * s, 5.4 * s), CARBON)
	block(m, "WingPillar", Vector3.new(0.25 * s, 1.3 * s, 0.4 * s), Vector3.new(0, 1.85 * s, 6.9 * s), CARBON)
	local rearHalf, rearDepth = 2.1 * s, 1.2 * s
	paint(block(m, "RearWing", Vector3.new(rearHalf * 2, 0.18 * s, rearDepth), Vector3.new(0, 2.55 * s, 7.45 * s), PAINT_DEFAULT), "Primary")
	local plateBottom, plateTop = 1.4 * s, 2.64 * s + 0.25
	for side = -1, 1, 2 do
		paint(
			block(
				m,
				"RearPlate",
				Vector3.new(0.14, plateTop - plateBottom, rearDepth + 0.3),
				Vector3.new(side * (rearHalf + 0.07), (plateTop + plateBottom) / 2, 7.45 * s),
				SECOND_DEFAULT
			),
			"Secondary"
		)
	end
end

local function buildKart(m: Model, v: Vehicles.Vehicle)
	local s = v.length / 7
	local rf, rr = 0.5 * s, 0.56 * s
	wheel(m, "Wheel_FL", Vector3.new(-1.8 * s, rf, -2.1 * s), rf, 0.5 * s)
	wheel(m, "Wheel_FR", Vector3.new(1.8 * s, rf, -2.1 * s), rf, 0.5 * s)
	wheel(m, "Wheel_RL", Vector3.new(-2.0 * s, rr, 2.0 * s), rr, 0.8 * s)
	wheel(m, "Wheel_RR", Vector3.new(2.0 * s, rr, 2.0 * s), rr, 0.8 * s)

	block(m, "Tray", Vector3.new(2.4 * s, 0.16 * s, 5.8 * s), Vector3.new(0, 0.34 * s, 0), CARBON)
	paint(Geometry.wedge(m, Vector3.new(2.6 * s, 0.5 * s, 1.4 * s), CFrame.new(0, 0.6 * s, -2.6 * s), props("Nose", PAINT_DEFAULT)), "Primary")
	for side = -1, 1, 2 do
		paint(block(m, "Pod", Vector3.new(0.8 * s, 0.42 * s, 2.0 * s), Vector3.new(side * 1.5 * s, 0.55 * s, 0), PAINT_DEFAULT), "Primary")
	end
	block(m, "Seat", Vector3.new(1.1 * s, 0.9 * s, 1.0 * s), Vector3.new(0, 0.85 * s, 0.7 * s), Color3.fromRGB(34, 34, 40))
	paint(block(m, "Torso", Vector3.new(0.9 * s, 0.85 * s, 0.55 * s), Vector3.new(0, 1.55 * s, 0.75 * s), PAINT_DEFAULT), "Primary")
	paint(block(m, "Arms", Vector3.new(1.0 * s, 0.22 * s, 0.7 * s), Vector3.new(0, 1.5 * s, 0.15 * s), PAINT_DEFAULT), "Primary")
	block(m, "SteeringWheel", Vector3.new(0.7 * s, 0.45 * s, 0.12 * s), Vector3.new(0, 1.42 * s, -0.28 * s), DARK)
	beam(m, "Column", Vector3.new(0, 0.42 * s, -1.4 * s), Vector3.new(0, 1.3 * s, -0.36 * s), 0.12 * s, 0.12 * s, DARK)
	paint(Geometry.ball(m, 0.75 * s, CFrame.new(0, 2.25 * s, 0.65 * s), props("Helmet", SECOND_DEFAULT)), "Secondary")
	paint(block(m, "Bumper", Vector3.new(3.6 * s, 0.22 * s, 0.3 * s), Vector3.new(0, 0.45 * s, 2.95 * s), SECOND_DEFAULT), "Secondary")
	-- bottom 0.4 s: seated in the tray (top 0.42 s), not hovering above it
	block(m, "Engine", Vector3.new(0.6 * s, 0.6 * s, 0.7 * s), Vector3.new(0.95 * s, 0.7 * s, 1.3 * s), METAL)
end

local function buildBike(m: Model, v: Vehicles.Vehicle)
	local s = v.length / 6
	local r = 0.96 * s
	local tyreW = 0.22 * s
	local fz, rz = -1.85 * s, 1.75 * s
	wheel(m, "Wheel_F", Vector3.new(0, r, fz), r, tyreW)
	wheel(m, "Wheel_R", Vector3.new(0, r, rz), r, tyreW)
	-- frame members straddle the wheels outside the spoke bars (|x| > tyreW/2 + 0.36)
	local fx = tyreW / 2 + 0.32
	local headZ = fz + 0.25 * s
	local bb = Vector3.new(0, 0.95 * s, 0)
	local cluster = Vector3.new(0, 2.3 * s, 0.45 * s)
	for side = -1, 1, 2 do
		local x = side * fx
		beam(m, "Fork", Vector3.new(x, r, fz), Vector3.new(x, 2.12 * s, headZ), 0.08, 0.08, DARK)
		beam(m, "ChainStay", Vector3.new(x, r, rz), Vector3.new(x, bb.Y, 0), 0.08, 0.08, DARK)
		beam(m, "SeatStay", Vector3.new(x, r, rz), Vector3.new(x, cluster.Y, cluster.Z), 0.08, 0.08, DARK)
	end
	block(m, "Crown", Vector3.new(fx * 2 + 0.16, 0.12 * s, 0.2 * s), Vector3.new(0, 2.12 * s, headZ), DARK)
	block(m, "BottomBracket", Vector3.new(fx * 2 + 0.16, 0.2 * s, 0.24 * s), bb, DARK)
	block(m, "SeatCluster", Vector3.new(fx * 2 + 0.16, 0.34, 0.2 * s), cluster, DARK)
	local headTop = Vector3.new(0, 2.5 * s, fz + 0.35 * s)
	paint(beam(m, "Stem", Vector3.new(0, 2.12 * s, headZ), headTop, 0.12, 0.12, PAINT_DEFAULT), "Primary")
	block(m, "Handlebar", Vector3.new(1.2 * s, 0.1 * s, 0.1 * s), headTop, DARK)
	paint(beam(m, "TopTube", Vector3.new(0, cluster.Y, fz + 0.35 * s), cluster, 0.14, 0.14, PAINT_DEFAULT), "Primary")
	paint(beam(m, "DownTube", Vector3.new(0, 2.2 * s, fz + 0.4 * s), bb, 0.14, 0.14, PAINT_DEFAULT), "Primary")
	-- the tube ends inside the saddle (bottom 2.5 s) so the saddle doesn't float above it
	paint(beam(m, "SeatTube", bb, Vector3.new(0, 2.54 * s, 0.52 * s), 0.14, 0.14, PAINT_DEFAULT), "Primary")
	block(m, "Saddle", Vector3.new(0.32 * s, 0.12 * s, 0.7 * s), Vector3.new(0, 2.56 * s, 0.55 * s), DARK)
	-- rider
	local hips = Vector3.new(0, 2.75 * s, 0.45 * s)
	local shoulders = Vector3.new(0, 3.55 * s, -0.55 * s)
	paint(beam(m, "Torso", hips, shoulders, 0.7 * s, 0.45 * s, PAINT_DEFAULT), "Primary")
	paint(Geometry.ball(m, 0.62 * s, CFrame.new(0, 3.85 * s, -0.85 * s), props("Helmet", SECOND_DEFAULT)), "Secondary")
	for side = -1, 1, 2 do
		paint(
			beam(m, "Arm", Vector3.new(side * 0.32 * s, 3.45 * s, -0.5 * s), Vector3.new(side * 0.5 * s, 2.55 * s, headTop.Z), 0.16, 0.16, PAINT_DEFAULT),
			"Primary"
		)
		local knee = Vector3.new(side * 0.22 * s, 1.85 * s, -0.35 * s)
		beam(m, "Thigh", Vector3.new(side * 0.2 * s, 2.65 * s, 0.4 * s), knee, 0.22, 0.22, LEGS)
		beam(m, "Shin", knee, Vector3.new(side * 0.22 * s, 1.0 * s, -0.05 * s), 0.2, 0.2, LEGS)
	end
end

local function placeholder(v: Vehicles.Vehicle): Model
	local m = Instance.new("Model")
	m.Name = v.asset
	if v.seat == "Bike" then
		buildBike(m, v)
	elseif v.seat == "Kart" then
		buildKart(m, v)
	else
		buildCar(m, v)
	end
	m.WorldPivot = CFrame.new()
	return m
end

------------------------------------------------------------------------------------------------
-- Templates: clone the asset (or the placeholder) once per vehicle, strip it, rig it

local STRIP = { "LuaSourceContainer", "Sound", "ProximityPrompt", "ClickDetector", "Humanoid", "JointInstance", "WeldConstraint", "Constraint", "Seat", "VehicleSeat", "BodyMover", "ParticleEmitter", "Trail", "Beam" }

local function strip(body: Model)
	for _, d in body:GetDescendants() do
		for _, cls in STRIP do
			if d:IsA(cls) then
				d:Destroy()
				break
			end
		end
	end
end

local function isWhitish(c: Color3): boolean
	local _, sat, val = c:ToHSV()
	return val > 0.72 and sat < 0.2
end

type WheelFind = { part: BasePart, name: string, extras: { BasePart } }

local function mainPart(inst: Instance): (BasePart?, { BasePart })
	if inst:IsA("BasePart") then
		return inst, {}
	end
	if inst:IsA("Model") and inst.PrimaryPart then
		local primary = inst.PrimaryPart
		local rest: { BasePart } = {}
		for _, d in inst:GetDescendants() do
			if d:IsA("BasePart") and d ~= primary then
				table.insert(rest, d)
			end
		end
		return primary, rest
	end
	local best: BasePart? = nil
	local extras: { BasePart } = {}
	local bestVolume = -1
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			local vol = d.Size.X * d.Size.Y * d.Size.Z
			if vol > bestVolume then
				if best then
					table.insert(extras, best)
				end
				best, bestVolume = d, vol
			else
				table.insert(extras, d)
			end
		end
	end
	return best, extras
end

local function findWheels(body: Model, bike: boolean): { WheelFind }
	local names = if bike then { "Wheel_F", "Wheel_R" } else { "Wheel_FL", "Wheel_FR", "Wheel_RL", "Wheel_RR" }
	local found: { WheelFind } = {}
	for _, n in names do
		local inst = body:FindFirstChild(n, true)
		if inst then
			local part, extras = mainPart(inst)
			if part then
				table.insert(found, { part = part, name = n, extras = extras })
			end
		end
	end
	if #found == #names then
		return found
	end
	-- fall back to anything called wheel / tyre / tire, classified by position (nose is -Z)
	table.clear(found)
	local candidates: { Instance } = {}
	for _, d in body:GetDescendants() do
		local lower = string.lower(d.Name)
		local wheelish = string.find(lower, "wheel") or string.find(lower, "tyre") or string.find(lower, "tire")
		if wheelish and not string.find(lower, "steer") and (d:IsA("BasePart") or d:IsA("Model")) then
			local parent = d.Parent
			local nested = parent and parent ~= body and parent:IsA("Model") and table.find(candidates, parent) ~= nil
			if not nested then
				table.insert(candidates, d)
			end
		end
	end
	-- Each corner gets one wheel. A second match at a corner (a separate "WheelRim" / "Tyre" part
	-- of the same wheel) rides along with the first when it sits on it, and is otherwise left on
	-- the body, so it can't take a slot and leave another corner without a spinning wheel.
	local pivot = body:GetPivot()
	local byName: { [string]: WheelFind } = {}
	for _, inst in candidates do
		local part, extras = mainPart(inst)
		if part then
			local l = pivot:PointToObjectSpace(part.Position)
			local front = l.Z < 0
			local name
			if bike then
				name = if front then "Wheel_F" else "Wheel_R"
			else
				name = (if front then "Wheel_F" else "Wheel_R") .. (if l.X < 0 then "L" else "R")
			end
			local taken = byName[name]
			if not taken then
				local w = { part = part, name = name, extras = extras }
				byName[name] = w
				table.insert(found, w)
			else
				local reach = math.max(taken.part.Size.X, taken.part.Size.Y, taken.part.Size.Z) / 2
				if (part.Position - taken.part.Position).Magnitude <= reach then
					table.insert(taken.extras, part)
					for _, e in extras do
						table.insert(taken.extras, e)
					end
				end
			end
		end
	end
	return found
end

local function normalise(body: Model, v: Vehicles.Vehicle)
	strip(body)
	body:PivotTo(CFrame.new())
	local ext = body:GetExtentsSize()
	if ext.Z > 0.5 and math.abs(ext.Z - v.length) / v.length > 0.2 then
		body:ScaleTo(body:GetScale() * v.length / ext.Z)
		body:PivotTo(CFrame.new())
	end
	if body:GetAttribute("BodyKit") then
		BodyKit.addDriver(body) -- procedural bodies are already Paint-tagged
		return
	end
	-- tintable: whitish livery parts and SurfaceAppearances (the meshes ship in white / carbon)
	for _, d in body:GetDescendants() do
		local tintable = d:IsA("SurfaceAppearance")
			or (d:IsA("BasePart") and d:GetAttribute("Paint") == nil and isWhitish(d.Color))
		if tintable then
			d:SetAttribute("Paint", "Primary")
		end
	end
end

-- How far a ghost bike leans at most: a bicycle 0.6 rad; the motorbike (no rider spec: it has an
-- engine) as far as its spec lets it, so a ghost motorbike leans like the real one.
local function leanMaxOf(vehicleId: string): number
	local ok, spec = pcall(VehicleSpecs.get, vehicleId)
	if ok and spec and spec.bike and not spec.engine.rider then
		return math.rad(spec.bike.maxLeanDeg)
	end
	return 0.6
end

local function rig(body: Model, v: Vehicles.Vehicle): Model
	local bike = v.seat == "Bike"
	local model = Instance.new("Model")
	model.Name = "Ghost_" .. v.id
	local root = Instance.new("Part")
	root.Name = "Root"
	root.Size = Vector3.new(0.4, 0.4, 0.4)
	root.CFrame = CFrame.new()
	root.Transparency = 1
	root.Anchored = true
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.CastShadow = false
	root.CollisionGroup = "Ghost"
	root.Parent = model
	model.PrimaryPart = root

	local wheels = findWheels(body, bike)
	local wheelByPart: { [BasePart]: WheelFind } = {}
	local extraOwner: { [BasePart]: BasePart } = {}
	local wheelByName: { [string]: BasePart } = {}
	for _, w in wheels do
		wheelByPart[w.part] = w
		wheelByName[w.name] = w.part
		for _, e in w.extras do
			extraOwner[e] = w.part
		end
	end
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.Massless = true
			d.CollisionGroup = "Ghost"
			local w = wheelByPart[d]
			if w then
				-- the axle is the smallest size axis; the radius is half the largest
				local pos = d.Position
				local radius = math.max(d.Size.X, d.Size.Y, d.Size.Z) / 2
				local motor = Instance.new("Motor6D")
				motor.Name = "Spin_" .. w.name
				motor.Part0 = root
				motor.Part1 = d
				motor.C0 = CFrame.new(pos)
				motor.C1 = d.CFrame:ToObjectSpace(CFrame.new(pos))
				motor:SetAttribute("Radius", math.max(0.2, radius))
				motor:SetAttribute("Steer", string.sub(w.name, 1, 7) == "Wheel_F")
				motor:SetAttribute("Z", pos.Z)
				motor.Parent = root
			else
				local owner = extraOwner[d]
				local of = d:GetAttribute("WheelOf")
				if not owner and type(of) == "string" then
					owner = wheelByName[of]
				end
				local weld = Instance.new("WeldConstraint")
				weld.Part0 = owner or root
				weld.Part1 = d
				weld.Parent = d
			end
		end
	end
	body.Name = "Body"
	body.Parent = model
	model.WorldPivot = CFrame.new()
	return model
end

local function templateFor(v: Vehicles.Vehicle): Model
	local cached = prepared[v.id]
	if cached then
		return cached
	end
	local body: Model
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local lib = assets and assets:FindFirstChild("Vehicles")
	local source = lib and lib:FindFirstChild(v.asset)
	if source and source:IsA("Model") then
		body = source:Clone()
		normalise(body, v)
	else
		body = placeholder(v)
	end
	local model = rig(body, v)
	prepared[v.id] = model
	return model
end

local function tint(model: Model, teamId: string?)
	local team = if teamId then Teams.ById[teamId] else nil
	local primary = if team then Color3.fromHex(team.primary) else PAINT_DEFAULT
	local secondary = if team then Color3.fromHex(team.secondary) else SECOND_DEFAULT
	local accent = if team then Color3.fromHex(team.accent) else BodyKit.DEFAULT_ACCENT
	BodyKit.paint(model, primary, secondary, accent)
end

-- A rival's name tag, in the chunky Kit look (not a broadcast caption): a small solid plate in the
-- team colour (a dark primary, navy or racing green, is lifted to a brighter shade of itself), a
-- solid 2 px dark outline and a hard lip, and the name in FredokaOne, white or dark ink by the
-- plate (tagInk: whichever stands out more). The owner's play-test (2026-12-03): "in the race
-- the floating names were way too big". They were 36 px tall and up to 176 px wide (18 px capitals, the full name), on every
-- rival out to 240 studs, so the grid was a wall of plates. Now the smallest crisp Kit text
-- (Kit.MIN_TEXT), the surname only for an AI rival, as a broadcast does, in plain case: 22 px tall
-- and 52 to 100 px wide, out to 160 studs. The size is in pixels (offsets), so it never grows as a
-- car comes close and never shrinks into mush far away. As wide as the name. Tags that would pile
-- into each other on screen are sorted out every frame (declutterTags): the nearest car's tag
-- stays put, a farther one steps up one row, and one that still overlaps hides until it is clear.
local TAG_TEXT = 14 -- px: Kit.MIN_TEXT, the smallest text the Kit draws
local TAG_PLATE_H = 18 -- px, the plate (its lip included)
local TAG_LIP = 2 -- the Kit's lip under 30 px
local TAG_EDGE = 2 -- px, the dark outline all round
local TAG_RADIUS = 6
local TAG_PAD = 6 -- px either side of the name
local TAG_MAX_W = 100 -- px, the plate at most (a longer name is cut with "...")
local TAG_GAP = 3 -- px kept between two tags on screen
local TAG_LIFT = 4.6 -- studs above the ground under the car (clear of a rider's helmet)

-- WCAG relative luminance of a colour (sRGB, linearised): the contrast measure for the tag ink.
local function luminance(c: Color3): number
	local function lin(x: number): number
		return if x <= 0.04045 then x / 12.92 else ((x + 0.055) / 1.055) ^ 2.4
	end
	return 0.2126 * lin(c.R) + 0.7152 * lin(c.G) + 0.0722 * lin(c.B)
end

local function contrast(a: Color3, b: Color3): number
	local la, lb = luminance(a), luminance(b)
	return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end

-- The tag's ink: whichever of the Kit's white text and dark ink stands out more on the plate.
-- Kit.inkOn only turns to dark ink on a light plate or one with luma over 0.55, and 14 px text gets
-- no stroke, so the mid-tone plates were plain white at about 3.3:1: Pink (#FF3E9A, luma 0.51) and
-- the lifted Green (#289E7A, luma 0.47). Dark ink there is about 5.2:1. The no-team grey goes to
-- dark ink too (4.3 against 4.0); Red and the lifted Blue keep white (6.2 and 7.6).
local function tagInk(fill: Color3): Color3
	local white, ink = Kit.Colors.Text, Kit.Colors.Ink
	return if contrast(fill, ink) > contrast(fill, white) then ink else white
end

local function tagFill(team: { primary: string }?): Color3
	if not team then
		return Kit.Colors.Disabled
	end
	local c = Color3.fromHex(team.primary)
	local h, sat, v = c:ToHSV()
	if v < 0.5 then
		return Color3.fromHSV(h, math.min(sat, 0.75), 0.62)
	end
	return c
end

-- What a tag says: an AI rival's surname (its last word), a player's display name as it is.
local function tagText(name: string, surname: boolean): string
	if surname then
		local last = string.match(name, "(%S+)%s*$")
		if last then
			return last
		end
	end
	return name
end

local function nameTag(root: BasePart, text: string, teamId: string?, lift: number?): BillboardGui
	local team = if teamId then Teams.ById[teamId] else nil
	local textW = math.ceil(TextService:GetTextSize(text, TAG_TEXT, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
	local w = math.min(TAG_MAX_W, textW + TAG_PAD * 2)
	w += w % 2 -- even, under a centre anchor
	local bb = Instance.new("BillboardGui")
	bb.Name = "Tag"
	bb.Size = UDim2.fromOffset(w + TAG_EDGE * 2, TAG_PLATE_H + TAG_EDGE * 2)
	bb.StudsOffsetWorldSpace = Vector3.new(0, lift or TAG_LIFT, 0)
	bb.MaxDistance = LABEL_DISTANCE
	bb.LightInfluence = 0
	bb.ResetOnSpawn = false
	local fill = tagFill(team)
	local f = Instance.new("Frame")
	f.Name = "Plate"
	f.Position = UDim2.fromOffset(TAG_EDGE, TAG_EDGE)
	f.Size = UDim2.fromOffset(w, TAG_PLATE_H)
	f.BackgroundColor3 = fill
	f.BackgroundTransparency = 0
	f.BorderSizePixel = 0
	Kit.corner(f, TAG_RADIUS)
	Kit.stroke(f, Kit.Colors.Outline, TAG_EDGE, 0)
	Kit.flatLip(f, TAG_LIP)
	f.Parent = bb
	local label = Kit.text({
		Name = "Name",
		Text = text,
		Font = Kit.Fonts.Title,
		TextSize = TAG_TEXT,
		-- text this small gets no stroke in the Kit, so the ink alone has to stand out (tagInk)
		Color = tagInk(fill),
		XAlign = Enum.TextXAlignment.Center,
		Position = UDim2.fromOffset(TAG_PAD / 2, 0),
		Size = UDim2.new(1, -TAG_PAD, 1, -TAG_LIP),
		Parent = f,
	})
	label.TextTruncate = Enum.TextTruncate.AtEnd
	bb.Adornee = root
	bb.Parent = root
	return bb
end

local function spawnRig(vehicleId: string, teamId: string?, label: string?, hidden: boolean?): Rig?
	local v = Vehicles.ById[vehicleId]
	if not v then
		return nil
	end
	local model = templateFor(v):Clone()
	tint(model, teamId)
	local root = model.PrimaryPart :: BasePart
	local motors: { Motor6D } = {}
	local radii: { number } = {}
	local steers: { boolean } = {}
	local spins: { number } = {}
	local zMin, zMax = math.huge, -math.huge
	for _, d in root:GetChildren() do
		if d:IsA("Motor6D") then
			table.insert(motors, d)
			table.insert(radii, num(d:GetAttribute("Radius")) or 1)
			table.insert(steers, d:GetAttribute("Steer") == true)
			table.insert(spins, math.random() * TAU)
			local z = num(d:GetAttribute("Z")) or 0
			zMin, zMax = math.min(zMin, z), math.max(zMax, z)
		end
	end
	local tag = if label then nameTag(root, tagText(label, true), teamId) else nil
	model.Parent = if hidden then nil else ghostFolder()
	local r: Rig = {
		model = model,
		root = root,
		motors = motors,
		radii = radii,
		steers = steers,
		spins = spins,
		wheelbase = if zMax > zMin then zMax - zMin else v.length * 0.6,
		bike = v.seat == "Bike",
		leanMax = leanMaxOf(vehicleId),
		phase = math.random(0, 7),
		lastPos = Vector3.new(0, -1e4, 0),
		lastRender = os.clock(),
		fresh = true,
		vehicleId = vehicleId,
		speed = 0,
		tag = tag,
	}
	live[r] = true
	return r
end

local function destroyRig(r: Rig)
	live[r] = nil
	r.model:Destroy()
end

------------------------------------------------------------------------------------------------
-- Pose a rig on a path (written only on the rig's throttled frames)

local function updateInterval(distance: number): number
	if distance < 160 then
		return 1
	elseif distance < 420 then
		return 2
	elseif distance < 900 then
		return 4
	end
	return 8
end

local function due(r: Rig, camPos: Vector3): boolean
	if r.fresh then
		return true
	end
	local interval = updateInterval((r.lastPos - camPos).Magnitude)
	return (frameCount + r.phase) % interval == 0
end

local function pose(r: Rig, path: TrackPath.Path, distance: number, lateral: number, speed: number, now: number, at: CFrame?)
	local dt = math.min(now - r.lastRender, 0.5)
	r.lastRender = now
	local cf = at or TrackPath.sample(path, distance, lateral) -- `at`: on the pit lane
	local frames = path.frames
	local n = #frames
	local i = (math.floor((distance % path.length) / path.spacing) % n) + 1
	local curvature = frames[i].curvature or 0
	if r.bike then
		local lateralG = speed * speed * curvature * METERS_PER_STUD / G
		cf *= CFrame.Angles(0, 0, -math.clamp(math.atan(lateralG), -r.leanMax, r.leanMax))
	end
	r.root.CFrame = cf
	r.lastPos = cf.Position
	r.fresh = false
	r.speed = speed
	local steer = math.clamp(-math.atan(r.wheelbase * curvature), -0.5, 0.5)
	for w, motor in r.motors do
		local spin = (r.spins[w] - speed * dt / r.radii[w]) % TAU
		r.spins[w] = spin
		if r.steers[w] then
			motor.Transform = CFrame.Angles(0, steer, 0) * CFrame.Angles(spin, 0, 0)
		else
			motor.Transform = CFrame.Angles(spin, 0, 0)
		end
	end
end

local function placeAt(r: Rig, cf: CFrame)
	r.root.CFrame = cf
	r.lastPos = cf.Position
	r.lastRender = os.clock()
	r.fresh = false
	r.speed = 0
end

------------------------------------------------------------------------------------------------
-- Race rivals

type RaceGhost = {
	id: string,
	rig: Rig,
	profile: Profile?,
	d: number, -- rendered distance since the start line (can be negative on the grid)
	serverD: number,
	serverAt: number,
	hasServer: boolean,
	pace: number, -- profile-time / real-time, estimated from updates
	v: number, -- rendered speed (studs/s); -1 until the first frame after the start
	accel: { number }, -- full-throttle acceleration by speed (standing start)
	cruising: boolean, -- has reached its profile speed since the start (pace estimates count)
	lateral: number,
	lane: number, -- the rival's own racing lane
	aim: number, -- lane it is steering for this frame (own lane, or a clear one when blocked)
	finished: boolean,
	gridIndex: number?,
	placed: boolean,
	started: boolean,
	stamp: number,
	-- pit stops (RaceService standings fields pit / v / team)
	pit: string?, -- nil | "Lane" | "Wait" | "Service" | "Out"
	pitV: number, -- the server's speed on the pit run (studs/s)
	pitQuiet: number, -- os.clock() until which pace estimates are skipped (just out of the pits)
	team: string?,
	hidden: boolean, -- out of range: model unparented and not posed (cullRace)
}

local raceGhosts: { [string]: RaceGhost } = {}
local raceId: number? = nil
local raceStamp = 0
local lastRaceUpdate = -math.huge
local circuit: TrackPath.Path? = nil

local function circuitPath(): TrackPath.Path
	local c = circuit
	if c then
		return c
	end
	local p = CircuitPath.get()
	circuit = p
	return p
end

local function clearRace()
	for id, g in raceGhosts do
		destroyRig(g.rig)
		raceGhosts[id] = nil
	end
end

-- Full-throttle acceleration (studs/s^2) sampled every ACCEL_STEP studs/s, once per vehicle. The
-- server's AI rivals launch from the grid on this envelope (RaceService.prepareAI) and only then
-- merge into their flying-lap SpeedProfile; the ghosts do the same, or they would leave the grid
-- at full speed and then snap back.
local accelTables: { [string]: { number } } = {}

local function accelTable(vehicleId: string): { number }
	local hit = accelTables[vehicleId]
	if hit then
		return hit
	end
	local v = Vehicles.ById[vehicleId]
	local okTop, top = pcall(VehicleSpecs.topSpeed, vehicleId)
	local topSpeed = if okTop then num(top) else nil
	local limit = if topSpeed and topSpeed > 0 then topSpeed elseif v then v.vmax else 60
	local count = math.ceil(limit * 1.2 / ACCEL_STEP) + 2
	local list: { number } = table.create(count, MIN_ACCEL)
	for k = 1, count do
		local ok, a = pcall(VehicleSpecs.envelope, vehicleId, (k - 1) * ACCEL_STEP)
		local value = if ok then num(a) else nil
		list[k] = math.max(MIN_ACCEL, value or MIN_ACCEL)
	end
	accelTables[vehicleId] = list
	return list
end

local function accelAt(list: { number }, speed: number): number
	local f = math.max(0, speed) / ACCEL_STEP
	local i = math.floor(f)
	local n = #list
	if i >= n - 1 then
		return list[n]
	end
	local a, b = list[i + 1], list[i + 2]
	return a + (b - a) * (f - i)
end

local function laneFor(id: string): number
	local h = 0
	for i = 1, #id do
		h = (h * 31 + string.byte(id, i)) % 9973
	end
	return ((h % 5) - 2) * 3.2
end

-- Profile seconds to cover `d` studs from the line (timeAt adds whole laps past the first).
local function profileTime(p: Profile, d: number): number
	return SpeedProfile.timeAt(p, d)
end

-- Rivals share five lanes, so two can end up nose to tail in the same one. Each frame, from the
-- leader back, a car that would sit within NEAR_AHEAD studs behind another one in its lane picks
-- the clearest lane instead (nearest its own on a tie), like moving off line to pass.
local LANES = { -6.4, -3.2, 0, 3.2, 6.4 }
local NEAR_AHEAD = 16 -- studs along the lap
local CLEAR_LAT = 3.4 -- studs between lane centres that count as clear
local AVOID_RATE = 1.8 -- 1/s lateral drift while dodging (LANE_RATE when settling back)
local order: { RaceGhost } = {}

local function spreadLanes()
	table.clear(order)
	for _, g in raceGhosts do
		if g.started and not g.finished then
			table.insert(order, g)
		end
	end
	table.sort(order, function(a, b)
		return a.d > b.d
	end)
	for i, g in order do
		local function clearance(lane: number): number
			local c = math.huge
			for j = i - 1, 1, -1 do
				local o = order[j]
				if o.d - g.d >= NEAR_AHEAD then
					break -- sorted: everything further up is further ahead
				end
				c = math.min(c, math.abs(o.aim - lane), math.abs(o.lateral - lane))
			end
			return c
		end
		if clearance(g.lane) >= CLEAR_LAT then
			g.aim = g.lane
		else
			local best, bestClear = g.lane, -1
			for _, lane in LANES do
				local c = math.min(clearance(lane), CLEAR_LAT * 2)
				if c > bestClear + 0.01 or (math.abs(c - bestClear) <= 0.01 and math.abs(lane - g.lane) < math.abs(best - g.lane)) then
					best, bestClear = lane, c
				end
			end
			g.aim = best
		end
	end
end

local function raceStarted(): boolean
	local s = workspace:GetAttribute("RaceState")
	return s == Races.States.Racing or s == Races.States.Finishing or s == Races.States.Results
end

local function newRaceGhost(car: { [string]: any }, path: TrackPath.Path): RaceGhost?
	local vehicle = str(car.vehicle)
	if not vehicle or not Vehicles.ById[vehicle] then
		return nil
	end
	local lane = laneFor(car.id)
	local camera = workspace.CurrentCamera
	local at = TrackPath.sample(path, num(car.distance) or 0, lane).Position
	local hidden = camera ~= nil and (at - camera.CFrame.Position).Magnitude > RACE_HIDE
	local r = spawnRig(vehicle, str(car.team), str(car.name), hidden)
	if not r then
		return nil
	end
	local ok, profile = pcall(SpeedProfile.build, path, vehicle, nil)
	r.model:SetAttribute("GhostId", car.id) -- PitCrew finds the car its crew works on by this
	return {
		id = car.id,
		rig = r,
		profile = if ok then profile else nil,
		d = num(car.distance) or 0,
		serverD = num(car.distance) or 0,
		serverAt = os.clock(),
		hasServer = false,
		pace = (Races.AI_SKILL[1] + Races.AI_SKILL[2]) / 2,
		v = -1,
		accel = accelTable(vehicle),
		cruising = false,
		lateral = lane,
		lane = lane,
		aim = lane,
		finished = false,
		gridIndex = nil,
		placed = false,
		started = false,
		stamp = 0,
		pit = nil,
		pitV = 0,
		pitQuiet = 0,
		team = str(car.team),
		hidden = hidden,
	}
end

-- How far a rival's crew have it up on the jack (studs), from its team's PitStops entry.
local function pitLift(id: string, bike: boolean): number
	local stops = ReplicatedStorage:FindFirstChild("PitStops")
	if not stops then
		return 0
	end
	for _, c in stops:GetChildren() do
		if c:GetAttribute("Ghost") == id and c:GetAttribute("State") == "Service" then
			local at = num(c:GetAttribute("At")) or 0
			local h = if bike then Tyres.BIKE_LIFT else Tyres.JACK_LIFT
			return h * Tyres.jack(workspace:GetServerTimeNow() - at)
		end
	end
	return 0
end

local function onRaceUpdate(raw: any)
	if type(raw) ~= "table" or type(raw.cars) ~= "table" then
		return
	end
	local okPath, path = pcall(circuitPath)
	if not okPath then
		return
	end
	local rid = num(raw.raceId)
	if rid ~= raceId then
		clearRace()
		raceId = rid
	end
	lastRaceUpdate = os.clock()
	raceStamp += 1
	local now = os.clock()
	local preStart = not raceStarted()
	local count = 0
	for _, car in raw.cars do
		count += 1
		if count > Races.MAX_GRID then
			break
		end
		if type(car) ~= "table" or type(car.id) ~= "string" or car.userId ~= nil then
			continue -- players drive real cars
		end
		local g = raceGhosts[car.id]
		if not g then
			g = newRaceGhost(car, path)
			if not g then
				continue
			end
			raceGhosts[car.id] = g
		end
		g.stamp = raceStamp
		local dist = num(car.distance)
		if dist then
			local p = g.profile
			local dtReal = now - g.serverAt
			local pit = str(car.pit)
			if pit then
				g.pitQuiet = now + PIT_QUIET -- its pit run says nothing about its pace on track
			end
			g.pit = pit
			g.pitV = math.max(0, num(car.v) or 0)
			if g.hasServer and p and g.cruising and not g.finished and not pit and now > g.pitQuiet and dtReal > 0.15 and dist > g.serverD then
				local observed = (profileTime(p, dist) - profileTime(p, g.serverD)) / dtReal
				if observed > 0.3 and observed < 1.6 then
					g.pace += (observed - g.pace) * 0.35
				end
			end
			g.serverD, g.serverAt, g.hasServer = dist, now, true
		end
		g.finished = car.finished == true
		local pos = num(car.pos)
		if preStart and pos then
			g.gridIndex = math.floor(pos)
		end
	end
	for id, g in raceGhosts do
		if g.stamp ~= raceStamp then
			destroyRig(g.rig)
			raceGhosts[id] = nil
		end
	end
end

local function gridStart(g: RaceGhost, path: TrackPath.Path)
	local index = g.gridIndex
	if not index then
		return
	end
	local ok, slot = pcall(CircuitPath.gridSlot, index)
	if not ok or typeof(slot) ~= "CFrame" then
		return
	end
	placeAt(g.rig, slot)
	g.placed = true
	-- distance and lateral offset of the grid box along the lap, so lights out is seamless
	local idx = TrackPath.nearest(path, slot.Position, nil)
	local f = path.frames[idx]
	local d = f.distance
	if d > path.length / 2 then
		d -= path.length
	end
	g.d = d
	g.lateral = (slot.Position - f.position):Dot(f.right)
end

local function stepRace(dt: number, now: number, camPos: Vector3)
	if next(raceGhosts) == nil then
		return
	end
	local path = circuit
	if not path then
		return
	end
	local started = raceStarted()
	local results = workspace:GetAttribute("RaceState") == Races.States.Results
	if started then
		spreadLanes()
	end
	for _, g in raceGhosts do
		local r = g.rig
		if not started then
			if not g.placed then
				gridStart(g, path)
				if not g.placed then
					-- no grid box known: wait on the line in the rival's lane
					placeAt(r, TrackPath.sample(path, g.serverD, g.lane))
					g.placed = true
				end
			end
			continue
		end
		if not g.started then
			g.started = true
			if g.gridIndex then
				g.v = 0 -- standing start from the grid box
			else
				g.d = g.serverD -- first seen mid-race: already up to speed
			end
		end
		if g.pit and not g.finished and not results then
			-- on its pit run: the server's speed down the lane, then stopped in its box for the crew
			local stopped = g.pit == "Wait" or g.pit == "Service"
			local speed = math.max(0, g.v)
			speed += (g.pitV - speed) * math.min(1, dt * PIT_SPEED_RATE)
			if stopped then
				speed = 0
				g.d += (g.serverD - g.d) * math.min(1, dt * 3)
			else
				g.d += speed * dt
				if g.hasServer then
					local aim = g.serverD + g.pitV * math.min(now - g.serverAt, 1)
					local err = aim - g.d
					if math.abs(err) > SNAP then
						g.d = aim
					else
						g.d += err * math.min(1, dt * CORRECT)
					end
				end
			end
			g.v = speed
			g.lateral += (g.lane - g.lateral) * math.min(1, dt * LANE_RATE)
			if not g.hidden and due(r, camPos) then
				local bay = PitLane.bay(g.team)
				local cf = if stopped and bay
					then bay.box
					else PitLane.pose(g.d, g.lateral, PitLane.laneLateral(bay, g.d))
				local lift = if stopped then pitLift(g.id, r.bike) else 0
				pose(r, path, g.d, g.lateral, speed, now, if lift > 0 then cf + Vector3.new(0, lift, 0) else cf)
			end
			continue
		end
		local p = g.profile
		local length = path.length
		local easing = g.finished or results
		local target = if p then SpeedProfile.speedAt(p, g.d % length) * g.pace else 40
		if easing then
			target *= COOLDOWN
		end
		-- g.v < 0: first seen mid-race, so it is already at the profile speed
		local speed = g.v
		if speed >= 0 and speed < target then
			-- launch: accelerate on the envelope until the profile takes over (after a corner the
			-- profile's own rise stays within this limit, so it only binds off the grid)
			speed = math.min(target, speed + accelAt(g.accel, speed) * g.pace * dt)
		elseif speed >= 0 and easing then
			speed = math.max(target, speed - EASE_DECEL * dt)
		else
			speed = target
		end
		if speed >= target * 0.98 then
			g.cruising = true
		end
		g.v = speed
		g.d += speed * dt
		if not easing then
			if g.hasServer then
				local aim = g.serverD + speed * math.min(now - g.serverAt, 1)
				local err = aim - g.d
				if math.abs(err) > SNAP then
					g.d = aim
				else
					g.d += err * math.min(1, dt * CORRECT)
				end
			end
		end
		local rate = if g.aim ~= g.lane then AVOID_RATE else LANE_RATE
		g.lateral += (g.aim - g.lateral) * math.min(1, dt * rate)
		if not g.hidden and due(r, camPos) then
			pose(r, path, g.d, g.lateral, speed, now)
		end
	end
end

-- Race rivals far from the camera leave the scene, like the plot ghosts past PLOT_DROP: the
-- model is unparented (nothing to render) and not posed, while its race state keeps running in
-- stepRace, so it comes back where it should be. Rivals sit on the circuit or the pit lane beside
-- it, so the lap position stands in for the pose of a hidden one.
local function cullRace(camPos: Vector3)
	local path = circuit
	if not path then
		return
	end
	for _, g in raceGhosts do
		local r = g.rig
		local at = if g.started
			then TrackPath.sample(path, g.d, g.lateral).Position
			elseif g.placed then r.lastPos
			else TrackPath.sample(path, g.serverD, g.lane).Position
		local distance = (at - camPos).Magnitude
		if g.hidden and distance < RACE_SHOW then
			g.hidden = false
			r.fresh = true -- posed on the next frame whatever the distance
			r.model.Parent = ghostFolder()
		elseif not g.hidden and distance > RACE_HIDE then
			g.hidden = true
			r.model.Parent = nil
		end
	end
end

------------------------------------------------------------------------------------------------
-- Plot AI drivers

type PlotGhost = {
	key: string,
	drivers: number, -- the cars it will have: the stagger round the lap is spread over all of them
	vehicle: string,
	teamId: string?,
	origin: CFrame,
	tier: number,
	rigs: { Rig }, -- spawned so far (one a frame, while shown)
	path: TrackPath.Path?, -- nil until its frame of work
	profile: Profile?,
	failed: boolean, -- the path or profile could not be made: no cars until the plot changes
	shown: boolean, -- within PLOT_BUILD (until past PLOT_DROP): its cars are in the scene and posed
	lapTime: number,
	epoch: number,
}

local plotGhosts: { [Instance]: PlotGhost } = {}
local scanClock = 0

-- Other players in a Grand Prix drive real cars (workspace.Vehicles, Mode "Race"), so no ghost tag
-- names them: over them floated Roblox's own overhead name instead, in another look and size. On
-- this screen only, a player's race car gets the same small tag as the AI rivals (their display
-- name, their team's plate) and the seated driver's own overhead name is hidden while they sit in
-- it; it comes back when they get out, the car goes or the race ends. Checked every PLOT_SCAN.
type PlayerTag = { tag: BillboardGui, root: BasePart, hum: Humanoid?, display: Enum.HumanoidDisplayDistanceType? }
local playerTags: { [Model]: PlayerTag } = {}

local function showName(e: PlayerTag)
	local hum, display = e.hum, e.display
	if hum and display then
		hum.DisplayDistanceType = display
	end
	e.hum, e.display = nil, nil
end

local function dropPlayerTag(model: Model)
	local e = playerTags[model]
	if e then
		playerTags[model] = nil
		showName(e)
		e.tag:Destroy()
	end
end

local function scanPlayerCars()
	local folder = workspace:FindFirstChild("Vehicles")
	local me = Players.LocalPlayer
	local seen: { [Model]: boolean } = {}
	if folder then
		for _, model in folder:GetChildren() do
			if not model:IsA("Model") or model:GetAttribute("Mode") ~= "Race" then
				continue
			end
			local userId = num(model:GetAttribute("OwnerUserId"))
			local owner = if userId then Players:GetPlayerByUserId(userId) else nil
			local root = model.PrimaryPart
			if not owner or owner == me or not root then
				continue
			end
			seen[model] = true
			local e = playerTags[model]
			if e and e.root ~= root then
				dropPlayerTag(model)
				e = nil
			end
			if not e then
				-- the chassis sits at the car's centre of mass; its pivot is the ground under the car
				local lift = TAG_LIFT + root.PivotOffset.Position.Y
				e = { tag = nameTag(root, tagText(owner.DisplayName, false), str(model:GetAttribute("TeamId")), lift), root = root, hum = nil, display = nil }
				playerTags[model] = e
			end
			local char = owner.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			local seat = if hum then hum.SeatPart else nil
			local seated = hum ~= nil and seat ~= nil and seat:IsDescendantOf(model)
			if e.hum and e.hum ~= hum then
				showName(e) -- respawned: the old character's setting goes with it
			end
			if seated and hum and not e.hum then
				e.hum, e.display = hum, hum.DisplayDistanceType
				hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
			elseif not seated and e.hum then
				showName(e)
			end
		end
	end
	for model in playerTags do
		if not seen[model] then
			dropPlayerTag(model)
		end
	end
end

-- The racer's screen (UI/RaceCalm; owner's play-test 2026-12-03: "Get rid of name tags while
-- racing"): from the grid to the flag the local driver sees no name over any car and no Roblox
-- overhead name over any other player, on foot or driving (the tower has the order). The AI
-- rivals' tags are switched off, the player tags are dropped, and every other player's humanoid
-- has its DisplayDistanceType set to None on this client only, the old value kept here and put
-- back when the race lets go (a respawned, departed or streamed-out character gets its own back
-- and is forgotten; the next scan hides whatever replaced it).
-- A spectator keeps all of it: the tags help someone on the plaza follow the race.
local calmOn = false
local hiddenNames: { [Humanoid]: Enum.HumanoidDisplayDistanceType } = {}

local function hideNames()
	local me = Players.LocalPlayer
	for _, p in Players:GetPlayers() do
		local char = if p ~= me then p.Character else nil
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hum and hiddenNames[hum] == nil then
			hiddenNames[hum] = hum.DisplayDistanceType
			hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
		end
	end
	for hum, display in hiddenNames do
		if not hum:IsDescendantOf(workspace) then
			-- respawned, left or streamed out: give the old humanoid its setting back (harmless if it
			-- is gone; right if the same one streams back in) and forget it
			hum.DisplayDistanceType = display
			hiddenNames[hum] = nil
		end
	end
end

local function showNames()
	for hum, display in hiddenNames do
		hum.DisplayDistanceType = display
	end
	table.clear(hiddenNames)
end

local function setRivalTags(on: boolean)
	for _, g in raceGhosts do
		local tag = g.rig.tag
		if tag and tag.Enabled ~= on then
			tag.Enabled = on
		end
	end
end

-- Every frame with RaceCalm.view(); `scan` on the PLOT_SCAN beat (new characters, new cars).
-- Turning calm drops the player tags first (that gives back the seated drivers' names), then hides
-- every name; turning back gives the names back and lets scanPlayerCars tag the race cars again.
local function calmStep(calm: boolean, scan: boolean)
	if calm ~= calmOn then
		calmOn = calm
		if calm then
			for model in playerTags do
				dropPlayerTag(model)
			end
			hideNames()
		else
			showNames()
			scan = true
		end
	end
	setRivalTags(not calm) -- a rival spawned on the grid comes with its tag on
	if scan then
		if calm then
			hideNames()
		else
			scanPlayerCars()
		end
	end
end

-- Rivals' name tags (the AI rivals' and other players') never pile into each other (the critic:
-- "C|ASS" where two names crossed). Every frame, nearest first: a tag stays on its own row if that
-- is clear of the tags already placed, else steps up one row (SizeOffset: its height and TAG_GAP),
-- else hides until it is clear. A tag switched off (Enabled false) is left alone and takes no room.
-- None of this runs on a racer's screen, where every tag is off (calmStep).
type TagSlot = { x0: number, y0: number, x1: number, y1: number }
local tagOrder: { { tag: BillboardGui, d: number, x: number, y: number } } = {}
local tagPlaced: { TagSlot } = {}
local function overlapsPlaced(x0: number, y0: number, x1: number, y1: number, n: number): boolean
	for i = 1, n do
		local b = tagPlaced[i]
		if x0 < b.x1 + TAG_GAP and x1 + TAG_GAP > b.x0 and y0 < b.y1 + TAG_GAP and y1 + TAG_GAP > b.y0 then
			return true
		end
	end
	return false
end

local function declutterTags(camera: Camera, camPos: Vector3)
	table.clear(tagOrder)
	for _, g in raceGhosts do
		local r = g.rig
		local tag = r.tag
		if tag and tag.Enabled and r.model.Parent ~= nil then
			local at = r.root.Position + tag.StudsOffsetWorldSpace
			local d = (at - camPos).Magnitude
			local sp = camera:WorldToScreenPoint(at)
			if d <= LABEL_DISTANCE and sp.Z > 0 then
				table.insert(tagOrder, { tag = tag, d = d, x = sp.X, y = sp.Y })
			end
		end
	end
	for _, e in playerTags do
		local tag = e.tag
		if tag.Enabled and e.root.Parent ~= nil then
			local at = e.root.Position + tag.StudsOffsetWorldSpace
			local d = (at - camPos).Magnitude
			local sp = camera:WorldToScreenPoint(at)
			if d <= LABEL_DISTANCE and sp.Z > 0 then
				table.insert(tagOrder, { tag = tag, d = d, x = sp.X, y = sp.Y })
			end
		end
	end
	table.sort(tagOrder, function(a, b)
		return a.d < b.d
	end)
	local n = 0
	for _, e in tagOrder do
		local tag = e.tag
		local w, h = tag.Size.X.Offset, tag.Size.Y.Offset
		local x0, x1 = e.x - w / 2, e.x + w / 2
		local row = -1
		-- a row up is the tag's height plus the gap: one exactly a tag's height up always came
		-- within TAG_GAP of the tag below, so a car right behind another hid its name instead of
		-- stacking (SizeOffset counts in tag heights, so the lift is a fraction over 1)
		local step = h + TAG_GAP
		for k = 0, 1 do
			local y0 = e.y - h / 2 - k * step
			if not overlapsPlaced(x0, y0, x1, y0 + h, n) then
				row = k
				break
			end
		end
		local plate = tag:FindFirstChild("Plate")
		if plate and plate:IsA("GuiObject") then
			plate.Visible = row >= 0
		end
		if row >= 0 then
			local lift = row * step / h
			if tag.SizeOffset.Y ~= lift then
				tag.SizeOffset = Vector2.new(0, lift)
			end
			n += 1
			local y0 = e.y - h / 2 - row * step
			local slot = tagPlaced[n]
			if slot then
				slot.x0, slot.y0, slot.x1, slot.y1 = x0, y0, x1, y0 + h
			else
				tagPlaced[n] = { x0 = x0, y0 = y0, x1 = x1, y1 = y0 + h }
			end
		end
	end
end

local function destroyPlot(pg: PlotGhost)
	for _, r in pg.rigs do
		destroyRig(r)
	end
	table.clear(pg.rigs)
end

-- In or out of the scene: out, its cars are unparented, not posed and not voiced; back in, they
-- are posed on the next frame whatever the distance (like the race rivals past RACE_HIDE).
local function setShown(pg: PlotGhost, show: boolean)
	pg.shown = show
	local parent = if show then ghostFolder() else nil
	for _, r in pg.rigs do
		r.model.Parent = parent
		r.fresh = true
		live[r] = if show then true else nil
	end
end

-- One piece of a plot's work: its lap path, its speed profile, or (while shown) one car. Returns
-- whether it did one. TrackPath and SpeedProfile cache theirs for the session.
local function plotWork(pg: PlotGhost): boolean
	if pg.failed then
		return false
	end
	if not pg.path then
		local ok, path = pcall(TrackPath.get, pg.origin, pg.tier)
		if ok and path then
			pg.path = path
		else
			pg.failed = true
			warn("[GhostCars] plot ghosts: " .. tostring(path))
		end
		return true
	end
	if not pg.profile then
		local ok, profile = pcall(SpeedProfile.build, pg.path :: TrackPath.Path, pg.vehicle, nil)
		if ok and type(profile) == "table" and profile.lapTime > 0 then
			pg.profile = profile
		else
			pg.failed = true
		end
		return true
	end
	if pg.shown and #pg.rigs < pg.drivers then
		local r = spawnRig(pg.vehicle, pg.teamId, nil)
		if r then
			table.insert(pg.rigs, r)
		else
			pg.failed = true
		end
		return true
	end
	return false
end

-- The per-frame budget: at most one piece of plot work a frame, shown plots first.
local function pumpPlots()
	for _, pg in plotGhosts do
		if pg.shown and plotWork(pg) then
			return
		end
	end
	for _, pg in plotGhosts do
		if not pg.shown and plotWork(pg) then
			return
		end
	end
end

local function scanPlots(camPos: Vector3)
	local content = workspace:FindFirstChild("Content")
	local plots = content and content:FindFirstChild("Plots")
	if plots then
		for _, model in plots:GetChildren() do
			local existing = plotGhosts[model]
			local drivers = math.clamp(math.floor(num(model:GetAttribute("AIDrivers")) or 0), 0, Economy.MAX_AI_DRIVERS)
			local vehicle = str(model:GetAttribute("AIVehicle"))
			local lapTime = num(model:GetAttribute("AILapTime"))
			local epoch = num(model:GetAttribute("AIEpoch"))
			local tier = num(model:GetAttribute("AITier"))
			local origin = model:GetAttribute("Origin")
			if not (drivers > 0 and vehicle and Vehicles.ById[vehicle] and lapTime and lapTime > 1 and epoch and tier and typeof(origin) == "CFrame") then
				if existing then
					destroyPlot(existing)
					plotGhosts[model] = nil
				end
				continue
			end
			local distance = (origin.Position - camPos).Magnitude
			local key = string.format("%d|%s|%s|%.3f|%.3f", drivers, vehicle :: string, tostring(tier), epoch :: number, lapTime :: number)
			if existing and (existing.key ~= key or distance > PLOT_FORGET) then
				destroyPlot(existing)
				plotGhosts[model] = nil
				existing = nil
			end
			if not existing then
				if distance >= PLOT_WARM then
					continue
				end
				local pg: PlotGhost = {
					key = key,
					drivers = drivers,
					vehicle = vehicle :: string,
					teamId = str(model:GetAttribute("TeamId")),
					origin = origin,
					tier = tier :: number,
					rigs = {},
					path = nil,
					profile = nil,
					failed = false,
					shown = false,
					lapTime = lapTime :: number,
					epoch = epoch :: number,
				}
				plotGhosts[model] = pg
				existing = pg
			end
			local pg = existing :: PlotGhost
			if pg.shown and distance > PLOT_DROP then
				setShown(pg, false)
			elseif not pg.shown and distance < PLOT_BUILD then
				setShown(pg, true)
			end
		end
	end
	for model, pg in plotGhosts do
		if not model.Parent then
			destroyPlot(pg)
			plotGhosts[model] = nil
		end
	end
end

local function stepPlots(serverNow: number, now: number, camPos: Vector3)
	for _, pg in plotGhosts do
		local rigs = pg.rigs
		local path, profile = pg.path, pg.profile
		if not pg.shown or #rigs == 0 or not (path and profile) then
			continue
		end
		local n = pg.drivers -- the final count, so the cars already out keep their places as the rest arrive
		local scale = profile.lapTime / pg.lapTime
		local laps = (serverNow - pg.epoch) / pg.lapTime
		for k, r in rigs do
			if due(r, camPos) then
				-- driver k runs Economy.aiStagger(k, n) of a lap ahead (AIDrivers pays on the same clock)
				local frac = laps + Economy.aiStagger(k, n)
				frac -= math.floor(frac)
				local d = SpeedProfile.distanceAt(profile, frac * profile.lapTime)
				local speed = SpeedProfile.speedAt(profile, d) * scale
				pose(r, path, d, 0, speed, now)
			end
		end
	end
end

------------------------------------------------------------------------------------------------

local function step(dt: number)
	frameCount += 1
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local camPos = camera.CFrame.Position
	local now = os.clock()
	local scanned = false
	scanClock -= dt
	if scanClock <= 0 then
		scanClock = PLOT_SCAN
		scanPlots(camPos)
		if next(raceGhosts) ~= nil and now - lastRaceUpdate > STALE and not raceStarted() then
			clearRace()
		end
		cullRace(camPos)
		scanned = true
	end
	calmStep(RaceCalm.view(), scanned)
	stepRace(dt, now, camPos)
	if not calmOn and (next(raceGhosts) ~= nil or next(playerTags) ~= nil) then
		declutterTags(camera, camPos)
	end
	pumpPlots() -- before stepPlots: a car spawned this frame is posed this frame
	stepPlots(workspace:GetServerTimeNow(), now, camPos)
end

function GhostCars.init()
	ghostFolder()
	Net.event("RaceUpdate").OnClientEvent:Connect(function(raw: any)
		local ok, err = pcall(onRaceUpdate, raw)
		if not ok then
			warn("[GhostCars] RaceUpdate: " .. tostring(err))
		end
	end)
	workspace:GetAttributeChangedSignal("RaceState"):Connect(function()
		local s = workspace:GetAttribute("RaceState")
		if s == Races.States.Idle or s == Races.States.Open then
			clearRace()
		end
	end)
	RunService.PreRender:Connect(function(dt: number)
		local ok, err = pcall(step, dt)
		if not ok then
			warn("[GhostCars] " .. tostring(err))
		end
	end)
end

-- Every ghost on screen (VehicleFX gives the nearest ones an engine voice): its model, the Root
-- that carries its pose, its vehicle id and the speed it was last posed at (studs/s).
function GhostCars.forEach(fn: (model: Model, root: BasePart, vehicleId: string, speed: number) -> ())
	for r in live do
		fn(r.model, r.root, r.vehicleId, r.speed)
	end
end

-- Number of ghost models currently on screen (debugging / tests).
function GhostCars.count(): number
	local n = 0
	for _ in raceGhosts do
		n += 1
	end
	for _, pg in plotGhosts do
		if pg.shown then
			n += #pg.rigs
		end
	end
	return n
end

return GhostCars
