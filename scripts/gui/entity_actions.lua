-- Entity mutation actions for Fewer Clicks quick GUI (filters, conditions, chests, combinators, pipette).

local entity_util = require("scripts.common.entity_util")
local section_util = require("scripts.common.section_util")
local context_search = require("scripts.search.context_search")
local packing = require("scripts.search.packing")
local entity_config = require("scripts.gui.entity_config")
local quality_state = require("scripts.gui.quality_state")
local condition_parser = require("scripts.gui.condition_parser")
local condition_presets = require("scripts.gui.condition_presets")
local request_presets = require("scripts.gui.request_presets")

local M = {}

local function unpack_quality_sel(q_sel)
  if type(q_sel) == "table" then
    local filter_any = q_sel.filter_any == true
    if filter_any then
      return nil, nil, q_sel.signal_quality or "normal", true
    end
    return q_sel.filter_quality or "normal", q_sel.filter_comparator or "=", q_sel.signal_quality or "normal", false
  elseif type(q_sel) == "string" and q_sel ~= "" then
    return q_sel, "=", q_sel, false
  end
  return "normal", "=", "normal", false
end

function M.toggle_slot_filter(entity, etype, sig_name, q_sel)
  local fcount = entity.filter_slot_count or 0
  if fcount <= 0 then
    return false
  end

  local q_active = entity_util.is_quality_mod_active()
  local filter_q, filter_comp, signal_q, filter_any = unpack_quality_sel(q_sel)
  local is_storage = (etype == "logistic-container")
  ---@type string?
  local target_q = "normal"
  ---@type string?
  local target_comp = "="
  if is_storage then
    target_q = q_active and signal_q or "normal"
    target_comp = nil
  elseif q_active then
    if filter_any then
      target_q = nil
      target_comp = nil
    else
      target_q = filter_q or "normal"
      target_comp = filter_comp or "="
    end
  end

  local found_idx = nil
  local first_empty = nil
  local remaining = 0
  for i = 1, fcount do
    local ok, raw = pcall(function() return entity.get_filter(i) end)
    if not ok then
      return false
    end
    local fname = entity_util.extract_filter_name(raw)
    if fname then
      local fq = entity_util.extract_filter_quality(raw)
      local fcomp = entity_util.extract_filter_comparator(raw)
      local matches_q = true
      if q_active then
        if is_storage then
          matches_q = ((fq or "normal") == target_q)
        else
          matches_q = (fq == target_q and (target_q == nil or fcomp == target_comp))
        end
      end
      if fname == sig_name and matches_q and not found_idx then
        found_idx = i
      else
        remaining = remaining + 1
      end
    elseif raw ~= nil then
      remaining = remaining + 1
    elseif not first_empty then
      first_empty = i
    end
  end

  if found_idx then
    entity.set_filter(found_idx, nil)
    if etype == "inserter" and remaining == 0 then
      entity.use_filters = false
    end
  else
    local target_slot = first_empty or (fcount == 1 and 1 or nil)
    if target_slot then
      if etype == "inserter" then
        entity.use_filters = true
      end
      if is_storage then
        entity.set_filter(target_slot, { name = sig_name, quality = target_q })
      elseif target_q == nil then
        entity.set_filter(target_slot, { name = sig_name })
      else
        entity.set_filter(target_slot, { name = sig_name, quality = target_q, comparator = target_comp })
      end
    end
  end
  return true
end

