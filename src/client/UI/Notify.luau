--!strict
-- Toast notifications for Net.event("Notify") (text, kind "Info" | "Good" | "Bad" | "Gold").
--
--   * Top right, stacked below the race chip area (RaceHud's ChipHolder, its QUIT RACE button and
--     ResultToastHolder are measured when present, so toasts never sit on top of them).
--   * At most 3 visible, newest on top; the rest wait in a short queue. While messages are
--     waiting, the oldest visible toast leaves early. A repeat of a visible message bumps its
--     timer and shows a "x2" counter instead of stacking a copy.
--   * Toasts are compact white cards (236 x 50: dark outline, dark ink, never a blurry stroke)
--     that slide in from the right edge, and auto-dismiss. A kind-coloured pit-board plate down the
--     left end, raked off at Kit.RAKE (Kit.rakedPlate, flat face and a 4 px lip), holds the kind's
--     mark (i, +, ! or a diamond); the timer bar is the kind's colour too.
--     Two lines of 14 px text; drawn at whole-number scale (Kit.hudScale). They never take input.
--   * While driving, the stack is limited so it stays clear of the drive HUD (bottom right) and,
--     on touch screens, of DriveInput's pedals: above them when a toast fits there, else in a
--     column just left of them. Toasts beyond the room left leave early.
--
--   * A "Need $x more ..." Bad toast (a buy that failed for cash) also fires Notify.Shortfall, so
--     Offers can suggest a cash pack.
--   * On a racer's screen (UI/RaceCalm: grid to flag; owner, 2026-12-03: "Theres too much going on
--     on the screen during races") one toast at a time; money and celebration toasts (Good, Gold)
--     wait in `held` (MAX_QUEUE) and come once the race lets go (the flag and the leaderboards,
--     QUIT RACE, the race car gone); race news everyone gets (tag "RaceNews": the chequered flag, a
--     new circuit record) is dropped for a racer; anything the race sends on purpose (tag "Race")
--     or that answers the driver ("Bad", "Info") shows. RaceCalm.toast has the rule.
--
--   Notify.init()
--   Notify.show(text, kind?, tag?)   local toast (same path as the remote; tag "Race" / "RaceNews")
--   Notify.clear()             dismiss everything (queue included)
--   Notify.Shortfall           RBXScriptSignal (amount: number?, text: string)
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local RaceCalm = require(script.Parent.RaceCalm)
local Sfx = require(script.Parent.Sfx)

local Notify = {}

export type Kind = "Info" | "Good" | "Bad" | "Gold"

local player = Players.LocalPlayer
local C = Kit.Colors

local MAX_VISIBLE = 3
local POOL = MAX_VISIBLE + 2 -- room for toasts that are still sliding out
local MAX_QUEUE = 8
local MAX_CHARS = 160
local TOAST_W, TOAST_H = 236, 50
local LIP = 4 -- the card's flat face and hard lip along the bottom (Kit.rakedPlate)
local PLATE_W = 30 -- the kind plate's rake crosses the face's middle here; at the top of the text it
-- is still 4 px clear of TEXT_X
local MARK_W = 28 -- the box the kind's mark is centred in, from the card's left edge
local TEXT_X = 44
local TEXT_SIZE = 14 -- two lines fit the 36 px text box
local COUNT_W = 30 -- the "x2" counter at the right end
local GAP = 12 -- between two cards: their 3 px outlines leave 6 px of clear space
local SLOT_H = TOAST_H + GAP
local RIGHT = 20 -- px from the right edge to the card (its outline 3 px outside it): a clear margin
local STROKE = 3 -- Kit.frame's outline, drawn outside the card
local CHIP_TOP, CHIP_H = 64, 38 -- RaceHud's next-race chip (design px) when it isn't found
local CLEAR = 8 -- px below the chip area
local OFF_X = TOAST_W + 40
local HURRY = 0.9 -- seconds left on the oldest toast when the queue is waiting
local PLACE_RATE = 0.5

