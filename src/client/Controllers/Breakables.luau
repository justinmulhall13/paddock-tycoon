--!strict
-- Breakable props, client side (DESIGN "Breakable props", Config/Breakables, Services/Breakables).
--
-- Hits (your own car only): every PreSimulation a box round the car's body, stretched along its
-- velocity by two frames of travel, is tested against the streamed-in props near it (a 32-stud
-- grid of their hit boxes, then an exact box test). The hit box is the prop's parts that start
-- within 5 studs of its ground, so a lamp's arm overhead never counts. At MIN_SPEED or more the
-- prop breaks on this screen before the car reaches it (it stops being solid here first), the
-- car gives up Breakables.speedLoss of its velocity, and HitProp goes to the server. Slower, the
-- prop stays solid and the car bumps it. A hit the server has not confirmed within
-- PREDICT_TIMEOUT stands again.
--
-- Everyone: the server's BrokenAt / HitVel attributes break the prop on every client. The
-- original parts are hidden here (seen-through, not solid, not queried; "Stay" parts stay in
-- view), its lights go dark (local attribute Smashed, which DayNight respects) and, within
-- DEBRIS_RANGE of the camera, local debris flies off with the hit's velocity:
--   Splinter  wooden slabs split into planks, everything flies (benches, crates)
--   Scatter   every part flies (cafe sets, chairs, cones, junk)
--   Topple    the pole snaps 0.9 over the ground: the stub stays, the rest falls away from the
--             car as one welded piece, pivoting over its foot (lamp posts, yard poles)
--   Flatten   the bush is squashed flat where it stood and leaves fly (hedges, shrubs)
-- Debris is client-local (group Debris: the world and itself, never a car or a walker), fades
-- after DEBRIS_LIFE, and is capped at MAX_DEBRIS parts (oldest first). Stubs and flattened
-- bushes stay until the prop comes back. A prop that streams in already broken shows broken,
-- without debris, and a linked bulb string whose parts stream in after its pole broke hides
-- as they land.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Breakables = require(Shared.Config.Breakables)
local Net = require(Shared.Net.Net)

local DayNight = require(script.Parent.DayNight)
local DriveController = require(script.Parent.DriveController)

local Controller = {}

local CELL = 32
local HIT_LOW = 5 -- parts starting this far over the prop's ground make its hit box
local STUB = 0.9 -- a snapped pole's stub height over the ground

type Saved = { part: BasePart, t: number, collide: boolean, query: boolean, touch: boolean }
type SavedLight = { light: Light, enabled: boolean }
type Rec = {
	inst: Instance,
	kind: string,
	style: string,
	ground: number, -- world Y of the prop's pivot
	frame: CFrame, -- hit box centre
	half: Vector3,
	centre: Vector3,
	reach: number,
	cells: { number },
	broken: boolean,
	predictedAt: number?,
	confirmed: boolean,
	saved: { Saved },
	guis: { Instance },
	lights: { SavedLight },
	shared: { Instance }, -- parts, lights and guis another broken prop hid first (a bulb string)
	extras: { BasePart },
	conn: RBXScriptConnection?,
	linkConns: { RBXScriptConnection }, -- while broken: late arrivals in its linked bulb strings
}
type Group = { parts: { BasePart }, born: number, rec: Rec?, fading: boolean }

local recs: { [Instance]: Rec } = {}
-- Every broken prop that hides a part, light or gui, the one that saved it first. A bulb string
-- two yard poles share is saved once and comes back only when neither pole is down.
local holders: { [Instance]: { Rec } } = {}
local grid: { [number]: { Rec } } = {}
local groups: { Group } = {}
local debrisCount = 0
local fadingParts = 0 -- of debrisCount, the parts already fading out
local maxDebris = Breakables.MAX_DEBRIS
local folder: Folder? = nil
local hitEvent: RemoteEvent? = nil
local stamp = 0
local seen: { [Rec]: number } = {}
local rng = Random.new()

------------------------------------------------------------------------------------------------
-- Geometry

local function key(cx: number, cz: number): number
	return (cx + 8192) * 16384 + (cz + 8192)
end

