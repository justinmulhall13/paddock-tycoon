--!strict
-- Procedural vehicle bodies. Every vehicle in Config/Vehicles is built here from parts, at the
-- exact wheelbase / track / tyre size of its VehicleSpecs entry, and published as the template
-- ReplicatedStorage.Assets.Vehicles.<asset> that VehicleService, GhostCars, the showroom and the
-- shop all clone. Original designs only: no text, logos or brand marks anywhere on a car.
--
-- Template contract (what VehicleService.findWheels / takeSeat / tint expect):
--   * nose towards -Z, tyres standing on y = 0, centreline on x = 0, WorldPivot = identity
--   * one Model per wheel named Wheel_FL/FR/RL/RR (bikes Wheel_F/R) whose PrimaryPart "Tyre" is a
--     cylinder sized (width, 2r, 2r) on the axle (local X); every other part in it spins along
--   * an Attachment "Seat" where the driver sits
--   * livery parts carry the attribute Paint = "Primary" | "Secondary" | "Accent"; spawners recolour
--     them with the team colours (Primary also takes the Gold Livery)
--
-- Bodies are built as faceted lofts between cross-section rings: each face is an exact triangle
-- made of WedgeParts with its outer face on the surface and its thickness extruded inwards, so
-- neighbouring faces only ever meet at edges (no coplanar overlaps, no z-fighting). Driven cars
-- leave the cockpit open (no halo, no closed canopy) because a seated Roblox avatar is wider and
-- taller than a real driver and would clip through them.
local VehicleSpecs = require("./VehicleSpecs")
local Vehicles = require("../Config/Vehicles")

local BodyKit = {}

local S = VehicleSpecs.METERS_PER_STUD
local SHELL = 0.08 -- loft face thickness

------------------------------------------------------------------------------------------------
-- styles

type Style = {
	color: Color3,
	material: Enum.Material,
	paint: string?,
	reflectance: number?,
	transparency: number?,
}

local function rgb(r: number, g: number, b: number): Color3
	return Color3.fromRGB(r, g, b)
end

BodyKit.DEFAULT_PRIMARY = rgb(236, 238, 242)
BodyKit.DEFAULT_SECONDARY = rgb(22, 24, 29)
BodyKit.DEFAULT_ACCENT = rgb(214, 172, 58)

local ST = {
	primary = { color = BodyKit.DEFAULT_PRIMARY, material = Enum.Material.SmoothPlastic, paint = "Primary", reflectance = 0.06 },
	secondary = { color = BodyKit.DEFAULT_SECONDARY, material = Enum.Material.SmoothPlastic, paint = "Secondary", reflectance = 0.04 },
	accent = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.Metal, paint = "Accent", reflectance = 0.12 },
	carbon = { color = rgb(30, 31, 35), material = Enum.Material.SmoothPlastic },
	matte = { color = rgb(14, 14, 16), material = Enum.Material.SmoothPlastic },
	tyre = { color = rgb(26, 26, 28), material = Enum.Material.Rubber },
	rim = { color = rgb(58, 60, 66), material = Enum.Material.Metal, reflectance = 0.1 },
	rimLight = { color = rgb(176, 180, 188), material = Enum.Material.Metal, reflectance = 0.15 },
	chrome = { color = rgb(196, 199, 205), material = Enum.Material.Metal, reflectance = 0.25 },
	steel = { color = rgb(120, 124, 132), material = Enum.Material.Metal },
	rust = { color = rgb(122, 62, 40), material = Enum.Material.CorrodedMetal },
	leather = { color = rgb(92, 58, 36), material = Enum.Material.Leather },
	glass = { color = rgb(26, 36, 46), material = Enum.Material.Glass, transparency = 0.45, reflectance = 0.2 },
	redLight = { color = rgb(255, 40, 40), material = Enum.Material.Neon },
	whiteLight = { color = rgb(235, 242, 255), material = Enum.Material.Neon },
	stripeRed = { color = rgb(214, 38, 44), material = Enum.Material.SmoothPlastic },
	stripeYellow = { color = rgb(240, 196, 40), material = Enum.Material.SmoothPlastic },
	stripeWhite = { color = rgb(235, 235, 235), material = Enum.Material.SmoothPlastic },
	wicker = { color = rgb(150, 112, 64), material = Enum.Material.WoodPlanks },
}

local function apply(p: BasePart, style: Style)
	p.Anchored = true
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Color = style.color
	p.Material = style.material
	p.Reflectance = style.reflectance or 0
	p.Transparency = style.transparency or 0
	if style.paint then
		p:SetAttribute("Paint", style.paint)
	end
end

local function box(parent: Instance, size: Vector3, cf: CFrame, style: Style, name: string?): Part
	local p = Instance.new("Part")
	p.Size = size
	p.CFrame = cf
	apply(p, style)
	p.Name = name or "Panel"
	p.Parent = parent
	return p
end

-- Cylinder along `axis` (world direction) centred at `pos`.
local function cyl(parent: Instance, length: number, diameter: number, pos: Vector3, axis: Vector3, style: Style, name: string?): Part
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(length, diameter, diameter)
	local x = axis.Unit
	local helper = if math.abs(x.Y) < 0.9 then Vector3.yAxis else Vector3.zAxis
	local z = x:Cross(helper).Unit
	local y = z:Cross(x).Unit
	p.CFrame = CFrame.fromMatrix(pos, x, y, z)
	apply(p, style)
	p.Name = name or "Tube"
	p.Parent = parent
	return p
end

local function ball(parent: Instance, diameter: number, pos: Vector3, style: Style)
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(diameter, diameter, diameter)
	p.CFrame = CFrame.new(pos)
	apply(p, style)
	p.Name = "Joint"
	p.Parent = parent
end

-- Round tube from a to b.
local function rod(parent: Instance, a: Vector3, b: Vector3, diameter: number, style: Style)
	local d = b - a
	if d.Magnitude < 1e-3 then
		return
	end
	cyl(parent, d.Magnitude, diameter, (a + b) / 2, d, style, "Rod")
end

