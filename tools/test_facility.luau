--!nocheck
-- Offline audit of the HQ builders (Build/Facility) under the mock runtime. Run from the repo root:
--   python3 tools/lib/islandbundle.py tools/test_facility.luau && luau build/test_facility.luau
-- For every facility stage 0..6 (owning every item that stage allows) it builds every Facility
-- layer on one plot at the origin and checks:
--   * collision: every part a player can touch collides, unless its name is on the walk-through
--     list (lights, screens' faces, treads over the stair ramps, rugs, leaves, signs on walls...)
--   * stairs: every StairRamp is at least 7.8 wide and at most 30 degrees; over every ramp and
--     landing there are at least 10 studs of clear headroom to anything that collides and 9 to
--     anything visible (hits within 0.6 of the walking line are the stair's own treads and rails)
--   * floors: every upper storey has its reception desk, desks with monitors and chairs, carpet and
--     rugs, plants, sofas, a trophy cabinet, framed photos, a whiteboard, a water cooler, windows,
--     warm lights and an IndoorVolume; the ground-floor hall its desks, plants, photos, cooler
--   * helipad: the HelicopterSpot exists (invisible, nothing collides with it, ClearRadius 17), the
--     circle 34 across is solid underfoot and clear of anything that collides up to 14 over it,
--     and its steps start at the stair bulkhead's door
--   * z-fighting: no two visible axis-aligned faces share a plane and overlap facing the same way
--     (unless a third part's opposite face covers the overlap)
-- Exits non-zero on any failure.
local Builder = REQ("src/server/Build/Builder")
local layers = {}
Builder.register = function(list)
	for _, l in list do
		table.insert(layers, l)
	end
end
REQ("src/server/Build/Facility")
local Teams = REQ("src/shared/Config/Teams")
local Catalog = REQ("src/shared/Config/Catalog")

local failures = 0
local function fail(fmt, ...)
	failures += 1
	if failures <= 80 then
		print("FAIL  " .. string.format(fmt, ...))
	end
end

-- Walk-through parts: decoration a player may pass through (or that sits flat on a wall/floor).
local WALK_THROUGH = {}
for _, n in
	{
		"Tread", "Riser", "Soffit", "Poster", "Banner", "CeilingLight", "CeilingPanel", "StairLight", "PendantCord", "PendantShade",
		"PendantBulb", "LampShade", "DeskLampBase", "DeskLampArm", "DeskLampHead", "Rug", "RugBorder", "EntranceMat",
		"Leaves", "Books", "PhotoFrame", "Photo", "Whiteboard", "BoardFrame", "MarkerTray", "MonitorGlow", "Keyboard",
		"Screen", "RigGlow", "Neon", "ReceptionGlow", "ReceptionSign", "CabinetLight", "PaperCups", "Tap", "PartsCrate",
		"Spanner", "Trainers", "IndoorVolume", "HelicopterSpot", "PadLight", "LED", "BayLine", "BayName", "DrawerLine",
		"Hanger", "LiftArm", "LiftPin", "Tarp", "ToolBoard", "Lens", "DrawerHandle", "DrawerSeam", "KioskGlow", "KioskMat",
		"PaperBall", "StickyNote",
	}
do
	WALK_THROUGH[n] = true
end

local function ownedFor(stage, without)
	local byId = {}
	for _, it in Catalog.Items do
		byId[it.id] = it
	end
	local memo = {}
	local function need(id)
		if memo[id] ~= nil then
			return memo[id]
		end
		memo[id] = 99
		local it = byId[id]
		local s = (it.effects and it.effects.facilityStage) or 0
		for _, r in it.requires do
			s = math.max(s, need(r))
		end
		if without and without[id] then
			s = 99
		end
		memo[id] = s
		return s
	end
	local owned = {}
	for _, it in Catalog.Items do
		if need(it.id) <= stage then
			owned[it.id] = true
		end
	end
	return owned
end

-- ── geometry helpers ──
local function corners(p)
	local h = p.Size * 0.5
	local out = {}
	for _, sx in { -1, 1 } do
		for _, sy in { -1, 1 } do
			for _, sz in { -1, 1 } do
				table.insert(out, p.CFrame:PointToWorldSpace(Vector3.new(sx * h.X, sy * h.Y, sz * h.Z)))
			end
		end
	end
	return out
end
local function aabb(p)
	local lo = Vector3.new(math.huge, math.huge, math.huge)
	local hi = Vector3.new(-math.huge, -math.huge, -math.huge)
	for _, c in corners(p) do
		lo = Vector3.new(math.min(lo.X, c.X), math.min(lo.Y, c.Y), math.min(lo.Z, c.Z))
		hi = Vector3.new(math.max(hi.X, c.X), math.max(hi.Y, c.Y), math.max(hi.Z, c.Z))
	end
	return lo, hi
end
local function contains(p, w)
	local l = p.CFrame:PointToObjectSpace(w)
	local hx, hy, hz = p.Size.X / 2, p.Size.Y / 2, p.Size.Z / 2
	if math.abs(l.X) > hx + 1e-6 or math.abs(l.Y) > hy + 1e-6 or math.abs(l.Z) > hz + 1e-6 then
		return false
	end
	if p.ClassName == "WedgePart" then
		-- the slope rises from the bottom at -Z to the top at +Z
		return (l.Y + hy) / (2 * hy) <= (l.Z + hz) / (2 * hz) + 1e-6
	end
	if p.Shape == Enum.PartType.Cylinder then
		local r = math.min(hy, hz)
		return l.Y * l.Y + l.Z * l.Z <= r * r + 1e-6
	end
	if p.Shape == Enum.PartType.Ball then
		local r = math.min(hx, hy, hz)
		return l.X * l.X + l.Y * l.Y + l.Z * l.Z <= r * r + 1e-6
	end
	return true
end

-- one built plot: every part with its AABB and its layer
local function build(stage, owned)
	local plot = { index = 1, model = Instance.new("Model"), origin = CFrame.new(), team = Teams.List[1] }
	local ctx = Builder.makeCtx(plot, owned, 0)
	assert(ctx.derived.facilityStage == stage, "stage " .. stage .. " built as " .. ctx.derived.facilityStage)
	local parts = {}
	local models = {}
	for _, l in layers do
		if l.signature(ctx) then
			local m = Instance.new("Model")
			l.build(ctx, m)
			models[l.name] = m
			for _, d in m:GetDescendants() do
				if d:IsA("BasePart") then
					local lo, hi = aabb(d)
					table.insert(parts, { p = d, layer = l.name, lo = lo, hi = hi })
				end
			end
		end
	end
	return parts, models, ctx
end

local function column(parts, x, z, y0, y1, pred)
	local out = {}
	for _, e in parts do
		if e.lo.X <= x and e.hi.X >= x and e.lo.Z <= z and e.hi.Z >= z and e.hi.Y >= y0 and e.lo.Y <= y1 and pred(e.p) then
			table.insert(out, e.p)
		end
	end
	return out
end
-- the lowest point over (x, y, z) up to y + range inside one of `cands`, or nil
local function firstHit(cands, x, y, z, range)
	if #cands == 0 then
		return nil
	end
	for k = 0, math.floor(range / 0.1) do
		local yy = y + k * 0.1
		for _, p in cands do
			if contains(p, Vector3.new(x, yy, z)) then
				return yy, p
			end
		end
	end
	return nil
end

-- ── checks ──
local function checkCollision(tag, parts)
	local bad = {}
	for _, e in parts do
		local p = e.p
		if not p.CanCollide and not WALK_THROUGH[p.Name] then
			bad[e.layer .. ":" .. p.Name] = (bad[e.layer .. ":" .. p.Name] or 0) + 1
		end
	end
	for k, n in bad do
		fail("%s: %d part(s) %s do not collide and are not walk-through decoration", tag, n, k)
	end
end

local stairStats = { ramps = 0, minHead = math.huge, maxPitch = 0, minWidth = math.huge }
local function checkStairs(tag, parts)
	local solid = function(p)
		return p.CanCollide and p.Name ~= "StairRamp" and p.Name ~= "IndoorVolume"
	end
	for _, e in parts do
		local p = e.p
		if p.Name == "StairRamp" or p.Name == "Landing" or p.Name == "PadLanding" then
			local cf, sz = p.CFrame, p.Size
			local up = cf.UpVector
			local pitch = math.deg(math.acos(math.clamp(math.abs(up.Y), 0, 1)))
			if p.Name == "StairRamp" then
				if pitch > 1 then
					stairStats.ramps += 1
					stairStats.maxPitch = math.max(stairStats.maxPitch, pitch)
					stairStats.minWidth = math.min(stairStats.minWidth, sz.X)
					if pitch > 30.01 then
						fail("%s: %s ramp at %s is %.1f degrees", tag, e.layer, tostring(cf.Position), pitch)
					end
					if sz.X < 7.8 then
						fail("%s: %s ramp at %s is %.1f wide", tag, e.layer, tostring(cf.Position), sz.X)
					end
				end
			end
			-- sample the top face: three lines along it, every 0.75
			local n = math.max(1, math.floor(sz.Z / 0.75))
			for _, u in { -(sz.X / 2 - 1), 0, sz.X / 2 - 1 } do
				for k = 0, n do
					local v = -sz.Z / 2 + 0.2 + (sz.Z - 0.4) * k / n
					local w = cf:PointToWorldSpace(Vector3.new(u, sz.Y / 2, v))
					local cands = column(parts, w.X, w.Z, w.Y + 0.6, w.Y + 16, solid)
					local hy, hp = firstHit(cands, w.X, w.Y + 0.6, w.Z, 15.4)
					local head = if hy then hy - w.Y else math.huge
					stairStats.minHead = math.min(stairStats.minHead, head)
					if head < 10 then
						fail("%s: %.2f headroom over %s %s at (%.1f, %.1f, %.1f): %s", tag, head, e.layer, p.Name, w.X, w.Y, w.Z, hp.Name)
					end
					local vis = column(parts, w.X, w.Z, w.Y + 0.6, w.Y + 9, function(q)
						return q.Transparency < 1 and not q.CanCollide and q.Name ~= "Tread" and q.Name ~= "Riser" and q.Name ~= "IndoorVolume" and q.Name ~= "HelicopterSpot"
					end)
					local vy, vp = firstHit(vis, w.X, w.Y + 0.6, w.Z, 8.4)
					if vy then
						fail("%s: %.2f clear to %s over %s %s at (%.1f, %.1f, %.1f)", tag, vy - w.Y, vp.Name, e.layer, p.Name, w.X, w.Y, w.Z)
					end
				end
			end
		end
	end
end

local FLOOR_NEEDS = {
	"ReceptionDesk", "Desk", "Monitor", "ChairSeat", "Carpet", "Rug", "Leaves", "Sofa", "CabinetBack", "PhotoFrame",
	"Whiteboard", "WaterCooler", "IndoorVolume", "Partition",
}
local HALL_NEEDS = { "Desk", "Monitor", "Leaves", "Sofa", "PhotoFrame", "Whiteboard", "WaterCooler", "IndoorVolume" }
local function checkFloors(tag, parts, stage, glassy)
	local n = math.clamp(stage - 2, 0, 3)
	local function inside(e, y0, y1)
		local c = e.p.Position
		return e.layer == "HQ" and c.Y >= y0 and c.Y <= y1 and math.abs(c.X) < 70 and c.Z > -228 and c.Z < -170
	end
	local function audit(name, y0, y1, needs)
		local have, warm = {}, 0
		for _, e in parts do
			if inside(e, y0, y1) then
				have[e.p.Name] = true
				for _, ch in e.p:GetChildren() do
					if (ch:IsA("PointLight") or ch:IsA("SurfaceLight")) and ch.Color.R > ch.Color.B then
						warm += 1
					end
				end
			end
		end
		for _, k in needs do
			if not have[k] then
				fail("%s: %s has no %s", tag, name, k)
			end
		end
		if not (have.RibbonWindow or have.Curtain or name == "hall") then
			fail("%s: %s has no windows", tag, name)
		end
		if glassy and name ~= "hall" and not have.Curtain then
			fail("%s: %s should be glass", tag, name)
		end
		if warm < 6 then
			fail("%s: %s has %d warm lights", tag, name, warm)
		end
	end
	if stage >= 2 then
		audit("hall", 0, 12.8, HALL_NEEDS)
	end
	for f = 1, n do
		local y0 = 16 + (f - 1) * 12
		audit("floor " .. f, y0 + 0.8, y0 + 11.6, FLOOR_NEEDS)
	end
end

local function checkHelipad(tag, parts, models)
	local m = models.Helipad
	if not m then
		return
	end
	local spot = m:FindFirstChild("HelicopterSpot")
	if not spot then
		fail("%s: no HelicopterSpot", tag)
		return
	end
	if spot.CanCollide or spot.CanQuery or spot.CanTouch or spot.Transparency < 1 then
		fail("%s: HelicopterSpot must be invisible and inert", tag)
	end
	local R = spot:GetAttribute("ClearRadius")
	if R ~= 17 then
		fail("%s: HelicopterSpot ClearRadius is %s", tag, tostring(R))
		return
	end
	local c = spot.Position
	local surf = c.Y - 0.1 -- the spot's centre sits 0.1 over the deck's top
	-- solid underfoot: every point of the circle has a collidable top within 0.1 of the surface
	local holes = 0
	for gx = -R, R, 1 do
		for gz = -R, R, 1 do
			if gx * gx + gz * gz <= R * R then
				local x, z = c.X + gx, c.Z + gz
				local cands = column(parts, x, z, surf - 1, surf + 0.2, function(p)
					return p.CanCollide
				end)
				local ok = false
				for k = 0, 8 do
					for _, p in cands do
						if contains(p, Vector3.new(x, surf - 0.02 - k * 0.05, z)) then
							ok = true
							break
						end
					end
					if ok then
						break
					end
				end
				if not ok then
					holes += 1
				end
			end
		end
	end
	if holes > 0 then
		fail("%s: %d points of the helipad circle have no deck under them", tag, holes)
	end
	-- clear: nothing collides inside the cylinder R wide from 0.1 over the surface to 14 over it
	for _, e in parts do
		local p = e.p
		if p.CanCollide and e.hi.Y > surf + 0.1 and e.lo.Y < surf + 14 then
			-- closest point of the part's AABB to the centre in plan
			local qx = math.clamp(c.X, e.lo.X, e.hi.X)
			local qz = math.clamp(c.Z, e.lo.Z, e.hi.Z)
			if (qx - c.X) ^ 2 + (qz - c.Z) ^ 2 < R * R then
				-- refine: sample the part's own volume over the circle
				local hit = false
				for _, w in corners(p) do
					if (w.X - c.X) ^ 2 + (w.Z - c.Z) ^ 2 < R * R and w.Y > surf + 0.1 then
						hit = true
					end
				end
				if hit or contains(p, Vector3.new(qx, math.max(surf + 0.2, e.lo.Y + 0.01), qz)) then
					fail("%s: %s %s stands in the helipad's clear circle", tag, e.layer, p.Name)
				end
			end
		end
	end
	-- steps from the bulkhead door
	local ramp
	for _, d in m:GetDescendants() do
		if d.Name == "StairRamp" and math.abs(d.CFrame.UpVector.Y) < 0.999 then
			ramp = d
		end
	end
	if not ramp then
		fail("%s: the helipad has no steps", tag)
	else
		local foot = ramp.CFrame:PointToWorldSpace(Vector3.new(0, ramp.Size.Y / 2, -ramp.Size.Z / 2))
		local doorZ = -210.15
		if math.abs(foot.Z - doorZ) > 1 or foot.X < 52 or foot.X > 60 then
			fail("%s: the helipad's steps start at %s, not at the bulkhead door", tag, tostring(foot))
		end
		-- the doorway itself is open
		for _, e in parts do
			if e.p.CanCollide and e.p.Name ~= "StairRamp" and e.layer == "HQ" and e.hi.X > 52.6 and e.lo.X < 59.4 and e.hi.Z > -210.6 and e.lo.Z < -209.9 and e.hi.Y > foot.Y + 0.7 and e.lo.Y < foot.Y + 8 then
				fail("%s: %s blocks the bulkhead door", tag, e.p.Name)
			end
		end
	end
end

-- z-fighting: visible axis-aligned faces sharing a plane, facing the same way and overlapping
local function checkZFight(tag, parts, only)
	local faces = {} -- key axis|sign|plane -> list
	local function axisAligned(cf)
		local r = cf.RightVector
		local u = cf.UpVector
		local function unit(v)
			local ax, ay, az = math.abs(v.X), math.abs(v.Y), math.abs(v.Z)
			return math.abs(math.max(ax, ay, az) - 1) < 1e-4
		end
		return unit(r) and unit(u)
	end
	local list = {}
	for _, e in parts do
		local p = e.p
		if only[e.layer] and p.ClassName == "Part" and (p.Shape == nil or p.Shape == Enum.PartType.Block) and axisAligned(p.CFrame) then
			table.insert(list, e)
			local lo, hi = e.lo, e.hi
			local vis = p.Transparency < 1
			for axis = 1, 3 do
				for _, sign in { -1, 1 } do
					local plane = if axis == 1 then (if sign > 0 then hi.X else lo.X) elseif axis == 2 then (if sign > 0 then hi.Y else lo.Y) else (if sign > 0 then hi.Z else lo.Z)
					local key = axis .. "|" .. string.format("%.2f", plane)
					faces[key] = faces[key] or {}
					table.insert(faces[key], { e = e, sign = sign, vis = vis })
				end
			end
		end
	end
	local function rect(e, axis)
		if axis == 1 then
			return e.lo.Y, e.hi.Y, e.lo.Z, e.hi.Z
		elseif axis == 2 then
			return e.lo.X, e.hi.X, e.lo.Z, e.hi.Z
		end
		return e.lo.X, e.hi.X, e.lo.Y, e.hi.Y
	end
	local function plane(key)
		return tonumber(string.sub(key, 3))
	end
	-- a coarse grid of every part's AABB, for the buried test
	local grid = {}
	local CELL = 8
	for _, e in parts do
		for gx = math.floor(e.lo.X / CELL), math.floor(e.hi.X / CELL) do
			for gz = math.floor(e.lo.Z / CELL), math.floor(e.hi.Z / CELL) do
				local k = gx .. "," .. gz
				grid[k] = grid[k] or {}
				table.insert(grid[k], e)
			end
		end
	end
	local function near(w)
		local out = {}
		for _, e in grid[math.floor(w.X / CELL) .. "," .. math.floor(w.Z / CELL)] or {} do
			if e.lo.X <= w.X and e.hi.X >= w.X and e.lo.Y <= w.Y and e.hi.Y >= w.Y and e.lo.Z <= w.Z and e.hi.Z >= w.Z then
				table.insert(out, e)
			end
		end
		return out
	end
	local count = 0
	for key, fl in faces do
		local axis = tonumber(string.sub(key, 1, 1))
		for i = 1, #fl do
			local a = fl[i]
			if a.vis then
				for j = i + 1, #fl do
					local b = fl[j]
					if b.vis and a.sign == b.sign and a.e ~= b.e then
						local a0, a1, a2, a3 = rect(a.e, axis)
						local b0, b1, b2, b3 = rect(b.e, axis)
						local u0, u1 = math.max(a0, b0), math.min(a1, b1)
						local v0, v1 = math.max(a2, b2), math.min(a3, b3)
						if u1 - u0 > 0.02 and v1 - v0 > 0.02 then
							-- hidden? every sample of the overlap is pressed against an opposite face, or
							-- buried in another visible part, or on the ground
							local covered = true
							for _, fu in { 0.1, 0.5, 0.9 } do
								for _, fv in { 0.1, 0.5, 0.9 } do
									local u, v = u0 + (u1 - u0) * fu, v0 + (v1 - v0) * fv
									local hid = axis == 2 and a.sign < 0 and plane(key) <= 0.05
									if not hid then
										for _, c in fl do
											if c.sign ~= a.sign then
												local c0, c1, c2, c3 = rect(c.e, axis)
												if c0 <= u and c1 >= u and c2 <= v and c3 >= v then
													hid = true
													break
												end
											end
										end
									end
									if not hid then
										local pl = plane(key) + a.sign * 0.02
										local w = if axis == 1 then Vector3.new(pl, u, v) elseif axis == 2 then Vector3.new(u, pl, v) else Vector3.new(u, v, pl)
										for _, o in near(w) do
											if o ~= a.e and o ~= b.e and o.p.Transparency < 0.5 and contains(o.p, w) then
												hid = true
												break
											end
										end
									end
									if not hid then
										covered = false
									end
								end
							end
							if not covered then
								count += 1
								if count <= 25 then
									fail("%s: z-fight %s %s / %s %s on plane %s (%.2f x %.2f)", tag, a.e.layer, a.e.p.Name, b.e.layer, b.e.p.Name, key, u1 - u0, v1 - v0)
								end
							end
						end
					end
				end
			end
		end
	end
	if count > 25 then
		fail("%s: %d z-fighting face pairs in all", tag, count)
	end
end

local MINE = { HQ = true, Helipad = true }
local runs = {}
for stage = 0, 6 do
	table.insert(runs, { stage = stage, owned = ownedFor(stage), tag = "stage " .. stage })
end
table.insert(runs, { stage = 3, owned = ownedFor(3, { f_glass = true }), tag = "stage 3 without the glass" })
for _, r in runs do
	local parts, models, ctx = build(r.stage, r.owned)
	local hq = 0
	for _, e in parts do
		if e.layer == "HQ" then
			hq += 1
		end
	end
	print(string.format("%-26s %5d parts (HQ %d)", r.tag, #parts, hq))
	checkCollision(r.tag, parts)
	checkStairs(r.tag, parts)
	checkFloors(r.tag, parts, r.stage, r.owned.f_glass == true)
	checkHelipad(r.tag, parts, models)
	checkZFight(r.tag, parts, MINE)
	local _ = ctx
end
print(string.format("stairs: %d ramps, min headroom %.2f, max pitch %.1f, min width %.2f", stairStats.ramps, stairStats.minHead, stairStats.maxPitch, stairStats.minWidth))
if failures > 0 then
	error(failures .. " failure(s)")
end
print("test_facility: all checks passed")
