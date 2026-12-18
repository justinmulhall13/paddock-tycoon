--!strict
-- The HQ tablet's the TEAM page of the team office: the 2x Cash / VIP strip, the owner door, lap cash, AI
-- drivers, Grand Prix stats and the lap records. (split out of UI/Tablet, which requires it).
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local ShopConfig = require(Shared.Config.Shop)
local Economy = require(Shared.Config.Economy)
local Tracks = require(Shared.Config.Tracks)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Parent.Kit)
local State = require(script.Parent.Parent.Parent.State)
local player = game:GetService("Players").LocalPlayer
local C = Kit.Colors
local Base = require(script.Parent.Base)
local TOUCH = Base.TOUCH
local GAP = Base.GAP
local L = Base.L
local P = Base.P
local DOOR_TEXT = Base.DOOR_TEXT
local DOOR_RUSTY = Base.DOOR_RUSTY
local U = Base.U
local num = Base.num
local str = Base.str
local tbl = Base.tbl
local derivedNow = Base.derivedNow
local trackTier = Base.trackTier
local vehicleName = Base.vehicleName
local txt = Base.txt
local caption = Base.caption
local para = Base.para
local setRobux = Base.setRobux
local robuxButton = Base.robuxButton
local headRight = Base.headRight
local headLayouts = Base.headLayouts
local card = Base.card
local segmented = Base.segmented
local segLayout = Base.segLayout
local segSet = Base.segSet
local GridList = require(script.Parent.Grid)
local newScroller = GridList.newScroller
type Segmented = Base.Segmented

local Team = {}

-- The tablet's own shell functions, handed over by UI/Tablet (Team.bind) once it has loaded.
local currentPlot: () -> Model?
local flash: (string, string?) -> ()
local request: (string, (boolean, string?) -> (), ...any) -> ()
local robuxPrice: (string) -> string
local promptRobux: (string) -> ()
local ownsPass: (string) -> boolean

------------------------------------------------------------------------------------------------
-- TEAM

type AiRow = { root: Frame, label: TextLabel, car: TextLabel, time: TextLabel }
-- One plot track's lap record: track name, the vehicle that set it, the time.
type RecordRow = { root: Frame, pos: TextLabel, track: TextLabel, car: TextLabel, time: TextLabel }

-- The Robux pass strip at the top of TEAM: 2x Cash, then VIP once 2x Cash is owned.
type PromoUi = {
	root: TextButton,
	icon: TextLabel,
	title: TextLabel,
	sub: TextLabel,
	pill: Kit.RobuxPill,
	ribbon: Frame,
	key: string?,
}

export type TeamUi = {
	page: Frame,
	scroller: ScrollingFrame,
	promo: PromoUi,
	promoShown: boolean, -- the strip sits above the cards (layout depends on it)
	door: Frame,
	doorSeg: Segmented,
	doorDesc: TextLabel,
	earn: Frame, -- LAP CASH: what a lap pays now, and the AI drivers' passive rate once hired
	earnAmount: TextLabel,
	earnHint: TextLabel,
	ai: Frame,
	aiCount: TextLabel,
	aiRows: { AiRow },
	aiHint: TextLabel,
	race: Frame,
	raceTiles: { TextLabel },
	raceTileFrames: { Frame },
	raceBest: TextLabel,
	raceBoost: TextLabel,
	raceRobux: TextButton, -- Race Day product (the next Grand Prix prize x3)
	records: Frame,
	recordsTrack: TextLabel,
	recordRows: { RecordRow },
	recordsEmpty: TextLabel,
}

local team: TeamUi = nil :: any
local teamW = 0 -- last layout width, for a relayout when the pass strip comes or goes

