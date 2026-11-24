--!strict
-- Robux: game-pass ownership and developer-product receipts. Shop ids stay 0 until the passes and
-- products are created after publishing; a 0 id is skipped (never sent to MarketplaceService).
-- In Studio, set workspace attribute DevAllPasses = true to own every pass while testing.
-- Receipts are idempotent: data.receipts[PurchaseId] is recorded with the grant and force-saved
-- before Roblox is told the purchase was granted.
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Shop = require(Shared.Config.Shop)
local Progress = require(Shared.Config.Progress)
local Format = require(Shared.Util.Format)
local Net = require(Shared.Net.Net)
local PlayerData = require(script.Parent.PlayerData)
local SaveStore = require(script.Parent.SaveStore)
local Purchases = require(script.Parent.Purchases)
local RewardService = require(script.Parent.RewardService)

local Monetization = {}

local DEV_ATTRIBUTE = "DevAllPasses"
local INCOME_FLOOR = 500 -- minimum cash for an income pack, however early in the game
local SEASON_FEE_CASH_MINUTES = 120 -- a Season Fee with no season left to cover pays this much income
local RECEIPT_LOAD_WAIT = 60 -- seconds a receipt waits for its player's save to finish loading

-- Passes bought in this session. An ownership check that started before the purchase may come
-- back "not owned"; it must not take the pass away again.
local boughtHere: { [Player]: { [string]: boolean } } = {}

local passById: { [number]: Shop.Pass } = {}
for _, p in Shop.Passes do
	if p.id ~= 0 then
		passById[p.id] = p
	end
end

local function devAllPasses(): boolean
	return RunService:IsStudio() and workspace:GetAttribute(DEV_ATTRIBUTE) == true
end

local function notify(player: Player, text: string, kind: string)
	Net.event("Notify"):FireClient(player, text, kind)
end

function Monetization.owns(player: Player, passKey: string): boolean
	local s = PlayerData.get(player)
	return s ~= nil and s.passes[passKey] == true
end

-- Ownership check for every pass, applied in one patch. Yields (MarketplaceService).
local function refreshPasses(player: Player)
	local s = PlayerData.get(player)
	if not s then
		return
	end
	local dev = devAllPasses()
	local result: { [string]: boolean } = {}
	for _, pass in Shop.Passes do
		local owned = dev
		if not owned and pass.id ~= 0 then
			for attempt = 1, 2 do
				local ok, has = pcall(function()
					return MarketplaceService:UserOwnsGamePassAsync(player.UserId, pass.id)
				end)
				if ok then
					owned = has == true
					break
				elseif attempt == 2 then
					warn(("[Monetization] pass check %s for %d failed: %s"):format(pass.key, player.UserId, tostring(has)))
					owned = s.passes[pass.key] == true -- keep what we knew
				else
					task.wait(2)
				end
			end
		end
		result[pass.key] = owned
	end
	if PlayerData.get(player) ~= s then
		return -- left while checking
	end
	s.passesChecked = true -- no yield before the passes below are written: the offline payout sees them
	local bought = boughtHere[player]
	local changed = false
	for key, owned in result do
		if bought and bought[key] then
			owned = true
		end
		if s.passes[key] ~= owned then
			s.passes[key] = owned
			changed = true
		end
	end
	if changed then
		PlayerData.patch(player, "passes")
		PlayerData.patch(player, "incomeRate")
	end
end

local function onPassPurchase(player: Player, passId: number, purchased: boolean)
	if not purchased then
		return
	end
	local pass = passById[passId]
	if not pass then
		warn(("[Monetization] purchase of unknown pass id %s"):format(tostring(passId)))
		return
	end
	local bought = boughtHere[player] or {}
	bought[pass.key] = true
	boughtHere[player] = bought
	PlayerData.setPass(player, pass.key, true)
	notify(player, ("Thanks! %s unlocked."):format(pass.name), "Gold")
end

