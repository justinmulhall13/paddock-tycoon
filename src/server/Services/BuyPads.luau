--!strict
-- Walk-over buy pads: the classic tycoon button, standing where each upgrade belongs. Every upgrade
-- has a fixed home on the plot (Config/Land.padLayout): track kit beside the lap, running shoes at
-- the shoe cart by the start line, the driver desk, bikes at their stands, every car in the mouth
-- of its own garage bay, the next lot of land at the fence, HQ upgrades inside the building. Of
-- the rest, only what the owner can buy next shows (Progress.nextItems), so they walk round the
-- plot to find it: the pads are the only way to buy an upgrade (the HQ tablet is the vehicle
-- garage). Green disc and price = affordable now, red = not yet. Items sharing a home take turns,
-- cheapest first; should two ever be buyable at once, the pad that is up says "+N MORE HERE" so
-- nothing buyable is hidden.
--
-- Vehicle pads show from the start, so every vehicle can be found: each one not owned has its
-- pad in its spot, with a VEHICLE tag, its name, its top speed and price. One buyable now glows
-- red / green in front of its ghost (Services/Garage); one that can't be bought yet is a flat grey
-- marker with no ghost, and its card (up close) says what it needs first ("REQUIRES FORMULA 3",
-- "UNLOCKS IN SEASON 2"); stepping on it says so in a toast.
--
-- Robux pads (Robux green, with the Robux glyph) stand together in the Robux corner by the
-- Aero-Formula's plinth (Land.robuxHomes), out of the walk in front of the garages: 2X CASH, VIP,
-- FLYING CAR and 2X BOOST, with other offers in place of passes the owner already has. No
-- sparkles or lights: they are on offer, never in the way. Walking onto one opens the Roblox
-- purchase prompt; an id of 0 (passes not created yet) gets a friendly toast instead. Their
-- labels carry the tag "RobuxPadLabel" (client PadFX bobs them, gently).
--
-- A pad keeps its spot until it is bought: spots depend only on the track tier and the HQ stage,
-- never on what else is owned, so nothing shuffles under the player's feet. Buying is
-- edge-triggered from a position poll rather than Touched: it fires when the owner's root moves
-- onto a pad, never because a pad appeared under someone standing still.
--
-- The owner's client gets every unlocked item pad's spot (plot-local) and price as "PadSpots"
-- whenever the set changes, and again on Ready: the pad guide (client Controllers/PadGuide) leads
-- to the next one they can afford, and a pad far off may be streamed out on the client.
local CollectionService = game:GetService("CollectionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local GarageSlots = require(Shared.Config.GarageSlots)
local Land = require(Shared.Config.Land)
local Progress = require(Shared.Config.Progress)
local Shop = require(Shared.Config.Shop)
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local Geometry = require(Shared.Util.Geometry)
local Net = require(Shared.Net.Net)
local Builder = require(script.Parent.Parent.Build.Builder)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local Purchases = require(script.Parent.Purchases)

local BuyPads = {}

local PAD_D = 8 -- dark rim disc (Config/Land PAD_R = PAD_D / 2)
local GLOW_D = 6.6 -- neon disc inside it
local BASE_H = 0.4 -- rim top sits 0.4 above the floor under the pad
local GLOW_PROUD = 0.1 -- neon top 0.1 above the rim (no coplanar faces)
local LOCKED_H = BASE_H -- a locked vehicle's grey marker: the rim alone (tools/check_tracks keeps ground under it)
local LABEL_UP = 4.6 -- label centre above the floor under the pad (fits under the trailer ceiling)
local MAX_BUY_HEIGHT = 14 -- root height above the pad's floor up to which a player can buy
local REACH = 3.4 -- root within this many studs (flat) of the pad centre counts as on it
local POLL = 0.12
local FAIL_NOTIFY_GAP = 1.5
local PROMPT_GAP = 3 -- seconds between Robux prompts from the pads, per player
local MAX_PADS = 40 -- sanity cap per plot
local ITEM_LABEL_RANGE = 90 -- studs a label shows from
-- A locked vehicle's card shows only up close: every car has its pad in its bay from the start, so
-- from further off the cards stood side by side in a wall across the garage row (Studio review,
-- 2026-11-22). The ghost in the bay and its name board say what is there from afar.
local LOCKED_LABEL_RANGE = 22
-- Robux labels draw at a fixed pixel size, so from far off they were cards hanging round the
-- screen edges (behind the side menu, say) for pads across the yard. They show from the spawn
-- and the walk to the HQ, where their pads are, and no further.
local ROBUX_LABEL_RANGE = 80

-- Kit palette (client UI/Kit), repeated here because server code cannot require client modules
local GO = Color3.fromRGB(58, 214, 88)
local STOP = Color3.fromRGB(240, 52, 52)
local RIM = Color3.fromRGB(22, 22, 24)
local OUTLINE = Color3.fromRGB(20, 20, 30)
local INK = Color3.fromRGB(24, 26, 40)
local NOTE_INK = Color3.fromRGB(84, 92, 124) -- the "+N MORE HERE" line on a white card
local GAIN_INK = Color3.fromRGB(22, 150, 62) -- the "+$x PER LAP" line on a white card
-- Card layout (px; 2026-11-22, the owner: "icons are too big"). Text is never under 14 px.
local TEXT_SIZE = 14 -- every line on an item card
local PRICE_SIZE = 16 -- the price on its pill
local LINE_H = 16 -- each line of text
local CARD_PAD = 6 -- text inset, each side
local CARD_TOP = 3
local CARD_BOTTOM = 4
local ROW_GAP = 4 -- above the bottom row, and between the VEHICLE tag and the pill
local PILL_H = 20
local PILL_MIN_W = 52
local CARD_MIN_TEXT = 90 -- a card's text width, from this...
local CARD_MAX_TEXT = 140 -- ...to this; longer names and needs wrap
local ROBUX_TITLE = 18 -- a Robux card's title
local LOCKED = Color3.fromRGB(150, 154, 166) -- a vehicle pad whose requirements aren't met yet
local WHITE = Color3.new(1, 1, 1)
local ROBUX = Color3.fromRGB(0, 176, 111)
local ROBUX_BRIGHT = Color3.fromRGB(40, 230, 150)
local ROBUX_GLYPH = utf8.char(0xE002) -- drawn in BuilderSans
local BUILDER = "rbxasset://fonts/families/BuilderSans.json"
local TITLE_FONT = Font.fromEnum(Enum.Font.FredokaOne)
local BODY_FONT = Font.new(BUILDER, Enum.FontWeight.Bold)

type Offer = { kind: "Pass" | "Product", key: string, title: string, sub: string }

-- Robux pads in order of priority; a pass the owner already has gives way to the next offer.
local OFFERS: { Offer } = {
	{ kind = "Pass", key = "CashX2", title = "2X CASH", sub = "FOREVER" },
	{ kind = "Pass", key = "VIP", title = "VIP", sub = "+20% CASH FOREVER" },
	{ kind = "Pass", key = "FlyingCar", title = "FLYING CAR", sub = "FLY ANYWHERE" },
	{ kind = "Product", key = "Boost15", title = "2X BOOST", sub = "15 MINUTES" },
	-- backups
	{ kind = "Pass", key = "Hypercar", title = "HYPERCAR", sub = "EXCLUSIVE CAR" },
	{ kind = "Product", key = "Income60", title = "CASH PACK", sub = "1 HOUR OF INCOME" },
	{ kind = "Product", key = "Boost60", title = "2X BOOST", sub = "1 HOUR" },
}

type ItemPad = {
	model: Model,
	glow: BasePart,
	pill: Frame,
	itemId: string,
	cost: number,
	at: Land.Spot,
	affordable: boolean?,
	more: number, -- buyable items waiting behind this one on the same home ("+N MORE HERE")
	gain: string, -- "+$x PER LAP" for an upgrade that raises lap cash, "" otherwise
	lock: string?, -- why it can't be bought yet (Progress.available), nil when it can
}
type RobuxPad = { model: Model, offer: Offer, at: Land.Spot }
type State = {
	folder: Folder,
	key: string?, -- "tier:stage" the pads are laid out for
	layout: Land.Layout?,
	pads: { [string]: ItemPad }, -- by item id
	robux: { [number]: RobuxPad }, -- by Robux spot index
	standing: string?, -- "i:<item id>" or "r:<index>": the pad the owner is on (edge trigger)
	queued: boolean,
	spots: { PadSpot }?, -- what the owner's client was last sent ("PadSpots")
	sentKey: string?,
}
-- One unlocked item pad as the owner's client gets it: plot-local centre on the floor, and price.
export type PadSpot = { id: string, x: number, y: number, z: number, price: number }

local states: { [number]: State } = {}
local layouts: { [string]: Land.Layout } = {}
local lastFail: { [Player]: number } = {}
local lastPrompt: { [Player]: number } = {}

-- ─────────────────────────────── layout ───────────────────────────────

-- Builder's structure spots for a tier, as plot-local rects (axis along the track).
local function spotRects(plot: Plots.Plot, tier: number): { [string]: Land.SpotRect }
	local out: { [string]: Land.SpotRect } = {}
	for key, s in Builder.spots(plot, tier) do
		local cf = plot.origin:ToObjectSpace(s.cframe)
		local p, rv = cf.Position, cf.RightVector
		out[key] = { x = p.X, z = p.Z, ax = rv.X, az = rv.Z, hl = s.length / 2, hd = s.depth / 2 }
	end
	return out
end

local function layoutFor(plot: Plots.Plot, tier: number, stage: number): Land.Layout
	local k = ("%d:%d:%d"):format(plot.index, tier, stage)
	local hit = layouts[k]
	if hit then
		return hit
	end
	local l = Land.padLayout({ tier = tier, stage = stage, spots = spotRects(plot, tier) })
	layouts[k] = l
	return l
end

-- ─────────────────────────────── building pads ───────────────────────────────

local function folderOf(plot: Plots.Plot): Folder
	local f = plot.model:FindFirstChild("BuyPads")
	if f and f:IsA("Folder") then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = "BuyPads"
	nf.Parent = plot.model
	return nf
end

local function stateOf(plot: Plots.Plot): State
	local st = states[plot.index]
	if not st then
		st = { folder = folderOf(plot), key = nil, layout = nil, pads = {}, robux = {}, standing = nil, queued = false, spots = nil, sentKey = nil }
		states[plot.index] = st
	end
	return st
end

local function corner(parent: Instance, px: number)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, px)
	c.Parent = parent
