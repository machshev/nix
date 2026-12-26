-- Team games, with a base for each team. Players can pick their team in the
-- menu; the rest are put on whichever team is smaller.
--
-- Capture the Flag: take the other team's flag back to your own base. Players
-- tagged on the other team's half go back to their base and lose the flag.
--
-- King of the Hill: a team scores for every second that only its players are
-- on the hill. Click on opponents anywhere to send them back to their base.

local mg = minigames
local TEAMS = mg.TEAMS

local FREEZE = 3 -- seconds stuck at base after being tagged
local MIN_BASE_GAP = 16 -- nodes between the bases
local BASE_MARGIN = 10 -- nodes from a base set by hand to the arena's edge
local MAX_RADIUS = 150 -- of an arena stretched to fit such bases
local HILL_RADIUS = 4

mg.settings.captures = {label = "Captures to win", min = 1, max = 10, step = 1, default = 3}
mg.settings.hill_points = {label = "Seconds to win", min = 20, max = 300, step = 20, default = 60}

-- The arena, stretched to fit the bases that were set by hand. With both set,
-- Capture the Flag is played around the point halfway between them; in King
-- of the Hill the middle is the hill, so it stays.
local function fit_arena(open)
	local center, radius = open.center, open.settings.radius
	local red, blue = open.bases.red, open.bases.blue
	if red and blue and open.game == "ctf" then
		center = vector.round(vector.divide(vector.add(red, blue), 2))
	end
	for _, base in pairs(open.bases) do
		radius = math.max(radius, math.ceil(math.hypot(base.x - center.x, base.z - center.z)) + BASE_MARGIN)
	end
	return {center = center, radius = radius}
end

-- Finds the bases, for start_teams, and sets the arena.
local function prepare(open, done)
	local picked, undecided = {red = 0, blue = 0}, 0
	for _, name in ipairs(open.names) do
		local team = open.teams[name]
		if team then picked[team] = picked[team] + 1 else undecided = undecided + 1 end
	end
	for team, def in pairs(TEAMS) do
		if picked[team] == 0 and undecided == 0 then
			return done(nil, ("Everyone picked %s. Someone has to play for %s."):format(
				TEAMS[def.other].title, def.title))
		end
	end

	local arena = fit_arena(open)
	if arena.radius > MAX_RADIUS then
		return done(nil, "The bases are too far apart. Set them closer together, or move the arena.")
	end
	local wanted = {}
	for team, side in pairs({red = -1, blue = 1}) do
		if not open.bases[team] then
			wanted[team] = vector.round(vector.add(open.center,
				vector.multiply(open.axis, side * open.settings.radius * 0.6)))
		end
	end
	mg.find_grounds(wanted, mg.HEIGHT - 5, function(found)
		local bases = {}
		for team in pairs(TEAMS) do
			local base = open.bases[team] or found[team]
			if not base then
				return done(nil, ("No good spot for the %s base. Stand somewhere and set it yourself."):format(team))
			end
			if math.abs(base.y - arena.center.y) > mg.HEIGHT - 3 then
				return done(nil, ("The %s base is too far above or below the middle of the arena."):format(team))
			end
			bases[team] = base
		end
		if vector.distance(bases.red, bases.blue) < MIN_BASE_GAP then
			return done(nil, ("The bases must be at least %d blocks apart."):format(MIN_BASE_GAP))
		end
		open.found_bases = bases
		open.arena = arena
		done(true)
	end)
end

local function start_teams(players, subtitle)
	local match = mg.match
	match.score = {red = 0, blue = 0}
	match.bases = match.open.found_bases
	match.spawns = {red = mg.beside(match.bases.red), blue = mg.beside(match.bases.blue)}
	mg.shuffle(players)
	local teams, size = {}, {red = 0, blue = 0}
	for _, player in ipairs(players) do
		local name = player:get_player_name()
		local team = match.open.teams[name]
		if team then
			teams[name] = team
			size[team] = size[team] + 1
		end
	end
	for _, player in ipairs(players) do
		local name = player:get_player_name()
		if not teams[name] then
			local team = math.random(2) == 1 and "red" or "blue"
			if size.red ~= size.blue then team = size.red < size.blue and "red" or "blue" end
			teams[name] = team
			size[team] = size[team] + 1
		end
	end
	for _, player in ipairs(players) do
		local team = teams[player:get_player_name()]
		mg.enter(player, team, match.spawns[team])
		mg.set_nametag(player, ("[%s] %s"):format(TEAMS[team].title, player:get_player_name()))
		mg.wear_tunic(player, TEAMS[team].dye)
		mg.title(player, TEAMS[team].title .. " team!", TEAMS[team].color, subtitle(team))
	end
end

