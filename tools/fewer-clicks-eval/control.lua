-- Dev-only leave-one-out context_search evaluator for Fewer Clicks.
-- Runs once on tick 1 and outputs script-output/fewer-clicks-eval.json.

local MAX_PER_CATEGORY = 1000
local MAX_EXAMPLES = 12
local SEARCH_RADIUS = 24
local MAX_SUGGESTIONS = 16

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

local GENERIC_TYPES = {
  "transport-belt",
  "assembling-machine",
  "furnace",
  "boiler",
  "mining-drill",
  "lamp",
  "offshore-pump",
  "power-switch",
  "train-stop",
}

local BELT_TYPES = {
  "transport-belt",
  "underground-belt",
  "splitter",
  "lane-splitter",
}

local HUB_NAMES = {
  ["cybersyn2-combinator"] = true,
  ["cybersyn-combinator"] = true,
  ["logistic-train-stop-input"] = true,
}

local function extract_filter_name(f)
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
    if type(n) == "table" or type(n) == "userdata" then
      return type(n.name) == "string" and n.name or nil
    end
  end
  return nil
end

local function is_valid_item_or_fluid(stype, sname)
  if not sname or (stype ~= "item" and stype ~= "fluid") then
    return false
  end
  return prototypes[stype] and prototypes[stype][sname] ~= nil
end

