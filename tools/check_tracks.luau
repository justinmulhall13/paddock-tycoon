--!strict
-- Layout checker: every tier stays inside the plot with margin and out of the paddock, and
-- separate sections keep room for kerbs + run-off + barriers. Run: luau tools/check_tracks.luau
local Tracks = require("../src/shared/Config/Tracks")
local HALF_X, HALF_Z, PADDOCK_Z, MARGIN = 320, 250, -162, 14
local ok = true
for _, t in Tracks.Tiers do
	local P = Tracks.expand(t)
	local n = #P
	local d = { 0 }
	for i = 2, n do
		d[i] = d[i - 1] + math.sqrt((P[i][1] - P[i - 1][1]) ^ 2 + (P[i][2] - P[i - 1][2]) ^ 2)
	end
	local total = d[n] + math.sqrt((P[1][1] - P[n][1]) ^ 2 + (P[1][2] - P[n][2]) ^ 2)
	local hw = t.width / 2
	local need = if t.tier == 0 then t.width + 12 else t.width + 28
	local problems: { string } = {}
	local minSep, where = math.huge, ""
	for i = 1, n do
		local p = P[i]
		if math.abs(p[1]) + hw + MARGIN > HALF_X or p[2] + hw + MARGIN > HALF_Z then
			table.insert(problems, ("outside plot at (%.0f,%.0f)"):format(p[1], p[2]))
		end
		if p[2] - hw < PADDOCK_Z + 10 then
			table.insert(problems, ("paddock at (%.0f,%.0f)"):format(p[1], p[2]))
		end
		for j = i + 1, n do
			local along = math.min(d[j] - d[i], total - (d[j] - d[i]))
			if along > t.width * 3.5 then
				local sep = math.sqrt((p[1] - P[j][1]) ^ 2 + (p[2] - P[j][2]) ^ 2)
				if sep < minSep then
					minSep = sep
					where = ("(%.0f,%.0f)-(%.0f,%.0f)"):format(p[1], p[2], P[j][1], P[j][2])
				end
			end
		end
	end
	local good = #problems == 0 and minSep >= need
	ok = ok and good
	print(("%s %-18s len %5.0f  closest sections %5.1f (need %d)  %s"):format(
		if good then "OK " else "BAD", t.name, total, minSep, need, problems[1] or (if minSep < need then where else "")))
end

-- Dirt Track pace. A runner never slows for a bend by itself, so Services/Laps caps the run speed
-- round the Dirt Track's bends (Track/FootPace). With that cap, the best foot lap (the quickest
-- line anywhere inside the clean limit, slowing and speeding up at FootPace's rates) must lose to
-- every bike's ideal lap (SpeedProfile, as in Config/LapTimes), the best sprint on shoes no
-- dearer than the Rusty Roadster must lose to it by 5 % or more, and the best sprint with the
-- Turbo Shoes pass on the fastest shoes must still earn less per second than the Rusty Roadster
-- (its lapMult over its lap).
local Shim = require("./lib/rbxshim")
local Spline = require("../src/shared/Util/Spline")
local TrackPath = require("../src/shared/Track/TrackPath")
local SpeedProfile = require("../src/shared/Track/SpeedProfile")
local FootPace = require("../src/shared/Track/FootPace")
local Catalog = require("../src/shared/Config/Catalog")
local Progress = require("../src/shared/Config/Progress")
local Vehicles = require("../src/shared/Config/Vehicles")
local Shop = require("../src/shared/Config/Shop")
Shim.install(Spline.frames)
Shim.install(TrackPath.get)
Shim.install(SpeedProfile.build)
do
	-- TrackPath keys its cache on the origin's yaw; the shim CFrame has no ToOrientation
	local mt: any = getmetatable(Shim.CFrame.new())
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

local path = TrackPath.get(Shim.CFrame.new(), 0)
local frames = path.frames
local n = #frames
local hw = path.track.width / 2

