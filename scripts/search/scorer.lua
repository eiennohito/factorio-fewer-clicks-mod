-- Candidate scoring weights, saturation curves, and ranked collector for context search.

local entity_util = require("scripts.common.entity_util")

local M = {}

M.W = {
  SELF_CONFIG             = 1000, -- own existing filters, requests, circuit/logistic conditions, combinator slots
  SELF_RECIPE             = 700,  -- own recipe on an opened crafting machine
  DIRECT_RECIPE_PRIMARY   = 700,  -- directionally matched recipe side (drop->ingredients, pickup->products)
  DIRECT_RECIPE_SECONDARY = 160,  -- other side of directly connected recipe
  DIRECT_WIRE             = 420,  -- signals on connected red/green circuit wires
  DIRECT_FILTER           = 340,  -- filters/requests/combinator signals on directly connected entities
  DIRECT_FLUID            = 420,  -- direct fluidbox contents
  DIRECT_CONTENTS         = 380,  -- base weight for direct chest inventories (scaled by specificity)
  DIRECT_BELT             = 400,  -- base weight for direct belt items (scaled by specificity)
  NEIGHBOR_BELT           = 160,  -- base weight for 1-hop belt neighbours (scaled by specificity)
  AREA_NET_INPUT          = 180,  -- Tier 2 net external block ingredients (mode == "both")
  AREA_RECIPE             = 90,   -- Tier 2 nearby crafting machine recipe (distance-decayed)
  AREA_CONFIG             = 60,   -- Tier 2 nearby combinators / filters / requests (distance-decayed)
  AREA_CONTENTS           = 35,   -- Tier 2 nearby tank/pipe fluid contents (distance-decayed)
  WIRE_RECIPE             = 280,  -- connected circuit network entity recipe
  WIRE_CONFIG             = 240,  -- connected circuit network entity filters/combinator/requests
  WIRE_CONTENTS           = 160,  -- connected circuit network fluidbox / capped chest inventory
  HUGE_WIRE_BOOST         = 80,   -- confirmation boost on huge live circuit networks (>64 signals)
  HUGE_WIRE_FALLBACK      = 15,   -- fallback top-magnitude signals on huge live networks when sparse
  RECENT_BASE             = 20,   -- Tier 3 passive MRU (decays by index: max(1, 20 - i))
}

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

--- Create a stateful candidate collector for `mode` ("item"|"fluid"|"both") capped at `max_count`.
---@param mode "item"|"fluid"|"both"
---@param max_count? integer
---@return fun(sig_type: string?, sig_name: any, weight: number?, context_kind: string?) add
---@return fun(): table[] finalize
---@return fun(sig_type: string?, sig_name: any): boolean has_candidate
---@return fun(): integer candidate_count
function M.make_collector(mode, max_count)
  local entries = {}
  local entry_count = 0

  local function add(sig_type, sig_name, weight, context_kind)
    sig_name = entity_util.extract_filter_name(sig_name)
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
    sig_name = entity_util.extract_filter_name(sig_name)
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

return M
