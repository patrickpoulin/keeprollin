-- Scoring rules. Pure Lua: nothing in this file touches the WoW API.
local _, ns = ...

local Rules = {}
ns.Rules = Rules

Rules.NUM_DICE = 5
Rules.MAX_ROLLS = 3
Rules.UPPER_TARGET = 63
Rules.UPPER_BONUS = 35
Rules.EXTRA_FIVE_BONUS = 100

-- Categories 1-6 are the upper section: category n scores the dice showing n.
Rules.THREE_KIND = 7
Rules.FOUR_KIND = 8
Rules.FULL_HOUSE = 9
Rules.SMALL_STRAIGHT = 10
Rules.LARGE_STRAIGHT = 11
Rules.FIVE_KIND = 12
Rules.CHANCE = 13
Rules.NUM_CATEGORIES = 13

Rules.Categories = {
	{ name = "Ones", help = "Total of all ones." },
	{ name = "Twos", help = "Total of all twos." },
	{ name = "Threes", help = "Total of all threes." },
	{ name = "Fours", help = "Total of all fours." },
	{ name = "Fives", help = "Total of all fives." },
	{ name = "Sixes", help = "Total of all sixes." },
	{ name = "Three of a Kind", help = "Three matching dice. Scores the total of all dice." },
	{ name = "Four of a Kind", help = "Four matching dice. Scores the total of all dice." },
	{ name = "Full House", help = "Three of one number and two of another. Scores 25." },
	{ name = "Small Straight", help = "Four numbers in a row. Scores 30." },
	{ name = "Large Straight", help = "Five numbers in a row. Scores 40." },
	{ name = "Keep Rollin'!", help = "Five matching dice. Scores 50, and each one after that earns a 100 point bonus." },
	{ name = "Chance", help = "Any dice. Scores the total of all dice." },
}

local function Analyse(dice)
	local counts, sum = { 0, 0, 0, 0, 0, 0 }, 0
	for i = 1, Rules.NUM_DICE do
		local face = dice[i]
		counts[face] = counts[face] + 1
		sum = sum + face
	end
	local most, hasPair, run, longestRun = 0, false, 0, 0
	for face = 1, 6 do
		local count = counts[face]
		most = math.max(most, count)
		hasPair = hasPair or count == 2
		run = count > 0 and run + 1 or 0
		longestRun = math.max(longestRun, run)
	end
	return counts, sum, most, hasPair, longestRun
end

function Rules.IsFiveOfAKind(dice)
	for i = 2, Rules.NUM_DICE do
		if dice[i] ~= dice[1] then
			return false
		end
	end
	return true
end

-- Points the dice earn in a category. With `joker`, a five of a kind counts as
-- a full house or a straight.
function Rules.Points(category, dice, joker)
	local counts, sum, most, hasPair, longestRun = Analyse(dice)
	if category <= 6 then
		return counts[category] * category
	elseif category == Rules.THREE_KIND then
		return most >= 3 and sum or 0
	elseif category == Rules.FOUR_KIND then
		return most >= 4 and sum or 0
	elseif category == Rules.FULL_HOUSE then
		return (joker or (most == 3 and hasPair)) and 25 or 0
	elseif category == Rules.SMALL_STRAIGHT then
		return (joker or longestRun >= 4) and 30 or 0
	elseif category == Rules.LARGE_STRAIGHT then
		return (joker or longestRun >= 5) and 40 or 0
	elseif category == Rules.FIVE_KIND then
		return most == 5 and 50 or 0
	end
	return sum
end

-- Returns { [category] = points } for every box the player may fill with these
-- dice. A card is { [category] = points, extraFives = n }.
--
-- A five of a kind rolled after its own box is filled follows the usual joker
-- rule: the matching upper box first, then any lower box at full value, then a
-- zero in any other upper box.
function Rules.LegalScores(card, dice)
	local options = {}
	if Rules.IsFiveOfAKind(dice) and card[Rules.FIVE_KIND] then
		local face = dice[1]
		if not card[face] then
			options[face] = Rules.Points(face, dice)
			return options
		end
		for category = 7, Rules.NUM_CATEGORIES do
			if not card[category] then
				options[category] = Rules.Points(category, dice, true)
			end
		end
		if next(options) then
			return options
		end
	end
	for category = 1, Rules.NUM_CATEGORIES do
		if not card[category] then
			options[category] = Rules.Points(category, dice)
		end
	end
	return options
end

function Rules.EarnsExtraFive(card, dice)
	return card[Rules.FIVE_KIND] == 50 and Rules.IsFiveOfAKind(dice)
end

function Rules.IsCardFull(card)
	for category = 1, Rules.NUM_CATEGORIES do
		if not card[category] then
			return false
		end
	end
	return true
end

function Rules.Totals(card)
	local upper, lower = 0, 0
	for category = 1, Rules.NUM_CATEGORIES do
		if category <= 6 then
			upper = upper + (card[category] or 0)
		else
			lower = lower + (card[category] or 0)
		end
	end
	local bonus = upper >= Rules.UPPER_TARGET and Rules.UPPER_BONUS or 0
	local extra = card.extraFives * Rules.EXTRA_FIVE_BONUS
	return {
		upper = upper,
		bonus = bonus,
		extra = extra,
		total = upper + bonus + lower + extra,
	}
end
