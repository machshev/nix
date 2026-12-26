-- Hide and Seek: seekers are blindfolded while the others hide. Anyone found
-- becomes a seeker too. Hiders still hidden when time runs out win. The first
-- one found seeks first in the next round.
--
-- Prop Hunt: the same, but hiders look like a block. They hit a block to turn
-- into it, and line up with the block grid when they stand still. Seekers
-- have to click on them; bumping into them isn't enough.

local mg = minigames

mg.settings.hide_time = {label = "Time to hide", unit = "seconds", min = 15, max = 120, step = 15, default = 45}

local SETTLE = 0.7 -- seconds of standing still before a disguise lines up

local DISGUISES = {
	normal = true, allfaces = true, allfaces_optional = true, glasslike = true,
	glasslike_framed = true, glasslike_framed_optional = true, plantlike = true,
	nodebox = true, mesh = true,
}

local function remove_disguise(player, part)
	mg.drop_prop(part, "disguise")
	part.node = nil
	if mcl_player.players[player] then
		mcl_player.player_set_visibility(player, true)
	end
end

local function disguise(player, part, node)
	mg.drop_prop(part, "disguise")
	part.node = node
	part.settled = false
	mcl_player.player_set_visibility(player, false)
end

local function step_disguise(player, part)
	local pos = player:get_pos()
	if not part.still_pos or vector.distance(pos, part.still_pos) > 0.05 then
		part.still_pos = pos
		part.still_since = mg.now()
	end
	local settled = mg.now() - part.still_since >= SETTLE
	local obj = part.props.disguise
	if settled ~= part.settled or not obj or not obj:is_valid() then
		mg.drop_prop(part, "disguise")
		part.settled = settled
		local props = {visual = "node", node = part.node, visual_size = {x = 1, y = 1, z = 1}, pointable = true,
			selectionbox = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}}
		if settled then
			obj = mg.add_prop(vector.round(vector.offset(pos, 0, 0.5, 0)), props)
			part.props.disguise = obj
		else
			obj = mg.wear_prop(player, part, "disguise", props, {x = 0, y = 5, z = 0})
		end
		if obj then obj:get_luaentity()._disguise_of = player:get_player_name() end
	end
end

local function register(id, def, props)
	def.settings = {"radius", "hide_time", "time"}

	function def.start(players)
		local match, open = mg.match, mg.match.open
		mg.shuffle(players)
		-- The first one found last time goes first; one seeker per five players.
		for i, player in ipairs(players) do
			if player:get_player_name() == open.next_seeker then
				table.insert(players, 1, table.remove(players, i))
				break
			end
		end
		open.next_seeker = nil
		local seekers = math.max(1, math.floor(#players / 5))

		match.phase = "hide"
		match.ends = mg.now() + match.settings.hide_time
		for i, player in ipairs(players) do
			if i <= seekers then
				local part = mg.enter(player, "seeker", match.center)
				mg.freeze(player, true)
				mg.blindfold(player, part, true)
				mg.title(player, "You are seeking!", "#ffcc40", "No peeking...")
			else
				local part = mg.enter(player, "hider", match.center)
				mg.set_nametag(player, nil)
				mg.title(player, "Hide!", "#60ff60", props and "Hit a block to turn into it" or "The seeker is counting")
				if props then disguise(player, part, {name = "mcl_barrels:barrel_closed"}) end
			end
		end
	end

	function def.can_tag(_, _, a, b)
		return mg.match.phase == "seek" and a.role == "seeker" and b.role == "hider"
	end

	function def.tag(seeker, hider, _, part)
		local name = hider:get_player_name()
		part.role = "seeker"
		hider:set_properties(part.old_props)
		if props then remove_disguise(hider, part) end
		mg.match.open.next_seeker = mg.match.open.next_seeker or name
		mg.tell(("%s found %s! Hiders left: %d"):format(seeker:get_player_name(), name, mg.count("hider")))
		mg.title(hider, "Found!", "#ffcc40", "Now help to seek")
		def.check()
	end

	function def.check()
		if mg.count("hider") == 0 then
			mg.finish("Everyone was found: the seekers win!", "#ffcc40")
		elseif mg.count("seeker") == 0 then
			mg.finish("No seekers left: the hiders win!", "#60ff60")
		end
	end

	function def.step(left)
		local match = mg.match
		if left <= 0 and match.phase == "seek" then
			mg.finish("Time's up! Never found: " .. table.concat(mg.names("hider"), ", "), "#60ff60")
			return
		elseif left <= 0 then
			match.phase = "seek"
			left = match.settings.time * 60
			match.ends = mg.now() + left
			mg.each(function(player, part)
				if part.role == "seeker" then
					mg.freeze(player, false)
					mg.blindfold(player, part, false)
					mg.title(player, "Go!", "#ffcc40", "Click on a hider to find them")
				else
					mg.title(player, "The seeker is coming!", "#ff5050")
				end
			end)
		end
		local hiders = mg.count("hider")
		mg.each(function(player, part)
			local seeker = part.role == "seeker"
			if part.node then step_disguise(player, part) end
			if match.phase == "hide" then
				mg.set_status(player, part, (seeker and "Counting... " or "Hide! ") .. mg.clock(left))
			else
				mg.set_status(player, part, ("%s   Hiders left: %d   %s"):format(
					seeker and "Seek!" or "Stay hidden!", hiders, mg.clock(left)),
					seeker and "#ffcc40" or "#60ff60")
			end
		end)
	end

	if props then
		def.bump = false
		def.single_clicks = true

		function def.punch(player, part, _, node)
			local ndef = minetest.registered_nodes[node.name]
			if part.node and ndef and DISGUISES[ndef.drawtype or "normal"] and node.name ~= part.node.name then
				disguise(player, part, {name = node.name, param2 = node.param2})
				mg.say(player:get_player_name(), "You look like: "
					.. minetest.get_translated_string("en", ndef.description or node.name):match("^[^\n]*"))
			end
		end

		function def.on_exit(player, part)
			if part.node then remove_disguise(player, part) end
		end
	end

	mg.register(id, def)
end

register("hide", {
	title = "Hide and Seek",
	icon = "mcl_trees:leaves_oak",
	help = "Anyone who is found seeks too.",
}, false)

register("props", {
	title = "Prop Hunt",
	icon = "mcl_barrels:barrel_closed",
	help = "Hide by looking like a block.",
}, true)
