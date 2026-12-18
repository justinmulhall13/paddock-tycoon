--!strict
-- Parked vehicles: every vehicle the owner has stands on their plot in its own fixed spot
-- (Config/GarageSlots), the same spot at every HQ stage: each car in its bay of the garage row (the
-- container or a carport at the camp, a lift in the workshop or a lean-to, a lift in its factory
-- pit garage), each bike at its stand (the rack by the start line up to the Club Circuit, then by
-- the HQ's promenade face), the Aero-Formula on its plinth;
-- a spot the built plot can't take sends its vehicle to a tidy row by the HQ (past the Robux
-- corner) until that spot passes again, then it goes home. Walking up to one shows one prompt,
-- "Drive" ("Ride" on a bike; E, the gamepad's prompt button, a tap) and clicking it does the same:
-- the server asks the owner's screen to open the drive chooser (GarageOffer -> UI/DriveChoice), a
-- small card with two big buttons (owner, 2026-12-02: "when you click e on a car it should prompt
-- take to track of take outside for a drive"). Its pick comes back on the GarageDrive remote,
-- checked here again (the owner's own plot, the display still there and unlocked, the player within
-- the prompt's reach, not driving or racing, rate limited):
--   * "Take to track": VehicleService.spawn, the path of the SpawnVehicle remote, which puts the
--     owner on the start line in that vehicle;
--   * "Drive outside" ("Ride outside"): VehicleService.driveOut, in Plot mode, nose toward the
--     gate: a car in its own bay of the garage row on the garage lane in front of the bay
--     (Land.driveOutSpot), every other vehicle (the bike rack and stands, the overflow rows, the
--     Robux corner, the plinth) in the driveway's throat behind the gate (Land.GATE_SPOTS, the
--     first with no vehicle in it). Leaving the plot box hands it over to free roam (owner,
--     2026-11-22: "a road that starts in front of where all the cars live ... so I can drive them
--     out to the open road to roam or straight to the track").
-- The Sky Shuttle has no choice: "Fly" takes off from its helipad on the roof straight away (it
-- only ever takes off there, and the roof is already outside). A locked Robux car's prompt is
-- "Buy with Robux" and opens its pass.
--
-- A display is a static copy of the vehicle's template (ReplicatedStorage.Assets.Vehicles, from
-- BodyKit) in the team livery, every part anchored with no collision, touch or queries, inside one
-- invisible box that players bump into and click (the model's PrimaryPart). Before a vehicle goes
-- in a slot the slot is checked against the built plot: the floor under every tyre is flat and at
-- the expected height, no part of the plot is inside the vehicle's box, and the footprint keeps
-- clear of the buy pads that can still appear on the ground (not the ones upstairs over the bays),
-- the spawn, the Land keep-outs, the other displays,
-- any vehicle standing there (a parked bike, a car in its exit grace) and (in the overflow rows)
-- the track. A slot that fails is skipped, so a changed HQ moves a vehicle on to its next slot
-- rather than into a wall.
--
-- Only the owner can use the displays: the client Controllers/GarageGate hides the prompt and the
-- click for everyone else (and for the owner while seated), and the server checks again. Everyone
-- sees them. The prompt keeps line of sight on, so it never shows through the HQ's walls; a slot
-- with something in the way of its approach (a bike stand's name plate) raises the prompt over it.
--
-- One copy of a vehicle on the plot at a time: a display is taken away while its vehicle is out
-- (VehicleService.active: the owner's model in workspace.Vehicles, a race car or a parked car or
-- bike included) and built again when that model goes. A car or bike stays parked where its driver
-- got out, with its Drive or Ride prompt, until the owner takes another vehicle out
-- (VehicleService removes it) or has been more than PARK_REACH studs from it for PARK_RETURN
-- seconds: then Garage sends it back (VehicleService.despawn) and it is on its slot again.
--
-- Layout runs when the plot finishes a rebuild (PlotBuild stamps the model's BuiltAt after every
-- claim, purchase, HQ stage, land and rebirth), when passes change (Gold Livery, Robux cars), and
-- shortly after any other ownership change that no rebuild followed. Vehicles keep their slots
-- across relayouts while those still pass and the built plot is the same one (every layer's
-- Signature; the garage row's carries which cars are owned, so a purchase lays out afresh), so a
-- layout taken against a half-built or older plot is never kept, and a vehicle in an overflow row
-- goes back to its own spot on the first layout that spot passes; the box and the label are only
-- rebuilt when a vehicle moves. A layout that a vehicle pushed off a slot is done
-- again from scratch once that vehicle is removed. A Robux car the owner doesn't have (the
-- Aero-Formula, the Apex Hypercar) stands locked in its own spot in the Robux corner with a Robux
-- card (GarageSlots.forVehicle with `locked`), and using it opens its pass purchase instead. A
-- vehicle the owner can buy next stands as a see-through ghost in its own spot, its buy pad in
-- front of it (see "ghosts" below); one still locked has only its pad's flat grey marker and its
-- bay's name board, so the whole ladder can be found from the start without a row of ghosts. Nothing runs per frame (a parked bike is looked at once a second).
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
local Progress = require(Shared.Config.Progress)
local Rewards = require(Shared.Config.Rewards)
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
local SIGHT_TAG = "PromptSight" -- client PromptSight: line of sight from the body, not the camera
-- the card on a locked Robux car, by pass key
local SHOWCASE_TEXT: { [string]: { string } } = {
	FlyingCar = { "FLYING CAR", "FLY ANYWHERE" },
	Hypercar = { "HYPERCAR", "EXCLUSIVE CAR" },
}
local GOLD_LIVERY = Color3.fromHex("#D4AF37") -- VehicleService's Gold Livery primary

local FALLBACK_DELAY = 1.5 -- an ownership change with no rebuild after it relays out after this
local USE_GAP = 0.6 -- seconds between uses per player (the prompt and the click can both fire)
local CHOICE_GAP = 0.6 -- seconds between drive chooser picks per player
local REACH_SLACK = 6 -- a pick counts this far past the prompt's reach (the chooser closes at the reach)
local CLICK_SLACK = 4 -- a clicked chooser's reach: this far past where the player clicked from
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
-- a buy pad this high stands on an upper storey or the roof (Land NEXT_PAD / ROOF_PAD, the Sky
-- Shuttle's on the helipad): nothing parked on the ground floor can stand on it
local UPSTAIRS_Y = GarageSlots.HQ_GROUND_H
local VEHICLE_ROOM = Vector3.new(1, 1, 1) -- a box goes solid once no vehicle is within half a stud of it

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
	mast: Vector2?, -- a helicopter's rotor mast (x, z), template space: a roof slot centres this
	hull: { cf: CFrame, size: Vector3 }?, -- a helicopter's cabin box (its "Hull"), template space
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
	anchor: Attachment?, -- the prompt's anchor on the box (buildDisplay)
	reach: number?, -- the prompt's MaxActivationDistance
}

type PlotState = {
	plot: Plots.Plot,
	displays: { [string]: Display },
	layoutKey: string,
	livery: string,
	queued: boolean,
	visQueued: boolean,
	changedAt: number,
	builtAt: number,
	blockers: { [Instance]: boolean }, -- vehicles that pushed the last layout off a slot
	ghosts: { [string]: Ghost }, -- by vehicle id
	warned: { [string]: string }, -- vehicle id -> the layout key it was last reported in an overflow row for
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
	why: { [string]: string }, -- slot key -> the last check it failed ("land", "pads", "keep", "placed", "robux", "track", "floor", "box")
}

type Want = { key: string, vehicle: Vehicles.Vehicle, locked: boolean, prep: Prepared }
type Ghost = { model: Model, sig: string }

local states: { [number]: PlotState } = {}
local prepared: { [string]: Prepared } = {}
local layouts: { [string]: Land.Layout } = {}
local lastUse: { [Player]: number } = {}
local lastChoice: { [Player]: number } = {}
local offered: { [Player]: { model: Model, reach: number } } = {} -- the last chooser sent (GarageOffer)
local lastPrompt: { [Player]: number } = {}
local vehicleQuery = OverlapParams.new() -- workspace.Vehicles only, for boxes going solid
vehicleQuery.FilterType = Enum.RaycastFilterType.Include
vehicleQuery.MaxParts = 1
local vehicleQueryFolder: Instance? = nil
local livePrice: { [string]: number } = {} -- each Robux car's pass price, once MarketplaceService answers
local priceBusy: { [string]: boolean } = {}
local priceWaiting: { [string]: { TextLabel } } = {}

local function notify(player: Player, text: string, kind: string)
	Net.event("Notify"):FireClient(player, text, kind)
end

local function owns(s: PlayerData.Session, v: Vehicles.Vehicle): boolean
	if v.pass then
		return s.passes[v.pass] == true
	end
	return s.data.owned[Catalog.vehicleItemId(v.id)] == true
end

-- (the season trim, when one is worn, takes the Accent: VehicleService.tint does the same)
local function livery(plot: Plots.Plot, s: PlayerData.Session): (Color3, Color3, Color3, string)
	local team = plot.team
	local gold = s.passes.GoldLivery == true
	local primary = if gold then GOLD_LIVERY else Color3.fromHex(team.primary)
	local trim = Rewards.trimFor(s.data.seasonTrim, s.data.rebirths)
	local accent = if trim then Color3.fromHex(trim.color) else Color3.fromHex(team.accent)
	local key = (if gold then "gold" else team.id) .. (if trim then "/" .. trim.season else "")
	return primary, Color3.fromHex(team.secondary), accent, key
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
	-- a helicopter parks by its mast (the rotor's hub over the helipad's H) and takes its box from
	-- the cabin (the "Hull"), so the rotor disc overhead and the tail boom stay walk-under
	local mast: Vector2? = nil
	local hull: { cf: CFrame, size: Vector3 }? = nil
	if v.heli then
		local hub = body:FindFirstChild("RotorHub", true)
		if hub and hub:IsA("BasePart") then
			mast = Vector2.new(hub.Position.X, hub.Position.Z)
		end
		local box = body:FindFirstChild("Hull", true)
		if box and box:IsA("BasePart") then
			hull = { cf = box.CFrame, size = box.Size }
		end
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
		mast = mast,
		hull = hull,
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

-- ─────────────────────────────── placement ───────────────────────────────

local function makeCtx(plot: Plots.Plot, owner: Player, s: PlayerData.Session, layers: Instance): Ctx
	local tier, stage = s.derived.trackTier, s.derived.facilityStage
	local l = layoutFor(plot, tier, stage)
	-- every pad that can still appear on the ground or the hall floor: items not owned yet (a pad
	-- keeps its spot until bought) and the Robux pads; the spawn mat counts as one. The next
	-- storey's and the rooftop's pads (y 16.9 and up) stand upstairs over the bays and keep nothing
	-- off them (2026-12-01: the next storey's pad at X 42 kept the GP-1 out of its bay below it)
	local pads: { { number } } = {}
	for id, spot in l.items do
		if s.data.owned[id] ~= true and spot.y < UPSTAIRS_Y then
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
		why = {},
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
	if slot.roof then
		-- the helipad: the mast over the anchor (the footprint centre sits off it, toward the tail),
		-- and nothing on the ground below (pads, keep-outs, parked cars) counts against it
		local m = p.mast or Vector2.new(p.cx, p.cz)
		local off = CFrame.Angles(0, math.rad(slot.yaw), 0):VectorToWorldSpace(Vector3.new(p.cx - m.X, 0, p.cz - m.Y))
		x, z = x + off.X, z + off.Z
	end
	local r = GarageSlots.rect(x, z, slot.yaw, p.w, p.l)
	local fail: string? = nil
	if not GarageSlots.insideLand(r, c.land) then
		fail = "land"
	elseif slot.roof then
		fail = nil -- (the roof: nothing on the ground below counts against it)
	elseif not GarageSlots.clearOfPads(r, c.pads) then
		fail = "pads"
	elseif not GarageSlots.clearOfKeepOuts(r, c.keep, slot.home) then
		fail = "keep"
	elseif not GarageSlots.clearOfPlaced(r, c.placed) then
		fail = "placed"
	elseif slot.kind == "Any" and GarageSlots.overlapsRect(r, GarageSlots.ROBUX_CORNER) then
		fail = "robux" -- (no overflow row reaches it; this keeps any later one out)
	elseif slot.kind == "Any" and not clearOfTrack(c, x, z, p) then
		fail = "track"
	end
	if fail then
		c.why[slot.key] = fail
		return nil
	end
	local floorY = floorUnder(c, slot, x, z, p)
	if not floorY then
		c.why[slot.key] = "floor"
		return nil
	end
	if blocked(c, slot, x, z, floorY, p) then
		c.why[slot.key] = "box"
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
	if not pl.slot.roof then -- (the roof's footprint keeps nothing on the ground below off)
		table.insert(c.placed, pl.rect)
	end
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
local function fetchPrice(label: TextLabel, key: string)
	local pass = Shop.PassByKey[key]
	if not pass or pass.id == 0 then
		return
	end
	local known = livePrice[key]
	if known then
		label.Text = robuxRich(known)
		return
	end
	local list = priceWaiting[key] or {}
	priceWaiting[key] = list
	table.insert(list, label)
	if priceBusy[key] then
		return
	end
	priceBusy[key] = true
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(pass.id, Enum.InfoType.GamePass)
		end)
		priceBusy[key] = nil
		local n = ok and type(info) == "table" and tonumber(info.PriceInRobux)
		local waiting = priceWaiting[key] or {}
		priceWaiting[key] = nil
		if n then
			livePrice[key] = n
			for _, l in waiting do
				if l.Parent then
					l.Text = robuxRich(n)
				end
			end
		end
	end)
end

-- Robux-green card on the locked showcase, as on the Robux pads (BuyPads: the same compact
-- layout, only as wide as its words), bobbing (PadFX).
local function showcaseLabel(anchor: Attachment, key: string): BillboardGui
	local pass = Shop.PassByKey[key]
	local words = SHOWCASE_TEXT[key] or { "ROBUX CAR", "EXCLUSIVE" }
	local function width(s: string, size: number, font: Enum.Font): number
		return TextService:GetTextSize(s, size, font, Vector2.new(2000, 400)).X
	end
	local pillW = 2 * math.ceil((width("9,999", 16, Enum.Font.FredokaOne) + 40) / 2)
	local textW = math.max(90, width(words[1], 18, Enum.Font.FredokaOne), width(words[2], 14, Enum.Font.BuilderSansBold), pillW)
	textW = 2 * math.ceil(textW / 2)
	-- card: 3 top, 22 title, 16 line, 4 gap, 20 pill, 4 bottom; 6 px each side
	local gui, card = billboard(anchor, textW + 18, 75, "RobuxPadLabel")
	-- the Robux pads' calm bob (BuyPads makeRobuxPad), not PadFX's default
	gui:SetAttribute("BobAmplitude", 0.15)
	gui:SetAttribute("BobPeriod", 2.6)
	card.BackgroundColor3 = ROBUX
	corner(card, 10)
	outline(card, 2, Enum.ApplyStrokeMode.Border)
	local title = text(card, "Title", TITLE_FONT, 18, WHITE)
	title.Position = UDim2.fromOffset(6, 3)
	title.Size = UDim2.fromOffset(textW, 22)
	title.Text = words[1]
	outline(title, 1.5, Enum.ApplyStrokeMode.Contextual) -- 18 px light text
	local sub = text(card, "Sub", BODY_FONT, 14, WHITE)
	sub.Position = UDim2.fromOffset(6, 25)
	sub.Size = UDim2.fromOffset(textW, 16)
	sub.Text = words[2]
	local pill = Instance.new("Frame")
	pill.Name = "PricePill"
	pill.AnchorPoint = Vector2.new(0.5, 0)
	pill.Position = UDim2.new(0.5, 0, 0, 45)
	pill.Size = UDim2.fromOffset(pillW, 20)
	pill.BackgroundColor3 = WHITE
	pill.Parent = card
	corner(pill, 10)
	outline(pill, 2, Enum.ApplyStrokeMode.Border)
	local price = text(pill, "Price", TITLE_FONT, 16, ROBUX)
	price.Size = UDim2.fromScale(1, 1)
	price.RichText = true
	price.Text = robuxRich(if pass then pass.price else 0)
	fetchPrice(price, key)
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

local function promptShowcase(player: Player, key: string)
	local now = os.clock()
	local last = lastPrompt[player]
	if last and now - last < PROMPT_GAP then
		return
	end
	lastPrompt[player] = now
	local pass = Shop.PassByKey[key]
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
		warn(("[Garage] %s prompt failed: %s"):format(key, tostring(err)))
		notify(player, "The shop could not open. Please try again.", "Bad")
	end
end

local LANE_LIFT = 0.18 -- Drive outside: the paddock road's top (Build/Base ROAD_H / 2) and the 0.1 every spawn stands proud
local GATE_ROOM = Vector3.new(11, 6, 20) -- a gate spot is free when no vehicle stands in this box (the Hypercar and a stud)

type Choice = "Track" | "Outside"

-- A gate spot with no vehicle in it but `own` (the player's own car, which place() removes first).
local function gateClear(cf: CFrame, folder: Instance, own: Model?): boolean
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { folder }
	for _, part in workspace:GetPartBoundsInBox(cf * CFrame.new(0, GATE_ROOM.Y / 2, 0), GATE_ROOM, params) do
		if not (own and part:IsDescendantOf(own)) then
			return false
		end
	end
	return true
end

-- Where "Drive outside" starts (world): a car in its own bay of the garage row on the lane in
-- front of it, anything else at the first free gate spot behind the gate (the first one when all
-- are taken).
local function outsideSpot(ps: PlotState, d: Display, who: Player): CFrame
	local origin = ps.plot.origin
	local id = d.vehicle.id
	local bay = GarageSlots.BayOf[id]
	if bay and d.placement.slot.key == "bay_" .. id then
		local x, z, yaw = Land.driveOutSpot(bay.x)
		return origin * CFrame.new(x, LANE_LIFT, z) * CFrame.Angles(0, math.rad(yaw), 0)
	end
	local folder = workspace:FindFirstChild("Vehicles")
	local own = VehicleService.active(who)
	local first: CFrame? = nil
	for _, g in Land.GATE_SPOTS do
		local cf = origin * CFrame.new(g.x, LANE_LIFT, g.z) * CFrame.Angles(0, math.rad(g.yaw), 0)
		if not first then
			first = cf
		end
		if not folder or gateClear(cf, folder, own) then
			return cf
		end
	end
	return first :: CFrame
end

-- Take the vehicle out: "Track" on the start line, "Outside" toward the gate.
local function go(ps: PlotState, d: Display, who: Player, choice: Choice)
	local id = d.vehicle.id
	local out = if choice == "Outside" then outsideSpot(ps, d, who) else nil
	task.spawn(function()
		local ok: boolean, why: string? = false, nil
		if out then
			ok, why = VehicleService.driveOut(who, id, out)
		else
			ok, why = VehicleService.spawn(who, id)
		end
		if not ok and who.Parent then
			notify(who, why or "That vehicle can't go out right now", if why == "One moment" then "Info" else "Bad")
		end
	end)
end

-- Where the display's prompt hangs (world), or the middle of its slot before it has one.
local function promptPoint(ps: PlotState, d: Display): Vector3
	local anchor = d.anchor
	if anchor and anchor.Parent then
		return anchor.WorldPosition
	end
	local pl = d.placement
	return ps.plot.origin * Vector3.new(pl.x, pl.floorY + 1, pl.z)
end

-- The player's HumanoidRootPart, if they have one.
local function rootOf(who: Player): BasePart?
	local char = who.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	return if root and root:IsA("BasePart") then root else nil
end

-- The prompt and the click both land here: a locked Robux car opens its pass, the Sky Shuttle
-- flies from its helipad, every other vehicle opens the drive chooser on the owner's screen. The
-- old actions never run from here for a ground vehicle: only the chooser's pick (onChoice) does.
-- `clicked`: the click (or a tap on the car), which reaches CLICK_DISTANCE, much further than the
-- prompt: the chooser then stays open (and its pick counts) out to where the player clicked from.
local function onUse(ps: PlotState, key: string, who: Player, clicked: boolean?)
	local d = ps.displays[key]
	local model = d and d.model
	if not d or not model then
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
		promptShowcase(who, d.vehicle.pass or "")
		return
	end
	if d.vehicle.heli then
		go(ps, d, who, "Track")
		return
	end
	if VehicleService.occupied(who) then
		return
	end
	local reach = d.reach or PROMPT_REACH
	local root = rootOf(who)
	if clicked and root then
		local far = (root.Position - promptPoint(ps, d)).Magnitude + CLICK_SLACK
		reach = math.max(reach, math.min(far, CLICK_DISTANCE + reach))
	end
	offered[who] = { model = model, reach = reach }
	Net.event("GarageOffer"):FireClient(who, model, {
		name = d.vehicle.name,
		ride = d.vehicle.seat == "Bike",
		reach = reach,
	})
end

-- Remote GarageDrive: the drive chooser's pick. Everything is checked again: a known choice, the
-- player's own plot, a display of theirs that still stands there unlocked (not the Sky Shuttle,
-- which has no chooser), the character within the prompt's reach, or the reach of the click that
-- offered this display's chooser (and a little: the chooser closes at the reach), not seated and
-- not in a race; one pick per CHOICE_GAP.
local function onChoice(who: Player, display: any, choice: any)
	if choice ~= "Track" and choice ~= "Outside" then
		return
	end
	local now = os.clock()
	local last = lastChoice[who]
	if last and now - last < CHOICE_GAP then
		return
	end
	lastChoice[who] = now
	local plot = Plots.of(who)
	if not plot or plot.owner ~= who then
		return
	end
	local ps = states[plot.index]
	if not ps or display == nil then
		return
	end
	local d: Display? = nil
	for _, x in ps.displays do
		if x.model ~= nil and x.model == display then
			d = x
			break
		end
	end
	if not d or d.locked or d.vehicle.heli then
		return
	end
	local root = rootOf(who)
	if not root then
		return
	end
	local reach = d.reach or PROMPT_REACH
	local o = offered[who]
	if o and o.model == d.model then
		reach = math.max(reach, o.reach) -- a click's chooser reaches as far as the click came from
	end
	if (root.Position - promptPoint(ps, d)).Magnitude > reach + REACH_SLACK then
		notify(who, ("Walk back to the %s"):format(d.vehicle.name), "Info")
		return
	end
	if VehicleService.occupied(who) then
		return
	end
	local car = VehicleService.active(who)
	if car and car:GetAttribute("Mode") == "Race" then
		notify(who, "You're in a race", "Bad")
		return
	end
	go(ps, d, who, choice)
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
	local boxH = p.h -- the box's height, for the prompt and the label over it
	local hull = p.hull
	if hull then
		-- a helicopter: the cabin only (walk under its rotor and round its tail)
		box.Size = hull.size
		box.CFrame = base * CFrame.new(-p.cx, 0, -p.cz) * hull.cf
		boxH = hull.size.Y
	end
	box.Transparency = 1
	box.Anchored = true
	box.CanTouch = false
	box.CastShadow = false
	box.CanQuery = true
	box.CanCollide = not occupied(box.CFrame, box.Size)
	box.Parent = model
	model.PrimaryPart = box

	-- the anchor hangs just over the box, or at the slot's promptY above the floor when that is
	-- higher, and the copy's own parts take no queries. The box centre is SEAT_LIFT + p.h / 2 over
	-- the floor. Roblox's line of sight is off: it casts from the camera, and a camera behind the
	-- HQ lobby's glass hid the bike rack's prompts (2026-12-02); client PromptSight hides the prompt
	-- instead while a floor, wall or glass wall stands between the character's body and it.
	local promptUp = boxH / 2 + PROMPT_UP
	local promptY = pl.slot.promptY
	if promptY then
		promptUp = math.max(promptUp, promptY - SEAT_LIFT - boxH / 2)
	end
	local promptAt = Instance.new("Attachment")
	promptAt.Name = "PromptAnchor"
	promptAt.Position = Vector3.new(0, promptUp, 0)
	promptAt.Parent = box
	-- one prompt (E, the gamepad's prompt button, a tap) and the click: the drive chooser (Take to
	-- track or Drive outside), the Sky Shuttle's Fly, or a locked Robux car's pass
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "Drive"
	prompt.ActionText = if d.locked then "Buy with Robux" elseif v.heli then "Fly" elseif v.seat == "Bike" then "Ride" else "Drive"
	prompt.ObjectText = v.name
	prompt.KeyboardKeyCode = Enum.KeyCode.E
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = math.max(PROMPT_REACH, p.l / 2 + 4)
	prompt.RequiresLineOfSight = false
	prompt.Parent = promptAt
	CollectionService:AddTag(prompt, PROMPT_TAG)
	CollectionService:AddTag(prompt, SIGHT_TAG)
	d.anchor = promptAt
	d.reach = prompt.MaxActivationDistance
	local key = d.key
	local click = Instance.new("ClickDetector")
	click.Name = "DriveClick"
	click.MaxActivationDistance = CLICK_DISTANCE
	click.Parent = box
	CollectionService:AddTag(click, CLICK_TAG)
	prompt.Triggered:Connect(function(who: Player)
		onUse(ps, key, who)
	end)
	click.MouseClick:Connect(function(who: Player)
		onUse(ps, key, who, true)
	end)

	local labelAt = Instance.new("Attachment")
	labelAt.Name = "LabelAnchor"
	-- measured from the prompt anchor so the prompt never sits on the card, and raised to the
	-- slot's labelY above the floor when that is higher (the container's back kart, whose tag would
	-- stack behind the front one's from the doors). The showcase card is taller but sits no higher:
	-- the prompt only shows close up.
	local labelUp = promptUp + LABEL_UP + 0.8
	local labelY = pl.slot.labelY
	if labelY then
		labelUp = math.max(labelUp, labelY - SEAT_LIFT - boxH / 2)
	end
	if hull then
		-- over the rotor disc, not inside it
		labelUp = math.max(labelUp, p.h - boxH / 2 + LABEL_UP)
	end
	-- the box's -Z is the nose (the template's nose points to -Z)
	local ahead = math.clamp(pl.slot.labelAhead or 0, 0, math.max(0, p.l / 2 - 0.5))
	labelAt.Position = Vector3.new(0, labelUp, -ahead)
	labelAt.Parent = box
	local label = if d.locked then showcaseLabel(labelAt, v.pass or "") else nameLabel(labelAt, v.name)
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

-- ─────────────────────────────── ghosts ───────────────────────────────
-- A vehicle the owner can buy next (requirements met, not owned; not a Robux car: those stand
-- locked with their Robux card) shows a see-through, colourless copy of itself where it will park (GarageSlots.ghostSpot): every car in
-- its own bay, every bike at its stand, with its buy pad in front of it (BuyPads). Nothing on it
-- collides, touches, takes queries or casts a shadow, and it has no box, prompt or label: the
-- pad's card names it. Cars stand on the bay's floor (no lift until bought) or the ground of a bay
-- that is only staked out, bikes on the ground.
local GHOST_COLOR = Color3.fromRGB(206, 214, 226)
local GHOST_SEE = 0.62 -- part transparency (an already more see-through part keeps its own)

local function ghostFloor(s: PlayerData.Session, id: string, stage: number): number
	if id == "Helicopter" then
		return GarageSlots.helipadParkY(stage) -- the helipad's deck
	end
	if not GarageSlots.BayOf[id] then
		return 0
	end
	-- the rule BuyPads stands the car's pad by (the lean-to annex included)
	return GarageSlots.vehicleGhostY(id, stage, s.data.owned)
end

local function buildGhost(plot: Plots.Plot, v: Vehicles.Vehicle, p: Prepared, x: number, z: number, y: number, yaw: number): Model
	local model = Instance.new("Model")
	model.Name = "Ghost_" .. v.id
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	model:SetAttribute("VehicleId", v.id)
	model:SetAttribute("Ghost", true)
	local body = p.body:Clone()
	for _, d in body:GetDescendants() do
		if d:IsA("BasePart") then
			if d.Transparency < INVISIBLE then
				d.Transparency = math.max(d.Transparency, GHOST_SEE)
				d.Color = GHOST_COLOR
				d.Material = Enum.Material.SmoothPlastic
				d.Reflectance = 0
			end
			d.CastShadow = false
			if d:IsA("MeshPart") then
				d.TextureID = ""
			elseif d:IsA("UnionOperation") then
				d.UsePartColor = true
			end
		elseif d:IsA("Decal") or d:IsA("Texture") then
			d.Transparency = 1
		elseif d:IsA("SpecialMesh") then
			d.TextureId = ""
		elseif d:IsA("LayerCollector") or d:IsA("Light") or d:IsA("ParticleEmitter") or d:IsA("Trail") or d:IsA("Beam") then
			(d :: any).Enabled = false -- no glow, text or effects on a ghost
		end
	end
	local base = plot.origin * CFrame.new(x, y + SEAT_LIFT, z) * CFrame.Angles(0, math.rad(yaw), 0)
	body:PivotTo(base * CFrame.new(-p.cx, 0, -p.cz))
	body.Parent = model
	model.Parent = folderOf(plot)
	return model
end

local function clearGhosts(ps: PlotState)
	for id, g in ps.ghosts do
		g.model:Destroy()
		ps.ghosts[id] = nil
	end
end

-- Bring the ghosts in line with what the owner has: one per vehicle buyable now, rebuilt only when
-- its spot or floor changes (a new track tier moves the bikes, a new HQ stage the floors).
local function refreshGhosts(ps: PlotState, s: PlayerData.Session, tier: number, stage: number)
	local want: { [string]: boolean } = {}
	for _, v in Vehicles.List do
		if v.pass or owns(s, v) then
			continue
		end
		-- only the vehicles the owner can buy next (2026-11-22, the owner: the empty bays looked
		-- messy); a locked bay keeps just its flat grey marker (BuyPads) and its name board
		if not Progress.available(s.data.owned, s.data.rebirths, Catalog.vehicleItemId(v.id)) then
			continue
		end
		local p = prepare(v)
		if not p then
			continue
		end
		local gx, gz, yaw = GarageSlots.ghostSpot(v.id, stage, tier, p.l)
		if not (gx and gz and yaw) then
			continue
		end
		if v.heli then
			-- only once the helipad stands, its mast over the H (ghostSpot gives the mast)
			if s.data.owned.f_helipad ~= true then
				continue
			end
			local m = p.mast or Vector2.new(p.cx, p.cz)
			local off = CFrame.Angles(0, math.rad(yaw), 0):VectorToWorldSpace(Vector3.new(p.cx - m.X, 0, p.cz - m.Y))
			gx, gz = gx + off.X, gz + off.Z
		end
		local y = ghostFloor(s, v.id, stage)
		local sig = ("%.2f|%.2f|%.2f|%d"):format(gx, gz, y, yaw)
		want[v.id] = true
		local g = ps.ghosts[v.id]
		if g and g.sig == sig and g.model.Parent then
			continue
		end
		if g then
			g.model:Destroy()
		end
		ps.ghosts[v.id] = { model = buildGhost(ps.plot, v, p, gx, gz, y, yaw), sig = sig }
	end
	for id, g in ps.ghosts do
		if not want[id] then
			g.model:Destroy()
			ps.ghosts[id] = nil
		end
	end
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
	ps.blockers = {}
	ps.warned = {}
	clearGhosts(ps)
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
-- kept. The garage row's Signature carries every bay car's owned flag (Build/Facility
-- garageRowSig), so buying a car lays everything out afresh; vehicles keep their slots only across
-- relayouts of the same built plot (a pass, a vehicle leaving).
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

	-- what to park: every owned vehicle in ladder order, then each Robux car not owned (locked)
	local wants: { Want } = {}
	local showcases: { Want } = {}
	for _, v in Vehicles.List do
		local mine = owns(s, v)
		if mine or v.pass then
			local p = prepare(v)
			if p then
				if mine then
					table.insert(wants, { key = v.id, vehicle = v, locked = false, prep = p })
				else
					table.insert(showcases, { key = "Showcase_" .. v.id, vehicle = v, locked = true, prep = p })
				end
			end
		end
	end

	-- where it can go: its own spot (bay, stand or plinth), then the overflow row
	local own: { [string]: { Slot } } = {}
	local overflow = GarageSlots.overflow(stage)
	local byKey: { [string]: Slot } = {}
	for _, list in { wants, showcases } do
		for _, w in list do
			own[w.key] = GarageSlots.forVehicle(w.vehicle.id, stage, tier, w.locked)
			for _, slot in own[w.key] do
				byKey[slot.key] = slot
			end
		end
	end
	for _, slot in overflow do
		byKey[slot.key] = slot
	end

	local result: { [string]: Placement } = {}
	-- 1. vehicles keep the slot they are in while it still passes (the same built plot); one in an
	-- overflow row goes back to its own spot as soon as that passes (the row is only a fallback)
	if ps.layoutKey == layoutKey then
		for _, w in wants do
			local d = ps.displays[w.key]
			local slot = d and byKey[d.placement.slot.key]
			if d and slot and not c.taken[slot.key] then
				local pl: Placement? = nil
				if slot.kind == "Any" then
					pl = firstFit(c, { own[w.key] }, w.prep)
				end
				pl = pl or tryAt(c, slot, d.placement.slide, w.prep)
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
			-- (the Sky Shuttle parks only on its helipad, never in the overflow row)
			local pl = firstFit(c, if w.vehicle.heli then { own[w.key] } else { own[w.key], overflow }, w.prep)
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
	-- a vehicle in an overflow row while it has a spot of its own: say so once per built plot
	for _, w in wants do
		local pl = result[w.key]
		if pl and pl.slot.kind == "Any" and #own[w.key] > 0 and ps.warned[w.key] ~= layoutKey then
			ps.warned[w.key] = layoutKey
			local why: { string } = {}
			for _, slot in own[w.key] do
				table.insert(why, slot.key .. " " .. (c.why[slot.key] or "taken"))
			end
			warn(("[Garage] plot %d: %s is in the overflow row: its own spot did not pass (%s)"):format(plot.index, w.vehicle.id, table.concat(why, ", ")))
		end
	end
	-- 3. the locked Robux cars, only in their own spots (never the overflow row)
	for _, w in showcases do
		local pl = firstFit(c, { own[w.key] }, w.prep)
		if pl then
			take(c, pl)
			result[w.key] = pl
			table.insert(wants, w)
		else
			warn(("[Garage] plot %d: the locked %s doesn't fit its spot"):format(plot.index, w.vehicle.id))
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
	refreshGhosts(ps, s, tier, stage)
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
		blockers = {},
		ghosts = {},
		warned = {},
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

-- The owner's plot car or bike while it stands empty (VehicleService parks it with a Drive or
-- Ride prompt). The name is from when only bikes parked.
local function parkedBike(player: Player): Model?
	local car = VehicleService.active(player)
	if not car or VehicleService.occupied(player) or car:GetAttribute("Mode") ~= "Plot" then
		return nil
	end
	local id = car:GetAttribute("VehicleId")
	local v = if type(id) == "string" then Vehicles.ById[id] else nil
	return if v then car else nil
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
		if key == "passes" or key == "seasonTrim" then
			queue(ps)
		elseif key == "owned" or key == "derived" or key == "rebirths" then
			queueLater(ps)
		end
	end)
	Players.PlayerAdded:Connect(watchPlayer)
	for _, player in Players:GetPlayers() do
		watchPlayer(player)
	end
	Net.event("GarageDrive").OnServerEvent:Connect(onChoice)
	Players.PlayerRemoving:Connect(function(player: Player)
		lastUse[player] = nil
		lastChoice[player] = nil
		offered[player] = nil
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
