--!strict
-- Trackside structures: spectator seating, sponsor signage, the start-light gantry, pit lane,
-- timing tower, big screen, floodlights, footbridge, podium, LED arch and the harbour.
-- Seating/tower/screen/sign sit on the per-(plot, tier) spots from Builder.SpotRequests; boards,
-- banners and floodlights walk the lap and skip anything `blocked()` reserves, so layouts stay
-- stable as more items are bought.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local World = require(Shared.Config.World)
local Land = require(Shared.Config.Land)
local TrackPath = require(Shared.Track.TrackPath)
local Palette = require(script.Parent.Palette)
local Placement = require(script.Parent.Placement)
local Builder = require(script.Parent.Builder)
local TL = require(script.Parent.TrackLayers)
local TrackEdge = require(script.Parent.TrackEdge)
local Decor = require(script.Parent.Decor)
local Breakable = require(script.Parent.Breakable)

type Ctx = Builder.Ctx

local SY = TrackPath.SURFACE_Y
local HALF_X = World.PLOT_SIZE_X / 2
local HALF_Z = World.PLOT_SIZE_Z / 2
local STRAIGHT_Z = -125
local BRIDGE_X = 150
local ARCH_GAP = 11 -- track edge -> arch foot centre (clear of armco + catch fence)
local PAD_R = 4 -- buy pad radius (Services/BuyPads PAD_D / 2)
local WHITE = Color3.fromRGB(236, 238, 240)
local SMOOTH = Enum.Material.SmoothPlastic

local function flat(v: Vector3): Vector3
	return Vector3.new(v.X, 0, v.Z).Unit
end

-- WCAG contrast ratio (1 .. 21) of two colours.
local function contrast(a: Color3, b: Color3): number
	local function lum(c: Color3): number
		local function lin(v: number): number
			return if v <= 0.04045 then v / 12.92 else ((v + 0.055) / 1.055) ^ 2.4
		end
		return 0.2126 * lin(c.R) + 0.7152 * lin(c.G) + 0.0722 * lin(c.B)
	end
	local la, lb = lum(a), lum(b)
	return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end

local function inSpot(spots: { [string]: Placement.Spot }, p: Vector3, pad: number): boolean
	for _, s in spots do
		local l = s.cframe:PointToObjectSpace(p)
		if math.abs(l.X) <= s.length / 2 + pad and math.abs(l.Z) <= s.depth / 2 + pad then
			return true
		end
	end
	return false
end

-- ─────────────────────────────── reserved zones ───────────────────────────────
local archCache: { [any]: number | boolean } = {}

