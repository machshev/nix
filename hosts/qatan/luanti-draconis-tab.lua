-- A "Dragons" tab in the survival inventory listing the player's dragons,
-- with a portrait, name and status for each, and buttons that work wherever
-- the dragon is:
--   Come here      teleport the dragon next to you and have it follow you
--   Go home        teleport it to its home and have it stay there
--   Set home here  make your current position the dragon's home
--
-- Everything comes from Draconis's dragon registry (draconis.dragons), which
-- holds each dragon's latest saved state whether or not it is loaded. An
-- unloaded dragon is moved the way the Dragonbinder does it: a copy is
-- spawned from the saved state and the old one is queued for removal when
-- its block next loads.

if not minetest.global_exists("mcl_inventory")
or not mcl_inventory.register_survival_inventory_tab then
	return
end

local F = minetest.formspec_escape
local storage = minetest.get_mod_storage()
local ROW_H = 2.1

local function get_home(id)
	local s = storage:get_string("home:" .. id)
	return s ~= "" and minetest.string_to_pos(s) or nil
end

local function set_home(id, pos)
	storage:set_string("home:" .. id, minetest.pos_to_string(vector.round(pos)))
end

local function loaded_dragons()
	local loaded = {}
	for _, ent in pairs(minetest.luaentities) do
		if ent.dragon_id and ent.object and ent.object:get_pos()
		and (ent.name == "draconis:fire_dragon" or ent.name == "draconis:ice_dragon") then
			loaded[ent.dragon_id] = ent
		end
	end
	return loaded
end

-- The saved state has no entity name, but eye colours are disjoint: ice
-- dragons have blue or purple eyes.
local function kind_of(saved, ent)
	if ent then return ent.name end
	local eye = saved.perm_data and saved.perm_data.eye_color
	return (eye == "blue" or eye == "purple")
		and "draconis:ice_dragon" or "draconis:fire_dragon"
end

-- The player's dragons, sorted by name.
local function dragons_of(name)
	local loaded = loaded_dragons()
	local list = {}
	for id, data in pairs(draconis.dragons) do
		if data.owner == name then
			local ent = loaded[id]
			local saved = (ent and minetest.deserialize(ent:staticdata()))
				or minetest.deserialize(data.staticdata or "") or {}
			local perm = saved.perm_data or {}
			table.insert(list, {
				id = id,
				data = data,
				ent = ent,
				saved = saved,
				perm = perm,
				kind = kind_of(saved, ent),
				name = perm.nametag or data.name or "Unnamed dragon",
				pos = (ent and ent.object:get_pos()) or data.last_pos,
			})
		end
	end
	table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
	return list
end

local function portrait(d)
	local def = minetest.registered_entities[d.kind]
	local textures = (d.perm.child and def.child_textures) or def.textures
	local skin = textures[d.saved.texture_no or 1] or textures[1]
	if d.perm.wing_overlay then
		skin = skin .. "^" .. d.perm.wing_overlay
	end
	local anim = def.animations and def.animations.stand
	local frames = anim and anim.range
		and (anim.range.x .. "," .. anim.range.y) or "0,0"
	return def.mesh, skin, frames
end

local function describe(d, player_pos)
	local kind = d.kind == "draconis:ice_dragon" and "Ice" or "Fire"
	local colour = (minetest.registered_entities[d.kind] and d.saved.texture_no)
		and ({
			["draconis:fire_dragon"] = {"black", "bronze", "green", "red", "gold"},
			["draconis:ice_dragon"] = {"light blue", "sapphire", "slate", "white", "silver"},
		})[d.kind][d.saved.texture_no] or ""
	local max_hp = math.ceil(300 * (d.perm.growth_scale or 1))
	local hp = math.floor(math.min(d.saved.hp or max_hp, max_hp))
	local line1 = ("%s %s dragon, %s days old, %d/%d HP")
		:format(colour, kind:lower(), d.perm.age or "?", hp, max_hp)
	local where
	if d.data.stored_in_item then
		where = "Stored in a Dragonbinder"
	elseif d.pos then
		local dist = math.floor(vector.distance(player_pos, d.pos))
		where = ("At %s, %d nodes away"):format(
			minetest.pos_to_string(vector.round(d.pos)), dist)
	else
		where = "Location unknown"
	end
	local home = get_home(d.id)
	local order = d.perm.order and (" - " .. d.perm.order) or ""
	local line2 = where .. order
	local line3 = home and ("Home: " .. minetest.pos_to_string(home)) or "No home set"
	return line1:sub(1, 1):upper() .. line1:sub(2), line2, line3
end

