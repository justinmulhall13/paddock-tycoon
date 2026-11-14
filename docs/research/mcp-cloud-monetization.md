# Paddock Tycoon: monetization and live-ops research (read-only)

**Bottom line:** none of this can start yet. The open place is unpublished (`game.GameId = 0`, `game.PlaceId = 0`), so there is no universe ID to call any endpoint with. Every Open Cloud scope I probed also came back not granted.

## 0. What I checked (all read-only)

**Skills and docs read**
- Skills: `rbx-open-cloud-usage`, `rbx-permissions`, `rbx-configs-experimentation`, `rbx-instrument-analytics` (the full 2,480-line skill).
- Open Cloud docs (llms.txt as of 2026-11-14): Game passes, Developer products, Universes, Places, Configs, Experiments, Analytics.
- Guides: configs, analytics, experience icons and thumbnails.
- Creator docs: Passes, Developer Products, Managed pricing, Regional pricing, Paid random items, Account verification, Publish games, DevEx, player-data purchasing.
- Engine reference: the `MarketplaceService` class page.

**Read-only Studio probes**
- `execute_luau` (Edit mode) returned `GameId=0`, `PlaceId=0`, `CreatorId=0`. The place is unpublished.
- `MarketplaceService:BindReceiptHandler` exists in this Studio build. The enums confirmed live are:
  - `ReceiptType`: DeveloperProduct, RobuxTransferSender, RobuxTransferReceiver
  - `ReceiptDecision`: NotProcessedYet, Processed
  - `ProductPurchaseChannel`: InExperience, ExperienceDetailsPage, AdReward, CommerceProduct
  - `AnalyticsEconomyTransactionType`: IAP, Shop, Gameplay, ContextualPurchase, TimedReward, Onboarding
- `ConfigService:GetConfigAsync()` in Edit mode errors with "ConfigService is only available in the game server".

**Scope probes**
- I sent `GET /cloud/v2/universes/0` with one scope at a time. Every one was refused before the request left Studio: `universe:read`, `game-pass:read`, `developer-product:read`, `game-pass:write`, `developer-product:write`, `universe:write`, `asset:read`, `asset:write`.
- No other Open Cloud call was made. Nothing was created or changed.

## 1. How `open_cloud_invoke` works

- **Auth.** Studio gets a short-lived OAuth token per call, limited to the toggles under Assistant Settings → MCP Permissions. These toggles are set per place. Never pass API keys.
- **Endpoint format.** `endpoint` is the path under `https://apis.roblox.com`. `body` is a JSON string, sent as `application/json`.
- **Multipart.**
  - Pass `files: [{name, path}]`. `body` must then be a JSON object whose keys become form fields.
  - Allowed file types are png, jpg/jpeg, bmp and tga. The limit is 5 files of 20 MB each.
  - Files must sit in a directory the user has approved under MCP Permissions.
- **Multipart gotcha (unverified).** The game-pass and developer-product create and update endpoints are `multipart/form-data`. The tool only sends multipart when `files` is present.
  - So a price-only PATCH with no file would go out as JSON, and the server may reject it.
  - Plan to include the icon file on creates, and test a JSON-only PATCH once before relying on it.
  - The same applies to the Assets `PATCH ...?updateMask=icon` call (multipart `request` field).
- **Errors.**
  - "Scope ... has not been granted": ask the user for that exact toggle.
  - 403 when the probe passes: the endpoint doesn't accept the MCP token. Fall back to the Creator Dashboard and don't ask again.
  - 401: retry once.
- **Scopes the MCP can never grant.** Any `legacy-*` scope (so localized pass/product names and icons are out), badge scopes, analytics alert scopes, `universe-datastores.control:*` and `universe-datastores.objects:create`.
- **Not callable with this token.** Cookie-only `develop.roblox.com` endpoints, for example `PATCH /v2/universes/{id}/configuration`.

## 2. Endpoints and example bodies

`U` = universe ID (read it after publishing with `execute_luau`: `return game.GameId`). `P` = place ID.

### 2.1 Game passes (one-time unlocks)

All endpoints are BETA. Write calls are limited to 5/s and reads to 10/s.

