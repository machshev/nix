-- Admin commands to bring back a dead dragon whose body hasn't been looted.
-- A dead Draconis dragon lies on the ground, with all its data (owner, name,
-- colours, age), until someone right-clicks it for drops, which removes it.
--
-- /dragon_bodies         list dead dragons and wyverns within RANGE of you
-- /revive_dragon [name]  revive the nearest owned body (or the one with that
--                        name) at full health
--
-- Stand near the body so its mapblock is loaded.
--
-- /recreate_dragon <fire|ice> <owner> <age> <colour> <name> [id]
--                        make a new owned dragon next to you, for one whose
--                        body is gone. Eyes and wing markings are random.
--                        Pass the old dragon id to keep its bond.
-- /dragon_colour <name> <colour>
--                        recolour a named dragon near you

local RANGE = 128

local function bodies(pos)
	local found = {}
	for _, ent in pairs(minetest.luaentities) do
		local obj_pos = ent.object and ent.object:get_pos()
		if obj_pos
		and ent.name and ent.name:match("^draconis:")
		and ent.hp and ent.hp <= 0
		and vector.distance(pos, obj_pos) <= RANGE then
			table.insert(found, {
				ent = ent,
				pos = obj_pos,
				dist = vector.distance(pos, obj_pos),
			})
		end
	end
	table.sort(found, function(a, b) return a.dist < b.dist end)
	return found
end

local function describe(b)
	local ent = b.ent
	return ("%s %q owned by %s at %s, %d nodes away"):format(
		ent.name, ent.nametag or "unnamed", ent.owner or "nobody",
		minetest.pos_to_string(vector.round(b.pos)), b.dist)
end

minetest.register_chatcommand("dragon_bodies", {
	description = "List dead dragons near you that can be revived",
	privs = {server = true},
	func = function(name)
		local player = minetest.get_player_by_name(name)
		if not player then return false, "Must be in game." end
		local found = bodies(player:get_pos())
		if #found == 0 then
			return true, ("No dragon bodies within %d nodes."):format(RANGE)
		end
		local lines = {}
		for _, b in ipairs(found) do
			table.insert(lines, describe(b))
		end
		return true, table.concat(lines, "\n")
	end,
})

minetest.register_chatcommand("revive_dragon", {
	params = "[name]",
	description = "Revive the nearest owned dragon body, or the one with this name",
	privs = {server = true},
	func = function(name, param)
		local player = minetest.get_player_by_name(name)
		if not player then return false, "Must be in game." end
		param = param:trim()
		local target
		for _, b in ipairs(bodies(player:get_pos())) do
			if (param == "" and b.ent.owner)
			or (param ~= "" and b.ent.nametag
				and b.ent.nametag:lower() == param:lower()) then
				target = b
				break
			end
		end
		if not target then
			return false, "No matching dragon body found; try /dragon_bodies."
		end

		local ent = target.ent
		local data = minetest.deserialize(ent:staticdata())
		if not data then return false, "Couldn't read the dragon's data." end
		data.hp = math.ceil((ent.max_health or 10) * (ent.growth_scale or 1))
		if data.perm_data then
			-- Loot rolled on the first right-click of the body.
			data.perm_data.drop_queue = nil
		end

		local desc = describe(target)
		local pos = vector.offset(target.pos, 0, 0.5, 0)
		local yaw = ent.object:get_yaw()
		local entity_name = ent.name
		ent.object:remove()
		local obj = minetest.add_entity(pos, entity_name, minetest.serialize(data))
		if not obj then
			minetest.log("error", "[draconis revive] failed to re-add "
				.. entity_name .. " with " .. minetest.serialize(data))
			return false, "Failed to respawn the dragon; its data is in the server log."
		end
		obj:set_yaw(yaw)
		minetest.log("action", ("[draconis revive] %s revived %s"):format(name, desc))
		return true, "Revived " .. desc .. "."
	end,
})

local colours = {
	fire = {"black", "bronze", "green", "red", "gold"},
	ice = {"light_blue", "sapphire", "slate", "white", "silver"},
}

-- Hatched dragons start around 0.02 and grow 0.0099 per day of age, up to
-- day 150 (see increase_age in api/api.lua).
local function growth_for(age)
	local stage = age <= 25 and 1 or age <= 50 and 2 or age <= 75 and 3 or 4
	return 0.02 + 0.0099 * math.min(age, 150), stage
end

