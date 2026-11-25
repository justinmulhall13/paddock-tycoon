--!nocheck
-- Offline check that the track dressing never stands on a buy pad, under the mock runtime. Run
-- from the repo root:
--   python3 tools/lib/islandbundle.py tools/test_trackside_pads.luau && luau build/test_trackside_pads.luau
-- tools/test_progress.luau checks the pad layout without Builder's structure spots (they need
-- Roblox types); this one runs Config/Land.padLayout with the real spots (Build/Builder, on a
-- north and a south plot) at every track tier and builds the track layers (Build/TrackLayers,
-- Build/Trackside, Build/YardLights) for every pad that can show: everything the tier allows is
-- owned except the pad's own item and whatever needs it. Fails when
--   * a fixed pad home (trusted: Land.padLayout keeps no other check on it) stands on a structure
--     spot (the pad's rim inside the spot's footprint, plus a stud), or
--   * a part that stands up off the ground (top above 0.5, under 0.95 transparent; the armco's
--     rails count though they do not collide) reaches inside a pad's rim (radius 4).
local Builder = REQ("src/server/Build/Builder")
local layers = {}
Builder.register = function(list)
	for _, l in list do
		table.insert(layers, l)
	end
end
REQ("src/server/Build/TrackLayers")
REQ("src/server/Build/Trackside")
REQ("src/server/Build/YardLights")
local Teams = REQ("src/shared/Config/Teams")
local Catalog = REQ("src/shared/Config/Catalog")
local Land = REQ("src/shared/Config/Land")
local World = REQ("src/shared/Config/World")
local Progress = REQ("src/shared/Config/Progress")

local PAD_R = 4 -- buy pad radius (BuyPads PAD_D / 2)
local OVERHEAD = 7 -- parts whose underside is higher than this pass over a player's head
-- ground layers: the surface, the verge, the run-off and the gravel lie flat, the kerbs and the
-- start line are painted on
local GROUND = { Surface = true, Verge = true, Runoff = true, Gravel = true, Kerbs = true, StartLine = true }
-- Pads that stand on their own structure's spot (the structure goes up where its pad was), and
-- Clear the Junk's, gone before the chairs can be bought (Config/Land nearDirtProp).
local ON_SPOT = { t_junk = "chairs" }

-- Known overlaps outside this check's fixes so far, "tier:layer:pad": reported, not failed.
-- Remove an entry once it is fixed (the run then says it no longer happens).
local KNOWN = {
	["0:Barriers:t_startline"] = "Dirt Track hay bales by the start line pad",
	["0:Barriers:t_kart"] = "Dirt Track hay bales by the start line pad",
	["0:Barriers:v_RustyBike"] = "Dirt Track hay bales by the Rusty Roadster's pad",
	["0:DirtDressing:l_west"] = "the broken picket fence by the West Lot's pad",
	["1:Barriers:t_sign1"] = "the sponsor sign's pad on its spot, beside the tyre wall",
	["2:Barriers:t_sign1"] = "the sponsor sign's pad on its spot, beside the armco",
	["3:Barriers:t_sign1"] = "the sponsor sign's pad on its spot, beside the foam barrier",
	["4:Barriers:t_sign1"] = "the sponsor sign's pad on its spot, beside the foam barrier",
	["3:PitLane:t_chairs"] = "the Folding Chairs' pad on its spot, on the pit lane's edge",
}
local knownSeen = {}

local failures = 0
local function fail(fmt, ...)
	failures += 1
	if failures <= 60 then
		print("FAIL  " .. string.format(fmt, ...))
	end
end

-- Items that need `id`, directly or through a chain.
local function needs(it, id, memo)
	if memo[it.id] ~= nil then
		return memo[it.id]
	end
	memo[it.id] = false
	for _, r in it.requires do
		if r == id or needs(Catalog.ById[r], id, memo) then
			memo[it.id] = true
			return true
		end
	end
	return false
end

-- What a plot owns at a track tier, at the least HQ that tier needs: every item whose
-- requirements stay on this tier or below and need no higher HQ stage than the tier's own upgrade.
local function ownedFor(tier)
	local memo = {}
	local function top(id) -- highest track tier, highest HQ stage on the way to id
		local hit = memo[id]
		if hit then
			return hit[1], hit[2]
		end
		memo[id] = { 99, 99 }
		local it = Catalog.ById[id]
		local t, s = it.effects.trackTier or 0, it.effects.facilityStage or 0
		for _, r in it.requires do
			local rt, rs = top(r)
			t, s = math.max(t, rt), math.max(s, rs)
		end
		memo[id] = { t, s }
		return t, s
	end
	local need = 0
	for _, it in Catalog.Items do
		if it.effects.trackTier == tier then
			local _, s = top(it.id)
			need = math.max(need, s)
		end
	end
	local owned = {}
	for _, it in Catalog.Items do
		local t, s = top(it.id)
		if t <= tier and s <= need then
			owned[it.id] = true
		end
	end
	return owned
end

local function spotRects(plot, tier)
	local out = {}
	for key, s in Builder.spots(plot, tier) do
		local cf = plot.origin:ToObjectSpace(s.cframe)
		local p, rv = cf.Position, cf.RightVector
		out[key] = { x = p.X, z = p.Z, ax = rv.X, az = rv.Z, hl = s.length / 2, hd = s.depth / 2 }
	end
	return out
end

