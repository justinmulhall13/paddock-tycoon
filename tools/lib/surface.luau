--!nocheck
-- Offline surface sampler for the mocked Roblox runtime (tools/lib/rbxmock.luau): what a wheel
-- cast straight down meets among built parts. Used by tools/test_gate_threshold.luau and
-- tools/measure_island.luau (step checks along the roads).
--
--   local S = REQ("tools/lib/surface")
--   local idx = S.index(S.collect(model, filter))
--   local y, rec = S.surface(idx, x, z, ceil)   -- highest top at or under ceil (Default parts that
--                                               -- collide and take queries, like DriveController's
--                                               -- wheel casts), or nil
--   local list = S.column(idx, x, z, ya, yb, pred) -- every record whose vertical line through
--                                               -- (x, z) overlaps [ya, yb], with lo/hi
-- Blocks, wedges, cylinders and balls are exact; anything else counts as its oriented box.
local S = {}
local CELL = 8
-- Grown by this across (local X and Z, not the top): set it (1e-4 does) to close the seams where
-- two parts share a face exactly, which a cast meets only on a set of measure zero (the two right
-- wedges of one triangle meet on such a face).
S.EPS = 0

local CYL = Enum.PartType.Cylinder
local BALL = Enum.PartType.Ball

-- A record per BasePart (world frame).
function S.collect(root, filter)
	local out = {}
	local list = if root:IsA("BasePart") then { root } else root:GetDescendants()
	for _, d in list do
		if d:IsA("BasePart") and (filter == nil or filter(d)) then
			local cf = d.CFrame
			local _, _, _, r00, r01, r02, r10, r11, r12, r20, r21, r22 = cf:GetComponents()
			local p = cf.Position
			local sz = d.Size
			local rec = {
				part = d,
				name = d.Name,
				cls = d.ClassName,
				shape = if d.ClassName == "Part" then d.Shape else nil,
				group = d.CollisionGroup or "Default",
				collide = d.CanCollide,
				query = d.CanQuery,
				px = p.X,
				py = p.Y,
				pz = p.Z,
				-- rotation rows: world = R * local
				r = { r00, r01, r02, r10, r11, r12, r20, r21, r22 },
				hx = sz.X / 2,
				hy = sz.Y / 2,
				hz = sz.Z / 2,
			}
			local ex = math.abs(r00) * rec.hx + math.abs(r01) * rec.hy + math.abs(r02) * rec.hz
			local ey = math.abs(r10) * rec.hx + math.abs(r11) * rec.hy + math.abs(r12) * rec.hz
			local ez = math.abs(r20) * rec.hx + math.abs(r21) * rec.hy + math.abs(r22) * rec.hz
			rec.x0, rec.x1 = p.X - ex, p.X + ex
			rec.y0, rec.y1 = p.Y - ey, p.Y + ey
			rec.z0, rec.z1 = p.Z - ez, p.Z + ez
			table.insert(out, rec)
		end
	end
	return out
end

local function key(i, k)
	return (i + 65536) * 131072 + (k + 65536)
end

function S.index(recs, idx)
	idx = idx or { grid = {}, huge = {}, n = 0 }
	for _, rec in recs do
		idx.n += 1
		if (rec.x1 - rec.x0) * (rec.z1 - rec.z0) > 1e6 then
			table.insert(idx.huge, rec)
		else
			for i = math.floor(rec.x0 / CELL), math.floor(rec.x1 / CELL) do
				for k = math.floor(rec.z0 / CELL), math.floor(rec.z1 / CELL) do
					local kk = key(i, k)
					local l = idx.grid[kk]
					if l == nil then
						l = {}
						idx.grid[kk] = l
					end
					table.insert(l, rec)
				end
			end
		end
	end
	return idx
end

