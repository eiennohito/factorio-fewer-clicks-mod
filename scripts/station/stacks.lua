-- Station request stack calculator for constant combinators wired to
-- Cybersyn 2, Cybersyn 1, or LTN station combinators.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local wire_util = require("scripts.common.wire_util")
local hubs = require("scripts.station.hubs")

local M = {}

local MAX_BFS_NODES = 256
local MAX_TOOLTIP_ITEMS = 12

local function walk_wire(start_entity, wire_connector_id)
  local found_hubs = {}
  local other_combs = {}
  local seen_hubs = {}
  local seen_combs = {}

  local ok_conn, start_conn = pcall(function()
    return start_entity.get_wire_connector(wire_connector_id, false)
  end)
  if not (ok_conn and start_conn and start_conn.valid) then
    return found_hubs, other_combs
  end

  local nodes = wire_util.walk_network(start_conn, MAX_BFS_NODES) --[[@as LuaWireConnector[] ]]
  for _, conn in ipairs(nodes) do
    local owner = conn.owner
    if owner and owner.valid and owner ~= start_entity then
      local okey = entity_util.entity_key(owner)
      local ename = entity_util.effective_name(owner)
      if hubs.HUB_ENTITY_NAMES[ename] and not seen_hubs[okey] then
        seen_hubs[okey] = true
        found_hubs[#found_hubs + 1] = { entity = owner, name = ename }
      elseif entity_util.effective_type(owner) == "constant-combinator" and not seen_combs[okey] then
        seen_combs[okey] = true
        other_combs[#other_combs + 1] = owner
      end
    end
  end

  return found_hubs, other_combs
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
  if not ok_cb or not cb then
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
---@param combinator LuaEntity?
---@return table?
function M.analyze(combinator)
  if not (combinator and combinator.valid) then
    return nil
  end
  if entity_util.effective_type(combinator) ~= "constant-combinator" then
    return nil
  end

  local best = nil
  local other_combs_by_wire = {}

  for _, winfo in ipairs(wire_util.COMBINATOR_WIRE_INFOS) do
    local found_hubs, other_combs = walk_wire(combinator, winfo.id)
    other_combs_by_wire[winfo.color] = other_combs
    for _, h in ipairs(found_hubs) do
      local match = hubs.inspect_stack_hub(h.entity, h.name, winfo.color)
      if match and is_better_match(match, best) then
        best = match
      end
    end
  end

  if not best then
    return nil
  end

  local _, items, all_items_val = aggregate_combinator_signals(combinator)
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

function M.format_caption(summary)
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

  return { "fewer-clicks.station-stacks-caption", count_part }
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
      local items_str = value_spec.format_si_number(e.items, false)
      if math.abs(e.slots - e.exact) > 0.001 then
        lines[#lines + 1] = {
          "fewer-clicks.station-tip-item-frac",
          sprite,
          label,
          tostring(e.slots),
          format_exact(e.exact),
          items_str,
        }
      else
        lines[#lines + 1] = {
          "fewer-clicks.station-tip-item-exact",
          sprite,
          label,
          tostring(e.slots),
          items_str,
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

  return entity_util.join_lines_chunked(lines)
end

return M
