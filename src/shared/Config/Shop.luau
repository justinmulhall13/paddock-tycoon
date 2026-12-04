--!strict
-- Robux shop. Ids are 0 until the place is published and the passes/products are created
-- (Open Cloud or Creator Dashboard). The UI always shows the live price from
-- MarketplaceService:GetProductInfoAsync; `price` is the intended launch price, shown only as a
-- fallback when the live lookup fails (e.g. in an unpublished Studio place).

export type Pass = {
	key: string,
	id: number,
	name: string,
	price: number,
	desc: string,
	icon: string, -- UI glyph key
}

export type Product = {
	key: string,
	id: number,
	name: string,
	price: number,
	desc: string,
	kind: string, -- "IncomeMinutes" | "Boost" | "RaceBoost" | "SeasonFee" | "StreakSave" | "StarterPack"
	amount: number, -- minutes of income / boost minutes / race prize multiplier / unused
	icon: string,
	cashFloor: number?, -- StarterPack: the least cash it pays, however early in the game
	boostMinutes: number?, -- StarterPack: minutes of 2x cash on top of the cash
}

local Shop = {}

Shop.Passes = {
	{ key = "FlyingCar", id = 2108238815, name = "Aero-Formula", price = 999, icon = "Wing", desc = "A Grand Prix car that flies. Lift off anywhere on the map, fly over the Grand Prix circuit and land on your own track. Earns like your best car." },
	{ key = "CashX2", id = 2111330788, name = "2X Cash", price = 299, icon = "X2", desc = "Double cash from every lap, race and AI driver. Forever." },
	{ key = "VIP", id = 2109066012, name = "VIP Paddock Pass", price = 399, icon = "Crown", desc = "+20% cash from every lap, race and AI driver. Forever." },
	{ key = "Hypercar", id = 2109060013, name = "Apex Hypercar", price = 499, icon = "Car", desc = "The fastest car in the game: 320 km/h, the most grip and four-wheel steering that turns it like a kart. Earns like your best car." },
	-- (Auto-Collect Vault was retired with the Team Vault on 2026-11-22: AI drivers pay straight
	-- into cash now. It was never published, so no one owns it.)
	{ key = "PitWall", id = 2107680955, name = "Pit Wall Pass", price = 149, icon = "Flag", desc = "+50% cash from every Grand Prix you race." },
	{ key = "GoldLivery", id = 2110892850, name = "Gold Livery", price = 149, icon = "Paint", desc = "Chrome-gold paint for every car you own." },
	{ key = "NeonTrails", id = 2108952043, name = "Neon Trails", price = 99, icon = "Spark", desc = "Team-colour light trails behind your car and your shoes." },
	{ key = "TurboShoes", id = 2109797729, name = "Turbo Shoes", price = 49, icon = "Shoe", desc = "+25% running speed on foot." },
} :: { Pass }

Shop.Products = {
	{ key = "Income10", id = 3739524504, name = "Sponsor Bonus", price = 29, kind = "IncomeMinutes", amount = 10, icon = "Cash", desc = "10 minutes of your current income, right now." },
	{ key = "Income60", id = 3739524510, name = "Title Sponsor", price = 149, kind = "IncomeMinutes", amount = 60, icon = "Cash", desc = "1 hour of your current income, right now." },
	{ key = "Income360", id = 3739524516, name = "Factory Deal", price = 599, kind = "IncomeMinutes", amount = 360, icon = "Cash", desc = "6 hours of your current income, right now." },
	{ key = "Boost15", id = 3739524524, name = "2X Boost (15 minutes)", price = 49, kind = "Boost", amount = 15, icon = "X2", desc = "Double cash for 15 minutes. Stacks with 2X Cash." },
	{ key = "Boost60", id = 3739524532, name = "2X Boost (1 hour)", price = 129, kind = "Boost", amount = 60, icon = "X2", desc = "Double cash for 1 hour. Stacks with 2X Cash." },
	{ key = "RaceDay", id = 3739524540, name = "Race Day Bonus", price = 99, kind = "RaceBoost", amount = 3, icon = "Flag", desc = "Triple the prize of your next Grand Prix." },
	{ key = "SeasonFee", id = 3739524547, name = "Pay the Season Fee", price = 299, kind = "SeasonFee", amount = 0, icon = "Trophy", desc = "Cover the New Season fee once your plot is complete." },
	{ key = "StreakSave", id = 3739524555, name = "Save My Streak", price = 49, kind = "StreakSave", amount = 0, icon = "Flame", desc = "Keep your daily streak after a missed day." },
	-- Timed offer (client Offers.luau): sold only while its in-session countdown runs.
	{ key = "StarterPack", id = 3739524562, name = "Starter Pack", price = 99, kind = "StarterPack", amount = 30, cashFloor = 2500, boostMinutes = 30, icon = "Gift", desc = "30 minutes of your income (at least $2,500) plus 2X cash for 30 minutes." },
} :: { Product }

Shop.PassByKey = {} :: { [string]: Pass }
for _, p in Shop.Passes do
	Shop.PassByKey[p.key] = p
end
Shop.ProductByKey = {} :: { [string]: Product }
Shop.ProductById = {} :: { [number]: Product }
for _, p in Shop.Products do
	Shop.ProductByKey[p.key] = p
	if p.id ~= 0 then
		Shop.ProductById[p.id] = p
	end
end

Shop.TURBO_SHOES_MULT = 1.25
Shop.PIT_WALL_PRIZE_MULT = 1.5

return Shop
