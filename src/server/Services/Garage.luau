--!strict
-- Parked vehicles: every vehicle the owner has stands on their plot, where it belongs at the HQ's
-- current stage (Config/GarageSlots): bikes in the camp's bike rack, against the workshop's end
-- wall or along the factory's promenade wall; karts and cars in the container, the workshop bays
-- or on the factory lifts; anything left over in a tidy row by the HQ. Walking up to one shows
-- "Take to track" (E) and clicking it does the same: both call VehicleService.spawn, the path of
-- the SpawnVehicle remote, which puts the owner on the start line in that vehicle.
--
-- A display is a static copy of the vehicle's template (ReplicatedStorage.Assets.Vehicles, from
-- BodyKit) in the team livery, every part anchored with no collision, touch or queries, inside one
-- invisible box that players bump into and click (the model's PrimaryPart). Before a vehicle goes
-- in a slot the slot is checked against the built plot: the floor under every tyre is flat and at
-- the expected height, no part of the plot is inside the vehicle's box, and the footprint keeps
-- clear of the buy pads that can still appear, the spawn, the Land keep-outs, the other displays,
-- any vehicle standing there (a parked bike, a car in its exit grace) and (in the overflow rows)
-- the track. A slot that fails is skipped, so a changed HQ moves a vehicle on to its next slot
-- rather than into a wall.
--
-- Only the owner can use the displays: the client Controllers/GarageGate hides the prompt and the
-- click for everyone else (and for the owner while seated), and the server checks again. Everyone
-- sees them. The prompt keeps line of sight on, so it never shows through the HQ's walls; a slot
-- with something in the way of its approach (the bike rack's sign) raises the prompt over it.
--
-- One copy of a vehicle on the plot at a time: a display is taken away while its vehicle is out
-- (VehicleService.active: the owner's model in workspace.Vehicles, a race car or a parked bike
-- included) and built again when that model goes. An empty car goes at once (VehicleService
-- removes it). A bike stays standing where its rider got off, with its Ride prompt, until the
-- owner takes another vehicle out (VehicleService removes it) or has been more than PARK_REACH
-- studs from it for PARK_RETURN seconds: then Garage sends it back (VehicleService.despawn) and
-- it is on its slot again.
--
-- Layout runs when the plot finishes a rebuild (PlotBuild stamps the model's BuiltAt after every
-- claim, purchase, HQ stage, land and rebirth), when passes change (Gold Livery, Robux cars), and
-- shortly after any other ownership change that no rebuild followed. Vehicles keep their slots
-- across relayouts while those still pass and the built plot is the same one (every layer's
-- Signature), so a layout taken against a half-built or older plot is never kept; the box and the
-- label are only rebuilt when a vehicle moves. A layout that a vehicle pushed off a slot is done
-- again from scratch once that vehicle is removed. Without the Flying Car pass a locked
-- Aero-Formula takes the first free car slot after the owner's own vehicles that leaves every
-- doorway open, with a Robux card, and opens the pass purchase instead. Nothing runs per frame (a
-- parked bike is looked at once a second).
--
-- API: Garage.init()
local CollectionService = game:GetService("CollectionService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local GarageSlots = require(Shared.Config.GarageSlots)
local Land = require(Shared.Config.Land)
local Shop = require(Shared.Config.Shop)
local Tracks = require(Shared.Config.Tracks)
local Vehicles = require(Shared.Config.Vehicles)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local BodyKit = require(Shared.Vehicle.BodyKit)
local Builder = require(script.Parent.Parent.Build.Builder)
local PlayerData = require(script.Parent.PlayerData)
local Plots = require(script.Parent.Plots)
local VehicleService = require(script.Parent.VehicleService)

local Garage = {}

local FOLDER_NAME = "Garage" -- under each plot model, beside Layers and BuyPads
local PROMPT_TAG = "GarageDisplayPrompt" -- client GarageGate shows these to the owner only
local CLICK_TAG = "GarageDisplayClick"
local SHOWCASE_VEHICLE = "AeroFormula"
local SHOWCASE_PASS = "FlyingCar"
local GOLD_LIVERY = Color3.fromHex("#D4AF37") -- VehicleService's Gold Livery primary

local FALLBACK_DELAY = 1.5 -- an ownership change with no rebuild after it relays out after this
local USE_GAP = 0.6 -- seconds between uses per player (the prompt and the click can both fire)
local PROMPT_GAP = 3 -- seconds between Robux prompts from the showcase, per player
local SOLID_RETRY = 1 -- a box that would trap a player or a vehicle stays walk-through, checked again after this
local CLICK_DISTANCE = 32 -- client GarageGate restores this for the owner
local PROMPT_REACH = 10 -- prompt distance; long cars add half their length past 10 studs
local LABEL_MAX_DISTANCE = 60
local LABEL_UP = 1.6 -- label centre above the vehicle's roof
local PROMPT_UP = 0.3 -- prompt anchor this far over the box's top face (a sight line from above clears the box)
local PARK_REACH = 40 -- a parked bike whose owner is farther away than this...
local PARK_RETURN = 20 -- ...for this many seconds goes back to its slot
local PARK_POLL = 1

-- placement checks against the built plot
local RAY_UP = 2 -- floor rays start this far above the slot's nominal floor
local RAY_DOWN = 4.5
local FLOOR_FLAT = 0.12 -- every tyre's floor within this of the others
local FLOOR_OFF = 0.6 -- and the highest within this of the slot's nominal floor
local BOX_LIFT = 0.15 -- the clearance box starts this far above the floor (floor paint and mats)
local BOX_MARGIN = 0.1 -- and is this much bigger than the vehicle all round
local SEAT_LIFT = 0.02 -- tyres stand this far above the floor (no shared faces)
local CORNER_INSET = 0.35 -- floor rays at the box corners when a template has no tyres
local INVISIBLE = 0.99 -- parts at least this transparent are not obstacles (zones, markers)
local VEHICLE_ROOM = Vector3.new(1, 1, 1) -- a box goes solid once no vehicle is within half a stud of it
local HOOP_TOP = Vector3.new(0.2, 0.2, 1.4) -- Build/Facility bikeRack: the top bar of each hoop

-- Kit palette (client UI/Kit), repeated here because server code cannot require client modules
local OUTLINE = Color3.fromRGB(20, 20, 30)
local INK = Color3.fromRGB(24, 26, 40)
local WHITE = Color3.new(1, 1, 1)
local ROBUX = Color3.fromRGB(0, 176, 111)
local ROBUX_GLYPH = utf8.char(0xE002) -- drawn in BuilderSans
local BUILDER = "rbxasset://fonts/families/BuilderSans.json"
local TITLE_FONT = Font.fromEnum(Enum.Font.FredokaOne)
local BODY_FONT = Font.new(BUILDER, Enum.FontWeight.Bold)
local NAME_SIZE = 16
local NAME_H = 34

type Slot = GarageSlots.Slot
type Rect = GarageSlots.Rect

-- A template made ready to copy: stripped, anchored, standing on its tyres at y = 0.
type Prepared = {
	id: string, -- Vehicles id
	body: Model,
	cx: number, -- footprint centre in template space
	cz: number,
	w: number, -- across (template X)
	l: number, -- along the nose (template Z)
	h: number, -- roof above the tyres' floor
	contacts: { Vector2 }, -- tyre contact points (x, z), template space
}

type Placement = {
	slot: Slot,
	slide: number,
	x: number, -- footprint centre, plot-local
	z: number,
	floorY: number,
	rect: Rect,
	sig: string,
}

type Display = {
	key: string,
	vehicle: Vehicles.Vehicle,
	locked: boolean,
	placement: Placement,
	model: Model?,
}

type Rack = { layer: Instance, hoops: { number }, z: number }

type PlotState = {
	plot: Plots.Plot,
	displays: { [string]: Display },
	layoutKey: string,
	livery: string,
	queued: boolean,
	visQueued: boolean,
	changedAt: number,
	builtAt: number,
	rack: Rack?,
	blockers: { [Instance]: boolean }, -- vehicles that pushed the last layout off a slot
}

type Ctx = {
	plot: Plots.Plot,
	ownerId: number,
	tier: number,
	pads: { { number } },
	keep: { Land.Rect },
	land: Land.Rect,
	trackHalf: number,
	rays: RaycastParams,
	overlap: OverlapParams,
	vehicles: Instance?, -- workspace.Vehicles
	blockers: { [Instance]: boolean },
	placed: { Rect },
	taken: { [string]: boolean },
}

type Want = { key: string, vehicle: Vehicles.Vehicle, locked: boolean, prep: Prepared }

local states: { [number]: PlotState } = {}
local prepared: { [string]: Prepared } = {}
local layouts: { [string]: Land.Layout } = {}
local lastUse: { [Player]: number } = {}
local lastPrompt: { [Player]: number } = {}
local vehicleQuery = OverlapParams.new() -- workspace.Vehicles only, for boxes going solid
vehicleQuery.FilterType = Enum.RaycastFilterType.Include
vehicleQuery.MaxParts = 1
local vehicleQueryFolder: Instance? = nil
local livePrice: number? = nil -- the Flying Car pass in Robux, once MarketplaceService answers
local priceBusy = false
local priceWaiting: { TextLabel } = {}

local function notify(player: Player, text: string, kind: string)
	Net.event("Notify"):FireClient(player, text, kind)
end

local function owns(s: PlayerData.Session, v: Vehicles.Vehicle): boolean
	if v.pass then
		return s.passes[v.pass] == true
	end
	return s.data.owned[Catalog.vehicleItemId(v.id)] == true
end

local function livery(plot: Plots.Plot, s: PlayerData.Session): (Color3, Color3, Color3, string)
	local team = plot.team
	local gold = s.passes.GoldLivery == true
	local primary = if gold then GOLD_LIVERY else Color3.fromHex(team.primary)
	return primary, Color3.fromHex(team.secondary), Color3.fromHex(team.accent), if gold then "gold" else team.id
end

-- ─────────────────────────────── templates ───────────────────────────────

-- Model-space box of every visible part.
local function bounds(root: Instance): (Vector3, Vector3)
	local lo = Vector3.new(math.huge, math.huge, math.huge)
	local hi = -lo
	for _, d in root:GetDescendants() do
		if d:IsA("BasePart") and d.Transparency < INVISIBLE then
			local cf, half = d.CFrame, d.Size / 2
			for _, sx in { -1, 1 } do
				for _, sy in { -1, 1 } do
					for _, sz in { -1, 1 } do
						local c = cf:PointToWorldSpace(Vector3.new(half.X * sx, half.Y * sy, half.Z * sz))
						lo = lo:Min(c)
						hi = hi:Max(c)
					end
				end
			end
		end
	end
	return lo, hi
end

local function strippable(d: Instance): boolean
	return d:IsA("JointInstance")
		or d:IsA("WeldConstraint")
		or d:IsA("Constraint")
		or d:IsA("BaseScript")
		or d:IsA("ModuleScript")
		or d:IsA("Seat")
		or d:IsA("VehicleSeat")
		or d:IsA("ProximityPrompt")
		or d:IsA("ClickDetector")
		or d:IsA("Sound")
end

-- The template as VehicleService builds its body (pivot at the origin, scaled to the ladder
-- length when it is more than 20 % off), then frozen: nothing collides, touches or is hit by
-- rays, so only the display's box is solid and clickable. Cached per vehicle; a template that is
-- not published yet is asked for again on the next layout.
local function prepare(v: Vehicles.Vehicle): Prepared?
	local hit = prepared[v.id]
	if hit then
		return hit
	end
	local assets = ReplicatedStorage:FindFirstChild("Assets")
	local lib = assets and assets:FindFirstChild("Vehicles")
	local template = lib and lib:FindFirstChild(v.asset)
	if not (template and template:IsA("Model")) then
		return nil
	end
	local body = template:Clone()
	body.Name = "Body"
	local strip: { Instance } = {}
	for _, d in body:GetDescendants() do
		if strippable(d) then
			table.insert(strip, d)
		end
	end
	for _, d in strip do
		d:Destroy()
	end
	body:PivotTo(CFrame.identity)
	local ext = body:GetExtentsSize()
	if ext.Z > 0.5 and math.abs(ext.Z - v.length) / v.length > 0.2 then
		local ok, err = pcall(function()
			body:ScaleTo(body:GetScale() * v.length / ext.Z)
			body:PivotTo(CFrame.identity)
		end)
		if not ok then
			warn("[Garage] could not scale " .. v.asset .. ": " .. tostring(err))
		end
	end
	body.PrimaryPart = nil
	body.WorldPivot = CFrame.identity
	local tyres: { BasePart } = {}
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false -- (only allowed once CanCollide is off)
			d.CanTouch = false
		elseif d:IsA("Model") and string.sub(d.Name, 1, 6) == "Wheel_" then
			local tyre = d.PrimaryPart or d:FindFirstChild("Tyre")
			if tyre and tyre:IsA("BasePart") then
				table.insert(tyres, tyre)
			end
		end
	end
	-- stand it on its tyres (a tyre is a cylinder sized (width, 2r, 2r) along the axle)
	local dy: number
	if #tyres > 0 then
		dy = 0
		for _, t in tyres do
			dy += t.Position.Y - t.Size.Y / 2
		end
		dy /= #tyres
	else
		local lo = bounds(body)
		dy = lo.Y
	end
	if math.abs(dy) > 1e-3 then
		body:PivotTo(CFrame.new(0, -dy, 0))
		body.WorldPivot = CFrame.identity
	end
	local lo, hi = bounds(body)
	if hi.X <= lo.X or hi.Z <= lo.Z then
		return nil
	end
	local contacts: { Vector2 } = {}
	for _, t in tyres do
		table.insert(contacts, Vector2.new(t.Position.X, t.Position.Z))
	end
	local p: Prepared = {
		id = v.id,
		body = body,
		cx = (lo.X + hi.X) / 2,
		cz = (lo.Z + hi.Z) / 2,
		w = hi.X - lo.X,
		l = hi.Z - lo.Z,
		h = math.max(hi.Y, 0.5),
		contacts = contacts,
	}
	prepared[v.id] = p
	return p
end

-- ─────────────────────────────── slots ───────────────────────────────

-- Builder's structure spots as plot-local rects, the input Land.padLayout takes. This and
-- layoutFor are line for line BuyPads' own (spotRects, layoutFor), so the footprints keep clear of
-- the very spots the pads stand on; keep the two in step until BuyPads exports its layout.
local function spotRects(plot: Plots.Plot, tier: number): { [string]: Land.SpotRect }
	local out: { [string]: Land.SpotRect } = {}
	for key, s in Builder.spots(plot, tier) do
		local cf = plot.origin:ToObjectSpace(s.cframe)
		local p, rv = cf.Position, cf.RightVector
		out[key] = { x = p.X, z = p.Z, ax = rv.X, az = rv.Z, hl = s.length / 2, hd = s.depth / 2 }
	end
	return out
end

-- Where every buy pad can stand: the same deterministic layout BuyPads uses.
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

local function nearly(a: Vector3, b: Vector3): boolean
	return (a - b).Magnitude < 0.05
end

-- The camp's bike rack as built (hoop X positions and the rail's Z), read off the layer that
-- holds it and cached on that layer until it is rebuilt. Falls back to Config/GarageSlots.
local function rackSlots(ps: PlotState, layers: Instance): { Slot }
	local r = ps.rack
	if not (r and r.layer.Parent == layers) then
		r = nil
		for _, layer in layers:GetChildren() do
			if layer:FindFirstChild("BikeRack", true) then
				local xs: { number } = {}
				local zSum = 0
				for _, d in layer:GetDescendants() do
					if d:IsA("BasePart") and d.Name == "BikeRack" and nearly(d.Size, HOOP_TOP) then
						local p = ps.plot.origin:PointToObjectSpace(d.Position)
						table.insert(xs, math.floor(p.X * 100 + 0.5) / 100)
						zSum += p.Z
					end
				end
				if #xs >= 2 then
					r = { layer = layer, hoops = xs, z = math.floor(zSum / #xs * 100 + 0.5) / 100 }
				end
				break
			end
		end
		ps.rack = r
	end
	if r then
		return GarageSlots.rack(r.hoops, r.z)
	end
	return GarageSlots.rack(GarageSlots.RACK_HOOPS, GarageSlots.RACK_Z)
end

local function ofKind(list: { Slot }, kind: string): { Slot }
	local out: { Slot } = {}
	for _, s in list do
		if s.kind == kind then
			table.insert(out, s)
		end
	end
	return out
end

-- ─────────────────────────────── placement ───────────────────────────────

local function makeCtx(plot: Plots.Plot, owner: Player, s: PlayerData.Session, layers: Instance): Ctx
	local tier, stage = s.derived.trackTier, s.derived.facilityStage
	local l = layoutFor(plot, tier, stage)
	-- every pad that can still appear: items not owned yet (a pad keeps its spot until bought)
	-- and the Robux pads; the spawn mat counts as one
	local pads: { { number } } = {}
	for id, spot in l.items do
		if s.data.owned[id] ~= true then
			table.insert(pads, { spot.x, spot.z })
		end
	end
	for _, spot in l.robux do
		table.insert(pads, { spot.x, spot.z })
	end
	local sx, sz = Land.spawn(tier) -- (x, z, y)
	table.insert(pads, { sx, sz })

	local rays = RaycastParams.new()
	rays.FilterType = Enum.RaycastFilterType.Include
	rays.FilterDescendantsInstances = { layers }
	rays.RespectCanCollide = true
	local overlap = OverlapParams.new()
	overlap.FilterType = Enum.RaycastFilterType.Include
	local include: { Instance } = { layers }
	local padFolder = plot.model:FindFirstChild("BuyPads")
	if padFolder then
		table.insert(include, padFolder)
	end
	local vehicles = workspace:FindFirstChild("Vehicles")
	if vehicles then
		table.insert(include, vehicles)
	end
	overlap.FilterDescendantsInstances = include
	return {
		plot = plot,
		ownerId = owner.UserId,
		tier = tier,
		pads = pads,
		keep = Land.keepOuts(tier, stage),
		land = Land.ownedRect(s.data.owned),
		trackHalf = Tracks.byTier(tier).width / 2,
		rays = rays,
		overlap = overlap,
		vehicles = vehicles,
		blockers = {},
		placed = {},
		taken = {},
	}
end

-- Highest floor under the tyres, or nil when it is missing, uneven or not at the slot's height.
local function floorUnder(c: Ctx, slot: Slot, x: number, z: number, p: Prepared): number?
	local rot = CFrame.Angles(0, math.rad(slot.yaw), 0)
	local offsets: { Vector3 } = {}
	if #p.contacts > 0 then
		for _, t in p.contacts do
			table.insert(offsets, rot:PointToWorldSpace(Vector3.new(t.X - p.cx, 0, t.Y - p.cz)))
		end
	else
		local hx, hz = math.max(p.w / 2 - CORNER_INSET, 0), math.max(p.l / 2 - CORNER_INSET, 0)
		for _, ax in { -1, 1 } do
			for _, az in { -1, 1 } do
				table.insert(offsets, rot:PointToWorldSpace(Vector3.new(ax * hx, 0, az * hz)))
			end
		end
	end
	local origin = c.plot.origin
	local down = origin:VectorToWorldSpace(Vector3.new(0, -RAY_DOWN, 0))
	local lo, hi = math.huge, -math.huge
	for _, o in offsets do
		local from = origin:PointToWorldSpace(Vector3.new(x + o.X, slot.y + RAY_UP, z + o.Z))
		local hit = workspace:Raycast(from, down, c.rays)
		if not hit then
			return nil
		end
		local y = origin:PointToObjectSpace(hit.Position).Y
		lo = math.min(lo, y)
		hi = math.max(hi, y)
	end
	if hi - lo > FLOOR_FLAT or math.abs(hi - slot.y) > FLOOR_OFF then
		return nil
	end
	return hi
end

-- The model in workspace.Vehicles that a part belongs to, if any.
local function vehicleOf(c: Ctx, part: BasePart): Instance?
	local folder = c.vehicles
	if not folder or not part:IsDescendantOf(folder) then
		return nil
	end
	local node: Instance = part
	local parent = node.Parent
	while parent and parent ~= folder do
		node = parent
		parent = node.Parent
	end
	return node
end

-- Is anything inside the vehicle's box: a visible part of the plot, a buy pad, or a vehicle (its
-- chassis is invisible, so any part counts) other than the owner's own copy of this one, whose
-- display is hidden while it is out?
local function blocked(c: Ctx, slot: Slot, x: number, z: number, floorY: number, p: Prepared): boolean
	local bottom = floorY + BOX_LIFT
	local top = floorY + p.h + BOX_MARGIN
	local cf = c.plot.origin * CFrame.new(x, (bottom + top) / 2, z) * CFrame.Angles(0, math.rad(slot.yaw), 0)
	local size = Vector3.new(p.w + 2 * BOX_MARGIN, top - bottom, p.l + 2 * BOX_MARGIN)
	for _, part in workspace:GetPartBoundsInBox(cf, size, c.overlap) do
		local car = vehicleOf(c, part)
		if car then
			if car:GetAttribute("VehicleId") ~= p.id or car:GetAttribute("OwnerUserId") ~= c.ownerId then
				c.blockers[car] = true
				return true
			end
		elseif part.Transparency < INVISIBLE then
			return true
		end
	end
	return false
end

local function clearOfTrack(c: Ctx, x: number, z: number, p: Prepared): boolean
	local reach = math.sqrt(p.w * p.w + p.l * p.l) / 2
	return Land.distToTrack(c.tier, x, z) - reach >= c.trackHalf + GarageSlots.TRACK_CLEAR
end

-- One candidate: the cheap plan checks first, then the rays and the box against the built plot.
local function tryAt(c: Ctx, slot: Slot, slide: number, p: Prepared): Placement?
	local x, z = GarageSlots.centre(slot, slide, p.l)
	local r = GarageSlots.rect(x, z, slot.yaw, p.w, p.l)
	if
		not GarageSlots.insideLand(r, c.land)
		or not GarageSlots.clearOfPads(r, c.pads)
		or not GarageSlots.clearOfKeepOuts(r, c.keep, slot.home)
		or not GarageSlots.clearOfPlaced(r, c.placed)
		or (slot.kind == "Any" and not clearOfTrack(c, x, z, p))
	then
		return nil
	end
	local floorY = floorUnder(c, slot, x, z, p)
	if not floorY or blocked(c, slot, x, z, floorY, p) then
		return nil
	end
	return {
		slot = slot,
		slide = slide,
		x = x,
		z = z,
		floorY = floorY,
		rect = r,
		sig = ("%s|%.2f|%.2f|%.2f|%.2f"):format(slot.key, x, z, floorY, slot.yaw),
	}
end

local function take(c: Ctx, pl: Placement)
	c.taken[pl.slot.key] = true
	table.insert(c.placed, pl.rect)
end

local function firstFit(c: Ctx, lists: { { Slot } }, p: Prepared): Placement?
	for _, list in lists do
		for _, slot in list do
			if not c.taken[slot.key] and GarageSlots.fits(slot, p.w, p.l) then
				for _, off in slot.slide do
					local pl = tryAt(c, slot, off, p)
					if pl then
						return pl
					end
				end
			end
		end
	end
	return nil
end

-- ─────────────────────────────── display models ───────────────────────────────

local function folderOf(plot: Plots.Plot): Folder
	local f = plot.model:FindFirstChild(FOLDER_NAME)
	if f and f:IsA("Folder") then
		return f
	end
	local nf = Instance.new("Folder")
	nf.Name = FOLDER_NAME
	nf.Parent = plot.model
	return nf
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

-- Fixed pixel size, so text renders at exact sizes; PadFX shrinks the card with distance.
local function billboard(anchor: Attachment, w: number, h: number, tag: string): (BillboardGui, Frame)
	local gui = Instance.new("BillboardGui")
	gui.Name = "Label"
	gui.Size = UDim2.fromOffset(w, h)
	gui.MaxDistance = LABEL_MAX_DISTANCE
	gui.LightInfluence = 0
	gui.Adornee = anchor
	gui.Parent = anchor
	CollectionService:AddTag(gui, tag)
	local card = Instance.new("Frame")
	card.Name = "Card"
	card.Size = UDim2.fromOffset(w - 6, h - 6)
	card.Position = UDim2.fromOffset(3, 3)
	card.Parent = gui
	return gui, card
end

-- White card with the vehicle's name.
local function nameLabel(anchor: Attachment, name: string): BillboardGui
	local caps = string.upper(name)
	local textW = TextService:GetTextSize(caps, NAME_SIZE, Enum.Font.FredokaOne, Vector2.new(1000, 100)).X
	local w = 2 * math.ceil((textW + 30) / 2)
	local gui, card = billboard(anchor, w, NAME_H, "PadLabel")
	card.BackgroundColor3 = WHITE
	corner(card, 12)
	outline(card, 2, Enum.ApplyStrokeMode.Border)
	local t = text(card, "Name", TITLE_FONT, NAME_SIZE, INK)
	t.Size = UDim2.fromScale(1, 1)
	t.Text = caps
	return gui
end

local function robuxRich(price: number): string
	return ('<font family="%s" weight="bold">%s</font> %s'):format(BUILDER, ROBUX_GLYPH, Format.commas(price))
end

-- The pass's live price once MarketplaceService has answered (asked once per server); the config
-- price until then, and always for a 0 id (never sent to MarketplaceService).
local function fetchPrice(label: TextLabel)
	local pass = Shop.PassByKey[SHOWCASE_PASS]
	if not pass or pass.id == 0 then
		return
	end
	local known = livePrice
	if known then
		label.Text = robuxRich(known)
		return
	end
	table.insert(priceWaiting, label)
	if priceBusy then
		return
	end
	priceBusy = true
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(pass.id, Enum.InfoType.GamePass)
		end)
		priceBusy = false
		local n = ok and type(info) == "table" and tonumber(info.PriceInRobux)
		local waiting = priceWaiting
		priceWaiting = {}
		if n then
			livePrice = n
			for _, l in waiting do
				if l.Parent then
					l.Text = robuxRich(n)
				end
			end
		end
	end)
end

-- Robux-green card on the locked showcase, as on the Robux pads (BuyPads), bobbing (PadFX).
local function showcaseLabel(anchor: Attachment): BillboardGui
	local pass = Shop.PassByKey[SHOWCASE_PASS]
	local gui, card = billboard(anchor, 154, 84, "RobuxPadLabel")
	gui:SetAttribute("BobAmplitude", 0.35)
	gui:SetAttribute("BobPeriod", 1.6)
	card.BackgroundColor3 = ROBUX
	corner(card, 13)
	outline(card, 3, Enum.ApplyStrokeMode.Border)
	local title = text(card, "Title", TITLE_FONT, 21, WHITE)
	title.Position = UDim2.fromOffset(6, 2)
	title.Size = UDim2.new(1, -12, 0, 26)
	title.Text = "FLYING CAR"
	outline(title, 2, Enum.ApplyStrokeMode.Contextual) -- 21 px light text
	local sub = text(card, "Sub", BODY_FONT, 14, WHITE)
	sub.Position = UDim2.fromOffset(6, 27)
	sub.Size = UDim2.new(1, -12, 0, 18)
	sub.Text = "FLY ANYWHERE"
	local pill = Instance.new("Frame")
	pill.Name = "PricePill"
	pill.AnchorPoint = Vector2.new(0.5, 1)
	pill.Position = UDim2.new(0.5, 0, 1, -6)
	pill.Size = UDim2.fromOffset(92, 26)
	pill.BackgroundColor3 = WHITE
	pill.Parent = card
	corner(pill, 13)
	outline(pill, 2, Enum.ApplyStrokeMode.Border)
	local price = text(pill, "Price", TITLE_FONT, 18, ROBUX)
	price.Size = UDim2.fromScale(1, 1)
	price.RichText = true
	price.Text = robuxRich(if pass then pass.price else 0)
	fetchPrice(price)
	return gui
end

-- Is any player's root, or any vehicle, inside (or right next to) a box?
local function occupied(cf: CFrame, size: Vector3): boolean
	for _, p in Players:GetPlayers() do
		local char = p.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if root and root:IsA("BasePart") then
			local l = cf:PointToObjectSpace(root.Position)
			if math.abs(l.X) < size.X / 2 + 1.5 and math.abs(l.Z) < size.Z / 2 + 1.5 and math.abs(l.Y) < size.Y / 2 + 3 then
				return true
			end
		end
	end
	local folder = workspace:FindFirstChild("Vehicles")
	if folder then
		if vehicleQueryFolder ~= folder then
			vehicleQueryFolder = folder
			vehicleQuery.FilterDescendantsInstances = { folder }
		end
		if #workspace:GetPartBoundsInBox(cf, size + VEHICLE_ROOM, vehicleQuery) > 0 then
			return true
		end
	end
	return false
end

-- A box built round someone (or a vehicle) stays walk-through until they have moved out of it.
local function settleSolid(box: BasePart)
	if not box.Parent then
		return
	end
	if occupied(box.CFrame, box.Size) then
		task.delay(SOLID_RETRY, settleSolid, box)
		return
	end
	box.CanCollide = true
end

local function promptShowcase(player: Player)
	local now = os.clock()
	local last = lastPrompt[player]
	if last and now - last < PROMPT_GAP then
		return
	end
	lastPrompt[player] = now
	local pass = Shop.PassByKey[SHOWCASE_PASS]
	if not pass then
		return
	end
	if pass.id == 0 then
		notify(player, ("%s is coming soon. The shop opens when the game launches!"):format(pass.name), "Info")
		return
	end
	local ok, err = pcall(function()
		MarketplaceService:PromptGamePassPurchase(player, pass.id)
	end)
	if not ok then
		warn("[Garage] Flying Car prompt failed: " .. tostring(err))
		notify(player, "The shop could not open. Please try again.", "Bad")
	end
end

-- The prompt and the click both land here.
local function onUse(ps: PlotState, key: string, who: Player)
	local d = ps.displays[key]
	if not d or not d.model then
		return
	end
	local now = os.clock()
	local last = lastUse[who]
	if last and now - last < USE_GAP then
		return
	end
	lastUse[who] = now
	local plot = ps.plot
	if plot.owner ~= who or Plots.of(who) ~= plot then
		notify(who, "This is another team's garage. Yours is on your own plot.", "Info")
		return
	end
	if d.locked then
		promptShowcase(who)
		return
	end
	local id = d.vehicle.id
	task.spawn(function()
		local ok, why = VehicleService.spawn(who, id)
		if not ok and who.Parent then
			notify(who, why or "That vehicle can't go out right now", if why == "One moment" then "Info" else "Bad")
		end
	end)
end

local function buildDisplay(ps: PlotState, d: Display): Model?
	local plot = ps.plot
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	local p = prepare(d.vehicle)
	if not owner or not s or not p then
		return nil
	end
	local v = d.vehicle
	local pl = d.placement
	local base = plot.origin * CFrame.new(pl.x, pl.floorY + SEAT_LIFT, pl.z) * CFrame.Angles(0, math.rad(pl.slot.yaw), 0)

	local model = Instance.new("Model")
	model.Name = (if d.locked then "Showcase_" else "Parked_") .. v.id
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("VehicleId", v.id)
	model:SetAttribute("OwnerUserId", owner.UserId)
	model:SetAttribute("Locked", d.locked)
	model:SetAttribute("Slot", pl.slot.key)

	local body = p.body:Clone()
	local primary, secondary, accent = livery(plot, s)
	BodyKit.paint(body, primary, secondary, accent)
	body:PivotTo(base * CFrame.new(-p.cx, 0, -p.cz))
	body.Parent = model

	-- the one solid, clickable part: an invisible box round the vehicle
	local box = Instance.new("Part")
	box.Name = "Hitbox"
	box.Size = Vector3.new(p.w, p.h, p.l)
	box.CFrame = base * CFrame.new(0, p.h / 2, 0)
	box.Transparency = 1
	box.Anchored = true
	box.CanTouch = false
	box.CastShadow = false
	box.CanQuery = true
	box.CanCollide = not occupied(box.CFrame, box.Size)
	box.Parent = model
	model.PrimaryPart = box

	-- line of sight stays on (the default), so the prompt never shows through the HQ's walls to
	-- someone outside; the anchor hangs just over the box, or at the slot's promptY above the floor
	-- when that is higher (the bike rack's sign stands between its bikes and the track side), and
	-- the copy's own parts take no queries. The box centre is SEAT_LIFT + p.h / 2 over the floor.
	local promptUp = p.h / 2 + PROMPT_UP
	local promptY = pl.slot.promptY
	if promptY then
		promptUp = math.max(promptUp, promptY - SEAT_LIFT - p.h / 2)
	end
	local promptAt = Instance.new("Attachment")
	promptAt.Name = "PromptAnchor"
	promptAt.Position = Vector3.new(0, promptUp, 0)
	promptAt.Parent = box
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TakeToTrack"
	prompt.ActionText = if d.locked then "Buy with Robux" else "Take to track"
	prompt.ObjectText = v.name
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = math.max(PROMPT_REACH, p.l / 2 + 4)
	prompt.Parent = promptAt
	CollectionService:AddTag(prompt, PROMPT_TAG)
	local click = Instance.new("ClickDetector")
	click.Name = "TakeToTrackClick"
	click.MaxActivationDistance = CLICK_DISTANCE
	click.Parent = box
	CollectionService:AddTag(click, CLICK_TAG)
	local key = d.key
	prompt.Triggered:Connect(function(who: Player)
		onUse(ps, key, who)
	end)
	click.MouseClick:Connect(function(who: Player)
		onUse(ps, key, who)
	end)

	local labelAt = Instance.new("Attachment")
	labelAt.Name = "LabelAnchor"
	-- measured from the prompt anchor so the prompt never sits on the card (the showcase card is
	-- taller and bobs), and raised to the slot's labelY above the floor when that is higher (the
	-- container's back kart, whose tag would stack behind the front one's from the doors)
	local labelUp = promptUp + (if d.locked then LABEL_UP + 1.6 else LABEL_UP + 0.8)
	local labelY = pl.slot.labelY
	if labelY then
		labelUp = math.max(labelUp, labelY - SEAT_LIFT - p.h / 2)
	end
	-- the box's -Z is the nose (the template's nose points to -Z)
	local ahead = math.clamp(pl.slot.labelAhead or 0, 0, math.max(0, p.l / 2 - 0.5))
	labelAt.Position = Vector3.new(0, labelUp, -ahead)
	labelAt.Parent = box
	local label = if d.locked then showcaseLabel(labelAt) else nameLabel(labelAt, v.name)
	if pl.slot.labelWhole then
		-- client PadFX draws the card only whole (LabelSight); set before the model is parented
		label:SetAttribute("ShowWhole", true)
	end

	model.Parent = folderOf(plot)
	if not box.CanCollide then
		task.delay(SOLID_RETRY, settleSolid, box)
	end
	return model
