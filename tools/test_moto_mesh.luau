--!strict
-- Offline checks of the Grand Prix Motorbike's mesh body (src/shared/Vehicle/MotoMesh, MeshKit):
--   luau tools/test_moto_mesh.luau        (repo root, a second or two)
-- * the scale matches VehicleSpecs (K = wheelbase / 1.45), the rider and chassis points are the
--   round-7 ones (grips, pegs, seat), so the rider, physics and footprint cannot move
-- * the footprint: every channel inside round 7's box (z -3.30 .. 3.365 studs, top 3.177), the
--   shells within a 0.805-stud half-width, winglet tips and bar ends within 0.966
-- * budgets: no channel over 15,000 triangles (an EditableMesh takes 20,000), the body about 30k
-- * clean geometry: no NaN or zero-length normals, unit normals, triangles facing the way their
--   normals do (the winding Roblox draws: counter-clockwise about the outward normal), closed
--   solids with positive signed volume
-- * the fork tops, the top clamp, the steering head and the clip-on clamps inside the fairing
-- * winglet elements at least 0.05 studs apart (open gaps)
local MeshKit = require("../src/shared/Vehicle/MeshKit")
local MotoMesh = require("../src/shared/Vehicle/MotoMesh")
local VehicleSpecs = require("../src/shared/Vehicle/VehicleSpecs")

local failures = 0
local function check(ok: boolean, fmt: string, ...: any)
	if not ok then
		failures += 1
		print("FAIL  " .. string.format(fmt, ...))
	end
end

-- the scale
local spec = VehicleSpecs.get("Moto")
local S = VehicleSpecs.METERS_PER_STUD
local K = spec.wheelbase / S / 1.45
check(math.abs(K - MotoMesh.K_DEFAULT) < 1e-3, "K %.5f from VehicleSpecs, MotoMesh.K_DEFAULT %.5f", K, MotoMesh.K_DEFAULT)
local rF, rR, ww = spec.wheelRadiusFront / S / K, spec.wheelRadiusRear / S / K, spec.wheelWidth / S / K

-- the rider contract and the chassis points (round 7, 3d84b20)
local function near(a: vector, b: vector): boolean
	return vector.magnitude(a - b) < 1e-6
end
check(near(MotoMesh.GRIP, vector.create(0.25, 0.85, -0.4)), "grip moved: %s", tostring(MotoMesh.GRIP))
check(near(MotoMesh.PEG, vector.create(0, 0.47, 0.24)) and MotoMesh.PEG_HALF == 0.16, "pegs moved")
check(near(MotoMesh.SADDLE_TOP, vector.create(0, 0.83, 0.13)), "seat moved")
check(MotoMesh.AXLE_Z == 0.725, "axles moved")

-- build
local t0 = os.clock()
local body = MotoMesh.build(K, rF)
local wheelF = MotoMesh.wheel(K, true, rF, ww)
local wheelR = MotoMesh.wheel(K, false, rR, ww)
local ms = (os.clock() - t0) * 1000
print(string.format("built in %.0f ms", ms))

