--!strict
-- The rules of the island activities (Config/IslandPlay): time trial gates and runs, the minimum
-- plausible time, rewards, and where each Golden Wrench is. Pure Luau on plain numbers (no Roblox
-- types), so the server (Services/IslandPlay), the client (Controllers/IslandPlay, UI/IslandMap)
-- and tools/test_island_play.luau run the same code.
--
--   Activities.trials()                      { Geometry } in Config order (built once)
--   Activities.trial(id)                     Geometry?
--   Activities.gateHit(g, ax, ay, az, bx, by, bz) -> (hit, f)   the move a->b passes gate g at fraction f
--   Activities.startHit(geo, ax, ay, az, bx, by, bz) -> (hit, f) through the start gate, heading along the road
--   Activities.newRun(geo, vmax, t0) -> Run
--   Activities.step(run, ax, ay, az, bx, by, bz, ta, tb) -> ("cp" | "finish" | nil, crossing time)
--   Activities.minTime(geo, vmax), Activities.timeout(geo, vmax)
--   Activities.jumped(dist, dt, vmax) -> boolean   moved further than any car could (a reset)
--   Activities.check(run, t) -> (ok, reason?)       a finished run's time against the floor
--   Activities.weight(geo); Activities.finishReward(geo) / bestReward(geo) -> (seconds, minimum)
--   Activities.wrenches() -> { Spot }; Activities.wrench(id) -> Spot?
--   Activities.wrenchPos(spot, height?) -> (x, y, z)?   height(x, z) is IslandShape.height (ground spots)
--   Activities.distanceText(studs) -> "850 metres" / "2.4 kilometres"
local IslandPlay = require("../Config/IslandPlay")
local Island = require("../Config/Island")
local RoadPath = require("./RoadPath")

local Activities = {}

export type Gate = {
	s: number,
	x: number,
	y: number,
	z: number,
	tx: number, -- road tangent (unit, horizontal)
	tz: number,
	half: number, -- kerb edge to centre at the gate
	reach: number, -- half + margin: how far from the centre line the gate counts
}

