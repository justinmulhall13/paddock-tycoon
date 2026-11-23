--!strict
-- Checks for the show-whole name cards (src/client/Controllers/LabelSight.luau, used by PadFX for
-- the karts' cards in the stage-0 container).
-- Run: luau tools/test_label_sight.luau   (from the repo root). Errors when a check fails.
local LabelSight = require("../src/client/Controllers/LabelSight")

local failures = 0
local checks = 0
local function check(ok: boolean, msg: string)
	checks += 1
	if not ok then
		failures += 1
		print("FAIL " .. msg)
	end
end

type Box = LabelSight.Box
local function box(x0: number, y0: number, x1: number, y1: number): Box
	return { x0 = x0, y0 = y0, x1 = x1, y1 = y1 }
end
local function clear(_x: number, _y: number): boolean
	return false
end
-- a solid part covering screen y < edge (a door header over the top of the card)
local function above(edge: number): (number, number) -> boolean
	return function(_x: number, y: number): boolean
		return y < edge
	end
end
-- a thin post covering x0..x1 on screen, every y
local function post(x0: number, x1: number): (number, number) -> boolean
	return function(x: number, _y: number): boolean
		return x >= x0 and x <= x1
	end
end

local M = LabelSight.MARGIN
local card = box(100, 100, 240, 134) -- 140 x 34, a RENTAL KART card at full size

-- overlaps: touching is not overlapping; the margin grows the first box
check(not LabelSight.overlaps(card, box(240, 100, 380, 134), 0), "boxes that only touch do not overlap")
check(LabelSight.overlaps(card, box(239, 100, 380, 134), 0), "one pixel into the next box overlaps")
check(not LabelSight.overlaps(card, box(100, 134, 240, 168), 0), "boxes stacked edge to edge do not overlap")
check(LabelSight.overlaps(card, box(242, 100, 380, 134), M), "within the margin counts as overlapping")
check(not LabelSight.overlaps(card, box(240 + M, 100, 380, 134), M), "the margin's width away is clear")

-- a card in the clear draws, drawn or not
check(LabelSight.decide(true, card, {}, clear), "a clear card stays drawn")
check(LabelSight.decide(false, card, {}, clear), "a clear card draws again")

-- a nearer drawn card over it hides it (SHIFTER KART over RENTAL KART from the doors)
local front = box(95, 120, 243, 154)
check(not LabelSight.decide(true, card, { front }, clear), "a nearer card overlapping hides it")
check(LabelSight.decide(true, card, { box(100, 134, 248, 168) }, clear), "a nearer card just under it leaves it drawn")
-- hysteresis: hidden, it comes back only once the margin is clear too
local justUnder = box(100, 134 + M - 1, 248, 168)
check(LabelSight.decide(true, card, { justUnder }, clear), "drawn, a nearer card under the margin leaves it drawn")
check(not LabelSight.decide(false, card, { justUnder }, clear), "hidden, it stays hidden until the margin is clear")
check(LabelSight.decide(false, card, { box(100, 134 + M, 248, 168) }, clear), "hidden, it draws once the margin is clear")

-- a part over any of it hides it
check(not LabelSight.decide(true, card, {}, above(101)), "a header over its top pixel hides it")
check(not LabelSight.decide(true, card, {}, above(120)), "a header over its top half hides it")
check(LabelSight.decide(true, card, {}, above(100)), "a header ending at its top edge leaves it drawn")
check(not LabelSight.decide(false, card, {}, above(100)), "hidden, it stays hidden with the header at its edge")
check(LabelSight.decide(false, card, {}, above(100 - M)), "hidden, it draws once the header is the margin clear")
check(not LabelSight.decide(true, card, {}, post(80, 100)), "a wall over its left edge hides it")
check(not LabelSight.decide(true, card, {}, post(240, 260)), "a wall over its right edge hides it")
-- the sample columns are at most (width + 2 margin) / (COLUMNS - 1) apart: a post that wide is caught
local pitch = (140 + 2 * M) / (LabelSight.COLUMNS - 1)
local caught = true
for x = 100, 240 - pitch, 1 do
	if LabelSight.decide(true, card, {}, post(x, x + pitch)) then
		caught = false
		print(("a post %.1f px wide at x %d slipped between the samples"):format(pitch, x))
		break
	end
end
check(caught, "a post one sample pitch wide anywhere over the card hides it")
-- and a header one row pitch tall anywhere over it
local rowPitch = (34 + 2 * M) / (LabelSight.ROWS - 1)
local caughtRow = true
for y = 100, 134 - rowPitch, 1 do
	local band = function(_x: number, py: number): boolean
		return py >= y and py <= y + rowPitch
	end
	if LabelSight.decide(true, card, {}, band) then
		caughtRow = false
		print(("a bar %.1f px tall at y %d slipped between the samples"):format(rowPitch, y))
		break
	end
end
check(caughtRow, "a bar one row pitch tall anywhere over the card hides it")

-- the coarser grid the other pad cards use: a pillar one plain column pitch wide anywhere over the
-- card hides it, and a clear card stays drawn
local plainPitch = (140 + 2 * M) / (LabelSight.PLAIN_COLUMNS - 1)
local caughtPlain = true
for x = 100, 240 - plainPitch, 1 do
	local post = function(px: number, _y: number): boolean
		return px >= x and px <= x + plainPitch
	end
	if LabelSight.decide(true, card, {}, post, LabelSight.PLAIN_COLUMNS, LabelSight.PLAIN_ROWS) then
		caughtPlain = false
		print(("a post %.1f px wide at x %d slipped between the plain samples"):format(plainPitch, x))
		break
	end
end
check(caughtPlain, "plain grid: a post one column pitch wide anywhere over the card hides it")
check(LabelSight.decide(true, card, {}, clear, LabelSight.PLAIN_COLUMNS, LabelSight.PLAIN_ROWS), "plain grid: a clear card stays drawn")

if failures > 0 then
	error(("%d of %d label sight checks failed"):format(failures, checks))
end
print(("label sight: %d checks passed"):format(checks))
