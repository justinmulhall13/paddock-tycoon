-- Offline test of src/server/Island/IslandBuild.luau (island spec §7.4) with stub builders:
-- interleaving and slices, the four children, placeholders, the terrain fallback, progress,
-- IslandReady / IslandError on every failure mix, the far view, and a leftover workspace.Island
-- being replaced. From the repo root, under plain luau:
--
--   luau tools/test_island_build.luau -a "$(cat src/server/Island/IslandBuild.luau)"
--
-- (the luau CLI has no file reading, so the shell hands the script IslandBuild's source; it is
-- loaded with loadstring in a mocked Roblox environment). Errors (exit status 1) when any check fails.
local args = { ... }
local function islandBuildSource(): string
	local text = args[1]
	if type(text) ~= "string" or not string.find(text, "return IslandBuild%s*$") then
		print('usage (repo root): luau tools/test_island_build.luau -a "$(cat src/server/Island/IslandBuild.luau)"')
		error("no IslandBuild source on the command line (it must end with 'return IslandBuild')", 0)
	end
	return text
end
local source: string = islandBuildSource()
local failures, checks = 0, 0
local function check(cond: any, fmt: string, ...: any)
	checks += 1
	if not cond then
		failures += 1
		print("FAIL " .. fmt:format(...))
	end
end

-- scheduler (frames: each task.wait() resumes on the next frame)
local frame = 0
local waiting: { thread } = {}
local function resume(co: thread, ...: any)
	local ok, err = coroutine.resume(co, ...)
	if not ok then
		error(debug.traceback(co, tostring(err)), 0)
	end
end
local task = {}
function task.spawn(fn: any, ...: any)
	local co = coroutine.create(fn)
	resume(co, ...)
	return co
end
function task.wait(): number
	table.insert(waiting, coroutine.running())
	coroutine.yield()
	return 1 / 60
end
local frameLog: { [number]: { string } } = {}
local function step(n: number)
	for _ = 1, n do
		frame += 1
		local now = waiting
		waiting = {}
		for _, co in now do
			resume(co)
		end
	end
end

-- instances
local Inst: any = {}
local function newInst(class: string): any
	local data: any = { ClassName = class, Name = class, _kids = {}, _parent = nil, _attrs = {} }
	local o: any
	o = setmetatable({}, {
		__index = function(_: any, k: string): any
			if k == "Parent" then
				return data._parent
			end
			local v = data[k]
			if v ~= nil then
				return v
			end
			return Inst[k]
		end,
		__newindex = function(_: any, k: string, v: any)
			if k == "Parent" then
				local old = data._parent
				if old then
					local kids = old._data._kids
					local i = table.find(kids, o)
					if i then
						table.remove(kids, i)
					end
				end
				data._parent = v
				if v then
					table.insert(v._data._kids, o)
				end
			else
				data[k] = v
			end
		end,
	})
	rawset(o, "_data", data)
	return o
end
function Inst.FindFirstChild(self: any, name: string): any
	for _, c in self._data._kids do
		if c.Name == name then
			return c
		end
	end
	return nil
end
function Inst.GetChildren(self: any): { any }
	return table.clone(self._data._kids)
end
function Inst.GetDescendants(self: any): { any }
	local out = {}
	local function walk(n: any)
		for _, c in n._data._kids do
			table.insert(out, c)
			walk(c)
		end
	end
	walk(self)
	return out
end
function Inst.IsA(self: any, cls: string): boolean
	local c = self.ClassName
	return c == cls or (cls == "BasePart" and c == "Part") or (cls == "Light" and c == "PointLight")
end
function Inst.Destroy(self: any)
	self.Parent = nil
	self._data.destroyed = true
end
local attrLog: { { inst: any, k: string, v: any } } = {} -- every SetAttribute, in order
function Inst.SetAttribute(self: any, k: string, v: any)
	table.insert(attrLog, { inst = self, k = k, v = v })
	self._data._attrs[k] = v
	local sigs = self._data._sigs
	if sigs and sigs[k] then
		local list = sigs[k]
		sigs[k] = nil
		for _, co in list do
			resume(co)
		end
	end
end
function Inst.GetAttribute(self: any, k: string): any
	return self._data._attrs[k]
