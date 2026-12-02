--!strict
-- The pad guide's choices (src/client/Controllers/PadGuidePick.luau): which buy pad it leads to,
-- when it shows, and where the trail's lights stand along the route.
-- Run: luau tools/test_pad_guide.luau   (from the repo root). Errors when a check fails.
local Pick = require("../src/client/Controllers/PadGuidePick")

local failures, checks = 0, 0
local function check(ok: boolean, msg: string)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end
local function near(a: number, b: number, eps: number?): boolean
	return math.abs(a - b) <= (eps or 1e-6)
end

type Pad = Pick.Pad
local function pad(id: string, x: number, z: number, price: number, y: number?): Pad
	return { id = id, x = x, y = y or 0, z = z, price = price }
end

------------------------------------------------------------------------------------------------
-- choose

do
	local shoes = pad("shoes", 40, 0, 50)
	local sign = pad("sign", -60, 0, 30)
	local car = pad("car", 100, 0, 90)
	local pads = { shoes, sign, car }

	check(Pick.choose(pads, 10, 0, 0, 0, nil) == nil, "nothing affordable: wanted no pad")
	check(Pick.choose({}, 1e9, 0, 0, 0, nil) == nil, "no pads: wanted no pad")
	check(Pick.choose(pads, 60, 0, 0, 0, nil) == sign, "two affordable: wanted the cheapest (sign $30)")
	check(Pick.choose(pads, 30, 0, 0, 0, nil) == sign, "exactly enough cash counts as affordable")
	check(Pick.choose(pads, 1000, 0, 0, 0, nil) == sign, "all affordable: wanted the cheapest")

	-- equal prices: the nearer one
	local a = pad("a", 80, 0, 20)
	local b = pad("b", -30, 0, 20)
	check(Pick.choose({ a, b }, 100, 0, 0, 0, nil) == b, "equal prices: wanted the nearer pad")

	-- the pad already led to stays while it is affordable, even when a cheaper one comes up
	check(Pick.choose(pads, 1000, 0, 0, 0, "car") == car, "sticky: switched away from the pad being led to")
	check(Pick.choose(pads, 60, 0, 0, 0, "car") == sign, "the pad led to is no longer affordable: wanted the cheapest")
	check(Pick.choose(pads, 1000, 0, 0, 0, "gone") == sign, "the pad led to was bought (gone): wanted the cheapest")

	-- an affordable pad right beside the player goes first, sticky or not
	check(Pick.choose(pads, 1000, 30, 0, 0, "car") == shoes, "a pad 10 studs away: wanted it before the far one")
	check(Pick.choose(pads, 1000, 30, 0, 0, nil) == shoes, "a pad 10 studs away: wanted it before the cheapest")
	check(Pick.choose(pads, 40, 30, 0, 0, nil) == sign, "a pad close by but too dear: wanted the affordable one")
	-- ...but not one on the floor above or below
	local upstairs = pad("floor2", 0, 0, 5, 28)
	local pads2 = { upstairs, car }
	check(Pick.choose(pads2, 1000, 0, 0, 2, "car") == car, "a pad on the floor above counted as close by")
	check(Pick.choose(pads2, 1000, 0, 0, 2, nil) == upstairs, "the cheapest is upstairs: wanted it")
	check(Pick.choose(pads2, 1000, 3, 28, 2, "car") == upstairs, "on the pad's floor and close: wanted it")
	-- of two close by, the nearer
	local c1 = pad("c1", 10, 0, 70)
	local c2 = pad("c2", 5, 5, 80)
	check(Pick.choose({ c1, c2, sign }, 1000, 0, 0, 0, nil) == c2, "two close by: wanted the nearer")
end

------------------------------------------------------------------------------------------------
-- onPad, show, onPlot

do
	local p = pad("p", 10, 10, 1, 0.4)
	check(Pick.onPad(p, 10, 3, 10), "standing on the pad centre: not on it")
	check(Pick.onPad(p, 13, 3, 10), "3 studs from the centre: not on it")
	check(not Pick.onPad(p, 15, 3, 10), "5 studs from the centre: on it")
	check(not Pick.onPad(p, 10, 15, 10), "on the floor above: on it")

	local g: Pick.Gate = { synced = true, plot = true, onPlot = true, race = false, panel = false, target = true, onTarget = false }
	check(Pick.show(g), "everything clear: guide hidden")
	for _, k in { "synced", "plot", "onPlot", "target" } do
		local h = table.clone(g) :: any
		h[k] = false
		check(not Pick.show(h), k .. " false: guide shown")
	end
	for _, k in { "race", "panel", "onTarget" } do
		local h = table.clone(g) :: any
		h[k] = true
		check(not Pick.show(h), k .. " true: guide shown")
	end

	check(Pick.onPlot(0, 0) and Pick.onPlot(319, -249) and Pick.onPlot(-320, 250), "inside the fence: off the plot")
	check(not Pick.onPlot(321, 0) and not Pick.onPlot(0, -251), "outside the fence: on the plot")
end

