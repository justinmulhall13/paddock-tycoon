--!strict
-- Layout checker: every tier stays inside the plot with margin and out of the paddock, and
-- separate sections keep room for kerbs + run-off + barriers. Run: luau tools/check_tracks.luau
local Tracks = require("../src/shared/Config/Tracks")
local HALF_X, HALF_Z, PADDOCK_Z, MARGIN = 320, 250, -162, 14
local ok = true
for _, t in Tracks.Tiers do
	local P = Tracks.expand(t)
	local n = #P
	local d = { 0 }
	for i = 2, n do
		d[i] = d[i - 1] + math.sqrt((P[i][1] - P[i - 1][1]) ^ 2 + (P[i][2] - P[i - 1][2]) ^ 2)
	end
	local total = d[n] + math.sqrt((P[1][1] - P[n][1]) ^ 2 + (P[1][2] - P[n][2]) ^ 2)
	local hw = t.width / 2
	local need = if t.tier == 0 then t.width + 12 else t.width + 28
	local problems = {}
	local minSep, where = math.huge, ""
	for i = 1, n do
		local p = P[i]
		if math.abs(p[1]) + hw + MARGIN > HALF_X or p[2] + hw + MARGIN > HALF_Z then
			table.insert(problems, ("outside plot at (%.0f,%.0f)"):format(p[1], p[2]))
		end
		if p[2] - hw < PADDOCK_Z + 10 then
			table.insert(problems, ("paddock at (%.0f,%.0f)"):format(p[1], p[2]))
		end
		for j = i + 1, n do
			local along = math.min(d[j] - d[i], total - (d[j] - d[i]))
			if along > t.width * 3.5 then
				local sep = math.sqrt((p[1] - P[j][1]) ^ 2 + (p[2] - P[j][2]) ^ 2)
				if sep < minSep then
					minSep = sep
					where = ("(%.0f,%.0f)-(%.0f,%.0f)"):format(p[1], p[2], P[j][1], P[j][2])
				end
			end
		end
	end
	local good = #problems == 0 and minSep >= need
	ok = ok and good
	print(("%s %-18s len %5.0f  closest sections %5.1f (need %d)  %s"):format(
		if good then "OK " else "BAD", t.name, total, minSep, need, problems[1] or (if minSep < need then where else "")))
end
print(if ok then "all layouts OK" else "fix layouts")