| Op | Method and path | Scope |
|---|---|---|
| Create | `POST /game-passes/v1/universes/{U}/game-passes` (multipart) | `game-pass:write` |
| List | `GET /game-passes/v1/universes/{U}/game-passes/creator?pageSize=50&pageToken=…` | `game-pass:read` |
| Get | `GET /game-passes/v1/universes/{U}/game-passes/{passId}/creator` | `game-pass:read` |
| Update | `PATCH /game-passes/v1/universes/{U}/game-passes/{passId}` (multipart, returns 204, can return 409) | `game-pass:write` |

- **Form fields.** `name` (required), `description`, `imageFile`, `isForSale`, `price` (integer Robux), `isRegionalPricingEnabled`, `isManagedPricingEnabled`. PATCH also accepts `file` as an alias for `imageFile`, and only the fields you send change.
- **Response (`GamePassConfigV2`).** `{gamePassId, name, description, isForSale, iconAssetId, createdTimestamp, updatedTimestamp, priceInformation:{defaultPriceInRobux, enabledFeatures:[PriceOptimization|UserFixedPrice|RegionalPricing]}, isManagedPricingEnabled}`.
- **Error codes include** PassNotFound, UniverseNotFound, FileTooLarge, PricingConfigError, InvalidRegionalPricing, InvalidManagedPricing and Blocked.

Example call (only once write scopes are granted and the user has said yes):
```
open_cloud_invoke(method:"POST",
  endpoint:"/game-passes/v1/universes/{U}/game-passes",
  body:'{"name":"Double Prize Money","description":"Permanently doubles all race income.","isForSale":true,"price":249,"isRegionalPricingEnabled":true,"isManagedPricingEnabled":true}',
  files:[{"name":"imageFile","path":"/Users/jmulhall/Documents/paddock-tycoon/assets/monetization/pass_2x.png"}],
  scopes:["game-pass:write"])
```

### 2.2 Developer products (repeatable purchases)

All endpoints are BETA. Write calls are limited to 3/s and reads to 10/s.

| Op | Method and path | Scope |
|---|---|---|
| Create | `POST /developer-products/v2/universes/{U}/developer-products` (multipart) | `developer-product:write` |
| List | `GET /developer-products/v2/universes/{U}/developer-products/creator?pageSize=50&pageToken=…` | `developer-product:read` |
| Get | `GET /developer-products/v2/universes/{U}/developer-products/{productId}/creator` | `developer-product:read` |
| Update | `PATCH /developer-products/v2/universes/{U}/developer-products/{productId}` (multipart, returns 204 or 409) | `developer-product:write` |

- **Form fields.** `name` (required), `description`, `isForSale`, `price`, `imageFile`, `isRegionalPricingEnabled`, `isManagedPricingEnabled`. PATCH also takes `storePageEnabled`, which controls sale on the external store page.
- **Response (`DeveloperProductConfigV2`).** `{productId, name, description, iconImageAssetId, universeId, isForSale, storePageEnabled, priceInformation, isImmutable, createdTimestamp, updatedTimestamp, isManagedPricingEnabled}`.
- **Error codes include** DuplicateProductName (names must be unique per universe), InvalidPriceInRobux, InvalidImageFile, PendingProductsLimitExceeded and UnsupportedDeveloperProductUpdate.
- **Price range.** 1 to 1,000,000,000 Robux.
- **No delete.** A DevForum thread reports products can only be taken off sale. Use `isForSale:false` to retire one.

Example call:
```
open_cloud_invoke(method:"POST",
  endpoint:"/developer-products/v2/universes/{U}/developer-products",
  body:'{"name":"Sponsor Deal: 50K Cash","description":"Instantly adds 50,000 Cash.","isForSale":true,"price":99,"isManagedPricingEnabled":true}',
  files:[{"name":"imageFile","path":"/Users/jmulhall/Documents/paddock-tycoon/assets/monetization/cash_50k.png"}],
  scopes:["developer-product:write"])
```

**Icon rules (passes and products).**
- At most 512x512, in jpg, png or bmp.
- Keep everything important inside the circle, because the icon is cropped round.
- New icons go through moderation.