end
function Inst.GetAttributeChangedSignal(self: any, k: string): any
	return {
		Wait = function()
			local sigs = self._data._sigs or {}
			self._data._sigs = sigs
			sigs[k] = sigs[k] or {}
			table.insert(sigs[k], coroutine.running())
			coroutine.yield()
		end,
	}
end
local Instance = { new = newInst }

-- builders (stubs) and what they saw
local calls: { [string]: any } = {}
local behaviour: { [string]: string } = {}
local function stubBuilder(name: string, parts: number, frames: number): any
	return {
		build = function(parent: any, a: any, b: any): any
			calls[name] = { parent = parent, a = a, b = b, start = frame }
			if behaviour[name] == "error" then
				error(name .. " exploded")
			end
			local m = newInst("Model")
			m.Name = name
			m.Parent = parent
			for i = 1, parts do
				local p = newInst("Part")
				p.Parent = m
				if i % math.max(1, math.floor(parts / frames)) == 0 then
					frameLog[frame] = frameLog[frame] or {}
					table.insert(frameLog[frame], name)
					task.wait()
				end
			end
			local l = newInst("PointLight")
			l.Parent = m
			calls[name].finish = frame
			if behaviour[name] == "noreturn" then
				return nil
			end
			return m
		end,
	}
end
local terrainBaked = true
local generated: any = nil
local Terrain = {
	isBaked = function(): boolean
		return terrainBaked
	end,
	generate = function(slice: number, onProgress: any)
		generated = { slice = slice, progress = {} }
		if behaviour.Terrain == "error" then
			error("terrain exploded")
		end
		for i = 1, 10 do
			onProgress(i, 10)
			table.insert(generated.progress, i)
			task.wait()
		end
	end,
}
local modules: { [string]: any } = {}
local function reset()
	calls, behaviour, generated, frameLog = {}, {}, nil, {}
	modules = {
		Roads = stubBuilder("Roads", 30, 6),
		Bridges = stubBuilder("Bridges", 12, 3),
		Landmarks = stubBuilder("Landmarks", 20, 4),
		Terrain = Terrain,
	}
end

local workspace = newInst("Workspace")
workspace.Name = "Workspace"
local inited = 0
local shared: any = setmetatable({ __path = "Shared" }, {
	__index = function(t: any, k: string): any
		local c = setmetatable({ __path = rawget(t, "__path") .. "." .. k }, getmetatable(t))
		rawset(t, k, c)
		return c
	end,
})
local IslandData = require("../src/shared/Config/Island")
local replicated = newInst("ReplicatedStorage")
replicated.WaitForChild = function(): any
	return shared
end
local farCalls = 0
local FarStub = {
	compute = function(y: any): any
		farCalls += 1
		if behaviour.FarView == "error" then
			error("far view exploded")
		end
		y()
		return { far = true }
	end,
	encode = function(d: any): string
		return if d.far then "F1:far" else "?"
	end,
}
local serverIsland: any = {
	FindFirstChild = function(_self: any, name: string): any
		if modules[name] == nil then
			return nil
		end
		return {
			__mod = name,
			IsA = function(_s: any, c: string): boolean
				return c == "ModuleScript"
			end,
		}
	end,
}
local env: any = setmetatable({
	game = {
		GetService = function(_self: any, n: string): any
			if n == "RunService" then
				return { IsServer = function(): boolean
					return true
				end }
			elseif n == "ReplicatedStorage" then
				return replicated
			end
			return { WaitForChild = function(): any
				return shared
			end }
		end,
	},
	script = { Parent = serverIsland },
	workspace = workspace,
	Instance = Instance,
	task = task,
	require = function(m: any): any
		local mod, path = rawget(m, "__mod"), rawget(m, "__path")
		if mod then
			return modules[mod]
		elseif path == "Shared.Config.Island" then
			return IslandData
		elseif path == "Shared.Island.FarView" then
			return FarStub
		elseif path == "Shared.Island.IslandShape" then
			return { init = function(y: any)
				inited += 1
				y()
			end }
		end
		error("unexpected require " .. tostring(path))
	end,
	Enum = { ModelStreamingMode = { Persistent = "Persistent" } },
	typeof = function(v: any): string
		if type(v) == "table" and rawget(v, "_data") then
			return "Instance"
		end
		return type(v)
	end,
	warn = function(...: any)
		print("warn:", ...)
	end,
	print = function(...: any)
		print("print:", ...)
	end,
}, { __index = _G })

