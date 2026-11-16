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
print(if ok then "all layouts OK" else "fix layouts")
