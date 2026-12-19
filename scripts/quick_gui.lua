-- Relative quick-configuration GUI for inserters, pumps, loaders, and splitters.
-- Replaces Filter Helper with direct+partial-build contextual search and 1-click circuit presets.

local context_search = require("scripts.context_search")
local station_check = require("scripts.station_check")
local station_stacks = require("scripts.station_stacks")

local M = {}

local PANEL_NAME = "fewer_clicks_panel"
local STATION_STACKS_FLOW_NAME = "fewer_clicks_station_stacks_flow"
local STATION_STACKS_LABEL_NAME = "fewer_clicks_station_stacks"
local STATION_WARNING_LABEL_NAME = "fewer_clicks_station_warning"

local ENTITY_GUI_MAP = {
  ["inserter"] = { gui = defines.relative_gui_type.inserter_gui, mode = "item" },
  ["pump"] = { gui = defines.relative_gui_type.pump_gui, mode = "fluid" },
  ["loader"] = { gui = defines.relative_gui_type.loader_gui, mode = "item" },
  ["loader-1x1"] = { gui = defines.relative_gui_type.loader_gui, mode = "item" },
  ["splitter"] = { gui = defines.relative_gui_type.splitter_gui, mode = "item" },
  ["lane-splitter"] = { gui = defines.relative_gui_type.splitter_gui, mode = "item" },
  ["constant-combinator"] = { gui = defines.relative_gui_type.constant_combinator_gui, mode = "both" },
}

