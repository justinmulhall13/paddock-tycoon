--!strict
-- INVITE (DESIGN "Social bonuses"): a free side-menu button (TopBar, after FEEDBACK) that opens
-- Roblox's own invite prompt (SocialService:PromptGameInvite). Shown only when
-- SocialService:CanSendGameInviteAsync says this player may invite (it is false for some accounts,
-- in Studio, and on platforms without invites); a failed check is asked again a few times.
-- Friends who come play give both of you the friend bonus (Services/Social).
--
--   Invite.init()
--   Invite.prompt()   opens the invite prompt (pcall'd; nothing happens if Roblox refuses)
local Players = game:GetService("Players")
local SocialService = game:GetService("SocialService")

local Invite = {}

local BUTTON_NAME = "INVITE"
local CHECK_RETRY_SECONDS = 20 -- a failed check (a web error) is asked again after this
local CHECK_TRIES = 3

local player = Players.LocalPlayer
local started = false
local registered = false
local prompting = false

local function topBar(): any
	local ok, api = pcall(require, script.Parent.TopBar)
	return if ok and type(api) == "table" then api else nil
end

-- true / false once Roblox answers, nil when the check itself failed
local function canInvite(): boolean?
	local ok, res = pcall(function()
		return SocialService:CanSendGameInviteAsync(player)
	end)
	if not ok then
		return nil
	end
	return res == true
end

function Invite.prompt()
	if prompting then
		return
	end
	prompting = true
	local ok, err = pcall(function()
		SocialService:PromptGameInvite(player)
	end)
	if not ok then
		warn("[Invite] PromptGameInvite failed: " .. tostring(err))
	end
	prompting = false
end

local function register()
	if registered then
		return
	end
	local tb = topBar()
	if not tb or type(tb.registerButton) ~= "function" then
		warn("[Invite] TopBar.registerButton is not available")
		return
	end
	local ok, err = pcall(tb.registerButton, BUTTON_NAME, "Invite", Invite.prompt)
	if ok then
		registered = true
	else
		warn("[Invite] TopBar.registerButton failed: " .. tostring(err))
	end
end

function Invite.init()
	if started then
		return
	end
	started = true
	task.spawn(function()
		for try = 1, CHECK_TRIES do
			local can = canInvite()
			if can == true then
				register()
				return
			elseif can == false then
				return -- Roblox says no: the button never shows
			end
			if try < CHECK_TRIES then
				task.wait(CHECK_RETRY_SECONDS)
			end
		end
	end)
end

return Invite
