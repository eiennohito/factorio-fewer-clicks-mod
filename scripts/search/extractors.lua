-- Per-entity candidate extraction helpers (recipes, inventories, belts, fluids, filters, wires).

local entity_util = require("scripts.common.entity_util")
local wire_util = require("scripts.common.wire_util")
local scorer = require("scripts.search.scorer")
local recipes = require("scripts.search.recipes")

local M = {}

local W = scorer.W
local CRAFTING_TYPES = recipes.CRAFTING_TYPES

local WIRE_SMALL_LIMIT    = 24
local WIRE_HUGE_THRESHOLD = 64
local MAX_HUGE_WIRE_SCAN  = 4000
local MAX_WIRE_BFS_NODES  = 64
local MAX_WIRE_ENTITIES   = 20
local MAX_WIRE_CHEST_ITEMS = 12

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

function M.extract_from_recipe(ent, add, ing_weight, prod_weight, context_kind)
  local etype = entity_util.effective_type(ent)
  if not CRAFTING_TYPES[etype] then
    return
  end
  local pw = prod_weight or ing_weight
  local ok, recipe, qual = pcall(function() return ent.get_recipe() end)
  if ok and recipe then
    local qname = (type(qual) == "userdata" or type(qual) == "table") and qual.name or nil
    for _, ing in ipairs(recipe.ingredients) do
      add(ing.type, ing.name, ing_weight, context_kind, qname)
    end
    for _, prod in ipairs(recipe.products) do
      add(prod.type, prod.name, pw, context_kind, qname)
    end
    return
  end
  if etype == "furnace" and ent.type ~= "entity-ghost" then
    local prev = ent.previous_recipe
    if prev and prev.name and prototypes.recipe[prev.name] then
      local qname = (type(prev.quality) == "string" and prev.quality)
        or ((type(prev.quality) == "userdata" or type(prev.quality) == "table") and prev.quality.name)
        or nil
      local proto = prototypes.recipe[prev.name]
      for _, ing in ipairs(proto.ingredients) do
        add(ing.type, ing.name, ing_weight, context_kind, qname)
      end
      for _, prod in ipairs(proto.products) do
        add(prod.type, prod.name, pw, context_kind, qname)
      end
    end
  end
end