-- How far a pad's centre is from a spot's footprint (0 inside).
local function spotDist(s, x, z)
	local dx, dz = x - s.x, z - s.z
	local along = math.abs(dx * s.ax + dz * s.az) - s.hl
	local across = math.abs(-dx * s.az + dz * s.ax) - s.hd
	return math.sqrt(math.max(along, 0) ^ 2 + math.max(across, 0) ^ 2)
end

for _, plotIndex in { 1, 4 } do
	local ps = World.Plots[plotIndex]
	local origin = CFrame.new(ps.x, World.GROUND_Y, ps.z) * CFrame.Angles(0, math.rad(ps.yaw), 0)
	for tier = 0, 4 do
		local owned = ownedFor(tier)
		local plot = { index = plotIndex, model = Instance.new("Model"), origin = origin, team = Teams.List[plotIndex] }
		local base = Builder.makeCtx(plot, owned, 0)
		assert(base.tier == tier, ("t%d built as t%d"):format(tier, base.tier))
		local stage = base.derived.facilityStage
		local rects = spotRects(plot, tier)
		local layout = Land.padLayout({ tier = tier, stage = stage, spots = rects })
		local pads = {}
		for id, p in layout.items do
			if (p.y or 0) < 1 then -- pads on upper floors are Build/Facility's (tools/test_facility)
				table.insert(pads, { id = id, x = p.x, z = p.z })
			end
		end
		table.sort(pads, function(a, b)
			return a.id < b.id
		end)

		-- 1. fixed homes against the structure spots (every pad: a spot is staked out whether or not
		-- its structure is bought, and the generic pads keep PAD_R + 3 off them already)
		for _, pd in pads do
			for key, s in rects do
				local d = spotDist(s, pd.x, pd.z)
				local own = (math.abs(s.x - pd.x) < 0.01 and math.abs(s.z - pd.z) < 0.01) or (tier == 0 and ON_SPOT[pd.id] == key)
				if d < PAD_R + 1 and not own then
					fail("plot %d t%d: the %s pad at (%.1f, %.1f) stands on the %s spot (rim %.1f inside it)", plotIndex, tier, pd.id, pd.x, pd.z, key, PAD_R + 1 - d)
				end
			end
		end

		-- 2. the built layers against the pads that can show
		local cache = {}
		local function partsOf(l, ctx)
			local sig = l.signature(ctx)
			if not sig or GROUND[l.name] then
				return {}
			end
			local hit = cache[l.name .. "|" .. sig]
			if hit then
				return hit
			end
			local m = Instance.new("Model")
			l.build(ctx, m)
			local out = {}
			for _, d in m:GetDescendants() do
				if d:IsA("BasePart") and d.Transparency < 0.95 then
					local cf = origin:ToObjectSpace(d.CFrame)
					local hy = (math.abs(cf.UpVector.Y) * d.Size.Y + math.abs(cf.RightVector.Y) * d.Size.X + math.abs(cf.LookVector.Y) * d.Size.Z) / 2
					-- (a slab under 0.7 thick is ground: the pit lane, its lines and boxes)
					if hy >= 0.35 and cf.Position.Y + hy > 0.5 and cf.Position.Y - hy < OVERHEAD then
						table.insert(out, { name = d.Name, cf = cf, size = d.Size })
					end
				end
			end
			m:Destroy()
			cache[l.name .. "|" .. sig] = out
			return out
		end
		for _, pd in pads do
			local mine = table.clone(owned)
			local memo = {}
			for _, other in Catalog.Items do
				if other.id == pd.id or needs(other, pd.id, memo) then
					mine[other.id] = nil
				end
			end
			local d0 = Progress.derive(mine)
			if Catalog.ById[pd.id] and d0.trackTier == tier then
				-- the layout of the stage this pad shows at (selling an HQ stage is a stage lower)
				local at = Land.padLayout({ tier = tier, stage = d0.facilityStage, spots = rects }).items[pd.id]
				if at and (at.y or 0) < 1 then
					local ctx = Builder.makeCtx(plot, mine, 0)
					for _, l in layers do
						for _, p in partsOf(l, ctx) do
							local lp = p.cf:PointToObjectSpace(Vector3.new(at.x, p.cf.Position.Y, at.z))
							local dx = math.max(math.abs(lp.X) - p.size.X / 2, 0)
							local dy = math.max(math.abs(lp.Y) - p.size.Y / 2, 0)
							local dz = math.max(math.abs(lp.Z) - p.size.Z / 2, 0)
							local d = math.sqrt(dx * dx + dy * dy + dz * dz)
							local key = ("%d:%s:%s"):format(tier, l.name, pd.id)
							if d < PAD_R and KNOWN[key] then
								knownSeen[key] = true
							elseif d < PAD_R then
								fail("plot %d t%d: %s part %s reaches %.1f from the %s pad's centre at (%.1f, %.1f)", plotIndex, tier, l.name, p.name, d, pd.id, at.x, at.z)
							end
						end
					end
				end
			end
		end
	end
end
local keys = {}
for key in KNOWN do
	table.insert(keys, key)
end
table.sort(keys)
for _, key in keys do
	print(("%s  %s (%s)"):format(if knownSeen[key] then "known" else "GONE ", key, KNOWN[key]))
end
if failures > 0 then
	error(failures .. " failure(s)")
end
print("test_trackside_pads: all checks passed")
