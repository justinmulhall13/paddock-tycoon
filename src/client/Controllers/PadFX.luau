--!strict
-- Buy pad labels (server Services/BuyPads):
--   * every pad label (tag "PadLabel" or "RobuxPadLabel") shrinks with distance in a few fixed
--     steps, so a field of pads far away doesn't paper over the screen with full-size cards while
--     the ones you walk up to read at their full, crisp size
--   * Robux pad labels ("RobuxPadLabel") also bob gently up and down; each label's attributes
--     BobAmplitude (studs) and BobPeriod (seconds) set the motion
--   * no label draws under the TopBar side menu (left edge): a label whose box on screen overlaps
--     the menu's frame hides until the camera moves it clear
-- Client side, so the motion is smooth and costs no network traffic.
--
-- API: PadFX.init()
local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local PadFX = {}

local TAGS = { "PadLabel", "RobuxPadLabel" }
local BOB_TAG = "RobuxPadLabel"
local BOB_RANGE = 140 -- studs from the camera
local FULL_AT = 30 -- studs: closer than this a label draws at full size
local MIN_SCALE = 0.65 -- the smallest size (text stays legible: the 13 px price lines draw at 8.5+ px)
local STEPS = 8 -- scale is rounded to 1/STEPS, so text re-rasterises only at a few sizes
local MENU_MARGIN = 6 -- screen px kept between a label and the side menu

local player = Players.LocalPlayer

type Entry = {
	clear: boolean, -- false while the label is hidden for overlapping the side menu
	phase: number,
	bob: boolean,
	w: number,
	h: number,
	card: Frame?,
	scale: UIScale?,
	k: number,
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
		phase = math.random() * 2 * math.pi,
		bob = CollectionService:HasTag(gui, BOB_TAG),
		w = w,
		h = h,
		card = nil,
		scale = nil,
		k = 1,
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

function PadFX.init()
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
			local sc = e.scale
			local card = e.card
			if sc and card then
				local k = stepScale(d)
				if k ~= e.k then
					e.k = k
					gui.Size = UDim2.fromOffset(math.floor(e.w * k + 0.5), math.floor(e.h * k + 0.5))
					card.Position = UDim2.fromOffset(math.floor(3 * k + 0.5), math.floor(3 * k + 0.5))
					sc.Scale = k
				end
			end
			-- StudsOffset (the bob) is along the camera's axes
			local clear = not underMenu(cam, gui, pos + cam.CFrame:VectorToWorldSpace(gui.StudsOffset))
			if clear ~= e.clear then
				e.clear = clear
				gui.Enabled = clear
			end
			if e.bob and d < BOB_RANGE then
				local amp = tonumber(gui:GetAttribute("BobAmplitude")) or 0.35
				local period = math.max(tonumber(gui:GetAttribute("BobPeriod")) or 1.6, 0.2)
				gui.StudsOffset = Vector3.new(0, amp * math.sin(t * 2 * math.pi / period + e.phase), 0)
			end
		end
	end)
end

return PadFX
