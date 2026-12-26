-- Finding places to stand.

local mg = minigames

function mg.is_ground(pos)
	local name = minetest.get_node(pos).name
	local def = minetest.registered_nodes[name]
	if not def or not def.walkable or minetest.get_item_group(name, "leaves") > 0 then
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

-- A spot to stand near pos, preferring its height. The area must be loaded.
local function find_ground(pos, height)
	for dy = 0, height do
		for _, y in ipairs(dy == 0 and {0} or {dy, -dy}) do
			for _, d in ipairs({{0, 0}, {3, 0}, {-3, 0}, {0, 3}, {0, -3}}) do
				local p = vector.offset(pos, d[1], y - 1, d[2])
				if mg.is_ground(p) then return vector.offset(p, 0, 1, 0) end
			end
		end
	end
end

-- Finds ground near each position in a table, loading the map there first.
-- Calls done with a table that has the same keys, less those without ground.
function mg.find_grounds(wanted, height, done)
	local waiting = 0
	for _ in pairs(wanted) do waiting = waiting + 1 end
	if waiting == 0 then return done({}) end
	local function loaded(_, _, remaining)
		if remaining > 0 then return end
		waiting = waiting - 1
		if waiting > 0 then return end
		local spots = {}
		for key, pos in pairs(wanted) do spots[key] = find_ground(pos, height) end
		done(spots)
	end
	for _, pos in pairs(wanted) do
		minetest.emerge_area(vector.offset(pos, -4, -height - 2, -4), vector.offset(pos, 4, height + 2, 4), loaded)
	end
end

-- Somewhere to stand next to a spot rather than on it.
function mg.beside(base)
	for _, d in ipairs({{2, 0}, {-2, 0}, {0, 2}, {0, -2}}) do
		for _, y in ipairs({0, 1, -1}) do
			local pos = vector.offset(base, d[1], y, d[2])
			if mg.is_ground(vector.offset(pos, 0, -1, 0)) then return pos end
		end
	end
	return base
end
