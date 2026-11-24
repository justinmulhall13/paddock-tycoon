--!strict
-- Shuffled music rotation for Controllers/Ambience. Each zone (paddock, race) owns one playlist.
-- The tracks are dealt from a shuffle bag: every playable track plays once per pass, each pass is
-- freshly shuffled, and a pass never opens with the track that closed the one before (no
-- immediate repeats across the seam). A track that fails to load is marked failed and skipped
-- from then on; once every track has failed, next() returns nil until resetFailed().
-- Pure Luau: tools/test_playlist.luau checks it.
--
-- API:
--   Playlist.new(count, rand?)   rand(n) returns a whole number in 1..n (math.random by default)
--   Playlist.next(p) -> number?  index of the next track to play (nil when none is playable)
--   Playlist.markFailed(p, i)    track i will not be dealt again
--   Playlist.resetFailed(p)      give every failed track another chance
--   Playlist.playable(p)         how many tracks are not marked failed

local Playlist = {}

export type Playlist = {
	count: number,
	bag: { number }, -- the rest of the current pass, dealt from the end
	last: number?, -- the track most recently dealt (and not since marked failed)
	prev: number?, -- the one dealt before it
	failed: { [number]: boolean },
	rand: (number) -> number,
}

local function defaultRand(n: number): number
	return math.random(n)
end

function Playlist.new(count: number, rand: ((number) -> number)?): Playlist
	return {
		count = math.max(0, math.floor(count)),
		bag = {},
		last = nil,
		prev = nil,
		failed = {},
		rand = rand or defaultRand,
	}
end

function Playlist.playable(p: Playlist): number
	local n = 0
	for i = 1, p.count do
		if not p.failed[i] then
			n += 1
		end
	end
	return n
end

local function roll(p: Playlist, n: number): number
	return math.clamp(math.floor(p.rand(n)), 1, n)
end

-- A new pass: every playable track once, Fisher-Yates shuffled. Dealt from the end, so the last
-- slot is played first; it is kept off the track that just played whenever there is a choice.
local function refill(p: Playlist)
	local bag = {}
	for i = 1, p.count do
		if not p.failed[i] then
			table.insert(bag, i)
		end
	end
	for i = #bag, 2, -1 do
		local j = roll(p, i)
		bag[i], bag[j] = bag[j], bag[i]
	end
	local n = #bag
	if n > 1 and bag[n] == p.last then
		local j = roll(p, n - 1)
		bag[n], bag[j] = bag[j], bag[n]
	end
	p.bag = bag
end

function Playlist.next(p: Playlist): number?
	for _ = 1, 2 do
		while #p.bag > 0 do
			local i = table.remove(p.bag) :: number
			if not p.failed[i] then -- tracks marked failed mid-pass are dropped as they come up
				p.prev = p.last
				p.last = i
				return i
			end
		end
		refill(p)
	end
	return nil
end

function Playlist.markFailed(p: Playlist, i: number)
	if i >= 1 and i <= p.count then
		p.failed[i] = true
		-- the track heard before a failed one is what the next track must not repeat
		if p.last == i then
			p.last = p.prev
		end
	end
end

function Playlist.resetFailed(p: Playlist)
	table.clear(p.failed)
end

return Playlist