-- The most central frame of any straight (≥ 8 frames) whose arch feet are clear of seating,
-- the pit lane, the footbridge, the gantry and the plot edge. GP only.
local function archFrame(ctx: Ctx): number?
	if ctx.tier < 4 then
		return nil
	end
	local path = ctx.path
	local cached = archCache[path]
	if cached ~= nil then
		return if cached == false then nil else cached :: number
	end
	local a = TL.analyze(ctx)
	local n = a.n
	local start = 1
	for i = 1, n do
		if a.weight[i] > 0 then
			start = i
			break
		end
	end
	local runs: { { number } } = {}
	local cur: { number }? = nil
	for k = 0, n - 1 do
		local i = ((start - 1 + k) % n) + 1
		if a.weight[i] == 0 then
			if not cur then
				cur = {}
				table.insert(runs, cur :: { number })
			end
			table.insert(cur :: { number }, i)
		else
			cur = nil
		end
	end
	local hw = path.track.width / 2
	local function footOk(p: Vector3): boolean
		if inSpot(ctx.spots, p, 6) or not TL.inPlot(ctx, p, 4) then
			return false
		end
		local l = ctx.origin:PointToObjectSpace(p)
		if l.Z < -160 then
			return false
		end
		-- 174: kept where it was before the lane's tapers grew (2026-12-01), so the arch does not move;
		-- it still covers the lane, its tapers and the pit wall
		if math.abs(l.X) < TrackEdge.PIT_REACH - 2 and l.Z < STRAIGHT_Z - hw + 0.5 then
			return false -- pit lane / pit wall
		end
		return math.abs(l.X - BRIDGE_X) > 20
	end
	local best, bestScore = nil, 2
	for _, run in runs do
		if #run >= 8 then
			for j, idx in run do
				local score = math.min(j - 1, #run - j)
				local fromStart = math.min(idx - 1, n - idx + 1)
				if score > bestScore and fromStart >= 30 then
					local f = path.frames[idx]
					if footOk(f.position + f.right * (hw + ARCH_GAP)) and footOk(f.position - f.right * (hw + ARCH_GAP)) then
						best, bestScore = idx, score
					end
				end
			end
		end
	end
	archCache[path] = best or false
	return best
end

-- True if p is in front of (or beside) spectator seating, where signage would block the view.
local SEATS = { "chairs", "bleach1", "stand1", "stand2", "stand3" }
local function nearSeats(ctx: Ctx, p: Vector3, pad: number): boolean
	for _, key in SEATS do
		local s = ctx.spots[key]
		if s and inSpot({ s }, p, pad) then
			return true
		end
	end
	return false
end

-- True if a world point is taken by (or too close to) a fixed structure zone.
local function blocked(ctx: Ctx, p: Vector3, pad: number): boolean
	local l = ctx.origin:PointToObjectSpace(p)
	if l.Z < -160 or math.abs(l.X) > HALF_X - 6 or l.Z > HALF_Z - 6 then
		return true
	end
	local hw = ctx.path.track.width / 2
	-- 190: kept where it was before the lane's tapers grew (2026-12-01), so no board, banner or
	-- floodlight moves; it still covers the lane, its tapers and the verge beside them
	if ctx.tier >= 3 and math.abs(l.X) < TrackEdge.PIT_REACH + 14 and l.Z < STRAIGHT_Z - hw + 0.5 and l.Z > STRAIGHT_Z - hw - 19 then
		return true -- pit lane + pit wall, and the verge off the lane's outer edge
	end
	if ctx.tier >= 4 and math.abs(l.X - BRIDGE_X) < 12 and l.Z > STRAIGHT_Z - hw - 24 and l.Z < STRAIGHT_Z + hw + 20 then
		return true -- footbridge towers
	end
	if inSpot(ctx.spots, p, pad) then
		return true
	end
	if Land.onFront(ctx.tier, l.X, l.Z, pad) then
		return true -- the track link, the bike rack and the shoe cart (Config/Land; the rest of the paddock road is below Z -160)
	end
	for _, q in Land.frontPads(ctx.tier) do
		if (l.X - q[1]) ^ 2 + (l.Z - q[2]) ^ 2 < (PAD_R + pad) ^ 2 then
			return true -- their buy pads (the track upgrade's, the bikes', the shoes')
		end
	end
	local function near(f: any, along: number, lateral: number): boolean
		local d = p - f.position
		return math.abs(d:Dot(f.forward)) < along and math.abs(d:Dot(f.right)) < lateral
	end
	if near(ctx.path.frames[1], 5, hw + 10) then
		return true -- start-light gantry
	end
	local ai = archFrame(ctx)
	if ai and near(ctx.path.frames[ai], 14, hw + 16) then
		return true
	end
	return false
end

-- ─────────────────────────────── seating ───────────────────────────────
type StandOpt = {
	rows: number,
	rise: number,
	base: number,
	solid: boolean,
	tread: Geometry.PartProps,
	frame: Geometry.PartProps?,
	seatColors: { Color3 }?,
	fanChance: number,
	roof: boolean?,
	roofClear: number?,
	backWall: boolean?,
	rail: boolean?,
}

-- Pixels per stud for a label canvas `width` studs wide: `pps`, or less where the canvas would
-- run past Roblox's 1,024-pixel SurfaceGui side (the plot stands' back bands and roof fascias and
-- the pit wall ran to 1,922-2,396 px, which Roblox draws at the capped resolution anyway).
local CANVAS_CAP = 1024
local function capPps(pps: number, width: number): number
	return math.min(pps, CANVAS_CAP / math.max(width, 1))
end

local function stand(ctx: Ctx, m: Model, spot: Placement.Spot, opt: StandOpt)
	local L, D, R = spot.length, spot.depth, opt.rows
	local dz = D / R
	local cf = spot.cframe
	local function at(x: number, y: number, z: number): CFrame
		return cf * CFrame.new(x, y, z)
	end
	local blocks = math.max(1, math.floor(L / 26 + 0.5))
	local aisle = if blocks > 1 then 1.6 else 0
	local blockL = (L - (blocks - 1) * aisle) / blocks
	local topLast = opt.base + R * opt.rise
	local frameProps = opt.frame or opt.tread
	for r = 0, R - 1 do
		local top = opt.base + (r + 1) * opt.rise
		local z0 = -D / 2 + r * dz
		if opt.solid then
			Geometry.part(m, Vector3.new(L, top, dz), at(0, top / 2, z0 + dz / 2), opt.tread)
		else
			Geometry.part(m, Vector3.new(L, 0.4, dz), at(0, top - 0.2, z0 + dz / 2), opt.tread)
			local rb = if r == 0 then 0 else top - opt.rise
			Geometry.part(m, Vector3.new(L, top - 0.4 - rb, 0.25), at(0, (rb + top - 0.4) / 2, z0 + 0.125), frameProps)
		end
		local seatTop, fz = top, z0 + dz / 2
		for b = 0, blocks - 1 do
			local bx = -L / 2 + b * (blockL + aisle) + blockL / 2
			if opt.seatColors then
				Geometry.part(m, Vector3.new(blockL, 1.1, 0.9), at(bx, top + 0.55, z0 + dz - 0.45), {
					Color = opt.seatColors[(b + r) % #opt.seatColors + 1],
					Material = SMOOTH,
					Name = "Seats",
				})
				seatTop, fz = top + 1.1, z0 + dz - 0.45
			end
			local slots = math.floor(blockL / 2.3)
			for k = 0, slots - 1 do
				if ctx.rng:NextNumber() < opt.fanChance then
					Decor.fan(m, at(bx - blockL / 2 + 1.15 + k * 2.3, seatTop, fz), ctx.rng, ctx.colors.primary)
				end
			end
		end
	end
	if not opt.solid then
		-- raking beams under the treads + back posts
		local slope = opt.rise / dz
		local function yAt(z: number): number
			return opt.base + (z + D / 2) * slope - 0.9
		end
		local za, zb = -D / 2 + 0.3, D / 2 - 0.3
		if yAt(za) < 0.3 then
			za = -D / 2 + (1.2 - opt.base) / slope
		end
		local nb = math.max(2, math.floor(L / 12) + 1)
		for k = 0, nb - 1 do
			local x = -L / 2 + 0.5 + k * (L - 1) / (nb - 1)
			local pa, pb = at(x, yAt(za), za).Position, at(x, yAt(zb), zb).Position
			Geometry.part(m, Vector3.new(0.5, 0.5, (pb - pa).Magnitude), CFrame.lookAt((pa + pb) / 2, pb), frameProps)
			Geometry.part(m, Vector3.new(0.7, yAt(zb), 0.7), at(x, yAt(zb) / 2, zb), frameProps)
		end
	end
	if opt.rail then
		local np = math.max(2, math.floor(L / 8) + 1)
		for k = 0, np - 1 do
			local x = -L / 2 + 0.2 + k * (L - 0.4) / (np - 1)
			Geometry.part(m, Vector3.new(0.25, 3.5, 0.25), at(x, topLast - 0.3 + 1.75, D / 2 - 0.15), frameProps)
		end
		Geometry.part(m, Vector3.new(L, 0.35, 0.35), at(0, topLast + 3.3, D / 2 - 0.15), frameProps)
	end
	if opt.backWall then
		local wallH = topLast + 4.4 -- tall enough to hide the top row's heads from behind
		Geometry.part(m, Vector3.new(L, wallH, 0.6), at(0, wallH / 2, D / 2 + 0.3), { Color = WHITE, Material = Enum.Material.Concrete, Name = "BackWall" })
		Geometry.part(m, Vector3.new(L + 0.4, 0.4, 1), at(0, wallH + 0.2, D / 2 + 0.3), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "Coping" })
		-- concourse doors on the outside face
		-- (centred in every other gap between roof columns, so they never meet a column)
		local doorXs = {}
		if opt.roof then
			local nc = math.max(2, math.floor(L / 16) + 1)
			local step = (L - 1.6) / (nc - 1)
			for g = 0, nc - 2, 2 do
				table.insert(doorXs, -L / 2 + 0.8 + (g + 0.5) * step)
			end
		else
			local nd = math.max(1, math.floor(L / 24))
			for k = 0, nd - 1 do
				table.insert(doorXs, -L / 2 + (k + 0.5) * L / nd)
			end
		end
		for _, x in doorXs do
			Geometry.part(m, Vector3.new(4, 7, 0.2), at(x, 3.5, D / 2 + 0.7), { Color = Color3.fromRGB(34, 36, 40), Material = SMOOTH, Name = "Door" })
			Geometry.part(m, Vector3.new(5, 0.5, 0.6), at(x, 7.25, D / 2 + 0.9), { Color = ctx.colors.primary, Material = SMOOTH, Name = "DoorHood" })
		end
		local band = Geometry.part(m, Vector3.new(L + 0.2, 2.6, 0.8), at(0, topLast - 1.5, D / 2 + 0.3), {
			Color = ctx.colors.primary,
			Material = SMOOTH,
			Name = "BackBand",
		})
		Decor.label(band, Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.secondary, { pps = capPps(12, L + 0.2), repeats = math.max(1, math.floor(L / 40)) })
	end
	if opt.roof then
		local ry = topLast + (opt.roofClear or 9)
		local colZ = D / 2 + 0.3
		local nc = math.max(2, math.floor(L / 16) + 1)
		for k = 0, nc - 1 do
			local x = -L / 2 + 0.8 + k * (L - 1.6) / (nc - 1)
			Geometry.part(m, Vector3.new(1.2, ry, 1.4), at(x, ry / 2, colZ), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Column" })
		end
		local depth = D + 7
		Geometry.part(m, Vector3.new(L + 4, 0.8, depth), at(0, ry + 0.4, colZ + 0.7 - depth / 2), { Color = ctx.colors.primary, Material = SMOOTH, Name = "Roof" })
		for k = 0, nc - 1 do
			local x = -L / 2 + 0.8 + k * (L - 1.6) / (nc - 1)
			Geometry.part(m, Vector3.new(0.8, 0.5, depth - 1), at(x, ry + 1.05, colZ + 0.7 - depth / 2 + 0.5), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "RoofRib" })
		end
		local fz = colZ + 0.7 - depth - 0.25
		local fascia = Geometry.part(m, Vector3.new(L + 4.4, 2.6, 0.5), at(0, ry + 0.1, fz), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "RoofFascia" })
		Decor.label(fascia, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.primary, { pps = capPps(12, L + 4.4), repeats = math.max(1, math.floor(L / 45)) })
		Geometry.part(m, Vector3.new(L + 4.4, 0.3, 0.5), at(0, ry - 1.35, fz), { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "RoofGlow" })
	end
end

