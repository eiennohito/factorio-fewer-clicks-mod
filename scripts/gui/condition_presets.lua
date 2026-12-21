-- Condition preset storage, 3-mode pinning/active/locking invariants, formula evaluation, and chip formatting.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local condition_parser = require("scripts.gui.condition_parser")
local request_expr = require("scripts.gui.request_expr")
local request_presets = require("scripts.gui.request_presets")

local M = {}

local function get_seeded_presets(bucket)
  if bucket == "pump:circuit" then
    return {
      { signal = nil, comparator = ">", value = 0, stacks = false, active = true, pin_a = true, pin_b = false, locked = false },
      { signal = nil, comparator = "<", value = 25000, stacks = false, active = false, pin_a = false, pin_b = true, locked = false },
    }
  end
  if bucket:sub(-9) == ":logistic" then
    return {
      { signal = nil, comparator = "<", value = 1, stacks = true, active = true, pin_a = true, pin_b = false, locked = false },
      { signal = nil, comparator = ">", value = 0, stacks = false, active = false, pin_a = false, pin_b = true, locked = false },
    }
  end
  return {
    { signal = nil, comparator = ">", value = 0, stacks = false, active = true, pin_a = true, pin_b = false, locked = false },
    { signal = nil, comparator = "<", value = 1, stacks = true, active = false, pin_a = false, pin_b = true, locked = false },
  }
end

