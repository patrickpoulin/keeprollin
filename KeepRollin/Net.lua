-- Sends and receives addon messages.
--
-- The game client limits each prefix to a burst of 10 messages and then one a
-- second, and refuses addon messages altogether during boss fights and similar
-- lockdowns. Everything therefore goes through one ordered queue that waits and
-- tries again instead of losing messages.
local _, ns = ...

local Net = {}
ns.Net = Net

Net.PREFIX = "KEEPROLLIN"
local PROTOCOL = "1"
local RETRY_DELAY = 1
local MAX_LENGTH = 255

local Result = Enum.SendAddonMessageResult

local queue = {}
local waiting = false
local myName

-- Forever characters have a first name and a surname ("Ann Rivers"), unique
-- across the region. That full name is what addon messages arrive from, so it
-- identifies players everywhere. Returns nil for text that cannot be a
-- character name, including anything with chat escape codes in it.
function Net.CleanName(name)
	if type(name) ~= "string" or issecretvalue(name) or name:find("[|:,/%c]") then
		return nil
	end
	-- Drop a realm, in case the client ever adds one.
	name = strtrim((name:gsub("%-.*$", ""):gsub("%s+", " ")))
	return name ~= "" and name or nil
end

function Net.UnitFullName(unit)
	-- On Forever the second value is the surname, not the realm.
	local name, surname = UnitNameUnmodified(unit)
	if issecretvalue(name) or issecretvalue(surname) then
		return nil
	end
	if name and surname and surname ~= "" then
		name = name .. " " .. surname
	end
	return Net.CleanName(name)
end

function Net.Me()
	myName = myName or Net.UnitFullName("player")
	return myName
end

function Net.FirstName(name)
	return (name:gsub(" .*$", ""))
end

function Net.GroupChannel()
	if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
		return "INSTANCE_CHAT"
	elseif IsInRaid() then
		return "RAID"
	elseif IsInGroup() then
		return "PARTY"
	end
end

function Net.IsLockedDown()
	return C_ChatInfo.InChatMessagingLockdown()
end

-- Returns true when the message is dealt with, false when it must be retried.
local function TrySend(item)
	local channel, target = item.route, item.target
	if channel == "GROUP" then
		channel, target = Net.GroupChannel(), nil
		if not channel then
			ns.Session.OnSendFailed(item, "nogroup")
			return true
		end
	end
	local result = C_ChatInfo.SendAddonMessage(Net.PREFIX, item.text, channel, target)
	if result == Result.AddonMessageThrottle or result == Result.ChannelThrottle
		or result == Result.AddOnMessageLockdown then
		return false
	elseif result == Result.NotInGroup then
		ns.Session.OnSendFailed(item, "nogroup")
	elseif result == Result.TargetOffline then
		ns.Session.OnSendFailed(item, "offline")
	elseif result == Result.NotInGuild then
		ns.Session.OnSendFailed(item, "noguild")
	elseif result and result ~= Result.Success then
		ns.Session.OnSendFailed(item, "error")
	end
	return true
end

local function Flush()
	while queue[1] and not waiting do
		-- Taken off the queue first, because a failed send can queue a new message.
		local item = table.remove(queue, 1)
		if Net.IsLockedDown() or not TrySend(item) then
			table.insert(queue, 1, item)
			waiting = true
			C_Timer.After(RETRY_DELAY, function()
				waiting = false
				Flush()
			end)
		end
	end
end

-- route is "GROUP", "GUILD" or "WHISPER" (with a target). If a message with the
-- same `replaces` key is still waiting for the same place, the new one takes
-- over, so a backlog never holds outdated game states.
function Net.Send(route, target, replaces, ...)
	local text = strjoin(":", PROTOCOL, ...)
	assert(#text <= MAX_LENGTH, "Keep Rollin': message too long")
	local item = { route = route, target = target, replaces = replaces, text = text }
	if replaces then
		for i = #queue, 1, -1 do
			local old = queue[i]
			if old.replaces == replaces and old.route == route and old.target == target then
				table.remove(queue, i)
			end
		end
	end
	queue[#queue + 1] = item
	Flush()
end

---------------------------------------------------------------------------
-- Ordinary whispers, for players without the addon. Sent one at a time, because
-- the server drops chat that comes too fast.
---------------------------------------------------------------------------

local WHISPER_DELAY = 0.5
local whispers = {}
local whispering = false

local function NextWhisper()
	if not whispers[1] then
		whispering = false
		return
	end
	whispering = true
	if not Net.IsLockedDown() then
		local whisper = table.remove(whispers, 1)
		C_ChatInfo.SendChatMessage(whisper.text, "WHISPER", nil, whisper.target)
	end
	C_Timer.After(WHISPER_DELAY, NextWhisper)
end

function Net.Whisper(target, text)
	whispers[#whispers + 1] = { target = target, text = text }
	if not whispering then
		NextWhisper()
	end
end

function Net.HasWhispersWaiting()
	return whispers[1] ~= nil
end

function Net.OnEvent(prefix, text, channel, sender)
	if prefix ~= Net.PREFIX or issecretvalue(text) or issecretvalue(sender) then
		return
	end
	sender = Net.CleanName(sender)
	-- Group and guild messages are echoed back to whoever sent them.
	if not sender or sender == Net.Me() then
		return
	end
	local version, kind, id, rest = text:match("^(%d+):(%a):(%w+):?(.*)$")
	if version == PROTOCOL then
		local route = (channel == "WHISPER" or channel == "GUILD") and "WHISPER" or "GROUP"
		ns.Session.OnMessage(kind, id, rest, sender, route, channel)
	end
end

function Net.Init()
	C_ChatInfo.RegisterAddonMessagePrefix(Net.PREFIX)
end
