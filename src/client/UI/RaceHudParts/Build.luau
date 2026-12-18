--!strict
-- The race HUD's builders (split out of UI/RaceHud, which requires it, as does the car picker):
-- the UI types and the Build functions that make each panel once (lap panel, start lights,
-- banner, chip, timing tower, results, toast, car picker) in the shared Kit look.
local TextService = game:GetService("TextService")
local Kit = require(script.Parent.Parent.Kit)
local RaceCalm = require(script.Parent.Parent.RaceCalm)
local C = Kit.Colors
local Layout = require(script.Parent.Layout)
local Paint = Layout.Paint
local TOWER_W = Layout.TOWER_W
local TOWER_HEAD = Layout.TOWER_HEAD
local TOWER_ROW = Layout.TOWER_ROW
local TOWER_ROW_H = Layout.TOWER_ROW_H
local TOWER_PLATE_W = Layout.TOWER_PLATE_W
local TOWER_COL = Layout.TOWER_COL
local TOWER_H = Layout.TOWER_H
local TOWER_TOP = Layout.TOWER_TOP
local TOAST_TOP = Layout.TOAST_TOP
local TOAST_H = Layout.TOAST_H
local LAP_W = Layout.LAP_W
local CHIP_W = Layout.CHIP_W
local TOAST_W = Layout.TOAST_W
local MAX_ROWS = Layout.MAX_ROWS
local LAP_PANEL_H = Layout.LAP_PANEL_H
local LAP_HEAD_H = Layout.LAP_HEAD_H
local LAP_PLATE_W = Layout.LAP_PLATE_W
local LAP_LIP = Layout.LAP_LIP
local SECTOR_Y = Layout.SECTOR_Y
local SECTOR_H = Layout.SECTOR_H
local CHIP_H = Layout.CHIP_H
local CHIP_LIP = Layout.CHIP_LIP
local CHIP_CAPTION = Layout.CHIP_CAPTION
local CHIP_VALUE = Layout.CHIP_VALUE
local CHIP_LAMP = Layout.CHIP_LAMP
local CHIP_LAMP_GAP = Layout.CHIP_LAMP_GAP
local BANNER_W = Layout.BANNER_W
local BANNER_H = Layout.BANNER_H
local BANNER_TEXT_W = Layout.BANNER_TEXT_W
local RES_W = Layout.RES_W
local RES_HEAD_H = Layout.RES_HEAD_H
local Body = Layout.Body
local RES_ROW_H = Layout.RES_ROW_H
local RES_ROW_STEP = Layout.RES_ROW_STEP
local RES_FOOT_H = Layout.RES_FOOT_H
local RES_BOOST_H = Layout.RES_BOOST_H
local PICK_W = Layout.PICK_W
local PICK_HEAD_H = Layout.PICK_HEAD_H
local PICK_INFO_H = Layout.PICK_INFO_H
local PICK_CARD_H = Layout.PICK_CARD_H
local PICK_CARD_GAP = Layout.PICK_CARD_GAP
local PICK_INSET = Layout.PICK_INSET
local PICK_SIDE = Layout.PICK_SIDE
local PICK_EMPTY_H = Layout.PICK_EMPTY_H
local PICK_FOOT_GAP = Layout.PICK_FOOT_GAP
local PICK_FOOT_H = Layout.PICK_FOOT_H
local PICK_PAD = Layout.PICK_PAD
local PICK_TOP = Layout.PICK_TOP
local Helpers = require(script.Parent.Helpers)
local myTeamColor = Helpers.myTeamColor

local RaceHudBuild = {}

------------------------------------------------------------------------------------------------
-- UI types

export type LapUi = {
	root: Frame,
	panel: Frame,
	flash: Frame,
	title: TextLabel,
	tagWell: Frame,
	tag: TextLabel,
	lapCaption: TextLabel,
	lapValue: TextLabel,
	timer: TextLabel,
	lastValue: TextLabel,
	delta: Kit.Pill, -- green faster or a personal best, yellow slower, purple a record
	best: Kit.Pill, -- purple
	strip: Frame,
	sectors: { Frame },
	sectorText: { TextLabel },
}

