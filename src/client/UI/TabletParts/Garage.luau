--!strict
-- The HQ tablet's the HQ garage page: the Robux pass strip, the driving settings (assists, gearbox) and
-- the virtualised list of owned, next and Robux cars with their DRIVE and buy buttons. (split out of UI/Tablet, which requires it).
local UserInputService = game:GetService("UserInputService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local ShopConfig = require(Shared.Config.Shop)
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Vehicles = require(Shared.Config.Vehicles)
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
local ASSIST_TEXT = Base.ASSIST_TEXT
local U = Base.U
local str = Base.str
local tbl = Base.tbl
local ownedSet = Base.ownedSet
local rebirthCount = Base.rebirthCount
local derivedNow = Base.derivedNow
local trackTier = Base.trackTier
local trackName = Base.trackName
local kmh = Base.kmh
local teamColor = Base.teamColor
local CLASS_COLOR = Base.CLASS_COLOR
local txt = Base.txt
local caption = Base.caption
local para = Base.para
local fitTitle = Base.fitTitle
local button = Base.button
local setButton = Base.setButton
local setRobux = Base.setRobux
local card = Base.card
local meter = Base.meter
local setFill = Base.setFill
local segmented = Base.segmented
local segPaint = Base.segPaint
local segLayout = Base.segLayout
local segSet = Base.segSet
local GridList = require(script.Parent.Grid)
local gridResize = GridList.gridResize
local addSection = GridList.addSection
local newGrid = GridList.newGrid
type Segmented = Base.Segmented
type Grid = GridList.Grid
type Section = GridList.Section

local Garage = {}

-- The tablet's own shell functions, handed over by UI/Tablet (Garage.bind) once it has loaded.
local closeTablet: () -> ()
local repaintAfford: () -> ()
local flash: (string, string?) -> ()
local request: (string, (boolean, string?) -> (), ...any) -> ()
local notify: (string, string) -> ()
local robuxPrice: (string) -> string
local promptRobux: (string) -> ()
local ownsPass: (string) -> boolean

------------------------------------------------------------------------------------------------
-- GARAGE

type GarageEntry = {
	v: Vehicles.Vehicle,
	owned: boolean,
	trackOk: boolean,
	findable: boolean, -- the locked next car's pad is up in the paddock now
	itemId: string?,
	hint: string, -- what tapping a locked card says
	status: string,
	statusColor: Color3,
	tag: string, -- "DRIVING" / "LAST DRIVEN" chip in the header strip, "" for none
	isNew: boolean, -- bought this session and not driven yet
	lap: string,
}

type GarageCard = {
	root: Frame,
	ver: number,
	entry: GarageEntry?,
	edge: UIStroke,
	head: Frame,
	class: TextLabel,
	order: TextLabel,
	tagBox: Frame,
	tag: TextLabel,
	name: TextLabel,
	blurb: TextLabel,
	speed: TextLabel,
	classValue: TextLabel,
	lap: TextLabel,
	speedFill: Frame,
	status: TextLabel,
	primary: TextButton,
	ribbon: Frame, -- EXCLUSIVE, on a Robux car not owned yet
	newRibbon: Frame, -- NEW, on a car bought this session and not driven yet
}

type SettingsUi = {
	root: Frame,
	assistsCaption: TextLabel,
	gearboxCaption: TextLabel,
	assists: Segmented,
	gearbox: Segmented,
	desc: TextLabel,
}

-- One tile of the garage's Robux pass strip.
type PassTile = { root: TextButton, key: string, title: TextLabel, sub: TextLabel, pill: Kit.RobuxPill }

export type GarageUi = { page: Frame, grid: Grid, settings: SettingsUi, strip: Frame, tiles: { PassTile } }

local gar: GarageUi = nil :: any
local garItems: { GarageEntry } = {}
local garSections: { Section } = {}
local assistsPending = false
local gearboxDirty = false
-- Cars that were not in the first Sync (bought or unlocked this session) and are not driven
-- yet: NEW on their card. The unseen ones (since the garage last opened) badge the HQ button.
local newVehicles: { [string]: boolean } = {}
local unseenVehicles: { [string]: boolean } = {}
local lastDriven: string? = nil -- the car the player last sat in this session

local paintGarage: (GarageCard) -> ()
local rebuildGarage: () -> ()
local refreshSettings: (boolean) -> ()
local saveGearbox: (number) -> ()
local buildGarage: (Frame) -> GarageUi
local layoutGarage: (number, number) -> ()
local refreshStrip: () -> ()
do
	local TAG_W = 124

	-- The Robux pass strip on top of the garage, in priority order. A tile goes once its pass is
	-- owned; a narrow panel shows only the first tiles that fit one row, so the strip stays one
	-- row tall and the cars stay in view.
	type PassSpec = { key: string, icon: string, title: string, sub: string, ribbon: string?, ribbonColor: Color3? }
	local STRIP_PASSES: { PassSpec } = {
		{ key = "CashX2", icon = "2X", title = "2X CASH", sub = "Double cash, forever", ribbon = "BEST VALUE", ribbonColor = C.Red },
		{ key = "VIP", icon = "VIP", title = "VIP PASS", sub = "+20% cash, forever" },
		{ key = "FlyingCar", icon = "FLY", title = "FLYING CAR", sub = "Lift off anywhere", ribbon = "EXCLUSIVE", ribbonColor = P.EXCLUSIVE },
	}
	local garW, garH = 0, 0 -- the last garage layout, for a relayout when a pass is bought
	local MAX_VMAX = 1
	for _, v in Vehicles.List do
		MAX_VMAX = math.max(MAX_VMAX, v.vmax)
	end

	local GARAGE: { GarageEntry } = {}
	do
		local sorted: { Vehicles.Vehicle } = table.clone(Vehicles.List)
		table.sort(sorted, function(a: Vehicles.Vehicle, b: Vehicles.Vehicle): boolean
			return a.order < b.order
		end)
		for _, v in sorted do
			table.insert(GARAGE, {
				v = v,
				owned = false,
				trackOk = false,
				findable = false,
				itemId = if v.pass then nil else Catalog.vehicleItemId(v.id),
				hint = "",
				status = "",
				statusColor = C.SubText,
				tag = "",
				isNew = false,
				lap = if v.heli then "None" else Format.multiplier(v.lapMult),
			})
		end
	end

	local busyVehicle: string? = nil
	local assistsShown = "Standard"
	local gearboxShown = "Auto"

	-- Owned cars drive, Robux cars buy with Robux, and a cash car you don't own only says where
	-- its pad is: the garage never sells an upgrade. The car you sit in (the garage opens in a
	-- stopped car) reads KEEP DRIVING and just closes the tablet.
	function paintGarage(c: GarageCard)
		local e = c.entry
		if not e then
			return
		end
		local p = c.primary
		-- a Robux BUY face stays still (no idle shine): Robux is on offer, not in your face
		if e.owned and e.tag == "DRIVING" then
			setButton(p, busyVehicle == nil, "KEEP DRIVING", P.DRIVE_COLOR)
		elseif e.owned then
			setButton(p, e.trackOk and busyVehicle == nil, if busyVehicle == e.v.id then "..." else "DRIVE", P.DRIVE_COLOR)
		elseif e.v.pass then
			setRobux(p, robuxPrice(e.v.pass), "BUY")
		else
			setButton(p, false, if e.findable then "FIND ITS PAD" else "LOCKED", P.GHOST)
		end
	end

	local function bindGarage(c: GarageCard, e: GarageEntry)
		c.entry = e
		local v = e.v
		local color = CLASS_COLOR[v.class] or C.SubText
		-- Robux cars are never dimmed: they can always be bought
		local dim = not e.owned and v.pass == nil
		local w = c.root.Size.X.Offset
		local headColor = if dim then C.Disabled else color
		local tagged = e.tag ~= ""
		c.head.BackgroundColor3 = headColor
		c.root.BackgroundColor3 = if dim then P.CARD_LOCKED else P.CARD
		c.edge.Color = if tagged then C.Yellow else C.Outline
		c.class.Text = string.upper(Vehicles.className(v))
		c.tagBox.Visible = tagged
		c.tag.Text = e.tag
		c.order.Visible = not tagged and not e.isNew -- the NEW ribbon sits over that corner
		c.order.Text = if v.pass then "" else string.format("%02d", v.order)
		c.name.Text = v.name
		fitTitle(c.name, 26, 18, w - 28)
		c.name.TextColor3 = if dim then C.SubText else C.Text
		c.blurb.Text = v.blurb
		c.speed.Text = kmh(v.vmax) .. " km/h"
		c.classValue.Text = Vehicles.className(v)
		fitTitle(c.classValue, 20, 14, (w - 28) / 3 - 6) -- "Grand Prix" and "Helicopter" are the longest
		c.lap.Text = e.lap
		c.speedFill.BackgroundColor3 = if dim then C.Disabled else color
		setFill(c.speedFill, v.vmax / MAX_VMAX)
		c.status.Text = e.status
		c.status.TextColor3 = e.statusColor
		c.ribbon.Visible = v.pass ~= nil and not e.owned
		c.newRibbon.Visible = e.isNew
		paintGarage(c)
	end

	local function driveVehicle(e: GarageEntry)
		if busyVehicle then
			return
		end
		busyVehicle = e.v.id
		repaintAfford()
		request("SpawnVehicle", function(ok: boolean, msg: string?)
			busyVehicle = nil
			if ok then
				closeTablet()
				if msg then
					notify(msg, "Good")
				end
			else
				flash(msg or "Couldn't get the car out", "Bad")
				repaintAfford()
			end
		end, e.v.id)
	end

	local function onGaragePrimary(c: GarageCard)
		local e = c.entry
		if not e then
			return
		end
		if e.owned then
			if player:GetAttribute("Vehicle") == e.v.id then
				closeTablet() -- already in it: a SpawnVehicle would only put it back on the grid
			elseif not e.trackOk then
				local tier = trackTier()
				if Vehicles.tooBigFor(e.v, tier) then
					flash(("The %s is too big for the %s: it's back once you build the %s"):format(e.v.name, trackName(tier), trackName(tier + 1)), "Info")
				else
					flash(("The %s needs the %s on your plot"):format(e.v.name, trackName(e.v.minTrackTier)), "Info")
				end
			elseif busyVehicle == nil then
				driveVehicle(e)
			end
		elseif e.v.pass then
			promptRobux(e.v.pass)
		else
			flash(e.hint, "Info")
		end
	end

	local function makeGarageCard(g: Grid): GarageCard
		local root, head, class = card(g.scroller, "Vehicle", C.Disabled, "")
		if not head or not class then
			error("garage cards have a header strip")
		end
		local edge = root:FindFirstChild("Edge")
		if not edge or not edge:IsA("UIStroke") then
			error("garage cards have an outline")
		end
		root.Size = UDim2.fromOffset(g.cellW, g.cellH)
		root.Visible = false
		local ref: { card: GarageCard? } = { card = nil }
		local primary = button(root, "Primary", "DRIVE", P.DRIVE_COLOR, function()
			local c = ref.card
			if c then
				onGaragePrimary(c)
			end
		end)
		primary.RichText = true -- Robux cars show the glyph price
		primary.Position = U.BTN_LEFT_POS
		primary.Size = U.BTN_FULL
		local order = txt(head, "Order", "", Kit.Fonts.Number, 20, C.Text, UDim2.new(1, -14, 0, 0), UDim2.fromOffset(60, L.HEAD_H), Enum.TextXAlignment.Right)
		order.AnchorPoint = Vector2.new(1, 0)
		order.ZIndex = 3
		-- "DRIVING" / "LAST DRIVEN" chip where the ladder number sits
		local tagBox = Kit.frame({ Name = "Tag", Color = C.Carbon, Radius = 8, AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 5), Size = UDim2.fromOffset(TAG_W, 24), ZIndex = 3, Parent = head })
		Kit.stroke(tagBox, C.Outline, 2, 0)
		local tag = txt(tagBox, "Text", "", Kit.Fonts.Title, 15, C.Yellow, UDim2.new(), UDim2.fromScale(1, 1), Enum.TextXAlignment.Center)
		tag.ZIndex = 4
		tagBox.Visible = false
		local blurb = para(root, "Blurb", 15, C.SubText, UDim2.fromOffset(14, 74), UDim2.new(1, -28, 0, 38))
		local stats = Instance.new("Frame")
		stats.Name = "Stats"
		stats.BackgroundTransparency = 1
		stats.Position = UDim2.fromOffset(14, 114)
		stats.Size = UDim2.new(1, -28, 0, 46)
		stats.Parent = root
		local function stat(i: number, name: string, text: string): TextLabel
			local x = UDim.new((i - 1) / 3, 0)
			caption(stats, name, text, UDim2.new(x, UDim.new(0, 0)), UDim2.new(1 / 3, -6, 0, 18))
			return txt(stats, name .. "Value", "", Kit.Fonts.Number, 20, C.Text, UDim2.new(x, UDim.new(0, 18)), UDim2.new(1 / 3, -6, 0, 26))
		end
		local speed = stat(1, "Speed", "Top speed")
		local classValue = stat(2, "Class", "Class")
		local lap = stat(3, "LapCash", "Lap cash")
		local _, speedFill = meter(root, "SpeedBar", UDim2.fromOffset(14, 162), UDim2.new(1, -28, 0, 10), C.SubText)
		local ribbon = Kit.ribbon(root, "EXCLUSIVE", C.Purple, { Corner = "TopRight", TextSize = 16, Attention = "none" })
		ribbon.Position = UDim2.new(1, 8, 0, -10) -- stays inside the 12 px gap above the card
		ribbon.Visible = false
		local newRibbon = Kit.ribbon(root, "NEW", C.Red, { Name = "NewRibbon", Corner = "TopRight", TextSize = 16 })
		newRibbon.Position = UDim2.new(1, 8, 0, -10)
		newRibbon.Visible = false
		local c: GarageCard = {
			root = root,
			ver = -1,
			entry = nil,
			edge = edge,
			head = head,
			class = class,
			order = order,
			tagBox = tagBox,
			tag = tag,
			name = txt(root, "Name", "", Kit.Fonts.Title, 26, C.Text, UDim2.fromOffset(14, 42), UDim2.new(1, -28, 0, 30)),
			blurb = blurb,
			speed = speed,
			classValue = classValue,
			lap = lap,
			speedFill = speedFill,
			status = caption(root, "Status", "", UDim2.fromOffset(14, 176), UDim2.new(1, -28, 0, 20)),
			primary = primary,
			ribbon = ribbon,
			newRibbon = newRibbon,
		}
		ref.card = c
		return c
	end

	-- YOUR GARAGE: the cars you own in ladder order, then the next cash car up the ladder as a
	-- locked card (its pad sells it). ROBUX CARS: the pass cars, owned or not.
	function rebuildGarage()
		local owned = ownedSet()
		local passes = tbl(State.data.passes)
		local rb = rebirthCount()
		local d = derivedNow()
		local tier = trackTier()
		local best = str(d.bestVehicle)
		local driving = str(player:GetAttribute("Vehicle"))
		-- the fastest owned ground vehicle: the race car picker suggests it
		local raceCar: string? = nil
		local raceVmax = -1
		for _, e in GARAGE do
			local v = e.v
			e.owned = if v.pass then passes[v.pass] == true else (e.itemId ~= nil and owned[e.itemId] ~= nil and owned[e.itemId] ~= false)
			if e.owned and not v.flying and v.vmax > raceVmax then
				raceCar, raceVmax = v.id, v.vmax
			end
		end
		local earnedCount, earnedOwned, passCount, passOwned = 0, 0, 0, 0
		table.clear(garItems)
		table.clear(garSections)
		local mine: { GarageEntry } = {}
		local exclusive: { GarageEntry } = {}
		local nextCar: GarageEntry? = nil
		for _, e in GARAGE do
			local v = e.v
			e.trackOk = Vehicles.allowedOn(v, tier) or (v.flying == true and not Vehicles.tooBigFor(v, tier))
			e.findable = false
			e.hint = ""
			e.tag = ""
			e.isNew = e.owned and newVehicles[v.id] == true
			if v.heli then
				e.lap = "None" -- the helicopter never laps for cash (Laps.subject leaves it out)
			elseif v.lapMult == 0 then
				-- Robux cars earn like the owner's best earned car (the section header says so)
				e.lap = Format.multiplier(Progress.lapMult(v.id, d :: any))
			end
			if e.owned then
				if v.id == driving then
					e.tag = "DRIVING"
				elseif v.id == lastDriven then
					e.tag = "LAST DRIVEN"
				end
				local tags = if e.isNew then "New" else "Owned"
				if v.id == raceCar then
					tags ..= " · Fastest"
				end
				if v.id == best then
					tags ..= " · Top earner"
				end
				if not e.trackOk then
					tags ..= if Vehicles.tooBigFor(v, tier) then " · Too big for the " .. trackName(tier) else " · Needs the " .. trackName(v.minTrackTier)
				end
				e.status, e.statusColor = tags, C.Cash
			elseif v.pass then
				e.status, e.statusColor = "Robux exclusive", C.White
			elseif nextCar == nil and e.itemId then
				nextCar = e
				local item = Catalog.ById[e.itemId]
				local ok, why = Progress.available(owned, rb, e.itemId)
				local gated = item ~= nil and item.rebirth > rb
				if not ok and item and not gated then
					-- name a missing car the way its garage card does ("Carbon Sprint", not the shop item)
					for _, req in item.requires do
						local reqItem = Catalog.ById[req]
						if not owned[req] and reqItem then
							local reqCar = if reqItem.effects.vehicle then Vehicles.ById[reqItem.effects.vehicle] else nil
							if reqCar then
								why = "Requires " .. reqCar.name
							end
							break
						end
					end
				end
				e.findable = ok
				if ok then
					e.status, e.statusColor = "Find its pad in your paddock", C.Yellow
					e.hint = if item
						then ("The %s is %s on its pad in your paddock. Walk round and find it."):format(v.name, Format.cash(item.price))
						else ("The %s is sold on its pad in your paddock."):format(v.name)
				else
					e.status = why or "Locked"
					e.statusColor = if gated then C.Gold else C.SubText
					e.hint = e.status
				end
			end
			if v.pass then
				passCount += 1
				passOwned += if e.owned then 1 else 0
				table.insert(exclusive, e)
			else
				earnedCount += 1
				if e.owned then
					earnedOwned += 1
					table.insert(mine, e)
				end
			end
		end
		if nextCar then
			table.insert(mine, nextCar)
		end
		local mineSub = if earnedOwned > 0 then ("%d of %d owned"):format(earnedOwned, earnedCount) else "Nothing yet, you're on foot"
		addSection(garItems, garSections, "Garage", "YOUR GARAGE", teamColor(), mine, mineSub)
		addSection(garItems, garSections, "Exclusives", "ROBUX CARS", P.EXCLUSIVE, exclusive, ("%d of %d owned, earn like your best car"):format(passOwned, passCount))
	end

	local function serverAssists(): string
		local a = str(player:GetAttribute("Assists")) or str(tbl(State.data.settings).assists)
		return if a and ASSIST_TEXT[a] then a else "Standard"
	end

	function refreshSettings(animate: boolean)
		local st = gar.settings
		if not assistsPending then
			assistsShown = serverAssists()
		end
		if not gearboxDirty then
			local gb = str(player:GetAttribute("Gearbox")) or str(tbl(State.data.settings).gearbox)
			gearboxShown = if gb == "Manual" then "Manual" else "Auto"
		end
		local full = assistsShown == "Full"
		st.gearbox.locked.Manual = full
		segSet(st.assists, assistsShown, animate)
		st.gearbox.value = if full then "Auto" else gearboxShown
		segPaint(st.gearbox, animate)
		st.desc.Text = ASSIST_TEXT[assistsShown] or ""
	end

	local function pickAssists(level: string)
		if assistsPending or level == assistsShown then
			return
		end
		assistsShown = level
		assistsPending = true
		refreshSettings(true)
		local gearbox = if level == "Full" then "Auto" else gearboxShown -- Full always drives an automatic
		request("SetAssists", function(ok: boolean, msg: string?)
			assistsPending = false
			if ok then
				gearboxDirty = false
				flash("Assists: " .. level, "Good")
			else
				flash(msg or "Couldn't change the assists", "Bad")
			end
			refreshSettings(true)
		end, level, gearbox)
	end

	local function pickGearbox(mode: string)
		if assistsShown == "Full" and mode == "Manual" then
			flash("Full assists always use the automatic gearbox. Pick Standard or Pro for manual.", "Info")
			return
		end
		if mode == gearboxShown then
			return
		end
		gearboxShown = mode
		gearboxDirty = true -- saved with the next SetAssists call (sent when the tablet closes)
		player:SetAttribute("Gearbox", mode)
		refreshSettings(true)
		-- the input in use, as DriveHud's hints pick it (a PC always has a keyboard, a touchscreen
		-- laptop drives with the GEAR + and GEAR - buttons)
		local last = UserInputService:GetLastInputType()
		local touchOnly = UserInputService.TouchEnabled
			and not UserInputService.KeyboardEnabled
			and not UserInputService.GamepadEnabled
		local hint = if last == Enum.UserInputType.Touch or touchOnly
			then "shift with the + and - buttons"
			elseif string.find(last.Name, "Gamepad", 1, true) ~= nil then "right and left bumpers to shift"
			else "Left Shift / Left Control to shift"
		flash(if mode == "Manual" then ("Gearbox: Manual (%s)"):format(hint) else "Gearbox: Automatic", "Good")
	end

	-- Saves a gearbox change by riding along with a SetAssists call (sent when the tablet closes).
	-- One retry covers the server's short assists cooldown.
	function saveGearbox(attempt: number)
		gearboxDirty = false
		request("SetAssists", function(ok: boolean)
			if not ok and attempt < 2 and not gearboxDirty and not assistsPending then
				task.delay(0.5, saveGearbox, attempt + 1)
			end
		end, assistsShown, if assistsShown == "Full" then "Auto" else gearboxShown)
	end

	local function buildSettings(top: Frame): SettingsUi
		local root = card(top, "Settings", nil, "DRIVING")
		root.Size = UDim2.new(1, 0, 0, 180)
		local assistsCaption = txt(root, "AssistsCaption", "Assists", Kit.Fonts.Title, 18, C.Text, UDim2.fromOffset(18, 46), UDim2.fromOffset(200, 22))
		local gearboxCaption = txt(root, "GearboxCaption", "Gearbox", Kit.Fonts.Title, 18, C.Text, UDim2.fromOffset(420, 46), UDim2.fromOffset(200, 22))
		local assists = segmented(root, "Assists", { "Full", "Standard", "Pro" }, { "FULL", "STANDARD", "PRO" }, pickAssists)
		local gearbox = segmented(root, "Gearbox", { "Auto", "Manual" }, { "AUTOMATIC", "MANUAL" }, pickGearbox)
		local desc = para(root, "Desc", 16, C.SubText, UDim2.fromOffset(18, 136), UDim2.new(1, -36, 0, 42))
		return { root = root, assistsCaption = assistsCaption, gearboxCaption = gearboxCaption, assists = assists, gearbox = gearbox, desc = desc }
	end

	-- Big green Robux tiles: icon tile, pass name, one line, a white price pill and a ribbon on the
	-- headline ones, all still (Robux on offer, not in your face). A tap opens the Roblox prompt.
	local function buildStrip(top: Frame): (Frame, { PassTile })
		local strip = Instance.new("Frame")
		strip.Name = "RobuxStrip"
		strip.BackgroundTransparency = 1
		strip.Parent = top
		local tiles: { PassTile } = {}
		for i, spec in STRIP_PASSES do
			local key = spec.key
			local root = Kit.button({
				Name = key,
				Text = "",
				Color = C.Robux,
				Size = UDim2.fromOffset(L.STRIP_TILE_MIN, L.STRIP_H),
				Radius = 14,
				LayoutOrder = i,
				OnClick = function()
					promptRobux(key)
				end,
				Parent = strip,
			})
			-- children sit on the face above the 6 px lip: 58 px tall
			local iconBox = Kit.frame({ Name = "Icon", Color = C.Yellow, Radius = 10, Position = UDim2.fromOffset(10, 7), Size = UDim2.fromOffset(44, 44), ZIndex = 3, Parent = root })
			Kit.stroke(iconBox, C.Outline, 2, 0)
			Kit.bevel(iconBox, 4)
			local icon = txt(iconBox, "Text", spec.icon, Kit.Fonts.Title, if #spec.icon <= 2 then 24 else 18, C.Text, UDim2.new(), UDim2.new(1, 0, 1, -4), Enum.TextXAlignment.Center)
			icon.ZIndex = 4
			local title = txt(root, "Title", spec.title, Kit.Fonts.Title, 22, C.Text, UDim2.fromOffset(64, 4), UDim2.fromOffset(120, 28))
			title.ZIndex = 3
			local sub = txt(root, "Sub", spec.sub, Kit.Fonts.Body, 15, C.Text, UDim2.fromOffset(64, 32), UDim2.fromOffset(120, 20))
			sub.ZIndex = 3
			local pill = Kit.robuxPill(root, "...", {
				Name = "Price",
				Height = 36,
				TextSize = 20,
				MinWidth = 84,
				Color = C.White,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -10, 0, 11),
				ZIndex = 3,
				Attention = "none",
			})
			local ribbon = spec.ribbon
			if ribbon then
				-- Robux tiles stay still: no pulse, hop or shine
				local r = Kit.ribbon(root, ribbon, spec.ribbonColor, { Corner = "TopRight", TextSize = 15, Attention = "none" })
				-- perched on the top edge and inside the right end, so it never covers the price pill
				-- or runs past the card
				r.Position = UDim2.new(1, -10, 0, -(r.Size.Y.Offset - L.RIBBON_DIP))
			end
			tiles[i] = { root = root, key = key, title = title, sub = sub, pill = pill }
		end
		return strip, tiles
	end

	function buildGarage(content: Frame): GarageUi
		local page = Instance.new("Frame")
		page.Name = "Garage"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local grid = newGrid(page, L.CAR_CARD_W, L.CAR_CARD_H, makeGarageCard, bindGarage :: any)
		local strip, tiles = buildStrip(grid.top)
		return { page = page, grid = grid, settings = buildSettings(grid.top), strip = strip, tiles = tiles }
	end

	-- Lays the pass strip out `w` wide: the passes not owned yet, as many as fit one row, sharing
	-- it evenly. Returns the height it takes at the top of the garage (0 once all are owned).
	local function layoutStrip(w: number): number
		local cols = math.max(1, math.floor((w + GAP) / (L.STRIP_TILE_MIN + GAP)))
		local shown: { PassTile } = {}
		for _, t in gar.tiles do
			local want = #shown < cols and ShopConfig.PassByKey[t.key] ~= nil and not ownsPass(t.key)
			t.root.Visible = want
			if want then
				table.insert(shown, t)
			end
		end
		local n = #shown
		gar.strip.Visible = n > 0
		if n == 0 then
			return 0
		end
		local tileW = math.floor((w - (n - 1) * GAP) / n)
		for i, t in shown do
			t.root.Position = UDim2.fromOffset((i - 1) * (tileW + GAP), 0)
			t.root.Size = UDim2.fromOffset(tileW, L.STRIP_H)
			-- the name and its line get the room the price pill leaves
			local textW = math.max(60, tileW - 64 - t.pill.root.Size.X.Offset - 18)
			t.title.Size = UDim2.fromOffset(textW, 28)
			t.sub.Size = UDim2.fromOffset(textW, 20)
			fitTitle(t.title, 22, 16, textW)
		end
		gar.strip.Position = UDim2.fromOffset(0, L.RIBBON_ROOM)
		gar.strip.Size = UDim2.fromOffset(w, L.STRIP_H)
		return L.RIBBON_ROOM + L.STRIP_H + GAP
	end

	-- Live prices on the pass tiles, and the strip relaid when a pass was bought.
	function refreshStrip()
		if not gar then
			return
		end
		for _, t in gar.tiles do
			t.pill.setPrice(robuxPrice(t.key))
		end
		if garW > 0 then
			layoutGarage(garW, garH)
		end
	end

	function layoutGarage(w: number, h: number)
		garW, garH = w, h
		local st = gar.settings
		local stripH = layoutStrip(w)
		local inner = w - 36
		local side = inner >= 600
		local assistsW = if side then math.min(372, math.floor(inner * 0.6) - 16) else inner
		local gearboxW = if side then math.min(240, inner - assistsW - 32) else math.min(inner, 320)
		segLayout(st.assists, assistsW)
		segLayout(st.gearbox, gearboxW)
		local captionY = L.HEAD_H + 3 + 8
		local segY = captionY + 26
		st.assistsCaption.Position = UDim2.fromOffset(18, captionY)
		st.assists.root.Position = UDim2.fromOffset(18, segY)
		local gx = if side then 18 + assistsW + 32 else 18
		local gy = if side then segY else segY + TOUCH + 36
		st.gearboxCaption.Position = UDim2.fromOffset(gx, gy - 26)
		st.gearbox.root.Position = UDim2.fromOffset(gx, gy)
		-- short screens drop the assist description so the cars start higher up
		local showDesc = h >= L.SHORT_H
		local descY = gy + TOUCH + 10
		local descH = if side then 42 else 62 -- the Full description needs three lines on phones
		st.desc.Visible = showDesc
		st.desc.Position = UDim2.fromOffset(18, descY)
		st.desc.Size = UDim2.new(1, -36, 0, descH)
		local cardH = if showDesc then descY + descH + 8 else gy + TOUCH + 16
		st.root.Position = UDim2.fromOffset(0, stripH)
		st.root.Size = UDim2.new(1, 0, 0, cardH)
		local topH = stripH + cardH
		gar.grid.minTotal = topH + 200
		gridResize(gar.grid, w, h, topH)
	end