**Pricing rules.**
- Managed pricing combines regional pricing with price optimization. Docs say new games and new items are enrolled by default.
- Regional prices stay between 30% and 100% of the default price.
- So in-game UI must never hard-code Robux prices. Read them on the client with `GetProductInfoAsync`.

**Other limits.**
- As of 2026-05-30, cross-game pass and product sales are disabled. You can only prompt items that belong to the current universe.
- These need the Creator Dashboard, not the API: the Shop category, the **Listed** toggle for external sale (Monetization → Shop), pass promotion in the Buy Robux bonus pool (on-sale price must be over 49 and under 801 Robux), the Dynamic Price Check tool, and the Managed Pricing opt-in flow.

### 2.3 Universe and place settings

**Universe**
- `GET /cloud/v2/universes/{U}`: the docs list no `**Scopes:**` line. The permissions skill probes it with `universe:read`.
- `PATCH /cloud/v2/universes/{U}?updateMask=<comma-separated fields>` needs `universe:write`. That toggle is sensitive: it also covers publishing and server restarts.
- Body example: `{"voiceChatEnabled":false,"visibility":"PRIVATE","mobileEnabled":true,"consoleEnabled":true}`.
- Patchable fields:
  - `visibility` (PUBLIC or PRIVATE) and `voiceChatEnabled`
  - `desktopEnabled`, `mobileEnabled`, `tabletEnabled`, `consoleEnabled`, `vrEnabled`
  - The social links: facebook, twitter, youtube, twitch, discord, robloxGroup and guilded, each as `{title, uri}`
  - `privateServerPriceRobux`. Changing it cancels all private-server subscriptions, and setting it to null (with a field mask) disables private servers.
- `displayName` and `description` change through the root place. `ageRating` is read-only.
- `POST /cloud/v2/universes/{U}:restartServers` also needs `universe:write`.

**Place**
- `PATCH /cloud/v2/universes/{U}/places/{P}?updateMask=displayName,description,serverSize` needs `universe.place:write`.
- It returns 409 while the place is open in a Team Create session.

### 2.4 Experience icon and thumbnails

1. **Upload the image.**
   - `POST /assets/v1/assets` (multipart) with scopes `asset:read` and `asset:write`.
   - `request` = `{"assetType":"Image","displayName":"Paddock icon","description":"…","creationContext":{"creator":{"userId":"<id>"},"assetPrivacy":"OpenUse"}}`, plus a `fileContent` file.
   - Use `groupId` instead of `userId` if a group owns the game.
2. **Wait for it.** Poll `GET /assets/v1/operations/{operationId}` until `done:true`, then read `response.assetId`.
3. **Set the place icon.**
   - `PATCH /assets/v1/assets/{P}?updateMask=icon` with `request` = `{"assetId":"{P}","icon":"assets/{imageId}"}`.
   - The image must be square and Open Use. Players see it after moderation.
4. **Detail-page thumbnails.**
   - `PATCH /assets/v1/assets/{P}?updateMask=previews` with `{"assetId":"{P}","previews":[{"asset":"assets/{id}","altText":"…"}]}`.
   - This replaces the whole list, so read the current one first with `?readMask=previews`.
5. **Homepage thumbnails** (`universe.thumbnail:read` and `:write`).
   - `POST /thumbnail-personalization-api/v1/universes/{U}/thumbnails/uploads` (files).
   - Poll `.../thumbnails/uploads/status?operationIds=`.
   - Activate with `POST .../personalization/create` and `{"homepageThumbnailIds":[...]}` (up to 5).

### 2.5 Experience Configs (live tuning)

All endpoints are BETA. Base path is `/creator-configs-public-api/v1/configs/universes/{U}/repositories/InExperienceConfig`.

| Op | Method and path | Scope | Rate |
|---|---|---|---|
| Published values | `GET {base}` | `universe:read` | 100/min |
| Full config with metadata | `GET {base}/full` | `universe:read` | 100/min |
| Current draft | `GET {base}/draft` | `universe:read` | 100/min |
| Partial draft update | `PATCH {base}/draft` | `universe:write` | 50/min |
| Full draft replace | `PUT {base}/draft:overwrite` (omitted keys are deleted) | `universe:write` | 50/min |
| Reset draft | `DELETE {base}/draft` | `universe:write` | 50/min |
| Publish | `POST {base}/publish` | `universe:write` | 10/min |
| History | `GET {base}/revisions?MaxPageSize=10` | `universe:read` | 100/min |
| Stage a rollback | `POST {base}/revisions/{revisionId}/restore` (then publish it) | `universe:write` | 10/min |