-- budgets and clean geometry
local function audit(label: string, m: MeshKit.Mesh): number
	local total = 0
	for name, c in m do
		local nt = #c.tris
		total += nt
		check(nt <= 15000, "%s%s: %d triangles (cap 15,000)", label, name, nt)
		check(#c.pos <= 60000, "%s%s: %d vertices", label, name, #c.pos)
		check(#c.pos == #c.nrm, "%s%s: %d positions, %d normals", label, name, #c.pos, #c.nrm)
		local bad = 0
		for i, n in c.nrm do
			local l = vector.magnitude(n)
			local p = c.pos[i]
			if l ~= l or math.abs(l - 1) > 1e-3 or p.x ~= p.x or p.y ~= p.y or p.z ~= p.z then
				bad += 1
			end
		end
		check(bad == 0, "%s%s: %d NaN or non-unit normals / positions", label, name, bad)
		local against, degenerate = 0, 0
		for _, t in c.tris do
			local a, b, d = c.pos[t[1]], c.pos[t[2]], c.pos[t[3]]
			for _, k in t do
				check(k >= 1 and k <= #c.pos, "%s%s: index %d out of range", label, name, k)
			end
			local g = vector.cross(b - a, d - a)
			if vector.magnitude(g) < 1e-12 then
				degenerate += 1
			elseif vector.dot(g, c.nrm[t[1]] + c.nrm[t[2]] + c.nrm[t[3]]) < 0 then
				against += 1
			end
		end
		check(against <= nt * 0.01, "%s%s: %d of %d triangles wound against their normals", label, name, against, nt)
		check(degenerate <= nt * 0.02, "%s%s: %d degenerate triangles", label, name, degenerate)
	end
	return total
end
local bodyTris = audit("Body", body)
local wheelTris = audit("WheelF", wheelF) + audit("WheelR", wheelR)
print(string.format("body %d triangles, wheels %d", bodyTris, wheelTris))
check(bodyTris <= 32000, "body %d triangles (budget about 30,000)", bodyTris)
check(wheelTris <= 16000, "wheels %d triangles", wheelTris)
-- closed solids face out
for _, pair in { { wheelF, "Disc" }, { wheelR, "Disc" }, { wheelF, "RimLine" } } do
	local c = (pair[1] :: MeshKit.Mesh)[pair[2] :: string]
	check(MeshKit.signedVolume(c) > 0, "%s: signed volume %.5f (inside out)", pair[2] :: string, MeshKit.signedVolume(c))
end

-- the footprint (studs): round 7's box
local function within(label: string, m: MeshKit.Mesh, halfW: number)
	local lo, hi = MeshKit.bbox(m)
	check(lo.z >= -3.30 - 1e-3 and hi.z <= 3.365 + 1e-3, "%s: z %.3f .. %.3f outside -3.30 .. 3.365", label, lo.z, hi.z)
	check(hi.y <= 3.177 + 1e-3 and lo.y >= -1e-3, "%s: y %.3f .. %.3f outside 0 .. 3.177", label, lo.y, hi.y)
	check(math.max(-lo.x, hi.x) <= halfW + 1e-3, "%s: half-width %.3f over %.3f", label, math.max(-lo.x, hi.x), halfW)
end
within("body", body, 0.966)
within("front wheel", wheelF, 0.966)
within("rear wheel", wheelR, 0.966)
-- the shells (the lofts' surfaces) within 0.805
for _, L in { MotoMesh.FF, MotoMesh.TL } do
	local w = 0
	for u = 0, L.nst - 1, 0.1 do
		local sec = MeshKit.section(L, u)
		for s = 0, L.ncp - 1, 0.1 do
			w = math.max(w, math.abs(MeshKit.S(L, u, s, sec).x))
		end
	end
	check(w * K <= 0.805, "shell half-width %.3f studs over 0.805", w * K)
end

-- forks, clamp, head and clip-ons inside the fairing (metres)
do
	local rake = MotoMesh.FORK_RAKE
	local up = vector.create(0, math.cos(rake), math.sin(rake))
	local axle = vector.create(MotoMesh.FORK_X, rF, -MotoMesh.AXLE_Z)
	local top = axle + up * 0.6 -- BodyKit: the gold tube's top and the top clamp
	local need = MotoMesh.FORK_X + MotoMesh.FORK_R + 0.04
	local w = MotoMesh.flankX(top.y, top.z)
	check(MotoMesh.inside("FF", top) and w >= need, "fork top (%.3f, %.3f, %.3f): fairing half-width %.3f, needs %.3f", top.x, top.y, top.z, w, need)
	local head = vector.create(0, top.y, top.z)
	check(MotoMesh.inside("FF", head), "steering head outside the fairing")
	check(w >= 0.16 + 0.04, "top clamp (0.16 half-width) not inside: fairing %.3f", w)
	local clamp = vector.create(MotoMesh.FORK_X, MotoMesh.GRIP.y, -0.48) -- BodyKit's clip-on clamp
	check(MotoMesh.inside("FF", clamp), "clip-on clamp outside the fairing")
	local mid = (clamp + MotoMesh.GRIP - vector.create(0.05, 0, 0)) / 2
	check(MotoMesh.inside("FF", mid), "clip-on tube's middle outside the fairing")
end

-- winglet gaps: the closest vertices of neighbouring elements (studs)
do
	local els = MotoMesh.wingSections()
	for i = 1, #els - 1 do
		local best = math.huge
		for _, a in els[i] do
			for _, b in els[i + 1] do
				best = math.min(best, vector.magnitude(a - b))
			end
		end
		check(best * K >= 0.05, "winglets %d and %d only %.3f studs apart", i, i + 1, best * K)
		print(string.format("winglet gap %d-%d: %.3f studs", i, i + 1, best * K))
	end
end

if failures > 0 then
	print(("%d FAILURES"):format(failures))
	error("test_moto_mesh failed")
end
print("moto mesh checks passed")
