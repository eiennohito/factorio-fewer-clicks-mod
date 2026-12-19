-- Headless runtime smoke test suite for Fewer Clicks.
-- Loaded only when `workspace-smoke-harness` is active (never shipped in release zips).

local context_search = require("scripts.context_search")
local quick_gui = require("scripts.quick_gui")
local station_check = require("scripts.station_check")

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
  quick_gui.on_gui_opened(ev)
  station_check.on_gui_opened(ev)
end

local function close_entity_gui(player, entity)
  local ev = {
    name = defines.events.on_gui_closed,
    tick = game.tick,
    player_index = player.index,
    gui_type = defines.gui_type.entity,
    entity = entity,
  }
  quick_gui.on_gui_closed(ev)
  station_check.on_gui_closed(ev)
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
      quick_gui.on_gui_hover({
        name = defines.events.on_gui_hover,
        tick = game.tick,
        player_index = player.index,
        element = el,
      })
      stats.hovers = stats.hovers + 1
      if hovered == 0 and full_clicks then
        quick_gui.on_pipette({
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
      quick_gui.on_gui_leave({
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
        quick_gui.on_gui_click(make_click_event(player.index, pick_el, c[1], c[2], c[3]))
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
        quick_gui.on_gui_click(make_click_event(player.index, chip, c[1], c[2], c[3]))
        stats.clicks = stats.clicks + 1
      end
    end

    -- Exercise block ingredients and value preset buttons if present.
    local block_btn = find_first_action_el(player, "add_block_ingredients")
    if block_btn then
      quick_gui.on_gui_click(make_click_event(player.index, block_btn, defines.mouse_button_type.left, false, false))
      stats.clicks = stats.clicks + 1
    end
    local val_btn = find_first_action_el(player, "comb_val_preset")
    if val_btn then
      quick_gui.on_gui_click(make_click_event(player.index, val_btn, defines.mouse_button_type.left, false, false))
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
      quick_gui.on_gui_click(make_click_event(player.index, inp, defines.mouse_button_type.left, false, false))
      quick_gui.on_gui_text_changed({
        name = defines.events.on_gui_text_changed,
        tick = game.tick,
        player_index = player.index,
        element = inp,
        text = txt,
      })
      quick_gui.on_gui_confirmed({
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

    -- Exercise combinator value input field.
    for _, txt in ipairs({ "-50k", "-10x" }) do
      local inp = find_first_action_el(player, "comb_val_input")
      if not inp then
        break
      end
      inp.text = txt
      quick_gui.on_gui_click(make_click_event(player.index, inp, defines.mouse_button_type.left, false, false))
      quick_gui.on_gui_text_changed({
        name = defines.events.on_gui_text_changed,
        tick = game.tick,
        player_index = player.index,
        element = inp,
        text = txt,
      })
      quick_gui.on_confirm_gui({
        name = 0 --[[@as defines.events]],
        input_name = "fewer-clicks-confirm-gui",
        tick = game.tick,
        player_index = player.index,
        cursor_position = { 0, 0 },
        cursor_display_location = { 0, 0 },
        in_gui = true,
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
  local req_chest = add({ name = "requester-chest", position = { -4, 0 } })
  local buf_chest = add({ name = "buffer-chest", position = { -6, 0 } })
  local sto_chest = add({ name = "storage-chest", position = { -6, 2 } })
  if sto_chest and prototypes.item["iron-plate"] then
    pcall(function() sto_chest.set_filter(1, "iron-plate") end)
  end
  local pp_chest = add({ name = "passive-provider-chest", position = { -4, 2 } })
  local ap_chest = add({ name = "active-provider-chest", position = { -2, 2 } })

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
    { pp_chest, "item" },
    { ap_chest, "item" },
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
    station_check.evaluate_combinator(comb)
    stats.station_checks = stats.station_checks + 1
  end
  if prototypes.item["iron-gear-wheel"] then
    context_search.find_recipe_for_signal(comb or req_chest, "player", "item", "iron-gear-wheel", 24, true)
  end

  -- Interactive GUI verification if a player exists on the map.
  local player = game.players[1]
  if player and player.valid then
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
      station_check.evaluate_combinator(comb)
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