local function build(player)
	local name = player:get_player_name()
	local list = dragons_of(name)
	local form = {
		"label[0.4,0.5;" .. F("Your dragons") .. "]",
	}
	if #list == 0 then
		table.insert(form, "label[0.4,1.3;" .. F("You don't have any dragons yet.") .. "]")
		return table.concat(form)
	end
	local view_h = 10.9 - 1.0 - 0.3
	local content_h = #list * ROW_H
	table.insert(form, ("scroll_container[0.3,1;11.0,%s;dragon_scroll;vertical;0.2]"):format(view_h))
	local ppos = player:get_pos()
	for i, d in ipairs(list) do
		local y = (i - 1) * ROW_H
		local mesh, skin, frames = portrait(d)
		local l1, l2, l3 = describe(d, ppos)
		local available = not d.data.stored_in_item
		table.insert(form, table.concat({
			("box[0,%s;10.8,%s;#00000030]"):format(y, ROW_H - 0.15),
			("model[0.1,%s;1.8,1.8;portrait_%d;%s;%s;-10,200;false;true;%s;15]")
				:format(y + 0.05, i, mesh, F(skin), frames),
			("label[2.1,%s;%s]"):format(y + 0.3, F(d.name)),
			("label[2.1,%s;%s]"):format(y + 0.75, F(l1)),
			("label[2.1,%s;%s]"):format(y + 1.15, F(l2)),
			("label[2.1,%s;%s]"):format(y + 1.55, F(l3)),
		}))
		if available then
			table.insert(form, table.concat({
				("button[8.4,%s;2.3,0.55;come_%s;%s]"):format(y + 0.1, d.id, F("Come here")),
				("button[8.4,%s;2.3,0.55;home_%s;%s]"):format(y + 0.7, d.id, F("Go home")),
				("button[8.4,%s;2.3,0.55;sethome_%s;%s]"):format(y + 1.3, d.id, F("Set home here")),
			}))
		end
	end
	table.insert(form, "scroll_container_end[]")
	if content_h > view_h then
		table.insert(form, ("scrollbaroptions[max=%d]"):format(math.ceil((content_h - view_h) / 0.2)))
		table.insert(form, ("scrollbar[11.35,1;0.3,%s;vertical;dragon_scroll;0]"):format(view_h))
	end
	return table.concat(form)
end

-- Move a dragon to pos and give it an order, whether or not it's loaded.
local function move_dragon(d, pos, order)
	local saved = table.copy(d.saved)
	saved.perm_data = saved.perm_data or {}
	saved.perm_data.order = order
	if d.ent then
		if d.ent.rider then draconis.detach_player(d.ent, d.ent.rider) end
		if d.ent.passenger then draconis.detach_player(d.ent, d.ent.passenger) end
		d.ent.object:remove()
	elseif d.data.last_pos then
		d.data.removal_queue = d.data.removal_queue or {}
		table.insert(d.data.removal_queue, d.data.last_pos)
	end
	minetest.load_area(vector.offset(pos, -16, -16, -16), vector.offset(pos, 16, 16, 16))
	local obj = minetest.add_entity(pos, d.kind, minetest.serialize(saved))
	draconis.force_storage_save = true
	if not obj then
		minetest.log("error", "[draconis tab] failed to move " .. d.kind .. " "
			.. d.id .. "; staticdata: " .. minetest.serialize(saved))
		return false
	end
	return true
end

local function find(name, id)
	for _, d in ipairs(dragons_of(name)) do
		if d.id == id then return d end
	end
end

mcl_inventory.register_survival_inventory_tab({
	id = "draconis_dragons",
	description = "Dragons",
	item_icon = "draconis:egg_ice_sapphire",
	show_inventory = false,
	build = build,
	handle = function(player, fields)
		local name = player:get_player_name()
		for field in pairs(fields) do
			local action, id = field:match("^(%a+)_(%d+)$")
			local d = id and find(name, id)
			if d and not d.data.stored_in_item then
				local ppos = player:get_pos()
				if action == "come" then
					local dir = player:get_look_dir()
					dir.y = 0
					dir = vector.length(dir) > 0 and vector.normalize(dir) or {x = 0, y = 0, z = 1}
					local pos = vector.offset(vector.add(ppos, vector.multiply(dir, 4)), 0, 1, 0)
					if move_dragon(d, pos, "follow") then
						minetest.chat_send_player(name, d.name .. " is here.")
						minetest.log("action", ("[draconis tab] %s called %s (%s) to %s")
							:format(name, d.name, d.id, minetest.pos_to_string(vector.round(pos))))
					end
				elseif action == "home" then
					local home = get_home(d.id)
					if not home then
						minetest.chat_send_player(name, d.name .. " has no home yet. Use Set home here first.")
					elseif move_dragon(d, vector.offset(home, 0, 1, 0), "stay") then
						minetest.chat_send_player(name, d.name .. " has gone home.")
						minetest.log("action", ("[draconis tab] %s sent %s (%s) home to %s")
							:format(name, d.name, d.id, minetest.pos_to_string(home)))
					end
				elseif action == "sethome" then
					set_home(d.id, ppos)
					minetest.chat_send_player(name, d.name .. "'s home is now "
						.. minetest.pos_to_string(vector.round(ppos)) .. ".")
				end
				-- Rebuild once the moved dragon has activated.
				minetest.after(0.2, function()
					if player:is_player() then mcl_inventory.update_inventory(player) end
				end)
				return
			end
		end
	end,
})
