-- Building Wand: right-click a face of a block to place a layer of that
-- block on top of every matching block it's connected to across that face,
-- up to 64 at once. Extends walls, floors and pillars in one go.
--
--   Right-click            extend the whole connected face
--   Sneak + right-click    extend only the line you're looking along
--
-- Each placed block comes from your inventory (unless in creative), and
-- orientation (stairs, logs, slabs) is copied from the block it extends.
-- Only building blocks, fences, walls, panes and wool: never containers,
-- doors, beds, torches, plants and the like.
--
--   .  .  diamond
--   .  stick  .
--   stick  .  .

local MAX_BLOCKS = 64
local USES = 2048 -- blocks placed before the wand wears out

local function is_buildable(pos)
	local def = minetest.registered_nodes[minetest.get_node(pos).name]
	return def and def.buildable_to
end

-- Building blocks (stone, dirt, planks, glass, bricks, stairs, slabs, ...)
-- plus fences, walls, panes and wool. Every Mineclonia node has an
-- on_construct, so callbacks say nothing; groups do.
local ALLOWED_GROUPS = {"building_block", "fence", "wall", "pane", "wool"}
local DENIED_GROUPS = {"container", "door", "bed", "attached_node",
	"not_in_creative_inventory"}

local function can_copy(name)
	local def = minetest.registered_nodes[name]
	if not def or not minetest.registered_items[name] then return false end
	if def.allow_metadata_inventory_put or def.on_metadata_inventory_put
	or def.allow_metadata_inventory_take then
		return false
	end
	local g = def.groups or {}
	for _, group in ipairs(DENIED_GROUPS) do
		if (g[group] or 0) > 0 then return false end
	end
	for _, group in ipairs(ALLOWED_GROUPS) do
		if (g[group] or 0) > 0 then return true end
	end
	return false
end

-- Positions taken by a player's body.
local function player_cells()
	local cells = {}
	for _, p in ipairs(minetest.get_connected_players()) do
		local pos = vector.round(p:get_pos())
		cells[minetest.hash_node_position(pos)] = true
		cells[minetest.hash_node_position(vector.offset(pos, 0, 1, 0))] = true
	end
	return cells
end

local function count_in_inventory(inv, name)
	local n = 0
	for _, stack in ipairs(inv:get_list("main")) do
		if stack:get_name() == name then n = n + stack:get_count() end
	end
	return n
end

-- Walk the blocks matching `node` across the face, collecting the free
-- cells in front of them. `dirs` are the in-plane steps allowed.
local function find_targets(start, normal, node, dirs, limit, name)
	local blocked = player_cells()
	local seen = {[minetest.hash_node_position(start)] = true}
	local queue, targets = {start}, {}
	local i = 1
	while queue[i] and #targets < limit do
		local p = queue[i]
		i = i + 1
		local front = vector.add(p, normal)
		if is_buildable(front)
		and not blocked[minetest.hash_node_position(front)]
		and not minetest.is_protected(front, name) then
			table.insert(targets, front)
			for _, d in ipairs(dirs) do
				local q = vector.add(p, d)
				local h = minetest.hash_node_position(q)
				if not seen[h] then
					seen[h] = true
					local qn = minetest.get_node(q)
					if qn.name == node.name and qn.param2 == node.param2 then
						table.insert(queue, q)
					end
				end
			end
		end
	end
	return targets
end

local function in_plane_dirs(normal)
	local dirs = {}
	for _, d in ipairs({
		vector.new(1, 0, 0), vector.new(-1, 0, 0),
		vector.new(0, 1, 0), vector.new(0, -1, 0),
		vector.new(0, 0, 1), vector.new(0, 0, -1),
	}) do
		if vector.dot(d, normal) == 0 then table.insert(dirs, d) end
	end
	return dirs
end

-- The in-plane axis closest to where the player is looking.
local function line_dirs(player, normal)
	local look = player:get_look_dir()
	local best, best_dot
	for _, d in ipairs(in_plane_dirs(normal)) do
		local dot = math.abs(vector.dot(look, d))
		if not best_dot or dot > best_dot then best, best_dot = d, dot end
	end
	return {best, vector.multiply(best, -1)}
end

local function use(itemstack, player, pointed_thing)
	if pointed_thing.type ~= "node" then return itemstack end
	local rc = mcl_util.call_on_rightclick(itemstack, player, pointed_thing)
	if rc then return rc end

	local name = player:get_player_name()
	local under, above = pointed_thing.under, pointed_thing.above
	local normal = vector.subtract(above, under)
	local node = minetest.get_node(under)
	if not can_copy(node.name) then
		minetest.chat_send_player(name, "The building wand can't copy this block.")
		return itemstack
	end

	local creative = minetest.is_creative_enabled(name)
	local inv = player:get_inventory()
	local limit = MAX_BLOCKS
	if not creative then
		limit = math.min(limit, count_in_inventory(inv, node.name))
		if limit == 0 then
			local desc = minetest.registered_items[node.name].description or node.name
			minetest.chat_send_player(name, "You have no " .. desc:match("^[^\n]*") .. " to place.")
			return itemstack
		end
	end

	local dirs = player:get_player_control().sneak
		and line_dirs(player, normal) or in_plane_dirs(normal)
	local targets = find_targets(under, normal, node, dirs, limit, name)
	if #targets == 0 then return itemstack end

	for _, pos in ipairs(targets) do
		minetest.set_node(pos, {name = node.name, param2 = node.param2})
		minetest.check_for_falling(pos)
		-- Same wording as the engine, so tools that scan the log for
		-- player building (see dragon_nest_backfill) still see these.
		minetest.log("action", ("%s places node %s at %s"):format(
			name, node.name, minetest.pos_to_string(pos)))
	end

	local sounds = minetest.registered_nodes[node.name].sounds
	if sounds and sounds.place then
		minetest.sound_play(sounds.place, {pos = targets[1], max_hear_distance = 16}, true)
	end

	if not creative then
		inv:remove_item("main", ItemStack(node.name .. " " .. #targets))
		itemstack:add_wear_by_uses(USES / #targets)
		if itemstack:is_empty() then
			minetest.sound_play("default_tool_breaks", {pos = player:get_pos(), max_hear_distance = 8}, true)
		end
	end
	return itemstack
end

minetest.register_tool("building_wand:wand", {
	description = "Building Wand",
	_tt_help = "Right-click a block face to extend it, up to " .. MAX_BLOCKS
		.. " blocks\nSneak to extend one line only",
	_doc_items_longdesc = "Places a layer of a block on every matching block connected to the face you right-click, using blocks from your inventory.",
	inventory_image = "default_stick.png^[colorize:#7a4fd0:120",
	wield_image = "default_stick.png^[colorize:#7a4fd0:120",
	stack_max = 1,
	groups = {tool = 1},
	on_place = use,
	on_secondary_use = function(itemstack) return itemstack end,
})

minetest.register_craft({
	output = "building_wand:wand",
	recipe = {
		{"", "", "mcl_core:diamond"},
		{"", "mcl_core:stick", ""},
		{"mcl_core:stick", "", ""},
	},
})
