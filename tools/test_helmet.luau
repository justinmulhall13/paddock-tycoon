--!nocheck
-- The driver's helmet (Shared/Vehicle/Helmet; owner, 2026-12-03: "slap a helmet on me"), on the
-- mocked Roblox runtime: an R15 MeshPart head, a classic head (Part 2 x 1 x 1 with a "Head"
-- SpecialMesh at 1.25, as R6 and older R15 rigs have) and a 1.5x scaled R15 head.
--   * every vehicle class but the bicycles and the Sky Shuttle gets one
--   * every part welded to the Head at its offset (Weld C0), Massless, unanchored, and taking no
--     collisions, queries or touches
--   * the shell fits the head: its top, face and upper sides inside the shell, the shell scaling
--     with the head (1.5x head, 1.5x shell); the visor band stands proud of the shell at the
--     front only; the stripe is on the shell's centre
--   * team colours: shell Primary, stripe Secondary
--   * hats, hair and glasses hidden while it is on, a back accessory left alone; putting it on
--     twice keeps one helmet and the accessories' own transparency; taking it off restores every
--     transparency exactly and leaves nothing behind
-- Run from the repo root:
--   python3 tools/lib/islandbundle.py tools/test_helmet.luau && luau build/test_helmet.luau
local Helmet = REQ("src/shared/Vehicle/Helmet")
local Vehicles = REQ("src/shared/Config/Vehicles")

local failures = 0
local function fail(fmt, ...)
	failures += 1
	print("FAIL  " .. string.format(fmt, ...))
end
local function near(a, b, tol)
	return math.abs(a - b) <= (tol or 1e-6)
end

-- who wears one
for _, v in Vehicles.List do
	local want = v.class ~= "Bicycle" and v.class ~= "Helicopter"
	if Helmet.wears(v.class) ~= want then
		fail("%s (%s): wears a helmet %s, want %s", v.id, v.class, tostring(Helmet.wears(v.class)), tostring(want))
	end
end

local PRIMARY = Color3.fromRGB(200, 30, 30)
local SECONDARY = Color3.fromRGB(20, 20, 24)
local COLOURS = { primary = PRIMARY, secondary = SECONDARY, accent = Color3.fromRGB(230, 180, 40) }

local function accessory(char, name, attach, transparency)
	local acc = Instance.new("Accessory")
	acc.Name = name
	local handle = Instance.new("Part")
	handle.Name = "Handle"
	handle.Transparency = transparency
	handle.Parent = acc
	local a = Instance.new("Attachment")
	a.Name = attach
	a.Parent = handle
	acc.Parent = char
	return handle
end

local function character(kind)
	local char = Instance.new("Model")
	char.Name = kind
	local head
	if kind == "classic" then
		head = Instance.new("Part")
		head.Size = Vector3.new(2, 1, 1)
		local mesh = Instance.new("SpecialMesh")
		mesh.MeshType = Enum.MeshType.Head
		mesh.Scale = Vector3.new(1.25, 1.25, 1.25)
		mesh.Parent = head
	else
		head = Instance.new("MeshPart")
		local k = if kind == "scaled" then 1.5 else 1
		head.Size = Vector3.new(1.2 * k, 1.2 * k, 1.2 * k)
	end
	head.Name = "Head"
	head.CFrame = CFrame.new(10, 4.5, -3) * CFrame.Angles(0.3, 0.8, 0)
	head.Parent = char
	local hat = accessory(char, "Cap", "HatAttachment", 0)
	local hair = accessory(char, "Hair", "HairAttachment", 0.3)
	local glasses = accessory(char, "Glasses", "FaceFrontAttachment", 0)
	local wings = accessory(char, "Wings", "BodyBackAttachment", 0)
	return char, head, { hat = hat, hair = hair, glasses = glasses, wings = wings }
end

local function parts(model)
	local out = {}
	for _, d in model:GetDescendants() do
		if d:IsA("BasePart") then
			out[d.Name] = d
		end
	end
	return out
end