-- Flat bar from a to b (`up` = the bar's thin side normal).
local function bar(parent: Instance, a: Vector3, b: Vector3, width: number, thick: number, up: Vector3, style: Style)
	local d = b - a
	if d.Magnitude < 1e-3 then
		return
	end
	local z = d.Unit
	local x = up:Cross(z)
	if x.Magnitude < 1e-4 then
		x = Vector3.xAxis
	end
	x = x.Unit
	local y = z:Cross(x).Unit
	local p = Instance.new("Part")
	p.Size = Vector3.new(width, thick, d.Magnitude)
	-- right-handed basis (x cross y = z): a mirrored matrix renders on the server but cannot be
	-- replicated, so clients scrambled each bike fender segment (play-test 2026-11-23)
	p.CFrame = CFrame.fromMatrix((a + b) / 2, x, y, z)
	apply(p, style)
	p.Name = "Bar"
	p.Parent = parent
end

local function wedgePart(parent: Instance, size: Vector3, cf: CFrame, style: Style)
	local w = Instance.new("WedgePart")
	w.Size = size
	w.CFrame = cf
	apply(w, style)
	w.Name = "Wedge"
	w.Parent = parent
end

-- Exact triangle a,b,c from two WedgeParts; the outer face lies on the triangle and the slab is
-- extruded `t` studs away from `inside` (towards the body interior).
local function tri(parent: Instance, a: Vector3, b: Vector3, c: Vector3, inside: Vector3, t: number, style: Style)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local n = ac:Cross(ab)
	if n.Magnitude < 1e-6 or bc.Magnitude < 1e-4 then
		return
	end
	local right = n.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local centroid = (a + b + c) / 3
	local out = if (centroid - inside):Dot(right) >= 0 then right else -right
	local shift = -out * (t / 2)
	local d1 = math.abs(ab:Dot(back))
	local d2 = math.abs(ac:Dot(back))
	if height > 1e-3 and d1 > 1e-3 then
		wedgePart(parent, Vector3.new(t, height, d1), CFrame.fromMatrix((a + b) / 2 + shift, right, up, back), style)
	end
	if height > 1e-3 and d2 > 1e-3 then
		wedgePart(parent, Vector3.new(t, height, d2), CFrame.fromMatrix((a + c) / 2 + shift, -right, up, -back), style)
	end
end

local function quad(parent: Instance, a: Vector3, b: Vector3, c: Vector3, d: Vector3, inside: Vector3, t: number, style: Style)
	tri(parent, a, b, c, inside, t, style)
	tri(parent, a, c, d, inside, t, style)
end

type Ring = { Vector3 }

local function centroid(r: Ring): Vector3
	local s = Vector3.zero
	for _, p in r do
		s += p
	end
	return s / #r
end

-- Six-point rounded-box cross-section at z, centred on x = cx (bottom, mid and top half-widths).
local function ring(z: number, cx: number, hwB: number, hwM: number, hwT: number, yB: number, yM: number, yT: number): Ring
	return {
		Vector3.new(cx - hwB, yB, z),
		Vector3.new(cx + hwB, yB, z),
		Vector3.new(cx + hwM, yM, z),
		Vector3.new(cx + hwT, yT, z),
		Vector3.new(cx - hwT, yT, z),
		Vector3.new(cx - hwM, yM, z),
	}
end

-- The cap closes a loft's end ring. Its front face sits CAP_LIFT proud of the ring plane, so the
-- loft's slab ends (which lie in that plane) are hidden behind it instead of sharing its plane, and
-- its slab reaches CAP_DEPTH behind the ring, so whatever ends at the ring plane inside the body is
-- buried in it. Along an edge whose loft face runs square to the ring, the cap's edge is pulled
-- CAP_INSET in from that face, inside the loft's slab: flush, the cap's edge face and the loft face
-- would share a plane over the cap's depth and flicker. Both gaps are more than 1/40 stud, the
-- plane step of tools/dev/zscan2.luau. No cap reaches the edge of any body's bounding box, so these
-- numbers do not move the footprint VehicleService sizes the chassis from.
local CAP_LIFT = 0.03
local CAP_DEPTH = 0.06
local CAP_INSET = 0.03
-- A loft face counts as square to the ring when the sine of its tilt from square is below this.
local CAP_SQUARE = 0.17 -- about 10 degrees

-- `toward` is the loft's ring next to `r`. Each loft quad A[i], A[j], B[j], B[i] is split along
-- A[i]-B[j], so the loft triangle on a first-ring edge ends at toward[j] and on a last-ring edge
-- at toward[i]; `last` says which.
local function cap(parent: Instance, r: Ring, toward: Ring, last: boolean, style: Style)
	local inside = centroid(toward)
	local c = centroid(r)
	local n = #r
	local normal = (r[2] - r[1]):Cross(r[3] - r[1])
	if normal.Magnitude < 1e-6 then
		normal = c - inside
	end
	normal = normal.Unit
	if normal:Dot(c - inside) < 0 then
		normal = -normal
	end
	-- per edge: the unit direction in the ring plane pointing into the cap, and how far it moves in
	local into: { Vector3 } = table.create(n)
	local inset: { number } = table.create(n)
	for i = 1, n do
		local j = (i % n) + 1
		local edge = r[j] - r[i]
		local m = normal:Cross(edge)
		if edge.Magnitude < 1e-4 or m.Magnitude < 1e-6 then
			into[i], inset[i] = Vector3.zero, 0
		else
			m = m.Unit
			into[i] = if m:Dot(c - r[i]) < 0 then -m else m
			local face = edge:Cross((if last then toward[i] else toward[j]) - r[i])
			inset[i] = if face.Magnitude > 1e-6 and math.abs(face.Unit:Dot(normal)) < CAP_SQUARE then CAP_INSET else 0
		end
	end
	-- each point moves so that it lies `inset` in from both of its edges
	local lift = normal * CAP_LIFT
	local pts: Ring = table.create(n)
	for i = 1, n do
		local h = ((i - 2) % n) + 1 -- the edge that ends at r[i]
		local a, b, ea, eb = into[h], into[i], inset[h], inset[i]
		local k = a:Dot(b)
		local shift = Vector3.zero
		if ea + eb > 0 then
			if a.Magnitude < 0.5 then
				shift = b * eb
			elseif b.Magnitude < 0.5 then
				shift = a * ea
			elseif 1 - k * k < 1e-3 then
				shift = a * math.max(ea, eb)
			else
				shift = a * ((ea - k * eb) / (1 - k * k)) + b * ((eb - k * ea) / (1 - k * k))
			end
			if shift.Magnitude > 3 * CAP_INSET then
				shift = shift.Unit * (3 * CAP_INSET)
			end
		end
		pts[i] = r[i] + shift + lift
	end
	for i = 1, n do
		tri(parent, c + lift, pts[i], pts[(i % n) + 1], inside, CAP_LIFT + CAP_DEPTH, style)
	end
end

-- Faceted solid through the rings (all with the same point count, in the same order). Caps close
-- the first / last ring when a style is given for them.
local function loft(parent: Instance, rings: { Ring }, style: Style, capFirst: Style?, capLast: Style?)
	local n = #rings[1]
	for k = 1, #rings - 1 do
		local A, B = rings[k], rings[k + 1]
		local inside = (centroid(A) + centroid(B)) / 2
		for i = 1, n do
			local j = (i % n) + 1
			quad(parent, A[i], A[j], B[j], B[i], inside, SHELL, style)
		end
	end
	if capFirst then
		cap(parent, rings[1], rings[2], false, capFirst)
	end
	if capLast then
		cap(parent, rings[#rings], rings[#rings - 1], true, capLast)
	end
end

local function mirrorRing(r: Ring): Ring
	local out = table.create(#r)
	for i = #r, 1, -1 do
		local p = r[i]
		table.insert(out, Vector3.new(-p.X, p.Y, p.Z))
	end
	return out
end

local function seat(parent: BasePart, cf: CFrame)
	local a = Instance.new("Attachment")
	a.Name = "Seat"
	a.CFrame = parent.CFrame:ToObjectSpace(cf)
	a.Parent = parent
end

------------------------------------------------------------------------------------------------
-- wheels

type WheelOpts = {
	rim: Style,
	stripe: Style?, -- sidewall compound band
	lugs: number?,
	rimScale: number?, -- rim diameter / tyre diameter
	fan: boolean?, -- Aero-Formula: the hidden ducted fan the wheel turns into in flight
}

-- The Aero-Formula's rotor (DESIGN "Aero-Formula transform"): when the wheel swings flat in flight,
-- VehicleFX hides the tyre, band, rim and lugs and shows these instead, so the tyre's outline
-- becomes an open duct with a hub and pitched blades inside it. They ride on the tyre's weld like
-- the rim, so they spin with it. Built invisible (Transparency 1, attribute Fan); the duct is 16
-- chord boxes whose outer faces sit on the tyre's radius, alternately 0.02 narrower so the
-- overlaps at their inner corners never share a face.
local FAN_SEGMENTS = 16
local FAN_BLADES = 5
local function fan(m: Model, pos: Vector3, r: number, w: number, rim: Style)
	local ri = r * 0.74
	local thick = r - ri
	local len = 2 * r * math.tan(math.pi / FAN_SEGMENTS)
	local parts: { BasePart } = {}
	for i = 1, FAN_SEGMENTS do
		local a = (i - 0.5) / FAN_SEGMENTS * math.pi * 2
		local radial = Vector3.new(0, math.sin(a), math.cos(a))
		local width = if i % 2 == 0 then w - 0.01 else w - 0.03
		local p = box(m, Vector3.new(width, thick, len), CFrame.fromMatrix(pos + radial * (r - thick / 2), Vector3.xAxis, radial), ST.tyre, "Duct")
		table.insert(parts, p)
	end
	local hubR = r * 0.2
	table.insert(parts, cyl(m, w * 0.7, 2 * hubR, pos, Vector3.xAxis, ST.accent, "FanHub"))
	local bladeLen = ri - 0.03 - hubR * 0.6
	for i = 1, FAN_BLADES do
		local a = i / FAN_BLADES * math.pi * 2
		local radial = Vector3.new(0, math.sin(a), math.cos(a))
		local c = pos + radial * (hubR * 0.6 + bladeLen / 2)
		local cf = CFrame.fromMatrix(c, Vector3.xAxis, radial) * CFrame.Angles(0, math.rad(28), 0)
		table.insert(parts, box(m, Vector3.new(0.06, bladeLen, r * 0.32), cf, rim, "Blade"))
	end
	for _, p in parts do
		p.Transparency = 1
		p.CastShadow = false
		p:SetAttribute("Fan", true)
	end
end

local function carWheel(parent: Instance, name: string, pos: Vector3, r: number, w: number, o: WheelOpts)
	local m = Instance.new("Model")
	m.Name = name
	local tyre = cyl(m, w, 2 * r, pos, Vector3.xAxis, ST.tyre, "Tyre")
	m.PrimaryPart = tyre
	local rimD = 2 * r * (o.rimScale or 0.64)
	local width = w
	if o.stripe then
		width += 0.2
		cyl(m, width, 2 * r * 0.8, pos, Vector3.xAxis, o.stripe, "Band")
	end
	width += 0.2
	cyl(m, width, rimD, pos, Vector3.xAxis, o.rim, "Rim")
	local lugs = o.lugs or 5
	width += 0.2
	for i = 1, lugs do
		local a = (i / lugs) * math.pi * 2
		local off = Vector3.new(0, math.sin(a), math.cos(a)) * (rimD * 0.3)
		cyl(m, width, math.max(0.12, rimD * 0.14), pos + off, Vector3.xAxis, ST.matte, "Lug")
	end
	if o.fan then
		fan(m, pos, r, w, ST.chrome)
	end
	m.Parent = parent
end

-- Bike wheel: a tyre and a rim made of short overlapping segments (round tubes for the tyre and a
-- thin rim, alternating-width boxes for a deep carbon rim so no two side faces share a plane),
-- spokes, and an invisible "Tyre" disc that gives VehicleService the wheel's size.
local function bikeWheel(parent: Instance, name: string, pos: Vector3, r: number, w: number, rimDepth: number, rimStyle: Style, spokes: number)
	local m = Instance.new("Model")
	m.Name = name
	local tyre = cyl(m, w, 2 * r, pos, Vector3.xAxis, ST.tyre, "Tyre")
	tyre.Transparency = 1
	m.PrimaryPart = tyre
	local SEG = 20
	local function at(R: number, a: number): Vector3
		return pos + Vector3.new(0, math.sin(a) * R, math.cos(a) * R)
	end
	local tyreD = math.max(w, 0.18)
	local tyreR = r - tyreD / 2
	local rimR = tyreR - tyreD / 2 - rimDepth / 2 + 0.02
	for i = 1, SEG do
		local a0, a1 = (i - 1) / SEG * math.pi * 2, i / SEG * math.pi * 2
		local p0, p1 = at(tyreR, a0), at(tyreR, a1)
		local dir = (p1 - p0).Unit
		cyl(m, (p1 - p0).Magnitude + tyreD * 0.5, tyreD, (p0 + p1) / 2, dir, ST.tyre, "TyreSeg")
		local q0, q1 = at(rimR, a0), at(rimR, a1)
		if rimDepth > 0.15 then
			local mid = (q0 + q1) / 2
			local radial = (mid - pos).Unit
			local seg = Instance.new("Part")
			seg.Size = Vector3.new(if i % 2 == 0 then 0.12 else 0.1, rimDepth, (q1 - q0).Magnitude + 0.04)
			seg.CFrame = CFrame.fromMatrix(mid, Vector3.xAxis, radial, -(q1 - q0).Unit)
			apply(seg, rimStyle)
			seg.Name = "RimSeg"
			seg.Parent = m
		else
			cyl(m, (q1 - q0).Magnitude + 0.05, math.max(0.08, rimDepth), (q0 + q1) / 2, (q1 - q0).Unit, rimStyle, "RimSeg")
		end
	end
	cyl(m, w + 0.3, 0.22, pos, Vector3.xAxis, ST.steel, "Hub")
	local inner = rimR - rimDepth / 2 + 0.02
	for i = 1, spokes do
		local a = (i / spokes) * math.pi * 2
		local side = if i % 2 == 0 then 0.1 else -0.1
		rod(m, pos + Vector3.new(side, 0, 0), at(inner, a), 0.035, ST.chrome)
	end
	m.Parent = parent
end

------------------------------------------------------------------------------------------------
-- formula cars (F3 .. GP-1 Champion, the Aero-Formula)

type Dims = {
	wb: number,
	tf: number,
	tr: number,
	rf: number,
	rr: number,
	ww: number,
}

local function dimsOf(id: string): Dims
	local s = VehicleSpecs.get(id)
	return {
		wb = s.wheelbase / S,
		tf = s.trackFront / S,
		tr = s.trackRear / S,
		rf = s.wheelRadiusFront / S,
		rr = s.wheelRadiusRear / S,
		ww = s.wheelWidth / S,
	}
end

type FormulaOpts = {
	tier: number, -- 2 F3, 3 F2, 4 GP-1, 5 Evo, 6 Champion (the F4 is the 1960s classic below)
	compound: Style,
	-- F3 and F2 read as different cars at a glance (owner, 2026-11-23: "they look too similar"):
	--   F3  high nose with a dark nose cone, small rounded sidepods, one-flap front wing, a single
	--       low rear wing on dark endplates, no shark fin
	--   F2  low drooping nose, three-flap front wing, tall dark (Secondary) sidepods with Accent
	--       lips, Accent shark fin and endplates, beam wing and an Accent top flap
	look: string?,
	accentWings: boolean?, -- endplates / fins in the Accent colour
	goldRims: boolean?,
	rotors: boolean?, -- Aero-Formula: each wheel carries the hidden ducted fan it becomes in flight
}

local function formula(model: Model, d: Dims, o: FormulaOpts)
	local zF, zR = -d.wb / 2, d.wb / 2
	local tier = o.tier
	local hwFront = d.tf / 2
	local hwRear = d.tr / 2
	local inF = hwFront - d.ww / 2 -- inner face of the front tyres
	local inR = hwRear - d.ww / 2

	-- floor and plank
	local floor = box(model, Vector3.new(math.min(3.4, 2 * inR - 0.3), 0.14, (zR - 1.2) - (zF + 1.3)), CFrame.new(0, 0.25, ((zR - 1.2) + (zF + 1.3)) / 2), ST.carbon, "Floor")
	box(model, Vector3.new(0.9, 0.06, (zR - 1.6) - (zF + 2.0)), CFrame.new(0, 0.15, ((zR - 1.6) + (zF + 2.0)) / 2), ST.matte, "Plank")

	-- nose and survival cell (closed top ahead of the cockpit)
	local tip = zF - 2.7
	local look = o.look
	local droop = if look == "F2" then 0.2 else 0 -- the F2's nose tip sits lower
	local noseRings = {
		ring(tip, 0, 0.16, 0.2, 0.13, 0.6 - droop, 0.71 - droop, 0.8 - droop),
		ring(zF - 1.15, 0, 0.4, 0.48, 0.34, 0.5 - droop * 0.6, 0.82 - droop * 0.6, 1.06 - droop * 0.5),
		ring(zF + 0.9, 0, 0.78, 0.88, 0.64, 0.34, 0.95, 1.38),
		ring(-0.8, 0, 0.98, 1.06, 0.86, 0.34, 0.95, 1.46),
	}
	if look == "F3" then
		-- dark nose cone, then the painted survival cell
		loft(model, { noseRings[1], noseRings[2] }, ST.secondary, ST.secondary, nil)
		loft(model, { noseRings[2], noseRings[3], noseRings[4] }, ST.primary, nil, ST.primary)
	else
		loft(model, noseRings, ST.primary, ST.secondary, ST.primary)
	end
	-- cockpit walls (open cockpit from -0.8 to 2.0)
	local wallL: Ring = {
		Vector3.new(-0.98, 0.34, 0),
		Vector3.new(-0.68, 0.34, 0),
		Vector3.new(-0.62, 1.46, 0),
		Vector3.new(-0.86, 1.46, 0),
		Vector3.new(-1.06, 0.95, 0),
	}
	local function shifted(r: Ring, z: number): Ring
		local out = table.create(#r)
		for _, p in r do
			table.insert(out, Vector3.new(p.X, p.Y, z))
		end
		return out
	end
	loft(model, { shifted(wallL, -0.8), shifted(wallL, 2.0) }, ST.primary, nil, nil)
	local wallR = mirrorRing(wallL)
	loft(model, { shifted(wallR, -0.8), shifted(wallR, 2.0) }, ST.primary, nil, nil)
	box(model, Vector3.new(1.3, 0.24, 2.75), CFrame.new(0, 0.48, 0.6), ST.matte, "CockpitFloor")
	-- cockpit rim pads (dark) and the headrest behind the driver
	box(model, Vector3.new(0.3, 0.12, 2.7), CFrame.new(-0.74, 1.52, 0.6), ST.matte, "Pad")
	box(model, Vector3.new(0.3, 0.12, 2.7), CFrame.new(0.74, 1.52, 0.6), ST.matte, "Pad")
	box(model, Vector3.new(1.18, 0.5, 0.3), CFrame.new(0, 1.42, 1.83), ST.matte, "Headrest")

	-- engine cover and airbox
	local airTop = if tier <= 1 then 2.0 else 2.25
	local engine = {
		ring(2.0, 0, 0.98, 1.02, 0.34, 0.34, 1.3, airTop),
		ring(3.5, 0, 0.86, 0.8, 0.22, 0.34, 1.06, airTop - 0.5),
		ring(zR - 0.4, 0, 0.55, 0.5, 0.16, 0.34, 0.8, 1.15),
		ring(zR + 0.95, 0, 0.32, 0.3, 0.12, 0.42, 0.6, 0.8),
	}
	loft(model, engine, ST.primary, ST.primary, ST.carbon)
	-- airbox intake (in front of the airbox face, never on its plane)
	box(model, Vector3.new(0.44, 0.38, 0.12), CFrame.new(0, airTop - 0.36, 1.9), ST.matte, "Intake")
	if tier >= 3 then
		-- shark fin: thin wedge rising out of the airbox, tall at the front
		local z0, z1 = 2.1, zR + 0.8
		local h = airTop + 0.05 - 1.2
		wedgePart(model, Vector3.new(0.06, h, z1 - z0), CFrame.new(0, 1.2 + h / 2, (z0 + z1) / 2) * CFrame.Angles(0, math.pi, 0), if o.accentWings or look == "F2" then ST.accent else ST.secondary)
	end
	-- rear light
	box(model, Vector3.new(0.34, 0.16, 0.1), CFrame.new(0, 0.6, zR + 1.0), ST.redLight, "RainLight")

	-- sidepods
	local podScale = if look == "F3" then 0.84 elseif look == "F2" then 1 elseif tier <= 3 then 0.94 else 1
	local podStyle = if look == "F2" then ST.secondary else ST.primary
	local podTop = if look == "F2" then 0.1 else 0 -- the F2's sidepods stand taller
	-- the F2's dark pods sit a little higher off the floor: at 0.36 the inside of their bottom slab
	-- shares a plane with the engine cover's (invisible while both were Primary)
	local podBottom = if look == "F2" then 0.42 else 0.36
	local function pod(side: number)
		local function at(z: number, cx: number, hwB: number, hwM: number, hwT: number, yM: number, yT: number): Ring
			return ring(z, side * cx, hwB * podScale, hwM * podScale, hwT * podScale, podBottom, yM, yT + podTop)
		end
		local rings = {
			at(-1.0, 1.5, 0.52, 0.56, 0.42, 0.86, 1.26),
			at(1.0, 1.5, 0.54, 0.56, 0.44, 0.84, 1.2),
			at(3.1, 1.28, 0.42, 0.42, 0.3, 0.7, 0.98),
			at(zR - 0.9, 0.96, 0.2, 0.2, 0.12, 0.5, 0.62),
		}
		if side < 0 then
			for i, r in rings do
				rings[i] = mirrorRing(mirrorRing(r)) -- same order; points already mirrored by cx sign
			end
		end
		loft(model, rings, podStyle, ST.matte, podStyle)
		-- intake lip
		box(model, Vector3.new(1.0 * podScale, 0.1, 0.14), CFrame.new(side * 1.5, 1.32 + podTop, -1.06), if look == "F2" then ST.accent else ST.secondary, "PodLip")
		-- mirror on a stalk
		local mount = Vector3.new(side * 1.06, 1.3, -0.6)
		local mirror = Vector3.new(side * 1.5, 1.66, -0.75)
		rod(model, mount, mirror, 0.07, ST.carbon)
		box(model, Vector3.new(0.4, 0.22, 0.1), CFrame.new(mirror + Vector3.new(0, 0.06, 0)), ST.secondary, "Mirror")
		if tier >= 5 then
			-- bargeboard fins ahead of the sidepod
			for k = 0, 2 do
				box(model, Vector3.new(0.05, 0.42 - k * 0.08, 0.7), CFrame.new(side * (1.15 + k * 0.22), 0.55, -1.75 + k * 0.25), if o.accentWings then ST.accent else ST.carbon, "Fin")
			end
		end
	end
	pod(1)
	pod(-1)

	-- diffuser
	wedgePart(model, Vector3.new(math.min(3.2, 2 * inR - 0.3), 0.62, 2.2), CFrame.new(0, 0.49, zR + 0.1), ST.carbon)

	-- front wing
	local span = 2 * (hwFront + d.ww / 2) - 0.08
	local wz = tip + 0.2
	box(model, Vector3.new(span - 0.2, 0.1, 1.05), CFrame.new(0, 0.36, wz), ST.secondary, "FrontWing")
	local flaps = if look == "F3" then 1 elseif look == "F2" then 3 elseif tier <= 4 then 2 else 3
	for k = 1, flaps do
		local f = box(model, Vector3.new(span - 0.4 - k * 0.3, 0.07, 0.48), CFrame.new(0, 0.42 + k * 0.17, wz + 0.25 + k * 0.28) * CFrame.Angles(math.rad(14 + k * 9), 0, 0), if k == flaps then ST.primary else ST.secondary, "Flap")
		f.Name = "Flap" .. k
	end
	for _, side in { -1, 1 } do
		box(model, Vector3.new(0.08, 0.72, 1.5), CFrame.new(side * (span / 2 - 0.04), 0.6, wz + 0.18), if o.accentWings or look == "F2" then ST.accent else ST.primary, "Endplate")
	end
	-- nose pylons
	for _, side in { -1, 1 } do
		box(model, Vector3.new(0.06, 0.24, 0.6), CFrame.new(side * 0.12, 0.53, tip + 0.45), ST.carbon, "Pylon")
	end

	-- rear wing
	local ex = inR - 0.18
	local rz = zR + 1.6
	local wingW = 2 * ex - 0.05
	if look == "F3" then
		-- one low, deep plane on dark square endplates
		for _, side in { -1, 1 } do
			box(model, Vector3.new(0.1, 1.2, 1.5), CFrame.new(side * ex, 1.65, rz), ST.secondary, "RearEndplate")
		end
		box(model, Vector3.new(wingW, 0.14, 1.1), CFrame.new(0, 1.95, rz) * CFrame.Angles(math.rad(-10), 0, 0), ST.primary, "RearWing")
	else
		for _, side in { -1, 1 } do
			box(model, Vector3.new(0.1, 1.6, 1.8), CFrame.new(side * ex, 1.85, rz), if o.accentWings or look == "F2" then ST.accent else ST.primary, "RearEndplate")
		end
		box(model, Vector3.new(wingW, 0.12, 0.86), CFrame.new(0, 2.2, rz + 0.05), ST.secondary, "RearWing")
		box(model, Vector3.new(wingW, 0.08, 0.5), CFrame.new(0, 2.5, rz - 0.18) * CFrame.Angles(math.rad(-24), 0, 0), if look == "F2" then ST.accent else ST.primary, "RearFlap")
	end
	if tier >= 3 then
		box(model, Vector3.new(wingW, 0.07, 0.42), CFrame.new(0, 1.22, rz + 0.25), ST.secondary, "BeamWing")
	end
	box(model, Vector3.new(0.12, 1.6, 0.34), CFrame.new(0, 1.35, rz - 0.35), ST.carbon, "Pylon")

	-- suspension (static; the wheels steer and travel inside it)
	-- each arm runs from inside the bodywork (x, y) to the upright just inside the rim
	local function wishbone(s: number, hubX: number, z: number, arms: { { number } })
		for _, a in arms do
			local h = Vector3.new(s * hubX, a[3], z)
			rod(model, Vector3.new(s * a[1], a[2], z - 0.55), h, 0.08, ST.carbon)
			rod(model, Vector3.new(s * a[1], a[2], z + 0.55), h, 0.08, ST.carbon)
		end
	end
	for _, s in { -1, 1 } do
		wishbone(s, inF - 0.2, zF, { { 0.4, 1.02, d.rf + 0.22 }, { 0.45, 0.6, d.rf - 0.3 } })
		wishbone(s, inR - 0.2, zR, { { 0.35, 0.85, d.rr + 0.2 }, { 0.35, 0.5, d.rr - 0.32 } })
	end

	-- wheels
	local rim = if o.goldRims then ST.accent else ST.rim
	local wo: WheelOpts = { rim = rim, stripe = o.compound, fan = o.rotors }
	carWheel(model, "Wheel_FL", Vector3.new(-hwFront, d.rf, zF), d.rf, d.ww, wo)
	carWheel(model, "Wheel_FR", Vector3.new(hwFront, d.rf, zF), d.rf, d.ww, wo)
	carWheel(model, "Wheel_RL", Vector3.new(-hwRear, d.rr, zR), d.rr, d.ww, wo)
	carWheel(model, "Wheel_RR", Vector3.new(hwRear, d.rr, zR), d.rr, d.ww, wo)

	seat(floor, CFrame.new(0, 0.62, 1.05))
end

------------------------------------------------------------------------------------------------
-- Heritage '76: cigar tub, full-width front wing, exposed engine and a high rear wing

local function heritage(model: Model, d: Dims)
	local zF, zR = -d.wb / 2, d.wb / 2
	local hwFront, hwRear = d.tf / 2, d.tr / 2
	local inF, inR = hwFront - d.ww / 2, hwRear - d.ww / 2

	local floor = box(model, Vector3.new(2.0, 0.14, d.wb - 1.6), CFrame.new(0, 0.3, 0.2), ST.carbon, "Floor")
	local tip = zF - 2.1
	loft(model, {
		ring(tip, 0, 0.3, 0.36, 0.24, 0.42, 0.62, 0.78),
		ring(zF + 0.4, 0, 0.62, 0.7, 0.52, 0.38, 0.85, 1.22),
		ring(-0.9, 0, 0.95, 1.02, 0.84, 0.38, 0.95, 1.45),
	}, ST.primary, ST.secondary, ST.primary)
	-- cockpit walls
	local wallL: Ring = {
		Vector3.new(-0.95, 0.38, 0),
		Vector3.new(-0.68, 0.38, 0),
		Vector3.new(-0.62, 1.45, 0),
		Vector3.new(-0.84, 1.45, 0),
		Vector3.new(-1.02, 0.95, 0),
	}
	local function shifted(r: Ring, z: number): Ring
		local out = table.create(#r)
		for _, p in r do
			table.insert(out, Vector3.new(p.X, p.Y, z))
		end
		return out
	end
	loft(model, { shifted(wallL, -0.9), shifted(wallL, 1.7) }, ST.primary, nil, ST.primary)
	loft(model, { shifted(mirrorRing(wallL), -0.9), shifted(mirrorRing(wallL), 1.7) }, ST.primary, nil, ST.primary)
	box(model, Vector3.new(1.3, 0.24, 2.6), CFrame.new(0, 0.5, 0.4), ST.matte, "CockpitFloor")
	-- low wraparound screen
	box(model, Vector3.new(1.9, 0.42, 0.06), CFrame.new(0, 1.66, -0.95) * CFrame.Angles(math.rad(-28), 0, 0), ST.glass, "Screen")

	-- wedge radiator pods beside the cockpit
	for _, s in { -1, 1 } do
		local rings = {
			ring(-1.2, s * 1.45, 0.45, 0.48, 0.36, 0.4, 0.72, 0.98),
			ring(1.9, s * 1.45, 0.47, 0.5, 0.4, 0.4, 0.78, 1.12),
		}
		loft(model, rings, ST.primary, ST.matte, ST.secondary)
	end
	-- tall airbox behind the driver
	loft(model, {
		ring(1.7, 0, 0.6, 0.62, 0.3, 0.4, 1.4, 2.7),
		ring(3.1, 0, 0.5, 0.42, 0.18, 0.4, 1.1, 1.6),
	}, ST.primary, ST.primary, ST.primary)
	box(model, Vector3.new(0.5, 0.42, 0.12), CFrame.new(0, 2.38, 1.62), ST.matte, "Intake")
	-- exposed engine: block, cam covers, exhaust trumpets
	box(model, Vector3.new(1.3, 0.62, 2.1), CFrame.new(0, 0.86, zR - 0.6), ST.steel, "Engine")
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.3, 0.2, 1.9), CFrame.new(s * 0.42, 1.27, zR - 0.6), ST.chrome, "CamCover")
		for k = 0, 2 do
			local a = Vector3.new(s * 0.6, 0.9, zR - 1.2 + k * 0.5)
			local b = Vector3.new(s * 0.95, 1.05, zR + 0.9 + k * 0.1)
			rod(model, a, b, 0.14, ST.chrome)
		end
	end
	box(model, Vector3.new(0.9, 0.5, 0.9), CFrame.new(0, 0.62, zR + 0.75), ST.carbon, "Gearbox")
	box(model, Vector3.new(0.3, 0.16, 0.1), CFrame.new(0, 0.62, zR + 1.25), ST.redLight, "RainLight")

	-- full-width front wing with endplates
	local span = 2 * (hwFront + d.ww / 2) - 0.1
	box(model, Vector3.new(span - 0.2, 0.12, 1.2), CFrame.new(0, 0.42, tip + 0.5) * CFrame.Angles(math.rad(6), 0, 0), ST.primary, "FrontWing")
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.08, 0.5, 1.3), CFrame.new(s * (span / 2 - 0.04), 0.52, tip + 0.5), ST.secondary, "Endplate")
	end
	-- high rear wing on a central pylon
	local rz = zR + 1.45
	local ww = math.min(2 * inR + 0.6, 4.6)
	box(model, Vector3.new(ww, 0.12, 1.1), CFrame.new(0, 2.85, rz) * CFrame.Angles(math.rad(-8), 0, 0), ST.primary, "RearWing")
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.08, 0.9, 1.4), CFrame.new(s * (ww / 2 + 0.04), 2.75, rz), ST.secondary, "RearEndplate")
	end
	box(model, Vector3.new(0.14, 1.9, 0.4), CFrame.new(0, 1.85, rz - 0.15), ST.carbon, "Pylon")
	-- roll hoop
	rod(model, Vector3.new(-0.42, 1.4, 1.55), Vector3.new(-0.3, 2.35, 1.6), 0.1, ST.chrome)
	rod(model, Vector3.new(0.42, 1.4, 1.55), Vector3.new(0.3, 2.35, 1.6), 0.1, ST.chrome)

	-- suspension
	for _, s in { -1, 1 } do
		for _, y in { d.rf + 0.25, d.rf - 0.3 } do
			rod(model, Vector3.new(s * 0.5, y, zF - 0.5), Vector3.new(s * (inF - 0.2), y, zF), 0.09, ST.steel)
			rod(model, Vector3.new(s * 0.5, y, zF + 0.5), Vector3.new(s * (inF - 0.2), y, zF), 0.09, ST.steel)
		end
		for _, y in { d.rr + 0.25, d.rr - 0.3 } do
			rod(model, Vector3.new(s * 0.45, y, zR - 0.6), Vector3.new(s * (inR - 0.2), y, zR), 0.09, ST.steel)
			rod(model, Vector3.new(s * 0.45, y, zR + 0.5), Vector3.new(s * (inR - 0.2), y, zR), 0.09, ST.steel)
		end
	end
	local opts: WheelOpts = { rim = ST.rimLight, stripe = ST.stripeWhite, lugs = 6, rimScale = 0.7 }
	carWheel(model, "Wheel_FL", Vector3.new(-hwFront, d.rf, zF), d.rf, d.ww, opts)
	carWheel(model, "Wheel_FR", Vector3.new(hwFront, d.rf, zF), d.rf, d.ww, opts)
	carWheel(model, "Wheel_RL", Vector3.new(-hwRear, d.rr, zR), d.rr, d.ww, opts)
	carWheel(model, "Wheel_RR", Vector3.new(hwRear, d.rr, zR), d.rr, d.ww, opts)
	seat(floor, CFrame.new(0, 0.66, 0.8))