Draft body:
```json
{"entries":{"incomeMultiplier":1.0,"rebirthCostMultiplier":1.0,"weekendEventActive":false,
  "economy_droppers":{"pitBox":{"cost":250,"income":4},"windTunnel":{"cost":5000,"income":60}}}}
```
- Set a key to `null` in a PATCH to delete it.
- Send `draftHash` for optimistic concurrency.
- Whether a nested object is accepted as a JSON-typed config is not confirmed; verify on the first write.

Publish body:
```json
{"draftHash":"<from draft response>","message":"Halve pit-box cost for launch weekend","deploymentStrategy":"Immediate"}
```
`deploymentStrategy` is `Immediate` or `GradualRollout` (about 15 minutes).

**Limits.**
- The Open Cloud guide says 100 keys per repository and 256-character key names. The Creator docs say 1,000 active configs. Assume 100.
- So pack big tables (dropper and upgrade cost curves) into a few JSON keys, which allow up to 100,000 characters each.
- Keep every value you might A/B test as its own scalar key.
- Max 100 conditions per game and 20 per key.
- Propagation to live servers is roughly 15 seconds to 5 minutes.

### 2.6 Experiments (A/B tests on config keys)

All endpoints are EXPERIMENTAL. The MCP catalog puts them under `universe:write`. Base path is `/creator-configs-public-api/v1/experimentation/universes/{U}`.

- `GET /experiments`, `POST /experiments`, and `GET`, `PATCH` or `DELETE /experiments/{id}`
- `POST /experiments/{id}:start`, `:schedule` (`{"scheduledStartTime":"…Z"}`) and `:complete` (`{"variantId":"…"}`)
- `GET /experiments/{id}/stats` and `POST /experiments:calculateMde`
- Poll `GET /operations/{operationId}` after every create, update or start.

Create body:
```json
{"name":"RebirthCost","description":"Cheaper rebirth vs control",
 "experimentConfiguration":{"productType":"EXPERIMENT_PRODUCT_TYPE_IN_GAME_CONFIGS",
  "inGameConfigExperimentConfiguration":{"variants":[
   {"variantMeta":{"label":"Control","isBaseline":true,"weight":50}},
   {"variantMeta":{"label":"Cheaper","isBaseline":false,"weight":50},
    "configEntry":{"key":"rebirthCostMultiplier","entryValue":0.8}}]}},
 "exposurePercent":100,"durationSeconds":1209600,
 "universeGoalMetric":"UNIVERSE_EXPERIMENT_METRIC_DAY_7_RETENTION"}
```
- Goal metrics: session time, playtime per user, D1, D7, payer conversion rate, ARPU, ARPPU.
- Experiments run 14 to 60 days, with at most a control and 2 variants.

### 2.7 Analytics read-back

- `POST /analytics-query-api/v1/universes/{U}/metrics` needs `universe.analytics:read`. It is a read but uses POST, so I didn't call it.
- Example body:
  ```json
  {"metric":"EconomyTransactionAmount","granularity":"OneDay","breakdown":["ItemSku"],
   "filter":[{"dimension":"FlowType","values":["Sink"],"operation":"In"}],
   "startTime":"2026-11-01T00:00:00Z","endTime":"2026-11-15T00:00:00Z"}
  ```
- Economy metrics: `EconomyAverageWalletBalance`, `EconomyTransactionAmount`, `EconomyTransactionCount`. Dimensions include CurrencyType, FlowType, TransactionType, ItemSku, CustomField1–3, PayerStatus and IsNewUser.
- Funnels: discover steps with `FunnelUserTotalCount`, then query `FunnelUserChurnRate`.
- Revenue and retention: `DailyRevenue`, `ForwardD1Retention`, `PayingUsersCVR`, `DailyActiveUsers`.
- A response of 202 with `done:false` means poll `GET .../operations/metrics/{id}`.
- llms.txt still says DAU and revenue aren't available by API. This endpoint contradicts that, so trust the endpoint.

