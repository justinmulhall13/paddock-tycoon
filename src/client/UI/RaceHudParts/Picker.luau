--!strict
-- The race HUD's car picker (split out of UI/RaceHud, which requires it): the panel that enters a
-- Grand Prix with one of your cars (or a Robux car's pass), its cards, list and focus, and its
-- open / close.
local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local GuiService = game:GetService("GuiService")
local ContextActionService = game:GetService("ContextActionService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Races = require(Shared.Config.Races)
local Vehicles = require(Shared.Config.Vehicles)
local Kit = require(script.Parent.Parent.Kit)
local player = Players.LocalPlayer
local C = Kit.Colors
local Layout = require(script.Parent.Layout)
local Paint = Layout.Paint
local TOUCH_SCALE = Layout.TOUCH_SCALE
local TOUCH_TARGET = Layout.TOUCH_TARGET
local Body = Layout.Body
local PICK_W = Layout.PICK_W
local PICK_HEAD_H = Layout.PICK_HEAD_H
local PICK_INFO_H = Layout.PICK_INFO_H
local PICK_CARD_H = Layout.PICK_CARD_H
local PICK_CARD_GAP = Layout.PICK_CARD_GAP
local PICK_INSET = Layout.PICK_INSET
local PICK_SIDE = Layout.PICK_SIDE
local PICK_ROWS = Layout.PICK_ROWS
local PICK_EMPTY_H = Layout.PICK_EMPTY_H
local PICK_FOOT_GAP = Layout.PICK_FOOT_GAP
local PICK_FOOT_H = Layout.PICK_FOOT_H
local PICK_PAD = Layout.PICK_PAD
local PICK_TOP = Layout.PICK_TOP
local PICK_NOTE_SHOW = Layout.PICK_NOTE_SHOW
local PANEL_NAME = Layout.PANEL_NAME
local Helpers = require(script.Parent.Helpers)
local num = Helpers.num
local str = Helpers.str
local clockText = Helpers.clockText
local setText = Helpers.setText
local serverNow = Helpers.serverNow
local raceState = Helpers.raceState
local entered = Helpers.entered
local ownedGround = Helpers.ownedGround
local kmh = Helpers.kmh
local shownState = Helpers.shownState
local setShown = Helpers.setShown
local Robux = Helpers.Robux
local Builders = require(script.Parent.Build)
local even = Builders.even
local label = Builders.label
local edge = Builders.edge
local pill = Builders.pill
type PickCard = Builders.PickCard
type PickLook = Builders.PickLook
type PickerUi = Builders.PickerUi
type Ui = Builders.Ui

local RaceHudPicker = {}

-- RaceHud's own functions, handed over by UI/RaceHud (RaceHudPicker.bind) once it has loaded.
local seated: () -> boolean
local currentUi: () -> Ui?
local buttonCooling: (number) -> boolean
local startButtonCooldown: (number) -> ()
local viewFit: (Ui) -> (number, Vector2, boolean)
local floorButton: (TextButton, number, boolean, number) -> ()
local floorText: (TextLabel, number, boolean, number) -> ()
local invoke: (string, ...any) -> (boolean, string?)
local eventLine: () -> string

------------------------------------------------------------------------------------------------
-- Car picker

-- Picker state in one table: this module sits near Luau's 200-register limit for top-level locals.
local Picker: {
	open: boolean,
	busy: string?, -- the car whose JoinRace is in flight
	-- The server's last answer (id = the car it accepted, nil = withdrawn), trusted for a moment
	-- because RaceEntered / RaceVehicle can replicate a little after the invoke returns.
	answer: { id: string?, untilAt: number }?,
	note: { text: string, color: Color3, untilAt: number }?,
	key: string, -- what the cards last showed: repaint only on a change
	count: number, -- cars at the last fit
	cardH: number,
	fitLap: boolean, -- the lap panel was on screen at the last fit
} = {
	open = false,
	busy = nil,
	answer = nil,
	note = nil,
	key = "",
	count = -1,
	cardH = PICK_CARD_H,
	fitLap = false,
}
local lastPickerSecond = -1

local function setPickerNote(text: string, color: Color3)
	Picker.note = { text = text, color = color, untilAt = os.clock() + PICK_NOTE_SHOW }
end

-- The car this player is entered with, or nil when not entered.
local function pickerChoice(): string?
	local answer = Picker.answer
	if answer then
		if os.clock() < answer.untilAt then
			return answer.id
		end
		Picker.answer = nil
	end
	return if entered() then str(player:GetAttribute("RaceVehicle")) else nil
end

-- The footer line sits between the left button (WITHDRAW once entered, else the small Race Day
-- button) and the big ENTER RACE / READY button, all of which the touch floor can widen.
local function layoutPickerFooter(p: PickerUi)
	local w = PICK_W - 2 * PICK_SIDE
	local left = if p.withdraw.Visible then p.withdraw elseif p.boost.Visible then p.boost else nil
	local x = if left then left.Size.X.Offset + 12 else 0
	local right = if p.enter.Visible then p.enter.Size.X.Offset + 12 else 0
	p.note.Position = UDim2.fromOffset(x, 0)
	p.note.Size = UDim2.fromOffset(math.max(40, w - x - right), PICK_FOOT_H)
end

-- Centred (whole pixels) in the room below the top stack's lap panel and clear of the timing tower
-- (both are normally hidden while entries are open, the tower always: it only shows once racing).
-- On touch screens the card keeps the 0.75 floor on foot, its cars and the header's X reach the
-- 44 px target, and a short screen shows fewer rows (the list scrolls) rather than running off
-- the bottom.
local function fitPicker(u: Ui, s: number, area: Vector2, touch: boolean)
	local p = u.picker
	local scale = if touch and not seated() then math.max(s, TOUCH_SCALE) else s
	local side = 16
	local tower = u.tower.root
	if tower.Visible then
		side = math.max(side, tower.AbsolutePosition.X - u.gui.AbsolutePosition.X + tower.AbsoluteSize.X + 8)
	end
	scale = math.max(0.3, math.min(scale, (area.X - 2 * side) / PICK_W))
	Picker.fitLap = shownState[u.lap.root] == true
	local top = PICK_TOP
	if Picker.fitLap then
		top += math.ceil(u.lap.root.Size.Y.Offset * u.stackScale.Scale) + 8
	end
	local room = area.Y - top - 16
	local cardH = if touch then even(math.max(PICK_CARD_H, math.ceil(TOUCH_TARGET / scale))) else PICK_CARD_H
	local n = math.max(0, Picker.count)
	local function listHeight(rows: number): number
		return if n == 0 then PICK_EMPTY_H else rows * (cardH + PICK_CARD_GAP) - PICK_CARD_GAP
	end
	local function height(rows: number): number
		return even(Body.PICK_LIST_Y + listHeight(rows) + PICK_FOOT_GAP + PICK_FOOT_H + PICK_PAD)
	end
	local rows = math.clamp(n, 1, PICK_ROWS)
	while rows > 1 and height(rows) * scale > room do
		rows -= 1
	end
	local h = height(rows)
	if h * scale > room then
		scale = math.max(0.3, room / h) -- not even one row fits at the floor: shrink
	end
	Picker.cardH = cardH
	p.scale.Scale = scale
	p.holder.Size = UDim2.fromOffset(PICK_W, h)
	p.holder.Position = UDim2.fromOffset(math.floor((area.X - PICK_W * scale) / 2), math.floor(top + math.max(0, (room - h * scale) / 2)))
	local listH = listHeight(rows)
	p.list.Size = UDim2.fromOffset(PICK_W - 2 * (PICK_SIDE - PICK_INSET), listH + 2 * PICK_INSET)
	p.footer.Position = UDim2.fromOffset(PICK_SIDE, Body.PICK_LIST_Y + listH + PICK_FOOT_GAP)
	for _, c in p.cards do
		c.root.Size = UDim2.new(1, 0, 0, cardH)
		floorText(c.name, scale, touch, 26)
		floorText(c.class, scale, touch, 20)
		floorText(c.speed, scale, touch, 26)
		floorText(c.tagText, scale, touch, 26)
	end
	floorText(p.caption, scale, touch, PICK_INFO_H)
	floorText(p.countCaption, scale, touch, 20)
	floorText(p.empty, scale, touch, 24)
	floorText(p.note, scale, touch, 18)
	floorButton(p.withdraw, scale, touch, PICK_FOOT_H)
	floorButton(p.enter, scale, touch, PICK_FOOT_H)
	floorButton(p.boost, scale, touch, PICK_FOOT_H)
	-- the header's red X: 42 px, on touch up to the target where the header has room
	local x = if touch then even(math.clamp(math.ceil(TOUCH_TARGET / scale), PICK_HEAD_H - 14, PICK_HEAD_H - 4)) else PICK_HEAD_H - 14
	p.close.Size = UDim2.fromOffset(x, x)
	p.close.Position = UDim2.new(1, -8, 0, (PICK_HEAD_H - x) // 2)
	layoutPickerFooter(p)
end

local function paintCard(c: PickCard)
	local look = c.look
	local selected = look == "Selected"
	local robux = look == "Robux"
	c.root.BackgroundColor3 = if selected then Paint.PICK_SELECTED elseif c.hover then Paint.PICK_HOVER else Paint.ROW_BG
	-- a Robux car keeps the plain outline: a green one read like the SELECTED card
	c.stroke.Color = if selected then C.Green elseif look == "Suggested" then C.Yellow else C.Outline
	c.tag.Visible = look ~= "None"
	if selected then
		c.tag.BackgroundColor3 = C.Green
		c.tagText.TextColor3 = C.Ink
		setText(c.tagText, "SELECTED")
	elseif look == "Suggested" then
		c.tag.BackgroundColor3 = C.Yellow
		c.tagText.TextColor3 = C.Ink
		setText(c.tagText, "FASTEST")
	elseif look == "Busy" then
		c.tag.BackgroundColor3 = C.PanelLight
		c.tagText.TextColor3 = C.Text
		setText(c.tagText, "...")
	elseif robux then
		c.tag.BackgroundColor3 = Paint.ROBUX_TAG
		c.tagText.TextColor3 = C.Text
		setText(c.tagText, Kit.robuxRich(c.price))
	end
	-- the Robux price is a plain, still tag (no shine, like the Shop and Offers)
end

local onPickCar: (string) -> ()
local onRobuxCar: (string) -> ()

-- One car: the whole card is the button. Its text hangs off the card's vertical centre, so a card
-- grown to the touch target stays balanced.
local function makePickCard(p: PickerUi, index: number): PickCard
	local root = Instance.new("TextButton")
	root.Name = "Car" .. index
	root.Text = ""
	root.AutoButtonColor = false
	root.BackgroundColor3 = Paint.ROW_BG
	root.BorderSizePixel = 0
	root.Size = UDim2.new(1, 0, 0, Picker.cardH)
	root.LayoutOrder = index
	root.ZIndex = 3
	Kit.corner(root, 12)
	local stroke = edge(root, 3)
	local name = label(root, "Name", "", 16, 0, 200, 28, Kit.Fonts.Title, 20)
	name.Position = UDim2.new(0, 16, 0.5, -26)
	name.Size = UDim2.new(1, -280, 0, 28)
	name.TextTruncate = Enum.TextTruncate.AtEnd
	local class = label(root, "Class", "", 16, 0, 200, 20, Kit.Fonts.Body, 16, C.Text)
	class.Position = UDim2.new(0, 16, 0.5, 4)
	class.Size = UDim2.new(1, -280, 0, 20)
	-- the top speed alone, centred (km/h already says what it is: no TOP SPEED caption)
	local speed = label(root, "Speed", "", 0, 0, 120, 28, Kit.Fonts.Number, 22, C.Text, Enum.TextXAlignment.Right)
	speed.AnchorPoint = Vector2.new(1, 0.5)
	speed.Position = UDim2.new(1, -140, 0.5, 0)
	local tag, tagText = pill(root, "Tag", 0, 0, 116, 32, "", C.Green, C.Ink)
	tag.AnchorPoint = Vector2.new(1, 0.5)
	tag.Position = UDim2.new(1, -12, 0.5, 0)
	tag.Visible = false
	local c: PickCard = {
		root = root,
		stroke = stroke,
		name = name,
		class = class,
		speed = speed,
		tag = tag,
		tagText = tagText,
		id = nil,
		pass = nil,
		price = nil,
		look = "None",
		hover = false,
	}
	-- hover only with a mouse: a tap fires MouseEnter without a matching MouseLeave
	root.MouseEnter:Connect(function()
		c.hover = not UserInputService.TouchEnabled
		paintCard(c)
	end)
	root.MouseLeave:Connect(function()
		c.hover = false
		paintCard(c)
	end)
	root.Activated:Connect(function()
		local pass = c.pass
		local id = c.id
		if pass then
			Kit.playClick()
			onRobuxCar(pass)
		elseif id then
			Kit.playClick()
			onPickCar(id)
		end
	end)
	root.Parent = p.list
	p.cards[index] = c
	return c
end

local function lookFor(id: string, chosen: string?, suggested: string?): PickLook
	if Picker.busy == id then
		return "Busy"
	elseif chosen == id then
		return "Selected"
	elseif suggested == id then
		return "Suggested"
	end
	return "None"
end

-- Fill the cards, fastest first: the entered car SELECTED, otherwise the fastest FASTEST; then the
-- Robux cars the player doesn't own, with their price (a tap prompts the pass). Returns the
-- number of owned cars and the entered car.
local function paintPicker(u: Ui): (number, string?)
	local p = u.picker
	local cars = ownedGround()
	local chosen = pickerChoice()
	local owned: { [string]: boolean } = {}
	local ids: { string } = {}
	for _, v in cars do
		owned[v.id] = true
		table.insert(ids, v.id)
	end
	local extras = Robux.cars(owned)
	local prices: { number? } = {}
	for j, v in extras do
		local price = Robux.price(v.pass or "")
		prices[j] = price
		table.insert(ids, "$" .. v.id .. "=" .. tostring(price))
	end
	local boostText = "x3 PRIZE " .. Kit.robuxRich(Robux.price("RaceDay"))
	local key = table.concat(ids, ",") .. "|" .. (chosen or "") .. "|" .. (Picker.busy or "") .. "|" .. boostText
	if key == Picker.key then
		return #cars, chosen
	end
	Picker.key = key
	local suggested = if chosen == nil and cars[1] then cars[1].id else nil
	local made = false
	local function card(i: number, v: Vehicles.Vehicle): PickCard
		local c = p.cards[i]
		if not c then
			c = makePickCard(p, i)
			made = true
		end
		c.id = v.id
		c.root.Visible = true
		setText(c.name, v.name)
		setText(c.class, Vehicles.className(v))
		setText(c.speed, kmh(v.vmax) .. " km/h")
		return c
	end
	for i, v in cars do
		local c = card(i, v)
		c.pass = nil
		c.price = nil
		c.look = lookFor(v.id, chosen, suggested)
		paintCard(c)
	end
	for j, v in extras do
		local c = card(#cars + j, v)
		c.pass = v.pass
		c.price = prices[j]
		c.look = "Robux"
		paintCard(c)
	end
	local total = #cars + #extras
	for i = total + 1, #p.cards do
		local c = p.cards[i]
		c.root.Visible = false
		c.id = nil
		c.pass = nil
	end
	p.list.Visible = total > 0
	p.empty.Visible = total == 0
	p.withdraw.Visible = chosen ~= nil
	p.boost.Visible = chosen == nil
	p.enter.Visible = chosen ~= nil or #cars > 0
	local enterText = if chosen ~= nil then "READY" else "ENTER RACE"
	if p.enter.Text ~= enterText then
		p.enter.Text = enterText
	end
	if p.boost.Text ~= boostText then
		p.boost.Text = boostText
	end
	if made or total ~= Picker.count then
		Picker.count = total
		fitPicker(u, viewFit(u))
	else
		layoutPickerFooter(p)
	end
	return #cars, chosen
end

-- Gamepad B closes the picker, as it does every other panel (above DriveInput's High + 100).
local PICKER_CLOSE_ACTION = "PaddockPickerClose"
local closePicker: () -> ()

local function bindPickerClose(on: boolean)
	if on then
		ContextActionService:BindActionAtPriority(PICKER_CLOSE_ACTION, function(_, inputState: Enum.UserInputState)
			if inputState == Enum.UserInputState.Begin then
				closePicker()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value + 200, Enum.KeyCode.ButtonB)
	else
		ContextActionService:UnbindAction(PICKER_CLOSE_ACTION)
	end
end

function closePicker()
	Picker.open = false
	bindPickerClose(false)
	if player:GetAttribute("OpenPanel") == PANEL_NAME then
		player:SetAttribute("OpenPanel", nil)
	end
	local u = currentUi()
	if u then
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(u.picker.root) then
			GuiService.SelectedObject = nil
		end
		setShown(u.picker.root, false)
	end
end

-- 10 Hz while open: countdown, cards and the footer line. Entries closing closes it.
local function renderPicker(u: Ui, s: string, now: number)
	if not Picker.open then
		return
	end
	if s ~= Races.States.Open then
		closePicker()
		return
	end
	local p = u.picker
	setText(p.caption, eventLine())
	local at = num(workspace:GetAttribute("RaceAt"))
	local left = if at then math.max(0, at - Races.ENTRIES_CLOSE_LEAD - now) else 0 -- to entries closing
	local second = math.ceil(left)
	if second ~= lastPickerSecond then
		lastPickerSecond = second
		p.count.Text = clockText(left)
		p.count.TextColor3 = if left <= 10 then C.Yellow else C.Text
	end
	if (shownState[u.lap.root] == true) ~= Picker.fitLap then
		fitPicker(u, viewFit(u))
	end
	local count, chosen = paintPicker(u)
	-- the footer line: the last answer for a few seconds, else what a tap does
	local note = Picker.note
	if note and os.clock() > note.untilAt then
		Picker.note = nil
		note = nil
	end
	if note then
		setText(p.note, note.text)
		p.note.TextColor3 = note.color
	else
		-- once entered, a waiting Race Day boost is the news
		local boosted = chosen ~= nil and Robux.boosts() > 0
		local idle = if count == 0
			then (if p.empty.Visible then "" else "No car yet? Buy one on a pad.")
			elseif boosted then "Race Day ready: prize x3"
			elseif chosen then "Tap a car to switch"
			else "Or tap a car"
		setText(p.note, idle)
		p.note.TextColor3 = if boosted then C.Gold else C.SubText
	end
end

local function repaintPicker()
	local u = currentUi()
	if u then
		renderPicker(u, raceState(), serverNow())
	end
end

local function openPicker()
	local u = currentUi()
	if not u or raceState() ~= Races.States.Open then
		return
	end
	local opening = not Picker.open
	if opening then
		Picker.open = true
		Picker.key = ""
		lastPickerSecond = -1
		u.picker.list.CanvasPosition = Vector2.zero
		bindPickerClose(true)
	end
	player:SetAttribute("OpenPanel", PANEL_NAME) -- after Picker.open: our own listener ignores it
	repaintPicker()
	setShown(u.banner.root, false) -- the picker takes the banner's place until it closes
	setShown(u.picker.root, true)
	if opening and UserInputService.GamepadEnabled then
		-- a controller starts on your fastest car, or on the X with none (never on a Robux card,
		-- where a press meant for the list would open a purchase prompt)
		local first = u.picker.cards[1]
		local own = first ~= nil and first.root.Visible and first.pass == nil
		GuiService.SelectedObject = if own and first then first.root else u.picker.close
	end
end

function onPickCar(id: string)
	-- already racing this car, or a pick is on its way
	if Picker.busy or pickerChoice() == id then
		return
	end
	local now = os.clock()
	if buttonCooling(now) then
		return
	end
	startButtonCooldown(now)
	local switching = pickerChoice() ~= nil
	Picker.busy = id
	repaintPicker()
	task.spawn(function()
		local ok, msg = invoke("JoinRace", id)
		Picker.busy = nil
		if ok then
			Picker.answer = { id = id, untilAt = os.clock() + 2 }
			local v = Vehicles.ById[id]
			local fallback = if switching and v then "You'll race the " .. v.name else "You're in! Get ready for the grid."
			setPickerNote(msg or fallback, C.Green)
		else
			setPickerNote(msg or "Couldn't enter this race.", C.Yellow)
		end
		repaintPicker()
	end)
end

-- A Robux car's card: the Shop prompts its pass (once bought it joins the cars above).
function onRobuxCar(pass: string)
	local now = os.clock()
	if buttonCooling(now) then
		return
	end
	startButtonCooldown(now)
	if not Robux.prompt(pass) then
		setPickerNote("The shop isn't ready yet. Try again in a moment.", C.Yellow)
		repaintPicker()
	end
end

function RaceHudPicker.bind(t: {
	seated: () -> boolean,
	currentUi: () -> Ui?,
	buttonCooling: (number) -> boolean,
	startButtonCooldown: (number) -> (),
	viewFit: (Ui) -> (number, Vector2, boolean),
	floorButton: (TextButton, number, boolean, number) -> (),
	floorText: (TextLabel, number, boolean, number) -> (),
	invoke: (string, ...any) -> (boolean, string?),
	eventLine: () -> string,
})
	seated = t.seated
	currentUi = t.currentUi
	buttonCooling = t.buttonCooling
	startButtonCooldown = t.startButtonCooldown
	viewFit = t.viewFit
	floorButton = t.floorButton
	floorText = t.floorText
	invoke = t.invoke
	eventLine = t.eventLine
end

RaceHudPicker.Picker = Picker
RaceHudPicker.setPickerNote = setPickerNote
RaceHudPicker.pickerChoice = pickerChoice
RaceHudPicker.fitPicker = fitPicker
RaceHudPicker.onPickCar = onPickCar
RaceHudPicker.closePicker = closePicker
RaceHudPicker.renderPicker = renderPicker
RaceHudPicker.repaintPicker = repaintPicker
RaceHudPicker.openPicker = openPicker

return RaceHudPicker
