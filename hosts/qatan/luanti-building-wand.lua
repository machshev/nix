-- Building Wand, set up from a "Building" tab in the survival inventory.
-- Pick what to build, the block to build it from and its size in the tab,
-- then right-click the ground with the wand: the structure is built
-- starting where you click and going away from you, centred across your
-- view.
--
--   Pavement      a flat W x L floor on the ground
--   Wall          L long, H high, across your view
--   Rampart       a 2-thick wall with battlements on its far side
--   Staircase     W wide, rising H forwards; uses stairs of the block if
--                 you have enough, full blocks otherwise
--   Tower         hollow W x W, H high, with a doorway, arrow slits and
--                 battlements
--   Room          W x L walls H high with a roof, a doorway and windows:
--                 glass panes if you have them, else glass blocks, else
--                 holes
--   Window glass  right-click a block at the edge of a hole in a wall to
--                 fill the hole with glass panes (or glass blocks)
--   Extend        right-click a block face to add a layer on every
--                 matching block joined to it across the face, Layers
--                 deep; sneak to extend one line only
--
-- Blocks come from your inventory (unless in creative), only into empty
-- space (air, water, grass, ...), never into protected areas or players.
-- Left-click with the wand (or "Undo last build" in the tab) takes back
-- your last build: what was there before comes back and the blocks return
-- to your inventory. The last 10 builds can be undone, across restarts.
-- Only building blocks, fences, walls, panes and wool are used.
--
--   .  .  diamond
--   .  stick  .
--   stick  .  .

local F = minetest.formspec_escape

local USES = 2048        -- blocks placed before the wand wears out
local MAX_BLOCKS = 1024  -- per build
local EXTEND_MAX = 64   -- face blocks per click (times Layers)
local GLAZE_MAX = 32     -- largest hole Window glass fills

------------------------------------------------------------------ blocks --

local ALLOWED_GROUPS = {"building_block", "fence", "wall", "pane", "wool"}
local DENIED_GROUPS = {"container", "door", "bed", "attached_node",
	"not_in_creative_inventory"}

-- Every Mineclonia node has an on_construct, so callbacks say nothing;
-- groups do.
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

local function is_pane_item(name)
	return name:match("^mcl_panes:pane_.+_flat$") ~= nil
end

local function is_glass_item(name)
	return minetest.get_item_group(name, "glass") > 0
		and minetest.get_item_group(name, "pane") == 0
end

-- Stairs have no link back to their block, so read it off their recipe.
local stair_of = {}
minetest.register_on_mods_loaded(function()
	for name, def in pairs(minetest.registered_nodes) do
		if (def.groups.stair or 0) > 0 and name:match("^mcl_stairs:stair_") then
			for _, r in ipairs(minetest.get_all_craft_recipes(name) or {}) do
				if r.method == "normal" then
					local counts = {}
					for _, item in pairs(r.items) do
						if item ~= "" then counts[item] = (counts[item] or 0) + 1 end
					end
					for item, n in pairs(counts) do
						if n >= 6 and not stair_of[item] then stair_of[item] = name end
					end
				end
			end
		end
	end
end)

local function stair_for(material)
	if minetest.get_item_group(material, "stair") > 0 then return material end
	return stair_of[material]
end

local function item_desc(name)
	local def = minetest.registered_items[name]
	local desc = (def and def.description) or name
	return minetest.get_translated_string("en", desc):match("^[^\n]*")
end

--------------------------------------------------------------- inventory --

local function inv_counts(player)
	local counts = {}
	for _, stack in ipairs(player:get_inventory():get_list("main")) do
		if not stack:is_empty() then
			counts[stack:get_name()] = (counts[stack:get_name()] or 0) + stack:get_count()
		end
	end
	return counts
end

local function materials_of(player)
	local list = {}
	for name in pairs(inv_counts(player)) do
		if can_copy(name) and not is_pane_item(name) then table.insert(list, name) end
	end
	table.sort(list)
	return list
end

------------------------------------------------------------------- modes --

