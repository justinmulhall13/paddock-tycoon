--!strict
-- Shared set dressing. The venue's twelve invented sponsors (colours, fonts and GUI-built logo
-- marks), the SurfaceGui painters that put them on parts (wall wraps, the event title, naming
-- banners, team bands, colour spans, step-and-repeat), venue props (hoardings, giant screens,
-- flags, camera towers), plus text labels, legacy sponsor boards and simple people.
--
-- Every logo is built from Frames, UICorners and TextLabels (no images). Painters lay out in the
-- canvas's own pixels (SizingMode PixelsPerStud, so the canvas is face size x PixelsPerStud) and
-- write whole-pixel scale coordinates and TextSizes, so edges stay crisp and every wordmark fills
-- its box. Nothing uses layouts. Glowing painters (LED: screens, lightboxes) tag their part
-- LEDBoard, so DayNight brightens them at night. Every other painter tags its SurfaceGui
-- BrandCanvas and follows the server's workspace Daylight attribute: at night it takes less of
-- its own light, so the floodlights shape it (see `canvas`).
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Teams = require(Shared.Config.Teams)

local Decor = {}

Decor.FONT = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
Decor.MARKER = Font.new("rbxasset://fonts/families/PermanentMarker.json")

-- ─────────────────────────────── brands ───────────────────────────────

export type Brand = {
	id: string,
	name: string,
	tag: string?,
	role: string,
	primary: Color3, -- field
	secondary: Color3, -- wordmark
	accent: Color3, -- mark, stripe
	accent2: Color3?,
	font: Font,
	aspect: number, -- wordmark width / height
	mark: string, -- "sun" | "tyre" | "bubbles" | "star" | "parcels" | "bolt" | "clock" | "drop" | "pixels" | "halo" | "disc" | "fin"
}

local function F(family: string, weight: Enum.FontWeight?, italic: boolean?): Font
	return Font.new("rbxasset://fonts/families/" .. family .. ".json", weight or Enum.FontWeight.Regular, if italic then Enum.FontStyle.Italic else Enum.FontStyle.Normal)
end
local function hex(h: string): Color3
	return Color3.fromHex(h)
end

-- `aspect` is the wordmark's width over the lockup height, measured from the Roblox Studio font
-- files (advance widths, scaled for the heavier face where Studio ships only a lighter file, at the
-- capital height `text` below gives every font) plus 3%, so lockups close up and centre instead of
-- trailing the spare width a #name x k estimate leaves (up to two thirds of the word for FIZZLO).
Decor.BRANDS = {
	solvanta = {
		id = "solvanta",
		name = "SOLVANTA",
		role = "Title sponsor (energy and finance group)",
		primary = hex("#2B1D7A"),
		secondary = hex("#FFFFFF"),
		accent = hex("#FF7A1A"),
		font = F("Roboto", Enum.FontWeight.Heavy, true),
		aspect = 4.73,
		mark = "sun",
	},
	halcyra = {
		id = "halcyra",
		name = "HALCYRA",
		tag = "TYRES",
		role = "Tyre partner",
		primary = hex("#17181C"),
		secondary = hex("#FFFFFF"),
		accent = hex("#18C3EB"),
		font = F("RobotoCondensed", Enum.FontWeight.Bold, true),
		aspect = 3.57,
		mark = "tyre",
	},
	fizzlo = {
		id = "fizzlo",
		name = "FIZZLO",
		role = "Refreshment partner (soda)",
		primary = hex("#1E9E4A"),
		secondary = hex("#FFFFFF"),
		accent = hex("#FF5FA2"),
		font = F("LuckiestGuy"),
		aspect = 2.53,
		mark = "bubbles",
	},
	novafuel = {
		id = "novafuel",
		name = "NOVAFUEL",
		role = "Fuel partner",
		primary = hex("#0B4FC8"),
		secondary = hex("#FFFFFF"),
		accent = hex("#FFB31A"),
		font = F("Michroma"),
		aspect = 6.51,
		mark = "star",
	},
	korvex = {
		id = "korvex",
		name = "KORVEX",
		tag = "LOGISTICS",
		role = "Logistics partner",
		primary = hex("#D7263D"),
		secondary = hex("#FFFFFF"),
		accent = hex("#26282E"),
		font = F("Oswald", Enum.FontWeight.Bold),
		aspect = 2.50,
		mark = "parcels",
	},
	voltrix = {
		id = "voltrix",
		name = "VOLTRIX",
		role = "Energy drink partner",
		primary = hex("#9BDC12"),
		secondary = hex("#2A0B5C"),
		accent = hex("#7C2CFF"),
		font = F("Bangers"),
		aspect = 2.19,
		mark = "bolt",
	},
	stratova = {
		id = "stratova",
		name = "STRATOVA",
		role = "Official timekeeper",
		primary = hex("#6E1530"),
		secondary = hex("#FFFFFF"),
		accent = hex("#CFD6DE"),
		accent2 = hex("#E63946"),
		font = F("Jura", Enum.FontWeight.Bold),
		aspect = 5.01,
		mark = "clock",
	},
	torqua = {
		id = "torqua",
		name = "TORQUA",
		tag = "OIL",
		role = "Lubricants partner",
		primary = hex("#343C48"),
		secondary = hex("#FFFFFF"),
		accent = hex("#2FE3A6"),
		font = F("Sarpanch", Enum.FontWeight.Heavy),
		aspect = 4.27,
		mark = "drop",
	},
	pixelwave = {
		id = "pixelwave",
		name = "PIXELWAVE",
		role = "Gaming and streaming partner",
		primary = hex("#B0237E"),
		secondary = hex("#FFFFFF"),
		accent = hex("#29E0FF"),
		accent2 = hex("#FFE14D"),
		font = F("FredokaOne"),
		aspect = 5.15,
		mark = "pixels",
	},
	lumenta = {
		id = "lumenta",
		name = "LUMENTA",
		role = "Lighting and broadcast technology partner",
		primary = hex("#FFC20E"),
		secondary = hex("#1E2A5A"),
		accent = hex("#FFFFFF"),
		accent2 = hex("#FF7A1A"),
		font = F("Nunito", Enum.FontWeight.ExtraBold),
		aspect = 4.43,
		mark = "halo",
	},
	brakewell = {
		id = "brakewell",
		name = "BRAKEWELL",
		role = "Brakes partner",
		primary = hex("#FF6B00"),
		secondary = hex("#141414"),
		accent = hex("#FFFFFF"),
		font = F("RobotoCondensed", Enum.FontWeight.Bold),
		aspect = 4.52,
		mark = "disc",
	},
	zephyra = {
		id = "zephyra",
		name = "ZEPHYRA",
		tag = "AIR",
		role = "Airline partner",
		primary = hex("#0A5A70"),
		secondary = hex("#FFFFFF"),
		accent = hex("#FF6F59"),
		font = F("JosefinSans", Enum.FontWeight.Bold),
		aspect = 4.35,
		mark = "fin",
	},
} :: { [string]: Brand }

-- Tag width over the tag's own height, measured like `aspect`.
local TAG_W: { [string]: number } = { halcyra = 2.39, korvex = 3.28, torqua = 1.68, zephyra = 1.51 }

-- Legacy order: Decor.SPONSORS / Decor.sponsor(i) follow it (the food trucks use sponsor(3, 6, 9, 12)).
Decor.ORDER = { "solvanta", "halcyra", "fizzlo", "novafuel", "korvex", "voltrix", "stratova", "torqua", "pixelwave", "lumenta", "brakewell", "zephyra" }

Decor.EVENT = { sponsor = "solvanta", name = "PADDOCK GRAND PRIX", full = "SOLVANTA PADDOCK GRAND PRIX" }

function Decor.brand(id: string): Brand
	local b = Decor.BRANDS[id]
	assert(b, "Decor: unknown brand " .. tostring(id))
	return b
end

-- Legacy sponsor tuple: { displayName, primary (field), secondary (text), brand id }.
export type Sponsor = { any }
Decor.SPONSORS = {} :: { Sponsor }
for _, id in Decor.ORDER do
	local b = Decor.brand(id)
	local tag = b.tag
	table.insert(Decor.SPONSORS, { if tag then b.name .. " " .. tag else b.name, b.primary, b.secondary, id })
end

function Decor.sponsor(i: number): Sponsor
	return Decor.SPONSORS[(i - 1) % #Decor.SPONSORS + 1]
end

-- ─────────────────────────────── colour helpers ───────────────────────────────

local WHITE = Color3.new(1, 1, 1)
local CHEQUER_BLACK = Color3.fromRGB(14, 14, 16)
local LIVE_RED = hex("#E5323E")
local SCREEN_BLACK = Color3.fromRGB(10, 12, 16)
local INK = Color3.fromRGB(20, 22, 26)

local function linear(c: number): number
	return if c <= 0.04045 then c / 12.92 else ((c + 0.055) / 1.055) ^ 2.4
end
local function luminance(c: Color3): number
	return 0.2126 * linear(c.R) + 0.7152 * linear(c.G) + 0.0722 * linear(c.B)
end
-- WCAG relative-luminance contrast ratio (1 .. 21).
local function contrast(a: Color3, b: Color3): number
	local la, lb = luminance(a), luminance(b)
	return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end
-- A colour reads as a separate element on `bg`: enough luminance contrast and far enough apart in
-- RGB (charcoal on signal red fails the second test, coral on petrol passes both).
local function distinct(fg: Color3, bg: Color3): boolean
	local dr, dg, db = fg.R - bg.R, fg.G - bg.G, fg.B - bg.B
	return contrast(fg, bg) >= 2.2 and math.sqrt(dr * dr + dg * dg + db * db) >= 0.78
end

-- Colours one lockup draws with. `pri`/`sec` are the mark's primary / secondary parts; inverting
-- swaps them with the field and wordmark (tyre belts: white field, graphite logo).
type Ink = { field: Color3, word: Color3, pri: Color3, sec: Color3, acc: Color3, acc2: Color3, tag: Color3 }
local function inkOf(b: Brand, invert: boolean?): Ink
	local field = if invert then b.secondary else b.primary
	local word = if invert then b.primary else b.secondary
	return {
		field = field,
		word = word,
		pri = field,
		sec = word,
		acc = b.accent,
		acc2 = b.accent2 or b.accent,
		tag = if distinct(b.accent, field) then b.accent else word,
	}
end

-- Team colours plus the band text colour (whichever of secondary / accent contrasts more with the
-- primary) and the stripe colour (the other one).
local function teamInk(team: Teams.Team): (Color3, Color3, Color3)
	local p, s, a = hex(team.primary), hex(team.secondary), hex(team.accent)
	if contrast(s, p) >= contrast(a, p) then
		return p, s, a
	end
	return p, a, s
end

-- ─────────────────────────────── type metrics ───────────────────────────────
-- Layouts give each text a nominal box drawn for Roboto's proportions (capitals 0.607 of it);
-- `text` picks the TextSize and a one-line box so every font's capitals come out that size,
-- centred in the nominal box.
--
-- Measured from the Roblox Studio font files, as fractions of the font's line height (ascender -
-- descender + line gap): `cap` is the capital height and `mid` the capitals' centre from the line
-- top (Sarpanch's capitals take 44% of the line, JosefinSans's 72%). Roblox does not draw every
-- font at that line height, though: TextService (server and client) and re-laid-out live labels
-- agree that TitilliumWeb Heavy Italic and Roboto draw 0.91 of their line model, Oswald and
-- Bangers within 1.5% of it. `scale` is that factor (1 where none): Roblox draws the font `scale`
-- times its model, so its capitals are `cap * scale` of the TextSize and every advance `scale`
-- times wider. (Raw TextBounds from a Studio client that is not rendering, e.g. a locked screen,
-- keep fallback-font widths until a re-layout: never fit these from them.) Where the host can
-- measure text (`measured` below: TextService on the game server), the measured widths replace
-- the scale and the tables, so wordmarks also fill their boxes in fonts drawn smaller than modelled.
local REF_CAP = 0.607
type Metric = { cap: number, mid: number, scale: number? }
local METRICS: { [string]: Metric } = {
	Roboto = { cap = 0.607, mid = 0.488, scale = 0.91 },
	RobotoCondensed = { cap = 0.607, mid = 0.488 },
	LuckiestGuy = { cap = 0.702, mid = 0.352 },
	Michroma = { cap = 0.527, mid = 0.549 },
	Oswald = { cap = 0.547, mid = 0.532 },
	Bangers = { cap = 0.695, mid = 0.482 },
	Jura = { cap = 0.545, mid = 0.543 },
	Sarpanch = { cap = 0.444, mid = 0.528 },
	FredokaOne = { cap = 0.606, mid = 0.502 },
	Nunito = { cap = 0.521, mid = 0.481 },
	JosefinSans = { cap = 0.723, mid = 0.389 },
	TitilliumWeb = { cap = 0.4405, mid = 0.5247, scale = 0.91 }, -- the Black face
}