-- Quickest foot lap at run speed `top`: the line by dynamic programming over lateral offsets
-- (0.5 studs apart, at most 5 studs across per frame) at the cornering cap, then that line timed
-- with FootPace.BRAKE and FootPace.ACCEL.
local function footLap(top: number): number
	local STEP, MAXK = 0.5, 10
	local lim = hw + FootPace.CLEAN
	local m = math.floor(2 * lim / STEP + 0.5) + 1
	local px, pz, cap = {}, {}, {}
	for i = 1, n do
		local f = frames[i]
		px[i], pz[i], cap[i] = {}, {}, {}
		for k = 1, m do
			local lat = -lim + (k - 1) * STEP
			px[i][k] = f.position.X + f.right.X * lat
			pz[i][k] = f.position.Z + f.right.Z * lat
			cap[i][k] = math.min(top, FootPace.cap(f.curvature, lat))
		end
	end
	local best, line = math.huge, {}
	for s0 = 1, m, 4 do
		local cost = table.create(m, math.huge)
		cost[s0] = 0
		local from: { { number } } = {}
		for i = 1, n do
			local j = i % n + 1
			local nc = table.create(m, math.huge)
			local pj = table.create(m, 0)
			for a = 1, m do
				if cost[a] < math.huge then
					for b = math.max(1, a - MAXK), math.min(m, a + MAXK) do
						local d = math.sqrt((px[j][b] - px[i][a]) ^ 2 + (pz[j][b] - pz[i][a]) ^ 2)
						local t = cost[a] + d * 0.5 * (1 / cap[i][a] + 1 / cap[j][b])
						if t < nc[b] then
							nc[b], pj[b] = t, a
						end
					end
				end
			end
			from[i] = pj
			cost = nc
		end
		if cost[s0] < best then
			best = cost[s0]
			local b = s0
			for i = n, 1, -1 do
				b = from[i][b]
				line[i] = b
			end
		end
	end
	local v, seg = {}, {}
	for i = 1, n do
		local j = i % n + 1
		v[i] = cap[i][line[i]]
		seg[i] = math.sqrt((px[j][line[j]] - px[i][line[i]]) ^ 2 + (pz[j][line[j]] - pz[i][line[i]]) ^ 2)
	end
	for _ = 1, 2 do
		for i = 1, n do
			local j = i % n + 1
			v[j] = math.min(v[j], math.sqrt(v[i] ^ 2 + 2 * FootPace.ACCEL * seg[i]))
		end
		for i = n, 1, -1 do
			v[i] = math.min(v[i], math.sqrt(v[i % n + 1] ^ 2 + 2 * FootPace.BRAKE * seg[i]))
		end
	end
	local t = 0
	for i = 1, n do
		t += seg[i] * 2 / (v[i] + v[i % n + 1])
	end
	return t
end

local rusty = Catalog.ById.v_RustyBike
local bikes: { { id: string, lap: number } } = {}
for _, v in Vehicles.List do
	if v.seat == "Bike" and v.minTrackTier == 0 then
		table.insert(bikes, { id = v.id, lap = SpeedProfile.build(path, v.id).lapTime })
	end
end
local slowestBike, rustyLap = 0, math.huge
for _, b in bikes do
	slowestBike = math.max(slowestBike, b.lap)
	if b.id == rusty.effects.vehicle then
		rustyLap = b.lap
	end
end
local early, fastest = Progress.BASE_WALK, Progress.BASE_WALK
for _, it in Catalog.Items do
	local w = it.effects.walkSpeed
	if w then
		fastest = math.max(fastest, w)
		if it.price <= rusty.price then
			early = math.max(early, w)
		end
	end
end
local earlyLap = footLap(early * Progress.SPRINT_MULT)
local fastLap = footLap(fastest * Progress.SPRINT_MULT)
local turboLap = footLap(fastest * Progress.SPRINT_MULT * Shop.TURBO_SHOES_MULT)
local rustyMult = Vehicles.ById[rusty.effects.vehicle].lapMult
local paceOk = rustyLap <= earlyLap * 0.95 and slowestBike < fastLap and rustyMult / rustyLap > 1 / turboLap
ok = ok and paceOk
local bikeText = {}
for _, b in bikes do
	table.insert(bikeText, ("%s %.2f s"):format(b.id, b.lap))
