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
local Decor = require(script.Parent.Decor)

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

-- Decoration props: never collides, never blocks a raycast or a touch.
local function deco(color: Color3, material: Enum.Material, name: string, shadow: boolean?): Geometry.PartProps
	return {
		Color = color,
		Material = material,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = shadow == true,
		Name = name,
	}
end

-- Flat disc lying on a surface, top face at world height `top`.
local function disc(parent: Instance, x: number, z: number, d: number, top: number, thick: number, props: Geometry.PartProps): Part
	return Geometry.cylinder(parent, thick, d, CFrame.new(x, top - thick / 2, z) * CFrame.Angles(0, 0, math.rad(90)), props)
end

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z).Unit
end

-- Dirt Loop shading: + towards dry dirt, - towards damp dirt (-1..1).
local function dirtShade(s: number): Color3
	return if s >= 0 then Palette.Dirt:Lerp(Palette.DirtDry, s) else Palette.Dirt:Lerp(Palette.DirtDamp, -s)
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

-- Cross-section of the racing surface between two frames. `shade` (Dirt Loop only) tints the
-- middle {dry/damp -1..1} and each edge {0..1 towards trampled dead grass}.
local function section(ctx: Builder.Ctx, parent: Instance, fa: any, fb: any, shade: { number }?)
	local hw = ctx.path.track.width / 2
	local main, edge = surfaceProps(ctx)
	local ew = if ctx.path.track.surface == "Dirt" then 1.5 else LINE_W
	local leftEdge, rightEdge = edge, edge
	if shade then
		main = table.clone(main)
		main.Color = dirtShade(shade[1])
		leftEdge = table.clone(edge)
		leftEdge.Color = Palette.DirtDark:Lerp(Palette.DeadGrassDark, shade[2])
		rightEdge = table.clone(edge)
		rightEdge.Color = Palette.DirtDark:Lerp(Palette.DeadGrassDark, shade[3])
	end
	strip(parent, fa, fb, -hw + ew, hw - ew, 0, THICK, main)
	strip(parent, fa, fb, -hw, -hw + ew, 0, THICK, leftEdge)
	strip(parent, fa, fb, hw - ew, hw, 0, THICK, rightEdge)
end

-- The Dirt Loop's packed dirt grips like tarmac: Ground on its own is 0.9 (Vehicle/VehicleSpecs),
-- which would cost a bike ~4 % a lap and let a Carbon Spikes sprint keep up with the Rusty
-- Roadster. Config/LapTimes assume full grip; Ground's rolling drag still applies (~1 % a lap).
local DIRT_GRIP = 1.0

local function gripDirt(m: Instance)
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") and p.Material == Enum.Material.Ground then
			p:SetAttribute("Grip", DIRT_GRIP)
		end
	end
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
	-- Dirt Loop: the dirt wanders between dry and damp stretches and the edges between bare and
	-- trampled grass (small random-walk steps, so it never reads as stripes)
	local patchy = ctx.tier == 0 and ctx.path.track.surface == "Dirt"
	local s1, s2, s3 = 0, 0.3, 0.3
	for j = 1, #idx - 1 do
		local shade: { number }? = nil
		if patchy then
			s1 = math.clamp(s1 + ctx.rng:NextNumber(-0.22, 0.22), -0.45, 0.45)
			s2 = math.clamp(s2 + ctx.rng:NextNumber(-0.25, 0.25), 0, 0.65)
			s3 = math.clamp(s3 + ctx.rng:NextNumber(-0.25, 0.25), 0, 0.65)
			shade = { s1, s2, s3 }
		end
		section(ctx, m, frames[idx[j]], frames[idx[j + 1]], shade)
		if j % 40 == 0 then
			task.wait()
		end
	end
	for _, p in m:GetDescendants() do
		if p:IsA("BasePart") then
			p:SetAttribute("Surface", ctx.path.track.surface)
		end
	end
	if ctx.path.track.surface == "Dirt" then
		gripDirt(m)
	end
end

