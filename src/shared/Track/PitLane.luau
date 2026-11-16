--!strict
-- The Grand Prix pit lane in race terms (Config/Circuit.Pit): each team's box in front of its
-- garage, the lap distances where the lane leaves and rejoins the track and where the speed limit
-- starts and ends, and lane positions by lap distance (AI rivals drive the lane by lap distance and
-- GhostCars draws them on it). Lap distances here are signed: behind the start line is negative.
-- Built from Config/Circuit and CircuitPath; deterministic and cached. Shared by the server
-- (RaceService, PitService) and clients (PitHud, PitCrew, GhostCars).
local Circuit = require("../Config/Circuit")
local Teams = require("../Config/Teams")
local CircuitPath = require("./CircuitPath")
local TrackPath = require("./TrackPath")

local PitLane = {}

export type Bay = {
	index: number, -- garage number (Teams.List order)
	team: string,
	x: number, -- bay centre (world X)
	box: CFrame, -- a car stopped in the middle of the box: on the lane, facing the way out (+X)
	lap: number, -- signed lap distance of the box centre
	halfLength: number, -- box half-length along the lane
	z0: number, -- box edges across the lane (world Z, z0 < z1)
	z1: number,
	garage: Vector3, -- garage floor, middle of the bay, a little inside the door
	garageFront: number, -- world Z of the garage door line (the garages lie on its +Z side)
}

export type Window = {
	entry: number, -- the lane leaves the track
	limitIn: number, -- PIT LIMIT line
	limitOut: number, -- END LIMIT line
	exit: number, -- the lane rejoins the track
}

local P = Circuit.Pit
local HALF = P.width / 2
-- the box exactly as Build/Circuit paints it: in the working lane, between the fast-lane divider
-- and the garage-side edge line, 40 studs long
local DIVIDER_Z = P.laneZ - HALF + P.fastLane
local BOX_Z0, BOX_Z1 = DIVIDER_Z + 0.5, P.laneZ + 9.4
local BOX_HALF = 20
local BOX_EASE = 34 -- studs over which a car moves between the fast lane and its box
local BLEND = 90 -- studs of lane at each end over which a car moves off and back onto the racing line

-- lateral offsets from the lane centreline (+ toward the garages)
PitLane.FAST_LATERAL = (P.laneZ - HALF + DIVIDER_Z) / 2 - P.laneZ
PitLane.BOX_LATERAL = (BOX_Z0 + BOX_Z1) / 2 - P.laneZ

local laneS: { number }? = nil -- lane distance of each lane frame
local laneD: { number }? = nil -- signed lap distance of each lane frame
local laneLength = 0
local window: Window? = nil
local bays: { Bay }? = nil
local bayByTeam: { [string]: Bay } = {}

local function lapLength(): number
	return CircuitPath.get().length
end

-- Signed lap distance (behind the line negative) of any distance along the race.
function PitLane.signed(d: number): number
	local L = lapLength()
	local x = d % L
	if x > L / 2 then
		x -= L
	end
	return x
end

-- Signed lap distance of a world position (its projection onto the lap centreline).
local function project(pos: Vector3, hint: number?): (number, number)
	local path = CircuitPath.get()
	local idx = TrackPath.nearest(path, pos, hint)
	local f = path.frames[idx]
	return PitLane.signed(f.distance + (pos - f.position):Dot(f.forward)), idx
end

