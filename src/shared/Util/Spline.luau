--!strict
-- Closed centripetal Catmull-Rom spline, resampled at uniform arc-length spacing.
-- Used for track centrelines. Points are in plot-local space (Vector3, Y = height).

local Spline = {}

export type Frame = {
	position: Vector3,
	forward: Vector3, -- unit tangent along direction of travel
	right: Vector3, -- unit, horizontal-ish, perpendicular to forward
	up: Vector3,
	distance: number, -- arc length from start
	curvature: number, -- signed, + = turning right, per stud
}

local function tj(ti: number, a: Vector3, b: Vector3): number
	local d = (b - a).Magnitude
	return ti + math.sqrt(math.max(d, 1e-4)) -- alpha = 0.5 (centripetal)
end

local function catmull(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, u: number): Vector3
	local t0 = 0
	local t1 = tj(t0, p0, p1)
	local t2 = tj(t1, p1, p2)
	local t3 = tj(t2, p2, p3)
	local t = t1 + (t2 - t1) * u
	local a1 = p0 * ((t1 - t) / (t1 - t0)) + p1 * ((t - t0) / (t1 - t0))
	local a2 = p1 * ((t2 - t) / (t2 - t1)) + p2 * ((t - t1) / (t2 - t1))
	local a3 = p2 * ((t3 - t) / (t3 - t2)) + p3 * ((t - t2) / (t3 - t2))
	local b1 = a1 * ((t2 - t) / (t2 - t0)) + a2 * ((t - t0) / (t2 - t0))
	local b2 = a2 * ((t3 - t) / (t3 - t1)) + a3 * ((t - t1) / (t3 - t1))
	return b1 * ((t2 - t) / (t2 - t1)) + b2 * ((t - t1) / (t2 - t1))
end

-- Dense polyline through all control points (closed loop, last point != first).
function Spline.densePolyline(points: { Vector3 }, perSegment: number?): { Vector3 }
	local n = #points
	assert(n >= 3, "Spline needs at least 3 control points")
	local steps = perSegment or 24
	local out = table.create(n * steps)
	for i = 1, n do
		local p0 = points[((i - 2) % n) + 1]
		local p1 = points[i]
		local p2 = points[(i % n) + 1]
		local p3 = points[((i + 1) % n) + 1]
		for s = 0, steps - 1 do
			table.insert(out, catmull(p0, p1, p2, p3, s / steps))
		end
	end
	return out
end

-- Total length of a closed polyline.
function Spline.loopLength(poly: { Vector3 }): number
	local len = 0
	for i = 1, #poly do
		len += (poly[(i % #poly) + 1] - poly[i]).Magnitude
	end
	return len
end

-- Resample closed polyline to frames every `spacing` studs (spacing adjusted so the loop divides evenly).
function Spline.frames(points: { Vector3 }, spacing: number): { Frame }
	local poly = Spline.densePolyline(points, 32)
	local total = Spline.loopLength(poly)
	local count = math.max(8, math.floor(total / spacing + 0.5))
	local step = total / count

	-- cumulative distances
	local cum = table.create(#poly + 1)
	cum[1] = 0
	for i = 1, #poly do
		cum[i + 1] = cum[i] + (poly[(i % #poly) + 1] - poly[i]).Magnitude
	end

	local positions = table.create(count)
	local seg = 1
	for k = 0, count - 1 do
		local d = k * step
		while seg < #poly and cum[seg + 1] < d do
			seg += 1
		end
		local a = poly[seg]
		local b = poly[(seg % #poly) + 1]
		local segLen = cum[seg + 1] - cum[seg]
		local u = if segLen > 0 then (d - cum[seg]) / segLen else 0
		positions[k + 1] = a:Lerp(b, u)
	end

	local frames: { Frame } = table.create(count)
	for k = 1, count do
		local prev = positions[((k - 2) % count) + 1]
		local nxt = positions[(k % count) + 1]
		local fwd = (nxt - prev)
		fwd = if fwd.Magnitude > 1e-4 then fwd.Unit else Vector3.zAxis
		local right = fwd:Cross(Vector3.yAxis)
		right = if right.Magnitude > 1e-4 then right.Unit else Vector3.xAxis
		local up = right:Cross(fwd).Unit
		frames[k] = {
			position = positions[k],
			forward = fwd,
			right = right,
			up = up,
			distance = (k - 1) * step,
			curvature = 0,
		}
	end
	-- signed curvature from heading change
	for k = 1, count do
		local a = frames[((k - 2) % count) + 1].forward
		local b = frames[(k % count) + 1].forward
		local flatA = Vector3.new(a.X, 0, a.Z)
		local flatB = Vector3.new(b.X, 0, b.Z)
		if flatA.Magnitude > 1e-4 and flatB.Magnitude > 1e-4 then
			flatA = flatA.Unit
			flatB = flatB.Unit
			local cross = flatA:Cross(flatB).Y -- negative = turning right (Roblox Y-up, -Z forward)
			local ang = math.atan2(-cross, flatA:Dot(flatB))
			frames[k].curvature = ang / (2 * step)
		end
	end
	return frames
end

-- Nearest frame index to a plot-local position (brute force; frames are a few hundred at most).
function Spline.nearestIndex(frames: { Frame }, pos: Vector3): (number, number)
	local best, bestD = 1, math.huge
	for i, f in frames do
		local d = (f.position - pos).Magnitude
		if d < bestD then
			best, bestD = i, d
		end
	end
	return best, bestD
end

return Spline