local function partsOf(inst: Instance): { BasePart }
	local out: { BasePart } = {}
	if inst:IsA("BasePart") then
		table.insert(out, inst)
	end
	for _, d in inst:GetDescendants() do
		if d:IsA("BasePart") then
			table.insert(out, d)
		end
	end
	return out
end

local CORNERS = {
	Vector3.new(-1, -1, -1),
	Vector3.new(-1, -1, 1),
	Vector3.new(-1, 1, -1),
	Vector3.new(-1, 1, 1),
	Vector3.new(1, -1, -1),
	Vector3.new(1, -1, 1),
	Vector3.new(1, 1, -1),
	Vector3.new(1, 1, 1),
}

-- The hit box (in the pivot's frame) of the prop's parts that start within HIT_LOW of its ground.
local function hitBox(inst: Instance, pivot: CFrame, ground: number): (CFrame?, Vector3)
	local lo, hi = Vector3.one * math.huge, -Vector3.one * math.huge
	local any = false
	for pass = 1, 2 do
		for _, p in partsOf(inst) do
			local h = p.Size / 2
			local bottom = math.huge
			local cs: { Vector3 } = {}
			for _, c in CORNERS do
				local w = p.CFrame:PointToWorldSpace(h * c)
				bottom = math.min(bottom, w.Y)
				table.insert(cs, w)
			end
			if pass == 2 or bottom <= ground + HIT_LOW then
				for _, w in cs do
					local l = pivot:PointToObjectSpace(w)
					lo = lo:Min(l)
					hi = hi:Max(l)
				end
				any = true
			end
		end
		if any then
			break
		end
	end
	if not any then
		return nil, Vector3.zero
	end
	return pivot * CFrame.new((lo + hi) / 2), (hi - lo) / 2
end

-- Whether two boxes (centre frames, half sizes) overlap: the separating axis test.
local function boxesOverlap(a: CFrame, ah: Vector3, b: CFrame, bh: Vector3): boolean
	local A = { a.RightVector, a.UpVector, a.LookVector }
	local B = { b.RightVector, b.UpVector, b.LookVector }
	local ae = { ah.X, ah.Y, ah.Z }
	local be = { bh.X, bh.Y, bh.Z }
	local t = b.Position - a.Position
	local function separated(L: Vector3): boolean
		if L:Dot(L) < 1e-8 then
			return false
		end
		local ra = ae[1] * math.abs(A[1]:Dot(L)) + ae[2] * math.abs(A[2]:Dot(L)) + ae[3] * math.abs(A[3]:Dot(L))
		local rb = be[1] * math.abs(B[1]:Dot(L)) + be[2] * math.abs(B[2]:Dot(L)) + be[3] * math.abs(B[3]:Dot(L))
		return math.abs(t:Dot(L)) > ra + rb
	end
	for i = 1, 3 do
		if separated(A[i]) or separated(B[i]) then
			return false
		end
	end
	for i = 1, 3 do
		for j = 1, 3 do
			if separated(A[i]:Cross(B[j])) then
				return false
			end
		end
	end
	return true
end

------------------------------------------------------------------------------------------------
-- Debris

local function debrisFolder(): Folder
	local f = folder
	if f and f.Parent then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = "LocalDebris"
	nf.Parent = workspace
	folder = nf
	return nf
end

local function strip(inst: Instance)
	for _, t in inst:GetTags() do
		CollectionService:RemoveTag(inst, t)
	end
	for _, a in { "Breakable", "Stay", "Pole", "BrokenAt", "HitVel" } do
		inst:SetAttribute(a, nil)
	end
end

-- A local copy of `src` (as it looked before it was hidden: transparency `t`) for debris.
local function copy(src: BasePart, t: number, loose: boolean): BasePart
	local c = src:Clone()
	strip(c)
	for _, d in c:GetDescendants() do
		if d:IsA("Light") or d:IsA("JointInstance") or d:IsA("Constraint") or d:IsA("ProximityPrompt") or d:IsA("Sound") or d:IsA("ObjectValue") then
			d:Destroy()
		else
			strip(d)
		end
	end
	for _, d in c:GetChildren() do
		if d:IsA("SurfaceGui") or d:IsA("BillboardGui") then
			(d :: any).Enabled = true
		end
	end
	c.Transparency = t
	c.Anchored = not loose
	c.CanCollide = loose
	c.CanQuery = false
	c.CanTouch = false
	c.CollisionGroup = "Debris"
	c.Massless = false
	c.CastShadow = loose and c.Size.Magnitude > 3
	if c.Material == Enum.Material.Neon then
		-- a smashed lamp head is dark glass
		c.Material = Enum.Material.Glass
		c.Color = c.Color:Lerp(Color3.fromRGB(40, 42, 46), 0.6)
	end
	return c
end

local function fadeGroup(g: Group)
	if g.fading then
		return
	end
	g.fading = true
	fadingParts += #g.parts
	local info = TweenInfo.new(Breakables.FADE)
	for _, p in g.parts do
		if p.Parent then
			TweenService:Create(p, info, { Transparency = 1 }):Play()
		end
	end
	task.delay(Breakables.FADE + 0.1, function()
		for _, p in g.parts do
			p:Destroy()
		end
		debrisCount -= #g.parts
		fadingParts -= #g.parts
		local i = table.find(groups, g)
		if i then
			table.remove(groups, i)
		end
	end)
end

local function addGroup(parts: { BasePart }, rec: Rec?)
	if #parts == 0 then
		return
	end
	local g: Group = { parts = parts, born = os.clock(), rec = rec, fading = false }
	table.insert(groups, g)
	debrisCount += #parts
	-- over the cap: the oldest groups go first (those already fading count as gone)
	local over = debrisCount - fadingParts - maxDebris
	for _, old in groups do
		if over <= 0 then
			break
		end
		if old ~= g and not old.fading then
			over -= #old.parts
			fadeGroup(old)
		end
	end
end

local function fling(p: BasePart, vel: Vector3, share: number, up: number)
	local flat = Vector3.new(vel.X, 0, vel.Z)
	local jitter = Vector3.new(rng:NextNumber(-1, 1), 0, rng:NextNumber(-1, 1)) * (2 + flat.Magnitude * 0.12)
	p.AssemblyLinearVelocity = flat * share * rng:NextNumber(0.75, 1.15) + jitter + Vector3.new(0, up * rng:NextNumber(0.6, 1.2), 0)
	p.AssemblyAngularVelocity = Vector3.new(rng:NextNumber(-1, 1), rng:NextNumber(-1, 1), rng:NextNumber(-1, 1)) * (3 + flat.Magnitude * 0.08)
end

-- Split a wooden slab into planks along its middle axis (the seat's depth, the back's height).
local function planks(c: BasePart): { BasePart }
	if c.Material ~= Enum.Material.WoodPlanks and c.Material ~= Enum.Material.Wood then
		return { c }
	end
	if c.Shape ~= Enum.PartType.Block then
		return { c }
	end
	local s = c.Size
	local dims = { s.X, s.Y, s.Z }
	local order = { 1, 2, 3 }
	table.sort(order, function(a, b)
		return dims[a] > dims[b]
	end)
	local mid = order[2]
	local m = dims[mid]
	if m < 0.9 then
		return { c }
	end
	local n = math.clamp(math.floor(m / 0.4 + 0.5), 2, 5)
	local axes = { Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }
	local out: { BasePart } = {}
	for i = 1, n do
		local piece = c:Clone()
		local d = table.clone(dims)
		d[mid] = m / n - 0.05
		piece.Size = Vector3.new(d[1], d[2], d[3])
		piece.CFrame = c.CFrame * CFrame.new(axes[mid] * ((i - 0.5) / n - 0.5) * m)
		table.insert(out, piece)
	end
	c:Destroy()
	return out
end

-- The local axis of `p` nearest world up, and its length.
local function upAxis(p: BasePart): (Vector3, number)
	local cf = p.CFrame
	local best, axis, len = -1, cf.UpVector, p.Size.Y
	local axes = { cf.RightVector, cf.UpVector, cf.LookVector }
	local sizes = { p.Size.X, p.Size.Y, p.Size.Z }
	for i, a in axes do
		if math.abs(a.Y) > best then
			best = math.abs(a.Y)
			axis = if a.Y < 0 then -a else a
			len = sizes[i]
		end
	end
	return axis, len
end

-- `c` cut to the span of its up axis between world heights y0 and y1 (nil when that is empty).
local function cut(c: BasePart, y0: number, y1: number): BasePart?
	local axis, len = upAxis(c)
	local bottom = c.Position - axis * len / 2
	local function at(y: number): number -- distance along the axis from the bottom end
		return math.clamp((y - bottom.Y) / math.max(axis.Y, 0.2), 0, len)
	end
	local a, b = at(y0), at(y1)
	if b - a < 0.05 then
		c:Destroy()
		return nil
	end
	local piece = c:Clone()
	c:Destroy()
	local local_ = piece.CFrame:VectorToObjectSpace(axis)
	local s = piece.Size
	local ax = Vector3.new(math.abs(local_.X), math.abs(local_.Y), math.abs(local_.Z))
	piece.Size = s - ax * s + ax * (b - a) -- the up axis's size becomes b - a
	piece.CFrame = piece.CFrame.Rotation + (bottom + axis * (a + b) / 2)
	return piece
end

------------------------------------------------------------------------------------------------
-- Hide and restore

-- Whether `rec` is the first to hide `x`. When another broken prop already did, `rec` is
-- added as a holder too (and keeps `x` in rec.shared) so `x` stays hidden until both are up.
local function hold(rec: Rec, x: Instance): boolean
	local list = holders[x]
	if list then
		if not table.find(list, rec) then
			table.insert(list, rec)
			table.insert(rec.shared, x)
		end
		return false
	end
	holders[x] = { rec }
	return true
end

-- One part, light or gui of a broken prop goes out of sight (what it looked like is saved).
local function hideOne(rec: Rec, d: Instance)
	if d:IsA("BasePart") then
		if hold(rec, d) then
			table.insert(rec.saved, { part = d, t = d.Transparency, collide = d.CanCollide, query = d.CanQuery, touch = d.CanTouch })
			if not d:GetAttribute("Stay") then
				d.Transparency = 1
			end
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	elseif d:IsA("Light") then
		if hold(rec, d) then
			table.insert(rec.lights, { light = d, enabled = d.Enabled })
			d:SetAttribute("Smashed", true)
			d.Enabled = false
		end
	elseif (d:IsA("SurfaceGui") or d:IsA("BillboardGui")) and (holders[d] or (d :: any).Enabled) then
		if hold(rec, d) then
			(d :: any).Enabled = false
			table.insert(rec.guis, d)
		end
	end
end

local function hide(rec: Rec, inst: Instance)
	hideOne(rec, inst)
	for _, d in inst:GetDescendants() do
		hideOne(rec, d)
	end
end

-- A linked bulb string is not part of its pole's Atomic model, so under streaming it (or any of
-- its parts) can land after the pole broke, or stream out and back in while the pole is down.
-- While `rec` is broken, whatever arrives hides like the rest. What is hidden now goes into
-- `linked` (for debris); late arrivals never fly.
local function watchLinked(rec: Rec, v: ObjectValue, linked: { Saved })
	local sub: RBXScriptConnection? = nil
	local function attach(target: Instance?, into: { Saved }?)
		if sub then
			sub:Disconnect()
			sub = nil
		end
		if not target or not rec.broken then
			return
		end
		local from = #rec.saved
		hide(rec, target)
		if into then
			for i = from + 1, #rec.saved do
				table.insert(into, rec.saved[i])
			end
		end
		local c = target.DescendantAdded:Connect(function(d: Instance)
			if rec.broken then
				hide(rec, d)
			end
		end)
		sub = c
		table.insert(rec.linkConns, c)
	end
	table.insert(
		rec.linkConns,
		v:GetPropertyChangedSignal("Value"):Connect(function()
			attach(v.Value, nil)
		end)
	)
	attach(v.Value, linked)
