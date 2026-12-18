--!strict
-- Procedural geometry helpers: exact triangles/quads from WedgeParts, quick part factory.
-- While Config/Season.Christmas is on, every part built here with Grass or LeafyGrass becomes snow
-- (winter below), so lawns, verges, turf and later plot builds are snowy at the source.
local Season = require("../Config/Season")

local Geometry = {}

export type PartProps = {
	Color: Color3?,
	Material: Enum.Material?,
	Transparency: number?,
	Reflectance: number?,
	CanCollide: boolean?,
	CanQuery: boolean?,
	CanTouch: boolean?,
	CastShadow: boolean?,
	CollisionGroup: string?,
	Name: string?,
}

-- Every car stop (CollisionGroup "CarBarrier") is frictionless and dead: zero friction and zero
-- bounce, weighted 100 to the chassis' 1, so a car touching a wall slides along it instead of the
-- wall gripping a chassis corner and spinning the car round it (VehicleService's chassis is a
-- sharp-cornered box). Built lazily: the luau CLI shim has no PhysicalProperties.
local wallPhysics: PhysicalProperties? = nil
local wallTried = false
function Geometry.carBarrier(p: BasePart)
	p.CollisionGroup = "CarBarrier"
	if not wallTried then
		wallTried = true
		local ok, v = pcall(function()
			return PhysicalProperties.new(0.7, 0, 0, 100, 100)
		end)
		wallPhysics = if ok then v else nil
	end
	if wallPhysics then
		p.CustomPhysicalProperties = wallPhysics
	end
end

-- Christmas (Config/Season): ground cover built as Grass / LeafyGrass becomes Snow, a darker grass
-- a shade bluer, and keeps the grass grip and rolling drag as Grip / Drag attributes (a builder
-- that sets its own, as the circuit turf does, still overrides them after); foliage keeps its
-- material and only frosts.
local SNOW = Color3.fromRGB(Season.SNOW[1], Season.SNOW[2], Season.SNOW[3])
local SNOW_SHADE = Color3.fromRGB(Season.SNOW_SHADE[1], Season.SNOW_SHADE[2], Season.SNOW_SHADE[3])
local FROST = Color3.fromRGB(Season.FROST[1], Season.FROST[2], Season.FROST[3])

local function winter(p: BasePart, material: Enum.Material, name: string?)
	local leafy = material == Enum.Material.LeafyGrass
	if not leafy and material ~= Enum.Material.Grass then
		return
	end
	local c = p.Color
	if name and Season.FOLIAGE[name] then
		p.Color = c:Lerp(FROST, Season.FROST_AMOUNT)
		return
	end
	local lum = 0.299 * c.R + 0.587 * c.G + 0.114 * c.B
	p.Color = SNOW:Lerp(SNOW_SHADE, math.clamp((0.55 - lum) * 1.5, 0, Season.SNOW_SHADE_MAX))
	p.Material = Enum.Material.Snow
	p:SetAttribute("Grip", Season.GRASS_GRIP)
	p:SetAttribute("Drag", if leafy then Season.LEAFY_DRAG else Season.GRASS_DRAG)
end

local function applyProps(p: BasePart, props: PartProps?)
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if props then
		if props.Color then
			p.Color = props.Color
		end
		if props.Material then
			p.Material = props.Material
		end
		if props.Transparency then
			p.Transparency = props.Transparency
		end
		if props.Reflectance then
			p.Reflectance = props.Reflectance
		end
		if props.CanCollide ~= nil then
			p.CanCollide = props.CanCollide
		end
		if props.CanQuery ~= nil then
			p.CanQuery = props.CanQuery
		end
		if props.CanTouch ~= nil then
			p.CanTouch = props.CanTouch
		end
		if props.CastShadow ~= nil then
			p.CastShadow = props.CastShadow
		end
		if props.CollisionGroup == "CarBarrier" then
			Geometry.carBarrier(p)
		elseif props.CollisionGroup then
			p.CollisionGroup = props.CollisionGroup
		end
		if props.Name then
			p.Name = props.Name
		end
		if Season.Christmas and props.Material then
			winter(p, props.Material, props.Name)
		end
	end
