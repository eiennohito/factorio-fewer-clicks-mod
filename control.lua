-- Runtime entry point for Fewer Clicks.

local state = require("scripts.state")
local context_search = require("scripts.search.context_search")
local reservoir_check = require("scripts.station.reservoir_check")
local controller = require("scripts.gui.controller")

script.on_init(function()
  state.init()
  reservoir_check.sync_tick_handler()
  controller.sync_tick_handler()
end)

script.on_configuration_changed(function()
  state.init()
  reservoir_check.sync_tick_handler()
  controller.sync_tick_handler()
end)

script.on_load(function()
  -- Never mutate storage here; only restore conditional tick handlers.
  reservoir_check.sync_tick_handler()
  controller.sync_tick_handler()
end)

script.on_event(defines.events.on_gui_opened, ---@param event EventData.on_gui_opened
function(event)
  controller.on_gui_opened(event)
  reservoir_check.on_gui_opened(event)
end)

script.on_event(defines.events.on_gui_closed, ---@param event EventData.on_gui_closed
function(event)
  controller.on_gui_closed(event)
  reservoir_check.on_gui_closed(event)
end)

script.on_event(defines.events.on_gui_click, ---@param event EventData.on_gui_click
function(event)
  controller.on_gui_click(event)
end)

script.on_event(defines.events.on_gui_text_changed, ---@param event EventData.on_gui_text_changed
function(event)
  controller.on_gui_text_changed(event)
end)

script.on_event(defines.events.on_gui_confirmed, ---@param event EventData.on_gui_confirmed
function(event)
  controller.on_gui_confirmed(event)
end)

script.on_event(defines.events.on_gui_hover, ---@param event EventData.on_gui_hover
function(event)
  controller.on_gui_hover(event)
end)

script.on_event(defines.events.on_gui_leave, ---@param event EventData.on_gui_leave
function(event)
  controller.on_gui_leave(event)
end)

script.on_event(defines.events.on_entity_logistic_slot_changed, ---@param event EventData.on_entity_logistic_slot_changed
function(event)
  controller.on_entity_logistic_slot_changed(event)
end)

script.on_event("fewer-clicks-pipette", ---@param event CustomInputEvent
function(event)
  controller.on_pipette(event)
end)

script.on_event("fewer-clicks-pipette-alt", ---@param event CustomInputEvent
function(event)
  controller.on_pipette_alt(event)
end)

script.on_event("fewer-clicks-confirm-gui", ---@param event CustomInputEvent
function(event)
  controller.on_confirm_gui(event)
end)

script.on_event("fewer-clicks-cancel-gui", ---@param event CustomInputEvent
function(event)
  controller.on_cancel_gui(event)
end)

script.on_event(defines.events.on_player_toggled_alt_mode, ---@param event EventData.on_player_toggled_alt_mode
function(event)
  controller.on_player_toggled_alt_mode(event)
end)

script.on_event(defines.events.on_player_removed, ---@param event EventData.on_player_removed
function(event)
  local alerts_checked = state.cleanup_player(event.player_index)
  controller.sync_tick_handler()
  if alerts_checked then
    reservoir_check.sync_tick_handler()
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
    return reservoir_check.evaluate_combinator(entity)
  end,
})

if script.active_mods["workspace-test-harness"] and pcall(require, "tests.manifest") then
  require("__workspace-test-harness__.runner").register({
    mod_name = "fewer-clicks",
    tag = "FC-TEST",
    extra_summary = function()
      return string.format(
        "quality=%s nullius=%s",
        tostring(script.active_mods["quality"] ~= nil),
        tostring(script.active_mods["nullius"] ~= nil)
      )
    end,
  })
end