type LightsUi = { root: Frame, lamps: Kit.StartLamps }
type BannerUi = {
	root: Frame,
	plate: Kit.RakedPlate, -- the caption's raked plate: yellow RACE OPEN, green YOU'RE IN
	caption: TextLabel,
	title: TextLabel,
	sub: TextLabel,
	countCaption: TextLabel,
	count: TextLabel,
	button: TextButton,
}
export type ChipUi = {
	holder: Frame,
	root: Frame,
	scale: UIScale,
	plate: Kit.RakedPlate,
	caption: TextLabel,
	lamps: Kit.StartLamps,
	value: TextLabel,
}
type TowerRow = {
	root: Frame,
	plate: Kit.PositionPlate,
	band: Frame, -- the team's primary
	band2: Frame, -- the team's secondary
	name: TextLabel,
	gap: TextLabel,
	tag: Kit.Pill, -- BEST (purple) or a time penalty (yellow)
	chequer: Frame,
	id: string?,
	flash: Tween?,
	nameW: number, -- the name's current width (it gives way to the tag or chequer)
}
type TowerUi = { root: Frame, scale: UIScale, title: TextLabel, rows: { TowerRow } }
type ResultRow = {
	root: Frame,
	plate: Kit.PositionPlate,
	pos: TextLabel, -- the plate's number
	band: Frame,
	band2: Frame,
	name: TextLabel,
	time: TextLabel,
	best: TextLabel,
	badge: Frame,
	badgeText: TextLabel,
}
export type ResultsUi = {
	holder: Frame,
	scale: UIScale,
	root: Frame,
	heads: { TextLabel },
	title: TextLabel,
	sub: TextLabel,
	rows: { ResultRow },
	footer: Frame,
	myPos: TextLabel,
	prize: TextLabel,
	flBadge: Frame,
	recBadge: Frame,
	close: TextButton,
	boost: Frame, -- the Race Day strip under the footer
	boostText: TextLabel,
	boostBuy: TextButton,
}
type ToastUi = { holder: Frame, scale: UIScale, root: Frame, title: TextLabel, names: { TextLabel }, times: { TextLabel }, plates: { Frame } }
export type PickLook = "Selected" | "Suggested" | "Busy" | "Robux" | "None"
export type PickCard = {
	root: TextButton,
	stroke: UIStroke,
	name: TextLabel,
	class: TextLabel,
	speed: TextLabel,
	tag: Frame,
	tagText: TextLabel,
	id: string?,
	pass: string?, -- a Robux car the player doesn't own: a tap prompts the pass
	price: number?,
	look: PickLook,
	hover: boolean,
}
export type PickerUi = {
	holder: Frame,
	scale: UIScale,
	root: Frame,
	caption: TextLabel,
	title: TextLabel,
	countCaption: TextLabel,
	count: TextLabel,
	list: ScrollingFrame,
	empty: TextLabel,
	cards: { PickCard },
	footer: Frame,
	note: TextLabel,
	withdraw: TextButton,
	enter: TextButton, -- the big primary button: ENTER RACE (your fastest car), then READY (closes)
	boost: TextButton, -- Race Day (Robux): the next prize x3, small and on the left
	close: TextButton, -- the header's X
}

export type Ui = {
	gui: ScreenGui,
	scales: { UIScale },
	stack: Frame,
	stackScale: UIScale,
	stripes: { Frame },
	lap: LapUi,
	lights: LightsUi,
	banner: BannerUi,
	chip: ChipUi,
	tower: TowerUi,
	results: ResultsUi,
	toast: ToastUi,
	picker: PickerUi,
	quit: TextButton,
}

------------------------------------------------------------------------------------------------
-- Builders: the shared Kit look (chunky outlined panels, FredokaOne titles and numbers,
-- BuilderSans copy). Whole text sizes of 14 px and up, even sizes under centre anchors and
-- whole-pixel positions, so text stays crisp.

local function even(n: number): number
	local r = math.ceil(n)
	return if r % 2 == 0 then r else r + 1
end

-- Width (px) of `text` in FredokaOne at `size`.
local function textW(text: string, size: number): number
	return math.ceil(TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X)
end