local MODES = {
	{key = "pavement", label = "Pavement", sizes = {"w", "l"},
		help = "A flat floor on the ground, W wide and L long."},
	{key = "wall", label = "Wall", sizes = {"l", "h"},
		help = "A wall L long and H high, across your view."},
	{key = "rampart", label = "Rampart", sizes = {"l", "h"},
		help = "A 2-thick wall with battlements on its far side."},
	{key = "staircase", label = "Staircase", sizes = {"w", "h"},
		help = "Stairs W wide climbing H blocks away from you."},
	{key = "tower", label = "Tower", sizes = {"w", "h"},
		help = "A hollow W x W tower, H high, with a doorway and battlements."},
	{key = "room", label = "Room", sizes = {"w", "l", "h"},
		help = "Walls H high with a roof, a doorway and windows."},
	{key = "glaze", label = "Window glass", sizes = {},
		help = "Right-click the edge of a hole in a wall to glaze it."},
	{key = "extend", label = "Extend", sizes = {"d"},
		help = "Right-click a block face to add layers to it. Sneak: one line."},
}
local MODE = {}
for _, m in ipairs(MODES) do MODE[m.key] = m end

local SIZE = {
	w = {label = "Width", min = 1, max = 32, default = 5},
	l = {label = "Length", min = 1, max = 32, default = 9},
	h = {label = "Height", min = 1, max = 32, default = 4},
	d = {label = "Layers", min = 1, max = 16, default = 1},
}
local MIN = {tower = {w = 3, h = 3}, room = {w = 3, l = 3, h = 3}, rampart = {h = 2}}

local function get_conf(player)
	local meta = player:get_meta()
	local mode = meta:get_string("building_wand:mode")
	local conf = {
		mode = MODE[mode] and mode or "wall",
		material = meta:get_string("building_wand:material"),
	}
	for k, s in pairs(SIZE) do
		local v = meta:get_int("building_wand:" .. k)
		conf[k] = v > 0 and v or s.default
	end
	for k, v in pairs(MIN[conf.mode] or {}) do
		conf[k] = math.max(conf[k], v)
	end
	if conf.material == "" then
		conf.material = materials_of(player)[1] or ""
	end
	return conf
end

local function set_conf(player, key, value)
	local meta = player:get_meta()
	if type(value) == "number" then
		meta:set_int("building_wand:" .. key, value)
	else
		meta:set_string("building_wand:" .. key, value)
	end
end

------------------------------------------------------------------- plans --

-- A plan is a list of {f, r, u, kind}: f forwards from where you click,
-- r to your right, u up. Kinds: block, stair, window.

local function across(n)
	local lo = -math.floor((n - 1) / 2)
	return lo, lo + n - 1
end

local function add(plan, f, r, u, kind)
	table.insert(plan, {f = f, r = r, u = u, kind = kind or "block"})
end

local plans = {}

function plans.pavement(c)
	local p = {}
	local lo, hi = across(c.w)
	for f = 0, c.l - 1 do for r = lo, hi do add(p, f, r, 0) end end
	return p
end

function plans.wall(c)
	local p = {}
	local lo, hi = across(c.l)
	for u = 0, c.h - 1 do for r = lo, hi do add(p, 0, r, u) end end
	return p
end

function plans.rampart(c)
	local p = {}
	local lo, hi = across(c.l)
	for u = 0, c.h - 1 do for r = lo, hi do
		add(p, 0, r, u)
		add(p, 1, r, u)
	end end
	for r = lo, hi do
		if (r - lo) % 2 == 0 then add(p, 1, r, c.h) end
	end
	return p
end

function plans.staircase(c)
	local p = {}
	local lo, hi = across(c.w)
	for i = 0, c.h - 1 do for r = lo, hi do add(p, i, r, i, "stair") end end
	return p
end

-- The ring of a W x D footprint as {f, r, k}, k counting round the ring.
local function ring(lo, hi, depth)
	local cells, k = {}, 0
	local function push(f, r) table.insert(cells, {f = f, r = r, k = k}); k = k + 1 end
	for r = lo, hi do push(0, r) end
	for f = 1, depth - 1 do push(f, hi) end
	for r = hi - 1, lo, -1 do push(depth - 1, r) end
	for f = depth - 2, 1, -1 do push(f, lo) end
	return cells
end

local function is_door(cell, u)
	return cell.f == 0 and cell.r == 0 and u <= 1
end

function plans.tower(c)
	local p = {}
	local lo, hi = across(c.w)
	local mid = math.floor((c.w - 1) / 2)
	for _, cell in ipairs(ring(lo, hi, c.w)) do
		local side_mid = (cell.f == c.w - 1 and cell.r == 0)
			or ((cell.r == lo or cell.r == hi) and cell.f == mid)
		for u = 0, c.h - 1 do
			local slit = side_mid and u % 4 == 3 and u < c.h - 1
			if not is_door(cell, u) and not slit then add(p, cell.f, cell.r, u) end
		end
		if cell.k % 2 == 0 then add(p, cell.f, cell.r, c.h) end
	end
	return p
