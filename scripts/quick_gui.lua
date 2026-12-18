-- Relative quick-configuration GUI for inserters, pumps, loaders, and splitters.
-- Replaces Filter Helper with direct+partial-build contextual search and 1-click circuit presets.

local context_search = require("scripts.context_search")
local station_stacks = require("scripts.station_stacks")

local M = {}

local PANEL_NAME = "fewer_clicks_panel"
local STATION_STACKS_FLOW_NAME = "fewer_clicks_station_stacks_flow"
local STATION_STACKS_LABEL_NAME = "fewer_clicks_station_stacks"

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

local COMP_OPTIONS = { ">", "<", "=" }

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

  local cond_target = "circuit"
  if logistic_enabled and not has_wire and not (mapping and mapping.condition_only) then
    cond_target = "logistic"
  end

  local is_connected_or_configured = has_wire
    or logistic_enabled
    or circuit_enabled
    or (circuit_cond ~= nil and circuit_cond.first_signal ~= nil)
    or (logistic_cond ~= nil and logistic_cond.first_signal ~= nil)

  return {
    has_wire = has_wire,
    circuit_enabled = circuit_enabled,
    circuit_cond = circuit_cond,
    logistic_enabled = logistic_enabled,
    logistic_cond = logistic_cond,
    cond_target = cond_target,
    is_connected_or_configured = is_connected_or_configured,
  }
end

local function get_gui_mapping(entity)
  local etype = effective_type(entity)
  local mapping = ENTITY_GUI_MAP[etype]
  if mapping then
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
    if not on_off.is_connected_or_configured then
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

local function clear_open_station_combinator(player_index)
  if storage.open_station_combinators and storage.open_station_combinators[player_index] then
    storage.open_station_combinators[player_index] = nil
    M.sync_tick_handler()
  end
end

local function update_station_stacks_label(player, summary)
  if not (player and player.valid and summary) then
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
  if not (lbl and lbl.valid) then
    return false
  end
  lbl.caption = station_stacks.format_caption(summary)
  lbl.tooltip = station_stacks.format_tooltip(summary)
  return true
end

local function poll_open_station_combinators()
  local tracked = storage.open_station_combinators
  if not tracked or next(tracked) == nil then
    script.on_nth_tick(20, nil)
    return
  end

  for pidx, entry in pairs(tracked) do
    local player = game.get_player(pidx)
    local ent = entry.entity
    if not (player and player.valid and ent and ent.valid) then
      tracked[pidx] = nil
    else
      local summary = station_stacks.analyze(ent)
      if not summary then
        tracked[pidx] = nil
        M.render(player, ent)
      elseif summary.signature ~= entry.sig then
        entry.sig = summary.signature
        if not update_station_stacks_label(player, summary) then
          M.render(player, ent)
        end
      end
    end
  end

  if next(tracked) == nil then
    script.on_nth_tick(20, nil)
  end
end

--- Restore or clear the conditional 3 Hz refresh handler (safe for on_load).
function M.sync_tick_handler()
  if storage.open_station_combinators and next(storage.open_station_combinators) ~= nil then
    script.on_nth_tick(20, poll_open_station_combinators)
  else
    script.on_nth_tick(20, nil)
  end
end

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
        local summary = station_stacks.analyze(entity)
        if not summary then
          tracked[pidx] = nil
          M.sync_tick_handler()
          M.render(player, entity)
        elseif summary.signature ~= entry.sig then
          entry.sig = summary.signature
          if not update_station_stacks_label(player, summary) then
            M.render(player, entity)
          end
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
  local cond_target = "circuit"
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
      cond_target = on_off.cond_target
      if cond_target == "logistic" then
        circuit_enabled = on_off.logistic_enabled
        circuit_cond = on_off.logistic_cond
      else
        circuit_cond = on_off.circuit_cond
        if mapping and mapping.condition_only and not mapping.enable_field then
          circuit_enabled = (circuit_cond ~= nil and circuit_cond.first_signal ~= nil)
        else
          circuit_enabled = on_off.circuit_enabled
        end
      end
    end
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

local MAX_VALUE_HISTORY = 5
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