------------------------------------------------------------------------------------------------
-- over, bought: the guide goes only once walking onto the pad bought it (Services/BuyPads' edge)

do
	local a = pad("a", 0, 0, 50)
	local b = pad("b", 5, 0, 60)
	local up = pad("up", 0, 0, 10, 12)
	check(Pick.over({ a, b }, 0.5, 3, 0) == a and Pick.over({ a, b }, 4.6, 3, 0) == b, "over: wanted the nearest pad in reach")
	check(Pick.over({ a, b }, 20, 3, 0) == nil, "over: a pad 15 studs off counted as underfoot")
	check(Pick.over({ up }, 0, 3, 0) == nil, "over: the pad on the floor above counted as underfoot")
	check(not Pick.onPad(a, 3.3, 3, 0), "3.3 studs off: on it, but Services/BuyPads (REACH 3.4) may not see it yet")

	-- walked on, on foot, with the cash: bought, and it stays bought while they stand there
	check(Pick.bought(nil, false, a, false, false, 100), "walked on with the cash: not bought")
	check(Pick.bought("a", true, a, false, false, 0), "still on it after paying: no longer bought")
	-- driven onto: not bought, and hopping out on it does not buy it either
	check(not Pick.bought(nil, false, a, false, true, 100), "driven onto: bought")
	check(not Pick.bought("a", false, a, false, false, 100), "hopped out on the pad: bought")
	-- on it before it was affordable: not bought when the cash comes in
	check(not Pick.bought(nil, false, a, false, false, 10), "walked on without the cash: bought")
	check(not Pick.bought("a", false, a, false, false, 100), "the pad turned affordable underfoot: bought")
	-- the next pad of a chain comes up underfoot (new id), or the pad moved under them: not bought
	check(not Pick.bought("a", true, b, true, false, 100), "a new pad came up underfoot: bought")
	check(not Pick.bought("a", true, a, true, false, 100), "the pad moved under the player: bought")
	-- straight from one pad onto the next: that one buys
	check(Pick.bought("a", false, b, false, false, 100), "stepped from one pad onto the next: not bought")
	check(not Pick.bought("a", true, nil, false, false, 100), "off every pad: bought")
end

------------------------------------------------------------------------------------------------
-- route: measure, project, at

do
	-- an L: 30 along X, then up a 12-stud stair rise over 16 along Z (20 long), then 10 along X
	local xs = { 0, 30, 30, 40 }
	local ys = { 0, 0, 12, 12 }
	local zs = { 0, 0, 16, 16 }
	local cum = {}
	local total = Pick.measure(xs, ys, zs, 4, cum)
	check(near(total, 60) and near(cum[2], 30) and near(cum[3], 50), ("route length %.2f, wanted 60"):format(total))

	local s, d = Pick.project(xs, ys, zs, cum, 4, 12, 0, 3)
	check(near(s, 12) and near(d, 3), ("projection onto the first leg: s %.2f d %.2f"):format(s, d))
	s, d = Pick.project(xs, ys, zs, cum, 4, -5, 0, 0)
	check(near(s, 0) and near(d, 5), "before the start: clamped to the start")
	s, d = Pick.project(xs, ys, zs, cum, 4, 50, 12, 16)
	check(near(s, 60) and near(d, 10), "past the end: clamped to the end")
	s = Pick.project(xs, ys, zs, cum, 4, 30, 6, 8)
	check(near(s, 40), ("halfway up the stair: s %.2f, wanted 40"):format(s))

	local x, y, z = Pick.at(xs, ys, zs, cum, 4, 40)
	check(near(x, 30) and near(y, 6) and near(z, 8), "the point halfway up the stair")
	x, y, z = Pick.at(xs, ys, zs, cum, 4, 55)
	check(near(x, 35) and near(y, 12) and near(z, 16), "the point on the last leg")
	x = Pick.at(xs, ys, zs, cum, 4, -3)
	check(near(x, 0), "before the start: clamped")
	x = Pick.at(xs, ys, zs, cum, 4, 99)
	check(near(x, 40), "past the end: clamped")

	-- a route of one point (the player is at the pad)
	local one = {}
	check(Pick.measure({ 5 }, { 0 }, { 5 }, 1, one) == 0, "one-point route: not 0 long")
	check(near((Pick.project({ 5 }, { 0 }, { 5 }, one, 1, 5, 0, 8)), 0), "one-point route: projection not 0")
end

------------------------------------------------------------------------------------------------
-- crumbs: the trail's lights stay put as the player walks

do
	local first, last = Pick.crumbs(0, 60, 4, 5, 40)
	check(first == 1 and last == 13, ("60-stud route: lights %d..%d, wanted 1..13 (none within 5 of the pad)"):format(first, last))
	first, last = Pick.crumbs(9, 60, 4, 5, 40)
	check(first == 3 and last == 13, "9 studs along: the lights behind the player went")
	-- the lights ahead keep their spots (light k at k * 4) as the player walks
	local f1 = Pick.crumbs(9.5, 60, 4, 5, 40)
	local f2 = Pick.crumbs(11.9, 60, 4, 5, 40)
	check(f1 == f2, "walking within one spacing moved the lights")
	first, last = Pick.crumbs(0, 400, 4, 5, 36)
	check(last - first + 1 == 36, "a long route: more than the light budget")
	first, last = Pick.crumbs(57, 60, 4, 5, 40)
	check(last < first, "at the pad: lights still showing")
end

print(("pad guide: %d checks, %d failures"):format(checks, failures))
if failures > 0 then
	error("pad guide checks failed")
end
