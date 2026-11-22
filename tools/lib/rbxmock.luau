--!nocheck
-- Mock Roblox runtime for running the server's world and island builders under the plain luau CLI
-- (tools/measure_island.luau). Not a module: tools/lib/islandbundle.py pastes it into the bundle
-- after tools/lib/rbxshim.luau (Vector3, CFrame), so everything here is an upvalue of the bundled
-- modules. It covers what the builders use: Instance.new with a parent tree (Parent, Name,
-- FindFirstChild, GetDescendants, IsA, attributes, Destroy), Enum, Color3, Font, UDim2 and the
-- other value types, CollectionService tags, game:GetService, a seeded Random (not Roblox's
-- generator: random scatter lands elsewhere than in a real server), a frame scheduler for
-- task.spawn / defer / delay / wait (runFrames), and the ModuleScript tree that islandbundle.py
-- fills (__scriptPaths, __script, require(instance)). workspace.Terrain is an Instance with no
-- terrain methods: a harness that writes terrain defines them on `methods`.
CFrame.identity = CFrame.identity or CFrame.new()
do
	local mt = getmetatable(CFrame.new())
	local old = mt.__index
	mt.__index = function(t, k)
		if k == "ToOrientation" then
			return function(c)
				local lv = c.LookVector
				return 0, math.atan2(-lv.X, -lv.Z), 0
			end
		end
		if k == "ToObjectSpace" then
			return function(a, b)
				return a:Inverse() * b
			end
		end
		if type(old) == "function" then
			return old(t, k)
		end
		return old[k]
	end
	mt.__sub = function(a, b)
		return a + Vector3.new(-b.X, -b.Y, -b.Z)
	end
end

local Color3 = {}
local C3mt = {}
C3mt.__index = {
	Lerp = function(a, b, t)
		return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
	end,
	ToHSV = function(c)
		local r, g, b = c.R, c.G, c.B
		local mx, mn = math.max(r, g, b), math.min(r, g, b)
		local d = mx - mn
		local h = 0
		if d > 0 then
			if mx == r then
				h = ((g - b) / d) % 6
			elseif mx == g then
				h = (b - r) / d + 2
			else
				h = (r - g) / d + 4
			end
			h /= 6
		end
		return h, if mx > 0 then d / mx else 0, mx
	end,
	ToHex = function(c)
		return string.format("%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
	end,
}
C3mt.__eq = function(a, b)
	return a.R == b.R and a.G == b.G and a.B == b.B
end
function Color3.new(r, g, b)
	return setmetatable({ R = r or 0, G = g or 0, B = b or 0 }, C3mt)
end
function Color3.fromHSV(h, s, v)
	local i = math.floor(h * 6)
	local f = h * 6 - i
	local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
	i %= 6
	if i == 0 then return Color3.new(v, t, p) elseif i == 1 then return Color3.new(q, v, p) elseif i == 2 then return Color3.new(p, v, t)
	elseif i == 3 then return Color3.new(p, q, v) elseif i == 4 then return Color3.new(t, p, v) end
	return Color3.new(v, p, q)
end
function Color3.fromRGB(r, g, b)
	return Color3.new((r or 0) / 255, (g or 0) / 255, (b or 0) / 255)
end
function Color3.fromHex(h)
	h = h:gsub("#", "")
	return Color3.fromRGB(tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16))
end

local enumCache = {}
local Enum = setmetatable({}, {
	__index = function(_, typ)
		local t = enumCache[typ]
		if not t then
			local items = {}
			t = setmetatable({}, {
				__index = function(_, name)
					local it = items[name]
					if not it then
						it = setmetatable({ EnumType = typ, Name = name }, {
							__tostring = function()
								return "Enum." .. typ .. "." .. name
							end,
						})
						items[name] = it
					end
					return it
				end,
			})
			enumCache[typ] = t
		end
		return t
	end,
})

