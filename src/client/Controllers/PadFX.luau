--!strict
-- Buy pad labels (server Services/BuyPads):
--   * every pad label (tag "PadLabel" or "RobuxPadLabel") shrinks with distance in a few fixed
--     steps, so a field of pads far away doesn't paper over the screen with full-size cards while
--     the ones you walk up to read at their full, crisp size
--   * Robux pad labels ("RobuxPadLabel") also bob gently up and down; each label's attributes
--     BobAmplitude (studs) and BobPeriod (seconds) set the motion
-- Client side, so the motion is smooth and costs no network traffic.
--
-- API: PadFX.init()
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")

local PadFX = {}

local TAGS = { "PadLabel", "RobuxPadLabel" }
local BOB_TAG = "RobuxPadLabel"
local BOB_RANGE = 140 -- studs from the camera
local FULL_AT = 30 -- studs: closer than this a label draws at full size
local MIN_SCALE = 0.5 -- the smallest step (text stays legible: 20 px titles draw at 10+ px only far away)
local STEPS = 8 -- scale is rounded to 1/STEPS, so text re-rasterises only at a few sizes

type Entry = {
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
			if e.bob and d < BOB_RANGE then
				local amp = tonumber(gui:GetAttribute("BobAmplitude")) or 0.35
				local period = math.max(tonumber(gui:GetAttribute("BobPeriod")) or 1.6, 0.2)
				gui.StudsOffset = Vector3.new(0, amp * math.sin(t * 2 * math.pi / period + e.phase), 0)
			end
		end
	end)
end

return PadFX
