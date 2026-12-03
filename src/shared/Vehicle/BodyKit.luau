--!strict
-- Procedural vehicle bodies. Every vehicle in Config/Vehicles is built here from parts, at the
-- exact wheelbase / track / tyre size of its VehicleSpecs entry, and published as the template
-- ReplicatedStorage.Assets.Vehicles.<asset> that VehicleService, GhostCars, the showroom and the
-- shop all clone. Original designs only: no text, logos or brand marks anywhere on a car.
-- One exception to "from parts": the Grand Prix Motorbike's bodywork and wheels are meshes made
-- in code (MotoMesh, baked by MeshKit through an EditableMesh at server start, cached and cloned
-- per bike). They need the experience's Allow Mesh / Image APIs setting; without it (or offline)
-- moto() warns once and builds its round-7 part body.
--
-- Template contract (what VehicleService.findWheels / takeSeat / tint expect):
--   * nose towards -Z, tyres standing on y = 0, centreline on x = 0, WorldPivot = identity
--   * one Model per wheel named Wheel_FL/FR/RL/RR (bikes Wheel_F/R) whose PrimaryPart "Tyre" is a
--     cylinder sized (width, 2r, 2r) on the axle (local X); every other part in it spins along
--   * an Attachment "Seat" where the driver sits
--   * livery parts carry the attribute Paint = "Primary" | "Secondary" | "Accent" | "Light" |
--     "Trim" | "Carbon" | "Tone"; spawners recolour them with the team colours (Primary also takes
--     the Gold Livery; the last four, the motorbike's, are worked out from the team colours in
--     BodyKit.paint: its Neon LEDs, pinstripes, carbon and lower flanks)
--
-- Bodies are built as faceted lofts between cross-section rings: each face is an exact triangle
-- made of WedgeParts with its outer face on the surface and its thickness extruded inwards, so
-- neighbouring faces only ever meet at edges (no coplanar overlaps, no z-fighting). Driven cars
-- leave the cockpit open (no halo, no closed canopy) because a seated Roblox avatar is wider and
-- taller than a real driver and would clip through them.
local VehicleSpecs = require("./VehicleSpecs")
local MeshKit = require("./MeshKit")
local MotoMesh = require("./MotoMesh")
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

-- The driver's Seat part VehicleService puts at the Seat attachment (centred on it, unrotated).
-- Roblox's SeatWeld holds the sitter's HumanoidRootPart at Seat * (0, Size.Y / 2, 0) * C1:Inverse(),
-- where C1 only carries a height (the root above its thighs' underside) and the same -90 degree
-- pitch as C0, so the avatar sits straight above the attachment, facing the car's nose: an
-- attachment on x = 0 is a driver on the centreline (tools/test_seat_fit.luau).
BodyKit.SEAT_SIZE = Vector3.new(1.4, 0.4, 1.4)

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
	-- where the tub runs between a pair of wheels it is narrower still: it steers all four wheels
	-- (VehicleSpecs.rearSteer, Ackermann on each), so at full lock at a crawl the inside front wheel
	-- turns about 52 degrees and the inside rear about 36, and a turned tyre reaches r * sin(a) +
	-- (width / 2) * cos(a) in towards the tub (its rim and lugs less). 0.12 of air on top
	-- (tools/test_wheel_clearance turns every wheel to full lock and checks nothing clips)
	local wellF, wellR = bodyHw, bodyHw
	do
		local spec = VehicleSpecs.get("Hypercar")
		local lock = math.rad(spec.steering.lockDeg)
		local rear = VehicleSpecs.rearSteer(spec, lock, 0)
		local k = (math.tan(lock) - math.tan(rear)) / d.wb
		local function reach(a: number, rr: number): number
			a = math.abs(a)
			local rimR = rr * 0.72 -- carWheel: rimScale 0.72, rim 0.2 and lugs 0.3 wider than the tyre each side
			local tyre = rr * math.sin(a) + d.ww / 2 * math.cos(a)
			local rim = rimR * math.sin(a) + (d.ww / 2 + 0.2) * math.cos(a)
			local lug = rimR * 0.74 * math.sin(a) + (d.ww / 2 + 0.3) * math.cos(a) -- 0.6 out, 0.14 across
			return math.max(tyre, rim, lug)
		end
		local aF = VehicleSpecs.wheelSteer(lock, hw, k) -- the inside front wheel (right lock, right wheel)
		local aR = VehicleSpecs.wheelSteer(rear, d.tr / 2, k)
		wellF = math.min(bodyHw, hw - reach(aF, r) - 0.12)
		wellR = math.min(bodyHw, d.tr / 2 - reach(aR, d.rr) - 0.12)
	end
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
		ring(tubFront, 0, wellF, wellF, wellF - 0.5, 0.34, 0.95, 1.42),
		ring(fBack, 0, wellF, wellF, wellF - 0.4, 0.34, 1.1, 1.75),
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
		ring(rFront, 0, wellR, wellR, wellR - 0.4, 0.34, 1.12, 1.82),
		ring(rBack - 0.05, 0, wellR, wellR, wellR - 0.45, 0.42, 1.1, 1.62),
	}, ST.primary, ST.primary, nil)
	-- twin headrest fairings, one behind each of the driver's shoulders (the driver sits in the
	-- middle, between them; the roll bar joining them runs behind their back)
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
	-- one seat on the centreline: the player drives alone, and a seat on the left (a two-seater's
	-- driver side, x = -0.55 until 2026-12-03) put them visibly off centre in the cockpit
	seat(floor, CFrame.new(0, 0.72, 0.4))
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
-- the Grand Prix Motorbike (owner, play-test 2026-12-01: "it needs to look like a moto gp bike
-- like super techy"): an original factory prototype racer. Long, low and forward-leaning: a
-- narrow, tall, pointed beak raked forward over a crisp carbon chin, a ram-air slot at its tip
-- inside a sharp body-colour surround (no splitter, no pin, no outline and no "eyes"), and a
-- smoked bubble screen rising from the beak's top to a crown at its open back edge (a dark dash
-- under it, no glow). The fairing is lofted from few, wide, planar panels (fixed face angles and
-- a shared rake per station) so it reads smooth rather than faceted. A stacked wing box either
-- side of the nose: three carbon aerofoils, each a trapezoid that tapers in chord from root to tip
-- with a thicker rounded leading edge, swept back, drooped and raked, tied together by a carbon
-- end plate at the tip (no Gurney tabs, no LEDs, no lower box). One continuous side fairing from
-- the beak to a raked trailing edge behind the knees, with a secondary side flash, a recessed
-- hot-air outlet with four carbon-weave louvres, a row of gills, a raised secondary side pod with
-- an LED strip on a carbon ground-effect shelf, a carbon side panel under the flash and a carbon
-- belly pan with weave ribs (no tape: no trim underline, shut line or knee insert); a narrow tank
-- hump falling smoothly to the seat; a long, sharp tail wedge (carbon underside, Primary sides, a
-- secondary flash) with a slim seat pad, three plain carbon "stegosaurus" fins along each lower
-- flank, an onboard camera pod, a dark GPS dome, air outlets and an LED strip along its crease;
-- gold upside-down forks, gold radial calipers with a slim carbon brake scoop tucked against each
-- one, a carbon mudguard hugging the tyre, twin floating front discs (a bright steel ring round a
-- dark carrier and a gold boss); seven split-spoke dark rims on rounded slicks with a thin rim
-- pinline in the team's "Light" colour; a carbon swingarm under a body-colour aero cover with a
-- secondary flash, carbon weave ribs and a small winglet, the carbon "spoon" ahead of the rear
-- tyre; a short, fat titanium can under the tail through a carbon shroud.
-- Livery: a Primary body with a few deliberate secondary graphics (the side flash, the side pods,
-- the tail flash, a stripe on the beak and a band over the tail), no pinstripes, and layers in
-- channels BodyKit.paint works out from the team colours so every team reads: "Light" LED strips
-- and rim pinlines (a team colour that stands out on the body), "Tone" lower flanks (a lighter
-- shade of a dark body) and "Carbon" (a dark neutral SmoothPlastic, lifted only slightly under a
-- dark body so it never reads as grey primer). The rider wears a Secondary suit with Primary
-- shoulder blocks and a Primary helmet, built from smooth ellipsoids, so the figure stands apart
-- from the bike. About 898 parts, 922 with the rider (DESIGN, Grand Prix Motorbike). No
-- number, logo, sponsor or brand mark; the race panel on the tail stays blank.
--
-- Laid out in metres from a real racing motorbike (VehicleSpecs: 2.05 long, 1.45 wheelbase) and
-- scaled by K studs per metre, the same scale VehicleSpecs builds its physics at, so the tyres sit
-- exactly where the mounts are. The whole body stays inside the tyres' length, the grips' width
-- and 1.065 m of height, so the footprint Garage and VehicleService measure is unchanged. Rider
-- contract as the bikes' (see `bike`), with footpegs for pedals: CrankRadius 0, so the feet stay
-- put on the pegs (RiderCrank, PedalHalf either side) and there is no "Crank" model or PedalL /
-- PedalR. The seated avatar's torso pitches down to the clip-ons (RiderRig solves the reach), the
-- tuck.
local MOTO = {
	carbon = { color = rgb(33, 34, 38), material = Enum.Material.SmoothPlastic, reflectance = 0.04, paint = "Carbon" },
	gold = { color = rgb(214, 160, 44), material = Enum.Material.Metal, reflectance = 0.2 },
	dlc = { color = rgb(40, 42, 48), material = Enum.Material.Metal, reflectance = 0.18 },
	titanium = { color = rgb(160, 154, 146), material = Enum.Material.Metal, reflectance = 0.18 },
	burnt = { color = rgb(82, 72, 60), material = Enum.Material.Metal, reflectance = 0.14 },
	alloy = { color = rgb(170, 174, 182), material = Enum.Material.Metal, reflectance = 0.15 },
	led = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.Neon, paint = "Light" },
	pin = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.SmoothPlastic, paint = "Accent", reflectance = 0.06 },
	rimLine = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.SmoothPlastic, paint = "Light", reflectance = 0.06 }, -- (round 7: a team colour, not the same gold on every bike)
	void = { color = rgb(9, 9, 11), material = Enum.Material.SmoothPlastic },
	spoke = { color = rgb(66, 68, 76), material = Enum.Material.Metal, reflectance = 0.1 },
	smoke = { color = rgb(18, 22, 28), material = Enum.Material.SmoothPlastic, transparency = 0.32, reflectance = 0.3 },
	lens = { color = rgb(60, 92, 120), material = Enum.Material.Glass, reflectance = 0.4 },
}

