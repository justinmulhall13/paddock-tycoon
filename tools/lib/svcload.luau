--!nocheck
-- Loads a server service's REAL source under the plain luau CLI, with a mocked Roblox around it:
-- the service's requires go to stubs (or to real shared modules the test hands in), and task,
-- os.clock / os.time and workspace:GetServerTimeNow run on a fake clock with a small coroutine
-- scheduler. Used by the tools/services/ tests (tools/test_services.sh runs them all); the luau
-- CLI cannot read files, so the shell hands each test the service's source on the command line.
--
--   local SvcLoad = require("../lib/svcload")
--   local sched = SvcLoad.sched()
--   local Service = SvcLoad.load(source, "Monetization", {
--       sched = sched,
--       stubs = { ["Shared.Config.Shop"] = Shop, ["Services.PlayerData"] = fakePlayerData },
--       services = { MarketplaceService = fakeMarket },
--   })
--
-- `require(Shared.Config.Shop)` asks for the stub "Shared.Config.Shop", `require(script.Parent.X)`
-- for "Services.X". SvcLoad.source checks the text is the module and can append a test hook just
-- before its final return, to reach its locals (as tools/test_roam.luau does).
local Shim = require("./rbxshim")

local SvcLoad = {}

-- Signals with Connect / Once / Wait (inside a task) and _fire.
function SvcLoad.signal(sched)
	local conns = {}
	local waiting = {}
	local sig = {}
	function sig.Connect(_, f)
		local c = { f = f, connected = true }
		table.insert(conns, c)
		return {
			Disconnect = function()
				c.connected = false
			end,
		}
	end
	function sig.Once(self, f)
		local conn
		conn = self:Connect(function(...)
			conn.Disconnect()
			f(...)
		end)
		return conn
	end
	function sig.Wait(_)
		assert(sched, "signal:Wait needs the scheduler")
		table.insert(waiting, coroutine.running())
		return coroutine.yield()
	end
	function sig._fire(...)
		for _, c in table.clone(conns) do
			if c.connected then
				sched.task.spawn(c.f, ...)
			end
		end
		local w = waiting
		waiting = {}
		for _, co in w do
			sched.resume(co, ...)
		end
	end
	return sig
end

-- A fake clock and the task library on it. Every task is a coroutine; task.wait queues it to wake
-- at now + t. sched.run(fn) runs fn as a task and advances the clock until it returns.
function SvcLoad.sched()
	local S = { now = 0, base = 1800000000, queue = {}, errors = {}, ours = setmetatable({}, { __mode = "k" }), seq = 0 }
	function S.resume(co, ...)
		local ok, err = coroutine.resume(co, ...)
		if not ok then
			table.insert(S.errors, tostring(err))
			print("TASK ERROR: " .. tostring(err) .. "\n" .. debug.traceback(co))
		end
	end
	local function enqueue(co, wake, args)
		S.seq += 1
		table.insert(S.queue, { co = co, wake = wake, args = args, seq = S.seq, t0 = S.now })
	end
	local function own(f)
		local co = if type(f) == "thread" then f else coroutine.create(f)
		S.ours[co] = true
		return co
	end
	S.task = {
		spawn = function(f, ...)
			local co = own(f)
			S.resume(co, ...)
			return co
		end,
		defer = function(f, ...)
			local co = own(f)
			enqueue(co, S.now, table.pack(...))
			return co
		end,
		delay = function(t, f, ...)
			local co = own(f)
			enqueue(co, S.now + (t or 0), table.pack(...))
			return co
		end,
		wait = function(t)
			local co = coroutine.running()
			assert(S.ours[co], "task.wait outside a task: run the call with sched.run")
			enqueue(co, S.now + math.max(t or 0, 1 / 60), nil)
			return coroutine.yield()
		end,
		cancel = function(co)
			for i = #S.queue, 1, -1 do
				if S.queue[i].co == co then
					table.remove(S.queue, i)
				end
			end
		end,
	}
	S.os = {
		clock = function()
			return S.now
		end,
		time = function()
			return S.base + math.floor(S.now)
		end,
		date = os.date,
		difftime = os.difftime,
	}
	-- Runs the earliest task due by `limit`. Returns false when none is due.
	function S.step(limit)
		local best, bi = nil, nil
		for i, e in S.queue do
			if e.wake <= limit and (best == nil or e.wake < best.wake or (e.wake == best.wake and e.seq < best.seq)) then
				best, bi = e, i
			end
		end
		if not best then
			return false
		end
		table.remove(S.queue, bi)
		S.now = math.max(S.now, best.wake)
		if best.args then
			S.resume(best.co, table.unpack(best.args, 1, best.args.n))
		else
			S.resume(best.co, S.now - best.t0)
		end
		return true
	end
	function S.advance(seconds)
		local target = S.now + seconds
		while S.step(target) do
		end
		S.now = target
	end
	-- Runs fn(...) as a task until it returns (at most `maxSeconds` of fake time, default an hour).
	function S.run(fn, ...)
		local done, res = false, nil
		S.task.spawn(function(...)
			res = table.pack(fn(...))
			done = true
		end, ...)
		local limit = S.now + 3600
		while not done do
			if not S.step(limit) then
				error("sched.run: the task never finished", 2)
			end
		end
		return table.unpack(res, 1, res.n)
	end
	-- Starts fn(...) as a task and returns at once; .done / .result tell how it went.
	function S.start(fn, ...)
		local h = { done = false, result = nil }
		S.task.spawn(function(...)
			h.result = table.pack(fn(...))
			h.done = true
		end, ...)
		return h
	end
	return S
