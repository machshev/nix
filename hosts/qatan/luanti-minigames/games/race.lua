-- Races through checkpoints that the host sets by standing at them. The start
-- is where the game was opened, and the last checkpoint is the finish.
--
-- Boats and wingsuits are lent for the race. With "Bring your own" players
-- keep their things and are not moved: they come to the start on whatever
-- they like, such as a dragon or a plane, and stay where they finish.

local mg = minigames

mg.settings.vehicle = {label = "Travel", default = "foot", choices = {
	{"foot", "On foot"}, {"boat", "Boats"}, {"wingsuit", "Wingsuits"}, {"own", "Bring your own"},
}}
mg.settings.laps = {label = "Laps", min = 1, max = 10, step = 1, default = 1}

local COUNTDOWN = 5
local OWN_RANGE = 25 -- nodes from the start that players must be in
local LAST_CALL = 60 -- seconds for the others once someone has finished

local function reach(settings)
	return (settings.vehicle == "foot" or settings.vehicle == "boat") and 5 or 12
end

local function lend_boat(player, part)
	local pos = player:get_pos()
	local obj = minetest.add_entity(vector.offset(pos, 0, 0.5, 0), "mcl_boats:boat")
	if not obj then return end
	part.boat = obj
	-- Can't be broken, and leaves nothing behind.
	obj:set_properties({static_save = false})
	obj:set_armor_groups({immortal = 1})
	obj:set_yaw(player:get_look_horizontal())
	obj:get_luaentity()._itemstring = ""
	obj:get_luaentity():on_rightclick(player)
end

local function lend_wingsuit(player)
	local inv = player:get_inventory()
	inv:set_stack("armor", 3, mg.kit("mcl_armor:elytra"))
	mcl_armor.update(player)
	if minetest.registered_items["mcl_fireworks:rocket_2"] then
		inv:set_stack("main", 1, mg.kit("mcl_fireworks:rocket_2 32"))
	end
end

local function go()
	local match = mg.match
	match.phase = "race"
	match.started = mg.now()
	match.ends = mg.now() + match.settings.time * 60
	mg.each(function(player, part)
		mg.freeze(player, false)
		if match.settings.vehicle == "boat" then lend_boat(player, part) end
		mg.title(player, "Go!", "#60ff60")
	end)
end

mg.register("race", {
	title = "Race",
	icon = "mcl_boats:boat_oak",
	help = "Run, row or fly through checkpoints.",
	settings = {"vehicle", "laps", "time"},
	move_label = "Move the start to where I am",

	riding = function(settings) return settings.vehicle ~= "foot" end,
	own_ride = function(settings) return settings.vehicle == "own" end,

	buttons = function(open)
		return {{"add", "Checkpoint here"}, {"clear", "Clear checkpoints"}},
			("Checkpoints: %d. The last one is the finish."):format(#open.points)
	end,

	on_button = function(player, what)
		local points = mg.lobby.points
		if what == "clear" then
			mg.lobby.points = {}
		elseif what == "add" then
			local pos = vector.round(player:get_pos())
			local last = points[#points] or mg.lobby.center
			if vector.distance(pos, last) < 10 then
				return "Checkpoints must be at least 10 blocks apart."
			end
			table.insert(points, pos)
			mg.say(player:get_player_name(), ("Checkpoint %d is where you stand."):format(#points))
		end
	end,

	prepare = function(open, done)
		if #open.points == 0 then
			return done(nil, "Go to where the race should lead, and press Checkpoint here.")
		end
		if open.settings.laps > 1 and #open.points < 2 then
			return done(nil, "A race with laps needs at least 2 checkpoints.")
		end
		if open.settings.vehicle == "own" then
			for _, name in ipairs(open.names) do
				local player = minetest.get_player_by_name(name)
				if player and vector.distance(player:get_pos(), open.center) > OWN_RANGE then
					return done(nil, name .. " isn't at the start yet.")
				end
			end
		end
		done(true)
	end,

	start = function(players)
		local match = mg.match
		local own = match.settings.vehicle == "own"
		match.phase = "ready"
		match.ends = mg.now() + COUNTDOWN
		match.finished = 0
		match.points = {}
		for _ = 1, match.settings.laps do
			for _, pos in ipairs(match.open.points) do table.insert(match.points, pos) end
		end
		for i, player in ipairs(players) do
			-- Boats need some room between them.
			local spot = match.center
			if match.settings.vehicle == "boat" then
				spot = vector.offset(spot, ((i - 1) % 4 - 1.5) * 2, 0, math.floor((i - 1) / 4) * 2)
			end
			local part = mg.enter(player, "racer", spot, own)
			part.next = 1
			if not own then mg.freeze(player, true) end
			if match.settings.vehicle == "wingsuit" then lend_wingsuit(player) end
			mg.title(player, "Get ready!", "#ffcc40")
		end
	end,

	bounds = function() end,

	check = function()
		if mg.count() == 0 then mg.finish("Everyone left the race.") end
	end,

	step = function(left)
		local match = mg.match
		if match.phase == "ready" then
			if left <= 0 then return go() end
			mg.each(function(player, part)
				mg.waypoint(player, part, "next", match.points[1], "Checkpoint 1", "#ffcc40")
				mg.set_status(player, part, "Starting in " .. math.ceil(left), "#ffcc40")
			end)
			return
		end

		mg.each(function(player, part, name)
			local target = match.points[part.next]
			if part.role == "racer" and vector.distance(player:get_pos(), target) <= reach(match.settings) then
				part.next = part.next + 1
				minetest.sound_play("awards_got_generic", {to_player = name, gain = 0.3}, true)
				if not match.points[part.next] then
					part.role = "done"
					match.finished = match.finished + 1
					part.place = match.finished
					part.time = mg.now() - match.started
					mg.waypoint(player, part, "next", nil)
					mg.title(player, "Number " .. part.place .. "!", "#60ff60", mg.clock(part.time))
					mg.tell(("%s finished in place %d, in %s."):format(name, part.place, mg.clock(part.time)))
					if part.place == 1 then
						match.ends = math.min(match.ends, mg.now() + LAST_CALL)
					end
				end
			end
		end)

		local racing = mg.count("racer")
		if racing == 0 or left <= 0 then
			local done = mg.names("done")
			table.sort(done, function(a, b) return match.players[a].place < match.players[b].place end)
			for i, name in ipairs(done) do
				done[i] = ("%d. %s (%s)"):format(match.players[name].place, name, mg.clock(match.players[name].time))
			end
			mg.finish(#done > 0 and "Race over! " .. table.concat(done, ", ")
				or "Time's up! Nobody finished.", "#60ff60")
			return
		end

		mg.each(function(player, part)
			if part.role == "done" then
				mg.set_status(player, part, ("You came in number %d\nStill racing: %d   %s"):format(
					part.place, racing, mg.clock(left)), "#60ff60")
				return
			end
			local target = match.points[part.next]
			local last = part.next == #match.points
			mg.waypoint(player, part, "next", target, last and "Finish" or "Checkpoint " .. part.next, "#ffcc40")
			if vector.distance(player:get_pos(), target) < 60 then
				mg.ring(target, reach(match.settings), last and "#60ff60" or "#ffcc40", player:get_player_name())
			end
			mg.set_status(player, part, ("Checkpoint %d of %d   %s"):format(
				part.next, #match.points, mg.clock(left)), "#ffcc40")
		end)
	end,

	on_exit = function(player, part)
		if mg.match.settings.vehicle ~= "own" and player:get_attach() then
			mcl_util.detach_object(player)
		end
		if part.boat and part.boat:is_valid() then part.boat:remove() end
	end,
})
