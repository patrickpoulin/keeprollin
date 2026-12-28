-- Lets somebody without the addon play through ordinary whispers.
--
-- The host's client does everything for them: it whispers them their dice, and
-- reads their replies ("KEEP 4 4", "FULL HOUSE") as moves. The first roll of a
-- turn has no choice in it, so the host rolls that one for them.
--
-- People also chat with the host in whispers, so anything that isn't clearly a
-- reply to the game is ignored.
local _, ns = ...

local Rules, Game, Net = ns.Rules, ns.Game, ns.Net

local Whisper = {}
ns.Whisper = Whisper

local TAG = "[Dice] "
local MAX_LENGTH = 250 -- the game cuts whispers off at 255
local ANSWER_SECONDS = 4 -- how long an addon gets to answer an invite
local FIRST_ROLL_DELAY = 1.5

-- What guests read, and every spelling they can reply with. Replies are
-- compared in capitals, with punctuation and "OF A" removed.
local BOXES = {
	{ "ONES", "ONE", "1S" },
	{ "TWOS", "TWO", "2S" },
	{ "THREES", "3S" },
	{ "FOURS", "4S" },
	{ "FIVES", "5S" },
	{ "SIXES", "SIX", "6S" },
	{ "THREE KIND", "3 KIND", "3K" },
	{ "FOUR KIND", "4 KIND", "4K" },
	{ "FULL HOUSE", "FULL", "FH" },
	{ "SMALL STRAIGHT", "SMALL", "SS" },
	{ "LARGE STRAIGHT", "LARGE", "LS" },
	{ "FIVE KIND", "5 KIND", "5K", "KEEP ROLLIN", "KEEP ROLLING" },
	{ "CHANCE" },
}
local BOX_BY_WORD = {}
for category, words in ipairs(BOXES) do
	for _, word in ipairs(words) do
		BOX_BY_WORD[word] = category
	end
end

local YES = { YES = true, Y = true, YEP = true, YEAH = true, SURE = true, OK = true, OKAY = true, JOIN = true }
local NO = { NO = true, N = true, NOPE = true, ["NO THANKS"] = true }

local lapsed = {} -- names invited to a game the host has since closed

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------

local function Say(name, text)
	Net.Whisper(name, TAG .. text)
end

