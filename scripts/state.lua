-- Persistent storage schema initialization and per-player cleanup for Fewer Clicks.

local M = {}

local PLAYER_STORAGE_KEYS = {
  "recent",
  "open_gui_entity",
  "hovered_signal",
  "dirty_textfields",
  "focused_textfield",
  "condition_presets",
  "request_presets",
  "open_cond_snapshots",
  "last_close_commit",
  "entity_quality_state",
  "quality_presets",
  "open_combinator_snapshots",
  "open_station_combinators",
  "open_cond_watch",
  "open_mask_editor",
  "suppress_alt_mode",
}

local LEGACY_PLAYER_KEYS = {
  "condition_constants",
  "combinator_values",
  "selected_quality",
}

--- Initialize all top-level storage tables required by Fewer Clicks.
function M.init()
  for _, key in ipairs(PLAYER_STORAGE_KEYS) do
    storage[key] = storage[key] or {}
  end
  storage.active_station_alerts = storage.active_station_alerts or {}
  storage.mask_presets = storage.mask_presets or {}
end

--- Clear all per-player storage entries and active alerts for `player_index`.
---@param player_index uint
---@return boolean alerts_checked
function M.cleanup_player(player_index)
  for _, key in ipairs(PLAYER_STORAGE_KEYS) do
    if storage[key] then
      storage[key][player_index] = nil
    end
  end
  for _, key in ipairs(LEGACY_PLAYER_KEYS) do
    if storage[key] then
      storage[key][player_index] = nil
    end
  end

  local alerts_checked = false
  if storage.active_station_alerts then
    alerts_checked = true
    for unit_id, entry in pairs(storage.active_station_alerts) do
      if entry.player_index == player_index then
        storage.active_station_alerts[unit_id] = nil
      end
    end
  end
  return alerts_checked
end

return M
