-- Treasure Hunt: gems lie around the arena; walk into them to collect them.
-- One in five is gold and counts for three. Most points wins.

local mg = minigames

mg.settings.gems = {label = "Gems", min = 10, max = 60, step = 5, default = 25}

local HEIGHT = 20 -- nodes above and below the middle that gems can be
local GOLD_SCORE = 3

local function gem_props(gem)
	return {
		visual = "sprite",
		textures = {gem.gold and "default_gold_ingot.png" or "mcl_core_emerald.png"},
		visual_size = {x = 0.8, y = 0.8},
		glow = 14,
	}
end

mg.register("treasure", {
	title = "Treasure Hunt",
	icon = "mcl_core:emerald",
	help = "Collect the most gems.",
	settings = {"radius", "gems", "time"},
	defaults = {time = 3},

	prepare = function(open, done)
		local wanted = {}
		-- Some spots will be under water or in the air.
		for i = 1, open.settings.gems * 2 do
			local a = math.random() * 2 * math.pi
			local r = math.sqrt(math.random()) * (open.settings.radius - 4)
			wanted[i] = vector.round(vector.offset(open.center, math.cos(a) * r, 0, math.sin(a) * r))
		end
		mg.find_grounds(wanted, HEIGHT, function(found)
			open.gem_spots = {}
			for _, pos in pairs(found) do
				if #open.gem_spots < open.settings.gems then table.insert(open.gem_spots, pos) end
			end
			if #open.gem_spots < 5 then
				return done(nil, "There isn't enough ground here to put gems on.")
			end
			done(true)
		end)
	end,

	start = function(players)
		mg.match.gems = {}
		for i, pos in ipairs(mg.match.open.gem_spots) do
			mg.match.gems[i] = {pos = pos, gold = i % 5 == 0}
		end
		for _, player in ipairs(players) do
			mg.enter(player, "hunter", mg.match.center).score = 0
			mg.title(player, "Find the gems!", "#60ff60", "Gold counts for three")
		end
	end,

	check = function()
		if mg.count() < 2 then mg.finish("Too few players are left.") end
	end,

	step = function(left)
		local match = mg.match
		mg.each(function(player, part, name)
			local pos = vector.offset(player:get_pos(), 0, 0.5, 0)
			for i = #match.gems, 1, -1 do
				local gem = match.gems[i]
				if vector.distance(pos, gem.pos) < 1.5 then
					if gem.obj then gem.obj:remove() end
					table.remove(match.gems, i)
					part.score = part.score + (gem.gold and GOLD_SCORE or 1)
					minetest.sound_play("awards_got_generic", {to_player = name, gain = 0.3}, true)
				end
			end
		end)
		if left <= 0 or #match.gems == 0 then
			local ranking, best = mg.ranking()
			mg.finish(("%s: %s! %s"):format(#best > 1 and "It's a tie" or "The winner is",
				table.concat(best, " and "), ranking), "#60ff60")
			return
		end
		for _, gem in ipairs(match.gems) do
			if not gem.obj or not gem.obj:is_valid() then
				-- Not where the map isn't loaded: that fails, noisily.
				gem.obj = minetest.compare_block_status(gem.pos, "active")
					and mg.add_prop(gem.pos, gem_props(gem)) or nil
			end
		end
		mg.each(function(player, part)
			mg.set_status(player, part, ("Your points: %d   Gems left: %d   %s"):format(
				part.score, #match.gems, mg.clock(left)), "#60ff60")
		end)
	end,

	cleanup = function()
		for _, gem in ipairs(mg.match and mg.match.gems or {}) do
			if gem.obj then gem.obj:remove() end
		end
	end,
})