end

function plans.room(c)
	local p = {}
	local lo, hi = across(c.w)
	for _, cell in ipairs(ring(lo, hi, c.l)) do
		-- Position along its own wall, to keep windows off the corners.
		local along, len
		if cell.f == 0 or cell.f == c.l - 1 then
			along, len = cell.r - lo, c.w
		else
			along, len = cell.f, c.l
		end
		local window_col = along >= 2 and along <= len - 3 and along % 2 == 0
			and not (cell.f == 0 and math.abs(cell.r) <= 1)
		for u = 0, c.h - 1 do
			if not is_door(cell, u) then
				local window = window_col and u >= 1 and u <= math.min(2, c.h - 2)
				add(p, cell.f, cell.r, u, window and "window" or "block")
			end
		end
	end
	for f = 0, c.l - 1 do for r = lo, hi do add(p, f, r, c.h) end end
	return p
end

local function plan_counts(plan)
	local n = {block = 0, stair = 0, window = 0}
	for _, cell in ipairs(plan) do n[cell.kind] = n[cell.kind] + 1 end
	return n
end

------------------------------------------------------------------- world --

local function is_free(pos)
	local def = minetest.registered_nodes[minetest.get_node(pos).name]
	return def and def.buildable_to
end

local function player_cells()
	local cells = {}
	for _, p in ipairs(minetest.get_connected_players()) do
		local pos = vector.round(p:get_pos())
		cells[minetest.hash_node_position(pos)] = true
		cells[minetest.hash_node_position(vector.offset(pos, 0, 1, 0))] = true
	end
	return cells
end

local function can_place(pos, name, blocked)
	return is_free(pos) and not blocked[minetest.hash_node_position(pos)]
		and not minetest.is_protected(pos, name)
end

-- Forward is the horizontal axis you're looking along.
local function axes(player)
	local look = player:get_look_dir()
	local fwd
	if math.abs(look.x) > math.abs(look.z) then
		fwd = vector.new(look.x > 0 and 1 or -1, 0, 0)
	else
		fwd = vector.new(0, 0, look.z > 0 and 1 or -1)
	end
	return fwd, vector.new(fwd.z, 0, -fwd.x)
end

-- Undo history: each player's last UNDO_DEPTH builds, newest last, kept in
-- mod storage so a restart doesn't lose them. A build is
--   {paid = bool, cells = {{h = hash, n = name, o = old name, o2 = old param2}}}
local UNDO_DEPTH = 10
local storage = minetest.get_mod_storage()

local function get_history(name)
	return minetest.deserialize(storage:get_string("undo:" .. name)) or {}
end

