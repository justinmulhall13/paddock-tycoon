--!strict
-- The HQ tablet's virtualised card grid (split out of UI/Tablet, which requires it, as does the
-- garage page): sections of fixed-size cells in a ScrollingFrame, only the cells near the
-- viewport bound, cells and section headers pooled and recycled.
local Kit = require(script.Parent.Parent.Kit)
local C = Kit.Colors
local Base = require(script.Parent.Base)
local GAP = Base.GAP
local L = Base.L

local Grid = {}

------------------------------------------------------------------------------------------------
-- Virtualised card grid: sections of fixed-size cells in a ScrollingFrame. Only the cells near
-- the viewport are bound; cells and section headers are pooled and recycled.

export type Section = { key: string, title: string, sub: string, color: Color3, first: number, count: number }

type HeaderCell = { root: Frame, bar: Frame, title: TextLabel, sub: TextLabel, ver: number }

export type Grid = {
	scroller: ScrollingFrame,
	top: Frame,
	topH: number,
	minW: number,
	cellH: number,
	width: number,
	viewH: number,
	cols: number,
	cellW: number,
	items: { any },
	sections: { Section },
	itemX: { number },
	itemY: { number },
	headerY: { number },
	total: number,
	minTotal: number,
	cells: { [number]: any },
	free: { any },
	headers: { [number]: HeaderCell },
	freeHeaders: { HeaderCell },
	lo: number,
	hi: number,
	version: number,
	make: (Grid) -> any,
	bind: (any, any) -> (),
}