end

local function destroyModel(d: Display)
	local m = d.model
	d.model = nil
	if m then
		m:Destroy()
	end
end

local function clearAll(ps: PlotState)
	for _, d in ps.displays do
		destroyModel(d)
	end
	ps.displays = {}
	ps.layoutKey = ""
	ps.rack = nil
	ps.blockers = {}
	local f = ps.plot.model:FindFirstChild(FOLDER_NAME)
	if f then
		f:ClearAllChildren()
	end
end

-- ─────────────────────────────── layout ───────────────────────────────

-- Shown unless its vehicle is out: the owner's model in workspace.Vehicles (a parked bike too).
local function refreshVisibility(ps: PlotState)
	local owner = ps.plot.owner
	if not owner then
		return
	end
	local car = VehicleService.active(owner)
	local outId = car and car:GetAttribute("VehicleId")
	for _, d in ps.displays do
		local show = d.locked or d.vehicle.id ~= outId
		if show and not d.model then
			d.model = buildDisplay(ps, d)
		elseif not show and d.model then
			destroyModel(d)
		end
	end
end

-- The built plot a layout is taken against: track tier, HQ stage and every layer's Signature
-- (Builder stamps one on each layer model). A layout taken mid-rebuild, or against the plot as it
-- was before a claim or a purchase, has a different key from the finished build, so it is never
-- kept. No layer depends on which vehicles are owned, so buying one keeps everyone's slot.
local function builtKey(tier: number, stage: number, layers: Instance): string
	local sigs: { string } = {}
	for _, layer in layers:GetChildren() do
		table.insert(sigs, layer.Name .. "=" .. tostring(layer:GetAttribute("Signature")))
	end
	table.sort(sigs)
	return ("%d:%d|%s"):format(tier, stage, table.concat(sigs, ";"))
