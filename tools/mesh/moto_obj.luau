--!strict
-- Prints the Grand Prix Motorbike's mesh body (src/shared/Vehicle/MotoMesh) as Wavefront OBJ, in
-- studs in BodyKit's frame: one object per channel, "Body<Channel>", "WheelF<Channel>",
-- "WheelR<Channel>". The luau CLI cannot write files, so redirect it:
--   luau tools/mesh/moto_obj.luau > build/moto.obj
-- tools/mesh/render.py runs it for its renders.
local MeshKit = require("../../src/shared/Vehicle/MeshKit")
local MotoMesh = require("../../src/shared/Vehicle/MotoMesh")

-- BodyKit.moto: K = d.wb / 1.45 studs per metre (the Moto's wheelbase is 4.6674 studs; checked
-- against VehicleSpecs by tools/test_moto_mesh.luau)
local K = MotoMesh.K_DEFAULT
local mesh: MeshKit.Mesh = {}
local function prefixed(prefix: string, m: MeshKit.Mesh)
	for name, c in m do
		mesh[prefix .. name] = c
	end
end
prefixed("Body", MotoMesh.build(K, 0.3))
prefixed("WheelF", MotoMesh.wheel(K, true, 0.3, 0.16))
prefixed("WheelR", MotoMesh.wheel(K, false, 0.32, 0.16))
print(MeshKit.toObj(mesh))