local shellD = {}
for _, kind in { "r15", "classic", "scaled" } do
	local char, head, acc = character(kind)
	local m = Helmet.put(char, COLOURS)
	if not m or Helmet.find(char) ~= m then
		fail("%s: no helmet put on", kind)
		continue
	end
	local p = parts(m)
	for _, name in { "Shell", "Stripe", "Visor" } do
		local part = p[name]
		if not part then
			fail("%s: no %s", kind, name)
			continue
		end
		if not part.Massless or part.Anchored or part.CanCollide or part.CanQuery or part.CanTouch then
			fail("%s %s: Massless %s Anchored %s CanCollide %s CanQuery %s CanTouch %s", kind, name, tostring(part.Massless), tostring(part.Anchored), tostring(part.CanCollide), tostring(part.CanQuery), tostring(part.CanTouch))
		end
		local weld = part:FindFirstChild("HelmetWeld")
		if not weld or weld.ClassName ~= "Weld" or weld.Part0 ~= head or weld.Part1 ~= part then
			fail("%s %s: not welded to the Head", kind, name)
		elseif ((head.CFrame * weld.C0).Position - part.CFrame.Position).Magnitude > 1e-4 then
			fail("%s %s: placed off its weld offset", kind, name)
		end
	end
	local shell, stripe, visor = p.Shell, p.Stripe, p.Visor
	if not (shell and stripe and visor) then
		continue
	end
	if shell.Color ~= PRIMARY or stripe.Color ~= SECONDARY then
		fail("%s: shell %s, stripe %s (want Primary, Secondary)", kind, tostring(shell.Color), tostring(stripe.Color))
	end
	-- work in head space
	local hs = Helmet.headSize(head)
	local c = head.CFrame:PointToObjectSpace(shell.CFrame.Position)
	local r = shell.Size.X / 2
	shellD[kind] = shell.Size.X
	local w, h, d = hs.X / 2, hs.Y / 2, hs.Z / 2
	local covered = {
		top = Vector3.new(0, h, 0),
		face = Vector3.new(0, 0, -d),
		back = Vector3.new(0, 0, d),
		["upper left"] = Vector3.new(-w, h * 0.5, 0),
		["upper right"] = Vector3.new(w, h * 0.5, 0),
		["upper front corner"] = Vector3.new(w * 0.7, h * 0.7, -d * 0.7),
		["brow"] = Vector3.new(0, h * 0.5, -d),
	}
	for what, pt in covered do
		if (pt - c).Magnitude >= r then
			fail("%s: the head's %s is outside the shell (%.2f from its centre, radius %.2f)", kind, what, (pt - c).Magnitude, r)
		end
	end
	if (head.CFrame:PointToObjectSpace(stripe.CFrame.Position) - c).Magnitude > 1e-4 then
		fail("%s: stripe off the shell centre", kind)
	end
	-- the visor disc stands upright (its axis, the part's X, along the head's Y)
	local axis = head.CFrame:VectorToObjectSpace(visor.CFrame.RightVector)
	if math.abs(axis.Y) < 0.999 then
		fail("%s: visor disc not upright (axis %s)", kind, tostring(axis))
	end
	local vc = head.CFrame:PointToObjectSpace(visor.CFrame.Position)
	local vr = visor.Size.Y / 2
	local front, back = vc.Z - vr, vc.Z + vr
	if front >= c.Z - r then
		fail("%s: visor front %.3f not ahead of the shell front %.3f", kind, front, c.Z - r)
	end
	local backPt = Vector3.new(0, vc.Y, back)
	if (backPt - c).Magnitude >= r then
		fail("%s: the visor's back shows behind the shell", kind)
	end
	if vc.Y > c.Y or vc.Y < c.Y - r * 0.5 then
		fail("%s: visor at %.2f, not at eye level under the shell centre %.2f", kind, vc.Y, c.Y)
	end

	-- accessories
	for _, n in { "hat", "hair", "glasses" } do
		if acc[n].Transparency ~= 1 then
			fail("%s: %s not hidden under the helmet", kind, n)
		end
	end
	if acc.wings.Transparency ~= 0 then
		fail("%s: a back accessory was hidden", kind)
	end
	-- twice: one helmet, own transparencies kept
	Helmet.put(char, COLOURS)
	local count = 0
	for _, x in char:GetChildren() do
		if x.Name == "DriverHelmet" then
			count += 1
		end
	end
	if count ~= 1 then
		fail("%s: %d helmets after putting it on twice", kind, count)
	end
	Helmet.remove(char)
	if Helmet.find(char) then
		fail("%s: helmet still on after remove", kind)
	end
	if acc.hat.Transparency ~= 0 or not near(acc.hair.Transparency, 0.3) or acc.glasses.Transparency ~= 0 or acc.wings.Transparency ~= 0 then
		fail("%s: transparencies after remove hat %s hair %s glasses %s wings %s", kind, tostring(acc.hat.Transparency), tostring(acc.hair.Transparency), tostring(acc.glasses.Transparency), tostring(acc.wings.Transparency))
	end
	for _, x in char:GetDescendants() do
		if x:GetAttribute("HelmetHidTransparency") ~= nil then
			fail("%s: %s still marked hidden", kind, x.Name)
		end
	end
	Helmet.remove(char) -- with nothing on: harmless
	print(string.format("%-8s head %.2f x %.2f x %.2f  shell %.2f  visor disc %.2f across, front %.2f proud of the shell", kind, hs.X, hs.Y, hs.Z, shell.Size.X, visor.Size.Y, (c.Z - r) - front))
end

if shellD.r15 and shellD.scaled and not near(shellD.scaled / shellD.r15, 1.5, 1e-4) then
	fail("a 1.5x head got a %.3fx shell", shellD.scaled / shellD.r15)
end

-- no head: nothing put on
local headless = Instance.new("Model")
if Helmet.put(headless, COLOURS) ~= nil or Helmet.find(headless) then
	fail("a character without a Head got a helmet")
end

if failures > 0 then
	error(string.format("test_helmet: %d failure(s)", failures))
end
print("test_helmet: ok")
