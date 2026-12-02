-- When a player dies, every loaded dragon they own switches to follow mode and
-- flies back to them. The follow behaviour targets the player's ObjectRef,
-- which survives respawning, so the dragon heads for the respawn point.
--
-- Once the owner respawns far away the dragon's mapblock leaves the active
-- area and the dragon would freeze mid-flight, so blocks under (and ahead of)
-- each returning dragon are transiently forceloaded until it arrives.

local ARRIVED_DIST = 32 -- within the owner's own active area
local TIMEOUT = 300 -- seconds before giving up on a returning dragon
local UPDATE_INTERVAL = 0.2

-- [ObjectRef] = {owner = name, started = gametime, blocks = {[hash] = pos}}
local returning = {}

local function block_origin(pos)
	return vector.multiply(vector.floor(vector.divide(pos, 16)), 16)
end

local function release(data)
	for _, pos in pairs(data.blocks) do
		minetest.forceload_free_block(pos, true)
	end
	data.blocks = {}
end

local function stop(obj)
	local data = returning[obj]
	if data then
		release(data)
		returning[obj] = nil
	end
end

minetest.register_on_dieplayer(function(player)
	local name = player:get_player_name()
	local count = 0
	for _, ent in pairs(minetest.luaentities) do
		if ent.name and ent.name:match("^draconis:")
		and ent.owner == name
		and ent.memorize then
			ent.order = ent:memorize("order", "follow")
			if not returning[ent.object] then
				returning[ent.object] = {owner = name, started = minetest.get_gametime(), blocks = {}}
			end
			count = count + 1
		end
	end
	if count > 0 then
		minetest.chat_send_player(name, count == 1
			and "Your dragon is flying back to you."
			or count .. " of your dragons are flying back to you.")
	end
end)

local timer = 0
minetest.register_globalstep(function(dtime)
	timer = timer + dtime
	if timer < UPDATE_INTERVAL then return end
	timer = 0
	local now = minetest.get_gametime()
	for obj, data in pairs(returning) do
		local ent = obj:get_luaentity()
		local pos = obj:get_pos()
		local owner = minetest.get_player_by_name(data.owner)
		local owner_pos = owner and owner:get_pos()
		if not ent or not pos or not owner_pos
		or ent.order ~= "follow"
		or now - data.started > TIMEOUT
		or vector.distance(pos, owner_pos) < ARRIVED_DIST then
			stop(obj)
		else
			-- Keep the current block and the one ahead towards the owner
			-- active so the dragon isn't deactivated between updates.
			local ahead = vector.add(pos, vector.multiply(vector.direction(pos, owner_pos), 16))
			local wanted = {}
			for _, p in ipairs({block_origin(pos), block_origin(ahead)}) do
				wanted[minetest.hash_node_position(p)] = p
			end
			for hash, p in pairs(data.blocks) do
				if not wanted[hash] then
					minetest.forceload_free_block(p, true)
					data.blocks[hash] = nil
				end
			end
			for hash, p in pairs(wanted) do
				if not data.blocks[hash] and minetest.forceload_block(p, true) then
					data.blocks[hash] = p
				end
			end
		end
	end
end)

-- /recall_dragons teleports all of the caller's dragons to them, like using a
-- linked Dragonbinder but without needing one (e.g. after losing it on death).
-- Unloaded dragons are respawned from their saved state and their old copy is
-- queued for removal when its block next loads, as the Dragonbinder does.
minetest.register_chatcommand("recall_dragons", {
	description = "Teleport all of your dragons to you",
	func = function(name)
		local player = minetest.get_player_by_name(name)
		if not player then return false, "You must be online." end
		local pos = player:get_pos()
		local loaded = {}
		for _, ent in pairs(minetest.luaentities) do
			if ent.dragon_id then loaded[ent.dragon_id] = ent end
		end
		local count = 0
		for id, data in pairs(draconis.dragons) do
			if data.owner == name and not data.stored_in_item then
				local ent = loaded[id]
				if ent then
					ent.object:set_pos(pos)
					count = count + 1
				elseif data.staticdata and data.last_pos then
					-- The saved state has no entity name, but eye colours are
					-- disjoint: ice dragons have blue or purple eyes.
					local saved = minetest.deserialize(data.staticdata) or {}
					local eye = saved.perm_data and saved.perm_data.eye_color
					local mob = (eye == "blue" or eye == "purple")
						and "draconis:ice_dragon" or "draconis:fire_dragon"
					data.removal_queue = data.removal_queue or {}
					table.insert(data.removal_queue, data.last_pos)
					if minetest.add_entity(pos, mob, data.staticdata) then
						count = count + 1
					end
				end
			end
		end
		draconis.force_storage_save = true
		if count == 0 then return false, "You have no dragons to recall." end
		return true, "Recalled " .. count .. " dragon(s)."
	end,
})
