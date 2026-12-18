--!strict
--!native
-- The roads builder's plazas and pads (split out of Island/Roads, which requires it): the West
-- and East Gate plazas, the walkers' footbridges and the car bridges (island spec §1.4), and the
-- seven pads (§3.5).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Island = require(Shared.Config.Island)
local IslandShape = require(Shared.Island.IslandShape)
local Style = require(script.Parent.Style)
local RB = Style.RB
local V = Style.V
local UP = Style.UP
local SLAB = Style.SLAB
local SKIRT_W = Style.SKIRT_W
local SKIRT_TOP = Style.SKIRT_TOP
local SKIRT_DROP = Style.SKIRT_DROP
local SKIRT_T = Style.SKIRT_T
local SKIRT_CORNER_SINK = Style.SKIRT_CORNER_SINK
local POST_E = Style.POST_E
local POST_TOP = Style.POST_TOP
local POST_W = Style.POST_W
local BEAM_E = Style.BEAM_E
local BEAM_W = Style.BEAM_W
local BEAM_Y = Style.BEAM_Y
local BEAM_H = Style.BEAM_H
local BAR_W = Style.BAR_W
local BAR_Y = Style.BAR_Y
local BAR_H = Style.BAR_H
local BRIDGE_SIGN_W = Style.BRIDGE_SIGN_W
local BRIDGE_SIGN_GAP = Style.BRIDGE_SIGN_GAP
local BRIDGE_SIGN_INSETS = Style.BRIDGE_SIGN_INSETS
local ASPHALT = Style.ASPHALT
local KERB = Style.KERB
local SKIRT = Style.SKIRT
local RAIL = Style.RAIL
local POST = Style.POST
local COLLIDER = Style.COLLIDER
local FOOT_WALL = Style.FOOT_WALL
local FOOT_Y0 = Style.FOOT_Y0
local FOOT_Y1 = Style.FOOT_Y1
local FOOT_W = Style.FOOT_W
local TILE_A = Style.TILE_A
local TILE_B = Style.TILE_B
local BORDER = Style.BORDER
local QUAY = Style.QUAY
local END_WALL = Style.END_WALL
local PAINT = Style.PAINT
local BOLLARD = Style.BOLLARD
local KIOSK = Style.KIOSK
local KIOSK_ROOF = Style.KIOSK_ROOF
local KIOSK_GLASS = Style.KIOSK_GLASS
local PLANTER = Style.PLANTER
local SHRUB = Style.SHRUB
local DECK = Style.DECK
local STEEL = Style.STEEL
local PILE = Style.PILE
local BENT_CAP = Style.BENT_CAP
local GLASS = Style.GLASS
local Fixtures = require(script.Parent.Fixtures)
local beam = Fixtures.beam
local column = Fixtures.column
local model = Fixtures.model
local lamp = Fixtures.lamp
local placeSign = Fixtures.placeSign
local Structures = require(script.Parent.Structures)
local along = Structures.along
type Props = Geometry.PartProps

local Pads = {}

-- The roads builder's own state and functions, handed over by Island/Roads (Pads.bind) once it
-- has loaded.
local flatLen: (Vector3) -> number
local padMouths: { [string]: { { edge: string, off: number, w: number, skirtW: number, bridge: string? } } }

