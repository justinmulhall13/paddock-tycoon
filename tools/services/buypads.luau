--!nocheck
-- When a buy pad fires, in Services/BuyPads: the REAL poll, padUnder and tryBuy (reached through
-- a test hook) with the real Catalog and Format, and stand-ins for Plots, PlayerData, Purchases,
-- Progress, Shop, MarketplaceService and Net. Pads are placed by hand in the plot's pad state (the
-- layout itself is tools/test_progress and tools/test_trackside_pads). From the repo root
-- (tools/test_services.sh runs every service test):
--
--   luau tools/services/buypads.luau -a "$(cat src/server/Services/BuyPads.luau)"
--
-- Checks that a pad buys when the owner walks onto it, and only then:
--   * driving onto a pad and getting out on it does not buy; walking off and back on does
--   * standing still on a pad, or hopping on it, buys once
--   * over a pad in a flyer above the buy height, or dead on it: no buy
--   * Purchases answering "Slow down": bought on the next poll without stepping off
--   * short of cash: "Need $x more" (Bad); the Sky Shuttle (a luxury item): its price and the cash
--     so far (Info), never "Need" (a Bad toast offers a cash pack)
--   * a locked vehicle pad: says what it needs, no purchase attempt
--   * a Robux pad: one purchase prompt per step on, none while seated
-- Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Vector3 = require("../lib/rbxshim").Vector3
local Catalog = require("../../src/shared/Config/Catalog")
local Format = require("../../src/shared/Util/Format")

local USAGE = 'luau tools/services/buypads.luau -a "$(cat src/server/Services/BuyPads.luau)"'
local HOOK = "BuyPads.__t = { states = states, poll = poll, MAX_BUY_HEIGHT = MAX_BUY_HEIGHT }"
local source = SvcLoad.source((...), "BuyPads", USAGE, HOOK)
local C = SvcLoad.checker("buypads")
local check = C.check

local sched = SvcLoad.sched()
local net = SvcLoad.fakeNet()
local PD = SvcLoad.fakePlayerData(sched, { cash = 0, owned = {}, rebirths = 0 })

-- Purchases.buy: records each call and gives the next queued answer (default: bought)
local buys = {}
local answers = {}
local Purchases = {
	buy = function(player, itemId)
		table.insert(buys, { player = player, itemId = itemId })
		local a = table.remove(answers, 1)
		if a then
			return a[1], a[2]
		end
		return true, nil
	end,
}

local prompts = {}
local market = {
	PromptGamePassPurchase = function(_, player, id)
		table.insert(prompts, { player = player, id = id })
	end,
	PromptProductPurchase = function(_, player, id)
		table.insert(prompts, { player = player, id = id })
	end,
}

local plot = { index = 1, owner = nil }
local stubs = {
	["Shared.Config.Catalog"] = Catalog,
	["Shared.Config.GarageSlots"] = {},
	["Shared.Config.Land"] = {},
	["Shared.Config.Progress"] = {
		available = function()
			return false, "Requires the test car"
		end,
	},
	["Shared.Config.Shop"] = {
		PassByKey = { CashX2 = { id = 4242, name = "2X Cash", price = 199 } },
		ProductByKey = {},
	},
	["Shared.Config.Vehicles"] = {},
	["Shared.Util.Format"] = Format,
	["Shared.Util.Geometry"] = {},
	["Shared.Net.Net"] = net,
	[".Build.Builder"] = {},
	["Services.PlayerData"] = PD,
	["Services.Plots"] = {
		list = { plot },
		toLocal = function(_, pos)
			return pos -- the plot's origin is the world origin here
		end,
	},
	["Services.Purchases"] = Purchases,
}
local font = {
	fromEnum = function()
		return {}
	end,
	new = function()
		return {}
	end,
}
local color3 = {
	fromRGB = function(r, g, b)
		return { r, g, b }
	end,
	new = function(r, g, b)
		return { r, g, b }
	end,
}
local BuyPads = SvcLoad.load(source, "BuyPads", {
	sched = sched,
	stubs = stubs,
	services = { CollectionService = {}, MarketplaceService = market, TextService = {} },
	globals = { Font = font, Color3 = color3 },
})
local T = BuyPads.__t
assert(T and T.states and T.poll and T.MAX_BUY_HEIGHT, "BuyPads test hook missing")

-- an everyday item and the Sky Shuttle (the luxury one)
local ITEM, LUX
for _, it in Catalog.Items do
	if it.luxury then
		LUX = LUX or it
	elseif not ITEM and it.price > 1000 then
		ITEM = it
	end
end
assert(ITEM and LUX, "Catalog: need a priced item and a luxury item")

-- pads: the item at x 0, the Sky Shuttle at x 20, a locked vehicle at x 40, a Robux pad at x 60
-- (floors at y 0, the Robux floor at y 2)
local LOCKED_ID = "v_Locked"
local st = {
	pads = {
		[ITEM.id] = { itemId = ITEM.id, cost = ITEM.price, at = { x = 0, y = 0, z = 0 } },
		[LUX.id] = { itemId = LUX.id, cost = LUX.price, at = { x = 20, y = 0, z = 0 } },
		[LOCKED_ID] = { itemId = LOCKED_ID, cost = 1, at = { x = 40, y = 0, z = 0 }, lock = "REQUIRES THE TEST CAR" },
	},
	robux = { [1] = { offer = { kind = "Pass", key = "CashX2", title = "2X CASH", sub = "FOREVER" }, at = { x = 60, y = 2, z = 0 } } },
	standing = nil,
	queued = false,
}
T.states[plot.index] = st

