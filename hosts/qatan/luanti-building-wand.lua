-- Building Wand, set up from a "Building" tab in the survival inventory.
-- Pick what to build, the block to build it from and its size in the tab,
-- then right-click the ground with the wand: the structure is built
-- starting where you click and going away from you, centred across your
-- view.
--
--   Pavement      a flat W x L floor on the ground
--   Wall          L long, H high, across your view
--   Rampart       a 2-thick wall with battlements on its far side
--   Staircase     W wide, rising or falling H forwards; crafts matching stairs
--   Tower         hollow W x W, H high, with a doorway, arrow slits and
--                 battlements
--   Room          W x L walls H high with a roof, a doorway and windows:
--                 glass panes if you have them, else glass blocks, else
--                 holes. Optional wall torches and flat or pitched roof
--   Roof          gable or hip, scaled to the footprint
--   Spiral        rectangular stair flights with level corner slabs
--   Dock          straight or T-shaped pier with piles down into water
--   Walkway       raised deck on stilts, optionally with rails
--   Street light  single or twin torch post
--   Fire pit      lit campfire with a square or open-corner surround
--   Window glass  right-click a block at the edge of a hole in a wall to
--                 fill the hole with glass panes (or glass blocks)
--   Extend        right-click a block face to add a layer on every
--                 matching block joined to it across the face, Layers
--                 deep; sneak to extend one line only
--
--   Excavate      sneak and click the lowest wall block to mine forward
--   Sea tunnel    sealed glass passage or viewing bay with a dry interior
--
-- Additive modes use inventory blocks (unless in creative) and only fill
-- empty space (air, water, grass, ...), never protected areas or players.
-- Left-click to undo for 10 seconds, or use the Building tab for 5 minutes.
-- Undo restores the previous nodes and refunds paid blocks. Each of the
-- last 10 builds keeps its own deadline across restarts.
-- Torches and campfires are only used in dedicated lighting positions.
--
--   .  .  diamond
--   .  stick  .
--   stick  .  .

local F = minetest.formspec_escape

local TORCH = "mcl_torches:torch"
local FIRE = "mcl_campfires:campfire_lit"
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
local stair_of, slab_of, fence_of, stair_base = {}, {}, {}, {}
minetest.register_on_mods_loaded(function()
	for name, def in pairs(minetest.registered_nodes) do
		local base = def._mcl_fences_baseitem
		if base and (def.groups.fence or 0) > 0 and not def._mcl_fences_stickreplacer
				and minetest.get_item_group(base, "wood") > 0 and can_copy(name) then
			fence_of[base] = name
		end
		if (def.groups.slab or 0) > 0 and name:match("^mcl_stairs:slab_") and can_copy(name) then
			for _, r in ipairs(minetest.get_all_craft_recipes(name) or {}) do
				local a = r.items
				if r.method == "normal" and r.width == 3 and #a == 3
						and a[1] == a[2] and a[2] == a[3] and ItemStack(r.output):get_count() == 6 then
					slab_of[a[1]] = name
				end
			end
		end
		if (def.groups.stair or 0) > 0 and name:match("^mcl_stairs:stair_") then
			for _, r in ipairs(minetest.get_all_craft_recipes(name) or {}) do
				if r.method == "normal" then
					local counts = {}
					for _, item in pairs(r.items) do
						if item ~= "" then counts[item] = (counts[item] or 0) + 1 end
					end
					for item, n in pairs(counts) do
						if n == 6 and ItemStack(r.output):get_count() == 4 and not stair_of[item] then
							stair_of[item], stair_base[name] = name, item
						end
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
		styles = {"Up", "Down"}, help = "Auto-crafts matching stairs from the selected blocks."},
	{key = "tower", label = "Tower", sizes = {"w", "h"},
		help = "A hollow W x W tower, H high, with a doorway and battlements."},
	{key = "room", label = "Room", sizes = {"w", "l", "h"},
		styles = {"Flat", "Gable", "Hip"},
		help = "Door, windows and wall torches if available."},
	{key = "roof", label = "Roof", sizes = {"w", "l"}, styles = {"Gable", "Hip"},
		help = "Click the near wall centre. Pitch follows the footprint."},
	{key = "spiral", label = "Spiral", sizes = {"w", "l", "tread", "h"}, styles = {"Right", "Left"},
		help = "Start at the near centre. Fences add a block on each side."},
	{key = "dock", label = "Dock", sizes = {"w", "l", "h"}, styles = {"Pier", "T-pier"},
		help = "Auto-crafts slabs for the deck. Height limits pile depth."},
	{key = "walkway", label = "Walkway", sizes = {"w", "l"}, styles = {"Railed", "Open"},
		help = "Level with your feet. Stilts reach ground. Planks make fences."},
	{key = "lamp", label = "Street light", sizes = {"h"}, styles = {"Single", "Twin"},
		help = "A post topped with one or two torches."},
	{key = "pit", label = "Fire pit", sizes = {}, styles = {"Square", "Cross"},
		help = "A 3 x 3 surround with a lit campfire in the middle."},
	{key = "dig", label = "Excavate", sizes = {"w", "l", "h"},
		styles = {"Arch", "Cavern", "Hall", "Room", "Down", "Up"},
		help = "Sneak + right-click the wall at foot level to mine forward."},
	{key = "sea", label = "Sea tunnel", sizes = {"w", "l", "h"},
		styles = {"Tube", "Bay"},
		help = "Sneak + click the seabed or a wall at foot level."},
	{key = "glaze", label = "Window glass", sizes = {},
		help = "Right-click the edge of a hole in a wall to glaze it."},
	{key = "extend", label = "Extend", sizes = {"d"},
		help = "Right-click a block face to add layers to it. Sneak: one line."},
}
local MODE = {}
for _, m in ipairs(MODES) do MODE[m.key] = m end

local SIZE = {
	tread = {label = "Stair width", min = 1, max = 15, default = 1},
	w = {label = "Width", min = 1, max = 32, default = 5},
	l = {label = "Length", min = 1, max = 32, default = 9},
	h = {label = "Height", min = 1, max = 32, default = 4},
	d = {label = "Layers", min = 1, max = 16, default = 1},
}
local MIN = {spiral = {w = 3, l = 3}, dig = {w = 3, h = 2}, sea = {w = 3, h = 2, l = 3},
	dock = {w = 3, l = 3}, walkway = {w = 3}, roof = {w = 3, l = 3},
	tower = {w = 3, h = 3}, room = {w = 3, l = 3, h = 3}, rampart = {h = 2}}

-- Keep the compact spiral independent of the last wall or floor size.
local function size_key(mode, k)
	if mode == "spiral" and (k == "w" or k == "l") then return "spiral_" .. k end
	return k
end