-- ---------------------------------------------------------------------------------------------
-- Gate plazas and footbridges (§1.4)
-- ---------------------------------------------------------------------------------------------
local function plaza(root: Instance, g: any)
	local m = model(root, g.id, true)
	local sx = g.sign
	local qx, kx, hz = g.quayX, g.kerbX, g.halfZ
	local function top(ax: number): number
		return g.yQuay + (g.yKerb - g.yQuay) * (ax - qx) / (kx - qx)
	end
	local function P(ax: number, z: number, dy: number): Vector3
		return V(sx * ax, top(ax) + dy, z)
	end
	-- a rectangle |x| a0..a1, z z0..z1 on the deck plane (top + dy), `thick` below
	local function rect(a0: number, a1: number, z0: number, z1: number, dy: number, thick: number, props: Props)
		Geometry.rect(m, P(a0, z0, dy), P(a1, z0, dy), P(a1, z1, dy), P(a0, z1, dy), thick, props)
	end
	local wallX = qx + g.wall
	local B = 2 -- border
	-- tiles inside a darker border
	rect(wallX, wallX + B, -hz, hz, 0, SLAB, BORDER)
	rect(kx - B, kx, -hz, hz, 0, SLAB, BORDER)
	rect(wallX + B, kx - B, -hz, -hz + B, 0, SLAB, BORDER)
	rect(wallX + B, kx - B, hz - B, hz, 0, SLAB, BORDER)
	local x0, x1, z0, z1 = wallX + B, kx - B, -hz + B, hz - B
	local i = 0
	local xa = x0
	while xa < x1 - 0.01 do
		local xb = math.min(x1, xa + 64)
		local j = 0
		local za = z0
		while za < z1 - 0.01 do
			local zb = math.min(z1, za + 64)
			rect(xa, xb, za, zb, 0, SLAB, if (i + j) % 2 == 0 then TILE_A else TILE_B)
			za = zb
			j += 1
		end
		xa = xb
		i += 1
	end
	-- quay wall (8 thick, |z| <= halfZ + wall) and end walls, deck top down to wallBottom
	local zEnd = hz + g.wall
	local bottom = g.wallBottom
	local function wallBox(a0: number, a1: number, za: number, zb: number, props: Props)
		-- box up to the lower deck height over the span, wedge on top to the plane
		local t0, t1 = top(a0), top(a1)
		local c = V(sx * (a0 + a1) / 2, (bottom + t0) / 2, (za + zb) / 2)
		Geometry.part(m, V(a1 - a0, t0 - bottom, zb - za), CFrame.new(c), props)
		-- the wedge on top: a right triangle in the x-y plane (tall side where the deck is higher),
		-- extruded along z over za..zb
		local hi = if t1 >= t0 then 1 else -1
		local back = V(sx * hi, 0, 0)
		local wc = V(sx * (a0 + a1) / 2, (t0 + t1) / 2, (za + zb) / 2)
		if math.abs(t1 - t0) > 1e-3 then
			Geometry.wedge(m, V(zb - za, math.abs(t1 - t0), a1 - a0), CFrame.fromMatrix(wc, UP:Cross(back), UP, back), props)
		end
	end
	wallBox(qx, wallX, -zEnd, zEnd, QUAY)
	local endX = IslandShape.END_WALL_X
	wallBox(wallX, endX, hz, zEnd, END_WALL)
	wallBox(wallX, endX, -zEnd, -hz, END_WALL)
	-- quay rail: posts every 16, a beam, a CarBarrier and a walkers' wall; open only at the
	-- footbridge and car bridge mouths
	local railX = qx + 1.3
	local railZ = hz + 1.8
	local mouths: { { number } } = {}
	local walkMouths: { { number } } = {} -- the footbridges' (bollards across them)
	for _, span in Island.Footbridges.spans do
		if span[1] == sx then
			local mo = { span[2] - Island.Footbridges.width / 2, span[2] + Island.Footbridges.width / 2 }
			table.insert(mouths, mo)
			table.insert(walkMouths, mo)
		end
	end
	-- the car bridges' mouths stay open (the paddock roads run on across the plaza)
	local CB = Island.CarBridges
	for _, span in CB.spans do
		if span[1] == sx then
			table.insert(mouths, { span[2] - CB.width / 2, span[2] + CB.width / 2 })
		end
	end
	table.sort(mouths, function(a, b)
		return a[1] < b[1]
	end)
	local runsZ: { { number } } = {}
	local za = -railZ - BEAM_W / 2
	for _, mo in mouths do
		table.insert(runsZ, { za, mo[1] })
		za = mo[2]
	end
	table.insert(runsZ, { za, railZ + BEAM_W / 2 })
	local function railPostAt(ax: number, z: number)
		local y = top(ax)
		Geometry.part(m, V(POST_W, POST_TOP + 0.3, POST_W), CFrame.new(V(sx * ax, y + (POST_TOP - 0.3) / 2, z)), POST)
	end
	for _, r in runsZ do
		local a, b = r[1], r[2]
		beam(m, P(railX, a, BEAM_Y), P(railX, b, BEAM_Y), BEAM_W, BEAM_H, 0, 0, RAIL)
		beam(m, P(railX, a, BAR_Y), P(railX, b, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
		beam(m, P(railX, a, (FOOT_Y0 + FOOT_Y1) / 2), P(railX, b, (FOOT_Y0 + FOOT_Y1) / 2), FOOT_W, FOOT_Y1 - FOOT_Y0, 0, 0, FOOT_WALL)
		local n = math.max(1, math.floor((b - a) / RB.railPost + 0.5))
		for k = 0, n do
			local z = a + (b - a) * k / n
			z = math.clamp(z, a + POST_W / 2 + BEAM_W, b - POST_W / 2 - BEAM_W)
			railPostAt(railX + BEAM_W / 2 + POST_W / 2, z)
		end
	end
	for _, zs in { 1, -1 } do
		local z = zs * railZ
		local a0, a1 = railX + BEAM_W / 2, endX - 0.5
		beam(m, P(a0, z, BEAM_Y), P(a1, z, BEAM_Y), BEAM_W, BEAM_H, 0, 0, RAIL)
		beam(m, P(a0, z, BAR_Y), P(a1, z, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
		-- (from the quay rail's line, so the corner is closed)
		beam(m, P(railX, z, (FOOT_Y0 + FOOT_Y1) / 2), P(a1, z, (FOOT_Y0 + FOOT_Y1) / 2), FOOT_W, FOOT_Y1 - FOOT_Y0, 0, 0, FOOT_WALL)
		local n = math.max(1, math.floor((a1 - a0) / RB.railPost + 0.5))
		for k = 1, n do
			local ax = a0 + (a1 - a0) * k / n
			railPostAt(math.min(ax, a1 - POST_W / 2), z + zs * (BEAM_W / 2 + POST_W / 2))
		end
	end
	-- bollards across each footbridge mouth, a CarBarrier in every gap
	for _, mo in walkMouths do
		local w = mo[2] - mo[1]
		local nb = Island.Footbridges.bollards
		local gap = 3
		local d = (w - (nb + 1) * gap) / nb
		local zc = mo[1]
		for k = 0, nb do
			local g0 = zc
			local g1 = zc + gap
			beam(m, P(railX, g0, BAR_Y), P(railX, g1, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
			if k < nb then
				local bz = g1 + d / 2
				local y = top(railX)
				Geometry.cylinder(m, 3.4, d, CFrame.new(V(sx * railX, y + 1.2, bz)) * CFrame.Angles(0, 0, math.pi / 2), BOLLARD)
			end
			zc = g1 + d
		end
	end
	-- spawn bays: painted outlines 0.05 proud (side lines full length, end lines between them)
	local LW, BW = 0.6, 16
	for b = 1, #g.bayZ do
		local _, _, bz = IslandShape.gateBay(if sx < 0 then 1 else 2, b)
		local a0, a1 = g.bayX - g.bayLength / 2, g.bayX + g.bayLength / 2
		rect(a0, a1, bz - BW / 2, bz - BW / 2 + LW, 0.05, 0.1, PAINT)
		rect(a0, a1, bz + BW / 2 - LW, bz + BW / 2, 0.05, 0.1, PAINT)
		rect(a0, a0 + LW, bz - BW / 2 + LW, bz + BW / 2 - LW, 0.05, 0.1, PAINT)
		rect(a1 - LW, a1, bz - BW / 2 + LW, bz + BW / 2 - LW, 0.05, 0.1, PAINT)
	end
	-- lamps: four along the quay side, four along the Bayshore side
	for _, lp in { { 1346, 150 }, { 1346, -150 }, { 1346, 360 }, { 1346, -360 }, { 1506, 250 }, { 1506, -250 }, { 1506, 520 }, { 1506, -520 } } do
		local ax, z = lp[1], lp[2]
		local dir = V(if ax < 1400 then sx else -sx, 0, 0)
		lamp(m, V(sx * ax, top(ax), z), 16, dir, true)
	end
	-- the paddock road's lane markings across the plaza, from the car bridge to the Bayshore: edge
	-- lines and a dashed centre line, painted 0.05 proud like the bays
	for _, span in CB.spans do
		if span[1] == sx then
			local zc = span[2]
			local a0, a1 = wallX + B, kx - B
			for _, ez in { -CB.road / 2 + 1.2, CB.road / 2 - 1.2 } do
				rect(a0, a1, zc + ez - 0.2, zc + ez + 0.2, 0.05, 0.1, PAINT)
			end
			local a = a0 + 4
			while a + 6 <= a1 - 2 do
				rect(a, a + 6, zc - 0.2, zc + 0.2, 0.05, 0.1, PAINT)
				a += 14
			end
		end
	end
	-- the gate sign, facing the hub
	local ax = 1350
	placeSign(m, V(sx * ax, top(ax) + 4 + 5.4, 0), V(-sx, 0, 0), 40, g.name, "The island roads start here", nil)
	-- furniture (the plaza was a long bare slab): a gatehouse kiosk either side of the sign, planters
	-- with shrubs behind the bays and the quay rail, and a row of lamps between them. Every block
	-- sinks 0.4 under the deck at its low (quay) edge.
	local function onDeck(a0: number, a1: number, z0: number, z1: number, h: number, props: Props): Part
		local bottom = top(a0) - 0.4
		local c = V(sx * (a0 + a1) / 2, bottom + (top(a1) - bottom + h) / 2, (z0 + z1) / 2)
		return Geometry.part(m, V(a1 - a0, top(a1) - bottom + h, z1 - z0), CFrame.new(c), props)
	end
	for _, zs in { -1, 1 } do
		local zc = zs * 42
		onDeck(1349, 1363, zc - 6, zc + 6, 9, KIOSK)
		-- flat roof overhanging the walls, sunk 0.1 into the kiosk's top
		local yk = top(1363) + 9
		Geometry.part(m, V(17, 0.8, 15), CFrame.new(V(sx * 1356, yk + 0.3, zc)), KIOSK_ROOF)
		-- the window band on the hub-facing wall, 0.2 proud of it, 3.2 to 6.8 over the deck
		local wy0, wy1 = top(1349) + 3.2, top(1349) + 6.8
		Geometry.part(m, V(0.3, wy1 - wy0, 9), CFrame.new(V(sx * 1348.95, (wy0 + wy1) / 2, zc)), KIOSK_GLASS)
	end
	for _, zs in { -1, 1 } do
		for _, az in { 200, 260, 320, 380, 440 } do
			local z = zs * az
			onDeck(1389, 1395, z - 5, z + 5, 2.4, PLANTER)
			Geometry.ball(m, 5.6, CFrame.new(V(sx * 1392, top(1395) + 2.4 + 1.6, z)), SHRUB)
		end
		for _, az in { 230, 350, 470 } do
			lamp(m, V(sx * 1426, top(1426), zs * az), 12, V(0, 0, -zs), false)
		end
	end
end

local function footbridge(root: Instance, sx: number, zc: number, index: number)
	local F = Island.Footbridges
	local m = model(root, ("Footbridge%d"):format(index), true)
	local x0, x1 = F.xHub, F.xGate
	local function y(ax: number): number
		return F.yHub + (F.yGate - F.yHub) * (ax - x0) / (x1 - x0)
	end
	local function P(ax: number, z: number, dy: number): Vector3
		return V(sx * ax, y(ax) + dy, z)
	end
	local hw = F.width / 2
	Geometry.rect(m, P(x0, zc - hw, 0), P(x1, zc - hw, 0), P(x1, zc + hw, 0), P(x0, zc + hw, 0), F.deck, DECK)
	for _, k in { -1, 1 } do
		local gz = zc + k * F.girder.z
		local gw = F.girder.w / 2
		Geometry.rect(m, P(x0, gz - gw, -F.deck), P(x1, gz - gw, -F.deck), P(x1, gz + gw, -F.deck), P(x0, gz + gw, -F.deck), F.girder.h, STEEL)
		-- glass rail on the deck edge, 0.03 in from it (flush, its outer face would share the deck's
		-- side face along a sliver where the pitched rail dips into the deck)
		local rz0, rz1 = zc + k * (hw - 0.43), zc + k * (hw - 0.03)
		Geometry.rect(m, P(x0, math.min(rz0, rz1), F.rail), P(x1, math.min(rz0, rz1), F.rail), P(x1, math.max(rz0, rz1), F.rail), P(x0, math.max(rz0, rz1), F.rail), F.rail, GLASS)
	end
	for b = 1, F.bents do
		local ax = x0 + (x1 - x0) * b / (F.bents + 1)
		local capTop = y(ax) - F.deck - F.girder.h + 0.03
		local capBottom = capTop - F.capH
		Geometry.part(m, V(2.8, F.capH, F.width), CFrame.new(V(sx * ax, (capTop + capBottom) / 2, zc)), BENT_CAP)
		for _, k in { -1, 1 } do
			local pz = zc + k * F.girder.z
			local bed = IslandShape.height(sx * ax, pz) - 4
			local len = capBottom - bed
			Geometry.cylinder(m, len + 0.2, F.pileD, CFrame.new(V(sx * ax, (capBottom + 0.2 + bed) / 2, pz)) * CFrame.Angles(0, 0, math.pi / 2), PILE)
		end
	end
	-- bollards across the hub mouth too, a CarBarrier in every gap, as at the plaza end: the quay
	-- strip beside the outer paddocks is open lawn, so a car could drive on from there and only
	-- meet the plaza bollards 286 studs later
	local bx = x0 + F.mouthInset
	local nb = F.bollards
	local gap = 3
	local d = (F.width - (nb + 1) * gap) / nb
	local gz = zc - hw
	for k = 0, nb do
		local g1 = gz + gap
		beam(m, P(bx, gz, BAR_Y), P(bx, g1, BAR_Y), BAR_W, BAR_H, 0, 0, COLLIDER)
		if k < nb then
			Geometry.cylinder(m, 3.4, d, CFrame.new(V(sx * bx, y(bx) + 1.2, g1 + d / 2)) * CFrame.Angles(0, 0, math.pi / 2), BOLLARD)
		end
		gz = g1 + d
	end
end

-- A car bridge (Island.CarBridges): the paddock road from the hub quay to the plaza quay face, an
-- asphalt deck with concrete kerb strips, lane paint, glass rails with a steel cap on both edges
-- (they stop cars and walkers), three girders and pile bents down to the channel bed.
local function carBridge(root: Instance, sx: number, zc: number, index: number)
	local CB = Island.CarBridges
	local m = model(root, ("CarBridge%d"):format(index), true)
	local x0, x1 = CB.xHub, CB.xGate
	local function y(ax: number): number
		return CB.yHub + (CB.yGate - CB.yHub) * (ax - x0) / (x1 - x0)
	end
	local function P(ax: number, z: number, dy: number): Vector3
		return V(sx * ax, y(ax) + dy, z)
	end
	local function strip(za: number, zb: number, dy: number, thick: number, props: Props)
		Geometry.rect(m, P(x0, za, dy), P(x1, za, dy), P(x1, zb, dy), P(x0, zb, dy), thick, props)
	end
	local hw, hr = CB.width / 2, CB.road / 2
	strip(zc - hr, zc + hr, 0, CB.deck, ASPHALT)
	strip(zc - hw, zc - hr, 0, CB.deck, KERB)
	strip(zc + hr, zc + hw, 0, CB.deck, KERB)
	-- paint: edge lines and the dashed centre line, 0.05 proud
	for _, ez in { -hr + 1.2, hr - 1.2 } do
		strip(zc + ez - 0.2, zc + ez + 0.2, 0.05, 0.1, PAINT)
	end
	local a = x0 + 4
	while a + 6 <= x1 - 2 do
		Geometry.rect(m, P(a, zc - 0.2, 0.05), P(a + 6, zc - 0.2, 0.05), P(a + 6, zc + 0.2, 0.05), P(a, zc + 0.2, 0.05), 0.1, PAINT)
		a += 14
	end
	-- rails: glass 0.03 in from each deck edge, a steel cap on top
	local RH = 3.6
	for _, k in { -1, 1 } do
		local r0, r1 = zc + k * (hw - 0.43), zc + k * (hw - 0.03)
		local lo, hi = math.min(r0, r1), math.max(r0, r1)
		Geometry.rect(m, P(x0, lo, RH), P(x1, lo, RH), P(x1, hi, RH), P(x0, hi, RH), RH, GLASS)
		Geometry.rect(m, P(x0, lo - 0.05, RH + 0.3), P(x1, lo - 0.05, RH + 0.3), P(x1, hi + 0.05, RH + 0.3), P(x0, hi + 0.05, RH + 0.3), 0.3, STEEL)
	end
	-- girders under the deck
	for _, gz in { -CB.girder.z, 0, CB.girder.z } do
		local gw = CB.girder.w / 2
		strip(zc + gz - gw, zc + gz + gw, -CB.deck, CB.girder.h, STEEL)
	end
	-- pile bents
	for b = 1, CB.bents do
		local ax = x0 + (x1 - x0) * b / (CB.bents + 1)
		local capTop = y(ax) - CB.deck - CB.girder.h + 0.03
		local capBottom = capTop - CB.capH
		Geometry.part(m, V(3.2, CB.capH, CB.width - 2), CFrame.new(V(sx * ax, (capTop + capBottom) / 2, zc)), BENT_CAP)
		for _, gz in { -CB.girder.z, 0, CB.girder.z } do
			local pz = zc + gz
			local bed = IslandShape.height(sx * ax, pz) - 4
			local len = capBottom - bed
			Geometry.cylinder(m, len + 0.2, CB.pileD, CFrame.new(V(sx * ax, (capBottom + 0.2 + bed) / 2, pz)) * CFrame.Angles(0, 0, math.pi / 2), PILE)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Pads (§3.5): asphalt outside the landmarks rectangles, kerb ring, skirt, corners, bays, lamps, sign
-- ---------------------------------------------------------------------------------------------
type Rect = { u0: number, u1: number, v0: number, v1: number }

local function subtract(r: Rect, h: Rect): { Rect }
	if h.u1 <= r.u0 or h.u0 >= r.u1 or h.v1 <= r.v0 or h.v0 >= r.v1 then
		return { r }
	end
	local out: { Rect } = {}
	local u0, u1 = math.max(r.u0, h.u0), math.min(r.u1, h.u1)
	if h.u0 > r.u0 then
		table.insert(out, { u0 = r.u0, u1 = h.u0, v0 = r.v0, v1 = r.v1 })
	end
	if h.u1 < r.u1 then
		table.insert(out, { u0 = h.u1, u1 = r.u1, v0 = r.v0, v1 = r.v1 })
	end
	if h.v0 > r.v0 then
		table.insert(out, { u0 = u0, u1 = u1, v0 = r.v0, v1 = h.v0 })
	end
	if h.v1 < r.v1 then
		table.insert(out, { u0 = u0, u1 = u1, v0 = h.v1, v1 = r.v1 })
	end
	return out
end

-- 1D intervals [a, b] minus a list of gaps
local function cutIntervals(a: number, b: number, gaps: { { number } }): { { number } }
	local out: { { number } } = { { a, b } }
	for _, gp in gaps do
		local nxt: { { number } } = {}
		for _, iv in out do
			if gp[2] <= iv[1] or gp[1] >= iv[2] then
				table.insert(nxt, iv)
			else
				if gp[1] > iv[1] then
					table.insert(nxt, { iv[1], gp[1] })
				end
				if gp[2] < iv[2] then
					table.insert(nxt, { gp[2], iv[2] })
				end
			end
		end
		out = nxt
	end
	local keep: { { number } } = {}
	for _, iv in out do
		if iv[2] - iv[1] > 0.05 then
			table.insert(keep, iv)
		end
	end
	return keep
end

local function pad(root: Instance, pd: Island.Pad)
	local m = model(root, pd.id, true)
	local a = math.rad(pd.rot or 0)
	local ux, uz = math.cos(a), math.sin(a)
	local vx, vz = -uz, ux
	local Y = pd.y
	local hx, hz = pd.hx, pd.hz
	local function P(u: number, v: number, dy: number): Vector3
		return V(pd.x + ux * u + vx * v, Y + dy, pd.z + uz * u + vz * v)
	end
	local function box(r: Rect, dy: number, thick: number, props: Props)
		if r.u1 - r.u0 > 0.05 and r.v1 - r.v0 > 0.05 then
			Geometry.rect(m, P(r.u0, r.v0, dy), P(r.u1, r.v0, dy), P(r.u1, r.v1, dy), P(r.u0, r.v1, dy), thick, props)
		end
	end
	local holes: { Rect } = {}
	local bays: { Rect } = {}
	for _, r in (Island.PadLayouts[pd.id] or {}) :: { Island.PadRect } do
		if r.owner == "landmarks" then
			table.insert(holes, { u0 = r.u0, u1 = r.u1, v0 = r.v0, v1 = r.v1 })
		elseif r.owner == "roads" then
			table.insert(bays, { u0 = r.u0, u1 = r.u1, v0 = r.v0, v1 = r.v1 })
		end
	end
	local K = 1.5
	local function minusHoles(rs: { Rect }): { Rect }
		for _, h in holes do
			local nxt: { Rect } = {}
			for _, r in rs do
				for _, q in subtract(r, h) do
					table.insert(nxt, q)
				end
			end
			rs = nxt
		end
		return rs
	end
	-- asphalt inside the kerb ring
	for _, r in minusHoles({ { u0 = -hx + K, u1 = hx - K, v0 = -hz + K, v1 = hz - K } }) do
		box(r, 0, SLAB, ASPHALT)
	end
	-- edges: N (v = hz), S (v = -hz), E (u = hx), W (u = -hx); along-edge coordinate t
	local mouths = padMouths[pd.id] or {}
	type Edge = { id: string, len: number, rect: (t0: number, t1: number, d0: number, d1: number) -> Rect, corner0: boolean }
	local edges: { Edge } = {
		{
			id = "N",
			len = hx,
			rect = function(t0, t1, d0, d1)
				return { u0 = t0, u1 = t1, v0 = hz - d1, v1 = hz - d0 }
			end,
			corner0 = true,
		},
		{
			id = "S",
			len = hx,
			rect = function(t0, t1, d0, d1)
				return { u0 = t0, u1 = t1, v0 = -hz + d0, v1 = -hz + d1 }
			end,
			corner0 = true,
		},
		{
			id = "E",
			len = hz,
			rect = function(t0, t1, d0, d1)
				return { u0 = hx - d1, u1 = hx - d0, v0 = t0, v1 = t1 }
			end,
			corner0 = false,
		},
		{
			id = "W",
			len = hz,
			rect = function(t0, t1, d0, d1)
				return { u0 = -hx + d0, u1 = -hx + d1, v0 = t0, v1 = t1 }
			end,
			corner0 = false,
		},
	}
	local function holeGaps(e: Edge, depth: number): { { number } }
		-- along-edge spans where a landmarks rectangle reaches within `depth` of this edge
		local gaps: { { number } } = {}
		for _, h in holes do
			local near = (e.id == "N" and h.v1 >= hz - depth)
				or (e.id == "S" and h.v0 <= -hz + depth)
				or (e.id == "E" and h.u1 >= hx - depth)
				or (e.id == "W" and h.u0 <= -hx + depth)
			if near then
				if e.id == "N" or e.id == "S" then
					table.insert(gaps, { h.u0, h.u1 })
				else
					table.insert(gaps, { h.v0, h.v1 })
				end
			end
		end
		return gaps
	end
	local skirtOpen: { [string]: { { number } } } = {}
	for _, e in edges do
		-- N/S strips run the full length, E/W between them (the kerb ring has no overlaps)
		local t0, t1 = -e.len, e.len
		if not e.corner0 then
			t0, t1 = -e.len + K, e.len - K
		end
		local kerbGaps: { { number } } = {}
		local skirtGaps: { { number } } = {}
		for _, mo in mouths do
			if mo.edge == e.id then
				table.insert(kerbGaps, { mo.off - mo.w, mo.off + mo.w })
				table.insert(skirtGaps, { mo.off - mo.skirtW, mo.off + mo.skirtW })
				-- the kerb gap is asphalt
				box(e.rect(mo.off - mo.w, mo.off + mo.w, 0, K), 0, SLAB, ASPHALT)
			end
		end
		for _, gp in holeGaps(e, K) do
			table.insert(kerbGaps, gp)
		end
		for _, gp in holeGaps(e, 0.01) do
			table.insert(skirtGaps, gp)
		end
		for _, iv in cutIntervals(t0, t1, kerbGaps) do
			for _, r in minusHoles({ e.rect(iv[1], iv[2], 0, K) }) do
				box(r, 0, SLAB, KERB)
			end
		end
		skirtOpen[e.id] = skirtGaps
		-- the skirt outside the edge, sloping down and away
		for _, iv in cutIntervals(-e.len, e.len, skirtGaps) do
			local r = e.rect(iv[1], iv[2], -SKIRT_W, 0)
			-- corners in order: along the edge at the edge (top - 0.05), then 4 out (top - 1.0)
			local p1, p2, p3, p4
			if e.id == "N" then
				p1, p2, p3, p4 = P(r.u0, hz, -SKIRT_TOP), P(r.u1, hz, -SKIRT_TOP), P(r.u1, hz + SKIRT_W, -SKIRT_TOP - SKIRT_DROP), P(r.u0, hz + SKIRT_W, -SKIRT_TOP - SKIRT_DROP)
			elseif e.id == "S" then
				p1, p2, p3, p4 = P(r.u1, -hz, -SKIRT_TOP), P(r.u0, -hz, -SKIRT_TOP), P(r.u0, -hz - SKIRT_W, -SKIRT_TOP - SKIRT_DROP), P(r.u1, -hz - SKIRT_W, -SKIRT_TOP - SKIRT_DROP)
			elseif e.id == "E" then
				p1, p2, p3, p4 = P(hx, r.v1, -SKIRT_TOP), P(hx, r.v0, -SKIRT_TOP), P(hx + SKIRT_W, r.v0, -SKIRT_TOP - SKIRT_DROP), P(hx + SKIRT_W, r.v1, -SKIRT_TOP - SKIRT_DROP)
			else
				p1, p2, p3, p4 = P(-hx, r.v0, -SKIRT_TOP), P(-hx, r.v1, -SKIRT_TOP), P(-hx - SKIRT_W, r.v1, -SKIRT_TOP - SKIRT_DROP), P(-hx - SKIRT_W, r.v0, -SKIRT_TOP - SKIRT_DROP)
			end
			Geometry.rect(m, p1, p2, p3, p4, SKIRT_T, SKIRT)
		end
	end
	-- the four outside corners: two right wedges on the diagonal (the steeper of the two skirts)
	local function openAt(edge: string, t: number): boolean
		for _, gp in skirtOpen[edge] do
			if t >= gp[1] - 0.01 and t <= gp[2] + 0.01 then
				return true
			end
		end
		return false
	end
	for _, c in { { 1, 1, "E", "N" }, { 1, -1, "E", "S" }, { -1, 1, "W", "N" }, { -1, -1, "W", "S" } } do
		local su, sv = c[1] :: number, c[2] :: number
		if openAt(c[3] :: string, sv * hz) or openAt(c[4] :: string, su * hx) then
			continue
		end
		local O = P(su * hx, sv * hz, -SKIRT_TOP)
		local Au = P(su * (hx + SKIRT_W), sv * hz, -SKIRT_TOP - SKIRT_DROP)
		local Av = P(su * hx, sv * (hz + SKIRT_W), -SKIRT_TOP - SKIRT_DROP)
		local D = P(su * (hx + SKIRT_W), sv * (hz + SKIRT_W), -SKIRT_TOP - SKIRT_DROP - SKIRT_CORNER_SINK)
		Geometry.triangle(m, O, Au, D, SKIRT_T, SKIRT)
		Geometry.triangle(m, O, D, Av, SKIRT_T, SKIRT)
	end
	-- guard rails where the ground falls away from an edge, by the roads' rule (the ground 6 or 10
	-- out more than 4 under the pad, or more than RoadBuild.railFalls[i][2] under it further out):
	-- beam, CarBarrier and posts as on the roads (inner faces 4.5 out), turned round the outside
	-- corners. None across a mouth (the road brings its own rail up to the pad edge) or where a
	-- landmarks rectangle holds the edge (its owner builds the barrier there).
	do
		-- the perimeter anticlockwise in (u, v) from the S W corner: start, direction, outward normal
		local sides = {
			{ id = "S", u = -hx, v = -hz, du = 1, dv = 0, len = 2 * hx },
			{ id = "E", u = hx, v = -hz, du = 0, dv = 1, len = 2 * hz },
			{ id = "N", u = hx, v = hz, du = -1, dv = 0, len = 2 * hx },
			{ id = "W", u = -hx, v = hz, du = 0, dv = -1, len = 2 * hz },
		}
		local starts: { number } = {}
		local total = 0
		for i, sd in sides do
			starts[i] = total
			total += sd.len
		end
		local STEP = 4
		local N = math.floor(total / STEP + 0.5)
		local function sideAt(t: number): (number, number)
			t %= total
			for i = #sides, 1, -1 do
				if t >= starts[i] - 1e-6 then
					return i, t - starts[i]
				end
			end
			return 1, t
		end
		-- (u, v) at perimeter position t, e out from the edge
		local function lineAt(t: number, e: number): (number, number)
			local i, d = sideAt(t)
			local sd = sides[i]
			return sd.u + sd.du * d + sd.dv * e, sd.v + sd.dv * d - sd.du * e
		end
		local flags: { boolean } = {}
		local out: { boolean } = {}
		for k = 0, N - 1 do
			local t = k * STEP
			local i, d = sideAt(t)
			local sd = sides[i]
			local onEdge = if sd.id == "N" or sd.id == "S" then sd.u + sd.du * d else sd.v + sd.dv * d
			local ex = false
			for _, mo in mouths do
				if mo.edge == sd.id and math.abs(onEdge - mo.off) < mo.w + BEAM_E - BEAM_W / 2 then
					ex = true
				end
			end
			for _, gp in holeGaps(edges[({ N = 1, S = 2, E = 3, W = 4 })[sd.id]], K) do
				if onEdge > gp[1] and onEdge < gp[2] then
					ex = true
				end
			end
			local f = false
			if not ex then
				local function under(e: number, drop: number): boolean
					local u, v = lineAt(t, e)
					local x = pd.x + ux * u + vx * v
					local z = pd.z + uz * u + vz * v
					return IslandShape.height(x, z) < Y - drop
				end
				f = under(6, 4) or under(10, 4)
				for _, fd in RB.railFalls do
					f = f or under(fd[1], fd[2])
				end
			end
			flags[k] = f
			out[k] = ex
		end
		-- runs round the loop, from a sample with no rail (gaps of 24 or less closed, 8 added at both
		-- ends but never into a mouth)
		local i0 = 0
		for k = 0, N - 1 do
			if not flags[k] then
				i0 = k
				break
			end
		end
		local runs: { { number } } = {}
		for j = 0, N - 1 do
			local k = (i0 + j) % N
			if flags[k] then
				local last = runs[#runs]
				if last ~= nil and j - last[2] <= 24 / STEP then
					last[2] = j
				else
					table.insert(runs, { j, j })
				end
			end
		end
		for _, rn in runs do
			local a, b = rn[1], rn[2]
			for _ = 1, 8 / STEP do
				if not out[(i0 + a - 1) % N] then
					a -= 1
				end
				if not out[(i0 + b + 1) % N] then
					b += 1
				end
			end
			local ta, tb = (i0 + a) * STEP, (i0 + b) * STEP
			-- the rail line (inner face 4.5 out) with a point at every outside corner it turns
			local function poly(e: number): { Vector3 }
				local q: { Vector3 } = {}
				local u, v = lineAt(ta, e)
				table.insert(q, P(u, v, 0))
				for m2 = 0, 2 do
					for i = 1, #sides do
						local c = starts[i] + m2 * total
						if c > ta + 1e-6 and c < tb - 1e-6 then
							local prev = sides[(i - 2) % #sides + 1]
							local sd = sides[i]
							-- the outside corner: out along both edges' normals
							local cu = sd.u + prev.dv * e + sd.dv * e
							local cv = sd.v - prev.du * e - sd.du * e
							table.insert(q, P(cu, cv, 0))
						end
					end
				end
				u, v = lineAt(tb, e)
				table.insert(q, P(u, v, 0))
				return q
			end
			if tb - ta >= 4 then
				local inner = BEAM_E - BEAM_W / 2
				local beamPts = poly(inner + BEAM_W / 2)
				local barPts = poly(inner + BAR_W / 2)
				local mitre = BEAM_W / 2 + 0.005
				for k = 1, #beamPts - 1 do
					beam(m, beamPts[k] + UP * BEAM_Y, beamPts[k + 1] + UP * BEAM_Y, BEAM_W, BEAM_H, if k > 1 then mitre else 0, if k < #beamPts - 1 then mitre else 0, RAIL)
				end
				for k = 1, #barPts - 1 do
					local a2, b2 = barPts[k] + UP * BAR_Y, barPts[k + 1] + UP * BAR_Y
					local n = math.max(1, math.ceil((b2 - a2).Magnitude / 64))
					for c = 0, n - 1 do
						local ca, cb = a2:Lerp(b2, c / n), a2:Lerp(b2, (c + 1) / n)
						local ea = if c == 0 and k > 1 then BAR_W / 2 + 0.3 else 0.3
						local eb = if c == n - 1 and k < #barPts - 1 then BAR_W / 2 + 0.3 else 0.3
						beam(m, ca, cb, BAR_W, BAR_H, ea, eb, COLLIDER)
					end
				end
				-- posts every railPost along the beam, 0.35 outside it
				local cum: { number } = { 0 }
				for k = 2, #beamPts do
					cum[k] = cum[k - 1] + flatLen(beamPts[k] - beamPts[k - 1])
				end
				local len = cum[#cum]
				local np = math.max(1, math.floor(len / RB.railPost + 0.5))
				for k = 0, np do
					local c, dir = along(beamPts, cum, len * k / np)
					local nrm = V(dir.Z, 0, -dir.X)
					if (c - P(0, 0, 0)):Dot(nrm) < 0 then
						nrm = -nrm -- outward, away from the pad's centre
					end
					local base = c + nrm * (POST_E - BEAM_E)
					local g = IslandShape.height(base.X, base.Z)
					column(m, base.X, base.Z, dir.X, dir.Z, math.min(Y - 2, g - 1.2), Y + POST_TOP, POST_W, POST_W, POST)
				end
			end
		end
	end
	-- parking bays: 12-wide separators along v, a back line along u at v1
	for _, r in bays do
		local LW = 0.5
		local n = math.floor((r.u1 - r.u0) / 12 + 0.5)
		for k = 0, n do
			local u = r.u0 + (r.u1 - r.u0) * k / n
			box({ u0 = u - LW / 2, u1 = u + LW / 2, v0 = r.v0, v1 = r.v1 - LW }, 0.05, 0.1, PAINT)
		end
		box({ u0 = r.u0 - LW / 2, u1 = r.u1 + LW / 2, v0 = r.v1 - LW, v1 = r.v1 }, 0.05, 0.1, PAINT)
	end
	-- lamps near the corners, clear of holes, bays and mouths
	local lit = pd.id == "DC" or pd.id == "SUMMIT" or pd.id == "BRINK"
	local lampAt: { { number } } = {} -- u, v of each lamp post
	local function clear(u: number, v: number): boolean
		for _, h in holes do
			if u > h.u0 - 4 and u < h.u1 + 4 and v > h.v0 - 4 and v < h.v1 + 4 then
				return false
			end
		end
		for _, h in bays do
			if u > h.u0 - 4 and u < h.u1 + 4 and v > h.v0 - 4 and v < h.v1 + 4 then
				return false
			end
		end
		for _, mo in mouths do
			local t, d
			if mo.edge == "N" or mo.edge == "S" then
				t, d = u, hz - math.abs(v)
			else
				t, d = v, hx - math.abs(u)
			end
			local near = (mo.edge == "N" and v > 0) or (mo.edge == "S" and v < 0) or (mo.edge == "E" and u > 0) or (mo.edge == "W" and u < 0)
			if near and d < 40 and math.abs(t - mo.off) < mo.w + 6 then
				return false
			end
		end
		return true
	end
	-- (along the diagonal first, then out along either edge when a landmarks rectangle holds the corner)
	for _, c in { { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 } } do
		local spots: { { number } } = {}
		for k = 0, 6 do
			table.insert(spots, { c[1] * (hx - 5 - 4 * k), c[2] * (hz - 5 - 4 * k) })
		end
		for k = 1, 15 do
			table.insert(spots, { c[1] * (hx - 5), c[2] * (hz - 5 - 4 * k) })
			table.insert(spots, { c[1] * (hx - 5 - 4 * k), c[2] * (hz - 5) })
		end
		for _, sp in spots do
			local u, v = sp[1], sp[2]
			if clear(u, v) then
				local base = P(u, v, 0)
				local inward = (P(0, 0, 0) - base)
				inward = V(inward.X, 0, inward.Z).Unit
				lamp(m, base, 16, inward, lit)
				table.insert(lampAt, { u, v })
				break
			end
		end
	end
	-- the name sign: the first edge middle with no mouth or landmarks rectangle near it
	for _, e in { "S", "N", "E", "W" } do
		local u, v, fu, fv
		if e == "N" then
			u, v, fu, fv = 0, hz - 5, 0, -1
		elseif e == "S" then
			u, v, fu, fv = 0, -hz + 5, 0, 1
		elseif e == "E" then
			u, v, fu, fv = hx - 5, 0, -1, 0
		else
			u, v, fu, fv = -hx + 5, 0, 1, 0
		end
		local ok = true
		for _, mo in mouths do
			if mo.edge == e and math.abs(mo.off) < mo.w + 16 then
				ok = false
			end
		end
		for _, h in holes do
			if u > h.u0 - 16 and u < h.u1 + 16 and v > h.v0 - 8 and v < h.v1 + 8 then
				ok = false
			end
		end
		for _, h in bays do
			if u > h.u0 - 14 and u < h.u1 + 14 and v > h.v0 - 6 and v < h.v1 + 6 then
				ok = false
			end
		end
		if ok then
			local c = P(u, v, 0)
			local facing = V(ux * fu + vx * fv, 0, uz * fu + vz * fv)
			placeSign(m, V(c.X, Y + 4 + 3.4, c.Z), facing, 26, pd.name, nil, nil)
			break
		end
	end
	-- the bridge's name where a suspension bridge leaves the pad (the bridges builder's plaques sit
	-- on the anchorages beyond): a place sign on the right of the traffic heading onto the bridge,
	-- BRIDGE_SIGN_GAP beside the deck slab's edge and inset from the pad edge, facing that traffic;
	-- the first inset clear of the lamps, the kerb ring and every other mouth
	for _, mo in mouths do
		local name = mo.bridge
		if name == nil then
			continue
		end
		local W = BRIDGE_SIGN_W
		-- the outward heading through the mouth (du, dv), its right (-dv, du), the edge's half length
		local du, dv, ext, len = 1, 0, hx, hz
		if mo.edge == "W" then
			du, dv = -1, 0
		elseif mo.edge == "N" then
			du, dv, ext, len = 0, 1, hz, hx
		elseif mo.edge == "S" then
			du, dv, ext, len = 0, -1, hz, hx
		end
		local ru, rv = -dv, du
		local eu, ev = du * ext + (if du == 0 then mo.off else 0), dv * ext + (if dv == 0 then mo.off else 0)
		local lat = mo.w + BRIDGE_SIGN_GAP + W / 2
		local along = mo.off + (ru + rv) * lat -- the board centre's along-edge coordinate (ru + rv is +-1)
		if math.abs(along) + W / 2 > len - K - 0.5 then
			continue -- no room between the deck and the pad's kerb
		end
		for _, inset in BRIDGE_SIGN_INSETS do
			local cu, cv = eu - du * inset + ru * lat, ev - dv * inset + rv * lat
			local ok = true
			for _, L in lampAt do
				-- the lamp post's distance from the board's plan segment
				local a = (L[1] - cu) * ru + (L[2] - cv) * rv
				local b = (L[1] - cu) * du + (L[2] - cv) * dv
				local da = math.max(0, math.abs(a) - W / 2)
				if math.sqrt(da * da + b * b) < 3 then
					ok = false
				end
			end
			for _, other in mouths do
				if other ~= mo then
					for _, k in { -W / 2, 0, W / 2 } do
						local u, v = cu + ru * k, cv + rv * k
						local t, d
						if other.edge == "N" or other.edge == "S" then
							t, d = u, hz - math.abs(v)
						else
							t, d = v, hx - math.abs(u)
						end
						local near = (other.edge == "N" and v > 0) or (other.edge == "S" and v < 0) or (other.edge == "E" and u > 0) or (other.edge == "W" and u < 0)
						if near and d < 40 and math.abs(t - other.off) < other.w + 6 then
							ok = false
						end
					end
				end
			end
			if ok then
				local c = P(cu, cv, 0)
				local facing = V(-(ux * du + vx * dv), 0, -(uz * du + vz * dv))
				placeSign(m, V(c.X, Y + 4 + 3.4, c.Z), facing, W, name, nil, nil)
				break
			end
		end
	end
end

function Pads.bind(t: {
	flatLen: (Vector3) -> number,
	padMouths: { [string]: { { edge: string, off: number, w: number, skirtW: number, bridge: string? } } },
})
	flatLen = t.flatLen
	padMouths = t.padMouths
end

Pads.plaza = plaza
Pads.footbridge = footbridge
Pads.carBridge = carBridge
Pads.pad = pad

return Pads
