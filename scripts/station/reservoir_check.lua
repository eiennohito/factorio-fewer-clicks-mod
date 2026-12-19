-- Station fluid reservoir wiring check (Scenario 3) for Fewer Clicks.
-- Triggers on manual edits to a constant combinator wired to a train logistics hub,
-- and provides live problem evaluation for the constant combinator panel.
-- Runs 0 ticks when idle; only polls active alerts at 1 Hz until wired/resolved.

local entity_util = require("scripts.common.entity_util")
local wire_util = require("scripts.common.wire_util")
local value_spec = require("scripts.common.value_spec")
local hubs = require("scripts.station.hubs")

local M = {}

local MAX_BFS_NODES = 256

local function format_amount(n)
  return value_spec.format_si_number(value_spec.round_int(n), false)
end

--- Extract active fluid requests and check the multi-section positive-signal failsafe.
---@param entity LuaEntity?
---@return table<string, number>, table<string, boolean>
function M.analyze_combinator_fluids(entity)
  if not (entity and entity.valid and entity.type == "constant-combinator") then
    return {}, {}
  end
  local cb = entity.get_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
  if not (cb and cb.valid and cb.enabled) then
    return {}, {}
  end

  local neg_sum = {}
  local neg_sections = {}
  local pos_sections = {}

  local sections = cb.sections
  if not sections then
    return {}, {}
  end

  for sec_idx, sec in ipairs(sections) do
    if sec.active and sec.filters then
      local mult = sec.multiplier or 1
      for _, flt in ipairs(sec.filters) do
        if flt.value and flt.value.type == "fluid" and flt.value.name and flt.min and flt.min ~= 0 then
          local fname = flt.value.name
          local val = flt.min * mult
          if val < 0 then
            neg_sum[fname] = (neg_sum[fname] or 0) + (-val)
            neg_sections[fname] = neg_sections[fname] or {}
            neg_sections[fname][sec_idx] = true
          elseif val > 0 then
            pos_sections[fname] = pos_sections[fname] or {}
            pos_sections[fname][sec_idx] = true
          end
        end
      end
    end
  end

  local requests = {}
  local exempt = {}

  for fname, amount in pairs(neg_sum) do
    local is_exempt = false
    local pos_secs = pos_sections[fname]
    if pos_secs then
      for pos_idx, _ in pairs(pos_secs) do
        if not (neg_sections[fname] and neg_sections[fname][pos_idx]) then
          is_exempt = true
          break
        end
      end
    end
    if is_exempt then
      exempt[fname] = true
    else
      requests[fname] = amount
    end
  end

  return requests, exempt
end

