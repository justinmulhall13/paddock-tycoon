--!nocheck
-- Every car a player drives seats them on its centreline, in its cockpit, at a sane height (owner,
-- 2026-12-03: "the way I sat in the car was awful like off center"). Builds each car the way the
-- game does (BodyKit.build, on the mocked Roblox runtime) and puts a seated avatar on its Seat
-- attachment the way Roblox's SeatWeld does:
--   VehicleService makes a Seat part of BodyKit.SEAT_SIZE at the attachment's world CFrame (after
--   ground(), which shifts the body by the wheel track's mean X: checked to be 0 here). The weld is
--   C0 = (0, Seat.Size.Y / 2, 0) * pitch(-90 degrees), C1 = (0, -h, 0) * pitch(-90 degrees), so the
--   HumanoidRootPart lands h straight above the seat's top face, unrotated against the seat, with
--   no sideways term at all: the avatar's centre is the attachment's X. h is the root above the
--   underside of the thighs (HumanoidRootPart.Size.Y / 2 + UpperLeg.Size.Z / 2: 1.5 for a scale-1
--   R15 or R6 avatar), and Roblox's sit animation has no hip offset from the root.
-- The avatar modelled is a scale-1 R15 (blocky proportions): hips half a thigh (0.5) over the seat
-- top, a 2-stud torso (lower 0.4 + upper 1.6) and a 1.2-stud head on top, 2 wide and 1 deep.
-- Checks per car (every class but bicycles, the Grand Prix Motorbike, which RiderRig poses, and the
-- Sky Shuttle, a cabin with its pilot on the right like a real helicopter):
--   * the Seat attachment is unrotated (the avatar faces the nose) and on the wheel track's centre
--   * the cockpit walls either side of the hips are the same distance away (centred in the opening)
--   * something under the seat within SUPPORT (the floor or the seat base it sits on)
--   * the hips below the cockpit rim and the head top at least HEAD_CLEAR over it (helmet out)
--   * the torso's back and the head clear the bodywork (headrest, roll hoop, airbox, fairings)
--   * bodywork ahead of the driver within REACH_AHEAD (inside the cockpit fore and aft)
-- Prints the seat offsets. Run from the repo root:
--   python3 tools/lib/islandbundle.py tools/test_seat_fit.luau && luau build/test_seat_fit.luau
-- Exits non-zero on any failure.
local BodyKit = REQ("src/shared/Vehicle/BodyKit")
local Vehicles = REQ("src/shared/Config/Vehicles")

local TOL = 0.01 -- studs: the seat and the track centre on x = 0
local SIDE_TOL = 0.05 -- studs: left and right wall clearance may differ by this (the march step is 0.02)
local STEP = 0.02 -- studs per march sample
local SIDE_REACH = 3 -- studs: how far either side a cockpit wall is looked for
local SUPPORT = 0.6 -- studs: the floor or seat base must be this close under the seat top
local REACH_AHEAD = 4 -- studs: bodywork ahead of the seat point (cockpit front, steering) within this
local HEAD_CLEAR = 1 -- studs: the head top over the cockpit rim at least this
local PEN = 0.05 -- studs: deeper than this inside a body part is a clip
-- the seated avatar (scale-1 R15)
local HIP_ABOVE_SEAT = 0.5 -- UpperLeg.Size.Z / 2: the thighs' underside on the seat top
local TORSO_TOP = 2.0 -- above the hips: LowerTorso 0.4 + UpperTorso 1.6
local HEAD_TOP = 3.2 -- above the hips: the torso and a 1.2 head
local BACK = 0.5 -- the torso's back behind the root (UpperTorso depth 1)

local failures = 0
local function fail(fmt, ...)
	failures += 1
	if failures <= 60 then
		print("FAIL  " .. string.format(fmt, ...))
	end
end

-- how far inside the part p the world point w lies: > 0 inside, by the smallest distance to a face
local function depth(part, w)
	local l = part.CFrame:PointToObjectSpace(w)
	local s = part.Size
	local hx, hy, hz = s.X / 2, s.Y / 2, s.Z / 2
	local dx, dy, dz = hx - math.abs(l.X), hy - math.abs(l.Y), hz - math.abs(l.Z)
	if part:IsA("WedgePart") then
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

