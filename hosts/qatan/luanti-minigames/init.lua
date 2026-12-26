-- Party games played in the normal world: Hide and Seek, Prop Hunt, Capture
-- the Flag, Freeze Tag, Hot Potato, King of the Hill, Treasure Hunt, races,
-- Spleef and Build Battle.
--
-- Anyone opens a game from the Games inventory tab (or /games) where they
-- stand; that spot becomes the middle of a round arena. Others join, the host
-- starts, and everyone is brought there. Afterwards they all go back to where
-- they were, and the game stays open for another round.
--
-- Tagging is clicking on a player within reach, or bumping into them. It does
-- no damage, and doesn't use punches: with enable_pvp off the engine drops
-- those before mods see them.
--
-- During a match players can't be hurt, dig or build, and their items are put
-- away. The items are kept in the player's own metadata, which is saved
-- together with the inventory, so after a crash they are given back on the
-- next join. Flags, gems and so on are entities that are never saved. Only
-- Spleef and Build Battle place blocks, on platforms in the sky; see sky.lua.
--
-- This file runs matches, lobby.lua is the open game and its menu, and each
-- file in games/ registers games with minigames.register(id, def):
--   title, icon, help   for the menu
--   settings            keys of minigames.settings, defaults overrides them
--   min_players         2 if not given
--   prepare(open, done) optional; calls done(true) or done(nil, error) once
--                       the map is ready. May store things in open, and set
--                       open.arena = {center, radius} to use another arena.
--   start(players)      calls minigames.enter for each of them
--   step(left)          every 0.25 s, with the seconds until match.ends
--   check()             finishes the match if it can't or needn't go on
--   can_tag(a, b, pa, pb), tag(tagger, victim, pa, pb)
--   bump = false        touching doesn't tag, only clicking does
--   single_clicks       holding the button down doesn't keep tagging
--   punch(player, part, pos, node)     a participant hit a block
--   bounds(player, part, pos)          instead of the round arena
--   can_build(pos, name)               where participants may place blocks
--   riding(settings)    riding things is allowed
--   on_exit(player, part), cleanup()
--   teams               players can pick a team in the menu (open.teams)
--   buttons(open), on_button(player, what)   more host buttons in the menu

minigames = {
	games = {},
	order = {},
	HEIGHT = 60, -- nodes above and below the middle that are in bounds
	-- The match being played: {def, id, center, radius, settings, open,
	-- players = {[name] = part}, ends, ...}
	match = nil,
	-- The open game, see lobby.lua. It outlives matches.
	lobby = nil,
	TEAMS = {
		red = {title = "Red", color = "#ff5050", dye = "#d02020", banner = "unicolor_red", other = "blue"},
		blue = {title = "Blue", color = "#60a0ff", dye = "#2050d0", banner = "unicolor_blue", other = "red"},
	},
	settings = {
		radius = {label = "Arena radius", unit = "blocks", min = 20, max = 100, step = 10, default = 40},
		time = {label = "Match length", unit = "minutes", min = 1, max = 20, step = 1, default = 5},
	},
}
local mg = minigames

local REACH = 4.5 -- nodes, for clicking on a player
local BUMP = 1.2 -- nodes, for touching one
local CLICK_GAP = 0.6 -- seconds between clicks, with single_clicks
local STASH = "minigames:stash"
local KIT = "minigames_kit" -- marks items lent for the match
local GRACE = 5 -- seconds without fall damage after a match
local LISTS = {"main", "craft", "armor", "offhand"}

function mg.register(id, def)
	def.id = id
	mg.games[id] = def
	table.insert(mg.order, id)
end

function mg.now()
	return minetest.get_us_time() / 1e6
end

function mg.say(name, text)
	minetest.chat_send_player(name, "[Games] " .. text)
end

function mg.say_all(text)
	minetest.chat_send_all("[Games] " .. text)
end

-- Titles are huge, so long texts are shown at the subtitle's size.
function mg.title(player, text, color, subtitle)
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

