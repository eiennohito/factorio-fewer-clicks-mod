-- Context-aware item & fluid candidate discovery for Fewer Clicks.
-- Purely event-driven (zero on_tick); supports connected entities and partial builds.

local entity_util = require("scripts.common.entity_util")
local wire_util = require("scripts.common.wire_util")
local scorer = require("scripts.search.scorer")
local recipes = require("scripts.search.recipes")
local extractors = require("scripts.search.extractors")
local hubs = require("scripts.station.hubs")

local M = {}

local W = scorer.W
local MAX_RECENT_PER_KIND = 10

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

local function point_in_box(pos, box, pad)
  if not (pos and box and box.left_top and box.right_bottom) then
    return false
  end
  return pos.x >= box.left_top.x - pad
    and pos.x <= box.right_bottom.x + pad
    and pos.y >= box.left_top.y - pad
    and pos.y <= box.right_bottom.y + pad
end

local function inspect_near_point(surface, pos, r, types, mode, add, role, seen_ents)
  local nearby = surface.find_entities_filtered({
    area = { { pos.x - r, pos.y - r }, { pos.x + r, pos.y + r } },
    type = types,
  })
  for _, ent in ipairs(nearby) do
    local k = entity_util.entity_key(ent)
    if not seen_ents[k] then
      seen_ents[k] = true
      extractors.extract_from_entity_direct(ent, mode, add, role)
    end
  end
end

local function inspect_chest_neighbors(surface, entity, pos, mode, add, visit_direct, seen_direct_ents)
  local box = entity.bounding_box
  local far_types = (mode == "both") and DIRECT_NEIGHBOR_BOTH_TYPES or DIRECT_NEIGHBOR_ITEM_TYPES
  local near_types = (mode == "both") and DIRECT_NEIGHBOR_BOTH_TYPES or DIRECT_NEIGHBOR_CHEST_TYPES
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
      seen_direct_ents[entity_util.entity_key(ins)] = true
      extractors.extract_existing_filters(ins, add, W.DIRECT_FILTER, "direct_filter")
      if from_chest then
        local drop = ins.drop_target
        if drop and drop.valid and drop ~= entity then
          visit_direct(drop, "drop")
        elseif ins.drop_position then
          inspect_near_point(surface, ins.drop_position, 0.7, far_types, mode, add, "drop", seen_direct_ents)
        end
      end
      if to_chest then
        local pickup = ins.pickup_target
        if pickup and pickup.valid and pickup ~= entity then
          visit_direct(pickup, "pickup")
        elseif ins.pickup_position then
          inspect_near_point(surface, ins.pickup_position, 0.7, far_types, mode, add, "pickup", seen_direct_ents)
        end
      end
    end
  end

  inspect_near_point(surface, pos, 2.5, near_types, mode, add, nil, seen_direct_ents)
end

--- Record a recently used item or fluid into the player's MRU history.
function M.record_recent(storage_tbl, player_index, sig_type, sig_name)
  sig_name = entity_util.extract_filter_name(sig_name)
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
  local etype = entity_util.effective_type(entity)
  if not recipes.CRAFTING_TYPES[etype] then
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