-- Dirt Track: whatever seating the fans could find, in two ragged rows facing the dirt. Sun-faded
-- folding chairs (one gone over), upturned crates, a tired sofa and a cool box.
local function chairsDirt(ctx: Ctx, m: Model, spot: Placement.Spot)
	local rng = ctx.rng
	local colors = { ctx.colors.primary, Color3.fromRGB(44, 96, 200), Color3.fromRGB(60, 156, 84), Color3.fromRGB(200, 44, 44), Color3.fromRGB(226, 200, 60) }
	local function at(x: number, z: number, yaw: number): CFrame
		return spot.cframe * CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(yaw), 0)
	end
	local function fan(cf: CFrame, chance: number)
		if rng:NextNumber() < chance then
			Decor.fan(m, cf, rng, ctx.colors.primary)
		end
	end
	-- an empty chair or crate is breakable; one with a fan on it stays put (the fan roll is drawn
	-- before the parts, which draw nothing, so the layout is unchanged)
	local function chair(cf: CFrame, seated: boolean)
		local fabric = {
			Color = colors[rng:NextInteger(1, #colors)]:Lerp(Color3.fromRGB(204, 200, 188), rng:NextNumber(0, 0.4)),
			Material = Enum.Material.Fabric,
			Name = "ChairSeat",
		}
		local withFan = seated and rng:NextNumber() < 0.65
		local into: Instance = if withFan then m else Breakable.new(m, "Chair", cf)
		Geometry.part(into, Vector3.new(1.8, 0.2, 1.6), cf * CFrame.new(0, 1.5, 0), fabric)
		Geometry.part(into, Vector3.new(1.8, 1.8, 0.2), cf * CFrame.new(0, 2.4, 0.9), fabric)
		for _, sx in { -0.95, 0.95 } do
			Geometry.part(into, Vector3.new(0.12, 1.5, 1.6), cf * CFrame.new(sx, 0.75, 0.1), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ChairFrame" })
		end
		if withFan then
			Decor.fan(m, cf * CFrame.new(0, 1.6, 0.1), rng, ctx.colors.primary)
		end
	end
	local function crate(cf: CFrame)
		local color = Palette.Wood:Lerp(Palette.WoodDark, rng:NextNumber(0, 0.5))
		local withFan = rng:NextNumber() < 0.7
		Geometry.part(if withFan then m else Breakable.new(m, "Crate", cf), Vector3.new(1.8, 1.3, 1.6), cf * CFrame.new(0, 0.65, 0), {
			Color = color,
			Material = Enum.Material.WoodPlanks,
			Name = "Crate",
		})
		if withFan then
			Decor.fan(m, cf * CFrame.new(0, 1.3, 0.1), rng, ctx.colors.primary)
		end
	end
	local function sofa(cf: CFrame)
		local cloth = { Color = Color3.fromRGB(112, 98, 72), Material = Enum.Material.Fabric, Name = "Sofa" }
		Geometry.part(m, Vector3.new(4.8, 1.0, 2.2), cf * CFrame.new(0, 0.5, 0), cloth)
		Geometry.part(m, Vector3.new(6.0, 2.2, 0.6), cf * CFrame.new(0, 1.1, 1.4), cloth)
		for _, sx in { -2.7, 2.7 } do
			Geometry.part(m, Vector3.new(0.6, 1.6, 2.2), cf * CFrame.new(sx, 0.8, 0), cloth)
		end
		for k, sx in { -1.2, 1.2 } do
			-- the cushions don't match and one has sagged
			Geometry.part(m, Vector3.new(2.3, 0.35, 2.0), cf * CFrame.new(sx, 1.175, -0.05) * CFrame.Angles(math.rad(if k == 1 then -4 else 2), 0, 0), {
				Color = if k == 1 then Color3.fromRGB(150, 64, 52) else Color3.fromRGB(124, 110, 82),
				Material = Enum.Material.Fabric,
				Name = "Cushion",
			})
			fan(cf * CFrame.new(sx, 1.35, 0.1), 0.6)
		end
	end
	local function coolBox(cf: CFrame)
		local box = Breakable.new(m, "Chair", cf)
		Geometry.part(box, Vector3.new(1.8, 1.1, 1.2), cf * CFrame.new(0, 0.55, 0), { Color = Color3.fromRGB(230, 232, 228), Material = SMOOTH, Name = "CoolBox" })
		Geometry.part(box, Vector3.new(1.9, 0.25, 1.3), cf * CFrame.new(0, 1.225, 0), { Color = Color3.fromRGB(52, 110, 196), Material = SMOOTH, Name = "CoolBoxLid" })
	end
	-- front row
	chair(at(-10.2, -1.6, rng:NextNumber(-12, 12)), true)
	crate(at(-6.6, -1.4, rng:NextNumber(-10, 10)))
	chair(at(-3.0, -1.7, rng:NextNumber(-12, 12)), true)
	chair(at(0.2, -1.3, 180 + rng:NextNumber(-15, 15)) * CFrame.new(0, 1.03, 0) * CFrame.Angles(0, 0, math.rad(90)), false) -- gone over
	crate(at(6.0, -1.6, rng:NextNumber(-10, 10)))
	chair(at(9.8, -1.5, rng:NextNumber(-12, 12)), true)
	-- back row
	sofa(at(-6.6, 1.6, rng:NextNumber(-5, 5)))
	chair(at(0.3, 1.9, rng:NextNumber(-12, 12)), true)
	coolBox(at(4.2, 1.5, rng:NextNumber(10, 30)))
	chair(at(8.2, 2.0, rng:NextNumber(-12, 12)), true)
end

local function chairs(ctx: Ctx, m: Model)
	local spot = ctx.spots.chairs
	if not spot then
		return
	end
	if ctx.tier == 0 then
		chairsDirt(ctx, m, spot)
		return
	end
	local colors = { ctx.colors.primary, Color3.fromRGB(44, 96, 200), Color3.fromRGB(60, 156, 84), Color3.fromRGB(200, 44, 44), ctx.colors.secondary }
	for row, z in { -1.6, 1.8 } do
		for k = 0, 5 do
			local x = -10 + k * 4 + (if row == 2 then 1 else 0)
			local cf = spot.cframe * CFrame.new(x, 0, z) * CFrame.Angles(0, math.rad(ctx.rng:NextNumber(-8, 8)), 0)
			local c = colors[ctx.rng:NextInteger(1, #colors)]
			local fabric = { Color = c, Material = Enum.Material.Fabric, Name = "ChairSeat" }
			-- empty chairs are breakable; a fan's chair stays put (the roll comes before the parts)
			local withFan = ctx.rng:NextNumber() < 0.6
			local into: Instance = if withFan then m else Breakable.new(m, "Chair", cf)
			Geometry.part(into, Vector3.new(1.8, 0.2, 1.6), cf * CFrame.new(0, 1.5, 0), fabric)
			Geometry.part(into, Vector3.new(1.8, 1.8, 0.2), cf * CFrame.new(0, 2.4, 0.9), fabric)
			for _, sx in { -0.95, 0.95 } do
				Geometry.part(into, Vector3.new(0.12, 1.5, 1.6), cf * CFrame.new(sx, 0.75, 0.1), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ChairFrame" })
			end
			if withFan then
				Decor.fan(m, cf * CFrame.new(0, 1.6, 0.1), ctx.rng, ctx.colors.primary)
			end
		end
	end
end

local function bleachers(ctx: Ctx, m: Model)
	local spot = ctx.spots.bleach1
	if spot then
		stand(ctx, m, spot, {
			rows = 4,
			rise = 1.4,
			base = 0.9,
			solid = false,
			tread = { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Plank" },
			frame = { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Frame" },
			fanChance = 0.45,
		})
	end
end

local function stand1(ctx: Ctx, m: Model)
	local spot = ctx.spots.stand1
	if spot then
		stand(ctx, m, spot, {
			rows = 6,
			rise = 1.8,
			base = 1.0,
			solid = false,
			tread = { Color = Palette.Steel, Material = Enum.Material.DiamondPlate, Name = "Tread" },
			frame = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Frame" },
			seatColors = { ctx.colors.primary, ctx.colors.secondary },
			fanChance = 0.4,
			rail = true,
		})
	end
end

local function stand2(ctx: Ctx, m: Model)
	local spot = ctx.spots.stand2
	if spot then
		stand(ctx, m, spot, {
			rows = 8,
			rise = 2.0,
			base = 1.2,
			solid = true,
			tread = { Color = Palette.Concrete, Material = Enum.Material.Concrete, Name = "Step" },
			seatColors = { ctx.colors.primary, ctx.colors.secondary },
			fanChance = 0.36,
			roof = true,
			roofClear = 8,
			backWall = true,
		})
	end
end

local function stand3(ctx: Ctx, m: Model)
	local spot = ctx.spots.stand3
	if spot then
		stand(ctx, m, spot, {
			rows = 10,
			rise = 2.2,
			base = 1.5,
			solid = true,
			tread = { Color = Color3.fromRGB(196, 196, 192), Material = Enum.Material.Concrete, Name = "Step" },
			seatColors = { ctx.colors.primary, ctx.colors.primary, ctx.colors.secondary },
			fanChance = 0.34,
			roof = true,
			roofClear = 10,
			backWall = true,
		})
	end
end

-- ─────────────────────────────── signage ───────────────────────────────
-- Dirt Track: the garage's plywood sign nailed crooked to two mismatched posts, an off-cut tacked
-- on under it.
local function sponsorSignDirt(m: Model, spot: Placement.Spot)
	local cf = spot.cframe
	local post = { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Post" }
	local board = Geometry.part(m, Vector3.new(12, 4, 0.3), cf * CFrame.new(0, 5.6, 0) * CFrame.Angles(0, 0, math.rad(-3)), {
		Color = Color3.fromRGB(222, 206, 170),
		Material = Enum.Material.WoodPlanks,
		Name = "Plywood",
	})
	Decor.label(board, Enum.NormalId.Front, "MO'S GARAGE", Color3.fromRGB(180, 30, 30), { font = Decor.MARKER })
	Geometry.part(m, Vector3.new(0.4, 7.6, 0.4), cf * CFrame.new(-5, 3.6, 0.35) * CFrame.Angles(0, 0, math.rad(2)), post)
	Geometry.part(m, Vector3.new(0.55, 7.0, 0.45), cf * CFrame.new(5.1, 3.3, 0.4) * CFrame.Angles(0, 0, math.rad(-4)), post)
	-- the off-cut is nailed to the board's corner and a stub stake knocked in behind it
	local offcut = Geometry.part(m, Vector3.new(7, 1.4, 0.22), cf * CFrame.new(-1.7, 2.75, -0.26) * CFrame.Angles(0, 0, math.rad(5)), {
		Color = Palette.Wood,
		Material = Enum.Material.WoodPlanks,
		Name = "Offcut",
	})
	Geometry.part(m, Vector3.new(0.3, 3.2, 0.3), cf * CFrame.new(-3.2, 1.2, 0), { Color = Palette.Wood, Material = Enum.Material.Wood, Name = "Post" })
	Decor.label(offcut, Enum.NormalId.Front, "CHEAP TYRES", Color3.fromRGB(30, 28, 26), { font = Decor.MARKER })
end

local function sponsorSign(ctx: Ctx, m: Model)
	local spot = ctx.spots.sign1
	if not spot then
		return
	end
	if ctx.tier == 0 then
		sponsorSignDirt(m, spot)
		return
	end
	local cf = spot.cframe
	local board = Geometry.part(m, Vector3.new(12, 4, 0.3), cf * CFrame.new(0, 5.6, 0), { Color = Color3.fromRGB(222, 206, 170), Material = Enum.Material.WoodPlanks, Name = "Plywood" })
	Decor.label(board, Enum.NormalId.Front, "MO'S GARAGE", Color3.fromRGB(180, 30, 30), { font = Decor.MARKER })
	for _, x in { -5, 5 } do
		Geometry.part(m, Vector3.new(0.4, 7.6, 0.4), cf * CFrame.new(x, 3.8, 0.35), { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Post" })
	end
end

local function boards(ctx: Ctx, m: Model)
	local a = TL.analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local led = ctx.owned.t_led == true
	-- with armco the boards sit just behind the rails, raised clear of them on two legs;
	-- otherwise they stand on the grass
	local raised = ctx.owned.t_armco == true
	local behind = if raised then 0.9 else 1.6
	local cy = if raised then 3.55 else 0.9
	local k = ctx.plotIndex
	for i = 1, a.n, 4 do
		if a.weight[i] == 0 then
			local f = frames[i]
			for _, side in { -1, 1 } do
				local off = TL.barrierOffset(a, hw, i, side) + behind
				local p = f.position + f.right * side * off
				p = Vector3.new(p.X, 0, p.Z)
				local ok = TL.clear(ctx, a, i, side * off)
				for _, d in { -5, 0, 5 } do
					local q = p + f.forward * d
					if ok and (blocked(ctx, q, 0.5) or nearSeats(ctx, q, 10)) then
						ok = false
					end
				end
				if ok then
					k += 1
					local look = flat(-f.right * side)
					local base = CFrame.lookAt(p, p + look)
					local b = Decor.board(m, base * CFrame.new(0, cy, 0), 10, 1.8, Decor.sponsor(k), led)
					if led then
						CollectionService:AddTag(b, "LEDBoard")
					end
					if raised then
						for _, x in { -3.8, 3.8 } do
							Geometry.part(m, Vector3.new(0.25, cy - 0.9, 0.25), base * CFrame.new(x, (cy - 0.9) / 2, 0.275), {
								Color = Palette.SteelDark,
								Material = Enum.Material.Metal,
								CanCollide = false,
								Name = "BoardLeg",
							})
						end
					end
				end
			end
		end
	end
end

local function banners(ctx: Ctx, m: Model)
	local a = TL.analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local k = ctx.plotIndex + 3
	local side = 1
	local function try(i: number, sd: number): boolean
		if a.weight[i] >= 0.5 then
			return false
		end
		local f = frames[i]
		local off = TL.barrierOffset(a, hw, i, sd) + 7
		local p = f.position + f.right * sd * off
		p = Vector3.new(p.X, 0, p.Z)
		if not TL.clear(ctx, a, i, sd * off) then
			return false
		end
		for _, d in { -11, 0, 11 } do
			local q = p + flat(f.forward) * d
			if blocked(ctx, q, 3) or nearSeats(ctx, q, 14) or Placement.distToTrack(a.grid, q, off + 8) < off - 2 then
				return false
			end
		end
		k += 1
		local cf = CFrame.lookAt(p, p + flat(-f.right * sd))
		Decor.board(m, cf * CFrame.new(0, 6.6, 0), 20, 6, Decor.sponsor(k), false, true).Name = "Banner"
		for _, x in { -10.3, 10.3 } do
			Geometry.part(m, Vector3.new(0.5, 10.2, 0.5), cf * CFrame.new(x, 5.1, 0), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "BannerPole" })
		end
		return true
	end
	for target = 1, a.n, 30 do
		for o = 0, 12 do
			local i = ((target - 1 + o) % a.n) + 1
			if try(i, side) then
				side = -side
				break
			elseif try(i, -side) then
				break
			end
		end
	end
end

-- ─────────────────────────────── start lights ───────────────────────────────
local function startLights(ctx: Ctx, m: Model)
	local f = ctx.path.frames[1]
	local hw = ctx.path.track.width / 2
	local base = Vector3.new(f.position.X, 0, f.position.Z)
	local G = CFrame.lookAt(base, base + flat(f.forward)) -- X = track right; +Z faces approaching cars
	local legOff = hw + 1.5
	for _, sx in { -1, 1 } do
		Geometry.part(m, Vector3.new(1.4, 14.6, 1.4), G * CFrame.new(sx * legOff, 7.3, 0), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "GantryLeg" })
	end
	local beam = Geometry.part(m, Vector3.new(2 * legOff + 1.6, 2, 1.6), G * CFrame.new(0, 14, 0), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "GantryBeam" })
	Decor.label(beam, Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.primary, { pps = 16, repeats = 2 })
	Decor.label(beam, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.primary, { pps = 16, repeats = 2 })
	for k = 1, 5 do
		local x = (k - 3) * 2.6
		Geometry.part(m, Vector3.new(2, 3.8, 1), G * CFrame.new(x, 11.1, 0), { Color = Palette.Black, Material = SMOOTH, Name = "LightPod" })
		for _, y in { 12.0, 10.2 } do
			local bulb = Geometry.ball(m, 1.0, G * CFrame.new(x, y, 0.45), { Color = Color3.fromRGB(70, 6, 6), Material = SMOOTH, Name = "StartLight" })
			bulb:SetAttribute("Index", k)
			CollectionService:AddTag(bulb, "StartLight")
		end
	end
end

-- ─────────────────────────────── pit lane ───────────────────────────────
local function pitLane(ctx: Ctx, m: Model)
	local hw = ctx.path.track.width / 2
	local S = TL.PIT_HALF_SPAN
	local ze = STRAIGHT_Z - hw -- paddock-side track edge
	local zi, zo = ze - 3, ze - 13 -- lane inner/outer edges
	local asphalt = { Color = Color3.fromRGB(62, 62, 66), Material = Enum.Material.Asphalt, Name = "PitLane" }
	-- the lane and its entry and exit tapers, on the track's own chords (Build/TrackEdge), so the
	-- shoulder and verge beside the tapers meet its edge exactly
	TL.edgeQuads(ctx, "lane", function(p1, p2, p3, p4)
		Geometry.quad(m, p1, p2, p3, p4, 1, asphalt)
	end)
	local line = { Color = Palette.Line, Material = SMOOTH, Name = "PitLine" }
	-- the outer line turns onto each taper's slanted edge at X S: half the turn's angle, as a
	-- tangent, gives a clean mitre for 0.4-wide lines with square ends (each runs 0.2 * that past
	-- the corner of the two centrelines, so their outer edges meet on the outer mitre point)
	local reach = TrackEdge.PIT_REACH
	local halfTurn = (math.sqrt((reach - S) ^ 2 + (ze - zo) ^ 2) - (reach - S)) / (ze - zo) -- tan(turn / 2)
	Geometry.part(m, Vector3.new(2 * S - 0.4, 0.2, 0.4), ctx.CF(0, SY, zi - 0.3), line)
	Geometry.part(m, Vector3.new(2 * (S - 0.1 * halfTurn), 0.2, 0.4), ctx.CF(0, SY, zo + 0.3), line)
	Geometry.part(m, Vector3.new(2 * S - 0.4, 0.2, 0.3), ctx.CF(0, SY, zi - 5), { Color = Color3.fromRGB(240, 200, 40), Material = SMOOTH, Name = "FastLaneLine" })
	for _, gx in { -51, -17, 17, 51 } do
		Geometry.part(m, Vector3.new(12, 0.2, 3.6), ctx.CF(gx, SY, zo + 2.3), { Color = ctx.colors.primary, Material = SMOOTH, Name = "PitBox" })
	end
	-- pit wall with a team-colour cap, branding toward the track, and a car collider
	local wall = Geometry.part(m, Vector3.new(2 * S - 0.4, 3.2, 1), ctx.CF(0, 1.6, ze - 1.5), { Color = WHITE, Material = Enum.Material.Concrete, Name = "PitWall" })
	Decor.label(wall, Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.primary, { pps = capPps(8, 2 * S - 0.4), repeats = 6 })
	Geometry.part(m, Vector3.new(2 * S - 0.2, 0.4, 1.2), ctx.CF(0, 3.3, ze - 1.5), { Color = ctx.colors.primary, Material = SMOOTH, Name = "PitWallCap" })
	Geometry.part(m, Vector3.new(2 * S, 4, 1.6), ctx.CF(0, 2, ze - 1.5), {
		Transparency = 1,
		CastShadow = false,
		CanQuery = false,
		CollisionGroup = "CarBarrier",
		Name = "Collider",
	})
	-- Owner, play-test 2026-12-01: the way in and out was far too tight. The lane's entry and exit
	-- taper over TrackEdge.PIT_TAPER (66) now, and the pit wall ends in a pointed nose in team colour
	-- at each end, 6 studs long, so a car cutting in late or rejoining glances off it instead of
	-- meeting a square end. Its collider (frictionless like every car stop) is a little wider.
	local function at(x: number, y: number, z: number): Vector3
		return ctx.origin:PointToWorldSpace(Vector3.new(x, y, z))
	end
	local nose = { Color = ctx.colors.primary, Material = SMOOTH, Name = "PitWallNose" }
	local noseHit = {
		Transparency = 1,
		CastShadow = false,
		CanQuery = false,
		CollisionGroup = "CarBarrier",
		Name = "Collider",
	}
	for _, s in { -1, 1 } do
		for _, dz in { -0.5, 0.5 } do
			Geometry.rightWedge(m, at(s * (S - 0.2), 3.2, ze - 1.5), at(s * (S + 6), 3.2, ze - 1.5), at(s * (S - 0.2), 3.2, ze - 1.5 + dz), 3.2, nose)
		end
		for _, dz in { -0.8, 0.8 } do
			Geometry.rightWedge(m, at(s * S, 4, ze - 1.5), at(s * (S + 6.4), 4, ze - 1.5), at(s * S, 4, ze - 1.5 + dz), 4, noseHit)
		end
	end
	-- the lane's outer line follows each taper's slanted edge (from the lane's corner at X S, zo to
	-- the tip on the track edge at X PIT_REACH), 0.3 in from it like the straight line, mitred onto
	-- the straight line's end (no notch in the edge line at the corner) and stopping short of the
	-- track's edge line. Where the two overlap inside the corner the slanted one is 0.02 taller (top
	-- 0.01 higher, so no z-fighting; its bottom 0.01 lower, still sunk in the asphalt).
	for _, s in { -1, 1 } do
		local e0 = Vector3.new(s * S, 0, zo)
		local run = Vector3.new(s * (reach - S), 0, ze - zo)
		local dir = run.Unit
		local inward = Vector3.new(-dir.Z * s, 0, dir.X * s) -- square to the edge, into the lane
		local inset = inward * 0.3
		-- along the edge: from 0.2 * halfTurn before the centrelines' corner (0.3 * halfTurn along
		-- from e0 + inset) to where its inner corner is 0.2 short of the track edge (ze)
		local t0 = 0.1 * halfTurn
		local t1 = (ze - 0.2 - zo - (inset + inward * 0.2).Z) / dir.Z
		if t1 > t0 then
			local a = e0 + inset + dir * t0
			local b = e0 + inset + dir * t1
			local mid = (a + b) / 2
			local cf = CFrame.lookAt(at(mid.X, SY, mid.Z), at(b.X, SY, b.Z))
			Geometry.part(m, Vector3.new(0.4, 0.22, t1 - t0), cf, line)
		end
	end
	-- pit-wall stand (engineers' gantry) straddling the wall
	local sx, sz = 28, ze - 1.5
	if ctx.owned.t_fence then
		local gantryX = if ctx.owned.t_lights then ctx.origin:PointToObjectSpace(ctx.path.frames[1].position).X else math.huge
		-- catch fence on the wall, split around the stand
		for _, run in { { -S, sx - 8.6 }, { sx + 8.6, S } } do
			local len = run[2] - run[1]
			local cx = (run[1] + run[2]) / 2
			Geometry.part(m, Vector3.new(len, 5.5, 0.1), ctx.CF(cx, 3.6 + 2.75, sz), {
				Color = Palette.SteelDark,
				Material = Enum.Material.Metal,
				Transparency = 0.8,
				CanCollide = false,
				CastShadow = false,
				Name = "CatchMesh",
			})
			local np = math.max(1, math.floor(len / 10 + 0.5))
			for k = 0, np do
				local x = run[1] + 0.2 + k * (len - 0.4) / np
				if math.abs(x - gantryX) > 2.5 then
					Geometry.part(m, Vector3.new(0.3, 5.8, 0.3), ctx.CF(x, 3.5 + 2.9, sz), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "CatchPost" })
				end
			end
		end
	end
	Geometry.part(m, Vector3.new(16, 3.6, 2.8), ctx.CF(sx, 1.8, sz), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "StandBase" })
	for _, dx in { -7.6, 7.6 } do
		for _, dz in { -1.2, 1.2 } do
			Geometry.part(m, Vector3.new(0.3, 4.4, 0.3), ctx.CF(sx + dx, 5.8, sz + dz), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "StandPost" })
		end
	end
	Geometry.part(m, Vector3.new(16.6, 0.4, 3.4), ctx.CF(sx, 8.2, sz), { Color = ctx.colors.primary, Material = SMOOTH, Name = "StandRoof" })
	-- monitors at the track edge of the stand, screens facing the engineers on the lane side
	for k = -1, 1 do
		Geometry.part(m, Vector3.new(0.3, 1.6, 0.3), ctx.CF(sx + k * 4.5, 4.4, sz + 0.6), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "MonitorArm" })
		Geometry.part(m, Vector3.new(2.4, 1.4, 0.3), ctx.CF(sx + k * 4.5, 5.9, sz + 0.6), { Color = Palette.Black, Material = SMOOTH, Name = "MonitorBody" })
		Geometry.part(m, Vector3.new(2.1, 1.1, 0.1), ctx.CF(sx + k * 4.5, 5.9, sz + 0.4), { Color = Color3.fromRGB(40, 110, 220), Material = Enum.Material.Neon, Name = "Monitor" })
	end
end

local function pitCrew(ctx: Ctx, m: Model)
	local hw = ctx.path.track.width / 2
	local zo = STRAIGHT_Z - hw - 13
	-- on the pit lane at their boxes (2026-11-22: the garage lane runs along the garages' mouths,
	-- where they used to stand), the lollipop at the front of the box, the six stepped out toward
	-- the box's outer end; both crews on the east boxes, off the track link's end (Config/Land PIT_CREW)
	local z, y = zo + 1.6, SY
	local crew = Land.PIT_CREW
	for _, gx in crew.boxes do
		local side = if gx > 0 then 1 else -1
		for k, dx in crew.dx do
			local cf = ctx.CF(gx + side * dx, y, z + (if k % 2 == 0 then -1.2 else 0), 180) -- facing the track
			Decor.person(m, cf, ctx.colors.primary, ctx.rng, ctx.colors.secondary)
		end
		-- lollipop
		local cf = ctx.CF(gx, y, z + 2.4, 180)
		Decor.person(m, cf, ctx.colors.primary, ctx.rng, ctx.colors.secondary)
		Geometry.part(m, Vector3.new(0.2, 4.6, 0.2), cf * CFrame.new(1.05, 4.1, -0.5), { Color = Palette.Black, Material = SMOOTH, Name = "LollipopPole" })
		Geometry.cylinder(m, 0.2, 2.2, cf * CFrame.new(1.05, 6.8, -0.5) * CFrame.Angles(0, math.rad(90), 0), { Color = Color3.fromRGB(220, 30, 30), Material = SMOOTH, Name = "Lollipop" })
	end
end

-- ─────────────────────────────── tower / screen ───────────────────────────────
local function tower(ctx: Ctx, m: Model)
	local spot = ctx.spots.tower
	if not spot then
		return
	end
	local cf = spot.cframe
	Geometry.part(m, Vector3.new(8, 0.8, 8), cf * CFrame.new(0, 0.4, 0), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "Plinth" })
	Geometry.part(m, Vector3.new(5, 38, 3), cf * CFrame.new(0, 19.8, 0.5), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "Pylon" })
	local screen = Geometry.part(m, Vector3.new(4.4, 28, 0.2), cf * CFrame.new(0, 20.8, -1.1), { Color = Palette.Black, Material = SMOOTH, Name = "TowerScreen" })
	local gui = Instance.new("SurfaceGui")
	gui.Name = "TowerGui"
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0
	gui.Brightness = 1.4
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Padding = UDim.new(0.012, 0)
	list.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0.04, 0)
	pad.Parent = gui
	local order = 0
	local function row(name: string, text: string, h: number, color: Color3)
		order += 1
		local t = Instance.new("TextLabel")
		t.Name = name
		t.LayoutOrder = order
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(0.9, h)
		t.FontFace = Decor.FONT
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.Parent = gui
	end
	local white = Color3.new(1, 1, 1)
	-- the server writes RecordTime, LapCount and FanCount
	row("Code", string.upper(ctx.team.name), 0.1, ctx.colors.accent)
	row("Gap1", " ", 0.03, white)
	row("Title", "LAP", 0.055, white)
	row("Title2", "RECORD", 0.055, white)
	row("RecordTime", "--.---", 0.08, Color3.fromRGB(255, 214, 0))
	row("Gap2", " ", 0.05, white)
	row("LapsTitle", "LAPS", 0.055, white)
	row("LapCount", "0", 0.09, ctx.colors.accent)
	row("Gap3", " ", 0.05, white)
	row("FansTitle", "FANS", 0.055, white)
	row("FanCount", "0", 0.09, ctx.colors.accent)
	gui.Parent = screen
	CollectionService:AddTag(screen, "TimingTower")
	local cap = Geometry.part(m, Vector3.new(5.6, 3, 3.6), cf * CFrame.new(0, 40.3, 0.5), { Color = ctx.colors.primary, Material = SMOOTH, Name = "Cap" })
	Decor.label(cap, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.secondary)
	Decor.label(cap, Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.secondary)
