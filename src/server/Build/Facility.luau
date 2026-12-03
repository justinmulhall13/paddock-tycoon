--!strict
-- Team HQ. Stage 0 is a camp (a walk-in site trailer and a tarp gazebo); each facility stage
-- replaces the main building (walk-in workshop -> walk-in factory hall -> real upper floors up a
-- stair core -> sky lounge). Round them all runs one garage row (Config/GarageSlots): a fixed bay
-- per car along the track side that never moves, whatever the stage; the GarageRow layer builds
-- each bay's kit (container, carport, lean-to, lift, name boards, tools) and stakes out the bays
-- the building doesn't cover yet, so every car's ghost and buy pad has a marked home from the
-- start; the BikeStands, MotoStand and AeroPlinth layers the bikes' stands (a rack by the start
-- line, then in front of the HQ; the motorbike's paddock stand beside them at every stage) and the
-- Aero-Formula's plinth; the ShoeCart layer the cart by the start line
-- that holds the Running Shoes pad. Add-ons are separate layers
-- whose signatures include the stage so they re-seat when the building changes. Buy pads stand
-- inside and round the buildings (Config/Land STAGE_HOMES); every interior keeps a clear walk
-- from its doorway.
--
-- Plot-local layout (paddock zone, z < -162):
--   garage row       ten bays 14 wide, X -70..70, Z -200..-170 (Config/GarageSlots BAYS)
--   stage 0 camp     trailer X -58..-22 Z -222..-206 (door X -42..-37), gazebo X 20..34
--                    Z -216..-204; the Rental Kart's container and carports in the garage row
--   stage 1 shed     X -28..28, Z -222..-170 over the middle four bays, back room and mezzanine
--   stage 2+ hall    X -70..70, Z -228..-170: all ten pit garages, the hall behind, stair core
--                    X 13.5..60.3 Z -219..-210 up every storey to the roof, a helipad on the
--                    roof's east end (centre X 52 Z -186)
--   Team Office      walk-up kiosk on the back wall of the trailer, the shed or the hall
--   bike stands      tiers 0..1: a rack by the start line X -46..-31, Z -159..-152 (Config/
--                    GarageSlots STANDS_FRONT), tier 2 the same 2 further back (STANDS_CLUB);
--                    then X 21..41, Z -237..-227 (STANDS_HQ); the motorbike's paddock
--                    stand X 46..50, Z -237..-228 at every stage (STANDS_MOTO)
--   shoe cart        tiers 0..2: X -6.2..0.2, Z -161.5..-159 (Config/Land SHOE_CART)
--   Robux corner     Aero-Formula plinth X 84..106, Z -249..-227; the Apex Hypercar's showcase
--                    west of it X 71..83 (GarageSlots HYPER_CORNER, Services/Garage)
--   garage lane      Z -170..-162.5 in front of the bays (Build/Base Driveway)
--   pit-side kit     east of the row: chairs X 75..85 Z -183..-177, lamp X 96 Z -178, tools
--                    and tyres X 72..83 Z -168..-165
--   front strip      Z -249..-228 (lobby, reflecting pool)
--   left             tyre store X -96..-70 (stage 2+)
--   right            sim room X 74..102, wind tunnel X 123..197, museum X 222..294
--
-- Every stacked/abutting piece either touches with opposite-facing faces or is offset by
-- >= 0.1 studs, so nothing z-fights.
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Geometry = require(Shared.Util.Geometry)
local Catalog = require(Shared.Config.Catalog)
local GarageSlots = require(Shared.Config.GarageSlots)
local Land = require(Shared.Config.Land)
local Vehicles = require(Shared.Config.Vehicles)
local Palette = require(script.Parent.Palette)
local Builder = require(script.Parent.Builder)

type Ctx = Builder.Ctx

local HQ_FRONT = -228
local HQ_BACK = -170
local HQ_DEPTH = HQ_BACK - HQ_FRONT -- 58
local HQ_W = 140
local HQ_ZC = (HQ_FRONT + HQ_BACK) / 2 -- -199
local GROUND_H = GarageSlots.HQ_GROUND_H
local FLOOR_H = GarageSlots.HQ_FLOOR_H
local SETBACK = 4

local FONT = Font.new("rbxasset://fonts/families/TitilliumWeb.json", Enum.FontWeight.Heavy, Enum.FontStyle.Italic)
local WHITE = Color3.fromRGB(236, 238, 240)
local TINT = Color3.fromRGB(40, 60, 76)
local GOLD = Color3.fromRGB(222, 182, 64)

local function box(ctx: Ctx, m: Instance, size: Vector3, x: number, y: number, z: number, props: Geometry.PartProps, yaw: number?): Part
	return Geometry.part(m, size, ctx.CF(x, y, z, yaw), props)
end

-- Flat disc (axis along plot Y) centred at x,y,z.
local function disc(ctx: Ctx, m: Instance, thickness: number, diameter: number, x: number, y: number, z: number, props: Geometry.PartProps): Part
	return Geometry.cylinder(m, thickness, diameter, ctx.CF(x, y, z) * CFrame.Angles(0, 0, math.rad(90)), props)
end

local function label(part: BasePart, face: Enum.NormalId, text: string, color: Color3, pps: number?, repeats: number?)
	local gui = Instance.new("SurfaceGui")
	gui.Face = face
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pps or 20
	gui.LightInfluence = 0.6
	local n = repeats or 1
	if n > 1 then
		local list = Instance.new("UIListLayout")
		list.FillDirection = Enum.FillDirection.Horizontal
		list.HorizontalAlignment = Enum.HorizontalAlignment.Center
		list.VerticalAlignment = Enum.VerticalAlignment.Center
		list.Parent = gui
	end
	for _ = 1, n do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(1 / n, 0.86)
		t.Position = UDim2.fromScale(0, 0.07)
		t.FontFace = FONT
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.Parent = gui
	end
	gui.Parent = part
end

local function bothLabels(part: BasePart, text: string, color: Color3, pps: number?, repeats: number?)
	label(part, Enum.NormalId.Front, text, color, pps, repeats)
	label(part, Enum.NormalId.Back, text, color, pps, repeats)
end

-- Upper storeys above the ground floor (stage 2 = ground floor only; the stage-6 sky lounge is
-- a penthouse on top of floor 4).
local function storeys(stage: number): number
	return math.clamp(stage - 2, 0, 3)
end

-- Outer roof slab of the main building: width, depth, bottom y. Roof top = y + 0.6.
local function roof(stage: number): (number, number, number)
	local n = storeys(stage)
	local inset = math.max(0, n - 1) * SETBACK
	return HQ_W - 2 * inset, HQ_DEPTH - 2 * inset, GROUND_H + n * FLOOR_H
end

-- ─────────────────────────────── interiors: shared bits ───────────────────────────────
local MARKER = Font.new("rbxasset://fonts/families/PermanentMarker.json")
local PAPER = Color3.fromRGB(240, 234, 214)
local INKC = Color3.fromRGB(36, 34, 40)

-- Paper poster on a wall. `cf` is the poster centre on the wall face, its -Z pointing out into
-- the room; the poster stands 0.05 proud of the wall.
local function poster(m: Instance, cf: CFrame, w: number, h: number, lines: { string }, paper: Color3?, ink: Color3?)
	local p = Geometry.part(m, Vector3.new(w, h, 0.06), cf * CFrame.new(0, 0, -0.08), {
		Color = paper or PAPER,
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Poster",
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0.5
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Parent = gui
	for i, text in lines do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(0.86, if i == 1 then 0.4 else 0.84 / #lines - 0.02)
		t.FontFace = MARKER
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = ink or INKC
		t.LayoutOrder = i
		t.Parent = gui
	end
	gui.Parent = p
end

-- Ceiling light: a neon strip with a point light, its top against the ceiling at `ceil`.
local function ceilingLight(ctx: Ctx, m: Instance, x: number, ceil: number, z: number, len: number, range: number)
	local lamp = box(ctx, m, Vector3.new(len, 0.2, 0.6), x, ceil - 0.1, z, { Color = Color3.fromRGB(255, 248, 230), Material = Enum.Material.Neon, CanCollide = false, Name = "CeilingLight" })
	local pl = Instance.new("PointLight")
	pl.Range = range
	pl.Brightness = 1.1
	pl.Color = Color3.fromRGB(255, 236, 206)
	pl.Parent = lamp
end

-- ─────────────────────────────── interiors: building blocks ───────────────────────────────
type Rect = { x0: number, x1: number, z0: number, z1: number }

-- A horizontal slab y0..y1 over a rect with an optional rectangular hole cut through it (the
-- stairwell): up to four boxes round the hole, meeting face to face.
local function slab(ctx: Ctx, m: Instance, r: Rect, y0: number, y1: number, props: Geometry.PartProps, hole: Rect?): { Part }
	local h = y1 - y0
	local yc = (y0 + y1) / 2
	local out: { Part } = {}
	local function piece(x0: number, x1: number, z0: number, z1: number)
		if x1 - x0 > 0.05 and z1 - z0 > 0.05 then
			table.insert(out, box(ctx, m, Vector3.new(x1 - x0, h, z1 - z0), (x0 + x1) / 2, yc, (z0 + z1) / 2, props))
		end
	end
	if not hole then
		piece(r.x0, r.x1, r.z0, r.z1)
		return out
	end
	local hx0, hx1 = math.max(hole.x0, r.x0), math.min(hole.x1, r.x1)
	local hz0, hz1 = math.max(hole.z0, r.z0), math.min(hole.z1, r.z1)
	piece(r.x0, r.x1, r.z0, hz0) -- front (toward -Z)
	piece(r.x0, r.x1, hz1, r.z1) -- back
	piece(r.x0, hx0, hz0, hz1) -- left of the hole
	piece(hx1, r.x1, hz0, hz1) -- right of the hole
	return out
end

-- One straight flight of stairs from `from` (plot-local x, y, z: the foot of the flight on its
-- centreline) going `run` studs along heading `yaw` (90 = +X, -90 = -X, 0 = +Z, 180 = -Z) and up
-- `rise`, `width` across (the clear width: the stringers' outer faces stand 0.1 inside it, so a
-- wall built on the edge of the band never shares a face with them).
--
-- What the character walks on is an invisible sloping plate (StairRamp, 0.6 thick) under the
-- treads: its top passes through the middle of every tread's top, starting half a tread before
-- the first one (on the floor) and ending on the last one, which a flat invisible half tread
-- finishes, so the climb is smooth. The treads and risers are the look (no collision: the ramp
-- under them is the stair you touch). Under them a sloping soffit plate closes the flight and
-- closed stringers run along both edges. Everything stays within STAIR_DEPTH under the walking
-- line, so a flight stacked 12 above another leaves 10.8 of headroom; nothing stands over the
-- walking line.
--
-- opts sides are the flight's local X (+1 is plot -Z for a flight up +X, plot +Z for one up -X,
-- plot +X for one up +Z):
--   wallRail   side (+1/-1) of a wall: a handrail on brackets 0.35 off that edge
--   balustrade side of an open edge: a sloping glass panel with posts and a top rail on the edge
--   bothBalustrades  both edges open (a free-standing flight): a balustrade on each
--   spandrel   side of an open edge: a solid panel filling under the flight on that side
local STEP_RISE = 0.7
-- STAIR_DEPTH = 1.2: soffit bottom to walking line, at most (tools/test_facility checks it)
type FlightOpts = { wallRail: number?, balustrade: number?, bothBalustrades: boolean?, spandrel: number? }
local function flight(ctx: Ctx, m: Instance, from: Vector3, yaw: number, run: number, width: number, rise: number, props: Geometry.PartProps, opts: FlightOpts?)
	local o: FlightOpts = opts or {}
	local n = math.max(2, math.ceil(rise / STEP_RISE))
	local t, r = run / n, rise / n
	local base = ctx.CF(from.X, from.Y, from.Z, yaw) -- local +Z = the way up, local X = across
	local function at(x: number, y: number, z: number): CFrame
		return base * CFrame.new(x, y, z)
	end
	local a = math.atan2(rise, run)
	local tilt = CFrame.Angles(-a, 0, 0) -- a part's local +Z then climbs with the flight
	local cosA = math.cos(a)
	-- a plate under the line h = k * lz + c (lz along the run), `th` thick across the slope,
	-- from lz0 to lz1; its top face lies on that line
	local function sloped(size: Vector3, lz0: number, lz1: number, k: number, c: number, x: number, props2: Geometry.PartProps)
		local th = size.Y
		local len = (lz1 - lz0) / cosA
		local mz, my = (lz0 + lz1) / 2, k * (lz0 + lz1) / 2 + c
		-- the plate's centre sits th/2 below its top along the slope's normal (0, cos a, -sin a)
		local cf = at(x, my - th / 2 * cosA, mz + th / 2 * math.sin(a)) * tilt
		return Geometry.part(m, Vector3.new(size.X, th, len), cf, props2)
	end
	local tread = table.clone(props)
	tread.CanCollide = false
	tread.Name = "Tread"
	local dark = (props.Color or Palette.SteelDark):Lerp(Color3.new(0, 0, 0), 0.25)
	local riser = { Color = dark, Material = props.Material, CanCollide = false, Name = "Riser" }
	local half = width / 2
	for i = 1, n do
		local top = i * r
		Geometry.part(m, Vector3.new(width - 0.5, 0.3, t), at(0, top - 0.15, (i - 0.5) * t), tread)
		-- riser panel under the nose, inset from the tread's front so the two never share a face;
		-- it reaches down into the soffit
		local rh = r + 0.1
		Geometry.part(m, Vector3.new(width - 0.6, rh, 0.1), at(0, top - 0.3 - rh / 2, (i - 1) * t + 0.15), riser)
	end
	-- the walking surface: h = r * (lz / t + 0.5), from half a tread before the first one
	local hidden = { Transparency = 1, CastShadow = false, Name = "StairRamp" }
	sloped(Vector3.new(width - 0.1, 0.6, 0), -t / 2, run - t / 2, r / t, r / 2, 0, hidden)
	Geometry.part(m, Vector3.new(width - 0.1, 0.3, t / 2), at(0, rise - 0.15, run - t / 4), hidden)
	-- soffit: its top 0.4 under the treads' back edges, h = r * lz / t - 0.4. It collides (nobody
	-- can reach it from under the flight, 10.8 over the flight below): the default camera only
	-- pulls in front of parts that collide, so a camera following a climber up the flight below
	-- stops under this opaque plate instead of passing into the flight and losing the character
	-- behind its treads (tools/test_facility checks the sight lines)
	sloped(Vector3.new(width - 0.6, 0.4, 0), 0, run, r / t, -0.4, 0, { Color = dark, Material = Enum.Material.Metal, Name = "Soffit" })
	-- closed stringers on both edges, from the soffit's underside to just over the tread nosings
	local sBottom = -0.4 - 0.4 / cosA
	local sTop = r + 0.1
	for _, sx in { -1, 1 } do
		sloped(Vector3.new(0.2, (sTop - sBottom) * cosA, 0), 0, run, r / t, sTop, sx * (half - 0.2), {
			Color = Palette.SteelDark,
			Material = Enum.Material.Metal,
			Name = "Stringer",
		})
	end
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal }
	local len = run / cosA
	local function lineY(lz: number): number
		return r * (lz / t + 0.5)
	end
	if o.wallRail then
		local rx = o.wallRail * (half - 0.35)
		sloped(Vector3.new(0.25, 0.25, 0), -t / 2, run - t / 2, r / t, r / 2 + 3.1, rx, { Color = steel.Color, Material = steel.Material, Name = "Handrail" })
		for _, f in { 0.12, 0.5, 0.88 } do
			local lz = run * f
			Geometry.part(m, Vector3.new(0.4, 0.15, 0.15), at(o.wallRail * (half - 0.15), lineY(lz) + 2.8, lz), { Color = steel.Color, Material = steel.Material, Name = "RailBracket" })
		end
	end
	local bSides: { number } = if o.bothBalustrades then { -1, 1 } elseif o.balustrade then { o.balustrade } else {}
	for _, bSide in bSides do
		local bx = bSide * (half - 0.2)
		-- glass from 0.5 over the line to the top rail at 3.4, posts every 4 studs or so
		sloped(Vector3.new(0.1, 2.8 * cosA, 0), 0, run - t / 2, r / t, r / 2 + 3.3, bx, {
			Color = Palette.Glass,
			Material = Enum.Material.Glass,
			Transparency = 0.5,
			Name = "BalustradeGlass",
		})
		sloped(Vector3.new(0.25, 0.25, 0), -t / 2, run - t / 2, r / t, r / 2 + 3.55, bx, { Color = steel.Color, Material = steel.Material, Name = "Handrail" })
		local posts = math.max(2, math.ceil(len / 4))
		for k = 0, posts do
			local lz = -t / 2 + (run * k) / posts
			local y = lineY(lz)
			Geometry.part(m, Vector3.new(0.25, 3.4, 0.25), at(bx, y + 1.7, lz), { Color = steel.Color, Material = steel.Material, Name = "RailPost" })
		end
	end
	if o.spandrel then
		-- a solid triangle just outside the stringer, its slope on the stringer's underside line
		local lz0 = -sBottom * t / r
		local h = rise + sBottom
		if h > 0.5 then
			Geometry.wedge(m, Vector3.new(0.3, h, run - lz0), at(o.spandrel * (half + 0.15), h / 2, (lz0 + run) / 2), {
				Color = props.Color or Palette.Steel,
				Material = Enum.Material.Metal,
				Name = "Spandrel",
			})
		end
	end
end

-- A straight run of flights and level landings along `yaw` from the foot at `from`, `width`
-- clear. `legs` alternate: { run, rise } is a flight, { run } a landing (0.6 thick, its top level
-- with the flight before it). Returns the plot-local point at the top of the run (its centreline).
type Leg = { number }
local function stairRun(ctx: Ctx, m: Instance, from: Vector3, yaw: number, width: number, legs: { Leg }, props: Geometry.PartProps, opts: FlightOpts?): Vector3
	local ry = math.rad(yaw)
	local dir = Vector3.new(math.sin(ry), 0, math.cos(ry)) -- local +Z of ctx.CF(.., yaw), plot-local
	local p = from
	for _, leg in legs do
		local run = leg[1]
		if leg[2] then
			flight(ctx, m, p, yaw, run, width, leg[2], props, opts)
			p += dir * run + Vector3.new(0, leg[2], 0)
		else
			local c = p + dir * (run / 2)
			Geometry.part(m, Vector3.new(width - 0.1, 0.6, run), ctx.CF(c.X, p.Y - 0.3, c.Z, yaw), {
				Color = props.Color,
				Material = props.Material,
				Name = "Landing",
			})
			p += dir * run
		end
	end
	return p
end

-- Railing along a straight run from (x0, z0) to (x1, z1) on a floor at y: posts, a top rail
-- and a mid rail. `glass` fills it with a glass panel instead of the mid rail.
local function railing(ctx: Ctx, m: Instance, x0: number, z0: number, x1: number, z1: number, y: number, glass: boolean?)
	local dx, dz = x1 - x0, z1 - z0
	local len = math.sqrt(dx * dx + dz * dz)
	if len < 0.2 then
		return
	end
	local yaw = math.deg(math.atan2(-dz, dx)) -- part X along the run
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Rail" }
	local cx, cz = (x0 + x1) / 2, (z0 + z1) / 2
	Geometry.part(m, Vector3.new(len, 0.2, 0.2), ctx.CF(cx, y + 3.4, cz, yaw), steel)
	if glass then
		Geometry.part(m, Vector3.new(len - 0.3, 2.9, 0.1), ctx.CF(cx, y + 1.75, cz, yaw), { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.55, Name = "RailGlass" })
	else
		Geometry.part(m, Vector3.new(len, 0.15, 0.15), ctx.CF(cx, y + 1.8, cz, yaw), steel)
	end
	local posts = math.max(1, math.ceil(len / 4))
	for k = 0, posts do
		local f = k / posts
		Geometry.part(m, Vector3.new(0.25, 3.3, 0.25), ctx.CF(x0 + dx * f, y + 1.65, z0 + dz * f, yaw), steel)
	end
end

