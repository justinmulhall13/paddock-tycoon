--!strict
-- Minimal Roblox shim for running shared physics code under plain `luau`.
--
-- * Vector3 / CFrame: the subset VehiclePhysics uses (.X .Y .Z .Magnitude .Unit :Dot :Cross
--   + - * / unary-, .Position .RightVector .UpVector .LookVector :VectorToWorldSpace
--   :VectorToObjectSpace :PointToWorldSpace :PointToObjectSpace * CFrame.new CFrame.Angles
--   CFrame.fromMatrix), plus a few helpers the harness needs.
-- * RigidBody: a 6-DOF box integrated like Roblox does it: constant force/torque over a frame,
--   stepped at 240 Hz (semi-implicit Euler on linear and angular momentum), with inelastic
--   impulse contacts for the box corners against the ground plane (friction 0.2, Elasticity 0,
--   like the Chassis part).
-- * flatGround: a Cast function for a flat plane at y = 0 (sphere sweep, ray fallback when the
--   sphere starts inside, matching the DriveController contract).
--
-- install(fn) injects Vector3/CFrame into the environment of the module that owns `fn`
-- (modules required by the CLI get their own sandboxed globals table). The module must not
-- touch Vector3/CFrame at load time, only inside functions.

-- selene: allow(incorrect_standard_library_use)
local Shim = {}

------------------------------------------------------------------------------------------------
-- Vector3

local V3 = {}
local V3mt: any = {}
local methods: any = {}

local function v3(x: number, y: number, z: number): any
	return setmetatable({ X = x, Y = y, Z = z }, V3mt)
end

V3mt.__index = function(t: any, k: string): any
	if k == "Magnitude" then
		return math.sqrt(t.X * t.X + t.Y * t.Y + t.Z * t.Z)
	elseif k == "Unit" then
		local m = math.sqrt(t.X * t.X + t.Y * t.Y + t.Z * t.Z)
		if m == 0 then
			return v3(0 / 0, 0 / 0, 0 / 0) -- Roblox returns NaN for the zero vector too
		end
		return v3(t.X / m, t.Y / m, t.Z / m)
	end
	return methods[k]