-- Applies one product. Returns false when it could not be granted (try again later), plus the
-- thank-you text. The text is sent only after the receipt is recorded, so a failing notification
-- can never leave a granted but unrecorded purchase that Roblox would replay.
local function grant(player: Player, product: Shop.Product): (boolean, string?)
	local s = PlayerData.get(player)
	if not s then
		return false, nil
	end
	local d = s.data
	if product.kind == "IncomeMinutes" then
		local cash = PlayerData.incomeSeconds(player, product.amount * 60, INCOME_FLOOR)
		PlayerData.addCash(player, cash)
		return true, ("%s: +%s"):format(product.name, Format.cash(cash))
	elseif product.kind == "Boost" then
		PlayerData.addBoost(player, product.amount)
		return true, ("2x cash for %d minutes!"):format(product.amount)
	elseif product.kind == "RaceBoost" then
		d.raceBoosts += 1
		PlayerData.patch(player, "raceBoosts")
		return true, "Race Day Bonus ready: your next Grand Prix pays triple."
	elseif product.kind == "SeasonFee" then
		if Progress.isComplete(d.owned, d.rebirths) and Purchases.newSeason(player, true) then
			return true, nil -- the New Season flow celebrates on its own
		end
		if d.rebirths + d.seasonCredit >= Purchases.FINAL_REBIRTH then
			-- every season left is already paid for (or this is the final one): a credit could
			-- never be used, so the fee comes back as two hours of income instead
			local cash = PlayerData.incomeSeconds(player, SEASON_FEE_CASH_MINUTES * 60, INCOME_FLOOR)
			PlayerData.addCash(player, cash)
			return true, ("Every season left is already paid for, so your Season Fee came back as cash: +%s"):format(Format.cash(cash))
		end
		d.seasonCredit += 1
		PlayerData.patch(player, "seasonCredit")
		return true, "Season fee paid. It is used for your next New Season."
	elseif product.kind == "StreakSave" then
		RewardService.saveStreak(player)
		return true, "Streak saved: one missed day will not break it."
	elseif product.kind == "StarterPack" then
		-- the bundle: income-minutes cash (with its own, higher floor) plus a 2x boost
		local cash = PlayerData.incomeSeconds(player, product.amount * 60, product.cashFloor or INCOME_FLOOR)
		PlayerData.addCash(player, cash)
		local minutes = product.boostMinutes or 0
		if minutes > 0 then
			PlayerData.addBoost(player, minutes)
			return true, ("Starter Pack: +%s and 2x cash for %d minutes!"):format(Format.cash(cash), minutes)
		end
		return true, ("Starter Pack: +%s"):format(Format.cash(cash))
	end
	warn(("[Monetization] product %s has unknown kind %s"):format(product.key, product.kind))
	return false, nil
end

local function processReceipt(info: { [string]: any }): Enum.ProductPurchaseDecision
	local userId, productId, purchaseId = info.PlayerId, info.ProductId, info.PurchaseId
	if type(userId) ~= "number" or type(productId) ~= "number" or type(purchaseId) ~= "string" then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local player = Players:GetPlayerByUserId(userId)
	if not player then
		return Enum.ProductPurchaseDecision.NotProcessedYet -- retried when they are back
	end
	-- Roblox replays unfinished receipts as the player joins, before the save has loaded: wait for
	-- it here, or the receipt would bounce to a later session (and hit the same race there).
	local s = PlayerData.get(player) or PlayerData.wait(player, RECEIPT_LOAD_WAIT)
	if not s then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	if s.data.receipts[purchaseId] == nil then
		local product = Shop.ProductById[productId]
		if not product then
			warn(("[Monetization] receipt for unknown product id %d"):format(productId))
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		local ok, granted, text = pcall(grant, player, product)
		if not ok or not granted then
			if not ok then
				warn(("[Monetization] granting %s failed: %s"):format(product.key, tostring(granted)))
			end
			return Enum.ProductPurchaseDecision.NotProcessedYet
		end
		s.data.receipts[purchaseId] = os.time()
		if text then
			pcall(notify, player, text, "Gold")
		end
	end
	-- Persist before acknowledging; if this fails Roblox retries and the recorded receipt stops a
	-- second grant on this server.
	if not SaveStore.save(userId) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	return Enum.ProductPurchaseDecision.PurchaseGranted
end

function Monetization.init()
	local missingPasses, missingProducts = 0, 0
	for _, p in Shop.Passes do
		if p.id == 0 then
			missingPasses += 1
		end
	end
	for _, p in Shop.Products do
		if p.id == 0 then
			missingProducts += 1
		end
	end
	if missingPasses + missingProducts > 0 then
		warn(("[Monetization] %d passes and %d products have no id yet; they cannot be bought until Shop.luau has real ids"):format(missingPasses, missingProducts))
	end

	MarketplaceService.ProcessReceipt = processReceipt
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(onPassPurchase)

	PlayerData.Loaded:Connect(function(player: Player)
		task.spawn(refreshPasses, player)
	end)
	Players.PlayerRemoving:Connect(function(player)
		boughtHere[player] = nil
	end)
	for player in PlayerData.all() do
		task.spawn(refreshPasses, player)
	end

	if RunService:IsStudio() then
		if workspace:GetAttribute(DEV_ATTRIBUTE) == nil then
			workspace:SetAttribute(DEV_ATTRIBUTE, false) -- shows the toggle in the Attributes panel
		end
		workspace:GetAttributeChangedSignal(DEV_ATTRIBUTE):Connect(function()
			for player in PlayerData.all() do
				task.spawn(refreshPasses, player)
			end
		end)
	end
end

return Monetization