end

local function relayout(ps: PlotState)
	local plot = ps.plot
	local owner = plot.owner
	local s = owner and PlayerData.get(owner)
	local layers = plot.model:FindFirstChild("Layers")
	if not owner or not s or not layers then
		clearAll(ps)
		return
	end
	local tier, stage = s.derived.trackTier, s.derived.facilityStage
	local layoutKey = builtKey(tier, stage, layers)
	local c = makeCtx(plot, owner, s, layers)

	-- what to park: every owned vehicle in ladder order, then the locked showcase
	local wants: { Want } = {}
	for _, v in Vehicles.List do
		if owns(s, v) then
			local p = prepare(v)
			if p then
				table.insert(wants, { key = v.id, vehicle = v, locked = false, prep = p })
			end
		end
	end
	local showcase: Want? = nil
	local aero = Vehicles.ById[SHOWCASE_VEHICLE]
	if aero and not owns(s, aero) then
		local p = prepare(aero)
		if p then
			showcase = { key = "Showcase_" .. aero.id, vehicle = aero, locked = true, prep = p }
		end
	end

	-- where it can go: the garage slots for its kind, then the overflow row
	local bikeSlots = if math.clamp(stage, 0, 2) == 0 then rackSlots(ps, layers) else ofKind(GarageSlots.forStage(stage), "Bike")
	local carSlots = ofKind(GarageSlots.carsForStage(stage), "Car")
	local overflow = GarageSlots.overflow(stage)
	local byKey: { [string]: Slot } = {}
	for _, list in { bikeSlots, carSlots, overflow } do
		for _, slot in list do
			byKey[slot.key] = slot
		end
	end

	local result: { [string]: Placement } = {}
	-- 1. vehicles keep the slot they are in while it still passes (the same built plot)
	if ps.layoutKey == layoutKey then
		for _, w in wants do
			local d = ps.displays[w.key]
			local slot = d and byKey[d.placement.slot.key]
			if d and slot and not c.taken[slot.key] then
				local pl = tryAt(c, slot, d.placement.slide, w.prep)
				if pl then
					take(c, pl)
					result[w.key] = pl
				end
			end
		end
	end
	-- 2. the rest take the first free slot that passes
	local homeless: { string } = {}
	for _, w in wants do
		if not result[w.key] then
			local own = if w.vehicle.seat == "Bike" then bikeSlots else carSlots
			local pl = firstFit(c, { own, overflow }, w.prep)
			if pl then
				take(c, pl)
				result[w.key] = pl
			else
				table.insert(homeless, w.vehicle.id)
			end
		end
	end
	if #homeless > 0 then
		warn(("[Garage] plot %d: no clean slot for %s"):format(plot.index, table.concat(homeless, ", ")))
	end
	-- 3. the showcase, only where it fits cleanly after the owner's own vehicles, and never across
	-- a doorway (a locked car must not shut a workshop bay)
	if showcase then
		local open: { Slot } = {}
		for _, slot in carSlots do
			if not slot.door then
				table.insert(open, slot)
			end
		end
		local pl = firstFit(c, { open, overflow }, showcase.prep)
		if pl then
			result[showcase.key] = pl
			table.insert(wants, showcase)
		end
	end
	-- a vehicle in the way pushed something off its slot: lay out from scratch once it goes
	ps.blockers = c.blockers
	ps.layoutKey = if next(c.blockers) == nil then layoutKey else ""

	-- apply: drop what left or moved, add what is new, repaint on a livery change
	local primary, secondary, accent, liveryKey = livery(plot, s)
	local repaint = ps.livery ~= liveryKey
	ps.livery = liveryKey
	for k, d in ps.displays do
		local pl = result[k]
		if not pl or pl.sig ~= d.placement.sig then
			destroyModel(d)
			ps.displays[k] = nil
		end
	end
	for _, w in wants do
		local pl = result[w.key]
		if pl then
			local d = ps.displays[w.key]
			if not d then
				ps.displays[w.key] = { key = w.key, vehicle = w.vehicle, locked = w.locked, placement = pl, model = nil }
			else
				d.placement = pl
				local body = d.model and d.model:FindFirstChild("Body")
				if repaint and body then
					BodyKit.paint(body, primary, secondary, accent)
				end
			end
		end
	end
	refreshVisibility(ps)
