--!strict
--!native
-- The roads builder's road signs (split out of Island/Roads, which requires it): direction signs at
-- every tee and region signs where a road crosses a region boundary, queued as jobs.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Island = require(Shared.Config.Island)
local RoadPath = require(Shared.Island.RoadPath)
local IslandShape = require(Shared.Island.IslandShape)
local Style = require(script.Parent.Style)
local V = Style.V
local SIGN_CLEAR = Style.SIGN_CLEAR
local Fixtures = require(script.Parent.Fixtures)
local model = Fixtures.model
local directionSign = Fixtures.directionSign
local placeSign = Fixtures.placeSign
local Stations = require(script.Parent.Stations)
local sta = Stations.sta
local inHairpin = Stations.inHairpin
type SignLine = Fixtures.SignLine
type BranchEnd = Stations.BranchEnd
type Info = Stations.Info
type Sta = Stations.Sta

local Signs = {}

-- The roads builder's own state and functions, handed over by Island/Roads (Signs.bind) once it
-- has loaded.
local infos: { [string]: Info }
local infoList: { Info }
local endName: (Info, boolean) -> string
local piece: (Info, number) -> Model

-- ---------------------------------------------------------------------------------------------
-- Road signs: direction signs at every tee, region signs where the road crosses a region boundary
-- ---------------------------------------------------------------------------------------------
-- a clear spot for a sign beside `p` at station s on `side` (the board's inner edge SIGN_CLEAR
-- past the verge); nil when the spot is on a structure, a hairpin or another road
local function signSpot(info: Info, s: number, side: number, w: number): (Vector3?, Sta?)
	local p = info.path
	if s < 10 or s > p.length - 10 then
		return nil, nil
	end
	local st = RoadPath.structureAt(p, s)
	if st ~= nil or inHairpin(p, s) then
		return nil, nil
	end
	local t = sta(p, s)
	local e = p.verge + SIGN_CLEAR + w / 2
	local q = side * (t.half + e)
	local cx, cz = t.x - t.tz * q, t.z + t.tx * q
	local y = t.y + t.w * side * t.half
	-- clear of every road surface and verge (this one included, beyond a few stations)
	for _, k in { -w / 2, 0, w / 2 } do
		local qq = side * (t.half + e + k)
		local x, z = t.x - t.tz * qq, t.z + t.tx * qq
		for _, id in RoadPath.piecesNear(x, z, 80) do
			local op, os, od = RoadPath.pieceNearest(id, x, z)
			if op ~= nil then
				local oh = RoadPath.halfAt(op, os) + op.verge + 4
				if od < oh and not (op == p and math.abs(os - s) < 2) then
					return nil, nil
				end
			end
		end
		local g = IslandShape.height(x, z)
		if g > y + 4 or g < y - 14 or IslandShape.isWater(x, z) then
			return nil, nil
		end
		for _, pd in Island.Pads do
			if math.abs(x - pd.x) < pd.hx + 20 and math.abs(z - pd.z) < pd.hz + 20 then
				return nil, nil
			end
		end
	end
	local g = IslandShape.height(cx, cz)
	return V(cx, math.max(y, g) + 4.5, cz), t
end

local function findSpot(info: Info, s: number, side: number, w: number, away: number): (Vector3?, Sta?)
	for _, d in { 0, 20, -20, 40, -40, 70, 100, 130, 160, 200 } do
		local c, t = signSpot(info, s + d * away, side, w)
		if c then
			return c, t
		end
	end
	return nil, nil
end

type SignJob = { info: Info, s: number, build: () -> () }
local signJobs: { SignJob } = {}

