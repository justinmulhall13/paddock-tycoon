--!strict
-- Shared colours/materials for builders. Team colours come from Config.Teams.
local Palette = {}

Palette.Grass = Color3.fromRGB(84, 134, 60)
Palette.GrassDark = Color3.fromRGB(76, 124, 54)
Palette.Dirt = Color3.fromRGB(132, 100, 68)
Palette.DirtDark = Color3.fromRGB(104, 78, 52)
Palette.AsphaltOld = Color3.fromRGB(92, 92, 94)
Palette.Asphalt = Color3.fromRGB(50, 50, 53)
Palette.Line = Color3.fromRGB(238, 238, 232)
Palette.LineOld = Color3.fromRGB(196, 192, 180)
Palette.KerbRed = Color3.fromRGB(206, 32, 36)
Palette.KerbWhite = Color3.fromRGB(240, 240, 236)
Palette.Gravel = Color3.fromRGB(196, 176, 140)
Palette.Concrete = Color3.fromRGB(178, 178, 172)
Palette.ConcreteDark = Color3.fromRGB(120, 120, 118)
Palette.Steel = Color3.fromRGB(150, 156, 162)
Palette.SteelDark = Color3.fromRGB(70, 74, 80)
Palette.Wood = Color3.fromRGB(150, 110, 70)
Palette.WoodDark = Color3.fromRGB(105, 76, 48)
Palette.Hay = Color3.fromRGB(214, 180, 96)
Palette.Tyre = Color3.fromRGB(28, 28, 30)
Palette.Glass = Color3.fromRGB(150, 196, 220)
Palette.White = Color3.fromRGB(242, 242, 240)
Palette.Black = Color3.fromRGB(22, 22, 24)
Palette.Orange = Color3.fromRGB(255, 120, 20)
Palette.RunoffBlue = Color3.fromRGB(40, 90, 190)
-- Dirt Track (tier 0): a backyard track nobody paid for
Palette.DirtDry = Color3.fromRGB(150, 118, 80)
Palette.DirtDamp = Color3.fromRGB(100, 75, 52)
Palette.Rut = Color3.fromRGB(86, 64, 45)
Palette.Mud = Color3.fromRGB(74, 57, 42)
Palette.Puddle = Color3.fromRGB(96, 92, 80)
Palette.DeadGrass = Color3.fromRGB(164, 146, 86)
Palette.DeadGrassDark = Color3.fromRGB(126, 114, 68)
Palette.Weed = Color3.fromRGB(92, 122, 50)
Palette.Rust = Color3.fromRGB(128, 70, 40)
Palette.RustDark = Color3.fromRGB(88, 50, 34)
Palette.Plywood = Color3.fromRGB(216, 196, 152)
Palette.Brick = Color3.fromRGB(152, 74, 54)
Palette.Rope = Color3.fromRGB(206, 182, 124)
Palette.Tape = Color3.fromRGB(232, 72, 40)
Palette.Paint = Color3.fromRGB(228, 224, 208) -- spray paint, already a bit dirty
Palette.HayOld = Color3.fromRGB(156, 142, 104)

export type TeamColors = { primary: Color3, secondary: Color3, accent: Color3 }

function Palette.team(team: any): TeamColors
	return {
		primary = Color3.fromHex(team.primary),
		secondary = Color3.fromHex(team.secondary),
		accent = Color3.fromHex(team.accent),
	}
end

return Palette