end
print(("%s Dirt Track pace: %s; best foot lap sprinting at %.1f %.2f s, at %.1f %.2f s (%.0f %% of the length at sprint speed), with Turbo Shoes at %.1f %.2f s (the Rusty Roadster earns %.0f %% more per second)"):format(
	if paceOk then "OK " else "BAD",
	table.concat(bikeText, ", "),
	early * Progress.SPRINT_MULT,
	earlyLap,
	fastest * Progress.SPRINT_MULT,
	fastLap,
	100 * path.length / (fastest * Progress.SPRINT_MULT) / fastLap,
	fastest * Progress.SPRINT_MULT * Shop.TURBO_SHOES_MULT,
	turboLap,
	100 * (rustyMult / rustyLap * turboLap - 1)
))

-- Where each layout meets the lawn (Build/TrackEdge, the same quads the builders place): the
-- racing surface, the shoulders, kerbs, run-off paint, gravel and the pit lane (Build/Trackside)
-- become one height field (the highest surface over a point, else the lawn at 0), sampled across
-- the lap from the centreline out into the grass at every frame and along the lap at fixed
-- offsets past the track edge. A step (a face steeper than 30 degrees, its height summed over
-- consecutive samples) may be TrackEdge.MAX_STEP high at most and the surface under any sample
-- may tilt TrackEdge.MAX_SLOPE_DEG at most (TrackEdge says why both hold for every car's wheels
-- and body). Samples nearer another part of the lap belong to that part's cross-section. The pit
-- lane's outer edge onto the paddock is sampled like every other edge. With the pit lane, every
-- pad Config/Land lays out at each HQ stage must also stand clear of the verge: no surface under
-- its footprint higher than PAD_SUNK, so its rim (BuyPads BASE_H, 0.4 above the lawn) stays at
-- least 0.05 proud of the slope (no coplanar faces, and it still reads as a pad set into it).
local TrackEdge = require("../src/server/Build/TrackEdge")
local Land = require("../src/shared/Config/Land")
local Placement = require("../src/server/Build/Placement")
local World = require("../src/shared/Config/World")
Shim.install(TrackEdge.new)
Shim.install(Placement.decimate)
local PIT_HALF_SPAN = TrackEdge.PIT_HALF -- Build/TrackLayers
local STEEP = math.tan(math.rad(30))
local PAD_R = 4 -- Config/Land PAD_R
local PAD_SUNK = 0.35 -- BuyPads BASE_H (0.4) less 0.05
local CELL = 6

type Tri = { number }
local function heightField()
	local grid: { [number]: { Tri } } = {}
	local function key(cx: number, cz: number): number
		return (cx + 4096) * 8192 + (cz + 4096)
	end
	local function tri(a: any, b: any, c: any)
		local ux, uy, uz = b.X - a.X, b.Y - a.Y, b.Z - a.Z
		local vx, vy, vz = c.X - a.X, c.Y - a.Y, c.Z - a.Z
		local nx, ny, nz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
		local len = math.sqrt(nx * nx + ny * ny + nz * nz)
		if len < 1e-9 or math.abs(ny) < 1e-9 then
			return -- degenerate or vertical: no top face
		end
		local t: Tri = { a.X, a.Z, b.X, b.Z, c.X, c.Z, a.Y, nx / ny, nz / ny, math.deg(math.acos(math.abs(ny) / len)) }
		local x0, x1 = math.min(a.X, b.X, c.X), math.max(a.X, b.X, c.X)
		local z0, z1 = math.min(a.Z, b.Z, c.Z), math.max(a.Z, b.Z, c.Z)
		for cx = math.floor(x0 / CELL), math.floor(x1 / CELL) do
			for cz = math.floor(z0 / CELL), math.floor(z1 / CELL) do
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
	local function quad(p1: any, p2: any, p3: any, p4: any)
		tri(p1, p2, p3)
		tri(p1, p3, p4)
	end
	-- highest surface at (x, z) and its tilt in degrees (the lawn: 0, 0)
	local function at(x: number, z: number): (number, number)
		local l = grid[key(math.floor(x / CELL), math.floor(z / CELL))]
		local best, tilt = 0, 0
		if l then
			for _, t in l do
				local ax, az = t[1], t[2]
				local e1x, e1z, e2x, e2z = t[3] - ax, t[4] - az, t[5] - ax, t[6] - az
				local px, pz = x - ax, z - az
				local d = e1x * e2z - e1z * e2x
				local s = (px * e2z - pz * e2x) / d
				local r = (e1x * pz - e1z * px) / d
				if s >= -1e-7 and r >= -1e-7 and s + r <= 1 + 1e-7 then
					-- plane: n . (p - a) = 0  ->  y = a.y - (nx (x - ax) + nz (z - az)) / ny
					local y = t[7] - t[8] * px - t[9] * pz
					if y > best + 1e-9 then
						best, tilt = y, t[10]
					end
				end
			end
		end
		return best, tilt
	end
	return quad, at