export type Geometry = {
	trial: IslandPlay.Trial,
	index: number,
	gates: { Gate }, -- gates[1] is the start, gates[#gates] the finish
	length: number, -- along the road, s1 - s0
	chords: number, -- the sum of straight lines gate to gate
}

export type Run = {
	geo: Geometry,
	vmax: number,
	t0: number, -- the start crossing time
	nextGate: number, -- the gate to pass next (2 .. #gates)
	splits: { number }, -- crossing times of gates 2.. so far, from t0
}

local G = IslandPlay.Gate
local HAIRPIN_CLEAR = 30 -- studs a checkpoint keeps from either end of a hairpin
local cache: { Geometry }? = nil
local byId: { [string]: Geometry } = {}

local function build(trial: IslandPlay.Trial, index: number): Geometry
	local path = RoadPath.get(trial.road)
	assert(path, "IslandPlay trial " .. trial.id .. ": no road " .. trial.road)
	local s0 = math.clamp(trial.s0, 0, path.length)
	local s1 = math.clamp(trial.s1, 0, path.length)
	local n = math.max(1, math.floor(math.abs(s1 - s0) / trial.every + 0.5))
	local gates: { Gate } = {}
	local chords = 0
	for i = 0, n do
		local s = s0 + (s1 - s0) * i / n
		-- a checkpoint never stands in a hairpin (its line would cut across the bend): moved just
		-- clear of it, to the nearer end
		if i > 0 and i < n then
			for _, hp in path.hairpins do
				if s > hp[1] - HAIRPIN_CLEAR and s < hp[2] + HAIRPIN_CLEAR then
					s = if s - hp[1] < hp[2] - s then hp[1] - HAIRPIN_CLEAR - 10 else hp[2] + HAIRPIN_CLEAR + 10
				end
			end
		end
		local x, _, z, tx, tz = RoadPath.eval(path, s)
		local y = RoadPath.surfaceY(path, s, 0)
		local len = math.sqrt(tx * tx + tz * tz)
		if len > 1e-6 then
			tx, tz = tx / len, tz / len
		end
		if s1 < s0 then
			tx, tz = -tx, -tz
		end
		local half = RoadPath.halfAt(path, s)
		local g: Gate = { s = s, x = x, y = y, z = z, tx = tx, tz = tz, half = half, reach = half + G.margin }
		local prev = gates[#gates]
		if prev then
			chords += math.sqrt((x - prev.x) ^ 2 + (y - prev.y) ^ 2 + (z - prev.z) ^ 2)
		end
		table.insert(gates, g)
	end
	return { trial = trial, index = index, gates = gates, length = math.abs(s1 - s0), chords = chords }
end

function Activities.trials(): { Geometry }
	local c = cache
	if c then
		return c
	end
	local list: { Geometry } = {}
	for i, t in IslandPlay.Trials do
		local geo = build(t, i)
		list[i] = geo
		byId[t.id] = geo
	end
	cache = list
	return list
end

function Activities.trial(id: string): Geometry?
	Activities.trials()
	return byId[id]
end

-- The move a -> b passes gate g when its closest approach to the gate's centre point, measured
-- across the road (the gate is a line square to the road), is within the gate's reach and the move
-- crosses the gate's line. Returns the fraction of the move at the crossing.
function Activities.gateHit(g: Gate, ax: number, ay: number, az: number, bx: number, by: number, bz: number): (boolean, number)
	-- along-road coordinate of both ends relative to the gate
	local da = (ax - g.x) * g.tx + (az - g.z) * g.tz
	local db = (bx - g.x) * g.tx + (bz - g.z) * g.tz
	local f: number
	if da <= 0 and db >= 0 then
		f = if db - da > 1e-9 then -da / (db - da) else 0
	elseif da >= 0 and db <= 0 then
		f = if da - db > 1e-9 then da / (da - db) else 0
	else
		return false, 0
	end
	local x = ax + (bx - ax) * f
	local y = ay + (by - ay) * f
	local z = az + (bz - az) * f
	-- across-road distance at the crossing (the line through the gate square to the tangent)
	local across = math.abs((x - g.x) * -g.tz + (z - g.z) * g.tx)
	if across > g.reach or math.abs(y - g.y) > G.height then
		return false, 0
	end
	return true, f
end

-- Through the start gate, moving along the road (the start gate counts in one direction only).
function Activities.startHit(geo: Geometry, ax: number, ay: number, az: number, bx: number, by: number, bz: number): (boolean, number)
	local g = geo.gates[1]
	local mx, mz = bx - ax, bz - az
	local len = math.sqrt(mx * mx + mz * mz)
	if len < 1e-6 or (mx * g.tx + mz * g.tz) / len < G.startDot then
		return false, 0
	end
	return Activities.gateHit(g, ax, ay, az, bx, by, bz)
end

function Activities.newRun(geo: Geometry, vmax: number, t0: number): Run
	return { geo = geo, vmax = vmax, t0 = t0, nextGate = 2, splits = {} }
end

-- One sample of the car: the move a -> b between times ta and tb. Passing the next gate (only that
-- one: gates must come in order) returns "cp" or, for the last, "finish", with the crossing time.
function Activities.step(run: Run, ax: number, ay: number, az: number, bx: number, by: number, bz: number, ta: number, tb: number): (string?, number)
	local gates = run.geo.gates
	local g = gates[run.nextGate]
	if not g then
		return nil, 0
	end
	local hit, f = Activities.gateHit(g, ax, ay, az, bx, by, bz)
	if not hit then
		return nil, 0
	end
	local t = ta + (tb - ta) * f
	table.insert(run.splits, t - run.t0)
	run.nextGate += 1
	return if run.nextGate > #gates then "finish" else "cp", t
end

function Activities.minTime(geo: Geometry, vmax: number): number
	return geo.chords / (math.max(vmax, 1) * G.speedFactor)
end

function Activities.timeout(geo: Geometry, vmax: number): number
	return G.timeoutBase + geo.length / (math.max(vmax, 1) * G.timeoutShare)
end

function Activities.jumped(dist: number, dt: number, vmax: number): boolean
	return dist > (G.jumpSpeed * vmax + G.jumpPad) * math.max(dt, 0.05)
end

-- A finished run: every gate passed, not faster than the car can go, and no split faster than its chord allows.
function Activities.check(run: Run, t: number): (boolean, string?)
	local gates = run.geo.gates
	if run.nextGate <= #gates or #run.splits ~= #gates - 1 then
		return false, "Not every checkpoint was passed."
	end
	if t ~= t or t <= 0 or t < Activities.minTime(run.geo, run.vmax) then
		return false, "That time is not possible in this vehicle."
	end
	local prev = 0
	for i, split in run.splits do
		local a, b = gates[i], gates[i + 1]
		local chord = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2 + (b.z - a.z) ^ 2)
		if split - prev < chord / (G.jumpSpeed * run.vmax + G.jumpPad) then
			return false, "That time is not possible in this vehicle."
		end
		prev = split
	end
	return true, nil
end

local R = IslandPlay.Rewards

function Activities.weight(geo: Geometry): number
	return math.clamp(geo.length / R.weightPer, R.weightMin, R.weightMax)
end

function Activities.finishReward(geo: Geometry): (number, number)
	local w = Activities.weight(geo)
	return R.finishSeconds * w, math.floor(R.finishMin * w)
end

function Activities.bestReward(geo: Geometry): (number, number)
	local w = Activities.weight(geo)
	return R.bestSeconds * w, math.floor(R.bestMin * w)
end

-- Wrenches ------------------------------------------------------------------------------------

local wrenchById: { [string]: IslandPlay.Spot } = {}
for _, w in IslandPlay.Wrenches do
	wrenchById[w.id] = w
end

function Activities.wrenches(): { IslandPlay.Spot }
	return IslandPlay.Wrenches
end

function Activities.wrench(id: any): IslandPlay.Spot?
	return if type(id) == "string" then wrenchById[id] else nil
end

local padById: { [string]: Island.Pad } = {}
for _, p in Island.Pads do
	padById[p.id] = p
end

-- The wrench's hover point. Ground spots need height (IslandShape.height): nil until it is given.
function Activities.wrenchPos(spot: IslandPlay.Spot, height: ((number, number) -> number)?): (number?, number?, number?)
	local lift = IslandPlay.Pickup.lift
	if spot.road then
		local path = RoadPath.get(spot.road)
		if not path then
			return nil, nil, nil
		end
		local s = math.clamp(spot.s or 0, 0, path.length)
		local q = spot.q or 0
		local x, _, z, tx, tz = RoadPath.eval(path, s)
		local len = math.sqrt(tx * tx + tz * tz)
		if len > 1e-6 then
			tx, tz = tx / len, tz / len
		end
		-- left of the heading (tx, tz) is (-tz, tx) in x-east z-north
		return x - tz * q, RoadPath.surfaceY(path, s, q) + lift, z + tx * q
	elseif spot.pad then
		local p = padById[spot.pad]
		if not p then
			return nil, nil, nil
		end
		local a = math.rad(p.rot or 0)
		local ux, uz = math.cos(a), math.sin(a)
		local u, v = spot.u or 0, spot.v or 0
		return p.x + ux * u - uz * v, p.y + lift, p.z + uz * u + ux * v
	elseif spot.ground then
		local x, z = spot.x or 0, spot.z or 0
		if not height then
			return nil, nil, nil
		end
		return x, height(x, z) + lift, z
	end
	return spot.x, (spot.y or 0) + lift, spot.z
end

-- Horizontal position only (the map and the server's horizontal check need no height).
function Activities.wrenchXZ(spot: IslandPlay.Spot): (number, number)
	if spot.ground then
		return spot.x or 0, spot.z or 0
	end
	local x, _, z = Activities.wrenchPos(spot, nil)
	return x or 0, z or 0
end

-- Distances in words (no abbreviations on screen). A stud is shown at the speedometer's scale
-- (Vehicles.DISPLAY_SPEED_SCALE 1.6 km/h per stud/s: 1 stud = 0.444 metres).
Activities.METRES_PER_STUD = 1.6 / 3.6
function Activities.distanceText(studs: number): string
	local m = math.max(0, studs) * Activities.METRES_PER_STUD
	if m < 1000 then
		local r = math.floor(m / 10 + 0.5) * 10
		return ("%d metres"):format(r)
	end
	return ("%.1f kilometres"):format(m / 1000)
end

return Activities