end

------------------------------------------------------------------------------------------------
-- The Classic (ladder id F4): an original 1960s-style single-seater (owner, 2026-11-23). A
-- cigar-shaped tube body with a round radiator mouth, an open cockpit with the driver sitting up in
-- the wind behind a small wraparound screen, a chrome roll hoop and head fairing, exhausts and
-- intake stacks on the rear deck, exposed wishbones, no wings, and tall skinny tyres on wire wheels.

-- Wire wheel: a skinny ribbed tyre (two tube tori side by side), a chrome drum rim of chord boxes
-- (alternately 0.02 narrower so neighbours never share a side face), laced spokes crossing from
-- both hub flanges, and a knock-off spinner on the outer face. The invisible "Tyre" cylinder keeps
-- the wheel's physical radius and width for VehicleService. `out` is +1 for a right-hand wheel.
local function wireWheel(parent: Instance, name: string, pos: Vector3, r: number, w: number, out: number)
	local m = Instance.new("Model")
	m.Name = name
	local tyre = cyl(m, w, 2 * r, pos, Vector3.xAxis, ST.tyre, "Tyre")
	tyre.Transparency = 1
	m.PrimaryPart = tyre
	local SEG = 16
	local tubeD = 0.34 -- tyre section height
	local half = 0.1 -- tube centres either side of the tread centre (tyre ~0.54 wide, a shallow centre groove)
	local tubeR = r - tubeD / 2
	local function at(R: number, a: number, x: number): Vector3
		return pos + Vector3.new(x, math.sin(a) * R, math.cos(a) * R)
	end
	local rimR = r - tubeD + 0.02 -- the rim's outer face, tucked just under the tyre
	local rimT = 0.08
	for i = 1, SEG do
		local a0, a1 = (i - 1) / SEG * math.pi * 2, i / SEG * math.pi * 2
		for _, x in { -half, half } do
			local p0, p1 = at(tubeR, a0, x), at(tubeR, a1, x)
			cyl(m, (p1 - p0).Magnitude + tubeD * 0.5, tubeD, (p0 + p1) / 2, (p1 - p0).Unit, ST.tyre, "TyreSeg")
		end
		local q0, q1 = at(rimR - rimT / 2, a0, 0), at(rimR - rimT / 2, a1, 0)
		local mid = (q0 + q1) / 2
		local radial = (mid - pos).Unit
		local seg = Instance.new("Part")
		seg.Size = Vector3.new(if i % 2 == 0 then 0.5 else 0.48, rimT, (q1 - q0).Magnitude + 0.04)
		seg.CFrame = CFrame.fromMatrix(mid, Vector3.xAxis, radial, -(q1 - q0).Unit)
		apply(seg, ST.chrome)
		seg.Name = "RimSeg"
		seg.Parent = m
	end
	-- hub barrel, spokes laced from both flanges to the far side of the rim, knock-off spinner
	cyl(m, 0.56, 0.26, pos, Vector3.xAxis, ST.chrome, "Hub")
	local inner = rimR - rimT + 0.02
	local SPOKES = 24
	for i = 1, SPOKES do
		local a = (i + 0.5) / SPOKES * math.pi * 2
		local side = if i % 2 == 0 then 1 else -1
		local hubP = pos + Vector3.new(side * 0.22, math.sin(a + 0.3) * 0.11, math.cos(a + 0.3) * 0.11)
		rod(m, hubP, at(inner, a, -side * 0.12), 0.035, ST.chrome)
	end
	local sp = pos + Vector3.new(out * 0.36, 0, 0)
	cyl(m, 0.16, 0.3, sp, Vector3.xAxis, ST.chrome, "Spinner")
	box(m, Vector3.new(0.08, 0.62, 0.1), CFrame.new(sp + Vector3.new(out * 0.02, 0, 0)), ST.chrome, "SpinnerEar")
	box(m, Vector3.new(0.06, 0.1, 0.62), CFrame.new(sp + Vector3.new(out * 0.03, 0, 0)), ST.chrome, "SpinnerEar")
	m.Parent = parent
end

-- Twelve-point oval cross-section at z (centre height cy, half-width rx, half-height ry). Point k
-- sits at angle 30k degrees from the bottom, turning towards +X: point 1 is the keel, 4 the right
-- side, 7 the top, 10 the left side.
local function oval(z: number, cy: number, rx: number, ry: number): Ring
	local r = table.create(12)
	for k = 0, 11 do
		local a = math.rad(k * 30)
		table.insert(r, Vector3.new(rx * math.sin(a), cy - ry * math.cos(a), z))
	end
	return r
end

local function classic(model: Model, d: Dims)
	local zF, zR = -d.wb / 2, d.wb / 2
	local hwFront, hwRear = d.tf / 2, d.tr / 2
	local TYRE_W = 0.54 -- the skinny tyre's visible width (the physics width is d.ww)

	-- the cigar: nose band (Secondary) and round radiator mouth, painted body to the cockpit
	local cock = { cy = 1.02, rx = 1.05, ry = 0.7 } -- the body's widest section, through the cockpit
	local z0, z1 = -1.3, 1.2 -- open cockpit
	local nose = {
		oval(zF - 1.6, 0.86, 0.36, 0.3),
		oval(zF - 0.85, 0.88, 0.6, 0.46),
	}
	local front = {
		nose[2],
		oval(zF + 0.35, 0.92, 0.82, 0.58),
		oval(-2.4, 0.98, 0.98, 0.67),
		oval(z0, cock.cy, cock.rx, cock.ry),
	}
	loft(model, nose, ST.secondary, ST.matte, nil)
	loft(model, front, ST.primary, nil, ST.matte)
	-- cockpit tub: the oval's lower part with the top cut away, its walls 0.14 thick
	local function tubRing(z: number): Ring
		local outer, inner = {}, {}
		for _, k in { 8, 9, 10, 11, 0, 1, 2, 3, 4 } do
			local a = math.rad(k * 30)
			table.insert(outer, Vector3.new(cock.rx * math.sin(a), cock.cy - cock.ry * math.cos(a), z))
			table.insert(inner, 1, Vector3.new((cock.rx - 0.14) * math.sin(a), cock.cy - (cock.ry - 0.14) * math.cos(a), z))
		end
		for _, p in inner do
			table.insert(outer, p)
		end
		return outer
	end
	loft(model, { tubRing(z0), tubRing(z1) }, ST.primary, nil, nil)
	local floor = box(model, Vector3.new(0.9, 0.12, z1 - z0 - 0.1), CFrame.new(0, 0.5, (z0 + z1) / 2), ST.matte, "CockpitFloor")
	-- rear body to a small tail
	loft(model, {
		oval(z1, cock.cy, cock.rx, cock.ry),
		oval(2.4, 1.0, 1.0, 0.67),
		oval(3.8, 0.94, 0.84, 0.56),
		oval(zR + 0.6, 0.84, 0.56, 0.42),
		oval(zR + 1.8, 0.74, 0.28, 0.22),
	}, ST.primary, ST.matte, ST.matte)
	-- head fairing behind the driver, its front face a dark headrest pad
	loft(model, {
		ring(z1 + 0.05, 0, 0.34, 0.36, 0.24, 1.3, 1.85, 2.06),
		ring(3.6, 0, 0.18, 0.2, 0.1, 1.2, 1.52, 1.6),
	}, ST.primary, ST.matte, ST.primary)

	-- small wraparound windscreen on the scuttle, chrome-framed on top
	-- three panes on an arc around a point over the seat, each leaning back, their feet sunk in the
	-- scuttle; a chrome rod runs along each top edge
	local wsY = cock.cy + cock.ry - 0.08
	local arcC = Vector3.new(0, wsY, z0 + 0.55)
	local arcR = 0.95
	for _, deg in { -36, 0, 36 } do
		local a = math.rad(deg)
		local foot = arcC + Vector3.new(math.sin(a) * arcR, -math.abs(math.sin(a)) * 0.22, -math.cos(a) * arcR)
		local face = CFrame.lookAt(foot, Vector3.new(arcC.X, foot.Y, arcC.Z)) * CFrame.Angles(math.rad(-22), 0, 0)
		local pane = box(model, Vector3.new(0.6, 0.46, 0.05), face * CFrame.new(0, 0.2, 0), ST.glass, "Screen")
		local top = pane.CFrame * CFrame.new(0, 0.24, 0)
		rod(model, top:PointToWorldSpace(Vector3.new(-0.31, 0, 0)), top:PointToWorldSpace(Vector3.new(0.31, 0, 0)), 0.045, ST.chrome)
	end
	-- round mirrors on short stalks
	for _, s in { -1, 1 } do
		local base = Vector3.new(s * 0.8, cock.cy + 0.45, z0 - 0.55)
		local head = Vector3.new(s * 1.1, cock.cy + 0.78, z0 - 0.6)
		rod(model, base, head, 0.05, ST.chrome)
		cyl(model, 0.06, 0.24, head + Vector3.new(0, 0, 0.03), Vector3.zAxis, ST.chrome, "Mirror")
	end

	-- chrome roll hoop over the head fairing
	local hz = z1 + 0.2
	local hl, hr = Vector3.new(-0.3, 2.35, hz + 0.05), Vector3.new(0.3, 2.35, hz + 0.05)
	rod(model, Vector3.new(-0.34, 1.45, hz), hl, 0.09, ST.chrome)
	rod(model, Vector3.new(0.34, 1.45, hz), hr, 0.09, ST.chrome)
	rod(model, hl, hr, 0.09, ST.chrome)
	ball(model, 0.1, hl, ST.chrome)
	ball(model, 0.1, hr, ST.chrome)

	-- intake stacks through the rear deck and swept exhausts either side of the tail
	for _, s in { -1, 1 } do
		for _, z in { 2.7, 3.2 } do
			cyl(model, 0.5, 0.18, Vector3.new(s * 0.5, 1.52, z), Vector3.yAxis, ST.chrome, "Stack")
		end
		for k = 0, 1 do
			local a = Vector3.new(s * 0.75, 0.72 + k * 0.16, 2.6 + k * 0.4)
			local b = Vector3.new(s * (0.98 + k * 0.1), 0.8 + k * 0.16, 3.6 + k * 0.2)
			local c = Vector3.new(s * (0.7 + k * 0.12), 1.0 + k * 0.16, zR + 1.5 - k * 0.25)
			rod(model, a, b, 0.12, ST.chrome)
			rod(model, b, c, 0.12, ST.chrome)
			ball(model, 0.12, b, ST.chrome)
			cyl(model, 0.22, 0.18, c + (c - b).Unit * 0.08, c - b, ST.chrome, "Trumpet")
		end
	end

	-- exposed wishbones and coil-over dampers (static; the wheels steer and travel inside them)
	local function corner(s: number, hubX: number, hubY: number, z: number, bodyX: number)
		local up = Vector3.new(s * hubX, hubY + 0.3, z)
		local lo = Vector3.new(s * hubX, hubY - 0.3, z)
		for _, dz in { -0.5, 0.5 } do
			rod(model, Vector3.new(s * bodyX, 1.18, z + dz), up, 0.07, ST.steel)
			rod(model, Vector3.new(s * bodyX, 0.62, z + dz), lo, 0.07, ST.steel)
		end
		local top = Vector3.new(s * (bodyX - 0.05), 1.4, z + 0.15)
		local bot = Vector3.new(s * (hubX - 0.25), hubY - 0.22, z + 0.05)
		rod(model, top, bot, 0.16, ST.chrome)
	end
	for _, s in { -1, 1 } do
		corner(s, hwFront - TYRE_W / 2 - 0.3, d.rf, zF, 0.6)
		corner(s, hwRear - TYRE_W / 2 - 0.3, d.rr, zR, 0.6)
	end

	wireWheel(model, "Wheel_FL", Vector3.new(-hwFront, d.rf, zF), d.rf, d.ww, -1)
	wireWheel(model, "Wheel_FR", Vector3.new(hwFront, d.rf, zF), d.rf, d.ww, 1)
	wireWheel(model, "Wheel_RL", Vector3.new(-hwRear, d.rr, zR), d.rr, d.ww, -1)
	wireWheel(model, "Wheel_RR", Vector3.new(hwRear, d.rr, zR), d.rr, d.ww, 1)
	seat(floor, CFrame.new(0, 0.62, 0.25))