end

-- Largest face and steepest tilt along a run of samples. `pts` yields (x, z, where) or nil to
-- break the run (a skipped sample).
type Worst = { step: number, stepAt: string, slope: number, slopeAt: string, skipped: number }
local function scan(at: (number, number) -> (number, number), W: Worst, nextPoint: () -> (number?, number?, string?))
	local ph: number?, px, pz = nil, 0, 0
	local face, faceAt = 0, ""
	local function endFace()
		if math.abs(face) > W.step then
			W.step, W.stepAt = math.abs(face), faceAt
		end
		face = 0
	end
	while true do
		local x, z, where = nextPoint()
		if x == nil then
			break
		end
		if x ~= x then -- NaN: a break in the run
			endFace()
			ph = nil
		else
			local h, tilt = at(x :: number, z :: number)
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
			if tilt > W.slope then
				W.slope, W.slopeAt = tilt, where :: string
			end
			ph, px, pz = h, x :: number, z :: number
		end
	end
	endFace()
end

local NAN = 0 / 0
local function checkEdges(tier: number, owned: { [string]: boolean }): (boolean, string)
	local path = TrackPath.get(Shim.CFrame.new(), tier)
	local frames = path.frames
	local nf = #frames
	local force = {}
	for _, i in path.sectorIndex do
		force[i] = true
	end
	local keep = Placement.decimate(frames, 5, 64, force)
	local a = TrackEdge.analyze(frames)
	local E = TrackEdge.new(path, keep, a, World.PLOT_SIZE_X / 2, World.PLOT_SIZE_Z / 2, Tracks.MAIN_STRAIGHT_Z, owned, PIT_HALF_SPAN)
	local quad, at = heightField()
	local function emit(p1: any, p2: any, p3: any, p4: any, _kind: string, _k: number, _x: number)
		quad(p1, p2, p3, p4)
	end
	local hw, top = E.hw, E.top
	-- the racing surface, and what borders it
	for _, s in TrackEdge.segments(E) do
		local fa, fb = frames[s[1]], frames[s[2]]
		quad(TrackEdge.at(E, fa, fb, 0, -hw, top), TrackEdge.at(E, fa, fb, 0, hw, top), TrackEdge.at(E, fa, fb, 1, hw, top), TrackEdge.at(E, fa, fb, 1, -hw, top))
		if E.dirt then
			local start = s[1] == nf
			for _, side in { -1, 1 } do
				TrackEdge.dirtVerge(E, emit, fa, fb, side, if start then nil else s[1], if start then nil else s[2])
			end
		end
	end
	if not E.dirt then
		TrackEdge.vergeQuads(E, emit)
		TrackEdge.kerbQuads(E, emit)
		TrackEdge.bandQuads(E, false, emit)
		TrackEdge.bandQuads(E, true, emit)
	end
	TrackEdge.laneQuads(E, emit)
	local W: Worst = { step = 0, stepAt = "", slope = 0, slopeAt = "", skipped = 0 }
	-- past the pit lane's verge where it is widest (beside the tapers)
	local far = hw + TrackEdge.PIT_DEPTH + TrackEdge.VERGE_W * math.sqrt(1 + (TrackEdge.PIT_DEPTH / TrackEdge.PIT_TAPER) ^ 2) + 2
	local function own(p: any, off: number): boolean
		return Placement.distToTrack(a.grid, p, math.abs(off) + 8) >= math.abs(off) - 1.5
	end
	-- across the lap at every frame
	local DS = 0.025
	for i = 1, nf do
		local f = frames[i]
		for _, side in { -1, 1 } do
			local o = hw - 1
			scan(at, W, function()
				if o > far then
					return nil, nil, nil
				end
				local off = o
				o += DS
				local p = f.position + f.right * (side * off)
				if not own(p, off) then
					W.skipped += 1
					return NAN, NAN, ""
				end
				return p.X, p.Z, ("frame %d side %d %.2f past the edge (%.0f, %.0f)"):format(i, side, off - hw, p.X, p.Z)
			end)
		end
	end
	-- along the lap at fixed offsets past the track edge
	local OFFS = { 0.3, 1.25, 2.45, 2.55, 4, 5.45, 5.55, 8, 10.95, 11.05, 12, 12.95, 13.05, 13.5, 15, 16.5, 17.45, 17.55, 18.3 }
	local DU = 0.1
	for _, side in { -1, 1 } do
		for _, d in OFFS do
			local off = side * (hw + d)
			local i, t, m = 1, 0, 1
			local seg = TrackEdge.segments(E)
			local si = 1
			local steps = 0
			local fa, fb = frames[seg[1][1]], frames[seg[1][2]]
			local len = (fb.position - fa.position).Magnitude
			m = math.max(1, math.ceil(len / DU))
			scan(at, W, function()
				while t > m do
					si += 1
					if si > #seg then
						return nil, nil, nil
					end
					fa, fb = frames[seg[si][1]], frames[seg[si][2]]
					len = (fb.position - fa.position).Magnitude
					m = math.max(1, math.ceil(len / DU))
					t = 1 -- u = 0 repeats the last chord's end
				end
				local u = t / m
				t += 1
				steps += 1
				i = seg[si][1]
				local p = TrackEdge.at(E, fa, fb, u, off, 0)
				if not own(p, off) then
					W.skipped += 1
					return NAN, NAN, ""
				end
				return p.X, p.Z, ("along side %d %.2f past the edge, frame %d (%.0f, %.0f)"):format(side, d, i, p.X, p.Z)
			end)
		end
	end
	local good = W.step <= TrackEdge.MAX_STEP + 1e-6 and W.slope <= TrackEdge.MAX_SLOPE_DEG + 1e-6
	local text = ("largest step %.3f (limit %.2f) at %s; steepest %.1f degrees (limit %.1f) at %s"):format(W.step, TrackEdge.MAX_STEP, if W.step > 0 then W.stepAt else "-", W.slope, TrackEdge.MAX_SLOPE_DEG, W.slopeAt)
	-- the pads on the strip between the pit lane and the garages, at every HQ stage
	if E.pit then
		local worst = 0
		local worstAt = "-"
		for stage = 0, 6 do
			local L = Land.padLayout({ tier = tier, stage = stage, spots = {} })
			type Pad = { name: string, p: Land.Spot }
			local list: { Pad } = {}
			for id, p in L.items do
				table.insert(list, { name = id, p = p })
			end
			for i, p in L.robux do
				table.insert(list, { name = "Robux pad " .. i, p = p })
			end
			for _, e in list do
				local p = e.p
				for r = 0, PAD_R, 0.5 do
					local nk = math.max(1, math.floor(r * 2))
					for k = 0, nk - 1 do
						local ang = k / nk * 2 * math.pi
						local h = at(p.x + math.cos(ang) * r, p.z + math.sin(ang) * r) - p.y
						if h > worst then
							worst = h
							worstAt = string.format("%s (%.1f, %.1f) at stage %d", e.name, p.x, p.z, stage)
						end
					end
				end
			end
		end
		good = good and worst <= PAD_SUNK + 1e-6
		text ..= ("; highest ground under a pad %.2f (limit %.2f) at %s"):format(worst, PAD_SUNK, worstAt)
	end
	return good, text