end

local function unwatchLinked(rec: Rec)
	for _, c in rec.linkConns do
		c:Disconnect()
	end
	table.clear(rec.linkConns)
end

-- `rec` lets go of `x`: the next broken holder (or nil when none is left) takes it over.
local function heirOf(rec: Rec, x: Instance): Rec?
	local list = holders[x]
	if not list then
		return nil
	end
	local i = table.find(list, rec)
	if i then
		table.remove(list, i)
	end
	local heir = list[1]
	if not heir then
		holders[x] = nil
		return nil
	end
	local j = table.find(heir.shared, x)
	if j then
		table.remove(heir.shared, j)
	end
	return heir
end

-- Everything `rec` hid stands again, except what another broken prop still holds: that one
-- takes the saved look over and puts it back when it stands up itself.
local function release(rec: Rec)
	for _, x in rec.shared do
		local list = holders[x]
		local i = list and table.find(list, rec)
		if list and i then
			table.remove(list, i)
		end
	end
	table.clear(rec.shared)
	for _, s in rec.saved do
		local heir = heirOf(rec, s.part)
		if heir then
			table.insert(heir.saved, s)
		elseif s.part.Parent then
			s.part.Transparency = s.t
			s.part.CanCollide = s.collide
			s.part.CanQuery = s.query
			s.part.CanTouch = s.touch
		end
	end
	table.clear(rec.saved)
	for _, sl in rec.lights do
		local heir = heirOf(rec, sl.light)
		if heir then
			table.insert(heir.lights, sl)
		else
			sl.light:SetAttribute("Smashed", nil)
			if not DayNight.refresh(sl.light) then
				sl.light.Enabled = sl.enabled
			end
		end
	end
	table.clear(rec.lights)
	for _, g in rec.guis do
		local heir = heirOf(rec, g)
		if heir then
			table.insert(heir.guis, g)
		else
			(g :: any).Enabled = true
		end
	end
	table.clear(rec.guis)