-- Whispers "<intro>a, b, c", split over several messages if it is too long.
local function SayList(name, intro, items)
	local line = intro
	for i, item in ipairs(items) do
		local piece = item .. (i < #items and ", " or ".")
		if #TAG + #line + #piece > MAX_LENGTH then
			Say(name, line)
			line = ""
		end
		line = line .. piece
	end
	Say(name, line)
end

local function DiceText(dice)
	return "[" .. table.concat(dice, "] [") .. "]"
end

-- "You 45, Ann 60", with the reader first.
local function Standings(session, reader)
	local parts = { "You " .. Rules.Totals(session.game.cards[reader]).total }
	for i, card in ipairs(session.game.cards) do
		if i ~= reader and not session.game.gone[i] then
			parts[#parts + 1] = ns.Session.PlayerName(i) .. " " .. Rules.Totals(card).total
		end
	end
	return table.concat(parts, ", ")
end

-- The boxes these dice can go in, best first.
local function SortedOptions(session, index, includeZeros)
	local list = {}
	for category, points in pairs(Game.Options(session.game, index)) do
		if points > 0 or includeZeros then
			list[#list + 1] = { category = category, points = points }
		end
	end
	table.sort(list, function(a, b)
		if a.points ~= b.points then
			return a.points > b.points
		end
		return a.category < b.category
	end)
	local out = {}
	for i, option in ipairs(list) do
		out[i] = BOXES[option.category][1] .. " " .. option.points
	end
	return out
end

-- The dice to use in the "KEEP ..." example: the most common number, and the
-- higher one on a tie.
local function KeepExample(dice)
	local counts, best = {}, 1
	for _, face in ipairs(dice) do
		counts[face] = (counts[face] or 0) + 1
	end
	for face = 1, 6 do
		if (counts[face] or 0) >= (counts[best] or 0) then
			best = face
		end
	end
	return strtrim((best .. " "):rep(math.min(counts[best], Rules.NUM_DICE - 1)))
end

local function SayRoll(session, index)
	local game, name = session.game, session.roster[index].name
	Say(name, ("Roll %d of %d:  %s"):format(game.rolls, Rules.MAX_ROLLS, DiceText(game.dice)))
	local options = SortedOptions(session, index)
	local last = game.rolls == Rules.MAX_ROLLS
	if #options == 0 then
		if last then
			SayList(name, "Nothing scores this time. Pick a box to fill with 0: ", SortedOptions(session, index, true))
		else
			Say(name, ("Reply KEEP %s to keep those and roll the rest, or ROLL to roll them all.")
				:format(KeepExample(game.dice)))
		end
	elseif last then
		SayList(name, "Reply with a box to score: ", options)
	else
		SayList(name, ("Reply KEEP %s to keep those and roll the rest. Or score now: ")
			:format(KeepExample(game.dice)), options)
	end
end

local function StartTurn(session, index)
	local filled = 0
	for category = 1, Rules.NUM_CATEGORIES do
		if session.game.cards[index][category] then
			filled = filled + 1
		end
	end
	Say(session.roster[index].name, ("Your turn! Round %d of %d. Scores: %s.")
		:format(filled + 1, Rules.NUM_CATEGORIES, Standings(session, index)))
	local game = session.game
	C_Timer.After(FIRST_ROLL_DELAY, function()
		if ns.Session.current == session and session.game == game and session.phase == "play"
			and game.turn == index and game.rolls == 0 then
			ns.Session.MoveFor(session, index, "R", {})
		end
	end)
end

local function SayResult(session, index)
	local winners, best = Game.Winners(session.game)
	local names, won = {}, false
	for i, winner in ipairs(winners) do
		won = won or winner == index
		names[i] = winner == index and "you" or ns.Session.PlayerName(winner)
	end
	local text
	if #winners > 1 then
		text = ("It's a tie between %s with %d."):format(table.concat(names, " and "), best)
	else
		text = won and ("You win with %d!"):format(best) or ("%s wins with %d."):format(names[1], best)
	end
	Say(session.roster[index].name, ("Game over! %s Final scores: %s. Thanks for playing!")
		:format(text, Standings(session, index)))
end

local function SayHelp(name)
	Say(name, "Each turn you get up to 3 rolls, then fill one box. After 13 turns the highest total wins.")
	Say(name, "Reply KEEP 4 4 to keep those dice and roll the rest, ROLL to roll them all, or a box name to score.")
	Say(name, "ONES to SIXES add up that number. THREE KIND, FOUR KIND and CHANCE add up all five dice. "
		.. "FULL HOUSE 25, SMALL STRAIGHT 30, LARGE STRAIGHT 40, FIVE KIND 50.")
	Say(name, "Also: BOXES shows what your dice are worth, CARD shows your scores, QUIT leaves the game.")
end

local function SayCard(session, index)
	local name, card = session.roster[index].name, session.game.cards[index]
	local filled, open = {}, {}
	for category, words in ipairs(BOXES) do
		if card[category] then
			filled[#filled + 1] = words[1] .. " " .. card[category]
		else
			open[#open + 1] = words[1]
		end
	end
	local totals = Rules.Totals(card)
	if #filled > 0 then
		SayList(name, "Filled: ", filled)
	end
	if #open > 0 then
		SayList(name, "Still open: ", open)
	end
	local bonus = totals.bonus > 0 and "including the 35 bonus"
		or ("ONES to SIXES: %d of the %d needed for a 35 bonus"):format(totals.upper, Rules.UPPER_TARGET)
	Say(name, ("Total: %d (%s)."):format(totals.total, bonus))
end

---------------------------------------------------------------------------
-- Called by Session
---------------------------------------------------------------------------

function Whisper.IsGuest(player)
	return player.route == "TEXT"
end

local function FindInvite(session, name)
	for i, invite in ipairs(session.textInvites) do
		if strcmputf8i(invite.name, name) == 0 then
			return invite, i
		end
	end
end

function Whisper.ForgetInvite(session, name)
	local _, i = FindInvite(session, name)
	if i then
		table.remove(session.textInvites, i)
	end
end

-- An addon invite just went to this player. If no addon answers it, whisper
-- them one they can read.
function Whisper.InviteIfNoAddon(session, name)
	Whisper.ForgetInvite(session, name)
	local invite = { name = name }
	table.insert(session.textInvites, invite)
	local function Check()
		if ns.Session.current ~= session or session.phase ~= "lobby" or FindInvite(session, name) ~= invite then
			return
		elseif Net.IsLockedDown() then
			return C_Timer.After(ANSWER_SECONDS, Check)
		end
		invite.sent = true
		Say(name, "Want to play a dice game with me? You don't need an addon, we play right here in whispers. "
			.. "Reply YES to join or NO to skip.")
		ns.Session.Notice(name .. " doesn't have the addon, so I invited them by whisper.")
	end
	C_Timer.After(ANSWER_SECONDS, Check)
end

-- The host closed the game.
function Whisper.OnClosed(session)
	for _, invite in ipairs(session.textInvites) do
		if invite.sent then
			lapsed[#lapsed + 1] = invite.name
		end
	end
	for i, player in ipairs(session.roster) do
		if Whisper.IsGuest(player) and not ns.Session.HasLeft(session, i) and session.phase ~= "over" then
			Say(player.name, "The host closed the game. Thanks for playing!")
		end
	end
end

function Whisper.OnRemoved(player)
	Say(player.name, "The host took you out of the game.")
end

function Whisper.OnStart(session)
	for i, player in ipairs(session.roster) do
		if Whisper.IsGuest(player) then
			local others = {}
			for j in ipairs(session.roster) do
				if j ~= i then
					others[#others + 1] = ns.Session.PlayerName(j)
				end
			end
			Say(player.name, ("Game on! You're playing against %s. I'll whisper you when it's your turn. "
				.. "Reply HELP for the rules."):format(table.concat(others, ", ")))
		end
	end
end

function Whisper.OnRematch(session)
	for _, player in ipairs(session.roster) do
		if Whisper.IsGuest(player) then
			Say(player.name, "We're about to play again, and you're in. Reply QUIT if you'd rather not.")
		end
	end
end

-- Runs on the host after every change to the game.
function Whisper.OnChange(session)
	local game = session.game
	if session.phase == "over" then
		for i, player in ipairs(session.roster) do
			if Whisper.IsGuest(player) and not game.gone[i] then
				SayResult(session, i)
			end
		end
		return
	end
	if not Whisper.IsGuest(session.roster[game.turn]) then
		session.prompted = nil
		return
	end
	-- Other players leaving is also a change, but not one to repeat the dice for.
	local boxes = 0
	for category = 1, Rules.NUM_CATEGORIES do
		boxes = boxes + (game.cards[game.turn][category] and 1 or 0)
	end
	local moment = ("%d:%d:%d"):format(game.turn, boxes, game.rolls)
	if session.prompted ~= moment then
		session.prompted = moment
		session.confirm = nil
		Whisper.Prompt(session)
	end
end

-- Tells the guest whose turn it is where they are, or does nothing if it isn't
-- a guest's turn.
function Whisper.Prompt(session)
	local game = session.game
	if session.mode ~= "host" or session.phase ~= "play" or not Whisper.IsGuest(session.roster[game.turn]) then
		return
	end
	if game.rolls == 0 then
		StartTurn(session, game.turn)
	else
		SayRoll(session, game.turn)
	end
end

-- Whispers sent to the host during a boss fight can't be read, so ask again
-- once it is over.
function Whisper.Tick(session)
	local locked = Net.IsLockedDown()
	if session.wasLocked and not locked and not Net.HasWhispersWaiting() then
		local game = session.game
		if session.phase == "play" and game.rolls > 0 and Whisper.IsGuest(session.roster[game.turn]) then
			Say(session.roster[game.turn].name, "I was in a fight and may have missed your reply. Here's your roll again.")
			Whisper.Prompt(session)
		end
	end
	session.wasLocked = locked or nil
end

---------------------------------------------------------------------------
-- Replies
---------------------------------------------------------------------------

-- Returns the dice to keep as { [die] = true }, or nil if they don't have them.
local function KeptFromFaces(dice, faces)
	local kept = {}
	for face in faces:gmatch("%d") do
		local found
		for i, value in ipairs(dice) do
			if value == tonumber(face) and not kept[i] then
				found = i
				break
			end
		end
		if not found then
			return nil
		end
		kept[found] = true
	end
	return kept
end

local function Keep(session, index, faces)
	local game, name = session.game, session.roster[index].name
	if game.rolls == Rules.MAX_ROLLS then
		return SayList(name, "No rolls left. Reply with a box to score: ", SortedOptions(session, index, true))
	end
	local kept = KeptFromFaces(game.dice, faces)
	if not kept then
		return Say(name, ("You don't have those dice. You have %s. Reply like this: KEEP %s")
			:format(DiceText(game.dice), KeepExample(game.dice)))
	elseif #faces:gsub("%D", "") == Rules.NUM_DICE then
		return SayList(name, "To keep all five, reply with a box to score: ", SortedOptions(session, index, true))
	end
	ns.Session.MoveFor(session, index, "R", kept)
end

local function Score(session, index, category)
	local name, card = session.roster[index].name, session.game.cards[index]
	local options = Game.Options(session.game, index)
	local points = options[category]
	local word = BOXES[category][1]
	if not points then
		return SayList(name, card[category] and ("You already filled %s. You can pick: "):format(word)
			or "With these dice you have to pick from: ", SortedOptions(session, index, true))
	end
	local best = 0
	for _, value in pairs(options) do
		best = math.max(best, value)
	end
	-- A 0 is usually a slip, unless nothing else scores either.
	if points == 0 and best > 0 and session.confirm ~= category then
		session.confirm = category
		return Say(name, ("%s would score 0 with these dice. Reply %s again if you're sure."):format(word, word))
	end
	local extra = Rules.EarnsExtraFive(card, session.game.dice)
	ns.Session.MoveFor(session, index, "C", category, function()
		Say(name, ("%d points in %s%s. Your total is %d."):format(points, word,
			extra and ", plus 100 for another five of a kind" or "", Rules.Totals(card).total))
	end)
end

local function OnInviteReply(session, name, text)
	if NO[text] then
		Whisper.ForgetInvite(session, name)
		Say(name, "No problem, maybe next time!")
		ns.Session.Notice(name .. " said no thanks.")
	elseif YES[text] then
		Whisper.ForgetInvite(session, name)
		local problem = ns.Session.Seat(session, name, "TEXT")
		if problem == "full" then
			Say(name, "Sorry, the game filled up.")
		elseif problem then
			Say(name, "Sorry, the game already started.")
		else
			Say(name, "You're in! The game starts when everyone is ready. Reply HELP for the rules.")
			ns.Session.Notice(name .. " joined by whisper.")
		end
	end
end

local function OnGuestReply(session, index, text)
	local name, game = session.roster[index].name, session.game
	if text == "HELP" or text == "RULES" then
		return SayHelp(name)
	elseif text == "QUIT" or text == "STOP" or text == "LEAVE" then
		Say(name, "You've left the game. Thanks for playing!")
		return ns.Session.RemovePlayer(session, index)
	elseif session.phase ~= "play" then
		return
	elseif text == "CARD" or text == "SCORES" then
		return SayCard(session, index)
	end

	local faces = text:match("^KEEP ([%d ]+)$") or text:match("^[1-6][1-6 ]*$")
	local rollAll = text == "ROLL" or text == "ROLL ALL" or text == "REROLL" or text == "KEEP NONE"
	local category = BOX_BY_WORD[text] or BOX_BY_WORD[text:match("^SCORE (.+)$") or ""]
	local wantsKeep = text:match("^KEEP") ~= nil
	if not (faces or rollAll or category or wantsKeep or text == "BOXES") then
		return -- just chatting
	elseif game.turn ~= index then
		if text:match("^%d") then
			return
		end
		return Say(name, ("It's %s's turn. I'll whisper you when it's yours."):format(ns.Session.PlayerName(game.turn)))
	elseif game.rolls == 0 then
		return -- their first roll is on its way
	elseif text == "BOXES" then
		SayList(name, "Your dice are worth: ", SortedOptions(session, index, true))
	elseif category then
		Score(session, index, category)
	elseif rollAll then
		Keep(session, index, "")
	elseif faces then
		Keep(session, index, faces)
	elseif text == "KEEP ALL" then
		SayList(name, "To keep all five, reply with a box to score: ", SortedOptions(session, index, true))
	else
		Say(name, ("Reply with the numbers to keep, like this: KEEP %s"):format(KeepExample(game.dice)))
	end
end

function Whisper.OnWhisper(text, sender)
	if issecretvalue(text) or issecretvalue(sender) then
		return
	end
	local name = Net.CleanName(sender)
	-- Another host's game messages are not replies.
	if not name or text:sub(1, #TAG) == TAG then
		return
	end
	text = strtrim((text:upper():gsub("[%p]", " "):gsub(" OF A ", " "):gsub("%s+", " ")))

	local session = ns.Session.current
	if session and session.mode == "host" then
		if FindInvite(session, name) and FindInvite(session, name).sent then
			return OnInviteReply(session, name, text)
		end
		local index = ns.Session.FindPlayer(session, name)
		local player = index and session.roster[index]
		if player and Whisper.IsGuest(player) and not ns.Session.HasLeft(session, index) then
			local wasAway = player.away
			player.away = nil
			OnGuestReply(session, index, text)
			if wasAway and session.phase == "play" and session.game.turn == index then
				Whisper.Prompt(session)
			end
			return
		end
	end
	for i, invited in ipairs(lapsed) do
		if strcmputf8i(invited, name) == 0 and (YES[text] or NO[text]) then
			table.remove(lapsed, i)
			if YES[text] then
				Say(name, "Sorry, that game has closed.")
			end
			return
		end
	end
end

-- "No player named 'X' is currently playing."
function Whisper.OnSystemMessage(text)
	local session = ns.Session.current
	if issecretvalue(text) or not session or session.mode ~= "host" then
		return
	end
	for _, player in ipairs(session.roster) do
		if Whisper.IsGuest(player) and text == ERR_CHAT_PLAYER_NOT_FOUND_S:format(player.name) then
			player.away = true
			ns.Session.Notice(player.name .. " is offline.")
		end
	end
	for i, invite in ipairs(session.textInvites) do
		if text == ERR_CHAT_PLAYER_NOT_FOUND_S:format(invite.name) then
			table.remove(session.textInvites, i)
			return ns.Session.Notice(invite.name .. " is offline or doesn't exist. Check the full name.")
		end
	end
end
