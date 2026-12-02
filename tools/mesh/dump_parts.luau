--!nocheck
-- Prints the Grand Prix Motorbike's PART geometry as BodyKit builds it beside the mesh body (the
-- chassis, forks, wheels' tyres and hubs, swingarm, pegs...), one line a part, for
-- tools/mesh/render.py's offline renders. Runs on the mocked Roblox (tools/lib/rbxmock) with the
-- mesh route stubbed on (each channel a placeholder MeshPart, skipped here):
--   python3 tools/lib/islandbundle.py tools/mesh/dump_parts.luau && luau build/dump_parts.luau
-- line: ["rider "] shape name px py pz rx ry rz ux uy uz bx by bz sx sy sz r g b transparency (studs)
local MeshKit = REQ("src/shared/Vehicle/MeshKit")
local BodyKit = REQ("src/shared/Vehicle/BodyKit")
local io_prefix = ""
-- the mock's Vector3 is a table: let BodyKit.addDriver's typeof checks see it (getfenv turns off
-- the builtin fast path for this chunk)
local env = getfenv(1)
local V3meta = getmetatable(Vector3.new(0, 0, 0))
local realTypeof = typeof
env.typeof = function(v)
	if type(v) == "table" and getmetatable(v) == V3meta then
		return "Vector3"
	end
	return realTypeof(v)
end
MeshKit.available = function()
	return true, "ok"
end
MeshKit.baked = function(_key, make, _styles, prefix)
	local out = {}
	for name in make() do
		local p = Instance.new("MeshPart")
		p.Name = prefix .. name
		table.insert(out, p)
	end
	return out, "stub"
end
local model = BodyKit.build("Moto")
BodyKit.addDriver(model)
local fig = model:FindFirstChild("Driver")
for _, p in model:GetDescendants() do
	if p:IsA("BasePart") and not p:IsA("MeshPart") and p.Transparency < 1 then
		local inFig = false
		local a = p.Parent
		while a do
			if a == fig then
				inFig = true
			end
			a = a.Parent
		end
		if inFig then
			io_prefix = "rider "
		else
			io_prefix = ""
		end
		local shape = if p:IsA("WedgePart") then "W" elseif p:IsA("Part") then tostring(p.Shape) else "Block"
		if p:FindFirstChildOfClass("SpecialMesh") then
			shape = "Ball"
		end
		local cf = p.CFrame
		local r, u, b = cf.RightVector, cf.UpVector, -cf.LookVector
		local c = p.Color
		print(io_prefix .. string.format("%s %s %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %.4f %d %d %d %.2f", shape, p.Name, cf.X, cf.Y, cf.Z, r.X, r.Y, r.Z, u.X, u.Y, u.Z, b.X, b.Y, b.Z, p.Size.X, p.Size.Y, p.Size.Z, math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5), p.Transparency))
	end
end