function mg.clock(seconds)
	seconds = math.max(0, math.ceil(seconds))
	return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
end

function mg.shuffle(list)
	for i = #list, 2, -1 do
		local j = math.random(i)
		list[i], list[j] = list[j], list[i]
	end
	return list
end

function mg.part_of(player)
	return mg.match and mg.match.players[player:get_player_name()]
end

-- Calls fn(player, part, name) for everyone in the match.
function mg.each(fn)
	-- A copy, as fn may take players out of the match.
	local parts = {}
	for name, part in pairs(mg.match.players) do parts[name] = part end
	for name, part in pairs(parts) do
		local player = minetest.get_player_by_name(name)
		if player then fn(player, part, name) end
	end
end

-- Everyone with a role (or everyone), as a sorted list of names.
function mg.names(role)
	local names = {}
	for name, part in pairs(mg.match.players) do
		if not role or part.role == role then table.insert(names, name) end
	end
	table.sort(names)
	return names
end

function mg.count(role)
	return #mg.names(role)
end

function mg.tell(text)
	for _, name in ipairs(mg.names()) do mg.say(name, text) end
end

-- "Ann (3), Bob (1)", highest part.score first, and the names in first place.
function mg.ranking(unit)
	local names = mg.names()
	table.sort(names, function(a, b)
		local sa, sb = mg.match.players[a].score or 0, mg.match.players[b].score or 0
		if sa ~= sb then return sa > sb end
		return a < b
	end)
	local texts, best = {}, {}
	local top = names[1] and mg.match.players[names[1]].score or 0
	for _, name in ipairs(names) do
		local score = mg.match.players[name].score or 0
		table.insert(texts, ("%s (%s%s)"):format(name, score, unit or ""))
		if score == top then table.insert(best, name) end
	end
	return table.concat(texts, ", "), best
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

function mg.is_kit(stack)
	return stack:get_meta():get_string(KIT) ~= ""
end

-- Marks a stack as lent: it can't be dropped, and vanishes after the match.
function mg.kit(stack)
	stack = ItemStack(stack)
	stack:get_meta():set_string(KIT, "1")
	return stack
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
			if not stack:is_empty() and not mg.is_kit(stack) then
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

function mg.freeze(player, on)
	for _, attribute in ipairs({"speed", "jump"}) do
		if on then
			playerphysics.add_physics_factor(player, attribute, "minigames:freeze", 0)
		else
			playerphysics.remove_physics_factor(player, attribute, "minigames:freeze")
		end
	end
end

-- A speed factor for the match, or nil for normal speed.
function mg.speed(player, factor)
	if factor then
		playerphysics.add_physics_factor(player, "speed", "minigames:speed", factor)
	else
		playerphysics.remove_physics_factor(player, "speed", "minigames:speed")
	end
end

---------------------------------------------------------------------------
-- What players see

local function hex(color)
	return tonumber(color:sub(2), 16)
end

function mg.set_status(player, part, text, color)
	color = color or "#ffffff"
	if part.status == text .. color then return end
	part.status = text .. color
	if not part.status_id then
		part.status_id = player:hud_add({
			type = "text",
			position = {x = 1, y = 0},
			offset = {x = -20, y = 20},
			alignment = {x = -1, y = 1},
			scale = {x = 100, y = 100},
			size = {x = 2, y = 2},
			number = hex(color),
			text = text,
			z_index = 1001,
		})
	else
		player:hud_change(part.status_id, "text", text)
		player:hud_change(part.status_id, "number", hex(color))
	end
end

function mg.blindfold(player, part, on)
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

-- Shows or moves the marker called key. Without a pos it is removed.
function mg.waypoint(player, part, key, pos, text, color)
	local id = part.waypoints[key]
	if not pos then
		if id then player:hud_remove(id) end
		part.waypoints[key] = nil
	elseif id then
		player:hud_change(id, "world_pos", pos)
		player:hud_change(id, "name", text)
	else
		part.waypoints[key] = player:hud_add({
			type = "waypoint",
			name = text,
			text = " blocks",
			precision = 1,
			number = hex(color),
			world_pos = pos,
		})
	end