## 3. Setup checklist (what the user has to do by hand)

1. **Publish the place.** In Studio: File → Publish to Roblox, then fill in name, description and genre. This creates the universe and makes `game.GameId` non-zero. Keep it unreleased (private) during development.
2. **Allow Studio to use DataStores.** Game Settings → Security → turn on **Enable Studio Access to API Services**. Without it, DataStores fail in Studio and `SaveStore` drops into fallback mode, which saves nothing.
3. **Grant MCP permissions** (Assistant Settings → MCP Permissions, per place). Ask in stages.
   - **A. Read:** "Look at your game" → `universe:read`; "Money & monetization" → `game-pass:read` and `developer-product:read`.
   - **B. Money (sensitive, needs its own clear yes):** `game-pass:write` and `developer-product:write`. These create items that sell for Robux and set their prices.
   - **C. Live ops (sensitive):** "Edit your game" → `universe:write`. It covers config drafts, publish and rollback, experiments and universe settings, but also publishing and server restarts. Optionally `universe.place:write` for place name, description and server size.
   - **D. Optional:** "Look at your game" → `universe.analytics:read`; "Publish & manage assets" → `asset:read`, `asset:write`, `universe.thumbnail:read` and `universe.thumbnail:write`; "Save & load data" → `universe-datastores.objects:read` and `:update`, so `execute_luau` can inspect saves.
4. **Approve an upload directory** under MCP Permissions for icon files, for example `/Users/jmulhall/Documents/paddock-tycoon/assets/monetization`. I must not copy files around this rule.
5. **Re-probe.** After each grant, I re-run the GET probe with that scope.
6. **Selling and account requirements.**
   - Docs list no ID check for creating or selling passes and products in your own game, but the game must be published.
   - Government ID is required only for selling priced Creator Store assets.
   - **Releasing to 16+:** account in good standing and at least 2 days old, an age check (facial estimation or ID), and the first Content Ratings question.
   - **Releasing to all ages:** everything above, plus ID verification if 18+ (facial estimation if under 18), 2FA, either 2 consecutive months of Roblox Plus or Premium or a refundable 1,000 Robux fee, the Kids and Select evaluation, and the full questionnaire with a 9+ or lower rating.
   - At most 5 new games released per day.
   - **DevEx (cash-out):** age 13+, at least 30,000 Earned Robux, verified email, a W-9 or W-8 tax form, and a DevEx portal account. Passes sold for template games with no real visits don't count as Earned Robux.
7. **Creator Dashboard only:** Listed/Shop toggles, Managed Pricing opt-in, pass promotions, localized names and icons, badges, and sales data downloads.
8. **Product names.** Keep pass and product names and icons free of real trademarks (Formula 1, "F1", real team or driver names). That avoids moderation and IP trouble for an original game.

## 4. Luau patterns for the Rojo project

**Problem in the existing `src/server/Services/SaveStore.luau` (fix this before taking any receipts).**
- `write()` reports success even when nothing was saved:
  - when the `UpdateAsync` transform returns `nil` because another server took the lock (`retry` still returns ok);
  - when `usingFallback` is set.
- `ProcessReceipt` would then confirm purchases that were never saved. Track whether the write actually committed:
```lua
local committed = false
local ok = retry("save " .. profile.userId, function()
	committed = false
	(store :: DataStore):UpdateAsync(key(profile.userId), function(old)
		old = old or {}
		if old.lock and old.lock.job ~= jobId then return nil end
		old.data = snapshot; old.lock = if releaseLock then nil else { job = jobId, time = os.time() }
		old.savedAt = os.time(); committed = true
		return old
	end)
	return true
end)
return ok and committed
```
Also, `load()` takes a still-live lock immediately. The comment says it should wait for the other server to save first. That widens the cross-server double-grant window.

