-- Hide and Seek and Capture the Flag, played in the normal world.
--
-- Anyone opens a game from the Games inventory tab (or /games) where they
-- stand; that spot becomes the middle of a round arena. Others join, the host
-- starts, and everyone is brought there. Afterwards they all go back to where
-- they were, and the game stays open for another round.
--
-- Hide and Seek: seekers are blindfolded while the others hide. Anyone found
-- becomes a seeker too. Hiders still hidden when time runs out win. The first
-- one found seeks first in the next round.
--
-- Capture the Flag: take the other team's flag back to your own base. Players
-- tagged on the other team's half go back to their base and lose the flag.
--
-- Tagging is clicking on a player within reach, or bumping into them. It does
-- no damage, and doesn't use punches: with enable_pvp off the engine drops
-- those before mods see them.
--
-- During a match players can't be hurt, dig or build, and their items are put
-- away. The items are kept in the player's own metadata, which is saved
-- together with the inventory, so after a crash they are given back on the
-- next join. Flags are entities that are never saved: nothing is placed in
-- the world.

local F = minetest.formspec_escape

local REACH = 4.5 -- nodes, for clicking on a player
local BUMP = 1.2 -- nodes, for touching one
local HEIGHT = 60 -- nodes above and below the middle that are in bounds
local FREEZE = 3 -- seconds stuck at base after being tagged
local MIN_BASE_GAP = 16 -- nodes between the flags
local STASH = "minigames:stash"
local KIT = "minigames_kit" -- marks items lent for the match
local LISTS = {"main", "craft", "armor", "offhand"}

local GAMES = {
	hide = {
		title = "Hide and Seek",
		icon = "mcl_core:leaves",
		help = "Hide while the seeker counts. Anyone found seeks too.",
		settings = {"radius", "hide_time", "time"},
	},
	ctf = {
		title = "Capture the Flag",
		icon = "mcl_banners:banner_item_red",
		help = "Two teams. Bring the other team's flag to your base.",
		settings = {"radius", "score", "time"},
	},
}
local GAME_ORDER = {"hide", "ctf"}

local SETTINGS = {
	radius = {label = "Arena radius", unit = "blocks", min = 20, max = 100, step = 10, default = 40},
	hide_time = {label = "Time to hide", unit = "seconds", min = 15, max = 120, step = 15, default = 45},
	time = {label = "Match length", unit = "minutes", min = 1, max = 20, step = 1, default = 5},
	score = {label = "Captures to win", unit = "", min = 1, max = 10, step = 1, default = 3},
}

local TEAMS = {
	red = {title = "Red", color = "#ff5050", dye = "#d02020", banner = "unicolor_red", other = "blue"},
	blue = {title = "Blue", color = "#60a0ff", dye = "#2050d0", banner = "unicolor_blue", other = "red"},
}

-- The open game: {game, host, center, settings = {}, names = {}, bases = {},
-- next_seeker, starting}. It outlives matches.
local lobby
-- The match being played: {game, center, radius, players = {[name] = part},
-- phase, ends, ...}
local match

local viewing = {} -- [name] = true while the /games form is open

local refresh -- defined with the forms

local function now()
	return minetest.get_us_time() / 1e6
end

local function say(name, text)
	minetest.chat_send_player(name, "[Games] " .. text)
end

local function say_all(text)
	minetest.chat_send_all("[Games] " .. text)
end

-- Titles are huge, so long texts are shown at the subtitle's size.
local function title(player, text, color, subtitle)
	mcl_title.clear(player)
	if #text > 16 then
		mcl_title.set(player, "subtitle", {text = text, color = color or "white", stay = 60})
		return
	end
	if subtitle then
		mcl_title.set(player, "subtitle", {text = subtitle, color = "white", stay = 60})
	end
	mcl_title.set(player, "title", {text = text, color = color or "white", stay = 60})
end

local function clock(seconds)
	seconds = math.max(0, math.ceil(seconds))
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

