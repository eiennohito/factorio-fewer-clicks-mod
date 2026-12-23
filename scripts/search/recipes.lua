-- Recipe lookup and nearby crafting-block ingredient discovery for Fewer Clicks.

local entity_util = require("scripts.common.entity_util")
local packing = require("scripts.search.packing")

local M = {}

M.CRAFTING_TYPES = {
  ["assembling-machine"] = true,
  ["furnace"] = true,
  ["rocket-silo"] = true,
}

--- Return the active (or furnace previous) recipe for a crafting machine entity.
---@param ent LuaEntity
---@return LuaRecipe|LuaRecipePrototype|nil
function M.get_machine_recipe(ent)
  local etype = entity_util.effective_type(ent)
  if not M.CRAFTING_TYPES[etype] then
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
    if not entity_util.is_hidden_entity(m) then
      local dx = m.position.x - pos.x
      local dy = m.position.y - pos.y
      with_dist[#with_dist + 1] = { ent = m, d2 = dx * dx + dy * dy }
    end
  end
  table.sort(with_dist, function(a, b) return a.d2 < b.d2 end)

  local all_ingredients = {}
  local seen_ing = {}
  local produced = {}

  for _, item in ipairs(with_dist) do
    local recipe = M.get_machine_recipe(item.ent)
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
    if not entity_util.is_hidden_entity(m) then
      local dx = m.position.x - pos.x
      local dy = m.position.y - pos.y
      with_dist[#with_dist + 1] = { ent = m, d2 = dx * dx + dy * dy }
    end
  end
  table.sort(with_dist, function(a, b) return a.d2 < b.d2 end)

  for _, item in ipairs(with_dist) do
    local rec = M.get_machine_recipe(item.ent)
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
    if exact_force and exact_force.enabled
      and not packing.is_conversion_recipe(exact_force.name)
      and recipe_matches(exact_force, sig_type, sig_name, require_item_ingredients)
    then
      return exact_force
    end
  end
  local exact_proto = prototypes.recipe[sig_name]
  if exact_proto
    and not packing.is_conversion_recipe(exact_proto.name)
    and recipe_matches(exact_proto, sig_type, sig_name, require_item_ingredients)
  then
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

  -- Priority 3: Force-enabled real crafting recipes ranked by main_product and ingredient form match.
  if f and f.valid then
    local has_recycling_cat = prototypes.recipe_category and prototypes.recipe_category["recycling"] ~= nil
    local target_packed = packing.is_packed(sig_type, sig_name)
    local best_rec = nil
    local best_score = nil
    for _, rec in pairs(f.recipes) do
      if rec.enabled then
        local is_recycling = has_recycling_cat and rec.has_category("recycling")
        if not is_recycling
          and not packing.is_conversion_recipe(rec.name)
          and not string.find(rec.name, "%-recycling$")
          and not string.find(rec.name, "^empty%-.*%-barrel$")
        then
          if recipe_matches(rec, sig_type, sig_name, require_item_ingredients) then
            local proto = rec.prototype
            local mp = proto and proto.main_product
            local score = (mp and mp.type == sig_type and mp.name == sig_name) and 1000 or 0
            for _, ing in ipairs(rec.ingredients) do
              if (ing.type == "item" or ing.type == "fluid") and ing.name
                and packing.get_complementary(ing.type, ing.name) ~= nil
              then
                if packing.is_packed(ing.type, ing.name) == target_packed then
                  score = score + 1
                else
                  score = score - 1
                end
              end
            end
            if not best_rec or score > best_score or (score == best_score and rec.name < best_rec.name) then
              best_rec = rec
              best_score = score
            end
          end
        end
      end
    end
    if best_rec then
      return best_rec
    end

    -- Priority 4: Last-resort packing recipe fallback for packed raw items/fluids with no crafting recipe.
    local pack_rec_name = packing.get_pack_recipe_name(sig_type, sig_name)
    if pack_rec_name then
      local pack_rec = f.recipes[pack_rec_name]
      if pack_rec and pack_rec.enabled and recipe_matches(pack_rec, sig_type, sig_name, require_item_ingredients) then
        return pack_rec
      end
    end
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
