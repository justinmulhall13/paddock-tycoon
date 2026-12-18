--!nocheck
-- Player reports: the REAL Services/Feedback with the real Util/FeedbackRules, and stand-ins for
-- Net, PlayerData, Plots, Admins, the DataStores and TextService. From the repo root
-- (tools/test_services.sh runs it):
--
--   luau tools/services/feedback.luau -a "$(cat src/server/Services/Feedback.luau)"
--
-- Checks: a valid report is saved once under r_<time>_<userId> in Feedback1 with its context
-- (kind, cleaned text, user, name, time, place version, server, platform, team, plot, cash,
-- season) and the author's user id attached, and indexed in Feedback1Index (key -> time); bad
-- kinds, short text and wrong types are refused and nothing is written; one a minute, ten a UTC
-- day; a second request while one is saving is refused; a DataStore that keeps failing is tried 3
-- times, answers with the Studio message in Studio and the plain one live, and does not use up
-- the minute; the text is filtered at send time as its author (broadcast string) and stored as
-- `filtered`, and a filter failure still saves the report without it; the owner's list: only
-- admins, newest first, 30 a page, OLDER, each row the stored filtered text with no filtering at
-- read time, an old report without one filtered for the owner (author -> owner) when listed, or
-- "(could not filter)". Errors (exit status 1) on any failure.
local SvcLoad = require("../lib/svcload")
local Rules = require("../../src/shared/Util/FeedbackRules")

local USAGE = 'luau tools/services/feedback.luau -a "$(cat src/server/Services/Feedback.luau)"'
local source = SvcLoad.source((...), "Feedback", USAGE)
local C = SvcLoad.checker("feedback")
local check = C.check

local OWNER = 11997307865

local function makePlayer(userId, name)
	return { UserId = userId, Name = name, DisplayName = name .. " Display" }
end