-- Furniture. Every piece stands on the floor at y; `yaw` turns it (0 = its front toward -Z).
local function desk(ctx: Ctx, m: Instance, x: number, y: number, z: number, yaw: number, top: Color3, screens: number?)
	local cf = ctx.CF(x, y, z, yaw)
	local function at(px: number, py: number, pz: number): CFrame
		return cf * CFrame.new(px, py, pz)
	end
	Geometry.part(m, Vector3.new(5, 0.25, 2.4), at(0, 2.7, 0), { Color = top, Material = Enum.Material.SmoothPlastic, Name = "Desk" })
	for _, lx in { -2.3, 2.3 } do
		Geometry.part(m, Vector3.new(0.25, 2.575, 2.2), at(lx, 1.2875, 0), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "DeskLeg" })
	end
	for k = 1, screens or 1 do
		local sx = ((k - 1) - ((screens or 1) - 1) / 2) * 2.1
		Geometry.part(m, Vector3.new(0.3, 0.9, 0.3), at(sx, 3.275, 0.7), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "MonitorStand" })
		Geometry.part(m, Vector3.new(2, 1.3, 0.15), at(sx, 4.25, 0.6), { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "Monitor" })
		Geometry.part(m, Vector3.new(1.8, 1.1, 0.05), at(sx, 4.25, 0.5), {
			Color = Color3.fromRGB(40, 120, 200):Lerp(Color3.fromRGB(60, 200, 160), (k % 2) * 0.6),
			Material = Enum.Material.Neon,
			CanCollide = false,
			Name = "MonitorGlow",
		})
	end
	Geometry.part(m, Vector3.new(1.8, 0.1, 0.6), at(0, 2.875, -0.4), { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "Keyboard" })
	-- the chair in front of it
	Geometry.part(m, Vector3.new(1.8, 0.35, 1.8), at(0, 1.6, -1.9), { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "ChairSeat" })
	Geometry.part(m, Vector3.new(1.8, 2, 0.3), at(0, 2.8, -2.75), { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "ChairBack" })
	Geometry.part(m, Vector3.new(0.3, 1.25, 0.3), at(0, 0.8, -1.9), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ChairPost" })
	Geometry.part(m, Vector3.new(1.6, 0.15, 1.6), at(0, 0.075, -1.9), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ChairBase" })
end

local function sofa(ctx: Ctx, m: Instance, x: number, y: number, z: number, yaw: number, len: number, color: Color3)
	local cf = ctx.CF(x, y, z, yaw)
	local fab = { Color = color, Material = Enum.Material.Fabric, Name = "Sofa" }
	Geometry.part(m, Vector3.new(len, 1.4, 3), cf * CFrame.new(0, 0.7, 0), fab)
	Geometry.part(m, Vector3.new(len, 2, 0.8), cf * CFrame.new(0, 2.4, 1.1), fab)
	for _, s in { -1, 1 } do
		Geometry.part(m, Vector3.new(0.8, 0.8, 2.2), cf * CFrame.new(s * (len / 2 - 0.4), 1.8, -0.4), fab)
	end
end

local function plant(ctx: Ctx, m: Instance, x: number, y: number, z: number)
	Geometry.cylinder(m, 1.6, 1.8, ctx.CF(x, y + 0.8, z) * CFrame.Angles(0, 0, math.rad(90)), { Color = Color3.fromRGB(60, 62, 66), Material = Enum.Material.Slate, Name = "Pot" })
	Geometry.ball(m, 2.6, ctx.CF(x, y + 2.9, z), { Color = Color3.fromRGB(60, 120, 60), Material = Enum.Material.Grass, CanCollide = false, Name = "Leaves" })
	Geometry.ball(m, 1.8, ctx.CF(x + 0.5, y + 3.9, z - 0.3), { Color = Color3.fromRGB(72, 138, 66), Material = Enum.Material.Grass, CanCollide = false, Name = "Leaves" })
end

local function coffeeTable(ctx: Ctx, m: Instance, x: number, y: number, z: number, w: number, d: number)
	box(ctx, m, Vector3.new(w, 0.3, d), x, y + 1.35, z, { Color = Palette.White, Material = Enum.Material.Marble, Name = "TableTop" })
	box(ctx, m, Vector3.new(w - 1, 1.2, d - 1), x, y + 0.6, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TableBase" })
end

-- A wall screen: bezel on the wall, glowing face with lines of text. `cf` is the centre on the
-- wall face, its -Z pointing into the room.
local function wallScreen(m: Instance, cf: CFrame, w: number, h: number, lines: { string }, color: Color3)
	Geometry.part(m, Vector3.new(w, h, 0.2), cf * CFrame.new(0, 0, -0.1), { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "ScreenBezel" })
	local face = Geometry.part(m, Vector3.new(w - 0.4, h - 0.4, 0.05), cf * CFrame.new(0, 0, -0.225), {
		Color = Color3.fromRGB(14, 22, 36),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "Screen",
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 24
	gui.LightInfluence = 0
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Parent = gui
	for i, text in lines do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(0.9, if i == 1 then 0.34 else 0.6 / math.max(1, #lines - 1))
		t.FontFace = FONT
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.LayoutOrder = i
		t.Parent = gui
	end
	gui.Parent = face
end

-- A trophy cup on a surface at y.
local function cup(ctx: Ctx, m: Instance, x: number, y: number, z: number, s: number)
	disc(ctx, m, 0.3 * s, 0.9 * s, x, y + 0.15 * s, z, { Color = Palette.Black, Material = Enum.Material.Marble, Name = "CupBase" })
	box(ctx, m, Vector3.new(0.25 * s, 0.6 * s, 0.25 * s), x, y + 0.6 * s, z, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupStem" })
	Geometry.ball(m, 1.0 * s, ctx.CF(x, y + 1.3 * s, z), { Color = GOLD, Material = Enum.Material.Foil, Name = "Cup" })
end

-- A motorsport simulator rig on the floor at y, its seat facing -Z (turned by yaw).
local function simRig(ctx: Ctx, m: Instance, x: number, y: number, z: number, yaw: number, accent: Color3)
	local cf = ctx.CF(x, y, z, yaw)
	local function p(size: Vector3, px: number, py: number, pz: number, props: Geometry.PartProps)
		Geometry.part(m, size, cf * CFrame.new(px, py, pz), props)
	end
	p(Vector3.new(3, 0.4, 6), 0, 0.2, 0, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "RigFrame" })
	p(Vector3.new(2.2, 0.8, 2.4), 0, 0.8, 1.2, { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "RigSeat" })
	p(Vector3.new(2.0, 2.4, 0.6), 0, 2, 2.5, { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "RigBack" })
	p(Vector3.new(0.3, 2.2, 0.3), 0, 1.5, -1.6, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "RigColumn" })
	p(Vector3.new(1.4, 1, 0.2), 0, 2.7, -1.3, { Color = accent, Material = Enum.Material.SmoothPlastic, Name = "RigWheel" })
	for k = -1, 1 do
		p(Vector3.new(2.6, 1.6, 0.15), k * 2.5, 3.6, -2.9 + math.abs(k) * 0.6, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "RigScreen" })
		p(Vector3.new(2.4, 1.4, 0.05), k * 2.5, 3.6, -2.99 + math.abs(k) * 0.6, { Color = Color3.fromRGB(70, 150, 230), Material = Enum.Material.Neon, CanCollide = false, Name = "RigGlow" })
	end
	p(Vector3.new(0.3, 2.8, 0.3), 0, 1.6, -3.1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ScreenPost" })
end

-- ─────────────────────────────── interiors: office kit ───────────────────────────────
-- What makes a floor feel lived in. Every piece stands on the floor at y (or hangs from a
-- ceiling at `ceil`, or sits on a wall face given as `cf`, its -Z out into the room).
local WARM = Color3.fromRGB(255, 212, 166) -- lamp light
local WARM_GLOW = Color3.fromRGB(255, 236, 206) -- lit lamp faces
local INDOOR_TAG = "IndoorVolume" -- Controllers/IslandFX thins the haze while the camera is inside one

-- plot-local offset (u across, v along) of a piece turned by `yaw`, as ctx.CF turns its parts
local function turned(yaw: number, u: number, v: number): (number, number)
	local a = math.rad(yaw)
	return u * math.cos(a) + v * math.sin(a), -u * math.sin(a) + v * math.cos(a)
end

local function warmLight(part: BasePart, range: number, brightness: number?)
	local pl = Instance.new("PointLight")
	pl.Range = range
	pl.Brightness = brightness or 0.9
	pl.Color = WARM
	pl.Parent = part
end

-- A recessed ceiling panel with a warm SurfaceLight shining down; its top against the ceiling.
local function warmPanel(ctx: Ctx, m: Instance, x: number, ceil: number, z: number, w: number, d: number, range: number?)
	local p = box(ctx, m, Vector3.new(w, 0.1, d), x, ceil - 0.05, z, { Color = WARM_GLOW, Material = Enum.Material.Neon, CanCollide = false, CastShadow = false, Name = "CeilingPanel" })
	local sl = Instance.new("SurfaceLight")
	sl.Face = Enum.NormalId.Bottom
	sl.Range = range or 18
	sl.Angle = 120
	sl.Brightness = 0.9
	sl.Color = WARM
	sl.Parent = p
end

-- A pendant lamp: a cord from the ceiling and a shade 2.2 under it, lit warm.
local function pendant(ctx: Ctx, m: Instance, x: number, ceil: number, z: number)
	box(ctx, m, Vector3.new(0.1, 1.5, 0.1), x, ceil - 0.75, z, { Color = Palette.Black, Material = Enum.Material.Plastic, CanCollide = false, Name = "PendantCord" })
	local shade = Geometry.cylinder(m, 0.7, 1.8, ctx.CF(x, ceil - 1.85, z) * CFrame.Angles(0, 0, math.rad(90)), {
		Color = Color3.fromRGB(40, 42, 46),
		Material = Enum.Material.Metal,
		CanCollide = false,
		Name = "PendantShade",
	})
	local bulb = Geometry.ball(m, 0.6, ctx.CF(x, ceil - 2.25, z), { Color = WARM_GLOW, Material = Enum.Material.Neon, CanCollide = false, CastShadow = false, Name = "PendantBulb" })
	warmLight(bulb, 16, 0.8)
	shade.CastShadow = false
end

-- A floor lamp by a sofa: weighted base, pole, a lit fabric shade.
local function floorLamp(ctx: Ctx, m: Instance, x: number, y: number, z: number)
	disc(ctx, m, 0.2, 1.4, x, y + 0.1, z, { Color = Palette.Black, Material = Enum.Material.Metal, Name = "LampBase" })
	box(ctx, m, Vector3.new(0.2, 5.4, 0.2), x, y + 2.9, z, { Color = Palette.Black, Material = Enum.Material.Metal, Name = "LampPole" })
	local shade = disc(ctx, m, 1.3, 1.9, x, y + 6.2, z, { Color = Color3.fromRGB(240, 226, 196), Material = Enum.Material.Fabric, CanCollide = false, Name = "LampShade" })
	warmLight(shade, 14, 0.9)
end

-- A desk lamp on a surface at y.
local function deskLamp(ctx: Ctx, m: Instance, x: number, y: number, z: number)
	disc(ctx, m, 0.15, 0.6, x, y + 0.075, z, { Color = Palette.Black, Material = Enum.Material.Metal, CanCollide = false, Name = "DeskLampBase" })
	box(ctx, m, Vector3.new(0.12, 1.2, 0.12), x, y + 0.75, z, { Color = Palette.Black, Material = Enum.Material.Metal, CanCollide = false, Name = "DeskLampArm" })
	local head = box(ctx, m, Vector3.new(0.7, 0.35, 0.5), x, y + 1.5, z, { Color = WARM_GLOW, Material = Enum.Material.Neon, CanCollide = false, Name = "DeskLampHead" })
	warmLight(head, 10, 0.7)
end

-- A rug on the floor at y: a border and a field on it, both walked over (no collision).
local function rug(ctx: Ctx, m: Instance, x: number, y: number, z: number, w: number, d: number, color: Color3)
	box(ctx, m, Vector3.new(w, 0.05, d), x, y + 0.025, z, { Color = color:Lerp(Color3.new(0, 0, 0), 0.35), Material = Enum.Material.Fabric, CanCollide = false, Name = "RugBorder" })
	box(ctx, m, Vector3.new(w - 0.8, 0.05, d - 0.8), x, y + 0.075, z, { Color = color, Material = Enum.Material.Fabric, CanCollide = false, Name = "Rug" })
end

-- A framed team photo on a wall: a dark wood frame and a picture of a car on a sunny day with a
-- caption under it (drawn with GUI frames, no parts). `cf` is the centre on the wall face.
local function photo(m: Instance, cf: CFrame, w: number, h: number, caption: string, colors: Palette.TeamColors)
	Geometry.part(m, Vector3.new(w, h, 0.12), cf * CFrame.new(0, 0, -0.06), { Color = Palette.WoodDark, Material = Enum.Material.Wood, CanCollide = false, Name = "PhotoFrame" })
	local pic = Geometry.part(m, Vector3.new(w - 0.4, h - 0.4, 0.04), cf * CFrame.new(0, 0, -0.14), {
		Color = Color3.fromRGB(150, 196, 232),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "Photo",
	})
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 40
	gui.LightInfluence = 0.5
	local function rect(x: number, y: number, sw: number, sh: number, color: Color3, round: number?): Frame
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.Position = UDim2.fromScale(x, y)
		f.Size = UDim2.fromScale(sw, sh)
		f.BackgroundColor3 = color
		if round then
			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(round, 0)
			c.Parent = f
		end
		f.Parent = gui
		return f
	end
	rect(0, 0, 1, 0.62, Color3.fromRGB(150, 196, 232)) -- sky
	rect(0, 0.5, 1, 0.3, Color3.fromRGB(90, 140, 70)) -- grass
	rect(0, 0.6, 1, 0.1, Color3.fromRGB(70, 70, 74)) -- the track
	rect(0.22, 0.46, 0.56, 0.14, colors.primary, 0.4) -- the car
	rect(0.42, 0.38, 0.16, 0.1, colors.secondary, 0.3) -- its cockpit
	for _, wx in { 0.26, 0.64 } do
		rect(wx, 0.55, 0.1, 0.12, Palette.Black, 1)
	end
	rect(0.7, 0.08, 0.14, 0.14 * w / h, Color3.fromRGB(255, 220, 110), 1) -- the sun
	local t = Instance.new("TextLabel")
	t.BackgroundColor3 = Color3.fromRGB(244, 240, 230)
	t.BorderSizePixel = 0
	t.Position = UDim2.fromScale(0, 0.8)
	t.Size = UDim2.fromScale(1, 0.2)
	t.FontFace = MARKER
	t.Text = caption
	t.TextScaled = true
	t.TextColor3 = INKC
	t.Parent = gui
	gui.Parent = pic
end

-- Marker writing on the Front face of a board, the first line larger.
local function boardText(part: BasePart, lines: { string }, color: Color3)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
	gui.LightInfluence = 0.5
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Left
	list.VerticalAlignment = Enum.VerticalAlignment.Top
	list.Padding = UDim.new(0.03, 0)
	list.Parent = gui
	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0.05, 0)
	pad.PaddingTop = UDim.new(0.06, 0)
	pad.Parent = gui
	for i, text in lines do
		local tl = Instance.new("TextLabel")
		tl.BackgroundTransparency = 1
		tl.Size = UDim2.fromScale(0.9, if i == 1 then 0.24 else 0.16)
		tl.FontFace = MARKER
		tl.Text = text
		tl.TextScaled = true
		tl.TextXAlignment = Enum.TextXAlignment.Left
		tl.TextColor3 = if i == 1 then color else INKC
		tl.LayoutOrder = i
		tl.Parent = gui
	end
	gui.Parent = part
end

-- A whiteboard on a wall: an aluminium frame, the board 0.08 proud of it, a marker tray.
local function whiteboard(m: Instance, cf: CFrame, w: number, h: number, lines: { string }, ink: Color3)
	Geometry.part(m, Vector3.new(w + 0.3, h + 0.3, 0.08), cf * CFrame.new(0, 0, -0.04), { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "BoardFrame" })
	local b = Geometry.part(m, Vector3.new(w, h, 0.06), cf * CFrame.new(0, 0, -0.11), { Color = Color3.fromRGB(248, 248, 246), Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "Whiteboard" })
	boardText(b, lines, ink)
	Geometry.part(m, Vector3.new(w * 0.5, 0.12, 0.3), cf * CFrame.new(0, -h / 2 - 0.21, -0.23), { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "MarkerTray" })
end

-- A water cooler: a white cabinet, a blue bottle on top, a tap and a stack of paper cups.
local function waterCooler(ctx: Ctx, m: Instance, x: number, y: number, z: number)
	box(ctx, m, Vector3.new(1.4, 3, 1.4), x, y + 1.5, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "WaterCooler" })
	Geometry.cylinder(m, 1.9, 1.0, ctx.CF(x, y + 3.95, z) * CFrame.Angles(0, 0, math.rad(90)), {
		Color = Color3.fromRGB(110, 170, 230),
		Material = Enum.Material.Glass,
		Transparency = 0.35,
		Name = "WaterBottle",
	})
	box(ctx, m, Vector3.new(0.3, 0.3, 0.3), x, y + 2.3, z - 0.85, { Color = Color3.fromRGB(60, 120, 210), Material = Enum.Material.Plastic, CanCollide = false, Name = "Tap" })
	disc(ctx, m, 0.9, 0.4, x + 0.5, y + 3.45, z - 0.5, { Color = Palette.White, Material = Enum.Material.Plastic, CanCollide = false, Name = "PaperCups" })
end

-- A bookshelf against a wall (yaw 0: its back toward +Z, open toward -Z), w wide.
local function bookshelf(ctx: Ctx, m: Instance, x: number, y: number, z: number, yaw: number, w: number)
	local function at(u: number, py: number, v: number): CFrame
		local dx, dz = turned(yaw, u, v)
		return ctx.CF(x + dx, y + py, z + dz, yaw)
	end
	local wood = { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Bookshelf" }
	Geometry.part(m, Vector3.new(w, 6, 0.2), at(0, 3, 0.6), wood)
	for _, su in { -1, 1 } do
		Geometry.part(m, Vector3.new(0.2, 6, 1.1), at(su * (w / 2 - 0.1), 3, -0.05), wood)
	end
	local colours = { Color3.fromRGB(170, 50, 44), Color3.fromRGB(40, 80, 150), Color3.fromRGB(220, 190, 90), Color3.fromRGB(60, 120, 80) }
	for k, sy in { 0.2, 2.1, 4.0, 5.9 } do
		Geometry.part(m, Vector3.new(w - 0.4, 0.2, 1.0), at(0, sy, -0.1), wood)
		if k < 4 then
			-- three runs of books per shelf, each a different height and colour
			local inner = w - 0.4
			for j = 0, 2 do
				local bw = inner / 3 - 0.3
				local bh = 1.2 + ((k + j) % 3) * 0.2
				Geometry.part(m, Vector3.new(bw, bh, 0.8), at(-inner / 2 + (j + 0.5) * inner / 3, sy + 0.1 + bh / 2, -0.1), {
					Color = colours[(k + j) % #colours + 1],
					Material = Enum.Material.SmoothPlastic,
					CanCollide = false,
					Name = "Books",
				})
			end
		end
	end
end

-- A reception desk w long: a team-colour body with an accent light strip and a sign on the front
-- (yaw 0: the front toward -Z), a marble top, a monitor and a chair behind it.
local function receptionDesk(ctx: Ctx, m: Instance, x: number, y: number, z: number, yaw: number, w: number, text: string)
	local function at(u: number, py: number, v: number): CFrame
		local dx, dz = turned(yaw, u, v)
		return ctx.CF(x + dx, y + py, z + dz, yaw)
	end
	Geometry.part(m, Vector3.new(w, 3.2, 2.2), at(0, 1.6, 0), { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "ReceptionDesk" })
	Geometry.part(m, Vector3.new(w + 0.4, 0.3, 2.6), at(0, 3.35, 0), { Color = Palette.White, Material = Enum.Material.Marble, Name = "ReceptionTop" })
	Geometry.part(m, Vector3.new(w - 0.6, 0.2, 0.05), at(0, 0.5, -1.125), { Color = ctx.colors.accent, Material = Enum.Material.Neon, CanCollide = false, Name = "ReceptionGlow" })
	local sign = Geometry.part(m, Vector3.new(math.min(w - 1, 7), 1, 0.06), at(0, 2.2, -1.13), { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "ReceptionSign" })
	label(sign, Enum.NormalId.Front, text, ctx.colors.primary, 40)
	Geometry.part(m, Vector3.new(0.3, 0.8, 0.3), at(-w / 4, 3.9, 0.5), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "MonitorStand" })
	Geometry.part(m, Vector3.new(2, 1.3, 0.15), at(-w / 4, 4.9, 0.5), { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "Monitor" })
	Geometry.part(m, Vector3.new(1.8, 1.1, 0.05), at(-w / 4, 4.9, 0.6), { Color = Color3.fromRGB(60, 150, 220), Material = Enum.Material.Neon, CanCollide = false, Name = "MonitorGlow" })
	-- the receptionist's chair behind the desk
	Geometry.part(m, Vector3.new(1.8, 0.35, 1.8), at(-w / 4, 1.6, 2.4), { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "ChairSeat" })
	Geometry.part(m, Vector3.new(1.8, 2, 0.3), at(-w / 4, 2.8, 3.25), { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "ChairBack" })
	Geometry.part(m, Vector3.new(0.3, 1.25, 0.3), at(-w / 4, 0.8, 2.4), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ChairPost" })
end

-- A glass trophy cabinet w wide against a wall (yaw 0: its back toward +Z, glass toward -Z):
-- a dark back panel, three glass shelves of gold cups, a lit top.
local function trophyCabinet(ctx: Ctx, m: Instance, x: number, y: number, z: number, yaw: number, w: number)
	local function at(u: number, py: number, v: number): CFrame
		local dx, dz = turned(yaw, u, v)
		return ctx.CF(x + dx, y + py, z + dz, yaw)
	end
	local function pos(u: number, v: number): (number, number)
		local dx, dz = turned(yaw, u, v)
		return x + dx, z + dz
	end
	Geometry.part(m, Vector3.new(w, 0.8, 2), at(0, 0.4, 0), { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetBase" })
	Geometry.part(m, Vector3.new(w, 6.4, 0.3), at(0, 4, 0.85), { Color = Color3.fromRGB(34, 30, 30), Material = Enum.Material.Wood, Name = "CabinetBack" })
	for _, su in { -1, 1 } do
		Geometry.part(m, Vector3.new(0.2, 6.4, 1.7), at(su * (w / 2 - 0.1), 4, -0.15), { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.6, Name = "CabinetGlass" })
	end
	Geometry.part(m, Vector3.new(w - 0.4, 6.4, 0.12), at(0, 4, -0.94), { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.7, Name = "CabinetGlass" })
	local cups = math.max(1, math.floor((w - 1) / 2.4))
	for k, sy in { 0.8, 2.9, 5.0 } do
		Geometry.part(m, Vector3.new(w - 0.4, 0.12, 1.5), at(0, sy + 0.06, -0.1), { Color = Palette.White, Material = Enum.Material.Glass, Transparency = 0.3, Name = "CabinetShelf" })
		for j = 1, cups do
			local u = -((w - 1) / 2) + (j - 0.5) * (w - 1) / cups
			local cx, cz = pos(u, -0.1)
			cup(ctx, m, cx, y + sy + 0.12, cz, if (j + k) % 2 == 0 then 0.9 else 0.75)
		end
	end
	local top = Geometry.part(m, Vector3.new(w, 0.3, 2), at(0, 7.35, 0), { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetTop" })
	local glow = Geometry.part(m, Vector3.new(w - 0.8, 0.1, 0.3), at(0, 7.15, -0.5), { Color = WARM_GLOW, Material = Enum.Material.Neon, CanCollide = false, Name = "CabinetLight" })
	warmLight(glow, 10, 1)
	top.CastShadow = false
end

-- Four desks in a pod, two facing two over a team-colour screen, their chairs out to either side
-- (Z z0 - 2.9 .. z0 + 5.3, X x - 5 .. x + 5).
local function deskPod(ctx: Ctx, m: Instance, x: number, y: number, z0: number, top: Color3)
	for _, dx in { -2.5, 2.5 } do
		desk(ctx, m, x + dx, y, z0, 0, top, if dx < 0 then 2 else 1)
		desk(ctx, m, x + dx, y, z0 + 2.4, 180, top, if dx < 0 then 1 else 2)
	end
	box(ctx, m, Vector3.new(10, 1.4, 0.1), x, y + 2.825 + 0.7, z0 + 1.2, { Color = ctx.colors.primary, Material = Enum.Material.Fabric, Name = "DeskScreen" })
end

-- An invisible box the client reads (Controllers/IslandFX): while the camera is inside it the
-- outdoor haze thins, so a long room does not fade into white.
local function indoorVolume(ctx: Ctx, m: Instance, r: Rect, y0: number, y1: number)
	local p = box(ctx, m, Vector3.new(r.x1 - r.x0, y1 - y0, r.z1 - r.z0), (r.x0 + r.x1) / 2, (y0 + y1) / 2, (r.z0 + r.z1) / 2, {
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Name = "IndoorVolume",
	})
	CollectionService:AddTag(p, INDOOR_TAG)
end

-- ─────────────────────────────── stage 0: container camp ───────────────────────────────
-- A site trailer you can walk into (shoe shelf, sofa, the driver desk), a shipping container with
-- its doors folded open (workbench inside, the toolbox and the kart pad by the doors), a bike rack
-- and the old tarp gazebo. Buy pads stand inside and round them (Config/Land STAGE_HOMES).
local TR_X0, TR_X1, TR_Z0, TR_Z1, TR_H = -58, -22, -222, -206, 8.4 -- trailer shell (behind the garage row)
local TR_DOOR0, TR_DOOR1, TR_DOOR_H = -42, -37, 7
local WALL = 0.4

local function trailer(ctx: Ctx, m: Model)
	local skin = { Color = Color3.fromRGB(214, 210, 196), Material = Enum.Material.Metal, Name = "TrailerWall" }
	local FT = Land.FLOOR_TRAILER
	local cx, cz = (TR_X0 + TR_X1) / 2, (TR_Z0 + TR_Z1) / 2
	local len, dep = TR_X1 - TR_X0, TR_Z1 - TR_Z0
	-- floor between the walls
	box(ctx, m, Vector3.new(len - 2 * WALL, FT, dep - 2 * WALL), cx, FT / 2, cz, { Color = Color3.fromRGB(120, 96, 70), Material = Enum.Material.WoodPlanks, Name = "TrailerFloor" })
	-- back wall (promenade side) and end walls
	box(ctx, m, Vector3.new(len, TR_H, WALL), cx, TR_H / 2, TR_Z0 + WALL / 2, skin)
	for _, x in { TR_X0 + WALL / 2, TR_X1 - WALL / 2 } do
		box(ctx, m, Vector3.new(WALL, TR_H, dep - 2 * WALL), x, TR_H / 2, cz, skin)
	end
	-- track-side wall: door opening and one window (glass in the opening, inset from both faces)
	local fz = TR_Z1 - WALL / 2
	local WIN0, WIN1, WY0, WY1 = -54, -47, 3.2, 6
	local function seg(x0: number, x1: number, y0: number, y1: number)
		box(ctx, m, Vector3.new(x1 - x0, y1 - y0, WALL), (x0 + x1) / 2, (y0 + y1) / 2, fz, skin)
	end
	seg(TR_X0, WIN0, 0, TR_H)
	seg(WIN0, WIN1, 0, WY0)
	seg(WIN0, WIN1, WY1, TR_H)
	seg(WIN1, TR_DOOR0, 0, TR_H)
	seg(TR_DOOR0, TR_DOOR1, TR_DOOR_H, TR_H)
	seg(TR_DOOR1, TR_X1, 0, TR_H)
	box(ctx, m, Vector3.new(WIN1 - WIN0, WY1 - WY0, 0.1), (WIN0 + WIN1) / 2, (WY0 + WY1) / 2, fz, { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.4, Name = "Window" })
	-- door leaf swung open square to the wall, and a pallet for a step
	box(ctx, m, Vector3.new(0.2, TR_DOOR_H - 0.2, TR_DOOR1 - TR_DOOR0), TR_DOOR0 - 0.1, (TR_DOOR_H - 0.2) / 2 + 0.1, TR_Z1 + (TR_DOOR1 - TR_DOOR0) / 2, {
		Color = Color3.fromRGB(58, 60, 64),
		Material = Enum.Material.Metal,
		Name = "Door",
	})
	box(ctx, m, Vector3.new(4, 0.2, 2.4), (TR_DOOR0 + TR_DOOR1) / 2, 0.1, TR_Z1 + 1.3, { Color = Palette.WoodDark, Material = Enum.Material.WoodPlanks, Name = "StepPallet" })
	-- roof slab (its underside is the ceiling), a team-colour band and the hand-painted sign
	box(ctx, m, Vector3.new(len + 0.6, 0.5, dep + 0.6), cx, TR_H + 0.25, cz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TrailerRoof" })
	-- team-colour band on the back and the ends (the track side has the door and window)
	local band = { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "TrailerBand" }
	box(ctx, m, Vector3.new(len + 0.2, 0.8, 0.1), cx, 1.3, TR_Z0 - 0.05, band)
	for _, x in { TR_X0 - 0.05, TR_X1 + 0.05 } do
		box(ctx, m, Vector3.new(0.1, 0.8, dep), x, 1.3, cz, band)
	end
	local top = TR_H + 0.5
	local sign = box(ctx, m, Vector3.new(14, 2.4, 0.3), cx, top + 2, cz, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Sign" })
	bothLabels(sign, string.upper(ctx.team.name), ctx.colors.primary)
	for _, x in { cx - 7.15, cx + 7.15 } do
		box(ctx, m, Vector3.new(0.3, 3, 0.3), x, top + 1.5, cz, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "SignPost" })
	end

	-- inside: sofa at the west end
	local sx = TR_X0 + WALL
	local fabric = { Color = Color3.fromRGB(122, 64, 52), Material = Enum.Material.Fabric, Name = "Sofa" }
	box(ctx, m, Vector3.new(3, 1.4, 8), sx + 1.5, FT + 0.7, -215, fabric)
	box(ctx, m, Vector3.new(0.8, 2.2, 6.4), sx + 0.4, FT + 2.5, -215, fabric)
	for _, z in { -218.6, -211.4 } do
		box(ctx, m, Vector3.new(3, 0.8, 0.8), sx + 1.5, FT + 1.8, z, fabric)
	end
	-- shoe shelf on the back wall behind the shoes pad, pairs of trainers on it
	local bz = TR_Z0 + WALL
	local shelfZ = bz + 0.6
	local wood = { Color = Palette.Wood, Material = Enum.Material.Wood, Name = "Shelf" }
	for _, x in { -51.85, -44.15 } do
		box(ctx, m, Vector3.new(0.3, 5, 1.2), x, FT + 2.5, shelfZ, wood)
	end
	local shoeColours = { Color3.fromRGB(220, 60, 50), Color3.fromRGB(240, 240, 236), Color3.fromRGB(50, 120, 210), Color3.fromRGB(250, 190, 40) }
	for k, y in { 1, 2.5, 4 } do
		box(ctx, m, Vector3.new(7.4, 0.2, 1.2), -48, FT + y, shelfZ, wood)
		for j = 0, 2 do
			box(ctx, m, Vector3.new(1.6, 0.5, 0.9), -50.4 + j * 2.4, FT + y + 0.35, shelfZ, {
				Color = shoeColours[(k + j) % #shoeColours + 1],
				Material = Enum.Material.Fabric,
				CanCollide = false,
				Name = "Trainers",
			})
		end
	end
	poster(m, ctx.CF(-48, FT + 6.4, bz, 180), 5, 1.4, { "RUNNING SHOES" }, Color3.fromRGB(250, 214, 80))
	-- the driver desk at the east end: laptop, a mug and a wanted poster
	local dz = bz + 1.5
	box(ctx, m, Vector3.new(10, 0.3, 3), -29, FT + 2.85, dz, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Desk" })
	for _, x in { -33.85, -24.15 } do
		box(ctx, m, Vector3.new(0.3, 2.7, 3), x, FT + 1.35, dz, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "DeskSide" })
	end
	box(ctx, m, Vector3.new(2.4, 0.15, 1.6), -30, FT + 3.075, dz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Laptop" })
	Geometry.part(m, Vector3.new(2.3, 1.5, 0.12), ctx.CF(-30, FT + 3.75, dz - 0.75) * CFrame.Angles(math.rad(-12), 0, 0), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LaptopLid" })
	Geometry.cylinder(m, 0.7, 0.6, ctx.CF(-26.5, FT + 3.35, dz) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Mug" })
	poster(m, ctx.CF(-29, FT + 5.8, bz, 180), 6, 3.4, { "WANTED", "RACE DRIVER", "ASK AT THE DESK" })
	-- on the inside of the track-side wall
	poster(m, ctx.CF(-30, FT + 4.6, TR_Z1 - WALL, 0), 4.4, 3, { "LAP RECORD", "0:52", "BEAT IT" }, Color3.fromRGB(250, 250, 246))
	poster(m, ctx.CF(TR_X1 - WALL, FT + 4.4, -214, 90), 4, 2.6, { "TEAM MEETING", "THURSDAY 6PM", "BRING SNACKS" })
	ceilingLight(ctx, m, -40, TR_H, -214, 8, 22)
end

-- The old tarp gazebo behind the garage row is the camp's tool station: a folding table at the
-- back, and the Toolbox & Tyre Stack under it once bought (its pad stands there till then).
local GZ_X0, GZ_X1, GZ_Z0, GZ_Z1 = 20, 34, -216, -204
local function gazebo(ctx: Ctx, m: Model)
	for _, px in { GZ_X0, GZ_X1 } do
		local h = if px == GZ_X0 then 7 else 8.6
		for _, pz in { GZ_Z0, GZ_Z1 } do
			box(ctx, m, Vector3.new(0.35, h, 0.35), px, h / 2, pz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Pole" })
		end
	end
	-- the tarp: a wedge rising toward its local +Z (yaw 90 = plot +X), patched and sagging a bit
	Geometry.wedge(m, Vector3.new(14, 1.6, 15), ctx.CF((GZ_X0 + GZ_X1) / 2, 7.8, (GZ_Z0 + GZ_Z1) / 2, 90) * CFrame.Angles(0, 0, math.rad(1.5)), { Color = ctx.colors.primary, Material = Enum.Material.Fabric, Name = "Tarp" })
	-- folding table along the back, a radio and a kettle on it
	local tz = GZ_Z0 + 1.7
	box(ctx, m, Vector3.new(6, 0.3, 2.4), 28, 3, tz, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Table" })
	for _, dx in { -2.7, 2.7 } do
		for _, dz in { -0.9, 0.9 } do
			box(ctx, m, Vector3.new(0.2, 2.85, 0.2), 28 + dx, 1.425, tz + dz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Leg" })
		end
	end
	box(ctx, m, Vector3.new(1.6, 0.9, 0.7), 26.2, 3.6, tz + 0.3, { Color = Color3.fromRGB(150, 40, 36), Material = Enum.Material.Plastic, Name = "Radio" })
	Geometry.cylinder(m, 1, 0.8, ctx.CF(29.5, 3.65, tz) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Kettle" })
	-- a jerrycan and a bucket by the low side
	box(ctx, m, Vector3.new(1.2, 1.6, 0.6), GZ_X0 + 1.2, 0.8, GZ_Z1 - 1.2, { Color = Color3.fromRGB(180, 30, 30), Material = Enum.Material.Plastic, Name = "Jerrycan" })
	disc(ctx, m, 1.1, 1.1, GZ_X0 + 1.2, 0.55, GZ_Z1 - 3, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Bucket" })
end

local function containerCamp(ctx: Ctx, m: Model)
	trailer(ctx, m)
	gazebo(ctx, m)
end

-- ─────────────────────────────── stage 1: steel workshop ───────────────────────────────
-- Walk-in steel shed over the middle four bays of the garage row (Config/GarageSlots: the two
-- karts, the Cigar Classic and the Formula 3), each with its own roller-door opening onto the
-- track side and a doorway at the back into the back room: a front door from the promenade, the
-- workbench, the Team Office kiosk, the buy pads, and a mezzanine office in the east corner
-- (desks, a filing cabinet, a whiteboard, a rug) over the tyre store. Its stair (8.4 wide, 25
-- degrees, 11 clear over every tread) climbs east along the front wall from just inside the
-- front door: the wall on one side, a glass balustrade on the open side with a solid panel under
-- it. The shed is 18 tall so the deck has 10.5 of headroom under the tie beams. What stands in
-- each bay (the car on its lift, its name board, the tools) is the GarageRow layer's.
local WS_X0, WS_X1 = -28, 28
local WS_W = WS_X1 - WS_X0
local WS_FRONT = -222 -- promenade-side wall
local WS_D = HQ_BACK - WS_FRONT -- 52
local WS_ZC = (HQ_BACK + WS_FRONT) / 2 -- -196
local WS_H = 18
local WS_BAY_H = 9
local WS_DOOR_W, WS_DOOR_H = 4, 7
local RIB = 0.25 -- corrugation ribs stand this proud of the long walls
-- the deck: west edge where the stair arrives, north edge in line with the stair's (clear of the
-- pads at Z -206, radius 4)
local WS_MEZZ = { x0 = 16.8, x1 = WS_X1 - WALL, z0 = WS_FRONT + WALL, z1 = -213.2, top = 6.9 }
-- the stair band along the front wall's inner face: foot at X 2.8 (the door is X -2..2)
local WS_STAIR = { x0 = 2.8, z0 = WS_FRONT + WALL, w = 8.4, run = 14 }
local WS_BAY_X = { -21, -7, 7, 21 }

local function workshop(ctx: Ctx, m: Model)
	local wallC = Color3.fromRGB(196, 200, 204)
	local ribC = wallC:Lerp(Color3.new(0, 0, 0), 0.1)
	local shell = { Color = wallC, Material = Enum.Material.Metal, Name = "Shed" }
	local inner = { Color = Color3.fromRGB(176, 180, 186), Material = Enum.Material.Metal, Name = "ShedInner" }
	local FW = Land.FLOOR_WORKSHOP
	local hx, t = WS_W / 2, WALL
	local bz0 = GarageSlots.BAY_Z0
	box(ctx, m, Vector3.new(WS_W - 2 * t, FW, WS_D - 2 * t), 0, FW / 2, WS_ZC, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "ShedFloor" })
	-- end walls
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, WS_H, WS_D - 2 * t), sx * (hx - t / 2), WS_H / 2, WS_ZC, shell)
	end
	-- front wall with the door
	local fz, bz = WS_FRONT + t / 2, HQ_BACK - t / 2
	local dh = WS_DOOR_W / 2
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(hx - dh, WS_H, t), sx * (hx + dh) / 2, WS_H / 2, fz, shell)
	end
	box(ctx, m, Vector3.new(WS_DOOR_W, WS_H - WS_DOOR_H, t), 0, (WS_H + WS_DOOR_H) / 2, fz, shell)
	-- the door leaf stands open into the back room, against the wall
	box(ctx, m, Vector3.new(WS_DOOR_W - 0.2, WS_DOOR_H - 0.6, 0.2), -dh - (WS_DOOR_W - 0.2) / 2 - 0.05, FW + (WS_DOOR_H - 0.6) / 2 + 0.05, WS_FRONT + t + 0.15, {
		Color = Color3.fromRGB(45, 45, 48),
		Material = Enum.Material.Metal,
		Name = "Door",
	})
	-- track-side wall: one opening per bay (12 wide), piers on the partition lines, lintels over
	local edges: { number } = { -hx }
	for _, x in WS_BAY_X do
		table.insert(edges, x - 6)
		table.insert(edges, x + 6)
	end
	table.insert(edges, hx)
	for k = 1, #edges - 1, 2 do
		local x0, x1 = edges[k], edges[k + 1]
		box(ctx, m, Vector3.new(x1 - x0, WS_H, t), (x0 + x1) / 2, WS_H / 2, bz, shell)
	end
	for _, x in WS_BAY_X do
		box(ctx, m, Vector3.new(12, WS_H - WS_BAY_H, t), x, (WS_H + WS_BAY_H) / 2, bz, shell)
		-- the roller door rolled up into its drum under the lintel
		box(ctx, m, Vector3.new(12, 0.8, 0.8), x, WS_BAY_H - 0.4, HQ_BACK - t - 0.4, { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "RollerDrum" })
	end
	-- bay partitions (track wall to the bays' back wall) and the back wall with a doorway per bay
	-- (0.05 short of the eaves, so their tops don't share the tie beam's top face)
	for _, x in { -14, 0, 14 } do
		box(ctx, m, Vector3.new(0.4, WS_H - FW - 0.05, (HQ_BACK - t) - (bz0 + 0.2)), x, FW + (WS_H - FW - 0.05) / 2, (HQ_BACK - t + bz0 + 0.2) / 2, inner)
	end
	local DOOR_HALF, DOOR_H = 2.5, 8
	local backEdges: { number } = { -hx + t }
	for _, x in WS_BAY_X do
		table.insert(backEdges, x - DOOR_HALF)
		table.insert(backEdges, x + DOOR_HALF)
	end
	table.insert(backEdges, hx - t)
	for k = 1, #backEdges - 1, 2 do
		local x0, x1 = backEdges[k], backEdges[k + 1]
		box(ctx, m, Vector3.new(x1 - x0, WS_H - FW, 0.4), (x0 + x1) / 2, FW + (WS_H - FW) / 2, bz0, inner)
	end
	for _, x in WS_BAY_X do
		box(ctx, m, Vector3.new(2 * DOOR_HALF, WS_H - FW - DOOR_H, 0.4), x, FW + DOOR_H + (WS_H - FW - DOOR_H) / 2, bz0, inner)
	end
	-- ribs on the long faces (not over the openings), 0.25 proud; a team stripe round the outside,
	-- on the rib fronts along the long faces and on the end walls (which carry no ribs)
	local sy = WS_H - 1.4
	local stripe = { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Stripe" }
	for _, sz in { -1, 1 } do
		box(ctx, m, Vector3.new(WS_W, 1.6, 0.1), 0, sy, WS_ZC + sz * (WS_D / 2 + RIB + 0.05), stripe)
	end
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.1, 1.6, WS_D + 2 * (RIB + 0.1)), sx * (hx + 0.05), sy, WS_ZC, stripe)
	end
	for i = -hx + 2, hx - 2, 3 do
		if math.abs(i) > dh + 0.6 then
			box(ctx, m, Vector3.new(0.35, WS_H - 0.4, RIB), i, (WS_H - 0.4) / 2, WS_FRONT - RIB / 2, { Color = ribC, Material = Enum.Material.Metal, Name = "Rib" })
		end
		local inBay = false
		for _, x in WS_BAY_X do
			if i > x - 6.6 and i < x + 6.6 then
				inBay = true
			end
		end
		if not inBay then
			box(ctx, m, Vector3.new(0.35, WS_H - 0.4, RIB), i, (WS_H - 0.4) / 2, HQ_BACK + RIB / 2, { Color = ribC, Material = Enum.Material.Metal, Name = "Rib" })
		end
	end
	-- pitched roof: two wedges whose tall faces meet at the ridge (z = WS_ZC)
	for _, s in { -1, 1 } do
		Geometry.wedge(m, Vector3.new(WS_W + 2, 4, WS_D / 2 + 1), ctx.CF(0, WS_H + 2, WS_ZC + s * (WS_D / 4 + 0.5), if s < 0 then 0 else 180), {
			Color = Palette.SteelDark,
			Material = Enum.Material.Metal,
			Name = "Roof",
		})
	end
	local sign = box(ctx, m, Vector3.new(30, 3.4, 0.4), 0, 9.6, WS_FRONT - RIB - 0.2, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "Sign" })
	label(sign, Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.primary)

	-- inside: steel tie beams under the roof with the back room's lights
	local ix = hx - t
	for _, z in { WS_FRONT + 10, WS_ZC + 8 } do
		box(ctx, m, Vector3.new(2 * ix, 0.6, 0.6), 0, WS_H - 0.3, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TieBeam" })
	end
	for _, x in { -16, 0 } do
		ceilingLight(ctx, m, x, WS_H - 0.6, WS_FRONT + 10, 8, 28)
	end
	-- back room, west: workbench under a tool board
	local benchX = -ix + 1.5
	box(ctx, m, Vector3.new(3, 0.4, 10), benchX, FW + 3, -216, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Workbench" })
	for _, z in { -220.6, -211.4 } do
		box(ctx, m, Vector3.new(3, 2.8, 0.4), benchX, FW + 1.4, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "BenchLeg" })
	end
	box(ctx, m, Vector3.new(1.2, 0.9, 1), benchX, FW + 3.65, -218.5, { Color = Color3.fromRGB(40, 90, 160), Material = Enum.Material.Metal, Name = "Vice" })
	box(ctx, m, Vector3.new(0.2, 4, 9), -ix + 0.1, FW + 6, -216, { Color = Color3.fromRGB(150, 110, 70), Material = Enum.Material.Wood, Name = "ToolBoard" })
	for k = 0, 3 do
		box(ctx, m, Vector3.new(0.2, 1.6, 0.3), -ix + 0.3, FW + 6, -219.6 + k * 2.4, { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "Spanner" })
	end
	poster(m, ctx.CF(-20, FW + 5, WS_FRONT + t, 180), 5, 3, { "SAFETY FIRST", "SAFETY SECOND", "THEN LAPS" }, Color3.fromRGB(250, 214, 80))
	poster(m, ctx.CF(-ix, FW + 5, -206, -90), 4.4, 3, { "LAP RECORD", "0:41", "BEAT IT" }, Color3.fromRGB(250, 250, 246))

	-- back room, east: the mezzanine office on three posts
	local mz = WS_MEZZ
	local deckProps = { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "Mezzanine" }
	box(ctx, m, Vector3.new(mz.x1 - mz.x0, 0.4, mz.z1 - mz.z0), (mz.x0 + mz.x1) / 2, mz.top - 0.2, (mz.z0 + mz.z1) / 2, deckProps)
	local postH = mz.top - 0.4 - FW
	for _, p in { { mz.x0 + 0.55, mz.z1 - 0.25 }, { mz.x1 - 0.25, mz.z1 - 0.25 } } do
		box(ctx, m, Vector3.new(0.5, postH, 0.5), p[1], FW + postH / 2, p[2], { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "MezzPost" })
	end
	-- the stair: along the front wall from just east of the door, up east onto the deck's west
	-- edge; the wall side has a handrail, the open side a glass balustrade with a solid panel
	-- under it, and a closer under its top end keeps anyone from walking in under the treads
	local st = WS_STAIR
	local sz = st.z0 + st.w / 2
	flight(ctx, m, Vector3.new(st.x0, FW, sz), 90, st.run, st.w, mz.top - FW, { Color = Palette.Steel, Material = Enum.Material.DiamondPlate }, {
		wallRail = 1,
		balustrade = -1,
		spandrel = -1,
	})
	box(ctx, m, Vector3.new(0.3, mz.top - 0.4 - FW, st.w), mz.x0 + 0.15, FW + (mz.top - 0.4 - FW) / 2, sz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "StairCloser" })
	-- the deck's open edge continues the balustrade's line to the east wall
	railing(ctx, m, st.x0 + st.run - 0.45, sz + st.w / 2 - 0.2, mz.x1 - 0.15, sz + st.w / 2 - 0.2, mz.top, true)
	-- office on the deck: a desk along the front wall, one facing the east wall, a filing
	-- cabinet, the race plan, a framed photo, a rug and a desk lamp; the arrival strip
	-- (X 16.8..19) stays clear
	desk(ctx, m, 21.6, mz.top, mz.z0 + 1.6, 180, Palette.Wood, 1)
	desk(ctx, m, 25.3, mz.top, -216.2, 90, Palette.Wood, 2)
	box(ctx, m, Vector3.new(2.2, 3.6, 2), 26.4, mz.top + 1.8, mz.z0 + 1.1, { Color = Color3.fromRGB(196, 186, 160), Material = Enum.Material.Metal, Name = "FilingCabinet" })
	poster(m, ctx.CF(21.6, mz.top + 4.8, WS_FRONT + t, 180), 7, 2.4, { "RACE PLAN", "QUALIFY, PIT ON LAP 6" }, Palette.White)
	rug(ctx, m, 21.2, mz.top, -215.6, 4.4, 3.4, ctx.colors.primary)
	deskLamp(ctx, m, 19.7, mz.top + 2.825, mz.z0 + 1.2)
	photo(m, ctx.CF(mz.x1, mz.top + 7, -216.2, 90), 3.6, 2.6, "FIRST LAP", ctx.colors)
	ceilingLight(ctx, m, 18, WS_H - 0.6, WS_FRONT + 10, 6, 20)
	ceilingLight(ctx, m, 22.5, WS_H - 0.6, -217, 6, 22)
	-- under the deck: a tyre store on the floor along the front wall
	for k = 0, 2 do
		for h = 0, 2 do
			disc(ctx, m, 0.8, 2.6, 19.6 + k * 2.9, FW + 0.4 + h * 0.9, WS_FRONT + t + 1.5, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
			disc(ctx, m, 0.84, 1.4, 19.6 + k * 2.9, FW + 0.4 + h * 0.9, WS_FRONT + t + 1.5, { Color = Color3.fromRGB(120, 122, 128), Material = Enum.Material.Metal, Name = "TyreRim" })
		end
	end
end

-- ─────────────────────────────── stage 2+: factory + floors ───────────────────────────────
-- The ground floor is a walk-in build hall with all ten pit garages of the garage row along its
-- track side (Config/GarageSlots: an opening per bay, a partition between bays, each open at the
-- back into the hall) and the hall behind them: the entrance from the promenade, the Team Office
-- podium, a telemetry desk, parts racks, an engine bench and the buy pads on the partition lines.
-- The fascia's underside is the ceiling. Every storey above is a real floor (Design Office,
-- Trophy Hall, Esports Lounge), walked up to by one stair core at the hall's east end that
-- climbs through every floor to a bulkhead on the roof (the hospitality deck, the helipad and the
-- sky lounge are up there).
local GARAGE_H = 10 -- opening height above the hall floor
local ENTRANCE_W, ENTRANCE_H = 10, 7.6
local HALL_T = 0.6 -- hall wall thickness
local CEIL = GROUND_H - 3.2 -- 12.8: fascia underside
-- Stair core: one straight run per level along a band at the hall's promenade side, every run
-- stacked right over the one below (same foot, same top), so each flight has the next level's
-- flight 12 over it: 10.8 clear under its soffit (Facility's flights stay within STAIR_DEPTH of
-- their walking line). A run is two flights and a level landing between them; it ends at
-- RUN_TOP, where the level's landing (RUN_TOP..CORE.x1, the floor itself) opens north onto the
-- floor. The band is 8.4 wide, 8.2 clear: a solid core wall on the promenade side (handrail on
-- it), the east wall, and on each level a floor-to-ceiling glass wall on the north side from
-- just past the foot to RUN_TOP, so the flights are closed in (no rail across anyone's way, no
-- walking in under a flight) and a camera behind a climber sees through the glass. The hall's run
-- climbs 16.4 (two 8.2 flights over 16, 27 degrees), the others 12 (two 6 over 14, 23 degrees).
-- The slabs over each run are cut away from where the flight below comes within 10 of them
-- (HOLE_G over the hall's run, HOLE_U over the others; tools/test_facility measures it). On the
-- roof a bulkhead 11.4 tall closes over the last run, its door on the north side at the landing.
local CORE = { x0 = 13.5, x1 = 60, z0 = -218.75, z1 = -210.35 } -- the band; x1 = east wall's room face
local WELL_W = CORE.z1 - CORE.z0 - 0.2 -- clear between the walls' room faces (0.1 inside the band)
local CORE_ZC = (CORE.z0 + CORE.z1) / 2
local RUN_TOP = 52
local FOOT_G, FOOT_U = 14.5, 18 -- the hall's run starts at FOOT_G, every other one at FOOT_U
local FLIGHT_G, FLIGHT_U = 16, 14
local HOLE_G = { x0 = 18, x1 = RUN_TOP, z0 = CORE.z0, z1 = CORE.z1 }
local HOLE_U = { x0 = 18.8, x1 = RUN_TOP, z0 = CORE.z0, z1 = CORE.z1 }
local BULK_H = 11.4 -- the roof bulkhead, roof to lid
local CORE_WALL = Color3.fromRGB(226, 216, 198)

-- Floor-top heights of every level the core serves: the hall, each storey, then the roof.
local function levels(stage: number): { number }
	local out = { Land.FLOOR_FACTORY }
	local n = storeys(stage)
	for f = 1, n do
		table.insert(out, GROUND_H + (f - 1) * FLOOR_H + 0.8)
	end
	local _, _, ry = roof(stage)
	table.insert(out, ry + 0.6)
	return out
end

-- A glass wall along X at z (its room faces 0.15 either side): the pane, a kick plate and
-- mullions about every 6 studs, floor y0 to ceiling y1.
local function glassWall(ctx: Ctx, m: Instance, x0: number, x1: number, y0: number, y1: number, z: number)
	local len, h = x1 - x0, y1 - y0
	box(ctx, m, Vector3.new(len, h - 0.25, 0.16), (x0 + x1) / 2, y0 + 0.25 + (h - 0.25) / 2, z, { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.55, Name = "CoreGlass" })
	box(ctx, m, Vector3.new(len, 0.5, 0.26), (x0 + x1) / 2, y0 + 0.25, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "KickPlate" })
	local n = math.max(1, math.ceil(len / 6))
	for k = 0, n do
		box(ctx, m, Vector3.new(0.3, h, 0.3), x0 + len * k / n, y0 + h / 2, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Mullion" })
	end
end

local function stairCore(ctx: Ctx, m: Model, stage: number)
	local lv = levels(stage)
	local roofTop = lv[#lv]
	local top = roofTop + BULK_H -- the bulkhead lid's underside
	local steel = { Color = Color3.fromRGB(150, 140, 128), Material = Enum.Material.WoodPlanks }
	local wall = { Color = CORE_WALL, Material = Enum.Material.SmoothPlastic, Name = "CoreWall" }
	local FF = lv[1]
	local zGlass = CORE.z1 + 0.15 -- the glass and the bulkhead's north wall stand on the slab, clear of the hole
	for i = 1, #lv - 1 do
		local y0, y1 = lv[i], lv[i + 1]
		local half = (y1 - y0) / 2
		local foot = if i == 1 then FOOT_G else FOOT_U
		local fr = if i == 1 then FLIGHT_G else FLIGHT_U
		local land = RUN_TOP - foot - 2 * fr
		stairRun(ctx, m, Vector3.new(foot, y0, CORE_ZC), 90, WELL_W, { { fr, half }, { land }, { fr, half } }, steel, { wallRail = 1 })
		-- the glass side on this level, floor to ceiling (the hall's ceiling, or the storey's
		-- ceiling panel 0.1 under its cap)
		local ceil = if i == 1 then CEIL - 0.1 else GROUND_H + (i - 1) * FLOOR_H - 0.4
		glassWall(ctx, m, foot + 1.5, RUN_TOP, y0, ceil, zGlass)
		-- a warm wall light high over the mid landing, and one over the arrival landing
		local landX = foot + fr + land / 2
		local lamp = box(ctx, m, Vector3.new(3, 0.6, 0.2), landX, y0 + half + 9.5, CORE.z0 + 0.2, { Color = WARM_GLOW, Material = Enum.Material.Neon, CanCollide = false, CastShadow = false, Name = "StairLight" })
		warmLight(lamp, 20, 1)
		if i == 1 then
			-- the pocket under the first landing is closed off from the void under the hall's run
			box(ctx, m, Vector3.new(0.3, CEIL - 0.1 - FF, WELL_W), RUN_TOP + 0.15, FF + (CEIL - 0.1 - FF) / 2, CORE_ZC, { Color = CORE_WALL, Material = Enum.Material.SmoothPlastic, Name = "StairCloser" })
			warmPanel(ctx, m, (RUN_TOP + CORE.x1) / 2, ceil, CORE_ZC, 4, 3, 16) -- over the pocket's buy pad
		else
			warmPanel(ctx, m, (RUN_TOP + CORE.x1) / 2, ceil, CORE_ZC, 4, 3, 16)
		end
	end
	-- south wall up to the roof, the bulkhead's part of it from there; east wall the whole way
	-- (the south wall stops under the roof slab, the bulkhead's part starts there)
	local ry = roofTop - 0.6
	box(ctx, m, Vector3.new(CORE.x1 - CORE.x0, ry - FF, 0.3), (CORE.x0 + CORE.x1) / 2, FF + (ry - FF) / 2, CORE.z0 - 0.05, wall)
	local bx0 = HOLE_U.x0 - 0.2 -- the bulkhead's west wall, its room face 0.1 inside the hole
	box(ctx, m, Vector3.new(CORE.x1 - (bx0 - 0.15), top - ry, 0.3), (bx0 - 0.15 + CORE.x1) / 2, ry + (top - ry) / 2, CORE.z0 - 0.05, wall)
	local ez0, ez1 = CORE.z0 - 0.2, zGlass + 0.15
	box(ctx, m, Vector3.new(0.3, top - FF, ez1 - ez0), CORE.x1 + 0.15, FF + (top - FF) / 2, (ez0 + ez1) / 2, wall)
	-- the bulkhead: west wall, north wall to the door (X RUN_TOP..CORE.x1, 9 high), a lid
	local wz0, wz1 = CORE.z0 + 0.1, zGlass - 0.15
	box(ctx, m, Vector3.new(0.3, BULK_H, wz1 - wz0), bx0, roofTop + BULK_H / 2, (wz0 + wz1) / 2, wall)
	box(ctx, m, Vector3.new(RUN_TOP - (bx0 - 0.15), BULK_H, 0.3), (RUN_TOP + bx0 - 0.15) / 2, roofTop + BULK_H / 2, zGlass, wall)
	local DOOR_H = 9
	box(ctx, m, Vector3.new(CORE.x1 - RUN_TOP, BULK_H - DOOR_H, 0.3), (RUN_TOP + CORE.x1) / 2, roofTop + DOOR_H + (BULK_H - DOOR_H) / 2, zGlass, wall)
	box(ctx, m, Vector3.new(CORE.x1 + 0.7 - (bx0 - 0.55), 0.5, CORE.z1 + 0.6 - (CORE.z0 - 0.6)), (CORE.x1 + 0.7 + bx0 - 0.55) / 2, top + 0.25, CORE_ZC, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "BulkheadLid" })
	local sign = box(ctx, m, Vector3.new(5, 1.2, 0.1), (RUN_TOP + CORE.x1) / 2, roofTop + DOOR_H + (BULK_H - DOOR_H) / 2, zGlass + 0.2, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "RoofSign" })
	label(sign, Enum.NormalId.Back, "STAIRS", ctx.colors.primary, 30)
	warmPanel(ctx, m, (bx0 + RUN_TOP) / 2, top, CORE_ZC, 14, 3, 24)
	warmPanel(ctx, m, (RUN_TOP + CORE.x1) / 2, top, CORE_ZC, 4, 3, 16)
end

local function hall(ctx: Ctx, m: Model, stage: number)
	local FF = Land.FLOOR_FACTORY
	local white = { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Hall" }
	local inner = { Color = Color3.fromRGB(214, 218, 222), Material = Enum.Material.SmoothPlastic, Name = "Partition" }
	local hx, t = HQ_W / 2, HALL_T
	local wallH = CEIL - FF
	local wy = FF + wallH / 2
	box(ctx, m, Vector3.new(HQ_W + 0.8, FF, HQ_DEPTH + 0.8), 0, FF / 2, HQ_ZC, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "Plinth" })
	-- end walls
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, wallH, HQ_DEPTH - 2 * t), sx * (hx - t / 2), wy, HQ_ZC, white)
	end
	-- promenade side: entrance in the middle, glazing band either side of it
	local fz = HQ_FRONT + t / 2
	local eh = ENTRANCE_W / 2
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(hx - eh, wallH, t), sx * (hx + eh) / 2, wy, fz, white)
		box(ctx, m, Vector3.new(hx - eh - 7, 6, 0.4), sx * (hx + eh) / 2 - sx * 0.5, 6.5, HQ_FRONT - 0.2, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.2, Name = "Glazing" })
		box(ctx, m, Vector3.new(0.6, ENTRANCE_H, 0.4), sx * (eh + 0.3), FF + ENTRANCE_H / 2, HQ_FRONT - 0.2, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "EntranceJamb" })
	end
	box(ctx, m, Vector3.new(ENTRANCE_W, CEIL - FF - ENTRANCE_H, t), 0, FF + ENTRANCE_H + (CEIL - FF - ENTRANCE_H) / 2, fz, white)
	-- track side: one 12-wide opening per bay, piers on the partition lines, lintels over them
	local bz = HQ_BACK - t / 2
	local xs: { number } = {}
	for _, b in GarageSlots.BAYS do
		table.insert(xs, b.x)
	end
	table.sort(xs)
	local edges: { number } = { -hx }
	for _, x in xs do
		table.insert(edges, x - 6)
		table.insert(edges, x + 6)
	end
	table.insert(edges, hx)
	for k = 1, #edges - 1, 2 do
		local x0, x1 = edges[k], edges[k + 1]
		box(ctx, m, Vector3.new(x1 - x0, wallH, t), (x0 + x1) / 2, wy, bz, white)
	end
	local ly = FF + GARAGE_H
	for _, x in xs do
		box(ctx, m, Vector3.new(12, CEIL - ly, t), x, (ly + CEIL) / 2, bz, white)
	end
	-- partitions between the bays, from the track wall back to the hall (Z -200)
	local pz0 = GarageSlots.BAY_Z0
	for k = 1, #xs - 1 do
		local px = (xs[k] + xs[k + 1]) / 2
		box(ctx, m, Vector3.new(0.4, wallH, (HQ_BACK - t) - pz0), px, wy, (HQ_BACK - t + pz0) / 2, inner)
	end
	-- a steel beam along the backs of the bays carrying their gantry lights (GarageRow)
	box(ctx, m, Vector3.new(HQ_W - 2 * t, 0.8, 0.6), 0, CEIL - 0.4, pz0 - 0.3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "BayBeam" })
	-- a white ceiling under the fascia (its underside is team colour), cut round the stairwell
	slab(ctx, m, { x0 = -hx + t, x1 = hx - t, z0 = HQ_FRONT + t, z1 = HQ_BACK - t }, CEIL - 0.1, CEIL, {
		Color = WHITE,
		Material = Enum.Material.SmoothPlastic,
		Name = "Ceiling",
	}, if storeys(stage) > 0 then HOLE_G else nil)
	-- hall lights, a row along the middle (west of the stair core) and two behind the core
	for _, x in { -54, -30, -6, 6 } do
		ceilingLight(ctx, m, x, CEIL, -214, 10, 34)
	end
	for _, x in { 30, 46 } do
		ceilingLight(ctx, m, x, CEIL, -223, 8, 26)
	end
	-- parts racks on the promenade wall, either side
	local rack = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "PartsRack" }
	for _, sx in { -1, 1 } do
		local x = sx * 42
		for _, dx in { -9.85, 9.85 } do
			box(ctx, m, Vector3.new(0.3, 7, 2), x + dx, FF + 3.5, HQ_FRONT + t + 1, rack)
		end
		for _, y in { 1.2, 3.6, 6 } do
			box(ctx, m, Vector3.new(19.4, 0.2, 2), x, FF + y, HQ_FRONT + t + 1, rack)
			for k = 0, 3 do
				box(ctx, m, Vector3.new(3.2, 1.2, 1.6), x - 7.2 + k * 4.8, FF + y + 0.7, HQ_FRONT + t + 1, {
					Color = if (k + math.floor(y)) % 2 == 0 then ctx.colors.primary else Palette.White,
					Material = Enum.Material.SmoothPlastic,
					CanCollide = false,
					Name = "PartsCrate",
				})
			end
		end
	end
	for _, x in { -42, 42 } do
		local b = box(ctx, m, Vector3.new(8, 2.6, 0.1), x, CEIL - 2, HQ_FRONT + t + 0.05, { Color = ctx.colors.primary, Material = Enum.Material.Fabric, CanCollide = false, Name = "Banner" })
		label(b, Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.secondary, 30)
	end
	-- just inside the entrance: a team-colour mat and a bench either side
	box(ctx, m, Vector3.new(ENTRANCE_W, 0.1, 6), 0, FF + 0.05, HQ_FRONT + t + 3, { Color = ctx.colors.primary, Material = Enum.Material.Fabric, CanCollide = false, Name = "EntranceMat" })
	-- telemetry desk against the promenade wall east of the entrance, a big wall screen over it
	local wallZ = HQ_FRONT + t
	desk(ctx, m, 18.5, FF, wallZ + 1.3, 180, Palette.White, 2)
	desk(ctx, m, 25, FF, wallZ + 1.3, 180, Palette.White, 2)
	wallScreen(m, ctx.CF(21.75, FF + 8.2, wallZ, 180), 12, 4.4, { "LIVE TELEMETRY", "SECTOR 1   SECTOR 2   SECTOR 3" }, Color3.fromRGB(120, 230, 255))
	whiteboard(m, ctx.CF(32, FF + 5.2, wallZ, 180), 5, 3.2, { "RACE WEEKEND", "FRIDAY: PRACTICE", "SUNDAY: RACE" }, ctx.colors.primary)
	-- engine bench at the west end: a bench along the end wall, an engine on a stand
	local ex = -hx + t
	box(ctx, m, Vector3.new(3, 0.4, 12), ex + 1.5, FF + 3, -218, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "EngineBench" })
	for _, z in { -223.6, -212.4 } do
		box(ctx, m, Vector3.new(3, 2.8, 0.4), ex + 1.5, FF + 1.4, z, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "BenchLeg" })
	end
	box(ctx, m, Vector3.new(2.6, 0.3, 2.6), -62, FF + 0.15, -219, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "StandBase" })
	box(ctx, m, Vector3.new(0.4, 2.6, 0.4), -62, FF + 1.6, -219, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "StandPost" })
	box(ctx, m, Vector3.new(2.4, 2, 3.6), -62, FF + 3.9, -219, { Color = Color3.fromRGB(64, 66, 72), Material = Enum.Material.Metal, Name = "Engine" })
	for _, dz in { -1.2, 0, 1.2 } do
		Geometry.cylinder(m, 0.9, 0.7, ctx.CF(-62, FF + 5.3, -219 + dz) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Intake" })
	end
	-- warm touches: plants either side of the entrance, a water cooler by the Team Office, team
	-- photos on the promenade wall
	for _, x in { -8, 8 } do
		plant(ctx, m, x, FF, wallZ + 1.6)
	end
	waterCooler(ctx, m, -17, FF, wallZ + 0.9)
	photo(m, ctx.CF(-24, FF + 5.6, wallZ, 180), 4.4, 3.2, "FIRST PODIUM", ctx.colors)
	photo(m, ctx.CF(-30, FF + 5.6, wallZ, 180), 3.2, 2.4, "THE CREW", ctx.colors)
	photo(m, ctx.CF(9, FF + 5.6, wallZ, 180), 4.4, 3.2, "OUR FIRST CAR", ctx.colors)
	indoorVolume(ctx, m, { x0 = -hx + t, x1 = hx - t, z0 = HQ_FRONT + t, z1 = HQ_BACK - t }, FF, CEIL)
	-- the stair core from the first upper floor. The pocket under its first landing (X 52..60
	-- behind the StairCloser, open north) is kept empty for the building's next-floor buy pad
	-- (Config/Land STAGE_HOMES f_floor2..f_skylounge), a dead end nobody walks through on the way
	-- to the stair's foot at the core's west end; from stage 2 the pad stands on that spot. The
	-- crew rest corner is in the hall's south-east corner, east of the core.
	if storeys(stage) > 0 then
		stairCore(ctx, m, stage)
	end
	local cx = (CORE.x1 + 0.3 + hx - t) / 2 -- between the core's east wall and the hall's end wall
	sofa(ctx, m, cx - 0.2, FF, wallZ + 1.7, 180, 5.6, Color3.fromRGB(120, 72, 52))
	coffeeTable(ctx, m, cx - 0.2, FF, wallZ + 5.2, 4.4, 2.6)
	plant(ctx, m, hx - t - 1.2, FF, wallZ + 4.6)
	floorLamp(ctx, m, CORE.x1 + 1.1, FF, wallZ + 1.2)
end

-- Per-floor interiors. Every storey is three rooms behind opaque wood partitions at PART_X (each
-- 0.4 thick, floor to ceiling, an 8.5-high doorway each at DOORS): the lobby round the stair
-- core in the east (reception, a lounge, the water cooler, team photos), the floor's theme in
-- the middle and the west rooms. The partitions break up the 130-stud sight lines that made the
-- old open floors read as an endless white corridor. `r` is the floor's inner rect (the walls'
-- room faces), y the carpet's top, ceil the ceiling's underside. Keep-outs: the stair core band
-- (X 13.5..60.3, Z -219..-209.6), the walk to its foot (X 12..21) and the arrival exit
-- (X 50..61, Z -209.6..-201).
local PART_X = { 10, -26 }
local DOORS = { { -205, -197 }, { -190, -182 } }
local PART_DOOR_H = 8.5
local LEATHER = Color3.fromRGB(120, 72, 52)
local FABRIC = Color3.fromRGB(70, 78, 96)
local OAK = Color3.fromRGB(184, 146, 104)
local EAST_FACE, WEST_EAST_FACE, WEST_FACE = PART_X[1] - 0.2, PART_X[2] + 0.2, PART_X[2] - 0.2

-- The two partitions, z0..z1 (the facade's room faces), from the carpet top y to ceil.
local function partitions(ctx: Ctx, m: Instance, z0: number, z1: number, y: number, ceil: number)
	local wood = { Color = OAK, Material = Enum.Material.Wood, Name = "Partition" }
	for k, x in PART_X do
		local d0, d1 = DOORS[k][1], DOORS[k][2]
		local h = ceil - y
		box(ctx, m, Vector3.new(0.4, h, d0 - z0), x, y + h / 2, (z0 + d0) / 2, wood)
		box(ctx, m, Vector3.new(0.4, h, z1 - d1), x, y + h / 2, (d1 + z1) / 2, wood)
		box(ctx, m, Vector3.new(0.4, ceil - y - PART_DOOR_H, d1 - d0), x, y + PART_DOOR_H + (ceil - y - PART_DOOR_H) / 2, (d0 + d1) / 2, wood)
		-- a dark frame round the doorway, 0.1 proud of both faces
		for _, dz in { d0 + 0.15, d1 - 0.15 } do
			box(ctx, m, Vector3.new(0.6, PART_DOOR_H - 0.3, 0.3), x, y + (PART_DOOR_H - 0.3) / 2, dz, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "DoorFrame" })
		end
		box(ctx, m, Vector3.new(0.6, 0.3, d1 - d0), x, y + PART_DOOR_H - 0.15, (d0 + d1) / 2, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "DoorFrame" })
	end
end

-- A glass meeting room in the corner x0..x1, z0..z1 of a room: glass walls (collidable) along
-- z0 and x1, a 5-wide doorway in the x1 wall at Z dz..dz+5, a corner post and door jambs.
local function glassRoom(ctx: Ctx, m: Instance, x0: number, x1: number, z0: number, z1: number, dz: number, y: number, ceil: number)
	local glass = { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.6, Name = "MeetingGlass" }
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "GlassFrame" }
	local h = ceil - y
	box(ctx, m, Vector3.new(x1 - 0.08 - x0, h, 0.16), (x0 + x1 - 0.08) / 2, y + h / 2, z0, glass)
	box(ctx, m, Vector3.new(0.16, h, dz - (z0 - 0.08)), x1, y + h / 2, (z0 - 0.08 + dz) / 2, glass)
	box(ctx, m, Vector3.new(0.16, h, z1 - (dz + 5)), x1, y + h / 2, (dz + 5 + z1) / 2, glass)
	box(ctx, m, Vector3.new(0.16, ceil - y - PART_DOOR_H, 5), x1, y + PART_DOOR_H + (ceil - y - PART_DOOR_H) / 2, dz + 2.5, glass)
	box(ctx, m, Vector3.new(0.3, h, 0.3), x1, y + h / 2, z0, steel)
	for _, jz in { dz + 0.15, dz + 4.85 } do
		box(ctx, m, Vector3.new(0.3, PART_DOOR_H, 0.3), x1, y + PART_DOOR_H / 2, jz, steel)
	end
end

-- A meeting table along X at (x, z) with `n` chairs a side.
local function meetingTable(ctx: Ctx, m: Instance, x: number, y: number, z: number, len: number, n: number)
	box(ctx, m, Vector3.new(len, 0.3, 5), x, y + 2.7, z, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "MeetingTable" })
	box(ctx, m, Vector3.new(len - 2, 2.55, 1), x, y + 1.275, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TableBase" })
	for k = 1, n do
		local cx = x - len / 2 + (k - 0.5) * len / n
		for _, sz in { -1, 1 } do
			box(ctx, m, Vector3.new(1.6, 0.3, 1.6), cx, y + 1.6, z + sz * 3.4, { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "Chair" })
			box(ctx, m, Vector3.new(1.6, 1.8, 0.3), cx, y + 2.65, z + sz * 4.25, { Color = Palette.Black, Material = Enum.Material.Fabric, Name = "ChairBack" })
			box(ctx, m, Vector3.new(0.3, 1.45, 0.3), cx, y + 0.725, z + sz * 3.4, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ChairPost" })
		end
	end
end

-- The east room on every storey: the arrival from the stair core opens into it.
local function lobbyRoom(ctx: Ctx, m: Model, r: Rect, y: number, ceil: number, title: string)
	receptionDesk(ctx, m, 44, y, -200, 0, 8, title)
	-- the lounge: a team rug, two sofas round a coffee table, a floor lamp
	rug(ctx, m, 27, y, -190, 13.4, 12, ctx.colors.primary)
	sofa(ctx, m, 27, y, -186.5, 0, 10, LEATHER)
	sofa(ctx, m, 32.5, y, -191.8, 90, 7, LEATHER)
	coffeeTable(ctx, m, 27, y, -191.5, 6, 2.6)
	floorLamp(ctx, m, 20.8, y, -186.5)
	waterCooler(ctx, m, r.x1 - 1.2, y, -192)
	-- two hot desks by the track-side windows, a trophy cabinet on the east wall
	for _, x in { 46, 51.5 } do
		desk(ctx, m, x, y, r.z1 - 1.3, 0, Palette.White, 2)
	end
	trophyCabinet(ctx, m, r.x1 - 1.1, y, r.z1 - 8, 90, 6)
	plant(ctx, m, r.x1 - 2, y, r.z1 - 2)
	plant(ctx, m, EAST_FACE + 2.4, y, r.z1 - 2)
	plant(ctx, m, 38, y, -201)
	if r.x1 - CORE.x1 > 4 then
		plant(ctx, m, (CORE.x1 + 0.3 + r.x1) / 2, y, -215)
	end
	-- team photos and the week's plan on the partition's lobby face
	local px = PART_X[1] + 0.2
	photo(m, ctx.CF(px, y + 5.4, -214, -90), 4.4, 3.2, "THE CREW", ctx.colors)
	photo(m, ctx.CF(px, y + 5.4, -189, -90), 4.4, 3.2, "FIRST PODIUM", ctx.colors)
	whiteboard(m, ctx.CF(px, y + 5.2, r.z1 - 4.5, -90), 5, 3.2, { "THIS WEEK", "WIND TUNNEL MONDAY", "SIM SESSION FRIDAY" }, ctx.colors.primary)
	warmPanel(ctx, m, 27, ceil, -190, 6, 4, 22)
	warmPanel(ctx, m, 44, ceil, -199, 6, 3, 20)
	warmPanel(ctx, m, r.x1 - 8, ceil, -190, 4, 4, 20)
	warmPanel(ctx, m, 40, ceil, r.z1 - 6, 6, 3, 20)
	warmPanel(ctx, m, 16, ceil, -205, 4, 3, 18)
end

-- Floor 1: the Design Office. Middle room: four desk pods, a whiteboard, a bookshelf and the
-- airflow screen; west room: a glass meeting room on the track side, two more pods and a lounge.
local function designOffice(ctx: Ctx, m: Model, r: Rect, y: number, ceil: number)
	for _, p in { { -16, -214 }, { 0, -214 }, { -16, -199 }, { 0, -199 } } do
		deskPod(ctx, m, p[1], y, p[2], Palette.White)
		warmPanel(ctx, m, p[1], ceil, p[2] + 1.2, 8, 3, 18)
	end
	whiteboard(m, ctx.CF(EAST_FACE, y + 5.4, -214, 90), 8, 4, { "WING CONCEPTS", "OPTION A: MORE DOWNFORCE", "OPTION B: LESS DRAG" }, ctx.colors.primary)
	bookshelf(ctx, m, EAST_FACE - 0.8, y, -186, 90, 8)
	wallScreen(m, ctx.CF(WEST_EAST_FACE, y + 5.5, -207, -90), 14, 5, { "AIRFLOW STUDY", "FRONT WING, REVISION 7" }, Color3.fromRGB(120, 255, 190))
	for _, p in { { -23.5, r.z0 + 2 }, { 7.5, r.z0 + 2 }, { -23.5, r.z1 - 2 }, { 7.5, r.z1 - 2 } } do
		plant(ctx, m, p[1], y, p[2])
	end
	-- west room: the meeting room in the track-side corner
	local mx1 = -44
	glassRoom(ctx, m, r.x0 - 0.1, mx1, -192, r.z1 + 0.1, -190, y, ceil)
	local mcx, mcz = (r.x0 + mx1) / 2, (-192 + r.z1) / 2
	meetingTable(ctx, m, mcx, y, mcz, 14, 4)
	pendant(ctx, m, mcx - 3.5, ceil, mcz)
	pendant(ctx, m, mcx + 3.5, ceil, mcz)
	whiteboard(m, ctx.CF(mcx, y + 5.2, -192 + 0.08, 180), 8, 3.6, { "RACE DEBRIEF", "PIT STOP: 2.4 SECONDS", "TYRES: ONE MORE LAP" }, ctx.colors.primary)
	-- two pods by the windows, a lounge by the partition
	for _, x in { -58, -42 } do
		deskPod(ctx, m, x, y, -214, Palette.White)
		warmPanel(ctx, m, x, ceil, -212.8, 8, 3, 18)
	end
	rug(ctx, m, -36.5, y, -200.5, 14, 9, ctx.colors.primary)
	sofa(ctx, m, -36, y, -197, 0, 9, FABRIC)
	sofa(ctx, m, -43, y, -201, -90, 7, FABRIC)
	coffeeTable(ctx, m, -36, y, -201.5, 6, 2.6)
	floorLamp(ctx, m, -29, y, -196.5)
	warmPanel(ctx, m, -36, ceil, -200.5, 6, 4, 20)
	bookshelf(ctx, m, WEST_FACE - 0.8, y, -222, 90, 8)
	bookshelf(ctx, m, WEST_FACE - 0.8, y, -213, 90, 8)
	photo(m, ctx.CF(WEST_FACE, y + 5.4, -203, 90), 3.2, 2.4, "FIRST LAP", ctx.colors)
	plant(ctx, m, r.x0 + 2, y, r.z0 + 2)
	plant(ctx, m, r.x0 + 2, y, -195)
end

-- Floor 2: the Trophy Hall. Middle room: a runner from the lobby doorway, trophies on plinths
-- along it, glass cabinets on both partitions; west room: the big cup on its plinth, benches,
-- cabinets on the end wall, the hall's screen and photos.
local function trophyHall(ctx: Ctx, m: Model, r: Rect, y: number, ceil: number)
	rug(ctx, m, -7, y, -199, 30, 6, ctx.colors.primary)
	for _, p in { { -20, -207 }, { -8, -207 }, { 4, -207 }, { -14, -191 }, { -2, -191 } } do
		box(ctx, m, Vector3.new(3, 3.2, 3), p[1], y + 1.6, p[2], { Color = Palette.Black, Material = Enum.Material.Marble, Name = "Plinth" })
		cup(ctx, m, p[1], y + 3.2, p[2], 1.8)
	end
	for _, x in { -18, -7, 4 } do
		warmPanel(ctx, m, x, ceil, -199, 4, 4, 20)
	end
	trophyCabinet(ctx, m, EAST_FACE - 1.1, y, -214, 90, 12)
	trophyCabinet(ctx, m, EAST_FACE - 1.1, y, -183, 90, 10)
	trophyCabinet(ctx, m, WEST_EAST_FACE + 1.1, y, -212, -90, 12)
	photo(m, ctx.CF(WEST_EAST_FACE, y + 5.4, -201, -90), 3.2, 2.4, "FIRST WIN", ctx.colors)
	photo(m, ctx.CF(WEST_EAST_FACE, y + 5.4, -195.5, -90), 3.2, 2.4, "CHAMPIONS", ctx.colors)
	plant(ctx, m, -23.5, y, r.z0 + 2)
	plant(ctx, m, -23.5, y, r.z1 - 2)
	plant(ctx, m, 7.5, y, -193)
	warmPanel(ctx, m, -8, ceil, -184, 6, 4, 20)
	-- west room
	local hx, hz = -45, -199
	rug(ctx, m, hx, y, hz, 16, 12, ctx.colors.primary)
	box(ctx, m, Vector3.new(5, 4, 5), hx, y + 2, hz, { Color = Palette.Black, Material = Enum.Material.Marble, Name = "Plinth" })
	cup(ctx, m, hx, y + 4, hz, 3)
	for _, bz in { -207, -191 } do
		box(ctx, m, Vector3.new(6, 1.6, 2), hx, y + 0.8, bz, { Color = Palette.Wood, Material = Enum.Material.Wood, Name = "Bench" })
	end
	trophyCabinet(ctx, m, r.x0 + 1.1, y, -212, -90, 10)
	trophyCabinet(ctx, m, r.x0 + 1.1, y, -186, -90, 10)
	wallScreen(m, ctx.CF(WEST_FACE, y + 6, -212, 90), 12, 4.4, { "TROPHY HALL", "EVERY CUP WE HAVE WON" }, GOLD)
	photo(m, ctx.CF(WEST_FACE, y + 5.4, -203, 90), 3.2, 2.4, "THE GARAGE", ctx.colors)
	photo(m, ctx.CF(WEST_FACE, y + 5.4, -197, 90), 3.2, 2.4, "OUR FIRST CAR", ctx.colors)
	sofa(ctx, m, -34, y, -178.5, 0, 8, LEATHER)
	for _, p in { { r.x0 + 2, r.z0 + 2 }, { r.x0 + 2, r.z1 - 2 }, { -28.5, r.z0 + 2 }, { -28.5, r.z1 - 2 } } do
		plant(ctx, m, p[1], y, p[2])
	end
	warmPanel(ctx, m, hx, ceil, hz, 6, 6, 24)
	warmPanel(ctx, m, r.x0 + 6, ceil, -199, 4, 6, 20)
	warmPanel(ctx, m, -34, ceil, -184, 6, 3, 18)
	warmPanel(ctx, m, -40, ceil, -216, 6, 3, 18)
end

-- Floor 3: the Esports Lounge. Middle room: six sim rigs facing the big screen, a bar on the
-- track side; west room: sofas facing the league screen, the league table, the esports cabinet.
local function esportsLounge(ctx: Ctx, m: Model, r: Rect, y: number, ceil: number)
	local k = 0
	for _, x in { -12, 2 } do
		for _, z in { -212, -202, -192 } do
			simRig(ctx, m, x, y, z, 90, if k % 2 == 0 then ctx.colors.primary else ctx.colors.accent)
			k += 1
		end
	end
	wallScreen(m, ctx.CF(WEST_EAST_FACE, y + 5.5, -202, -90), 20, 7, { "ESPORTS LOUNGE", "LEAGUE NIGHT, EVERY FRIDAY" }, ctx.colors.accent)
	for _, z in { -214, -186 } do
		box(ctx, m, Vector3.new(0.2, 0.3, 10), EAST_FACE - 0.1, y + 9, z, { Color = ctx.colors.accent, Material = Enum.Material.Neon, CanCollide = false, Name = "Neon" })
	end
	-- the bar on the track side, pendants over it
	local bz = r.z1 - 4
	box(ctx, m, Vector3.new(12, 3.4, 2.4), -8, y + 1.7, bz, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Bar" })
	box(ctx, m, Vector3.new(12.4, 0.3, 2.8), -8, y + 3.55, bz, { Color = Palette.White, Material = Enum.Material.Marble, Name = "BarTop" })
	for s = -2, 2 do
		box(ctx, m, Vector3.new(1.2, 2.4, 1.2), -8 + s * 2.4, y + 1.2, bz - 2.4, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Stool" })
	end
	for _, x in { -12, -8, -4 } do
		pendant(ctx, m, x, ceil, bz)
	end
	warmPanel(ctx, m, -5, ceil, -212, 6, 3, 18)
	warmPanel(ctx, m, -5, ceil, -194, 6, 3, 18)
	plant(ctx, m, 7.5, y, r.z1 - 2)
	plant(ctx, m, -23.5, y, r.z0 + 2)
	-- west room
	wallScreen(m, ctx.CF(WEST_FACE, y + 5.5, -205, 90), 14, 6, { "LEAGUE NIGHT", "EVERY FRIDAY" }, ctx.colors.accent)
	rug(ctx, m, -38, y, -205, 14, 12, ctx.colors.primary)
	sofa(ctx, m, -40, y, -205, -90, 10, FABRIC)
	sofa(ctx, m, -46, y, -205, -90, 10, FABRIC)
	coffeeTable(ctx, m, -35, y, -205, 2.6, 6)
	floorLamp(ctx, m, -40, y, -211.5)
	floorLamp(ctx, m, -40, y, -198.5)
	whiteboard(m, ctx.CF(WEST_FACE, y + 5.2, -195, 90), 5, 3.6, { "LEAGUE TABLE", "1  TEAM DRIVER", "2  RESERVE DRIVER" }, ctx.colors.primary)
	trophyCabinet(ctx, m, r.x0 + 1.1, y, -190, -90, 8)
	for _, p in { { r.x0 + 2, r.z0 + 2 }, { r.x0 + 2, r.z1 - 2 }, { -28.5, r.z1 - 2 } } do
		plant(ctx, m, p[1], y, p[2])
	end
	warmPanel(ctx, m, -40, ceil, -205, 6, 6, 24)
	warmPanel(ctx, m, -44, ceil, -186, 6, 3, 18)
end

local FLOOR_FIT: { (Ctx, Model, Rect, number, number) -> () } = { designOffice, trophyHall, esportsLounge }
local FLOOR_TITLE = { "DESIGN OFFICE", "TROPHY HALL", "ESPORTS LOUNGE" }

-- One upper storey: slab (with the stairwell), carpet, walls with windows (or a glass curtain), a
-- cap under the next slab or the roof with a warm ceiling under it, the partitions and the
-- rooms. The ceiling's underside is 0.1 under the cap (the stair headroom counts on it).
local function storey(ctx: Ctx, m: Model, f: number, glassy: boolean)
	local inset = (f - 1) * SETBACK
	local w, d = HQ_W - 2 * inset, HQ_DEPTH - 2 * inset
	local y0 = GROUND_H + (f - 1) * FLOOR_H
	local floorTop = y0 + 0.8
	local capY = y0 + FLOOR_H - 0.3
	local ceil = capY - 0.1
	local bodyH = capY - floorTop
	local white = { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Slab" }
	local outer = { x0 = -w / 2, x1 = w / 2, z0 = HQ_ZC - d / 2, z1 = HQ_ZC + d / 2 }
	slab(ctx, m, outer, y0, floorTop, white, if f == 1 then HOLE_G else HOLE_U)
	local capR = { x0 = -w / 2 + 0.3, x1 = w / 2 - 0.3, z0 = HQ_ZC - d / 2 + 0.3, z1 = HQ_ZC + d / 2 - 0.3 }
	slab(ctx, m, capR, capY, y0 + FLOOR_H, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Terrace" }, HOLE_U)
	-- the rooms' rect (the walls' room faces), carpet on it (not in the core), the ceiling under it
	local r = { x0 = -w / 2 + 1, x1 = w / 2 - 1, z0 = HQ_ZC - d / 2 + 1, z1 = HQ_ZC + d / 2 - 1 }
	local carpet = ctx.colors.primary:Lerp(Color3.fromRGB(62, 58, 56), 0.8)
	slab(ctx, m, r, floorTop, floorTop + 0.1, { Color = carpet, Material = Enum.Material.Fabric, Name = "Carpet" }, { x0 = CORE.x0, x1 = CORE.x1 + 0.3, z0 = CORE.z0, z1 = CORE.z1 + 0.05 })
	slab(ctx, m, r, ceil, capY, { Color = Color3.fromRGB(244, 238, 228), Material = Enum.Material.SmoothPlastic, Name = "Ceiling" }, HOLE_U)
	local wallCY = floorTop + bodyH / 2
	local wallProps = { Color = Color3.fromRGB(240, 234, 224), Material = Enum.Material.SmoothPlastic, Name = "Wall" }
	-- walls: 0.5 thick, outer faces 0.5 inside the slab's edge
	local function side(len: number, cx: number, cz: number, alongX: boolean)
		local function piece(y0p: number, y1p: number, props: Geometry.PartProps, thick: number?)
			local th = thick or 0.5
			local size = if alongX then Vector3.new(len, y1p - y0p, th) else Vector3.new(th, y1p - y0p, len)
			box(ctx, m, size, cx, (y0p + y1p) / 2, cz, props)
		end
		if glassy then
			piece(floorTop, capY, { Color = Color3.fromRGB(70, 110, 140), Material = Enum.Material.Glass, Transparency = 0.35, Reflectance = 0.25, Name = "Curtain" }, 0.3)
		else
			piece(floorTop, floorTop + 2.7, wallProps)
			piece(floorTop + 7.7, capY, wallProps)
			piece(floorTop + 2.7, floorTop + 7.7, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.2, Transparency = 0.25, Name = "RibbonWindow" }, 0.3)
		end
	end
	side(w - 1, 0, HQ_ZC - d / 2 + 0.75, true)
	side(w - 1, 0, HQ_ZC + d / 2 - 0.75, true)
	side(d - 2, -w / 2 + 0.75, HQ_ZC, false)
	side(d - 2, w / 2 - 0.75, HQ_ZC, false)
	if glassy then
		for _, sz in { -1, 1 } do
			for mx = -w / 2 + 6, w / 2 - 6, 8 do
				box(ctx, m, Vector3.new(0.4, bodyH, 0.4), mx, wallCY, HQ_ZC + sz * (d / 2 - 0.3), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Mullion" })
			end
			for mz = -d / 2 + 5, d / 2 - 5, 8 do
				box(ctx, m, Vector3.new(0.4, bodyH, 0.4), sz * (w / 2 - 0.3), wallCY, HQ_ZC + mz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Mullion" })
			end
		end
	end
	local y = floorTop + 0.1
	-- partitions from the facade's room faces (the glass's, 0.1 out from the walls')
	partitions(ctx, m, r.z0 - 0.1, r.z1 + 0.1, y, ceil)
	-- the strip between the facade and the core's promenade wall is closed off at both ends
	if CORE.z0 - 0.2 - (r.z0 - 0.1) >= 0.5 then
		local zA, zB = r.z0 - 0.1, CORE.z0 - 0.2
		for _, x in { CORE.x0 + 0.15, CORE.x1 + 0.15 } do
			box(ctx, m, Vector3.new(0.3, ceil - y, zB - zA), x, y + (ceil - y) / 2, (zA + zB) / 2, { Color = CORE_WALL, Material = Enum.Material.SmoothPlastic, Name = "CoreCloser" })
		end
	end
	lobbyRoom(ctx, m, r, y, ceil, FLOOR_TITLE[f] or "TEAM HQ")
	local fit = FLOOR_FIT[f]
	if fit then
		fit(ctx, m, r, y, ceil)
	end
	indoorVolume(ctx, m, r, floorTop, ceil)
end

-- The sky lounge (stage 6): a glass penthouse on the roof, walked into from the roof by a door in
-- its east wall, with sofas, a bar and plants under a floating roof.
local SKY = { x0 = -40, x1 = 10, z0 = -212, z1 = -190 }
local function skyLounge(ctx: Ctx, m: Model, py: number)
	local cx, cz = (SKY.x0 + SKY.x1) / 2, (SKY.z0 + SKY.z1) / 2
	local w, d = SKY.x1 - SKY.x0, SKY.z1 - SKY.z0
	local h = 8.95
	local glass = { Color = Color3.fromRGB(150, 200, 225), Material = Enum.Material.Glass, Transparency = 0.45, Reflectance = 0.3, Name = "SkyLounge" }
	box(ctx, m, Vector3.new(w - 0.6, 0.2, d - 0.6), cx, py + 0.1, cz, { Color = Color3.fromRGB(120, 92, 70), Material = Enum.Material.WoodPlanks, Name = "LoungeFloor" })
	box(ctx, m, Vector3.new(w, h, 0.3), cx, py + h / 2, SKY.z0 + 0.15, glass)
	box(ctx, m, Vector3.new(w, h, 0.3), cx, py + h / 2, SKY.z1 - 0.15, glass)
	box(ctx, m, Vector3.new(0.3, h, d - 0.6), SKY.x0 + 0.15, py + h / 2, cz, glass)
	-- east wall: a 5-wide doorway in the middle
	local dz0, dz1 = cz - 2.5, cz + 2.5
	box(ctx, m, Vector3.new(0.3, h, dz0 - (SKY.z0 + 0.3)), SKY.x1 - 0.15, py + h / 2, (SKY.z0 + 0.3 + dz0) / 2, glass)
	box(ctx, m, Vector3.new(0.3, h, SKY.z1 - 0.3 - dz1), SKY.x1 - 0.15, py + h / 2, (dz1 + SKY.z1 - 0.3) / 2, glass)
	box(ctx, m, Vector3.new(0.3, h - 7.5, dz1 - dz0), SKY.x1 - 0.15, py + 7.5 + (h - 7.5) / 2, cz, glass)
	box(ctx, m, Vector3.new(58, 0.8, 30), cx, py + 9.4, cz, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "SkyRoof" })
	box(ctx, m, Vector3.new(58.4, 0.5, 30.4), cx, py + 9.0, cz, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "SkyGlow" })
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			-- 0.1 proud of the glass on both outer faces, so the posts never share its planes
			box(ctx, m, Vector3.new(0.6, h - 0.05, 0.6), cx + sx * (w / 2 - 0.2), py + (h - 0.05) / 2, cz + sz * (d / 2 - 0.2), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "SkyPost" })
		end
	end
	local fy = py + 0.2
	sofa(ctx, m, -30, fy, SKY.z0 + 3, 180, 12, Color3.fromRGB(236, 232, 222))
	sofa(ctx, m, -30, fy, SKY.z1 - 8, 0, 12, Color3.fromRGB(236, 232, 222))
	coffeeTable(ctx, m, -30, fy, cz - 1.5, 8, 4)
	box(ctx, m, Vector3.new(3, 3.4, 12), -4, fy + 1.7, cz - 2, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Bar" })
	box(ctx, m, Vector3.new(3.4, 0.3, 12.4), -4, fy + 3.55, cz - 2, { Color = Palette.White, Material = Enum.Material.Marble, Name = "BarTop" })
	for k = -2, 2 do
		box(ctx, m, Vector3.new(1.2, 2.4, 1.2), -6.6, fy + 1.2, cz - 2 + k * 2.4, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Stool" })
	end
	plant(ctx, m, SKY.x0 + 2, fy, SKY.z0 + 2)
	plant(ctx, m, SKY.x0 + 2, fy, SKY.z1 - 2)
	rug(ctx, m, -30, fy, cz - 1.5, 16, 7, ctx.colors.primary)
	floorLamp(ctx, m, -38, fy, cz - 1.5)
	ceilingLight(ctx, m, cx, py + 8.6, cz, 10, 30)
	indoorVolume(ctx, m, { x0 = SKY.x0 + 0.3, x1 = SKY.x1 - 0.3, z0 = SKY.z0 + 0.3, z1 = SKY.z1 - 0.3 }, fy, py + 8.75)
end

local function factory(ctx: Ctx, m: Model, stage: number)
	local glassy = ctx.owned.f_glass == true
	hall(ctx, m, stage)
	local n = storeys(stage)
	local fasciaHole = if n > 0 then HOLE_G else nil
	local fasciaProps = { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Fascia" }
	local pieces = slab(ctx, m, { x0 = -(HQ_W + 1) / 2, x1 = (HQ_W + 1) / 2, z0 = HQ_ZC - (HQ_DEPTH + 1) / 2, z1 = HQ_ZC + (HQ_DEPTH + 1) / 2 }, CEIL, if n > 0 then GROUND_H else GROUND_H + 0.4, fasciaProps, fasciaHole)
	-- (with floors above, the first floor's slab sits on the fascia: its bottom is the fascia's top)
	if #pieces == 1 then
		bothLabels(pieces[1], string.upper(ctx.team.name), ctx.colors.secondary, 14, 3)
	else
		label(pieces[1], Enum.NormalId.Front, string.upper(ctx.team.name), ctx.colors.secondary, 14, 3)
		label(pieces[2], Enum.NormalId.Back, string.upper(ctx.team.name), ctx.colors.secondary, 14, 3)
	end
	for f = 1, n do
		storey(ctx, m, f, glassy)
	end
	local rw, rd, ry = roof(stage)
	local roofHole = if n > 0 then HOLE_U else nil
	slab(ctx, m, { x0 = -rw / 2, x1 = rw / 2, z0 = HQ_ZC - rd / 2, z1 = HQ_ZC + rd / 2 }, ry, ry + 0.6, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "Roof" }, roofHole)
	for _, s in { -1, 1 } do
		box(ctx, m, Vector3.new(rw, 1.4, 0.6), 0, ry + 1.3, HQ_ZC + s * (rd / 2 - 0.3), { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Parapet" })
		box(ctx, m, Vector3.new(0.6, 1.4, rd - 1.2), s * (rw / 2 - 0.3), ry + 1.3, HQ_ZC, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "Parapet" })
	end
	-- rooftop plant: HVAC units in the front-left half (clear of every roof add-on and the bulkhead)
	local rtop = ry + 0.6
	local frontIn = HQ_ZC - rd / 2 + 0.6
	for k = 0, 2 do
		local hx = -38 + k * 9
		box(ctx, m, Vector3.new(7, 3, 4), hx, rtop + 1.5, frontIn + 3, { Color = Color3.fromRGB(200, 204, 208), Material = Enum.Material.Metal, Name = "HVAC" })
		disc(ctx, m, 0.3, 2.6, hx - 1.6, rtop + 3.15, frontIn + 3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "HVACFan" })
		disc(ctx, m, 0.3, 2.6, hx + 1.6, rtop + 3.15, frontIn + 3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "HVACFan" })
	end
	if stage == 2 then
		-- factory sawtooth skylights; glazed vertical faces look toward the track
		for k = 0, 3 do
			local sz = -213 + k * 11
			Geometry.wedge(m, Vector3.new(80, 2.5, 6), ctx.CF(-2, rtop + 1.25, sz), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Sawtooth" })
			box(ctx, m, Vector3.new(78, 2.2, 0.2), -2, rtop + 1.2, sz + 3.1, { Color = TINT, Material = Enum.Material.Glass, Reflectance = 0.3, Name = "SkylightGlass" })
		end
	end
	if stage >= 6 then
		skyLounge(ctx, m, rtop)
	end
	if not ctx.owned.f_lobby then
		-- stops at the glazing's front face (HQ_FRONT - 0.4)
		box(ctx, m, Vector3.new(30, 0.8, 5.6), 0, 8.4, HQ_FRONT - 3.2, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "Canopy" })
		for _, dx in { -13, 13 } do
			box(ctx, m, Vector3.new(0.6, 8, 0.6), dx, 4, HQ_FRONT - 5.4, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "CanopyPost" })
		end
	end
end

local function hq(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage == 0 then
		containerCamp(ctx, m)
	elseif stage == 1 then
		workshop(ctx, m)
	else
		factory(ctx, m, stage)
	end
end

-- ─────────────────────────────── team office kiosk ───────────────────────────────
-- A walk-up terminal inside the HQ at every stage, its own layer so buying the glass or the lobby
-- leaves it alone. Its "Team Office" ProximityPrompt (tag "TeamOffice") opens the office pages of
-- the owner's HQ tablet (UI/Tablet: TEAM and SEASON); each client switches off the prompts on
-- other teams' plots. Nothing here sells an item.
--   stage 0   trailer back wall X -42.2..-36.7, between the shoe shelf and the driver desk: a
--             filing cabinet with an old monitor on it, a sticky note and a bin
--   stage 1   back room's promenade wall, X -10.7..-8.3: steel pedestal, wall screen, sign
--   stage 2+  hall's promenade wall west of the entrance, X -13.5..-10.5: white podium, screen, sign
-- Each body stands 0.1 or more off its wall (brackets and sign plates touch it face to face), and
-- the walk from the doorway to it stays clear of pads.
local OFFICE_TAG = "TeamOffice"
local SIGHT_TAG = "PromptSight" -- client PromptSight: line of sight from the body, not the camera
local MONO = Font.new("rbxasset://fonts/families/RobotoMono.json", Enum.FontWeight.Bold)

-- Lines of text on the part's Front face, the first one larger. `glow` lights the text itself
-- (screens); without it the text takes the room light (paper). Small parts take a higher `pps`
-- so the canvas stays sharp.
local function writeLines(part: BasePart, lines: { string }, color: Color3, font: Font, glow: boolean, pps: number)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = pps
	gui.LightInfluence = if glow then 0 else 0.5
	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.VerticalAlignment = Enum.VerticalAlignment.Center
	list.Padding = UDim.new(0.04, 0)
	list.Parent = gui
	for i, text in lines do
		local t = Instance.new("TextLabel")
		t.BackgroundTransparency = 1
		t.Size = UDim2.fromScale(0.86, if i == 1 then 0.4 else 0.22)
		t.FontFace = font
		t.Text = text
		t.TextScaled = true
		t.TextColor3 = color
		t.LayoutOrder = i
		t.Parent = gui
	end
	gui.Parent = part
	if glow then
		local light = Instance.new("SurfaceLight")
		light.Face = Enum.NormalId.Front
		light.Range = 7
		light.Angle = 110
		light.Brightness = 0.6
		light.Color = color
		light.Parent = part
	end
end

-- The prompt hangs off an attachment on `part`, placed at plot-local `at` (in front of the
-- kiosk at chest height). Default key: E on keyboard, ButtonX on a gamepad, tap on touch.
local function officePrompt(ctx: Ctx, part: BasePart, at: Vector3)
	local att = Instance.new("Attachment")
	att.Name = "OfficePrompt"
	att.Parent = part
	att.WorldPosition = ctx.W(at.X, at.Y, at.Z)
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TeamOffice"
	prompt.ActionText = "Open"
	prompt.ObjectText = "Team Office"
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 8
	-- Roblox's line of sight casts from the camera, which a glass wall behind the player blocks;
	-- it is off, and client PromptSight hides the prompt while a floor or wall (glass too) stands
	-- between the character's body and it. The attachment hangs clear of the kiosk.
	prompt.RequiresLineOfSight = false
	prompt.Parent = att
	CollectionService:AddTag(prompt, OFFICE_TAG)
	CollectionService:AddTag(prompt, SIGHT_TAG)
end

local SCREEN_TEXT = { "TEAM OFFICE", "TEAM · SEASON" }

-- Stage 0: a dented filing cabinet against the trailer's back wall, an old beige monitor on it
-- turned a little off square, a crooked sticky note, a bin with a paper ball, a paper sign.
local function officeTrailer(ctx: Ctx, m: Model)
	local FT = Land.FLOOR_TRAILER
	local bz = TR_Z0 + WALL -- -211.6, the back wall's inner face
	local x = -39
	local beige = Color3.fromRGB(196, 186, 160)
	-- cabinet back 0.1 off the wall: Z -211.5..-209.3
	local cab = box(ctx, m, Vector3.new(3, 3.6, 2.2), x, FT + 1.8, bz + 1.2, { Color = beige, Material = Enum.Material.Metal, Name = "FilingCabinet" })
	local front = bz + 2.3
	for _, y in { 1.2, 2.4 } do
		box(ctx, m, Vector3.new(2.6, 0.12, 0.1), x, FT + y, front + 0.05, { Color = beige:Lerp(Color3.new(0, 0, 0), 0.35), Material = Enum.Material.Metal, CanCollide = false, Name = "DrawerSeam" })
	end
	for _, y in { 0.85, 2.05, 3.25 } do
		box(ctx, m, Vector3.new(0.8, 0.2, 0.2), x, FT + y, front + 0.1, { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "DrawerHandle" })
	end
	local note = Geometry.part(m, Vector3.new(0.6, 0.6, 0.04), ctx.CF(x + 1, FT + 2.95, front + 0.02, 180) * CFrame.Angles(0, 0, math.rad(9)), {
		Color = Color3.fromRGB(250, 228, 90),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		CastShadow = false,
		Name = "StickyNote",
	})
	writeLines(note, { "NEW", "SEASONS", "HERE" }, INKC, MARKER, false, 150)
	-- the monitor sits on the cabinet top, yawed 8 degrees (its back corners stay 0.14 off the wall)
	local mon = ctx.CF(x - 0.2, FT + 3.6 + 1.1, bz + 1.4, 172)
	Geometry.part(m, Vector3.new(2.4, 2.2, 2.2), mon, { Color = beige:Lerp(Color3.new(1, 1, 1), 0.25), Material = Enum.Material.SmoothPlastic, Name = "OldMonitor" })
	local screen = Geometry.part(m, Vector3.new(1.9, 1.5, 0.06), mon * CFrame.new(0, 0.15, -1.13), {
		Color = Color3.fromRGB(16, 40, 24),
		Material = Enum.Material.SmoothPlastic,
		CanCollide = false,
		Name = "Screen",
	})
	writeLines(screen, SCREEN_TEXT, Color3.fromRGB(110, 255, 140), MONO, true, 60)
	-- bin by the cabinet, a screwed-up page on top
	disc(ctx, m, 1.4, 1.2, x - 2.6, FT + 0.7, bz + 1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Bin" })
	Geometry.ball(m, 0.45, ctx.CF(x - 2.5, FT + 1.55, bz + 1.1), { Color = PAPER, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "PaperBall" })
	poster(m, ctx.CF(x, FT + 6.9, bz, 180), 4.6, 1.3, { "TEAM OFFICE" })
	officePrompt(ctx, cab, Vector3.new(x, FT + 3.2, front + 1))
end

-- Stage 1: a steel pedestal with a sloped console against the back room's promenade wall (west of
-- the door), a screen on a wall bracket above it, a sign plate and a rubber mat in front.
local function officeWorkshop(ctx: Ctx, m: Model)
	local FW = Land.FLOOR_WORKSHOP
	local x = -9.5
	local wz = WS_FRONT + WALL -- -221.6, the wall's inner face; the room is toward +Z
	local bz = wz + 0.1 -- pedestal back
	local base = box(ctx, m, Vector3.new(2.4, 3.2, 1.6), x, FW + 1.6, bz + 0.8, { Color = Palette.SteelDark, Material = Enum.Material.DiamondPlate, Name = "KioskBase" })
	-- the console wedge rises toward the wall (yaw 180: its local +Z is plot -Z)
	Geometry.wedge(m, Vector3.new(2.4, 0.9, 1.6), ctx.CF(x, FW + 3.65, bz + 0.8, 180), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "KioskConsole" })
	box(ctx, m, Vector3.new(2.2, 0.5, 0.1), x, FW + 2.6, bz + 1.65, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "KioskStripe" })
	box(ctx, m, Vector3.new(0.8, 0.8, 0.1), x, FW + 5.4, wz + 0.05, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ScreenBracket" })
	box(ctx, m, Vector3.new(2.8, 1.9, 0.3), x, FW + 5.4, wz + 0.25, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "ScreenBezel" })
	local screen = box(ctx, m, Vector3.new(2.5, 1.6, 0.06), x, FW + 5.4, wz + 0.43, { Color = Color3.fromRGB(18, 30, 44), Material = Enum.Material.SmoothPlastic, Name = "Screen" }, 180)
	writeLines(screen, SCREEN_TEXT, Color3.fromRGB(120, 220, 255), MONO, true, 60)
	local sign = box(ctx, m, Vector3.new(4.2, 0.9, 0.2), x, FW + 7.3, wz + 0.1, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "OfficeSign" }, 180)
	label(sign, Enum.NormalId.Front, "TEAM OFFICE", ctx.colors.primary, 40)
	box(ctx, m, Vector3.new(3.2, 0.1, 2), x, FW + 0.05, bz + 2.8, { Color = Palette.Tyre, Material = Enum.Material.Rubber, CanCollide = false, Name = "KioskMat" })
	officePrompt(ctx, base, Vector3.new(x, FW + 3.6, bz + 1.9))
end

-- Stage 2+: a white podium with a team-colour front and an accent strip against the hall's
-- promenade wall west of the entrance, a screen on a bracket above it and a sign plate.
local function officeHall(ctx: Ctx, m: Model)
	local FF = Land.FLOOR_FACTORY
	local x = -12
	local wz = HQ_FRONT + HALL_T -- -227.4, the wall's inner face; the room is toward +Z
	local bz = wz + 0.2 -- podium back
	local podium = box(ctx, m, Vector3.new(3, 3.4, 1.8), x, FF + 1.7, bz + 0.9, { Color = WHITE, Material = Enum.Material.SmoothPlastic, Name = "KioskPodium" })
	box(ctx, m, Vector3.new(2.6, 2.6, 0.1), x, FF + 1.7, bz + 1.85, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "KioskPanel" })
	box(ctx, m, Vector3.new(2.6, 0.15, 0.1), x, FF + 0.25, bz + 1.85, { Color = ctx.colors.accent, Material = Enum.Material.Neon, CanCollide = false, Name = "KioskGlow" })
	Geometry.wedge(m, Vector3.new(3, 0.8, 1.8), ctx.CF(x, FF + 3.8, bz + 0.9, 180), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "KioskConsole" })
	box(ctx, m, Vector3.new(1, 1, 0.2), x, FF + 5.6, wz + 0.1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "ScreenBracket" })
	box(ctx, m, Vector3.new(3.6, 2.2, 0.3), x, FF + 5.6, bz + 0.15, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "ScreenBezel" })
	local screen = box(ctx, m, Vector3.new(3.3, 1.9, 0.06), x, FF + 5.6, bz + 0.33, { Color = Color3.fromRGB(16, 24, 40), Material = Enum.Material.SmoothPlastic, Name = "Screen" }, 180)
	writeLines(screen, SCREEN_TEXT, Color3.fromRGB(140, 210, 255), MONO, true, 60)
	local sign = box(ctx, m, Vector3.new(4.6, 0.8, 0.2), x, FF + 7.6, wz + 0.1, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "OfficeSign" }, 180)
	label(sign, Enum.NormalId.Front, "TEAM OFFICE", ctx.colors.primary, 40)
	box(ctx, m, Vector3.new(3.6, 0.1, 2.2), x, FF + 0.05, bz + 3, { Color = Palette.Tyre, Material = Enum.Material.Rubber, CanCollide = false, Name = "KioskMat" })
	officePrompt(ctx, podium, Vector3.new(x, FF + 3.8, bz + 2.1))
