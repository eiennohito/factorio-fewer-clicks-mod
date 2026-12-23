-- Shared Cybersyn 2, Cybersyn 1, and LTN train logistics hub inspection & connector resolution.

local entity_util = require("scripts.common.entity_util")
local wire_util = require("scripts.common.wire_util")

local M = {}

local MAX_BFS_NODES = 256

M.HUB_ENTITY_NAMES = {
  ["cybersyn2-combinator"] = true,
  ["cybersyn-combinator"] = true,
  ["logistic-train-stop-input"] = true,
}

M.CS1_STATION_OPS = {
  ["*"] = true,
  ["/"] = true,
  ["^"] = true,
  ["<<"] = true,
}

M.CS1_INPUT_WIRE_IDS = {
  defines.wire_connector_id.combinator_input_red,
  defines.wire_connector_id.combinator_input_green,
}

M.CS2_PRIMARY_WIRE_IDS = {
  red = {
    defines.wire_connector_id.combinator_input_red,
    defines.wire_connector_id.combinator_output_red,
  },
  green = {
    defines.wire_connector_id.combinator_input_green,
    defines.wire_connector_id.combinator_output_green,
  },
}

--- Read Cybersyn 2 thing ID and tags (ghost-safe).
---@param hub_ent LuaEntity
---@return any, table
function M.read_cs2_thing(hub_ent)
  if hub_ent.type == "entity-ghost" then
    return nil, hub_ent.tags or {}
  end
  local things_if = remote.interfaces["things"]
  if things_if and things_if["get"] then
    local ok, err, summary = pcall(remote.call, "things", "get", hub_ent)
    if ok and err == nil and summary then
      return summary.id, summary.tags or {}
    end
  end
  return nil, {}
end

--- Run a Cybersyn 2 remote query, returning `.data` or nil.
---@param query_arg table
---@return any
function M.cs2_query(query_arg)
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

--- Resolve the primary station combinator entity for a Cybersyn 2 hub combinator.
---@param hub_ent LuaEntity
---@param thing_id any
---@param tags table
---@return LuaEntity?
function M.resolve_cs2_station_combinator(hub_ent, thing_id, tags)
  if thing_id then
    local combs = M.cs2_query({ type = "combinators", ids = { thing_id } })
    local comb = combs and combs[1]
    if comb and comb.node_id then
      local stops = M.cs2_query({ type = "stops", ids = { comb.node_id } })
      local stop = stops and stops[1]
      if stop and stop.shared_inventory_master then
        local master_stops = M.cs2_query({ type = "stops", ids = { stop.shared_inventory_master } })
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
          local stop_combs = M.cs2_query({ type = "combinators", ids = id_list })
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
      local _, ctags = M.read_cs2_thing(cand)
      if (ctags.mode or "station") == "station" then
        return cand
      end
    end
  end
  return nil
end

--- Return true if a Cybersyn 1 station combinator is configured as provide-only.
---@param hub_ent LuaEntity
---@return boolean
function M.is_cs1_provide_only(hub_ent)
  local ok_cb, cb = pcall(function() return hub_ent.get_control_behavior() end)
  local params = (ok_cb and cb and cb.valid) and cb.parameters or nil
  if not params then
    return false
  end
  local op = params.operation
  if op == nil or M.CS1_STATION_OPS[op] then
    local bits = (type(params.second_constant) == "number") and params.second_constant or 0
    return bit32.extract(bits, 0, 2) == 1
  end
  return false
end