end

-- Anchored block part.
function Geometry.part(parent: Instance?, size: Vector3, cf: CFrame, props: PartProps?): Part
	local p = Instance.new("Part")
	p.Size = size
	p.CFrame = cf
	applyProps(p, props)
	p.Parent = parent
	return p
end

function Geometry.cylinder(parent: Instance?, length: number, diameter: number, cf: CFrame, props: PartProps?): Part
	-- Roblox cylinders run along local X.
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Cylinder
	p.Size = Vector3.new(length, diameter, diameter)
	p.CFrame = cf
	applyProps(p, props)
	p.Parent = parent
	return p
end

function Geometry.ball(parent: Instance?, diameter: number, cf: CFrame, props: PartProps?): Part
	local p = Instance.new("Part")
	p.Shape = Enum.PartType.Ball
	p.Size = Vector3.new(diameter, diameter, diameter)
	p.CFrame = cf
	applyProps(p, props)
	p.Parent = parent
	return p
end

function Geometry.wedge(parent: Instance?, size: Vector3, cf: CFrame, props: PartProps?): WedgePart
	local p = Instance.new("WedgePart")
	p.Size = size
	p.CFrame = cf
	applyProps(p, props)
	p.Parent = parent
	return p
end

-- Exact triangle a,b,c using two WedgeParts. The solid is extruded `thickness` studs
-- *below* the triangle (relative to world up), so the top face lies exactly on a-b-c.
function Geometry.triangle(
	parent: Instance?,
	a: Vector3,
	b: Vector3,
	c: Vector3,
	thickness: number,
	props: PartProps?
): (WedgePart?, WedgePart?)
	local ab, ac, bc = b - a, c - a, c - b
	local abd, acd, bcd = ab:Dot(ab), ac:Dot(ac), bc:Dot(bc)
	if abd > acd and abd > bcd then
		c, a = a, c
	elseif acd > bcd and acd > abd then
		a, b = b, a
	end
	ab, ac, bc = b - a, c - a, c - b
	local n = ac:Cross(ab)
	if n.Magnitude < 1e-6 or bc.Magnitude < 1e-6 then
		return nil, nil -- degenerate
	end
	local right = n.Unit
	local up = bc:Cross(right).Unit
	local back = bc.Unit
	local height = math.abs(ab:Dot(up))
	local worldUpNormal = if right.Y >= 0 then right else -right
	local shift = -worldUpNormal * (thickness / 2)

	local d1 = math.abs(ab:Dot(back))
	local d2 = math.abs(ac:Dot(back))
	local w1, w2
	if height > 1e-3 and d1 > 1e-3 then
		w1 = Geometry.wedge(
			parent,
			Vector3.new(thickness, height, d1),
			CFrame.fromMatrix((a + b) / 2 + shift, right, up, back),
			props
		)
	end
	if height > 1e-3 and d2 > 1e-3 then
		w2 = Geometry.wedge(
			parent,
			Vector3.new(thickness, height, d2),
			CFrame.fromMatrix((a + c) / 2 + shift, -right, up, -back),
			props
		)
	end
	return w1, w2
end

-- Single WedgePart for a right triangle (right angle at q, legs to a and b), extruded
-- `thickness` below its plane along the plane normal that points up.
function Geometry.rightWedge(parent: Instance?, q: Vector3, a: Vector3, b: Vector3, thickness: number, props: PartProps?): WedgePart?
	local yv, zv = a - q, q - b
	local h, d = yv.Magnitude, zv.Magnitude
	if h < 1e-3 or d < 1e-3 then
		return nil
	end
	local Y, Z = yv.Unit, zv.Unit
	local X = Y:Cross(Z)
	local up = if X.Y >= 0 then X else -X
	local w = Instance.new("WedgePart")
	w.Size = Vector3.new(thickness, h, d)
	w.CFrame = CFrame.fromMatrix(q + Y * (h / 2) - Z * (d / 2) - up * (thickness / 2), X, Y, Z)
	applyProps(w, props)
	w.Parent = parent
	return w
end

