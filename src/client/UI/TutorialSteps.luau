--!strict
-- The how-to-play cards' words, when they may show and where a card goes on the screen. Pure: no
-- game or service calls, so tools/test_tutorial.luau requires it straight from the luau CLI.
-- UI/Tutorial draws the cards and reads the real game state into a Gate.
--
--   TutorialSteps.steps(intervalSeconds): { Step }   the cards in order (the Grand Prix interval
--       comes from Config/Races, never written into the words)
--   TutorialSteps.minutes(seconds): string          "1 minute", "15 minutes"
--   TutorialSteps.counter(i, n): string             "STEP 2 OF 5"
--   TutorialSteps.gate(Gate): "show" | "wait" | "never"
--   TutorialSteps.place(W, H, cardW, cardH, target, avoid, bottomReserve, margin): (x, y)
--   TutorialSteps.NEXT, SKIP, DONE                  the button captions
local TutorialSteps = {}

-- What a card points its ring at: the cash panel, a side-menu button by caption, or RaceHud's
-- NEXT RACE pill.
export type Target = "cash" | "PADDOCK" | "HQ" | "SHOP" | "FIND NEXT" | "nextRace"
export type Step = { title: string, body: string, targets: { Target } }
export type Verdict = "show" | "wait" | "never"
export type Gate = {
	seen: boolean?, -- the save's tutorialSeen (nil: not synced, or a server too old to send it)
	replay: boolean, -- the owner's SHOW TUTORIAL (admin panel or /tutorial)
	plot: boolean, -- a paddock is claimed (player attribute PlotIndex)
	openPanel: string?, -- the shared LocalPlayer attribute OpenPanel
	lobbyOpen: boolean, -- the claim panel or its TEAM ... IS YOURS confirmation
	driving: boolean,
	raceLocked: boolean, -- entered in a race that is under way (grid to results)
	resultsUp: boolean, -- RaceHud's results card
	celebrating: boolean, -- Celebrate's banner
}
-- A box on the screen in whole or fractional px: left, top, right, bottom.
export type Box = { l: number, t: number, r: number, b: number }

TutorialSteps.NEXT = "NEXT"
TutorialSteps.SKIP = "SKIP"
TutorialSteps.DONE = "LET'S GO"

local GAP = 12 -- px between a card and what it points at (or keeps clear of)
local PUSHES = 8 -- a candidate slides past at most this many boxes in its way

function TutorialSteps.minutes(seconds: number): string
	local n = math.max(1, math.floor(seconds / 60 + 0.5))
	if n == 1 then
		return "1 minute"
	end
	return ("%d minutes"):format(n)
end

function TutorialSteps.steps(intervalSeconds: number): { Step }
	return {
		{
			title = "EARN CASH",
			body = "Run laps of your own track. Every lap pays cash, and clean laps in a row pay even more.",
			targets = { "cash" },
		},
		{
			title = "BUILD YOUR PADDOCK",
			body = "Walk onto the glowing buy pads to build your paddock and unlock new vehicles. Every upgrade earns you more. FIND NEXT shows the way.",
			targets = { "FIND NEXT" },
		},
		{
			title = "GET HOME FAST",
			body = "Press PADDOCK to teleport back to your paddock from anywhere on the island.",
			targets = { "PADDOCK" },
		},
		{
			title = "GRAND PRIX",
			body = ("A Grand Prix starts every %s. NEXT RACE counts down at the top right. When GO TO RACE shows, press it and pick one of your cars."):format(
				TutorialSteps.minutes(intervalSeconds)
			),
			targets = { "nextRace" },
		},
		{
			title = "HQ AND SHOP",
			body = "HQ opens your garage, where you pick a vehicle and drive. SHOP has optional extras.",
			targets = { "HQ", "SHOP" },
		},
	}
end

function TutorialSteps.counter(i: number, n: number): string
	return ("STEP %d OF %d"):format(i, n)
end

-- "never": already seen (or the server never said, which fails safe) and not replayed.
-- "wait": not now (no paddock yet, a panel or the claim screen is up, driving, racing, results,
-- a celebration); the card comes back on the same step afterwards. "show": a quiet moment.
function TutorialSteps.gate(g: Gate): Verdict
	if not g.replay and g.seen ~= false then
		return "never"
	end
	if not g.plot or g.openPanel ~= nil or g.lobbyOpen or g.driving or g.raceLocked or g.resultsUp or g.celebrating then
		return "wait"
	end
	return "show"
end

local function overlaps(a: Box, b: Box): boolean
	return a.l < b.r and a.r > b.l and a.t < b.b and a.b > b.t
end

-- The first box (the target first, then the avoid list) the card at x, y would cover.
local function firstHit(x: number, y: number, w: number, h: number, target: Box, avoid: { Box }): Box?
	local card = { l = x, t = y, r = x + w, b = y + h }
	if overlaps(card, target) then
		return target
	end
	for _, o in avoid do
		if overlaps(card, o) then
			return o
		end
	end
	return nil
end

-- Where a cardW x cardH card goes on a W x H screen (px, the gui's own frame): beside `target`
-- (right of it, then below it, then left of it), sliding past any `avoid` box in the way, inside
-- `margin` of the edges and above the bottom `bottomReserve` px (the touch thumbstick and jump).
-- With no target, or no candidate that fits, it is centred in the free part of the screen.
-- Always whole pixels.
function TutorialSteps.place(W: number, H: number, cardW: number, cardH: number, target: Box?, avoid: { Box }, bottomReserve: number, margin: number): (number, number)
	local maxX = W - margin - cardW
	local maxY = H - bottomReserve - margin - cardH
	local t = target
	if t and maxX >= margin and maxY >= margin then
		local function clampY(y: number): number
			return math.clamp(y, margin, maxY)
		end
		-- right of the target
		do
			local x, y = t.r + GAP, clampY(t.t)
			for _ = 1, PUSHES do
				local hit = firstHit(x, y, cardW, cardH, t, avoid)
				if not hit then
					break
				end
				x = hit.r + GAP
			end
			if x <= maxX and not firstHit(x, y, cardW, cardH, t, avoid) then
				return math.floor(x), math.floor(y)
			end
		end
		-- below it, lined up with the target's nearer screen edge
		do
			local x = if (t.l + t.r) / 2 > W / 2 then t.r - cardW else t.l
			x = math.clamp(x, margin, maxX)
			local y = t.b + GAP
			for _ = 1, PUSHES do
				local hit = firstHit(x, y, cardW, cardH, t, avoid)
				if not hit then
					break
				end
				y = hit.b + GAP
			end
			if y <= maxY and not firstHit(x, y, cardW, cardH, t, avoid) then
				return math.floor(x), math.floor(y)
			end
		end
		-- left of it
		do
			local x, y = t.l - GAP - cardW, clampY(t.t)
			for _ = 1, PUSHES do
				local hit = firstHit(x, y, cardW, cardH, t, avoid)
				if not hit then
					break
				end
				x = hit.l - GAP - cardW
			end
			if x >= margin and not firstHit(x, y, cardW, cardH, t, avoid) then
				return math.floor(x), math.floor(y)
			end
		end
	end
	local x = math.floor((W - cardW) / 2)
	local y = math.floor((H - bottomReserve - cardH) / 2)
	y = math.clamp(y, margin, math.max(margin, H - cardH - margin))
	return x, y
end

return TutorialSteps