local function send_home(victim, tagger, part)
	part.last_pos = mg.match.spawns[part.role]
	part.frozen_until = mg.now() + FREEZE
	mg.freeze(victim, true)
	victim:set_pos(part.last_pos)
	mg.title(victim, "Tagged!", "#ff5050", "Back to your base")
	mg.say(tagger:get_player_name(), "You tagged " .. victim:get_player_name() .. ".")
end

local function thaw()
	mg.each(function(player, part)
		if part.frozen_until and mg.now() >= part.frozen_until then
			part.frozen_until = nil
			mg.freeze(player, false)
		end
	end)
end

-- Ends the match on time, saying who is ahead.
local function time_up()
	local red, blue = mg.match.score.red, mg.match.score.blue
	local result = ("%d - %d"):format(math.max(red, blue), math.min(red, blue))
	if red == blue then
		mg.finish("Time's up! It's a draw, " .. result .. ".")
	else
		local winner = TEAMS[red > blue and "red" or "blue"]
		mg.finish(("Time's up! %s wins %s."):format(winner.title, result), winner.color)
	end
end

local function win(team)
	mg.finish(("%s wins %d - %d!"):format(TEAMS[team].title, mg.match.score[team],
		mg.match.score[TEAMS[team].other]), TEAMS[team].color)
end

local function check()
	for team, def in pairs(TEAMS) do
		if mg.count(team) == 0 then
			local other = TEAMS[def.other]
			mg.finish(("%s wins: nobody is left on the %s team."):format(other.title, def.title), other.color)
			return
		end
	end
end

local function buttons(open)
	local function state(team) return open.bases[team] and "set by you" or "automatic" end
	return {{"base_red", "Red base here"}, {"base_blue", "Blue base here"}},
		("Bases - Red: %s, Blue: %s"):format(state("red"), state("blue"))
end

local function on_button(player, what)
	local team = what:match("^base_(%a+)$")
	if not TEAMS[team] then return end
	mg.lobby.bases[team] = vector.round(player:get_pos())
	mg.say(player:get_player_name(), ("The %s base is now where you stand."):format(team))
end

---------------------------------------------------------------------------
-- Capture the Flag

minetest.register_entity("minigames:flag", {
	initial_properties = {
		visual = "mesh",
		mesh = "amc_banner.b3d",
		visual_size = {x = 2.5, y = 2.5},
		textures = {"blank.png"},
		physical = false,
		pointable = false,
		static_save = false,
		glow = 8,
	},
	on_activate = function(self, team)
		if not TEAMS[team] then
			self.object:remove()
			return
		end
		self.object:set_armor_groups({immortal = 1})
		self.object:set_properties({
			textures = {mcl_banners.make_banner_texture(TEAMS[team].banner, {})},
		})
		self.object:set_animation({x = 0, y = 80}, 25)
	end,
})

local function flag_home(team)
	local flag = mg.match.flags[team]
	flag.carrier = nil
	if flag.obj then
		flag.obj:remove()
		flag.obj = nil
	end
end

-- Whose half of the arena a position is on.
local function half(pos)
	local bases = mg.match.bases
	return vector.distance(pos, bases.red) < vector.distance(pos, bases.blue) and "red" or "blue"
end

local function near(pos, base)
	return math.abs(pos.y - base.y) < 3 and math.hypot(pos.x - base.x, pos.z - base.z) < 2
end

-- Whether someone took or captured a flag and ended the match by it.
local function move_flags()
	local match = mg.match
	for _, name in ipairs(mg.names()) do
		local part = match.players[name]
		local player = minetest.get_player_by_name(name)
		if player and not part.frozen_until then
			local pos = player:get_pos()
			local other = TEAMS[part.role].other
			local flag = match.flags[other]
			if not flag.carrier and near(pos, match.bases[other]) then
				flag_home(other)
				flag.carrier = name
				mg.tell(("%s has taken the %s flag!"):format(name, other))
				mg.title(player, "Got the flag!", TEAMS[other].color, "Run to your base")
			elseif flag.carrier == name and near(pos, match.bases[part.role]) then
				flag_home(other)
				match.score[part.role] = match.score[part.role] + 1
				if match.score[part.role] >= match.settings.captures then
					win(part.role)
					return true
				end
				mg.tell(("%s scored for %s!"):format(name, part.role))
				mg.each(function(p) mg.title(p, TEAMS[part.role].title .. " scores!", TEAMS[part.role].color) end)
			end
		end
	end
end

