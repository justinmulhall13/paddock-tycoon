--!strict
-- The central Grand Prix circuit in world space: the lap path (TrackPath-compatible, so
-- TrackPath.nearest/sample work on it), grid slots, the practice spawn, the pit lane and the
-- drivable-zone test the server guard uses. Shared by the server (races, builders) and the client
-- (ghost cars, spectator camera). Deterministic and cached.
local Circuit = require("../Config/Circuit")
local TrackPath = require("./TrackPath")

local CircuitPath = {}

CircuitPath.SURFACE_Y = Circuit.SURFACE_Y
CircuitPath.LIGHTS = Vector3.new(Circuit.Gantry.x, Circuit.Gantry.lightY, Circuit.STRAIGHT_Z)

local HW = Circuit.WIDTH / 2
local ZONE = HW + 40 -- centreline -> outermost drivable runoff (gravel traps reach ~hw + 37)
local CHORD_ZONE = HW + Circuit.CHORD_ZONE -- ... and inside a barrier chord (the chicane's escape road)
local CELL = 32

export type LaneFrame = { position: Vector3, forward: Vector3, right: Vector3, distance: number }
export type Corner = {
	index: number, -- vertex in Circuit.Points
	name: string,
	radius: number,
	turn: number, -- +1 right-hander, -1 left-hander
	centre: Vector3, -- arc centre (surface height)
	entry: Vector3, -- arc start / end on the centreline
	exit: Vector3,
	fromIndex: number, -- path frames covering the arc (fromIndex may be > toIndex across the line)
	toIndex: number,
}

local path: TrackPath.Path? = nil
local grid: { [number]: { number } }? = nil
local lane: { LaneFrame }? = nil
local corners: { Corner }? = nil
local wide: { [number]: boolean }? = nil

function CircuitPath.get(): TrackPath.Path
	local p = path
	if p then
		return p
	end
	local made = TrackPath.fromTrack(Circuit.Track, CFrame.identity, Vector3.new(Circuit.START[1], 0, Circuit.START[2]))
	path = made
	return made
end

local function cellKey(x: number, z: number): number
	return math.floor(x / CELL) * 100000 + math.floor(z / CELL)
end

-- Frame indices bucketed by grid cell (for quick distance queries).
local function frameGrid(): { [number]: { number } }
	local g = grid
	if g then
		return g
	end
	local made: { [number]: { number } } = {}
	for i, f in CircuitPath.get().frames do
		local k = cellKey(f.position.X, f.position.Z)
		local list = made[k]
		if not list then
			list = {}
			made[k] = list
		end
		table.insert(list, i)
	end
	grid = made
	return made
end

-- Horizontal distance from `pos` to the lap centreline, searched within `radius` (math.huge
-- when nothing is that close), and the nearest frame index.
function CircuitPath.distance(pos: Vector3, radius: number): (number, number)
	local frames = CircuitPath.get().frames
	local g = frameGrid()
	local cx, cz = math.floor(pos.X / CELL), math.floor(pos.Z / CELL)
	local span = math.ceil(radius / CELL)
	local best, bestI = radius * radius, 0
	for dx = -span, span do
		for dz = -span, span do
			local list = g[(cx + dx) * 100000 + (cz + dz)]
			if list then
				for _, i in list do
					local p = frames[i].position
					local ex, ez = p.X - pos.X, p.Z - pos.Z
					local d = ex * ex + ez * ez
					if d < best then
						best, bestI = d, i
					end
				end
			end
		end
	end
	if bestI == 0 then
		return math.huge, 0
	end
	return math.sqrt(best), bestI
end

-- Expand an open fillet polyline {x, z, r} (first/last points are plain ends) into a dense
-- list of {x, z}: straights between tangent points and true arcs at every inner vertex.
local function expandOpen(pts: { { number } }): { { number } }
	local out = {}
	local ARC_STEP = math.rad(6)
	for i = 1, #pts do
		local v = pts[i]
		local r = v[3] or 0
		if i == 1 or i == #pts or r <= 0 then
			table.insert(out, { v[1], v[2] })
		else
			local p, q = pts[i - 1], pts[i + 1]
			local ax, az = p[1] - v[1], p[2] - v[2]
			local bx, bz = q[1] - v[1], q[2] - v[2]
			local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
			ax, az, bx, bz = ax / la, az / la, bx / lb, bz / lb
			local half = math.acos(math.clamp(ax * bx + az * bz, -1, 1)) / 2
			local t = r / math.tan(half)
			local mx, mz = ax + bx, az + bz
			local ml = math.sqrt(mx * mx + mz * mz)
			local d = r / math.sin(half)
			local cx, cz = v[1] + mx / ml * d, v[2] + mz / ml * d
			local t1x, t1z = v[1] + ax * t, v[2] + az * t
			local t2x, t2z = v[1] + bx * t, v[2] + bz * t
			local a1 = math.atan2(t1z - cz, t1x - cx)
			local a2 = math.atan2(t2z - cz, t2x - cx)
			local sweep = a2 - a1
			while sweep > math.pi do
				sweep -= 2 * math.pi
			end
			while sweep < -math.pi do
				sweep += 2 * math.pi
			end
			local steps = math.max(2, math.ceil(math.abs(sweep) / ARC_STEP))
			for k = 0, steps do
				local a = a1 + sweep * k / steps
				table.insert(out, { cx + math.cos(a) * r, cz + math.sin(a) * r })
			end
		end
	end
	return out
end

-- Pit lane centreline frames (lane surface height), every ~4 studs from the entry to the exit.
function CircuitPath.pitLane(): { LaneFrame }
	local l = lane
	if l then
		return l
	end
	local dense = expandOpen(Circuit.Pit.points)
	local y = Circuit.Pit.surfaceY
	-- resample at uniform spacing
	local cum = { 0 }
	for i = 2, #dense do
		cum[i] = cum[i - 1] + math.sqrt((dense[i][1] - dense[i - 1][1]) ^ 2 + (dense[i][2] - dense[i - 1][2]) ^ 2)
	end
	local total = cum[#dense]
	local count = math.max(2, math.floor(total / 4 + 0.5))
	local positions = table.create(count + 1)
	local seg = 1
	for k = 0, count do
		local d = total * k / count
		while seg < #dense - 1 and cum[seg + 1] < d do
			seg += 1
		end
		local a, b = dense[seg], dense[seg + 1]
		local len = cum[seg + 1] - cum[seg]
		local u = if len > 0 then (d - cum[seg]) / len else 0
		positions[k + 1] = Vector3.new(a[1] + (b[1] - a[1]) * u, y, a[2] + (b[2] - a[2]) * u)
	end
	local made: { LaneFrame } = table.create(#positions)
	for k = 1, #positions do
		local prev = positions[math.max(1, k - 1)]
		local nxt = positions[math.min(#positions, k + 1)]
		local fwd = (nxt - prev).Unit
		made[k] = {
			position = positions[k],
			forward = fwd,
			right = fwd:Cross(Vector3.yAxis).Unit,
			distance = total * (k - 1) / count,
		}
	end
	lane = made
	return made
end

-- Horizontal distance from `pos` to the pit-lane centreline and the nearest lane frame.
local function laneDistance(pos: Vector3): (number, number)
	local best, bestI = math.huge, 1
	for i, f in CircuitPath.pitLane() do
		local ex, ez = f.position.X - pos.X, f.position.Z - pos.Z
		local d = ex * ex + ez * ez
		if d < best then
			best, bestI = d, i
		end
	end
	return math.sqrt(best), bestI
end

-- On the pit lane proper (off the racing surface, inside the lane edges).
function CircuitPath.onPitLane(pos: Vector3): boolean
	local half = Circuit.Pit.width / 2
	-- quick reject: the lane lives in the south-west quarter and along the main straight
	if pos.Z > -130 or pos.Z < -320 or pos.X < -680 or pos.X > 580 then
		return false
	end
	local d = laneDistance(pos)
	if d > half + 0.5 then
		return false
	end
	local dt = CircuitPath.distance(pos, HW + 2)
	return dt > HW
end

-- Inside the drivable circuit zone: the racing surface plus its runoff out to the barriers, or
-- the pit lane. `margin` grows (+) or shrinks (-) the zone. Heights well above the circuit fail.
function CircuitPath.contains(pos: Vector3, margin: number?): boolean
	local m = margin or 0
	if math.abs(pos.Y - Circuit.SURFACE_Y) > 40 + m then
		return false
	end
	local limit = ZONE + m
	if limit > 0 then
		local d = CircuitPath.distance(pos, limit)
		if d <= limit then
			return true
		end
		-- the escape roads behind barrier chords reach further from the track
		local wl = CHORD_ZONE + m
		local d2, i2 = CircuitPath.distance(pos, wl)
		if d2 <= wl and CircuitPath.wideFrames()[i2] then
			return true
		end
	end
	if pos.Z > -130 or pos.Z < -320 or pos.X < -690 or pos.X > 590 then
		return false
	end
	return laneDistance(pos) <= Circuit.Pit.width / 2 + 2 + m
end

-- Grid box i (1 = pole), on the surface, facing the direction of travel.
function CircuitPath.gridSlot(i: number): CFrame
	local g = Circuit.Grid
	local slot = math.max(1, math.floor(i))
	local back = g.front + (slot - 1) * g.pitch + g.carBack
	local lateral = if slot % 2 == 1 then g.lateral else -g.lateral
	return TrackPath.sample(CircuitPath.get(), -back, lateral)
end

-- Practice spawn: on the pit-lane fast lane at the exit, facing the direction of travel (+X).
function CircuitPath.pitExit(): CFrame
	local s = Circuit.Pit.spawn
	local pos = Vector3.new(s[1], Circuit.Pit.surfaceY, s[2])
	return CFrame.lookAt(pos, pos + Vector3.xAxis)
end

-- Every fillet arc of the layout with the frames it covers (for kerbs, gravel and signage).
function CircuitPath.corners(): { Corner }
	local c = corners
	if c then
		return c
	end
	local p = CircuitPath.get()
	local frames = p.frames
	local V = Circuit.Points
	local n = #V
	local y = Circuit.SURFACE_Y
	local nearest = function(x: number, z: number): number
		local _, i = CircuitPath.distance(Vector3.new(x, y, z), 64)
		if i == 0 then
			local best, bd = 1, math.huge
			for k, f in frames do
				local d = (f.position - Vector3.new(x, y, z)).Magnitude
				if d < bd then
					best, bd = k, d
				end
			end
			return best
		end
		return i
	end
	local made: { Corner } = {}
	for i = 1, n do
		local pv, v, q = V[((i - 2) % n) + 1], V[i], V[(i % n) + 1]
		local ax, az = pv[1] - v[1], pv[2] - v[2]
		local bx, bz = q[1] - v[1], q[2] - v[2]
		local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
		ax, az, bx, bz = ax / la, az / la, bx / lb, bz / lb
		local half = math.acos(math.clamp(ax * bx + az * bz, -1, 1)) / 2
		local r = v[3]
		local t = r / math.tan(half)
		local mx, mz = ax + bx, az + bz
		local ml = math.sqrt(mx * mx + mz * mz)
		local d = r / math.sin(half)
		local cx, cz = v[1] + mx / ml * d, v[2] + mz / ml * d
		local e1x, e1z = v[1] + ax * t, v[2] + az * t
		local e2x, e2z = v[1] + bx * t, v[2] + bz * t
		-- travel direction in is -a; right of travel = (-fz, fx); a right-hander's centre lies there
		local fx, fz = -ax, -az
		local turn = if (cx - e1x) * -fz + (cz - e1z) * fx > 0 then 1 else -1
		local info = Circuit.Corners[i]
		table.insert(made, {
			index = i,
			name = if info then info.name else ("T" .. i),
			radius = r,
			turn = turn,
			centre = Vector3.new(cx, y, cz),
			entry = Vector3.new(e1x, y, e1z),
			exit = Vector3.new(e2x, y, e2z),
			fromIndex = nearest(e1x, e1z),
			toIndex = nearest(e2x, e2z),
		})
	end
	corners = made
	return made
end

-- Path frame indices covered by a configured barrier chord (Circuit.BarrierChords).
function CircuitPath.wideFrames(): { [number]: boolean }
	local w = wide
	if w then
		return w
	end
	local made: { [number]: boolean } = {}
	local cs = CircuitPath.corners()
	local n = #CircuitPath.get().frames
	for _, bc in Circuit.BarrierChords do
		local a, b = cs[bc.from], cs[bc.to]
		if a and b then
			local i = a.fromIndex
			for _ = 1, n do
				made[i] = true
				if i == b.toIndex then
					break
				end
				i = (i % n) + 1
			end
		end
	end
	wide = made
	return made
end

return CircuitPath
