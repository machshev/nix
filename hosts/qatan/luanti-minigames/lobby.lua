-- The open game, and the menu for it: the Games inventory tab, or /games.
--
-- minigames.lobby is {game, host, center, axis, settings, names, bases,
-- points, teams, starting, ...}; games keep what the host set up in it too.

local mg = minigames
local F = minetest.formspec_escape

local viewing = {} -- [name] = true while the /games form is open
local leaving = {} -- [name] = true while disconnecting

local function in_lobby(name)
	return mg.lobby and table.indexof(mg.lobby.names, name) > 0
end

local function is_host(name)
	return mg.lobby and (mg.lobby.host == name or minetest.check_player_privs(name, {server = true}))
end

-- All of these return an error message, or nil.
local actions = {}

function actions.open(player, game)
	if mg.lobby then return "A game is already open. Join that one." end
	local name = player:get_player_name()
	local def = mg.games[game]
	-- Bases go left and right of where the host is looking.
	local yaw = player:get_look_horizontal()
	mg.lobby = {
		game = game,
		host = name,
		center = vector.round(player:get_pos()),
		axis = vector.new(math.cos(yaw), 0, math.sin(yaw)),
		settings = {},
		names = {name},
		bases = {},
		points = {},
		teams = {}, -- [name] = team, for those who picked one
	}
	for _, key in ipairs(def.settings) do
		mg.lobby.settings[key] = def.defaults and def.defaults[key] or mg.settings[key].default
	end
	mg.say_all(("%s opened a game of %s! Join in the Games tab of your inventory, or type /games join")
		:format(name, def.title))
end

function actions.join(player)
	local name = player:get_player_name()
	if not mg.lobby then return "No game is open. Open one in the Games tab." end
	if in_lobby(name) then return "You have already joined." end
	table.insert(mg.lobby.names, name)
	mg.say_all(name .. " joined " .. mg.games[mg.lobby.game].title .. ".")
	if mg.match then mg.say(name, "A match is being played. You're in the next one.") end
end

function actions.leave(player)
	local name = player:get_player_name()
	if not in_lobby(name) then return "You aren't in a game." end
	table.remove(mg.lobby.names, table.indexof(mg.lobby.names, name))
	mg.lobby.teams[name] = nil
	if mg.match and mg.match.players[name] then
		mg.exit(player)
		mg.match.def.check()
	end
	if #mg.lobby.names == 0 then
		if mg.match then mg.finish("The match was stopped.") end
		mg.lobby = nil
		mg.say_all("The game was closed.")
	else
		mg.say_all(name .. " left the game.")
		if mg.lobby.host == name then
			mg.lobby.host = mg.lobby.names[1]
			mg.say(mg.lobby.host, "You are the host now.")
		end
	end
end

-- Picks a team, or "any". During a match it's for the next one.
function actions.team(player, team)
	local name = player:get_player_name()
	if not in_lobby(name) then return "Join the game first." end
	if not mg.games[mg.lobby.game].teams then return end
	mg.lobby.teams[name] = mg.TEAMS[team] and team or nil
	if mg.match then mg.say(name, "You'll change teams in the next match.") end
end

function actions.close(player)
	if not is_host(player:get_player_name()) then return "Only the host can do that." end
	if mg.match then mg.finish("The match was stopped.") end
	mg.lobby = nil
	mg.say_all("The game was closed.")
end

function actions.stop(player)
	if not is_host(player:get_player_name()) then return "Only the host can do that." end
	if not mg.match then return "No match is being played." end
	mg.finish("The match was stopped.")
end

-- Everyone in the lobby, or nil and what stops the match from starting.
local function ready_players(open)
	local def = mg.games[open.game]
	local players = {}
	for _, name in ipairs(open.names) do
		local player = minetest.get_player_by_name(name)
		if player then
			if player:get_hp() <= 0 then
				return nil, name .. " has to respawn first."
			elseif player:get_attach() and not (def.own_ride and def.own_ride(open.settings)) then
				return nil, name .. " has to get off what they're riding first."
			end
			table.insert(players, player)
		end
	end
	local min = def.min_players or 2
	if #players < min then return nil, ("You need at least %d players."):format(min) end
	return players
end