end

local function teamOffice(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage == 0 then
		officeTrailer(ctx, m)
	elseif stage == 1 then
		officeWorkshop(ctx, m)
	else
		officeHall(ctx, m)
	end
end

-- ─────────────────────────────── pit-side kit ───────────────────────────────
-- The pit-side kit stands east of the garage row, off the garage lane in front of the bays
-- (Config/Land.garageLane): the chairs under a parasol at X 75..85, the work lamp at X 96 lighting
-- the bay mouths from the east, the tools and tyres at X 72..83 by the lane's east end.
local function pitWallChairs(ctx: Ctx, m: Model)
	for _, x in { 77.5, 81.5 } do
		local z = -180
		box(ctx, m, Vector3.new(2.2, 0.3, 2.2), x, 1.95, z, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Seat" })
		box(ctx, m, Vector3.new(2.2, 2.2, 0.3), x, 3.2, z - 1.25, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Back" })
		for _, lx in { -0.9, 0.9 } do
			for _, lz in { -0.9, 0.9 } do
				box(ctx, m, Vector3.new(0.2, 1.8, 0.2), x + lx, 0.9, z + lz, { Color = Palette.White, Material = Enum.Material.Plastic, Name = "Leg" })
			end
		end
	end
	box(ctx, m, Vector3.new(0.3, 7, 0.3), 79.5, 3.5, -181.8, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ParasolPole" })
	disc(ctx, m, 0.5, 9, 79.5, 7.1, -181.8, { Color = ctx.colors.primary, Material = Enum.Material.Fabric, Name = "Parasol" })
end

local function workLamp(ctx: Ctx, m: Model)
	local x, z = 96, -178
	local top = Vector3.new(x, 9, z)
	for k = 0, 2 do
		local a = math.rad(k * 120 + 30)
		local foot = Vector3.new(x + math.cos(a) * 1.6, 0, z + math.sin(a) * 1.6)
		local len = (top - foot).Magnitude
		Geometry.part(m, Vector3.new(0.25, len, 0.25), ctx.origin * CFrame.lookAt((foot + top) / 2, top) * CFrame.Angles(math.rad(90), 0, 0), {
			Color = Palette.SteelDark,
			Material = Enum.Material.Metal,
			Name = "TripodLeg",
		})
	end
	-- head faces the track (+Z) and tilts down 20 degrees
	local headCF = ctx.CF(x, 9.7, z, 180) * CFrame.Angles(math.rad(-20), 0, 0)
	Geometry.part(m, Vector3.new(2.4, 1.6, 1), headCF, { Color = Palette.Black, Material = Enum.Material.Metal, Name = "LampHead" })
	local lens = Geometry.part(m, Vector3.new(2, 1.2, 0.2), headCF * CFrame.new(0, 0, -0.55), {
		Color = Color3.fromRGB(255, 244, 214),
		Material = Enum.Material.Neon,
		Name = "Lens",
	})
	local light = Instance.new("SpotLight")
	light.Name = "NightLight"
	light.Range = 60
	light.Angle = 70
	light.Brightness = 2
	light.Color = Color3.fromRGB(255, 236, 200)
	light.Face = Enum.NormalId.Front
	light.Shadows = true
	light.Parent = lens
end

-- Toolbox and tyre stack: under the gazebo at the camp, then on the pit-side strip east of the HQ.
local function toolsAndTyres(ctx: Ctx, m: Model)
	local x, z, y, face = 74, -166.5, 0, 1 -- face: drawers toward +Z (the track), east of the garage row
	if ctx.derived.facilityStage == 0 then
		x, z, y, face = 24.5, -207, 0, 1 -- under the gazebo, drawers to its open side
	end
	box(ctx, m, Vector3.new(4, 3, 2), x, y + 1.5, z, { Color = Color3.fromRGB(190, 30, 30), Material = Enum.Material.Metal, Name = "ToolChest" })
	for i = 0, 2 do
		box(ctx, m, Vector3.new(3.6, 0.15, 0.2), x, y + 0.7 + i * 0.9, z + face * 1.05, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "DrawerLine" })
	end
	-- each tyre 0.8 thick on a 0.9 step, so a dark seam shows between them, with a lighter rim
	-- 0.02 proud of both faces
	for stack = 0, 1 do
		for h = 0, 3 do
			local tx, ty, tz = x + 5 + stack * 2.9, y + 0.4 + h * 0.9, z + face * 0.2
			disc(ctx, m, 0.8, 2.6, tx, ty, tz, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
			disc(ctx, m, 0.84, 1.4, tx, ty, tz, { Color = Color3.fromRGB(120, 122, 128), Material = Enum.Material.Metal, Name = "TyreRim" })
		end
	end
end

-- ─────────────────────────────── emblem ───────────────────────────────
-- Team crest marks in the XY plane of `face`. Each bar stands 0.06 further out than the one
-- before (four depths, then round again), so bars that cross never share a face plane.
local function emblemMarks(m: Instance, face: CFrame, u: number, kind: string, props: Geometry.PartProps)
	local n = 0
	local function bar(w: number, h: number, x: number, y: number, rot: number)
		n += 1
		Geometry.part(m, Vector3.new(w * u, h * u, 0.4), face * CFrame.new(x * u, y * u, -((n - 1) % 4) * 0.06) * CFrame.Angles(0, 0, math.rad(rot)), props)
	end
	if kind == "Chevron" then
		for _, sx in { -1, 1 } do
			bar(4.6, 1.4, sx * 1.7, 1.0, sx * 35)
			bar(4.6, 1.4, sx * 1.7, -1.6, sx * 35)
		end
	elseif kind == "Wings" then
		for _, sx in { -1, 1 } do
			for k = 0, 2 do
				bar(4 - k, 0.9, sx * (2.2 + k * 0.4), 1.4 - k * 1.3, sx * -18)
			end
		end
	elseif kind == "Carets" then
		for _, ox in { -1.6, 1.6 } do
			for _, sy in { -1, 1 } do
				bar(3.4, 1.1, ox, sy * 1.1, sy * 40)
			end
		end
	elseif kind == "Bolt" then
		bar(1.4, 4, 0.6, 1.8, -20)
		bar(3.4, 1.2, 0, 0, 0)
		bar(1.4, 4, -0.6, -1.8, -20)
	elseif kind == "Arch" then
		for k = 0, 6 do
			local a = math.rad(k * 30)
			bar(1.9, 0.9, math.cos(a) * 3, math.sin(a) * 3 - 1.2, k * 30 + 90)
		end
		bar(7.4, 0.9, 0, -1.6, 0)
	else -- Starburst
		for k = 0, 3 do
			bar(7.2, 0.7, 0, 0, k * 45)
		end
	end
end

-- Crest of diameter `s`; disc axis along cf's Z, marks on its -Z face (and its +Z face unless
-- it is mounted on a wall).
local function emblem(m: Instance, cf: CFrame, s: number, team: any, colors: Palette.TeamColors, oneSided: boolean?)
	local axis = CFrame.Angles(0, math.rad(90), 0) -- cylinder X -> cf Z
	Geometry.cylinder(m, 0.6, s, cf * axis, { Color = colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "EmblemDisc" })
	Geometry.cylinder(m, 0.4, s * 1.08, cf * axis, { Color = colors.accent, Material = Enum.Material.Neon, Name = "EmblemRim" })
	local props = { Color = colors.primary, Material = Enum.Material.SmoothPlastic, Name = "EmblemMark" }
	local u = s / 10
	emblemMarks(m, cf * CFrame.new(0, 0, -0.4), u, team.emblem, props)
	if not oneSided then
		emblemMarks(m, cf * CFrame.Angles(0, math.pi, 0) * CFrame.new(0, 0, -0.4), u, team.emblem, props)
	end
end

local function emblemSign(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage <= 1 then
		-- on the workshop front wall, right of the sign (the disc's back face sits on the rib fronts)
		emblem(m, ctx.CF(23, 5.8, WS_FRONT - RIB - 0.3), 7.5, ctx.team, ctx.colors, true)
		return
	end
	-- on the roof, front-left corner, on two legs
	local rw, rd, ry = roof(stage)
	local top = ry + 0.6
	local s = 14
	local x = -rw / 2 + 0.6 + s / 2 + 1
	local z = HQ_ZC - rd / 2 + 0.6 + 1.5
	emblem(m, ctx.CF(x, top + 2 + s / 2, z), s, ctx.team, ctx.colors)
	for _, dx in { -3, 3 } do
		box(ctx, m, Vector3.new(0.6, 3, 0.6), x + dx, top + 1.5, z + 0.65, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "EmblemLeg" })
	end
end

-- ─────────────────────────────── tyre store ───────────────────────────────
-- The Second Garage Bay. Up to the workshop it is the Formula 2's steel lean-to in the garage row
-- (GarageRow builds it); from the factory on, when every car has a pit garage in the hall, the
-- annex becomes a walk-in tyre store against the hall's west end wall (X -96..-70), open to the
-- track side: racks of sets along the back wall, the rims coloured by compound, a fitting machine
-- and a wheel trolley.
local TS = { x0 = -96, x1 = -70, z0 = -198, z1 = HQ_BACK, h = 10.5 }
local COMPOUND = { Color3.fromRGB(210, 40, 40), Color3.fromRGB(240, 200, 40), Color3.fromRGB(236, 236, 236) }
local function tyre(m: Instance, cf: CFrame, rim: Color3)
	Geometry.cylinder(m, 0.9, 2.6, cf, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
	Geometry.cylinder(m, 0.94, 1.4, cf, { Color = rim, Material = Enum.Material.Metal, Name = "TyreRim" })
end
local function secondBay(ctx: Ctx, m: Model)
	if ctx.derived.facilityStage <= 1 then
		return
	end
	local t, F = 0.4, Land.FLOOR_FACTORY
	local shell = { Color = Color3.fromRGB(210, 214, 218), Material = Enum.Material.Metal, Name = "StoreWall" }
	local x0, x1, z0, z1 = TS.x0, TS.x1, TS.z0, TS.z1
	local ix0 = x0 + t -- inner face of the west wall
	local hallPlinth = x1 - 0.4 -- the hall's plinth stands 0.4 out from its end wall
	local cx = (ix0 + hallPlinth) / 2
	-- floor level with the hall's plinth, walls on it, the roof against the hall's end wall
	box(ctx, m, Vector3.new(hallPlinth - x0, F, z1 - z0), (x0 + hallPlinth) / 2, F / 2, (z0 + z1) / 2, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "StoreFloor" })
	box(ctx, m, Vector3.new(t, TS.h - F, z1 - z0), x0 + t / 2, F + (TS.h - F) / 2, (z0 + z1) / 2, shell)
	box(ctx, m, Vector3.new(x1 - ix0, TS.h - F, t), (ix0 + x1) / 2, F + (TS.h - F) / 2, z0 + t / 2, shell)
	box(ctx, m, Vector3.new(x1 - x0 + 0.4, 0.4, z1 - z0 + 0.6), (x0 - 0.4 + x1) / 2, TS.h + 0.2, (z0 + z1) / 2 + 0.3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "StoreRoof" })
	-- the header over the open front
	local lintel = box(ctx, m, Vector3.new(x1 - ix0, 1.6, t), (ix0 + x1) / 2, TS.h - 0.8, z1 - t / 2, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "StoreHeader" })
	label(lintel, Enum.NormalId.Back, "TYRE STORE", ctx.colors.primary, 30)
	-- racks along the back wall: uprights every 6, three shelves, four sets of four per shelf
	local rz = z0 + t + 1.3
	local rack = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "TyreRack" }
	local rx0, rx1 = ix0 + 0.6, hallPlinth - 0.6
	for x = rx0, rx1 + 0.01, (rx1 - rx0) / 4 do
		box(ctx, m, Vector3.new(0.3, 9.2, 2.6), x, F + 4.6, rz, rack)
	end
	for k, y in { 0.3, 3.4, 6.5 } do
		box(ctx, m, Vector3.new(rx1 - rx0 + 0.3, 0.2, 2.6), (rx0 + rx1) / 2, F + y, rz, rack)
		local bayW = (rx1 - rx0) / 4
		for b = 0, 3 do
			local bx = rx0 + bayW * (b + 0.5)
			for n = 0, 3 do
				tyre(m, ctx.CF(bx + (n - 1.5) * 1.05, F + y + 0.1 + 1.3, rz), COMPOUND[k])
			end
		end
	end
	poster(m, ctx.CF(ix0, F + 5, -186, -90), 5, 3, { "COMPOUNDS", "SOFT   MEDIUM   HARD", "LABEL EVERY SET" }, Palette.White)
	-- a tyre-fitting machine by the west wall, a wheel trolley with a set on it
	box(ctx, m, Vector3.new(2.4, 3, 2.4), ix0 + 1.8, F + 1.5, -183, { Color = Color3.fromRGB(40, 90, 160), Material = Enum.Material.Metal, Name = "TyreChanger" })
	Geometry.cylinder(m, 0.3, 2.2, ctx.CF(ix0 + 1.8, F + 3.15, -183) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Turntable" })
	box(ctx, m, Vector3.new(0.3, 2.6, 0.3), ix0 + 1.8, F + 4.6, -184.05, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ChangerArm" })
	local tx, tz = cx + 4, -180
	box(ctx, m, Vector3.new(3, 0.3, 3), tx, F + 0.75, tz, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "Trolley" })
	for _, dx in { -1.2, 1.2 } do
		for _, dz in { -1.2, 1.2 } do
			Geometry.cylinder(m, 0.3, 0.6, ctx.CF(tx + dx, F + 0.3, tz + dz), { Color = Palette.Black, Material = Enum.Material.Rubber, Name = "Castor" })
		end
	end
	for h = 0, 3 do
		disc(ctx, m, 0.8, 2.6, tx, F + 0.9 + 0.4 + h * 0.9, tz, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
		disc(ctx, m, 0.84, 1.4, tx, F + 0.9 + 0.4 + h * 0.9, tz, { Color = COMPOUND[1], Material = Enum.Material.Metal, Name = "TyreRim" })
	end
	for _, z in { -190, -178 } do
		ceilingLight(ctx, m, cx, TS.h, z, 8, 20)
	end
end

-- ─────────────────────────────── lobby ───────────────────────────────
local function lobby(ctx: Ctx, m: Model)
	-- glass reception pavilion on the boulevard side: open doorway at X -5..5 lined up with the
	-- hall entrance, no back wall (the hall's front wall closes it), a desk and a lit trophy cabinet
	local z0, z1 = HQ_FRONT - 10, HQ_FRONT - 0.4 -- -238..-228.4 (the hall glazing's front face)
	local zc = (z0 + z1) / 2
	local LF = Land.FLOOR_FACTORY -- floor top, level with the hall
	local wallH = 10.2 -- floor to roof underside (10.6)
	local wy = LF + wallH / 2
	local glass = {
		Color = Color3.fromRGB(160, 205, 225),
		Material = Enum.Material.Glass,
		Transparency = 0.6,
		Reflectance = 0.15,
		Name = "LobbyGlass",
	}
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LobbyMullion" }
	box(ctx, m, Vector3.new(36, LF, z1 - z0), 0, LF / 2, zc, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "LobbyFloor" })
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(13, wallH, 0.3), sx * 11.5, wy, z0 + 0.15, glass) -- front, x 5..18
		box(ctx, m, Vector3.new(0.3, wallH, z1 - z0 - 0.3), sx * 17.85, wy, (z0 + 0.3 + z1) / 2, glass) -- side
		-- corner posts 0.1 proud of both glass faces, door jambs wrapping the glass ends (both stand on the ground)
		local postH = LF + wallH - 0.1 -- top inside the glow band, 0.1 under the glass tops
		box(ctx, m, Vector3.new(0.6, postH, 0.6), sx * 17.8, postH / 2, z0 + 0.2, steel)
		box(ctx, m, Vector3.new(0.4, postH, 0.5), sx * 5.1, postH / 2, z0 + 0.15, steel)
	end
	-- roof meets the hall wall's front face; the glow band stops 0.1 short of it
	box(ctx, m, Vector3.new(37.2, 0.4, HQ_FRONT - 0.1 - (z0 - 0.6)), 0, 10.5, (HQ_FRONT - 0.1 + z0 - 0.6) / 2, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "LobbyGlow" })
	box(ctx, m, Vector3.new(37, 0.8, HQ_FRONT - (z0 - 0.5)), 0, 11, (HQ_FRONT + z0 - 0.5) / 2, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "LobbyRoof" })
	local sign = box(ctx, m, Vector3.new(20, 2.2, 0.3), 0, 12.5, z0 + 0.6, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "LobbySign" })
	label(sign, Enum.NormalId.Front, "TEAM " .. string.upper(ctx.team.name), ctx.colors.primary)
	-- cabinet right of the doorway: black back panel, three marble shelves, gold cups, a lit top
	local cx, panelZ = 11.5, HQ_FRONT - 1.6
	local shelfZ = panelZ - 1.1
	box(ctx, m, Vector3.new(12, 8.4, 0.6), cx, LF + 4.2, panelZ, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetBack" })
	for shelf = 0, 2 do
		local sy = LF + 1 + shelf * 2.3
		box(ctx, m, Vector3.new(12, 0.2, 1.6), cx, sy, shelfZ, { Color = Palette.White, Material = Enum.Material.Marble, Name = "Shelf" })
		for k = 0, 3 do
			local ux = cx - 4.5 + k * 3
			disc(ctx, m, 0.3, 0.9, ux, sy + 0.25, shelfZ, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupBase" })
			box(ctx, m, Vector3.new(0.25, 0.5, 0.25), ux, sy + 0.65, shelfZ, { Color = GOLD, Material = Enum.Material.Foil, Name = "CupStem" })
			Geometry.ball(m, 1.0, ctx.CF(ux, sy + 1.25, shelfZ), { Color = GOLD, Material = Enum.Material.Foil, Name = "Cup" })
		end
	end
	local topY = LF + 8.3
	box(ctx, m, Vector3.new(12, 0.2, 1.6), cx, topY, shelfZ, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "CabinetTop" })
	local glow = box(ctx, m, Vector3.new(11, 0.2, 0.3), cx, topY - 0.2, shelfZ - 0.5, { Color = Color3.fromRGB(255, 244, 220), Material = Enum.Material.Neon, Name = "CabinetLight" })
	local pl = Instance.new("PointLight")
	pl.Range = 12
	pl.Brightness = 1.5
	pl.Color = Color3.fromRGB(255, 230, 190)
	pl.Parent = glow
	-- ceiling lights under the glow band (owner 2026-12-03: "theres also no lights currently in
	-- the pavalion"): over the desk, the doorway and the cabinet
	for _, lx in { -11, 0, 11.5 } do
		ceilingLight(ctx, m, lx, 10.3, zc, 7, 16)
	end
	-- reception desk left of the doorway
	box(ctx, m, Vector3.new(8, 3, 2), -11, LF + 1.5, zc + 1, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Desk" })
	box(ctx, m, Vector3.new(8.4, 0.3, 2.4), -11, LF + 3.15, zc + 1, { Color = Palette.White, Material = Enum.Material.Marble, Name = "DeskTop" })
end

-- ─────────────────────────────── right-hand annexes ───────────────────────────────
-- A walk-in glass pavilion (X 74..102, Z -221..-199): its door on the track side, the motion rig
-- facing a wrap-around screen at the promenade end, an engineer's desk on the east wall.
local function simRoom(ctx: Ctx, m: Model)
	local x, z = 88, -210
	local W, D, F, top, t = 28, 22, 0.6, 9.4, 0.4
	local x0, x1, z0, z1 = x - W / 2, x + W / 2, z - D / 2, z + D / 2
	local glass = { Color = Color3.fromRGB(120, 150, 170), Material = Enum.Material.Glass, Transparency = 0.55, Reflectance = 0.15, Name = "SimGlass" }
	local frame = { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "SimFrame" }
	box(ctx, m, Vector3.new(W, F, D), x, F / 2, z, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "SimFloor" })
	local wh, wy = top - F, F + (top - F) / 2
	box(ctx, m, Vector3.new(W, wh, t), x, wy, z0 + t / 2, glass)
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, wh, D - 2 * t), x + sx * (W / 2 - t / 2), wy, z, glass)
	end
	-- the track-side wall with a doorway 5 wide at X 93.5..98.5, framed in white
	local d0, d1, dh = 93.5, 98.5, 7.5
	box(ctx, m, Vector3.new(d0 - x0, wh, t), (x0 + d0) / 2, wy, z1 - t / 2, glass)
	box(ctx, m, Vector3.new(x1 - d1, wh, t), (d1 + x1) / 2, wy, z1 - t / 2, glass)
	box(ctx, m, Vector3.new(d1 - d0, top - F - dh, t), (d0 + d1) / 2, F + dh + (top - F - dh) / 2, z1 - t / 2, glass)
	-- the frame lines the doorway (4 clear): jambs against the glass ends, a head under the lintel
	for _, px in { d0 + 0.25, d1 - 0.25 } do
		box(ctx, m, Vector3.new(0.5, dh - 0.5, 0.6), px, F + (dh - 0.5) / 2, z1 - t / 2, frame)
	end
	box(ctx, m, Vector3.new(d1 - d0, 0.5, 0.6), (d0 + d1) / 2, F + dh - 0.25, z1 - t / 2, frame)
	box(ctx, m, Vector3.new(W + 1.2, 0.4, D + 1.2), x, top + 0.2, z, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "SimGlow" })
	box(ctx, m, Vector3.new(W + 1, 0.8, D + 1), x, top + 0.8, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "SimRoof" })
	local sign = box(ctx, m, Vector3.new(16, 2, 0.3), x, top + 2.2, z, { Color = Palette.Black, Material = Enum.Material.SmoothPlastic, Name = "SimSign" })
	bothLabels(sign, "SIMULATOR", ctx.colors.accent)
	-- the wrap-around screen at the promenade end, each panel on a post
	local screen = { Color = Color3.fromRGB(30, 90, 200), Material = Enum.Material.Neon, Name = "Screen" }
	local post = { Color = Palette.Black, Material = Enum.Material.Metal, Name = "ScreenPost" }
	box(ctx, m, Vector3.new(10, 5, 0.3), x, 4.6, z - 8, screen)
	box(ctx, m, Vector3.new(0.6, 1.5, 0.6), x, F + 0.75, z - 8, post)
	for _, sx in { -1, 1 } do
		Geometry.part(m, Vector3.new(7, 5, 0.3), ctx.CF(x + sx * 7.8, 4.6, z - 6.2) * CFrame.Angles(0, math.rad(sx * 40), 0), screen)
		box(ctx, m, Vector3.new(0.6, 1.5, 0.6), x + sx * 7.8, F + 0.75, z - 6.2, post)
	end
	box(ctx, m, Vector3.new(6, 0.6, 8), x, F + 0.3, z - 1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "RigBase" })
	for _, sx in { -1.8, 1.8 } do
		for _, sz in { -2.6, 2.6 } do
			box(ctx, m, Vector3.new(0.5, 1.2, 0.5), x + sx, F + 1.2, z - 1 + sz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "Actuator" })
		end
	end
	box(ctx, m, Vector3.new(3.2, 1.4, 6), x, F + 2.5, z - 1, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Tub" })
	box(ctx, m, Vector3.new(1.4, 0.2, 0.6), x, F + 3.6, z - 3, { Color = Palette.Black, Material = Enum.Material.Rubber, Name = "Wheel" })
	-- the engineer's desk against the east wall, looking across at the rig
	desk(ctx, m, x1 - t - 1.25, F, -212, 90, Palette.White, 2)
	plant(ctx, m, x0 + 2, F, z1 - 2)
	sofa(ctx, m, x0 + 2.3, F, z + 2, -90, 7, Color3.fromRGB(46, 50, 60))
	ceilingLight(ctx, m, x, top, z, 10, 24)
end

local function windTunnel(ctx: Ctx, m: Model)
	local x0, z = 160, -200
	-- the base stops 0.2 inside the fan housing so its end face doesn't share the housing's cap
	box(ctx, m, Vector3.new(73.8, 3, 22), x0 - 0.1, 1.5, z, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "TunnelBase" })
	Geometry.cylinder(m, 58, 15, ctx.CF(x0, 10, z), { Color = Color3.fromRGB(210, 214, 220), Material = Enum.Material.Metal, Name = "Tube" })
	for k = -2, 2 do
		Geometry.cylinder(m, 1.2, 15.8, ctx.CF(x0 + k * 12, 10, z), { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Band" })
	end
	Geometry.cylinder(m, 3, 17, ctx.CF(x0 - 29.5, 10, z), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Intake" })
	Geometry.cylinder(m, 8, 19, ctx.CF(x0 + 33, 10, z), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "FanHousing" })
	Geometry.cylinder(m, 0.3, 17, ctx.CF(x0 + 37.15, 10, z), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "FanFace" })
	-- blades staggered 0.06 apart (0.05 clear of the fan face) so their faces never share a plane
	for k = 0, 5 do
		Geometry.part(m, Vector3.new(0.3, 7.5, 1.6), ctx.CF(x0 + 37.5 + k * 0.06, 10, z) * CFrame.Angles(math.rad(k * 60), 0, 0) * CFrame.new(0, 3.9, 0), {
			Color = Palette.Steel,
			Material = Enum.Material.Metal,
			Name = "FanBlade",
		})
	end
	Geometry.cylinder(m, 0.9, 2.2, ctx.CF(x0 + 37.6, 10, z), { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "FanHub" })
	local sign = box(ctx, m, Vector3.new(26, 3, 0.4), x0 - 12, 19.6, z, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "TunnelSign" })
	bothLabels(sign, "AERO LAB", ctx.colors.primary)
	for _, dx in { -10, 10 } do
		box(ctx, m, Vector3.new(0.5, 2.4, 0.5), x0 - 12 + dx, 17.3, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "SignPost" })
	end