--- Toggle a plain quality-only (any-item) filter on comparator-capable ItemFilter entities.
---@param entity LuaEntity?
---@param etype string?
---@param quality string?
---@param comparator string?
---@return boolean
function M.toggle_quality_only_filter(entity, etype, quality, comparator)
  if not (entity and entity.valid and etype and entity_util.is_quality_mod_active()
    and type(quality) == "string" and prototypes.quality and prototypes.quality[quality])
  then
    return false
  end
  local target_comp = entity_util.canon_quality_comparator(comparator) or "="
  if etype == "splitter" or etype == "lane-splitter" then
    local cur_raw = entity.splitter_filter
    if cur_raw ~= nil
      and entity_util.extract_filter_name(cur_raw) == nil
      and entity_util.extract_filter_quality(cur_raw) == quality
      and entity_util.extract_filter_comparator(cur_raw) == target_comp
    then
      entity.splitter_filter = nil
    else
      if entity.splitter_output_priority == "none" then
        entity.splitter_output_priority = "left"
      end
      entity.splitter_filter = { quality = quality, comparator = target_comp }
    end
    return true
  end
  if (etype == "inserter" or etype == "loader" or etype == "loader-1x1")
    and (entity.filter_slot_count or 0) > 0
  then
    local fcount = entity.filter_slot_count or 0
    local found_idx = nil
    local first_empty = nil
    local remaining = 0
    for i = 1, fcount do
      local ok, raw = pcall(function() return entity.get_filter(i) end)
      if not ok then
        return false
      end
      if raw ~= nil then
        if entity_util.extract_filter_name(raw) == nil
          and entity_util.extract_filter_quality(raw) == quality
          and entity_util.extract_filter_comparator(raw) == target_comp
          and not found_idx
        then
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
    else
      local target_slot = first_empty or (fcount == 1 and 1 or nil)
      if target_slot then
        if etype == "inserter" then
          entity.use_filters = true
        end
        entity.set_filter(target_slot, { quality = quality, comparator = target_comp })
      end
    end
    return true
  end
  return false
end

function M.set_entity_condition(entity, mapping, cond_target, sig_type, sig_name, comparator, constant, quality)
  local cb = entity.get_or_create_control_behavior()
  if not (cb and cb.valid) then
    return false
  end
  local sig = nil
  if sig_name and sig_name ~= "" then
    local stype = sig_type or "item"
    sig = { type = stype, name = sig_name }
    if entity_util.QUALITY_CAPABLE_SIG_TYPES[stype] and entity_util.is_quality_mod_active() and quality then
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

local function clear_circuit_condition(cb)
  if not pcall(function() cb.circuit_condition = nil end) then
    pcall(function() cb.circuit_condition = {} end)
  end
end

function M.clear_entity_condition(entity, mapping, cond_target)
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
      clear_circuit_condition(cb)
    end
  end)
end

function M.has_selected_condition_signal(state)
  return state ~= nil
    and state.is_connected == true
    and state.circuit_enabled == true
    and state.circuit_cond ~= nil
    and state.circuit_cond.first_signal ~= nil
    and state.circuit_cond.first_signal.name ~= nil
end

local function has_active_on_off_signal(on_off, target)
  if target == "logistic" then
    return on_off.logistic_enabled == true
      and on_off.logistic_cond ~= nil
      and on_off.logistic_cond.first_signal ~= nil
      and on_off.logistic_cond.first_signal.name ~= nil
  end
  return on_off.circuit_enabled == true
    and on_off.circuit_cond ~= nil
    and on_off.circuit_cond.first_signal ~= nil
    and on_off.circuit_cond.first_signal.name ~= nil
end

function M.resolve_candidate_preset_action(player, entity, mapping, cond_target, sig_type, sig_name, selected_q, preset)
  local force = player and player.force or nil
  local target_sig, resolved_val = condition_presets.compute_candidate_preset_params(preset, sig_type, sig_name, selected_q, entity, force)
  if not cond_target or resolved_val == nil or not (target_sig and target_sig.name) then
    return false
  end
  return M.set_entity_condition(
    entity,
    mapping,
    cond_target,
    target_sig.type,
    target_sig.name,
    preset.comparator,
    resolved_val,
    target_sig.quality
  )
end

function M.copy_signal_to_condition(entity, mapping, cond_target, sig_type, sig_name, selected_q)
  local on_off = entity_config.read_on_off_state(entity, mapping)
  local existing = (cond_target == "logistic") and on_off.logistic_cond or on_off.circuit_cond
  local comp = (existing and existing.comparator) or "<"
  local const = (existing and existing.constant) or 0
  return M.set_entity_condition(entity, mapping, cond_target, sig_type, sig_name, comp, const, selected_q)
