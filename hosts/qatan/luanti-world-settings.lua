-- A "World settings" tab in the survival inventory, for players with the
-- server privilege, to change world rules and weather without commands.
-- Rules and weather take effect at once. The stack limit applies on restart.
--
-- World rules:
--   Fall damage      off: falling never hurts players
--   Keep inventory   on: players keep items and XP when they die
--                    (Mineclonia's mcl_keepInventory, read at each death)
--   Mob damage       off: mobs (Mineclonia mobs, dragons, wyverns) can't
--                    hurt players, including their arrows and fireballs
--
-- Weather (Mineclonia has clear, rain, which falls as snow in cold biomes,
-- and thunderstorms):
--   Weather changes  off: the current weather stays until changed here
--                    (Mineclonia's mcl_doWeatherCycle, read at each change)
--   Rain             off: never rains or snows
--   Snow             off: cold places get rain instead of snow, and snow
--                    no longer piles up
--   Thunderstorms    off: no thunderstorms; rain instead, or clear skies
--                    if rain is off too
--   Buttons to switch to any enabled weather straight away.
--
-- Only items normally stacking to 64 use the configurable limit.

local F = minetest.formspec_escape
local storage = minetest.get_mod_storage()

local function stack_limit(value)
	local n = value and value:match("^%d+$") and tonumber(value)
	if n and n >= 1 and n <= 65535 then return n end
end

-- Item definitions are sent to clients at connection time. Keep the live
-- limit fixed until restart so all clients agree with the server.
local active_limit = stack_limit(storage:get_string("stack_max")) or 256
local saved_limit = active_limit

local fix_weather -- defined below

local sections = {
	{
		title = "World rules",
		settings = {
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
		},
	},
	{
		title = "Weather",
		settings = {
			{
				key = "weather_cycle",
				label = "Weather changes",
				help = "The weather changes by itself every 10 minutes or more.",
				default = minetest.settings:get_bool("mcl_doWeatherCycle", true),
				apply = function(on)
					minetest.settings:set_bool("mcl_doWeatherCycle", on)
				end,
			},
			{
				key = "rain",
				label = "Rain",
				help = "It can rain.",
				default = true,
				apply = function() fix_weather() end,
			},
			{
				key = "snow",
				label = "Snow",
				help = "Rain falls as snow in cold places and piles up.",
				default = true,
				apply = function(on)
					-- Drop snowflakes and the snow sky now; rain takes over
					-- at the next weather step.
					if not on and mcl_weather.snow then
						mcl_weather.snow.clear()
					end
				end,
			},
			{
				key = "thunder",
				label = "Thunderstorms",
				help = "Rain can turn into a thunderstorm, with lightning.",
				default = true,
				apply = function() fix_weather() end,
			},
		},
	},
}

local by_key = {}
for _, sec in ipairs(sections) do
	for _, s in ipairs(sec.settings) do
		by_key[s.key] = s
	end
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

local function is_admin(player)
	return minetest.check_player_privs(player, {server = true})
end

-- Damage. Modifiers see every hit on a player, whatever the path.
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

-- Weather. Every change goes through mcl_weather.change_weather, so a
-- disabled weather is swapped for the nearest enabled one there.
local weather_names = {none = "clear", rain = "rain", thunder = "thunderstorm"}

local function allowed_weather(w)
	if w == "thunder" and not get("thunder") then
		w = "rain"
	end
	if w == "rain" and not get("rain") then
		w = "none"
	end
	return w
end

local change_weather = mcl_weather.change_weather
function mcl_weather.change_weather(new_weather, explicit_end_time, changer_name)
	return change_weather(allowed_weather(new_weather), explicit_end_time, changer_name)
end

-- Everything snowy (snowflakes, snow piling up, powder snow in cauldrons)
-- asks mcl_weather.has_snow; with snow off, cold places get rain instead.
local has_snow = mcl_weather.has_snow
function mcl_weather.has_snow(pos)
	return get("snow") and has_snow(pos)
end

-- Leave a weather that was just disabled.
function fix_weather()
	local now = mcl_weather.state
	if allowed_weather(now) ~= now then
		mcl_weather.change_weather(now, nil, "world_settings")
	end
end

for _, s in pairs(by_key) do
	if s.apply then s.apply(get(s.key)) end
end

-- Stack sizes.
minetest.register_on_mods_loaded(function()
	for name, def in pairs(minetest.registered_items) do
		if def.stack_max == 64 then
			minetest.override_item(name, {stack_max = active_limit})
		end
	end
end)

-- The tab.
local ROW_H = 0.95

local function setting_row(s, y)
	local on = get(s.key)
	return table.concat({
		("box[0.3,%s;11.1,%s;#00000030]"):format(y, ROW_H - 0.1),
		("label[0.5,%s;%s]"):format(y + 0.28, F(s.label)),
		("label[0.5,%s;%s]"):format(y + 0.68, F(s.help)),
		("style[toggle_%s;bgcolor=%s]"):format(s.key, on and "#3a9a3a" or "#9a3a3a"),
		("button[9.0,%s;2.2,0.6;toggle_%s;%s]"):format(y + 0.15, s.key, on and "On" or "Off"),
	})
end

local function weather_status()
	local now = weather_names[mcl_weather.state] or mcl_weather.state
	local text = "Now: " .. now:sub(1, 1):upper() .. now:sub(2)
	if not get("weather_cycle") then
		return text .. ", until changed here"
	end
	local left = (mcl_weather.end_time or 0) - minetest.get_gametime()
	if left > 0 then
		return text .. (", changes in about %d min"):format(math.max(1, math.floor(left / 60 + 0.5)))
	end
	return text
end

-- qatan's minetest-server unit uses Restart=always, so a graceful exit
-- saves the world and starts a fresh game process.
local restart_form = "world_settings:restart"
local confirmations = {}
local restarting_until = 0

local function ask_restart(name)
	confirmations[name] = minetest.get_gametime() + 30
	minetest.show_formspec(name, restart_form, table.concat({
		"formspec_version[4]size[10,4]",
		"label[0.5,0.6;Restart the game server?]",
		"label[0.5,1.3;All players will disconnect in 10 seconds.]",
		("label[0.5,2;Saved stack limit after restart: %d]"):format(saved_limit),
		"button_exit[0.5,2.8;3,0.8;cancel;Cancel]",
		"style[confirm;bgcolor=#9a3a3a]",
		"button_exit[6,2.8;3.5,0.8;confirm;Restart server]",
	}))
end

minetest.register_on_leaveplayer(function(player)
	confirmations[player:get_player_name()] = nil
end)

minetest.register_on_player_receive_fields(function(player, formname, fields)
	if formname ~= restart_form then return end
	local name = player:get_player_name()
	local expires = confirmations[name]
	confirmations[name] = nil
	if not fields.confirm or not expires or not is_admin(player) then return true end
	local now = minetest.get_gametime()
	if now >= expires then
		minetest.chat_send_player(name, "Restart confirmation expired. Open World settings to try again.")
	elseif now < restarting_until then
		minetest.chat_send_player(name, "The server is already restarting.")
	else
		restarting_until = now + 10
		minetest.log("action", "[world_settings] " .. name .. " requested a server restart")
		minetest.chat_send_all(name .. " is restarting the game server in 10 seconds.")
		minetest.request_shutdown("Server restarting. Reconnect in a few seconds.", true, 10)
	end
	return true
end)

local function build(player)
	local form = {}
	local y = 0.5
	for _, sec in ipairs(sections) do
		table.insert(form, ("label[0.4,%s;%s]"):format(y, F(sec.title)))
		y = y + 0.4
		for _, s in ipairs(sec.settings) do
			table.insert(form, setting_row(s, y))
			y = y + ROW_H
		end
		y = y + 0.4
	end
	-- Weather jump buttons, for enabled weathers only.
	y = y - 0.2
	table.insert(form, ("label[0.5,%s;%s]"):format(y, F(weather_status())))
	y = y + 0.4
	local x = 0.5
	for _, w in ipairs({"none", "rain", "thunder"}) do
		if allowed_weather(w) == w then
			local label = weather_names[w]
			table.insert(form, ("button[%s,%s;2.4,0.65;weather_%s;%s]")
				:format(x, y, w, F(label:sub(1, 1):upper() .. label:sub(2))))
			x = x + 2.6
		end
	end
	table.insert(form, ("button[8.2,%s;3,0.65;restart_server;Restart server...]"):format(y))
	y = y + 0.9
	table.insert(form, ("label[0.5,%s;Max stack size (normally 64)]"):format(y + 0.15))
	table.insert(form, ("label[0.5,%s;Active %d. After restart %d.]"):format(y + 0.57, active_limit, saved_limit))
	table.insert(form, ("field[7.0,%s;1.8,0.7;stack_max;;%d]"):format(y, saved_limit))
	table.insert(form, "field_close_on_enter[stack_max;false]")
	table.insert(form, ("button[9.0,%s;2.2,0.7;save_stack_max;Save]"):format(y))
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
		if fields.restart_server then
			ask_restart(name)
			return
		end
		if fields.save_stack_max or fields.key_enter_field == "stack_max" then
			local limit = stack_limit(fields.stack_max)
			if not limit then
				minetest.chat_send_player(name, "Enter a whole number from 1 to 65535.")
				return
			end
			if limit ~= saved_limit then
				storage:set_string("stack_max", tostring(limit))
				saved_limit = limit
				minetest.log("action", ("[world_settings] %s set the next stack limit to %d"):format(name, limit))
				minetest.chat_send_all(("After the next server restart, items normally stacking to 64 will stack to %d."):format(limit))
			end
			mcl_inventory.update_inventory(player)
			return
		end
		for field in pairs(fields) do
			local key = field:match("^toggle_(.+)$")
			local s = key and by_key[key]
			local w = field:match("^weather_(.+)$")
			if s then
				local on = not get(key)
				set(key, on)
				minetest.log("action", ("[world_settings] %s turned %s %s")
					:format(name, s.label, on and "on" or "off"))
				minetest.chat_send_all(("%s turned %s %s.")
					:format(name, s.label:lower(), on and "on" or "off"))
				mcl_inventory.update_inventory(player)
				return
			elseif w and weather_names[w] and allowed_weather(w) == w then
				mcl_weather.change_weather(w, nil, name)
				minetest.log("action", ("[world_settings] %s changed the weather to %s")
					:format(name, weather_names[w]))
				minetest.chat_send_all(("%s changed the weather to %s.")
					:format(name, weather_names[w]))
				mcl_inventory.update_inventory(player)
				return
			end
		end
	end,
})
