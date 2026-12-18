-- Runs the test suite: the parts in suite/ in order, in one shared environment.
-- Top-level locals that later parts use live in that environment (SHARED); every other
-- global read or write goes to _G as before. Call: cd tests && lua5.1 run.lua ..

-- Output goes out at once (also into a file), so a log shows how far the run got.
io.stdout:setvbuf("line")

-- Watchdog: a part that runs longer than FP_TEST_PART_LIMIT seconds (default 120, wall clock) ends the run with
-- its name and the stack where it hangs, instead of hanging forever. Checked every 100000 VM instructions.
local partLimit = tonumber(os.getenv("FP_TEST_PART_LIMIT")) or 120
local clock, currentPart, partStarted = os.time, nil, nil
debug.sethook(function()
	if currentPart and clock() - partStarted > partLimit then
		io.stderr:write(("ZEITUEBERSCHREITUNG: suite/%s laeuft laenger als %d s (FP_TEST_PART_LIMIT)\n%s\n")
			:format(currentPart, partLimit, debug.traceback()))
		os.exit(1)
	end
end, "", 100000)

local SHARED = {}
for _, name in ipairs({
	"BagComparisonState", "ITEMS", "IsJunkItemFn", "NewFont", "NewFrame", "compare", "frameMeta", "getW",
	"items", "itemsMod", "link", "ns", "realPopup", "root", "setuv", "trees", "upvalue", "uv", "xp",
}) do SHARED[name] = true end
local env = setmetatable({}, {
	__index = function(_, k) if SHARED[k] then return nil end return _G[k] end,
	__newindex = function(t, k, v) if SHARED[k] then rawset(t, k, v) else _G[k] = v end end,
})
-- Temporarily replaces keys on tables (list of { tbl, key, value }) or _G (key = value map)
-- and always restores original raw values in reverse order, even on error.
local MOCK_NIL = {}
rawset(env, "MOCK_NIL", MOCK_NIL)
rawset(env, "WithMocks", function(spec, fn)
	local saved = {}
	local function apply(tbl, key, value)
		saved[#saved + 1] = { tbl, key, rawget(tbl, key) }
		if value == MOCK_NIL then
			rawset(tbl, key, nil)
		else
			rawset(tbl, key, value)
		end
	end
	if type(spec[1]) == "table" then
		for index = 1, #spec do
			local entry = spec[index]
			apply(entry[1], entry[2], entry[3])
		end
	else
		for key, value in pairs(spec) do
			apply(_G, key, value)
		end
	end
	local ok, err = xpcall(fn, debug.traceback)
	for index = #saved, 1, -1 do
		local entry = saved[index]
		rawset(entry[1], entry[2], entry[3])
	end
	if not ok then
		error(err, 0)
	end
end)
for _, part in ipairs({
	"01_setup.lua",
	"02_data_capture.lua",
	"03_quests.lua",
	"04_tooltip.lua",
	"05_tooltip.lua",
	"05_nameplate_text.lua",
	"06_dialog.lua",
	"dungeon_offer_icons.lua",
	"07_dialog.lua",
	"08_dialog.lua",
	"flight_route_times.lua",
	"09_solo_party.lua",
	"10_world_map.lua",
	"flight_point_colors.lua",
	"minimap_flight_points.lua",
	"personal_map_atlas.lua",
	"weapon_master_map.lua",
	"60_inn_rumors.lua",
	"38_dungeon_map_key.lua",
	"61_loot_wishlist.lua",
	"11_visuals.lua",
	"12_auction.lua",
	"13_observations.lua",
	"14_profession_plan.lua",
	"62_workshop.lua",
	"profession_browse.lua",
	"15_visuals.lua",
	"roleplay_names.lua",
	"16_tooltip.lua",
	"17_visuals.lua",
	"18_camera.lua",
	"19_info.lua",
	"guiding_wind_crane.lua",
	"guiding_wind_wisp.lua",
	"guiding_wind_dragon.lua",
	"20_auction.lua",
	"21_world_reactions.lua",
	"22_auction.lua",
	"23_waypoint.lua",
	"24_weapon_pairs.lua",
	"25_buff_advisor.lua",
	"26_auction_recipes.lua",
	"27_seal_state.lua",
	"28_bag_weigh_budget.lua",
	"29_wanderlust_slices.lua",
	"30_next_frame.lua",
	"31_tooltip_sources.lua",
	"32_services_deposit.lua",
	"33_settings_portrait.lua",
	"34_instance_entrances.lua",
	"35_world_reactions_wet.lua",
	"36_tooltip_recipe_usage.lua",
	"37_quests_dungeon_log.lua",
	"39_auction_suffix.lua",
	"40_player_notes_social.lua",
	"41_map_quest_areas.lua",
	"41_map_group_focus.lua",
	"42_guiding_wind_silk.lua",
	"43_items_armor_tie.lua",
	"44_minimap_mail_money.lua",
	"45_dialog_film.lua",
	"46_reward_preselect.lua",
	"47_movie_mode.lua",
	"48_quest_mob_arrow.lua",
	"quest_unit_party.lua",
	"49_talent_class_switch.lua",
	"50_emitter_ambience_reload.lua",
	"56_mover_actionbars.lua",
	"68_consume_real_items.lua",
	"59_dialog_marquee.lua",
	"70_tooltip_spell_efficiency.lua",
	"69_totem_bar_colors.lua",
	"48_camera_writes.lua",
	"49_radar_combat.lua",
	"50_combat_buff_stats.lua",
	"51_hover_name.lua",
	"52_spikes_gc.lua",
	"53_radar_world_budget.lua",
	"54_dialog_close_parts.lua",
	"55_buffs_advisor_cache.lua",
	"57_consume_macros.lua",
	"58_bag_sort_flags.lua",
	"63_actionbar_ranks.lua",
	"64_account_timers.lua",
	"65_route_planner.lua",
	"66_solo_party_group_crits.lua",
	"67_onboarding.lua",
	"68_flight_turnins.lua",
	"69_world_reactions_climate.lua",
	"70_equip_guard.lua",
	"fishing_journal.lua",
	"71_mail_send.lua",
	"72_auction_trends.lua",
	"quests_share_rp.lua",
	"73_group_buffs.lua",
	"74_gold_ledger.lua",
	"75_scout_filter.lua",
	"76_weapon_skill.lua",
	"77_buff_advisor_rogue_warrior.lua",
	"78_hunter_pets.lua",
	"79_buff_advisor_hunter_druid.lua",
	"80_qol_learned_batch.lua",
	"81_auto_accept.lua",
	"movie_cancel.lua",
	"free_bag_slots.lua",
	"teleport_cooldowns.lua",
	"82_auto_emotes.lua",
	"taxi_dismount.lua",
	"pet_happiness_warning.lua",
	"supply_watch.lua",
	"83_chronicle_book.lua",
	"84_wind_sense_auto_sheath.lua",
	"chat_quest_links.lua",
	"85_tooltip_aura_source.lua",
	"talent_summary.lua",
	"talent_planner_ux.lua",
	"legacy_plan.lua",
	"spellbook_trainer_ranks.lua",
	"talents_trainer_read.lua",
	"rp_quest_plate_icons.lua",
	"junk_per_character.lua",
	"dialog_tooltip_clamp.lua",
	"items_bag_best.lua",
	"perf_hotpaths.lua",
	"blocked_early.lua",
}) do
	local chunk = assert(loadfile("suite/" .. part))
	setfenv(chunk, env)
	currentPart, partStarted = part, clock()
	chunk(...)
end
currentPart = nil
