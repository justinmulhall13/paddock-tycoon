--!strict
-- Admin tools for the game's owner (Config/Admins). Built only for an admin: everyone else gets
-- nothing, and the server (Services/AdminService) checks the UserId on every call anyway.
--
--   * An ADMIN button in the side menu (TopBar) opens a panel of one-click test buttons: cash,
--     unlocks, races, tyre wear, Robux passes, time of day and a save reset (press it twice).
--   * READ REPORTS swaps it for the REPORTS view: the players' bug reports and suggestions (the
--     FEEDBACK panel, Services/Feedback), newest first, 30 at a time (OLDER pages back, NEWEST
--     starts again): kind, player, age, device and season, and the text, filtered by Roblox for
--     your eyes on the server ("(could not filter)" when that failed). The raw text is in the
--     Feedback1 DataStore (Creator Hub, Data Stores Manager).
--   * Chat commands (local TextChatCommands, never sent to the chat):
--       /cash <amount>   /setcash <amount>   /next   /grant   /reset   /tutorial
--       /pass <key> [on|off]   /passes [on|off]   /race [event] [seconds]   /wear <percent>
--       /time <hour | day | night | dusk | dawn>
--       /admin           opens or closes the panel
--     Amounts take k, m and b suffixes (/cash 5m). Each reply shows as a toast. /tutorial and SHOW
--     TUTORIAL replay the how-to-play cards on this client only (UI/Tutorial; the save is untouched).
--
-- API: AdminPanel.init()
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TextChatService = game:GetService("TextChatService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Admins = require(Shared.Config.Admins)
local Net = require(Shared.Net.Net)

local UI = script.Parent
local Kit = require(UI.Kit)
local Notify = require(UI.Notify)
local TopBar = require(UI.TopBar)
-- soft: a broken tutorial module never takes the admin tools down with it
local tutorialOk, tutorialModule = pcall(require, UI.Tutorial)
local Tutorial: any = if tutorialOk then tutorialModule else nil

local AdminPanel = {}

local player = Players.LocalPlayer
local C = Kit.Colors

local PANEL_W, PANEL_H = 600, 530
local REPORTS_W, REPORTS_H = 640, 560
local BTN_H = 40
local LABEL_W = 92
local GAP = 8

local gui: ScreenGui = nil :: any
local root: Frame = nil :: any
local status: TextLabel = nil :: any
local scale: UIScale = nil :: any
local resetArmed = 0 -- os.clock() until which a second press of RESET confirms
local passOn: { [string]: boolean } = {} -- what the PASSES buttons last turned on this session
local reportsRoot: Frame = nil :: any
local reportsList: ScrollingFrame = nil :: any
local reportsStatus: TextLabel = nil :: any
local reportsScale: UIScale = nil :: any
local reportsLoading = false
local reportsLoaded = false -- the first page was asked for (READ REPORTS loads it once)

type ReportRow = { kind: string, name: string, age: string, text: string, platform: string, season: number? }

-- "5m" -> 5000000; plain numbers pass through
local function parseAmount(s: string?): number?
	if not s then
		return nil
	end
	local num, suffix = string.match(string.lower(s), "^%$?([%d%.]+)([kmb]?)$")
	local n = tonumber(num)
	if not n then
		return nil
	end
	local mult = if suffix == "k" then 1e3 elseif suffix == "m" then 1e6 elseif suffix == "b" then 1e9 else 1
	return n * mult
end

local function show(ok: boolean, msg: string)
	if status then
		status.Text = msg
		status.TextColor3 = if ok then C.Cash else C.Red
	end
	Notify.show(msg, if ok then "Good" else "Bad")
end

local function call(cmd: string, a: any?, b: any?)
	task.spawn(function()
		local okCall, ok, msg = pcall(function()
			return Net.func("Admin"):InvokeServer(cmd, a, b)
		end)
		if not okCall then
			show(false, "Admin call failed")
		else
			show(ok == true, tostring(msg or ""))
		end
	end)
end

local function setOpen(on: boolean)
	if not root then
		return
	end
	root.Visible = on
	if reportsRoot then
		reportsRoot.Visible = false
	end
	TopBar.setActive("ADMIN", on)
end

local function toggle()
	setOpen(not (root.Visible or (reportsRoot ~= nil and reportsRoot.Visible)))
end

------------------------------------------------------------------------------------------------
-- REPORTS view

local function reportStatus(ok: boolean, msg: string)
	if reportsStatus then
		reportsStatus.Text = msg
		reportsStatus.TextColor3 = if ok then C.SubText else C.Red
	end
end

local function reportCard(r: ReportRow, order: number)
	local card = Kit.frame({
		Name = "Report" .. order,
		Size = UDim2.new(1, -12, 0, 0),
		Color = C.PanelLight,
		Radius = 10,
		Stroke = true,
		LayoutOrder = order,
		Parent = reportsList,
	})
	card.AutomaticSize = Enum.AutomaticSize.Y
	Kit.padding(card, 10, 8)
	Kit.list(card, 4)
	local meta = { r.name, r.age }
	if r.platform ~= "" then
		table.insert(meta, r.platform)
	end
	if r.season then
		table.insert(meta, "Season " .. tostring(r.season))
	end
	local isBug = r.kind == "Bug"
	Kit.text({
		Name = "Head",
		Text = ('<font color="#%s">%s</font>   %s'):format(
			(if isBug then C.Red else C.Green):ToHex(),
			if isBug then "BUG" else "SUGGESTION",
			table.concat(meta, ", ")
		),
		RichText = true,
		Font = Kit.Fonts.Title,
		TextSize = 17,
		Size = UDim2.new(1, 0, 0, 22),
		Outline = true,
		LayoutOrder = 1,
		Parent = card,
	})
	local body = Kit.text({
		Name = "Text",
		Text = r.text,
		Font = Kit.Fonts.BodyHeavy,
		TextSize = 16,
		Size = UDim2.fromScale(1, 0),
		YAlign = Enum.TextYAlignment.Top,
		Wrapped = true,
		Outline = true,
		LayoutOrder = 2,
		Parent = card,
	})
	body.AutomaticSize = Enum.AutomaticSize.Y
end

local function loadReports(mode: string)
	if reportsLoading then
		return
	end
	reportsLoading = true
	reportStatus(true, "Loading reports...")
	task.spawn(function()
		local okCall, ok, msg, rows = pcall(function()
			return Net.func("Admin"):InvokeServer("reports", mode)
		end)
		reportsLoading = false
		if not okCall then
			reportStatus(false, "Admin call failed")
			return
		end
		reportStatus(ok == true, tostring(msg or ""))
		if ok ~= true or type(rows) ~= "table" then
			return
		end
		if #rows == 0 and mode == "older" then
			return -- keep the page on screen
		end
		for _, child in reportsList:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		for i, r in rows do
			if type(r) == "table" then
				reportCard({
					kind = tostring(r.kind),
					name = tostring(r.name),
					age = tostring(r.age),
					text = tostring(r.text),
					platform = tostring(r.platform or ""),
					season = tonumber(r.season),
				}, i)
			end
		end
		reportsList.CanvasPosition = Vector2.zero
	end)
end

local function showReports(on: boolean)
	if not reportsRoot then
		return
	end
	root.Visible = not on
	reportsRoot.Visible = on
	TopBar.setActive("ADMIN", true)
	if on and not reportsLoaded then
		reportsLoaded = true
		loadReports("first")
	end
end

-- the how-to-play cards again from the first step, on this client (they wait for a quiet moment)
local function replayTutorial()
	setOpen(false)
	if Tutorial then
		Tutorial.replay()
		show(true, "The how-to-play cards will show again")
	else
		show(false, "The tutorial did not load")
	end
end

-- one row: a caption on the left, then buttons
local function row(parent: Instance, order: number, caption: string): Frame
	local r = Instance.new("Frame")
	r.Name = caption
	r.BackgroundTransparency = 1
	r.Size = UDim2.new(1, 0, 0, BTN_H + 6)
	r.LayoutOrder = order
	r.Parent = parent
	Kit.text({
		Name = "Caption",
		Text = caption,
		Font = Kit.Fonts.Title,
		TextSize = 18,
		Size = UDim2.fromOffset(LABEL_W, BTN_H),
		Outline = true,
		Parent = r,
	})
	local buttons = Instance.new("Frame")
	buttons.Name = "Buttons"
	buttons.BackgroundTransparency = 1
	buttons.Position = UDim2.fromOffset(LABEL_W, 0)
	buttons.Size = UDim2.new(1, -LABEL_W, 1, 0)
	buttons.Parent = r
	Kit.list(buttons, GAP, true)
	return buttons
end

local function btn(parent: Instance, order: number, text: string, color: Color3, w: number, onClick: () -> ())
	Kit.button({
		Name = text,
		Text = text,
		Color = color,
		TextSize = 17,
		Size = UDim2.fromOffset(w, BTN_H),
		LayoutOrder = order,
		OnClick = onClick,
		Parent = parent,
	})
end

local function build()
	gui = Instance.new("ScreenGui")
	gui.Name = "AdminPanel"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 13 -- above the HQ tablet (12), below celebrations (14)
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = player:WaitForChild("PlayerGui")

	local w = Kit.window({
		Name = "Panel",
		Title = "ADMIN",
		Accent = C.Yellow,
		Size = UDim2.fromOffset(PANEL_W, PANEL_H),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		OnClose = function()
			setOpen(false)
		end,
		Parent = gui,
	})
	root = w.root
	root.Visible = false
	scale = Instance.new("UIScale")
	scale.Parent = root

	local body = w.body
	Kit.list(body, 4)

	local cash = row(body, 1, "CASH")
	for i, spec in { { "+$10K", 1e4 }, { "+$1M", 1e6 }, { "+$100M", 1e8 }, { "+$10B", 1e10 } } do
		local amount = spec[2] :: number
		btn(cash, i, spec[1] :: string, C.Green, 86, function()
			call("cash", amount)
		end)
	end
	btn(cash, 5, "SET $0", C.Disabled, 84, function()
		call("setcash", 0)
	end)

	local unlock = row(body, 2, "UNLOCK")
	btn(unlock, 1, "NEXT UPGRADE", C.Blue, 170, function()
		call("next")
	end)
	btn(unlock, 2, "EVERYTHING", C.Purple, 150, function()
		call("grant")
	end)

	local races = row(body, 3, "RACE")
	for i, spec in { { "SPRINT", "Sprint" }, { "GRAND PRIX", "GrandPrix" }, { "FEATURE", "Feature" }, { "ONE LAP", "Shootout" } } do
		local key = spec[2]
		btn(races, i, spec[1], C.Orange, if i == 2 then 124 else 100, function()
			call("race", key, 0)
		end)
	end

	local tyres = row(body, 4, "TYRES")
	for i, pct in { 30, 45, 60 } do
		btn(tyres, i, ("WEAR %d%%"):format(pct), C.Pink, 120, function()
			call("wear", pct)
		end)
	end

	local passes = row(body, 5, "PASSES")
	for i, spec in { { "2X CASH", "CashX2" }, { "VIP", "VIP" }, { "FLYING CAR", "FlyingCar" } } do
		local key = spec[2]
		btn(passes, i, spec[1], C.Robux, if i == 3 then 136 else 104, function()
			local on = not passOn[key]
			passOn[key] = on
			call("pass", key, if on then "on" else "off")
		end)
	end
	btn(passes, 4, "ALL ON", C.Robux, 96, function()
		for _, spec in { "CashX2", "VIP", "FlyingCar" } do
			passOn[spec] = true
		end
		call("passes", "on")
	end)

	local clock = row(body, 6, "TIME")
	for i, spec in { { "DAY", "day" }, { "DUSK", "dusk" }, { "NIGHT", "night" }, { "DAWN", "dawn" } } do
		local word = spec[2]
		btn(clock, i, spec[1], if word == "night" then C.Carbon else C.Yellow, 96, function()
			call("time", word)
		end)
	end

	local save = row(body, 7, "SAVE")
	btn(save, 1, "RESET MY SAVE", C.Red, 190, function()
		local now = os.clock()
		if now < resetArmed then
			resetArmed = 0
			call("reset")
		else
			resetArmed = now + 3
			show(false, "Press RESET MY SAVE again to wipe your progress")
		end
	end)
	btn(save, 2, "SHOW TUTORIAL", C.Blue, 170, function()
		replayTutorial()
	end)

	local players = row(body, 8, "PLAYERS")
	btn(players, 1, "READ REPORTS", C.Purple, 170, function()
		showReports(true)
	end)

	status = Kit.text({
		Name = "Status",
		Text = "Chat: /cash 5m  /next  /race GrandPrix  /tutorial  /admin",
		Font = Kit.Fonts.BodyHeavy,
		TextSize = 16,
		Color = C.SubText,
		Size = UDim2.new(1, 0, 0, 26),
		LayoutOrder = 9,
		Outline = true,
		Parent = body,
	})

	-- the REPORTS view: a window of its own in the same place
	local rw = Kit.window({
		Name = "Reports",
		Title = "REPORTS",
		Accent = C.Purple,
		Size = UDim2.fromOffset(REPORTS_W, REPORTS_H),
		Position = UDim2.fromScale(0.5, 0.5),
		AnchorPoint = Vector2.new(0.5, 0.5),
		OnClose = function()
			setOpen(false)
		end,
		Parent = gui,
	})
	reportsRoot = rw.root
	reportsRoot.Visible = false
	reportsScale = Instance.new("UIScale")
	reportsScale.Parent = reportsRoot
	local bar = Instance.new("Frame")
	bar.Name = "Bar"
	bar.BackgroundTransparency = 1
	bar.Size = UDim2.new(1, 0, 0, BTN_H)
	bar.Parent = rw.body
	Kit.list(bar, GAP, true)
	btn(bar, 1, "NEWEST", C.Blue, 110, function()
		loadReports("first")
	end)
	btn(bar, 2, "OLDER", C.Orange, 100, function()
		loadReports("older")
	end)
	btn(bar, 3, "BACK", C.Yellow, 90, function()
		showReports(false)
	end)
	reportsStatus = Kit.text({
		Name = "Status",
		Text = "",
		Font = Kit.Fonts.BodyHeavy,
		TextSize = 16,
		Color = C.SubText,
		Size = UDim2.fromOffset(REPORTS_W - 28 - 300 - GAP * 3, BTN_H),
		LayoutOrder = 4,
		Outline = true,
		Parent = bar,
	})
	reportsList = Instance.new("ScrollingFrame")
	reportsList.Name = "List"
	reportsList.BackgroundColor3 = C.PanelDark
	reportsList.BorderSizePixel = 0
	reportsList.Position = UDim2.fromOffset(0, BTN_H + GAP)
	reportsList.Size = UDim2.new(1, 0, 1, -(BTN_H + GAP))
	reportsList.CanvasSize = UDim2.new()
	reportsList.AutomaticCanvasSize = Enum.AutomaticSize.Y
	reportsList.ScrollingDirection = Enum.ScrollingDirection.Y
	reportsList.ScrollBarThickness = 8
	reportsList.Parent = rw.body
	Kit.corner(reportsList, 10)
	Kit.padding(reportsList, 6)
	Kit.list(reportsList, 6)

	local function fit()
		local cam = workspace.CurrentCamera
		local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
		local k = math.min(Kit.hudScale(vp), (vp.X - 24) / PANEL_W, (vp.Y - 24) / PANEL_H)
		scale.Scale = math.max(0.5, k)
		local kr = math.min(Kit.hudScale(vp), (vp.X - 24) / REPORTS_W, (vp.Y - 24) / REPORTS_H)
		reportsScale.Scale = math.max(0.5, kr)
	end
	fit()
	local cam = workspace.CurrentCamera
	if cam then
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(fit)
	end
	Kit.crisp(root, true)
	Kit.crisp(reportsRoot, true)
end

-- /cmd arg1 arg2 -> the server command, as a local TextChatCommand (never sent to the chat)
local function chatCommands()
	local folder = TextChatService:FindFirstChild("TextChatCommands")
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = "TextChatCommands"
		folder.Parent = TextChatService
	end
	local function add(alias: string, handler: (string?, string?) -> ())
		local c = Instance.new("TextChatCommand")
		c.Name = "Admin_" .. alias
		c.PrimaryAlias = "/" .. alias
		c.Triggered:Connect(function(_source: TextSource, text: string)
			local parts = string.split(text, " ")
			local args = {}
			for i = 2, #parts do
				if parts[i] ~= "" then
					table.insert(args, parts[i])
				end
			end
			handler(args[1], args[2])
		end)
		c.Parent = folder
	end
	add("cash", function(a)
		call("cash", parseAmount(a))
	end)
	add("setcash", function(a)
		call("setcash", parseAmount(a))
	end)
	add("next", function()
		call("next")
	end)
	add("grant", function()
		call("grant")
	end)
	add("reset", function()
		call("reset")
	end)
	add("pass", function(a, b)
		call("pass", a, b)
	end)
	add("passes", function(a)
		call("passes", a)
	end)
	add("race", function(a, b)
		call("race", a, tonumber(b) or 0)
	end)
	add("wear", function(a)
		call("wear", tonumber(a) or 0)
	end)
	add("time", function(a)
		call("time", a)
	end)
	add("tutorial", function()
		replayTutorial()
	end)
	add("admin", function()
		toggle()
	end)
end

function AdminPanel.init()
	if not Admins.is(player) then
		return
	end
	build()
	TopBar.registerButton("ADMIN", "Settings", toggle)
	chatCommands()
end

return AdminPanel
