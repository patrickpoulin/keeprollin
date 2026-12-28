-- One game's state and the moves that change it. A game is a plain table, so it
-- can go straight into saved variables, and it packs into one short string, so
-- a whole game fits in a single addon message.
local _, ns = ...

local Rules = ns.Rules

local Game = {}
ns.Game = Game

Game.MAX_PLAYERS = 6

function Game.New(numPlayers)
	local game = {
		turn = 1,
		rolls = 0, -- rolls used this turn
		dice = { 1, 1, 1, 1, 1 }, -- meaningless while rolls == 0
		kept = {}, -- dice that sat out the latest roll
		cards = {},
		gone = {}, -- players who left
		over = false,
	}
	for i = 1, numPlayers do
		game.cards[i] = { extraFives = 0 }
	end
	return game
end

local function CanPlay(game, player)
	return not game.gone[player] and not Rules.IsCardFull(game.cards[player])
end

local function NextTurn(game)
	game.rolls = 0
	game.kept = {}
	for step = 1, #game.cards do
		local player = (game.turn + step - 1) % #game.cards + 1
		if CanPlay(game, player) then
			game.turn = player
			return
		end
	end
	game.over = true
end

function Game.CanRoll(game, player)
	return not game.over and game.turn == player and game.rolls < Rules.MAX_ROLLS
end

-- `kept` is { [dieIndex] = true } and is ignored on the first roll of a turn.
function Game.Roll(game, player, kept, rollDie)
	if not Game.CanRoll(game, player) then
		return false
	end
	local newKept, rolled = {}, 0
	for i = 1, Rules.NUM_DICE do
		if game.rolls > 0 and kept[i] then
			newKept[i] = true
		else
			rolled = rolled + 1
		end
	end
	if rolled == 0 then
		return false
	end
	for i = 1, Rules.NUM_DICE do
		if not newKept[i] then
			game.dice[i] = rollDie()
		end
	end
	game.kept = newKept
	game.rolls = game.rolls + 1
	return true
end

function Game.Options(game, player)
	if game.over or game.turn ~= player or game.rolls == 0 then
		return {}
	end
	return Rules.LegalScores(game.cards[player], game.dice)
end

function Game.Score(game, player, category)
	local points = Game.Options(game, player)[category]
	if not points then
		return false
	end
	local card = game.cards[player]
	if Rules.EarnsExtraFive(card, game.dice) then
		card.extraFives = card.extraFives + 1
	end
	card[category] = points
	game.lastPlayer, game.lastCategory = player, category
	NextTurn(game)
	return true
end

function Game.SetGone(game, player, gone)
	game.gone[player] = gone or nil
	if gone and not game.over and game.turn == player then
		NextTurn(game)
	end
end

-- Returns the winning player indexes (more than one on a tie) and their score.
-- Players who left cannot win.
function Game.Winners(game)
	local best, winners = -1, {}
	for i, card in ipairs(game.cards) do
		local total = Rules.Totals(card).total
		if not game.gone[i] then
			if total > best then
				best, winners = total, { i }
			elseif total == best then
				winners[#winners + 1] = i
			end
		end
	end
	return winners, best
end

---------------------------------------------------------------------------
-- Packing. Fields are joined with "/", and each card is a fixed 15 characters:
-- a left/present flag, 13 boxes, and the extra five of a kind count.
---------------------------------------------------------------------------

local DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
local CARD_LENGTH = Rules.NUM_CATEGORIES + 2

local function ToChar(value)
	return DIGITS:sub(value + 1, value + 1)
end

local function FromChar(char)
	local index = char ~= "" and DIGITS:find(char, 1, true)
	return index and index - 1
end

function Game.PackKept(kept)
	local out = {}
	for i = 1, Rules.NUM_DICE do
		out[i] = kept[i] and "1" or "0"
	end
	return table.concat(out)
end

function Game.UnpackKept(text)
	if not text or not text:match("^[01][01][01][01][01]$") then
		return nil
	end
	local kept = {}
	for i = 1, Rules.NUM_DICE do
		kept[i] = text:sub(i, i) == "1" or nil
	end
	return kept
end

function Game.Pack(game)
	local cards = {}
	for i, card in ipairs(game.cards) do
		local out = { game.gone[i] and "x" or "." }
		for category = 1, Rules.NUM_CATEGORIES do
			out[#out + 1] = card[category] and ToChar(card[category]) or "-"
		end
		out[#out + 1] = ToChar(card.extraFives)
		cards[i] = table.concat(out)
	end
	return table.concat({
		game.over and 1 or 0,
		game.turn,
		game.rolls,
		table.concat(game.dice),
		Game.PackKept(game.kept),
		(game.lastPlayer or 0) .. ToChar(game.lastCategory or 0),
		table.concat(cards),
	}, "/")
end

-- Returns nil for anything malformed: the text comes from another player.
function Game.Unpack(text)
	local over, turn, rolls, dice, kept, last, cards =
		text:match("^([01])/([1-6])/([0-3])/([1-6]+)/([01]+)/(%d%w)/([%w%.%-]+)$")
	if not over or #dice ~= Rules.NUM_DICE or #cards % CARD_LENGTH ~= 0 then
		return nil
	end
	local numPlayers = #cards / CARD_LENGTH
	turn = tonumber(turn)
	kept = Game.UnpackKept(kept)
	if numPlayers > Game.MAX_PLAYERS or turn > numPlayers or not kept then
		return nil
	end

	local game = Game.New(numPlayers)
	game.over = over == "1"
	game.turn = turn
	game.rolls = tonumber(rolls)
	game.kept = kept
	for i = 1, Rules.NUM_DICE do
		game.dice[i] = tonumber(dice:sub(i, i))
	end

	local lastPlayer, lastCategory = tonumber(last:sub(1, 1)), FromChar(last:sub(2, 2))
	if lastPlayer > 0 then
		if lastPlayer > numPlayers or lastCategory < 1 or lastCategory > Rules.NUM_CATEGORIES then
			return nil
		end
		game.lastPlayer, game.lastCategory = lastPlayer, lastCategory
	end

	for i = 1, numPlayers do
		local offset = (i - 1) * CARD_LENGTH
		local card = game.cards[i]
		game.gone[i] = cards:sub(offset + 1, offset + 1) == "x" or nil
		for category = 1, Rules.NUM_CATEGORIES do
			local char = cards:sub(offset + 1 + category, offset + 1 + category)
			if char ~= "-" then
				card[category] = FromChar(char)
				if not card[category] then
					return nil
				end
			end
		end
		card.extraFives = FromChar(cards:sub(offset + CARD_LENGTH, offset + CARD_LENGTH))
		if not card.extraFives then
			return nil
		end
	end
	if game.lastPlayer and not game.cards[game.lastPlayer][game.lastCategory] then
		return nil
	end
	return game
end
