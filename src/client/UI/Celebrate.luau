--!strict
-- Short moments for Net.event("Celebrate") (kind, id):
--   Purchase (Catalog / Shop id), Trophy (Rewards id), Season (season number), Record (track id),
--   Daily (streak day), FirstLap (the cash the first ever plot lap paid), RaceWin, Podium (race
--   moments read RaceResult).
--
-- The big moments (Season, RaceWin, Podium) are a banner sweep: a bright blue band opens
-- across the upper third, an accent sweep runs through it, eyebrow + title + subtitle slide in,
-- with confetti from a pool of Frames, Sfx, and a light camera shake for Season and RaceWin.
--
-- The everyday moments (Purchase, Trophy, Daily, Record, FirstLap) stay out of the way: a slim outlined strip
-- at the top centre (eyebrow + title, no subtitle; merged moments show "+2 MORE" in the eyebrow),
-- as wide as its text and at most 40% of the screen, kept clear of the side menu, the next-race
-- chip and the toast column, and under whatever RaceHud / PitHud show at the top centre. It is
-- drawn at the HUD's whole-number scale (Kit.hudScale), lasts at most 2.4 s, and its few confetti
-- pieces pop off its top edge and fade just under it. A new lap record (plot track or Grand Prix
-- circuit) is one of them: a small purple toast under the lap panel, no confetti, a quiet chime
-- (owner, 2026-11-22: the full-screen record band was "way too obvious"). The first lap a player
-- ever completes is one too: "FIRST LAP!" with the cash it paid, in the cash green, and the First
-- Lap trophy that comes with it (RewardService sends it alone a few seconds later) is not shown
-- again on its own strip.
--
-- Every moment lasts at most 3 s, they play one at a time from a short queue (rapid purchases /
-- trophies merge into one moment), and nothing here ever takes input.
--
-- While driving or while a race is on, a big moment's band narrows to a column clear of the
-- timing tower on the left and (touch screens) the drive pedals on the right, confetti stays in
-- that column and fades out before the drive HUD (bottom right), and there is no screen flash. A race
-- entrant gets no new moment during the grid, the lights and the first seconds after lights out.
--
-- Text is crisp: FredokaOne titles with the Kit's solid stroke (it fades with the text), whole
-- text sizes picked per moment instead of TextScaled (the title steps down until it fits), and
-- the band laid out in whole screen pixels with even sizes (no UIScale on the text).
--
--   Celebrate.init()
--   Celebrate.play(kind, id?, count?)   local trigger (same path as the remote; count: how many
--   moments it stands for, as Services/RewardService sends a burst of trophies as one)
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local TextService = game:GetService("TextService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Rewards = require(Shared.Config.Rewards)
local Shop = require(Shared.Config.Shop)
local Races = require(Shared.Config.Races)
local Teams = require(Shared.Config.Teams)
local Tracks = require(Shared.Config.Tracks)
local Vehicles = require(Shared.Config.Vehicles)
local Circuit = require(Shared.Config.Circuit)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local Kit = require(script.Parent.Kit)
local Sfx = require(script.Parent.Sfx)
local State = require(script.Parent.Parent.State)

local Celebrate = {}

local player = Players.LocalPlayer
local C = Kit.Colors
local rng = Random.new()

------------------------------------------------------------------------------------------------
-- Tuning

local POOL = 140 -- confetti pieces, built once
local MAX_QUEUE = 6
local MAX_COUNT = 99 -- most moments one message stands for (the server's trophy bursts)
local STALE = 14 -- seconds before a queued low-priority moment is skipped
local BETWEEN = 0.18
local RESULT_WAIT = 0.6 -- how long a race moment waits for RaceResult to arrive
local MAX_DURATION = 3
local MAX_HOLD = 12 * 60 -- an entrant's moments wait out the whole race (MAX_DURATION + grace)

local BAND_H = 132 -- design px
local RULE_H = 6 -- accent rules along the band's top and bottom edges
-- Racing trim on the big band (2026-12-02): a pair of raked speed slashes at each end, the
-- moment's colour and white, outlined. px from the band's end to each slash's left edge (its
-- middle), and their widths; they show only while the title's margin keeps clear of them.
local SLASHES: { { from: number, width: number, tint: boolean } } = {
	{ from = 4, width = 12, tint = true },
	{ from = 20, width = 6, tint = false },
}
local SLASH_MARGIN = 40 -- the smallest title margin (px) that clears the slashes
local BAND_Y = 0.3 -- band centre, fraction of screen height
local EXIT_TIME = 0.42

-- The everyday moments play as a strip at the top edge instead of the band (design px, times
-- Kit.hudScale).
local STRIP: { [string]: boolean } = { Purchase = true, Trophy = true, Daily = true, Record = true, FirstLap = true }
local FIRST_LAP_TROPHY = "lap1" -- Config/Rewards: earned by the first lap, so FirstLap stands in for it
local FIRST_LAP_COVER = 30 -- seconds after a FirstLap moment that the lone First Lap trophy is dropped
local STRIP_H = 64
local STRIP_RULE = 4
local STRIP_RADIUS = 12
local STRIP_OUTLINE = 3
local STRIP_TOP = 64 -- level with RaceHud's top stack and chip, under the Roblox top bar
local STRIP_GAP = 8 -- clear of the HUD beside and above it
local STRIP_MAX_FRAC = 0.4 -- of the screen width
local STRIP_MIN_W = 220
local STRIP_PAD = 20 -- text inset from the strip's ends
local STRIP_EYEBROW = 18 -- the smallest size that gets the Kit's solid stroke
local STRIP_TITLE = 28
local STRIP_TITLE_MIN = 18
local STRIP_MAX_DURATION = 2.4
local STRIP_CONFETTI = 0.45 -- share of the moment's confetti
local STRIP_KICK = 0.5 -- launch speed, so the pieces stay near the strip
local STRIP_FALL = 44 -- px under the strip over which the pieces fade out
local SIDE_REACH = 184 -- TopBar's side menu right edge, when it cannot be measured
local CORNER_REACH = 248 -- the Notify column (12 + 236) in from the right, when it cannot be measured
-- the top-centre HUD the strip sits under: { ScreenGui, holder whose visible children count }
local TOP_CENTRE: { { string } } = { { "RaceHud", "TopStack" }, { "PitHud", "Column" } }

local GRAVITY = 980 -- px/s^2 at scale 1
local DRAG = 1.8
local TERMINAL = 230
local FLUTTER = 70
local FADE_TIME = 0.45
local CLIP_FADE = 28 -- px over which a piece fades once it leaves the band's column (narrow mode)

local SHAKE_BIND = "CelebrateShake"
local SHAKE_TIME = 0.75

local RACING: { [string]: boolean } = { Grid = true, Lights = true, Racing = true, Finishing = true }

local PRIORITY: { [string]: number } = {
	Season = 3,
	RaceWin = 3,
	Trophy = 2,
	Podium = 2,
	Record = 2,
	Daily = 1,
	Purchase = 1,
	FirstLap = 2,
}

local BRONZE = Color3.fromRGB(214, 140, 72)
local SILVER = Color3.fromRGB(206, 212, 222)
local GOLD_LIGHT = Color3.fromRGB(255, 232, 150)
local GOLD_DEEP = Color3.fromRGB(255, 166, 36)
local WHITE = Color3.new(1, 1, 1)
local PURPLE_DEEP = Color3.fromRGB(116, 72, 255)

local TIER_COLOR: { [string]: Color3 } = { Bronze = BRONZE, Silver = SILVER, Gold = C.Gold }
local ORDINAL = { "First", "Second", "Third" }

local BAND_OPEN = TweenInfo.new(0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local RULE_OPEN = TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.05)
local SWEEP = TweenInfo.new(0.62, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut, 0, false, 0.06)
local EYEBROW_IN = TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.12)
local TITLE_IN = TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, 0.16)
local SUB_IN = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, 0.3)
local TEXT_OUT = TweenInfo.new(0.22, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
local BAND_CLOSE = TweenInfo.new(0.3, Enum.EasingStyle.Quad, Enum.EasingDirection.In, 0, false, 0.1)
local FLASH_OUT = TweenInfo.new(0.6, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

------------------------------------------------------------------------------------------------
-- Types

type Moment = {
	kind: string,
	id: string,
	count: number,
	priority: number,
	queuedAt: number,
}

type Cue = { name: string, volume: number, pitch: number, fade: boolean }

type Look = {
	eyebrow: string,
	title: string,
	subtitle: string,
	color: Color3,
	palette: { Color3 },
	confetti: number,
	duration: number,
	shake: number,
	flash: boolean,
	encore: boolean, -- a second confetti burst
	sounds: { Cue },
}

type Ui = {
	gui: ScreenGui,
	root: Frame,
	flash: Frame,
	layer: Frame,
	band: Frame,
	corner: UICorner, -- rounded and outlined only as a strip
	edge: UIStroke,
	sweep: Frame,
	sweepGradient: UIGradient,
	ruleTop: Frame,
	ruleBottom: Frame,
	slashes: { Frame }, -- racing trim: raked speed slashes at the band's ends (big moments only)
	slashTint: { Frame }, -- the ones in the moment's colour (the rest are white)
	content: Frame,
	eyebrow: TextLabel,
	title: TextLabel,
	subtitle: TextLabel,
}

-- One moment's geometry in whole screen px (root px): the band or the strip, and its text.
type Layout = {
	left: number, -- band edges, also the confetti's column
	right: number,
	width: number, -- even, so the centre-anchored band lands on pixels
	height: number,
	x: number, -- band centre
	y: number,
	rule: number, -- accent rule height
	ruleInset: number, -- the rules stop this far from each end (clear of the strip's corners)
	radius: number,
	outline: number, -- 0: none
	margin: number, -- title / subtitle inset from the band's ends
	eyebrowX: number,
	eyebrowY: number,
	eyebrowH: number,
	eyebrowSize: number,
	titleY: number,
	titleH: number,
	titleMax: number,
	titleMin: number,
	subY: number,
	subH: number,
	subSize: number,
	eyebrowIn: number, -- how far the eyebrow and the title slide in, and the title out
	titleIn: number,
	titleOut: number,
	sweepW: number,
	sweepInset: number, -- the sweep stays this far from the top and bottom (the strip's corners)
}

local ui: Ui? = nil
local queue: { Moment } = {}
local running = false
local started = false
local lastResult: { pos: number, event: string?, at: number }? = nil
local firstLapAt = -math.huge -- os.clock() of the last FirstLap moment queued

------------------------------------------------------------------------------------------------
-- Build

local function noInput(obj: GuiObject)
	obj.Active = false
	pcall(function()
		(obj :: any).Interactable = false
	end)
end

local function build(): Ui
	local gui = Instance.new("ScreenGui")
	gui.Name = "Celebrate"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ScreenInsets = Enum.ScreenInsets.None
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.DisplayOrder = 14

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.BackgroundTransparency = 1
	root.Size = UDim2.fromScale(1, 1)
	root.Parent = gui
	noInput(root)

	local flash = Instance.new("Frame")
	flash.Name = "Flash"
	flash.BackgroundColor3 = WHITE
	flash.BackgroundTransparency = 1
	flash.BorderSizePixel = 0
	flash.Size = UDim2.fromScale(1, 1)
	flash.ZIndex = 1
	flash.Parent = root

	local layer = Instance.new("Frame")
	layer.Name = "Confetti"
	layer.BackgroundTransparency = 1
	layer.Size = UDim2.fromScale(1, 1)
	layer.ZIndex = 2
	layer.Parent = root

	local band = Instance.new("Frame")
	band.Name = "Band"
	band.AnchorPoint = Vector2.new(0.5, 0.5)
	band.Position = UDim2.fromScale(0.5, BAND_Y)
	band.Size = UDim2.fromOffset(0, 0)
	band.BackgroundColor3 = WHITE -- the gradient below carries the colour
	band.BorderSizePixel = 0
	band.ClipsDescendants = true
	band.Visible = false
	band.ZIndex = 5
	band.Parent = root
	Kit.gradient(band, C.PanelLight, C.PanelDark, 90)
	local corner = Kit.corner(band, 0)
	local edge = Kit.stroke(band, C.Outline, STRIP_OUTLINE)
	edge.Enabled = false

	local sweep = Instance.new("Frame")
	sweep.Name = "Sweep"
	sweep.BackgroundColor3 = C.Gold
	sweep.BorderSizePixel = 0
	sweep.Size = UDim2.new(0, 260, 1, 0)
	sweep.ZIndex = 6
	sweep.Parent = band
	local sweepGradient = Instance.new("UIGradient")
	sweepGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.55, 0.55),
		NumberSequenceKeypoint.new(0.8, 0.25),
		NumberSequenceKeypoint.new(1, 1),
	})
	sweepGradient.Parent = sweep

	local function rule(name: string, anchorY: number): Frame
		local f = Instance.new("Frame")
		f.Name = name
		f.AnchorPoint = Vector2.new(0.5, anchorY)
		f.Position = UDim2.fromScale(0.5, anchorY)
		f.Size = UDim2.fromOffset(0, RULE_H)
		f.BackgroundColor3 = C.Gold
		f.BorderSizePixel = 0
		f.ZIndex = 8
		f.Parent = band
		return f
	end
	local ruleTop = rule("RuleTop", 0)
	local ruleBottom = rule("RuleBottom", 1)

	-- the speed slashes: the band is their clip (unrotated, ClipsDescendants); tall enough for
	-- any band height, so their ends never show. The right pair mirrors the left.
	local slashes: { Frame } = {}
	local slashTint: { Frame } = {}
	for _, right in { false, true } do
		for i, spec in SLASHES do
			local f = Kit.slash(band, 0, spec.width, if spec.tint then C.Gold else WHITE, {
				Height = 220,
				Stroke = 2,
				ZIndex = 6,
				Name = (if right then "SlashRight" else "SlashLeft") .. i,
			})
			local lean = f.Position.X.Offset -- the box's offset for a left edge at x = 0
			local x = if right then -(spec.from + spec.width) else spec.from
			f.Position = UDim2.new(if right then 1 else 0, lean + x, 0.5, f.Position.Y.Offset)
			f.Visible = false
			table.insert(slashes, f)
			if spec.tint then
				table.insert(slashTint, f)
			end
		end
	end

	-- laid out in screen px per moment (show): whole text sizes, no UIScale
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.AnchorPoint = Vector2.new(0.5, 0.5)
	content.Position = UDim2.fromScale(0.5, 0.5)
	content.Size = UDim2.fromOffset(1200, BAND_H)
	content.ZIndex = 7
	content.Parent = band

	local eyebrow = Kit.text({
		Name = "Eyebrow",
		Font = Kit.Fonts.Title,
		TextSize = 22,
		Color = C.Gold,
		XAlign = Enum.TextXAlignment.Center,
		Outline = true,
		Position = UDim2.fromOffset(0, 12),
		Size = UDim2.new(1, 0, 0, 26),
		ZIndex = 8,
		Parent = content,
	})
	eyebrow.TextTruncate = Enum.TextTruncate.AtEnd
	local title = Kit.text({
		Name = "Title",
		Font = Kit.Fonts.Title,
		TextSize = 58,
		Color = WHITE,
		XAlign = Enum.TextXAlignment.Center,
		Outline = true,
		Position = UDim2.fromOffset(40, 36),
		Size = UDim2.new(1, -80, 0, 62),
		ZIndex = 8,
		Parent = content,
	})
	title.TextTruncate = Enum.TextTruncate.AtEnd
	local subtitle = Kit.text({
		Name = "Subtitle",
		Font = Kit.Fonts.Body,
		TextSize = 20,
		Color = WHITE,
		XAlign = Enum.TextXAlignment.Center,
		Outline = true,
		Position = UDim2.fromOffset(40, 98),
		Size = UDim2.new(1, -80, 0, 24),
		ZIndex = 8,
		Parent = content,
	})
	subtitle.TextTruncate = Enum.TextTruncate.AtEnd

	for _, d in root:GetDescendants() do
		if d:IsA("GuiObject") then
			d.Active = false
		end
	end

	gui.Parent = player:WaitForChild("PlayerGui")
	return {
		gui = gui,
		root = root,
		flash = flash,
		layer = layer,
		band = band,
		corner = corner,
		edge = edge,
		sweep = sweep,
		sweepGradient = sweepGradient,
		ruleTop = ruleTop,
		ruleBottom = ruleBottom,
		slashes = slashes,
		slashTint = slashTint,
		content = content,
		eyebrow = eyebrow,
		title = title,
		subtitle = subtitle,
	}
end

------------------------------------------------------------------------------------------------
-- Confetti (pooled Frames, simulated in parallel arrays: no per-frame allocation)

local pieces: { Frame } = table.create(POOL)
local alive: { boolean } = table.create(POOL, false)
local px: { number } = table.create(POOL, 0)
local py: { number } = table.create(POOL, 0)
local vx: { number } = table.create(POOL, 0)
local vy: { number } = table.create(POOL, 0)
local rot: { number } = table.create(POOL, 0)
local spin: { number } = table.create(POOL, 0)
local age: { number } = table.create(POOL, 0)
local life: { number } = table.create(POOL, 1)
local pw: { number } = table.create(POOL, 8)
local ph: { number } = table.create(POOL, 12)
local phase: { number } = table.create(POOL, 0)
local flip: { number } = table.create(POOL, 1)
local activeCount = 0
local confettiConn: RBXScriptConnection? = nil
local gravity = GRAVITY
local fadeStartY = math.huge
local fadeEndY = math.huge
local clipL = -math.huge -- narrow mode: pieces fade outside [clipL, clipR] (the band's column)
local clipR = math.huge
local floorY = 2000

local function buildPieces(layer: Frame)
	for i = 1, POOL do
		local f = Instance.new("Frame")
		f.Name = "Piece"
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.BorderSizePixel = 0
		f.Size = UDim2.fromOffset(8, 12)
		f.Visible = false
		f.Active = false
		f.ZIndex = 2
		if i % 5 == 0 then
			Kit.corner(f, 6) -- a few round flakes among the strips
		end
		f.Parent = layer
		pieces[i] = f
	end
end

local function kill(i: number)
	alive[i] = false
	pieces[i].Visible = false
	activeCount -= 1
end

local function stepConfetti(dt: number)
	local d = math.min(dt, 1 / 20)
	local dragK = math.max(0, 1 - DRAG * d)
	for i = 1, POOL do
		if alive[i] then
			local a = age[i] + d
			age[i] = a
			if a >= life[i] then
				kill(i)
			else
				local v = vy[i] + gravity * d
				if v > TERMINAL then
					v = TERMINAL + (v - TERMINAL) * 0.85
				end
				vy[i] = v
				local u = vx[i] * dragK
				vx[i] = u
				local ph0 = phase[i] + flip[i] * d
				phase[i] = ph0
				local x = px[i] + (u + math.sin(ph0) * FLUTTER) * d
				local y = py[i] + v * d
				px[i] = x
				py[i] = y
				local r = rot[i] + spin[i] * d
				rot[i] = r
				if y > floorY then
					kill(i)
				else
					local f = pieces[i]
					f.Position = UDim2.fromOffset(x, y)
					f.Rotation = r
					f.Size = UDim2.fromOffset(pw[i] * (0.2 + 0.8 * math.abs(math.cos(ph0))), ph[i])
					local left = life[i] - a
					local t = if left < FADE_TIME then 1 - left / FADE_TIME else 0
					if y > fadeStartY then
						t = math.max(t, math.clamp((y - fadeStartY) / (fadeEndY - fadeStartY), 0, 1))
					end
					if x < clipL then
						t = math.max(t, math.min(1, (clipL - x) / CLIP_FADE))
					elseif x > clipR then
						t = math.max(t, math.min(1, (x - clipR) / CLIP_FADE))
					end
					f.BackgroundTransparency = t
				end
			end
		end
	end
	if activeCount <= 0 then
		activeCount = 0
		local conn = confettiConn
		confettiConn = nil
		if conn then
			conn:Disconnect()
		end
	end
end

-- Burst `n` pieces from a horizontal strip centred at (cx, cy), `spread` px wide; `kick` scales
-- the launch speed (1 for the band).
local function burst(n: number, palette: { Color3 }, cx: number, cy: number, spread: number, sf: number, kick: number)
	local made = 0
	for i = 1, POOL do
		if made >= n then
			break
		end
		if not alive[i] then
			made += 1
			alive[i] = true
			activeCount += 1
			local side = rng:NextNumber(-1, 1)
			px[i] = cx + side * spread * 0.5
			py[i] = cy + rng:NextNumber(-12, 12) * sf
			-- pieces fan outwards from the middle of the band and up
			vx[i] = (side * 260 + rng:NextNumber(-160, 160)) * sf * kick
			vy[i] = -rng:NextNumber(300, 720) * sf * kick
			rot[i] = rng:NextNumber(0, 360)
			spin[i] = rng:NextNumber(-420, 420)
			age[i] = 0
			life[i] = rng:NextNumber(1.5, 2.3)
			pw[i] = rng:NextNumber(7, 12) * sf
			ph[i] = rng:NextNumber(10, 17) * sf
			phase[i] = rng:NextNumber(0, math.pi * 2)
			flip[i] = rng:NextNumber(5, 11)
			local f = pieces[i]
			f.BackgroundColor3 = palette[rng:NextInteger(1, #palette)]
			f.BackgroundTransparency = 0
			f.Position = UDim2.fromOffset(px[i], py[i])
			f.Visible = true
		end
	end
	if made > 0 and not confettiConn then
		confettiConn = RunService.PreRender:Connect(stepConfetti)
	end
end

------------------------------------------------------------------------------------------------
-- Camera shake: a decaying translation + slight roll applied after every camera script
-- (DriveCamera binds at Camera + 1). The previous frame's offset is removed first when nothing
-- rewrote the camera, so the shake can never accumulate.

local shakeAmp = 0
local shakeT = 0
local shakeBound = false
local lastSet: CFrame? = nil
local lastOffset = CFrame.identity

local function stopShake()
	if shakeBound then
		shakeBound = false
		RunService:UnbindFromRenderStep(SHAKE_BIND)
	end
	local cam = workspace.CurrentCamera
	if cam and lastSet and cam.CFrame == lastSet then
		cam.CFrame = lastSet * lastOffset:Inverse()
	end
	lastSet = nil
	lastOffset = CFrame.identity
end

local function shakeStep(dt: number)
	local cam = workspace.CurrentCamera
	if not cam then
		return
	end
	shakeT += dt
	local k = 1 - shakeT / SHAKE_TIME
	if k <= 0 then
		stopShake()
		return
	end
	local base = cam.CFrame
	if lastSet and base == lastSet then
		base = base * lastOffset:Inverse()
	end
	local a = shakeAmp * k * k
	local t = shakeT * 16
	local off = CFrame.new(math.noise(t, 0.31) * a, math.noise(0.73, t) * a, 0)
		* CFrame.Angles(0, 0, math.noise(t * 0.8, 4.1) * a * 0.04)
	local new = base * off
	cam.CFrame = new
	lastSet = new
	lastOffset = off
end

local function startShake(amplitude: number)
	shakeAmp = amplitude
	shakeT = 0
	if not shakeBound then
		shakeBound = true
		RunService:BindToRenderStep(SHAKE_BIND, Enum.RenderPriority.Camera.Value + 5, shakeStep)
	end
end

------------------------------------------------------------------------------------------------
-- Context

local function driving(): boolean
	local char = player.Character
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	local model = seat and seat:FindFirstAncestorWhichIsA("Model")
	return model ~= nil and model:GetAttribute("IsVehicle") == true
end

local function constrained(): boolean
	local st = workspace:GetAttribute("RaceState")
	return (type(st) == "string" and RACING[st] == true) or driving()
end

local towerRef: GuiObject? = nil

-- Right edge (absolute px) of RaceHud's timing tower when it is on screen.
local function towerRight(): number?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local t = towerRef
	if not (t and t:IsDescendantOf(pg)) then
		t = nil
		local u = ui
		for _, child in pg:GetChildren() do
			if child:IsA("ScreenGui") and not (u and child == u.gui) then
				local found = child:FindFirstChild("TimingTower", true)
				if found and found:IsA("GuiObject") then
					t = found
					break
				end
			end
		end
		towerRef = t
	end
	if t and t.Visible then
		return t.AbsolutePosition.X + t.AbsoluteSize.X
	end
	return nil
end

local pedalRef: GuiObject? = nil

-- Left edge (absolute px) of DriveInput's on-screen pedal block (DriveTouch > Root > Right)
-- while the touch drive controls are on screen.
local function pedalsLeft(): number?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local r = pedalRef
	if not (r and r:IsDescendantOf(pg)) then
		r = nil
		local touchGui = pg:FindFirstChild("DriveTouch")
		local touchRoot = touchGui and touchGui:FindFirstChild("Root")
		local found = touchRoot and touchRoot:FindFirstChild("Right")
		if found and found:IsA("GuiObject") then
			r = found
		end
		pedalRef = r
	end
	if not r or not r.Visible then
		return nil
	end
	local layer = r:FindFirstAncestorWhichIsA("LayerCollector")
	if not layer or not layer.Enabled then
		return nil
	end
	return r.AbsolutePosition.X
end

-- A named child of one of the HUD's ScreenGuis while it is on screen. found is false when the gui
-- or the child does not exist (the caller then falls back to the design numbers).
local function hudChild(pg: Instance, guiName: string, childName: string): (GuiObject?, boolean)
	local gui = pg:FindFirstChild(guiName)
	if not (gui and gui:IsA("ScreenGui")) then
		return nil, false
	end
	local child = gui:FindFirstChild(childName)
	if not (child and child:IsA("GuiObject")) then
		return nil, false
	end
	if not gui.Enabled or not child.Visible then
		return nil, true
	end
	return child, true
end

-- How far the HUD reaches in across the top of the screen, in px from each edge: TopBar's side
-- menu on the left; the Notify column and RaceHud's next-race chip on the right.
local function edgeReach(originX: number, w: number): (number, number)
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return SIDE_REACH, CORNER_REACH
	end
	local left = SIDE_REACH
	local side, hasSide = hudChild(pg, "TopBar", "Side")
	if hasSide then
		-- hidden, or slid off the left edge while driving: nothing to keep clear
		left = if side then math.max(0, side.AbsolutePosition.X + side.AbsoluteSize.X - originX) else 0
	end
	local right = CORNER_REACH
	local stack, hasStack = hudChild(pg, "Notify", "Stack")
	if hasStack then
		right = if stack then math.max(0, originX + w - stack.AbsolutePosition.X) else 0
	end
	local holder = hudChild(pg, "RaceHud", "ChipHolder")
	local chip = holder and holder:FindFirstChild("NextRace")
	if holder and chip and chip:IsA("GuiObject") and chip.Visible then
		right = math.max(right, originX + w - holder.AbsolutePosition.X)
	end
	return left, right
end

-- Bottom edge (root px) of whatever RaceHud and PitHud show at the top centre (lap panel, start
-- lights, registration banner, tyre gauge), or nil when nothing is up there.
local function topCentreBottom(originY: number): number?
	local pg = player:FindFirstChildOfClass("PlayerGui")
	if not pg then
		return nil
	end
	local bottom: number? = nil
	for _, path in TOP_CENTRE do
		local holder = hudChild(pg, path[1], path[2])
		if holder then
			for _, child in holder:GetChildren() do
				if child:IsA("GuiObject") and child.Visible then
					local b = child.AbsolutePosition.Y + child.AbsoluteSize.Y - originY
					bottom = if bottom then math.max(bottom, b) else b
				end
			end
		end
	end
	return bottom
end

local function entered(): boolean
	local id = workspace:GetAttribute("RaceId")
	local mine = player:GetAttribute("RaceEntered")
	return id ~= nil and mine ~= nil and mine == id
end

-- Seconds a new moment should wait so an entrant's race stays clear: nothing pops over the
-- screen from the grid to the flag (trophies and purchases queue up and play on the results);
-- 0 = play now.
local function startHold(): number
	if not entered() then
		return 0
	end
	local st = workspace:GetAttribute("RaceState")
	if st == "Grid" or st == "Lights" or st == "Racing" or st == "Finishing" then
		return 0.5
	end
	return 0
end

local function luminance(c: Color3): number
	return 0.2126 * c.R + 0.7152 * c.G + 0.0722 * c.B
end

-- Readable on the carbon band.
local function readable(c: Color3): Color3
	if luminance(c) < 0.35 then
		return c:Lerp(WHITE, 0.45)
	end
	return c
end

local function teamColors(): (Color3, Color3)
	local id = player:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	if team then
		return Color3.fromHex(team.primary), Color3.fromHex(team.secondary)
	end
	return Kit.accent, WHITE
end

local function eventName(id: string): string
	local r = lastResult
	if r and r.event and os.clock() - r.at < 30 then
		return r.event
	end
	local e = Races.EventByKey[id]
	if not e then
		local attr = workspace:GetAttribute("RaceEvent")
		e = if type(attr) == "string" then Races.EventByKey[attr] else nil
	end
	return if e then e.name else "Grand Prix"
end

local function trackName(id: string): (string, boolean)
	if id == Circuit.Track.id then
		return Circuit.Track.name, true
	end
	local t = Tracks.ById[id]
	return if t then t.name else "Your Circuit", false
end

local function isBigItem(id: string): boolean
	local it = Catalog.ById[id]
	if not it then
		return Shop.PassByKey[id] ~= nil
	end
	local e = it.effects
	return e.vehicle ~= nil or e.trackTier ~= nil or e.facilityStage ~= nil or e.aiDrivers ~= nil
end

local function trophyRank(id: string): number
	local t = Rewards.TrophyById[id]
	if not t then
		return 0
	end
	return if t.tier == "Gold" then 3 elseif t.tier == "Silver" then 2 else 1
end

local function plural(n: number, one: string, many: string): string
	return ("%d %s"):format(n, if n == 1 then one else many)
end

------------------------------------------------------------------------------------------------
-- What each moment says

local function snd(name: string, volume: number, pitch: number?, fade: boolean?): Cue
	return { name = name, volume = volume, pitch = pitch or 1, fade = fade == true }
end

local function describe(m: Moment): Look
	local primary, secondary = teamColors()
	local teamPalette = { primary, secondary, WHITE, C.Gold }
	local goldPalette = { C.Gold, GOLD_LIGHT, WHITE, GOLD_DEEP }
	local look: Look = {
		eyebrow = "",
		title = "",
		subtitle = "",
		color = readable(primary),
		palette = teamPalette,
		confetti = 24,
		duration = 2,
		shake = 0,
		flash = false,
		encore = false,
		sounds = {},
	}
	local kind, id = m.kind, m.id

	if kind == "Purchase" then
		local it = Catalog.ById[id]
		local pass = Shop.PassByKey[id]
		local product = Shop.ProductByKey[id]
		local big = isBigItem(id)
		if it then
			local e = it.effects
			local v = if e.vehicle then Vehicles.ById[e.vehicle] else nil
			local class = if v then v.class else nil
			look.eyebrow = if class == "Bicycle" then "NEW BIKE IN THE GARAGE"
				elseif class == "Kart" then "NEW KART IN THE GARAGE"
				elseif class == "Motorbike" then "NEW MOTORBIKE IN THE GARAGE"
				elseif class == "Helicopter" then "NEW HELICOPTER ON THE ROOF"
				elseif e.vehicle then "NEW CAR IN THE GARAGE"
				elseif e.trackTier then "NEW CIRCUIT LAYOUT"
				elseif e.aiDrivers then "DRIVER SIGNED"
				elseif e.facilityStage then "HQ EXPANDED"
				elseif e.land then "LAND EXPANDED"
				elseif it.branch == "Track" then "TRACK UPGRADE"
				elseif it.branch == "Facility" then "FACILITY UPGRADE"
				else "TEAM UPGRADE"
			look.title = string.upper(it.name)
			look.subtitle = it.desc
		elseif pass then
			look.eyebrow = "PASS UNLOCKED"
			look.title = string.upper(pass.name)
			look.subtitle = pass.desc
			look.color = C.Robux
			look.palette = { C.Robux, WHITE, C.Gold, Color3.fromRGB(120, 255, 190) }
		elseif product then
			look.eyebrow = "PURCHASE COMPLETE"
			look.title = string.upper(product.name)
			look.subtitle = product.desc
			look.color = C.Robux
			look.palette = { C.Robux, WHITE, C.Gold }
		else
			look.eyebrow = "PURCHASE COMPLETE"
			look.title = "NEW UPGRADE"
			look.subtitle = "It's being built on your plot now."
		end
		if m.count > 1 then
			look.subtitle = ("Plus %s on the way."):format(plural(m.count - 1, "more upgrade", "more upgrades"))
		end
		look.confetti = if big then 46 else 22
		look.duration = if big then 2.6 else 1.9
		table.insert(look.sounds, snd("CashRegister", 0.9))
		if big then
			table.insert(look.sounds, snd("Pickup", 0.7, 1.1))
		end
	elseif kind == "Trophy" then
		local t = Rewards.TrophyById[id]
		local tier = if t then t.tier else "Gold"
		local color = TIER_COLOR[tier] or C.Gold
		look.eyebrow = string.upper(tier) .. " TROPHY UNLOCKED"
		look.title = if t then string.upper(t.name) else "TROPHY UNLOCKED"
		look.subtitle = if t then t.desc else "A new trophy for the cabinet."
		if m.count > 1 then
			look.subtitle = ("Plus %s for the cabinet."):format(plural(m.count - 1, "more trophy", "more trophies"))
		end
		look.color = color
		look.palette = { color, color:Lerp(WHITE, 0.5), WHITE, C.Gold }
		look.confetti = if tier == "Gold" then 60 else 40
		look.duration = 2.6
		table.insert(look.sounds, snd("Pickup", 1, 1))
		if tier == "Gold" then
			table.insert(look.sounds, snd("Crowd", 0.8, 1, true))
		end
	elseif kind == "Season" then
		local r = State.get("rebirths")
		local n = tonumber(id) or (if type(r) == "number" then r + 1 else 1)
		n = math.max(1, math.floor(n))
		local mult = 1 + (n - 1) * Catalog.REBIRTH_MULT_STEP
		look.eyebrow = "A NEW SEASON BEGINS"
		look.title = ("SEASON %d"):format(n)
		look.subtitle = ("Lap cash is now %s. Time to build it all again."):format(Format.multiplier(mult))
		local trim = Rewards.TrimBySeason[n]
		if trim then
			look.subtitle = ("Lap cash is now %s, and the %s trim is on every car."):format(Format.multiplier(mult), trim.name)
		end
		look.color = C.Gold
		look.palette = goldPalette
		look.confetti = 90
		look.encore = true
		look.duration = MAX_DURATION
		look.shake = 0.55
		look.flash = true
		table.insert(look.sounds, snd("Fireworks", 1))
		table.insert(look.sounds, snd("Crowd", 1, 1, true))
	elseif kind == "Record" then
		local name, circuit = trackName(id)
		look.eyebrow = "NEW LAP RECORD"
		look.title = string.upper(name)
		look.subtitle = if circuit then "A new all-time lap record on the Grand Prix circuit." else "Your fastest lap ever on this layout."
		look.color = readable(C.Purple)
		look.palette = { C.Purple, PURPLE_DEEP, WHITE, Color3.fromRGB(214, 170, 255) }
		look.confetti = 0 -- a small toast: nothing over the view
		look.duration = 2.4
		table.insert(look.sounds, snd("Pickup", 0.55, 1.2))
	elseif kind == "Daily" then
		local n = math.max(1, math.floor(tonumber(id) or 1))
		local reward = Rewards.Daily[((n - 1) % #Rewards.Daily) + 1]
		look.eyebrow = "DAILY REWARD"
		look.title = ("DAY %d"):format(n)
		if reward and reward.boostMinutes then
			look.subtitle = ("Bonus day: %d minutes of 2X cash on top."):format(reward.boostMinutes)
		elseif n == 1 then
			look.subtitle = "Your streak starts today. Come back tomorrow for more."
		else
			look.subtitle = ("%d days in a row. Come back tomorrow to keep it going."):format(n)
		end
		look.color = C.Cash
		look.palette = { C.Cash, C.Gold, WHITE, Color3.fromRGB(40, 180, 90) }
		look.confetti = 32
		look.duration = 2.4
		table.insert(look.sounds, snd("CashRegister", 1))
	elseif kind == "FirstLap" then
		local cash = tonumber(id)
		look.eyebrow = if cash and cash > 0 then ("PAID %s"):format(Format.cash(cash)) else "YOUR FIRST LAP"
		look.title = "FIRST LAP!"
		look.subtitle = "Your First Lap trophy is in the cabinet. Keep lapping to earn more."
		look.color = C.Cash
		look.palette = { C.Cash, C.Gold, WHITE, Color3.fromRGB(40, 180, 90) }
		look.confetti = 40
		look.duration = 2.4
		table.insert(look.sounds, snd("CashRegister", 1))
		table.insert(look.sounds, snd("Pickup", 0.7, 1.1))
	elseif kind == "RaceWin" then
		look.eyebrow = "RACE WINNER"
		look.title = "VICTORY"
		look.subtitle = ("You won the %s."):format(eventName(id))
		look.color = C.Gold
		look.palette = { C.Gold, GOLD_LIGHT, WHITE, primary }
		look.confetti = 100
		look.encore = true
		look.duration = MAX_DURATION
		look.shake = 0.6
		look.flash = true
		table.insert(look.sounds, snd("Fireworks", 1))
		table.insert(look.sounds, snd("Crowd", 1, 1, true))
	elseif kind == "Podium" then
		local r = lastResult
		local pos: number? = nil
		if r and os.clock() - r.at < 30 and r.pos >= 2 and r.pos <= 3 then
			pos = r.pos
		else
			local n = tonumber(id)
			if n and n >= 2 and n <= 3 then
				pos = math.floor(n)
			end
		end
		local ev = eventName(id)
		look.eyebrow = "PODIUM FINISH"
		if pos then
			look.title = Format.ordinal(pos) .. " PLACE"
			look.subtitle = ("%s place in the %s."):format(ORDINAL[pos], ev)
		else
			look.title = "ON THE PODIUM"
			look.subtitle = ("A top-three finish in the %s."):format(ev)
		end
		local color = if pos == 3 then BRONZE else SILVER
		look.color = color
		look.palette = { color, WHITE, C.Gold, primary }
		look.confetti = 56
		look.duration = 2.8
		table.insert(look.sounds, snd("Pickup", 1, 1.05))
		table.insert(look.sounds, snd("Crowd", 0.8, 1, true))
	end
	look.duration = math.min(look.duration, MAX_DURATION)
	return look
end

------------------------------------------------------------------------------------------------
-- Playback

local token = 0

local function viewportScale(w: number, h: number): number
	return math.clamp(math.min(w / 1400, h / 820), 0.55, 1.15)
end

local function textWidth(text: string, size: number): number
	return TextService:GetTextSize(text, size, Enum.Font.FredokaOne, Vector2.new(4096, 4096)).X
end

-- The largest whole FredokaOne size from maxSize down to minSize at which `text` fits `width`.
local function fitSize(text: string, maxSize: number, minSize: number, width: number): number
	local size = maxSize
	while size > minSize and textWidth(text, size) > width do
		size -= 1
	end
	return size
end

local function whole(v: number): number
	return math.floor(v + 0.5)
end

-- A big moment: the band across the upper third, full width, or while narrow a column between
-- the timing tower (left) and, on touch screens, the drive pedals (right).
local function bandLayout(u: Ui, w: number, h: number, narrow: boolean): Layout
	local s = viewportScale(w, h)
	local bandL, bandR = 0, w
	if narrow then
		local rootX = u.root.AbsolutePosition.X
		local margin = w * 0.2
		local tr = towerRight()
		if tr then
			margin = math.max(margin, tr - rootX + 16)
		end
		bandL, bandR = margin, w - margin
		local pl = pedalsLeft()
		if pl then
			bandR = math.min(bandR, pl - rootX - 16)
		end
		if bandR - bandL < w * 0.3 then
			local c = (bandL + bandR) / 2
			bandL, bandR = c - w * 0.15, c + w * 0.15
		end
	end
	-- whole screen pixels and even sizes: the centre-anchored band and its text land on pixels
	bandL, bandR = math.floor(bandL), math.floor(bandR)
	local bandW = bandR - bandL
	bandW -= bandW % 2
	local bandH = whole(BAND_H * s)
	bandH += bandH % 2
	local margin = whole(40 * s)
	local textW = bandW - 2 * margin
	return {
		left = bandL,
		right = bandR,
		width = bandW,
		height = bandH,
		x = bandL + bandW // 2,
		y = math.floor(h * BAND_Y),
		rule = RULE_H,
		ruleInset = 0,
		radius = 0,
		outline = 0,
		margin = margin,
		eyebrowX = 0,
		eyebrowY = whole(12 * s),
		eyebrowH = whole(26 * s),
		eyebrowSize = math.max(14, whole(22 * s)),
		titleY = whole(36 * s),
		titleH = whole(62 * s),
		titleMax = math.max(18, whole(58 * s)),
		titleMin = math.max(18, whole(28 * s)),
		subY = whole(98 * s),
		subH = whole(24 * s),
		subSize = math.max(14, whole((if textW >= 520 * s then 20 else 17) * s)),
		eyebrowIn = whole(30 * s),
		titleIn = whole(70 * s),
		titleOut = whole(40 * s),
		sweepW = math.floor(260 * s),
		sweepInset = 0,
	}
end

-- An everyday moment: a strip at the top centre, as wide as its eyebrow and title need (at most
-- STRIP_MAX_FRAC of the screen, and clear of the HUD reaching in from both edges), under the
-- top-centre HUD when that is up.
local function stripLayout(u: Ui, eyebrow: string, titleFit: string, viewport: Vector2): Layout
	local w = viewport.X
	local k = Kit.hudScale(viewport)
	local origin = u.root.AbsolutePosition
	local leftReach, rightReach = edgeReach(origin.X, w)
	local side = math.max(leftReach, rightReach) + STRIP_GAP * k
	local minW = STRIP_MIN_W * k
	local maxW = math.min(math.max(minW, math.min(w * STRIP_MAX_FRAC, w - 2 * side)), w - 16)
	local pad = STRIP_PAD * k
	local eyebrowSize = STRIP_EYEBROW * k
	local titleMax = STRIP_TITLE * k
	local need = math.max(textWidth(eyebrow, eyebrowSize), textWidth(titleFit, titleMax)) + 2 * pad + 4
	local width = math.max(2, math.floor(math.min(math.max(need, minW), maxW)))
	width -= width % 2
	local height = STRIP_H * k
	local top = STRIP_TOP
	local below = topCentreBottom(origin.Y)
	if below then
		top = math.max(top, below + STRIP_GAP * k)
	end
	top = math.floor(top)
	local x = math.floor(w / 2)
	local radius = STRIP_RADIUS * k
	return {
		left = x - width // 2,
		right = x + width // 2,
		width = width,
		height = height,
		x = x,
		y = top + height // 2,
		rule = STRIP_RULE * k,
		ruleInset = radius,
		radius = radius,
		outline = STRIP_OUTLINE * k,
		margin = pad,
		eyebrowX = pad,
		eyebrowY = 6 * k,
		eyebrowH = 20 * k,
		eyebrowSize = eyebrowSize,
		titleY = 26 * k,
		titleH = 30 * k,
		titleMax = titleMax,
		titleMin = STRIP_TITLE_MIN * k,
		subY = 0,
		subH = 0,
		subSize = 14,
		eyebrowIn = 16 * k,
		titleIn = 32 * k,
		titleOut = 20 * k,
		sweepW = 160 * k,
		sweepInset = radius,
	}
end

local function show(m: Moment)
	local u = ui
	if not u then
		return
	end
	local look = describe(m)
	token += 1
	local myToken = token

	local size = u.root.AbsoluteSize
	local cam = workspace.CurrentCamera
	if (size.X < 10 or size.Y < 10) and cam then
		size = cam.ViewportSize
	end
	local w, h = size.X, size.Y
	if w < 10 or h < 10 then
		return
	end
	local narrow = constrained()
	local strip = STRIP[m.kind] == true
	local eyebrowText = look.eyebrow
	if strip and m.count > 1 then
		-- a strip has no subtitle to say how many moments merged into this one
		eyebrowText ..= ("  +%d MORE"):format(m.count - 1)
	end
	local fitText = look.title
	local L = if strip then stripLayout(u, eyebrowText, fitText, size) else bandLayout(u, w, h, narrow)
	if strip then
		look.duration = math.min(look.duration, STRIP_MAX_DURATION)
	end
	local bandW, bandH, margin = L.width, L.height, L.margin

	-- paint: text sizes and positions in screen px (whole sizes, never under the Kit's 14)
	u.corner.CornerRadius = UDim.new(0, L.radius)
	u.edge.Enabled = L.outline > 0
	u.edge.Thickness = math.max(1, L.outline)
	u.content.Size = UDim2.fromOffset(bandW, bandH)
	u.eyebrow.TextSize = L.eyebrowSize
	u.eyebrow.Size = UDim2.new(1, -2 * L.eyebrowX, 0, L.eyebrowH)
	u.title.Size = UDim2.new(1, -2 * margin, 0, L.titleH)
	u.subtitle.Visible = not strip
	u.subtitle.Size = UDim2.new(1, -2 * margin, 0, L.subH)
	u.subtitle.Position = UDim2.fromOffset(margin, L.subY)
	u.subtitle.TextSize = L.subSize
	u.eyebrow.Text = eyebrowText
	u.eyebrow.TextColor3 = look.color
	u.title.Text = look.title
	u.title.TextSize = fitSize(fitText, L.titleMax, L.titleMin, bandW - 2 * margin)
	u.subtitle.Text = if strip then "" else look.subtitle
	u.sweep.BackgroundColor3 = look.color
	u.ruleTop.BackgroundColor3 = look.color
	u.ruleBottom.BackgroundColor3 = look.color
	local slashesOn = not strip and margin >= SLASH_MARGIN
	for _, f in u.slashes do
		f.Visible = slashesOn
	end
	for _, f in u.slashTint do
		f.BackgroundColor3 = look.color
	end
	-- the Kit's text strokes follow these fades
	for _, lbl in { u.eyebrow, u.title, u.subtitle } do
		lbl.TextTransparency = 1
	end
	u.eyebrow.Position = UDim2.fromOffset(L.eyebrowX - L.eyebrowIn, L.eyebrowY)
	u.title.Position = UDim2.fromOffset(margin + L.titleIn, L.titleY)
	local ruleShut = UDim2.fromOffset(0, L.rule)
	local ruleOpen = UDim2.new(1, -2 * L.ruleInset, 0, L.rule)
	u.ruleTop.Size = ruleShut
	u.ruleBottom.Size = ruleShut
	u.sweep.Size = UDim2.new(0, L.sweepW, 1, -2 * L.sweepInset)
	u.sweep.Position = UDim2.fromOffset(-L.sweepW, L.sweepInset)
	u.band.Position = UDim2.fromOffset(L.x, L.y)
	u.band.Size = UDim2.fromOffset(bandW, 0)
	u.band.Visible = true

	-- in
	TweenService:Create(u.band, BAND_OPEN, { Size = UDim2.fromOffset(bandW, bandH) }):Play()
	TweenService:Create(u.ruleTop, RULE_OPEN, { Size = ruleOpen }):Play()
	TweenService:Create(u.ruleBottom, RULE_OPEN, { Size = ruleOpen }):Play()
	TweenService:Create(u.sweep, SWEEP, { Position = UDim2.fromOffset(bandW, L.sweepInset) }):Play()
	TweenService:Create(u.eyebrow, EYEBROW_IN, { TextTransparency = 0, Position = UDim2.fromOffset(L.eyebrowX, L.eyebrowY) }):Play()
	TweenService:Create(u.title, TITLE_IN, { TextTransparency = 0, Position = UDim2.fromOffset(margin, L.titleY) }):Play()
	TweenService:Create(u.subtitle, SUB_IN, { TextTransparency = 0 }):Play()

	if look.flash and not narrow and not strip then
		u.flash.BackgroundTransparency = 0.8
		TweenService:Create(u.flash, FLASH_OUT, { BackgroundTransparency = 1 }):Play()
	end
	if look.shake > 0 and not strip then
		startShake(look.shake)
	end

	-- confetti: out of the band, fading early near the drive HUD when narrow; a strip's few
	-- pieces pop off its top edge and fade just under it, inside its width
	local sf = math.clamp(h / 900, 0.5, 1.4)
	gravity = GRAVITY * sf
	floorY = h + 40
	local count, kick, cy = look.confetti, 1, L.y
	if strip then
		local bottom = L.y + bandH // 2
		fadeStartY, fadeEndY = bottom, bottom + STRIP_FALL * bandH / STRIP_H
		clipL, clipR = L.left, L.right
		count = math.floor(look.confetti * STRIP_CONFETTI)
		kick = STRIP_KICK
		cy = L.y - bandH // 2
	elseif narrow then
		fadeStartY, fadeEndY = h * 0.46, h * 0.6
		clipL, clipR = L.left, L.right -- keep the confetti off the timing tower and the pedals
		count = math.floor(look.confetti * 0.6)
	else
		fadeStartY, fadeEndY = math.huge, math.huge
		clipL, clipR = -math.huge, math.huge
	end
	local cx = L.x
	task.delay(0.12, function()
		if token == myToken then
			burst(count, look.palette, cx, cy, bandW * 0.85, sf, kick)
		end
	end)
	if look.encore then
		task.delay(0.6, function()
			if token == myToken then
				burst(math.floor(count * 0.5), look.palette, cx, cy, bandW * 0.6, sf, kick)
			end
		end)
	end

	-- sound
	for _, sd in look.sounds do
		local playing = Sfx.play(sd.name, sd.volume, sd.pitch)
		if playing and sd.fade then
			task.delay(look.duration - 0.2, function()
				Sfx.stop(playing, 0.9)
			end)
		end
	end

	-- out
	task.delay(math.max(0.6, look.duration - EXIT_TIME), function()
		if token ~= myToken then
			return
		end
		for _, lbl in { u.eyebrow, u.subtitle } do
			TweenService:Create(lbl, TEXT_OUT, { TextTransparency = 1 }):Play()
		end
		TweenService:Create(u.title, TEXT_OUT, { TextTransparency = 1, Position = UDim2.fromOffset(margin - L.titleOut, L.titleY) }):Play()
		TweenService:Create(u.ruleTop, TEXT_OUT, { Size = ruleShut }):Play()
		TweenService:Create(u.ruleBottom, TEXT_OUT, { Size = ruleShut }):Play()
		local close = TweenService:Create(u.band, BAND_CLOSE, { Size = UDim2.fromOffset(bandW, 0) })
		close.Completed:Once(function()
			if token == myToken then
				u.band.Visible = false
			end
		end)
		close:Play()
	end)

	task.wait(look.duration)
end

-- Waits out an entrant's race start, and an everyday strip waits for an open window to close;
-- returns the seconds waited. Moments stay in the queue
-- meanwhile, so new ones can still merge into them.
local function holdForStart(): number
	local t0 = os.clock()
	while os.clock() - t0 < MAX_HOLD do
		local h = startHold()
		-- an everyday strip waits for an open window (Rewards, Shop, HQ, the car picker) to close:
		-- at the top centre it would sit over the window's header (the critic, round 2)
		local head = queue[1]
		if h <= 0 and head and STRIP[head.kind] == true and player:GetAttribute("OpenPanel") ~= nil then
			h = 0.25
		end
		if h <= 0 then
			break
		end
		task.wait(math.min(h, 0.5))
	end
	return os.clock() - t0
end

local function worker()
	while #queue > 0 do
		local held = holdForStart()
		if held > 0.05 then
			for _, q in queue do
				q.queuedAt += held -- time spent holding does not make a moment stale
			end
		end
		if #queue == 0 then
			break
		end
		local m = table.remove(queue, 1) :: Moment
		local waited = os.clock() - m.queuedAt
		if waited > STALE and m.priority < 3 then
			continue
		end
		if m.kind == "RaceWin" or m.kind == "Podium" then
			local r = lastResult
			if (not r or os.clock() - r.at > 30) and waited < RESULT_WAIT then
				task.wait(RESULT_WAIT - waited)
			end
		end
		-- protected: one bad moment must not stop the worker (running would stay true forever)
		local ok, err = pcall(show, m)
		if not ok then
			warn("[Celebrate] " .. m.kind .. " moment failed: " .. tostring(err))
		end
		task.wait(BETWEEN)
	end
	running = false
end

local function pump()
	if running or not ui then
		return
	end
	running = true
	task.spawn(worker)
end

-- Merge into a pending moment of the same kind (rapid purchases, trophies); `count` is how many
-- this one stands for (the server sends a burst of trophies as one, with its count).
local function merge(kind: string, id: string, count: number): boolean
	for _, q in queue do
		if q.kind == kind then
			if kind == "Purchase" then
				q.count += count
				if isBigItem(id) or not isBigItem(q.id) then
					q.id = id
				end
				return true
			elseif kind == "Trophy" then
				q.count += count
				if trophyRank(id) >= trophyRank(q.id) then
					q.id = id
				end
				return true
			end
		end
	end
	return false
end

function Celebrate.play(kind: string, id: string?, count: number?)
	local priority = PRIORITY[kind]
	if not priority then
		return
	end
	local key = if type(id) == "string" then string.sub(id, 1, 64) else ""
	local n = if type(count) == "number" and count == count then math.clamp(math.floor(count), 1, MAX_COUNT) else 1
	if kind == "FirstLap" then
		firstLapAt = os.clock()
	elseif kind == "Trophy" and key == FIRST_LAP_TROPHY and n == 1 and os.clock() - firstLapAt < FIRST_LAP_COVER then
		return -- the FIRST LAP! strip already said it
	end
	if merge(kind, key, n) then
		return
	end
	if #queue >= MAX_QUEUE then
		-- make room by dropping the oldest moment of the lowest priority (or skip this one)
		local drop, lowest = 0, priority
		for i, q in queue do
			if q.priority < lowest then
				drop, lowest = i, q.priority
			end
		end
		if drop == 0 then
			return
		end
		table.remove(queue, drop)
	end
	table.insert(queue, {
		kind = kind,
		id = key,
		count = n,
		priority = priority,
		queuedAt = os.clock(),
	})
	pump()
end

function Celebrate.init()
	if started then
		return
	end
	started = true
	local u = build()
	buildPieces(u.layer)
	ui = u
	Net.event("Celebrate").OnClientEvent:Connect(function(kind: any, id: any, count: any)
		if type(kind) ~= "string" then
			return
		end
		Celebrate.play(kind, if type(id) == "string" then id elseif type(id) == "number" then tostring(id) else nil, if type(count) == "number" then count else nil)
	end)
	Net.event("RaceResult").OnClientEvent:Connect(function(result: any)
		if type(result) ~= "table" or type(result.awards) ~= "table" then
			return
		end
		for _, a in result.awards do
			if type(a) == "table" and a.userId == player.UserId and type(a.pos) == "number" then
				local e = if type(result.event) == "string" then Races.EventByKey[result.event] else nil
				lastResult = { pos = a.pos, event = if e then e.name else nil, at = os.clock() }
				return
			end
		end
	end)
	pump()
end

return Celebrate