### 4.1 Shared catalog (`src/shared/Monetization/Catalog.luau`)
```lua
--!strict
-- IDs come from the Open Cloud create responses. Key them by GameId if you run a staging universe.
local Catalog = {}
Catalog.passes = {
	DoublePrize = { id = 0, perk = "income_x2" },
	AutoCollect = { id = 0, perk = "auto_collect" },
}
Catalog.products = {
	Cash50K  = { id = 0, kind = "cash", amount = 50_000, sku = "Cash50K" },
	PitBoost = { id = 0, kind = "boost", minutes = 15, sku = "PitBoost15" },
}
Catalog.passKeyById, Catalog.productById = {}, {}
for k, p in Catalog.passes do Catalog.passKeyById[p.id] = k end
for k, p in Catalog.products do Catalog.productById[p.id] = p end
return Catalog
```

### 4.2 Receipt handler (`src/server/Services/Receipts.luau`)
- Uses `BindReceiptHandler`. Only one `ProcessReceipt` callback is allowed, and a bound handler takes priority over it.
- It never grants the same purchase twice, because the PurchaseId is recorded in the session-locked profile and saved together with the grant.
```lua
--!strict
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local SaveStore = require(script.Parent.SaveStore)
local Economy = require(script.Parent.Economy)
local Catalog = require(game:GetService("ReplicatedStorage").Shared.Monetization.Catalog)

local NOT_YET, DONE = Enum.ReceiptDecision.NotProcessedYet, Enum.ReceiptDecision.Processed
local inFlight: { [string]: boolean } = {}

local function waitForProfile(player: Player, timeout: number)
	local t0 = os.clock()
	while player.Parent and os.clock() - t0 < timeout do
		local p = SaveStore.get(player); if p then return p end
		task.wait(0.25)
	end
	return nil -- never yield forever: a stuck callback blocks redelivery on rejoin
end

local function handle(receipt): Enum.ReceiptDecision
	local player = Players:GetPlayerByUserId(receipt.PlayerId)
	if not player then return NOT_YET end
	local profile = waitForProfile(player, 30)
	if not profile then return NOT_YET end
	local data = profile.data
	data.receipts = data.receipts or {} -- [PurchaseId] = os.time(); prune entries older than 90 days in the migrator

	if data.receipts[receipt.PurchaseId] then -- granted before; resolve only once it is persisted
		return if SaveStore.save(player.UserId) then DONE else NOT_YET
	end
	if inFlight[receipt.PurchaseId] then return NOT_YET end
	local product = Catalog.productById[receipt.ProductId]
	if not product then warn("[Receipts] unknown product", receipt.ProductId); return NOT_YET end

	inFlight[receipt.PurchaseId] = true
	local ok, err = pcall(Economy.grantProduct, player, profile, product) -- must not yield
	if not ok then inFlight[receipt.PurchaseId] = nil; warn(err); return NOT_YET end
	data.receipts[receipt.PurchaseId] = os.time()
	local saved = SaveStore.save(player.UserId)
	inFlight[receipt.PurchaseId] = nil
	if not saved then return NOT_YET end -- next delivery hits the "granted before" branch
	Economy.logIAP(player, product, receipt) -- analytics only after success
	return DONE
end

MarketplaceService:BindReceiptHandler(Enum.ReceiptType.DeveloperProduct, handle) -- catch-all
```
What the docs guarantee about receipts:
- No time-based retries. Redelivery happens on the buyer's next purchase or next join.
- The handler can run on two servers at once.
- If there is no handler at all, purchases are auto-acknowledged and lost.
- `receipt` contains PurchaseId, PlayerId, ProductId, PlaceIdWherePurchased, CurrencySpent (the price actually paid, including test prices), CurrencyType and ProductPurchaseChannel.
- Never grant from `PromptProductPurchaseFinished`.