local function normalize_value_bucket(bucket, keep_zero)
  bucket.current = normalize_val_spec(bucket.current)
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
          if #new_hist >= MAX_VALUE_HISTORY then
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
  local vals = storage.combinator_values[player_index]
  if not vals then
    vals = {
      item = { current = { value = -40, stacks = false }, history = { { value = -40, stacks = false } } },
      fluid = { current = { value = -50000, stacks = false }, history = { { value = -50000, stacks = false } } },
    }
    storage.combinator_values[player_index] = vals
  else
    normalize_value_bucket(vals.item, false)
    normalize_value_bucket(vals.fluid, false)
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
    while #hist > MAX_VALUE_HISTORY do
      table.remove(hist)
    end
  end
end

local function get_player_cond_constants(player_index)
  storage.condition_constants = storage.condition_constants or {}
  local vals = storage.condition_constants[player_index]
  if not vals then
    vals = {
      item = { current = { value = 0, stacks = false }, history = {} },
      fluid = { current = { value = 0, stacks = false }, history = {} },
    }
    storage.condition_constants[player_index] = vals
  else
    normalize_value_bucket(vals.item, true)
    normalize_value_bucket(vals.fluid, true)
  end
  return vals
end

local function record_cond_const(player_index, kind, raw_spec)
  if kind ~= "item" and kind ~= "fluid" then
    return
  end
  local spec = normalize_val_spec(raw_spec)
  if kind == "fluid" then
    spec = { value = clamp_int32(spec.value), stacks = false }
  end
  local vals = get_player_cond_constants(player_index)
  local entry = vals[kind]
  entry.current = spec
  local hist = entry.history
  for i = #hist, 1, -1 do
    if val_specs_equal(hist[i], spec) then
      table.remove(hist, i)
    end
  end
  table.insert(hist, 1, spec)
  while #hist > MAX_VALUE_HISTORY do
    table.remove(hist)
  end
end

local function make_signal_richtext(sig_type, sig_name, quality)
  if sig_type == "fluid" then
    return "[fluid=" .. sig_name .. "]"
  end
  if is_quality_mod_active() and quality and quality ~= "normal" then
    return "[item=" .. sig_name .. ",quality=" .. quality .. "]"
  end
  return "[item=" .. sig_name .. "]"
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

