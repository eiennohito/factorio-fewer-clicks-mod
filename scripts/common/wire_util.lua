-- Shared circuit wire constants and bounded BFS network traversal helpers.

local entity_util = require("scripts.common.entity_util")

local M = {}

M.CIRCUIT_WIRE_IDS = {
  defines.wire_connector_id.circuit_red,
  defines.wire_connector_id.circuit_green,
}

M.COMBINATOR_WIRE_IDS = {
  defines.wire_connector_id.combinator_input_red,
  defines.wire_connector_id.combinator_input_green,
  defines.wire_connector_id.combinator_output_red,
  defines.wire_connector_id.combinator_output_green,
}

M.COMBINATOR_WIRE_INFOS = {
  { id = defines.wire_connector_id.circuit_red, color = "red" },
  { id = defines.wire_connector_id.circuit_green, color = "green" },
}

--- Return true if `entity` has any wire attached to its red or green circuit connector.
---@param entity LuaEntity
---@return boolean
function M.has_circuit_wire(entity)
  for _, cid in ipairs(M.CIRCUIT_WIRE_IDS) do
    local ok, conn = pcall(function() return entity.get_wire_connector(cid, false) end)
    if ok and conn and conn.valid and (conn.connection_count or 0) > 0 then
      return true
    end
  end
  return false
end

--- Bounded BFS across a circuit wire network starting at `start_connector`.
--- Options:
---   - `include_ghosts` (boolean, default false): traverse ghost edges matching wire_type.
---   - `visited` (table?): shared visited connector-key set across multiple calls.
---   - `visitor` (fun(conn: LuaWireConnector, hops: integer): boolean?): callback per newly visited connector;
---     return false to stop early. When provided, returns the count of newly visited nodes.
---     When omitted, returns the array of visited LuaWireConnectors.
---@param start_connector LuaWireConnector?
---@param max_nodes integer
---@param opts? { include_ghosts?: boolean, visited?: table<string, boolean>, visitor?: fun(conn: LuaWireConnector, hops: integer): boolean? }
---@return LuaWireConnector[]|integer
function M.walk_network(start_connector, max_nodes, opts)
  local include_ghosts = opts and opts.include_ghosts == true
  local visited = (opts and opts.visited) or {}
  local visitor = opts and opts.visitor

  if not (start_connector and start_connector.valid) then
    return visitor and 0 or {}
  end

  local start_net_id = start_connector.network_id
  local start_wire_type = start_connector.wire_type
  if include_ghosts then
    if (start_connector.connection_count or 0) == 0 then
      return visitor and 0 or {}
    end
    start_net_id = start_net_id or 0
  else
    if not start_net_id or start_net_id == 0 then
      return visitor and 0 or {}
    end
  end

  local result = visitor and nil or {}
  local count = 0
  local queue = { { conn = start_connector, hops = 0 } }
  local head = 1

  while head <= #queue and count < max_nodes do
    local node = queue[head]
    head = head + 1
    local conn = node.conn
    if conn and conn.valid and conn.owner and conn.owner.valid then
      local okey = entity_util.entity_key(conn.owner)
      local key = tostring(okey) .. ":" .. tostring(conn.wire_connector_id)
      if not visited[key] then
        visited[key] = true
        count = count + 1
        if visitor then
          local keep_going = visitor(conn, node.hops)
          if keep_going == false then
            break
          end
        else
          result[#result + 1] = conn
        end

        local conns = conn.connections
        if conns then
          local next_hops = node.hops + 1
          for _, edge in ipairs(conns) do
            local target = edge.target
            if target and target.valid then
              if include_ghosts then
                if target.wire_type == start_wire_type
                  and (start_net_id == 0 or target.is_ghost or target.network_id == start_net_id)
                then
                  queue[#queue + 1] = { conn = target, hops = next_hops }
                end
              elseif target.network_id == start_net_id then
                queue[#queue + 1] = { conn = target, hops = next_hops }
              end
            end
          end
        end
      end
    end
  end

  if visitor then
    return count
  end
  return result
end

return M
