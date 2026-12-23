-- GUI event controller, live 3 Hz polling, and dirty textfield lifecycle for Fewer Clicks.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local context_search = require("scripts.search.context_search")
local packing = require("scripts.search.packing")
local entity_config = require("scripts.gui.entity_config")
local quality_state = require("scripts.gui.quality_state")
local condition_parser = require("scripts.gui.condition_parser")
local condition_presets = require("scripts.gui.condition_presets")
local request_presets = require("scripts.gui.request_presets")
local entity_actions = require("scripts.gui.entity_actions")
local tooltips = require("scripts.gui.tooltips")
local renderer = require("scripts.gui.renderer")
local mask_editor = require("scripts.gui.mask_editor")

local M = {}

M.ALT_SUPPRESS_WINDOW_TICKS = 300

local function record_alt_mode_suppress(player, tick)
  storage.suppress_alt_mode = storage.suppress_alt_mode or {}
  local now = tick or game.tick
  local rec = storage.suppress_alt_mode[player.index]
  if rec and (now - (rec.tick or 0)) <= M.ALT_SUPPRESS_WINDOW_TICKS then
    rec.tick = now
  else
    storage.suppress_alt_mode[player.index] = {
      tick = now,
      prev_alt_mode = player.game_view_settings.show_entity_info == true,
    }
  end
end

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

local function render_and_sync(player, entity)
  local res = renderer.render(player, entity)
  if res.has_station and entity and entity.valid then
    storage.open_station_combinators = storage.open_station_combinators or {}
    storage.open_station_combinators[player.index] = {
      entity = entity,
      sig = res.station_sig,
    }
    M.sync_tick_handler()
  elseif player and player.valid then
    clear_open_station_combinator(player.index)
  end
end

local function refresh_station_combinator_entry(player, ent, tracked, pidx, entry)
  local summary, prob, sig = renderer.compute_station_panel_state(player, ent)
  if not summary and not prob then
    tracked[pidx] = nil
    render_and_sync(player, ent)
    return false
  elseif sig ~= entry.sig then
    entry.sig = sig
    if not renderer.update_station_section(player, summary, prob) then
      render_and_sync(player, ent)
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
        local raw_map = entity_config.get_cond_watch_mapping(ent)
        if not raw_map then
          watched[pidx] = nil
        else
          local on_off = entity_config.read_on_off_state(ent, raw_map)
          if on_off.is_connected ~= entry.connected or on_off.cond_target ~= entry.target then
            entry.connected = on_off.is_connected
            entry.target = on_off.cond_target
            local mapping, m_etype = entity_config.get_gui_mapping(ent)
            if mapping then
              storage.open_gui_entity = storage.open_gui_entity or {}
              storage.open_gui_entity[pidx] = ent
              entity_actions.update_open_cond_snapshot(player, ent, m_etype, mapping)
              render_and_sync(player, ent)
            else
              if storage.open_gui_entity then
                storage.open_gui_entity[pidx] = nil
              end
              if storage.open_cond_snapshots then
                storage.open_cond_snapshots[pidx] = nil
              end
              renderer.destroy_panel(player)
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

--- Render or refresh the relative helper GUI for `player` and `entity`.
---@param player LuaPlayer
---@param entity LuaEntity?
function M.render(player, entity)
  render_and_sync(player, entity)
end

---@param event EventData.on_entity_logistic_slot_changed
function M.on_entity_logistic_slot_changed(event)
  local entity = event.entity
  if not (entity and entity.valid) then
    return
  end
  local refreshed = {}
  local mask_state = storage.open_mask_editor
  if mask_state and next(mask_state) ~= nil then
    for pidx, mstate in pairs(mask_state) do
      if mstate.entity == entity then
        local player = game.get_player(pidx)
        if player and player.valid then
          mask_editor.refresh(player)
        end
      end
    end
  end
  local opened = storage.open_gui_entity
  if opened and next(opened) ~= nil and entity_util.effective_type(entity) == "constant-combinator" then
    for pidx, ent in pairs(opened) do
      if ent == entity then
        local player = game.get_player(pidx)
        if player and player.valid then
          refreshed[pidx] = true
          render_and_sync(player, entity)
        end
      end
    end
  end
  local tracked = storage.open_station_combinators
  if tracked and next(tracked) ~= nil then
    for pidx, entry in pairs(tracked) do
      if not refreshed[pidx] and entry.entity == entity then
        local player = game.get_player(pidx)
        if player and player.valid then
          if not refresh_station_combinator_entry(player, entity, tracked, pidx, entry) then
            M.sync_tick_handler()
          end
        end
      end
    end
  end
