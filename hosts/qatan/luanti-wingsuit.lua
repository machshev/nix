-- Elytra, renamed Wingsuit, made craftable. The only elytra in Mineclonia
-- sit in End ships, and with only_peaceful_mobs there are no blazes, so no
-- eyes of ender and no way into the End.
--
--   feather  leather  feather
--   leather  diamond  leather
--   string            string
--
-- Elytra are normally repaired with phantom membranes, which don't exist
-- here either, so wingsuits are repaired with leather on an anvil.

minetest.register_craft({
	output = "mcl_armor:elytra",
	recipe = {
		{"mcl_mobitems:feather", "mcl_mobitems:leather", "mcl_mobitems:feather"},
		{"mcl_mobitems:leather", "mcl_core:diamond", "mcl_mobitems:leather"},
		{"mcl_mobitems:string", "", "mcl_mobitems:string"},
	},
})

-- The enchanted variant is registered by mcl_enchanting when mods have
-- loaded; this mod depends on it, so this callback runs after that one.
minetest.register_on_mods_loaded(function()
	for _, name in ipairs({"mcl_armor:elytra", "mcl_armor:elytra_enchanted"}) do
		if minetest.registered_items[name] then
			minetest.override_item(name, {
				description = "Wingsuit",
				_repair_material = "mcl_mobitems:leather",
			})
		end
	end
end)
