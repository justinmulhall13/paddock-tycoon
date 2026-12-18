--!nocheck
-- Island activities, server side: the REAL Services/IslandActivities with the real Config/IslandPlay,
-- Island/Activities (on the real island roads), Vehicles and Format, and stand-ins for Net,
-- PlayerData, VehicleService, IslandShape, Players and the DataStores. From the repo root
-- (tools/test_services.sh runs it):
--
--   luau tools/services/island_play.luau -a "$(cat src/server/Services/IslandActivities.luau)"
--
-- Checks:
--   R1 a Brightwater Sprint driven at 70 % of a GP-1's top speed: "start", one "cp" per checkpoint,
--      "finish" with the time the drive took; saved as the personal best, paid finish + best (income
--      seconds times the weight), a Gold toast, the record broadcast to everyone, the time queued for
--      the store
--   R2 a slower second run straight after: no best, no cash (the finish cooldown); after the cooldown
--      a finish pays the finish reward only; the saved best stays
--   R3 voids: getting out mid-run, a reset (a jump between samples), a car driven faster than its
--      top speed allows; a flying car never starts a run; a run past its timeout
--   W1 Golden Wrenches: too far is refused; standing there is accepted (saved, income seconds paid,
--      count returned); the same one again, an unknown id and a second request inside the gap are
--      refused; a position older than the history no longer counts; a ground wrench checks height;
--      the twentieth pays the all-found bonus
--   S1 the store: a queued best is written with UpdateAsync, a better stored time is kept, no write
--      with no budget; a read takes the best plausible stored time (a faked one under the fastest
--      car's floor is skipped) as the record with the player's name, and sends it to everyone;
--      records go to a player on Ready
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Shim = require("../lib/rbxshim")
local Config = require("../../src/shared/Config/IslandPlay")
local Vehicles = require("../../src/shared/Config/Vehicles")
local Activities = require("../../src/shared/Island/Activities")
local Format = require("../../src/shared/Util/Format")
local RoadPath = require("../../src/shared/Island/RoadPath")

local USAGE = 'luau tools/services/island_play.luau -a "$(cat src/server/Services/IslandActivities.luau)"'
local source = SvcLoad.source((...), "IslandActivities", USAGE)
local C = SvcLoad.checker("island_play")
local check = C.check
local V3 = Shim.Vector3

local G = Config.Gate
local RATE = 10 -- the fake PlayerData pays 10 per income second

local function fakeStores()
	local D = { values = {}, updates = 0, budget = 100, names = {} }
	D.stores = {}
	D.service = {
		GetOrderedDataStore = function(_, name)
			local st = D.stores[name]
			if not st then
				st = { name = name, data = {} }
				function st.UpdateAsync(self, key, fn)
					D.updates += 1
					local new = fn(self.data[key])
					if new ~= nil then
						self.data[key] = new
					end
				end
				function st.GetSortedAsync(self, ascending, size, minValue)
					local list = {}
					for k, v in self.data do
						if minValue == nil or v >= minValue then
							table.insert(list, { key = k, value = v })
						end
					end
					table.sort(list, function(a, b)
						return if ascending then a.value < b.value else a.value > b.value
					end)
					return {
						GetCurrentPage = function()
							local out = {}
							for i = 1, math.min(size, #list) do
								out[i] = list[i]
							end
							return out
						end,
					}
				end
				D.stores[name] = st
			end
			return st
		end,
		GetRequestBudgetForRequestType = function()
			return D.budget
		end,
	}
	return D
end

local function setup()
	local sched = SvcLoad.sched()
	local net = SvcLoad.fakeNet()
	local PD = SvcLoad.fakePlayerData(sched, { cash = 0, island = { trials = {}, wrenches = {} } })
	PD.rate = RATE
	local D = fakeStores()
	local cars = {} -- player -> car
	local seated = {}
	local VS = {
		roamCar = function(p)
			return cars[p]
		end,
		occupied = function(p)
			return seated[p] == true
		end,
	}
	local shape = {
		ready = function()
			return true
		end,
		height = function(_, _)
			return 0
		end,
	}
	local byId = {}
	local players = {
		GetPlayers = function()
			local out = {}
			for p in PD.sessions do
				table.insert(out, p)
			end
			return out
		end,
		GetPlayerByUserId = function(_, id)
			return byId[id]
		end,
		GetNameFromUserIdAsync = function(_, id)
			return "Name" .. tostring(id)
		end,
		PlayerAdded = SvcLoad.signal(sched),
		PlayerRemoving = SvcLoad.signal(sched),
	}
	local svc = SvcLoad.load(source, "IslandActivities", {
		sched = sched,
		quiet = true,
		stubs = {
			["Shared.Config.IslandPlay"] = Config,
			["Shared.Config.Vehicles"] = Vehicles,
			["Shared.Island.Activities"] = Activities,
			["Shared.Island.IslandShape"] = shape,
			["Shared.Util.Format"] = Format,
			["Shared.Net.Net"] = net,
			["Services.PlayerData"] = PD,
			["Services.VehicleService"] = VS,
		},
		services = { DataStoreService = D.service, Players = players },
		globals = { Enum = setmetatable({ DataStoreRequestType = setmetatable({}, { __index = function(_, k)
			return k
		end }) }, { __index = SvcLoad.Enum }) },
	})
	local env = { sched = sched, net = net, PD = PD, D = D, cars = cars, seated = seated, svc = svc, shape = shape, byId = byId }
	function env.player(userId, name)
		local root = { Position = V3.new(0, 0, 0) }
		function root.IsA(_, cls)
			return cls == "BasePart"
		end
		local char = {
			FindFirstChild = function(_, n)
				return if n == "HumanoidRootPart" then root else nil
			end,
		}
		local p = { UserId = userId, Name = name, Character = char, root = root }
		byId[userId] = p
		PD.join(p, {})
		return p
	end
	function env.car(p, vehicleId, attrs)
		local car = { pos = V3.new(0, 0, 0), attrs = { VehicleId = vehicleId, Mode = "Roam", Flying = false } }
		for k, v in attrs or {} do
			car.attrs[k] = v
		end
		function car.GetAttribute(self, k)
			return self.attrs[k]
		end
		function car.GetPivot(self)
			return { Position = self.pos }
		end
		cars[p] = car
		seated[p] = true
		return car
	end
	function env.place(p, car, x, y, z)
		local v = V3.new(x, y, z)
		car.pos = v
		p.root.Position = v
	end
	sched.run(function()
		svc.init()
	end)
	return env
end

-- samples of a trial road at `speed`, every tick, from 40 before the start to 40 past the finish
local function samples(id, speed)
	local geo = Activities.trial(id)
	local t = geo.trial
	local path = RoadPath.get(t.road)
	local out = {}
	local s = t.s0 - 40
	while s < t.s1 + 40 do
		local x, _, z = RoadPath.eval(path, s)
		table.insert(out, { x, RoadPath.surfaceY(path, s, 0) + 1, z })
		s += speed * G.tick
	end
	return out, geo
end

local function drive(env, p, car, list, from, to)
	for i = from or 1, to or #list do
		local q = list[i]
		env.place(p, car, q[1], q[2], q[3])
		env.sched.advance(G.tick)
	end
end

local function kinds(env, p)
	local out = {}
	for _, s in env.net.of("IslandPlay", p) do
		table.insert(out, s.args[1])
	end
	return out
end

local function last(env, p, kind)
	local found = nil
	for _, s in env.net.of("IslandPlay", p) do
		if s.args[1] == kind then
			found = s.args[2]
		end
	end
	return found
end

local function count(list, v)
	local n = 0
	for _, x in list do
		if x == v then
			n += 1
		end
	end
	return n
end

-- R1 / R2 ----------------------------------------------------------------------------------------
do
	local env = setup()
	local p = env.player(101, "Ada")
	local car = env.car(p, "F1")
	local vmax = Vehicles.ById.F1.vmax
	local speed = vmax * 0.7
	local list, geo = samples("Brightwater", speed)
	drive(env, p, car, list)
	local k = kinds(env, p)
	check(count(k, "start") == 1, "R1 starts %d", count(k, "start"))
	check(count(k, "cp") == #geo.gates - 2, "R1 cps %d of %d", count(k, "cp"), #geo.gates - 2)
	check(count(k, "finish") == 1, "R1 finishes %d", count(k, "finish"))
	local fin = last(env, p, "finish")
	local want = geo.length / speed
	check(fin and math.abs(fin.time - want) < 0.15, "R1 time %s, drove %.3f", fin and fin.time or "nil", want)
	check(fin and fin.best == true and fin.record == true, "R1 best and record flags")
	local fs, fm = Activities.finishReward(geo)
	local bs, bm = Activities.bestReward(geo)
	local pay = math.floor(math.max(fm, fs * RATE) + math.max(bm, bs * RATE) + 0.5)
	local s = env.PD.get(p)
	check(s.data.cash == pay, "R1 paid %s, want %d", s.data.cash, pay)
	check(fin and fin.cash == pay, "R1 finish says %s", fin and fin.cash or "nil")
	check(s.data.island.trials.Brightwater == fin.time, "R1 best saved %s", tostring(s.data.island.trials.Brightwater))
	local patched = false
	for _, pt in env.PD.patches do
		patched = patched or pt.key == "island"
	end
	check(patched, "R1 island not patched")
	local gold = false
	for _, n in env.net.of("Notify", p) do
		gold = gold or (n.args[2] == "Gold" and string.find(n.args[1], "Brightwater Sprint", 1, true) ~= nil)
	end
	check(gold, "R1 no Gold toast")
	local rec = nil
	for _, sent in env.net.sent do
		if sent.all and sent.args[1] == "records" then
			rec = sent.args[2]
		end
	end
	check(rec and rec.Brightwater and rec.Brightwater.name == "Ada", "R1 record not broadcast")
	-- S1 the write
	env.sched.advance(3)
	local store = env.D.stores[Config.STORE_PREFIX .. "Brightwater" .. Config.STORE_SUFFIX]
	check(store and store.data["101"] == math.floor(fin.time * 1000 + 0.5), "S1 store holds %s", store and tostring(store.data["101"]) or "no store")

	-- R2: slower, straight away
	local cash0 = s.data.cash
	local slow, _ = samples("Brightwater", speed * 0.8)
	drive(env, p, car, slow)
	local f2 = last(env, p, "finish")
	check(f2 and f2.best == false and f2.cash == 0, "R2 a slower run straight after paid %s", f2 and f2.cash or "nil")
	check(s.data.cash == cash0, "R2 cash moved")
	check(s.data.island.trials.Brightwater == fin.time, "R2 the best changed")
	env.sched.advance(Config.Rewards.finishCooldown)
	drive(env, p, car, slow)
	local f3 = last(env, p, "finish")
	local fpay = math.floor(math.max(fm, fs * RATE) + 0.5)
	check(f3 and f3.cash == fpay and s.data.cash == cash0 + fpay, "R2 after the cooldown paid %s, want %d", f3 and f3.cash or "nil", fpay)
	-- S1 a better time already in the store is kept: a faster run queues a write the store refuses
	store.data["101"] = 1000
	local fast = samples("Brightwater", speed * 1.05)
	drive(env, p, car, fast)
	env.sched.advance(10)
	check(store.data["101"] == 1000, "S1 a better stored time was overwritten with %s", tostring(store.data["101"]))
end

-- R3 voids -----------------------------------------------------------------------------------------
do
	local env = setup()
	local p = env.player(202, "Bo")
	local car = env.car(p, "F1")
	local speed = Vehicles.ById.F1.vmax * 0.7
	local list, geo = samples("Glasswater", speed)
	local half = #list // 2
	drive(env, p, car, list, 1, half)
	env.seated[p] = false
	drive(env, p, car, list, half + 1, half + 3)
	local v = last(env, p, "void")
	check(v and string.find(v.reason, "left the car", 1, true), "R3 getting out: %s", v and v.reason or "no void")
	env.seated[p] = true
	-- reset: a jump mid-run
	env.net.sent = {}
	drive(env, p, car, list, 1, half)
	local g = geo.gates[#geo.gates]
	env.place(p, car, g.x - g.tx * 200, g.y, g.z - g.tz * 200)
	env.sched.advance(G.tick)
	v = last(env, p, "void")
	check(v and string.find(v.reason, "reset", 1, true), "R3 a jump: %s", v and v.reason or "no void")
	drive(env, p, car, list, half, #list)
	check(count(kinds(env, p), "finish") == 0, "R3 finished after a reset")
	-- too fast for the car: a Rusty Bike at GP-1 speed is a jump every sample
	env.net.sent = {}
	local bike = env.car(p, "RustyBike")
	drive(env, p, bike, list)
	check(count(kinds(env, p), "finish") == 0, "R3 a bike at GP-1 speed finished")
	-- flying car: never starts
	env.net.sent = {}
	local aero = env.car(p, "AeroFormula")
	drive(env, p, aero, list)
	check(count(kinds(env, p), "start") == 0, "R3 a flying car started a run")
	-- timeout: start, then park
	env.net.sent = {}
	local car2 = env.car(p, "F1")
	drive(env, p, car2, list, 1, 30)
	check(count(kinds(env, p), "start") == 1, "R3 no start before the timeout")
	env.sched.advance(Activities.timeout(geo, Vehicles.ById.F1.vmax) + 5)
	v = last(env, p, "void")
	check(v and string.find(v.reason, "out of time", 1, true), "R3 timeout: %s", v and v.reason or "no void")
end

-- W1 wrenches ---------------------------------------------------------------------------------------
do
	local env = setup()
	local p = env.player(303, "Cy")
	local invoke = env.net.funcs.IslandCollect.OnServerInvoke
	local s = env.PD.get(p)
	local w = Activities.wrench("w06")
	local x, y, z = Activities.wrenchPos(w, nil)
	env.place(p, { }, x + 200, y, z)
	env.sched.advance(0.3)
	local ok, why = invoke(p, "w06")
	check(not ok and why == "Too far away.", "W1 far: %s %s", tostring(ok), tostring(why))
	env.place(p, {}, x + 10, y, z)
	env.sched.advance(0.3)
	local ok2, n = invoke(p, "w06")
	check(ok2 == true and n == 1, "W1 beside: %s %s", tostring(ok2), tostring(n))
	check(s.data.island.wrenches.w06 == true, "W1 not saved")
	check(s.data.cash == math.max(Config.Rewards.wrenchMin, Config.Rewards.wrenchSeconds * RATE), "W1 paid %d", s.data.cash)
	local ok3, why3 = invoke(p, "w06")
	check(not ok3 and why3 == "Too fast.", "W1 inside the gap: %s", tostring(why3))
	env.sched.advance(0.3)
	ok3, why3 = invoke(p, "w06")
	check(not ok3 and why3 == "You already found this one.", "W1 again: %s", tostring(why3))
	env.sched.advance(0.3)
	ok3, why3 = invoke(p, "nope")
	check(not ok3, "W1 unknown id accepted")
	env.sched.advance(0.3)
	ok3 = invoke(p, { "w07" })
	check(not ok3, "W1 a table id accepted")
	-- history: stand by w07, walk away for longer than the history, then ask
	local w7 = Activities.wrench("w07")
	local x7, y7, z7 = Activities.wrenchPos(w7, nil)
	env.place(p, {}, x7, y7, z7)
	env.sched.advance(0.3)
	env.place(p, {}, x7 + 500, y7, z7)
	env.sched.advance(Config.Pickup.history + 0.5)
	ok3, why3 = invoke(p, "w07")
	check(not ok3 and why3 == "Too far away.", "W1 an old position counted: %s", tostring(why3))
	-- height: a ground wrench, standing right over it but far above
	local w19 = Activities.wrench("w19")
	env.place(p, {}, w19.x, 200, w19.z)
	env.sched.advance(0.3)
	ok3, why3 = invoke(p, "w19")
	check(not ok3, "W1 far above a ground wrench accepted")
	-- every wrench: the last pays the bonus
	local before = 0
	for _, spot in Config.Wrenches do
		if not s.data.island.wrenches[spot.id] then
			local wx, wy, wz = Activities.wrenchPos(spot, function()
				return 0
			end)
			env.place(p, {}, wx, wy, wz)
			env.sched.advance(0.3)
			before = s.data.cash
			local okw = invoke(p, spot.id)
			check(okw == true, "W1 %s refused", spot.id)
		end
	end
	local bonus = math.max(Config.Rewards.allMin, Config.Rewards.allSeconds * RATE) + math.max(Config.Rewards.wrenchMin, Config.Rewards.wrenchSeconds * RATE)
	check(s.data.cash - before == bonus, "W1 the last wrench paid %d, want %d", s.data.cash - before, bonus)
end

-- S1 store read and budget ----------------------------------------------------------------------------
do
	local env = setup()
	local name = Config.STORE_PREFIX .. "Anvil" .. Config.STORE_SUFFIX
	local store = env.D.service:GetOrderedDataStore(name)
	store.data["5"] = 1 -- faked: under every car's floor
	store.data["6"] = 90000
	store.data["7"] = 95000
	-- reads go in turn every 30 s from 5 s: Anvil is third
	env.sched.advance(5 + 30 * 3 + 1)
	local rec = nil
	for _, sent in env.net.sent do
		if sent.all and sent.args[1] == "records" then
			rec = sent.args[2]
		end
	end
	check(rec and rec.Anvil and rec.Anvil.time == 90 and rec.Anvil.name == "Name6", "S1 read record %s", rec and rec.Anvil and (rec.Anvil.name .. " " .. rec.Anvil.time) or "none")
	-- a queued best with no budget waits
	local p = env.player(404, "Di")
	env.D.budget = 0
	local car = env.car(p, "F1")
	local list = samples("Anvil", Vehicles.ById.F1.vmax * 0.7)
	drive(env, p, car, list)
	env.sched.advance(10)
	check(store.data["404"] == nil, "S1 written with no budget")
	env.D.budget = 100
	env.sched.advance(10)
	check(type(store.data["404"]) == "number", "S1 not written once the budget is back")
	local fin = last(env, p, "finish")
	check(fin ~= nil, "S1 the Anvil run did not finish")
	-- Ready sends the records
	env.net.handlers.Ready(p)
	check(last(env, p, "records") ~= nil, "S1 no records on Ready")
end

C.finish()
