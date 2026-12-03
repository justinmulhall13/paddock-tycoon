--!nocheck
-- The Apex Hypercar's wheels at full lock clear its body (CLAUDE.md: no clipping). It steers all
-- four wheels with Ackermann (VehicleSpecs.rearSteer / wheelSteer): at a crawl the inside front
-- wheel turns about 52 degrees and the inside rear about 36, so a steered tyre reaches much further
-- in towards the centre tub than a straight one. Builds the car the way the game does
-- (BodyKit.build, on the mocked Roblox runtime), turns each wheel model about its vertical axis by
-- the angle VehiclePhysics gives it at full lock, left and right, and samples points over every
-- visible wheel part (tyre, rim, lugs: their caps and round faces). No sample may sit more than
-- PEN studs inside any visible body part (boxes, the lofts' wedges, rods, balls). Also checks the
-- straight-ahead car the same way, so the test is not passing on an empty model. Run from the repo
-- root:
--   python3 tools/lib/islandbundle.py tools/test_wheel_clearance.luau && luau build/test_wheel_clearance.luau
-- Exits non-zero on any failure.
local VehicleSpecs = REQ("src/shared/Vehicle/VehicleSpecs")
local BodyKit = REQ("src/shared/Vehicle/BodyKit")

local PEN = 0.02 -- studs: deeper than this inside a body part is a clip

local failures = 0
local function fail(fmt, ...)
	failures += 1
	if failures <= 40 then
		print("FAIL  " .. string.format(fmt, ...))
	end
end

local function isWheel(inst, model)
	local a = inst.Parent
	while a and a ~= model do
		if a:IsA("Model") and string.sub(a.Name, 1, 6) == "Wheel_" then
			return a
		end
		a = a.Parent
	end
	return nil
end

-- how far inside the part p (local point l) lies: > 0 inside, by the smallest distance to a face
local function depth(part, w)
	local l = part.CFrame:PointToObjectSpace(w)
	local s = part.Size
	local hx, hy, hz = s.X / 2, s.Y / 2, s.Z / 2
	local dx, dy, dz = hx - math.abs(l.X), hy - math.abs(l.Y), hz - math.abs(l.Z)
	if part:IsA("WedgePart") then
		-- a Roblox wedge (BodyKit tri): full height at +Z, its slope down to the bottom edge at -Z
		local n = Vector3.new(0, 1 / s.Y, 1 / s.Z)
		local slope = (l.Z / s.Z - l.Y / s.Y) / n.Magnitude
		return math.min(dx, dy, dz, slope)
	end
	local shape = part.Shape
	if shape == Enum.PartType.Cylinder then
		local r = math.min(s.Y, s.Z) / 2
		return math.min(dx, r - math.sqrt(l.Y * l.Y + l.Z * l.Z))
	elseif shape == Enum.PartType.Ball then
		return math.min(s.X, s.Y, s.Z) / 2 - l.Magnitude
	end
	return math.min(dx, dy, dz)
end

-- sample points over a cylinder part (axis = its X): both caps and the round face
local function cylPoints(part, out)
	local cf, s = part.CFrame, part.Size
	local half, r = s.X / 2, math.min(s.Y, s.Z) / 2
	for i = 0, 6 do
		local x = -half + 2 * half * i / 6
		for k = 0, 47 do
			local a = k / 48 * 2 * math.pi
			table.insert(out, cf:PointToWorldSpace(Vector3.new(x, math.sin(a) * r, math.cos(a) * r)))
		end
	end
	for _, x in { -half, half } do
		for _, f in { 0.3, 0.6, 0.85 } do
			for k = 0, 23 do
				local a = k / 24 * 2 * math.pi
				table.insert(out, cf:PointToWorldSpace(Vector3.new(x, math.sin(a) * r * f, math.cos(a) * r * f)))
			end
		end
	end
end

local function boxPoints(part, out)
	local cf, s = part.CFrame, part.Size
	for _, x in { -1, 0, 1 } do
		for _, y in { -1, 0, 1 } do
			for _, z in { -1, 0, 1 } do
				table.insert(out, cf:PointToWorldSpace(Vector3.new(x * s.X / 2, y * s.Y / 2, z * s.Z / 2)))
			end
		end
	end
end

local function check(id)
	local model = BodyKit.build(id)
	local body, wheels = {}, {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < 1 then
			local w = isWheel(d, model)
			if w then
				wheels[w] = wheels[w] or {}
				table.insert(wheels[w], d)
			else
				table.insert(body, d)
			end
		end
	end
	local nWheels = 0
	for _ in wheels do
		nWheels += 1
	end
	if nWheels ~= 4 or #body < 20 then
		fail("%s: built %d wheels and %d body parts", id, nWheels, #body)
		return
	end
	local spec = VehicleSpecs.get(id)
	local zs = {}
	for w, parts in wheels do
		zs[w] = parts[1].Position.Z
		for _, p in parts do
			if p.Name == "Tyre" then
				zs[w] = p.Position.Z
			end
		end
	end
	local zMin, zMax = math.huge, -math.huge
	for _, z in zs do
		zMin, zMax = math.min(zMin, z), math.max(zMax, z)
	end
	local wbStuds = zMax - zMin
	local maxInner = 0
	for _, dir in { 0, 1, -1 } do
		local front = dir * math.rad(spec.steering.lockDeg)
		local rear = VehicleSpecs.rearSteer(spec, front, 0)
		local k = (math.tan(front) - math.tan(rear)) / wbStuds
		for w, parts in wheels do
			local tyre
			for _, p in parts do
				if p.Name == "Tyre" then
					tyre = p
				end
			end
			if not tyre then
				fail("%s: %s has no Tyre", id, w.Name)
				continue
			end
			local c = tyre.Position
			local isFront = c.Z < (zMin + zMax) / 2
			local axle = if isFront then front else rear
			local a = if spec.steering.rear then VehicleSpecs.wheelSteer(axle, c.X, k) elseif isFront then front else 0
			maxInner = math.max(maxInner, math.abs(a))
			-- VehiclePhysics turns the wheel by -a about +Y (Roblox: + turns the front to the left)
			local turn = CFrame.new(c) * CFrame.Angles(0, -a, 0) * CFrame.new(-c)
			local pts = {}
			for _, p in parts do
				if p.Shape == Enum.PartType.Cylinder then
					cylPoints(p, pts)
				else
					boxPoints(p, pts)
				end
			end
			-- only the body parts within reach of the turned wheel
			local reach = 0
			for _, pt in pts do
				reach = math.max(reach, (pt - c).Magnitude)
			end
			local near = {}
			for _, b in body do
				if (b.Position - c).Magnitude <= reach + b.Size.Magnitude / 2 then
					table.insert(near, b)
				end
			end
			local worst, worstPart, worstAt = 0, nil, nil
			for _, pt in pts do
				local q = turn:PointToWorldSpace(pt)
				for _, b in near do
					local dd = depth(b, q)
					if dd > worst then
						worst, worstPart, worstAt = dd, b, q
					end
				end
			end
			if worst > PEN then
				fail(
					"%s: %s at %.1f degrees (%s lock) reaches %.2f studs into the body part %s at (%.2f, %.2f, %.2f)",
					id,
					w.Name,
					math.deg(a),
					if dir == 0 then "no" elseif dir > 0 then "right" else "left",
					worst,
					worstPart.Name,
					worstAt.X,
					worstAt.Y,
					worstAt.Z
				)
			end
		end
	end
	print(string.format("%s: %d body parts, inside wheel at full lock %.1f degrees", id, #body, math.deg(maxInner)))
end

check("Hypercar")

if failures > 0 then
	error(string.format("test_wheel_clearance: %d failures", failures))
end
print("test_wheel_clearance: ok")