local Font = {
	new = function(family, weight, style)
		return { Family = family, Weight = weight, Style = style }
	end,
}
local UDim2 = {
	fromScale = function(x, y)
		return { sx = x, sy = y }
	end,
	new = function(a, b, c, d)
		return { sx = a, ox = b, sy = c, oy = d }
	end,
	fromOffset = function(x, y)
		return { ox = x, oy = y }
	end,
}
local Vector2 = {
	new = function(x, y)
		return { X = x, Y = y }
	end,
}

local task = {
	wait = function()
		return 0
	end,
	spawn = function(f, ...)
		f(...)
	end,
	defer = function(f, ...)
		f(...)
	end,
}

local Random = {}
Random.__index = Random
function Random.new(seed)
	return setmetatable({ s = (seed or 1) % 2147483647 + 1 }, Random)
end
function Random:NextNumber(a, b)
	self.s = (self.s * 16807) % 2147483647
	local u = self.s / 2147483647
	if a then
		return a + (b - a) * u
	end
	return u
end
function Random:NextInteger(a, b)
	return a + math.floor(self:NextNumber() * (b - a + 1))
end

-- Instances
local CLASS_IS = {
	Part = { "BasePart", "PVInstance" },
	WedgePart = { "BasePart", "PVInstance" },
	CornerWedgePart = { "BasePart", "PVInstance" },
	TrussPart = { "BasePart", "PVInstance" },
	MeshPart = { "BasePart", "PVInstance" },
	SpawnLocation = { "Part", "BasePart", "PVInstance" },
	Model = { "PVInstance" },
	PointLight = { "Light" },
	SpotLight = { "Light" },
	SurfaceLight = { "Light" },
	Frame = { "GuiObject" },
	TextLabel = { "GuiObject" },
	ImageLabel = { "GuiObject" },
	SurfaceGui = { "LayerCollector" },
	BillboardGui = { "LayerCollector" },
}
local DEFAULTS = {
	BasePart = {
		Size = Vector3.new(4, 1, 2),
		Transparency = 0,
		CanCollide = true,
		CanQuery = true,
		CanTouch = true,
		CastShadow = true,
		Anchored = false,
		Reflectance = 0,
	},
	PointLight = { Brightness = 1, Range = 8, Enabled = true, Shadows = false },
	SpotLight = { Brightness = 1, Range = 16, Angle = 90, Enabled = true, Shadows = false },
	SurfaceLight = { Brightness = 1, Range = 16, Angle = 90, Enabled = true, Shadows = false },
	SurfaceGui = { Brightness = 1, LightInfluence = 1 },
	ColorCorrectionEffect = { TintColor = Color3.new(1, 1, 1), Saturation = 0, Contrast = 0, Brightness = 0 },
}

local allInstances = {}
local Inst = {}
local methods = {}

local function isA(cls, name)
	if cls == name or name == "Instance" then
		return true
	end
	for _, s in CLASS_IS[cls] or {} do
		if s == name then
			return true
		end
	end
	return false
end

Inst.__index = function(t, k)
	local m = methods[k]
	if m then
		return m
	end
	local p = rawget(t, "_p")
	local v = p[k]
	if v ~= nil then
		return v
	end
	if k == "Parent" then
		return rawget(t, "_parent")
	elseif k == "ClassName" then
		return rawget(t, "_class")
	elseif k == "Position" and isA(rawget(t, "_class"), "BasePart") then
		local cf = p.CFrame
		return if cf then cf.Position else Vector3.zero
	elseif k == "Name" then
		return rawget(t, "_class")
	end
	local cls = rawget(t, "_class")
	local d = DEFAULTS[cls] or (isA(cls, "BasePart") and DEFAULTS.BasePart) or nil
	if d and d[k] ~= nil then
		return d[k]
	end
	if k == "CFrame" then
		return CFrame.new()
	end
	return nil
