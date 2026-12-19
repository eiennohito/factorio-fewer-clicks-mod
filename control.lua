-- Runtime entry point for Fewer Clicks.

local context_search = require("scripts.context_search")
local quick_gui = require("scripts.quick_gui")
local station_check = require("scripts.station_check")

local function init_storage()
  storage.recent = storage.recent or {}
  storage.open_gui_entity = storage.open_gui_entity or {}
  storage.hovered_signal = storage.hovered_signal or {}
  storage.dirty_textfields = storage.dirty_textfields or {}
  storage.focused_textfield = storage.focused_textfield or {}
  storage.combinator_values = storage.combinator_values or {}
  storage.condition_presets = storage.condition_presets or {}
  storage.open_cond_snapshots = storage.open_cond_snapshots or {}
  storage.last_close_commit = storage.last_close_commit or {}
  storage.selected_quality = storage.selected_quality or {}
  storage.open_combinator_snapshots = storage.open_combinator_snapshots or {}
  storage.open_station_combinators = storage.open_station_combinators or {}
  storage.open_cond_watch = storage.open_cond_watch or {}
  storage.active_station_alerts = storage.active_station_alerts or {}
end

script.on_init(function()
  init_storage()
  station_check.sync_tick_handler()
  quick_gui.sync_tick_handler()
end)

script.on_configuration_changed(function()
  init_storage()
  station_check.sync_tick_handler()
  quick_gui.sync_tick_handler()
end)

script.on_load(function()
  -- Never mutate storage here; only restore conditional tick handlers.
  station_check.sync_tick_handler()
  quick_gui.sync_tick_handler()
end)

script.on_event(defines.events.on_gui_opened, ---@param event EventData.on_gui_opened
function(event)
  quick_gui.on_gui_opened(event)
  station_check.on_gui_opened(event)
end)

script.on_event(defines.events.on_gui_closed, ---@param event EventData.on_gui_closed
function(event)
  quick_gui.on_gui_closed(event)
  station_check.on_gui_closed(event)
end)

script.on_event(defines.events.on_gui_click, ---@param event EventData.on_gui_click
function(event)
  quick_gui.on_gui_click(event)
end)

script.on_event(defines.events.on_gui_text_changed, ---@param event EventData.on_gui_text_changed
function(event)
  quick_gui.on_gui_text_changed(event)
end)

script.on_event(defines.events.on_gui_confirmed, ---@param event EventData.on_gui_confirmed
function(event)
  quick_gui.on_gui_confirmed(event)
end)

script.on_event(defines.events.on_gui_hover, ---@param event EventData.on_gui_hover
function(event)
  quick_gui.on_gui_hover(event)
end)

script.on_event(defines.events.on_gui_leave, ---@param event EventData.on_gui_leave
function(event)
  quick_gui.on_gui_leave(event)
end)

script.on_event(defines.events.on_entity_logistic_slot_changed, ---@param event EventData.on_entity_logistic_slot_changed
function(event)
  quick_gui.on_entity_logistic_slot_changed(event)
end)

script.on_event("fewer-clicks-pipette", ---@param event CustomInputEvent
function(event)
  quick_gui.on_pipette(event)
end)

script.on_event("fewer-clicks-confirm-gui", ---@param event CustomInputEvent
function(event)
  quick_gui.on_confirm_gui(event)
end)

script.on_event("fewer-clicks-cancel-gui", ---@param event CustomInputEvent
function(event)
  quick_gui.on_cancel_gui(event)
end)

script.on_event(defines.events.on_player_removed, ---@param event EventData.on_player_removed
function(event)
  local idx = event.player_index
  if storage.recent then
    storage.recent[idx] = nil
  end
  if storage.open_gui_entity then
    storage.open_gui_entity[idx] = nil
  end
  if storage.hovered_signal then
    storage.hovered_signal[idx] = nil
  end
  if storage.dirty_textfields then
    storage.dirty_textfields[idx] = nil
  end
  if storage.focused_textfield then
    storage.focused_textfield[idx] = nil
  end
  if storage.combinator_values then
    storage.combinator_values[idx] = nil
  end
  if storage.condition_constants then
    storage.condition_constants[idx] = nil
  end
  if storage.condition_presets then
    storage.condition_presets[idx] = nil
  end
  if storage.open_cond_snapshots then
    storage.open_cond_snapshots[idx] = nil
  end
  if storage.last_close_commit then
    storage.last_close_commit[idx] = nil
  end
  if storage.selected_quality then
    storage.selected_quality[idx] = nil
  end
  if storage.open_combinator_snapshots then
    storage.open_combinator_snapshots[idx] = nil
  end
  if storage.open_station_combinators then
    storage.open_station_combinators[idx] = nil
  end
  if storage.open_cond_watch then
    storage.open_cond_watch[idx] = nil
  end
  quick_gui.sync_tick_handler()
  if storage.active_station_alerts then
    for unit_id, entry in pairs(storage.active_station_alerts) do
      if entry.player_index == idx then
        storage.active_station_alerts[unit_id] = nil
      end
    end
    station_check.sync_tick_handler()
  end
end)

remote.add_interface("fewer-clicks", {
  ---@param entity LuaEntity
  ---@param mode "item"|"fluid"|"both"
  ---@param radius? number
  ---@param max_count? integer
  ---@param opts? table
  find_candidates = function(entity, mode, radius, max_count, opts)
    return context_search.find_candidates(entity, mode, radius, max_count, nil, opts)
  end,
  ---@param entity LuaEntity
  evaluate_station = function(entity)
    return station_check.evaluate_combinator(entity)
  end,
})

if script.active_mods["workspace-smoke-harness"] then
  require("tests.smoke")
end
