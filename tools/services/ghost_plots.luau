--!nocheck
-- Plot AI ghosts while you drive past the plots (Controllers/GhostCars; outdoor audit PERF-5,
-- 2026-12-02): the REAL controller with stand-ins for TrackPath, SpeedProfile and the car
-- template, so every lap path worked out, speed profile built and car cloned is counted per
-- frame. From the repo root (tools/test_services.sh runs every service test):
--
--   luau tools/services/ghost_plots.luau -a "$(cat src/client/Controllers/GhostCars.luau)"
--
-- The world: plots at x = -680, 0, 680 and z = +-680 (World.luau), every one owned with five AI
-- drivers. The camera drives the promenade road (z = 407) west from x = 2000 to -1000 at 185
-- studs/s, 60 frames a second, then back east. Checks:
--   G1 the per-frame budget: at most one piece of plot work in any frame (a new lap path, a new
--      speed profile or one car clone); the old code did the path, the profile and all five
--      clones in the one frame a plot came within 900 studs
--   G2 the drive back east (from x = -1000 to 1500) clones no car: the cars past 1000 studs leave the scene and come back
--      (the old code destroyed them at 1000 and cloned them all again)
--   G3 a plot in range shows all its cars within a few frames; every car in the scene is posed
--      in the frame it arrives (never a frame at the world origin); the cars keep the stagger of
--      the final count (Economy.aiStagger(k, 5)) while the rest are still arriving
--   G4 past 1000 studs a plot's cars are out of the scene, not posed and not voiced (forEach);
--      within 900 they are back, the same models, posed that frame
--   G5 past 1800 studs, a change of the AI attributes, or a removed plot: the cars are destroyed
--      (a change rebuilds them one a frame); count() is the cars in the scene
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3, CFrame = Shim.Vector3, Shim.CFrame
local Economy = require("../../src/shared/Config/Economy")

local USAGE = 'luau tools/services/ghost_plots.luau -a "$(cat src/client/Controllers/GhostCars.luau)"'
local HOOK = "GhostCars._test = { step = step, plotGhosts = plotGhosts, prepared = prepared }"
local source = SvcLoad.source((...), "GhostCars", USAGE, HOOK)
local C = SvcLoad.checker("ghost_plots")
local check = C.check

local sched = SvcLoad.sched()
local FPS = 60
local DT = 1 / FPS

-- work done this frame
local work = { paths = 0, profiles = 0, clones = 0, destroys = 0 }
local function resetWork()
	work.paths, work.profiles, work.clones, work.destroys = 0, 0, 0, 0
end
local total = { clones = 0 }

-- TrackPath / SpeedProfile stand-ins with the real ones' session caches: only a first build counts
local pathCache = {}
local TrackPath = {}
function TrackPath.get(origin, tier)
	local p = origin.Position
	local k = ("%d,%d,%d"):format(p.X, p.Z, tier)
	local path = pathCache[k]
	if not path then
		work.paths += 1
		local frames = {}
		for i = 1, 100 do
			frames[i] = { curvature = 0 }
		end
		path = { length = 1000, spacing = 10, frames = frames, origin = p }
		pathCache[k] = path
	end
	return path
end
function TrackPath.sample(path, d, _lateral)
	return CFrame.new(path.origin.X + (d % path.length), 0, path.origin.Z)
end
local profileCache = {}
local SpeedProfile = {}
function SpeedProfile.build(path, vehicle)
	profileCache[path] = profileCache[path] or {}
	local p = profileCache[path][vehicle]
	if not p then
		work.profiles += 1
		p = { lapTime = 50, path = path }
		profileCache[path][vehicle] = p
	end
	return p
end
function SpeedProfile.distanceAt(p, t)
	return t / p.lapTime * p.path.length
end
function SpeedProfile.speedAt(_p, _d)
	return 20
end

-- mock instances
local function inst(class, fields)
	local o = fields or {}
	o.ClassName = class
	o.attrs = o.attrs or {}
	o.GetAttribute = function(self, k)
		return self.attrs[k]
	end
	o.SetAttribute = function(self, k, v)
		self.attrs[k] = v
	end
	o.GetChildren = function(self)
		return self.children or {}
	end
	o.FindFirstChild = function(self, n)
		for _, c in self.children or {} do
			if c.Name == n then
				return c
			end
		end
		return nil
	end
	return o
end

local models = {} -- every car model cloned
local template = inst("Model", { Name = "Ghost_F1" })
template.Clone = function()
	work.clones += 1
	total.clones += 1
	local root = inst("Part", { Name = "Root", children = {} })
	local m = inst("Model", { Name = "Ghost_F1", PrimaryPart = root, destroyed = false })
	m.Destroy = function(self)
		work.destroys += 1
		self.destroyed = true
		self.Parent = nil
	end
	table.insert(models, m)
	return m
end

local plotsFolder = inst("Folder", { Name = "Plots", children = {} })
local content = inst("Folder", { Name = "Content", children = { plotsFolder } })
plotsFolder.Parent = content