end
V3mt.__add = function(a: any, b: any): any
	return v3(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
V3mt.__sub = function(a: any, b: any): any
	return v3(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
V3mt.__mul = function(a: any, b: any): any
	if type(a) == "number" then
		return v3(a * b.X, a * b.Y, a * b.Z)
	elseif type(b) == "number" then
		return v3(a.X * b, a.Y * b, a.Z * b)
	end
	return v3(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
V3mt.__div = function(a: any, b: any): any
	if type(b) == "number" then
		return v3(a.X / b, a.Y / b, a.Z / b)
	end
	return v3(a.X / b.X, a.Y / b.Y, a.Z / b.Z)
end
V3mt.__unm = function(a: any): any
	return v3(-a.X, -a.Y, -a.Z)
end
V3mt.__eq = function(a: any, b: any): boolean
	return a.X == b.X and a.Y == b.Y and a.Z == b.Z
end
V3mt.__tostring = function(a: any): string
	return string.format("%.4f, %.4f, %.4f", a.X, a.Y, a.Z)
end
function methods.Dot(a: any, b: any): number
	return a.X * b.X + a.Y * b.Y + a.Z * b.Z
end
function methods.Cross(a: any, b: any): any
	return v3(a.Y * b.Z - a.Z * b.Y, a.Z * b.X - a.X * b.Z, a.X * b.Y - a.Y * b.X)
end
function methods.Lerp(a: any, b: any, t: number): any
	return v3(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t, a.Z + (b.Z - a.Z) * t)
end

function V3.new(x: number?, y: number?, z: number?): any
	return v3(x or 0, y or 0, z or 0)
end
V3.zero = v3(0, 0, 0)
V3.one = v3(1, 1, 1)
V3.xAxis = v3(1, 0, 0)
V3.yAxis = v3(0, 1, 0)
V3.zAxis = v3(0, 0, 1)

Shim.Vector3 = V3

------------------------------------------------------------------------------------------------
-- CFrame (position + row-major rotation matrix R00..R22, like CFrame:GetComponents())

local CF = {}
local CFmt: any = {}
local cfMethods: any = {}

local function cf(x, y, z, r00, r01, r02, r10, r11, r12, r20, r21, r22): any
	return setmetatable({
		X = x,
		Y = y,
		Z = z,
		R00 = r00,
		R01 = r01,
		R02 = r02,
		R10 = r10,
		R11 = r11,
		R12 = r12,
		R20 = r20,
		R21 = r21,
		R22 = r22,
	}, CFmt)
end

CFmt.__index = function(t: any, k: string): any
	if k == "Position" or k == "p" then
		return v3(t.X, t.Y, t.Z)
	elseif k == "RightVector" or k == "XVector" then
		return v3(t.R00, t.R10, t.R20)
	elseif k == "UpVector" or k == "YVector" then
		return v3(t.R01, t.R11, t.R21)
	elseif k == "LookVector" then
		return v3(-t.R02, -t.R12, -t.R22)
	elseif k == "ZVector" then
		return v3(t.R02, t.R12, t.R22)
	elseif k == "Rotation" then
		return cf(0, 0, 0, t.R00, t.R01, t.R02, t.R10, t.R11, t.R12, t.R20, t.R21, t.R22)
	end
	return cfMethods[k]
end

function cfMethods.VectorToWorldSpace(c: any, v: any): any
	return v3(
		c.R00 * v.X + c.R01 * v.Y + c.R02 * v.Z,
		c.R10 * v.X + c.R11 * v.Y + c.R12 * v.Z,
		c.R20 * v.X + c.R21 * v.Y + c.R22 * v.Z
	)
end
function cfMethods.VectorToObjectSpace(c: any, v: any): any
	return v3(
		c.R00 * v.X + c.R10 * v.Y + c.R20 * v.Z,
		c.R01 * v.X + c.R11 * v.Y + c.R21 * v.Z,
		c.R02 * v.X + c.R12 * v.Y + c.R22 * v.Z
	)
end
function cfMethods.PointToWorldSpace(c: any, v: any): any
	return v3(
		c.X + c.R00 * v.X + c.R01 * v.Y + c.R02 * v.Z,
		c.Y + c.R10 * v.X + c.R11 * v.Y + c.R12 * v.Z,
		c.Z + c.R20 * v.X + c.R21 * v.Y + c.R22 * v.Z
	)
end
function cfMethods.PointToObjectSpace(c: any, v: any): any
	local dx, dy, dz = v.X - c.X, v.Y - c.Y, v.Z - c.Z
	return v3(
		c.R00 * dx + c.R10 * dy + c.R20 * dz,
		c.R01 * dx + c.R11 * dy + c.R21 * dz,
		c.R02 * dx + c.R12 * dy + c.R22 * dz
	)
end
function cfMethods.Inverse(c: any): any
	local x = -(c.R00 * c.X + c.R10 * c.Y + c.R20 * c.Z)
	local y = -(c.R01 * c.X + c.R11 * c.Y + c.R21 * c.Z)
	local z = -(c.R02 * c.X + c.R12 * c.Y + c.R22 * c.Z)
	return cf(x, y, z, c.R00, c.R10, c.R20, c.R01, c.R11, c.R21, c.R02, c.R12, c.R22)
end
function cfMethods.GetComponents(c: any): ...number
	return c.X, c.Y, c.Z, c.R00, c.R01, c.R02, c.R10, c.R11, c.R12, c.R20, c.R21, c.R22
end

CFmt.__mul = function(a: any, b: any): any
	if getmetatable(b) == V3mt then
		return cfMethods.PointToWorldSpace(a, b)
	end
	return cf(
		a.X + a.R00 * b.X + a.R01 * b.Y + a.R02 * b.Z,
		a.Y + a.R10 * b.X + a.R11 * b.Y + a.R12 * b.Z,
		a.Z + a.R20 * b.X + a.R21 * b.Y + a.R22 * b.Z,
		a.R00 * b.R00 + a.R01 * b.R10 + a.R02 * b.R20,
		a.R00 * b.R01 + a.R01 * b.R11 + a.R02 * b.R21,
		a.R00 * b.R02 + a.R01 * b.R12 + a.R02 * b.R22,
		a.R10 * b.R00 + a.R11 * b.R10 + a.R12 * b.R20,
		a.R10 * b.R01 + a.R11 * b.R11 + a.R12 * b.R21,
		a.R10 * b.R02 + a.R11 * b.R12 + a.R12 * b.R22,
		a.R20 * b.R00 + a.R21 * b.R10 + a.R22 * b.R20,
		a.R20 * b.R01 + a.R21 * b.R11 + a.R22 * b.R21,
		a.R20 * b.R02 + a.R21 * b.R12 + a.R22 * b.R22
	)
end
CFmt.__add = function(a: any, b: any): any
	return cf(a.X + b.X, a.Y + b.Y, a.Z + b.Z, a.R00, a.R01, a.R02, a.R10, a.R11, a.R12, a.R20, a.R21, a.R22)
end
CFmt.__tostring = function(c: any): string
	return string.format("CFrame(%.3f, %.3f, %.3f)", c.X, c.Y, c.Z)
end

-- CFrame.new(), CFrame.new(x, y, z), CFrame.new(pos), CFrame.new(x, y, z, r00..r22)
function CF.new(a: any?, b: any?, c: any?, ...: number): any
	if a == nil then
		return cf(0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1)
	end
	if type(a) ~= "number" then
		return cf(a.X, a.Y, a.Z, 1, 0, 0, 0, 1, 0, 0, 0, 1)
	end
	local r = { ... }
	if #r == 9 then
		return cf(a, b, c, r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9])
	end
	return cf(a, b :: number, c :: number, 1, 0, 0, 0, 1, 0, 0, 0, 1)
end

local function rx(a: number): any
	local c, s = math.cos(a), math.sin(a)
	return cf(0, 0, 0, 1, 0, 0, 0, c, -s, 0, s, c)
end
local function ry(a: number): any
	local c, s = math.cos(a), math.sin(a)
	return cf(0, 0, 0, c, 0, s, 0, 1, 0, -s, 0, c)
end
local function rz(a: number): any
	local c, s = math.cos(a), math.sin(a)
	return cf(0, 0, 0, c, -s, 0, s, c, 0, 0, 0, 1)
end

-- Roblox: CFrame.Angles(x, y, z) = Rx * Ry * Rz
function CF.Angles(x: number, y: number, z: number): any
	return rx(x) * ry(y) * rz(z)
end

function CF.fromMatrix(pos: any, vx: any, vy: any, vz: any?): any
	local z = vz or methods.Cross(vx, vy)
	return cf(pos.X, pos.Y, pos.Z, vx.X, vy.X, z.X, vx.Y, vy.Y, z.Y, vx.Z, vy.Z, z.Z)
end

function CF.lookAt(pos: any, target: any, up: any?): any
	local look = (target - pos).Unit
	local u = up or V3.yAxis
	local right = methods.Cross(look, u).Unit
	local trueUp = methods.Cross(right, look)
	return CF.fromMatrix(pos, right, trueUp, -look)
end

function CF.fromAxisAngle(axis: any, angle: number): any
	local a = axis.Unit
	local c, s = math.cos(angle), math.sin(angle)
	local t = 1 - c
	local x, y, z = a.X, a.Y, a.Z
	return cf(
		0,
		0,
		0,
		t * x * x + c,
		t * x * y - s * z,
		t * x * z + s * y,
		t * x * y + s * z,
		t * y * y + c,
		t * y * z - s * x,
		t * x * z - s * y,
		t * y * z + s * x,
		t * z * z + c
	)
end

Shim.CFrame = CF

-- Make Vector3/CFrame visible as globals inside the module that defined `fn`.
function Shim.install(fn: (...any) -> ...any)
	local env: any = getfenv(fn)
	env.Vector3 = V3
	env.CFrame = CF
end

------------------------------------------------------------------------------------------------
-- Rigid body (box), integrated at a fixed step like Roblox's 240 Hz solver.

export type RigidBody = {
	mass: number,
	size: { number }, -- x, y, z studs
	ib: { number }, -- body-frame principal inertia
	px: number,
	py: number,
	pz: number,
	vx: number,
	vy: number,
	vz: number,
	r: { number }, -- 9, row-major
	lx: number,
	ly: number,
	lz: number, -- angular momentum (world)
	wx: number,
	wy: number,
	wz: number,
	groundY: number,
	friction: number,
	contactForce: number, -- peak corner contact force seen (diagnostic)
	bottomed: number, -- frames with a corner touching the ground
}

local RB = {}
RB.__index = RB

function Shim.rigidBody(size: any, mass: number, at: any): RigidBody
	local sx, sy, sz = size.X, size.Y, size.Z
	local self = setmetatable({
		mass = mass,
		size = { sx, sy, sz },
		ib = { mass * (sy * sy + sz * sz) / 12, mass * (sx * sx + sz * sz) / 12, mass * (sx * sx + sy * sy) / 12 },
		px = at.X,
		py = at.Y,
		pz = at.Z,
		vx = 0,
		vy = 0,
		vz = 0,
		r = { at.R00, at.R01, at.R02, at.R10, at.R11, at.R12, at.R20, at.R21, at.R22 },
		lx = 0,
		ly = 0,
		lz = 0,
		wx = 0,
		wy = 0,
		wz = 0,
		groundY = 0,
		friction = 0.2,
		contactForce = 0,
		bottomed = 0,
	}, RB)
	return (self :: any) :: RigidBody
end

function Shim.cframeOf(b: RigidBody): any
	local r = b.r
	return cf(b.px, b.py, b.pz, r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9])
end

function Shim.setAngularVelocity(b: RigidBody, wx: number, wy: number, wz: number)
	-- L = R Ib R^T w
	local r, ib = b.r, b.ib
	local bx = r[1] * wx + r[4] * wy + r[7] * wz
	local by = r[2] * wx + r[5] * wy + r[8] * wz
	local bz = r[3] * wx + r[6] * wy + r[9] * wz
	bx, by, bz = bx * ib[1], by * ib[2], bz * ib[3]
	b.lx = r[1] * bx + r[2] * by + r[3] * bz
	b.ly = r[4] * bx + r[5] * by + r[6] * bz
	b.lz = r[7] * bx + r[8] * by + r[9] * bz
	b.wx, b.wy, b.wz = wx, wy, wz
end

local function updateOmega(b: RigidBody)
	local r, ib = b.r, b.ib
	local bx = r[1] * b.lx + r[4] * b.ly + r[7] * b.lz
	local by = r[2] * b.lx + r[5] * b.ly + r[8] * b.lz
	local bz = r[3] * b.lx + r[6] * b.ly + r[9] * b.lz
	bx, by, bz = bx / ib[1], by / ib[2], bz / ib[3]
	b.wx = r[1] * bx + r[2] * by + r[3] * bz
	b.wy = r[4] * bx + r[5] * by + r[6] * bz
	b.wz = r[7] * bx + r[8] * by + r[9] * bz
end

local corners = {
	{ -1, -1, -1 },
	{ 1, -1, -1 },
	{ -1, -1, 1 },
	{ 1, -1, 1 },
	{ -1, 1, -1 },
	{ 1, 1, -1 },
	{ -1, 1, 1 },
	{ 1, 1, 1 },
}

-- 1 / effective mass of the body at arm (ox,oy,oz) along the unit direction (dx,dy,dz)
local function invMassAlong(b: RigidBody, ox: number, oy: number, oz: number, dx: number, dy: number, dz: number): number
	local r, ib = b.r, b.ib
	local ax, ay, az = oy * dz - oz * dy, oz * dx - ox * dz, ox * dy - oy * dx
	local qx = r[1] * ax + r[4] * ay + r[7] * az
	local qy = r[2] * ax + r[5] * ay + r[8] * az
	local qz = r[3] * ax + r[6] * ay + r[9] * az
	return 1 / b.mass + qx * qx / ib[1] + qy * qy / ib[2] + qz * qz / ib[3]
end

-- apply the world impulse (jx,jy,jz) at arm (ox,oy,oz) from the centre of mass
local function applyImpulse(b: RigidBody, ox: number, oy: number, oz: number, jx: number, jy: number, jz: number)
	local m = b.mass
	b.vx += jx / m
	b.vy += jy / m
	b.vz += jz / m
	b.lx += oy * jz - oz * jy
	b.ly += oz * jx - ox * jz
	b.lz += ox * jy - oy * jx
	updateOmega(b)
end

-- per-corner scratch for Shim.step (no per-step tables)
local cOx: { number }, cOy: { number }, cOz: { number } = {}, {}, {}
local cBias: { number }, cInvN: { number }, cInvX: { number }, cInvZ: { number } = {}, {}, {}, {}
local cJn: { number }, cJx: { number }, cJz: { number } = {}, {}, {}
local CONTACT_ITERS = 8
local CONTACT_SLOP = 0.005 -- studs of penetration left alone
local CONTACT_BAUMGARTE = 0.2 -- fraction of the remaining penetration removed per step
local CONTACT_MAX_PUSH = 2 -- stud/s: cap on that correction, so it cannot launch the body

-- One physics step of h seconds under world force (fx,fy,fz) and torque (tx,ty,tz), with
-- gravity g studs/s² downward. Semi-implicit Euler: velocities first, then the box corners
-- below the plane y = groundY get inelastic contact impulses (sequential impulses with
-- accumulated clamping, Coulomb friction b.friction, like a rigid solver with the Chassis
-- part's Elasticity 0), then the pose moves. A force-based penalty contact here was explicit
-- and pumped energy in on hard landings (a 20 stud/s drop rebounded at 300 stud/s).
function Shim.step(b: RigidBody, h: number, fx: number, fy: number, fz: number, tx: number, ty: number, tz: number, g: number)
	local m = b.mass
	local r = b.r
	b.vx += fx / m * h
	b.vy += (fy / m - g) * h
	b.vz += fz / m * h
	b.lx += tx * h
	b.ly += ty * h
	b.lz += tz * h
	updateOmega(b)
	-- ground contacts at the box corners
	local hx, hy, hz = b.size[1] * 0.5, b.size[2] * 0.5, b.size[3] * 0.5
	local n = 0
	for _, c in corners do
		local lx, ly, lz = c[1] * hx, c[2] * hy, c[3] * hz
		local ox = r[1] * lx + r[2] * ly + r[3] * lz
		local oy = r[4] * lx + r[5] * ly + r[6] * lz
		local oz = r[7] * lx + r[8] * ly + r[9] * lz
		local depth = b.groundY - (b.py + oy)
		if depth > 0 then
			n += 1
			cOx[n], cOy[n], cOz[n] = ox, oy, oz
			cBias[n] = math.min(CONTACT_MAX_PUSH, math.max(0, depth - CONTACT_SLOP) * CONTACT_BAUMGARTE / h)
			cInvN[n] = invMassAlong(b, ox, oy, oz, 0, 1, 0)
			cInvX[n] = invMassAlong(b, ox, oy, oz, 1, 0, 0)
			cInvZ[n] = invMassAlong(b, ox, oy, oz, 0, 0, 1)
			cJn[n], cJx[n], cJz[n] = 0, 0, 0
		end
	end
	if n > 0 then
		b.bottomed += 1
		local mu = b.friction
		for _ = 1, CONTACT_ITERS do
			for i = 1, n do
				local ox, oy, oz = cOx[i], cOy[i], cOz[i]
				-- normal: drive the corner's vertical velocity to the bias (never pull)
				local cvy = b.vy + (b.wz * ox - b.wx * oz)
				local acc = cJn[i]
				local jn = math.max(0, acc + (cBias[i] - cvy) / cInvN[i])
				cJn[i] = jn
				if jn ~= acc then
					applyImpulse(b, ox, oy, oz, 0, jn - acc, 0)
				end
				-- friction: stop the slip, total impulse inside the Coulomb disc mu * jn
				local cvx = b.vx + (b.wy * oz - b.wz * oy)
				local cvz = b.vz + (b.wx * oy - b.wy * ox)
				local ax, az = cJx[i], cJz[i]
				local jx: number = ax - cvx / cInvX[i]
				local jz: number = az - cvz / cInvZ[i]
				local lim = mu * jn
				local jl = math.sqrt(jx * jx + jz * jz)
				if jl > lim then
					local k = if jl > 0 then lim / jl else 0
					jx, jz = jx * k, jz * k
				end
				cJx[i], cJz[i] = jx, jz
				if jx ~= ax or jz ~= az then
					applyImpulse(b, ox, oy, oz, jx - ax, 0, jz - az)
				end
			end
		end
		for i = 1, n do
			b.contactForce = math.max(b.contactForce, cJn[i] / h)
		end
	end
	b.px += b.vx * h
	b.py += b.vy * h
	b.pz += b.vz * h
	-- rotate: R = Rot(w h) R (Rodrigues)
	local w = math.sqrt(b.wx * b.wx + b.wy * b.wy + b.wz * b.wz)
	local ang = w * h
	if ang > 1e-12 then
		local kx, ky, kz = b.wx / w, b.wy / w, b.wz / w
		local c, s = math.cos(ang), math.sin(ang)
		local t = 1 - c
		local a1, a2, a3 = t * kx * kx + c, t * kx * ky - s * kz, t * kx * kz + s * ky
		local a4, a5, a6 = t * kx * ky + s * kz, t * ky * ky + c, t * ky * kz - s * kx
		local a7, a8, a9 = t * kx * kz - s * ky, t * ky * kz + s * kx, t * kz * kz + c
		local n1 = a1 * r[1] + a2 * r[4] + a3 * r[7]
		local n2 = a1 * r[2] + a2 * r[5] + a3 * r[8]
		local n3 = a1 * r[3] + a2 * r[6] + a3 * r[9]
		local n4 = a4 * r[1] + a5 * r[4] + a6 * r[7]
		local n5 = a4 * r[2] + a5 * r[5] + a6 * r[8]
		local n6 = a4 * r[3] + a5 * r[6] + a6 * r[9]
		local n7 = a7 * r[1] + a8 * r[4] + a9 * r[7]
		local n8 = a7 * r[2] + a8 * r[5] + a9 * r[8]
		local n9 = a7 * r[3] + a8 * r[6] + a9 * r[9]
		-- re-orthonormalise the columns (Gram-Schmidt on X, then Y, Z = X × Y)
		local xl = math.sqrt(n1 * n1 + n4 * n4 + n7 * n7)
		n1, n4, n7 = n1 / xl, n4 / xl, n7 / xl
		local d = n1 * n2 + n4 * n5 + n7 * n8
		n2, n5, n8 = n2 - d * n1, n5 - d * n4, n8 - d * n7
		local yl = math.sqrt(n2 * n2 + n5 * n5 + n8 * n8)
		n2, n5, n8 = n2 / yl, n5 / yl, n8 / yl
		n3 = n4 * n8 - n7 * n5
		n6 = n7 * n2 - n1 * n8
		n9 = n1 * n5 - n4 * n2
		r[1], r[2], r[3], r[4], r[5], r[6], r[7], r[8], r[9] = n1, n2, n3, n4, n5, n6, n7, n8, n9
		updateOmega(b)
	end
end

------------------------------------------------------------------------------------------------
-- Ground cast: flat plane at y = 0. `patches` lets a test put a strip of another surface down.

export type Patch = { x0: number, x1: number, z0: number, z1: number, material: string?, grip: number?, drag: number? }

function Shim.flatGround(patches: { Patch }?): (origin: any, direction: any, radius: number) -> any
	return function(origin: any, direction: any, radius: number): any
		local len = direction.Magnitude
		-- as Roblox: a Spherecast longer than 1,024 studs is an error, not a miss
		if len > 1024 then
			error(string.format("Attempt to shapecast with distance %f. The maximum distance is 1024.", len), 2)
		end
		if len <= 0 then
			return nil
		end
		local dy = direction.Y / len
		if dy > -1e-6 then
			return nil
		end
		-- sphere centre touches the plane when its height equals the radius
		local t = (origin.Y - radius) / -dy
		if t > len then
			return nil
		end
		if t < 0 then
			-- started inside: ray fallback from the centre, cast len + radius like DriveController,
			-- distance reported as (ray distance - radius), which may be negative
			local tr = origin.Y / -dy
			if tr > len + radius then
				return nil
			end
			t = tr - radius
		end
		local cx = origin.X + direction.X / len * t
		local cz = origin.Z + direction.Z / len * t
		local hit = {
			position = v3(cx, 0, cz),
			normal = v3(0, 1, 0),
			distance = t,
			material = "Asphalt",
			grip = nil :: number?,
			drag = nil :: number?,
		}
		if patches then
			for _, p in patches do
				if cx >= p.x0 and cx <= p.x1 and cz >= p.z0 and cz <= p.z1 then
					hit.material = p.material or hit.material
					hit.grip = p.grip
					hit.drag = p.drag
					break
				end
			end
		end
		return hit
	end
end

return Shim