local root = { Position = Vector3.new(-30, 3, 0) }
local hum = { Health = 100, SeatPart = nil }
local owner = {
	UserId = 1,
	Name = "Owner",
	Parent = true,
	Character = {
		FindFirstChild = function(_, name)
			return if name == "HumanoidRootPart" then root else nil
		end,
		FindFirstChildOfClass = function(_, class)
			return if class == "Humanoid" then hum else nil
		end,
	},
}
plot.owner = owner
local s = PD.join(owner, { cash = 0, owned = {} })

-- move the root (the poll reads it every 0.12 s) and run one poll
local function at(x, y)
	root.Position = Vector3.new(x, y or 3, 0)
	T.poll()
end
local function away()
	at(-30)
end
local function bought()
	return #buys
end
local function toasts(kind)
	local out = {}
	for _, e in net.of("Notify", owner) do
		if kind == nil or e.args[2] == kind then
			table.insert(out, e.args[1])
		end
	end
	return out
end
local function wait()
	sched.advance(2) -- past the toast gap
end

-- drive onto the pad, get out on it: no buy; walk off and back on: one buy
do
	hum.SeatPart = { Name = "DriveSeat" }
	at(0)
	at(0.5)
	check(bought() == 0, "driving onto a pad bought it")
	hum.SeatPart = nil
	at(0.5)
	at(1)
	check(bought() == 0, "getting out of a car on a pad bought it")
	away()
	at(0)
	check(bought() == 1 and buys[1].itemId == ITEM.id, "walking back onto the pad: %d buys, wanted 1", bought())
	-- standing still and hopping on the pad: still the one buy
	at(0)
	at(0.3, 9)
	at(0, 3)
	check(bought() == 1, "standing or hopping on a pad bought it again (%d buys)", bought())
	away()
end

-- over a pad in a flyer, above the buy height: no buy
do
	at(0, T.MAX_BUY_HEIGHT + 3)
	check(bought() == 1, "flying over a pad bought it")
	away()
	at(0, T.MAX_BUY_HEIGHT - 1) -- just under it: a jump off a ledge still buys
	check(bought() == 2, "on a pad just under the buy height: no buy")
	away()
end

-- dead on a pad: no buy
do
	hum.Health = 0
	at(0)
	check(bought() == 2, "a dead character bought a pad")
	hum.Health = 100
	away()
end

-- "Slow down": bought on the next poll without stepping off
do
	table.insert(answers, { false, "Slow down" })
	at(0)
	check(bought() == 3, "slow down: no first try")
	check(#toasts() == 0, "slow down: toasted %s", tostring(toasts()[1]))
	at(0)
	check(bought() == 4, "slow down: no retry on the next poll")
	at(0)
	check(bought() == 4, "slow down: retried after the buy went through")
	away()
end

-- short of cash: "Need $x more" for an everyday item
do
	wait()
	s.data.cash = ITEM.price - 500
	table.insert(answers, { false, "Not enough cash" })
	at(0)
	local bad = toasts("Bad")
	check(#bad == 1 and string.find(bad[1], "Need " .. Format.cash(500) .. " more", 1, true) ~= nil, "short of cash: toast %s", tostring(bad[#bad]))
	away()
end

-- the Sky Shuttle short of cash: its price and the cash so far, never "Need"
do
	wait()
	s.data.cash = 2500000
	local before = #toasts("Bad")
	table.insert(answers, { false, "Not enough cash" })
	at(20)
	check(buys[#buys].itemId == LUX.id, "Sky Shuttle pad: no purchase attempt")
	local info = toasts("Info")
	local want = ("The %s costs $%s. You have %s so far."):format(LUX.name, Format.commas(LUX.price), Format.cash(2500000))
	check(info[#info] == want, "Sky Shuttle: toast %s, wanted %s", tostring(info[#info]), want)
	check(#toasts("Bad") == before, "Sky Shuttle: a Bad toast (offers a cash pack): %s", tostring(toasts("Bad")[#toasts("Bad")]))
	for _, t in toasts() do
		check(not string.find(t, "Need", 1, true) or not string.find(t, LUX.name, 1, true), "Sky Shuttle: a 'Need' toast: %s", t)
	end
	away()
end

-- a locked vehicle pad: says what it needs, never tries to buy
do
	wait()
	local n = bought()
	at(40)
	check(bought() == n, "locked pad: tried to buy")
	local info = toasts("Info")
	check(info[#info] ~= nil and string.find(info[#info], "is locked", 1, true) ~= nil, "locked pad: toast %s", tostring(info[#info]))
	away()
end

-- a Robux pad: one prompt per step on, none while seated
do
	wait()
	hum.SeatPart = { Name = "DriveSeat" }
	at(60, 5)
	check(#prompts == 0, "Robux pad: prompted a seated player")
	hum.SeatPart = nil
	away()
	sched.advance(4) -- past the prompt gap
	at(60, 5)
	at(60, 5)
	check(#prompts == 1 and prompts[1].id == 4242, "Robux pad: %d prompts, wanted 1", #prompts)
	away()
end

-- a pad nobody owns: polls with no owner do nothing
do
	plot.owner = nil
	local n = bought()
	at(0)
	check(bought() == n and st.standing == nil, "unowned plot: bought or kept a standing pad")
	plot.owner = owner
end

check(#sched.errors == 0, "%d task errors: %s", #sched.errors, tostring(sched.errors[1]))
C.finish()
