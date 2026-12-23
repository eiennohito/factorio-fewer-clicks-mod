-- Interactive GUI panel shape, preset state machine, warning UI, virtual signals, and full click sweep.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local context_search = require("scripts.search.context_search")
local scorer = require("scripts.search.scorer")
local entity_config = require("scripts.gui.entity_config")
local entity_actions = require("scripts.gui.entity_actions")
local condition_parser = require("scripts.gui.condition_parser")
local condition_presets = require("scripts.gui.condition_presets")
local request_presets = require("scripts.gui.request_presets")
local controller = require("scripts.gui.controller")

local cases = {}

table.insert(cases, {
  name = "panel_shape_and_auto_save_gate",
  description = "Expected panel controls per entity type and auto-save setting gate",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end
    local fx = ctx.build_synthetic_fixture()

    local function assert_panel_shape(ent, label, expect_panel, expect_cond, expect_req, expect_pick)
      if not (ent and ent.valid) then
        return
      end
      ctx.open_entity_gui(player, ent)
      local panel = ctx.find_panel_elements(player)
      if expect_panel then
        assert(panel ~= nil and panel.valid, "Expected panel for " .. label)
        local has_cond = ctx.find_first_action_el(player, "cond_preset_input") ~= nil
        local has_req = ctx.find_first_action_el(player, "req_preset_input") ~= nil
        local has_pick = ctx.find_first_action_el(player, "pick") ~= nil
        assert(has_cond == expect_cond, string.format("Panel cond_preset_input mismatch for %s: expected %s got %s", label, tostring(expect_cond), tostring(has_cond)))
        assert(has_req == expect_req, string.format("Panel req_preset_input mismatch for %s: expected %s got %s", label, tostring(expect_req), tostring(has_req)))
        if expect_pick ~= nil then
          assert(has_pick == expect_pick, string.format("Panel pick mismatch for %s: expected %s got %s", label, tostring(expect_pick), tostring(has_pick)))
        end
      else
        assert(panel == nil, "Expected NO panel for " .. label)
      end
      ctx.close_entity_gui(player, ent)
    end

    assert_panel_shape(fx.sto_chest, "unwired storage-chest", true, false, false, true)
    assert_panel_shape(fx.sto_chest_wired, "wired storage-chest", true, true, false, true)
    assert_panel_shape(fx.pp_chest, "unwired passive-provider-chest", false, false, false, nil)
    assert_panel_shape(fx.ap_chest, "unwired active-provider-chest", false, false, false, nil)
    assert_panel_shape(fx.pp_chest_wired, "wired passive-provider-chest", true, true, false, nil)
    assert_panel_shape(fx.ap_chest_wired, "wired active-provider-chest", true, true, false, nil)
    assert_panel_shape(fx.req_chest_wired, "wired requester-chest", true, true, true, nil)
    assert_panel_shape(fx.buf_chest_wired, "wired buffer-chest", true, true, true, nil)
    assert_panel_shape(fx.mine_plain, "unwired land-mine", false, false, false, nil)
    assert_panel_shape(fx.mine_wired, "wired land-mine", true, true, false, nil)

    if fx.ins_wired and fx.ins_wired.valid then
      local orig_setting = player.mod_settings["fewer-clicks-auto-save-presets"]
      local prev_val = orig_setting and orig_setting.value or false
      player.mod_settings["fewer-clicks-auto-save-presets"] = { value = false }
      local ok_as, err_as = pcall(function()
        local snap_before = 0
        if storage.condition_presets and storage.condition_presets[player.index] and storage.condition_presets[player.index]["inserter:circuit"] then
          snap_before = #storage.condition_presets[player.index]["inserter:circuit"]
        end

        ctx.open_entity_gui(player, fx.ins_wired)
        local cb = fx.ins_wired.get_or_create_control_behavior() --[[@as LuaInserterControlBehavior]]
        cb.circuit_enable_disable = true
        cb.circuit_condition = {
          first_signal = { type = "item", name = "iron-plate" },
          comparator = "<",
          constant = 12345,
        }
        ctx.close_entity_gui(player, fx.ins_wired)

        local list_after = storage.condition_presets
          and storage.condition_presets[player.index]
          and storage.condition_presets[player.index]["inserter:circuit"]
          or {}
        for _, p in ipairs(list_after) do
          assert(p.value ~= 12345, "Auto-save recorded vanilla UI edit even though fewer-clicks-auto-save-presets=false")
        end
        assert(#list_after == snap_before or snap_before == 0, "Preset count unexpectedly changed with auto-save disabled")
      end)
      player.mod_settings["fewer-clicks-auto-save-presets"] = { value = prev_val }
      if not ok_as then
        error(err_as)
      end
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "condition_preset_state_machine",
  description = "Selecting a preset on an empty entity activates only; once a signal is set, presets evaluate immediately",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end
    local fx = ctx.build_synthetic_fixture()
    local ins_wired = fx.ins_wired
    if not (ins_wired and ins_wired.valid) then
      return true, "skipped (no inserter)"
    end

    local map, etype = entity_config.get_gui_mapping(ins_wired)
    assert(map ~= nil, "Expected gui mapping for wired inserter")
    entity_actions.clear_entity_condition(ins_wired, map, "circuit")
    storage.condition_presets = storage.condition_presets or {}
    storage.condition_presets[player.index] = storage.condition_presets[player.index] or {}
    local prev_ins_presets = condition_presets.copy_preset_list(storage.condition_presets[player.index]["inserter:circuit"])
    storage.condition_presets[player.index]["inserter:circuit"] = nil

    local ok_sm, err_sm = pcall(function()
      local p_formula = condition_parser.parse_condition_preset("<2s", true)
      assert(p_formula ~= nil and p_formula.expr == "2s", "Expected <2s formula preset")
      assert(entity_actions.apply_cond_preset_to_entity(player, ins_wired, etype, map, p_formula, false) == false,
        "apply_cond_preset_to_entity must not mutate empty entity")
      local cb0 = ins_wired.get_control_behavior() --[[@as LuaInserterControlBehavior?]]
      assert(not (cb0 and cb0.valid and cb0.circuit_enable_disable), "Empty inserter must remain disabled")

      ctx.open_entity_gui(player, ins_wired)
      local _, elems = ctx.find_panel_elements(player)
      local chip2 = nil
      for _, el in ipairs(elems) do
        if el.valid and el.tags and el.tags.action == "cond_preset_apply" and el.tags.index == 2 then
          chip2 = el
          break
        end
      end
      assert(chip2 ~= nil, "Expected seeded chip 2 on wired inserter")
      controller.on_gui_click(ctx.make_click_event(player.index, chip2, defines.mouse_button_type.left, false, false))
      local active_after = condition_presets.get_active_preset(player.index, "inserter:circuit")
      assert(active_after.comparator == "<" and active_after.stacks == true and active_after.value == 1,
        "Clicking chip 2 did not activate <1x preset")
      local cb1 = ins_wired.get_control_behavior() --[[@as LuaInserterControlBehavior?]]
      assert(not (cb1 and cb1.valid and cb1.circuit_enable_disable),
        "Selecting preset chip on empty inserter must not enable condition")

      local pick = ctx.find_first_action_el(player, "pick")
      assert(pick ~= nil, "Expected pick icon on wired inserter")
      local picked_name = pick.tags.sig_name --[[@as string]]
      local picked_stack = (prototypes.item[picked_name] and prototypes.item[picked_name].stack_size) or 50
      controller.on_gui_click(ctx.make_click_event(player.index, pick, defines.mouse_button_type.right, false, false))
      local cb2 = ins_wired.get_control_behavior() --[[@as any]]
      assert(cb2 and cb2.valid and cb2.circuit_enable_disable == true,
        "RMB on empty inserter did not enable condition")
      assert(cb2.circuit_condition and cb2.circuit_condition.first_signal and cb2.circuit_condition.first_signal.name == picked_name,
        "RMB on empty inserter did not set picked signal")
      assert(cb2.circuit_condition.comparator == "<" and cb2.circuit_condition.constant == picked_stack,
        string.format("RMB active <1x expected < %d, got %s %s", picked_stack, tostring(cb2.circuit_condition.comparator), tostring(cb2.circuit_condition.constant)))

      local _, elems2 = ctx.find_panel_elements(player)
      local chip1 = nil
      for _, el in ipairs(elems2) do
        if el.valid and el.tags and el.tags.action == "cond_preset_apply" and el.tags.index == 1 then
          chip1 = el
          break
        end
      end
      assert(chip1 ~= nil, "Expected seeded chip 1 on wired inserter")
      controller.on_gui_click(ctx.make_click_event(player.index, chip1, defines.mouse_button_type.left, false, false))
      local cb3 = ins_wired.get_control_behavior() --[[@as any]]
      assert(cb3.circuit_condition.comparator == ">" and cb3.circuit_condition.constant == 0,
        "Clicking chip 1 on configured inserter did not update condition to > 0")

      local inp = ctx.find_first_action_el(player, "cond_preset_input")
      assert(inp ~= nil, "Expected cond_preset_input on wired inserter")
      inp.text = "<min(2r, s/2)"
      controller.on_gui_text_changed({
        name = defines.events.on_gui_text_changed,
        tick = game.tick,
        player_index = player.index,
        element = inp,
        text = "<min(2r, s/2)",
      })
      controller.on_gui_confirmed({
        name = defines.events.on_gui_confirmed,
        tick = game.tick,
        player_index = player.index,
        element = inp,
        alt = false,
        control = false,
        shift = false,
      })
      local r_cap = request_presets.get_robot_stack_size(ins_wired, player.force)
      local expected_val = value_spec.clamp_int32_away(math.min(2 * r_cap, picked_stack / 2))
      local cb4 = ins_wired.get_control_behavior() --[[@as any]]
      assert(cb4.circuit_condition.comparator == "<" and cb4.circuit_condition.constant == expected_val,
        string.format("Formula <min(2r, s/2) expected %d, got %s", expected_val, tostring(cb4.circuit_condition.constant)))

      entity_actions.clear_entity_condition(ins_wired, map, "circuit")
      local inp2 = ctx.find_first_action_el(player, "cond_preset_input")
      assert(inp2 ~= nil, "Expected cond_preset_input after formula commit")
      inp2.text = "<2s"
      controller.on_gui_text_changed({
        name = defines.events.on_gui_text_changed,
        tick = game.tick,
        player_index = player.index,
        element = inp2,
        text = "<2s",
      })
      controller.on_gui_confirmed({
        name = defines.events.on_gui_confirmed,
        tick = game.tick,
        player_index = player.index,
        element = inp2,
        alt = false,
        control = false,
        shift = false,
      })
      local active_2s = condition_presets.get_active_preset(player.index, "inserter:circuit")
      assert(active_2s and active_2s.expr == "2s", "Entering <2s on empty inserter did not save & activate")
      local cb5 = ins_wired.get_control_behavior() --[[@as any]]
      assert(not (cb5 and cb5.valid and cb5.circuit_enable_disable),
        "Entering <2s on empty inserter must not enable condition")

      ctx.close_entity_gui(player, ins_wired)
    end)

    storage.condition_presets[player.index]["inserter:circuit"] = prev_ins_presets
    if not ok_sm then
      error(err_sm)
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "non_requestable_signal_warning_ui",
  description = "Live refresh of warning frame and 1-click fix button on constant combinator",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end
    local nr_comb = ctx.safe_spawn({ name = "constant-combinator", position = { -8, -4 } })
    if not (nr_comb and nr_comb.valid and prototypes.recipe["iron-gear-wheel"] and prototypes.item["iron-gear-wheel"]) then
      return true, "skipped (missing iron-gear-wheel)"
    end
    local cb_nr = nr_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
    local sec_nr = cb_nr and cb_nr.get_section(1)
    if not sec_nr then
      return true, "skipped (no section)"
    end

    sec_nr.clear_slot(1)
    ctx.open_entity_gui(player, nr_comb)
    assert(ctx.find_first_action_el(player, "fix_non_requestable") == nil,
      "Expected no warning before adding non-requestable signal")
    sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = -40 })
    controller.on_entity_logistic_slot_changed({
      name = defines.events.on_entity_logistic_slot_changed,
      tick = game.tick,
      entity = nr_comb,
      section = sec_nr,
      slot_index = 1,
    })
    local panel = ctx.find_panel_elements(player)
    assert(panel ~= nil and panel.valid, "Expected panel for constant combinator with non-requestable signal")
    local found_warn_frame = false
    for _, child in ipairs(panel.children) do
      if child.valid and child.style and child.style.name == "fewer_clicks_warning_slot_frame" then
        found_warn_frame = true
        break
      end
    end
    assert(found_warn_frame, "Expected candidate grid to use fewer_clicks_warning_slot_frame")
    local fix_btn = ctx.find_first_action_el(player, "fix_non_requestable")
    assert(fix_btn ~= nil, "Expected fix_non_requestable button on panel")
    controller.on_gui_click(ctx.make_click_event(player.index, fix_btn, defines.mouse_button_type.left, false, false))
    local fixed_flt = sec_nr.get_slot(1)
    assert(fixed_flt and fixed_flt.value and (fixed_flt.value.type or "item") == "item"
      and fixed_flt.value.name == "iron-gear-wheel" and fixed_flt.min == -40,
      "Clicking fix_non_requestable button did not replace recipe signal with item signal")
    assert(ctx.find_first_action_el(player, "fix_non_requestable") == nil,
      "Expected warning button to disappear after fix")
    sec_nr.clear_slot(1)
    ctx.close_entity_gui(player, nr_comb)
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "hidden_and_wired_virtual_signals",
  description = "Hidden virtual signals excluded; wired virtual signals actionable; hidden entities do not contribute",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end

    -- 1) Hidden virtual signals rejected by scorer.make_collector.
    local hidden_vsig = nil
    if prototypes.virtual_signal then
      for name, proto in pairs(prototypes.virtual_signal) do
        if proto.hidden then
          hidden_vsig = name
          break
        end
      end
    end
    if hidden_vsig then
      local h_add, h_fin = scorer.make_collector("both", 16, "all")
      h_add("virtual", hidden_vsig, scorer.W.DIRECT_WIRE, "direct_wire")
      local h_cands = h_fin()
      assert(#h_cands == 0, "Expected hidden virtual signal '" .. hidden_vsig .. "' excluded from collector")
    end
    if prototypes.virtual_signal and prototypes.virtual_signal["things-signal-trigger"] then
      local t_add, t_fin = scorer.make_collector("both", 16, "all")
      t_add("virtual", "things-signal-trigger", scorer.W.DIRECT_WIRE, "direct_wire")
      local t_cands = t_fin()
      assert(#t_cands == 0, "Expected 0-things hidden trigger signal excluded from collector")
    end

    -- 2) Connected virtual signal appears on wired entities and sets circuit conditions cleanly.
    local check_sig = (prototypes.virtual_signal and prototypes.virtual_signal["signal-check"] and not prototypes.virtual_signal["signal-check"].hidden)
      and "signal-check"
      or nil
    if check_sig then
      local function has_cand(list, stype, sname)
        for _, c in ipairs(list) do
          if c.type == stype and c.name == sname then
            return true
          end
        end
        return false
      end

      local v_comb = ctx.safe_spawn({ name = "constant-combinator", position = { 120, 40 } })
      local v_dec = ctx.safe_spawn({ name = "decider-combinator", position = { 122, 40 } })
      local v_ins = ctx.safe_spawn({ name = "inserter", position = { 120, 42 } })
      local v_pump = ctx.safe_spawn({ name = "pump", position = { 122, 42 } })
      local v_lamp = ctx.safe_spawn({ name = "small-lamp", position = { 124, 42 } })
      local v_arith = ctx.safe_spawn({ name = "arithmetic-combinator", position = { 124, 40 } })
      local v_unwired = ctx.safe_spawn({ name = "inserter", position = { 120, 44 } })

      if v_comb and v_comb.valid and v_dec and v_dec.valid and v_ins and v_ins.valid
        and v_pump and v_pump.valid and v_lamp and v_lamp.valid and v_arith and v_arith.valid
        and v_unwired and v_unwired.valid
      then
        local v_cb = v_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
        local v_sec = v_cb and v_cb.get_section(1)
        if v_sec then
          v_sec.set_slot(1, { value = { type = "virtual", name = check_sig, quality = "normal", comparator = "=" }, min = 0 })
        end
        local v_dcb = v_dec.get_or_create_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
        if v_dcb then
          v_dcb.add_output({ signal = { type = "virtual", name = check_sig }, copy_count_from_input = false, constant = 1 })
        end
        ctx.wire_red(v_comb, v_ins)
        ctx.wire_red(v_comb, v_pump)
        ctx.wire_red(v_comb, v_lamp)
        ctx.wire_red(v_comb, v_arith)
        ctx.wire_red(v_comb, v_dec)

        assert(has_cand(context_search.find_candidates(v_ins, "item", 6, 16), "virtual", check_sig),
          "Expected wired inserter to suggest connected virtual/" .. check_sig)
        assert(has_cand(context_search.find_candidates(v_pump, "fluid", 6, 16), "virtual", check_sig),
          "Expected wired pump to suggest connected virtual/" .. check_sig)
        assert(has_cand(context_search.find_candidates(v_lamp, "both", 6, 16), "virtual", check_sig),
          "Expected wired lamp to suggest connected virtual/" .. check_sig)
        assert(has_cand(context_search.find_candidates(v_arith, "both", 6, 16), "virtual", check_sig),
          "Expected wired arithmetic combinator to suggest connected virtual/" .. check_sig)
        assert(not has_cand(context_search.find_candidates(v_unwired, "item", 6, 16), "virtual", check_sig),
          "Unwired inserter must NOT suggest nearby virtual/" .. check_sig)

        storage.condition_presets = storage.condition_presets or {}
        storage.condition_presets[player.index] = storage.condition_presets[player.index] or {}
        local prev_ins_presets = condition_presets.copy_preset_list(storage.condition_presets[player.index]["inserter:circuit"])
        local prev_pump_presets = condition_presets.copy_preset_list(storage.condition_presets[player.index]["pump:circuit"])
        local ok_v, err_v = pcall(function()
          condition_presets.record_cond_preset(player.index, "inserter:circuit", { comparator = ">", value = 0, stacks = false }, true)
          condition_presets.record_cond_preset(player.index, "pump:circuit", { comparator = ">", value = 0, stacks = false }, true)

          local ev_lmb_v = { button = defines.mouse_button_type.left, shift = false, control = false, alt = false } --[[@as any]]
          local pick_check = { mod = "fewer-clicks", action = "pick", sig_type = "virtual", sig_name = check_sig }
          local ins_map_v, ins_et_v = entity_config.get_gui_mapping(v_ins)
          local pump_map_v, pump_et_v = entity_config.get_gui_mapping(v_pump)
          if ins_map_v then
            entity_actions.handle_pick(player, v_ins, ins_et_v, ins_map_v, pick_check, ev_lmb_v)
            local icb = v_ins.get_control_behavior() --[[@as any]]
            assert(icb and icb.circuit_condition and icb.circuit_condition.first_signal
              and icb.circuit_condition.first_signal.type == "virtual"
              and icb.circuit_condition.first_signal.name == check_sig,
              "Expected virtual pick on wired inserter to set circuit_condition")
            if (v_ins.filter_slot_count or 0) > 0 then
              assert(v_ins.get_filter(1) == nil, "Virtual pick on wired inserter must not set an item filter")
            end
          end
          if pump_map_v then
            entity_actions.handle_pick(player, v_pump, pump_et_v, pump_map_v, pick_check, ev_lmb_v)
            local pcb = v_pump.get_control_behavior() --[[@as any]]
            assert(pcb and pcb.circuit_condition and pcb.circuit_condition.first_signal
              and pcb.circuit_condition.first_signal.type == "virtual"
              and pcb.circuit_condition.first_signal.name == check_sig,
              "Expected virtual pick on wired pump to set circuit_condition")
            if (v_pump.fluids_count or 0) >= 1 then
              assert(v_pump.get_fluid_filter(1) == nil, "Virtual pick on wired pump must not set a fluid filter")
            end
          end
        end)
        storage.condition_presets[player.index]["inserter:circuit"] = prev_ins_presets
        storage.condition_presets[player.index]["pump:circuit"] = prev_pump_presets
        if not ok_v then
          error(err_v)
        end
      end
    end

    -- 3) Hidden/internal helper entities must not contribute signals (while BFS still traverses through them).
    local real_comb = ctx.safe_spawn({ name = "constant-combinator", position = { 132, 40 } })
    local real_bridge_target = ctx.safe_spawn({ name = "constant-combinator", position = { 136, 40 } })
    if real_comb and real_comb.valid and real_bridge_target and real_bridge_target.valid then
      assert(entity_util.is_hidden_entity(real_comb) == false,
        "Visible constant-combinator must not be classified as hidden")
      if prototypes.entity["infinity-pipe"] then
        local ip = ctx.safe_spawn({ name = "infinity-pipe", position = { 132, 44 } })
        if ip and ip.valid then
          assert(entity_util.is_hidden_entity(ip) == false, "Selectable infinity-pipe must not be classified as hidden")
        end
      end
      if prototypes.entity["loader"] then
        local ld = ctx.safe_spawn({ name = "loader", position = { 134, 44 } })
        if ld and ld.valid then
          assert(entity_util.is_hidden_entity(ld) == false, "Selectable loader must not be classified as hidden")
        end
      end
      if prototypes.entity["cybersyn2-proxy-chest"] then
        local pc = ctx.safe_spawn({ name = "cybersyn2-proxy-chest", position = { 136, 44 } })
        if pc and pc.valid then
          assert(entity_util.is_hidden_entity(pc) == true, "Zero-selection-box cybersyn2-proxy-chest must be classified as hidden")
        end
      end
      if prototypes.entity["nullius-mirror-chimney-1"] then
        local mc = ctx.safe_spawn({ name = "nullius-mirror-chimney-1", position = { 138, 44 } })
        if mc and mc.valid then
          assert(entity_util.is_hidden_entity(mc) == false, "Selectable nullius-mirror-chimney-1 must not be classified as hidden")
        end
      end

      local hidden_name = (prototypes.entity["things-constant-combinator-invisible"] and "things-constant-combinator-invisible")
        or (prototypes.entity["things-decider-combinator-invisible"] and "things-decider-combinator-invisible")
        or nil
      if hidden_name and prototypes.virtual_signal and prototypes.virtual_signal["signal-Z"] and prototypes.virtual_signal["signal-Y"] then
        local h_ent = ctx.safe_spawn({ name = hidden_name, position = { 134, 40 } })
        if h_ent and h_ent.valid then
          assert(entity_util.is_hidden_entity(h_ent) == true,
            "Internal helper entity '" .. hidden_name .. "' must be classified as hidden")
          if hidden_name == "things-constant-combinator-invisible" then
            local hcb = h_ent.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
            local hsec = hcb and hcb.get_section(1)
            if hsec then
              hsec.set_slot(1, { value = { type = "virtual", name = "signal-Z", quality = "normal", comparator = "=" }, min = 0 })
            end
          else
            local hcb = h_ent.get_or_create_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
            if hcb then
              hcb.add_output({ signal = { type = "virtual", name = "signal-Z" }, copy_count_from_input = false, constant = 1 })
            end
          end
          local tcb = real_bridge_target.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
          local tsec = tcb and tcb.get_section(1)
          if tsec then
            tsec.set_slot(1, { value = { type = "virtual", name = "signal-Y", quality = "normal", comparator = "=" }, min = 0 })
          end
          ctx.wire_red(real_comb, h_ent)
          ctx.wire_red(h_ent, real_bridge_target)

          local rc_cands = context_search.find_candidates(real_comb, "both", 8, 16)
          local found_z = false
          local found_y = false
          for _, c in ipairs(rc_cands) do
            if c.type == "virtual" and c.name == "signal-Z" then found_z = true end
            if c.type == "virtual" and c.name == "signal-Y" then found_y = true end
          end
          assert(not found_z, "Signals from hidden entity '" .. hidden_name .. "' must NOT appear in candidates")
          assert(found_y, "BFS must still traverse through hidden entity to reach real combinator signals")
        end
      end
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "exercise_synthetic_entity_guis",
  description = "Full hover/click/preset/text-input sweep across synthetic fixture entities",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end
    local fx = ctx.build_synthetic_fixture()
    local stats = { entities_opened = 0, panels_rendered = 0, hovers = 0, clicks = 0, text_commits = 0 }
    for _, ent in ipairs(fx.spawned) do
      if ent.valid and ent ~= fx.asm and ent ~= fx.tank then
        ctx.exercise_entity_gui(player, ent, stats, true)
      end
    end
    assert(stats.panels_rendered > 0, "Expected at least one rendered fewer_clicks_panel")
    assert(stats.hovers > 0, "Expected GUI hover coverage > 0")
    assert(stats.clicks > 0, "Expected GUI click coverage > 0")
    assert(stats.text_commits > 0, "Expected GUI text input coverage > 0")
    return true, string.format("opened=%d panels=%d hovers=%d clicks=%d inputs=%d",
      stats.entities_opened, stats.panels_rendered, stats.hovers, stats.clicks, stats.text_commits)
  end,
})

return {
  name = "gui_panel_and_presets",
  description = "Interactive GUI panel shape, preset state machine, warning UI, virtual signals, and full click sweep",
  cases = cases,
}
