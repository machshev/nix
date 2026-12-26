-- Temporary platforms in the sky, for the games that need blocks.
--
-- They only go where everything is air, so removing one is filling its region
-- with air. The region is written to mod storage before the first block is
-- placed; the engine saves both together, so after a crash the leftovers are
-- cleared at the next start.

local mg = minigames
local storage = minetest.get_mod_storage()

local HEIGHTS = {20, 35, 50, 65, 80, 100, 120, 150}

local region = minetest.deserialize(storage:get_string("sky"))

function mg.sky_contains(pos)
	return region ~= nil and vector.in_area(pos, region.minp, region.maxp)
end

-- Finds a box of air above center and reserves it. Calls done(minp), the
-- box's lowest corner, or done(nil, error).
function mg.sky_claim(center, size, done)
	if region then
		return done(nil, "The last platform is still being cleared. Try again in a moment.")
	end
	local air = minetest.get_content_id("air")
	local function try(i)
		if not HEIGHTS[i] then
			return done(nil, "There isn't enough empty sky here. Move the arena somewhere more open.")
		end
		local minp = vector.offset(center, -math.floor(size.x / 2), HEIGHTS[i], -math.floor(size.z / 2))
		local maxp = vector.offset(minp, size.x - 1, size.y - 1, size.z - 1)
		minetest.emerge_area(minp, maxp, function(_, _, remaining)
			if remaining > 0 then return end
			local vm = minetest.get_voxel_manip()
			local emin, emax = vm:read_from_map(minp, maxp)
			local area, data = VoxelArea(emin, emax), vm:get_data()
			for index in area:iterp(minp, maxp) do
				if data[index] ~= air then return try(i + 1) end
			end
			if region then
				return done(nil, "The last platform is still being cleared. Try again in a moment.")
			end
			region = {minp = minp, maxp = maxp}
			storage:set_string("sky", minetest.serialize(region))
			done(minp)
		end)
	end
	try(1)
end

function mg.sky_clear()
	if not region then return end
	local minp, maxp = vector.copy(region.minp), vector.copy(region.maxp)
	minetest.emerge_area(minp, maxp, function(_, _, remaining)
		if remaining > 0 then return end
		local air = minetest.get_content_id("air")
		local vm = minetest.get_voxel_manip()
		local emin, emax = vm:read_from_map(minp, maxp)
		local area, data = VoxelArea(emin, emax), vm:get_data()
		for index in area:iterp(minp, maxp) do data[index] = air end
		vm:set_data(data)
		vm:write_to_map(true)
		region = nil
		storage:set_string("sky", "")
	end)
end

minetest.after(0, mg.sky_clear)

minetest.register_node("minigames:floor", {
	description = "Game floor",
	tiles = {"default_ice.png^[colorize:#ffffff:150"},
	paramtype = "light",
	sunlight_propagates = true,
	light_source = 8,
	diggable = false,
	drop = "",
	groups = {not_in_creative_inventory = 1, unmovable_by_piston = 1},
	on_blast = function() end,
	_mcl_hardness = -1,
	_mcl_blast_resistance = 3600000,
})
