-- Exact coplanar-face scan (z-fighting finder) for blocks, wedges and cylinder caps under
-- _G.zsRoot (default workspace._BodyReview). Faces are bucketed by plane (normal + offset, same
-- facing direction); within a bucket every pair's polygons are intersected in 2D and pairs that
-- share more than 0.003 stud² and differ in colour or material are reported (_G.zsAll = true
-- reports identical-looking pairs too). Unlike zscan.luau this handles WedgeParts exactly,
-- so the triangle lofts in Shared/Vehicle/BodyKit don't flag their shared edges.
-- Returns "<n> pairs" plus one line per pair kind with the overlap area and a sample position.
local root = _G.zsRoot or workspace:FindFirstChild("_BodyReview")
local MIN_AREA = 0.003
local CAP = _G.zsCap or 4000 -- skip planes with more faces than this (pairs are AABB-prefiltered)

local function key(n: Vector3, d: number): string
	local function r(x: number, k: number): number
		return math.floor(x * k + 0.5)
	end
	return r(n.X, 200) .. "," .. r(n.Y, 200) .. "," .. r(n.Z, 200) .. "," .. r(d, 40)
end

type Face = { part: BasePart, n: Vector3, pts: { Vector3 } }

local faces: { [string]: { Face } } = {}
local function add(part: BasePart, n: Vector3, pts: { Vector3 })
	local d = n:Dot(pts[1])
	local k = key(n, d)
	local b = faces[k]
	if not b then
		b = {}
		faces[k] = b
	end
	table.insert(b, { part = part, n = n, pts = pts })
end

local function scanPart(p: BasePart)
	if p.Transparency >= 0.99 then
		return
	end
	local cf, s = p.CFrame, p.Size
	local hx, hy, hz = s.X / 2, s.Y / 2, s.Z / 2
	local function w(x: number, y: number, z: number): Vector3
		return cf:PointToWorldSpace(Vector3.new(x, y, z))
	end
	if p:IsA("WedgePart") then
		-- vertices: bottom rectangle at y = -hy, top edge at y = +hy, z = +hz (slope faces -Z, up)
		add(p, cf.RightVector, { w(hx, -hy, -hz), w(hx, -hy, hz), w(hx, hy, hz) })
		add(p, -cf.RightVector, { w(-hx, -hy, -hz), w(-hx, -hy, hz), w(-hx, hy, hz) })
		add(p, -cf.UpVector, { w(-hx, -hy, -hz), w(hx, -hy, -hz), w(hx, -hy, hz), w(-hx, -hy, hz) })
		add(p, cf.LookVector * -1, { w(-hx, -hy, hz), w(hx, -hy, hz), w(hx, hy, hz), w(-hx, hy, hz) })
		local slopeN = cf:VectorToWorldSpace(Vector3.new(0, s.Z, -s.Y).Unit)
		add(p, slopeN, { w(-hx, -hy, -hz), w(hx, -hy, -hz), w(hx, hy, hz), w(-hx, hy, hz) })
	elseif p:IsA("Part") and p.Shape == Enum.PartType.Block then
		local axes = { { cf.RightVector, hx, Vector3.yAxis, Vector3.zAxis }, { cf.UpVector, hy, Vector3.xAxis, Vector3.zAxis }, { cf.LookVector * -1, hz, Vector3.xAxis, Vector3.yAxis } }
		for i, a in axes do
			for _, sg in { 1, -1 } do
				local n = a[1] * sg
				local local0 = if i == 1 then Vector3.new(sg * hx, 0, 0) elseif i == 2 then Vector3.new(0, sg * hy, 0) else Vector3.new(0, 0, sg * hz)
				local u = a[3] * Vector3.new(hx, hy, hz)
				local v = a[4] * Vector3.new(hx, hy, hz)
				add(p, n, { cf:PointToWorldSpace(local0 - u - v), cf:PointToWorldSpace(local0 + u - v), cf:PointToWorldSpace(local0 + u + v), cf:PointToWorldSpace(local0 - u + v) })
			end
		end
	elseif p:IsA("Part") and p.Shape == Enum.PartType.Cylinder then
		local r = math.min(hy, hz)
		for _, sg in { 1, -1 } do
			local pts = {}
			for i = 0, 11 do
				local a = i / 12 * math.pi * 2
				table.insert(pts, w(sg * hx, math.sin(a) * r, math.cos(a) * r))
			end
			add(p, cf.RightVector * sg, pts)
		end
	end