-- The largest whole FredokaOne size from maxSize down to minSize at which `text` fits `width`.
local function fitSize(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X > width do
		size -= 1
	end
	return size
end

local function label(parent: Instance, name: string, text: string, x: number, y: number, w: number, h: number, font: Font, size: number, color: Color3?, align: Enum.TextXAlignment?): TextLabel
	return Kit.text({
		Name = name,
		Text = text,
		Font = font,
		TextSize = size,
		Color = color or C.Text,
		XAlign = align or Enum.TextXAlignment.Left,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		Outline = true, -- the Kit strokes light text at 18 px and up only
		ZIndex = 3,
		Parent = parent,
	})
end

local function box(parent: Instance, name: string, x: number, y: number, w: number, h: number, color: Color3, radius: number?): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.BackgroundColor3 = color
	f.BorderSizePixel = 0
	f.Position = UDim2.fromOffset(x, y)
	f.Size = UDim2.fromOffset(w, h)
	f.ZIndex = 2
	if radius and radius > 0 then
		Kit.corner(f, radius)
	end
	f.Parent = parent
	return f
end

-- The solid dark outline.
local function edge(gui: GuiObject, px: number): UIStroke
	local s = Kit.stroke(gui, C.Outline, px, 0)
	s.Name = "Edge"
	return s
end

local function pill(parent: Instance, name: string, x: number, y: number, w: number, h: number, text: string, color: Color3, textColor: Color3?): (Frame, TextLabel)
	local f = box(parent, name, x, y, w, h, color, 6)
	f.ZIndex = 3
	edge(f, 2)
	local t = Kit.text({
		Name = "Text",
		Text = text,
		Font = Kit.Fonts.Title,
		TextSize = if h >= 26 then 16 else 14,
		Color = textColor or C.Text,
		XAlign = Enum.TextXAlignment.Center,
		Size = UDim2.fromScale(1, 1),
		RichText = true, -- a Robux price carries the glyph in BuilderSans
		ZIndex = 4,
		Parent = f,
	})
	return f, t
end

local Build = {}
do
	-- A plain Kit panel: solid fill, top-lighter shade and the 3 px dark outline.
	local function hudPanel(props: Kit.PanelProps): Frame
		return Kit.panel({
			Name = props.Name,
			Size = props.Size,
			Position = props.Position,
			AnchorPoint = props.AnchorPoint,
			Color = props.Color or C.Panel,
			Radius = props.Radius or 14,
			LayoutOrder = props.LayoutOrder,
			NoStripe = true,
			Parent = props.Parent,
		})
	end

	-- Text on a team-colour fill: white with its stroke, dark ink on the light team colours (as the
	-- Kit's window titles), kept in step when the team changes.
	local function inkFollows(fill: GuiObject, text: TextLabel)
		local function paint()
			text.TextColor3 = Kit.inkOn(fill.BackgroundColor3, text.TextSize)
		end
		paint()
		fill:GetPropertyChangedSignal("BackgroundColor3"):Connect(paint)
	end

	-- A team-colour strip across the top of `parent` (rounded top, square bottom, a dark rule under
	-- it). The strip and its square-off go in `stripes` (refreshTeamColours).
	local function headStrip(parent: Frame, stripes: { Frame }, h: number, radius: number): Frame
		local c = myTeamColor()
		local head = Kit.frame({ Name = "Head", Color = c, Radius = radius, Size = UDim2.new(1, 0, 0, h), ZIndex = 2, Parent = parent })
		local square = Kit.frame({ Name = "Square", Color = c, Radius = 0, Position = UDim2.new(0, 0, 1, -radius), Size = UDim2.new(1, 0, 0, radius), ZIndex = 2, Parent = head })
		Kit.frame({ Name = "HeadEdge", Color = C.Outline, Radius = 0, Position = UDim2.fromScale(0, 1), Size = UDim2.new(1, 0, 0, 3), ZIndex = 2, Parent = head })
		table.insert(stripes, head)
		table.insert(stripes, square)
		return head
	end

	function Build.lap(stack: Frame, stripes: { Frame }): LapUi
		local root = Instance.new("Frame")
		root.Name = "LapPanel"
		root.BackgroundTransparency = 1
		root.Size = UDim2.fromOffset(LAP_W, SECTOR_Y + SECTOR_H)
		root.LayoutOrder = 1
		root.Visible = false
		root.Parent = stack

		local p = hudPanel({ Name = "Panel", Color = C.Panel, Radius = 12, Size = UDim2.fromOffset(LAP_W, LAP_PANEL_H), Parent = root })
		-- the lap plate: team colour raked off at LAP_PLATE_W, a yellow speed slash after it; its
		-- top is under the strip (the strip draws over it), so it reads as the strip's tail
		local plate = Kit.rakedPlate(p, myTeamColor(), LAP_PLATE_W, {
			Name = "Plate",
			PanelWidth = LAP_W,
			PanelHeight = LAP_PANEL_H,
			Radius = 12,
			Lip = LAP_LIP,
			Slash = C.Yellow,
			ZIndex = 1,
		})
		table.insert(stripes, plate.plate)
		local flash = box(p, "Flash", 0, 0, LAP_W, LAP_PANEL_H, C.Purple, 12)
		flash.BackgroundTransparency = 1
		flash.ZIndex = 2
		flash.Size = UDim2.fromScale(1, 1)

		-- the strip: track or event on the left, the tag (position, streak, lap cash) in a dark well
		local head = headStrip(p, stripes, LAP_HEAD_H, 12)
		head.ZIndex = 4
		local title = label(head, "Title", "", 10, 0, 200, LAP_HEAD_H, Kit.Fonts.Title, 16)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		inkFollows(head, title)
		local tagWell = Kit.frame({
			Name = "TagWell",
			Color = C.Carbon,
			Radius = 6,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -4, 0, 3),
			Size = UDim2.fromOffset(0, LAP_HEAD_H - 6),
			ZIndex = 3,
			Parent = head,
		})
		tagWell.AutomaticSize = Enum.AutomaticSize.X
		Kit.padding(tagWell, 8, 0)
		tagWell.Visible = false
		local tag = Kit.text({
			Name = "Tag",
			Text = "",
			Font = Kit.Fonts.Title,
			TextSize = 14,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			ZIndex = 4,
			Parent = tagWell,
		})

		-- under the strip (y0 to the lip): the lap on the plate | timer over the delta pill | LAST
		-- and BEST (a purple pill)
		local y0 = LAP_HEAD_H + 3
		local lapCaption = label(plate.face, "LapCaption", "LAP", 10, y0 + 2, 60, 18, Kit.Fonts.Title, 16)
		inkFollows(plate.plate, lapCaption)
		local lapValue = label(plate.face, "LapValue", "1", 10, y0 + 19, LAP_PLATE_W - 24, 24, Kit.Fonts.Number, 22)
		inkFollows(plate.plate, lapValue)
		local timer = label(p, "Timer", "0:00.0", 116, y0 - 2, 108, 26, Kit.Fonts.Number, 26)
		local delta = Kit.pill(p, "", C.SectorFaster, { Name = "Delta", Height = 18, TextSize = 14, Position = UDim2.fromOffset(116, y0 + 25), ZIndex = 3 })
		delta.root.Visible = false
		box(p, "Div2", 228, y0 + 4, 2, 36, C.Line).ZIndex = 3
		-- the captions in white FredokaOne, as the rest of the HUD (no small grey caps)
		label(p, "LastCaption", "LAST", 236, y0 + 2, 42, 18, Kit.Fonts.Title, 15)
		local lastValue = label(p, "LastValue", "--:--.---", 280, y0 + 2, 70, 18, Kit.Fonts.Number, 15, C.Text, Enum.TextXAlignment.Right)
		label(p, "BestCaption", "BEST", 236, y0 + 23, 42, 18, Kit.Fonts.Title, 15)
		local best = Kit.pill(p, "--:--.---", C.PanelDark, { -- purple once there is a best lap (setLastBest)
			Name = "Best",
			Height = 18,
			TextSize = 14,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.fromOffset(LAP_W - 8, y0 + 23),
			ZIndex = 3,
		})

		local strip = Instance.new("Frame")
		strip.Name = "Sectors"
		strip.BackgroundTransparency = 1
		strip.Position = UDim2.fromOffset(0, SECTOR_Y)
		strip.Size = UDim2.fromOffset(LAP_W, SECTOR_H)
		strip.Parent = root
		local sectors: { Frame } = {}
		local sectorText: { TextLabel } = {}
		for k = 1, 3 do
			local b = box(strip, "Sector" .. k, (k - 1) * 122, 0, 116, SECTOR_H, Paint.BOX_IDLE, 6)
			edge(b, 2)
			local t = Kit.text({
				Name = "Text",
				Text = "SECTOR " .. k,
				Font = Kit.Fonts.Number,
				TextSize = 14,
				Color = C.SubText,
				XAlign = Enum.TextXAlignment.Center,
				Size = UDim2.fromScale(1, 1),
				ZIndex = 3,
				Parent = b,
			})
			sectors[k] = b
			sectorText[k] = t
		end
		return {
			root = root,
			panel = p,
			flash = flash,
			title = title,
			tagWell = tagWell,
			tag = tag,
			lapCaption = lapCaption,
			lapValue = lapValue,
			timer = timer,
			lastValue = lastValue,
			delta = delta,
			best = best,
			strip = strip,
			sectors = sectors,
			sectorText = sectorText,
		}
	end

	-- The start lights: one small Carbon pill holding a row of five lamps (Kit.startLamps, as the
	-- NEXT RACE chip), shown only under the lights. The owner's play-test (2026-12-03): "the start
	-- lights are way too OD". It was a 352 x 156 panel (a yellow START SEQUENCE beam, a kerb, five
	-- pods of two 40 px lamps), the biggest thing on the race screen, repeating the gantry in the
	-- world. Now 176 x 40: a lamp per second, all dark is the go, as in F1.
	function Build.lights(stack: Frame): LightsUi
		local lampD, gap, pad = 24, 8, 12
		local w, h = 5 * lampD + 4 * gap + 2 * pad, lampD + 16
		local root = hudPanel({ Name = "StartLights", Color = C.Carbon, Radius = 12, Size = UDim2.fromOffset(w, h), LayoutOrder = 2, Parent = stack })
		root.Visible = false
		local lamps = Kit.startLamps(root, 5, {
			Name = "Lamps",
			Size = lampD,
			Gap = gap,
			OffColor = C.LampDim, -- a lighter unlit red on the dark pill, so five dark lamps read as off
			Position = UDim2.fromOffset(pad, (h - lampD) // 2),
			ZIndex = 3,
		})
		return { root = root, lamps = lamps }
	end

	-- Registration: event and countdown on the left, the big green GO TO RACE on the right (it
	-- bounces until you're entered; then it is CHANGE CAR).
	function Build.banner(stack: Frame, onButton: () -> ()): BannerUi
		local root = hudPanel({ Name = "Registration", Radius = 14, Size = UDim2.fromOffset(BANNER_W, BANNER_H), LayoutOrder = 4, Parent = stack })
		root.Visible = false
		-- racing trim, as the lap panel and the chip: the caption on a raked plate with a white
		-- speed slash (the panel's face is flat so the plate's cutter matches it), and a red and
		-- white kerb tape across the bottom edge, as on the cash panel
		Kit.flatLip(root, 4)
		local plate = Kit.rakedPlate(root, C.Yellow, 128, {
			Name = "Plate",
			Height = 26,
			PanelWidth = BANNER_W,
			PanelHeight = BANNER_H,
			Radius = 14,
			Slash = C.White,
			ZIndex = 2,
		})
		Kit.kerbTape(root, 16, BANNER_H, BANNER_W - 32, { Name = "Kerb", ZIndex = 6 })
		-- the left column ends before the divider (refreshBanner fits the event line to it)
		local caption = label(plate.face, "Caption", "RACE OPEN", 14, 0, 110, 26, Kit.Fonts.Title, 18, C.Ink)
		local title = label(root, "Title", "", 14, 26, BANNER_TEXT_W, 28, Kit.Fonts.Title, 22)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		local sub = label(root, "Sub", "", 14, 54, BANNER_TEXT_W, 18, Kit.Fonts.Body, 14, C.SubText)
		sub.TextTruncate = Enum.TextTruncate.AtEnd
		box(root, "Div", 228, 12, 2, 56, C.PanelDark).ZIndex = 3
		local countCaption = label(root, "CountCaption", "CLOSES IN", 238, 10, 84, 18, Kit.Fonts.Title, 15)
		local count = label(root, "Count", "0:00", 238, 28, 80, 40, Kit.Fonts.Number, 32)
		local button = Kit.button({
			Name = "Action",
			Text = "GO TO RACE",
			Size = UDim2.fromOffset(144, 48),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -12, 0.5, 0),
			Color = C.Green,
			TextSize = 20,
			Radius = 12,
			ZIndex = 3,
			OnClick = onButton,
			Parent = root,
		})
		return { root = root, plate = plate, caption = caption, title = title, sub = sub, countCaption = countCaption, count = count, button = button }
	end

	-- The next-race chip pinned to the top-right corner: a small Carbon chip with the caption on a
	-- raked yellow plate, five start lamps, then the countdown, as wide as they need (fitChip).
	-- The holder is just the chip (Notify reserves the holder's area).
	function Build.chip(gui: ScreenGui, scales: { UIScale }): ChipUi
		local holder = Instance.new("Frame")
		holder.Name = "ChipHolder"
		holder.BackgroundTransparency = 1
		holder.AnchorPoint = Vector2.new(1, 0)
		holder.Position = UDim2.new(1, -12, 0, 64)
		holder.Size = UDim2.fromOffset(CHIP_W, CHIP_H)
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		table.insert(scales, scale)
		local root = hudPanel({ Name = "NextRace", Color = C.Carbon, Radius = 12, Size = UDim2.fromScale(1, 1), Parent = holder })
		root.Visible = false
		local faceH = CHIP_H - CHIP_LIP
		local plate = Kit.rakedPlate(root, C.Yellow, 100, { Name = "Plate", PanelHeight = CHIP_H, Radius = 12, Lip = CHIP_LIP, ZIndex = 2 })
		local caption = label(plate.face, "Caption", "NEXT RACE", 12, 0, 0, faceH, Kit.Fonts.Title, CHIP_CAPTION, C.Ink)
		caption.Size = UDim2.new(1, -12, 0, faceH)
		caption.TextTruncate = Enum.TextTruncate.AtEnd
		local lamps = Kit.startLamps(root, 5, {
			Name = "Lamps",
			Size = CHIP_LAMP,
			Gap = CHIP_LAMP_GAP,
			OffColor = C.LampDim, -- a lighter unlit red on the dark chip, so five dark lamps read as off
			Position = UDim2.fromOffset(120, (faceH - CHIP_LAMP) // 2),
			ZIndex = 3,
		})
		local value = label(root, "Value", "", 220, 0, 60, faceH, Kit.Fonts.Number, CHIP_VALUE)
		return { holder = holder, root = root, scale = scale, plate = plate, caption = caption, lamps = lamps, value = value }
	end

	-- The raked team band on a tower or results row, in a clip just right of the position plate:
	-- the team's primary (2 px outline) and a thin slash of its secondary.
	local function teamBand(row: Frame, x: number, w: number, h: number): (Frame, Frame)
		local clip = Kit.rakeClip(row, UDim2.fromOffset(x, 0), UDim2.fromOffset(w, h), 3)
		clip.Name = "TeamBand"
		local band = Kit.slash(clip, 3, 8, C.Line, { Height = h, Stroke = 2, Name = "Primary" })
		local band2 = Kit.slash(clip, 15, 3, C.White, { Height = h, Name = "Secondary" })
		return band, band2
	end

	-- The tower stays a direct child of the ScreenGui named TimingTower (Shop and Celebrate measure
	-- it). Its UIScale is the viewport fit, set by fitScales (touch screens get their own rule), so
	-- it is shown without the pop.
	function Build.tower(gui: ScreenGui, stripes: { Frame }): TowerUi
		local root = Instance.new("Frame")
		root.Name = "TimingTower"
		root.BackgroundTransparency = 1
		root.Position = UDim2.fromOffset(12, TOWER_TOP)
		root.Size = UDim2.fromOffset(TOWER_W, TOWER_H)
		root.Visible = false
		root.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = root
		-- the header: a raked team plate with a yellow slash (FINAL LAP or CHEQUERED FLAG on it when
		-- they come; the lap panel beside it has the lap count), then a Carbon and twill end-cap
		-- holding a small chequered flag
		local header = hudPanel({ Name = "Header", Color = C.PanelDark, Radius = 8, Size = UDim2.fromOffset(TOWER_W, TOWER_HEAD), Parent = root })
		Kit.flatLip(header, 0) -- a flat face under the cutter: no seam
		local plate = Kit.rakedPlate(header, myTeamColor(), TOWER_PLATE_W, {
			Name = "Plate",
			PanelWidth = TOWER_W,
			PanelHeight = TOWER_HEAD,
			Radius = 8,
			Slash = C.Yellow,
			TwillEnd = 80,
			Chequer = { cols = 4, rows = 2, size = 6 },
			ZIndex = 2,
		})
		table.insert(stripes, plate.plate)
		local title = label(plate.face, "Title", "", 10, 0, TOWER_PLATE_W - 20, TOWER_HEAD, Kit.Fonts.Title, 16)
		title.Size = UDim2.new(1, -10, 0, TOWER_HEAD)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		inkFollows(plate.plate, title)
		-- row (24 px): position plate | team band | name | tag or chequer | gap. The tag and
		-- chequer sit against the gap column; the name is resized round them as they come and go.
		local gapX = TOWER_W - 6 - TOWER_COL.GAP_W
		local rows: { TowerRow } = {}
		for i = 1, RaceCalm.TOWER_ROWS do
			local r = box(root, "Row" .. i, 0, TOWER_HEAD + 4 + (i - 1) * TOWER_ROW, TOWER_W, TOWER_ROW_H, Paint.ROW_BG, 7)
			edge(r, 2)
			r.Visible = false
			local plateI = Kit.positionPlate(r, i, { Width = TOWER_COL.POS_W, Radius = 7, TextSize = 14, ZIndex = 3 })
			local band, band2 = teamBand(r, TOWER_COL.BAND_X, TOWER_COL.BAND_W, TOWER_ROW_H)
			local name = label(r, "Name", "", TOWER_COL.NAME_X, 0, gapX - 4 - TOWER_COL.NAME_X, TOWER_ROW_H, Kit.Fonts.BodyHeavy, 14)
			name.TextTruncate = Enum.TextTruncate.AtEnd
			local tag = Kit.pill(r, "", C.SectorRecord, {
				Name = "Tag",
				Height = 18,
				TextSize = 14,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.fromOffset(gapX - 4, (TOWER_ROW_H - 18) // 2),
				ZIndex = 3,
			})
			tag.root.Visible = false
			local cq = Kit.chequer(r, 2, 2, 7, {
				Position = UDim2.fromOffset(gapX - 4 - TOWER_COL.CHEQUER_W, (TOWER_ROW_H - 14) // 2),
				ZIndex = 3,
				Stroke = 0,
			})
			cq.Visible = false
			local gap = label(r, "Gap", "", gapX, 0, TOWER_COL.GAP_W, TOWER_ROW_H, Kit.Fonts.Number, 14, C.Text, Enum.TextXAlignment.Right)
			rows[i] = {
				root = r,
				plate = plateI,
				band = band,
				band2 = band2,
				name = name,
				gap = gap,
				tag = tag,
				chequer = cq,
				id = nil,
				flash = nil,
				nameW = name.Size.X.Offset,
			}
		end
		return { root = root, scale = scale, title = title, rows = rows }
	end

	-- The results card: a Kit window (team-colour header with the event and laps), the
	-- classification, your place and prize, and the Race Day strip (Robux: the next prize x3).
	function Build.results(gui: ScreenGui, stripes: { Frame }, scales: { UIScale }, onClose: () -> (), onBoost: () -> ()): ResultsUi
		local holder = Instance.new("Frame")
		holder.Name = "ResultsHolder"
		holder.BackgroundTransparency = 1
		holder.Size = UDim2.fromOffset(RES_W, 600) -- fitResults places it (whole-pixel top left)
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		table.insert(scales, scale)
		local win = Kit.window({
			Name = "Results",
			Title = "",
			Accent = myTeamColor(),
			HeaderHeight = RES_HEAD_H,
			Radius = 16,
			Size = UDim2.fromScale(1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = holder,
		})
		local root = win.root
		root.Visible = false
		table.insert(stripes, win.header)
		local title = win.title
		title.TextTruncate = Enum.TextTruncate.AtEnd
		-- the laps sit in the header's clear blue stretch, between the speed slashes and the end-cap
		local sub = label(win.mid or win.header, "Sub", "", 0, 0, 150, RES_HEAD_H, Kit.Fonts.Title, 22, C.Text, Enum.TextXAlignment.Right)
		sub.Size = UDim2.new(1, -10, 1, 0)
		sub.ZIndex = title.ZIndex
		local hy = Body.RES_HEAD_Y
		-- column heads only where a column needs one (the plates and names say place and driver),
		-- white FredokaOne like the rest of the card, not small grey caps
		local heads = {
			label(root, "HTime", "TIME", 304, hy, 130, 18, Kit.Fonts.Title, 15, C.Text, Enum.TextXAlignment.Right),
			label(root, "HBest", "BEST LAP", 440, hy, 110, 18, Kit.Fonts.Title, 15, C.Text, Enum.TextXAlignment.Right),
		}
		local rows: { ResultRow } = {}
		for i = 1, MAX_ROWS do
			local r = box(root, "Row" .. i, 24, Body.RES_ROW_Y + (i - 1) * RES_ROW_STEP, RES_W - 48, RES_ROW_H, if i % 2 == 0 then Paint.ROW_ALT else Paint.ROW_BG, 8)
			edge(r, 2)
			r.Visible = false
			local plate = Kit.positionPlate(r, i, { Width = 30, Radius = 8, TextSize = 16, ZIndex = 3 })
			local band, band2 = teamBand(r, 32, 26, RES_ROW_H)
			local name = label(r, "Name", "", 62, 0, 216, 30, Kit.Fonts.Title, 18)
			name.TextTruncate = Enum.TextTruncate.AtEnd
			local time = label(r, "Time", "", 280, 0, 130, 30, Kit.Fonts.Number, 16, C.Text, Enum.TextXAlignment.Right)
			local best = label(r, "Best", "", 416, 0, 110, 30, Kit.Fonts.Number, 16, C.SubText, Enum.TextXAlignment.Right)
			-- RECORD (a new circuit record) or BEST (the race's fastest lap)
			local badge, badgeText = pill(r, "Badge", 538, 5, 68, 20, "", C.Purple)
			badge.Visible = false
			rows[i] = { root = r, plate = plate, pos = plate.label, band = band, band2 = band2, name = name, time = time, best = best, badge = badge, badgeText = badgeText }
		end
		local footer = Kit.frame({ Name = "Footer", Color = C.PanelDark, Radius = 12, Position = UDim2.fromOffset(24, 0), Size = UDim2.fromOffset(RES_W - 48, RES_FOOT_H), ZIndex = 2, Parent = root })
		edge(footer, 3)
		footer.Visible = false
		label(footer, "Caption", "PLACE", 16, 6, 100, 20, Kit.Fonts.Title, 16)
		local myPos = label(footer, "MyPos", "", 16, 26, 100, 54, Kit.Fonts.Number, 44)
		label(footer, "PrizeCaption", "PRIZE", 128, 6, 100, 20, Kit.Fonts.Title, 16)
		local prize = label(footer, "Prize", "", 128, 26, 200, 54, Kit.Fonts.Number, 40, C.Cash)
		local flBadge = pill(footer, "FastestLap", 336, 12, 128, 28, "FASTEST LAP", C.Purple)
		local recBadge = pill(footer, "Record", 336, 48, 128, 28, "LAP RECORD", C.Gold, C.Ink)
		local close = Kit.button({
			Name = "Close",
			Text = "CLOSE",
			Size = UDim2.fromOffset(116, 48),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -14, 0.5, 0),
			Color = C.Red,
			TextSize = 20,
			Radius = 12,
			ZIndex = 3,
			OnClick = onClose,
			Parent = footer,
		})
		local boost = Kit.frame({ Name = "RaceDay", Color = C.PanelDark, Radius = 10, Position = UDim2.fromOffset(RES_W - 24 - Body.RES_BOOST_W, 0), Size = UDim2.fromOffset(Body.RES_BOOST_W, RES_BOOST_H), ZIndex = 2, Parent = root })
		edge(boost, 3)
		boost.Visible = false
		local boostText = label(boost, "Text", "TRIPLE NEXT PRIZE", 12, 0, Body.RES_BOOST_W - 124, RES_BOOST_H, Kit.Fonts.Title, 16)
		local boostBuy = Kit.robuxButton({
			Name = "Buy",
			Price = nil, -- paintBoost writes the price
			Size = UDim2.fromOffset(96, 32),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.new(1, -5, 0.5, 0),
			Color = Paint.ROBUX_BUTTON,
			TextSize = 16,
			Radius = 10,
			ZIndex = 3,
			OnClick = onBoost,
			Parent = boost,
		})
		return {
			holder = holder,
			scale = scale,
			root = root,
			heads = heads,
			title = title,
			sub = sub,
			rows = rows,
			footer = footer,
			myPos = myPos,
			prize = prize,
			flBadge = flBadge,
			recBadge = recBadge,
			close = close,
			boost = boost,
			boostText = boostText,
			boostBuy = boostBuy,
		}
	end

	function Build.toast(gui: ScreenGui, scales: { UIScale }): ToastUi
		local holder = Instance.new("Frame")
		holder.Name = "ResultToastHolder"
		holder.BackgroundTransparency = 1
		holder.AnchorPoint = Vector2.new(1, 0)
		holder.Position = UDim2.new(1, -12, 0, TOAST_TOP)
		holder.Size = UDim2.fromOffset(TOAST_W, TOAST_H)
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		table.insert(scales, scale)
		local root = hudPanel({ Name = "ResultToast", Color = C.Panel, Radius = 12, Size = UDim2.fromOffset(TOAST_W, TOAST_H), Parent = holder })
		root.Visible = false
		local title = label(root, "Title", "", 12, 4, TOAST_W - 24, 20, Kit.Fonts.Title, 14, C.Yellow)
		title.TextTruncate = Enum.TextTruncate.AtEnd
		-- the podium: a gold, silver and bronze position plate, the name, the time
		local names: { TextLabel } = {}
		local times: { TextLabel } = {}
		local plates: { Frame } = {}
		for i = 1, 3 do
			local y = 24 + (i - 1) * 18
			local plate = box(root, "Pos" .. i, 12, y + 1, 22, 16, Kit.positionColor(i), 4)
			plate.ZIndex = 3
			edge(plate, 2)
			label(plate, "Number", tostring(i), 0, 0, 22, 16, Kit.Fonts.Title, 14, C.Ink, Enum.TextXAlignment.Center).ZIndex = 4
			plates[i] = plate
			local n = label(root, "Name" .. i, "", 42, y, 114, 18, Kit.Fonts.BodyHeavy, 14)
			n.TextTruncate = Enum.TextTruncate.AtEnd
			names[i] = n
			times[i] = label(root, "Time" .. i, "", 158, y, 66, 18, Kit.Fonts.Number, 14, C.SubText, Enum.TextXAlignment.Right)
		end
		return { holder = holder, scale = scale, root = root, title = title, names = names, times = times, plates = plates }
	end

	-- The car picker: a centred Kit window (team-colour header, red X). It is a child of the gui, not
	-- the top stack (TopBar and Notify measure the stack). Its holder's UIScale and whole-pixel
	-- position are set by fitPicker; the cards are made on demand (makePickCard) and stacked by a
	-- list in the scrolling frame. The footer: WITHDRAW, a line of help, Race Day (Robux).
	function Build.picker(gui: ScreenGui, stripes: { Frame }, onClose: () -> (), onWithdraw: () -> (), onBoost: () -> (), onEnter: () -> ()): PickerUi
		local holder = Instance.new("Frame")
		holder.Name = "PickerHolder"
		holder.BackgroundTransparency = 1
		holder.Position = UDim2.fromOffset(0, PICK_TOP)
		holder.Size = UDim2.fromOffset(PICK_W, even(Body.PICK_LIST_Y + PICK_CARD_H + PICK_FOOT_GAP + PICK_FOOT_H + PICK_PAD))
		holder.Parent = gui
		local scale = Instance.new("UIScale")
		scale.Parent = holder
		local win = Kit.window({
			Name = "CarPicker",
			Title = "PICK YOUR CAR",
			Accent = myTeamColor(),
			HeaderHeight = PICK_HEAD_H,
			Radius = 16,
			OnClose = onClose,
			Size = UDim2.fromScale(1, 1),
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromScale(0.5, 0.5),
			Parent = holder,
		})
		local root = win.root
		table.insert(stripes, win.header)
		root.Visible = false
		root.Active = true -- a tap between the cars lands on the panel, not the world behind it
		local close = assert(win.close, "the picker window has a close button")
		local caption = label(root, "Caption", "", PICK_SIDE, Body.PICK_INFO_Y, PICK_W - 2 * PICK_SIDE - 200, PICK_INFO_H, Kit.Fonts.Title, 18, C.Yellow)
		caption.TextTruncate = Enum.TextTruncate.AtEnd
		local count = label(root, "Count", "0:00", 0, 0, 84, PICK_INFO_H, Kit.Fonts.Number, 30, C.Text, Enum.TextXAlignment.Right)
		count.AnchorPoint = Vector2.new(1, 0)
		count.Position = UDim2.new(1, -PICK_SIDE, 0, Body.PICK_INFO_Y)
		local countCaption = label(root, "CountCaption", "CLOSES IN", 0, 0, 100, PICK_INFO_H, Kit.Fonts.Title, 16, C.Text, Enum.TextXAlignment.Right)
		countCaption.AnchorPoint = Vector2.new(1, 0)
		countCaption.Position = UDim2.new(1, -(PICK_SIDE + 84 + 8), 0, Body.PICK_INFO_Y)

		local list = Instance.new("ScrollingFrame")
		list.Name = "Cars"
		list.BackgroundTransparency = 1
		list.BorderSizePixel = 0
		list.Position = UDim2.fromOffset(PICK_SIDE - PICK_INSET, Body.PICK_LIST_Y - PICK_INSET)
		list.Size = UDim2.fromOffset(PICK_W - 2 * (PICK_SIDE - PICK_INSET), PICK_CARD_H + 2 * PICK_INSET)
		list.CanvasSize = UDim2.new()
		list.AutomaticCanvasSize = Enum.AutomaticSize.Y
		list.ScrollingDirection = Enum.ScrollingDirection.Y
		list.ScrollBarThickness = 6
		list.ScrollBarImageColor3 = C.Carbon
		list.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar -- cards narrow while it shows
		list.ZIndex = 3
		list.Parent = root
		Kit.padding(list, PICK_INSET)
		Kit.list(list, PICK_CARD_GAP)
		local empty = label(root, "Empty", "No car yet. Buy one on its pad in your paddock.", PICK_SIDE, Body.PICK_LIST_Y, PICK_W - 2 * PICK_SIDE, PICK_EMPTY_H, Kit.Fonts.Body, 18, C.SubText, Enum.TextXAlignment.Center)
		empty.TextWrapped = true
		empty.Visible = false

		local footer = Instance.new("Frame")
		footer.Name = "Footer"
		footer.BackgroundTransparency = 1
		footer.Position = UDim2.fromOffset(PICK_SIDE, Body.PICK_LIST_Y + PICK_CARD_H + PICK_FOOT_GAP)
		footer.Size = UDim2.fromOffset(PICK_W - 2 * PICK_SIDE, PICK_FOOT_H)
		footer.Parent = root
		-- The free action is the big green button, bottom right: ENTER RACE, then READY once
		-- entered. Robux stays small, blue and secondary on the left (only before you enter:
		-- WITHDRAW takes the left once you are in).
		local enter = Kit.button({
			Name = "Enter",
			Text = "ENTER RACE",
			Size = UDim2.fromOffset(168, 48),
			AnchorPoint = Vector2.new(1, 0.5),
			Position = UDim2.fromScale(1, 0.5),
			Color = C.Green,
			TextSize = 20,
			Radius = 12,
			ZIndex = 3,
			OnClick = onEnter,
			Parent = footer,
		})
		local withdraw = Kit.button({
			Name = "Withdraw",
			Text = "WITHDRAW",
			Size = UDim2.fromOffset(128, 40),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Color = C.Red,
			TextSize = 18,
			Radius = 10,
			ZIndex = 3,
			OnClick = onWithdraw,
			Parent = footer,
		})
		withdraw.Visible = false
		local boost = Kit.robuxButton({
			Name = "RaceDay",
			Price = nil, -- paintPicker writes "x3 PRIZE <price>"
			Size = UDim2.fromOffset(136, 34),
			AnchorPoint = Vector2.new(0, 0.5),
			Position = UDim2.fromScale(0, 0.5),
			Color = Paint.ROBUX_BUTTON,
			TextSize = 16,
			Radius = 10,
			ZIndex = 3,
			OnClick = onBoost,
			Parent = footer,
		})
		-- between the buttons; layoutPickerFooter moves it as the left button comes and goes
		local note = label(footer, "Note", "", 0, 0, 160, PICK_FOOT_H, Kit.Fonts.Body, 15, C.SubText)
		note.TextWrapped = true
		return {
			holder = holder,
			scale = scale,
			root = root,
			caption = caption,
			title = win.title,
			countCaption = countCaption,
			count = count,
			list = list,
			empty = empty,
			cards = {},
			footer = footer,
			note = note,
			withdraw = withdraw,
			enter = enter,
			boost = boost,
			close = close,
		}
	end
end

RaceHudBuild.even = even
RaceHudBuild.textW = textW
RaceHudBuild.fitSize = fitSize
RaceHudBuild.label = label
RaceHudBuild.edge = edge
RaceHudBuild.pill = pill
RaceHudBuild.Build = Build

return RaceHudBuild