end

local function commit_cond_preset_text(player_index, bucket, text, save_rollback_tick)
  local player = game.get_player(player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
  if not (player and player.valid and entity and entity.valid) then
    return false
  end
  local mapping, etype = entity_config.get_gui_mapping(entity)
  if not (mapping and entity_config.supports_condition_ui(etype, mapping)) then
    return false
  end
  local preset = condition_parser.parse_condition_preset(text, etype ~= "pump")
  if not preset then
    return false
  end

  local on_off = entity_config.read_on_off_state(entity, mapping)
  local target_bucket = bucket or entity_config.get_preset_bucket(etype, on_off.cond_target)
  if save_rollback_tick then
    local raw = entity_actions.capture_raw_condition_state(entity, mapping, on_off.cond_target)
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
        prev_presets = condition_presets.copy_preset_list(condition_presets.get_player_cond_presets(player_index, target_bucket)),
      }
    end
  end

  condition_presets.record_cond_preset(player_index, target_bucket, preset, true)
  entity_actions.apply_cond_preset_to_entity(player, entity, etype, mapping, preset, true)
  return true
end

local function resolve_req_preset_bucket(etype, mapping, bucket)
  if etype == "logistic-container" and mapping and mapping.has_requests then
    return request_presets.DEFAULT_BUCKET
  end
  if etype == "constant-combinator" then
    if bucket == request_presets.BUCKET_COMBINATOR_FLUID then
      return request_presets.BUCKET_COMBINATOR_FLUID
    end
    return request_presets.BUCKET_COMBINATOR_ITEM
  end
  return nil
end