end

function M.read_condition_snapshot(entity, etype, mapping, selected_q)
  local state = entity_config.get_active_state(entity, etype, mapping, selected_q)
  local cond = state.circuit_cond
  local sig = cond and cond.first_signal or nil
  return {
    unit_number = entity.unit_number,
    cond_target = state.cond_target,
    enabled = state.circuit_enabled == true,
    sig_type = sig and (sig.type or "item") or nil,
    sig_name = sig and sig.name or nil,
    sig_quality = sig and sig.quality or nil,
    comparator = cond and condition_parser.canon_comparator(cond.comparator) or nil,
    constant = (cond and cond.constant) or 0,
  }
end

function M.update_open_cond_snapshot(player, entity, etype, mapping)
  storage.open_cond_snapshots = storage.open_cond_snapshots or {}
  if entity_config.supports_condition_ui(etype, mapping) then
    local q_sel = quality_state.get_entity_selection(player, entity, etype, mapping)
    storage.open_cond_snapshots[player.index] = M.read_condition_snapshot(
      entity, etype, mapping, q_sel
    )
  else
    storage.open_cond_snapshots[player.index] = nil
  end
end

function M.capture_raw_condition_state(entity, mapping, cond_target)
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

function M.restore_raw_condition_state(rec)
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
      if rec.prev_cond == nil then
        clear_circuit_condition(cb)
      else
        cb.circuit_condition = rec.prev_cond
      end
    end
  end)
end

function M.apply_cond_preset_to_entity(player, entity, etype, mapping, preset, allow_explicit_signal_on_empty)
  local q_sel = quality_state.get_entity_selection(player, entity, etype, mapping)
  local selected_q = q_sel.signal_quality
  local state = entity_config.get_active_state(entity, etype, mapping, q_sel)
  if not (state.is_connected and state.cond_target) then
    return false
  end
  local has_sig = M.has_selected_condition_signal(state)
  if not has_sig and not (allow_explicit_signal_on_empty and preset.signal ~= nil) then
    return false
  end
  local target_sig, resolved_val = condition_presets.resolve_preset_target(preset, entity, etype, state, selected_q, player.force)
  if not (target_sig and target_sig.name and resolved_val ~= nil) then
    return false
  end
  local ok = M.set_entity_condition(
    entity,
    mapping,
    state.cond_target,
    target_sig.type,
    target_sig.name,
    preset.comparator,
    resolved_val,
    target_sig.quality
  )
  M.update_open_cond_snapshot(player, entity, etype, mapping)
  return ok
end

local function pick_condition_only(player, entity, etype, mapping, sig_type, sig_name, selected_q, is_left, is_right, event)
  local on_off = entity_config.read_on_off_state(entity, mapping)
  local target = on_off.cond_target
  if not (on_off.is_connected and target) then
    return
  end
  local bucket = entity_config.get_preset_bucket(etype, target)
  if event.control and is_right then
    M.clear_entity_condition(entity, mapping, target)
  elseif is_left then
    local preset = event.shift
      and condition_presets.get_bound_preset(player.index, bucket, "a")
      or condition_presets.get_active_preset(player.index, bucket)
    M.resolve_candidate_preset_action(player, entity, mapping, target, sig_type, sig_name, selected_q, preset)
  elseif is_right then
    if event.shift then
      local preset = condition_presets.get_bound_preset(player.index, bucket, "b")
      M.resolve_candidate_preset_action(player, entity, mapping, target, sig_type, sig_name, selected_q, preset)
    elseif has_active_on_off_signal(on_off, target) then
      M.copy_signal_to_condition(entity, mapping, target, sig_type, sig_name, selected_q)
    else
      local preset = condition_presets.get_active_preset(player.index, bucket)
      M.resolve_candidate_preset_action(player, entity, mapping, target, sig_type, sig_name, selected_q, preset)
    end
  end
