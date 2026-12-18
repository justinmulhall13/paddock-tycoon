--!strict
-- The race HUD's look (split out of UI/RaceHud, which requires it, as do its other parts in this
-- folder): the racing trim's colours (Paint) and every panel's design sizes, placements and
-- tweens.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Kit = require(script.Parent.Parent.Kit)
local RaceCalm = require(script.Parent.Parent.RaceCalm)
local C = Kit.Colors

local Layout = {}

-- Racing trim (2026-12-02): bright blue rows and cards (never dark Carbon rows), your own row
-- yellow with dark ink, Carbon only for small wells (sector boxes, light pods, the NEXT RACE chip).
local Paint = {
	BOX_IDLE = C.Carbon, -- a sector box before its time is in (a small well)
	ROW_BG = C.PanelLight, -- timing rows, results rows, picker cards
	ROW_ALT = C.PanelDark, -- every other results row
	ROW_MINE = C.SectorSlower, -- the local player's row: yellow, dark ink
	PICK_HOVER = C.Blue, -- a picker card under the mouse
	PICK_SELECTED = Color3.fromRGB(32, 142, 78), -- the entered car's card
	-- Robux on the race screens (2026-12-02 play check: the Race Day button was the same green as
	-- ENTER RACE and read as the main action). Green here means the free action (ENTER RACE,
	-- READY, SELECTED), so every Robux button on these screens is the neutral blue of a secondary
	-- button (the Tablet's, CHANGE CAR) carrying the glyph and price, and a Robux car's price tag a
	-- small Carbon well; neither is ever the free button's colour (tools/services/race_colours.luau)
	ROBUX_BUTTON = C.Blue,
	ROBUX_TAG = C.Carbon,
	GAIN = Color3.fromRGB(30, 150, 70),
	LOSS = Color3.fromRGB(170, 34, 34),
	DIM_TEXT = Color3.fromRGB(178, 192, 228), -- a retired car on a blue row
}

-- Timing tower placement: top left, level with the lap panel (the TopBar side menu hides while
-- the tower shows, so that corner is free). On touch screens it also shrinks so it ends above
-- the drive controls (DriveInput's steering cluster starts about 68 % down a phone screen).
local TOWER_W = 272
local TOWER_HEAD = 28
local TOWER_ROW = 26 -- row pitch
local TOWER_ROW_H = 24
local TOWER_PLATE_W = 150 -- the header's raked team plate ("FINAL LAP")
-- Tower row columns (design px): the position plate (gold, silver, bronze, white), the raked team
-- band, the name, then the tag or chequer and the gap against the right edge. The name takes
-- whatever the tag and chequer leave free.
local TOWER_COL = {
	POS_W = 30,
	BAND_X = 32, -- the team band's clip, right of the plate's outline rule
	BAND_W = 24,
	NAME_X = 60,
	GAP_W = 60, -- "+12.345", "+2 LAPS", "LEADER", "OUT"
	CHEQUER_W = 14,
}
-- The tower lists RaceCalm.TOWER_ROWS cars, not the whole grid (owner, 2026-12-03: too much on
-- the race screen): the leader and the run around you (RaceCalm.towerRows). 162 px tall, was 344.
local TOWER_H = TOWER_HEAD + 4 + RaceCalm.TOWER_ROWS * TOWER_ROW
local TOWER_TOP = 64
local TOWER_TOP_TOUCH = 64
local TOUCH_CONTROLS_TOP = 0.66
local TOAST_SHOW = 10
local TOAST_TOP = 112 -- under the next-race chip (64 + 38 + 10)
local TOAST_TOP_TOUCH = 64 -- the chip's slot
local TOAST_H = 84
-- Touch floor (TopBar and Tablet keep one too): on touch screens the top panels stay at
-- TOUCH_SCALE unless the lap panel and the chip would meet, and the buttons and result rows grow
-- in design px so they still reach a 44 px target and 14 px text where their panel has room.
local TOUCH_SCALE = 0.75
local TOUCH_TARGET = 44
local TOUCH_TEXT = 14
-- Desktop floor: the smallest design text here is 14 px, so the HUD stays at full size (crisp
-- whole pixels) unless the window is too small to hold it.
local SMALLEST_TEXT = 14
local DESKTOP_MIN_W, DESKTOP_MIN_H = 1120, 620
local LAP_W, CHIP_W, TOAST_W = 360, 200, 236 -- design widths sharing the top of the screen
local STACK_W = 480
local MAX_ROWS = Races.MAX_GRID
local BUTTON_COOLDOWN = 0.75
-- Lap panel (design px): a team-colour strip over the timer, the sector boxes under it. In a
-- race the sector strip is hidden and the panel's root shrinks to LAP_PANEL_H, so PitHud's
-- traction gauge (placed under the TopStack's visible children) sits right under the timer.
-- Under the strip: a raked team plate with the lap, a yellow speed slash, the timer over the
-- delta pill, then LAST and BEST (a purple pill).
local LAP_PANEL_H = 72
local LAP_HEAD_H = 22
local LAP_PLATE_W = 84 -- where the lap plate's rake crosses the panel's middle
local LAP_LIP = 4
local SECTOR_Y = LAP_PANEL_H + 4
local SECTOR_H = 20
-- Next-race chip (top right): a small Carbon chip, the caption on a raked yellow plate, five
-- start lamps that light one a minute over the last five minutes, then the countdown. As wide as
-- its text, at most CHIP_MAX_W.
local CHIP_H = 38
local CHIP_LIP = 4
local CHIP_MAX_W = 300
local CHIP_CAPTION, CHIP_VALUE = 16, 22 -- text px
local CHIP_LAMP, CHIP_LAMP_GAP = 12, 5
-- Registration banner
local BANNER_W, BANNER_H = 480, 80
local BANNER_TEXT_W = 206
-- Results card
local RES_W = 660
local RES_HEAD_H = 52
-- Offsets that hang off Kit's pit header live in one table (each top-level local that is not a
-- plain constant costs a register, and this module sits near Luau's 200 limit).
local Body = {} :: { [string]: number }
Body.RES = Kit.windowBodyTop(RES_HEAD_H) -- under the pit header and its kerb
Body.RES_HEAD_Y = Body.RES + 8
Body.RES_ROW_Y = Body.RES + 30
local RES_ROW_H = 30
local RES_ROW_STEP = 34
local RES_FOOT_H = 88
local RES_BOOST_H = 42 -- the Race Day strip (Robux): small, right-aligned under CLOSE
Body.RES_BOOST_W = 292
-- Car picker (design px). The list scrolls past PICK_ROWS cards, or fewer where the screen is
-- short; on touch a card grows to the 44 px target.
local PICK_W = 560
local PICK_HEAD_H = 56
Body.PICK = Kit.windowBodyTop(PICK_HEAD_H) -- under the pit header and its kerb
Body.PICK_INFO_Y = Body.PICK + 5
local PICK_INFO_H = 36
Body.PICK_LIST_Y = Body.PICK + 49
local PICK_CARD_H = 64
local PICK_CARD_GAP = 8
local PICK_INSET = 4 -- the list's padding: card outlines stay inside its clip
local PICK_SIDE = 20
local PICK_ROWS = 5
local PICK_EMPTY_H = 72
local PICK_FOOT_GAP = 10
local PICK_FOOT_H = 56
local PICK_PAD = 16
local PICK_TOP = 64 -- below the Roblox topbar strip, level with the top stack
local PICK_NOTE_SHOW = 4
-- The picker takes the shared LocalPlayer attribute "OpenPanel" like Tablet, Shop and Lobby: one
-- panel at a time (the paddock claim screen steps aside for it, and it closes for the others).
local PANEL_NAME = "RacePicker"

local POP_IN = TweenInfo.new(0.32, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
local POP_OUT = TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local FLASH = TweenInfo.new(0.9, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

Layout.Paint = Paint
Layout.TOWER_W = TOWER_W
Layout.TOWER_HEAD = TOWER_HEAD
Layout.TOWER_ROW = TOWER_ROW
Layout.TOWER_ROW_H = TOWER_ROW_H
Layout.TOWER_PLATE_W = TOWER_PLATE_W
Layout.TOWER_COL = TOWER_COL
Layout.TOWER_H = TOWER_H
Layout.TOWER_TOP = TOWER_TOP
Layout.TOWER_TOP_TOUCH = TOWER_TOP_TOUCH
Layout.TOUCH_CONTROLS_TOP = TOUCH_CONTROLS_TOP
Layout.TOAST_SHOW = TOAST_SHOW
Layout.TOAST_TOP = TOAST_TOP
Layout.TOAST_TOP_TOUCH = TOAST_TOP_TOUCH
Layout.TOAST_H = TOAST_H
Layout.TOUCH_SCALE = TOUCH_SCALE
Layout.TOUCH_TARGET = TOUCH_TARGET
Layout.TOUCH_TEXT = TOUCH_TEXT
Layout.SMALLEST_TEXT = SMALLEST_TEXT
Layout.DESKTOP_MIN_W = DESKTOP_MIN_W
Layout.DESKTOP_MIN_H = DESKTOP_MIN_H
Layout.LAP_W = LAP_W
Layout.CHIP_W = CHIP_W
Layout.TOAST_W = TOAST_W
Layout.STACK_W = STACK_W
Layout.MAX_ROWS = MAX_ROWS
Layout.BUTTON_COOLDOWN = BUTTON_COOLDOWN
Layout.LAP_PANEL_H = LAP_PANEL_H
Layout.LAP_HEAD_H = LAP_HEAD_H
Layout.LAP_PLATE_W = LAP_PLATE_W
Layout.LAP_LIP = LAP_LIP
Layout.SECTOR_Y = SECTOR_Y
Layout.SECTOR_H = SECTOR_H
Layout.CHIP_H = CHIP_H
Layout.CHIP_LIP = CHIP_LIP
Layout.CHIP_MAX_W = CHIP_MAX_W
Layout.CHIP_CAPTION = CHIP_CAPTION
Layout.CHIP_VALUE = CHIP_VALUE
Layout.CHIP_LAMP = CHIP_LAMP
Layout.CHIP_LAMP_GAP = CHIP_LAMP_GAP
Layout.BANNER_W = BANNER_W
Layout.BANNER_H = BANNER_H
Layout.BANNER_TEXT_W = BANNER_TEXT_W
Layout.RES_W = RES_W
Layout.RES_HEAD_H = RES_HEAD_H
Layout.Body = Body
Layout.RES_ROW_H = RES_ROW_H
Layout.RES_ROW_STEP = RES_ROW_STEP
Layout.RES_FOOT_H = RES_FOOT_H
Layout.RES_BOOST_H = RES_BOOST_H
Layout.PICK_W = PICK_W
Layout.PICK_HEAD_H = PICK_HEAD_H
Layout.PICK_INFO_H = PICK_INFO_H
Layout.PICK_CARD_H = PICK_CARD_H
Layout.PICK_CARD_GAP = PICK_CARD_GAP
Layout.PICK_INSET = PICK_INSET
Layout.PICK_SIDE = PICK_SIDE
Layout.PICK_ROWS = PICK_ROWS
Layout.PICK_EMPTY_H = PICK_EMPTY_H
Layout.PICK_FOOT_GAP = PICK_FOOT_GAP
Layout.PICK_FOOT_H = PICK_FOOT_H
Layout.PICK_PAD = PICK_PAD
Layout.PICK_TOP = PICK_TOP
Layout.PICK_NOTE_SHOW = PICK_NOTE_SHOW
Layout.PANEL_NAME = PANEL_NAME
Layout.POP_IN = POP_IN
Layout.POP_OUT = POP_OUT
Layout.FLASH = FLASH

return Layout
