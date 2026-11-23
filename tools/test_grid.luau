--!strict
-- Grand Prix grid boxes (play-test 2026-11-23: "the player always starts first"). Run from the
-- repo root:  luau tools/test_grid.luau
-- Races.gridSlots gives each entrant a random box and the AI the rest. Checks, over many draws:
--   * every box from 1 to the grid size is used exactly once, entrants and AI together
--   * the AI boxes come front to back (RaceService fills them with its slowest-first order)
--   * a lone player lands in every box of a full grid, near evenly (pole is no longer a given)
--   * more entrants than boxes: only as many entrants as boxes get one
local Races = require("../src/shared/Config/Races")

local failures = 0
local function check(ok: boolean, msg: string, ...: any)
	if not ok then
		failures += 1
		print("FAIL " .. string.format(msg, ...))
	end
end

local seed = 4242
local function pick(n: number): number
	seed = (seed * 1103515245 + 12345) % 2147483648
	return math.floor(seed / 2147483648 * n) + 1
end

-- 1. a partition of the grid, the AI front to back
for players = 0, 4 do
	for total = math.max(players, 1), Races.MAX_GRID do
		for _ = 1, 50 do
			local mine, ai = Races.gridSlots(players, total, pick)
			check(#mine == players and #mine + #ai == total, "%d entrants, %d cars: %d + %d boxes", players, total, #mine, #ai)
			local seen: { [number]: boolean } = {}
			for _, s in mine do
				check(s >= 1 and s <= total and not seen[s], "%d/%d: entrant box %d repeated or off the grid", players, total, s)
				seen[s] = true
			end
			for k, s in ai do
				check(s >= 1 and s <= total and not seen[s], "%d/%d: AI box %d repeated or off the grid", players, total, s)
				seen[s] = true
				check(k == 1 or s > ai[k - 1], "%d/%d: AI boxes not front to back", players, total)
			end
		end
	end
end

-- 2. a lone player on a full grid starts anywhere
do
	local total = Races.AI_FILL_TO
	local counts = table.create(total, 0)
	local N = 8000
	for _ = 1, N do
		local mine = Races.gridSlots(1, total, pick)
		counts[mine[1]] += 1
	end
	for slot, c in counts do
		check(math.abs(c - N / total) < N / total * 0.15, "box %d drawn %d times in %d (want about %d)", slot, c, N, N // total)
	end
	print(("lone player over %d races: %s"):format(N, table.concat(counts, " ")))
end

-- 3. more entrants than boxes
do
	local mine, ai = Races.gridSlots(Races.MAX_GRID + 3, Races.MAX_GRID, pick)
	check(#mine == Races.MAX_GRID and #ai == 0, "an over-full grid gives %d entrants boxes and %d to the AI", #mine, #ai)
end

if failures > 0 then
	error(("%d grid check(s) failed"):format(failures))
end
print("all grid tests passed")