-- Moto livery: the colours BodyKit.paint works the motorbike's derived channels out from ("Carbon",
-- "Trim", "Light"), and the pinstripe style on the "Trim" channel
local MOTO_LIVERY = {
	carbon = rgb(33, 34, 38), -- MOTO.carbon's template colour
	carbonLift = rgb(42, 44, 50), -- the carbon on a body close to it (navy, black, dark green; round 7: darker, 70 read as primer)
	white = rgb(240, 240, 236),
	black = rgb(22, 24, 29),
	coolWhite = rgb(235, 242, 255),
}
-- the carbon twill ribs (the swingarm, the belly pan): lighter than either carbon shade, so the
-- weave reads on any body
local MOTO_WEAVE: Style = { color = rgb(92, 94, 102), material = Enum.Material.SmoothPlastic, reflectance = 0.08 }

-- Motorbike wheel: the physics "Tyre" (invisible, the width both stand on) and a smooth cylinder
-- slick drawn over it (the rear wider than the front), then discs stacked on the slick, each
-- smaller and 0.03 proud of the last on both faces (more than tools/dev/zscan2's 1/40 stud plane
-- step): a rim pinline in the team's "Light" colour, the dark rim well and seven forged spokes
-- splitting in two at the rim, then the hub and the axle out to the fork legs, all spinning with
-- it. Outside them the front's twin floating discs (a bright steel ring round a dark carrier and a
-- gold boss) and the rear's smaller disc and sprocket.
local WHEEL_STEP = 0.06
-- metres out from the centreline: the rear disc (left) and sprocket (right), between the spokes'
-- faces and the hub's and inboard of the swingarm, so no two faces share a plane (tools/dev/zscan2)
local MOTO_REAR_DISC = 0.1163
-- Moto chassis: the brake discs' bright steel (round 6: a thin bright ring reads as a disc)
local MOTO_BRAKE = {
	ring = { color = rgb(150, 153, 160), material = Enum.Material.Metal, reflectance = 0.2 },
}
local function motoWheel(parent: Instance, name: string, pos: Vector3, r: number, w: number, K: number, front: boolean, meshParts: { MeshPart }?)
	local m = Instance.new("Model")
	m.Name = name
	local tyre = cyl(m, w, 2 * r, pos, Vector3.xAxis, ST.tyre, "Tyre")
	tyre.Transparency = 1
	m.PrimaryPart = tyre
	local vw = if front then w * 0.92 else w * 1.15
	if meshParts then
		-- the mesh wheel (MotoMesh.wheel): slick, rim, pinlines, spokes and discs, spinning along
		for _, p in meshParts do
			p.Parent = m
		end
	else
		-- the slick's rounded profile: a full-diameter crown, a shoulder step and the sidewall
		cyl(m, vw * 0.6, 2 * r, pos, Vector3.xAxis, ST.tyre, "Slick")
		cyl(m, vw * 0.86, 2 * r - 0.022 * K, pos, Vector3.xAxis, ST.tyre, "SlickShoulder")
		cyl(m, vw, 2 * r - 0.06 * K, pos, Vector3.xAxis, ST.tyre, "SlickWall")
		local rimR = r - 0.085 * K -- 8.5 cm of rubber over the rim
		-- (a thin rim stripe: 7 mm of the rim's lip shows round the dark well)
		cyl(m, vw + WHEEL_STEP, 2 * rimR, pos, Vector3.xAxis, MOTO.rimLine, "Rim")
		cyl(m, vw + 2 * WHEEL_STEP, 2 * (rimR - 0.007 * K), pos, Vector3.xAxis, MOTO.void, "RimWell")
		local function at(c: Vector3, R: number, a: number): Vector3
			return c + Vector3.new(0, math.sin(a) * R, math.cos(a) * R)
		end
		local through = vw + 3 * WHEEL_STEP -- each spoke is one bar through the wheel, seen on both faces
		local tip = rimR - 0.006 * K
		for i = 1, 7 do
			local a = i / 7 * math.pi * 2
			local knee = at(pos, tip * 0.58, a)
			-- Moto chassis: the inner halves too on the front (they show through its open disc carriers)
			bar(m, at(pos, 0.04 * K, a), knee, 0.026 * K, through, Vector3.xAxis, MOTO.spoke)
			for _, da in { -0.12, 0.12 } do
				bar(m, knee, at(pos, tip, a + da), 0.015 * K, through, Vector3.xAxis, MOTO.spoke)
			end
		end
	end
	cyl(m, vw + 4 * WHEEL_STEP, 0.1 * K, pos, Vector3.xAxis, MOTO.titanium, "Hub")
	cyl(m, 2 * 0.14 * K + 0.03 * K, 0.028 * K, pos, Vector3.xAxis, MOTO.gold, "Axle")
	local discX = 0.112 * K
	local dt = 0.012 * K
	-- Moto chassis: the brakes. Front: twin 355 mm floating discs. Rear: a smaller steel disc on a
	-- dark carrier with a gold boss, the sprocket on the right.
	if meshParts then
		-- (the discs are in the mesh wheel; the rear keeps its sprocket)
		if not front then
			local k = pos + Vector3.new(MOTO_REAR_DISC * K, 0, 0)
			cyl(m, 0.0155 * K, 0.2 * K, k, Vector3.xAxis, MOTO.dlc, "Sprocket")
			cyl(m, 0.0155 * K + 2 * WHEEL_STEP, 0.12 * K, k, Vector3.xAxis, MOTO.gold, "SprocketCarrier")
		end
	elseif front then
		-- Moto chassis (round 7): a big, thin floating disc, a bright steel plate 355 mm across with
		-- a dark carrier over its middle (so only a 24 mm steel ring shows) and a small boss: three
		-- parts a disc (round 6's twenty steel segments on bobbins cost sixty-two parts for the pair)
		local Ro, Ri = 0.1775 * K, 0.1535 * K
		for _, s in { -1, 1 } do
			local c = pos + Vector3.new(s * discX, 0, 0)
			cyl(m, dt, 2 * Ro, c, Vector3.xAxis, MOTO_BRAKE.ring, "Disc")
			cyl(m, dt + 2 * WHEEL_STEP, 2 * Ri, c, Vector3.xAxis, MOTO.dlc, "DiscCarrier")
			cyl(m, dt + 4 * WHEEL_STEP, 0.07 * K, c, Vector3.xAxis, MOTO.gold, "CarrierBoss")
		end
	else
		-- (outboard of the wider rear's spokes and hub, so no two faces share a plane)
		local c = pos + Vector3.new(-MOTO_REAR_DISC * K, 0, 0)
		cyl(m, dt, 0.22 * K, c, Vector3.xAxis, MOTO_BRAKE.ring, "Disc")
		cyl(m, dt + 2 * WHEEL_STEP, 0.15 * K, c, Vector3.xAxis, MOTO.dlc, "DiscCarrier")
		cyl(m, dt + 4 * WHEEL_STEP, 0.07 * K, c, Vector3.xAxis, MOTO.gold, "CarrierBoss")
		local k = pos + Vector3.new(MOTO_REAR_DISC * K, 0, 0)
		cyl(m, 0.0155 * K, 0.2 * K, k, Vector3.xAxis, MOTO.dlc, "Sprocket")
		cyl(m, 0.0155 * K + 2 * WHEEL_STEP, 0.12 * K, k, Vector3.xAxis, MOTO.gold, "SprocketCarrier")
	end
	m.Parent = parent
	return m
end

-- The mesh body's channels (MotoMesh): the Paint channels BodyKit.paint recolours, at the part
-- body's template colours, and the fixed ones
local MOTO_MESH_STYLES: { [string]: MeshKit.Style } = {
	Primary = ST.primary,
	Tone = { color = BodyKit.DEFAULT_PRIMARY, material = Enum.Material.SmoothPlastic, paint = "Tone", reflectance = 0.06 },
	Secondary = ST.secondary,
	Trim = { color = BodyKit.DEFAULT_ACCENT, material = Enum.Material.SmoothPlastic, paint = "Trim", reflectance = 0.06 },
	Carbon = MOTO.carbon,
	Light = MOTO.led,
	Void = MOTO.void,
	Glass = MOTO.smoke,
	TailLight = ST.redLight,
	Titanium = MOTO.titanium,
	Burnt = MOTO.burnt,
}
local MOTO_WHEEL_STYLES: { [string]: MeshKit.Style } = {
	Slick = ST.tyre,
	Rim = MOTO.spoke,
	RimLine = MOTO.rimLine,
	Disc = MOTO_BRAKE.ring,
	Carrier = MOTO.gold,
}

local meshWarned: { [string]: boolean } = {} -- moto(): the mesh-body warning, once per reason

local function moto(model: Model, d: Dims)
	local K = d.wb / 1.45 -- studs per metre
	local function M(x: number, y: number, z: number): Vector3
		return Vector3.new(x, y, z) * K
	end
	local function mir(p: Vector3): Vector3
		return Vector3.new(-p.X, p.Y, p.Z)
	end
	-- a panel on the right side (points in studs) and its mirror image on the left
	local function quad2(a: Vector3, b: Vector3, c: Vector3, e: Vector3, inside: Vector3, t: number, style: Style)
		quad(model, a, b, c, e, inside, t, style)
		quad(model, mir(a), mir(b), mir(c), mir(e), mir(inside), t, style)
	end
	local function tri2(a: Vector3, b: Vector3, c: Vector3, inside: Vector3, t: number, style: Style)
		tri(model, a, b, c, inside, t, style)
		tri(model, mir(a), mir(b), mir(c), mir(inside), t, style)
	end
	-- a part on the right side (its frame built for x = +s) and its mirror image
	local function pair(make: (s: number) -> ())
		make(1)
		make(-1)
	end
	local zF, zR = -0.725, 0.725
	local rF, rR = d.rf / K, d.rr / K -- metres
	local hubF, hubR = M(0, rF, zF), M(0, rR, zR)
	local P, Sx, C = ST.primary, ST.secondary, MOTO.carbon
	local LETTER: { [string]: Style } = { P = P, S = Sx, C = C, M = ST.matte, V = MOTO.void }

	-- THE MESH BODY (mesh round 1): on a server that can bake meshes, the smooth body, its bubble,
	-- winglets, fins, exhaust and brake scoops are MotoMesh's channels baked once into MeshParts
	-- (MeshKit.baked) and cloned here, and the wheels' slicks, rims, spokes and discs ride in the
	-- wheel models the same way; otherwise (Allow Mesh / Image APIs off in a published game, an
	-- engine failure, the offline tools) the round-7 part body below, with a loud warning
	local meshWheels: { [string]: { MeshPart } } = {}
	local meshBody: ((Model) -> ())? = nil
	do
		local why = "?"
		local ok, avail = MeshKit.available()
		why = avail
		if ok then
			local body, e1 = MeshKit.baked("Moto/Body", function(): MeshKit.Mesh
				return MotoMesh.build(K, rF)
			end, MOTO_MESH_STYLES, "MotoBody")
			local wf, e2 = MeshKit.baked("Moto/WheelF", function(): MeshKit.Mesh
				return MotoMesh.wheel(K, true, rF, d.ww / K)
			end, MOTO_WHEEL_STYLES, "MotoWheel")
			local wr, e3 = MeshKit.baked("Moto/WheelR", function(): MeshKit.Mesh
				return MotoMesh.wheel(K, false, rR, d.ww / K)
			end, MOTO_WHEEL_STYLES, "MotoWheel")
			if body and wf and wr then
				meshWheels.F, meshWheels.R = wf, wr
				meshBody = function(parent: Model)
					for _, p in body do
						p.Parent = parent
					end
					-- the onboard camera pod and the GPS dome on the tail's hump
					local function tailTop(z: number): Vector3
						local u = MotoMesh.uAt(MotoMesh.TL, z, MotoMesh.TL.ncp - 1)
						local p = MeshKit.S(MotoMesh.TL, u, MotoMesh.TL.ncp - 1)
						return Vector3.new(p.x, p.y, p.z)
					end
					local cp = tailTop(0.36)
					box(parent, M(0.045, 0.034, 0.075), CFrame.new(cp * K + M(0, 0.017, 0)) * CFrame.Angles(math.rad(-14), 0, 0), ST.matte, "CameraPod")
					box(parent, M(0.026, 0.018, 0.006), CFrame.new(cp * K + M(0, 0.027, -0.04)) * CFrame.Angles(math.rad(-14), 0, 0), MOTO.lens, "CameraLens")
					local gp = tailTop(0.66)
					cyl(parent, 0.016 * K, 0.06 * K, gp * K + M(0, 0.006, 0), Vector3.yAxis, MOTO.dlc, "GpsDome")
				end
			else
				why = if not body then e1 elseif not wf then e2 else e3
				for _, list in { body or {}, wf or {}, wr or {} } do
					for _, p in list do
						p:Destroy()
					end
				end
			end
		end
		if not meshBody and why ~= "offline" and not meshWarned[why] then
			meshWarned[why] = true -- once per reason per server
			warn("[BodyKit] Moto mesh body unavailable (" .. tostring(why) .. "): enable Allow Mesh / Image APIs (the part body is built instead)")
		end
	end

	-- the seat pad (its top face is the rider's seat)
	local saddleTop = M(MotoMesh.SADDLE_TOP.x, MotoMesh.SADDLE_TOP.y, MotoMesh.SADDLE_TOP.z)
	box(model, M(0.17, 0.03, 0.24), CFrame.new(saddleTop - M(0, 0.015, 0)), ST.matte, "Saddle")

	-- THE PART BODY (round 7): the faceted WedgePart shells and their panels, built only when the
	-- mesh body (MotoMesh, baked by MeshKit) is unavailable
	local function partBody()
		-- SHELLS: lofts through half-sections of five points (the keel on the centreline, the lower
		-- edge, the crease (the widest line), the shoulder, the top on the centreline), mirrored, so four
		-- faces a side: 0 underside, 1 lower flank, 2 upper flank, 3 top.
		-- { z, keel y, lower x, y, crease x, y, shoulder x, y, top y, (per-point z shift) } in metres
		type Shell = {
			stn: { { any } },
			rings: { { Vector3 } },
		}
		local function makeShell(stn: { { any } }): Shell
			local rings: { { Vector3 } } = {}
			for k, s in stn do
				local z: number = s[1]
				local dz: { number } = s[10] or { 0, 0, 0, 0, 0 }
				rings[k] = {
					Vector3.new(0, s[2], z + dz[1]),
					Vector3.new(s[3], s[4], z + dz[2]),
					Vector3.new(s[5], s[6], z + dz[3]),
					Vector3.new(s[7], s[8], z + dz[4]),
					Vector3.new(0, s[9], z + dz[5]),
				}
			end
			return { stn = stn, rings = rings }
		end
		-- the half-section at any z (metres), straight between stations
		local function prof(sh: Shell, z: number): { Vector3 }
			local stn, rings = sh.stn, sh.rings
			local k = 1
			while k < #stn - 1 and z > stn[k + 1][1] do
				k += 1
			end
			local a, b = stn[k][1], stn[k + 1][1]
			local t = math.clamp((z - a) / (b - a), 0, 1)
			local out = table.create(5)
			for j = 1, 5 do
				out[j] = rings[k][j]:Lerp(rings[k + 1][j], t)
			end
			return out
		end
		-- the right side's surface at z and section parameter f (0 keel .. 4 top), metres, and its
		-- outward normal
		local function sp(sh: Shell, z: number, f: number): Vector3
			local p = prof(sh, z)
			local i = math.clamp(math.floor(f), 0, 3)
			return p[i + 1]:Lerp(p[i + 2], f - i)
		end
		local function sn(sh: Shell, z: number, f: number): Vector3
			local e = 0.004
			local n = (sp(sh, z + e, f) - sp(sh, z - e, f)):Cross(sp(sh, z, f + e) - sp(sh, z, f - e))
			local p = prof(sh, z)
			local c = Vector3.new(0, (p[1].Y + p[5].Y) / 2, z)
			n = n.Unit
			return if n:Dot(sp(sh, z, f) - c) < 0 then -n else n
		end
		-- Each face between two stations is two triangles (upper-front, lower-rear) and each takes a
		-- style from `liv` (per segment, per face 0-3: two letters); "-" leaves a face out where
		-- something else covers it.
		local function drawShell(sh: Shell, liv: { { string } })
			local rings = sh.rings
			for k = 1, #rings - 1 do
				local a, b = rings[k], rings[k + 1]
				local inside = Vector3.new(0, (a[1].Y + a[5].Y + b[1].Y + b[5].Y) / 4, (a[1].Z + b[1].Z) / 2) * K
				for i = 1, 4 do
					local code = liv[k][i]
					local s1, s2 = LETTER[string.sub(code, 1, 1)], LETTER[string.sub(code, 2, 2)]
					if s1 then
						tri2(a[i] * K, a[i + 1] * K, b[i + 1] * K, inside, SHELL, s1)
					end
					if s2 then
						tri2(a[i] * K, b[i + 1] * K, b[i] * K, inside, SHELL, s2)
					end
				end
			end
		end
		local function fullRing(r: { Vector3 }): Ring
			local out = table.create(8)
			for j = 1, 5 do
				table.insert(out, r[j] * K)
			end
			for j = 4, 2, -1 do
				table.insert(out, mir(r[j]) * K)
			end
			return out
		end
		-- panels laid on a shell: a band between section parameters (a0..b0 at z0, a1..b1 at z1), cut at
		-- every station so each piece lies on one facet row, `lift` proud of the shell
		local function band(sh: Shell, z0: number, z1: number, a0: number, b0: number, a1: number, b1: number, lift: number, style: Style)
			local cuts = { z0 }
			for _, s in sh.stn do
				if s[1] > z0 + 1e-3 and s[1] < z1 - 1e-3 then
					table.insert(cuts, s[1])
				end
			end
			table.insert(cuts, z1)
			local function at(z: number, f: number): Vector3
				return (sp(sh, z, f) + sn(sh, z, f) * lift) * K
			end
			for c = 1, #cuts - 1 do
				local za, zb = cuts[c], cuts[c + 1]
				local ta, tb = (za - z0) / (z1 - z0), (zb - z0) / (z1 - z0)
				local fa0, fb0 = a0 + (a1 - a0) * ta, b0 + (b1 - b0) * ta
				local fa1, fb1 = a0 + (a1 - a0) * tb, b0 + (b1 - b0) * tb
				local inside = (sp(sh, za, (fa0 + fb0) / 2) + sp(sh, zb, (fa1 + fb1) / 2)) / 2 * K
				quad2(at(za, fa0), at(za, fb0), at(zb, fb1), at(zb, fa1), inside, lift * K * 1.4, style)
			end
		end
		-- a flat strip laid on a shell from (z0, f0) to (z1, f1), w wide, and its mirror image
		local function strip(sh: Shell, z0: number, f0: number, z1: number, f1: number, w: number, lift: number, style: Style, thick: number?)
			local a = (sp(sh, z0, f0) + sn(sh, z0, f0) * lift) * K
			local b = (sp(sh, z1, f1) + sn(sh, z1, f1) * lift) * K
			local n = sn(sh, (z0 + z1) / 2, (f0 + f1) / 2)
			local t = (thick or 0.008) * K
			bar(model, a, b, w * K, t, n, style)
			bar(model, mir(a), mir(b), w * K, t, Vector3.new(-n.X, n.Y, n.Z), style)
		end

		-- THE FRONT FAIRING, the beak to a raked trailing edge behind the rider's knees, its belly pan
		-- running forward under the engine to just behind the front tyre. Round 7: every station's
		-- half-section has the same four face directions (a V chin and belly at 35 degrees, a lower
		-- flank leaning out at 80, an upper flank leaning in at 113 and a top ridge at 166), only the
		-- face widths change, so each face between two stations is a flat trapezoid: its two triangles
		-- light as one clean panel (round 6's folded quads read as papercraft) and the shell reads as
		-- crisp hard-surface panels with deliberate creases along its length.
		-- The beak's stations are also raked (each point moved forward the higher it sits, the same
		-- rake through the slot, the surround and the first flank, so those faces stay flat too): the
		-- top overhangs the slot and the chin recedes under it, a pointed beak side-on (round 6's
		-- ended in a chopped vertical face).
		-- { z, keel y, chin width, lower flank, upper flank, rake (z per metre of height), (per-point z
		-- shift) } in metres
		local FA = { math.rad(35), math.rad(80), math.rad(113) }
		local FA_TOP = math.tan(math.rad(14))
		local function section(z: number, keel: number, l0: number, l1: number, l2: number, rake: number, dz: { number }?): { any }
			local x, y = 0, keel
			local pts = { { 0, keel } }
			for i, l in { l0, l1, l2 } do
				x += math.cos(FA[i]) * l
				y += math.sin(FA[i]) * l
				pts[i + 1] = { x, y }
			end
			pts[5] = { 0, y + x * FA_TOP }
			local shift = table.create(5, 0)
			for i = 1, 5 do
				shift[i] = -(pts[i][2] - 0.75) * rake + (if dz then dz[i] else 0)
			end
			return { z, keel, pts[2][1], pts[2][2], pts[3][1], pts[3][2], pts[4][1], pts[4][2], pts[5][2], shift }
		end
		local FF = makeShell({
			-- Moto nose: a tall, narrow beak raked forward over a crisp V chin. The first station is the
			-- ram-air slot (its cap), the second the sharp-edged surround round it (a flat bezel facing
			-- the airstream), then the beak widens and deepens back to the wing boxes
			section(-0.958, 0.7, 0.02, 0.05, 0.04, 0.8), -- the slot
			section(-0.948, 0.664, 0.062, 0.05, 0.08, 0.8), -- the surround
			section(-0.86, 0.638, 0.095, 0.075, 0.1, 0.8),
			section(-0.68, 0.612, 0.15, 0.065, 0.13, 0.4), -- the wing boxes' root
			section(-0.56, 0.566, 0.226, 0.03, 0.14, 0), -- the lower fairing's raked edge
			section(-0.42, 0.44, 0.236, 0.1, 0.2, 0), -- (the keel clears the front tyre)
			section(-0.355, 0.205, 0.226, 0.3, 0.27, 0), -- the belly pan's nose, just behind the tyre
			section(-0.26, 0.15, 0.21, 0.3, 0.29, 0),
			section(-0.08, 0.14, 0.19, 0.23, 0.33, 0), -- pinched at the knees
			section(0.08, 0.24, 0.155, 0.17, 0.27, 0, { 0.1, 0.08, 0.03, -0.02, -0.04 }), -- the raked trailing edge
		})
		drawShell(FF, {
			{ "PP", "PP", "PP", "PP" }, -- Moto nose: the surround, all round the slot
			{ "CC", "PP", "PP", "PP" }, -- the carbon chin
			{ "CC", "PP", "PP", "PP" },
			{ "CC", "PP", "PP", "MM" }, -- (the top under the smoked screen is matte black)
			{ "CC", "PP", "PP", "--" }, -- (the top from here back is under the tank hump)
			{ "CC", "CC", "PP", "--" }, -- the belly pan's nose, facing the tyre, and a carbon side panel
			{ "CC", "CC", "PP", "--" }, -- round the hot-air outlet behind it; the carbon belly pan
			{ "CC", "PP", "PP", "--" },
			{ "CC", "PP", "PP", "--" },
		})
		cap(model, fullRing(FF.rings[1]), fullRing(FF.rings[2]), false, MOTO.void) -- the ram-air slot
		cap(model, fullRing(FF.rings[#FF.rings]), fullRing(FF.rings[#FF.rings - 1]), true, C)

		-- the side flash: one secondary arrow on the upper flank, from behind the winglets back to a
		-- point ahead of the rider's knee
		band(FF, -0.56, -0.3, 2.12, 2.8, 2.3, 2.6, 0.006, Sx)
		do -- Moto livery: the arrow's point, one triangle (a band cut at every station cost 16 parts)
			local function on(z: number, f: number): Vector3
				return (sp(FF, z, f) + sn(FF, z, f) * 0.006) * K
			end
			tri2(on(-0.3, 2.3), on(-0.3, 2.6), on(-0.14, 2.455), M(0, 0.6, -0.22), 0.008 * K, Sx)
		end

		-- Moto livery (round 7): the secondary band along the top starts on the beak's top, behind its
		-- raked front, back to the screen (then the tank and the tail carry it)
		do
			local zs = { -0.86, -0.79 }
			for k = 1, #zs - 1 do
				local p0, p1 = sp(FF, zs[k], 4), sp(FF, zs[k + 1], 4)
				local up = sn(FF, (zs[k] + zs[k + 1]) / 2, 3.9) + sn(FF, (zs[k] + zs[k + 1]) / 2, 3.9) * Vector3.new(-1, 1, 1)
				bar(model, (p0 + up.Unit * 0.005) * K, (p1 + up.Unit * 0.005) * K, 0.05 * K, 0.008 * K, up.Unit, Sx)
			end
		end

		-- (round 7: no tape on the fairing: round 6's trim underline, carbon shut line, knee insert and
		-- diagonal dark line read as random decals, so the panels and the vents carry it instead)

		-- the hot-air outlet behind the front wheel: a dark recess raked like the fairing's leading
		-- edge, in the carbon side panel behind the front tyre, four light carbon louvres standing out
		-- of it
		band(FF, -0.42, -0.26, 1.38, 1.88, 1.38, 1.88, 0.005, MOTO.void)
		for i = 0, 3 do
			local z = -0.395 + i * 0.042
			strip(FF, z, 1.41, z - 0.03, 1.85, 0.018, 0.016, MOTO_WEAVE, 0.026)
		end

		-- Moto livery (round 7): the carbon belly pan's weave, four lighter twill ribs raked across its
		-- flank like the swingarm's, so the carbon reads as carbon
		for i = 0, 3 do
			local z = -0.24 + i * 0.045
			strip(FF, z, 0.25, z + 0.04, 0.85, 0.012, 0.004, MOTO_WEAVE)
		end

		-- gills between the outlet and the knee: five slanted dark slits
		for i = 0, 4 do
			local z = -0.2 + i * 0.045
			strip(FF, z, 1.66, z - 0.025, 1.88, 0.012, 0.003, MOTO.void)
		end

		-- the side pods: a raised secondary panel on the lower fairing with an LED strip along its top
		-- edge, on a carbon ground-effect shelf with a fence (round 6: no fins on it, they read as teeth)
		band(FF, -0.24, 0.02, 1.15, 1.6, 1.15, 1.5, 0.018, Sx)
		strip(FF, -0.24, 1.62, -0.08, 1.58, 0.008, 0.026, MOTO.led)
		strip(FF, -0.08, 1.58, 0.02, 1.52, 0.008, 0.026, MOTO.led)
		do
			local y = 0.265
			local function edge(z: number): number -- the fairing's surface at height y
				local p = prof(FF, z)
				for i = 1, 2 do
					local lo, hi = p[i], p[i + 1]
					if y <= hi.Y or i == 2 then
						local t = math.clamp((y - lo.Y) / (hi.Y - lo.Y), 0, 1)
						return lo.X + (hi.X - lo.X) * t
					end
				end
				return p[2].X
			end
			local z0, z1 = -0.22, 0.02
			pair(function(s: number)
				-- (two flat bars, not a loft of wedges: a tilted wedge's box would widen the footprint)
				bar(model, M(s * (edge(z0) + 0.25) / 2, y, z0 + 0.04), M(s * (edge(z1) + 0.2) / 2, y, z1), (0.25 - edge(z0)) * K, 0.012 * K, Vector3.yAxis, C)
				bar(model, M(s * 0.247, y - 0.012, z0 + 0.04), M(s * 0.197, y - 0.012, z1), 0.035 * K, 0.008 * K, Vector3.new(s, 0, 0), C)
			end)
		end

		-- THE SCREEN (Moto nose): a smoked bubble springing from the beak's top line a fifth of a metre
		-- behind the slot (the beak's top shows ahead of it; round 7: 5 cm lower, so the front end sits
		-- low), rising and easing over to its crown, which is its open back edge over the clip-ons, where the rider's helmet tucks in;
		-- four points a side so it reads round, not as a flat dome. The dash under it is dark (no
		-- glowing screen showing through).
		-- { z, side x, y, upper side x, y, top y, (z shift of the base, side, upper side, top) }
		local GS = {
			{ -0.8, 0.086, 0.893, 0.05, 0.903, 0.905 }, -- (a low lip off the beak's top)
			{ -0.68, 0.122, 0.93, 0.082, 0.962, 0.97 },
			{ -0.53, 0.12, 0.945, 0.08, 0.977, 0.987, { 0.03, 0.015, 0, -0.005 } }, -- the crown is the back edge
		}
		local function glassRing(g: { any }): { Vector3 }
			local z: number = g[1]
			local dz: { number } = g[7] or { 0, 0, 0, 0 }
			local base = sp(FF, z + dz[1], 3)
			return {
				base + Vector3.new(0.004, 0.004, 0),
				Vector3.new(g[2], g[3], z + dz[2]),
				Vector3.new(g[4], g[5], z + dz[3]),
				Vector3.new(0, g[6], z + dz[4]),
			}
		end
		for k = 1, #GS - 1 do
			local a, b = glassRing(GS[k]), glassRing(GS[k + 1])
			local inside = Vector3.new(0, 0.85, (a[1].Z + b[1].Z) / 2) * K
			for i = 1, 3 do
				quad2(a[i] * K, a[i + 1] * K, b[i + 1] * K, b[i] * K, inside, 0.006 * K, MOTO.smoke)
			end
		end
		box(model, M(0.13, 0.03, 0.075), CFrame.new(M(0, 0.9, -0.6)) * CFrame.Angles(math.rad(40), 0, 0), ST.matte, "Dash")

		-- THE TANK HUMP: narrow, in the body colour, sitting on the fairing's shoulders from under the
		-- screen back to the seat; carbon knee pads on its flanks; the rider's chest rests on it
		do
			-- (round 7: like the fairing, every station has the same face directions, so each face is one
			-- flat panel: a flank rising at 60 degrees from the fairing's shoulder, a top flank at 150 and a
			-- low ridge at 175; { z, flank, top flank } widths in metres)
			local TK = {
				{ -0.56, 0.02, 0.07 },
				{ -0.3, 0.035, 0.064 },
				{ -0.08, 0.06, 0.05 },
				{ 0.075, 0.07, 0.045 },
			}
			local stn = {}
			for _, t in TK do
				local sh = sp(FF, math.min(t[1], 0.035), 3)
				local lx, ly = sh.X + 0.008, sh.Y - 0.012
				local cx, cy = lx + math.cos(math.rad(60)) * t[2], ly + math.sin(math.rad(60)) * t[2]
				local hx, hy = cx + math.cos(math.rad(150)) * t[3], cy + math.sin(math.rad(150)) * t[3]
				table.insert(stn, { t[1], sh.Y - 0.05, lx, ly, cx, cy, hx, hy, hy + hx * math.tan(math.rad(5)) })
			end
			local TANK = makeShell(stn)
			drawShell(TANK, { { "--", "PP", "PP", "PP" }, { "--", "PP", "PP", "PP" }, { "--", "PP", "PP", "PP" } })
			box(model, M(0.13, 0.05, 0.01), CFrame.new(M(0, 0.87, -0.557)), C, "TankFront")
			-- the band along the top, the tank's stretch of it (round 7: from behind the screen, so it
			-- does not show through the lower screen head-on)
			for k = 2, #TK - 1 do
				local a, b = sp(TANK, TK[k][1], 4) + Vector3.new(0, 0.006, 0), sp(TANK, TK[k + 1][1], 4) + Vector3.new(0, 0.006, 0)
				bar(model, a * K, b * K, 0.07 * K, 0.008 * K, Vector3.yAxis, Sx)
			end
		end

		-- THE TAIL: a long wedge from the seat to a high, sharp tip
		local TL = makeShell({
			{ 0.02, 0.56, 0.095, 0.569, 0.118, 0.662, 0.093, 0.779, 0.79 },
			{ 0.16, 0.6, 0.101, 0.611, 0.12, 0.69, 0.099, 0.789, 0.8 }, -- the seat
			{ 0.3, 0.66, 0.1, 0.672, 0.12, 0.756, 0.098, 0.859, 0.87 }, -- the hump behind the rider
			{ 0.55, 0.74, 0.081, 0.751, 0.097, 0.815, 0.079, 0.9, 0.91 },
			{ 0.8, 0.82, 0.051, 0.827, 0.061, 0.868, 0.048, 0.933, 0.94 },
			{ 1.0, 0.9, 0.01, 0.902, 0.018, 0.933, 0.014, 0.953, 0.955 }, -- the razor tip
		})
		drawShell(TL, {
			{ "--", "CC", "PP", "--" }, -- (under the seat pad)
			{ "CC", "PP", "PP", "PP" },
			{ "CC", "PP", "PP", "PP" },
			{ "CC", "PP", "PS", "PP" }, -- the tail flash: a secondary kick up to the tip over the crease
			{ "CC", "PP", "SS", "PP" }, -- (round 7: the lower flanks stay in the body colour, a whole
			-- secondary tail read as a part from another bike)
		})
		box(model, M(0.03, 0.04, 0.008), CFrame.new(M(0, 0.93, 1.0)), C, "TipCap")
		-- the blank race panel each side of the tail
		band(TL, 0.34, 0.5, 2.15, 2.75, 2.15, 2.75, 0.01, Sx)
		-- the band along the top, nose to tail
		for _, seg in { { 0.24, 0.3 }, { 0.3, 0.55 }, { 0.55, 0.8 }, { 0.8, 0.985 } } do
			local a, b = sp(TL, seg[1], 4) + Vector3.new(0, 0.006, 0), sp(TL, seg[2], 4) + Vector3.new(0, 0.006, 0)
			local w = 0.07 * (1 - (seg[1] - 0.17) / 1.1)
			bar(model, a * K, b * K, w * K, 0.008 * K, (b - a):Cross(Vector3.xAxis).Unit * -1, Sx)
		end
		-- air outlets on the tail's flanks behind the race panel, the LED strip along the tail's crease,
		-- the tail light along the underside of the tip
		for i = 0, 2 do
			local z = 0.58 + i * 0.05
			strip(TL, z, 2.3, z + 0.03, 2.8, 0.016, 0.006, MOTO.void)
		end
		strip(TL, 0.55, 2.0, 0.8, 2.0, 0.009, 0.008, MOTO.led)
		strip(TL, 0.8, 2.0, 0.97, 2.0, 0.009, 0.008, MOTO.led)
		strip(TL, 0.86, 0.55, 0.98, 0.55, 0.012, 0.006, ST.redLight)
		-- the onboard camera pod and the GPS dome on the hump (Moto aero: no fin on the spine)
		do
			local cp = sp(TL, 0.36, 4)
			box(model, M(0.045, 0.034, 0.075), CFrame.new(cp * K + M(0, 0.02, 0)) * CFrame.Angles(math.rad(-14), 0, 0), ST.matte, "CameraPod")
			box(model, M(0.026, 0.018, 0.006), CFrame.new(cp * K + M(0, 0.03, -0.04)) * CFrame.Angles(math.rad(-14), 0, 0), MOTO.lens, "CameraLens")
			local gp = sp(TL, 0.66, 4)
			cyl(model, 0.016 * K, 0.06 * K, gp * K + M(0, 0.008, 0), Vector3.yAxis, MOTO.dlc, "GpsDome") -- (dark: a light dome showed over the lower nose head-on)
		end
		-- Moto aero: the "stegosaurus" fins, three thin swept carbon strakes on each SIDE face of the
		-- tail under its crease (the tail's top stays clean): each a triangle whose root runs along the
		-- lower flank, raked up towards the tip like the top line, its swept leading edge rising to the
		-- tallest point at the rear; they step back and grow towards the tip. Round 6: they lie along
		-- the flank, leaning out only 14 degrees from it (round 5's stood out sideways and read as
		-- sawtooth spikes from above), so from the top they stay inside the tail's outline and side-on
		-- they show their whole swept shape, plain carbon (their accent pins read as hazard stripes)
		for i, z in { 0.44, 0.58, 0.72 } do
			local len, h, rake = 0.16 + i * 0.01, 0.03 + i * 0.006, math.rad(16 + i * 4)
			pair(function(s: number)
				local function m(v: Vector3): Vector3
					return Vector3.new(s * v.X, v.Y, v.Z)
				end
				local base = m(sp(TL, z, 1.3))
				local face = m(sp(TL, z, 1.98) - sp(TL, z, 1.0)).Unit
				local nrm = m(sn(TL, z, 1.5))
				local zz = Vector3.new(0, math.sin(rake), math.cos(rake))
				local out = face * math.cos(math.rad(14)) + nrm * math.sin(math.rad(14))
				local yy = (out - zz * out:Dot(zz)).Unit
				local xx = yy:Cross(zz)
				base += nrm * 0.008
				wedgePart(model, M(0.01, h, len), CFrame.fromMatrix((base + yy * (h / 2 - 0.006)) * K, xx, yy, zz), C)
			end)
		end

		-- Moto aero (round 7): one wing box either side of the beak, three stacked carbon aerofoils
		-- tied at their tips by a raked end plate, so head-on and side-on read as the same wing (round
		-- 6's free-standing boards read as a comb of planks from the front and painted strokes from the
		-- side). Each element is a thin tapered plate (its chord shrinks from root to tip) behind a
		-- round, thicker leading edge, pitched trailing edge up, swept back and drooping towards the
		-- tip; the stack cascades up and back with open gaps, each element steeper than the one under
		-- it. The end plate covers the front of the tips and the elements' trailing edges run out
		-- behind it, so side-on the box shows a raked plate with three raked blades fanning out of its
		-- back edge. No Gurney tabs (round 6's accent tabs read as gold pins), no lights, no lower box.
		-- (each element's root is sunk 0.02 into the fairing wherever its flank lies, so the box stays
		-- attached whatever shape the nose takes)
		local function flankX(y: number, z: number): number
			local p = prof(FF, z)
			for i = 1, 4 do
				local lo, hi = p[i], p[i + 1]
				if (y - lo.Y) * (y - hi.Y) <= 0 and math.abs(hi.Y - lo.Y) > 1e-4 then
					return lo.X + (hi.X - lo.X) * (y - lo.Y) / (hi.Y - lo.Y)
				end
			end
			return p[3].X
		end
		do
			local TIP = 0.248 -- the end plates' outer face, metres off the centreline
			local sweep, droop = math.rad(12), math.rad(9)
			local th = 0.012 -- the blade
			-- { root y, root leading edge z, root chord, tip chord, pitch (degrees) }
			local ELS = { { 0.712, -0.8, 0.17, 0.115, 8 }, { 0.768, -0.772, 0.16, 0.105, 16 }, { 0.824, -0.744, 0.15, 0.095, 24 } }
			local plateFront: { Vector3 } = {}
			local plateBack: { Vector3 } = {}
			for k, e in ELS do
				local pitch = math.rad(e[5])
				local chord = Vector3.new(0, math.sin(pitch), math.cos(pitch)) -- leading edge to trailing edge
				local root = math.min(flankX(e[1], e[2]), flankX(e[1], e[2] + e[3] * 0.5), flankX(e[1], e[2] + e[3])) - 0.02
				local span = TIP - 0.006 - root
				local rootLE = Vector3.new(root, e[1], e[2])
				local tipLE = rootLE + Vector3.new(span, -span * math.tan(droop), span * math.tan(sweep))
				local rootTE, tipTE = rootLE + chord * e[3], tipLE + chord * e[4]
				local nrm = chord:Cross(tipLE - rootLE).Unit
				if nrm.Y < 0 then
					nrm = -nrm
				end
				local under = (rootLE + tipTE) / 2 - nrm * 0.05
				quad2(rootLE * K, rootTE * K, tipTE * K, tipLE * K, under * K, th * K, C)
				pair(function(s: number)
					local function m(v: Vector3): Vector3
						return Vector3.new(s * v.X, v.Y, v.Z) * K
					end
					-- the round leading edge, 2.4 cm thick against the 1.2 cm blade
					local lift = -nrm * (th / 2) - chord * 0.006
					rod(model, m(rootLE + lift - Vector3.new(0.01, 0, 0)), m(tipLE + lift), 0.024 * K, C)
				end)
				plateFront[k] = tipLE - chord * 0.012
				plateBack[k] = tipLE + chord * (e[4] * 0.55)
			end
			-- the end plate: a raked quadrilateral from under the lowest leading edge to over the top
			-- trailing edge's front, 8 mm thick, its inner face on the blades' tips
			local lo, hi = 1, #ELS
			local a = plateFront[lo] - Vector3.new(0, 0.026, -0.01)
			local b = plateBack[lo] - Vector3.new(0, 0.022, 0)
			local c = plateBack[hi] + Vector3.new(0, 0.022, 0)
			local d = plateFront[hi] + Vector3.new(0, 0.026, 0.0)
			local function out(v: Vector3): Vector3
				return Vector3.new(TIP, v.Y, v.Z)
			end
			quad2(out(a) * K, out(b) * K, out(c) * K, out(d) * K, M(0, 0.76, -0.8), 0.008 * K, C)
		end

	end
	if meshBody then
		meshBody(model)
	else
		partBody()
	end

	-- upside-down forks either side of the front tyre (24 degrees of rake): chunky gold outer tubes
	-- up to the top clamp, black DLC sliders with alloy seals down to black axle clamps; a gold
	-- radial caliper behind each leg inside a carbon brake-cooling duct; a carbon mudguard hugging
	-- the tyre on stays to the sliders, a winglet each side
	local rake = math.rad(24)
	local up = Vector3.new(0, math.cos(rake), math.sin(rake))
	local legX = 0.14
	for _, s in { -1, 1 } do
		local axle = M(s * legX, rF, zF)
		local mid = axle + up * (0.13 * K) -- the gold outer tube runs down to just above the clamp
		local top = axle + up * (0.6 * K) -- inside the fairing's top
		rod(model, mid, top, 0.066 * K, MOTO.gold)
		cyl(model, 0.03 * K, 0.07 * K, mid, up, MOTO.alloy, "ForkSeal")
		rod(model, axle + up * (0.03 * K), mid, 0.048 * K, MOTO.dlc)
		-- Moto chassis: a slim axle clamp along the leg, so the disc's carrier boss shows beside it
		box(model, M(0.045, 0.13, 0.05), CFrame.new(axle + up * (0.04 * K) + M(s * 0.005, 0, 0)) * CFrame.Angles(-rake, 0, 0), ST.matte, "AxleClamp")
		cyl(model, 0.064 * K, 0.026 * K, axle + M(s * 0.02, 0, 0), Vector3.xAxis, MOTO.alloy, "AxleNut")
		-- the radial caliper: a gold block straddling the disc's rim behind the leg, bolted to the
		-- clamp
		local ca = math.rad(150) -- round from the front, up and back
		local cpos = M(s * 0.118, rF + math.sin(ca) * 0.158, zF - math.cos(ca) * 0.158)
		local cf = CFrame.lookAt(cpos, cpos + Vector3.new(0, math.cos(ca), math.sin(ca)))
		box(model, M(0.062, 0.05, 0.125), cf, MOTO.gold, "Caliper")
		box(model, M(0.074, 0.014, 0.034), cf * CFrame.new(M(0, 0.03, 0.035)), MOTO.alloy, "CaliperBolt")
		box(model, M(0.074, 0.014, 0.034), cf * CFrame.new(M(0, 0.03, -0.035)), MOTO.alloy, "CaliperBolt")
		-- Moto chassis (round 7): the brake-cooling scoop, a slim carbon duct tucked against the
		-- caliper's outer face just behind the leg, its dark mouth facing the airstream (round 6's
		-- duct stood outboard of the tyre like a pontoon and its channel hid the disc)
		local sc = CFrame.new(M(s * 0.163, rF + 0.068, zF + 0.112)) * CFrame.Angles(math.rad(-20), 0, 0)
		if not meshBody then -- (the mesh body carries its own aerofoil scoops)
			box(model, M(0.02, 0.038, 0.07), sc, C, "BrakeScoop")
			box(model, M(0.012, 0.026, 0.004), sc * CFrame.new(M(0, 0, -0.037)), MOTO.void, "ScoopMouth")
		end
		-- the mudguard's stay down to the slider and its winglet
		local g = M(s * 0.068, rF + math.sin(math.rad(80)) * (rF + 0.012), zF - math.cos(math.rad(80)) * (rF + 0.012))
		bar(model, g, axle + up * (0.16 * K) + M(-s * 0.03, 0, 0), 0.04 * K, 0.008 * K, Vector3.xAxis, C)
		box(model, M(0.05, 0.008, 0.06), CFrame.new(M(s * 0.085, rF + 0.29, zF - 0.1)) * CFrame.Angles(math.rad(14), 0, s * math.rad(-12)), C, "FenderWing")
	end
	local crown = M(0, rF, zF) + up * (0.6 * K)
	box(model, M(0.32, 0.03, 0.08), CFrame.new(crown) * CFrame.Angles(-rake, 0, 0), MOTO.alloy, "TopClamp")
	pair(function(s: number)
		cyl(model, 0.03 * K, 0.04 * K, crown + M(s * legX, 0, 0) + up * (0.02 * K), up, MOTO.gold, "ForkCap")
	end)
	for k = 0, 4 do
		local a0, a1 = math.rad(38 + k * 19), math.rad(38 + (k + 1) * 19)
		local R = rF + 0.014
		local p0 = M(0, rF + math.sin(a0) * R, zF - math.cos(a0) * R)
		local p1 = M(0, rF + math.sin(a1) * R, zF - math.cos(a1) * R)
		bar(model, p0, p1, 0.115 * K, 0.008 * K, (p0 + p1) / 2 - hubF, C)
	end

	-- Moto nose: clip-on bars just below the top clamp and the grips (where the rider's hands are);
	-- each grip ends in a carbon bar-end slider (the bike's widest point, as before), short levers lie
	-- ahead of the grips inside the fairing's outline from above (round 7: no lever guard, it and
	-- the long levers poked out past the fairing)
	local G = MotoMesh.GRIP
	local gripL, gripR = M(-G.x, G.y, G.z), M(G.x, G.y, G.z)
	for _, s in { -1, 1 } do
		local g = if s < 0 then gripL else gripR
		rod(model, M(s * legX, 0.85, -0.48), g - Vector3.new(s * 0.05 * K, 0, 0), 0.022 * K, MOTO.alloy)
		cyl(model, 0.084 * K, 0.032 * K, g + M(-s * 0.008, 0, 0), Vector3.xAxis, ST.matte, "Grip")
		cyl(model, 0.02 * K, 0.038 * K, g + M(s * 0.04, 0, 0), Vector3.xAxis, C, "BarEnd")
		bar(model, M(s * 0.185, 0.856, -0.42), M(s * 0.235, 0.853, -0.44), 0.014 * K, 0.008 * K, Vector3.yAxis, MOTO.alloy)
	end

	-- behind the fairing, under the tail: the frame's machined side plates down to the swingarm
	-- pivot (the engine is inside the fairing; the rear shock sits hidden between them)
	pair(function(s: number)
		-- Moto chassis: one plate (the seat covers hide its back half, so no four-wedge outline)
		box(model, M(0.017, 0.24, 0.14), CFrame.new(M(s * 0.1035, 0.5, 0.13)), MOTO.dlc, "FramePlate")
		cyl(model, 0.03 * K, 0.07 * K, M(s * 0.125, 0.42, 0.16), Vector3.xAxis, MOTO.alloy, "PivotBolt")
	end)
	-- Moto chassis: the airbox / seat-unit side covers closing the gap under the seat between the
	-- fairing's trailing edge, the tail's underside and the swingarm (the shock and the ride-height
	-- device live behind them): a carbon panel each side rising at the back to meet the tail, a
	-- dark heat-outlet slot with two carbon louvres (round 6: no accent shut line, the gold lines
	-- read as a wireframe on a dark body); a carbon plate closes the cavity from behind
	pair(function(s: number)
		local x = s * 0.118
		box(model, M(0.012, 0.15, 0.3), CFrame.new(M(x, 0.525, 0.275)), C, "SeatSideCover")
		wedgePart(model, M(0.012, 0.11, 0.3), CFrame.new(M(x, 0.655, 0.275)), C)
		-- (each layer at least 8 mm proud of the one under it, past tools/dev/zscan2's plane step)
		box(model, M(0.012, 0.045, 0.13), CFrame.new(M(s * 0.1275, 0.535, 0.3)) * CFrame.Angles(math.rad(-8), 0, 0), MOTO.void, "CoverVent")
		for i = 0, 1 do
			local z = 0.26 + i * 0.05
			bar(model, M(s * 0.139, 0.556, z - 0.006), M(s * 0.139, 0.514, z + 0.012), 0.012 * K, 0.008 * K, Vector3.new(s, 0, 0), C)
		end
	end)
	box(model, M(0.236, 0.22, 0.012), CFrame.new(M(0, 0.59, 0.425)), C, "CoverBack")
	-- the covers' tails: a raked carbon triangle each side tapering up into the tail's underside above
	-- the rear tyre (inside the exhaust's heat shield on the right)
	tri2(M(0.124, 0.71, 0.424), M(0.124, 0.47, 0.424), M(0.098, 0.748, 0.57), M(0, 0.65, 0.45), 0.012 * K, C)

	-- swingarm (round 6: round 5's read as a plain black slab): deep carbon box sides from the pivot
	-- to the rear axle either side of the tyre; over their front two thirds an aero cover in the
	-- body colour (a livery panel standing off the arm, a secondary flash on it, a small carbon
	-- winglet off its flank; round 7: no accent pin along its top edge, it read as gold piping); behind it the bare carbon arm shows a
	-- twill of lighter ribs (the weave), and the "spoon" hangs under the arm ahead of the tyre
	quad2(M(0.15, 0.5, 0.14), M(0.15, 0.345, 0.14), M(0.15, 0.285, 0.7), M(0.15, 0.36, 0.7), M(0, 0.4, 0.4), 0.035 * K, C)
	quad2(M(0.168, 0.512, 0.15), M(0.168, 0.3, 0.15), M(0.168, 0.27, 0.5), M(0.168, 0.405, 0.53), M(0, 0.4, 0.33), 0.02 * K, P)
	tri2(M(0.175, 0.47, 0.19), M(0.175, 0.36, 0.25), M(0.175, 0.34, 0.47), M(0, 0.4, 0.3), 0.008 * K, Sx)
	pair(function(s: number)
		box(model, M(0.04, 0.04, 0.05), CFrame.new(M(s * 0.15, rR, zR + 0.02)), MOTO.alloy, "Adjuster")
		box(model, M(0.05, 0.01, 0.08), CFrame.new(M(s * 0.2, 0.33, 0.42)) * CFrame.Angles(math.rad(-10), 0, s * math.rad(-8)), C, "ArmWinglet")
		-- the weave: four lighter twill ribs raked across the bare arm behind the cover
		for i = 0, 3 do
			local z = 0.555 + i * 0.035
			local yTop = 0.405 - (z - 0.53) * 0.25
			bar(model, M(s * 0.154, yTop - 0.012, z - 0.02), M(s * 0.154, yTop - 0.068, z + 0.012), 0.012 * K, 0.012 * K, Vector3.new(s, 0, 0), MOTO_WEAVE)
		end
	end)
	-- the "spoon": a carbon plate between the arms' undersides curling down ahead of the tyre into a
	-- deep lip that hangs well under the arm (so it reads side-on)
	box(model, M(0.3, 0.012, 0.19), CFrame.new(M(0, 0.312, 0.285)) * CFrame.Angles(math.rad(-6), 0, 0), C, "Spoon")
	bar(model, M(0, 0.306, 0.377), M(0, 0.19, 0.4), 0.3 * K, 0.012 * K, Vector3.new(0, -0.2, 1).Unit, C)
	-- (its cheeks: a carbon triangle each side, so the spoon shows side-on under the arm)
	tri2(M(0.14, 0.322, 0.29), M(0.14, 0.31, 0.385), M(0.14, 0.195, 0.392), M(0, 0.3, 0.36), 0.01 * K, C)
	cyl(model, 0.36 * K, 0.05 * K, M(0, 0.42, 0.16), Vector3.xAxis, MOTO.alloy, "Pivot")
	-- the rear caliper on the disc's top (left)
	box(model, M(0.045, 0.055, 0.09), CFrame.new(M(-MOTO_REAR_DISC, rR + 0.095, zR - 0.02)), MOTO.gold, "RearCaliper")
	bar(model, M(-MOTO_REAR_DISC - 0.03, rR + 0.09, zR - 0.05), M(-0.135, 0.4, 0.5), 0.03 * K, 0.01 * K, Vector3.xAxis, MOTO.dlc)

	-- exhaust: a short, fat titanium can coming out from under the tail (the headers stay inside the
	-- fairing and the subframe cover) through a carbon heat-shield shroud, rising to a carbon end
	-- cap with an alloy ring and a dark bore just under the tail light
	local ex0, ex1 = M(0.058, 0.69, 0.52), M(0.05, 0.752, 0.8)
	local dir = (ex1 - ex0).Unit
	if not meshBody then -- (the mesh body has its lathed can)
		rod(model, ex0, ex1, 0.122 * K, MOTO.titanium)
		cyl(model, 0.014 * K, 0.128 * K, ex1 - dir * (0.012 * K), dir, MOTO.alloy, "ExhaustRing")
		cyl(model, 0.03 * K, 0.112 * K, ex1 + dir * (0.01 * K), dir, MOTO.carbon, "ExhaustCap")
		cyl(model, 0.034 * K, 0.07 * K, ex1 + dir * (0.012 * K), dir, MOTO.void, "ExhaustBore")
	end
	box(model, M(0.15, 0.1, 0.13), CFrame.lookAt(ex0 + dir * (0.03 * K) + M(-0.004, 0.012, 0), ex0 + dir * (0.03 * K) + M(-0.004, 0.012, 0) + dir), C, "ExhaustShroud")
	bar(model, ex0:Lerp(ex1, 0.25) + M(0.07, 0.012, 0), ex0:Lerp(ex1, 0.85) + M(0.07, 0.012, 0), 0.075 * K, 0.008 * K, Vector3.xAxis, C)

	-- footpegs on rearsets, high and set back, each with a heel plate
	local peg = M(MotoMesh.PEG.x, MotoMesh.PEG.y, MotoMesh.PEG.z)
	local pedalHalf = MotoMesh.PEG_HALF * K
	for _, s in { -1, 1 } do
		cyl(model, 0.09 * K, 0.022 * K, peg + Vector3.new(s * pedalHalf, 0, 0), Vector3.xAxis, MOTO.alloy, "Footpeg")
		bar(model, M(s * 0.1, 0.55, 0.16), peg + Vector3.new(s * (pedalHalf - 0.05 * K), 0, 0), 0.03 * K, 0.012 * K, Vector3.xAxis, MOTO.dlc)
		box(model, M(0.006, 0.08, 0.07), CFrame.new(peg + Vector3.new(s * (pedalHalf - 0.055 * K), 0.03 * K, 0.04 * K)), MOTO.alloy, "HeelPlate")
	end

	motoWheel(model, "Wheel_F", hubF, d.rf, d.ww, K, true, meshWheels.F)
	motoWheel(model, "Wheel_R", hubR, d.rr, d.ww, K, false, meshWheels.R)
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
	model:SetAttribute("GripHalf", gripR.X)

	-- Moto livery: two-tone. The shells' body-colour faces that look sideways and a little down
	-- (the lower fairing, the tail's lower flanks, the swingarm flash) go on the "Tone" channel:
	-- BodyKit.paint lifts them to a lighter shade of a dark team colour (navy, black, dark green),
	-- so the upper and lower layers read apart and the body never sinks into its carbon; on a
	-- bright body Tone is the body colour itself
	for _, p in model:GetChildren() do
		if p:IsA("WedgePart") and p:GetAttribute("Paint") == "Primary" then
			local n = p.CFrame.RightVector
			if n.X * p.Position.X < 0 then
				n = -n
			end
			if math.abs(n.X) > 0.85 and n.Y < 0.05 then
				p:SetAttribute("Paint", "Tone")
			end
		end
	end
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
	-- Moto livery: the motorbike's derived channels, worked out from the team's colours (nil reads
	-- as the template's default) so every team reads on it:
	--   "Light" (its Neon LEDs) glows in a team colour that stands out on the body: the Secondary
	--     when it is bright and far from the Primary, else the Accent, else whichever team colour
	--     can light up, else a cool white (two teams sharing a gold accent get different lights)
	--   "Trim" (its pinstripes and piping) takes the team colour furthest in lightness from the
	--     Primary, or white / near-black when neither is far enough, so panels outline themselves
	--   "Carbon" is a dark neutral, lifted to a mid grey when the Primary is itself close to it (a
	--     navy, black or dark green body), so the body never merges into its carbon
	local lp = primary or BodyKit.DEFAULT_PRIMARY
	local ls = secondary or BodyKit.DEFAULT_SECONDARY
	local la = accent or BodyKit.DEFAULT_ACCENT
	local function lum(c: Color3): number
		return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
	end
	local function dist(a: Color3, b: Color3): number
		return math.sqrt((a.R - b.R) ^ 2 + (a.G - b.G) ^ 2 + (a.B - b.B) ^ 2)
	end
	local function glows(c: Color3): boolean
		return math.max(c.R, c.G, c.B) > 0.45
	end
	local light = if glows(ls) and dist(ls, lp) > 0.3
		then ls
		elseif glows(la) and dist(la, lp) > 0.3 then la
		elseif glows(la) then la
		elseif glows(ls) then ls
		elseif glows(lp) then lp
		else MOTO_LIVERY.coolWhite
	local ds, da = math.abs(lum(ls) - lum(lp)), math.abs(lum(la) - lum(lp))
	local trim = if math.max(ds, da) >= 0.3
		then (if ds >= da then ls else la)
		elseif lum(lp) < 0.5 then MOTO_LIVERY.white
		else MOTO_LIVERY.black
	local carbon = if dist(lp, MOTO_LIVERY.carbon) < 0.3 then MOTO_LIVERY.carbonLift else MOTO_LIVERY.carbon
	--   "Tone" (the lower flanks) is the Primary, lifted on a dark body to a lighter shade of it
	local tone = primary
	do
		local h, sat, v = lp:ToHSV()
		if v < 0.5 then
			tone = Color3.fromHSV(h, sat * 0.9, math.min(1, v + 0.3 + (0.5 - v) * 0.3))
		end
	end
	for _, d in model:GetDescendants() do
		local which = d:GetAttribute("Paint")
		local c = if which == "Primary"
			then primary
			elseif which == "Secondary" then secondary
			elseif which == "Accent" then accent
			elseif which == "Light" then light
			elseif which == "Trim" then trim
			elseif which == "Carbon" then carbon
			elseif which == "Tone" then tone
			else nil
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

-- Moto rider: the AI racer on the Grand Prix Motorbike in a full race tuck, at a real rider's
-- proportions on this bike (about 1.75 m standing, laid out in the bike's own metres), so it sits
-- down into the bike the way a MotoGP rider all but disappears behind the screen: hips back on the
-- seat pad against the tail hump, the back lying low along the tank, the chin down on the tank
-- right behind the smoked screen with the visor at its top edge, the elbows down on the knees and
-- the forearms forward to the grips, the knees tucked into the side fairing and the boots on the
-- pegs. Round 7: every body segment is a smooth tapered ellipsoid (a sphere SpecialMesh stretched
-- along the limb) that blends into its neighbours like padded leathers (round 6's capsules on
-- ball joints read as pool noodles), with no separate stripe bars; the leathers are in the team's
-- Secondary, so the rider stands apart from the Primary bodywork (a red rider melted into a red
-- bike side-on), with Primary upper arms, a low aero hump, dark knee sliders,
-- a Primary helmet with a Secondary crown stripe and spoiler, dark gloves, boots and visor. Called
-- by addDriver for a footpeg bike.
local function motoRider(fig: Model, model: Model, barP: Vector3)
	local gh = model:GetAttribute("GripHalf")
	-- studs per metre: moto lays its grips 0.25 m either side of the centreline
	local K = (if type(gh) == "number" then gh else 0.82) / 0.25
	-- a point in the bike's metres (moto's grips centre at y 0.85, z -0.4)
	local function R(x: number, y: number, z: number): Vector3
		return barP + Vector3.new(x, y - 0.85, z + 0.4) * K
	end
	local suit: Style = { color = BodyKit.DEFAULT_SECONDARY, material = Enum.Material.SmoothPlastic, paint = "Secondary" }
	local block: Style = { color = BodyKit.DEFAULT_PRIMARY, material = Enum.Material.SmoothPlastic, paint = "Primary" }
	local lid: Style = { color = BodyKit.DEFAULT_PRIMARY, material = Enum.Material.SmoothPlastic, paint = "Primary", reflectance = 0.1 }
	local lidStripe: Style = { color = BodyKit.DEFAULT_SECONDARY, material = Enum.Material.SmoothPlastic, paint = "Secondary", reflectance = 0.1 }
	local glove = { color = rgb(24, 25, 29), material = Enum.Material.SmoothPlastic }
	local boot = { color = rgb(20, 21, 24), material = Enum.Material.SmoothPlastic, reflectance = 0.05 }
	-- a smooth ellipsoid from a to b (metres of girth w wide and h deep, `up` the deep side), its
	-- ends running `over` past both points so neighbouring segments blend at the joints
	local function seg(a: Vector3, b: Vector3, w: number, h: number, up: Vector3, style: Style, over: number?, name: string?)
		local d = b - a
		if d.Magnitude < 1e-3 then
			return
		end
		local zz = d.Unit
		local yy = up - zz * up:Dot(zz)
		if yy.Magnitude < 1e-3 then
			yy = if math.abs(zz.Y) < 0.9 then Vector3.yAxis else Vector3.zAxis
			yy = (yy - zz * yy:Dot(zz))
		end
		yy = yy.Unit
		local xx = yy:Cross(zz)
		local p = Instance.new("Part")
		p.Size = Vector3.new(w * K, h * K, d.Magnitude + 2 * (over or 0.03) * K)
		p.CFrame = CFrame.fromMatrix((a + b) / 2, xx, yy, zz)
		apply(p, style)
		p.Name = name or "Leathers"
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Sphere
		mesh.Parent = p
		p.Parent = fig
	end
	-- the torso: one long flat ellipsoid lying along the tank from the hips to the shoulders, a
	-- low aero hump over its upper back
	local hips, chest = R(0, 0.905, 0.13), R(0, 0.925, -0.25)
	seg(hips, chest, 0.29, 0.17, Vector3.yAxis, suit, 0.1, "Torso")
	seg(R(0, 0.98, 0.02), R(0, 0.975, -0.16), 0.12, 0.07, Vector3.yAxis, suit, 0.03, "Hump")
	-- the helmet: right behind the screen's crown, its chin down on the tank, the visor at the
	-- screen's top edge
	local hc = R(0, 0.965, -0.42)
	seg(chest, hc, 0.1, 0.09, Vector3.yAxis, glove, 0, "Neck")
	ball(fig, 0.25 * K, hc, lid)
	ball(fig, 0.19 * K, hc + Vector3.new(0, -0.05, -0.05) * K, lid)
	cyl(fig, 0.05 * K, 0.256 * K, hc, Vector3.xAxis, lidStripe, "HelmetStripe")
	-- the visor: a dark disc set forward in the shell, so only its front arc shows, wrapping round
	cyl(fig, 0.065 * K, 0.2 * K, hc + Vector3.new(0, 0.018, -0.035) * K, Vector3.new(0, 1, 0.2), { color = rgb(40, 50, 64), material = Enum.Material.SmoothPlastic, reflectance = 0.3 }, "Visor")
	local spoiler = Instance.new("WedgePart")
	spoiler.Size = Vector3.new(0.11, 0.04, 0.09) * K
	spoiler.CFrame = CFrame.new(hc + Vector3.new(0, 0.105, 0.075) * K) * CFrame.Angles(math.rad(-14), 0, 0)
	apply(spoiler, lidStripe)
	spoiler.Name = "HelmetSpoiler"
	spoiler.Parent = fig
	for _, s in { -1, 1 } do
		local out = Vector3.new(s, 0, 0)
		-- arms: Primary upper arms from inside the fairing's width down to the elbows on the knees,
		-- the forearms forward to dark gloves round the grips
		local sh = R(s * 0.12, 0.93, -0.24)
		local elbow = R(s * 0.158, 0.8, -0.115)
		local wrist = R(s * 0.212, 0.865, -0.35)
		seg(sh, elbow, 0.095, 0.1, Vector3.new(0, 0.3, -1), block, 0.05, "UpperArm")
		seg(elbow, wrist, 0.08, 0.085, Vector3.yAxis, suit, 0.04, "Forearm")
		seg(wrist - (wrist - elbow).Unit * 0.03 * K, R(s * 0.22, 0.86, -0.42), 0.085, 0.07, Vector3.yAxis, glove, 0.02, "Glove")
		-- legs: thighs down the tank's flanks, the knees tucked into the side fairing on
		-- slider pucks (dark), the shins back to boots on the pegs (PedalPoint, PedalHalf either side)
		local hip = R(s * 0.07, 0.89, 0.14)
		local knee = R(s * 0.18, 0.67, -0.14)
		local ankle = R(s * 0.168, 0.54, 0.3)
		seg(hip, knee, 0.13, 0.14, out, suit, 0.06, "Thigh")
		seg(knee, knee:Lerp(ankle, 0.55), 0.105, 0.11, out, suit, 0.05, "Shin")
		seg(knee:Lerp(ankle, 0.45), ankle, 0.105, 0.11, out, boot, 0.03, "Boot")
		seg(R(s * 0.168, 0.53, 0.34), R(s * 0.168, 0.49, 0.16), 0.08, 0.075, Vector3.yAxis, boot, 0.02, "Foot")
		seg(knee + Vector3.new(s * 0.052, -0.02, -0.03) * K, knee + Vector3.new(s * 0.052, -0.03, 0.03) * K, 0.02, 0.05, Vector3.yAxis, glove, 0.01, "KneeSlider")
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
	local pedal = model:GetAttribute("PedalPoint")
	if typeof(bar) == "Vector3" and typeof(pedal) == "Vector3" and model:GetAttribute("Footpegs") == true then
		motoRider(fig, model, bar)
	elseif typeof(bar) == "Vector3" then
		-- rider: hips on the saddle, back leaning to the bars, feet on the pedals
		local hip = seatPos + Vector3.new(0, 0.2, 0.05)
		local reach = bar - hip
		local shoulder = hip + Vector3.new(0, math.max(1.0, reach.Y + 0.55), reach.Z * 0.55)
		local tb = shoulder - hip
		local torso = Instance.new("Part")
		torso.Size = Vector3.new(0.85, 0.45, tb.Magnitude + 0.3)
		torso.CFrame = CFrame.lookAt((hip + shoulder) / 2, shoulder)
		apply(torso, suit)
		torso.Name = "Torso"
		torso.Parent = fig
		head(shoulder + Vector3.new(0, 0.55, -0.2))
		for _, s in { -1, 1 } do
			local sh = shoulder + Vector3.new(s * 0.38, -0.05, 0)
			rod(fig, sh, bar + Vector3.new(s * 0.55, 0.02, 0), 0.24, suit)
			if typeof(pedal) == "Vector3" then
				local foot = pedal + Vector3.new(s * 0.45, s * 0.3, -s * 0.1)
				local knee = (hip + foot) / 2 + Vector3.new(s * 0.1, 0.35, -0.45)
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
