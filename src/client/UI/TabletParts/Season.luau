--!strict
-- The HQ tablet's the SEASON page of the team office: the New Season requirements, fee and next multiplier,
-- and its confirm dialog. (split out of UI/Tablet, which requires it).
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local Shared = game:GetService("ReplicatedStorage"):WaitForChild("Shared")
local Catalog = require(Shared.Config.Catalog)
local Progress = require(Shared.Config.Progress)
local Economy = require(Shared.Config.Economy)
local RewardsConfig = require(Shared.Config.Rewards)
local Format = require(Shared.Util.Format)
local Kit = require(script.Parent.Parent.Kit)
local State = require(script.Parent.Parent.Parent.State)
local C = Kit.Colors
local Base = require(script.Parent.Base)
local TOUCH = Base.TOUCH
local GAP = Base.GAP
local L = Base.L
local P = Base.P
local TI = Base.TI
local num = Base.num
local ownedSet = Base.ownedSet
local rebirthCount = Base.rebirthCount
local cashNow = Base.cashNow
local myTeam = Base.myTeam
local teamColor = Base.teamColor
local escapeRich = Base.escapeRich
local txt = Base.txt
local caption = Base.caption
local para = Base.para
local fitTitle = Base.fitTitle
local button = Base.button
local setButton = Base.setButton
local setRobux = Base.setRobux
local robuxButton = Base.robuxButton
local card = Base.card
local meter = Base.meter
local setFill = Base.setFill
local GridList = require(script.Parent.Grid)
local newScroller = GridList.newScroller

local Season = {}

-- The tablet's own shell functions, handed over by UI/Tablet (Season.bind) once it has loaded.
local panelSize: () -> (number, number)
local closeTablet: () -> ()
local flash: (string, string?) -> ()
local request: (string, (boolean, string?) -> (), ...any) -> ()
local robuxPrice: (string) -> string
local promptRobux: (string) -> ()

------------------------------------------------------------------------------------------------
-- SEASON

type ReqRow = { box: Frame, label: TextLabel, value: TextLabel, fill: Frame }

export type SeasonUi = {
	page: Frame,
	scroller: ScrollingFrame,
	hero: Frame,
	number: TextLabel,
	teamName: TextLabel,
	now: TextLabel,
	nextBlock: Frame,
	nextCaption: TextLabel,
	nextMult: TextLabel,
	req: Frame,
	reqRows: { ReqRow },
	changes: Frame,
	resets: TextLabel,
	keeps: TextLabel,
	gains: TextLabel,
	gainsCaption: TextLabel,
	start: TextButton,
	feeRobux: TextButton, -- "PAY FEE <glyph> 299" beside the start button when the fee is out of reach
	caption: TextLabel,
	dialog: Frame,
	dialogCard: Frame,
	dialogTitle: TextLabel,
	dialogBody: TextLabel,
	confirm: TextButton,
	cancel: TextButton,
}

local season: SeasonUi = nil :: any
local dialogOpen = false

-- Upgrades owned out of this season's catalog (Season card, office badge), recounted only when
-- the owned set or the season changes.
type Completion = { done: number, total: number }
local completionNow: () -> Completion
do
	local counted: Completion = { done = 0, total = 0 }
	local countedFor: any = nil
	local countedRb = -1

	function completionNow(): Completion
		local owned = ownedSet()
		local rb = rebirthCount()
		if owned ~= countedFor or rb ~= countedRb then
			countedFor, countedRb = owned, rb
			local done, total = 0, 0
			for _, it in Catalog.Items do
				if it.rebirth <= rb and not it.luxury then
					total += 1
					if owned[it.id] ~= nil and owned[it.id] ~= false then
						done += 1
					end
				end
			end
			counted.done, counted.total = done, total
		end
		return counted
	end
end

