--!strict
-- Layer-based plot builder. Every visual piece of a plot is a "layer" with a signature computed
-- from the plot state (track tier + the owned items it depends on). Applying a state rebuilds only
-- layers whose signature changed, so a purchase replicates just the new geometry. Layers rebuilt
-- by a purchase get the "BuildIn" attribute and the client animates them rising into place.
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Progress = require(Shared.Config.Progress)
local Land = require(Shared.Config.Land)
local Tracks = require(Shared.Config.Tracks)
local TrackPath = require(Shared.Track.TrackPath)
local Palette = require(script.Parent.Palette)
local Placement = require(script.Parent.Placement)
local TrackEdge = require(script.Parent.TrackEdge)

local Builder = {}

export type Ctx = {
	plotIndex: number,
	model: Model,
	origin: CFrame,
	team: any,
	colors: Palette.TeamColors,
	owned: { [string]: boolean },
	rebirths: number,
	derived: Progress.Derived,
	tier: number,
	path: TrackPath.Path,
	keep: { number }, -- decimated frame indices for ribbons
	spots: { [string]: Placement.Spot },
	W: (x: number, y: number, z: number) -> Vector3, -- plot-local -> world
	CF: (x: number, y: number, z: number, yawDeg: number?) -> CFrame,
	rng: Random,
}

export type Layer = {
	name: string,
	signature: (ctx: Ctx) -> string?, -- nil = layer absent
	build: (ctx: Ctx, parent: Model) -> (),
}

local layers: { Layer } = {}

function Builder.register(list: { Layer })
	for _, l in list do
		table.insert(layers, l)
	end
end

-- Trackside structure requests, allocated once per (plot, tier) so spots never move when
-- other items are bought. Order = priority.
Builder.SpotRequests = {
	{ key = "stand3", length = 160, minLength = 96, depth = 34, gap = 14, prefer = 0.985, side = 1, window = 0.06 },
	{ key = "chairs", length = 24, depth = 7, gap = 8, prefer = 0.02, side = 1, window = 0.5 },
	-- (the bleachers stand 15 off the edge and the sponsor sign 17, its pad's rim 12.5 out: a spot
	-- can sit by a bend, where the barrier line flares out to the edge + 12 and the catch fence
	-- stands 2 behind it, Build/TrackLayers; tools/test_trackside_pads checks both)
	{ key = "bleach1", length = 44, minLength = 32, depth = 13, gap = 15, prefer = 0.5, side = 1, window = 0.5 },
	{ key = "stand1", length = 72, minLength = 48, depth = 20, gap = 12, prefer = 0.3, side = 1, window = 0.5 },
	{ key = "stand2", length = 96, minLength = 64, depth = 26, gap = 14, prefer = 0.7, side = 1, window = 0.5 },
	{ key = "screen", length = 44, depth = 8, gap = 18, prefer = 0.15, side = 1, window = 0.5 },
	{ key = "tower", length = 10, depth = 10, gap = 10, prefer = 0.06, side = 1, window = 0.2 },
	{ key = "sign1", length = 14, depth = 3, gap = 17, prefer = 0.12, side = -1, window = 0.5 },
}

local spotCache: { [string]: { [string]: Placement.Spot } } = {}
local TIER0_GAP = 16 -- Dirt Track: the chairs and the sponsor sign stand this far off the dirt edge

Builder.PADDOCK_Z = -162 -- plot-local: everything below this Z is HQ/yard/pit, not trackside
-- The pit lane (National Circuit on, Build/Trackside): plot-local X within TrackEdge.PIT_HALF of
-- the middle and its entry and exit tapers out to PIT_REACH, from the paddock-side track edge out
-- PIT_DEPTH, with the verge off its outer edge VERGE_W more (Build/TrackEdge). The keep-out reaches
-- 4 past the tips (180; 172 before the tapers grew on 2026-12-01: no spot moved).
local PIT_REACH, PIT_DEPTH, PIT_VERGE = TrackEdge.PIT_REACH, TrackEdge.PIT_DEPTH, TrackEdge.VERGE_W

