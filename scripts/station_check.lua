-- Station fluid reservoir wiring check (Scenario 3) for Fewer Clicks.
-- Triggers on manual edits to a constant combinator wired to a train logistics hub,
-- and provides live problem evaluation for the constant combinator panel.
-- Runs 0 ticks when idle; only polls active alerts at 1 Hz until wired/resolved.

local M = {}

local MAX_BFS_NODES = 256

local COMBINATOR_WIRE_INFOS = {
  { id = defines.wire_connector_id.circuit_red, color = "red" },
  { id = defines.wire_connector_id.circuit_green, color = "green" },
}

local CS1_INPUT_WIRE_IDS = {
  defines.wire_connector_id.combinator_input_red,
  defines.wire_connector_id.combinator_input_green,
}

local CS2_PRIMARY_WIRE_IDS = {
  red = {
    defines.wire_connector_id.combinator_input_red,
    defines.wire_connector_id.combinator_output_red,
  },
  green = {
    defines.wire_connector_id.combinator_input_green,
    defines.wire_connector_id.combinator_output_green,
  },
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

local function is_known_hub_name(name)
  if KNOWN_HUB_NAMES[name] then
    return true
  end
  if string.find(name, "cybersyn", 1, true)
    or string.find(name, "ltn", 1, true)
    or string.find(name, "logistic%-train")
  then
    return true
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

local function read_cs2_thing(hub_ent)
  local things_if = remote.interfaces["things"]
  if things_if and things_if["get"] then
    local ok, err, summary = pcall(remote.call, "things", "get", hub_ent)
    if ok and err == nil and summary then
      return summary.id, summary.tags or {}
    end
  end
  return nil, {}
end

local function cs2_query(query_arg)
  local cs2_if = remote.interfaces["cybersyn2"]
  if not (cs2_if and cs2_if["query"]) then
    return nil
  end
  local ok, res = pcall(remote.call, "cybersyn2", "query", query_arg)
  if ok and res and res.data then
    return res.data
  end
  return nil
end

local function resolve_cs2_station_combinator(hub_ent, thing_id, tags)
  if thing_id then
    local combs = cs2_query({ type = "combinators", ids = { thing_id } })
    local comb = combs and combs[1]
    if comb and comb.node_id then
      local stops = cs2_query({ type = "stops", ids = { comb.node_id } })
      local stop = stops and stops[1]
      if stop and stop.shared_inventory_master then
        local master_stops = cs2_query({ type = "stops", ids = { stop.shared_inventory_master } })
        if master_stops and master_stops[1] then
          stop = master_stops[1]
        end
      end
      if stop and stop.combinator_set then
        local id_list = {}
        for cid, active in pairs(stop.combinator_set) do
          if active then
            id_list[#id_list + 1] = cid
          end
        end
        if #id_list > 0 then
          local stop_combs = cs2_query({ type = "combinators", ids = id_list })
          if stop_combs then
            for _, c in ipairs(stop_combs) do
              if c and c.mode == "station" and c.real_entity and c.real_entity.valid then
                return c.real_entity
              end
            end
          end
        end
      end
    end
  end

  -- Fallback if combinator isn't registered with a stop yet or query API is absent.
  local mode = tags.mode or "station"
  if mode == "station" then
    return hub_ent
  end

  local stops = hub_ent.surface.find_entities_filtered({
    position = hub_ent.position,
    radius = 4.0,
    type = "train-stop",
  })
  for _, stop_ent in ipairs(stops) do
    local nearby = stop_ent.surface.find_entities_filtered({
      position = stop_ent.position,
      radius = 4.0,
      name = "cybersyn2-combinator",
    })
    for _, cand in ipairs(nearby) do
      local _, ctags = read_cs2_thing(cand)
      if (ctags.mode or "station") == "station" then
        return cand
      end
    end
  end
  return nil
end

local function is_cs1_provide_only(hub_ent)
  local ok_cb, cb = pcall(function() return hub_ent.get_control_behavior() end)
  local params = (ok_cb and cb and cb.valid) and cb.parameters or nil
  if not params then
    return false
  end
  local op = params.operation
  if op == nil or op == "*" or op == "/" or op == "^" or op == "<<" then
    local bits = (type(params.second_constant) == "number") and params.second_constant or 0
    return bit32.extract(bits, 0, 2) == 1
  end
  return false
end

local function collect_entity_connectors(ent, conn_ids, out_list, seen_conns)
  for _, cid in ipairs(conn_ids) do
    local ok, conn = pcall(function() return ent.get_wire_connector(cid, false) end)
    if ok and conn and conn.valid then
      local key = tostring(ent.unit_number or ent) .. ":" .. tostring(cid)
      if not seen_conns[key] then
        seen_conns[key] = true
        out_list[#out_list + 1] = conn
      end
    end
  end
end

--- Resolve the exact wire connectors holding train-stop inventory signals for `combinator`.
local function find_inventory_connectors(combinator)
  local cs2_hubs = {}
  local cs1_hubs = {}
  local ltn_hubs = {}
  local stop_hubs = {}
  local seen_hub_color = {}

  for _, winfo in ipairs(COMBINATOR_WIRE_INFOS) do
    local ok, start_conn = pcall(function()
      return combinator.get_wire_connector(winfo.id, false)
    end)
    if ok and start_conn and start_conn.valid then
      local nodes = walk_circuit_network(start_conn, MAX_BFS_NODES)
      for _, node in ipairs(nodes) do
        local owner = node.owner
        if owner and owner.valid and owner ~= combinator then
          local okey = tostring(owner.unit_number or owner) .. ":" .. winfo.color
          if not seen_hub_color[okey] then
            if owner.name == "cybersyn2-combinator" then
              seen_hub_color[okey] = true
              cs2_hubs[#cs2_hubs + 1] = { entity = owner, color = winfo.color }
            elseif owner.name == "cybersyn-combinator" then
              seen_hub_color[okey] = true
              cs1_hubs[#cs1_hubs + 1] = { entity = owner, color = winfo.color }
            elseif owner.name == "logistic-train-stop-input" then
              seen_hub_color[okey] = true
              ltn_hubs[#ltn_hubs + 1] = { entity = owner, color = winfo.color }
            elseif owner.type ~= "constant-combinator" and is_known_hub_name(owner.name) then
              seen_hub_color[okey] = true
              ltn_hubs[#ltn_hubs + 1] = { entity = owner, color = winfo.color }
            elseif owner.type == "train-stop" then
              seen_hub_color[okey] = true
              stop_hubs[#stop_hubs + 1] = { entity = owner, color = winfo.color }
            end
          end
        end
      end
    end
  end

  local inv_connectors = {}
  local seen_conns = {}
  local found_known_hub = false

  -- Cybersyn 2: only treat wired combinators acting as order inputs, then resolve the
  -- station combinator's primary_wire (where tanks / true inventory live).
  for _, h in ipairs(cs2_hubs) do
    local thing_id, tags = read_cs2_thing(h.entity)
    local mode = tags.mode or "station"
    local primary_wire = tags.primary_wire or "red"
    local pr = (type(tags.pr) == "number") and tags.pr or 0
    local is_order_input = (mode == "inventory")
      or (mode == "station" and h.color ~= primary_wire and pr ~= 1)
    if is_order_input then
      found_known_hub = true
      local st_comb = resolve_cs2_station_combinator(h.entity, thing_id, tags)
      if st_comb and st_comb.valid then
        local _, st_tags = read_cs2_thing(st_comb)
        local st_pr = (type(st_tags.pr) == "number") and st_tags.pr or 0
        if st_pr ~= 1 then
          local st_primary = st_tags.primary_wire or "red"
          local wire_ids = CS2_PRIMARY_WIRE_IDS[st_primary]
          if wire_ids then
            collect_entity_connectors(st_comb, wire_ids, inv_connectors, seen_conns)
          end
        end
      end
    end
  end

  -- Cybersyn 1: station combinator + secondary inventory combinator input wires only.
  for _, h in ipairs(cs1_hubs) do
    found_known_hub = true
    if not is_cs1_provide_only(h.entity) then
      collect_entity_connectors(h.entity, CS1_INPUT_WIRE_IDS, inv_connectors, seen_conns)
      local stops = h.entity.surface.find_entities_filtered({
        position = h.entity.position,
        radius = 3.0,
        type = "train-stop",
      })
      for _, stop_ent in ipairs(stops) do
        local siblings = stop_ent.surface.find_entities_filtered({
          position = stop_ent.position,
          radius = 3.0,
          name = "cybersyn-combinator",
        })
        for _, sib in ipairs(siblings) do
          if not is_cs1_provide_only(sib) then
            collect_entity_connectors(sib, CS1_INPUT_WIRE_IDS, inv_connectors, seen_conns)
          end
        end
      end
    end
  end

  -- LTN / other known combinator hubs.
  for _, h in ipairs(ltn_hubs) do
    found_known_hub = true
    collect_entity_connectors(
      h.entity,
      { defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green },
      inv_connectors,
      seen_conns
    )
  end

  -- Fallback for vanilla or unrecognized train stops when no combinator hub was matched.
  if not found_known_hub and #stop_hubs > 0 then
    found_known_hub = true
    for _, h in ipairs(stop_hubs) do
      collect_entity_connectors(
        h.entity,
        { defines.wire_connector_id.circuit_red, defines.wire_connector_id.circuit_green },
        inv_connectors,
        seen_conns
      )
    end
  end

  return inv_connectors, found_known_hub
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
  local requests = M.analyze_combinator_fluids(combinator)
  if next(requests) == nil then
    return nil
  end

  local inv_connectors, found_hub = find_inventory_connectors(combinator)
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
        local nodes = walk_circuit_network(conn, MAX_BFS_NODES)
        for _, node in ipairs(nodes) do
          local owner = node.owner
          local n_cid = node.wire_connector_id
          if (n_cid == defines.wire_connector_id.combinator_output_red
            or n_cid == defines.wire_connector_id.combinator_output_green)
            and (owner.type == "arithmetic-combinator" or owner.type == "decider-combinator")
            and owner.prototype
            and owner.prototype.selectable_in_game ~= false
            and not is_known_hub_name(owner.name)
          then
            -- Custom combinator math feeds this inventory wire; leave the user alone.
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