--- Evaluate a station request combinator and return the first reservoir wiring problem, or nil.
---@param combinator LuaEntity?
---@return table?
function M.evaluate_combinator(combinator)
  if not (combinator and combinator.valid) then
    return nil
  end
  local requests = M.analyze_combinator_fluids(combinator)
  if next(requests) == nil then
    return nil
  end

  local inv_connectors, found_hub = hubs.find_inventory_connectors(combinator)
  if not found_hub or #inv_connectors == 0 then
    return nil
  end

  -- Walk ONLY the resolved inventory wire(s) to gather wired tanks and check for custom math.
  local seen_networks = {}
  local tanks_by_unit = {}
  local tanks = {}

  for _, conn in ipairs(inv_connectors) do
    if conn and conn.valid then
      local net_id = conn.network_id
      if net_id and net_id ~= 0 and not seen_networks[net_id] then
        seen_networks[net_id] = true
        local nodes = wire_util.walk_network(conn, MAX_BFS_NODES) --[[@as LuaWireConnector[] ]]
        for _, node in ipairs(nodes) do
          local owner = node.owner
          local n_cid = node.wire_connector_id
          if (n_cid == defines.wire_connector_id.combinator_output_red
            or n_cid == defines.wire_connector_id.combinator_output_green)
            and (owner.type == "arithmetic-combinator" or owner.type == "decider-combinator")
            and owner.prototype
            and owner.prototype.selectable_in_game ~= false
            and not entity_util.is_logistics_hub_name(owner.name)
          then
            -- Custom combinator math feeds this inventory wire; leave the user alone.
            return nil
          end

          if owner.type == "storage-tank" then
            local tkey = entity_util.entity_key(owner)
            if not tanks_by_unit[tkey] then
              tanks_by_unit[tkey] = true
              tanks[#tanks + 1] = owner
            end
          end
        end
      end
    end
  end

  -- Validate wired tank capacity per requested fluid and across multi-fluid sums.
  local first_fluid = nil
  local total_req = 0
  local fluid_count = 0

  for fname, req in pairs(requests) do
    if not first_fluid then
      first_fluid = fname
    end
    total_req = total_req + req
    fluid_count = fluid_count + 1

    local avail = 0
    for _, tank in ipairs(tanks) do
      if (tank.fluids_count or 0) >= 1 then
        local ok_f, cur = pcall(function() return tank.get_fluid(1) end)
        local ok_flt, flt = pcall(function() return tank.get_fluid_filter(1) end)
        local ok_cap, cap = pcall(function() return tank.get_fluid_capacity(1) end)
        local cur_ok = (not ok_f) or (cur == nil) or (cur.name == fname)
        local flt_ok = (not ok_flt) or (flt == nil) or (flt.name == fname)
        if cur_ok and flt_ok and ok_cap and cap then
          avail = avail + cap
        end
      end
    end

    if avail < req then
      return {
        kind = "single",
        fluid = fname,
        requested = req,
        available = avail,
      }
    end
  end

  local total_cap = 0
  for _, tank in ipairs(tanks) do
    if (tank.fluids_count or 0) >= 1 then
      local ok_cap, cap = pcall(function() return tank.get_fluid_capacity(1) end)
      if ok_cap and cap then
        total_cap = total_cap + cap
      end
    end
  end

  if total_cap < total_req or #tanks < fluid_count then
    return {
      kind = "multi",
      fluid = first_fluid,
      total_req = total_req,
      fluid_count = fluid_count,
      total_cap = total_cap,
      tank_count = #tanks,
    }
  end

  return nil
end

function M.build_alert_message(prob)
  if prob.kind == "single" then
    return {
      "fewer-clicks.alert-missing-reservoir",
      format_amount(prob.requested),
      prob.fluid,
      format_amount(prob.available),
    }
  end
  return {
    "fewer-clicks.alert-insufficient-multi-fluid",
    format_amount(prob.total_req),
    tostring(prob.fluid_count),
    format_amount(prob.total_cap),
    tostring(prob.tank_count),
  }
end

function M.format_panel_warning(prob)
  if not prob then
    return nil
  end
  if prob.kind == "single" then
    return {
      "fewer-clicks.panel-reservoir-warning-single",
      prob.fluid,
      format_amount(prob.requested),
      format_amount(prob.available),
    }
  end
  return {
    "fewer-clicks.panel-reservoir-warning-multi",
    tostring(prob.fluid_count),
    format_amount(prob.total_req),
    format_amount(prob.total_cap),
  }
end

function M.problem_signature(prob)
  if not prob then
    return ""
  end
  if prob.kind == "single" then
    return "S:" .. tostring(prob.fluid) .. ":" .. tostring(prob.requested) .. ":" .. tostring(prob.available)
  end
  return "M:" .. tostring(prob.fluid_count) .. ":" .. tostring(prob.total_req) .. ":" .. tostring(prob.total_cap) .. ":" .. tostring(prob.tank_count)
end

local function push_alert(player, entity, prob)
  if entity and entity.valid then
    player.remove_alert({ entity = entity, type = defines.alert_type.custom })
  end
  player.add_custom_alert(
    entity,
    { type = "fluid", name = prob.fluid },
    M.build_alert_message(prob),
    true
  )
end

local function clear_alert_for_entry(entry)
  local player = game.get_player(entry.player_index)
  if player and player.valid then
    if entry.entity and entry.entity.valid then
      player.remove_alert({ entity = entry.entity, type = defines.alert_type.custom })
    else
      player.remove_alert({ type = defines.alert_type.custom })
    end
  end
end

local function recheck_active_alerts()
  local alerts = storage.active_station_alerts
  if not alerts or next(alerts) == nil then
    script.on_nth_tick(60, nil)
    return
  end

  for unit_id, entry in pairs(alerts) do
    local ent = entry.entity
    if not (ent and ent.valid) then
      clear_alert_for_entry(entry)
      alerts[unit_id] = nil
    else
      local player = game.get_player(entry.player_index)
      if not (player and player.valid) then
        alerts[unit_id] = nil
      else
        local prob = M.evaluate_combinator(ent)
        if not prob then
          clear_alert_for_entry(entry)
          alerts[unit_id] = nil
        else
          push_alert(player, ent, prob)
        end
      end
    end
  end

  if next(alerts) == nil then
    script.on_nth_tick(60, nil)
  end
end

--- Restore or clear the conditional 1 Hz recheck handler (safe for on_load).
function M.sync_tick_handler()
  if storage.active_station_alerts and next(storage.active_station_alerts) ~= nil then
    script.on_nth_tick(60, recheck_active_alerts)
  else
    script.on_nth_tick(60, nil)
  end
end

---@param event EventData.on_gui_opened
function M.on_gui_opened(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
    return
  end
  storage.open_combinator_snapshots = storage.open_combinator_snapshots or {}
  local entity = event.entity
  if not (entity and entity.valid and entity.type == "constant-combinator") then
    storage.open_combinator_snapshots[player.index] = nil
    return
  end
  if not player.mod_settings["fewer-clicks-check-station-reservoirs"].value then
    storage.open_combinator_snapshots[player.index] = nil
    return
  end

  local requests = M.analyze_combinator_fluids(entity)
  storage.open_combinator_snapshots[player.index] = {
    entity = entity,
    unit_number = entity.unit_number,
    requests = requests,
  }
end

---@param event EventData.on_gui_closed
function M.on_gui_closed(event)
  local player = game.get_player(event.player_index)
  if not (player and player.valid) then
    return
  end
  local snapshots = storage.open_combinator_snapshots
  if not snapshots then
    return
  end
  local snap = snapshots[player.index]
  snapshots[player.index] = nil

  local entity = event.entity
  if not (snap and entity and entity.valid and entity.type == "constant-combinator") then
    return
  end
  if snap.unit_number ~= entity.unit_number then
    return
  end
  if not player.mod_settings["fewer-clicks-check-station-reservoirs"].value then
    return
  end

  local new_requests = M.analyze_combinator_fluids(entity)
  local increased = false
  for fname, new_amt in pairs(new_requests) do
    local old_amt = snap.requests[fname] or 0
    if new_amt > old_amt then
      increased = true
      break
    end
  end

  storage.active_station_alerts = storage.active_station_alerts or {}
  local unit_id = entity.unit_number
  if not unit_id then
    return
  end

  if increased then
    local prob = M.evaluate_combinator(entity)
    if prob then
      local msg = M.build_alert_message(prob)
      push_alert(player, entity, prob)
      player.create_local_flying_text({
        text = msg,
        position = entity.position,
        color = { 255, 110, 100 },
        time_to_live = 240,
        speed = 0.25,
      })
      storage.active_station_alerts[unit_id] = {
        entity = entity,
        player_index = player.index,
      }
      M.sync_tick_handler()
    elseif storage.active_station_alerts[unit_id] then
      clear_alert_for_entry(storage.active_station_alerts[unit_id])
      storage.active_station_alerts[unit_id] = nil
      M.sync_tick_handler()
    end
  elseif storage.active_station_alerts[unit_id] then
    local prob = M.evaluate_combinator(entity)
    if not prob then
      clear_alert_for_entry(storage.active_station_alerts[unit_id])
      storage.active_station_alerts[unit_id] = nil
      M.sync_tick_handler()
    else
      push_alert(player, entity, prob)
    end
  end
end

return M
