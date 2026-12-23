-- Headless runtime smoke test suite for Fewer Clicks.
-- Loaded only when `workspace-smoke-harness` is active (never shipped in release zips).

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local context_search = require("scripts.search.context_search")
local scorer = require("scripts.search.scorer")
local packing = require("scripts.search.packing")
local reservoir_check = require("scripts.station.reservoir_check")
local station_stacks = require("scripts.station.stacks")
local entity_config = require("scripts.gui.entity_config")
local quality_state = require("scripts.gui.quality_state")
local entity_actions = require("scripts.gui.entity_actions")
local condition_parser = require("scripts.gui.condition_parser")
local condition_presets = require("scripts.gui.condition_presets")
local request_expr = require("scripts.gui.request_expr")
local request_presets = require("scripts.gui.request_presets")
local mask_editor = require("scripts.gui.mask_editor")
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

local function make_click_event(player_index, el, button, shift, control, alt)
  return {
    name = defines.events.on_gui_click,
    tick = game.tick,
    player_index = player_index,
    element = el,
    button = button or defines.mouse_button_type.left,
    alt = alt == true,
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

  -- Station tooltip SI formatting check (exact & fractional stack lines).
  do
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
  end

  -- Default item filters must be plain normal quality (uncluttered), in both base and Quality modes.
  do
    local q_player = game.players[1] or { index = 1, valid = true, force = game.forces.player }
    local prev_hist = storage.entity_quality_state and storage.entity_quality_state[q_player.index] or nil
    storage.entity_quality_state = storage.entity_quality_state or {}
    storage.entity_quality_state[q_player.index] = nil

    local df_ins = add({ name = "inserter", position = { 44, 48 } })
    local df_sp = add({ name = "splitter", position = { 44, 52 } })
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

      -- When Quality mod is inactive, legacy quality=nil (any) filters still match, toggle off, and re-write clean normal.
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

    if df_ins and df_ins.valid then df_ins.destroy() end
    if df_sp and df_sp.valid then df_sp.destroy() end
    storage.entity_quality_state[q_player.index] = prev_hist
  end

  -- Quality support checks (runs when Quality mod is active, e.g. --with-dlc).
  if entity_util.is_quality_mod_active() and prototypes.quality and prototypes.quality["epic"] then
    local q_force = game.forces.player
    local was_epic_unlocked = q_force and q_force.valid and q_force.is_quality_unlocked("epic") or false
    if q_force and q_force.valid and not was_epic_unlocked then
      q_force.unlock_quality("epic")
    end
    local q_player = game.players[1] or { index = 1, valid = true, force = q_force }
    local prev_hist = storage.entity_quality_state and storage.entity_quality_state[q_player.index] or nil
    local prev_presets = storage.quality_presets and storage.quality_presets[q_player.index] or nil
    storage.entity_quality_state = storage.entity_quality_state or {}
    storage.entity_quality_state[q_player.index] = nil
    storage.quality_presets = storage.quality_presets or {}
    storage.quality_presets[q_player.index] = nil

    local qa = add({ name = "inserter", position = { 48, 48 } })
    local qb = add({ name = "inserter", position = { 52, 48 } })
    local qsp = add({ name = "splitter", position = { 56, 48 } })
    local qchest = add({ name = "iron-chest", position = { 48, 46 } })
    local q_map = { gui = defines.relative_gui_type.inserter_gui, mode = "item" }
    local sp_map = { gui = defines.relative_gui_type.splitter_gui, mode = "item" }

    -- 1. Default inserter & splitter clicks write plain normal quality (=) and toggle off.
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
      local qc = add({ name = "inserter", position = { 90, 90 } })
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
      do
        local ev_rmb = { button = defines.mouse_button_type.right, shift = false, control = false, alt = false } --[[@as any]]
        local ev_shift_lmb = { button = defines.mouse_button_type.left, shift = true, control = false, alt = false } --[[@as any]]
        local qf_ins = add({ name = "inserter", position = { 94, 90 } })
        local qf_near = add({ name = "inserter", position = { 94, 92 } })
        local qf_sp = add({ name = "splitter", position = { 96, 90 } })
        if qf_ins and qf_ins.valid and qf_near and qf_near.valid and qf_sp and qf_sp.valid then
          -- 1) Inserter Shift+LMB / RMB on tier with comparator '>'.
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

          -- 2) Slot-preservation regression: picking an item uses slot 2 and never overwrites/clears slot 1.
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

          -- 3) Splitter via quality_toggle_filter ('>= epic') + nearby has_nearby_quality detection.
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

          -- 4) Saved preset RMB toggles quality-only filter on/off; ANY_QUALITY preset RMB returns nil.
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

          qf_ins.destroy()
          qf_near.destroy()
          qf_sp.destroy()
        end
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

    if qa and qa.valid then qa.destroy() end
    if qb and qb.valid then qb.destroy() end
    if qsp and qsp.valid then qsp.destroy() end
    if qchest and qchest.valid then qchest.destroy() end
    storage.entity_quality_state[q_player.index] = prev_hist
    storage.quality_presets[q_player.index] = prev_presets
    if q_force and q_force.valid and not was_epic_unlocked then
      q_force.lock_quality("epic")
    end
  end
  if prototypes.item["iron-gear-wheel"] then
    context_search.find_recipe_for_signal(comb or req_chest, "player", "item", "iron-gear-wheel", 24, true)
    assert(packing.is_conversion_recipe("iron-gear-wheel") == false, "iron-gear-wheel must not be classified as conversion recipe")
  end

  -- Nullius packing/compression graph checks (runs when Nullius is active).
  if prototypes.item["nullius-iron-ingot"] and prototypes.item["nullius-box-iron-ingot"] then
    assert(packing.is_conversion_recipe("nullius-box-iron-ingot") == true, "nullius-box-iron-ingot should be a conversion recipe")
    assert(packing.is_conversion_recipe("nullius-unbox-iron-ingot") == true, "nullius-unbox-iron-ingot should be a conversion recipe")
    local comps = packing.get_complementary("item", "nullius-iron-ingot")
    local found_box = false
    if comps then
      for _, c in ipairs(comps) do
        if c.type == "item" and c.name == "nullius-box-iron-ingot" then
          found_box = true
          break
        end
      end
    end
    assert(found_box, "Expected nullius-box-iron-ingot as complementary form of nullius-iron-ingot")
    local rev = packing.get_complementary("item", "nullius-box-iron-ingot")
    local found_unbox = false
    if rev then
      for _, c in ipairs(rev) do
        if c.type == "item" and c.name == "nullius-iron-ingot" then
          found_unbox = true
          break
        end
      end
    end
    assert(found_unbox, "Expected nullius-iron-ingot as complementary form of nullius-box-iron-ingot")
    local ingot_rec = context_search.find_recipe_for_item(req_chest, "player", "nullius-iron-ingot", 0)
    assert(not (ingot_rec and ingot_rec.name == "nullius-unbox-iron-ingot"),
      "find_recipe_for_item(nullius-iron-ingot) must not return unboxing recipe")
    -- Complementary forms must NOT pollute find_candidates on an isolated entity.
    local iso_comb = add({ name = "constant-combinator", position = { 24, 24 } })
    if iso_comb and iso_comb.valid then
      local iso_cb = iso_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
      local iso_sec = iso_cb and iso_cb.get_section(1)
      if iso_sec then
        iso_sec.set_slot(1, { value = { type = "item", name = "nullius-iron-ingot", quality = "normal", comparator = "=" }, min = -10 })
        local cands = context_search.find_candidates(iso_comb, "both", 0, 16, nil)
        for _, c in ipairs(cands) do
          assert(not (c.type == "item" and c.name == "nullius-box-iron-ingot"),
            "Complementary nullius-box-iron-ingot must NOT be auto-injected into candidate grid")
        end
        -- Interactive Alt+Click, corner badge overlay, and Alt+Q pipette check.
        local p = game.players[1]
        if p and p.valid then
          local unlocked_comp = packing.get_unlocked_complementary("item", "nullius-iron-ingot", p.force)
          if unlocked_comp then
            open_entity_gui(p, iso_comb)
            local _, elems = find_panel_elements(p)
            local ingot_btn = nil
            for _, el in ipairs(elems) do
              if el.valid and el.tags and el.tags.action == "pick"
                and el.tags.sig_type == "item" and el.tags.sig_name == "nullius-iron-ingot"
              then
                ingot_btn = el
                break
              end
            end
            assert(ingot_btn ~= nil, "Expected nullius-iron-ingot button on isolated combinator")
            assert(#ingot_btn.children >= 1, "Expected corner overlay badge child on nullius-iron-ingot button")

            -- Hover + Alt+Q should pipette the complementary form.
            controller.on_gui_hover({
              name = defines.events.on_gui_hover,
              tick = game.tick,
              player_index = p.index,
              element = ingot_btn,
            })
            pcall(function() p.clear_cursor() end)
            controller.on_pipette_alt({
              name = 0 --[[@as defines.events]],
              input_name = "fewer-clicks-pipette-alt",
              tick = game.tick,
              player_index = p.index,
              cursor_position = { 0, 0 },
              cursor_display_location = { 0, 0 },
              in_gui = true,
            })
            local got_name = (p.cursor_stack and p.cursor_stack.valid_for_read and p.cursor_stack.name)
              or (p.cursor_ghost and p.cursor_ghost.name and p.cursor_ghost.name.name)
              or (p.cursor_ghost and p.cursor_ghost.name)
            pcall(function() p.clear_cursor() end)
            assert(got_name == unlocked_comp.name,
              "Alt+Q expected to pipette " .. unlocked_comp.name .. ", got " .. tostring(got_name))

            -- Alt+LMB should set the complementary signal in the combinator.
            controller.on_gui_click(make_click_event(p.index, ingot_btn, defines.mouse_button_type.left, false, false, true))
            local found_comp_slot = false
            for _, flt in ipairs(iso_sec.filters or {}) do
              if flt.value and (flt.value.type or "item") == unlocked_comp.type and flt.value.name == unlocked_comp.name then
                found_comp_slot = true
                break
              end
            end
            assert(found_comp_slot, "Alt+LMB did not add complementary signal " .. unlocked_comp.name .. " to combinator")
            close_entity_gui(p, iso_comb)
          end
        end
        iso_sec.clear_slot(1)
      end
    end
  end
  if prototypes.fluid["nullius-nitrogen"] and prototypes.fluid["nullius-compressed-nitrogen"] then
    local fcomps = packing.get_complementary("fluid", "nullius-nitrogen")
    local found_comp = false
    if fcomps then
      for _, c in ipairs(fcomps) do
        if c.type == "fluid" and c.name == "nullius-compressed-nitrogen" then
          found_comp = true
          break
        end
      end
    end
    assert(found_comp, "Expected nullius-compressed-nitrogen as complementary form of nullius-nitrogen")
  end

  -- Non-requestable constant combinator signal detection, crafter exemption, and 1-click fix.
  local nr_comb = add({ name = "constant-combinator", position = { -8, -4 } })
  if nr_comb and nr_comb.valid and prototypes.recipe["iron-gear-wheel"] and prototypes.item["iron-gear-wheel"] then
    local cb_nr = nr_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
    local sec_nr = cb_nr and cb_nr.get_section(1)
    if sec_nr then
      -- Negative recipe signal must be flagged with item replacement.
      sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = -40 })
      local bad = entity_config.find_non_requestable_combinator_signals(nr_comb, false)
      assert(#bad == 1 and bad[1].type == "recipe" and bad[1].name == "iron-gear-wheel",
        "Expected 1 non-requestable recipe signal")
      assert(bad[1].replacement and bad[1].replacement.type == "item" and bad[1].replacement.name == "iron-gear-wheel",
        "Expected item/iron-gear-wheel replacement for recipe/iron-gear-wheel")

      -- Positive recipe signal wired to an assembling machine (not a station hub) must be exempted.
      sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = 1 })
      local nr_asm = add({ name = "assembling-machine-1", position = { -10, -4 } })
      if nr_asm and nr_asm.valid then
        wire_red(nr_comb, nr_asm)
        local bad_exempt = entity_config.find_non_requestable_combinator_signals(nr_comb, false)
        assert(#bad_exempt == 0, "Positive recipe signal wired to crafter should be exempted")
        -- Still flagged if wired to a station hub.
        local bad_station = entity_config.find_non_requestable_combinator_signals(nr_comb, true)
        assert(#bad_station == 1, "Recipe signal on station combinator must NOT be exempted")
      end

      -- Direct fix replaces recipe/iron-gear-wheel (-40) with item/iron-gear-wheel (-40).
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
    end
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
        local expected_val = value_spec.clamp_int32_away(math.min(2 * r_cap, picked_stack / 2))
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

    -- Interactive non-requestable signal warning test on constant combinator.
    if nr_comb and nr_comb.valid and prototypes.recipe["iron-gear-wheel"] and prototypes.item["iron-gear-wheel"] then
      local cb_nr = nr_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
      local sec_nr = cb_nr and cb_nr.get_section(1)
      if sec_nr then
        -- First open clean and verify live refresh when manually picking a non-requestable signal.
        sec_nr.clear_slot(1)
        open_entity_gui(player, nr_comb)
        assert(find_first_action_el(player, "fix_non_requestable") == nil,
          "Expected no warning before adding non-requestable signal")
        sec_nr.set_slot(1, { value = { type = "recipe", name = "iron-gear-wheel", quality = "normal", comparator = "=" }, min = -40 })
        controller.on_entity_logistic_slot_changed({
          name = defines.events.on_entity_logistic_slot_changed,
          tick = game.tick,
          entity = nr_comb,
          section = sec_nr,
          slot_index = 1,
        })
        local panel = find_panel_elements(player)
        assert(panel ~= nil and panel.valid, "Expected panel for constant combinator with non-requestable signal")
        local found_warn_frame = false
        for _, child in ipairs(panel.children) do
          if child.valid and child.style and child.style.name == "fewer_clicks_warning_slot_frame" then
            found_warn_frame = true
            break
          end
        end
        assert(found_warn_frame, "Expected candidate grid to use fewer_clicks_warning_slot_frame")
        local fix_btn = find_first_action_el(player, "fix_non_requestable")
        assert(fix_btn ~= nil, "Expected fix_non_requestable button on panel")
        controller.on_gui_click(make_click_event(player.index, fix_btn, defines.mouse_button_type.left, false, false))
        local fixed_flt = sec_nr.get_slot(1)
        assert(fixed_flt and fixed_flt.value and (fixed_flt.value.type or "item") == "item"
          and fixed_flt.value.name == "iron-gear-wheel" and fixed_flt.min == -40,
          "Clicking fix_non_requestable button did not replace recipe signal with item signal")
        assert(find_first_action_el(player, "fix_non_requestable") == nil,
          "Expected warning button to disappear after fix")
        sec_nr.clear_slot(1)
        close_entity_gui(player, nr_comb)
      end
    end

    -- Hidden virtual signals must never be suggested; connected virtual signals must appear and work on wired entities.
    do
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

      -- 2) Connected virtual signal (e.g. signal-check) appears on wired inserter, pump, lamp, and arithmetic combinator,
      --    is absent on an unwired nearby inserter, and sets circuit conditions without touching item/fluid filters.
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

        local v_comb = add({ name = "constant-combinator", position = { 120, 40 } })
        local v_dec = add({ name = "decider-combinator", position = { 122, 40 } })
        local v_ins = add({ name = "inserter", position = { 120, 42 } })
        local v_pump = add({ name = "pump", position = { 122, 42 } })
        local v_lamp = add({ name = "small-lamp", position = { 124, 42 } })
        local v_arith = add({ name = "arithmetic-combinator", position = { 124, 40 } })
        local v_unwired = add({ name = "inserter", position = { 120, 44 } })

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
          wire_red(v_comb, v_ins)
          wire_red(v_comb, v_pump)
          wire_red(v_comb, v_lamp)
          wire_red(v_comb, v_arith)
          wire_red(v_comb, v_dec)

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

          -- Actionability: clicking virtual signal sets circuit condition without item/fluid filters.
          local prev_ins_presets = condition_presets.copy_preset_list(
            storage.condition_presets and storage.condition_presets[player.index] and storage.condition_presets[player.index]["inserter:circuit"]
          )
          local prev_pump_presets = condition_presets.copy_preset_list(
            storage.condition_presets and storage.condition_presets[player.index] and storage.condition_presets[player.index]["pump:circuit"]
          )
          condition_presets.save_and_activate_preset(player.index, "inserter:circuit", { comparator = ">", value = 0, stacks = false })
          condition_presets.save_and_activate_preset(player.index, "pump:circuit", { comparator = ">", value = 0, stacks = false })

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

          storage.condition_presets = storage.condition_presets or {}
          storage.condition_presets[player.index] = storage.condition_presets[player.index] or {}
          storage.condition_presets[player.index]["inserter:circuit"] = prev_ins_presets
          storage.condition_presets[player.index]["pump:circuit"] = prev_pump_presets

          v_comb.destroy()
          v_dec.destroy()
          v_ins.destroy()
          v_pump.destroy()
          v_lamp.destroy()
          v_arith.destroy()
          v_unwired.destroy()
        end
      end

      -- 3) Hidden/internal helper entities must not contribute signals (while BFS still traverses through them).
      local real_comb = add({ name = "constant-combinator", position = { 132, 40 } })
      local real_bridge_target = add({ name = "constant-combinator", position = { 136, 40 } })
      if real_comb and real_comb.valid and real_bridge_target and real_bridge_target.valid then
        assert(entity_util.is_hidden_entity(real_comb) == false,
          "Visible constant-combinator must not be classified as hidden")
        if prototypes.entity["infinity-pipe"] then
          local ip = add({ name = "infinity-pipe", position = { 132, 44 } })
          if ip and ip.valid then
            assert(entity_util.is_hidden_entity(ip) == false,
              "Selectable infinity-pipe must not be classified as hidden")
            ip.destroy()
          end
        end
        if prototypes.entity["loader"] then
          local ld = add({ name = "loader", position = { 134, 44 } })
          if ld and ld.valid then
            assert(entity_util.is_hidden_entity(ld) == false,
              "Selectable loader must not be classified as hidden")
            ld.destroy()
          end
        end
        if prototypes.entity["cybersyn2-proxy-chest"] then
          local pc = add({ name = "cybersyn2-proxy-chest", position = { 136, 44 } })
          if pc and pc.valid then
            assert(entity_util.is_hidden_entity(pc) == true,
              "Zero-selection-box cybersyn2-proxy-chest must be classified as hidden")
            pc.destroy()
          end
        end
        if prototypes.entity["nullius-mirror-chimney-1"] then
          local mc = add({ name = "nullius-mirror-chimney-1", position = { 138, 44 } })
          if mc and mc.valid then
            assert(entity_util.is_hidden_entity(mc) == false,
              "Selectable nullius-mirror-chimney-1 must not be classified as hidden")
            mc.destroy()
          end
        end

        local hidden_name = (prototypes.entity["things-constant-combinator-invisible"] and "things-constant-combinator-invisible")
          or (prototypes.entity["things-decider-combinator-invisible"] and "things-decider-combinator-invisible")
          or nil
        if hidden_name and prototypes.virtual_signal and prototypes.virtual_signal["signal-Z"] and prototypes.virtual_signal["signal-Y"] then
          local h_ent = add({ name = hidden_name, position = { 134, 40 } })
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
            wire_red(real_comb, h_ent)
            wire_red(h_ent, real_bridge_target)

            local rc_cands = context_search.find_candidates(real_comb, "both", 8, 16)
            local found_z = false
            local found_y = false
            for _, c in ipairs(rc_cands) do
              if c.type == "virtual" and c.name == "signal-Z" then found_z = true end
              if c.type == "virtual" and c.name == "signal-Y" then found_y = true end
            end
            assert(not found_z, "Signals from hidden entity '" .. hidden_name .. "' must NOT appear in candidates")
            assert(found_y, "BFS must still traverse through hidden entity to reach real combinator signals")
            h_ent.destroy()
          end
        end
        real_comb.destroy()
        real_bridge_target.destroy()
      end
    end

    -- Interactive 32-bit Train Network Mask Editor test on constant combinator.
    if nr_comb and nr_comb.valid and prototypes.virtual_signal and prototypes.virtual_signal["signal-A"] then
      local cb_m = nr_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
      local sec_m = cb_m and cb_m.get_section(1)
      if sec_m then
        local function find_by_name(root, name)
          if not (root and root.valid) then return nil end
          if root.name == name then return root end
          for _, ch in ipairs(root.children) do
            local hit = find_by_name(ch, name)
            if hit then return hit end
          end
          return nil
        end

        local function has_grid_badge(btn)
          for _, ch in ipairs(btn.children) do
            for _, gch in ipairs(ch.children) do
              if gch.valid and gch.type == "sprite" and gch.sprite == "fewer-clicks-mask-badge" then
                return true
              end
            end
          end
          return false
        end

        sec_m.clear_slot(1)
        sec_m.set_slot(1, { value = { type = "virtual", name = "signal-A", quality = "normal", comparator = "=" }, min = 5 })

        -- Candidate search: present on constant combinator, excluded on non-combinators.
        local comb_cands = context_search.find_candidates(nr_comb, "both", 12, 16)
        local found_virt_comb = false
        for _, c in ipairs(comb_cands) do
          if c.type == "virtual" and c.name == "signal-A" then
            found_virt_comb = true
            break
          end
        end
        assert(found_virt_comb, "Expected virtual/signal-A in constant combinator candidates")

        if ins_wired and ins_wired.valid then
          local ins_cands = context_search.find_candidates(ins_wired, "item", 12, 16)
          for _, c in ipairs(ins_cands) do
            assert(c.type ~= "virtual", "Virtual signal must not appear on inserter candidates")
          end
        end

        open_entity_gui(player, nr_comb)
        local _, panel_els = find_panel_elements(player)
        local virt_btn = nil
        for _, el in ipairs(panel_els) do
          if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
            virt_btn = el
            break
          end
        end
        assert(virt_btn ~= nil, "Expected virtual signal-A pick button on constant combinator panel")
        assert(virt_btn.sprite == "virtual-signal/signal-A",
          "Expected sprite 'virtual-signal/signal-A', got " .. tostring(virt_btn.sprite))
        assert(has_grid_badge(virt_btn), "Expected fewer-clicks-mask-badge corner badge on virtual signal button")

        -- Alt+Click suppression: releasing Alt after Alt+Click on a Fewer Clicks element must not toggle Alt-mode.
        do
          local prev_show = player.game_view_settings.show_entity_info
          local ok_alt, err_alt = pcall(function()
            -- 1) show_entity_info=true -> Alt+LMB -> simulated Alt-release toggle to false -> restored to true.
            player.game_view_settings.show_entity_info = true
            controller.on_gui_click(make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
            player.game_view_settings.show_entity_info = false
            controller.on_player_toggled_alt_mode({
              name = defines.events.on_player_toggled_alt_mode,
              player_index = player.index,
              alt_mode = false,
              tick = game.tick + 5,
            })
            assert(player.game_view_settings.show_entity_info == true,
              "Expected Alt-mode toggle after Alt+Click to be reverted to true")

            -- 2) Subsequent intentional toggle must NOT be eaten.
            player.game_view_settings.show_entity_info = false
            controller.on_player_toggled_alt_mode({
              name = defines.events.on_player_toggled_alt_mode,
              player_index = player.index,
              alt_mode = false,
              tick = game.tick + 6,
            })
            assert(player.game_view_settings.show_entity_info == false,
              "Expected second intentional Alt-mode toggle to stay false")

            -- 3) show_entity_info=false -> two Alt+LMB clicks -> simulated Alt-release toggle to true -> restored to false.
            controller.on_gui_click(make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
            controller.on_gui_click(make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
            player.game_view_settings.show_entity_info = true
            controller.on_player_toggled_alt_mode({
              name = defines.events.on_player_toggled_alt_mode,
              player_index = player.index,
              alt_mode = true,
              tick = game.tick + 10,
            })
            assert(player.game_view_settings.show_entity_info == false,
              "Expected Alt-mode toggle after repeated Alt+Clicks to be reverted to false")

            -- 4) Expired suppression window must NOT revert toggle.
            player.game_view_settings.show_entity_info = true
            controller.on_gui_click(make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
            player.game_view_settings.show_entity_info = false
            controller.on_player_toggled_alt_mode({
              name = defines.events.on_player_toggled_alt_mode,
              player_index = player.index,
              alt_mode = false,
              tick = game.tick + controller.ALT_SUPPRESS_WINDOW_TICKS + 10,
            })
            assert(player.game_view_settings.show_entity_info == false,
              "Expected expired Alt-mode suppression window not to revert toggle")

            -- 5) Non-Alt click on a Fewer Clicks element clears suppression.
            player.game_view_settings.show_entity_info = true
            controller.on_gui_click(make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
            local mwin_tmp = player.gui.screen[mask_editor.WINDOW_NAME]
            local b1_tmp = mwin_tmp and mwin_tmp.valid and find_by_name(mwin_tmp, "bit_1") or nil
            if b1_tmp then
              controller.on_gui_click(make_click_event(player.index, b1_tmp, defines.mouse_button_type.left, false, false, false))
              controller.on_gui_click(make_click_event(player.index, b1_tmp, defines.mouse_button_type.left, false, false, false))
            end
            player.game_view_settings.show_entity_info = false
            controller.on_player_toggled_alt_mode({
              name = defines.events.on_player_toggled_alt_mode,
              player_index = player.index,
              alt_mode = false,
              tick = game.tick + 5,
            })
            assert(player.game_view_settings.show_entity_info == false,
              "Expected non-Alt click to clear Alt-mode suppression")
          end)
          player.game_view_settings.show_entity_info = prev_show
          if storage.suppress_alt_mode then
            storage.suppress_alt_mode[player.index] = nil
          end
          if not ok_alt then
            error(err_alt)
          end
        end

        -- Alt+LMB opens mask editor while keeping fewer_clicks_panel open.
        controller.on_gui_click(make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
        local mwin = player.gui.screen[mask_editor.WINDOW_NAME]
        assert(mwin ~= nil and mwin.valid, "Expected mask editor window after Alt+LMB")
        assert(find_panel_elements(player) ~= nil, "Expected fewer_clicks_panel to stay open alongside mask editor")

        -- Toggle bit 4 (8): 5 | 8 = 13.
        local b4 = find_by_name(mwin, "bit_4")
        assert(b4 ~= nil, "Expected bit_4 button")
        controller.on_gui_click(make_click_event(player.index, b4, defines.mouse_button_type.left, false, false, false))
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 13, "Expected value 13 after toggling bit 4")

        -- Toggle bit 32 (sign bit): 13 | 0x80000000 = -2147483635.
        local b32 = find_by_name(mwin, "bit_32")
        assert(b32 ~= nil, "Expected bit_32 button")
        controller.on_gui_click(make_click_event(player.index, b32, defines.mouse_button_type.left, false, false, false))
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == -2147483635, "Expected value -2147483635 after toggling bit 32")

        -- Shift+LMB bit 2 solos bit 2 -> value 2.
        local b2 = find_by_name(mwin, "bit_2")
        assert(b2 ~= nil, "Expected bit_2 button")
        controller.on_gui_click(make_click_event(player.index, b2, defines.mouse_button_type.left, true, false, false))
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 2, "Expected value 2 after Shift+LMB solo bit 2")

        -- All (-1) -> -1, Invert -> 0.
        local all_els = {}
        collect_elements(mwin, all_els)
        local btn_all, btn_inv = nil, nil
        for _, el in ipairs(all_els) do
          if el.tags.action == "mask_set_const" and el.tags.value == -1 then btn_all = el end
          if el.tags.action == "mask_invert" then btn_inv = el end
        end
        assert(btn_all ~= nil and btn_inv ~= nil, "Expected All and Invert buttons in mask editor")
        controller.on_gui_click(make_click_event(player.index, btn_all, defines.mouse_button_type.left, false, false, false))
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == -1, "Expected value -1 after All")
        controller.on_gui_click(make_click_event(player.index, btn_inv, defines.mouse_button_type.left, false, false, false))
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 0, "Expected value 0 after Invert")

        -- Hex confirm: 0x00000015 -> 21.
        local hex_tf = find_by_name(mwin, "fewer_clicks_mask_hex")
        assert(hex_tf ~= nil, "Expected hex textfield in mask editor")
        hex_tf.text = "0x00000015"
        controller.on_gui_confirmed({
          name = defines.events.on_gui_confirmed,
          tick = game.tick,
          player_index = player.index,
          element = hex_tf,
          alt = false,
          control = false,
          shift = false,
        })
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 21, "Expected value 21 after hex 0x00000015")

        -- Dec confirm: -1 -> -1.
        local dec_tf = find_by_name(mwin, "fewer_clicks_mask_dec")
        assert(dec_tf ~= nil, "Expected dec textfield in mask editor")
        dec_tf.text = "-1"
        controller.on_gui_confirmed({
          name = defines.events.on_gui_confirmed,
          tick = game.tick,
          player_index = player.index,
          element = dec_tf,
          alt = false,
          control = false,
          shift = false,
        })
        assert(mask_editor.read_signal_value(nr_comb, "signal-A") == -1, "Expected value -1 after dec -1")

        -- Saved masks & comments: save 1 via comment confirm, save 4 via Save button,
        -- test LMB/Shift+LMB/Shift+RMB apply/OR/remove, then delete via button and Ctrl+RMB.
        local fidx = player.force.index
        local prev_force_masks = storage.mask_presets and storage.mask_presets[fidx] and storage.mask_presets[fidx]["signal-A"]
        local ok_mp, err_mp = pcall(function()
          if storage.mask_presets and storage.mask_presets[fidx] then
            storage.mask_presets[fidx]["signal-A"] = nil
          end
          -- Set mask to 1 and confirm comment textfield ("Main rail").
          dec_tf.text = "1"
          controller.on_gui_confirmed({
            name = defines.events.on_gui_confirmed,
            tick = game.tick,
            player_index = player.index,
            element = dec_tf,
            alt = false,
            control = false,
            shift = false,
          })
          local comment_tf = find_by_name(mwin, "fewer_clicks_mask_comment")
          assert(comment_tf ~= nil, "Expected comment textfield in mask editor")
          comment_tf.text = "Main rail"
          controller.on_gui_confirmed({
            name = defines.events.on_gui_confirmed,
            tick = game.tick,
            player_index = player.index,
            element = comment_tf,
            alt = false,
            control = false,
            shift = false,
          })

          -- Set mask to 4 and save via Save button ("Fluids").
          dec_tf.text = "4"
          controller.on_gui_confirmed({
            name = defines.events.on_gui_confirmed,
            tick = game.tick,
            player_index = player.index,
            element = dec_tf,
            alt = false,
            control = false,
            shift = false,
          })
          comment_tf.text = "Fluids"
          local cur_els = {}
          collect_elements(mwin, cur_els)
          local save_btn = nil
          for _, el in ipairs(cur_els) do
            if el.valid and el.tags.action == "mask_save_preset" then
              save_btn = el
              break
            end
          end
          assert(save_btn ~= nil, "Expected mask_save_preset button")
          controller.on_gui_click(make_click_event(player.index, save_btn, defines.mouse_button_type.left, false, false, false))

          assert(mask_editor.describe_mask(fidx, "signal-A", 5) == "1: Main rail, 3: Fluids",
            "Expected combined single-bit description for mask 5")

          local function find_mask_action(action, mask_val)
            local els = {}
            collect_elements(mwin, els)
            for _, el in ipairs(els) do
              if el.valid and el.tags.action == action and el.tags.mask == mask_val then
                return el
              end
            end
            return nil
          end

          -- LMB apply 1 -> 1.
          local apply1 = find_mask_action("mask_apply_preset", 1)
          assert(apply1 ~= nil, "Expected saved mask button for 1")
          controller.on_gui_click(make_click_event(player.index, apply1, defines.mouse_button_type.left, false, false, false))
          assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 1, "LMB apply preset 1 failed")

          -- Shift+LMB OR 4 -> 5.
          local apply4 = find_mask_action("mask_apply_preset", 4)
          assert(apply4 ~= nil, "Expected saved mask button for 4")
          controller.on_gui_click(make_click_event(player.index, apply4, defines.mouse_button_type.left, true, false, false))
          assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 5, "Shift+LMB OR preset 4 failed")

          -- Shift+RMB remove 1 -> 4.
          local apply1_b = find_mask_action("mask_apply_preset", 1)
          assert(apply1_b ~= nil, "Expected saved mask button for 1 before remove")
          controller.on_gui_click(make_click_event(player.index, apply1_b, defines.mouse_button_type.right, true, false, false))
          assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 4, "Shift+RMB remove preset 1 failed")

          -- Delete 4 via trash button, delete 1 via Ctrl+RMB on apply button.
          local del4 = find_mask_action("mask_delete_preset", 4)
          assert(del4 ~= nil, "Expected mask_delete_preset button for 4")
          controller.on_gui_click(make_click_event(player.index, del4, defines.mouse_button_type.left, false, false, false))
          assert(#mask_editor.get_saved_masks(fidx, "signal-A") == 1, "Expected 1 saved mask after deleting 4")

          local apply1_del = find_mask_action("mask_apply_preset", 1)
          assert(apply1_del ~= nil, "Expected saved mask button for 1 before Ctrl+RMB delete")
          controller.on_gui_click(make_click_event(player.index, apply1_del, defines.mouse_button_type.right, false, true, false))
          assert(#mask_editor.get_saved_masks(fidx, "signal-A") == 0, "Expected 0 saved masks after Ctrl+RMB delete of 1")
        end)
        if storage.mask_presets and storage.mask_presets[fidx] then
          storage.mask_presets[fidx]["signal-A"] = prev_force_masks
        end
        if not ok_mp then
          error(err_mp)
        end

        -- Closing entity GUI must destroy mask editor.
        close_entity_gui(player, nr_comb)
        assert(not mask_editor.is_open(player), "Expected mask editor to close when entity GUI closes")
        sec_m.clear_slot(1)
      end
    end

    -- Interactive 32-bit Train Network Mask Editor test on decider combinator (2.1 constant outputs).
    if decider and decider.valid and prototypes.virtual_signal and prototypes.virtual_signal["signal-A"] then
      local cb_d = decider.get_or_create_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
      if cb_d and cb_d.valid then
        local function find_by_name_d(root, name)
          if not (root and root.valid) then return nil end
          if root.name == name then return root end
          for _, ch in ipairs(root.children) do
            local hit = find_by_name_d(ch, name)
            if hit then return hit end
          end
          return nil
        end

        local function has_grid_badge_d(btn)
          for _, ch in ipairs(btn.children) do
            for _, gch in ipairs(ch.children) do
              if gch.valid and gch.type == "sprite" and gch.sprite == "fewer-clicks-mask-badge" then
                return true
              end
            end
          end
          return false
        end

        local prev_params = cb_d.parameters
        local ok_d, err_d = pcall(function()
          cb_d.parameters = {
            conditions = {},
            outputs = {
              { signal = { type = "virtual", name = "signal-A" }, copy_count_from_input = false, constant = 5 },
            },
            else_outputs = {},
          }

          -- Candidate search: present on decider combinator, excluded on arithmetic combinator and inserter.
          local dec_cands = context_search.find_candidates(decider, "both", 12, 16)
          local found_virt_dec = false
          for _, c in ipairs(dec_cands) do
            if c.type == "virtual" and c.name == "signal-A" then
              found_virt_dec = true
              break
            end
          end
          assert(found_virt_dec, "Expected virtual/signal-A in decider combinator candidates")

          if arith and arith.valid then
            local arith_cands = context_search.find_candidates(arith, "both", 12, 16)
            for _, c in ipairs(arith_cands) do
              assert(c.type ~= "virtual", "Virtual signal must not appear on arithmetic combinator candidates")
            end
          end
          if ins_wired and ins_wired.valid then
            local ins_cands = context_search.find_candidates(ins_wired, "item", 12, 16)
            for _, c in ipairs(ins_cands) do
              assert(c.type ~= "virtual", "Virtual signal must not appear on inserter candidates")
            end
          end

          open_entity_gui(player, decider)
          local _, dec_panel_els = find_panel_elements(player)
          local d_virt_btn = nil
          for _, el in ipairs(dec_panel_els) do
            if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
              d_virt_btn = el
              break
            end
          end
          assert(d_virt_btn ~= nil, "Expected virtual signal-A pick button on decider combinator panel")
          assert(d_virt_btn.sprite == "virtual-signal/signal-A",
            "Expected decider sprite 'virtual-signal/signal-A', got " .. tostring(d_virt_btn.sprite))
          assert(d_virt_btn.number == 5, "Expected decider virtual button number == 5, got " .. tostring(d_virt_btn.number))
          assert(has_grid_badge_d(d_virt_btn), "Expected fewer-clicks-mask-badge badge on decider virtual signal button")

          -- Alt+LMB opens mask editor targeting TRUE outputs.
          controller.on_gui_click(make_click_event(player.index, d_virt_btn, defines.mouse_button_type.left, false, false, true))
          local dwin = player.gui.screen[mask_editor.WINDOW_NAME]
          assert(dwin ~= nil and dwin.valid, "Expected mask editor window on decider Alt+LMB")
          local db4 = find_by_name_d(dwin, "bit_4")
          assert(db4 ~= nil, "Expected bit_4 button on decider mask editor")
          controller.on_gui_click(make_click_event(player.index, db4, defines.mouse_button_type.left, false, false, false))
          assert(mask_editor.read_signal_value(decider, "signal-A", "outputs") == 13,
            "Expected decider output value 13 after toggling bit 4")
          local p_out = cb_d.parameters
          assert(p_out and p_out.outputs and p_out.outputs[1] and p_out.outputs[1].constant == 13 and p_out.outputs[1].copy_count_from_input == false,
            "Expected cb.parameters.outputs[1] constant=13, copy_count_from_input=false")

          -- All (-1) -> -1; Clear removes output.
          local d_els = {}
          collect_elements(dwin, d_els)
          local d_all, d_clear = nil, nil
          for _, el in ipairs(d_els) do
            if el.valid and el.tags.action == "mask_set_const" and el.tags.value == -1 then d_all = el end
            if el.valid and el.tags.action == "mask_clear" then d_clear = el end
          end
          assert(d_all ~= nil and d_clear ~= nil, "Expected All and Clear buttons in decider mask editor")
          controller.on_gui_click(make_click_event(player.index, d_all, defines.mouse_button_type.left, false, false, false))
          assert(mask_editor.read_signal_value(decider, "signal-A", "outputs") == -1,
            "Expected decider output value -1 after All")
          controller.on_gui_click(make_click_event(player.index, d_clear, defines.mouse_button_type.left, false, false, false))
          local p_cleared = cb_d.parameters
          assert(#((p_cleared and p_cleared.outputs) or {}) == 0, "Expected Clear to remove decider output")
          assert(not mask_editor.is_open(player), "Expected Clear to close decider mask editor")

          -- Add a signal-A condition only (no outputs): Alt+LMB must NOT open editor or add an output.
          cb_d.add_condition({ first_signal = { type = "virtual", name = "signal-A" }, comparator = ">", constant = 0 })
          open_entity_gui(player, decider)
          local _, dec_panel_els2 = find_panel_elements(player)
          local d_virt_btn2 = nil
          for _, el in ipairs(dec_panel_els2) do
            if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
              d_virt_btn2 = el
              break
            end
          end
          assert(d_virt_btn2 ~= nil, "Expected decider virtual signal-A pick button with condition")
          assert(not has_grid_badge_d(d_virt_btn2), "Must NOT show mask badge when signal-A is only a condition")
          controller.on_gui_click(make_click_event(player.index, d_virt_btn2, defines.mouse_button_type.left, false, false, true))
          assert(not mask_editor.is_open(player), "Alt+LMB must NOT open mask editor when decider has no signal-A output")
          local p_no_add = cb_d.parameters
          assert(#((p_no_add and p_no_add.outputs) or {}) == 0 and #((p_no_add and p_no_add.else_outputs) or {}) == 0,
            "Alt+LMB must NOT create a new decider output")

          -- Add signal-A as an ELSE output: plain Alt+LMB (no Shift!) opens editor targeting else_outputs.
          cb_d.add_else_output({ signal = { type = "virtual", name = "signal-A" }, copy_count_from_input = true })
          open_entity_gui(player, decider)
          local _, dec_panel_els3 = find_panel_elements(player)
          local d_virt_btn3 = nil
          for _, el in ipairs(dec_panel_els3) do
            if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
              d_virt_btn3 = el
              break
            end
          end
          assert(d_virt_btn3 ~= nil, "Expected decider virtual signal-A pick button with else output")
          assert(has_grid_badge_d(d_virt_btn3), "Expected mask badge when signal-A exists in else_outputs")
          controller.on_gui_click(make_click_event(player.index, d_virt_btn3, defines.mouse_button_type.left, false, false, true))
          local dwin2 = player.gui.screen[mask_editor.WINDOW_NAME]
          assert(dwin2 ~= nil and dwin2.valid, "Expected mask editor window on decider plain Alt+LMB for else_outputs")
          local db1 = find_by_name_d(dwin2, "bit_1")
          assert(db1 ~= nil, "Expected bit_1 button on decider else mask editor")
          controller.on_gui_click(make_click_event(player.index, db1, defines.mouse_button_type.left, false, false, false))
          assert(mask_editor.read_signal_value(decider, "signal-A", "else_outputs") == 1,
            "Expected read_signal_value(else_outputs) == 1 after Alt+LMB + bit 1")
          local p_else = cb_d.parameters
          assert(p_else and p_else.else_outputs and p_else.else_outputs[1]
            and p_else.else_outputs[1].copy_count_from_input == false
            and (p_else.else_outputs[1].constant == nil or p_else.else_outputs[1].constant == 1),
            "Expected cb.parameters.else_outputs[1] constant=1/nil after Alt+LMB + bit 1, got: " .. serpent.line(p_else))

          local db3 = find_by_name_d(dwin2, "bit_3")
          assert(db3 ~= nil, "Expected bit_3 button on decider else mask editor")
          controller.on_gui_click(make_click_event(player.index, db3, defines.mouse_button_type.left, false, false, false))
          assert(mask_editor.read_signal_value(decider, "signal-A", "else_outputs") == 5,
            "Expected read_signal_value(else_outputs) == 5 after toggling bit 3")
          local p_else2 = cb_d.parameters
          assert(p_else2 and p_else2.else_outputs and p_else2.else_outputs[1] and p_else2.else_outputs[1].constant == 5,
            "Expected cb.parameters.else_outputs[1] constant=5 after toggling bit 3, got: " .. serpent.line(p_else2))

          close_entity_gui(player, decider)
          assert(not mask_editor.is_open(player), "Expected mask editor to close when decider GUI closes")
        end)
        cb_d.parameters = prev_params
        if not ok_d then
          error(err_d)
        end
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
  assert_expr("s/2r", 13)
  assert_expr("min(5)", 5)
  assert_expr("max(1, 2, 3, 4)", 4)
  assert_expr("min(2r + 1, s/2 + 1)", 9)
  assert_expr("max(i, 2r, s/4, 10)", 25)

  assert(request_expr.eval_count(request_expr.parse("2.1"), ctx) == 3, "eval_count ceil failed")
  assert(request_expr.eval_count(request_expr.parse("0.1"), ctx) == 1, "eval_count 0.1 failed")
  assert(request_expr.eval_count(request_expr.parse("2.0"), ctx) == 2, "eval_count 2.0 failed")
  assert(request_expr.eval_count(request_expr.parse("0"), ctx) == 1, "eval_count min clamp failed")
  assert(request_expr.eval_count(request_expr.parse("-50"), ctx) == 1, "eval_count negative clamp failed")
  assert(request_expr.eval_count(request_expr.parse("10g"), ctx) == value_spec.INT32_MAX, "eval_count INT32_MAX clamp failed")
  assert(request_expr.eval(request_expr.parse("10 / 0"), ctx) == nil, "division by zero must return nil")

  assert(request_expr.eval_signed_int(request_expr.parse("0.1"), ctx) == 1, "eval_signed_int 0.1 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("2.1"), ctx) == 3, "eval_signed_int 2.1 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("2.0"), ctx) == 2, "eval_signed_int 2.0 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("0"), ctx) == 0, "eval_signed_int 0 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-0.1"), ctx) == -1, "eval_signed_int -0.1 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-2.1"), ctx) == -3, "eval_signed_int -2.1 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-2.0"), ctx) == -2, "eval_signed_int -2.0 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-s/4"), { s = 1, r = 1, c = 1, i = 1 }) == -1, "eval_signed_int -s/4 (s=1) failed")
  assert(request_expr.eval_signed_int(request_expr.parse("10 / 3"), ctx) == 4, "eval_signed_int 10 / 3 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-10 / 3"), ctx) == -4, "eval_signed_int -10 / 3 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("0.5 * 5"), ctx) == 3, "eval_signed_int 0.5 * 5 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-0.5 * 5"), ctx) == -3, "eval_signed_int -0.5 * 5 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("round(10 / 3)"), ctx) == 3, "eval_signed_int round(10 / 3) failed")
  assert(request_expr.eval_signed_int(request_expr.parse("round(-10 / 3)"), ctx) == -3, "eval_signed_int round(-10 / 3) failed")
  assert(request_expr.eval_signed_int(request_expr.parse("round(0.5 * 5)"), ctx) == 3, "eval_signed_int round(0.5 * 5) failed")
  assert(request_expr.eval_signed_int(request_expr.parse("2round(10 / 3)"), ctx) == 6, "eval_signed_int 2round(10 / 3) failed")
  assert(request_expr.eval_signed_int(request_expr.parse("(i / c) * 30"), { s = 1, r = 1, c = 10, i = 1 }) == 30, "eval_signed_int immediate div rounding failed")
  assert(request_expr.eval_signed_int(request_expr.parse("round((i / c) * 30)"), { s = 1, r = 1, c = 10, i = 1 }) == 3, "eval_signed_int round() float precision failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-40"), ctx) == -40, "eval_signed_int -40 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-50k"), ctx) == -50000, "eval_signed_int -50k failed")
  assert(request_expr.eval_signed_int(request_expr.parse("0"), ctx) == 0, "eval_signed_int 0 failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-0.5s"), ctx) == -50, "eval_signed_int -0.5s failed")
  assert(request_expr.eval_signed_int(request_expr.parse("-10g"), ctx) == value_spec.INT32_MIN, "eval_signed_int INT32_MIN clamp failed")
  assert(request_expr.eval_signed_int(request_expr.parse("10 / 0"), ctx) == nil, "eval_signed_int div0 must return nil")

  local bad_exprs = { "", "   ", "abc", "min()", "min(1, )", "1 2", "(1+2", "1.2.3", "2x", "min", "max 1", "round()", "round(1, 2)", "round" }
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

  -- gui.mask_editor: pure 32-bit bitmask helpers
  assert(mask_editor.to_u32(0) == 0, "to_u32(0)")
  assert(mask_editor.to_u32(1) == 1, "to_u32(1)")
  assert(mask_editor.to_u32(13) == 13, "to_u32(13)")
  assert(mask_editor.to_u32(-1) == 4294967295, "to_u32(-1)")
  assert(mask_editor.to_u32(-2147483648) == 2147483648, "to_u32(-2147483648)")
  assert(mask_editor.to_u32(2147483647) == 2147483647, "to_u32(2147483647)")

  assert(mask_editor.to_i32(0) == 0, "to_i32(0)")
  assert(mask_editor.to_i32(1) == 1, "to_i32(1)")
  assert(mask_editor.to_i32(13) == 13, "to_i32(13)")
  assert(mask_editor.to_i32(4294967295) == -1, "to_i32(0xFFFFFFFF)")
  assert(mask_editor.to_i32(2147483648) == -2147483648, "to_i32(0x80000000)")
  assert(mask_editor.to_i32(2147483647) == 2147483647, "to_i32(0x7FFFFFFF)")

  assert(mask_editor.format_hex(0) == "0x00000000", "format_hex(0)")
  assert(mask_editor.format_hex(1) == "0x00000001", "format_hex(1)")
  assert(mask_editor.format_hex(13) == "0x0000000D", "format_hex(13)")
  assert(mask_editor.format_hex(-1) == "0xFFFFFFFF", "format_hex(-1)")
  assert(mask_editor.format_hex(-2147483648) == "0x80000000", "format_hex(-2147483648)")
  assert(mask_editor.format_hex(2147483647) == "0x7FFFFFFF", "format_hex(2147483647)")

  assert(mask_editor.parse_hex("0") == 0, "parse_hex 0")
  assert(mask_editor.parse_hex("0x0000000d") == 13, "parse_hex 0x...d")
  assert(mask_editor.parse_hex("#FFFFFFFF") == -1, "parse_hex #FFFFFFFF")
  assert(mask_editor.parse_hex("0X80000000") == -2147483648, "parse_hex 0X80000000")
  assert(mask_editor.parse_hex("7fffffff") == 2147483647, "parse_hex 7fffffff")
  assert(mask_editor.parse_hex("") == nil, "parse_hex empty")
  assert(mask_editor.parse_hex("0x100000000") == nil, "parse_hex overflow")
  assert(mask_editor.parse_hex("0xZZ") == nil, "parse_hex invalid chars")

  assert(mask_editor.parse_dec("0") == 0, "parse_dec 0")
  assert(mask_editor.parse_dec("1") == 1, "parse_dec 1")
  assert(mask_editor.parse_dec("13") == 13, "parse_dec 13")
  assert(mask_editor.parse_dec("-1") == -1, "parse_dec -1")
  assert(mask_editor.parse_dec("4294967295") == -1, "parse_dec max u32")
  assert(mask_editor.parse_dec("-2147483648") == -2147483648, "parse_dec min i32")
  assert(mask_editor.parse_dec("2147483647") == 2147483647, "parse_dec max i32")
  assert(mask_editor.parse_dec("-2147483649") == nil, "parse_dec underflow")
  assert(mask_editor.parse_dec("4294967296") == nil, "parse_dec overflow")
  assert(mask_editor.parse_dec("12.5") == nil, "parse_dec float")
  assert(mask_editor.parse_dec("abc") == nil, "parse_dec alpha")

  assert(mask_editor.format_bits_summary(0) == "none", "format_bits_summary(0)")
  assert(mask_editor.format_bits_summary(1) == "1", "format_bits_summary(1)")
  assert(mask_editor.format_bits_summary(13) == "1, 3-4", "format_bits_summary(13)")
  assert(mask_editor.format_bits_summary(-1) == "all", "format_bits_summary(-1)")
  assert(mask_editor.format_bits_summary(-2147483648) == "32", "format_bits_summary(-2147483648)")
  assert(mask_editor.format_bits_summary(2147483647) == "1-31", "format_bits_summary(2147483647)")

  -- gui.mask_editor: force-scoped per-signal saved masks & comments
  local test_fidx = 65532
  storage.mask_presets = storage.mask_presets or {}
  local prev_force_presets = storage.mask_presets[test_fidx]
  storage.mask_presets[test_fidx] = nil
  local ok_mm, err_mm = pcall(function()
    assert(mask_editor.save_mask(test_fidx, "signal-A", 1, "") == nil, "save_mask must reject empty comment")
    assert(mask_editor.save_mask(test_fidx, "signal-A", 1, "   ") == nil, "save_mask must reject whitespace comment")
    assert(mask_editor.save_mask(test_fidx, "signal-A", 1, "  Main rail  ") ~= nil, "save_mask 1 failed")
    assert(mask_editor.save_mask(test_fidx, "signal-A", 4, "Fluids") ~= nil, "save_mask 4 failed")
    assert(#mask_editor.get_saved_masks(test_fidx, "signal-A") == 2, "expected 2 saved masks for signal-A")
    assert(#mask_editor.get_saved_masks(test_fidx, "signal-B") == 0, "saved masks must isolate signals")

    -- Updating an existing mask updates its comment in place.
    local updated = mask_editor.save_mask(test_fidx, "signal-A", 1, "Main")
    assert(updated ~= nil and updated.comment == "Main", "save_mask update in place failed")
    assert(#mask_editor.get_saved_masks(test_fidx, "signal-A") == 2, "save_mask update must not duplicate entry")

    -- describe_mask: exact, single-bit composition, then exact override.
    assert(mask_editor.describe_mask(test_fidx, "signal-A", 1) == "Main", "describe_mask exact 1 failed")
    assert(mask_editor.describe_mask(test_fidx, "signal-A", 5) == "1: Main, 3: Fluids", "describe_mask composite 5 failed")
    assert(mask_editor.save_mask(test_fidx, "signal-A", 5, "Main + Fluids") ~= nil, "save_mask 5 failed")
    assert(mask_editor.describe_mask(test_fidx, "signal-A", 5) == "Main + Fluids", "describe_mask exact override 5 failed")

    assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 5) == true, "delete_saved_mask 5 failed")
    assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 5) == false, "delete_saved_mask missing should return false")
    assert(mask_editor.describe_mask(test_fidx, "signal-A", 5) == "1: Main, 3: Fluids", "describe_mask fallback after delete failed")
    assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 1) == true, "delete_saved_mask 1 failed")
    assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 4) == true, "delete_saved_mask 4 failed")
    assert(#mask_editor.get_saved_masks(test_fidx, "signal-A") == 0, "expected empty list after deleting all masks")
  end)
  storage.mask_presets[test_fidx] = prev_force_presets
  if not ok_mm then
    error(err_mm)
  end

  -- search.scorer: pairwise complementary descoring (evict second member before recent)
  if prototypes.item["iron-plate"] and prototypes.item["copper-plate"] and prototypes.item["steel-plate"] then
    local function mock_comp(stype, sname)
      if stype == "item" and sname == "iron-plate" then
        return { { type = "item", name = "copper-plate" } }
      elseif stype == "item" and sname == "copper-plate" then
        return { { type = "item", name = "iron-plate" } }
      end
      return nil
    end

    local add3, fin3 = scorer.make_collector("item", 3, false, mock_comp)
    add3("item", "iron-plate", 700, "direct_recipe")
    add3("item", "copper-plate", 500, "direct_recipe")
    add3("item", "steel-plate", 10, "recent")
    local res3 = fin3()
    assert(#res3 == 3, "scorer complementary max_count=3 expected 3 results")
    assert(res3[1].name == "iron-plate" and res3[2].name == "steel-plate" and res3[3].name == "copper-plate",
      string.format("expected [iron, steel, copper], got [%s, %s, %s]", res3[1].name, res3[2].name, res3[3].name))
    assert(res3[3].score < 1.0, "expected descored complementary score < 1.0, got " .. tostring(res3[3].score))

    local add2, fin2 = scorer.make_collector("item", 2, false, mock_comp)
    add2("item", "iron-plate", 700, "direct_recipe")
    add2("item", "copper-plate", 500, "direct_recipe")
    add2("item", "steel-plate", 10, "recent")
    local res2 = fin2()
    assert(#res2 == 2 and res2[1].name == "iron-plate" and res2[2].name == "steel-plate",
      "expected complementary secondary to be evicted before recent when max_count=2")

    local add_self, fin_self = scorer.make_collector("item", 3, false, mock_comp)
    add_self("item", "iron-plate", 1000, "self_config")
    add_self("item", "copper-plate", 1000, "self_config")
    add_self("item", "steel-plate", 10, "recent")
    local res_self = fin_self()
    assert(#res_self == 3 and res_self[3].name == "steel-plate",
      "expected both self_config complementary items to stay ahead of recent")
  end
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
