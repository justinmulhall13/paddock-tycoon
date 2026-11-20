--!nonstrict
-- Drive logger (Studio Play, observe only: it never drives). Paste the CLIENT block into the Client
-- datamodel and the SERVER block into the Server datamodel while the owner drives, then read
-- `_G.driveLog.report()` on each side. It looks for the three ways a fast car rubber-bands:
--   * the client stops simulating its own car (chassis.ReceiveAge > 0: someone else owns it, or
--     the server anchored it), or streaming pauses gameplay (Player.GameplayPaused);
--   * the car is moved by something other than its own physics (position jump against
--     pos + v * dt), with the frame time and mode at that moment;
--   * long frames (the client's physics forces are set once a frame).
-- The server block logs network-owner changes, anchoring and pivots of every car in
-- workspace.Vehicles at Heartbeat.

-- ───────────── CLIENT ─────────────
local CLIENT = [[
local RS = game:GetService("RunService")
local plr = game:GetService("Players").LocalPlayer
if _G.driveLog then _G.driveLog.stop() end
local L = { events = {}, frames = 0, fast = 0, sumDt = 0, maxDt = 0, long = 0, maxSpeed = 0 }
local last, lastT
local conn = RS.PostSimulation:Connect(function(dt)
	local ch = plr.Character
	local hum = ch and ch:FindFirstChildOfClass("Humanoid")
	local seat = hum and hum.SeatPart
	local model = seat and seat:FindFirstAncestorOfClass("Model")
	local chassis = model and model:FindFirstChild("Chassis")
	if not chassis then last = nil return end
	L.frames += 1
	L.sumDt += dt
	L.maxDt = math.max(L.maxDt, dt)
	if dt > 1 / 30 then L.long += 1 end
	local v = chassis.AssemblyLinearVelocity
	local p = chassis.Position
	local sp = v.Magnitude
	L.maxSpeed = math.max(L.maxSpeed, sp)
	if sp > 60 then L.fast += 1 end
	local t = os.clock()
	local function ev(kind, extra)
		if #L.events < 400 then
			table.insert(L.events, string.format("%.2f %s spd=%.0f dt=%.3f mode=%s %s", t, kind, sp, dt,
				tostring(model:GetAttribute("Mode")), extra or ""))
		end
	end
	if chassis.ReceiveAge > 0 then ev("NOT_OWNED", string.format("age=%.3f anch=%s", chassis.ReceiveAge, tostring(chassis.Anchored))) end
	if plr.GameplayPaused then ev("PAUSED") end
	if last then
		local pred = last.p + last.v * (t - lastT)
		local err = (p - pred).Magnitude
		if err > 2 + sp * 0.02 then ev("JUMP", string.format("err=%.1f", err)) end
	end
	last = { p = p, v = v }
	lastT = t
end)
L.stop = function() conn:Disconnect() end
L.report = function()
	return string.format("frames=%d fast=%d meanDt=%.4f maxDt=%.3f long=%d maxSpeed=%.0f events=%d\n%s",
		L.frames, L.fast, L.sumDt / math.max(1, L.frames), L.maxDt, L.long, L.maxSpeed, #L.events,
		table.concat(L.events, "\n", 1, math.min(#L.events, 80)))
end
_G.driveLog = L
return "client drive log on"
]]

-- ───────────── SERVER ─────────────
local SERVER = [[
local RS = game:GetService("RunService")
if _G.driveLog then _G.driveLog.stop() end
local L = { events = {}, state = {} }
local conn = RS.Heartbeat:Connect(function()
	local f = workspace:FindFirstChild("Vehicles")
	if not f then return end
	local t = os.clock()
	for _, m in f:GetChildren() do
		local ch = m:FindFirstChild("Chassis")
		if ch then
			local ok, owner = pcall(function() return ch:GetNetworkOwner() end)
			local o = if ch.Anchored then "anchored" elseif ok then tostring(owner) else "?"
			local st = L.state[m]
			local p = ch.Position
			if not st then
				st = { o = o, p = p, t = t, mode = m:GetAttribute("Mode") }
				L.state[m] = st
			end
			local sp = ch.AssemblyLinearVelocity.Magnitude
			local function ev(kind, extra)
				if #L.events < 400 then
					table.insert(L.events, string.format("%.2f %s %s spd=%.0f mode=%s %s", t, m.Name, kind, sp,
						tostring(m:GetAttribute("Mode")), extra or ""))
				end
			end
			if o ~= st.o then ev("OWNER", st.o .. " -> " .. o) st.o = o end
			local mode = m:GetAttribute("Mode")
			if mode ~= st.mode then ev("MODE", tostring(st.mode) .. " -> " .. tostring(mode)) st.mode = mode end
			local d = (p - st.p).Magnitude
			local lim = 10 + sp * (t - st.t) * 3
			if d > lim then ev("JUMP", string.format("d=%.1f", d)) end
			st.p, st.t = p, t
		end
	end
end)
L.stop = function() conn:Disconnect() end
L.report = function() return #L.events .. " events\n" .. table.concat(L.events, "\n", 1, math.min(#L.events, 80)) end
_G.driveLog = L
return "server drive log on"
]]

return { CLIENT = CLIENT, SERVER = SERVER }
