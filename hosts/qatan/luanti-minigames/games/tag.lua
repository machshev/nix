-- Freeze Tag: taggers freeze runners, and runners free each other by touch.
-- The taggers win by having everyone frozen at once.
--
-- Hot Potato: one player holds a bomb and passes it on by tagging someone.
-- Whoever holds it when it goes off is out, until one player is left.

local mg = minigames

local HEAD_START = 5 -- seconds before the taggers may move
local SAFE = 2 -- seconds a freed runner can't be frozen again
local NO_TAG_BACK = 1.5 -- seconds before the bomb can be passed on again

mg.settings.fuse = {label = "Bomb goes off after", unit = "seconds", min = 10, max = 90, step = 5, default = 30}

---------------------------------------------------------------------------
-- Freeze Tag

local function frozen_count()
	local n = 0
	for _, part in pairs(mg.match.players) do
		if part.frozen then n = n + 1 end
	end
	return n
end

local freeze_tag = {
	title = "Freeze Tag",
	icon = "mcl_core:ice",
	help = "Free your frozen friends.",
	settings = {"radius", "time"},
	defaults = {radius = 30},
	min_players = 3,

	start = function(players)
		local match = mg.match
		match.go = mg.now() + HEAD_START
		mg.shuffle(players)
		for i, player in ipairs(players) do
			if i <= math.max(1, math.floor(#players / 4)) then
				mg.enter(player, "tagger", match.center)
				mg.freeze(player, true)
				mg.wear_tunic(player, mg.TEAMS.red.dye)
				mg.set_nametag(player, "[Tagger] " .. player:get_player_name())
				mg.title(player, "You are it!", "#ff5050", "Freeze everyone")
			else
				mg.enter(player, "runner", match.center)
				mg.title(player, "Run!", "#60ff60", "Touch frozen friends to free them")
			end
		end
	end,

	can_tag = function(_, _, a, b)
		if b.role ~= "runner" or a.frozen or mg.match.go then return false end
		if a.role == "tagger" then
			return not b.frozen and mg.now() >= (b.safe_until or 0)
		end
		return b.frozen
	end,

	tag = function(tagger, victim, a, b)
		local name = victim:get_player_name()
		if a.role == "tagger" then
			b.frozen = true
			mg.freeze(victim, true)
			mg.set_nametag(victim, "[Frozen] " .. name)
			mg.title(victim, "Frozen!", "#80d0ff", "Wait for a friend to touch you")
			mg.tell(("%s froze %s!"):format(tagger:get_player_name(), name))
		else
			b.frozen = nil
			b.safe_until = mg.now() + SAFE
			mg.freeze(victim, false)
			mg.drop_prop(b, "ice")
			victim:set_properties(b.old_props)
			mg.title(victim, "Free!", "#60ff60")
			mg.tell(("%s freed %s!"):format(tagger:get_player_name(), name))
		end
		mg.match.def.check()
	end,

	check = function()
		local runners = mg.count("runner")
		if mg.count("tagger") == 0 then
			mg.finish("No taggers left: the runners win!", "#60ff60")
		elseif runners == 0 or frozen_count() == runners then
			mg.finish("Everyone is frozen: the taggers win!", "#80d0ff")
		end
	end,

	step = function(left)
		local match = mg.match
		if left <= 0 then
			mg.finish("Time's up: the runners win!", "#60ff60")
			return
		end
		if match.go and mg.now() >= match.go then
			match.go = nil
			mg.each(function(player, part)
				if part.role == "tagger" then
					mg.freeze(player, false)
					mg.title(player, "Go!", "#ff5050")
				end
			end)
		end
		local status = ("Frozen: %d of %d   %s"):format(frozen_count(), mg.count("runner"), mg.clock(left))
		mg.each(function(player, part)
			if part.frozen then
				mg.wear_prop(player, part, "ice", {
					visual = "cube",
					visual_size = {x = 1.1, y = 2.1, z = 1.1},
					textures = {"default_ice.png^[opacity:140", "default_ice.png^[opacity:140",
						"default_ice.png^[opacity:140", "default_ice.png^[opacity:140",
						"default_ice.png^[opacity:140", "default_ice.png^[opacity:140"},
					use_texture_alpha = true,
				}, {x = 0, y = 9.5, z = 0})
			end
			mg.set_status(player, part, status, part.role == "tagger" and "#ff5050"
				or part.frozen and "#80d0ff" or "#60ff60")
		end)
	end,
}

---------------------------------------------------------------------------
-- Hot Potato

local BOMB = {
	visual = "cube",
	visual_size = {x = 0.6, y = 0.6, z = 0.6},
	textures = {"default_tnt_top.png", "default_tnt_bottom.png", "default_tnt_side.png",
		"default_tnt_side.png", "default_tnt_side.png", "default_tnt_side.png"},
	glow = 10,
}

local function give_bomb(player, part)
	part.role = "holder"
	mg.match.passed = mg.now()
	mg.speed(player, 1.2)
	mg.title(player, "You have it!", "#ff5050", "Pass the bomb on by tagging someone")
end

local function take_bomb(player, part)
	part.role = "player"
	mg.drop_prop(part, "bomb")
	mg.speed(player, nil)
end

local function new_round()
	local match = mg.match
	match.boom = mg.now() + match.settings.fuse
	local names = mg.names()
	local name = names[math.random(#names)]
	mg.tell(name .. " has the bomb!")
	give_bomb(minetest.get_player_by_name(name), match.players[name])
end

local function explode(name)
	local player = minetest.get_player_by_name(name)
	local pos = vector.offset(player:get_pos(), 0, 1, 0)
	minetest.sound_play("tnt_explode", {pos = pos, gain = 1, max_hear_distance = 64}, true)
	minetest.add_particlespawner({
		amount = 80,
		time = 0.1,
		pos = {min = vector.offset(pos, -1, -1, -1), max = vector.offset(pos, 1, 1, 1)},
		vel = {min = vector.new(-4, 0, -4), max = vector.new(4, 6, 4)},
		exptime = {min = 0.5, max = 1.2},
		size = {min = 3, max = 7},
		glow = 14,
		texture = "[fill:4x4:#ff9030",
	})
	mg.tell("BOOM! " .. name .. " is out.")
	mg.exit(player)
	mg.title(player, "BOOM!", "#ff5050", "You're out")
end

local hot_potato = {
	title = "Hot Potato",
	icon = "mcl_tnt:tnt",
	help = "Don't be holding the bomb.",
	settings = {"radius", "fuse"},
	defaults = {radius = 20},

	start = function(players)
		for _, player in ipairs(players) do
			mg.enter(player, "player", mg.match.center)
			mg.title(player, "Scatter!", "#ffcc40", "Someone will get the bomb soon")
		end
		mg.match.next_round = mg.now() + HEAD_START
	end,

	can_tag = function(_, _, a)
		return a.role == "holder" and mg.now() - mg.match.passed >= NO_TAG_BACK
	end,

	tag = function(tagger, victim, a, b)
		take_bomb(tagger, a)
		give_bomb(victim, b)
		mg.tell(("%s passed the bomb to %s!"):format(tagger:get_player_name(), victim:get_player_name()))
	end,

	check = function()
		local names = mg.names()
		if #names <= 1 then
			mg.finish(names[1] and names[1] .. " wins Hot Potato!" or "Nobody is left.", "#ffcc40")
		end
	end,

	step = function()
		local match = mg.match
		local holder = mg.names("holder")[1]
		if not match.next_round and not holder then -- the holder left
			match.next_round = mg.now() + 2
		end
		if match.next_round then
			if mg.now() < match.next_round then
				mg.each(function(player, part)
					mg.set_status(player, part, "Next bomb in " .. mg.clock(match.next_round - mg.now()))
				end)
				return
			end
			match.next_round = nil
			new_round()
			holder = mg.names("holder")[1]
		end
		local left = match.boom - mg.now()
		if left <= 0 then
			explode(holder)
			match.next_round = mg.now() + 3
			match.def.check()
			return
		end
		mg.each(function(player, part, name)
			if part.role == "holder" then
				mg.wear_prop(player, part, "bomb", BOMB, {x = 0, y = 23, z = 0})
			end
			mg.set_status(player, part, ("%s   %s"):format(
				name == holder and "Pass it on!" or holder .. " has the bomb", mg.clock(left)),
				name == holder and "#ff5050" or "#ffffff")
		end)
	end,
}

mg.register("freeze", freeze_tag)
mg.register("potato", hot_potato)
