std = "lua51"
max_line_length = 120

files["KeepRollin"] = {
	globals = {
		"KeepRollinDB", "KeepRollin_OnAddonCompartmentClick", "SlashCmdList",
		"SLASH_KEEPROLLIN1", "SLASH_KEEPROLLIN2",
	},
	read_globals = {
		"C_ChatInfo", "C_FriendList", "C_Timer", "CreateFrame",
		"ERR_CHAT_PLAYER_NOT_FOUND_S", "Enum", "GameTooltip",
		"GetServerTime", "GetTime", "InCombatLockdown", "IsInGroup", "IsInGuild", "IsInRaid",
		"LE_PARTY_CATEGORY_INSTANCE", "PlaySound", "SOUNDKIT", "UIParent", "UISpecialFrames", "UNKNOWN",
		"UnitIsPlayer", "UnitIsUnit", "UnitNameUnmodified", "issecretvalue", "strcmputf8i", "strjoin", "strtrim", "tContains", "tinsert",
	},
}
