--!strict
-- Finds free spots beside the track for trackside structures, deterministic per (plot, tier).
-- A spot is a rectangle (length along the track x depth away from it) facing the track that
-- keeps clear of every part of the circuit, the paddock zone, the plot edge and other spots.
local Placement = {}

export type Spot = {
	cframe: CFrame, -- centre at ground level; LookVector faces the track
	length: number,
	depth: number,
	frameIndex: number,
	side: number, -- +1 right of travel, -1 left
}

export type Request = {
	key: string,
	length: number,
	depth: number,
	gap: number?, -- studs between the track edge and the structure
	prefer: number, -- preferred lap fraction 0..1
	side: number?, -- preferred side (+1 right/infield on a clockwise lap, -1 left)
	window: number?, -- how far (fraction of lap) to search either side of `prefer`
	minLength: number?, -- may shrink to fit, down to this
}

local CELL = 16

local function buildGrid(frames: { any })
	local grid: { [number]: { Vector3 } } = {}
	for _, f in frames do
		local p = f.position
		local k = math.floor(p.X / CELL) * 100000 + math.floor(p.Z / CELL)
		local list = grid[k]
		if not list then
			list = {}
			grid[k] = list
		end
		table.insert(list, p)
	end
	return grid
end

-- Horizontal distance from p to the nearest centreline sample (search radius r).
local function distToTrack(grid: { [number]: { Vector3 } }, p: Vector3, r: number): number
	local cx, cz = math.floor(p.X / CELL), math.floor(p.Z / CELL)
	local span = math.ceil(r / CELL)
	local best = math.huge
	for dx = -span, span do
		for dz = -span, span do
			local list = grid[(cx + dx) * 100000 + (cz + dz)]
			if list then
				for _, q in list do
					local ddx, ddz = q.X - p.X, q.Z - p.Z
					local d = ddx * ddx + ddz * ddz
					if d < best then
						best = d
					end
				end
			end
		end
	end
	return math.sqrt(best)
end

Placement.distToTrack = distToTrack
Placement.buildGrid = buildGrid

local function corners(cf: CFrame, length: number, depth: number): { Vector3 }
	local out = {}
	for _, u in { -0.5, -0.25, 0, 0.25, 0.5 } do
		for _, v in { -0.5, 0, 0.5 } do
			table.insert(out, cf:PointToWorldSpace(Vector3.new(u * length, 0, v * depth)))
		end
	end
	return out
end

local function overlaps(a: Spot, cf: CFrame, length: number, depth: number, pad: number): boolean
	-- sample-point test both ways (good enough for rectangles of similar size)
	for _, p in corners(cf, length + pad, depth + pad) do
		local l = a.cframe:PointToObjectSpace(p)
		if math.abs(l.X) <= a.length / 2 + pad and math.abs(l.Z) <= a.depth / 2 + pad then
			return true
		end
	end
	for _, p in corners(a.cframe, a.length + pad, a.depth + pad) do
		local l = cf:PointToObjectSpace(p)
		if math.abs(l.X) <= length / 2 + pad and math.abs(l.Z) <= depth / 2 + pad then
			return true
		end
	end
	return false
end

-- `isFree(worldPoint) -> boolean` lets the caller exclude plot edges / paddock zones.
function Placement.allocate(frames: { any }, width: number, requests: { Request }, isFree: (Vector3) -> boolean): { [string]: Spot }
	local grid = buildGrid(frames)
	local n = #frames
	local taken: { Spot } = {}
	local result: { [string]: Spot } = {}
	local halfW = width / 2
	for _, req in requests do
		local found: Spot? = nil
		local length = req.length
		while not found and length >= (req.minLength or req.length) do
			local window = math.floor((req.window or 0.5) * n)
			local center = math.floor(req.prefer * n) % n + 1
			for o = 0, window do
				for _, sgn in { 1, -1 } do
					if found or (o == 0 and sgn == -1) then
						continue
					end
					local i = ((center - 1 + o * sgn) % n) + 1
					local f = frames[i]
					-- the straight has to be straight-ish under the whole structure
					local fa = frames[((i - 1 - math.floor(length / 8)) % n) + 1]
					local fb = frames[((i - 1 + math.floor(length / 8)) % n) + 1]
					if fa.forward:Dot(fb.forward) < 0.97 then
						continue
					end
					for _, side in { req.side or 1, -(req.side or 1) } do
						local off = halfW + (req.gap or 8) + req.depth / 2
						local pos = f.position + f.right * side * off
						pos = Vector3.new(pos.X, 0, pos.Z)
						local look = -f.right * side
						local cf = CFrame.lookAt(pos, pos + Vector3.new(look.X, 0, look.Z))
						-- CFrame X axis runs along the track, Z axis away from it
						local ok = true
						for _, p in corners(cf, length, req.depth) do
							if distToTrack(grid, p, halfW + 40) < halfW + (req.gap or 8) - 1 or not isFree(p) then
								ok = false
								break
							end
						end
						if ok then
							for _, t in taken do
								if overlaps(t, cf, length, req.depth, 3) then
									ok = false
									break
								end
							end
						end
						if ok then
							found = { cframe = cf, length = length, depth = req.depth, frameIndex = i, side = side }
							break
						end
					end
				end
				if found then
					break
				end
			end
			length -= 8
		end
		if found then
			table.insert(taken, found)
			result[req.key] = found
		end
	end
	return result
end

-- Indices to keep when building ribbons: every frame where heading turns more than
-- `angleDeg` since the last kept one, or `maxGap` studs passed. Always closed-loop friendly.
function Placement.decimate(frames: { any }, angleDeg: number, maxGap: number, force: { [number]: boolean }?): { number }
	local keep = { 1 }
	local cosLimit = math.cos(math.rad(angleDeg))
	local last = frames[1]
	for i = 2, #frames do
		local f = frames[i]
		local nextF = frames[(i % #frames) + 1]
		local turned = last.forward:Dot(nextF.forward) < cosLimit
		local far = f.distance - last.distance >= maxGap
		if turned or far or (force and force[i]) then
			table.insert(keep, i)
			last = f
		end
	end
	return keep
end

return Placement