end

local function pick_filter_and_condition(player, entity, etype, mapping, sig_name, q_sel, is_left, is_right, event)
  local on_off = entity_config.read_on_off_state(entity, mapping)
  local target = on_off.cond_target
  local selected_q = q_sel.signal_quality
  if is_left and not event.shift and not event.control then
    M.toggle_slot_filter(entity, etype, sig_name, q_sel)
  elseif on_off.is_connected and target then
    local bucket = entity_config.get_preset_bucket(etype, target)
    if event.control and is_right then
      M.clear_entity_condition(entity, mapping, target)
    elseif event.shift and is_left then
      local preset = condition_presets.get_bound_preset(player.index, bucket, "a")
      M.resolve_candidate_preset_action(player, entity, mapping, target, "item", sig_name, selected_q, preset)
    elseif is_right then
      if event.shift then
        local preset = condition_presets.get_bound_preset(player.index, bucket, "b")
        M.resolve_candidate_preset_action(player, entity, mapping, target, "item", sig_name, selected_q, preset)
      elseif not event.control then
        if has_active_on_off_signal(on_off, target) then
          M.copy_signal_to_condition(entity, mapping, target, "item", sig_name, selected_q)
        else
          local preset = condition_presets.get_active_preset(player.index, bucket)
          M.resolve_candidate_preset_action(player, entity, mapping, target, "item", sig_name, selected_q, preset)
        end
      end
    end
  end
end

local function pick_pump(player, entity, mapping, sig_name, selected_q, is_left, is_right, event)
  local on_off = entity_config.read_on_off_state(entity, mapping)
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
      M.clear_entity_condition(entity, mapping, "circuit")
    elseif is_left then
      if not event.shift and do_filter and (entity.fluids_count or 0) >= 1 then
        pcall(function() entity.set_fluid_filter(1, sig_name) end)
      end
      local preset = event.shift
        and condition_presets.get_bound_preset(player.index, "pump:circuit", "a")
        or condition_presets.get_active_preset(player.index, "pump:circuit")
      M.resolve_candidate_preset_action(player, entity, mapping, "circuit", "fluid", sig_name, selected_q, preset)
    elseif is_right then
      local preset = event.shift
        and condition_presets.get_bound_preset(player.index, "pump:circuit", "b")
        or condition_presets.get_active_preset(player.index, "pump:circuit")
      M.resolve_candidate_preset_action(player, entity, mapping, "circuit", "fluid", sig_name, selected_q, preset)
    end
  end
end

local function pick_splitter(entity, sig_name, q_sel, is_left)
  if not is_left then
    return
  end
  local q_active = entity_util.is_quality_mod_active()
  local filter_q, filter_comp, _, filter_any = unpack_quality_sel(q_sel)
  ---@type string?
  local target_q = "normal"
  ---@type string?
  local target_comp = "="
  if q_active then
    if filter_any then
      target_q = nil
      target_comp = nil
    else
      target_q = filter_q or "normal"
      target_comp = filter_comp or "="
    end
  end
  local cur_raw = entity.splitter_filter
  local cur_name = entity_util.extract_filter_name(cur_raw)
  local cur_q = entity_util.extract_filter_quality(cur_raw)
  local cur_comp = entity_util.extract_filter_comparator(cur_raw)
  if cur_name == sig_name and (not q_active or (cur_q == target_q and (target_q == nil or cur_comp == target_comp))) then
    entity.splitter_filter = nil
  else
    if entity.splitter_output_priority == "none" then
      entity.splitter_output_priority = "left"
    end
    if target_q == nil then
      entity.splitter_filter = { name = sig_name }
    else
      entity.splitter_filter = { name = sig_name, quality = target_q, comparator = target_comp }
    end
  end
end

