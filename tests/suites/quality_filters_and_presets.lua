-- Default normal quality filters and full Quality DLC filter/preset/LRU checks.

local entity_util = require("scripts.common.entity_util")
local context_search = require("scripts.search.context_search")
local entity_config = require("scripts.gui.entity_config")
local quality_state = require("scripts.gui.quality_state")
local entity_actions = require("scripts.gui.entity_actions")

local cases = {}

table.insert(cases, {
  name = "default_normal_quality_filters",
  description = "Default item filters write plain normal quality (=) and legacy nil filters toggle off cleanly",
  run = function(ctx)
    local q_player = ctx.player or { index = 1, valid = true, force = game.forces.player }
    storage.entity_quality_state = storage.entity_quality_state or {}
    local prev_hist = storage.entity_quality_state[q_player.index]
    storage.entity_quality_state[q_player.index] = nil

    local ok, err = pcall(function()
      local df_ins = ctx.safe_spawn({ name = "inserter", position = { 44, 48 } })
      local df_sp = ctx.safe_spawn({ name = "splitter", position = { 44, 52 } })
      local df_ins_map = { gui = defines.relative_gui_type.inserter_gui, mode = "item" }
      local df_sp_map = { gui = defines.relative_gui_type.splitter_gui, mode = "item" }
      local ev_lmb = { button = defines.mouse_button_type.left, shift = false, control = false, alt = false } --[[@as any]]
      local test_item = (prototypes.item["iron-plate"] and "iron-plate") or (prototypes.item["nullius-iron-ingot"] and "nullius-iron-ingot") or nil
      local pick_iron = test_item and { mod = "fewer-clicks", action = "pick", sig_type = "item", sig_name = test_item } or nil

      if pick_iron and df_ins and df_ins.valid and (df_ins.filter_slot_count or 0) > 0 then
        local q_sel_ins = quality_state.get_entity_selection(q_player, df_ins, "inserter", df_ins_map, false)

        entity_actions.handle_pick(q_player, df_ins, "inserter", df_ins_map, pick_iron, ev_lmb)
        local f0 = df_ins.get_filter(1)
        assert(type(f0) == "table" and f0.name == test_item and f0.quality == "normal" and f0.comparator == "=",
          "Default inserter filter must write plain normal quality (=)")
        local st_ins = entity_config.get_active_state(df_ins, "inserter", df_ins_map, q_sel_ins)
        assert(st_ins.active_filters[test_item] == true and st_ins.has_non_default_quality == false,
          "Expected plain normal inserter filter active with has_non_default_quality == false")
        entity_actions.handle_pick(q_player, df_ins, "inserter", df_ins_map, pick_iron, ev_lmb)
        assert(df_ins.get_filter(1) == nil, "Second click on default inserter filter must toggle it off")

        if not entity_util.is_quality_mod_active() then
          df_ins.use_filters = true
          df_ins.set_filter(1, { name = test_item })
          local st_leg_ins = entity_config.get_active_state(df_ins, "inserter", df_ins_map, q_sel_ins)
          assert(st_leg_ins.active_filters[test_item] == true,
            "Legacy quality=nil inserter filter must still read as active when Quality is inactive")
          entity_actions.handle_pick(q_player, df_ins, "inserter", df_ins_map, pick_iron, ev_lmb)
          assert(df_ins.get_filter(1) == nil,
            "Clicking legacy quality=nil inserter filter must toggle it off")
          entity_actions.handle_pick(q_player, df_ins, "inserter", df_ins_map, pick_iron, ev_lmb)
          local f_re = df_ins.get_filter(1)
          assert(type(f_re) == "table" and f_re.name == test_item and f_re.quality == "normal" and f_re.comparator == "=",
            "Re-picking inserter filter must write plain normal quality (=)")
        end
      end

      if pick_iron and df_sp and df_sp.valid then
        local q_sel_sp = quality_state.get_entity_selection(q_player, df_sp, "splitter", df_sp_map, false)

        entity_actions.handle_pick(q_player, df_sp, "splitter", df_sp_map, pick_iron, ev_lmb)
        local sf0 = df_sp.splitter_filter
        assert(type(sf0) == "table" and sf0.name == test_item and sf0.quality == "normal" and sf0.comparator == "=",
          "Default splitter filter must write plain normal quality (=)")
        local st_sp = entity_config.get_active_state(df_sp, "splitter", df_sp_map, q_sel_sp)
        assert(st_sp.active_filters[test_item] == true and st_sp.has_non_default_quality == false,
          "Expected plain normal splitter filter active with has_non_default_quality == false")
        entity_actions.handle_pick(q_player, df_sp, "splitter", df_sp_map, pick_iron, ev_lmb)
        assert(df_sp.splitter_filter == nil, "Second click on default splitter filter must toggle it off")

        if not entity_util.is_quality_mod_active() then
          df_sp.splitter_output_priority = "left"
          df_sp.splitter_filter = { name = test_item }
          local st_leg_sp = entity_config.get_active_state(df_sp, "splitter", df_sp_map, q_sel_sp)
          assert(st_leg_sp.active_filters[test_item] == true,
            "Legacy quality=nil splitter filter must still read as active when Quality is inactive")
          entity_actions.handle_pick(q_player, df_sp, "splitter", df_sp_map, pick_iron, ev_lmb)
          assert(df_sp.splitter_filter == nil,
            "Clicking legacy quality=nil splitter filter must toggle it off")
          entity_actions.handle_pick(q_player, df_sp, "splitter", df_sp_map, pick_iron, ev_lmb)
          local sf_re = df_sp.splitter_filter
          assert(type(sf_re) == "table" and sf_re.name == test_item and sf_re.quality == "normal" and sf_re.comparator == "=",
            "Re-picking splitter filter must write plain normal quality (=)")
        end
      end
    end)

    storage.entity_quality_state[q_player.index] = prev_hist
    if not ok then
      error(err)
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "quality_mod_filters_presets_and_lru",
  description = "Quality DLC normal/any/tier filters, isolation, presets, quality-only slots, nearby detection, and LRU eviction",
  run = function(ctx)
    if not (entity_util.is_quality_mod_active() and prototypes.quality and prototypes.quality["epic"]) then
      return true, "skipped (quality mod inactive)"
    end

    local q_force = game.forces.player
    local was_epic_unlocked = q_force and q_force.valid and q_force.is_quality_unlocked("epic") or false
    if q_force and q_force.valid and not was_epic_unlocked then
      q_force.unlock_quality("epic")
    end
    local q_player = ctx.player or { index = 1, valid = true, force = q_force }
    storage.entity_quality_state = storage.entity_quality_state or {}
    storage.quality_presets = storage.quality_presets or {}
    local prev_hist = storage.entity_quality_state[q_player.index]
    local prev_presets = storage.quality_presets[q_player.index]
    storage.entity_quality_state[q_player.index] = nil
    storage.quality_presets[q_player.index] = nil

    local ok, err = pcall(function()
      local qa = ctx.safe_spawn({ name = "inserter", position = { 48, 48 } })
      local qb = ctx.safe_spawn({ name = "inserter", position = { 52, 48 } })
      local qsp = ctx.safe_spawn({ name = "splitter", position = { 56, 48 } })
      local qchest = ctx.safe_spawn({ name = "iron-chest", position = { 48, 46 } })
      local q_map = { gui = defines.relative_gui_type.inserter_gui, mode = "item" }
      local sp_map = { gui = defines.relative_gui_type.splitter_gui, mode = "item" }

      if qa and qa.valid and qb and qb.valid and qsp and qsp.valid then
        local ev_lmb = { button = defines.mouse_button_type.left, shift = false, control = false, alt = false } --[[@as any]]
        local pick_iron = { mod = "fewer-clicks", action = "pick", sig_type = "item", sig_name = "iron-plate" }
        entity_actions.handle_pick(q_player, qa, "inserter", q_map, pick_iron, ev_lmb)
        local f0 = qa.get_filter(1)
        assert(type(f0) == "table" and f0.name == "iron-plate" and f0.quality == "normal" and f0.comparator == "=",
          "Default inserter filter must write plain normal quality (=)")
        local st_qa0 = entity_config.get_active_state(qa, "inserter", q_map, quality_state.get_entity_selection(q_player, qa, "inserter", q_map, false))
        assert(st_qa0.active_filters["iron-plate"] == true and st_qa0.has_non_default_quality == false,
          "Expected plain normal inserter filter active with has_non_default_quality == false")
        entity_actions.handle_pick(q_player, qa, "inserter", q_map, pick_iron, ev_lmb)
        assert(qa.get_filter(1) == nil, "Second click on default inserter filter must toggle it off")

        entity_actions.handle_pick(q_player, qsp, "splitter", sp_map, pick_iron, ev_lmb)
        local sf0 = qsp.splitter_filter
        assert(type(sf0) == "table" and sf0.name == "iron-plate" and sf0.quality == "normal" and sf0.comparator == "=",
          "Default splitter filter must write plain normal quality (=)")
        local st_sp0 = entity_config.get_active_state(qsp, "splitter", sp_map, quality_state.get_entity_selection(q_player, qsp, "splitter", sp_map, false))
        assert(st_sp0.active_filters["iron-plate"] == true and st_sp0.has_non_default_quality == false,
          "Expected plain normal splitter filter active with has_non_default_quality == false")
        entity_actions.handle_pick(q_player, qsp, "splitter", sp_map, pick_iron, ev_lmb)
        assert(qsp.splitter_filter == nil, "Second click on default splitter filter must toggle it off")

        -- 1b. Explicit Any quality opt-in on inserter & splitter + preset visibility.
        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_set_any", {}, ev_lmb)
        local sel_any = quality_state.get_entity_selection(q_player, qa, "inserter", q_map, false)
        assert(sel_any.filter_any == true and sel_any.filter_quality == nil and sel_any.filter_comparator == nil and sel_any.signal_quality == "normal",
          "Expected explicit Any quality selection state")
        entity_actions.handle_pick(q_player, qa, "inserter", q_map, pick_iron, ev_lmb)
        local f_any = qa.get_filter(1)
        assert(type(f_any) == "table" and f_any.name == "iron-plate" and f_any.quality == nil,
          "Explicit Any quality inserter filter must write quality = nil")
        local st_any = entity_config.get_active_state(qa, "inserter", q_map, sel_any)
        assert(st_any.active_filters["iron-plate"] == true and st_any.has_non_default_quality == true,
          "Expected Any quality inserter filter active with has_non_default_quality == true")
        entity_actions.handle_pick(q_player, qa, "inserter", q_map, pick_iron, ev_lmb)
        assert(qa.get_filter(1) == nil, "Second click on Any quality inserter filter must toggle it off")

        quality_state.on_gui_click(q_player, qsp, "splitter", sp_map, "quality_set_any", {}, ev_lmb)
        local sel_sp_any = quality_state.get_entity_selection(q_player, qsp, "splitter", sp_map, false)
        entity_actions.handle_pick(q_player, qsp, "splitter", sp_map, pick_iron, ev_lmb)
        local sf_any = qsp.splitter_filter
        assert(type(sf_any) == "table" and sf_any.name == "iron-plate" and sf_any.quality == nil,
          "Explicit Any quality splitter filter must write quality = nil")
        local st_sp_any = entity_config.get_active_state(qsp, "splitter", sp_map, sel_sp_any)
        assert(st_sp_any.active_filters["iron-plate"] == true and st_sp_any.has_non_default_quality == true,
          "Expected Any quality splitter filter active with has_non_default_quality == true")
        entity_actions.handle_pick(q_player, qsp, "splitter", sp_map, pick_iron, ev_lmb)
        assert(qsp.splitter_filter == nil, "Second click on Any quality splitter filter must toggle it off")
        quality_state.on_gui_click(q_player, qsp, "splitter", sp_map, "quality_set_any", {}, ev_lmb)

        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_save_preset", {}, ev_lmb)
        local any_presets_comp = quality_state.get_presets(q_player, true)
        local any_presets_nocomp = quality_state.get_presets(q_player, false)
        assert(#any_presets_comp == 1 and any_presets_comp[1].quality == quality_state.ANY_QUALITY,
          "Expected saved Any quality preset visible for comparator entities")
        assert(#any_presets_nocomp == 0,
          "Expected saved Any quality preset hidden for non-comparator entities")
        local ev_ctrl_rmb_any = { button = defines.mouse_button_type.right, shift = false, control = true, alt = false } --[[@as any]]
        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_select_preset", { index = any_presets_comp[1].index }, ev_ctrl_rmb_any)
        assert(#quality_state.get_presets(q_player, true) == 0, "Expected Ctrl+RMB to remove Any quality preset")

        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_set_any", {}, ev_lmb)
        local sel_back = quality_state.get_entity_selection(q_player, qa, "inserter", q_map, false)
        assert(sel_back.filter_any == false and sel_back.filter_quality == "normal" and sel_back.filter_comparator == "=",
          "Toggling Any quality off must return to plain normal quality")

        -- 2. Setting <= epic on inserter A does not mutate existing filters and does not leak to B.
        qa.set_filter(1, { name = "copper-plate", quality = "normal", comparator = "=" })
        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_set_comparator", { comparator = "≤" }, ev_lmb)
        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_set_tier", { quality = "epic" }, ev_lmb)
        local f_existing = qa.get_filter(1)
        assert(type(f_existing) == "table" and f_existing.name == "copper-plate" and f_existing.quality == "normal" and f_existing.comparator == "=",
          "Changing quality UI state must NOT mutate existing filter slots")
        entity_actions.handle_pick(q_player, qa, "inserter", q_map, pick_iron, ev_lmb)
        local f2 = qa.get_filter(2)
        assert(type(f2) == "table" and f2.name == "iron-plate" and f2.quality == "epic" and f2.comparator == "≤",
          "Expected inserter A slot 2 to be iron-plate <= epic")

        local sel_b = quality_state.get_entity_selection(q_player, qb, "inserter", q_map, false)
        assert(sel_b.filter_quality == "normal" and sel_b.filter_comparator == "=" and sel_b.filter_any == false and sel_b.expanded == false,
          "Quality selection on inserter A must NOT leak onto inserter B")
        entity_actions.handle_pick(q_player, qb, "inserter", q_map, pick_iron, ev_lmb)
        local fb = qb.get_filter(1)
        assert(type(fb) == "table" and fb.name == "iron-plate" and fb.quality == "normal" and fb.comparator == "=",
          "Inserter B must still default to plain normal quality (=)")

        -- 3. Save preset, apply on inserter B, remove via Ctrl+RMB.
        quality_state.on_gui_click(q_player, qa, "inserter", q_map, "quality_save_preset", {}, ev_lmb)
        local presets = quality_state.get_presets(q_player, true)
        assert(#presets == 1 and presets[1].quality == "epic" and presets[1].comparator == "≤",
          "Expected saved quality preset <= epic")
        quality_state.on_gui_click(q_player, qb, "inserter", q_map, "quality_select_preset", { index = presets[1].index }, ev_lmb)
        local sel_b2 = quality_state.get_entity_selection(q_player, qb, "inserter", q_map, false)
        assert(sel_b2.filter_quality == "epic" and sel_b2.filter_comparator == "≤",
          "Expected saved preset applied to inserter B")
        local ev_ctrl_rmb = { button = defines.mouse_button_type.right, shift = false, control = true, alt = false } --[[@as any]]
        quality_state.on_gui_click(q_player, qb, "inserter", q_map, "quality_select_preset", { index = presets[1].index }, ev_ctrl_rmb)
        assert(#quality_state.get_presets(q_player, true) == 0, "Expected Ctrl+RMB to remove quality preset")

        -- 4. Verify has_nearby_quality detection (false on normal build, true with non-normal item).
        local qc = ctx.safe_spawn({ name = "inserter", position = { 90, 90 } })
        if qc and qc.valid then
          local _, has_q_empty = context_search.find_candidates(qc, "item", 6, 16, nil)
          assert(has_q_empty == false, "Expected has_nearby_quality == false around normal-only entity")
          if qchest and qchest.valid then
            local inv = qchest.get_inventory(defines.inventory.chest)
            if inv and inv.valid then
              inv.insert({ name = "iron-plate", count = 5, quality = "epic" })
            end
            local _, has_q_near = context_search.find_candidates(qa, "item", 6, 16, nil)
            assert(has_q_near == true, "Expected has_nearby_quality == true when nearby chest holds epic item")
          end
          qc.destroy()
        end

        -- 4b. Plain quality (any-item) filters on inserter and splitter, slot preservation, nearby detection, and preset RMB.
        local ev_rmb = { button = defines.mouse_button_type.right, shift = false, control = false, alt = false } --[[@as any]]
        local ev_shift_lmb = { button = defines.mouse_button_type.left, shift = true, control = false, alt = false } --[[@as any]]
        local qf_ins = ctx.safe_spawn({ name = "inserter", position = { 94, 90 } })
        local qf_near = ctx.safe_spawn({ name = "inserter", position = { 94, 92 } })
        local qf_sp = ctx.safe_spawn({ name = "splitter", position = { 96, 90 } })
        if qf_ins and qf_ins.valid and qf_near and qf_near.valid and qf_sp and qf_sp.valid then
          quality_state.on_gui_click(q_player, qf_ins, "inserter", q_map, "quality_set_comparator", { comparator = ">" }, ev_lmb)
          local qf_shift_cmd = quality_state.on_gui_click(q_player, qf_ins, "inserter", q_map, "quality_set_tier", { quality = "normal" }, ev_shift_lmb)
          assert(qf_shift_cmd ~= nil and qf_shift_cmd.quality == "normal" and qf_shift_cmd.comparator == ">",
            "Expected Shift+LMB on quality tier to return { quality = 'normal', comparator = '>' }")
          local qf_cmd = quality_state.on_gui_click(q_player, qf_ins, "inserter", q_map, "quality_set_tier", { quality = "normal" }, ev_rmb)
          assert(qf_cmd ~= nil and qf_cmd.quality == "normal" and qf_cmd.comparator == ">",
            "Expected RMB on quality tier to return { quality = 'normal', comparator = '>' }")
          assert(entity_actions.toggle_quality_only_filter(qf_ins, "inserter", qf_cmd.quality, qf_cmd.comparator) == true,
            "Expected toggle_quality_only_filter to succeed on inserter")
          local qf1 = qf_ins.get_filter(1)
          assert(type(qf1) == "table" and qf1.name == nil and qf1.quality == "normal" and qf1.comparator == ">",
            "Expected quality-only inserter filter { quality = 'normal', comparator = '>' }")
          assert(qf_ins.use_filters == true, "Expected inserter use_filters enabled for quality-only filter")
          local st_qf = entity_config.get_active_state(qf_ins, "inserter", q_map, quality_state.get_entity_selection(q_player, qf_ins, "inserter", q_map, false))
          assert(st_qf.active_quality_filters[">/normal"] == true and st_qf.has_non_default_quality == true,
            "Expected active_quality_filters['>/normal'] == true and has_non_default_quality == true")

          entity_actions.handle_pick(q_player, qf_ins, "inserter", q_map, pick_iron, ev_lmb)
          local qf1_after = qf_ins.get_filter(1)
          local qf2_after = qf_ins.get_filter(2)
          assert(type(qf1_after) == "table" and qf1_after.name == nil and qf1_after.quality == "normal" and qf1_after.comparator == ">",
            "Item pick must not overwrite quality-only filter in slot 1")
          assert(type(qf2_after) == "table" and qf2_after.name == "iron-plate" and qf2_after.quality == "normal" and qf2_after.comparator == "=",
            "Item pick must be placed in slot 2 alongside quality-only filter")
          entity_actions.handle_pick(q_player, qf_ins, "inserter", q_map, pick_iron, ev_lmb)
          assert(qf_ins.get_filter(2) == nil and qf_ins.use_filters == true,
            "Removing item filter must keep use_filters enabled when quality-only filter remains")
          entity_actions.toggle_quality_only_filter(qf_ins, "inserter", "normal", ">")
          assert(qf_ins.get_filter(1) == nil and qf_ins.use_filters == false,
            "Removing last quality-only filter must disable inserter use_filters")

          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_set_comparator", { comparator = "≥" }, ev_lmb)
          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_set_tier", { quality = "epic" }, ev_lmb)
          local sp_cmd = quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_toggle_filter", {}, ev_lmb)
          assert(sp_cmd ~= nil and sp_cmd.quality == "epic" and sp_cmd.comparator == "≥",
            "Expected quality_toggle_filter to return { quality = 'epic', comparator = '≥' }")
          entity_actions.toggle_quality_only_filter(qf_sp, "splitter", sp_cmd.quality, sp_cmd.comparator)
          local sp_qf = qf_sp.splitter_filter
          assert(type(sp_qf) == "table" and sp_qf.name == nil and sp_qf.quality == "epic" and sp_qf.comparator == "≥",
            "Expected quality-only splitter filter { quality = 'epic', comparator = '≥' }")
          local st_sp_qf = entity_config.get_active_state(qf_sp, "splitter", sp_map, quality_state.get_entity_selection(q_player, qf_sp, "splitter", sp_map, false))
          assert(st_sp_qf.active_quality_filters["≥/epic"] == true and st_sp_qf.has_non_default_quality == true,
            "Expected splitter active_quality_filters['≥/epic'] == true")
          local _, has_q_from_sp = context_search.find_candidates(qf_near, "item", 6, 16, nil)
          assert(has_q_from_sp == true,
            "Expected has_nearby_quality == true when nearby splitter has a quality-only filter")
          entity_actions.toggle_quality_only_filter(qf_sp, "splitter", "epic", "≥")
          assert(qf_sp.splitter_filter == nil, "Second quality_toggle_filter must clear splitter filter")

          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_save_preset", {}, ev_lmb)
          local qf_presets = quality_state.get_presets(q_player, true)
          assert(#qf_presets == 1 and qf_presets[1].quality == "epic" and qf_presets[1].comparator == "≥",
            "Expected saved >= epic preset for RMB test")
          local pr_shift_cmd = quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_select_preset", { index = qf_presets[1].index }, ev_shift_lmb)
          assert(pr_shift_cmd ~= nil and pr_shift_cmd.quality == "epic" and pr_shift_cmd.comparator == "≥",
            "Expected Shift+LMB on saved preset to return { quality = 'epic', comparator = '≥' }")
          local pr_cmd = quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_select_preset", { index = qf_presets[1].index }, ev_rmb)
          assert(pr_cmd ~= nil and pr_cmd.quality == "epic" and pr_cmd.comparator == "≥",
            "Expected RMB on saved preset to return { quality = 'epic', comparator = '≥' }")
          entity_actions.toggle_quality_only_filter(qf_sp, "splitter", pr_cmd.quality, pr_cmd.comparator)
          assert(type(qf_sp.splitter_filter) == "table" and qf_sp.splitter_filter.name == nil and qf_sp.splitter_filter.quality == "epic",
            "Expected saved preset RMB to set quality-only splitter filter")
          entity_actions.toggle_quality_only_filter(qf_sp, "splitter", pr_cmd.quality, pr_cmd.comparator)
          assert(qf_sp.splitter_filter == nil,
            "Expected second saved preset RMB to clear quality-only splitter filter")
          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_select_preset", { index = qf_presets[1].index }, ev_ctrl_rmb)

          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_set_any", {}, ev_lmb)
          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_save_preset", {}, ev_lmb)
          local any_p = quality_state.get_presets(q_player, true)
          assert(#any_p == 1 and any_p[1].quality == quality_state.ANY_QUALITY,
            "Expected saved ANY_QUALITY preset for RMB guard test")
          local any_shift_lmb = quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_select_preset", { index = any_p[1].index }, ev_shift_lmb)
          assert(any_shift_lmb == nil, "Shift+LMB on ANY_QUALITY preset must return nil")
          local any_rmb = quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_select_preset", { index = any_p[1].index }, ev_rmb)
          assert(any_rmb == nil, "RMB on ANY_QUALITY preset must return nil")
          quality_state.on_gui_click(q_player, qf_sp, "splitter", sp_map, "quality_select_preset", { index = any_p[1].index }, ev_ctrl_rmb)
        end

        -- 5. Verify ~100-entity LRU eviction retains newest 100 and drops oldest 5.
        storage.entity_quality_state[q_player.index] = nil
        for i = 1, 105 do
          local fake_ent = { valid = true, unit_number = 900000 + i }
          quality_state.on_gui_click(q_player, fake_ent, "inserter", q_map, "quality_toggle_expand", { was_expanded = false }, ev_lmb)
        end
        local hist = storage.entity_quality_state[q_player.index]
        local hcount = 0
        for _ in pairs(hist.entries) do
          hcount = hcount + 1
        end
        assert(hcount == quality_state.MAX_ENTITY_HISTORY, "Expected LRU history capped at " .. tostring(quality_state.MAX_ENTITY_HISTORY))
        assert(hist.entries[900001] == nil and hist.entries[900005] == nil, "Expected oldest 5 LRU entries evicted")
        assert(hist.entries[900006] ~= nil and hist.entries[900105] ~= nil, "Expected newest 100 LRU entries retained")
      end
    end)

    storage.entity_quality_state[q_player.index] = prev_hist
    storage.quality_presets[q_player.index] = prev_presets
    if q_force and q_force.valid and not was_epic_unlocked then
      q_force.lock_quality("epic")
    end
    if not ok then
      error(err)
    end
    return true, "ok"
  end,
})

return {
  name = "quality_filters_and_presets",
  description = "Default normal quality filters and full Quality DLC filter/preset/LRU checks",
  cases = cases,
}