end

-- A walk-in glass hall (X 222..294, Z -225..-185): its doors on the promenade side up two steps,
-- four plinths down the middle with a plaque each, benches facing them, lights on the ceiling.
local function museum(ctx: Ctx, m: Model)
	local x0, z = 258, -205
	local W, D, F, top, t = 72, 40, 1, 12.9, 0.4
	local za, zb = z - D / 2, z + D / 2
	local glass = { Color = Color3.fromRGB(190, 215, 230), Material = Enum.Material.Glass, Transparency = 0.55, Reflectance = 0.2, Name = "MuseumGlass" }
	box(ctx, m, Vector3.new(W, F, D), x0, F / 2, z, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "MuseumFloor" })
	local wh, wy = top - F, F + (top - F) / 2
	box(ctx, m, Vector3.new(W, wh, t), x0, wy, zb - t / 2, glass)
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(t, wh, D - 2 * t), x0 + sx * (W / 2 - t / 2), wy, z, glass)
	end
	-- promenade side: a doorway 8 wide in the middle, 9 high
	local dw, dh = 8, 9
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(W / 2 - dw / 2, wh, t), x0 + sx * (W / 2 + dw / 2) / 2, wy, za + t / 2, glass)
	end
	box(ctx, m, Vector3.new(dw, top - F - dh, t), x0, F + dh + (top - F - dh) / 2, za + t / 2, glass)
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.5, dh - 0.5, 0.6), x0 + sx * (dw / 2 - 0.25), F + (dh - 0.5) / 2, za + t / 2, { Color = GOLD, Material = Enum.Material.Foil, Name = "DoorJamb" })
	end
	box(ctx, m, Vector3.new(dw, 0.5, 0.6), x0, F + dh - 0.25, za + t / 2, { Color = GOLD, Material = Enum.Material.Foil, Name = "DoorHead" })
	-- a step halfway up to the floor outside the door
	box(ctx, m, Vector3.new(dw + 2, F / 2, 2), x0, F / 4, za - 1, { Color = Palette.Concrete, Material = Enum.Material.Marble, Name = "Step" })
	box(ctx, m, Vector3.new(W + 4, 1.2, D + 4), x0, top + 0.4 + 0.6, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "MuseumRoof" })
	box(ctx, m, Vector3.new(W + 4.4, 0.4, D + 4.4), x0, top + 0.2, z, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "MuseumGlow" })
	local roofTop = top + 1.6
	-- raised glass atrium on the roof
	box(ctx, m, Vector3.new(40, 3, 20), x0, roofTop + 1.5, z + 4, {
		Color = Color3.fromRGB(170, 210, 230),
		Material = Enum.Material.Glass,
		Transparency = 0.3,
		Reflectance = 0.3,
		Name = "Atrium",
	})
	box(ctx, m, Vector3.new(41, 0.5, 21), x0, roofTop + 3.25, z + 4, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "AtriumCap" })
	for _, sx in { -1, 1 } do
		for _, sz in { -1, 1 } do
			box(ctx, m, Vector3.new(1, top, 1), x0 + sx * (W / 2 + 0.5), top / 2, z + sz * (D / 2 + 0.5), { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "MuseumPost" })
		end
	end
	local sign = box(ctx, m, Vector3.new(30, 3, 0.4), x0, roofTop + 1.5, za - 1.6, { Color = GOLD, Material = Enum.Material.Foil, Name = "MuseumSign" })
	bothLabels(sign, "HERITAGE", Palette.Black)
	-- the plinths, a plaque on a lectern in front of each, benches along the back wall
	for k = 0, 3 do
		local px = x0 - 24 + k * 16
		local plinth = disc(ctx, m, 0.8, 9, px, F + 0.4, z + 4, { Color = Palette.Black, Material = Enum.Material.Marble, Name = "Plinth" })
		plinth:SetAttribute("CarSpot", k + 1)
		box(ctx, m, Vector3.new(0.4, 3, 0.4), px, F + 1.5, z - 3.5, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Lectern" })
		local plaque = Geometry.part(m, Vector3.new(2.4, 1.6, 0.2), ctx.CF(px, F + 3.4, z - 3.5) * CFrame.Angles(math.rad(30), 0, 0), { Color = GOLD, Material = Enum.Material.Foil, Name = "Plaque" })
		label(plaque, Enum.NormalId.Front, "SEASON " .. (k + 1), Palette.Black, 40)
		box(ctx, m, Vector3.new(8, 1.6, 2), px, F + 0.8, zb - t - 2, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Bench" })
	end
	for _, dx in { -24, 0, 24 } do
		ceilingLight(ctx, m, x0 + dx, top, z, 12, 30)
	end
end

-- ─────────────────────────────── upper-tier dressing ───────────────────────────────
local function ledRibbon(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	if stage < 2 then
		return
	end
	local glow = { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "LED" }
	-- ground floor: four strips round the outside of the hall walls, just under the fascia
	local gy = GROUND_H - 3.6
	for _, sz in { -1, 1 } do
		box(ctx, m, Vector3.new(HQ_W + 1.4, 0.35, 0.7), 0, gy, HQ_ZC + sz * (HQ_DEPTH / 2 + 0.35), glow)
	end
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.7, 0.35, HQ_DEPTH), sx * (HQ_W / 2 + 0.35), gy, HQ_ZC, glow)
	end
	-- each storey: a strip round the slab edge just under the floor above (a ring, not a plate:
	-- the stairwell and the rooms stay open)
	local strip = { Color = ctx.colors.accent, Material = Enum.Material.Neon, CanCollide = false, Name = "LED" }
	for f = 1, storeys(stage) do
		local inset = (f - 1) * SETBACK
		local w, d = HQ_W - 2 * inset + 0.4, HQ_DEPTH - 2 * inset + 0.4
		local y = GROUND_H + f * FLOOR_H - 0.175
		for _, sz in { -1, 1 } do
			box(ctx, m, Vector3.new(w, 0.35, 0.4), 0, y, HQ_ZC + sz * (d / 2 - 0.2), strip)
		end
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(0.4, 0.35, d - 0.8), sx * (w / 2 - 0.2), y, HQ_ZC, strip)
		end
	end