local function teeSigns(yield: () -> ())
	for _, info in infoList do
		yield()
		local t = info.path
		for _, mo in info.mouths do
			local binfo = infos[mo.branch.id]
			local bEnd: BranchEnd? = nil
			for _, e in binfo.ends do
				if e.through == t then
					bEnd = e
				end
			end
			if bEnd == nil then
				continue
			end
			local atEnd = (bEnd :: BranchEnd).atEnd
			-- where the branch goes: its far end, or its own sign name (Island.SignDestinations: one
			-- name, or one for the tee the branch starts from and one for the tee it ends on)
			local named = Island.SignDestinations[mo.branch.id]
			local branchDest = if type(named) == "table" then (if atEnd then named.atEnd else named.atStart) else named
			branchDest = branchDest or endName(binfo, not atEnd)
			local fwd, back = endName(info, true), endName(info, false)
			local sm = (mo.lo + mo.hi) / 2
			-- on the through road, both approaches: right side of travel (the lateral +1, (-tz, tx),
			-- is heading x Up, the right of a driver going +s), the left where the right has no spot
			for _, travel in { 1, -1 } do
				local sSign = sm - travel * 70
				local side = travel -- right of travel
				local w = 22
				local c, ts = findSpot(info, sSign, side, w, -travel)
				if c == nil then
					c, ts = findSpot(info, sSign, -side, w, -travel)
				end
				if c == nil then
					-- nothing clear 70 to 270 before the tee (Ember Basin Road eastbound comes off the
					-- Cinder Lands Viaduct 23 before the Lava Track's mouth): the first clear spot
					-- nearer the tee, every 2 studs up to the mouth's near edge, right then left
					local sNear = if travel > 0 then mo.lo else mo.hi
					for _, sd in { side, -side } do
						local sq = sSign + travel * 2
						while c == nil and (sNear - sq) * travel >= 0 do
							c, ts = signSpot(info, sq, sd, w)
							sq += travel * 2
						end
					end
				end
				if c and ts then
					local cc, tt = c :: Vector3, ts :: Sta
					local facing = V(-tt.tx * travel, 0, -tt.tz * travel)
					-- the branch is on side mo.side: on the driver's right when that is the side of travel
					local turn = if mo.side * travel > 0 then 90 else -90
					local lines: { SignLine } = {
						{ text = branchDest, arrow = turn },
						{ text = if travel > 0 then fwd else back, arrow = 0 },
					}
					table.insert(signJobs, {
						info = info,
						s = tt.s,
						build = function()
							directionSign(piece(info, tt.s), cc, facing, lines)
						end,
					})
				end
			end
			-- on the branch, approaching the tee
			local b = mo.branch
			local travel = if atEnd then 1 else -1
			local sSign = if atEnd then b.length - 70 else 70
			local c, ts = findSpot(binfo, sSign, travel, 22, -travel)
			if c == nil then
				c, ts = findSpot(binfo, sSign, -travel, 22, -travel)
			end
			if c and ts then
				local cc, tt = c :: Vector3, ts :: Sta
				local dx, dz = tt.tx * travel, tt.tz * travel
				local facing = V(-dx, 0, -dz)
				local bt = sta(t, sm)
				-- through +s is a right turn when it points to the right of the branch's travel
				-- ((-dz, dx), heading x Up)
				local rightX, rightZ = -dz, dx
				local plusRight = bt.tx * rightX + bt.tz * rightZ > 0
				local lines: { SignLine } = {
					{ text = fwd, arrow = if plusRight then 90 else -90 },
					{ text = back, arrow = if plusRight then -90 else 90 },
				}
				table.insert(signJobs, {
					info = binfo,
					s = tt.s,
					build = function()
						if binfo.root == nil then
							binfo.root = model(infos[info.path.id].root.Parent :: Instance, b.id, false)
						end
						directionSign(piece(binfo, tt.s), cc, facing, lines)
					end,
				})
			end
		end
	end
end

local function regionSigns(yield: () -> ())
	for _, info in infoList do
		local p = info.path
		if p.kind == "bridge" then
			continue
		end
		local prev = nil
		local s = 0
		while s <= p.length do
			local x, z = RoadPath.planAt(p, s)
			local r = IslandShape.regionAt(x, z)
			if r.scale > 0 then
				if prev ~= nil and r.id ~= (prev :: any).id then
					local from, to = prev :: Island.Region, r
					-- one sign each way, on the right of travel (the side of travel), naming the region
					-- ahead; none where the right has no clear spot (a fallback to the left would add 9
					-- signs and take the SurfaceGuis to 136 of 140)
					for _, travel in { 1, -1 } do
						local name = if travel > 0 then to.name else from.name
						local c, ts = findSpot(info, s - travel * 30, travel, 18, -travel)
						if c and ts then
							local cc, tt = c :: Vector3, ts :: Sta
							local facing = V(-tt.tx * travel, 0, -tt.tz * travel)
							table.insert(signJobs, {
								info = info,
								s = tt.s,
								build = function()
									placeSign(piece(info, tt.s), cc, facing, 18, name, nil, "Now entering")
								end,
							})
						end
					end
				end
				prev = r
			end
			s += 16
			yield()
		end
	end
end

function Signs.bind(t: {
	infos: { [string]: Info },
	infoList: { Info },
	endName: (Info, boolean) -> string,
	piece: (Info, number) -> Model,
})
	infos = t.infos
	infoList = t.infoList
	endName = t.endName
	piece = t.piece
end

Signs.signJobs = signJobs
Signs.teeSigns = teeSigns
Signs.regionSigns = regionSigns

return Signs
