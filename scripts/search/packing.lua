-- Mod-agnostic reversible packing/unpacking and gas compression/decompression graph.
-- Lazily derived from prototypes.recipe (read-only module cache; MP-safe, zero storage mutation).

local M = {}

---@type boolean
local index_built = false
---@type table<string, boolean>
local conversion_recipes = {}
---@type table<string, table[]>
local complementary_map = {}

---@param prod any
---@return number?
local function exact_product_amount(prod)
  if not prod then
    return nil
  end
  if prod.amount_min ~= nil or prod.amount_max ~= nil then
    return nil
  end
  local prob = prod.probability
  if prob ~= nil and prob < 0.999 then
    return nil
  end
  local amt = prod.amount
  if type(amt) ~= "number" or amt <= 0 then
    return nil
  end
  return amt
end

---@param tbl table<string, table[]>
---@param key string
---@param edge table
local function push_edge(tbl, key, edge)
  local list = tbl[key]
  if not list then
    list = {}
    tbl[key] = list
  end
  list[#list + 1] = edge
end

---@param from_key string
---@param entry table
local function add_complementary(from_key, entry)
  local list = complementary_map[from_key]
  if not list then
    complementary_map[from_key] = { entry }
    return
  end
  for _, existing in ipairs(list) do
    if existing.type == entry.type and existing.name == entry.name then
      return
    end
  end
  list[#list + 1] = entry
end

local function build_index()
  if index_built then
    return
  end
  index_built = true
  conversion_recipes = {}
  complementary_map = {}

  -- pack_edges[from_key -> to_key] list, keyed by from_key .. "\0" .. to_key
  ---@type table<string, table[]>
  local pack_edges = {}
  ---@type table<string, table[]>
  local unpack_edges = {}

  for _, rec in pairs(prototypes.recipe) do
    local ings = rec.ingredients
    local prods = rec.products
    if ings and prods then
      local ning = #ings
      local nprod = #prods

      -- Direct 1<->1 same-type edges (e.g. Nullius boxing/unboxing, gas compression/decompression).
      if ning == 1 and nprod == 1 then
        local ing = ings[1]
        local prod = prods[1]
        local itype = ing.type
        local ptype = prod.type
        if (itype == "item" or itype == "fluid")
          and itype == ptype
          and ing.name
          and prod.name
          and ing.name ~= prod.name
          and type(ing.amount) == "number"
          and ing.amount > 0
        then
          local prod_amt = exact_product_amount(prod)
          if prod_amt then
            local ikey = itype .. "/" .. ing.name
            local pkey = ptype .. "/" .. prod.name
            if ing.amount > prod_amt then
              push_edge(pack_edges, ikey .. "\0" .. pkey, {
                recipe = rec.name,
                ratio = ing.amount / prod_amt,
                catalyst_key = nil,
                from_type = itype,
                from_name = ing.name,
                to_type = ptype,
                to_name = prod.name,
              })
            elseif prod_amt > ing.amount then
              push_edge(unpack_edges, ikey .. "\0" .. pkey, {
                recipe = rec.name,
                ratio = prod_amt / ing.amount,
                catalyst_key = nil,
                from_type = itype,
                from_name = ing.name,
                to_type = ptype,
                to_name = prod.name,
              })
            end
          end
        end
      -- Catalyst 1<->1 item packing edges (e.g. Deadlock crating: k*A + C -> B, B -> k*A + C).
      elseif ning == 2 and nprod == 1 then
        local prod = prods[1]
        local prod_amt = exact_product_amount(prod)
        if prod.type == "item" and prod.name and prod_amt == 1
          and ings[1].type == "item" and ings[2].type == "item"
        then
          for i = 1, 2 do
            local a = ings[i]
            local c = ings[3 - i]
            if a.name and c.name and a.name ~= prod.name and c.name ~= prod.name
              and type(a.amount) == "number" and a.amount > 1
              and type(c.amount) == "number" and c.amount > 0
            then
              local ikey = "item/" .. a.name
              local pkey = "item/" .. prod.name
              push_edge(pack_edges, ikey .. "\0" .. pkey, {
                recipe = rec.name,
                ratio = a.amount,
                catalyst_key = c.name .. ":" .. tostring(c.amount),
                from_type = "item",
                from_name = a.name,
                to_type = "item",
                to_name = prod.name,
              })
            end
          end
        end
      elseif ning == 1 and nprod == 2 then
        local ing = ings[1]
        if ing.type == "item" and ing.name and ing.amount == 1
          and prods[1].type == "item" and prods[2].type == "item"
        then
          for i = 1, 2 do
            local a = prods[i]
            local c = prods[3 - i]
            local a_amt = exact_product_amount(a)
            local c_amt = exact_product_amount(c)
            if a.name and c.name and a.name ~= ing.name and c.name ~= ing.name
              and a_amt and a_amt > 1 and c_amt and c_amt > 0
            then
              local ikey = "item/" .. ing.name
              local pkey = "item/" .. a.name
              push_edge(unpack_edges, ikey .. "\0" .. pkey, {
                recipe = rec.name,
                ratio = a_amt,
                catalyst_key = c.name .. ":" .. tostring(c_amt),
                from_type = "item",
                from_name = ing.name,
                to_type = "item",
                to_name = a.name,
              })
            end
          end
        end
      end
    end
  end

  -- Match reversible pack (A -> B) and unpack (B -> A) pairs.
  for pair_key, p_list in pairs(pack_edges) do
    local sep = string.find(pair_key, "\0", 1, true)
    if sep then
      local a_key = string.sub(pair_key, 1, sep - 1)
      local b_key = string.sub(pair_key, sep + 1)
      local u_list = unpack_edges[b_key .. "\0" .. a_key]
      if u_list then
        for _, pe in ipairs(p_list) do
          for _, ue in ipairs(u_list) do
            if pe.catalyst_key == ue.catalyst_key
              and pe.ratio > 0
              and (math.abs(pe.ratio - ue.ratio) / pe.ratio) < 0.01
            then
              conversion_recipes[pe.recipe] = true
              conversion_recipes[ue.recipe] = true
              add_complementary(a_key, {
                type = pe.to_type,
                name = pe.to_name,
                ratio = pe.ratio,
                direction = "packed",
                pack_recipe = pe.recipe,
                unpack_recipe = ue.recipe,
              })
              add_complementary(b_key, {
                type = pe.from_type,
                name = pe.from_name,
                ratio = ue.ratio,
                direction = "unpacked",
                pack_recipe = pe.recipe,
                unpack_recipe = ue.recipe,
              })
            end
          end
        end
      end
    end
  end
end

--- Return true if `recipe_name` belongs to a reversible packing/unpacking or compression pair.
---@param recipe_name? string
---@return boolean
function M.is_conversion_recipe(recipe_name)
  if not recipe_name then
    return false
  end
  build_index()
  return conversion_recipes[recipe_name] == true
end

--- Return complementary packed/unpacked forms for `(sig_type, sig_name)`, or nil if none.
---@param sig_type? string
---@param sig_name? string
---@return table[]?
function M.get_complementary(sig_type, sig_name)
  if not (sig_type and sig_name) then
    return nil
  end
  build_index()
  return complementary_map[sig_type .. "/" .. sig_name]
end

--- Return the packing recipe name when `(sig_type, sig_name)` is the packed side of a reversible pair.
---@param sig_type? string
---@param sig_name? string
---@return string?
function M.get_pack_recipe_name(sig_type, sig_name)
  local list = M.get_complementary(sig_type, sig_name)
  if not list then
    return nil
  end
  for _, entry in ipairs(list) do
    if entry.direction == "unpacked" and entry.pack_recipe then
      return entry.pack_recipe
    end
  end
  return nil
end

--- Return true if `(sig_type, sig_name)` is the packed/compressed side of a reversible pair.
---@param sig_type? string
---@param sig_name? string
---@return boolean
function M.is_packed(sig_type, sig_name)
  return M.get_pack_recipe_name(sig_type, sig_name) ~= nil
end

--- Return the first unlocked complementary packed/unpacked form for `(sig_type, sig_name)`, or nil.
---@param sig_type? string
---@param sig_name? string
---@param force? ForceID
---@return table?
function M.get_unlocked_complementary(sig_type, sig_name, force)
  local list = M.get_complementary(sig_type, sig_name)
  if not list then
    return nil
  end
  local f = nil
  if type(force) == "string" or type(force) == "number" then
    f = game.forces[force]
  else
    f = force --[[@as LuaForce?]]
  end
  if not (f and f.valid) then
    return list[1]
  end
  for _, entry in ipairs(list) do
    local pr = f.recipes[entry.pack_recipe]
    local ur = f.recipes[entry.unpack_recipe]
    if (pr ~= nil and pr.enabled) or (ur ~= nil and ur.enabled) then
      return entry
    end
  end
  return nil
end

return M