local function inside(parts, w, pen)
	for _, p in parts do
		if (p.Position - w).Magnitude <= p.Size.Magnitude / 2 + pen and depth(p, w) > pen then
			return p
		end
	end
	return nil
end

-- parts whose bounding sphere comes within reach of the segment a..b (the march lines)
local function near(parts, a, b)
	local out = {}
	local ab = b - a
	local len = ab.Magnitude
	local dir = ab / len
	for _, p in parts do
		local t = math.clamp((p.Position - a):Dot(dir), 0, len)
		if (a + dir * t - p.Position).Magnitude <= p.Size.Magnitude / 2 + 0.1 then
			table.insert(out, p)
		end
	end
	return out
end

-- distance from `from` along unit `dir` to the first body point (nil within `reach`)
local function march(parts, from, dir, reach)
	local cand = near(parts, from, from + dir * reach)
	local d = 0
	while d <= reach do
		if inside(cand, from + dir * d, 0) then
			return d
		end
		d += STEP
	end
	return nil
end

local function isWheel(inst, model)
	local a = inst.Parent
	while a and a ~= model do
		if a:IsA("Model") and string.sub(a.Name, 1, 6) == "Wheel_" then
			return true
		end
		a = a.Parent
	end
	return false
end

local function check(v)
	local model = BodyKit.build(v.id)
	local body = {}
	local seatCF = nil
	local trackX, tyres = 0, 0
	for _, d in model:GetDescendants() do
		if d.ClassName == "Attachment" and d.Name == "Seat" then
			seatCF = d.Parent.CFrame * d.CFrame -- (the mock has no WorldCFrame)
		elseif d:IsA("Model") and string.sub(d.Name, 1, 6) == "Wheel_" and d.PrimaryPart then
			trackX += d.PrimaryPart.Position.X -- the template contract: PrimaryPart "Tyre" on the axle
			tyres += 1
		elseif d:IsA("BasePart") and d.Transparency < 1 then
			if not isWheel(d, model) then
				table.insert(body, d)
			end
		end
	end
	if not seatCF or tyres < 4 or #body < 20 then
		fail("%s: seat %s, %d tyres, %d body parts", v.id, tostring(seatCF ~= nil), tyres, #body)
		return
	end
	trackX /= tyres
	local seat = seatCF.Position
	local look, up = seatCF.LookVector, seatCF.UpVector
	local top = seat.Y + BodyKit.SEAT_SIZE.Y / 2
	local hip = top + HIP_ABOVE_SEAT

	if math.abs(trackX) > TOL then
		fail("%s: wheel track centred on x = %.3f (ground() would shift the body sideways)", v.id, trackX)
	end
	if math.abs(seat.X - trackX) > TOL then
		fail("%s: seat at x = %.3f, the centreline is x = %.3f", v.id, seat.X, trackX)
	end
	if look.Z > -0.999 or up.Y < 0.999 then
		fail("%s: seat attachment rotated (look %s, up %s): the driver would not face the nose", v.id, tostring(look), tostring(up))
	end

	-- the cockpit walls either side, at four heights from the seat top up past the hips
	local rim = nil
	local lefts, rights = {}, {}
	for _, dy in { 0.1, 0.3, 0.5, 0.7 } do
		local from = Vector3.new(seat.X, top + dy, seat.Z)
		local l = march(body, from, Vector3.new(-1, 0, 0), SIDE_REACH)
		local r = march(body, from, Vector3.new(1, 0, 0), SIDE_REACH)
		table.insert(lefts, if l then string.format("%.2f", l) else "-")
		table.insert(rights, if r then string.format("%.2f", r) else "-")
		if (l == nil) ~= (r == nil) then
			fail("%s: at %.2f over the seat a wall on one side only (left %s, right %s)", v.id, dy, tostring(l), tostring(r))
		elseif l and r then
			if math.abs(l - r) > SIDE_TOL then
				fail("%s: at %.2f over the seat the walls are %.2f left and %.2f right (off centre by %.2f)", v.id, dy, l, r, (l - r) / 2)
			end
			-- the wall's top over the hit: march up inside it until out
			for _, s in { -1, 1 } do
				local x = seat.X + s * ((if s < 0 then l else r) + 0.04)
				local y = top + dy
				local cand = near(body, Vector3.new(x, y, seat.Z), Vector3.new(x, y + 4, seat.Z))
				while inside(cand, Vector3.new(x, y, seat.Z), 0) and y < top + 6 do
					y += STEP
				end
				rim = math.max(rim or -math.huge, y)
			end
		end
	end

	-- supported: the floor or the seat base under the seat top
	local below = march(body, Vector3.new(seat.X, top, seat.Z), Vector3.new(0, -1, 0), SUPPORT)
	if below == nil then
		fail("%s: nothing under the seat within %.2f (the driver floats)", v.id, SUPPORT)
	end

	-- height against the rim
	if rim then
		if hip >= rim then
			fail("%s: hips at %.2f, over the cockpit rim at %.2f (sitting on top of the car)", v.id, hip, rim)
		end
		if hip + HEAD_TOP < rim + HEAD_CLEAR then
			fail("%s: head top at %.2f, under the rim at %.2f + %.2f", v.id, hip + HEAD_TOP, rim, HEAD_CLEAR)
		end
	end

	-- the torso's back and the head clear the bodywork behind and over the driver (the torso is
	-- sampled across its middle 1 stud: an avatar is 2 wide and always meets a single-seater's
	-- walls at the hips)
	local samples = {}
	for _, x in { -0.5, 0, 0.5 } do
		for y = hip + 0.2, hip + TORSO_TOP, 0.2 do
			table.insert(samples, { "torso", Vector3.new(seat.X + x, y, seat.Z + BACK) })
			table.insert(samples, { "torso", Vector3.new(seat.X + x, y, seat.Z) })
		end
		for y = hip + TORSO_TOP, hip + HEAD_TOP, 0.2 do
			for _, z in { -0.5, 0, 0.5 } do
				table.insert(samples, { "head", Vector3.new(seat.X + x, y, seat.Z + z) })
			end
		end
	end
	for _, s in samples do
		local p = inside(body, s[2], PEN)
		if p then
			fail("%s: the driver's %s at %s is inside %s", v.id, s[1], tostring(s[2]), p.Name)
			break
		end
	end

	-- fore and aft: bodywork ahead of the seat point within reach (the cockpit's front, the
	-- steering), at the hips or just under them
	-- (a hair off the centreline: mirrored loft faces and caps meet exactly on x = 0)
	local ahead = nil
	for _, dy in { 0.1, 0.3, 0.5 } do
		for _, dx in { -0.1, 0.1 } do
			local a = march(body, Vector3.new(seat.X + dx, top + dy, seat.Z), Vector3.new(0, 0, -1), REACH_AHEAD)
			if a then
				ahead = math.min(ahead or math.huge, a)
			end
		end
	end
	if ahead == nil then
		fail("%s: no bodywork within %.1f ahead of the seat (not in the cockpit)", v.id, REACH_AHEAD)
	end

	print(string.format(
		"%-11s seat (%.2f, %.2f, %.2f)  root (%.2f, %.2f, %.2f)  walls L %s  R %s  rim %s  head top %.2f  ahead %s",
		v.id,
		seat.X,
		seat.Y,
		seat.Z,
		seat.X,
		top + HIP_ABOVE_SEAT + 1.0,
		seat.Z,
		table.concat(lefts, "/"),
		table.concat(rights, "/"),
		if rim then string.format("%.2f", rim) else "-",
		hip + HEAD_TOP,
		if ahead then string.format("%.2f", ahead) else "-"
	))
end

local cars = 0
for _, v in Vehicles.List do
	if v.class ~= "Bicycle" and v.class ~= "Motorbike" and v.class ~= "Helicopter" then
		cars += 1
		check(v)
	end
end
if cars < 11 then
	fail("only %d cars checked", cars)
end
if failures > 0 then
	error(string.format("test_seat_fit: %d failure(s)", failures))
end
print(string.format("test_seat_fit: ok (%d cars)", cars))
