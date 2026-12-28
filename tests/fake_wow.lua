-- A small stand-in for the WoW client, so the addon can run outside the game.
--
-- Each fake client loads its own copy of the addon with its own globals, and a
-- shared fake server carries addon messages between them. Widgets only know
-- the methods the addon uses, so a typo in a method name fails the tests.
local FakeWoW = {}

local FILES = { "Rules", "Game", "Net", "Whisper", "Session", "UI", "Core" }
local RESULT = {
	Success = 0, AddonMessageThrottle = 3, NotInGroup = 5, ChannelThrottle = 8,
	GeneralError = 9, NotInGuild = 10, AddOnMessageLockdown = 11, TargetOffline = 12,
}

---------------------------------------------------------------------------
-- Widgets
---------------------------------------------------------------------------

local Widget = {}
Widget.__index = Widget

local function NewWidget(kind, parent)
	local widget = setmetatable({
		kind = kind, parent = parent, shown = true, enabled = true, mouse = kind == "Button",
		points = {}, scripts = {}, children = {}, text = "",
	}, Widget)
	if parent then
		parent.children[#parent.children + 1] = widget
	end
	return widget
end

for _, name in ipairs({
	"SetJustifyH", "SetWordWrap", "SetFrameStrata", "SetToplevel", "SetClampedToScreen", "SetMovable",
	"RegisterForDrag", "RegisterEvent", "SetHighlightTexture", "SetAutoFocus", "ClearFocus",
	"StartMoving", "StopMovingOrSizing",
}) do
	Widget[name] = function() end
end

function Widget:CreateFontString(_, _, font)
	local text = NewWidget("FontString", self)
	text.font = font
	return text
end

function Widget:CreateTexture(_, layer)
	local texture = NewWidget("Texture", self)
	texture.layer = layer
	return texture
end

function Widget:SetSize(width, height) self.width, self.height = width, height end
function Widget:SetWidth(width) self.width = width end
function Widget:SetHeight(height) self.height = height end
function Widget:SetPoint(...) self.points[#self.points + 1] = { ... } end
function Widget.GetPoint() return "CENTER", nil, "CENTER", 0, 0 end
function Widget:SetAllPoints(other) self.allPoints = other or self.parent end
function Widget:ClearAllPoints() self.points = {} end
function Widget:SetTexture(texture) self.texture = texture end
function Widget:SetColorTexture(...) self.color = { ... } end
function Widget:SetVertexColor(...) self.tint = { ... } end
function Widget:SetTextColor(...) self.textColor = { ... } end
function Widget:SetBackdrop(backdrop) self.backdrop = backdrop end
function Widget:SetText(text) self.text = tostring(text) end
function Widget:GetText() return self.text end
function Widget:SetChecked(checked) self.checked = checked end
function Widget:GetChecked() return self.checked end
function Widget:SetEnabled(enabled) self.enabled = enabled end
function Widget:EnableMouse(enabled) self.mouse = enabled end
function Widget:SetScript(name, handler) self.scripts[name] = handler end
function Widget:SetShown(shown)
	shown = shown and true or false
	if shown ~= self.shown then
		self.shown = shown
		local handler = self.scripts[shown and "OnShow" or "OnHide"]
		if handler then
			handler(self)
		end
	end
end
function Widget:Show() self:SetShown(true) end
function Widget:Hide() self:SetShown(false) end
function Widget:IsShown() return self.shown end

function Widget:IsVisible()
	return self.shown and (not self.parent or self.parent:IsVisible())
end

function Widget:Click()
	assert(self:IsVisible() and self.enabled and self.mouse, "clicked a button that can't be clicked")
	self.scripts.OnClick(self)
end

---------------------------------------------------------------------------
-- Server
---------------------------------------------------------------------------

local Server = {}
Server.__index = Server

function FakeWoW.NewServer()
	return setmetatable({ clients = {}, people = {}, now = 0, mail = {}, sent = 0, drop = nil }, Server)
end

local function Tokens(client, now)
	local bucket = client.bucket
	bucket.tokens = math.min(10, bucket.tokens + (now - bucket.at))
	bucket.at = now
	return bucket
end

function Server:Send(from, prefix, text, channel, target)
	assert(#prefix <= 16 and #text <= 255 and not text:find("%z"), "illegal addon message")
	if from.lockdown then
		return RESULT.AddOnMessageLockdown
	end
	local receivers = {}
	if channel == "WHISPER" then
		local client = self.clients[target]
		if not client and self.people[target] and self.people[target].online then
			return RESULT.Success -- online, but nothing there to read it
		end
		if not client or not client.online then
			return RESULT.TargetOffline
		end
		receivers[1] = client
	else
		local field = channel == "GUILD" and "guild" or "group"
		if not from[field] then
			return field == "guild" and RESULT.NotInGuild or RESULT.NotInGroup
		end
		local bucket = Tokens(from, self.now)
		if bucket.tokens < 1 then
			return RESULT.AddonMessageThrottle
		end
		bucket.tokens = bucket.tokens - 1
		for _, client in pairs(self.clients) do
			if client[field] == from[field] and client.online then
				receivers[#receivers + 1] = client
			end
		end
	end
	self.sent = self.sent + 1
	if not (self.drop and self.drop(text)) then
		for _, client in ipairs(receivers) do
			self.mail[#self.mail + 1] = { client, prefix, text, channel, from.name }
		end
	end
	return RESULT.Success
end

-- Ordinary whispers. People without the addon are plain tables in
-- `server.people`, with a list of the whispers they `got`.
function Server:Chat(from, text, channel, _, target)
	assert(channel == "WHISPER" and #text <= 255 and not text:find("[|%c]"), "illegal whisper: " .. text)
	assert(not from.lockdown, "whispered during a lockdown")
	local client, person = self.clients[target], self.people[target]
	if person and person.online then
		person.got[#person.got + 1] = text
	elseif client and client.online then
		client:Fire("CHAT_MSG_WHISPER", text, from.name)
	else
		from:Fire("CHAT_MSG_SYSTEM", ("No player named '%s' is currently playing."):format(target))
	end
end

function Server:AddPerson(name)
	local person = { name = name, online = true, got = {} }
	self.people[name] = person
	-- Whispers a client, unless the client is in a lockdown and can't read it.
	function person.Say(client, text)
		if not client.lockdown then
			client:Fire("CHAT_MSG_WHISPER", text, name)
		end
	end
	return person
end

function Server:Deliver()
	while self.mail[1] do
		local client, prefix, text, channel, sender = unpack(table.remove(self.mail, 1))
		if client.online then
			client:Fire("CHAT_MSG_ADDON", prefix, text, channel, sender)
		end
	end
end

-- Moves time forward, running timers, tickers and OnUpdate handlers.
function Server:Advance(seconds)
	self:Deliver()
	for _ = 1, seconds * 10 do
		self.now = self.now + 0.1
		for _, client in pairs(self.clients) do
			if client.online then
				for i = #client.timers, 1, -1 do
					local timer = client.timers[i]
					if self.now >= timer.at then
						if timer.every then
							timer.at = timer.at + timer.every
						else
							table.remove(client.timers, i)
						end
						timer.run()
					end
				end
				local window = client.env.KeepRollinFrame
				if window and window:IsShown() then
					window.scripts.OnUpdate(window)
				end
			end
		end
		self:Deliver()
	end
end

---------------------------------------------------------------------------
-- Clients
---------------------------------------------------------------------------

local Client = {}
Client.__index = Client

function Client:Fire(event, ...)
	self.eventFrame.scripts.OnEvent(self.eventFrame, event, ...)
end

-- Loads the addon from scratch, the way logging in or /reload does.
function Client:Login()
	local server, client = self.server, self
	self.online, self.timers, self.printed = true, {}, {}
	local env = setmetatable({ _G = false }, { __index = _G })
	env._G = env
	self.env = env
	env.KeepRollinDB = self.saved
	env.UIParent = NewWidget("Frame")
	env.UIParent:SetSize(1366, 768)
	env.GameTooltip = NewWidget("Frame")
	env.UISpecialFrames, env.SlashCmdList = {}, {}
	env.SOUNDKIT = setmetatable({}, { __index = function(_, key) return key end })
	env.Enum = { SendAddonMessageResult = RESULT }
	env.LE_PARTY_CATEGORY_INSTANCE, env.UNKNOWN = 2, "Unknown"
	env.tinsert = table.insert
	env.print = function(text) client.printed[#client.printed + 1] = text end
	env.PlaySound = function() end
	env.issecretvalue = function() return false end
	env.InCombatLockdown = function() return client.combat or false end
	env.GetTime = function() return server.now end
	env.GetServerTime = function() return math.floor(server.now) end
	env.UnitNameUnmodified = function(unit)
		local name = unit == "target" and client.target or client.name
		return name:match("^(%S+) (%S+)$")
	end
	env.UnitIsPlayer = function() return client.target ~= nil end
	env.UnitIsUnit = function() return false end
	env.ERR_CHAT_PLAYER_NOT_FOUND_S = "No player named '%s' is currently playing."
	env.strcmputf8i = function(a, b) return a:lower() == b:lower() and 0 or 1 end
	env.IsInGroup = function(category) return not category and client.group ~= nil end
	env.IsInRaid = function() return false end
	env.IsInGuild = function() return client.guild ~= nil end
	env.C_FriendList = { IsIgnored = function(name) return client.ignored[name] or false end }
	env.strtrim = function(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end
	env.strjoin = function(separator, ...) return table.concat({ ... }, separator) end
	env.tContains = function(list, item)
		for _, value in ipairs(list) do
			if value == item then return true end
		end
		return false
	end
	env.C_Timer = {
		After = function(delay, run) table.insert(client.timers, { at = server.now + delay, run = run }) end,
		NewTicker = function(every, run)
			table.insert(client.timers, { at = server.now + every, every = every, run = run })
		end,
	}
	env.C_ChatInfo = {
		RegisterAddonMessagePrefix = function() end,
		InChatMessagingLockdown = function() return client.lockdown or false end,
		SendChatMessage = function(...) server:Chat(client, ...) end,
		SendAddonMessage = function(...) return server:Send(client, ...) end,
	}
	env.CreateFrame = function(kind, name, parent, template)
		local frame = NewWidget(kind, parent)
		frame.template = template
		if name then env[name] = frame end
		if template == "BasicFrameTemplateWithInset" then
			frame.TitleText = NewWidget("FontString", frame)
		end
		if kind == "CheckButton" then frame.mouse = true end
		if kind == "Frame" and not parent then client.eventFrame = client.eventFrame or frame end
		return frame
	end

	self.eventFrame = nil
	self.ns = {}
	for _, file in ipairs(FILES) do
		local chunk = assert(loadfile("KeepRollin/" .. file .. ".lua"))
		setfenv(chunk, env)("KeepRollin", self.ns)
	end
	self:Fire("ADDON_LOADED", "KeepRollin")
	self:Fire("PLAYER_LOGIN")
	self.session = self.ns.Session
end

local function CopyPlain(value)
	if type(value) ~= "table" then
		assert(type(value) ~= "function", "functions can't be saved")
		return value
	end
	local copy = {}
	for key, item in pairs(value) do
		copy[key] = CopyPlain(item)
	end
	return copy
end

function Client:Logout()
	self:Fire("PLAYER_LOGOUT")
	self.saved = CopyPlain(self.env.KeepRollinDB)
	self.online = false
end

function Client:Slash()
	self.env.SlashCmdList.KEEPROLLIN("")
end

-- Finds a visible button by its label.
function Client:Button(label)
	local function Search(widget)
		if not widget.shown then return nil end
		if widget.kind == "Button" and widget.text == label then return widget end
		for _, child in ipairs(widget.children) do
			local found = Search(child)
			if found then return found end
		end
	end
	return Search(self.env.UIParent)
end

function Client:Press(label)
	local button = self:Button(label)
	assert(button, self.name .. " has no visible button: " .. label)
	button:Click()
end

-- `options`: group, guild
function Server:AddClient(name, options)
	local client = setmetatable({
		server = self, name = name, ignored = {}, bucket = { tokens = 10, at = 0 },
	}, Client)
	for key, value in pairs(options or {}) do
		client[key] = value
	end
	self.clients[name] = client
	client:Login()
	return client
end

return FakeWoW
