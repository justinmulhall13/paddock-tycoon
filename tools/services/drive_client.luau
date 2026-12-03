--!nocheck
-- The driver's client at speed (Controllers/DriveController onStep and safetyNet): the REAL
-- controller, with a fake car, a recording sim and a fake clock. From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/drive_client.luau -a "$(cat src/client/Controllers/DriveController.luau)"
--
-- Checks:
--   1. The safety net lifts a car out of a streaming hole at 150 studs/s: it keeps its speed and
--      the sim is resynced to it (Sim.resync), never reset to first gear with the wheels stopped.
--   2. A car moved more than the teleport distance while still moving fast is resynced; a stopped
--      one is reset. A NaN force stops the car and resets the sim.
--   3. While Roblox pauses the player's physics for streaming (GameplayPaused) no force is written
--      and the sim is not stepped; on resume the sim is resynced to the car's real velocity once,
--      and stepping carries on.
--   4. Free roam over 60 studs/s: the client asks to stream the world ahead of the car itself
--      (RequestStreamAroundAsync, one at a time, at most every 0.3 s), ahead along its velocity;
--      not when slow, and not on the plot.
--   5. A free-roam flyer gets the flight zone's sides (sim edge = Island.FLIGHT_HALF); on a plot or
--      before the island is ready it has none.
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Island = require("../../src/shared/Config/Island")
local Circuit = require("../../src/shared/Config/Circuit")
local World = require("../../src/shared/Config/World")

local USAGE = 'luau tools/services/drive_client.luau -a "$(cat src/client/Controllers/DriveController.luau)"'
local HOOK = "DriveController._test = { onStep = onStep, safetyNet = safetyNet, "
	.. "setCurrent = function(s) current = s end, "
	.. "setIsland = function(m) islandMods = m; islandTried = true end }"
local source = SvcLoad.source((...), "DriveController", USAGE, HOOK)
local C = SvcLoad.checker("drive_client")
local check = C.check
local V3 = Shim.Vector3
local CF = Shim.CFrame

local sched = SvcLoad.sched()
local attrs = { IslandReady = true }
local workspaceMock = {
	Gravity = 196.2,
	StreamingEnabled = true,
	GetAttribute = function(_, k)
		return attrs[k]
	end,
	Raycast = function()
		return nil
	end,
}
local requests = {} -- { at, timeout, t }
local player = {
	GameplayPaused = false,
	GetAttribute = function()
		return nil
	end,
	RequestStreamAroundAsync = function(_, at, timeout)
		table.insert(requests, { at = at, timeout = timeout, t = sched.now })
		sched.task.wait(0.5) -- the world takes half a second to come in
	end,
}
local stub = setmetatable({}, {
	__index = function()
		return function() end
	end,
})
local DriveInput = setmetatable({
	read = function()
		return { throttle = 1, brake = 0, steer = 0, handbrake = false, hold = false, shiftUp = false, shiftDown = false, pitch = 0, lift = 0 }
	end,
}, {
	__index = function()
		return function() end
	end,
})
local DevAutopilot = setmetatable({
	active = function()
		return false
	end,
}, {
	__index = function()
		return function() end
	end,
})
local CircuitPath = {
	SURFACE_Y = 1,
	contains = function()
		return false
	end,
}
local DriveController = SvcLoad.load(source, "DriveController", {
	sched = sched,
	stubs = {
		["Shared.Config.Vehicles"] = {},
		["Shared.Config.Circuit"] = Circuit,
		["Shared.Config.World"] = World,
		["Shared.Vehicle.VehicleSpecs"] = { METERS_PER_STUD = 0.448 },
		["Shared.Vehicle.VehiclePhysics"] = {},
		["Shared.Track.TrackPath"] = {},
		["Shared.Track.CircuitPath"] = CircuitPath,
		["Shared.Net.Net"] = stub,
		["Shared.Util.Format"] = {},
		["Services.DriveInput"] = DriveInput,
		["Services.DriveCamera"] = stub,
		["Services.VehicleFX"] = stub,
		["Services.DevAutopilot"] = DevAutopilot,
	},
	services = {
		Players = { LocalPlayer = player },
	},
	globals = {
		workspace = workspaceMock,
		RaycastParams = {
			new = function()
				return {}
			end,
		},
	},
	quiet = true,
})
local T = DriveController._test
-- the island as the controller loads it: flat ground at y 0, no roads, no water
T.setIsland({
	config = Island,
	shape = {
		ready = function()
			return true
		end,
		height = function()
			return 0
		end,
		isWater = function()
			return false
		end,
	},
	roads = {
		nearest = function()
			return nil
		end,
	},
})