end

local function stateOf(plot: Plots.Plot): PlotState
	local existing = states[plot.index]
	if existing then
		return existing
	end
	local ps: PlotState = {
		plot = plot,
		displays = {},
		layoutKey = "",
		livery = "",
		queued = false,
		visQueued = false,
		changedAt = 0,
		builtAt = 0,
		rack = nil,
		blockers = {},
	}
	states[plot.index] = ps
	return ps
end

-- Coalesced: any number of triggers in one frame give one layout.
local function queue(ps: PlotState)
	if ps.queued then
		return
	end
	ps.queued = true
	task.defer(function()
		ps.queued = false
		local ok, err = pcall(relayout, ps)
		if not ok then
			warn(("[Garage] layout on plot %d failed: %s"):format(ps.plot.index, tostring(err)))
		end
	end)
end

-- An ownership change: a rebuild normally follows (BuiltAt) and lays out; if none has after
-- FALLBACK_DELAY, lay out anyway.
local function queueLater(ps: PlotState)
	local stamp = os.clock()
	ps.changedAt = stamp
	task.delay(FALLBACK_DELAY, function()
		if ps.changedAt == stamp and ps.builtAt < stamp then
			queue(ps)
		end
	end)
end

local function queueVisibility(ps: PlotState)
	if ps.visQueued then
		return
	end
	ps.visQueued = true
	task.defer(function()
		ps.visQueued = false
		local ok, err = pcall(refreshVisibility, ps)
		if not ok then
			warn(("[Garage] visibility on plot %d failed: %s"):format(ps.plot.index, tostring(err)))
		end
	end)