end

------------------------------------------------------------------------------------------------
-- Apex Hypercar: open-top sports prototype (barchetta). A centre tub carries the cockpit, low
-- sidepods fill the space between the axles and arched fenders cover the top of every wheel.

-- Annular sector around an axle along X: radii r0..r1, x half-width `half`, angles a0..a1 (0 =
-- towards -Z, pi = towards +Z, over the top). The inner face is left open: the tyre fills it.
local function arcBand(parent: Instance, c: Vector3, r0: number, r1: number, half: number, a0: number, a1: number, segs: number, style: Style)
	local function at(r: number, a: number, x: number): Vector3
		return c + Vector3.new(x, math.sin(a) * r, -math.cos(a) * r)
	end
	local t = math.min(0.08, (r1 - r0) * 0.5)
	for i = 1, segs do
		local u0 = a0 + (a1 - a0) * (i - 1) / segs
		local u1 = a0 + (a1 - a0) * i / segs
		local mid = (at(r0, u0, 0) + at(r1, u1, 0)) / 2
		quad(parent, at(r1, u0, half), at(r1, u1, half), at(r1, u1, -half), at(r1, u0, -half), mid, t, style)
		quad(parent, at(r0, u0, half), at(r0, u1, half), at(r1, u1, half), at(r1, u0, half), mid, t, style)
		quad(parent, at(r0, u0, -half), at(r0, u1, -half), at(r1, u1, -half), at(r1, u0, -half), mid, t, style)
	end
	for _, a in { a0, a1 } do
		local mid = (at(r0, (a0 + a1) / 2, 0) + at(r1, (a0 + a1) / 2, 0)) / 2
		quad(parent, at(r0, a, half), at(r1, a, half), at(r1, a, -half), at(r0, a, -half), mid, t, style)
	end
end

local function hypercar(model: Model, d: Dims)
	local zF, zR = -d.wb / 2, d.wb / 2
	local r = d.rf
	local hw = d.tf / 2
	local outer = hw + d.ww / 2
	-- centre tub between the wheels, clear of the narrower (rear) track's rims and lugs
	local bodyHw = math.min(hw, d.tr / 2) - d.ww / 2 - 0.42
	local W = outer - 0.05 -- full-width body ahead of / behind the wheels
	local fFront, fBack = zF - r - 0.42, zF + r + 0.42 -- front wheel well
	local rFront, rBack = zR - d.rr - 0.42, zR + d.rr + 0.42
	local nose, tail = fFront - 1.15, rBack + 1.25
	local floor = box(model, Vector3.new(2 * bodyHw, 0.14, tail - nose - 0.6), CFrame.new(0, 0.25, (tail + nose) / 2), ST.carbon, "Floor")

	-- nose ahead of the front wheels (full width), with a dark splitter lip
	loft(model, {
		ring(nose, 0, W - 0.35, W - 0.25, W - 0.9, 0.34, 0.62, 0.84),
		ring(fFront + 0.05, 0, W, W, W - 0.55, 0.34, 0.95, 1.42),
	}, ST.primary, ST.primary, ST.matte)
	box(model, Vector3.new(2 * W - 0.4, 0.1, 1.6), CFrame.new(0, 0.24, nose + 0.55), ST.carbon, "Splitter")
	-- tail behind the rear wheels (full width)
	loft(model, {
		ring(rBack - 0.05, 0, W, W, W - 0.45, 0.42, 1.1, 1.62),
		ring(tail, 0, W - 0.15, W - 0.1, W - 0.55, 0.5, 1.05, 1.5),
	}, ST.primary, ST.matte, ST.matte)
	box(model, Vector3.new(2 * W - 1.0, 0.1, 0.1), CFrame.new(0, 1.32, tail + 0.05), ST.redLight, "TailLight")
	wedgePart(model, Vector3.new(2 * W - 1.2, 0.7, 1.6), CFrame.new(0, 0.71, tail - 0.4), ST.carbon)

	-- centre tub: between the front wheels, cockpit, rear deck between the rear wheels
	local tubFront = fFront + 0.05
	loft(model, {
		ring(tubFront, 0, bodyHw, bodyHw, bodyHw - 0.5, 0.34, 0.95, 1.42),
		ring(fBack, 0, bodyHw, bodyHw, bodyHw - 0.4, 0.34, 1.1, 1.75),
		ring(-1.7, 0, bodyHw, bodyHw, bodyHw - 0.35, 0.34, 1.15, 1.9),
	}, ST.primary, nil, ST.primary)
	local wall: Ring = {
		Vector3.new(-bodyHw, 0.34, 0),
		Vector3.new(-1.25, 0.34, 0),
		Vector3.new(-1.2, 1.9, 0),
		Vector3.new(-(bodyHw - 0.35), 1.9, 0),
		Vector3.new(-bodyHw, 1.15, 0),
	}
	local function shifted(rr: Ring, z: number): Ring
		local out = table.create(#rr)
		for _, p in rr do
			table.insert(out, Vector3.new(p.X, p.Y, z))
		end
		return out
	end
	loft(model, { shifted(wall, -1.7), shifted(wall, 1.9) }, ST.primary, nil, nil)
	loft(model, { shifted(mirrorRing(wall), -1.7), shifted(mirrorRing(wall), 1.9) }, ST.primary, nil, nil)
	box(model, Vector3.new(2.4, 0.26, 3.5), CFrame.new(0, 0.49, 0.1), ST.matte, "CockpitFloor")
	loft(model, {
		ring(1.9, 0, bodyHw, bodyHw, bodyHw - 0.35, 0.34, 1.15, 1.9),
		ring(rFront, 0, bodyHw, bodyHw, bodyHw - 0.4, 0.34, 1.12, 1.82),
		ring(rBack - 0.05, 0, bodyHw, bodyHw, bodyHw - 0.45, 0.42, 1.1, 1.62),
	}, ST.primary, ST.primary, nil)
	-- headrest fairings behind the seats
	for _, s in { -1, 1 } do
		loft(model, {
			ring(1.95, s * 0.62, 0.42, 0.45, 0.3, 1.8, 2.3, 2.62),
			ring(4.6, s * 0.62, 0.32, 0.35, 0.18, 1.7, 1.88, 2.0),
		}, ST.primary, ST.matte, ST.primary)
	end
	-- windscreen
	box(model, Vector3.new(2.6, 0.62, 0.06), CFrame.new(0, 2.12, -1.86) * CFrame.Angles(math.rad(-38), 0, 0), ST.glass, "Screen")
	box(model, Vector3.new(2.7, 0.08, 0.14), CFrame.new(0, 2.38, -1.66) * CFrame.Angles(math.rad(-38), 0, 0), ST.matte, "ScreenFrame")

	-- sidepods between the axles, wheel line to tub
	for _, s in { -1, 1 } do
		local cx = s * (bodyHw + W) / 2
		local hwp = (W - bodyHw) / 2 + 0.15
		loft(model, {
			ring(fBack - 0.05, cx, hwp, hwp, hwp * 0.8, 0.34, 1.0, 1.5),
			ring(0.0, cx, hwp, hwp, hwp * 0.75, 0.34, 0.95, 1.35),
			ring(rFront + 0.05, cx, hwp, hwp, hwp * 0.8, 0.34, 1.0, 1.48),
		}, ST.primary, ST.matte, ST.matte)
		box(model, Vector3.new(0.08, 0.5, 1.6), CFrame.new(cx + s * (hwp + 0.03), 0.92, -0.8), ST.matte, "SideIntake")
		box(model, Vector3.new(W - bodyHw - 0.2, 0.1, d.wb - 2 * r - 1.2), CFrame.new(cx, 0.22, 0), ST.secondary, "Sill")
	end

	-- fenders over every wheel
	for _, wz in { zF, zR } do
		local rr = if wz == zF then r else d.rr
		for _, s in { -1, 1 } do
			arcBand(model, Vector3.new(s * hw, rr, wz), rr + 0.14, rr + 0.42, d.ww / 2 + 0.2, 0, math.pi, 8, ST.primary)
		end
	end
	-- headlights on the nose, mirrors, roll hoop, fin, rear wing
	local slope = math.atan((1.42 - 0.84) / (fFront + 0.05 - nose))
	for _, s in { -1, 1 } do
		local z = nose + 0.65
		local y = 0.84 + (z - nose) * math.tan(slope) + 0.04
		box(model, Vector3.new(1.0, 0.06, 0.34), CFrame.new(s * (W - 1.2), y, z) * CFrame.Angles(-slope, 0, 0), ST.whiteLight, "Headlight")
		local m = Vector3.new(s * (bodyHw + 0.25), 2.05, -1.4)
		rod(model, Vector3.new(s * (bodyHw - 0.2), 1.85, -1.3), m, 0.08, ST.carbon)
		box(model, Vector3.new(0.45, 0.26, 0.12), CFrame.new(m + Vector3.new(0, 0.08, 0)), ST.secondary, "Mirror")
	end
	rod(model, Vector3.new(-0.62, 2.6, 2.0), Vector3.new(0.62, 2.6, 2.0), 0.12, ST.matte)
	local finZ0, finZ1 = 4.4, tail - 0.4
	wedgePart(model, Vector3.new(0.07, 1.0, finZ1 - finZ0), CFrame.new(0, 1.95 + 0.5, (finZ0 + finZ1) / 2) * CFrame.Angles(0, math.pi, 0), ST.secondary)
	local wingW = 2 * W - 0.5
	local rz = tail - 0.55
	box(model, Vector3.new(wingW, 0.12, 0.95), CFrame.new(0, 2.95, rz), ST.secondary, "RearWing")
	box(model, Vector3.new(wingW, 0.08, 0.42), CFrame.new(0, 3.18, rz + 0.36) * CFrame.Angles(math.rad(-26), 0, 0), ST.primary, "RearFlap")
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.1, 1.2, 1.5), CFrame.new(s * (wingW / 2 + 0.05), 2.75, rz + 0.1), ST.primary, "RearEndplate")
		box(model, Vector3.new(0.1, 1.4, 0.4), CFrame.new(s * 1.1, 2.2, rz - 0.15), ST.carbon, "Pylon")
	end

	local opts: WheelOpts = { rim = ST.rimLight, lugs = 5, rimScale = 0.72 }
	carWheel(model, "Wheel_FL", Vector3.new(-hw, r, zF), r, d.ww, opts)
	carWheel(model, "Wheel_FR", Vector3.new(hw, r, zF), r, d.ww, opts)
	carWheel(model, "Wheel_RL", Vector3.new(-d.tr / 2, d.rr, zR), d.rr, d.ww, opts)
	carWheel(model, "Wheel_RR", Vector3.new(d.tr / 2, d.rr, zR), d.rr, d.ww, opts)
	seat(floor, CFrame.new(-0.55, 0.72, 0.4))
end

------------------------------------------------------------------------------------------------
-- karts

local function kart(model: Model, d: Dims, racing: boolean)
	local zF, zR = -d.wb / 2, d.wb / 2
	local hwF, hwR = d.tf / 2, d.tr / 2
	local inF = hwF - d.ww / 2
	local frameY = 0.3
	local floor = box(model, Vector3.new(1.1, 0.06, d.wb + 0.6), CFrame.new(0, 0.2, 0.1), ST.carbon, "Floor")
	-- tubular frame
	local tube = if racing then ST.chrome else ST.steel
	for _, s in { -1, 1 } do
		rod(model, Vector3.new(s * 0.45, frameY, zF - 0.5), Vector3.new(s * 0.65, frameY, zR + 0.15), 0.14, tube)
		rod(model, Vector3.new(s * 0.45, frameY, zF - 0.5), Vector3.new(s * (inF - 0.08), frameY + 0.12, zF), 0.12, tube)
		ball(model, 0.16, Vector3.new(s * 0.45, frameY, zF - 0.5), tube)
	end
	rod(model, Vector3.new(-0.45, frameY, zF - 0.5), Vector3.new(0.45, frameY, zF - 0.5), 0.12, tube)
	rod(model, Vector3.new(-0.62, frameY, 0.4), Vector3.new(0.62, frameY, 0.4), 0.12, tube)
	-- rear axle (static tube; the wheels spin over its ends)
	rod(model, Vector3.new(-(hwR - 0.15), d.rr, zR), Vector3.new(hwR - 0.15, d.rr, zR), 0.16, ST.steel)
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.14, 0.5, 0.3), CFrame.new(s * 0.68, (frameY + d.rr) / 2 + 0.05, zR), tube, "Bearing")
	end
	-- front stub axles and kingpins
	for _, s in { -1, 1 } do
		rod(model, Vector3.new(s * (inF - 0.45), d.rf, zF), Vector3.new(s * (inF - 0.04), d.rf, zF), 0.1, ST.steel)
		rod(model, Vector3.new(s * (inF - 0.45), d.rf - 0.18, zF), Vector3.new(s * (inF - 0.45), d.rf + 0.2, zF), 0.12, tube)
	end

	-- bodywork
	if racing then
		-- low front spoiler with a raised centre
		loft(model, {
			ring(zF - 1.05, 0, 0.9, 1.0, 0.8, 0.18, 0.3, 0.42),
			ring(zF - 0.55, 0, 1.3, 1.35, 1.1, 0.18, 0.34, 0.5),
		}, ST.primary, ST.primary, ST.primary)
		-- nassau panel ahead of the feet
		box(model, Vector3.new(0.95, 0.68, 0.1), CFrame.new(0, 0.72, zF + 0.05) * CFrame.Angles(math.rad(-18), 0, 0), ST.primary, "Nassau")
		box(model, Vector3.new(0.8, 0.1, 0.5), CFrame.new(0, 1.04, zF + 0.25) * CFrame.Angles(math.rad(-18), 0, 0), ST.secondary, "NassauTop")
	else
		-- rental: chunky surround bumper and a big nose cone
		loft(model, {
			ring(zF - 1.0, 0, 1.1, 1.2, 0.9, 0.16, 0.36, 0.55),
			ring(zF - 0.45, 0, 1.25, 1.3, 1.0, 0.16, 0.42, 0.72),
			ring(zF + 0.15, 0, 0.6, 0.62, 0.45, 0.2, 0.52, 0.9),
		}, ST.primary, ST.matte, ST.primary)
	end
	-- side pods between the wheels
	local podLen = (zR - d.rr - 0.15) - (zF + d.rf + 0.15)
	local podZ = ((zR - d.rr - 0.15) + (zF + d.rf + 0.15)) / 2
	for _, s in { -1, 1 } do
		local cx = s * (0.7 + (hwR - 0.7) * 0.5)
		local hw = (hwR - 0.7) * 0.5
		loft(model, {
			ring(podZ - podLen / 2, cx, hw * 0.7, hw * 0.8, hw * 0.6, 0.16, 0.3, 0.42),
			ring(podZ - podLen / 4, cx, hw, hw, hw * 0.85, 0.16, 0.34, if racing then 0.5 else 0.58),
			ring(podZ + podLen / 2, cx, hw, hw, hw * 0.85, 0.16, 0.34, if racing then 0.5 else 0.58),
		}, ST.primary, ST.primary, ST.secondary)
	end
	-- rear bumper
	if racing then
		rod(model, Vector3.new(-(hwR - 0.2), 0.42, zR + d.rr + 0.3), Vector3.new(hwR - 0.2, 0.42, zR + d.rr + 0.3), 0.14, ST.secondary)
		for _, s in { -1, 1 } do
			rod(model, Vector3.new(s * 0.6, 0.32, zR + 0.2), Vector3.new(s * 0.9, 0.42, zR + d.rr + 0.3), 0.1, tube)
		end
	else
		loft(model, {
			ring(zR + d.rr + 0.1, 0, hwR + 0.1, hwR + 0.15, hwR, 0.16, 0.4, 0.62),
			ring(zR + d.rr + 0.6, 0, hwR, hwR + 0.05, hwR - 0.1, 0.16, 0.36, 0.55),
		}, ST.secondary, ST.secondary, ST.secondary)
	end
	-- seat, steering, engine
	box(model, Vector3.new(1.0, 0.14, 0.95), CFrame.new(0, 0.42, 0.55), ST.matte, "SeatBase")
	box(model, Vector3.new(1.0, 1.0, 0.14), CFrame.new(0, 0.95, 1.05) * CFrame.Angles(math.rad(-14), 0, 0), ST.matte, "SeatBack")
	rod(model, Vector3.new(0, 0.32, zF + 0.1), Vector3.new(0, 1.12, -0.55), 0.08, ST.steel)
	local wheelAt = Vector3.new(0, 1.16, -0.5)
	local sw = cyl(model, 0.08, 0.78, wheelAt, Vector3.new(0, 0.55, 1), ST.matte, "SteeringWheel")
	sw.Name = "SteeringWheel"
	box(model, Vector3.new(0.5, 0.55, 0.62), CFrame.new(0.85, 0.66, zR - 0.55), ST.steel, "Engine")
	box(model, Vector3.new(0.52, 0.08, 0.5), CFrame.new(0.85, 0.98, zR - 0.55), ST.chrome, "EngineFins")
	rod(model, Vector3.new(0.85, 0.7, zR - 0.2), Vector3.new(0.95, 0.75, zR + 0.55), 0.12, ST.chrome)
	box(model, Vector3.new(0.34, 0.34, 0.2), CFrame.new(-0.85, 0.62, zR - 0.6), ST.matte, "AirBox")

	local opts: WheelOpts = { rim = if racing then ST.accent else ST.rimLight, lugs = 3, rimScale = 0.62 }
	carWheel(model, "Wheel_FL", Vector3.new(-hwF, d.rf, zF), d.rf, d.ww, opts)
	carWheel(model, "Wheel_FR", Vector3.new(hwF, d.rf, zF), d.rf, d.ww, opts)
	carWheel(model, "Wheel_RL", Vector3.new(-hwR, d.rr, zR), d.rr, d.ww, opts)
	carWheel(model, "Wheel_RR", Vector3.new(hwR, d.rr, zR), d.rr, d.ww, opts)
	seat(floor, CFrame.new(0, 0.72, 0.45))
