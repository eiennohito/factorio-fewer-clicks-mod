-- Context-aware item & fluid candidate discovery for Fewer Clicks.
-- Purely event-driven (zero on_tick); supports connected entities and partial builds.

local M = {}

local MAX_RECENT_PER_KIND = 10

local W_SELF_CONFIG             = 1000 -- own existing filters, requests, circuit/logistic conditions, combinator slots
local W_SELF_RECIPE             = 700  -- own recipe on an opened crafting machine
local W_DIRECT_RECIPE_PRIMARY   = 700  -- directionally matched recipe side (drop->ingredients, pickup->products)
local W_DIRECT_RECIPE_SECONDARY = 160  -- other side of directly connected recipe
local W_DIRECT_WIRE             = 420  -- signals on connected red/green circuit wires
local W_DIRECT_FILTER           = 340  -- filters/requests/combinator signals on directly connected entities
local W_DIRECT_FLUID            = 420  -- direct fluidbox contents
local W_DIRECT_CONTENTS         = 380  -- base weight for direct chest inventories (scaled by specificity)
local W_DIRECT_BELT             = 400  -- base weight for direct belt items (scaled by specificity)
local W_NEIGHBOR_BELT           = 160  -- base weight for 1-hop belt neighbours (scaled by specificity)
local W_AREA_NET_INPUT          = 180  -- Tier 2 net external block ingredients (mode == "both")
local W_AREA_RECIPE             = 90   -- Tier 2 nearby crafting machine recipe (distance-decayed)
local W_AREA_CONFIG             = 60   -- Tier 2 nearby combinators / filters / requests (distance-decayed)
local W_AREA_CONTENTS           = 35   -- Tier 2 nearby tank/pipe fluid contents (distance-decayed)
local W_WIRE_RECIPE             = 280  -- connected circuit network entity recipe
local W_WIRE_CONFIG             = 240  -- connected circuit network entity filters/combinator/requests
local W_WIRE_CONTENTS           = 160  -- connected circuit network fluidbox / capped chest inventory
local W_HUGE_WIRE_BOOST         = 80   -- confirmation boost on huge live circuit networks (>64 signals)
local W_HUGE_WIRE_FALLBACK      = 15   -- fallback top-magnitude signals on huge live networks when sparse
local W_RECENT_BASE             = 20   -- Tier 3 passive MRU (decays by index: max(1, 20 - i))

local CONTEXT_SPEC = {
  self_config     = { cap = 2500, half = 200, div = 120 },
  direct_recipe   = { cap = 900,  half = 220, div = 100 },
  direct_wire     = { cap = 720,  half = 160, div = 95 },
  direct_contents = { cap = 620,  half = 160, div = 85 },
  direct_filter   = { cap = 580,  half = 160, div = 85 },
  direct_belt     = { cap = 560,  half = 160, div = 75 },
  circuit_network = { cap = 500,  half = 180, div = 80 },
  area_net_input  = { cap = 220,  half = 150, div = 35 },
  area_recipe     = { cap = 150,  half = 180, div = 25 },
  area_config     = { cap = 100,  half = 150, div = 20 },
  area_contents   = { cap = 60,   half = 120, div = 15 },
  recent          = { cap = 35,   half = 20,  div = 15 },
}
local DEFAULT_CONTEXT_SPEC = { cap = 150, half = 150, div = 20 }

local WIRE_SMALL_LIMIT          = 24
local WIRE_HUGE_THRESHOLD       = 64
local MAX_HUGE_WIRE_SCAN        = 4000
local MAX_WIRE_BFS_NODES        = 64
local MAX_WIRE_ENTITIES         = 20
local MAX_WIRE_CHEST_ITEMS      = 12

local CIRCUIT_WIRE_IDS = {
  defines.wire_connector_id.circuit_red,
  defines.wire_connector_id.circuit_green,
}

local COMBINATOR_WIRE_IDS = {
  defines.wire_connector_id.combinator_input_red,
  defines.wire_connector_id.combinator_input_green,
  defines.wire_connector_id.combinator_output_red,
  defines.wire_connector_id.combinator_output_green,
}

local ITEM_SEARCH_TYPES = {
  "assembling-machine",
  "furnace",
  "rocket-silo",
  "constant-combinator",
  "inserter",
  "loader",
  "loader-1x1",
  "splitter",
  "lane-splitter",
  "logistic-container",
}

local FLUID_SEARCH_TYPES = {
  "assembling-machine",
  "furnace",
  "constant-combinator",
  "storage-tank",
  "pump",
  "pipe",
  "pipe-to-ground",
  "infinity-pipe",
}

local BOTH_SEARCH_TYPES = {
  "assembling-machine",
  "furnace",
  "rocket-silo",
  "constant-combinator",
  "storage-tank",
  "pump",
  "infinity-pipe",
  "inserter",
  "loader",
  "loader-1x1",
  "splitter",
  "lane-splitter",
  "logistic-container",
}

local DIRECT_NEIGHBOR_ITEM_TYPES = {
  "container",
  "logistic-container",
  "assembling-machine",
  "furnace",
  "rocket-silo",
  "transport-belt",
  "underground-belt",
  "splitter",
  "lane-splitter",
  "cargo-wagon",
}

local DIRECT_NEIGHBOR_CHEST_TYPES = {
  "assembling-machine",
  "furnace",
  "rocket-silo",
  "transport-belt",
  "underground-belt",
  "splitter",
  "lane-splitter",
  "loader",
  "loader-1x1",
  "cargo-wagon",
}

local DIRECT_NEIGHBOR_FLUID_TYPES = {
  "storage-tank",
  "pipe",
  "pipe-to-ground",
  "assembling-machine",
  "furnace",
  "boiler",
  "generator",
  "pump",
  "fluid-wagon",
  "infinity-pipe",
}

