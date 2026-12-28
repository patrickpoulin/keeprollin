-- Run from the repository root: lua5.1 tests/run.lua
package.path = "tests/?.lua;" .. package.path
local FakeWoW = require("fake_wow")

local tests, failures = {}, 0

local function test(name, run)
	tests[#tests + 1] = { name = name, run = run }
end

local function equal(actual, expected, what)
	if actual ~= expected then
		error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
	end
end

local rulesNs = {}
for _, file in ipairs({ "Rules", "Game" }) do
	assert(loadfile("KeepRollin/" .. file .. ".lua"))("KeepRollin", rulesNs)
end
local Rules, Game = rulesNs.Rules, rulesNs.Game

local function Count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

---------------------------------------------------------------------------
-- Rules
---------------------------------------------------------------------------

test("each category scores correctly", function()
	local cases = {
		{ 1, { 1, 1, 2, 3, 1 }, 3 }, { 6, { 6, 6, 6, 6, 1 }, 24 }, { 2, { 1, 3, 4, 5, 6 }, 0 },
		{ 7, { 3, 3, 3, 4, 5 }, 18 }, { 7, { 3, 3, 2, 4, 5 }, 0 },
		{ 8, { 2, 2, 2, 2, 5 }, 13 }, { 8, { 2, 2, 2, 5, 5 }, 0 }, { 8, { 4, 4, 4, 4, 4 }, 20 },
		{ 9, { 2, 2, 5, 5, 5 }, 25 }, { 9, { 2, 2, 5, 5, 6 }, 0 }, { 9, { 5, 5, 5, 5, 2 }, 0 },
		{ 9, { 5, 5, 5, 5, 5 }, 0 },
		{ 10, { 1, 2, 3, 4, 6 }, 30 }, { 10, { 3, 4, 4, 5, 6 }, 30 }, { 10, { 2, 3, 4, 5, 6 }, 30 },
		{ 10, { 1, 2, 3, 5, 6 }, 0 },
		{ 11, { 5, 4, 3, 2, 1 }, 40 }, { 11, { 2, 3, 4, 5, 6 }, 40 }, { 11, { 1, 2, 3, 4, 6 }, 0 },
		{ 12, { 6, 6, 6, 6, 6 }, 50 }, { 12, { 6, 6, 6, 6, 5 }, 0 },
		{ 13, { 1, 2, 3, 4, 6 }, 16 },
	}
	for _, case in ipairs(cases) do
		equal(Rules.Points(case[1], case[2]), case[3], Rules.Categories[case[1]].name .. " " .. table.concat(case[2]))
	end
end)

test("a second five of a kind follows the joker rule", function()
	local fours = { 4, 4, 4, 4, 4 }
	local card = { extraFives = 0, [12] = 50 }
	local options = Rules.LegalScores(card, fours)
	equal(Count(options), 1, "forced boxes")
	equal(options[4], 20, "matching upper box")
	card[4] = 12
	options = Rules.LegalScores(card, fours)
	equal(options[9], 25, "joker full house")
	equal(options[10], 30, "joker small straight")
	equal(options[11], 40, "joker large straight")
	equal(options[1], nil, "upper boxes are closed while a lower one is open")
	for category = 7, 13 do card[category] = card[category] or 0 end
	options = Rules.LegalScores(card, fours)
	equal(options[1], 0, "zero in another upper box")
	equal(Rules.EarnsExtraFive(card, fours), true, "bonus after a 50")
	card[12] = 0
	equal(Rules.EarnsExtraFive(card, fours), false, "no bonus after a zero")
end)

test("a perfect game totals 1575", function()
	local game = Game.New(1)
	local function Turn(dice, category)
		local i = 0
		assert(Game.Roll(game, 1, {}, function() i = i + 1 return dice[i] end))
		assert(Game.Score(game, 1, category))
	end
	Turn({ 6, 6, 6, 6, 6 }, 12)
	for face = 1, 6 do Turn({ face, face, face, face, face }, face) end
	for _, category in ipairs({ 7, 8, 9, 10, 11, 13 }) do Turn({ 6, 6, 6, 6, 6 }, category) end
	equal(game.over, true, "over")
	equal(Rules.Totals(game.cards[1]).total, 1575, "total")
	equal(Game.Pack(Game.Unpack(Game.Pack(game))), Game.Pack(game), "round trip")
end)

test("upper bonus starts at 63", function()
	local card = { extraFives = 0, 3, 6, 9, 12, 15, 18 }
	equal(Rules.Totals(card).total, 98, "63 + 35")
	card[1] = 2
	equal(Rules.Totals(card).total, 62, "no bonus at 62")
end)

---------------------------------------------------------------------------
-- Game
---------------------------------------------------------------------------

test("illegal moves are refused", function()
	local game = Game.New(2)
	local die = function() return 3 end
	equal(Game.Score(game, 1, 13), false, "score before rolling")
	equal(Game.Roll(game, 2, {}, die), false, "roll out of turn")
	assert(Game.Roll(game, 1, {}, die))
	equal(Game.Roll(game, 1, { true, true, true, true, true }, die), false, "keep every die")
	assert(Game.Roll(game, 1, { true }, die) and Game.Roll(game, 1, {}, die))
	equal(Game.Roll(game, 1, {}, die), false, "fourth roll")
	equal(Game.Score(game, 1, 99), false, "unknown box")
	assert(Game.Score(game, 1, 13))
	equal(game.turn, 2, "next player")
end)

test("kept dice do not change", function()
	local game = Game.New(1)
	Game.Roll(game, 1, {}, function() return 2 end)
	Game.Roll(game, 1, { [2] = true, [5] = true }, function() return 6 end)
	equal(table.concat(game.dice), "62662", "dice")
end)

test("garbage states are rejected", function()
	local good = Game.Pack(Game.New(3))
	assert(Game.Unpack(good))
	for _, bad in ipairs({
		"", "x", good .. "1", good:sub(1, -2), (good:gsub("^0/1", "0/6")), (good:gsub("11111", "11711")),
		(good:gsub("/00/", "/90/")), (good:gsub("/00/", "/1D/")), (good:gsub("00000", "00002")),
	}) do
		equal(Game.Unpack(bad), nil, bad)
	end
end)

---------------------------------------------------------------------------
-- Playing through the real window
---------------------------------------------------------------------------

local function State(client)
	return client.session.current
end

-- Plays one turn for a client: roll, sometimes keep dice, score the best box.
local function PlayTurn(server, client)
	local rolls = math.random(1, 3)
	for roll = 1, rolls do
		client.session.Roll()
		server:Advance(1)
		if not client.session.IsMyTurn() then return end
		if roll < rolls and State(client).game.rolls > 0 then
			client.session.ToggleKept(math.random(1, 5))
		end
	end
	local best, bestPoints
	for category, points in pairs(Game.Options(State(client).game, State(client).me)) do
		if not bestPoints or points > bestPoints then best, bestPoints = category, points end
	end
	if best then client.session.Score(best) end
	server:Advance(1)
end

local function PlayToEnd(server, clients)
	for _ = 1, 2000 do
		local playing = false
		for _, client in ipairs(clients) do
			local session = State(client)
			if session and session.phase == "play" then
				playing = true
				if client.session.CanAct() then PlayTurn(server, client) end
			end
		end
		if not playing then return end
		server:Advance(1)
	end
	error("the game never finished")
end

local function SameGame(clients)
	local packed = Game.Pack(State(clients[1]).game)
	for _, client in ipairs(clients) do
		equal(Game.Pack(State(client).game), packed, client.name .. "'s state")
	end
end

-- Host invites, everyone else accepts through the pop-up, host starts.
local function StartGame(server, clients, invite)
	clients[1]:Slash()
	clients[1]:Press("Play with others")
	invite(clients[1])
	server:Advance(1)
	for i = 2, #clients do
		clients[i]:Press("Join")
		server:Advance(1)
	end
	server:Advance(15)
	clients[1]:Press("Start game")
	server:Advance(3)
	for _, client in ipairs(clients) do
		equal(State(client).phase, "play", client.name .. " phase")
	end
end

local function Party(server, names, options)
	local clients = {}
	for i, name in ipairs(names) do
		clients[i] = server:AddClient(name, options or { group = "party" })
	end
	return clients
end

local function InviteGroup(client) client:Press("Invite my group") end

test("a solo game plays to the end by clicking", function()
	local server = FakeWoW.NewServer()
	local client = server:AddClient("Ann Rivers")
	client:Slash()
	client:Press("Play solo")
	for _ = 1, 13 do
		client:Press("Roll (3 left)")
		server:Advance(1)
		client:Press("Roll (2 left)")
		server:Advance(1)
		local clicked = false
		local function ClickOption(widget)
			if clicked or not widget.shown then return end
			if widget.option and widget.option.shown then
				clicked = true
				return widget:Click()
			end
			for _, child in ipairs(widget.children) do ClickOption(child) end
		end
		ClickOption(client.env.KeepRollinFrame)
		assert(clicked, "no box to click")
	end
	equal(State(client).phase, "over", "phase")
	equal(client.env.KeepRollinDB.stats.games, 1, "games finished")
	equal(server.sent, 0, "messages sent")
	client:Press("Play again")
	equal(State(client).phase, "play", "second game")
end)

test("a solo game survives a reload", function()
	local server = FakeWoW.NewServer()
	local client = server:AddClient("Ann Rivers")
	client.session.StartSolo()
	client.session.Roll()
	client.session.ToggleKept(2)
	local before = Game.Pack(State(client).game)
	client:Logout()
	client:Login()
	equal(Game.Pack(State(client).game), before, "state")
	equal(State(client).kept[2], true, "kept die")
end)

test("a six player party game stays in sync, then a rematch", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, {
		"Ann Rivers", "Bob Rivers", "Cat Rivers", "Dan Rivers", "Eve Rivers", "Fay Rivers",
	}, { group = "raid" })
	StartGame(server, clients, InviteGroup)
	for _, client in ipairs(clients) do
		if not client.env.KeepRollinFrame then client:Slash() end
	end
	PlayToEnd(server, clients)
	SameGame(clients)
	local wins = 0
	for _, client in ipairs(clients) do wins = wins + client.env.KeepRollinDB.stats.wins end
	assert(wins >= 1, "nobody won")
	clients[6]:Press("Leave game")
	server:Advance(2)
	clients[1]:Press("Play again")
	server:Advance(3)
	clients[1]:Press("Start game")
	server:Advance(3)
	clients[6] = nil
	equal(#State(clients[1]).game.cards, 5, "rematch players")
	PlayToEnd(server, clients)
	SameGame(clients)
end)

test("guild and whisper invites play over whispers", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers" }, { guild = "g" })
	clients[3] = server:AddClient("Zoe Rivers")
	StartGame(server, clients, function(host)
		host:Press("Invite my guild")
		equal(host.session.Invite("WHISPER", " Zoe  Rivers "), nil, "invite by full name")
	end)
	PlayToEnd(server, clients)
	SameGame(clients)
end)

test("lost messages are recovered", function()
	math.randomseed(7)
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers", "Cat Rivers" })
	StartGame(server, clients, InviteGroup)
	server.drop = function() return math.random() < 0.25 end
	PlayToEnd(server, clients)
	server.drop = nil
	SameGame(clients)
end)

test("the game waits out a messaging lockdown", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers" })
	StartGame(server, clients, InviteGroup)
	for _, client in ipairs(clients) do client.lockdown = true end
	for _, client in ipairs(clients) do client.session.Roll() end
	server:Advance(120)
	for _, client in ipairs(clients) do client.lockdown = nil end
	server:Advance(15)
	SameGame(clients)
	equal(State(clients[1]).game.rolls, 1, "one roll")
	PlayToEnd(server, clients)
	SameGame(clients)
end)

test("host and player can both reload mid-game", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers" })
	StartGame(server, clients, InviteGroup)
	for _, client in ipairs(clients) do PlayTurn(server, client) end
	for _, client in ipairs(clients) do
		client:Logout()
		server:Advance(5)
		client:Login()
		server:Advance(10)
		SameGame(clients)
	end
	PlayToEnd(server, clients)
	SameGame(clients)
end)

test("players can leave or be removed", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers", "Cat Rivers" })
	StartGame(server, clients, InviteGroup)
	clients[2].session.Leave()
	server:Advance(2)
	equal(State(clients[1]).game.gone[2], true, "Bob left")
	clients[1].session.Drop(3)
	server:Advance(2)
	equal(State(clients[3]), nil, "Cat was removed")
	equal(clients[1].session.IsMyTurn(), true, "turn comes back to the host")
	PlayToEnd(server, { clients[1] })
	equal(#Game.Winners(State(clients[1]).game), 1, "winners")
end)

test("the host ending the game tells everyone", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers" })
	StartGame(server, clients, InviteGroup)
	clients[1].session.Leave()
	server:Advance(2)
	equal(State(clients[2]), nil, "Bob's session")
end)

test("the game carries on by whisper when the group breaks up", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers" })
	StartGame(server, clients, InviteGroup)
	for _, client in ipairs(clients) do client.group = nil end
	PlayToEnd(server, clients)
	SameGame(clients)
end)

test("late, uninvited and out of turn messages do nothing", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers" })
	StartGame(server, clients, InviteGroup)
	local mallory = server:AddClient("Mal Rivers")
	local id, before = State(clients[1]).id, Game.Pack(State(clients[1]).game)
	local waiting = clients[1].session.IsMyTurn() and clients[2] or clients[1]
	waiting.session.Roll()
	for _, text in ipairs({
		"1:A:" .. id .. ":1:R:00000", "1:J:" .. id .. ":Ann Rivers", "1:X:" .. id .. ":ended", "1:L:" .. id,
		"1:S:" .. id .. ":99:1:" .. before, "1:P:" .. id .. ":9:1:1:Mal Rivers", "junk", "1:S:" .. id, "9:A:" .. id,
	}) do
		for _, client in ipairs(clients) do
			server:Send(mallory, "KEEPROLLIN", text, "WHISPER", client.name)
		end
	end
	server:Advance(3)
	SameGame(clients)
	equal(Game.Pack(State(clients[1]).game), before, "state")
end)

test("invites respect the setting and the ignore list", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Bob Rivers", "Cat Rivers" })
	clients[2].env.KeepRollinDB.allowInvites = false
	clients[3].ignored["Ann Rivers"] = true
	clients[1].session.Host()
	clients[1].session.Invite("GROUP")
	server:Advance(2)
	equal(next(clients[2].session.invites), nil, "invites turned off")
	equal(next(clients[3].session.invites), nil, "ignored player")
end)

test("players who share a first name are told apart", function()
	local server = FakeWoW.NewServer()
	local clients = Party(server, { "Ann Rivers", "Ann Stone", "Bob Rivers" })
	StartGame(server, clients, InviteGroup)
	equal(State(clients[2]).me, 2, "the second Ann's seat")
	equal(clients[1].session.PlayerName(2), "Ann Stone", "shared first name")
	equal(clients[1].session.PlayerName(3), "Bob", "unique first name")
	PlayToEnd(server, clients)
	SameGame(clients)
end)

---------------------------------------------------------------------------

math.randomseed(os.time())
for _, case in ipairs(tests) do
	local ok, problem = xpcall(case.run, debug.traceback)
	print((ok and "ok    " or "FAIL  ") .. case.name)
	if not ok then
		failures = failures + 1
		print(problem)
	end
end
print(("%d of %d tests passed"):format(#tests - failures, #tests))
os.exit(failures == 0 and 0 or 1)