function actions.start(player)
	local host = player:get_player_name()
	if not is_host(host) then return "Only the host can do that." end
	if mg.match or mg.lobby.starting then return "The match has already started." end
	local open = mg.lobby
	local def = mg.games[open.game]
	local players, err = ready_players(open)
	if not players then return err end

	local function begin(ready, problem)
		open.starting = nil
		local cancelled = mg.lobby ~= open or mg.match
		-- Players may have left or mounted something while the map loaded.
		if ready and not cancelled then players, problem = ready_players(open) end
		if cancelled or not ready or not players then
			if ready and def.cleanup then def.cleanup() end
			if problem then mg.say(host, problem) end
			return
		end
		-- Get open forms out of the way.
		for _, p in ipairs(players) do
			viewing[p:get_player_name()] = nil
			minetest.close_formspec(p:get_player_name(), "")
		end
		minetest.log("action", ("[minigames] %s started %s at %s"):format(
			host, open.game, minetest.pos_to_string(open.center)))
		mg.begin(open, players)
		mg.refresh()
	end

	if def.prepare then
		open.starting = true
		mg.say(host, "Getting the map ready...")
		def.prepare(open, begin)
	else
		begin(true)
	end
end

-- Host settings, not changeable during a match.
local function change(fn)
	return function(player, ...)
		if not is_host(player:get_player_name()) then return "Only the host can do that." end
		if mg.match or mg.lobby.starting then return "Wait until the match is over." end
		return fn(player, ...)
	end
end