local function familyOf(font: Font): string?
	return string.match(font.Family, "families/(%w+)%.json$")
end

local function baseMetrics(font: Font): Metric?
	local family = familyOf(font)
	return if family then METRICS[family] else nil
end

local function sameFont(a: Font, b: Font): boolean
	return a.Family == b.Family and a.Weight == b.Weight and a.Style == b.Style
end

local function fontKey(font: Font): string
	return font.Family .. "|" .. tostring(font.Weight) .. "|" .. tostring(font.Style)
end

-- Decor.FONT advance widths per character over the nominal box height: the Titillium Web Black
-- file (Roblox's face for Heavy Italic; it measured within 0.4% of the Studio TextBounds on four
-- strings, the Bold file 1.6%), advance over capital height times REF_CAP. `nameWidth` sums them
-- for the event name, stand names and labels.
local FONT_W: { [string]: number } = {
	A = 0.579, B = 0.550, C = 0.483, D = 0.593, E = 0.497, F = 0.472, G = 0.561, H = 0.593, I = 0.265,
	J = 0.291, K = 0.552, L = 0.443, M = 0.775, N = 0.623, O = 0.607, P = 0.554, Q = 0.604, R = 0.559,
	S = 0.524, T = 0.470, U = 0.581, V = 0.542, W = 0.829, X = 0.528, Y = 0.535, Z = 0.515, [" "] = 0.195,
	["-"] = 0.323, ["."] = 0.255, [","] = 0.262, ["'"] = 0.241, ["/"] = 0.498, [":"] = 0.261, ["&"] = 0.636,
}
local function nameWidth(str: string): number
	local w = 0
	for i = 1, #str do
		local ch = string.sub(str, i, i)
		w += FONT_W[ch] or (if string.match(ch, "%d") then 0.498 else 0.6)
	end
	return w
end

-- Roblox's TextSize ceiling.
local MAX_TEXT_SIZE = 100

