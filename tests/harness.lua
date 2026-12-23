-- Shared headless test harness and surface/GUI isolation helpers for Fewer Clicks.

local reservoir_check = require("scripts.station.reservoir_check")
local mask_editor = require("scripts.gui.mask_editor")
local controller = require("scripts.gui.controller")

local M = {}

---@param root LuaGuiElement?
---@param out LuaGuiElement[]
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

---@param player LuaPlayer
---@return LuaGuiElement?, LuaGuiElement[]
local function find_panel_elements(player)
  local panel = player.gui.relative["fewer_clicks_panel"]
  if not (panel and panel.valid) then
    return nil, {}
  end
  local list = {}
  collect_elements(panel, list)
  return panel, list
end

---@param player LuaPlayer
---@param action string
---@return LuaGuiElement?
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

---@param root LuaGuiElement?
---@param name string
---@return LuaGuiElement?
local function find_by_name(root, name)
  if not (root and root.valid) then
    return nil
  end
  if root.name == name then
    return root
  end
  for _, ch in ipairs(root.children) do
    local hit = find_by_name(ch, name)
    if hit then
      return hit
    end
  end
  return nil
end

---@param btn LuaGuiElement
---@return boolean
local function has_mask_badge(btn)
  for _, ch in ipairs(btn.children) do
    for _, gch in ipairs(ch.children) do
      if gch.valid and gch.type == "sprite" and gch.sprite == "fewer-clicks-mask-badge" then
        return true
      end
    end
  end
  return false
end

---@param a LuaEntity?
---@param b LuaEntity?
---@param conn_a? defines.wire_connector_id
---@param conn_b? defines.wire_connector_id
local function wire_red(a, b, conn_a, conn_b)
  local id_a = conn_a or defines.wire_connector_id.circuit_red
  local id_b = conn_b or defines.wire_connector_id.circuit_red
  local ca = a and a.valid and a.get_wire_connector(id_a, true)
  local cb = b and b.valid and b.get_wire_connector(id_b, true)
  if ca and cb then
    ca.connect_to(cb, false)
  end
end

---@param surface LuaSurface
---@param spec { name: string?, position: MapPosition, force?: ForceID, direction?: defines.direction }
---@return LuaEntity?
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

---@param player_index uint
---@param el LuaGuiElement
---@param button? defines.mouse_button_type
---@param shift? boolean
---@param control? boolean
---@param alt? boolean
---@return EventData.on_gui_click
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

---@param player LuaPlayer
---@param entity LuaEntity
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

---@param player LuaPlayer
---@param entity? LuaEntity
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

---@param player LuaPlayer
---@param entity LuaEntity?
---@param stats table
---@param full_clicks boolean
local function exercise_entity_gui(player, entity, stats, full_clicks)
  if not (entity and entity.valid) then
    return
  end

  open_entity_gui(player, entity)
  stats.entities_opened = (stats.entities_opened or 0) + 1

  local panel, elems = find_panel_elements(player)
  if not panel then
    close_entity_gui(player, entity)
    return
  end
  stats.panels_rendered = (stats.panels_rendered or 0) + 1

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
      stats.hovers = (stats.hovers or 0) + 1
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
        stats.clicks = (stats.clicks or 0) + 1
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
        stats.clicks = (stats.clicks or 0) + 1
      end
    end

    -- Exercise request preset chip clicks (activate, pin A, pin B, lock/unlock).
    for _, c in ipairs(chip_combos) do
      local chip = find_first_action_el(player, "req_preset_select")
      if chip then
        controller.on_gui_click(make_click_event(player.index, chip, c[1], c[2], c[3]))
        stats.clicks = (stats.clicks or 0) + 1
      end
    end

    -- Exercise block ingredients button if present.
    local block_btn = find_first_action_el(player, "add_block_ingredients")
    if block_btn then
      controller.on_gui_click(make_click_event(player.index, block_btn, defines.mouse_button_type.left, false, false))
      stats.clicks = (stats.clicks or 0) + 1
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
      stats.text_commits = (stats.text_commits or 0) + 1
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
      stats.text_commits = (stats.text_commits or 0) + 1
    end
  end

  close_entity_gui(player, entity)
  local leftover = player.gui.relative["fewer_clicks_panel"]
  assert(not (leftover and leftover.valid), "Panel was not destroyed after closing entity " .. entity.name)