end

local function restore(rec: Rec)
	rec.broken = false
	rec.predictedAt = nil
	rec.confirmed = false
	unwatchLinked(rec)
	release(rec)
	for _, e in rec.extras do
		e:Destroy()
	end
	table.clear(rec.extras)
	for _, g in groups do
		if g.rec == rec then
			fadeGroup(g)
		end
	end
end

------------------------------------------------------------------------------------------------
-- Breaking

local function groundUnder(p: Vector3, ignore: { Instance }): number?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	local hit = workspace:Raycast(p + Vector3.new(0, 2, 0), Vector3.new(0, -30, 0), params)
	return if hit then hit.Position.Y else nil
end

local function leafBits(src: BasePart, vel: Vector3, n: number): { BasePart }
	local out: { BasePart } = {}
	local h = src.Size / 2
	for _ = 1, n do
		local b = Instance.new("Part")
		local s = rng:NextNumber(0.35, 0.8)
		b.Size = Vector3.new(s, s * rng:NextNumber(0.3, 0.7), s)
		b.Color = src.Color:Lerp(Color3.new(1, 1, 0.6), rng:NextNumber(0, 0.12))
		b.Material = src.Material
		-- from the top half, so they land around the flattened mat rather than under it
		b.CFrame = src.CFrame * CFrame.new(rng:NextNumber(-h.X, h.X) * 0.8, rng:NextNumber(0.3, 1) * h.Y, rng:NextNumber(-h.Z, h.Z) * 0.8)
			* CFrame.Angles(rng:NextNumber(0, 6), rng:NextNumber(0, 6), 0)
		b.CanQuery = false
		b.CanTouch = false
		b.CastShadow = false
		b.CollisionGroup = "Debris"
		b.Parent = debrisFolder()
		fling(b, vel, 0.8, 11)
		table.insert(out, b)
	end
	return out
