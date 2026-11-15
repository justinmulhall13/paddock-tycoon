--!strict
-- Walk-over buy pads: the classic tycoon button. Each owned plot gets a grid of glowing discs on
-- the paddock beside the spawn, one per upgrade the owner can buy next (cheapest first), with the
-- item name and price floating above. The owner walks onto a pad to buy it; the HQ tablet still
-- lists everything. Green disc = affordable now, red = not yet.
--
-- Pads keep their slot until bought (a new item fills a free slot), so nothing shuffles under the
-- player's feet. Buying is edge-triggered from a position poll rather than Touched: it fires when
-- the owner's root moves onto a pad, never because a pad appeared under someone standing still.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Format = require(Shared.Util.Format)
local Geometry = require(Shared.Util.Geometry)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local Purchases = require(script.Parent.Purchases)

local BuyPads = {}

-- Plot-local layout (the paddock slab west of the spawn; slab top is y = 0). Two rows of six face
-- the spawn, which looks straight down local -X at them. Slots are numbered front row first, from
-- the middle outward, so the cheapest upgrades sit right in front of the player. The back row's
-- labels hang higher so, seen from the spawn, they show above the front row's instead of behind.
local FRONT_X, BACK_X = -262, -278
local ACROSS = { -211.5, -198.5, -224.5, -185.5, -237.5, -172.5 } -- local Z, middle outward
local FRONT_LABEL_Y, BACK_LABEL_Y = 4.6, 6.8 -- label centre above the slab
local SLOTS: { Vector3 } = {}
local LABEL_Y: { number } = {}
for _, row in { { FRONT_X, FRONT_LABEL_Y }, { BACK_X, BACK_LABEL_Y } } do
	for _, z in ACROSS do
		table.insert(SLOTS, Vector3.new(row[1], 0, z))
		table.insert(LABEL_Y, row[2])
	end
end
local MAX_PADS = #SLOTS

local PAD_D = 8 -- dark rim disc
local GLOW_D = 6.6 -- neon disc inside it
local BASE_H = 0.4 -- rim top sits at y = 0.4
local GLOW_PROUD = 0.1 -- neon top 0.1 above the rim (no coplanar faces)
local MAX_BUY_HEIGHT = 14 -- root height (above the slab) up to which a player can buy; a jump peaks near 11
local REACH = 3.4 -- root within this many studs (flat) of the pad centre counts as on it
local POLL = 0.12
local FAIL_NOTIFY_GAP = 1.5

local GO = Color3.fromRGB(46, 204, 96)
local STOP = Color3.fromRGB(226, 52, 52)
local RIM = Color3.fromRGB(22, 22, 24)
local INK = Color3.fromRGB(14, 15, 18) -- price painted on the disc: dark reads on both green and red
local NAME_FONT = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
local PRICE_FONT = Font.new("rbxasset://fonts/families/GothamSSm.json", Enum.FontWeight.Heavy)

type Pad = { model: Model, glow: BasePart, price: TextLabel, itemId: string, cost: number, slot: number, affordable: boolean? }
type State = {
	folder: Folder,
	pads: { [string]: Pad }, -- by item id
	standing: string?, -- item id of the pad the owner is on (edge trigger)
	queued: boolean,
}

local states: { [number]: State } = {}
local lastFail: { [Player]: number } = {}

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
		st = { folder = folderOf(plot), pads = {}, standing = nil, queued = false }
		states[plot.index] = st
	end
	return st
end

