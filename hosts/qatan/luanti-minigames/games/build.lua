-- Build Battle: everyone builds to the same theme on their own platform, with
-- lent blocks. Hitting a block removes it. Then all visit each build and score
-- it from 1 to 5, and the best average wins.

local mg = minigames

mg.settings.plot = {label = "Plot size", unit = "blocks", min = 7, max = 19, step = 2, default = 11}

local BUILD_HEIGHT = 12
local RIM = 2 -- width of the floor around the part that can be built on
local PLOT_GAP = 4
local VOTE_TIME = 20 -- seconds for each build
local HIT_GAP = 0.15 -- seconds between blocks when holding the button

local THEMES = {
	"Castle", "Pirate ship", "Dragon", "Birthday cake", "Robot", "Treehouse", "Rocket", "Farm animal",
	"Underwater world", "Snowman", "Lighthouse", "Giant mushroom", "Racing car", "Haunted house",
	"Garden", "Volcano", "Ice cream", "Bridge", "Spaceship", "Windmill", "Dinosaur", "Cosy cottage",
	"Train", "Fish", "Playground", "Throne", "Butterfly", "Desert island", "Musical instrument",
	"Something you can eat", "Monster", "Fountain", "Hot air balloon", "Your dream bedroom",
}

-- Nothing that falls, burns, flows, opens or stores things.
local PALETTE = {
	"mcl_core:stonebrick", "mcl_trees:wood_oak", "mcl_core:brick_block", "mcl_core:glass",
	"mcl_stairs:stair_oak", "mcl_trees:tree_oak", "mcl_trees:leaves_oak", "mcl_nether:glowstone",
	"mcl_core:cobble",
	"mcl_core:stone", "mcl_core:dirt", "mcl_core:sandstone", "mcl_core:snowblock", "mcl_core:ice",
	"mcl_core:goldblock", "mcl_core:ironblock", "mcl_core:diamondblock", "mcl_farming:hay_block",
	"mcl_trees:wood_spruce", "mcl_trees:wood_birch",
	"mcl_wool:white", "mcl_wool:silver", "mcl_wool:grey", "mcl_wool:black", "mcl_wool:brown",
	"mcl_wool:red", "mcl_wool:orange", "mcl_wool:yellow", "mcl_wool:lime", "mcl_wool:green",
	"mcl_wool:cyan", "mcl_wool:light_blue", "mcl_wool:blue", "mcl_wool:purple", "mcl_wool:magenta",
	"mcl_wool:pink",
}

local function vote(stack, player)
	local part = player and player:is_player() and mg.part_of(player)
	local plot = mg.match and mg.match.id == "build" and mg.match.phase == "vote" and mg.match.showing
	if not part or not plot or plot.owner == player:get_player_name() then return end
	plot.votes[player:get_player_name()] = stack:get_count()
	mg.say(player:get_player_name(), ("You gave this build %d out of 5."):format(stack:get_count()))
end

minetest.register_craftitem("minigames:vote", {
	description = "Score for this build",
	inventory_image = "mcl_core_emerald.png",
	stack_max = 5,
	groups = {not_in_creative_inventory = 1},
	on_use = vote,
	on_place = vote,
	on_secondary_use = vote,
})

-- Whether a position is in the part of a plot that can be built on.
local function in_plot(plot, size, pos)
	local x, y, z = pos.x - plot.pos.x, pos.y - plot.pos.y, pos.z - plot.pos.z
	return x >= RIM and x < RIM + size and z >= RIM and z < RIM + size and y >= 1 and y <= BUILD_HEIGHT
end

local function plot_of(name)
	for _, plot in ipairs(mg.match.plots) do
		if plot.owner == name then return plot end
	end
end

local function show_plot(plot)
	local match = mg.match
	match.showing = plot
	match.ends = mg.now() + VOTE_TIME
	mg.each(function(player, _, name)
		player:set_pos(plot.spawn)
		player:set_look_horizontal(0)
		local inv = player:get_inventory()
		inv:set_list("main", {})
		if name == plot.owner then
			mg.title(player, "Your build", "#ffcc40", "The others are scoring it")
		else
			for i = 1, 5 do
				inv:set_stack("main", i, mg.kit("minigames:vote " .. i))
			end
			mg.title(player, "By " .. plot.owner, "#ffcc40", "Click 1 to 5 emeralds")
		end
	end)
end

-- Shows the next build whose builder is still here, or announces the winner.
local function next_plot()
	local match = mg.match
	while match.plots[match.shown + 1] do
		match.shown = match.shown + 1
		local plot = match.plots[match.shown]
		if match.players[plot.owner] then return show_plot(plot) end
	end
	for _, plot in ipairs(match.plots) do
		local part = match.players[plot.owner]
		if part then
			local sum, n = 0, 0
			for _, score in pairs(plot.votes) do sum, n = sum + score, n + 1 end
			part.score = n > 0 and math.floor(sum / n * 10 + 0.5) / 10 or 0
		end
	end
	local ranking, best = mg.ranking()
	mg.finish(("Best %s: %s! %s"):format(match.theme:lower(), table.concat(best, " and "), ranking), "#ffcc40")