end

local function outline(parent: Instance, thickness: number, mode: Enum.ApplyStrokeMode)
	local s = Instance.new("UIStroke")
	s.Color = OUTLINE
	s.Thickness = thickness
	s.ApplyStrokeMode = mode
	s.LineJoinMode = Enum.LineJoinMode.Round
	s.Parent = parent
end

local function text(parent: Instance, name: string, font: Font, size: number, color: Color3): TextLabel
	local t = Instance.new("TextLabel")
	t.Name = name
	t.BackgroundTransparency = 1
	t.FontFace = font
	t.TextSize = size
	t.TextColor3 = color
	t.Parent = parent
	return t
end

-- Disc on the floor: a dark rim with a neon disc sunk into it. Returns the model, the rim and the
-- glow. `origin` is the pad centre on the floor.
local function disc(name: string, origin: CFrame, rimColor: Color3, glowColor: Color3): (Model, BasePart, BasePart)
	local upright = CFrame.Angles(0, 0, math.pi / 2) -- cylinders run along local X
	local m = Instance.new("Model")
	m.Name = name
	local rim = Geometry.cylinder(m, BASE_H, PAD_D, origin * CFrame.new(0, BASE_H / 2, 0) * upright, {
		Color = rimColor,
		Material = Enum.Material.SmoothPlastic,
		Name = "Rim",
	})
	-- neon disc: 0.3 tall, sunk into the rim so only its top (0.1 proud) and a sliver of side show
	local glowH = 0.3
	local glow = Geometry.cylinder(m, glowH, GLOW_D, origin * CFrame.new(0, BASE_H + GLOW_PROUD - glowH / 2, 0) * upright, {
		Color = glowColor,
		Material = Enum.Material.Neon,
		CanCollide = false,
		CanQuery = false,
		Name = "Glow",
	})
	for _, p in { rim, glow } do
		p.Anchored = true
		p.CanTouch = false
		p.TopSurface = Enum.SurfaceType.Smooth
		p.BottomSurface = Enum.SurfaceType.Smooth
	end
	m.PrimaryPart = rim
	return m, rim, glow