local camera = { CFrame = CFrame.new(2000, 20, 407) }
local wsAttrs = {}
local workspaceMock = {
	CurrentCamera = camera,
	FindFirstChild = function(_, n)
		return if n == "Content" then content else nil
	end,
	GetServerTimeNow = function()
		return sched.now
	end,
	GetAttribute = function(_, k)
		return wsAttrs[k]
	end,
	GetAttributeChangedSignal = function()
		return SvcLoad.signal(sched)
	end,
}
content.Parent = workspaceMock

local cfMeta = getmetatable(CFrame.new())
local function typeofMock(v)
	if type(v) == "table" and getmetatable(v) == cfMeta then
		return "CFrame"
	end
	return type(v)
end

local Color3 = {
	fromRGB = function(r, g, b)
		return { r = r, g = g, b = b }
	end,
	fromHex = function(h)
		return { hex = h }
	end,
}

local GhostCars = SvcLoad.load(source, "GhostCars", {
	sched = sched,
	stubs = {
		["Shared.Config.Vehicles"] = { ById = { F1 = { id = "F1", seat = "Car", length = 17, asset = "F1" } } },
		["Shared.Config.Economy"] = Economy,
		["Shared.Config.Teams"] = { ById = {} },
		["Shared.Config.Races"] = { States = { Idle = "Idle", Open = "Open", Results = "Results" } },
		["Shared.Util.Geometry"] = {},
		["Shared.Track.TrackPath"] = TrackPath,
		["Shared.Track.CircuitPath"] = {},
		["Shared.Track.PitLane"] = {},
		["Shared.Config.Tyres"] = {},
		["Shared.Track.SpeedProfile"] = SpeedProfile,
		["Shared.Vehicle.VehicleSpecs"] = {
			get = function()
				return nil
			end,
		},
		["Shared.Vehicle.BodyKit"] = { paint = function() end, DEFAULT_ACCENT = {} },
		["Shared.Net.Net"] = {
			event = function()
				return { OnClientEvent = SvcLoad.signal(sched) }
			end,
		},
		[".UI.Kit"] = { Colors = {} },
		-- nobody racing: the plot ghosts are what this test is about
		[".UI.RaceCalm"] = { view = function()
			return false
		end },
	},
	services = {
		RunService = { PreRender = SvcLoad.signal(sched) },
		TextService = {},
	},
	globals = {
		workspace = workspaceMock,
		typeof = typeofMock,
		Color3 = Color3,
		Instance = {
			new = function(cls)
				return inst(cls, { children = {} })
			end,
		},
	},
	quiet = true,
})
local T = GhostCars._test
T.prepared.F1 = template

-- every plot owned, five drivers, staggered tiers
local plots = {}
local tierOf = 0
for _, z in { 680, -680 } do
	for _, x in { 680, 0, -680 } do
		local m = inst("Model", { Name = ("Plot_%d_%d"):format(x, z) })
		m.attrs = {
			AIDrivers = 5,
			AIVehicle = "F1",
			AILapTime = 40,
			AIEpoch = 100,
			AITier = tierOf % 5,
			TeamId = "Red",
			Origin = CFrame.new(x, 0, z),
		}
		tierOf += 1
		m.Parent = plotsFolder
		table.insert(plotsFolder.children, m)
		plots[m.Name] = m
	end
end

local function inScene(m)
	return m.Parent ~= nil and not m.destroyed
end

-- one frame: the controller's PreRender step, then the frame's checks
local worst = { work = 0, at = "" }
local unposed = 0
local stagger = 0
local function frame(label)
	resetWork()
	sched.now += DT
	T.step(DT)
	local w = work.paths + work.profiles + work.clones
	if w > worst.work then
		worst.work, worst.at = w, ("%s (paths %d, profiles %d, clones %d)"):format(label, work.paths, work.profiles, work.clones)
	end
	-- every car in the scene is posed (fresh cleared) by the end of its frame; the stagger of the
	-- final count holds for the cars out so far
	for _, pg in T.plotGhosts do
		for k, r in pg.rigs do
			if inScene(r.model) and r.fresh then
				unposed += 1
			end
			if inScene(r.model) and r.lastRender == sched.now then -- posed this frame
				local laps = (sched.now - pg.epoch) / pg.lapTime
				local frac = laps + Economy.aiStagger(k, 5)
				frac -= math.floor(frac)
				local want = pg.path.origin.X + frac * 1000 -- the stand-ins' path along +X
				if math.abs(r.lastPos.X - want) > 1e-6 and math.abs(math.abs(r.lastPos.X - want) - 1000) > 1e-6 then
					stagger += 1
				end
			end
		end
	end
end

local function driveTo(x1, label)
	local p = camera.CFrame.Position
	local x0 = p.X
	local dir = if x1 > x0 then 1 else -1
	local x = x0
	while (x1 - x) * dir > 0 do
		x += dir * 185 * DT
		if (x1 - x) * dir < 0 then
			x = x1
		end
		camera.CFrame = CFrame.new(x, p.Y, p.Z)
		frame(("%s x = %.0f"):format(label, x))
	end
end

