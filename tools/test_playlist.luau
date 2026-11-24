--!strict
-- Music rotation checks (Util/Playlist, used by Controllers/Ambience). Run: luau tools/test_playlist.luau
-- (from the repo root). Exits with an error when a check fails.
local Playlist = require("../src/shared/Util/Playlist")
local Sounds = require("../src/shared/Config/Sounds")

local failures = 0
local function check(ok: boolean, msg: string)
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end

-- a small seeded generator, so a failure reproduces
local function lcg(seed: number): (number) -> number
	local s = seed
	return function(n: number): number
		s = (s * 1103515245 + 12345) % 2147483648
		return s % n + 1
	end
end

-- 1. Every pass plays each track exactly once; no track ever follows itself, across the seams too.
for _, count in { 2, 3, 5, 7 } do
	for seed = 1, 200 do
		local p = Playlist.new(count, lcg(seed))
		local last: number? = nil
		for pass = 1, 6 do
			local seen = {}
			for _ = 1, count do
				local i = Playlist.next(p)
				check(i ~= nil, `count {count} seed {seed}: a track is dealt`)
				if i then
					check(i >= 1 and i <= count, `count {count} seed {seed}: index {i} in range`)
					check(not seen[i], `count {count} seed {seed} pass {pass}: track {i} dealt twice in one pass`)
					check(i ~= last, `count {count} seed {seed} pass {pass}: track {i} repeated back to back`)
					seen[i] = true
					last = i
				end
			end
		end
	end
end

-- 2. The order is shuffled, not fixed: with 7 tracks, different seeds open differently, and the
-- passes of one playlist differ from each other.
do
	local openers = {}
	for seed = 1, 50 do
		local i = Playlist.next(Playlist.new(7, lcg(seed)))
		if i then
			openers[i] = true
		end
	end
	local n = 0
	for _ in openers do
		n += 1
	end
	check(n >= 5, `shuffled openers: {n} distinct of 7`)

	local p = Playlist.new(7, lcg(99))
	local passes = {}
	for pass = 1, 4 do
		local order = {}
		for k = 1, 7 do
			order[k] = tostring(Playlist.next(p))
		end
		passes[pass] = table.concat(order, ",")
	end
	check(passes[1] ~= passes[2] or passes[2] ~= passes[3] or passes[3] ~= passes[4], "each pass is reshuffled")
end

-- 3. A failed track is skipped from then on, and the track before it is still not repeated next.
for seed = 1, 200 do
	local p = Playlist.new(5, lcg(seed))
	local heard = Playlist.next(p) :: number
	local bad = Playlist.next(p) :: number
	Playlist.markFailed(p, bad)
	check(Playlist.playable(p) == 4, `seed {seed}: four playable after one failure`)
	local prev = heard
	for _ = 1, 30 do
		local i = Playlist.next(p)
		check(i ~= nil and i ~= bad, `seed {seed}: failed track {bad} skipped`)
		check(i ~= prev, `seed {seed}: no repeat around a failed track`)
		prev = i :: number
	end
end

-- 4. Rotation continues: a run of failures mid-pass neither restarts at track 1 nor stalls.
do
	local p = Playlist.new(6, lcg(7))
	local first = Playlist.next(p) :: number
	local second = Playlist.next(p) :: number
	Playlist.markFailed(p, second)
	local third = Playlist.next(p) :: number
	check(third ~= first and third ~= second, "rotation moves on past a failure")
end

-- 5. Everything failed: next() is nil (no busy loop); resetFailed brings the tracks back.
do
	local p = Playlist.new(3, lcg(3))
	for _ = 1, 3 do
		local i = Playlist.next(p)
		if i then
			Playlist.markFailed(p, i)
		end
	end
	check(Playlist.playable(p) == 0, "all three failed")
	check(Playlist.next(p) == nil, "nothing playable gives nil")
	Playlist.resetFailed(p)
	check(Playlist.next(p) ~= nil, "resetFailed makes the tracks playable again")
end

-- 6. One track and no tracks.
do
	local one = Playlist.new(1, lcg(1))
	check(Playlist.next(one) == 1 and Playlist.next(one) == 1, "a single track keeps playing")
	check(Playlist.next(Playlist.new(0)) == nil, "an empty playlist gives nil")
end

-- 7. The default generator (math.random) works too.
do
	local p = Playlist.new(4)
	local last: number? = nil
	for _ = 1, 40 do
		local i = Playlist.next(p)
		check(i ~= nil and i ~= last, "default generator: no back-to-back repeat")
		last = i
	end
end

-- 8. The configured playlists: sizes as designed, every entry a Roblox asset id, no duplicates
-- within or across them, and the retired soundtrack is gone.
do
	local retired = { ["rbxassetid://1836371100"] = true, ["rbxassetid://100001805913571"] = true }
	local all = {}
	local function list(name: string, tracks: any, lo: number, hi: number)
		check(type(tracks) == "table", `{name} is a list`)
		if type(tracks) ~= "table" then
			return
		end
		check(#tracks >= lo and #tracks <= hi, `{name} has {#tracks} tracks (want {lo} to {hi})`)
		for _, id in tracks do
			check(type(id) == "string" and string.match(id, "^rbxassetid://%d+$") ~= nil, `{name}: {id} is an asset id`)
			check(not retired[id], `{name}: {id} is the retired soundtrack`)
			check(not all[id], `{name}: {id} is listed twice`)
			all[id] = true
		end
	end
	list("MusicPaddock", (Sounds :: any).MusicPaddock, 5, 7)
	list("MusicRace", (Sounds :: any).MusicRace, 4, 6)
	check((Sounds :: any).MusicLofi == nil, "MusicLofi is retired")
end

if failures > 0 then
	error(`{failures} playlist check(s) failed`)
end
print("playlist: all checks passed")