end

local function bigScreen(ctx: Ctx, m: Model)
	local spot = ctx.spots.screen
	if not spot then
		return
	end
	local cf = spot.cframe
	for _, x in { -14, 14 } do
		Geometry.part(m, Vector3.new(1.6, 8, 1.6), cf * CFrame.new(x, 4, 0), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ScreenLeg" })
	end
	local frame = Geometry.part(m, Vector3.new(38, 18, 1.4), cf * CFrame.new(0, 17, 0), { Color = Palette.Black, Material = SMOOTH, Name = "ScreenFrame" })
	Decor.label(frame, Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.primary, { pps = 10 })
	Geometry.part(m, Vector3.new(38.4, 0.6, 2), cf * CFrame.new(0, 26.3, 0), { Color = ctx.colors.primary, Material = SMOOTH, Name = "ScreenCap" })
	local display = Geometry.part(m, Vector3.new(36, 16, 0.2), cf * CFrame.new(0, 17, -0.8), { Color = Palette.Black, Material = SMOOTH, Name = "Display" })
	local gui = Decor.label(display, Enum.NormalId.Front, string.upper(ctx.team.name), Color3.new(1, 1, 1), {
		pps = 12,
		glow = true,
		bg = ctx.colors.primary:Lerp(Color3.new(0, 0, 0), 0.55),
		name = "ScreenGui",
	})
	local live = Instance.new("TextLabel")
	live.Name = "Live"
	live.BackgroundColor3 = Color3.fromRGB(220, 30, 30)
	live.BorderSizePixel = 0
	live.Size = UDim2.fromScale(0.14, 0.12)
	live.Position = UDim2.fromScale(0.03, 0.05)
	live.FontFace = Decor.FONT
	live.Text = "LIVE"
	live.TextScaled = true
	live.TextColor3 = Color3.new(1, 1, 1)
	live.Parent = gui:FindFirstChildOfClass("Frame")
	CollectionService:AddTag(display, "BigScreen")
end

-- ─────────────────────────────── floodlights ───────────────────────────────
local function floodlights(ctx: Ctx, m: Model)
	local a = TL.analyze(ctx)
	local frames = ctx.path.frames
	local hw = ctx.path.track.width / 2
	local N = 8
	local H = 32
	for k = 0, N - 1 do
		local target = math.floor(k * a.n / N) + 6
		local placed = false
		for o = 0, 14 do
			for _, side in { a.outside[((target - 1) % a.n) + 1], -a.outside[((target - 1) % a.n) + 1] } do
				if placed then
					continue
				end
				local i = ((target - 1 + o) % a.n) + 1
				local f = frames[i]
				local off = TL.barrierOffset(a, hw, i, side) + 12
				local p = f.position + f.right * side * off
				p = Vector3.new(p.X, 0, p.Z)
				if TL.clear(ctx, a, i, side * off) and not blocked(ctx, p, 5) then
					placed = true
					local cf = CFrame.lookAt(p, p + flat(-f.right * side))
					Geometry.part(m, Vector3.new(3.6, 0.6, 3.6), cf * CFrame.new(0, 0.3, 0), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "PylonBase" })
					local steel = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Truss" }
					for _, dx in { -1.3, 1.3 } do
						for _, dz in { -1.3, 1.3 } do
							Geometry.part(m, Vector3.new(0.35, H, 0.35), cf * CFrame.new(dx, 0.6 + H / 2, dz), steel)
						end
					end
					for y = 6, H - 2, 6 do
						for _, s in { -1, 1 } do
							Geometry.part(m, Vector3.new(2.25, 0.25, 0.25), cf * CFrame.new(0, y, s * 1.3), steel)
							Geometry.part(m, Vector3.new(0.25, 0.25, 2.25), cf * CFrame.new(s * 1.3, y, 0), steel)
						end
					end
					Geometry.part(m, Vector3.new(3.6, 0.4, 3.6), cf * CFrame.new(0, 0.6 + H + 0.2, 0), { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "TopDeck" })
					Geometry.part(m, Vector3.new(0.8, 3, 0.8), cf * CFrame.new(0, H + 2.5, -0.6), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LampMount" })
					local head = cf * CFrame.new(0, H + 4, -0.6) * CFrame.Angles(math.rad(-25), 0, 0)
					Geometry.part(m, Vector3.new(9, 4.6, 1), head, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LampFrame" })
					local face = Geometry.part(m, Vector3.new(8.4, 4, 0.2), head * CFrame.new(0, 0, -0.55), {
						Color = Color3.fromRGB(255, 248, 228),
						Material = Enum.Material.Neon,
						CastShadow = false,
						Name = "LampFace",
					})
					local light = Instance.new("SpotLight")
					light.Name = "NightLight"
					light.Range = 60
					light.Angle = 80
					light.Brightness = 3
					light.Color = Color3.fromRGB(255, 244, 222)
					light.Face = Enum.NormalId.Front
					light.Parent = face
					CollectionService:AddTag(light, "NightLight")
				end
			end
			if placed then
				break
			end
		end
	end
end

-- ─────────────────────────────── footbridge / podium / arch / harbour ───────────────────────────────
local function footbridge(ctx: Ctx, m: Model)
	local hw = ctx.path.track.width / 2
	local zin, zout = STRAIGHT_Z + hw + 12, STRAIGHT_Z - hw - 17.5
	for _, z in { zin, zout } do
		Geometry.part(m, Vector3.new(7, 18, 7), ctx.CF(BRIDGE_X, 9, z), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "BridgeTower" })
		Geometry.part(m, Vector3.new(7.2, 1, 7.2), ctx.CF(BRIDGE_X, 18.5, z), { Color = ctx.colors.primary, Material = SMOOTH, Name = "TowerCap" })
		for _, s in { -1, 1 } do
			Geometry.part(m, Vector3.new(0.2, 12, 2), ctx.CF(BRIDGE_X + s * 3.55, 9, z), { Color = Color3.fromRGB(150, 200, 225), Material = Enum.Material.Glass, Transparency = 0.3, Name = "TowerGlass" })
		end
	end
	local span = zin - zout
	local mid = (zin + zout) / 2
	Geometry.part(m, Vector3.new(6, 1.6, span - 7), ctx.CF(BRIDGE_X, 15.4, mid), { Color = WHITE, Material = SMOOTH, Name = "Deck" })
	for _, s in { -1, 1 } do
		local fascia = Geometry.part(m, Vector3.new(0.4, 3.2, span - 7), ctx.CF(BRIDGE_X + s * 3.2, 15.4, mid), { Color = ctx.colors.primary, Material = SMOOTH, Name = "BridgeFascia" })
		Decor.label(fascia, if s < 0 then Enum.NormalId.Left else Enum.NormalId.Right, string.upper(ctx.team.name) .. "  •  " .. Decor.sponsor(ctx.plotIndex)[1], ctx.colors.secondary, { pps = 10, repeats = 2 })
		Geometry.part(m, Vector3.new(0.2, 1.6, span - 7), ctx.CF(BRIDGE_X + s * 2.8, 17.0, mid), { Color = Color3.fromRGB(150, 200, 225), Material = Enum.Material.Glass, Transparency = 0.45, Name = "Railing" })
	end
	Geometry.part(m, Vector3.new(6.8, 0.3, span - 7), ctx.CF(BRIDGE_X, 13.65, mid), { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "BridgeGlow" })
end

local function podium(ctx: Ctx, m: Model)
	local x0, z0 = -130, -176
	local white = { Color = WHITE, Material = SMOOTH, Name = "Step" }
	local gold = Color3.fromRGB(222, 182, 64)
	local metal = { Color = gold, Material = Enum.Material.Metal, Reflectance = 0.25, Name = "Trophy" }
	local function trophy(x: number, y: number, scale: number)
		Geometry.cylinder(m, 0.4 * scale, 1.4 * scale, ctx.CF(x, y + 0.2 * scale, z0) * CFrame.Angles(0, 0, math.rad(90)), metal)
		Geometry.cylinder(m, 0.9 * scale, 0.3 * scale, ctx.CF(x, y + 0.85 * scale, z0) * CFrame.Angles(0, 0, math.rad(90)), metal)
		Geometry.cylinder(m, 1.3 * scale, 1.3 * scale, ctx.CF(x, y + 1.95 * scale, z0) * CFrame.Angles(0, 0, math.rad(90)), metal)
		for _, s in { -1, 1 } do
			Geometry.part(m, Vector3.new(0.2 * scale, 0.9 * scale, 0.2 * scale), ctx.CF(x + s * 0.72 * scale, y + 2 * scale, z0), metal)
		end
	end
	for _, s in { { 0, 3, "1", 1.15 }, { -6, 2, "2", 0.9 }, { 6, 1.2, "3", 0.8 } } do
		local step = Geometry.part(m, Vector3.new(6, s[2], 5), ctx.CF(x0 + s[1], s[2] / 2, z0), white)
		Decor.label(step, Enum.NormalId.Back, s[3], ctx.colors.primary)
		Geometry.part(m, Vector3.new(6.2, 0.3, 5.2), ctx.CF(x0 + s[1], s[2] - 0.1, z0), { Color = ctx.colors.primary, Material = SMOOTH, Name = "StepTrim" })
		trophy(x0 + s[1], s[2] + 0.05, s[4])
		Geometry.cylinder(m, 1.4, 0.5, ctx.CF(x0 + s[1] + 2.2, s[2] + 0.75, z0 - 1.5) * CFrame.Angles(0, 0, math.rad(90)), {
			Color = Color3.fromRGB(30, 90, 50),
			Material = Enum.Material.Glass,
			Name = "Champagne",
		})
	end
	-- step-and-repeat backdrop with a team header
	local wall = Geometry.part(m, Vector3.new(22, 12, 0.6), ctx.CF(x0, 6, z0 - 2.8), { Color = WHITE, Material = SMOOTH, Name = "Backdrop" })
	local gui = Instance.new("SurfaceGui")
	gui.Name = "StepRepeat"
	gui.Face = Enum.NormalId.Back
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 14
	gui.LightInfluence = 0.6
	local grid = Instance.new("UIGridLayout")
	grid.CellSize = UDim2.fromScale(1 / 3, 1 / 5)
	grid.CellPadding = UDim2.new()
	grid.Parent = gui
	for k = 0, 14 do
		local sp = Decor.sponsor(ctx.plotIndex + k * 3 + (k // 3))
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.FontFace = Decor.FONT
		t.Text = if k % 2 == 0 then sp[1] else string.upper(ctx.team.name)
		t.TextWrapped = true
		t.TextScaled = true
		local ink: Color3 = if k % 2 == 0 then sp[2] else ctx.colors.primary
		t.TextColor3 = ink
		if contrast(ink, WHITE) < 2.2 then
			-- a colour too light to read on the white wall (lime, sunflower, silver): the brand's
			-- wordmark colour (the team's second colour), edged in the light one
			t.TextColor3 = if k % 2 == 0 then sp[3] else ctx.colors.secondary
			t.TextStrokeColor3 = ink
			t.TextStrokeTransparency = 0
		end
		local c = Instance.new("UIPadding")
		c.PaddingLeft = UDim.new(0.08, 0)
		c.PaddingRight = UDim.new(0.08, 0)
		c.PaddingTop = UDim.new(0.25, 0)
		c.PaddingBottom = UDim.new(0.25, 0)
		c.Parent = t
		t.Parent = gui
	end
	gui.Parent = wall
	Geometry.part(m, Vector3.new(22.2, 0.5, 0.8), ctx.CF(x0, 12.25, z0 - 2.8), { Color = ctx.colors.primary, Material = SMOOTH, Name = "BackdropCap" })
	Geometry.part(m, Vector3.new(24, 0.6, 8), ctx.CF(x0, 12.9, z0 - 0.5), { Color = ctx.colors.secondary, Material = SMOOTH, Name = "Canopy" })
	Geometry.part(m, Vector3.new(24.2, 0.3, 8.2), ctx.CF(x0, 12.45, z0 - 0.5), { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "CanopyGlow" })
	for _, dx in { -11.5, 11.5 } do
		Geometry.part(m, Vector3.new(0.5, 12.3, 0.5), ctx.CF(x0 + dx, 6.15, z0 + 3), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "CanopyPost" })
	end
end

local function arch(ctx: Ctx, m: Model)
	local ai = archFrame(ctx)
	if not ai then
		return
	end
	local f = ctx.path.frames[ai]
	local hw = ctx.path.track.width / 2
	local R = hw + ARCH_GAP
	local base = Vector3.new(f.position.X, 0, f.position.Z)
	local A = CFrame.lookAt(base, base + flat(f.forward))
	local segs = 24
	local T = 2.4 -- steel box section
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ArchSteel" }
	-- frame for a segment centred at angle t on the ring at depth dz: X = along the track,
	-- Y = radial (outward), Z = tangent
	local function segCF(t: number, dz: number, radius: number): CFrame
		local u = A.RightVector * math.cos(t) + Vector3.yAxis * math.sin(t)
		local pos = A:PointToWorldSpace(Vector3.new(0, 0, dz)) + u * radius
		return CFrame.fromMatrix(pos, A.LookVector, u)
	end
	local chord = 2 * R * math.sin(math.pi / segs / 2)
	for _, dz in { -4, 4 } do
		for k = 0, segs - 1 do
			local t = math.pi * (k + 0.5) / segs
			local w = if k % 2 == 0 then T else T + 0.2 -- alternate widths: overlapping joints never share a face
			Geometry.part(m, Vector3.new(w, T, chord + 0.4), segCF(t, dz, R), steel)
			for _, rr in { R - T / 2 - 0.15, R + T / 2 + 0.15 } do
				local len = 2 * rr * math.sin(math.pi / segs / 2) + 0.1
				local led = Geometry.part(m, Vector3.new(if k % 2 == 0 then 1.2 else 1.4, 0.3, len), segCF(t, dz, rr), {
					Color = ctx.colors.accent,
					Material = Enum.Material.Neon,
					CastShadow = false,
					Name = "ArchLED",
				})
				led:SetAttribute("Step", k)
				CollectionService:AddTag(led, "ArchLED")
			end
		end
	end
	-- cross ties between the two rings
	for k = 1, segs - 1, 2 do
		local t = math.pi * k / segs
		local u = A.RightVector * math.cos(t) + Vector3.yAxis * math.sin(t)
		local c = base + u * R
		Geometry.part(m, Vector3.new(0.8, 0.8, 8 - T), CFrame.fromMatrix(c, u:Cross(A.LookVector), u), steel)
	end
	for _, sx in { -1, 1 } do
		Geometry.part(m, Vector3.new(5, 1.6, 12), A * CFrame.new(sx * R, 0.8, 0), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "ArchFoot" })
	end
end

local function harbour(ctx: Ctx, m: Model)
	-- outside the back fence; the sea itself belongs to the world (water level y = -3)
	-- starts at local z 254, flush against the outer face of the island quay (world z 592..594)
	local zq = HALF_Z + 9
	Geometry.part(m, Vector3.new(World.PLOT_SIZE_X, 15, 10), ctx.CF(0, -7.5, zq), { Color = Palette.Concrete, Material = Enum.Material.Concrete, Name = "Quay" })
	for x = -300, 300, 40 do
		Geometry.cylinder(m, 1.2, 1.4, ctx.CF(x, 0.6, zq + 4) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "Bollard" })
	end
	-- superyachts moored along the quay (length along X); waterline at y = -3
	local S = 2.6
	local yachts = { { -200, 276, 1 }, { 5, 283, -2 }, { 195, 279, 2 } }
	for i, y in yachts do
		local cf = ctx.CF(y[1], -3 + 0.6 * S, y[2], 90 + y[3])
		local function P(size: Vector3, off: Vector3, props: Geometry.PartProps)
			Geometry.part(m, size * S, cf * CFrame.new(off * S), props)
		end
		local hull = { Color = WHITE, Material = SMOOTH, Name = "Hull" }
		P(Vector3.new(8, 3, 22), Vector3.zero, hull)
		-- pointed bow in plan: two half-wedges with their square edges on the centreline
		for _, sg in { 1, -1 } do
			Geometry.wedge(m, Vector3.new(3, 4, 8) * S, cf * CFrame.new(sg * 2 * S, 0, -15 * S) * CFrame.Angles(0, 0, math.rad(-90 * sg)), hull)
		end
		P(Vector3.new(8.2, 0.5, 22.2), Vector3.new(0, -0.6, 0), { Color = if i == 2 then ctx.colors.primary else Palette.Black, Material = SMOOTH, Name = "HullStripe" })
		P(Vector3.new(7.4, 0.4, 20), Vector3.new(0, 1.7, 0.6), { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Deck" })
		P(Vector3.new(6, 2.6, 10), Vector3.new(0, 3.2, 2), hull)
		P(Vector3.new(6.2, 0.9, 10.2), Vector3.new(0, 3.5, 2), { Color = Color3.fromRGB(30, 40, 50), Material = Enum.Material.Glass, Reflectance = 0.3, Name = "CabinGlass" })
		P(Vector3.new(5, 1.4, 6), Vector3.new(0, 5.2, 3), hull)
		P(Vector3.new(5.2, 0.5, 6.2), Vector3.new(0, 5.3, 3), { Color = Color3.fromRGB(30, 40, 50), Material = Enum.Material.Glass, Reflectance = 0.3, Name = "BridgeGlass" })
		P(Vector3.new(0.3, 3.4, 0.3), Vector3.new(0, 7.6, 4.5), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Mast" })
	end
	for k = 0, 3 do
		local spot = Geometry.part(m, Vector3.new(1, 1, 1), ctx.CF(-240 + k * 160, 70, 300), {
			Transparency = 1,
			CanCollide = false,
			CanQuery = false,
			CanTouch = false,
			Name = "FireworkSpot",
		})
		CollectionService:AddTag(spot, "FireworkSpot")
	end
end

-- ─────────────────────────────── registration ───────────────────────────────
local function tierSig(ctx: Ctx): string
	return "t" .. ctx.tier
end

local function owned(id: string, name: string, build: (Ctx, Model) -> (), minTier: number?, extra: { string }?, ver: string?): Builder.Layer
	return {
		name = name,
		signature = function(ctx: Ctx)
			if not ctx.owned[id] or ctx.tier < (minTier or 0) then
				return nil
			end
			-- "o": rebuilt once on the tier-0 oval (2026-11-20), whose Builder spots moved; "r": once
			-- for the paddock road's track link (2026-11-22), which boards, banners and lights keep off;
			-- "p": once on the asphalt circuits (2026-11-30), whose spots moved off the pit lane and
			-- back from the corner barriers (the bleachers, the sponsor sign, the chairs, the tower)
			return tierSig(ctx)
				.. (if ctx.tier == 0 then "o" else "p")
				.. "r"
				.. (if extra then Builder.flags(ctx.owned, extra) else "")
				.. (ver or "")
		end,
		build = build,
	}
end

Builder.register({
	owned("t_chairs", "Chairs", chairs),
	owned("t_bleach1", "Bleachers", bleachers),
	owned("t_stand1", "Stand1", stand1),
	owned("t_stand2", "Stand2", stand2),
	owned("t_stand3", "Stand3", stand3),
	owned("t_sign1", "SponsorSign", sponsorSign),
	-- "b2": boards, banners and floodlights keep off the verge off the pit lane's outer edge
	-- (2026-11-22)
	owned("t_boards1", "Boards", boards, 0, { "t_led", "t_armco" }, "b2"),
	owned("t_banners", "Banners", banners, nil, nil, "b2"),
	owned("t_lights", "StartLights", startLights),
	-- "e1": the lane is built on the track's chords (Build/TrackEdge, 2026-11-22)
	-- "e2": the entry and exit taper over 66 studs and the pit wall (X -110..110) ends in noses
	-- (2026-12-01)
	owned("t_pitlane", "PitLane", pitLane, 3, { "t_fence", "t_lights" }, "e2"),
	owned("t_crew", "PitCrew", pitCrew, 3),
	owned("t_tower", "Tower", tower),
	owned("t_screen", "BigScreen", bigScreen),
	owned("t_flood", "Floodlights", floodlights, nil, nil, "b2"),
	owned("t_bridge", "Footbridge", footbridge, 4),
	owned("t_podium", "Podium", podium),
	owned("t_arch", "Arch", arch, 4),
	owned("t_harbour", "Harbour", harbour),
})

return {}
