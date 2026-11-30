--!nocheck
-- Breakable props, client side (Controllers/Breakables): the REAL controller with the real
-- Config/Breakables, a few mock Instances that stream in and out like StreamingEnabled, and
-- stand-ins for DayNight, DriveController and Net. From the repo root (tools/test_services.sh
-- runs every service test):
--
--   luau tools/services/breakables_client.luau -a "$(cat src/client/Controllers/Breakables.luau)"
--
-- A yard pole is Atomic, but the bulb string it shares with the next pole is not: its parts land
-- on their own. Checks that a broken pole hides its string whatever order things arrive in:
--   * the pole streams in already broken, the string (and its bulbs) a few frames later: hidden
--   * a bulb that streams out and back in while the pole is down: hidden again
--   * the pole stands again: the string comes back, lit; later bulbs stay in view
--   * the pole streams out while down: the string stands, and later bulbs are left alone
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Vector3, CFrame = Shim.Vector3, Shim.CFrame
local Config = require("../../src/shared/Config/Breakables")

local USAGE = 'luau tools/services/breakables_client.luau -a "$(cat src/client/Controllers/Breakables.luau)"'
local HOOK = "Controller._test = { add = add, remove = remove, recs = recs }"
local source = SvcLoad.source((...), "Controller", USAGE, HOOK)
local C = SvcLoad.checker("breakables_client")
local check = C.check

local sched = SvcLoad.sched()

-- the hit box (Controllers/Breakables hitBox) needs Vector3:Min and :Max
do
	local mt = getmetatable(Vector3.zero)
	local idx = mt.__index
	mt.__index = function(t, k)
		if k == "Min" then
			return function(a, b)
				return Vector3.new(math.min(a.X, b.X), math.min(a.Y, b.Y), math.min(a.Z, b.Z))
			end
		elseif k == "Max" then
			return function(a, b)
				return Vector3.new(math.max(a.X, b.X), math.max(a.Y, b.Y), math.max(a.Z, b.Z))
			end
		end
		return idx(t, k)
	end
end

