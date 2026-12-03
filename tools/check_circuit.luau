--!strict
-- Validates the Grand Prix circuit layout (src/shared/Config/Circuit.luau) the way the builders
-- expand it: lap length, corner radii (none under r 52), zone bounds, self-clearance (track never
-- closer to itself than width + 2 x runoff except at the intended hairpins), plaza/stand/board
-- clearance, the pit lane and the footbridges, and the sector fractions.
-- Run: luau tools/check_circuit.luau
local Tracks = require("../src/shared/Config/Tracks")
local Circuit = require("../src/shared/Config/Circuit")
local World = require("../src/shared/Config/World")

local ok = true
local function fail(msg: string)
	ok = false
	print("FAIL " .. msg)
end

local T = Circuit.Track
local W, hw = T.width, T.width / 2
local P = Tracks.expand(T)
local n = #P

-- cumulative distance, start index nearest the start line
local cum = { 0 }
for i = 2, n do
	cum[i] = cum[i - 1] + math.sqrt((P[i][1] - P[i - 1][1]) ^ 2 + (P[i][2] - P[i - 1][2]) ^ 2)
end
local total = cum[n] + math.sqrt((P[1][1] - P[n][1]) ^ 2 + (P[1][2] - P[n][2]) ^ 2)
local function nearestIdx(x: number, z: number): (number, number)
	local best, bd = 1, math.huge
	for i, p in P do
		local d = math.sqrt((p[1] - x) ^ 2 + (p[2] - z) ^ 2)
		if d < bd then
			best, bd = i, d
		end
	end
	return best, bd
end
local s0 = nearestIdx(Circuit.START[1], Circuit.START[2])
local function lapFrac(i: number): number
	return ((cum[i] - cum[s0]) % total) / total
end
print(("length %.0f studs (config approxLength %d)"):format(total, T.approxLength))
if total < 4500 or total > 5500 then
	fail("lap length outside 4500..5500")
end
if math.abs(total - T.approxLength) > 25 then
	fail(("approxLength is stale: set it to %d"):format(math.floor(total + 0.5)))
end

-- radii: owner, 2026-12-03, "too many super sharp turns ease up the turns slightly". T1, the
-- bus-stop chicane, the hairpin and the top of the V went from r 40-45 to r 52-59; no corner may
-- tighten back past r 52, or the slow, fiddly corners he asked to lose come back.
local MIN_CORNER_RADIUS = 52
local sharpest, sharpestAt = math.huge, 0
for i, v in T.points do
	local r = v[3] or 0
	if r < sharpest then
		sharpest, sharpestAt = r, i
	end
	if r < MIN_CORNER_RADIUS then
		local info = Circuit.Corners[i]
		fail(("vertex %d (%s) radius %d is tighter than the r %d floor"):format(i, if info then info.name else "?", r, MIN_CORNER_RADIUS))
	end
end
print(("corners: sharpest r %d at vertex %d (floor r %d)"):format(sharpest, sharpestAt, MIN_CORNER_RADIUS))

-- zone bounds (track edge + barrier must stay inside the circuit zone)
local HX, HZ = World.CIRCUIT_HALF_X, World.CIRCUIT_HALF_Z
local worst, wx, wz = math.huge, 0, 0
for _, p in P do
	local room = math.min(HX - math.abs(p[1]), HZ - math.abs(p[2])) - hw - Circuit.BARRIER_CORNER
	if room < worst then
		worst, wx, wz = room, p[1], p[2]
	end
end
print(("zone: tightest spare beyond the barrier %.1f at (%.0f,%.0f)"):format(worst, wx, wz))
if worst < 2 then
	fail("barrier leaves the circuit zone")
end

-- self-clearance; the hairpin (11-12) and the V (13) legs converge on purpose
local need = W + 2 * Circuit.RUNOFF
local intended = { 11, 12, 13 }
local function nearVertex(x: number, z: number, r: number): number?
	for _, k in intended do
		local v = T.points[k]
		if math.sqrt((v[1] - x) ^ 2 + (v[2] - z) ^ 2) < r then
			return k
		end
	end
	return nil
