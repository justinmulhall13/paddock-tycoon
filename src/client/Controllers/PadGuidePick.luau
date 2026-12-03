--!strict
-- The pad guide's choices (client Controllers/PadGuide), pure so tools/test_pad_guide.luau can run
-- them without Roblox: what the FIND NEXT button does, which buy pad to lead to, whether the guide
-- shows, when a lead ends, and where along the route the trail's lights stand.
--
-- On demand (2026-12-03, the owner: the always-on trail was too much): nothing shows until the
-- player presses FIND NEXT (press). A press leads to the pad choose picks; a second press stops it;
-- with nothing affordable it says how much more cash the cheapest pad needs (pressText) and draws
-- nothing. A lead ends (keep) once walking onto the pad bought it, when the pad is gone from the
-- list (bought), when nothing on the plot is affordable any more, on entering a race, or after
-- TIMEOUT seconds. Leaving the plot or opening a panel only hides it while the lead lasts.
--
-- Which pad (choose): only pads the player can pay for right now (a pad they can't afford would
-- not buy when they reach it, and stepping off and back on is the only way to buy one that turns
-- green under your feet). Of those:
--   1. one within NEAR studs on the same floor (|dy| < FLOOR), the nearest: it's right there;
--   2. else the pad already led to, while it stays affordable (no switching mid-walk);
--   3. else the cheapest (the nearest of equal prices): cheapest first is what grows income fastest
--      (tools/sim.luau's greedy player).
--
-- Whether it shows (show): FIND NEXT asked for it, the profile has synced, the player owns a plot and stands on it, they
-- are not entered in a race, no panel is open (the "OpenPanel" attribute), a pad is chosen, and
-- they have not already bought it by walking on (onTarget).
--
-- Walked on (over, bought): Services/BuyPads buys on the edge, when an unseated player moves onto
-- an affordable pad. Driving onto one, standing on it when it turns affordable, or a pad coming up
-- under your feet (the next one in a chain, a new floor) buys nothing until you step off and back
-- on, so the guide keeps showing then: its ring round your feet says "this one".
--
-- The route is a polyline (parallel x / y / z arrays, from the player to the pad). The trail's
-- lights stand every SPACING studs of route measured from its start, so they stay put while the
-- player walks along it; the ones behind the player go and new ones come in ahead (crumbs).
--
-- API: PadGuidePick.press(gate, pads, cash, px, py, pz, skip) -> (Press, Pad?) (what FIND NEXT does)
--      PadGuidePick.pressText(press, pad, cash, money) -> string? (the toast, nil for none)
--      PadGuidePick.without(pads, skip) -> { Pad } (the list with the pad `skip` left out)
--      PadGuidePick.padKey(key) -> boolean (whether DPadLeft works FIND NEXT now)
--      PadGuidePick.keep(lead) -> boolean (whether a lead goes on)
--      PadGuidePick.choose(pads, cash, px, py, pz, current) -> Pad?
--      PadGuidePick.onPad(pad, px, py, pz) -> boolean
--      PadGuidePick.over(pads, px, py, pz) -> Pad? (the pad the player stands on, the nearest)
--      PadGuidePick.bought(prevId, prevBought, over, appeared, seated, cash) -> boolean
--      PadGuidePick.show(gate) -> boolean
--      PadGuidePick.measure(xs, ys, zs, n, cum) -> total length (fills cum: length up to each point)
--      PadGuidePick.project(xs, ys, zs, cum, n, px, py, pz) -> (s, distance)
--      PadGuidePick.at(xs, ys, zs, cum, n, s) -> (x, y, z)
--      PadGuidePick.crumbs(s, total, spacing, endGap, max) -> (first, last) (light k stands at k * spacing)
--      PadGuidePick.onPlot(lx, lz) -> boolean (plot-local position inside the fence)
local PadGuidePick = {}

export type Pad = { id: string, x: number, y: number, z: number, price: number }
export type Gate = {
	asked: boolean, -- FIND NEXT is leading (pressed, and the lead has not ended)
	synced: boolean,
	plot: boolean, -- owns a plot
	onPlot: boolean, -- stands inside its fence
	race: boolean, -- entered in a Grand Prix
	panel: boolean, -- a menu panel is open
	target: boolean, -- a pad was chosen
	onTarget: boolean, -- already standing on it
}

PadGuidePick.REACH = 3.2 -- flat studs from a pad's centre that count as on it (inside Services/BuyPads REACH 3.4,
-- so the guide never goes while the server does not yet see the player on the pad)
PadGuidePick.FLOOR = 6 -- a pad within this height of the player is on their floor (HQ storeys are 12 apart)
PadGuidePick.NEAR = 16 -- an affordable pad this close (flat, same floor) is led to first
PadGuidePick.HALF_X = 320 -- the plot fence, plot-local (Config/World PLOT_SIZE_X / 2, PLOT_SIZE_Z / 2)
PadGuidePick.HALF_Z = 250
PadGuidePick.TIMEOUT = 60 -- seconds a FIND NEXT lead lasts at most (any pad on a plot is well under
-- that away on foot: about 600 studs of path at walking speed, half that sprinting)