end

local function hospitality(ctx: Ctx, m: Model)
	local _, rd, ry = roof(ctx.derived.facilityStage)
	local top = ry + 0.6
	local back = HQ_ZC + rd / 2 - 0.6
	local zc = back - 5
	box(ctx, m, Vector3.new(84, 0.4, 10), -14, top + 0.2, zc, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Deck" })
	box(ctx, m, Vector3.new(84, 2, 0.3), -14, ry + 3.0, HQ_ZC + rd / 2 - 0.3, {
		Color = Palette.Glass,
		Material = Enum.Material.Glass,
		Transparency = 0.6,
		Name = "Balustrade",
	})
	local deckTop = top + 0.4
	for k = 0, 3 do
		local x = -50 + k * 18
		box(ctx, m, Vector3.new(0.25, 6, 0.25), x, deckTop + 3, zc - 1, { Color = Palette.White, Material = Enum.Material.Metal, Name = "ParasolPole" })
		disc(ctx, m, 0.4, 7, x, deckTop + 6.2, zc - 1, {
			Color = if k % 2 == 0 then ctx.colors.primary else ctx.colors.secondary,
			Material = Enum.Material.Fabric,
			Name = "Parasol",
		})
		for _, dx in { -2, 2 } do
			box(ctx, m, Vector3.new(1.8, 0.6, 4.6), x + dx, deckTop + 0.3, zc + 0.8, { Color = Palette.White, Material = Enum.Material.Fabric, Name = "Lounger" })
		end
	end
	box(ctx, m, Vector3.new(8, 3.4, 2.4), 20, deckTop + 1.7, zc - 2, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "Bar" })
	box(ctx, m, Vector3.new(8.4, 0.3, 2.8), 20, deckTop + 3.55, zc - 2, { Color = Palette.White, Material = Enum.Material.Marble, Name = "BarTop" })