local function set_chest_slot(sec, sig_name, qty, selected_q)
  local match_idx, match_flt, next_empty = section_util.find_signal_slot(sec, "item", sig_name, selected_q)
  local existing_max = match_flt and match_flt.max or nil
  if existing_max ~= nil and existing_max < qty then
    existing_max = nil
  end
  section_util.set_signal_slot(sec, match_idx or next_empty, "item", sig_name, qty, existing_max, selected_q)
end

local function pick_logistic_container(player, entity, sig_name, selected_q, is_left, is_right, event)
  local sec = section_util.get_or_create_manual_section(entity)
  if not sec then
    return
  end
  if event.control and is_right then
    local match_idx = section_util.find_signal_slot(sec, "item", sig_name, selected_q)
    if match_idx then
      pcall(function() sec.clear_slot(match_idx) end)
    end
  elseif is_left then
    local robot_stack = request_presets.get_robot_stack_size(entity, player.force)
    local preset = event.shift
      and request_presets.get_bound_preset(player.index, "a", request_presets.DEFAULT_BUCKET)
      or request_presets.get_active_preset(player.index, request_presets.DEFAULT_BUCKET)
    local qty = request_presets.eval_for_item(preset, entity, player.force, sig_name, robot_stack)
    if qty then
      if not event.shift then
        local match_idx, match_flt = section_util.find_signal_slot(sec, "item", sig_name, selected_q)
        if match_idx and match_flt and match_flt.min == qty then
          pcall(function() sec.clear_slot(match_idx) end)
        else
          set_chest_slot(sec, sig_name, qty, selected_q)
        end
      else
        set_chest_slot(sec, sig_name, qty, selected_q)
      end
    end
  elseif is_right then
    local radius = player.mod_settings["fewer-clicks-search-radius"].value --[[@as number]]
    local recipe = context_search.find_recipe_for_item(entity, player.force, sig_name, radius)
    if not recipe then
      local proto = prototypes.item[sig_name]
      local label = proto and proto.localised_name or sig_name
      player.create_local_flying_text({
        text = { "fewer-clicks.no-recipe-found", label },
        create_at_cursor = true,
      })
    else
      local robot_stack = request_presets.get_robot_stack_size(entity, player.force)
      local preset = event.shift
        and request_presets.get_bound_preset(player.index, "b", request_presets.DEFAULT_BUCKET)
        or request_presets.get_active_preset(player.index, request_presets.DEFAULT_BUCKET)
      for _, ing in ipairs(recipe.ingredients) do
        if ing.type == "item" and prototypes.item[ing.name] then
          local qty = request_presets.eval_for_ingredient(preset, ing, recipe, robot_stack)
          if qty then
            set_chest_slot(sec, ing.name, qty, selected_q)
            context_search.record_recent(storage, player.index, "item", ing.name)
          end
        end
      end
    end
  end
end

local function pick_constant_combinator(player, entity, sig_type, sig_name, selected_q, is_left, is_right, event)
  local sec = section_util.get_or_create_combinator_section(entity)
  if not sec then
    return
  end
  if event.control and is_right then
    local match_idx = section_util.find_signal_slot(sec, sig_type, sig_name, selected_q)
    if match_idx then
      pcall(function() sec.clear_slot(match_idx) end)
    end
  elseif is_left then
    local bucket = request_presets.combinator_bucket_for_sig(sig_type)
    local robot_stack = (sig_type == "item") and request_presets.get_robot_stack_size(entity, player.force) or 1
    local preset = event.shift
      and request_presets.get_bound_preset(player.index, "a", bucket)
      or request_presets.get_active_preset(player.index, bucket)
    local val = request_presets.eval_for_combinator_signal(preset, entity, player.force, sig_type, sig_name, robot_stack)
    if val ~= nil then
      local match_idx, match_flt, next_empty = section_util.find_signal_slot(sec, sig_type, sig_name, selected_q)
      if not event.shift and match_idx and match_flt and (match_flt.min or 0) == val then
        pcall(function() sec.clear_slot(match_idx) end)
      else
        section_util.set_signal_slot(sec, match_idx or next_empty, sig_type, sig_name, val, nil, selected_q)
      end
    end
  elseif is_right then
    if sig_type == "virtual" then
      return
    end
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
      local robot_stack = request_presets.get_robot_stack_size(entity, player.force)
      for _, ing in ipairs(recipe.ingredients) do
        if (ing.type == "item" or ing.type == "fluid") and prototypes[ing.type] and prototypes[ing.type][ing.name] then
          local bucket = request_presets.combinator_bucket_for_sig(ing.type)
          local preset = event.shift
            and request_presets.get_bound_preset(player.index, "b", bucket)
            or request_presets.get_active_preset(player.index, bucket)
          local val = request_presets.eval_for_combinator_ingredient(preset, ing, recipe, robot_stack)
          if val ~= nil then
            local midx, _, nempty = section_util.find_signal_slot(sec, ing.type, ing.name, selected_q)
            section_util.set_signal_slot(sec, midx or nempty, ing.type, ing.name, val, nil, selected_q)
          end
          context_search.record_recent(storage, player.index, ing.type, ing.name)
        end
      end
    end
  end