### 4.3 Game-pass ownership (server)
```lua
local MarketplaceService = game:GetService("MarketplaceService")
local function setOwned(player: Player, key: string)
	if player:GetAttribute("Pass_" .. key) then return end
	player:SetAttribute("Pass_" .. key, true) -- client UI reads attributes; server applies the perk
end
local function check(player: Player, key: string, id: number, attempt: number?)
	local ok, has = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, id)
	if ok then if has then setOwned(player, key) end
	elseif (attempt or 1) < 4 and player.Parent then task.delay(2 ^ (attempt or 1), check, player, key, id, (attempt or 1) + 1) end
end
game:GetService("Players").PlayerAdded:Connect(function(player)
	for key, pass in Catalog.passes do task.spawn(check, player, key, pass.id) end -- concurrent calls batch automatically
end)
MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, wasPurchased)
	local key = Catalog.passKeyById[passId]
	if wasPurchased and key then check(player, key, passId) end -- server-side value is final; the cache updates on this event
end)
```
- `UserOwnsGamePassAsync` results are cached. The cache refreshes when `PromptGamePassPurchaseFinished` fires.
- An outside purchase made mid-session can take minutes to show up. It always reads true on the player's first join after buying.
- On the client, call `MarketplaceService:PromptGamePassPurchase(Players.LocalPlayer, id)`, but check `UserOwnsGamePassAsync` first.

### 4.4 Client price display (needed for managed pricing and price tests)
```lua
local cache = {}
local function robuxPrice(id: number, infoType: Enum.InfoType): number?
	if cache[id] ~= nil then return cache[id] end
	local ok, info = pcall(MarketplaceService.GetProductInfoAsync, MarketplaceService, id, infoType)
	if ok and info then cache[id] = info.PriceInRobux; return info.PriceInRobux end
	return nil -- show "..." rather than a hard-coded number
end
```
- This must run on the client so players see their personalized price.
- `RankProductsAsync` and `RecommendTopProductsAsync` can order the shop. Call them once at join inside `task.spawn`. They return nothing until the game has had a sale in the last 28 days.

### 4.5 Live tuning wrapper (`src/server/Services/Tuning.luau`)
```lua
local ConfigService = game:GetService("ConfigService")
local DEFAULTS = require(game.ReplicatedStorage.Shared.Tuning.Defaults) -- every key has a safe code default
local Tuning = {}
local snap = nil
do local ok, s = pcall(ConfigService.GetConfigAsync, ConfigService); if ok then snap = s else warn("[Tuning] defaults:", s) end end
local function validate(key, v)
	local d = DEFAULTS[key]
	if typeof(v) ~= typeof(d) then return d end
	if type(v) == "number" and (v ~= v or v <= 0) then return d end -- reject NaN, 0 and negatives for costs/multipliers
	return v
end
function Tuning.get(key: string) return validate(key, if snap then snap:GetValue(key) else nil) end
if snap then
	snap.UpdateAvailable:Connect(function() snap:Refresh() end) -- or refresh between "race weekends"
	-- GetValueChangedSignal(key) -> push to ReplicatedStorage attributes so clients see new costs
end
return Tuning
```
- `ConfigService` is server-only.
- `GetConfigAsync` gives global values and never enrolls anyone in an experiment.
- For experiments, call `GetConfigForPlayerAsync(player)` and wait to call `GetValue` until the player actually reaches the feature. The first `GetValue` enrolls the player, and the assignment sticks.
- In Studio, use `SetTestingValue(key, v)` and `ClearTestingValue`. Staged configs show up in Studio play sessions only.
- Use configs for soft-currency costs, income rates, rebirth curves, event windows and feature flags.
- Don't use configs for Robux prices. Those are set through the Open Cloud PATCH or managed pricing. A config can still choose which product ID the shop features.

### 4.6 Analytics (`src/server/Services/Economy.luau`)
```lua
local AnalyticsService = game:GetService("AnalyticsService")
local F = Enum.AnalyticsCustomFieldKeys
function Economy.applySink(player, profile, amount, sku, category): boolean
	if profile.data.cash < amount then return false end
	profile.data.cash -= amount
	AnalyticsService:LogEconomyEvent(player, Enum.AnalyticsEconomyFlowType.Sink, "Cash", amount,
		profile.data.cash, Enum.AnalyticsEconomyTransactionType.Shop.Name, sku,
		{ [F.CustomField01.Name] = "Category - " .. category, [F.CustomField02.Name] = "Rebirth - " .. tostring(profile.data.rebirths) })
	return true
end
-- Passive dropper income: add it up per player, then flush one Source/Gameplay event every 60 s and on PlayerRemoving.
-- Per-tick logging blows through the 120 + 20*CCU events/minute limit, and anything over is dropped silently.
function Economy.logIAP(player, product, receipt)
	if product.kind ~= "cash" then return end
	AnalyticsService:LogEconomyEvent(player, Enum.AnalyticsEconomyFlowType.Source, "Cash", product.amount,
		SaveStore.get(player).data.cash, Enum.AnalyticsEconomyTransactionType.IAP.Name, product.sku,
		{ [F.CustomField01.Name] = "Channel - " .. receipt.ProductPurchaseChannel.Name })
end
```
**Rules for analytics events**
- Log only on the server, only after the transaction succeeds, with a positive `amount` and the balance *after* the change.
- Studio and client calls do nothing. Events appear only from the published game, in the dashboard's View Events panel. Charts fill in after about 24 hours.