-- A recording sim: step returns `nextForce` (a NaN one when asked)
local function newSim()
	local sim = {
		telemetry = { grounded = 4, gear = 6, altitude = 0 },
		steps = 0,
		resets = 0,
		resyncs = {},
		nextForce = V3.new(0, 1000, 0),
	}
	function sim.step(self)
		self.steps += 1
		return self.nextForce, V3.new(0, 0, 0)
	end
	function sim.reset(self)
		self.resets += 1
	end
	function sim.resync(self, body)
		table.insert(self.resyncs, { velocity = body.velocity, position = body.cframe.Position })
	end
	function sim.setGripScale() end
	function sim.setAssists() end
	function sim.setGearbox() end
	function sim.setFlight() end
	return sim
end

-- A car on flat ground at (x, y, z) moving at `vel` (heading -z), in `mode`
local function newSession(mode, x, y, z, vel)
	local chassis = {
		Parent = true,
		Anchored = false,
		AssemblyAngularVelocity = V3.new(0, 0, 0),
		AssemblyMass = 100,
	}
	local function place(p)
		chassis.CFrame = CF.new(p.X, p.Y, p.Z)
		chassis.Position = p
		chassis.AssemblyCenterOfMass = p
	end
	place(V3.new(x, y, z))
	chassis.AssemblyLinearVelocity = vel
	local modelAttrs = { Mode = mode }
	local model = {
		GetAttribute = function(_, k)
			return modelAttrs[k]
		end,
		GetPivot = function()
			return chassis.CFrame
		end,
		PivotTo = function(_, cf)
			place(cf.Position)
		end,
	}
	local s = {
		model = model,
		chassis = chassis,
		seat = {},
		force = { Parent = true, Force = V3.new(0, 0, 0) },
		torque = { Parent = true, Torque = V3.new(0, 0, 0) },
		spec = { kind = "Car", cogHeight = 0.45 },
		vehicle = { id = "F1" },
		sim = newSim(),
		hold = false,
		flying = false,
		canFly = false,
		heli = false,
		airborne = false,
		lastPos = chassis.Position,
		conns = {},
		roam = mode == "Roam",
		rest = 1,
		slope = 0,
		hillOn = false,
		hillAir = 0,
		brakeDown = false,
		brakeFresh = false,
		brakeHeldFor = 0,
		netAge = 0,
		ceilAge = 0,
		resetting = false,
		resetToken = 0,
		paused = false,
		streamAt = -math.huge,
		streaming = false,
		place = place,
	}
	T.setCurrent(s)
	return s
end

-- frames at 60 fps on the fake clock (the car moves with its velocity)
local function drive(s, seconds)
	local n = math.floor(seconds * 60 + 0.5)
	for _ = 1, n do
		sched.advance(1 / 60)
		local c = s.chassis
		if not player.GameplayPaused then
			s.place(c.Position + c.AssemblyLinearVelocity / 60)
		end
		T.onStep(1 / 60)
	end
end