local DIRECT_NEIGHBOR_BOTH_TYPES = {
  "container",
  "logistic-container",
  "assembling-machine",
  "furnace",
  "rocket-silo",
  "transport-belt",
  "underground-belt",
  "splitter",
  "lane-splitter",
  "loader",
  "loader-1x1",
  "cargo-wagon",
  "storage-tank",
  "pipe",
  "pipe-to-ground",
  "boiler",
  "generator",
  "pump",
  "fluid-wagon",
  "infinity-pipe",
}

local INV_IDS_TO_INSPECT = {
  defines.inventory.chest,
  defines.inventory.cargo_wagon,
  defines.inventory.crafter_input,
  defines.inventory.crafter_output,
  defines.inventory.fuel,
  defines.inventory.burnt_result,
}

local BELT_TYPES = {
  ["transport-belt"] = true,
  ["underground-belt"] = true,
  ["splitter"] = true,
  ["lane-splitter"] = true,
  ["loader"] = true,
  ["loader-1x1"] = true,
}

local CRAFTING_TYPES = {
  ["assembling-machine"] = true,
  ["furnace"] = true,
  ["rocket-silo"] = true,
}

local function effective_type(ent)
  if ent.type == "entity-ghost" then
    return ent.ghost_type
  end
  return ent.type
end

--- Extract a prototype name string from a filter table, LuaPrototype userdata, or string.
function M.extract_filter_name(f)
  if not f then
    return nil
  end
  local t = type(f)
  if t == "string" then
    return f
  end
  if t == "table" or t == "userdata" then
    local n = f.name
    if type(n) == "string" then
      return n
    end
    if type(n) == "userdata" or type(n) == "table" then
      return type(n.name) == "string" and n.name or nil
    end
  end
  return nil
end

--- Record a recently used item or fluid into the player's MRU history.
function M.record_recent(storage_tbl, player_index, sig_type, sig_name)
  sig_name = M.extract_filter_name(sig_name)
  if not (sig_type == "item" or sig_type == "fluid") or not sig_name then
    return
  end
  storage_tbl.recent = storage_tbl.recent or {}
  local player_recent = storage_tbl.recent[player_index]
  if not player_recent then
    player_recent = { item = {}, fluid = {} }
    storage_tbl.recent[player_index] = player_recent
  end
  local list = player_recent[sig_type]
  if not list then
    list = {}
    player_recent[sig_type] = list
  end
  for i = #list, 1, -1 do
    if list[i] == sig_name then
      table.remove(list, i)
    end
  end
  table.insert(list, 1, sig_name)
  while #list > MAX_RECENT_PER_KIND do
    table.remove(list)
  end
end

--- Record all ingredients and products of a crafting machine's recipe into recent history.
---@param storage_tbl table
---@param player_index uint
---@param entity LuaEntity?
function M.record_machine_recipe(storage_tbl, player_index, entity)
  if not (entity and entity.valid) then
    return
  end
  local etype = effective_type(entity)
  if not CRAFTING_TYPES[etype] then
    return
  end
  local ok, recipe = pcall(function() return entity.get_recipe() end)
  if not ok or not recipe then
    return
  end
  for _, entry in ipairs(recipe.products) do
    M.record_recent(storage_tbl, player_index, entry.type, entry.name)
  end
  for _, entry in ipairs(recipe.ingredients) do
    M.record_recent(storage_tbl, player_index, entry.type, entry.name)
  end
end

