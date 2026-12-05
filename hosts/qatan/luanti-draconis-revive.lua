-- Admin commands to bring back a dead dragon whose body hasn't been looted.
-- A dead Draconis dragon lies on the ground, with all its data (owner, name,
-- colours, age), until someone right-clicks it for drops, which removes it.
--
-- /dragon_bodies         list dead dragons and wyverns within RANGE of you
-- /revive_dragon [name]  revive the nearest owned body (or the one with that
--                        name) at full health
--
-- Stand near the body so its mapblock is loaded.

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