end

------------------------------------------------------------------------------------------------
-- bikes

-- Bikes are drawn around a seated Roblox avatar rather than a real frame: a standard R15 leg
-- (hip to ankle ~1.85 studs) has to reach the bottom pedal from the saddle, so the saddle top sits
-- ~2.1 studs up, the cranks are short and low, the pedals sit wide (blocky feet are a stud
-- across) and the grips are as wide as the shoulders. The rider pose itself is procedural
-- (Shared/Vehicle/RiderRig), reading these template points:
--   * Anchor attachments RiderSaddle (saddle top), RiderBarL / RiderBarR (grip centres) and
--     RiderCrank (crank axle); Seat sits 0.2 under the saddle top (the seat part's top face)
--   * Model "Crank" (PrimaryPart CrankAxle: axle, chainring, arms) turns about the axle (+X);
--     parts PedalL / PedalR stay level and follow the arm ends (VehicleService gives each a
--     Motor6D, VehicleFX drives them)
--   * attributes CrankRadius, CrankRest (right arm angle as modelled; arm direction is
--     (0, cos a, -sin a)), PedalHalf (pedal centre to centreline), PedalTop (pedal top above
--     its centre), plus BarPoint / PedalPoint for the ghost-rider figure
local function bike(model: Model, d: Dims, road: boolean)
	local zF, zR = -d.wb / 2, d.wb / 2
	local r = d.rf
	local frame = if road then ST.primary else ST.rust
	local fork = if road then ST.secondary else ST.chrome
	local tubeD = if road then 0.15 else 0.13
	local hubF = Vector3.new(0, r, zF)
	local hubR = Vector3.new(0, d.rr, zR)
	local bb = Vector3.new(0, 0.82, -0.05) -- crank axle
	local st = Vector3.new(0, if road then 1.8 else 1.72, if road then 0.36 else 0.33) -- seat cluster
	local saddleTop = Vector3.new(0, 2.12, if road then 0.47 else 0.48)
	-- head tube, kept clear of the front tyre (its bottom is > r + 0.15 from the hub)
	local htTop = Vector3.new(0, if road then 2.55 else 2.62, zF + (if road then 0.4 else 0.46))
	local htBot = Vector3.new(0, 2.2, zF + 0.27)
	-- seat tube and post on one line from the axle through the cluster; the post ends inside
	-- the saddle
	local stDir = (st - bb).Unit
	local clamp = st + stDir * ((saddleTop.Y - (if road then 0.06 else 0.1) - st.Y) / stDir.Y)

	-- frame
	rod(model, bb, st, tubeD, frame)
	rod(model, htBot, bb, tubeD * 1.15, frame)
	rod(model, htBot, htTop, tubeD * 1.3, if road then ST.secondary else ST.rust)
	if road then
		rod(model, htTop + Vector3.new(0, -0.06, 0.02), st, tubeD, frame) -- compact sloping top tube
	else
		-- step-through: a low tube from the head tube to the bottom of the seat tube, swung wide
		-- of the front tyre and its fender
		local mid = Vector3.new(0, 1.2, -0.25)
		local low = bb + stDir * 0.4
		rod(model, (htTop + htBot) / 2, mid, tubeD, frame)
		rod(model, mid, low, tubeD, frame)
		ball(model, tubeD * 1.1, mid, frame)
	end
	ball(model, tubeD * 1.2, st, frame)
	ball(model, tubeD * 1.3, bb, frame)
	for _, s in { -1, 1 } do
		-- rear triangle split around the tyre, fork legs either side of the front tyre
		local drop = hubR + Vector3.new(s * 0.2, 0, 0)
		rod(model, bb + Vector3.new(s * 0.1, 0, 0), drop, tubeD * 0.75, frame)
		rod(model, st + Vector3.new(s * 0.13, -0.06, 0.02), drop, tubeD * 0.7, frame)
		rod(model, htBot + Vector3.new(s * 0.14, 0, 0), hubF + Vector3.new(s * 0.2, 0, 0), tubeD * 0.85, fork)
	end
	rod(model, htBot + Vector3.new(-0.2, 0, 0), htBot + Vector3.new(0.2, 0, 0), 0.12, fork)

	-- seat post and saddle (its top face is the rider's seat)
	rod(model, st, clamp, 0.09, ST.chrome)
	if road then
		box(model, Vector3.new(0.3, 0.1, 0.78), CFrame.new(saddleTop - Vector3.new(0, 0.05, 0.04)), ST.matte, "Saddle")
	else
		box(model, Vector3.new(0.56, 0.16, 0.72), CFrame.new(saddleTop - Vector3.new(0, 0.08, 0)), ST.leather, "Saddle")
		-- a cracked corner taped over
		box(model, Vector3.new(0.2, 0.05, 0.22), CFrame.new(saddleTop + Vector3.new(0.15, 0.025, 0.2)), ST.steel, "Tape")
		for _, s in { -1, 1 } do
			cyl(model, 0.16, 0.1, saddleTop + Vector3.new(s * 0.17, -0.22, 0.22), Vector3.yAxis, ST.chrome, "Spring")
		end
	end

	-- stem and bars; grips sit shoulder-wide so a blocky avatar's arms run straight to them
	local gripL, gripR = Vector3.zero, Vector3.zero
	if road then
		local stemTop = htTop + Vector3.new(0, 0.12, -0.04)
		local barC = Vector3.new(0, stemTop.Y + 0.05, zF + 0.08)
		rod(model, htTop, stemTop, 0.1, ST.matte)
		rod(model, stemTop, barC, 0.09, ST.matte)
		rod(model, barC + Vector3.new(-0.7, 0, 0), barC + Vector3.new(0.7, 0, 0), 0.1, ST.matte)
		for _, s in { -1, 1 } do
			local a = barC + Vector3.new(s * 0.7, 0, 0)
			local b = a + Vector3.new(0, -0.22, -0.24)
			local c = b + Vector3.new(0, -0.24, 0.1)
			local e = c + Vector3.new(0, 0, 0.24)
			rod(model, a, b, 0.1, ST.matte)
			rod(model, b, c, 0.1, ST.matte)
			rod(model, c, e, 0.1, ST.matte)
			box(model, Vector3.new(0.12, 0.2, 0.16), CFrame.new(a + Vector3.new(0, 0.09, -0.09)), ST.secondary, "Hood")
		end
		gripL = barC + Vector3.new(-0.7, 0.1, -0.08)
		gripR = barC + Vector3.new(0.7, 0.1, -0.08)
	else
		local stemTop = htTop + Vector3.new(0, 0.38, -0.08)
		rod(model, htTop, stemTop, 0.1, ST.chrome)
		for _, s in { -1, 1 } do
			local a = stemTop + Vector3.new(s * 0.2, 0, 0)
			local b = stemTop + Vector3.new(s * 0.78, 0.05, 0.12)
			local g = b + Vector3.new(s * 0.18, 0, 0.04)
			rod(model, a, b, 0.1, ST.chrome)
			cyl(model, 0.36, 0.15, g, Vector3.xAxis, ST.leather, "Grip")
		end
		rod(model, stemTop + Vector3.new(-0.2, 0, 0), stemTop + Vector3.new(0.2, 0, 0), 0.1, ST.chrome)
		gripL = stemTop + Vector3.new(-0.96, 0.05, 0.16)
		gripR = stemTop + Vector3.new(0.96, 0.05, 0.16)
		-- wicker basket on a stay in front of the head tube, lamp on its front wall
		local basket = Vector3.new(0, 2.55, zF - 0.25)
		box(model, Vector3.new(0.95, 0.06, 0.75), CFrame.new(basket - Vector3.new(0, 0.28, 0)), ST.wicker, "BasketFloor")
		for _, s in { -1, 1 } do
			box(model, Vector3.new(0.06, 0.5, 0.75), CFrame.new(basket + Vector3.new(s * 0.5, 0, 0)), ST.wicker, "BasketSide")
			box(model, Vector3.new(1.06, 0.5, 0.06), CFrame.new(basket + Vector3.new(0, 0, s * 0.405)), ST.wicker, "BasketEnd")
		end
		rod(model, basket + Vector3.new(0, -0.3, 0.3), htTop + Vector3.new(0, -0.08, -0.03), 0.06, ST.steel)
		local lamp = basket + Vector3.new(0, -0.05, -0.435 - 0.08)
		box(model, Vector3.new(0.22, 0.2, 0.16), CFrame.new(lamp), ST.chrome, "Lamp")
		box(model, Vector3.new(0.16, 0.14, 0.04), CFrame.new(lamp + Vector3.new(0, 0, -0.1)), ST.whiteLight, "LampGlass")
		-- fenders: arcs over each wheel. The front one ducks under the fork crown and stops short
		-- of the step-through tube; the rear one is tyre-wide to pass between the seat stays.
		for _, hub in { hubF, hubR } do
			local R = r + 0.08
			local front = hub == hubF
			local segs = if front then 5 else 6
			local from, span = if front then 20 else 25, if front then 20 else 22
			local sign = if front then -1 else 1
			for k = 0, segs - 1 do
				local a0 = math.rad(from + k * span)
				local a1 = math.rad(from + (k + 1) * span)
				local p0 = hub + Vector3.new(0, math.sin(a0) * R, sign * math.cos(a0) * R)
				local p1 = hub + Vector3.new(0, math.sin(a1) * R, sign * math.cos(a1) * R)
				bar(model, p0, p1, if front then 0.3 else 0.18, 0.05, (p0 + p1) / 2 - hub, ST.primary)
			end
		end
	end

	-- drivetrain: the crank turns (its own model), pedals stay level, chain and cog are fixed
	local crankR = 0.42
	local rest = math.pi / 2 -- right arm forward, left arm back
	local ringX = 0.17
	local ringD = if road then 0.74 else 0.62
	local crank = Instance.new("Model")
	crank.Name = "Crank"
	local axle = cyl(crank, 0.56, 0.14, bb, Vector3.xAxis, ST.steel, "CrankAxle")
	crank.PrimaryPart = axle
	cyl(crank, 0.05, ringD, bb + Vector3.new(ringX, 0, 0), Vector3.xAxis, ST.chrome, "Chainring")
	for i = 1, 4 do
		local a = i / 4 * math.pi * 2
		cyl(crank, 0.03, 0.09, bb + Vector3.new(ringX + 0.035, math.sin(a) * ringD * 0.3, math.cos(a) * ringD * 0.3), Vector3.xAxis, ST.matte, "Bolt")
	end
	local pedalHalf = 0.56
	for _, s in { 1, -1 } do
		local a = if s == 1 then rest else rest + math.pi
		local dir = Vector3.new(0, math.cos(a), -math.sin(a))
		rod(crank, bb + Vector3.new(s * 0.28, 0, 0), bb + Vector3.new(s * 0.31, 0, 0) + dir * crankR, 0.09, ST.chrome)
		box(model, Vector3.new(0.42, 0.08, 0.24), CFrame.new(bb + Vector3.new(s * pedalHalf, 0, 0) + dir * crankR), ST.matte, if s == 1 then "PedalR" else "PedalL")
	end
	crank.Parent = model
	local ringR = ringD / 2
	-- the cog stack (cassette / freewheel) spans x 0.13 to 0.06 past the hub's end cap, so neither
	-- of its faces shares a plane with the hub (hub length = wheel width + 0.3, see bikeWheel)
	local cogIn, cogOut = 0.13, (d.ww + 0.3) / 2 + 0.06
	cyl(model, cogOut - cogIn, 0.3, hubR + Vector3.new((cogIn + cogOut) / 2, 0, 0), Vector3.xAxis, ST.steel, "Cog")
	-- chain runs: 0.03 thick across X, so their sides sit inside the chainring and the cog
	local chainX = Vector3.new(ringX, 0, 0)
	bar(model, bb + chainX + Vector3.new(0, ringR, 0), hubR + chainX + Vector3.new(0, 0.15, 0), 0.04, 0.03, Vector3.xAxis, ST.steel)
	bar(model, bb + chainX + Vector3.new(0, -ringR, 0), hubR + chainX + Vector3.new(0, -0.15, 0), 0.04, 0.03, Vector3.xAxis, ST.steel)
	-- tail light on the seat post, facing back (clear of the rear wheel)
	box(model, Vector3.new(0.12, 0.2, 0.08), CFrame.new(st + Vector3.new(0, 0.12, 0.11)), ST.redLight, "TailLight")

	bikeWheel(model, "Wheel_F", hubF, r, d.ww, if road then 0.2 else 0.08, if road then ST.rimLight else ST.chrome, if road then 16 else 24)
	bikeWheel(model, "Wheel_R", hubR, d.rr, d.ww, if road then 0.2 else 0.08, if road then ST.rimLight else ST.chrome, if road then 18 else 24)
	local anchor = box(model, Vector3.new(0.2, 0.2, 0.2), CFrame.new(bb), ST.matte, "Anchor")
	anchor.Transparency = 1
	seat(anchor, CFrame.new(saddleTop - Vector3.new(0, 0.2, 0)))
	local function point(name: string, p: Vector3)
		local a = Instance.new("Attachment")
		a.Name = name
		a.CFrame = anchor.CFrame:ToObjectSpace(CFrame.new(p))
		a.Parent = anchor
	end
	point("RiderSaddle", saddleTop)
	point("RiderBarL", gripL)
	point("RiderBarR", gripR)
	point("RiderCrank", bb)
	model:SetAttribute("CrankRadius", crankR)
	model:SetAttribute("CrankRest", rest)
	model:SetAttribute("PedalHalf", pedalHalf)
	model:SetAttribute("PedalTop", 0.04)
	model:SetAttribute("BarPoint", (gripL + gripR) / 2)
	model:SetAttribute("PedalPoint", bb)
end

-- A loft whose faces take a style each (ring point i to i+1 is face i), for glass in the canopy.
local function loftFaces(parent: Instance, rings: { Ring }, styles: { Style })
	local n = #rings[1]
	for k = 1, #rings - 1 do
		local A, B = rings[k], rings[k + 1]
		local inside = (centroid(A) + centroid(B)) / 2
		for i = 1, n do
			local j = (i % n) + 1
			quad(parent, A[i], A[j], B[j], B[i], inside, SHELL, styles[i])
		end
	end
end

------------------------------------------------------------------------------------------------
-- the Grand Prix Motorbike (an original factory prototype racer, owner 2026-12-01: "it needs to
-- look like a moto gp bike like super techy"): long, low and forward-leaning. A tall narrow nose
-- with a big ram-air mouth ringed in LED under a smoked bubble screen, boxed three-element wing
-- boxes either side of it, a deep full fairing whose raked front edge shows the radiator behind
-- the front tyre and whose back edge sweeps up and forward to the rider's knee, a carbon belly
-- pan, radiator gills, ground-effect side pods with a row of fins, a narrow tank hump the rider
-- tucks onto, a high pointed tail with a sensor fin and rain light, a carbon swingarm with its
-- aero cover, shark-fin chain guard and spoon, a titanium silencer exiting high under the tail,
-- gold upside-down forks with brake-cooling scoops, big carbon front discs and split-spoke
-- forged rims (an Accent rim line) on fat slicks. Livery: Primary over the fairing, a Secondary
-- swoosh along the flanks, Accent stripes and Neon Accent LED lines along the creases, carbon
-- (fixed) everywhere else, so it reads in every team colour. No number, logo or brand mark.
--
-- Laid out in metres from a real racing motorbike (VehicleSpecs: 2.05 long, 1.45 wheelbase) and
-- scaled by K studs per metre, the same scale VehicleSpecs builds its physics at, so the tyres sit
-- exactly where the mounts are. The body stays inside the box the tyres and the grips span (the
-- footprint VehicleService sizes the chassis from). Rider contract as the bikes' (see `bike`),
-- with footpegs for pedals: CrankRadius 0, so the feet stay put on the pegs (RiderCrank,
-- PedalHalf either side) and there is no "Crank" model or PedalL / PedalR. The seated avatar's
-- torso pitches down to the clip-ons (RiderRig solves the reach), the tuck.

local MS = {
	carbon = { color = rgb(34, 36, 41), material = Enum.Material.SmoothPlastic, reflectance = 0.12 },
	weave = { color = rgb(54, 56, 63), material = Enum.Material.SmoothPlastic, reflectance = 0.16 },
	dark = { color = rgb(16, 17, 20), material = Enum.Material.SmoothPlastic, reflectance = 0.04 },
	void = { color = rgb(9, 9, 11), material = Enum.Material.SmoothPlastic },
	led = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.Neon, paint = "Accent" },
	stripe = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.SmoothPlastic, paint = "Accent", reflectance = 0.06 },
	gold = { color = rgb(218, 166, 44), material = Enum.Material.Metal, reflectance = 0.22 },
	titanium = { color = rgb(138, 134, 146), material = Enum.Material.Metal, reflectance = 0.18 },
	heat = { color = rgb(86, 78, 122), material = Enum.Material.Metal, reflectance = 0.2 },
	alu = { color = rgb(172, 176, 184), material = Enum.Material.Metal, reflectance = 0.2 },
	disc = { color = rgb(52, 52, 56), material = Enum.Material.Metal, reflectance = 0.06 },
	spoke = { color = rgb(66, 68, 76), material = Enum.Material.Metal, reflectance = 0.1 },
	smoke = { color = rgb(24, 30, 38), material = Enum.Material.Glass, transparency = 0.4, reflectance = 0.25 },
}

-- Motorbike wheel: the slick ("Tyre", a plain cylinder) with discs stacked on it, each smaller and
-- 0.03 proud of the last on both faces (more than tools/dev/zscan2's 1/40 stud plane step): an
-- Accent rim line, the dark rim well and seven forged spokes splitting in two at the rim, then the
-- hub and the axle out to the fork legs, and big carbon brake discs (and the rear sprocket)
-- outside them, all spinning with it.
local WHEEL_STEP = 0.06
local function motoWheel(parent: Instance, name: string, pos: Vector3, r: number, w: number, K: number, front: boolean)
	local m = Instance.new("Model")
	m.Name = name
	local tyre = cyl(m, w, 2 * r, pos, Vector3.xAxis, ST.tyre, "Tyre")
	m.PrimaryPart = tyre
	local rimR = r - 0.085 * K -- 8.5 cm of rubber over the rim
	cyl(m, w + WHEEL_STEP, 2 * rimR, pos, Vector3.xAxis, MS.stripe, "Rim")
	cyl(m, w + 2 * WHEEL_STEP, 2 * (rimR - 0.018 * K), pos, Vector3.xAxis, MS.void, "RimWell")
	local function at(R: number, a: number): Vector3
		return pos + Vector3.new(0, math.sin(a) * R, math.cos(a) * R)
	end
	local through = w + 3 * WHEEL_STEP -- each spoke is one bar through the wheel, seen on both faces
	local tip = rimR - 0.012 * K
	for i = 1, 7 do
		local a = i / 7 * math.pi * 2
		local knee = at(tip * 0.58, a)
		bar(m, at(0.04 * K, a), knee, 0.026 * K, through, Vector3.xAxis, MS.spoke)
		for _, da in { -0.12, 0.12 } do
			bar(m, knee, at(tip, a + da), 0.015 * K, through, Vector3.xAxis, MS.spoke)
		end
	end
	cyl(m, w + 4 * WHEEL_STEP, 0.1 * K, pos, Vector3.xAxis, MS.titanium, "Hub")
	cyl(m, 2 * 0.15 * K + 0.03 * K, 0.028 * K, pos, Vector3.xAxis, MS.gold, "Axle")
	local discX = 0.118 * K
	local discD = (if front then 0.34 else 0.22) * K
	for _, s in (if front then { -1, 1 } else { -1 }) :: { number } do
		local c = pos + Vector3.new(s * discX, 0, 0)
		cyl(m, 0.012 * K, discD, c, Vector3.xAxis, MS.disc, "Disc")
		cyl(m, 0.012 * K + WHEEL_STEP, discD * 0.62, c, Vector3.xAxis, MS.titanium, "DiscBell")
	end
	if not front then
		cyl(m, 0.01 * K, 0.2 * K, pos + Vector3.new(discX, 0, 0), Vector3.xAxis, ST.steel, "Sprocket")
	end
	m.Parent = parent
	return m
end

local function moto(model: Model, d: Dims)
	local K = d.wb / 1.45 -- studs per metre
	local function M(x: number, y: number, z: number): Vector3
		return Vector3.new(x, y, z) * K
	end
	-- a section from its right-hand points { half-width, height[, z] } bottom to top, mirrored to
	-- the left (a point on the centreline, half-width 0, is not doubled). Face f runs from point f
	-- to f + 1: with n right-hand points off the centreline, faces 1..n-1 are the right flank, n
	-- the top, n+1..2n-1 the left flank and 2n the bottom.
	local function sec(z: number, pts: { { number } }): Ring
		local r: Ring = {}
		for _, p in pts do
			table.insert(r, M(p[1], p[2], p[3] or z))
		end
		for i = #pts, 1, -1 do
			local p = pts[i]
			if p[1] > 0 then
				table.insert(r, M(-p[1], p[2], p[3] or z))
			end
		end
		return r
	end
	-- loft with a style per triangle: styleOf(segment, face, triangle, side) where a left face is
	-- named by its right-hand twin (side -1) and split along the mirrored diagonal, so every
	-- graphic cut along a diagonal is symmetric; nil leaves the triangle out. Triangle 1 is the
	-- half on the face's upper edge (towards the next point), triangle 2 the half on its lower edge.
	local function loftT(rings: { Ring }, styleOf: (number, number, number, number) -> Style?)
		local n = #rings[1]
		for k = 1, #rings - 1 do
			local A, B = rings[k], rings[k + 1]
			local inside = (centroid(A) + centroid(B)) / 2
			for i = 1, n do
				local j = (i % n) + 1
				local mx = A[i].X + A[j].X
				local side = if mx > 1e-3 then 1 elseif mx < -1e-3 then -1 else 0
				local f = if side < 0 then n - i else i
				local s1, s2 = styleOf(k, f, 1, side), styleOf(k, f, 2, side)
				if side < 0 then
					if s1 then
						tri(model, A[i], B[i], A[j], inside, SHELL, s1)
					end
					if s2 then
						tri(model, A[j], B[j], B[i], inside, SHELL, s2)
					end
				else
					if s1 then
						tri(model, A[i], A[j], B[j], inside, SHELL, s1)
					end
					if s2 then
						tri(model, A[i], B[j], B[i], inside, SHELL, s2)
					end
				end
			end
		end
	end
	-- a line along a crease (ring point `idx` on the right and its mirror) from ring k0 to k1,
	-- standing just proud of the surface
	local function crease(rings: { Ring }, idx: number, k0: number, k1: number, style: Style, width: number)
		local n = #rings[1]
		for _, i in { idx, n + 1 - idx } do
			for k = k0, k1 - 1 do
				local a, b = rings[k][i], rings[k + 1][i]
				local c = (centroid(rings[k]) + centroid(rings[k + 1])) / 2
				local along = (b - a).Unit
				local out = (a + b) / 2 - c
				out = (out - along * out:Dot(along)).Unit
				bar(model, a + out * 0.014, b + out * 0.014, width * K, 0.03, out, style)
			end
		end
	end
	local zF, zR = -0.725, 0.725
	local rF, rR = d.rf / K, d.rr / K -- metres
	local hubF = M(0, rF, zF)
	local P, Sx, A, C, W, D, L = ST.primary, ST.secondary, MS.stripe, MS.carbon, MS.weave, MS.dark, MS.led

	-- the spine: nose, upper fairing and tank in one loft. Five points a side: the keel line, the
	-- chin, the widest crease, the shoulder and the top edge. The tip is the ram-air mouth.
	local spine = {
		sec(-0.985, { { 0.045, 0.645 }, { 0.07, 0.655 }, { 0.083, 0.712 }, { 0.064, 0.768 }, { 0.032, 0.78 } }),
		sec(-0.93, { { 0.07, 0.625 }, { 0.105, 0.64 }, { 0.128, 0.715 }, { 0.105, 0.8 }, { 0.05, 0.826 } }),
		sec(-0.82, { { 0.095, 0.61 }, { 0.15, 0.625 }, { 0.182, 0.72 }, { 0.15, 0.84 }, { 0.07, 0.87 } }),
		sec(-0.64, { { 0.115, 0.6 }, { 0.175, 0.62 }, { 0.215, 0.73 }, { 0.18, 0.87 }, { 0.085, 0.91 } }),
		sec(-0.46, { { 0.12, 0.62 }, { 0.175, 0.64 }, { 0.215, 0.745 }, { 0.18, 0.885 }, { 0.095, 0.94 } }),
		sec(-0.3, { { 0.11, 0.64 }, { 0.16, 0.66 }, { 0.19, 0.76 }, { 0.16, 0.9 }, { 0.1, 0.97 } }),
		sec(-0.13, { { 0.1, 0.66 }, { 0.14, 0.69 }, { 0.16, 0.775 }, { 0.135, 0.875 }, { 0.088, 0.93 } }),
		sec(0.03, { { 0.08, 0.68 }, { 0.11, 0.71 }, { 0.12, 0.77 }, { 0.1, 0.83 }, { 0.065, 0.85 } }),
	}
	-- livery: Primary with a Secondary chin under the mouth, carbon under the nose and on the tank's
	-- flanks (the rider's knees), dark under the screen. Behind the side fairing's front edge its
	-- top runs along the widest crease, so the spine's keel, chin and bottom there are buried in it
	-- and left out.
	loftT(spine, function(k: number, f: number): Style?
		if f == 5 then -- top
			return if k >= 2 and k <= 4 then D else C
		elseif f == 10 or f == 1 then
			return if k <= 4 then C else nil
		elseif f == 2 then -- chin
			return if k <= 4 then Sx else nil
		elseif f == 3 then
			return P
		elseif f == 4 then -- carbon knee pads on the tank's shoulders
			return if k >= 6 then C else P
		end
		return P
	end)
	cap(model, spine[1], spine[2], false, D)
	-- the ram-air mouth: an LED lip round it (not across the top, under the screen) and a splitter
	-- blade across its floor
	do
		local tip = spine[1]
		local n = #tip
		for i = 1, n do
			if i ~= 5 then
				local a, b = tip[i], tip[(i % n) + 1]
				bar(model, a + Vector3.new(0, 0, -0.035), b + Vector3.new(0, 0, -0.035), 0.012 * K, 0.03, Vector3.new(0, 0, -1), L)
			end
		end
	end
	box(model, M(0.1, 0.008, 0.05), CFrame.new(M(0, 0.71, -0.985)), C, "IntakeSplitter")
	-- LED lines along the widest crease (nose to the tank)
	crease(spine, 3, 1, 7, L, 0.011)

	-- wing-box outlets: three dark slots on each upper flank behind the wing boxes
	for _, s in { -1, 1 } do
		for i = 0, 2 do
			local z = -0.55 + i * 0.045
			box(model, M(0.012, 0.05, 0.016), CFrame.new(M(s * 0.197, 0.815, z)) * CFrame.Angles(0, 0, s * math.rad(-24)) * CFrame.Angles(math.rad(-20), 0, 0), D, "Outlet")
		end
	end

	-- the smoked bubble screen rising off the nose to the tank (its back open where the rider's
	-- helmet tucks in), a carbon frame along its edge and a dash (display, shift lights) under it
	local screen = {
		sec(-0.93, { { 0.052, 0.826 }, { 0.04, 0.84 }, { 0, 0.846 } }),
		sec(-0.8, { { 0.074, 0.876 }, { 0.064, 0.945 }, { 0, 0.965 } }),
		sec(-0.62, { { 0.087, 0.914 }, { 0.074, 1.008 }, { 0, 1.033 } }),
		sec(-0.46, { { 0.095, 0.942 }, { 0.078, 1.016 }, { 0, 1.036 } }),
	}
	loftT(screen, function(_k: number, f: number): Style?
		return if f == 5 then nil else MS.smoke
	end)
	for _, s in { -1, 1 } do
		for k = 1, #screen - 1 do
			local a, b = screen[k][1], screen[k + 1][1]
			a, b = Vector3.new(s * a.X, a.Y, a.Z), Vector3.new(s * b.X, b.Y, b.Z)
			bar(model, a, b, 0.014 * K, 0.03, Vector3.new(s, 1, 0), C)
		end
	end
	local dash = CFrame.new(M(0, 0.95, -0.5)) * CFrame.Angles(math.rad(35), 0, 0)
	box(model, M(0.11, 0.012, 0.06), dash, D, "Dash")
	for i = -2, 2 do
		box(model, M(0.012, 0.008, 0.01), dash * CFrame.new(M(i * 0.02, 0.008, -0.022)), L, "ShiftLight")
	end
	box(model, M(0.06, 0.012, 0.05), CFrame.new(M(0, 0.972, -0.3)) * CFrame.Angles(math.rad(8), 0, 0), W, "TankCap")
	-- onboard camera pod on the nose, ahead of the screen
	box(model, M(0.03, 0.022, 0.05), CFrame.new(M(0, 0.832, -0.955)) * CFrame.Angles(math.rad(-14), 0, 0), D, "CameraPod")

	-- wing boxes either side of the nose: a raked end plate and three cambered elements stacked
	-- and staggered back, each a steep leading half and a flatter flap, LED along the plate's edges
	for _, s in { -1, 1 } do
		local px = s * 0.285
		local fl, fu, ru, rl = M(px, 0.655, -0.81), M(px, 0.85, -0.765), M(px, 0.875, -0.585), M(px, 0.68, -0.63)
		quad(model, fl, fu, ru, rl, M(0, 0.76, -0.69), 0.012 * K, C)
		bar(model, fu, ru, 0.016 * K, 0.03, Vector3.new(0, 1, 0), L)
		bar(model, fl, fu, 0.012 * K, 0.03, Vector3.new(0, 0.25, -1), L)
		bar(model, rl, fl, 0.012 * K, 0.03, Vector3.new(0, -1, 0), C)
		for e, el in { { 0.69, -0.745, 18 }, { 0.75, -0.705, 14 }, { 0.81, -0.665, 10 } } do
			local y, z, aoa = el[1], el[2], math.rad(el[3])
			local span = 0.11 * K
			local cx = s * 0.228 * K
			local front = CFrame.new(Vector3.new(cx, y * K, (z - 0.035) * K)) * CFrame.Angles(-aoa, 0, 0)
			local back = CFrame.new(Vector3.new(cx, (y - 0.004) * K, (z + 0.035) * K)) * CFrame.Angles(-aoa * 0.35, 0, 0)
			box(model, Vector3.new(span, 0.012 * K, 0.075 * K), front, if e == 2 then P else C, "Wing")
			box(model, Vector3.new(span, 0.01 * K, 0.075 * K), back, if e == 2 then A else W, "WingFlap")
		end
	end

	-- the side fairing: radiator and engine cover down to the carbon belly pan. Six points a side:
	-- keel, belly corner, lower flank, the widest (radiator) line, upper flank and the top, which
	-- runs along the spine's widest crease, so the nose's flank carries on down into it. Its front
	-- edge is raked along the front tyre; its back edge sweeps up and forward from the belly pan to
	-- the rider's knee, ahead of the footpegs.
	local side = {
		sec(0, { { 0.04, 0.21, -0.3 }, { 0.095, 0.225, -0.315 }, { 0.165, 0.32, -0.355 }, { 0.214, 0.46, -0.43 }, { 0.214, 0.61, -0.48 }, { 0.214, 0.738, -0.53 } }),
		sec(-0.25, { { 0.045, 0.09 }, { 0.11, 0.115 }, { 0.185, 0.25 }, { 0.242, 0.45 }, { 0.226, 0.62 }, { 0.188, 0.762 } }),
		sec(-0.05, { { 0.045, 0.1 }, { 0.105, 0.125 }, { 0.175, 0.255 }, { 0.23, 0.45 }, { 0.21, 0.62 }, { 0.145, 0.772 } }),
		sec(0, { { 0.035, 0.235, 0.135 }, { 0.08, 0.25, 0.13 }, { 0.135, 0.34, 0.105 }, { 0.17, 0.45, 0.07 }, { 0.155, 0.6, 0.03 }, { 0.115, 0.7, 0.01 } }),
	}
	-- livery: carbon belly pan, a Secondary swoosh along the lower flank that starts in a point at
	-- the front and kicks up into the upper flank at the back, Primary above
	loftT(side, function(k: number, f: number, t: number): Style?
		if f == 6 then
			return nil -- top, inside the spine
		elseif f == 1 or f >= 11 then
			return C
		elseif f == 2 then
			return if k == 1 then (if t == 2 then C else Sx) else Sx
		elseif f == 3 then
			if k == 1 then
				return if t == 2 then Sx else P
			end
			return Sx
		elseif f == 4 then
			return if k == 3 and t == 2 then Sx else P
		end
		return P
	end)
	-- the front face is the radiator (dark, with alloy fins), the back face the engine bay
	cap(model, side[1], side[2], false, D)
	cap(model, side[#side], side[#side - 1], true, D)
	for _, fin in { { 0.32, -0.383, 0.172 }, { 0.4, -0.41, 0.196 }, { 0.48, -0.437, 0.21 }, { 0.56, -0.463, 0.21 } } do
		local y, z, hw = fin[1], fin[2], fin[3]
		box(model, M(2 * (hw - 0.03), 0.008, 0.012), CFrame.new(M(0, y, z - 0.016)) * CFrame.Angles(math.rad(-18), 0, 0), MS.alu, "RadiatorFin")
	end
	crease(side, 4, 1, 4, L, 0.009)
	crease(side, 2, 1, 4, A, 0.008)

	-- radiator gills behind the front tyre: five dark louvres raked like the fairing's edge
	for _, s in { -1, 1 } do
		for i = 0, 4 do
			local y = 0.5 + i * 0.024
			local z = -0.36 - i * 0.014
			box(model, M(0.03, 0.008, 0.12), CFrame.new(M(s * 0.222, y, z)) * CFrame.Angles(0, 0, s * math.rad(-25)), D, "Gill")
		end
		-- a carbon strake along the widest line, standing out from the flank, LED-tipped
		local s0, s1 = M(s * 0.244, 0.452, -0.3), M(s * 0.22, 0.45, 0.02)
		bar(model, s0, s1, 0.045 * K, 0.01 * K, Vector3.new(0, 1, 0), C)
		box(model, M(0.035, 0.012, 0.03), CFrame.lookAt(s0 + (s0 - s1).Unit * (0.012 * K) + Vector3.new(0, 0.004 * K, 0), s1), L, "StrakeLED")
		-- ground-effect side pod: a carbon blade along the lower flank, an LED along its lip and a
		-- row of fins standing on it
		box(model, M(0.06, 0.014, 0.34), CFrame.new(M(s * 0.225, 0.3, -0.12)) * CFrame.Angles(0, 0, s * math.rad(-8)), C, "SidePod")
		box(model, M(0.012, 0.05, 0.3), CFrame.new(M(s * 0.252, 0.275, -0.12)), C, "SidePodLip")
		box(model, M(0.014, 0.008, 0.3), CFrame.new(M(s * 0.253, 0.3, -0.12)), L, "SidePodLED")
		for i, h in { 0.05, 0.065, 0.08 } do
			local z = -0.24 + i * 0.07
			tri(model, M(s * 0.236, 0.31, z - 0.06), M(s * 0.236, 0.31, z + 0.04), M(s * 0.242, 0.31 + h, z + 0.05), M(0, 0.31, z), 0.012 * K, W)
		end
	end

	-- seat pad and the tail: a high pointed hump out over the rear tyre, Primary with a Secondary
	-- underside cut up to the tip, LEDs along the ridge and the flank, a red rain light under the tip
	local saddleTop = M(0, 0.83, 0.13)
	box(model, M(0.18, 0.03, 0.24), CFrame.new(saddleTop - M(0, 0.015, 0)), D, "Saddle")
	local tail = {
		sec(0.0, { { 0.1, 0.62 }, { 0.135, 0.72 }, { 0.115, 0.8 }, { 0, 0.81 } }),
		sec(0.22, { { 0.095, 0.66 }, { 0.14, 0.78 }, { 0.12, 0.9 }, { 0, 0.925 } }),
		sec(0.4, { { 0.08, 0.72 }, { 0.125, 0.84 }, { 0.105, 0.955 }, { 0, 0.985 } }),
		sec(0.6, { { 0.055, 0.8 }, { 0.09, 0.88 }, { 0.07, 0.965 }, { 0, 0.99 } }),
		sec(0.76, { { 0.028, 0.87 }, { 0.045, 0.91 }, { 0.035, 0.96 }, { 0, 0.975 } }),
		sec(0.88, { { 0.006, 0.925 }, { 0.01, 0.935 }, { 0.008, 0.945 }, { 0, 0.95 } }),
	}
	loftT(tail, function(k: number, f: number, t: number): Style?
		if f == 7 then
			return C -- underside
		elseif f == 1 then
			if k == 1 then
				return C
			end
			return if k == 2 then (if t == 2 then Sx else P) elseif k >= 4 then Sx else P
		elseif f == 2 then
			return if k == 4 and t == 2 then Sx elseif k >= 5 then Sx else P
		end
		return P
	end)
	-- air outlets along the tail's flanks
	for _, s in { -1, 1 } do
		for i = 0, 2 do
			local z = 0.3 + i * 0.07
			local x = 0.135 - i * 0.012
			box(model, M(0.012, 0.03, 0.045), CFrame.new(M(s * x, 0.86 - i * 0.012, z)) * CFrame.Angles(math.rad(-12), 0, s * math.rad(-12)), D, "TailVent")
		end
	end
	crease(tail, 4, 2, 5, L, 0.01)
	crease(tail, 2, 3, 6, L, 0.008)
	box(model, M(0.05, 0.012, 0.05), CFrame.new(M(0, 0.905, 0.85)) * CFrame.Angles(math.rad(-12), 0, 0), ST.redLight, "TailLight")
	-- sensor fin and data antenna on the hump, onboard camera pod behind
	tri(model, M(0, 0.985, 0.46), M(0, 0.99, 0.64), M(0, 1.045, 0.62), M(1, 0, 0), 0.012 * K, C)
	box(model, M(0.006, 0.04, 0.006), CFrame.new(M(0, 1.02, 0.36)), D, "Antenna")
	box(model, M(0.05, 0.035, 0.06), CFrame.new(M(0, 0.85, 0.74)), D, "CameraPod")

	-- upside-down forks (24 degrees of rake): gold outer tubes up into the fairing, dark
	-- stanchions down to the axle feet; radial calipers behind the discs under carbon cooling scoops
	local rake = math.rad(24)
	local up = Vector3.new(0, math.cos(rake), math.sin(rake))
	local legX = 0.15
	for _, s in { -1, 1 } do
		local axle = M(s * legX, rF, zF)
		local mid = axle + up * (0.24 * K)
		local top = axle + up * (0.62 * K) -- inside the fairing
		rod(model, mid, top, 0.06 * K, MS.gold)
		rod(model, axle + up * (0.03 * K), mid + up * (0.03 * K), 0.042 * K, MS.titanium)
		box(model, M(0.05, 0.08, 0.07), CFrame.new(axle + up * (0.02 * K)) * CFrame.Angles(-rake, 0, 0), D, "ForkFoot")
		box(model, M(0.04, 0.12, 0.05), CFrame.new(M(s * 0.118, rF + 0.06, zF + 0.12)) * CFrame.Angles(math.rad(-30), 0, 0), MS.gold, "Caliper")
		local scoop = CFrame.new(M(s * 0.185, rF + 0.03, zF + 0.05)) * CFrame.Angles(-rake, 0, 0)
		box(model, M(0.018, 0.12, 0.1), scoop, C, "BrakeScoop")
		box(model, M(0.026, 0.09, 0.012), scoop * CFrame.new(M(0, 0, -0.054)), D, "ScoopMouth")
		box(model, M(0.02, 0.008, 0.09), scoop * CFrame.new(M(0, 0.055, 0)), A, "ScoopStripe")
	end
	-- carbon mudguard close over the tyre
	for k = 0, 3 do
		local a0, a1 = math.rad(55 + k * 17), math.rad(55 + (k + 1) * 17)
		local R = rF + 0.022
		local p0 = M(0, rF + math.sin(a0) * R, zF - math.cos(a0) * R)
		local p1 = M(0, rF + math.sin(a1) * R, zF - math.cos(a1) * R)
		bar(model, p0, p1, 0.13 * K, 0.008 * K, (p0 + p1) / 2 - hubF, C)
	end

	for _, s in { -1, 1 } do
		local at = M(s * 0.08, rF + 0.3, zF - 0.11)
		box(model, M(0.05, 0.008, 0.06), CFrame.new(at) * CFrame.Angles(math.rad(12), 0, s * math.rad(-10)), C, "FenderWing")
	end

	-- clip-ons just below the top clamp, grips out at the fairing's edge, a guard ahead of the
	-- front-brake lever and a launch-control button on the left bar
	local gripL, gripR = M(-0.25, 0.85, -0.4), M(0.25, 0.85, -0.4)
	for _, s in { -1, 1 } do
		local g = if s < 0 then gripL else gripR
		rod(model, M(s * 0.13, 0.86, -0.46), g - Vector3.new(s * 0.05 * K, 0, 0), 0.024 * K, MS.alu)
		cyl(model, 0.1 * K, 0.034 * K, g, Vector3.xAxis, D, "Grip")
		box(model, M(0.012, 0.012, 0.09), CFrame.new(g + M(0, 0.012, -0.055)) * CFrame.Angles(0, s * math.rad(8), 0), MS.alu, "Lever")
		box(model, M(0.03, 0.018, 0.03), CFrame.new(g + M(-s * 0.06, 0.02, -0.005)), if s < 0 then L else D, "SwitchPod")
	end
	box(model, M(0.012, 0.05, 0.03), CFrame.new(gripR + M(0.035, 0.005, -0.1)), C, "LeverGuard")

	-- carbon swingarm from the pivot to the rear axle either side of the tyre, deep at the pivot,
	-- with an aero cover under it, the shark-fin chain guard and a spoon fin ahead of the tyre
	for _, s in { -1, 1 } do
		bar(model, M(s * 0.15, 0.42, 0.16), M(s * 0.15, rR, zR + 0.03), 0.085 * K, 0.03 * K, Vector3.new(s, 0, 0), C)
		bar(model, M(s * 0.152, 0.37, 0.2), M(s * 0.152, rR - 0.03, zR - 0.15), 0.05 * K, 0.026 * K, Vector3.new(s, 0, 0), W)
		bar(model, M(s * 0.166, 0.43, 0.22), M(s * 0.166, rR + 0.02, zR - 0.12), 0.012 * K, 0.006 * K, Vector3.new(s, 0, 0), A)
		box(model, M(0.03, 0.04, 0.05), CFrame.new(M(s * 0.15, rR, zR + 0.02)), MS.gold, "Adjuster")
	end
	tri(model, M(0.17, 0.33, 0.25), M(0.17, 0.25, 0.48), M(0.17, 0.33, 0.6), M(0, 0.33, 0.4), 0.02 * K, C)
	tri(model, M(0.11, 0.33, 0.48), M(0.11, 0.2, 0.62), M(0.11, 0.3, 0.66), M(0, 0.3, 0.58), 0.012 * K, C)
	box(model, M(0.17, 0.01, 0.08), CFrame.new(M(0, 0.28, 0.4)) * CFrame.Angles(math.rad(14), 0, 0), C, "Spoon")
	for _, s in { -1, 1 } do
		box(model, M(0.008, 0.07, 0.08), CFrame.new(M(s * 0.085, 0.31, 0.4)), C, "SpoonPlate")
	end
	cyl(model, 0.34 * K, 0.06 * K, M(0, 0.42, 0.16), Vector3.xAxis, MS.titanium, "Pivot")
	-- chain from the gearbox sprocket to the rear one, outside the tyre
	local front = M(0.118, 0.42, 0.06)
	cyl(model, 0.008 * K, 0.08 * K, front, Vector3.xAxis, ST.steel, "Sprocket")
	bar(model, front + M(0, 0.04, 0), M(0.118, rR + 0.1, zR), 0.012 * K, 0.008 * K, Vector3.xAxis, ST.steel)
	bar(model, front + M(0, -0.04, 0), M(0.118, rR - 0.1, zR), 0.012 * K, 0.008 * K, Vector3.xAxis, ST.steel)

	-- titanium exhaust: out of the fairing's back, up under the tail to a big silencer with a
	-- carbon heat shield and a heat-blued tip
	rod(model, M(0.1, 0.5, 0.12), M(0.12, 0.62, 0.42), 0.06 * K, MS.titanium)
	rod(model, M(0.12, 0.62, 0.42), M(0.105, 0.72, 0.68), 0.115 * K, MS.titanium)
	rod(model, M(0.123, 0.625, 0.44), M(0.112, 0.69, 0.6), 0.122 * K, C)
	cyl(model, 0.05 * K, 0.12 * K, M(0.103, 0.727, 0.7), Vector3.new(-0.015, 0.1, 0.26), MS.heat, "ExhaustTip")
	cyl(model, 0.052 * K, 0.08 * K, M(0.102, 0.729, 0.702), Vector3.new(-0.015, 0.1, 0.26), D, "ExhaustBore")

	-- rearsets: footpegs on carbon hangers, high and set back, with heel guards
	local peg = M(0, 0.47, 0.24)
	local pedalHalf = 0.16 * K
	for _, s in { -1, 1 } do
		cyl(model, 0.09 * K, 0.024 * K, peg + Vector3.new(s * pedalHalf, 0, 0), Vector3.xAxis, MS.alu, "Footpeg")
		bar(model, M(s * 0.12, 0.56, 0.15), peg + Vector3.new(s * (pedalHalf - 0.05 * K), 0, 0), 0.04 * K, 0.014 * K, Vector3.new(s, 0, 0), C)
		box(model, M(0.008, 0.07, 0.09), CFrame.new(peg + Vector3.new(s * (pedalHalf - 0.04 * K), 0.05 * K, 0.03 * K)), C, "HeelGuard")
	end

	motoWheel(model, "Wheel_F", hubF, d.rf, d.ww, K, true)
	motoWheel(model, "Wheel_R", M(0, rR, zR), d.rr, d.ww, K, false)
	local anchor = box(model, Vector3.new(0.2, 0.2, 0.2), CFrame.new(peg), ST.matte, "Anchor")
	anchor.Transparency = 1
	seat(anchor, CFrame.new(saddleTop - Vector3.new(0, 0.2, 0)))
	local function point(name: string, p: Vector3)
		local a = Instance.new("Attachment")
		a.Name = name
		a.CFrame = anchor.CFrame:ToObjectSpace(CFrame.new(p))
		a.Parent = anchor
	end
	point("RiderSaddle", saddleTop)
	point("RiderBarL", gripL)
	point("RiderBarR", gripR)
	point("RiderCrank", peg)
	model:SetAttribute("CrankRadius", 0)
	model:SetAttribute("CrankRest", math.pi / 2)
	model:SetAttribute("PedalHalf", pedalHalf)
	model:SetAttribute("PedalTop", 0.011 * K)
	model:SetAttribute("BarPoint", (gripL + gripR) / 2)
	model:SetAttribute("PedalPoint", peg)
	model:SetAttribute("Footpegs", true)
	model:SetAttribute("GripHalf", 0.25 * K)
end

------------------------------------------------------------------------------------------------
-- helicopter (the Sky Shuttle, an original light utility design: rounded cabin with a big glass
-- canopy, slim tail boom, vertical fin over a side tail rotor, tubular skids, four-blade rotor)
--
-- Extra contract (VehicleService.build, VehicleFX, Services/Garage):
--   * "Hull": an invisible box, the collision chassis VehicleService builds (its centre is the
--     centre of mass; VehicleSpecs heli.hullW/H/L/Y/Z)
--   * Wheel_FL/FR/RL/RR: invisible contact points under the skids' ends (their "Tyre" stands on
--     y = 0): the mounts VehiclePhysics hangs the skid springs on
--   * Model "MainRotor" (PrimaryPart "RotorHub", the mast's top, blades in an X so the parked
--     footprint stays square on the pad) and Model "TailRotor" (PrimaryPart "TailHub", spinning
--     about X): VehicleService puts each hub on a Motor6D and VehicleFX turns them
local HELI_MAST_Z = -0.8 -- over the centre of mass
local HELI_ROTOR_R = 10
local HELI_HUB_Y = 8.05

local function helicopter(model: Model)
	local P, Sx, G, M = ST.primary, ST.secondary, ST.glass, ST.matte
	-- skids: two tubes with upturned toes on two bent cross tubes
	for _, s in { -1, 1 } do
		local x = s * 2.7
		cyl(model, 8.6, 0.3, Vector3.new(x, 0.15, -0.3), Vector3.zAxis, ST.steel, "Skid")
		rod(model, Vector3.new(x, 0.15, -4.6), Vector3.new(x, 0.7, -5.25), 0.3, ST.steel)
		for _, z in { -2.6, 2.2 } do
			rod(model, Vector3.new(x, 0.15, z), Vector3.new(s * 1.85, 2.0, z), 0.24, ST.steel)
		end
	end
	for _, z in { -2.6, 2.2 } do
		rod(model, Vector3.new(-1.85, 2.0, z), Vector3.new(1.85, 2.0, z), 0.24, ST.steel)
	end

	-- cabin: the canopy (glass above the chin) into the cabin with door windows, then a solid rear
	-- cabin narrowing into the boom. Ring faces: 1 bottom, 2 lower right, 3 upper right, 4 roof,
	-- 5 upper left, 6 lower left.
	local nose = {
		ring(-5.6, 0, 0.6, 0.85, 0.35, 2.55, 3.35, 4.0),
		ring(-4.9, 0, 1.55, 2.05, 1.1, 2.0, 3.55, 5.15),
		ring(-3.3, 0, 2.15, 2.5, 1.75, 1.9, 3.75, 6.3),
	}
	loftFaces(model, nose, { P, P, G, G, G, P })
	cap(model, nose[1], nose[2], false, P)
	loftFaces(model, {
		ring(-3.3, 0, 2.15, 2.5, 1.75, 1.9, 3.75, 6.3),
		ring(-0.7, 0, 2.25, 2.55, 1.95, 1.9, 3.85, 6.55),
	}, { P, P, G, P, G, P })
	loft(model, {
		ring(-0.7, 0, 2.25, 2.55, 1.95, 1.9, 3.85, 6.55),
		ring(2.6, 0, 1.85, 2.2, 1.6, 2.15, 3.95, 6.4),
		ring(4.6, 0, 0.75, 0.85, 0.65, 3.9, 4.7, 5.6),
		ring(13.2, 0, 0.28, 0.32, 0.24, 4.85, 5.1, 5.4),
	}, P, nil, Sx)
	-- a stripe of the accent colour along each side, just proud of the cabin
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.06, 0.32, 5.6), CFrame.new(s * 2.58, 3.85, -0.2), ST.accent, "Stripe")
	end
	-- inside: floor, two seats, the instrument panel
	local floor = box(model, Vector3.new(3.9, 0.2, 6.6), CFrame.new(0, 2.05, -1.4), M, "CabinFloor")
	for _, x in { -0.95, 0.95 } do
		box(model, Vector3.new(1.3, 0.35, 1.3), CFrame.new(x, 2.33, -1.3), Sx, "SeatBase")
		box(model, Vector3.new(1.3, 1.8, 0.3), CFrame.new(x, 3.25, -0.5) * CFrame.Angles(math.rad(-10), 0, 0), Sx, "SeatBack")
	end
	box(model, Vector3.new(3.2, 0.9, 0.6), CFrame.new(0, 3.35, -3.6) * CFrame.Angles(math.rad(25), 0, 0), M, "Panel")

	-- engine cowling and exhaust over the cabin, the mast through it
	box(model, Vector3.new(2.1, 0.85, 4.4), CFrame.new(0, 6.95, 0.6), Sx, "Cowling")
	wedgePart(model, Vector3.new(2.1, 0.85, 1.2), CFrame.new(0, 6.95, -2.2), Sx) -- tall end on the cowling
	cyl(model, 0.9, 0.55, Vector3.new(0, 6.95, 3.25), Vector3.zAxis, ST.steel, "Exhaust")
	cyl(model, 1.0, 0.45, Vector3.new(0, 7.55, HELI_MAST_Z), Vector3.yAxis, ST.steel, "Mast")

	-- tail: stabiliser with fins, the vertical fin, the anti-collision light
	box(model, Vector3.new(4.2, 0.12, 0.95), CFrame.new(0, 5.15, 10.6), Sx, "Stabiliser")
	for _, s in { -1, 1 } do
		box(model, Vector3.new(0.1, 0.9, 0.85), CFrame.new(s * 2.15, 5.3, 10.65), Sx, "StabiliserFin")
	end
	wedgePart(model, Vector3.new(0.14, 2.3, 1.6), CFrame.new(0, 6.45, 12.6), Sx) -- swept leading edge
	box(model, Vector3.new(0.14, 0.9, 0.7), CFrame.new(0, 5.6, 12.95), Sx, "FinRoot")
	box(model, Vector3.new(0.25, 0.25, 0.25), CFrame.new(0, 7.68, 13.3), ST.redLight, "Beacon")
	box(model, Vector3.new(0.25, 0.18, 0.25), CFrame.new(0, 1.95, 0.4), ST.redLight, "BellyBeacon")

	-- main rotor: hub on the mast, four blades in an X with accent tips
	local main = Instance.new("Model")
	main.Name = "MainRotor"
	local hub = cyl(main, 0.45, 1.1, Vector3.new(0, HELI_HUB_Y, HELI_MAST_Z), Vector3.yAxis, ST.steel, "RotorHub")
	main.PrimaryPart = hub
	box(main, Vector3.new(0.35, 0.35, 0.35), CFrame.new(0, HELI_HUB_Y + 0.35, HELI_MAST_Z), ST.matte, "HubCap")
	for k = 0, 3 do
		local a = math.rad(45 + 90 * k)
		local dir = Vector3.new(math.cos(a), 0, math.sin(a))
		local r0, tip = 0.5, 1.0
		local len = HELI_ROTOR_R - r0 - tip
		local frameAt = function(r: number, l: number): CFrame
			local c = Vector3.new(0, HELI_HUB_Y, HELI_MAST_Z) + dir * (r + l / 2)
			-- blade length along its local Z, flat (thin Y), a few degrees of pitch
			return CFrame.lookAt(c, c + dir) * CFrame.Angles(0, 0, math.rad(6))
		end
		box(main, Vector3.new(0.72, 0.1, len), frameAt(r0, len), M, "Blade")
		box(main, Vector3.new(0.72, 0.11, tip), frameAt(r0 + len, tip), ST.accent, "BladeTip")
	end
	main.Parent = model

	-- tail rotor on the fin's right side: two crossed blades about the X axis
	local tail = Instance.new("Model")
	tail.Name = "TailRotor"
	local tz, ty = 12.8, 6.0
	local thub = cyl(tail, 0.35, 0.45, Vector3.new(0.4, ty, tz), Vector3.xAxis, ST.steel, "TailHub")
	tail.PrimaryPart = thub
	for k = 0, 1 do
		local a = math.rad(45 + 90 * k)
		box(tail, Vector3.new(0.08, 2.7, 0.32), CFrame.new(0.5, ty, tz) * CFrame.Angles(a, 0, 0), M, "TailBlade")
	end
	tail.Parent = model

	-- the collision hull (VehicleService's chassis) and the skids' contact points
	local h = VehicleSpecs.get("Helicopter").heli :: VehicleSpecs.Heli
	local hull = box(model, Vector3.new(h.hullW, h.hullH, h.hullL), CFrame.new(0, h.hullY, h.hullZ), M, "Hull")
	hull.Transparency = 1
	hull.CastShadow = false
	for _, w in { { "Wheel_FL", -1, -3.4 }, { "Wheel_FR", 1, -3.4 }, { "Wheel_RL", -1, 3.2 }, { "Wheel_RR", 1, 3.2 } } do
		local m = Instance.new("Model")
		m.Name = w[1] :: string
		local t = cyl(m, 0.3, 0.5, Vector3.new((w[2] :: number) * 2.7, 0.25, w[3] :: number), Vector3.xAxis, ST.tyre, "Tyre")
		t.Transparency = 1
		t.CastShadow = false
		m.PrimaryPart = t
		m.Parent = model
	end
	seat(floor, CFrame.new(0.95, 2.6, -1.3))
end

------------------------------------------------------------------------------------------------

local FORMULA: { [string]: FormulaOpts } = {
	F3 = { tier = 2, compound = ST.stripeWhite, look = "F3" },
	F2 = { tier = 3, compound = ST.stripeYellow, look = "F2" },
	F1 = { tier = 4, compound = ST.stripeRed },
	F1Evo = { tier = 5, compound = ST.stripeRed },
	F1Champion = { tier = 6, compound = ST.stripeRed, accentWings = true, goldRims = true },
	-- the Aero-Formula is the GP-1 itself on its normal wheels; in flight VehicleFX swings each wheel
	-- flat and it becomes a ducted fan (the hidden fan parts above), plus the thrust glow
	AeroFormula = { tier = 4, compound = ST.stripeRed, accentWings = true, rotors = true },
}

-- Recolours every Paint-tagged part (nil keeps the template colour). SurfaceAppearances on authored
-- meshes take the primary colour.
function BodyKit.paint(model: Instance, primary: Color3?, secondary: Color3?, accent: Color3?)
	for _, d in model:GetDescendants() do
		local which = d:GetAttribute("Paint")
		local c = if which == "Primary" then primary elseif which == "Secondary" then secondary elseif which == "Accent" then accent else nil
		if d:IsA("BasePart") then
			if c then
				d.Color = c
			end
		elseif d:IsA("SurfaceAppearance") then
			local sc = c or primary
			if sc then
				pcall(function()
					(d :: any).Color = sc
				end)
			end
		end
	end
end

-- A seated driver figure (suit = Primary, helmet = Accent) for driverless displays: the AI race
-- cars and plot drivers. Player cars never get one; the player's own avatar sits in the seat.
function BodyKit.addDriver(model: Model)
	local seatAt: Attachment? = nil
	for _, d in model:GetDescendants() do
		if d:IsA("Attachment") and d.Name == "Seat" then
			seatAt = d
			break
		end
	end
	if not seatAt then
		return
	end
	local fig = Instance.new("Model")
	fig.Name = "Driver"
	local seatPos = seatAt.WorldPosition
	local suit, helmet = ST.primary, ST.accent
	local function head(at: Vector3)
		ball(fig, 0.95, at, helmet)
		box(fig, Vector3.new(0.62, 0.24, 0.12), CFrame.new(at + Vector3.new(0, 0.06, -0.43)), { color = rgb(18, 20, 24), material = Enum.Material.Glass, reflectance = 0.3 }, "Visor")
	end
	local bar = model:GetAttribute("BarPoint")
	if typeof(bar) == "Vector3" then
		-- rider: hips on the saddle, back leaning to the bars, feet on the pedals (on a motorbike's
		-- footpegs: both feet level, knees tucked in against the tank, back low over it)
		local pegs = model:GetAttribute("Footpegs") == true
		local hip = seatPos + Vector3.new(0, 0.2, 0.05)
		local reach = bar - hip
		local shoulder = hip + Vector3.new(0, math.max(if pegs then 0.62 else 1.0, reach.Y + 0.55), reach.Z * (if pegs then 0.75 else 0.55))
		local tb = shoulder - hip
		local torso = Instance.new("Part")
		torso.Size = Vector3.new(0.85, if pegs then 0.34 else 0.45, tb.Magnitude + 0.3)
		torso.CFrame = CFrame.lookAt((hip + shoulder) / 2, shoulder)
		apply(torso, suit)
		torso.Name = "Torso"
		torso.Parent = fig
		-- tucked on a motorbike: the helmet low and forward, chin behind the screen
		head(shoulder + (if pegs then Vector3.new(0, 0.3, -0.35) else Vector3.new(0, 0.55, -0.2)))
		for _, s in { -1, 1 } do
			local sh = shoulder + Vector3.new(s * 0.38, -0.05, 0)
			-- hands on the grips (a motorbike's clip-ons say how far out: GripHalf)
			local gripHalf = model:GetAttribute("GripHalf")
			rod(fig, sh, bar + Vector3.new(s * (if type(gripHalf) == "number" then gripHalf else 0.55), 0.02, 0), 0.24, suit)
			local pedal = model:GetAttribute("PedalPoint")
			if typeof(pedal) == "Vector3" then
				local half = model:GetAttribute("PedalHalf")
				local foot = if pegs and type(half) == "number"
					then pedal + Vector3.new(s * half, 0.1, 0)
					else pedal + Vector3.new(s * 0.45, s * 0.3, -s * 0.1)
				local knee = (hip + foot) / 2 + (if pegs then Vector3.new(s * 0.25, 0.3, -0.7) else Vector3.new(s * 0.1, 0.35, -0.45))
				rod(fig, hip + Vector3.new(s * 0.22, 0, 0), knee, 0.3, ST.secondary)
				rod(fig, knee, foot, 0.26, ST.secondary)
			end
		end
	else
		-- seated upright (karts) or reclined in a cockpit (formula, hypercar)
		local kartish = model:GetAttribute("SeatKind") == "Kart"
		local lean = if kartish then 0.15 else 0.55
		local hip = seatPos + Vector3.new(0, 0.15, 0)
		local shoulder = hip + Vector3.new(0, if kartish then 1.05 else 0.85, lean)
		local torso = Instance.new("Part")
		torso.Size = Vector3.new(0.9, 0.5, (shoulder - hip).Magnitude + 0.25)
		torso.CFrame = CFrame.lookAt((hip + shoulder) / 2, shoulder)
		apply(torso, suit)
		torso.Name = "Torso"
		torso.Parent = fig
		head(shoulder + Vector3.new(0, 0.55, -0.05))
		for _, s in { -1, 1 } do
			local sh = shoulder + Vector3.new(s * 0.4, -0.08, 0)
			local hand = hip + Vector3.new(s * 0.32, if kartish then 0.95 else 0.75, -1.05)
			rod(fig, sh, hand, 0.24, suit)
			rod(fig, hip + Vector3.new(s * 0.22, 0, 0), hip + Vector3.new(s * 0.22, if kartish then 0.1 else 0.05, -1.7), 0.3, suit)
		end
	end
	fig.Parent = model
end

-- Builds the body model for a vehicle id (nose -Z, tyres on y = 0).
function BodyKit.build(vehicleId: string): Model
	local v = Vehicles.ById[vehicleId]
	assert(v, "BodyKit: unknown vehicle " .. tostring(vehicleId))
	local model = Instance.new("Model")
	model.Name = v.asset
	local d = dimsOf(vehicleId)
	local f = FORMULA[vehicleId]
	if f then
		formula(model, d, f)
	elseif vehicleId == "F4" then
		classic(model, d)
	elseif vehicleId == "Heritage76" then
		heritage(model, d)
	elseif vehicleId == "Hypercar" then
		hypercar(model, d)
	elseif vehicleId == "RentalKart" then
		kart(model, d, false)
	elseif vehicleId == "RacingKart" then
		kart(model, d, true)
	elseif vehicleId == "RustyBike" then
		bike(model, d, false)
	elseif vehicleId == "RoadBike" then
		bike(model, d, true)
	elseif vehicleId == "Moto" then
		moto(model, d)
	elseif vehicleId == "Helicopter" then
		helicopter(model)
	else
		error("BodyKit: no design for " .. vehicleId)
	end
	model:SetAttribute("BodyKit", true)
	model:SetAttribute("SeatKind", v.seat)
	model.WorldPivot = CFrame.identity
	return model
end

-- Publishes a template for every vehicle into ReplicatedStorage.Assets.Vehicles. An authored
-- template with the same name is kept, so authored assets can still override a design; a copy
-- BodyKit made earlier (BodyKit attribute, e.g. saved into the place by a Studio session) is
-- rebuilt, so a stale saved copy never hides a design change (the bikes' crank and rider points).
function BodyKit.publish(replicatedStorage: Instance)
	local assets = replicatedStorage:FindFirstChild("Assets")
	if not assets then
		assets = Instance.new("Folder")
		assets.Name = "Assets"
		assets.Parent = replicatedStorage
	end
	local lib = (assets :: Instance):FindFirstChild("Vehicles")
	if not lib then
		lib = Instance.new("Folder")
		lib.Name = "Vehicles"
		lib.Parent = assets
	end
	for _, v in Vehicles.List do
		local existing = (lib :: Instance):FindFirstChild(v.asset)
		if existing and existing:GetAttribute("BodyKit") == true then
			existing:Destroy()
			existing = nil
		end
		if not existing then
			local ok, res = pcall(BodyKit.build, v.id)
			if ok then
				res.Parent = lib
			else
				warn("[BodyKit] " .. v.id .. ": " .. tostring(res))
			end
		end
	end
end

return BodyKit
