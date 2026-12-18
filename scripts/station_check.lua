-- Station fluid reservoir wiring check (Scenario 3) for Fewer Clicks.
-- Triggers only on manual edits to a constant combinator wired to a train logistics hub.
-- Runs 0 ticks when idle; only polls active alerts at 1 Hz until wired/resolved.

local M = {}

local MAX_BFS_NODES = 256

local COMBINATOR_WIRE_IDS = {
  defines.wire_connector_id.circuit_red,
  defines.wire_connector_id.circuit_green,
}

local HUB_INPUT_WIRE_IDS = {
  defines.wire_connector_id.circuit_red,
  defines.wire_connector_id.circuit_green,
  defines.wire_connector_id.combinator_input_red,
  defines.wire_connector_id.combinator_input_green,
}

local KNOWN_HUB_NAMES = {
  ["cybersyn-combinator"] = true,
  ["cybersyn2-combinator"] = true,
  ["cybersyn2-combinator-io"] = true,
  ["logistic-train-stop-input"] = true,
}

local function format_amount(n)
  local abs_n = math.abs(n)
  if abs_n >= 1000 then
    local k = n / 1000
    if k == math.floor(k) then
      return string.format("%dk", k)
    end
    return string.format("%.1fk", k)
  end
  return tostring(math.floor(n + 0.5))
end

local function is_station_hub(ent, edited_combinator)
  if not (ent and ent.valid) or ent == edited_combinator then
    return false
  end
  if ent.type == "train-stop" then
    return true
  end
  if KNOWN_HUB_NAMES[ent.name] then
    return true
  end
  if ent.type ~= "constant-combinator" then
    if string.find(ent.name, "cybersyn", 1, true)
      or string.find(ent.name, "ltn", 1, true)
      or string.find(ent.name, "logistic%-train")
    then
      return true
    end
  end
  return false
end

local function walk_circuit_network(start_connector, max_nodes)
  if not (start_connector and start_connector.valid) then
    return {}
  end
  local net_id = start_connector.network_id
  if not net_id or net_id == 0 then
    return {}
  end

  local visited = {}
  local result = {}
  local queue = { start_connector }
  local head = 1

  while head <= #queue and #result < max_nodes do
    local conn = queue[head]
    head = head + 1
    if conn and conn.valid and conn.owner and conn.owner.valid then
      local owner_key = conn.owner.unit_number or tostring(conn.owner)
      local key = tostring(owner_key) .. ":" .. tostring(conn.wire_connector_id)
      if not visited[key] then
        visited[key] = true
        result[#result + 1] = conn
        local conns = conn.connections
        if conns then
          for _, edge in ipairs(conns) do
            local target = edge.target
            if target and target.valid and target.network_id == net_id then
              queue[#queue + 1] = target
            end
          end
        end
      end
    end
  end

  return result
end

--- Extract active fluid requests and check the multi-section positive-signal failsafe.
function M.analyze_combinator_fluids(entity)
  if not (entity and entity.valid and entity.type == "constant-combinator") then
    return {}, {}
  end
  local cb = entity.get_control_behavior()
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
function M.evaluate_combinator(combinator)
  local requests = M.analyze_combinator_fluids(combinator)
  if next(requests) == nil then
    return nil
  end

  -- Step 1: Find station hub(s) wired to the edited constant combinator.
  local hubs_by_unit = {}
  local hubs = {}

  local function add_hub(ent)
    if not (ent and ent.valid) then
      return
    end
    local key = ent.unit_number or tostring(ent)
    if not hubs_by_unit[key] then
      hubs_by_unit[key] = true
      hubs[#hubs + 1] = ent
    end
  end

  for _, cid in ipairs(COMBINATOR_WIRE_IDS) do
    local conn = combinator.get_wire_connector(cid, false)
    if conn then
      local nodes = walk_circuit_network(conn, MAX_BFS_NODES)
      for _, node in ipairs(nodes) do
        if is_station_hub(node.owner, combinator) then
          add_hub(node.owner)
        end
      end
    end
  end

  if #hubs == 0 then
    return nil
  end

  -- Step 2: Expand to sibling hub combinators around the same train stop (e.g. Cybersyn2).
  local initial_count = #hubs
  for i = 1, initial_count do
    local hub = hubs[i]
    local stops
    if hub.type == "train-stop" then
      stops = { hub }
    else
      stops = hub.surface.find_entities_filtered({
        position = hub.position,
        radius = 3.0,
        type = "train-stop",
      })
    end
    for _, stop in ipairs(stops) do
      local nearby = stop.surface.find_entities_filtered({
        position = stop.position,
        radius = 3.0,
      })
      for _, cand in ipairs(nearby) do
        if is_station_hub(cand, combinator) then
          add_hub(cand)
        end
      end
    end
  end

  -- Step 3: Walk all hub input/circuit networks to gather wired tanks and check for custom math.
  local seen_networks = {}
  local tanks_by_unit = {}
  local tanks = {}

  for _, hub in ipairs(hubs) do
    for _, cid in ipairs(HUB_INPUT_WIRE_IDS) do
      local conn = hub.get_wire_connector(cid, false)
      if conn and conn.valid then
        local net_id = conn.network_id
        if net_id and net_id ~= 0 and not seen_networks[net_id] then
          seen_networks[net_id] = true
          local nodes = walk_circuit_network(conn, MAX_BFS_NODES)
          for _, node in ipairs(nodes) do
            local owner = node.owner
            local n_cid = node.wire_connector_id
            if (n_cid == defines.wire_connector_id.combinator_output_red
              or n_cid == defines.wire_connector_id.combinator_output_green)
              and (owner.type == "arithmetic-combinator" or owner.type == "decider-combinator")
              and not is_station_hub(owner, combinator)
            then
              -- Custom combinator math feeds this station; leave the user alone.
              return nil
            end

            if owner.type == "storage-tank" then
              local tkey = owner.unit_number or tostring(owner)
              if not tanks_by_unit[tkey] then
                tanks_by_unit[tkey] = true
                tanks[#tanks + 1] = owner
              end
            end
          end
        end
      end
    end
  end

  -- Step 4: Validate wired tank capacity per requested fluid and across multi-fluid sums.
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
        local cur = tank.get_fluid(1)
        local flt = tank.get_fluid_filter(1)
        local cur_ok = (cur == nil) or (cur.name == fname)
        local flt_ok = (flt == nil) or (flt.name == fname)
        if cur_ok and flt_ok then
          avail = avail + tank.get_fluid_capacity(1)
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
      total_cap = total_cap + tank.get_fluid_capacity(1)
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

local function build_alert_message(prob)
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

local function push_alert(player, entity, prob)
  player.add_custom_alert(
    entity,
    { type = "fluid", name = prob.fluid },
    build_alert_message(prob),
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

  if increased then
    local prob = M.evaluate_combinator(entity)
    if prob then
      push_alert(player, entity, prob)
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