-- The vertical line at (x, z) through a record: its [lo, hi] in world y, or nil.
function S.interval(rec, x: number, z: number): (number?, number?)
	local e = S.EPS
	if x < rec.x0 - e or x > rec.x1 + e or z < rec.z0 - e or z > rec.z1 + e then
		return nil, nil
	end
	local r = rec.r
	-- local origin of the world point (x, 0, z) and local direction of world +Y (R transposed)
	local dx, dy, dz = x - rec.px, -rec.py, z - rec.pz
	local ox = r[1] * dx + r[4] * dy + r[7] * dz
	local oy = r[2] * dx + r[5] * dy + r[8] * dz
	local oz = r[3] * dx + r[6] * dy + r[9] * dz
	local vx, vy, vz = r[4], r[5], r[6]
	local hx, hy, hz = rec.hx + S.EPS, rec.hy, rec.hz + S.EPS
	if rec.shape == BALL then
		local rr = math.min(hx, hy, hz)
		local b = ox * vx + oy * vy + oz * vz
		local c = ox * ox + oy * oy + oz * oz - rr * rr
		local disc = b * b - c
		if disc < 0 then
			return nil, nil
		end
		local sq = math.sqrt(disc)
		return -b - sq, -b + sq
	end
	local tlo, thi = -math.huge, math.huge
	local function slab(o, v, h)
		if math.abs(v) < 1e-9 then
			return o >= -h and o <= h
		end
		local a, b = (-h - o) / v, (h - o) / v
		if a > b then
			a, b = b, a
		end
		if a > tlo then
			tlo = a
		end
		if b < thi then
			thi = b
		end
		return tlo <= thi
	end
	if not slab(ox, vx, hx) then
		return nil, nil
	end
	if rec.shape == CYL then
		local rr = math.min(hy, hz)
		local A = vy * vy + vz * vz
		local B = oy * vy + oz * vz
		local C = oy * oy + oz * oz - rr * rr
		if A < 1e-12 then
			if C > 0 then
				return nil, nil
			end
		else
			local disc = B * B - A * C
			if disc < 0 then
				return nil, nil
			end
			local sq = math.sqrt(disc)
			local a, b = (-B - sq) / A, (-B + sq) / A
			if a > tlo then
				tlo = a
			end
			if b < thi then
				thi = b
			end
		end
		if tlo > thi then
			return nil, nil
		end
		return tlo, thi
	end
	if not slab(oy, vy, hy) or not slab(oz, vz, hz) then
		return nil, nil
	end
	if rec.cls == "WedgePart" then
		-- inside where y*hz - z*hy <= 0 (the slope runs from the bottom front to the top back)
		local nO = oy * hz - oz * hy
		local nV = vy * hz - vz * hy
		if math.abs(nV) < 1e-12 then
			if nO > 0 then
				return nil, nil
			end
		elseif nV > 0 then
			local t = -nO / nV
			if t < thi then
				thi = t
			end
		else
			local t = -nO / nV
			if t > tlo then
				tlo = t
			end
		end
		if tlo > thi then
			return nil, nil
		end
	end
	return tlo, thi
end

local function candidates(idx, x, z)
	return idx.grid[key(math.floor(x / CELL), math.floor(z / CELL))]
end

-- A Default part a wheel cast meets: it collides and takes queries.
function S.drivable(rec): boolean
	return rec.collide and rec.query and rec.group == "Default"
end

-- The top a cast from `ceil` straight down meets first (Roblox skips parts the cast starts inside),
-- among records passing pred (default S.drivable). Also returns the record and, when the cast
-- starts inside a part, that part's top (a wall at least ceil high).
function S.surface(idx, x: number, z: number, ceil: number, pred): (number?, any, number?)
	pred = pred or S.drivable
	local best, brec, inside = -math.huge, nil, nil
	local function test(rec)
		if rec.y0 <= ceil and pred(rec) then
			local lo, hi = S.interval(rec, x, z)
			if lo then
				if hi <= ceil + 1e-6 then
					if hi > best then
						best, brec = hi, rec
					end
				elseif lo < ceil then
					inside = math.max(inside or -math.huge, hi)
				end
			end
		end
	end
	local l = candidates(idx, x, z)
	if l then
		for _, rec in l do
			test(rec)
		end
	end
	for _, rec in idx.huge do
		test(rec)
	end
	if brec == nil then
		return nil, nil, inside
	end
	return best, brec, inside
end

-- Every record (passing pred) whose line through (x, z) overlaps [ya, yb].
function S.column(idx, x: number, z: number, ya: number, yb: number, pred)
	local out = {}
	local function test(rec)
		if rec.y1 >= ya and rec.y0 <= yb and (pred == nil or pred(rec)) then
			local lo, hi = S.interval(rec, x, z)
			if lo and hi > ya and lo < yb then
				table.insert(out, { rec = rec, lo = lo, hi = hi })
			end
		end
	end
	local l = candidates(idx, x, z)
	if l then
		for _, rec in l do
			test(rec)
		end
	end
	for _, rec in idx.huge do
		test(rec)
	end
	return out
end

return S
