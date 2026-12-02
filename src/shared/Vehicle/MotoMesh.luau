--!strict
-- The Grand Prix Motorbike's mesh body, as data plus one build: the smooth fairing, beak, belly
-- pan, tank, tail, smoked bubble, winglet stacks, tail fins, exhaust and the wheels' slicks, rims,
-- spokes and brake discs, each livery region one channel (MeshKit). Laid out in metres in BodyKit's
-- frame (nose -Z, tyres on y = 0, centreline x = 0, the axles at z -/+0.725) and scaled by K studs
-- per metre (BodyKit.moto: d.wb / 1.45), the same stations BodyKit's chassis parts are placed by.
-- Plain Luau (no Roblox API): tools/mesh/moto_obj.luau exports it as OBJ, tools/test_moto_mesh.luau
-- checks it, BodyKit bakes it on the server (MeshKit.baked) and falls back to its part body.
--
-- Channels (the Paint attribute BodyKit.paint recolours, or a fixed colour):
--   Primary   upper fairing, beak, tank, tail top and sides
--   Tone      lower fairing and the tail's lower flanks (a dark body lifts it a shade)
--   Secondary beak stripe, side flash, side pods, tail flash and band; raised panels
--   Trim      pinlines on panel edges
--   Carbon    chin, belly pan, radiator duct, dash, bubble frame, winglets and end plates, wing
--             pods, tail fins, louvres, ground-effect pod, scoops
--   Light     Neon LED strips (the team colour that stands out)
--   Void      fixed near-black: the ram-air duct, hot-air outlet, gills, tail outlets, exhaust bore
--   Glass     the smoked bubble (no Paint)
--   TailLight, Titanium, Burnt  fixed: the tail light, the exhaust can and its heat-blued tip
local MeshKit = require("./MeshKit")

type Mesh = MeshKit.Mesh
type Loft = MeshKit.Loft

local MotoMesh = {}

local V = vector.create
local function lin(a: number, b: number): (number) -> number
	return function(t: number): number
		return a + (b - a) * t
	end
end
local function const(a: number): (number) -> number
	return function(_t: number): number
		return a
	end
end

-- studs per metre at the Moto's VehicleSpecs scale (BodyKit.moto computes it from the dims; the
-- offline tools use this)
MotoMesh.K_DEFAULT = 2.3337 / 0.725

-- the fixed geometry BodyKit's chassis and rider are laid out by (metres; BodyKit.moto reads them,
-- tools/test_moto_mesh pins them: the rider contract and the footprint must not move)
MotoMesh.AXLE_Z = 0.725
MotoMesh.GRIP = V(0.25, 0.85, -0.4)
MotoMesh.PEG = V(0, 0.47, 0.24) -- the pegs sit PEG_HALF either side
MotoMesh.PEG_HALF = 0.16
MotoMesh.SADDLE_TOP = V(0, 0.83, 0.13)
MotoMesh.FORK_X = 0.14
MotoMesh.FORK_RAKE = math.rad(24)
MotoMesh.FORK_R = 0.033 -- the gold outer tube's radius
-- the wheels (metres): VehicleSpecs' real Moto (17-inch slicks, 0.3 / 0.32 radius, 0.16 wide)
MotoMesh.REAR_DISC_X = 0.1163
MotoMesh.FRONT_DISC_X = 0.112

local function st(z: number, pts: { { number } }, rake: number?, dz: { number }?): MeshKit.Station
	return { z = z, pts = pts, rake = rake or 0, yref = 0.76, dz = dz }
end