--- Normalize a raw condition preset table, validating signals and RHS value/formula against `allow_item_vars`.
---@param raw any
---@param allow_item_vars? boolean
---@return table?
function M.normalize_cond_preset(raw, allow_item_vars)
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
  local item_vars_ok = (allow_item_vars ~= false)
  if sig and sig.type == "fluid" then
    item_vars_ok = false
  end

  local expr = nil
  local expr_key = nil
  local stacks = false
  local val = 0

  if type(raw.expr) == "string" and raw.expr:match("%S") then
    local parsed = request_expr.parse(raw.expr)
    if not parsed or parsed.uses_c or parsed.uses_i then
      return nil
    end
    if not item_vars_ok and (parsed.uses_s or parsed.uses_r) then
      return nil
    end
    if request_expr.is_literal_number(parsed) then
      local v = request_expr.eval_signed_int(parsed, {})
      if v == nil then
        return nil
      end
      val = v
    else
      expr = parsed.expr
      expr_key = parsed.key
    end
  else
    stacks = raw.stacks == true
    local num = type(raw.value) == "number" and raw.value or 0
    val = stacks and value_spec.clamp_float_int32(num) or value_spec.clamp_int32(num)
    if not item_vars_ok and stacks then
      stacks = false
      val = value_spec.clamp_int32(num)
    end
  end

  return {
    signal = sig,
    comparator = comp,
    expr = expr,
    expr_key = expr_key,
    value = val,
    stacks = stacks,
    active = raw.active == true,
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
  if na.comparator ~= nb.comparator or not entity_util.signals_equal(na.signal, nb.signal) then
    return false
  end
  if na.expr_key ~= nil or nb.expr_key ~= nil then
    return na.expr_key ~= nil and na.expr_key == nb.expr_key
  end
  return na.stacks == nb.stacks and na.value == nb.value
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
      expr = p.expr,
      expr_key = p.expr_key,
      value = p.value,
      stacks = p.stacks == true,
      active = p.active == true,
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
      if not (list[i].pin_a or list[i].pin_b or list[i].active or list[i].locked) then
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
  local found_active = false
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
    if p.active then
      if not found_active then
        found_active = true
      else
        p.active = false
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
  if not found_active then
    local pick = nil
    for _, p in ipairs(list) do
      if p.pin_a then
        pick = p
        break
      end
    end
    (pick or list[1]).active = true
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

  local allow_item_vars = (bucket ~= "pump:circuit")
  local raw_list = player_tbl[bucket]
  local cleaned = {}
  if raw_list then
    for _, item in ipairs(raw_list) do
      local np = M.normalize_cond_preset(item, allow_item_vars)
      if np then
        local dup = nil
        for _, ex in ipairs(cleaned) do
          if M.cond_presets_equal(ex, np) then
            dup = ex
            break
          end
        end
        if dup then
          dup.active = dup.active or np.active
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

function M.record_cond_preset(player_index, bucket, raw_preset, set_active)
  if not bucket then
    return
  end
  local allow_item_vars = (bucket ~= "pump:circuit")
  local np = M.normalize_cond_preset(raw_preset, allow_item_vars)
  if not np then
    return
  end
  if np.signal and not entity_util.is_valid_signal(np.signal) then
    return
  end
  local list = M.get_player_cond_presets(player_index, bucket)
  local inherited_a = np.pin_a
  local inherited_b = np.pin_b
  local inherited_active = np.active
  local inherited_lock = np.locked
  for i = #list, 1, -1 do
    if M.cond_presets_equal(list[i], np) then
      inherited_a = inherited_a or list[i].pin_a
      inherited_b = inherited_b or list[i].pin_b
      inherited_active = inherited_active or list[i].active
      inherited_lock = inherited_lock or list[i].locked
      table.remove(list, i)
    end
  end
  if set_active == true then
    for _, p in ipairs(list) do
      p.active = false
    end
    np.active = true
  else
    np.active = inherited_active == true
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
  ensure_bucket_invariants(list, bucket)
  return true
end

function M.select_active_preset(player_index, bucket, index)
  if not (bucket and index) then
    return nil
  end
  local list = M.get_player_cond_presets(player_index, bucket)
  local target = list[index]
  if not target then
    return nil
  end
  for i, p in ipairs(list) do
    p.active = (i == index)
  end
  return target
end

function M.get_active_preset(player_index, bucket)
  local list = M.get_player_cond_presets(player_index, bucket)
  for _, p in ipairs(list) do
    if p.active and (not p.signal or entity_util.is_valid_signal(p.signal)) then
      return p
    end
  end
  return list[1]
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

--- Evaluate a condition preset's RHS value against entity/force and optional item name (for `s` / stacks).
--- Returns `nil` when a formula or stack multiplier requires an item signal that is missing.
---@param preset table
---@param entity? LuaEntity
---@param force? LuaForce|string
---@param item_name_for_s? string
---@return integer?, table?, table?
function M.evaluate_preset_rhs(preset, entity, force, item_name_for_s)
  if preset.expr then
    local parsed = request_expr.parse(preset.expr)
    if not parsed then
      return nil, nil, nil
    end
    if parsed.uses_s and not item_name_for_s then
      return nil, parsed, nil
    end
    local s = 1
    if parsed.uses_s and item_name_for_s then
      s = (prototypes.item[item_name_for_s] and prototypes.item[item_name_for_s].stack_size) or 50
    end
    local r = 1
    if parsed.uses_r then
      r = request_presets.get_robot_stack_size(entity, force)
    end
    local ctx = { s = s, r = r, c = 1, i = 1 }
    return request_expr.eval_signed_int(parsed, ctx), parsed, ctx
  end

  if preset.stacks then
    if not item_name_for_s then
      return nil, nil, nil
    end
    local s = (prototypes.item[item_name_for_s] and prototypes.item[item_name_for_s].stack_size) or 50
    return value_spec.clamp_int32(preset.value * s), nil, { s = s }
  end

  return value_spec.clamp_int32(preset.value), nil, nil
end

function M.resolve_preset_target(preset, entity, _etype, state, selected_q, force)
  local active_cond = (state and state.circuit_enabled == true) and state.circuit_cond or nil
  local active_sig = (active_cond and active_cond.first_signal and active_cond.first_signal.name) and active_cond.first_signal or nil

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
  elseif active_sig then
    target_sig = {
      type = active_sig.type or "item",
      name = active_sig.name,
      quality = active_sig.quality,
    }
  end

  local stack_item = nil
  if target_sig and target_sig.type == "item" and target_sig.name then
    stack_item = target_sig.name
  elseif active_sig and (active_sig.type or "item") == "item" and active_sig.name then
    stack_item = active_sig.name
  end

  local resolved_val, parsed, ctx = M.evaluate_preset_rhs(preset, entity, force, stack_item)
  return target_sig, resolved_val, parsed, ctx
end

function M.compute_candidate_preset_params(preset, sig_type, sig_name, selected_q, entity, force)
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

  local stack_item = nil
  if sig_type == "item" and sig_name then
    stack_item = sig_name
  elseif target_sig and target_sig.type == "item" and target_sig.name then
    stack_item = target_sig.name
  end

  local resolved_val, parsed, ctx = M.evaluate_preset_rhs(preset, entity, force, stack_item)
  return target_sig, resolved_val, parsed, ctx
end

--- Format the right-hand side of a condition preset (formula expression or value/stacks string).
---@param preset table
---@param compact? boolean
---@return string
function M.format_preset_rhs(preset, compact)
  if preset.expr then
    return preset.expr
  end
  return value_spec.format_value_spec({ value = preset.value, stacks = preset.stacks }, not compact)
end

function M.format_preset_action_text(preset, sig_type, sig_name, selected_q, entity, force)
  local target_sig, resolved_val = M.compute_candidate_preset_params(preset, sig_type, sig_name, selected_q, entity, force)
  local val_str
  if preset.expr or preset.stacks then
    local raw_str = M.format_preset_rhs(preset, false)
    if resolved_val ~= nil then
      val_str = raw_str .. " (" .. value_spec.format_si_number(resolved_val, true) .. ")"
    else
      val_str = raw_str
    end
  else
    val_str = value_spec.format_si_number(resolved_val or 0, true)
  end
  if preset.signal then
    local icon = entity_util.make_signal_richtext(target_sig.type, target_sig.name, target_sig.quality)
    return icon .. " " .. preset.comparator .. " " .. val_str
  end
  return preset.comparator .. " " .. val_str
end

local function format_core_caption(preset, compact)
  local val_str = M.format_preset_rhs(preset, compact)
  if preset.signal then
    return entity_util.make_signal_richtext(preset.signal.type, preset.signal.name, preset.signal.quality) .. preset.comparator .. val_str
  end
  return preset.comparator .. val_str
end

function M.format_cond_preset_caption(preset)
  local core = format_core_caption(preset, true)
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
  local val_str = M.format_preset_rhs(preset, true)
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

function M.build_cond_preset_tooltip(preset, target_sig, resolved_val, has_selected_sig)
  local base
  if has_selected_sig and target_sig and target_sig.name and resolved_val ~= nil then
    local icon = entity_util.make_signal_richtext(target_sig.type, target_sig.name, target_sig.quality)
    if preset.stacks or preset.expr then
      base = {
        "fewer-clicks.tooltip-cond-preset-apply-stacks",
        icon,
        preset.comparator,
        M.format_preset_rhs(preset, false),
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
      "fewer-clicks.tooltip-cond-preset-select",
      format_core_caption(preset, false),
    }
  end

  local parts = { "", base }
  if preset.active then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-cond-preset-active" }
  end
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

function M.preset_matches_state(preset, state, entity, etype, selected_q, force)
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
  local _, resolved_val = M.resolve_preset_target(preset, entity, etype, state, selected_q, force)
  if resolved_val == nil then
    return false
  end
  return (cond.constant or 0) == resolved_val
end

return M