-- Dirt Track (tier 0) bend bands: every frame within a few frames of a bend, with the distance
-- from the centreline that its dressing can reach there (Build/TrackLayers: hay bales out to
-- hw + 5 + 7 * weight plus a bale, berms on the outside, tyres on the inside), plus 2.5 studs.
-- Weights use TrackLayers' corner analysis (5-frame smoothed curvature over 1/95, faded over
-- 6 frames either side). Round the hairpins the bales stand out past the berms instead
-- (TrackLayers hayLine: the hay line leaves lawn behind the berm's foot and stands out by the
-- bow of its segments), their back up to about 2.6 studs further out than hw + 5 + 7 * weight
-- plus a bale, so a frame within 5 frames of a tight one (5-frame smoothed curvature over 1/17:
-- TrackLayers bermShares puts a berm within 4 of one, and hayLine reads each frame's neighbours
-- too) reaches HAIRPIN_HAY further and keeps the 2.5 studs there as well.
local HAIRPIN_HAY = 2.7
type Band = { p: Vector3, reach: number }
local function bendBands(path: TrackPath.Path): { Band }
	local frames = path.frames
	local n = #frames
	local hw = path.track.width / 2
	local raw = table.create(n, false)
	local tight = table.create(n, false)
	for i = 1, n do
		local s = 0
		for o = -2, 2 do
			s += frames[((i - 1 + o) % n) + 1].curvature
		end
		raw[i] = math.abs(s / 5) > 1 / 95
		tight[i] = math.abs(s / 5) > 1 / 17
	end
	local out: { Band } = {}
	for i = 1, n do
		local w = 0
		for o = -6, 6 do
			if raw[((i - 1 + o) % n) + 1] then
				w = math.max(w, 1 - math.abs(o) / 7)
			end
		end
		local hairpin = false
		for o = -5, 5 do
			if tight[((i - 1 + o) % n) + 1] then
				hairpin = true
			end
		end
		if w > 0.3 or hairpin then
			local reach = hw + 5 + 7 * w + 1.1 + 2.5
			table.insert(out, { p = frames[i].position, reach = if hairpin then reach + HAIRPIN_HAY else reach })
		end
	end
	return out
end