end
Inst.__newindex = function(t, k, v)
	if k == "Parent" then
		local old = rawget(t, "_parent")
		if old then
			local kids = rawget(old, "_kids")
			local i = table.find(kids, t)
			if i then
				table.remove(kids, i)
			end
		end
		rawset(t, "_parent", v)
		if v then
			table.insert(rawget(v, "_kids"), t)
		end
	elseif k == "Position" and isA(rawget(t, "_class"), "BasePart") then
		local p = rawget(t, "_p")
		local cf = p.CFrame or CFrame.new()
		p.CFrame = cf.Rotation + v
	else
		rawget(t, "_p")[k] = v
	end
end
Inst.__tostring = function(t)
	return t.Name
end

local Instance = {}
function Instance.new(cls, parent)
	local o = setmetatable({ _class = cls, _p = {}, _kids = {}, _attrs = {}, _tags = {} }, Inst)
	table.insert(allInstances, o)
	if parent then
		o.Parent = parent
	end
	return o
end

function methods.IsA(t, name)
	return isA(rawget(t, "_class"), name)
end
function methods.GetChildren(t)
	return table.clone(rawget(t, "_kids"))
end
function methods.GetDescendants(t)
	local out = {}
	local function walk(n)
		for _, c in rawget(n, "_kids") do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(t)
	return out
end
function methods.FindFirstChild(t, name)
	for _, c in rawget(t, "_kids") do
		if c.Name == name then
			return c
		end
	end
	return nil
end
function methods.FindFirstChildOfClass(t, cls)
	for _, c in rawget(t, "_kids") do
		if rawget(c, "_class") == cls then
			return c
		end
	end
	return nil
end
function methods.FindFirstChildWhichIsA(t, cls)
	for _, c in rawget(t, "_kids") do
		if c:IsA(cls) then
			return c
		end
	end
	return nil
end
function methods.WaitForChild(t, name)
	return t:FindFirstChild(name)
end
function methods.SetAttribute(t, k, v)
	rawget(t, "_attrs")[k] = v
end
function methods.GetAttribute(t, k)
	return rawget(t, "_attrs")[k]
end
function methods.Destroy(t)
	t.Parent = nil
end
function methods.GetPivot(t)
	return t.CFrame
end
function methods.GetFullName(t)
	local names = {}
	local n = t
	while n do
		table.insert(names, 1, n.Name)
		n = rawget(n, "_parent")
	end
	return table.concat(names, ".")
end

local tagged = {}
local CollectionService = {
	AddTag = function(_, inst, tag)
		rawget(inst, "_tags")[tag] = true
		tagged[tag] = tagged[tag] or {}
		table.insert(tagged[tag], inst)
	end,
	HasTag = function(_, inst, tag)
		return rawget(inst, "_tags")[tag] == true
	end,
	GetTagged = function(_, tag)
		return tagged[tag] or {}
	end,
}

local workspace = Instance.new("Workspace")
workspace.Name = "Workspace"
workspace.Terrain = Instance.new("Terrain", workspace)
local Lighting = Instance.new("Lighting")
Lighting.Name = "Lighting"
local ReplicatedStorage = Instance.new("ReplicatedStorage")
local Shared = Instance.new("Folder", ReplicatedStorage)
Shared.Name = "Shared"
local RunService = {
	Heartbeat = { Connect = function(_, f) end },
	IsStudio = function() return false end,
}
local mockTime = { t = 1000 }
function methods.GetServerTimeNow(t)
	return mockTime.t
end
function methods.GetSunDirection(t)
	error("no sun in the mock")
end
local services = {
	RunService = RunService,
	CollectionService = CollectionService,
	ReplicatedStorage = ReplicatedStorage,
	Lighting = Lighting,
	Workspace = workspace,
}
local game = {
	GetService = function(_, name)
		local s = services[name]
		if not s then
			error("mock: no service " .. name)
		end
		return s
	end,
}
local _MOCK = { time = mockTime, all = allInstances, tagged = tagged, workspace = workspace, Lighting = Lighting }