local KIND_COLOR: { [string]: Color3 } = {
	Info = C.Blue,
	Good = C.Green,
	Bad = C.Red,
	Gold = C.Gold,
}
local KIND_GLYPH: { [string]: string } = { Info = "i", Good = "+", Bad = "!", Gold = "" }
local KIND_SOUND: { [string]: { name: string, volume: number, pitch: number } } = {
	Info = { name = "Click", volume = 0.6, pitch = 1.15 },
	Good = { name = "CashSmall", volume = 0.7, pitch = 1 },
	Bad = { name = "Click", volume = 0.9, pitch = 0.7 },
	Gold = { name = "Pickup", volume = 0.7, pitch = 1.05 },
}

local SLIDE_IN = TweenInfo.new(0.38, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local SLIDE_OUT = TweenInfo.new(0.24, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local GROW = TweenInfo.new(0.26, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local SHRINK = TweenInfo.new(0.26, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, 0, false, 0.1)
local MOVE = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
local BUMP = TweenInfo.new(0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

type Msg = { text: string, kind: string, count: number }

type Toast = {
	slot: Frame,
	card: Frame,
	plate: Kit.RakedPlate,
	glyph: TextLabel,
	diamond: Frame,
	label: TextLabel,
	counter: TextLabel,
	bar: Frame,
	pop: UIScale,
	live: boolean, -- on screen and counting down
	busy: boolean, -- live or still sliding out
	msg: Msg?,
	expires: number,
	token: number,
	barTween: Tween?,
}

local gui: ScreenGui? = nil
local origin: Frame? = nil
local corner: Frame? = nil -- zero-size frame at the gui's top-right (absolute right edge)
local stack: Frame? = nil
local scale: UIScale? = nil
local toasts: { Toast } = {}
local queue: { Msg } = {}
local held: { Msg } = {} -- waiting for the race to let go (RaceCalm.toast "hold")
local racing = false -- RaceCalm.view() when last looked at (show, and the 2 Hz loop)

local shortfallEvent = Instance.new("BindableEvent")
Notify.Shortfall = shortfallEvent.Event
local order = 0
local placedTop = -1
local placedX = 0
local started = false

------------------------------------------------------------------------------------------------
-- Build

local function build()
	local g = Instance.new("ScreenGui")
	g.Name = "Notify"
	g.ResetOnSpawn = false
	g.IgnoreGuiInset = true
	g.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	g.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	g.DisplayOrder = 8

	local o = Instance.new("Frame")
	o.Name = "Origin"
	o.BackgroundTransparency = 1
	o.Size = UDim2.fromOffset(0, 0)
	o.Parent = g

	local cr = Instance.new("Frame")
	cr.Name = "Corner"
	cr.BackgroundTransparency = 1
	cr.Position = UDim2.fromScale(1, 0)
	cr.Size = UDim2.fromOffset(0, 0)
	cr.Parent = g

	local s = Instance.new("Frame")
	s.Name = "Stack"
	s.BackgroundTransparency = 1
	s.AnchorPoint = Vector2.new(1, 0)
	s.Position = UDim2.new(1, -RIGHT, 0, CHIP_TOP + CHIP_H + CLEAR)
	s.Size = UDim2.fromOffset(TOAST_W, SLOT_H * MAX_VISIBLE)
	s.Parent = g
	local sc = Instance.new("UIScale")
	sc.Parent = s
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.Padding = UDim.new(0, 0)
	layout.Parent = s

	for i = 1, POOL do
		local slot = Instance.new("Frame")
		slot.Name = "Slot" .. i
		slot.BackgroundTransparency = 1
		slot.Size = UDim2.fromOffset(TOAST_W, 0)
		slot.Visible = false
		slot.Parent = s

		-- white card, dark outline, dark ink: the crispest text there is
		local card = Kit.frame({
			Name = "Toast",
			Size = UDim2.fromOffset(TOAST_W, TOAST_H),
			Position = UDim2.fromOffset(OFF_X, 0),
			Color = C.White,
			Radius = 10,
			Stroke = true,
			ZIndex = 2,
			Parent = slot,
		})
		local pop = Instance.new("UIScale")
		pop.Parent = card

		local face = TOAST_H - LIP
		-- the kind plate (built once a toast; paint recolours it), under the words and the mark
		local plate = Kit.rakedPlate(card, C.Gold, PLATE_W, {
			Name = "KindPlate",
			PanelWidth = TOAST_W,
			PanelHeight = TOAST_H,
			Lip = LIP,
			ZIndex = 2,
		})
		local glyph = Kit.text({
			Name = "Glyph",
			Text = "i",
			Font = Kit.Fonts.Title,
			TextSize = 18,
			Color = C.Text,
			XAlign = Enum.TextXAlignment.Center,
			Size = UDim2.fromOffset(MARK_W, face),
			Outline = true,
			ZIndex = 4,
			Parent = card,
		})
		local diamond = Kit.frame({
			Name = "Diamond",
			Size = UDim2.fromOffset(10, 10),
			Position = UDim2.fromOffset((MARK_W - 10) // 2, (face - 10) // 2),
			Color = C.White,
			Radius = 2,
			ZIndex = 4,
			Parent = card,
		})
		Kit.stroke(diamond, C.Outline, 2, 0)
		diamond.Rotation = 45

		local label = Kit.text({
			Name = "Text",
			Font = Kit.Fonts.Body,
			TextSize = TEXT_SIZE,
			Color = C.Ink,
			Wrapped = true,
			Position = UDim2.fromOffset(TEXT_X, 4),
			Size = UDim2.fromOffset(TOAST_W - TEXT_X - COUNT_W - 2, 36), -- ends left of the "x2" counter
			ZIndex = 3,
			Parent = card,
		})
		label.TextTruncate = Enum.TextTruncate.AtEnd

		local counter = Kit.text({
			Name = "Count",
			Font = Kit.Fonts.Title,
			TextSize = 16,
			Color = C.Ink,
			XAlign = Enum.TextXAlignment.Right,
			Position = UDim2.fromOffset(TOAST_W - COUNT_W - 8, math.floor((face - 20) / 2)),
			Size = UDim2.fromOffset(COUNT_W, 20),
			ZIndex = 3,
			Parent = card,
		})
		counter.Visible = false

		local track = Kit.frame({
			Name = "TimerTrack",
			Size = UDim2.fromOffset(TOAST_W - TEXT_X - 12, 4),
			Position = UDim2.fromOffset(TEXT_X, face - 6),
			Color = C.Ink,
			Transparency = 0.86,
			Radius = 2,
			ZIndex = 3,
			Parent = card,
		})
		local bar = Kit.frame({
			Name = "Timer",
			Size = UDim2.fromScale(1, 1),
			Color = C.Gold,
			Radius = 2,
			ZIndex = 4,
			Parent = track,
		})

		table.insert(toasts, {
			slot = slot,
			card = card,
			plate = plate,
			glyph = glyph,
			diamond = diamond,
			label = label,
			counter = counter,
			bar = bar,
			pop = pop,
			live = false,
			busy = false,
			msg = nil,
			expires = 0,
			token = 0,
			barTween = nil,
		})
	end

	g.Parent = player:WaitForChild("PlayerGui")
	gui, origin, corner, stack, scale = g, o, cr, s, sc
end

------------------------------------------------------------------------------------------------
-- Placement: below the race chip area, clear of the drive HUD

local function viewport(): Vector2
	local cam = workspace.CurrentCamera
	return if cam then cam.ViewportSize else Vector2.new(1280, 720)
end

local function fitScale()
	local sc = scale
	if not sc then
		return
	end
	-- whole numbers only: 1 up to 2000 px tall viewports, so the 14 px text renders exactly; 0.8 on
	-- a phone like the corner HUD (Kit.cornerScale, owner 2026-12-18: maximize screen space)
	sc.Scale = Kit.cornerScale(viewport())
end

-- Bottom edge (absolute px) of a GUI object when it and its ancestors are shown, else nil.
local function shownBottom(obj: Instance?): number?
	if not obj or not obj:IsA("GuiObject") then
		return nil
	end
	local node: Instance? = obj
	while node and not node:IsA("LayerCollector") do
		if node:IsA("GuiObject") and not node.Visible then
			return nil
		end
		node = node.Parent
	end
	if not node or not (node :: LayerCollector).Enabled then
		return nil
	end
	return obj.AbsolutePosition.Y + obj.AbsoluteSize.Y
end

local raceRefs: { chip: Instance?, quit: Instance?, toast: Instance?, stack: Instance? } =
	{ chip = nil, quit = nil, toast = nil, stack = nil }
local lastScan = -math.huge
local SCAN_EVERY = 3 -- seconds between searches while RaceHud isn't there

local function findRaceRefs()
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return
	end
	if not (raceRefs.chip and raceRefs.chip:IsDescendantOf(pg)) then
		local now = os.clock()
		if now - lastScan < SCAN_EVERY then
			return
		end
		lastScan = now
		raceRefs.chip = nil
		raceRefs.quit = nil
		raceRefs.toast = nil
		raceRefs.stack = nil
		for _, child in pg:GetChildren() do
			if child:IsA("ScreenGui") and child ~= gui then
				local chip = child:FindFirstChild("ChipHolder", true)
				if chip then
					raceRefs.chip = chip
					raceRefs.quit = chip:FindFirstChild("QuitRace", true)
					raceRefs.toast = child:FindFirstChild("ResultToast", true)
					raceRefs.stack = child:FindFirstChild("TopStack", true)
					break
				end
			end
		end
	end
end

-- DriveInput's on-screen pedals (DriveTouch > Root > Right) while they are on screen: the
-- absolute left and top edges of that block, else nil.
local pedalRef: GuiObject? = nil
local lastPedalScan = -math.huge

local function pedalBox(): (number?, number?)
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil, nil
	end
	local r = pedalRef
	if not (r and r:IsDescendantOf(pg)) then
		r = nil
		pedalRef = nil
		local now = os.clock()
		if now - lastPedalScan < SCAN_EVERY then
			return nil, nil
		end
		lastPedalScan = now
		local touchGui = pg:FindFirstChild("DriveTouch")
		local touchRoot = touchGui and touchGui:FindFirstChild("Root")
		local found = touchRoot and touchRoot:FindFirstChild("Right")
		if found and found:IsA("GuiObject") then
			r = found
			pedalRef = found
		end
	end
	if not r or shownBottom(r) == nil then
		return nil, nil
	end
	return r.AbsolutePosition.X, r.AbsolutePosition.Y
end

-- Lowest bottom edge (absolute px) of RaceHud's visible top-centre panels that overlap the
-- absolute x range [x0, x1], else nil.
local function stackBottomOver(x0: number, x1: number): number?
	local st = raceRefs.stack
	if not st or shownBottom(st) == nil then
		return nil
	end
	local bottom: number? = nil
	for _, c in st:GetChildren() do
		if c:IsA("GuiObject") and c.Visible then
			local p, sz = c.AbsolutePosition, c.AbsoluteSize
			if sz.X > 0 and sz.Y > 0 and p.X < x1 and p.X + sz.X > x0 then
				local b = p.Y + sz.Y
				bottom = if bottom then math.max(bottom, b) else b
			end
		end
	end
	return bottom
end

local function driving(): boolean
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	local model = seat and seat:FindFirstAncestorWhichIsA("Model")
	return model ~= nil and model:GetAttribute("IsVehicle") == true
end

local function liveCount(): number
	local n = 0
	for _, t in toasts do
		if t.live then
			n += 1
		end
	end
	return n
end

local maxVisible = MAX_VISIBLE

local function place()
	local s, o, cr, sc = stack, origin, corner, scale
	if not s or not o or not cr or not sc then
		return
	end
	findRaceRefs()
	local k = sc.Scale
	local originY = o.AbsolutePosition.Y
	local guiRight = cr.AbsolutePosition.X
	local top = originY + (CHIP_TOP + CHIP_H) * k + CLEAR
	local chip = raceRefs.chip
	if chip and chip:IsA("GuiObject") then
		-- reserve the chip area even while the chip is hidden, so toasts don't jump around
		top = math.max(top, chip.AbsolutePosition.Y + chip.AbsoluteSize.Y + CLEAR)
	end
	-- QUIT RACE hangs under the chip holder while you race: toasts start below it, so a race-time
	-- toast (a jump-start penalty, an abandoned pit stop) never covers the button
	local quitBottom = shownBottom(raceRefs.quit)
	if quitBottom then
		top = math.max(top, quitBottom + CLEAR)
	end
	local toastBottom = shownBottom(raceRefs.toast)
	if toastBottom then
		top = math.max(top, toastBottom + CLEAR)
	end
	-- How many toasts fit above the drive HUD (bottom ~40 % on the right while driving)?
	local vp = viewport()
	local limit = originY + vp.Y * (if driving() then 0.58 else 0.82)
	local right = guiRight - RIGHT -- absolute right edge of the column
	-- Touch driving: DriveInput's pedals sit on the right, above the tachometer. Stay above them
	-- when a toast fits there; otherwise (phones) the column moves left of them, below any
	-- top-centre race panel it would reach.
	local pedalLeft, pedalTop = pedalBox()
	if pedalLeft and pedalTop then
		if pedalTop - CLEAR - top >= SLOT_H * k then
			limit = math.min(limit, pedalTop - CLEAR)
		else
			right = math.min(right, pedalLeft - CLEAR)
			local sb = stackBottomOver(right - TOAST_W * k, right)
			if sb then
				top = math.max(top, sb + CLEAR)
			end
		end
	end
	local offset = math.floor(top - originY + 0.5)
	local offsetX = math.floor(right - guiRight + 0.5)
	if math.abs(offset - placedTop) >= 2 or math.abs(offsetX - placedX) >= 2 then
		local first = placedTop < 0
		placedTop = offset
		placedX = offsetX
		local pos = UDim2.new(1, offsetX, 0, offset)
		if first then
			s.Position = pos
		else
			TweenService:Create(s, MOVE, { Position = pos }):Play()
		end
	end
	-- the last card needs its height and outline, not the gap after it
	local room = math.floor((limit - top + (GAP - STROKE) * k) / (SLOT_H * k))
	maxVisible = math.clamp(room, 1, if racing then RaceCalm.TOAST_RACING else MAX_VISIBLE)
end

------------------------------------------------------------------------------------------------
-- Toast lifecycle

local pump: () -> ()

local function duration(msg: Msg): number
	local d = math.clamp(2.6 + #msg.text * 0.035, 3, 6)
	if msg.kind == "Gold" or msg.kind == "Bad" then
		d += 0.8
	end
	return d
end

local function dismiss(t: Toast)
	if not t.live then
		return
	end
	t.live = false
	t.token += 1
	local token = t.token
	if t.barTween then
		t.barTween:Cancel()
		t.barTween = nil
	end
	TweenService:Create(t.card, SLIDE_OUT, { Position = UDim2.fromOffset(OFF_X, 0) }):Play()
	local shrink = TweenService:Create(t.slot, SHRINK, { Size = UDim2.fromOffset(TOAST_W, 0) })
	shrink.Completed:Once(function()
		if t.token == token and not t.live then
			t.busy = false
			t.msg = nil
			t.slot.Visible = false
			pump()
		end
	end)
	shrink:Play()
	pump()
end

local function schedule(t: Toast, seconds: number)
	t.token += 1
	local token = t.token
	t.expires = os.clock() + seconds
	if t.barTween then
		t.barTween:Cancel()
	end
	local tw = TweenService:Create(t.bar, TweenInfo.new(seconds, Enum.EasingStyle.Linear), { Size = UDim2.fromScale(0, 1) })
	t.barTween = tw
	tw:Play()
	task.delay(seconds, function()
		if t.token == token and t.live then
			dismiss(t)
		end
	end)
end

local function setCount(t: Toast, n: number)
	t.counter.Visible = n > 1
	t.counter.Text = "x" .. tostring(n)
end

local function paint(t: Toast, msg: Msg)
	local color = KIND_COLOR[msg.kind] or KIND_COLOR.Info
	t.label.Text = msg.text
	t.plate.setColor(color)
	t.bar.BackgroundColor3 = color
	local glyph = KIND_GLYPH[msg.kind] or ""
	t.glyph.Text = glyph
	t.glyph.Visible = glyph ~= ""
	t.diamond.Visible = glyph == ""
	setCount(t, msg.count)
end

local function present(msg: Msg): boolean
	local t: Toast? = nil
	for _, cand in toasts do
		if not cand.busy then
			t = cand
			break
		end
	end
	if not t then
		return false
	end
	order -= 1
	t.slot.LayoutOrder = order
	t.msg = msg
	t.live = true
	t.busy = true
	paint(t, msg)
	t.bar.Size = UDim2.fromScale(1, 1)
	t.pop.Scale = 1
	t.slot.Size = UDim2.fromOffset(TOAST_W, 0)
	t.card.Position = UDim2.fromOffset(OFF_X, 0)
	t.slot.Visible = true
	TweenService:Create(t.slot, GROW, { Size = UDim2.fromOffset(TOAST_W, SLOT_H) }):Play()
	TweenService:Create(t.card, SLIDE_IN, { Position = UDim2.fromOffset(0, 0) }):Play()
	schedule(t, duration(msg))
	local snd = KIND_SOUND[msg.kind]
	if snd then
		Sfx.play(snd.name, snd.volume, snd.pitch)
	end
	return true
end

local function oldestLive(): Toast?
	local oldest: Toast? = nil
	for _, t in toasts do
		if t.live and (oldest == nil or t.expires < oldest.expires) then
			oldest = t
		end
	end
	return oldest
end

pump = function()
	-- the room shrank (got into a car, the result toast appeared): the oldest extra leaves now.
	-- dismiss() pumps again, so one per call is enough.
	if liveCount() > maxVisible then
		local extra = oldestLive()
		if extra then
			dismiss(extra)
			return
		end
	end
	while #queue > 0 and liveCount() < maxVisible do
		if not present(queue[1]) then
			break
		end
		table.remove(queue, 1)
	end
	if #queue > 0 then
		-- someone is waiting: hurry the oldest visible toast along
		local oldest = oldestLive()
		if oldest and oldest.expires - os.clock() > HURRY then
			schedule(oldest, HURRY)
		end
	end
end

local function clean(text: any): string?
	if type(text) ~= "string" then
		return nil
	end
	local s = string.gsub(text, "[%c]", " ")
	s = string.gsub(s, "%s+", " ")
	s = string.match(s, "^%s*(.-)%s*$") or ""
	-- cut by characters, not bytes, so a multi-byte character (a display name) is never split
	local len = utf8.len(s)
	local n: number
	if len then
		n = len
	else
		s = string.gsub(s, "[\128-\255]", "") -- not valid UTF-8: keep the ASCII
		n = #s
	end
	if n == 0 then
		return nil
	end
	if n > MAX_CHARS then
		local stop = utf8.offset(s, MAX_CHARS - 2) or (MAX_CHARS - 2)
		s = (string.match(string.sub(s, 1, stop - 1), "^(.-)%s*$") or "") .. "..."
	end
	return s
end

local SUFFIX: { [string]: number } = { K = 1e3, M = 1e6, B = 1e9, T = 1e12, Qa = 1e15, Qi = 1e18 }

-- "Need $1.2K more for the ..." (BuyPads, Purchases) -> 1200; nil when the amount can't be read.
local function shortfallOf(text: string): (boolean, number?)
	local num, suffix = string.match(text, "^Need %$([%d%.,]+)(%a*) more")
	if not num then
		return false, nil
	end
	local n = tonumber((string.gsub(num, ",", "")))
	if not n then
		return true, nil
	end
	local mult = if suffix and suffix ~= "" then SUFFIX[suffix] else 1
	return true, if mult then n * mult else nil
end

-- Off a racer's screen again: the held toasts join the queue, oldest first (pump shows them).
local function release()
	for _, m in held do
		if #queue >= MAX_QUEUE then
			break
		end
		table.insert(queue, m)
	end
	table.clear(held)
end

-- Whether this is a racer's screen now; on the way out the held toasts are let through.
local function lookRacing(): boolean
	local now = RaceCalm.view()
	if now ~= racing then
		racing = now
		if not now then
			release()
		end
		place()
	end
	return now
end

function Notify.show(text: string, kind: string?, tag: string?)
	local s = clean(text)
	if not s then
		return
	end
	local k = if kind and KIND_COLOR[kind] then kind else "Info"
	local fate = RaceCalm.toast(k, tag, lookRacing())
	if fate == "drop" then
		return
	elseif fate == "hold" then
		for _, m in held do
			if m.text == s and m.kind == k then
				m.count += 1
				return
			end
		end
		if #held >= MAX_QUEUE then
			table.remove(held, 1)
		end
		table.insert(held, { text = s, kind = k, count = 1 })
		return
	end
	if k == "Bad" then
		local isShort, amount = shortfallOf(s)
		if isShort then
			shortfallEvent:Fire(amount, s)
		end
	end
	-- a repeat of something on screen bumps it instead of stacking a copy
	for _, t in toasts do
		local m = t.msg
		if t.live and m and m.text == s and m.kind == k then
			m.count += 1
			setCount(t, m.count)
			t.bar.Size = UDim2.fromScale(1, 1)
			t.pop.Scale = 1.06
			TweenService:Create(t.pop, BUMP, { Scale = 1 }):Play()
			schedule(t, duration(m))
			return
		end
	end
	for _, m in queue do
		if m.text == s and m.kind == k then
			m.count += 1
			return
		end
	end
	if #queue >= MAX_QUEUE then
		local drop = 1
		for i, m in queue do
			if m.kind == "Info" then
				drop = i
				break
			end
		end
		table.remove(queue, drop)
	end
	table.insert(queue, { text = s, kind = k, count = 1 })
	place()
	pump()
end

function Notify.clear()
	table.clear(queue)
	table.clear(held)
	for _, t in toasts do
		dismiss(t)
	end
end

function Notify.init()
	if started then
		return
	end
	started = true
	build()
	fitScale()
	local function watchCamera()
		local cam = workspace.CurrentCamera
		if cam then
			cam:GetPropertyChangedSignal("ViewportSize"):Connect(function()
				fitScale()
				place()
			end)
		end
	end
	watchCamera()
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		watchCamera()
		fitScale()
	end)
	Net.event("Notify").OnClientEvent:Connect(function(text: any, kind: any, tag: any)
		local s = clean(text)
		if s then
			Notify.show(s, if type(kind) == "string" then kind else nil, if type(tag) == "string" then tag else nil)
		end
	end)
	-- Re-measure the race chip area while toasts are up (cheap; 2 Hz, only when needed).
	task.spawn(function()
		while true do
			task.wait(PLACE_RATE)
			-- into a race: down to one toast (the extra leave early); out of it: the held ones come
			lookRacing()
			if liveCount() > 0 or #queue > 0 then
				place()
				pump()
			end
		end
	end)
end

return Notify