local function tables(): ({ number }, { number })
	local s, d = laneS, laneD
	if s and d then
		return s, d
	end
	local frames = CircuitPath.pitLane()
	local ss: { number } = table.create(#frames, 0)
	local ds: { number } = table.create(#frames, 0)
	local hint: number? = nil
	for k, lf in frames do
		local x, idx = project(lf.position, hint)
		hint = idx
		ss[k] = lf.distance
		-- the lane always runs the same way as the lap: keep the mapping increasing
		ds[k] = if k > 1 then math.max(x, ds[k - 1] + 1e-3) else x
	end
	laneS, laneD = ss, ds
	laneLength = ss[#ss]
	return ss, ds
end

-- Where the lane leaves and rejoins the track and the speed-limit lines, as signed lap distances.
function PitLane.window(): Window
	local w = window
	if w then
		return w
	end
	local _, ds = tables()
	local made: Window = {
		entry = ds[1],
		limitIn = (project(Vector3.new(P.limitIn, P.surfaceY, P.laneZ), nil)),
		limitOut = (project(Vector3.new(P.limitOut, P.surfaceY, P.laneZ), nil)),
		exit = ds[#ds],
	}
	window = made
	return made
end

-- Lane distance (0 at the entry) for a signed lap distance inside the window (clamped outside it).
function PitLane.toLane(x: number): number
	local ss, ds = tables()
	local n = #ds
	if x <= ds[1] then
		return 0
	elseif x >= ds[n] then
		return ss[n]
	end
	local lo, hi = 1, n
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if ds[mid] <= x then
			lo = mid
		else
			hi = mid
		end
	end
	local u = (x - ds[lo]) / math.max(1e-6, ds[hi] - ds[lo])
	return ss[lo] + (ss[hi] - ss[lo]) * u
end

-- Position on the lane `s` studs from the entry, `lateral` studs off its centreline (+ toward the
-- garages), facing the direction of travel.
function PitLane.sample(s: number, lateral: number): CFrame
	local frames = CircuitPath.pitLane()
	tables()
	local n = #frames
	local f = math.clamp(s, 0, laneLength) / math.max(1e-6, laneLength) * (n - 1)
	local i = math.min(n - 1, math.floor(f))
	local u = f - i
	local a, b = frames[i + 1], frames[math.min(n, i + 2)]
	local pos = a.position:Lerp(b.position, u)
	local fwd = a.forward:Lerp(b.forward, u)
	local right = a.right:Lerp(b.right, u)
	pos += right * lateral
	return CFrame.lookAt(pos, pos + fwd)
end

-- Where a car on a pit run is drawn at race distance `d`: the racing line at `raceLateral` outside
-- the window, the lane at `laneLateral` inside it, blended over BLEND studs at each end.
function PitLane.pose(d: number, raceLateral: number, laneLateral: number): CFrame
	local w = PitLane.window()
	local x = PitLane.signed(d)
	local track = TrackPath.sample(CircuitPath.get(), d, raceLateral)
	if x <= w.entry or x >= w.exit then
		return track
	end
	local s = PitLane.toLane(x)
	local lane = PitLane.sample(s, laneLateral)
	local k = math.min(s, laneLength - s) / BLEND
	if k >= 1 then
		return lane
	end
	k = k * k * (3 - 2 * k)
	local pos = track.Position:Lerp(lane.Position, k)
	local look = track.LookVector:Lerp(lane.LookVector, k)
	return CFrame.lookAt(pos, pos + look)
end

-- Lane lateral for a car on its pit run: the fast lane, easing into its box over BOX_EASE studs
-- before it and back out after it.
function PitLane.laneLateral(bay: Bay?, d: number): number
	if not bay then
		return PitLane.FAST_LATERAL
	end
	local gap = math.abs(PitLane.signed(d) - bay.lap)
	local u = 1 - math.clamp((gap - 4) / BOX_EASE, 0, 1)
	u = u * u * (3 - 2 * u)
	return PitLane.FAST_LATERAL + (PitLane.BOX_LATERAL - PitLane.FAST_LATERAL) * u
end

-- Every team's bay, in Teams.List order (garage k belongs to team k, as Build/Circuit paints them).
function PitLane.bays(): { Bay }
	local b = bays
	if b then
		return b
	end
	local made: { Bay } = {}
	local boxZ = (BOX_Z0 + BOX_Z1) / 2
	for k, team in Teams.List do
		local x = P.garageX0 + (k - 0.5) * P.garageBay
		local pos = Vector3.new(x, P.surfaceY, boxZ)
		local bay: Bay = {
			index = k,
			team = team.id,
			x = x,
			box = CFrame.lookAt(pos, pos + Vector3.xAxis),
			lap = (project(pos, nil)),
			halfLength = BOX_HALF,
			z0 = BOX_Z0,
			z1 = BOX_Z1,
			garage = Vector3.new(x, Circuit.SURFACE_Y, P.garageFront + 12),
			garageFront = P.garageFront,
		}
		table.insert(made, bay)
		bayByTeam[team.id] = bay
	end
	bays = made
	return made
end

function PitLane.bay(teamId: string?): Bay?
	if type(teamId) ~= "string" then
		return nil
	end
	PitLane.bays()
	return bayByTeam[teamId]
end

-- Inside `bay`'s box (with `slack` studs to spare), at lane height.
function PitLane.inBox(bay: Bay, pos: Vector3, slack: number?): boolean
	local m = slack or 0
	return math.abs(pos.X - bay.x) <= bay.halfLength + m
		and pos.Z >= bay.z0 - m
		and pos.Z <= bay.z1 + m
		and math.abs(pos.Y - P.surfaceY) < 12
end

-- Between the PIT LIMIT and END LIMIT lines on the lane (the straight part along x).
function PitLane.inLimit(pos: Vector3): boolean
	return pos.X >= P.limitIn and pos.X <= P.limitOut and math.abs(pos.Z - P.laneZ) <= HALF and pos.Y < P.surfaceY + 12
end

return PitLane