end

local function flatten(rec: Rec, src: BasePart, t: number, vel: Vector3, debris: boolean): { BasePart }
	local flat = copy(src, t, false)
	flat.CanCollide = false
	flat.CastShadow = false
	local dir = Vector3.new(vel.X, 0, vel.Z)
	dir = if dir.Magnitude > 0.1 then dir.Unit else Vector3.zero
	local tilt = CFrame.Angles(math.rad(rng:NextNumber(-6, 6)), rng:NextNumber(0, 6.28), math.rad(rng:NextNumber(-6, 6)))
	if src.Shape == Enum.PartType.Ball then
		local d = src.Size.X
		local g = groundUnder(src.Position, { rec.inst, debrisFolder() }) or (src.Position.Y - d / 2)
		g = math.max(g, src.Position.Y - d / 2)
		-- a crushed shrub: a low mat, darker than the standing bush, with clumps dragged the way the
		-- car went (a single tall disc read as a green puck in the Studio review)
		local crushed = src.Color:Lerp(Color3.new(0.12, 0.16, 0.08), 0.3)
		flat.Shape = Enum.PartType.Cylinder
		flat.Color = crushed
		flat.Size = Vector3.new(d * 0.09, d * 1.05, d * 1.05)
		flat.CFrame = CFrame.new(src.Position.X, g + d * 0.035, src.Position.Z) + dir * d * 0.12
		flat.CFrame = flat.CFrame * tilt * CFrame.Angles(0, 0, math.rad(90))
		flat.Parent = debrisFolder()
		local side = if dir.Magnitude > 0 then dir:Cross(Vector3.new(0, 1, 0)) else Vector3.new(1, 0, 0)
		for i = 1, 3 do
			local clump = flat:Clone()
			local w = d * rng:NextNumber(0.35, 0.55)
			local h = d * rng:NextNumber(0.07, 0.11)
			clump.Size = Vector3.new(h, w, w)
			clump.Color = crushed:Lerp(src.Color, rng:NextNumber(0, 0.6))
			local at = Vector3.new(src.Position.X, g + h * 0.4 + 0.02 * i, src.Position.Z)
				+ dir * d * rng:NextNumber(0.35, 0.75)
				+ side * d * rng:NextNumber(-0.45, 0.45)
			clump.CFrame = CFrame.new(at) * CFrame.Angles(math.rad(rng:NextNumber(-8, 8)), rng:NextNumber(0, 6.28), math.rad(rng:NextNumber(-8, 8)))
				* CFrame.Angles(0, 0, math.rad(90))
			clump.Parent = debrisFolder()
			table.insert(rec.extras, clump)
		end
	else
		local s = src.Size
		local bottom = src.CFrame * CFrame.new(0, -s.Y / 2, 0)
		local goalSize = Vector3.new(s.X * 1.06, math.max(0.3, s.Y * 0.28), s.Z * 1.3)
		local goal = (bottom * CFrame.new(0, goalSize.Y / 2, 0)) + dir * 0.6
		flat.Parent = debrisFolder()
		if debris then
			TweenService:Create(flat, TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Size = goalSize, CFrame = goal }):Play()
		else
			flat.Size = goalSize
			flat.CFrame = goal
		end
	end
	table.insert(rec.extras, flat)
	if not debris then
		return {}
	end
	local n = math.clamp(math.floor(src.Size.X * src.Size.Z / 3), 5, 10)
	return leafBits(src, vel, n)