------------------------------------------------------------------------------------------------
-- THE FRONT FAIRING: ram-air lip -> beak -> flanks -> belly pan -> trailing edge behind the knees.
-- Seven control points a half-section: keel, belly corner (the chin's crease), lower flank, the
-- crease (the widest line, a hard edge the two-tone splits on), shoulder, tank side, top (the
-- ridge, a hard edge along the beak). The beak is raked forward (rake: z per metre of height) so
-- its top overhangs the slot; behind the bubble the shoulders flare wide and high (0.23 m, 0.86 m)
-- so the fork tops, the top clamp and the clip-ons sit inside the fairing's outline.
local FF_ST: { MeshKit.Station } = {
	st(-0.935, { { 0, 0.731 }, { 0.040, 0.733 }, { 0.067, 0.746 }, { 0.075, 0.766 }, { 0.067, 0.786 }, { 0.040, 0.798 }, { 0, 0.800 } }, 1.0), -- the slot (inner lip)
	st(-0.957, { { 0, 0.714 }, { 0.052, 0.717 }, { 0.082, 0.735 }, { 0.092, 0.766 }, { 0.083, 0.797 }, { 0.053, 0.814 }, { 0, 0.819 } }, 1.0), -- the lip
	st(-0.938, { { 0, 0.684 }, { 0.058, 0.690 }, { 0.090, 0.720 }, { 0.100, 0.766 }, { 0.093, 0.81 }, { 0.056, 0.832 }, { 0, 0.840 } }, 1.0),
	st(-0.900, { { 0, 0.654 }, { 0.064, 0.662 }, { 0.098, 0.702 }, { 0.110, 0.764 }, { 0.104, 0.826 }, { 0.062, 0.858 }, { 0, 0.868 } }, 0.85),
	st(-0.800, { { 0, 0.636 }, { 0.070, 0.644 }, { 0.112, 0.690 }, { 0.125, 0.758 }, { 0.117, 0.838 }, { 0.068, 0.886 }, { 0, 0.898 } }, 0.4),
	st(-0.680, { { 0, 0.622 }, { 0.084, 0.630 }, { 0.134, 0.676 }, { 0.151, 0.748 }, { 0.147, 0.848 }, { 0.086, 0.902 }, { 0, 0.913 } }, 0.15),
	st(-0.560, { { 0, 0.572 }, { 0.110, 0.584 }, { 0.180, 0.640 }, { 0.209, 0.728 }, { 0.222, 0.854 }, { 0.140, 0.910 }, { 0, 0.919 } }, 0),
	st(-0.440, { { 0, 0.425 }, { 0.125, 0.442 }, { 0.208, 0.550 }, { 0.230, 0.690 }, { 0.233, 0.860 }, { 0.142, 0.906 }, { 0, 0.912 } }, 0),
	st(-0.330, { { 0, 0.205 }, { 0.112, 0.220 }, { 0.200, 0.362 }, { 0.224, 0.620 }, { 0.198, 0.814 }, { 0.092, 0.886 }, { 0, 0.895 } }, 0),
	st(-0.200, { { 0, 0.150 }, { 0.100, 0.165 }, { 0.190, 0.300 }, { 0.212, 0.580 }, { 0.176, 0.790 }, { 0.078, 0.872 }, { 0, 0.880 } }, 0),
	st(-0.060, { { 0, 0.150 }, { 0.085, 0.165 }, { 0.170, 0.300 }, { 0.190, 0.550 }, { 0.156, 0.770 }, { 0.070, 0.852 }, { 0, 0.860 } }, 0),
	st(0.070, { { 0, 0.240 }, { 0.066, 0.250 }, { 0.145, 0.340 }, { 0.164, 0.550 }, { 0.128, 0.755 }, { 0.064, 0.828 }, { 0, 0.836 } }, 0, { 0.08, 0.07, 0.05, 0.02, -0.01, -0.03, -0.04 }),
}
local FF_SHARP = { 1, 3, 6 }

-- THE TAIL: from under the seat to a high, sharp, upswept tip; six points a half-section (keel,
-- lower corner, lower flank, the crease, upper flank, top)
local TL_ST: { MeshKit.Station } = {
	{ z = 0.020, pts = { { 0, 0.550 }, { 0.085, 0.560 }, { 0.110, 0.620 }, { 0.120, 0.690 }, { 0.100, 0.765 }, { 0, 0.790 } } },
	{ z = 0.160, pts = { { 0, 0.590 }, { 0.090, 0.600 }, { 0.116, 0.652 }, { 0.123, 0.705 }, { 0.100, 0.782 }, { 0, 0.800 } } },
	{ z = 0.320, pts = { { 0, 0.655 }, { 0.090, 0.665 }, { 0.118, 0.712 }, { 0.125, 0.772 }, { 0.098, 0.850 }, { 0, 0.872 } } },
	{ z = 0.550, pts = { { 0, 0.735 }, { 0.075, 0.745 }, { 0.098, 0.782 }, { 0.101, 0.832 }, { 0.078, 0.890 }, { 0, 0.910 } } },
	{ z = 0.780, pts = { { 0, 0.815 }, { 0.048, 0.822 }, { 0.062, 0.850 }, { 0.064, 0.882 }, { 0.045, 0.924 }, { 0, 0.937 } } },
	{ z = 0.950, pts = { { 0, 0.886 }, { 0.016, 0.889 }, { 0.022, 0.905 }, { 0.022, 0.925 }, { 0.016, 0.944 }, { 0, 0.951 } } },
	{ z = 1.000, pts = { { 0, 0.925 }, { 0.002, 0.926 }, { 0.003, 0.930 }, { 0.003, 0.935 }, { 0.002, 0.940 }, { 0, 0.943 } } },
}
local TL_SHARP = { 1, 3 }

local FF: Loft = MeshKit.loft(FF_ST, { sharpS = FF_SHARP })
local TL: Loft = MeshKit.loft(TL_ST, { sharpS = TL_SHARP })
MotoMesh.FF = FF
MotoMesh.TL = TL

-- u along a loft at depth z of its control point s (bisection, the lofts run nose to tail)
local function uAt(L: Loft, z: number, s: number): number
	local lo, hi = 0, L.nst - 1
	for _ = 1, 40 do
		local mid = (lo + hi) / 2
		if MeshKit.S(L, mid, s).z < z then
			lo = mid
		else
			hi = mid
		end
	end
	return (lo + hi) / 2
end
MotoMesh.uAt = uAt

-- the fairing's (or tail's) half-section at depth z (metres), for inside tests
function MotoMesh.sectionAt(which: string, z: number): { vector }
	return MeshKit.sectionAt(if which == "TL" then TL else FF, z, 6)