local function isRect(p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3): boolean
	local e1, e2 = p2 - p1, p4 - p1
	return e1.Magnitude > 1e-4 and e2.Magnitude > 1e-4 and math.abs(e1.Unit:Dot(e2.Unit)) < 1e-3 and (p1 + e1 + e2 - p3).Magnitude < 1e-3
end

-- Quad with corners in order (p1,p2,p3,p4 around the loop). Rectangles become one Part,
-- isosceles-style trapezoids one Part + two wedges, anything else two exact triangles.
-- Extruded `thickness` below the top face.
function Geometry.quad(parent: Instance?, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, thickness: number, props: PartProps?)
	-- trapezoid with p1->p4 parallel to p2->p3 (strip segments on an arc)
	local L, M = p4 - p1, p3 - p2
	if not isRect(p1, p2, p3, p4) and L.Magnitude > 1e-3 and M.Magnitude > 1e-3 and L.Unit:Dot(M.Unit) > 0.99999 then
		local q1, q2, q3, q4 = p1, p2, p3, p4
		if M.Magnitude > L.Magnitude then -- make (q1,q4) the longer side
			q1, q2, q3, q4 = p2, p1, p4, p3
		end
		local u = (q4 - q1).Unit
		local s2, s3, a = (q2 - q1):Dot(u), (q3 - q1):Dot(u), (q4 - q1).Magnitude
		if s2 >= -1e-4 and s3 <= a + 1e-4 then
			local A = q1 + u * s2
			local D = q1 + u * s3
			Geometry.rect(parent, A, q2, q3, D, thickness, props)
			Geometry.rightWedge(parent, A, q2, q1, thickness, props)
			Geometry.rightWedge(parent, D, q3, q4, thickness, props)
			return
		end
	end
	if isRect(p1, p2, p3, p4) then
		Geometry.rect(parent, p1, p2, p3, p4, thickness, props)
		return
	end
	Geometry.triangle(parent, p1, p2, p3, thickness, props)
	Geometry.triangle(parent, p1, p3, p4, thickness, props)
end

-- One Part for a (near-)rectangle p1..p4; top face on the rectangle, extruded downward.
function Geometry.rect(parent: Instance?, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, thickness: number, props: PartProps?): Part
	local e1, e2 = p2 - p1, p4 - p1
	local l1, l2 = e1.Magnitude, e2.Magnitude
	local p = Instance.new("Part")
	do
		local x, z = e1.Unit, e2.Unit
		local up = z:Cross(x)
		if up.Y < 0 then
			up = -up
			z = -z
		end
		local centre = (p1 + p3) / 2 - up * (thickness / 2)
		p.Size = Vector3.new(l1, thickness, l2)
		p.CFrame = CFrame.fromMatrix(centre, x, up, z)
		applyProps(p, props)
		p.Parent = parent
	end
	return p
end

-- Ribbon along a list of frames between lateral offsets [inner, outer] (studs from centreline, + = right).
-- `frames` items need .position and .right. Closed loop when `closed` is true.
function Geometry.ribbon(
	parent: Instance?,
	frames: { any },
	offsetA: number,
	offsetB: number,
	height: number,
	thickness: number,
	props: PartProps?,
	closed: boolean?,
	fromIndex: number?,
	toIndex: number?
)
	local n = #frames
	local i0 = fromIndex or 1
	local i1 = toIndex or (if closed then n else n - 1)
	local lift = Vector3.new(0, height, 0)
	for i = i0, i1 do
		local f1 = frames[((i - 1) % n) + 1]
		local f2 = frames[(i % n) + 1]
		local a1 = f1.position + f1.right * offsetA + lift
		local b1 = f1.position + f1.right * offsetB + lift
		local a2 = f2.position + f2.right * offsetA + lift
		local b2 = f2.position + f2.right * offsetB + lift
		Geometry.quad(parent, a1, b1, b2, a2, thickness, props)
	end
end

-- A block oriented along a frame (centre at frame position + lateral offset).
function Geometry.alongFrame(frame: any, lateral: number, height: number): CFrame
	local pos = frame.position + frame.right * lateral + Vector3.new(0, height, 0)
	return CFrame.lookAt(pos, pos + frame.forward, Vector3.yAxis)
end

return Geometry