local function set_history(name, history)
	storage:set_string("undo:" .. name, #history > 0 and minetest.serialize(history) or "")
end

local function has_history(name)
	return storage:get_string("undo:" .. name) ~= ""
end

-- Panes swap between their flat and joined-up nodes as neighbours change.
local function same_block(a, b)
	return a == b or (a:gsub("_flat", "") == b:gsub("_flat", ""))
end

-- Place {pos, name, param2} cells, take the blocks from the inventory,
-- wear the wand and remember the build for undo.
local function place(player, itemstack, cells)
	local name = player:get_player_name()
	local creative = minetest.is_creative_enabled(name)
	local needed = {}
	for _, c in ipairs(cells) do needed[c.name] = (needed[c.name] or 0) + 1 end

	local build = {paid = not creative, cells = {}}
	for _, c in ipairs(cells) do
		local old = minetest.get_node(c.pos)
		minetest.set_node(c.pos, {name = c.name, param2 = c.param2 or 0})
		table.insert(build.cells, {h = minetest.hash_node_position(c.pos),
			n = c.name, o = old.name, o2 = old.param2})
		-- Same wording as the engine, so tools that scan the log for
		-- player building (see dragon_nest_backfill) still see these.
		minetest.log("action", ("%s places node %s at %s"):format(
			name, c.name, minetest.pos_to_string(c.pos)))
	end
	for _, c in ipairs(cells) do
		minetest.check_for_falling(c.pos)
		if is_pane_item(c.name) and mcl_panes then mcl_panes.update_pane(c.pos) end
	end
	local history = get_history(name)
	table.insert(history, build)
	while #history > UNDO_DEPTH do table.remove(history, 1) end
	set_history(name, history)

	local sounds = minetest.registered_nodes[cells[1].name].sounds
	if sounds and sounds.place then
		minetest.sound_play(sounds.place, {pos = cells[1].pos, max_hear_distance = 16}, true)
	end

	if not creative then
		local inv = player:get_inventory()
		for item, n in pairs(needed) do
			inv:remove_item("main", ItemStack(item .. " " .. n))
		end
		itemstack:add_wear_by_uses(USES / #cells)
		if itemstack:is_empty() then
			minetest.sound_play("default_tool_breaks",
				{pos = player:get_pos(), max_hear_distance = 8}, true)
		end
	end
	return itemstack
end

-- Take back the newest build: every block of it that's still there goes
-- back to what was there before (air, water, grass, ...), and the blocks
-- go back to the inventory if they were paid for.
local function undo_last(player)
	local name = player:get_player_name()
	local history = get_history(name)
	local build = table.remove(history)
	if not build then return "Nothing to undo." end
	local returned, total, skipped = {}, 0, 0
	for _, c in ipairs(build.cells) do
		local pos = minetest.get_position_from_hash(c.h)
		local now = minetest.get_node(pos)
		if now.name == "ignore" then
			minetest.load_area(pos)
			now = minetest.get_node(pos)
		end
		if same_block(now.name, c.n) and not minetest.is_protected(pos, name) then
			minetest.set_node(pos, {name = c.o or "air", param2 = c.o2 or 0})
			returned[c.n] = (returned[c.n] or 0) + 1
			total = total + 1
			minetest.log("action", ("%s digs %s at %s (building wand undo)"):format(
				name, now.name, minetest.pos_to_string(pos)))
		else
			skipped = skipped + 1
		end
	end
	for _, c in ipairs(build.cells) do
		local pos = minetest.get_position_from_hash(c.h)
		if mcl_panes then
			for _, d in ipairs({vector.new(1, 0, 0), vector.new(-1, 0, 0),
					vector.new(0, 0, 1), vector.new(0, 0, -1)}) do
				mcl_panes.update_pane(vector.add(pos, d))
			end
		end
		minetest.check_for_falling(pos)
	end
	set_history(name, history)
	if build.paid then
		local inv = player:get_inventory()
		for item, n in pairs(returned) do
			local left = inv:add_item("main", ItemStack(item .. " " .. n))
			if not left:is_empty() then minetest.add_item(player:get_pos(), left) end
		end
	end
	local msg = ("Undone: took back %d blocks."):format(total)
	if skipped > 0 then
		msg = msg .. (" %d had already been changed and were left alone."):format(skipped)
	end
	if #history > 0 then
		msg = msg .. (" %d more to undo."):format(#history)
	end
	return msg
end

----------------------------------------------------------------- actions --

local function build_structure(itemstack, player, pointed_thing, conf)
	local name = player:get_player_name()
	local creative = minetest.is_creative_enabled(name)
	local material = conf.material
	if not can_copy(material) then
		return itemstack, "Choose a block to build with in the Building tab."
	end
	local have = creative and setmetatable({}, {__index = function() return math.huge end})
		or inv_counts(player)

	local plan = plans[conf.mode](conf)
	if #plan > MAX_BLOCKS then
		return itemstack, ("That's too big: %d blocks, the most is %d."):format(#plan, MAX_BLOCKS)
	end

	local fwd, right = axes(player)
	local anchor = pointed_thing.above
	local blocked = player_cells()
	local cells = {}
	for _, cell in ipairs(plan) do
		local pos = vector.add(anchor, vector.add(vector.multiply(fwd, cell.f),
			vector.add(vector.multiply(right, cell.r), vector.new(0, cell.u, 0))))
		if can_place(pos, name, blocked) then
			table.insert(cells, {pos = pos, kind = cell.kind})
		end
	end
	if #cells == 0 then return itemstack, "There's no room to build there." end

	-- Stairs if there are enough of them, otherwise full blocks.
	local n = plan_counts(cells)
	local stair = stair_for(material)
	local use_stairs = stair and (have[stair] or 0) >= n.stair
	local stair_p2 = minetest.dir_to_facedir(fwd)

	-- Windows: panes while they last, then glass blocks, then holes.
	local panes, glass = {}, {}
	for item, count in pairs(creative and {["mcl_panes:pane_natural_flat"] = math.huge}
			or have) do
		if is_pane_item(item) then table.insert(panes, {item, count})
		elseif is_glass_item(item) and item ~= material then table.insert(glass, {item, count}) end
	end
	local function next_window()
		for _, list in ipairs({panes, glass}) do
			for _, e in ipairs(list) do
				if e[2] > 0 then e[2] = e[2] - 1; return e[1] end
			end
		end
	end

	local out, need_material = {}, 0
	for _, c in ipairs(cells) do
		if c.kind == "stair" and use_stairs then
			table.insert(out, {pos = c.pos, name = stair, param2 = stair_p2})
		elseif c.kind == "window" then
			local item = next_window()
			if item then table.insert(out, {pos = c.pos, name = item}) end
		else
			need_material = need_material + 1
			table.insert(out, {pos = c.pos, name = material})
		end
	end
	if (have[material] or 0) < need_material then
		return itemstack, ("That needs %d %s; you have %d."):format(
			need_material, item_desc(material), have[material] or 0)
	end
	return place(player, itemstack, out), nil
end

local function in_plane_dirs(normal)
	local dirs = {}
	for _, d in ipairs({vector.new(1, 0, 0), vector.new(-1, 0, 0), vector.new(0, 1, 0),
			vector.new(0, -1, 0), vector.new(0, 0, 1), vector.new(0, 0, -1)}) do
		if vector.dot(d, normal) == 0 then table.insert(dirs, d) end
	end
	return dirs
end

local function extend(itemstack, player, pointed_thing)
	local name = player:get_player_name()
	local under = pointed_thing.under
	local normal = vector.subtract(pointed_thing.above, under)
	local node = minetest.get_node(under)
	if not can_copy(node.name) then
		return itemstack, "The building wand can't copy this block."
	end
	local layers = get_conf(player).d
	local limit = math.min(EXTEND_MAX * layers, MAX_BLOCKS)
	if not minetest.is_creative_enabled(name) then
		limit = math.min(limit, inv_counts(player)[node.name] or 0)
		if limit == 0 then
			return itemstack, "You have no " .. item_desc(node.name) .. " to place."
		end
	end
	local dirs = in_plane_dirs(normal)
	if player:get_player_control().sneak then
		local look, best, best_dot = player:get_look_dir(), nil, nil
		for _, d in ipairs(dirs) do
			local dot = math.abs(vector.dot(look, d))
			if not best_dot or dot > best_dot then best, best_dot = d, dot end
		end
		dirs = {best, vector.multiply(best, -1)}
	end
	local blocked = player_cells()
	local seen = {[minetest.hash_node_position(under)] = true}
	-- The face: up to EXTEND_MAX matching blocks with room in front.
	local queue, fronts, i = {under}, {}, 1
	while queue[i] and #fronts < EXTEND_MAX do
		local p = queue[i]
		i = i + 1
		local front = vector.add(p, normal)
		if can_place(front, name, blocked) then
			table.insert(fronts, front)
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
	-- Then outwards a layer at a time, so running short of blocks leaves
	-- whole inner layers. A column stops at the first thing in its way.
	local cells, open = {}, {}
	for j = 1, #fronts do open[j] = true end
	for k = 0, layers - 1 do
		for j, front in ipairs(fronts) do
			if open[j] and #cells < limit then
				local pos = vector.add(front, vector.multiply(normal, k))
				if k == 0 or can_place(pos, name, blocked) then
					table.insert(cells, {pos = pos, name = node.name, param2 = node.param2})
				else
					open[j] = false
				end
			end
		end
	end
	if #cells == 0 then return itemstack, nil end
	return place(player, itemstack, cells), nil
end

-- Fill the hole next to the clicked block, in the plane of the wall you're
-- facing, with panes or glass.
local function glaze(itemstack, player, pointed_thing)
	local name = player:get_player_name()
	local start = pointed_thing.above
	local fwd = axes(player)
	local blocked = player_cells()
	if not can_place(start, name, blocked) then
		return itemstack, "Right-click the edge of the hole, from inside it."
	end
	local dirs = in_plane_dirs(fwd)
	local seen = {[minetest.hash_node_position(start)] = true}
	local queue, i = {start}, 1
	while queue[i] do
		local p = queue[i]
		i = i + 1
		if #queue > GLAZE_MAX then
			return itemstack, ("That hole is open or bigger than %d blocks."):format(GLAZE_MAX)
		end
		for _, d in ipairs(dirs) do
			local q = vector.add(p, d)
			local h = minetest.hash_node_position(q)
			if not seen[h] then
				seen[h] = true
				if can_place(q, name, blocked) then table.insert(queue, q) end
			end
		end
	end
	local creative = minetest.is_creative_enabled(name)
	local have = inv_counts(player)
	local item
	for it, count in pairs(have) do
		if is_pane_item(it) and count >= #queue then item = it end
	end
	if not item then
		for it, count in pairs(have) do
			if is_glass_item(it) and count >= #queue then item = it end
		end
	end
	if creative then item = item or "mcl_panes:pane_natural_flat" end
	if not item then
		return itemstack, ("That needs %d glass panes or glass blocks."):format(#queue)
	end
	local cells = {}
	for _, pos in ipairs(queue) do table.insert(cells, {pos = pos, name = item}) end
	return place(player, itemstack, cells), nil
end

local function use(itemstack, player, pointed_thing)
	if pointed_thing.type ~= "node" or not player or not player:is_player() then
		return itemstack
	end
	local rc = mcl_util.call_on_rightclick(itemstack, player, pointed_thing)
	if rc then return rc end
	local conf = get_conf(player)
	local result, err
	if conf.mode == "extend" then
		result, err = extend(itemstack, player, pointed_thing)
	elseif conf.mode == "glaze" then
		result, err = glaze(itemstack, player, pointed_thing)
	else
		result, err = build_structure(itemstack, player, pointed_thing, conf)
	end
	if err then minetest.chat_send_player(player:get_player_name(), err) end
	return result
end

minetest.register_tool("building_wand:wand", {
	description = "Building Wand",
	_tt_help = "Set it up in the Building tab of your inventory,\nthen right-click the ground.\nLeft-click to undo your last build.",
	_doc_items_longdesc = "Builds pavements, walls, ramparts, staircases, towers and rooms from blocks in your inventory. Choose what to build in the Building tab of your inventory.",
	inventory_image = "building_wand_wand.png",
	wield_image = "building_wand_wand.png",
	stack_max = 1,
	groups = {tool = 1},
	on_place = use,
	on_secondary_use = function(itemstack) return itemstack end,
	-- Left-click: undo. The wand never digs.
	on_use = function(itemstack, player)
		if player and player:is_player() then
			minetest.chat_send_player(player:get_player_name(), undo_last(player))
			mcl_inventory.update_inventory(player)
		end
		return itemstack
	end,
})

minetest.register_craft({
	output = "building_wand:wand",
	recipe = {
		{"", "", "mcl_core:diamond"},
		{"", "mcl_core:stick", ""},
		{"mcl_core:stick", "", ""},
	},
})

--------------------------------------------------------------------- tab --

local function summary(player, conf)
	local creative = minetest.is_creative_enabled(player:get_player_name())
	local have = inv_counts(player)
	local plan = plans[conf.mode](conf)
	if #plan > MAX_BLOCKS then
		return ("Too big: %d blocks, the most is %d."):format(#plan, MAX_BLOCKS)
	end
	local n = plan_counts(plan)
	local mat = can_copy(conf.material) and conf.material
	if not mat then return "Choose a block to build with." end
	local blocks = n.block
	local parts = {}
	if n.stair > 0 then
		local stair = stair_for(mat)
		if stair and (creative or (have[stair] or 0) >= n.stair) then
			table.insert(parts, ("%d %s"):format(n.stair, item_desc(stair)))
		else
			blocks = blocks + n.stair
		end
	end
	table.insert(parts, 1, ("%d %s"):format(blocks, item_desc(mat)))
	if n.window > 0 then
		table.insert(parts, ("%d glass panes or glass for windows (holes if none)"):format(n.window))
	end
	local text = "Needs up to " .. table.concat(parts, ", ")
	if not creative then
		text = text .. (" - you have %d."):format(have[mat] or 0)
	end
	return text
end

local function build_tab(player)
	local conf = get_conf(player)
	local mode = MODE[conf.mode]
	local form = {"label[0.4,0.45;" .. F("Building Wand") .. "]"}
	if not player:get_inventory():contains_item("main", "building_wand:wand") then
		table.insert(form, "label[3.0,0.45;" .. F("(craft one: a diamond and two sticks, diagonally)") .. "]")
	end
	for i, m in ipairs(MODES) do
		local x = 0.4 + ((i - 1) % 4) * 2.75
		local y = 0.85 + math.floor((i - 1) / 4) * 0.8
		if m.key == conf.mode then
			table.insert(form, ("style[mode_%s;bgcolor=#3a9a3a]"):format(m.key))
		end
		table.insert(form, ("button[%s,%s;2.6,0.7;mode_%s;%s]"):format(x, y, m.key, F(m.label)))
	end
	table.insert(form, "label[0.4,2.65;" .. F(mode.help) .. "]")

	local function size_fields(y)
		local x = 0.4
		for _, k in ipairs(mode.sizes) do
			table.insert(form, ("field[%s,%s;2.0,0.7;%s;%s;%d]"):format(x, y, k, F(SIZE[k].label), conf[k]))
			table.insert(form, ("field_close_on_enter[%s;false]"):format(k))
			x = x + 2.3
		end
		table.insert(form, ("button[%s,%s;1.6,0.7;set_size;%s]"):format(x, y, F("Set")))
	end

	if conf.mode == "glaze" then
		table.insert(form, "label[0.4,3.2;" .. F("Uses glass panes if you have enough, otherwise glass blocks.") .. "]")
	elseif conf.mode == "extend" then
		table.insert(form, "label[0.4,3.2;" .. F("Uses the block you click. Layers: how many blocks out from the face.") .. "]")
		size_fields(3.85)
		table.insert(form, "label[0.4,5.0;" .. F(("Up to %d blocks per click."):format(EXTEND_MAX * conf.d)) .. "]")
	else
		table.insert(form, "label[0.4,3.2;" .. F("Build with (blocks in your inventory):") .. "]")
		local mats = materials_of(player)
		if #mats == 0 then
			table.insert(form, "label[0.4,3.9;" .. F("You have no building blocks.") .. "]")
		end
		for i, item in ipairs(mats) do
			if i > 20 then break end
			local x = 0.4 + ((i - 1) % 10) * 1.1
			local y = 3.45 + math.floor((i - 1) / 10) * 1.1
			if item == conf.material then
				table.insert(form, ("box[%s,%s;1.1,1.1;#3a9a3aff]"):format(x - 0.05, y - 0.05))
			end
			table.insert(form, ("item_image_button[%s,%s;1,1;%s;mat_%d;]"):format(x, y, item, i))
		end
		size_fields(6.15)
		table.insert(form, "label[0.4,7.3;" .. F(summary(player, conf)) .. "]")
		table.insert(form, "label[0.4,7.8;" .. F("Right-click the ground with the wand: it's built from there, away from you.") .. "]")
	end
	if has_history(player:get_player_name()) then
		table.insert(form, "button[0.4,8.7;3.5,0.7;undo;" .. F("Undo last build") .. "]")
		table.insert(form, "label[4.2,9.05;" .. F("(or left-click with the wand)") .. "]")
	end
	return table.concat(form)
end

local function handle_tab(player, fields)
	local conf = get_conf(player)
	local changed = false
	for _, k in ipairs((MODE[conf.mode] or {}).sizes or {}) do
		local v = tonumber(fields[k])
		if v then
			local s = SIZE[k]
			local min = (MIN[conf.mode] or {})[k] or s.min
			v = math.max(min, math.min(s.max, math.floor(v)))
			if v ~= conf[k] then set_conf(player, k, v); changed = true end
		end
	end
	for field in pairs(fields) do
		local m = field:match("^mode_(.+)$")
		local i = tonumber(field:match("^mat_(%d+)$") or "")
		if m and MODE[m] then
			set_conf(player, "mode", m); changed = true
		elseif i then
			local item = materials_of(player)[i]
			if item then set_conf(player, "material", item); changed = true end
		elseif field == "undo" then
			minetest.chat_send_player(player:get_player_name(), undo_last(player))
			changed = true
		elseif field == "set_size" or field == "key_enter_field" then
			changed = true
		end
	end
	if changed then mcl_inventory.update_inventory(player) end
end

mcl_inventory.register_survival_inventory_tab({
	id = "building_wand",
	description = "Building",
	item_icon = "building_wand:wand",
	show_inventory = false,
	build = build_tab,
	handle = handle_tab,
})