-- Mock Instances: a parent tree that fires DescendantAdded on every ancestor, attributes with
-- change signals, and ObjectValue.Value with a change signal (set through setValue).
local SUPER = {
	Part = "BasePart",
	PointLight = "Light",
}
local function new(class, fields)
	local o = fields or {}
	o.__inst = true
	o.ClassName = class
	o.Name = o.Name or class
	o.children = {}
	o.attrs = o.attrs or {}
	o.attrSignals = {}
	o.DescendantAdded = SvcLoad.signal(sched)
	o.valueChanged = SvcLoad.signal(sched)
	o.IsA = function(self, c)
		return c == self.ClassName or c == SUPER[self.ClassName] or c == "Instance"
	end
	o.GetChildren = function(self)
		return table.clone(self.children)
	end
	o.GetDescendants = function(self)
		local out = {}
		local function walk(x)
			for _, ch in x.children do
				table.insert(out, ch)
				walk(ch)
			end
		end
		walk(self)
		return out
	end
	o.GetAttribute = function(self, k)
		return self.attrs[k]
	end
	o.GetAttributeChangedSignal = function(self, k)
		local s = self.attrSignals[k]
		if not s then
			s = SvcLoad.signal(sched)
			self.attrSignals[k] = s
		end
		return s
	end
	o.SetAttribute = function(self, k, v)
		self.attrs[k] = v
		local s = self.attrSignals[k]
		if s then
			s._fire()
		end
	end
	o.GetPropertyChangedSignal = function(self, prop)
		assert(prop == "Value", "mock: only ObjectValue.Value changes")
		return self.valueChanged
	end
	o.Destroy = function(self)
		self.Parent = nil
	end
	o.GetTags = function()
		return {}
	end
	-- a copy of the plain fields (the snapped pole's stub is cut from one)
	o.Clone = function(self)
		local f = {}
		for k, v in self do
			if type(v) ~= "function" and type(v) ~= "table" or k == "Size" or k == "CFrame" or k == "Position" then
				f[k] = v
			end
		end
		f.Parent = nil
		f.attrs = table.clone(self.attrs)
		return new(self.ClassName, f)
	end
	return o
end

-- `child` lands under `parent` (with everything already under it), as a stream-in does.
local function put(child, parent)
	child.Parent = parent
	table.insert(parent.children, child)
	local added = { child }
	for _, d in child:GetDescendants() do
		table.insert(added, d)
	end
	local a = parent
	while a do
		for _, d in added do
			a.DescendantAdded._fire(d)
		end
		a = a.Parent
	end
end

-- `child` streams out.
local function drop(child)
	local p = child.Parent
	if p then
		table.remove(p.children, table.find(p.children, child))
	end
	child.Parent = nil
end

local function setValue(ov, v)
	ov.Value = v
	ov.valueChanged._fire()
end

local function part(name, at)
	return new("Part", {
		Name = name,
		Size = Vector3.new(1, 1, 1),
		CFrame = CFrame.new(at.X, at.Y, at.Z),
		Position = at,
		Transparency = 0,
		CanCollide = true,
		CanQuery = true,
		CanTouch = true,
	})
end

-- a bulb: a holder part with its night light
local function bulb(x)
	local p = part("Bulb", Vector3.new(x, 10, 0))
	p.CanCollide = false
	local l = new("PointLight", { Name = "NightLight", Enabled = true })
	put(l, p)
	return p, l
end

local function hidden(p)
	return p.Transparency == 1 and not p.CanCollide and not p.CanQuery and not p.CanTouch
end
local function dark(l)
	return l.Enabled == false and l:GetAttribute("Smashed") == true
end
local function shown(p, l)
	return p.Transparency == 0 and p.CanQuery and (l == nil or (l.Enabled == true and l:GetAttribute("Smashed") == nil))
end

-- Stand-ins
local folders = {}
local workspaceMock = new("Workspace")
workspaceMock.CurrentCamera = nil -- no camera: no debris
workspaceMock.GetServerTimeNow = function()
	return sched.now
end
local dayNight = {
	refresh = function()
		return false
	end,
}
local drive = {
	vehicle = function()
		return nil
	end,
	spec = function()
		return nil
	end,
}
local net = {
	event = function()
		return { FireServer = function() end }
	end,
}
local collection = {
	GetInstanceAddedSignal = function()
		return SvcLoad.signal(sched)
	end,
	GetInstanceRemovedSignal = function()
		return SvcLoad.signal(sched)
	end,
	GetTagged = function()
		return {}
	end,
	RemoveTag = function() end,
}

local Controller = SvcLoad.load(source, "Controller", {
	sched = sched,
	stubs = {
		["Shared.Config.Breakables"] = Config,
		["Shared.Net.Net"] = net,
		["Services.DayNight"] = dayNight,
		["Services.DriveController"] = drive,
	},
	services = {
		CollectionService = collection,
		TweenService = {},
		UserInputService = { TouchEnabled = false, KeyboardEnabled = true },
		RunService = { PreSimulation = SvcLoad.signal(sched) },
	},
	globals = {
		workspace = workspaceMock,
		Instance = {
			new = function(cls)
				local f = new(cls)
				table.insert(folders, f)
				return f
			end,
		},
		typeof = function(v)
			if type(v) == "table" and rawget(v, "__inst") then
				return "Instance"
			elseif type(v) == "table" and rawget(v, "X") ~= nil and rawget(v, "R00") == nil then
				return "Vector3"
			end
			return type(v)
		end,
	},
})
local T = Controller._test
assert(Config.Kinds.YardPole, "Config/Breakables has no YardPole kind")

-- A yard pole (Atomic: its parts and its Linked value arrive together). A long-snapped pole
-- (BrokenAt a minute ago) streams in broken without debris.
local function yardPole(x, brokenAgo)
	local m = new("Model", { Name = "YardPole", attrs = { Breakable = "YardPole" } })
	m.GetPivot = function()
		return CFrame.new(x, 0, 0)
	end
	local p = part("Pole", Vector3.new(x, 6, 0))
	p.Size = Vector3.new(1, 12, 1)
	p.attrs.Pole = true
	put(p, m)
	local link = new("ObjectValue", { Name = "Linked", Value = nil })
	put(link, m)
	if brokenAgo then
		m.attrs.BrokenAt = sched.now - brokenAgo
	end
	return m, p, link
end

sched.advance(1000)

-- 1. The pole streams in already broken; the string model lands a frame later, its bulbs after.
do
	local pole, stick, link = yardPole(0, 60)
	T.add(pole)
	check(T.recs[pole] ~= nil and T.recs[pole].broken, "a pole that streams in broken is broken")
	check(stick.Transparency == 1, "its own parts are hidden")
	local str = new("Model", { Name = "BulbString" })
	setValue(link, str)
	local b1, l1 = bulb(2)
	put(b1, str)
	check(hidden(b1), "a bulb that lands after the pole broke is hidden")
	check(dark(l1), "its night light is dark (Smashed)")
	local b2, l2 = bulb(4)
	put(b2, str)
	check(hidden(b2) and dark(l2), "a second late bulb is hidden too")

	-- 2. a bulb streams out and back in (a new instance) while the pole is down
	drop(b1)
	local b1again, l1again = bulb(2)
	put(b1again, str)
	check(hidden(b1again) and dark(l1again), "a bulb that streams back in while the pole is down is hidden")

	-- the whole string streams out and back in
	setValue(link, nil)
	local str2 = new("Model", { Name = "BulbString" })
	local b3, l3 = bulb(6)
	put(b3, str2)
	setValue(link, str2)
	check(hidden(b3) and dark(l3), "a string that streams back in whole is hidden")
	local b4, l4 = bulb(8)
	put(b4, str2)
	check(hidden(b4) and dark(l4), "a bulb that lands in the re-streamed string is hidden")
	local b5, l5 = bulb(10)
	put(b5, str)
	check(shown(b5, l5), "the string that streamed out is no longer watched")

	-- 3. the pole stands again
	pole:SetAttribute("BrokenAt", nil)
	check(not T.recs[pole].broken, "the pole stands again")
	check(shown(b3, l3) and shown(b4, l4), "the string comes back, lit")
	local b6, l6 = bulb(12)
	put(b6, str2)
	check(shown(b6, l6), "a bulb that lands after the pole stood stays in view")
	check(#(T.recs[pole].linkConns or {}) == 0, "no watchers left once the pole stands")
	T.remove(pole)
end

-- 4. the pole streams out while it is down
do
	local pole, _, link = yardPole(40, 60)
	local str = new("Model", { Name = "BulbString" })
	link.Value = str
	local b1, l1 = bulb(42)
	put(b1, str)
	T.add(pole)
	check(hidden(b1) and dark(l1), "a string already there hides with its pole")
	local rec = T.recs[pole]
	T.remove(pole)
	check(shown(b1, l1), "the string stands when its pole streams out")
	check(#(rec.linkConns or {}) == 0, "no watchers left once the pole streams out")
	local b2, l2 = bulb(44)
	put(b2, str)
	check(shown(b2, l2), "a bulb that lands after the pole streamed out stays in view")
end

-- 5. a pole snapped right here, the string already loaded: the plain case still hides it all
do
	local pole, _, link = yardPole(80, nil)
	local str = new("Model", { Name = "BulbString" })
	link.Value = str
	local b1, l1 = bulb(82)
	put(b1, str)
	T.add(pole)
	check(shown(b1, l1), "a standing pole's string is in view")
	pole:SetAttribute("BrokenAt", sched.now - 60)
	check(hidden(b1) and dark(l1), "the pole breaks: its string is hidden")
	pole:SetAttribute("BrokenAt", nil)
	check(shown(b1, l1), "the pole stands: its string is back")
end

check(#sched.errors == 0, "no task errors (%d)", #sched.errors)
C.finish()