end

local function topple(rec: Rec, parts: { Saved }, vel: Vector3, debris: boolean): { BasePart }
	local pole: Saved? = nil
	for _, s in parts do
		if s.part:GetAttribute("Pole") then
			pole = s
			break
		end
	end
	if not pole then
		local best = -1
		for _, s in parts do
			local _, len = upAxis(s.part)
			if not s.part:GetAttribute("Stay") and len > best then
				best = len
				pole = s
			end
		end
	end
	if not pole then
		return {}
	end
	local cutY = rec.ground + STUB
	local stub = cut(copy(pole.part, pole.t, false), -math.huge, cutY)
	if stub then
		stub.CanCollide = false
		stub.Parent = debrisFolder()
		table.insert(rec.extras, stub)
	end
	if not debris then
		return {}
	end
	local root = cut(copy(pole.part, pole.t, true), cutY, math.huge)
	if not root then
		return {}
	end
	local out: { BasePart } = { root }
	local f = debrisFolder()
	for _, s in parts do
		if s ~= pole and not s.part:GetAttribute("Stay") then
			local c = copy(s.part, s.t, true)
			local w = Instance.new("WeldConstraint")
			w.Part0 = root
			w.Part1 = c
			w.Parent = c
			c.Parent = f
			table.insert(out, c)
		end
	end
	root.Parent = f
	local flat = Vector3.new(vel.X, 0, vel.Z)
	local speed = flat.Magnitude
	local dir = if speed > 0.1 then flat.Unit else Vector3.xAxis
	local _, h = upAxis(root)
	-- pivoting over its foot: the foot stands still, the top moves at 0.7 of the car's speed
	local w = math.clamp(0.7 * speed / math.max(h, 1), 0.8, 4)
	root.AssemblyLinearVelocity = dir * (w * h / 2) + Vector3.new(0, 1.5, 0)
	root.AssemblyAngularVelocity = Vector3.new(0, 1, 0):Cross(dir) * w
	return out