local function commit_req_preset_text(player_index, bucket, text, save_rollback_tick, notify_invalid)
  local player = game.get_player(player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
  if not (player and player.valid and entity and entity.valid) then
    return false
  end
  local mapping, etype = entity_config.get_gui_mapping(entity)
  local target_bucket = mapping and resolve_req_preset_bucket(etype, mapping, bucket) or nil
  if not target_bucket then
    return false
  end
  local trimmed = type(text) == "string" and text:match("^%s*(.-)%s*$") or ""
  if trimmed == "" then
    return false
  end
  local prev_snapshot = nil
  if save_rollback_tick then
    prev_snapshot = request_presets.copy_preset_list(request_presets.get_player_presets(player_index, target_bucket))
  end
  local recorded = request_presets.record_preset(player_index, text, true, target_bucket)
  if not recorded then
    if notify_invalid then
      player.create_local_flying_text({
        text = { "fewer-clicks.invalid-request-expr", trimmed },
        create_at_cursor = true,
      })
    end
    return false
  end
  if save_rollback_tick and prev_snapshot then
    storage.last_close_commit = storage.last_close_commit or {}
    storage.last_close_commit[player_index] = {
      tick = save_rollback_tick,
      kind = "request_preset",
      bucket = target_bucket,
      prev_request_presets = prev_snapshot,
    }
  end
  return true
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
  if dirty.action == "cond_preset_input" then
    committed = commit_cond_preset_text(player_index, dirty.bucket, dirty.text, close_tick)
  elseif dirty.action == "req_preset_input" then
    committed = commit_req_preset_text(player_index, dirty.bucket, dirty.text, close_tick, false)
  end

  if should_render then
    local player = game.get_player(player_index)
    local entity = storage.open_gui_entity and storage.open_gui_entity[player_index]
    if player and player.valid and entity and entity.valid then
      render_and_sync(player, entity)
    end
  end
  return committed, dirty.action
end

---@param event EventData.on_gui_opened
function M.on_gui_opened(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
    return
  end
  local entity = event.entity
  storage.open_gui_entity = storage.open_gui_entity or {}
  storage.open_cond_snapshots = storage.open_cond_snapshots or {}
  mask_editor.close(player)
  if storage.dirty_textfields then
    storage.dirty_textfields[player.index] = nil
  end
  if not (entity and entity.valid) then
    storage.open_gui_entity[player.index] = nil
    storage.open_cond_snapshots[player.index] = nil
    clear_open_station_combinator(player.index)
    clear_open_cond_watch(player.index)
    renderer.destroy_panel(player)
    return
  end

  local raw_map = entity_config.get_cond_watch_mapping(entity)
  if raw_map then
    local on_off = entity_config.read_on_off_state(entity, raw_map)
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

  local mapping, etype = entity_config.get_gui_mapping(entity)
  if mapping then
    storage.open_gui_entity[player.index] = entity
    entity_actions.update_open_cond_snapshot(player, entity, etype, mapping)
    render_and_sync(player, entity)
  else
    storage.open_gui_entity[player.index] = nil
    storage.open_cond_snapshots[player.index] = nil
    clear_open_station_combinator(player.index)
    renderer.destroy_panel(player)
  end
end

---@param event EventData.on_gui_closed
function M.on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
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
    if value_spec.is_auto_save_presets_enabled(player.index) and not (committed and dirty_action == "cond_preset_input") and snap and snap.unit_number == entity.unit_number then
      local mapping, etype = entity_config.get_gui_mapping(entity)
      if mapping and entity_config.supports_condition_ui(etype, mapping) then
        local q_sel = quality_state.get_entity_selection(player, entity, etype, mapping)
        local state = entity_config.get_active_state(entity, etype, mapping, q_sel)
        local cond = state.is_connected and state.circuit_enabled and state.circuit_cond or nil
        if cond and cond.first_signal and cond.first_signal.name then
          local cur_type = cond.first_signal.type or "item"
          local cur_name = cond.first_signal.name
          local cur_comp = condition_parser.canon_comparator(cond.comparator or ">")
          local cur_const = cond.constant or 0
          local changed = (snap.sig_name ~= nil and (cur_comp ~= snap.comparator or cur_const ~= snap.constant))
            or (not snap.enabled and (cur_comp ~= ">" or cur_const ~= 0))
            or (cur_type == "virtual" and (cur_name ~= snap.sig_name or cur_type ~= snap.sig_type or not snap.enabled))
          if changed then
            local save_sig = (cur_type == "virtual") and entity_util.copy_signal_id(cond.first_signal) or nil
            condition_presets.record_cond_preset(player.index, entity_config.get_preset_bucket(etype, state.cond_target), {
              signal = save_sig,
              comparator = cur_comp,
              value = cur_const,
              stacks = false,
            }, false)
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
  mask_editor.close(player)
  renderer.destroy_panel(player)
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
  if not (player and player.valid) then
    return
  end

  if event.alt then
    record_alt_mode_suppress(player, event.tick)
  elseif storage.suppress_alt_mode then
    storage.suppress_alt_mode[player.index] = nil
  end

  local entity = storage.open_gui_entity and storage.open_gui_entity[player.index]
  if not (entity and entity.valid) then
    renderer.destroy_panel(player)
    return
  end

  local mapping, etype = entity_config.get_gui_mapping(entity)
  if not mapping then
    renderer.destroy_panel(player)
    return
  end
  local action = tags.action

  if mask_editor.handles_click_action(action) then
    local mutated = mask_editor.on_gui_click(player, tags, event)
    if mutated then
      render_and_sync(player, entity)
    end
    return
  end

  if action == "cond_preset_input" or action == "req_preset_input" then
    local dirty = storage.dirty_textfields and storage.dirty_textfields[player.index]
    if dirty and (dirty.action ~= action or dirty.bucket ~= tags.bucket) then
      commit_dirty_textfield(player.index, false)
    end
    storage.focused_textfield = storage.focused_textfield or {}
    storage.focused_textfield[player.index] = {
      element = el,
      action = action,
      bucket = tags.bucket,
    }
    return
  end

  if action == "req_preset_select" then
    local dirty = storage.dirty_textfields and storage.dirty_textfields[player.index]
    if dirty and dirty.action == "req_preset_input" then
      storage.dirty_textfields[player.index] = nil
    else
      commit_dirty_textfield(player.index, false)
    end
    if storage.focused_textfield then
      storage.focused_textfield[player.index] = nil
    end

    local preset_bucket = tags.bucket --[[@as string?]]
    local preset_idx = tags.index --[[@as integer?]]
    if event.control and event.button == defines.mouse_button_type.left then
      request_presets.toggle_preset_lock(player.index, preset_idx, preset_bucket)
    elseif event.control and event.button == defines.mouse_button_type.right then
      request_presets.remove_preset(player.index, preset_idx, preset_bucket)
    elseif event.shift and event.button == defines.mouse_button_type.left then
      request_presets.bind_preset_slot(player.index, preset_idx, "a", preset_bucket)
    elseif event.shift and event.button == defines.mouse_button_type.right then
      request_presets.bind_preset_slot(player.index, preset_idx, "b", preset_bucket)
    elseif event.button == defines.mouse_button_type.left then
      request_presets.select_active_preset(player.index, preset_idx, preset_bucket)
    end
    render_and_sync(player, entity)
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

    local bucket = tags.bucket or entity_config.get_preset_bucket(etype, entity_config.read_on_off_state(entity, mapping).cond_target)
    if event.control and event.button == defines.mouse_button_type.left then
      condition_presets.toggle_preset_lock(player.index, bucket, tags.index)
    elseif event.control and event.button == defines.mouse_button_type.right then
      condition_presets.remove_cond_preset(player.index, bucket, tags.index)
    elseif event.shift and event.button == defines.mouse_button_type.left then
      condition_presets.bind_preset_slot(player.index, bucket, tags.index, "a")
    elseif event.shift and event.button == defines.mouse_button_type.right then
      condition_presets.bind_preset_slot(player.index, bucket, tags.index, "b")
    elseif event.button == defines.mouse_button_type.left then
      local preset = condition_presets.select_active_preset(player.index, bucket, tags.index)
      if preset then
        entity_actions.apply_cond_preset_to_entity(player, entity, etype, mapping, preset, false)
      end
    end
    render_and_sync(player, entity)
    return
  end

  commit_dirty_textfield(player.index, false)

  if action == "pick" then
    if (etype == "constant-combinator" or etype == "decider-combinator") and tags.sig_type == "virtual" and event.alt then
      local sig_name = tags.sig_name --[[@as string]]
      if mask_editor.has_editable_signal(entity, sig_name) then
        mask_editor.open(player, entity, sig_name)
      end
      return
    end
    entity_actions.handle_pick(player, entity, etype, mapping, tags, event)
    entity_actions.update_open_cond_snapshot(player, entity, etype, mapping)
  elseif quality_state.handles_click_action(action --[[@as string?]]) then
    local q_filter = quality_state.on_gui_click(player, entity, etype, mapping, action --[[@as string]], tags, event)
    if q_filter then
      entity_actions.toggle_quality_only_filter(entity, etype, q_filter.quality, q_filter.comparator)
    end
  elseif action == "add_block_ingredients" and etype == "constant-combinator" then
    local preset_mode = (event.shift and event.button == defines.mouse_button_type.right and "b")
      or (event.shift and "a")
      or "active"
    entity_actions.add_block_ingredients(player, entity, tags.include_intermediates == true, preset_mode)
  elseif action == "fix_non_requestable" and etype == "constant-combinator" then
    local sec_idx = tags.sec_index --[[@as integer?]]
    local slot_idx = tags.slot_index --[[@as integer?]]
    if sec_idx and slot_idx then
      if event.control and event.button == defines.mouse_button_type.right then
        entity_actions.fix_non_requestable_signal(entity, sec_idx, slot_idx, nil, true)
      elseif event.button == defines.mouse_button_type.left and tags.rep_type and tags.rep_name then
        entity_actions.fix_non_requestable_signal(entity, sec_idx, slot_idx, {
          type = tags.rep_type --[[@as string]],
          name = tags.rep_name --[[@as string]],
        }, false)
      end
    end
  end

  render_and_sync(player, entity)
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
  if mask_editor.handles_confirm_action(tags.action) then
    local player = game.get_player(event.player_index)
    if player and player.valid then
      local mutated = mask_editor.on_gui_confirmed(player, el, tags)
      local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index]
      if mutated and entity and entity.valid then
        render_and_sync(player, entity)
      end
    end
    return
  end
  if tags.action ~= "cond_preset_input" and tags.action ~= "req_preset_input" then
    return
  end

  storage.focused_textfield = storage.focused_textfield or {}
  storage.focused_textfield[event.player_index] = {
    element = el,
    action = tags.action,
    bucket = tags.bucket,
  }

  local trimmed = el.text and el.text:match("^%s*(.-)%s*$") or ""
  storage.dirty_textfields = storage.dirty_textfields or {}
  if trimmed == "" then
    storage.dirty_textfields[event.player_index] = nil
  else
    storage.dirty_textfields[event.player_index] = {
      action = tags.action,
      bucket = tags.bucket,
      text = el.text,
    }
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
  if mask_editor.handles_confirm_action(tags.action) then
    local player = game.get_player(event.player_index)
    if player and player.valid then
      local mutated = mask_editor.on_gui_confirmed(player, el, tags)
      local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index]
      if mutated and entity and entity.valid then
        render_and_sync(player, entity)
      end
    end
    return
  end
  if tags.action ~= "cond_preset_input" and tags.action ~= "req_preset_input" then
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
  elseif tags.action == "req_preset_input" then
    commit_req_preset_text(event.player_index, tags.bucket, el.text, nil, true)
  end

  local player = game.get_player(event.player_index)
  local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index]
  if player and player.valid and entity and entity.valid then
    render_and_sync(player, entity)
  end
