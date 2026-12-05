-- Owned dragons and wyverns respawn like players instead of dying: at full
-- health, keeping everything else (name, owner, colours, age, orders), in the
-- sky above their owner's bed, or above world spawn if there's no bed or the
-- owner is offline. Wild ones still die and leave a body to loot.

-- Respawn in open sky above the bed: beds are often indoors or underground.
local SKY = 24 -- nodes of air above a spot for it to count as open sky
local ABOVE = 8 -- how far above the ground to put the dragon
local SEARCH_UP = 160

local function is_air(pos)
	local node = minetest.get_node_or_nil(pos)
	return node and node.name == "air"
end

-- Lowest spot above pos with SKY nodes of air over it, raised by ABOVE.
-- Cave pockets and rooms are too short to qualify.
local function sky_above(pos)
	pos = vector.round(pos)
	local run = 0
	for dy = 1, SEARCH_UP + SKY do
		if is_air(vector.offset(pos, 0, dy, 0)) then
			run = run + 1
			if run >= SKY then
				return vector.offset(pos, 0, dy - SKY + 1 + ABOVE, 0)
			end
		else
			run = 0
		end
	end
	return vector.offset(pos, 0, 40, 0)
end

local function spawn_pos_for(owner)
	local player = minetest.get_player_by_name(owner)
	if minetest.global_exists("mcl_spawn") then
		return (mcl_spawn.get_bed_spawn_pos(player)), player
	end
	return player and player:get_pos(), player
end

local function respawn(self)
	local name = self.name
	local data = minetest.deserialize(self:staticdata())
	if not data then return false end
	data.hp = math.ceil((self.max_health or 10) * (self.growth_scale or 1))
	if data.perm_data then
		data.perm_data.drop_queue = nil
		-- Arrive flying, rather than dropping out of the sky.
		data.perm_data.is_landed = false
	end

	local death_pos = self.object:get_pos()
	local target, player = spawn_pos_for(self.owner)
	target = target or death_pos
	minetest.load_area(vector.offset(target, -16, -16, -16),
		vector.offset(target, 16, SEARCH_UP + SKY + 16, 16))
	local pos = sky_above(target)

	if self.rider then draconis.detach_player(self, self.rider) end
	if self.passenger then draconis.detach_player(self, self.passenger) end

	local staticdata = minetest.serialize(data)
	self.object:remove()
	local obj = minetest.add_entity(pos, name, staticdata)
		or minetest.add_entity(death_pos, name, staticdata)
	if not obj then
		minetest.log("error", "[draconis respawn] failed to respawn " .. name
			.. " owned by " .. self.owner .. "; staticdata: " .. staticdata)
		return true
	end
	local label = self.nametag and self.nametag ~= "" and self.nametag
		or ("Your " .. (minetest.registered_entities[name].description or "dragon"))
	minetest.log("action", ("[draconis respawn] %s (%s, owner %s) died at %s, respawned at %s")
		:format(name, self.nametag or "unnamed", self.owner,
			minetest.pos_to_string(vector.round(death_pos)),
			minetest.pos_to_string(vector.round(obj:get_pos()))))
	if player then
		minetest.chat_send_player(self.owner,
			label .. " was knocked out and has returned to your spawn point.")
	end
	return true
end

minetest.register_on_mods_loaded(function()
	for _, name in ipairs({"draconis:fire_dragon", "draconis:ice_dragon", "draconis:jungle_wyvern"}) do
		local def = minetest.registered_entities[name]
		if def and def.death_func then
			local death_func = def.death_func
			def.death_func = function(self, ...)
				if self.owner and self.owner ~= "" and respawn(self) then
					return
				end
				return death_func(self, ...)
			end
		end
	end
end)
