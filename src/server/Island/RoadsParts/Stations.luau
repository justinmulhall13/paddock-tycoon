--!strict
--!native
-- The roads builder's stations and types (split out of Island/Roads, which requires it, as do its
-- other parts in this folder): a road's frame at a station (plan, height, width, curvature) and
-- the per-road build records (mouths, branch ends, joints, segment plans, rail runs, Info).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local RoadPath = require(Shared.Island.RoadPath)
local Style = require(script.Parent.Style)
local V = Style.V
type Path = RoadPath.Path

local Stations = {}

-- ---------------------------------------------------------------------------------------------
-- Stations
-- ---------------------------------------------------------------------------------------------
export type Sta = { s: number, x: number, z: number, tx: number, tz: number, y: number, w: number, half: number, k: number }

local function sta(p: Path, s: number): Sta
	local x, z, tx, tz, k = RoadPath.planAt(p, s)
	local y = RoadPath.heightAt(p, s)
	return { s = s, x = x, z = z, tx = tx, tz = tz, y = y, w = RoadPath.warpSlope(p, s), half = RoadPath.halfAt(p, s), k = k }
end

-- the point at lateral offset q on the road surface at q, raised dy. The lateral +1, (-tz, tx), is
-- the plan's left with +z drawn up (the island tools' convention) and, as heading x Up, the right
-- of a driver going +s: signs and arrows meant for drivers take it as the right.
local function at(t: Sta, q: number, dy: number): Vector3
	return V(t.x - t.tz * q, t.y + t.w * q + dy, t.z + t.tx * q)
end

-- the point at lateral offset q, at the surface height of lateral offset qh, raised dy
local function atH(t: Sta, q: number, qh: number, dy: number): Vector3
	return V(t.x - t.tz * q, t.y + t.w * qh + dy, t.z + t.tx * q)
end

-- station on a path nearest (x, z), refined from a guess by Newton steps along the tangent
local function project(p: Path, x: number, z: number, guess: number): number
	local s = guess
	for _ = 1, 12 do
		local px, pz, tx, tz = RoadPath.planAt(p, s)
		local ds = (x - px) * tx + (z - pz) * tz
		s = math.clamp(s + ds, 0, p.length)
		if math.abs(ds) < 1e-5 then
			break
		end
	end
	return s
end

-- The exact surface height above a plan point (at lateral qh if given: the skirt hangs from the
-- kerb edge's height).
local function surfY(p: Path, x: number, z: number, guess: number, qh: number?): number
	local s = project(p, x, z, guess)
	local px, pz, tx, tz = RoadPath.planAt(p, s)
	local q = (x - px) * -tz + (z - pz) * tx
	return RoadPath.heightAt(p, s) + RoadPath.warpSlope(p, s) * (if qh ~= nil then qh else q)
end

local function nearestStation(p: Path, x: number, z: number): number
	local best, bs = math.huge, 0
	for i = 1, p.n do
		local d = (p.xs[i] - x) ^ 2 + (p.zs[i] - z) ^ 2
		if d < best then
			best, bs = d, p.ss[i]
		end
	end
	return project(p, x, z, bs)
end

-- the vertical radius the inner kerb edge sees (RoadPath.vCurveR)
local function vCurveR(p: Path, s: number): number
	return RoadPath.vCurveR(p, s, true)
end

local function inHairpin(p: Path, s: number): boolean
	for _, h in p.hairpins do
		if s >= h[1] and s <= h[2] then
			return true
		end
	end
	return false
end

-- ---------------------------------------------------------------------------------------------
-- The network: mouths, ends, joints
-- ---------------------------------------------------------------------------------------------
export type Mouth = {
	side: number, -- through road side of the branch
	lo: number, -- through stations of the branch's kerb corners
	hi: number,
	cLo: Vector3, -- the branch's end-edge corners (exact branch surface)
	cHi: Vector3,
	trail: boolean,
	branch: Path,
	hb: number, -- branch half (kerb edge)
	x: number, -- the tee point (spec table)
	z: number,
}
export type BranchEnd = { atEnd: boolean, flare: boolean, through: Path, side: number, s: number }
export type Range = { s0: number, s1: number }
-- tight: the 8-stud stations flagged tight; p0..p1 (default s0..s1): where its posts stand (a run
-- that overlaps a viaduct's parapet keeps its posts off the span)
-- e0/e1: where the inner face ends up at a deck end p0/p1 (beyond the kerb edge), t0/t1 the turn's
-- length there (see RAIL_TURN)
export type RailRun = {
	s0: number,
	s1: number,
	tight: { number },
	p0: number?,
	p1: number?,
	e0: number?,
	e1: number?,
	t0: number?,
	t1: number?,
}
-- a joint line: radial (u nil) or along u (plan unit, left) with lateral offsets scaled by lam; ov
-- holds corners a neighbouring rectangle has squared ("a1", "k-1", "k1", "d-1", "d1": asphalt left
-- edge, kerb outer edges, skirt outer edges), whose plan positions both segments share. A branch's
-- end joint at a flared tee takes its corner heights from the through road's surface (tee, near
-- station teeS), as the mouth beside it does: the branch's own crossfall there is not the through
-- road's, and the two met in 0.08 to 0.11 lips at the mouth's corners (2026-12-02)
export type Joint = { t: Sta, u: Vector3?, lam: number, ov: { [string]: Vector3 }, tee: Path?, teeS: number? }
-- a segment's plan: its asphalt as built (corners and whether it is one plane), and for a rectangle
-- the strips it builds as single Parts (corner lists in loop order)
export type SegPlan = {
	skip: boolean,
	planned: boolean,
	aR: Vector3,
	aL: Vector3,
	bL: Vector3,
	bR: Vector3,
	flat: boolean,
	rect: boolean,
	kerb: { [number]: { Vector3 } },
	skirt: { [number]: { Vector3 } },
}
export type Info = {
	path: Path,
	def: any,
	cls: any,
	mouths: { Mouth },
	ends: { BranchEnd },
	padStart: boolean,
	padEnd: boolean,
	plaza: { side: number, s0: number, s1: number }?,
	lava: Range?,
	joints: { number },
	kinds: { string }, -- per segment (index of its first joint): "R" rectangle or "T" trapezoid
	jrot: { [number]: { u: Vector3, lam: number } }, -- the joints off the radial
	J: { Joint },
	seg: { SegPlan },
	rails: { [number]: { RailRun } },
	walls: { [number]: { Range } },
	root: Model?,
	pieces: { [number]: Model },
	boxes: { [number]: { [string]: Part } }, -- per segment: its strips built as one box Part (segment)
}

Stations.sta = sta
Stations.at = at
Stations.atH = atH
Stations.project = project
Stations.surfY = surfY
Stations.nearestStation = nearestStation
Stations.vCurveR = vCurveR
Stations.inHairpin = inHairpin

return Stations