mg.register("ctf", {
	title = "Capture the Flag",
	icon = "mcl_banners:banner_item_red",
	help = "Bring their flag to your base.",
	teams = true,
	settings = {"radius", "captures", "time"},
	prepare = prepare,
	buttons = buttons,
	on_button = on_button,
	check = check,

	start = function(players)
		mg.match.flags = {red = {}, blue = {}}
		start_teams(players, function(team)
			return ("Bring the %s flag to your base"):format(TEAMS[team].other)
		end)
	end,

	can_tag = function(_, victim, a, b)
		return a.role ~= b.role and not a.frozen_until and not b.frozen_until
			and half(victim:get_pos()) == a.role
	end,

	tag = function(tagger, victim, _, part)
		for team, flag in pairs(mg.match.flags) do
			if flag.carrier == victim:get_player_name() then
				flag_home(team)
				mg.tell(("%s saved the %s flag!"):format(tagger:get_player_name(), team))
			end
		end
		send_home(victim, tagger, part)
	end,

	step = function(left)
		if left <= 0 then return time_up() end
		thaw()
		if move_flags() then return end
		local match = mg.match

		-- Flag entities vanish when their map block unloads: put them back.
		for team, flag in pairs(match.flags) do
			if not flag.obj or not flag.obj:is_valid() then
				local base = match.bases[team]
				local carrier = flag.carrier and minetest.get_player_by_name(flag.carrier)
				flag.obj = minetest.add_entity(carrier and carrier:get_pos()
					or vector.offset(base, 0, -0.5, 0), "minigames:flag", team)
				if flag.obj and carrier then
					flag.obj:set_attach(carrier, "", {x = 0, y = 6, z = -3}, vector.zero())
				elseif flag.obj then
					flag.obj:set_yaw(minetest.dir_to_yaw(vector.subtract(match.center, base)))
				end
			end
		end

		mg.each(function(player, part, name)
			for team, flag in pairs(match.flags) do
				local carrier = flag.carrier and minetest.get_player_by_name(flag.carrier)
				mg.waypoint(player, part, team, vector.offset(carrier and carrier:get_pos()
					or match.bases[team], 0, 2.5, 0), TEAMS[team].title .. " flag", TEAMS[team].color)
			end
			local hint
			if match.flags[TEAMS[part.role].other].carrier == name then
				hint = "Run home with the flag!"
			elseif half(player:get_pos()) == part.role then
				hint = "Your side: tag intruders"
			else
				hint = "Their side: don't get tagged"
			end
			mg.set_status(player, part, ("Red %d - %d Blue   %s\n%s"):format(
				match.score.red, match.score.blue, mg.clock(left), hint), TEAMS[part.role].color)
		end)
	end,

	on_exit = function(player)
		for team, flag in pairs(mg.match.flags) do
			if flag.carrier == player:get_player_name() then flag_home(team) end
		end
	end,

	cleanup = function()
		if not mg.match then return end
		for team in pairs(mg.match.flags) do flag_home(team) end
	end,
})

---------------------------------------------------------------------------
-- King of the Hill

mg.register("hill", {
	title = "King of the Hill",
	icon = "mcl_core:goldblock",
	help = "Hold the middle with your team.",
	teams = true,
	settings = {"radius", "hill_points", "time"},
	prepare = prepare,
	buttons = buttons,
	on_button = on_button,
	check = check,
	bump = false,
	single_clicks = true,

	start = function(players)
		start_teams(players, function() return "Hold the hill in the middle" end)
	end,

	can_tag = function(_, _, a, b)
		return a.role ~= b.role and not a.frozen_until and not b.frozen_until
	end,

	tag = function(tagger, victim, _, part)
		send_home(victim, tagger, part)
	end,

	step = function(left)
		if left <= 0 then return time_up() end
		thaw()
		local match = mg.match
		local on = {red = 0, blue = 0}
		mg.each(function(player, part)
			local pos = player:get_pos()
			if math.abs(pos.y - match.center.y) < 5
				and math.hypot(pos.x - match.center.x, pos.z - match.center.z) <= HILL_RADIUS then
				on[part.role] = on[part.role] + 1
			end
		end)
		local holder
		if on.red > 0 and on.blue == 0 then holder = "red" end
		if on.blue > 0 and on.red == 0 then holder = "blue" end

		-- Whole seconds of holding it, however long the steps really are.
		local t = mg.now()
		if holder and match.held_at then
			match.held = (match.held or 0) + t - match.held_at
			while match.held >= 1 do
				match.held = match.held - 1
				match.score[holder] = match.score[holder] + 1
			end
			if match.score[holder] >= match.settings.hill_points then return win(holder) end
		end
		match.held_at = t

		local state, color = "Nobody has the hill", "#ffffff"
		if holder then
			state, color = TEAMS[holder].title .. " has the hill", TEAMS[holder].color
		elseif on.red > 0 then
			state = "Both teams are on the hill!"
		end
		mg.ring(vector.offset(match.center, 0, -0.5, 0), HILL_RADIUS, color)
		mg.each(function(player, part)
			mg.waypoint(player, part, "hill", vector.offset(match.center, 0, 2.5, 0), "Hill", "#ffd040")
			mg.set_status(player, part, ("Red %d - %d Blue   %s\n%s"):format(
				match.score.red, match.score.blue, mg.clock(left), state), TEAMS[part.role].color)
		end)
	end,
})