local function get_conf(player)
	local meta = player:get_meta()
	local mode = meta:get_string("building_wand:mode")
	local conf = {
		mode = MODE[mode] and mode or "wall",
		material = meta:get_string("building_wand:material"),
	}
	local styles = MODE[conf.mode].styles
	if styles then
		conf.style_index = math.max(1, math.min(#styles, meta:get_int("building_wand:style_" .. conf.mode)))
		conf.style = styles[conf.style_index]
	end
	for k, s in pairs(SIZE) do
		local key = size_key(conf.mode, k)
		local v = meta:get_int("building_wand:" .. key)
		conf[k] = v > 0 and v or (key ~= k and 3 or s.default)
	end
	for k, v in pairs(MIN[conf.mode] or {}) do
		conf[k] = math.max(conf[k], v)
	end
	if conf.mode == "spiral" then
		local minimum = 2 * conf.tread + 1
		conf.w, conf.l = math.max(conf.w, minimum), math.max(conf.l, minimum)
		conf.fenced = meta:get_int("building_wand:spiral_fenced") == 1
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
-- r to your right, u up. Optional df/dr give facing or support direction.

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

-- Direction is expressed in the same local axes as the plan.
local function facing(p, f, r, u, kind, df, dr)
	add(p, f, r, u, kind)
	p[#p].df, p[#p].dr = df, dr
end

function plans.staircase(c)
	local p = {}
	local lo, hi = across(c.w)
	local dir = c.style == "Down" and -1 or 1
	for i = 0, c.h - 1 do
		for r = lo, hi do facing(p, i, r, dir * i, "stair", dir, 0) end
	end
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


-- Follow the inner edge of each flight. Expand outwards to keep every
-- tread the same width and fill a square landing at each turn.
function plans.spiral(c)
	local p, rails = {}, {}
	local width = c.tread or 1
	local inset = width - 1
	local lo, hi = across(c.w)
	lo, hi = lo + inset, hi - inset
	local depth = c.l - 2 * inset
	local path = ring(lo, hi, depth)
	local stride = c.style == "Left" and -1 or 1
	local core = hi - lo == 2 and depth == 3
	local function rail(f, r, u)
		if not c.fenced then return end
		local key = f .. "/" .. r .. "/" .. u
		if rails[key] then return end
		rails[key] = true
		add(p, f, r, u, "fence")
	end
	local i = 1 - lo
	for u = 0, c.h - 1 do
		local a = path[i]
		i = (i - 1 + stride) % #path + 1
		local b = path[i]
		local df, dr = b.f - a.f, b.r - a.r
		local nf, nr = -dr * stride, df * stride -- outward normal
		local f = a.f + inset
		for lane = 0, inset do
			facing(p, f + nf * lane, a.r + nr * lane, u, "stair", df, dr)
		end
		-- Overlapping fence heights connect successive risers. Leave the
		-- approach to the first tread and the top landing exit unobstructed.
		for y = u, u + 1 do
			if u > 0 then rail(f + nf * width, a.r + nr * width, y) end
			if not core then rail(f - nf, a.r - nr, y) end
		end
		local corner = (b.f == 0 or b.f == depth - 1) and (b.r == lo or b.r == hi)
		if corner or u == c.h - 1 then
			for along = 0, corner and inset or 0 do
				local bf, br = b.f + inset + df * along, b.r + dr * along
				for lane = 0, inset do
					add(p, bf + nf * lane, br + nr * lane, u, "slab")
					p[#p].upper = true
				end
				rail(bf + nf * width, br + nr * width, u + 1)
				-- With no next flight, guard the open side of the top platform.
				if u == c.h - 1 then rail(bf - nf, br - nr, u + 1) end
			end
			if corner and u < c.h - 1 then
				for lane = 0, width do
					rail(b.f + inset + df * width + nf * lane, b.r + dr * width + nr * lane, u + 1)
				end
			end
			i = (i - 1 + stride) % #path + 1
		end
		if core then add(p, inset + 1, 0, u) end
	end
	return p
end

local function build_material(conf)
	if conf.mode == "spiral" then
		-- A selected stair supplies treads, never the post or landings.
		local base = stair_base[conf.material] or conf.material
		if not stair_of[base] or not slab_of[base] then return nil end
		return base
	end
	return conf.material
end

local function roof(p, c, base)
	local lo, hi = across(c.w)
	for f = 0, c.l - 1 do
		for r = lo, hi do
			local side, end_dist = math.min(r - lo, hi - r), math.min(f, c.l - 1 - f)
			local hip = c.style == "Hip"
			local rise = hip and math.min(side, end_dist) or side
			if not hip and end_dist == 0 then
				for u = 0, rise - 1 do add(p, f, r, base + u) end
			end
			local df, dr = 0, 0
			if not hip or side < end_dist then
				if r - lo ~= hi - r then dr = r - lo < hi - r and 1 or -1 end
			elseif end_dist < side and f ~= c.l - 1 - f then
				df = f < c.l - 1 - f and 1 or -1
			end
			if df == 0 and dr == 0 then
				add(p, f, r, base + rise)
			else
				facing(p, f, r, base + rise, "stair", df, dr)
			end
		end
	end
end

function plans.roof(c)
	local p = {}
	roof(p, c, 0)
	return p
end

-- Dock piles have a depth limit. Walkway stilts are measured on site.
local function deck(c)
	local p = {}
	local dock = c.mode == "dock"
	local lo, hi = across(c.w)
	for f = 0, c.l - 1 do
		local left, right = lo, hi
		if c.style == "T-pier" and f >= c.l - 2 then left, right = lo - 2, hi + 2 end
		for r = left, right do
			local edge = r == left or r == right
			local post = edge and (f % 4 == 0 or f == c.l - 1)
			-- Keep pier posts continuous through the half-height deck.
			add(p, f, r, 0, dock and not post and "slab" or "block")
			if post and not dock then p[#p].stilt = true end
			if edge then
				if dock and post then
					for depth = 1, c.h do add(p, f, r, -depth, "pile") end
					add(p, f, r, 1)
				end
				if c.style == "Railed" then add(p, f, r, 1, "fence") end
			end
		end
	end
	return p
end
plans.dock, plans.walkway = deck, deck

function plans.lamp(c)
	local p = {}
	for u = 0, c.h - 1 do add(p, 0, 0, u) end
	if c.style == "Twin" then
		for _, r in ipairs({-1, 1}) do
			add(p, 0, r, c.h - 1)
			add(p, 0, r, c.h, "torch")
		end
	else
		add(p, 0, 0, c.h, "torch")
	end
	return p
end

function plans.pit(c)
	local p = {}
	for _, cell in ipairs(ring(-1, 1, 3)) do
		if c.style == "Square" or cell.r == 0 or cell.f == 1 then
			add(p, cell.f, cell.r, 0)
		end
	end
	add(p, 1, 0, 0, "fire")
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
	if c.style == "Flat" then
		for f = 0, c.l - 1 do for r = lo, hi do add(p, f, r, c.h) end end
	else
		roof(p, c, c.h)
	end
	-- These wall columns are always solid. Avoid duplicate mounts in tiny rooms.
	facing(p, c.l - 2, lo + 1, 1, "torch", 0, -1)
	if c.l > 3 or c.w > 3 then facing(p, 1, hi - 1, 1, "torch", 0, 1) end
	return p
end

local function plan_counts(plan)
	local n = {block = 0, stair = 0, window = 0, pile = 0, torch = 0, fire = 0, fence = 0, slab = 0}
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
--   {built_at = Unix time, paid = bool, cells = {{h = hash, n = name, item = optional refund item, o = old name, o2 = old param2}}}
local UNDO_DEPTH = 10
local CLICK_SECONDS = 10
local UNDO_SECONDS = 5 * 60
local storage = minetest.get_mod_storage()

local function set_history(name, history)
	storage:set_string("undo:" .. name, #history > 0 and minetest.serialize(history) or "")
end

local function get_history(name, now)
	local history = minetest.deserialize(storage:get_string("undo:" .. name)) or {}
	local count = #history
	for i = count, 1, -1 do
		local t = history[i].built_at
		-- Older saves have no timestamp, so their age can't be verified.
		if not t or t > now or now - t >= UNDO_SECONDS then
			table.remove(history, i)
		end
	end
	if #history ~= count then set_history(name, history) end
	return history
end

-- Panes swap between their flat and joined-up nodes as neighbours change.
local function same_block(a, b)
	return a == b or (a:gsub("_flat", "") == b:gsub("_flat", ""))
end

-- Keep overflow stacks within the item's stack limit, even for large digs.
local function give_items(player, counts)
	local inv = player:get_inventory()
	for item, count in pairs(counts) do
		local stack = ItemStack(item)
		while count > 0 do
			local n = math.min(count, stack:get_stack_max())
			stack:set_count(n)
			local left = inv:add_item("main", stack)
			if not left:is_empty() then minetest.add_item(player:get_pos(), left) end
			count = count - n
		end
	end
end

-- Place {pos, name, param2} cells, take the blocks from the inventory,
-- wear the wand and remember the build for undo.
local function place(player, itemstack, cells, drops, craft)
	local name = player:get_player_name()
	local creative = minetest.is_creative_enabled(name)
	local needed = {}
	for _, c in ipairs(cells) do
		local item = c.item or c.name
		if item ~= "air" then needed[item] = (needed[item] or 0) + 1 end
	end

	if craft and (creative or not craft.convert) then craft = nil end
	if craft then
		for _, part in ipairs(craft.parts) do needed[part] = nil end
		for item, count in pairs(craft.cost) do needed[item] = (needed[item] or 0) + count end
		drops = drops or {}
		for item, count in pairs(craft.spare) do drops[item] = (drops[item] or 0) + count end
	end
	local build = {paid = not creative, cells = {}, drops = drops, ingredients = craft and needed}
	for _, c in ipairs(cells) do
		local old = minetest.get_node(c.pos)
		minetest.set_node(c.pos, {name = c.name, param2 = c.param2 or 0})
		table.insert(build.cells, {h = minetest.hash_node_position(c.pos),
			n = c.name, item = c.item, o = c.restore or old.name, o2 = old.param2})
		-- Same wording as the engine, so tools that scan the log for
		-- player building (see dragon_nest_backfill) still see these.
		if c.name == "air" then
			minetest.log("action", ("%s digs %s at %s"):format(name, old.name, minetest.pos_to_string(c.pos)))
		else
			minetest.log("action", ("%s places node %s at %s"):format(
				name, c.name, minetest.pos_to_string(c.pos)))
		end
	end
	for _, c in ipairs(cells) do
		minetest.check_for_falling(c.pos)
		if is_pane_item(c.name) and mcl_panes then mcl_panes.update_pane(c.pos) end
	end
	build.built_at = os.time()
	local history = get_history(name, build.built_at)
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
		if drops then give_items(player, drops) end
		itemstack:add_wear_by_uses(USES / #cells)
		if itemstack:is_empty() then
			minetest.sound_play("default_tool_breaks",
				{pos = player:get_pos(), max_hear_distance = 8}, true)
		end
	end
	return itemstack
end

-- Excavated terrain consists of full cubes. Only block undo if a player's
-- collision box overlaps one of those cubes. Touching a face is safe.
local function would_embed_player(build)
	local solid = {}
	for _, c in ipairs(build.cells) do
		local def = minetest.registered_nodes[c.o]
		if def and def.walkable then solid[c.h] = true end
	end
	if not next(solid) then return false end
	for _, p in ipairs(minetest.get_connected_players()) do
		local pos = p:get_pos()
		local box = p:get_properties().collisionbox
		local function range(v, axis)
			return math.floor(v + box[axis] + 0.5), math.ceil(v + box[axis + 3] - 0.5)
		end
		local xmin, xmax = range(pos.x, 1)
		local ymin, ymax = range(pos.y, 2)
		local zmin, zmax = range(pos.z, 3)
		for x = xmin, xmax do
			for y = ymin, ymax do
				for z = zmin, zmax do
					if solid[minetest.hash_node_position(vector.new(x, y, z))] then return true end
				end
			end
		end
	end
	return false
end

-- Take back the newest build: every block of it that's still there goes
-- back to what was there before (air, water, grass, ...), and the blocks
-- go back to the inventory if they were paid for.
local function undo_last(player, from_wand)
	local name = player:get_player_name()
	local now = os.time()
	local history = get_history(name, now)
	local build = history[#history]
	if not build then return "No builds to undo from the last 5 minutes." end
	if from_wand and now - build.built_at >= CLICK_SECONDS then
		return "Left-click undo has expired. Use the Building tab within 5 minutes of building."
	end
	-- Excavations and auto-crafted batches must be reversible in full.
	if build.drops then
		if would_embed_player(build) then
			return "Cannot undo. A restored block would trap a player."
		end
		for _, c in ipairs(build.cells) do
			local pos = minetest.get_position_from_hash(c.h)
			if minetest.get_node(pos).name == "ignore" then minetest.load_area(pos) end
			if minetest.is_protected(pos, name) or minetest.get_node(pos).name ~= c.n then
				return "Cannot undo. The build is protected or changed."
			end
		end
		local inv = player:get_inventory()
		for item, n in pairs(build.drops) do
			if not inv:contains_item("main", ItemStack(item .. " " .. n)) then
				return ("Undo needs %d %s back in your inventory."):format(n, item_desc(item))
			end
		end
		for item, n in pairs(build.drops) do
			inv:remove_item("main", ItemStack(item .. " " .. n))
		end
	end
	table.remove(history)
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
			local item = c.item or c.n
			if item ~= "air" then returned[item] = (returned[item] or 0) + 1 end
			total = total + 1
			minetest.log("action", ("%s restores %s over %s at %s (building wand undo)"):format(
				name, c.o or "air", now.name, minetest.pos_to_string(pos)))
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
	if build.paid then give_items(player, build.ingredients or returned) end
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

-- Use matching parts first, then craft whole Mineclonia recipe batches.
-- The preview uses the full plan. Payment uses only unobstructed cells.
local function craft_cost(n, material, have, creative, spiral)
	local cost, spare, parts = {}, {}, {}
	local function batches(part, count, output)
		table.insert(parts, part)
		local used = math.min(count, have[part] or 0)
		if used > 0 then cost[part] = used end
		local runs = math.ceil((count - used) / output)
		local extra = runs * output + used - count
		if extra > 0 then spare[part] = extra end
		return runs
	end
	local blocks, fence = 0, nil
	if n.fence > 0 then
		fence = fence_of[material]
		if not fence and not spiral then return nil, "Choose planks with a matching fence." end
		-- Stone stairs can use a single matching set of ready-made fences.
		if not fence then
			for item, count in pairs(have) do
				if count >= n.fence and minetest.get_item_group(item, "fence") > 0
						and can_copy(item) and (not fence or item < fence) then fence = item end
			end
			if creative then fence = fence_of["mcl_trees:wood_oak"] end
			if not fence then return nil, ("Carry %d matching fences or choose planks."):format(n.fence) end
		end
		local runs = batches(fence, n.fence, minetest.registered_nodes[fence]._mcl_fences_output_amount or 3)
		-- Four planks and two sticks per batch. Two planks make four sticks.
		local stick = "mcl_core:stick"
		local sticks = math.min(2 * runs, have[stick] or 0)
		if sticks > 0 then cost[stick] = sticks end
		local stick_batches = math.ceil((2 * runs - sticks) / 4)
		local left = stick_batches * 4 + sticks - 2 * runs
		if left > 0 then spare[stick] = left end
		blocks = runs * 4 + stick_batches * 2
	end
	if n.slab > 0 then
		local slab = slab_of[material]
		if not slab then return nil, "Choose a block with a slab recipe." end
		blocks = blocks + batches(slab, n.slab, 6) * 3
	end
	if n.stair > 0 and stair_of[material] then
		blocks = blocks + batches(stair_of[material], n.stair, 4) * 6
	end
	if #parts == 0 then return end
	if blocks > 0 then cost[material] = blocks end
	return {parts = parts, cost = cost, spare = spare, convert = blocks > 0, fence = fence}
end

local function build_structure(itemstack, player, pointed_thing, conf)
	local name = player:get_player_name()
	local creative = minetest.is_creative_enabled(name)
	local material = build_material(conf)
	if not material then return itemstack, "Choose a material with matching stairs and slabs." end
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
	if conf.mode == "walkway" then
		-- The player's Y is their feet. Full blocks end half a node above centre.
		anchor = vector.new(anchor.x, math.floor(player:get_pos().y), anchor.z)
	end
	local blocked = player_cells()
	local cells, supports, stopped = {}, {}, {}
	local function direction(cell)
		return vector.add(vector.multiply(fwd, cell.df), vector.multiply(right, cell.dr))
	end
	for _, cell in ipairs(plan) do
		local pos = vector.add(anchor, vector.add(vector.multiply(fwd, cell.f),
			vector.add(vector.multiply(right, cell.r), vector.new(0, cell.u, 0))))
		local free = can_place(pos, name, blocked)
		if conf.mode == "spiral" and conf.fenced and not free then
			return itemstack, "Fenced staircase blocked at " .. minetest.pos_to_string(pos)
		end
		if cell.stilt and free then
			local below = vector.offset(pos, 0, -1, 0)
			while true do
				local node = minetest.get_node(below).name
				local def = minetest.registered_nodes[node]
				if node == "ignore" or not def then
					return itemstack, "Ground below a stilt is unloaded. Move closer to the ground."
				end
				if not def.buildable_to and def.walkable then break end
				if not can_place(below, name, blocked) then
					return itemstack, "A stilt is blocked at " .. minetest.pos_to_string(below)
				end
				if #cells >= MAX_BLOCKS then return itemstack, "Too many stilts. Shorten the walkway." end
				table.insert(cells, {kind = "pile", pos = below})
				below = vector.offset(below, 0, -1, 0)
			end
		elseif cell.kind == "pile" then
			local column = cell.f .. "/" .. cell.r
			if not free then stopped[column] = true end
			free = not stopped[column]
		elseif cell.kind == "torch" then
			local dir = cell.df and direction(cell) or vector.new(0, -1, 0)
			local support = vector.add(pos, dir)
			local node = cell.df and TORCH .. "_wall" or TORCH
			free = free and minetest.get_node(pos).name == "air"
				and minetest.registered_nodes[node]
				and supports[minetest.hash_node_position(support)]
				and minetest.get_item_group(material, "stair") == 0
				and minetest.get_item_group(material, "slab") == 0
			if not free and conf.mode == "lamp" then
				return itemstack, "Leave space for the post and torches and use a solid block or fence."
			end
		elseif cell.kind == "fire" then
			if not free or minetest.get_node(pos).name ~= "air" then
				return itemstack, "Leave the centre of the fire pit clear."
			end
		end
		if free then
			if cell.kind == "block" then supports[minetest.hash_node_position(pos)] = true end
			cell.pos = pos
			table.insert(cells, cell)
		end
	end
	if #cells == 0 then return itemstack, "There's no room to build there." end
	if #cells > MAX_BLOCKS then return itemstack, "Too many blocks. Shorten the walkway." end

	local n = plan_counts(cells)
	local craft, err = craft_cost(n, material, have, creative, conf.mode == "spiral")
	if err then return itemstack, err end
	local stair = stair_for(material)
	if conf.mode == "lamp" and (have[TORCH] or 0) < n.torch then
		return itemstack, ("That needs %d %s."):format(n.torch, n.torch == 1 and "torch" or "torches")
	end
	if n.fire > 0 and (not minetest.registered_nodes[FIRE] or (have[FIRE] or 0) < n.fire) then
		return itemstack, "That needs a campfire."
	end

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

	local out, need_material = {}, craft and craft.cost[material] or 0
	for _, c in ipairs(cells) do
		if c.kind == "slab" then
			local slab = slab_of[material]
			local node = c.upper and minetest.registered_nodes[slab]._mcl_other_slab_half or slab
			table.insert(out, {pos = c.pos, name = node, item = slab})
		elseif c.kind == "fence" then
			table.insert(out, {pos = c.pos, name = craft.fence})
		elseif c.kind == "stair" and stair then
			local dir = c.df and direction(c) or fwd
			table.insert(out, {pos = c.pos, name = stair, param2 = minetest.dir_to_facedir(dir)})
			if stair == material then need_material = need_material + 1 end
		elseif c.kind == "torch" then
			if (have[TORCH] or 0) > 0 then
				have[TORCH] = have[TORCH] - 1
				table.insert(out, {pos = c.pos, name = c.df and TORCH .. "_wall" or TORCH,
					item = TORCH, param2 = c.df and minetest.dir_to_wallmounted(direction(c)) or 1})
			end
		elseif c.kind == "fire" then
			table.insert(out, {pos = c.pos, name = FIRE})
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
	if #out == 0 then return itemstack, "There's no room to build there." end
	return place(player, itemstack, out, nil, craft), nil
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

-- Only simple terrain can be excavated. In particular a building block
-- group alone says nothing about whether a node is safe to remove.
local GLASS = "mcl_core:glass"
local terrain = {}
for _, rock in ipairs({"stone", "granite", "andesite", "diorite", "sandstone",
		"dirt", "dirt_with_grass", "clay", "sand", "gravel", "redsand", "redsandstone"}) do
	terrain["mcl_core:" .. rock] = true
end
terrain["mcl_deepslate:deepslate"] = true
terrain["mcl_deepslate:tuff"] = true

-- Mapgen also uses register_ore for liquids, infested blocks and other
-- terrain. Only admit known ore families and their registered aliases.
local function ore_name(name)
	return name:match("^mcl_core:stone_with_") or name:match("^mcl_deepslate:deepslate_with_")
		or name == "mcl_copper:stone_with_copper" or name == "mcl_nether:quartz_ore"
		or name == "everness:quartz_ore" or name == "everness:stone_with_pyrite"
		or name:match("^everness:.*_with_coal$")
		or name == "mcl_blackstone:nether_gold" or name == "mcl_nether:ancient_debris"
		or name == "mcl_blackstone:blackstone_gilded"
		or name:match("^industrialtest:stone_with_") or name:match("^industrialtest:deepslate_with_")
		or name:match("^elepower_dynamics:stone_with_") or name == "elepower_nuclear:stone_with_uranium"
end

local ores = {}
minetest.register_on_mods_loaded(function()
	-- Elepower's stone_with_silver is stored as moreores:mineral_silver.
	for alias, target in pairs(minetest.registered_aliases) do
		if ore_name(alias) and minetest.get_item_group(target, "pickaxey") > 0 then
			ores[target] = true
		end
	end
	for name, def in pairs(minetest.registered_nodes) do
		if ore_name(name) then
			ores[name] = true
		elseif not ores[name] and (def.groups.pickaxey or 0) > 0
				and (name:match("_ore$") or item_desc(name):match(" Ore$")) then
			-- Display names are useful for spotting additions, never for
			-- authorising removal of an unknown node.
			minetest.log("warning", "[building_wand] Check excavation support for " .. name)
		end
	end
end)

-- get_list returns copies. Spend durability on those copies while planning,
-- committing only the used slots once the whole excavation passes validation.
local function excavation_picks(inv)
	local picks = {}
	for slot, stack in ipairs(inv:get_list("main")) do
		if minetest.get_item_group(stack:get_name(), "pickaxe") > 0 then
			local uses = mcl_util.calculate_durability(stack)
			if uses > 0 then
				table.insert(picks, {slot = slot, stack = stack, uses = uses,
					enchantments = mcl_enchanting.get_enchantments(stack)})
			end
		end
	end
	return picks
end

local function pick_for(picks, ore)
	for _, pick in ipairs(picks) do
		if not pick.stack:is_empty() and mcl_autogroup.can_harvest(ore, pick.stack:get_name()) then
			return pick
		end
	end
end

-- Resolve the ore drop before changing the world so undo can reclaim the
-- exact rolled quantities. Mineclonia ores use the uniform Fortune rule.
local function excavation_drops(node, pick)
	if not pick then return minetest.get_node_drops(node) end
	local def = minetest.registered_nodes[node]
	local ench = pick.enchantments
	local drops = minetest.get_node_drops(node, pick.stack:get_name())
	local silk, fortune = def._mcl_silk_touch_drop, def._mcl_fortune_drop
	if ench.silk_touch and silk then
		drops = silk == true and {node} or silk
	elseif ench.fortune and fortune and fortune.discrete_uniform_distribution then
		local chance = fortune.chance or (fortune.get_chance and fortune.get_chance(ench.fortune))
		if not chance or math.random() < chance then
			local max = fortune.max_count + ench.fortune * (fortune.factor or 1)
			local rolled = {}
			for _, item in ipairs(fortune.multiply and drops or fortune.items) do
				local stack = ItemStack(item)
				local n = math.random(fortune.min_count, max)
				stack:set_count(stack:get_count() * math.min(n, fortune.cap or n))
				table.insert(rolled, stack)
			end
			drops = rolled
		end
	end
	pick.stack:add_wear_by_uses(pick.uses)
	pick.used = true
	return drops
end

local function excavation_slope(c)
	if c.style == "Up" then return 1 end
	if c.style == "Down" then return -1 end
	return 0
end

-- Without enough stairs, leave the natural one-block steps intact.
local function excavation_stairs(player, c)
	if excavation_slope(c) == 0 then return end
	local have = inv_counts(player)
	local craft = craft_cost({fence = 0, slab = 0, stair = c.w * c.l}, c.material, have)
	if craft and ((have[c.material] or 0) >= (craft.cost[c.material] or 0)
			or minetest.is_creative_enabled(player:get_player_name())) then
		return stair_of[c.material], craft
	end
	for _, stack in ipairs(player:get_inventory():get_list("main")) do
		local item = stack:get_name()
		if minetest.get_item_group(item, "stair") > 0 and can_copy(item)
				and (have[item] >= c.w * c.l or minetest.is_creative_enabled(player:get_player_name())) then
			return item
		end
	end
end

-- Width, height and length describe the usable interior. A viewing bay
-- flares out two blocks on either side of the middle of the tunnel.
local function excavation_plan(c, stair)
	local sea = c.mode == "sea"
	local slope = excavation_slope(c)
	local lo, hi = across(c.w)
	local p, glass, lights = {}, 0, 0
	local function span(f)
		if f < 0 or f >= c.l then return 0 end
		local edge = math.min(f, c.l - 1 - f)
		if c.style == "Bay" then return math.min(2, edge) end
		if c.style == "Cavern" then
			return -math.max(0, math.min(math.floor((c.w - 1) / 2), math.floor(c.l / 3)) - edge)
		end
		return 0
	end
	local function emit(f, r, u, kind)
		-- Going up, the first stair replaces the clicked foot-level block.
		-- Going down, it replaces the floor immediately below that block.
		local floor = slope > 0 and f + 1 or slope * f
		add(p, f, r, u + floor, kind)
		if kind == "glass" then glass = glass + 1 end
		if kind == "light" then lights = lights + 1 end
	end
	for f = sea and -1 or 0, sea and c.l or c.l - 1 do
		local extra = span(f)
		local left, right = lo - extra, hi + extra
		local edge = math.min(f, c.l - 1 - f)
		-- Light both edges and add intermediate rows across broad floors.
		local light_row = f % 6 == math.min(2, math.floor(c.l / 2))
		local intervals = math.max(1, math.ceil((right - left) / 9))
		local rim = sea and 1 or 0
		for r = left - rim, right + rim do
			local side = math.min(r - left, right - r)
			local lit = false
			if light_row and slope == 0 then
				for i = 0, intervals do
					if r == left + math.floor(i * (right - left) / intervals) then lit = true end
				end
			end
			local high = c.h
			if c.style == "Arch" or c.style == "Cavern" then
				local inset = c.style == "Arch" and side or math.min(side, edge)
				high = c.h - math.max(0, math.min(c.h - 2, math.floor(c.w / 3)) - inset)
			end
			local pillar = c.style == "Hall" and c.w >= 5 and side == 1 and f % 5 == 2 and edge >= 1
			if slope ~= 0 then
				-- Leave an extra block of headroom on the low side of each rise.
				if (slope < 0 and f > 0) or (slope > 0 and f < c.l - 1) then high = high + 1 end
				if stair then emit(f, r, -1, "step") end
			end
			if not pillar then
				for u = -rim, high - 1 + rim do
					if sea and (edge < 0 or side < 0 or u < 0 or u == high) then
						emit(f, r, u, "glass")
					elseif slope ~= 0 and light_row and side == 0 and u == 1 then
						emit(f, r, u, "light")
						p[#p].dr = r == left and -1 or 1
					elseif u == 0 and lit then
						emit(f, r, u, "light")
					else
						emit(f, r, u, "clear")
					end
				end
			end
			if #p > MAX_BLOCKS then return nil end
		end
	end
	return p, glass, lights
end

local neighbours = {
	vector.new(1,0,0), vector.new(-1,0,0), vector.new(0,1,0),
	vector.new(0,-1,0), vector.new(0,0,1), vector.new(0,0,-1),
}

-- Check the entire doorway one block beyond the end. Only dismantle
-- existing glass when two matching frames identify a tunnel.
local function open_sea_end(c, position, f, outward)
	local lo, hi = across(c.w)
	local framed, glass = true, false
	for r = lo - 1, hi + 1 do
		for u = -1, c.h do
			local beyond = minetest.get_node(position(f + outward, r, u)).name
			local here = minetest.get_node(position(f, r, u)).name
			if r < lo or r > hi or u < 0 or u == c.h then
				if beyond ~= GLASS or here ~= GLASS then framed = false end
			elseif beyond ~= "air" and beyond ~= TORCH then
				return false
			elseif here == GLASS then
				glass = true
			end
		end
	end
	return framed or not glass
end

local function collect_drops(drops, node, pick)
	for _, drop in ipairs(excavation_drops(node, pick)) do
		local stack = ItemStack(drop)
		local item = stack:get_name()
		drops[item] = (drops[item] or 0) + stack:get_count()
	end
end

local sealable = {
	["mcl_core:water_source"] = true, ["mcl_core:water_flowing"] = true,
	["mcl_core:lava_source"] = true, ["mcl_core:lava_flowing"] = true,
}

-- Reusing a mined block costs nothing on placement or undo. Undo already
-- restores the rock it came from. Reserve stair ingredients before spending.
local function fund_supports(shell, drops, have, craft, creative)
	local rock = {"mcl_core:cobble", "mcl_deepslate:deepslate_cobbled"}
	local function take(stock)
		for _, block in ipairs(rock) do
			local reserved = stock == have and craft and craft.cost[block] or 0
			local count = stock[block] or 0
			if count > reserved then
				stock[block] = count > 1 and count - 1 or nil
				return block
			end
		end
	end
	for i, cell in ipairs(shell) do
		cell.name = creative and rock[1] or take(drops)
		if cell.name then
			cell.item = "air"
		else
			cell.name = take(have)
		end
		if not cell.name then
			return ("Need %d more cobblestone or cobbled deepslate to shore up %s at %s.")
				:format(#shell - i + 1, item_desc(minetest.get_node(cell.pos).name), minetest.pos_to_string(cell.pos))
		end
	end
end

local function ground_plant(node)
	local def = minetest.registered_nodes[node]
	if not def or def.walkable or def.liquidtype ~= "none" then return false end
	local g = def.groups
	return (g.double_plant or 0) > 0 or ((g.plant or 0) > 0
		and ((g.attached_node or 0) > 0 or (g.supported_node or 0) > 0))
end

local function excavate(wand, player, pointed, c)
	if not player:get_player_control().sneak then
		return wand, "Sneak and right-click to excavate."
	end
	local stair, craft = excavation_stairs(player, c)
	local plan = excavation_plan(c, stair)
	if not plan then return wand, "Reduce the size. Excavation is limited to " .. MAX_BLOCKS .. " blocks." end
	local name = player:get_player_name()
	local creative = minetest.is_creative_enabled(name)
	local have, blocked = inv_counts(player), player_cells()
	local sea = c.mode == "sea"
	local fwd, right = axes(player)
	-- Click the bottom centre of a wall. A top-face click starts a sea
	-- tunnel with its glass floor resting on the pointed block.
	local anchor = pointed.under
	if sea and pointed.above.y > anchor.y then
		-- An open tunnel can be extended by clicking its glass floor.
		anchor = minetest.get_node(anchor).name == GLASS and pointed.above
			or vector.offset(pointed.above, 0, 1, 0)
	end
	local function position(f, r, u)
		return vector.add(vector.offset(anchor, 0, u, 0),
			vector.add(vector.multiply(fwd, sea and f + 1 or f), vector.multiply(right, r)))
	end
	local openings, recovered = {}, 0
	local lo, hi = across(c.w)
	if sea then
		openings[-1] = open_sea_end(c, position, -1, -1)
		openings[c.l] = open_sea_end(c, position, c.l, 1)
	end
	local shell, inside, removed, drops = {}, {}, {}, {}
	local inv = player:get_inventory()
	local picks = not creative and excavation_picks(inv) or {}
	local skipped = 0
	local torches = creative and math.huge or have[TORCH] or 0
	for _, cell in ipairs(plan) do
		local pos = position(cell.f, cell.r, cell.u)
		local doorway = openings[cell.f] and cell.r >= lo and cell.r <= hi
			and cell.u >= 0 and cell.u < c.h
		local hash = minetest.hash_node_position(pos)
		local previous = minetest.get_node(pos)
		local old = previous.name
		local at = minetest.pos_to_string(pos)
		if old == "ignore" then return wand, "Unloaded area at " .. at .. ". Try a shorter section." end
		if blocked[hash] or minetest.is_protected(pos, name) then
			return wand, "Player or protected area at " .. at
		end
		local wall = cell.kind == "glass" and not doorway
		-- Floor and wall lights drop their inventory form. Leave circuits alone.
		local torch = minetest.get_item_group(old, "torch") > 0
			and not old:find("redstone_torch", 1, true)
		local water = minetest.get_item_group(old, "water") > 0
			and minetest.registered_nodes[old].liquidtype ~= "none"
		local ore = ores[old]
		local pick = ore and pick_for(picks, old)
		if ore and not creative and not pick then
			if sea then return wand, "Need a suitable pickaxe for " .. item_desc(old) .. " at " .. at end
			skipped = skipped + 1
		elseif wall and old == GLASS then
			-- Retain existing frames and sealed ends.
		elseif not sea and cell.kind ~= "step" and ground_plant(old) then
			-- Dig only the support. check_for_falling handles the plant
			-- (including both halves of a large fern) if it loses its base.
		elseif not (doorway and old == GLASS) and old ~= "air" and not ore
				and not terrain[old] and not torch and not (sea and water) then
			return wand, "Cannot excavate " .. item_desc(old) .. " at " .. at
		else
			local target = wall and GLASS or "air"
			local param2, item = 0, nil
			if cell.kind == "step" then
				target = stair
				param2 = minetest.dir_to_facedir(vector.multiply(fwd, excavation_slope(c)))
			elseif cell.kind == "light" and (torches > 0 or torch) and minetest.registered_nodes[TORCH] then
				local dir = cell.dr and vector.multiply(right, cell.dr) or vector.new(0, -1, 0)
				local support = minetest.get_node(vector.add(pos, dir)).name
				if sea or terrain[support] or minetest.get_item_group(support, "solid") > 0 then
					local light = cell.dr and TORCH .. "_wall" or TORCH
					local facing = minetest.dir_to_wallmounted(dir)
					if torch and previous.param2 == facing then
						target = old
					elseif torches > 0 and old ~= light then
						target, item, param2 = light, TORCH, facing
						torches = torches - 1
					end
				end
			end
			if old ~= target then
				local meta = minetest.get_meta(pos):to_table()
				local def = minetest.registered_nodes[old]
				-- Lit redstone has a temporary timer. Restore its resting form.
				local resting = ore and def._mcl_ore_unlit or nil
				if next(meta.fields) or next(meta.inventory) or (not resting and minetest.get_node_timer(pos):is_started()) then
					return wand, "Block with saved data at " .. at
				end
				if doorway and old == GLASS then
					recovered = recovered + 1
				elseif terrain[old] or ore or torch then
					if not def.diggable or (def.can_dig and not def.can_dig(pos, player)) then
						return wand, "Cannot dig at " .. at
					end
					if not creative then
						collect_drops(drops, old, pick)
					end
				end
				removed[hash] = true
				table.insert(wall and shell or inside, {pos = pos, name = target,
					restore = resting, param2 = param2, item = item})
			end
		end
	end
	-- Reuse shared glass without charging or refunding it on undo.
	local reused = math.min(recovered, #shell)
	for i = 1, reused do shell[i].item = "air" end
	if not creative and recovered > reused then drops[GLASS] = recovered - reused end
	if not creative and #shell - reused > (have[GLASS] or 0) then
		return wand, ("Need %d clear glass blocks. You have %d."):format(#shell - reused, have[GLASS] or 0)
	end
	-- Ores skipped during excavation can reduce the actual step count.
	if craft then
		local steps = 0
		for _, cell in ipairs(inside) do
			if cell.name == stair then steps = steps + 1 end
		end
		craft = craft_cost({fence = 0, slab = 0, stair = steps}, c.material, have)
	end
	if not sea then
		for _, cell in ipairs(inside) do
			for _, dir in ipairs(neighbours) do
				local pos = vector.add(cell.pos, dir)
				local hash = minetest.hash_node_position(pos)
				if not removed[hash] then
					local node = minetest.get_node(pos).name
					local def = minetest.registered_nodes[node]
					if node == "ignore" then
						return wand, "Unloaded tunnel edge at " .. minetest.pos_to_string(pos) .. ". Try a shorter section."
					elseif not def then
						return wand, "Unknown block " .. node .. " at tunnel edge " .. minetest.pos_to_string(pos)
					elseif def.liquidtype ~= "none"
							or (dir.y == 1 and minetest.get_item_group(node, "falling_node") > 0) then
						local at = minetest.pos_to_string(pos)
						if blocked[hash] or minetest.is_protected(pos, name) then
							return wand, "Player or protected area at " .. at
						end
						if not sealable[node] and not (terrain[node] and def.diggable
								and (not def.can_dig or def.can_dig(pos, player))) then
							return wand, "Cannot shore up " .. item_desc(node) .. " at " .. at
						end
						local meta = minetest.get_meta(pos):to_table()
						if next(meta.fields) or next(meta.inventory) or minetest.get_node_timer(pos):is_started() then
							return wand, "Block with saved data at " .. at
						end
						if #inside + #shell >= MAX_BLOCKS then
							return wand, "Tunnel with supports exceeds " .. MAX_BLOCKS .. " blocks. Try a shorter section."
						end
						if not creative and terrain[node] then collect_drops(drops, node) end
						removed[hash] = true
						table.insert(shell, {pos = pos})
					end
				end
			end
		end
		local err = fund_supports(shell, drops, have, craft, creative)
		if err then return wand, err end
	end
	-- Finish the shell before clearing the passage and joins.
	for _, cell in ipairs(inside) do table.insert(shell, cell) end
	local message
	if skipped > 0 then
		message = ("Left %d ore blocks in place. Carry a suitable pickaxe to mine them."):format(skipped)
	end
	if #shell == 0 then return wand, message or "Nothing to excavate here." end
	for _, pick in ipairs(picks) do
		if pick.used then inv:set_stack("main", pick.slot, pick.stack) end
	end
	return place(player, wand, shell, drops, craft), message
end

local function use(itemstack, player, pointed_thing)
	if pointed_thing.type ~= "node" or not player or not player:is_player() then
		return itemstack
	end
	local rc = mcl_util.call_on_rightclick(itemstack, player, pointed_thing)
	if rc then return rc end
	local conf = get_conf(player)
	local result, err
	if conf.mode == "dig" or conf.mode == "sea" then
		result, err = excavate(itemstack, player, pointed_thing, conf)
	elseif conf.mode == "extend" then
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
	_tt_help = "Set it up in the Building tab of your inventory,\nthen right-click the ground.\nUndo with left-click for 10 seconds or in the Building tab for 5 minutes.",
	_doc_items_longdesc = "Builds walls, floors, towers, rooms, roofs, stairs, docks, walkways, street lights and fire pits from blocks in your inventory. Sneak and right-click to carve underground spaces or seal a glass sea tunnel. Choose a mode in the Building tab.",
	inventory_image = "building_wand_wand.png",
	wield_image = "building_wand_wand.png",
	stack_max = 1,
	groups = {tool = 1},
	on_place = use,
	on_secondary_use = function(itemstack) return itemstack end,
	-- Left-click: undo. The wand never digs.
	on_use = function(itemstack, player)
		if player and player:is_player() then
			minetest.chat_send_player(player:get_player_name(), undo_last(player, true))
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
	if conf.mode == "dig" or conf.mode == "sea" then
		local stair, craft = excavation_stairs(player, conf)
		local plan, glass, lights = excavation_plan(conf, stair)
		if not plan then return "Too big. Reduce the dimensions to fit " .. MAX_BLOCKS .. " blocks." end
		local cost = glass > 0 and ("%d clear glass (have %d)"):format(glass, inv_counts(player)[GLASS] or 0)
			or ("%d blocks to clear"):format(#plan)
		if craft and craft.convert then
			cost = cost .. (", %d %s for stairs"):format(craft.cost[conf.material], item_desc(conf.material))
		elseif stair then
			cost = cost .. (", %d %s"):format(conf.w * conf.l, item_desc(stair))
		elseif excavation_slope(conf) ~= 0 then
			cost = cost .. ", full-block steps"
		end
		return ("Up to %s and %d optional torches."):format(cost, lights)
	end
	local creative = minetest.is_creative_enabled(player:get_player_name())
	local have = inv_counts(player)
	local plan = plans[conf.mode](conf)
	if #plan > MAX_BLOCKS then
		return ("Too big: %d blocks, the most is %d."):format(#plan, MAX_BLOCKS)
	end
	local n = plan_counts(plan)
	local mat = build_material(conf)
	if not mat then return "Choose a material with matching stairs and slabs." end
	if not can_copy(mat) then return "Choose a block to build with." end
	local blocks = n.block + n.pile
	local parts = {}
	local craft, err = craft_cost(n, mat, have, creative, conf.mode == "spiral")
	if err then return err end
	if craft then
		blocks = blocks + (craft.cost[mat] or 0)
		for item, count in pairs(craft.cost) do
			if item ~= mat then table.insert(parts, ("%d %s"):format(count, item_desc(item))) end
		end
		table.sort(parts)
	else
		blocks = blocks + n.stair
	end
	if blocks > 0 then table.insert(parts, 1, ("%d %s"):format(blocks, item_desc(mat))) end
	if n.window > 0 then
		table.insert(parts, ("%d optional glass"):format(n.window))
	end
	if n.torch > 0 then
		local optional = conf.mode == "room" and "optional " or ""
		table.insert(parts, n.torch .. " " .. optional .. (n.torch == 1 and "torch" or "torches"))
	end
	if n.fire > 0 then table.insert(parts, "1 campfire") end
	local text = "Needs up to " .. table.concat(parts, ", ")
	if conf.mode == "walkway" then text = text .. " plus stilts to ground" end
	if not creative and blocks > 0 then
		text = text .. (" - you have %d base blocks."):format(have[mat] or 0)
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
		local y = 0.8 + math.floor((i - 1) / 4) * 0.65
		if m.key == conf.mode then
			table.insert(form, ("style[mode_%s;bgcolor=#3a9a3a]"):format(m.key))
		end
		table.insert(form, ("button[%s,%s;2.6,0.6;mode_%s;%s]"):format(x, y, m.key, F(m.label)))
	end
	table.insert(form, "label[0.4,3.6;" .. F(mode.help) .. "]")

	if conf.mode == "spiral" then
		table.insert(form, "checkbox[8.6,0.4;spiral_fenced;Fencing;" .. tostring(conf.fenced) .. "]")
	end
	local function size_fields(y)
		local x = 0.4
		local compact = #mode.sizes == 4
		local pitch = compact and 1.8 or 2.3
		for _, k in ipairs(mode.sizes) do
			table.insert(form, ("field[%s,%s;%s,0.7;%s;%s;%d]"):format(x, y, pitch - 0.25, k, F(SIZE[k].label), conf[k]))
			table.insert(form, ("field_close_on_enter[%s;false]"):format(k))
			x = x + pitch
		end
		table.insert(form, ("button[%s,%s;%s,0.7;set_size;%s]"):format(x, y, compact and 1.15 or 1.6, F("Set")))
	end

	if conf.mode == "glaze" then
		table.insert(form, "label[0.4,4.1;" .. F("Uses glass panes if you have enough, otherwise glass blocks.") .. "]")
	elseif conf.mode == "extend" then
		table.insert(form, "label[0.4,4.1;" .. F("Uses the block you click. Layers: how many blocks out from the face.") .. "]")
		size_fields(4.75)
		table.insert(form, "label[0.4,5.9;" .. F(("Up to %d blocks per click."):format(EXTEND_MAX * conf.d)) .. "]")
	else
		if (conf.mode == "dig" and excavation_slope(conf) == 0) or conf.mode == "sea" then
			local hints = conf.mode == "sea" and {
				"Inside dimensions. Bay widens by up to 4 blocks.",
				"Needs clear glass and a suitable pickaxe for any ore.",
				"Extend at the bottom centre glass or open end floor.",
				"Dry ends open. Matching tunnels join automatically.",
			} or {
				"Arch for tunnels, Cavern for a rounded chamber.",
				"Hall leaves stone pillars at widths of 5 or more.",
				"Ore uses the first suitable pickaxe in your inventory.",
				"Cobblestone or cobbled deepslate shores up hazards.",
			}
			for i, hint in ipairs(hints) do
				table.insert(form, ("label[0.4,%s;%s]"):format(3.85 + i * 0.55, F(hint)))
			end
		else
			local prompt = conf.mode == "dig" and "Choose blocks for stairs. Length sets steps, height sets headroom."
				or "Build with (blocks in your inventory):"
			table.insert(form, "label[0.4,4.1;" .. F(prompt) .. "]")
			local mats = materials_of(player)
			if #mats == 0 then
				table.insert(form, "label[0.4,4.8;" .. F("You have no building blocks.") .. "]")
			end
			for i, item in ipairs(mats) do
				if i > 20 then break end
				local x = 0.4 + ((i - 1) % 10) * 1.1
				local y = 4.35 + math.floor((i - 1) / 10) * 1.1
				if item == conf.material then
					table.insert(form, ("box[%s,%s;1.1,1.1;#3a9a3aff]"):format(x - 0.05, y - 0.05))
				end
				table.insert(form, ("item_image_button[%s,%s;1,1;%s;mat_%d;]"):format(x, y, item, i))
			end
		end
		if #mode.sizes > 0 then size_fields(7.0) end
		if mode.styles then
			table.insert(form, "label[8.95,6.75;Style]")
			table.insert(form, "button[8.95,7.0;2.45,0.7;cycle_style;" .. F(conf.style .. " >") .. "]")
			table.insert(form, "tooltip[cycle_style;Change style]")
		end
		table.insert(form, "textarea[0.4,7.85;11.1,0.9;;;" .. F(summary(player, conf)) .. "]")
	end
	if #get_history(player:get_player_name(), os.time()) > 0 then
		table.insert(form, "button[0.4,8.7;3.5,0.7;undo;" .. F("Undo last build") .. "]")
		table.insert(form, "label[4.2,9.05;" .. F("Undo here for 5 min or left-click for 10 sec.") .. "]")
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
			if v ~= conf[k] then set_conf(player, size_key(conf.mode, k), v); changed = true end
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
		elseif field == "spiral_fenced" and conf.mode == "spiral" then
			set_conf(player, "spiral_fenced", fields[field] == "true" and 1 or 0)
			changed = true
		elseif field == "cycle_style" and conf.style_index then
			set_conf(player, "style_" .. conf.mode, conf.style_index % #MODE[conf.mode].styles + 1)
			changed = true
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
