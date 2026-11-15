--!strict
-- Team Vault: the classic tycoon collector. Appears once the team has an AI driver. AI lap
-- winnings pile up here; the owner steps on the pad to bank them. The server writes the amount
-- into the "VaultAmount" label.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Palette = require(script.Parent.Palette)
local Builder = require(script.Parent.Builder)
local Decor = require(script.Parent.Decor)

type Ctx = Builder.Ctx

-- Plot-local spot in the yard, between the owner door and the west fence of the Starter Yard
-- (Config/Land keeps buy pads off it), the collect pad facing the track.
local VX, VZ = -108, -186
local GOLD = Color3.fromRGB(222, 182, 64)
local INK = Color3.fromRGB(24, 26, 30)

local function vault(ctx: Ctx, m: Model)
	local base = ctx.CF(VX, 0, VZ, 180) -- local -Z of this frame faces the track (+Z)
	local function P(size: Vector3, off: CFrame, props: Geometry.PartProps): Part
		return Geometry.part(m, size, base * off, props)
	end
	-- plinth and safe body
	P(Vector3.new(12, 1, 10), CFrame.new(0, 0.5, 1), { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "VaultPlinth" })
	local body = P(Vector3.new(10, 10, 7), CFrame.new(0, 6, 2.5), { Color = INK, Material = Enum.Material.Metal, Name = "VaultBody" })
	P(Vector3.new(10.4, 0.6, 7.4), CFrame.new(0, 11.3, 2.5), { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "VaultCap" })
	-- round door with spokes on the front face (front = local -Z)
	local doorCF = base * CFrame.new(0, 5.5, -1.15) * CFrame.Angles(0, math.rad(90), 0) -- +X of doorCF = out of the face
	Geometry.cylinder(m, 0.3, 7, doorCF, { Color = GOLD, Material = Enum.Material.Metal, Reflectance = 0.15, Name = "VaultDoor" })
	Geometry.cylinder(m, 0.3, 2, doorCF * CFrame.new(0.3, 0, 0), { Color = INK, Material = Enum.Material.Metal, Name = "VaultHub" })
	for k = 0, 2 do
		local a = k * math.pi / 3
		-- each spoke 0.06 further out than the last, so the crossing faces never share a plane
		Geometry.part(m, Vector3.new(0.25, 0.4, 4.4), doorCF * CFrame.new(0.4 + k * 0.06, 0, 0) * CFrame.Angles(a, 0, 0), {
			Color = INK,
			Material = Enum.Material.Metal,
			Name = "VaultSpoke",
		})
	end
	-- amount screen above the door
	local screen = P(Vector3.new(8, 1.6, 0.2), CFrame.new(0, 10.0, -1.1), { Color = INK, Material = Enum.Material.SmoothPlastic, Name = "VaultScreen" })
	local gui = Decor.label(screen, Enum.NormalId.Front, "$0", Color3.fromRGB(120, 255, 150), { pps = 24, glow = true, bg = INK, name = "VaultGui" })
	local text = gui:FindFirstChild("Text", true)
	if text then
		text.Name = "VaultAmount"
	end
	local sign = P(Vector3.new(10.4, 1.4, 0.3), CFrame.new(0, 12.3, 2.5), { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "VaultSign" })
	for _, face in { Enum.NormalId.Front, Enum.NormalId.Back } do
		Decor.label(sign, face, "TEAM VAULT", ctx.colors.secondary, { pps = 20 })
	end
	-- collect pad in front
	local padCF = base * CFrame.new(0, 0.1, -8) * CFrame.Angles(0, 0, math.rad(90))
	local pad = Geometry.cylinder(m, 0.2, 7, padCF, { Color = INK, Material = Enum.Material.SmoothPlastic, Name = "VaultPad" })
	local ring = Geometry.cylinder(m, 0.2, 6, padCF + Vector3.new(0, 0.1, 0), {
		Color = Color3.fromRGB(120, 255, 150),
		Material = Enum.Material.Neon,
		CanCollide = false,
		Name = "VaultPadGlow",
	})
	Geometry.cylinder(m, 0.25, 5, padCF + Vector3.new(0, 0.175, 0), { Color = INK, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "VaultPadInner" })
	local _ = ring
	CollectionService:AddTag(pad, "VaultPad")
	local _ = body
end

Builder.register({
	{
		name = "Vault",
		signature = function(ctx: Ctx)
			return if ctx.derived.aiDrivers > 0 then "v1" else nil
		end,
		build = vault,
	},
})

return {}