end

local function onVehicleChild(child: Instance)
	local uid = child:GetAttribute("OwnerUserId")
	if type(uid) ~= "number" then
		return
	end
	local player = Players:GetPlayerByUserId(uid)
	local plot = player and Plots.of(player)
	if plot and plot.owner == player then
		queueVisibility(stateOf(plot))
	end
end

-- A vehicle that kept a display off its slot has gone: lay that plot out again.
local function onVehicleRemoved(child: Instance)
	onVehicleChild(child)
	for _, ps in states do
		if ps.blockers[child] then
			ps.blockers = {}
			queue(ps)
		end
	end
end

local function watchVehicles(folder: Instance)
	folder.ChildAdded:Connect(onVehicleChild)
	folder.ChildRemoved:Connect(onVehicleRemoved)
end

-- ─────────────────────────────── parked bikes ───────────────────────────────

local parkWatch: { [Player]: Model } = {}

-- The owner's plot bike while it stands empty (VehicleService parks it with a Ride prompt).
local function parkedBike(player: Player): Model?
	local car = VehicleService.active(player)
	if not car or VehicleService.occupied(player) or car:GetAttribute("Mode") ~= "Plot" then
		return nil
	end
	local id = car:GetAttribute("VehicleId")
	local v = if type(id) == "string" then Vehicles.ById[id] else nil
	return if v and v.seat == "Bike" then car else nil
