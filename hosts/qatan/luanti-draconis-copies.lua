-- One dragon, one copy.
--
-- Moving an unloaded dragon means spawning a new copy from its saved state;
-- the old copy is still stored in its mapblock. Draconis queues the old
-- copy's last known position and removes a copy that activates exactly
-- there, but a copy saved anywhere else survives, and a new copy spawned on
-- a queued spot (e.g. sending a dragon home twice) removes itself instead.
-- Either way dragons got duplicated.
--
-- Instead every copy carries a token in its perm_data, and mod storage holds
-- the token of the current copy. Spawning a copy through
-- draconis.spawn_dragon_copy issues a new token and removes any loaded older
-- copy; older copies still stored in the map remove themselves when they
-- next activate. Dragons that have never been moved this way have no token
-- yet: at startup each owned one is respawned from its latest saved state,
-- which clears out any duplicates it already has.

local storage = minetest.get_mod_storage()
local DRAGONS = {"draconis:fire_dragon", "draconis:ice_dragon"}

local function token_of(id)
	return storage:get_string("copy:" .. id)
end

-- The saved state has no entity name, but eye colours are disjoint: ice
-- dragons have blue or purple eyes.
function draconis.dragon_kind(saved)
	local eye = saved and saved.perm_data and saved.perm_data.eye_color
	return (eye == "blue" or eye == "purple")
		and "draconis:ice_dragon" or "draconis:fire_dragon"
end

local function discard(ent)
	if ent.rider then draconis.detach_player(ent, ent.rider) end
	if ent.passenger then draconis.detach_player(ent, ent.passenger) end
	ent._stale_copy = true
	ent.object:remove()
end

-- Spawn dragon id at pos from saved (staticdata, as a table or string) and
-- make it the only valid copy. Returns the new object, or nil if it couldn't
-- be spawned, in which case the existing copy stays valid.
function draconis.spawn_dragon_copy(id, kind, pos, saved)
	if type(saved) == "string" then
		saved = minetest.deserialize(saved)
	end
	saved = table.copy(saved or {})
	saved.perm_data = saved.perm_data or {}
	saved.perm_data.dragon_id = saved.perm_data.dragon_id or id
	local previous = token_of(id)
	local token = ("%d-%d"):format(os.time(), math.random(1, 2^30))
	saved.perm_data.copy_token = token
	storage:set_string("copy:" .. id, token)
	if draconis.dragons[id] then
		draconis.dragons[id].removal_queue = {}
	end
	minetest.load_area(vector.offset(pos, -16, -16, -16), vector.offset(pos, 16, 16, 16))
	local obj = minetest.add_entity(pos, kind, minetest.serialize(saved))
	if not obj then
		storage:set_string("copy:" .. id, previous)
		return nil
	end
	for _, ent in pairs(minetest.luaentities) do
		if ent.dragon_id == id and ent.object ~= obj then
			discard(ent)
		end
	end
	draconis.force_storage_save = true
	return obj
end

for _, name in ipairs(DRAGONS) do
	local def = minetest.registered_entities[name]
	local on_activate, on_deactivate = def.on_activate, def.on_deactivate
	def.on_activate = function(self, staticdata, dtime)
		local saved = minetest.deserialize(staticdata or "")
		local perm = type(saved) == "table" and saved.perm_data
		local id = perm and perm.dragon_id
		if id then
			local want = token_of(id)
			if want ~= "" and perm.copy_token ~= want then
				minetest.log("action", ("[draconis] removed stale copy of %s (%s) at %s")
					:format(perm.nametag or "dragon", id,
						minetest.pos_to_string(vector.round(self.object:get_pos()))))
				self._stale_copy = true
				self.object:remove()
				return
			end
		end
		return on_activate(self, staticdata, dtime)
	end
	-- A stale copy must not touch the registry or the owner's bonded list,
	-- which belong to the current copy.
	def.on_deactivate = function(self, removal)
		if self._stale_copy then return end
		return on_deactivate(self, removal)
	end
end

-- Stale copies only remove themselves once their mapblock becomes active.
-- To clear them out without anyone going there, list their mapblocks (block
-- coordinates "x y z", one per line) in <world>/dragon_stale_blocks.txt: at
-- startup those blocks are forceloaded for a minute and the file is renamed
-- to .done.
local STALE_LIST = minetest.get_worldpath() .. "/dragon_stale_blocks.txt"
minetest.after(2, function()
	local f = io.open(STALE_LIST)
	if not f then return end
	local blocks = {}
	for line in f:lines() do
		local x, y, z = line:match("^%s*(%-?%d+)%s+(%-?%d+)%s+(%-?%d+)%s*$")
		if x then
			local pos = vector.new(tonumber(x) * 16, tonumber(y) * 16, tonumber(z) * 16)
			if minetest.forceload_block(pos, true) then
				table.insert(blocks, pos)
			end
		end
	end
	f:close()
	os.rename(STALE_LIST, STALE_LIST .. ".done")
	minetest.log("action", ("[draconis] forceloading %d mapblocks to clear stale dragon copies")
		:format(#blocks))
	minetest.after(60, function()
		for _, pos in ipairs(blocks) do
			minetest.forceload_free_block(pos, true)
		end
	end)
end)

-- Give every owned dragon in the world a token, respawning it from its
-- latest saved state where it was last seen. Dragons in a Dragonbinder are
-- left alone: releasing one spawns it from the item.
minetest.after(1, function()
	for id, data in pairs(draconis.dragons) do
		if data.owner and not data.stored_in_item
		and data.staticdata and data.last_pos
		and token_of(id) == "" then
			local saved = minetest.deserialize(data.staticdata)
			if saved then
				local kind = draconis.dragon_kind(saved)
				if draconis.spawn_dragon_copy(id, kind, data.last_pos, saved) then
					minetest.log("action", ("[draconis] gave %s (%s) of %s a copy token at %s")
						:format(data.name or "dragon", id, data.owner,
							minetest.pos_to_string(vector.round(data.last_pos))))
				else
					minetest.log("error", "[draconis] couldn't respawn dragon " .. id)
				end
			end
		end
	end
end)