end

local function smash(rec: Rec, vel: Vector3, withDebris: boolean)
	if rec.broken then
		return
	end
	rec.broken = true
	local cam = workspace.CurrentCamera
	local debris = withDebris and cam ~= nil and (cam.CFrame.Position - rec.centre).Magnitude < Breakables.DEBRIS_RANGE
	-- what it looked like, before hiding
	local before = #rec.saved
	hide(rec, rec.inst)
	local own: { Saved } = {}
	for i = before + 1, #rec.saved do
		table.insert(own, rec.saved[i])
	end
	local linked: { Saved } = {}
	for _, v in rec.inst:GetChildren() do
		if v:IsA("ObjectValue") and v.Name == "Linked" then
			watchLinked(rec, v, linked)
		end
	end
	local f = debrisFolder()
	local loose: { BasePart } = {}
	local style = rec.style
	if style == "Topple" then
		loose = topple(rec, own, vel, debris)
	elseif style == "Flatten" then
		for _, s in own do
			if not s.part:GetAttribute("Stay") then
				for _, b in flatten(rec, s.part, s.t, vel, debris) do
					table.insert(loose, b)
				end
			end
		end
	elseif debris then
		for _, s in own do
			if not s.part:GetAttribute("Stay") then
				local pieces = { copy(s.part, s.t, true) }
				if style == "Splinter" then
					pieces = planks(pieces[1])
				end
				for _, c in pieces do
					c.Parent = f
					fling(c, vel, if style == "Splinter" then 0.6 else 0.75, if style == "Splinter" then 11 else 7)
					table.insert(loose, c)
				end
			end
		end
	end
	if debris then
		for _, s in linked do
			local c = copy(s.part, s.t, true)
			c.Parent = f
			fling(c, vel, 0.1, 1)
			table.insert(loose, c)
		end
	end
	addGroup(loose, rec)
end

------------------------------------------------------------------------------------------------
-- Index

local function unindex(rec: Rec)
	for _, k in rec.cells do
		local list = grid[k]
		if list then
			local i = table.find(list, rec)
			if i then
				table.remove(list, i)
			end
			if #list == 0 then
				grid[k] = nil
			end
		end
	end
	table.clear(rec.cells)
end

local function onBrokenChanged(rec: Rec)
	local at = rec.inst:GetAttribute("BrokenAt")
	if at ~= nil then
		rec.confirmed = true
		if not rec.broken then
			local v = rec.inst:GetAttribute("HitVel")
			local vel = if typeof(v) == "Vector3" then v else Vector3.zero
			-- debris only for a fresh hit (a prop streaming in long after shows just broken)
			local fresh = type(at) == "number" and workspace:GetServerTimeNow() - at < 3
			smash(rec, vel, fresh)
		end
	elseif rec.broken then
		restore(rec)
	end
end

local function add(inst: Instance)
	if recs[inst] then
		return
	end
	local kind = inst:GetAttribute("Breakable")
	local k = if type(kind) == "string" then Breakables.Kinds[kind] else nil
	if not k then
		return
	end
	local pivot: CFrame
	if inst:IsA("Model") then
		pivot = inst:GetPivot()
	elseif inst:IsA("BasePart") then
		pivot = inst.CFrame
	else
		return
	end
	local frame, half = hitBox(inst, pivot, pivot.Y)
	if not frame then
		return
	end
	local rec: Rec = {
		inst = inst,
		kind = kind :: string,
		style = k.style,
		ground = pivot.Y,
		frame = frame,
		half = half,
		centre = frame.Position,
		reach = half.Magnitude,
		cells = {},
		broken = false,
		predictedAt = nil,
		confirmed = false,
		saved = {},
		guis = {},
		lights = {},
		shared = {},
		extras = {},
		conn = nil,
		linkConns = {},
	}
	recs[inst] = rec
	local c, r = rec.centre, rec.reach
	for cx = math.floor((c.X - r) / CELL), math.floor((c.X + r) / CELL) do
		for cz = math.floor((c.Z - r) / CELL), math.floor((c.Z + r) / CELL) do
			local kk = key(cx, cz)
			local list = grid[kk]
			if not list then
				list = {}
				grid[kk] = list
			end
			table.insert(list, rec)
			table.insert(rec.cells, kk)
		end
	end
	rec.conn = inst:GetAttributeChangedSignal("BrokenAt"):Connect(function()
		onBrokenChanged(rec)
	end)
	if inst:GetAttribute("BrokenAt") ~= nil then
		onBrokenChanged(rec)
	end