end

-- The rooftop helipad: a deck 37 across on the track side of the roof's east end, standing on
-- legs and radial girders (it overhangs the roof's east and track-side edges, clear over the
-- parapets), its top PAD_RISE over the roof. A white edge line, a yellow touchdown ring and the
-- H; lights round the edge; a glass rail round it except where the steps come up. The steps
-- climb in toward the centre from the open roof on the deck's west side (STEPS_AT degrees round
-- from plot +X toward +Z, so the foot stands west of the deck, clear of the hospitality deck and
-- of the walk from the stair bulkhead's door), onto a landing that runs into the deck. The
-- bulkhead door (X RUN_TOP..CORE.x1, north side) opens onto the open roof: from it the walk runs
-- west between the bulkhead and the deck to the steps, the hospitality deck and the sky lounge
-- (tools/test_facility walks it). Inside the edge lights a circle 34 across (CLEAR_R) is flat and
-- clear of anything that collides, up to 14 over the deck (tools/test_facility checks it). No
-- helicopter is built here: the HelicopterSpot part (invisible, nothing collides with it) marks
-- where one parks, its CFrame at the centre of the deck's top, the H read from the promenade
-- side, with the ClearRadius attribute.
-- (where the Sky Shuttle parks and its buy pad stands: Config/GarageSlots HELIPAD, helipadTop)
local PAD = { x = GarageSlots.HELIPAD.x, z = GarageSlots.HELIPAD.z, r = 18.5 }
local PAD_RISE = GarageSlots.HELIPAD.rise
local CLEAR_R = GarageSlots.HELIPAD.clear
local STEPS_AT = 200 -- the steps' axis, degrees from plot +X toward plot +Z (west-southwest)
local STEPS_W = 8
local STEPS_RUN = 5.4
local function helipad(ctx: Ctx, m: Model)
	local _, _, ry = roof(ctx.derived.facilityStage)
	local top = ry + 0.6
	local padTop = top + PAD_RISE
	local x, z = PAD.x, PAD.z
	local asphalt = Color3.fromRGB(60, 62, 66)
	local steel = { Color = Palette.SteelDark, Material = Enum.Material.Metal }
	-- the steps: u points out from the centre along their axis, v across it
	local phi = math.rad(STEPS_AT)
	local ux, uz = math.cos(phi), math.sin(phi)
	local vx, vz = -uz, ux
	local function at(a: number, b: number): (number, number) -- a out along u, b across along v
		return x + ux * a + vx * b, z + uz * a + vz * b
	end
	local sh = STEPS_W / 2
	local dTop = PAD.r + 0.4 -- the flight's top end, just outside the deck's edge
	local dIn = math.sqrt(PAD.r ^ 2 - sh ^ 2) - 0.4 -- the landing's inner end, 0.4 into the deck at its corners
	local fx, fz = at(dTop + STEPS_RUN, 0)
	local yaw = math.deg(math.atan2(-ux, -uz)) -- the flight's local +Z climbs in along -u
	flight(ctx, m, Vector3.new(fx, top, fz), yaw, STEPS_RUN, STEPS_W, PAD_RISE, { Color = Color3.fromRGB(150, 140, 128), Material = Enum.Material.Metal }, { bothBalustrades = true })
	local lx, lz = at((dTop + dIn) / 2, 0)
	box(ctx, m, Vector3.new(STEPS_W - 0.1, 0.8, dTop - dIn), lx, padTop - 0.45, lz, { Color = asphalt, Material = Enum.Material.Concrete, Name = "PadLanding" }, yaw)
	for _, s in { -1, 1 } do
		local b = s * (sh - 0.2)
		local x0, z0 = at(dTop, b)
		local x1, z1 = at(math.sqrt(PAD.r ^ 2 - b * b) - 0.3, b)
		railing(ctx, m, x0, z0, x1, z1, padTop - 0.05, true)
	end
	-- the gap in the edge rail (and the ring beam under it) where the landing comes in
	local gapHalf = math.asin(sh / PAD.r) + math.rad(4)
	local function inGap(ang: number): boolean
		local d = ang - phi
		d = math.atan2(math.sin(d), math.cos(d))
		return math.abs(d) <= gapHalf
	end
	-- deck, girders, legs
	disc(ctx, m, 0.5, PAD.r * 2, x, padTop - 0.25, z, { Color = asphalt, Material = Enum.Material.Concrete, Name = "Helipad" })
	local under = padTop - 0.5
	local gDepth = 0.7
	for k = 0, 7 do
		local a = math.rad(k * 45)
		if not inGap(a) then
			local c, sn = math.cos(a), math.sin(a)
			local len = PAD.r - 0.8
			Geometry.part(m, Vector3.new(len, gDepth, 0.6), ctx.CF(x + c * len / 2, under - gDepth / 2, z + sn * len / 2, -math.deg(a)), { Color = steel.Color, Material = steel.Material, Name = "PadGirder" })
			box(ctx, m, Vector3.new(1.2, under - gDepth - top, 1.2), x + c * 6, top + (under - gDepth - top) / 2, z + sn * 6, { Color = steel.Color, Material = steel.Material, Name = "PadLeg" })
		end
	end
	box(ctx, m, Vector3.new(1.6, under - gDepth - top, 1.6), x, top + (under - gDepth - top) / 2, z, { Color = steel.Color, Material = steel.Material, Name = "PadLeg" })
	-- ring beam round the edge, in 24 straight pieces
	local seg = 24
	for k = 0, seg - 1 do
		local a = (k + 0.5) * 2 * math.pi / seg
		if not inGap(a) then
			local rr = PAD.r - 0.5
			local chord = 2 * rr * math.sin(math.pi / seg) + 0.25
			Geometry.part(m, Vector3.new(0.4, gDepth, chord), ctx.CF(x + math.cos(a) * rr, under - gDepth / 2, z + math.sin(a) * rr, -math.deg(a)), { Color = steel.Color, Material = steel.Material, Name = "PadEdgeBeam" })
		end
	end
	-- markings: white edge line, yellow touchdown ring, the H (each disc sits on the one under it)
	disc(ctx, m, 0.1, 36, x, padTop + 0.05, z, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "PadEdgeLine" })
	disc(ctx, m, 0.15, 35, x, padTop + 0.075, z, { Color = asphalt, Material = Enum.Material.Concrete, Name = "PadSurface" })
	disc(ctx, m, 0.05, 26, x, padTop + 0.175, z, { Color = Color3.fromRGB(240, 196, 40), Material = Enum.Material.SmoothPlastic, Name = "TouchdownRing" })
	disc(ctx, m, 0.1, 24, x, padTop + 0.2, z, { Color = asphalt, Material = Enum.Material.Concrete, Name = "PadCentre" })
	local hTop = padTop + 0.3
	local mark = { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "H" }
	for _, dx in { -3, 3 } do
		box(ctx, m, Vector3.new(1.6, 0.05, 10), x + dx, hTop - 0.025, z, mark)
	end
	box(ctx, m, Vector3.new(4.4, 0.05, 1.6), x, hTop - 0.025, z, mark)
	-- edge lights on the white line, flush (walked over)
	for k = 0, 15 do
		local a = math.rad(k * 22.5 + 11.25)
		local light = box(ctx, m, Vector3.new(0.5, 0.15, 0.5), x + math.cos(a) * 17.75, padTop + 0.175, z + math.sin(a) * 17.75, {
			Color = Color3.fromRGB(120, 220, 120),
			Material = Enum.Material.Neon,
			CanCollide = false,
			CastShadow = false,
			Name = "PadLight",
		})
		if k % 4 == 0 then
			warmLight(light, 8, 0.6)
		end
	end
	-- glass rail round the edge (posts at every 22.5 degrees), open where the landing comes in
	local railR = PAD.r - 0.3
	local railY = padTop
	for k = 0, 15 do
		local a0, a1 = math.rad(k * 22.5), math.rad((k + 1) * 22.5)
		local am = (a0 + a1) / 2
		if not inGap(am) then
			local chord = 2 * railR * math.sin(math.rad(11.25))
			local cx, cz = x + math.cos(am) * railR * math.cos(math.rad(11.25)), z + math.sin(am) * railR * math.cos(math.rad(11.25))
			Geometry.part(m, Vector3.new(0.2, 0.2, chord + 0.1), ctx.CF(cx, railY + 3.4, cz, -math.deg(am)), { Color = steel.Color, Material = steel.Material, Name = "Rail" })
			Geometry.part(m, Vector3.new(0.1, 2.9, chord - 0.3), ctx.CF(cx, railY + 1.75, cz, -math.deg(am)), { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.55, Name = "RailGlass" })
		end
		if not (inGap(a0 - math.rad(11.25)) and inGap(a0 + math.rad(11.25))) then
			box(ctx, m, Vector3.new(0.3, 3.3, 0.3), x + math.cos(a0) * railR, railY + 1.65, z + math.sin(a0) * railR, { Color = steel.Color, Material = steel.Material, Name = "RailPost" })
		end
	end
	-- where a helicopter parks
	local spot = box(ctx, m, Vector3.new(1, 0.2, 1), x, hTop + 0.1, z, {
		Transparency = 1,
		CanCollide = false,
		CanQuery = false,
		CanTouch = false,
		CastShadow = false,
		Name = "HelicopterSpot",
	})
	spot:SetAttribute("ClearRadius", CLEAR_R)