end

-- 2D convex clip (Sutherland-Hodgman) and polygon area
local function area(poly: { Vector2 }): number
	local a = 0
	for i = 1, #poly do
		local p, q = poly[i], poly[i % #poly + 1]
		a += p.X * q.Y - q.X * p.Y
	end
	return math.abs(a) / 2
end
local function ccw(poly: { Vector2 }): { Vector2 }
	local a = 0
	for i = 1, #poly do
		local p, q = poly[i], poly[i % #poly + 1]
		a += p.X * q.Y - q.X * p.Y
	end
	if a < 0 then
		local r = {}
		for i = #poly, 1, -1 do
			table.insert(r, poly[i])
		end
		return r
	end
	return poly
end
local function clip(subject: { Vector2 }, clipper: { Vector2 }): { Vector2 }
	local out = subject
	for i = 1, #clipper do
		local a, b = clipper[i], clipper[i % #clipper + 1]
		local input = out
		out = {}
		if #input == 0 then
			break
		end
		local function inside(p: Vector2): boolean
			return (b.X - a.X) * (p.Y - a.Y) - (b.Y - a.Y) * (p.X - a.X) >= -1e-6
		end
		local function cross(p: Vector2, q: Vector2): Vector2
			local r = q - p
			local e = b - a
			local den = r.X * e.Y - r.Y * e.X
			if math.abs(den) < 1e-9 then
				return p
			end
			local t = ((a.X - p.X) * e.Y - (a.Y - p.Y) * e.X) / den
			return p + r * t
		end
		local prev = input[#input]
		for _, cur in input do
			if inside(cur) then
				if not inside(prev) then
					table.insert(out, cross(prev, cur))
				end
				table.insert(out, cur)
			elseif inside(prev) then
				table.insert(out, cross(prev, cur))
			end
			prev = cur
		end
	end
	return out
end

for _, d in root:GetDescendants() do
	if d:IsA("BasePart") then
		scanPart(d)
	end
end

-- Occlusion: a pair only counts where a point just in front of the shared face is not inside
-- some other opaque block (a face buried in the ground or a wall can't be seen). _G.zsHidden =
-- true reports buried pairs too. Blocks are bucketed in a coarse grid by their bounding sphere.
local CELL = 16
local grid: { [Vector3]: { BasePart } } = {}
for _, d in root:GetDescendants() do
	if d:IsA("Part") and d.Shape == Enum.PartType.Block and d.Transparency < 0.3 then
		local r = d.Size.Magnitude / 2
		local lo = (d.Position - Vector3.one * r) / CELL
		local hi = (d.Position + Vector3.one * r) / CELL
		for x = math.floor(lo.X), math.floor(hi.X) do
			for y = math.floor(lo.Y), math.floor(hi.Y) do
				for z = math.floor(lo.Z), math.floor(hi.Z) do
					local k = Vector3.new(x, y, z)
					local c = grid[k]
					if not c then
						c = {}
						grid[k] = c
					end
					table.insert(c, d)
				end
			end
		end
	end
end
local function buried(p: Vector3, a: BasePart, b: BasePart): boolean
	local c = grid[Vector3.new(math.floor(p.X / CELL), math.floor(p.Y / CELL), math.floor(p.Z / CELL))]
	if not c then
		return false
	end
	for _, q in c do
		if q ~= a and q ~= b then
			local l = q.CFrame:PointToObjectSpace(p)
			local h = q.Size / 2
			if math.abs(l.X) < h.X and math.abs(l.Y) < h.Y and math.abs(l.Z) < h.Z then
				return true
			end
		end
	end
	return false
end

local agg, sample, details = {}, {}, {}
local skipped = 0
local hiddenPairs = 0
-- world-space AABB per face, so the pair loop can skip faces that cannot overlap
local function bounds(f: Face): (Vector3, Vector3)
	local lo, hi = f.pts[1], f.pts[1]
	for _, p in f.pts do
		lo, hi = lo:Min(p), hi:Max(p)
	end
	return lo - Vector3.one * 0.01, hi + Vector3.one * 0.01
end
for _, b in faces do
	if #b > CAP then
		skipped += 1
	elseif #b > 1 then
		local lo, hi = {}, {}
		for i, f in b do
			lo[i], hi[i] = bounds(f)
		end
		for i = 1, #b do
			for j = i + 1, #b do
				local la, ha, lb, hb = lo[i], hi[i], lo[j], hi[j]
				if la.X > hb.X or lb.X > ha.X or la.Y > hb.Y or lb.Y > ha.Y or la.Z > hb.Z or lb.Z > ha.Z then
					continue
				end
				local A, B = b[i], b[j]
				-- identical colour and material can't flicker: only report faces that look different
				local same = A.part.Color == B.part.Color and A.part.Material == B.part.Material and A.part.Transparency == B.part.Transparency and A.part.Reflectance == B.part.Reflectance
				if A.part ~= B.part and (not same or _G.zsAll) then
					local n = A.n
					local u = (if math.abs(n.Y) < 0.9 then Vector3.yAxis else Vector3.xAxis):Cross(n).Unit
					local v = n:Cross(u)
					local function proj(pts: { Vector3 }): { Vector2 }
						local o = {}
						for _, p in pts do
							table.insert(o, Vector2.new(p:Dot(u), p:Dot(v)))
						end
						return ccw(o)
					end
					local inter = clip(proj(A.pts), proj(B.pts))
					local a = if #inter >= 3 then area(inter) else 0
					if a > MIN_AREA and not _G.zsHidden then
						-- sample the centroid and points 70% of the way to each corner, 0.03 in front of the face
						local cx, cy = 0, 0
						for _, q in inter do
							cx += q.X
							cy += q.Y
						end
						local cen = Vector2.new(cx / #inter, cy / #inter)
						local dOff = n:Dot(A.pts[1])
						local function at(q: Vector2): Vector3
							return u * q.X + v * q.Y + n * (dOff + 0.03)
						end
						local seen = not buried(at(cen), A.part, B.part)
						for _, q in inter do
							if seen then
								break
							end
							seen = not buried(at(cen:Lerp(q, 0.7)), A.part, B.part)
						end
						if not seen then
							hiddenPairs += 1
							a = 0
						end
					end
					if a > MIN_AREA then
						local function label(p: BasePart): string
							local m = p:FindFirstAncestorOfClass("Model")
							local top = m
							while top and top.Parent and top.Parent:IsA("Model") do
								top = top.Parent
							end
							return (if top then top.Name .. ":" else "") .. (if m and m ~= top then m.Name .. "/" else "") .. p.Name
						end
						local k = label(A.part) .. " x " .. label(B.part)
						if _G.zsDetail and #details < 12 and string.find(k, _G.zsDetail, 1, true) then
							table.insert(details, ("n=(%.2f,%.2f,%.2f) area=%.3f A=%s %s B=%s %s"):format(n.X, n.Y, n.Z, a, A.part.ClassName, tostring(A.part.Position), B.part.ClassName, tostring(B.part.Position)))
						end
						agg[k] = (agg[k] or 0) + a
						if not sample[k] then
							local top = A.part:FindFirstAncestorOfClass("Model")
							while top and top.Parent and top.Parent:IsA("Model") do
								top = top.Parent
							end
							local base = if top then top:GetPivot() else CFrame.identity
							local c = base:PointToObjectSpace(A.part.Position)
							sample[k] = ("(%.2f,%.2f,%.2f)"):format(c.X, c.Y, c.Z)
						end
					end
				end
			end
		end
	end
end
local out = {}
for k, a in agg do
	table.insert(out, ("%.3f  %s @%s"):format(a, k, sample[k]))
end
table.sort(out, function(x, y)
	return tonumber(x:match("^[%d%.]+")) > tonumber(y:match("^[%d%.]+"))
end)
return #out .. " pairs" .. (if hiddenPairs > 0 then (" (+%d buried face pairs)"):format(hiddenPairs) else "") .. (if skipped > 0 then (" (%d planes over %d faces skipped)"):format(skipped, CAP) else "") .. "\n" .. table.concat(out, "\n", 1, math.min(#out, 60)) .. (if #details > 0 then "\n--\n" .. table.concat(details, "\n") else "")
