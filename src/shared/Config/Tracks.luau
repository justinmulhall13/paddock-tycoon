--!strict
-- Track tiers. Pure data (no Roblox types) so the economy simulator can run under plain Luau.
--
-- Plot-local space: X across the plot (-315..315), Z away from the boulevard (-250..250).
-- The facility sits at Z -250..-165 facing the boulevard; the pit lane runs at Z ~ -150;
-- every layout's main straight runs along Z = -125 heading +X, start/finish line at X = 0.
-- Points are polygon vertices {x, z, r}: the centreline runs straight between vertices and
-- rounds each vertex with a circular arc of radius r (see Tracks.expand).

export type TrackTier = {
	id: string,
	tier: number,
	name: string,
	width: number,
	surface: string, -- "Dirt" | "CrackedAsphalt" | "Asphalt"
	lapBase: number, -- cash per lap before car/bonus multipliers; grows faster than length so every track upgrade raises $/s
	approxLength: number, -- studs, refreshed by tools/sim from the real spline
	points: { { number } },
	sectors: { number }, -- fractions of lap distance where sector lines sit (S1 end, S2 end); finish is 1.0
}

local Tracks = {}

Tracks.MAIN_STRAIGHT_Z = -125
Tracks.PIT_LANE_Z = -152

Tracks.Tiers = {
	{
		-- a new id for the 300-stud oval (owner, 2026-11-20), so best laps set on the 583-stud motocross
		-- layout and the older 398-stud oval don't carry over
		id = "DirtOval",
		tier = 0,
		name = "Dirt Track",
		width = 14,
		surface = "Dirt",
		lapBase = 62, -- keeps tools/sim.luau's season milestones within about 15 s of the 583-stud layout's (lapBase 135 there)
		approxLength = 300,
		-- a worn dirt running-track oval in the middle of the Starter Yard: two 56-stud straights and two
		-- r 30 semicircles, start halfway along the main straight by the spawn. You start out running and
		-- biking, so the first track is short and simple; the tracks get funkier tier by tier. r 30 is
		-- the tightest bend every car allowed here (the pass cars included) can take at speed, and
		-- runners slow for it (Track/FootPace), so the bikes still out-lap every sprint
		-- (tools/check_tracks.luau). The racing line stays flat: the jank is in the dressing.
		points = {
			{ -58, -125, 30 }, { 58, -125, 30 }, { 58, -65, 30 }, { -58, -65, 30 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "KartCircuit",
		tier = 1,
		name = "Kart Circuit",
		width = 18,
		surface = "CrackedAsphalt",
		lapBase = 300,
		approxLength = 845,
		points = {
			{ -100, -125, 20 }, { 100, -125, 20 }, { 120, -50, 18 }, { 50, -35, 14 }, { 60, 25, 16 },
			{ -15, 25, 14 }, { -30, -50, 12 }, { -72, -40, 12 }, { -94, 30, 18 }, { -142, 30, 18 }, { -142, -78, 20 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "ClubCircuit",
		tier = 2,
		name = "Club Circuit",
		width = 26,
		surface = "Asphalt",
		lapBase = 700,
		approxLength = 1362,
		points = {
			{ -190, -125, 30 }, { 190, -125, 30 }, { 230, -60, 28 }, { 210, 40, 30 }, { 120, 60, 22 },
			{ 90, 120, 24 }, { -20, 120, 26 }, { -40, 30, 22 }, { -110, 20, 22 }, { -140, 110, 24 },
			{ -230, 100, 28 }, { -230, -50, 30 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "NationalCircuit",
		tier = 3,
		name = "National Circuit",
		width = 34,
		surface = "Asphalt",
		lapBase = 1200,
		approxLength = 1507,
		points = {
			{ -202, -125, 31 }, { 202, -125, 31 }, { 246, -78, 27 }, { 242, 15, 29 }, { 150, 41, 23 },
			{ 135, 135, 27 }, { 40, 143, 25 }, { 12, 58, 22 }, { -56, 41, 22 }, { -76, 143, 25 },
			{ -176, 147, 29 }, { -246, 84, 29 }, { -176, -2, 25 }, { -246, -53, 27 },
		},
		sectors = { 0.33, 0.66 },
	},
	{
		id = "GrandPrixCircuit",
		tier = 4,
		name = "Championship Circuit",
		width = 42,
		surface = "Asphalt",
		lapBase = 2100,
		approxLength = 1842,
		points = {
			{ -250, -125, 40 }, { 250, -125, 40 }, { 285, -40, 36 }, { 230, 30, 30 }, { 280, 110, 34 },
			{ 250, 210, 36 }, { 120, 215, 36 }, { 60, 120, 30 }, { -10, 140, 28 }, { -60, 215, 32 },
			{ -200, 210, 36 }, { -280, 130, 36 }, { -170, 60, 30 }, { -180, -20, 28 }, { -285, -40, 36 },
		},
		sectors = { 0.33, 0.66 },
	},
} :: { TrackTier }

Tracks.ById = {} :: { [string]: TrackTier }

-- Expand a layout (polygon vertices {x, z, r} with fillet radius r) into a dense closed polyline:
-- straights between tangent points and true circular arcs at every vertex. Returns {{x, z}}.
local expandCache: { [any]: { { number } } } = {}
function Tracks.expand(track: TrackTier): { { number } }
	local hit = expandCache[track]
	if hit then
		return hit
	end
	local V = track.points
	local n = #V
	local out = {}
	local STRAIGHT_STEP, ARC_STEP = 10, math.rad(6)
	-- tangent length of every fillet first: two neighbouring arcs may share an edge unevenly, as
	-- long as they don't overlap on it
	local tlen = table.create(n, 0)
	for i = 1, n do
		local p, v, q = V[((i - 2) % n) + 1], V[i], V[(i % n) + 1]
		local ax, az = p[1] - v[1], p[2] - v[2]
		local bx, bz = q[1] - v[1], q[2] - v[2]
		local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
		local half = math.acos(math.clamp((ax * bx + az * bz) / (la * lb), -1, 1)) / 2
		tlen[i] = if half > 1e-3 then (v[3] or 0) / math.tan(half) else 0
	end
	local tangents = table.create(n)
	for i = 1, n do
		local p, v, q = V[((i - 2) % n) + 1], V[i], V[(i % n) + 1]
		local ax, az = p[1] - v[1], p[2] - v[2]
		local bx, bz = q[1] - v[1], q[2] - v[2]
		local la, lb = math.sqrt(ax * ax + az * az), math.sqrt(bx * bx + bz * bz)
		ax, az, bx, bz = ax / la, az / la, bx / lb, bz / lb
		local cosA = math.clamp(ax * bx + az * bz, -1, 1)
		local half = math.acos(cosA) / 2 -- half the interior angle
		local r = v[3] or 0
		local t = tlen[i]
		local tPrev, tNext = tlen[((i - 2) % n) + 1], tlen[(i % n) + 1]
		assert(t + tPrev <= la + 1e-6 and t + tNext <= lb + 1e-6, ("%s vertex %d: radius %d too big for its edges"):format(track.id, i, r))
		local t1 = { v[1] + ax * t, v[2] + az * t }
		local t2 = { v[1] + bx * t, v[2] + bz * t }
		local arc = {}
		if r > 0 and half < math.pi / 2 - 1e-3 then
			local mx, mz = ax + bx, az + bz
			local ml = math.sqrt(mx * mx + mz * mz)
			local d = r / math.sin(half)
			local cx, cz = v[1] + mx / ml * d, v[2] + mz / ml * d
			local a1 = math.atan2(t1[2] - cz, t1[1] - cx)
			local a2 = math.atan2(t2[2] - cz, t2[1] - cx)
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
				table.insert(arc, { cx + math.cos(a) * r, cz + math.sin(a) * r })
			end
		else
			arc = { t1 }
		end
		tangents[i] = arc
	end
	for i = 1, n do
		local arc = tangents[i]
		for _, p in arc do
			table.insert(out, p)
		end
		local a = arc[#arc]
		local b = tangents[(i % n) + 1][1]
		local dx, dz = b[1] - a[1], b[2] - a[2]
		local len = math.sqrt(dx * dx + dz * dz)
		local steps = math.floor(len / STRAIGHT_STEP)
		for k = 1, steps - 1 do
			table.insert(out, { a[1] + dx * k / steps, a[2] + dz * k / steps })
		end
	end
	expandCache[track] = out
	return out
end
for _, t in Tracks.Tiers do
	Tracks.ById[t.id] = t
end

function Tracks.byTier(tier: number): TrackTier
	return Tracks.Tiers[tier + 1]
end

return Tracks
