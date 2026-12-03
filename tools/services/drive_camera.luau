--!nocheck
-- The chase camera at speed (Controllers/DriveCamera): the REAL camera, its render step driven by
-- hand with a GP-1 Champion running straight at 185 studs/s on flat ground, then the Apex
-- Hypercar (the fastest car since 2026-12-03) at its 200. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/drive_camera.luau -a "$(cat src/client/Controllers/DriveCamera.luau)"
--
-- What the player sees is the car's place on screen: the angle between the lens's view and the
-- line to the car. A spring on world positions trails a moving car by about v x T, and that lag
-- changes with the frame time, so the car moved on screen whenever the frame rate did.
-- Checks:
--   1. The lens trails the car by the same distance at 30, 60 and 144 fps.
--   2. Frame times alternating 1/60 and 1/40 s: the car holds still on screen (it shimmered).
--   3. One 0.25 s hitch: the car does not jump on screen afterwards (the view popped about 3
--      degrees and settled over five frames).
--   4. Both chase views (Chase and Far), for both cars.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")

local USAGE = 'luau tools/services/drive_camera.luau -a "$(cat src/client/Controllers/DriveCamera.luau)"'
local source = SvcLoad.source((...), "DriveCamera", USAGE, nil)
local C = SvcLoad.checker("drive_camera")
local check = C.check
local V3 = Shim.Vector3
local CF = Shim.CFrame

local sched = SvcLoad.sched()
local cam = { CFrame = CF.new(0, 6, 30), FieldOfView = 70, CameraType = "Custom" }
local workspaceMock = {
	CurrentCamera = cam,
	Raycast = function()
		return nil
	end,
	FindFirstChild = function()
		return nil
	end,
}
local bound = nil
local RunService = {
	BindToRenderStep = function(_, _, _, fn)
		bound = fn
	end,
	UnbindFromRenderStep = function()
		bound = nil
	end,
}
local stub = setmetatable({}, {
	__index = function()
		return function()
			return 0
		end
	end,
})
local VehicleSpecs = {
	find = function()
		return { kind = "Car" }
	end,
}
-- Enum.RenderPriority.Camera.Value is a number in Roblox
local Enum = setmetatable({
	RenderPriority = { Camera = { Value = 200 } },
}, { __index = SvcLoad.Enum })
-- no speed shake (math.noise), so only the follow is measured
local mathNoShake = setmetatable({
	noise = function()
		return 0
	end,
}, { __index = math })
local DriveCamera = SvcLoad.load(source, "DriveCamera", {
	sched = sched,
	stubs = {
		["Shared.Vehicle.VehicleSpecs"] = VehicleSpecs,
		["Services.DriveInput"] = stub,
	},
	services = {
		Players = { LocalPlayer = { Character = nil } },
		RunService = RunService,
	},
	globals = {
		workspace = workspaceMock,
		RaycastParams = {
			new = function()
				return {}
			end,
		},
		Enum = Enum,
		math = mathNoShake,
	},
	quiet = true,
})

local SPEED = 185
local VEHICLE = "F1Champion"
-- the car's chassis (17 long x 0.9, the GP-1 Champion's and the Hypercar's), running along -z at SPEED
local chassis = {
	Parent = true,
	Size = V3.new(2.2, 0.7, 17 * 0.9),
	AssemblyLinearVelocity = V3.new(0, 0, -SPEED),
	AssemblyAngularVelocity = V3.new(0, 0, 0),
}
local carZ = 0
local function placeCar()
	chassis.CFrame = CF.new(0, 1, carZ)
	chassis.Position = chassis.CFrame.Position
end
placeCar()
local model = {
	GetAttribute = function(_, k)
		return if k == "VehicleId" then VEHICLE else nil
	end,
}

-- one render frame of dt: the car moves on, then the camera updates
local function render(dt)
	carZ -= SPEED * dt
	placeCar()
	bound(dt)
end

-- the car's angle off the view's centre (degrees) and the lens's distance behind it (studs)
local function onScreen()
	local cf = cam.CFrame
	local to = chassis.Position - cf.Position
	local d = to.Unit
	local c = math.clamp(d:Dot(cf.LookVector), -1, 1)
	return math.deg(math.acos(c)), cf.Position.Z - chassis.Position.Z
end

local function run(mode)
	DriveCamera.setMode(mode)
	carZ = 0
	placeCar()
	cam.CFrame = CF.new(0, 6, 30)
	chassis.AssemblyLinearVelocity = V3.new(0, 0, -SPEED)
	DriveCamera.start(model, chassis, nil, SPEED - 1, false)
	check(bound ~= nil, "%s: bound its render step", mode)
	if not bound then
		return
	end
	-- 1. the same trail at 30, 60 and 144 fps
	local trail = {}
	for _, fps in { 30, 60, 144 } do
		for _ = 1, fps * 2 do
			render(1 / fps)
		end
		local _, back = onScreen()
		trail[fps] = back
	end
	local spread = math.max(trail[30], trail[60], trail[144]) - math.min(trail[30], trail[60], trail[144])
	check(spread < 0.05, "%s: the lens trails the car by %.2f / %.2f / %.2f studs at 30 / 60 / 144 fps", mode, trail[30], trail[60], trail[144])

	-- 2. frame times alternating 1/60 and 1/40
	for _ = 1, 120 do
		render(1 / 60)
	end
	local lo, hi = math.huge, -math.huge
	for i = 1, 120 do
		render(if i % 2 == 0 then 1 / 40 else 1 / 60)
		if i > 20 then
			local a = onScreen()
			lo, hi = math.min(lo, a), math.max(hi, a)
		end
	end
	check(hi - lo < 0.01, "%s: uneven frames move the car %.3f degrees on screen", mode, hi - lo)

	-- 3. one 0.25 s hitch
	for _ = 1, 120 do
		render(1 / 60)
	end
	local a0 = onScreen()
	render(0.25)
	local worst = 0
	for i = 0, 10 do
		if i > 0 then
			render(1 / 60)
		end
		worst = math.max(worst, math.abs(onScreen() - a0))
	end
	check(worst < 0.05, "%s: after a 0.25 s hitch the car jumps %.2f degrees on screen", mode, worst)
	print(string.format("%s %s at %d: trail %.2f / %.2f / %.2f studs at 30 / 60 / 144 fps, uneven frames %.3f degrees, hitch %.2f degrees", VEHICLE, mode, SPEED, trail[30], trail[60], trail[144], hi - lo, worst))
	DriveCamera.stop()
end

run("Chase")
run("Far")
SPEED, VEHICLE = 200, "Hypercar"
run("Chase")
run("Far")

check(#sched.errors == 0, "task errors: %s", table.concat(sched.errors, "; "))
C.finish()