local function add_truth(truth_map, truth_list, stype, sname)
  if not is_valid_item_or_fluid(stype, sname) then
    return
  end
  local key = stype .. "/" .. sname
  if not truth_map[key] then
    truth_map[key] = true
    truth_list[#truth_list + 1] = key
  end
end

local function get_wire_info(ent)
  local is_comb = (ent.type == "arithmetic-combinator" or ent.type == "decider-combinator")
  local wire_ids = is_comb and COMBINATOR_WIRE_IDS or CIRCUIT_WIRE_IDS
  local max_sig = 0
  local has_wire = false

  for _, cid in ipairs(wire_ids) do
    local ok_conn, conn = pcall(function() return ent.get_wire_connector(cid, false) end)
    if ok_conn and conn and conn.valid and (conn.connection_count or 0) > 0 then
      has_wire = true
    end
    local ok_net, net = pcall(function() return ent.get_circuit_network(cid) end)
    if ok_net and net and net.valid and net.signals then
      local c = #net.signals
      if c > max_sig then
        max_sig = c
      end
    end
  end

  local wclass
  if not has_wire then
    wclass = "unwired"
  elseif max_sig == 0 then
    wclass = "wired_zero"
  elseif max_sig <= 24 then
    wclass = "wired_small"
  elseif max_sig <= 64 then
    wclass = "wired_med"
  else
    wclass = "wired_huge"
  end
  return wclass, max_sig, has_wire
end

local function has_station_hub_on_wire(comb)
  local visited = {}
  local queue = {}
  for _, cid in ipairs(CIRCUIT_WIRE_IDS) do
    local ok, conn = pcall(function() return comb.get_wire_connector(cid, false) end)
    if ok and conn and conn.valid and (conn.connection_count or 0) > 0 then
      queue[#queue + 1] = conn
    end
  end
  local head = 1
  local steps = 0
  while head <= #queue and steps < 64 do
    local conn = queue[head]
    head = head + 1
    if conn and conn.valid and conn.owner and conn.owner.valid then
      local owner = conn.owner
      local key = tostring(owner.unit_number or tostring(owner)) .. ":" .. tostring(conn.wire_connector_id)
      if not visited[key] then
        visited[key] = true
        steps = steps + 1
        if owner ~= comb and HUB_NAMES[owner.name] then
          return true
        end
        if conn.connections then
          for _, edge in ipairs(conn.connections) do
            if edge.target and edge.target.valid and edge.target.wire_type == conn.wire_type then
              queue[#queue + 1] = edge.target
            end
          end
        end
      end
    end
  end
  return false
end

local function count_belt_distinct_items(belt)
  local seen = {}
  local count = 0
  local max_idx = belt.get_max_transport_line_index()
  for i = 1, max_idx do
    local line = belt.get_transport_line(i)
    if line and line.valid then
      for _, st in ipairs(line.get_contents()) do
        if st.name and not seen[st.name] then
          seen[st.name] = true
          count = count + 1
        end
      end
    end
  end
  return count
end

local function check_sushi_and_context(ent)
  local max_belt_items = 0
  local function scan_belts_at(pos, r)
    local belts = ent.surface.find_entities_filtered({
      area = { { pos.x - r, pos.y - r }, { pos.x + r, pos.y + r } },
      type = BELT_TYPES,
    })
    for _, b in ipairs(belts) do
      local n = count_belt_distinct_items(b)
      if n > max_belt_items then
        max_belt_items = n
      end
    end
  end

  if ent.type == "inserter" then
    if ent.pickup_position then
      scan_belts_at(ent.pickup_position, 0.8)
    end
    if ent.drop_position then
      scan_belts_at(ent.drop_position, 0.8)
    end
  else
    scan_belts_at(ent.position, 2.2)
  end

  local is_sushi = max_belt_items >= 3
  local ctx_parts = {}
  if ent.type == "inserter" then
    local function desc_target(t, label)
      if not (t and t.valid) then
        return
      end
      local s = label .. "=" .. t.name
      local ok, rec = pcall(function() return t.get_recipe() end)
      if ok and rec then
        s = s .. "[" .. rec.name .. "]"
      end
      ctx_parts[#ctx_parts + 1] = s
    end
    desc_target(ent.pickup_target, "in")
    desc_target(ent.drop_target, "out")
  end
  if max_belt_items > 0 then
    ctx_parts[#ctx_parts + 1] = "belt_items=" .. tostring(max_belt_items)
  end

  return is_sushi, table.concat(ctx_parts, " ")
end

local function classify_tags(ent, category)
  local tags = {}
  local wclass, max_sig = get_wire_info(ent)
  tags[wclass] = true

  local is_sushi, ctx_str = check_sushi_and_context(ent)
  if is_sushi then
    tags.sushi = true
  end

  if category == "logistic_chest" then
    tags.logistic = true
  else
    local cb = ent.get_control_behavior()
    if cb and cb.valid then
      local ok_l, len = pcall(function() return cb.connect_to_logistic_network end)
      if ok_l and len then
        tags.logistic = true
      end
    end
  end

  if category == "constant_combinator" and has_station_hub_on_wire(ent) then
    tags.station = true
  end

  return tags, wclass, max_sig, ctx_str
end

local function init_bucket()
  return {
    count = 0,
    total_found = 0,
    total_targets = 0,
    top1 = 0,
    top4 = 0,
    top8 = 0,
    top16 = 0,
    mrr_sum = 0,
    recall16_sum = 0,
    target_hits_16 = 0,
  }
end

local function add_sample(bucket, truth_list, best_rank, hits_16)
  bucket.count = bucket.count + 1
  bucket.total_targets = bucket.total_targets + #truth_list
  bucket.target_hits_16 = bucket.target_hits_16 + hits_16
  bucket.recall16_sum = bucket.recall16_sum + (hits_16 / #truth_list)
  if best_rank then
    bucket.mrr_sum = bucket.mrr_sum + (1 / best_rank)
    if best_rank == 1 then
      bucket.top1 = bucket.top1 + 1
    end
    if best_rank <= 4 then
      bucket.top4 = bucket.top4 + 1
    end
    if best_rank <= 8 then
      bucket.top8 = bucket.top8 + 1
    end
    if best_rank <= 16 then
      bucket.top16 = bucket.top16 + 1
    end
  end
end

local function collect_samples_for_surface(surface, out_by_cat)
  local function push(cat, ent, mode, truth_list)
    if #truth_list == 0 then
      return
    end
    local rec = out_by_cat[cat]
    rec[#rec + 1] = {
      entity = ent,
      mode = mode,
      truth = truth_list,
    }
  end

  -- Inserters (split into filter and circuit/logistic condition)
  for _, ent in ipairs(surface.find_entities_filtered({ type = "inserter" })) do
    local fcount = ent.filter_slot_count or 0
    if fcount > 0 and ent.use_filters then
      local tm, tl = {}, {}
      for i = 1, fcount do
        local ok, raw = pcall(function() return ent.get_filter(i) end)
        if not ok then
          break
        end
        local fname = extract_filter_name(raw)
        if fname then
          add_truth(tm, tl, "item", fname)
        end
      end
      push("inserter_filter", ent, "item", tl)
    end

    local cb = ent.get_control_behavior()
    if cb and cb.valid then
      local tm, tl = {}, {}
      if cb.circuit_enable_disable and cb.circuit_condition and cb.circuit_condition.first_signal then
        local sig = cb.circuit_condition.first_signal
        add_truth(tm, tl, sig.type or "item", sig.name)
      end
      if cb.connect_to_logistic_network and cb.logistic_condition and cb.logistic_condition.first_signal then
        local sig = cb.logistic_condition.first_signal
        add_truth(tm, tl, sig.type or "item", sig.name)
      end
      push("inserter_cond", ent, "item", tl)
    end
  end

  -- Pumps
  for _, ent in ipairs(surface.find_entities_filtered({ type = "pump" })) do
    local tm, tl = {}, {}
    if (ent.fluids_count or 0) >= 1 then
      local ok, flt = pcall(function() return ent.get_fluid_filter(1) end)
      if ok and flt and flt.name then
        add_truth(tm, tl, "fluid", flt.name)
      end
    end
    local cb = ent.get_control_behavior()
    if cb and cb.valid and cb.circuit_enable_disable and cb.circuit_condition and cb.circuit_condition.first_signal then
      local sig = cb.circuit_condition.first_signal
      if (sig.type or "item") == "fluid" then
        add_truth(tm, tl, "fluid", sig.name)
      end
    end
    push("pump", ent, "fluid", tl)
  end

  -- Splitters
  for _, ent in ipairs(surface.find_entities_filtered({ type = { "splitter", "lane-splitter" } })) do
    if ent.splitter_filter then
      local fname = extract_filter_name(ent.splitter_filter)
      if fname then
        local tm, tl = {}, {}
        add_truth(tm, tl, "item", fname)
        push("splitter", ent, "item", tl)
      end
    end
  end

  -- Loaders
  for _, ent in ipairs(surface.find_entities_filtered({ type = { "loader", "loader-1x1" } })) do
    local fcount = ent.filter_slot_count or 0
    if fcount > 0 then
      local tm, tl = {}, {}
      for i = 1, fcount do
        local ok, raw = pcall(function() return ent.get_filter(i) end)
        if not ok then
          break
        end
        local fname = extract_filter_name(raw)
        if fname then
          add_truth(tm, tl, "item", fname)
        end
      end
      push("loader", ent, "item", tl)
    end
  end

  -- Logistic chests (requester / buffer)
  for _, ent in ipairs(surface.find_entities_filtered({ type = "logistic-container" })) do
    local proto = ent.prototype
    if proto and (proto.logistic_mode == "requester" or proto.logistic_mode == "buffer") then
      local ok, secs = pcall(function() return ent.get_logistic_sections() end)
      if ok and secs and secs.valid and secs.sections then
        local tm, tl = {}, {}
        for _, sec in ipairs(secs.sections) do
          if sec.active and sec.filters then
            for _, flt in ipairs(sec.filters) do
              if flt.value and flt.value.name and (flt.min or 0) > 0 then
                add_truth(tm, tl, flt.value.type or "item", flt.value.name)
              end
            end
          end
        end
        push("logistic_chest", ent, "item", tl)
      end
    end
  end

  -- Constant combinators
  for _, ent in ipairs(surface.find_entities_filtered({ type = "constant-combinator" })) do
    if not string.find(ent.name, "cybersyn", 1, true) then
      local cb = ent.get_control_behavior()
      if cb and cb.valid and cb.sections then
        local tm, tl = {}, {}
        for _, sec in ipairs(cb.sections) do
          if sec.active and sec.filters then
            for _, flt in ipairs(sec.filters) do
              if flt.value and flt.value.name then
                add_truth(tm, tl, flt.value.type or "item", flt.value.name)
              end
            end
          end
        end
        push("constant_combinator", ent, "both", tl)
      end
    end
  end

  -- Logic combinators
  for _, ent in ipairs(surface.find_entities_filtered({ type = { "arithmetic-combinator", "decider-combinator" } })) do
    if not string.find(ent.name, "cybersyn", 1, true)
      and not string.find(ent.name, "ltn", 1, true)
      and not string.find(ent.name, "logistic%-train")
    then
      local cb = ent.get_control_behavior()
      if cb and cb.valid and cb.parameters then
        local params = cb.parameters
        local tm, tl = {}, {}
        if ent.type == "arithmetic-combinator" then
          for _, sig in ipairs({ params.first_signal, params.second_signal, params.output_signal }) do
            if sig and sig.name then
              add_truth(tm, tl, sig.type or "item", sig.name)
            end
          end
        else
          if params.conditions then
            for _, c in ipairs(params.conditions) do
              if c.first_signal and c.first_signal.name then
                add_truth(tm, tl, c.first_signal.type or "item", c.first_signal.name)
              end
              if c.second_signal and c.second_signal.name then
                add_truth(tm, tl, c.second_signal.type or "item", c.second_signal.name)
              end
            end
          end
          if params.outputs then
            for _, o in ipairs(params.outputs) do
              if o.signal and o.signal.name then
                add_truth(tm, tl, o.signal.type or "item", o.signal.name)
              end
            end
          end
          if params.else_outputs then
            for _, o in ipairs(params.else_outputs) do
              if o.signal and o.signal.name then
                add_truth(tm, tl, o.signal.type or "item", o.signal.name)
              end
            end
          end
        end
        push("logic_combinator", ent, "both", tl)
      end
    end
  end

  -- Generic circuit/logistic entities
  for _, ent in ipairs(surface.find_entities_filtered({ type = GENERIC_TYPES })) do
    local cb = ent.get_control_behavior()
    if cb and cb.valid then
      local tm, tl = {}, {}
      local ok_ce, ce = pcall(function() return cb.circuit_enable_disable end)
      local ok_cc, cc = pcall(function() return cb.circuit_condition end)
      if ((ok_ce and ce) or ent.type == "lamp") and ok_cc and cc and cc.first_signal and cc.first_signal.name then
        add_truth(tm, tl, cc.first_signal.type or "item", cc.first_signal.name)
      end
      local ok_le, le = pcall(function() return cb.connect_to_logistic_network end)
      local ok_lc, lc = pcall(function() return cb.logistic_condition end)
      if ok_le and le and ok_lc and lc and lc.first_signal and lc.first_signal.name then
        add_truth(tm, tl, lc.first_signal.type or "item", lc.first_signal.name)
      end
      push("generic_cond", ent, "both", tl)
    end
  end
end

local function sample_list(list, cap)
  if #list <= cap then
    return list
  end
  local out = {}
  local step = #list / cap
  for i = 0, cap - 1 do
    local idx = math.floor(i * step) + 1
    if idx <= #list then
      out[#out + 1] = list[idx]
    end
  end
  return out
end

local function run_eval()
  script.on_nth_tick(1, nil)

  local categories = {
    "inserter_filter",
    "inserter_cond",
    "pump",
    "splitter",
    "loader",
    "logistic_chest",
    "constant_combinator",
    "logic_combinator",
    "generic_cond",
  }

  local by_cat = {}
  for _, c in ipairs(categories) do
    by_cat[c] = {}
  end

  for _, surface in pairs(game.surfaces) do
    collect_samples_for_surface(surface, by_cat)
  end

  local overall = init_bucket()
  local cat_stats = {}
  local strata_stats = {}
  local examples_by_cat = {}

  local prof = helpers.create_profiler()
  local eval_count = 0

  for _, cat in ipairs(categories) do
    local full = by_cat[cat]
    local sampled = sample_list(full, MAX_PER_CATEGORY)
    local b = init_bucket()
    b.total_found = #full
    cat_stats[cat] = b

    local misses = {}
    local low_ranks = {}

    for _, item in ipairs(sampled) do
      local ent = item.entity
      if ent and ent.valid then
        eval_count = eval_count + 1
        local cands = remote.call(
          "fewer-clicks",
          "find_candidates",
          ent,
          item.mode,
          SEARCH_RADIUS,
          MAX_SUGGESTIONS,
          { skip_self_config = true }
        )

        local rank_by_key = {}
        for idx, c in ipairs(cands) do
          rank_by_key[c.type .. "/" .. c.name] = idx
        end

        local best_rank = nil
        local hits_16 = 0
        for _, tkey in ipairs(item.truth) do
          local r = rank_by_key[tkey]
          if r then
            hits_16 = hits_16 + 1
            if not best_rank or r < best_rank then
              best_rank = r
            end
          end
        end

        local tags, wclass, max_sig, ctx_str = classify_tags(ent, cat)
        overall.total_found = overall.total_found + 1
        add_sample(overall, item.truth, best_rank, hits_16)
        add_sample(b, item.truth, best_rank, hits_16)

        for tag_name, active in pairs(tags) do
          if active then
            if not strata_stats[tag_name] then
              strata_stats[tag_name] = init_bucket()
            end
            add_sample(strata_stats[tag_name], item.truth, best_rank, hits_16)
          end
        end

        if (best_rank == nil or best_rank > 4) and (#misses + #low_ranks < MAX_EXAMPLES * 2) then
          local top6 = {}
          for j = 1, math.min(6, #cands) do
            local c = cands[j]
            local rstrs = {}
            if c.reasons then
              for _, rr in ipairs(c.reasons) do
                rstrs[#rstrs + 1] = rr.kind .. (rr.count and rr.count > 1 and ("*" .. rr.count) or "")
              end
            end
            top6[#top6 + 1] = {
              sig = c.type .. "/" .. c.name,
              score = math.floor((c.score or 0) * 10 + 0.5) / 10,
              reasons = table.concat(rstrs, ","),
            }
          end
          local truth_trunc = {}
          for j = 1, math.min(6, #item.truth) do
            truth_trunc[j] = item.truth[j]
          end
          local ex = {
            name = ent.name,
            pos = { math.floor(ent.position.x), math.floor(ent.position.y) },
            best_rank = best_rank or -1,
            wire = wclass .. "(" .. tostring(max_sig) .. ")",
            tags = tags,
            truth = truth_trunc,
            truth_count = #item.truth,
            top6 = top6,
            context = ctx_str,
          }
          if not best_rank and #misses < MAX_EXAMPLES then
            misses[#misses + 1] = ex
          elseif best_rank and best_rank > 4 and #low_ranks < MAX_EXAMPLES then
            low_ranks[#low_ranks + 1] = ex
          end
        end
      end
    end

    local combined = {}
    for _, ex in ipairs(misses) do
      if #combined < MAX_EXAMPLES then
        combined[#combined + 1] = ex
      end
    end
    for _, ex in ipairs(low_ranks) do
      if #combined < MAX_EXAMPLES then
        combined[#combined + 1] = ex
      end
    end
    examples_by_cat[cat] = combined
  end

  prof.stop()
  log({ "", "FEWER_CLICKS_EVAL: evaluated=", tostring(eval_count), " time=", prof })

  local report = {
    eval_count = eval_count,
    overall = overall,
    categories = cat_stats,
    strata = strata_stats,
    examples = examples_by_cat,
  }
  helpers.write_file("fewer-clicks-eval.json", helpers.table_to_json(report), false)
end

script.on_nth_tick(1, run_eval)
