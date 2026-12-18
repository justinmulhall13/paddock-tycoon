--!strict
-- Island checker: road geometry rules (grades, vertical curves, fast crests, plan radii), junctions
-- and tee warps, terrain under and beside the road slabs, tee mouth flares, the hub seam and gate
-- plazas, the suspension bridges' cross-section, faces, crib walls, steep ground and made-ground
-- cliffs beside the verges, fill with no lifted structure, the lava causeway, points of interest,
-- and the part and generation budgets. Run from the repo root:
-- luau --codegen tools/check_island.luau (native code, the server's timing budgets) or plain
-- luau tools/check_island.luau (the timing budgets scaled for the interpreter, section 9); add
-- -a verbose for per-road tables. Exit status 1 on any failure.
local Island = require("../src/shared/Config/Island")
local IslandRoads = require("../src/shared/Config/IslandRoads")
local IslandShape = require("../src/shared/Island/IslandShape")
local RoadPath = require("../src/shared/Island/RoadPath")
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")

local args = { ... }
local VERBOSE = args[1] == "verbose"
local G = 21.9 -- effective gravity, studs/s^2 (the driving model)
local W = Island.WATER_Y
local failures: { string } = {}
local warnings: { string } = {}
local function fail(fmt: string, ...: any)
	table.insert(failures, fmt:format(...))
end
local function warn(fmt: string, ...: any)
	table.insert(warnings, fmt:format(...))
end

IslandShape.init()
local paths = RoadPath.all()

if IslandRoads.VERSION ~= Island.VERSION then
	fail("IslandRoads.VERSION %d ~= Island.VERSION %d: run tools/island_fit.luau", IslandRoads.VERSION, Island.VERSION)
end

local function inHairpin(p: RoadPath.Path, s: number, core: number?): boolean
	local c = core or 0
	for _, h in p.hairpins do
		if s >= h[1] + c and s <= h[2] - c then
			return true
		end
	end
	return false
end

-- straight run-up before station s in either direction (the fitter's rule, tools/island_fit.luau):
-- it stops at a plan curve tighter than FastCrest.runUpR, a hairpin or the road's end
local FC = Island.FastCrest
local fastCrests = 0
local function runUp(p: RoadPath.Path, s: number): number
	local function slow(t: number): boolean
		if t <= 0 or t >= p.length or inHairpin(p, t) then
			return true
		end
		local _, _, _, _, k = RoadPath.planAt(p, t)
		return k ~= 0 and 1 / math.abs(k) < FC.runUpR
	end
	local best = 0
	for _, dir in { -1, 1 } do
		local d = 0
		while d < 1500 and not slow(s + dir * d) do
			d += 8
		end
		best = math.max(best, d)
	end
	return best
end

-- ---------------------------------------------------------------------------------------------
-- 1. Per-road geometry: grade, vertical radius, plan radius, folds, hub and plots, water
-- ---------------------------------------------------------------------------------------------
local totals = { paved = 0, bridge = 0, trail = 0, viaduct = 0, arch = 0, causeway = 0, suspension = 0, hairpins = 0 }
-- The hand-designed alignments (Island.Roads entries with an alignment: the mountain roads of
-- Island.VERSION 6). The end rule (Island.RoadEnds), the plan tangency rule and the fill rule at the
-- kerbs over the designed ground fail on them. The roads fitted from control points keep the fit of
-- VERSION 5, baked and checked in Studio: their fill is checked the VERSION 5 way (the centreline
-- over the island with no roads), and what the stricter rules would find there is reported
-- (`kept`, printed as warnings) for a refit of those roads with its own Studio look.
local designed: { [string]: boolean } = {}
for _, d in Island.Roads do
	if d.alignment ~= nil then
		designed[d.id] = true
	end
end
local kept: { [string]: { string } } = { ends = {}, kinks = {}, fill = {} }
-- each road end's kind ("pad" or "tee") from the junction table
local endKind: { [string]: { [string]: string } } = {}
for _, j in IslandRoads.Junctions do
	endKind[j.branch] = endKind[j.branch] or {}
	endKind[j.branch][j.at] = j.kind
end
-- the GP-1's inner rear tyre edge at full lock, from the turn centre: the rear axle turns on
-- wheelbase / tan(lock), the inner rear wheel half the rear track inside it, its tyre edge half the
-- wheel width further in (VehicleSpecs lengths are in metres)
local GP1 = VehicleSpecs.get("F1")
local MPS = VehicleSpecs.METERS_PER_STUD
local GP1_TYRE = GP1.wheelbase / MPS / math.tan(math.rad(GP1.steering.lockDeg)) - GP1.trackRear / MPS / 2 - GP1.wheelWidth / MPS / 2
print(("%-14s %-9s %7s %6s %6s %7s %7s %7s %6s %6s %s"):format(
	"road",
	"class",
	"length",
	"grade%",
	"minR",
	"crestR",
	"liftoff",
	"sagR",
	"maxcut",
	"maxfil",
	"y range"
))
for _, p in paths do
	local cls = Island.RoadClasses[p.class]
	totals[p.kind] = (totals[p.kind] or 0) + p.length
	for _, st in p.structures do
		totals[st.kind] = (totals[st.kind] or 0) + (st.s1 - st.s0)
	end
	totals.hairpins += #p.hairpins
	-- grade and folds at 2-stud resolution
	local step = 2
	local n = math.floor(p.length / step)
	local gmax, gmaxS = 0, 0
	local foldMax, foldS = 0, 0
	local prevG: number? = nil
	local ymin, ymax = math.huge, -math.huge
	local kminR, kminS = math.huge, 0
	local hminR, hminS = math.huge, 0 -- inside the hairpins and their width tapers
	local ominR, ominS = math.huge, 0 -- everywhere else
	local maxCut, maxFill = 0, 0
	for k = 0, n do
		local s = math.min(k * step, p.length)
		local x, y, z, _, _, g, curv = RoadPath.eval(p, s)
		ymin = math.min(ymin, y)
		ymax = math.max(ymax, y)
		-- the hairpin grade applies to its core; vertical curves ease the first and last 14 studs
		local limit = if inHairpin(p, s, 14) then (cls.hairpinGrade or cls.maxGrade) + 0.005 else cls.maxGrade + 0.002
		if math.abs(g) > gmax then
			gmax, gmaxS = math.abs(g), s
		end
		if math.abs(g) > limit and p.kind ~= "bridge" then
			fail("%s: grade %.1f %% at s %.0f (%.0f, %.0f) over the %.1f %% limit", p.id, g * 100, s, x, z, limit * 100)
		end
		if prevG ~= nil then
			local fold = math.abs(math.atan(g) - math.atan(prevG :: number))
			if fold > foldMax then
				foldMax, foldS = fold, s
			end
		end
		prevG = g
		if curv ~= 0 then
			local r = 1 / math.abs(curv)
			if r < kminR then
				kminR, kminS = r, s
			end
			if inHairpin(p, s, -RoadPath.HAIRPIN_TAPER) then
				if r < hminR then
					hminR, hminS = r, s
				end
			elseif r < ominR then
				ominR, ominS = r, s
			end
		end
		-- the hub reset box and the plot footprints
		if math.abs(x) < Island.Hub.resetHalfX and math.abs(z) < Island.Hub.resetHalfZ then
			fail("%s: s %.0f (%.0f, %.0f) inside the hub box", p.id, s, x, z)
		end
		if math.abs(x) <= 1000 and math.abs(z) >= 430 and math.abs(z) <= 930 then
			fail("%s: s %.0f over a plot footprint", p.id, s)
		end
		-- inside the map
		if math.abs(x) > Island.MAP_HALF - 400 or math.abs(z) > Island.MAP_HALF - 400 then
			fail("%s: s %.0f too close to the map edge", p.id, s)
		end
		if k % 4 == 0 then
			local nat = IslandShape.natural(x, z)
			local st = RoadPath.structureAt(p, s)
			if st == nil or not st.lift then
				local d = (y - 1.5) - nat
				if d > maxFill then
					maxFill = d
				end
				if -d > maxCut then
					maxCut = -d
				end
				if nat < W - 1 and (st == nil or st.kind ~= "causeway") and p.kind ~= "trail" then
					fail("%s: s %.0f (%.0f, %.0f) on the ground over water (natural %.1f) with no structure", p.id, s, x, z, nat)
				end
			end
		end
	end
	if foldMax > 1e-9 and p.kind ~= "trail" then
		-- the sharpest vertical curve (radius from the grade change per 2 studs) and the fold of the
		-- roads builder's joints in it: chord fold * R, not under RoadBuild.minVChord
		local rv = step / foldMax
		local chordV = math.max(Island.RoadBuild.minVChord, cls.fold * rv)
		local fj = chordV / rv
		if fj > cls.fold * 1.02 then
			fail("%s: vertical curve R %.0f at s %.0f: the builder's joints there fold %.3f rad (class %.3f)", p.id, rv, foldS, fj, cls.fold)
		end
	end
	-- vertical curves: actual radius at every PVI
	local crestMin, sagMin = math.huge, math.huge
	for i = 2, #p.pvS - 1 do
		local gIn = (p.pvY[i] - p.pvY[i - 1]) / (p.pvS[i] - p.pvS[i - 1])
		local gOut = (p.pvY[i + 1] - p.pvY[i]) / (p.pvS[i + 1] - p.pvS[i])
		local dg = gOut - gIn
		if math.abs(dg) > 1e-5 then
			local R = if p.pvL[i] > 0 then p.pvL[i] / math.abs(dg) else 0
			if dg < 0 then
				crestMin = math.min(crestMin, R)
				local need = cls.crestR
				local hairpin = inHairpin(p, p.pvS[i]) or inHairpin(p, p.pvS[i] + 60) or inHairpin(p, p.pvS[i] - 60)
				if R < need * 0.95 and not hairpin then
					fail("%s: crest R %.0f < %.0f at s %.0f (lift-off %.0f studs/s)", p.id, R, need, p.pvS[i], math.sqrt(G * R))
				elseif R < need * 0.95 then
					warn("%s: crest R %.0f at a hairpin end, s %.0f (lift-off %.0f studs/s)", p.id, R, p.pvS[i], math.sqrt(G * R))
				end
			else
				sagMin = math.min(sagMin, R)
				if R < cls.sagR * 0.95 then
					local hairpin = inHairpin(p, p.pvS[i]) or inHairpin(p, p.pvS[i] + 60) or inHairpin(p, p.pvS[i] - 60)
					if hairpin then
						warn("%s: sag R %.0f at a hairpin end, s %.0f", p.id, R, p.pvS[i])
					else
						fail("%s: sag R %.0f < %.0f at s %.0f", p.id, R, cls.sagR, p.pvS[i])
					end
				end
			end
		end
	end
	-- fast crests: after a long straight run-up an F1 car is near its top speed; a crest tighter
	-- than FastCrest.crestR would unload it (lift-off above sqrt(R * G))
	if cls.crestR < FC.crestR then
		for i = 2, #p.pvS - 1 do
			local gIn = (p.pvY[i] - p.pvY[i - 1]) / (p.pvS[i] - p.pvS[i - 1])
			local gOut = (p.pvY[i + 1] - p.pvY[i]) / (p.pvS[i + 1] - p.pvS[i])
			local dg = gOut - gIn
			if dg < -1e-4 and p.pvL[i] > 0 then
				local run = runUp(p, p.pvS[i])
				if run > FC.runUp then
					fastCrests += 1
					local R = p.pvL[i] / -dg
					-- the fitter's cap (tools/island_fit.luau): a crest just before or after a hairpin
					-- keeps its curve out of the hairpin core, never under the class crest radius (a car
					-- braking for the hairpin, or leaving it, is far below the fast-crest speed there)
					local need = FC.crestR
					for _, h in p.hairpins do
						local c0, c1 = h[1] + Island.HairpinCore, h[2] - Island.HairpinCore
						local sv = p.pvS[i]
						local gap = if sv < c0 then c0 - sv elseif sv > c1 then sv - c1 else 0
						need = math.min(need, math.max(cls.crestR, 2 * gap / -dg))
					end
					if R < need * 0.97 then
						fail("%s: crest R %.0f after a %.0f-stud run-up at s %.0f (needs %.0f)", p.id, R, run, p.pvS[i], need)
					end
				end
			end
		end
	end
	-- plan radius: the class hairpinR inside the declared hairpins (and their width tapers), the
	-- class minR everywhere else (the fitter may shrink a fitted road's fillet to the room its legs
	-- leave, by 1 % at most)
	if p.kind ~= "bridge" then
		local hr = cls.hairpinR or 45
		if hminR < hr - 0.5 then
			fail("%s: hairpin radius %.1f at s %.0f is under the class %.1f", p.id, hminR, hminS, hr)
		end
		if ominR < cls.minR * 0.99 then
			fail("%s: plan radius %.1f at s %.0f outside the hairpins is under the class minR %.0f", p.id, ominR, ominS, cls.minR)
		end
	end
	-- a GP-1 can follow the inside kerb of the tightest hairpin the class allows within its lock:
	-- the widened surface's inner edge (kerb included), hairpinR - hairpinHalf from the centre, stays
	-- outside the full-lock path of its inner rear tyre (GP1_TYRE)
	if #p.hairpins > 0 then
		local inner = (cls.hairpinR or 45) - p.hairpinHalf
		if inner < GP1_TYRE then
			fail("%s: the tightest hairpin's inside kerb edge at %.1f is inside the GP-1's full-lock inner rear tyre path at %.1f", p.id, inner, GP1_TYRE)
		end
	end
	-- plan tangency: every element starts on the heading the one before it ends on (an unfilleted
	-- vertex is a steering snap and a sliver crease in the built strips)
	for i = 2, #p.elements do
		local a, b = p.elements[i - 1], p.elements[i]
		local hx, hz = a.hx, a.hz
		if a.arc then
			local phi = a.len / a.r * a.turn
			local c, sn = math.cos(phi), math.sin(phi)
			hx, hz = a.hx * c - a.hz * sn, a.hx * sn + a.hz * c
		end
		local jump = math.abs(math.atan2(hx * b.hz - hz * b.hx, hx * b.hx + hz * b.hz))
		if jump > 0.002 then
			if designed[p.id] then
				fail("%s: the plan heading jumps %.4f rad at s %.1f (an unfilleted vertex)", p.id, jump, b.s0)
			else
				table.insert(kept.kinks, ("%s %.4f rad at s %.1f"):format(p.id, jump, b.s0))
			end
		end
	end
	-- the ends (Island.RoadEnds): level and straight for `pad` studs from a pad edge, `tee` from a
	-- through road's kerb (a fitted road's shorter ends are reported)
	if designed[p.id] then
		local m = #p.pvS
		local first, last = p.elements[1], p.elements[#p.elements]
		local level0 = if math.abs(p.pvY[2] - p.pvY[1]) < 1e-6 then p.pvS[2] - p.pvL[2] / 2 else 0
		local level1 = if math.abs(p.pvY[m - 1] - p.pvY[m]) < 1e-6 then p.pvS[m] - p.pvS[m - 1] - p.pvL[m - 1] / 2 else 0
		local straight0 = if first.arc then 0 else first.len
		local straight1 = if last.arc then 0 else last.len
		for _, e in { { "start", level0, straight0 }, { "end", level1, straight1 } } do
			local kind = (endKind[p.id] or {})[e[1]]
			if kind ~= nil then
				local RE = Island.RoadEnds
				local need = if p.kind == "trail" then RE.trail elseif kind == "pad" then RE.pad else RE.tee
				local lev = if p.kind == "trail" then math.huge else e[2]
				if math.min(lev, e[3]) < need - 0.05 then
					fail("%s %s (%s): level for %.1f and straight for %.1f, under the %d the end needs", p.id, e[1], kind, e[2], e[3], need)
				end
			end
		end
	elseif p.kind ~= "bridge" then
		local m = #p.pvS
		local first, last = p.elements[1], p.elements[#p.elements]
		local level0 = if math.abs(p.pvY[2] - p.pvY[1]) < 1e-6 then p.pvS[2] - p.pvL[2] / 2 else 0
		local level1 = if math.abs(p.pvY[m - 1] - p.pvY[m]) < 1e-6 then p.pvS[m] - p.pvS[m - 1] - p.pvL[m - 1] / 2 else 0
		local straight0 = if first.arc then 0 else first.len
		local straight1 = if last.arc then 0 else last.len
		for _, e in { { "start", level0, straight0 }, { "end", level1, straight1 } } do
			local kind = (endKind[p.id] or {})[e[1]]
			if kind ~= nil and p.kind == "trail" then
				if e[3] < Island.RoadEnds.trail - 0.05 then
					fail("%s %s (%s): straight for %.1f, under the %d a trail end needs", p.id, e[1], kind, e[3], Island.RoadEnds.trail)
				end
			elseif kind ~= nil then
				local need = if kind == "pad" then Island.RoadEnds.pad else Island.RoadEnds.tee
				if math.min(e[2], e[3]) < need - 0.05 then
					table.insert(kept.ends, ("%s %s level %.1f straight %.1f"):format(p.id, e[1], e[2], e[3]))
				end
			end
		end
	end
	print(("%-14s %-9s %7.0f %6.1f %6.0f %7.0f %7.0f %7.0f %6.0f %6.0f %4.0f..%-4.0f %s"):format(
		p.id,
		p.class,
		p.length,
		gmax * 100,
		kminR,
		crestMin,
		math.sqrt(G * crestMin),
		sagMin,
		maxCut,
		maxFill,
		ymin,
		ymax,
		if gmax > cls.maxGrade + 0.002 and p.kind ~= "bridge" then ("max at s %.0f"):format(gmaxS) else ""
	))
	if VERBOSE then
		for _, st in p.structures do
			print(("    %-10s %6.0f..%-6.0f %5.0f  %s"):format(st.kind, st.s0, st.s1, st.s1 - st.s0, st.name))
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- 2. Junctions: tee ends sit on the through road's kerb at its height; pad ends at pad height
-- ---------------------------------------------------------------------------------------------
local padById = {}
for _, p in Island.Pads do
	padById[p.id] = p
end
for _, j in IslandRoads.Junctions do
	local branch = RoadPath.get(j.branch)
	if branch == nil then
		fail("junction: unknown branch %s", tostring(j.branch))
		continue
	end
	local s = if j.at == "start" then 0 else branch.length
	local bx, by, bz = RoadPath.eval(branch, s)
	if j.kind == "tee" then
		local road = RoadPath.get(j.road) :: RoadPath.Path
		local x, y, z, tx, tz = RoadPath.eval(road, j.s)
		local half = road.width / 2 + road.kerb
		local ex, ez = x - tz * half * j.side, z + tx * half * j.side
		local dxz = math.sqrt((bx - ex) ^ 2 + (bz - ez) ^ 2)
		if dxz > 0.2 or math.abs(by - y) > 0.05 then
			fail("tee %s on %s: end off by %.2f in plan, %.2f in height", j.branch, j.road, dxz, by - y)
		end
		-- the branch meets the kerb level (zero grade at the joint)
		local _, _, _, _, _, gb = RoadPath.eval(branch, s)
		if math.abs(gb) > 0.002 then
			fail("tee %s on %s: branch grade %.2f %% at the joint", j.branch, j.road, gb * 100)
		end
		-- the branch's kerb corners at the joint sit on the through road's kerb line at its height:
		-- the tee warp twists the branch's last 80 studs to the through road's grade
		do
			local _, _, _, btx, btz = RoadPath.eval(branch, s)
			local bh = branch.width / 2 + branch.kerb
			for _, q in { -bh, bh } do
				local ts = j.s + q * (tx * -btz + tz * btx)
				local ys = RoadPath.surfaceY(branch, s, q)
				local yt = RoadPath.surfaceY(road, ts, j.side * half)
				if math.abs(ys - yt) > 0.1 then
					fail("tee %s on %s: branch kerb corner at q %.1f is %.2f off the through road's kerb", j.branch, j.road, q, ys - yt)
				end
			end
			if math.abs(RoadPath.warpSlope(branch, s)) > 0.08 then
				fail("tee %s on %s: warp cross slope %.1f %%", j.branch, j.road, RoadPath.warpSlope(branch, s) * 100)
			end
			-- the warp is smooth: the cross slope is continuous along the branch
			local prev = RoadPath.warpSlope(branch, 0)
			for t = 1, branch.length, 1 do
				local k = RoadPath.warpSlope(branch, t)
				if math.abs(k - prev) > 0.004 then
					fail("tee %s on %s: warp cross slope jumps %.4f at s %.0f", j.branch, j.road, k - prev, t)
					break
				end
				prev = k
			end
		end
		-- the through road should not be in a hairpin or a sharp bend at the tee
		local _, _, _, _, _, g, k = RoadPath.eval(road, j.s)
		if k ~= 0 and 1 / math.abs(k) < 250 then
			warn("tee %s on %s: through road radius %.0f at the junction (edge fan needed)", j.branch, j.road, 1 / math.abs(k))
		end
		if math.abs(g) > 0.04 then
			warn("tee %s on %s: through grade %.1f %% (branch end warped over 80 studs)", j.branch, j.road, g * 100)
		end
		-- a vertical curve on the through road over the mouth (the branch's kerb corners plus
		-- TeeCurve.margin, along the through road) has TeeCurve.minR or more
		do
			local TC = Island.TeeCurve
			local reach = branch.width / 2 + branch.kerb + TC.margin
			local worstR, worstS = math.huge, j.s
			for t = j.s - reach, j.s + reach, 1 do
				local st = math.clamp(t, 0, road.length)
				local R = RoadPath.vCurveR(road, st, false)
				if R < worstR then
					worstR, worstS = R, st
				end
			end
			if worstR < TC.minR * 0.97 then
				fail("tee %s on %s: the through road's vertical curve over the mouth is R %.0f at s %.0f (TeeCurve %d)", j.branch, j.road, worstR, worstS, TC.minR)
			end
		end
	else
		local pad = padById[j.pad]
		if math.abs(by - pad.y) > 0.05 then
			fail("pad %s: %s ends at %.2f, pad at %.2f", j.pad, j.branch, by, pad.y)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- 3. Terrain against part ground. Under every paved road the ground sits inside the slab
-- (surface - 3 .. surface - 0.3) at 5 offsets (hairpin-widened edges, tee warps included); in the
-- verge it stays 0.2 or more under the roads builder's skirt wedge for 3 studs and 0.5 under the
-- kerb top beyond, so the skirt and kerb never z-fight or get buried.
-- ---------------------------------------------------------------------------------------------
local poke, gap, vpoke = 0, 0, 0
local worstPoke, worstGap, worstV = 0, 0, 0
local wherePoke, whereGap, whereV = "", "", ""
local SK = Island.RoadBuild
-- tee mouths (the corner flares, checked on their own below) are left out of the verge rule
local mouths: { { number } } = {}
for _, j in IslandRoads.Junctions do
	if j.kind == "tee" then
		local br = RoadPath.get(j.branch) :: RoadPath.Path
		table.insert(mouths, { j.x, j.z, br.width / 2 + br.kerb + SK.flare + 8 })
	end
end
local function inMouth(x: number, z: number): boolean
	for _, m in mouths do
		if (x - m[1]) ^ 2 + (z - m[2]) ^ 2 < m[3] * m[3] then
			return true
		end
	end
	return false
end
for _, p in paths do
	if p.kind == "paved" then
		local s = 4
		while s < p.length - 4 do
			local st = RoadPath.structureAt(p, s)
			if st == nil or not st.lift then
				local x, _, z, tx, tz = RoadPath.eval(p, s)
				local half = RoadPath.halfAt(p, s)
				for _, off in { -half + 1, -half / 2, 0, half / 2, half - 1 } do
					local px, pz = x - tz * off, z + tx * off
					local y = RoadPath.surfaceY(p, s, off)
					local h = IslandShape.height(px, pz)
					if h > y - 0.3 then
						poke += 1
						if h - y > worstPoke then
							worstPoke = h - y
							wherePoke = ("%s s %.0f (%.0f, %.0f)"):format(p.id, s, px, pz)
						end
					elseif h < y - 3 and h > W then
						gap += 1
						if y - 3 - h > worstGap then
							worstGap = y - 3 - h
							whereGap = ("%s s %.0f (%.0f, %.0f)"):format(p.id, s, px, pz)
						end
					end
				end
				for _, side in { -1, 1 } do
					local yEdge = RoadPath.surfaceY(p, s, side * half)
					for _, e in { 0.5, 1.5, 2.5, 4.5, 5.5 } do
						local q = side * (half + e)
						local px, pz = x - tz * q, z + tx * q
						local h, zone = IslandShape.sample(px, pz)
						if zone == IslandShape.Zone.Verge and not inMouth(px, pz) then
							local lim = if e <= 3 then yEdge - 0.05 - SK.skirtDrop / SK.skirt * e - 0.2 else yEdge - 0.5
							if h > lim + 1e-6 then
								vpoke += 1
								if h - lim > worstV then
									worstV = h - lim
									whereV = ("%s s %.0f e %.1f (%.0f, %.0f)"):format(p.id, s, e, px, pz)
								end
							end
						end
					end
				end
			end
			s += 24
		end
	end
end
if poke > 0 then
	fail("terrain pokes through road tops at %d samples (worst %.2f at %s)", poke, worstPoke, wherePoke)
end
if gap > 0 then
	fail("terrain leaves a gap under road slabs at %d samples (worst %.2f at %s)", gap, worstGap, whereGap)
end
if vpoke > 0 then
	fail("verge terrain within 0.2 of the skirt or 0.5 of the kerb at %d samples (worst %.2f at %s)", vpoke, worstV, whereV)
end
-- tee mouth flares (RoadPath.flares): the terrain under every flare point stays 0.2 or more under
-- the flare top (the through road's surface at the point's station)
do
	local bad, worst, where, n = 0, 0, "", 0
	for _, f in RoadPath.flares() do
		local half = RoadPath.halfAt(f.road, f.s)
		for a = 0.5, f.r, 1 do
			local st = f.s + f.dir * a
			local x, _, z, tx, tz = RoadPath.eval(f.road, st)
			local y = RoadPath.surfaceY(f.road, st, f.side * half)
			for b = 0.25, RoadPath.flareWidth(f.r, a), 1 do
				local q = f.side * (half + b)
				local px, pz = x - tz * q, z + tx * q
				local h, zone = IslandShape.sample(px, pz)
				n += 1
				if zone ~= IslandShape.Zone.Road and h > y - 0.2 then
					bad += 1
					if h - (y - 0.2) > worst then
						worst = h - (y - 0.2)
						where = ("%s on %s a %.1f b %.1f (%.0f, %.0f)"):format(f.branch.id, f.road.id, a, b, px, pz)
					end
				end
			end
		end
	end
	print(("tee mouth flares: %d corners, %d samples"):format(#RoadPath.flares(), n))
	if bad > 0 then
		fail("terrain within 0.2 of a tee mouth flare top at %d samples (worst %.2f, %s)", bad, worst, where)
	end
end

-- ---------------------------------------------------------------------------------------------
-- 4. The hub seam (every column centre 4k + 2 over the hub, its harbours and the gate channels):
-- Air inside the quay walls' inner faces; water and bed from the first column outside; the bed
-- exactly bedTop within bedFlat of the hub's quay faces; gate plaza quay and end walls hiding every
-- terrain step (wall columns carry the ground in front of the wall); no underwater cliff where the
-- water box fades out; the Bayshore edge on the plaza kerb; footbridge bents in water.
-- ---------------------------------------------------------------------------------------------
local seamWallBottom = math.huge -- lowest ground under the gate plaza walls
do
	local H = Island.Hub
	local GT = Island.Gates[1]
	local Zn = IslandShape.Zone
	local GATE_END = GT.halfZ + GT.wall
	local bad = 0
	local function badAt(fmt: string, ...: any)
		bad += 1
		if bad <= 6 then
			fail("hub seam: " .. fmt, ...)
		end
	end
	local X0, Z0, NX, NZ = -1398, -1338, 700, 670
	local hs: { number } = table.create(NX * NZ, 0)
	local zs: { number } = table.create(NX * NZ, 0)
	for i = 0, NX - 1 do
		local x = X0 + 4 * i
		local ax = math.abs(x)
		for k = 0, NZ - 1 do
			local z = Z0 + 4 * k
			local az = math.abs(z)
			local h, zone = IslandShape.sample(x, z)
			hs[i * NZ + k + 1], zs[i * NZ + k + 1] = h, zone
			if ax < H.airX and az < H.airZ then
				if zone ~= Zn.Hub then
					badAt("column (%d, %d) inside the quay walls is not Air", x, z)
				end
			else
				if zone == Zn.Hub then
					badAt("column (%d, %d) outside the quay walls is Air", x, z)
				end
				-- where the water box is fully on (boxBlend from its open edges and the plaza corners)
				local cx, cz = math.max(H.waterHalfX - ax, 0), math.max(GATE_END - az, 0)
				local inside = math.min(H.waterHalfZ - az, math.sqrt(cx * cx + cz * cz))
				local onPlaza = ax >= GT.quayX and ax < GT.kerbX and az < GATE_END
				if ax < H.waterHalfX and az < H.waterHalfZ and inside >= H.boxBlend and not onPlaza then
					local ex, ez = math.max(ax - H.halfX, 0), math.max(az - H.halfZ, 0)
					local e = math.sqrt(ex * ex + ez * ez)
					if e <= H.bedFlat and math.abs(h - H.bedTop) > 0.01 then
						badAt("bed %.2f at (%d, %d) next to a hub quay (needs exactly %.1f)", h, x, z, H.bedTop)
					elseif h > H.bedTop + 0.01 then
						badAt("bed %.2f above %.1f at (%d, %d) in the water box", h, H.bedTop, x, z)
					end
				end
			end
		end
	end
	-- plot harbours: the plot quays (|z| 934..944) sink 1 into a bed at bedTop; 18 deep by |z| 1000
	for x = -1000, 1000, 20 do
		for _, z in { 936, 942, 960, 980, 1000, 1060, -936, -942, -960, -980, -1000, -1060 } do
			local h = IslandShape.height(x + 2, z)
			local need = if math.abs(z) < 950 then H.bedTop elseif math.abs(z) < 1000 then H.bedTop - 0.5 else -21
			if h > need + 0.01 then
				fail("harbour too shallow at (%d, %d): bed %.1f (needs %.1f or deeper)", x + 2, z, h, need)
			end
		end
	end
	-- gate plaza quay walls (|x| quayX .. quayX + wall, |z| < GATE_END): both wall columns carry the
	-- channel bed of the column in front (quayX - 2)
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			for z = 2, GATE_END - 2, 4 do
				local hc = IslandShape.sample(sx * (GT.quayX - 2), sz * z)
				for _, x in { GT.quayX + 2, GT.quayX + 6 } do
					local hw = IslandShape.sample(sx * x, sz * z)
					if math.abs(hw - hc) > 0.01 then
						badAt("plaza quay column (%d, %d) %.2f, channel bed in front %.2f", sx * x, sz * z, hw, hc)
					end
					seamWallBottom = math.min(seamWallBottom, hw)
				end
			end
			-- end walls (|z| halfZ .. GATE_END, |x| quayX + wall .. END_WALL_X): the ground outside the
			-- wall, capped at the deck - under; the ground outside never stands over the deck
			for x = GT.quayX + GT.wall + 2, IslandShape.END_WALL_X - 2, 4 do
				local top = IslandShape.plazaTop(sx * x, sz * GT.halfZ) :: number
				local ho = IslandShape.sample(sx * x, sz * (GATE_END + 2))
				if ho > top - 0.3 then
					badAt("ground outside the end wall at (%d, %d) %.2f stands over the deck %.2f", sx * x, sz * (GATE_END + 2), ho, top)
				end
				for _, z in { GT.halfZ + 2, GT.halfZ + 6 } do
					local hw = IslandShape.sample(sx * x, sz * z)
					if math.abs(hw - math.min(ho, top - GT.under)) > 0.01 then
						badAt("end-wall column (%d, %d) %.2f, ground outside %.2f", sx * x, sz * z, hw, ho)
					end
					seamWallBottom = math.min(seamWallBottom, hw)
				end
				local hd = IslandShape.sample(sx * x, sz * (GT.halfZ - 2))
				local td = IslandShape.plazaTop(sx * x, sz * (GT.halfZ - 2)) :: number
				if math.abs(hd - (td - GT.under)) > 0.01 then
					badAt("plaza deck column (%d, %d) %.2f, deck top %.2f", sx * x, sz * (GT.halfZ - 2), hd, td)
				end
			end
		end
	end
	if GT.wallBottom > seamWallBottom - 1 then
		fail("gate plaza walls stop at %.1f, the ground under them falls to %.1f (they must sink 1 into it)", GT.wallBottom, seamWallBottom)
	end
	-- no terrain cliff between neighbouring columns (outside the hub walls, the plaza walls and any
	-- crib wall, which hide their own steps)
	local function walled(i: number, k: number): boolean
		local x, z = math.abs(X0 + 4 * i), math.abs(Z0 + 4 * k)
		if x < H.airX + 4 and z < H.airZ + 4 then
			return true
		end
		if x >= GT.quayX - 4 and x < GT.kerbX + 4 and z < GATE_END + 4 then
			return true
		end
		return zs[i * NZ + k + 1] == Zn.Wall or zs[i * NZ + k + 1] == Zn.Road
	end
	local worst, wx, wz = 0, 0, 0
	for i = 0, NX - 2 do
		for k = 0, NZ - 2 do
			if not walled(i, k) then
				local h0 = hs[i * NZ + k + 1]
				for _, d in { { 1, 0 }, { 0, 1 } } do
					local i1, k1 = i + d[1], k + d[2]
					if not walled(i1, k1) then
						local dh = math.abs(hs[i1 * NZ + k1 + 1] - h0)
						if dh > worst then
							worst, wx, wz = dh, X0 + 4 * i, Z0 + 4 * k
						end
					end
				end
			end
		end
	end
	print(("hub seam: steepest step between neighbouring columns %.2f per 4 studs at (%d, %d); plaza walls stand on ground down to %.1f"):format(
		worst,
		wx,
		wz,
		seamWallBottom
	))
	if worst > 6 then
		fail("hub seam: a %.1f-stud step between neighbouring columns at (%d, %d)", worst, wx, wz)
	end
	if bad > 0 then
		fail("hub seam: %d bad samples", bad)
	end
	-- gate plazas: the Bayshore's surfaced edge runs along the plaza's kerb edge, level with it,
	-- for the plaza's whole length plus 20 (the plaza meets the road in a butt joint, no kerb)
	for _, g in Island.Gates do
		local p = RoadPath.get(if g.sign < 0 then "bayshore_w" else "bayshore_e") :: RoadPath.Path
		local worstX, worstY = 0, 0
		for s = 0, p.length, 2 do
			local x, y, z = RoadPath.eval(p, s)
			if math.abs(z) <= g.halfZ + 20 then
				worstX = math.max(worstX, math.abs(math.abs(x) - p.width / 2 - g.kerbX))
				worstY = math.max(worstY, math.abs(y - g.yKerb))
			end
		end
		if worstX > 0.01 or worstY > 0.01 then
			fail("%s: the Bayshore edge leaves the plaza kerb edge by %.2f (x) / %.2f (y)", g.name, worstX, worstY)
		end
	end
	-- footbridges: every bent's piles stand in water at least 8 deep
	local F = Island.Footbridges
	for _, sp in F.spans do
		for k = 1, F.bents do
			local x = sp[1] * (F.xHub + (F.xGate - F.xHub) * k / (F.bents + 1))
			for _, dz in { -F.girder.z, F.girder.z } do
				local h = IslandShape.height(x, sp[2] + dz)
				if h > W - 8 then
					fail("footbridge bent at (%.0f, %.0f) stands on ground %.1f", x, sp[2] + dz, h)
				end
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- 5. Bridges: piers in water, clearance, and the cross-section rules: legs clear of the slab, the
-- deck band inside one tower section, struts between the legs' inner faces inside one section and
-- clear of the deck, the pier under both legs, anchorages outside the barrier line with the walkway
-- portal through them, the road level over each anchorage, the side-span cable falling all the way
-- to the anchorage and its suspenders at least 6 long.
-- ---------------------------------------------------------------------------------------------
for _, b in Island.Bridges do
	local p = RoadPath.get(b.road) :: RoadPath.Path
	local D = b.deck
	local yMidDeck = RoadPath.heightAt(p, p.length / 2)
	local yTower = RoadPath.heightAt(p, b.halfLength - b.towerX)
	local yAnchor = RoadPath.heightAt(p, b.halfLength - b.anchorX)
	local clear = yMidDeck - D.truss.bottom - W
	print(("%-18s deck %.1f..%.1f (towers %.1f), truss clearance over the water %.1f, tower top %.0f (%.0f over the deck)"):format(
		b.name,
		p.pvY[1],
		yMidDeck,
		yTower,
		clear,
		b.towerTop,
		b.towerTop - yTower
	))
	for _, sx in { -1, 1 } do
		for _, dx in { -b.pier.x / 2, 0, b.pier.x / 2 } do
			for _, dz in { -b.pier.z / 2, 0, b.pier.z / 2 } do
				local h = IslandShape.height(sx * b.towerX + dx, b.axisZ + dz)
				if h > W - 8 then
					fail("%s: pier at x %d stands on ground %.1f (needs water at least 8 deep)", b.name, sx * b.towerX, h)
				end
			end
		end
	end
	if clear < 60 then
		fail("%s: midspan clearance %.1f < 60", b.name, clear)
	end
	local low = b.saddleY - b.sag
	if low - (yMidDeck + D.truss.top) < 6 then
		fail("%s: cable low point %.0f only %.1f over the truss", b.name, low, low - yMidDeck - D.truss.top)
	end
	-- sections stack and step in; the deck band sits inside the deck section; legs clear the slab
	local band0, band1 = yTower - D.truss.bottom - 1, yTower + D.rail.h + 1
	for i, sec in b.sections do
		if i > 1 and math.abs(sec[1] - b.sections[i - 1][2]) > 1e-6 then
			fail("%s: tower section %d does not start where section %d ends", b.name, i, i - 1)
		end
		if i > 1 and (sec[3] >= b.sections[i - 1][3] or sec[4] >= b.sections[i - 1][4]) then
			fail("%s: tower section %d does not step in", b.name, i)
		end
	end
	local ds = b.sections[b.deckSection]
	if band0 < ds[1] or band1 > ds[2] then
		fail("%s: deck band %.1f..%.1f leaves tower section %d (%d..%d)", b.name, band0, band1, b.deckSection, ds[1], ds[2])
	end
	local inner = b.legHalf - ds[4] / 2
	if inner < D.slabHalf + 1 then
		fail("%s: leg inner face %.1f < slab half-width %.1f + 1", b.name, inner, D.slabHalf)
	end
	if inner > D.truss.z0 or b.legHalf + ds[4] / 2 < D.truss.z1 then
		fail("%s: the truss plane is not inside the legs (the truss ends on their x faces)", b.name)
	end
	if b.legHalf + ds[4] / 2 > D.bumpOut.z1 - 6 then
		fail("%s: the walkway bump-out is too narrow round the legs", b.name)
	end
	for _, st in b.struts do
		local sec = b.sections[st[3]]
		if st[1] < sec[1] + 0.5 or st[2] > sec[2] - 2 then
			fail("%s: strut %d..%d is not inside section %d (%d..%d) clear of its step band", b.name, st[1], st[2], st[3], sec[1], sec[2])
		end
		if st[2] > band0 - 2 and st[1] < yTower + 25 then
			fail("%s: strut %d..%d is within the deck band or less than 25 over the road", b.name, st[1], st[2])
		end
		if sec[3] - 2 * b.strutInset < 6 then
			fail("%s: strut %d..%d is under 6 wide after its inset", b.name, st[1], st[2])
		end
	end
	local top = b.sections[#b.sections]
	if math.abs(b.housing.y0 - top[2]) > 1e-6 or math.abs(b.housing.y1 - b.towerTop) > 1e-6 then
		fail("%s: saddle housing %d..%d must sit on the top section and end at the tower top", b.name, b.housing.y0, b.housing.y1)
	end
	if b.housing.width < top[3] or b.housing.depth < top[4] then
		fail("%s: the saddle housing is smaller than the top section", b.name)
	end
	if b.saddleY - b.cableD / 2 < b.housing.y0 + 1 or b.saddleY + b.cableD / 2 > b.housing.y1 - 1 then
		fail("%s: the cable does not pass inside the saddle housing", b.name)
	end
	local s1 = b.sections[1]
	if b.pier.z / 2 < b.legHalf + s1[4] / 2 + 4 or b.pier.x / 2 < s1[3] / 2 + 4 then
		fail("%s: the pier does not cover both legs with 4 to spare", b.name)
	end
	if math.abs(s1[1] - b.pier.top) > 1e-6 then
		fail("%s: the legs do not start on the pier top", b.name)
	end
	local A = b.anchorage
	if A.z0 < D.slabHalf + 1 then
		fail("%s: anchorage inner face %.1f inside the barrier line", b.name, A.z0)
	end
	if A.portal.z0 > D.walkway.z0 or A.portal.z1 < D.walkway.z1 then
		fail("%s: the walkway portal does not clear the walkway", b.name)
	end
	if
		b.legHalf - b.cableD / 2 < A.z0 + 1
		or b.legHalf + b.cableD / 2 > A.z1 - 1
		or b.cableEnd + b.cableD / 2 > A.above - 1
		or b.cableEnd - b.cableD / 2 < A.portal.h + 1
	then
		fail("%s: the cable does not land inside the anchorage face above the portal", b.name)
	end
	if b.halfLength - b.anchorX < A.length then
		fail("%s: the anchorage is longer than the approach", b.name)
	end
	local ya0 = RoadPath.heightAt(p, b.halfLength - b.anchorX - A.length)
	local ya1 = RoadPath.heightAt(p, b.halfLength - b.anchorX + 4)
	if math.abs(yAnchor - ya0) > 0.01 or math.abs(yAnchor - ya1) > 0.01 then
		fail("%s: the road is not level under the anchorage (%.2f .. %.2f .. %.2f)", b.name, ya0, yAnchor, ya1)
	end
	-- side-span cable: the main span's curvature, saddle to the anchorage face
	local c = 8 * b.sag / (2 * b.towerX) ^ 2
	local span = b.anchorX - b.towerX
	local ey = yAnchor + b.cableEnd
	local a = (ey - b.saddleY - c * span * span / 2) / span
	if a + c * span >= 0 then
		fail("%s: the side-span cable is not falling all the way to the anchorage", b.name)
	end
	local minSus = math.huge
	for u = b.suspenderStep, span - 20, b.suspenderStep do
		local yc = b.saddleY + a * u + c * u * u / 2
		local yr = RoadPath.heightAt(p, b.halfLength - b.towerX - u)
		minSus = math.min(minSus, yc - b.cableD / 2 - (yr + D.truss.top))
	end
	if minSus < 6 then
		fail("%s: a side-span suspender is only %.1f long", b.name, minSus)
	end
	local strutText = {}
	for _, st in b.struts do
		table.insert(strutText, ("%d..%d x %.0f"):format(st[1], st[2], 2 * (b.legHalf - b.sections[st[3]][4] / 2)))
	end
	print(("%-18s leg inner face %.1f, shortest side suspender %.1f, struts %s"):format(b.name, inner, minSus, table.concat(strutText, ", ")))
end

-- ---------------------------------------------------------------------------------------------
-- 6. Faces: how far each written plane moves the natural ground
-- ---------------------------------------------------------------------------------------------
for _, f in IslandRoads.Faces do
	local lo, hi = math.huge, -math.huge
	for u = f.u0, f.u1, 40 do
		for v = 0, f.W, 30 do
			local x = f.ox + f.ux * u + f.vx * v
			local z = f.oz + f.uz * u + f.vz * v
			local nat = IslandShape.natural(x, z)
			local plane = f.y0 + (f.y1 - f.y0) * v / f.W
			lo = math.min(lo, plane - nat)
			hi = math.max(hi, plane - nat)
		end
	end
	print(("face %-13s plane %4.0f..%-4.0f  raises ground by up to %4.0f, lowers by up to %4.0f"):format(f.stack, f.y0, f.y1, hi, -lo))
	if hi > 160 or -lo > 160 then
		warn("face %s moves the ground by more than 160", f.stack)
	end
end

-- ---------------------------------------------------------------------------------------------
-- 7. Crib walls, steep ground beside the verge, the trail's tee ends, the lava causeway
-- ---------------------------------------------------------------------------------------------
-- Crib walls exactly as the roads builder places them: IslandShape.wallAt every 8 studs on both
-- sides of every paved road (lifted structures excepted), runs extended 8 past both ends and
-- merged across gaps under 24. Every Wall-zone column beside a road must lie inside one of that
-- road's runs, and no column within 12 of a verge edge may be steeper than 60 degrees outside a
-- run (the band ramps a step of up to Walls.ramp over 8 studs: 56 degrees at most).
type Run = { s0: number, s1: number, top: number }
local wallRuns: { [string]: { [number]: { Run } } } = {}
local wallLength, wallParts = 0, 0
local wallPts: { { number } } = {} -- x, z, parts (for the per-circle count)
for _, p in paths do
	if p.kind == "paved" then
		wallRuns[p.id] = {}
		for _, side in { -1, 1 } do
			local runs: { Run } = {}
			local cur: Run? = nil
			local s = 0
			while s <= p.length do
				local st = RoadPath.structureAt(p, s)
				local need, top = false, 0
				if st == nil or not st.lift then
					need, top = IslandShape.wallAt(p, s, side)
				end
				if need then
					if cur ~= nil and s - cur.s1 < 24 + 16 then
						cur.s1 = s
						cur.top = math.max(cur.top, top)
					else
						cur = { s0 = s, s1 = s, top = top }
						table.insert(runs, cur :: Run)
					end
				end
				s += 8
			end
			for _, r in runs do
				r.s0 = math.max(0, r.s0 - 8)
				r.s1 = math.min(p.length, r.s1 + 8)
				wallLength += r.s1 - r.s0
				local n = math.ceil((r.s1 - r.s0) / 16) + math.ceil((r.s1 - r.s0) / 32) + 2 -- blocks, cap, end returns
				wallParts += n
				local x, _, z = RoadPath.eval(p, (r.s0 + r.s1) / 2)
				table.insert(wallPts, { x, z, n })
			end
			wallRuns[p.id][side] = runs
		end
	end
end
local function inRun(id: string, side: number, s: number): boolean
	local byRoad = wallRuns[id]
	if byRoad == nil then
		return false
	end
	for _, r in byRoad[side] do
		if s >= r.s0 and s <= r.s1 then
			return true
		end
	end
	return false
end
do
	local uncovered, steep, worstSlope, worstRise, naturalFalls = 0, 0, 0, 0, 0
	local whereU, whereS = "", ""
	local TAN60 = math.tan(math.rad(60))
	for _, p in paths do
		if p.kind == "paved" then
			local s = 4
			while s < p.length - 4 do
				local st = RoadPath.structureAt(p, s)
				if st == nil or not st.lift then
					local x, _, z, tx, tz = RoadPath.eval(p, s)
					local half = RoadPath.halfAt(p, s)
					for _, side in { -1, 1 } do
						local covered = inRun(p.id, side, s)
						local prevH, prevZone = nil, nil
						for e = 0, 12, 2 do
							local q = side * (half + p.verge + e)
							local px, pz = x - tz * q, z + tx * q
							local h, zone = IslandShape.sample(px, pz)
							if zone == IslandShape.Zone.Wall and not covered and not inMouth(px, pz) then
								uncovered += 1
								whereU = ("%s s %.0f side %d (%.0f, %.0f)"):format(p.id, s, side, px, pz)
								if VERBOSE then
									print("  wall zone uncovered: " .. whereU)
								end
							end
							local soft = zone ~= IslandShape.Zone.Road
								and zone ~= IslandShape.Zone.Plaza
								and zone ~= IslandShape.Zone.Wall
								and zone ~= IslandShape.Zone.Bridge
								and zone ~= IslandShape.Zone.Harbour
							if prevH ~= nil and soft and prevZone ~= nil and not covered and not inMouth(px, pz) then
								local slope = math.abs(h - prevH) / 2
								local roadMade = prevZone == IslandShape.Zone.Verge or prevZone == IslandShape.Zone.Cut or prevZone == IslandShape.Zone.Fill
								if h < prevH and roadMade and slope > worstSlope then
									worstSlope = slope
								end
								if h > prevH and slope > worstRise then
									worstRise = slope
								end
								-- falling ground (outward and down) is what can undercut a verge and its rail posts;
								-- rising ground beyond a verge is a cut face or a natural cliff and is reported only
								local made = prevZone == IslandShape.Zone.Verge or prevZone == IslandShape.Zone.Cut or prevZone == IslandShape.Zone.Fill
								if h < prevH and slope > TAN60 and h > W and prevH > W and not made then
									naturalFalls += 1
								end
								if h < prevH and slope > TAN60 and h > W and prevH > W and made then
									steep += 1
									whereS = ("%s s %.0f side %d e %d (%.0f, %.0f) %.1f per 2"):format(p.id, s, side, e, px, pz, h - prevH)
									if VERBOSE then
										print(("  steep: %s zone %d prev zone %d"):format(whereS, zone, prevZone :: number))
									end
								end
							end
							prevH, prevZone = h, if soft then zone else nil
						end
					end
				end
				s += 16
			end
		end
	end
	print(("crib walls: %.0f studs in runs, about %d parts; within 12 of a verge outside walls the steepest graded fall is %.0f degrees (rising ground: %.0f); %d natural faces over 60 degrees start within 12 of a verge"):format(
		wallLength,
		wallParts,
		math.deg(math.atan(worstSlope)),
		math.deg(math.atan(worstRise)),
		naturalFalls
	))
	if uncovered > 0 then
		fail("%d Wall-zone columns outside every crib wall run (last at %s)", uncovered, whereU)
	end
	if steep > 0 then
		fail("%d places fall away steeper than 60 degrees within 12 of a verge outside walls (last at %s)", steep, whereS)
	end
end

-- fill: measured as tools/island_fit.luau measures it. On a hand-designed alignment
-- (IslandShape.fillAt): the larger of the centreline's and each kerb edge's fill over the designed
-- ground (the natural ground with only the faces graded in: the pads, plazas and the roads' own
-- cones are made ground and do not count). On a road fitted from control points (the VERSION 5
-- rule): the centreline's fill over the island with no roads on it (the faces, pads, plazas and hub
-- count as ground), and its runs by the stricter measure are reported. A run of 40 studs or more
-- with fill over 40 must be a lifted structure; shorter runs are reported
do
	local MAX_FILL = 40
	local worst, whereW = 0, ""
	local worstC, whereC = 0, ""
	local worstF, whereF = 0, ""
	local bad, whereB = 0, ""
	for _, p in paths do
		if p.kind == "paved" then
			local strict = designed[p.id] == true
			local runS: number? = nil
			local keptS: number? = nil
			local s = 0
			local function close(run: number?, at: number, isKept: boolean)
				if run == nil or at - run < 40 then
					return
				end
				if isKept then
					table.insert(kept.fill, ("%s s %.0f..%.0f"):format(p.id, run, at))
				else
					bad += 1
					whereB = ("%s s %.0f..%.0f"):format(p.id, run, at)
				end
			end
			while s <= p.length do
				local st = RoadPath.structureAt(p, s)
				local deep, deepKept = false, false
				if st == nil then
					local fill, centre = IslandShape.fillAt(p, s)
					local x, y, z = RoadPath.eval(p, s)
					if strict then
						if fill > worst then
							worst, whereW = fill, ("%s s %.0f (%.0f, %.0f)"):format(p.id, s, x, z)
						end
						if centre > worstC then
							worstC, whereC = centre, ("%s s %.0f (%.0f, %.0f)"):format(p.id, s, x, z)
						end
						deep = fill > MAX_FILL
					else
						local f5 = (y - 1.5) - IslandShape.sample(x, z, {})
						if f5 > worstF then
							worstF, whereF = f5, ("%s s %.0f (%.0f, %.0f)"):format(p.id, s, x, z)
						end
						deep = f5 > MAX_FILL
						deepKept = fill > MAX_FILL
					end
				end
				if deep and runS == nil then
					runS = s
				elseif not deep and runS ~= nil then
					close(runS, s - 4, false)
					runS = nil
				end
				if deepKept and keptS == nil then
					keptS = s
				elseif not deepKept and keptS ~= nil then
					close(keptS, s - 4, true)
					keptS = nil
				end
				s += 4
			end
			close(runS, p.length, false)
			close(keptS, p.length, true)
		end
	end
	print(("fill outside structures: the mountain roads over the designed ground, deepest %.1f at a kerb or the centre (%s), %.1f at the centre (%s); the fitted roads at the centre over the island with no roads, deepest %.1f (%s)"):format(
		worst,
		whereW,
		worstC,
		whereC,
		worstF,
		whereF
	))
	if bad > 0 then
		fail("%d runs of 40 studs or more with fill over %d and no lifted structure (last %s)", bad, MAX_FILL, whereB)
	end
end

-- clearance between different roads: where two roads within ROAD_DY of each other in height pass
-- side by side (away from a tee joining them and from a pad both end on), their verge edges stay
-- ROAD_GAP or more apart, so neither's verge, rails or cut and fill run into the other's
do
	local ROAD_GAP, ROAD_DY = 40, 10
	local padOf: { [string]: Island.Pad } = {}
	for _, pd in Island.Pads do
		padOf[pd.id] = pd
	end
	local function joined(a: string, b: string, x: number, z: number): boolean
		for _, j in IslandRoads.Junctions do
			if j.kind == "tee" and ((j.branch == a and j.road == b) or (j.road == a and j.branch == b)) then
				if (x - j.x) ^ 2 + (z - j.z) ^ 2 < 150 * 150 then
					return true
				end
			end
		end
		for _, j in IslandRoads.Junctions do
			if j.kind == "pad" and j.branch == a then
				for _, k in IslandRoads.Junctions do
					if k.kind == "pad" and k.branch == b and k.pad == j.pad then
						local pd = padOf[j.pad]
						local r = math.sqrt(pd.hx * pd.hx + pd.hz * pd.hz) + 150
						if (x - pd.x) ^ 2 + (z - pd.z) ^ 2 < r * r then
							return true
						end
					end
				end
			end
		end
		return false
	end
	local closest, whereC = math.huge, ""
	local bad, whereB = 0, ""
	for _, p in paths do
		if p.kind == "paved" then
			local s = 0
			while s <= p.length do
				local x, y, z = RoadPath.eval(p, s)
				local hp = RoadPath.halfAt(p, s) + p.verge
				for _, id in RoadPath.piecesNear(x, z, 120) do
					local op, os, od = RoadPath.pieceNearest(id, x, z)
					if op ~= nil and op ~= p and op.kind == "paved" then
						local _, yo = RoadPath.eval(op, os)
						if math.abs(y - yo) < ROAD_DY and not joined(p.id, op.id, x, z) then
							local gap = od - hp - RoadPath.halfAt(op, os) - op.verge
							if gap < closest then
								closest, whereC = gap, ("%s s %.0f and %s s %.0f (%.0f, %.0f)"):format(p.id, s, op.id, os, x, z)
							end
							if gap < ROAD_GAP then
								bad += 1
								whereB = ("%s s %.0f and %s s %.0f, %.1f apart"):format(p.id, s, op.id, os, gap)
							end
						end
					end
				end
				s += 4
			end
		end
	end
	print(("clearance between different roads within %d in height: closest verges %.1f apart (%s)"):format(ROAD_DY, closest, whereC))
	if bad > 0 then
		fail("%d places where two roads within %d in height pass with their verges under %d apart (last %s)", bad, ROAD_DY, ROAD_GAP, whereB)
	end
end

-- rising ground within CLIFF_REACH of a verge: a cliff the builder made (made ground on both sides
-- of the step, as at a pad or a plaza beside a road cut) or a step from made ground onto natural
-- ground (a cut or fill cone meeting a steep face) fails over 70 degrees; a rise within natural
-- ground is reported only, and so is made ground falling away steeper than 70 degrees. A step
-- inside another road's crib-wall band (the Wall zone, which IslandShape sets only where that
-- road's wall test builds a wall) is the face of that wall
do
	local Zn = IslandShape.Zone
	local MADE = {
		[Zn.Road] = true,
		[Zn.Verge] = true,
		[Zn.Plaza] = true,
		[Zn.Cut] = true,
		[Zn.Fill] = true,
		[Zn.Wall] = true,
		[Zn.Bridge] = true,
		[Zn.Trail] = true,
	}
	local TAN70 = math.tan(math.rad(70))
	local CLIFF_REACH = 40
	local worst = { made = 0, mixed = 0, natural = 0 }
	local where = { made = "", mixed = "", natural = "" }
	local cliffs, whereC = 0, ""
	local falls: { string } = {}
	local fallSeen: { [string]: boolean } = {}
	for _, p in paths do
		if p.kind == "paved" then
			local s = 4
			while s < p.length - 4 do
				local st = RoadPath.structureAt(p, s)
				if st == nil or not st.lift then
					local x, _, z, tx, tz = RoadPath.eval(p, s)
					local half = RoadPath.halfAt(p, s)
					for _, side in { -1, 1 } do
						if not inRun(p.id, side, s) then
							local prevH, prevZone = nil, nil
							for e = 0, CLIFF_REACH do
								local q = side * (half + p.verge + e)
								local px, pz = x - tz * q, z + tx * q
								local h, zone = IslandShape.sample(px, pz)
								if prevH ~= nil and h > prevH and zone ~= Zn.Wall and prevZone ~= Zn.Wall and not inMouth(px, pz) then
									local slope = h - prevH
									local kind = if MADE[zone] and MADE[prevZone] then "made" elseif MADE[zone] or MADE[prevZone] then "mixed" else "natural"
									if slope > worst[kind] then
										worst[kind] = slope
										where[kind] = ("%s s %.0f side %d e %d (%.0f, %.0f)"):format(p.id, s, side, e, px, pz)
									end
									if kind ~= "natural" and slope > TAN70 then
										cliffs += 1
										whereC = ("%s s %.0f side %d e %d (%.0f, %.0f) %.1f per stud"):format(p.id, s, side, e, px, pz, slope)
									end
								elseif prevH ~= nil and h < prevH - TAN70 and (MADE[zone] or MADE[prevZone]) and zone ~= Zn.Wall and prevZone ~= Zn.Wall and not inMouth(px, pz) then
									-- made ground falling away steeper than 70 degrees (reported)
									local key = ("%s %d %d"):format(p.id, side, s // 64)
									if not fallSeen[key] then
										fallSeen[key] = true
										table.insert(falls, ("%s s %.0f side %d e %d (%.0f, %.0f) %.1f per stud"):format(p.id, s, side, e, px, pz, prevH - h))
									end
								end
								prevH, prevZone = h, zone
							end
						end
					end
				end
				s += 8
			end
		end
	end
	print(("rising ground within %d of a verge outside crib walls (its own and other roads'): made %.0f degrees (%s), made onto natural %.0f (%s), natural %.0f (%s)"):format(
		CLIFF_REACH,
		math.deg(math.atan(worst.made)),
		where.made,
		math.deg(math.atan(worst.mixed)),
		where.mixed,
		math.deg(math.atan(worst.natural)),
		where.natural
	))
	if cliffs > 0 then
		fail("%d places within %d of a verge rise steeper than 70 degrees on or onto made ground (last at %s)", cliffs, CLIFF_REACH, whereC)
	end
	-- made ground falling away from a verge steeper than 70 degrees (another road's cut cone near its
	-- reach meeting this road's cut bank, or two cones of one road meeting): reported for a look in
	-- Studio (docs/STATUS.md), one entry per 64 studs of road and side
	if #falls > 0 then
		warn("%d stretches where made ground within %d of a verge falls away steeper than 70 degrees: %s", #falls, CLIFF_REACH, table.concat(falls, "; "))
	end
end

-- cones meet the natural ground before they end: no step where they stop at CONE_REACH
do
	local worst, where = 0, ""
	for _, p in paths do
		if p.kind == "paved" then
			for s = 16, p.length - 16, 32 do
				local st = RoadPath.structureAt(p, s)
				if st == nil or not st.lift then
					local x, _, z, tx, tz = RoadPath.eval(p, s)
					for _, side in { -1, 1 } do
						local q0, q1 = side * (IslandShape.CONE_REACH - 3), side * (IslandShape.CONE_REACH + 3)
						local ax, az = x - tz * q0, z + tx * q0
						local bx, bz = x - tz * q1, z + tx * q1
						-- only where this stretch of road is the nearest road to both points (in stacks
						-- and near junctions the next road's own cones and walls take over)
						local pa, sa = RoadPath.nearest(ax, az, IslandShape.CONE_REACH + 20)
						local pb, sb = RoadPath.nearest(bx, bz, IslandShape.CONE_REACH + 20)
						local own = pa == p and pb == p and math.abs(sa - s) < 40 and math.abs(sb - s) < 40
						local h0, z0 = IslandShape.sample(ax, az)
						local h1 = IslandShape.height(bx, bz)
						-- a cone still shaping the ground at its end (zone Cut or Fill there): the change
						-- across CONE_REACH beyond the slope on either side of it is the step
						local coned = z0 == IslandShape.Zone.Cut or z0 == IslandShape.Zone.Fill
						local qa, qb = side * (IslandShape.CONE_REACH - 9), side * (IslandShape.CONE_REACH + 9)
						local hl = IslandShape.height(x - tz * qa, z + tx * qa)
						local hr = IslandShape.height(x - tz * qb, z + tx * qb)
						local excess = math.abs(h1 - h0) - math.max(math.abs(h0 - hl), math.abs(hr - h1))
						if own and coned and excess > worst then
							worst = excess
							where = ("%s s %.0f side %d"):format(p.id, s, side)
						end
					end
				end
			end
		end
	end
	print(("cone ends: largest step across CONE_REACH %.1f (beyond the slope either side, %s)"):format(worst, where))
	if worst > 3 then
		fail("a cut or fill cone stops short of the ground at CONE_REACH (%.1f step at %s)", worst, where)
	end
end

-- the trail's tee ends: across the trail's width at 1 and 3 studs from the joint, the terrain
-- surface (the trail itself) is within 0.25 of the through road's kerb height (no lip for bikes)
for _, j in IslandRoads.Junctions do
	local br = RoadPath.get(j.branch)
	if j.kind == "tee" and br ~= nil and br.kind == "trail" then
		local road = RoadPath.get(j.road) :: RoadPath.Path
		local half = road.width / 2 + road.kerb
		local sb = if j.at == "start" then 0 else br.length
		local _, _, _, btx, btz = RoadPath.eval(br, sb)
		local dir = if j.at == "start" then 1 else -1
		local worst = 0
		for _, d in { 1, 3 } do
			for q = -br.width / 2 + 1, br.width / 2 - 1, 2 do
				local x, _, z = RoadPath.eval(br, sb + dir * d)
				local px, pz = x - btz * q, z + btx * q
				-- the through road's station level with this point (Newton steps along its tangent)
				local ts = j.s
				for _ = 1, 8 do
					local rx, rz, rtx, rtz = RoadPath.planAt(road, ts)
					ts += (px - rx) * rtx + (pz - rz) * rtz
				end
				local h = IslandShape.height(px, pz)
				local yk = RoadPath.surfaceY(road, ts, j.side * half)
				worst = math.max(worst, math.abs(h - yk))
			end
		end
		if worst > 0.25 then
			fail("trail %s meets %s with a %.2f lip", j.branch, j.road, worst)
		end
	end
end

-- the lava causeway: the Crater Road stays 10 or more over the lake wherever it crosses it, a car
-- on it is never in lava, and the lake off the causeway is
do
	local V = Island.Volcano
	local lakeR = V.rimR * V.lakeFrac
	local cr = RoadPath.get("crater") :: RoadPath.Path
	local lowest = math.huge
	for s = 0, cr.length, 4 do
		local x, y, z = RoadPath.eval(cr, s)
		if (x - V.x) ^ 2 + (z - V.z) ^ 2 < (lakeR + 30) ^ 2 then
			lowest = math.min(lowest, y)
			for _, q in { -15, 0, 15 } do
				if IslandShape.lavaAt(x + q, y + 0.8, z) then
					fail("crater: a car on the causeway at s %.0f counts as in lava", s)
				end
			end
		end
	end
	print(("lava causeway: road %.1f or higher over the lake (lake %d, reset below %d)"):format(lowest, V.lake, V.lake + 5))
	if lowest < V.lake + 10 then
		fail("crater: the road is only %.1f over the lava lake", lowest - V.lake)
	end
	if not IslandShape.lavaAt(V.x + 100, V.lake + 2.3, V.z) then
		fail("lavaAt misses a bike on the lake")
	end
	-- the reset stops where the lava surface does: a car on the basalt shelf is not in lava
	-- (2026-11-19: it reached radius 221 and reset cars on the shelf at radius 200)
	for _, r in { 200, 210 } do
		local gy = IslandShape.height(V.x + r, V.z)
		if IslandShape.lavaAt(V.x + r, gy + 2.3, V.z) then
			fail("lavaAt resets a car on the shelf at radius %d (ground %.1f)", r, gy)
		end
	end
	-- on foot (VehicleService's walker guard: the feet, 3 under the HumanoidRootPart's centre): every
	-- column of the lava surface (the Lava zone) resets a walker standing on it, and no basalt
	-- shelf column does
	do
		local missed, shelf, lavaCols = 0, 0, 0
		local Zn = IslandShape.Zone
		for gx = -260, 260, 4 do
			for gz = -260, 260, 4 do
				local x, z = V.x + gx, V.z + gz
				local h, zone = IslandShape.sample(x, z)
				if zone == Zn.Lava then
					lavaCols += 1
					if not IslandShape.lavaAt(x, h, z) then
						missed += 1
					end
				elseif zone == Zn.Crater and IslandShape.lavaAt(x, h, z) and h > V.lake + 0.5 then
					shelf += 1
				end
			end
		end
		print(("lava on foot: %d lava surface columns, %d a walker stands on unreset, %d shelf columns reset"):format(lavaCols, missed, shelf))
		if lavaCols == 0 or missed > 0 then
			fail("lavaAt misses a walker on %d of %d lava surface columns", missed, lavaCols)
		end
		if shelf > 0 then
			fail("lavaAt resets a walker on %d basalt shelf columns", shelf)
		end
	end
	for _, l in Island.CausewayLamps do
		local _, s, d = RoadPath.nearest(l[1], l[2], 60)
		local e = d - RoadPath.halfAt(cr, s)
		if math.abs(e - 5) > 0.3 then
			fail("causeway lamp at (%.1f, %.1f) is %.1f out from the kerb (5 expected)", l[1], l[2], e)
		end
	end
	for _, l in Island.LavaLights do
		local _, _, d = RoadPath.nearest(l[1], l[3], 200)
		if d < 60 or (l[1] - V.x) ^ 2 + (l[3] - V.z) ^ 2 > lakeR * lakeR then
			fail("lava light at (%.0f, %.0f) is off the lake or within 60 of the road", l[1], l[3])
		end
	end
end

-- direction sign names (Island.SignDestinations): each for a road that is a tee branch (a pair
-- for a road that starts and ends at tees), and written out in full (no abbreviations: words of two
-- letters or more, no full stops)
for id, named in Island.SignDestinations do
	local tees = {}
	for _, j in RoadPath.data().Junctions do
		if j.branch == id and j.kind == "tee" then
			tees[j.at] = true
		end
	end
	local names: { string } = {}
	if type(named) == "table" then
		if not (tees.start and tees["end"]) then
			fail("SignDestinations %s: a pair of names for a road that does not start and end at tees", id)
		end
		names = { named.atStart, named.atEnd }
	else
		if next(tees) == nil then
			fail("SignDestinations %s: not a road that branches off at a tee", id)
		end
		names = { named }
	end
	for _, name in names do
		if string.find(name, "%.") or string.find(name, "%f[%w]%w%f[%W]") then
			fail("SignDestinations %s: %q looks abbreviated", id, name)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- 8. Points of interest: on the ground they need, off the roads, inside their pad rectangles
-- ---------------------------------------------------------------------------------------------
do
	local Zn = IslandShape.Zone
	local function roadClear(x: number, z: number): number
		local p, s, d = RoadPath.nearest(x, z, 400)
		if p == nil then
			return math.huge
		end
		return d - RoadPath.halfAt(p, s) - p.verge
	end
	local function padRect(padId: string, owner: string): Island.PadRect?
		for _, r in Island.PadLayouts[padId] or {} do
			if r.owner == owner then
				return r
			end
		end
		return nil
	end
	local padById2 = {}
	for _, pd in Island.Pads do
		padById2[pd.id] = pd
	end
	local function inPadRect(padId: string, x: number, z: number): boolean
		local pd = padById2[padId]
		local r = padRect(padId, "landmarks")
		if pd == nil or r == nil then
			return false
		end
		local a = math.rad(pd.rot or 0)
		local rx, rz = x - pd.x, z - pd.z
		local u = rx * math.cos(a) + rz * math.sin(a)
		local v = -rx * math.sin(a) + rz * math.cos(a)
		return u >= r.u0 and u <= r.u1 and v >= r.v0 and v <= r.v1
	end
	-- pad rectangles stay inside their pads and never overlap; landmarks rectangles keep off road ends
	for id, rects in Island.PadLayouts do
		local pd = padById2[id]
		for i, r in rects do
			if r.u0 < -pd.hx or r.u1 > pd.hx or r.v0 < -pd.hz or r.v1 > pd.hz then
				fail("pad %s: the %s rectangle leaves the pad", id, r.owner)
			end
			for k = i + 1, #rects do
				local o = rects[k]
				if r.u0 < o.u1 and o.u0 < r.u1 and r.v0 < o.v1 and o.v0 < r.v1 then
					fail("pad %s: rectangles %d and %d overlap", id, i, k)
				end
			end
		end
	end
	for _, j in IslandRoads.Junctions do
		if j.kind == "pad" and Island.PadLayouts[j.pad] ~= nil then
			local br = RoadPath.get(j.branch) :: RoadPath.Path
			local x, _, z = RoadPath.eval(br, if j.at == "start" then 0 else br.length)
			local pd = padById2[j.pad]
			local a = math.rad(pd.rot or 0)
			local rx, rz = x - pd.x, z - pd.z
			local u = rx * math.cos(a) + rz * math.sin(a)
			local v = -rx * math.sin(a) + rz * math.cos(a)
			for _, r in Island.PadLayouts[j.pad] do
				local m = br.width / 2 + br.kerb + 12
				if r.owner ~= "roads" and u > r.u0 - m and u < r.u1 + m and v > r.v0 - m and v < r.v1 + m then
					fail("pad %s: the %s rectangle is within 12 of the %s mouth", j.pad, r.owner, j.branch)
				end
			end
		end
	end
	for _, po in Island.POIs do
		local h, zone = IslandShape.sample(po.x, po.z)
		if po.id == "FrostcrownLookout" then
			if not inPadRect("SUMMIT", po.x, po.z) then
				fail("Frostcrown Lookout is not in the SUMMIT landmarks rectangle")
			end
		elseif po.id == "AnvilBrink" then
			if not inPadRect("BRINK", po.x, po.z) then
				fail("Anvil Brink lookout is not in the BRINK landmarks rectangle")
			end
		elseif po.kind == "sign" then
			if roadClear(po.x, po.z) < 8 then
				fail("%s stands %.1f outside a verge (8 needed)", po.name, roadClear(po.x, po.z))
			end
		elseif po.kind == "plume" then
			if zone ~= Zn.Lava or roadClear(po.x, po.z) < 40 then
				fail("the plume emitter at (%.0f, %.0f) is not in the lake 40 clear of the causeway", po.x, po.z)
			end
		elseif po.kind == "lighthouse" then
			for _, o in { { 14, 0 }, { -14, 0 }, { 0, 14 }, { 0, -14 }, { 10, 10 }, { -10, -10 }, { 10, -10 }, { -10, 10 } } do
				local hh = IslandShape.height(po.x + o[1], po.z + o[2])
				if hh < W + 1 or hh > 4 - 0.5 then
					fail("the lighthouse plinth rim at (%.0f, %.0f) has ground %.1f (needs %.0f..3.5)", po.x + o[1], po.z + o[2], hh, W + 1)
				end
			end
			if roadClear(po.x, po.z) < 20 then
				fail("the lighthouse is too close to a road")
			end
		end
		local _ = h
	end
	-- the pier: the root over the beach under the deck, the end platform over water 8 or more deep,
	-- clear of every road
	local Pr = Island.Pier
	for _, dz in { -Pr.width / 2, 0, Pr.width / 2 } do
		local hr = IslandShape.height(Pr.rootX, Pr.z + dz)
		if hr > Pr.deckTop - 1 or hr < W then
			fail("pier root at (%.0f, %.0f): ground %.1f (needs %d..%d)", Pr.rootX, Pr.z + dz, hr, W, Pr.deckTop - 1)
		end
		if IslandShape.height(Pr.abutment.x0, Pr.z + dz) < Pr.abutment.bottom + 2 then
			fail("pier abutment is not sunk 2 into the beach")
		end
	end
	for x = Pr.platform.x0, Pr.platform.x1, -10 do
		for z = Pr.platform.z0, Pr.platform.z1, 12 do
			if IslandShape.height(x, z) > W - 8 then
				fail("pier platform at (%.0f, %.0f) is over water less than 8 deep", x, z)
			end
		end
	end
	if roadClear(Pr.rootX, Pr.z) < 20 then
		fail("the pier root is too close to a road")
	end
	-- turbines on the mesa top, 40 clear of the verges
	for _, t in Island.Turbines do
		local _, zone = IslandShape.sample(t[1], t[2])
		if zone ~= Zn.MesaTop or roadClear(t[1], t[2]) < 40 then
			fail("turbine at (%d, %d) is off the mesa top or within 40 of a verge", t[1], t[2])
		end
	end
	-- the Kestrel arch springs from the gorge walls
	local KA = Island.KestrelArch
	for i, rx in KA.ribX do
		for _, sz in KA.springZ[i] do
			local n = IslandShape.natural(KA.x + rx, sz)
			if math.abs(n - KA.springY) > 2.5 then
				fail("Kestrel arch springing at (%.0f, %.1f): gorge wall at %.1f, not %d", KA.x + rx, sz, n, KA.springY)
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- 9. Budgets: parts per 1024-stud circle and in all, and the generator's time
-- ---------------------------------------------------------------------------------------------
-- Road part rules (the roads builder's rules, Island.RoadBuild):
--   chord = clamp(sqrt(8 * sagitta * r), minChord, maxChord), and inside a vertical curve at most
--     fold * R (class fold), not under minVChord;
--   5 strips per segment (surface, 2 kerbs, 2 skirts): 1 part each on a straight, a rectangle plus
--     2 wedges (3 parts) on a curve;
--   a centre dash every 24;
--   a guard rail (posts every railPost, 1 beam and 1 CarBarrier per segment) on a side wherever the
--     ground 6 or 10 out is more than 4 under the road, on hairpin outsides, and on the outside of
--     a curve tighter than design^2 / 21.9 (plus a chevron board every 24 there);
--   viaducts: 1 girder and 2 parapets + 2 CarBarriers per segment, a pier (2 columns + cap) per 64;
--   crib walls as counted above; pads and plazas as listed; footbridges 5 parts (deck, 2 girders,
--     2 glass rails), 3 a bent (cap and 2 piles) and the hub mouth's bollards (bollards + 1 CarBarriers); causeway armour per 64 studs; 3 parts a
--     causeway lamp.
--
-- Calibration against the builders (tools/lib/island_cal.luau). The rules count fewer parts than
-- the builders make, by an amount that differs from road to road: the builder also puts joints at
-- structure, hairpin, warp and mouth stations, builds a graded curve's strips as two exact
-- triangles (4 wedges a strip, split across the road into up to RoadBuild.maxSplit such strips where
-- the triangles would fold by more than the class fold), and adds colliders and kerb returns the
-- rules leave out. So each
-- road's rule count is scaled to what the roads builder made of that road, and each other group to
-- what its builder made, in tools/measure_island.luau (a parts-only build of every island builder
-- on a mocked runtime; it fails whenever the real build no longer matches CAL.measured). A road
-- missing from CAL.road takes its class's scale. After moving roads or bridges in Config/Island the
-- scaled rules follow the new geometry. The budgets are held against the larger of the model and
-- the measured build; the check fails when the model leaves the measured total by more than
-- CAL.drift, or when the part total comes within CAL.margin of the cap (the model cannot see a
-- builder that makes more parts: run tools/measure_island.luau after changing one). A scale that no
-- longer fits the measured build within CAL.fit is a warning naming the scale that would.
local CAL = require("./lib/island_cal")
local partPts: { { number } } = {} -- x, z, parts (scaled)
local roadParts, roadRule, railStuds, tightStuds = 0, 0, 0, 0
-- rule counts per calibrated group (the scales in CAL are measured parts per rule count)
local ruleOf: { road: { [string]: number }, bridge: { [string]: number }, walls: number, pads: number, plazas: number, flares: number, armour: number } =
	{ road = {}, bridge = {}, walls = 0, pads = 0, plazas = 0, flares = 0, armour = 0 }
local RB = Island.RoadBuild
-- the roads builder's chord rule: the vertical radius its inner kerb edge sees (RoadPath.vCurveR)
local function vCurveR(p: RoadPath.Path, s: number): number
	return RoadPath.vCurveR(p, s, true)
end
local unscaled: { string } = {}
for _, p in paths do
	if p.kind == "paved" then
		local cls = Island.RoadClasses[p.class]
		local tight = cls.design * cls.design / G
		local scale: number? = CAL.road[p.id]
		if scale == nil then
			table.insert(unscaled, p.id)
			scale = CAL.class[p.class]
		end
		local f = scale or 1.6 -- a new class: above every measured scale
		local s = 0
		while s < p.length do
			local x, y, z, tx, tz, _, k = RoadPath.eval(p, s)
			local r = if k ~= 0 then 1 / math.abs(k) else math.huge
			local chord = math.clamp(math.sqrt(8 * RB.sagitta * r), RB.minChord, RB.maxChord)
			local Rv = vCurveR(p, s)
			if Rv < math.huge then
				chord = math.min(chord, math.max(RB.minVChord, cls.fold * Rv))
			end
			local tw = RoadPath.warpTwist(p, s)
			if tw > 1e-9 then
				chord = math.min(chord, math.max(RB.minVChord, cls.fold / tw))
			end
			chord = math.min(chord, p.length - s)
			local curved = r < math.huge
			local parts = 5 * (if curved then 3 else 1) + chord / 24
			local st = RoadPath.structureAt(p, s)
			local half = RoadPath.halfAt(p, s)
			if st ~= nil and st.lift then
				parts += 5 + 3 * chord / 64
				railStuds += 2 * chord
			else
				for _, side in { -1, 1 } do
					local rail = false
					for _, e in { p.verge, 10 } do
						local q = side * (half + e)
						if IslandShape.height(x - tz * q, z + tx * q) < y - 4 then
							rail = true
						end
					end
					for _, d in RB.railFalls do
						local q = side * (half + d[1])
						if IslandShape.height(x - tz * q, z + tx * q) < y - d[2] then
							rail = true
						end
					end
					-- outside of a curve: the side away from the centre (k > 0 turns left)
					local outside = k ~= 0 and ((k > 0 and side < 0) or (k < 0 and side > 0))
					if outside and (inHairpin(p, s) or r < tight) then
						rail = true
						tightStuds += chord
						parts += chord / 24
					end
					if rail then
						railStuds += chord
						parts += chord / RB.railPost + 2
					end
				end
			end
			table.insert(partPts, { x, z, parts * f })
			roadRule += parts
			ruleOf.road[p.id] = (ruleOf.road[p.id] or 0) + parts
			roadParts += parts * f
			s += chord
		end
	end
end
if #unscaled > 0 then
	warn("budget: no measured scale for %s (class scale used); measure the build and add them to CAL.road", table.concat(unscaled, ", "))
end
local function addPt(x: number, z: number, n: number)
	table.insert(partPts, { x, z, n })
end
-- the crib walls, scaled (their points join the road points)
local wallsTotal = 0
for _, q in wallPts do
	addPt(q[1], q[2], q[3] * CAL.walls)
	wallsTotal += q[3] * CAL.walls
	ruleOf.walls += q[3]
end
-- pads, gate plazas, footbridges, flares, armour, causeway lamps and signs (roads)
local padParts = 0
for _, pd in Island.Pads do
	local rule = math.ceil(2 * pd.hx / 64) * math.ceil(2 * pd.hz / 64) + 8 + 8 + 4 * 2 -- tiles, kerbs, bays, lamps
	ruleOf.pads += rule
	local n = rule * CAL.pads
	padParts += n
	addPt(pd.x, pd.z, n)
end
local GT = Island.Gates[1]
local plazaRule = math.ceil((GT.kerbX - GT.quayX) / 64) * math.ceil(2 * GT.halfZ / 64) * 2 + 40 + 8 * 2 + 16 + 40
ruleOf.plazas = 2 * plazaRule
local plazaOne = plazaRule * CAL.plazas
local plazaParts = 2 * plazaOne
for _, gt in Island.Gates do
	local xm = gt.sign * (gt.quayX + gt.kerbX) / 2
	for k = 0, 7 do -- spread along the plaza
		addPt(xm, -gt.halfZ + (k + 0.5) * gt.halfZ / 4, plazaOne / 8)
	end
end
local FB = Island.Footbridges
local footOne = 5 + 3 * FB.bents + 2 * FB.bollards + 1
local footParts = #FB.spans * footOne
for _, sp in FB.spans do
	addPt(sp[1] * (FB.xHub + FB.xGate) / 2, sp[2], footOne)
end
-- the car bridges (Roads carBridge): the deck and two kerb strips (counted with the segments, by
-- model name), then the edge lines, the centre dashes, two glass rails with steel caps, three
-- girders, and per pile bent a cap and three piles (the measured "other" group)
local CBR = Island.CarBridges
local cbDashes = 0
do
	local a = CBR.xHub + 4
	while a + 6 <= CBR.xGate - 2 do
		cbDashes += 1
		a += 14
	end
end
local cbSegOne, cbOtherOne = 3, 2 + cbDashes + 4 + 3 + CBR.bents * 4
local carBridgeParts = #CBR.spans * (cbSegOne + cbOtherOne)
for _, sp in CBR.spans do
	addPt(sp[1] * (CBR.xHub + CBR.xGate) / 2, sp[2], cbSegOne + cbOtherOne)
end
local flareParts = 0
for _, f in RoadPath.flares() do
	addPt(f.x, f.z, CAL.flare)
	flareParts += CAL.flare
	ruleOf.flares += 1
end
local armourParts = 0
for _, p in paths do
	for _, st in p.structures do
		if st.kind == "causeway" then
			local s = st.s0
			while s < st.s1 do
				local x, _, z = RoadPath.eval(p, math.min(st.s1, s + 32))
				addPt(x, z, CAL.armour)
				armourParts += CAL.armour
				ruleOf.armour += 1
				s += 64
			end
		end
	end
end
local lampParts = 3 * #Island.CausewayLamps
for _, l in Island.CausewayLamps do
	addPt(l[1], l[2], 3)
end
local signParts = CAL.signs
local roadsTotal = roadParts + wallsTotal + padParts + plazaParts + footParts + carBridgeParts + flareParts + armourParts + lampParts + signParts
-- bridges (bridges builder): per 200-stud deck section 112 parts (slab, barriers, strips, 4 truss
-- chords, verticals and diagonals every 20 per side, 10 floor beams, walkways, rails and posts every
-- 20, lane dashes, CarBarriers); suspenders and cable bands every suspenderStep per cable plane;
-- main cable segments every 40; towers 100 each; piers 2 each; anchorages 5 each; lamps 2 per 50
-- per side; approach slabs on the ground; the Kestrel arch 260. Each scaled by CAL.bridge and
-- spread along its deck for the circles.
local bridgeParts = 0
local function bridgeScale(id: string): number
	local f = CAL.bridge[id]
	if f == nil then
		warn("budget: no measured scale for bridge %s (the largest used)", id)
		f = math.max(CAL.bridge.windward, CAL.bridge.emberline)
	end
	return f
end
for _, b in Island.Bridges do
	local deck = 2 * b.anchorX
	local n = math.ceil(deck / b.sectionLength) * 112
	n += 2 * 2 * math.floor(deck / b.suspenderStep) -- suspenders + bands, 2 planes
	n += 2 * math.ceil((deck + 2 * (b.anchorX - b.towerX)) / 40) -- cable segments
	n += 2 * 100 + 2 * 2 + 2 * 5
	n += 2 * 2 * math.floor(deck / 50) -- lamp post + head, both sides
	n += 2 * math.ceil((b.halfLength - b.anchorX) / 64) * 5
	ruleOf.bridge[b.id] = n
	n *= bridgeScale(b.id)
	bridgeParts += n
	local cells = math.ceil(2 * b.halfLength / 64)
	for k = 0, cells - 1 do
		addPt(-b.halfLength + (k + 0.5) * 2 * b.halfLength / cells, b.axisZ, n / cells)
	end
end
do
	ruleOf.bridge.kestrel = 260
	local n = 260 * bridgeScale("kestrel")
	bridgeParts += n
	local KA = Island.KestrelArch
	addPt(KA.x, (KA.springZ[1][1] + KA.springZ[1][2]) / 2, n)
end
local landmarkParts = CAL.landmarks
local B = Island.Budget
local total = roadsTotal + bridgeParts + landmarkParts + B.dressingParts + CAL.silhouettes
-- the worst 1024-stud circle (every road, wall, pad, plaza and bridge part counted where it is; the
-- dressing and landmarks at their densest measured circles; the Persistent silhouettes everywhere)
-- (binned into 128-stud cells, each counted at its centre, like the measurement)
local CELL, RADIUS = 128, 1024
local binned: { [number]: { number } } = {}
local function cellKey(i: number, k: number): number
	return i * 1000 + k
end
for _, q in partPts do
	local i, k = math.floor(q[1] / CELL), math.floor(q[2] / CELL)
	local c = binned[cellKey(i, k)]
	if c == nil then
		binned[cellKey(i, k)] = { (i + 0.5) * CELL, (k + 0.5) * CELL, q[3] }
	else
		c[3] += q[3]
	end
end
local function circleSum(cx: number, cz: number): number
	local sum = 0
	for i = math.floor((cx - RADIUS) / CELL), math.floor((cx + RADIUS) / CELL) do
		for k = math.floor((cz - RADIUS) / CELL), math.floor((cz + RADIUS) / CELL) do
			local c = binned[cellKey(i, k)]
			if c ~= nil and (c[1] - cx) ^ 2 + (c[2] - cz) ^ 2 < RADIUS * RADIUS then
				sum += c[3]
			end
		end
	end
	return sum
end
local worst, wx, wz = 0, 0, 0
for cx = -7168, 7168, 128 do
	for cz = -7168, 7168, 128 do
		local sum = circleSum(cx, cz)
		if sum > worst then
			worst, wx, wz = sum, cx, cz
		end
	end
end
local circle = worst + CAL.dressingCircle + CAL.landmarkCircle + CAL.silhouettes
local M = CAL.measured
print(("parts: roads %.0f (segments %.0f from %.0f by the rules, walls %.0f, pads %.0f, plazas %.0f, footbridges %d, flares %.0f, armour %.0f, lamps %d, signs %d), bridges %.0f, landmarks %d, dressing %d, silhouettes %d = %.0f (cap %d; the measured build made %d)"):format(
	roadsTotal,
	roadParts,
	roadRule,
	wallsTotal,
	padParts,
	plazaParts,
	footParts,
	flareParts,
	armourParts,
	lampParts,
	signParts,
	bridgeParts,
	landmarkParts,
	B.dressingParts,
	CAL.silhouettes,
	total,
	B.parts,
	M.total
))
print(("guard rail %.0f studs (tight-curve and hairpin outsides %.0f); fast crests %d"):format(railStuds, tightStuds, fastCrests))
print(("worst 1024-stud circle: %.0f road, wall, pad and bridge parts at (%d, %d) + densest dressing %d + densest landmarks %d + Persistent %d = %.0f (cap %d; measured %d island parts at (%d, %d) + Persistent %d = %d)"):format(
	worst,
	wx,
	wz,
	CAL.dressingCircle,
	CAL.landmarkCircle,
	CAL.silhouettes,
	circle,
	B.partsPerCircle,
	M.circle,
	M.circleX,
	M.circleZ,
	CAL.silhouettes,
	M.circle + CAL.silhouettes
))
-- the gate circles (1024 round the spawn bays) also hold the hub: WorldHub's parts there, as measured.
-- The model can count fewer island parts there than the measured build: the larger is held to the cap.
for gi, gt in Island.Gates do
	local own = circleSum(gt.sign * gt.bayX, 0)
	local g = CAL.gates[gi]
	local island = own + g.dressing
	local held = math.max(island, M.gates[gi])
	local all = held + CAL.silhouettes + g.world
	print(("gate circle %s: island %.0f (roads, plaza and footbridges %.0f + dressing %d; measured %d) + Persistent %d + hub %d = %.0f (cap %d)"):format(
		gt.name,
		island,
		own,
		g.dressing,
		M.gates[gi],
		CAL.silhouettes,
		g.world,
		all,
		B.partsPerCircle
	))
	if all > B.partsPerCircle then
		fail("parts in the %s circle: %.0f > %d", gt.name, all, B.partsPerCircle)
	end
end
local heldTotal = math.max(total, M.total)
if heldTotal > B.parts then
	fail("part budget: %.0f > %d", heldTotal, B.parts)
elseif heldTotal > B.parts - CAL.margin then
	fail("part budget: %.0f is within %d of the cap %d (CAL.margin): make room before adding parts", heldTotal, CAL.margin, B.parts)
end
if math.abs(total - M.total) > CAL.drift * M.total then
	fail("budget: the model's %.0f parts are more than %.0f %% from the measured build's %d; run tools/measure_island.luau and update tools/lib/island_cal.luau", total, CAL.drift * 100, M.total)
end
if CAL.silhouettes > B.persistentParts then
	fail("Persistent parts %d > %d", CAL.silhouettes, B.persistentParts)
end
if CAL.dressingCircle > B.dressingPerCircle then
	fail("dressing in one 1024-stud circle: %d > %d", CAL.dressingCircle, B.dressingPerCircle)
end
local heldCircle = math.max(circle, M.circle + CAL.silhouettes)
if heldCircle > B.partsPerCircle then
	fail("parts per circle: %.0f > %d", heldCircle, B.partsPerCircle)
end

-- the scales against the measured build: measured parts per rule count, group by group
do
	local misfit: { string } = {}
	local function fit(name: string, scale: number, measured: number?, rule: number?)
		if measured == nil or rule == nil or rule <= 0 then
			table.insert(misfit, ("%s (no measured count)"):format(name))
			return
		end
		local f = measured / rule
		if VERBOSE then
			print(("  scale %-24s %.3f; measured %6d parts over %8.1f by the rules = %.3f"):format(name, scale, measured, rule, f))
		end
		if math.abs(scale - f) > CAL.fit * f then
			table.insert(misfit, ("%s %.3f (the build fits %.3f)"):format(name, scale, f))
		end
	end
	local classMeasured: { [string]: number } = {}
	local classRule: { [string]: number } = {}
	for _, p in paths do
		if p.kind == "paved" then
			local rule = ruleOf.road[p.id] or 0
			local m = M.roads[p.id]
			fit("road." .. p.id, CAL.road[p.id] or CAL.class[p.class] or 1.6, m, rule)
			classMeasured[p.class] = (classMeasured[p.class] or 0) + (m or 0)
			classRule[p.class] = (classRule[p.class] or 0) + rule
		end
	end
	for cls, scale in CAL.class do
		fit("class." .. cls, scale, classMeasured[cls], classRule[cls])
	end
	fit("walls", CAL.walls, M.by.walls, ruleOf.walls)
	fit("pads", CAL.pads, M.by.pads, ruleOf.pads)
	fit("plazas", CAL.plazas, M.by.plazas, ruleOf.plazas)
	fit("flare", CAL.flare, M.by.flares, ruleOf.flares)
	fit("armour", CAL.armour, M.by.armour, ruleOf.armour)
	for id, scale in CAL.bridge do
		fit("bridge." .. id, scale, M.bridges[id], ruleOf.bridge[id])
	end
	local otherParts = lampParts + #CBR.spans * cbOtherOne
	if M.by.footbridges ~= footParts or M.by.other ~= otherParts or M.roads.CarBridges ~= #CBR.spans * cbSegOne then
		table.insert(misfit, ("footbridges %d, causeway lamps and car bridges %d, car bridge decks %d by the rules, measured %s, %s and %s"):format(footParts, otherParts, #CBR.spans * cbSegOne, tostring(M.by.footbridges), tostring(M.by.other), tostring(M.roads.CarBridges)))
	end
	if #misfit > 0 then
		warn("budget: CAL scales off the measured build by more than %.0f %%: %s; refit them in tools/lib/island_cal.luau (luau --codegen tools/check_island.luau -a verbose lists the fits)", CAL.fit * 100, table.concat(misfit, ", "))
	end
end

-- generation time: whole 128-stud chunks exactly as the generator samples them (one piece query
-- per chunk, 33 x 33 columns with the slope border), on 48 land chunks on a fixed lattice plus the
-- worst (the Windward Ladder's windings on the north face, five road passes in one chunk); and the
-- island average on an offset 100-stud lattice.
-- The time budgets are for native code (the server runs IslandShape with --!native, the CLI with
-- --codegen). The plain interpreter runs the same code about 3.5 times slower (island average 14.1
-- against 4.1 us per column), so the check probes which one it runs under: a loop of buffer reads
-- and writes takes about 0.35 of the time of a loop of builtin string calls interpreted, and about
-- 0.11 native (the builtins cost the same either way). Interpreted, the budgets are scaled by
-- Budget.interpreterScale and the check says so.
local function nativeCode(): (boolean, number)
	local buf = buffer.create(4096 * 4)
	local function work(n: number): number
		local s = 0
		for _ = 1, n do
			for i = 0, 4095 do
				buffer.writef32(buf, i * 4, i * 0.5)
				s += buffer.readf32(buf, i * 4)
			end
		end
		return s
	end
	local function builtins(n: number): number
		local t = 0
		for _ = 1, n do
			t += #string.rep("a", 64)
		end
		return t
	end
	local function best(f: (number) -> number, n: number): number
		local b = math.huge
		for _ = 1, 7 do
			local t0 = os.clock()
			f(n)
			b = math.min(b, os.clock() - t0)
		end
		return b
	end
	local ratio = best(work, 50) / math.max(best(builtins, 100000), 1e-9)
	return ratio < 0.2, ratio
end
do
	local native, probe = nativeCode()
	local timeScale = if native then 1 else B.interpreterScale
	if native then
		print(("timing: native code (probe %.2f), native budgets"):format(probe))
	else
		print(("timing: the plain interpreter (probe %.2f; native code is about 0.11): budgets scaled by %.1f. Run luau --codegen for the native budgets"):format(probe, timeScale))
	end
	local function chunkMs(cx: number, cz: number): number
		local t0 = os.clock()
		local pieces = RoadPath.piecesIn(cx, cz, cx + 128, cz + 128, IslandShape.CUT_REACH + 40)
		for i = 0, 32 do
			for k = 0, 32 do
				IslandShape.sample(cx + 2 + 4 * i, cz + 2 + 4 * k, pieces)
			end
		end
		return (os.clock() - t0) * 1000
	end
	local ms, worstMs, n = 0, 0, 0
	for cx = -5120, 5120, 1280 do
		for cz = -5120, 5120, 1664 do
			local _, _, d = IslandShape.natural(cx + 64, cz + 64)
			if d > -100 then
				local t = chunkMs(cx, cz)
				ms += t
				n += 1
				worstMs = math.max(worstMs, t)
			end
		end
	end
	local crown = chunkMs(-3712, 3328)
	worstMs = math.max(worstMs, crown)
	local land = 0
	for x = -7400, 7400, 100 do
		for z = -7400, 7400, 100 do
			local _, _, d = IslandShape.natural(x, z)
			if d > -300 then
				land += 1
			end
		end
	end
	local landM = land * 0.01 -- M stud^2 (each sample is 100 x 100)
	local columns = landM * 1e6 / 16
	local pts = {}
	for x = -7363, 7400, 100 do
		for z = -7381, 7400, 100 do
			local _, _, d = IslandShape.natural(x, z)
			if d > -300 then
				table.insert(pts, { x, z })
			end
		end
	end
	local t1 = os.clock()
	for _, q in pts do
		IslandShape.sample(q[1], q[2])
	end
	local avg = (os.clock() - t1) / #pts * 1e6
	local chunkAvgUs = ms / n / (33 * 33) * 1000
	print(("height function: %d land chunks average %.1f ms (%.1f us per column), worst chunk %.1f ms (Ladder north face %.1f ms, %.2f ms per 33-column row); island average %.1f us per column; %.1f M stud^2 within 300 of land = %.2f M columns -> %.0f s of height evaluation here"):format(
		n,
		ms / n,
		chunkAvgUs,
		worstMs,
		crown,
		crown / 33,
		avg,
		landM,
		columns / 1e6,
		columns * math.max(avg, chunkAvgUs) / 1e6
	))
	if avg > B.heightMicros * timeScale then
		fail("height function %.1f us per column > %.0f", avg, B.heightMicros * timeScale)
	end
	if crown / 33 > B.sliceMs / 2 * timeScale then
		fail("one row of the worst chunk takes %.2f ms here, more than %.1f ms (half a %d ms slice%s)", crown / 33, B.sliceMs / 2 * timeScale, B.sliceMs, if native then "" else ", interpreter scale")
	end
end

print("")
print(("totals: paved %.0f, bridge decks %.0f (suspended %.0f), trail %.0f; viaducts %.0f, arches %.0f, causeways %.0f; hairpins %d"):format(
	totals.paved,
	totals.bridge,
	totals.suspension,
	totals.trail,
	totals.viaduct,
	totals.arch,
	totals.causeway,
	totals.hairpins
))
-- the roads fitted from control points keep the fit of VERSION 5: what the mountain roads' stricter
-- rules would find on them (a refit of those roads is its own change, with its own Studio look)
if #kept.ends > 0 then
	warn("VERSION 5 fits kept: ends shorter than Island.RoadEnds (%d): %s", #kept.ends, table.concat(kept.ends, "; "))
end
if #kept.kinks > 0 then
	warn("VERSION 5 fits kept: plan heading jumps over 0.002 rad (%d): %s", #kept.kinks, table.concat(kept.kinks, "; "))
end
if #kept.fill > 0 then
	warn("VERSION 5 fits kept: fill over 40 at a kerb over the designed ground, 40 studs or more (%d): %s", #kept.fill, table.concat(kept.fill, "; "))
end
for _, w in warnings do
	print("warning: " .. w)
end
if #failures > 0 then
	for _, f in failures do
		print("FAIL: " .. f)
	end
	print(("%d failures"):format(#failures))
	error("island check failed")
end
print("island check passed")