end
function MotoMesh.inside(which: string, p: vector): boolean
	return MeshKit.inside(MotoMesh.sectionAt(which, p.z), p.x, p.y)
end
-- the fairing's half-width at height y, depth z
local function flankX(y: number, z: number): number
	return MeshKit.halfWidthAt(MotoMesh.sectionAt("FF", z), y)
end
MotoMesh.flankX = flankX

------------------------------------------------------------------------------------------------
-- winglets: per side three cambered aerofoils (downforce: inverted camber) stacked with open gaps
-- between a carbon root pod on the beak's flank and a thin end plate, swept back and drooping, each
-- lower element staggered rearward so the stack's leading edges run back in one raked line;
-- { root y, root leading edge z, root chord, tip chord, pitch (degrees) }. The end plate leans in at
-- the top (WING_LEAN), so head-on the box is a trapezoid of drooping blades, not a ladder.
MotoMesh.WING_TIP = 0.27 -- the end plates' outer face at mid height (metres off the centreline)
MotoMesh.WINGS = {
	{ 0.826, -0.858, 0.106, 0.09, 9 },
	{ 0.782, -0.826, 0.093, 0.08, 12 },
	{ 0.738, -0.794, 0.081, 0.07, 15 },
}
local WING_SWEEP, WING_DROOP, WING_LEAN = math.rad(20), math.rad(12), math.rad(12)
local WING_MID_Y = 0.75

-- the root of a winglet element: just inside the fairing's flank (and its pod) along its root chord
local function wingRoot(e: { number }): number
	local ys, zs, c = e[1], e[2], e[3]
	return math.min(flankX(ys, zs), flankX(ys, zs + c * 0.5), flankX(ys + c * 0.1, zs + c)) + 0.004
end

-- the end plate's inner face at height y
local function plateX(y: number): number
	return MotoMesh.WING_TIP - 0.009 - (y - WING_MID_Y) * math.tan(WING_LEAN)
end

-- each element as its own mesh (channel "Carbon") and its tip section
local function wingElements(): ({ Mesh }, { { vector } })
	local meshes, tips = {}, {}
	for _, e in MotoMesh.WINGS do
		local m: Mesh = {}
		local root = wingRoot(e)
		-- the tip ends in the plate: solve the drooping tip's height for the leaning plate
		local span = plateX(e[1]) + 0.004 - root
		for _ = 1, 4 do
			local yTip = e[1] - span * math.tan(WING_DROOP)
			span = plateX(yTip) + 0.004 - root
		end
		local tip = MeshKit.wing(m, "Carbon", {
			root = V(root, e[1], e[2]),
			span = span,
			rootChord = e[3],
			tipChord = e[4],
			camber = -0.06,
			thickness = 0.1,
			sweep = WING_SWEEP,
			droop = WING_DROOP,
			pitch = math.rad(e[5]),
			washout = math.rad(3),
			sections = 6,
		})
		table.insert(meshes, m)
		table.insert(tips, tip)
	end
	return meshes, tips
end

-- each element's vertices (the gap test)
function MotoMesh.wingSections(): { { vector } }
	local meshes = wingElements()
	local out = {}
	for _, m in meshes do
		table.insert(out, m.Carbon.pos)
	end
	return out
end

-- convex hull of 2D points (monotone chain), counter-clockwise
local function hull(pts: { { number } }): { { number } }
	local P = table.clone(pts)
	table.sort(P, function(a: { number }, b: { number }): boolean
		return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2])
	end)
	local function cross(o: { number }, a: { number }, b: { number }): number
		return (a[1] - o[1]) * (b[2] - o[2]) - (a[2] - o[2]) * (b[1] - o[1])
	end
	local lower, upper = {}, {}
	for _, p in P do
		while #lower >= 2 and cross(lower[#lower - 1], lower[#lower], p) <= 0 do
			table.remove(lower)
		end
		table.insert(lower, p)
	end
	for i = #P, 1, -1 do
		local p = P[i]
		while #upper >= 2 and cross(upper[#upper - 1], upper[#upper], p) <= 0 do
			table.remove(upper)
		end
		table.insert(upper, p)
	end
	table.remove(lower)
	table.remove(upper)
	for _, p in upper do
		table.insert(lower, p)
	end
	return lower
end

------------------------------------------------------------------------------------------------
-- the body

