-- Ties a game to the people playing it: solo, hosting, or joined to a host.
--
-- In multiplayer the host's client owns the game. Everyone else sends the move
-- they want, the host checks it, rolls the dice, and sends the whole new state
-- back. Because each update is complete, a lost message or a /reload is fixed
-- by the next one.
--
-- Messages, after the "<protocol>:<kind>:<session id>:" prefix:
--   I  host    invite            <max players>
--   P  host    player list       <list number>:<players>:<first index>:<name,name,...>
--   S  host    game state        <state number>:<list number>:<Game.Pack text>
--   X  host    refused or ended  <reason>
--   J  player  join              <host>
--   A  player  roll or score     <state number>:R:<kept> or <state number>:C:<category>
--   R  player  resend please     <host>
--   L  player  leave
--   H  player  has the addon     on, or off when they don't take invites
--
-- Players without the addon use ordinary whispers instead; see Whisper.lua.
local _, ns = ...

local Rules, Game, Net, Whisper = ns.Rules, ns.Game, ns.Net, ns.Whisper

local Session = {}
ns.Session = Session

local INVITE_LIFETIME = 180
local RESTORE_LIFETIME = 1800
local ANSWER_TIMEOUT = 5 -- seconds before a move is sent again
local QUIET_TIMEOUT = 45 -- seconds of silence before checking on the host
local TRIES_BEFORE_WARNING = 2
local NAMES_PER_MESSAGE_LENGTH = 200

-- current = {
--   mode = "solo" | "host" | "client",
--   phase = "joining" | "lobby" | "play" | "over",
--   id, host, route,                   -- multiplayer
--   seq, rev,                          -- state and player list numbers
--   roster = {
--     { name, route = "GROUP" | "WHISPER" | "TEXT", away, left }, -- left: gone after the game ended
--   },
--   textInvites = { { name, sent } },  -- players who may not have the addon
--   removed = { [name] = true },       -- players the host dropped
--   me,                                -- my index in the roster
--   kept = { [die] = true },           -- dice I am keeping
--   game,
-- }
Session.current = nil
Session.invites = {} -- [host] = { id, host, route, expires }

local SendState, SendRoster

local function Changed(event, ...)
	ns.UI.OnSessionChanged(event, ...)
end

-- One-off text for the lobby.
function Session.Notice(text)
	Changed("notice", text)
end

local function RollDie()
	return math.random(1, 6)
end

