--!strict
-- Procedural bicycle riding pose for a seated avatar: hips on the saddle, hands on the grips, feet
-- on the pedals, the legs turning with the cranks. No animation assets: every frame the client
-- writes Transform on the rider's joints after the Animator has stepped (RunService.PreSimulation;
-- Transform is never replicated, so every client poses every nearby rider itself). VehicleFX owns
-- the timing; this module is the pose maths.
--
-- Joints: classic rigs join their parts with Motor6Ds; places with the upgraded avatar joints use
-- kinematic AnimationConstraints (Attachment0/1 instead of C0/C1) under the same names. Both are
-- read here. An AnimationConstraint only takes a Transform written between the Animator step and
-- the physics step (a write in PreRender is overwritten before the solver places the parts), so
-- the pose must be written in PreSimulation; that works for Motor6Ds too.
--
-- Space: everything is solved in BodyRoot space (the bike body's root part: X right, Y up, Z back,
-- the lean already applied), so the rider leans with the bike. The rider's HumanoidRootPart stays
-- where the Seat weld holds it; the Root joint's Transform carries the pelvis to the saddle, so
-- the HRP offset never shows.
--
-- Rigs: R15 gets the full pose (pelvis and chest pitch, two-bone IK legs with ankling, two-bone IK
-- arms to the grips, head up to look ahead, a little sway when pedalling hard). R6 gets a minimal
-- one (torso pitch, straight legs aimed at the pedals, straight arms to the grips). Joint offsets
-- and limb lengths are measured from the avatar's own joints at bind time, so scaled avatars and
-- Rthro proportions work too.
--
-- A joint places Part1 = Part0 * C0 * Transform * C1:Inverse() (an AnimationConstraint's C0 and C1
-- are its attachments' frames), so the Transform that puts Part1 at a wanted frame P1 under a
-- parent at P0 is C0:Inverse() * P0:Inverse() * P1 * C1.

local RiderRig = {}

-- Bike points in BodyRoot space (VehicleFX reads them from the BodyKit template attachments).
export type Geometry = {
	saddle: Vector3, -- saddle top, where the rider sits
	barL: Vector3, -- left grip centre
	barR: Vector3,
	crank: Vector3, -- crank axle
	crankRadius: number,
	pedalHalf: number, -- pedal centre distance from the centreline
	pedalTop: number, -- pedal top above its centre
}

export type Joint = {
	inst: Instance, -- the Motor6D or AnimationConstraint
	m6: Motor6D?, -- set for a Motor6D
	ac: AnimationConstraint?, -- set for an AnimationConstraint
	part0: BasePart,
	part1: BasePart,
	c0: CFrame,
	c1: CFrame,
}

type Limb = {
	side: number, -- -1 left, +1 right
	a: Joint, -- hip / shoulder (Part0 = the torso)
	b: Joint?, -- knee / elbow (R15)
	c: Joint?, -- ankle / wrist (R15)
	l1: number, -- upper segment length (R6: the whole limb)
	l2: number,
	bone1: Vector3, -- upper segment, joint a to joint b, in the upper part's space
	bone2: Vector3, -- lower segment, joint b to joint c, in the lower part's space
	tip: Vector3, -- R15 legs: ankle relative to the ball of the foot (foot space); arms: wrist to hand centre
	footSize: Vector3,
}

export type Rig = {
	character: Model,
	hrp: BasePart,
	r15: boolean,
	geom: Geometry,
	root: Joint,
	waist: Joint?,
	neck: Joint?,
	hipCenter: Vector3, -- between the hip joints, in pelvis (LowerTorso / R6 Torso) space
	legs: { Limb },
	arms: { Limb },
	hipLift: number, -- hip centre above the saddle top (after the reach solve)
	alpha: number, -- torso pitch, radians forward
	motors: { Joint }, -- every joint this rig writes
}

local EPS = 1e-4
local X_AXIS = Vector3.xAxis
local LEG_REACH = 0.97 -- longest hip-ankle stretch as a share of the leg length
local ARM_REACH = 0.9 -- shoulder-wrist distance the torso pitch aims for
local SWAY = 0.045 -- radians of roll at full effort
local MAX_ALPHA = 1.25

local function joint(m: Instance?): Joint?
	if not m then
		return nil
	end
	if m:IsA("Motor6D") then
		local p0, p1 = m.Part0, m.Part1
		if p0 and p1 then
			return { inst = m, m6 = m, ac = nil, part0 = p0, part1 = p1, c0 = m.C0, c1 = m.C1 }
		end
	elseif m:IsA("AnimationConstraint") then
		local a0, a1 = m.Attachment0, m.Attachment1
		local p0 = if a0 then a0.Parent else nil
		local p1 = if a1 then a1.Parent else nil
		if a0 and a1 and p0 and p1 and p0:IsA("BasePart") and p1:IsA("BasePart") then
			return { inst = m, m6 = nil, ac = m, part0 = p0, part1 = p1, c0 = a0.CFrame, c1 = a1.CFrame }
		end
	end
	return nil
end

-- The joint `name` inside the character part `part` (where Roblox rigs keep them).
local function find(char: Model, part: string, name: string): Joint?
	local p = char:FindFirstChild(part)
	return joint(if p then p:FindFirstChild(name) else nil)
end

local function setT(j: Joint, cf: CFrame)
	local m6 = j.m6
	if m6 then
		m6.Transform = cf
	else
		local ac = j.ac
		if ac then
			ac.Transform = cf
		end
	end
end

local function getT(j: Joint): CFrame
	local m6 = j.m6
	if m6 then
		return m6.Transform
	end
	local ac = j.ac
	return if ac then ac.Transform else CFrame.identity
end

RiderRig.setTransform = setT
RiderRig.getTransform = getT

-- The rider's root joint (R15 LowerTorso.Root, R6 HumanoidRootPart.RootJoint), Motor6D or
-- AnimationConstraint; VehicleFX leans it with the bike when the full rig cannot bind.
function RiderRig.rootJoint(character: Model): Joint?
	return find(character, "LowerTorso", "Root") or find(character, "HumanoidRootPart", "RootJoint")
end

-- True while the joint is still in the character with both of its parts.
function RiderRig.jointAlive(j: Joint): boolean
	return j.inst.Parent ~= nil and j.part0.Parent ~= nil and j.part1.Parent ~= nil
end

-- Rotation taking a part's local bone direction onto world direction u, with the part's local X
-- turned onto the hinge axis (both made orthogonal to the bone).
local function aim(bone: Vector3, u: Vector3, hinge: Vector3): CFrame
	local yl = -bone.Unit
	local xl = X_AXIS - yl * X_AXIS:Dot(yl)
	if xl.Magnitude < EPS then
		xl = Vector3.zAxis
	end
	xl = xl.Unit
	local zl = xl:Cross(yl)
	local yw = -u
	local xw = hinge - yw * hinge:Dot(yw)
	if xw.Magnitude < EPS then
		xw = X_AXIS - yw * X_AXIS:Dot(yw)
		if xw.Magnitude < EPS then
			xw = Vector3.zAxis
		end
	end
	xw = xw.Unit
	local zw = xw:Cross(yw)
	local fw = CFrame.fromMatrix(Vector3.zero, xw, yw, zw)
	local fl = CFrame.fromMatrix(Vector3.zero, xl, yl, zl)
	return fw * fl:Inverse()
end

-- A part frame with rotation rot whose local point `localPt` lands on world point `at`.
local function place(rot: CFrame, localPt: Vector3, at: Vector3): CFrame
	return CFrame.new(at - rot:VectorToWorldSpace(localPt)) * rot
end

-- Two-bone IK from a towards t: the middle joint (bent towards hint), the reachable end point,
-- the base direction and the bend direction.
local function solve2(a: Vector3, t: Vector3, l1: number, l2: number, hint: Vector3): (Vector3, Vector3, Vector3, Vector3)
	local d = t - a
	local dist = d.Magnitude
	local dir = if dist > EPS then d / dist else Vector3.new(0, -1, 0)
	dist = math.clamp(dist, math.abs(l1 - l2) + 1e-3, (l1 + l2) * 0.999)
	local x = (l1 * l1 - l2 * l2 + dist * dist) / (2 * dist)
	local h = math.sqrt(math.max(0, l1 * l1 - x * x))
	local perp = hint - dir * hint:Dot(dir)
	if perp.Magnitude < EPS then
		perp = Vector3.new(0, 0, -1) - dir * -dir.Z
	end
	perp = perp.Unit
	return a + dir * x + perp * h, a + dir * dist, dir, perp
end

local function transformFor(j: Joint, p0: CFrame, p1: CFrame): CFrame
	return j.c0:Inverse() * p0:Inverse() * p1 * j.c1
end

local function pedalAngle(theta: number, side: number): number
	return if side > 0 then theta else theta + math.pi
end

-- Ball-of-the-foot point on top of this side's pedal at crank angle theta.
local function pedalPoint(rig: Rig, side: number, theta: number): Vector3
	local g = rig.geom
	local a = pedalAngle(theta, side)
	return g.crank + Vector3.new(side * g.pedalHalf, g.crankRadius * math.cos(a) + g.pedalTop, -g.crankRadius * math.sin(a))
end

local function footPitch(theta: number, side: number): number
	-- heel drops over the front of the stroke, toe drops at the back
	return -0.15 + 0.2 * math.sin(pedalAngle(theta, side))
end

------------------------------------------------------------------------------------------------
-- torso

local function pelvisFrame(rig: Rig, roll: number, bob: number): CFrame
	local g = rig.geom
	local alphaL = rig.alpha * (if rig.r15 then 0.4 else 1)
	local at = g.saddle + Vector3.new(0, rig.hipLift + bob, 0)
	return CFrame.new(at) * CFrame.Angles(-alphaL, 0, 0) * CFrame.Angles(0, 0, roll) * CFrame.new(-rig.hipCenter)
end

-- Rotate a part frame about a pivot (both in BodyRoot space) by angle about axis.
local function about(frame: CFrame, pivot: Vector3, axis: Vector3, angle: number): CFrame
	return CFrame.new(pivot) * CFrame.fromAxisAngle(axis, angle) * CFrame.new(-pivot) * frame
end

local function chestFrame(rig: Rig, pelvis: CFrame, roll: number): CFrame
	local w = rig.waist
	if not w then
		return pelvis
	end
	local rest = pelvis * w.c0 * w.c1:Inverse()
	local pivot = (pelvis * w.c0).Position
	local bent = about(rest, pivot, pelvis.XVector, -rig.alpha * 0.6)
	return about(bent, pivot, bent.ZVector, roll * 0.6)
end

local function shoulderPoint(chest: CFrame, arm: Limb): Vector3
	return (chest * arm.a.c0).Position
end

local function gripFor(rig: Rig, side: number): Vector3
	return if side < 0 then rig.geom.barL else rig.geom.barR
end

------------------------------------------------------------------------------------------------
-- binding

-- R15 limb: joint a lives in the upper part, b in the middle part, c in the end part.
local function limbR15(char: Model, side: number, upper: string, a: string, mid: string, b: string, tipPart: string, c: string): Limb?
	local ja, jb, jc = find(char, upper, a), find(char, mid, b), find(char, tipPart, c)
	local tp = char:FindFirstChild(tipPart)
	if not (ja and jb and jc and tp and tp:IsA("BasePart")) then
		return nil
	end
	local bone1 = jb.c0.Position - ja.c1.Position
	local bone2 = jc.c0.Position - jb.c1.Position
	if bone1.Magnitude < 0.05 or bone2.Magnitude < 0.05 then
		return nil
	end
	local size = tp.Size
	local tip: Vector3
	if string.find(c, "Ankle") then
		-- ankle relative to the ball of the foot (front third, sole)
		tip = jc.c1.Position - Vector3.new(0, -size.Y * 0.5, -size.Z * 0.2)
	else
		-- wrist to the hand centre
		tip = -jc.c1.Position
	end
	return {
		side = side,
		a = ja,
		b = jb,
		c = jc,
		l1 = bone1.Magnitude,
		l2 = bone2.Magnitude,
		bone1 = bone1,
		bone2 = bone2,
		tip = tip,
		footSize = size,
	}
end

local function limbR6(char: Model, side: number, jointName: string, partName: string): Limb?
	local ja = find(char, "Torso", jointName)
	local p = char:FindFirstChild(partName)
	if not (ja and p and p:IsA("BasePart")) then
		return nil
	end
	-- the joint sits at a top corner of the limb: aim the joint-to-bottom-centre line instead
	local bone = Vector3.new(0, -p.Size.Y * 0.5, 0) - ja.c1.Position
	return { side = side, a = ja, b = nil, c = nil, l1 = bone.Magnitude, l2 = 0, bone1 = bone, bone2 = bone, tip = Vector3.zero, footSize = p.Size }
end

-- Torso pitch that brings the shoulders ARM_REACH of an arm's length from the grips.
local function solveAlpha(rig: Rig)
	local function err(alpha: number): number
		rig.alpha = alpha
		local pelvis = pelvisFrame(rig, 0, 0)
		local chest = chestFrame(rig, pelvis, 0)
		local e = 0
		for _, arm in rig.arms do
			local reach = (arm.l1 + arm.l2) * ARM_REACH
			e += (shoulderPoint(chest, arm) - gripFor(rig, arm.side)).Magnitude - reach
		end
		return e
	end
	if err(0) <= 0 then
		rig.alpha = 0
		return
	end
	if err(MAX_ALPHA) >= 0 then
		rig.alpha = MAX_ALPHA
		return
	end
	local lo, hi = 0, MAX_ALPHA
	for _ = 1, 24 do
		local m = (lo + hi) / 2
		if err(m) > 0 then
			lo = m
		else
			hi = m
		end
	end
	rig.alpha = (lo + hi) / 2
end

-- Lower the hips until the leg reaches the bottom of the pedal stroke.
local function solveHips(rig: Rig)
	for _ = 1, 12 do
		local pelvis = pelvisFrame(rig, 0, 0)
		local worst = 0
		for _, leg in rig.legs do
			local hip = (pelvis * leg.a.c0).Position
			local reach = if rig.r15 then (leg.l1 + leg.l2) * LEG_REACH else leg.l1
			for k = 0, 7 do
				local ball = pedalPoint(rig, leg.side, k / 8 * math.pi * 2)
				local ankle = ball
				if rig.r15 then
					ankle = ball + CFrame.Angles(footPitch(k / 8 * math.pi * 2, leg.side), 0, 0):VectorToWorldSpace(leg.tip)
				end
				worst = math.max(worst, (ankle - hip).Magnitude - reach)
			end
		end
		if worst <= 0.005 then
			return
		end
		rig.hipLift -= worst
	end
end

-- Binds a seated character. Returns nil when the rig is not R15 / R6 or is still streaming in.
function RiderRig.bind(character: Model, geom: Geometry): Rig?
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not (hrp and hrp:IsA("BasePart")) then
		return nil
	end
	local rig: Rig
	local rootJ = find(character, "LowerTorso", "Root")
	if rootJ then
		local waist, neck = find(character, "UpperTorso", "Waist"), find(character, "Head", "Neck")
		local hl, hr = find(character, "LeftUpperLeg", "LeftHip"), find(character, "RightUpperLeg", "RightHip")
		if not (waist and neck and hl and hr) then
			return nil
		end
		local legs: { Limb } = {}
		local arms: { Limb } = {}
		for _, side in { -1, 1 } do
			local s = if side < 0 then "Left" else "Right"
			local leg = limbR15(character, side, s .. "UpperLeg", s .. "Hip", s .. "LowerLeg", s .. "Knee", s .. "Foot", s .. "Ankle")
			local arm = limbR15(character, side, s .. "UpperArm", s .. "Shoulder", s .. "LowerArm", s .. "Elbow", s .. "Hand", s .. "Wrist")
			if not (leg and arm) then
				return nil
			end
			table.insert(legs, leg)
			table.insert(arms, arm)
		end
		local legLen = (legs[1].l1 + legs[1].l2 + legs[2].l1 + legs[2].l2) / 2
		rig = {
			character = character,
			hrp = hrp,
			r15 = true,
			geom = geom,
			root = rootJ,
			waist = waist,
			neck = neck,
			hipCenter = (hl.c0.Position + hr.c0.Position) / 2,
			legs = legs,
			arms = arms,
			hipLift = 0.33 * legLen / 1.85,
			alpha = 0,
			motors = {},
		}
	else
		local rj = find(character, "HumanoidRootPart", "RootJoint")
		local neck = find(character, "Torso", "Neck")
		local hl, hr = find(character, "Torso", "Left Hip"), find(character, "Torso", "Right Hip")
		if not (rj and neck and hl and hr) then
			return nil
		end
		local ll, lr = limbR6(character, -1, "Left Hip", "Left Leg"), limbR6(character, 1, "Right Hip", "Right Leg")
		local al, ar = limbR6(character, -1, "Left Shoulder", "Left Arm"), limbR6(character, 1, "Right Shoulder", "Right Arm")
		if not (ll and lr and al and ar) then
			return nil
		end
		rig = {
			character = character,
			hrp = hrp,
			r15 = false,
			geom = geom,
			root = rj,
			waist = nil,
			neck = neck,
			hipCenter = (hl.c0.Position + hr.c0.Position) / 2,
			legs = { ll, lr },
			arms = { al, ar },
			hipLift = 0.15,
			alpha = 0,
			motors = {},
		}
	end
	solveHips(rig)
	solveAlpha(rig)
	local motors = rig.motors
	table.insert(motors, rig.root)
	local w, n = rig.waist, rig.neck
	if w then
		table.insert(motors, w)
	end
	if n then
		table.insert(motors, n)
	end
	for _, list in { rig.legs, rig.arms } do
		for _, l in list do
			table.insert(motors, l.a)
			local b, c = l.b, l.c
			if b then
				table.insert(motors, b)
			end
			if c then
				table.insert(motors, c)
			end
		end
	end
	return rig
end

-- True while every joint is still in the character (an avatar refresh or a reset replaces them).
function RiderRig.alive(rig: Rig): boolean
	if not rig.hrp.Parent or rig.character.Parent == nil then
		return false
	end
	for _, j in rig.motors do
		if not RiderRig.jointAlive(j) then
			return false
		end
	end
	return true
end

------------------------------------------------------------------------------------------------
-- posing

local function poseLimb2(limb: Limb, parent: CFrame, base: Vector3, target: Vector3, hint: Vector3, leg: boolean): (CFrame, CFrame, Vector3)
	local mid, tipPos, dir, perp = solve2(base, target, limb.l1, limb.l2, hint)
	local hinge = if leg then dir:Cross(perp) else perp:Cross(dir)
	local u1 = (mid - base).Unit
	local u2 = (tipPos - mid).Unit
	local r1 = aim(limb.bone1, u1, hinge)
	local r2 = aim(limb.bone2, u2, hinge)
	local b = limb.b :: Joint
	local upper = place(r1, limb.a.c1.Position, base)
	local lower = place(r2, b.c1.Position, mid)
	setT(limb.a, transformFor(limb.a, parent, upper))
	setT(b, transformFor(b, upper, lower))
	return upper, lower, u2
end

-- Poses the rider for crank angle theta (radians, right arm direction (0, cos, -sin)) and pedal
-- effort 0..1. bodyRoot is the bike body's world frame (lean included).
function RiderRig.apply(rig: Rig, bodyRoot: CFrame, theta: number, effort: number)
	local roll = SWAY * effort * math.sin(theta)
	local bob = 0.03 * effort * math.abs(math.cos(theta))
	local pelvis = pelvisFrame(rig, roll, bob)
	local hrpB = bodyRoot:Inverse() * rig.hrp.CFrame
	setT(rig.root, transformFor(rig.root, hrpB, pelvis))
	local chest = chestFrame(rig, pelvis, roll)
	local w = rig.waist
	if w then
		setT(w, transformFor(w, pelvis, chest))
	end
	local n = rig.neck
	if n then
		-- head lifted to look up the road
		local rest = chest * n.c0 * n.c1:Inverse()
		local pivot = (chest * n.c0).Position
		local head = about(rest, pivot, chest.XVector, rig.alpha * 0.7)
		setT(n, transformFor(n, chest, head))
	end

	for _, leg in rig.legs do
		local side = leg.side
		local hip = (pelvis * leg.a.c0).Position
		local ball = pedalPoint(rig, side, theta)
		if rig.r15 then
			local footRot = CFrame.Angles(footPitch(theta, side), 0, 0)
			local ankle = ball + footRot:VectorToWorldSpace(leg.tip)
			local hint = Vector3.new(side * 0.2, 0.35, -1)
			local _, lower = poseLimb2(leg, pelvis, hip, ankle, hint, true)
			local c = leg.c :: Joint
			local footPart = place(footRot, c.c1.Position, (lower * c.c0).Position)
			setT(c, transformFor(c, lower, footPart))
		else
			local u = (ball - hip).Unit
			local rot = aim(leg.bone1, u, X_AXIS)
			setT(leg.a, transformFor(leg.a, pelvis, place(rot, leg.a.c1.Position, hip)))
		end
	end

	for _, arm in rig.arms do
		local side = arm.side
		local shoulder = shoulderPoint(chest, arm)
		local grip = gripFor(rig, side)
		if rig.r15 then
			local hint = Vector3.new(side * 0.7, -0.45, 0.55)
			-- the hand carries on past the wrist along the forearm: aim the wrist short of the grip
			local elbow, reach = solve2(shoulder, grip, arm.l1, arm.l2, hint)
			poseLimb2(arm, chest, shoulder, grip - (reach - elbow).Unit * arm.tip.Magnitude, hint, false)
			local c = arm.c :: Joint
			setT(c, CFrame.identity)
		else
			local u = (grip - shoulder).Unit
			local rot = aim(arm.bone1, u, X_AXIS)
			setT(arm.a, transformFor(arm.a, chest, place(rot, arm.a.c1.Position, shoulder)))
		end
	end
end

-- Hands every joint back to the Animator.
function RiderRig.release(rig: Rig)
	for _, j in rig.motors do
		if j.inst.Parent then
			setT(j, CFrame.identity)
		end
	end
end

return RiderRig