function M.extract_from_inventories(ent, add, base_weight, context_kind, max_items)
  if ent.type == "entity-ghost" then
    return
  end
  local seen = {}
  local item_quality = {}
  local items_list = {}
  for _, inv_id in ipairs(INV_IDS_TO_INSPECT) do
    local inv = ent.get_inventory(inv_id)
    if inv and inv.valid then
      local contents = inv.get_contents()
      for _, stack in ipairs(contents) do
        local name = entity_util.extract_filter_name(stack.name)
        if name then
          if stack.quality and stack.quality ~= "normal" then
            item_quality[name] = stack.quality
          end
          if not seen[name] then
            if not max_items or #items_list < max_items then
              seen[name] = true
              items_list[#items_list + 1] = name
            end
          end
        end
      end
    end
  end
  if #items_list == 0 then
    return
  end
  local eff_w = base_weight / (1 + (#items_list - 1) * 0.4)
  for _, name in ipairs(items_list) do
    add("item", name, eff_w, context_kind, item_quality[name])
  end
end

function M.extract_from_belts(ent, add, base_weight, context_kind)
  if ent.type == "entity-ghost" then
    return
  end
  local etype = ent.type
  if not BELT_TYPES[etype] then
    return
  end
  local seen_on_belt = {}
  local item_quality = {}
  local items_list = {}
  local max_idx = ent.get_max_transport_line_index()
  for i = 1, max_idx do
    local line = ent.get_transport_line(i)
    if line and line.valid then
      local contents = line.get_contents()
      for _, stack in ipairs(contents) do
        local name = entity_util.extract_filter_name(stack.name)
        if name then
          if stack.quality and stack.quality ~= "normal" then
            item_quality[name] = stack.quality
          end
          if not seen_on_belt[name] then
            seen_on_belt[name] = true
            items_list[#items_list + 1] = name
          end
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
    add("item", name, eff_w, context_kind, item_quality[name])
  end
end

function M.extract_from_belts_with_neighbours(ent, add, direct_weight, neighbor_weight)
  M.extract_from_belts(ent, add, direct_weight, "direct_belt")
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
        if nb and nb.valid and not entity_util.is_hidden_entity(nb) then
          M.extract_from_belts(nb, add, neighbor_weight, "direct_belt")
          if (nb.type == "splitter" or nb.type == "lane-splitter") and nb.splitter_filter then
            local raw = nb.splitter_filter
            local fname = entity_util.extract_filter_name(raw)
            if fname then
              add("item", fname, W.DIRECT_FILTER, "direct_filter", entity_util.extract_filter_quality(raw), entity_util.extract_filter_comparator(raw))
            else
              local fq = entity_util.extract_filter_quality(raw)
              if fq then
                add("quality", nil, W.DIRECT_FILTER, "direct_filter", fq, entity_util.extract_filter_comparator(raw))
              end
            end
          end
        end
      end
    end
  end
end

function M.extract_from_fluidbox(ent, add, content_weight, filter_weight, content_ctx, filter_ctx)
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

function M.extract_from_constant_combinator(ent, add, weight, context_kind)
  local cb = ent.get_control_behavior()
  if not (cb and cb.valid) then
    return
  end
  local etype = entity_util.effective_type(ent)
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
          add(flt.value.type or "item", flt.value.name, weight, context_kind, flt.value.quality)
        end
      end
    end
  end
end

function M.extract_from_logistic_sections(ent, add, weight, context_kind)
  local etype = entity_util.effective_type(ent)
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
          add(flt.value.type or "item", flt.value.name, weight, context_kind, flt.value.quality, entity_util.extract_filter_comparator(flt.value))
        end
      end
    end
  end
end

local function add_signal_id(sig, add, weight, context_kind)
  if sig and sig.name then
    add(sig.type or "item", sig.name, weight, context_kind, sig.quality)
  end
end

function M.extract_existing_filters(ent, add, weight, context_kind)
  local etype = entity_util.effective_type(ent)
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
      local fname = entity_util.extract_filter_name(raw)
      if fname then
        add("item", fname, weight, context_kind, entity_util.extract_filter_quality(raw), entity_util.extract_filter_comparator(raw))
      elseif raw ~= nil then
        local fq = entity_util.extract_filter_quality(raw)
        if fq then
          add("quality", nil, weight, context_kind, fq, entity_util.extract_filter_comparator(raw))
        end
      end
    end
  end
  if (etype == "splitter" or etype == "lane-splitter") and ent.splitter_filter then
    local raw = ent.splitter_filter
    local fname = entity_util.extract_filter_name(raw)
    if fname then
      add("item", fname, weight, context_kind, entity_util.extract_filter_quality(raw), entity_util.extract_filter_comparator(raw))
    else
      local fq = entity_util.extract_filter_quality(raw)
      if fq then
        add("quality", nil, weight, context_kind, fq, entity_util.extract_filter_comparator(raw))
      end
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

function M.extract_from_entity_direct(ent, mode, add, role)
  if not (ent and ent.valid) or entity_util.is_hidden_entity(ent) then
    return
  end
  if role == "pickup" then
    M.extract_from_recipe(ent, add, W.DIRECT_RECIPE_SECONDARY, W.DIRECT_RECIPE_PRIMARY, "direct_recipe")
  else
    M.extract_from_recipe(ent, add, W.DIRECT_RECIPE_PRIMARY, W.DIRECT_RECIPE_SECONDARY, "direct_recipe")
  end
  M.extract_existing_filters(ent, add, W.DIRECT_FILTER, "direct_filter")
  M.extract_from_constant_combinator(ent, add, W.DIRECT_FILTER, "direct_filter")
  if mode == "item" or mode == "both" then
    M.extract_from_inventories(ent, add, W.DIRECT_CONTENTS, "direct_contents")
    M.extract_from_belts_with_neighbours(ent, add, W.DIRECT_BELT, W.NEIGHBOR_BELT)
    M.extract_from_logistic_sections(ent, add, W.DIRECT_FILTER, "direct_filter")
  end
  if mode == "fluid" or mode == "both" then
    M.extract_from_fluidbox(ent, add, W.DIRECT_FLUID, W.DIRECT_FILTER, "direct_contents", "direct_filter")
  end
end

function M.extract_from_entity_area(ent, mode, add, decay)
  if not (ent and ent.valid) or entity_util.is_hidden_entity(ent) then
    return
  end
  local rw = W.AREA_RECIPE * decay
  local cw = W.AREA_CONFIG * decay
  M.extract_from_recipe(ent, add, rw, rw, "area_recipe")
  M.extract_existing_filters(ent, add, cw, "area_config")
  M.extract_from_constant_combinator(ent, add, cw, "area_config")
  if mode == "item" or mode == "both" then
    M.extract_from_logistic_sections(ent, add, cw, "area_config")
  end
  if mode == "fluid" or mode == "both" then
    M.extract_from_fluidbox(ent, add, W.AREA_CONTENTS * decay, cw, "area_contents", "area_config")
  end
end

function M.extract_from_circuit_wires(ent, mode, max_count, add, has_candidate, candidate_count)
  if ent.type == "entity-ghost" then
    return
  end
  local etype = ent.type
  local wire_ids = (etype == "arithmetic-combinator" or etype == "decider-combinator")
    and wire_util.COMBINATOR_WIRE_IDS
    or wire_util.CIRCUIT_WIRE_IDS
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
                add(sig.type or "item", sig.name, W.DIRECT_WIRE, "direct_wire", sig.quality)
              end
            end
          elseif sig_count > WIRE_SMALL_LIMIT and sig_count <= WIRE_HUGE_THRESHOLD then
            local scaled_w = math.max(60, math.floor(W.DIRECT_WIRE * (WIRE_SMALL_LIMIT / sig_count)))
            for i = 1, sig_count do
              local s = signals[i]
              local sig = s.signal
              if sig and sig.name then
                add(sig.type or "item", sig.name, scaled_w, "direct_wire", sig.quality)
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
                if stype == "virtual" then
                  if has_candidate(stype, sname) then
                    add(stype, sname, W.HUGE_WIRE_BOOST, "direct_wire", sig.quality)
                  end
                elseif (mode == "both" or stype == mode) and (stype == "item" or stype == "fluid") then
                  if has_candidate(stype, sname) then
                    add(stype, sname, W.HUGE_WIRE_BOOST, "direct_wire", sig.quality)
                  elseif top and top_seen and prototypes[stype] and prototypes[stype][sname] then
                    local tkey = stype .. "/" .. sname
                    if not top_seen[tkey] then
                      local abs_c = math.abs(s.count or 0)
                      if #top < need then
                        top_seen[tkey] = true
                        top[#top + 1] = { type = stype, name = sname, abs = abs_c, quality = sig.quality }
                        if #top == 1 or abs_c < min_abs then
                          min_abs = abs_c
                          min_idx = #top
                        end
                      elseif abs_c > min_abs and min_idx > 0 then
                        top_seen[top[min_idx].type .. "/" .. top[min_idx].name] = nil
                        top_seen[tkey] = true
                        top[min_idx] = { type = stype, name = sname, abs = abs_c, quality = sig.quality }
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
                add(item.type, item.name, W.HUGE_WIRE_FALLBACK, "direct_wire", item.quality)
              end
            end
          end
        end
      end
    end
  end
end

function M.extract_from_circuit_network_entities(entity, mode, add)
  local etype = entity_util.effective_type(entity)
  local wire_ids = (etype == "arithmetic-combinator" or etype == "decider-combinator")
    and wire_util.COMBINATOR_WIRE_IDS
    or wire_util.CIRCUIT_WIRE_IDS

  local self_key = entity_util.entity_key(entity)
  local seen_entities = { [self_key] = true }
  local visited_conns = {}
  local inspected_count = 0
  local visited_nodes = 0

  for _, cid in ipairs(wire_ids) do
    local remaining_nodes = MAX_WIRE_BFS_NODES - visited_nodes
    if inspected_count >= MAX_WIRE_ENTITIES or remaining_nodes <= 0 then
      break
    end
    local ok_conn, start_conn = pcall(function()
      return entity.get_wire_connector(cid, false)
    end)
    if ok_conn and start_conn and start_conn.valid and (start_conn.connection_count or 0) > 0 then
      local step_count = wire_util.walk_network(start_conn, remaining_nodes, {
        include_ghosts = true,
        visited = visited_conns,
        visitor = function(conn, hops)
          local owner = conn.owner
          if not (owner and owner.valid) then
            return true
          end
          local okey = entity_util.entity_key(owner)
          local otype = entity_util.effective_type(owner)
          if otype ~= "electric-pole" and otype ~= "roboport" and not entity_util.is_hidden_entity(owner) and not seen_entities[okey] then
            seen_entities[okey] = true
            inspected_count = inspected_count + 1
            local hop_decay = 1 / (1 + hops / 4)
            M.extract_from_recipe(owner, add, W.WIRE_RECIPE * hop_decay, W.WIRE_RECIPE * hop_decay, "circuit_network")
            M.extract_existing_filters(owner, add, W.WIRE_CONFIG * hop_decay, "circuit_network")
            M.extract_from_constant_combinator(owner, add, W.WIRE_CONFIG * hop_decay, "circuit_network")
            if mode == "item" or mode == "both" then
              M.extract_from_logistic_sections(owner, add, W.WIRE_CONFIG * hop_decay, "circuit_network")
              M.extract_from_inventories(owner, add, W.WIRE_CONTENTS * hop_decay, "circuit_network", MAX_WIRE_CHEST_ITEMS)
            end
            if mode == "fluid" or mode == "both" then
              M.extract_from_fluidbox(owner, add, W.WIRE_CONTENTS * hop_decay, W.WIRE_CONFIG * hop_decay, "circuit_network", "circuit_network")
            end
            if inspected_count >= MAX_WIRE_ENTITIES then
              return false
            end
          end
          return true
        end,
      }) --[[@as integer]]
      visited_nodes = visited_nodes + step_count
    end
  end
end

return M