end

-- Hides the name tag without a text. A blank one, as an empty one makes
-- clients show the player's name. Mineclonia keeps changing the tag's colour,
-- so that can't be used.
function mg.set_nametag(player, text)
	player:set_properties({
		nametag = text or " ",
		nametag_bgcolor = not text and "#00000000" or false,
		show_on_minimap = text ~= nil,
	})
end

function mg.wear_tunic(player, dye)
	player:get_inventory():set_stack("armor", 3, dye and mg.kit(
		mcl_armor.colorize_leather_armor(ItemStack("mcl_armor:chestplate_leather"), dye)) or "")
	mcl_armor.update(player)
end

-- Scenery: whatever properties the game gives it. Never saved.
minetest.register_entity("minigames:prop", {
	initial_properties = {
		visual = "cube",
		textures = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
		physical = false,
		pointable = false,
		static_save = false,
	},
	on_activate = function(self)
		self.object:set_armor_groups({immortal = 1})
	end,
})

function mg.add_prop(pos, props)
	local obj = minetest.add_entity(pos, "minigames:prop")
	if obj then obj:set_properties(props) end
	return obj
end

-- Fixes a prop called key to a player until mg.drop_prop or the match ends.
-- Can be called repeatedly, to put back one that has vanished.
function mg.wear_prop(player, part, key, props, offset)
	local obj = part.props[key]
	if obj and obj:is_valid() then return obj end
	obj = mg.add_prop(player:get_pos(), props)
	part.props[key] = obj
	if obj then obj:set_attach(player, "", offset, vector.zero()) end
	return obj
end

function mg.drop_prop(part, key)
	local obj = part.props[key]
	part.props[key] = nil
	if obj and obj:is_valid() then obj:remove() end
end

-- A ring of particles on the ground, seen by everyone nearby.
function mg.ring(pos, radius, color, name)
	local n = math.ceil(radius * 4)
	for i = 1, n do
		local a = i / n * 2 * math.pi
		minetest.add_particle({
			pos = vector.offset(pos, math.cos(a) * radius, 0.3, math.sin(a) * radius),
			velocity = {x = 0, y = 0.6, z = 0},
			expirationtime = 0.6,
			size = 2,
			glow = 14,
			texture = "[fill:4x4:" .. color,
			playername = name,
		})
	end
end

---------------------------------------------------------------------------
-- Entering and leaving a match

-- With keep, the player stays where they are, with their own things.
function mg.enter(player, role, pos, keep)
	local name = player:get_player_name()
	unstash(player) -- never overwrite an older stash
	local props = player:get_properties()
	local part = {
		role = role,
		keep = keep,
		last_pos = pos,
		waypoints = {},
		props = {},
		old_props = {
			nametag = props.nametag,
			nametag_bgcolor = props.nametag_bgcolor or false,
			show_on_minimap = props.show_on_minimap,
		},
	}
	mg.match.players[name] = part
	if not keep then
		stash(player)
		mcl_potions.clear_effect(player, "invisibility")
		player:set_pos(pos)
	end
	return part
end

-- [name] = when fall damage is back. Players may be sent home mid-fall.
local grace = {}

-- Takes a player out of the match, without checking whether it can go on.
-- With stay they aren't moved back (they are riding something).
function mg.exit(player, stay)
	local name = player:get_player_name()
	local part = mg.match.players[name]
	if not part then return end
	if mg.match.def.on_exit then mg.match.def.on_exit(player, part) end
	mg.match.players[name] = nil
	grace[name] = mg.now() + GRACE
	mg.freeze(player, false)
	mg.speed(player, nil)
	mg.blindfold(player, part, false)
	if part.status_id then player:hud_remove(part.status_id) end
	for _, id in pairs(part.waypoints) do player:hud_remove(id) end
	for key in pairs(part.props) do mg.drop_prop(part, key) end
	player:set_properties(part.old_props)
	local pos = unstash(player)
	if pos and not stay then player:set_pos(pos) end
