--!strict
-- The player's own racing helmet while they drive (owner, 2026-12-03: "slap a helmet on me"). Built
-- from parts like the AI driver figures' helmets (BodyKit.addDriver, GhostCars): a round shell in the
-- car's Primary colour with a Secondary crown stripe front to back and a dark visor band round
-- the face (the Grand Prix Motorbike rider's look). No assets, no marks.
--
-- VehicleService puts it on when the owner takes the seat of anything but a bicycle or the Sky
-- Shuttle, and takes it off when the seat empties (getting out, a death, a respawn) or the car is
-- removed. It is built on the server, inside the character, so every player in the race sees it
-- through normal replication, and it goes away with the character if anything is missed. Every
-- part is welded to the Head (a Weld with a fixed C0, so it follows the head whatever pose the
-- client writes: RiderRig pitches a motorbike rider's head), Massless (the seated driver must not
-- move the car's centre of mass) and takes no collisions, queries or touches.
--
-- The hats, hair and face accessories on the head would poke through the shell, so they are
-- hidden (Handle.Transparency 1) while it is on; each one's own transparency is kept in an
-- attribute on its Handle, so taking the helmet off puts back exactly what was there.
--
-- Sized from the head: an R15 MeshPart head by its Size, a classic (R6, or R15 with a SpecialMesh)
-- head by its mesh (the "Head" mesh type draws about Size.Y * Scale.Y each way), so scaled and
-- Rthro avatars get a helmet that fits.

local Helmet = {}

export type Colours = {
	primary: Color3,
	secondary: Color3,
	accent: Color3,
}

local NAME = "DriverHelmet"
local HID = "HelmetHidTransparency" -- on a hidden accessory's Handle: its Transparency before
local SHELL = 1.3 -- shell diameter over the head's largest visual size
local RISE = 0.1 -- shell centre above the head centre, in head heights (the chin shows under it)
local BACK = 0.04 -- shell centre behind the head centre, in head depths
local STRIPE_W = 0.16 -- crown stripe width, in shell diameters
local STRIPE_OVER = 1.02 -- crown stripe diameter over the shell's (it stands proud of it)
-- the visor: a dark disc on the vertical axis set forward in the shell, so only its front arc
-- shows, wrapping round the face (the motorbike rider's visor, BodyKit moto figure)
local VISOR_H = 0.22 -- band height, in shell diameters
local VISOR_DROP = 0.07 -- band centre under the shell centre, in shell diameters (eye level)
local VISOR_FORWARD = 0.06 -- disc centre ahead of the shell centre, in shell diameters
local VISOR_PROUD = 0.02 -- band front ahead of the shell's front, in shell diameters
local VISOR_COLOUR = Color3.fromRGB(18, 20, 24) -- BodyKit.addDriver's visor
local HEAD_MIN, HEAD_MAX = 0.5, 6 -- studs: a head size outside this is a broken rig (clamped)

-- accessories that sit on the head (by the attachment they are worn on)
local HEAD_ATTACHMENTS = {
	HatAttachment = true,
	HairAttachment = true,
	FaceFrontAttachment = true,
	FaceCenterAttachment = true,
}

-- Every vehicle class but the pedal bicycles (no helmet on a city bike) and the Sky Shuttle (a
-- closed cabin, a pilot's seat) is driven in a helmet.
function Helmet.wears(class: string): boolean
	return class ~= "Bicycle" and class ~= "Helicopter"
end

-- The head's visual size in its own space (X wide, Y tall, Z deep).
function Helmet.headSize(head: BasePart): Vector3
	local size = head.Size
	local mesh = head:FindFirstChildOfClass("SpecialMesh")
	if mesh and mesh.MeshType == Enum.MeshType.Head then
		local h = size.Y * mesh.Scale.Y
		size = Vector3.new(h, h, h)
	elseif mesh and mesh.MeshType == Enum.MeshType.FileMesh then
		-- an old file-mesh head: its mesh's own extents are unknown here, its part is close
		local h = math.min(size.X, size.Y, size.Z) * mesh.Scale.Y
		size = Vector3.new(h, h, h)
	end
	local function c(v: number): number
		return math.clamp(v, HEAD_MIN, HEAD_MAX)
	end
	return Vector3.new(c(size.X), c(size.Y), c(size.Z))
end

-- The helmet's parts in head space: name, shape, size, offset from the head, which colour.
export type Piece = {
	name: string,
	shape: Enum.PartType,
	size: Vector3,
	offset: CFrame,
	colour: string, -- "Primary" | "Secondary" | "Visor"
}

function Helmet.layout(headSize: Vector3): { Piece }
	local d = SHELL * math.max(headSize.X, headSize.Y, headSize.Z)
	local centre = Vector3.new(0, RISE * headSize.Y, BACK * headSize.Z)
	local visorD = 2 * (0.5 + VISOR_PROUD - VISOR_FORWARD) * d
	return {
		{
			name = "Shell",
			shape = Enum.PartType.Ball,
			size = Vector3.new(d, d, d),
			offset = CFrame.new(centre),
			colour = "Primary",
		},
		{
			-- a disc on the X axis through the shell's centre: a band over the crown front to back
			name = "Stripe",
			shape = Enum.PartType.Cylinder,
			size = Vector3.new(STRIPE_W * d, STRIPE_OVER * d, STRIPE_OVER * d),
			offset = CFrame.new(centre),
			colour = "Secondary",
		},
		{
			-- (a cylinder's axis is its X: turned a quarter about Z to stand upright)
			name = "Visor",
			shape = Enum.PartType.Cylinder,
			size = Vector3.new(VISOR_H * d, visorD, visorD),
			offset = CFrame.new(centre + Vector3.new(0, -VISOR_DROP * d, -VISOR_FORWARD * d)) * CFrame.Angles(0, 0, math.pi / 2),
			colour = "Visor",
		},
	}
end

-- Whether an accessory is worn on the head (hats, hair, glasses): its Handle carries one of the
-- head's attachment names, or its weld holds it to the Head.
function Helmet.onHead(acc: Instance, head: BasePart): boolean
	if not acc:IsA("Accessory") then
		return false
	end
	local handle = acc:FindFirstChild("Handle")
	if not (handle and handle:IsA("BasePart")) then
		return false
	end
	for _, d in handle:GetChildren() do
		if d:IsA("Attachment") and HEAD_ATTACHMENTS[d.Name] then
			return true
		end
		if d:IsA("Weld") and (d.Part0 == head or d.Part1 == head) then
			return true
		end
	end
	return false
end

-- Hide one head accessory (once: a second call keeps the first saved transparency).
function Helmet.hide(acc: Instance)
	local handle = acc:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") and handle:GetAttribute(HID) == nil then
		handle:SetAttribute(HID, handle.Transparency)
		handle.Transparency = 1
	end
end

local function restore(character: Instance)
	for _, d in character:GetDescendants() do
		if d:IsA("BasePart") then
			local was = d:GetAttribute(HID)
			if type(was) == "number" then
				d.Transparency = was
				d:SetAttribute(HID, nil)
			end
		end
	end
end

function Helmet.find(character: Instance): Model?
	local m = character:FindFirstChild(NAME)
	return if m and m:IsA("Model") then m else nil
end

-- Put the helmet on (replacing one already there, so a re-entry never stacks two). Returns nil
-- when the character has no Head.
function Helmet.put(character: Model, colours: Colours): Model?
	local head = character:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then
		return nil
	end
	local old = Helmet.find(character)
	if old then
		old:Destroy()
	end
	local model = Instance.new("Model")
	model.Name = NAME
	for _, p in Helmet.layout(Helmet.headSize(head)) do
		local part = Instance.new("Part")
		part.Name = p.name
		part.Shape = p.shape
		part.Size = p.size
		part.CFrame = head.CFrame * p.offset
		part.Anchored = false
		part.Massless = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = true
		part.TopSurface = Enum.SurfaceType.Smooth
		part.BottomSurface = Enum.SurfaceType.Smooth
		if p.colour == "Visor" then
			part.Color = VISOR_COLOUR
			part.Material = Enum.Material.Glass
			part.Reflectance = 0.3
		else
			part.Color = if p.colour == "Primary" then colours.primary else colours.secondary
			part.Material = Enum.Material.SmoothPlastic
			part.Reflectance = 0.1
		end
		local weld = Instance.new("Weld")
		weld.Name = "HelmetWeld"
		weld.Part0 = head
		weld.Part1 = part
		weld.C0 = p.offset
		weld.Parent = part
		part.Parent = model
	end
	for _, d in character:GetChildren() do
		if Helmet.onHead(d, head) then
			Helmet.hide(d)
		end
	end
	model.Parent = character
	return model
end

-- Take it off and show the hidden accessories again (safe to call with no helmet on).
function Helmet.remove(character: Instance)
	local m = Helmet.find(character)
	if m then
		m:Destroy()
	end
	restore(character)
end

return Helmet