end
local minSep, where = math.huge, ""
for i = 1, n do
	for j = i + 1, n do
		local along = math.min(cum[j] - cum[i], total - (cum[j] - cum[i]))
		if along > W * 3.5 then
			local a, b = P[i], P[j]
			local d = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
			if d < need then
				local k = nearVertex(a[1], a[2], 170) or nearVertex(b[1], b[2], 170)
				if not k then
					fail(("sections %.1f apart at (%.0f,%.0f)-(%.0f,%.0f)"):format(d, a[1], a[2], b[1], b[2]))
				end
			end
			if d < minSep and not nearVertex(a[1], a[2], 170) then
				minSep = d
				where = ("(%.0f,%.0f)-(%.0f,%.0f)"):format(a[1], a[2], b[1], b[2])
			end
		end
	end
end
print(("closest separate sections %.1f (need %d) %s"):format(minSep, need, where))

local function distToTrack(x: number, z: number): number
	local _, d = nearestIdx(x, z)
	return d
end

-- plaza: keep the paving clear of the barriers (edge + barrier + 20)
do
	local pz = Circuit.Plaza
	local best = math.huge
	for _, p in P do
		local dx = math.max(pz.x0 - p[1], 0, p[1] - pz.x1)
		local dz = math.max(pz.z0 - p[2], 0, p[2] - pz.z1)
		best = math.min(best, math.sqrt(dx * dx + dz * dz))
	end
	print(("plaza: track edge %.1f from the paving"):format(best - hw))
	if best - hw < Circuit.BARRIER_CORNER + 20 then
		fail("plaza too close to the track")
	end
end

-- grandstands: every corner of the footprint behind the barrier + catch fence and inside the zone
for _, s in Circuit.Stands do
	local rx, rz = s.fz, -s.fx -- along the front
	for _, u in { -0.5, -0.25, 0, 0.25, 0.5 } do
		for _, v in { 0, 1 } do
			local x = s.x + rx * u * s.length - s.fx * v * s.depth
			local z = s.z + rz * u * s.length - s.fz * v * s.depth
			local d = distToTrack(x, z)
			if d < hw + Circuit.BARRIER_STRAIGHT + 4 then
				fail(("stand %s corner (%.0f,%.0f) only %.1f from the centreline"):format(s.name, x, z, d))
			end
			if math.abs(x) > HX or math.abs(z) > HZ then
				fail(("stand %s leaves the zone at (%.0f,%.0f)"):format(s.name, x, z))
			end
		end
	end
end

