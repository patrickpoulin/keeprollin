-- The window: a menu, a lobby, and the score sheet with the dice.
local addonName, ns = ...

local Rules, Game, Net, Session = ns.Rules, ns.Game, ns.Net, ns.Session

local UI = {}
ns.UI = UI

local MEDIA = "Interface\\AddOns\\" .. addonName .. "\\Media\\"

local MIN_WIDTH = 430
local HEIGHT = 506
local LABEL_WIDTH = 142
local COLUMN_WIDTH = 76
local ROW_HEIGHT = 19
local DIE_SIZE = 46
local ROLL_SECONDS = 0.6
local FACE_SECONDS = 0.07

local GOLD = { 1, 0.82, 0 }
local WHITE = { 1, 1, 1 }
local GREY = { 0.55, 0.55, 0.55 }
local GREEN = { 0.35, 1, 0.35 }

-- Score sheet rows, top to bottom.
local ROWS = {}
for category = 1, 6 do
	ROWS[#ROWS + 1] = { category = category }
end
ROWS[#ROWS + 1] = {
	total = "bonus",
	name = "Upper Bonus",
	help = ("Scores %d when the boxes above add up to %d or more."):format(Rules.UPPER_BONUS, Rules.UPPER_TARGET),
}
for category = 7, Rules.NUM_CATEGORIES do
	ROWS[#ROWS + 1] = { category = category }
end
ROWS[#ROWS + 1] = {
	total = "extra",
	name = "Extra Fives",
	help = ("%d points for each five of a kind after you have scored 50 for one."):format(Rules.EXTRA_FIVE_BONUS),
}
ROWS[#ROWS + 1] = { total = "total", name = "Total" }

-- Pips lit for each face. Pips 1-3 run down the left, 4 is the centre, and 5-7
-- run down the right.
local PIPS = {
	{ 4 },
	{ 1, 7 },
	{ 1, 4, 7 },
	{ 1, 3, 5, 7 },
	{ 1, 3, 4, 5, 7 },
	{ 1, 2, 3, 5, 6, 7 },
}
local PIP_POSITIONS = { { -1, 1 }, { -1, 0 }, { -1, -1 }, { 0, 0 }, { 1, 1 }, { 1, 0 }, { 1, -1 } }

local ENDINGS = {
	ended = "That game has ended.",
	dropped = "The host removed you from the game.",
	started = "That game has already started.",
	full = "That game is full.",
}

local window, menu, lobby, board, toast
local notice -- one-off text for the menu and lobby
local rolling -- { untilTime, nextFace, faces } while the dice tumble
local seenRoll -- the last roll shown, so each one tumbles once

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

local function Print(text)
	print("|cffffd100Keep Rollin':|r " .. text)
end

local function MakeText(parent, font, justify)
	local text = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
	text:SetJustifyH(justify or "CENTER")
	text:SetWordWrap(false)
	return text
end

local function MakeButton(parent, label, width, onClick)
	local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	button:SetSize(width, 24)
	button:SetText(label)
	button:SetScript("OnClick", onClick)
	return button
end

local function ShowTooltip(owner, title, help)
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:SetText(title, 1, 1, 1)
	if help then
		GameTooltip:AddLine(help, nil, nil, nil, true)
	end
	GameTooltip:Show()
end

local function HideTooltip()
	GameTooltip:Hide()
end

-- Leaving throws a game away, so the button asks for a second click.
local function MakeLeaveButton(parent, label)
	local button
	button = MakeButton(parent, label, 110, function()
		if button.armed or not Session.current or Session.current.phase == "over" then
			button.armed = nil
			button:SetText(label)
			Session.Leave()
			return
		end
		button.armed = true
		button:SetText("Really leave?")
		C_Timer.After(3, function()
			button.armed = nil
			button:SetText(label)
		end)
	end)
	return button
end

---------------------------------------------------------------------------
-- Menu
---------------------------------------------------------------------------

local function CreateMenu()
	menu = CreateFrame("Frame", nil, window)
	menu:SetAllPoints(window.content)

	local title = MakeText(menu, "GameFontNormalLarge")
	title:SetPoint("TOP", 0, -36)
	title:SetText("Roll five dice, fill every box.")

	local solo = MakeButton(menu, "Play solo", 200, Session.StartSolo)
	solo:SetPoint("TOP", title, "BOTTOM", 0, -24)

	local host = MakeButton(menu, "Play with others", 200, Session.Host)
	host:SetPoint("TOP", solo, "BOTTOM", 0, -10)

	menu.notice = MakeText(menu, "GameFontNormal")
	menu.notice:SetPoint("TOP", host, "BOTTOM", 0, -18)

	menu.invites = {}
	for i = 1, 4 do
		local button = MakeButton(menu, "", 260, function(self)
			Session.Join(self.invite)
		end)
		button:SetPoint("TOP", host, "BOTTOM", 0, -18 - i * 28)
		menu.invites[i] = button
	end

	menu.stats = MakeText(menu, "GameFontHighlight")
	menu.stats:SetPoint("BOTTOM", 0, 54)

	local allow = CreateFrame("CheckButton", nil, menu, "UICheckButtonTemplate")
	allow:SetSize(24, 24)
	allow:SetPoint("BOTTOM", -80, 18)
	allow:SetChecked(KeepRollinDB.allowInvites)
	allow:SetScript("OnClick", function(self)
		KeepRollinDB.allowInvites = self:GetChecked()
	end)
	local allowLabel = MakeText(menu, "GameFontHighlight", "LEFT")
	allowLabel:SetPoint("LEFT", allow, "RIGHT", 4, 0)
	allowLabel:SetText("Allow game invites")
end

local function RefreshMenu()
	local stats = KeepRollinDB.stats
	local text = "No finished games yet"
	if stats.games > 0 then
		text = ("Best score: %d     Games finished: %d"):format(stats.best, stats.games)
		if stats.multiplayer > 0 then
			text = text .. ("     Wins: %d of %d"):format(stats.wins, stats.multiplayer)
		end
	end
	menu.stats:SetText(text)
	menu.notice:SetText(notice or "")

	local shown = {}
	for _, invite in pairs(Session.invites) do
		shown[#shown + 1] = invite
	end
	table.sort(shown, function(a, b)
		return a.expires > b.expires
	end)
	for i, button in ipairs(menu.invites) do
		button.invite = shown[i]
		button:SetShown(shown[i] ~= nil)
		if shown[i] then
			button:SetText("Join " .. shown[i].host .. "'s game")
		end
	end
end

---------------------------------------------------------------------------
-- Lobby
---------------------------------------------------------------------------

local function SendInvite(route, target)
	local problem = Session.Invite(route, target)
	notice = problem or "Invite sent."
	UI.Refresh()
	return not problem
end

local function CreateLobby()
	lobby = CreateFrame("Frame", nil, window)
	lobby:Hide()
	lobby:SetAllPoints(window.content)

	lobby.title = MakeText(lobby, "GameFontNormalLarge")
	lobby.title:SetPoint("TOP", 0, -14)

	lobby.players = {}
	for i = 1, Game.MAX_PLAYERS do
		local row = CreateFrame("Frame", nil, lobby)
		row:SetSize(300, 26)
		row:SetPoint("TOP", 0, -20 - i * 28)
		row.name = MakeText(row, "GameFontHighlight", "LEFT")
		row.name:SetPoint("LEFT", 6, 0)
		row.name:SetWidth(200)
		row.drop = MakeButton(row, "Remove", 80, function()
			Session.Drop(i)
		end)
		row.drop:SetPoint("RIGHT")
		lobby.players[i] = row
	end

	local tools = CreateFrame("Frame", nil, lobby)
	tools:SetSize(340, 90)
	tools:SetPoint("BOTTOM", 0, 84)
	lobby.tools = tools

	tools.group = MakeButton(tools, "Invite my group", 160, function()
		SendInvite("GROUP")
	end)
	tools.group:SetPoint("TOPLEFT", 4, 0)
	tools.guild = MakeButton(tools, "Invite my guild", 160, function()
		SendInvite("GUILD")
	end)
	tools.guild:SetPoint("TOPRIGHT", -4, 0)

	local name = CreateFrame("EditBox", nil, tools, "InputBoxTemplate")
	name:SetSize(216, 24)
	name:SetPoint("TOPLEFT", 12, -34)
	name:SetAutoFocus(false)
	local function InviteNamed()
		if SendInvite("WHISPER", name:GetText()) then
			name:SetText("")
		end
		name:ClearFocus()
	end
	name:SetScript("OnEnterPressed", InviteNamed)
	name:SetScript("OnEscapePressed", name.ClearFocus)
	name:SetScript("OnEnter", function(self)
		ShowTooltip(self, "Full name", "First name and surname. They don't need the addon: without it, they play by whisper.")
	end)
	name:SetScript("OnLeave", HideTooltip)
	-- Start with whoever is targeted.
	lobby:SetScript("OnShow", function()
		local isPlayer = UnitIsPlayer("target")
		if name:GetText() == "" and not issecretvalue(isPlayer) and isPlayer and not UnitIsUnit("target", "player") then
			name:SetText(Net.UnitFullName("target") or "")
		end
	end)
	local byName = MakeButton(tools, "Invite player", 104, InviteNamed)
	byName:SetPoint("TOPRIGHT", -4, -34)

	lobby.notice = MakeText(lobby, "GameFontNormal")
	lobby.notice:SetPoint("BOTTOM", 0, 62)

	lobby.start = MakeButton(lobby, "Start game", 140, Session.Begin)
	lobby.start:SetPoint("BOTTOMRIGHT", -14, 14)
	lobby.leave = MakeLeaveButton(lobby, "Leave")
	lobby.leave:SetPoint("BOTTOMLEFT", 14, 14)
end

local function RefreshLobby(session)
	local hosting = session.mode == "host"
	local hostName = Net.FirstName(session.host)
	lobby.title:SetText(hosting and "Your game" or hostName .. "'s game")
	for i, row in ipairs(lobby.players) do
		local player = session.roster[i]
		if player then
			local text = player.name
			if player.name == session.host then
				text = text .. "  (host)"
			elseif player.away then
				text = text .. "  (offline)"
			elseif player.route == "TEXT" then
				text = text .. "  (by whisper)"
			end
			row.name:SetText(text)
			row.name:SetTextColor(unpack(i == session.me and GOLD or WHITE))
		else
			row.name:SetText("Open seat")
			row.name:SetTextColor(unpack(GREY))
		end
		row.drop:SetShown(hosting and player ~= nil and i ~= session.me)
	end
	lobby.tools:SetShown(hosting)
	lobby.start:SetShown(hosting)
	lobby.start:SetEnabled(#session.roster > 1)

	local text = notice
	if session.phase == "joining" then
		text = session.stalled and hostName .. " isn't answering. Still trying..." or "Joining..."
	elseif not hosting then
		text = session.stalled and hostName .. " isn't answering."
			or "Waiting for " .. hostName .. " to start the game."
	elseif Net.IsLockedDown() then
		text = "The game blocks addon messages right now. Invites will go out after this fight."
	end
	lobby.notice:SetText(text or "")
end

---------------------------------------------------------------------------
-- Dice
---------------------------------------------------------------------------

local function SetFace(die, face)
	for i, pip in ipairs(die.pips) do
		pip:SetShown(face ~= nil and tContains(PIPS[face], i))
	end
end

local function CreateDie(parent, index)
	local die = CreateFrame("Button", nil, parent)
	die:SetSize(DIE_SIZE, DIE_SIZE)
	die.body = die:CreateTexture(nil, "BACKGROUND")
	die.body:SetAllPoints()
	die.body:SetTexture(MEDIA .. "Die")
	die.pips = {}
	for i, position in ipairs(PIP_POSITIONS) do
		local pip = die:CreateTexture(nil, "ARTWORK")
		pip:SetTexture(MEDIA .. "Pip")
		pip:SetVertexColor(0.1, 0.08, 0.08)
		pip:SetSize(DIE_SIZE * 0.2, DIE_SIZE * 0.2)
		pip:SetPoint("CENTER", position[1] * DIE_SIZE * 0.26, position[2] * DIE_SIZE * 0.26)
		die.pips[i] = pip
	end
	die.label = MakeText(die, "GameFontNormalSmall")
	die.label:SetPoint("TOP", die, "BOTTOM", 0, -2)
	die.label:SetText("Kept")
	die:SetScript("OnClick", function()
		if not rolling then
			Session.ToggleKept(index)
		end
	end)
	return die
end

local function RefreshDice(session)
	local game = session.game
	local kept = Session.IsMyTurn() and session.kept or game.kept
	for i, die in ipairs(board.dice) do
		local isKept = game.rolls > 0 and kept[i] or false
		if game.rolls == 0 then
			SetFace(die, nil)
			die.body:SetVertexColor(0.45, 0.45, 0.45)
		else
			SetFace(die, rolling and rolling.faces[i] or game.dice[i])
			if isKept then
				die.body:SetVertexColor(1, 0.8, 0.3)
			else
				die.body:SetVertexColor(1, 1, 1)
			end
		end
		die.label:SetShown(isKept)
	end
end

local function StartRolling(session)
	local faces = {}
	for i = 1, Rules.NUM_DICE do
		if not session.game.kept[i] then
			faces[i] = math.random(1, 6)
		end
	end
	rolling = { untilTime = GetTime() + ROLL_SECONDS, nextFace = 0, faces = faces }
	PlaySound(SOUNDKIT.IG_BACKPACK_COIN_OK)
end

local function OnUpdate()
	if not rolling then
		return
	end
	local now = GetTime()
	if now >= rolling.untilTime then
		rolling = nil
		UI.Refresh()
	elseif now >= rolling.nextFace then
		rolling.nextFace = now + FACE_SECONDS
		for i in pairs(rolling.faces) do
			rolling.faces[i] = math.random(1, 6)
			SetFace(board.dice[i], rolling.faces[i])
		end
	end
end

---------------------------------------------------------------------------
-- Score sheet
---------------------------------------------------------------------------

local function CreateCell(row, column)
	local cell = CreateFrame("Button", nil, row.frame)
	cell:SetSize(COLUMN_WIDTH - 2, ROW_HEIGHT - 1)
	cell:SetPoint("LEFT", LABEL_WIDTH + (column - 1) * COLUMN_WIDTH, 0)
	cell.text = MakeText(cell, "GameFontHighlight")
	cell.text:SetPoint("CENTER")
	cell.option = cell:CreateTexture(nil, "BACKGROUND")
	cell.option:SetAllPoints()
	cell.option:SetColorTexture(0.2, 0.7, 0.2, 0.25)
	cell:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
	cell:SetScript("OnClick", function()
		if row.info.category and not rolling then
			Session.Score(row.info.category)
		end
	end)
	return cell
end

local function CreateBoard()
	board = CreateFrame("Frame", nil, window)
	board:SetAllPoints(window.content)

	board.header = CreateFrame("Frame", nil, board)
	board.header:SetPoint("TOPLEFT", 8, -4)
	board.header:SetPoint("TOPRIGHT", -8, -4)
	board.header:SetHeight(ROW_HEIGHT)
	board.names = {}
	board.columnShade = board:CreateTexture(nil, "BACKGROUND", nil, 1)
	board.columnShade:SetColorTexture(1, 0.82, 0, 0.1)

	board.rows = {}
	for i, info in ipairs(ROWS) do
		local row = { info = info, cells = {} }
		row.frame = CreateFrame("Frame", nil, board)
		row.frame:SetPoint("TOPLEFT", 8, -4 - i * ROW_HEIGHT)
		row.frame:SetPoint("TOPRIGHT", -8, -4 - i * ROW_HEIGHT)
		row.frame:SetHeight(ROW_HEIGHT)
		row.frame:EnableMouse(true)

		local shade = row.frame:CreateTexture(nil, "BACKGROUND")
		shade:SetAllPoints()
		if info.total then
			shade:SetColorTexture(0, 0, 0, 0.45)
		else
			shade:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.06 or 0.02)
		end

		local category = info.category and Rules.Categories[info.category] or info
		local label = MakeText(row.frame, info.total and "GameFontNormal" or "GameFontHighlight", "LEFT")
		label:SetPoint("LEFT", 6, 0)
		label:SetText(category.name)
		if category.help then
			row.frame:SetScript("OnEnter", function(self)
				ShowTooltip(self, category.name, category.help)
			end)
			row.frame:SetScript("OnLeave", HideTooltip)
		end
		board.rows[i] = row
	end

	board.status = MakeText(board, "GameFontNormal")
	board.status:SetPoint("BOTTOMLEFT", 10, 116)
	board.status:SetPoint("BOTTOMRIGHT", -10, 116)

	board.dice = {}
	for i = 1, Rules.NUM_DICE do
		local die = CreateDie(board, i)
		die:SetPoint("BOTTOMLEFT", board, "BOTTOM", -200 + (i - 1) * (DIE_SIZE + 8), 60)
		board.dice[i] = die
	end
	board.roll = MakeButton(board, "Roll", 116, Session.Roll)
	board.roll:SetHeight(34)
	board.roll:SetPoint("BOTTOMLEFT", board, "BOTTOM", 80, 66)

	board.leave = MakeLeaveButton(board, "Leave game")
	board.leave:SetPoint("BOTTOMLEFT", 10, 10)
	board.again = MakeButton(board, "Play again", 110, Session.Rematch)
	board.again:SetPoint("BOTTOMRIGHT", -10, 10)
	board.drop = MakeButton(board, "Remove player", 130, function()
		Session.Drop(Session.current.game.turn)
	end)
	board.drop:SetPoint("BOTTOMRIGHT", -10, 10)
	board.drop:SetScript("OnEnter", function(self)
		ShowTooltip(self, "Remove player", "Take the player whose turn it is out of the game, so everyone else can go on.")
	end)
	board.drop:SetScript("OnLeave", HideTooltip)
end

local function LastMoveText(session)
	local game = session.game
	if not game.lastPlayer then
		return ""
	end
	local points = game.cards[game.lastPlayer][game.lastCategory]
	local who = game.lastPlayer == session.me and "You" or Session.PlayerName(game.lastPlayer)
	return ("%s scored %d in %s. "):format(who, points, Rules.Categories[game.lastCategory].name)
end

local function ResultText(session)
	local winners, best = Game.Winners(session.game)
	if session.mode == "solo" then
		return ("Final score: %d.%s"):format(best, session.newBest and " That's a new best!" or "")
	end
	local names = {}
	for i, winner in ipairs(winners) do
		names[i] = winner == session.me and "You" or Session.PlayerName(winner)
	end
	local text
	if #names > 1 then
		text = ("%s tie with %d."):format(table.concat(names, " and "), best)
	else
		text = ("%s with %d!"):format(names[1] == "You" and "You win" or names[1] .. " wins", best)
	end
	if session.mode == "client" then
		text = text .. (session.hostLeft and " The host left." or " Waiting for the host to go again.")
	end
	return text
end

local function StatusText(session)
	local game = session.game
	if session.phase == "over" then
		return ResultText(session)
	elseif session.mode ~= "solo" and Net.IsLockedDown() then
		return "Paused: the game blocks addon messages during this fight."
	elseif session.stalled then
		return Net.FirstName(session.host) .. " isn't answering. Still trying..."
	elseif game.turn ~= session.me then
		local player = session.roster[game.turn]
		local name = Session.PlayerName(game.turn)
		if player.away then
			return name .. " is offline."
		elseif game.rolls > 0 then
			return ("%s is on roll %d of %d."):format(name, game.rolls, Rules.MAX_ROLLS)
		end
		return LastMoveText(session) .. name .. "'s turn."
	elseif game.rolls == 0 then
		return LastMoveText(session) .. (session.mode == "solo" and "Roll the dice." or "Your turn!")
	elseif game.rolls < Rules.MAX_ROLLS then
		return "Click dice to keep them, then roll again or pick a green box."
	end
	return "Pick a green box to score."
end

local function CellText(row, card, totals)
	local info = row.info
	if info.category then
		return card[info.category]
	elseif info.total == "bonus" and totals.bonus == 0 then
		return ("%d/%d"):format(totals.upper, Rules.UPPER_TARGET)
	elseif info.total == "extra" and totals.extra == 0 then
		return nil
	end
	return totals[info.total]
end

local function RefreshBoard(session)
	local game = session.game
	local numPlayers = #game.cards
	local options = {}
	if Session.CanAct() and not rolling then
		options = Game.Options(game, session.me)
	end

	for column = 1, math.max(numPlayers, #board.names) do
		local name = board.names[column]
		if not name then
			name = MakeText(board.header, "GameFontNormal")
			name:SetWidth(COLUMN_WIDTH - 4)
			name:SetPoint("LEFT", LABEL_WIDTH + (column - 1) * COLUMN_WIDTH, 0)
			board.names[column] = name
		end
		local present = column <= numPlayers
		name:SetShown(present)
		if present then
			name:SetText(column == session.me and "You" or Session.PlayerName(column))
			name:SetTextColor(unpack(game.gone[column] and GREY or GOLD))
		end

		local card = game.cards[column]
		local totals = present and Rules.Totals(card)
		for _, row in ipairs(board.rows) do
			local cell = row.cells[column]
			if not cell then
				cell = CreateCell(row, column)
				row.cells[column] = cell
			end
			cell:SetShown(present)
			if present then
				local option = column == session.me and row.info.category and options[row.info.category] or nil
				cell.text:SetText(option or CellText(row, card, totals) or "")
				local color = option and GREEN or (game.gone[column] and GREY) or (row.info.total and GOLD) or WHITE
				cell.text:SetTextColor(unpack(color))
				cell.option:SetShown(option ~= nil)
				-- A cell that is not a choice lets the mouse through to the row's tooltip.
				cell:EnableMouse(option ~= nil)
			end
		end
	end

	board.columnShade:SetShown(session.phase == "play")
	board.columnShade:ClearAllPoints()
	board.columnShade:SetPoint("TOPLEFT", board.names[game.turn], "TOPLEFT", 0, 4)
	board.columnShade:SetSize(COLUMN_WIDTH - 2, (#ROWS + 1) * ROW_HEIGHT)

	board.status:SetText(rolling and "Rolling..." or StatusText(session))
	RefreshDice(session)

	local left = Rules.MAX_ROLLS - game.rolls
	local keptCount = 0
	for _ in pairs(session.kept) do
		keptCount = keptCount + 1
	end
	local rollText = "Roll"
	if session.pending and session.pending.move then
		rollText = "Sending..."
	elseif Session.IsMyTurn() then
		rollText = ("Roll (%d left)"):format(left)
	end
	board.roll:SetText(rollText)
	board.roll:SetEnabled(Session.CanAct() and not rolling and left > 0 and keptCount < Rules.NUM_DICE)

	local over = session.phase == "over"
	board.again:SetShown(over and session.mode ~= "client")
	board.drop:SetShown(not over and session.mode == "host" and game.turn ~= session.me)
end

---------------------------------------------------------------------------
-- Invite pop-up
---------------------------------------------------------------------------

local function CreateToast()
	toast = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
	toast:SetSize(320, 92)
	toast:SetPoint("TOP", 0, -160)
	toast:SetFrameStrata("DIALOG")
	toast:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		tile = true,
		tileSize = 32,
		edgeSize = 24,
		insets = { left = 6, right = 6, top = 6, bottom = 6 },
	})
	toast.text = MakeText(toast, "GameFontHighlight")
	toast.text:SetPoint("TOP", 0, -20)
	toast.warning = MakeText(toast, "GameFontNormalSmall")
	toast.warning:SetPoint("TOP", 0, -36)
	local join = MakeButton(toast, "Join", 110, function()
		toast:Hide()
		Session.Join(toast.invite)
		UI.Show()
	end)
	join:SetPoint("BOTTOMLEFT", 36, 14)
	local decline = MakeButton(toast, "No thanks", 110, function()
		toast:Hide()
		Session.Decline(toast.invite)
		UI.Refresh()
	end)
	decline:SetPoint("BOTTOMRIGHT", -36, 14)
	toast:Hide()
end

local function OnInvite(invite)
	local name = invite.host
	Print(name .. " invited you to a dice game. Type /kr to see your invites.")
	PlaySound(SOUNDKIT.TELL_MESSAGE)
	-- No pop-ups in the middle of a fight; the invite stays in the menu.
	if InCombatLockdown() then
		return
	end
	if not toast then
		CreateToast()
	end
	toast.invite = invite
	toast.text:SetText(name .. " invited you to play Keep Rollin'.")
	toast.warning:SetText(Session.current and "Joining ends the game you're in." or "")
	toast:Show()
end

---------------------------------------------------------------------------
-- Window
---------------------------------------------------------------------------

local function CreateWindow()
	window = CreateFrame("Frame", "KeepRollinFrame", UIParent, "BasicFrameTemplateWithInset")
	window:Hide()
	window:SetSize(MIN_WIDTH, HEIGHT)
	window:SetFrameStrata("HIGH")
	window:SetToplevel(true)
	window:SetClampedToScreen(true)
	window:SetMovable(true)
	window:EnableMouse(true)
	window:RegisterForDrag("LeftButton")
	window:SetScript("OnDragStart", window.StartMoving)
	window:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local point, _, relativePoint, x, y = self:GetPoint()
		KeepRollinDB.position = { point, relativePoint, x, y }
	end)
	local position = KeepRollinDB.position
	if position then
		window:SetPoint(position[1], UIParent, position[2], position[3], position[4])
	else
		window:SetPoint("CENTER")
	end
	window.TitleText:SetText("Keep Rollin'")

	window.content = CreateFrame("Frame", nil, window)
	window.content:SetPoint("TOPLEFT", 6, -26)
	window.content:SetPoint("BOTTOMRIGHT", -8, 6)

	CreateMenu()
	CreateLobby()
	CreateBoard()
	window:SetScript("OnUpdate", OnUpdate)
	window:SetScript("OnShow", function()
		PlaySound(SOUNDKIT.IG_MAINMENU_OPEN)
		UI.Refresh()
	end)
	window:SetScript("OnHide", function()
		PlaySound(SOUNDKIT.IG_MAINMENU_CLOSE)
		rolling = nil
	end)
	-- Lets Escape close the window. The game carries on without it.
	tinsert(UISpecialFrames, "KeepRollinFrame")
end

function UI.Refresh()
	if toast and toast:IsShown() then
		local current = Session.invites[toast.invite.host]
		if current ~= toast.invite then
			toast:Hide()
		end
	end
	if not window or not window:IsShown() then
		return
	end
	local session = Session.current
	local onBoard = session ~= nil and session.game ~= nil
	menu:SetShown(session == nil)
	lobby:SetShown(session ~= nil and not onBoard)
	board:SetShown(onBoard)

	local width = MIN_WIDTH
	if onBoard then
		width = math.max(width, LABEL_WIDTH + #session.game.cards * COLUMN_WIDTH + 32)
	end
	window:SetWidth(width)

	if not session then
		RefreshMenu()
	elseif onBoard then
		RefreshBoard(session)
	else
		RefreshLobby(session)
	end
end

function UI.Show()
	if not window then
		CreateWindow()
	end
	window:Show()
end

function UI.Toggle()
	if window and window:IsShown() then
		window:Hide()
	else
		UI.Show()
	end
end

-- Session calls this after anything changes.
function UI.OnSessionChanged(event, detail)
	local session = Session.current
	local shown = window and window:IsShown()

	if event == "invite" then
		OnInvite(detail)
	elseif event == "notice" then
		notice = detail
	elseif event == "ended" then
		notice = ENDINGS[detail]
		Print(notice)
	elseif event ~= "status" then
		notice = nil
	end

	if session and session.game then
		local game = session.game
		local roll = game.rolls > 0 and (game.turn .. ":" .. game.rolls) or nil
		if roll and roll ~= seenRoll and shown and event ~= "restored" then
			StartRolling(session)
		elseif not roll then
			rolling = nil
		end
		seenRoll = roll
	else
		rolling, seenRoll = nil, nil
	end

	if event == "myturn" then
		PlaySound(SOUNDKIT.READY_CHECK)
		if not shown then
			Print("It's your turn. Type /kr to open the game.")
		end
	elseif event == "over" then
		PlaySound(SOUNDKIT.IG_QUEST_LIST_COMPLETE)
		if not shown then
			Print(ResultText(session))
		end
	elseif event == "restored" and session.mode ~= "solo" then
		Print("Picking your game back up. Type /kr to open it.")
	end
	UI.Refresh()
end
