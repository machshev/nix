-- A "World settings" tab in the survival inventory, for players with the
-- server privilege, to switch world rules on and off without commands.
-- Changes take effect at once, are announced in chat, and are kept in mod
-- storage, so they survive restarts.
--
--   Fall damage      off: falling never hurts players
--   Keep inventory   on: players keep items and XP when they die
--                    (Mineclonia's mcl_keepInventory, read at each death)
--   Mob damage       off: mobs (Mineclonia mobs, dragons, wyverns) can't
--                    hurt players, including their arrows and fireballs
--
-- It also raises the stack size of everything that stacks to 64 to 256.
-- That can't be a toggle: item definitions are fixed once the server has
-- started.

local F = minetest.formspec_escape
local storage = minetest.get_mod_storage()

local STACK_MAX = 256

local settings = {
	{
		key = "fall_damage",
		label = "Fall damage",
		help = "Players are hurt by falling.",
		default = true,
	},
	{
		key = "keep_inventory",
		label = "Keep inventory",
		help = "Players keep their items and XP when they die.",
		default = minetest.settings:get_bool("mcl_keepInventory", false),
		apply = function(on)
			minetest.settings:set_bool("mcl_keepInventory", on)
		end,
	},
	{
		key = "mob_damage",
		label = "Mob damage",
		help = "Mobs, dragons and wyverns can hurt players.",
		default = true,
	},
}

local by_key = {}
for _, s in ipairs(settings) do
	by_key[s.key] = s
end

local function get(key)
	local v = storage:get_string(key)
	if v == "" then
		return by_key[key].default
	end
	return v == "true"
end

local function set(key, on)
	storage:set_string(key, tostring(on))
	local s = by_key[key]
	if s.apply then s.apply(on) end
end

for _, s in ipairs(settings) do
	if s.apply then s.apply(get(s.key)) end
end

local function is_admin(player)
	return minetest.check_player_privs(player, {server = true})
end

-- The damage rules. Modifiers see every hit on a player, whatever the path.
local function is_mob(obj)
	if not obj or obj:is_player() then return false end
	local ent = obj:get_luaentity()
	return ent and (ent.is_mob or ent._creatura_mob) or false
end

mcl_damage.register_modifier(function(obj, damage, reason)
	if not obj:is_player() then return damage end
	if reason.type == "fall" and not get("fall_damage") then
		return 0
	end
	if not get("mob_damage") and (is_mob(reason.source) or is_mob(reason.direct)) then
		return 0
	end
	return damage
end, -2000)

minetest.register_on_mods_loaded(function()
	for name, def in pairs(minetest.registered_items) do
		if def.stack_max == 64 then
			minetest.override_item(name, {stack_max = STACK_MAX})
		end
	end
end)

-- The tab.
local ROW_H = 1.3

local function build(player)
	local form = {
		"label[0.4,0.5;" .. F("World settings (admins only)") .. "]",
	}
	for i, s in ipairs(settings) do
		local y = 1 + (i - 1) * ROW_H
		local on = get(s.key)
		table.insert(form, table.concat({
			("box[0.3,%s;11.1,%s;#00000030]"):format(y, ROW_H - 0.15),
			("label[0.5,%s;%s]"):format(y + 0.35, F(s.label)),
			("label[0.5,%s;%s]"):format(y + 0.8, F(s.help)),
			("style[toggle_%s;bgcolor=%s]"):format(s.key, on and "#3a9a3a" or "#9a3a3a"),
			("button[9.0,%s;2.2,0.7;toggle_%s;%s]"):format(y + 0.22, s.key, on and "On" or "Off"),
		}))
	end
	local y = 1 + #settings * ROW_H + 0.2
	table.insert(form, ("label[0.5,%s;%s]"):format(y,
		F("Items that stacked to 64 now stack to " .. STACK_MAX .. ".")))
	return table.concat(form)
end

mcl_inventory.register_survival_inventory_tab({
	id = "world_settings",
	description = "World settings",
	item_icon = "mcl_commandblock:commandblock_off",
	show_inventory = false,
	access = is_admin,
	build = build,
	handle = function(player, fields)
		if not is_admin(player) then return end
		local name = player:get_player_name()
		for field in pairs(fields) do
			local key = field:match("^toggle_(.+)$")
			local s = key and by_key[key]
			if s then
				local on = not get(key)
				set(key, on)
				minetest.log("action", ("[world_settings] %s turned %s %s")
					:format(name, s.label, on and "on" or "off"))
				minetest.chat_send_all(("%s turned %s %s.")
					:format(name, s.label:lower(), on and "on" or "off"))
				mcl_inventory.update_inventory(player)
				return
			end
		end
	end,
})