------------------------------------------------------------------------------------------------
-- 1. the safety net at speed: lifted, speed kept, sim resynced (not reset)
do
	local s = newSession("Roam", 2000, -10, 0, V3.new(150, -20, 0))
	s.sim.telemetry.grounded = 0
	T.safetyNet(s)
	local c = s.chassis
	check(c.Position.Y > 0, "safety net: lifted out of the hole (y %.1f)", c.Position.Y)
	check(c.AssemblyLinearVelocity.X == 150 and c.AssemblyLinearVelocity.Y == 0, "safety net: keeps its speed, stops falling (%s)", tostring(c.AssemblyLinearVelocity))
	check(#s.sim.resyncs == 1 and s.sim.resets == 0, "safety net: the sim resynced to the car (%d resyncs, %d resets)", #s.sim.resyncs, s.sim.resets)
	local r = s.sim.resyncs[1]
	check(r ~= nil and r.velocity.X == 150 and r.position.Y > 0, "safety net: resynced to the lifted car at 150 studs/s (%s)", tostring(r and r.velocity))
	check(s.lastPos == c.Position, "safety net: the teleport check starts from the lifted spot")
end

------------------------------------------------------------------------------------------------
-- 2. a snap while moving: resync; while stopped: reset; a NaN force: stop and reset
do
	local s = newSession("Plot", 0, 2, 3000, V3.new(0, 0, -150))
	drive(s, 0.1)
	local steps = s.sim.steps
	check(steps == 6 and #s.sim.resyncs == 0 and s.sim.resets == 0, "fixture: six plain steps (%d, %d, %d)", steps, #s.sim.resyncs, s.sim.resets)
	s.lastPos = s.chassis.Position + V3.new(0, 0, 500)
	drive(s, 1 / 60)
	check(#s.sim.resyncs == 1 and s.sim.resets == 0, "a 500-stud snap at 150 studs/s: resynced, not reset (%d, %d)", #s.sim.resyncs, s.sim.resets)
	s.chassis.AssemblyLinearVelocity = V3.new(0, 0, 0)
	s.lastPos = s.chassis.Position + V3.new(0, 0, 500)
	drive(s, 1 / 60)
	check(#s.sim.resyncs == 1 and s.sim.resets == 1, "a 500-stud snap standing still: reset (%d, %d)", #s.sim.resyncs, s.sim.resets)
	s.chassis.AssemblyLinearVelocity = V3.new(0, 0, -150)
	s.sim.nextForce = V3.new(0 / 0, 0, 0)
	drive(s, 1 / 60)
	local v = s.chassis.AssemblyLinearVelocity
	check(s.sim.resets == 2 and v.Magnitude == 0, "a NaN force: stopped and reset (%d resets, %s)", s.sim.resets, tostring(v))
	check(s.force.Force.Magnitude == 0, "a NaN force: no force written")
end

------------------------------------------------------------------------------------------------
-- 3. a streaming pause: forces held at zero, no steps; on resume one resync and steps again
do
	local s = newSession("Roam", 2000, 2, 0, V3.new(150, 0, 0))
	drive(s, 0.2)
	check(s.force.Force.Magnitude > 0, "fixture: a force written while driving")
	local steps = s.sim.steps
	player.GameplayPaused = true
	s.chassis.AssemblyLinearVelocity = V3.new(0, 0, 0) -- Roblox holds the car
	drive(s, 1)
	check(s.sim.steps == steps, "paused: the sim stepped %d times while the car was held", s.sim.steps - steps)
	check(s.force.Force.Magnitude == 0 and s.torque.Torque.Magnitude == 0, "paused: forces held at zero (%s)", tostring(s.force.Force))
	check(#s.sim.resyncs == 0, "paused: no resync yet")
	player.GameplayPaused = false
	s.chassis.AssemblyLinearVelocity = V3.new(140, 0, 0) -- released with its speed
	drive(s, 0.5)
	check(#s.sim.resyncs == 1 and s.sim.resyncs[1].velocity.X == 140, "resumed: one resync to the car's real velocity (%d)", #s.sim.resyncs)
	check(s.sim.resets == 0, "resumed: never reset (%d)", s.sim.resets)
	check(s.sim.steps == steps + 30, "resumed: steps again (%d)", s.sim.steps - steps)
	check(s.force.Force.Magnitude > 0, "resumed: forces written again")
end

------------------------------------------------------------------------------------------------
-- 4. stream ahead in free roam at speed
do
	table.clear(requests)
	local s = newSession("Roam", 2000, 2, 0, V3.new(150, 0, 0))
	sched.advance(5) -- (clear of the last session's requests)
	table.clear(requests)
	local t0 = sched.now
	drive(s, 3)
	sched.advance(1)
	check(#requests >= 4 and #requests <= 6, "roam at 150 studs/s: %d stream-ahead requests in 3 s (one at a time, each taking 0.5 s)", #requests)
	local r = requests[1]
	-- 256 / 150 + 0.5 = 2.2 s of travel ahead: 330 studs
	check(r ~= nil and r.t - t0 < 0.05, "roam: the first request at once (%.2f s)", r and r.t - t0 or -1)
	if r then
		local ahead = r.at.X - 2000
		check(ahead > 320 and ahead < 345 and math.abs(r.at.Z) < 1e-6, "roam: asks 2.2 s of travel ahead along its velocity (%.1f studs)", ahead)
		check(r.timeout <= 3, "roam: a short timeout (%s)", tostring(r.timeout))
	end
	local gaps = math.huge
	for i = 2, #requests do
		gaps = math.min(gaps, requests[i].t - requests[i - 1].t)
	end
	check(gaps >= 0.3 - 1e-6, "roam: requests at least 0.3 s apart (%.2f)", gaps)
	table.clear(requests)
	s.chassis.AssemblyLinearVelocity = V3.new(40, 0, 0)
	drive(s, 2)
	check(#requests == 0, "roam at 40 studs/s: no stream-ahead (%d)", #requests)
	local p = newSession("Plot", 0, 2, 3000, V3.new(0, 0, -150))
	drive(p, 2)
	check(#requests == 0, "on the plot: no stream-ahead (%d)", #requests)
	T.setCurrent(nil)
end

------------------------------------------------------------------------------------------------
-- 5. the flight zone's sides for a free-roam flyer
do
	local s = newSession("Roam", 2000, 200, 0, V3.new(0, 0, -100))
	s.canFly, s.flying = true, true
	drive(s, 0.2)
	check(s.sim.edge == Island.FLIGHT_HALF, "roam flyer: the sides at FLIGHT_HALF (%s)", tostring(s.sim.edge))
	local p = newSession("Plot", 0, 200, 3000, V3.new(0, 0, -100))
	p.canFly, p.flying = true, true
	drive(p, 0.2)
	check(p.sim.edge == math.huge, "plot flyer: no sides (%s)", tostring(p.sim.edge))
	attrs.IslandReady = nil
	local q = newSession("Roam", 2000, 200, 0, V3.new(0, 0, -100))
	q.canFly, q.flying = true, true
	drive(q, 0.2)
	check(q.sim.edge == math.huge, "before the island is ready: no sides (%s)", tostring(q.sim.edge))
	attrs.IslandReady = true
	T.setCurrent(nil)
end

check(#sched.errors == 0, "task errors: %s", table.concat(sched.errors, "; "))
C.finish()
