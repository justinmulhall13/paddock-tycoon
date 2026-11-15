--!strict
-- Racing surface and everything that hugs it: start line, kerbs, cones, junk, run-off,
-- gravel and barriers. Surfaces are exact triangle strips that tile edge-to-edge (no overlaps,
-- so nothing z-fights); raised details sit on top with a real height step.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CollectionService = game:GetService("CollectionService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local World = require(Shared.Config.World)
local Palette = require(script.Parent.Palette)
local Placement = require(script.Parent.Placement)
local Builder = require(script.Parent.Builder)

local KERB_W = 2.5
local RUNOFF_W = 9 -- kerb edge -> barrier line on the outside of corners
local STRAIGHT_BARRIER = 5 -- track edge -> barrier on straights
local LINE_W = 0.8
local THICK = 1.0
local PIT_HALF_SPAN = 150 -- pit lane runs local X -150..150 beside the main straight

type Analysis = {
	n: number,
	corner: { boolean }, -- kerb-worthy corner at frame i
	weight: { number }, -- 0..1 smoothed "cornerness"
	outside: { number }, -- +1/-1 side that is the outside of the bend
	grid: any,
}

local analysisCache: { [any]: Analysis } = {}

local function analyze(ctx: Builder.Ctx): Analysis
	local path = ctx.path
	local hit = analysisCache[path]
	if hit then
		return hit
	end
	local frames = path.frames
	local n = #frames
	local smooth = table.create(n, 0)
	for i = 1, n do
		local s = 0
		for o = -2, 2 do
			s += frames[((i - 1 + o) % n) + 1].curvature
		end
		smooth[i] = s / 5
	end
	local raw = table.create(n, false)
	for i = 1, n do
		raw[i] = math.abs(smooth[i]) > 1 / 95
	end
	local corner = table.create(n, false)
	local weight = table.create(n, 0)
	local outside = table.create(n, 1)
	for i = 1, n do
		local c = false
		for o = -2, 2 do
			if raw[((i - 1 + o) % n) + 1] then
				c = true
			end
		end
		corner[i] = c
		local w = 0
		for o = -6, 6 do
			if raw[((i - 1 + o) % n) + 1] then
				w = math.max(w, 1 - math.abs(o) / 7)
			end
		end
		weight[i] = w
		-- outside of the bend: opposite to the turn direction (+curvature = turning right)
		local sgn = 0
		for o = -6, 6 do
			sgn += smooth[((i - 1 + o) % n) + 1]
		end
		outside[i] = if sgn > 0 then -1 else 1
	end
	local a: Analysis = { n = n, corner = corner, weight = weight, outside = outside, grid = Placement.buildGrid(frames) }
	analysisCache[path] = a
	return a
end

local function inPlot(ctx: Builder.Ctx, p: Vector3, margin: number): boolean
	local l = ctx.origin:PointToObjectSpace(p)
	return math.abs(l.X) < World.PLOT_SIZE_X / 2 - margin and math.abs(l.Z) < World.PLOT_SIZE_Z / 2 - margin
end

-- True when a point `off` studs from frame i is not closer to some other part of the lap.
local function clear(ctx: Builder.Ctx, a: Analysis, i: number, off: number): boolean
	local f = ctx.path.frames[i]
	local p = f.position + f.right * off
	return Placement.distToTrack(a.grid, p, math.abs(off) + 8) >= math.abs(off) - 1.2 and inPlot(ctx, p, 3)
end

-- Exact quad between two frames' lateral offsets.
local function strip(parent: Instance, fa: any, fb: any, o1: number, o2: number, h: number, thick: number, props: Geometry.PartProps)
	local lift = Vector3.new(0, h, 0)
	Geometry.quad(
		parent,
		fa.position + fa.right * o1 + lift,
		fa.position + fa.right * o2 + lift,
		fb.position + fb.right * o2 + lift,
		fb.position + fb.right * o1 + lift,
		thick,
		props
	)
end

local function lerpFrame(fa: any, fb: any, u: number): any
	return {
		position = fa.position:Lerp(fb.position, u),
		right = fa.right:Lerp(fb.right, u).Unit,
		forward = fa.forward:Lerp(fb.forward, u).Unit,
	}
end

local function surfaceProps(ctx: Builder.Ctx): (Geometry.PartProps, Geometry.PartProps)
	local surface = ctx.path.track.surface
	if surface == "Dirt" then
		return { Color = Palette.Dirt, Material = Enum.Material.Ground, Name = "Surface" },
			{ Color = Palette.DirtDark, Material = Enum.Material.Ground, Name = "Edge" }
	elseif surface == "CrackedAsphalt" then
		return { Color = Palette.AsphaltOld, Material = Enum.Material.Asphalt, Name = "Surface" },
			{ Color = Palette.LineOld, Material = Enum.Material.Concrete, Name = "Line" }
	end
	return { Color = Palette.Asphalt, Material = Enum.Material.Asphalt, Name = "Surface" },
		{ Color = Palette.Line, Material = Enum.Material.SmoothPlastic, Name = "Line" }
end

-- Cross-section of the racing surface between two frames.
local function section(ctx: Builder.Ctx, parent: Instance, fa: any, fb: any)
	local hw = ctx.path.track.width / 2
	local main, edge = surfaceProps(ctx)
	local ew = if ctx.path.track.surface == "Dirt" then 1.5 else LINE_W
	strip(parent, fa, fb, -hw + ew, hw - ew, 0, THICK, main)
	strip(parent, fa, fb, -hw, -hw + ew, 0, THICK, edge)
	strip(parent, fa, fb, hw - ew, hw, 0, THICK, edge)
end

local function surface(ctx: Builder.Ctx, m: Model)
	local frames = ctx.path.frames
	local keep = ctx.keep
	-- every kept segment except the last one (frame n -> frame 1 is the start strip)
	local n = #frames
	local idx = table.clone(keep)
	if idx[#idx] ~= n then
		table.insert(idx, n)
	end
	for j = 1, #idx - 1 do
		section(ctx, m, frames[idx[j]], frames[idx[j + 1]])
		if j % 40 == 0 then
			task.wait()
		end
	end
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			p:SetAttribute("Surface", ctx.path.track.surface)
		end
	end
end

local function startLine(ctx: Builder.Ctx, m: Model)
	local frames = ctx.path.frames
	local fa, fb = frames[#frames], frames[1]
	local hw = ctx.path.track.width / 2
	local main, edge = surfaceProps(ctx)
	if ctx.owned.t_startline then
		-- chequered band: two rows across the full width
		local cols = math.max(4, math.floor(ctx.path.track.width / 2))
		local cw = ctx.path.track.width / cols
		for row = 0, 1 do
			local f1, f2 = lerpFrame(fa, fb, row * 0.5), lerpFrame(fa, fb, row * 0.5 + 0.5)
			for c = 0, cols - 1 do
				local black = (c + row) % 2 == 0
				strip(m, f1, f2, -hw + c * cw, -hw + (c + 1) * cw, 0, THICK, {
					Color = if black then Palette.Black else Palette.White,
					Material = Enum.Material.SmoothPlastic,
					Name = "Chequer",
				})
			end
		end
	else
		-- plain surface with a chalk line across the middle
		local a, b = lerpFrame(fa, fb, 0.42), lerpFrame(fa, fb, 0.58)
		section(ctx, m, fa, a)
		section(ctx, m, b, fb)
		local ew = if ctx.path.track.surface == "Dirt" then 1.5 else LINE_W
		strip(m, a, b, -hw + ew, hw - ew, 0, THICK, {
			Color = if ctx.path.track.surface == "Dirt" then Palette.LineOld else Palette.Line,
			Material = Enum.Material.Concrete,
			Name = "Chalk",
		})
		strip(m, a, b, -hw, -hw + ew, 0, THICK, edge)
		strip(m, a, b, hw - ew, hw, 0, THICK, edge)
		local _ = main
	end
	-- start posts either side of the line (the start-light gantry replaces them)
	for _, side in if ctx.owned.t_lights then {} else { -1, 1 } do
		local p = fb.position + fb.right * side * (hw + 2.5)
		local base = Vector3.new(p.X, 0, p.Z)
		if ctx.owned.t_startline then
			Geometry.part(m, Vector3.new(0.6, 6, 0.6), CFrame.new(base + Vector3.new(0, 3, 0)), {
				Color = Palette.White,
				Material = Enum.Material.SmoothPlastic,
				Name = "Post",
			})
			Geometry.part(m, Vector3.new(0.2, 2, 2.6), CFrame.lookAt(base + Vector3.new(0, 4.9, 0), base + Vector3.new(0, 4.9, 0) + fb.right), {
				Color = ctx.colors.primary,
				Material = Enum.Material.SmoothPlastic,
				CanCollide = false,
				Name = "Flag",
			})
		else
			Geometry.part(m, Vector3.new(0.4, 4, 0.4), CFrame.new(base + Vector3.new(0, 2, 0)), {
				Color = Palette.Wood,
				Material = Enum.Material.Wood,
				Name = "Stick",
			})
		end
	end
end

local function kerbs(ctx: Builder.Ctx, m: Model)
	local a = analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local n = #frames
	for i = 1, n - 1 do
		if a.corner[i] and a.corner[i + 1] then
			local color = if i % 2 == 0 then Palette.KerbRed else Palette.KerbWhite
			for _, side in { -1, 1 } do
				local o1, o2 = side * hw, side * (hw + KERB_W)
				if clear(ctx, a, i, o2) and clear(ctx, a, i + 1, o2) then
					strip(m, frames[i], frames[i + 1], o1, o2, 0.12, THICK, {
						Color = color,
						Material = Enum.Material.SmoothPlastic,
						Name = "Kerb",
					})
				end
			end
		end
		if i % 60 == 0 then
			task.wait()
		end
	end
end

local function cone(parent: Instance, base: Vector3)
	local up = CFrame.Angles(0, 0, math.rad(90))
	Geometry.part(parent, Vector3.new(1.4, 0.2, 1.4), CFrame.new(base + Vector3.new(0, 0.1, 0)), {
		Color = Palette.Black,
		Material = Enum.Material.Plastic,
		Name = "ConeBase",
	})
	Geometry.cylinder(parent, 0.7, 1.05, CFrame.new(base + Vector3.new(0, 0.55, 0)) * up, {
		Color = Palette.Orange,
		Material = Enum.Material.Plastic,
		Name = "Cone",
	})
	Geometry.cylinder(parent, 0.35, 0.78, CFrame.new(base + Vector3.new(0, 1.07, 0)) * up, {
		Color = Palette.White,
		Material = Enum.Material.Plastic,
		Name = "Cone",
	})
	Geometry.cylinder(parent, 0.5, 0.5, CFrame.new(base + Vector3.new(0, 1.49, 0)) * up, {
		Color = Palette.Orange,
		Material = Enum.Material.Plastic,
		Name = "Cone",
	})
end

local function cones(ctx: Builder.Ctx, m: Model)
	local a = analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local n = #frames
	local i = 1
	while i <= n do
		if a.corner[i] then
			local j = i
			while j < n and a.corner[j + 1] do
				j += 1
			end
			local apex = (i + j) // 2
			local inside = -a.outside[apex]
			for _, o in { -3, 0, 3 } do
				local k = ((apex - 1 + o) % n) + 1
				local f = frames[k]
				local p = f.position + f.right * inside * (hw + 1.2)
				if clear(ctx, a, k, inside * (hw + 1.2)) then
					cone(m, Vector3.new(p.X, 0, p.Z))
				end
			end
			i = j + 1
		else
			i += 1
		end
	end
end

-- Junk littering the start site until "Clear the Junk" is bought.
local function junk(ctx: Builder.Ctx, m: Model)
	local a = analyze(ctx)
	local rng = ctx.rng
	local hw = ctx.path.track.width / 2
	local placed = 0
	local tries = 0
	while placed < 18 and tries < 400 do
		tries += 1
		local lx = rng:NextNumber(-110, 110)
		local lz = rng:NextNumber(-158, -40)
		local p = ctx.W(lx, 0, lz)
		if Placement.distToTrack(a.grid, p, 60) > hw + 5 then
			placed += 1
			local yaw = rng:NextNumber(0, 360)
			local cf = CFrame.new(p) * CFrame.Angles(0, math.rad(yaw), 0)
			local kind = placed % 4
			if kind == 0 then
				for t = 0, 2 do -- pile of tyres lying flat
					Geometry.cylinder(m, 0.9, 2.6, cf * CFrame.new(rng:NextNumber(-0.3, 0.3), 0.45 + t * 0.9, 0) * CFrame.Angles(0, 0, math.rad(90)), {
						Color = Palette.Tyre,
						Material = Enum.Material.Rubber,
						Name = "ScrapTyre",
					})
				end
			elseif kind == 1 then -- rusty barrels
				for b = 0, 1 do
					Geometry.cylinder(m, 3, 2, cf * CFrame.new(b * 2.2, 1.5, 0) * CFrame.Angles(0, 0, math.rad(90)), {
						Color = Color3.fromRGB(128, 70, 40),
						Material = Enum.Material.CorrodedMetal,
						Name = "Barrel",
					})
				end
			elseif kind == 2 then -- bin bags
				for b = 0, 2 do
					Geometry.ball(m, 1.8, cf * CFrame.new(b * 1.5 - 1.5, 0.8, rng:NextNumber(-0.5, 0.5)), {
						Color = Color3.fromRGB(30, 32, 34),
						Material = Enum.Material.Plastic,
						Name = "BinBag",
					})
				end
			else -- broken pallet
				for s = 0, 3 do
					Geometry.part(m, Vector3.new(4, 0.25, 0.8), cf * CFrame.new(0, 0.6, s * 1.05 - 1.6) * CFrame.Angles(0, 0, math.rad(s == 2 and 8 or 0)), {
						Color = Palette.WoodDark,
						Material = Enum.Material.WoodPlanks,
						Name = "Pallet",
					})
				end
				for s = -1, 1 do
					Geometry.part(m, Vector3.new(0.6, 0.5, 4.2), cf * CFrame.new(s * 1.7, 0.25, 0), {
						Color = Palette.WoodDark,
						Material = Enum.Material.Wood,
						Name = "Pallet",
					})
				end
			end
		end
	end
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			p.CanCollide = false
		end
	end
end

-- Outside-of-corner bands: run-off paint (stripes every 8 studs) and/or gravel (one strip per
-- decimated segment). Both stop where another part of the lap gets too close.
local function runoffBands(ctx: Builder.Ctx, m: Model, gravel: boolean)
	local a = analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local n = #frames
	local hasRunoff = ctx.owned.t_runoff == true
	local hasGravel = ctx.owned.t_gravel == true
	local inner = hw + KERB_W
	local outer = hw + KERB_W + RUNOFF_W - 0.5
	local split = if hasRunoff and hasGravel then hw + KERB_W + 3 else (if hasRunoff then outer else inner)
	local function band(i: number, j: number, o1: number, o2: number, props: Geometry.PartProps, h: number)
		local side = a.outside[i]
		if a.outside[j] ~= side then
			return
		end
		if not (clear(ctx, a, i, side * outer) and clear(ctx, a, j, side * outer)) then
			return
		end
		local x1, x2 = side * o1, side * o2
		strip(m, frames[i], frames[j], math.min(x1, x2), math.max(x1, x2), h, THICK, props)
	end
	if gravel then
		local keep = ctx.keep
		for k = 1, #keep do
			local i, j = keep[k], keep[(k % #keep) + 1]
			if j > i and a.weight[i] > 0.45 and a.weight[j] > 0.45 then
				-- split long decimated segments that span the corner boundary
				band(i, j, split, outer, { Color = Palette.Gravel, Material = Enum.Material.Pebble, Name = "Gravel" }, -0.15)
			end
		end
	else
		for i = 1, n - 2, 2 do
			if a.weight[i] > 0.45 and a.weight[i + 2] > 0.45 then
				band(i, i + 2, inner, split, {
					Color = if (i // 2) % 2 == 0 then Palette.RunoffBlue else Palette.KerbRed,
					Material = Enum.Material.Asphalt,
					Name = "Runoff",
				}, 0)
			end
		end
	end
end

-- Barrier line. Corner treatment = best of foam > tyre wall > hay; armco runs the whole lap.
local function barrierOffset(a: Analysis, hw: number, i: number, side: number): number
	local w = if side == a.outside[i] then a.weight[i] else 0
	return hw + STRAIGHT_BARRIER + (KERB_W + RUNOFF_W - STRAIGHT_BARRIER + 0.5) * w
end

-- How far inboard of the barrier line each kind's track face sits; its collider's face goes there.
local BARRIER_FACE: { [string]: number } = { armco = 0.23, hay = 1.1, foam = 1.3, tyre = 2.15 }
local RAMP_LEN = 4 -- studs of armco the wedge into a deeper corner barrier covers

-- Invisible car stop whose track-side face runs q1 -> q2 (`out` points away from the track).
local function collider(parent: Instance, q1: Vector3, q2: Vector3, out: Vector3, height: number)
	local d = Vector3.new(q2.X - q1.X, 0, q2.Z - q1.Z)
	local len = d.Magnitude
	if len < 0.1 then
		return
	end
	local back = d.Unit:Cross(Vector3.yAxis)
	if back:Dot(out) < 0 then
		back = -back
	end
	local mid = (q1 + q2) / 2
	local base = Vector3.new(mid.X, height / 2, mid.Z) + back * 0.8
	Geometry.part(parent, Vector3.new(1.6, height, len + 0.6), CFrame.lookAt(base, base + d), {
		Transparency = 1,
		CastShadow = false,
		CanQuery = false,
		CollisionGroup = "CarBarrier",
		Name = "Collider",
	})
end

local function barriers(ctx: Builder.Ctx, m: Model)
	local a = analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local n = #frames
	local o = ctx.owned
	local cornerType = if o.t_foam then "foam" elseif o.t_tyrewall then "tyre" elseif o.t_hay then "hay" else nil
	local armco = o.t_armco == true
	local pitGap = o.t_pitlane == true and ctx.tier >= 3
	local fence = o.t_fence == true
	local nightrig = o.t_nightrig == true
	local visual = Instance.new("Model")
	visual.Name = "Visual"
	local colliders = Instance.new("Model")
	colliders.Name = "Colliders"
	local STEP = 2 -- frames per barrier segment (8 studs)

	type Seg = { kind: string, p1: Vector3, p2: Vector3, right: Vector3, i: number }
	for side = -1, 1, 2 do
		-- 1) segments
		local segs: { Seg } = {}
		for i = 1, n, STEP do
			local jj = ((math.min(i + STEP, n + 1) - 1) % n) + 1
			local isCorner = side == a.outside[i] and a.weight[i] > 0.45
			local kind = if isCorner and cornerType then cornerType elseif armco then "armco" else nil
			if kind and pitGap and side == -1 then
				local l = ctx.origin:PointToObjectSpace(frames[i].position)
				if l.Z < -100 and math.abs(l.X) < PIT_HALF_SPAN + 18 then
					kind = nil -- the pit wall replaces the barrier here
				end
			end
			if kind then
				local off1 = barrierOffset(a, hw, i, side)
				local off2 = barrierOffset(a, hw, jj, side)
				if clear(ctx, a, i, side * off1) and clear(ctx, a, jj, side * off2) then
					local fa, fb = frames[i], frames[jj]
					local p1 = fa.position + fa.right * side * off1
					local p2 = fb.position + fb.right * side * off2
					table.insert(segs, {
						kind = kind,
						p1 = Vector3.new(p1.X, 0, p1.Z),
						p2 = Vector3.new(p2.X, 0, p2.Z),
						right = fa.right * side,
						i = i,
					})
				end
			end
		end
		-- 2) merge collinear neighbours of the same kind (armco/hay/foam rails become long parts)
		local runs: { Seg } = {}
		for _, sg in segs do
			local last = runs[#runs]
			if last and last.kind == sg.kind and sg.kind ~= "tyre" and sg.kind ~= "foam"
				and (last.p2 - sg.p1).Magnitude < 0.05
				and (last.p2 - last.p1).Unit:Dot((sg.p2 - sg.p1).Unit) > 0.99985 then
				last.p2 = sg.p2
			else
				table.insert(runs, table.clone(sg))
			end
		end
		-- 3) build
		-- fence posts from neighbouring runs can land on (almost) the same spot; keep one
		-- (tight inside bends make very short runs whose posts would bunch up)
		local function spacer(minGap: number): (Vector3) -> boolean
			local cells: { [string]: { Vector3 } } = {}
			return function(pp: Vector3): boolean
				local cx, cz = math.floor(pp.X / minGap), math.floor(pp.Z / minGap)
				for dx = -1, 1 do
					for dz = -1, 1 do
						for _, q in cells[(cx + dx) .. "," .. (cz + dz)] or {} do
							if (Vector3.new(q.X, 0, q.Z) - Vector3.new(pp.X, 0, pp.Z)).Magnitude < minGap then
								return false
							end
						end
					end
				end
				local key = cx .. "," .. cz
				cells[key] = cells[key] or {}
				table.insert(cells[key], pp)
				return true
			end
		end
		local postFree = spacer(3)
		local armcoFree = spacer(3)
		for ri, r in runs do
			local dir = r.p2 - r.p1
			local len = dir.Magnitude
			if len > 0.5 then
				local mid = (r.p1 + r.p2) / 2
				local face = CFrame.lookAt(mid, mid + dir) -- Z along the run
				-- neighbouring runs overlap at bends; alternate section sizes so their faces never coincide
				local fat = ri % 2 == 0
				if r.kind == "armco" then
					for _, h in { 1.15, 2.05 } do
						-- fat sections sit 0.1 higher so tops/bottoms never coincide with thin ones
						Geometry.part(visual, if fat then Vector3.new(0.45, 0.85, len + 0.3) else Vector3.new(0.25, 0.85, len + 0.3), face + Vector3.new(0, if fat then h + 0.1 else h, 0), {
							Color = Palette.Steel,
							Material = Enum.Material.DiamondPlate,
							CanCollide = false,
							Name = "Rail",
						})
					end
					local posts = math.max(1, math.floor(len / 10 + 0.5))
					for k = 0, posts - 1 do
						local pp = r.p1:Lerp(r.p2, k / posts) + r.right * 0.35 -- behind the rails
						if armcoFree(pp) then
							Geometry.part(visual, Vector3.new(0.35, 2.6, 0.35), CFrame.new(pp.X, 1.3, pp.Z), {
								Color = Palette.SteelDark,
								Material = Enum.Material.Metal,
								CanCollide = false,
								Name = "Post",
							})
						end
					end
				elseif r.kind == "hay" then
					local bales = math.max(1, math.floor(len / 4))
					for k = 0, bales - 1 do
						local c = r.p1:Lerp(r.p2, (k + 0.5) / bales)
						Geometry.part(visual, Vector3.new(2.2, 1.9, len / bales - 0.4), CFrame.lookAt(c, c + dir) + Vector3.new(0, 0.95, 0), {
							Color = Palette.Hay,
							Material = Enum.Material.Sand,
							CanCollide = false,
							Name = "Hay",
						})
					end
				elseif r.kind == "tyre" then
					local count = math.max(1, math.floor(len / 2.6))
					for t = 0, count - 1 do
						local c = r.p1:Lerp(r.p2, (t + 0.5) / count) - r.right * 0.9
						for h = 0, 1 do
							Geometry.cylinder(visual, 1.05, 2.5, CFrame.new(c.X, 0.55 + h * 1.08, c.Z) * CFrame.Angles(0, 0, math.rad(90)), {
								Color = Palette.Tyre,
								Material = Enum.Material.Rubber,
								CanCollide = false,
								Name = "Tyre",
							})
						end
					end
					local beltPos = mid + r.right * 0.45
					Geometry.part(visual, Vector3.new(0.3, 2.1, len + 0.3), CFrame.lookAt(beltPos, beltPos + dir) + Vector3.new(0, 1.15, 0), {
						Color = ctx.colors.primary,
						Material = Enum.Material.Rubber,
						CanCollide = false,
						Name = "Belt",
					})
				elseif r.kind == "foam" then
					local alt = (r.i // STEP) % 2 == 0
					local fh = if alt then 2.5 else 2.7
					Geometry.part(visual, Vector3.new(2.6, fh, len - 0.25), face + Vector3.new(0, fh / 2, 0), {
						Color = if alt then ctx.colors.primary else ctx.colors.secondary,
						Material = Enum.Material.SmoothPlastic,
						CanCollide = false,
						Name = "Foam",
					})
				end
				if fence then
					local fp1, fp2 = r.p1 + r.right * 1.8, r.p2 + r.right * 1.8
					local fmid = (fp1 + fp2) / 2
					local fface = CFrame.lookAt(fmid, fmid + dir)
					Geometry.part(visual, Vector3.new(0.1, 6.5, len), fface + Vector3.new(0, 5.85, 0), {
						Color = Palette.SteelDark,
						Material = Enum.Material.Metal,
						Transparency = 0.8,
						CanCollide = false,
						CastShadow = false,
						Name = "CatchMesh",
					})
					-- exact-length top rail; every joint has a post whose cap hides the mitre
					Geometry.part(visual, Vector3.new(0.25, 0.25, len), fface + Vector3.new(0, 9.2, 0), {
						Color = Palette.SteelDark,
						Material = Enum.Material.Metal,
						CanCollide = false,
						Name = "CatchRail",
					})
					local posts = math.max(1, math.floor(len / 8 + 0.5))
					for k = 0, posts do
						local pp = fp1:Lerp(fp2, k / posts)
						if postFree(pp) then
							Geometry.part(visual, Vector3.new(0.35, 9.4, 0.35), CFrame.new(pp.X, 4.7, pp.Z), {
								Color = Palette.SteelDark,
								Material = Enum.Material.Metal,
								CanCollide = false,
								Name = "CatchPost",
							})
							Geometry.part(visual, Vector3.new(0.45, 0.45, 0.45), CFrame.new(pp.X, 9.2, pp.Z), {
								Color = Palette.SteelDark,
								Material = Enum.Material.Metal,
								CanCollide = false,
								Name = "PostCap",
							})
						end
					end
				end
				if nightrig then
					local led = Geometry.part(visual, if fat then Vector3.new(0.55, 0.55, len + 0.2) else Vector3.new(0.35, 0.35, len + 0.2), face + Vector3.new(0, 2.68, 0), {
						Color = ctx.colors.accent,
						Material = Enum.Material.Neon,
						CanCollide = false,
						CastShadow = false,
						Name = "NightLED",
					})
					CollectionService:AddTag(led, "NightNeon")
				end
				local inset = BARRIER_FACE[r.kind]
				collider(colliders, r.p1 - r.right * inset, r.p2 - r.right * inset, r.right, 4)
				local prev = runs[ri - 1]
				if prev and prev.kind == "armco" and r.kind ~= "armco" and (prev.p2 - r.p1).Magnitude < 0.05 then
					-- armco into a deeper corner barrier: a short wedge over the rails' last few studs
					-- turns a car sliding along them in, instead of snagging on this run's end (it
					-- stops a car just short of the rails there; it never lets one into the tyres)
					local back = prev.p2 - prev.p1
					local rampLen = math.min(RAMP_LEN, back.Magnitude)
					if rampLen > 0.5 then
						local w0 = r.p1 - back.Unit * rampLen - prev.right * BARRIER_FACE.armco
						collider(colliders, w0, r.p1 - r.right * inset, prev.right, 4)
					end
				end
			end
		end
		task.wait()
	end
	visual.Parent = m
	colliders.Parent = m
end

local function tierSig(ctx: Builder.Ctx): string
	return "t" .. ctx.tier
end

Builder.register({
	{
		name = "Surface",
		signature = function(ctx)
			return tierSig(ctx) .. "v2"
		end,
		build = surface,
	},
	{
		name = "StartLine",
		signature = function(ctx)
			return tierSig(ctx) .. Builder.flags(ctx.owned, { "t_startline", "t_lights" })
		end,
		build = startLine,
	},
	{
		name = "Kerbs",
		signature = function(ctx)
			return if ctx.owned.t_kerbs then tierSig(ctx) else nil
		end,
		build = kerbs,
	},
	{
		name = "Cones",
		signature = function(ctx)
			return if ctx.owned.t_cones and not ctx.owned.t_kerbs then tierSig(ctx) else nil
		end,
		build = cones,
	},
	{
		name = "Junk",
		signature = function(ctx)
			return if not ctx.owned.t_junk and ctx.tier == 0 then "v1" else nil
		end,
		build = junk,
	},
	{
		name = "Runoff",
		signature = function(ctx)
			return if ctx.owned.t_runoff then tierSig(ctx) .. Builder.flags(ctx.owned, { "t_gravel" }) else nil
		end,
		build = function(ctx, m)
			runoffBands(ctx, m, false)
		end,
	},
	{
		name = "Gravel",
		signature = function(ctx)
			return if ctx.owned.t_gravel then tierSig(ctx) .. Builder.flags(ctx.owned, { "t_runoff" }) else nil
		end,
		build = function(ctx, m)
			runoffBands(ctx, m, true)
		end,
	},
	{
		name = "Barriers",
		signature = function(ctx)
			local f = Builder.flags(ctx.owned, { "t_hay", "t_tyrewall", "t_armco", "t_foam" })
			if f == "0000" then
				return nil
			end
			return tierSig(ctx) .. f .. Builder.flags(ctx.owned, { "t_pitlane", "t_fence", "t_nightrig" })
		end,
		build = barriers,
	},
})

return {
	analyze = analyze,
	barrierOffset = barrierOffset,
	clear = clear,
	inPlot = inPlot,
	PIT_HALF_SPAN = PIT_HALF_SPAN,
	STRAIGHT_BARRIER = STRAIGHT_BARRIER,
}