end

local function reflectingPool(ctx: Ctx, m: Model)
	-- two basins either side of the lobby walkway
	local z0, z1 = -247, -239
	local zc = (z0 + z1) / 2
	local d = z1 - z0
	local rim = { Color = Color3.fromRGB(64, 68, 74), Material = Enum.Material.Slate, Name = "PoolRim" }
	for _, cx in { -44, 44 } do
		local w = 44
		for _, sz in { -1, 1 } do
			box(ctx, m, Vector3.new(w, 0.8, 1), cx, 0.4, zc + sz * (d / 2 - 0.5), rim)
		end
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(1, 0.8, d - 2), cx + sx * (w / 2 - 0.5), 0.4, zc, rim)
		end
		box(ctx, m, Vector3.new(w - 2, 0.6, d - 2), cx, 0.3, zc, {
			Color = Color3.fromRGB(18, 74, 98),
			Material = Enum.Material.Glass,
			Reflectance = 0.25,
			Name = "PoolWater",
		})
		for k = -2, 2 do
			local jet = box(ctx, m, Vector3.new(0.6, 0.4, 0.6), cx + k * 8, 0.7, zc, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "Jet" })
			local att = Instance.new("Attachment")
			att.Position = Vector3.new(0, 0.2, 0)
			att.Parent = jet
			local pe = Instance.new("ParticleEmitter")
			pe.Name = "Fountain"
			pe.Color = ColorSequence.new(Color3.fromRGB(210, 235, 255))
			pe.LightEmission = 0.3
			pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.2), NumberSequenceKeypoint.new(1, 1) })
			pe.Size = NumberSequence.new(0.6, 0.2)
			pe.Lifetime = NumberRange.new(0.7, 0.9)
			pe.Rate = 40
			pe.Speed = NumberRange.new(15, 17)
			pe.SpreadAngle = Vector2.new(6, 6)
			pe.Acceleration = Vector3.new(0, -30, 0)
			pe.EmissionDirection = Enum.NormalId.Top
			pe.Parent = att
		end
	end
end

-- ─────────────────────────────── the garage row ───────────────────────────────
-- What stands in each car's bay (Config/GarageSlots: one fixed bay per car for the life of the
-- plot). The HQ layer builds the building round the bays; this layer builds each bay's own kit:
--   camp      the Rental Kart's bay is the old shipping container, doors folded back; the Shifter
--             Kart's a tarp carport on scaffold poles over a pallet deck; any other car the
--             team already owns gets a carport like it, in its own bay
--   workshop  in each of its four bays a low scissor lift (once the car is bought), a name board,
--             tyres and a tool board; a bay outside the shed (the Second Garage Bay's annex, or a
--             car owned before its building) is a steel lean-to with the same kit
--   factory   every bay a pit garage: a raised scissor lift with the car on it, a gantry light,
--             a name board under the beam and on the header outside, a tool chest, tyres
-- A bay's lift is built only with its car (Services/Garage parks the car on the deck), so there is
-- never an empty lift; before the car is bought its buy pad stands in the bay. The Apex Hypercar
-- (a Robux car) shows in the Robux corner (GarageSlots.HYPER_CORNER): its bay is never staked out,
-- and the factory builds it with no lift (the plot build doesn't know the pass); bought, the car
-- parks on the bay's floor there.
local BAY_Z0, BAY_Z1 = GarageSlots.BAY_Z0, GarageSlots.BAY_Z1
local CAR_Z = GarageSlots.CAR_Z
local VEHICLE_NAME: { [string]: string } = {}
for _, v in Vehicles.List do
	VEHICLE_NAME[v.id] = string.upper(v.name)
end

local function ownsCar(ctx: Ctx, id: string): boolean
	return ctx.owned[Catalog.vehicleItemId(id)] == true
end

-- Scissor lift: base plate on the floor, two pairs of crossed arms, a deck whose top is `top`
-- (where the car's tyres stand), orange side rails outside any car's width, a control post.
local function scissorLift(ctx: Ctx, m: Instance, x: number, floor: number, top: number)
	local L, W = GarageSlots.DECK_L, GarageSlots.DECK_W
	box(ctx, m, Vector3.new(W - 1, 0.25, L - 2), x, floor + 0.125, CAR_Z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LiftBase" })
	box(ctx, m, Vector3.new(W, 0.3, L), x, top - 0.15, CAR_Z, { Color = Palette.Steel, Material = Enum.Material.DiamondPlate, Name = "LiftDeck" })
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.3, 0.65, L), x + sx * (W / 2 + 0.15), top + 0.025, CAR_Z, { Color = Palette.Orange, Material = Enum.Material.Metal, Name = "LiftRail" })
	end
	local h = (top - 0.3) - (floor + 0.25)
	local span = L - 4
	local len = math.sqrt(span * span + h * h)
	local a = math.atan2(h, span)
	for _, sx in { -1, 1 } do
		for k, dir in { 1, -1 } do
			local ax = x + sx * (2.8 + (k - 1) * 0.45)
			Geometry.part(m, Vector3.new(0.35, 0.4, len), ctx.CF(ax, floor + 0.25 + h / 2, CAR_Z) * CFrame.Angles(dir * a, 0, 0), {
				Color = Palette.Orange,
				Material = Enum.Material.Metal,
				CanCollide = false,
				Name = "LiftArm",
			})
		end
		Geometry.cylinder(m, 1.1, 0.5, ctx.CF(x + sx * 3.03, floor + 0.25 + h / 2, CAR_Z), { Color = Palette.SteelDark, Material = Enum.Material.Metal, CanCollide = false, Name = "LiftPin" })
	end
	-- control post by the bay's opening, on the right of the car
	box(ctx, m, Vector3.new(0.5, 3.8, 0.5), x + 5, floor + 1.9, CAR_Z + L / 2 + 1, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LiftControl" })
	box(ctx, m, Vector3.new(0.8, 1, 0.6), x + 5, floor + 3.2, CAR_Z + L / 2 + 1.5, { Color = Color3.fromRGB(240, 200, 40), Material = Enum.Material.SmoothPlastic, Name = "LiftButtons" })
end

-- A name board: `face` toward which it is read (Front = -Z, Back = +Z), both when `both`.
local function nameBoard(ctx: Ctx, m: Instance, text: string, x: number, y: number, z: number, w: number, both: boolean?, colors: { Color3 }?)
	local bg = if colors then colors[1] else ctx.colors.secondary
	local fg = if colors then colors[2] else ctx.colors.primary
	local b = box(ctx, m, Vector3.new(w, 1.3, 0.15), x, y, z, { Color = bg, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "BayName" })
	label(b, Enum.NormalId.Back, text, fg, 30)
	if both then
		label(b, Enum.NormalId.Front, text, fg, 30)
	end
	return b
end

local function tyreStack(ctx: Ctx, m: Instance, x: number, floor: number, z: number, n: number)
	for h = 0, n - 1 do
		disc(ctx, m, 0.8, 2.6, x, floor + 0.4 + h * 0.9, z, { Color = Palette.Tyre, Material = Enum.Material.Rubber, Name = "Tyre" })
		disc(ctx, m, 0.84, 1.4, x, floor + 0.4 + h * 0.9, z, { Color = Color3.fromRGB(120, 122, 128), Material = Enum.Material.Metal, Name = "TyreRim" })
	end
end

-- Tool board on a partition: `fx` is the wall face's X, `side` which way the room is (+1 = +X).
local function toolBoard(ctx: Ctx, m: Instance, fx: number, side: number, floor: number, z: number)
	box(ctx, m, Vector3.new(0.1, 3, 6), fx + side * 0.05, floor + 6, z, { Color = Color3.fromRGB(150, 110, 70), Material = Enum.Material.Wood, CanCollide = false, Name = "ToolBoard" })
	for k = 0, 3 do
		box(ctx, m, Vector3.new(0.15, 1.4, 0.3), fx + side * 0.175, floor + 6, z - 2.1 + k * 1.4, { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "Spanner" })
	end
end

-- The pallet deck a camp car stands on: four pallets touching, one flat top at PALLET_TOP.
local function palletDeck(ctx: Ctx, m: Instance, x: number)
	local top = GarageSlots.PALLET_TOP
	local W, L = GarageSlots.DECK_W, GarageSlots.DECK_L
	for i, dx in { -1, 1 } do
		for j, dz in { -1, 1 } do
			box(ctx, m, Vector3.new(W / 2, top, L / 2), x + dx * W / 4, top / 2, CAR_Z + dz * L / 4, {
				Color = if (i + j) % 2 == 0 then Palette.Wood else Palette.WoodDark,
				Material = Enum.Material.WoodPlanks,
				Name = "Pallet",
			})
		end
	end
end

-- Hand-painted text on a plywood board's Back face (+Z).
local function markerText(board: BasePart, text: string)
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Back
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 30
	gui.LightInfluence = 0.6
	local t = Instance.new("TextLabel")
	t.BackgroundTransparency = 1
	t.Size = UDim2.fromScale(0.92, 0.8)
	t.Position = UDim2.fromScale(0.04, 0.1)
	t.FontFace = MARKER
	t.Text = text
	t.TextScaled = true
	t.TextColor3 = INKC
	t.Parent = gui
	gui.Parent = board
end

-- Stage 0: a tarp carport on four scaffold poles, a pallet deck under a bought car (the car's
-- ghost stands on the ground, its buy pad in the mouth), a hand-painted name board on the back
-- poles, an oil drum and old tyres.
local function carport(ctx: Ctx, m: Model, bay: GarageSlots.Bay, withCar: boolean)
	local x = bay.x
	local pole = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "ScaffoldPole" }
	for _, px in { x - 6, x + 6 } do
		for _, pz in { BAY_Z0 + 1, BAY_Z1 - 1 } do
			local h = if pz < CAR_Z then 7.2 else 8
			box(ctx, m, Vector3.new(0.3, h, 0.3), px, h / 2, pz, pole)
		end
		-- a scaffold bar along each side at shoulder height, out past the pallets
		box(ctx, m, Vector3.new(0.2, 0.2, BAY_Z1 - BAY_Z0 - 2), px, 4.6, (BAY_Z0 + BAY_Z1) / 2, pole)
	end
	-- the tarp, lying on the pole tops: low at the back, high at the opening
	Geometry.part(m, Vector3.new(13, 0.2, 29), ctx.CF(x, 7.7, (BAY_Z0 + BAY_Z1) / 2) * CFrame.Angles(-math.atan2(0.8, 28), 0, 0), {
		Color = if bay.index % 2 == 0 then ctx.colors.primary else Color3.fromRGB(70, 110, 150),
		Material = Enum.Material.Fabric,
		CanCollide = false,
		Name = "Tarp",
	})
	if withCar then
		palletDeck(ctx, m, x)
	end
	-- a plywood board nailed across the back poles
	local board = box(ctx, m, Vector3.new(12, 1.6, 0.2), x, 5.6, BAY_Z0 + 1.25, { Color = Palette.Plywood, Material = Enum.Material.Wood, Name = "PlywoodSign" })
	markerText(board, VEHICLE_NAME[bay.vehicle] or bay.vehicle)
	-- junk round the edges: an oil drum at the back corner, a short stack of old tyres
	Geometry.cylinder(m, 3, 2, ctx.CF(x - 5.2, 1.5, BAY_Z0 + 2.5) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Rust, Material = Enum.Material.CorrodedMetal, Name = "OilDrum" })
	tyreStack(ctx, m, x + 4.2, 0, BAY_Z0 + 1.6, 2)
end

-- Stage 0, the Rental Kart's bay: a shipping container standing end-on to the track, its doors
-- folded back along its sides, the kart on its floor; a shelf and a poster at the back.
local CT = { x0 = 2, x1 = 12, z0 = -199, z1 = -178, h = 8.5, t = 0.3 }
local function containerBay(ctx: Ctx, m: Model)
	local blue = Color3.fromRGB(52, 86, 120)
	local ribC = blue:Lerp(Color3.new(0, 0, 0), 0.18)
	local steel = { Color = blue, Material = Enum.Material.Metal, Name = "Container" }
	local FC = GarageSlots.PALLET_TOP
	local t = CT.t
	local cx, cz = (CT.x0 + CT.x1) / 2, (CT.z0 + CT.z1) / 2
	local w, len = CT.x1 - CT.x0, CT.z1 - CT.z0
	box(ctx, m, Vector3.new(w - 2 * t, FC, len - t), cx, FC / 2, cz - t / 2 + t, { Color = Color3.fromRGB(96, 74, 54), Material = Enum.Material.WoodPlanks, Name = "ContainerFloor" })
	for _, x in { CT.x0 + t / 2, CT.x1 - t / 2 } do
		box(ctx, m, Vector3.new(t, CT.h, len), x, CT.h / 2, cz, steel)
	end
	box(ctx, m, Vector3.new(w - 2 * t, CT.h, t), cx, CT.h / 2, CT.z0 + t / 2, steel)
	box(ctx, m, Vector3.new(w, t, len), cx, CT.h + t / 2, cz, steel)
	box(ctx, m, Vector3.new(w - 2 * t, 1.6, 0.5), cx, CT.h - 0.8, CT.z1 - 0.25, { Color = ribC, Material = Enum.Material.Metal, Name = "Header" })
	-- corrugation ribs on both long sides, the doors folded back flat against them
	for z = CT.z0 + 1, CT.z1 - 1, 2 do
		for _, x in { CT.x0 - 0.125, CT.x1 + 0.125 } do
			box(ctx, m, Vector3.new(0.25, CT.h - 0.4, 0.5), x, CT.h / 2, z, { Color = ribC, Material = Enum.Material.Metal, Name = "Rib" })
		end
	end
	for _, s in { -1, 1 } do
		local x = if s > 0 then CT.x1 + 0.25 + 0.1 else CT.x0 - 0.25 - 0.1
		box(ctx, m, Vector3.new(0.2, CT.h - 0.3, w / 2), x, (CT.h - 0.3) / 2 + 0.15, CT.z1 - w / 4, { Color = blue, Material = Enum.Material.Metal, Name = "ContainerDoor" })
		for _, dz in { -1.3, 1.3 } do
			box(ctx, m, Vector3.new(0.15, CT.h - 1.1, 0.15), x + s * 0.175, (CT.h - 0.3) / 2 + 0.15, CT.z1 - w / 4 + dz, { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "LockBar" })
		end
	end
	-- at the back: a shelf with a toolbox and a jar of bolts, the old poster
	local bz = CT.z0 + t
	box(ctx, m, Vector3.new(w - 2 * t, 0.3, 1.6), cx, FC + 3, bz + 0.8, { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "Shelf" })
	for _, x in { CT.x0 + t + 0.2, CT.x1 - t - 0.2 } do
		box(ctx, m, Vector3.new(0.4, 2.85, 1.6), x, FC + 1.425, bz + 0.8, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "ShelfLeg" })
	end
	box(ctx, m, Vector3.new(2.4, 1, 1.2), cx - 2, FC + 3.65, bz + 0.8, { Color = Color3.fromRGB(190, 30, 30), Material = Enum.Material.Metal, Name = "Toolbox" })
	Geometry.cylinder(m, 0.8, 0.7, ctx.CF(cx + 2, FC + 3.55, bz + 0.8) * CFrame.Angles(0, 0, math.rad(90)), { Color = Palette.Glass, Material = Enum.Material.Glass, Transparency = 0.3, Name = "BoltJar" })
	poster(m, ctx.CF(cx, FC + 5.4, bz, 180), 5, 2.2, { "SPANNERS BACK", "IN THE BOX!" })
	ceilingLight(ctx, m, cx, CT.h, cz, 6, 18)
	-- a plywood board on the header
	local board = box(ctx, m, Vector3.new(6, 1.2, 0.2), cx, CT.h - 0.8, CT.z1 + 0.1, { Color = Palette.Plywood, Material = Enum.Material.Wood, Name = "PlywoodSign" })
	markerText(board, VEHICLE_NAME.RentalKart)