end

local function pick_arithmetic_combinator(entity, sig_type, sig_name, selected_q, is_left, is_right, event)
  local cb = entity.get_or_create_control_behavior()
  if not (cb and cb.valid) then
    return
  end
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
  if sig_type == "item" and entity_util.is_quality_mod_active() and selected_q then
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

local function pick_decider_combinator(entity, sig_type, sig_name, selected_q, is_left, is_right, event)
  local cb = entity.get_or_create_control_behavior()
  if not (cb and cb.valid) then
    return
  end
  local cur = cb.parameters or {}
  local sig = { type = sig_type, name = sig_name }
  if sig_type == "item" and entity_util.is_quality_mod_active() and selected_q then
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

--- Dispatch a candidate icon click to the appropriate entity mutation handler.
---@param player LuaPlayer
---@param entity LuaEntity
---@param etype string
---@param mapping table
---@param tags table
---@param event EventData.on_gui_click
function M.handle_pick(player, entity, etype, mapping, tags, event)
  local sig_type = tags.sig_type
  local sig_name = tags.sig_name
  if event.alt then
    local comp = packing.get_unlocked_complementary(sig_type, sig_name, player.force)
    if comp then
      sig_type = comp.type
      sig_name = comp.name
    end
  end
  local q_sel = quality_state.get_entity_selection(player, entity, etype, mapping)
  local selected_q = q_sel.signal_quality
  local is_left = event.button == defines.mouse_button_type.left
  local is_right = event.button == defines.mouse_button_type.right

  if (mapping and mapping.generic)
    or ((etype == "inserter" or etype == "loader" or etype == "loader-1x1") and (entity.filter_slot_count or 0) <= 0)
    or (sig_type == "virtual" and entity_config.supports_condition_ui(etype, mapping))
  then
    pick_condition_only(player, entity, etype, mapping, sig_type, sig_name, selected_q, is_left, is_right, event)
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1"
    or (etype == "logistic-container" and mapping and mapping.logistic_mode == "storage")
  then
    pick_filter_and_condition(player, entity, etype, mapping, sig_name, q_sel, is_left, is_right, event)
  elseif etype == "pump" then
    pick_pump(player, entity, mapping, sig_name, selected_q, is_left, is_right, event)
  elseif etype == "splitter" or etype == "lane-splitter" then
    pick_splitter(entity, sig_name, q_sel, is_left)
  elseif etype == "logistic-container" and mapping and mapping.has_requests then
    pick_logistic_container(player, entity, sig_name, selected_q, is_left, is_right, event)
  elseif etype == "constant-combinator" then
    pick_constant_combinator(player, entity, sig_type, sig_name, selected_q, is_left, is_right, event)
  elseif etype == "arithmetic-combinator" then
    pick_arithmetic_combinator(entity, sig_type, sig_name, selected_q, is_left, is_right, event)
  elseif etype == "decider-combinator" then
    pick_decider_combinator(entity, sig_type, sig_name, selected_q, is_left, is_right, event)
  end

  context_search.record_recent(storage, player.index, sig_type, sig_name)