local seasonStatus: () -> (boolean, string)
local refreshSeason: () -> ()
local closeDialog: () -> ()
local buildSeason: (Frame, Frame) -> SeasonUi
local layoutSeason: (number, number) -> ()
do
	local seasonPending = false
	local reqNarrow = false -- requirement rows on a narrow card use the short labels
	local dialogRobux = false -- the open dialog confirms with the Season Fee product, not cash
	local FEE_W = 220
	local START_H = 64
	local seasonW = 600 -- content width from the last layout
	local teamNameW = 300 -- width beside the big season number

	-- names of next season's content, cached per season (refreshSeason runs on every cash tick)
	local namesFor = -1
	local namesText = ""
	local function newContentNames(rb: number): string
		if rb ~= namesFor then
			local names: { string } = {}
			for _, it in Catalog.Items do
				if it.rebirth == rb + 1 then
					table.insert(names, it.name)
				end
			end
			-- seasons 5 to 10 bring no new items: their reward is a season trim and its trophy
			local trim = RewardsConfig.TrimBySeason[rb + 2]
			if trim then
				table.insert(names, ("the %s trim for your cars and the %s Season trophy"):format(trim.name, trim.name))
			end
			namesFor, namesText = rb, table.concat(names, ", ")
		end
		return namesText
	end

	function seasonStatus(): (boolean, string)
		local rb = rebirthCount()
		if rb >= L.FINAL_REBIRTH then
			return false, "This is the final season. Your team is a dynasty."
		end
		local c = completionNow()
		if not Progress.isComplete(ownedSet(), rb) then
			local left = math.max(1, c.total - c.done)
			return false, ("Finish every upgrade first: %d to go"):format(left)
		end
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		if num(State.data.seasonCredit) <= 0 and cashNow() < fee then
			return false, ("Need %s more for the season fee"):format(Format.cash(fee - cashNow()))
		end
		return true, "Everything is ready. Start the new season whenever you like."
	end

	-- The plot is complete but the cash fee is out of reach: the Season Fee product can pay it.
	-- (Bought with a complete plot, the server starts the new season straight away, so it always
	-- goes through the confirm dialog first.)
	local function feeShortcut(): boolean
		local rb = rebirthCount()
		if rb >= L.FINAL_REBIRTH or num(State.data.seasonCredit) > 0 then
			return false
		end
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		return cashNow() < fee and Progress.isComplete(ownedSet(), rb)
	end

	local function placeStart(shortcut: boolean)
		local w = if shortcut then seasonW - FEE_W - GAP else seasonW
		local size = UDim2.fromOffset(w, START_H)
		if season.start.Size ~= size then
			season.start.Size = size
		end
		if season.feeRobux.Visible ~= shortcut then
			season.feeRobux.Visible = shortcut
		end
	end

	-- Owned luxury items (the Sky Shuttle): a New Season takes them too, so the page and the
	-- confirm dialog name them.
	local function luxuryLost(): { Catalog.Item }
		local out: { Catalog.Item } = {}
		local owned = ownedSet()
		for _, it in Catalog.Items do
			if it.luxury and owned[it.id] then
				table.insert(out, it)
			end
		end
		return out
	end

	function refreshSeason()
		local rb = rebirthCount()
		local t = myTeam()
		local nowMult = Economy.rebirthMult(rb, Catalog.REBIRTH_MULT_STEP)
		local nextMult = Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP)
		season.number.Text = tostring(rb + 1)
		season.teamName.Text = if t then "Team " .. t.name else "Your team"
		fitTitle(season.teamName, 26, 18, teamNameW)
		season.now.Text = ("Lap cash %s this season"):format(Format.multiplier(nowMult))
		season.nextCaption.Text = ("Season %d lap cash"):format(rb + 2)
		season.nextMult.Text = Format.multiplier(nextMult)

		local c = completionNow()
		local complete = Progress.isComplete(ownedSet(), rb)
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		local credit = num(State.data.seasonCredit)
		local money = cashNow()
		local r1, r2 = season.reqRows[1], season.reqRows[2]
		r1.label.Text = if reqNarrow then "All upgrades" else "Complete every upgrade"
		r1.value.Text = ("%d / %d"):format(c.done, c.total)
		setFill(r1.fill, if c.total > 0 then c.done / c.total else 0)
		r1.box.BackgroundColor3 = if complete then C.Green else P.INNER
		if credit > 0 then
			r2.label.Text = if reqNarrow then "Fee prepaid" else "Season fee (prepaid)"
			r2.value.Text = "PREPAID"
			setFill(r2.fill, 1)
		else
			r2.label.Text = if reqNarrow then "Season fee" else "Pay the season fee"
			r2.value.Text = Format.cash(math.min(money, fee)) .. " / " .. Format.cash(fee)
			setFill(r2.fill, if fee > 0 then money / fee else 1)
		end
		r2.box.BackgroundColor3 = if credit > 0 or money >= fee then C.Green else P.INNER

		local lost = luxuryLost()
		season.resets.Text = if #lost > 0
			then ("Cash, upgrades, cars bought with cash, AI drivers and your %s."):format(lost[1].name)
			else "Cash, upgrades, cars bought with cash and AI drivers."
		season.keeps.Text = "Trophies, lap records, race stats, passes and Robux cars."
		local names = newContentNames(rb)
		season.gainsCaption.Text = ("New in season %d"):format(rb + 2)
		season.gains.Text = if names ~= ""
			then ("Lap cash %s for good, plus %s."):format(Format.multiplier(nextMult), names)
			else ("Lap cash %s for good."):format(Format.multiplier(nextMult))

		local ready, status = seasonStatus()
		local final = rb >= L.FINAL_REBIRTH
		setButton(season.start, ready and not seasonPending, if final then "FINAL SEASON" else "NEW SEASON", C.Gold)
		local shortcut = feeShortcut()
		placeStart(shortcut)
		if shortcut then
			setRobux(season.feeRobux, robuxPrice("SeasonFee"), "PAY FEE")
		end
		season.caption.Text = if shortcut then status .. ", or pay it with Robux" else status
		season.caption.TextColor3 = if ready then C.Gold else C.SubText
	end

	local function dialogBodyText(robux: boolean): string
		local rb = rebirthCount()
		local fee = num(State.data.seasonFee, Progress.seasonFee(rb))
		local credit = num(State.data.seasonCredit)
		local money = cashNow()
		local nextMult = Format.multiplier(Economy.rebirthMult(rb + 1, Catalog.REBIRTH_MULT_STEP))
		local leftover = if credit > 0 or robux then money else math.max(0, money - fee)
		local lines = {
			'<font color="#FF6868"><b>Resets:</b></font> cash, upgrades, cars bought with cash and AI drivers. Your plot goes back to the dirt loop.',
			'<font color="#5CEB78"><b>You keep:</b></font> trophies, lap records, race stats, passes and Robux cars.',
			if RewardsConfig.TrimBySeason[rb + 2]
				then ('<font color="#FFC42E"><b>You gain:</b></font> lap cash %s for good, the %s trim for your cars and the %s Season trophy.'):format(
					nextMult,
					RewardsConfig.TrimBySeason[rb + 2].name,
					RewardsConfig.TrimBySeason[rb + 2].name
				)
				else ('<font color="#FFC42E"><b>You gain:</b></font> lap cash %s for good.'):format(nextMult),
			if robux then "The season fee is paid with Robux."
				elseif credit > 0 then "Your prepaid season fee covers the cost."
				else ("The %s fee comes out of your cash."):format(escapeRich(Format.cash(fee))),
		}
		for _, it in luxuryLost() do
			table.insert(lines, ('<font color="#FF6868">Your %s goes too. It costs $%s to buy again.</font>'):format(escapeRich(it.name), Format.commas(it.price)))
		end
		if leftover >= 1 then
			table.insert(lines, ('<font color="#FF6868">%s of leftover cash will not carry over.</font>'):format(escapeRich(Format.cash(leftover))))
		end
		return table.concat(lines, "\n")
	end

	function closeDialog()
		if not dialogOpen then
			return
		end
		dialogOpen = false
		-- a gamepad's selection goes back to the button that opened the dialog
		local selected = GuiService.SelectedObject
		if selected and selected:IsDescendantOf(season.dialog) then
			local back = if dialogRobux and season.feeRobux.Visible then season.feeRobux else season.start
			GuiService.SelectedObject = if back.Visible then back else nil
		end
		local t = Kit.tween(season.dialogCard, TI.CLOSE_INFO, { Position = UDim2.new(0.5, 0, 0.5, 24) })
		Kit.tween(season.dialog, TI.CLOSE_INFO, { BackgroundTransparency = 1 })
		t.Completed:Once(function()
			if not dialogOpen then
				season.dialog.Visible = false
			end
		end)
	end

	local function openDialog(robux: boolean)
		if robux then
			if not feeShortcut() then
				local _, status = seasonStatus()
				flash(status, "Info")
				return
			end
		else
			local ready, status = seasonStatus()
			if not ready then
				flash(status, "Info")
				return
			end
		end
		dialogOpen = true
		dialogRobux = robux
		local rb = rebirthCount()
		season.dialogTitle.Text = ("START SEASON %d?"):format(rb + 2)
		season.dialogBody.Text = dialogBodyText(robux)
		if robux then
			setRobux(season.confirm, robuxPrice("SeasonFee"), "START")
		else
			setButton(season.confirm, true, ("START SEASON %d"):format(rb + 2), C.Gold)
		end
		season.dialog.Visible = true
		season.dialog.BackgroundTransparency = 1
		season.dialogCard.Position = UDim2.new(0.5, 0, 0.5, 24)
		Kit.tween(season.dialog, TI.QUICK, { BackgroundTransparency = 0.3 })
		Kit.tween(season.dialogCard, TI.OPEN_INFO, { Position = UDim2.fromScale(0.5, 0.5) })
		-- a gamepad's selection moves into the dialog (the safe button), off NEW SEASON behind it
		if UserInputService.GamepadEnabled then
			GuiService.SelectedObject = season.cancel
		end
	end

	local function confirmSeason()
		if seasonPending then
			return
		end
		if dialogRobux then
			-- the server starts the season itself once the purchase goes through
			closeDialog()
			promptRobux("SeasonFee")
			return
		end
		seasonPending = true
		setButton(season.confirm, false, "...", C.Gold)
		local upcoming = rebirthCount() + 2
		request("NewSeason", function(ok: boolean, msg: string?)
			seasonPending = false
			closeDialog()
			if ok then
				flash(("Season %d begins!"):format(upcoming), "Gold")
				task.delay(1.2, closeTablet)
			else
				flash(msg or "Couldn't start the new season", "Bad")
			end
			refreshSeason()
		end)
	end

	function buildSeason(content: Frame, panel: Frame): SeasonUi
		local page = Instance.new("Frame")
		page.Name = "Season"
		page.BackgroundTransparency = 1
		page.Size = UDim2.fromScale(1, 1)
		page.Visible = false
		page.Parent = content
		local sc = newScroller(page, "Scroll")

		local hero = card(sc, "Hero", C.Gold, "SEASON")
		local number = txt(hero, "Number", "1", Kit.Fonts.Number, 80, C.Text, UDim2.fromOffset(18, 44), UDim2.fromOffset(124, 96))
		local teamName = txt(hero, "Team", "", Kit.Fonts.Title, 26, C.Text, UDim2.fromOffset(150, 58), UDim2.new(1, -460, 0, 32))
		local now = txt(hero, "Now", "", Kit.Fonts.Body, 16, C.SubText, UDim2.fromOffset(150, 94), UDim2.new(1, -460, 0, 22))
		local nextBlock = Instance.new("Frame")
		nextBlock.Name = "Next"
		nextBlock.BackgroundTransparency = 1
		nextBlock.AnchorPoint = Vector2.new(1, 0)
		nextBlock.Position = UDim2.new(1, -18, 0, 44)
		nextBlock.Size = UDim2.fromOffset(280, 110) -- caption, multiplier and note end at 108
		nextBlock.Parent = hero
		local nextCaption = caption(nextBlock, "Caption", "", UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 20), C.Gold, Enum.TextXAlignment.Right)
		local nextMult = txt(nextBlock, "Mult", "", Kit.Fonts.Number, 56, C.Gold, UDim2.fromOffset(0, 20), UDim2.new(1, 0, 0, 64), Enum.TextXAlignment.Right)
		caption(nextBlock, "Note", "Forever, on every lap", UDim2.fromOffset(0, 86), UDim2.new(1, 0, 0, 20), nil, Enum.TextXAlignment.Right)

		local req = card(sc, "Requirements", nil, "TO START")
		local reqRows: { ReqRow } = {}
		for i, text in { "Complete every upgrade", "Pay the season fee" } do
			local y = 52 + (i - 1) * 70
			local box = Kit.frame({ Name = "Check" .. i, Color = P.INNER, Radius = 6, Position = UDim2.fromOffset(18, y + 1), Size = UDim2.fromOffset(24, 24), Parent = req })
			Kit.stroke(box, C.Outline, 2, 0)
			local label = txt(req, "Label" .. i, text, Kit.Fonts.BodyHeavy, 17, C.Text, UDim2.fromOffset(54, y), UDim2.new(1, -230, 0, 26))
			local value = txt(req, "Value" .. i, "", Kit.Fonts.Number, 18, C.Text, UDim2.new(1, -18, 0, y), UDim2.fromOffset(170, 26), Enum.TextXAlignment.Right)
			value.AnchorPoint = Vector2.new(1, 0)
			local _, fill = meter(req, "Bar" .. i, UDim2.fromOffset(54, y + 34), UDim2.new(1, -72, 0, 10), if i == 1 then teamColor() else C.Cash)
			reqRows[i] = { box = box, label = label, value = value, fill = fill }
		end

		local changes = card(sc, "Changes", nil, "WHAT HAPPENS")
		local function block(i: number, text: string, color: Color3): (TextLabel, TextLabel)
			local y = 46 + (i - 1) * 68
			local cap = txt(changes, "Caption" .. i, text, Kit.Fonts.Title, 18, color, UDim2.fromOffset(18, y), UDim2.new(1, -36, 0, 22))
			local body = para(changes, "Body" .. i, 15, P.BODY_TEXT, UDim2.fromOffset(18, y + 24), UDim2.new(1, -36, 0, 40))
			return cap, body
		end
		local _, resets = block(1, "Resets", P.RESET_RED)
		local _, keeps = block(2, "You keep", C.Green)
		local gainsCaption, gains = block(3, "New next season", C.Gold)

		local start = button(sc, "Start", "NEW SEASON", C.Gold, function()
			openDialog(false)
		end)
		start.TextSize = 24
		local feeRobux = robuxButton(sc, "FeeRobux", function()
			openDialog(true)
		end)
		feeRobux.TextSize = 22
		feeRobux.Size = UDim2.fromOffset(FEE_W, START_H)
		feeRobux.Visible = false
		local seasonCaption = txt(sc, "Caption", "", Kit.Fonts.Body, 16, C.SubText, UDim2.new(), UDim2.new(1, 0, 0, 22), Enum.TextXAlignment.Center)

		-- confirm dialog (covers the whole panel and swallows input)
		local dialog = Kit.frame({ Name = "Dialog", Color = Color3.new(0, 0, 0), Transparency = 1, Radius = 16, ZIndex = 20, Parent = panel })
		dialog.Active = true
		dialog.Visible = false
		local dialogCard, _, dialogTitle = card(dialog, "Card", C.Gold, "")
		if not dialogTitle then
			error("the season dialog has a header strip")
		end
		dialogTitle.TextSize = 22
		dialogCard.AnchorPoint = Vector2.new(0.5, 0.5)
		dialogCard.Position = UDim2.fromScale(0.5, 0.5)
		dialogCard.ZIndex = 21
		dialogCard.Active = true
		-- the D-pad stays on NOT YET and START while the dialog is open
		dialogCard.SelectionGroup = true
		dialogCard.SelectionBehaviorUp = Enum.SelectionBehavior.Stop
		dialogCard.SelectionBehaviorDown = Enum.SelectionBehavior.Stop
		dialogCard.SelectionBehaviorLeft = Enum.SelectionBehavior.Stop
		dialogCard.SelectionBehaviorRight = Enum.SelectionBehavior.Stop
		local dialogBody = para(dialogCard, "Body", 16, P.BODY_TEXT, UDim2.fromOffset(24, L.HEAD_H + 16), UDim2.new(1, -48, 1, -(L.HEAD_H + 16) - TOUCH - 32))
		dialogBody.RichText = true
		dialogBody.LineHeight = 1.15
		local cancel = button(dialogCard, "Cancel", "NOT YET", P.GHOST, closeDialog)
		cancel.AnchorPoint = Vector2.new(0, 1)
		cancel.Position = UDim2.new(0, 24, 1, -20)
		local confirm = button(dialogCard, "Confirm", "START", C.Gold, confirmSeason)
		confirm.RichText = true -- the Robux confirm shows the glyph price
		confirm.AnchorPoint = Vector2.new(1, 1)
		confirm.Position = UDim2.new(1, -24, 1, -20)

		return {
			page = page,
			scroller = sc,
			hero = hero,
			number = number,
			teamName = teamName,
			now = now,
			nextBlock = nextBlock,
			nextCaption = nextCaption,
			nextMult = nextMult,
			req = req,
			reqRows = reqRows,
			changes = changes,
			resets = resets,
			keeps = keeps,
			gains = gains,
			gainsCaption = gainsCaption,
			start = start,
			feeRobux = feeRobux,
			caption = seasonCaption,
			dialog = dialog,
			dialogCard = dialogCard,
			dialogTitle = dialogTitle,
			dialogBody = dialogBody,
			confirm = confirm,
			cancel = cancel,
		}
	end

	function layoutSeason(w: number, _h: number)
		seasonW = w
		local compactHero = w < 620
		local heroH = if compactHero then 258 else 162
		season.hero.Size = UDim2.fromOffset(w, heroH)
		local textW = if compactHero then -168 else -460
		teamNameW = math.max(80, w + textW)
		season.teamName.Size = UDim2.new(1, textW, 0, 32)
		season.now.Size = UDim2.new(1, textW, 0, 22)
		fitTitle(season.teamName, 26, 18, teamNameW)
		season.nextBlock.Position = if compactHero then UDim2.new(1, -18, 0, 140) else UDim2.new(1, -18, 0, 44)
		local two = w >= 700
		local colW = if two then math.floor((w - GAP) / 2) else w
		local reqH, changesH = 196, 256
		-- requirement rows: label on the left, progress value on the right, never overlapping
		local narrow = colW < 480
		local valueW = if narrow then 130 else 170
		for _, r in season.reqRows do
			r.value.Size = UDim2.fromOffset(valueW, 26)
			r.label.Size = UDim2.new(1, -(54 + 18 + valueW + 8), 0, 26)
		end
		if narrow ~= reqNarrow then
			reqNarrow = narrow
			refreshSeason()
		end
		local y = heroH + GAP
		season.req.Position = UDim2.fromOffset(0, y)
		season.req.Size = UDim2.fromOffset(colW, if two then changesH else reqH)
		season.changes.Position = if two then UDim2.fromOffset(colW + GAP, y) else UDim2.fromOffset(0, y + reqH + GAP)
		season.changes.Size = UDim2.fromOffset(colW, changesH)
		y += if two then changesH + GAP else reqH + changesH + 2 * GAP
		season.start.Position = UDim2.fromOffset(0, y)
		season.feeRobux.Position = UDim2.fromOffset(w - FEE_W, y)
		placeStart(season.feeRobux.Visible)
		season.caption.Position = UDim2.fromOffset(0, y + START_H + 10)
		season.caption.Size = UDim2.fromOffset(w, 22)
		season.scroller.CanvasSize = UDim2.fromOffset(0, y + START_H + 10 + 22 + 64)
		-- even sizes keep the centred dialog on whole pixels
		local panelW, panelH = panelSize()
		local dw = math.min(600, panelW - 32)
		local dh = math.min(380, panelH - 32)
		dw -= dw % 2
		dh -= dh % 2
		season.dialogCard.Size = UDim2.fromOffset(dw, dh)
		season.dialogBody.TextSize = if dh >= 340 then 16 else 15
		local inner = dw - 48 - 12
		local cancelW = math.floor(inner * 0.42)
		season.cancel.Size = UDim2.fromOffset(cancelW, TOUCH)
		season.confirm.Size = UDim2.fromOffset(inner - cancelW, TOUCH)
	end
end

-- UI/Tablet builds the page once (buildShell) and keeps it too; gamepad B and closing the tablet
-- ask about the confirm dialog and drop it.
local function buildSeasonPage(content: Frame, panel: Frame): SeasonUi
	season = buildSeason(content, panel)
	return season
end

local function isDialogOpen(): boolean
	return dialogOpen
end

local function dropDialog()
	dialogOpen = false
	season.dialog.Visible = false
end

function Season.bind(t: {
	panelSize: () -> (number, number),
	closeTablet: () -> (),
	flash: (string, string?) -> (),
	request: (string, (boolean, string?) -> (), ...any) -> (),
	robuxPrice: (string) -> string,
	promptRobux: (string) -> (),
})
	panelSize = t.panelSize
	closeTablet = t.closeTablet
	flash = t.flash
	request = t.request
	robuxPrice = t.robuxPrice
	promptRobux = t.promptRobux
end

Season.seasonStatus = seasonStatus
Season.refreshSeason = refreshSeason
Season.closeDialog = closeDialog
Season.layoutSeason = layoutSeason
Season.buildSeasonPage = buildSeasonPage
Season.isDialogOpen = isDialogOpen
Season.dropDialog = dropDialog

return Season