end

-- Away from the bike: no character, or the root more than PARK_REACH studs from it.
local function awayFrom(player: Player, bike: Model): boolean
	local char = player.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if root and root:IsA("BasePart") then
		return (root.Position - bike:GetPivot().Position).Magnitude > PARK_REACH
	end
	return true
end

-- Send the bike back to its slot: the model goes, so its display is built again there.
local function returnBike(player: Player, bike: Model)
	local id = bike:GetAttribute("VehicleId")
	VehicleService.despawn(player)
	local plot = Plots.of(player)
	local ps = if plot and plot.owner == player then states[plot.index] else nil
	local d = if ps and type(id) == "string" then ps.displays[id] else nil
	if d and player.Parent then
		notify(player, ("%s is back in your garage"):format(d.vehicle.name), "Info")
	end
end

-- Started whenever the owner leaves a vehicle; ends once the bike is ridden again, gone or sent
-- back. One watch per bike.
local function watchParked(player: Player)
	local bike = parkedBike(player)
	if not bike or parkWatch[player] == bike then
		return
	end
	parkWatch[player] = bike
	task.spawn(function()
		local awaySince: number? = nil
		while parkWatch[player] == bike and parkedBike(player) == bike do
			if awayFrom(player, bike) then
				local now = os.clock()
				local since = awaySince or now
				awaySince = since
				if now - since >= PARK_RETURN then
					returnBike(player, bike)
					break
				end
			else
				awaySince = nil
			end
			task.wait(PARK_POLL)
		end
		if parkWatch[player] == bike then
			parkWatch[player] = nil
		end
	end)