end

---@param surface LuaSurface
---@return table
local function build_synthetic_fixture(surface)
  local spawned = {}
  local function add(spec)
    local ent = safe_spawn(surface, spec)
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
    local cb = comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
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
    local cb = ins_log.get_or_create_control_behavior() --[[@as LuaInserterControlBehavior?]]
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

  return {
    spawned = spawned,
    add = add,
    pump_empty = pump_empty,
    tank = tank,
    pump_wired = pump_wired,
    asm = asm,
    comb = comb,
    ins_wired = ins_wired,
    ins_filtered = ins_filtered,
    ins_log = ins_log,
    ins_plain = ins_plain,
    roboport = roboport,
    req_chest = req_chest,
    buf_chest = buf_chest,
    sto_chest = sto_chest,
    sto_chest_wired = sto_chest_wired,
    pp_chest = pp_chest,
    pp_chest_wired = pp_chest_wired,
    ap_chest = ap_chest,
    ap_chest_wired = ap_chest_wired,
    req_chest_wired = req_chest_wired,
    buf_chest_wired = buf_chest_wired,
    mine_plain = mine_plain,
    mine_wired = mine_wired,
    arith = arith,
    decider = decider,
    splitter = splitter,
    lamp = lamp,
  }
end

function M.create_context()
  for sname, s in pairs(game.surfaces) do
    if (sname == "fc-verify" or sname:match("^fc%-verify%-")) and s and s.valid then
      game.delete_surface(s)
    end
  end

  local surface_name = "fc-verify"
  local suffix = 0
  while game.surfaces[surface_name] do
    suffix = suffix + 1
    surface_name = "fc-verify-" .. tostring(suffix)
  end

  local surface = game.create_surface(surface_name, { width = 64, height = 64 })
  surface.request_to_generate_chunks({ 0, 0 }, 2)
  surface.force_generate_chunk_requests()

  local player = game.players[1]
  local prev_opened = (player and player.valid) and player.opened or nil

  local ctx
  ctx = {
    surface = surface,
    player = (player and player.valid) and player or nil,
    collect_elements = collect_elements,
    find_panel_elements = find_panel_elements,
    find_first_action_el = find_first_action_el,
    find_by_name = find_by_name,
    has_mask_badge = has_mask_badge,
    wire_red = wire_red,
    safe_spawn = function(spec)
      return safe_spawn(surface, spec)
    end,
    make_click_event = make_click_event,
    open_entity_gui = open_entity_gui,
    close_entity_gui = close_entity_gui,
    exercise_entity_gui = exercise_entity_gui,
    build_synthetic_fixture = function()
      return build_synthetic_fixture(surface)
    end,
    reset_case = function()
      if ctx.player and ctx.player.valid then
        pcall(function()
          if mask_editor.is_open(ctx.player) then
            mask_editor.close(ctx.player)
          end
        end)
        pcall(function() close_entity_gui(ctx.player, nil) end)
        pcall(function() ctx.player.clear_cursor() end)
      end
      if surface and surface.valid then
        for _, ent in ipairs(surface.find_entities()) do
          if ent and ent.valid then
            ent.destroy()
          end
        end
      end
    end,
    teardown = function()
      if ctx.player and ctx.player.valid then
        pcall(function()
          if mask_editor.is_open(ctx.player) then
            mask_editor.close(ctx.player)
          end
        end)
        pcall(function() close_entity_gui(ctx.player, nil) end)
        pcall(function() ctx.player.opened = prev_opened end)
      end
      if surface and surface.valid then
        pcall(function() game.delete_surface(surface) end)
      end
    end,
  }
  return ctx
end

return M