local function rigsOf(m)
	local pg = T.plotGhosts[m]
	return if pg then pg.rigs else {}
end

-- G1, G3: the drive west (to x = -1000: the East plot is 1700 studs behind, out of the scene)
sched.now = 1000
driveTo(-1000, "west")
check(worst.work <= 1, ("G1 at most one piece of plot work a frame driving west (worst %d at %s)"):format(worst.work, worst.at))
check(unposed == 0, ("G3 every car in the scene is posed in the frame it arrives (%d frames left one unposed)"):format(unposed))
check(stagger == 0, ("G3 every car keeps the stagger of the final five (%d off)"):format(stagger))
local westClones = total.clones
check(westClones == 15, ("G3 the three plots by the road cloned five cars each, once (%d)"):format(westClones))

-- G4: the East plot (x = 680) is past 1000 by now: out of the scene, not voiced
local e = plots["Plot_680_680"]
local eRigs = table.clone(rigsOf(e))
check(#eRigs == 5, ("G4 the East plot keeps its five cars out of the scene (%d)"):format(#eRigs))
local voiced = {}
GhostCars.forEach(function(m)
	voiced[m] = true
end)
local outOk = true
for _, r in eRigs do
	if r.model.Parent ~= nil or r.model.destroyed or voiced[r.model] then
		outOk = false
	end
end
check(outOk, "G4 past 1000 studs the cars are unparented, kept and not voiced")
local lastPosBefore = eRigs[1] and eRigs[1].lastPos
frame("parked west")
check(eRigs[1] and eRigs[1].lastPos == lastPosBefore, "G4 a car out of the scene is not posed")

-- G2: the drive back east clones nothing and the same models come back, posed
worst.work = 0
driveTo(1500, "east")
check(total.clones == westClones, ("G2 the drive back east clones no car (%d more)"):format(total.clones - westClones))
check(worst.work <= 1, ("G1 at most one piece of plot work a frame driving east (worst %d at %s)"):format(worst.work, worst.at))
check(unposed == 0, ("G4 cars back in range are posed the frame they come back (%d frames left one unposed)"):format(unposed))
camera.CFrame = CFrame.new(800, 20, 407)
for _ = 1, FPS do
	frame("by the East plot")
end
local backOk = true
for k, r in rigsOf(e) do
	if r ~= eRigs[k] or not inScene(r.model) then
		backOk = false
	end
end
check(backOk, "G4 within 900 studs the East plot's same five cars are back in the scene")
check(GhostCars.count() > 0, "G5 count() counts the cars in the scene")

-- G3: from the far side of the opposite row, a plot comes into range: all five within a few frames
local w = plots["Plot_-680_-680"]
camera.CFrame = CFrame.new(-680, 20, -680 - 1300)
for _ = 1, FPS do
	frame("south, warming")
end
check(#rigsOf(w) == 0, "G3 a plot in the warm ring (1300) has no cars yet")
local pgW = T.plotGhosts[w]
check(pgW and pgW.path and pgW.profile, "G3 its lap path and speed profile are ready before it is in range")
camera.CFrame = CFrame.new(-680, 20, -680 - 850)
local framesToFive = 0
for i = 1, FPS do
	frame("south, in range")
	if #rigsOf(w) == 5 and framesToFive == 0 then
		framesToFive = i
	end
end
check(framesToFive > 0 and framesToFive <= 0.5 * FPS + 6, ("G3 all five show within a scan and five frames (frame %d)"):format(framesToFive))

-- G5: a change of the AI attributes rebuilds them one a frame; far away destroys; a removed plot destroys
w.attrs.AIDrivers = 3
local old = table.clone(rigsOf(w))
worst.work = 0
for _ = 1, FPS do
	frame("drivers 5 -> 3")
end
local allGone = true
for _, r in old do
	if not r.model.destroyed then
		allGone = false
	end
end
check(allGone and #rigsOf(w) == 3, ("G5 a change of drivers destroys the old cars and builds three (%d)"):format(#rigsOf(w)))
check(worst.work <= 1, ("G1 the rebuild is one piece a frame (worst %d)"):format(worst.work))
local before = table.clone(rigsOf(w))
camera.CFrame = CFrame.new(-680, 20, -680 - 1900)
for _ = 1, FPS do
	frame("south, far")
end
local farGone = T.plotGhosts[w] == nil
for _, r in before do
	if not r.model.destroyed then
		farGone = false
	end
end
check(farGone, "G5 past 1800 studs the plot's cars are destroyed and forgotten")
camera.CFrame = CFrame.new(-680, 20, -680 - 500)
for _ = 1, FPS do
	frame("south, near")
end
local again = table.clone(rigsOf(w))
check(#again == 3, ("G5 coming back builds them again (%d)"):format(#again))
w.Parent = nil
table.remove(plotsFolder.children, table.find(plotsFolder.children, w))
for _ = 1, FPS do
	frame("plot removed")
end
local removedOk = T.plotGhosts[w] == nil
for _, r in again do
	if not r.model.destroyed then
		removedOk = false
	end
end
check(removedOk, "G5 a removed plot's cars are destroyed")

C.finish()