-- Dirt Loop start line: plain dirt with a crooked hand-painted line across it, or (Painted Start
-- Line) wobbly spray-painted chequers with dirt showing between them. Paint sits 0.06 above the
-- dirt (CanCollide off) and no two dabs overlap. Leaning sticks with tape, or white-painted posts
-- with a rag flag, mark the line.
local function startLineDirt(ctx: Builder.Ctx, m: Model)
	local frames = ctx.path.frames
	local fa, fb = frames[#frames], frames[1]
	local hw = ctx.path.track.width / 2
	local rng = ctx.rng
	section(ctx, m, fa, fb, { 0.1, 0.35, 0.35 })
	gripDirt(m) -- just the section so far: the paint and posts below are not Ground
	local up = Vector3.yAxis
	-- paint dab centred `along` studs past the middle of the segment and `lat` across it
	local function dab(lat: number, along: number, w: number, len: number, yaw: number, color: Color3, name: string)
		local f = lerpFrame(fa, fb, 0.5)
		local p = f.position + f.right * lat + f.forward * along + Vector3.new(0, 0.01, 0) -- top 0.06 up
		local cf = CFrame.fromMatrix(p, f.right, up) * CFrame.Angles(0, math.rad(yaw), 0)
		Geometry.part(m, Vector3.new(len, 0.1, w), cf, deco(color, Enum.Material.SmoothPlastic, name))
	end
	local segLen = (fb.position - fa.position).Magnitude
	if ctx.owned.t_startline then
		-- 2 rows of chequers, each square smaller than its cell and a touch skewed
		local cols = math.max(4, math.floor(ctx.path.track.width / 2))
		local cw = ctx.path.track.width / cols
		local rl = segLen / 2
		for row = 0, 1 do
			for c = 0, cols - 1 do
				local black = (c + row) % 2 == 0
				local lat = -hw + (c + 0.5) * cw + rng:NextNumber(-0.04, 0.04)
				local along = (row - 0.5) * rl + rng:NextNumber(-0.04, 0.04)
				local ink = if black then Color3.fromRGB(34, 34, 36) else Palette.Paint
				dab(lat, along, rl * rng:NextNumber(0.8, 0.86), cw * rng:NextNumber(0.8, 0.86), rng:NextNumber(-3, 3), ink, "Chequer")
			end
		end
	else
		-- four brush-width dabs that wander along the line, with gaps where the paint ran out
		local x = -hw + 0.7
		local along = rng:NextNumber(-0.3, -0.1)
		while x < hw - 1.6 do
			local len = math.min(rng:NextNumber(2.6, 3.4), hw - 0.6 - x)
			dab(x + len / 2, along, rng:NextNumber(0.7, 0.95), len, rng:NextNumber(-4, 4), Palette.Paint, "Chalk")
			x += len + rng:NextNumber(0.3, 0.5)
			along = math.clamp(along + rng:NextNumber(-0.15, 0.3), -0.45, 0.45)
		end
	end
	-- start posts either side of the line
	for _, side in { -1, 1 } do
		local p = fb.position + fb.right * side * (hw + 2.5)
		local base = CFrame.fromMatrix(Vector3.new(p.X, ctx.origin.Position.Y, p.Z), flat(fb.forward), up)
		if ctx.owned.t_startline then
			-- offcut posts slapped with white paint, a rag tied to the top for a flag
			local lean = base * CFrame.Angles(math.rad(side * rng:NextNumber(1, 4)), 0, math.rad(rng:NextNumber(-4, 4)))
			Geometry.part(m, Vector3.new(0.5, 6.4, 0.5), lean * CFrame.new(0, 2.8, 0), {
				Color = Palette.Paint,
				Material = Enum.Material.Wood,
				Name = "Post",
			})
			Geometry.part(m, Vector3.new(2.3, 1.7, 0.08), lean * CFrame.new(1.4, 4.9, 0) * CFrame.Angles(0, 0, math.rad(-8)), {
				Color = ctx.colors.primary,
				Material = Enum.Material.Fabric,
				CanCollide = false,
				Name = "Flag",
			})
		else
			-- a garden stake with tape on it, and a broom handle with a rag
			local h = if side < 0 then 4.4 else 3.6
			local lean = base * CFrame.Angles(math.rad(side * rng:NextNumber(5, 11)), 0, math.rad(rng:NextNumber(-5, 5)))
			Geometry.part(m, Vector3.new(0.35, h + 0.5, 0.35), lean * CFrame.new(0, (h - 0.5) / 2, 0), {
				Color = if side < 0 then Palette.Wood else Palette.WoodDark,
				Material = Enum.Material.Wood,
				Name = "Stick",
			})
			local tie = lean * CFrame.new(0, h - 0.35, 0.2) * CFrame.Angles(math.rad(rng:NextNumber(45, 65)), 0, 0)
			Geometry.part(m, if side < 0 then Vector3.new(0.5, 0.05, 1.4) else Vector3.new(0.9, 0.06, 1.1), tie * CFrame.new(0, 0, 0.6), deco(if side < 0 then Palette.Tape else Palette.LineOld, Enum.Material.Fabric, "Tape"))
		end
	end
end

local function startLine(ctx: Builder.Ctx, m: Model)
	if ctx.tier == 0 then
		startLineDirt(ctx, m)
		return
	end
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

-- Dirt Loop cones: sun-faded and mismatched. kind 1 stands, kind 2 has been knocked flat (on the
-- rim of its base and its tip), kind 3 is a paint tin standing in for a cone.
local function oldCone(parent: Instance, base: Vector3, rng: Random, kind: number)
	local up = CFrame.Angles(0, 0, math.rad(90))
	if kind == 3 then
		local tin: Geometry.PartProps = { Color = Color3.fromRGB(176, 180, 184), Material = Enum.Material.Metal, Name = "PaintTin" }
		Geometry.cylinder(parent, 1.1, 1.0, CFrame.new(base + Vector3.new(0, 0.55, 0)) * up, tin)
		Geometry.cylinder(parent, 0.12, 1.06, CFrame.new(base + Vector3.new(0, 1.1, 0)) * up, deco(Palette.SteelDark, Enum.Material.Metal, "TinRim"))
		Geometry.cylinder(parent, 0.3, 1.03, CFrame.new(base + Vector3.new(0, 0.85, 0)) * up, deco(Palette.Orange, Enum.Material.SmoothPlastic, "PaintDrip"))
		return
	end
	local orange = Palette.Orange:Lerp(Color3.fromRGB(236, 200, 160), rng:NextNumber(0.25, 0.55))
	local band = if rng:NextNumber() < 0.5 then Palette.LineOld else orange
	local c = CFrame.new(base) * CFrame.Angles(0, math.rad(rng:NextNumber(0, 360)), 0)
	local solid = true
	if kind == 2 then
		c = c * CFrame.new(0, 0.73, 0) * CFrame.Angles(0, 0, math.rad(102))
		solid = false
	end
	local function piece(p: Part)
		p.CanCollide = solid
	end
	piece(Geometry.part(parent, Vector3.new(1.4, 0.2, 1.4), c * CFrame.new(0, 0.1, 0), {
		Color = Color3.fromRGB(46, 46, 48),
		Material = Enum.Material.Plastic,
		Name = "ConeBase",
	}))
	piece(Geometry.cylinder(parent, 0.7, 1.05, c * CFrame.new(0, 0.55, 0) * up, { Color = orange, Material = Enum.Material.Plastic, Name = "Cone" }))
	piece(Geometry.cylinder(parent, 0.35, 0.78, c * CFrame.new(0, 1.07, 0) * up, { Color = band, Material = Enum.Material.Plastic, Name = "Cone" }))
	piece(Geometry.cylinder(parent, 0.5, 0.5, c * CFrame.new(0, 1.49, 0) * up, { Color = orange, Material = Enum.Material.Plastic, Name = "Cone" }))
end

local function cones(ctx: Builder.Ctx, m: Model)
	local a = analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local n = #frames
	local old = ctx.tier == 0
	local apexes = 0
	local i = 1
	while i <= n do
		if a.corner[i] then
			local j = i
			while j < n and a.corner[j + 1] do
				j += 1
			end
			local apex = (i + j) // 2
			local inside = -a.outside[apex]
			apexes += 1
			for ci, o in { -3, 0, 3 } do
				local k = ((apex - 1 + o) % n) + 1
				local f = frames[k]
				local p = f.position + f.right * inside * (hw + 1.2)
				if clear(ctx, a, k, inside * (hw + 1.2)) then
					if old then
						-- one odd one out per bend, rotating through the set
						local kind = if ci == (apexes % 3) + 1 then (if apexes % 2 == 0 then 3 else 2) else 1
						oldCone(m, Vector3.new(p.X, 0, p.Z), ctx.rng, kind)
					else
						cone(m, Vector3.new(p.X, 0, p.Z))
					end
				end
			end
			i = j + 1
		else
			i += 1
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
						if ctx.tier == 0 then
							-- Dirt Loop: old bales from a farm sale, slumped, skewed and greyed by the
							-- weather; now and then a spare one dumped on top
							local bh = ctx.rng:NextNumber(1.5, 1.9)
							local bl = len / bales - 0.6
							local bale = CFrame.lookAt(c, c + dir) * CFrame.Angles(0, math.rad(ctx.rng:NextNumber(-4, 4)), 0)
							Geometry.part(visual, Vector3.new(2.2, bh, bl), bale + Vector3.new(0, bh / 2, 0), {
								Color = Palette.Hay:Lerp(Palette.HayOld, ctx.rng:NextNumber(0, 0.6)),
								Material = Enum.Material.Sand,
								CanCollide = false,
								Name = "Hay",
							})
							if ctx.rng:NextNumber() < 0.2 then
								local th = ctx.rng:NextNumber(1.1, 1.4)
								local top = bale * CFrame.Angles(0, math.rad(ctx.rng:NextNumber(-25, 25)), 0)
								Geometry.part(visual, Vector3.new(1.9, th, bl * 0.62), top + Vector3.new(0, bh + th / 2, 0), {
									Color = Palette.Hay:Lerp(Palette.HayOld, ctx.rng:NextNumber(0.2, 0.7)),
									Material = Enum.Material.Sand,
									CanCollide = false,
									Name = "Hay",
								})
							end
						else
							Geometry.part(visual, Vector3.new(2.2, 1.9, len / bales - 0.4), CFrame.lookAt(c, c + dir) + Vector3.new(0, 0.95, 0), {
								Color = Palette.Hay,
								Material = Enum.Material.Sand,
								CanCollide = false,
								Name = "Hay",
							})
						end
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

-- ───────────────────────────── Dirt Loop dressing (tier 0) ─────────────────────────────
-- A backyard track nobody paid for. On the dirt: tyre ruts, damp patches, muddy puddles and
-- clods. Along the edges: half-buried tyres, bricks, planks, loose-dirt berms and taped stakes.
-- Around it: weeds, dead grass, a sagging rope, a broken fence, a hand-painted sign and (until
-- Clear the Junk) the junk. Nothing on or beside the dirt collides, so laps run and drive as
-- before. It all stays inside plot-local X -100..100, Z -160..-50, off the bare apron between
-- the start line and the facility, and clear of where the later tier-0 items go (Cone Markers,
-- Hay Bale Barriers, Folding Chairs, the sponsor sign). Flat pieces stack with real steps: paint
-- and damp patches 0.06-0.13 above the dirt, ruts 0.05/0.10, dead grass 0.06/0.11/0.16 above
-- the lawn, never two at one height where they overlap.

local DRESS_X, DRESS_Z0, DRESS_Z1 = 100, -160, -50
local WALK_HALF, WALK_Z = 16, -131 -- bare apron: plot-local |X| < 16, main straight's edge -> facility
local PATCH_TOPS = { 0.06, 0.11, 0.16 }

type Circle = { p: Vector3, r: number } -- world position (Y ignored) + radius

-- Nearest centreline frame to p and p's signed offset across it (+ = right of travel).
local function locate(frames: { any }, p: Vector3): (number, number)
	local best, bestD = 1, math.huge
	for i, f in frames do
		local dx, dz = f.position.X - p.X, f.position.Z - p.Z
		local d = dx * dx + dz * dz
		if d < bestD then
			best, bestD = i, d
		end
	end
	local f = frames[best]
	return best, (p - f.position):Dot(f.right)
end

-- Centreline sample `dist` studs into the lap, plus the index of the nearest frame.
local function sampleAt(ctx: Builder.Ctx, dist: number): (any, number)
	local frames = ctx.path.frames
	local n = #frames
	local fi = (dist % ctx.path.length) / ctx.path.spacing
	local i = math.floor(fi)
	local u = fi - i
	local near = (if u < 0.5 then i else i + 1) % n + 1
	return lerpFrame(frames[i % n + 1], frames[(i + 1) % n + 1], u), near
end

local function circleHit(list: { Circle }, p: Vector3, r: number): boolean
	for _, c in list do
		local dx, dz = c.p.X - p.X, c.p.Z - p.Z
		if dx * dx + dz * dz < (c.r + r) * (c.r + r) then
			return true
		end
	end
	return false
end

-- Horizontal distance from c to the segment p-q.
local function segDist(p: Vector3, q: Vector3, c: Vector3): number
	local dx, dz = q.X - p.X, q.Z - p.Z
	local vx, vz = c.X - p.X, c.Z - p.Z
	local dd = dx * dx + dz * dz
	local t = if dd < 1e-9 then 0 else math.clamp((vx * dx + vz * dz) / dd, 0, 1)
	local ex, ez = vx - dx * t, vz - dz * t
	return math.sqrt(ex * ex + ez * ez)
end

-- True when a prop of radius r at world point p would leave the dressing box, sit on the apron,
-- or land on a structure spot, the hay line round the outside of a bend or the cones inside one.
local function taken(ctx: Builder.Ctx, a: Analysis, p: Vector3, r: number): boolean
	local l = ctx.origin:PointToObjectSpace(p)
	if math.abs(l.X) > DRESS_X - r or l.Z < DRESS_Z0 + r or l.Z > DRESS_Z1 - r then
		return true
	end
	if math.abs(l.X) < WALK_HALF + r and l.Z < WALK_Z + r then
		return true
	end
	for _, key in { "chairs", "sign1" } do
		local s = ctx.spots[key]
		if s then
			local q = s.cframe:PointToObjectSpace(p)
			if math.abs(q.X) < s.length / 2 + 1.5 + r and math.abs(q.Z) < s.depth / 2 + 1.5 + r then
				return true
			end
		end
	end
	local i, lat = locate(ctx.path.frames, p)
	local hw = ctx.path.track.width / 2
	local side = if lat >= 0 then 1 else -1
	if side == a.outside[i] then
		-- Hay Bale Barriers: a run reaches two frames past its last corner frame and its end bales
		-- stick out further, so look a couple of frames either way
		local n = a.n
		for o = -2, 2 do
			local k = ((i - 1 + o) % n) + 1
			if a.weight[k] > 0.3 and math.abs(math.abs(lat) - barrierOffset(a, hw, k, side)) < 1.6 + r then
				return true
			end
		end
	elseif a.corner[i] and math.abs(lat) < hw + 2.4 + r then
		return true -- Cone Markers
	end
	return false
end

-- ── props (each `cf` sits at ground level; for edge props its X axis runs along the edge) ──

-- Old tyre sunk on its edge, axis across the track; `filled` packs the hole with dirt.
local function buriedTyre(parent: Instance, cf: CFrame, rng: Random, filled: boolean)
	local d = rng:NextNumber(2.1, 2.35)
	local c = cf * CFrame.new(0, rng:NextNumber(-0.15, 0.2), 0) * CFrame.Angles(0, math.rad(90 + rng:NextNumber(-8, 8)), 0)
	Geometry.cylinder(parent, 0.85, d, c, deco(Palette.Tyre, Enum.Material.Rubber, "EdgeTyre", true))
	if filled then
		Geometry.cylinder(parent, 0.95, d * 0.5, c, deco(Palette.DirtDark, Enum.Material.Ground, "TyreFill"))
	end
end

local function edgeBrick(parent: Instance, cf: CFrame, rng: Random)
	local color = if rng:NextNumber() < 0.75 then Palette.Brick:Lerp(Palette.RustDark, rng:NextNumber(0, 0.45)) else Palette.ConcreteDark
	local c = cf
		* CFrame.new(0, rng:NextNumber(0.1, 0.17), 0)
		* CFrame.Angles(math.rad(rng:NextNumber(-8, 8)), math.rad(rng:NextNumber(-25, 25)), math.rad(rng:NextNumber(-10, 10)))
	Geometry.part(parent, Vector3.new(1.0, 0.45, 0.5), c, deco(color, Enum.Material.Concrete, "EdgeBrick"))
end

-- Plank stood on its edge as kerbing.
local function edgePlank(parent: Instance, cf: CFrame, len: number, rng: Random)
	local c = cf
		* CFrame.new(0, 0.28, 0)
		* CFrame.Angles(math.rad(rng:NextNumber(-7, 7)), math.rad(rng:NextNumber(-1.5, 1.5)), math.rad(rng:NextNumber(-2, 2)))
	Geometry.part(parent, Vector3.new(len, 0.75, 0.22), c, deco(Palette.WoodDark:Lerp(Palette.Wood, rng:NextNumber(0, 0.5)), Enum.Material.Wood, "EdgePlank", true))
end

-- Garden stake knocked crooked, its top bent over, a strip of tape tied under the bend.
local function tapedStake(parent: Instance, cf: CFrame, rng: Random)
	local base = cf * CFrame.Angles(math.rad(rng:NextNumber(-14, 14)), math.rad(rng:NextNumber(0, 360)), math.rad(rng:NextNumber(-14, 14)))
	local h = rng:NextNumber(1.8, 2.4)
	local wood = deco(Palette.Wood:Lerp(Palette.WoodDark, rng:NextNumber(0, 0.6)), Enum.Material.Wood, "Stake", true)
	Geometry.part(parent, Vector3.new(0.22, h + 0.4, 0.22), base * CFrame.new(0, (h - 0.4) / 2, 0), wood)
	local knee = base * CFrame.new(0, h, 0) * CFrame.Angles(math.rad(rng:NextNumber(6, 12)), 0, math.rad(rng:NextNumber(22, 38)))
	Geometry.part(parent, Vector3.new(0.2, 0.9, 0.2), knee * CFrame.new(0, 0.4, 0), wood)
	local tie = base * CFrame.new(0, h - 0.2, 0.12) * CFrame.Angles(math.rad(rng:NextNumber(40, 65)), 0, 0)
	Geometry.part(parent, Vector3.new(0.4, 0.05, 1.3), tie * CFrame.new(0, 0, 0.6), deco(Palette.Tape, Enum.Material.Fabric, "Tape"))
end

-- Tuft of weeds: three or four blades fanning out of one root at ground point p.
local function weeds(parent: Instance, p: Vector3, rng: Random)
	local props = deco(Palette.Weed:Lerp(Palette.DeadGrass, rng:NextNumber(0, 0.55)), Enum.Material.Grass, "Weed")
	local spin = rng:NextNumber(0, 360)
	local blades = rng:NextInteger(3, 4)
	for k = 1, blades do
		local h = rng:NextNumber(0.9, 1.7)
		local root = CFrame.new(p)
			* CFrame.Angles(0, math.rad(spin + k * 360 / blades + rng:NextNumber(-20, 20)), 0)
			* CFrame.Angles(math.rad(rng:NextNumber(10, 32)), 0, 0)
		Geometry.wedge(parent, Vector3.new(0.08, h, 0.42), root * CFrame.new(0, h / 2 - 0.1, 0), props)
	end
end

local function drum(parent: Instance, cf: CFrame, rng: Random, tipped: boolean)
	local body = deco(Palette.Rust:Lerp(Palette.RustDark, rng:NextNumber(0, 0.6)), Enum.Material.CorrodedMetal, "Drum", true)
	local rib = deco(Palette.RustDark, Enum.Material.CorrodedMetal, "DrumRib")
	local c = if tipped then cf * CFrame.new(0, 1, 0) else cf * CFrame.new(0, 1.5, 0) * CFrame.Angles(0, 0, math.rad(90))
	Geometry.cylinder(parent, 3, 2, c, body)
	for _, x in { -0.55, 0.55 } do
		Geometry.cylinder(parent, 0.14, 2.1, c * CFrame.new(x, 0, 0), rib)
	end
end

local function tyrePile(parent: Instance, cf: CFrame, rng: Random, count: number)
	local props = deco(Palette.Tyre, Enum.Material.Rubber, "ScrapTyre", true)
	for t = 0, count - 1 do
		Geometry.cylinder(parent, 0.9, 2.6, cf * CFrame.new(rng:NextNumber(-0.3, 0.3), 0.45 + t * 0.9, rng:NextNumber(-0.3, 0.3)) * CFrame.Angles(0, 0, math.rad(90)), props)
	end
end

-- Tyre lying flat with one side propped up a little.
local function looseTyre(parent: Instance, cf: CFrame, rng: Random)
	local tilt = math.rad(rng:NextNumber(4, 12))
	local lift = 0.45 * math.cos(tilt) + 1.25 * math.sin(tilt)
	Geometry.cylinder(parent, 0.9, 2.5, cf * CFrame.new(0, lift, 0) * CFrame.Angles(tilt, 0, math.rad(90)), deco(Palette.Tyre, Enum.Material.Rubber, "ScrapTyre", true))
end

-- Shopping trolley on its side with a wheel gone: built upright in its own frame, then tipped.
local function trolley(parent: Instance, cf: CFrame)
	local c = cf * CFrame.new(0, 0.97, 0) * CFrame.Angles(0, 0, math.rad(84))
	local steel = Color3.fromRGB(176, 180, 186)
	local wire = deco(steel, Enum.Material.Metal, "Trolley", true)
	local mesh = deco(steel, Enum.Material.Metal, "TrolleyMesh", true)
	mesh.Transparency = 0.4
	local function bar(size: Vector3, x: number, y: number, z: number, props: Geometry.PartProps)
		Geometry.part(parent, size, c * CFrame.new(x, y, z), props)
	end
	bar(Vector3.new(1.92, 0.08, 2.92), 0, 1.3, 0, wire) -- basket floor
	for _, sx in { -1, 1 } do
		bar(Vector3.new(0.08, 1.3, 3.0), sx * 1.0, 1.99, 0, mesh) -- sides
		bar(Vector3.new(0.12, 0.12, 2.9), sx * 0.75, 0.42, 0.1, wire) -- chassis rails
		bar(Vector3.new(0.1, 0.9, 0.1), sx * 0.88, 0.81, 1.35, wire) -- back legs
		bar(Vector3.new(0.1, 0.55, 0.1), sx * 1.05, 2.82, 1.68, wire) -- handle arms
	end
	bar(Vector3.new(1.92, 1.1, 0.08), 0, 1.89, -1.5, mesh) -- front
	bar(Vector3.new(2.2, 1.45, 0.08), 0, 2.07, 1.56, mesh) -- back flap
	Geometry.cylinder(parent, 2.4, 0.16, c * CFrame.new(0, 3.08, 1.76), deco(Color3.fromRGB(190, 40, 40), Enum.Material.Plastic, "Handle", true))
	local wheel = deco(Palette.Tyre, Enum.Material.Rubber, "Wheel")
	for _, w in { Vector2.new(-0.72, -1.25), Vector2.new(0.72, -1.25), Vector2.new(0.72, 1.3) } do
		Geometry.cylinder(parent, 0.3, 0.42, c * CFrame.new(w.X, 0.21, w.Y), wheel)
	end
end

-- Door off a scrapped hatchback lying face up in the grass, paint faded, window long gone.
local function carDoor(parent: Instance, cf: CFrame, rng: Random)
	local paints = { Color3.fromRGB(122, 150, 170), Color3.fromRGB(170, 120, 92), Color3.fromRGB(150, 150, 132) }
	-- built standing (X along the door, Y up, +Z the outer skin), then laid down skin up
	local c = cf * CFrame.new(0, 0.15, 0) * CFrame.Angles(math.rad(-90 + rng:NextNumber(-3, 3)), 0, 0)
	Geometry.part(parent, Vector3.new(3.8, 1.7, 0.22), c * CFrame.new(0, 0.85, 0), deco(paints[rng:NextInteger(1, #paints)], Enum.Material.Metal, "CarDoor", true))
	local frame = deco(Palette.SteelDark, Enum.Material.Metal, "DoorFrame", true)
	Geometry.part(parent, Vector3.new(0.14, 0.94, 0.14), c * CFrame.new(-1.75, 2.17, 0), frame)
	Geometry.part(parent, Vector3.new(0.14, 0.94, 0.14), c * CFrame.new(1.1, 2.17, 0), frame)
	Geometry.part(parent, Vector3.new(3.0, 0.14, 0.14), c * CFrame.new(-0.33, 2.71, 0), frame)
	Geometry.part(parent, Vector3.new(0.5, 0.12, 0.1), c * CFrame.new(1.2, 1.35, 0.16), deco(Palette.Black, Enum.Material.Plastic, "DoorHandle"))
end

local function binBags(parent: Instance, cf: CFrame, rng: Random)
	for b = 0, 2 do
		Geometry.ball(parent, 1.8, cf * CFrame.new(b * 1.5 - 1.5, 0.8, rng:NextNumber(-0.5, 0.5)), deco(Color3.fromRGB(30, 32, 34), Enum.Material.Plastic, "BinBag", true))
	end
end

local function pallet(parent: Instance, cf: CFrame)
	local slat = deco(Palette.WoodDark, Enum.Material.WoodPlanks, "Pallet", true)
	for s = 0, 3 do
		Geometry.part(parent, Vector3.new(4, 0.25, 0.8), cf * CFrame.new(0, 0.6, s * 1.05 - 1.6) * CFrame.Angles(0, 0, math.rad(s == 2 and 8 or 0)), slat)
	end
	for s = -1, 1 do
		Geometry.part(parent, Vector3.new(0.6, 0.5, 4.2), cf * CFrame.new(s * 1.65, 0.25, 0), deco(Palette.WoodDark, Enum.Material.Wood, "Pallet", true))
	end
end

-- ── junk (until Clear the Junk): mostly on the infield, a few piles round the outside ──
-- Clear of the Folding Chairs and sponsor-sign spots and the hay line, so nothing has to move
-- when those arrive.
type JunkSpot = { x: number, z: number, yaw: number, kind: string, r: number }
local JUNK: { JunkSpot } = {
	{ x = -12, z = -94, yaw = 20, kind = "tyres", r = 4.5 },
	{ x = 4, z = -90, yaw = 35, kind = "trolley", r = 3.5 },
	{ x = 30, z = -104, yaw = 0, kind = "drums", r = 4 },
	{ x = -34, z = -88, yaw = 15, kind = "door", r = 3.5 },
	{ x = 18, z = -84, yaw = 0, kind = "bags", r = 3 },
	{ x = -40, z = -104, yaw = 60, kind = "loose", r = 3 },
	{ x = -64, z = -92, yaw = -30, kind = "drums", r = 4 },
	{ x = 62, z = -102, yaw = 0, kind = "loose", r = 3 },
	{ x = 28, z = -150, yaw = 10, kind = "drum", r = 4 },
	{ x = -40, z = -151, yaw = -25, kind = "pallet", r = 5.5 },
	{ x = 78, z = -150, yaw = 40, kind = "door", r = 3.5 },
	{ x = 92, z = -140, yaw = 0, kind = "bags", r = 3 },
}

local function junk(ctx: Builder.Ctx, m: Model)
	local rng = ctx.rng
	local hw = ctx.path.track.width / 2
	for _, j in JUNK do
		local cf = ctx.CF(j.x, 0, j.z, j.yaw + rng:NextNumber(-12, 12))
		local _, lat = locate(ctx.path.frames, cf.Position)
		if math.abs(lat) < hw + 2 + j.r then
			continue -- never dumped on the dirt
		end
		if j.kind == "tyres" then
			tyrePile(m, cf, rng, 3)
			looseTyre(m, cf * CFrame.new(2.9, 0, 0.6), rng)
		elseif j.kind == "trolley" then
			trolley(m, cf)
		elseif j.kind == "drums" then
			drum(m, cf, rng, false)
			drum(m, cf * CFrame.new(2.3, 0, 0.3) * CFrame.Angles(0, math.rad(rng:NextNumber(0, 90)), 0), rng, false)
			drum(m, cf * CFrame.new(-0.5, 0, 2.45), rng, true)
		elseif j.kind == "door" then
			carDoor(m, cf, rng)
		elseif j.kind == "bags" then
			binBags(m, cf, rng)
		elseif j.kind == "loose" then
			looseTyre(m, cf * CFrame.new(-1.4, 0, 0), rng)
			looseTyre(m, cf * CFrame.new(1.5, 0, 0.9), rng)
		elseif j.kind == "drum" then
			drum(m, cf, rng, true)
			looseTyre(m, cf * CFrame.new(0.4, 0, 2.6), rng)
		elseif j.kind == "pallet" then
			pallet(m, cf)
			tyrePile(m, cf * CFrame.new(3.8, 0, 0.5), rng, 2)
		end
	end
end

-- ── on the dirt ──
type Blot = { f: number, lat: number, d: number, wet: boolean } -- lap fraction, offset, diameter
local BLOTS: { Blot } = {
	{ f = 0.07, lat = 1.6, d = 5.0, wet = false },
	{ f = 0.19, lat = -3.8, d = 3.6, wet = true },
	{ f = 0.31, lat = 0.4, d = 6.0, wet = false },
	{ f = 0.47, lat = 3.1, d = 3.2, wet = true },
	{ f = 0.56, lat = -2.2, d = 5.4, wet = false },
	{ f = 0.67, lat = 2.6, d = 4.4, wet = false },
	{ f = 0.8, lat = -2.4, d = 4.0, wet = true },
	{ f = 0.93, lat = -1.0, d = 5.0, wet = false },
}

local function onDirt(ctx: Builder.Ctx, m: Model, a: Analysis)
	local frames = ctx.path.frames
	local n = #frames
	local hw = ctx.path.track.width / 2
	local rng = ctx.rng
	local sy = frames[1].position.Y
	-- damp patches (a wetter middle off centre) and muddy puddles
	local wet: { Circle } = {}
	for _, b in BLOTS do
		local f = sampleAt(ctx, b.f * ctx.path.length)
		local p = f.position + f.right * b.lat
		if b.wet then
			disc(m, p.X, p.Z, b.d + 1.3, sy + 0.07, 0.2, deco(Palette.Mud, Enum.Material.Mud, "PuddleMud"))
			local water = deco(Palette.Puddle, Enum.Material.SmoothPlastic, "Puddle")
			water.Reflectance = 0.25
			disc(m, p.X, p.Z, b.d, sy + 0.13, 0.2, water)
			table.insert(wet, { p = p, r = (b.d + 1.3) / 2 })
		else
			disc(m, p.X, p.Z, b.d, sy + 0.07, 0.2, deco(Palette.DirtDamp, Enum.Material.Mud, "DampPatch"))
			local q = p + f.forward * (rng:NextNumber(-0.2, 0.2) * b.d) + f.right * (rng:NextNumber(-0.12, 0.12) * b.d)
			disc(m, q.X, q.Z, b.d * 0.5, sy + 0.12, 0.2, deco(Palette.Mud, Enum.Material.Mud, "DampPatch"))
			table.insert(wet, { p = p, r = b.d / 2 })
		end
	end
	-- two wheel ruts round the lap: 16-stud pieces on the straights, 8 through the bends, broken
	-- at the start line and wherever they run into the wet; neighbours alternate 0.05/0.10 high
	for _, lane in { -2.4, 2.4 } do
		local i = 2
		local lat = lane + rng:NextNumber(-0.3, 0.3)
		local parity = 0
		while i < n - 1 do
			local bendy = a.corner[i]
			local j = i + 1
			while j < n - 1 and j - i < (if bendy then 2 else 4) and (bendy or frames[i].forward:Dot(frames[j + 1].forward) > 0.9995) do
				j += 1
			end
			local lat2 = lane + rng:NextNumber(-0.35, 0.35)
			local fa, fb = frames[i], frames[j]
			local p1 = fa.position + fa.right * lat
			local p2 = fb.position + fb.right * lat2
			local w = rng:NextNumber(0.6, 1.0)
			local blocked = rng:NextNumber() < 0.12
			for _, c in wet do
				if segDist(p1, p2, c.p) < c.r + w / 2 + 0.3 then
					blocked = true
				end
			end
			if not blocked then
				parity += 1
				local d = p2 - p1
				local mid = (p1 + p2) / 2 + Vector3.new(0, (if parity % 2 == 0 then 0.05 else 0.1) - 0.1, 0)
				Geometry.part(m, Vector3.new(w, 0.2, d.Magnitude + 0.3), CFrame.lookAt(mid, mid + d), deco(Palette.Rut:Lerp(Palette.Mud, rng:NextNumber(0, 0.5)), Enum.Material.Mud, "Rut"))
			end
			lat = lat2
			i = j
		end
	end
	-- clods and stones kicked up onto the dirt
	for _ = 1, 16 do
		local f = sampleAt(ctx, rng:NextNumber(8, ctx.path.length - 8))
		local p = f.position + f.right * rng:NextNumber(-hw + 1.5, hw - 1.5)
		local d = rng:NextNumber(0.5, 1.0)
		Geometry.ball(m, d, CFrame.new(p.X, sy - d * 0.25, p.Z), deco(Palette.DirtDark:Lerp(Palette.DirtDry, rng:NextNumber()), Enum.Material.Ground, "Clod"))
	end
end

-- ── along the edges ──
local function alongEdges(ctx: Builder.Ctx, m: Model, a: Analysis)
	local rng = ctx.rng
	local hw = ctx.path.track.width / 2
	local gy = ctx.origin.Position.Y
	local sy = ctx.path.frames[1].position.Y
	local L = ctx.path.length
	-- ground-level CFrame on the lap `s` studs in, `lat` out to `side`; X along the edge
	local function edgeCF(s: number, side: number, lat: number): CFrame
		local f = sampleAt(ctx, s)
		local p = f.position + f.right * side * lat
		return CFrame.fromMatrix(Vector3.new(p.X, gy, p.Z), flat(f.forward), Vector3.yAxis)
	end
	for _, side in { -1, 1 } do
		local s = rng:NextNumber(6, 10)
		while s < L - 8 do
			local _, i = sampleAt(ctx, s)
			local outer = side == a.outside[i]
			local bend = a.corner[i]
			local roll = rng:NextNumber()
			local kind, len = "stake", 1
			if bend and not outer then
				kind, len = "none", 4 -- inside of a bend: the Cone Markers go here
			elseif bend and roll < 0.4 then
				kind, len = "berm", rng:NextNumber(3.5, 5.5)
			elseif roll < 0.6 then
				kind, len = "tyres", rng:NextInteger(2, 4) * 2.45
			elseif roll < 0.78 then
				kind, len = "bricks", rng:NextInteger(3, 6) * 1.3
			elseif roll < 0.9 then
				kind, len = "plank", rng:NextNumber(4.5, 7)
				local _, iEnd = sampleAt(ctx, s + len)
				if bend or a.corner[iEnd] then
					kind, len = "tyres", 2 * 2.45 -- planks only along the straights
				end
			end
			if kind ~= "none" then
				local clearRun = true
				for _, u in { 0, 0.5, 1 } do
					if taken(ctx, a, edgeCF(s + len * u, side, hw + 1).Position, 0.8) then
						clearRun = false
					end
				end
				if clearRun then
					if kind == "berm" then
						local f = sampleAt(ctx, s + len / 2)
						local p = f.position + f.right * side * (hw + 0.35)
						local d = rng:NextNumber(1.4, 1.8)
						local top = sy + rng:NextNumber(0.12, 0.22)
						Geometry.cylinder(m, len, d, CFrame.fromMatrix(Vector3.new(p.X, top - d / 2, p.Z), flat(f.forward), Vector3.yAxis), deco(Palette.DirtDark:Lerp(Palette.DirtDry, rng:NextNumber(0.2, 0.7)), Enum.Material.Ground, "Berm"))
					elseif kind == "tyres" then
						for k = 0, math.floor(len / 2.45 + 0.5) - 1 do
							buriedTyre(m, edgeCF(s + 1.2 + k * 2.45, side, hw + 0.95 + rng:NextNumber(-0.12, 0.12)), rng, rng:NextNumber() < 0.5)
						end
					elseif kind == "bricks" then
						for k = 0, math.floor(len / 1.3 + 0.5) - 1 do
							edgeBrick(m, edgeCF(s + 0.65 + k * 1.3, side, hw + 0.65 + rng:NextNumber(-0.08, 0.08)), rng)
						end
					elseif kind == "plank" then
						edgePlank(m, edgeCF(s + len / 2, side, hw + 0.4), len - 0.3, rng)
					else
						tapedStake(m, edgeCF(s + 0.5, side, hw + 1.6 + rng:NextNumber(0, 0.6)), rng)
					end
					if rng:NextNumber() < 0.35 then
						weeds(m, edgeCF(s + rng:NextNumber(0, len), side, hw + 1.9 + rng:NextNumber(0, 0.9)).Position, rng)
					end
				end
			end
			s += len + rng:NextNumber(3, 9)
		end
	end
end

-- ── around it ──

-- Sagging rope on crooked stakes along the outside of the back straight. One stake is down and
-- the rope drags in the grass over it.
local function ropeLine(ctx: Builder.Ctx, m: Model, avoid: { Circle })
	local rng = ctx.rng
	local gy = ctx.origin.Position.Y
	local wood = deco(Palette.WoodDark, Enum.Material.Wood, "RopeStake", true)
	local ropeP = deco(Palette.Rope, Enum.Material.Fabric, "Rope", true)
	local tops: { Vector3 | false } = {}
	for k, x in { 22, 13.5, 5, -4, -12.5, -22 } do
		local base = ctx.CF(x + rng:NextNumber(-1, 1), 0, -54.5 + rng:NextNumber(-0.4, 0.4), rng:NextNumber(0, 360))
		table.insert(avoid, { p = base.Position, r = 2 })
		if k == 4 then
			Geometry.part(m, Vector3.new(0.3, 0.3, 3.0), base * CFrame.new(0, 0.14, 0) * CFrame.Angles(0, 0, math.rad(5)), wood)
			table.insert(tops, false)
		else
			local h = rng:NextNumber(2.5, 3.1)
			local post = base * CFrame.Angles(math.rad(rng:NextNumber(-7, 7)), 0, math.rad(rng:NextNumber(-7, 7)))
			Geometry.part(m, Vector3.new(0.3, h + 0.5, 0.3), post * CFrame.new(0, (h - 0.5) / 2, 0), wood)
			table.insert(tops, (post * CFrame.new(0, h - 0.25, 0)).Position)
			if rng:NextNumber() < 0.5 then
				weeds(m, (base * CFrame.new(0.5, 0, 0.3)).Position, rng)
			end
		end
	end
	local function rope(p: Vector3, q: Vector3)
		local mid = (p + q) / 2
		Geometry.cylinder(m, (q - p).Magnitude + 0.1, 0.13, CFrame.lookAt(mid, q) * CFrame.Angles(0, math.rad(90), 0), ropeP)
	end
	local prev: Vector3? = nil
	local overFallen = false
	for _, t in tops do
		if not t then
			overFallen = true
		elseif prev then
			local mid = (prev + t) / 2
			local sag = if overFallen then mid.Y - gy - 0.15 else rng:NextNumber(0.35, 0.8)
			local low = mid - Vector3.new(0, sag, 0)
			rope(prev, low)
			rope(low, t)
			if not overFallen and rng:NextNumber() < 0.6 then
				local along = Vector3.new(t.X - prev.X, 0, t.Z - prev.Z)
				local tag = CFrame.lookAt(low, low + along) * CFrame.Angles(0, 0, math.rad(rng:NextNumber(-12, 12)))
				Geometry.part(m, Vector3.new(0.04, 0.9, 0.25), tag * CFrame.new(0, -0.47, 0), deco(Palette.Tape, Enum.Material.Fabric, "Tape"))
			end
			prev = t
			overFallen = false
		else
			prev = t
		end
	end
end

-- A run of old picket fence in the corner of the yard behind the last bend, facing the loop: one
-- panel still up (a picket gone), one leaning back with its top rail snapped, one flat in the
-- grass.
local function brokenFence(ctx: Builder.Ctx, m: Model, avoid: { Circle })
	local rng = ctx.rng
	-- local X runs along the fence, local -Z faces the loop; a tilt or lean about X falls away from it
	local base = ctx.CF(-86, 0, -154.5, 180)
	local postP = deco(Palette.WoodDark, Enum.Material.Wood, "FencePost", true)
	for k, a in { -9, -3, 3 } do
		local lean = if k == 3 then 13 else rng:NextNumber(-3, 3)
		Geometry.part(m, Vector3.new(0.4, 3.6, 0.4), base * CFrame.new(a, 0, 0.35) * CFrame.Angles(math.rad(lean), 0, 0) * CFrame.new(0, 1.4, 0), postP)
	end
	local function panel(a: number, tilt: number, pickets: { number }, snapped: boolean)
		local wood = deco(Palette.Wood:Lerp(Palette.HayOld, rng:NextNumber(0, 0.5)), Enum.Material.WoodPlanks, "Picket", true)
		local cf = base * CFrame.new(a, 0, 0) * CFrame.Angles(math.rad(tilt), 0, 0)
		for _, y in { 0.8, 2.0 } do
			local len = if snapped and y > 1 then 3.4 else 5.8
			Geometry.part(m, Vector3.new(len, 0.3, 0.18), cf * CFrame.new((len - 5.8) / 2, y, 0), wood)
		end
		for _, px in pickets do
			Geometry.part(m, Vector3.new(0.55, 2.6, 0.14), cf * CFrame.new(px, 1.3, -0.2) * CFrame.Angles(0, 0, math.rad(rng:NextNumber(-3, 3))), wood)
		end
	end
	panel(-6, rng:NextNumber(-2, 2), { -2.2, -0.75, 2.2 }, false)
	panel(0, 26, { -2.2, -0.75, 0.75, 2.2 }, true)
	panel(6, 84, { -2.2, -0.75, 0.75, 2.2 }, false)
	for _, a in { -10.5, -1.6, 10 } do
		weeds(m, (base * CFrame.new(a, 0, -rng:NextNumber(0.4, 1.2))).Position, rng)
	end
	table.insert(avoid, { p = (base * CFrame.new(0, 0, 1)).Position, r = 11 })
end

-- Hand-painted plywood sign in the infield, turned to face the start line, on mismatched posts.
local function loopSign(ctx: Builder.Ctx, m: Model, avoid: { Circle })
	local rng = ctx.rng
	local cf = ctx.CF(-21, 0, -110, -15)
	local postP: Geometry.PartProps = { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "SignPost" }
	Geometry.part(m, Vector3.new(0.45, 5.4, 0.45), cf * CFrame.new(-4, 2.1, 0.4) * CFrame.Angles(0, 0, math.rad(3)), postP)
	Geometry.part(m, Vector3.new(0.55, 4.8, 0.5), cf * CFrame.new(3.9, 1.8, 0.43) * CFrame.Angles(0, 0, math.rad(-2)), postP)
	local board = Geometry.part(m, Vector3.new(10, 3.2, 0.25), cf * CFrame.new(0, 3.55, 0) * CFrame.Angles(0, 0, math.rad(2.5)), deco(Palette.Plywood, Enum.Material.WoodPlanks, "Plywood", true))
	local ink = Color3.fromRGB(30, 28, 26)
	Decor.label(board, Enum.NormalId.Front, "PADDOCK\nDIRT LOOP", ink, { font = Decor.MARKER, pps = 24 })
	Decor.label(board, Enum.NormalId.Back, "PADDOCK\nDIRT LOOP", ink, { font = Decor.MARKER, pps = 24 })
	local plank = Geometry.part(m, Vector3.new(5.8, 1.1, 0.2), cf * CFrame.new(-1.3, 1.35, -0.22) * CFrame.Angles(0, 0, math.rad(-5)), deco(Palette.Wood, Enum.Material.WoodPlanks, "Plank", true))
	Decor.label(plank, Enum.NormalId.Front, "LAPS = CASH", Color3.fromRGB(176, 30, 28), { font = Decor.MARKER, pps = 24 })
	for _, px in { -4.4, 4.3 } do
		weeds(m, (cf * CFrame.new(px, 0, 0.9)).Position, rng)
	end
	table.insert(avoid, { p = cf.Position, r = 6.5 })
end

-- A puddle in the infield that never dries out.
local function infieldPuddle(ctx: Builder.Ctx, m: Model, avoid: { Circle })
	local p = ctx.W(26, 0, -92)
	local gy = ctx.origin.Position.Y
	disc(m, p.X, p.Z, 4.8, gy + 0.07, 0.3, deco(Palette.Mud, Enum.Material.Mud, "PuddleMud"))
	local water = deco(Palette.Puddle, Enum.Material.SmoothPlastic, "Puddle")
	water.Reflectance = 0.25
	disc(m, p.X, p.Z, 3.4, gy + 0.13, 0.3, water)
	table.insert(avoid, { p = p, r = 2.6 })
end

-- Patchy dead grass and bare earth on the lawn: clusters of discs, each disc taking the lowest
-- height no disc it overlaps already uses. A few weeds stand at the edge of some clusters.
local function deadGrass(ctx: Builder.Ctx, m: Model, a: Analysis, avoid: { Circle })
	local rng = ctx.rng
	local gy = ctx.origin.Position.Y
	local hw = ctx.path.track.width / 2
	type Patch = { x: number, z: number, r: number, top: number }
	local placed: { Patch } = {}
	local clusters, tries = 0, 0
	while clusters < 12 and tries < 300 do
		tries += 1
		local infield = clusters < 4
		local lx = if infield then rng:NextNumber(-50, 50) else rng:NextNumber(-94, 94)
		local lz = if infield then rng:NextNumber(-112, -80) else rng:NextNumber(-156, -54)
		local cp = ctx.W(lx, 0, lz)
		local _, clat = locate(ctx.path.frames, cp)
		if math.abs(clat) > hw + 2 and not taken(ctx, a, cp, 2) and not circleHit(avoid, cp, 3) then
			clusters += 1
			local rMain = rng:NextNumber(2.5, 5.5)
			for k = 1, rng:NextInteger(2, 3) do
				local r = if k == 1 then rMain else rMain * rng:NextNumber(0.45, 0.8)
				local ang = rng:NextNumber(0, 2 * math.pi)
				local off = if k == 1 then 0 else rMain * rng:NextNumber(0.4, 0.9)
				local x, z = lx + math.cos(ang) * off, lz + math.sin(ang) * off
				local p = ctx.W(x, 0, z)
				if not taken(ctx, a, p, r) and not circleHit(avoid, p, r) then
					local top: number? = nil
					for _, t in PATCH_TOPS do
						local free = true
						for _, q in placed do
							if math.abs(q.top - t) < 0.045 and (q.x - x) ^ 2 + (q.z - z) ^ 2 < (q.r + r + 0.1) ^ 2 then
								free = false
								break
							end
						end
						if free then
							top = t
							break
						end
					end
					if top then
						table.insert(placed, { x = x, z = z, r = r, top = top })
						local roll = rng:NextNumber()
						local tone = if roll < 0.45 then Palette.DeadGrass elseif roll < 0.8 then Palette.DeadGrassDark else Palette.DirtDry
						local mat = if roll < 0.8 then Enum.Material.Grass else Enum.Material.Ground
						disc(m, p.X, p.Z, r * 2, gy + top, top + rng:NextNumber(0.25, 0.45), deco(tone, mat, "DeadGrass"))
					end
				end
			end
			if rng:NextNumber() < 0.6 then
				local ang = rng:NextNumber(0, 2 * math.pi)
				local wp = ctx.W(lx + math.cos(ang) * rMain, 0, lz + math.sin(ang) * rMain)
				if not taken(ctx, a, wp, 0.8) and not circleHit(avoid, wp, 0.8) then
					weeds(m, wp, rng)
				end
			end
		end
	end
end

local function dirtDressing(ctx: Builder.Ctx, m: Model)
	local a = analyze(ctx)
	local avoid: { Circle } = {}
	for _, j in JUNK do
		table.insert(avoid, { p = ctx.W(j.x, 0, j.z), r = j.r })
	end
	onDirt(ctx, m, a)
	alongEdges(ctx, m, a)
	infieldPuddle(ctx, m, avoid)
	ropeLine(ctx, m, avoid)
	brokenFence(ctx, m, avoid)
	loopSign(ctx, m, avoid)
	deadGrass(ctx, m, a, avoid)
end

local function tierSig(ctx: Builder.Ctx): string
	return "t" .. ctx.tier
end

Builder.register({
	{
		name = "Surface",
		signature = function(ctx)
			return tierSig(ctx) .. (if ctx.tier == 0 then "v3" else "v2")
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
			return if not ctx.owned.t_junk and ctx.tier == 0 then "v2" else nil
		end,
		build = junk,
	},
	{
		name = "DirtDressing",
		signature = function(ctx)
			return if ctx.tier == 0 then "v1" else nil
		end,
		build = dirtDressing,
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
