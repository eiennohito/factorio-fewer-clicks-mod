-- Condition preset storage, pinning/locking invariants, resolution, and chip formatting.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local entity_config = require("scripts.gui.entity_config")
local condition_parser = require("scripts.gui.condition_parser")

local M = {}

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

function M.normalize_cond_preset(raw)
  if type(raw) ~= "table" then
    return nil
  end
  local comp = condition_parser.canon_comparator(raw.comparator)
  if comp ~= ">" and comp ~= "<" and comp ~= "=" and comp ~= "≥" and comp ~= "≤" and comp ~= "≠" then
    return nil
  end
  local sig = entity_util.copy_signal_id(raw.signal)
  if raw.signal ~= nil and not sig then
    return nil
  end
  local stacks = raw.stacks == true
  local num = type(raw.value) == "number" and raw.value or 0
  local val = stacks and value_spec.clamp_float_int32(num) or value_spec.clamp_int32(num)
  if sig and sig.type == "fluid" and stacks then
    stacks = false
    val = value_spec.clamp_int32(num)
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

function M.cond_presets_equal(a, b)
  local na = M.normalize_cond_preset(a)
  local nb = M.normalize_cond_preset(b)
  if not na or not nb then
    return false
  end
  return na.comparator == nb.comparator
    and na.stacks == nb.stacks
    and na.value == nb.value
    and entity_util.signals_equal(na.signal, nb.signal)
end

