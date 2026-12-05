--!strict
-- Grand Prix grid boxes (play-test 2026-11-23: "the player always starts first"; owner
-- 2026-12-03: "make the starting position in the races random"). Run from the repo root:
--   luau tools/test_grid.luau
-- Races.gridSlots draws the whole starting order at random, entrants and AI rivals alike.
-- Checks, over many draws:
--   * every box from 1 to the grid size is used exactly once, entrants and AI together
--   * every car, entrant or AI (RaceService hands the AI their boxes in the order it drew their
--     cars, whatever their speed), lands in every box near evenly: the AI no longer fill the boxes
--     left over from the front back, slowest car first
--   * no two cars' boxes follow each other (the first AI is not usually ahead of the second)
--   * a lone player lands in every box of a full grid, near evenly (pole is no longer a given)
--   * more entrants than boxes: only as many entrants as boxes get one
--   * Races.held: an entrant is held by their race until RaceFinished says they are past the flag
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

-- 1. a partition of the grid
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
				local _ = k
			end
		end
	end
end

-- 1b. AI only for a lone entrant: 1 entrant races AI_FILL_TO - 1 AI, 2 or more race no AI
check(Races.aiFill(1) == Races.AI_FILL_TO - 1, "lone entrant gets %d AI (want %d)", Races.aiFill(1), Races.AI_FILL_TO - 1)
for n = 2, 6 do
	check(Races.aiFill(n) == 0, "%d entrants get %d AI (want 0)", n, Races.aiFill(n))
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

-- 3. every car of a mixed grid starts anywhere: 2 entrants and 6 AI (RaceService lists the AI in
-- the order it drew their cars), each car's box near even over every box, and the first AI ahead
-- of the second about half the time
for _, shape in { { 1, Races.AI_FILL_TO }, { 2, Races.AI_FILL_TO }, { 3, Races.MAX_GRID } } do
	local players, total = shape[1], shape[2]
	local N = 12000
	local counts: { { number } } = {}
	for c = 1, total do
		counts[c] = table.create(total, 0)
	end
	local firstAhead = 0
	for _ = 1, N do
		local mine, ai = Races.gridSlots(players, total, pick)
		for c, s in mine do
			counts[c][s] += 1
		end
		for k, s in ai do
			counts[players + k][s] += 1
		end
		if ai[1] and ai[2] and ai[1] < ai[2] then
			firstAhead += 1
		end
	end
	local want = N / total
	for c = 1, total do
		for box = 1, total do
			local got = counts[c][box]
			check(math.abs(got - want) < want * 0.2, "%d entrants, %d cars: car %d (%s) in box %d %d times in %d (want about %d)", players, total, c, if c <= players then "entrant" else "AI", box, got, N, math.floor(want))
		end
	end
	check(math.abs(firstAhead / N - 0.5) < 0.03, "%d entrants, %d cars: the first AI starts ahead of the second in %.0f%% of grids (want about 50%%)", players, total, 100 * firstAhead / N)
	local backAI = counts[total][total]
	print(("%d entrants, %d cars over %d grids: last AI on pole %d, at the back %d; first AI ahead of second %.1f%%"):format(players, total, N, counts[total][1], backAI, 100 * firstAhead / N))
end

-- 4. more entrants than boxes
do
	local mine, ai = Races.gridSlots(Races.MAX_GRID + 3, Races.MAX_GRID, pick)
	check(#mine == Races.MAX_GRID and #ai == 0, "an over-full grid gives %d entrants boxes and %d to the AI", #mine, #ai)
end

-- 5. Races.held: the race holds an entrant until they stand at the leaderboards past the flag
-- (RaceFinished = the race's id; 2026-12-03 review: a finisher used to stay locked out of the menus,
-- the shop and free roam until the results were over)
do
	check(Races.held(4, 4, nil), "an entrant still racing is not held")
	check(not Races.held(4, 4, 4), "a finisher at the leaderboards is still held")
	check(not Races.held(4, nil, nil), "a player who is not entered is held")
	check(not Races.held(5, 4, nil), "an entrant of an older race is held by the new one")
	check(not Races.held(nil, 4, nil), "held with no race on")
	check(Races.held(5, 5, 4), "a finisher of an older race, entered in the new one, is not held by it")
end

if failures > 0 then
	error(("%d grid check(s) failed"):format(failures))
end
print("all grid tests passed")