--- Inspect a station hub connected on `wire_color` for stack calculation rules.
---@param hub_ent LuaEntity
---@param hub_name string
---@param wire_color "red"|"green"
---@return table?
function M.inspect_stack_hub(hub_ent, hub_name, wire_color)
  if hub_name == "cybersyn2-combinator" then
    local _, tags = M.read_cs2_thing(hub_ent)
    local mode = tags.mode or "station"
    local order_flags = (type(tags.order_flags) == "number") and tags.order_flags or 3
    local primary_wire = tags.primary_wire or "red"
    local pr = (type(tags.pr) == "number") and tags.pr or 0

    if mode == "station" then
      local order_wire = (primary_wire == "red") and "green" or "red"
      if wire_color ~= order_wire then
        return nil
      end
      return {
        mod_id = "cs2",
        hub_role = "station",
        wire_color = wire_color,
        is_stacked = bit32.extract(order_flags, 0, 1) ~= 0,
        provide_only = (pr == 1),
        priority = 1,
        role_rank = 1,
      }
    elseif mode == "inventory" then
      local bit_idx = (wire_color == "green") and 1 or 0
      return {
        mod_id = "cs2",
        hub_role = "inventory",
        wire_color = wire_color,
        is_stacked = bit32.extract(order_flags, bit_idx, 1) ~= 0,
        provide_only = false,
        priority = 1,
        role_rank = 2,
      }
    end
    return nil
  elseif hub_name == "cybersyn-combinator" then
    local ok_cb, cb = pcall(function() return hub_ent.get_control_behavior() end)
    local params = (ok_cb and cb and cb.valid) and cb.parameters or nil
    local op = params and params.operation or nil

    if op == nil or M.CS1_STATION_OPS[op] then
      local bits = (params and type(params.second_constant) == "number") and params.second_constant or 0
      local is_pr_state = bit32.extract(bits, 0, 2)
      return {
        mod_id = "cs1",
        hub_role = "station",
        wire_color = wire_color,
        is_stacked = false,
        provide_only = (is_pr_state == 1),
        priority = 2,
        role_rank = 1,
      }
    elseif op == "AND" or op == "OR" then
      return {
        mod_id = "cs1",
        hub_role = "secondary_inventory",
        wire_color = wire_color,
        is_stacked = false,
        provide_only = false,
        priority = 2,
        role_rank = 2,
      }
    end
    return nil
  elseif hub_name == "logistic-train-stop-input" then
    return {
      mod_id = "ltn",
      hub_role = "station",
      wire_color = wire_color,
      is_stacked = false,
      provide_only = false,
      priority = 3,
      role_rank = 1,
    }
  end
  return nil
end