function M.copy_preset_list(list)
  local out = {}
  if not list then
    return out
  end
  for _, p in ipairs(list) do
    out[#out + 1] = {
      signal = entity_util.copy_signal_id(p.signal),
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
    local seeded = M.copy_preset_list(get_seeded_presets(bucket))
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

function M.get_player_cond_presets(player_index, bucket)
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
      local np = M.normalize_cond_preset(item)
      if np then
        local dup = nil
        for _, ex in ipairs(cleaned) do
          if M.cond_presets_equal(ex, np) then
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
  trim_presets_lru(cleaned, value_spec.get_player_max_presets(player_index))
  player_tbl[bucket] = cleaned
  return cleaned
end

function M.record_cond_preset(player_index, bucket, raw_preset)
  if not bucket then
    return
  end
  local np = M.normalize_cond_preset(raw_preset)
  if not np then
    return
  end
  if np.signal and not entity_util.is_valid_signal(np.signal) then
    return
  end
  local list = M.get_player_cond_presets(player_index, bucket)
  local inherited_a = np.pin_a
  local inherited_b = np.pin_b
  local inherited_lock = np.locked
  for i = #list, 1, -1 do
    if M.cond_presets_equal(list[i], np) then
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
  trim_presets_lru(list, value_spec.get_player_max_presets(player_index))
end

function M.remove_cond_preset(player_index, bucket, index)
  if not (bucket and index) then
    return false
  end
  local list = M.get_player_cond_presets(player_index, bucket)
  local target = list[index]
  if not target or target.pin_a or target.pin_b or target.locked then
    return false
  end
  table.remove(list, index)
  return true
end

function M.bind_preset_slot(player_index, bucket, index, slot)
  if not (bucket and index) then
    return
  end
  local list = M.get_player_cond_presets(player_index, bucket)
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

function M.toggle_preset_lock(player_index, bucket, index)
  if not (bucket and index) then
    return
  end
  local list = M.get_player_cond_presets(player_index, bucket)
  local target = list[index]
  if target then
    target.locked = not target.locked
  end
end

function M.get_bound_preset(player_index, bucket, slot)
  local list = M.get_player_cond_presets(player_index, bucket)
  local field = (slot == "a") and "pin_a" or "pin_b"
  for _, p in ipairs(list) do
    if p[field] and (not p.signal or entity_util.is_valid_signal(p.signal)) then
      return p
    end
  end
  return list[1]
end

function M.resolve_preset_target(preset, entity, etype, state, selected_q)
  local active_cond = state and state.circuit_cond or nil
  local active_sig = active_cond and active_cond.first_signal or nil

  local target_sig = nil
  if preset.signal then
    target_sig = {
      type = preset.signal.type,
      name = preset.signal.name,
      quality = preset.signal.quality,
    }
    if entity_util.QUALITY_CAPABLE_SIG_TYPES[target_sig.type] and not target_sig.quality and entity_util.is_quality_mod_active() then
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
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1" or etype == "logistic-container" then
    local fname, fq = entity_config.find_entity_first_item_filter(entity, etype)
    if fname then
      target_sig = { type = "item", name = fname, quality = fq or selected_q }
    end
  end

  local resolved_val = value_spec.clamp_int32(preset.value)
  local stack_size = nil
  if preset.stacks then
    local stack_item = nil
    if target_sig and target_sig.type == "item" then
      stack_item = target_sig.name
    elseif active_sig and (active_sig.type or "item") == "item" and active_sig.name then
      stack_item = active_sig.name
    else
      stack_item = entity_config.find_entity_first_item_filter(entity, etype)
    end
    stack_size = (stack_item and prototypes.item[stack_item] and prototypes.item[stack_item].stack_size) or 50
    resolved_val = value_spec.clamp_int32(preset.value * stack_size)
  end

  return target_sig, resolved_val, stack_size
end

function M.compute_candidate_preset_params(preset, sig_type, sig_name, selected_q)
  local target_sig
  if preset.signal then
    target_sig = {
      type = preset.signal.type,
      name = preset.signal.name,
      quality = preset.signal.quality,
    }
    if entity_util.QUALITY_CAPABLE_SIG_TYPES[target_sig.type] and not target_sig.quality and entity_util.is_quality_mod_active() then
      target_sig.quality = selected_q
    end
  else
    target_sig = { type = sig_type, name = sig_name }
    if entity_util.QUALITY_CAPABLE_SIG_TYPES[sig_type] and entity_util.is_quality_mod_active() and selected_q then
      target_sig.quality = selected_q
    end
  end

  local resolved_val = value_spec.clamp_int32(preset.value)
  if preset.stacks then
    local stack_item = nil
    if sig_type == "item" and sig_name then
      stack_item = sig_name
    elseif target_sig.type == "item" and target_sig.name then
      stack_item = target_sig.name
    end
    local stack_size = (stack_item and prototypes.item[stack_item] and prototypes.item[stack_item].stack_size) or 50
    resolved_val = value_spec.clamp_int32(preset.value * stack_size)
  end
  return target_sig, resolved_val
end

function M.format_preset_action_text(preset, sig_type, sig_name, selected_q)
  local target_sig, resolved_val = M.compute_candidate_preset_params(preset, sig_type, sig_name, selected_q)
  local val_str
  if preset.stacks then
    local raw_str = value_spec.format_value_spec({ value = preset.value, stacks = true }, true)
    val_str = raw_str .. " (" .. value_spec.format_si_number(resolved_val, true) .. ")"
  else
    val_str = value_spec.format_si_number(resolved_val, true)
  end
  if preset.signal then
    local icon = entity_util.make_signal_richtext(target_sig.type, target_sig.name, target_sig.quality)
    return icon .. " " .. preset.comparator .. " " .. val_str
  end
  return preset.comparator .. " " .. val_str
end

function M.format_cond_preset_caption(preset)
  local val_str = value_spec.format_value_spec({ value = preset.value, stacks = preset.stacks }, false)
  local core
  if preset.signal then
    core = entity_util.make_signal_richtext(preset.signal.type, preset.signal.name, preset.signal.quality) .. preset.comparator .. val_str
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

function M.estimate_chip_width(preset)
  local val_str = value_spec.format_value_spec({ value = preset.value, stacks = preset.stacks }, false)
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

function M.build_cond_preset_tooltip(preset, target_sig, resolved_val)
  local val_text = value_spec.format_value_spec({ value = preset.value, stacks = preset.stacks }, true)
  local sig_for_icon = preset.signal or target_sig
  local base
  if sig_for_icon and sig_for_icon.name then
    local icon = entity_util.make_signal_richtext(sig_for_icon.type, sig_for_icon.name, sig_for_icon.quality)
    if preset.stacks then
      base = {
        "fewer-clicks.tooltip-cond-preset-apply-stacks",
        icon,
        preset.comparator,
        val_text,
        value_spec.format_si_number(resolved_val, true),
      }
    else
      base = {
        "fewer-clicks.tooltip-cond-preset-apply",
        icon,
        preset.comparator,
        value_spec.format_si_number(resolved_val, true),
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

function M.preset_matches_state(preset, state, entity, etype, selected_q)
  if not (state and state.circuit_enabled and state.circuit_cond) then
    return false
  end
  local cond = state.circuit_cond
  if condition_parser.canon_comparator(cond.comparator) ~= preset.comparator then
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
  local _, resolved_val = M.resolve_preset_target(preset, entity, etype, state, selected_q)
  return (cond.constant or 0) == resolved_val
end

return M