end

mg.register("build", {
	title = "Build Battle",
	icon = "mcl_core:brick_block",
	help = "Build to a theme, then vote.",
	settings = {"plot", "time"},

	prepare = function(open, done)
		local pitch = open.settings.plot + 2 * RIM + PLOT_GAP
		-- Room for everyone who might still join while the map loads.
		local n = #open.names + 1
		open.columns = math.ceil(math.sqrt(n))
		local rows = math.ceil(n / open.columns)
		open.max_plots = open.columns * rows
		local size = vector.new(open.columns * pitch - PLOT_GAP, BUILD_HEIGHT + 3, rows * pitch - PLOT_GAP)
		mg.sky_claim(open.center, size, function(minp, err)
			if not minp then return done(nil, err) end
			open.platform = minp
			done(true)
		end)
	end,

	start = function(players)
		local match = mg.match
		local size = match.settings.plot
		local width = size + 2 * RIM
		match.phase = "build"
		match.theme = THEMES[math.random(#THEMES)]
		match.plots = {}
		match.shown = 0
		mg.shuffle(players)
		for i, player in ipairs(players) do
			if i > match.open.max_plots then break end
			local name = player:get_player_name()
			local pos = vector.offset(match.open.platform,
				(i - 1) % match.open.columns * (width + PLOT_GAP), 0,
				math.floor((i - 1) / match.open.columns) * (width + PLOT_GAP))
			local plot = {
				owner = name,
				pos = pos,
				spawn = vector.offset(pos, math.floor(width / 2), 0.5, 0),
				votes = {},
			}
			match.plots[i] = plot
			local floor = {}
			for x = 0, width - 1 do
				for z = 0, width - 1 do table.insert(floor, vector.offset(pos, x, 0, z)) end
			end
			minetest.bulk_set_node(floor, {name = "minigames:floor"})

			mg.enter(player, "builder", plot.spawn)
			player:set_look_horizontal(0)
			local inv = player:get_inventory()
			local slot = 1
			for _, item in ipairs(PALETTE) do
				if minetest.registered_nodes[item] then
					inv:set_stack("main", slot, mg.kit(item))
					slot = slot + 1
				end
			end
			mg.title(player, "Build!", "#ffcc40", match.theme)
			mg.say(name, "Build this: " .. match.theme .. ". Your blocks don't run out. Hit a block to remove it.")
		end
	end,

	can_build = function(pos, name)
		if mg.match.phase ~= "build" then return false end
		local plot = plot_of(name)
		return plot and in_plot(plot, mg.match.settings.plot, pos)
	end,

	punch = function(player, part, pos)
		if mg.match.def.can_build(pos, player:get_player_name())
			and mg.now() - (part.last_hit or 0) >= HIT_GAP then
			part.last_hit = mg.now()
			minetest.remove_node(pos)
		end
	end,

	bounds = function(player, _, pos)
		local match = mg.match
		local plot = match.phase == "vote" and match.showing or plot_of(player:get_player_name())
		local width = match.settings.plot + 2 * RIM
		if pos.x < plot.pos.x - 1 or pos.x > plot.pos.x + width
			or pos.z < plot.pos.z - 1 or pos.z > plot.pos.z + width
			or pos.y < plot.pos.y - 1 or pos.y > plot.pos.y + BUILD_HEIGHT + 4 then
			player:set_pos(plot.spawn)
		end
	end,

	check = function()
		if mg.count() < 2 then mg.finish("Too few players are left.") end
	end,

	step = function(left)
		local match = mg.match
		if match.phase == "build" then
			if left <= 0 then
				match.phase = "vote"
				mg.tell("Time's up! Let's look at the builds.")
				next_plot()
				return
			end
			mg.each(function(player, part)
				mg.set_status(player, part, ("Build: %s   %s"):format(match.theme, mg.clock(left)), "#ffcc40")
			end)
			return
		end
		local voted = 0
		for _ in pairs(match.showing.votes) do voted = voted + 1 end
		local voters = mg.count() - (match.players[match.showing.owner] and 1 or 0)
		if left <= 0 or voted >= voters then
			next_plot()
			return
		end
		mg.each(function(player, part)
			mg.set_status(player, part, ("%s by %s   %s\nScores in: %d of %d"):format(
				match.theme, match.showing.owner, mg.clock(left), voted, voters), "#ffcc40")
		end)
	end,

	cleanup = mg.sky_clear,
})
