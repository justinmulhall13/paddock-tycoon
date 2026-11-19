--!nocheck
-- Offline check of Decor.wrap's run layout (the lockups along a wall wrapped as one run, Circuit's
-- standWalls): Decor.runLayout on made-up runs, then every run wrap of the real Grand Prix circuit,
-- built with the real Circuit and Decor builders on the mocked Roblox runtime. From the repo root:
--
--   python3 tools/lib/islandbundle.py tools/test_wrap.luau && luau build/test_wrap.luau
--
-- (under a second). For every run it checks, from the built parts:
--   * every piece of the run works out the same layout (each draws its share of one list);
--   * no two lockups overlap, and none leaves the run;
--   * at every joint whose faces read as one surface the two pieces put the same run position in
--     the same place (within 0.05 stud), so a lockup across it draws as one;
--   * no lockup comes within CLEAR of a joint whose faces do not read as one surface (measured
--     here from the parts: a turn of more than 10 degrees, or an end standing more than 0.05 in
--     front of the other face), on either face, each in its own frame, and every such joint is one
--     the builder passed to Decor.wrap;
--   * on runs longer than 3 pitches, no gap between lockup centres (or from a run end to the
--     nearest centre) exceeds 1.6 times the pitch (0.8 times at the ends).
-- Errors (exit status 1) when any check fails.
if __req == nil then
	print("usage (repo root): python3 tools/lib/islandbundle.py tools/test_wrap.luau && luau build/test_wrap.luau")
	error("tools/test_wrap.luau runs bundled (it loads the real builders on the mocked runtime)", 0)
end
local Decor = REQ("src/server/Build/Decor")
local CircuitBuild = REQ("src/server/Build/Circuit")

local CLEAR = 0.25 -- least clearance to a joint stretch (Decor keeps 0.3; pixel snapping moves 0.05)
local GAP_MAX = 1.6
local TURN = math.cos(math.rad(10))
local PROUD = 0.05

local failures, checks = 0, 0
local function check(cond: any, fmt: string, ...: any)
	checks += 1
	if not cond then
		failures += 1
		print("FAIL " .. fmt:format(...))
	end
end