local function build_tooltip(player, etype, mapping, cond_target, sig_type, sig_name, can_filter, reasons, selected_q, recipe_preview)
  local proto = prototypes[sig_type] and prototypes[sig_type][sig_name]
  local label = proto and proto.localised_name or sig_name
  local icon = make_signal_richtext(sig_type, sig_name, selected_q)
  local base = label
  if mapping and mapping.generic then
    local stack = (sig_type == "item" and prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    if cond_target == "logistic" then
      base = { "fewer-clicks.tooltip-generic-logistic", icon, label, format_si_number(stack, true) }
    else
      local shift_val = (sig_type == "fluid") and 25000 or stack
      base = { "fewer-clicks.tooltip-generic-circuit", icon, label, format_si_number(shift_val, true) }
    end
  elseif etype == "inserter" then
    local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    if can_filter then
      base = { "fewer-clicks.tooltip-inserter-filter", icon, label, tostring(stack) }
    else
      base = { "fewer-clicks.tooltip-inserter-circuit-only", icon, label, tostring(stack) }
    end
  elseif etype == "pump" then
    local settings = player.mod_settings
    local comp = settings["fewer-clicks-pump-default-comparator"].value
    local const = settings["fewer-clicks-pump-default-constant"].value
    base = { "fewer-clicks.tooltip-pump", icon, label, comp, format_si_number(const, true) }
  elseif etype == "loader" or etype == "loader-1x1" then
    base = { "fewer-clicks.tooltip-loader", icon, label }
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
  local radius = settings["fewer-clicks-search-radius"].value
  local max_count = settings["fewer-clicks-max-suggestions"].value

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
  if etype == "constant-combinator" then
    net_ing, all_ing = context_search.find_nearby_block_ingredients(entity, radius)
    station_summary = station_stacks.analyze(entity)
  end

  if station_summary then
    storage.open_station_combinators = storage.open_station_combinators or {}
    storage.open_station_combinators[player.index] = {
      entity = entity,
      sig = station_summary.signature,
    }
    M.sync_tick_handler()
  else
    clear_open_station_combinator(player.index)
  end

  if #candidates == 0
    and not active_sig_name
    and not next(state.active_filters)
    and not next(state.active_signal_set)
    and not (all_ing and #all_ing > 0)
    and not station_summary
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
        local is_circuit = (active_sig_name == cand.name) and ((active_sig.type or "item") == cand.type)
        if is_circuit then
          btn_style = "yellow_slot_button"
          is_toggled = true
        end
      else
        local is_filter = state.active_filters[cand.name] == true
        local is_circuit = (active_sig_name == cand.name) and ((active_sig.type or "item") == cand.type)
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

      local btn = tbl.add({
        type = "sprite-button",
        sprite = sig_key,
        style = btn_style,
        number = btn_number,
        raise_hover_events = true,
        tooltip = build_tooltip(player, etype, mapping, state.cond_target, cand.type, cand.name, state.has_filter_slots, cand.reasons, selected_q, recipe_preview),
        tags = {
          mod = "fewer-clicks",
          action = "pick",
          sig_type = cand.type,
          sig_name = cand.name,
          recipe_pending = recipe_pending,
        },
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

    if station_summary then
      local s_flow = frame.add({
        type = "flow",
        name = STATION_STACKS_FLOW_NAME,
        direction = "vertical",
      })
      s_flow.style.top_margin = 4
      local sep = s_flow.add({ type = "line", direction = "horizontal" })
      sep.style.bottom_margin = 2
      local lbl = s_flow.add({
        type = "label",
        name = STATION_STACKS_LABEL_NAME,
        style = "bold_label",
        caption = station_stacks.format_caption(station_summary),
        tooltip = station_stacks.format_tooltip(station_summary),
      })
      lbl.style.font_color = { 255, 230, 192 }
    end
  end

  -- Compact quick-tweak bar shown when a circuit or logistic condition is active.
  if (etype == "inserter" or etype == "pump" or mapping.generic) and active_sig_name then
    local cond = state.circuit_cond
    local cur_comp = cond.comparator or "<"
    local sig_type = active_sig.type or "item"
    local active_icon = make_signal_richtext(sig_type, active_sig_name, active_sig.quality or selected_q)

    local comp_flow = frame.add({ type = "flow", direction = "horizontal" })
    comp_flow.style.top_margin = 4
    comp_flow.style.horizontal_spacing = 2
    for _, op in ipairs(COMP_OPTIONS) do
      make_chip_button(
        comp_flow,
        op,
        { "fewer-clicks.tooltip-set-comparator", active_icon, op },
        { mod = "fewer-clicks", action = "set_comp", comp = op },
        cur_comp == op
      )
    end
    make_chip_button(
      comp_flow,
      "×",
      { "fewer-clicks.tooltip-clear-circuit", active_icon },
      { mod = "fewer-clicks", action = "clear_circuit" },
      false
    )

    local const_flow = frame.add({ type = "flow", direction = "horizontal" })
    const_flow.style.top_margin = 2
    const_flow.style.horizontal_spacing = 2
    local cur_const = cond.constant or 0

    if etype == "pump" or sig_type == "fluid" then
      local presets = {
        { label = "0", val = 0 },
        { label = "1k", val = 1000 },
        { label = "25k", val = 25000 },
      }
      for _, p in ipairs(presets) do
        make_chip_button(
          const_flow,
          p.label,
          { "fewer-clicks.tooltip-set-constant", active_icon, format_si_number(p.val, true) },
          { mod = "fewer-clicks", action = "set_const", val = p.val },
          cur_const == p.val
        )
      end
    else
      local stack = (prototypes.item[active_sig_name] and prototypes.item[active_sig_name].stack_size) or 50
      local presets = {
        { label = "0", val = 0 },
        { label = "1×", val = stack },
        { label = "5×", val = 5 * stack },
      }
      for _, p in ipairs(presets) do
        make_chip_button(
          const_flow,
          p.label,
          { "fewer-clicks.tooltip-set-constant", active_icon, format_si_number(p.val, true) },
          { mod = "fewer-clicks", action = "set_const", val = p.val },
          cur_const == p.val
        )
      end
    end

    local sig_kind = (etype == "pump" or sig_type == "fluid") and "fluid" or "item"
    local cond_buf = get_player_cond_constants(player.index)[sig_kind]
    local tf_text = format_si_number(cur_const, true)
    if sig_kind == "item" and cond_buf and cond_buf.current and cond_buf.current.stacks and cur_const ~= 0 then
      if resolve_value_spec(cond_buf.current, "item", active_sig_name) == cur_const then
        tf_text = format_value_spec(cond_buf.current, true)
      end
    end

    local input_flow = frame.add({ type = "flow", direction = "horizontal" })
    input_flow.style.top_margin = 3
    input_flow.style.vertical_align = "center"
    input_flow.style.horizontal_spacing = 2

    local tf = input_flow.add({
      type = "textfield",
      text = tf_text,
      lose_focus_on_confirm = true,
      tooltip = { "fewer-clicks.tooltip-cond-const-input-" .. sig_kind },
      tags = { mod = "fewer-clicks", action = "cond_const_input", kind = sig_kind },
    })
    tf.style.width = 70

    make_chip_button(
      input_flow,
      { "fewer-clicks.btn-save-const" },
      { "fewer-clicks.tooltip-cond-const-save" },
      { mod = "fewer-clicks", action = "cond_const_save", kind = sig_kind },
      false
    )

    if cond_buf and cond_buf.history and #cond_buf.history > 0 then
      local buf_flow = frame.add({ type = "flow", direction = "horizontal" })
      buf_flow.style.top_margin = 2
      buf_flow.style.horizontal_spacing = 2
      for _, hspec in ipairs(cond_buf.history) do
        local resolved = resolve_value_spec(hspec, sig_type, active_sig_name)
        local chip_tip
        if hspec.stacks then
          chip_tip = {
            "fewer-clicks.tooltip-cond-const-preset-stacks",
            active_icon,
            format_value_spec(hspec, true),
            format_si_number(resolved, true),
          }
        else
          chip_tip = { "fewer-clicks.tooltip-cond-const-preset", active_icon, format_si_number(hspec.value, true) }
        end
        make_chip_button(
          buf_flow,
          format_value_spec(hspec, false),
          chip_tip,
          { mod = "fewer-clicks", action = "cond_const_preset", kind = sig_kind, val = hspec.value, stacks = hspec.stacks },
          cur_const == resolved
        )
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
  local sig = { type = sig_type, name = sig_name }
  if sig_type == "item" and is_quality_mod_active() and quality then
    sig.quality = quality
  end
  local ok = pcall(function()
    if cond_target == "logistic" and sig_type == "item" and not (mapping and mapping.condition_only) then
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

local function handle_pick(player, entity, etype, mapping, tags, event)
  local sig_type = tags.sig_type
  local sig_name = tags.sig_name
  local selected_q = get_player_quality(player)
  local is_left = event.button == defines.mouse_button_type.left
  local is_right = event.button == defines.mouse_button_type.right

  if mapping and mapping.generic then
    local on_off = read_on_off_state(entity, mapping)
    local target = on_off.cond_target
    if is_left then
      local comp, const = ">", 0
      if event.shift then
        comp = "<"
        if sig_type == "fluid" then
          const = 25000
        else
          const = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
        end
      end
      set_entity_condition(entity, mapping, target, sig_type, sig_name, comp, const, selected_q)
    elseif is_right then
      if event.shift then
        clear_entity_condition(entity, mapping, target)
      else
        local cond = (target == "logistic") and on_off.logistic_cond or on_off.circuit_cond
        local same_sig = cond and cond.first_signal
          and cond.first_signal.name == sig_name
          and (cond.first_signal.type or "item") == sig_type
        local flipped = cond and FLIP_COMPARATOR[cond.comparator]
        if same_sig and flipped then
          set_entity_condition(
            entity,
            mapping,
            target,
            sig_type,
            sig_name,
            flipped,
            cond.constant or 0,
            cond.first_signal.quality or selected_q
          )
        elseif target == "logistic" then
          local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
          set_entity_condition(entity, mapping, target, sig_type, sig_name, "<", stack, selected_q)
        else
          set_entity_condition(entity, mapping, target, sig_type, sig_name, "<", 0, selected_q)
        end
      end
    end
  elseif etype == "inserter" then
    local can_filter = (entity.filter_slot_count or 0) > 0
    local target = read_on_off_state(entity, mapping).cond_target
    if can_filter and is_left then
      toggle_slot_filter(entity, etype, sig_name, selected_q)
    elseif (not can_filter and is_left) or (can_filter and is_right) then
      local comp, const = ">", 0
      if event.shift then
        local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
        comp, const = "<", stack
      end
      set_entity_condition(entity, mapping, target, "item", sig_name, comp, const, selected_q)
    elseif not can_filter and is_right then
      local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
      set_entity_condition(entity, mapping, target, "item", sig_name, "<", stack, selected_q)
    end
  elseif etype == "pump" then
    local settings = player.mod_settings
    local def_comp = settings["fewer-clicks-pump-default-comparator"].value
    local def_const = settings["fewer-clicks-pump-default-constant"].value
    local do_filter = settings["fewer-clicks-pump-set-filter"].value

    if is_left then
      if do_filter and (entity.fluids_count or 0) >= 1 then
        pcall(function() entity.set_fluid_filter(1, sig_name) end)
      end
      set_entity_condition(entity, mapping, "circuit", "fluid", sig_name, def_comp, def_const)
    elseif is_right then
      if event.shift then
        if (entity.fluids_count or 0) >= 1 then
          pcall(function() entity.set_fluid_filter(1, nil) end)
        end
        clear_entity_condition(entity, mapping, "circuit")
      else
        local state = get_active_state(entity, etype, mapping, selected_q)
        local cond = state.circuit_cond
        local same_filter = state.fluid_filter == sig_name
        local same_sig = state.circuit_enabled and cond and cond.first_signal and cond.first_signal.name == sig_name
        local flipped = cond and FLIP_COMPARATOR[cond.comparator]
        if same_filter and same_sig and flipped then
          set_entity_condition(entity, mapping, "circuit", "fluid", sig_name, flipped, cond.constant or 0)
        elseif (entity.fluids_count or 0) >= 1 then
          pcall(function() entity.set_fluid_filter(1, sig_name) end)
        end
      end
    end
  elseif etype == "loader" or etype == "loader-1x1" then
    if is_left then
      toggle_slot_filter(entity, etype, sig_name, selected_q)
    elseif is_right then
      set_entity_condition(entity, mapping, "circuit", "item", sig_name, ">", 0, selected_q)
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
          if match_idx and (match_flt.min or 0) == 0 then
            pcall(function() sec.clear_slot(match_idx) end)
          elseif not match_idx then
            set_signal_slot(sec, next_empty, sig_type, sig_name, 0, nil, selected_q)
          end
        end
      elseif is_right then
        local radius = player.mod_settings["fewer-clicks-search-radius"].value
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

local function apply_cond_const_to_open_entity(player_index, spec)
  local player = game.get_player(player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
  if not (player and player.valid and entity and entity.valid) then
    return
  end
  local mapping, etype = get_gui_mapping(entity)
  if not mapping then
    return
  end
  local selected_q = get_player_quality(player)
  local state = get_active_state(entity, etype, mapping, selected_q)
  local cond = state.circuit_cond
  if cond and cond.first_signal and cond.first_signal.name then
    local stype = cond.first_signal.type or "item"
    local sname = cond.first_signal.name
    local resolved = resolve_value_spec(spec, stype, sname)
    set_entity_condition(
      entity,
      mapping,
      state.cond_target,
      stype,
      sname,
      cond.comparator or ">",
      resolved,
      cond.first_signal.quality or selected_q
    )
  end
end

local function commit_textfield_value(player_index, action, kind, spec)
  if action == "comb_val_input" then
    record_comb_value(player_index, kind, spec)
  elseif action == "cond_const_input" then
    record_cond_const(player_index, kind, spec)
    apply_cond_const_to_open_entity(player_index, spec)
  end
end

local function commit_dirty_textfield(player_index, should_render)
  local dirty = storage.dirty_textfields and storage.dirty_textfields[player_index]
  if not dirty then
    return false
  end
  storage.dirty_textfields[player_index] = nil
  if storage.focused_textfield then
    storage.focused_textfield[player_index] = nil
  end
  commit_textfield_value(player_index, dirty.action, dirty.kind, dirty.value)
  if should_render then
    local player = game.get_player(player_index)
    local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
    if player and player.valid and entity and entity.valid then
      M.render(player, entity)
    end
  end
  return true
end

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
    destroy_panel(player)
    return
  end

  local mapping, etype = get_gui_mapping(entity)
  if mapping then
    storage.open_gui_entity[player.index] = entity
    if etype == "inserter" or etype == "pump" or mapping.generic then
      local state = get_active_state(entity, etype, mapping, get_player_quality(player))
      local cond = state.circuit_enabled and state.circuit_cond or nil
      storage.open_cond_snapshots[player.index] = {
        unit_number = entity.unit_number,
        constant = (cond and cond.constant) or 0,
      }
    else
      storage.open_cond_snapshots[player.index] = nil
    end
    M.render(player, entity)
  else
    storage.open_gui_entity[player.index] = nil
    storage.open_cond_snapshots[player.index] = nil
    clear_open_station_combinator(player.index)
    destroy_panel(player)
  end
end

function M.on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not player then
    return
  end
  commit_dirty_textfield(player.index, false)
  if storage.focused_textfield then
    storage.focused_textfield[player.index] = nil
  end
  local snap = storage.open_cond_snapshots and storage.open_cond_snapshots[player.index]
  if storage.open_cond_snapshots then
    storage.open_cond_snapshots[player.index] = nil
  end
  local entity = event.entity
  if entity and entity.valid then
    if snap and snap.unit_number == entity.unit_number then
      local mapping, etype = get_gui_mapping(entity)
      if mapping and (etype == "inserter" or etype == "pump" or mapping.generic) then
        local state = get_active_state(entity, etype, mapping, get_player_quality(player))
        local cond = state.circuit_enabled and state.circuit_cond or nil
        if cond and cond.first_signal and cond.first_signal.name then
          local new_const = cond.constant or 0
          if new_const ~= snap.constant and new_const ~= 0 then
            local sig_type = cond.first_signal.type or "item"
            local sig_kind = (etype == "pump" or sig_type == "fluid") and "fluid" or "item"
            local cur_buf = get_player_cond_constants(player.index)[sig_kind]
            local cur_spec = cur_buf and cur_buf.current
            local already_matches = cur_spec
              and resolve_value_spec(cur_spec, sig_type, cond.first_signal.name) == new_const
            if not already_matches then
              record_cond_const(player.index, sig_kind, { value = new_const, stacks = false })
            end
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
  destroy_panel(player)
end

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

  if action == "comb_val_input" or action == "cond_const_input" then
    local dirty = storage.dirty_textfields and storage.dirty_textfields[player.index]
    if dirty and (dirty.action ~= action or dirty.kind ~= tags.kind) then
      commit_dirty_textfield(player.index, false)
    end
    storage.focused_textfield = storage.focused_textfield or {}
    storage.focused_textfield[player.index] = {
      element = el,
      action = action,
      kind = tags.kind,
    }
    return
  end

  commit_dirty_textfield(player.index, false)
  local selected_q = get_player_quality(player)

  if action == "pick" then
    handle_pick(player, entity, etype, mapping, tags, event)
  elseif action == "set_quality" then
    storage.selected_quality = storage.selected_quality or {}
    storage.selected_quality[player.index] = tags.quality
  elseif action == "add_block_ingredients" and etype == "constant-combinator" then
    local radius = player.mod_settings["fewer-clicks-search-radius"].value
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
  elseif action == "cond_const_save" then
    local state = get_active_state(entity, etype, mapping, selected_q)
    local cond = state.circuit_cond
    local cur_spec = get_player_cond_constants(player.index)[tags.kind].current
    local save_spec
    if cond and cond.first_signal and cond.first_signal.name then
      local cond_val = cond.constant or 0
      local stype = cond.first_signal.type or "item"
      if cur_spec and cur_spec.stacks and stype == "item"
        and resolve_value_spec(cur_spec, stype, cond.first_signal.name) == cond_val
      then
        save_spec = cur_spec
      else
        save_spec = { value = cond_val, stacks = false }
      end
    else
      save_spec = cur_spec or { value = 0, stacks = false }
    end
    record_cond_const(player.index, tags.kind, save_spec)
  elseif action == "cond_const_preset" then
    local state = get_active_state(entity, etype, mapping, selected_q)
    local cond = state.circuit_cond
    local spec = { value = tags.val, stacks = tags.stacks == true }
    if cond and cond.first_signal and cond.first_signal.name then
      local stype = cond.first_signal.type or "item"
      local sname = cond.first_signal.name
      local resolved = resolve_value_spec(spec, stype, sname)
      set_entity_condition(
        entity,
        mapping,
        state.cond_target,
        stype,
        sname,
        cond.comparator or ">",
        resolved,
        cond.first_signal.quality or selected_q
      )
    end
    record_cond_const(player.index, tags.kind, spec)
  elseif action == "set_comp" then
    local state = get_active_state(entity, etype, mapping, selected_q)
    local cond = state.circuit_cond
    if cond and cond.first_signal and cond.first_signal.name then
      set_entity_condition(
        entity,
        mapping,
        state.cond_target,
        cond.first_signal.type or "item",
        cond.first_signal.name,
        tags.comp,
        cond.constant or 0,
        cond.first_signal.quality or selected_q
      )
    end
  elseif action == "set_const" then
    local state = get_active_state(entity, etype, mapping, selected_q)
    local cond = state.circuit_cond
    if cond and cond.first_signal and cond.first_signal.name then
      set_entity_condition(
        entity,
        mapping,
        state.cond_target,
        cond.first_signal.type or "item",
        cond.first_signal.name,
        cond.comparator or ">",
        tags.val,
        cond.first_signal.quality or selected_q
      )
    end
  elseif action == "clear_circuit" then
    local on_off = read_on_off_state(entity, mapping)
    clear_entity_condition(entity, mapping, on_off.cond_target)
  end

  M.render(player, entity)
end

function M.on_gui_text_changed(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks") then
    return
  end
  if tags.action ~= "comb_val_input" and tags.action ~= "cond_const_input" then
    return
  end

  storage.focused_textfield = storage.focused_textfield or {}
  storage.focused_textfield[event.player_index] = {
    element = el,
    action = tags.action,
    kind = tags.kind,
  }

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

  if tags.action == "comb_val_input" then
    local vals = get_player_comb_values(event.player_index)
    local entry = vals[tags.kind]
    if entry then
      entry.current = spec
    end
  elseif tags.action == "cond_const_input" then
    local vals = get_player_cond_constants(event.player_index)
    local entry = vals[tags.kind]
    if entry then
      entry.current = spec
    end
    apply_cond_const_to_open_entity(event.player_index, spec)
  end
end

function M.on_gui_confirmed(event)
  local el = event.element
  if not (el and el.valid) then
    return
  end
  local tags = el.tags
  if not (tags and tags.mod == "fewer-clicks") then
    return
  end
  if tags.action ~= "comb_val_input" and tags.action ~= "cond_const_input" then
    return
  end

  if storage.dirty_textfields then
    storage.dirty_textfields[event.player_index] = nil
  end
  if storage.focused_textfield then
    storage.focused_textfield[event.player_index] = nil
  end

  local spec = parse_value_spec(el.text, tags.kind == "item")
  if spec then
    commit_textfield_value(event.player_index, tags.action, tags.kind, spec)
  end

  local player = game.get_player(event.player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index]
  if player and player.valid and entity and entity.valid then
    M.render(player, entity)
  end
end

function M.on_confirm_gui(event)
  local idx = event.player_index
  if commit_dirty_textfield(idx, true) then
    return
  end
  local focused = storage.focused_textfield and storage.focused_textfield[idx]
  if not (focused and focused.element and focused.element.valid) then
    return
  end
  storage.focused_textfield[idx] = nil
  local spec = parse_value_spec(focused.element.text, focused.kind == "item")
  if spec then
    commit_textfield_value(idx, focused.action, focused.kind, spec)
  end
  local player = game.get_player(idx)
  local entity = storage.open_gui_entity and storage.open_gui_entity[idx]
  if player and player.valid and entity and entity.valid then
    M.render(player, entity)
  end
end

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
        local radius = player.mod_settings["fewer-clicks-search-radius"].value
        local rec = context_search.find_recipe_for_signal(
          entity,
          player.force,
          tags.sig_type,
          tags.sig_name,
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

return M
