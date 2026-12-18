--!strict
-- Client entry. Starts every client system in order (docs/specs/grand-prix.md §8), each one
-- protected: a module that fails to load or init warns with a traceback and the rest of the
-- client still starts. When everything is up it fires Ready; the server answers with a fresh
-- Sync, so the UI never misses the first snapshot.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Net = require(Shared.Net.Net)
local Teams = require(Shared.Config.Teams)

local Client = script.Parent
local Kit = require(Client:WaitForChild("UI"):WaitForChild("Kit") :: ModuleScript)

local player = Players.LocalPlayer
local bootStart = os.clock()

type Entry = { name: string, path: { string } } -- path under the Client folder

-- Core systems, in start order.
local CORE: { Entry } = {
	{ name = "State", path = { "State" } },
	{ name = "DriveController", path = { "Controllers", "DriveController" } },
	{ name = "DriveHud", path = { "UI", "DriveHud" } },
	{ name = "RaceHud", path = { "UI", "RaceHud" } },
	{ name = "GhostCars", path = { "Controllers", "GhostCars" } },
}

-- ============================================================================================
-- LATER UI MODULES: add each new client system here, in start order. Every entry is a
-- ModuleScript under the Client folder that exposes init(). They start after the core list
-- above and before Ready is fired. (DriveInput, DriveCamera and VehicleFX are started by
-- DriveController; Kit is a library.)
local LATER: { Entry } = {
	{ name = "Sfx", path = { "UI", "Sfx" } }, -- first: Notify / Celebrate play through it
	{ name = "Notify", path = { "UI", "Notify" } },
	{ name = "TopBar", path = { "UI", "TopBar" } }, -- before the panels that register buttons on it
	{ name = "Lobby", path = { "UI", "Lobby" } }, -- claim screen + PADDOCK button: up first on join
	{ name = "Tablet", path = { "UI", "Tablet" } },
	{ name = "Shop", path = { "UI", "Shop" } },
	{ name = "Offers", path = { "UI", "Offers" } }, -- after Shop and TopBar: timed Robux offers and cash nudges
	{ name = "PadFX", path = { "Controllers", "PadFX" } }, -- bobs the Robux pad labels the server tags
	{ name = "PadGuide", path = { "Controllers", "PadGuide" } }, -- FIND NEXT (after TopBar): the trail of lights to the next pad you can afford, on demand
	{ name = "GarageGate", path = { "Controllers", "GarageGate" } }, -- the parked vehicles' prompts: owner only, off while seated
	{ name = "PromptSight", path = { "Controllers", "PromptSight" } }, -- garage, office and kiosk prompts: line of sight from the body, not the camera
	{ name = "DriveChoice", path = { "UI", "DriveChoice" } }, -- the garage's drive chooser: Take to track or Drive outside
	{ name = "Rewards", path = { "UI", "Rewards" } },
	{ name = "Feedback", path = { "UI", "Feedback" } }, -- FEEDBACK (after TopBar): bug reports and suggestions to the developer
	{ name = "Invite", path = { "UI", "Invite" } }, -- INVITE (after TopBar): Roblox's invite prompt, only where invites can be sent
	{ name = "Celebrate", path = { "UI", "Celebrate" } },
	{ name = "Tutorial", path = { "UI", "Tutorial" } }, -- the how-to-play cards, once, after the team claim (reads Lobby and TopBar; Offers waits on it)
	{ name = "DayNight", path = { "Controllers", "DayNight" } },
	{ name = "WorldFX", path = { "Controllers", "WorldFX" } },
	{ name = "IslandFX", path = { "Controllers", "IslandFX" } }, -- island shape (in a task), region banner, rotors, beam, lava glow, silhouettes
	{ name = "IslandActivities", path = { "Controllers", "IslandActivities" } }, -- Golden Wrenches, time trial gates and the run clock (client parts only)
	{ name = "IslandMap", path = { "UI", "IslandMap" } }, -- MAP (after TopBar and IslandActivities): the island map and the waypoint guide
	{ name = "Ambience", path = { "Controllers", "Ambience" } },
	{ name = "Snowfall", path = { "Controllers", "Snowfall" } }, -- Christmas (Config/Season): falling snow round the camera
	{ name = "Sprint", path = { "Controllers", "Sprint" } },
	{ name = "PitCrew", path = { "Controllers", "PitCrew" } }, -- Grand Prix pit crews (PitStops)
	{ name = "Breakables", path = { "Controllers", "Breakables" } }, -- benches, lamps and hedges your car breaks; everyone's debris
	{ name = "PitHud", path = { "UI", "PitHud" } }, -- traction gauge, BOX BOX, your bay (reads RaceHud's TopStack)
	{ name = "AdminPanel", path = { "UI", "AdminPanel" } }, -- the owner's test tools (Config/Admins); nothing for anyone else
}
-- ============================================================================================

-- A module whose require or init() yields this long is left to finish on its own thread, so one
-- stuck module can't hold back the rest of the client or the Ready handshake.
local START_TIMEOUT = 8

local failed: { string } = {}
local slow: { string } = {}

local function find(path: { string }): ModuleScript?
	local node: Instance = Client
	for _, name in path do
		local child = node:WaitForChild(name, 5)
		if not child then
			return nil
		end
		node = child
	end
	return if node:IsA("ModuleScript") then node else nil
end

local function start(entry: Entry)
	local done = false
	-- task.spawn runs the body right away: a module that doesn't yield finishes before the wait
	-- loop below, so start order is kept exactly
	task.spawn(function()
		local ok, err = xpcall(function()
			local module = find(entry.path)
			if not module then
				error(("module %s not found"):format(table.concat(entry.path, ".")), 0)
			end
			local api = require(module) :: any
			if type(api) ~= "table" or type(api.init) ~= "function" then
				error(("%s has no init()"):format(entry.name), 0)
			end
			api.init()
		end, debug.traceback)
		done = true
		if not ok then
			table.insert(failed, entry.name)
			warn(("[Client] %s FAILED, continuing without it:\n%s"):format(entry.name, tostring(err)))
		end
	end)
	local t0 = os.clock()
	while not done and os.clock() - t0 < START_TIMEOUT do
		task.wait()
	end
	if not done then
		table.insert(slow, entry.name)
		warn(("[Client] %s is still starting after %ds; continuing without waiting for it"):format(entry.name, START_TIMEOUT))
	end
end

-- Panels take the player's team colour as their accent once a plot is claimed.
local function applyAccent()
	local id = player:GetAttribute("TeamId")
	local team = if type(id) == "string" then Teams.ById[id] else nil
	if team then
		Kit.accent = Color3.fromHex(team.primary)
	end
end
applyAccent()
player:GetAttributeChangedSignal("TeamId"):Connect(applyAccent)

-- The HUD sizes its pills and tags from measured text, so the fonts load first (a few frames).
-- Roblox's chat window opens in the top-left corner by default, under the cash panel and the side
-- menu (TopBar) and, in a race, the timing tower. It goes in the top-right corner instead (owner,
-- 2026-11-23: centred on the right looked odd); RaceHud drops the next-race pill and the podium
-- toast below it. TextChatService through its window configuration; the legacy chat (a place whose
-- ChatVersion is still LegacyChatService) by moving its window frame, and again whenever the legacy
-- chat puts it back.
do
	local TextChatService = game:GetService("TextChatService")
	local GuiService = game:GetService("GuiService")
	local chatWindow = TextChatService:FindFirstChildOfClass("ChatWindowConfiguration")
	if chatWindow then
		chatWindow.HorizontalAlignment = Enum.HorizontalAlignment.Right
		chatWindow.VerticalAlignment = Enum.VerticalAlignment.Top
	end
	task.spawn(function()
		local gui = player:WaitForChild("PlayerGui"):WaitForChild("Chat", 60)
		local frame = gui and gui:WaitForChild("Frame", 30)
		if not (frame and frame:IsA("GuiObject")) then
			return
		end
		-- top right, like the TextChatService window (below the Roblox top bar: the legacy Chat
		-- gui keeps the inset unless it ignores it)
		local top = if gui and gui:IsA("ScreenGui") and gui.IgnoreGuiInset then GuiService:GetGuiInset().Y + 8 else 8
		local ANCHOR = Vector2.new(1, 0)
		local AT = UDim2.new(1, -8, 0, top)
		local function place()
			if frame.AnchorPoint ~= ANCHOR then
				frame.AnchorPoint = ANCHOR
			end
			if frame.Position ~= AT then
				frame.Position = AT
			end
		end
		place()
		frame:GetPropertyChangedSignal("Position"):Connect(place)
		frame:GetPropertyChangedSignal("AnchorPoint"):Connect(place)
	end)
end

Kit.preloadFonts(5)

for _, entry in CORE do
	start(entry)
end
for _, entry in LATER do
	start(entry)
end

local ok, err = pcall(function()
	Net.event("Ready"):FireServer()
end)
if not ok then
	warn("[Client] could not fire Ready: " .. tostring(err))
end

if #failed > 0 or #slow > 0 then
	warn(("[Client] started with %d failure(s): %s; still starting: %s"):format(
		#failed,
		if #failed > 0 then table.concat(failed, ", ") else "none",
		if #slow > 0 then table.concat(slow, ", ") else "none"
	))
else
	print(("[Client] ready in %.2fs"):format(os.clock() - bootStart))
end