end

-- A locked vehicle's pad (2026-11-22, the owner: the empty bays looked messy): a plain, flat grey
-- disc, no neon, no price painted on it and no ghost over it (Services/Garage). Its card still
-- shows up close (LOCKED_LABEL_RANGE) and stepping on it says what it needs.
local function lockedMarker(name: string, origin: CFrame): (Model, BasePart)
	local m = Instance.new("Model")
	m.Name = name
	local rim = Geometry.cylinder(m, LOCKED_H, PAD_D, origin * CFrame.new(0, LOCKED_H / 2, 0) * CFrame.Angles(0, 0, math.pi / 2), {
		Color = LOCKED,
		Material = Enum.Material.SmoothPlastic,
		Name = "Rim",
	})
	rim.Anchored = true
	rim.CanTouch = false
	rim.CastShadow = false
	rim.TopSurface = Enum.SurfaceType.Smooth
	rim.BottomSurface = Enum.SurfaceType.Smooth
	m.PrimaryPart = rim
	return m, rim
end

-- Text painted on the neon disc's top cap. The cylinder's axis points up, so its top cap is the
-- Right face; that face's "up" (part +Y) lands on plot -X. The box stays inside the circle.
local function paint(glow: BasePart, value: string, font: Font, rich: boolean)
	local face = Instance.new("SurfaceGui")
	face.Name = "PriceFace"
	face.Face = Enum.NormalId.Right
	face.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	face.PixelsPerStud = 50
	face.LightInfluence = 0
	local t = text(face, "Price", font, 14, INK)
	t.AnchorPoint = Vector2.new(0.5, 0.5)
	t.Position = UDim2.fromScale(0.5, 0.5)
	t.Size = UDim2.fromScale(0.64, 0.36)
	t.RichText = rich
	t.Text = value
	t.TextScaled = true
	face.Parent = glow
end

