--!strict
-- Validates the Grand Prix circuit layout (src/shared/Config/Circuit.luau) the way the builders
-- expand it: lap length, corner radii, zone bounds, self-clearance (track never closer to itself
-- than width + 2 x runoff except at the intended hairpins), plaza/stand/board clearance, the pit
-- lane and the footbridges, and the sector fractions. Run: luau tools/check_circuit.luau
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

-- radii
for i, v in T.points do
	if (v[3] or 0) < 35 then
		fail(("vertex %d radius %d < 35"):format(i, v[3] or 0))
	end
end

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

print(if ok then "circuit OK" else "fix the circuit")