--- Find ranked, deduplicated item or fluid candidates for an entity.
---@param entity LuaEntity?
---@param mode "item"|"fluid"|"both"
---@param radius? number
---@param max_count? integer
---@param recent_list? table
---@param opts? table
---@return table[]
---@return boolean
function M.find_candidates(entity, mode, radius, max_count, recent_list, opts)
  if not (entity and entity.valid) then
    return {}, false
  end

  local skip_self = (opts and opts.skip_self_config) == true
  local etype = entity_util.effective_type(entity)
  ---@type boolean|"all"|"wire"
  local allow_virtual = false
  if etype == "constant-combinator" or etype == "decider-combinator" or etype == "arithmetic-combinator" then
    allow_virtual = "all"
  elseif etype ~= "splitter" and etype ~= "lane-splitter" and wire_util.has_circuit_wire(entity) then
    allow_virtual = "wire"
  end
  local add, finalize, has_candidate, candidate_count = scorer.make_collector(mode, max_count, allow_virtual)
  local surface = entity.surface
  local pos = entity.position
  local seen_direct_ents = { [entity_util.entity_key(entity)] = true }

  local function visit_direct(ent, role)
    if not (ent and ent.valid) then
      return
    end
    local k = entity_util.entity_key(ent)
    if not seen_direct_ents[k] then
      seen_direct_ents[k] = true
      extractors.extract_from_entity_direct(ent, mode, add, role)
    end
  end

  -- Tier 0: Opened entity itself.
  if not skip_self then
    extractors.extract_existing_filters(entity, add, W.SELF_CONFIG, "self_config")
    extractors.extract_from_constant_combinator(entity, add, W.SELF_CONFIG, "self_config")
  end
  extractors.extract_from_recipe(entity, add, W.SELF_RECIPE, W.SELF_RECIPE, "direct_recipe")
  if mode == "fluid" or mode == "both" then
    extractors.extract_from_fluidbox(entity, add, W.DIRECT_FLUID, skip_self and 0 or W.SELF_CONFIG, "direct_contents", "self_config")
  end
  if mode == "item" or mode == "both" then
    extractors.extract_from_inventories(entity, add, W.DIRECT_CONTENTS, "direct_contents")
    extractors.extract_from_belts_with_neighbours(entity, add, W.DIRECT_BELT, W.NEIGHBOR_BELT)
    if not skip_self then
      extractors.extract_from_logistic_sections(entity, add, W.SELF_CONFIG, "self_config")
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
      inspect_chest_neighbors(surface, entity, pos, mode, add, visit_direct, seen_direct_ents)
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
    if etype == "logistic-container" then
      inspect_chest_neighbors(surface, entity, pos, mode, add, visit_direct, seen_direct_ents)
    else
      inspect_near_point(surface, pos, 2.5, DIRECT_NEIGHBOR_BOTH_TYPES, mode, add, nil, seen_direct_ents)
    end
  end

  -- Tier 1.5: Entities wired onto the same red/green circuit network (bounded BFS).
  extractors.extract_from_circuit_network_entities(entity, mode, add)

  -- Train logistics hub network signals (e.g. Cybersyn 1/2, LTN) on constant and decider combinators.
  if etype == "constant-combinator" or etype == "decider-combinator" then
    local net_sigs = hubs.find_network_signals(entity)
    for _, vname in ipairs(net_sigs) do
      add("virtual", vname, W.DIRECT_FILTER, "station_network")
    end
  end

  -- Tier 2: Bounded area search for partial builds (distant machines stack with distance decay).
  if radius and radius > 0 then
    if mode == "both" then
      local net_ing = recipes.find_nearby_block_ingredients(entity, radius)
      for _, ing in ipairs(net_ing) do
        add(ing.type, ing.name, W.AREA_NET_INPUT, "area_net_input")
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
      if not seen_direct_ents[entity_util.entity_key(ent)] then
        local dx = ent.position.x - pos.x
        local dy = ent.position.y - pos.y
        local dist = math.sqrt(dx * dx + dy * dy)
        local decay = 1 / (1 + dist / 8)
        extractors.extract_from_entity_area(ent, mode, add, decay)
      end
    end
  end

  -- Tier 3: Passive recent history (bridges longer distances with zero manual effort).
  if recent_list then
    if mode == "both" then
      local items = recent_list.item or {}
      local fluids = recent_list.fluid or {}
      for i, name in ipairs(items) do
        add("item", name, math.max(1, W.RECENT_BASE - i), "recent")
      end
      for i, name in ipairs(fluids) do
        add("fluid", name, math.max(1, W.RECENT_BASE - i), "recent")
      end
    else
      for i, name in ipairs(recent_list) do
        add(mode, name, math.max(1, W.RECENT_BASE - i), "recent")
      end
    end
  end

  -- Tier 3.5: Live circuit wire signals (scaled / boosted so huge Py/logistic networks don't flood).
  extractors.extract_from_circuit_wires(entity, mode, max_count, add, has_candidate, candidate_count)

  return finalize()
end

-- Re-export recipe helpers for ergonomic caller imports.
M.find_nearby_block_ingredients = recipes.find_nearby_block_ingredients
M.collect_nearby_recipes = recipes.collect_nearby_recipes
M.find_recipe_fast = recipes.find_recipe_fast
M.find_recipe_for_signal = recipes.find_recipe_for_signal
M.find_recipe_for_item = recipes.find_recipe_for_item

return M
