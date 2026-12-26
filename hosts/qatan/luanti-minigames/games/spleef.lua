-- Spleef: break the floor under the others. Whoever falls off the bottom is
-- out. After a while the floor crumbles by itself, so it always ends.

local mg = minigames

mg.settings.floor_radius = {label = "Floor radius", unit = "blocks", min = 6, max = 20, step = 2, default = 10}
mg.settings.floors = {label = "Floors", min = 1, max = 4, step = 1, default = 2}

local FLOOR = "minigames:floor"
local GAP = 5 -- nodes from one floor to the next
local COUNTDOWN = 5
local CRUMBLE_AFTER = 60 -- seconds
local CRUMBLE_RATE = 3 -- blocks each step

mg.register("spleef", {
	title = "Spleef",
	icon = "mcl_core:snowblock",
	help = "Break the floor under the others.",
	settings = {"floor_radius", "floors"},

	prepare = function(open, done)
		local r, floors = open.settings.floor_radius, open.settings.floors
		local size = vector.new(2 * r + 1, floors * GAP, 2 * r + 1)
		mg.sky_claim(open.center, size, function(minp, err)
			if not minp then return done(nil, err) end
			open.platform = vector.offset(minp, r, 0, r)
			done(true)
		end)
	end,

	start = function(players)
		local match = mg.match
		local r = match.settings.floor_radius
		match.center = match.open.platform
		match.phase = "ready"
		match.ends = mg.now() + COUNTDOWN
		match.floor = {}
		for layer = 0, match.settings.floors - 1 do
			for x = -r, r do
				for z = -r, r do
					if x * x + z * z <= (r + 0.3) ^ 2 then
						table.insert(match.floor, vector.offset(match.center, x, layer * GAP, z))
					end
				end
			end
		end
		minetest.bulk_set_node(match.floor, {name = FLOOR})
		mg.shuffle(match.floor)
		local top = (match.settings.floors - 1) * GAP + 0.5
		for i, player in ipairs(mg.shuffle(players)) do
			local a = i / #players * 2 * math.pi
			mg.enter(player, "player", vector.offset(match.center,
				math.cos(a) * r * 0.7, top, math.sin(a) * r * 0.7))
			mg.title(player, "Get ready!", "#80d0ff", "Hit the floor to break it")
		end
	end,

	punch = function(_, _, pos, node)
		if mg.match.phase == "play" and node.name == FLOOR then minetest.remove_node(pos) end
	end,

	bounds = function(player, part, pos)
		if pos.y > mg.match.center.y - 1.5 then return end
		if mg.match.phase == "ready" then
			player:set_pos(part.last_pos)
			return
		end
		local name = player:get_player_name()
		mg.tell(name .. " fell!")
		mg.exit(player)
		mg.title(player, "You fell!", "#ff5050")
	end,

	check = function()
		local names = mg.names()
		if #names <= 1 then
			mg.finish(names[1] and names[1] .. " wins Spleef!" or "Everyone fell: it's a draw.", "#80d0ff")
		end
	end,

	step = function(left)
		local match = mg.match
		if match.phase == "ready" then
			if left <= 0 then
				match.phase = "play"
				match.ends = mg.now() + CRUMBLE_AFTER
				mg.each(function(player) mg.title(player, "Go!", "#80d0ff") end)
			end
			mg.each(function(player, part)
				mg.set_status(player, part, "Starting in " .. math.max(0, math.ceil(left)), "#80d0ff")
			end)
			return
		end
		if left <= 0 then
			for _ = 1, CRUMBLE_RATE do
				local pos = table.remove(match.floor)
				if pos then minetest.remove_node(pos) end
			end
		end
		local text = ("Players left: %d   %s"):format(mg.count(),
			left > 0 and "Crumbles in " .. mg.clock(left) or "The floor is crumbling!")
		mg.each(function(player, part) mg.set_status(player, part, text, "#80d0ff") end)
	end,

	cleanup = mg.sky_clear,
})
