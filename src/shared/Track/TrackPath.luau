--!strict
-- World-space track centreline for a plot + tier (or any fillet-polygon layout, e.g. the Grand
-- Prix circuit via CircuitPath), shared by the server (lap timing, builders) and the client (AI
-- ghost cars, minimap). Deterministic and cached.
local Tracks = require("../Config/Tracks")
local Spline = require("../Util/Spline")

export type Path = {
	tier: number,
	track: Tracks.TrackTier,
	frames: { Spline.Frame }, -- world space, frame 1 sits on the start/finish line
	length: number,
	spacing: number,
	startIndex: number,
	sectorIndex: { number }, -- frame index where each sector line sits (S1 end, S2 end)
	origin: CFrame,
}

local TrackPath = {}

TrackPath.SPACING = 4
TrackPath.SURFACE_Y = 0.6 -- top of the racing surface above the plot ground

local cache: { [string]: Path } = {}

local function key(trackId: string, origin: CFrame): string
	local p = origin.Position
	local _, yaw = origin:ToOrientation()
	return string.format("%s|%.1f|%.1f|%.1f|%.3f", trackId, p.X, p.Y, p.Z, yaw)
end

-- Path for any fillet-polygon layout (Tracks.TrackTier shape). `origin` maps layout space
-- (points {x, z}, surface at SURFACE_Y) to world space; frame 1 is the frame nearest `startPoint`
-- (layout space, Y ignored). Cached per (track id, origin).
function TrackPath.fromTrack(track: Tracks.TrackTier, origin: CFrame, startPoint: Vector3): Path
	local k = key(track.id, origin)
	local hit = cache[k]
	if hit then
		return hit
	end
	local pts = {}
	for _, p in Tracks.expand(track) do
		table.insert(pts, origin:PointToWorldSpace(Vector3.new(p[1], TrackPath.SURFACE_Y, p[2])))
	end
	local raw = Spline.frames(pts, TrackPath.SPACING)
	-- rotate so frame 1 is nearest the start line
	local startWorld = origin:PointToWorldSpace(Vector3.new(startPoint.X, TrackPath.SURFACE_Y, startPoint.Z))
	local startIdx = Spline.nearestIndex(raw, startWorld)
	local n = #raw
	local step = raw[2].distance - raw[1].distance
	local frames = table.create(n)
	for i = 1, n do
		local f = raw[((startIdx - 1 + i - 1) % n) + 1]
		frames[i] = {
			position = f.position,
			forward = f.forward,
			right = f.right,
			up = f.up,
			distance = (i - 1) * step,
			curvature = f.curvature,
		}
	end
	local sectorIndex = {}
	for _, frac in track.sectors do
		table.insert(sectorIndex, math.clamp(math.floor(frac * n + 0.5) + 1, 2, n))
	end
	local path: Path = {
		tier = track.tier,
		track = track,
		frames = frames,
		length = n * step,
		spacing = step,
		startIndex = 1,
		sectorIndex = sectorIndex,
		origin = origin,
	}
	cache[k] = path
	return path
end

-- Plot track for a tier: plot-local layout, start line at x = 0 on the main straight.
function TrackPath.get(origin: CFrame, tier: number): Path
	return TrackPath.fromTrack(Tracks.byTier(tier), origin, Vector3.new(0, 0, Tracks.MAIN_STRAIGHT_Z))
end

-- Index of the nearest frame, searching a window around `hint` first (cheap per-tick tracking).
function TrackPath.nearest(path: Path, pos: Vector3, hint: number?): (number, number)
	local frames = path.frames
	local n = #frames
	if hint then
		local best, bestD = hint, math.huge
		local bestO = 0
		for o = -12, 12 do
			local i = ((hint - 1 + o) % n) + 1
			local d = (frames[i].position - pos).Magnitude
			if d < bestD then
				best, bestD, bestO = i, d, o
			end
		end
		-- best on the window's edge: the position jumped further than the window (a moment's network
		-- stall caught up). Carry on that way while the frames get nearer, so it is not taken for the
		-- edge frame, too far from the track.
		if bestO == 12 or bestO == -12 then
			local dir = if bestO > 0 then 1 else -1
			local o = bestO
			while math.abs(o) < n // 2 do
				o += dir
				local i = ((hint - 1 + o) % n) + 1
				local d = (frames[i].position - pos).Magnitude
				if d >= bestD then
					break
				end
				best, bestD = i, d
			end
		end
		if bestD < path.track.width * 1.5 then
			return best, bestD
		end
	end
	local best, bestD = 1, math.huge
	for i, f in frames do
		local d = (f.position - pos).Magnitude
		if d < bestD then
			best, bestD = i, d
		end
	end
	return best, bestD
end

-- Position and facing on the track at a distance along the lap (wraps).
function TrackPath.sample(path: Path, distance: number, lateral: number?): CFrame
	local n = #path.frames
	local d = distance % path.length
	local f = d / path.spacing
	local i = math.floor(f)
	local u = f - i
	local a = path.frames[(i % n) + 1]
	local b = path.frames[((i + 1) % n) + 1]
	local pos = a.position:Lerp(b.position, u)
	local fwd = a.forward:Lerp(b.forward, u)
	local right = a.right:Lerp(b.right, u)
	pos += right * (lateral or 0)
	return CFrame.lookAt(pos, pos + fwd)
end

return TrackPath