end

local function watchPlayer(player: Player)
	player:GetAttributeChangedSignal("Vehicle"):Connect(function()
		if player:GetAttribute("Vehicle") == nil then
			task.defer(watchParked, player)
		end
	end)
end

function Garage.init()
	-- a claim lays out from the BuiltAt of the rebuild PlotBuild always starts for it, never
	-- while that rebuild is still swapping layers
	for _, plot in Plots.list do
		local ps = stateOf(plot)
		plot.model:GetAttributeChangedSignal("BuiltAt"):Connect(function()
			ps.builtAt = os.clock()
			queue(ps)
		end)
		if plot.owner then
			queue(ps)
		end
	end
	Plots.Released:Connect(function(plot: Plots.Plot)
		local ps = stateOf(plot)
		ps.changedAt = 0
		clearAll(ps)
	end)
	PlayerData.Loaded:Connect(function(player: Player)
		local plot = Plots.of(player)
		if plot then
			queue(stateOf(plot))
		end
	end)
	PlayerData.Changed:Connect(function(player: Player, key: string)
		local plot = Plots.of(player)
		if not plot or plot.owner ~= player then
			return
		end
		local ps = stateOf(plot)
		if key == "passes" then
			queue(ps)
		elseif key == "owned" or key == "derived" or key == "rebirths" then
			queueLater(ps)
		end
	end)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	Players.PlayerRemoving:Connect(function(player: Player)
		lastUse[player] = nil
		lastPrompt[player] = nil
		parkWatch[player] = nil
	end)
	local folder = workspace:FindFirstChild("Vehicles")
	if folder then
		watchVehicles(folder)
	else
		task.spawn(function()
			watchVehicles(workspace:WaitForChild("Vehicles"))
		end)
	end
end

return Garage
