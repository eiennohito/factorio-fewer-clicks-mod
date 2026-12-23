-- Per-entity LRU quality UI state, comparator support, and explicit quality presets.

local entity_util = require("scripts.common.entity_util")

local M = {}

M.MAX_ENTITY_HISTORY = 100
M.MAX_QUALITY_PRESETS = 12
M.COMPARATORS = { "=", "<", "≤", ">", "≥", "≠" }

local CLICK_ACTIONS = {
  quality_toggle_expand = true,
  quality_set_comparator = true,
  quality_set_tier = true,
  quality_select_preset = true,
  quality_save_preset = true,
}

--- Return true when `entity` uses an ItemFilter supporting quality = nil and comparators.
---@param entity? LuaEntity
---@param etype? string
---@param mapping? table
---@return boolean
function M.supports_quality_comparator(entity, etype, mapping)
  if not (entity and entity.valid and etype) then
    return false
  end
  if etype == "splitter" or etype == "lane-splitter" then
    return true
  end
  if (etype == "inserter" or etype == "loader" or etype == "loader-1x1")
    and (entity.filter_slot_count or 0) > 0
  then
    return true
  end
  return false
end

local function ensure_player_history(player_index)
  storage.entity_quality_state = storage.entity_quality_state or {}
  local hist = storage.entity_quality_state[player_index]
  if not hist then
    hist = { seq = 0, entries = {} }
    storage.entity_quality_state[player_index] = hist
  else
    hist.seq = hist.seq or 0
    hist.entries = hist.entries or {}
  end
  return hist
end

--- Return the cached quality state entry for `(player_index, entity)`, if any.
---@param player_index uint
---@param entity? LuaEntity
---@return table?
function M.get_entity_entry(player_index, entity)
  if not (entity and entity.valid and entity.unit_number) then
    return nil
  end
  local hist = storage.entity_quality_state and storage.entity_quality_state[player_index]
  if not (hist and hist.entries) then
    return nil
  end
  return hist.entries[entity.unit_number]
end

local function evict_oldest_if_needed(hist)
  local count = 0
  local oldest_id = nil
  local oldest_seq = nil
  for uid, rec in pairs(hist.entries) do
    count = count + 1
    local s = rec.seq or 0
    if oldest_seq == nil or s < oldest_seq then
      oldest_seq = s
      oldest_id = uid
    end
  end
  while count > M.MAX_ENTITY_HISTORY and oldest_id ~= nil do
    hist.entries[oldest_id] = nil
    count = count - 1
    if count <= M.MAX_ENTITY_HISTORY then
      break
    end
    oldest_id = nil
    oldest_seq = nil
    for uid, rec in pairs(hist.entries) do
      local s = rec.seq or 0
      if oldest_seq == nil or s < oldest_seq then
        oldest_seq = s
        oldest_id = uid
      end
    end
  end
end

local function touch_entity_entry(player_index, entity, updater)
  if not (entity and entity.valid and entity.unit_number) then
    return nil
  end
  local hist = ensure_player_history(player_index)
  local uid = entity.unit_number
  local entry = hist.entries[uid]
  if not entry then
    entry = {}
    hist.entries[uid] = entry
  end
  updater(entry)
  hist.seq = hist.seq + 1
  entry.seq = hist.seq
  evict_oldest_if_needed(hist)
  return entry
end

--- Compute the effective quality selection and expansion state for `entity`.
---@param player LuaPlayer?
---@param entity LuaEntity?
---@param etype string?
---@param mapping table?
---@param has_nearby_quality? boolean
---@return table
function M.get_entity_selection(player, entity, etype, mapping, has_nearby_quality)
  if not entity_util.is_quality_mod_active() then
    return {
      quality = nil,
      comparator = "=",
      filter_quality = nil,
      filter_comparator = nil,
      signal_quality = "normal",
      expanded = false,
      in_history = false,
      supports_comparator = false,
    }
  end

  local player_index = player and player.valid and player.index or nil
  local force = player and player.valid and player.force or nil
  local entry = player_index and M.get_entity_entry(player_index, entity) or nil

  local q = entry and entry.quality or nil
  if q ~= nil then
    if not (prototypes.quality and prototypes.quality[q]) then
      q = nil
    elseif force and force.valid and not force.is_quality_unlocked(q) then
      q = nil
    end
  end

  local supports_comp = (entity and etype) and M.supports_quality_comparator(entity, etype, mapping) or false
  local raw_comp = (entry and entity_util.canon_quality_comparator(entry.comparator)) or "="
  local comp = supports_comp and raw_comp or "="

  local expanded
  if entry ~= nil and entry.expanded ~= nil then
    expanded = entry.expanded == true
  elseif entry ~= nil and q ~= nil then
    expanded = true
  else
    expanded = has_nearby_quality == true
  end

  return {
    quality = q,
    comparator = comp,
    filter_quality = q,
    filter_comparator = q and comp or nil,
    signal_quality = q or "normal",
    expanded = expanded,
    in_history = entry ~= nil,
    supports_comparator = supports_comp,
  }