end

-- Stages 0 and 1, a bay the building doesn't cover yet and whose car isn't bought: staked out on
-- the ground so the car can be found from the start. Painted lines round where it will park, a
-- hand-painted name board on two stakes at the back, read from the track. Its ghost stands inside
-- (Services/Garage) and its buy pad in the mouth (Config/GarageSlots PAD_Z). The back line ends on
-- the side lines' inner faces, and its top stands 0.02 above theirs, so nothing z-fights.
local function stakedBay(ctx: Ctx, m: Model, bay: GarageSlots.Bay)
	local x = bay.x
	local z0, z1 = BAY_Z0 + 1, BAY_Z1 - 0.5
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.3, 0.06, z1 - z0), x + sx * 6.2, 0.03, (z0 + z1) / 2, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "BayLine" })
	end
	box(ctx, m, Vector3.new(12.1, 0.08, 0.3), x, 0.04, z0 + 0.15, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "BayLine" })
	-- two stakes a little out of true, a plywood board nailed across them
	for k, sx in { -1, 1 } do
		local lean = if k == 1 then 4 else -3
		Geometry.part(m, Vector3.new(0.3, 3.6, 0.3), ctx.CF(x + sx * 4.2, 1.8, z0 + 1.4) * CFrame.Angles(0, 0, math.rad(lean)), { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Stake" })
	end
	local board = Geometry.part(m, Vector3.new(10, 1.5, 0.2), ctx.CF(x, 2.6, z0 + 1.65) * CFrame.Angles(0, 0, math.rad(1.5)), { Color = Palette.Plywood, Material = Enum.Material.Wood, CanCollide = false, Name = "PlywoodSign" })
	markerText(board, VEHICLE_NAME[bay.vehicle] or bay.vehicle)
end

-- Stage 1, a bay inside the workshop.
local function workshopBay(ctx: Ctx, m: Model, bay: GarageSlots.Bay, withCar: boolean)
	local FW = Land.FLOOR_WORKSHOP
	local x = bay.x
	nameBoard(ctx, m, VEHICLE_NAME[bay.vehicle] or bay.vehicle, x, FW + 9.6, BAY_Z0 + 0.275, 9)
	-- outside, over the opening
	local hdr = box(ctx, m, Vector3.new(11, 1.2, 0.3), x, 9.9, HQ_BACK + 0.15, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "BayHeader" })
	label(hdr, Enum.NormalId.Back, VEHICLE_NAME[bay.vehicle] or bay.vehicle, ctx.colors.primary, 30)
	tyreStack(ctx, m, x + 5.2, FW, BAY_Z0 + 2.2, 3)
	-- the tool board on the bay's west side: a partition (0.4 thick) or the shed's end wall
	local west = if x - 7 <= WS_X0 then WS_X0 + WALL else x - 6.8
	toolBoard(ctx, m, west, 1, FW, -190)
	ceilingLight(ctx, m, x, WS_H - 0.6, -188, 6, 22) -- under the tie beam
	if withCar then
		scissorLift(ctx, m, x, FW, GarageSlots.floorY(1))
	end
end

-- Stage 1, a bay outside the workshop: a steel lean-to with the same kit.
local function leanToBay(ctx: Ctx, m: Model, bay: GarageSlots.Bay, withCar: boolean)
	local FW = Land.FLOOR_WORKSHOP
	local x = bay.x
	local h = 10.5
	local shell = { Color = Color3.fromRGB(196, 200, 204), Material = Enum.Material.Metal, Name = "LeanTo" }
	-- the floor runs to the opening's line (BAY_Z1), so the Formula 2's buy pad in the mouth stands
	-- on it whole (its rim ends on that line)
	box(ctx, m, Vector3.new(13.2, FW, BAY_Z1 - BAY_Z0 - 0.4), x, FW / 2, (BAY_Z0 + 0.4 + BAY_Z1) / 2, { Color = Palette.ConcreteDark, Material = Enum.Material.Concrete, Name = "LeanToFloor" })
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.4, h, BAY_Z1 - BAY_Z0 - 0.4), x + sx * 6.8, h / 2, (BAY_Z0 + 0.4 + BAY_Z1) / 2, shell)
	end
	box(ctx, m, Vector3.new(14, h, 0.4), x, h / 2, BAY_Z0 + 0.2, shell)
	-- the roof is as wide as the walls (a lean-to can stand against the shed's end wall)
	box(ctx, m, Vector3.new(14, 0.4, BAY_Z1 - BAY_Z0 + 0.6), x, h + 0.2, (BAY_Z0 + BAY_Z1) / 2 + 0.3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LeanToRoof" })
	box(ctx, m, Vector3.new(13.2, 1.4, 0.2), x, h - 0.7, BAY_Z1 - 0.1, shell) -- the front lintel
	local hdr = box(ctx, m, Vector3.new(11, 1.2, 0.3), x, h - 0.7, BAY_Z1 + 0.15, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, Name = "BayHeader" })
	label(hdr, Enum.NormalId.Back, VEHICLE_NAME[bay.vehicle] or bay.vehicle, ctx.colors.secondary, 30)
	nameBoard(ctx, m, VEHICLE_NAME[bay.vehicle] or bay.vehicle, x, FW + 7.6, BAY_Z0 + 0.475, 9)
	tyreStack(ctx, m, x + 5, FW, BAY_Z0 + 2.4, 3)
	toolBoard(ctx, m, x - 6.6, 1, FW, -190)
	ceilingLight(ctx, m, x, h, -186, 6, 22)
	if withCar then
		scissorLift(ctx, m, x, FW, GarageSlots.floorY(1))
	end
end

-- Stage 2+: the kit of a pit garage in the factory hall.
local function factoryBay(ctx: Ctx, m: Model, bay: GarageSlots.Bay, withCar: boolean)
	local FF = Land.FLOOR_FACTORY
	local x = bay.x
	local name = VEHICLE_NAME[bay.vehicle] or bay.vehicle
	-- hung under the bay beam (read from the hall and from the bay) on two rods, and on the header
	nameBoard(ctx, m, name, x, CEIL - 1.75, BAY_Z0 - 0.3, 9, true)
	for _, dx in { -3.5, 3.5 } do
		box(ctx, m, Vector3.new(0.15, 0.3, 0.15), x + dx, CEIL - 0.95, BAY_Z0 - 0.3, { Color = Palette.SteelDark, Material = Enum.Material.Metal, CanCollide = false, Name = "Hanger" })
	end
	local hdr = box(ctx, m, Vector3.new(12, 1.2, 0.6), x, 11.4, HQ_BACK + 0.3, { Color = ctx.colors.secondary, Material = Enum.Material.SmoothPlastic, Name = "GarageHeader" })
	label(hdr, Enum.NormalId.Back, name, ctx.colors.primary, 30)
	-- floor lines either side of the bay, the bay's number at the back
	for _, sx in { -1, 1 } do
		-- from in front of the tool chest and the tyres to the opening
		box(ctx, m, Vector3.new(0.3, 0.06, BAY_Z1 - BAY_Z0 - 6.5), x + sx * 6.1, FF + 0.03, (BAY_Z0 + 5 + BAY_Z1 - 1.5) / 2, { Color = ctx.colors.primary, Material = Enum.Material.SmoothPlastic, CanCollide = false, Name = "BayLine" })
	end
	-- the bay's side faces: partitions 0.4 thick, the hall's end walls at the two ends
	local hx = HQ_W / 2
	local west = if x - 7 <= -hx then -hx + HALL_T else x - 6.8
	local east = if x + 7 >= hx then hx - HALL_T else x + 6.8
	-- a tool chest against the west side, drawers to the car, tyres in the east back corner
	box(ctx, m, Vector3.new(1.6, 3.2, 3), west + 0.85, FF + 1.6, BAY_Z0 + 2.6, { Color = Color3.fromRGB(190, 30, 30), Material = Enum.Material.Metal, Name = "ToolChest" })
	for i = 0, 3 do
		box(ctx, m, Vector3.new(0.1, 0.15, 2.6), west + 1.7, FF + 0.6 + i * 0.7, BAY_Z0 + 2.6, { Color = Palette.Steel, Material = Enum.Material.Metal, CanCollide = false, Name = "DrawerLine" })
	end
	tyreStack(ctx, m, east - 1.4, FF, BAY_Z0 + 2.4, 4)
	toolBoard(ctx, m, east, -1, FF, -188)
	ceilingLight(ctx, m, x, CEIL, -184, 6, 24)
	if withCar then
		scissorLift(ctx, m, x, FF, GarageSlots.floorY(2))
	end
end

local function garageRow(ctx: Ctx, m: Model)
	local stage = ctx.derived.facilityStage
	local g = math.clamp(stage, 0, 2)
	local building = GarageSlots.buildingBays(stage)
	for _, bay in GarageSlots.BAYS do
		local id = bay.vehicle
		local owned = ownsCar(ctx, id)
		local withCar = owned
		local annex = g == 1 and id == "F2" and ctx.owned.f_bay2 == true -- (GarageSlots.bayBuilt's rule)
		if not (building[id] or owned or annex) then
			-- the Hypercar has no ghost or pad in its bay: it shows in the Robux corner
			if g <= 1 and id ~= "Hypercar" then
				stakedBay(ctx, m, bay)
			end
			continue
		end
		if g == 0 then
			if id == "RentalKart" then
				containerBay(ctx, m)
			else
				carport(ctx, m, bay, withCar)
			end
		elseif g == 1 then
			if table.find(WS_BAY_X, bay.x) then
				workshopBay(ctx, m, bay, withCar)
			else
				leanToBay(ctx, m, bay, withCar)
			end
		else
			factoryBay(ctx, m, bay, withCar)
		end
	end
end

local function garageRowSig(ctx: Ctx): string
	local ids: { string } = {}
	for _, bay in GarageSlots.BAYS do
		local item = Catalog.vehicleItemId(bay.vehicle)
		if item then
			table.insert(ids, item)
		end
	end
	return "s" .. ctx.derived.facilityStage .. Builder.flags(ctx.owned, ids) .. Builder.flags(ctx.owned, { "f_bay2" }) .. "v3"
end

-- ─────────────────────────────── bike stands ───────────────────────────────
-- One stand per bike (Config/GarageSlots standsFor): a rack by the start line while the track has
-- no pit lane, noses to the paddock, then in front of the HQ's promenade face, noses to the
-- building. Two uprights either side of the front wheel, a ground rail ahead of it and a name plate
-- on posts, read from behind the bike (the track side at the start line, the promenade at the HQ).
local function bikeStands(ctx: Ctx, m: Model)
	local steel = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "BikeStand" }
	local row = GarageSlots.standsFor(ctx.tier)
	local d = if row.yaw == 180 then 1 else -1 -- the way the noses point along Z
	for _, st in row.stands do
		local x, nz = st.x, st.z
		-- a U on the ground: uprights either side of the front wheel, side rails, a rail at the nose
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(0.2, 1.8, 1.4), x + sx * 1.75, 0.9, nz - d * 1.3, steel)
			box(ctx, m, Vector3.new(0.16, 0.2, 2.5), x + sx * 1.75, 0.1, nz - d * 0.75, steel)
		end
		box(ctx, m, Vector3.new(3.7, 0.3, 0.3), x, 0.15, nz + d * 0.35, steel)
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(0.15, 2.5, 0.15), x + sx * 1.4, 1.25, nz + d * 0.55, steel)
		end
		local plate = box(ctx, m, Vector3.new(3.4, 0.8, 0.15), x, 2.9, nz + d * 0.55, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "StandPlate" })
		label(plate, if d > 0 then Enum.NormalId.Front else Enum.NormalId.Back, VEHICLE_NAME[st.vehicle] or st.vehicle, Palette.Black, 40)
	end
	if row.front then
		-- a hand-painted board over the rack on two posts behind the noses, read from the track
		local cx = (row.stands[1].x + row.stands[#row.stands].x) / 2
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(0.3, 4.8, 0.3), cx + sx * 6.2, 2.4, row.nose - 0.95, { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "SignPost" })
		end
		local board = Geometry.part(m, Vector3.new(12, 1.4, 0.2), ctx.CF(cx, 4.2, row.nose - 0.7) * CFrame.Angles(0, 0, math.rad(-1.2)), { Color = Palette.Plywood, Material = Enum.Material.Wood, CanCollide = false, Name = "PlywoodSign" })
		markerText(board, "BIKES")
	end
end

-- ─────────────────────────────── the motorbike's paddock stand ───────────────────────────────
-- The Grand Prix Motorbike's spot in front of the HQ (Config/GarageSlots STANDS_MOTO), at every
-- stage: a front and a rear paddock stand either side of the bike (uprights on feet at its axles
-- with a cradle pin each, all outside its clearance box, so Services/Garage parks it between
-- them), ground rails along both sides, a rail ahead of the nose and a bar behind the tail, and a
-- name plate on posts ahead of the nose, read from the promenade like the bicycles' plates.
local MOTO_FRONT_AXLE = 0.97 -- the motorbike's axles behind its nose (BodyKit: front tyre at the nose)
local MOTO_REAR_AXLE = 5.64
local function motoStand(ctx: Ctx, m: Model)
	local row = GarageSlots.STANDS_MOTO
	local st = row.stands[1]
	local x, nz = st.x, row.nose
	local d = if row.yaw == 180 then 1 else -1 -- the way the nose points along Z
	local back = (row.length or 7.1) - 0.1 -- the rear bar's centre behind the nose
	local steel = { Color = Palette.Steel, Material = Enum.Material.Metal, Name = "PaddockStand" }
	local dark = { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "PaddockStand" }
	for _, axle in { MOTO_FRONT_AXLE, MOTO_REAR_AXLE } do
		local az = nz - d * axle
		for _, sx in { -1, 1 } do
			box(ctx, m, Vector3.new(0.2, 1.1, 0.2), x + sx * 1.35, 0.55, az, steel)
			box(ctx, m, Vector3.new(0.3, 0.12, 1.2), x + sx * 1.35, 0.06, az, dark)
			box(ctx, m, Vector3.new(0.12, 0.12, 0.12), x + sx * 1.19, 1.0, az, dark)
		end
	end
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.14, 0.14, back + 0.35), x + sx * 1.35, 0.07, nz - d * (back - 0.35) / 2, steel)
	end
	box(ctx, m, Vector3.new(3, 0.25, 0.25), x, 0.125, nz + d * 0.35, steel)
	box(ctx, m, Vector3.new(3, 0.25, 0.25), x, 0.125, nz - d * back, steel)
	for _, sx in { -1, 1 } do
		box(ctx, m, Vector3.new(0.15, 3.2, 0.15), x + sx * 1.6, 1.6, nz + d * 0.55, steel)
	end
	-- (the plate's foot clears the bike's screen, so the nose never hides the name)
	local plate = box(ctx, m, Vector3.new(3.8, 0.8, 0.15), x, 3.6, nz + d * 0.55, { Color = Palette.White, Material = Enum.Material.SmoothPlastic, Name = "StandPlate" })
	label(plate, if d > 0 then Enum.NormalId.Front else Enum.NormalId.Back, VEHICLE_NAME[st.vehicle] or st.vehicle, Palette.Black, 40)
	-- a margin either side, so the long name never runs into the plate's edges
	local text = (plate:FindFirstChildOfClass("SurfaceGui") :: SurfaceGui):FindFirstChildOfClass("TextLabel") :: TextLabel
	text.Size = UDim2.fromScale(0.9, 0.8)
	text.Position = UDim2.fromScale(0.05, 0.1)
end

-- ─────────────────────────────── the shoe cart ───────────────────────────────
-- Tiers 0..2: a janky wooden handcart by the start line (Config/Land SHOE_CART), its long side to
-- the track: a plank bed on two odd wheels and a prop leg on a brick, handles out to the west, shoe
-- boxes stacked skew on it, a crooked hand-painted board on two posts behind. The Running Shoes pad
-- stands on the track side of it (Land.SHOE_PAD); once every pair is bought the board reads SOLD
-- OUT. All of it stays inside the cart's rect (X -6.2..0.2, Z -161.5..-159).
local function shoeCart(ctx: Ctx, m: Model)
	local c = Land.SHOE_CART
	local x, z = c.x, c.z
	local plank = { Color = Palette.Wood, Material = Enum.Material.WoodPlanks, Name = "CartPlank" }
	local dark = { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "CartFrame" }
	local bedY, bedW, bedD = 1.7, 4.4, 2.1
	local bx = x + 0.8 -- the bed sits east of centre; the handles take the west end
	-- the bed: three planks 0.7 wide touching side to side, each pushed a little along
	for k, dz in { -0.7, 0, 0.7 } do
		local jx = ({ 0.08, -0.05, 0.12 })[k]
		box(ctx, m, Vector3.new(bedW, 0.2, 0.7), bx + jx, bedY, z + dz, plank)
	end
	-- low side boards on the long sides (on the bed's edges) and the east end
	for _, sz in { -1, 1 } do
		box(ctx, m, Vector3.new(bedW, 0.5, 0.15), bx, bedY + 0.35, z + sz * (bedD / 2 - 0.075), dark)
	end
	box(ctx, m, Vector3.new(0.15, 0.5, bedD - 0.3), bx + bedW / 2 - 0.075, bedY + 0.35, z, dark)
	-- an axle under the bed and two wheels that don't match
	local ax = bx + 0.9
	box(ctx, m, Vector3.new(0.25, 0.25, bedD + 0.3), ax, 0.85, z, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "Axle" })
	for k, sz in { -1, 1 } do
		local dia = if k == 1 then 1.7 else 1.55
		local wz = z + sz * (bedD / 2 + 0.05)
		Geometry.cylinder(m, 0.22, dia, ctx.CF(ax, dia / 2, wz) * CFrame.Angles(0, math.rad(90), 0), { Color = Palette.WoodDark, Material = Enum.Material.Wood, Name = "Wheel" })
		Geometry.cylinder(m, 0.3, 0.5, ctx.CF(ax, dia / 2, wz) * CFrame.Angles(0, math.rad(90), 0), { Color = Palette.Rust, Material = Enum.Material.CorrodedMetal, Name = "Hub" })
	end
	-- a prop leg at the west end of the bed, standing on a brick
	local lx = bx - bedW / 2 + 0.4
	box(ctx, m, Vector3.new(0.25, bedY - 0.1 - 0.35, 0.25), lx, 0.35 + (bedY - 0.45) / 2, z, dark)
	box(ctx, m, Vector3.new(0.8, 0.35, 0.5), lx, 0.175, z, { Color = Color3.fromRGB(150, 70, 50), Material = Enum.Material.Brick, Name = "Brick" })
	-- two handles out to the west, sloping down a little
	for _, sz in { -1, 1 } do
		Geometry.part(m, Vector3.new(1.6, 0.2, 0.2), ctx.CF(bx - bedW / 2 - 0.7, bedY - 0.12, z + sz * 0.75) * CFrame.Angles(0, 0, math.rad(8)), dark)
	end
	-- shoe boxes: lids a shade lighter, stacked a little skew ({ x, layer, z, yaw })
	local boxes = {
		{ -1.35, 0, 0.05, 3 },
		{ -0.05, 0, -0.15, -4 },
		{ 1.2, 0, 0.1, 2 },
		{ -0.7, 1, 0, 6 },
		{ 0.6, 1, -0.05, -2 },
	}
	local tint = {
		Color3.fromRGB(196, 92, 60),
		Color3.fromRGB(70, 110, 150),
		Color3.fromRGB(226, 226, 220),
		Color3.fromRGB(60, 140, 90),
		Color3.fromRGB(210, 170, 60),
	}
	for i, b in boxes do
		local y = bedY + 0.1 + 0.3 + b[2] * 0.68
		local cf = ctx.CF(bx + b[1], y, z + b[3]) * CFrame.Angles(0, math.rad(b[4]), 0)
		Geometry.part(m, Vector3.new(1.2, 0.6, 0.7), cf, { Color = tint[i], Material = Enum.Material.Cardboard, Name = "ShoeBox" })
		Geometry.part(m, Vector3.new(1.26, 0.06, 0.76), cf * CFrame.new(0, 0.33, 0), { Color = tint[i]:Lerp(Palette.White, 0.35), Material = Enum.Material.Cardboard, CanCollide = false, Name = "ShoeBoxLid" })
	end
	-- the board: two posts behind the bed (paddock side), a plywood sign nailed on crooked
	local soldOut = ctx.owned.shoes1 == true and ctx.owned.shoes2 == true and ctx.owned.shoes3 == true
	for k, sx in { -1, 1 } do
		local h = 4.4 + k * 0.1
		box(ctx, m, Vector3.new(0.2, h, 0.2), bx + sx * 2, h / 2, z - bedD / 2 - 0.1, dark)
	end
	local board = Geometry.part(m, Vector3.new(4.6, 1.3, 0.15), ctx.CF(bx - 0.1, 3.7, z - bedD / 2 + 0.075) * CFrame.Angles(0, 0, math.rad(2.5)), { Color = Palette.Plywood, Material = Enum.Material.Wood, CanCollide = false, Name = "PlywoodSign" })
	markerText(board, if soldOut then "SOLD OUT" else "RUNNING SHOES")
end

-- ─────────────────────────────── the Aero-Formula's plinth ───────────────────────────────
local function aeroPlinth(ctx: Ctx, m: Model)
	local a = GarageSlots.AERO
	-- a step 0.4 high, the turntable on it with its top at a.y, a glow ring round its edge
	disc(ctx, m, 0.4, a.d + 1, a.x, 0.2, a.z, { Color = Palette.Concrete, Material = Enum.Material.Slate, Name = "PlinthStep" })
	disc(ctx, m, a.y - 0.4, a.d, a.x, (a.y + 0.4) / 2, a.z, { Color = Color3.fromRGB(34, 36, 40), Material = Enum.Material.Granite, Name = "AeroPlinth" })
	disc(ctx, m, 0.3, a.d + 0.4, a.x, (a.y + 0.4) / 2, a.z, { Color = ctx.colors.accent, Material = Enum.Material.Neon, Name = "PlinthGlow" })
	-- two lamp posts behind it, toward the HQ, lighting the car
	for _, sx in { -1, 1 } do
		local px, pz = a.x + sx * 9, a.z + a.d / 2 + 2.2
		box(ctx, m, Vector3.new(0.4, 7, 0.4), px, 3.5, pz, { Color = Palette.SteelDark, Material = Enum.Material.Metal, Name = "LampPost" })
		local head = Geometry.part(m, Vector3.new(1.4, 0.8, 1), ctx.CF(px, 7.2, pz, 0) * CFrame.Angles(math.rad(-35), 0, 0), { Color = Palette.Black, Material = Enum.Material.Metal, Name = "LampHead" })
		local lens = Geometry.part(m, Vector3.new(1.1, 0.6, 0.1), head.CFrame * CFrame.new(0, 0, -0.55), { Color = Color3.fromRGB(255, 244, 214), Material = Enum.Material.Neon, CanCollide = false, Name = "Lens" })
		local light = Instance.new("SpotLight")
		light.Name = "NightLight"
		light.Range = 24
		light.Angle = 60
		light.Brightness = 1.6
		light.Face = Enum.NormalId.Front
		light.Parent = lens
	end
end

-- ─────────────────────────────── registration ───────────────────────────────
local function stageSig(ctx: Ctx): string
	return "s" .. ctx.derived.facilityStage
end

-- `version` bumps the signature of a layer whose build changed (default "v1").
local function addon(id: string, name: string, build: (Ctx, Model) -> (), stageDependent: boolean?, version: string?): Builder.Layer
	return {
		name = name,
		signature = function(ctx: Ctx)
			if not ctx.owned[id] then
				return nil
			end
			return if stageDependent then stageSig(ctx) else (version or "v1")
		end,
		build = build,
	}
end

-- A layer every plot has, rebuilt only when the stage changes.
local function always(name: string, build: (Ctx, Model) -> ()): Builder.Layer
	return { name = name, signature = stageSig, build = build }
end

Builder.register({
	{
		name = "HQ",
		signature = function(ctx)
			return stageSig(ctx) .. Builder.flags(ctx.owned, { "f_glass", "f_lobby" })
		end,
		build = hq,
	},
	always("TeamOffice", teamOffice),
	{ name = "GarageRow", signature = garageRowSig, build = garageRow },
	{
		name = "BikeStands",
		signature = function(ctx)
			-- the row (and so the rack's place) a track tier uses: the Club Circuit's stands 2 back
			local row = GarageSlots.standsFor(ctx.tier)
			return if not row.front then "hq" elseif row == GarageSlots.STANDS_CLUB then "club" else "front"
		end,
		build = bikeStands,
	},
	{
		name = "ShoeCart",
		signature = function(ctx)
			if ctx.tier > Land.SHOE_MAX_TIER then
				return nil
			end
			return "v1" .. Builder.flags(ctx.owned, { "shoes1", "shoes2", "shoes3" })
		end,
		build = shoeCart,
	},
	always("MotoStand", motoStand),
	always("AeroPlinth", aeroPlinth),
	addon("f_chair", "PitChairs", pitWallChairs, false, "v2"),
	addon("f_lamp", "WorkLamp", workLamp, false, "v2"),
	addon("f_tools", "Tools", toolsAndTyres, true),
	addon("f_emblem", "Emblem", emblemSign, true),
	addon("f_bay2", "SecondBay", secondBay, true),
	addon("f_lobby", "Lobby", lobby),
	addon("f_sim", "SimRoom", simRoom),
	addon("f_windtunnel", "WindTunnel", windTunnel),
	addon("f_ribbon", "LEDRibbon", ledRibbon, true),
	addon("f_hospitality", "Hospitality", hospitality, true),
	addon("f_helipad", "Helipad", helipad, true),
	addon("f_museum", "Museum", museum),
	addon("f_lake", "Pool", reflectingPool),
})

return {}
