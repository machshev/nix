-- Players take no fall damage from the fall that follows getting off (or
-- being thrown off) a dragon or wyvern. Immunity covers the first landing
-- within FALL_GRACE seconds of dismounting.

local FALL_GRACE = 15 -- seconds; a fall from 300 nodes takes about 8

-- [player name] = gametime of dismount
local dismounted = {}

local detach_player = draconis.detach_player
function draconis.detach_player(self, player, ...)
	if player and player.is_player and player:is_player() then
		dismounted[player:get_player_name()] = minetest.get_gametime()
	end
	return detach_player(self, player, ...)
end

if minetest.global_exists("mcl_damage") then
	mcl_damage.register_modifier(function(obj, damage, reason)
		if reason.type ~= "fall" or not obj:is_player() then return end
		local name = obj:get_player_name()
		local t = dismounted[name]
		if not t then return end
		dismounted[name] = nil
		if minetest.get_gametime() - t <= FALL_GRACE then
			return 0
		end
	end)
end

minetest.register_on_leaveplayer(function(player)
	dismounted[player:get_player_name()] = nil
end)