actions.adjust = change(function(_, key, direction)
	local s = mg.settings[key]
	local value = mg.lobby.settings[key]
	if not s or not value then return end
	if s.choices then
		for i, choice in ipairs(s.choices) do
			if choice[1] == value then
				mg.lobby.settings[key] = s.choices[(i - 1 + direction) % #s.choices + 1][1]
				return
			end
		end
	else
		mg.lobby.settings[key] = math.max(s.min, math.min(s.max, value + direction * s.step))
	end
end)

actions.move = change(function(player)
	mg.lobby.center = vector.round(player:get_pos())
	mg.lobby.bases = {}
	mg.say(player:get_player_name(), "The middle of the arena is now where you stand.")
end)

actions.game = change(function(player, what)
	local def = mg.games[mg.lobby.game]
	if def.on_button then return def.on_button(player, what) end
end)

---------------------------------------------------------------------------
-- Forms

local FORM = "minigames:games"

local function setting_text(key, value)
	local s = mg.settings[key]
	for _, choice in ipairs(s.choices or {}) do
		if choice[1] == value then return s.label .. ": " .. choice[2] end
	end
	return ("%s: %d %s"):format(s.label, value, s.unit or "")
end

local function build(player)
	local name = player:get_player_name()
	local open = mg.lobby
	local form = {}
	local function add(text, ...)
		table.insert(form, text:format(...))
	end

	if not open then
		add("label[0.4,0.5;Open a game here. Where you stand is the middle of the arena.]")
		for i, id in ipairs(mg.order) do
			local x = 0.3 + (i - 1) % 2 * 5.65
			local y = 1 + math.floor((i - 1) / 2) * 1.75
			add("box[%s,%s;5.45,1.6;#00000030]", x, y)
			add("item_image[%s,%s;0.7,0.7;%s]", x + 0.15, y + 0.12, mg.games[id].icon)
			add("label[%s,%s;%s]", x + 1, y + 0.47, F(mg.games[id].title))
			add("button[%s,%s;1.35,0.7;open_%s;Open]", x + 3.95, y + 0.12, id)
			add("label[%s,%s;%s]", x + 0.15, y + 1.2, F(mg.games[id].help))
		end
		return table.concat(form)
	end

	local def = mg.games[open.game]
	local host = is_host(name)
	add("item_image[0.4,0.3;1,1;%s]", def.icon)
	add("label[1.7,0.55;%s, hosted by %s]", F(def.title), F(open.host))
	add("label[1.7,1.05;%s]", mg.match and "A match is being played." or F(def.help))

	add("label[0.5,1.9;Players (%d)]", #open.names)
	local names = {}
	for i, n in ipairs(open.names) do
		local team = def.teams and mg.TEAMS[open.teams[n]]
		names[i] = team and team.color .. F(n .. " - " .. team.title) or F(n)
	end
	add("textlist[0.4,2.2;4,%s;names;%s]", def.teams and 4.6 or 6, table.concat(names, ","))
	if def.teams and in_lobby(name) then
		add("label[0.5,7.1;Your team:]")
		for i, team in ipairs({"red", "blue", "any"}) do
			local t = mg.TEAMS[team]
			if (open.teams[name] or "any") == team then
				add("style[team_%s;bgcolor=%s]", team, t and t.dye or "#3a9a3a")
			end
			add("button[%s,7.4;1.25,0.8;team_%s;%s]", 0.4 + (i - 1) * 1.375, team, t and t.title or "Any")
		end
	end

	for i, key in ipairs(def.settings) do
		local y = 1.1 + i * 0.85
		add("label[4.9,%s;%s]", y + 0.32, F(setting_text(key, open.settings[key])))
		if host and not mg.match then
			local less, more = "-", "+"
			if mg.settings[key].choices then less, more = "<", ">" end
			add("button[9.6,%s;0.8,0.65;less_%s;%s]", y, key, less)
			add("button[10.5,%s;0.8,0.65;more_%s;%s]", y, key, more)
		end
	end
	if host and not mg.match then
		add("button[4.9,5.4;6.4,0.7;move;%s]", F(def.move_label or "Move the arena to where I am"))
		local buttons, note = {}, nil
		if def.buttons then buttons, note = def.buttons(open) end
		for i, b in ipairs(buttons) do
			add("button[%s,%s;3.1,0.7;game_%s;%s]", 4.9 + (i - 1) % 2 * 3.3,
				6.25 + math.floor((i - 1) / 2) * 0.8, b[1], F(b[2]))
		end
		if note then add("label[4.9,8.15;%s]", F(note)) end
	end

	if in_lobby(name) then
		add("button[0.4,8.6;3,0.9;leave;Leave]")
	else
		add("style[join;bgcolor=#3a9a3a]button[0.4,8.6;3,0.9;join;Join]")
	end
	if host then
		add("button[4.9,8.6;3.1,0.9;close;Close game]")
		if mg.match then
			add("style[stop;bgcolor=#9a3a3a]button[8.2,8.6;3.1,0.9;stop;Stop match]")
		else
			add("style[start;bgcolor=#3a9a3a]button[8.2,8.6;3.1,0.9;start;Start]")
		end
	end
	return table.concat(form)
end

local function show(player)
	local name = player:get_player_name()
	viewing[name] = true
	minetest.show_formspec(name, FORM, "formspec_version[6]size[11.75,10]" .. build(player))
end

function mg.refresh()
	for _, player in ipairs(minetest.get_connected_players()) do
		local name = player:get_player_name()
		if not leaving[name] then
			mcl_inventory.update_inventory(player)
			if viewing[name] then show(player) end
		end
	end
end

local function run(player, action, ...)
	local err = actions[action](player, ...)
	if err then mg.say(player:get_player_name(), err) end
	mg.refresh()
end

local function handle(player, fields)
	for _, action in ipairs({"join", "leave", "close", "stop", "start", "move"}) do
		if fields[action] and (mg.lobby or action == "join") then
			return run(player, action)
		end
	end
	for field in pairs(fields) do
		local verb, what = field:match("^(%a+)_(.+)$")
		if verb == "open" and mg.games[what] then
			return run(player, "open", what)
		elseif mg.lobby and verb == "team" then
			return run(player, "team", what)
		elseif mg.lobby and verb == "game" then
			return run(player, "game", what)
		elseif mg.lobby and (verb == "less" or verb == "more") then
			return run(player, "adjust", what, verb == "more" and 1 or -1)
		end
	end
end

mcl_inventory.register_survival_inventory_tab({
	id = "minigames",
	description = "Games",
	item_icon = "mcl_banners:banner_item_red",
	show_inventory = false,
	build = build,
	handle = handle,
})

minetest.register_on_player_receive_fields(function(player, formname, fields)
	if formname ~= FORM then return end
	if fields.quit then
		viewing[player:get_player_name()] = nil
	else
		handle(player, fields)
	end
	return true
end)

minetest.register_chatcommand("games", {
	params = "[join | leave | start | stop | close]",
	description = "Play party games",
	func = function(name, param)
		local player = minetest.get_player_by_name(name)
		if not player then return false, "You have to be in the game." end
		if param == "" then
			show(player)
			return true
		end
		if table.indexof({"join", "leave", "start", "stop", "close"}, param) < 1 then
			return false, "Use /games, or /games join, leave, start, stop or close."
		end
		if not mg.lobby and param ~= "join" then return false, "No game is open." end
		run(player, param)
		return true
	end,
})

minetest.register_on_leaveplayer(function(player)
	local name = player:get_player_name()
	viewing[name] = nil
	if in_lobby(name) then
		leaving[name] = true
		actions.leave(player)
		minetest.after(0, function()
			leaving[name] = nil
			mg.refresh()
		end)
	end
end)
