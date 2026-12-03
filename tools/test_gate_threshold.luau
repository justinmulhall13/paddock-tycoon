--!nocheck
-- Offline check of the way out of every paddock: the plot's gate onto the promenade road, under
-- the mock runtime. Run from the repo root:
--   python3 tools/lib/islandbundle.py tools/test_gate_threshold.luau && luau build/test_gate_threshold.luau
-- Builds the shared world (Build/WorldHub: the promenade paving, the door aprons, the road) and,
-- on every plot, the plot's layers (Build/Base, Build/Facility, Build/YardLights,
-- Build/Trackside, Build/TrackLayers) at every track tier and HQ stage, every land level, with the
-- rusty gate and with the Owner Door. Then it walks the surface a wheel cast meets (Default parts
-- that collide and take queries, as DriveController casts) along lines through the gate, from
-- inside the throat (past the gate spots' noses) out to the promenade road's centre line, at
-- several offsets across the 28-wide opening, and fails on
--   * a step over TrackEdge.MAX_STEP (0.06; driving out or in, a step is a step),
--   * a slope over TrackEdge.MAX_SLOPE_DEG over any 1-stud run,
--   * a missing surface, or anything a car collides with (Default or CarBarrier) within 3 studs
--     over the surface in the opening.
-- It also walks lines across the throat along the fence (over the gate sill's last 8 and its side
-- wings, 30 either side of the door): a step over MAX_STEP between two surfaces a wheel rolls on
-- (a post, the fence, the pool or anything standing over the paving's height breaks the line), or
-- a missing surface, fails (2026-12-02: the sill's sides stood 0.11 to 0.29 over the yard).
-- On the old geometry (driveway top 0.08 stopping 1 short of the fence, paving top 0.3 at the
-- fence, the door apron 0.1 proud of the paving) it fails with steps of 0.22 and 0.1.
local Builder = REQ("src/server/Build/Builder")
local layers = {}
Builder.register = function(list)
	for _, l in list do
		table.insert(layers, l)
	end
end
REQ("src/server/Build/TrackLayers")
REQ("src/server/Build/Trackside")
REQ("src/server/Build/YardLights")
REQ("src/server/Build/Base")
REQ("src/server/Build/Facility")
local WorldHub = REQ("src/server/Build/WorldHub")
local TrackEdge = REQ("src/server/Build/TrackEdge")
local Teams = REQ("src/shared/Config/Teams")
local Catalog = REQ("src/shared/Config/Catalog")
local Land = REQ("src/shared/Config/Land")
local World = REQ("src/shared/Config/World")
local S = REQ("tools/lib/surface")

local MAX_STEP = TrackEdge.MAX_STEP
local MAX_SLOPE = math.rad(TrackEdge.MAX_SLOPE_DEG)
local DOOR_X = World.DOOR_LOCAL_X
local HALF_Z = World.PLOT_SIZE_Z / 2
local ROAD_Z = World.PaddockRoad.z
local LINES = { -12, -8, -4, 0, 4, 8, 12 } -- offsets across the 28-wide opening
local Z_IN = -236 -- plot-local: inside the throat, just past the gate spots' noses (z -224, 19 long)
local Z_OUT = -HALF_Z - (World.ROW_EDGE - ROAD_Z) -- the promenade road's centre line
local DS = 0.05
local SILL_Z0, SILL_Z1, ACROSS = -242.5, -249.5, 30 -- the lines across the throat by the fence
local GROUND_TOP = World.PaddockRoad.y + 0.05 -- nothing a wheel rolls on there stands higher
local CLEAR_H = 3

local failures = 0
local function fail(fmt, ...)
	failures += 1
	if failures <= 60 then
		print("FAIL  " .. string.format(fmt, ...))
	end
end

-- What a plot owns at a track tier and HQ stage (as tools/test_trackside_pads), plus land and door.
local function ownedFor(tier, stage)
	local memo = {}
	local function top(id)
		local hit = memo[id]
		if hit then
			return hit[1], hit[2]
		end
		memo[id] = { 99, 99 }
		local it = Catalog.ById[id]
		local t, s = it.effects.trackTier or 0, it.effects.facilityStage or 0
		for _, r in it.requires do
			local rt, rs = top(r)
			t, s = math.max(t, rt), math.max(s, rs)
		end
		memo[id] = { t, s }
		return t, s
	end
	local need = 0
	for _, it in Catalog.Items do
		if it.effects.trackTier == tier then
			local _, s = top(it.id)
			need = math.max(need, s)
		end
	end
	need = math.max(need, stage)
	local owned = {}
	for _, it in Catalog.Items do
		local t, s = top(it.id)
		if t <= tier and s <= need then
			owned[it.id] = true
		end
	end
	return owned
end

-- the shared world, once
local okHub, hubErr = pcall(function()
	WorldHub.build()
end)
assert(okHub, "WorldHub.build: " .. tostring(hubErr))
local hubRecs = S.collect(workspace:FindFirstChild("World"), function(d)
	local p = d.Position
	return math.abs(p.Z) > World.PROMENADE_INNER - 20 and math.abs(p.Z) < World.ROW_EDGE + 20
end)

local function plotOrigin(i)
	local ps = World.Plots[i]
	return CFrame.new(ps.x, World.GROUND_Y, ps.z) * CFrame.Angles(0, math.rad(ps.yaw), 0)
end

-- One configuration on one plot: build its layers, walk the lines through the gate.
local checked, worst = 0, { step = 0 }
local function check(plotIndex, owned, label)
	local origin = plotOrigin(plotIndex)
	local plot = { index = plotIndex, model = Instance.new("Model"), origin = origin, team = Teams.List[plotIndex] }
	local ctx = Builder.makeCtx(plot, owned, 0)
	local m = Instance.new("Model")
	for _, l in layers do
		if l.signature(ctx) then
			local lm = Instance.new("Model")
			lm.Name = l.name
			l.build(ctx, lm)
			lm.Parent = m
		end
	end
	local gate = origin:PointToWorldSpace(Vector3.new(DOOR_X, 0, -HALF_Z))
	local near = {}
	for _, list in { S.collect(m), hubRecs } do
		for _, r in list do
			if r.x1 > gate.X - 50 and r.x0 < gate.X + 50 and r.z1 > gate.Z - 50 and r.z0 < gate.Z + 50 then
				table.insert(near, r)
			end
		end
	end
	local idx = S.index(near)
	local label2 = ("plot %d %s t%d s%d L%d %s"):format(plotIndex, label, ctx.tier, ctx.derived.facilityStage, ctx.derived.land, if owned.f_door then "owner door" else "rusty gate")
	for _, off in LINES do
		local n = math.floor((Z_IN - Z_OUT) / DS + 0.5)
		local prev = nil
		local ys = {}
		local bad = false
		for i = 0, n do
			local lz = Z_IN - i * DS
			local w = origin:PointToWorldSpace(Vector3.new(DOOR_X + off, 0, lz))
			local ceil = (prev or 0.3) + 0.6
			local y, rec, inside = S.surface(idx, w.X, w.Z, ceil)
			if inside and (y == nil or inside > y) then
				fail("%s: line %+d at local z %.2f: a %.2f face (%s) to %.3f from %.3f", label2, off, lz, inside - (prev or 0), "wall", inside, prev or 0)
				bad = true
				break
			end
			if y == nil then
				fail("%s: line %+d at local z %.2f: no surface under the wheel", label2, off, lz)
				bad = true
				break
			end
			ys[i] = y
			if prev then
				local step = math.abs(y - prev)
				if step > worst.step then
					worst = { step = step, at = ("%s line %+d z %.2f (%s)"):format(label2, off, lz, rec.name) }
				end
				if step > MAX_STEP then
					fail("%s: line %+d at local z %.2f: a %.3f step from %.3f to %.3f onto %s", label2, off, lz, step, prev, y, rec.name)
					bad = true
					break
				end
			end
			-- nothing to drive into over the surface
			for _, hit in S.column(idx, w.X, w.Z, y + 0.1, y + CLEAR_H, function(r)
				return r.collide and (r.group == "Default" or r.group == "CarBarrier")
			end) do
				if hit.lo > y + 0.1 or hit.hi > y + CLEAR_H then
					fail("%s: line %+d at local z %.2f: %s stands %.2f over the surface", label2, off, lz, hit.rec.name, hit.lo - y)
					bad = true
					break
				end
			end
			if bad then
				break
			end
			prev = y
		end
		if not bad then
			local k = math.floor(1 / DS + 0.5)
			for i = k, n do
				if ys[i] and ys[i - k] and math.atan(math.abs(ys[i] - ys[i - k]) / (k * DS)) > MAX_SLOPE then
					fail("%s: line %+d at local z %.2f: slope %.1f degrees", label2, off, Z_IN - i * DS, math.deg(math.atan(math.abs(ys[i] - ys[i - k]) / (k * DS))))
					break
				end
			end
		end
	end
	-- across the throat along the fence: lines every 0.5 from local z SILL_Z0 out to SILL_Z1 (over the
	-- gate sill's last 8 and its side wings), from DOOR_X - ACROSS to DOOR_X + ACROSS. A post, the
	-- fence or anything else to drive into breaks a line (a wheel cannot roll on there); between two
	-- breaks every step counts, so a car running along the fence or cutting in from the yard never
	-- meets the sill's sides.
	local lz = SILL_Z0
	while lz >= SILL_Z1 - 1e-6 do
		local prev = nil
		local n = math.floor(2 * ACROSS / DS + 0.5)
		for i = 0, n do
			local lx = DOOR_X - ACROSS + i * DS
			local w = origin:PointToWorldSpace(Vector3.new(lx, 0, lz))
			local ceil = (prev or 0.3) + 0.6
			local y, rec, inside = S.surface(idx, w.X, w.Z, ceil)
			-- a top over GROUND_TOP stands on something other than the yard, a driveway or the sill (a
			-- gate post's foot, the reflecting pool's coping and water): a thing to drive into
			local blocked = (inside ~= nil and (y == nil or inside > y)) or (y ~= nil and y - origin.Y > GROUND_TOP)
			if not blocked and y ~= nil then
				blocked = #S.column(idx, w.X, w.Z, y + 0.1, y + CLEAR_H, function(r)
					return r.collide and (r.group == "Default" or r.group == "CarBarrier")
				end) > 0
			end
			if blocked then
				prev = nil
			elseif y == nil then
				fail("%s: across at local z %.2f, x %.2f: no surface under the wheel", label2, lz, lx)
				break
			else
				if prev then
					local step = math.abs(y - prev)
					if step > worst.step then
						worst = { step = step, at = ("%s across z %.2f x %.2f (%s)"):format(label2, lz, lx, rec.name) }
					end
					if step > MAX_STEP then
						fail("%s: across at local z %.2f, x %.2f: a %.3f step from %.3f to %.3f onto %s", label2, lz, lx, step, prev, y, rec.name)
						break
					end
				end
				prev = y
			end
		end
		lz -= 0.5
	end
	checked += 1
	m:Destroy()
end

local function withDoor(owned, door)
	local o = table.clone(owned)
	o.f_door = if door then true else nil
	return o
end

-- every tier and stage, both door states, on a north and a south plot
for _, plotIndex in { 1, 4 } do
	for tier = 0, 4 do
		local seen = {}
		for wantStage = 0, 6 do
			local owned = ownedFor(tier, wantStage)
			local ctx = Builder.makeCtx({ index = plotIndex, model = Instance.new("Model"), origin = plotOrigin(plotIndex), team = Teams.List[1] }, owned, 0)
			local key = ctx.tier .. ":" .. ctx.derived.facilityStage
			if not seen[key] then
				seen[key] = true
				for _, door in { false, true } do
					check(plotIndex, withDoor(owned, door), "tier/stage")
				end
			end
		end
	end
	-- every land level on the starter track
	for level = 0, Land.MAX_LEVEL do
		local owned = ownedFor(0, 0)
		for _, t in Land.Tiers do
			if t.id and t.level <= level then
				owned[t.id] = true
			end
		end
		for _, door in { false, true } do
			check(plotIndex, withDoor(owned, door), "land")
		end
	end
end
-- every plot's gate against its own door apron on the shared promenade
for plotIndex = 1, World.PLOT_COUNT do
	for _, door in { false, true } do
		check(plotIndex, withDoor(ownedFor(0, 0), door), "plot")
		check(plotIndex, withDoor(ownedFor(4, 6), door), "plot")
	end
end

print(("gate threshold: %d plot builds, %d lines each; largest step %.3f at %s"):format(checked, #LINES, worst.step, worst.at or "-"))
if failures > 0 then
	print(("%d failure(s)"):format(failures))
	os.exit(1)
end
print("gate threshold passed")
