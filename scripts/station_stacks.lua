-- Station request stack calculator for constant combinators wired to
-- Cybersyn 2, Cybersyn 1, or LTN station combinators.

local M = {}

local MAX_BFS_NODES = 256
local MAX_TOOLTIP_ITEMS = 12

local WIRE_INFOS = {
  { id = defines.wire_connector_id.circuit_red, color = "red" },
  { id = defines.wire_connector_id.circuit_green, color = "green" },
}

local HUB_ENTITY_NAMES = {
  ["cybersyn2-combinator"] = true,
  ["cybersyn-combinator"] = true,
  ["logistic-train-stop-input"] = true,
}

local CS1_STATION_OPS = {
  ["*"] = true,
  ["/"] = true,
  ["^"] = true,
  ["<<"] = true,
}

local function effective_type(entity)
  if entity.type == "entity-ghost" then
    return entity.ghost_type
  end
  return entity.type
end

local function effective_name(entity)
  if entity.type == "entity-ghost" then
    return entity.ghost_name
  end
  return entity.name
end

local function entity_key(entity)
  return entity.unit_number or tostring(entity)
end

local function walk_wire(start_entity, wire_connector_id)
  local hubs = {}
  local other_combs = {}
  local seen_hubs = {}
  local seen_combs = {}

  local ok_conn, start_conn = pcall(function()
    return start_entity.get_wire_connector(wire_connector_id, false)
  end)
  if not (ok_conn and start_conn and start_conn.valid) then
    return hubs, other_combs
  end

  local net_id = start_conn.network_id
  if not net_id or net_id == 0 then
    return hubs, other_combs
  end

  local visited = {}
  local queue = { start_conn }
  local head = 1
  local count = 0

  while head <= #queue and count < MAX_BFS_NODES do
    local conn = queue[head]
    head = head + 1
    if conn and conn.valid and conn.owner and conn.owner.valid then
      local owner = conn.owner
      local okey = entity_key(owner)
      local nkey = tostring(okey) .. ":" .. tostring(conn.wire_connector_id)
      if not visited[nkey] then
        visited[nkey] = true
        count = count + 1

        if owner ~= start_entity then
          local ename = effective_name(owner)
          if HUB_ENTITY_NAMES[ename] and not seen_hubs[okey] then
            seen_hubs[okey] = true
            hubs[#hubs + 1] = { entity = owner, name = ename }
          elseif effective_type(owner) == "constant-combinator" and not seen_combs[okey] then
            seen_combs[okey] = true
            other_combs[#other_combs + 1] = owner
          end
        end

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

  return hubs, other_combs
end

local function read_cs2_tags(hub_ent)
  if hub_ent.type == "entity-ghost" then
    return hub_ent.tags or {}
  end
  local things_if = remote.interfaces["things"]
  if things_if and things_if["get"] then
    local ok, err, summary = pcall(remote.call, "things", "get", hub_ent)
    if ok and err == nil and summary and summary.tags then
      return summary.tags
    end
  end
  return {}
end

local function inspect_hub(hub_ent, hub_name, wire_color)
  if hub_name == "cybersyn2-combinator" then
    local tags = read_cs2_tags(hub_ent)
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

    if op == nil or CS1_STATION_OPS[op] then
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

local function is_better_match(cand, best)
  if not best then
    return true
  end
  if cand.priority ~= best.priority then
    return cand.priority < best.priority
  end
  if cand.role_rank ~= best.role_rank then
    return cand.role_rank < best.role_rank
  end
  if cand.wire_color ~= best.wire_color then
    return cand.wire_color == "red"
  end
  return false
end

local function aggregate_combinator_signals(entity)
  local ok_cb, cb = pcall(function() return entity.get_control_behavior() end)
  if not ok_cb then
    return true, {}, 0
  end
  if not cb then
    return true, {}, 0
  end
  if not cb.valid then
    return false, {}, 0
  end

  local enabled = cb.enabled ~= false
  local items = {}
  local all_items_val = 0

  local sections = cb.sections
  if sections then
    for _, sec in ipairs(sections) do
      if sec.active and sec.filters then
        local mult = sec.multiplier or 1
        for _, flt in ipairs(sec.filters) do
          if flt.value and flt.value.name and flt.min and flt.min ~= 0 then
            local stype = flt.value.type or "item"
            local sname = flt.value.name
            local squal = flt.value.quality or "normal"
            local val = flt.min * mult
            if stype == "item" then
              local key = sname .. "\0" .. squal
              local entry = items[key]
              if entry then
                entry.net = entry.net + val
              else
                items[key] = {
                  name = sname,
                  quality = squal,
                  net = val,
                }
              end
            elseif stype == "virtual" and sname == "cybersyn2-all-items" then
              all_items_val = all_items_val + val
            end
          end
        end
      end
    end
  end

  return enabled, items, all_items_val
end

local function compute_item_stacks(items, is_stacked)
  local entries = {}
  local total_slots = 0
  local total_exact = 0

  for _, info in pairs(items) do
    if info.net < 0 then
      local req_abs = -info.net
      local proto = prototypes.item[info.name]
      local stack_size = (proto and proto.stack_size) or 1
      local exact, slots, item_count
      if is_stacked then
        exact = req_abs
        slots = math.ceil(req_abs)
        item_count = math.floor(req_abs * stack_size + 0.5)
      else
        exact = req_abs / stack_size
        slots = math.ceil(req_abs / stack_size)
        item_count = math.floor(req_abs + 0.5)
      end
      total_slots = total_slots + slots
      total_exact = total_exact + exact
      entries[#entries + 1] = {
        name = info.name,
        quality = info.quality,
        raw = req_abs,
        stack_size = stack_size,
        slots = slots,
        exact = exact,
        items = item_count,
      }
    end
  end

  table.sort(entries, function(a, b)
    if a.slots ~= b.slots then
      return a.slots > b.slots
    end
    if a.exact ~= b.exact then
      return a.exact > b.exact
    end
    if a.name ~= b.name then
      return a.name < b.name
    end
    return a.quality < b.quality
  end)

  return entries, total_slots, total_exact
end

--- Analyze a constant-combinator connected to a Cybersyn 2 / Cybersyn 1 / LTN hub.
--- Returns a summary table, or nil if not a constant-combinator wired to a matching hub.
function M.analyze(combinator)
  if not (combinator and combinator.valid) then
    return nil
  end
  if effective_type(combinator) ~= "constant-combinator" then
    return nil
  end

  local best = nil
  local other_combs_by_wire = {}

  for _, winfo in ipairs(WIRE_INFOS) do
    local hubs, other_combs = walk_wire(combinator, winfo.id)
    other_combs_by_wire[winfo.color] = other_combs
    for _, h in ipairs(hubs) do
      local match = inspect_hub(h.entity, h.name, winfo.color)
      if match and is_better_match(match, best) then
        best = match
      end
    end
  end

  if not best then
    return nil
  end

  local enabled, items, all_items_val = aggregate_combinator_signals(combinator)
  local entries, total_slots, total_exact = compute_item_stacks(items, best.is_stacked)

  local other_slots = 0
  local sibling_combs = other_combs_by_wire[best.wire_color]
  if sibling_combs then
    for _, sib in ipairs(sibling_combs) do
      local sib_enabled, sib_items = aggregate_combinator_signals(sib)
      if sib_enabled then
        local _, sib_slots = compute_item_stacks(sib_items, best.is_stacked)
        other_slots = other_slots + sib_slots
      end
    end
  end

  local all_items_cap = nil
  local is_cap_mode = false
  local effective_slots = total_slots
  if best.mod_id == "cs2" and all_items_val < 0 then
    all_items_cap = math.ceil(-all_items_val)
    is_cap_mode = true
    effective_slots = all_items_cap
  end

  local hash_parts = {
    best.mod_id,
    best.hub_role,
    best.wire_color,
    best.is_stacked and "S" or "I",
    enabled and "1" or "0",
    best.provide_only and "P" or "R",
    is_cap_mode and "C" or "N",
    tostring(effective_slots),
    tostring(total_slots),
    tostring(other_slots),
    tostring(all_items_cap or 0),
    tostring(#entries),
  }
  for i = 1, math.min(#entries, 6) do
    local e = entries[i]
    hash_parts[#hash_parts + 1] = e.name .. ":" .. e.quality .. ":" .. tostring(e.slots) .. ":" .. tostring(e.items)
  end

  return {
    mod_id = best.mod_id,
    hub_role = best.hub_role,
    wire_color = best.wire_color,
    is_stacked = best.is_stacked,
    enabled = enabled,
    provide_only = best.provide_only,
    is_cap_mode = is_cap_mode,
    all_items_cap = all_items_cap,
    effective_slots = effective_slots,
    total_slots = total_slots,
    total_exact = total_exact,
    other_slots = other_slots,
    entries = entries,
    signature = table.concat(hash_parts, "|"),
  }
end

local function format_mode_tag(summary)
  if summary.mod_id == "cs2" then
    if summary.is_stacked then
      return { "fewer-clicks.station-mode-cs2-stacks" }
    end
    return { "fewer-clicks.station-mode-cs2-items" }
  elseif summary.mod_id == "cs1" then
    return { "fewer-clicks.station-mode-cs1" }
  end
  return { "fewer-clicks.station-mode-ltn" }
end

function M.format_caption(summary)
  local mode_tag = format_mode_tag(summary)
  local count_part
  if summary.is_cap_mode then
    count_part = { "fewer-clicks.station-stacks-count-cap", tostring(summary.effective_slots) }
  elseif summary.other_slots > 0 then
    count_part = {
      "fewer-clicks.station-stacks-count-other",
      tostring(summary.effective_slots),
      tostring(summary.other_slots),
    }
  else
    count_part = { "fewer-clicks.station-stacks-count", tostring(summary.effective_slots) }
  end

  if not summary.enabled then
    return { "fewer-clicks.station-stacks-caption-off", count_part, mode_tag }
  end
  return { "fewer-clicks.station-stacks-caption", count_part, mode_tag }
end

local function join_lines_chunked(lines)
  if #lines == 0 then
    return ""
  end
  if #lines == 1 then
    return lines[1]
  end
  local chunks = {}
  local i = 1
  while i <= #lines do
    local chunk = { "" }
    local stop = math.min(#lines, i + 5)
    for j = i, stop do
      if j > i then
        chunk[#chunk + 1] = "\n"
      end
      chunk[#chunk + 1] = lines[j]
    end
    chunks[#chunks + 1] = chunk
    i = stop + 1
  end
  while #chunks > 1 do
    local next_chunks = {}
    local k = 1
    while k <= #chunks do
      local merged = { "" }
      local stop = math.min(#chunks, k + 5)
      for m = k, stop do
        if m > k then
          merged[#merged + 1] = "\n"
        end
        merged[#merged + 1] = chunks[m]
      end
      next_chunks[#next_chunks + 1] = merged
      k = stop + 1
    end
    chunks = next_chunks
  end
  return chunks[1]
end

local function format_exact(val)
  return string.format("%.1f", val)
end

function M.format_tooltip(summary)
  local lines = {}

  if summary.mod_id == "cs2" then
    local role_key = (summary.hub_role == "inventory") and "orders" or "station"
    local unit_key = summary.is_stacked and "stacks" or "items"
    lines[#lines + 1] = {
      "fewer-clicks.station-tip-header-cs2-" .. role_key .. "-" .. unit_key,
      { "fewer-clicks.wire-" .. summary.wire_color },
    }
  elseif summary.mod_id == "cs1" then
    if summary.hub_role == "secondary_inventory" then
      lines[#lines + 1] = { "fewer-clicks.station-tip-header-cs1-inv" }
    else
      lines[#lines + 1] = { "fewer-clicks.station-tip-header-cs1-station" }
    end
  else
    lines[#lines + 1] = { "fewer-clicks.station-tip-header-ltn" }
  end

  if summary.provide_only then
    lines[#lines + 1] = { "fewer-clicks.station-tip-provide-only" }
  end
  if not summary.enabled then
    lines[#lines + 1] = { "fewer-clicks.station-tip-disabled" }
  end
  if summary.is_cap_mode then
    lines[#lines + 1] = {
      "fewer-clicks.station-tip-all-items-cap",
      tostring(summary.all_items_cap),
      tostring(summary.total_slots),
    }
  end
  if summary.other_slots > 0 then
    lines[#lines + 1] = {
      "fewer-clicks.station-tip-other-combinators",
      tostring(summary.other_slots),
    }
  end

  local entries = summary.entries
  if #entries == 0 then
    lines[#lines + 1] = { "fewer-clicks.station-tip-empty" }
  else
    local limit = math.min(MAX_TOOLTIP_ITEMS, #entries)
    for i = 1, limit do
      local e = entries[i]
      local sprite
      if e.quality and e.quality ~= "normal" then
        sprite = "[item=" .. e.name .. ",quality=" .. e.quality .. "]"
      else
        sprite = "[item=" .. e.name .. "]"
      end
      local proto = prototypes.item[e.name]
      local label = (proto and proto.localised_name) or e.name
      if math.abs(e.slots - e.exact) > 0.001 then
        lines[#lines + 1] = {
          "fewer-clicks.station-tip-item-frac",
          sprite,
          label,
          tostring(e.slots),
          format_exact(e.exact),
          tostring(e.items),
        }
      else
        lines[#lines + 1] = {
          "fewer-clicks.station-tip-item-exact",
          sprite,
          label,
          tostring(e.slots),
          tostring(e.items),
        }
      end
    end
    if #entries > limit then
      lines[#lines + 1] = {
        "fewer-clicks.station-tip-more",
        tostring(#entries - limit),
      }
    end
  end

  return join_lines_chunked(lines)
end

return M