-- DataStores: `fail` makes every call error; `slow` makes SetAsync take a second.
local function fakeStores(sched, opts)
	opts = opts or {}
	local D = { values = {}, userIds = {}, index = {}, sets = 0, gets = 0, fail = false, slow = false, getStoreFails = opts.getStoreFails }
	local store = {}
	function store.SetAsync(_, key, value, userIds)
		D.sets += 1
		if D.slow then
			sched.task.wait(1)
		end
		if D.fail then
			error("StudioAccessToApisNotAllowed")
		end
		D.values[key] = value
		D.userIds[key] = userIds
		return "v1"
	end
	function store.GetAsync(_, key)
		D.gets += 1
		if D.slow then
			sched.task.wait(0.5)
		end
		if D.fail then
			error("502: busy")
		end
		return D.values[key]
	end
	local index = {}
	function index.SetAsync(_, key, value)
		if D.fail then
			error("502: busy")
		end
		D.index[key] = value
	end
	function index.GetSortedAsync(_, ascending, pageSize)
		if D.fail then
			error("502: busy")
		end
		local list = {}
		for k, v in D.index do
			table.insert(list, { key = k, value = v })
		end
		table.sort(list, function(a, b)
			if a.value ~= b.value then
				return if ascending then a.value < b.value else a.value > b.value
			end
			return a.key > b.key
		end)
		local pages = { at = 0 }
		local function page()
			local out = {}
			for i = pages.at + 1, math.min(#list, pages.at + pageSize) do
				table.insert(out, list[i])
			end
			return out
		end
		pages.IsFinished = #list <= pageSize
		function pages.GetCurrentPage(_)
			return page()
		end
		function pages.AdvanceToNextPageAsync(_)
			pages.at += pageSize
			pages.IsFinished = pages.at + pageSize >= #list
		end
		return pages
	end
	D.service = {
		GetDataStore = function(_, name)
			if D.getStoreFails then
				error("You must publish this place to the web to access DataStore.")
			end
			D.storeName = name
			return store
		end,
		GetOrderedDataStore = function(_, name)
			D.indexName = name
			return index
		end,
	}
	return D
end

-- TextService: "[for <viewer>] text" or "[for all] text"; a text containing "BREAK" fails to filter,
-- and so does every text while filterDown is set.
local filterDown = false
local filterCalls = {}
local textService = {
	FilterStringAsync = function(_, text, fromUserId, _context)
		table.insert(filterCalls, fromUserId)
		if filterDown or string.find(text, "BREAK", 1, true) then
			error("filter down")
		end
		return {
			GetNonChatStringForUserAsync = function(_, viewer)
				return ("[for %d] %s"):format(viewer, text)
			end,
			GetNonChatStringForBroadcastAsync = function(_)
				return "[for all] " .. text
			end,
		}
	end,
}

local function setup(opts)
	opts = opts or {}
	local sched = SvcLoad.sched()
	local net = SvcLoad.fakeNet()
	local PD = SvcLoad.fakePlayerData(sched, { cash = 0, rebirths = 0 })
	local D = fakeStores(sched, opts)
	local plots = {}
	local warnings = {}
	local studio = opts.studio == true
	local Feedback = SvcLoad.load(source, "Feedback", {
		sched = sched,
		quiet = true,
		warnings = warnings,
		stubs = {
			["Shared.Config.Admins"] = {
				is = function(p)
					return p.UserId == OWNER
				end,
			},
			["Shared.Net.Net"] = net,
			["Shared.Util.FeedbackRules"] = Rules,
			["Services.PlayerData"] = PD,
			["Services.Plots"] = {
				of = function(p)
					return plots[p]
				end,
			},
		},
		services = {
			DataStoreService = D.service,
			TextService = textService,
			RunService = {
				IsStudio = function()
					return studio
				end,
			},
		},
		game = { PlaceVersion = 42, JobId = "job-1" },
		globals = { print = function() end },
	})
	Feedback.init()
	local invoke = net.funcs.SendFeedback.OnServerInvoke
	local function send(p, kind, text, platform)
		return sched.run(invoke, p, kind, text, platform)
	end
	return { sched = sched, D = D, PD = PD, plots = plots, Feedback = Feedback, send = send, invoke = invoke, warnings = warnings }
end

local function count(t)
	local n = 0
	for _ in t do
		n += 1
	end
	return n
end

------------------------------------------------------------------------------------------------
-- 1. A good report, and its context

do
	local T = setup()
	local p = makePlayer(501, "Racer")
	T.PD.join(p, { cash = 1234.7, rebirths = 2 })
	T.plots[p] = { index = 3, team = { id = "Red" } }
	table.clear(filterCalls)
	local ok, msg = T.send(p, "Bug", "  The car\0 falls through the bridge.  ", "Touch")
	check(ok == true, "a good report is saved (%s)", tostring(msg))
	check(msg == "Thanks! Your report was sent. The developer reads every one.", "the thanks message (%s)", tostring(msg))
	check(T.D.storeName == "Feedback1" and T.D.indexName == "Feedback1Index", "stores Feedback1 and Feedback1Index")
	local key = ("r_%d_%d"):format(T.sched.os.time(), 501)
	local v = T.D.values[key]
	check(v ~= nil and count(T.D.values) == 1, "saved once under %s", key)
	if v then
		check(v.kind == "Bug" and v.text == "The car falls through the bridge.", "kind and cleaned text (%s)", tostring(v.text))
		check(v.filtered == "[for all] The car falls through the bridge.", "filtered at send time for everyone (%s)", tostring(v.filtered))
		check(#filterCalls == 1 and filterCalls[1] == 501, "filtered as its author")
		check(v.userId == 501 and v.name == "Racer" and v.displayName == "Racer Display", "who")
		check(v.time == T.sched.os.time() and v.placeVersion == 42 and v.jobId == "job-1", "when and where")
		check(v.platform == "Touch", "platform")
		check(v.team == "Red" and v.plot == 3, "team and plot")
		check(v.cash == 1234 and v.season == 3, "cash and season (%s, %s)", tostring(v.cash), tostring(v.season))
	end
	check(T.D.userIds[key] and T.D.userIds[key][1] == 501, "the author's user id is attached")
	check(T.D.index[key] == T.sched.os.time(), "indexed by time")

	-- a minute apart
	local ok2, msg2 = T.send(p, "Suggestion", "Add more tracks please!", "Touch")
	check(not ok2 and string.find(msg2, "wait 60 seconds", 1, true) ~= nil, "a second report at once waits (%s)", tostring(msg2))
	T.sched.advance(30)
	local _, msg3 = T.send(p, "Suggestion", "Add more tracks please!", "Touch")
	check(string.find(msg3, "wait 30 seconds", 1, true) ~= nil, "30 s later: 30 seconds (%s)", tostring(msg3))
	T.sched.advance(30)
	local ok4 = T.send(p, "Suggestion", "Add more tracks please!", "Gamepad")
	check(ok4 == true, "a minute later it goes")
	check(count(T.D.values) == 2, "two saved")

	-- refusals write nothing
	local before = T.D.sets
	T.sched.advance(61)
	for _, case in {
		{ "Other", "Long enough text here", "Touch" },
		{ "Bug", "short", "Touch" },
		{ "Bug", 12345678901, "Touch" },
		{ nil, "Long enough text here", "Touch" },
		{ "Bug", string.rep("x", 501), "Touch" },
	} do
		local okBad = T.send(p, case[1], case[2], case[3])
		check(okBad == false, "refused: %s / %s", tostring(case[1]), tostring(case[2]))
	end
	check(T.D.sets == before, "refusals write nothing")
	local okPlat = T.send(p, "Bug", "Weird platform but fine", "Xbox")
	check(okPlat == true, "an unknown platform is stored as Keyboard, not refused")

	-- ten a UTC day
	local q = makePlayer(502, "Busy")
	local sent = 0
	for _ = 1, 12 do
		T.sched.advance(61)
		if T.send(q, "Bug", "Another report text", "Keyboard") then
			sent += 1
		end
	end
	local day0 = Rules.utcDay(T.sched.os.time())
	check(sent == 10, "ten a day (%d)", sent)
	local _, whyDay = T.send(q, "Bug", "Another report text", "Keyboard")
	check(string.find(whyDay or "", "most reports for today", 1, true) ~= nil, "the day limit says so")
	T.sched.advance((day0 + 1) * 86400 - T.sched.os.time())
	check(T.send(q, "Bug", "Another report text", "Keyboard") == true, "next UTC day it goes again")
	check(q.UserId == 502 and T.PD.get(q) == nil, "no session: still saved, without cash or season")
end

------------------------------------------------------------------------------------------------
-- 2. One at a time per player

do
	local T = setup()
	T.D.slow = true
	local p = makePlayer(601, "Quick")
	local first = T.sched.start(T.invoke, p, "Bug", "The first report text", "Touch")
	local ok2, msg2 = T.sched.run(T.invoke, p, "Bug", "The second report text", "Touch")
	check(not ok2 and msg2 == "Still sending your last report.", "a second request while saving (%s)", tostring(msg2))
	T.sched.advance(2)
	check(first.done and first.result[1] == true, "the first one finished")
	check(count(T.D.values) == 1, "one saved")
end

------------------------------------------------------------------------------------------------
-- 3. DataStore failures

do
	local T = setup({ studio = true })
	T.D.fail = true
	local p = makePlayer(701, "Studio")
	local ok, msg = T.send(p, "Bug", "Testing in Studio here", "Keyboard")
	check(not ok and string.find(msg, "Studio Access to API Services", 1, true) ~= nil, "Studio message (%s)", tostring(msg))
	check(T.D.sets == 3, "tried 3 times (%d)", T.D.sets)
	T.D.fail = false
	local ok2, msg2 = T.send(p, "Bug", "Testing in Studio here", "Keyboard")
	check(ok2 == true, "a failed save does not use up the minute (%s)", tostring(msg2))

	local L = setup()
	L.D.fail = true
	local _, live = L.send(makePlayer(702, "Live"), "Suggestion", "A live server suggestion", "Touch")
	check(live == "The report could not be sent right now. Please try again in a minute.", "live message (%s)", tostring(live))

	local G = setup({ getStoreFails = true })
	local okG, msgG = G.send(makePlayer(703, "Unpublished"), "Bug", "No DataStores at all here", "Touch")
	check(not okG and msgG == "The report could not be sent right now. Please try again in a minute.", "no DataStores: refused (%s)", tostring(msgG))
end

------------------------------------------------------------------------------------------------
-- 4. The owner's list

do
	local T = setup()
	local owner = makePlayer(OWNER, "Owner")
	local stranger = makePlayer(801, "Nosy")
	local okN, msgN = T.sched.run(T.Feedback.list, stranger, "first")
	check(not okN and msgN == "Not allowed", "only admins")
	local okE, msgE, rowsE = T.sched.run(T.Feedback.list, owner, "first")
	check(okE and msgE == "No reports yet" and rowsE and #rowsE == 0, "empty list (%s)", tostring(msgE))

	-- 35 reports from 35 players, a minute apart; one does not filter
	for i = 1, 35 do
		T.sched.advance(61)
		local text = if i == 20 then "Please BREAK the filter" else ("Report number %d here"):format(i)
		check(T.send(makePlayer(1000 + i, "P" .. i), if i % 2 == 0 then "Suggestion" else "Bug", text, "Touch") == true, "report %d saved", i)
	end
	local broke
	for _, v in T.D.values do
		if v.userId == 1020 then
			broke = v
		end
	end
	check(broke and broke.filtered == nil, "a failed filter at send: still saved, without a filtered text")
	T.sched.advance(600)
	table.clear(filterCalls)
	local ok, msg, rows = T.sched.run(T.Feedback.list, owner, "first")
	check(ok == true and rows and #rows == 30, "a page of 30 (%s)", tostring(msg))
	if rows and #rows == 30 then
		check(rows[1].name == "P35" and rows[30].name == "P6", "newest first (%s .. %s)", rows[1].name, rows[30].name)
		check(rows[1].text == "[for all] Report number 35 here", "the text filtered at send time (%s)", rows[1].text)
		check(rows[1].kind == "Bug" and rows[2].kind == "Suggestion", "kinds")
		check(rows[1].age == "10 minutes ago", "age (%s)", rows[1].age)
		check(rows[1].platform == "Touch", "platform")
		local broken
		for _, r in rows do
			if r.name == "P20" then
				broken = r
			end
		end
		check(broken and broken.text == "(could not filter)", "no filtered text and a failed filter now: (could not filter)")
	end
	check(#filterCalls == 1 and filterCalls[1] == 1020, "only the report without a filtered text is filtered when listed (%d)", #filterCalls)
	check(T.D.gets == 0, "the reports this server saved are read from memory")
	local ok2, msg2, rows2 = T.sched.run(T.Feedback.list, owner, "older")
	check(ok2 and rows2 and #rows2 == 5 and rows2[1].name == "P5" and rows2[5].name == "P1", "OLDER: the last 5 (%s)", tostring(msg2))
	check(string.find(msg2, "the oldest", 1, true) ~= nil, "the last page says so (%s)", tostring(msg2))
	local ok3, msg3 = T.sched.run(T.Feedback.list, owner, "older")
	check(not ok3 and msg3 == "No older reports", "nothing older")

	-- a fresh server reads them from the store
	local F = setup()
	F.D.values, F.D.index = T.D.values, T.D.index
	F.D.slow = true -- each read yields: the rows are read side by side, then listed in order
	local t0 = F.sched.now
	local okF, _, rowsF = F.sched.run(F.Feedback.list, owner, "first")
	check(okF and rowsF and #rowsF == 30 and F.D.gets == 30, "another server reads them (%d reads)", F.D.gets)
	check(rowsF and rowsF[1] and rowsF[1].name == "P35" and rowsF[30].name == "P6", "in order after parallel reads")
	check(F.sched.now - t0 < 1, "read side by side, not one after another (%.1f s)", F.sched.now - t0)

	-- an old report (saved before the send-time filter) is filtered for the owner when listed;
	-- with the filter down (its author long gone) the stored text still shows, the old one cannot
	local O = setup()
	local now = O.sched.os.time()
	O.D.values.r_old = { kind = "Bug", text = "An old report text", userId = 1500, name = "Old", time = now - 60, platform = "Touch" }
	O.D.index.r_old = now - 60
	O.D.values.r_new = { kind = "Bug", text = "A new report text", filtered = "[for all] A new report text", userId = 1501, name = "New", time = now - 30, platform = "Touch" }
	O.D.index.r_new = now - 30
	table.clear(filterCalls)
	local okO, _, rowsO = O.sched.run(O.Feedback.list, owner, "first")
	check(okO and rowsO and #rowsO == 2, "old and new listed")
	if rowsO and #rowsO == 2 then
		check(rowsO[1].text == "[for all] A new report text", "new: the stored filtered text (%s)", rowsO[1].text)
		check(rowsO[2].text == ("[for %d] An old report text"):format(OWNER), "old: filtered for the owner now (%s)", rowsO[2].text)
	end
	check(#filterCalls == 1 and filterCalls[1] == 1500, "only the old one filtered at read time")
	filterDown = true
	local D2 = setup()
	D2.D.values, D2.D.index = O.D.values, O.D.index
	local _, _, rowsD = D2.sched.run(D2.Feedback.list, owner, "first")
	check(rowsD and rowsD[1] and rowsD[1].text == "[for all] A new report text", "filter down: the stored text still shows")
	check(rowsD and rowsD[2] and rowsD[2].text == "(could not filter)", "filter down: the old one cannot be filtered")
	filterDown = false
end

C.finish()