end

-- The pit lane's entry and exit (owner, play-test 2026-12-01: they were far too tight). One shared
-- shape on the National and Championship Circuits (Build/TrackEdge PIT_HALF, PIT_TAPER), so:
--   * Config/Land's mirrored PIT_REACH (its keep-out round the lane) matches TrackEdge's;
--   * the taper tips stay 4 studs or more short of each end of both main straights (the run of
--     frames through X 0 within 0.05 of the straight's line), so the whole taper lies on the
--     straight, short of the next bend's kerbs and run-off;
--   * the tapers' outer edge meets the lap at 12 degrees or less;
--   * a car leaving the fast lane (its middle 5.5 from the track edge) at the pit wall's nose tip
--     (PIT_HALF + 6) on a straight line to 3 studs onto the track at the taper's tip has 3 studs or
--     more of asphalt outboard of it (square to the lap) the whole way.
do
	local H, T, R, D = TrackEdge.PIT_HALF, TrackEdge.PIT_TAPER, TrackEdge.PIT_REACH, TrackEdge.PIT_DEPTH
	local good = true
	local notes: { string } = {}
	if Land.PIT_REACH ~= R then
		good = false
		table.insert(notes, ("Config/Land PIT_REACH %s is not TrackEdge's %s"):format(tostring(Land.PIT_REACH), tostring(R)))
	end
	for tier = 3, 4 do
		local frames = TrackPath.get(Shim.CFrame.new(), tier).frames
		local nf = #frames
		local on = function(i: number): boolean
			return math.abs(frames[((i - 1) % nf) + 1].position.Z - Tracks.MAIN_STRAIGHT_Z) < 0.05
		end
		local mid, best = 1, math.huge
		for i = 1, nf do
			local p = frames[i].position
			local d = math.abs(p.X) + math.abs(p.Z - Tracks.MAIN_STRAIGHT_Z)
			if d < best then
				mid, best = i, d
			end
		end
		local lo, hi = mid, mid
		while on(lo - 1) and mid - lo < nf do
			lo -= 1
		end
		while on(hi + 1) and hi - mid < nf do
			hi += 1
		end
		local xa = frames[((lo - 1) % nf) + 1].position.X
		local xb = frames[((hi - 1) % nf) + 1].position.X
		local x0, x1 = math.min(xa, xb), math.max(xa, xb)
		local room = math.min(-x0, x1) - R
		if room < 4 then
			good = false
		end
		table.insert(notes, ("%s straight X %.1f..%.1f, %.1f studs past a tip"):format(Tracks.Tiers[tier + 1].name, x0, x1, room))
	end
	local edgeDeg = math.deg(math.atan(D / T))
	if edgeDeg > 12 then
		good = false
	end
	-- the car's line, plot-local with the track edge at 0 and the lane below it
	local ax, az, bx, bz = H + 6, -5.5, R, 3
	local clear = math.huge
	for k = 0, 200 do
		local x = ax + (bx - ax) * k / 200
		local z = az + (bz - az) * k / 200
		local edge = if x >= R then 0 elseif x <= H then -D else -D * (R - x) / T
		clear = math.min(clear, z - edge)
	end
	if clear < 3 - 1e-6 then
		good = false
	end
	ok = ok and good
	print(("%s pit lane entry and exit: tapers %d long to X %d, edge %.1f degrees (limit 12), a car's line out of the fast lane turns %.1f degrees with %.2f of asphalt outboard (at least 3); %s"):format(
		if good then "OK " else "BAD",
		T,
		R,
		edgeDeg,
		math.deg(math.atan((bz - az) / (bx - ax))),
		clear,
		table.concat(notes, "; ")
	))
end

-- every set of edge items a plot can own at each tier (each tier's purchase needs the last one's)
local EDGE_SETS: { { number | { string } } } = {
	{ 0, {} },
	{ 1, {} },
	{ 1, { "t_kerbs" } },
	{ 2, { "t_kerbs" } },
	{ 2, { "t_kerbs", "t_gravel" } },
	{ 3, { "t_kerbs", "t_gravel" } },
	{ 3, { "t_kerbs", "t_gravel", "t_pitlane" } },
	{ 3, { "t_kerbs", "t_gravel", "t_runoff" } },
	{ 3, { "t_kerbs", "t_gravel", "t_pitlane", "t_runoff" } },
	{ 4, { "t_kerbs", "t_gravel", "t_pitlane" } },
	{ 4, { "t_kerbs", "t_gravel", "t_pitlane", "t_runoff" } },
}
for _, e in EDGE_SETS do
	local tier = e[1] :: number
	local items = e[2] :: { string }
	local owned = {}
	for _, id in items do
		owned[id] = true
	end
	local good, text = checkEdges(tier, owned)
	ok = ok and good
	local name = Tracks.Tiers[tier + 1].name
	print(("%s %s edges%s: %s"):format(if good then "OK " else "BAD", name, if #items > 0 then " with " .. table.concat(items, ", ") else "", text))
end

-- Plot AI drivers (Services/AIDrivers pays, Controllers/GhostCars draws): up to
-- Economy.MAX_AI_DRIVERS ghost cars on one lap clock, driver k Economy.aiStagger(k, n) of a lap
-- ahead. For every tier, every car that may be a plot's best there (the AI drivers race it) and
-- every driver count, the cars must stay spread round the lap: sampled across a whole lap (from
-- the start, where they set off together), no two closer than AI_GAP studs along the track.
do
	local Economy = require("../src/shared/Config/Economy")
	local AI_GAP, SAMPLES = 40, 400
	local t0 = os.clock()
	for tier = 0, 4 do
		local tpath = TrackPath.get(Shim.CFrame.new(), tier)
		local L = tpath.length
		local worst, worstAt = math.huge, ""
		for _, v in Vehicles.List do
			-- the cars Progress.derive may pick as the best one (no flying cars)
			if v.minTrackTier <= tier and not v.flying then
				local okBuild, profile = pcall(SpeedProfile.build, tpath, v.id)
				if okBuild and type(profile) == "table" then
					for drivers = 2, Economy.MAX_AI_DRIVERS do
						for i = 0, SAMPLES - 1 do
							local laps = i / SAMPLES
							local ds = table.create(drivers, 0)
							for k = 1, drivers do
								local frac = laps + Economy.aiStagger(k, drivers)
								frac -= math.floor(frac)
								ds[k] = SpeedProfile.distanceAt(profile, frac * profile.lapTime) % L
							end
							table.sort(ds)
							for k = 1, drivers do
								local gap = if k < drivers then ds[k + 1] - ds[k] else ds[1] + L - ds[drivers]
								if gap < worst then
									worst = gap
									worstAt = ("%s, %d drivers, %.2f of a lap in"):format(v.id, drivers, laps)
								end
							end
						end
					end
				end
			end
		end
		local good = worst >= AI_GAP
		ok = ok and good
		print(("%s %s AI drivers: closest two of up to %d ghost cars %.1f studs apart along the lap (need %d) at %s"):format(
			if good then "OK " else "BAD", Tracks.Tiers[tier + 1].name, Economy.MAX_AI_DRIVERS, worst, AI_GAP, worstAt))
	end
	print(("AI driver spacing checked in %.1f s"):format(os.clock() - t0))
end

print(if ok then "all layouts OK" else "fix layouts")
if not ok then
	error("layout check failed", 0)
end