local function freshBuild(): any
	local chunk = assert(loadstring(source, "=IslandBuild"))
	setfenv(chunk, env)
	return chunk()
end
local function run(label: string, maxFrames: number): any
	local IB = freshBuild()
	IB.start()
	check(workspace:GetAttribute("IslandReady") == false, "%s: IslandReady false at start", label)
	local n = 0
	while #waiting > 0 and n < maxFrames do
		step(1)
		n += 1
	end
	return IB, n
end

-- 1. all builders, terrain baked
reset()
local leftover = newInst("Model")
leftover.Name = "Island"
leftover.Parent = workspace
local IB, frames = run("baked", 500)
local root = workspace:FindFirstChild("Island")
check(leftover._data.destroyed == true and root ~= leftover, "baked: a leftover workspace.Island is replaced")
check(root ~= nil, "baked: workspace.Island exists")
for _, name in { "Roads", "Bridges", "Landmarks", "Silhouettes" } do
	check(root and root:FindFirstChild(name) ~= nil, "baked: child %s", name)
end
local sil = root:FindFirstChild("Silhouettes")
check(sil and sil.ModelStreamingMode == "Persistent", "baked: Silhouettes is Persistent")
local SL = IslandData.Budget.sliceMs
check(calls.Roads and calls.Roads.parent == root and math.abs(calls.Roads.a - SL * 0.55) < 1e-9, "baked: Roads.build(root, 0.55 of the slice) (%s)", tostring(calls.Roads and calls.Roads.a))
check(calls.Bridges and calls.Bridges.parent == root and calls.Bridges.a == sil and math.abs(calls.Bridges.b - SL * 0.07) < 1e-9, "baked: Bridges.build(root, silhouettes, 0.07 of the slice)")
check(calls.Landmarks and math.abs(calls.Landmarks.b - SL * 0.38) < 1e-9, "baked: Landmarks get 0.38 of the slice")
local farValue = replicated:FindFirstChild("IslandFar")
check(farCalls == 1 and farValue ~= nil and farValue.ClassName == "StringValue" and farValue.Value == "F1:far", "baked: far view computed once and published as ReplicatedStorage.IslandFar")
check(calls.Landmarks and calls.Landmarks.a == sil, "baked: Landmarks.build(root, silhouettes, slice)")
check(calls.Roads.start == calls.Bridges.start and calls.Bridges.start == calls.Landmarks.start, "baked: the three builders start in the same frame (interleaved)")
local shared3 = 0
for _, names in frameLog do
	if #names >= 3 then
		shared3 += 1
	end