end

--- Add missing nearby crafting-block ingredients to a constant combinator.
---@param player LuaPlayer
---@param entity LuaEntity
---@param include_intermediates boolean
---@param preset_mode "active"|"a"|"b"
function M.add_block_ingredients(player, entity, include_intermediates, preset_mode)
  local q_sel = quality_state.get_entity_selection(player, entity, "constant-combinator", nil)
  local selected_q = q_sel.signal_quality
  local radius = player.mod_settings["fewer-clicks-search-radius"].value --[[@as number]]
  local net_ing, all_ing = context_search.find_nearby_block_ingredients(entity, radius)
  local list = include_intermediates and all_ing or net_ing
  local sec = section_util.get_or_create_combinator_section(entity)
  if not (sec and list) then
    return
  end
  local robot_stack = request_presets.get_robot_stack_size(entity, player.force)
  for _, entry in ipairs(list) do
    local bucket = request_presets.combinator_bucket_for_sig(entry.type)
    local preset
    if preset_mode == "a" then
      preset = request_presets.get_bound_preset(player.index, "a", bucket)
    elseif preset_mode == "b" then
      preset = request_presets.get_bound_preset(player.index, "b", bucket)
    else
      preset = request_presets.get_active_preset(player.index, bucket)
    end
    local target_val = request_presets.eval_for_combinator_signal(preset, entity, player.force, entry.type, entry.name, robot_stack)
    if target_val ~= nil then
      local match_idx, match_flt, next_empty = section_util.find_signal_slot(sec, entry.type, entry.name, selected_q)
      if not match_idx or (target_val ~= 0 and match_flt and (match_flt.min or 0) == 0) then
        section_util.set_signal_slot(sec, match_idx or next_empty, entry.type, entry.name, target_val, nil, selected_q)
      end
    end
    context_search.record_recent(storage, player.index, entry.type, entry.name)
  end
end

--- Clear or replace a non-requestable signal in a constant combinator manual section.
---@param entity LuaEntity
---@param sec_index integer
---@param slot_index integer
---@param replacement? { type: string, name: string }
---@param clear_only? boolean
---@return boolean
function M.fix_non_requestable_signal(entity, sec_index, slot_index, replacement, clear_only)
  local cb = entity.get_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
  if not (cb and cb.valid) then
    return false
  end
  local sec = cb.get_section(sec_index)
  if not (sec and sec.valid and sec.is_manual) then
    return false
  end
  if clear_only or not replacement then
    pcall(function() sec.clear_slot(slot_index) end)
    return true
  end
  local cur = sec.get_slot(slot_index)
  local cur_min = (cur and cur.min) or 0
  local cur_max = (cur and cur.max) or nil
  local cur_q = (cur and cur.value and entity_util.extract_filter_quality(cur.value)) or "normal"
  local target_q = (replacement.type == "item") and cur_q or "normal"
  pcall(function() sec.clear_slot(slot_index) end)
  section_util.set_signal_slot(sec, slot_index, replacement.type, replacement.name, cur_min, cur_max, target_q)
  return true
end

--- Pipette the currently hovered candidate signal into the player's cursor.
---@param player LuaPlayer
---@param hovered table
---@param entity? LuaEntity
function M.pipette_hovered(player, hovered, entity)
  local proto = prototypes[hovered.type] and prototypes[hovered.type][hovered.name]
  if not proto then
    return
  end

  if hovered.type == "fluid" then
    pcall(function() player.pipette(proto, nil, true) end)
  elseif hovered.type == "item" then
    local target_ent = entity or (storage.open_gui_entity and storage.open_gui_entity[player.index]) or nil
    local q_sel = quality_state.get_entity_selection(player, target_ent, target_ent and entity_util.effective_type(target_ent) or nil, nil)
    local q = q_sel.signal_quality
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