end

function mg.finish(text, color, subtitle)
	mg.say_all(text)
	mg.each(function(player)
		mg.exit(player)
		mg.title(player, text, color, subtitle)
	end)
	if mg.match.def.cleanup then mg.match.def.cleanup() end
	mg.match = nil
	mg.refresh()
end

-- Starts a match of the open game. Players and map must be ready.
function mg.begin(open, players)
	mg.match = {
		id = open.game,
		def = mg.games[open.game],
		open = open,
		center = open.arena and open.arena.center or open.center,
		radius = open.arena and open.arena.radius or open.settings.radius or 40,
		settings = table.copy(open.settings),
		players = {},
	}
	mg.match.ends = mg.now() + (open.settings.time or 5) * 60
	mg.match.def.start(players)
end

---------------------------------------------------------------------------
-- Tagging

local function try_tag(tagger, victim)
	local a, b = mg.part_of(tagger), mg.part_of(victim)
	local def = mg.match.def
	if a and b and a ~= b and def.can_tag and def.can_tag(tagger, victim, a, b) then
		def.tag(tagger, victim, a, b)
	end
end

local function eye_pos(player)
	return vector.offset(player:get_pos(), 0, player:get_properties().eye_height, 0)
end

-- The player someone is looking at, within reach and not behind a wall.
-- Plants and the like don't count as walls. Disguises count as the player.
local function pointed_player(player)
	local from = eye_pos(player)
	local to = vector.add(from, vector.multiply(player:get_look_dir(), REACH))
	for hit in minetest.raycast(from, to, true, false) do
		if hit.type == "object" then
			local ent = hit.ref:get_luaentity()
			local ref = ent and ent._disguise_of and minetest.get_player_by_name(ent._disguise_of) or hit.ref
			if ref:is_player() and ref ~= player then return ref end
		else
			local def = minetest.registered_nodes[minetest.get_node(hit.under).name]
			if not def or def.walkable then return end
		end
	end
end

local function step_tags()
	local def = mg.match.def
	if not def.can_tag then return end
	local players = {}
	mg.each(function(player) table.insert(players, player) end)
	for _, tagger in ipairs(players) do
		local part = mg.part_of(tagger)
		local control = tagger:get_player_control()
		local down = control.dig or control.place
		local clicked = down
		if def.single_clicks and part then
			clicked = down and not part.down and mg.now() >= (part.next_click or 0)
			part.down = down
			if clicked then part.next_click = mg.now() + CLICK_GAP end
		end
		if clicked then
			local victim = pointed_player(tagger)
			if victim then try_tag(tagger, victim) end
		end
		if not mg.match then return end
		if def.bump ~= false then
			for _, victim in ipairs(players) do
				if victim ~= tagger
					and vector.distance(tagger:get_pos(), victim:get_pos()) < BUMP
					and minetest.line_of_sight(eye_pos(tagger), eye_pos(victim)) then
					try_tag(tagger, victim)
					if not mg.match then return end
				end
			end
		end
	end
end

-- Catches clicks too short for step_tags to see.
minetest.register_on_rightclickplayer(function(victim, tagger)
	if not mg.match or not tagger or not tagger:is_player() then return end
	local part = mg.part_of(tagger)
	if part and mg.match.def.single_clicks then
		if mg.now() < (part.next_click or 0) then return end
		part.next_click = mg.now() + CLICK_GAP
	end
	try_tag(tagger, victim)
end)

minetest.register_on_punchnode(function(pos, node, player)
	local part = player and player:is_player() and mg.part_of(player)
	if part and mg.match.def.punch then
		mg.match.def.punch(player, part, pos, node)
	end
end)