end

---@param event CustomInputEvent
function M.on_confirm_gui(event)
  local idx = event.player_index
  local dirty = storage.dirty_textfields and storage.dirty_textfields[idx]
  local focused = storage.focused_textfield and storage.focused_textfield[idx]
  -- Do not intercept E / confirm-gui as confirm for preset inputs.
  if (dirty and (dirty.action == "cond_preset_input" or dirty.action == "req_preset_input"))
    or (focused and (focused.action == "cond_preset_input" or focused.action == "req_preset_input"))
  then
    return
  end
  commit_dirty_textfield(idx, true)
end

---@param event CustomInputEvent
function M.on_cancel_gui(event)
  local idx = event.player_index
  local dirty = storage.dirty_textfields and storage.dirty_textfields[idx]
  local had_preset_draft = dirty and (dirty.action == "cond_preset_input" or dirty.action == "req_preset_input")
  if dirty then
    storage.dirty_textfields[idx] = nil
  end
  local focused = storage.focused_textfield and storage.focused_textfield[idx]
  if focused and (focused.action == "cond_preset_input" or focused.action == "req_preset_input") then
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
    if rollback.kind == "request_preset" then
      if rollback.bucket and rollback.prev_request_presets then
        storage.request_presets = storage.request_presets or {}
        if type(storage.request_presets[idx]) ~= "table" or storage.request_presets[idx][1] ~= nil then
          storage.request_presets[idx] = {}
        end
        storage.request_presets[idx][rollback.bucket] = rollback.prev_request_presets
      end
      return
    end
    entity_actions.restore_raw_condition_state(rollback)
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
      render_and_sync(player, entity)
    end
  end
  local player = game.get_player(idx)
  if player and player.valid and mask_editor.is_open(player) then
    mask_editor.close(player)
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
      local saved_reasons = tags.reasons --[[@as table[]?]]
      local new_tags = {}
      for k, v in pairs(tags) do
        new_tags[k] = v
      end
      new_tags.recipe_pending = nil
      new_tags.reasons = nil
      el.tags = new_tags

      local mapping, etype = entity_config.get_gui_mapping(entity)
      if mapping and (mapping.has_requests or etype == "constant-combinator") then
        local radius = player.mod_settings["fewer-clicks-search-radius"].value --[[@as number]]
        local rec = context_search.find_recipe_for_signal(
          entity,
          player.force,
          tags.sig_type --[[@as string]],
          tags.sig_name --[[@as string]],
          radius,
          mapping.has_requests == true
        )
        if rec then
          local q_sel = quality_state.get_entity_selection(player, entity, etype, mapping)
          local selected_q = q_sel.signal_quality
          local robot_stack = request_presets.get_robot_stack_size(entity, player.force)
          local state = entity_config.get_active_state(entity, etype, mapping, q_sel)
          local preview = tooltips.format_recipe_preview(rec, etype, selected_q, event.player_index, robot_stack)
          local cand_preset_ctx = {
            entity = entity,
            robot_stack = robot_stack,
            recipe = rec,
          }
          el.tooltip = tooltips.build_candidate_tooltip(
            player,
            etype,
            mapping,
            state,
            tags.sig_type --[[@as string]],
            tags.sig_name --[[@as string]],
            state.has_filter_slots,
            saved_reasons,
            selected_q,
            preview,
            cand_preset_ctx
          )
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
  local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index] or nil
  entity_actions.pipette_hovered(player, hovered, entity)