end

local function remove(inst: Instance)
	local rec = recs[inst]
	if not rec then
		return
	end
	recs[inst] = nil
	unindex(rec)
	if rec.conn then
		rec.conn:Disconnect()
	end
	unwatchLinked(rec)
	for _, e in rec.extras do
		e:Destroy()
	end
	table.clear(rec.extras)
	-- streaming out: what it hid outside itself (a linked bulb string) stands again, or passes
	-- to the other broken pole that holds it
	release(rec)
end

------------------------------------------------------------------------------------------------
-- The car

local function onStep(dt: number)
	local model = DriveController.vehicle()
	if not model then
		return
	end
	local chassis = model:FindFirstChild("Chassis")
	if not chassis or not chassis:IsA("BasePart") or chassis.Anchored then
		return
	end
	local v = chassis.AssemblyLinearVelocity
	local speed = v.Magnitude
	if speed < Breakables.MIN_SPEED then
		return
	end
	local cf = chassis.CFrame
	-- the body (the chassis is 0.9 of the car), from under the floor to over the cockpit
	local hx, hz = chassis.Size.X / 1.8 + 0.2, chassis.Size.Z / 1.8 + 0.2
	local la = speed * math.max(dt, 1 / 60) * 2 + 0.6
	local vl = cf:VectorToObjectSpace(v).Unit * la
	local half = Vector3.new(hx + math.abs(vl.X) / 2, 2.1 + math.abs(vl.Y) / 2, hz + math.abs(vl.Z) / 2)
	local box = cf * CFrame.new(vl.X / 2, 0.5 + vl.Y / 2, vl.Z / 2)
	local p = box.Position
	local r = half.Magnitude
	stamp += 1
	local hit: { Rec } = {}
	for cx = math.floor((p.X - r) / CELL), math.floor((p.X + r) / CELL) do
		for cz = math.floor((p.Z - r) / CELL), math.floor((p.Z + r) / CELL) do
			local list = grid[key(cx, cz)]
			if list then
				for _, rec in list do
					if seen[rec] ~= stamp then
						seen[rec] = stamp
						if not rec.broken and (rec.centre - p).Magnitude < r + rec.reach and boxesOverlap(box, half, rec.frame, rec.half) then
							table.insert(hit, rec)
						end
					end
				end
			end
		end
	end
	if #hit == 0 then
		return
	end
	local spec = DriveController.spec()
	local carKg = if spec then spec.massKg else 500
	for _, rec in hit do
		local before = v
		v *= 1 - Breakables.speedLoss(carKg, rec.kind)
		rec.predictedAt = os.clock()
		smash(rec, before, true)
		if hitEvent then
			hitEvent:FireServer(rec.inst, before)
		end
	end
	chassis.AssemblyLinearVelocity = v
end

local function housekeeping()
	while true do
		task.wait(0.5)
		local now = os.clock()
		for _, g in table.clone(groups) do
			if not g.fading and now - g.born > Breakables.DEBRIS_LIFE then
				fadeGroup(g)
			end
		end
		for _, rec in recs do
			if rec.broken and not rec.confirmed and rec.predictedAt and now - rec.predictedAt > Breakables.PREDICT_TIMEOUT then
				restore(rec)
			end
		end
		table.clear(seen)
	end
end

function Controller.init()
	if UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled then
		maxDebris = Breakables.MAX_DEBRIS_TOUCH
	end
	hitEvent = Net.event("HitProp")
	CollectionService:GetInstanceAddedSignal(Breakables.TAG):Connect(add)
	CollectionService:GetInstanceRemovedSignal(Breakables.TAG):Connect(remove)
	for _, inst in CollectionService:GetTagged(Breakables.TAG) do
		add(inst)
	end
	RunService.PreSimulation:Connect(onStep)
	task.spawn(housekeeping)
end

return Controller
