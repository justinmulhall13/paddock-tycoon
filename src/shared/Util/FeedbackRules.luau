--!strict
-- The rules for player reports (the FEEDBACK panel, UI/Feedback; saved by Services/Feedback).
-- Pure: no Roblox services, so tools/test_feedback.luau runs it with plain luau. The server is
-- the judge: the client uses the same numbers for its counter and SEND button, nothing more.
--
--   FeedbackRules.clean(text): string?            nil when it is not a string or not valid UTF-8;
--                                                 control characters out, trimmed
--   FeedbackRules.validate(kind, text, platform)  (ok, cleaned text or the refusal, platform)
--   FeedbackRules.length(text): number            characters (UTF-8), as the counter shows them
--   FeedbackRules.limiter(): Limiter              per-user rate limit (one a minute, ten a UTC day)
--   FeedbackRules.check(limiter, userId, now)     (ok, refusal?) before saving
--   FeedbackRules.record(limiter, userId, now)    after a report is saved
--   FeedbackRules.ageText(seconds): string        "5 minutes ago", for the owner's REPORTS list
local FeedbackRules = {}

FeedbackRules.KINDS = { Bug = true, Suggestion = true } :: { [string]: boolean }
FeedbackRules.PLATFORMS = { Touch = true, Gamepad = true, Keyboard = true } :: { [string]: boolean }
FeedbackRules.MIN_LEN = 10 -- characters after cleaning
FeedbackRules.MAX_LEN = 500
FeedbackRules.GAP = 60 -- seconds between two reports from one player
FeedbackRules.PER_DAY = 10 -- reports per player per UTC day
FeedbackRules.MAX_BYTES = 4000 -- anything longer is refused before it is even read

-- Invisible characters that reorder or hide text: C1 controls, zero-width characters, the
-- bidirectional overrides and isolates, the byte order mark.
local function invisible(c: number): boolean
	return (c >= 0x80 and c <= 0x9F)
		or (c >= 0x200B and c <= 0x200F)
		or (c >= 0x202A and c <= 0x202E)
		or (c >= 0x2060 and c <= 0x2069)
		or c == 0xFEFF
end

function FeedbackRules.length(text: string): number
	return utf8.len(text) or #text
end

-- Tabs become spaces, carriage returns go, line breaks stay (at most one empty line in a row),
-- every other control or invisible character goes; spaces and line breaks trimmed off both ends.
function FeedbackRules.clean(text: any): string?
	if type(text) ~= "string" or #text > FeedbackRules.MAX_BYTES or utf8.len(text) == nil then
		return nil
	end
	local out = table.create(#text)
	for _, c in utf8.codes(text) do
		if c == 9 then
			table.insert(out, " ")
		elseif c == 10 then
			table.insert(out, "\n")
		elseif c >= 32 and c ~= 127 and not invisible(c) then
			table.insert(out, utf8.char(c))
		end
	end
	local s = table.concat(out)
	s = string.gsub(s, " +\n", "\n")
	s = string.gsub(s, "\n\n\n+", "\n\n")
	s = string.match(s, "^%s*(.-)%s*$") or ""
	return s
end

-- (true, cleaned text, platform) or (false, the refusal to show the player, nil).
function FeedbackRules.validate(kind: any, text: any, platform: any): (boolean, string, string?)
	if type(kind) ~= "string" or not FeedbackRules.KINDS[kind] then
		return false, "Pick Bug or Suggestion first.", nil
	end
	local plat = if type(platform) == "string" and FeedbackRules.PLATFORMS[platform] then platform else "Keyboard"
	local s = FeedbackRules.clean(text)
	if s == nil then
		return false, "That text could not be read. Please type it again.", nil
	end
	local n = FeedbackRules.length(s)
	if n < FeedbackRules.MIN_LEN then
		return false, ("Please write at least %d characters."):format(FeedbackRules.MIN_LEN), nil
	end
	if n > FeedbackRules.MAX_LEN then
		return false, ("Please keep it under %d characters."):format(FeedbackRules.MAX_LEN), nil
	end
	return true, s, plat
end

------------------------------------------------------------------------------------------------
-- Rate limit, kept by user id (not Player) so leaving and joining the same server again does not
-- reset it.

export type Limiter = {
	last: { [number]: number }, -- user id -> os.time() of their last saved report
	day: { [number]: number }, -- user id -> the UTC day of `count`
	count: { [number]: number }, -- reports saved that day
}

function FeedbackRules.limiter(): Limiter
	return { last = {}, day = {}, count = {} }
end

function FeedbackRules.utcDay(now: number): number
	return now // 86400
end

local function plural(n: number, word: string): string
	return ("%d %s%s"):format(n, word, if n == 1 then "" else "s")
end

function FeedbackRules.check(lim: Limiter, userId: number, now: number): (boolean, string?)
	local last = lim.last[userId]
	if last and now - last < FeedbackRules.GAP then
		local wait = math.max(1, math.ceil(FeedbackRules.GAP - (now - last)))
		return false, ("Thanks! Please wait %s before sending another report."):format(plural(wait, "second"))
	end
	local today = FeedbackRules.utcDay(now)
	if lim.day[userId] == today and (lim.count[userId] or 0) >= FeedbackRules.PER_DAY then
		return false, "That is the most reports for today. Thank you! You can send more tomorrow."
	end
	return true, nil
end

function FeedbackRules.record(lim: Limiter, userId: number, now: number)
	local today = FeedbackRules.utcDay(now)
	if lim.day[userId] ~= today then
		lim.day[userId] = today
		lim.count[userId] = 0
	end
	lim.count[userId] = (lim.count[userId] or 0) + 1
	lim.last[userId] = now
end

-- "just now", "1 minute ago", "3 hours ago", "2 days ago"
function FeedbackRules.ageText(seconds: number): string
	local s = math.max(0, math.floor(seconds))
	if s < 60 then
		return "just now"
	elseif s < 3600 then
		return plural(s // 60, "minute") .. " ago"
	elseif s < 86400 then
		return plural(s // 3600, "hour") .. " ago"
	end
	return plural(s // 86400, "day") .. " ago"
end

return FeedbackRules