-- ================================================================================================
-- integration additions: landmarks' constructors, a frame scheduler, module script tree, Terrain
-- recorder hook points (the harness defines the Terrain methods)
-- ================================================================================================
local WARNINGS = {}
local warn = function(...)
	local t = {}
	for i = 1, select("#", ...) do
		t[i] = tostring((select(i, ...)))
	end
	local s = table.concat(t, " ")
	table.insert(WARNINGS, s)
	print("WARN " .. s)
end
Font.fromEnum = function(e)
	return { Family = tostring(e) }
end
local NumberRange = {
	new = function(a, b)
		return { Min = a, Max = b or a }
	end,
}
local NumberSequenceKeypoint = {
	new = function(t, v, e)
		return { Time = t, Value = v, Envelope = e or 0 }
	end,
}
local NumberSequence = {
	new = function(a, b)
		if type(a) == "table" then
			return { Keypoints = a }
		end
		return { Keypoints = { { Time = 0, Value = a }, { Time = 1, Value = b or a } } }
	end,
}
local ColorSequence = {
	new = function(a, b)
		return { Keypoints = { { Time = 0, Value = a }, { Time = 1, Value = b or a } } }
	end,
}
local UDim = {
	new = function(a, b)
		return { Scale = a, Offset = b }
	end,
}
local Region3 = {
	new = function(a, b)
		return { Min = a, Max = b }
	end,
}

-- ---------------------------------------------------------------------------------------------
-- scheduler: task.spawn runs at once until the first yield; task.wait resumes on the next frame
-- (or later for a delay); the main thread's task.wait runs one frame of the other threads.
-- ---------------------------------------------------------------------------------------------
local Sched = {
	time = 0,
	frame = 0,
	queue = {}, -- { co, wake, args }
	excludeT = 0, -- seconds of mock bookkeeping to leave out of frame timings (terrain decode)
	frameWork = {}, -- [frame] = seconds of thread work (excluding mock time)
	errors = {},
	running = 0,
	owned = setmetatable({}, { __mode = "k" }),
	long = {},
	cpu = {},
	cpuName = {},
	resumes = {},
}
local function sresume(co, ...)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		local msg = tostring(err) .. "\n" .. debug.traceback(co)
		table.insert(Sched.errors, msg)
		print("TASK ERROR: " .. msg)
	end