-- What a FIND NEXT press does:
--   "stop"  a lead was on: it ends
--   "lead"  leads to the pad returned
--   "short" nothing affordable: the pad returned is the cheapest (the toast says how much more)
--   "none"  no pads at all to buy right now (everything bought, or the vehicle pads still locked)
--   "away"  not on their own plot (the guide only works there)
--   "claim" no plot claimed yet
--   "race"  entered in a Grand Prix
--   "wait"  the profile or the pads have not arrived yet (nothing to say)
export type Press = "stop" | "lead" | "short" | "none" | "away" | "claim" | "race" | "wait"
export type PressGate = {
	on: boolean, -- a lead is on now
	synced: boolean,
	claimed: boolean, -- the player has a plot (PlotIndex)
	plot: boolean, -- and its pads have arrived (PadSpots)
	onPlot: boolean, -- stands inside its fence
	race: boolean, -- entered in a Grand Prix
}
export type Lead = {
	now: number,
	since: number, -- when FIND NEXT started it
	race: boolean,
	onTarget: boolean, -- walking onto the pad led to has bought it
	gone: boolean, -- the pad led to is no longer in the list (bought, or the plot changed)
	lost: boolean, -- on the plot with the pads in, and nothing affordable to lead to
}

local function flat(p: Pad, px: number, pz: number): number
	local dx, dz = p.x - px, p.z - pz
	return math.sqrt(dx * dx + dz * dz)
end

local function dist(p: Pad, px: number, py: number, pz: number): number
	local dx, dy, dz = p.x - px, p.y - py, p.z - pz
	return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function PadGuidePick.choose(pads: { Pad }, cash: number, px: number, py: number, pz: number, current: string?): Pad?
	local cur: Pad? = nil
	local cheapest: Pad? = nil
	local cheapestD = math.huge
	local nearest: Pad? = nil
	local nearestD = math.huge
	for _, p in pads do
		if p.price > cash then
			continue
		end
		if p.id == current then
			cur = p
		end
		local d = dist(p, px, py, pz)
		if cheapest == nil or p.price < cheapest.price or (p.price == cheapest.price and d < cheapestD) then
			cheapest, cheapestD = p, d
		end
		local f = flat(p, px, pz)
		if f <= PadGuidePick.NEAR and math.abs(p.y - py) < PadGuidePick.FLOOR and f < nearestD then
			nearest, nearestD = p, f
		end
	end
	return nearest or cur or cheapest
end

-- The pads with `skip` left out (the list itself when there is nothing to skip). The controller
-- keeps the pad a press skipped out of every choice while that lead lasts: the pad stays listed
-- until the server's PadSpots come, and choose's rule 1 would pick it again under the player's feet.
function PadGuidePick.without(pads: { Pad }, skip: string?): { Pad }
	if skip == nil then
		return pads
	end
	local list = {}
	for _, p in pads do
		if p.id ~= skip then
			table.insert(list, p)
		end
	end
	return list
