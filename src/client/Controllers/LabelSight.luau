--!strict
-- Whether a "show whole" name card draws (client PadFX; Services/Garage sets the ShowWhole
-- attribute on the cards of slots with labelWhole, the two karts in the stage-0 container).
--
-- A BillboardGui card is depth-tested: a part in front of it cuts it, and the nearer of two cards on
-- one sight line covers the other. Seen from the container's open end the back kart's card stood
-- behind the front kart's (SHIFTER KART over RENTAL KART), from a high camera the door header cut
-- its top off, and on a phone, where a card is a far larger share of the screen, the side walls
-- cut both cards' ends. A show-whole card draws only whole: it hides while a nearer drawn card
-- overlaps its box on screen or a solid part covers any of COLUMNS x ROWS points spread over its
-- box (corners and edges included), and once hidden it shows again only when its box grown by
-- MARGIN pixels on every side is clear, so it does not flicker on the edge.
--
-- Pure: PadFX supplies the boxes (viewport pixels) and the occlusion test (rays from the camera).
--
-- Every other pad card (PadFX) uses the same test with no nearer cards and a coarser grid
-- (PLAIN_COLUMNS x PLAIN_ROWS): it hides while a solid part covers it (a wall, a bay pillar).
--
-- API: LabelSight.decide(shown, box, nearer, blocked, columns?, rows?) -> boolean;
--      LabelSight.overlaps(a, b, margin)
local LabelSight = {}

export type Box = { x0: number, y0: number, x1: number, y1: number }

LabelSight.COLUMNS = 7
LabelSight.ROWS = 4
LabelSight.MARGIN = 3
LabelSight.PLAIN_COLUMNS = 5 -- a 130 px card: a sample every 33 px or so across, a pillar's width
LabelSight.PLAIN_ROWS = 3

-- Whether a, grown by `margin` on every side, overlaps b (boxes that only touch do not).
function LabelSight.overlaps(a: Box, b: Box, margin: number): boolean
	return a.x0 - margin < b.x1 and b.x0 < a.x1 + margin and a.y0 - margin < b.y1 and b.y0 < a.y1 + margin
end

-- Whether a card whose box is `box`, drawn now or not (`shown`), draws: not while any box in
-- `nearer` (the drawn cards nearer the camera) overlaps it or `blocked(x, y)` finds a solid part
-- in front of the card at a point of its box (a `columns` x `rows` grid, COLUMNS x ROWS by default).
function LabelSight.decide(shown: boolean, box: Box, nearer: { Box }, blocked: (x: number, y: number) -> boolean, columns: number?, rows: number?): boolean
	local m = if shown then 0 else LabelSight.MARGIN
	for _, b in nearer do
		if LabelSight.overlaps(box, b, m) then
			return false
		end
	end
	local x0, y0, x1, y1 = box.x0 - m, box.y0 - m, box.x1 + m, box.y1 + m
	local nx, ny = columns or LabelSight.COLUMNS, rows or LabelSight.ROWS
	for j = 0, ny - 1 do
		local y = y0 + (y1 - y0) * j / (ny - 1)
		for i = 0, nx - 1 do
			if blocked(x0 + (x1 - x0) * i / (nx - 1), y) then
				return false
			end
		end
	end
	return true
end

return LabelSight