end

-- A path proxy: proxy("Shared").Config.Shop has __path "Shared.Config.Shop"; .Parent goes up.
local function proxy(path)
	return setmetatable({ __path = path }, {
		__index = function(t, k)
			if k == "Parent" then
				return proxy((string.match(path, "^(.*)%.[^%.]+$") or ""))
			end
			local child = proxy(path .. "." .. k)
			rawset(t, k, child)
			return child
		end,
	})
end
SvcLoad.proxy = proxy

-- The service's source from the command line, checked; `hook` is pasted before its final
-- `return <name>` (it can read the module's locals).
function SvcLoad.source(text, name, usage, hook)
	local tail = "return " .. name
	if type(text) ~= "string" then
		text = ""
	end
	text = string.gsub(text, "%s+$", "")
	if string.sub(text, -#tail) ~= tail then
		print("usage (repo root): " .. usage)
		error(("no %s source on the command line (it must end with '%s')"):format(name, tail), 0)
	end
	if hook then
		text = string.sub(text, 1, #text - #tail) .. hook .. "\n" .. tail
	end
	return text .. "\n"
end

-- Enum.X.Y reads as the string "Y".
local Enum = setmetatable({}, {
	__index = function(_, group)
		return setmetatable({}, {
			__index = function(_, k)
				return k
			end,
		})
	end,
})
SvcLoad.Enum = Enum

-- Loads the module. opts: sched, stubs ({ [path] = module }), services ({ [name] = service }),
-- game (fields added to the mock game), globals (extra or replaced globals), warnings (a list
-- that collects warn() text), attrs (the table behind workspace:Get/SetAttribute, for a test to set).
function SvcLoad.load(text, name, opts)
	local sched = opts.sched
	local stubs = opts.stubs or {}
	local services = table.clone(opts.services or {})
	local shared = proxy("Shared")
	services.ReplicatedStorage = services.ReplicatedStorage
		or {
			WaitForChild = function(_, n)
				return if n == "Shared" then shared else proxy(n)
			end,
		}
	services.RunService = services.RunService or {
		IsStudio = function()
			return false
		end,
		IsServer = function()
			return true
		end,
		Heartbeat = SvcLoad.signal(sched),
	}
	services.Players = services.Players
		or {
			GetPlayers = function()
				return {}
			end,
			GetPlayerByUserId = function()
				return nil
			end,
			PlayerAdded = SvcLoad.signal(sched),
			PlayerRemoving = SvcLoad.signal(sched),
		}
	local game = {
		JobId = "",
		GameId = 1,
		PlaceId = 1,
		GetService = function(_, n)
			local s = services[n]
			assert(s ~= nil, "mock game: no service " .. tostring(n))
			return s
		end,
		BindToClose = function() end,
	}
	for k, v in opts.game or {} do
		game[k] = v
	end
	local attrs = opts.attrs or {} -- workspace attributes (a test may hand its own table to set them)
	local warnings = opts.warnings
	local env = {
		game = game,
		script = proxy("Services." .. name),
		require = function(p)
			local path = type(p) == "table" and rawget(p, "__path") or tostring(p)
			local m = stubs[path]
			assert(m ~= nil, "svcload: no stub for " .. tostring(path))
			return m
		end,
		task = sched.task,
		os = sched.os,
		warn = function(...)
			local parts = {}
			for i = 1, select("#", ...) do
				parts[i] = tostring((select(i, ...)))
			end
			local s = table.concat(parts, " ")
			if warnings then
				table.insert(warnings, s)
			end
			if not opts.quiet then
				print("warn: " .. s)
			end
		end,
		workspace = {
			GetServerTimeNow = function()
				return sched.now
			end,
			SetAttribute = function(_, k, v)
				attrs[k] = v
			end,
			GetAttribute = function(_, k)
				return attrs[k]
			end,
			GetAttributeChangedSignal = function()
				return SvcLoad.signal(sched)
			end,
		},
		Instance = {
			new = function(cls)
				if cls == "BindableEvent" then
					local sig = SvcLoad.signal(sched)
					return {
						Event = sig,
						Fire = function(_, ...)
							sig._fire(...)
						end,
						Destroy = function() end,
					}
				end
				return { ClassName = cls }
			end,
		},
		Enum = Enum,
		Vector3 = Shim.Vector3,
		CFrame = Shim.CFrame,
		Random = {
			new = function()
				return {
					NextNumber = function(_, a, b)
						return (a or 0) + ((b or 1) - (a or 0)) * 0.5
					end,
					NextInteger = function(_, a, _b)
						return a
					end,
				}
			end,
		},
		typeof = function(v)
			return type(v)
		end,
	}
	for k, v in opts.globals or {} do
		env[k] = v
	end
	setmetatable(env, { __index = _G })
	local chunk = assert(loadstring(text, "=" .. name))
	setfenv(chunk, env)
	return chunk(), env
end

-- A stand-in for Shared/Net/Net: every event records what it sent in `net.sent`
-- ({ name, player, ... }); functions keep the OnServerInvoke the service sets.
function SvcLoad.fakeNet()
	local net = { sent = {}, events = {}, funcs = {}, handlers = {} }
	function net.event(name)
		local e = net.events[name]
		if not e then
			e = {
				FireClient = function(_, player, ...)
					table.insert(net.sent, { name = name, player = player, args = table.pack(...) })
				end,
				FireAllClients = function(_, ...)
					table.insert(net.sent, { name = name, all = true, args = table.pack(...) })
				end,
				-- client -> server: handlers are kept, never fired (net.handlers[name])
				OnServerEvent = {
					Connect = function(_, fn)
						net.handlers[name] = fn
						return { Disconnect = function() end }
					end,
				},
			}
			net.events[name] = e
		end
		return e
	end
	function net.func(name)
		local f = net.funcs[name]
		if not f then
			f = {}
			net.funcs[name] = f
		end
		return f
	end
	-- the sends of event `name` (to `player` when given)
	function net.of(name, player)
		local out = {}
		for _, s in net.sent do
			if s.name == name and (player == nil or s.player == player) then
				table.insert(out, s)
			end
		end
		return out
	end
	return net
end

-- A stand-in for Services/PlayerData with the same cash rules (addCash rounds and refuses NaN,
-- negative and infinite amounts; spend refuses what the player cannot afford). Sessions are made
-- with fake.join(player, data); incomeSeconds pays `fake.rate` per second.
function SvcLoad.fakePlayerData(sched, default)
	local PD = { sessions = {}, patches = {}, spent = {}, rate = 10, Loaded = SvcLoad.signal(sched), Changed = SvcLoad.signal(sched) }
	local function copy(t)
		if type(t) ~= "table" then
			return t
		end
		local out = {}
		for k, v in t do
			out[k] = copy(v)
		end
		return out
	end
	function PD.join(player, data)
		local d = copy(default or {})
		for k, v in data or {} do
			d[k] = v
		end
		local s = { player = player, data = d, passes = {}, derived = { trackTier = 0, vehicles = {} }, joinedAt = sched.now, playtimeClaimed = {} }
		PD.sessions[player] = s
		return s
	end
	function PD.get(player)
		return PD.sessions[player]
	end
	function PD.wait(player, _timeout)
		return PD.sessions[player]
	end
	function PD.all()
		return PD.sessions
	end
	function PD.patch(player, key)
		table.insert(PD.patches, { player = player, key = key })
	end
	function PD.refresh(_player) end
	-- the analytics side, as PlayerData: every cash change given a sku lands in PD.cashLog
	-- ({ player, flow, amount, balance, sku }) and every logEvent in PD.events
	PD.cashLog, PD.events = {}, {}
	function PD.setAnalytics(_hooks) end
	function PD.reportCash(player, flow, amount, sku)
		local s = PD.sessions[player]
		if s and amount > 0 then
			table.insert(PD.cashLog, { player = player, flow = flow, amount = amount, balance = s.data.cash, sku = sku })
		end
	end
	function PD.logEvent(player, name, value, field)
		table.insert(PD.events, { player = player, name = name, value = value, field = field })
	end
	function PD.addCash(player, amount, sku)
		local s = PD.sessions[player]
		if not s or amount ~= amount or amount <= 0 or amount == math.huge then
			return
		end
		amount = math.floor(amount + 0.5)
		s.data.cash += amount
		s.data.lifetimeCash = (s.data.lifetimeCash or 0) + amount
		if sku then
			PD.reportCash(player, "Source", amount, sku)
		end
	end
	function PD.spend(player, amount, sku)
		local s = PD.sessions[player]
		if not s or not (amount >= 0) or amount == math.huge or s.data.cash < amount then
			return false
		end
		s.data.cash -= amount
		table.insert(PD.spent, amount)
		if sku then
			PD.reportCash(player, "Sink", amount, sku)
		end
		return true
	end
	function PD.incomeSeconds(_player, seconds, minimum)
		return math.max(minimum or 0, PD.rate * seconds)
	end
	function PD.addBoost(player, minutes)
		local s = PD.sessions[player]
		if s then
			s.data.boostSeconds = (s.data.boostSeconds or 0) + minutes * 60
		end
	end
	function PD.globalMult(_player)
		return 1
	end
	function PD.setPass(player, key, owned)
		local s = PD.sessions[player]
		if s then
			s.passes[key] = owned
		end
	end
	-- leaving hooks, as PlayerData: PD.leave(player) runs them, then ends the session
	PD.leavingHooks = {}
	function PD.onLeaving(fn)
		table.insert(PD.leavingHooks, fn)
	end
	function PD.leave(player)
		for _, fn in PD.leavingHooks do
			fn(player)
		end
		PD.sessions[player] = nil
	end
	return PD
end

-- Counts checks and failures; check(cond, fmt, ...) prints FAIL lines. finish() errors (exit
-- status 1) when any failed.
function SvcLoad.checker(title)
	local C = { checks = 0, failures = 0 }
	function C.check(cond, fmt, ...)
		C.checks += 1
		if not cond then
			C.failures += 1
			print("FAIL " .. string.format(fmt, ...))
		end
	end
	function C.finish()
		print(("%s: %d checks, %d failures"):format(title, C.checks, C.failures))
		if C.failures > 0 then
			error(title .. " failed", 0)
		end
	end
	return C
end

return SvcLoad