local findPlot: () -> Model?
local buildTeam: (Frame) -> TeamUi
local layoutTeam: (number, number) -> ()
local refreshTeam: () -> ()
do
	local doorPending = false
	local MAX_RECORDS = #Tracks.Tiers -- one row per plot track
	local ROW_H = 36
	local ROW_STEP = 42
	local SIDE_W = 150 -- the Robux button on the right of the Grand Prix card
	local recordsNarrow = false -- a narrow records card says "YOUR PLOT" only, so it clears the title
	local recordsTop = 0 -- the records card's y in the scroller (layoutTeam)
	local recordsShown = 1 -- record rows in use (refreshTeam); the card is as tall as they need

	local function sizeRecords()
		local h = 50 + math.max(1, recordsShown) * ROW_STEP + 10
		team.records.Size = UDim2.fromOffset(team.records.Size.X.Offset, h)
		team.scroller.CanvasSize = UDim2.fromOffset(0, recordsTop + h + 64)
	end

	local function paintRecordsTrack()
		local text = if recordsNarrow then "YOUR PLOT" else "YOUR PLOT · ANY VEHICLE"
		if team.recordsTrack.Text ~= text then
			team.recordsTrack.Text = text
		end
	end

	-- A dark inset well with a solid outline (driver rows, stat tiles, lap rows).
	local function well(parent: Instance, name: string, radius: number): Frame
		local f = Kit.frame({ Name = name, Color = P.INNER, Radius = radius, Size = UDim2.fromOffset(200, ROW_H), Parent = parent })
		Kit.stroke(f, C.Outline, 2, 0).Name = "Edge"
		return f
	end

	-- A head-strip label on the right of a card header (driver count, track name).
	local function headLabel(head: Frame?, name: string, font: Font, size: number, width: number): TextLabel
		if not head then
			error("team cards have a header strip")
		end
		-- on the header's dark end, after the plate's rake (the plate stops short of the text)
		local t = txt(head, name, "", font, size, C.Text, UDim2.new(1, -14, 0, 0), UDim2.fromOffset(width, L.HEAD_H), Enum.TextXAlignment.Right)
		t.AnchorPoint = Vector2.new(1, 0)
		t.ZIndex = 3
		headRight[head] = t
		local relayout = headLayouts[head]
		if relayout then
			t:GetPropertyChangedSignal("Text"):Connect(relayout)
			t:GetPropertyChangedSignal("Visible"):Connect(relayout)
		end
		return t
	end

	function findPlot(): Model?
		local idx = player:GetAttribute("PlotIndex")
		if type(idx) ~= "number" then
			return nil
		end
		local content = workspace:FindFirstChild("Content")
		local plots = content and content:FindFirstChild("Plots")
		local m = plots and plots:FindFirstChild("Plot_" .. idx)
		return if m and m:IsA("Model") then m :: Model else nil
	end

	-- 2x Cash until it is owned, then VIP, then nothing.
	local function promoKey(): string?
		if ShopConfig.PassByKey.CashX2 and not ownsPass("CashX2") then
			return "CashX2"
		elseif ShopConfig.PassByKey.VIP and not ownsPass("VIP") then
			return "VIP"
		end
		return nil
	end

	local function refreshPromo()
		local p = team.promo
		local key = promoKey()
		p.key = key
		if not key then
			return
		end
		local vip = key == "VIP"
		local title = if vip then "VIP PASS" else "2X CASH"
		if p.title.Text ~= title then
			p.title.Text = title
			p.sub.Text = if vip then "+20% cash, forever" else "Double cash, forever"
			p.icon.Text = if vip then "VIP" else "2X"
			p.icon.TextSize = if vip then 20 else 26
		end
		p.ribbon.Visible = not vip
		p.pill.setPrice(robuxPrice(key))
	end

	-- A big green Robux strip: icon tile, pass name, one line, a white price pill and a ribbon.
	local function buildPromo(parent: Instance): PromoUi
		local ref: { promo: PromoUi? } = { promo = nil }
		local root = Kit.button({
			Name = "Promo",
			Text = "",
			Color = C.Robux,
			Size = UDim2.new(1, 0, 0, L.PROMO_H),
			Radius = 14,
			OnClick = function()
				local p = ref.promo
				local key = p and p.key -- the pass the strip shows now
				if key then
					promptRobux(key)
				end
			end,
			Parent = parent,
		})
		-- children sit on the face above the 6 px lip: 62 px tall
		local iconBox = Kit.frame({ Name = "Icon", Color = C.Yellow, Radius = 12, Position = UDim2.fromOffset(12, 7), Size = UDim2.fromOffset(48, 48), ZIndex = 3, Parent = root })
		Kit.stroke(iconBox, C.Outline, 2, 0)
		Kit.bevel(iconBox, 4)
		local icon = txt(iconBox, "Text", "2X", Kit.Fonts.Title, 26, C.Text, UDim2.new(), UDim2.new(1, 0, 1, -4), Enum.TextXAlignment.Center)
		icon.ZIndex = 4
		local title = txt(root, "Title", "2X CASH", Kit.Fonts.Title, 26, C.Text, UDim2.fromOffset(72, 4), UDim2.new(1, -(72 + 150), 0, 32))
		title.ZIndex = 3
		local sub = txt(root, "Sub", "Double cash, forever", Kit.Fonts.Body, 17, C.Text, UDim2.fromOffset(72, 36), UDim2.new(1, -(72 + 150), 0, 20))
		sub.ZIndex = 3
		local pill = Kit.robuxPill(root, "...", {
			Name = "Price",
			Height = 44,
			TextSize = 24,
			MinWidth = 112,
			Color = C.White,
			AnchorPoint = Vector2.new(1, 0),
			Position = UDim2.new(1, -14, 0, 9),
			ZIndex = 3,
			Attention = "none",
		})
		local ribbon = Kit.ribbon(root, "BEST VALUE", C.Red, { Corner = "TopRight", TextSize = 16, Attention = "none" })
		ribbon.Position = UDim2.new(1, -14, 0, -(ribbon.Size.Y.Offset - L.RIBBON_DIP)) -- perched, clear of the pill
		local p: PromoUi = { root = root, icon = icon, title = title, sub = sub, pill = pill, ribbon = ribbon, key = nil }
		ref.promo = p
		return p
	end

	local function pickDoor(mode: string)
		local current = str(tbl(State.data.settings).door) or "Locked"
		if tbl(State.data.owned).f_door == nil then
			segSet(team.doorSeg, current, true)
			flash("Buy the Owner Door first", "Bad")
			return
		end
		if doorPending or mode == current then
			segSet(team.doorSeg, current, true)
			return
		end
		doorPending = true
		segSet(team.doorSeg, mode, true)
		team.doorDesc.Text = DOOR_TEXT[mode] or ""
		request("SetDoor", function(ok: boolean, msg: string?)
			doorPending = false
			if ok then
				flash("Door: " .. string.upper(mode), "Good")
			else
				flash(msg or "Couldn't change the door", "Bad")
			end
			local now = str(tbl(State.data.settings).door) or "Locked"
			segSet(team.doorSeg, if ok then mode else now, true)
			team.doorDesc.Text = DOOR_TEXT[if ok then mode else now] or ""
		end, mode)
	end

	-- A Robux shortcut on the right of a card: SIDE_W wide, "<prefix> <glyph> 199".
	local function sideRobux(parent: Frame, name: string, key: string): TextButton
		local b = robuxButton(parent, name, function()
			promptRobux(key)
		end)
		b.TextSize = 20
		b.AnchorPoint = Vector2.new(1, 0)
		b.Size = UDim2.fromOffset(SIDE_W, TOUCH)
		return b
	end

	function buildTeam(content: Frame): TeamUi
		local page = Instance.new("Frame")
		page.Name = "Team"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local sc = newScroller(page, "Scroll")

		-- 2x Cash / VIP
		local promo = buildPromo(sc)

		-- Door
		local door = card(sc, "Door", nil, "DOOR")
		local doorSeg = segmented(door, "Mode", { "Locked", "Friends", "Open" }, { "LOCKED", "FRIENDS", "OPEN" }, pickDoor)
		doorSeg.root.Position = UDim2.fromOffset(18, 50)
		local doorDesc = para(door, "Desc", 16, C.SubText, UDim2.fromOffset(18, 118), UDim2.new(1, -36, 0, 44))

		-- Lap cash: what one lap pays now (track upgrades raise it) and the AI drivers' rate
		local earn = card(sc, "LapCash", C.Green, "LAP CASH")
		local earnAmount = txt(earn, "Amount", "$0 PER LAP", Kit.Fonts.Number, 40, C.Cash, UDim2.fromOffset(18, 46), U.AMOUNT_WIDE)
		local earnHint = para(earn, "Hint", 16, C.SubText, UDim2.fromOffset(18, 106), UDim2.new(1, -36, 0, 60))

		-- AI drivers
		local ai, aiHead = card(sc, "Drivers", C.Purple, "AI DRIVERS")
		local aiCount = headLabel(aiHead, "Count", Kit.Fonts.Number, 20, 100)
		aiCount.Text = ("0 / %d"):format(Economy.MAX_AI_DRIVERS)
		local aiRows: { AiRow } = {}
		for i = 1, Economy.MAX_AI_DRIVERS do
			local row = well(ai, "Driver" .. i, 10)
			row.Position = UDim2.fromOffset(18, 48 + (i - 1) * L.AI_ROW_STEP)
			row.Size = UDim2.new(1, -36, 0, L.AI_ROW_STEP - 6)
			aiRows[i] = {
				root = row,
				label = caption(row, "Label", "Driver " .. i, UDim2.fromOffset(12, 0), UDim2.new(0, 76, 1, 0)),
				car = txt(row, "Car", "", Kit.Fonts.BodyHeavy, 17, C.Text, UDim2.fromOffset(92, 0), UDim2.new(1, -196, 1, 0)),
				time = txt(row, "Time", "", Kit.Fonts.Number, 20, C.Text, UDim2.new(1, -12, 0, 0), UDim2.new(0, 92, 1, 0), Enum.TextXAlignment.Right),
			}
			aiRows[i].time.AnchorPoint = Vector2.new(1, 0)
		end
		local aiHint = para(ai, "Hint", 16, C.SubText, UDim2.fromOffset(18, L.AI_HINT_Y), UDim2.new(1, -36, 0, 48))

		-- Grand Prix stats
		local race = card(sc, "Race", C.Red, "GRAND PRIX")
		local raceTiles: { TextLabel } = {}
		local raceTileFrames: { Frame } = {}
		for i, name in { "Starts", "Finishes", "Podiums", "Wins" } do
			local tile = well(race, name, 10)
			tile.Size = UDim2.new(0.25, -9, 0, 64)
			caption(tile, "Caption", name, UDim2.fromOffset(12, 6), UDim2.new(1, -24, 0, 18))
			raceTiles[i] = txt(tile, "Value", "0", Kit.Fonts.Number, 28, if name == "Wins" then C.Gold else C.Text, UDim2.fromOffset(12, 24), UDim2.new(1, -24, 0, 34))
			raceTileFrames[i] = tile
		end
		local raceBest = txt(race, "Best", "", Kit.Fonts.BodyHeavy, 17, C.Text, UDim2.fromOffset(18, 126), UDim2.new(1, -36, 0, 22))
		local raceBoost = para(race, "Boost", 16, C.SubText, UDim2.fromOffset(18, 154), UDim2.new(1, -(36 + SIDE_W + 12), 0, 60))
		local raceRobux = sideRobux(race, "RaceDay", "RaceDay")

		-- Lap records
		local records, recordsHead = card(sc, "Records", C.Blue, "LAP RECORDS")
		local recordsTrack = headLabel(recordsHead, "Track", Kit.Fonts.BodyHeavy, 16, 300)
		local recordRows: { RecordRow } = {}
		for i = 1, MAX_RECORDS do
			local row = well(records, "Row" .. i, 8)
			local time = txt(row, "Time", "", Kit.Fonts.Number, 18, C.Text, UDim2.new(1, -12, 0, 0), UDim2.new(0, 96, 1, 0), Enum.TextXAlignment.Right)
			time.AnchorPoint = Vector2.new(1, 0)
			local trackLabel = txt(row, "Track", "", Kit.Fonts.BodyHeavy, 16, C.Text, UDim2.fromOffset(40, 0), UDim2.new(0.5, -40, 1, 0))
			trackLabel.TextTruncate = Enum.TextTruncate.AtEnd
			local carLabel = txt(row, "Car", "", Kit.Fonts.Body, 16, C.SubText, UDim2.new(0.5, 4, 0, 0), UDim2.new(0.5, -116, 1, 0))
			carLabel.TextTruncate = Enum.TextTruncate.AtEnd
			recordRows[i] = {
				root = row,
				pos = txt(row, "Pos", tostring(i), Kit.Fonts.Number, 18, C.SubText, UDim2.fromOffset(10, 0), UDim2.new(0, 26, 1, 0)),
				track = trackLabel,
				car = carLabel,
				time = time,
			}
			row.Visible = false
		end
		local recordsEmpty = para(records, "Empty", 16, C.SubText, UDim2.fromOffset(18, 52), UDim2.new(1, -36, 0, 44))

		return {
			page = page,
			scroller = sc,
			promo = promo,
			promoShown = true,
			door = door,
			doorSeg = doorSeg,
			doorDesc = doorDesc,
			earn = earn,
			earnAmount = earnAmount,
			earnHint = earnHint,
			ai = ai,
			aiCount = aiCount,
			aiRows = aiRows,
			aiHint = aiHint,
			race = race,
			raceTiles = raceTiles,
			raceTileFrames = raceTileFrames,
			raceBest = raceBest,
			raceBoost = raceBoost,
			raceRobux = raceRobux,
			records = records,
			recordsTrack = recordsTrack,
			recordRows = recordRows,
			recordsEmpty = recordsEmpty,
		}
	end

	function layoutTeam(w: number, _h: number)
		teamW = w
		-- the pass strip on top (the ribbon perched above it needs L.RIBBON_ROOM of the scroller), then the cards
		local y0 = 0
		team.promo.root.Visible = team.promoShown
		if team.promoShown then
			team.promo.root.Position = UDim2.fromOffset(0, L.RIBBON_ROOM)
			team.promo.root.Size = UDim2.fromOffset(w, L.PROMO_H)
			y0 = L.RIBBON_ROOM + L.PROMO_H + GAP
		end
		local two = w >= 700
		local colW = if two then math.floor((w - GAP) / 2) else w
		local x2 = if two then colW + GAP else 0
		-- Grand Prix tiles: one row of four, or 2 x 2 when four would squeeze the captions
		local quad = math.floor((colW - 36 - 3 * 8) / 4) >= 96
		local tileW = if quad then math.floor((colW - 36 - 3 * 8) / 4) else math.floor((colW - 36 - 8) / 2)
		local tileH = if quad then 64 else 56
		for i, tile in team.raceTileFrames do
			local col = if quad then i - 1 else (i - 1) % 2
			local line = if quad then 0 else (i - 1) // 2
			tile.Position = UDim2.fromOffset(18 + col * (tileW + 8), 48 + line * (tileH + 8))
			tile.Size = UDim2.fromOffset(tileW, tileH)
			team.raceTiles[i].Position = UDim2.fromOffset(12, if quad then 24 else 22)
			team.raceTiles[i].Size = UDim2.new(1, -24, 0, if quad then 34 else 30)
		end
		local tilesBottom = if quad then 48 + 64 else 48 + 2 * 56 + 8
		team.raceBest.Position = UDim2.fromOffset(18, tilesBottom + 14)
		team.raceBoost.Position = UDim2.fromOffset(18, tilesBottom + 44)
		team.raceRobux.Position = UDim2.new(1, -18, 0, tilesBottom + 44)
		local doorH, earnH = 180, 180
		local raceH = tilesBottom + 44 + 60 + 16
		local aiH = L.AI_HINT_Y + 48 + 16
		if two then
			-- side by side cards share a height so the next row lines up
			aiH = math.max(aiH, raceH)
			raceH = aiH
		end
		team.door.Position = UDim2.fromOffset(0, y0)
		team.door.Size = UDim2.fromOffset(colW, doorH)
		team.earn.Position = UDim2.fromOffset(x2, if two then y0 else y0 + doorH + GAP)
		team.earn.Size = UDim2.fromOffset(colW, earnH)
		local row2 = y0 + (if two then doorH + GAP else doorH + earnH + 2 * GAP)
		team.ai.Position = UDim2.fromOffset(0, row2)
		team.ai.Size = UDim2.fromOffset(colW, aiH)
		team.race.Position = UDim2.fromOffset(x2, if two then row2 else row2 + aiH + GAP)
		team.race.Size = UDim2.fromOffset(colW, raceH)
		segLayout(team.doorSeg, colW - 36)
		local row3 = if two then row2 + aiH + GAP else row2 + aiH + raceH + 2 * GAP
		-- one full-width row per track that has a record or is unlocked (refreshTeam packs them)
		local rowW = w - 36
		for i, r in team.recordRows do
			r.root.Position = UDim2.fromOffset(18, 50 + (i - 1) * ROW_STEP)
			r.root.Size = UDim2.fromOffset(rowW, ROW_H)
		end
		recordsTop = row3
		team.records.Position = UDim2.fromOffset(0, row3)
		team.records.Size = UDim2.fromOffset(w, 0)
		-- the track name sits right of the "LAP RECORDS" title (~150 px) and never reaches it
		team.recordsTrack.Size = UDim2.fromOffset(math.max(100, math.min(300, w - 200)), L.HEAD_H)
		recordsNarrow = w < 520
		paintRecordsTrack()
		sizeRecords()
	end

	function refreshTeam()
		local settings = tbl(State.data.settings)
		if not doorPending then
			local door = str(settings.door) or "Locked"
			segSet(team.doorSeg, door, false)
			team.doorDesc.Text = if tbl(State.data.owned).f_door == nil then DOOR_RUSTY else DOOR_TEXT[door] or ""
		end

		-- 2x Cash / VIP strip (gone once both are owned)
		local showPromo = promoKey() ~= nil
		if showPromo ~= team.promoShown then
			team.promoShown = showPromo
			if teamW > 0 then
				layoutTeam(teamW, 0)
			end
		end
		refreshPromo()

		-- lap cash (server numbers: PlayerData lapPayout / passiveRate)
		local aiCount = math.min(math.floor(num(derivedNow().aiDrivers)), Economy.MAX_AI_DRIVERS)
		local payout = math.floor(num(State.data.lapPayout) + 0.5)
		local passive = math.floor(num(State.data.passiveRate) + 0.5)
		team.earnAmount.Text = Format.cash(payout) .. " PER LAP"
		team.earnHint.Text = if aiCount > 0 and passive > 0
			then ("A clean lap in your best ride. Your AI drivers add %s a second straight to your cash."):format(Format.cash(passive))
			else "A clean lap in your best ride. Every track upgrade adds to it: its pad shows how much."

		-- AI drivers (plot attributes, falling back to derived state)
		local m = currentPlot()
		local drivers = if m then math.floor(num(m:GetAttribute("AIDrivers"), aiCount)) else aiCount
		local car = if m then str(m:GetAttribute("AIVehicle")) else nil
		local lapTime = if m then num(m:GetAttribute("AILapTime")) else 0
		team.aiCount.Text = ("%d / %d"):format(math.clamp(drivers, 0, Economy.MAX_AI_DRIVERS), Economy.MAX_AI_DRIVERS)
		for i, row in team.aiRows do
			local hired = i <= drivers
			row.root.BackgroundColor3 = if hired then P.INNER else C.Carbon
			row.label.TextColor3 = if hired then C.SubText else P.DIM
			if hired then
				row.car.Text = if car then vehicleName(car) else "Getting ready"
				row.car.TextColor3 = C.Text
				row.time.Text = if lapTime > 0 then Format.lapTime(lapTime) else "--:--.---"
			else
				row.car.Text = "Not hired"
				row.car.TextColor3 = P.DIM
				row.time.Text = ""
			end
		end
		-- drivers are hired on their pad in the HQ, never from here
		team.aiHint.Text = if aiCount >= Economy.MAX_AI_DRIVERS
			then "All five seats filled. They race your best car."
			elseif aiCount >= 1 then "Each new driver earns as much as the first. The next pad is in your HQ."
			else "Hire a driver on their pad in your HQ and they earn while you race."

		-- Grand Prix stats
		local race = tbl(State.data.race)
		team.raceTiles[1].Text = Format.commas(num(race.started))
		team.raceTiles[2].Text = Format.commas(num(race.finishes))
		team.raceTiles[3].Text = Format.commas(num(race.podiums))
		team.raceTiles[4].Text = Format.commas(num(race.wins))
		local gpBest = num(race.gpBest)
		-- gpPriorSkill: their best was on the circuit before the corners were eased (cleared by the save
		-- migration), so say why it is gone rather than that they never raced
		team.raceBest.Text = if gpBest > 0
			then ("Best lap  %s  ·  %s"):format(Format.lapTime(gpBest), vehicleName(str(race.gpBestVehicle)))
			elseif num(race.gpPriorSkill) > 0 then "The corners were eased: set a best lap on the new circuit."
			else "No Grand Prix lap yet."
		local boosts = math.floor(num(State.data.raceBoosts))
		team.raceBoost.Text = if boosts == 1
			then "Race Day ready: your next Grand Prix prize is tripled."
			elseif boosts > 1 then ("Race Day ready: your next %d Grand Prix prizes are tripled."):format(boosts)
			else "A Grand Prix runs every 15 minutes. Race Day triples the next prize."
		setRobux(team.raceRobux, robuxPrice("RaceDay"), "x3")

		-- the lap record of each plot track (kept per track, whatever the vehicle): every track up to
		-- the current one, and any later one that holds a time from an earlier season
		local laps = tbl(State.data.bestLaps)
		local cars = tbl(State.data.bestLapCars)
		local tier = trackTier()
		local n = 0
		for _, t in Tracks.Tiers do
			local time = num(laps[t.id])
			if (t.tier <= tier or time > 0) and n < #team.recordRows then
				n += 1
				local row = team.recordRows[n]
				local current = t.tier == tier
				row.root.Visible = true
				row.pos.Text = tostring(n)
				row.pos.TextColor3 = if current then C.Gold else C.SubText
				row.track.Text = t.name
				row.track.TextColor3 = if current then C.Text else C.SubText
				if time > 0 then
					row.car.Text = vehicleName(str(cars[t.id]))
					row.time.Text = Format.lapTime(time)
					row.time.TextColor3 = if current then C.Yellow else C.Text
				else
					row.car.Text = "No lap yet"
					row.time.Text = "--:--.---"
					row.time.TextColor3 = C.SubText
				end
			end
		end
		for k = n + 1, #team.recordRows do
			team.recordRows[k].root.Visible = false
		end
		team.recordsEmpty.Visible = false
		if n ~= recordsShown then
			recordsShown = n
			sizeRecords()
		end
	end
end

-- UI/Tablet builds the page once (buildShell) and keeps it too.
local function buildTeamPage(content: Frame): TeamUi
	team = buildTeam(content)
	return team
end

function Team.bind(t: {
	currentPlot: () -> Model?,
	flash: (string, string?) -> (),
	request: (string, (boolean, string?) -> (), ...any) -> (),
	robuxPrice: (string) -> string,
	promptRobux: (string) -> (),
	ownsPass: (string) -> boolean,
})
	currentPlot = t.currentPlot
	flash = t.flash
	request = t.request
	robuxPrice = t.robuxPrice
	promptRobux = t.promptRobux
	ownsPass = t.ownsPass
end

Team.findPlot = findPlot
Team.layoutTeam = layoutTeam
Team.refreshTeam = refreshTeam
Team.buildTeamPage = buildTeamPage

return Team