local GENERIC_ON_OFF_GUI_MAP = {
  ["transport-belt"] = { gui = defines.relative_gui_type.transport_belt_gui, mode = "both", generic = true },
  ["assembling-machine"] = { gui = defines.relative_gui_type.assembling_machine_gui, mode = "both", generic = true },
  ["furnace"] = { gui = defines.relative_gui_type.furnace_gui, mode = "both", generic = true },
  ["boiler"] = { gui = defines.relative_gui_type.boiler_gui, mode = "both", generic = true },
  ["mining-drill"] = { gui = defines.relative_gui_type.mining_drill_gui, mode = "both", generic = true },
  ["lamp"] = { gui = defines.relative_gui_type.lamp_gui, mode = "both", generic = true },
  ["offshore-pump"] = { gui = defines.relative_gui_type.generic_on_off_entity_gui, mode = "both", generic = true },
  ["power-switch"] = { gui = defines.relative_gui_type.power_switch_gui, mode = "both", generic = true },
  ["train-stop"] = { gui = defines.relative_gui_type.train_stop_gui, mode = "both", generic = true },
  ["agricultural-tower"] = { gui = defines.relative_gui_type.agriculture_tower_gui, mode = "both", generic = true },
  ["asteroid-collector"] = { gui = defines.relative_gui_type.asteroid_collector_gui, mode = "both", generic = true },
  ["turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["ammo-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["electric-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["fluid-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["artillery-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["programmable-speaker"] = { gui = defines.relative_gui_type.programmable_speaker_gui, mode = "both", generic = true, condition_only = true },
  ["rail-signal"] = { gui = defines.relative_gui_type.rail_signal_base_gui, mode = "both", generic = true, condition_only = true, enable_field = "close_signal" },
  ["rail-chain-signal"] = { gui = defines.relative_gui_type.rail_signal_base_gui, mode = "both", generic = true, condition_only = true, enable_field = "close_signal" },
  ["wall"] = { gui = defines.relative_gui_type.wall_gui, mode = "both", generic = true, condition_only = true, enable_field = "open_gate" },
}

local CIRCUIT_CONNECTOR_IDS = {
  defines.wire_connector_id.circuit_red,
  defines.wire_connector_id.circuit_green,
}

local FLIP_COMPARATOR = {
  [">"] = "<",
  ["<"] = ">",
  [">="] = "<=",
  ["<="] = ">=",
  ["≥"] = "<=",
  ["≤"] = ">=",
}

local PROTO_TABLE_BY_SIG_TYPE = {
  ["item"] = "item",
  ["fluid"] = "fluid",
  ["virtual"] = "virtual_signal",
  ["entity"] = "entity",
  ["recipe"] = "recipe",
  ["space-location"] = "space_location",
  ["asteroid-chunk"] = "asteroid_chunk",
  ["quality"] = "quality",
}

local RICH_TAG_BY_SIG_TYPE = {
  ["item"] = "item",
  ["fluid"] = "fluid",
  ["virtual"] = "virtual-signal",
  ["entity"] = "entity",
  ["recipe"] = "recipe",
  ["space-location"] = "space-location",
  ["asteroid-chunk"] = "asteroid-chunk",
  ["quality"] = "quality",
}

local RICH_TAG_TO_SIG_TYPE = {
  ["item"] = "item",
  ["fluid"] = "fluid",
  ["virtual-signal"] = "virtual",
  ["virtual"] = "virtual",
  ["entity"] = "entity",
  ["recipe"] = "recipe",
  ["space-location"] = "space-location",
  ["asteroid-chunk"] = "asteroid-chunk",
  ["quality"] = "quality",
}

local QUALITY_CAPABLE_SIG_TYPES = {
  ["item"] = true,
  ["entity"] = true,
  ["recipe"] = true,
  ["asteroid-chunk"] = true,
}

local SIGNAL_SHORTCUTS = {
  any = { type = "virtual", name = "signal-anything" },
  anything = { type = "virtual", name = "signal-anything" },
  all = { type = "virtual", name = "signal-everything" },
  everything = { type = "virtual", name = "signal-everything" },
}

local COMP_CANON = {
  [">"] = ">",
  ["<"] = "<",
  ["="] = "=",
  ["=="] = "=",
  [">="] = "≥",
  ["≥"] = "≥",
  ["<="] = "≤",
  ["≤"] = "≤",
  ["!="] = "≠",
  ["~="] = "≠",
  ["<>"] = "≠",
  ["≠"] = "≠",
}

local COMP_PATTERNS = {
  { ">=", "≥" },
  { "<=", "≤" },
  { "!=", "≠" },
  { "~=", "≠" },
  { "<>", "≠" },
  { "==", "=" },
  { "≥", "≥" },
  { "≤", "≤" },
  { "≠", "≠" },
  { "=", "=" },
  { ">", ">" },
  { "<", "<" },
}

local function canon_comparator(comp)
  return COMP_CANON[comp] or comp
end

local function get_signal_proto(sig_type, sig_name)
  local tbl_name = PROTO_TABLE_BY_SIG_TYPE[sig_type or "item"]
  if not tbl_name or not sig_name then
    return nil
  end
  local tbl = prototypes[tbl_name]
  return tbl and tbl[sig_name] or nil
end

local function is_valid_signal(sig)
  if type(sig) ~= "table" or type(sig.name) ~= "string" then
    return false
  end
  if not get_signal_proto(sig.type or "item", sig.name) then
    return false
  end
  if sig.quality and (not prototypes.quality or not prototypes.quality[sig.quality]) then
    return false
  end
  return true
end

local function effective_type(entity)
  if entity.type == "entity-ghost" then
    return entity.ghost_type
  end
  return entity.type
end

local function has_circuit_wire(entity)
  for _, cid in ipairs(CIRCUIT_CONNECTOR_IDS) do
    local ok, conn = pcall(function() return entity.get_wire_connector(cid, false) end)
    if ok and conn and conn.valid and (conn.connection_count or 0) > 0 then
      return true
    end
  end
  return false
end

local function read_on_off_state(entity, mapping)
  local has_wire = has_circuit_wire(entity)
  local cb = entity.get_control_behavior()
  local circuit_enabled = false
  local circuit_cond = nil
  local logistic_enabled = false
  local logistic_cond = nil

  if cb and cb.valid then
    if mapping and mapping.enable_field then
      local ok_en, en = pcall(function() return cb[mapping.enable_field] end)
      if ok_en and en then
        circuit_enabled = true
      end
    elseif not (mapping and mapping.condition_only) then
      local ok_en, en = pcall(function() return cb.circuit_enable_disable end)
      if ok_en and en then
        circuit_enabled = true
      end
    end

    local ok_cond, cond = pcall(function() return cb.circuit_condition end)
    if ok_cond and cond then
      circuit_cond = cond
    end

    if not (mapping and mapping.condition_only) then
      local ok_len, len = pcall(function() return cb.connect_to_logistic_network end)
      if ok_len and len then
        logistic_enabled = true
      end
      local ok_lcond, lcond = pcall(function() return cb.logistic_condition end)
      if ok_lcond and lcond then
        logistic_cond = lcond
      end
    end
  end

  -- Strict connection state + fallback priority: circuit -> logistic.
  local circuit_connected = has_wire
  local logistic_connected = logistic_enabled
  local is_connected = circuit_connected or logistic_connected
  local cond_target = nil
  if circuit_connected then
    cond_target = "circuit"
  elseif logistic_connected then
    cond_target = "logistic"
  end

  return {
    has_wire = has_wire,
    circuit_connected = circuit_connected,
    logistic_connected = logistic_connected,
    is_connected = is_connected,
    circuit_enabled = circuit_enabled,
    circuit_cond = circuit_cond,
    logistic_enabled = logistic_enabled,
    logistic_cond = logistic_cond,
    cond_target = cond_target,
  }
end

local function get_gui_mapping(entity)
  local etype = effective_type(entity)
  local mapping = ENTITY_GUI_MAP[etype]
  if mapping then
    if etype == "inserter" and (entity.filter_slot_count or 0) <= 0 then
      local on_off = read_on_off_state(entity, mapping)
      if not on_off.is_connected then
        return nil, etype
      end
    end
    return mapping, etype
  end
  if etype == "arithmetic-combinator" or etype == "decider-combinator" then
    local ename = entity.type == "entity-ghost" and entity.ghost_name or entity.name
    if string.find(ename, "cybersyn", 1, true)
      or string.find(ename, "ltn", 1, true)
      or string.find(ename, "logistic%-train")
    then
      return nil, etype
    end
    local gui_type = etype == "arithmetic-combinator"
      and defines.relative_gui_type.arithmetic_combinator_gui
      or defines.relative_gui_type.decider_combinator_gui
    return { gui = gui_type, mode = "both" }, etype
  end
  if etype == "logistic-container" then
    local proto = entity.type == "entity-ghost" and entity.ghost_prototype or entity.prototype
    if proto and (proto.logistic_mode == "requester" or proto.logistic_mode == "buffer") then
      return {
        gui = defines.relative_gui_type.container_gui,
        mode = "item",
        logistic_mode = proto.logistic_mode,
      }, etype
    end
  end
  local gmap = GENERIC_ON_OFF_GUI_MAP[etype]
  if gmap then
    local on_off = read_on_off_state(entity, gmap)
    if not on_off.is_connected then
      return nil, etype
    end
    return {
      gui = gmap.gui,
      mode = (on_off.cond_target == "logistic") and "item" or gmap.mode,
      generic = true,
      condition_only = gmap.condition_only,
      enable_field = gmap.enable_field,
      cond_target = on_off.cond_target,
    }, etype
  end
  return nil, etype
end

local function destroy_panel(player)
  if storage.hovered_signal then
    storage.hovered_signal[player.index] = nil
  end
  if storage.focused_textfield then
    storage.focused_textfield[player.index] = nil
  end
  local rel = player.gui.relative
  local existing = rel[PANEL_NAME]
  if existing and existing.valid then
    existing.destroy()
  end
end

local update_open_cond_snapshot

local function clear_open_station_combinator(player_index)
  if storage.open_station_combinators and storage.open_station_combinators[player_index] then
    storage.open_station_combinators[player_index] = nil
    M.sync_tick_handler()
  end
end

local function clear_open_cond_watch(player_index)
  if storage.open_cond_watch and storage.open_cond_watch[player_index] then
    storage.open_cond_watch[player_index] = nil
    M.sync_tick_handler()
  end
end

local function compute_station_panel_state(player, entity)
  local summary = station_stacks.analyze(entity)
  local check_res = player and player.valid
    and player.mod_settings["fewer-clicks-check-station-reservoirs"].value
  local prob = check_res and station_check.evaluate_combinator(entity) or nil
  local sig = (summary and summary.signature or "")
    .. "#"
    .. station_check.problem_signature(prob)
  return summary, prob, sig
end

local function update_station_section(player, summary, prob)
  if not (player and player.valid and (summary or prob)) then
    return false
  end
  local frame = player.gui.relative[PANEL_NAME]
  if not (frame and frame.valid) then
    return false
  end
  local flow = frame[STATION_STACKS_FLOW_NAME]
  if not (flow and flow.valid) then
    return false
  end
  local lbl = flow[STATION_STACKS_LABEL_NAME]
  local wlbl = flow[STATION_WARNING_LABEL_NAME]
  if (summary ~= nil) ~= (lbl ~= nil and lbl.valid) then
    return false
  end
  if (prob ~= nil) ~= (wlbl ~= nil and wlbl.valid) then
    return false
  end
  if summary and lbl and lbl.valid then
    lbl.caption = station_stacks.format_caption(summary)
    lbl.tooltip = station_stacks.format_tooltip(summary)
  end
  if prob and wlbl and wlbl.valid then
    wlbl.caption = station_check.format_panel_warning(prob)
    wlbl.tooltip = station_check.build_alert_message(prob)
  end
  return true
end

local function refresh_station_combinator_entry(player, ent, tracked, pidx, entry)
  local summary, prob, sig = compute_station_panel_state(player, ent)
  if not summary and not prob then
    tracked[pidx] = nil
    M.render(player, ent)
    return false
  elseif sig ~= entry.sig then
    entry.sig = sig
    if not update_station_section(player, summary, prob) then
      M.render(player, ent)
    end
  end
  return true
end

local function poll_open_guis()
  local tracked = storage.open_station_combinators
  local watched = storage.open_cond_watch
  local has_tracked = tracked and next(tracked) ~= nil
  local has_watched = watched and next(watched) ~= nil
  if not has_tracked and not has_watched then
    script.on_nth_tick(20, nil)
    return
  end

  if has_tracked then
    for pidx, entry in pairs(tracked) do
      local player = game.get_player(pidx)
      local ent = entry.entity
      if not (player and player.valid and ent and ent.valid) then
        tracked[pidx] = nil
      else
        refresh_station_combinator_entry(player, ent, tracked, pidx, entry)
      end
    end
  end

  if has_watched then
    for pidx, entry in pairs(watched) do
      local player = game.get_player(pidx)
      local ent = entry.entity
      if not (player and player.valid and ent and ent.valid) then
        watched[pidx] = nil
      else
        local etype = effective_type(ent)
        local raw_map = ENTITY_GUI_MAP[etype] or GENERIC_ON_OFF_GUI_MAP[etype]
        if not raw_map then
          watched[pidx] = nil
        else
          local on_off = read_on_off_state(ent, raw_map)
          if on_off.is_connected ~= entry.connected or on_off.cond_target ~= entry.target then
            entry.connected = on_off.is_connected
            entry.target = on_off.cond_target
            local mapping, m_etype = get_gui_mapping(ent)
            if mapping then
              storage.open_gui_entity = storage.open_gui_entity or {}
              storage.open_gui_entity[pidx] = ent
              update_open_cond_snapshot(player, ent, m_etype, mapping)
              M.render(player, ent)
            else
              if storage.open_gui_entity then
                storage.open_gui_entity[pidx] = nil
              end
              if storage.open_cond_snapshots then
                storage.open_cond_snapshots[pidx] = nil
              end
              destroy_panel(player)
            end
          end
        end
      end
    end
  end

  if not (tracked and next(tracked) ~= nil) and not (watched and next(watched) ~= nil) then
    script.on_nth_tick(20, nil)
  end
end

--- Restore or clear the conditional 3 Hz refresh handler (safe for on_load).
function M.sync_tick_handler()
  local has_tracked = storage.open_station_combinators and next(storage.open_station_combinators) ~= nil
  local has_watched = storage.open_cond_watch and next(storage.open_cond_watch) ~= nil
  if has_tracked or has_watched then
    script.on_nth_tick(20, poll_open_guis)
  else
    script.on_nth_tick(20, nil)
  end
end

---@param event EventData.on_entity_logistic_slot_changed
function M.on_entity_logistic_slot_changed(event)
  local entity = event.entity
  local tracked = storage.open_station_combinators
  if not (entity and entity.valid and tracked and next(tracked) ~= nil) then
    return
  end
  for pidx, entry in pairs(tracked) do
    if entry.entity == entity then
      local player = game.get_player(pidx)
      if player and player.valid then
        if not refresh_station_combinator_entry(player, entity, tracked, pidx, entry) then
          M.sync_tick_handler()
        end
      end
    end
  end
end

local function is_quality_mod_active()
  return (script.feature_flags and script.feature_flags.quality == true)
    and (script.active_mods and script.active_mods["quality"] ~= nil)
end

local function get_unlocked_qualities(player)
  if not is_quality_mod_active() then
    return {}
  end
  local force = player and player.valid and player.force or nil
  local list = {}
  for _, q in pairs(prototypes.quality) do
    if not q.hidden and (not force or force.is_quality_unlocked(q.name)) then
      list[#list + 1] = q
    end
  end
  table.sort(list, function(a, b)
    if a.level ~= b.level then
      return a.level < b.level
    end
    return a.name < b.name
  end)
  return list
end

local function get_player_quality(player)
  if not is_quality_mod_active() then
    return "normal"
  end
  local sel = storage.selected_quality and player and storage.selected_quality[player.index] or nil
  if sel and prototypes.quality[sel] then
    if not (player.force and player.force.valid) or player.force.is_quality_unlocked(sel) then
      return sel
    end
  end
  return "normal"
end

local function extract_filter_quality(f)
  if not f then
    return nil
  end
  local t = type(f)
  if t == "string" or t == "userdata" then
    return "normal"
  end
  if t == "table" then
    if f.quality then
      if type(f.quality) == "string" then
        return f.quality
      end
      return f.quality.name or "normal"
    end
    return nil
  end
  return nil
end

local function mark_signal_set(set, sig, target_q)
  if sig and sig.name then
    local stype = sig.type or "item"
    local sq = sig.quality or "normal"
    if stype ~= "item" or not is_quality_mod_active() or sq == target_q then
      set[stype .. "/" .. sig.name] = true
    end
  end
end

local function get_active_state(entity, etype, mapping, selected_q)
  local q_active = is_quality_mod_active()
  local target_q = q_active and (selected_q or "normal") or "normal"
  local active_filters = {}
  local active_signals = {}
  local active_signal_set = {}
  local can_slot_filter = (etype ~= "logistic-container")
  local fcount = can_slot_filter and (entity.filter_slot_count or 0) or 0
  if fcount > 0 then
    for i = 1, fcount do
      local ok, raw = pcall(function() return entity.get_filter(i) end)
      if not ok then
        break
      end
      local fname = context_search.extract_filter_name(raw)
      if fname then
        local fq = extract_filter_quality(raw)
        if not q_active or fq == target_q then
          active_filters[fname] = true
        end
      end
    end
  end

  if (etype == "splitter" or etype == "lane-splitter") and entity.splitter_filter then
    local raw = entity.splitter_filter
    local fname = context_search.extract_filter_name(raw)
    if fname then
      local fq = extract_filter_quality(raw)
      if not q_active or fq == target_q then
        active_filters[fname] = true
      end
    end
  end

  local fluid_filter = nil
  if etype == "pump" and (entity.fluids_count or 0) >= 1 then
    local ok, flt = pcall(function() return entity.get_fluid_filter(1) end)
    if ok and flt and flt.name then
      fluid_filter = flt.name
      active_filters[flt.name] = true
    end
  end

  local active_requests = {}
  if etype == "logistic-container" then
    local ok, secs_obj = pcall(function() return entity.get_logistic_sections() end)
    if ok and secs_obj and secs_obj.valid and secs_obj.sections then
      for _, sec in ipairs(secs_obj.sections) do
        if sec.active and sec.filters then
          local mult = sec.multiplier or 1
          for _, flt in ipairs(sec.filters) do
            if flt.value and (flt.value.type or "item") == "item" and flt.value.name
              and (flt.value.quality or "normal") == target_q
              and flt.min and flt.min > 0
            then
              local fname = flt.value.name
              local qty = math.floor(flt.min * mult + 0.5)
              active_requests[fname] = (active_requests[fname] or 0) + qty
              active_filters[fname] = true
            end
          end
        end
      end
    end
  end

  local cb = entity.get_control_behavior()
  local circuit_enabled = false
  local circuit_cond = nil
  local cond_target = nil
  local circuit_connected = false
  local logistic_connected = false
  local is_connected = false
  if cb and cb.valid then
    if etype == "constant-combinator" then
      local sections = cb.sections
      if sections then
        for _, sec in ipairs(sections) do
          if sec.active and sec.filters then
            local mult = sec.multiplier or 1
            for _, flt in ipairs(sec.filters) do
              if flt.value and flt.value.name then
                local stype = flt.value.type or "item"
                local fq = flt.value.quality or "normal"
                if stype ~= "item" or fq == target_q then
                  local key = stype .. "/" .. flt.value.name
                  active_signal_set[key] = true
                  local total = (active_signals[key] or 0) + math.floor((flt.min or 0) * mult + 0.5)
                  active_signals[key] = total
                end
              end
            end
          end
        end
      end
    elseif etype == "arithmetic-combinator" then
      local params = cb.parameters
      if params then
        mark_signal_set(active_signal_set, params.first_signal, target_q)
        mark_signal_set(active_signal_set, params.second_signal, target_q)
        mark_signal_set(active_signal_set, params.output_signal, target_q)
      end
    elseif etype == "decider-combinator" then
      local params = cb.parameters
      if params then
        if params.conditions then
          for _, cond in ipairs(params.conditions) do
            mark_signal_set(active_signal_set, cond.first_signal, target_q)
            mark_signal_set(active_signal_set, cond.second_signal, target_q)
          end
        end
        if params.outputs then
          for _, out in ipairs(params.outputs) do
            mark_signal_set(active_signal_set, out.signal, target_q)
          end
        end
        if params.else_outputs then
          for _, out in ipairs(params.else_outputs) do
            mark_signal_set(active_signal_set, out.signal, target_q)
          end
        end
      end
    else
      local on_off = read_on_off_state(entity, mapping)
      circuit_connected = on_off.circuit_connected
      logistic_connected = on_off.logistic_connected
      is_connected = on_off.is_connected
      cond_target = on_off.cond_target
      if cond_target == "logistic" then
        circuit_enabled = on_off.logistic_enabled
        circuit_cond = on_off.logistic_cond
      elseif cond_target == "circuit" then
        circuit_cond = on_off.circuit_cond
        if mapping and mapping.condition_only and not mapping.enable_field then
          circuit_enabled = (circuit_cond ~= nil and circuit_cond.first_signal ~= nil)
        else
          circuit_enabled = on_off.circuit_enabled
        end
      end
    end
  elseif etype == "inserter" or etype == "pump" or etype == "loader" or etype == "loader-1x1" or (mapping and mapping.generic) then
    local on_off = read_on_off_state(entity, mapping)
    circuit_connected = on_off.circuit_connected
    logistic_connected = on_off.logistic_connected
    is_connected = on_off.is_connected
    cond_target = on_off.cond_target
  end

  return {
    active_filters = active_filters,
    active_requests = active_requests,
    active_signals = active_signals,
    active_signal_set = active_signal_set,
    has_filter_slots = fcount > 0,
    fluid_filter = fluid_filter,
    circuit_enabled = circuit_enabled,
    circuit_cond = circuit_cond,
    cond_target = cond_target,
    circuit_connected = circuit_connected,
    logistic_connected = logistic_connected,
    is_connected = is_connected,
  }
end

local function make_chip_button(parent, caption, tooltip, tags, toggled)
  local btn = parent.add({
    type = "button",
    caption = caption,
    tooltip = tooltip,
    tags = tags,
  })
  btn.style.minimal_width = 28
  btn.style.height = 24
  btn.style.left_padding = 4
  btn.style.right_padding = 4
  btn.style.top_padding = 0
  btn.style.bottom_padding = 0
  if toggled then
    btn.toggled = true
  end
  return btn
end

local DEFAULT_MAX_PRESETS = 6
local INT32_MIN = -2147483648
local INT32_MAX = 2147483647

local SI_UNITS = {
  { div = 1000000000, suffix = "G" },
  { div = 1000000, suffix = "M" },
  { div = 1000, suffix = "k" },
}

local function round_int(n)
  local r = (n >= 0) and math.floor(n + 0.5) or math.ceil(n - 0.5)
  if r == 0 then
    return 0
  end
  return r
end

local function clamp_int32(n)
  local r = round_int(n)
  if r < INT32_MIN then
    return INT32_MIN
  elseif r > INT32_MAX then
    return INT32_MAX
  end
  return r
end

local function clamp_float_int32(n)
  if n == 0 then
    return 0
  end
  if n < INT32_MIN then
    return INT32_MIN
  elseif n > INT32_MAX then
    return INT32_MAX
  end
  return n
end

local function normalize_val_spec(raw)
  if type(raw) == "table" and type(raw.value) == "number" then
    local val = raw.stacks and clamp_float_int32(raw.value) or clamp_int32(raw.value)
    return { value = val, stacks = raw.stacks == true }
  elseif type(raw) == "number" then
    return { value = clamp_int32(raw), stacks = false }
  end
  return { value = 0, stacks = false }
end

local function val_specs_equal(a, b)
  local na = normalize_val_spec(a)
  local nb = normalize_val_spec(b)
  return na.stacks == nb.stacks and na.value == nb.value
end

local function parse_value_spec(text, allow_stacks)
  if type(text) ~= "string" then
    return nil
  end
  local s = text:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end
  s = s:gsub("×", "x")

  local sign_str, num_str, suf = s:match("^([+-]?)(%d+%.?%d*)(.*)$")
  if not num_str then
    sign_str, num_str, suf = s:match("^([+-]?)(%.%d+)(.*)$")
  end
  if not num_str then
    return nil
  end

  local num = tonumber(sign_str .. num_str)
  if not num then
    return nil
  end

  local lsuf = string.lower(suf or "")
  local is_stacks = false
  if lsuf:sub(-1) == "x" then
    if not allow_stacks then
      return nil
    end
    is_stacks = true
    lsuf = lsuf:sub(1, -2)
  end

  local mult
  if lsuf == "" then
    mult = 1
  elseif lsuf == "k" then
    mult = 1000
  elseif lsuf == "m" then
    mult = 1000000
  elseif lsuf == "g" then
    mult = 1000000000
  else
    return nil
  end

  local raw = num * mult
  if is_stacks then
    local nearest = round_int(raw)
    local val
    if math.abs(raw - nearest) < 1e-6 then
      val = nearest
    else
      if raw >= 0 then
        val = math.floor(raw * 100 + 0.5) / 100
      else
        val = math.ceil(raw * 100 - 0.5) / 100
      end
    end
    return { value = clamp_float_int32(val), stacks = true }
  end
  return { value = clamp_int32(raw), stacks = false }
end

local function format_trimmed_decimal(val, max_decimals)
  if val == 0 then
    return "0"
  end
  local nearest = round_int(val)
  if math.abs(val - nearest) < 1e-6 then
    return string.format("%.0f", nearest)
  end
  local fmt = "%." .. tostring(max_decimals or 2) .. "f"
  local str = string.format(fmt, val)
  str = str:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
  if str == "-0" then
    return "0"
  end
  return str
end

local function format_si_number(n, lossless)
  local abs_n = math.abs(n)
  for _, u in ipairs(SI_UNITS) do
    if abs_n >= u.div then
      if lossless then
        local scaled100 = (n / u.div) * 100
        if math.abs(scaled100 - round_int(scaled100)) < 1e-6 then
          return format_trimmed_decimal(n / u.div, 2) .. u.suffix
        end
      else
        return format_trimmed_decimal(n / u.div, 1) .. u.suffix
      end
    end
  end
  return format_trimmed_decimal(n, 2)
end

local function format_value_spec(spec, lossless)
  local s = normalize_val_spec(spec)
  local num_str = format_si_number(s.value, lossless)
  if s.stacks then
    return num_str .. "x"
  end
  return num_str
end

local function resolve_value_spec(spec, sig_type, sig_name)
  local s = normalize_val_spec(spec)
  if not s.stacks then
    return clamp_int32(s.value)
  end
  if sig_type == "item" and sig_name then
    local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    return clamp_int32(s.value * stack)
  end
  return clamp_int32(s.value)
end

local function get_player_max_presets(player_index)
  local player = player_index and game.get_player(player_index)
  if player and player.valid then
    local s = player.mod_settings["fewer-clicks-max-presets"]
    local val = s and s.value
    if type(val) == "number" and val >= 1 then
      return math.floor(val)
    end
  end
  return DEFAULT_MAX_PRESETS
end

local function is_auto_save_presets_enabled(player_index)
  local player = player_index and game.get_player(player_index)
  if player and player.valid then
    local s = player.mod_settings["fewer-clicks-auto-save-presets"]
    if s then
      return s.value == true
    end
  end
  return false
end

local function normalize_value_bucket(bucket, keep_zero, max_hist)
  bucket.current = normalize_val_spec(bucket.current)
  local limit = max_hist or DEFAULT_MAX_PRESETS
  local new_hist = {}
  if bucket.history then
    for _, h in ipairs(bucket.history) do
      local nh = normalize_val_spec(h)
      if keep_zero or nh.value ~= 0 then
        local dup = false
        for _, ex in ipairs(new_hist) do
          if val_specs_equal(ex, nh) then
            dup = true
            break
          end
        end
        if not dup then
          new_hist[#new_hist + 1] = nh
          if #new_hist >= limit then
            break
          end
        end
      end
    end
  end
  bucket.history = new_hist
end

local function get_player_comb_values(player_index)
  storage.combinator_values = storage.combinator_values or {}
  local limit = get_player_max_presets(player_index)
  local vals = storage.combinator_values[player_index]
  if not vals then
    vals = {
      item = { current = { value = -40, stacks = false }, history = { { value = -40, stacks = false } } },
      fluid = { current = { value = -50000, stacks = false }, history = { { value = -50000, stacks = false } } },
    }
    storage.combinator_values[player_index] = vals
  else
    normalize_value_bucket(vals.item, false, limit)
    normalize_value_bucket(vals.fluid, false, limit)
  end
  return vals
end

local function record_comb_value(player_index, kind, raw_spec)
  if kind ~= "item" and kind ~= "fluid" then
    return
  end
  local spec = normalize_val_spec(raw_spec)
  if kind == "fluid" then
    spec = { value = clamp_int32(spec.value), stacks = false }
  end
  local limit = get_player_max_presets(player_index)
  local vals = get_player_comb_values(player_index)
  local entry = vals[kind]
  entry.current = spec
  if spec.value ~= 0 then
    local hist = entry.history
    for i = #hist, 1, -1 do
      if val_specs_equal(hist[i], spec) then
        table.remove(hist, i)
      end
    end
    table.insert(hist, 1, spec)
    while #hist > limit do
      table.remove(hist)
    end
  end
end

local function make_signal_richtext(sig_type, sig_name, quality)
  local stype = sig_type or "item"
  local tag = RICH_TAG_BY_SIG_TYPE[stype] or stype
  if QUALITY_CAPABLE_SIG_TYPES[stype] and is_quality_mod_active() and quality and quality ~= "normal" then
    return "[" .. tag .. "=" .. sig_name .. ",quality=" .. quality .. "]"
  end
  return "[" .. tag .. "=" .. sig_name .. "]"
end

local function supports_condition_ui(etype, mapping)
  return etype == "inserter"
    or etype == "pump"
    or etype == "loader"
    or etype == "loader-1x1"
    or (mapping ~= nil and mapping.generic == true)
end

local function get_preset_bucket(etype, cond_target)
  local base = (etype == "loader" or etype == "loader-1x1") and "loader" or etype
  return base .. ":" .. (cond_target or "circuit")
end

local function get_seeded_presets(bucket)
  if bucket == "pump:circuit" then
    return {
      { signal = nil, comparator = ">", value = 0, stacks = false, pin_a = true, pin_b = false, locked = false },
      { signal = nil, comparator = "<", value = 25000, stacks = false, pin_a = false, pin_b = true, locked = false },
    }
  end
  if bucket:sub(-9) == ":logistic" then
    return {
      { signal = nil, comparator = "<", value = 1, stacks = true, pin_a = true, pin_b = false, locked = false },
      { signal = nil, comparator = ">", value = 0, stacks = false, pin_a = false, pin_b = true, locked = false },
    }
  end
  return {
    { signal = nil, comparator = ">", value = 0, stacks = false, pin_a = true, pin_b = false, locked = false },
    { signal = nil, comparator = "<", value = 1, stacks = true, pin_a = false, pin_b = true, locked = false },
  }
end

local function copy_signal_id(sig)
  if type(sig) ~= "table" or type(sig.name) ~= "string" or sig.name == "" then
    return nil
  end
  local stype = sig.type or "item"
  local out = { type = stype, name = sig.name }
  if QUALITY_CAPABLE_SIG_TYPES[stype] and type(sig.quality) == "string" and sig.quality ~= "" then
    out.quality = sig.quality
  end
  return out
end

local function signals_equal(a, b)
  if a == nil and b == nil then
    return true
  end
  if a == nil or b == nil then
    return false
  end
  return (a.type or "item") == (b.type or "item")
    and a.name == b.name
    and (a.quality or nil) == (b.quality or nil)
end

local function normalize_cond_preset(raw)
  if type(raw) ~= "table" then
    return nil
  end
  local comp = canon_comparator(raw.comparator)
  if comp ~= ">" and comp ~= "<" and comp ~= "=" and comp ~= "≥" and comp ~= "≤" and comp ~= "≠" then
    return nil
  end
  local sig = copy_signal_id(raw.signal)
  if raw.signal ~= nil and not sig then
    return nil
  end
  local stacks = raw.stacks == true
  local num = type(raw.value) == "number" and raw.value or 0
  local val = stacks and clamp_float_int32(num) or clamp_int32(num)
  if sig and sig.type == "fluid" and stacks then
    stacks = false
    val = clamp_int32(num)
  end
  return {
    signal = sig,
    comparator = comp,
    value = val,
    stacks = stacks,
    pin_a = (raw.pin_a == true) or (raw.pin_lmb == true),
    pin_b = (raw.pin_b == true) or (raw.pin_rmb == true),
    locked = raw.locked == true,
  }
end

local function cond_presets_equal(a, b)
  local na = normalize_cond_preset(a)
  local nb = normalize_cond_preset(b)
  if not na or not nb then
    return false
  end
  return na.comparator == nb.comparator
    and na.stacks == nb.stacks
    and na.value == nb.value
    and signals_equal(na.signal, nb.signal)
end

local function copy_preset_list(list)
  local out = {}
  if not list then
    return out
  end
  for _, p in ipairs(list) do
    out[#out + 1] = {
      signal = copy_signal_id(p.signal),
      comparator = p.comparator,
      value = p.value,
      stacks = p.stacks == true,
      pin_a = p.pin_a == true,
      pin_b = p.pin_b == true,
      locked = p.locked == true,
    }
  end
  return out
end

local function trim_presets_lru(list, limit)
  while #list > limit do
    local evict_idx = nil
    for i = #list, 1, -1 do
      if not (list[i].pin_a or list[i].pin_b or list[i].locked) then
        evict_idx = i
        break
      end
    end
    if not evict_idx then
      break
    end
    table.remove(list, evict_idx)
  end
end

local function ensure_bucket_invariants(list, bucket)
  if #list == 0 then
    local seeded = copy_preset_list(get_seeded_presets(bucket))
    for _, s in ipairs(seeded) do
      list[#list + 1] = s
    end
  end
  local found_a = false
  local found_b = false
  for _, p in ipairs(list) do
    if p.pin_a then
      if not found_a then
        found_a = true
      else
        p.pin_a = false
      end
    end
    if p.pin_b then
      if not found_b then
        found_b = true
      else
        p.pin_b = false
      end
    end
  end
  if not found_a then
    list[1].pin_a = true
  end
  if not found_b then
    local pick = nil
    for _, p in ipairs(list) do
      if not p.pin_a then
        pick = p
        break
      end
    end
    (pick or list[1]).pin_b = true
  end
end

local function get_player_cond_presets(player_index, bucket)
  storage.condition_presets = storage.condition_presets or {}
  local player_tbl = storage.condition_presets[player_index]
  if not player_tbl then
    player_tbl = {}
    storage.condition_presets[player_index] = player_tbl
  end
  -- Migrate legacy un-suffixed bucket (e.g. "inserter" -> "inserter:circuit").
  local base_name, net_name = bucket:match("^([^:]+):(.+)$")
  if player_tbl[bucket] == nil and net_name == "circuit" and player_tbl[base_name] ~= nil then
    player_tbl[bucket] = player_tbl[base_name]
    player_tbl[base_name] = nil
  end

  local raw_list = player_tbl[bucket]
  local cleaned = {}
  if raw_list then
    for _, item in ipairs(raw_list) do
      local np = normalize_cond_preset(item)
      if np then
        local dup = nil
        for _, ex in ipairs(cleaned) do
          if cond_presets_equal(ex, np) then
            dup = ex
            break
          end
        end
        if dup then
          dup.pin_a = dup.pin_a or np.pin_a
          dup.pin_b = dup.pin_b or np.pin_b
          dup.locked = dup.locked or np.locked
        else
          cleaned[#cleaned + 1] = np
        end
      end
    end
  end
  ensure_bucket_invariants(cleaned, bucket)
  trim_presets_lru(cleaned, get_player_max_presets(player_index))
  player_tbl[bucket] = cleaned
  return cleaned
end

local function record_cond_preset(player_index, bucket, raw_preset)
  if not bucket then
    return
  end
  local np = normalize_cond_preset(raw_preset)
  if not np then
    return
  end
  if np.signal and not is_valid_signal(np.signal) then
    return
  end
  local list = get_player_cond_presets(player_index, bucket)
  local inherited_a = np.pin_a
  local inherited_b = np.pin_b
  local inherited_lock = np.locked
  for i = #list, 1, -1 do
    if cond_presets_equal(list[i], np) then
      inherited_a = inherited_a or list[i].pin_a
      inherited_b = inherited_b or list[i].pin_b
      inherited_lock = inherited_lock or list[i].locked
      table.remove(list, i)
    end
  end
  np.pin_a = inherited_a == true
  np.pin_b = inherited_b == true
  np.locked = inherited_lock == true
  table.insert(list, 1, np)
  ensure_bucket_invariants(list, bucket)
  trim_presets_lru(list, get_player_max_presets(player_index))
end

local function remove_cond_preset(player_index, bucket, index)
  if not (bucket and index) then
    return false
  end
  local list = get_player_cond_presets(player_index, bucket)
  local target = list[index]
  if not target or target.pin_a or target.pin_b or target.locked then
    return false
  end
  table.remove(list, index)
  return true
end

local function bind_preset_slot(player_index, bucket, index, slot)
  if not (bucket and index) then
    return
  end
  local list = get_player_cond_presets(player_index, bucket)
  local target = list[index]
  if not target then
    return
  end
  local field = (slot == "a") and "pin_a" or "pin_b"
  for _, p in ipairs(list) do
    p[field] = false
  end
  target[field] = true
end

local function toggle_preset_lock(player_index, bucket, index)
  if not (bucket and index) then
    return
  end
  local list = get_player_cond_presets(player_index, bucket)
  local target = list[index]
  if target then
    target.locked = not target.locked
  end
end

local function get_bound_preset(player_index, bucket, slot)
  local list = get_player_cond_presets(player_index, bucket)
  local field = (slot == "a") and "pin_a" or "pin_b"
  for _, p in ipairs(list) do
    if p[field] and (not p.signal or is_valid_signal(p.signal)) then
      return p
    end
  end
  return list[1]
end

local function try_bare_signal(name, quality)
  if not name or name == "" then
    return nil
  end
  local lower = string.lower(name)
  local sc = SIGNAL_SHORTCUTS[lower]
  if sc then
    return { type = sc.type, name = sc.name }
  end
  local search_order = {
    "virtual",
    "item",
    "fluid",
    "entity",
    "recipe",
    "space-location",
    "asteroid-chunk",
    "quality",
  }
  for _, stype in ipairs(search_order) do
    if get_signal_proto(stype, name) then
      local sig = { type = stype, name = name }
      if QUALITY_CAPABLE_SIG_TYPES[stype] and quality and prototypes.quality and prototypes.quality[quality] then
        sig.quality = quality
      end
      return sig
    end
  end
  local pref = "signal-" .. name
  if get_signal_proto("virtual", pref) then
    return { type = "virtual", name = pref }
  end
  return nil
end

local function parse_bracket_signal(inner)
  local s = inner:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end
  local img_spec = s:match("^img%s*=%s*(.+)$")
  if img_spec then
    local raw_t, raw_n = img_spec:match("^([^/%.]+)[/%.](.+)$")
    if raw_t and raw_n then
      local stype = RICH_TAG_TO_SIG_TYPE[string.lower(raw_t)]
      if stype and get_signal_proto(stype, raw_n) then
        return { type = stype, name = raw_n }
      end
    end
    return nil
  end

  local base_part = s
  local quality = nil
  local comma_pos = s:find(",", 1, true)
  if comma_pos then
    base_part = s:sub(1, comma_pos - 1):match("^%s*(.-)%s*$")
    local rest = s:sub(comma_pos + 1)
    quality = rest:match("quality%s*=%s*([^,%s]+)")
    if quality and (not prototypes.quality or not prototypes.quality[quality]) then
      return nil
    end
  end

  local eq_pos = base_part:find("=", 1, true)
  if eq_pos then
    local raw_t = base_part:sub(1, eq_pos - 1):match("^%s*(.-)%s*$")
    local raw_n = base_part:sub(eq_pos + 1):match("^%s*(.-)%s*$")
    local stype = RICH_TAG_TO_SIG_TYPE[string.lower(raw_t)]
    if not stype or not get_signal_proto(stype, raw_n) then
      return nil
    end
    local sig = { type = stype, name = raw_n }
    if QUALITY_CAPABLE_SIG_TYPES[stype] and quality then
      sig.quality = quality
    end
    return sig
  end

  return try_bare_signal(base_part, quality)
end

local function find_comparator_at(s, start_pos, anchor_start)
  local best_pos, best_end, best_canon = nil, nil, nil
  for _, entry in ipairs(COMP_PATTERNS) do
    local p1, p2 = string.find(s, entry[1], start_pos, true)
    if p1 then
      if anchor_start then
        if p1 == start_pos and (not best_end or p2 > best_end) then
          best_pos, best_end, best_canon = p1, p2, entry[2]
        end
      else
        if not best_pos or p1 < best_pos or (p1 == best_pos and p2 > best_end) then
          best_pos, best_end, best_canon = p1, p2, entry[2]
        end
      end
    end
  end
  return best_pos, best_end, best_canon
end

local function parse_condition_preset(text, default_allow_stacks)
  if type(text) ~= "string" then
    return nil
  end
  local s = text:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end

  local sig = nil
  local comp_start, comp_end, comp

  if s:sub(1, 1) == "[" then
    local close_idx = s:find("]", 2, true)
    if not close_idx then
      return nil
    end
    sig = parse_bracket_signal(s:sub(2, close_idx - 1))
    if not sig then
      return nil
    end
    local after = close_idx + 1
    while after <= #s and s:sub(after, after):match("%s") do
      after = after + 1
    end
    comp_start, comp_end, comp = find_comparator_at(s, after, true)
  else
    comp_start, comp_end, comp = find_comparator_at(s, 1, false)
    if comp_start and comp_start > 1 then
      local sig_prefix = s:sub(1, comp_start - 1):match("^%s*(.-)%s*$")
      if sig_prefix ~= "" then
        sig = try_bare_signal(sig_prefix, nil)
        if not sig then
          return nil
        end
      end
    end
  end

  if not comp then
    return nil
  end

  local val_str = s:sub(comp_end + 1):match("^%s*(.-)%s*$")
  local allow_stacks = default_allow_stacks ~= false
  if sig then
    allow_stacks = (sig.type ~= "fluid")
  end

  local val_spec = parse_value_spec(val_str, allow_stacks)
  if not val_spec then
    return nil
  end

  return {
    signal = sig,
    comparator = comp,
    value = val_spec.value,
    stacks = val_spec.stacks,
  }
end

local function find_entity_first_item_filter(entity, etype)
  if etype == "logistic-container" then
    return nil, nil
  end
  local fcount = entity.filter_slot_count or 0
  for i = 1, fcount do
    local ok, raw = pcall(function() return entity.get_filter(i) end)
    if not ok then
      break
    end
    local fname = context_search.extract_filter_name(raw)
    if fname then
      return fname, extract_filter_quality(raw)
    end
  end
  return nil, nil
end

local function resolve_preset_target(preset, entity, etype, state, selected_q)
  local active_cond = state and state.circuit_cond or nil
  local active_sig = active_cond and active_cond.first_signal or nil

  local target_sig = nil
  if preset.signal then
    target_sig = {
      type = preset.signal.type,
      name = preset.signal.name,
      quality = preset.signal.quality,
    }
    if QUALITY_CAPABLE_SIG_TYPES[target_sig.type] and not target_sig.quality and is_quality_mod_active() then
      target_sig.quality = selected_q
    end
  elseif active_sig and active_sig.name then
    target_sig = {
      type = active_sig.type or "item",
      name = active_sig.name,
      quality = active_sig.quality,
    }
  elseif etype == "pump" and state and state.fluid_filter then
    target_sig = { type = "fluid", name = state.fluid_filter }
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1" then
    local fname, fq = find_entity_first_item_filter(entity, etype)
    if fname then
      target_sig = { type = "item", name = fname, quality = fq or selected_q }
    end
  end

  local resolved_val = clamp_int32(preset.value)
  local stack_size = nil
  if preset.stacks then
    local stack_item = nil
    if target_sig and target_sig.type == "item" then
      stack_item = target_sig.name
    elseif active_sig and (active_sig.type or "item") == "item" and active_sig.name then
      stack_item = active_sig.name
    else
      stack_item = find_entity_first_item_filter(entity, etype)
    end
    stack_size = (stack_item and prototypes.item[stack_item] and prototypes.item[stack_item].stack_size) or 50
    resolved_val = clamp_int32(preset.value * stack_size)
  end

  return target_sig, resolved_val, stack_size
end

local function format_cond_preset_caption(preset)
  local val_str = format_value_spec({ value = preset.value, stacks = preset.stacks }, false)
  local core
  if preset.signal then
    core = make_signal_richtext(preset.signal.type, preset.signal.name, preset.signal.quality) .. preset.comparator .. val_str
  else
    core = preset.comparator .. val_str
  end
  local badges = ""
  if preset.pin_a then
    badges = badges .. "[img=fewer-clicks-lmb]"
  end
  if preset.pin_b then
    badges = badges .. "[img=fewer-clicks-rmb]"
  end
  if preset.locked then
    badges = badges .. "[img=utility/track_button_white]"
  end
  if badges ~= "" then
    return core .. " " .. badges
  end
  return core
end

local function estimate_chip_width(preset)
  local val_str = format_value_spec({ value = preset.value, stacks = preset.stacks }, false)
  local chars = #preset.comparator + #val_str
  if preset.comparator ~= ">" and preset.comparator ~= "<" and preset.comparator ~= "=" then
    chars = chars - 2
  end
  local w = 12 + chars * 7.5
  if preset.signal then
    w = w + 20
  end
  local badge_w = 0
  if preset.pin_a then
    badge_w = badge_w + 13
  end
  if preset.pin_b then
    badge_w = badge_w + 13
  end
  if preset.locked then
    badge_w = badge_w + 16
  end
  if badge_w > 0 then
    w = w + badge_w + 4
  end
  return w
end

local function build_cond_preset_tooltip(preset, target_sig, resolved_val)
  local val_text = format_value_spec({ value = preset.value, stacks = preset.stacks }, true)
  local sig_for_icon = preset.signal or target_sig
  local base
  if sig_for_icon and sig_for_icon.name then
    local icon = make_signal_richtext(sig_for_icon.type, sig_for_icon.name, sig_for_icon.quality)
    if preset.stacks then
      base = {
        "fewer-clicks.tooltip-cond-preset-apply-stacks",
        icon,
        preset.comparator,
        val_text,
        format_si_number(resolved_val, true),
      }
    else
      base = {
        "fewer-clicks.tooltip-cond-preset-apply",
        icon,
        preset.comparator,
        format_si_number(resolved_val, true),
      }
    end
  else
    base = {
      "fewer-clicks.tooltip-cond-preset-apply-nosig",
      preset.comparator,
      val_text,
    }
  end

  local parts = { "", base }
  if preset.pin_a then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-cond-preset-bound-a" }
  end
  if preset.pin_b then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-cond-preset-bound-b" }
  end
  if preset.locked then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-cond-preset-locked" }
  end
  parts[#parts + 1] = "\n"
  parts[#parts + 1] = { "fewer-clicks.tooltip-cond-preset-footer" }
  return parts
end

local function preset_matches_state(preset, state, entity, etype, selected_q)
  if not (state and state.circuit_enabled and state.circuit_cond) then
    return false
  end
  local cond = state.circuit_cond
  if canon_comparator(cond.comparator) ~= preset.comparator then
    return false
  end
  local c_sig = cond.first_signal
  if not (c_sig and c_sig.name) then
    return false
  end
  if preset.signal then
    if (c_sig.type or "item") ~= preset.signal.type or c_sig.name ~= preset.signal.name then
      return false
    end
    if preset.signal.quality and (c_sig.quality or "normal") ~= preset.signal.quality then
      return false
    end
  end
  local _, resolved_val = resolve_preset_target(preset, entity, etype, state, selected_q)
  return (cond.constant or 0) == resolved_val
end

local function join_lines_chunked(lines)
  if #lines == 0 then
    return ""
  end
  if #lines == 1 then
    return lines[1]
  end
  local chunks = {}
  local i = 1
  while i <= #lines do
    local chunk = { "" }
    local stop = math.min(#lines, i + 5)
    for j = i, stop do
      if j > i then
        chunk[#chunk + 1] = "\n"
      end
      chunk[#chunk + 1] = lines[j]
    end
    chunks[#chunks + 1] = chunk
    i = stop + 1
  end
  while #chunks > 1 do
    local next_chunks = {}
    local k = 1
    while k <= #chunks do
      local merged = { "" }
      local stop = math.min(#chunks, k + 5)
      for m = k, stop do
        if m > k then
          merged[#merged + 1] = "\n"
        end
        merged[#merged + 1] = chunks[m]
      end
      next_chunks[#next_chunks + 1] = merged
      k = stop + 1
    end
    chunks = next_chunks
  end
  return chunks[1]
end

local function find_unnamed_manual_section(container)
  if not (container and container.valid and container.sections) then
    return nil
  end
  for _, sec in ipairs(container.sections) do
    if sec.valid and sec.is_manual and sec.active and (sec.group == nil or sec.group == "") then
      return sec
    end
  end
  return nil
end

local function find_signal_slot(sec, sig_type, sig_name, quality)
  local target_q = (sig_type == "fluid") and "normal" or (quality or "normal")
  local filters = sec.filters or {}
  local match_idx = nil
  local match_flt = nil
  local first_empty = nil
  for i, flt in ipairs(filters) do
    if flt.value then
      if not match_idx
        and (flt.value.type or "item") == sig_type
        and flt.value.name == sig_name
        and (flt.value.quality or "normal") == target_q
      then
        match_idx = i
        match_flt = flt
      end
    elseif not first_empty then
      first_empty = i
    end
  end
  return match_idx, match_flt, (first_empty or (#filters + 1))
end

local function format_recipe_preview(recipe, etype, selected_q)
  if not recipe then
    return nil
  end
  local parts = {}
  local count = 0
  local total = 0
  local is_chest = (etype == "logistic-container")
  local limit = is_chest and 8 or 10

  for _, ing in ipairs(recipe.ingredients) do
    local valid_type
    if is_chest then
      valid_type = (ing.type == "item")
    else
      valid_type = (ing.type == "item" or ing.type == "fluid")
    end
    if valid_type and prototypes[ing.type] and prototypes[ing.type][ing.name] then
      total = total + 1
      if count < limit then
        count = count + 1
        local icon = make_signal_richtext(ing.type, ing.name, selected_q)
        if is_chest then
          local ing_stack = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
          local add_qty = math.min(math.max(1, math.ceil(ing.amount or 1)), ing_stack)
          parts[#parts + 1] = icon .. "×" .. format_si_number(add_qty, false)
        else
          parts[#parts + 1] = icon
        end
      end
    end
  end

  if total == 0 then
    return nil
  end
  local text = table.concat(parts, " ")
  if total > limit then
    text = text .. " +" .. tostring(total - limit)
  end
  return text
end

local function format_reasons(reasons)
  if not (reasons and #reasons > 0) then
    return nil
  end
  ---@type LocalisedString[]
  local joined = { "" }
  local limit = math.min(3, #reasons)
  for i = 1, limit do
    if i > 1 then
      joined[#joined + 1] = ", "
    end
    local r = reasons[i]
    local label = { "fewer-clicks.reason-" .. r.kind }
    if r.count and r.count > 1 then
      joined[#joined + 1] = { "fewer-clicks.reason-with-count", label, tostring(r.count) }
    else
      joined[#joined + 1] = label
    end
  end
  return { "fewer-clicks.tooltip-reason-line", joined }
end

local function build_block_ingredients_tooltip(player, entity, list, include_intermediates, selected_q)
  local lines = {}
  if include_intermediates then
    lines[#lines + 1] = { "fewer-clicks.tooltip-all-ingredients-header", tostring(#list) }
  else
    lines[#lines + 1] = { "fewer-clicks.tooltip-block-inputs-header", tostring(#list) }
  end

  local ok_cb, cb = pcall(function() return entity.get_control_behavior() end)
  local sec = ok_cb and find_unnamed_manual_section(cb) or nil
  local vals = get_player_comb_values(player.index)

  local limit = math.min(16, #list)
  for i = 1, limit do
    local entry = list[i]
    local icon = make_signal_richtext(entry.type, entry.name, selected_q)
    local proto = prototypes[entry.type] and prototypes[entry.type][entry.name]
    local label = (proto and proto.localised_name) or entry.name

    local cfg_spec = (vals[entry.type] and vals[entry.type].current) or { value = 0, stacks = false }
    local shift_val = resolve_value_spec(cfg_spec, entry.type, entry.name)
    local shift_str
    if cfg_spec.stacks and entry.type == "item" then
      shift_str = format_value_spec(cfg_spec, true) .. " (" .. format_si_number(shift_val, false) .. ")"
    else
      shift_str = format_si_number(shift_val, true)
    end

    local match_idx, match_flt = nil, nil
    if sec then
      match_idx, match_flt = find_signal_slot(sec, entry.type, entry.name, selected_q)
    end

    if not match_idx then
      lines[#lines + 1] = { "fewer-clicks.tooltip-block-item-add", icon, label, shift_str }
    elseif (match_flt and (match_flt.min or 0) == 0) then
      lines[#lines + 1] = { "fewer-clicks.tooltip-block-item-zero", icon, label, shift_str }
    else
      lines[#lines + 1] = {
        "fewer-clicks.tooltip-block-item-exists",
        icon,
        label,
        format_si_number(match_flt and match_flt.min or 0, true),
      }
    end
  end

  if #list > limit then
    lines[#lines + 1] = { "fewer-clicks.tooltip-block-more", tostring(#list - limit) }
  end
  lines[#lines + 1] = { "fewer-clicks.tooltip-block-footer" }

  return join_lines_chunked(lines)
end

local function compute_candidate_preset_params(preset, sig_type, sig_name, selected_q)
  local target_sig
  if preset.signal then
    target_sig = {
      type = preset.signal.type,
      name = preset.signal.name,
      quality = preset.signal.quality,
    }
    if QUALITY_CAPABLE_SIG_TYPES[target_sig.type] and not target_sig.quality and is_quality_mod_active() then
      target_sig.quality = selected_q
    end
  else
    target_sig = { type = sig_type, name = sig_name }
    if QUALITY_CAPABLE_SIG_TYPES[sig_type] and is_quality_mod_active() and selected_q then
      target_sig.quality = selected_q
    end
  end

  local resolved_val = clamp_int32(preset.value)
  if preset.stacks then
    local stack_item = nil
    if sig_type == "item" and sig_name then
      stack_item = sig_name
    elseif target_sig.type == "item" and target_sig.name then
      stack_item = target_sig.name
    end
    local stack_size = (stack_item and prototypes.item[stack_item] and prototypes.item[stack_item].stack_size) or 50
    resolved_val = clamp_int32(preset.value * stack_size)
  end
  return target_sig, resolved_val
end

local function format_preset_action_text(preset, sig_type, sig_name, selected_q)
  local target_sig, resolved_val = compute_candidate_preset_params(preset, sig_type, sig_name, selected_q)
  local val_str
  if preset.stacks then
    local raw_str = format_value_spec({ value = preset.value, stacks = true }, true)
    val_str = raw_str .. " (" .. format_si_number(resolved_val, true) .. ")"
  else
    val_str = format_si_number(resolved_val, true)
  end
  if preset.signal then
    local icon = make_signal_richtext(target_sig.type, target_sig.name, target_sig.quality)
    return icon .. " " .. preset.comparator .. " " .. val_str
  end
  return preset.comparator .. " " .. val_str
end

local function build_tooltip(player, etype, mapping, state, sig_type, sig_name, can_filter, reasons, selected_q, recipe_preview)
  local proto = get_signal_proto(sig_type, sig_name)
  local label = proto and proto.localised_name or sig_name
  local icon = make_signal_richtext(sig_type, sig_name, selected_q)
  local cond_target = state and state.cond_target or nil
  local is_connected = state and state.is_connected == true
  local net_label = (cond_target == "logistic")
    and { "fewer-clicks.network-logistic" }
    or { "fewer-clicks.network-circuit" }
  local bucket = get_preset_bucket(etype, cond_target)
  local base = label

  if (mapping and mapping.generic) or ((etype == "inserter" or etype == "loader" or etype == "loader-1x1") and not can_filter) then
    local p_a = get_bound_preset(player.index, bucket, "a")
    local p_b = get_bound_preset(player.index, bucket, "b")
    base = {
      "fewer-clicks.tooltip-cond-only",
      icon,
      label,
      net_label,
      format_preset_action_text(p_a, sig_type, sig_name, selected_q),
      format_preset_action_text(p_b, sig_type, sig_name, selected_q),
    }
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1" then
    if is_connected then
      local p_a = get_bound_preset(player.index, bucket, "a")
      local p_b = get_bound_preset(player.index, bucket, "b")
      local tip_key = (etype == "inserter") and "fewer-clicks.tooltip-inserter-filter" or "fewer-clicks.tooltip-loader"
      base = {
        tip_key,
        icon,
        label,
        net_label,
        format_preset_action_text(p_a, "item", sig_name, selected_q),
        format_preset_action_text(p_b, "item", sig_name, selected_q),
      }
    else
      local tip_key = (etype == "inserter") and "fewer-clicks.tooltip-inserter-filter-only" or "fewer-clicks.tooltip-loader-filter-only"
      base = { tip_key, icon, label }
    end
  elseif etype == "pump" then
    if not is_connected or cond_target == "logistic" then
      base = { "fewer-clicks.tooltip-pump-filter-only", icon, label }
    else
      local p_a = get_bound_preset(player.index, "pump:circuit", "a")
      local p_b = get_bound_preset(player.index, "pump:circuit", "b")
      base = {
        "fewer-clicks.tooltip-pump",
        icon,
        label,
        format_preset_action_text(p_a, "fluid", sig_name, selected_q),
        format_preset_action_text(p_b, "fluid", sig_name, selected_q),
      }
    end
  elseif etype == "splitter" or etype == "lane-splitter" then
    base = { "fewer-clicks.tooltip-splitter", icon, label }
  elseif etype == "logistic-container" then
    local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    base = { "fewer-clicks.tooltip-logistic-chest", icon, label, tostring(stack) }
  elseif etype == "constant-combinator" then
    local vals = get_player_comb_values(player.index)
    local cfg = vals[sig_type] and vals[sig_type].current or { value = 0, stacks = false }
    local cfg_text
    if cfg.stacks and sig_type == "item" then
      local resolved = resolve_value_spec(cfg, sig_type, sig_name)
      cfg_text = format_value_spec(cfg, true) .. " (" .. format_si_number(resolved, false) .. ")"
    else
      cfg_text = format_value_spec(cfg, false)
    end
    base = { "fewer-clicks.tooltip-constant-combinator", icon, label, cfg_text }
  elseif etype == "arithmetic-combinator" then
    base = { "fewer-clicks.tooltip-arithmetic-combinator", icon, label }
  elseif etype == "decider-combinator" then
    base = { "fewer-clicks.tooltip-decider-combinator", icon, label }
  end

  local parts = { "", base }
  if recipe_preview then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-recipe-preview", recipe_preview }
  end
  local reason_line = format_reasons(reasons)
  if reason_line then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = reason_line
  end
  if #parts == 2 then
    return base
  end
  return parts
end

--- Render or refresh the relative helper GUI for the given player and entity.
---@param player LuaPlayer
---@param entity LuaEntity?
function M.render(player, entity)
  destroy_panel(player)
  if not (player and player.valid and entity and entity.valid) then
    if player and player.valid then
      clear_open_station_combinator(player.index)
    end
    return
  end

  local mapping, etype = get_gui_mapping(entity)
  if not mapping then
    clear_open_station_combinator(player.index)
    return
  end

  local settings = player.mod_settings
  local radius = settings["fewer-clicks-search-radius"].value --[[@as number]]
  local max_count = settings["fewer-clicks-max-suggestions"].value --[[@as integer]]

  local recent_tbl = storage.recent and storage.recent[player.index]
  local recent_list
  if mapping.mode == "both" then
    recent_list = recent_tbl
  else
    recent_list = recent_tbl and recent_tbl[mapping.mode] or nil
  end

  local candidates = context_search.find_candidates(entity, mapping.mode, radius, max_count, recent_list)
  local selected_q = get_player_quality(player)
  local unlocked_qualities = (mapping.mode ~= "fluid") and get_unlocked_qualities(player) or {}
  local state = get_active_state(entity, etype, mapping, selected_q)
  local active_sig = state.circuit_enabled and state.circuit_cond and state.circuit_cond.first_signal or nil
  local active_sig_name = active_sig and active_sig.name or nil

  local net_ing, all_ing = nil, nil
  local station_summary = nil
  local reservoir_prob = nil
  if etype == "constant-combinator" then
    net_ing, all_ing = context_search.find_nearby_block_ingredients(entity, radius)
    local panel_sig
    station_summary, reservoir_prob, panel_sig = compute_station_panel_state(player, entity)
    if station_summary or reservoir_prob then
      storage.open_station_combinators = storage.open_station_combinators or {}
      storage.open_station_combinators[player.index] = {
        entity = entity,
        sig = panel_sig,
      }
      M.sync_tick_handler()
    else
      clear_open_station_combinator(player.index)
    end
  else
    clear_open_station_combinator(player.index)
  end

  local can_cond_ui = supports_condition_ui(etype, mapping)
  local show_condition_bar = can_cond_ui and state.is_connected == true

  if #candidates == 0
    and not active_sig_name
    and not show_condition_bar
    and not next(state.active_filters)
    and not next(state.active_signal_set)
    and not (all_ing and #all_ing > 0)
    and not station_summary
    and not reservoir_prob
  then
    return
  end

  local frame = player.gui.relative.add({
    type = "frame",
    name = PANEL_NAME,
    direction = "vertical",
    caption = { "fewer-clicks.gui-title" },
    anchor = {
      gui = mapping.gui,
      position = defines.relative_gui_position.right,
      ghost_mode = "both",
    },
  })

  if #unlocked_qualities > 1 then
    local q_flow = frame.add({ type = "flow", direction = "horizontal" })
    q_flow.style.bottom_margin = 4
    q_flow.style.horizontal_spacing = 2
    for _, q in ipairs(unlocked_qualities) do
      local sp = "quality/" .. q.name
      if helpers.is_valid_sprite_path(sp) then
        local qbtn = q_flow.add({
          type = "sprite-button",
          sprite = sp,
          style = "slot_button",
          tooltip = q.localised_name,
          tags = { mod = "fewer-clicks", action = "set_quality", quality = q.name },
        })
        qbtn.style.size = 26
        if q.name == selected_q then
          qbtn.toggled = true
        end
      else
        make_chip_button(
          q_flow,
          q.localised_name,
          q.localised_name,
          { mod = "fewer-clicks", action = "set_quality", quality = q.name },
          q.name == selected_q
        )
      end
    end
  end

  if #candidates > 0 then
    local deep = frame.add({
      type = "frame",
      style = "slot_button_deep_frame",
      direction = "vertical",
    })
    local cols = math.min(4, math.max(1, #candidates))
    local tbl = deep.add({
      type = "table",
      column_count = cols,
      style = "slot_table",
    })

    local nearby_recipes = nil
    local need_recipe_preview = (etype == "logistic-container" or etype == "constant-combinator")
    if need_recipe_preview then
      nearby_recipes = context_search.collect_nearby_recipes(entity, radius)
    end

    for _, cand in ipairs(candidates) do
      local sig_key = cand.type .. "/" .. cand.name
      local btn_style = "slot_button"
      local is_toggled = false
      local btn_number = nil

      if etype == "constant-combinator" then
        if state.active_signal_set[sig_key] then
          local val = state.active_signals[sig_key] or 0
          is_toggled = true
          btn_number = val
          btn_style = (val < 0) and "red_slot_button" or "slot_button"
        end
      elseif etype == "arithmetic-combinator" or etype == "decider-combinator" then
        is_toggled = state.active_signal_set[sig_key] == true
      elseif mapping.generic then
        local is_circuit = active_sig ~= nil and (active_sig_name == cand.name) and ((active_sig.type or "item") == cand.type)
        if is_circuit then
          btn_style = "yellow_slot_button"
          is_toggled = true
        end
      else
        local is_filter = state.active_filters[cand.name] == true
        local is_circuit = active_sig ~= nil and (active_sig_name == cand.name) and ((active_sig.type or "item") == cand.type)
        btn_style = (is_circuit and not is_filter) and "yellow_slot_button" or "slot_button"
        is_toggled = is_filter
        local req_qty = state.active_requests and state.active_requests[cand.name] or nil
        if req_qty and req_qty > 0 then
          btn_number = req_qty
        end
      end

      local recipe_preview = nil
      local recipe_pending = nil
      if need_recipe_preview then
        local rec = context_search.find_recipe_fast(
          nearby_recipes,
          player.force,
          cand.type,
          cand.name,
          etype == "logistic-container"
        )
        if rec then
          recipe_preview = format_recipe_preview(rec, etype, selected_q)
        else
          recipe_pending = true
        end
      end

      local btn_tags = {
        mod = "fewer-clicks",
        action = "pick",
        sig_type = cand.type,
        sig_name = cand.name,
      }
      if recipe_pending then
        btn_tags.recipe_pending = true
      end
      local btn = tbl.add({
        type = "sprite-button",
        sprite = sig_key,
        style = btn_style,
        number = btn_number,
        raise_hover_events = true,
        tooltip = build_tooltip(player, etype, mapping, state, cand.type, cand.name, state.has_filter_slots, cand.reasons, selected_q, recipe_preview),
        tags = btn_tags,
      })
      if is_toggled then
        btn.toggled = true
      end
    end
  end

  if etype == "constant-combinator" then
    local vals = get_player_comb_values(player.index)
    local value_rows = {
      { kind = "item", label_key = "fewer-clicks.label-item-value" },
      { kind = "fluid", label_key = "fewer-clicks.label-fluid-value" },
    }
    for _, row_spec in ipairs(value_rows) do
      local entry = vals[row_spec.kind]
      local row = frame.add({ type = "flow", direction = "horizontal" })
      row.style.top_margin = 4
      row.style.vertical_align = "center"
      row.style.horizontal_spacing = 4

      local lbl = row.add({ type = "label", caption = { row_spec.label_key } })
      lbl.style.minimal_width = 36

      local tf = row.add({
        type = "textfield",
        text = format_value_spec(entry.current, true),
        lose_focus_on_confirm = true,
        tooltip = { "fewer-clicks.tooltip-comb-val-input-" .. row_spec.kind },
        tags = { mod = "fewer-clicks", action = "comb_val_input", kind = row_spec.kind },
      })
      tf.style.width = 74

      if entry.history and #entry.history > 0 then
        local hist_flow = frame.add({ type = "flow", direction = "horizontal" })
        hist_flow.style.top_margin = 2
        hist_flow.style.horizontal_spacing = 2
        for _, hspec in ipairs(entry.history) do
          local chip_tip
          if hspec.stacks then
            chip_tip = { "fewer-clicks.tooltip-comb-val-preset-stacks", format_value_spec(hspec, true) }
          else
            chip_tip = { "fewer-clicks.tooltip-comb-val-preset", format_si_number(hspec.value, true) }
          end
          make_chip_button(
            hist_flow,
            format_value_spec(hspec, false),
            chip_tip,
            { mod = "fewer-clicks", action = "comb_val_preset", kind = row_spec.kind, val = hspec.value, stacks = hspec.stacks },
            val_specs_equal(entry.current, hspec)
          )
        end
      end
    end

    if all_ing and #all_ing > 0 then
      local ing_flow = frame.add({ type = "flow", direction = "horizontal" })
      ing_flow.style.top_margin = 4
      ing_flow.style.horizontal_spacing = 4
      if net_ing and #net_ing > 0 then
        make_chip_button(
          ing_flow,
          { "fewer-clicks.btn-block-inputs", tostring(#net_ing) },
          build_block_ingredients_tooltip(player, entity, net_ing, false, selected_q),
          { mod = "fewer-clicks", action = "add_block_ingredients", include_intermediates = false },
          false
        )
      end
      if #all_ing > (net_ing and #net_ing or 0) then
        make_chip_button(
          ing_flow,
          { "fewer-clicks.btn-all-ingredients", tostring(#all_ing) },
          build_block_ingredients_tooltip(player, entity, all_ing, true, selected_q),
          { mod = "fewer-clicks", action = "add_block_ingredients", include_intermediates = true },
          false
        )
      end
    end

    if station_summary or reservoir_prob then
      local s_flow = frame.add({
        type = "flow",
        name = STATION_STACKS_FLOW_NAME,
        direction = "vertical",
      })
      s_flow.style.top_margin = 4
      local sep = s_flow.add({ type = "line", direction = "horizontal" })
      sep.style.bottom_margin = 2
      if station_summary then
        local lbl = s_flow.add({
          type = "label",
          name = STATION_STACKS_LABEL_NAME,
          style = "bold_label",
          caption = station_stacks.format_caption(station_summary),
          tooltip = station_stacks.format_tooltip(station_summary),
        })
        lbl.style.font_color = { 255, 230, 192 }
      end
      if reservoir_prob then
        local wlbl = s_flow.add({
          type = "label",
          name = STATION_WARNING_LABEL_NAME,
          style = "bold_label",
          caption = station_check.format_panel_warning(reservoir_prob),
          tooltip = station_check.build_alert_message(reservoir_prob),
        })
        wlbl.style.font_color = { 255, 115, 100 }
      end
    end
  end

  -- Unified condition preset bar (input + per-(entity,network) preset chips).
  if show_condition_bar then
    local bucket = get_preset_bucket(etype, state.cond_target)
    local input_flow = frame.add({ type = "flow", direction = "horizontal" })
    input_flow.style.top_margin = 4
    input_flow.style.vertical_align = "center"

    local tf = input_flow.add({
      type = "textfield",
      text = "",
      icon_selector = true,
      lose_focus_on_confirm = true,
      tooltip = { "fewer-clicks.tooltip-cond-preset-input" },
      tags = { mod = "fewer-clicks", action = "cond_preset_input", bucket = bucket },
    })
    tf.style.width = 164

    local presets = get_player_cond_presets(player.index, bucket)
    if #presets > 0 then
      local cur_row = nil
      local row_width = 0
      local max_row_width = 168
      for i, p in ipairs(presets) do
        if not p.signal or is_valid_signal(p.signal) then
          local w = estimate_chip_width(p)
          if not cur_row or (row_width > 0 and row_width + 2 + w > max_row_width) then
            cur_row = frame.add({ type = "flow", direction = "horizontal" })
            cur_row.style.top_margin = 2
            cur_row.style.horizontal_spacing = 2
            row_width = 0
          else
            row_width = row_width + 2
          end
          row_width = row_width + w

          local target_sig, resolved_val = resolve_preset_target(p, entity, etype, state, selected_q)
          make_chip_button(
            cur_row,
            format_cond_preset_caption(p),
            build_cond_preset_tooltip(p, target_sig, resolved_val),
            { mod = "fewer-clicks", action = "cond_preset_apply", bucket = bucket, index = i },
            preset_matches_state(p, state, entity, etype, selected_q)
          )
        end
      end
    end
  end
end

local function toggle_slot_filter(entity, etype, sig_name, quality)
  local fcount = entity.filter_slot_count or 0
  if fcount <= 0 then
    return false
  end

  local q_active = is_quality_mod_active()
  local target_q = q_active and (quality or "normal") or "normal"
  local found_idx = nil
  local first_empty = nil
  local remaining = 0
  for i = 1, fcount do
    local ok, raw = pcall(function() return entity.get_filter(i) end)
    if not ok then
      return false
    end
    local fname = context_search.extract_filter_name(raw)
    if fname then
      local fq = extract_filter_quality(raw)
      if fname == sig_name and (not q_active or fq == target_q) and not found_idx then
        found_idx = i
      else
        remaining = remaining + 1
      end
    elseif not first_empty then
      first_empty = i
    end
  end

  if found_idx then
    entity.set_filter(found_idx, nil)
    if etype == "inserter" and remaining == 0 then
      entity.use_filters = false
    end
  elseif first_empty then
    if etype == "inserter" then
      entity.use_filters = true
    end
    entity.set_filter(first_empty, { name = sig_name, quality = target_q, comparator = "=" })
  end
  return true
end

local function set_entity_condition(entity, mapping, cond_target, sig_type, sig_name, comparator, constant, quality)
  local cb = entity.get_or_create_control_behavior()
  if not (cb and cb.valid) then
    return false
  end
  local sig = nil
  if sig_name and sig_name ~= "" then
    local stype = sig_type or "item"
    sig = { type = stype, name = sig_name }
    if QUALITY_CAPABLE_SIG_TYPES[stype] and is_quality_mod_active() and quality then
      sig.quality = quality
    end
  end
  local allow_logistic = sig ~= nil and (
    sig.type == "item"
    or (sig.type == "virtual" and (sig.name == "signal-anything" or sig.name == "signal-everything"))
  )
  if cond_target == "logistic" and (not allow_logistic or (mapping and mapping.condition_only)) then
    return false
  end
  local ok = pcall(function()
    if cond_target == "logistic" then
      cb.connect_to_logistic_network = true
      cb.logistic_condition = {
        first_signal = sig,
        comparator = comparator,
        constant = constant,
      }
    else
      if mapping and mapping.enable_field then
        cb[mapping.enable_field] = true
      elseif not (mapping and mapping.condition_only) then
        cb.circuit_enable_disable = true
      end
      cb.circuit_condition = {
        first_signal = sig,
        comparator = comparator,
        constant = constant,
      }
    end
  end)
  return ok
end

local function clear_entity_condition(entity, mapping, cond_target)
  local cb = entity.get_control_behavior()
  if not (cb and cb.valid) then
    return
  end
  pcall(function()
    if cond_target == "logistic" and not (mapping and mapping.condition_only) then
      cb.connect_to_logistic_network = false
      cb.logistic_condition = nil
    else
      if mapping and mapping.enable_field then
        cb[mapping.enable_field] = false
      elseif not (mapping and mapping.condition_only) then
        cb.circuit_enable_disable = false
      end
      cb.circuit_condition = nil
    end
  end)
end

local function resolve_candidate_preset_action(player, entity, mapping, cond_target, sig_type, sig_name, selected_q, preset)
  local target_sig, resolved_val = compute_candidate_preset_params(preset, sig_type, sig_name, selected_q)
  local target = cond_target
  if not target then
    return false
  end
  return set_entity_condition(
    entity,
    mapping,
    target,
    target_sig.type,
    target_sig.name,
    preset.comparator,
    resolved_val,
    target_sig.quality
  )
end

local function get_or_create_unnamed_manual_section(container)
  local existing = find_unnamed_manual_section(container)
  if existing then
    return existing
  end
  if not (container and container.valid) then
    return nil
  end
  local ok_add, created = pcall(function() return container.add_section() end)
  if ok_add and created and created.valid then
    return created
  end
  return nil
end

local function get_or_create_manual_section(entity)
  local ok, secs_obj = pcall(function() return entity.get_logistic_sections() end)
  if not ok then
    return nil
  end
  return get_or_create_unnamed_manual_section(secs_obj)
end

local function get_or_create_combinator_section(entity)
  local cb = entity.get_or_create_control_behavior()
  return get_or_create_unnamed_manual_section(cb)
end

local function set_signal_slot(sec, slot_idx, sig_type, sig_name, new_min, existing_max, quality)
  local target_q = (sig_type == "fluid") and "normal" or (quality or "normal")
  local filter = {
    value = { type = sig_type, name = sig_name, quality = target_q, comparator = "=" },
    min = new_min,
    max = existing_max,
  }
  local ok, existing_idx = pcall(function() return sec.set_slot(slot_idx, filter) end)
  if ok and existing_idx then
    pcall(function() sec.set_slot(existing_idx, filter) end)
  end
end

local function copy_signal_to_condition(entity, mapping, cond_target, sig_type, sig_name, selected_q)
  local on_off = read_on_off_state(entity, mapping)
  local existing = (cond_target == "logistic") and on_off.logistic_cond or on_off.circuit_cond
  local comp = (existing and existing.comparator) or "<"
  local const = (existing and existing.constant) or 0
  return set_entity_condition(entity, mapping, cond_target, sig_type, sig_name, comp, const, selected_q)
end

local function handle_pick(player, entity, etype, mapping, tags, event)
  local sig_type = tags.sig_type
  local sig_name = tags.sig_name
  local selected_q = get_player_quality(player)
  local is_left = event.button == defines.mouse_button_type.left
  local is_right = event.button == defines.mouse_button_type.right

  if (mapping and mapping.generic)
    or ((etype == "inserter" or etype == "loader" or etype == "loader-1x1") and (entity.filter_slot_count or 0) <= 0)
  then
    local on_off = read_on_off_state(entity, mapping)
    local target = on_off.cond_target
    if on_off.is_connected and target then
      local bucket = get_preset_bucket(etype, target)
      if event.control and is_right then
        clear_entity_condition(entity, mapping, target)
      elseif is_left then
        local preset = get_bound_preset(player.index, bucket, "a")
        resolve_candidate_preset_action(player, entity, mapping, target, sig_type, sig_name, selected_q, preset)
      elseif is_right then
        if event.shift then
          local preset = get_bound_preset(player.index, bucket, "b")
          resolve_candidate_preset_action(player, entity, mapping, target, sig_type, sig_name, selected_q, preset)
        else
          copy_signal_to_condition(entity, mapping, target, sig_type, sig_name, selected_q)
        end
      end
    end
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1" then
    local on_off = read_on_off_state(entity, mapping)
    local target = on_off.cond_target
    if is_left and not event.shift and not event.control then
      toggle_slot_filter(entity, etype, sig_name, selected_q)
    elseif on_off.is_connected and target then
      local bucket = get_preset_bucket(etype, target)
      if event.control and is_right then
        clear_entity_condition(entity, mapping, target)
      elseif event.shift and is_left then
        local preset = get_bound_preset(player.index, bucket, "a")
        resolve_candidate_preset_action(player, entity, mapping, target, "item", sig_name, selected_q, preset)
      elseif is_right then
        if event.shift then
          local preset = get_bound_preset(player.index, bucket, "b")
          resolve_candidate_preset_action(player, entity, mapping, target, "item", sig_name, selected_q, preset)
        elseif not event.control then
          copy_signal_to_condition(entity, mapping, target, "item", sig_name, selected_q)
        end
      end
    end
  elseif etype == "pump" then
    local on_off = read_on_off_state(entity, mapping)
    local target = on_off.cond_target
    if not on_off.is_connected or target == "logistic" then
      if (entity.fluids_count or 0) >= 1 then
        if is_left and not event.shift and not event.control then
          pcall(function()
            local cur = entity.get_fluid_filter(1)
            if cur and cur.name == sig_name then
              entity.set_fluid_filter(1, nil)
            else
              entity.set_fluid_filter(1, sig_name)
            end
          end)
        elseif is_right and event.control then
          pcall(function() entity.set_fluid_filter(1, nil) end)
        end
      end
    else
      local do_filter = player.mod_settings["fewer-clicks-pump-set-filter"].value
      if event.control and is_right then
        if (entity.fluids_count or 0) >= 1 then
          pcall(function() entity.set_fluid_filter(1, nil) end)
        end
        clear_entity_condition(entity, mapping, "circuit")
      elseif is_left then
        if not event.shift and do_filter and (entity.fluids_count or 0) >= 1 then
          pcall(function() entity.set_fluid_filter(1, sig_name) end)
        end
        local preset = get_bound_preset(player.index, "pump:circuit", "a")
        resolve_candidate_preset_action(player, entity, mapping, "circuit", "fluid", sig_name, selected_q, preset)
      elseif is_right then
        local slot = event.shift and "b" or "a"
        local preset = get_bound_preset(player.index, "pump:circuit", slot)
        resolve_candidate_preset_action(player, entity, mapping, "circuit", "fluid", sig_name, selected_q, preset)
      end
    end
  elseif etype == "splitter" or etype == "lane-splitter" then
    if is_left then
      local cur_raw = entity.splitter_filter
      local cur_name = context_search.extract_filter_name(cur_raw)
      local cur_q = extract_filter_quality(cur_raw)
      if cur_name == sig_name and (not is_quality_mod_active() or cur_q == selected_q) then
        entity.splitter_filter = nil
      else
        if entity.splitter_output_priority == "none" then
          entity.splitter_output_priority = "left"
        end
        entity.splitter_filter = { name = sig_name, quality = selected_q, comparator = "=" }
      end
    end
  elseif etype == "logistic-container" then
    local sec = get_or_create_manual_section(entity)
    if sec then
      if is_left then
        local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
        local match_idx, match_flt, next_empty = find_signal_slot(sec, "item", sig_name, selected_q)
        if event.shift then
          local cur_min = (match_flt and match_flt.min) or 0
          set_signal_slot(sec, match_idx or next_empty, "item", sig_name, cur_min + stack, match_flt and match_flt.max or nil, selected_q)
        else
          if match_idx then
            pcall(function() sec.clear_slot(match_idx) end)
          else
            set_signal_slot(sec, next_empty, "item", sig_name, stack, nil, selected_q)
          end
        end
      elseif is_right then
        if event.shift then
          local match_idx = find_signal_slot(sec, "item", sig_name, selected_q)
          if match_idx then
            pcall(function() sec.clear_slot(match_idx) end)
          end
        else
          local radius = player.mod_settings["fewer-clicks-search-radius"].value
          local recipe = context_search.find_recipe_for_item(entity, player.force, sig_name, radius)
          if not recipe then
            local proto = prototypes.item[sig_name]
            local label = proto and proto.localised_name or sig_name
            player.create_local_flying_text({
              text = { "fewer-clicks.no-recipe-found", label },
              create_at_cursor = true,
            })
          else
            for _, ing in ipairs(recipe.ingredients) do
              if ing.type == "item" and prototypes.item[ing.name] then
                local ing_stack = prototypes.item[ing.name].stack_size or 50
                local need = math.max(1, math.ceil(ing.amount or 1))
                local add_qty = math.min(need, ing_stack)
                local match_idx, match_flt, next_empty = find_signal_slot(sec, "item", ing.name, selected_q)
                local cur_min = (match_flt and match_flt.min) or 0
                set_signal_slot(
                  sec,
                  match_idx or next_empty,
                  "item",
                  ing.name,
                  cur_min + add_qty,
                  match_flt and match_flt.max or nil,
                  selected_q
                )
                context_search.record_recent(storage, player.index, "item", ing.name)
              end
            end
          end
        end
      end
    end
  elseif etype == "constant-combinator" then
    local sec = get_or_create_combinator_section(entity)
    if sec then
      local vals = get_player_comb_values(player.index)
      if is_left then
        local match_idx, match_flt, next_empty = find_signal_slot(sec, sig_type, sig_name, selected_q)
        if event.shift then
          local cfg_spec = (vals[sig_type] and vals[sig_type].current) or { value = 0, stacks = false }
          local cfg_val = resolve_value_spec(cfg_spec, sig_type, sig_name)
          record_comb_value(player.index, sig_type, cfg_spec)
          set_signal_slot(sec, match_idx or next_empty, sig_type, sig_name, cfg_val, nil, selected_q)
        else
          if match_idx and match_flt and (match_flt.min or 0) == 0 then
            pcall(function() sec.clear_slot(match_idx) end)
          elseif not match_idx then
            set_signal_slot(sec, next_empty, sig_type, sig_name, 0, nil, selected_q)
          end
        end
      elseif is_right then
        local radius = player.mod_settings["fewer-clicks-search-radius"].value --[[@as number]]
        local recipe = context_search.find_recipe_for_signal(entity, player.force, sig_type, sig_name, radius, false)
        if not recipe then
          local proto = prototypes[sig_type] and prototypes[sig_type][sig_name]
          local label = proto and proto.localised_name or sig_name
          player.create_local_flying_text({
            text = { "fewer-clicks.no-recipe-found", label },
            create_at_cursor = true,
          })
        else
          local recorded_kinds = {}
          for _, ing in ipairs(recipe.ingredients) do
            if (ing.type == "item" or ing.type == "fluid") and prototypes[ing.type] and prototypes[ing.type][ing.name] then
              local midx, mflt, nempty = find_signal_slot(sec, ing.type, ing.name, selected_q)
              if event.shift then
                local ing_spec = (vals[ing.type] and vals[ing.type].current) or { value = 0, stacks = false }
                local ing_val = resolve_value_spec(ing_spec, ing.type, ing.name)
                if not recorded_kinds[ing.type] then
                  recorded_kinds[ing.type] = true
                  record_comb_value(player.index, ing.type, ing_spec)
                end
                if not midx or (mflt and (mflt.min or 0) == 0) then
                  set_signal_slot(sec, midx or nempty, ing.type, ing.name, ing_val, nil, selected_q)
                end
              else
                if not midx then
                  set_signal_slot(sec, nempty, ing.type, ing.name, 0, nil, selected_q)
                end
              end
              context_search.record_recent(storage, player.index, ing.type, ing.name)
            end
          end
        end
      end
    end
  elseif etype == "arithmetic-combinator" then
    local cb = entity.get_or_create_control_behavior()
    if cb and cb.valid then
      local cur = cb.parameters or {}
      local params = {
        first_signal = cur.first_signal,
        first_signal_networks = cur.first_signal_networks,
        first_constant = cur.first_constant,
        operation = cur.operation,
        second_signal = cur.second_signal,
        second_signal_networks = cur.second_signal_networks,
        second_constant = cur.second_constant,
        output_signal = cur.output_signal,
      }
      local sig = { type = sig_type, name = sig_name }
      if sig_type == "item" and is_quality_mod_active() and selected_q then
        sig.quality = selected_q
      end
      if is_left then
        params.first_signal = sig
        if not params.output_signal then
          params.output_signal = sig
        end
      elseif is_right then
        if event.shift then
          params.second_signal = sig
        else
          params.output_signal = sig
        end
      end
      cb.parameters = params
    end
  elseif etype == "decider-combinator" then
    local cb = entity.get_or_create_control_behavior()
    if cb and cb.valid then
      local cur = cb.parameters or {}
      local sig = { type = sig_type, name = sig_name }
      if sig_type == "item" and is_quality_mod_active() and selected_q then
        sig.quality = selected_q
      end
      if is_left then
        local conds = cur.conditions or {}
        if #conds == 1 and conds[1].first_signal == nil and conds[1].second_signal == nil then
          local c1 = conds[1]
          cb.set_condition(1, {
            first_signal = sig,
            second_signal = c1.second_signal,
            constant = c1.constant or 0,
            comparator = c1.comparator or ">",
            compare_type = c1.compare_type,
            first_signal_networks = c1.first_signal_networks,
            second_signal_networks = c1.second_signal_networks,
          })
        else
          cb.add_condition({ first_signal = sig, comparator = ">", constant = 0 })
        end
      elseif is_right then
        local out = { signal = sig, copy_count_from_input = true }
        if event.shift then
          cb.add_else_output(out)
        else
          cb.add_output(out)
        end
      end
    end
  end

  context_search.record_recent(storage, player.index, sig_type, sig_name)
end

local function read_condition_snapshot(entity, etype, mapping, selected_q)
  local state = get_active_state(entity, etype, mapping, selected_q)
  local cond = state.circuit_cond
  local sig = cond and cond.first_signal or nil
  return {
    unit_number = entity.unit_number,
    cond_target = state.cond_target,
    enabled = state.circuit_enabled == true,
    sig_type = sig and (sig.type or "item") or nil,
    sig_name = sig and sig.name or nil,
    sig_quality = sig and sig.quality or nil,
    comparator = cond and canon_comparator(cond.comparator) or nil,
    constant = (cond and cond.constant) or 0,
  }
end

update_open_cond_snapshot = function(player, entity, etype, mapping)
  storage.open_cond_snapshots = storage.open_cond_snapshots or {}
  if supports_condition_ui(etype, mapping) then
    storage.open_cond_snapshots[player.index] = read_condition_snapshot(
      entity, etype, mapping, get_player_quality(player)
    )
  else
    storage.open_cond_snapshots[player.index] = nil
  end
end

local function capture_raw_condition_state(entity, mapping, cond_target)
  local cb = entity.get_control_behavior()
  if not (cb and cb.valid) then
    return nil
  end
  local raw_cond = nil
  local raw_enabled = false
  pcall(function()
    if cond_target == "logistic" and not (mapping and mapping.condition_only) then
      raw_enabled = cb.connect_to_logistic_network == true
      raw_cond = cb.logistic_condition
    else
      if mapping and mapping.enable_field then
        raw_enabled = cb[mapping.enable_field] == true
      elseif not (mapping and mapping.condition_only) then
        raw_enabled = cb.circuit_enable_disable == true
      end
      raw_cond = cb.circuit_condition
    end
  end)
  return { cond = raw_cond, enabled = raw_enabled }
end

local function restore_raw_condition_state(rec)
  if not (rec and rec.entity and rec.entity.valid) then
    return
  end
  local cb = rec.entity.get_control_behavior()
  if not (cb and cb.valid) then
    return
  end
  pcall(function()
    if rec.cond_target == "logistic" and not (rec.mapping and rec.mapping.condition_only) then
      cb.connect_to_logistic_network = rec.prev_enabled == true
      cb.logistic_condition = rec.prev_cond
    else
      if rec.mapping and rec.mapping.enable_field then
        cb[rec.mapping.enable_field] = rec.prev_enabled == true
      elseif not (rec.mapping and rec.mapping.condition_only) then
        cb.circuit_enable_disable = rec.prev_enabled == true
      end
      cb.circuit_condition = rec.prev_cond
    end
  end)
end

local function apply_cond_preset_to_entity(player, entity, etype, mapping, preset)
  local selected_q = get_player_quality(player)
  local state = get_active_state(entity, etype, mapping, selected_q)
  if not (state.is_connected and state.cond_target) then
    return false
  end
  local target_sig, resolved_val = resolve_preset_target(preset, entity, etype, state, selected_q)
  local ok = set_entity_condition(
    entity,
    mapping,
    state.cond_target,
    target_sig and target_sig.type or nil,
    target_sig and target_sig.name or nil,
    preset.comparator,
    resolved_val,
    target_sig and target_sig.quality or nil
  )
  update_open_cond_snapshot(player, entity, etype, mapping)
  return ok
end

local function commit_cond_preset_text(player_index, bucket, text, save_rollback_tick)
  local player = game.get_player(player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
  if not (player and player.valid and entity and entity.valid) then
    return false
  end
  local mapping, etype = get_gui_mapping(entity)
  if not (mapping and supports_condition_ui(etype, mapping)) then
    return false
  end
  local preset = parse_condition_preset(text, etype ~= "pump")
  if not preset then
    return false
  end

  local on_off = read_on_off_state(entity, mapping)
  local target_bucket = bucket or get_preset_bucket(etype, on_off.cond_target)
  if save_rollback_tick then
    local raw = capture_raw_condition_state(entity, mapping, on_off.cond_target)
    if raw then
      storage.last_close_commit = storage.last_close_commit or {}
      storage.last_close_commit[player_index] = {
        tick = save_rollback_tick,
        entity = entity,
        mapping = mapping,
        cond_target = on_off.cond_target,
        prev_cond = raw.cond,
        prev_enabled = raw.enabled,
        bucket = target_bucket,
        prev_presets = copy_preset_list(get_player_cond_presets(player_index, target_bucket)),
      }
    end
  end

  local applied = apply_cond_preset_to_entity(player, entity, etype, mapping, preset)
  local save_unapplied_logistic = (not applied)
    and on_off.is_connected
    and on_off.cond_target == "logistic"
    and preset.signal == nil
  if applied or save_unapplied_logistic then
    record_cond_preset(player_index, target_bucket, preset)
    return true
  end
  return false
end

local function commit_dirty_textfield(player_index, should_render, close_tick)
  local dirty = storage.dirty_textfields and storage.dirty_textfields[player_index]
  if not dirty then
    return false, nil
  end
  storage.dirty_textfields[player_index] = nil
  if storage.focused_textfield then
    storage.focused_textfield[player_index] = nil
  end

  local committed = false
  if dirty.action == "comb_val_input" and dirty.value then
    record_comb_value(player_index, dirty.kind, dirty.value)
    committed = true
  elseif dirty.action == "cond_preset_input" then
    committed = commit_cond_preset_text(player_index, dirty.bucket, dirty.text, close_tick)
  end

  if should_render then
    local player = game.get_player(player_index)
    local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
    if player and player.valid and entity and entity.valid then
      M.render(player, entity)
    end
  end
  return committed, dirty.action
end

---@param event EventData.on_gui_opened
function M.on_gui_opened(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local entity = event.entity
  storage.open_gui_entity = storage.open_gui_entity or {}
  storage.open_cond_snapshots = storage.open_cond_snapshots or {}
  if storage.dirty_textfields then
    storage.dirty_textfields[player.index] = nil
  end
  if not (entity and entity.valid) then
    storage.open_gui_entity[player.index] = nil
    storage.open_cond_snapshots[player.index] = nil
    clear_open_station_combinator(player.index)
    clear_open_cond_watch(player.index)
    destroy_panel(player)
    return
  end

  local raw_etype = effective_type(entity)
  local raw_map = ENTITY_GUI_MAP[raw_etype] or GENERIC_ON_OFF_GUI_MAP[raw_etype]
  if raw_map then
    local on_off = read_on_off_state(entity, raw_map)
    storage.open_cond_watch = storage.open_cond_watch or {}
    storage.open_cond_watch[player.index] = {
      entity = entity,
      connected = on_off.is_connected,
      target = on_off.cond_target,
    }
    M.sync_tick_handler()
  else
    clear_open_cond_watch(player.index)
  end

  local mapping, etype = get_gui_mapping(entity)
  if mapping then
    storage.open_gui_entity[player.index] = entity
    update_open_cond_snapshot(player, entity, etype, mapping)
    M.render(player, entity)
  else
    storage.open_gui_entity[player.index] = nil
    storage.open_cond_snapshots[player.index] = nil
    clear_open_station_combinator(player.index)
    destroy_panel(player)
  end
end

---@param event EventData.on_gui_closed
function M.on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  local committed, dirty_action = commit_dirty_textfield(player.index, false, event.tick)
  if storage.focused_textfield then
    storage.focused_textfield[player.index] = nil
  end
  local snap = storage.open_cond_snapshots and storage.open_cond_snapshots[player.index]
  if storage.open_cond_snapshots then
    storage.open_cond_snapshots[player.index] = nil
  end
  local entity = event.entity
  if entity and entity.valid then
    if is_auto_save_presets_enabled(player.index) and not (committed and dirty_action == "cond_preset_input") and snap and snap.unit_number == entity.unit_number then
      local mapping, etype = get_gui_mapping(entity)
      if mapping and supports_condition_ui(etype, mapping) then
        local state = get_active_state(entity, etype, mapping, get_player_quality(player))
        local cond = state.is_connected and state.circuit_enabled and state.circuit_cond or nil
        if cond and cond.first_signal and cond.first_signal.name then
          local cur_type = cond.first_signal.type or "item"
          local cur_name = cond.first_signal.name
          local cur_comp = canon_comparator(cond.comparator or ">")
          local cur_const = cond.constant or 0
          local changed = (snap.sig_name ~= nil and (cur_comp ~= snap.comparator or cur_const ~= snap.constant))
            or (not snap.enabled and (cur_comp ~= ">" or cur_const ~= 0))
            or (cur_type == "virtual" and (cur_name ~= snap.sig_name or cur_type ~= snap.sig_type or not snap.enabled))
          if changed then
            local save_sig = (cur_type == "virtual") and copy_signal_id(cond.first_signal) or nil
            record_cond_preset(player.index, get_preset_bucket(etype, state.cond_target), {
              signal = save_sig,
              comparator = cur_comp,
              value = cur_const,
              stacks = false,
            })
          end
        end
      end
    end
    context_search.record_machine_recipe(storage, player.index, entity)
  end
  if storage.open_gui_entity then
    storage.open_gui_entity[player.index] = nil
  end
  clear_open_station_combinator(player.index)
  clear_open_cond_watch(player.index)
  destroy_panel(player)
end

---@param event EventData.on_gui_click
function M.on_gui_click(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks") then
    return
  end

  local player = game.get_player(event.player_index)
  if not player then
    return
  end

  local entity = storage.open_gui_entity and storage.open_gui_entity[player.index]
  if not (entity and entity.valid) then
    destroy_panel(player)
    return
  end

  local mapping, etype = get_gui_mapping(entity)
  if not mapping then
    destroy_panel(player)
    return
  end
  local action = tags.action

  if action == "comb_val_input" or action == "cond_preset_input" then
    local dirty = storage.dirty_textfields and storage.dirty_textfields[player.index]
    if dirty and (dirty.action ~= action or dirty.kind ~= tags.kind or dirty.bucket ~= tags.bucket) then
      commit_dirty_textfield(player.index, false)
    end
    storage.focused_textfield = storage.focused_textfield or {}
    storage.focused_textfield[player.index] = {
      element = el,
      action = action,
      kind = tags.kind,
      bucket = tags.bucket,
    }
    return
  end

  if action == "cond_preset_apply" then
    -- Discard half-typed preset draft rather than overwriting the clicked preset.
    local dirty = storage.dirty_textfields and storage.dirty_textfields[player.index]
    if dirty and dirty.action == "cond_preset_input" then
      storage.dirty_textfields[player.index] = nil
    else
      commit_dirty_textfield(player.index, false)
    end
    if storage.focused_textfield then
      storage.focused_textfield[player.index] = nil
    end

    local bucket = tags.bucket or get_preset_bucket(etype, read_on_off_state(entity, mapping).cond_target)
    if event.control and event.button == defines.mouse_button_type.left then
      toggle_preset_lock(player.index, bucket, tags.index)
    elseif event.control and event.button == defines.mouse_button_type.right then
      remove_cond_preset(player.index, bucket, tags.index)
    elseif event.shift and event.button == defines.mouse_button_type.left then
      bind_preset_slot(player.index, bucket, tags.index, "a")
    elseif event.shift and event.button == defines.mouse_button_type.right then
      bind_preset_slot(player.index, bucket, tags.index, "b")
    elseif event.button == defines.mouse_button_type.left then
      local presets = get_player_cond_presets(player.index, bucket)
      local preset = presets[tags.index]
      if preset then
        if apply_cond_preset_to_entity(player, entity, etype, mapping, preset) then
          record_cond_preset(player.index, bucket, preset)
        end
      end
    end
    M.render(player, entity)
    return
  end

  commit_dirty_textfield(player.index, false)
  local selected_q = get_player_quality(player)

  if action == "pick" then
    handle_pick(player, entity, etype, mapping, tags, event)
    update_open_cond_snapshot(player, entity, etype, mapping)
  elseif action == "set_quality" then
    storage.selected_quality = storage.selected_quality or {}
    storage.selected_quality[player.index] = tags.quality
  elseif action == "add_block_ingredients" and etype == "constant-combinator" then
    local radius = player.mod_settings["fewer-clicks-search-radius"].value --[[@as number]]
    local net_ing, all_ing = context_search.find_nearby_block_ingredients(entity, radius)
    local list = tags.include_intermediates and all_ing or net_ing
    local use_configured = event.shift
    local vals = get_player_comb_values(player.index)
    local sec = get_or_create_combinator_section(entity)
    if sec and list then
      local recorded_kinds = {}
      for _, entry in ipairs(list) do
        local target_val = 0
        if use_configured then
          local cfg_spec = (vals[entry.type] and vals[entry.type].current) or { value = 0, stacks = false }
          target_val = resolve_value_spec(cfg_spec, entry.type, entry.name)
          if not recorded_kinds[entry.type] then
            recorded_kinds[entry.type] = true
            record_comb_value(player.index, entry.type, cfg_spec)
          end
        end
        local match_idx, match_flt, next_empty = find_signal_slot(sec, entry.type, entry.name, selected_q)
        if not match_idx or (use_configured and match_flt and (match_flt.min or 0) == 0) then
          set_signal_slot(sec, match_idx or next_empty, entry.type, entry.name, target_val, nil, selected_q)
        end
        context_search.record_recent(storage, player.index, entry.type, entry.name)
      end
    end
  elseif action == "comb_val_preset" then
    record_comb_value(player.index, tags.kind, { value = tags.val, stacks = tags.stacks == true })
  end

  M.render(player, entity)
end

---@param event EventData.on_gui_text_changed
function M.on_gui_text_changed(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks") then
    return
  end
  if tags.action ~= "comb_val_input" and tags.action ~= "cond_preset_input" then
    return
  end

  storage.focused_textfield = storage.focused_textfield or {}
  storage.focused_textfield[event.player_index] = {
    element = el,
    action = tags.action,
    kind = tags.kind,
    bucket = tags.bucket,
  }

  if tags.action == "cond_preset_input" then
    local trimmed = el.text and el.text:match("^%s*(.-)%s*$") or ""
    storage.dirty_textfields = storage.dirty_textfields or {}
    if trimmed == "" then
      storage.dirty_textfields[event.player_index] = nil
    else
      storage.dirty_textfields[event.player_index] = {
        action = "cond_preset_input",
        bucket = tags.bucket,
        text = el.text,
      }
    end
    return
  end

  local spec = parse_value_spec(el.text, tags.kind == "item")
  if not spec then
    if storage.dirty_textfields then
      storage.dirty_textfields[event.player_index] = nil
    end
    return
  end

  storage.dirty_textfields = storage.dirty_textfields or {}
  storage.dirty_textfields[event.player_index] = {
    action = tags.action,
    kind = tags.kind,
    value = spec,
  }

  local vals = get_player_comb_values(event.player_index)
  local entry = vals[tags.kind]
  if entry then
    entry.current = spec
  end
end

---@param event EventData.on_gui_confirmed
function M.on_gui_confirmed(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks") then
    return
  end
  if tags.action ~= "comb_val_input" and tags.action ~= "cond_preset_input" then
    return
  end

  if storage.dirty_textfields then
    storage.dirty_textfields[event.player_index] = nil
  end
  if storage.focused_textfield then
    storage.focused_textfield[event.player_index] = nil
  end

  if tags.action == "cond_preset_input" then
    commit_cond_preset_text(event.player_index, tags.bucket, el.text, nil)
  else
    local spec = parse_value_spec(el.text, tags.kind == "item")
    if spec then
      record_comb_value(event.player_index, tags.kind, spec)
    end
  end

  local player = game.get_player(event.player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index]
  if player and player.valid and entity and entity.valid then
    M.render(player, entity)
  end
end

---@param event CustomInputEvent
function M.on_confirm_gui(event)
  local idx = event.player_index
  local dirty = storage.dirty_textfields and storage.dirty_textfields[idx]
  local focused = storage.focused_textfield and storage.focused_textfield[idx]
  -- Do not intercept E / confirm-gui as confirm for the condition preset input.
  if (dirty and dirty.action == "cond_preset_input") or (focused and focused.action == "cond_preset_input") then
    return
  end

  if commit_dirty_textfield(idx, true) then
    return
  end
  if not (focused and focused.element and focused.element.valid) then
    return
  end
  storage.focused_textfield[idx] = nil
  local spec = parse_value_spec(focused.element.text, focused.kind == "item")
  if spec then
    record_comb_value(idx, focused.kind, spec)
  end
  local player = game.get_player(idx)
  local entity = storage.open_gui_entity and storage.open_gui_entity[idx]
  if player and player.valid and entity and entity.valid then
    M.render(player, entity)
  end
end

---@param event CustomInputEvent
function M.on_cancel_gui(event)
  local idx = event.player_index
  local dirty = storage.dirty_textfields and storage.dirty_textfields[idx]
  local had_preset_draft = dirty and dirty.action == "cond_preset_input"
  if dirty then
    storage.dirty_textfields[idx] = nil
  end
  local focused = storage.focused_textfield and storage.focused_textfield[idx]
  if focused and focused.action == "cond_preset_input" then
    had_preset_draft = true
  end
  if storage.focused_textfield then
    storage.focused_textfield[idx] = nil
  end

  local rollback = storage.last_close_commit and storage.last_close_commit[idx]
  if storage.last_close_commit then
    storage.last_close_commit[idx] = nil
  end
  if rollback and rollback.tick == event.tick then
    restore_raw_condition_state(rollback)
    if storage.condition_presets and rollback.bucket and rollback.prev_presets then
      storage.condition_presets[idx] = storage.condition_presets[idx] or {}
      storage.condition_presets[idx][rollback.bucket] = rollback.prev_presets
    end
    return
  end

  if had_preset_draft then
    local player = game.get_player(idx)
    local entity = storage.open_gui_entity and storage.open_gui_entity[idx]
    if player and player.valid and entity and entity.valid then
      M.render(player, entity)
    end
  end
end

---@param event EventData.on_gui_hover
function M.on_gui_hover(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks" and tags.action == "pick") then
    return
  end
  storage.hovered_signal = storage.hovered_signal or {}
  storage.hovered_signal[event.player_index] = {
    type = tags.sig_type,
    name = tags.sig_name,
    element = el,
  }

  if tags.recipe_pending then
    local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index]
    local player = game.get_player(event.player_index)
    if player and player.valid and entity and entity.valid then
      local new_tags = {}
      for k, v in pairs(tags) do
        new_tags[k] = v
      end
      new_tags.recipe_pending = nil
      el.tags = new_tags

      local _, etype = get_gui_mapping(entity)
      if etype == "logistic-container" or etype == "constant-combinator" then
        local radius = player.mod_settings["fewer-clicks-search-radius"].value --[[@as number]]
        local rec = context_search.find_recipe_for_signal(
          entity,
          player.force,
          tags.sig_type --[[@as string]],
          tags.sig_name --[[@as string]],
          radius,
          etype == "logistic-container"
        )
        local preview = format_recipe_preview(rec, etype, get_player_quality(player))
        if preview then
          el.tooltip = { "", el.tooltip, "\n", { "fewer-clicks.tooltip-recipe-preview", preview } }
        end
      end
    end
  end
end

---@param event EventData.on_gui_leave
function M.on_gui_leave(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks") then
    return
  end
  local cur = storage.hovered_signal and storage.hovered_signal[event.player_index]
  if cur and cur.element == el then
    storage.hovered_signal[event.player_index] = nil
  end
end

---@param event CustomInputEvent
function M.on_pipette(event)
  local hovered = storage.hovered_signal and storage.hovered_signal[event.player_index]
  if not (hovered and hovered.element and hovered.element.valid) then
    return
  end
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
    return
  end
  local proto = prototypes[hovered.type] and prototypes[hovered.type][hovered.name]
  if not proto then
    return
  end

  if hovered.type == "fluid" then
    pcall(function() player.pipette(proto, nil, true) end)
  elseif hovered.type == "item" then
    local q = get_player_quality(player)
    local ok, res = pcall(function() return player.pipette(proto, q, true) end)
    if not (ok and res) then
      pcall(function()
        player.clear_cursor()
        player.cursor_ghost = { name = hovered.name, quality = q }
      end)
    end
  end

  context_search.record_recent(storage, player.index, hovered.type, hovered.name)
end

M.parse_condition_preset = parse_condition_preset
M.record_cond_preset = record_cond_preset
M.remove_cond_preset = remove_cond_preset
M.bind_preset_slot = bind_preset_slot
M.toggle_preset_lock = toggle_preset_lock
M.get_player_cond_presets = get_player_cond_presets
M.get_bound_preset = get_bound_preset

return M