local function shuffle(list)
	for i = #list, 2, -1 do
		local j = math.random(i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

local function part_of(player)
	return match and match.players[player:get_player_name()]
end

-- Calls fn(player, part, name) for everyone in the match.
local function each(fn)
	for name, part in pairs(table.copy(match.players)) do
		local player = minetest.get_player_by_name(name)
		if player then fn(player, match.players[name] or part, name) end
	end
end

local function count(role)
	local n = 0
	for _, part in pairs(match.players) do
		if part.role == role then n = n + 1 end
	end
	return n
end

---------------------------------------------------------------------------
-- Putting players' things away and giving them back

local function stash(player)
	local inv = player:get_inventory()
	local data = {pos = player:get_pos(), lists = {}}
	for _, list in ipairs(LISTS) do
		local stacks = {}
		for i, stack in ipairs(inv:get_list(list) or {}) do
			stacks[i] = stack:to_string()
		end
		data.lists[list] = stacks
	end
	player:get_meta():set_string(STASH, minetest.serialize(data))
	for _, list in ipairs(LISTS) do
		inv:set_list(list, {})
	end
	mcl_armor.update(player)
end

-- Gives everything back, plus anything picked up during the match. Returns
-- where the player was.
local function unstash(player)
	local meta = player:get_meta()
	local raw = meta:get_string(STASH)
	if raw == "" then return end
	local data = minetest.deserialize(raw)
	if not data then
		-- Leave it in place, so it can still be rescued by hand.
		minetest.log("error", "[minigames] unreadable stash for " .. player:get_player_name())
		return
	end

	local inv = player:get_inventory()
	local extra = {}
	for _, list in ipairs(LISTS) do
		for _, stack in ipairs(inv:get_list(list) or {}) do
			if not stack:is_empty() and stack:get_meta():get_string(KIT) == "" then
				table.insert(extra, stack)
			end
		end
		local stacks = {}
		for i, s in ipairs(data.lists[list] or {}) do
			stacks[i] = ItemStack(s)
		end
		inv:set_list(list, stacks)
	end
	meta:set_string(STASH, "")
	for _, stack in ipairs(extra) do
		local left = inv:add_item("main", stack)
		if not left:is_empty() then
			minetest.add_item(data.pos, left)
		end
	end
	-- Mineclonia has already forgotten players who are disconnecting.
	if mcl_player.players[player] then mcl_armor.update(player) end
	return data.pos
end

local function freeze(player, on)
	for _, attribute in ipairs({"speed", "jump"}) do
		if on then
			playerphysics.add_physics_factor(player, attribute, "minigames:freeze", 0)
		else
			playerphysics.remove_physics_factor(player, attribute, "minigames:freeze")
		end
	end
end

---------------------------------------------------------------------------
-- HUD

local function set_status(player, part, text, color)
	if part.status == text then return end
	part.status = text
	if not part.status_id then
		part.status_id = player:hud_add({
			type = "text",
			position = {x = 1, y = 0},
			offset = {x = -20, y = 20},
			alignment = {x = -1, y = 1},
			scale = {x = 100, y = 100},
			size = {x = 2, y = 2},
			number = 0xFFFFFF,
			text = text,
			z_index = 1001,
		})
	else
		player:hud_change(part.status_id, "text", text)
	end
	player:hud_change(part.status_id, "number",
		tonumber((color or "#ffffff"):sub(2), 16))
end

local function blindfold(player, part, on)
	if on and not part.blind_id then
		part.blind_id = player:hud_add({
			type = "image",
			position = {x = 0.5, y = 0.5},
			scale = {x = -100, y = -100},
			text = "[fill:16x16:#000000",
			z_index = 1000,
		})
	elseif not on and part.blind_id then
		player:hud_remove(part.blind_id)
		part.blind_id = nil
	end
end

-- A blank name tag, as an empty one makes clients show the player's name.
-- Mineclonia keeps changing the tag's colour, so that can't be used.
local function set_nametag(player, text)
	player:set_properties({
		nametag = text or " ",
		nametag_bgcolor = not text and "#00000000" or false,
		show_on_minimap = text ~= nil,
	})
end

---------------------------------------------------------------------------
-- Entering and leaving a match

local function enter(player, role, pos)
	local name = player:get_player_name()
	unstash(player) -- never overwrite an older stash
	local props = player:get_properties()
	local part = {
		role = role,
		last_pos = pos,
		old_props = {
			nametag = props.nametag,
			nametag_bgcolor = props.nametag_bgcolor or false,
			show_on_minimap = props.show_on_minimap,
		},
	}
	match.players[name] = part
	stash(player)
	mcl_potions.clear_effect(player, "invisibility")
	player:set_pos(pos)
	return part
end

local function flag_home(team)
	local flag = match.flags[team]
	flag.carrier = nil
	if flag.obj then
		flag.obj:remove()
		flag.obj = nil
	end
end

-- Takes a player out of the match, without checking whether it can go on.
-- With stay they aren't moved back (they are riding something).
local function exit(player, stay)
	local name = player:get_player_name()
	local part = match.players[name]
	if not part then return end
	if match.flags then
		for team, flag in pairs(match.flags) do
			if flag.carrier == name then flag_home(team) end
		end
	end
	match.players[name] = nil
	freeze(player, false)
	blindfold(player, part, false)
	if part.status_id then player:hud_remove(part.status_id) end
	for _, id in pairs(part.waypoints or {}) do
		player:hud_remove(id)
	end
	player:set_properties(part.old_props)
	local pos = unstash(player)
	if pos and not stay then player:set_pos(pos) end
end

local function finish(text, color, subtitle)
	say_all(text)
	each(function(player)
		exit(player)
		title(player, text, color, subtitle)
	end)
	if match.flags then
		for team in pairs(match.flags) do flag_home(team) end
	end
	match = nil
	refresh()
end

-- Ends the match if too few players are left.
local function check_enough()
	if not match then return end
	if match.game == "hide" then
		if count("hider") == 0 then
			finish("Everyone was found: the seekers win!", "#ffcc40")
		elseif count("seeker") == 0 then
			finish("No seekers left: the hiders win!", "#60ff60")
		end
	else
		for team, def in pairs(TEAMS) do
			if count(team) == 0 then
				local other = TEAMS[def.other]
				finish(("%s wins: nobody is left on the %s team."):format(other.title, def.title), other.color)
				return
			end
		end
	end
end

---------------------------------------------------------------------------
-- Hide and Seek

local function start_hide(players)
	local by_name = {}
	for _, player in ipairs(players) do
		by_name[player:get_player_name()] = player
	end
	shuffle(players)
	-- The first one found last time goes first; one seeker per five players.
	local first = lobby.next_seeker and by_name[lobby.next_seeker]
	if first then
		table.remove(players, table.indexof(players, first))
		table.insert(players, 1, first)
	end
	lobby.next_seeker = nil
	local seekers = math.max(1, math.floor(#players / 5))

	match.phase = "hide"
	match.ends = now() + match.settings.hide_time
	for i, player in ipairs(players) do
		if i <= seekers then
			local part = enter(player, "seeker", match.center)
			freeze(player, true)
			blindfold(player, part, true)
			title(player, "You are seeking!", "#ffcc40", "No peeking...")
		else
			enter(player, "hider", match.center)
			set_nametag(player, nil)
			title(player, "Hide!", "#60ff60", "The seeker is counting")
		end
	end
end

local function found(hider, seeker)
	local name = hider:get_player_name()
	local part = match.players[name]
	part.role = "seeker"
	hider:set_properties(part.old_props)
	if not lobby.next_seeker then lobby.next_seeker = name end
	each(function(_, _, other)
		say(other, ("%s found %s! Hiders left: %d"):format(seeker:get_player_name(), name, count("hider")))
	end)
	title(hider, "Found!", "#ffcc40", "Now help to seek")
	check_enough()
end

local function step_hide()
	local left = match.ends - now()
	if left <= 0 then
		if match.phase == "hide" then
			match.phase = "seek"
			match.ends = now() + match.settings.time * 60
			each(function(player, part)
				if part.role == "seeker" then
					freeze(player, false)
					blindfold(player, part, false)
					title(player, "Go!", "#ffcc40", "Click on a hider to find them")
				else
					title(player, "The seeker is coming!", "#ff5050")
				end
			end)
		else
			local names = {}
			for name, part in pairs(match.players) do
				if part.role == "hider" then table.insert(names, name) end
			end
			table.sort(names)
			finish("Time's up! Never found: " .. table.concat(names, ", "), "#60ff60")
		end
		return
	end
	each(function(player, part)
		if match.phase == "hide" then
			set_status(player, part, (part.role == "seeker" and "Counting... " or "Hide! ") .. clock(left))
		else
			set_status(player, part, ("%s   Hiders left: %d   %s"):format(
				part.role == "seeker" and "Seek!" or "Stay hidden!", count("hider"), clock(left)),
				part.role == "seeker" and "#ffcc40" or "#60ff60")
		end
	end)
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

local function team_tunic(team)
	local stack = mcl_armor.colorize_leather_armor(ItemStack("mcl_armor:chestplate_leather"), TEAMS[team].dye)
	stack:get_meta():set_string(KIT, "1")
	return stack
end

local function is_ground(pos)
	local def = minetest.registered_nodes[minetest.get_node(pos).name]
	if not def or not def.walkable or minetest.get_item_group(minetest.get_node(pos).name, "leaves") > 0 then
		return false
	end
	for y = 1, 2 do
		local above = minetest.registered_nodes[minetest.get_node(vector.offset(pos, 0, y, 0)).name]
		if not above or above.walkable or above.liquidtype ~= "none" or (above.damage_per_second or 0) > 0 then
			return false
		end
	end
	return true
end

-- Somewhere to stand next to a flag rather than inside it.
local function beside(base)
	for _, d in ipairs({{2, 0}, {-2, 0}, {0, 2}, {0, -2}}) do
		for _, y in ipairs({0, 1, -1}) do
			local pos = vector.offset(base, d[1], y, d[2])
			if is_ground(vector.offset(pos, 0, -1, 0)) then return pos end
		end
	end
	return base
end

local function start_ctf(players)
	match.phase = "play"
	match.ends = now() + match.settings.time * 60
	match.score = {red = 0, blue = 0}
	match.flags = {
		red = {home = lobby.found_bases.red, spawn = beside(lobby.found_bases.red)},
		blue = {home = lobby.found_bases.blue, spawn = beside(lobby.found_bases.blue)},
	}
	shuffle(players)
	local team = math.random(2) == 1 and "red" or "blue"
	for _, player in ipairs(players) do
		local part = enter(player, team, match.flags[team].spawn)
		set_nametag(player, ("[%s] %s"):format(TEAMS[team].title, player:get_player_name()))
		player:get_inventory():set_stack("armor", 3, team_tunic(team))
		mcl_armor.update(player)
		part.waypoints = {}
		for flag_team, def in pairs(TEAMS) do
			part.waypoints[flag_team] = player:hud_add({
				type = "waypoint",
				name = def.title .. " flag",
				text = " blocks",
				precision = 1,
				number = tonumber(def.color:sub(2), 16),
				world_pos = vector.offset(match.flags[flag_team].home, 0, 2.5, 0),
			})
		end
		title(player, TEAMS[team].title .. " team!", TEAMS[team].color,
			("Bring the %s flag to your base"):format(TEAMS[team].other))
		team = TEAMS[team].other
	end
end

-- Whose half of the arena a position is on.
local function half(pos)
	local red = vector.distance(pos, match.flags.red.home)
	local blue = vector.distance(pos, match.flags.blue.home)
	return red < blue and "red" or "blue"
end

local function tell_match(text)
	each(function(_, _, name) say(name, text) end)
end

local function sent_home(victim, tagger)
	local name = victim:get_player_name()
	local part = match.players[name]
	for team, flag in pairs(match.flags) do
		if flag.carrier == name then
			flag_home(team)
			tell_match(("%s saved the %s flag!"):format(tagger:get_player_name(), team))
		end
	end
	part.last_pos = match.flags[part.role].spawn
	part.frozen_until = now() + FREEZE
	freeze(victim, true)
	victim:set_pos(part.last_pos)
	title(victim, "Tagged!", "#ff5050", "Back to your base")
	say(tagger:get_player_name(), "You tagged " .. name .. ".")
end

local function near(pos, base)
	return math.abs(pos.y - base.y) < 3
		and math.hypot(pos.x - base.x, pos.z - base.z) < 2
end

local function step_ctf()
	local left = match.ends - now()
	if left <= 0 then
		local red, blue = match.score.red, match.score.blue
		local result = ("%d - %d"):format(math.max(red, blue), math.min(red, blue))
		if red == blue then
			finish("Time's up! It's a draw, " .. result .. ".")
		else
			local winner = TEAMS[red > blue and "red" or "blue"]
			finish(("Time's up! %s wins %s."):format(winner.title, result), winner.color)
		end
		return
	end

	for name, part in pairs(match.players) do
		local player = minetest.get_player_by_name(name)
		if player and part.frozen_until and now() >= part.frozen_until then
			part.frozen_until = nil
			freeze(player, false)
		end
		if player and not part.frozen_until then
			local pos = player:get_pos()
			local other = TEAMS[part.role].other
			local flag = match.flags[other]
			if not flag.carrier and near(pos, flag.home) then
				flag_home(other)
				flag.carrier = name
				tell_match(("%s has taken the %s flag!"):format(name, other))
				title(player, "Got the flag!", TEAMS[other].color, "Run to your base")
			elseif flag.carrier == name and near(pos, match.flags[part.role].home) then
				flag_home(other)
				match.score[part.role] = match.score[part.role] + 1
				local score = match.score[part.role]
				if score >= match.settings.score then
					finish(("%s wins %d - %d!"):format(TEAMS[part.role].title, score, match.score[other]),
						TEAMS[part.role].color)
					return
				end
				tell_match(("%s scored for %s!"):format(name, part.role))
				each(function(p) title(p, TEAMS[part.role].title .. " scores!", TEAMS[part.role].color) end)
			end
		end
	end

	-- Flag entities vanish when their map block unloads: put them back.
	for team, flag in pairs(match.flags) do
		if not flag.obj or not flag.obj:is_valid() then
			local carrier = flag.carrier and minetest.get_player_by_name(flag.carrier)
			flag.obj = minetest.add_entity(carrier and carrier:get_pos()
				or vector.offset(flag.home, 0, -0.5, 0), "minigames:flag", team)
			if flag.obj and carrier then
				flag.obj:set_attach(carrier, "", {x = 0, y = 6, z = -3}, vector.zero())
			elseif flag.obj then
				flag.obj:set_yaw(minetest.dir_to_yaw(vector.subtract(match.center, flag.home)))
			end
		end
	end

	each(function(player, part, name)
		for team, id in pairs(part.waypoints) do
			local flag = match.flags[team]
			local carrier = flag.carrier and minetest.get_player_by_name(flag.carrier)
			player:hud_change(id, "world_pos",
				vector.offset(carrier and carrier:get_pos() or flag.home, 0, 2.5, 0))
		end
		local hint
		if match.flags[TEAMS[part.role].other].carrier == name then
			hint = "Run home with the flag!"
		elseif half(player:get_pos()) == part.role then
			hint = "Your side: tag intruders"
		else
			hint = "Their side: don't get tagged"
		end
		set_status(player, part, ("Red %d - %d Blue   %s\n%s"):format(
			match.score.red, match.score.blue, clock(left), hint), TEAMS[part.role].color)
	end)
end

---------------------------------------------------------------------------
-- Tagging

local function can_tag(tagger, victim)
	local a, b = part_of(tagger), part_of(victim)
	if not a or not b or a.role == b.role then return false end
	if match.game == "hide" then
		return match.phase == "seek" and a.role == "seeker"
	end
	return not a.frozen_until and not b.frozen_until and half(victim:get_pos()) == a.role
end

local function tag(tagger, victim)
	if not can_tag(tagger, victim) then return end
	if match.game == "hide" then
		found(victim, tagger)
	else
		sent_home(victim, tagger)
	end
end

local function eye_pos(player)
	return vector.offset(player:get_pos(), 0, player:get_properties().eye_height, 0)
end

-- The player someone is looking at, within reach and not behind a wall.
-- Plants and the like don't count as walls.
local function pointed_player(player)
	local from = eye_pos(player)
	local to = vector.add(from, vector.multiply(player:get_look_dir(), REACH))
	for hit in minetest.raycast(from, to, true, false) do
		if hit.type == "object" then
			if hit.ref:is_player() and hit.ref ~= player then return hit.ref end
		else
			local def = minetest.registered_nodes[minetest.get_node(hit.under).name]
			if not def or def.walkable then return end
		end
	end
end

local function step_tags()
	local players = {}
	each(function(player) table.insert(players, player) end)
	for _, tagger in ipairs(players) do
		local control = tagger:get_player_control()
		if control.dig or control.place then
			local victim = pointed_player(tagger)
			if victim then tag(tagger, victim) end
		end
		for _, victim in ipairs(players) do
			if not match then return end
			if victim ~= tagger
				and vector.distance(tagger:get_pos(), victim:get_pos()) < BUMP
				and can_tag(tagger, victim)
				and minetest.line_of_sight(eye_pos(tagger), eye_pos(victim)) then
				tag(tagger, victim)
			end
		end
		if not match then return end
	end
end

-- Catches clicks too short for step_tags to see.
minetest.register_on_rightclickplayer(function(victim, tagger)
	if match and tagger and tagger:is_player() then tag(tagger, victim) end
end)

---------------------------------------------------------------------------
-- Staying in the arena

-- Red specks along the edge, for a player close to it.
local function show_edge(name, pos)
	local angle = math.atan2(pos.z - match.center.z, pos.x - match.center.x)
	for i = -6, 6 do
		local a = angle + i * 1.5 / match.radius
		for y = 0, 2 do
			minetest.add_particle({
				pos = {
					x = match.center.x + math.cos(a) * match.radius,
					y = pos.y + 0.3 + y,
					z = match.center.z + math.sin(a) * match.radius,
				},
				expirationtime = 0.6,
				size = 2,
				glow = 14,
				texture = "[fill:4x4:#ff3030",
				playername = name,
			})
		end
	end
end

local function step_bounds()
	each(function(player, part, name)
		if player:get_attach() then
			exit(player, true)
			say(name, "You left the match by riding something.")
			return
		end
		local pos = player:get_pos()
		local distance = math.hypot(pos.x - match.center.x, pos.z - match.center.z)
		if distance > match.radius or math.abs(pos.y - match.center.y) > HEIGHT then
			player:set_pos(part.last_pos)
			title(player, "Stay in the arena!", "#ff5050")
		else
			if distance < match.radius - 1 then part.last_pos = pos end
			if distance > match.radius - 8 then show_edge(name, pos) end
		end
	end)
	check_enough()
end

local since_slow = 0
minetest.register_globalstep(function(dtime)
	if not match then return end
	step_tags()
	since_slow = since_slow + dtime
	if since_slow < 0.25 then return end
	since_slow = 0
	if match then step_bounds() end
	if match then
		if match.game == "hide" then step_hide() else step_ctf() end
	end
end)

---------------------------------------------------------------------------
-- What players in a match can't do

mcl_damage.register_modifier(function(obj)
	if obj:is_player() and part_of(obj) then return 0 end
end, -3000)

local is_protected = minetest.is_protected
function minetest.is_protected(pos, name)
	if match and match.players[name] then return true end
	return is_protected(pos, name)
end

-- Lent items can't be moved out of their slot or dropped.
minetest.register_allow_player_inventory_action(function(player, action, inv, info)
	if not part_of(player) then return end
	local stack = info.stack or inv:get_stack(info.from_list, info.from_index)
	if stack:get_meta():get_string(KIT) ~= "" then return 0 end
end)

local item_drop = minetest.item_drop
function minetest.item_drop(stack, dropper, pos)
	if stack:get_meta():get_string(KIT) ~= "" then return stack end
	return item_drop(stack, dropper, pos)
end

---------------------------------------------------------------------------
-- Finding ground for the bases

-- A spot to stand near pos, preferring its height. The area must be loaded.
local function find_ground(pos)
	for dy = 0, HEIGHT - 5 do
		for _, y in ipairs(dy == 0 and {0} or {dy, -dy}) do
			for _, d in ipairs({{0, 0}, {3, 0}, {-3, 0}, {0, 3}, {0, -3}}) do
				local p = vector.offset(pos, d[1], y - 1, d[2])
				if is_ground(p) then return vector.offset(p, 0, 1, 0) end
			end
		end
	end
end

-- Calls done(bases), or done(nil, error).
local function find_bases(open, done)
	local wanted = {}
	for team, side in pairs({red = -1, blue = 1}) do
		wanted[team] = open.bases[team]
			or vector.round(vector.add(open.center, vector.multiply(open.axis, side * open.settings.radius * 0.6)))
	end
	local waiting = 2
	local function loaded(_, _, remaining)
		if remaining > 0 then return end
		waiting = waiting - 1
		if waiting > 0 then return end
		local bases = {}
		for team, pos in pairs(wanted) do
			bases[team] = open.bases[team] or find_ground(pos)
			if not bases[team] then
				return done(nil, ("No good spot for the %s base. Stand somewhere and set it yourself."):format(team))
			end
			if math.hypot(bases[team].x - open.center.x, bases[team].z - open.center.z) > open.settings.radius - 3
				or math.abs(bases[team].y - open.center.y) > HEIGHT - 3 then
				return done(nil, ("The %s base is outside the arena."):format(team))
			end
		end
		if vector.distance(bases.red, bases.blue) < MIN_BASE_GAP then
			return done(nil, ("The bases must be at least %d blocks apart."):format(MIN_BASE_GAP))
		end
		done(bases)
	end
	for _, pos in pairs(wanted) do
		minetest.emerge_area(vector.offset(pos, -4, -HEIGHT, -4), vector.offset(pos, 4, HEIGHT, 4), loaded)
	end
end

---------------------------------------------------------------------------
-- The open game

local function in_lobby(name)
	return lobby and table.indexof(lobby.names, name) > 0
end

local function is_host(name)
	return lobby and (lobby.host == name or minetest.check_player_privs(name, {server = true}))
end

-- All of these return an error message, or nil.
local actions = {}

function actions.open(player, game)
	if lobby then return "A game is already open. Join that one." end
	local name = player:get_player_name()
	-- Bases go left and right of where the host is looking.
	local yaw = player:get_look_horizontal()
	lobby = {
		game = game,
		host = name,
		center = vector.round(player:get_pos()),
		axis = vector.new(math.cos(yaw), 0, math.sin(yaw)),
		settings = {},
		names = {name},
		bases = {},
	}
	for _, key in ipairs(GAMES[game].settings) do
		lobby.settings[key] = SETTINGS[key].default
	end
	say_all(("%s opened a game of %s! Join in the Games tab of your inventory, or type /games join")
		:format(name, GAMES[game].title))
end

function actions.join(player)
	local name = player:get_player_name()
	if not lobby then return "No game is open. Open one in the Games tab." end
	if in_lobby(name) then return "You have already joined." end
	table.insert(lobby.names, name)
	say_all(name .. " joined " .. GAMES[lobby.game].title .. ".")
	if match then say(name, "A match is being played. You're in the next one.") end
end

function actions.leave(player)
	local name = player:get_player_name()
	if not in_lobby(name) then return "You aren't in a game." end
	table.remove(lobby.names, table.indexof(lobby.names, name))
	if match and match.players[name] then
		exit(player)
		check_enough()
	end
	if #lobby.names == 0 then
		lobby = nil
		say_all("The game was closed.")
	else
		say_all(name .. " left the game.")
		if lobby.host == name then
			lobby.host = lobby.names[1]
			say(lobby.host, "You are the host now.")
		end
	end
end

function actions.close(player)
	if not is_host(player:get_player_name()) then return "Only the host can do that." end
	if match then finish("The match was stopped.") end
	lobby = nil
	say_all("The game was closed.")
end

function actions.stop(player)
	if not is_host(player:get_player_name()) then return "Only the host can do that." end
	if not match then return "No match is being played." end
	finish("The match was stopped.")
end

-- Everyone in the lobby, or nil and what stops the match from starting.
local function ready_players()
	local players = {}
	for _, name in ipairs(lobby.names) do
		local player = minetest.get_player_by_name(name)
		if player then
			if player:get_hp() <= 0 then
				return nil, name .. " has to respawn first."
			elseif player:get_attach() then
				return nil, name .. " has to get off what they're riding first."
			end
			table.insert(players, player)
		end
	end
	if #players < 2 then return nil, "You need at least 2 players." end
	return players
end

function actions.start(player)
	local host = player:get_player_name()
	if not is_host(host) then return "Only the host can do that." end
	if match or lobby.starting then return "The match has already started." end
	local players, err = ready_players()
	if not players then return err end

	local open = lobby
	local function begin()
		match = {
			game = open.game,
			center = open.center,
			radius = open.settings.radius,
			settings = table.copy(open.settings),
			players = {},
		}
		minetest.log("action", ("[minigames] %s started %s at %s"):format(
			host, open.game, minetest.pos_to_string(open.center)))
		-- Get open forms out of the way.
		for _, p in ipairs(players) do
			viewing[p:get_player_name()] = nil
			minetest.close_formspec(p:get_player_name(), "")
		end
		if open.game == "hide" then start_hide(players) else start_ctf(players) end
		refresh()
	end

	if open.game == "hide" then
		begin()
		return
	end
	open.starting = true
	find_bases(open, function(bases, problem)
		open.starting = nil
		if lobby ~= open or match then return end
		-- Players may have left or mounted something while the map loaded.
		if bases then players, problem = ready_players() end
		if not bases or not players then
			say(host, problem)
			return
		end
		open.found_bases = bases
		begin()
	end)
end

-- Host settings, not changeable during a match.
local function change(fn)
	return function(player, ...)
		if not is_host(player:get_player_name()) then return "Only the host can do that." end
		if match or lobby.starting then return "Wait until the match is over." end
		return fn(player, ...)
	end
end

actions.adjust = change(function(_, key, direction)
	local s = SETTINGS[key]
	if s and lobby.settings[key] then
		lobby.settings[key] = math.max(s.min, math.min(s.max, lobby.settings[key] + direction * s.step))
	end
end)

actions.move = change(function(player)
	lobby.center = vector.round(player:get_pos())
	lobby.bases = {}
	say(player:get_player_name(), "The middle of the arena is now where you stand.")
end)

actions.base = change(function(player, team)
	lobby.bases[team] = vector.round(player:get_pos())
	say(player:get_player_name(), ("The %s base is now where you stand."):format(team))
end)

---------------------------------------------------------------------------
-- Forms: the Games tab, and /games for players in creative mode

local FORM = "minigames:games"

local function build(player)
	local name = player:get_player_name()
	local form = {}
	local function add(text, ...)
		table.insert(form, text:format(...))
	end

	if not lobby then
		add("label[0.5,0.7;Open a game here. Where you stand is the middle of the arena.]")
		for i, id in ipairs(GAME_ORDER) do
			local y = i * 1.8 - 0.4
			add("box[0.3,%s;11.1,1.5;#00000030]", y)
			add("item_image[0.5,%s;1,1;%s]", y + 0.25, GAMES[id].icon)
			add("label[1.8,%s;%s]", y + 0.45, F(GAMES[id].title))
			add("label[1.8,%s;%s]", y + 1, F(GAMES[id].help))
			add("button[9.2,%s;2,0.8;open_%s;Open]", y + 0.35, id)
		end
		return table.concat(form)
	end

	local host = is_host(name)
	local joined = in_lobby(name)
	add("item_image[0.4,0.3;1,1;%s]", GAMES[lobby.game].icon)
	add("label[1.7,0.55;%s, hosted by %s]", F(GAMES[lobby.game].title), F(lobby.host))
	add("label[1.7,1.05;%s]", match and "A match is being played." or "Waiting for the host to start.")

	add("label[0.5,1.9;Players (%d)]", #lobby.names)
	local names = {}
	for i, n in ipairs(lobby.names) do names[i] = F(n) end
	add("textlist[0.4,2.2;4,6;names;%s]", table.concat(names, ","))

	for i, key in ipairs(GAMES[lobby.game].settings) do
		local s = SETTINGS[key]
		local y = 1.3 + i * 0.95
		add("label[4.9,%s;%s: %d %s]", y + 0.32, F(s.label), lobby.settings[key], s.unit)
		if host and not match then
			add("button[9.6,%s;0.8,0.65;less_%s;-]", y, key)
			add("button[10.5,%s;0.8,0.65;more_%s;+]", y, key)
		end
	end
	if host and not match then
		add("button[4.9,5.3;6.4,0.7;move;Move the arena to where I am]")
		if lobby.game == "ctf" then
			add("button[4.9,6.2;3.1,0.7;base_red;Red base here]")
			add("button[8.2,6.2;3.1,0.7;base_blue;Blue base here]")
			local set = {}
			for _, team in ipairs({"red", "blue"}) do
				table.insert(set, ("%s: %s"):format(TEAMS[team].title,
					lobby.bases[team] and "set by you" or "automatic"))
			end
			add("label[4.9,7.3;Bases - %s]", table.concat(set, ", "))
		end
	end

	if joined then
		add("button[0.4,8.6;3,0.9;leave;Leave]")
	else
		add("style[join;bgcolor=#3a9a3a]button[0.4,8.6;3,0.9;join;Join]")
	end
	if host then
		add("button[4.9,8.6;3.1,0.9;close;Close game]")
		if match then
			add("style[stop;bgcolor=#9a3a3a]button[8.2,8.6;3.1,0.9;stop;Stop match]")
		else
			add("style[start;bgcolor=#3a9a3a]button[8.2,8.6;3.1,0.9;start;Start]")
		end
	end
	return table.concat(form)
end

local leaving = {} -- [name] = true while disconnecting

local function show(player)
	local name = player:get_player_name()
	viewing[name] = true
	minetest.show_formspec(name, FORM, "formspec_version[6]size[11.75,10]" .. build(player))
end

function refresh()
	for _, player in ipairs(minetest.get_connected_players()) do
		if not leaving[player:get_player_name()] then
			mcl_inventory.update_inventory(player)
		end
		if viewing[player:get_player_name()] then show(player) end
	end
end

local function run(player, action, ...)
	local err = actions[action](player, ...)
	if err then say(player:get_player_name(), err) end
	refresh()
end

local function handle(player, fields)
	for _, action in ipairs({"join", "leave", "close", "stop", "start", "move"}) do
		if fields[action] and (lobby or action == "join") then
			return run(player, action)
		end
	end
	for field in pairs(fields) do
		local verb, what = field:match("^(%a+)_(.+)$")
		if verb == "open" and GAMES[what] then
			return run(player, "open", what)
		elseif lobby and verb == "base" and TEAMS[what] then
			return run(player, "base", what)
		elseif lobby and (verb == "less" or verb == "more") and SETTINGS[what] then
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
	description = "Play Hide and Seek or Capture the Flag",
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
		if not lobby and param ~= "join" then return false, "No game is open." end
		run(player, param)
		return true
	end,
})

---------------------------------------------------------------------------
-- Joining and leaving the server

minetest.register_on_joinplayer(function(player)
	-- Left over if the server crashed during a match.
	freeze(player, false)
	local pos = unstash(player)
	if pos then
		player:set_pos(pos)
		say(player:get_player_name(), "The match ended unexpectedly. You have your things back.")
	end
end)

minetest.register_on_leaveplayer(function(player)
	local name = player:get_player_name()
	viewing[name] = nil
	if in_lobby(name) then
		leaving[name] = true
		actions.leave(player)
		minetest.after(0, function()
			leaving[name] = nil
			refresh()
		end)
	end
end)

minetest.register_on_shutdown(function()
	if match then each(function(player) exit(player) end) end
end)