-- Upright label anchor above the pad (the rim cylinder is on its side, and a billboard's offsets
-- follow its adornee's rotation).
local function billboard(rim: BasePart, origin: CFrame, w: number, h: number, maxDistance: number): BillboardGui
	local anchor = Instance.new("Attachment")
	anchor.Name = "LabelAnchor"
	anchor.Parent = rim
	anchor.WorldCFrame = origin * CFrame.new(0, LABEL_UP, 0)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	-- fixed pixel size: text renders at exact integer sizes (crisp at any distance)
	gui.Size = UDim2.fromOffset(w, h)
	gui.MaxDistance = maxDistance
	gui.LightInfluence = 0
	gui.Adornee = anchor
	gui.Parent = anchor
	return gui
end

-- "+$x PER LAP": how much more every lap of the owner's track pays once this upgrade is built
-- (Progress.lapGain, in their best way round it, without a timed boost). Fans, sponsors and
-- prestige add up, so each small upgrade shows a fixed step. "" for items with no bonus.
local function gainText(player: Player, s: PlayerData.Session, itemId: string): string
	local gain = Progress.lapGain(itemId, s.derived, PlayerData.lastingMult(player))
	if gain <= 0 then
		return ""
	end
	return ("+%s PER LAP"):format(Format.cash(math.max(1, math.floor(gain + 0.5))))
end

-- The line under a locked vehicle pad's name: what it needs first, from Progress.available.
local function lockLine(why: string?): string
	return string.upper(why or "Locked")
end

-- km/h as the HUD and the garage show it
local function topSpeed(v: Vehicles.Vehicle): number
	return math.floor(v.vmax * Vehicles.DISPLAY_SPEED_SCALE + 0.5)
end

-- Card text widths, measured once per string on the server (TextService works server side) so
-- every card is only as wide as its words. Whole pixels: the client draws the card unscaled up close.
local measured: { [string]: Vector2 } = {}
local function measure(s: string, size: number, font: Enum.Font, wrapAt: number?): Vector2
	local k = ("%s|%d|%s|%d"):format(s, size, font.Name, wrapAt or 0)
	local hit = measured[k]
	if hit then
		return hit
	end
	local ok, v = pcall(function()
		return TextService:GetTextSize(s, size, font, Vector2.new(wrapAt or 2000, 400))
	end)
	-- a fallback that over-estimates (0.7 em a character), should the call ever fail
	local got = if ok then v else Vector2.new(math.ceil(#s * size * 0.7), size)
	measured[k] = got
	return got
end

-- The lines a wrapped text box needs at `size` px inside `w` px.
local function lines(s: string, size: number, font: Enum.Font, w: number): number
	return math.max(1, math.floor(measure(s, size, font, w).Y / size + 0.5))
end

local function even(n: number): number
	return 2 * math.ceil(n / 2)
end

local function makeItemPad(plot: Plots.Plot, st: State, it: Catalog.Item, at: Land.Spot, more: number, gain: string, lock: string?): ItemPad
	local origin = plot.origin * CFrame.new(at.x, at.y, at.z)
	local vid = it.effects.vehicle
	local vehicle = if vid then Vehicles.ById[vid] else nil
	local m: Model, rim: BasePart, glow: BasePart
	if lock then
		m, rim = lockedMarker("Pad_" .. it.id, origin)
		glow = rim
	else
		m, rim, glow = disc("Pad_" .. it.id, origin, RIM, STOP)
		paint(glow, Format.cash(it.price), TITLE_FONT, false)
	end
	m:SetAttribute("ItemId", it.id)
	m:SetAttribute("Price", it.price)
	if lock then
		m:SetAttribute("Locked", lock)
	end

	-- Compact white card with the solid dark outline, every text exactly 14 px but the 16 px price
	-- (2026-11-22, the owner: "icons are too big"; the old cards were 160 x 72 and 204 x 106).
	-- Only as wide as its words (CARD_MIN_TEXT..CARD_MAX_TEXT, longer names wrap): the name, then
	-- for a vehicle its top speed, then "+$x PER LAP" for an upgrade that raises lap cash, "+N MORE
	-- HERE" with buyable items waiting behind it on the same home, what a locked vehicle needs
	-- first, and the bottom row: a vehicle's dark VEHICLE tag beside the price pill (green / red,
	-- grey while locked).
	local name = string.upper(it.name)
	local speedText = if vehicle then ("TOP SPEED %d km/h"):format(topSpeed(vehicle)) else ""
	local priceText = Format.cash(it.price)
	local moreText = if more > 0 then ("+%d MORE HERE"):format(more) else ""
	local pillW = even(math.max(PILL_MIN_W, measure(priceText, PRICE_SIZE, Enum.Font.FredokaOne).X + 18))
	local tagW = if vehicle then even(measure("VEHICLE", TEXT_SIZE, Enum.Font.BuilderSansBold).X + 12) else 0
	local textW = math.max(
		CARD_MIN_TEXT,
		measure(name, TEXT_SIZE, Enum.Font.FredokaOne).X,
		if vehicle then measure(speedText, TEXT_SIZE, Enum.Font.BuilderSansBold).X else 0,
		if gain ~= "" then measure(gain, TEXT_SIZE, Enum.Font.FredokaOne).X else 0,
		if moreText ~= "" then measure(moreText, TEXT_SIZE, Enum.Font.BuilderSansBold).X else 0,
		tagW + (if vehicle then ROW_GAP else 0) + pillW
	)
	textW = even(math.min(CARD_MAX_TEXT, math.ceil(textW)))
	local nameLines = lines(name, TEXT_SIZE, Enum.Font.FredokaOne, textW)
	local needLines = if vehicle and lock then lines(lock, TEXT_SIZE, Enum.Font.BuilderSansBold, textW) else 0

	local cardW = textW + 2 * CARD_PAD
	local y = CARD_TOP -- the next line's top, in the card
	local rows: { { kind: string, y: number, h: number } } = {}
	local function row(kind: string, h: number)
		table.insert(rows, { kind = kind, y = y, h = h })
		y += h
	end
	row("name", nameLines * LINE_H)
	if vehicle then
		row("speed", LINE_H)
	end
	if gain ~= "" then
		row("gain", LINE_H)
	end
	if moreText ~= "" then
		row("more", LINE_H)
	end
	if needLines > 0 then
		row("needs", needLines * LINE_H)
	end
	y += ROW_GAP
	local bottomY = y
	y += PILL_H + CARD_BOTTOM
	local w, h = cardW + 6, y + 6
	local gui = billboard(rim, origin, w, h, if vehicle and lock then LOCKED_LABEL_RANGE else ITEM_LABEL_RANGE)
	CollectionService:AddTag(gui, "PadLabel") -- client PadFX shrinks it with distance
	local card = Instance.new("Frame")
	card.Name = "Card"
	card.BackgroundColor3 = WHITE
	card.Size = UDim2.new(1, -6, 1, -6)
	card.Position = UDim2.fromOffset(3, 3)
	card.Parent = gui
	corner(card, 10)
	outline(card, 2, Enum.ApplyStrokeMode.Border)
	for _, r in rows do
		local label: TextLabel
		if r.kind == "name" then
			label = text(card, "ItemName", TITLE_FONT, TEXT_SIZE, INK)
			label.Text = name
		elseif r.kind == "speed" then
			label = text(card, "TopSpeed", BODY_FONT, TEXT_SIZE, NOTE_INK)
			label.Text = speedText
		elseif r.kind == "gain" then
			label = text(card, "LapGain", TITLE_FONT, TEXT_SIZE, GAIN_INK)
			label.Text = gain
		elseif r.kind == "more" then
			label = text(card, "More", BODY_FONT, TEXT_SIZE, NOTE_INK)
			label.Text = moreText
		else
			label = text(card, "Needs", BODY_FONT, TEXT_SIZE, INK)
			label.Text = lock or ""
		end
		label.Position = UDim2.fromOffset(CARD_PAD, r.y)
		label.Size = UDim2.fromOffset(textW, r.h)
		label.TextWrapped = true
	end

	-- bottom row, centred: [VEHICLE] [price]
	local rowW = tagW + (if vehicle then ROW_GAP else 0) + pillW
	local x = (cardW - rowW) // 2
	if vehicle then
		local tag = Instance.new("Frame")
		tag.Name = "VehicleTag"
		tag.Position = UDim2.fromOffset(x, bottomY)
		tag.Size = UDim2.fromOffset(tagW, PILL_H)
		tag.BackgroundColor3 = INK
		tag.Parent = card
		corner(tag, PILL_H // 2)
		local tt = text(tag, "Tag", BODY_FONT, TEXT_SIZE, WHITE)
		tt.Size = UDim2.fromScale(1, 1)
		tt.Text = "VEHICLE"
		x += tagW + ROW_GAP
	end
	local pill = Instance.new("Frame")
	pill.Name = "PricePill"
	pill.Position = UDim2.fromOffset(x, bottomY)
	pill.Size = UDim2.fromOffset(pillW, PILL_H)
	pill.BackgroundColor3 = if lock then LOCKED else STOP
	pill.Parent = card
	corner(pill, PILL_H // 2)
	outline(pill, 2, Enum.ApplyStrokeMode.Border)
	local price = text(pill, "Price", TITLE_FONT, PRICE_SIZE, WHITE)
	price.Size = UDim2.fromScale(1, 1)
	price.Text = priceText
	outline(price, 1.5, Enum.ApplyStrokeMode.Contextual) -- 16 px white on green / red: a solid outline reads

	m.Parent = st.folder
	return { model = m, glow = glow, pill = pill, itemId = it.id, cost = it.price, at = at, affordable = nil, more = more, gain = gain, lock = lock }
end

-- ─────────────────────────────── Robux ───────────────────────────────

local livePrice: { [string]: number } = {} -- "Pass:<id>" -> Robux, once read
local priceBusy: { [string]: boolean } = {}

local function offerInfo(o: Offer): (number, string, number) -- id, name, config price
	if o.kind == "Pass" then
		local p = Shop.PassByKey[o.key]
		return p.id, p.name, p.price
	end
	local p = Shop.ProductByKey[o.key]
	return p.id, p.name, p.price
end

local function robuxRich(price: number): string
	return ('<font family="%s" weight="bold">%s</font> %s'):format(BUILDER, ROBUX_GLYPH, Format.commas(price))
end

-- The live price once MarketplaceService has answered; the config price until then, and always
-- for a 0 id (never sent to MarketplaceService).
local function fetchPrice(o: Offer, label: TextLabel)
	local id = offerInfo(o)
	if id == 0 then
		return
	end
	local k = o.kind .. ":" .. id
	local known = livePrice[k]
	if known then
		label.Text = robuxRich(known)
		return
	end
	if priceBusy[k] then
		return
	end
	priceBusy[k] = true
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(id, if o.kind == "Pass" then Enum.InfoType.GamePass else Enum.InfoType.Product)
		end)
		priceBusy[k] = nil
		local n = ok and type(info) == "table" and tonumber(info.PriceInRobux)
		if n then
			livePrice[k] = n
			if label.Parent then
				label.Text = robuxRich(n)
			end
		end
	end)
end

local function makeRobuxPad(plot: Plots.Plot, st: State, o: Offer, at: Land.Spot): RobuxPad
	local origin = plot.origin * CFrame.new(at.x, at.y, at.z)
	local m, rim, glow = disc("RobuxPad_" .. o.key, origin, ROBUX, ROBUX_BRIGHT)
	m:SetAttribute("RobuxOffer", o.key)
	local _, _, cfgPrice = offerInfo(o)
	paint(glow, ('<font family="%s" weight="bold">%s</font>'):format(BUILDER, ROBUX_GLYPH), TITLE_FONT, true)
	-- no sparkles and no light: the pads sit in their corner, on offer but never in the way

	-- compact Robux-green card, only as wide as its words: the title (18 px), a short line under
	-- it (14 px; "+20% CASH FOREVER", the longest, is 144 px), the price on a white pill wide enough
	-- for a four-digit live price.
	local pillW = even(measure("9,999", PRICE_SIZE, Enum.Font.FredokaOne).X + 40)
	local textW = math.max(CARD_MIN_TEXT, measure(o.title, ROBUX_TITLE, Enum.Font.FredokaOne).X, measure(o.sub, TEXT_SIZE, Enum.Font.BuilderSansBold).X, pillW)
	textW = even(math.ceil(textW))
	local titleH, subH = ROBUX_TITLE + 4, LINE_H
	local cardH = CARD_TOP + titleH + subH + ROW_GAP + PILL_H + CARD_BOTTOM
	local gui = billboard(rim, origin, textW + 2 * CARD_PAD + 6, cardH + 6, ROBUX_LABEL_RANGE)
	CollectionService:AddTag(gui, "RobuxPadLabel")
	gui:SetAttribute("BobAmplitude", 0.15)
	gui:SetAttribute("BobPeriod", 2.6)
	local card = Instance.new("Frame")
	card.Name = "Card"
	card.BackgroundColor3 = ROBUX
	card.Size = UDim2.new(1, -6, 1, -6)
	card.Position = UDim2.fromOffset(3, 3)
	card.Parent = gui
	corner(card, 10)
	outline(card, 2, Enum.ApplyStrokeMode.Border)
	local title = text(card, "Title", TITLE_FONT, ROBUX_TITLE, WHITE)
	title.Position = UDim2.fromOffset(CARD_PAD, CARD_TOP)
	title.Size = UDim2.fromOffset(textW, titleH)
	title.Text = o.title
	outline(title, 1.5, Enum.ApplyStrokeMode.Contextual) -- 18 px light text
	local sub = text(card, "Sub", BODY_FONT, TEXT_SIZE, WHITE)
	sub.Position = UDim2.fromOffset(CARD_PAD, CARD_TOP + titleH)
	sub.Size = UDim2.fromOffset(textW, subH)
	sub.Text = o.sub
	local pill = Instance.new("Frame")
	pill.Name = "PricePill"
	pill.AnchorPoint = Vector2.new(0.5, 0)
	pill.Position = UDim2.new(0.5, 0, 0, CARD_TOP + titleH + subH + ROW_GAP)
	pill.Size = UDim2.fromOffset(pillW, PILL_H)
	pill.BackgroundColor3 = WHITE
	pill.Parent = card
	corner(pill, PILL_H // 2)
	outline(pill, 2, Enum.ApplyStrokeMode.Border)
	local price = text(pill, "Price", TITLE_FONT, PRICE_SIZE, ROBUX)
	price.Size = UDim2.fromScale(1, 1)
	price.RichText = true
	price.Text = robuxRich(cfgPrice)
	fetchPrice(o, price)

	m.Parent = st.folder
	return { model = m, offer = o, at = at }
end

local function offerValid(s: PlayerData.Session, o: Offer): boolean
	return o.kind == "Product" or s.passes[o.key] ~= true
end

local function promptOffer(player: Player, o: Offer)
	local now = os.clock()
	if lastPrompt[player] and now - lastPrompt[player] < PROMPT_GAP then
		return
	end
	lastPrompt[player] = now
	local id, name = offerInfo(o)
	if id == 0 then
		Net.event("Notify"):FireClient(player, ("%s is coming soon. The shop opens when the game launches!"):format(name), "Info")
		return
	end
	local ok, err = pcall(function()
		if o.kind == "Pass" then
			MarketplaceService:PromptGamePassPurchase(player, id)
		else
			MarketplaceService:PromptProductPurchase(player, id)
		end
	end)
	if not ok then
		warn(("[BuyPads] prompt for %s failed: %s"):format(o.key, tostring(err)))
		Net.event("Notify"):FireClient(player, "The shop could not open. Please try again.", "Bad")
	end
end

-- ─────────────────────────────── state ───────────────────────────────

-- Green when the owner can pay for it right now, red when not.
local function recolour(plot: Plots.Plot)
	local st = states[plot.index]
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	if not st or not s then
		return
	end
	local cash = s.data.cash
	for _, p in st.pads do
		if p.lock then
			continue -- grey until its requirements are met
		end
		local ok = cash >= p.cost
		if ok ~= p.affordable then
			p.affordable = ok
			local c = if ok then GO else STOP
			p.glow.Color = c
			p.pill.BackgroundColor3 = c
		end
	end
end

local function near(l: Vector3, at: Land.Spot): boolean
	local dx, dz = l.X - at.x, l.Z - at.z
	return dx * dx + dz * dz <= REACH * REACH
end

-- Which pad the owner's root is over (flat distance only), and whether they can buy right now.
-- "Over" ignores height so a hop on a pad never reads as stepping off it; buying needs a living,
-- unseated character within jumping height of the pad's floor (not a car, a flyer or a corpse).
local function padUnder(st: State, plot: Plots.Plot, player: Player): (string?, boolean)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum then
		return nil, false
	end
	local l = Plots.toLocal(plot, root.Position)
	local over: string?, floor = nil, 0
	for id, p in st.pads do
		if near(l, p.at) then
			over, floor = "i:" .. id, p.at.y
			break
		end
	end
	if not over then
		for i, r in st.robux do
			if near(l, r.at) then
				over, floor = "r:" .. i, r.at.y
				break
			end
		end
	end
	local h = l.Y - floor
	local eligible = hum.Health > 0 and hum.SeatPart == nil and h > -2 and h < MAX_BUY_HEIGHT
	return over, eligible
end

local function clear(st: State)
	for id, p in st.pads do
		p.model:Destroy()
		st.pads[id] = nil
	end
	for i, r in st.robux do
		r.model:Destroy()
		st.robux[i] = nil
	end
end

-- Send the owner's client the unlocked item pads (spot and price), when they changed since the
-- last send. Locked vehicle pads and Robux pads are left out: the guide never leads to them.
local function publish(plot: Plots.Plot, st: State)
	local owner = plot.owner
	if not owner then
		st.spots, st.sentKey = nil, nil
		return
	end
	local ids: { string } = {}
	for id, p in st.pads do
		if not p.lock then
			table.insert(ids, id)
		end
	end
	table.sort(ids)
	local spots: { PadSpot } = table.create(#ids)
	local parts: { string } = table.create(#ids + 1)
	parts[1] = tostring(owner.UserId)
	for i, id in ids do
		local p = st.pads[id]
		spots[i] = { id = id, x = p.at.x, y = p.at.y, z = p.at.z, price = p.cost }
		parts[i + 1] = ("%s@%.2f,%.2f,%.2f"):format(id, p.at.x, p.at.y, p.at.z)
	end
	local key = table.concat(parts, ";")
	if key == st.sentKey then
		return
	end
	st.spots, st.sentKey = spots, key
	Net.event("PadSpots"):FireClient(owner, plot.index, spots)
end

-- Bring the pads in line with what the owner can buy next. A pad stays on its spot until its item
-- is bought or stops being buyable; a new tier or HQ stage lays the plot out again.
local function refresh(plot: Plots.Plot)
	local st = stateOf(plot)
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	if not s then
		clear(st)
		st.key, st.layout = nil, nil
		st.standing = nil
		st.spots, st.sentKey = nil, nil
		return
	end
	local tier, stage = s.derived.trackTier, s.derived.facilityStage
	local key = tier .. ":" .. stage
	if st.key ~= key or not st.layout then
		clear(st)
		st.key = key
		st.layout = layoutFor(plot, tier, stage)
	end
	local layout = st.layout :: Land.Layout

	-- item pads: what can be bought next, and every vehicle not owned yet (Land.padLayout gives
	-- each one a home at every tier and stage), locked ones grey with what they need
	local list = Progress.nextItems(s.data.owned, s.data.rebirths)
	local want: { [string]: boolean } = {}
	local lockOf: { [string]: string } = {}
	for _, it in list do
		if layout.items[it.id] then
			want[it.id] = true
		end
	end
	local locked: { Catalog.Item } = {}
	for id in layout.items do
		local it = Catalog.ById[id]
		-- (a luxury vehicle, the Sky Shuttle, shows only once it can be bought: its pad stands on
		-- the helipad it needs)
		if it and it.effects.vehicle and not want[id] and not it.luxury then
			local ok, why = Progress.available(s.data.owned, s.data.rebirths, id)
			if not ok and why ~= "Already owned" then
				want[id] = true
				lockOf[id] = lockLine(why)
				table.insert(locked, it)
			end
		end
	end
	table.sort(locked, function(a, b)
		return a.order < b.order
	end)
	-- a car's pad stands on its bay's floor by the owned set (the layout knows only the building's
	-- bays; the Second Garage Bay's lean-to puts a floor under the Formula 2's): the ghost's rule
	local function spotOf(id: string): Land.Spot?
		local at = layout.items[id]
		local it = Catalog.ById[id]
		local vid = it and it.effects.vehicle
		if at and vid and GarageSlots.BayOf[vid] then
			return { x = at.x, z = at.z, y = GarageSlots.vehiclePadY(vid, stage, s.data.owned) }
		end
		return at
	end
	local taken: { [string]: boolean } = {}
	local count = 0
	for id, p in st.pads do
		local at = spotOf(id)
		if want[id] and p.lock == lockOf[id] and at and at.y == p.at.y then
			taken[p.at.x .. "," .. p.at.z] = true
			count += 1
		else -- bought, no longer buyable, locked / unlocked since it was made, or a new floor under it
			p.model:Destroy()
			st.pads[id] = nil
		end
	end
	local up: { [string]: Catalog.Item } = {} -- items getting a pad now
	-- cheapest first: on a shared home, the cheapest buyable item shows; locked vehicles after,
	-- on their own homes
	local order = table.clone(list)
	for _, it in locked do
		table.insert(order, it)
	end
	for _, it in order do
		local at = layout.items[it.id]
		if at and want[it.id] and not st.pads[it.id] and count < MAX_PADS then
			local k = at.x .. "," .. at.z
			if not taken[k] then
				taken[k] = true
				count += 1
				up[it.id] = it
			end
		end
	end
	-- Buyable items left waiting on a home another pad holds: that pad's label says "+N MORE
	-- HERE", so every buyable item can be found. Homes are shared only by requirement chains
	-- (tools/test_progress.luau), so this stays 0 unless a save owns a chain out of order.
	local more: { [string]: number } = {}
	for _, it in list do
		local at = layout.items[it.id]
		if at and not st.pads[it.id] and not up[it.id] then
			local k = at.x .. "," .. at.z
			if taken[k] then
				more[k] = (more[k] or 0) + 1
			end
		end
	end
	local ownerPlayer = owner :: Player
	for id, p in st.pads do
		local n = more[p.at.x .. "," .. p.at.z] or 0
		local g = gainText(ownerPlayer, s, id)
		if n ~= p.more or g ~= p.gain then -- the label's "+N MORE HERE" or "+$x PER LAP" line changed
			p.model:Destroy()
			st.pads[id] = makeItemPad(plot, st, Catalog.ById[id], p.at, n, g, p.lock)
		end
	end
	for id, it in up do
		local at = spotOf(id) :: Land.Spot
		st.pads[id] = makeItemPad(plot, st, it, at, more[at.x .. "," .. at.z] or 0, gainText(ownerPlayer, s, id), lockOf[id])
	end

	-- Robux pads: each spot keeps its offer until that pass is owned
	local shown: { [string]: boolean } = {}
	for i, r in st.robux do
		if offerValid(s, r.offer) and not shown[r.offer.key] then
			shown[r.offer.key] = true
		else
			r.model:Destroy()
			st.robux[i] = nil
		end
	end
	for i, at in layout.robux do
		if not st.robux[i] then
			for _, o in OFFERS do
				if not shown[o.key] and offerValid(s, o) then
					shown[o.key] = true
					st.robux[i] = makeRobuxPad(plot, st, o, at)
					break
				end
			end
		end
	end

	-- a pad that just appeared under the owner (standing, mid-hop or seated) must not fire until
	-- they step off it and back on
	st.standing = if owner then (padUnder(st, plot, owner)) else nil
	recolour(plot)
	publish(plot, st)
end

local function queue(plot: Plots.Plot)
	local st = stateOf(plot)
	if st.queued then
		return
	end
	st.queued = true
	task.defer(function()
		st.queued = false
		refresh(plot)
	end)
end

local function tryBuy(plot: Plots.Plot, player: Player, itemId: string)
	local pad = states[plot.index] and states[plot.index].pads[itemId]
	local lock = pad and pad.lock
	if lock then
		-- a locked vehicle pad: say what it needs (no purchase attempt)
		local now = os.clock()
		if lastFail[player] and now - lastFail[player] < FAIL_NOTIFY_GAP then
			return
		end
		lastFail[player] = now
		local it = Catalog.ById[itemId]
		local s = PlayerData.get(player)
		local why: string? = nil
		if s then
			local _, w = Progress.available(s.data.owned, s.data.rebirths, itemId)
			why = w
		end
		Net.event("Notify"):FireClient(player, ("%s is locked. %s."):format(if it then it.name else itemId, why or lock), "Info")
		return
	end
	local ok, why = Purchases.buy(player, itemId)
	if ok then
		return
	end
	local st = states[plot.index]
	if why == "Slow down" and st then
		st.standing = nil -- try again on the next poll
		return
	end
	local now = os.clock()
	if lastFail[player] and now - lastFail[player] < FAIL_NOTIFY_GAP then
		return
	end
	lastFail[player] = now
	local it = Catalog.ById[itemId]
	local s = PlayerData.get(player)
	-- The Sky Shuttle, a late-game goal: its price and the progress so far, never "Need $x more"
	-- (a Bad "Need" toast offers a cash pack, and none should be offered against it)
	if it and s and s.data.cash < it.price and it.luxury then
		local text = ("The %s costs $%s. You have %s so far."):format(it.name, Format.commas(it.price), Format.cash(math.max(0, s.data.cash)))
		Net.event("Notify"):FireClient(player, text, "Info")
		return
	end
	local text = if it and s and s.data.cash < it.price
		then ("Need %s more for the %s"):format(Format.cash(it.price - s.data.cash), it.name)
		else tostring(why or "Can't buy that yet")
	Net.event("Notify"):FireClient(player, text, "Bad")
end

local function poll()
	for _, plot in Plots.list do
		local st = states[plot.index]
		local owner = plot.owner
		if st and owner and (next(st.pads) ~= nil or next(st.robux) ~= nil) then
			local over, eligible = padUnder(st, plot, owner)
			if over ~= st.standing then
				-- moving onto a pad while unable to buy (driving, dead) still counts as being on it,
				-- so getting out of a car on a pad doesn't buy it
				st.standing = over
				if over and eligible then
					local kind, id = string.sub(over, 1, 1), string.sub(over, 3)
					if kind == "i" then
						task.spawn(tryBuy, plot, owner, id)
					else
						local r = st.robux[tonumber(id) or 0]
						if r then
							task.spawn(promptOffer, owner, r.offer)
						end
					end
				end
			end
		elseif st then
			st.standing = nil
		end
	end
end

function BuyPads.init()
	for _, plot in Plots.list do
		stateOf(plot)
		queue(plot)
	end
	Plots.Claimed:Connect(function(plot)
		queue(plot)
	end)
	Plots.Released:Connect(function(plot)
		queue(plot)
	end)
	PlayerData.Changed:Connect(function(player: Player, key: string)
		local plot = Plots.of(player)
		if not plot then
			return
		end
		if key == "owned" or key == "derived" or key == "rebirths" or key == "passes" then
			queue(plot)
		elseif key == "cash" then
			recolour(plot)
		end
	end)
	Players.PlayerRemoving:Connect(function(p)
		lastFail[p] = nil
		lastPrompt[p] = nil
	end)
	-- a client (re)started after the last send gets the pad spots again
	Net.event("Ready").OnServerEvent:Connect(function(player: Player)
		local plot = Plots.of(player)
		local st = plot and states[plot.index]
		if plot and st and st.spots and plot.owner == player then
			Net.event("PadSpots"):FireClient(player, plot.index, st.spots)
		end
	end)
	task.spawn(function()
		while true do
			task.wait(POLL)
			local ok, err = pcall(poll)
			if not ok then
				warn("[BuyPads] " .. tostring(err))
			end
		end
	end)
end

return BuyPads