end
check(shared3 >= 2, "baked: several frames run all three builders (%d)", shared3)
check(generated == nil, "baked: no terrain generation")
check(IB.ready() == true and workspace:GetAttribute("IslandReady") == true, "baked: ready")
check(workspace:GetAttribute("IslandProgress") == 1 and IB.progress() == 1, "baked: progress 1")
check(workspace:GetAttribute("IslandError") == nil, "baked: no error")
check(root:FindFirstChild("Roads"):GetAttribute("Parts") == 30 and root:FindFirstChild("Roads"):GetAttribute("Lights") == 1, "baked: Roads counted (30 parts, 1 light)")
check(inited == 1, "baked: IslandShape.init called once")
local IBagain = IB
IBagain.start()
check(#waiting == 0, "start() twice does nothing")

-- 2. not baked: the fallback runs after the parts, with progress
reset()
terrainBaked = false
local progressSeen: { number } = {}
local IB2 = freshBuild()
IB2.start()
local n = 0
while #waiting > 0 and n < 500 do
	step(1)
	n += 1
	local p = workspace:GetAttribute("IslandProgress")
	if progressSeen[#progressSeen] ~= p then
		table.insert(progressSeen, p)
	end
end
check(generated ~= nil and generated.slice == IslandData.Budget.sliceMs, "unbaked: Terrain.generate(sliceMs)")
check(#replicated._data._kids == 1, "unbaked: one IslandFar value (the old one replaced)")
check(calls.Roads.finish ~= nil, "unbaked: parts built")
local mono = true
for i = 2, #progressSeen do
	if progressSeen[i] < progressSeen[i - 1] then
		mono = false
	end
end
check(mono and progressSeen[#progressSeen] == 1, "unbaked: progress rises to 1 (%s)", table.concat(progressSeen, " "))
check(progressSeen[2] ~= nil and progressSeen[2] <= 0.05 + 1e-9, "unbaked: the parts are the first 5 %%")
check(IB2.ready() and workspace:GetAttribute("IslandReady") == true, "unbaked: ready after the terrain")

-- 3. landmarks fail: still ready, error names it
reset()
terrainBaked = true
behaviour.Landmarks = "error"
table.clear(attrLog)
local IB3 = run("landmarks fail", 500)
root = workspace:FindFirstChild("Island")
check(IB3.ready() and workspace:GetAttribute("IslandReady") == true, "landmarks fail: still ready")
-- a client applying the workspace attributes in the order set never sees IslandError while
-- IslandReady is not true (UI/Roam would show free roam as closed for a moment)
do
	local seenReady, seenError, flash = nil, nil, false
	for _, e in attrLog do
		if e.inst == workspace then
			if e.k == "IslandReady" then
				seenReady = e.v
			elseif e.k == "IslandError" then
				seenError = e.v
			end
			if seenError ~= nil and seenReady ~= true then
				flash = true
			end
		end
	end
	check(not flash, "landmarks fail: IslandReady is set before IslandError (no closed flash on the ROAM button)")
end
check(workspace:GetAttribute("IslandError") == "Missing: Landmarks", "landmarks fail: IslandError (%s)", tostring(workspace:GetAttribute("IslandError")))
check(root:FindFirstChild("Landmarks") ~= nil, "landmarks fail: placeholder model")

-- 4. roads missing: not ready
reset()
modules.Roads = nil
local IB4 = run("roads missing", 500)
check(not IB4.ready() and workspace:GetAttribute("IslandReady") == false, "roads missing: not ready")
check(workspace:GetAttribute("IslandError") == "Missing: Roads", "roads missing: IslandError (%s)", tostring(workspace:GetAttribute("IslandError")))
check(workspace:FindFirstChild("Island"):FindFirstChild("Roads") ~= nil, "roads missing: placeholder")

-- 5. terrain fails: not ready
reset()
terrainBaked = false
behaviour.Terrain = "error"
local IB5 = run("terrain fails", 500)
check(not IB5.ready() and (workspace:GetAttribute("IslandError") or ""):find("Terrain") ~= nil, "terrain fails: not ready, IslandError (%s)", tostring(workspace:GetAttribute("IslandError")))

-- 6. terrain module missing and not baked: not ready
reset()
modules.Terrain = nil
local IB6 = run("terrain missing", 500)
check(not IB6.ready(), "terrain module missing: not ready")

-- 7. a builder that returns nothing still leaves its own model in place
reset()
terrainBaked = true
behaviour.Bridges = "noreturn"
local IB7 = run("noreturn", 500)
check(IB7.ready() and workspace:FindFirstChild("Island"):FindFirstChild("Bridges"):GetAttribute("Parts") == 12, "builder returning nil: its model kept and counted")

-- 7b. the far view fails: the island is still ready, no value
reset()
terrainBaked = true
for _, c in replicated._data._kids do
	c.Parent = nil
end
behaviour.FarView = "error"
local IB7b = run("far view fails", 500)
check(IB7b.ready() and workspace:GetAttribute("IslandError") == nil and replicated:FindFirstChild("IslandFar") == nil, "far view fails: still ready, no error, no value")

-- 8. whenReady yields until ready
reset()
local IB8 = freshBuild()
local woke = false
task.spawn(function()
	IB8.whenReady()
	woke = true
end)
check(not woke, "whenReady yields before start")
IB8.start()
for _ = 1, 500 do
	if #waiting == 0 then
		break
	end
	step(1)
end
check(woke, "whenReady wakes on IslandReady")

print(("%d checks, %d failures"):format(checks, failures))
if failures > 0 then
	error("island build tests failed")
end
print("island build tests passed")
