-- Headless runtime smoke test suite for Fewer Clicks.
-- Loaded only when `workspace-smoke-harness` is active (never shipped in release zips).

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local context_search = require("scripts.search.context_search")
local reservoir_check = require("scripts.station.reservoir_check")
local entity_config = require("scripts.gui.entity_config")
local entity_actions = require("scripts.gui.entity_actions")
local condition_parser = require("scripts.gui.condition_parser")
local condition_presets = require("scripts.gui.condition_presets")
local request_expr = require("scripts.gui.request_expr")
local request_presets = require("scripts.gui.request_presets")
local controller = require("scripts.gui.controller")

local function collect_elements(root, out)
  if not (root and root.valid) then
    return
  end
  local tags = root.tags
  if tags and tags.mod == "fewer-clicks" then
    out[#out + 1] = root
  end
  for _, child in ipairs(root.children) do
    collect_elements(child, out)
  end
end

local function find_panel_elements(player)
  local panel = player.gui.relative["fewer_clicks_panel"]
  if not (panel and panel.valid) then
    return nil, {}
  end
  local list = {}
  collect_elements(panel, list)
  return panel, list
end

local function find_first_action_el(player, action)
  local panel, list = find_panel_elements(player)
  if not panel then
    return nil
  end
  for _, el in ipairs(list) do
    if el.valid and el.tags and el.tags.action == action then
      return el
    end
  end
  return nil
end

local function wire_red(a, b, conn_a, conn_b)
  local id_a = conn_a or defines.wire_connector_id.circuit_red
  local id_b = conn_b or defines.wire_connector_id.circuit_red
  local ca = a and a.valid and a.get_wire_connector(id_a, true)
  local cb = b and b.valid and b.get_wire_connector(id_b, true)
  if ca and cb then
    ca.connect_to(cb, false)
  end
end

local function safe_spawn(surface, spec)
  if not (spec.name and prototypes.entity[spec.name]) then
    return nil
  end
  return surface.create_entity({
    name = spec.name,
    position = spec.position,
    force = spec.force or "player",
    direction = spec.direction or defines.direction.north,
    raise_built = false,
  })
end

local function make_click_event(player_index, el, button, shift, control)
  return {
    name = defines.events.on_gui_click,
    tick = game.tick,
    player_index = player_index,
    element = el,
    button = button or defines.mouse_button_type.left,
    alt = false,
    control = control == true,
    shift = shift == true,
  }
end

local function open_entity_gui(player, entity)
  local ev = {
    name = defines.events.on_gui_opened,
    tick = game.tick,
    player_index = player.index,
    gui_type = defines.gui_type.entity,
    entity = entity,
  }
  controller.on_gui_opened(ev)
  reservoir_check.on_gui_opened(ev)
end

local function close_entity_gui(player, entity)
  local ev = {
    name = defines.events.on_gui_closed,
    tick = game.tick,
    player_index = player.index,
    gui_type = defines.gui_type.entity,
    entity = entity,
  }
  controller.on_gui_closed(ev)
  reservoir_check.on_gui_closed(ev)
end

local function exercise_entity_gui(player, entity, stats, full_clicks)
  if not (entity and entity.valid) then
    return
  end

  open_entity_gui(player, entity)
  stats.entities_opened = stats.entities_opened + 1

  local panel, elems = find_panel_elements(player)
  if not panel then
    close_entity_gui(player, entity)
    return
  end
  stats.panels_rendered = stats.panels_rendered + 1

  -- Hover first up to 4 pick icons (exercises lazy recipe preview & tooltip paths).
  local hovered = 0
  for _, el in ipairs(elems) do
    if el.valid and el.tags and el.tags.action == "pick" then
      controller.on_gui_hover({
        name = defines.events.on_gui_hover,
        tick = game.tick,
        player_index = player.index,
        element = el,
      })
      stats.hovers = stats.hovers + 1
      if hovered == 0 and full_clicks then
        controller.on_pipette({
          name = 0 --[[@as defines.events]],
          input_name = "fewer-clicks-pipette",
          tick = game.tick,
          player_index = player.index,
          cursor_position = { 0, 0 },
          cursor_display_location = { 0, 0 },
          in_gui = true,
        })
        pcall(function() player.clear_cursor() end)
      end
      controller.on_gui_leave({
        name = defines.events.on_gui_leave,
        tick = game.tick,
        player_index = player.index,
        element = el,
      })
      hovered = hovered + 1
      if hovered >= (full_clicks and 4 or 3) then
        break
      end
    end
  end

  if full_clicks then
    -- Exercise pick clicks across LMB, RMB, Shift+LMB, Shift+RMB, Ctrl+RMB.
    -- Re-query element each time because M.render() destroys/recreates the panel.
    local combos = {
      { defines.mouse_button_type.left, false, false },
      { defines.mouse_button_type.right, false, false },
      { defines.mouse_button_type.left, true, false },
      { defines.mouse_button_type.right, true, false },
      { defines.mouse_button_type.right, false, true },
    }
    for _, c in ipairs(combos) do
      local pick_el = find_first_action_el(player, "pick")
      if pick_el then
        controller.on_gui_click(make_click_event(player.index, pick_el, c[1], c[2], c[3]))
        stats.clicks = stats.clicks + 1
      end
    end

    -- Exercise condition preset chip clicks (apply, pin A, pin B, lock/unlock).
    local chip_combos = {
      { defines.mouse_button_type.left, false, false },
      { defines.mouse_button_type.left, true, false },
      { defines.mouse_button_type.right, true, false },
      { defines.mouse_button_type.left, false, true },
      { defines.mouse_button_type.left, false, true },
    }
    for _, c in ipairs(chip_combos) do
      local chip = find_first_action_el(player, "cond_preset_apply")
      if chip then
        controller.on_gui_click(make_click_event(player.index, chip, c[1], c[2], c[3]))
        stats.clicks = stats.clicks + 1
      end
    end

    -- Exercise request preset chip clicks (activate, pin A, pin B, lock/unlock).
    for _, c in ipairs(chip_combos) do
      local chip = find_first_action_el(player, "req_preset_select")
      if chip then
        controller.on_gui_click(make_click_event(player.index, chip, c[1], c[2], c[3]))
        stats.clicks = stats.clicks + 1
      end
    end

    -- Exercise block ingredients button if present.
    local block_btn = find_first_action_el(player, "add_block_ingredients")
    if block_btn then
      controller.on_gui_click(make_click_event(player.index, block_btn, defines.mouse_button_type.left, false, false))
      stats.clicks = stats.clicks + 1
    end

    -- Exercise condition preset input field with sample syntax forms.
    local preset_inputs = { "<1x", ">=2", "any<2x", "[signal-check]>=1" }
    for _, txt in ipairs(preset_inputs) do
      local inp = find_first_action_el(player, "cond_preset_input")
      if not inp then
        break
      end
      inp.text = txt
      controller.on_gui_click(make_click_event(player.index, inp, defines.mouse_button_type.left, false, false))
      controller.on_gui_text_changed({
        name = defines.events.on_gui_text_changed,
        tick = game.tick,
        player_index = player.index,
        element = inp,
        text = txt,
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
      stats.text_commits = stats.text_commits + 1
    end

    -- Exercise request/combinator preset input field with sample expression forms.
    local req_inputs = (entity.type == "constant-combinator")
      and { "-10s", "-50k", "max(-i, -2r, -10)" }
      or { "min(2r + 1, s/2 + 1)", "max(i, 2r, s/4, 10)" }
    for _, txt in ipairs(req_inputs) do
      local inp = find_first_action_el(player, "req_preset_input")
      if not inp then
        break
      end
      inp.text = txt
      controller.on_gui_click(make_click_event(player.index, inp, defines.mouse_button_type.left, false, false))
      controller.on_gui_text_changed({
        name = defines.events.on_gui_text_changed,
        tick = game.tick,
        player_index = player.index,
        element = inp,
        text = txt,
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
      stats.text_commits = stats.text_commits + 1
    end
  end

  close_entity_gui(player, entity)
  local leftover = player.gui.relative["fewer_clicks_panel"]
  assert(not (leftover and leftover.valid), "Panel was not destroyed after closing entity " .. entity.name)
end

local function verify_auto_save_gate(player, ins_wired)
  if not (player and player.valid and ins_wired and ins_wired.valid) then
    return
  end
  local orig_setting = player.mod_settings["fewer-clicks-auto-save-presets"]
  local prev_val = orig_setting and orig_setting.value or false

  player.mod_settings["fewer-clicks-auto-save-presets"] = { value = false }
  local snap_before = 0
  if storage.condition_presets and storage.condition_presets[player.index] and storage.condition_presets[player.index]["inserter:circuit"] then
    snap_before = #storage.condition_presets[player.index]["inserter:circuit"]
  end

  open_entity_gui(player, ins_wired)
  local cb = ins_wired.get_or_create_control_behavior()
  cb.circuit_enable_disable = true
  cb.circuit_condition = {
    first_signal = { type = "item", name = "iron-plate" },
    comparator = "<",
    constant = 12345,
  }
  close_entity_gui(player, ins_wired)

  local list_after = storage.condition_presets
    and storage.condition_presets[player.index]
    and storage.condition_presets[player.index]["inserter:circuit"]
    or {}
  for _, p in ipairs(list_after) do
    assert(p.value ~= 12345, "Auto-save recorded vanilla UI edit even though fewer-clicks-auto-save-presets=false")
  end
  assert(#list_after == snap_before or snap_before == 0, "Preset count unexpectedly changed with auto-save disabled")

  player.mod_settings["fewer-clicks-auto-save-presets"] = { value = prev_val }
end

local function run_synthetic_suite(stats)
  local sname = "fc_smoke_test"
  if game.surfaces[sname] then
    game.delete_surface(sname)
  end
  local surf = game.create_surface(sname, { width = 64, height = 64 })
  surf.request_to_generate_chunks({ 0, 0 }, 2)
  surf.force_generate_chunk_requests()

  local spawned = {}
  local function add(spec)
    local ent = safe_spawn(surf, spec)
    if ent and ent.valid then
      spawned[#spawned + 1] = ent
    end
    return ent
  end

  -- Disconnected empty pump (must safely handle missing fluid segment).
  local pump_empty = add({ name = "pump", position = { -6, -4 }, direction = defines.direction.east })

  -- Connected fluid system + circuit wire for pump.
  local tank = add({ name = "storage-tank", position = { 0, -4 } })
  if tank and prototypes.fluid["water"] then
    tank.insert_fluid({ name = "water", amount = 10000 })
  end
  local pump_wired = add({ name = "pump", position = { 3, -4 }, direction = defines.direction.east })

  -- Assembler + recipe.
  local asm = add({ name = "assembling-machine-1", position = { 0, 0 } })
  if asm and prototypes.recipe["iron-gear-wheel"] then
    pcall(function() asm.set_recipe("iron-gear-wheel") end)
  end

  -- Constant combinator with water request wired to pump_wired & ins_wired.
  local comb = add({ name = "constant-combinator", position = { 4, -1 } })
  if comb then
    local cb = comb.get_or_create_control_behavior()
    local sec = cb and cb.get_section(1)
    if sec then
      if prototypes.fluid["water"] then
        sec.set_slot(1, { value = { type = "fluid", name = "water" }, min = -50000 })
      end
      if prototypes.item["iron-plate"] then
        sec.set_slot(2, { value = { type = "item", name = "iron-plate" }, min = -40 })
      end
    end
  end

  -- Inserters covering unfiltered+circuit, filtered+circuit, logistic-only, plain.
  local ins_wired = add({ name = "inserter", position = { -2, 0 }, direction = defines.direction.west })
  local ins_filtered = add({ name = "inserter", position = { 2, 0 }, direction = defines.direction.east })
  if ins_filtered and ins_filtered.filter_slot_count > 0 and prototypes.item["iron-plate"] then
    ins_filtered.use_filters = true
    ins_filtered.set_filter(1, { name = "iron-plate", quality = "normal", comparator = "=" })
  end
  local ins_log = add({ name = "inserter", position = { 0, 3 }, direction = defines.direction.south })
  if ins_log then
    local cb = ins_log.get_or_create_control_behavior()
    if cb then
      pcall(function() cb.connect_to_logistic_network = true end)
    end
  end
  local ins_plain = add({ name = "inserter", position = { -4, 3 }, direction = defines.direction.north })

  wire_red(comb, pump_wired)
  wire_red(comb, ins_wired)
  wire_red(comb, ins_filtered)

  -- Logistic containers across all chest modes.
  local roboport = add({ name = "roboport", position = { -6, -2 } })
  if roboport and roboport.valid and prototypes.item["logistic-robot"] then
    local rinv = roboport.get_inventory(defines.inventory.roboport_robot)
    if rinv and rinv.valid then
      pcall(function() rinv.insert({ name = "logistic-robot", count = 5 }) end)
    end
  end
  local req_chest = add({ name = "requester-chest", position = { -4, 0 } })
  local buf_chest = add({ name = "buffer-chest", position = { -6, 0 } })
  if req_chest and req_chest.valid then
    local r_cap = request_presets.get_robot_stack_size(req_chest, "player")
    assert(type(r_cap) == "number" and r_cap >= 1, "get_robot_stack_size returned invalid value")
    if prototypes.item["iron-gear-wheel"] and prototypes.recipe["iron-gear-wheel"] then
      local gear_rec = prototypes.recipe["iron-gear-wheel"]
      -- Single items always use c=1 and i=1.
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
  end
  local sto_chest = add({ name = "storage-chest", position = { -6, 2 } })
  if sto_chest and prototypes.item["iron-plate"] then
    pcall(function() sto_chest.set_filter(1, "iron-plate") end)
  end
  local sto_chest_wired = add({ name = "storage-chest", position = { -6, 4 } })
  local pp_chest = add({ name = "passive-provider-chest", position = { -4, 2 } })
  local pp_chest_wired = add({ name = "passive-provider-chest", position = { -4, 4 } })
  local ap_chest = add({ name = "active-provider-chest", position = { -2, 2 } })
  local ap_chest_wired = add({ name = "active-provider-chest", position = { -2, 4 } })
  local req_chest_wired = add({ name = "requester-chest", position = { -4, 6 } })
  local buf_chest_wired = add({ name = "buffer-chest", position = { -6, 6 } })
  local mine_plain = add({ name = "land-mine", position = { 2, -6 } })
  local mine_wired = add({ name = "land-mine", position = { 4, -6 } })
  wire_red(comb, sto_chest_wired)
  wire_red(comb, pp_chest_wired)
  wire_red(comb, ap_chest_wired)
  wire_red(comb, req_chest_wired)
  wire_red(comb, buf_chest_wired)
  wire_red(comb, mine_wired)

  -- Direct entity_config / entity_actions checks for logistic chests and land-mine.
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

  if sto_chest and sto_chest.valid then
    local map, etype = entity_config.get_gui_mapping(sto_chest)
    assert(map ~= nil and etype == "logistic-container" and map.logistic_mode == "storage", "Unwired storage-chest mapping mismatch")
    assert(entity_config.get_cond_watch_mapping(sto_chest) ~= nil, "storage-chest missing cond_watch_mapping")
    if prototypes.item["iron-plate"] and prototypes.item["copper-plate"] then
      sto_chest.set_filter(1, nil)
      assert(entity_actions.toggle_slot_filter(sto_chest, "logistic-container", "iron-plate", "normal") == true, "storage-chest set filter failed")
      assert(entity_util.extract_filter_name(sto_chest.get_filter(1)) == "iron-plate", "storage-chest filter not iron-plate")
      local first_name = entity_config.find_entity_first_item_filter(sto_chest, "logistic-container")
      assert(first_name == "iron-plate", "find_entity_first_item_filter mismatch on storage-chest: " .. tostring(first_name))
      -- 1-slot replacement in a single click.
      assert(entity_actions.toggle_slot_filter(sto_chest, "logistic-container", "copper-plate", "normal") == true, "storage-chest replace filter failed")
      assert(entity_util.extract_filter_name(sto_chest.get_filter(1)) == "copper-plate", "storage-chest filter did not replace with copper-plate")
      -- Clicking active item toggles it off.
      assert(entity_actions.toggle_slot_filter(sto_chest, "logistic-container", "copper-plate", "normal") == true, "storage-chest clear filter failed")
      assert(sto_chest.get_filter(1) == nil, "storage-chest filter did not clear")
      -- Restore iron-plate filter for downstream tests.
      entity_actions.toggle_slot_filter(sto_chest, "logistic-container", "iron-plate", "normal")
    end
  end
  if req_chest and req_chest.valid then
    local map = entity_config.get_gui_mapping(req_chest)
    assert(map ~= nil and map.has_requests == true, "requester-chest missing has_requests mapping")
    if prototypes.item["iron-plate"] then
      local secs = req_chest.get_logistic_sections()
      if secs and secs.valid then
        local sec = secs.sections[1] or secs.add_section()
        if sec then
          sec.set_slot(1, { value = { type = "item", name = "iron-plate", quality = "normal", comparator = "=" }, min = 10 })
          local first_req = entity_config.find_entity_first_item_filter(req_chest, "logistic-container")
          assert(first_req == "iron-plate", "find_entity_first_item_filter mismatch on requester-chest: " .. tostring(first_req))
          sec.clear_slot(1)
        end
      end
    end
  end
  if buf_chest and buf_chest.valid then
    local map = entity_config.get_gui_mapping(buf_chest)
    assert(map ~= nil and map.has_requests == true, "buffer-chest missing has_requests mapping")
  end
  if pp_chest and pp_chest.valid then
    assert(entity_config.get_gui_mapping(pp_chest) == nil, "Unwired passive-provider-chest should have nil gui mapping")
    assert(entity_config.get_cond_watch_mapping(pp_chest) ~= nil, "passive-provider-chest missing cond_watch_mapping")
  end
  if ap_chest and ap_chest.valid then
    assert(entity_config.get_gui_mapping(ap_chest) == nil, "Unwired active-provider-chest should have nil gui mapping")
    assert(entity_config.get_cond_watch_mapping(ap_chest) ~= nil, "active-provider-chest missing cond_watch_mapping")
  end
  if pp_chest_wired and pp_chest_wired.valid then
    local map = entity_config.get_gui_mapping(pp_chest_wired)
    assert(map ~= nil and map.generic == true, "Wired passive-provider-chest should have generic mapping")
  end
  if ap_chest_wired and ap_chest_wired.valid then
    local map = entity_config.get_gui_mapping(ap_chest_wired)
    assert(map ~= nil and map.generic == true, "Wired active-provider-chest should have generic mapping")
  end
  if mine_plain and mine_plain.valid then
    assert(entity_config.get_gui_mapping(mine_plain) == nil, "Unwired land-mine should have nil gui mapping")
    assert(entity_config.get_cond_watch_mapping(mine_plain) ~= nil, "land-mine missing cond_watch_mapping")
  end
  if mine_wired and mine_wired.valid then
    local map = entity_config.get_gui_mapping(mine_wired)
    assert(map ~= nil and map.generic == true, "Wired land-mine should have generic mapping")
  end

  assert_cond_roundtrip(sto_chest_wired, "storage-chest")
  assert_cond_roundtrip(pp_chest_wired, "passive-provider-chest")
  assert_cond_roundtrip(ap_chest_wired, "active-provider-chest")
  assert_cond_roundtrip(req_chest_wired, "requester-chest")
  assert_cond_roundtrip(buf_chest_wired, "buffer-chest")

  -- Combinators, splitter, lamp.
  local arith = add({ name = "arithmetic-combinator", position = { 5, 1 } })
  local decider = add({ name = "decider-combinator", position = { 5, 4 } })
  local splitter = add({ name = "splitter", position = { 0, 6 } })
  if splitter and prototypes.item["iron-plate"] then
    pcall(function() splitter.splitter_filter = "iron-plate" end)
  end
  local lamp = add({ name = "small-lamp", position = { 4, -3 } })
  wire_red(comb, lamp)
  wire_red(comb, arith, defines.wire_connector_id.circuit_red, defines.wire_connector_id.combinator_input_red)
  wire_red(comb, decider, defines.wire_connector_id.circuit_red, defines.wire_connector_id.combinator_input_red)

  -- Direct context_search + station_check checks (work even on 0-player maps).
  local check_list = {
    { pump_empty, "fluid" },
    { pump_wired, "fluid" },
    { ins_wired, "item" },
    { ins_filtered, "item" },
    { ins_log, "item" },
    { ins_plain, "item" },
    { req_chest, "item" },
    { buf_chest, "item" },
    { sto_chest, "item" },
    { sto_chest_wired, "item" },
    { pp_chest, "both" },
    { pp_chest_wired, "both" },
    { ap_chest, "both" },
    { ap_chest_wired, "both" },
    { req_chest_wired, "item" },
    { buf_chest_wired, "item" },
    { mine_wired, "both" },
    { comb, "both" },
    { arith, "both" },
    { decider, "both" },
    { splitter, "item" },
    { lamp, "both" },
  }
  for _, pair in ipairs(check_list) do
    local ent, mode = pair[1], pair[2]
    if ent and ent.valid then
      local cands = context_search.find_candidates(ent, mode, 24, 16, nil)
      assert(type(cands) == "table", "find_candidates did not return table for " .. ent.name)
      stats.context_queries = stats.context_queries + 1
    end
  end

  if comb and comb.valid then
    local net_ing, all_ing = context_search.find_nearby_block_ingredients(comb, 24)
    assert(type(net_ing) == "table" and type(all_ing) == "table", "block ingredients failed")
    reservoir_check.evaluate_combinator(comb)
    stats.station_checks = stats.station_checks + 1
  end
  if prototypes.item["iron-gear-wheel"] then
    context_search.find_recipe_for_signal(comb or req_chest, "player", "item", "iron-gear-wheel", 24, true)
  end

  -- Interactive GUI verification if a player exists on the map.
  local player = game.players[1]
  if player and player.valid then
    local function assert_panel_shape(ent, label, expect_panel, expect_cond, expect_req, expect_pick)
      if not (ent and ent.valid) then
        return
      end
      open_entity_gui(player, ent)
      local panel = find_panel_elements(player)
      if expect_panel then
        assert(panel ~= nil and panel.valid, "Expected panel for " .. label)
        local has_cond = find_first_action_el(player, "cond_preset_input") ~= nil
        local has_req = find_first_action_el(player, "req_preset_input") ~= nil
        local has_pick = find_first_action_el(player, "pick") ~= nil
        assert(has_cond == expect_cond, string.format("Panel cond_preset_input mismatch for %s: expected %s got %s", label, tostring(expect_cond), tostring(has_cond)))
        assert(has_req == expect_req, string.format("Panel req_preset_input mismatch for %s: expected %s got %s", label, tostring(expect_req), tostring(has_req)))
        if expect_pick ~= nil then
          assert(has_pick == expect_pick, string.format("Panel pick mismatch for %s: expected %s got %s", label, tostring(expect_pick), tostring(has_pick)))
        end
      else
        assert(panel == nil, "Expected NO panel for " .. label)
      end
      close_entity_gui(player, ent)
    end

    assert_panel_shape(sto_chest, "unwired storage-chest", true, false, false, true)
    assert_panel_shape(sto_chest_wired, "wired storage-chest", true, true, false, true)
    assert_panel_shape(pp_chest, "unwired passive-provider-chest", false, false, false, nil)
    assert_panel_shape(ap_chest, "unwired active-provider-chest", false, false, false, nil)
    assert_panel_shape(pp_chest_wired, "wired passive-provider-chest", true, true, false, nil)
    assert_panel_shape(ap_chest_wired, "wired active-provider-chest", true, true, false, nil)
    assert_panel_shape(req_chest_wired, "wired requester-chest", true, true, true, nil)
    assert_panel_shape(buf_chest_wired, "wired buffer-chest", true, true, true, nil)
    assert_panel_shape(mine_plain, "unwired land-mine", false, false, false, nil)
    assert_panel_shape(mine_wired, "wired land-mine", true, true, false, nil)

    -- Direct state-machine test: selecting a preset on an empty entity activates only;
    -- once a signal is selected, clicking presets evaluates and updates immediately.
    if ins_wired and ins_wired.valid then
      local map, etype = entity_config.get_gui_mapping(ins_wired)
      assert(map ~= nil, "Expected gui mapping for wired inserter")
      entity_actions.clear_entity_condition(ins_wired, map, "circuit")
      local prev_ins_presets = storage.condition_presets and storage.condition_presets[player.index] and condition_presets.copy_preset_list(storage.condition_presets[player.index]["inserter:circuit"]) or nil
      if storage.condition_presets then
        storage.condition_presets[player.index] = storage.condition_presets[player.index] or {}
        storage.condition_presets[player.index]["inserter:circuit"] = nil
      end

      local ok_sm, err_sm = pcall(function()
        -- Ensure empty state refuses preset application without explicit signal.
        local p_formula = condition_parser.parse_condition_preset("<2s", true)
        assert(p_formula ~= nil and p_formula.expr == "2s", "Expected <2s formula preset")
        assert(entity_actions.apply_cond_preset_to_entity(player, ins_wired, etype, map, p_formula, false) == false,
          "apply_cond_preset_to_entity must not mutate empty entity")
        local cb0 = ins_wired.get_control_behavior()
        assert(not (cb0 and cb0.valid and cb0.circuit_enable_disable), "Empty inserter must remain disabled")

        open_entity_gui(player, ins_wired)
        -- Chip 2 is seeded `<1x`; clicking it on empty entity must activate it WITHOUT enabling condition.
        local _, elems = find_panel_elements(player)
        local chip2 = nil
        for _, el in ipairs(elems) do
          if el.valid and el.tags and el.tags.action == "cond_preset_apply" and el.tags.index == 2 then
            chip2 = el
            break
          end
        end
        assert(chip2 ~= nil, "Expected seeded chip 2 on wired inserter")
        controller.on_gui_click(make_click_event(player.index, chip2, defines.mouse_button_type.left, false, false))
        local active_after = condition_presets.get_active_preset(player.index, "inserter:circuit")
        assert(active_after.comparator == "<" and active_after.stacks == true and active_after.value == 1,
          "Clicking chip 2 did not activate <1x preset")
        local cb1 = ins_wired.get_control_behavior()
        assert(not (cb1 and cb1.valid and cb1.circuit_enable_disable),
          "Selecting preset chip on empty inserter must not enable condition")

        -- Now RMB on a pick icon -> sets signal and evaluates active `<1x` preset!
        local pick = find_first_action_el(player, "pick")
        assert(pick ~= nil, "Expected pick icon on wired inserter")
        local picked_name = pick.tags.sig_name --[[@as string]]
        local picked_stack = (prototypes.item[picked_name] and prototypes.item[picked_name].stack_size) or 50
        controller.on_gui_click(make_click_event(player.index, pick, defines.mouse_button_type.right, false, false))
        local cb2 = ins_wired.get_control_behavior() --[[@as any]]
        assert(cb2 and cb2.valid and cb2.circuit_enable_disable == true,
          "RMB on empty inserter did not enable condition")
        assert(cb2.circuit_condition and cb2.circuit_condition.first_signal and cb2.circuit_condition.first_signal.name == picked_name,
          "RMB on empty inserter did not set picked signal")
        assert(cb2.circuit_condition.comparator == "<" and cb2.circuit_condition.constant == picked_stack,
          string.format("RMB active <1x expected < %d, got %s %s", picked_stack, tostring(cb2.circuit_condition.comparator), tostring(cb2.circuit_condition.constant)))

        -- With a signal already selected, clicking chip 1 (`>0`) activates AND updates condition immediately.
        local _, elems2 = find_panel_elements(player)
        local chip1 = nil
        for _, el in ipairs(elems2) do
          if el.valid and el.tags and el.tags.action == "cond_preset_apply" and el.tags.index == 1 then
            chip1 = el
            break
          end
        end
        assert(chip1 ~= nil, "Expected seeded chip 1 on wired inserter")
        controller.on_gui_click(make_click_event(player.index, chip1, defines.mouse_button_type.left, false, false))
        local cb3 = ins_wired.get_control_behavior() --[[@as any]]
        assert(cb3.circuit_condition.comparator == ">" and cb3.circuit_condition.constant == 0,
          "Clicking chip 1 on configured inserter did not update condition to > 0")

        -- Enter formula preset `<min(2r, s/2)` with a signal already selected -> evaluates & applies.
        local inp = find_first_action_el(player, "cond_preset_input")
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
        local expected_val = math.floor(math.min(2 * r_cap, picked_stack / 2) + 0.5)
        local cb4 = ins_wired.get_control_behavior() --[[@as any]]
        assert(cb4.circuit_condition.comparator == "<" and cb4.circuit_condition.constant == expected_val,
          string.format("Formula <min(2r, s/2) expected %d, got %s", expected_val, tostring(cb4.circuit_condition.constant)))

        -- Clear condition and enter `<2s` on empty inserter -> saves & activates, leaves condition empty.
        entity_actions.clear_entity_condition(ins_wired, map, "circuit")
        local inp2 = find_first_action_el(player, "cond_preset_input")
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

        close_entity_gui(player, ins_wired)
      end)

      if storage.condition_presets and storage.condition_presets[player.index] then
        storage.condition_presets[player.index]["inserter:circuit"] = prev_ins_presets
      end
      if not ok_sm then
        error(err_sm)
      end
    end

    for _, ent in ipairs(spawned) do
      if ent.valid and ent ~= asm and ent ~= tank then
        exercise_entity_gui(player, ent, stats, true)
      end
    end
    verify_auto_save_gate(player, ins_wired)
  end

  game.delete_surface(sname)
end

local function run_save_sweep(stats)
  local nauvis = game.surfaces["nauvis"]
  if not nauvis then
    return
  end

  local comb_count = 0
  local combs = nauvis.find_entities_filtered({ type = "constant-combinator", limit = 50 })
  for _, comb in ipairs(combs) do
    if comb.valid then
      reservoir_check.evaluate_combinator(comb)
      comb_count = comb_count + 1
      stats.station_checks = stats.station_checks + 1
    end
  end

  local player = game.players[1]
  if not (player and player.valid) then
    return
  end

  local target_types = {
    "inserter",
    "pump",
    "logistic-container",
    "constant-combinator",
    "arithmetic-combinator",
    "decider-combinator",
    "loader",
    "loader-1x1",
    "splitter",
    "lamp",
  }
  local found = nauvis.find_entities_filtered({ type = target_types, limit = 600 })
  local seen_by_proto = {}
  local sampled = {}
  for _, ent in ipairs(found) do
    if ent.valid then
      local key = ent.type .. ":" .. ent.name
      local n = seen_by_proto[key] or 0
      if n < 2 then
        seen_by_proto[key] = n + 1
        sampled[#sampled + 1] = ent
      end
    end
  end

  for _, ent in ipairs(sampled) do
    if ent.valid then
      exercise_entity_gui(player, ent, stats, false)
    end
  end
  stats.save_samples = #sampled
  stats.save_combs = comb_count
end

local function run_unit_checks()
  -- common.value_spec: parse & format
  local v1 = value_spec.parse_value_spec("-50k", false)
  assert(v1 and v1.value == -50000 and not v1.stacks, "parse -50k failed")
  assert(value_spec.format_value_spec(v1, true) == "-50k", "format -50k failed")

  local v2 = value_spec.parse_value_spec("-10x", true)
  assert(v2 and v2.value == -10 and v2.stacks, "parse -10x failed")
  assert(value_spec.format_value_spec(v2, true) == "-10x", "format -10x failed")
  assert(value_spec.parse_value_spec("-10x", false) == nil, "stacks should be rejected when disallowed")

  local v3 = value_spec.parse_value_spec("1.5M", false)
  assert(v3 and v3.value == 1500000 and not v3.stacks, "parse 1.5M failed")
  assert(value_spec.format_si_number(1500000, true) == "1.5M", "format 1.5M failed")

  local v0 = value_spec.parse_value_spec("0", false)
  assert(v0 and v0.value == 0 and value_spec.format_si_number(0, false) == "0", "parse/format 0 failed")
  assert(value_spec.parse_value_spec("", true) == nil, "empty value should fail")
  assert(value_spec.parse_value_spec("abc", true) == nil, "garbage value should fail")

  -- gui.condition_parser: parse_condition_preset
  local p1 = condition_parser.parse_condition_preset("<1x", true)
  assert(p1 and p1.signal == nil and p1.comparator == "<" and p1.value == 1 and p1.stacks, "parse <1x failed")

  local p2 = condition_parser.parse_condition_preset(">=2", true)
  assert(p2 and p2.signal == nil and p2.comparator == "≥" and p2.value == 2 and not p2.stacks, "parse >=2 failed")

  local p3 = condition_parser.parse_condition_preset("any<2x", true)
  assert(p3 and p3.signal and p3.signal.name == "signal-anything" and p3.comparator == "<" and p3.value == 2 and p3.stacks, "parse any<2x failed")

  local p4 = condition_parser.parse_condition_preset("all>0", true)
  assert(p4 and p4.signal and p4.signal.name == "signal-everything" and p4.comparator == ">" and p4.value == 0 and not p4.stacks, "parse all>0 failed")

  local p5 = condition_parser.parse_condition_preset("[signal-check]>=1", true)
  assert(p5 and p5.signal and p5.signal.name == "signal-check" and p5.comparator == "≥" and p5.value == 1 and not p5.stacks, "parse [signal-check]>=1 failed")

  local p_s = condition_parser.parse_condition_preset("<2s", true)
  assert(p_s and p_s.signal == nil and p_s.comparator == "<" and p_s.expr == "2s" and p_s.expr_key == "2s", "parse <2s failed")

  local p_mm = condition_parser.parse_condition_preset("<min(2r, s/2)", true)
  assert(p_mm and p_mm.comparator == "<" and p_mm.expr == "min(2r, s/2)" and p_mm.expr_key == "min(2r,s/2)", "parse <min(2r, s/2) failed")

  local p_r = condition_parser.parse_condition_preset(">=2r + 1", true)
  assert(p_r and p_r.comparator == "≥" and p_r.expr == "2r + 1", "parse >=2r + 1 failed")

  local p_lit = condition_parser.parse_condition_preset("<25k + 5k", false)
  assert(p_lit and p_lit.comparator == "<" and p_lit.expr == "25k + 5k", "parse <25k + 5k failed")

  assert(condition_parser.parse_condition_preset("<10i", true) == nil, "condition preset must reject variable i")
  assert(condition_parser.parse_condition_preset("<10/c", true) == nil, "condition preset must reject variable c")
  assert(condition_parser.parse_condition_preset("<2s", false) == nil, "fluid condition preset must reject variable s")
  assert(condition_parser.parse_condition_preset("<2r", false) == nil, "fluid condition preset must reject variable r")

  assert(condition_parser.parse_condition_preset("", true) == nil, "empty preset should fail")
  assert(condition_parser.parse_condition_preset("invalid", true) == nil, "invalid preset should fail")
  assert(condition_parser.parse_condition_preset("[no-such-signal]>=1", true) == nil, "unknown signal preset should fail")

  -- gui.condition_presets: 3-mode seeding, active selection, recording, pinning, locking, removal protection, dedup, and LRU eviction
  local test_pidx = 65535
  local test_bucket = "fc_unit_test:circuit"
  storage.condition_presets = storage.condition_presets or {}
  local prev_player_presets = storage.condition_presets[test_pidx]
  storage.condition_presets[test_pidx] = nil

  local ok_p, err_p = pcall(function()
    local seeded = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
    assert(#seeded == 2 and seeded[1].active and seeded[1].pin_a and seeded[2].pin_b, "seeded 3-mode invariants failed")

    condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = "=", value = 5, stacks = false }, true)
    local list = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
    assert(list[1].comparator == "=" and list[1].value == 5 and list[1].active == true, "record preset did not prepend and activate")

    -- Select active preset without reordering.
    local picked_act = condition_presets.select_active_preset(test_pidx, test_bucket, 2)
    assert(picked_act ~= nil and condition_presets.get_active_preset(test_pidx, test_bucket).comparator == seeded[1].comparator,
      "select_active_preset failed")
    condition_presets.select_active_preset(test_pidx, test_bucket, 1)

    -- Formula expression dedup (`< 2S` vs `<2s`).
    condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = "<", expr = "2s" }, true)
    local count_before = #condition_presets.get_player_cond_presets(test_pidx, test_bucket)
    condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = "<", expr = " 2S " }, true)
    assert(#condition_presets.get_player_cond_presets(test_pidx, test_bucket) == count_before, "formula preset was not deduped")
    -- Remove the unlocked unpinned active `<2s` preset and verify `active` reassigns.
    assert(condition_presets.remove_cond_preset(test_pidx, test_bucket, 1) == true, "unlocked unpinned active formula should be removable")
    assert(condition_presets.get_active_preset(test_pidx, test_bucket) ~= nil, "active preset not reassigned after removal")

    -- Lock index 1 (`= 5`) and ensure remove_cond_preset refuses locked preset.
    condition_presets.toggle_preset_lock(test_pidx, test_bucket, 1)
    list = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
    assert(list[1].locked == true, "toggle_preset_lock failed")
    assert(condition_presets.remove_cond_preset(test_pidx, test_bucket, 1) == false, "locked preset must not be removable")

    -- Pinned presets must not be removable.
    local pin_a_idx = nil
    for i, item in ipairs(list) do
      if item.pin_a then
        pin_a_idx = i
        break
      end
    end
    assert(pin_a_idx and condition_presets.remove_cond_preset(test_pidx, test_bucket, pin_a_idx) == false, "pinned preset must not be removable")

    -- Push enough unlocked presets to trigger LRU eviction (> DEFAULT_MAX_PRESETS = 6).
    for v = 10, 20 do
      condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = ">", value = v, stacks = false }, true)
    end
    local after = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
    assert(#after == value_spec.DEFAULT_MAX_PRESETS, "LRU eviction did not cap at DEFAULT_MAX_PRESETS")
    local has_locked = false
    local has_active = false
    local has_a = false
    local has_b = false
    for _, item in ipairs(after) do
      if item.comparator == "=" and item.value == 5 and item.locked then
        has_locked = true
      end
      if item.active then
        has_active = true
      end
      if item.pin_a then
        has_a = true
      end
      if item.pin_b then
        has_b = true
      end
    end
    assert(has_locked and has_active and has_a and has_b, "LRU eviction dropped locked, active, or pinned preset")

    -- Unlock and remove an unlocked, unpinned preset.
    local unlock_idx = nil
    for i, item in ipairs(after) do
      if item.comparator == "=" and item.value == 5 then
        unlock_idx = i
        break
      end
    end
    assert(unlock_idx ~= nil, "locked preset missing")
    condition_presets.toggle_preset_lock(test_pidx, test_bucket, unlock_idx)
    assert(condition_presets.remove_cond_preset(test_pidx, test_bucket, unlock_idx) == true, "unlocked unpinned preset should be removable")

    -- Bind slot A to index 1.
    condition_presets.bind_preset_slot(test_pidx, test_bucket, 1, "a")
    after = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
    assert(condition_presets.cond_presets_equal(condition_presets.get_bound_preset(test_pidx, test_bucket, "a"), after[1]), "bind_preset_slot A failed")
  end)

  storage.condition_presets[test_pidx] = prev_player_presets
  if not ok_p then
    error(err_p)
  end

  -- gui.request_expr: lexer, parser, implicit multiplication, SI units, min/max, eval, errors
  local ctx = { s = 100, r = 4, c = 0.5, i = 3 }
  local function assert_expr(expr_str, expected)
    local p = request_expr.parse(expr_str)
    assert(p ~= nil, "request_expr.parse failed for: " .. expr_str)
    local val = request_expr.eval(p, ctx)
    assert(val ~= nil and math.abs(val - expected) < 1e-6,
      string.format("request_expr.eval(%q) expected %s, got %s", expr_str, tostring(expected), tostring(val)))
  end

  assert_expr("42", 42)
  assert_expr("1.5k", 1500)
  assert_expr("2.5K", 2500)
  assert_expr("2m", 2000000)
  assert_expr("1M", 1000000)
  assert_expr("1g", 1000000000)
  assert_expr("0.5G", 500000000)
  assert_expr("s", 100)
  assert_expr("S", 100)
  assert_expr("r", 4)
  assert_expr("R", 4)
  assert_expr("c", 0.5)
  assert_expr("i", 3)
  assert_expr("-5 + 10", 5)
  assert_expr("+(2 * 3)", 6)
  assert_expr("2 + 3 * 4", 14)
  assert_expr("(2 + 3) * 4", 20)
  assert_expr("2r", 8)
  assert_expr("0.5s", 50)
  assert_expr("30i/c", 180)
  assert_expr("2(r + 1)", 10)
  assert_expr("2min(r, s)", 8)
  assert_expr("2max(r, s)", 200)
  assert_expr("min(2m, s)", 100)
  assert_expr("s/2r", 12.5)
  assert_expr("min(5)", 5)
  assert_expr("max(1, 2, 3, 4)", 4)
  assert_expr("min(2r + 1, s/2 + 1)", 9)
  assert_expr("max(i, 2r, s/4, 10)", 25)

  assert(request_expr.eval_count(request_expr.parse("2.1"), ctx) == 3, "eval_count ceil failed")
  assert(request_expr.eval_count(request_expr.parse("0"), ctx) == 1, "eval_count min clamp failed")
  assert(request_expr.eval_count(request_expr.parse("-50"), ctx) == 1, "eval_count negative clamp failed")
  assert(request_expr.eval_count(request_expr.parse("10g"), ctx) == value_spec.INT32_MAX, "eval_count INT32_MAX clamp failed")
  assert(request_expr.eval(request_expr.parse("10 / 0"), ctx) == nil, "division by zero must return nil")

  assert(request_expr.eval_signed_int(request_expr.parse("-40"), ctx) == -40, "eval_signed_int -40 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-50k"), ctx) == -50000, "eval_signed_int -50k failed")
  assert(request_expr.eval_signed_int(request_expr.parse("0"), ctx) == 0, "eval_signed_int 0 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-0.5s"), ctx) == -50, "eval_signed_int -0.5s failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-10g"), ctx) == value_spec.INT32_MIN, "eval_signed_int INT32_MIN clamp failed")
  assert(request_expr.eval_signed_int(request_expr.parse("10 / 0"), ctx) == nil, "eval_signed_int div0 must return nil")

  local bad_exprs = { "", "   ", "abc", "min()", "min(1, )", "1 2", "(1+2", "1.2.3", "2x", "min", "max 1" }
  for _, bad in ipairs(bad_exprs) do
    assert(request_expr.parse(bad) == nil, "expected parse failure for: " .. bad)
  end
  assert(request_expr.normalize_key("Min( 2R + 1 , S/2 + 1 )") == request_expr.normalize_key("min(2r+1,s/2+1)"),
    "canonical expression key mismatch")

  -- request_expr.format_substituted
  local sub_ctx = { s = 50, r = 6, c = 1, i = 1 }
  local function assert_sub(expr_str, expected)
    local p = request_expr.parse(expr_str)
    local got = request_expr.format_substituted(p, sub_ctx)
    assert(got == expected, string.format("format_substituted(%q) expected %q, got %s", expr_str, expected, tostring(got)))
  end
  assert_sub("min(2r + 1, s/2 + 1)", "min(2 * 6 + 1, 50 / 2 + 1)")
  assert_sub("2(r + 1)", "2 * (6 + 1)")
  assert_sub("s / 2r", "50 / (2 * 6)")
  assert_sub("10 - (r + 1)", "10 - (6 + 1)")
  assert_sub("-10s", "-10 * 50")
  assert_sub("-(s + 1)", "-(50 + 1)")
  assert_sub("1.5k + 2r", "1.5k + 2 * 6")

  -- request_presets.format_item_action_text & format_combinator_action_text
  if prototypes.item["iron-plate"] then
    local plate_stack = prototypes.item["iron-plate"].stack_size or 50
    local expected_rhs = string.format("min(2 * 6 + 1, %d / 2 + 1)", plate_stack)
    local txt = request_presets.format_item_action_text({ expr = "min(2r + 1, s/2 + 1)" }, nil, "player", "iron-plate", 6)
    assert(txt:find("13", 1, true) and txt:find("<- " .. expected_rhs, 1, true),
      "format_item_action_text expected 13 <- " .. expected_rhs .. ", got: " .. tostring(txt))
    local lit = request_presets.format_item_action_text({ expr = "40" }, nil, "player", "iron-plate", 6)
    assert(lit:find("40", 1, true) and not lit:find("<-", 1, true),
      "format_item_action_text literal should omit '<-', got: " .. tostring(lit))
    local comb_lit = request_presets.format_combinator_action_text({ expr = "-40" }, nil, "player", "item", "iron-plate", 6, false)
    assert(comb_lit:find("-40", 1, true) and not comb_lit:find("<-", 1, true),
      "format_combinator_action_text literal should omit '<-', got: " .. tostring(comb_lit))
    local comb_compact = request_presets.format_combinator_action_text({ expr = "-2r" }, nil, "player", "item", "iron-plate", 6, true)
    assert(comb_compact == "-12",
      "format_combinator_action_text compact expected '-12', got: " .. tostring(comb_compact))
  end

  -- gui.request_presets: seeding, recording, dedup, active/pin/lock invariants, removal, LRU
  local test_req_pidx = 65534
  storage.request_presets = storage.request_presets or {}
  local prev_req_presets = storage.request_presets[test_req_pidx]
  storage.request_presets[test_req_pidx] = nil

  local ok_r, err_r = pcall(function()
    local seeded = request_presets.get_player_presets(test_req_pidx)
    assert(#seeded == 3 and seeded[1].active and seeded[1].pin_a and seeded[2].pin_b, "request_presets seeded invariants failed")

    local rec = request_presets.record_preset(test_req_pidx, "2r + 10", true)
    assert(rec ~= nil, "request_presets record_preset failed")
    local list = request_presets.get_player_presets(test_req_pidx)
    assert(list[1].expr == "2r + 10" and list[1].active == true, "record_preset did not prepend and activate")

    -- Duplicate with whitespace/case should dedupe cleanly.
    request_presets.record_preset(test_req_pidx, "  2R+10 ", true)
    list = request_presets.get_player_presets(test_req_pidx)
    assert(#list == 4, "duplicate expression was not deduped")

    -- Lock index 1 and verify removal refusal.
    request_presets.toggle_preset_lock(test_req_pidx, 1)
    list = request_presets.get_player_presets(test_req_pidx)
    assert(list[1].locked == true and request_presets.remove_preset(test_req_pidx, 1) == false, "locked request preset must not be removable")

    -- Pinned presets must not be removable.
    for i, item in ipairs(list) do
      if item.pin_a or item.pin_b then
        assert(request_presets.remove_preset(test_req_pidx, i) == false, "pinned request preset must not be removable")
      end
    end

    -- Trigger LRU eviction and confirm active/pin_a/pin_b/locked survive.
    for v = 10, 20 do
      request_presets.record_preset(test_req_pidx, tostring(v), false)
    end
    local after = request_presets.get_player_presets(test_req_pidx)
    assert(#after == value_spec.DEFAULT_MAX_PRESETS, "request_presets LRU eviction failed")
    local has_locked, has_active, has_a, has_b = false, false, false, false
    for _, item in ipairs(after) do
      if item.key == "2r+10" and item.locked then has_locked = true end
      if item.active then has_active = true end
      if item.pin_a then has_a = true end
      if item.pin_b then has_b = true end
    end
    assert(has_locked and has_active and has_a and has_b, "request_presets LRU dropped protected preset")

    -- Unlock active unpinned preset and remove it -> active should reassign cleanly.
    local lock_idx = nil
    for i, item in ipairs(after) do
      if item.key == "2r+10" then
        lock_idx = i
        break
      end
    end
    assert(lock_idx ~= nil, "locked request preset missing")
    request_presets.toggle_preset_lock(test_req_pidx, lock_idx)
    assert(request_presets.remove_preset(test_req_pidx, lock_idx) == true, "unlocked unpinned active preset should be removable")
    after = request_presets.get_player_presets(test_req_pidx)
    assert(request_presets.get_active_preset(test_req_pidx) ~= nil, "active preset not reassigned after removal")

    -- Bind slot A and select active.
    request_presets.bind_preset_slot(test_req_pidx, 1, "a")
    request_presets.bind_preset_slot(test_req_pidx, 2, "b")
    request_presets.select_active_preset(test_req_pidx, 1)
    after = request_presets.get_player_presets(test_req_pidx)
    assert(request_presets.get_bound_preset(test_req_pidx, "a").key == after[1].key, "request_presets bind A failed")
    assert(request_presets.get_bound_preset(test_req_pidx, "b").key == after[2].key, "request_presets bind B failed")
    assert(request_presets.get_active_preset(test_req_pidx).key == after[1].key, "request_presets select_active failed")

    -- Combinator buckets: defaults and fluid restriction on s/r.
    local c_item = request_presets.get_player_presets(test_req_pidx, request_presets.BUCKET_COMBINATOR_ITEM)
    assert(#c_item == 2 and c_item[1].expr == "0" and c_item[1].active and c_item[2].expr == "-40" and c_item[2].pin_a and c_item[2].pin_b,
      "combinator:item seeded invariants failed")
    local c_fluid = request_presets.get_player_presets(test_req_pidx, request_presets.BUCKET_COMBINATOR_FLUID)
    assert(#c_fluid == 2 and c_fluid[1].expr == "0" and c_fluid[1].active and c_fluid[2].expr == "-50k" and c_fluid[2].pin_a and c_fluid[2].pin_b,
      "combinator:fluid seeded invariants failed")
    assert(request_presets.record_preset(test_req_pidx, "-10s", true, request_presets.BUCKET_COMBINATOR_FLUID) == nil,
      "combinator:fluid must reject variable s")
    assert(request_presets.record_preset(test_req_pidx, "-2r", true, request_presets.BUCKET_COMBINATOR_FLUID) == nil,
      "combinator:fluid must reject variable r")
    assert(request_presets.record_preset(test_req_pidx, "-10s", true, request_presets.BUCKET_COMBINATOR_ITEM) ~= nil,
      "combinator:item must accept variable s")

    -- Legacy array migration & legacy combinator_values migration.
    local mig_pidx = 65533
    local prev_mig_req = storage.request_presets[mig_pidx]
    storage.combinator_values = storage.combinator_values or {}
    local prev_mig_cv = storage.combinator_values[mig_pidx]
    local ok_m, err_m = pcall(function()
      storage.request_presets[mig_pidx] = {
        { expr = "3s", pin_a = true, pin_b = true, active = true, locked = false },
      }
      local migrated_chest = request_presets.get_player_presets(mig_pidx, request_presets.DEFAULT_BUCKET)
      assert(#migrated_chest == 1 and migrated_chest[1].expr == "3s", "legacy flat array migration failed")

      storage.combinator_values[mig_pidx] = {
        item = { current = { value = -10, stacks = true }, history = { { value = -10, stacks = true }, { value = -200, stacks = false } } },
        fluid = { current = { value = -25000, stacks = false }, history = { { value = -25000, stacks = false } } },
      }
      local mig_ci = request_presets.get_player_presets(mig_pidx, request_presets.BUCKET_COMBINATOR_ITEM)
      assert(mig_ci[1].expr == "0" and mig_ci[1].active and mig_ci[2].expr == "-10s" and mig_ci[2].pin_a and mig_ci[2].pin_b and mig_ci[3].expr == "-200",
        "legacy combinator_values.item migration failed")
      local mig_cf = request_presets.get_player_presets(mig_pidx, request_presets.BUCKET_COMBINATOR_FLUID)
      assert(mig_cf[1].expr == "0" and mig_cf[1].active and mig_cf[2].expr == "-25k" and mig_cf[2].pin_a and mig_cf[2].pin_b,
        "legacy combinator_values.fluid migration failed")
      assert(storage.combinator_values[mig_pidx] == nil, "legacy combinator_values entry should be cleared after migration")
    end)
    storage.request_presets[mig_pidx] = prev_mig_req
    storage.combinator_values[mig_pidx] = prev_mig_cv
    if not ok_m then
      error(err_m)
    end
  end)

  storage.request_presets[test_req_pidx] = prev_req_presets
  if not ok_r then
    error(err_r)
  end

  -- common.entity_util: join_lines_chunked (0, 1, 7, 15 lines)
  assert(entity_util.join_lines_chunked({}) == "", "join_lines_chunked empty failed")
  assert(entity_util.join_lines_chunked({ "only" }) == "only", "join_lines_chunked single failed")
  local l7 = { "1", "2", "3", "4", "5", "6", "7" }
  local j7 = entity_util.join_lines_chunked(l7)
  assert(type(j7) == "table" and j7[1] == "", "join_lines_chunked 7 expected tuple")
  local l15 = {}
  for i = 1, 15 do
    l15[i] = "line" .. tostring(i)
  end
  local j15 = entity_util.join_lines_chunked(l15)
  assert(type(j15) == "table" and j15[1] == "" and #j15 <= 20, "join_lines_chunked 15 exceeded tuple limit")
end

local function run_smoke()
  local stats = {
    context_queries = 0,
    station_checks = 0,
    entities_opened = 0,
    panels_rendered = 0,
    hovers = 0,
    clicks = 0,
    text_commits = 0,
    save_samples = 0,
    save_combs = 0,
  }

  local player = game.players[1]
  local prev_opened = (player and player.valid) and player.opened or nil

  local ok, err = pcall(function()
    run_unit_checks()
    run_synthetic_suite(stats)
    run_save_sweep(stats)
  end)

  if player and player.valid then
    pcall(function() player.opened = prev_opened end)
  end
  if game.surfaces["fc_smoke_test"] then
    pcall(function() game.delete_surface("fc_smoke_test") end)
  end

  if not ok then
    error(err)
  end

  if player and player.valid then
    assert(stats.panels_rendered > 0, "Expected at least one rendered fewer_clicks_panel")
    assert(stats.hovers > 0, "Expected GUI hover coverage > 0")
    assert(stats.clicks > 0, "Expected GUI click coverage > 0")
    assert(stats.text_commits > 0, "Expected GUI text input coverage > 0")
  end

  return string.format(
    "context=%d station=%d opened=%d panels=%d hovers=%d clicks=%d inputs=%d save_samples=%d save_combs=%d",
    stats.context_queries,
    stats.station_checks,
    stats.entities_opened,
    stats.panels_rendered,
    stats.hovers,
    stats.clicks,
    stats.text_commits,
    stats.save_samples,
    stats.save_combs
  )
end

remote.add_interface("fewer-clicks-smoke", {
  run = run_smoke,
})
