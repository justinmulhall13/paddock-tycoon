--!strict
-- Dumps Emberfrost Island for previews and checks (stdout, plain text).
--   luau --codegen tools/dump_island.luau -a grid natural 20 > out.txt   natural ground, 20-stud cells
--   luau --codegen tools/dump_island.luau -a grid final 16 > out.txt     final ground (faces, roads, hub)
--   luau --codegen tools/dump_island.luau -a roads > roads.txt           sampled centrelines
-- Grid format: "grid <x0> <z0> <cell> <nx> <nz>", then nz rows of heights (0.1 studs, z ascending),
-- then nz rows of material letters (see MATS) and nz rows of zone codes (base 36).
local IslandShape = require("../src/shared/Island/IslandShape")
local RoadPath = require("../src/shared/Island/RoadPath")
local Island = require("../src/shared/Config/Island")

local MATS = {
	"Asphalt",
	"Ground",
	"Basalt",
	"CrackedLava",
	"Slate",
	"Sandstone",
	"Limestone",
	"Grass",
	"LeafyGrass",
	"Sand",
	"Rock",
	"Snow",
	"Water",
	"Air",
}
local LETTER = "abcdefghijklmn"
local INDEX: { [string]: number } = {}
for i, m in MATS do
	INDEX[m] = i
end

local args = { ... }
local mode = args[1] or "grid"

if mode == "meta" then
	for _, pk in Island.Peaks do
		-- the summit: the highest natural ground within 300 of the peak centre
		local bx, bz, bh = pk.x, pk.z, -math.huge
		for dx = -300, 300, 25 do
			for dz = -300, 300, 25 do
				if dx * dx + dz * dz <= 90000 then
					local h = IslandShape.natural(pk.x + dx, pk.z + dz)
					if h > bh then
						bx, bz, bh = pk.x + dx, pk.z + dz, h
					end
				end
			end
		end
		print(("peak|%s|%.0f|%.0f|%.0f"):format(pk.name, bx, bz, bh))
	end
	for _, pd in Island.Pads do
		print(("pad|%s|%.0f|%.0f|%.0f|%.0f|%.0f"):format(pd.name, pd.x, pd.z, pd.hx, pd.hz, pd.y))
	end
	for _, r in Island.Regions do
		print(("region|%s|%.0f|%.0f"):format(r.name, r.x, r.z))
	end
	for _, po in Island.POIs do
		print(("poi|%s|%.0f|%.0f|%s"):format(po.name, po.x, po.z, po.kind))
	end
	for _, b in Island.Bridges do
		print(("bridge|%s|%.0f|%.0f|%.0f|%.0f"):format(b.name, b.axisZ, b.halfLength, b.towerX, b.anchorX))
	end
	for _, il in Island.Islets do
		print(("islet|%s|%.0f|%.0f"):format(il.name, il.x, il.z))
	end
	return
end

if mode == "roads" then
	for _, p in RoadPath.all() do
		print(("road %s %s %s %s %.1f %d"):format(p.id, p.class, p.kind, (p.name:gsub(" ", "_")), p.length, p.n))
		local rows = {}
		for k = 1, p.n do
			local st = RoadPath.structureAt(p, p.ss[k])
			local code = if st == nil then "-" else st.kind:sub(1, 1)
			local nat = IslandShape.natural(p.xs[k], p.zs[k])
			table.insert(rows, ("%.1f,%.1f,%.2f,%.1f,%s,%.1f"):format(p.xs[k], p.zs[k], p.ys[k], p.ss[k], code, nat))
		end
		print(table.concat(rows, " "))
	end
	return
end

local which = args[2] or "natural"
local cell = tonumber(args[3]) or 20
local half = tonumber(args[4]) or Island.MAP_HALF
local x0, z0 = -half, -half
local nx = math.floor(2 * half / cell) + 1
local nz = nx
IslandShape.init()
local H = table.create(nx * nz, 0)
local ZN = table.create(nx * nz, 0)
local D = table.create(nx * nz, 0)
local CH = 256
for cj = 0, math.ceil(nz * cell / CH) - 1 do
	for ci = 0, math.ceil(nx * cell / CH) - 1 do
		local bx0, bz0 = x0 + ci * CH, z0 + cj * CH
		local pieces = if which == "final" then RoadPath.piecesIn(bx0, bz0, bx0 + CH, bz0 + CH, IslandShape.CUT_REACH + 40) else nil
		for j = math.ceil((bz0 - z0) / cell), math.min(nz - 1, math.ceil((bz0 + CH - z0) / cell) - 1) do
			for i = math.ceil((bx0 - x0) / cell), math.min(nx - 1, math.ceil((bx0 + CH - x0) / cell) - 1) do
				local x, z = x0 + i * cell, z0 + j * cell
				local h, zone, d
				if which == "final" then
					h, zone, d = IslandShape.sample(x, z, pieces)
				else
					h, zone, d = IslandShape.natural(x, z)
				end
				local k = j * nx + i + 1
				H[k], ZN[k], D[k] = h, zone, d
			end
		end
	end
end
print(("grid %d %d %d %d %d"):format(x0, z0, cell, nx, nz))
for j = 0, nz - 1 do
	local row = table.create(nx, "")
	for i = 0, nx - 1 do
		local h = H[j * nx + i + 1]
		row[i + 1] = if h < -1e8 then "nan" else ("%.1f"):format(h)
	end
	print(table.concat(row, " "))
end
for j = 0, nz - 1 do
	local row = table.create(nx, "")
	for i = 0, nx - 1 do
		local k = j * nx + i + 1
		local h = H[k]
		local m
		if h < -1e8 then
			m = "Air"
		elseif h < Island.WATER_Y - 0.5 and ZN[k] ~= IslandShape.Zone.Lava then
			m = "Water"
		else
			local hl = H[j * nx + math.max(i - 1, 0) + 1]
			local hr = H[j * nx + math.min(i + 1, nx - 1) + 1]
			local hd = H[math.max(j - 1, 0) * nx + i + 1]
			local hu = H[math.min(j + 1, nz - 1) * nx + i + 1]
			if hl < -1e8 then
				hl = h
			end
			if hr < -1e8 then
				hr = h
			end
			if hd < -1e8 then
				hd = h
			end
			if hu < -1e8 then
				hu = h
			end
			local gx, gz = (hr - hl) / (2 * cell), (hu - hd) / (2 * cell)
			local slope = math.deg(math.atan(math.sqrt(gx * gx + gz * gz)))
			m = IslandShape.material(ZN[k], h, slope, x0 + i * cell, z0 + j * cell, D[k])
		end
		local idx = INDEX[m] or 2
		row[i + 1] = LETTER:sub(idx, idx)
	end
	print(table.concat(row, ""))
end
for j = 0, nz - 1 do
	local row = table.create(nx, "")
	for i = 0, nx - 1 do
		local zc = ZN[j * nx + i + 1]
		row[i + 1] = ("0123456789abcdefghijklmnopqrstuvwxyz"):sub(zc + 1, zc + 1)
	end
	print(table.concat(row, ""))
end