-- ---------------------------------------------------------------------------------------------
-- Decor.runLayout on made-up runs
-- ---------------------------------------------------------------------------------------------
local function layoutOk(name: string, L: number, lw: number, every: number, joints: { { number } }?, gap: number): { number }
	local at = Decor.runLayout(L, lw, every, joints, gap)
	local n = math.floor(L / every)
	local pitch = if n >= 1 then L / n else L
	check(#at <= math.max(n, 1), "%s: %d lockups, more than the %d of the even layout", name, #at, math.max(n, 1))
	for i, x in at do
		check(x >= -1e-9 and x + lw <= L + 1e-9, "%s: lockup %d at %.3f leaves the run (0..%.3f)", name, i, x, L)
		if i > 1 then
			-- never overlapping: Decor keeps a quarter of the even gap between two lockups
			check(x - at[i - 1] >= lw + 0.25 * math.max(0, pitch - lw) - 1e-9, "%s: lockups %d and %d %.3f apart (width %.3f)", name, i - 1, i, x - at[i - 1], lw)
		end
		for _, j in joints or {} do
			check(x + lw <= j[1] - gap + 1e-9 or x >= j[2] + gap - 1e-9, "%s: lockup %d (%.3f..%.3f) within %.2f of joint %.3f..%.3f", name, i, x, x + lw, gap, j[1], j[2])
		end
		local near = math.huge
		for k = 1, n do
			near = math.min(near, math.abs(x - ((k - 0.5) * pitch - lw / 2)))
		end
		check(n == 0 or near <= pitch / 2 + 1e-9, "%s: lockup %d moved %.3f, over half the pitch", name, i, near)
	end
	return at
end

do
	-- no joints: the even layout
	local at = layoutOk("even", 100, 7, 11, nil, 0.3)
	check(#at == 9, "even: %d lockups, want 9", #at)
	-- a joint under the third lockup: it moves the shorter way, the others stay
	local pitch = 100 / 9
	local x3 = 2.5 * pitch - 3.5
	at = layoutOk("one joint", 100, 7, 11, { { x3 + 5, x3 + 5.3 } }, 0.3)
	check(#at == 9, "one joint: %d lockups, want 9", #at)
	check(math.abs(at[3] - (x3 + 5.3 + 0.3)) < 1e-6 or math.abs(at[3] + 7 - (x3 + 5 - 0.3)) < 1e-6, "one joint: lockup 3 at %.3f", at[3])
	check(math.abs(at[3] - x3) < 2.5, "one joint: lockup 3 moved %.3f, the longer way", math.abs(at[3] - x3))
	-- the R1 case: a non-flush joint at every 7.46-stud chord, 7.12-wide lockups at 11.18: no spot
	-- between two joints holds one, so the curve's lockups are left out, never stacked
	local js = {}
	for k = 1, 19 do
		table.insert(js, { k * 7.46 - 0.15, k * 7.46 + 0.15 })
	end
	at = layoutOk("dense joints", 146.5, 7.12, 11.18, js, 0.3)
	check(#at == 0, "dense joints: %d lockups placed between joints too close for one", #at)
	-- a straight stretch between two curves: lockups only on the straight, none stacked
	js = {}
	for k = 1, 8 do
		table.insert(js, { k * 7.46 - 0.15, k * 7.46 + 0.15 })
		table.insert(js, { 86.83 + (k - 1) * 7.46 - 0.15, 86.83 + (k - 1) * 7.46 + 0.15 })
	end
	at = layoutOk("curve-straight-curve", 146.5, 7.12, 11.18, js, 0.3)
	check(#at >= 1 and #at <= 3, "curve-straight-curve: %d lockups on the 27-stud straight", #at)
	-- fuzz: random joint sets keep every rule
	local rng = Random.new(11)
	for t = 1, 400 do
		local L = 20 + rng:NextNumber() * 400
		local lw = 3 + rng:NextNumber() * 8
		local every = lw + 1 + rng:NextNumber() * 8
		local joints = {}
		for _ = 1, rng:NextInteger(0, 12) do
			local a = rng:NextNumber() * L
			table.insert(joints, { a, a + rng:NextNumber() * 0.4 })
		end
		layoutOk("fuzz " .. t, L, lw, every, joints, 0.3)
	end
end

-- ---------------------------------------------------------------------------------------------
-- every run wrap of the built circuit
-- ---------------------------------------------------------------------------------------------
Decor.runLog = {}
local t0 = os.clock()
task.spawn(function()
	CircuitBuild.build(workspace)
end)
runFrames(100000)
check(#Sched.errors == 0, "%d task errors in the circuit build", #Sched.errors)
local log = Decor.runLog
Decor.runLog = nil
print(("circuit built in %.2f s: %d run-wrapped pieces"):format(os.clock() - t0, #log))
check(#log > 0, "no run wraps recorded")

type Rec = { part: any, face: any, run: any, lw: number, every: number, at: { number } }
local runs: { [string]: { Rec } } = {}
local order: { string } = {}
for _, r in log do
	local key = ("%.6f"):format(r.run.length)
	if not runs[key] then
		runs[key] = {}
		table.insert(order, key)
	end
	table.insert(runs[key], r)
end

-- the face of a record's piece: canvas right (world), outward normal, left edge centre, width
local function faceOf(r: Rec): (Vector3, Vector3, Vector3, number)
	local right, up, w = Decor.faceAxes(r.part, r.face)
	local n = right:Cross(up)
	local cf, s = r.part.CFrame, r.part.Size
	local half = if r.face == Enum.NormalId.Left or r.face == Enum.NormalId.Right then s.X / 2 else s.Z / 2
	local centre = cf.Position + n * half
	return right, n, centre - right * (w / 2), w
end
-- world point of run position s on a record's face line
local function worldAt(r: Rec, s: number): Vector3
	local right, _, left = faceOf(r)
	return left + right * (s - r.run.from)
end

local totalLockups, totalJoints = 0, 0
for _, key in order do
	local recs = runs[key]
	table.sort(recs, function(a, b)
		return a.run.from < b.run.from
	end)
	local first = recs[1]
	local L, lw, at = first.run.length, first.lw, first.at
	local name = ("run %s (%.1f studs, %d pieces)"):format(first.part.Name .. "@" .. ("%.0f,%.0f"):format(first.part.Position.X, first.part.Position.Z), L, #recs)
	-- one layout
	for _, r in recs do
		local same = #r.at == #at and math.abs(r.lw - lw) < 1e-9
		if same then
			for i, x in r.at do
				same = same and math.abs(x - at[i]) < 1e-9
			end
		end
		check(same, "%s: the piece at run %.2f lays out different lockups", name, r.run.from)
	end
	-- no overlap, on the run
	for i, x in at do
		check(x >= -1e-6 and x + lw <= L + 1e-6, "%s: lockup %d at %.2f leaves the run", name, i, x)
		if i > 1 then
			check(x - at[i - 1] >= lw + 0.1, "%s: lockups %d and %d overlap (%.2f apart, width %.2f)", name, i - 1, i, x - at[i - 1], lw)
		end
	end
	-- joints, measured from the parts
	local listed = first.run.joints or {}
	local nonFlush = 0
	for i = 2, #recs do
		local a, b = recs[i - 1], recs[i]
		local rA, na, leftA, wa = faceOf(a)
		local rB, nb, leftB = faceOf(b)
		local lo, hi = b.run.from, a.run.from + wa
		if lo < hi - 1e-6 then
			-- each piece's end at the joint against the other's face plane
			local aEnd, bStart = worldAt(a, hi), worldAt(b, lo)
			local proudA = (aEnd - worldAt(b, hi)):Dot(nb)
			local proudB = (bStart - worldAt(a, lo)):Dot(na)
			local turn = na:Dot(nb)
			if turn >= TURN and proudA <= PROUD and proudB <= PROUD then
				-- flush: a lockup may cross, so both pieces must draw it in the same place
				local sMid = (lo + hi) / 2
				local d = (worldAt(a, sMid) - worldAt(b, sMid)).Magnitude
				check(d <= 0.05, "%s: at the flush joint at run %.2f the pieces put the run %.3f apart", name, sMid, d)
			else
				nonFlush += 1
				local found = nil
				for _, j in listed do
					if j[1] <= lo + 1e-6 and j[2] >= hi - 1e-6 then
						found = j
					end
				end
				check(found ~= nil, "%s: the joint at run %.2f..%.2f (turn %.1f deg, proud %.3f / %.3f) was not passed to Decor.wrap", name, lo, hi, math.deg(math.acos(math.min(1, turn))), proudA, proudB)
				-- the clearance on each face, in that face's own frame (round a corner the two
				-- frames differ): on the earlier face the joint runs from where the later face
				-- starts (projected onto it) to its end, on the later face from its start to where
				-- the earlier one ends; a lockup stays CLEAR off the joint on both faces, and off
				-- the canvas beyond it
				local uA0 = (bStart - leftA):Dot(rA)
				local uB1 = (aEnd - leftB):Dot(rB)
				local function clear(x: number): (boolean, number, number)
					local ua, ub = x - a.run.from, x - b.run.from
					local before = ua + lw <= uA0 - CLEAR and ub + lw <= -CLEAR
					local after = ub >= uB1 + CLEAR and ua >= wa + CLEAR
					return before or after, ua, ub
				end
				-- the stretch the builder passed holds on both faces wherever a lockup lands:
				-- lockups at its very edges (0.3 off, Decor's clearance) clear the joint too
				if found then
					for _, x in { found[1] - 0.3 - lw, found[2] + 0.3 } do
						local ok, ua, ub = clear(x)
						check(ok, "%s: a lockup 0.3 off the joint stretch %.2f..%.2f passed for run %.2f..%.2f still reaches the joint (on the earlier face %.2f..%.2f against %.2f, on the later %.2f..%.2f against %.2f)", name, found[1], found[2], lo, hi, ua, ua + lw, uA0, ub, ub + lw, uB1)
					end
				end
				for k, x in at do
					local ok, ua, ub = clear(x)
					check(
						ok,
						"%s: lockup %d within %.2f of the joint at run %.2f..%.2f (on the earlier face %.2f..%.2f against %.2f..%.2f, on the later %.2f..%.2f against 0..%.2f)",
						name,
						k,
						CLEAR,
						lo,
						hi,
						ua,
						ua + lw,
						uA0,
						wa,
						ub,
						ub + lw,
						uB1
					)
				end
			end
		end
	end
	totalJoints += nonFlush
	-- gaps
	local n = math.floor(L / first.every)
	local pitch = if n >= 1 then L / n else L
	local worst = 0
	if n > 3 then
		local prev = 0
		for i, x in at do
			local c = x + lw / 2
			local g = if i == 1 then 2 * c else c - prev
			worst = math.max(worst, g / pitch)
			prev = c
		end
		worst = math.max(worst, if #at > 0 then 2 * (L - prev) / pitch else math.huge)
		check(worst <= GAP_MAX, "%s: a gap of %.2f pitches between lockups (most %.1f)", name, worst, GAP_MAX)
	end
	totalLockups += #at
	print(("%s: %d lockups (even layout %d), pitch %.2f, width %.2f, %d joints not flush, widest gap %.2f pitches"):format(name, #at, n, pitch, lw, nonFlush, worst))
end
print(("%d runs, %d lockups, %d joints kept clear"):format(#order, totalLockups, totalJoints))

if failures > 0 then
	error(("%d of %d checks failed"):format(failures, checks), 0)
end
print(("test_wrap: all %d checks passed"):format(checks))
