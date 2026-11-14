--!strict
-- Procedural geometry helpers: exact triangles/quads from WedgeParts, quick part factory.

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

local function applyProps(p: BasePart, props: PartProps?)
	p.Anchored = true
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	if props then
		if props.Color then p.Color = props.Color end
		if props.Material then p.Material = props.Material end
		if props.Transparency then p.Transparency = props.Transparency end
		if props.Reflectance then p.Reflectance = props.Reflectance end
		if props.CanCollide ~= nil then p.CanCollide = props.CanCollide end
		if props.CanQuery ~= nil then p.CanQuery = props.CanQuery end
		if props.CanTouch ~= nil then p.CanTouch = props.CanTouch end
		if props.CastShadow ~= nil then p.CastShadow = props.CastShadow end
		if props.CollisionGroup then p.CollisionGroup = props.CollisionGroup end
		if props.Name then p.Name = props.Name end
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

-- Quad with corners in order (p1,p2,p3,p4 around the loop).
function Geometry.quad(parent: Instance?, p1: Vector3, p2: Vector3, p3: Vector3, p4: Vector3, thickness: number, props: PartProps?)
	Geometry.triangle(parent, p1, p2, p3, thickness, props)
	Geometry.triangle(parent, p1, p3, p4, thickness, props)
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