local function collect_entity_connectors(ent, conn_ids, out_list, seen_conns)
  for _, cid in ipairs(conn_ids) do
    local ok, conn = pcall(function() return ent.get_wire_connector(cid, false) end)
    if ok and conn and conn.valid then
      local key = tostring(entity_util.entity_key(ent)) .. ":" .. tostring(cid)
      if not seen_conns[key] then
        seen_conns[key] = true
        out_list[#out_list + 1] = conn
      end
    end
  end
end

--- Resolve the exact wire connectors holding train-stop inventory signals for `combinator`.
---@param combinator LuaEntity
---@return LuaWireConnector[], boolean
function M.find_inventory_connectors(combinator)
  local cs2_hubs = {}
  local cs1_hubs = {}
  local ltn_hubs = {}
  local stop_hubs = {}
  local seen_hub_color = {}

  for _, winfo in ipairs(wire_util.COMBINATOR_WIRE_INFOS) do
    local ok, start_conn = pcall(function()
      return combinator.get_wire_connector(winfo.id, false)
    end)
    if ok and start_conn and start_conn.valid then
      local nodes = wire_util.walk_network(start_conn, MAX_BFS_NODES) --[[@as LuaWireConnector[] ]]
      for _, node in ipairs(nodes) do
        local owner = node.owner
        if owner and owner.valid and owner ~= combinator then
          local okey = tostring(entity_util.entity_key(owner)) .. ":" .. winfo.color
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
            elseif owner.type ~= "constant-combinator" and entity_util.is_logistics_hub_name(owner.name) then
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
    local thing_id, tags = M.read_cs2_thing(h.entity)
    local mode = tags.mode or "station"
    local primary_wire = tags.primary_wire or "red"
    local pr = (type(tags.pr) == "number") and tags.pr or 0
    local is_order_input = (mode == "inventory")
      or (mode == "station" and h.color ~= primary_wire and pr ~= 1)
    if is_order_input then
      found_known_hub = true
      local st_comb = M.resolve_cs2_station_combinator(h.entity, thing_id, tags)
      if st_comb and st_comb.valid then
        local _, st_tags = M.read_cs2_thing(st_comb)
        local st_pr = (type(st_tags.pr) == "number") and st_tags.pr or 0
        if st_pr ~= 1 then
          local st_primary = st_tags.primary_wire or "red"
          local wire_ids = M.CS2_PRIMARY_WIRE_IDS[st_primary]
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
    if not M.is_cs1_provide_only(h.entity) then
      collect_entity_connectors(h.entity, M.CS1_INPUT_WIRE_IDS, inv_connectors, seen_conns)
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
          if not M.is_cs1_provide_only(sib) then
            collect_entity_connectors(sib, M.CS1_INPUT_WIRE_IDS, inv_connectors, seen_conns)
          end
        end
      end
    end
  end

  -- LTN / other known combinator hubs.
  for _, h in ipairs(ltn_hubs) do
    found_known_hub = true
    collect_entity_connectors(h.entity, wire_util.CIRCUIT_WIRE_IDS, inv_connectors, seen_conns)
  end

  -- Fallback for vanilla or unrecognized train stops when no combinator hub was matched.
  if not found_known_hub and #stop_hubs > 0 then
    found_known_hub = true
    for _, h in ipairs(stop_hubs) do
      collect_entity_connectors(h.entity, wire_util.CIRCUIT_WIRE_IDS, inv_connectors, seen_conns)
    end
  end

  return inv_connectors, found_known_hub
end

local EXCLUDED_VIRTUAL_SIGNALS = {
  ["signal-each"] = true,
  ["signal-anything"] = true,
  ["signal-everything"] = true,
}

local DECIDER_WIRE_INFOS = {
  { id = defines.wire_connector_id.combinator_output_red, color = "red" },
  { id = defines.wire_connector_id.combinator_output_green, color = "green" },
  { id = defines.wire_connector_id.combinator_input_red, color = "red" },
  { id = defines.wire_connector_id.combinator_input_green, color = "green" },
}

--- Return deduplicated virtual network signal names configured on train hubs wired to `combinator`.
---@param combinator LuaEntity
---@return string[]
function M.find_network_signals(combinator)
  local results = {}
  local seen = {}

  local function push_sig(name)
    if type(name) ~= "string" or name == "" or EXCLUDED_VIRTUAL_SIGNALS[name] or seen[name] then
      return
    end
    local proto = prototypes.virtual_signal and prototypes.virtual_signal[name]
    if proto and not proto.hidden then
      seen[name] = true
      results[#results + 1] = name
    end
  end

  local etype = entity_util.effective_type(combinator)
  local wire_infos = (etype == "decider-combinator" or etype == "arithmetic-combinator")
    and DECIDER_WIRE_INFOS
    or wire_util.COMBINATOR_WIRE_INFOS

  local seen_hub_color = {}
  for _, winfo in ipairs(wire_infos) do
    local ok, start_conn = pcall(function()
      return combinator.get_wire_connector(winfo.id, false)
    end)
    if ok and start_conn and start_conn.valid then
      local nodes = wire_util.walk_network(start_conn, MAX_BFS_NODES) --[[@as LuaWireConnector[] ]]
      for _, node in ipairs(nodes) do
        local owner = node.owner
        if owner and owner.valid and owner ~= combinator then
          local okey = tostring(entity_util.entity_key(owner)) .. ":" .. winfo.color
          if not seen_hub_color[okey] then
            local oname = entity_util.effective_name(owner)
            if oname == "cybersyn2-combinator" then
              seen_hub_color[okey] = true
              local _, tags = M.read_cs2_thing(owner)
              local mode = tags.mode or "station"
              if mode == "station" then
                push_sig(tags.order_primary_network or "signal-A")
                push_sig(tags.network or "signal-A")
              elseif mode == "inventory" then
                if winfo.color == "red" then
                  push_sig(tags.order_primary_network or "signal-A")
                else
                  push_sig(tags.order_secondary_network or "signal-A")
                end
              end
            elseif oname == "cybersyn-combinator" then
              seen_hub_color[okey] = true
              local ok_cb, cb = pcall(function() return owner.get_control_behavior() end)
              local params = (ok_cb and cb and cb.valid) and cb.parameters or nil
              local fs = params and params.first_signal or nil
              if fs and fs.type == "virtual" and fs.name then
                push_sig(fs.name)
              else
                push_sig("signal-A")
              end
            elseif oname == "logistic-train-stop-input" then
              seen_hub_color[okey] = true
              push_sig("ltn-network-id")
            end
          end
        end
      end
    end
  end

  return results
end

return M