-- Advance width of `str` in `font` over the TextSize, from the font files (the line model), or
-- nil for an unmeasured font. Decor.FONT sums FONT_W; a brand font measures the brand's own
-- wordmark or tag (`aspect`, TAG_W, less their 3% spare) and any other string at that wordmark's
-- average letter. FONT_W and the aspects are over the nominal height, whose line is REF_CAP / cap
-- of it.
local ASPECT_SPARE = 1.03
local function tableAdvance(str: string, font: Font): number?
	local family = familyOf(font)
	local m = if family then METRICS[family] else nil
	if not family or not m then
		return nil
	end
	local w: number? = nil
	if family == familyOf(Decor.FONT) then
		w = nameWidth(str)
	else
		for _, id in Decor.ORDER do
			local b = Decor.BRANDS[id]
			if familyOf(b.font) == family then
				if str == b.name then
					w = b.aspect / ASPECT_SPARE
					break
				elseif str == b.tag then
					w = (TAG_W[id] or #str * b.aspect / #b.name) / ASPECT_SPARE
					break
				end
				w = w or #str * b.aspect / #b.name / ASPECT_SPARE
			end
		end
	end
	return if w then w * m.cap / REF_CAP else nil
end

-- Roblox's own measure: TextService:GetTextBoundsAsync, once per font and string, at TextSize 100
-- (widths scale with the size; about 30 calls for the circuit). It yields, so it runs only in a
-- thread that can yield, and stops for good after a call that takes MEASURE_TIMEOUT seconds or
-- once the calls have taken MEASURE_BUDGET seconds in all. Before trusting the host, the event
-- name in Decor.FONT must measure within MEASURE_TOLERANCE of the width the Studio client showed
-- (its `scale`); a host that cannot measure (no TextService, as in the offline harness) or
-- measures otherwise (a server without the fonts) keeps the tables and scales above.
local MEASURE_SIZE = 100
local MEASURE_TIMEOUT = 3
local MEASURE_BUDGET = 10
local MEASURE_TOLERANCE = 0.06
local MIN_SCALE, MAX_SCALE = 0.6, 1.6
local measureState: string = "untried" -- "untried" | "on" | "off"
local measureService: TextService? = nil
local measuredAdv: { [string]: number | false } = {}
local measureSpent = 0

local function boundsAdvance(str: string, font: Font): number?
	local service = measureService
	if not service then
		return nil
	end
	local result: number? = nil
	local done = false
	task.spawn(function()
		local ok, bounds = pcall(function(): Vector2
			local params = Instance.new("GetTextBoundsParams")
			params.Text = str
			params.Font = font
			params.Size = MEASURE_SIZE
			params.Width = 100000
			return service:GetTextBoundsAsync(params)
		end)
		if ok and typeof(bounds) == "Vector2" and bounds.X > 0 then
			result = bounds.X / MEASURE_SIZE
		end
		done = true
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < MEASURE_TIMEOUT do
		task.wait()
	end
	measureSpent += os.clock() - t0
	if not done or measureSpent > MEASURE_BUDGET then
		measureState = "off" -- a host this slow to measure builds from the tables from here on
		return nil
	end
	return result
end

local function measuring(): boolean
	if measureState ~= "untried" then
		return measureState == "on"
	end
	if not coroutine.isyieldable() then
		return false -- this caller cannot wait; a later one may
	end
	measureState = "off"
	local ok, service = pcall(function(): TextService
		return game:GetService("TextService")
	end)
	if not ok or not service then
		return false
	end
	measureService = service
	local name, m = Decor.EVENT.name, baseMetrics(Decor.FONT)
	local w, t = boundsAdvance(name, Decor.FONT), tableAdvance(name, Decor.FONT)
	if w and t and m and math.abs(w / (t * (m.scale or 1)) - 1) <= MEASURE_TOLERANCE then
		measuredAdv[fontKey(Decor.FONT) .. "|" .. name] = w
		measureState = "on"
		return true
	end
	measureService = nil
	return false
end

-- Measured advance of `str` over the TextSize, or nil where the host cannot measure.
local function measured(str: string, font: Font): number?
	if not measuring() then
		return nil
	end
	local key = fontKey(font) .. "|" .. str
	local v = measuredAdv[key]
	if v == nil then
		v = boundsAdvance(str, font) or false
		measuredAdv[key] = v
	end
	return if v then v else nil
end

-- How much bigger than its line model Roblox draws `font`: measured on the font's own reference
-- string (the event name for Decor.FONT, a brand's wordmark for its font), else `scale`.
local scales: { [string]: number } = {}
local function scaleOf(font: Font, m: Metric): number
	local key = fontKey(font)
	local cached = scales[key]
	if cached then
		return cached
	end
	local s = m.scale or 1
	local ref: string? = if sameFont(font, Decor.FONT) then Decor.EVENT.name else nil
	if not ref then
		for _, id in Decor.ORDER do
			local b = Decor.BRANDS[id]
			if sameFont(font, b.font) then
				ref = b.name
				break
			end
		end
	end
	if ref then
		local w, t = measured(ref, font), tableAdvance(ref, font)
		-- within the range Studio showed (0.65 .. 1.3), so a stray measure cannot blow a text up
		if w and t and t > 0 and w / t >= MIN_SCALE and w / t <= MAX_SCALE then
			s = w / t
		end
	end
	if measureState ~= "untried" then
		scales[key] = s
	end
	return s
end

-- The metrics `text` lays out with: capitals `cap` of the TextSize, their centre `mid` of the line
-- from its top (the drawn glyphs scale about the line's centre).
local function metricsOf(font: Font): { cap: number, mid: number }?
	local m = baseMetrics(font)
	if not m then
		return nil
	end
	local k = scaleOf(font, m)
	return { cap = m.cap * k, mid = 0.5 + (m.mid - 0.5) * k }
end

-- Largest nominal text height whose line stays under the TextSize ceiling.
local function maxTextH(font: Font): number
	local m = metricsOf(font)
	return math.floor(98 * (if m then m.cap else REF_CAP) / REF_CAP)
end

-- Advance width of `str` in `font` over the TextSize it is drawn at: measured, else the table
-- width times the font's scale; nil for an unmeasured font.
local function advanceOf(str: string, font: Font): number?
	local w = measured(str, font)
	if w then
		return w
	end
	local t, m = tableAdvance(str, font), baseMetrics(font)
	return if t and m then t * scaleOf(font, m) else nil
end

-- Wrapped lines fill at most this share of the box width, so Roblox's own line breaks (made on
-- its measure, not ours) land where ours do.
local WRAP_SLACK = 0.94

-- Largest whole-pixel TextSize at which `str`, broken greedily at spaces, fits w x h; nil when a
-- word is unmeasured or nothing fits.
local function wrapFit(str: string, font: Font, w: number, h: number): number?
	local words: { number } = {}
	for word in string.gmatch(str, "%S+") do
		local a = advanceOf(word, font)
		if not a then
			return nil
		end
		table.insert(words, a)
	end
	local space = advanceOf(" ", font)
	if #words == 0 or not space then
		return nil
	end
	local width = WRAP_SLACK * w
	for size = math.min(math.floor(h), MAX_TEXT_SIZE), 1, -1 do
		local lines, line, fits = 1, 0, true
		for _, a in words do
			local ww = a * size
			if ww > width then
				fits = false
				break
			end
			if line == 0 then
				line = ww
			elseif line + (space + a) * size <= width then
				line += (space + a) * size
			else
				lines += 1
				line = ww
			end
		end
		if fits and lines * size <= h then
			return size
		end
	end
	return nil
end

-- ─────────────────────────────── drawing primitives ───────────────────────────────
-- A pen draws into `parent`, whose size is W x H in the pen's units (canvas pixels for painters,
-- lockup heights for Decor.logo). Positions become scale coordinates, so nothing depends on
-- AbsoluteSize. `z` orders siblings (the guis use ZIndexBehavior.Sibling).

type Pen = { parent: Instance, W: number, H: number, snap: boolean, z: number }

local function penOf(parent: Instance, W: number, H: number, snap: boolean): Pen
	return { parent = parent, W = math.max(W, 1e-6), H = math.max(H, 1e-6), snap = snap, z = 0 }
end

local function snapTo(pen: Pen, v: number): number
	return if pen.snap then math.floor(v + 0.5) else v
end

local function corner(f: GuiObject, r: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(r, 0)
	c.Parent = f
end

-- Frame centred at (cx, cy) with size (w, h); `rot` degrees clockwise about its centre; `round`
-- adds a UICorner of that scale (0.5 = circle). A nil colour makes a transparent frame.
local function shape(pen: Pen, cx: number, cy: number, w: number, h: number, color: Color3?, rot: number?, round: number?): Frame
	local f = Instance.new("Frame")
	f.BorderSizePixel = 0
	if color then
		f.BackgroundColor3 = color
	else
		f.BackgroundTransparency = 1
	end
	f.AnchorPoint = Vector2.new(0.5, 0.5)
	f.Position = UDim2.fromScale(cx / pen.W, cy / pen.H)
	f.Size = UDim2.fromScale(w / pen.W, h / pen.H)
	if rot and rot ~= 0 then
		f.Rotation = rot
	end
	pen.z += 1
	f.ZIndex = pen.z
	if round then
		corner(f, round)
	end
	f.Parent = pen.parent
	return f
end

-- Axis-aligned rectangle by its edges, snapped to whole pixels on pixel pens.
local function rect(pen: Pen, x0: number, y0: number, x1: number, y1: number, color: Color3?, round: number?): Frame
	x0, y0, x1, y1 = snapTo(pen, x0), snapTo(pen, y0), snapTo(pen, x1), snapTo(pen, y1)
	return shape(pen, (x0 + x1) / 2, (y0 + y1) / 2, x1 - x0, y1 - y0, color, nil, round)
end

-- The whole-pixel TextSize `text` gives one line of `str` in a nominal box `w` (whole pixels) by
-- `h` on a pixel pen: the size that makes its capitals 0.607 h tall, or less where the string would
-- overrun the width.
local function lineSize(w: number, h: number, str: string, font: Font, m: { cap: number, mid: number }): number
	local s = math.floor(h * REF_CAP / m.cap + 0.5)
	local adv = advanceOf(str, font)
	if adv and adv > 0 then
		s = math.min(s, math.floor(w / adv + 1e-6))
	end
	return math.clamp(s, 1, MAX_TEXT_SIZE)
end

-- Text in the nominal box with top-left (x, y) and size (w, h).
-- On a pixel pen the size is explicit, never TextScaled (Roblox clears TextScaled when TextWrapped
-- is set false after it, which left nearly every wordmark at the default 8 px). One line gets the
-- whole-pixel TextSize nearest to the one that makes its capitals 0.607 h tall, or less where the
-- string would overrun the box width (`lineSize`), at most `maxSize` (a row of labels that must
-- match passes its smallest fit), in a box exactly one line tall placed so the capitals stay
-- centred in the nominal box (type metrics above). Wrapped (multi-line) text keeps the nominal box
-- and the largest TextSize whose lines fit it. Only where the size cannot be worked out (a pen in
-- lockup heights, as in Decor.logo, or an unmeasured font) does Roblox scale the text, with
-- TextWrapped set first.
local function text(
	pen: Pen,
	x: number,
	y: number,
	w: number,
	h: number,
	str: string,
	font: Font,
	color: Color3,
	xAlign: Enum.TextXAlignment?,
	wrapped: boolean?,
	maxSize: number?
): TextLabel
	local m = metricsOf(font)
	local size: number? = nil
	if pen.snap and m then
		if wrapped then
			size = wrapFit(str, font, snapTo(pen, w), snapTo(pen, h))
			if size and maxSize then
				size = math.clamp(math.floor(maxSize), 1, size)
			end
		else
			-- the nearest whole pixel to the line height, but never wider than the box
			local s = lineSize(snapTo(pen, w), h, str, font, m)
			if maxSize then
				s = math.clamp(math.floor(maxSize), 1, s)
			end
			y += h / 2 - m.mid * s
			h = s
			size = s
		end
	elseif m and not wrapped then
		local line = h * REF_CAP / m.cap
		y += h / 2 - m.mid * line
		h = line
	end
	local bx, by = snapTo(pen, x), snapTo(pen, y)
	local bw, bh = snapTo(pen, w), if size and not wrapped then size else snapTo(pen, h)
	if size and not wrapped then
		-- 1 px of slack all round the one-line box: Roblox rounds small glyph advances up to half
		-- pixels, so a string sized to the exact box reported TextFits false 0.5-1.5 px over; the
		-- text itself draws in the same place (centred vertically, the box grown away from its
		-- alignment edge)
		local align = xAlign or Enum.TextXAlignment.Center
		bx -= if align == Enum.TextXAlignment.Left then 0 elseif align == Enum.TextXAlignment.Right then 2 else 1
		bw += 2
		by -= 1
		bh += 2
	end
	local t = Instance.new("TextLabel")
	t.Name = "Text"
	t.BackgroundTransparency = 1
	t.BorderSizePixel = 0
	t.Position = UDim2.fromScale(bx / pen.W, by / pen.H)
	t.Size = UDim2.fromScale(bw / pen.W, bh / pen.H)
	t.FontFace = font
	t.Text = str
	if size then
		t.TextScaled = false
		t.TextWrapped = wrapped == true
		t.TextSize = size
	else
		t.TextWrapped = true
		t.TextScaled = true
	end
	t.TextColor3 = color
	t.TextXAlignment = xAlign or Enum.TextXAlignment.Center
	t.TextYAlignment = Enum.TextYAlignment.Center
	pen.z += 1
	t.ZIndex = pen.z
	t.Parent = pen.parent
	return t
end

-- ─────────────────────────────── logo marks ───────────────────────────────
-- Each mark fills the square with top-left (x, y) and side s. Coordinates below are fractions of
-- that square (origin top-left, centre points). `full` adds the detail used on banners, screens,
-- flags, the podium and the gantry; the simple marks have at most three shapes.

local function drawMark(pen: Pen, kind: string, x: number, y: number, s: number, k: Ink, full: boolean)
	local function R(cx: number, cy: number, w: number, h: number, color: Color3?, rot: number?, round: number?): Frame
		return shape(pen, x + cx * s, y + cy * s, w * s, h * s, color, rot, round)
	end
	local function dot(cx: number, cy: number, d: number, color: Color3): Frame
		return R(cx, cy, d, d, color, nil, 0.5)
	end
	-- a clock hand of length `len` with one end on the centre, `deg` clockwise from twelve o'clock
	local function hand(len: number, wid: number, deg: number, color: Color3)
		local a = math.rad(deg)
		R(0.5 + len / 2 * math.sin(a), 0.5 - len / 2 * math.cos(a), wid, len, color, deg)
	end

	if kind == "sun" then
		-- horizon bar with a half sun rising from it (the clip frame hides the lower half)
		R(0.5, 0.73, 1, 0.14, k.sec)
		local clip = R(0.5, 0.36, 0.8, 0.6, nil) -- x 0.1 .. 0.9, y 0.06 .. 0.66
		clip.ClipsDescendants = true
		shape(penOf(clip, 0.8 * s, 0.6 * s, false), 0.4 * s, 0.6 * s, 0.8 * s, 0.8 * s, k.acc, nil, 0.5)
		if full then
			R(0.5, 0.89, 0.76, 0.06, k.acc)
		end
	elseif kind == "tyre" then
		dot(0.5, 0.5, 1, k.sec)
		if full then
			-- tread notches cut into the outer ring at north, east, south and west
			R(0.5, 0.08, 0.08, 0.16, k.pri)
			R(0.92, 0.5, 0.16, 0.08, k.pri)
			R(0.5, 0.92, 0.08, 0.16, k.pri)
			R(0.08, 0.5, 0.16, 0.08, k.pri)
		end
		dot(0.5, 0.5, 0.62, k.pri)
		dot(0.5, 0.5, 0.28, k.acc)
	elseif kind == "bubbles" then
		dot(0.36, 0.62, 0.56, k.sec)
		dot(0.30, 0.18, 0.22, k.sec)
		dot(0.74, 0.34, 0.36, k.acc)
		if full then
			dot(0.27, 0.53, 0.1, k.pri) -- highlight in the big bubble
		end
	elseif kind == "star" then
		-- two squares, one turned 45 degrees: an eight-point star with a round centre
		R(0.5, 0.5, 0.62, 0.62, k.acc)
		R(0.5, 0.5, 0.62, 0.62, k.acc, 45)
		dot(0.5, 0.5, 0.26, k.sec)
	elseif kind == "parcels" then
		-- three stacked boxes stepping up and to the right (top-left corners as in the brand sheet)
		local boxes: { { number } } = { { 0.0, 0.55 }, { 0.32, 0.32 }, { 0.64, 0.09 } }
		for i, b in boxes do
			local cx, cy = b[1] + 0.18, b[2] + 0.18
			if full then
				R(cx, cy, 0.44, 0.44, k.pri) -- 0.04 gap line round each box
			end
			R(cx, cy, 0.36, 0.36, if i == 2 then k.acc else k.sec)
		end
	elseif kind == "bolt" then
		-- two leaning strokes joined by a jog; the lower stroke steps right so it reads as a bolt
		R(0.50, 0.29, 0.24, 0.58, k.acc, 25)
		R(0.52, 0.53, 0.46, 0.15, k.acc, -12)
		R(0.52, 0.75, 0.24, 0.56, k.acc, 25)
	elseif kind == "clock" then
		dot(0.5, 0.5, 1, k.acc)
		dot(0.5, 0.5, 0.84, k.sec)
		if full then
			hand(0.28, 0.08, -60, k.pri)
		end
		hand(0.40, 0.07, 50, k.pri)
		if full then
			hand(0.44, 0.03, 150, k.acc2)
			dot(0.5, 0.5, 0.1, k.acc2)
		end
	elseif kind == "drop" then
		-- a round bulb and a 45-degree square whose upper edges are tangent to it: the tip
		dot(0.5, 0.62, 0.68, k.acc)
		R(0.5, 0.62 - 0.34 * math.sqrt(0.5), 0.34, 0.34, k.acc, 45)
		if full then
			dot(0.38, 0.6, 0.12, k.sec)
		end
	elseif kind == "pixels" then
		R(0.15, 0.65, 0.3, 0.3, k.acc)
		R(0.50, 0.37, 0.3, 0.3, k.acc2)
		R(0.85, 0.65, 0.3, 0.3, k.sec)
		if full then
			-- two small pixels trailing off up and to the right
			R(0.775, 0.375, 0.15, 0.15, k.acc)
			R(0.925, 0.195, 0.15, 0.15, k.acc2)
		end
	elseif kind == "halo" then
		local ring = dot(0.5, 0.5, 1, WHITE)
		local g = Instance.new("UIGradient")
		g.Color = ColorSequence.new(k.sec, k.acc2)
		g.Rotation = 45
		g.Parent = ring
		dot(0.5, 0.5, 0.62, k.pri)
		dot(0.5, 0.5, 0.24, k.acc)
	elseif kind == "disc" then
		dot(0.5, 0.5, 1, k.acc)
		if full then
			for i = 0, 3 do
				local a = math.rad(45 + 90 * i)
				dot(0.5 + 0.33 * math.cos(a), 0.5 + 0.33 * math.sin(a), 0.09, k.pri)
			end
		end
		dot(0.5, 0.5, 0.34, k.pri)
		R(0.80, 0.50, 0.26, 0.52, k.sec, nil, 0.3) -- the caliper
	elseif kind == "fin" then
		-- a swept tail fin with a livery slash across its leading edge
		R(0.55, 0.5, 0.30, 0.90, k.acc, 28, 0.3)
		R(0.40, 0.55, 0.12, 0.70, k.sec, 28)
	else
		dot(0.5, 0.5, 0.8, k.acc)
	end
end

-- ─────────────────────────────── lockups ───────────────────────────────
-- Mark (h x h), a 0.22h gap, the wordmark (aspect x h) and, when tagged, a 0.18h gap and the tag
-- (0.55h tall, on the wordmark's baseline). On a pixel canvas the tag is left off when it would be
-- under MIN_TEXT px (a brand-guide minimum size: mark and wordmark carry the brand on small
-- surfaces, the descriptor joins on big ones). Text sizes here are nominal heights (capitals 0.607
-- of them in every font, see `text`). Wordmark and tag sit centred in their boxes, so a font that
-- draws a little narrower than its box leaves even gaps either side rather than a hole at the end.

local MARK_GAP, TAG_GAP, TAG_H = 0.22, 0.18, 0.55
local MIN_TEXT = 18
-- Wraps on low bands grow their lockup to this height (one pixel over MIN_TEXT, so a wordmark
-- snapped to whole pixels stays at or above it) while it fits in WRAP_FILL of the band.
local MIN_WORD = MIN_TEXT + 1
local WRAP_FILL = 0.8

local function tagAspect(b: Brand): number
	local tag = b.tag
	return if tag then TAG_H * (TAG_W[b.id] or #tag * b.aspect / #b.name) else 0
end

local function lockupAspectOf(b: Brand, markOnly: boolean?, tag: boolean?): number
	if markOnly then
		return 1
	end
	return 1 + MARK_GAP + b.aspect + (if tag and b.tag then TAG_GAP + tagAspect(b) else 0)
end

function Decor.lockupAspect(id: string, opts: { markOnly: boolean? }?): number
	return lockupAspectOf(Decor.brand(id), opts and opts.markOnly, true)
end

local function tagShown(pen: Pen, b: Brand, h: number): boolean
	return b.tag ~= nil and (not pen.snap or TAG_H * h >= MIN_TEXT)
end

-- Largest lockup height on `pen` (the wordmark box stays under TextScaled's 100 px ceiling).
local function maxLockupH(pen: Pen, b: Brand): number
	return if pen.snap then maxTextH(b.font) else math.huge
end

-- The biggest lockup that fits maxW x maxH on `pen`: height, aspect and whether the tag shows.
local function fitLockup(pen: Pen, b: Brand, maxW: number, maxH: number): (number, number, boolean)
	maxH = math.min(maxH, maxLockupH(pen, b))
	local tag = b.tag ~= nil
	local h = math.min(maxH, maxW / lockupAspectOf(b, false, tag))
	if tag and not tagShown(pen, b, h) then
		tag = false
		h = math.min(maxH, maxW / lockupAspectOf(b, false, false))
	end
	h = if pen.snap then math.floor(h) else h
	return h, lockupAspectOf(b, false, tag), tag
end

-- `wordOnly` leaves the mark off: the wordmark (and tag) start at x.
local function lockup(pen: Pen, b: Brand, x: number, y: number, h: number, simple: boolean, invert: boolean?, markOnly: boolean?, tag: boolean?, wordOnly: boolean?)
	local k = inkOf(b, invert)
	x, y, h = snapTo(pen, x), snapTo(pen, y), snapTo(pen, h)
	local wx = x
	if not wordOnly then
		drawMark(pen, b.mark, x, y, h, k, not simple)
		if markOnly then
			return
		end
		wx = x + (1 + MARK_GAP) * h
	end
	text(pen, wx, y, b.aspect * h, h, b.name, b.font, k.word, Enum.TextXAlignment.Center)
	local str = b.tag
	if str and tag then
		-- 0.55h nominal box, raised 0.09h off the bottom so its capitals share the wordmark's baseline
		text(pen, wx + (b.aspect + TAG_GAP) * h, y + 0.36 * h, tagAspect(b) * h, TAG_H * h, str, b.font, k.tag, Enum.TextXAlignment.Center)
	end
end

-- The event lockup on one line: chequer block (2h x h), sun mark, SOLVANTA in orange, a 0.35h gap,
-- PADDOCK GRAND PRIX in white.
local SOL = Decor.brand(Decor.EVENT.sponsor)
local EVENT_NAME_ASPECT = nameWidth(Decor.EVENT.name)
local EVENT_HEAD_ASPECT = 2 + MARK_GAP + 1 + MARK_GAP + SOL.aspect -- chequer, sun, SOLVANTA
local EVENT_ASPECT = EVENT_HEAD_ASPECT + 0.35 + EVENT_NAME_ASPECT

local function chequer(pen: Pen, x: number, y: number, h: number)
	local q = h / 2
	rect(pen, x, y, x + 2 * h, y + h, WHITE)
	for col = 0, 3 do
		local row = col % 2
		rect(pen, x + col * q, y + row * q, x + (col + 1) * q, y + (row + 1) * q, CHEQUER_BLACK)
	end
end

local function eventHead(pen: Pen, x: number, y: number, h: number, full: boolean)
	x, y, h = snapTo(pen, x), snapTo(pen, y), snapTo(pen, h)
	chequer(pen, x, y, h)
	local mx = x + (2 + MARK_GAP) * h
	drawMark(pen, SOL.mark, snapTo(pen, mx), y, h, inkOf(SOL), full)
	text(pen, mx + (1 + MARK_GAP) * h, y, SOL.aspect * h, h, SOL.name, SOL.font, SOL.accent, Enum.TextXAlignment.Center)
end

local function eventLine(pen: Pen, x: number, y: number, h: number, full: boolean)
	x, y, h = snapTo(pen, x), snapTo(pen, y), snapTo(pen, h)
	eventHead(pen, x, y, h, full)
	text(pen, x + (EVENT_HEAD_ASPECT + 0.35) * h, y, EVENT_NAME_ASPECT * h, h, Decor.EVENT.name, Decor.FONT, WHITE, Enum.TextXAlignment.Left)
end

-- Draws `id`'s lockup scaled to fit `holder` and centred; returns the transparent container
-- (a UIAspectRatioConstraint keeps it in proportion). Use it for custom layouts.
function Decor.logo(holder: GuiObject, id: string, opts: { simple: boolean?, invert: boolean?, markOnly: boolean? }?): Frame
	local b = Decor.brand(id)
	local o = opts or {}
	local A = lockupAspectOf(b, o.markOnly, true)
	local c = Instance.new("Frame")
	c.Name = "Logo"
	c.BackgroundTransparency = 1
	c.BorderSizePixel = 0
	c.AnchorPoint = Vector2.new(0.5, 0.5)
	c.Position = UDim2.fromScale(0.5, 0.5)
	c.Size = UDim2.fromScale(1, 1)
	local ratio = Instance.new("UIAspectRatioConstraint")
	ratio.AspectRatio = A
	ratio.Parent = c
	lockup(penOf(c, A, 1, false), b, 0, 0, 1, o.simple == true, o.invert, o.markOnly, true)
	c.Parent = holder
	return c
end

-- ─────────────────────────────── faces and canvases ───────────────────────────────

-- Canvas right (world), canvas up (world), canvas width and height (studs) of `face`.
function Decor.faceAxes(part: BasePart, face: Enum.NormalId): (Vector3, Vector3, number, number)
	local cf, s = part.CFrame, part.Size
	if face == Enum.NormalId.Front then
		return -cf.RightVector, cf.UpVector, s.X, s.Y
	elseif face == Enum.NormalId.Back then
		return cf.RightVector, cf.UpVector, s.X, s.Y
	elseif face == Enum.NormalId.Left then
		return -cf.LookVector, cf.UpVector, s.Z, s.Y
	elseif face == Enum.NormalId.Right then
		return cf.LookVector, cf.UpVector, s.Z, s.Y
	elseif face == Enum.NormalId.Top then
		-- per Circuit.luau grid(): a Top-face canvas's top edge points along the part's -X
		return cf.LookVector, -cf.RightVector, s.Z, s.X
	end
	return -cf.LookVector, cf.RightVector, s.Z, s.X
end

export type WrapOpts = {
	pps: number?, -- PixelsPerStud; default math.clamp(960 / max(w, h), 2, 16)
	hidden: number?, -- studs of the face hidden at the bottom (buried / behind a floor)
	top: number?, -- studs hidden at the top
	invert: boolean?, -- field = secondary, wordmark = primary
	glow: boolean?, -- LED: LightInfluence 0, Brightness 1, part tagged LEDBoard (brighter at night)
	stripes: boolean?, -- accent stripe along the visible band (default true)
	keepPart: boolean?, -- do not repaint the part
	maxDistance: number?, -- SurfaceGui.MaxDistance; default 700
	every: number?, -- lockup spacing in studs (wrap only)
	name: string?, -- SurfaceGui name
	cell: number?, -- step-and-repeat tile height in studs (default 1.6)
	-- step-and-repeat: the face below the band's foot (`hidden`) is a field in this colour instead
	-- of white (still canvas, so it takes the canvases' night look)
	below: Color3?,
	run: WrapRun?, -- wrap only: the face is one slice of a longer wall (see wrapImpl)
	joined: boolean?, -- wrap only: the face continues a wrap of the same brand edge to edge
}

-- A slice of a run of faces joined end to end (a wall's pieces round a curve): `length` studs in
-- all, `from` of them before this face's left edge (in the face's reading direction).
-- joints: the joints whose two faces do not read as one surface (one end proud of the other face,
-- or a corner), each as a stretch of the run in the same frame as `from`, low end first: from
-- where the later face starts to where the earlier one ends, as either face places them (round a
-- corner the faces' frames differ), so a clearance kept in the run frame holds on both faces. A
-- lockup across one showed the proud piece's end cap through its letters and the strokes there
-- twice ("FIZZILO"); see Decor.runLayout.
export type WrapRun = { from: number, length: number, joints: { { number } }? }

export type TeamBandOpts = {
	pps: number?,
	hidden: number?,
	top: number?,
	invert: boolean?,
	glow: boolean?,
	stripes: boolean?,
	keepPart: boolean?,
	maxDistance: number?,
	every: number?,
	name: string?,
	cell: number?,
	text: string?,
	-- stretches along the face (studs from its left edge, along Decor.faceAxes' right) to centre one
	-- name in each, in place of the names spread evenly along the band (to keep them out from behind
	-- something standing in front of the band)
	segments: { { number } }?,
}

-- One SurfaceGui on `face` with a full-size field frame. W x H is the canvas in pixels; the
-- visible band runs from `top` to `bottom` (pixels from the canvas top). A glowing canvas tags
-- its part LEDBoard (DayNight brightens those guis at night) unless `untagged` (legacy boards,
-- whose callers tag them).
--
-- Lighting: a SurfaceGui shows its colours times lerp(Brightness, the light on its face,
-- LightInfluence). By day (Lighting.Brightness 2.8) a high, open face such as a roof fascia gets
-- two to three times the light of a wall at track level, so at influence 0.6 the fascias
-- overexposed and drifted off-brand (lime to yellow, royal blue to sky blue). Brand canvases
-- therefore take a tenth of the light and 0.95 of their own: walls, fascias and back bands come out
-- within about 15% of each other and of the brand colour. Top faces (roof panels under the sun)
-- take no light at all. LED canvases (`glow`) ignore light at brightness 1, the same colour as the
-- walls by day (at 1.5 the timing beam's burgundy read raspberry); DayNight raises the guis of
-- LEDBoard parts by 45% at night, so they glow.
--
-- Night: the floodlights put far more light on a wall than the sun does (fitted to the Studio night
-- shots: roughly 18 times the daytime light on the grid walls, 5 to 10 times on the Turn One
-- walls), and the night look's exposure is 0.6 stops above the day's. At the day settings a
-- floodlit wall came out two to three times its daytime brightness, so the tone curve pushed the
-- indigo to violet and the lime to yellow, while a wall in a dark stretch, at 0.95 of its own
-- light, still glowed: flat and self-lit. Every non-LED canvas carries the BrandCanvas tag, and
-- from dusk to dawn it drops to NIGHT_BRIGHTNESS of its own light with NIGHT_INFLUENCE. In the same
-- fit a dark stretch comes out at about half its daytime brightness and a floodlit one at about
-- its daytime colour (hue within 2 degrees), so the floods shape the walls and LED boards stay the
-- only things that glow; at influence 0.6 the floodlit grid walls would wash out to lavender. The
-- blend follows the server's workspace Daylight attribute (DayNight: 1 by day, 0 at night) in
-- DAYLIGHT_STEPS steps; a canvas built at night starts at the current step. With 30 steps each one
-- moves Brightness by about 2.3% of its day value (at 10, every wall jumped 7% at once, a visible
-- pulse through dusk), and the attribute itself changes at most once a second. Canvases on
-- LEDBoard parts are left to the client DayNight, which sets their Brightness.
--
-- Decor.label canvases (grid numbers, brake, sector and pit boards, podium step numbers, the LAP
-- RECORD frame) follow the same blend. They draw only their glyphs on a part the world lights, so
-- dark glyphs (the podium numbers, the brake boards' black) only gain contrast at night; light
-- glyphs on a side face (gold, red, white sign text) keep LABEL_NIGHT_BRIGHTNESS so that in a
-- dark stretch they stay level with their board (about 40% of its daytime brightness at night)
-- instead of sinking under it. Labels on top faces (the grid numbers under the floods) keep the
-- walls' floor, as the floods hit those hardest.
local LIGHT_INFLUENCE = 0.1
local LIGHT_BRIGHTNESS = 0.95
local GLOW_BRIGHTNESS = 1
local NIGHT_INFLUENCE = 0.05
local NIGHT_BRIGHTNESS = 0.3
local LABEL_NIGHT_BRIGHTNESS = 0.45
local DAYLIGHT_STEPS = 30
local BRAND_TAG = "BrandCanvas"
-- Decor.label canvases carry this tag as well as BrandCanvas (a tag, not a table keyed by the gui:
-- the server keeps no reference to its labels, and Roblox can collect and remake an instance's Lua
-- handle, which would drop it from a weak table).
local LABEL_TAG = "BrandLabel"

-- Brand canvas lighting at daylight step `step` (0 night .. DAYLIGHT_STEPS day).
local function shade(gui: SurfaceGui, step: number)
	local top = gui.Face == Enum.NormalId.Top
	local day = if top then 0 else LIGHT_INFLUENCE
	local night = if not top and CollectionService:HasTag(gui, LABEL_TAG) then LABEL_NIGHT_BRIGHTNESS else NIGHT_BRIGHTNESS
	if step >= DAYLIGHT_STEPS then
		gui.LightInfluence = day
		gui.Brightness = LIGHT_BRIGHTNESS
	else
		local t = math.max(step, 0) / DAYLIGHT_STEPS
		gui.LightInfluence = NIGHT_INFLUENCE + (day - NIGHT_INFLUENCE) * t
		gui.Brightness = night + (LIGHT_BRIGHTNESS - night) * t
	end
end

local function readDaylight(): number
	local d = workspace:GetAttribute("Daylight")
	return if type(d) == "number" then math.floor(math.clamp(d, 0, 1) * DAYLIGHT_STEPS + 0.5) else DAYLIGHT_STEPS
end

-- The current daylight step. The first brand canvas hooks the Daylight attribute; each change of
-- step reshades every tagged canvas in the world. The server publishes Daylight about once a
-- second and through dusk it can fall 0.04-0.07 between updates, so a change of more than one step
-- walks the steps in between over that second (STEP_WALK) instead of jumping two or three at once.
local STEP_WALK = 1
local daylightStep: number? = nil
local daylightTarget = DAYLIGHT_STEPS
local walking = false
local function reshade(s: number)
	for _, g in CollectionService:GetTagged(BRAND_TAG) do
		local p = g.Parent
		if g:IsA("SurfaceGui") and not (p and CollectionService:HasTag(p, "LEDBoard")) then
			shade(g, s)
		end
	end
end
local function currentDaylight(): number
	local step = daylightStep
	if step then
		return step
	end
	local first = readDaylight()
	daylightStep = first
	daylightTarget = first
	workspace:GetAttributeChangedSignal("Daylight"):Connect(function()
		daylightTarget = readDaylight()
		if walking or daylightTarget == daylightStep then
			return
		end
		walking = true
		task.spawn(function()
			while true do
				local at = daylightStep or daylightTarget
				local left = daylightTarget - at
				if left == 0 then
					break
				end
				local s = at + (if left > 0 then 1 else -1)
				daylightStep = s
				reshade(s)
				if math.abs(left) > 1 then
					task.wait(STEP_WALK / math.abs(left))
				end
			end
			walking = false
		end)
	end)
	return first
end

type Canvas = { gui: SurfaceGui, pen: Pen, pps: number, W: number, H: number, top: number, bottom: number }

local function canvas(part: BasePart, face: Enum.NormalId, o: WrapOpts, name: string, field: Color3?, untagged: boolean?): Canvas
	local _, _, w, h = Decor.faceAxes(part, face)
	local pps = o.pps or math.clamp(960 / math.max(w, h, 1e-3), 2, 16)
	local gui = Instance.new("SurfaceGui")
	gui.Name = o.name or name
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pps
	if o.glow then
		gui.LightInfluence = 0
		gui.Brightness = GLOW_BRIGHTNESS
	else
		shade(gui, currentDaylight())
		CollectionService:AddTag(gui, BRAND_TAG)
	end
	gui.MaxDistance = o.maxDistance or 700
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.ClipsDescendants = true
	if o.glow and not untagged and not CollectionService:HasTag(part, "LEDBoard") then
		CollectionService:AddTag(part, "LEDBoard")
	end
	local W, H = w * pps, h * pps
	local root = Instance.new("Frame")
	root.Name = "Field"
	root.BorderSizePixel = 0
	root.Size = UDim2.fromScale(1, 1)
	if field then
		root.BackgroundColor3 = field
	else
		root.BackgroundTransparency = 1
	end
	root.Parent = gui
	local top = math.clamp((o.top or 0) * pps, 0, H)
	local bottom = math.clamp(H - (o.hidden or 0) * pps, top, H)
	return { gui = gui, pen = penOf(root, W, H, true), pps = pps, W = W, H = H, top = top, bottom = bottom }
end

local function repaint(part: BasePart, color: Color3, o: WrapOpts)
	if not o.keepPart then
		part.Color = color
		part.Material = Enum.Material.SmoothPlastic
	end
end

-- A brand field's colour on the part under a canvas (a wall's top, a band's ends): the sun lights
-- a part's colour in full, while the canvases take a tenth of the light at 0.95 of their own (see
-- `canvas`), so at the brand colour a sunlit top read brighter and more saturated than the branded
-- faces below it (the pit wall's top a vivid violet-blue over its indigo faces). A quarter darker
-- matches the shaded canvas. Only where a canvas covers the face: a bare face at this shade read
-- about a third darker than the canvas field beside it (Decor.paint keeps the full colour).
local PART_SHADE = 0.25
local function partColor(c: Color3): Color3
	return c:Lerp(Color3.new(0, 0, 0), PART_SHADE)
end

-- Accent stripe along the top of the visible band: 7% of it, at least 2 pixels. Returns the y
-- the content below it starts at.
local function topStripe(c: Canvas, color: Color3, o: WrapOpts, frac: number?): number
	local band = c.bottom - c.top
	if o.stripes == false or band < 6 then
		return c.top
	end
	local sh = math.max(2, math.floor((frac or 0.07) * band + 0.5))
	rect(c.pen, 0, c.top, c.W, c.top + sh, color).Name = "Stripe"
	return c.top + sh
end

-- Colour and material only, no GUI. The full brand colour: no canvas covers the part, so the
-- quarter shade of `partColor` would only darken it against its canvas-covered neighbours.
function Decor.paint(part: BasePart, id: string, invert: boolean?)
	local b = Decor.brand(id)
	part.Color = if invert then b.secondary else b.primary
	part.Material = Enum.Material.SmoothPlastic
end

-- Brand field and accent stripe only, no lockup: a wall piece too short for one between wrapped
-- pieces (Circuit's WRAP_MIN). The same canvas, field and stripe as Decor.wrap at the same `pps`,
-- `top` and `hidden`, so the piece matches its neighbours by day and at night (the canvases blend
-- to their night look; a bare part under the floods came out brighter and bluer than the wraps).
function Decor.field(part: BasePart, face: Enum.NormalId, id: string, opts: WrapOpts?): SurfaceGui
	local o: WrapOpts = opts or {}
	local b = Decor.brand(id)
	local k = inkOf(b, o.invert)
	repaint(part, partColor(k.field), o)
	local c = canvas(part, face, o, "Wrap", k.field)
	if c.bottom - c.top >= 2 then
		topStripe(c, b.accent, o)
	end
	c.gui.Parent = part
	return c.gui
end

-- ─────────────────────────────── painters ───────────────────────────────

-- Least clear wall either side of a joint stretch (studs): the proud piece's lit end cap stays a
-- seam in the field instead of a line through a letter.
local JOINT_CLEAR = 0.3
-- Least gap between two lockups once one has moved off a joint, as a share of the even layout's
local RUN_SEP = 0.25

-- A place a lockup may take on a run: the clear stretch, its left edge there, how far it moved
type RunPlace = { seg: number, x: number, moved: number }

-- Lockup left edges along a run `L` long for lockups `lw` wide (any one unit; wrapImpl passes
-- pixels). Even pitch first: n = L // every lockups centred at (i - 0.5) x L / n, or one centred
-- when none repeats but it fits in 86 % of the run. A lockup that would come within `gap` of a
-- joint stretch (`joints`, see WrapRun) is nudged along the run to the nearer side of that joint,
-- by the least that clears it and by at most half the pitch (the farther side when the nearer is
-- out of reach). A neighbour gives way only as far as it must to keep RUN_SEP of the even gap
-- between them, and where the stretch between two joints has no room for one more, the nudged
-- lockup is left out (the other side tried first): a lockup never straddles a joint, and two
-- never overlap. (The first version snapped each crossing lockup to the nearest clear spot without
-- looking at the others, and the Chicane wall's 13 collapsed onto 5 spots, three deep, with 50
-- studs bare between them.)
function Decor.runLayout(L: number, lw: number, every: number, joints: { { number } }?, gap: number): { number }
	local n = math.floor(L / every)
	local nominal: { number } = {}
	if n >= 1 then
		for i = 1, n do
			table.insert(nominal, (i - 0.5) * L / n - lw / 2)
		end
	elseif lw <= 0.86 * L then
		table.insert(nominal, (L - lw) / 2)
	end
	if not joints or #joints == 0 or #nominal == 0 then
		return nominal
	end
	-- the stretches a whole lockup may cover: the run less every joint stretch and its margin
	local cuts: { { number } } = {}
	for _, j in joints do
		table.insert(cuts, { math.min(j[1], j[2]) - gap, math.max(j[1], j[2]) + gap })
	end
	table.sort(cuts, function(a, b)
		return a[1] < b[1]
	end)
	local segs: { { number } } = {}
	local lo = 0
	for _, cut in cuts do
		if cut[1] - lo >= lw then
			table.insert(segs, { lo, cut[1] })
		end
		lo = math.max(lo, cut[2])
	end
	if L - lo >= lw then
		table.insert(segs, { lo, L })
	end
	local pitch = if n >= 1 then L / n else L
	local reach = pitch / 2
	local step = lw + RUN_SEP * math.max(0, pitch - lw) -- least step between two left edges
	-- each lockup's places, nearest first: where it is when that is clear, else the nearer then the
	-- farther side of the joint it would cross, within reach
	local places: { { RunPlace } } = {}
	for i, x in nominal do
		local opts: { RunPlace } = {}
		local left, right = 0, 0
		for k, s in segs do
			if s[1] <= x then
				left = k
			elseif right == 0 then
				right = k
			end
		end
		if left > 0 then
			local to = math.min(x, segs[left][2] - lw)
			table.insert(opts, { seg = left, x = to, moved = x - to })
		end
		if right > 0 then
			table.insert(opts, { seg = right, x = segs[right][1], moved = segs[right][1] - x })
		end
		table.sort(opts, function(a, b)
			return a.moved < b.moved
		end)
		while #opts > 0 and opts[#opts].moved > reach do
			table.remove(opts)
		end
		if opts[1] and opts[1].moved == 0 then
			opts = { opts[1] }
		end
		places[i] = opts
	end
	local pick: { number } = table.create(#nominal, 1) -- option in use (past the last: left out)
	for _ = 1, 3 * #nominal + 1 do
		-- the lockups kept, in order along the run (a lockup's stretch never comes before the last one's)
		local kept: { number } = {}
		local lastSeg = 0
		for i = 1, #nominal do
			while places[i][pick[i]] and places[i][pick[i]].seg < lastSeg do
				pick[i] += 1
			end
			local p = places[i][pick[i]]
			if p then
				table.insert(kept, i)
				lastSeg = p.seg
			end
		end
		-- make room: push right, then back left, as little as keeps `step` between them
		local xs: { number } = {}
		for k, i in kept do
			local p = places[i][pick[i]]
			xs[k] = if k > 1 then math.max(p.x, xs[k - 1] + step) else p.x
		end
		for k = #kept, 1, -1 do
			local p = places[kept[k]][pick[kept[k]]]
			local top = segs[p.seg][2] - lw
			xs[k] = math.min(xs[k], top, if k < #kept then xs[k + 1] - step else math.huge)
		end
		-- the first lockup squeezed out of its stretch, if any
		local bad = 0
		for k, i in kept do
			if xs[k] < segs[places[i][pick[i]].seg][1] - 1e-9 then
				bad = k
				break
			end
		end
		if bad == 0 then
			return xs
		end
		-- the nudged lockup nearest it tries its other side, else is left out
		local best, bestD = kept[bad], math.huge
		for k, i in kept do
			if places[i][pick[i]].moved > 0 and math.abs(k - bad) < bestD then
				best, bestD = i, math.abs(k - bad)
			end
		end
		pick[best] += 1
	end
	return {}
end

-- Offline checks only (tools/test_wrap.luau): when set, every run wrap appends its layout here.
export type RunRecord = { part: BasePart, face: Enum.NormalId, run: WrapRun, lw: number, every: number, at: { number } }
Decor.runLog = nil :: { RunRecord }?

-- Wall wrap: brand field, accent stripe on top, simple lockups 0.6 x band tall repeated along the
-- face (spacing lockupW + clear, clear = max(1.5 band, 0.5 lockupW)). On low bands (walls, tyre
-- belts) the lockup grows to MIN_WORD px while it fits in WRAP_FILL of the band under the stripe,
-- so the wordmark stays readable. Where no repeat fits, one centred lockup when it fits in 86% of
-- the width, else a lone mark.
--
-- `joined` (hoardings, barrier walls: faces that continue the same brand's wrap edge to edge): the
-- lone lockup must leave 0.8 of `clear` between its ends and the face's, so that with its
-- neighbours' half-clear margins the gap across the joint stays near the repeat's own. A full
-- lockup crowding a short board bunched with its neighbours at every joint round the esses'
-- curve (1.1 studs either side against 4.75 between lockups on the long boards). Where it would
-- not, the wordmark alone, then the mark alone.
--
-- `run` (walls in front of a grandstand): the face is one slice of a longer run. The lockups are
-- laid out along the whole run by the same rule (n = run / spacing, centred at (i - 0.5) x run / n,
-- so only whole lockups and half a gap or more at the run's ends) and each slice draws those that
-- fall on it, cut at its edges by the canvas. The pieces of a wall round a curve (7.8 studs at
-- the chicane, too short for a lockup of their own) then carry the brand at one cadence. Joints
-- whose faces do not read as one surface (`run.joints`) are kept clear (Decor.runLayout).
local function wrapImpl(part: BasePart, face: Enum.NormalId, id: string, o: WrapOpts, full: boolean): SurfaceGui
	local b = Decor.brand(id)
	local k = inkOf(b, o.invert)
	repaint(part, partColor(k.field), o)
	local c = canvas(part, face, o, "Wrap", k.field)
	local band = c.bottom - c.top
	if band >= 2 then
		local y0 = topStripe(c, b.accent, o)
		local lh = math.max(math.floor(0.6 * band + 0.5), math.min(MIN_WORD, math.floor(WRAP_FILL * (c.bottom - y0))))
		lh = math.max(1, math.min(lh, maxLockupH(c.pen, b)))
		local ly = (y0 + c.bottom) / 2 - lh / 2
		local tag = tagShown(c.pen, b, lh)
		local lw = lockupAspectOf(b, false, tag) * lh
		local clear = math.max(1.5 * band, 0.5 * lw)
		local every = if o.every then o.every * c.pps else lw + clear
		local run = o.run
		if run then
			-- every piece of the run works out the same layout and draws the lockups that fall on it
			local pps = c.pps
			local joints: { { number } }? = nil
			if run.joints then
				local js: { { number } } = {}
				for _, j in run.joints do
					table.insert(js, { j[1] * pps, j[2] * pps })
				end
				joints = js
			end
			local at = Decor.runLayout(run.length * pps, lw, every, joints, JOINT_CLEAR * pps)
			local log = Decor.runLog
			if log then
				local studs: { number } = {}
				for _, x in at do
					table.insert(studs, x / pps)
				end
				table.insert(log, { part = part, face = face, run = run, lw = lw / pps, every = every / pps, at = studs })
			end
			local from = run.from * pps
			for _, x in at do
				x -= from
				if x < c.W and x + lw > 0 then
					lockup(c.pen, b, x, ly, lh, not full, o.invert, false, tag)
				end
			end
		else
			local n = math.floor(c.W / every)
			local ww = (b.aspect + (if tag and b.tag then TAG_GAP + tagAspect(b) else 0)) * lh
			local loneFits = if o.joined then c.W - lw >= 0.8 * clear else lw <= 0.86 * c.W
			if n >= 1 then
				for i = 1, n do
					lockup(c.pen, b, (i - 0.5) * c.W / n - lw / 2, ly, lh, not full, o.invert, false, tag)
				end
			elseif loneFits then
				lockup(c.pen, b, (c.W - lw) / 2, ly, lh, not full, o.invert, false, tag)
			elseif o.joined and c.W - ww >= 0.8 * clear then
				lockup(c.pen, b, (c.W - ww) / 2, ly, lh, not full, o.invert, false, tag, true)
			elseif c.W >= 2.2 * lh then
				lockup(c.pen, b, c.W / 2 - lh / 2, ly, lh, not full, o.invert, true)
			end
		end
	end
	c.gui.Parent = part
	return c.gui
end

function Decor.wrap(part: BasePart, face: Enum.NormalId, id: string, opts: WrapOpts?): SurfaceGui
	return wrapImpl(part, face, id, opts or {}, false)
end

-- One full lockup centred on a brand field (screen backs).
local function panelImpl(part: BasePart, face: Enum.NormalId, id: string, o: WrapOpts): SurfaceGui
	local b = Decor.brand(id)
	repaint(part, partColor(b.primary), o)
	local c = canvas(part, face, o, "Panel", b.primary)
	local y0 = topStripe(c, b.accent, o)
	local lh, A, tag = fitLockup(c.pen, b, 0.8 * c.W, 0.5 * (c.bottom - y0))
	if lh >= 4 then
		lockup(c.pen, b, (c.W - A * lh) / 2, (y0 + c.bottom) / 2 - lh / 2, lh, false, nil, false, tag)
	end
	c.gui.Parent = part
	return c.gui
end

-- The event title on Solvanta indigo with an orange stripe. Wide faces repeat the one-line lockup
-- (0.62 x band tall); faces narrower than 9 bands stack it (chequer, sun, SOLVANTA over
-- PADDOCK GRAND PRIX).
function Decor.title(part: BasePart, face: Enum.NormalId, opts: WrapOpts?): SurfaceGui
	local o = opts or {}
	repaint(part, partColor(SOL.primary), o)
	local c = canvas(part, face, o, "Title", SOL.primary)
	local band = c.bottom - c.top
	if band >= 4 then
		local y0 = topStripe(c, SOL.accent, o)
		local below = c.bottom - y0
		local hMax = math.min(maxTextH(SOL.font), maxTextH(Decor.FONT))
		if c.W / band < 9 then
			local h1 = math.min(0.34 * band, 0.9 * c.W / EVENT_HEAD_ASPECT, hMax)
			local h2 = math.min(0.46 * band, 0.9 * c.W / EVENT_NAME_ASPECT, hMax)
			local gap = (below - h1 - h2) / 3
			local y1 = y0 + gap
			eventHead(c.pen, (c.W - EVENT_HEAD_ASPECT * h1) / 2, y1, h1, true)
			local y2 = y1 + h1 + gap
			text(c.pen, (c.W - EVENT_NAME_ASPECT * h2) / 2, y2, EVENT_NAME_ASPECT * h2, h2, Decor.EVENT.name, Decor.FONT, WHITE)
		else
			local lh = math.floor(math.min(0.62 * band, 0.94 * c.W / EVENT_ASPECT, hMax) + 0.5)
			local lw = EVENT_ASPECT * lh
			local every = lw + math.max(1.5 * band, 0.5 * lw)
			local n = math.max(1, math.floor(c.W / every))
			for i = 1, n do
				eventLine(c.pen, (i - 0.5) * c.W / n - lw / 2, y0 + (below - lh) / 2, lh, true)
			end
		end
	end
	c.gui.Parent = part
	return c.gui
end

-- Naming-rights banner: full lockup (0.62 of the band), an accent divider, then `text` (stand
-- names, PODIUM, PADDOCK CLUB; 0.55 of the band), as one group centred on the face, no nearer
-- either edge than 3% of the width or a quarter of the band (the text's box ends there too, so a
-- name never runs into the edge). Where the width would shrink the texts under MIN_TEXT the tag
-- goes, then the wordmark (the mark stays). Square faces (narrower than 3 bands) stack mark (0.3
-- of the band), wordmark (0.2), rule and text (capitals at most 0.7 of the wordmark's).
function Decor.banner(part: BasePart, face: Enum.NormalId, id: string, label: string, opts: WrapOpts?): SurfaceGui
	local o = opts or {}
	local b = Decor.brand(id)
	local k = inkOf(b)
	repaint(part, partColor(b.primary), o)
	local c = canvas(part, face, o, "Banner", b.primary)
	local band = c.bottom - c.top
	if band >= 4 then
		local y0 = topStripe(c, b.accent, o)
		local below = c.bottom - y0
		if c.W / band < 3 then
			-- stacked: mark on top, wordmark line, accent rule, text
			local mh = math.min(0.3 * band, 0.5 * c.W)
			local my = y0 + 0.05 * band
			drawMark(c.pen, b.mark, snapTo(c.pen, (c.W - mh) / 2), snapTo(c.pen, my), snapTo(c.pen, mh), k, true)
			local hMax = maxTextH(b.font)
			local wordA = b.aspect + (if b.tag then TAG_GAP + tagAspect(b) else 0)
			local wh = math.min(0.2 * band, 0.86 * c.W / wordA, hMax)
			local tag = tagShown(c.pen, b, wh)
			if not tag then
				wordA = b.aspect
				wh = math.min(0.2 * band, 0.86 * c.W / wordA, hMax)
			end
			local wy = my + mh + 0.03 * band
			local wx = (c.W - wordA * wh) / 2
			text(c.pen, wx, wy, b.aspect * wh, wh, b.name, b.font, k.word, Enum.TextXAlignment.Center)
			local str = b.tag
			if str and tag then
				text(c.pen, wx + (b.aspect + TAG_GAP) * wh, wy + 0.36 * wh, tagAspect(b) * wh, TAG_H * wh, str, b.font, k.tag, Enum.TextXAlignment.Center)
			end
			local ry = wy + wh + 0.035 * band
			rect(c.pen, 0.25 * c.W, ry, 0.75 * c.W, ry + math.max(2, 0.018 * band), b.accent).Name = "Rule"
			-- the label's capitals at most 0.7 of the wordmark's, so the brand reads first on a
			-- naming-rights panel (at 0.13 of the band the wordmark came out about half the height
			-- of TURN ONE GRANDSTAND)
			local ty = ry + 0.04 * band
			local fm = metricsOf(Decor.FONT)
			local cap = if fm then 0.7 * wh * REF_CAP / fm.cap else nil
			text(c.pen, 0.07 * c.W, ty, 0.86 * c.W, math.min(c.bottom - 0.03 * band, ty + 0.3 * band) - ty, label, Decor.FONT, k.word, nil, true, cap)
		else
			local lh0 = math.min(0.62 * band, maxLockupH(c.pen, b))
			local th0 = math.min(0.55 * band, maxTextH(Decor.FONT))
			local labelA = nameWidth(label)
			local margin = math.max(0.03 * c.W, 0.25 * band)
			local function groupW(h: number, t: number, withTag: boolean, markOnly: boolean): number
				return (lockupAspectOf(b, markOnly, withTag) + 0.35 + 0.35) * h + math.max(2, 0.12 * h) + labelA * t
			end
			-- the full lockup with its tag, then without it, then the mark alone (the wordmark
			-- repeats on the wraps beside a banner): the first that keeps the wordmark and the
			-- text at MIN_WORD (or at their unscaled size on a low band) once the group is fitted
			-- to the width
			local tag, markOnly, s = false, true, 1
			for i, cfg in { { true, false }, { false, false }, { false, true } } do
				local t, mo = cfg[1] and b.tag ~= nil, cfg[2]
				if cfg[1] and not t then
					continue
				end
				local sc = math.min(1, (c.W - 2 * margin) / groupW(lh0, th0, t, mo))
				local h = math.floor(lh0 * sc)
				local ok = (mo or h >= math.min(MIN_WORD, math.floor(lh0))) and (not t or TAG_H * h >= MIN_TEXT) and th0 * sc >= math.min(MIN_WORD, th0)
				if ok or i == 3 then
					tag, markOnly, s = t, mo, sc
					break
				end
			end
			local lh, th = math.floor(lh0 * s), th0 * s
			local x = math.max(margin, (c.W - groupW(lh, th, tag, markOnly)) / 2)
			local cy = y0 + below / 2
			lockup(c.pen, b, x, cy - lh / 2, lh, false, nil, markOnly, tag)
			x += (lockupAspectOf(b, markOnly, tag) + 0.35) * lh
			local dw = math.max(2, 0.12 * lh)
			local dh = math.min(0.7 * band, below * 0.86)
			rect(c.pen, x, cy - dh / 2, x + dw, cy + dh / 2, b.accent).Name = "Divider"
			x += dw + 0.35 * lh
			text(c.pen, x, cy - th / 2, math.min(c.W - margin - x, labelA * th * 1.06), th, label, Decor.FONT, k.word, Enum.TextXAlignment.Left)
		end
	end
	c.gui.Parent = part
	return c.gui
end

-- Emblem: the brand's full mark centred on its field under the accent stripe, 0.6 of the band
-- tall and at most 0.8 of the width (the grandstand backs' banner bays, between the stacked
-- banners).
function Decor.emblem(part: BasePart, face: Enum.NormalId, id: string, opts: WrapOpts?): SurfaceGui
	local o = opts or {}
	local b = Decor.brand(id)
	repaint(part, partColor(b.primary), o)
	local c = canvas(part, face, o, "Emblem", b.primary)
	local band = c.bottom - c.top
	if band >= 4 then
		local y0 = topStripe(c, b.accent, o)
		local m = math.floor(math.min(0.6 * band, 0.8 * c.W, c.bottom - y0) + 0.5)
		drawMark(c.pen, b.mark, snapTo(c.pen, (c.W - m) / 2), snapTo(c.pen, (y0 + c.bottom - m) / 2), m, inkOf(b), true)
	end
	c.gui.Parent = part
	return c.gui
end

-- Team colour band: the team name in Decor.FONT at 62% of the band, a 10% stripe along the
-- bottom and a turned square poking in from each end, in the team's second colours.
function Decor.teamBand(part: BasePart, face: Enum.NormalId, team: Teams.Team, opts: TeamBandOpts?): SurfaceGui
	local o: TeamBandOpts = opts or {}
	local wo = o :: any
	local p, tc, sc = teamInk(team)
	repaint(part, p, wo)
	local c = canvas(part, face, wo, "TeamBand", p)
	local band = c.bottom - c.top
	if band >= 4 then
		local y1 = c.bottom
		if o.stripes ~= false then
			local sh = math.max(2, math.floor(0.1 * band + 0.5))
			rect(c.pen, 0, c.bottom - sh, c.W, c.bottom, sc).Name = "Stripe"
			y1 = c.bottom - sh
		end
		local cy = (c.top + y1) / 2
		local d = 0.5 * band
		for _, ex in { 0, c.W } do
			shape(c.pen, ex, cy, d, d, sc, 45).Name = "Diamond"
		end
		local th = math.min(0.62 * band, maxTextH(Decor.FONT))
		local inset = 0.6 * d
		local str = o.text or string.upper(team.name)
		local stretches: { { number } } = {}
		if o.segments then
			for _, sg in o.segments do
				table.insert(stretches, { sg[1] * c.pps, sg[2] * c.pps })
			end
		else
			local n = math.max(1, math.floor(c.W / (24 * band)))
			for i = 1, n do
				table.insert(stretches, { (i - 1) * c.W / n, i * c.W / n })
			end
		end
		-- clear of the end diamonds (a segment too short for the name's height is left bare)
		for _, st in stretches do
			local x0, x1 = math.max(st[1], inset), math.min(st[2], c.W - inset)
			if not o.segments or x1 - x0 >= th then
				text(c.pen, x0, cy - th / 2, x1 - x0, th, str, Decor.FONT, tc)
			end
		end
	end
	c.gui.Parent = part
	return c.gui
end

-- Colour blocks between world points: each span's a and b are projected onto the face's right
-- axis (from its left edge). The rest of the face stays clear and the part is not repainted.
export type Span = { a: Vector3, b: Vector3, color: Color3, text: string?, textColor: Color3? }
function Decor.spans(part: BasePart, face: Enum.NormalId, spans: { Span }, opts: WrapOpts?): SurfaceGui
	local o = opts or {}
	local right, _, w = Decor.faceAxes(part, face)
	local c = canvas(part, face, o, "Spans", nil)
	local left = part.Position - right * (w / 2)
	for _, s in spans do
		local xa = (s.a - left):Dot(right) * c.pps
		local xb = (s.b - left):Dot(right) * c.pps
		local x0, x1 = math.clamp(math.min(xa, xb), 0, c.W), math.clamp(math.max(xa, xb), 0, c.W)
		if x1 - x0 >= 1 then
			rect(c.pen, x0, c.top, x1, c.bottom, s.color).Name = "Span"
			local str = s.text
			if str then
				local band = c.bottom - c.top
				local tcol = s.textColor or (if contrast(WHITE, s.color) >= contrast(CHEQUER_BLACK, s.color) then WHITE else CHEQUER_BLACK)
				text(c.pen, x0, c.top + 0.2 * band, x1 - x0, 0.6 * band, str, Decor.FONT, tcol)
			end
		end
	end
	c.gui.Parent = part
	return c.gui
end

-- Step-and-repeat backdrop: white field and a brick-offset grid of equal rounded tiles (cell studs
-- tall, as wide as the widest lockup plus padding), whole tiles only: the rows take m tiles and
-- m - 1 in turn, each row centred, so the short rows sit half a tile in at both ends and no tile is
-- cut at the edge (cut tiles showed LTRIX and ZE), and the long rows keep a gap clear of the
-- edges. A tile may give up to 5% of its width, out of its padding, to fit one more in a row. The brands run in reading order, so every one of them
-- shows and no two neighbours match. Every tile holds its brand's simple lockup at 70% of the
-- tile height, centred. A tile whose field barely stands off the white (lime, sunflower) gets an
-- outline in the brand's darkest colour, inside the gap between tiles. With `below` the face under
-- the tiles' band (`hidden`) is a field in that colour: canvas like the white, so at night it dims
-- with the canvases rather than taking the world's lights as a bare part does.
function Decor.stepRepeat(part: BasePart, face: Enum.NormalId, ids: { string }, opts: WrapOpts?): SurfaceGui
	local o = opts or {}
	repaint(part, WHITE, o)
	local c = canvas(part, face, o, "StepRepeat", WHITE)
	local below = o.below
	if below and c.bottom < c.H then
		-- to a pixel past the foot of the face (the gui clips it), so no white shows under it
		rect(c.pen, 0, c.bottom, c.W, c.H + 1, below).Name = "Below"
	end
	local band = c.bottom - c.top
	local th = math.floor((o.cell or 1.6) * c.pps + 0.5)
	local gap = math.max(2, math.floor(0.16 * th + 0.5))
	local rows = math.floor((band + gap) / (th + gap))
	if #ids > 0 and rows >= 1 and th >= 4 then
		local lh = math.floor(0.7 * th + 0.5)
		local pad = math.floor(0.3 * th + 0.5)
		local edge = math.max(1, math.floor(gap / 2))
		local tags: { boolean } = {}
		local edges: { Color3? } = {}
		local widest = 0
		for i, id in ids do
			local b = Decor.brand(id)
			tags[i] = tagShown(c.pen, b, lh)
			widest = math.max(widest, lockupAspectOf(b, false, tags[i]) * lh)
			if contrast(b.primary, WHITE) < 2.2 then
				edges[i] = if contrast(b.secondary, WHITE) >= contrast(b.accent, WHITE) then b.secondary else b.accent
			end
		end
		local tw = math.floor(widest + 2 * pad + 0.5)
		-- m tiles and a gap's margin at both ends (an outline is drawn outside its tile)
		local m = math.max(1, math.floor((c.W - gap) / (0.95 * (tw + gap))))
		tw = math.max(math.ceil(widest + 2), math.min(tw, math.floor((c.W - gap) / m - gap)))
		local step = tw + gap
		local y = c.top + (band - rows * th - (rows - 1) * gap) / 2
		local count = 0
		for r = 0, rows - 1 do
			local inRow = if m > 1 and r % 2 == 1 then m - 1 else m
			local x = math.floor((c.W - (inRow * step - gap)) / 2 + 0.5)
			for _ = 1, inRow do
				local idx = count % #ids + 1
				count += 1
				local b = Decor.brand(ids[idx])
				local tile = rect(c.pen, x, y, x + tw, y + th, b.primary, 0.18)
				tile.Name = "Tile"
				local edgeColor = edges[idx]
				if edgeColor then
					-- drawn outside the tile's border, half the gap wide
					local stroke = Instance.new("UIStroke")
					stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					stroke.Color = edgeColor
					stroke.Thickness = edge
					stroke.Parent = tile
				end
				local lw = lockupAspectOf(b, false, tags[idx]) * lh
				lockup(penOf(tile, tw, th, true), b, (tw - lw) / 2, (th - lh) / 2, lh, true, nil, false, tags[idx])
				x += step
			end
			y += th + gap
		end
	end
	c.gui.Parent = part
	return c.gui
end

-- ─────────────────────────────── screen content ───────────────────────────────

-- The giant screen's event page: title bar with a LIVE tile (20%), the brand panel with its full
-- lockup (58%), then the six teams as colour chips (22%).
local function screenEvent(pen: Pen, W: number, H: number, id: string)
	local b = Decor.brand(id)
	local m = math.max(2, math.floor(0.025 * H + 0.5))
	-- title bar
	local by0, by1 = m, math.floor(0.2 * H + 0.5)
	local bh = by1 - by0
	rect(pen, m, by0, W - m, by1, SOL.primary).Name = "TitleBar"
	rect(pen, m, by1 - math.max(2, math.floor(0.08 * bh + 0.5)), W - m, by1, SOL.accent).Name = "Stripe"
	local lt = math.floor(0.56 * bh + 0.5)
	local lw = math.floor(2.5 * lt + 0.5)
	local lx1 = W - m - math.floor(0.25 * bh + 0.5)
	local lx0 = lx1 - lw
	local ly0 = by0 + math.floor((bh - lt) / 2 + 0.5) - 1
	local live = rect(pen, lx0, ly0, lx1, ly0 + lt, LIVE_RED, 0.25)
	live.Name = "Live"
	local lp = penOf(live, lw, lt, true)
	shape(lp, 0.42 * lt, lt / 2, 0.32 * lt, 0.32 * lt, WHITE, nil, 0.5)
	text(lp, 0.72 * lt, 0.18 * lt, lw - 0.92 * lt, 0.64 * lt, "LIVE", Decor.FONT, WHITE)
	-- the event line centred between the bar's left end and the LIVE pill, a quarter of the bar
	-- clear of each, with 6% to spare for the drawn widths' last few pixels
	local avail = lx0 - m - 2 * math.floor(0.25 * bh + 0.5)
	local eh = math.min(0.62 * bh, 0.94 * avail / EVENT_ASPECT, maxTextH(Decor.FONT))
	eventLine(pen, m + math.floor(0.25 * bh + 0.5) + (avail - EVENT_ASPECT * eh) / 2, by0 + (bh - eh) / 2 - 0.04 * bh, eh, true)
	-- brand panel
	local py0, py1 = by1 + m, math.floor(0.78 * H + 0.5)
	local ph = py1 - py0
	rect(pen, m, py0, W - m, py1, b.primary).Name = "BrandPanel"
	rect(pen, m, py0, W - m, py0 + math.max(2, math.floor(0.05 * ph + 0.5)), b.accent).Name = "Stripe"
	local fh, A, tag = fitLockup(pen, b, 0.88 * (W - 2 * m), 0.55 * ph)
	lockup(pen, b, (W - A * fh) / 2, py0 + (ph - fh) / 2 + 0.025 * ph, fh, false, nil, false, tag)
	-- team chips: every name at the one size that fits the widest (ORANGE), so the row reads even
	local cy0, cy1 = py1 + m, H - m
	local ch = cy1 - cy0
	local n = #Teams.List
	local cw = (W - 2 * m - (n - 1) * m) / n
	local chipSize = MAX_TEXT_SIZE
	local fm = metricsOf(Decor.FONT)
	if fm then
		for _, team in Teams.List do
			chipSize = math.min(chipSize, lineSize(math.floor(0.8 * cw + 0.5), 0.6 * ch, string.upper(team.name), Decor.FONT, fm))
		end
	end
	for i, team in Teams.List do
		local p, tc = teamInk(team)
		local x0 = m + (i - 1) * (cw + m)
		local chip = rect(pen, x0, cy0, x0 + cw, cy1, p, 0.18)
		chip.Name = "Chip"
		local cp = penOf(chip, cw, ch, true)
		text(cp, 0.1 * cw, 0.2 * ch, 0.8 * cw, 0.6 * ch, string.upper(team.name), Decor.FONT, tc, nil, nil, chipSize)
	end
end

-- ─────────────────────────────── props: geometry is the contract (spec 5.4) ───────────────────────────────

-- Trackside hoarding from p1 to p2 (ground at p1.Y), in equal abutting pieces of at most maxPiece
-- studs, each sunk `sink` into the ground; the Front face faces `facing`.
export type HoardingOpts = { facing: Vector3, thick: number?, sink: number?, maxPiece: number?, both: boolean?, name: string? }
function Decor.hoarding(parent: Instance, p1: Vector3, p2: Vector3, height: number, id: string, opts: HoardingOpts): { Part }
	local b = Decor.brand(id)
	local thick, sink, maxPiece = opts.thick or 0.4, opts.sink or 0.1, opts.maxPiece or 60
	local y0 = p1.Y
	local a, c2 = Vector3.new(p1.X, 0, p1.Z), Vector3.new(p2.X, 0, p2.Z)
	local len = (c2 - a).Magnitude
	local out: { Part } = {}
	if len < 0.5 then
		return out
	end
	local dir = (c2 - a) / len
	local fh = Vector3.new(opts.facing.X, 0, opts.facing.Z)
	local f = (fh - dir * fh:Dot(dir)).Unit
	local n = math.max(1, math.ceil(len / maxPiece))
	local w = len / n
	for k = 0, n - 1 do
		local c = a + dir * ((k + 0.5) * w) + Vector3.new(0, y0 + (height - sink) / 2, 0)
		local piece = Geometry.part(parent, Vector3.new(w, height + sink, thick), CFrame.lookAt(c, c + f), {
			Color = b.primary,
			Material = Enum.Material.SmoothPlastic,
			Name = opts.name or "Hoarding",
		})
		-- boards run on from board to board, so a short one keeps the repeat's clear space (`joined`)
		Decor.wrap(piece, Enum.NormalId.Front, id, { hidden = sink, pps = 12, joined = true })
		if opts.both then
			Decor.wrap(piece, Enum.NormalId.Back, id, { hidden = sink, pps = 12, joined = true })
		end
		table.insert(out, piece)
	end
	return out
end

-- Giant video screen on two legs; `cf` is the ground point, -Z the way it faces. Returns the
-- screen panel and its SurfaceGui.
export type ScreenOpts = { clearance: number?, brand: string?, content: string?, name: string? }
function Decor.screen(parent: Instance, cf: CFrame, w: number, h: number, opts: ScreenOpts?): (Part, SurfaceGui)
	local o = opts or {}
	local c = o.clearance or 10
	local steel = { Color = Color3.fromRGB(70, 74, 80), Material = Enum.Material.Metal, Name = "ScreenLeg" }
	for _, sx in { -1, 1 } do
		Geometry.part(parent, Vector3.new(3.2, 1.0, 3.2), cf * CFrame.new(sx * w / 4, 0, 0.6), { Color = Color3.fromRGB(120, 120, 118), Material = Enum.Material.Concrete, Name = "ScreenFoot" })
		Geometry.part(parent, Vector3.new(1.4, c + 1.4, 1.2), cf * CFrame.new(sx * w / 4, (c + 1.4) / 2 - 0.4, 0.6), steel)
	end
	local frame = Geometry.part(parent, Vector3.new(w + 2, h + 2, 2), cf * CFrame.new(0, c + (h + 2) / 2, 0.6), { Color = INK, Material = Enum.Material.SmoothPlastic, Name = "ScreenFrame" })
	local screen = Geometry.part(parent, Vector3.new(w, h, 0.3), cf * CFrame.new(0, c + 1 + h / 2, -0.5), { Color = SCREEN_BLACK, Material = Enum.Material.SmoothPlastic, Name = o.name or "BigScreen" })
	local sc = canvas(screen, Enum.NormalId.Front, { glow = true, pps = 16, maxDistance = 2000, keepPart = true }, "ScreenGui", SCREEN_BLACK)
	local shown = o.brand or Decor.EVENT.sponsor
	if o.content == "brand" then
		local b = Decor.brand(shown)
		local root = sc.pen.parent :: Frame
		root.BackgroundColor3 = b.primary
		local fh, A, tag = fitLockup(sc.pen, b, 0.86 * sc.W, 0.5 * sc.H)
		lockup(sc.pen, b, (sc.W - A * fh) / 2, (sc.H - fh) / 2, fh, false, nil, false, tag)
	else
		screenEvent(sc.pen, sc.W, sc.H, shown)
	end
	sc.gui.Parent = screen
	local brandId = o.brand
	if brandId then
		-- the back faces away from the stands: under the screen's resolution is plenty
		panelImpl(frame, Enum.NormalId.Back, brandId, { keepPart = true, maxDistance = 1500, pps = 10 })
		local header = Geometry.part(parent, Vector3.new(w + 2.4, 2.6, 2.4), cf * CFrame.new(0, c + h + 2 + 1.2, 0.6), { Color = INK, Material = Enum.Material.SmoothPlastic, Name = "ScreenHeader" })
		-- the header is a lightbox: it glows like the screen
		Decor.wrap(header, Enum.NormalId.Front, brandId, { maxDistance = 1500, glow = true })
		Decor.wrap(header, Enum.NormalId.Back, brandId, { maxDistance = 1500, glow = true })
	end
	return screen, sc.gui
end

-- Flag on a pole: `base` is the pole foot (the pole stands 0.2 into what carries it), the flag
-- (FLAG_H tall, FLAG_W long, smooth so its colour stays true) flies along `dir` with its lower edge
-- `height` above the base and its top 0.3 under the pole top; its hoist edge stands 0.1 into the
-- pole. Team flags are a plain colour; brand flags carry the brand's full mark on both sides.
-- Returns the flag.
local FLAG_W, FLAG_H, FLAG_T, POLE_D = 7, 4.5, 0.1, 0.4
export type FlagOpts = { dir: Vector3?, brand: string?, name: string? }
function Decor.flag(parent: Instance, base: Vector3, height: number, color: Color3, opts: FlagOpts?): Part
	local o = opts or {}
	local dir = o.dir or Vector3.new(1, 0, 0)
	local poleH = height + FLAG_H + 0.3
	Geometry.cylinder(parent, poleH + 0.2, POLE_D, CFrame.new(base + Vector3.new(0, (poleH - 0.2) / 2, 0)) * CFrame.Angles(0, 0, math.rad(90)), {
		Color = Color3.fromRGB(150, 156, 162),
		Material = Enum.Material.Metal,
		Name = "FlagPole",
	})
	local c = base + Vector3.new(0, height + FLAG_H / 2, 0) + dir * (POLE_D / 2 - 0.1 + FLAG_W / 2)
	local b = if o.brand then Decor.brand(o.brand) else nil
	local flag = Geometry.part(parent, Vector3.new(FLAG_T, FLAG_H, FLAG_W), CFrame.lookAt(c, c + dir), {
		Color = if b then b.primary else color,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = o.name or "Flag",
	})
	local brandId = o.brand
	if brandId then
		wrapImpl(flag, Enum.NormalId.Left, brandId, { pps = 20, keepPart = true }, true)
		wrapImpl(flag, Enum.NormalId.Right, brandId, { pps = 20, keepPart = true }, true)
	end
	return flag
end

-- TV camera tower: truss, diamond-plate deck, camera on a post, optional brand plate and operator.
-- `cf` is the ground point, -Z the way the camera points. Returns the camera body.
export type TowerOpts = { brand: string?, crew: boolean?, rng: Random?, suit: Color3? }
function Decor.cameraTower(parent: Instance, cf: CFrame, height: number, opts: TowerOpts?): Part
	local o = opts or {}
	local H = 2 * math.max(2, math.floor((height + 0.4) / 2 + 0.5))
	local top = H - 0.4
	local truss = Instance.new("TrussPart")
	truss.Size = Vector3.new(2, H, 2)
	truss.CFrame = cf * CFrame.new(0, H / 2 - 0.4, 0)
	truss.Anchored = true
	truss.Color = Color3.fromRGB(70, 74, 80)
	truss.Material = Enum.Material.Metal
	truss.Name = "CameraTruss"
	truss.Parent = parent
	Geometry.part(parent, Vector3.new(4.4, 0.4, 4.4), cf * CFrame.new(0, top + 0.1, 0), { Color = Color3.fromRGB(150, 156, 162), Material = Enum.Material.DiamondPlate, Name = "CameraDeck" })
	local dt = top + 0.3
	Geometry.part(parent, Vector3.new(0.3, 1.3, 0.3), cf * CFrame.new(0, dt + 0.55, -0.6), { Color = Color3.fromRGB(46, 48, 54), Material = Enum.Material.Metal, CanCollide = false, Name = "CameraPost" })
	local body = Geometry.part(parent, Vector3.new(1.0, 1.0, 1.8), cf * CFrame.new(0, dt + 1.6, -0.6), { Color = Color3.fromRGB(30, 32, 36), Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "CameraBody" })
	Geometry.cylinder(parent, 0.9, 0.7, cf * CFrame.new(0, dt + 1.6, -1.85) * CFrame.Angles(0, math.rad(90), 0), { Color = Color3.fromRGB(20, 20, 22), Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "CameraLens" })
	local brandId = o.brand
	if brandId then
		-- wide enough for the full lockup (mark and wordmark) at 30 pixels per stud; 0.3 up into
		-- the deck's front edge and 0.3 past its sides
		local plate = Geometry.part(parent, Vector3.new(5, 1.2, 0.3), cf * CFrame.new(0, top - 0.4, -2.25), { Color = Decor.brand(brandId).primary, Material = Enum.Material.SmoothPlastic, Name = "CameraPlate" })
		Decor.wrap(plate, Enum.NormalId.Front, brandId, { pps = 30 })
	end
	if o.crew then
		Decor.person(parent, cf * CFrame.new(0, dt - 0.05, 1.1), o.suit or Color3.fromRGB(40, 44, 52), o.rng or Random.new(7))
	end
	return body
end

-- ─────────────────────────────── legacy ───────────────────────────────

local SHIRTS = {
	Color3.fromRGB(232, 232, 232),
	Color3.fromRGB(34, 34, 38),
	Color3.fromRGB(200, 44, 44),
	Color3.fromRGB(44, 96, 200),
	Color3.fromRGB(240, 196, 44),
	Color3.fromRGB(60, 156, 84),
}
local SKIN = {
	Color3.fromRGB(255, 220, 190),
	Color3.fromRGB(234, 184, 146),
	Color3.fromRGB(198, 134, 96),
	Color3.fromRGB(141, 85, 54),
	Color3.fromRGB(92, 58, 40),
}

-- Text on one face of a part, scaled by Roblox to its box. `repeats` tiles the text horizontally;
-- `glow` makes it ignore lighting (LED screens). `bg` paints a background frame (needed when
-- glowing). Unlit labels follow day and night like the brand canvases.
function Decor.label(
	part: BasePart,
	face: Enum.NormalId,
	text: string,
	color: Color3,
	opts: { pps: number?, repeats: number?, glow: boolean?, bg: Color3?, font: Font?, name: string? }?
): SurfaceGui
	local o = opts or {}
	local gui = Instance.new("SurfaceGui")
	gui.Name = o.name or "Label"
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = o.pps or 20
	if o.glow then
		gui.LightInfluence = 0
		gui.Brightness = 1.6
	else
		-- a brand canvas's lighting, with the labels' own night floor (see `canvas`)
		CollectionService:AddTag(gui, LABEL_TAG)
		shade(gui, currentDaylight())
		CollectionService:AddTag(gui, BRAND_TAG)
	end
	local holder: GuiObject
	if o.bg then
		local f = Instance.new("Frame")
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundColor3 = o.bg
		f.BorderSizePixel = 0
		f.Parent = gui
		holder = f
	else
		local f = Instance.new("Frame")
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundTransparency = 1
		f.Parent = gui
		holder = f
	end
	local n = o.repeats or 1
	if n > 1 then
		local list = Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Horizontal
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Center
		list.Parent = holder
	end
	for _ = 1, n do
		local t = Instance.new("TextLabel")
		t.Name = "Text"
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(1 / n, 0.84)
		t.Position = UDim2.fromScale(0, 0.08)
		t.FontFace = o.font or Decor.FONT
		t.Text = text
		-- any font, any string, and callers rewrite the text later (the vault counter): Roblox
		-- scales it. TextWrapped first, since setting it false after TextScaled clears TextScaled.
		t.TextWrapped = true
		t.TextScaled = true
		t.TextColor3 = color
		t.Parent = holder
	end
	gui.Parent = part
	return gui
end

-- Brand field with the simple lockup at 70% of the height (fitted to the width), centred.
local function boardGui(body: BasePart, face: Enum.NormalId, b: Brand, led: boolean)
	local c = canvas(body, face, { pps = 16, glow = led, keepPart = true }, "Label", b.primary, true)
	local lh, A, tag = fitLockup(c.pen, b, 0.9 * c.W, 0.7 * c.H)
	lockup(c.pen, b, (c.W - A * lh) / 2, (c.H - lh) / 2, lh, true, nil, false, tag)
	c.gui.Parent = body
end

-- A free-standing sponsor board centred at `cf` (Front face = -Z of cf shows the logo).
function Decor.board(parent: Instance, cf: CFrame, w: number, h: number, sp: Sponsor, led: boolean, both: boolean?): Part
	local body = Geometry.part(parent, Vector3.new(w, h, 0.3), cf, {
		Color = sp[2], -- the sponsor colour still reads when the GUI is culled at distance
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = if led then "LEDBoard" else "Board",
	})
	local id = sp[4]
	local b = if type(id) == "string" then Decor.BRANDS[id] else nil
	if b then
		boardGui(body, Enum.NormalId.Front, b, led)
		if both then
			boardGui(body, Enum.NormalId.Back, b, led)
		end
	else
		local opts = { pps = 16, glow = led, bg = if led then sp[2] else nil }
		Decor.label(body, Enum.NormalId.Front, sp[1], sp[3], opts)
		if both then
			Decor.label(body, Enum.NormalId.Back, sp[1], sp[3], opts)
		end
	end
	return body
end

-- Seated spectator; `cf` is on the seat surface, facing -Z.
function Decor.fan(parent: Instance, cf: CFrame, rng: Random, teamColor: Color3)
	local shirt = if rng:NextNumber() < 0.45 then teamColor else SHIRTS[rng:NextInteger(1, #SHIRTS)]
	local skin = SKIN[rng:NextInteger(1, #SKIN)]
	Geometry.part(parent, Vector3.new(1.3, 1.5, 0.8), cf * CFrame.new(0, 0.75, 0), {
		Color = shirt,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Fan",
	})
	Geometry.ball(parent, 1.0, cf * CFrame.new(0, 2.0, 0), {
		Color = skin,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "FanHead",
	})
end

-- Standing person; `cf` is at the feet, facing -Z. `head` defaults to a random skin tone.
function Decor.person(parent: Instance, cf: CFrame, suit: Color3, rng: Random, head: Color3?)
	local legs = suit:Lerp(Color3.new(0, 0, 0), 0.35)
	local props = { Material = Enum.Material.SmoothPlastic, CanCollide = false, CastShadow = false }
	local function p(size: Vector3, off: CFrame, color: Color3, name: string)
		Geometry.part(parent, size, cf * off, { Color = color, Material = props.Material, CanCollide = false, CastShadow = false, Name = name })
	end
	p(Vector3.new(1.2, 2, 0.8), CFrame.new(0, 1, 0), legs, "Legs")
	p(Vector3.new(1.6, 1.8, 0.9), CFrame.new(0, 2.9, 0), suit, "Torso")
	p(Vector3.new(0.5, 1.7, 0.6), CFrame.new(-1.05, 2.95, 0), suit, "Arm")
	p(Vector3.new(0.5, 1.7, 0.6), CFrame.new(1.05, 2.95, 0), suit, "Arm")
	Geometry.ball(parent, 1.1, cf * CFrame.new(0, 4.35, 0), {
		Color = head or SKIN[rng:NextInteger(1, #SKIN)],
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Head",
	})
end

return Decor
