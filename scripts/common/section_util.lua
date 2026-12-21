-- Shared logistic section and slot helpers for requester/buffer chests and constant combinators.

local entity_util = require("scripts.common.entity_util")

local M = {}

--- Return the first active, unnamed manual logistic section on `container`, or nil.
---@param container any
---@return LuaLogisticSection?
function M.find_unnamed_manual_section(container)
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

--- Return or create an active, unnamed manual logistic section on `container`.
---@param container any
---@return LuaLogisticSection?
function M.get_or_create_unnamed_manual_section(container)
  local existing = M.find_unnamed_manual_section(container)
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

--- Return or create a manual logistic section for a logistic container entity.
---@param entity LuaEntity
---@return LuaLogisticSection?
function M.get_or_create_manual_section(entity)
  local ok, secs_obj = pcall(function() return entity.get_logistic_sections() end)
  if not ok then
    return nil
  end
  return M.get_or_create_unnamed_manual_section(secs_obj)
end

--- Return or create a manual section for a constant combinator entity.
---@param entity LuaEntity
---@return LuaLogisticSection?
function M.get_or_create_combinator_section(entity)
  local cb = entity.get_or_create_control_behavior()
  return M.get_or_create_unnamed_manual_section(cb)
end

--- Locate a matching signal slot and the first empty slot index in a section.
---@param sec LuaLogisticSection
---@param sig_type string
---@param sig_name string
---@param quality? string
---@return integer?, LogisticFilter?, integer
function M.find_signal_slot(sec, sig_type, sig_name, quality)
  local target_q = entity_util.QUALITY_CAPABLE_SIG_TYPES[sig_type] and (quality or "normal") or "normal"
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

--- Write a logistic filter slot, moving/updating if Factorio returns an existing slot index.
---@param sec LuaLogisticSection
---@param slot_idx integer
---@param sig_type string
---@param sig_name string
---@param new_min integer
---@param existing_max? integer
---@param quality? string
function M.set_signal_slot(sec, slot_idx, sig_type, sig_name, new_min, existing_max, quality)
  local target_q = entity_util.QUALITY_CAPABLE_SIG_TYPES[sig_type] and (quality or "normal") or "normal"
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

return M