---------------------------------------------------------------------------
-- Staying in the arena

-- Red specks along the edge, for a player close to it.
local function show_edge(name, pos)
	local match = mg.match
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
	local match = mg.match
	mg.each(function(player, part, name)
		if player:get_attach() and not (match.def.riding and match.def.riding(match.settings)) then
			mg.exit(player, true)
			mg.say(name, "You left the match by riding something.")
			return
		end
		local pos = player:get_pos()
		if match.def.bounds then
			match.def.bounds(player, part, pos)
			return
		end
		local distance = math.hypot(pos.x - match.center.x, pos.z - match.center.z)
		if distance > match.radius or math.abs(pos.y - match.center.y) > mg.HEIGHT then
			player:set_pos(part.last_pos)
			mg.title(player, "Stay in the arena!", "#ff5050")
		else
			if distance < match.radius - 1 then part.last_pos = pos end
			if distance > match.radius - 8 then show_edge(name, pos) end
		end
	end)
end

local since_slow = 0
minetest.register_globalstep(function(dtime)
	if not mg.match then return end
	step_tags()
	since_slow = since_slow + dtime
	if since_slow < 0.25 then return end
	since_slow = 0
	if mg.match then step_bounds() end
	if mg.match then mg.match.def.check() end
	if mg.match then mg.match.def.step(mg.match.ends - mg.now()) end
end)

---------------------------------------------------------------------------
-- What players in a match can't do

mcl_damage.register_modifier(function(obj, _, reason)
	if not obj:is_player() then return end
	if mg.part_of(obj) then return 0 end
	if reason.type == "fall" and mg.now() < (grace[obj:get_player_name()] or 0) then return 0 end
end, -3000)

local is_protected = minetest.is_protected
function minetest.is_protected(pos, name)
	local part = mg.match and mg.match.players[name]
	if part and not part.keep then
		return not (mg.match.def.can_build and mg.match.def.can_build(pos, name))
	end
	return mg.sky_contains(pos) or is_protected(pos, name)
end

-- Lent items can't be moved out of the inventory or dropped. In the main
-- inventory they can be rearranged.
minetest.register_allow_player_inventory_action(function(player, action, inv, info)
	if not mg.part_of(player) then return end
	local stack = info.stack or inv:get_stack(info.from_list, info.from_index)
	if mg.is_kit(stack)
		and not (action == "move" and info.from_list == "main" and info.to_list == "main") then
		return 0
	end
end)

local item_drop = minetest.item_drop
function minetest.item_drop(stack, dropper, pos)
	if mg.is_kit(stack) then return stack end
	return item_drop(stack, dropper, pos)
end

-- Lent blocks don't run out, and digging them up gives nothing.
minetest.register_on_placenode(function(_, _, placer, _, stack)
	if placer and placer:is_player() and mg.part_of(placer) and mg.is_kit(stack) then
		return true
	end
end)

local handle_node_drops = minetest.handle_node_drops
function minetest.handle_node_drops(pos, drops, digger)
	local part = digger and digger:is_player() and mg.part_of(digger)
	if part and not part.keep then return end
	return handle_node_drops(pos, drops, digger)
end

---------------------------------------------------------------------------
-- Joining and leaving the server

minetest.register_on_joinplayer(function(player)
	-- Left over if the server crashed during a match.
	mg.freeze(player, false)
	mg.speed(player, nil)
	local pos = unstash(player)
	if pos then
		player:set_pos(pos)
		mg.say(player:get_player_name(), "The match ended unexpectedly. You have your things back.")
	end
end)

minetest.register_on_shutdown(function()
	if mg.match then mg.each(function(player) mg.exit(player) end) end
end)

local path = minetest.get_modpath("minigames")
for _, file in ipairs({"ground", "sky", "lobby", "games/hide", "games/teams", "games/tag",
	"games/treasure", "games/race", "games/spleef", "games/build"}) do
	dofile(path .. "/" .. file .. ".lua")
end
