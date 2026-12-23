-- Context search, request preset evaluation, entity mappings/actions, station tooltips, and non-requestable signals.

local entity_util = require("scripts.common.entity_util")
local context_search = require("scripts.search.context_search")
local packing = require("scripts.search.packing")
local reservoir_check = require("scripts.station.reservoir_check")
local station_stacks = require("scripts.station.stacks")
local entity_config = require("scripts.gui.entity_config")
local entity_actions = require("scripts.gui.entity_actions")
local request_presets = require("scripts.gui.request_presets")

local cases = {}

table.insert(cases, {
  name = "request_preset_eval_and_formatting",
  description = "Request preset evaluation for items, combinators, ingredients, and tooltip text formatting",
  run = function(ctx)
    local req_chest = ctx.safe_spawn({ name = "requester-chest", position = { -4, 0 } })
    if not (req_chest and req_chest.valid) then
      return true, "skipped (no requester-chest)"
    end
    local r_cap = request_presets.get_robot_stack_size(req_chest, "player")
    assert(type(r_cap) == "number" and r_cap >= 1, "get_robot_stack_size returned invalid value")
    if prototypes.item["iron-gear-wheel"] and prototypes.recipe["iron-gear-wheel"] then
      local gear_rec = prototypes.recipe["iron-gear-wheel"]
      local q_item_c = request_presets.eval_for_item({ expr = "20/c" }, req_chest, "player", "iron-gear-wheel", r_cap)
      assert(q_item_c == 20, "eval_for_item 20/c expected c=1 -> 20, got " .. tostring(q_item_c))
      local q_item_i = request_presets.eval_for_item({ expr = "5i" }, req_chest, "player", "iron-gear-wheel", r_cap)
      assert(q_item_i == 5, "eval_for_item 5i expected i=1 -> 5, got " .. tostring(q_item_i))
      local q_comb_c = request_presets.eval_for_combinator_signal({ expr = "-20/c" }, req_chest, "player", "item", "iron-gear-wheel", r_cap)
      assert(q_comb_c == -20, "eval_for_combinator_signal -20/c expected c=1 -> -20, got " .. tostring(q_comb_c))
      local q_comb_i = request_presets.eval_for_combinator_signal({ expr = "-5i" }, req_chest, "player", "item", "iron-gear-wheel", r_cap)
      assert(q_comb_i == -5, "eval_for_combinator_signal -5i expected i=1 -> -5, got " .. tostring(q_comb_i))
      local plate_ing = nil
      for _, ing in ipairs(gear_rec.ingredients) do
        if ing.type == "item" and ing.name == "iron-plate" then
          plate_ing = ing
          break
        end
      end
      if plate_ing then
        local q_ing_c = request_presets.eval_for_ingredient({ expr = "20/c" }, plate_ing, gear_rec, r_cap)
        assert(q_ing_c == 40, "eval_for_ingredient 20/c on iron-gear-wheel expected 40, got " .. tostring(q_ing_c))
        local q_ing = request_presets.eval_for_ingredient({ expr = "i * (10 / c)" }, plate_ing, gear_rec, r_cap)
        assert(q_ing == 40, "eval_for_ingredient i*(10/c) on iron-plate expected 40, got " .. tostring(q_ing))
        local q_min = request_presets.eval_for_ingredient({ expr = "min(2r + 1, s/2 + 1)" }, plate_ing, gear_rec, 2)
        assert(q_min == 5, "eval_for_ingredient min(2r+1, s/2+1) expected 5, got " .. tostring(q_min))
        local q_comb_ing = request_presets.eval_for_combinator_ingredient({ expr = "-i * (10 / c)" }, plate_ing, gear_rec, r_cap)
        assert(q_comb_ing == -40, "eval_for_combinator_ingredient -i*(10/c) expected -40, got " .. tostring(q_comb_ing))
        local first_ing = request_presets.find_first_item_ingredient(gear_rec)
        assert(first_ing and first_ing.name == "iron-plate", "find_first_item_ingredient failed for iron-gear-wheel")
        local ing_tip = request_presets.format_ingredient_action_text({ expr = "10i/c" }, first_ing, gear_rec, r_cap, "normal")
        assert(ing_tip:find("[item=iron-plate]", 1, true) and ing_tip:find("40", 1, true) and ing_tip:find("<- 10 * 2 / 0.5", 1, true),
          "format_ingredient_action_text mismatch: " .. tostring(ing_tip))
        local comb_ing_tip = request_presets.format_combinator_ingredient_action_text({ expr = "-10i/c" }, first_ing, gear_rec, r_cap, "normal")
        assert(comb_ing_tip:find("[item=iron-plate]", 1, true) and comb_ing_tip:find("-40", 1, true) and comb_ing_tip:find("<- -10 * 2 / 0.5", 1, true),
          "format_combinator_ingredient_action_text mismatch: " .. tostring(comb_ing_tip))
        local fallback_tip = request_presets.format_ingredient_action_text({ expr = "min(i, s)" }, nil, nil, r_cap, "normal")
        assert(fallback_tip == "[color=#ffe6c0]min(i, s)[/color]", "format_ingredient_action_text fallback mismatch: " .. tostring(fallback_tip))
      end
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "entity_config_and_actions_chests_and_mine",
  description = "GUI mappings, 1-slot storage filter replace/clear, requester filter lookup, and circuit condition roundtrip",
  run = function(ctx)
    local fx = ctx.build_synthetic_fixture()
    local function assert_cond_roundtrip(ent, label)
      if not (ent and ent.valid) then
        return
      end
      local map = entity_config.get_gui_mapping(ent)
      assert(map ~= nil, "Expected gui mapping for wired " .. label)
      local set_ok = entity_actions.set_entity_condition(ent, map, "circuit", "item", "iron-plate", ">", 5, "normal")
      assert(set_ok, "set_entity_condition failed for " .. label)
      local cb = ent.get_control_behavior() --[[@as any]]
      assert(cb and cb.valid, "Missing control behavior after set_entity_condition on " .. label)
      assert(cb.circuit_condition_enabled == true, "circuit_condition_enabled not true on " .. label)
      assert(cb.circuit_condition and cb.circuit_condition.first_signal and cb.circuit_condition.first_signal.name == "iron-plate",
        "circuit_condition.first_signal not written on " .. label)
      entity_actions.clear_entity_condition(ent, map, "circuit")
      assert(cb.circuit_condition_enabled == false, "circuit_condition_enabled not cleared on " .. label)
      local cleared_sig = cb.circuit_condition and cb.circuit_condition.first_signal or nil
      assert(cleared_sig == nil, "circuit_condition.first_signal not cleared on " .. label)
    end

    if fx.sto_chest and fx.sto_chest.valid then
      local map, etype = entity_config.get_gui_mapping(fx.sto_chest)
      assert(map ~= nil and etype == "logistic-container" and map.logistic_mode == "storage", "Unwired storage-chest mapping mismatch")
      assert(entity_config.get_cond_watch_mapping(fx.sto_chest) ~= nil, "storage-chest missing cond_watch_mapping")
      if prototypes.item["iron-plate"] and prototypes.item["copper-plate"] then
        fx.sto_chest.set_filter(1, nil)
        assert(entity_actions.toggle_slot_filter(fx.sto_chest, "logistic-container", "iron-plate", "normal") == true, "storage-chest set filter failed")
        assert(entity_util.extract_filter_name(fx.sto_chest.get_filter(1)) == "iron-plate", "storage-chest filter not iron-plate")
        local first_name = entity_config.find_entity_first_item_filter(fx.sto_chest, "logistic-container")
        assert(first_name == "iron-plate", "find_entity_first_item_filter mismatch on storage-chest: " .. tostring(first_name))
        assert(entity_actions.toggle_slot_filter(fx.sto_chest, "logistic-container", "copper-plate", "normal") == true, "storage-chest replace filter failed")
        assert(entity_util.extract_filter_name(fx.sto_chest.get_filter(1)) == "copper-plate", "storage-chest filter did not replace with copper-plate")
        assert(entity_actions.toggle_slot_filter(fx.sto_chest, "logistic-container", "copper-plate", "normal") == true, "storage-chest clear filter failed")
        assert(fx.sto_chest.get_filter(1) == nil, "storage-chest filter did not clear")
        entity_actions.toggle_slot_filter(fx.sto_chest, "logistic-container", "iron-plate", "normal")
      end
    end
    if fx.req_chest and fx.req_chest.valid then
      local map = entity_config.get_gui_mapping(fx.req_chest)
      assert(map ~= nil and map.has_requests == true, "requester-chest missing has_requests mapping")
      if prototypes.item["iron-plate"] then
        local secs = fx.req_chest.get_logistic_sections()
        if secs and secs.valid then
          local sec = secs.sections[1] or secs.add_section()
          if sec then
            sec.set_slot(1, { value = { type = "item", name = "iron-plate", quality = "normal", comparator = "=" }, min = 10 })
            local first_req = entity_config.find_entity_first_item_filter(fx.req_chest, "logistic-container")
            assert(first_req == "iron-plate", "find_entity_first_item_filter mismatch on requester-chest: " .. tostring(first_req))
            sec.clear_slot(1)
          end
        end
      end
    end
    if fx.buf_chest and fx.buf_chest.valid then
      local map = entity_config.get_gui_mapping(fx.buf_chest)
      assert(map ~= nil and map.has_requests == true, "buffer-chest missing has_requests mapping")
    end
    if fx.pp_chest and fx.pp_chest.valid then
      assert(entity_config.get_gui_mapping(fx.pp_chest) == nil, "Unwired passive-provider-chest should have nil gui mapping")
      assert(entity_config.get_cond_watch_mapping(fx.pp_chest) ~= nil, "passive-provider-chest missing cond_watch_mapping")
    end
    if fx.ap_chest and fx.ap_chest.valid then
      assert(entity_config.get_gui_mapping(fx.ap_chest) == nil, "Unwired active-provider-chest should have nil gui mapping")
      assert(entity_config.get_cond_watch_mapping(fx.ap_chest) ~= nil, "active-provider-chest missing cond_watch_mapping")
    end
    if fx.pp_chest_wired and fx.pp_chest_wired.valid then
      local map = entity_config.get_gui_mapping(fx.pp_chest_wired)
      assert(map ~= nil and map.generic == true, "Wired passive-provider-chest should have generic mapping")
    end
    if fx.ap_chest_wired and fx.ap_chest_wired.valid then
      local map = entity_config.get_gui_mapping(fx.ap_chest_wired)
      assert(map ~= nil and map.generic == true, "Wired active-provider-chest should have generic mapping")
    end
    if fx.mine_plain and fx.mine_plain.valid then
      assert(entity_config.get_gui_mapping(fx.mine_plain) == nil, "Unwired land-mine should have nil gui mapping")
      assert(entity_config.get_cond_watch_mapping(fx.mine_plain) ~= nil, "land-mine missing cond_watch_mapping")
    end
    if fx.mine_wired and fx.mine_wired.valid then
      local map = entity_config.get_gui_mapping(fx.mine_wired)
      assert(map ~= nil and map.generic == true, "Wired land-mine should have generic mapping")
    end

    assert_cond_roundtrip(fx.sto_chest_wired, "storage-chest")
    assert_cond_roundtrip(fx.pp_chest_wired, "passive-provider-chest")
    assert_cond_roundtrip(fx.ap_chest_wired, "active-provider-chest")
    assert_cond_roundtrip(fx.req_chest_wired, "requester-chest")
    assert_cond_roundtrip(fx.buf_chest_wired, "buffer-chest")
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "context_search_and_station_checks",
  description = "Candidate search across all synthetic entity types, block ingredients, and conversion-recipe guard",
  run = function(ctx)
    local fx = ctx.build_synthetic_fixture()
    local check_list = {
      { fx.pump_empty, "fluid" },
      { fx.pump_wired, "fluid" },
      { fx.ins_wired, "item" },
      { fx.ins_filtered, "item" },
      { fx.ins_log, "item" },
      { fx.ins_plain, "item" },
      { fx.req_chest, "item" },
      { fx.buf_chest, "item" },
      { fx.sto_chest, "item" },
      { fx.sto_chest_wired, "item" },
      { fx.pp_chest, "both" },
      { fx.pp_chest_wired, "both" },
      { fx.ap_chest, "both" },
      { fx.ap_chest_wired, "both" },
      { fx.req_chest_wired, "item" },
      { fx.buf_chest_wired, "item" },
      { fx.mine_wired, "both" },
      { fx.comb, "both" },
      { fx.arith, "both" },
      { fx.decider, "both" },
      { fx.splitter, "item" },
      { fx.lamp, "both" },
    }
    local queries = 0
    for _, pair in ipairs(check_list) do
      local ent, mode = pair[1], pair[2]
      if ent and ent.valid then
        local cands = context_search.find_candidates(ent, mode, 24, 16, nil)
        assert(type(cands) == "table", "find_candidates did not return table for " .. ent.name)
        queries = queries + 1
      end
    end

    if fx.comb and fx.comb.valid then
      local net_ing, all_ing = context_search.find_nearby_block_ingredients(fx.comb, 24)
      assert(type(net_ing) == "table" and type(all_ing) == "table", "block ingredients failed")
      reservoir_check.evaluate_combinator(fx.comb)
    end
    if prototypes.item["iron-gear-wheel"] then
      context_search.find_recipe_for_signal(fx.comb or fx.req_chest, "player", "item", "iron-gear-wheel", 24, true)
      assert(packing.is_conversion_recipe("iron-gear-wheel") == false, "iron-gear-wheel must not be classified as conversion recipe")
    end
    return true, string.format("queries=%d", queries)
  end,
})