end

-- UI/Tablet builds the page once (buildShell) and keeps it too, says which car was sat in, and
-- saves a gearbox change on close.
local function buildGaragePage(content: Frame): GarageUi
	gar = buildGarage(content)
	return gar
end

local function setLastDriven(id: string)
	lastDriven = id
end

local function gearboxUnsaved(): boolean
	return gearboxDirty and not assistsPending
end

function Garage.bind(t: {
	closeTablet: () -> (),
	repaintAfford: () -> (),
	flash: (string, string?) -> (),
	request: (string, (boolean, string?) -> (), ...any) -> (),
	notify: (string, string) -> (),
	robuxPrice: (string) -> string,
	promptRobux: (string) -> (),
	ownsPass: (string) -> boolean,
})
	closeTablet = t.closeTablet
	repaintAfford = t.repaintAfford
	flash = t.flash
	request = t.request
	notify = t.notify
	robuxPrice = t.robuxPrice
	promptRobux = t.promptRobux
	ownsPass = t.ownsPass
end

Garage.garItems = garItems
Garage.garSections = garSections
Garage.newVehicles = newVehicles
Garage.unseenVehicles = unseenVehicles
Garage.paintGarage = paintGarage
Garage.rebuildGarage = rebuildGarage
Garage.refreshSettings = refreshSettings
Garage.saveGearbox = saveGearbox
Garage.layoutGarage = layoutGarage
Garage.refreshStrip = refreshStrip
Garage.buildGaragePage = buildGaragePage
Garage.setLastDriven = setLastDriven
Garage.gearboxUnsaved = gearboxUnsaved

return Garage