local function buildBody(m: Mesh)
	-- the fairing shell, by region
	MeshKit.shell(m, FF, function(u: number, s: number): string?
		if u < 1 then
			return "Carbon" -- the slot's carbon lip
		end
		if s < 1 or (u >= 6.5 and s < 1.25) then
			return "Carbon" -- the chin and the belly pan
		end
		if u >= 3.9 and u <= 6.3 and s > 4.5 then
			return "Carbon" -- under the bubble: the dash
		end
		if u >= 6 and s < 3 then
			return "Tone" -- the lower fairing, under the crease
		end
		return "Primary"
	end, { perU = 8, perS = 5 })
	MeshKit.cap(m, FF, FF.nst - 1, "Carbon", 1)

	-- the ram-air duct: from the slot's inner lip into the nose, closed 0.12 m deep
	do
		local lip = MeshKit.section(FF, 0)
		local ring0: { vector } = {}
		for _, s in MeshKit.linspace(0, FF.ncp - 1, 4) do
			table.insert(ring0, MeshKit.S(FF, 0, s, lip))
		end
		for k = #ring0 - 1, 2, -1 do
			table.insert(ring0, MeshKit.mirrorV(ring0[k]))
		end
		local c = V(0, 0, 0)
		for _, p in ring0 do
			c += p
		end
		c /= #ring0
		local rings: { { vector } } = {}
		for _, sd in { { 1.0, 0 }, { 0.86, 0.035 }, { 0.66, 0.075 }, { 0.42, 0.11 }, { 0.2, 0.124 } } do
			local r = {}
			for _, p in ring0 do
				table.insert(r, c + (p - c) * sd[1] + V(0, 0, sd[2]))
			end
			table.insert(rings, r)
		end
		-- a tube seen from inside: build it, then flip it inside out
		local duct: Mesh = {}
		MeshKit.tube(duct, "Void", rings, { open = true })
		local d = duct.Void
		for i, t in d.tris do
			d.tris[i] = { t[1], t[3], t[2] }
		end
		for i, n in d.nrm do
			d.nrm[i] = -n
		end
		MeshKit.merge(m, duct)
		-- its back wall
		local back = rings[#rings]
		local bc = V(0, 0, 0)
		for _, p in back do
			bc += p
		end
		bc /= #back
		local pos, nrm, tris = { bc }, { V(0, 0, -1) }, {}
		for _, p in back do
			table.insert(pos, p)
			table.insert(nrm, V(0, 0, -1))
		end
		for k = 1, #back do
			MeshKit.orientedTri(tris, pos, 1, 1 + k, 1 + k % #back + 1, V(0, 0, -1))
		end
		MeshKit.add(m, "Void", pos, nrm, tris)
	end

	-- the tail shell
	MeshKit.shell(m, TL, function(_u: number, s: number): string?
		if s < 1 then
			return "Carbon"
		end
		if s < 2 then
			return "Tone"
		end
		return "Primary"
	end, { perU = 7, perS = 6 })
	MeshKit.cap(m, TL, 0, "Carbon", -1)
	MeshKit.cap(m, TL, TL.nst - 1, "Primary", 1)

	-- THE BUBBLE: a smoked screen from the beak's top (u 3.95) to a crown at its open back edge
	-- (u 6.45), standing proud of the top line on a carbon frame; both faces modelled
	do
		local rows: { { vector } } = {}
		for _, r in { { 3.95, 0.006, 0 }, { 4.6, 0.038, 0 }, { 5.3, 0.058, 0 }, { 6.0, 0.06, 0 }, { 6.45, 0.058, 0 } } do
			local u, crown = r[1], r[2]
			local sec = MeshKit.section(FF, u)
			local base = MeshKit.S(FF, u, 4.5, sec)
			local top = MeshKit.S(FF, u, 6, sec)
			local pts = {}
			for k = 0, 12 do
				local f = k / 12
				local x = base.x * math.cos(f * math.pi / 2) ^ 0.85
				local y = base.y + (top.y + crown - base.y) * math.sin(f * math.pi / 2) ^ 0.7
				local z = base.z + (top.z - base.z) * f
				table.insert(pts, V(x, y + 0.006, z))
			end
			local ring = table.clone(pts)
			for k = #pts - 1, 1, -1 do
				table.insert(ring, MeshKit.mirrorV(pts[k]))
			end
			table.insert(rows, ring)
		end
		local I, n = #rows, #rows[1]
		local pos, nrm, tris = {}, {}, {}
		for i = 1, I do
			for k = 1, n do
				local p = rows[i][k]
				local t = rows[i][math.min(k + 1, n)] - rows[i][math.max(k - 1, 1)]
				local a = rows[math.min(i + 1, I)][k] - rows[math.max(i - 1, 1)][k]
				local nn = MeshKit.unit(vector.cross(a, t))
				if nn.y < 0 then
					nn = -nn
				end
				table.insert(pos, p)
				table.insert(nrm, nn)
			end
		end
		for i = 1, I - 1 do
			for k = 1, n - 1 do
				local a, b, c, d = (i - 1) * n + k, (i - 1) * n + k + 1, i * n + k + 1, i * n + k
				MeshKit.orientedTri(tris, pos, a, b, c, nrm[a])
				MeshKit.orientedTri(tris, pos, a, c, d, nrm[a])
			end
		end
		-- the inner face, 4 mm under, facing the rider
		local count = #pos
		for i = 1, count do
			table.insert(pos, pos[i] - nrm[i] * 0.004)
			table.insert(nrm, -nrm[i])
		end
		local nt = #tris
		for i = 1, nt do
			local t = tris[i]
			table.insert(tris, { t[1] + count, t[3] + count, t[2] + count })
		end
		MeshKit.add(m, "Glass", pos, nrm, tris)
		-- the carbon frame the bubble stands on (both sides and over the front)
		MeshKit.patch(m, FF, "Carbon", 3.85, 6.45, const(4.3), const(4.62), 0.008, { raised = true, perU = 10, perS = 14 })
		MeshKit.patch(m, FF, "Carbon", 3.78, 3.98, const(4.3), const(6.0), 0.008, { raised = true, perU = 10, perS = 10 })
	end

	-- THE WINGLETS (see MotoMesh.WINGS): a root pod, three elements, a thin end plate round their
	-- tips with an LED along its leading edge
	do
		local side: Mesh = {}
		local meshes, tips = wingElements()
		for _, em in meshes do
			MeshKit.merge(side, em)
		end
		-- the end plate: the side-view hull of the tips, 1.2 cm proud all round, 9 mm thick, built
		-- upright at WING_TIP and leaned in about its mid height
		local pts: { { number } } = {}
		for _, ring in tips do
			for _, p in ring do
				table.insert(pts, { p.z, p.y })
			end
		end
		local H = hull(pts)
		local cz, cy = 0, 0
		for _, h in H do
			cz += h[1]
			cy += h[2]
		end
		cz /= #H
		cy /= #H
		local outline: { { number } } = {}
		for _, h in H do
			local dz, dy = h[1] - cz, h[2] - cy
			local l = math.max(math.sqrt(dz * dz + dy * dy), 1e-6)
			table.insert(outline, { h[1] + dz / l * 0.012, h[2] + dy / l * 0.012 })
		end
		local plate: Mesh = {}
		local x0 = MotoMesh.WING_TIP - 0.0045
		MeshKit.extrude(plate, "Carbon", outline, V(x0, 0, 0), V(0, 0, 1), V(0, 1, 0), 0.009)
		-- the LED along the plate's leading edge (its foremost hull edge from the bottom to the top)
		do
			local iFront = 1
			for i, h in outline do
				if h[1] < outline[iFront][1] then
					iFront = i
				end
			end
			local lowP, highP = outline[iFront], outline[iFront]
			for _, h in outline do
				if h[1] < outline[iFront][1] + 0.03 then
					if h[2] < lowP[2] then
						lowP = h
					end
					if h[2] > highP[2] then
						highP = h
					end
				end
			end
			-- (on the plate's outer face, 3 mm proud, 7 mm wide, just behind the edge)
			local p0 = V(x0 + 0.006, lowP[2] + 0.008, lowP[1] + 0.008)
			local p1 = V(x0 + 0.006, highP[2] - 0.008, highP[1] + 0.008)
			local d = p1 - p0
			local poly = { { 0, -0.0035 }, { vector.magnitude(d), -0.0035 }, { vector.magnitude(d), 0.0035 }, { 0, 0.0035 } }
			MeshKit.extrude(plate, "Light", poly, p0, MeshKit.unit(d), V(0, 0, -1), 0.003)
		end
		local cl, sl = math.cos(WING_LEAN), math.sin(WING_LEAN)
		local px, py = MotoMesh.WING_TIP, WING_MID_Y
		MeshKit.merge(side, MeshKit.transform(plate, function(p: vector): vector
			local dx, dy = p.x - px, p.y - py
			return V(px + dx * cl - dy * sl, py + dx * sl + dy * cl, p.z)
		end))
		-- the root pod: a smooth carbon blister on the beak's flank the roots grow out of
		do
			local pod = MeshKit.loft({
				{ z = -0.9, pts = { { 0, 0.765 }, { 0.004, 0.766 }, { 0.006, 0.772 }, { 0.004, 0.778 }, { 0, 0.779 } } },
				{ z = -0.87, pts = { { 0, 0.7 }, { 0.016, 0.708 }, { 0.024, 0.772 }, { 0.016, 0.838 }, { 0, 0.846 } } },
				{ z = -0.8, pts = { { 0, 0.69 }, { 0.022, 0.7 }, { 0.03, 0.776 }, { 0.022, 0.854 }, { 0, 0.864 } } },
				{ z = -0.72, pts = { { 0, 0.698 }, { 0.016, 0.706 }, { 0.022, 0.77 }, { 0.016, 0.836 }, { 0, 0.844 } } },
				{ z = -0.66, pts = { { 0, 0.745 }, { 0.003, 0.746 }, { 0.004, 0.76 }, { 0.003, 0.772 }, { 0, 0.773 } } },
			})
			local podMesh: Mesh = {}
			MeshKit.shell(podMesh, pod, function(): string?
				return "Carbon"
			end, { perU = 6, perS = 4 })
			-- (the flank's half-width at the pod's mid height, sampled along it and interpolated)
			local zs, xs = {}, {}
			for k = 0, 8 do
				local z = -0.9 + 0.24 * k / 8
				zs[k + 1], xs[k + 1] = z, flankX(0.775, z)
			end
			local function podX(z: number): number
				local t = math.clamp((z + 0.9) / 0.24 * 8, 0, 7.999)
				local i = math.floor(t)
				return xs[i + 1] + (xs[i + 2] - xs[i + 1]) * (t - i)
			end
			MeshKit.merge(side, MeshKit.transform(podMesh, function(p: vector): vector
				return V(p.x + podX(p.z) - 0.004, p.y, p.z)
			end, function(n: vector): vector
				return n
			end))
		end
		MeshKit.both(m, side)
	end


	-- THE TAIL FINS: three thin swept carbon strakes along each lower flank
	do
		local side: Mesh = {}
		for i, z in { 0.44, 0.58, 0.72 } do
			local ln, h = 0.15 + i * 0.012, 0.032 + i * 0.006
			local a = MeshKit.S(TL, uAt(TL, z, 1.35), 1.35)
			local b = MeshKit.S(TL, uAt(TL, z + ln, 1.35), 1.35)
			local n = MeshKit.N(TL, uAt(TL, z + ln, 1.35), 1.35)
			local out = MeshKit.unit(n * 0.8 + V(0, 0.6, 0))
			local c = b + out * h + V(0, 0, 0.01)
			local ex = MeshKit.unit(b - a)
			local ey = MeshKit.unit((c - a) - ex * vector.dot(c - a, ex))
			local function loc(p: vector): { number }
				return { vector.dot(p - a, ex), vector.dot(p - a, ey) }
			end
			MeshKit.extrude(side, "Carbon", { loc(a - n * 0.004), loc(b - n * 0.004), loc(c) }, a, ex, ey, 0.007)
		end
		MeshKit.both(m, side)
	end

	-- LIVERY AND DETAIL PANELS (laid on the shells a few mm proud; raised ones have skirts)
	-- the radiator duct: the dark inner fairing ahead of the lower panel's raked leading edge
	MeshKit.patch(m, FF, "Carbon", 6.0, 7.75, const(1.0), function(t: number): number
		return math.max(1.05, 2.9 - 1.85 * t ^ 0.9)
	end, 0.003, { perS = 14 })
	-- a secondary stripe along the beak's top (both halves meet on the ridge)
	MeshKit.patch(m, FF, "Secondary", 1.6, 3.95, lin(5.5, 5.62), const(6.0), 0.003)
	-- the side flash: a long secondary arrow on the upper flank, pointing back to the knee, a trim
	-- pinline under it
	MeshKit.patch(m, FF, "Secondary", 5.4, 8.6, function(t: number): number
		return 3.25 + 0.55 * t
	end, function(t: number): number
		return 4.35 - 0.45 * t ^ 1.4
	end, 0.004, { raised = true })
	MeshKit.patch(m, FF, "Trim", 5.5, 8.5, function(t: number): number
		return 3.13 + 0.55 * t
	end, function(t: number): number
		return 3.19 + 0.55 * t
	end, 0.005, { raised = true, perS = 30 })
	-- the side pods: a raised secondary panel on the lower fairing, an LED strip on its top edge,
	-- on a carbon ground-effect pod
	MeshKit.patch(m, FF, "Secondary", 7.7, 10.9, function(t: number): number
		return 1.75 - 0.45 * t
	end, function(t: number): number
		return 2.85 - 1.2 * t ^ 0.8
	end, 0.005, { raised = true })
	MeshKit.patch(m, FF, "Carbon", 8.4, 10.2, lin(1.32, 1.28), lin(1.62, 1.45), 0.016, { raised = true })
	MeshKit.patch(m, FF, "Light", 8.45, 10.1, lin(1.63, 1.46), lin(1.69, 1.52), 0.019, { raised = true, perS = 30 })
	-- the pod's vent louvres
	for k = 0, 3 do
		local u = 8.55 + k * 0.38
		MeshKit.patch(m, FF, "Void", u, u + 0.12, lin(1.36, 1.33), lin(1.56, 1.5), 0.0175, {})
	end
	-- the hot-air outlet behind the front tyre (a dark recess) and its carbon louvres
	MeshKit.patch(m, FF, "Void", 7.0, 7.85, lin(1.35, 1.45), lin(2.55, 2.5), 0.002)
	for k = 0, 3 do
		local u = 7.1 + k * 0.2
		MeshKit.patch(m, FF, "Carbon", u, u + 0.08, lin(1.4, 1.42), lin(2.48, 2.5), 0.012, { raised = true })
	end
	-- the gills between the outlet and the knee: six dark slots in a carbon surround
	MeshKit.patch(m, FF, "Carbon", 8.5, 9.95, lin(3.12, 3.2), lin(3.78, 3.86), 0.005, { raised = true, perS = 12 })
	for k = 0, 4 do
		local u = 8.6 + k * 0.27
		MeshKit.patch(m, FF, "Void", u, u + 0.08, lin(3.2, 3.26), lin(3.7, 3.76), 0.0065)
	end
	-- the tail: a secondary flash kicking up to the tip, the LED along the crease, three dark outlets,
	-- a band over the top, the tail light under the tip
	MeshKit.patch(m, TL, "Secondary", 2.6, 5.3, function(t: number): number
		return 2.15 + 0.4 * t
	end, function(t: number): number
		return 3.6 - 0.25 * t
	end, 0.003, { raised = true })
	MeshKit.patch(m, TL, "Light", 3.0, 5.4, lin(2.94, 2.96), lin(3.06, 3.04), 0.006, { raised = true, perS = 30 })
	for k = 0, 2 do
		local u = 2.25 + k * 0.22
		MeshKit.patch(m, TL, "Void", u, u + 0.12, lin(2.25, 2.35), lin(2.85, 2.95), 0.002)
	end
	MeshKit.patch(m, TL, "Secondary", 2.0, 5.0, lin(4.65, 4.75), const(5.0), 0.003)
	MeshKit.patch(m, TL, "TailLight", 4.5, 5.6, const(0.35), const(0.95), 0.004, { raised = true, perS = 20 })

	-- THE EXHAUST: a short, fat titanium can under the tail, its heat-blued tip and dark bore
	do
		local a, b = V(0.058, 0.69, 0.52), V(0.05, 0.752, 0.8)
		local axis = b - a
		local L = vector.magnitude(axis)
		local R = 0.061
		MeshKit.lathe(m, "Titanium", { { 0, -0.002 }, { R * 0.82, 0 }, { R, 0.03 }, { R, L - 0.05 } }, a, axis, 24, { sharp = { 2 } })
		MeshKit.lathe(m, "Burnt", { { R, L - 0.05 }, { R * 0.98, L - 0.01 }, { R * 0.9, L }, { R * 0.62, L }, { R * 0.6, L - 0.006 } }, a, axis, 24, { sharp = { 3 } })
		MeshKit.lathe(m, "Void", { { R * 0.6, L - 0.006 }, { 0, L - 0.03 } }, a, axis, 24)
	end
end

-- the brake-cooling scoops: a small carbon duct each side ahead of the caliper, its dark mouth
-- facing the airstream (fork-fixed, so part of the body)
local function buildScoops(m: Mesh, rF: number)
	local side: Mesh = {}
	local c = V(0.163, rF + 0.068, -0.725 + 0.112)
	local rings = {}
	for i, zz in { -0.04, -0.01, 0.03 } do
		local w, h = 0.011 * (1 - 0.12 * (i - 1)), 0.02 * (1 - 0.2 * (i - 1))
		local r = {}
		for k = 0, 11 do
			local a = k / 12 * math.pi * 2
			table.insert(r, c + V(math.cos(a) * w, math.sin(a) * h + zz * math.sin(math.rad(20)), zz * math.cos(math.rad(20))))
		end
		table.insert(rings, r)
	end
	MeshKit.tube(side, "Carbon", rings, {})
	MeshKit.lathe(side, "Void", { { 0.0075, 0 }, { 0, 0.001 } }, rings[1][1] - V(0.011, 0, 0) - V(0, 0, 0.001), V(0, -math.sin(math.rad(20)), -math.cos(math.rad(20))), 10)
	MeshKit.both(m, side)
end

-- Builds the body's channels in studs (K studs per metre). rF: the front tyre's radius (metres).
function MotoMesh.build(K: number, rF: number?): Mesh
	local m: Mesh = {}
	buildBody(m)
	buildScoops(m, rF or 0.3)
	return MeshKit.scale(m, K)
end

------------------------------------------------------------------------------------------------
-- the wheels: a fat slick (a lathe of its rounded profile), the rim with a pinline each side,
-- seven forged spokes splitting in two at the rim and the brakes: the front's twin 355 mm floating
-- discs on gold six-arm carriers (open windows, so the spokes and hub show through), the rear's
-- smaller disc on a gold carrier. Channels: Slick, Rim, RimLine, Disc, Carrier. Built at the hub.

-- the slick: seated on the rim's lips (half-width w) at the bead, bulging out to its full width
-- low on the sidewall and rounding over a fat crown
local function slick(m: Mesh, hub: vector, r: number, vw: number, rimR: number, w: number)
	local hw = vw / 2
	local prof = { { rimR - 0.004, -w }, { rimR + 0.01, -(w + hw) / 2 - 0.004 } }
	local n = 16
	for k = 0, n do
		local th = math.rad(-80 + 160 * k / n)
		local sn, cs = math.sin(th), math.cos(th)
		local a = hw * (if sn < 0 then -1 else 1) * math.abs(sn) ^ (2 / 3.2)
		local rr = rimR + (r - rimR) * math.abs(cs) ^ (2 / 3.2)
		table.insert(prof, { rr, a })
	end
	table.insert(prof, { rimR + 0.01, (w + hw) / 2 + 0.004 })
	table.insert(prof, { rimR - 0.004, w })
	MeshKit.lathe(m, "Slick", prof, hub, V(1, 0, 0), 48)
end

local function rim(m: Mesh, hub: vector, vw: number, rimR: number, spokes: number)
	local w = vw * 0.36 -- the rim's half-width at the lip
	-- the rim: a barrel just inside the tyre's bead, its lips, the dark well
	MeshKit.lathe(m, "Rim", { { rimR, -w }, { rimR, w }, { rimR - 0.012, w }, { rimR - 0.018, w * 0.6 }, { rimR - 0.018, -w * 0.6 }, { rimR - 0.012, -w } }, hub, V(1, 0, 0), 48, { closed = true, sharp = { 1, 2, 3, 6 } })
	-- the pinline on each face of the lip
	for _, s in { -1, 1 } do
		local a = s * (w + 0.0025)
		local prof = if s > 0
			then { { rimR + 0.002, a - 0.001 }, { rimR + 0.002, a }, { rimR - 0.008, a }, { rimR - 0.008, a - 0.001 } }
			else { { rimR - 0.008, a + 0.001 }, { rimR - 0.008, a }, { rimR + 0.002, a }, { rimR + 0.002, a + 0.001 } }
		MeshKit.lathe(m, "RimLine", prof, hub, V(1, 0, 0), 48, { closed = true, sharp = { 1, 2, 3, 4 } })
	end
	-- the spokes: seven, each splitting in two at its knee, one extrusion in the wheel's plane
	local tip = rimR - 0.014
	for i = 1, spokes do
		local a0 = i / spokes * math.pi * 2
		local function at(R: number, a: number): { number }
			return { math.sin(a) * R, math.cos(a) * R } -- (y, z) in the wheel plane
		end
		local kneeR = tip * 0.56
		local hw0, hw1, tw = 0.013, 0.011, 0.007
		local da = 0.12
		local poly = {}
		local function push(R: number, a: number, off: number)
			-- a point at radius R, angle a, offset `off` sideways (perpendicular to the radius)
			local p = at(R, a)
			local q = at(1, a + math.pi / 2)
			table.insert(poly, { p[1] + q[1] * off, p[2] + q[2] * off })
		end
		push(0.035, a0, -hw0)
		push(kneeR, a0, -hw1)
		push(tip, a0 - da, -tw)
		push(tip, a0 - da, tw)
		push(kneeR + 0.03, a0, 0)
		push(tip, a0 + da, -tw)
		push(tip, a0 + da, tw)
		push(kneeR, a0, hw1)
		push(0.035, a0, hw0)
		MeshKit.extrude(m, "Rim", poly, hub, V(0, 1, 0), V(0, 0, 1), w * 1.1)
	end
	-- the hub's shell
	MeshKit.lathe(m, "Rim", { { 0.03, -w * 0.9 }, { 0.045, -w * 0.8 }, { 0.045, w * 0.8 }, { 0.03, w * 0.9 } }, hub, V(1, 0, 0), 20)
end

-- a floating disc at x offset dx: a steel annulus Ro..Ri, a gold carrier of `arms` arms from the
-- boss to the disc's inner edge (open windows between them)
local function disc(m: Mesh, hub: vector, dx: number, Ro: number, Ri: number, arms: number, t: number)
	local c = hub + V(dx, 0, 0)
	local h = t / 2
	MeshKit.lathe(m, "Disc", { { Ro, -h }, { Ro, h }, { Ri, h }, { Ri, -h } }, c, V(1, 0, 0), 48, { closed = true, sharp = { 1, 2, 3, 4 } })
	-- the carrier: a boss ring, the arms (slightly outboard of the disc), bobbins at their ends
	local s = if dx < 0 then -1 else 1
	local cc = c + V(s * 0.004, 0, 0)
	MeshKit.lathe(m, "Carrier", { { 0.065, -h }, { 0.065, h }, { 0.04, h }, { 0.04, -h } }, cc, V(1, 0, 0), 24, { closed = true, sharp = { 1, 2, 3, 4 } })
	for i = 1, arms do
		local a = (i - 0.5) / arms * math.pi * 2
		local dir = { math.sin(a), math.cos(a) }
		local q = { math.cos(a), -math.sin(a) }
		local r0, r1 = 0.058, Ri + 0.012
		local w0, w1 = 0.016, 0.01
		local poly = {
			{ dir[1] * r0 - q[1] * w0, dir[2] * r0 - q[2] * w0 },
			{ dir[1] * r1 - q[1] * w1, dir[2] * r1 - q[2] * w1 },
			{ dir[1] * r1 + q[1] * w1, dir[2] * r1 + q[2] * w1 },
			{ dir[1] * r0 + q[1] * w0, dir[2] * r0 + q[2] * w0 },
		}
		MeshKit.extrude(m, "Carrier", poly, cc, V(0, 1, 0), V(0, 0, 1), t)
		local b = cc + V(s * 0.002, dir[1] * (Ri + 0.004), dir[2] * (Ri + 0.004))
		MeshKit.lathe(m, "Carrier", { { 0.007, -h - 0.002 }, { 0.007, h + 0.002 }, { 0.0, h + 0.002 } }, b, V(1, 0, 0), 10, { sharp = { 2 } })
	end
end

-- Builds one wheel's channels in studs at its hub (metres in, scaled by K): r the tyre's radius,
-- w the physics tyre's width (metres).
function MotoMesh.wheel(K: number, front: boolean, r: number, w: number): Mesh
	local m: Mesh = {}
	local hub = V(0, r, if front then -MotoMesh.AXLE_Z else MotoMesh.AXLE_Z)
	local vw = if front then w * 0.92 else w * 1.15
	local rimR = r - 0.085
	slick(m, hub, r, vw, rimR, vw * 0.36)
	rim(m, hub, vw, rimR, 7)
	if front then
		for _, s in { -1, 1 } do
			disc(m, hub, s * MotoMesh.FRONT_DISC_X, 0.1775, 0.146, 6, 0.006)
		end
	else
		disc(m, hub, -MotoMesh.REAR_DISC_X, 0.11, 0.08, 5, 0.006)
	end
	return MeshKit.scale(m, K)
end

return MotoMesh