function draconis.recreate_dragon(pos, kind, owner, age, colour, nametag, id)
	local texture_no = table.indexof(colours[kind] or {}, colour)
	if texture_no < 1 then
		return nil, "Colour must be one of: " .. table.concat(colours[kind] or {}, ", ")
	end
	if id and draconis.dragons[id] then
		return nil, "Dragon id " .. id .. " belongs to a living dragon."
	end
	local name = "draconis:" .. kind .. "_dragon"
	local obj = minetest.add_entity(pos, name)
	local ent = obj and obj:get_luaentity()
	if not ent then return nil, "Couldn't spawn the dragon." end

	local scale, stage = growth_for(age)
	local generated_id = ent.dragon_id
	ent:memorize("owner", owner)
	ent:memorize("nametag", nametag)
	ent:memorize("age", age)
	ent:memorize("growth_scale", scale)
	ent:memorize("growth_stage", stage)
	ent:memorize("child", age <= 25 or nil)
	ent:memorize("order", "stay")
	ent:memorize("fly_allowed", true)
	ent:memorize("is_landed", true)
	if id then ent:memorize("dragon_id", id) end

	local data = minetest.deserialize(ent:staticdata())
	data.hp = math.ceil((ent.max_health or 10) * scale)
	data.texture_no = texture_no
	obj:remove()
	draconis.dragons[generated_id] = nil

	obj = minetest.add_entity(pos, name, minetest.serialize(data))
	if not obj then
		minetest.log("error", "[draconis revive] failed to recreate " .. name
			.. " with " .. minetest.serialize(data))
		return nil, "Failed to spawn the dragon; its data is in the server log."
	end
	return obj
end

minetest.register_chatcommand("recreate_dragon", {
	params = "<fire|ice> <owner> <age> <colour> <name> [id]",
	description = "Make a new owned dragon next to you, to replace a lost one",
	privs = {server = true},
	func = function(name, param)
		local player = minetest.get_player_by_name(name)
		if not player then return false, "Must be in game." end
		local kind, owner, age, colour, nametag, id =
			param:match("^(%a+)%s+(%S+)%s+(%d+)%s+(%S+)%s+(%S+)%s*(%d*)$")
		if not kind or not colours[kind] then
			return false, "Usage: /recreate_dragon <fire|ice> <owner> <age> <colour> <name> [id]"
		end
		if id == "" then id = nil end
		local pos = vector.add(player:get_pos(),
			vector.multiply(player:get_look_dir(), 6))
		pos.y = player:get_pos().y + 1
		local obj, err = draconis.recreate_dragon(pos, kind, owner,
			tonumber(age), colour, nametag, id)
		if not obj then return false, err end
		local ent = obj:get_luaentity()
		minetest.log("action", ("[draconis revive] %s recreated %s %q (id %s, age %s, %s) for %s at %s")
			:format(name, kind, nametag, ent.dragon_id, age, colour, owner,
				minetest.pos_to_string(vector.round(pos))))
		return true, ("Recreated %s, a %s %s dragon aged %s for %s (id %s).")
			:format(nametag, colour, kind, age, owner, ent.dragon_id)
	end,
})

minetest.register_chatcommand("dragon_colour", {
	params = "<name> <colour>",
	description = "Change the colour of a named dragon near you",
	privs = {server = true},
	func = function(name, param)
		local player = minetest.get_player_by_name(name)
		if not player then return false, "Must be in game." end
		local nametag, colour = param:match("^(%S+)%s+(%S+)$")
		if not nametag then return false, "Usage: /dragon_colour <name> <colour>" end
		local pos = player:get_pos()
		for _, ent in pairs(minetest.luaentities) do
			local obj_pos = ent.object and ent.object:get_pos()
			if obj_pos
			and (ent.name == "draconis:fire_dragon" or ent.name == "draconis:ice_dragon")
			and ent.nametag and ent.nametag:lower() == nametag:lower()
			and ent.hp and ent.hp > 0
			and vector.distance(pos, obj_pos) <= RANGE then
				local kind = ent.name:match("^draconis:(%a+)_dragon$")
				local texture_no = table.indexof(colours[kind], colour)
				if texture_no < 1 then
					return false, "Colour must be one of: " .. table.concat(colours[kind], ", ")
				end
				if ent.rider or ent.passenger then
					return false, "Get off " .. ent.nametag .. " first."
				end
				local data = minetest.deserialize(ent:staticdata())
				data.texture_no = texture_no
				local yaw = ent.object:get_yaw()
				local entity_name = ent.name
				ent.object:remove()
				local obj = minetest.add_entity(obj_pos, entity_name, minetest.serialize(data))
				if not obj then
					minetest.log("error", "[draconis revive] failed to recolour "
						.. entity_name .. " with " .. minetest.serialize(data))
					return false, "Failed to respawn the dragon; its data is in the server log."
				end
				obj:set_yaw(yaw)
				minetest.log("action", ("[draconis revive] %s made %s %s"):format(name, ent.nametag, colour))
				return true, ("%s is now %s."):format(ent.nametag, colour)
			end
		end
		return false, ("No living dragon called %s within %d nodes."):format(nametag, RANGE)
	end,
})