**Limits**
- 10 currencies (for example `Cash` and `RacePoints`), 10 funnels with one reserved for onboarding, 100 custom event names, 3 custom fields, and 8,000 field-value combinations.

**Don't duplicate built-in dashboards**
- Skip custom events for pass sales, product sales, revenue, DAU or retention.
- Economy IAP events are still worth logging: they record what the player received in exchange.

**Onboarding funnel**
- Log with `LogOnboardingFunnelStepEvent`, numbered 1 to N. Example steps: Player Joined, Plot Claimed, First Dropper Bought, First Collect, First Upgrade, First Race Run, First Rebirth.

**Recurring funnel `ShopCheckout`**
- Log with `LogFunnelStepEvent` and a GUID per shop open as the funnel session ID. Steps: Opened Store, Viewed Item, Prompted, Purchase Complete.

### 4.7 Paid random items (any crates or packs)
- If anything random can be bought with Robux, or with currency bought with Robux, you must show every outcome and its numeric odds before purchase, summing to 100%.
- Luck boosts must show the changed odds while they are active.
- Live-tuned drop rates must feed the same odds UI. Validate on the server that they sum to 100%, and fall back to the defaults if not.
- Check `PolicyService:GetPolicyInfoForPlayerAsync(player).ArePaidRandomItemsRestricted`. For restricted players, use one of the documented alternatives, such as direct purchase or blocking the item.
- If trading or gifting exists, check `IsPaidItemTradingAllowed`. Call `MarketplaceService:GetUsersPriceLevelsAsync` at join (don't cache it across sessions) to stop players profiting from regional price differences.

## 5. Testing purchases in Studio
- **Purchases are mocked.** No Robux is charged, and receipt handlers and the PromptFinished events fire.
- **Mocks skip the ownership check.** They don't confirm the pass or product belongs to this game, so an ID from another game will appear to work in Studio. Check IDs against the Open Cloud list call before publishing.
- **Receipts need saving to work.** That requires a published place plus Enable Studio Access to API Services.
  - Without them `SaveStore` falls back and `write()` returns true. Add `if profile.usingFallback and not RunService:IsStudio() then return NOT_YET end`.
- **Analytics doesn't fire in Studio.** Verify in the published game.
- **Configs:** use a server-context playtest with staged values or `SetTestingValue`.
- **Cross-server double-grant races can't be reproduced in Studio.** Rely on the PurchaseId and session-lock design.
- **Don't use a playtest to get around a blocked MCP permission** (per `rbx-permissions`).

## 6. Design questions for the user (work can continue without answers)
1. **Pass list.** Proposed: Double Prize Money, Auto-Collect, VIP Paddock/garage slots, Fast Pit Crew.
2. **Product list.** Proposed: progression-scaled cash packs, a 15-minute timed income boost, and skip-build-timer.
3. **Random rewards?** Will there be paid crates or "car part packs"? If so, the odds-disclosure rules above apply.
4. **Trading or gifting?** If so, the price-level guard applies.
5. **Pricing.** Starting Robux price points, and whether to keep managed pricing on (the default).
6. **Ownership.** User-owned or group-owned game? This changes the asset `creationContext`.
7. **Staging universe.** Is a separate one wanted? Configs can be copied across with Studio's Publish As, but product and pass IDs differ per universe.

Sources: create.roblox.com docs pages listed in section 0, plus [DevForum: External API to Roblox - Developer Products](https://devforum.roblox.com/t/external-api-to-roblox-developer-products/4618120) for the products-can't-be-deleted note.