table.insert(cases, {
  name = "station_tooltip_si_formatting",
  description = "Station tooltip SI formatting for exact and fractional stack lines",
  run = function()
    local tip = station_stacks.format_tooltip({
      mod_id = "cs2",
      hub_role = "station",
      is_stacked = true,
      wire_color = "red",
      provide_only = false,
      is_cap_mode = false,
      all_items_cap = 0,
      total_slots = 300,
      other_slots = 0,
      entries = {
        { name = "electronic-circuit", items = 40000, slots = 200, exact = 200 },
        { name = "iron-plate", items = 1500, slots = 15, exact = 15.2 },
        { name = "copper-plate", items = 500, slots = 5, exact = 5 },
      },
    })
    local found_exact_40k = false
    local found_frac_1500 = false
    local found_exact_500 = false
    local function scan_tip(node)
      if type(node) ~= "table" then
        return
      end
      if node[1] == "fewer-clicks.station-tip-item-exact" and node[5] == "40k" then
        found_exact_40k = true
      elseif node[1] == "fewer-clicks.station-tip-item-frac" and node[6] == "1.5k" then
        found_frac_1500 = true
      elseif node[1] == "fewer-clicks.station-tip-item-exact" and node[5] == "500" then
        found_exact_500 = true
      end
      for i = 1, #node do
        scan_tip(node[i])
      end
    end
    scan_tip(tip)
    assert(found_exact_40k, "Expected exact station tooltip entry formatted as 40k")
    assert(found_frac_1500, "Expected fractional station tooltip entry formatted as 1.5k")
    assert(found_exact_500, "Expected exact station tooltip entry formatted as 500")
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "non_requestable_combinator_signals",
  description = "Non-requestable constant combinator signal detection, crafter exemption, and 1-click fix",
  run = function(ctx)
    local nr_comb = ctx.safe_spawn({ name = "constant-combinator", position = { -8, -4 } })
    if not (nr_comb and nr_comb.valid and prototypes.recipe["iron-gear-wheel"] and prototypes.item["iron-gear-wheel"]) then
      return true, "skipped (missing iron-gear-wheel)"
    end
    local cb_nr = nr_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
    local sec_nr = cb_nr and cb_nr.get_section(1)
    if not sec_nr then
      return true, "skipped (no section)"
    end

    sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = -40 })
    local bad = entity_config.find_non_requestable_combinator_signals(nr_comb, false)
    assert(#bad == 1 and bad[1].type == "recipe" and bad[1].name == "iron-gear-wheel",
      "Expected 1 non-requestable recipe signal")
    assert(bad[1].replacement and bad[1].replacement.type == "item" and bad[1].replacement.name == "iron-gear-wheel",
      "Expected item/iron-gear-wheel replacement for recipe/iron-gear-wheel")

    sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = 1 })
    local nr_asm = ctx.safe_spawn({ name = "assembling-machine-1", position = { -10, -4 } })
    if nr_asm and nr_asm.valid then
      ctx.wire_red(nr_comb, nr_asm)
      local bad_exempt = entity_config.find_non_requestable_combinator_signals(nr_comb, false)
      assert(#bad_exempt == 0, "Positive recipe signal wired to crafter should be exempted")
      local bad_station = entity_config.find_non_requestable_combinator_signals(nr_comb, true)
      assert(#bad_station == 1, "Recipe signal on station combinator must NOT be exempted")
    end

    sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = -40 })
    local fixed = entity_actions.fix_non_requestable_signal(nr_comb, bad[1].sec_index, bad[1].slot_index, bad[1].replacement, false)
    assert(fixed == true, "fix_non_requestable_signal failed")
    local after_flt = sec_nr.get_slot(1)
    assert(after_flt and after_flt.value and (after_flt.value.type or "item") == "item"
      and after_flt.value.name == "iron-gear-wheel" and after_flt.min == -40,
      "fix_non_requestable_signal did not swap to item/iron-gear-wheel with min=-40")
    assert(#entity_config.find_non_requestable_combinator_signals(nr_comb, false) == 0,
      "Expected 0 warnings after fixing non-requestable signal")
    sec_nr.clear_slot(1)
    return true, "ok"
  end,
})

return {
  name = "context_search_and_station",
  description = "Context search, request preset evaluation, entity mappings/actions, station tooltips, and non-requestable signals",
  cases = cases,
}
