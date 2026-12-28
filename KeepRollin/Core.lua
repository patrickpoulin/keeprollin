-- Start-up, events and slash commands.
local addonName, ns = ...

local Net, Whisper, Session, UI = ns.Net, ns.Whisper, ns.Session, ns.UI

local function LoadSavedVariables()
	KeepRollinDB = KeepRollinDB or {}
	local db = KeepRollinDB
	if db.allowInvites == nil then
		db.allowInvites = true
	end
	db.sessions = db.sessions or {}
	db.stats = db.stats or { best = 0, games = 0, multiplayer = 0, wins = 0 }
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("CHAT_MSG_ADDON")
events:RegisterEvent("CHAT_MSG_WHISPER")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:SetScript("OnEvent", function(_, event, ...)
	if event == "CHAT_MSG_ADDON" then
		Net.OnEvent(...)
	elseif event == "CHAT_MSG_WHISPER" then
		Whisper.OnWhisper(...)
	elseif event == "CHAT_MSG_SYSTEM" then
		Whisper.OnSystemMessage(...)
	elseif event == "ADDON_LOADED" and ... == addonName then
		LoadSavedVariables()
	elseif event == "PLAYER_LOGIN" then
		Net.Init()
		Session.Restore()
		C_Timer.NewTicker(1, Session.Tick)
	elseif event == "PLAYER_LOGOUT" then
		Session.Save()
	end
end)

SLASH_KEEPROLLIN1 = "/kr"
SLASH_KEEPROLLIN2 = "/keeprollin"
SlashCmdList.KEEPROLLIN = UI.Toggle

function KeepRollin_OnAddonCompartmentClick()
	UI.Toggle()
end