local function makePad(plot: Plots.Plot, st: State, it: Catalog.Item, slot: number): Pad
	local at = SLOTS[slot]
	local origin = plot.origin * CFrame.new(at)
	local upright = CFrame.Angles(0, 0, math.pi / 2) -- cylinders run along local X
	local m = Instance.new("Model")
	m.Name = "Pad_" .. it.id
	m:SetAttribute("ItemId", it.id)
	m:SetAttribute("Price", it.price)
	m:SetAttribute("Slot", slot)
	local rim = Geometry.cylinder(m, BASE_H, PAD_D, origin * CFrame.new(0, BASE_H / 2, 0) * upright, {
		Color = RIM,
		Material = Enum.Material.SmoothPlastic,
		Name = "Rim",
	})
	-- neon disc: 0.3 tall, sunk into the rim so only its top (0.1 proud) and a sliver of side show
	local glowH = 0.3
	local glow = Geometry.cylinder(m, glowH, GLOW_D, origin * CFrame.new(0, BASE_H + GLOW_PROUD - glowH / 2, 0) * upright, {
		Color = STOP,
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

	-- the price painted on the disc itself. The cylinder's axis is turned to point up, so its top
	-- cap is the Right face; that face's "up" (part +Y) lands on plot -X, so the price reads upright
	-- to a player walking over from the spawn. The text box stays inside the circle (its corners
	-- sit 0.36 of the diameter from the centre).
	local face = Instance.new("SurfaceGui")
	face.Name = "PriceFace"
	face.Face = Enum.NormalId.Right
	face.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	face.PixelsPerStud = 40
	face.LightInfluence = 0
	local painted = Instance.new("TextLabel")
	painted.Name = "Price"
	painted.BackgroundTransparency = 1
	painted.AnchorPoint = Vector2.new(0.5, 0.5)
	painted.Position = UDim2.fromScale(0.5, 0.5)
	painted.Size = UDim2.fromScale(0.64, 0.36)
	painted.FontFace = PRICE_FONT
	painted.Text = Format.cash(it.price)
	painted.TextColor3 = INK
	painted.TextScaled = true
	painted.Parent = face
	face.Parent = glow

	-- the label hangs off an upright attachment: the rim cylinder is turned on its side, and a
	-- billboard's StudsOffsetWorldSpace follows its adornee's rotation
	local anchor = Instance.new("Attachment")
	anchor.Name = "LabelAnchor"
	anchor.Parent = rim
	anchor.WorldCFrame = origin * CFrame.new(0, LABEL_Y[slot], 0)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.new(9.5, 0, 3.2, 0)
	gui.MaxDistance = 110
	gui.LightInfluence = 0
	gui.Adornee = anchor
	local card = Instance.new("Frame")
	card.Name = "Card"
	card.BackgroundColor3 = Color3.fromRGB(14, 15, 18)
	card.BackgroundTransparency = 0.06
	card.Size = UDim2.fromScale(1, 1)
	card.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0.18, 0)
	corner.Parent = card
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0.04, 0)
	pad.PaddingRight = UDim.new(0.04, 0)
	pad.PaddingTop = UDim.new(0.06, 0)
	pad.PaddingBottom = UDim.new(0.06, 0)
	pad.Parent = card
	local name = Instance.new("TextLabel")
	name.Name = "ItemName"
	name.BackgroundTransparency = 1
	name.Size = UDim2.fromScale(1, 0.56)
	name.FontFace = NAME_FONT
	name.Text = string.upper(it.name)
	name.TextColor3 = Color3.new(1, 1, 1)
	name.TextScaled = true
	name.TextWrapped = true
	name.Parent = card
	local price = Instance.new("TextLabel")
	price.Name = "Price"
	price.BackgroundTransparency = 1
	price.Position = UDim2.fromScale(0, 0.6)
	price.Size = UDim2.fromScale(1, 0.4)
	price.FontFace = PRICE_FONT
	price.Text = Format.cash(it.price)
	price.TextColor3 = STOP
	price.TextScaled = true
	price.Parent = card
	gui.Parent = anchor

	m.Parent = st.folder
	return { model = m, glow = glow, price = price, itemId = it.id, cost = it.price, slot = slot, affordable = nil }
end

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
		local ok = cash >= p.cost
		if ok ~= p.affordable then
			p.affordable = ok
			local c = if ok then GO else STOP
			p.glow.Color = c
			p.price.TextColor3 = c
		end
	end
end

-- Which pad the owner's root is over (flat distance only), and whether they can buy right now.
-- "Over" ignores height so a hop on a pad never reads as stepping off it; buying needs a living,
-- unseated character within jumping height of the slab (not a car, a flyer or a corpse).
local function padUnder(plot: Plots.Plot, st: State, player: Player): (string?, boolean)
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum then
		return nil, false
	end
	local l = Plots.toLocal(plot, root.Position)
	local over: string? = nil
	for id, p in st.pads do
		local c = SLOTS[p.slot]
		local dx, dz = l.X - c.X, l.Z - c.Z
		if dx * dx + dz * dz <= REACH * REACH then
			over = id
			break
		end
	end
	local eligible = hum.Health > 0 and hum.SeatPart == nil and l.Y > -2 and l.Y < MAX_BUY_HEIGHT
	return over, eligible
end

-- Bring the pads in line with what the owner can buy next. A pad stays (in its slot) until its item
-- is bought or stops being buyable; free slots take the cheapest buyable items without a pad.
local function refresh(plot: Plots.Plot)
	local st = stateOf(plot)
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	local list: { Catalog.Item } = if s then Progress.nextItems(s.data.owned, s.data.rebirths) else {}
	local buyable: { [string]: boolean } = {}
	for _, it in list do
		buyable[it.id] = true
	end
	local used: { [number]: boolean } = {}
	local count = 0
	for id, p in st.pads do
		if buyable[id] then
			used[p.slot] = true
			count += 1
		else
			p.model:Destroy()
			st.pads[id] = nil
		end
	end
	for _, it in list do
		if count >= MAX_PADS then
			break
		end
		if not st.pads[it.id] then
			local slot = 1
			while used[slot] do
				slot += 1
			end
			used[slot] = true
			count += 1
			st.pads[it.id] = makePad(plot, st, it, slot)
		end
	end
	-- a pad that just appeared under the owner (standing, mid-hop or seated) must not buy until
	-- they step off it and back on
	st.standing = if owner then (padUnder(plot, st, owner)) else nil
	recolour(plot)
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
	local text = if it and s and s.data.cash < it.price
		then ("Need %s more for the %s"):format(Format.cash(it.price - s.data.cash), it.name)
		else tostring(why or "Can't buy that yet")
	Net.event("Notify"):FireClient(player, text, "Bad")
end

local function poll()
	for _, plot in Plots.list do
		local st = states[plot.index]
		local owner = plot.owner
		if st and owner and next(st.pads) ~= nil then
			local over, eligible = padUnder(plot, st, owner)
			if over ~= st.standing then
				-- moving onto a pad while unable to buy (driving, dead) still counts as being on it,
				-- so getting out of a car on a pad doesn't buy it
				st.standing = over
				if over and eligible then
					task.spawn(tryBuy, plot, owner, over)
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
		if key == "owned" or key == "derived" or key == "rebirths" then
			queue(plot)
		elseif key == "cash" then
			recolour(plot)
		end
	end)
	Players.PlayerRemoving:Connect(function(p)
		lastFail[p] = nil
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