end

--- Return visible saved quality presets for `player`.
---@param player LuaPlayer?
---@param supports_comparator boolean
---@return { index: integer, quality: string, comparator: string }[]
function M.get_presets(player, supports_comparator)
  if not (player and player.valid and entity_util.is_quality_mod_active()) then
    return {}
  end
  local list = storage.quality_presets and storage.quality_presets[player.index]
  if not list then
    return {}
  end
  local force = player.force
  local out = {}
  for i, p in ipairs(list) do
    local q = p and p.quality
    local comp = entity_util.canon_quality_comparator(p and p.comparator) or "="
    if q and prototypes.quality and prototypes.quality[q]
      and (not (force and force.valid) or force.is_quality_unlocked(q))
      and (supports_comparator or comp == "=")
    then
      out[#out + 1] = {
        index = i,
        quality = q,
        comparator = comp,
      }
    end
  end
  return out
end

--- Explicitly save the entity's current quality selection as a preset.
---@param player LuaPlayer
---@param entity LuaEntity
---@param etype string
---@param mapping table?
---@return boolean
function M.save_current_preset(player, entity, etype, mapping)
  local sel = M.get_entity_selection(player, entity, etype, mapping)
  if not sel.quality then
    return false
  end
  local comp = sel.supports_comparator and sel.comparator or "="
  storage.quality_presets = storage.quality_presets or {}
  local list = storage.quality_presets[player.index]
  if not list then
    list = {}
    storage.quality_presets[player.index] = list
  end
  for _, existing in ipairs(list) do
    local ec = entity_util.canon_quality_comparator(existing.comparator) or "="
    if existing.quality == sel.quality and ec == comp then
      return false
    end
  end
  list[#list + 1] = { quality = sel.quality, comparator = comp }
  while #list > M.MAX_QUALITY_PRESETS do
    table.remove(list, 1)
  end
  return true
end

--- Remove the saved quality preset at `index`.
---@param player_index uint
---@param index? integer
---@return boolean
function M.remove_preset(player_index, index)
  local list = storage.quality_presets and storage.quality_presets[player_index]
  if not (list and index and list[index]) then
    return false
  end
  table.remove(list, index)
  return true
end

--- Return true when `action` belongs to the quality panel section.
---@param action? string
---@return boolean
function M.handles_click_action(action)
  return action ~= nil and CLICK_ACTIONS[action] == true
end

--- Handle a click on any element inside the collapsible quality section.
---@param player LuaPlayer
---@param entity LuaEntity
---@param etype string
---@param mapping table
---@param action string
---@param tags table
---@param event EventData.on_gui_click
function M.on_gui_click(player, entity, etype, mapping, action, tags, event)
  if action == "quality_toggle_expand" then
    touch_entity_entry(player.index, entity, function(entry)
      entry.expanded = not (tags.was_expanded == true)
    end)
  elseif action == "quality_set_comparator" then
    local comp = entity_util.canon_quality_comparator(tags.comparator) or "="
    touch_entity_entry(player.index, entity, function(entry)
      entry.comparator = comp
      entry.expanded = true
    end)
  elseif action == "quality_set_tier" then
    local q = tags.quality --[[@as string?]]
    if q and prototypes.quality and prototypes.quality[q] then
      touch_entity_entry(player.index, entity, function(entry)
        if entry.quality == q then
          entry.quality = nil
        else
          entry.quality = q
        end
        entry.expanded = true
      end)
    end
  elseif action == "quality_select_preset" then
    local idx = tags.index --[[@as integer?]]
    if event.control and event.button == defines.mouse_button_type.right then
      M.remove_preset(player.index, idx)
    elseif event.button == defines.mouse_button_type.left then
      local list = storage.quality_presets and storage.quality_presets[player.index]
      local p = list and idx and list[idx] or nil
      if p and p.quality and prototypes.quality and prototypes.quality[p.quality] then
        local comp = entity_util.canon_quality_comparator(p.comparator) or "="
        touch_entity_entry(player.index, entity, function(entry)
          local cur_comp = entity_util.canon_quality_comparator(entry.comparator) or "="
          if entry.quality == p.quality and cur_comp == comp then
            entry.quality = nil
          else
            entry.quality = p.quality
            entry.comparator = comp
          end
          entry.expanded = true
        end)
      end
    end
  elseif action == "quality_save_preset" then
    M.save_current_preset(player, entity, etype, mapping)
  end
end

return M