local function make_collector(mode, max_count)
  local entries = {}
  local entry_count = 0

  local function add(sig_type, sig_name, weight, context_kind)
    sig_name = M.extract_filter_name(sig_name)
    if not sig_name then
      return
    end
    if mode ~= "both" and sig_type ~= mode then
      return
    end
    if sig_type ~= "item" and sig_type ~= "fluid" then
      return
    end
    if sig_type == "item" then
      if not prototypes.item[sig_name] then
        return
      end
    elseif sig_type == "fluid" then
      if not prototypes.fluid[sig_name] then
        return
      end
    else
      return
    end

    local key = sig_type .. "/" .. sig_name
    local entry = entries[key]
    if not entry then
      entry_count = entry_count + 1
      entry = {
        type = sig_type,
        name = sig_name,
        score = 0,
        best_weight = 0,
        contexts = {},
        context_count = 0,
        context_scores = {},
        context_counts = {},
      }
      entries[key] = entry
    end

    local w = weight or 1
    entry.score = entry.score + w
    if w > entry.best_weight then
      entry.best_weight = w
    end
    if context_kind then
      if not entry.contexts[context_kind] then
        entry.contexts[context_kind] = true
        entry.context_count = entry.context_count + 1
      end
      entry.context_scores[context_kind] = (entry.context_scores[context_kind] or 0) + w
      entry.context_counts[context_kind] = (entry.context_counts[context_kind] or 0) + 1
    end
  end

  local function finalize()
    local list = {}
    for _, entry in pairs(entries) do
      local base_score = 0
      local max_div = 0
      local div_sum = 0
      local contrib_scores = {}

      for kind, raw_k in pairs(entry.context_scores) do
        local spec = CONTEXT_SPEC[kind] or DEFAULT_CONTEXT_SPEC
        local contrib = spec.cap * (raw_k / (raw_k + spec.half))
        contrib_scores[kind] = contrib
        base_score = base_score + contrib
        div_sum = div_sum + spec.div
        if spec.div > max_div then
          max_div = spec.div
        end
      end

      local diversity = (entry.context_count > 1) and (div_sum - max_div) or 0
      entry.final_score = base_score + diversity
      entry.contrib_scores = contrib_scores
      list[#list + 1] = entry
    end

    table.sort(list, function(a, b)
      if a.final_score ~= b.final_score then
        return a.final_score > b.final_score
      end
      if a.context_count ~= b.context_count then
        return a.context_count > b.context_count
      end
      if a.best_weight ~= b.best_weight then
        return a.best_weight > b.best_weight
      end
      if a.name ~= b.name then
        return a.name < b.name
      end
      return a.type < b.type
    end)

    local results = {}
    local limit = math.min(#list, max_count)
    for i = 1, limit do
      local e = list[i]
      local reason_list = {}
      for kind, contrib in pairs(e.contrib_scores) do
        reason_list[#reason_list + 1] = {
          kind = kind,
          score = contrib,
          count = e.context_counts[kind] or 1,
        }
      end
      table.sort(reason_list, function(a, b)
        if a.score ~= b.score then
          return a.score > b.score
        end
        return a.kind < b.kind
      end)
      local reasons = {}
      for j = 1, math.min(3, #reason_list) do
        reasons[j] = {
          kind = reason_list[j].kind,
          count = reason_list[j].count,
        }
      end
      results[i] = {
        type = e.type,
        name = e.name,
        score = e.final_score,
        context_count = e.context_count,
        reasons = reasons,
      }
    end
    return results
  end

  local function has_candidate(sig_type, sig_name)
    sig_name = M.extract_filter_name(sig_name)
    if not sig_name or (sig_type ~= "item" and sig_type ~= "fluid") then
      return false
    end
    return entries[sig_type .. "/" .. sig_name] ~= nil
  end

  local function candidate_count()
    return entry_count
  end

  return add, finalize, has_candidate, candidate_count
end

local function extract_from_recipe(ent, add, ing_weight, prod_weight, context_kind)
  local etype = effective_type(ent)
  if not CRAFTING_TYPES[etype] then
    return
  end
  local pw = prod_weight or ing_weight
  local ok, recipe = pcall(function() return ent.get_recipe() end)
  if ok and recipe then
    for _, ing in ipairs(recipe.ingredients) do
      add(ing.type, ing.name, ing_weight, context_kind)
    end
    for _, prod in ipairs(recipe.products) do
      add(prod.type, prod.name, pw, context_kind)
    end
    return
  end
  if etype == "furnace" and ent.type ~= "entity-ghost" then
    local prev = ent.previous_recipe
    if prev and prev.name and prototypes.recipe[prev.name] then
      local proto = prototypes.recipe[prev.name]
      for _, ing in ipairs(proto.ingredients) do
        add(ing.type, ing.name, ing_weight, context_kind)
      end
      for _, prod in ipairs(proto.products) do
        add(prod.type, prod.name, pw, context_kind)
      end
    end
  end
end

local function extract_from_inventories(ent, add, base_weight, context_kind, max_items)
  if ent.type == "entity-ghost" then
    return
  end
  local seen = {}
  local items_list = {}
  for _, inv_id in ipairs(INV_IDS_TO_INSPECT) do
    local inv = ent.get_inventory(inv_id)
    if inv and inv.valid then
      local contents = inv.get_contents()
      for _, stack in ipairs(contents) do
        local name = M.extract_filter_name(stack.name)
        if name and not seen[name] then
          seen[name] = true
          items_list[#items_list + 1] = name
          if max_items and #items_list >= max_items then
            break
          end
        end
      end
    end
    if max_items and #items_list >= max_items then
      break
    end
  end
  if #items_list == 0 then
    return
  end
  local eff_w = base_weight / (1 + (#items_list - 1) * 0.4)
  for _, name in ipairs(items_list) do
    add("item", name, eff_w, context_kind)
  end
end

local function extract_from_belts(ent, add, base_weight, context_kind)
  if ent.type == "entity-ghost" then
    return
  end
  local etype = ent.type
  if not BELT_TYPES[etype] then
    return
  end
  local seen_on_belt = {}
  local items_list = {}
  local max_idx = ent.get_max_transport_line_index()
  for i = 1, max_idx do
    local line = ent.get_transport_line(i)
    if line and line.valid then
      local contents = line.get_contents()
      for _, stack in ipairs(contents) do
        local name = M.extract_filter_name(stack.name)
        if name and not seen_on_belt[name] then
          seen_on_belt[name] = true
          items_list[#items_list + 1] = name
        end
      end
    end
  end
  local n = #items_list
  if n == 0 then
    return
  end
  local mult
  if n == 1 then
    mult = 1.0
  elseif n == 2 then
    mult = 0.5
  else
    mult = 0.09
  end
  local eff_w = base_weight * mult
  for _, name in ipairs(items_list) do
    add("item", name, eff_w, context_kind)
  end
end

local function extract_from_belts_with_neighbours(ent, add, direct_weight, neighbor_weight)
  extract_from_belts(ent, add, direct_weight, "direct_belt")
  if ent.type == "entity-ghost" or not BELT_TYPES[ent.type] then
    return
  end
  local ok, neighbours = pcall(function() return ent.belt_neighbours end)
  if not (ok and neighbours) then
    return
  end
  for _, list in ipairs({ neighbours.inputs, neighbours.outputs }) do
    if list then
      for _, nb in ipairs(list) do
        if nb and nb.valid then
          extract_from_belts(nb, add, neighbor_weight, "direct_belt")
          if (nb.type == "splitter" or nb.type == "lane-splitter") and nb.splitter_filter then
            local fname = M.extract_filter_name(nb.splitter_filter)
            if fname then
              add("item", fname, W_DIRECT_FILTER, "direct_filter")
            end
          end
        end
      end
    end
  end
end

local function point_in_box(pos, box, pad)
  if not (pos and box and box.left_top and box.right_bottom) then
    return false
  end
  return pos.x >= box.left_top.x - pad
    and pos.x <= box.right_bottom.x + pad
    and pos.y >= box.left_top.y - pad
    and pos.y <= box.right_bottom.y + pad
end

local function extract_from_fluidbox(ent, add, content_weight, filter_weight, content_ctx, filter_ctx)
  if ent.type == "entity-ghost" then
    return
  end
  local n = ent.fluids_count or 0
  if n <= 0 then
    return
  end
  local fw = filter_weight
  if fw == nil then
    fw = content_weight
  end
  local allow_filter = (fw > 0)
  local fctx = filter_ctx or content_ctx
  local seen_content = {}
  local seen_filter = {}
  for i = 1, n do
    local f = ent.get_fluid(i)
    if f and f.name and not seen_content[f.name] then
      seen_content[f.name] = true
      add("fluid", f.name, content_weight, content_ctx)
    end
    if allow_filter then
      local ok_flt, flt = pcall(function() return ent.get_fluid_filter(i) end)
      if ok_flt and flt and flt.name and not seen_filter[flt.name] then
        seen_filter[flt.name] = true
        add("fluid", flt.name, fw, fctx)
      end
    end
    if ent.has_fluid_segment(i) then
      local sf = ent.get_fluid_segment_fluid(i)
      if sf and sf.name and not seen_content[sf.name] then
        seen_content[sf.name] = true
        add("fluid", sf.name, content_weight, content_ctx)
      end
      if allow_filter then
        local sflt = ent.get_fluid_segment_filter(i)
        if sflt and sflt.name and not seen_filter[sflt.name] then
          seen_filter[sflt.name] = true
          add("fluid", sflt.name, fw, fctx)
        end
      end
    end
  end
end

local function entity_key(ent)
  return ent.unit_number or tostring(ent)
end

local function extract_from_circuit_wires(ent, mode, max_count, add, has_candidate, candidate_count)
  if ent.type == "entity-ghost" then
    return
  end
  local etype = ent.type
  local wire_ids = (etype == "arithmetic-combinator" or etype == "decider-combinator")
    and COMBINATOR_WIRE_IDS
    or CIRCUIT_WIRE_IDS
  local seen_nets = {}

  for _, cid in ipairs(wire_ids) do
    local net = ent.get_circuit_network(cid)
    if net and net.valid then
      local net_id = net.network_id
      if not (net_id and seen_nets[net_id]) then
        if net_id then
          seen_nets[net_id] = true
        end
        local signals = net.signals
        if signals then
          local sig_count = #signals
          if sig_count > 0 and sig_count <= WIRE_SMALL_LIMIT then
            for i = 1, sig_count do
              local s = signals[i]
              local sig = s.signal
              if sig and sig.name then
                add(sig.type or "item", sig.name, W_DIRECT_WIRE, "direct_wire")
              end
            end
          elseif sig_count > WIRE_SMALL_LIMIT and sig_count <= WIRE_HUGE_THRESHOLD then
            local scaled_w = math.max(60, math.floor(W_DIRECT_WIRE * (WIRE_SMALL_LIMIT / sig_count)))
            for i = 1, sig_count do
              local s = signals[i]
              local sig = s.signal
              if sig and sig.name then
                add(sig.type or "item", sig.name, scaled_w, "direct_wire")
              end
            end
          elseif sig_count > WIRE_HUGE_THRESHOLD then
            local cur_count = candidate_count()
            local need = math.max(0, (max_count or 16) - cur_count)
            local top = (need > 0) and {} or nil
            local top_seen = (need > 0) and {} or nil
            local min_idx = 0
            local min_abs = 0
            local scan_limit = math.min(sig_count, MAX_HUGE_WIRE_SCAN)

            for i = 1, scan_limit do
              local s = signals[i]
              local sig = s.signal
              if sig and sig.name then
                local stype = sig.type or "item"
                local sname = sig.name
                if (mode == "both" or stype == mode) and (stype == "item" or stype == "fluid") then
                  if has_candidate(stype, sname) then
                    add(stype, sname, W_HUGE_WIRE_BOOST, "direct_wire")
                  elseif top and top_seen and prototypes[stype] and prototypes[stype][sname] then
                    local tkey = stype .. "/" .. sname
                    if not top_seen[tkey] then
                      local abs_c = math.abs(s.count or 0)
                      if #top < need then
                        top_seen[tkey] = true
                        top[#top + 1] = { type = stype, name = sname, abs = abs_c }
                        if #top == 1 or abs_c < min_abs then
                          min_abs = abs_c
                          min_idx = #top
                        end
                      elseif abs_c > min_abs and min_idx > 0 then
                        top_seen[top[min_idx].type .. "/" .. top[min_idx].name] = nil
                        top_seen[tkey] = true
                        top[min_idx] = { type = stype, name = sname, abs = abs_c }
                        min_abs = top[1].abs
                        min_idx = 1
                        for k = 2, #top do
                          if top[k].abs < min_abs then
                            min_abs = top[k].abs
                            min_idx = k
                          end
                        end
                      end
                    end
                  end
                end
              end
            end

            if top then
              for _, item in ipairs(top) do
                add(item.type, item.name, W_HUGE_WIRE_FALLBACK, "direct_wire")
              end
            end
          end
        end
      end
    end
  end
end

local function extract_from_constant_combinator(ent, add, weight, context_kind)
  local cb = ent.get_control_behavior()
  if not (cb and cb.valid) then
    return
  end
  local etype = effective_type(ent)
  if etype ~= "constant-combinator" then
    return
  end
  local sections = cb.sections
  if not sections then
    return
  end
  for _, sec in ipairs(sections) do
    if sec.active and sec.filters then
      for _, flt in ipairs(sec.filters) do
        if flt.value and flt.value.name then
          add(flt.value.type or "item", flt.value.name, weight, context_kind)
        end
      end
    end
  end
end

local function extract_from_logistic_sections(ent, add, weight, context_kind)
  local etype = effective_type(ent)
  if etype ~= "logistic-container" then
    return
  end
  local ok, secs_obj = pcall(function() return ent.get_logistic_sections() end)
  if not (ok and secs_obj and secs_obj.valid and secs_obj.sections) then
    return
  end
  for _, sec in ipairs(secs_obj.sections) do
    if sec.active and sec.filters then
      for _, flt in ipairs(sec.filters) do
        if flt.value and flt.value.name then
          add(flt.value.type or "item", flt.value.name, weight, context_kind)
        end
      end
    end
  end
end

local function add_signal_id(sig, add, weight, context_kind)
  if sig and sig.name then
    add(sig.type or "item", sig.name, weight, context_kind)
  end
end

local function extract_existing_filters(ent, add, weight, context_kind)
  local etype = effective_type(ent)
  local can_slot_filter = true
  if etype == "logistic-container" then
    local proto = ent.type == "entity-ghost" and ent.ghost_prototype or ent.prototype
    can_slot_filter = (proto and proto.logistic_mode == "storage") == true
  end
  local fcount = can_slot_filter and (ent.filter_slot_count or 0) or 0
  if fcount > 0 then
    for i = 1, fcount do
      local ok, raw = pcall(function() return ent.get_filter(i) end)
      if not ok then
        break
      end
      local fname = M.extract_filter_name(raw)
      if fname then
        add("item", fname, weight, context_kind)
      end
    end
  end
  if (etype == "splitter" or etype == "lane-splitter") and ent.splitter_filter then
    local fname = M.extract_filter_name(ent.splitter_filter)
    if fname then
      add("item", fname, weight, context_kind)
    end
  end
  if etype == "arithmetic-combinator" then
    local cb = ent.get_control_behavior()
    if cb and cb.valid and cb.parameters then
      local params = cb.parameters
      add_signal_id(params.first_signal, add, weight, context_kind)
      add_signal_id(params.second_signal, add, weight, context_kind)
      add_signal_id(params.output_signal, add, weight, context_kind)
    end
  elseif etype == "decider-combinator" then
    local cb = ent.get_control_behavior()
    if cb and cb.valid and cb.parameters then
      local params = cb.parameters
      if params.conditions then
        for _, cond in ipairs(params.conditions) do
          add_signal_id(cond.first_signal, add, weight, context_kind)
          add_signal_id(cond.second_signal, add, weight, context_kind)
        end
      end
      if params.outputs then
        for _, out in ipairs(params.outputs) do
          add_signal_id(out.signal, add, weight, context_kind)
        end
      end
      if params.else_outputs then
        for _, out in ipairs(params.else_outputs) do
          add_signal_id(out.signal, add, weight, context_kind)
        end
      end
    end
  elseif etype ~= "constant-combinator" then
    local cb = ent.get_control_behavior()
    if cb and cb.valid then
      local ok_c, cond = pcall(function() return cb.circuit_condition end)
      if ok_c and cond then
        add_signal_id(cond.first_signal, add, weight, context_kind)
      end
      local ok_l, lcond = pcall(function() return cb.logistic_condition end)
      if ok_l and lcond then
        add_signal_id(lcond.first_signal, add, weight, context_kind)
      end
    end
  end
end

local function extract_from_entity_direct(ent, mode, add, role)
  if not (ent and ent.valid) then
    return
  end
  if role == "pickup" then
    extract_from_recipe(ent, add, W_DIRECT_RECIPE_SECONDARY, W_DIRECT_RECIPE_PRIMARY, "direct_recipe")
  else
    extract_from_recipe(ent, add, W_DIRECT_RECIPE_PRIMARY, W_DIRECT_RECIPE_SECONDARY, "direct_recipe")
  end
  extract_existing_filters(ent, add, W_DIRECT_FILTER, "direct_filter")
  extract_from_constant_combinator(ent, add, W_DIRECT_FILTER, "direct_filter")
  if mode == "item" or mode == "both" then
    extract_from_inventories(ent, add, W_DIRECT_CONTENTS, "direct_contents")
    extract_from_belts_with_neighbours(ent, add, W_DIRECT_BELT, W_NEIGHBOR_BELT)
    extract_from_logistic_sections(ent, add, W_DIRECT_FILTER, "direct_filter")
  end
  if mode == "fluid" or mode == "both" then
    extract_from_fluidbox(ent, add, W_DIRECT_FLUID, W_DIRECT_FILTER, "direct_contents", "direct_filter")
  end
end

local function extract_from_entity_area(ent, mode, add, decay)
  if not (ent and ent.valid) then
    return
  end
  local rw = W_AREA_RECIPE * decay
  local cw = W_AREA_CONFIG * decay
  extract_from_recipe(ent, add, rw, rw, "area_recipe")
  extract_existing_filters(ent, add, cw, "area_config")
  extract_from_constant_combinator(ent, add, cw, "area_config")
  if mode == "item" or mode == "both" then
    extract_from_logistic_sections(ent, add, cw, "area_config")
  end
  if mode == "fluid" or mode == "both" then
    extract_from_fluidbox(ent, add, W_AREA_CONTENTS * decay, cw, "area_contents", "area_config")
  end
end

---@param ent LuaEntity
---@return LuaRecipe|LuaRecipePrototype|nil
local function get_machine_recipe(ent)
  local etype = effective_type(ent)
  if not CRAFTING_TYPES[etype] then
    return nil
  end
  local ok, recipe = pcall(function() return ent.get_recipe() end)
  if ok and recipe then
    return recipe
  end
  if etype == "furnace" and ent.type ~= "entity-ghost" then
    local prev = ent.previous_recipe
    if prev and prev.name and prototypes.recipe[prev.name] then
      return prototypes.recipe[prev.name]
    end
  end
  return nil
end

--- Scan nearby crafting machines and collect (net_ingredients, all_ingredients).
---@param entity LuaEntity?
---@param radius? number
---@return table[], table[]
function M.find_nearby_block_ingredients(entity, radius)
  if not (entity and entity.valid) then
    return {}, {}
  end
  local pos = entity.position
  local scan_r = (radius and radius > 0) and radius or 6
  local machines = entity.surface.find_entities_filtered({
    area = { { pos.x - scan_r, pos.y - scan_r }, { pos.x + scan_r, pos.y + scan_r } },
    type = { "assembling-machine", "furnace", "rocket-silo" },
  })
  if #machines == 0 then
    return {}, {}
  end

  local with_dist = {}
  for _, m in ipairs(machines) do
    local dx = m.position.x - pos.x
    local dy = m.position.y - pos.y
    with_dist[#with_dist + 1] = { ent = m, d2 = dx * dx + dy * dy }
  end
  table.sort(with_dist, function(a, b) return a.d2 < b.d2 end)

  local all_ingredients = {}
  local seen_ing = {}
  local produced = {}

  for _, item in ipairs(with_dist) do
    local recipe = get_machine_recipe(item.ent)
    if recipe then
      for _, prod in ipairs(recipe.products) do
        if (prod.type == "item" or prod.type == "fluid") and prod.name then
          produced[prod.type .. "/" .. prod.name] = true
        end
      end
      for _, ing in ipairs(recipe.ingredients) do
        if (ing.type == "item" or ing.type == "fluid") and ing.name then
          local proto = prototypes[ing.type] and prototypes[ing.type][ing.name]
          if proto then
            local key = ing.type .. "/" .. ing.name
            if not seen_ing[key] then
              seen_ing[key] = true
              all_ingredients[#all_ingredients + 1] = { type = ing.type, name = ing.name }
            end
          end
        end
      end
    end
  end

  local net_ingredients = {}
  for _, ing in ipairs(all_ingredients) do
    if not produced[ing.type .. "/" .. ing.name] then
      net_ingredients[#net_ingredients + 1] = ing
    end
  end

  return net_ingredients, all_ingredients
end

local function extract_from_circuit_network_entities(entity, mode, add)
  local etype = effective_type(entity)
  local wire_ids = (etype == "arithmetic-combinator" or etype == "decider-combinator")
    and COMBINATOR_WIRE_IDS
    or CIRCUIT_WIRE_IDS

  local self_key = entity_key(entity)
  local seen_entities = { [self_key] = true }
  local visited_conns = {}
  local inspected_count = 0
  local visited_nodes = 0

  for _, cid in ipairs(wire_ids) do
    if inspected_count >= MAX_WIRE_ENTITIES or visited_nodes >= MAX_WIRE_BFS_NODES then
      break
    end
    local ok_conn, start_conn = pcall(function()
      return entity.get_wire_connector(cid, false)
    end)
    if ok_conn and start_conn and start_conn.valid and (start_conn.connection_count or 0) > 0 then
      local start_net_id = start_conn.network_id or 0
      local start_wire_type = start_conn.wire_type
      local queue = { { conn = start_conn, hops = 0 } }
      local head = 1

      while head <= #queue and visited_nodes < MAX_WIRE_BFS_NODES and inspected_count < MAX_WIRE_ENTITIES do
        local node = queue[head]
        head = head + 1
        local conn = node.conn
        if conn and conn.valid and conn.owner and conn.owner.valid then
          local owner = conn.owner
          local okey = entity_key(owner)
          local ckey = tostring(okey) .. ":" .. tostring(conn.wire_connector_id)
          if not visited_conns[ckey] then
            visited_conns[ckey] = true
            visited_nodes = visited_nodes + 1

            local otype = effective_type(owner)
            local is_pole = (otype == "electric-pole")
            if not is_pole and otype ~= "roboport" and not seen_entities[okey] then
              seen_entities[okey] = true
              inspected_count = inspected_count + 1
              local hop_decay = 1 / (1 + node.hops / 4)
              extract_from_recipe(owner, add, W_WIRE_RECIPE * hop_decay, W_WIRE_RECIPE * hop_decay, "circuit_network")
              extract_existing_filters(owner, add, W_WIRE_CONFIG * hop_decay, "circuit_network")
              extract_from_constant_combinator(owner, add, W_WIRE_CONFIG * hop_decay, "circuit_network")
              if mode == "item" or mode == "both" then
                extract_from_logistic_sections(owner, add, W_WIRE_CONFIG * hop_decay, "circuit_network")
                extract_from_inventories(owner, add, W_WIRE_CONTENTS * hop_decay, "circuit_network", MAX_WIRE_CHEST_ITEMS)
              end
              if mode == "fluid" or mode == "both" then
                extract_from_fluidbox(owner, add, W_WIRE_CONTENTS * hop_decay, W_WIRE_CONFIG * hop_decay, "circuit_network", "circuit_network")
              end
            end

            local conns = conn.connections
            if conns then
              local next_hops = node.hops + 1
              for _, edge in ipairs(conns) do
                local target = edge.target
                if target and target.valid and target.wire_type == start_wire_type then
                  if start_net_id == 0 or target.is_ghost or target.network_id == start_net_id then
                    queue[#queue + 1] = { conn = target, hops = next_hops }
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

local function inspect_near_point(surface, pos, r, types, mode, add, role, seen_ents)
  local nearby = surface.find_entities_filtered({
    area = { { pos.x - r, pos.y - r }, { pos.x + r, pos.y + r } },
    type = types,
  })
  for _, ent in ipairs(nearby) do
    local k = entity_key(ent)
    if not seen_ents[k] then
      seen_ents[k] = true
      extract_from_entity_direct(ent, mode, add, role)
    end
  end
end

--- Find ranked, deduplicated item or fluid candidates for an entity.
---@param entity LuaEntity?
---@param mode "item"|"fluid"|"both"
---@param radius? number
---@param max_count? integer
---@param recent_list? table
---@param opts? table
---@return table[]
function M.find_candidates(entity, mode, radius, max_count, recent_list, opts)
  if not (entity and entity.valid) then
    return {}
  end

  local skip_self = (opts and opts.skip_self_config) == true
  local add, finalize, has_candidate, candidate_count = make_collector(mode, max_count)
  local etype = effective_type(entity)
  local surface = entity.surface
  local pos = entity.position
  local seen_direct_ents = { [entity_key(entity)] = true }

  local function visit_direct(ent, role)
    if not (ent and ent.valid) then
      return
    end
    local k = entity_key(ent)
    if not seen_direct_ents[k] then
      seen_direct_ents[k] = true
      extract_from_entity_direct(ent, mode, add, role)
    end
  end

  -- Tier 0: Opened entity itself.
  if not skip_self then
    extract_existing_filters(entity, add, W_SELF_CONFIG, "self_config")
    extract_from_constant_combinator(entity, add, W_SELF_CONFIG, "self_config")
  end
  extract_from_recipe(entity, add, W_SELF_RECIPE, W_SELF_RECIPE, "direct_recipe")
  if mode == "fluid" or mode == "both" then
    extract_from_fluidbox(entity, add, W_DIRECT_FLUID, skip_self and 0 or W_SELF_CONFIG, "direct_contents", "self_config")
  end
  if mode == "item" or mode == "both" then
    extract_from_inventories(entity, add, W_DIRECT_CONTENTS, "direct_contents")
    extract_from_belts_with_neighbours(entity, add, W_DIRECT_BELT, W_NEIGHBOR_BELT)
    if not skip_self then
      extract_from_logistic_sections(entity, add, W_SELF_CONFIG, "self_config")
    end
  end

  -- Tier 1: Directly connected entities.
  if mode == "item" then
    if etype == "inserter" then
      local pickup = entity.pickup_target
      if pickup and pickup.valid then
        visit_direct(pickup, "pickup")
      elseif entity.pickup_position then
        inspect_near_point(surface, entity.pickup_position, 0.7, DIRECT_NEIGHBOR_ITEM_TYPES, mode, add, "pickup", seen_direct_ents)
      end

      local drop = entity.drop_target
      if drop and drop.valid then
        visit_direct(drop, "drop")
      elseif entity.drop_position then
        inspect_near_point(surface, entity.drop_position, 0.7, DIRECT_NEIGHBOR_ITEM_TYPES, mode, add, "drop", seen_direct_ents)
      end
    elseif etype == "logistic-container" then
      local box = entity.bounding_box
      local nearby_inserters = surface.find_entities_filtered({
        area = { { pos.x - 3.5, pos.y - 3.5 }, { pos.x + 3.5, pos.y + 3.5 } },
        type = "inserter",
      })
      for _, ins in ipairs(nearby_inserters) do
        local from_chest = (ins.pickup_target == entity)
          or (ins.pickup_position and point_in_box(ins.pickup_position, box, 0.25))
        local to_chest = (ins.drop_target == entity)
          or (ins.drop_position and point_in_box(ins.drop_position, box, 0.25))

        if from_chest or to_chest then
          seen_direct_ents[entity_key(ins)] = true
          extract_existing_filters(ins, add, W_DIRECT_FILTER, "direct_filter")
          if from_chest then
            local drop = ins.drop_target
            if drop and drop.valid and drop ~= entity then
              visit_direct(drop, "drop")
            elseif ins.drop_position then
              inspect_near_point(surface, ins.drop_position, 0.7, DIRECT_NEIGHBOR_ITEM_TYPES, mode, add, "drop", seen_direct_ents)
            end
          end
          if to_chest then
            local pickup = ins.pickup_target
            if pickup and pickup.valid and pickup ~= entity then
              visit_direct(pickup, "pickup")
            elseif ins.pickup_position then
              inspect_near_point(surface, ins.pickup_position, 0.7, DIRECT_NEIGHBOR_ITEM_TYPES, mode, add, "pickup", seen_direct_ents)
            end
          end
        end
      end

      inspect_near_point(surface, pos, 2.5, DIRECT_NEIGHBOR_CHEST_TYPES, mode, add, nil, seen_direct_ents)
    else
      inspect_near_point(surface, pos, 2.0, DIRECT_NEIGHBOR_ITEM_TYPES, mode, add, nil, seen_direct_ents)
    end
  elseif mode == "fluid" then
    if entity.type ~= "entity-ghost" and (entity.fluids_count or 0) >= 1 then
      local neighbours = entity.get_fluid_box_neighbours(1)
      if neighbours then
        for _, rec in ipairs(neighbours) do
          visit_direct(rec.entity, nil)
        end
      end
    end
    inspect_near_point(surface, pos, 2.5, DIRECT_NEIGHBOR_FLUID_TYPES, mode, add, nil, seen_direct_ents)
  elseif mode == "both" then
    inspect_near_point(surface, pos, 2.5, DIRECT_NEIGHBOR_BOTH_TYPES, mode, add, nil, seen_direct_ents)
  end

  -- Tier 1.5: Entities wired onto the same red/green circuit network (bounded BFS).
  extract_from_circuit_network_entities(entity, mode, add)

  -- Tier 2: Bounded area search for partial builds (distant machines stack with distance decay).
  if radius and radius > 0 then
    if mode == "both" then
      local net_ing = M.find_nearby_block_ingredients(entity, radius)
      for _, ing in ipairs(net_ing) do
        add(ing.type, ing.name, W_AREA_NET_INPUT, "area_net_input")
      end
    end

    local search_types = ITEM_SEARCH_TYPES
    if mode == "fluid" then
      search_types = FLUID_SEARCH_TYPES
    elseif mode == "both" then
      search_types = BOTH_SEARCH_TYPES
    end
    local area_ents = surface.find_entities_filtered({
      area = { { pos.x - radius, pos.y - radius }, { pos.x + radius, pos.y + radius } },
      type = search_types,
    })

    for _, ent in ipairs(area_ents) do
      if not seen_direct_ents[entity_key(ent)] then
        local dx = ent.position.x - pos.x
        local dy = ent.position.y - pos.y
        local dist = math.sqrt(dx * dx + dy * dy)
        local decay = 1 / (1 + dist / 8)
        extract_from_entity_area(ent, mode, add, decay)
      end
    end
  end

  -- Tier 3: Passive recent history (bridges longer distances with zero manual effort).
  if recent_list then
    if mode == "both" then
      local items = recent_list.item or {}
      local fluids = recent_list.fluid or {}
      for i, name in ipairs(items) do
        add("item", name, math.max(1, W_RECENT_BASE - i), "recent")
      end
      for i, name in ipairs(fluids) do
        add("fluid", name, math.max(1, W_RECENT_BASE - i), "recent")
      end
    else
      for i, name in ipairs(recent_list) do
        add(mode, name, math.max(1, W_RECENT_BASE - i), "recent")
      end
    end
  end

  -- Tier 3.5: Live circuit wire signals (scaled / boosted so huge Py/logistic networks don't flood).
  extract_from_circuit_wires(entity, mode, max_count, add, has_candidate, candidate_count)

  return finalize()
end

---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param sig_type string
---@param sig_name string
---@param require_item_ingredients? boolean
---@return boolean
local function recipe_matches(recipe, sig_type, sig_name, require_item_ingredients)
  if not recipe then
    return false
  end
  local produces = false
  for _, prod in ipairs(recipe.products) do
    if prod.type == sig_type and prod.name == sig_name then
      produces = true
      break
    end
  end
  if not produces then
    return false
  end
  for _, ing in ipairs(recipe.ingredients) do
    if require_item_ingredients then
      if ing.type == "item" then
        return true
      end
    else
      if ing.type == "item" or ing.type == "fluid" then
        return true
      end
    end
  end
  return false
end

--- Collect active recipes from nearby crafting machines, ordered by distance.
---@param entity LuaEntity?
---@param radius? number
---@return (LuaRecipe|LuaRecipePrototype)[]
function M.collect_nearby_recipes(entity, radius)
  local list = {}
  if not (entity and entity.valid) then
    return list
  end
  local pos = entity.position
  local scan_r = math.max(6, radius or 24)
  local machines = entity.surface.find_entities_filtered({
    position = pos,
    radius = scan_r,
    type = { "assembling-machine", "furnace", "rocket-silo" },
  })
  local with_dist = {}
  for _, m in ipairs(machines) do
    local dx = m.position.x - pos.x
    local dy = m.position.y - pos.y
    with_dist[#with_dist + 1] = { ent = m, d2 = dx * dx + dy * dy }
  end
  table.sort(with_dist, function(a, b) return a.d2 < b.d2 end)

  for _, item in ipairs(with_dist) do
    local rec = get_machine_recipe(item.ent)
    if rec then
      list[#list + 1] = rec
    end
  end
  return list
end

---@param force ForceID?
---@return LuaForce?
local function resolve_force(force)
  if type(force) == "string" or type(force) == "number" then
    return game.forces[force]
  end
  return force --[[@as LuaForce?]]
end

--- Fast recipe lookup using pre-collected nearby recipes and exact-name match.
---@param nearby_recipes? (LuaRecipe|LuaRecipePrototype)[]
---@param force ForceID?
---@param sig_type? string
---@param sig_name? string
---@param require_item_ingredients? boolean
---@return (LuaRecipe|LuaRecipePrototype)?
function M.find_recipe_fast(nearby_recipes, force, sig_type, sig_name, require_item_ingredients)
  if not (sig_type and sig_name) then
    return nil
  end
  if nearby_recipes then
    for _, rec in ipairs(nearby_recipes) do
      if recipe_matches(rec, sig_type, sig_name, require_item_ingredients) then
        return rec
      end
    end
  end
  local f = resolve_force(force)
  if f and f.valid then
    local exact_force = f.recipes[sig_name]
    if exact_force and exact_force.enabled and recipe_matches(exact_force, sig_type, sig_name, require_item_ingredients) then
      return exact_force
    end
  end
  local exact_proto = prototypes.recipe[sig_name]
  if exact_proto and recipe_matches(exact_proto, sig_type, sig_name, require_item_ingredients) then
    return exact_proto
  end
  return nil
end

--- On-click lookup for a recipe producing `sig_type`/`sig_name` (prefers nearby crafting machines).
---@param entity LuaEntity?
---@param force ForceID?
---@param sig_type? string
---@param sig_name? string
---@param radius? number
---@param require_item_ingredients? boolean
---@return (LuaRecipe|LuaRecipePrototype)?
function M.find_recipe_for_signal(entity, force, sig_type, sig_name, radius, require_item_ingredients)
  if not (sig_type and sig_name) then
    return nil
  end

  local f = resolve_force(force)
  local nearby_recipes = M.collect_nearby_recipes(entity, radius)
  local fast = M.find_recipe_fast(nearby_recipes, f, sig_type, sig_name, require_item_ingredients)
  if fast then
    return fast
  end

  -- Priority 3: Force-enabled recipes matching main_product or products.
  if f and f.valid then
    local has_recycling_cat = prototypes.recipe_category and prototypes.recipe_category["recycling"] ~= nil
    local fallback = nil
    for _, rec in pairs(f.recipes) do
      if rec.enabled then
        local is_recycling = has_recycling_cat and rec.has_category("recycling")
        if not is_recycling
          and not string.find(rec.name, "%-recycling$")
          and not string.find(rec.name, "^empty%-.*%-barrel$")
        then
          if recipe_matches(rec, sig_type, sig_name, require_item_ingredients) then
            local proto = rec.prototype
            local mp = proto and proto.main_product
            if mp and mp.type == sig_type and mp.name == sig_name then
              return rec
            end
            if not fallback then
              fallback = rec
            end
          end
        end
      end
    end
    return fallback
  end

  return nil
end

--- Convenience wrapper for item-only recipe lookup (e.g. requester/buffer chests).
---@param entity LuaEntity?
---@param force ForceID?
---@param item_name? string
---@param radius? number
---@return (LuaRecipe|LuaRecipePrototype)?
function M.find_recipe_for_item(entity, force, item_name, radius)
  return M.find_recipe_for_signal(entity, force, "item", item_name, radius, true)
end

return M