end

---@param event CustomInputEvent
function M.on_pipette_alt(event)
  if storage.suppress_alt_mode then
    storage.suppress_alt_mode[event.player_index] = nil
  end
  local hovered = storage.hovered_signal and storage.hovered_signal[event.player_index]
  if not (hovered and hovered.element and hovered.element.valid) then
    return
  end
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
    return
  end
  local comp = packing.get_unlocked_complementary(hovered.type, hovered.name, player.force)
  if comp then
    local entity = storage.open_gui_entity and storage.open_gui_entity[event.player_index] or nil
    entity_actions.pipette_hovered(player, { type = comp.type, name = comp.name }, entity)
  end
end

---@param event EventData.on_player_toggled_alt_mode
function M.on_player_toggled_alt_mode(event)
  local tbl = storage.suppress_alt_mode
  local rec = tbl and tbl[event.player_index]
  if not rec then
    return
  end
  tbl[event.player_index] = nil
  local now = event.tick or game.tick
  if (now - (rec.tick or 0)) <= M.ALT_SUPPRESS_WINDOW_TICKS then
    local player = game.get_player(event.player_index)
    if player and player.valid and player.game_view_settings.show_entity_info ~= rec.prev_alt_mode then
      player.game_view_settings.show_entity_info = rec.prev_alt_mode
    end
  end
end

return M