-- the hub (Circuit.Hub): the spawn, the race lobby and the finish arrival in one, on the infield
-- plaza (owner, 2026-12-03). The RACE LOBBY pad (padRadius) on the paving, 10 in from its edge, and
-- clear of every prop WorldHub puts on the plaza: the monument's dais, its six team flags, the four
-- planters, the daily kiosk, the corner lamps, the Robux showroom and the three leaderboards (legs
-- and frames). The spawn square (2 x spread, the SpawnLocation) fits inside the pad's dark centre,
-- and every arrival point of the spread is in front of all three boards' screens, 25 to 50 studs
-- from each, facing TOP EARNERS.
do
	local H = Circuit.Hub
	local pz = Circuit.Plaza
	local MARGIN = 3 -- studs of open paving between the pad's rim and anything standing on the plaza
	local things = {
		{ name = "monument dais", x = 0, z = 0, r = 24 },
		{ name = "planter", x = 40, z = 62, r = 6 },
		{ name = "planter", x = 40, z = -62, r = 6 },
		{ name = "planter", x = -40, z = 62, r = 6 },
		{ name = "planter", x = -40, z = -62, r = 6 },
		{ name = "daily kiosk", x = 0, z = -62, r = 12 },
	}
	-- WorldHub plazaFloor: flags at 36 from the centre (foot 1.8 wide) and lamps 14 / 4 in from the corners
	for _, deg in { -165, -145, -125, -55, -35, -15 } do
		local r = math.rad(deg)
		table.insert(things, { name = "team flag", x = math.cos(r) * 36, z = math.sin(r) * 36, r = 1 })
	end
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			table.insert(things, { name = "corner lamp", x = sx * (pz.x1 - 14), z = sz * (pz.z1 - 4), r = 1 })
		end
	end
	local R = H.padRadius
	if H.x - R < pz.x0 + 10 or H.x + R > pz.x1 - 10 or H.z - R < pz.z0 + 10 or H.z + R > pz.z1 - 10 then
		fail(("hub pad (%.0f,%.0f) r %.0f is off the plaza paving"):format(H.x, H.z, R))
	end
	for _, t in things do
		local d = math.sqrt((H.x - t.x) ^ 2 + (H.z - t.z) ^ 2)
		if d < R + t.r + MARGIN then
			fail(("hub pad only %.1f from the %s at (%.0f,%.0f)"):format(d - R - t.r, t.name, t.x, t.z))
		end
	end
	-- WorldHub showroom: floor x -124..-62, z -40..40; roof overhang to x -54, z +-42
	do
		local dx = math.max(-124 - H.x, 0, H.x - -54)
		local dz = math.max(-42 - H.z, 0, H.z - 42)
		if math.sqrt(dx * dx + dz * dz) < R + MARGIN then
			fail("hub pad under the Robux showroom")
		end
	end
	-- each board: a 24-wide frame (1.4 deep, legs 1.4) across its facing at `at`
	for _, b in Circuit.PlazaBoards do
		local fx, fz = b.face[1] - b.at[1], b.face[2] - b.at[2]
		local n = math.sqrt(fx * fx + fz * fz)
		local rx, rz = -fz / n, fx / n -- along the frame
		local px, pz2 = H.x - b.at[1], H.z - b.at[2]
		local along = math.clamp(px * rx + pz2 * rz, -12.2, 12.2)
		local cx, cz = b.at[1] + rx * along, b.at[2] + rz * along
		local d = math.sqrt((H.x - cx) ^ 2 + (H.z - cz) ^ 2) - 1
		if d < R + MARGIN then
			fail(("hub pad only %.1f from the %s board"):format(d - R, b.title))
		end
	end
	if H.spread * math.sqrt(2) > R - 1.7 then
		fail(("hub spawn square (%d across) leaves the pad's dark centre"):format(2 * H.spread))
	end
	local looksAtBoard = false
	for _, b in Circuit.PlazaBoards do
		if b.at[1] == H.lookX and b.at[2] == H.lookZ then
			looksAtBoard = b.title == "TOP EARNERS"
		end
	end
	if not looksAtBoard then
		fail(("hub arrivals face (%.0f,%.0f), not TOP EARNERS"):format(H.lookX, H.lookZ))
	end
	for k = 0, 15 do
		local a = k * math.pi / 8
		for _, r in { 0, H.spread } do
			local x, z = H.x + math.cos(a) * r, H.z + math.sin(a) * r
			for _, b in Circuit.PlazaBoards do
				local fx, fz = b.face[1] - b.at[1], b.face[2] - b.at[2]
				local dx, dz = x - b.at[1], z - b.at[2]
				local d = math.sqrt(dx * dx + dz * dz)
				local facing = (fx * dx + fz * dz) / (math.sqrt(fx * fx + fz * fz) * d)
				if d < 25 or d > 50 or facing < 0.6 then
					fail(("hub arrival (%.0f,%.0f): the %s board is %.0f away, facing %.2f"):format(x, z, b.title, d, facing))
				end
			end
		end
	end
	print(("hub: pad (%d,%d) r %d on the plaza, arrivals within %d, in front of the %d plaza boards"):format(H.x, H.z, R, H.spread, #Circuit.PlazaBoards))
end

-- record board
do
	local b = Circuit.RecordBoard
	for _, dx in { -b.width / 2, 0, b.width / 2 } do
		local d = distToTrack(b.x + dx, b.z)
		if d < hw + 30 then
			fail(("record board only %.1f from the centreline"):format(d))
		end
	end
end

-- footbridges: each deck crosses exactly one straight piece of track at right angles, stair feet
-- on the promenade (outer) and in the infield clear of the barriers
for _, br in Circuit.Bridges do
	local rise = br.deckY - 0.3
	for _, run in { math.abs(br.footOut - br.deckOut), math.abs(br.deckIn - br.footIn) } do
		local ang = math.deg(math.atan(rise / run))
		if ang > 35 then
			fail(("%s stairs %.1f degrees"):format(br.name, ang))
		end
	end
	local zLo, zHi = math.min(br.deckOut, br.deckIn), math.max(br.deckOut, br.deckIn)
	local crossed = 0
	for i, p in P do
		if math.abs(p[1] - br.x) < 6 and p[2] > zLo and p[2] < zHi then
			crossed += 1
			local q = P[(i % n) + 1]
			if math.abs(q[2] - p[2]) > 0.5 then
				fail(("%s crosses the track on a bend at (%.0f,%.0f)"):format(br.name, p[1], p[2]))
			end
		end
	end
	if crossed == 0 then
		fail(br.name .. " does not cross the track")
	end
	for _, z in { br.footIn, br.deckIn } do
		local d = distToTrack(br.x, z)
		if d < hw + Circuit.BARRIER_STRAIGHT + 4 then
			fail(("%s infield end %.1f from the centreline"):format(br.name, d))
		end
	end
	if math.abs(br.footOut) < World.PROMENADE_INNER or math.abs(br.footOut) > World.ROW_EDGE then
		fail(br.name .. " promenade stair foot is not on the promenade")
	end
	print(("%s: stairs %.1f / %.1f degrees"):format(br.name, math.deg(math.atan(rise / math.abs(br.footOut - br.deckOut))), math.deg(math.atan(rise / math.abs(br.deckIn - br.footIn)))))
end

-- pit lane: expand the open polyline and check its separate part stays clear of the track
do
	local pit = Circuit.Pit
	local pts = pit.points
	local lane: { { number } } = {}
	for i = 1, #pts do
		local v = pts[i]
		if i == 1 or i == #pts or v[3] == 0 then
			table.insert(lane, { v[1], v[2] })
		else
			local p, q = pts[i - 1], pts[i + 1]
			local ax, az = p[1] - v[1], p[2] - v[2]
			local bx, bz = q[1] - v[1], q[2] - v[2]
			local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
			ax, az, bx, bz = ax / la, az / la, bx / lb, bz / lb
			local half = math.acos(math.clamp(ax * bx + az * bz, -1, 1)) / 2
			local t = v[3] / math.tan(half)
			if t > la / 2 or t > lb / 2 then
				fail(("pit vertex %d radius too big"):format(i))
			end
			table.insert(lane, { v[1] + ax * t, v[2] + az * t })
			table.insert(lane, { v[1] + bx * t, v[2] + bz * t })
		end
	end
	local closest = math.huge
	for k = 1, #lane - 1 do
		local a, b = lane[k], lane[k + 1]
		local len = math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
		for s = 0, len, 2 do
			local x, z = a[1] + (b[1] - a[1]) * s / len, a[2] + (b[2] - a[2]) * s / len
			if x > pit.wallFrom and x < pit.wallTo then
				closest = math.min(closest, distToTrack(x, z))
			end
		end
	end
	print(("pit lane: centreline %.1f from the track along the wall (need >= %.1f)"):format(closest, hw + 2.5 + pit.width / 2))
	if closest < hw + 2.5 + pit.width / 2 - 0.5 then
		fail("pit lane too close to the track")
	end
end

-- sectors: report the lap fractions of the sector points (back straight x = 600, west straight z = 0)
do
	local i1 = nearestIdx(600, 300)
	local i2 = nearestIdx(-880, 0)
	local f1, f2 = lapFrac(i1), lapFrac(i2)
	print(("sector lines at %.3f and %.3f (config %.3f, %.3f)"):format(f1, f2, T.sectors[1], T.sectors[2]))
	if math.abs(f1 - T.sectors[1]) > 0.004 or math.abs(f2 - T.sectors[2]) > 0.004 then
		fail("sector fractions are stale")
	end
end

-- Where the racing surface and the pit lane meet the turf (Build/CircuitEdge, the same quads
-- Build/Circuit lays): the asphalt, kerbs, shoulders, verges, gravel and the pit lane with its verge
-- become one height field (the highest surface over a point, else the turf), sampled across the
-- lap at every station and between them from the centreline out into the turf, along the lap at
-- fixed offsets past the track edge, and across the pit lane at every frame. A step (a face steeper
-- than 30 degrees, its height summed over consecutive samples) may be TrackEdge.MAX_STEP high at
-- most and the surface under any sample may tilt TrackEdge.MAX_SLOPE_DEG at most. Samples nearer
-- another part of the lap belong to that part; the pit wall's footprint (a wall: no wheel goes
-- there) and the pit building's side of the lane (its floor, Build/Circuit's pitBuilding) are left
-- out.
do
	local Shim = require("./lib/rbxshim")
	local Spline = require("../src/shared/Util/Spline")
	local TrackPath = require("../src/shared/Track/TrackPath")
	local CircuitPath = require("../src/shared/Track/CircuitPath")
	local TrackEdge = require("../src/server/Build/TrackEdge")
	local CircuitEdge = require("../src/server/Build/CircuitEdge")
	local Teams = require("../src/shared/Config/Teams")
	local CF: any = Shim.CFrame
	CF.identity = CF.identity or CF.new()
	for _, fn in { Spline.frames, TrackPath.get, CircuitPath.get, TrackEdge.new, CircuitEdge.layout } :: { any } do
		Shim.install(fn)
	end
	do
		local mt: any = getmetatable(CF.new())
		local old: any = mt.__index
		mt.__index = function(t: any, k: string): any
			if k == "ToOrientation" then
				return function(c: any): (number, number, number)
					local lv = c.LookVector
					return 0, math.atan2(-lv.X, -lv.Z), 0
				end
			end
			if type(old) == "function" then
				return (old :: (any, string) -> any)(t, k)
			end
			return old[k]
		end
	end
	local V3 = Shim.Vector3
	local pit = Circuit.Pit
	local PIT_WALL = pit.width / 2 + 2 -- Build/Circuit: lane centre -> pit wall centreline
	local bx0, bx1 = pit.garageX0, pit.garageX0 + #Teams.List * pit.garageBay
	CircuitEdge.init(Circuit, CircuitPath, bx0, bx1)
	local TURF = CircuitEdge.TURF_Y
	local STEEP = math.tan(math.rad(30))
	local CELL = 6

	-- height field over triangles (as Geometry.quad splits a quad: p1 p2 p3, p1 p3 p4)
	local grid: { [number]: { { number } } } = {}
	local function key(cx: number, cz: number): number
		return (cx + 8192) * 16384 + (cz + 8192)
	end
	local function tri(a: any, b: any, c: any)
		local ux, uy, uz = b.X - a.X, b.Y - a.Y, b.Z - a.Z
		local vx, vy, vz = c.X - a.X, c.Y - a.Y, c.Z - a.Z
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
		local len = math.sqrt(nx * nx + ny * ny + nz * nz)
		if len < 1e-9 or math.abs(ny) < 1e-9 then
			return
		end
		local t = { a.X, a.Z, b.X, b.Z, c.X, c.Z, a.Y, nx / ny, nz / ny, math.deg(math.acos(math.abs(ny) / len)) }
		for cx = math.floor(math.min(a.X, b.X, c.X) / CELL), math.floor(math.max(a.X, b.X, c.X) / CELL) do
			for cz = math.floor(math.min(a.Z, b.Z, c.Z) / CELL), math.floor(math.max(a.Z, b.Z, c.Z) / CELL) do
				local k = key(cx, cz)
				local l = grid[k]
				if not l then
					l = {}
					grid[k] = l
				end
				table.insert(l, t)
			end
		end
	end
	local function emit(p1: any, p2: any, p3: any, p4: any, _kind: string, _k: number, _x: number)
		tri(p1, p2, p3)
		tri(p1, p3, p4)
	end
	local function height(x: number, z: number): (number, number)
		local l = grid[key(math.floor(x / CELL), math.floor(z / CELL))]
		local best, tilt = TURF, 0
		if l then
			for _, t in l do
				local ax, az = t[1], t[2]
				local e1x, e1z, e2x, e2z = t[3] - ax, t[4] - az, t[5] - ax, t[6] - az
				local px, pz = x - ax, z - az
				local d = e1x * e2z - e1z * e2x
				local s1 = (px * e2z - pz * e2x) / d
				local r1 = (e1x * pz - e1z * px) / d
				if s1 >= -1e-7 and r1 >= -1e-7 and s1 + r1 <= 1 + 1e-7 then
					local y = t[7] - t[8] * px - t[9] * pz
					if y > best + 1e-9 then
						best, tilt = y, t[10]
					end
				end
			end
		end
		return best, tilt
	end
	CircuitEdge.surfaceQuads(emit)
	CircuitEdge.edgeQuads(emit)
	CircuitEdge.gravelQuads(emit)
	CircuitEdge.laneQuads(PIT_WALL, emit)

	local L = CircuitEdge.lane(PIT_WALL)
	local lf = L.frames
	-- the pit wall: lane frames wallStart .. wallEnd, PIT_WALL to the left of the lane centre, up
	-- to 1.8 thick
	local wallCells: { [number]: { number } } = {}
	for i = L.wallStart, L.wallEnd do
		local f = lf[i]
		local c = f.position - f.right * PIT_WALL
		local k = key(math.floor(c.X / 8), math.floor(c.Z / 8))
		local l = wallCells[k]
		if not l then
			l = {}
			wallCells[k] = l
		end
		table.insert(l, i)
	end
	local function inWall(x: number, z: number): boolean
		local cx, cz = math.floor(x / 8), math.floor(z / 8)
		for gx = cx - 1, cx + 1 do
			for gz = cz - 1, cz + 1 do
				local l = wallCells[key(gx, gz)]
				if l then
					for _, i in l do
						local f = lf[i]
						local dx, dz = x - f.position.X, z - f.position.Z
						local along = dx * f.forward.X + dz * f.forward.Z
						local lat = dx * f.right.X + dz * f.right.Z
						if math.abs(along) < 1.6 and math.abs(lat + PIT_WALL) < 1.0 then
							return true
						end
					end
				end
			end
		end
		return false
	end
	local function besideBuilding(x: number, z: number): boolean
		return x > bx0 - 4 and x < bx1 + 4 and z > pit.garageFront - 1.5 and z < pit.garageFront + pit.garageDepth
	end
	local worst = { step = 0, stepAt = "", slope = 0, slopeAt = "" }
	local function scan(nextPoint: () -> (number?, number?, string?))
		local ph: number?, px, pz = nil, 0, 0
		local face, faceAt = 0, ""
		local function endFace()
			if math.abs(face) > worst.step then
				worst.step, worst.stepAt = math.abs(face), faceAt
			end
			face = 0
		end
		while true do
			local x, z, where = nextPoint()
			if x == nil then
				break
			end
			if x ~= x then
				endFace()
				ph = nil
			else
				local h, tilt = height(x :: number, z :: number)
				local prev = ph
				if prev then
					local d = math.sqrt(((x :: number) - px) ^ 2 + ((z :: number) - pz) ^ 2)
					local dh = h - prev
					if d > 0 and math.abs(dh) / d > STEEP then
						if face ~= 0 and (face > 0) ~= (dh > 0) then
							endFace()
						end
						if face == 0 then
							faceAt = where :: string
						end
						face += dh
					else
						endFace()
					end
				end
				if tilt > worst.slope then
					worst.slope, worst.slopeAt = tilt, where :: string
				end
				ph, px, pz = h, x :: number, z :: number
			end
		end
		endFace()
	end
	local NAN = 0 / 0
	local GP_HW = Circuit.WIDTH / 2
	local function other(x: number, z: number, off: number): boolean
		local d = CircuitPath.distance(V3.new(x, Circuit.SURFACE_Y, z), math.abs(off) + 8)
		return d < math.abs(off) - 1.5
	end
	local function skip(x: number, z: number, off: number): boolean
		return other(x, z, off) or inWall(x, z) or besideBuilding(x, z)
	end
	local list, _, lap = CircuitEdge.layout()
	local far = GP_HW + CircuitEdge.KERB_W + CircuitEdge.VERGE_W + 4
	-- across the lap, at every station and three points between
	for j = 1, #list do
		local a, b = list[j], list[(j % #list) + 1]
		for q = 0, 3 do
			local u = q / 4
			for _, side in { -1, 1 } do
				-- out to where the section is nearer another part of the lap (checked every half stud)
				local lim = far
				for o = GP_HW, far, 0.5 do
					local p = CircuitEdge.point(a, b, u, side * o, 0)
					if other(p.X, p.Z, o) then
						lim = o - 0.5
						break
					end
				end
				local o = GP_HW - 1
				scan(function()
					if o > lim then
						return nil, nil, nil
					end
					local off = o
					o += 0.025
					local p = CircuitEdge.point(a, b, u, side * off, 0)
					if inWall(p.X, p.Z) or besideBuilding(p.X, p.Z) then
						return NAN, NAN, ""
					end
					return p.X, p.Z, ("station %d +%.2f side %d %.2f past the edge (%.0f, %.0f)"):format(j, u, side, off - GP_HW, p.X, p.Z)
				end)
			end
		end
	end
	-- along the lap at fixed offsets past the edge
	for _, side in { -1, 1 } do
		for _, dd in { 0.3, 1.5, 2.95, 3.05, 4, 5.4, 6.5, 8 } do
			local off = side * (GP_HW + dd)
			local j, t, m = 1, 0, 0
			local a, b
			scan(function()
				while t >= m do
					if j > #list then
						return nil, nil, nil
					end
					a, b = list[j], list[(j % #list) + 1]
					local d1 = if j == #list then lap else b.d
					m = math.max(1, math.ceil((d1 - a.d) / 0.1))
					t = 0
					j += 1
				end
				local u = t / m
				t += 1
				local q = CircuitEdge.point(a, b, u, off, 0)
				if skip(q.X, q.Z, off) then
					return NAN, NAN, ""
				end
				return q.X, q.Z, ("along side %d %.2f past the edge, station %d +%.2f (%.0f, %.0f)"):format(side, dd, j - 1, u, q.X, q.Z)
			end)
		end
	end
	-- across the pit lane at every frame, from its centre out into the turf
	for i, f in lf do
		for _, side in { -1, 1 } do
			local o = 0
			scan(function()
				if o > PIT_WALL + 4 then
					return nil, nil, nil
				end
				local off = o
				o += 0.025
				local p = f.position + f.right * (side * off)
				if inWall(p.X, p.Z) or besideBuilding(p.X, p.Z) then
					return NAN, NAN, ""
				end
				return p.X, p.Z, ("pit lane frame %d side %d %.2f from its centre (%.0f, %.0f)"):format(i, side, off, p.X, p.Z)
			end)
		end
	end
	local good = worst.step <= TrackEdge.MAX_STEP + 1e-6 and worst.slope <= TrackEdge.MAX_SLOPE_DEG + 1e-6
	print(("%s edges: largest step %.3f (limit %.2f) at %s; steepest %.1f degrees (limit %.1f) at %s"):format(
		if good then "OK  circuit" else "FAIL circuit",
		worst.step,
		TrackEdge.MAX_STEP,
		if worst.step > 0 then worst.stepAt else "-",
		worst.slope,
		TrackEdge.MAX_SLOPE_DEG,
		worst.slopeAt
	))
	if not good then
		ok = false
	end
end

print(if ok then "circuit OK" else "fix the circuit")
if not ok then
	error("circuit check failed", 0)
end