end

-- Whether the gamepad's DPadLeft works FIND NEXT right now. Not while a panel is open, the how-to-play
-- cards are up, or the gamepad's menu selection is on a button: there DPadLeft moves the selection,
-- so it passes on (a press would steal it, or start a lead hidden behind the panel, or toast over it).
export type PadKey = {
	selected: boolean, -- GuiService.SelectedObject is set
	panel: boolean, -- the "OpenPanel" attribute
	tutorial: boolean, -- the "TutorialOpen" attribute
}
function PadGuidePick.padKey(k: PadKey): boolean
	return not k.selected and not k.panel and not k.tutorial
end

-- What a FIND NEXT press does (see Press). `skip`: a pad to leave out, the one the player has just
-- bought by walking onto it (it is still in the list until the server's PadSpots come).
function PadGuidePick.press(g: PressGate, pads: { Pad }, cash: number, px: number, py: number, pz: number, skip: string?): (Press, Pad?)
	if g.on then
		return "stop", nil
	end
	if not g.synced then
		return "wait", nil
	end
	if g.race then
		return "race", nil
	end
	if not g.claimed then
		return "claim", nil
	end
	if not g.plot then
		return "wait", nil
	end
	if not g.onPlot then
		return "away", nil
	end
	local list = PadGuidePick.without(pads, skip)
	local pick = PadGuidePick.choose(list, cash, px, py, pz, nil)
	if pick then
		return "lead", pick
	end
	local cheapest: Pad? = nil
	local cheapestD = math.huge
	for _, p in list do
		local d = dist(p, px, py, pz)
		if cheapest == nil or p.price < cheapest.price or (p.price == cheapest.price and d < cheapestD) then
			cheapest, cheapestD = p, d
		end
	end
	if cheapest then
		return "short", cheapest
	end
	return "none", nil
end

-- The toast for a press, plain words (no "Need $x more" start: that is the failed-buy wording
-- UI/Notify turns into a cash-pack nudge). `money` formats cash (Shared/Util/Format.cash).
function PadGuidePick.pressText(v: Press, p: Pad?, cash: number, money: (number) -> string): string?
	if v == "short" and p then
		return ("You need %s more for the next buy pad"):format(money(math.max(1, math.ceil(p.price - cash))))
	elseif v == "none" then
		return "No buy pads to find right now"
	elseif v == "away" then
		return "Go back to your paddock to find the next buy pad"
	elseif v == "claim" then
		return "Claim a paddock first"
	elseif v == "race" then
		return "Finish the race first"
	end
	return nil
end

-- Whether a FIND NEXT lead goes on.
function PadGuidePick.keep(l: Lead): boolean
	return l.now - l.since < PadGuidePick.TIMEOUT and not l.race and not l.onTarget and not l.gone and not l.lost
end

-- Whether the player (feet or root, any height within FLOOR) stands on the pad.
function PadGuidePick.onPad(p: Pad, px: number, py: number, pz: number): boolean
	return flat(p, px, pz) <= PadGuidePick.REACH and math.abs(py - p.y) < PadGuidePick.FLOOR
end

-- The pad the player stands on (the nearest when two are in reach), or nil.
function PadGuidePick.over(pads: { Pad }, px: number, py: number, pz: number): Pad?
	local best: Pad? = nil
	local bestD = math.huge
	for _, p in pads do
		local f = flat(p, px, pz)
		if f < bestD and PadGuidePick.onPad(p, px, py, pz) then
			best, bestD = p, f
		end
	end
	return best
end

-- Whether standing on `over` means it was bought by walking on: the same pad as the last tick keeps
-- its verdict (prevBought), unless it has just come up (appeared: new, or moved, since the last
-- tick); a pad newly under the player counts only on foot (not seated), with the cash for it, and
-- when the player moved onto it rather than it appearing under them.
function PadGuidePick.bought(prevId: string?, prevBought: boolean, over: Pad?, appeared: boolean, seated: boolean, cash: number): boolean
	if not over or appeared then
		return false
	end
	if over.id == prevId then
		return prevBought
	end
	return not seated and over.price <= cash
end

function PadGuidePick.show(g: Gate): boolean
	return g.asked and g.synced and g.plot and g.onPlot and not g.race and not g.panel and g.target and not g.onTarget
end

function PadGuidePick.onPlot(lx: number, lz: number): boolean
	return math.abs(lx) <= PadGuidePick.HALF_X and math.abs(lz) <= PadGuidePick.HALF_Z
end

-- Fills cum[i] with the route length from point 1 to point i; returns the whole length.
function PadGuidePick.measure(xs: { number }, ys: { number }, zs: { number }, n: number, cum: { number }): number
	cum[1] = 0
	for i = 2, n do
		local dx, dy, dz = xs[i] - xs[i - 1], ys[i] - ys[i - 1], zs[i] - zs[i - 1]
		cum[i] = cum[i - 1] + math.sqrt(dx * dx + dy * dy + dz * dz)
	end
	return if n >= 1 then cum[n] else 0
end

-- The point of the route nearest (px, py, pz): its distance along the route, and how far off it
-- the player is.
function PadGuidePick.project(xs: { number }, ys: { number }, zs: { number }, cum: { number }, n: number, px: number, py: number, pz: number): (number, number)
	if n < 1 then
		return 0, math.huge
	end
	local bestS, bestD2 = 0, math.huge
	do
		local dx, dy, dz = px - xs[1], py - ys[1], pz - zs[1]
		bestD2 = dx * dx + dy * dy + dz * dz
	end
	for i = 2, n do
		local ax, ay, az = xs[i - 1], ys[i - 1], zs[i - 1]
		local ux, uy, uz = xs[i] - ax, ys[i] - ay, zs[i] - az
		local len2 = ux * ux + uy * uy + uz * uz
		local t = 0
		if len2 > 1e-9 then
			t = math.clamp(((px - ax) * ux + (py - ay) * uy + (pz - az) * uz) / len2, 0, 1)
		end
		local qx, qy, qz = ax + ux * t - px, ay + uy * t - py, az + uz * t - pz
		local d2 = qx * qx + qy * qy + qz * qz
		if d2 < bestD2 then
			bestD2 = d2
			bestS = cum[i - 1] + t * (cum[i] - cum[i - 1])
		end
	end
	return bestS, math.sqrt(bestD2)
end

-- The point `s` studs along the route (clamped to its ends).
function PadGuidePick.at(xs: { number }, ys: { number }, zs: { number }, cum: { number }, n: number, s: number): (number, number, number)
	if n < 1 then
		return 0, 0, 0
	end
	if s <= 0 or n == 1 then
		return xs[1], ys[1], zs[1]
	end
	if s >= cum[n] then
		return xs[n], ys[n], zs[n]
	end
	-- binary search for the segment holding s
	local lo, hi = 1, n
	while hi - lo > 1 do
		local mid = (lo + hi) // 2
		if cum[mid] <= s then
			lo = mid
		else
			hi = mid
		end
	end
	local seg = cum[hi] - cum[lo]
	local t = if seg > 1e-9 then (s - cum[lo]) / seg else 0
	return xs[lo] + (xs[hi] - xs[lo]) * t, ys[lo] + (ys[hi] - ys[lo]) * t, zs[lo] + (zs[hi] - zs[lo]) * t
end

-- The trail's lights for a player `s` studs along a route `total` long: light k stands k * spacing
-- along it, from the first one ahead of the player to the last one at least endGap short of the
-- pad, at most `max` of them. last < first when none fit.
function PadGuidePick.crumbs(s: number, total: number, spacing: number, endGap: number, max: number): (number, number)
	local first = math.floor(s / spacing) + 1
	local last = math.min(first + max - 1, math.floor((total - endGap) / spacing))
	return first, last
end

return PadGuidePick