local function NewId()
	local digits = "0123456789abcdefghijklmnopqrstuvwxyz"
	local out = {}
	for i = 1, 8 do
		local n = math.random(1, #digits)
		out[i] = digits:sub(n, n)
	end
	return table.concat(out)
end

local function FindPlayer(session, name)
	for i, player in ipairs(session.roster) do
		if player.name == name then
			return i
		end
	end
end
Session.FindPlayer = FindPlayer

-- A first name, or the full name when two players share a first name.
function Session.PlayerName(index)
	local roster = Session.current.roster
	if not roster[index] then
		return "?"
	end
	local name = roster[index].name
	local first = Net.FirstName(name)
	for i, player in ipairs(roster) do
		if i ~= index and Net.FirstName(player.name) == first then
			return name
		end
	end
	return first
end

function Session.IsMyTurn()
	local session = Session.current
	return session ~= nil and session.phase == "play" and session.game.turn == session.me
end

-- Runs after every change to the game, on every client.
local function AfterMove(session, previousTurn)
	local game = session.game
	if game.over and session.phase == "play" then
		session.phase = "over"
		Session.RecordResult(session)
		Changed("over")
	elseif session.phase == "play" and game.turn == session.me and previousTurn ~= session.me
		and session.mode ~= "solo" then
		Changed("myturn")
	else
		Changed("move")
	end
end

function Session.RecordResult(session)
	local stats = KeepRollinDB.stats
	local total = Rules.Totals(session.game.cards[session.me]).total
	session.newBest = total > stats.best
	stats.best = math.max(stats.best, total)
	stats.games = stats.games + 1
	if session.mode ~= "solo" then
		stats.multiplayer = stats.multiplayer + 1
		for _, winner in ipairs((Game.Winners(session.game))) do
			if winner == session.me then
				stats.wins = stats.wins + 1
			end
		end
	end
end

---------------------------------------------------------------------------
-- Host: sending
---------------------------------------------------------------------------

local function HasLeft(session, index)
	return session.roster[index].left or (session.game ~= nil and session.game.gone[index]) or false
end

Session.HasLeft = HasLeft

local function ToPlayers(session, replaces, ...)
	local groupDone = false
	for i, player in ipairs(session.roster) do
		if i ~= session.me and not HasLeft(session, i) and not Whisper.IsGuest(player) then
			if player.route == "WHISPER" then
				Net.Send("WHISPER", player.name, replaces, ...)
			elseif not groupDone then
				groupDone = true
				Net.Send("GROUP", nil, replaces, ...)
			end
		end
	end
end

function SendRoster(session)
	local first, names, length = 1, {}, 0
	local function Flush(nextFirst)
		-- Pieces of one list must not replace each other in the queue.
		ToPlayers(session, nil, "P", session.id, session.rev, #session.roster, first, table.concat(names, ","))
		first, names, length = nextFirst, {}, 0
	end
	for i, player in ipairs(session.roster) do
		if #names > 0 and length + #player.name > NAMES_PER_MESSAGE_LENGTH then
			Flush(i)
		end
		names[#names + 1] = player.name
		length = length + #player.name + 1
	end
	Flush()
end

function SendState(session)
	if session.game then
		ToPlayers(session, "state", "S", session.id, session.seq, session.rev, Game.Pack(session.game))
	end
end

local function HostMoved(session, previousTurn)
	session.seq = session.seq + 1
	SendState(session)
	AfterMove(session, previousTurn)
	Whisper.OnChange(session)
end

-- Makes a move for another player: "R" with the dice to keep, or "C" with a
-- category. `onMoved` runs before anybody is told. Returns whether it was legal.
function Session.MoveFor(session, index, action, value, onMoved)
	local previousTurn = session.game.turn
	local moved
	if action == "R" then
		moved = Game.Roll(session.game, index, value, RollDie)
	else
		moved = Game.Score(session.game, index, value)
	end
	if moved then
		if onMoved then
			onMoved()
		end
		HostMoved(session, previousTurn)
	end
	return moved
end

---------------------------------------------------------------------------
-- Starting, joining and leaving
---------------------------------------------------------------------------

function Session.StartSolo()
	Session.Leave()
	Session.current = {
		mode = "solo",
		phase = "play",
		roster = { { name = Net.Me() or UNKNOWN } },
		me = 1,
		kept = {},
		game = Game.New(1),
	}
	Changed("start")
end

function Session.Host()
	local me = Net.Me()
	if not me then
		return
	end
	Session.Leave()
	Session.current = {
		mode = "host",
		phase = "lobby",
		id = NewId(),
		host = me,
		seq = 0,
		rev = 1,
		roster = { { name = me } },
		removed = {},
		textInvites = {},
		me = 1,
		kept = {},
	}
	Changed("lobby")
end

-- Returns an error message, or nil when the invite is on its way.
function Session.Invite(route, target)
	local session = Session.current
	if route == "GROUP" and not Net.GroupChannel() then
		return "You aren't in a group."
	elseif route == "GUILD" and not IsInGuild() then
		return "You aren't in a guild."
	elseif route == "WHISPER" then
		target = Net.CleanName(target)
		if not target then
			return "Enter the player's full name, with the surname."
		elseif target:lower() == (Net.Me() or ""):lower() then
			return "That's you."
		end
		-- An invite is a fresh start for somebody dropped earlier.
		session.removed[target] = nil
	end
	Net.Send(route, target, "invite", "I", session.id, Game.MAX_PLAYERS)
	if route == "WHISPER" then
		Whisper.InviteIfNoAddon(session, target)
	end
end

function Session.Begin()
	local session = Session.current
	if session.mode ~= "host" or #session.roster < 2 then
		return
	end
	session.phase = "play"
	session.game = Game.New(#session.roster)
	session.game.turn = math.random(1, #session.roster)
	session.kept = {}
	session.prompted = nil
	SendRoster(session)
	Whisper.OnStart(session)
	HostMoved(session)
end

-- Back to the lobby with everybody who is still here.
function Session.Rematch()
	local session = Session.current
	if session.mode == "solo" then
		return Session.StartSolo()
	end
	local roster = {}
	for i, player in ipairs(session.roster) do
		if not HasLeft(session, i) then
			roster[#roster + 1] = player
		end
	end
	session.roster = roster
	session.me = FindPlayer(session, session.host)
	session.game = nil
	session.phase = "lobby"
	session.rev = session.rev + 1
	SendRoster(session)
	Whisper.OnRematch(session)
	Changed("lobby")
end

function Session.Join(invite)
	Session.Leave()
	Session.invites[invite.host] = nil
	Session.current = {
		mode = "client",
		phase = "joining",
		id = invite.id,
		host = invite.host,
		route = invite.route,
		seq = 0,
		rev = 0,
		roster = {},
		kept = {},
		lastHeard = GetTime(),
		pending = { sentAt = GetTime(), tries = 1 },
	}
	Session.ToHost("J", invite.host)
	Changed("joining")
end

function Session.Decline(invite)
	Session.invites[invite.host] = nil
end

function Session.Leave()
	local session = Session.current
	if not session then
		return
	end
	if session.mode == "host" then
		ToPlayers(session, nil, "X", session.id, "ended")
		Whisper.OnClosed(session)
	elseif session.mode == "client" then
		Session.ToHost("L")
	end
	Session.current = nil
	Changed("left")
end

-- Host only: take a player out of the lobby or the game.
function Session.Drop(index)
	local session = Session.current
	local player = session.roster[index]
	if session.mode ~= "host" or not player or index == session.me then
		return
	end
	session.removed[player.name] = true
	if Whisper.IsGuest(player) then
		Whisper.OnRemoved(player)
	else
		Net.Send(player.route, player.name, nil, "X", session.id, "dropped:" .. player.name)
	end
	Session.RemovePlayer(session, index)
end

function Session.RemovePlayer(session, index)
	if session.phase == "lobby" then
		table.remove(session.roster, index)
		session.me = FindPlayer(session, session.host)
		session.rev = session.rev + 1
		SendRoster(session)
		Changed("lobby")
	elseif session.phase == "over" then
		-- The result stands; they are only left out of a rematch.
		session.roster[index].left = true
		Changed("status")
	elseif not session.game.gone[index] then
		local previousTurn = session.game.turn
		Game.SetGone(session.game, index, true)
		HostMoved(session, previousTurn)
	end
end

---------------------------------------------------------------------------
-- My moves
---------------------------------------------------------------------------

function Session.CanAct()
	return Session.IsMyTurn() and not Session.current.pending
end

function Session.ToggleKept(die)
	local session = Session.current
	if Session.CanAct() and session.game.rolls > 0 and Game.CanRoll(session.game, session.me) then
		session.kept[die] = not session.kept[die] or nil
		Changed("kept")
	end
end

local function SendMove(session, ...)
	session.pending = { sentAt = GetTime(), tries = 1, move = { ... } }
	Session.ToHost("A", session.seq, ...)
	Changed("sent")
end

function Session.Roll()
	local session = Session.current
	if not Session.CanAct() or not Game.CanRoll(session.game, session.me) then
		return
	end
	if session.mode == "client" then
		SendMove(session, "R", Game.PackKept(session.kept))
	elseif Game.Roll(session.game, session.me, session.kept, RollDie) then
		Session.AfterMyMove(session, session.me)
	end
end

function Session.Score(category)
	local session = Session.current
	if not Session.CanAct() or not Game.Options(session.game, session.me)[category] then
		return
	end
	session.kept = {}
	if session.mode == "client" then
		SendMove(session, "C", category)
	elseif Game.Score(session.game, session.me, category) then
		Session.AfterMyMove(session, session.me)
	end
end

function Session.AfterMyMove(session, previousTurn)
	if session.mode == "host" then
		HostMoved(session, previousTurn)
	else
		AfterMove(session, previousTurn)
	end
end

---------------------------------------------------------------------------
-- Host: receiving
---------------------------------------------------------------------------

local hostHandlers = {}

local function Refuse(id, name, route, reason)
	Net.Send(route, name, nil, "X", id, reason .. ":" .. name)
end

-- Gives a player a seat, or their old one back. Returns the reason if it can't.
function Session.Seat(session, name, route)
	local index = FindPlayer(session, name)
	if session.removed[name] then
		return "dropped"
	elseif index then
		session.roster[index].route = route
		session.roster[index].left = nil
		if session.game and session.game.gone[index] then
			Game.SetGone(session.game, index, false)
			session.seq = session.seq + 1
		end
	elseif session.phase ~= "lobby" then
		return "started"
	elseif #session.roster >= Game.MAX_PLAYERS then
		return "full"
	else
		session.roster[#session.roster + 1] = { name = name, route = route }
		session.rev = session.rev + 1
	end
	SendRoster(session)
	SendState(session)
	Changed("lobby")
end

function hostHandlers.J(session, name, route)
	Whisper.ForgetInvite(session, name)
	local problem = Session.Seat(session, name, route)
	if problem then
		Refuse(session.id, name, route, problem)
	end
end

function hostHandlers.H(session, name, _, rest)
	Whisper.ForgetInvite(session, name)
	if rest == "off" then
		Session.Notice(name .. " has game invites turned off.")
	end
end

function hostHandlers.R(session, name, route)
	local index = FindPlayer(session, name)
	if not index or HasLeft(session, index) then
		return Refuse(session.id, name, route, "ended")
	end
	session.roster[index].route = route
	SendRoster(session)
	SendState(session)
end

function hostHandlers.L(session, name)
	local index = FindPlayer(session, name)
	if index then
		Session.RemovePlayer(session, index)
	end
end

function hostHandlers.A(session, name, _, rest)
	local index = FindPlayer(session, name)
	local seq, action, value = rest:match("^(%d+):([RC]):(%d+)$")
	if not index or not seq or session.phase ~= "play" then
		return
	end
	local moved = false
	-- A move made against an older state is a repeat of one already handled.
	if tonumber(seq) == session.seq then
		if action == "R" then
			local kept = Game.UnpackKept(value)
			moved = kept and Session.MoveFor(session, index, "R", kept)
		else
			moved = Session.MoveFor(session, index, "C", tonumber(value))
		end
	end
	if not moved then
		SendState(session)
	end
end

---------------------------------------------------------------------------
-- Joined player: sending and receiving
---------------------------------------------------------------------------

function Session.ToHost(kind, ...)
	local session = Session.current
	local target = session.route == "WHISPER" and session.host or nil
	Net.Send(session.route, target, nil, kind, session.id, ...)
end

local clientHandlers = {}

function clientHandlers.P(session, rest)
	local rev, total, first, names = rest:match("^(%d+):(%d):(%d):(.+)$")
	rev, total, first = tonumber(rev), tonumber(total), tonumber(first)
	if not rev or rev < session.rev or total > Game.MAX_PLAYERS then
		return
	end
	local incoming = session.incoming
	if not incoming or incoming.rev ~= rev then
		incoming = { rev = rev, names = {} }
		session.incoming = incoming
	end
	local index = first
	for name in names:gmatch("[^,]+") do
		incoming.names[index] = Net.CleanName(name)
		index = index + 1
	end
	local roster = {}
	for i = 1, total do
		if not incoming.names[i] then
			return -- still waiting for the rest of the list
		end
		roster[i] = { name = incoming.names[i] }
	end
	session.incoming = nil

	local isNew = rev ~= session.rev
	session.roster, session.rev = roster, rev
	session.me = FindPlayer(session, Net.Me())
	if not session.me then
		Session.current = nil
		return Changed("ended", "dropped")
	end
	if isNew then
		-- The host only changes the list in the lobby.
		session.game = nil
		session.kept = {}
		session.phase = "lobby"
	end
	if session.phase == "lobby" then
		session.pending = nil
	end
	Changed("lobby")
end

function clientHandlers.S(session, rest)
	local seq, rev, packed = rest:match("^(%d+):(%d+):(.+)$")
	seq, rev = tonumber(seq), tonumber(rev)
	if not seq or seq < session.seq then
		return
	end
	if rev ~= session.rev then
		if not session.pending or session.pending.move then
			Session.AskAgain(session)
		end
		return
	end
	local game = Game.Unpack(packed)
	if not game or #game.cards ~= #session.roster then
		return
	end
	local previous = session.game
	if previous and seq == session.seq and not session.pending then
		return -- nothing new
	end
	session.game, session.seq = game, seq
	session.pending = nil
	if session.phase == "lobby" then
		session.phase = "play"
	end
	if game.turn ~= session.me or game.rolls == 0 then
		session.kept = {}
	end
	AfterMove(session, previous and previous.turn)
end

local endings = { ended = true, dropped = true, started = true, full = true }

function clientHandlers.X(session, rest)
	-- Sent to the whole group when group chat is the route, so it can name the
	-- one player it is meant for.
	local reason, name = rest:match("^(%a+):?(.*)$")
	if name ~= "" and name ~= Net.Me() then
		return
	end
	if endings[reason] and session.phase ~= "over" then
		Session.current = nil
		Changed("ended", reason)
	elseif endings[reason] then
		session.hostLeft = true
		Changed("move")
	end
end

function Session.AskAgain(session)
	session.pending = { sentAt = GetTime(), tries = 1 }
	Session.ToHost("R", session.host)
end

---------------------------------------------------------------------------
-- Messages, failures and timers
---------------------------------------------------------------------------

local function OnInvite(id, sender, route, channel)
	if C_FriendList.IsIgnored(sender) then
		return
	end
	if channel == "WHISPER" then
		-- Tells the host not to send a written invite as well.
		Net.Send("WHISPER", sender, nil, "H", id, KeepRollinDB.allowInvites and "on" or "off")
	end
	if not KeepRollinDB.allowInvites then
		return
	end
	local session = Session.current
	if session and session.id == id then
		return
	end
	local known = Session.invites[sender]
	local invite = { id = id, host = sender, route = route, expires = GetTime() + INVITE_LIFETIME }
	Session.invites[sender] = invite
	if not known or known.id ~= id then
		Changed("invite", invite)
	end
end

function Session.OnMessage(kind, id, rest, sender, route, channel)
	local session = Session.current
	if kind == "I" then
		return OnInvite(id, sender, route, channel)
	end
	if kind == "X" and Session.invites[sender] and Session.invites[sender].id == id
		and rest:match("^ended$") then
		Session.invites[sender] = nil
	end

	local mine = session and session.id == id
	if mine and session.mode == "host" and hostHandlers[kind] then
		local index = FindPlayer(session, sender)
		if index then
			session.roster[index].away = nil
		end
		hostHandlers[kind](session, sender, route, rest)
	elseif mine and session.mode == "client" and clientHandlers[kind] and sender == session.host then
		session.lastHeard = GetTime()
		session.stalled = nil
		clientHandlers[kind](session, rest)
	elseif not mine and (kind == "J" or kind == "R") and rest == Net.Me() then
		-- Somebody is asking for a game of mine that is over or was lost.
		Refuse(id, sender, route, "ended")
	end
end

function Session.OnSendFailed(item, reason)
	local session = Session.current
	if not session or session.mode == "solo" then
		return
	end
	if session.mode == "client" then
		if reason == "nogroup" and session.route == "GROUP" then
			session.route = "WHISPER" -- the retry timer sends it again
		else
			session.stalled = true
		end
	elseif reason == "nogroup" then
		for _, player in ipairs(session.roster) do
			if player.route == "GROUP" then
				player.route = "WHISPER"
			end
		end
		SendRoster(session)
		SendState(session)
	else
		local index = item.target and FindPlayer(session, item.target)
		if index then
			session.roster[index].away = true
		elseif reason == "offline" then
			Whisper.ForgetInvite(session, item.target)
			Changed("notice", item.target .. " is offline or doesn't exist. Check the full name.")
		end
	end
	Changed("status")
end

-- Once a second: repeat unanswered moves and notice a host who went quiet.
function Session.Tick()
	local now = GetTime()
	for host, invite in pairs(Session.invites) do
		if now > invite.expires then
			Session.invites[host] = nil
			Changed("status")
		end
	end

	local session = Session.current
	if session and session.mode == "host" then
		return Whisper.Tick(session)
	end
	if not session or session.mode ~= "client" or session.phase == "over" or Net.IsLockedDown() then
		return
	end
	local pending = session.pending
	if not pending then
		if now - session.lastHeard > QUIET_TIMEOUT then
			session.lastHeard = now
			Session.AskAgain(session)
		end
		return
	end
	-- Wait longer after each try.
	if now - pending.sentAt < ANSWER_TIMEOUT * pending.tries then
		return
	end
	pending.sentAt = now
	pending.tries = math.min(pending.tries + 1, 6)
	if pending.tries > TRIES_BEFORE_WARNING then
		session.stalled = true
	end
	if session.phase == "joining" then
		Session.ToHost("J", session.host)
	elseif pending.move then
		Session.ToHost("A", session.seq, unpack(pending.move))
	else
		Session.ToHost("R", session.host)
	end
	Changed("status")
end

---------------------------------------------------------------------------
-- Surviving /reload and logging out
---------------------------------------------------------------------------

function Session.Save()
	local session = Session.current
	if session and session.phase ~= "joining" and session.phase ~= "over" then
		session.savedAt = GetServerTime()
		KeepRollinDB.sessions[Net.Me() or ""] = session
	end
end

function Session.Restore()
	local key = Net.Me() or ""
	local session = KeepRollinDB.sessions[key]
	KeepRollinDB.sessions[key] = nil
	if not session then
		return
	end
	if session.mode == "solo" then
		Session.current = session
		return Changed("restored")
	end
	if session.mode == "host" then
		session.textInvites = session.textInvites or {} -- saved by 0.1.1
	end
	if GetServerTime() - session.savedAt > RESTORE_LIFETIME then
		return
	end
	session.incoming, session.pending, session.stalled = nil, nil, nil
	session.lastHeard = GetTime()
	Session.current = session
	Changed("restored")
	-- Group information is not ready the moment the player logs in.
	C_Timer.After(3, function()
		if Session.current ~= session then
			return
		end
		if session.mode == "host" then
			SendRoster(session)
			SendState(session)
			Whisper.Prompt(session)
		else
			Session.AskAgain(session)
		end
	end)
end