end
task.spawn = function(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	Sched.owned[co] = true
	sresume(co, ...)
	return co
end
task.defer = function(f, ...)
	local co = if type(f) == "thread" then f else coroutine.create(f)
	Sched.owned[co] = true
	table.insert(Sched.queue, { co = co, wake = Sched.time, args = table.pack(...) })
	return co
end
task.delay = function(t, f, ...)
	local co = coroutine.create(f)
	Sched.owned[co] = true
	table.insert(Sched.queue, { co = co, wake = Sched.time + (t or 0), args = table.pack(...) })
	return co
end
local function stepFrame()
	Sched.frame += 1
	Sched.time += 1 / 60
	local q = Sched.queue
	Sched.queue = {}
	local t0 = os.clock()
	local x0 = Sched.excludeT
	for _, e in q do
		if e.wake <= Sched.time + 1e-9 then
			local before = debug.traceback(e.co)
			local r0, rx0 = os.clock(), Sched.excludeT
			Sched.r0, Sched.rx0, Sched.mid = r0, rx0, nil
			if e.args then
				sresume(e.co, table.unpack(e.args, 1, e.args.n))
			else
				sresume(e.co, 1 / 60)
			end
			local dt = (os.clock() - r0) - (Sched.excludeT - rx0)
			Sched.cpu[e.co] = (Sched.cpu[e.co] or 0) + dt
			Sched.cpuName[e.co] = Sched.cpuName[e.co] or before
			Sched.resumes[e.co] = (Sched.resumes[e.co] or 0) + 1
			if dt > 0.012 then
				table.insert(Sched.long, { frame = Sched.frame, ms = dt * 1000, from = before, to = debug.traceback(e.co), mid = Sched.mid })
			end
		else
			table.insert(Sched.queue, e)
		end
	end
	local work = (os.clock() - t0) - (Sched.excludeT - x0)
	Sched.frameWork[Sched.frame] = work
end
task.wait = function(t)
	if Sched.owned[coroutine.running()] then
		local co = coroutine.running()
		table.insert(Sched.queue, { co = co, wake = Sched.time + (t or 0) })
		return coroutine.yield()
	end
	stepFrame()
	return 1 / 60
end
task.cancel = function(_co) end
local __baseNew = Instance.new
Instance.new = function(cls, parent)
	local r0 = Sched.r0
	if r0 and Sched.mid == nil and (os.clock() - r0) - (Sched.excludeT - Sched.rx0) > 0.012 then
		Sched.mid = debug.traceback()
	end
	local inst = __baseNew(cls, parent)
	rawset(inst, "_t", Sched.time)
	return inst
end
local function runFrames(maxFrames, untilFn)
	local n = 0
	while #Sched.queue > 0 and n < maxFrames do
		stepFrame()
		n += 1
		if untilFn and untilFn() then
			break
		end
	end
	return n
end

-- signals
local function signal()
	local conns = {}
	local waiters = {}
	return {
		Connect = function(_, f)
			table.insert(conns, f)
			return { Disconnect = function() end }
		end,
		Wait = function(_)
			if Sched.owned[coroutine.running()] then
				table.insert(waiters, coroutine.running())
				return coroutine.yield()
			end
			return nil
		end,
		_fire = function(...)
			for _, f in conns do
				f(...)
			end
			local w = waiters
			waiters = {}
			for _, co in w do
				table.insert(Sched.queue, { co = co, wake = Sched.time })
			end
		end,
	}
end
local attrSignals = {}
function methods.GetAttributeChangedSignal(t, k)
	attrSignals[t] = attrSignals[t] or {}
	local s = attrSignals[t][k]
	if not s then
		s = signal()
		attrSignals[t][k] = s
	end
	return s
end
local baseSetAttribute = methods.SetAttribute
function methods.SetAttribute(t, k, v)
	baseSetAttribute(t, k, v)
	local s = attrSignals[t] and attrSignals[t][k]
	if s then
		s._fire()
	end
end
function methods.PivotTo(t, cf)
	t.CFrame = cf
end
RunService.IsServer = function()
	return true
end
RunService.IsClient = function()
	return false
end
RunService.Heartbeat = signal()
RunService.Stepped = signal()
services.Players = { GetPlayers = function() return {} end, PlayerAdded = signal(), PlayerRemoving = signal() }
services.ServerScriptService = Instance.new("ServerScriptService")
services.ServerStorage = Instance.new("ServerStorage")

-- ---------------------------------------------------------------------------------------------
-- module script tree: __script(path) is a mock ModuleScript in folders that mirror the repo, so
-- script.Parent:FindFirstChild(name) works; require(instance) loads the bundled module.
-- ---------------------------------------------------------------------------------------------
local __reqHook = { fn = nil }
local __folders = {}
local __scripts = {}
local function __folder(dir)
	local f = __folders[dir]
	if f then
		return f
	end
	f = Instance.new("Folder")
	local name = dir:match("([^/]+)$") or dir
	f.Name = name
	__folders[dir] = f
	local parentDir = dir:match("^(.*)/[^/]+$")
	if parentDir then
		local pf = __folder(parentDir)
		f.Parent = pf
		rawget(pf, "_p")[name] = f
	end
	return f
end
local function __scriptPaths(list)
	for _, p in list do
		local dir, file = p:match("^(.*)/([^/]+)%.luau$")
		local folder = __folder(dir)
		local s = Instance.new("ModuleScript")
		s.Name = file
		rawset(s, "_modpath", p)
		s.Parent = folder
		rawget(folder, "_p")[file] = s
		__scripts[p] = s
	end
end
local function __script(p)
	return __scripts[p]
end
local require = function(m)
	if type(m) == "table" and rawget(m, "_modpath") then
		return __reqHook.fn(rawget(m, "_modpath"))
	end
	error("mock require: not a bundled module: " .. tostring(m))
end