local gridSetData: (Grid, { any }, { Section }) -> ()
local gridResize: (Grid, number, number, number) -> ()
local gridEach: (Grid, (any) -> ()) -> ()
local addSection: ({ any }, { Section }, string, string, Color3, { any }, string) -> ()
local newScroller: (Instance, string) -> ScrollingFrame
local newGrid: (Instance, number, number, (Grid) -> any, (any, any) -> ()) -> Grid
do
	local function firstAtOrAfter(ys: { number }, n: number, y: number): number
		local lo, hi = 1, n + 1
		while lo < hi do
			local mid = (lo + hi) // 2
			if ys[mid] < y then
				lo = mid + 1
			else
				hi = mid
			end
		end
		return lo
	end

	local function makeHeaderCell(g: Grid): HeaderCell
		local root = Instance.new("Frame")
		root.Name = "Section"
		root.BackgroundTransparency = 1
		root.Size = UDim2.fromOffset(g.width, L.SECTION_H)
		root.Visible = false
		root.Parent = g.scroller
		local row = Instance.new("Frame")
		row.Name = "Row"
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 1, -8)
		row.Parent = root
		local list = Kit.list(row, 10, true)
		list.VerticalAlignment = Enum.VerticalAlignment.Center
		-- a chunky outlined colour tab, then the title and a short count
		local bar = Kit.frame({ Name = "Bar", Size = UDim2.fromOffset(14, 30), Radius = 7, LayoutOrder = 1, Parent = row })
		Kit.stroke(bar, C.Outline, 2, 0)
		local title = Kit.text({
			Name = "Title",
			Font = Kit.Fonts.Title,
			TextSize = 26,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			Outline = true,
			LayoutOrder = 2,
			Parent = row,
		})
		local sub = Kit.text({
			Name = "Sub",
			Font = Kit.Fonts.Body,
			TextSize = 16,
			Color = C.SubText,
			Size = UDim2.fromScale(0, 1),
			AutoX = true,
			LayoutOrder = 3,
			Parent = row,
		})
		return { root = root, bar = bar, title = title, sub = sub, ver = -1 }
	end

	local function gridUpdate(g: Grid)
		local n = #g.items
		local top = g.scroller.CanvasPosition.Y
		local y0 = top - g.cellH - GAP -- one row of slack above the viewport ...
		local y1 = top + g.viewH + g.cellH -- ... and below
		local lo = firstAtOrAfter(g.itemY, n, y0 - g.cellH)
		local hi = firstAtOrAfter(g.itemY, n, y1 + 0.5) - 1
		for k = g.lo, g.hi do
			if k < lo or k > hi then
				local cell = g.cells[k]
				if cell then
					g.cells[k] = nil
					cell.root.Visible = false
					table.insert(g.free, cell)
				end
			end
		end
		for k = lo, hi do
			local cell = g.cells[k]
			if not cell then
				local fresh = table.remove(g.free) or g.make(g)
				fresh.ver = -1
				g.cells[k] = fresh
				cell = fresh
			end
			if cell.ver ~= g.version then
				cell.ver = g.version
				cell.root.Position = UDim2.fromOffset(g.itemX[k], g.itemY[k])
				cell.root.Size = UDim2.fromOffset(g.cellW, g.cellH)
				g.bind(cell, g.items[k])
				cell.root.Visible = true
			end
		end
		g.lo, g.hi = lo, hi
		for s, sec in g.sections do
			local hy = g.headerY[s]
			local h = g.headers[s]
			if hy + L.SECTION_H >= y0 and hy <= y1 then
				local cell = h
				if not cell then
					local fresh = table.remove(g.freeHeaders) or makeHeaderCell(g)
					fresh.ver = -1
					g.headers[s] = fresh
					cell = fresh
				end
				if cell.ver ~= g.version then
					cell.ver = g.version
					cell.root.Position = UDim2.fromOffset(0, hy)
					cell.root.Size = UDim2.fromOffset(g.width, L.SECTION_H)
					cell.bar.BackgroundColor3 = sec.color
					cell.title.Text = sec.title
					cell.title.TextColor3 = if sec.key == "NextSeason" then C.Gold else C.Text
					cell.sub.Text = sec.sub
					cell.root.Visible = true
				end
			elseif h then
				g.headers[s] = nil
				h.root.Visible = false
				table.insert(g.freeHeaders, h)
			end
		end
	end

	local function gridLayout(g: Grid)
		local w = g.width
		local cols = math.max(1, math.floor((w + GAP) / (g.minW + GAP)))
		local cellW = math.floor((w - (cols - 1) * GAP) / cols)
		g.cols, g.cellW = cols, cellW
		table.clear(g.itemX)
		table.clear(g.itemY)
		table.clear(g.headerY)
		local y = g.topH + GAP
		for s, sec in g.sections do
			g.headerY[s] = y
			y += L.SECTION_H
			for i = 0, sec.count - 1 do
				local k = sec.first + i
				g.itemX[k] = (i % cols) * (cellW + GAP)
				g.itemY[k] = y + (i // cols) * (g.cellH + GAP)
			end
			y += math.ceil(sec.count / cols) * (g.cellH + GAP) + 8
		end
		g.total = math.max(y + 64, g.minTotal) -- room for the status line under the last row
		g.scroller.CanvasSize = UDim2.fromOffset(0, g.total)
		g.top.Size = UDim2.fromOffset(w, g.topH)
		g.version += 1
	end

	local function gridReleaseAll(g: Grid)
		for k, cell in g.cells do
			cell.root.Visible = false
			table.insert(g.free, cell)
			g.cells[k] = nil
		end
		for s, h in g.headers do
			h.root.Visible = false
			table.insert(g.freeHeaders, h)
			g.headers[s] = nil
		end
		g.lo, g.hi = 1, 0
	end

	function gridSetData(g: Grid, items: { any }, sections: { Section })
		gridReleaseAll(g)
		g.items = items
		g.sections = sections
		gridLayout(g)
		gridUpdate(g)
	end

	function gridResize(g: Grid, width: number, viewH: number, topH: number)
		g.viewH = viewH
		if width ~= g.width or topH ~= g.topH then
			g.width = width
			g.topH = topH
			gridReleaseAll(g)
			gridLayout(g)
		end
		gridUpdate(g)
	end

	function gridEach(g: Grid, fn: (any) -> ())
		for k = g.lo, g.hi do
			local cell = g.cells[k]
			if cell then
				fn(cell)
			end
		end
	end

	function addSection(items: { any }, sections: { Section }, key: string, title: string, color: Color3, list: { any }, sub: string)
		if #list == 0 then
			return
		end
		table.insert(sections, { key = key, title = title, sub = sub, color = color, first = #items + 1, count = #list })
		for _, e in list do
			table.insert(items, e)
		end
	end

	function newScroller(parent: Instance, name: string): ScrollingFrame
		local sc = Instance.new("ScrollingFrame")
		sc.Name = name
		sc.BackgroundTransparency = 1
		sc.BorderSizePixel = 0
		sc.Size = UDim2.fromScale(1, 1)
		sc.CanvasSize = UDim2.new()
		sc.ScrollBarThickness = 6
		sc.ScrollBarImageColor3 = C.Carbon
		sc.ScrollingDirection = Enum.ScrollingDirection.Y
		sc.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
		sc.Selectable = false
		-- the cards' 3 px outlines sit outside their frames: inset the canvas so the scroller never clips them
		local inset = Instance.new("UIPadding")
		inset.PaddingLeft = UDim.new(0, 4)
		inset.PaddingTop = UDim.new(0, 4)
		inset.Parent = sc
		sc.Parent = parent
		return sc
	end

	function newGrid(parent: Instance, minW: number, cellH: number, make: (Grid) -> any, bind: (any, any) -> ()): Grid
		local sc = newScroller(parent, "List")
		local top = Instance.new("Frame")
		top.Name = "Top"
		top.BackgroundTransparency = 1
		top.Parent = sc
		local g: Grid = {
			scroller = sc,
			top = top,
			topH = 0,
			minW = minW,
			cellH = cellH,
			width = 0,
			viewH = 0,
			cols = 1,
			cellW = minW,
			items = {},
			sections = {},
			itemX = {},
			itemY = {},
			headerY = {},
			total = 0,
			minTotal = 0,
			cells = {},
			free = {},
			headers = {},
			freeHeaders = {},
			lo = 1,
			hi = 0,
			version = 0,
			make = make,
			bind = bind,
		}
		sc:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			gridUpdate(g)
		end)
		return g
	end
end

Grid.gridSetData = gridSetData
Grid.gridResize = gridResize
Grid.gridEach = gridEach
Grid.addSection = addSection
Grid.newScroller = newScroller
Grid.newGrid = newGrid

return Grid
