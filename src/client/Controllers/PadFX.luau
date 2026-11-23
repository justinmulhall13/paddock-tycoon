--!strict
-- Buy pad labels (server Services/BuyPads):
--   * every pad label (tag "PadLabel" or "RobuxPadLabel") shrinks with distance in a few fixed
--     steps, so a field of pads far away doesn't paper over the screen with full-size cards while
--     the ones you walk up to read at their full, crisp size
--   * Robux pad labels ("RobuxPadLabel") also bob gently up and down; each label's attributes
--     BobAmplitude (studs) and BobPeriod (seconds) set the motion
--   * no label draws under the TopBar side menu (left edge): a label whose box on screen overlaps
--     the menu's frame hides until the camera moves it clear
--   * a label with the ShowWhole attribute (Services/Garage: the karts' cards in the stage-0
--     container) draws only whole (LabelSight): every SIGHT_EVERY seconds rays from the camera
--     test it at its distance's size and then at each smaller step down to MIN_SCALE, and it draws
--     at the largest size no solid part in front of it and no nearer drawn label cuts, or hides
--     (on a phone a card is a far larger share of the screen, and at full size the container's
--     walls cut both karts' cards)
--   * every other label hides while a solid part stands between the camera and it (2026-11-22,
--     the owner: the workshop pads' cards showed through the open garage fronts, half cut by the
--     bay pillars): a few labels at a time, in reach and on screen, least recently checked first,
--     each against a PLAIN_COLUMNS x PLAIN_ROWS grid of rays (LabelSight.decide, no nearer-card
--     rule); vehicles (workspace.Vehicles) never hide a card, so driving past one does not flicker
-- Client side, so the motion is smooth and costs no network traffic.
--
-- API: PadFX.init()
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local LabelSight = require(script.Parent.LabelSight)

local PadFX = {}

local TAGS = { "PadLabel", "RobuxPadLabel" }
local BOB_TAG = "RobuxPadLabel"
local BOB_RANGE = 140 -- studs from the camera
local FULL_AT = 30 -- studs: closer than this a label draws at full size
local MIN_SCALE = 0.65 -- the smallest size (text stays legible: the 13 px price lines draw at 8.5+ px)
local STEPS = 8 -- scale is rounded to 1/STEPS, so text re-rasterises only at a few sizes
local MENU_MARGIN = 6 -- screen px kept between a label and the side menu
local SIGHT_EVERY = 0.05 -- seconds between the show-whole checks
local SEE_THROUGH = 0.5 -- a part at least this transparent hides nothing (the displays' hitboxes)
local CARD_STANDOFF = 0.02 -- studs: a sight ray stops this short of the card
local SKIP_RESET = 5 -- seconds a see-through part or a character stays left out of the rays
local PLAIN_BUDGET = 6 -- other labels checked per SIGHT_EVERY (15 rays each at most)

local player = Players.LocalPlayer

type Entry = {
	clear: boolean, -- false while the label is hidden for overlapping the side menu
	whole: boolean, -- false while a show-whole label is hidden for being cut
	showWhole: boolean,
	phase: number,
	bob: boolean,
	w: number,
	h: number,
	card: Frame?,
	scale: UIScale?,
	k: number,
	cap: number, -- a show-whole label's largest scale for now (the size its last check chose)
	checkedAt: number, -- when the sight check last ran on an other label
	-- this frame: where it draws (its offset included), its distance, whether it is in reach
	pos: Vector3,
	d: number,
	inReach: boolean,
}

local labels: { [BillboardGui]: Entry } = {}

local function add(inst: Instance)
	if not inst:IsA("BillboardGui") or labels[inst] then
		return
	end
	local gui = inst :: BillboardGui
	local w, h = gui.Size.X.Offset, gui.Size.Y.Offset
	local e: Entry = {
		clear = true,
		whole = true,
		-- set by the server before the label's model is parented, so it arrives with the label
		showWhole = gui:GetAttribute("ShowWhole") == true,
		phase = math.random() * 2 * math.pi,
		bob = CollectionService:HasTag(gui, BOB_TAG),
		w = w,
		h = h,
		card = nil,
		scale = nil,
		k = 1,
		cap = 1,
		checkedAt = 0,
		pos = Vector3.zero,
		d = math.huge,
		inReach = false,
	}
	local card = gui:FindFirstChild("Card")
	if card and card:IsA("Frame") and w > 0 and h > 0 then
		-- the card keeps its full design size and a UIScale shrinks it with the billboard
		card.Size = UDim2.fromOffset(w - 6, h - 6)
		local s = Instance.new("UIScale")
		s.Name = "DistanceScale"
		s.Parent = card
		e.card = card
		e.scale = s
	end
	labels[gui] = e
end

local function remove(inst: Instance)
	if inst:IsA("BillboardGui") then
		labels[inst] = nil
	end
end

local function adorneePosition(gui: BillboardGui): Vector3?
	local a = gui.Adornee
	if a and a:IsA("Attachment") then
		return a.WorldPosition
	elseif a and a:IsA("BasePart") then
		return a.Position
	end
	return nil
end

-- The side menu's frame (UI/TopBar "Side"), found once and again only after it goes. Its box
-- holds the cash panel, the chips, the 2X pill and the button grid (TopBar sizes it to them).
-- The "+cash" text to its right is left out: it is see-through except for a moment after a gain.
local side: GuiObject? = nil
local function findSide(): GuiObject?
	local s = side
	if s and s.Parent then
		return s
	end
	side = nil
	local pg = player:FindFirstChildOfClass("PlayerGui")
	local gui = pg and pg:FindFirstChild("TopBar")
	local f = gui and gui:FindFirstChild("Side")
	if f and f:IsA("GuiObject") then
		side = f
	end
	return side
end

-- The menu's box this frame in screen space (that of AbsolutePosition and WorldToScreenPoint,
-- below the Roblox top bar); menuOn is false while the menu is hidden. Slid out (in a race) it sits
-- off the left edge and so overlaps nothing.
local menuOn = false
local mx0, my0, mx1, my1 = 0, 0, 0, 0
local function readMenu()
	menuOn = false
	local f = findSide()
	local gui = f and f.Parent -- the TopBar ScreenGui
	if not (f and f.Visible and gui and gui:IsA("ScreenGui") and gui.Enabled) then
		return
	end
	local p, s = f.AbsolutePosition, f.AbsoluteSize
	if s.X > 0 and s.Y > 0 and p.X + s.X > 0 then
		menuOn = true
		mx0, my0, mx1, my1 = p.X, p.Y, p.X + s.X, p.Y + s.Y
	end
end

-- Whether a label drawn at `pos` (world, its offset included) overlaps the menu on screen.
local function underMenu(cam: Camera, gui: BillboardGui, pos: Vector3): boolean
	if not menuOn then
		return false
	end
	local sp = cam:WorldToScreenPoint(pos)
	if sp.Z <= 0 then
		return false
	end
	local hw, hh = gui.Size.X.Offset / 2 + MENU_MARGIN, gui.Size.Y.Offset / 2 + MENU_MARGIN
	return sp.X - hw < mx1 and sp.X + hw > mx0 and sp.Y - hh < my1 and sp.Y + hh > my0
end

local function stepScale(d: number): number
	if d <= FULL_AT then
		return 1
	end
	local k = math.max(MIN_SCALE, FULL_AT / d)
	return math.max(MIN_SCALE, math.floor(k * STEPS + 0.5) / STEPS)
end

local function applyScale(gui: BillboardGui, e: Entry, k: number)
	local sc, card = e.scale, e.card
	if not (sc and card) or k == e.k then
		return
	end
	e.k = k
	gui.Size = UDim2.fromOffset(math.floor(e.w * k + 0.5), math.floor(e.h * k + 0.5))
	card.Position = UDim2.fromOffset(math.floor(3 * k + 0.5), math.floor(3 * k + 0.5))
	sc.Scale = k
end

-- Sight rays for show-whole labels: they leave out see-through parts and characters (each found
-- on the way is added to the filter, which is emptied every SKIP_RESET seconds, so a part that
-- turns solid is seen again).
local sightParams = RaycastParams.new()
sightParams.FilterType = Enum.RaycastFilterType.Exclude
sightParams.IgnoreWater = true
local skipped: { Instance } = {}
local skippedAt = 0
local sightAt = 0

-- Rays start each SKIP_RESET with only the vehicles left out (they move: a card would blink as
-- cars pass in front of it).
local function resetSkipped()
	table.clear(skipped)
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(skipped, vehicles)
	end
	sightParams.FilterDescendantsInstances = skipped
end

local function characterOf(inst: Instance): Model?
	local m = inst:FindFirstAncestorWhichIsA("Model")
	if m and m:FindFirstChildOfClass("Humanoid") then
		return m
	end
	return nil
end

-- Whether a solid part stands between the camera (at `eye`) and the card plane (depth `z` along
-- the camera's look) at viewport pixel (x, y). The ray's length is measured from its own origin,
-- wherever along the ray the camera puts it.
local function blockedAt(cam: Camera, eye: Vector3, look: Vector3, z: number, x: number, y: number): boolean
	local ray = cam:ViewportPointToRay(x, y, 0)
	local origin, dir = ray.Origin, ray.Direction
	local along = dir:Dot(look)
	if along <= 1e-3 then
		return false
	end
	local len = (z - (origin - eye):Dot(look)) / along - CARD_STANDOFF
	if len <= 0 then
		return false
	end
	for _ = 1, 4 do
		local hit = workspace:Raycast(origin, dir * len, sightParams)
		if not hit then
			return false
		end
		local inst = hit.Instance
		local who = characterOf(inst)
		if not who and not (inst:IsA("BasePart") and inst.Transparency >= SEE_THROUGH) then
			return true
		end
		table.insert(skipped, who or inst)
		sightParams.FilterDescendantsInstances = skipped
	end
	return false
end

-- A w x h box (pixels) on screen round the viewport point `p`.
local function boxAt(p: Vector3, w: number, h: number): LabelSight.Box
	return { x0 = p.X - w / 2, y0 = p.Y - h / 2, x1 = p.X + w / 2, y1 = p.Y + h / 2 }
end

-- Every show-whole label in reach, nearest first: drawn at the largest size from its distance's
-- step down to MIN_SCALE that no solid part cuts and no drawn label nearer the camera overlaps,
-- or hidden. A size larger than the one it draws at (or any size while hidden) must be clear by
-- LabelSight.MARGIN, so it does not flicker between sizes.
-- Every other label in reach and on screen, a few at a time (least recently checked first): it
-- draws only while no solid part covers it.
local function checkPlain(cam: Camera, now: number)
	local eye = cam.CFrame.Position
	local look = cam.CFrame.LookVector
	local vp = cam.ViewportSize
	local list: { BillboardGui } = {}
	for gui, e in labels do
		if e.showWhole or not e.inReach then
			continue
		end
		local p = cam:WorldToViewportPoint(e.pos)
		local hw, hh = gui.Size.X.Offset / 2, gui.Size.Y.Offset / 2
		if p.Z > 0 and p.X + hw > 0 and p.X - hw < vp.X and p.Y + hh > 0 and p.Y - hh < vp.Y then
			table.insert(list, gui)
		end
	end
	table.sort(list, function(a, b)
		return labels[a].checkedAt < labels[b].checkedAt
	end)
	for i = 1, math.min(PLAIN_BUDGET, #list) do
		local gui = list[i]
		local e = labels[gui]
		e.checkedAt = now
		local p = cam:WorldToViewportPoint(e.pos)
		local z = (e.pos - eye):Dot(look)
		local whole = LabelSight.decide(e.whole, boxAt(p, gui.Size.X.Offset, gui.Size.Y.Offset), {}, function(x: number, y: number): boolean
			return blockedAt(cam, eye, look, z, x, y)
		end, LabelSight.PLAIN_COLUMNS, LabelSight.PLAIN_ROWS)
		if whole ~= e.whole then
			e.whole = whole
			gui.Enabled = e.clear and whole
		end
	end
end

local function checkSight(cam: Camera)
	local now = os.clock()
	if now - skippedAt > SKIP_RESET then
		skippedAt = now
		resetSkipped()
	end
	local eye = cam.CFrame.Position
	local look = cam.CFrame.LookVector
	local list: { BillboardGui } = {}
	for gui, e in labels do
		if e.showWhole and e.inReach then
			table.insert(list, gui)
		end
	end
	if #list == 0 then
		return
	end
	table.sort(list, function(a, b)
		return labels[a].d < labels[b].d
	end)
	for _, gui in list do
		local e = labels[gui]
		local p = cam:WorldToViewportPoint(e.pos)
		if p.Z <= 0 then
			continue
		end
		local nearer: { LabelSight.Box } = {}
		for other, o in labels do
			if other ~= gui and o.inReach and o.d < e.d and o.clear and o.whole then
				local q = cam:WorldToViewportPoint(o.pos)
				if q.Z > 0 then
					table.insert(nearer, boxAt(q, other.Size.X.Offset, other.Size.Y.Offset))
				end
			end
		end
		local z = (e.pos - eye):Dot(look)
		local function blocked(x: number, y: number): boolean
			return blockedAt(cam, eye, look, z, x, y)
		end
		local pick: number? = nil
		if e.scale then
			local k = stepScale(e.d)
			while true do
				local box = boxAt(p, math.floor(e.w * k + 0.5), math.floor(e.h * k + 0.5))
				if LabelSight.decide(e.whole and k <= e.k, box, nearer, blocked) then
					pick = k
					break
				end
				if k <= MIN_SCALE then
					break
				end
				k = math.max(MIN_SCALE, math.floor(k * STEPS - 1e-6) / STEPS)
			end
		elseif LabelSight.decide(e.whole, boxAt(p, gui.Size.X.Offset, gui.Size.Y.Offset), nearer, blocked) then
			pick = e.k
		end
		if pick then
			e.cap = pick
			applyScale(gui, e, pick)
		end
		local whole = pick ~= nil
		if whole ~= e.whole then
			e.whole = whole
			gui.Enabled = e.clear and whole
		end
	end
end

function PadFX.init()
	resetSkipped()
	for _, tag in TAGS do
		for _, inst in CollectionService:GetTagged(tag) do
			add(inst)
		end
		CollectionService:GetInstanceAddedSignal(tag):Connect(add)
		CollectionService:GetInstanceRemovedSignal(tag):Connect(remove)
	end
	RunService.RenderStepped:Connect(function()
		local cam = workspace.CurrentCamera
		if not cam then
			return
		end
		local eye = cam.CFrame.Position
		local t = os.clock()
		readMenu()
		for gui, e in labels do
			e.inReach = false
			if not gui.Parent then
				labels[gui] = nil
				continue
			end
			local pos = adorneePosition(gui)
			if not pos then
				continue
			end
			local d = (pos - eye).Magnitude
			if d > gui.MaxDistance + 10 then
				continue
			end
			e.d = d
			e.inReach = d <= gui.MaxDistance
			local k = stepScale(d)
			if e.showWhole then
				k = math.min(k, e.cap)
			end
			applyScale(gui, e, k)
			-- StudsOffset (the bob) is along the camera's axes
			e.pos = pos + cam.CFrame:VectorToWorldSpace(gui.StudsOffset)
			local clear = not underMenu(cam, gui, e.pos)
			if clear ~= e.clear then
				e.clear = clear
				gui.Enabled = clear and e.whole
			end
			if e.bob and d < BOB_RANGE then
				local amp = tonumber(gui:GetAttribute("BobAmplitude")) or 0.35
				local period = math.max(tonumber(gui:GetAttribute("BobPeriod")) or 1.6, 0.2)
				gui.StudsOffset = Vector3.new(0, amp * math.sin(t * 2 * math.pi / period + e.phase), 0)
			end
		end
		if t - sightAt >= SIGHT_EVERY then
			sightAt = t
			checkSight(cam)
			checkPlain(cam, t)
		end
	end)
end

return PadFX