-- Spots stay inside the land this tier's track needs (Config/Land; it is always owned by then),
-- out of the paddock, off the spawn apron by the start line and off the track link, the bike rack
-- and the shoe cart there, and from the National Circuit on off the pit lane and its verge (whether
-- or not it is bought: spots never move). On the Dirt Track they also keep
-- off the bend bands and the yard's props and pads (Land.nearDirtProp).
local function spotsFor(plotIndex: number, origin: CFrame, path: TrackPath.Path): { [string]: Placement.Spot }
	local k = plotIndex .. ":" .. path.tier
	local hit = spotCache[k]
	if hit then
		return hit
	end
	local land = Land.forTrack(path.tier)
	local plaza = Land.plaza(path.tier)
	local bands = if path.tier == 0 then bendBands(path) else {}
	local laneEdge = Tracks.MAIN_STRAIGHT_Z - path.track.width / 2 -- the pit lane's track-side edge
	local function isFree(p: Vector3): boolean
		local l = origin:PointToObjectSpace(p)
		if Land.inside(plaza, l.X, l.Z, -2) then
			return false
		end
		if
			path.tier >= 3
			and math.abs(l.X) < PIT_REACH + 4
			and l.Z < laneEdge + 0.5
			and l.Z > laneEdge - PIT_DEPTH - PIT_VERGE - 1
		then
			return false
		end
		-- the track link, the bike rack and the shoe cart by the start line (Config/Land)
		if Land.onFront(path.tier, l.X, l.Z, 3) then
			return false
		end
		if path.tier == 0 then
			for _, b in bands do
				local dx, dz = b.p.X - p.X, b.p.Z - p.Z
				if dx * dx + dz * dz < b.reach * b.reach then
					return false
				end
			end
			if Land.nearDirtProp(l.X, l.Z, 2, true) then
				return false
			end
		end
		return Land.inside(land, l.X, l.Z, 10) and l.Z > Builder.PADDOCK_Z + 4
	end
	-- the Dirt Track only ever has the Folding Chairs and the sponsor sign: the other structures
	-- come with later tracks, so they don't take its room
	local requests = table.clone(Builder.SpotRequests)
	if path.tier == 0 then
		for k = #requests, 1, -1 do
			if requests[k].key ~= "chairs" and requests[k].key ~= "sign1" then
				table.remove(requests, k)
			else
				-- the oval's straights are short enough that the bend bands reach across their
				-- middles at the usual 6-8 studs from the edge: stand 16 back (well behind the hay
				-- line's 5), where the middle of each straight is clear
				local r = table.clone(requests[k])
				r.gap = TIER0_GAP
				requests[k] = r
			end
		end
	end
	local spots = Placement.allocate(path.frames, path.track.width, requests, isFree)
	spotCache[k] = spots
	return spots
end

-- The structure spots of a plot at a track tier (cached; the same ones the layers build on).
function Builder.spots(plot: any, tier: number): { [string]: Placement.Spot }
	return spotsFor(plot.index, plot.origin, TrackPath.get(plot.origin, tier))
end

function Builder.makeCtx(plot: any, owned: { [string]: boolean }, rebirths: number): Ctx
	local derived = Progress.derive(owned)
	local origin: CFrame = plot.origin
	local path = TrackPath.get(origin, derived.trackTier)
	local force = {}
	for _, i in path.sectorIndex do
		force[i] = true
	end
	local ctx: Ctx = {
		plotIndex = plot.index,
		model = plot.model,
		origin = origin,
		team = plot.team,
		colors = Palette.team(plot.team),
		owned = owned,
		rebirths = rebirths,
		derived = derived,
		tier = derived.trackTier,
		path = path,
		keep = Placement.decimate(path.frames, 5, 64, force),
		spots = spotsFor(plot.index, origin, path),
		W = function(x, y, z)
			return origin:PointToWorldSpace(Vector3.new(x, y, z))
		end,
		CF = function(x, y, z, yawDeg)
			return origin * CFrame.new(x, y, z) * CFrame.Angles(0, math.rad(yawDeg or 0), 0)
		end,
		rng = Random.new(plot.index * 7919),
	}
	return ctx
end

local function layersFolder(model: Model): Folder
	local f = model:FindFirstChild("Layers") :: Folder?
	if not f then
		local nf = Instance.new("Folder")
		nf.Name = "Layers"
		nf.Parent = model
		f = nf
	end
	return f :: Folder
end

-- Apply a plot state. `animate` marks rebuilt layers for the client build-in effect.
-- Returns the names of layers that were rebuilt.
function Builder.apply(plot: any, owned: { [string]: boolean }, rebirths: number, animate: boolean?): { string }
	local ctx = Builder.makeCtx(plot, owned, rebirths)
	local folder = layersFolder(plot.model)
	local rebuilt = {}
	for _, layer in layers do
		local sig = layer.signature(ctx)
		local existing = folder:FindFirstChild(layer.name) :: Model?
		local oldSig = existing and existing:GetAttribute("Signature")
		if sig == nil then
			if existing then
				existing:Destroy()
				table.insert(rebuilt, layer.name)
			end
		elseif oldSig ~= sig then
			local m = Instance.new("Model")
			m.Name = layer.name
			m:SetAttribute("Signature", sig)
			ctx.rng = Random.new(plot.index * 7919 + #layer.name * 31)
			local ok, err = pcall(layer.build, ctx, m)
			if not ok then
				warn(("[Builder] layer %s failed on plot %d: %s"):format(layer.name, plot.index, tostring(err)))
				-- not the finished layer: the next apply builds it again (and Garage, which keys its
				-- layout on the Signatures, lays out afresh once it stands)
				m:SetAttribute("Signature", sig .. "|failed")
			end
			if animate then
				m:SetAttribute("BuildIn", workspace:GetServerTimeNow())
			end
			if existing then
				existing:Destroy()
			end
			m.Parent = folder
			table.insert(rebuilt, layer.name)
			task.wait() -- spread big rebuilds over frames
		end
	end
	return rebuilt
end

-- Owned-flag helper for signatures: "1"/"0" per id.
function Builder.flags(owned: { [string]: boolean }, ids: { string }): string
	local s = table.create(#ids)
	for i, id in ids do
		s[i] = if owned[id] then "1" else "0"
	end
	return table.concat(s)
end

return Builder
