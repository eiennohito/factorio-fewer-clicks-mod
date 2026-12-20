-- Request preset storage, pinning/locking/active invariants, robot stack size lookup,
-- and expression evaluation helpers for requester/buffer chests and constant combinators.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local request_expr = require("scripts.gui.request_expr")

local M = {}

M.DEFAULT_BUCKET = "chest"
M.BUCKET_COMBINATOR_ITEM = "combinator:item"
M.BUCKET_COMBINATOR_FLUID = "combinator:fluid"

--- Return the constant combinator preset bucket key for a signal type.
---@param sig_type? string
---@return string
function M.combinator_bucket_for_sig(sig_type)
  if sig_type == "fluid" then
    return M.BUCKET_COMBINATOR_FLUID
  end
  return M.BUCKET_COMBINATOR_ITEM
end

local function get_seeded_presets(bucket)
  if bucket == M.BUCKET_COMBINATOR_ITEM then
    return {
      { expr = "0", pin_a = false, pin_b = false, active = true, locked = false },
      { expr = "-40", pin_a = true, pin_b = true, active = false, locked = false },
    }
  end
  if bucket == M.BUCKET_COMBINATOR_FLUID then
    return {
      { expr = "0", pin_a = false, pin_b = false, active = true, locked = false },
      { expr = "-50k", pin_a = true, pin_b = true, active = false, locked = false },
    }
  end
  return {
    { expr = "s", pin_a = true, pin_b = false, active = true, locked = false },
    { expr = "min(i, s)", pin_a = false, pin_b = true, active = false, locked = false },
    { expr = "min(2r + 1, s/2 + 1)", pin_a = false, pin_b = false, active = false, locked = false },
  }
end

--- Normalize a raw preset table or expression string, validating against `bucket`.
---@param raw any
---@param bucket? string
---@return table?
function M.normalize_preset(raw, bucket)
  local expr_str
  local pin_a = false
  local pin_b = false
  local active = false
  local locked = false
  if type(raw) == "string" then
    expr_str = raw
  elseif type(raw) == "table" then
    expr_str = raw.expr
    pin_a = raw.pin_a == true
    pin_b = raw.pin_b == true
    active = raw.active == true
    locked = raw.locked == true
  else
    return nil
  end
  local parsed = request_expr.parse(expr_str)
  if not parsed then
    return nil
  end
  if bucket == M.BUCKET_COMBINATOR_FLUID and (parsed.uses_s or parsed.uses_r) then
    return nil
  end
  return {
    expr = parsed.expr,
    key = parsed.key,
    pin_a = pin_a,
    pin_b = pin_b,
    active = active,
    locked = locked,
  }
end

--- Compare two request presets by canonical key.
---@param a any
---@param b any
---@param bucket? string
---@return boolean
function M.presets_equal(a, b, bucket)
  local na = M.normalize_preset(a, bucket)
  local nb = M.normalize_preset(b, bucket)
  if not (na and nb) then
    return false
  end
  return na.key == nb.key
end

--- Deep-copy a preset list (used for Esc close-rollback snapshots).
---@param list? table[]
---@return table[]
function M.copy_preset_list(list)
  local out = {}
  if not list then
    return out
  end
  for _, p in ipairs(list) do
    out[#out + 1] = {
      expr = p.expr,
      key = p.key,
      pin_a = p.pin_a == true,
      pin_b = p.pin_b == true,
      active = p.active == true,
      locked = p.locked == true,
    }
  end
  return out
end

local function trim_presets_lru(list, limit)
  while #list > limit do
    local evict_idx = nil
    for i = #list, 1, -1 do
      if not (list[i].pin_a or list[i].pin_b or list[i].active or list[i].locked) then
        evict_idx = i
        break
      end
    end
    if not evict_idx then
      break
    end
    table.remove(list, evict_idx)
  end
end

local function ensure_invariants(list, bucket)
  if #list == 0 then
    local seeded = get_seeded_presets(bucket)
    for _, s in ipairs(seeded) do
      local ns = M.normalize_preset(s, bucket)
      if ns then
        list[#list + 1] = ns
      end
    end
  end
  local found_a = false
  local found_b = false
  local found_active = false
  for _, p in ipairs(list) do
    if p.pin_a then
      if not found_a then
        found_a = true
      else
        p.pin_a = false
      end
    end
    if p.pin_b then
      if not found_b then
        found_b = true
      else
        p.pin_b = false
      end
    end
    if p.active then
      if not found_active then
        found_active = true
      else
        p.active = false
      end
    end
  end
  if not found_a then
    list[1].pin_a = true
  end
  if not found_b then
    local pick = nil
    for _, p in ipairs(list) do
      if not p.pin_a then
        pick = p
        break
      end
    end
    (pick or list[1]).pin_b = true
  end
  if not found_active then
    local pick = nil
    for _, p in ipairs(list) do
      if p.pin_a then
        pick = p
        break
      end
    end
    (pick or list[1]).active = true
  end
end

local function legacy_spec_to_expr(spec, allow_stacks)
  if type(spec) == "number" then
    return value_spec.format_si_number(spec, true)
  end
  if type(spec) == "table" and type(spec.value) == "number" then
    local num_str = value_spec.format_si_number(spec.value, true)
    if allow_stacks and spec.stacks == true then
      return num_str .. "s"
    end
    return num_str
  end
  return nil
end

local function migrate_legacy_comb_bucket(player_index, bucket)
  local kind = nil
  if bucket == M.BUCKET_COMBINATOR_ITEM then
    kind = "item"
  elseif bucket == M.BUCKET_COMBINATOR_FLUID then
    kind = "fluid"
  else
    return nil
  end
  local legacy_player = storage.combinator_values and storage.combinator_values[player_index]
  local legacy = legacy_player and legacy_player[kind]
  if type(legacy) ~= "table" then
    return nil
  end
  local allow_stacks = (kind == "item")
  local out = {
    { expr = "0", pin_a = false, pin_b = false, active = true, locked = false },
  }
  local cur_expr = legacy_spec_to_expr(legacy.current, allow_stacks)
  if cur_expr and cur_expr ~= "0" then
    out[#out + 1] = { expr = cur_expr, pin_a = true, pin_b = true, active = false, locked = false }
  end
  if type(legacy.history) == "table" then
    for _, h in ipairs(legacy.history) do
      local hexpr = legacy_spec_to_expr(h, allow_stacks)
      if hexpr and hexpr ~= "0" then
        out[#out + 1] = { expr = hexpr, pin_a = false, pin_b = false, active = false, locked = false }
      end
    end
  end
  legacy_player[kind] = nil
  if next(legacy_player) == nil then
    storage.combinator_values[player_index] = nil
  end
  return out
end

local function get_player_bucket_table(player_index)
  storage.request_presets = storage.request_presets or {}
  local player_tbl = storage.request_presets[player_index]
  if not player_tbl then
    player_tbl = {}
    storage.request_presets[player_index] = player_tbl
  elseif player_tbl[1] ~= nil then
    -- Migrate legacy flat array format into bucketed map `{ chest = raw }`.
    local migrated = { [M.DEFAULT_BUCKET] = player_tbl }
    storage.request_presets[player_index] = migrated
    player_tbl = migrated
  end
  return player_tbl
end

--- Return (and lazily initialize/normalize) the player's preset list for `bucket`.
---@param player_index uint
---@param bucket? string
---@return table[]
function M.get_player_presets(player_index, bucket)
  local b = bucket or M.DEFAULT_BUCKET
  local player_tbl = get_player_bucket_table(player_index)
  local raw_list = player_tbl[b]
  if raw_list == nil then
    raw_list = migrate_legacy_comb_bucket(player_index, b)
  end
  local cleaned = {}
  if raw_list then
    for _, item in ipairs(raw_list) do
      local np = M.normalize_preset(item, b)
      if np then
        local dup = nil
        for _, ex in ipairs(cleaned) do
          if ex.key == np.key then
            dup = ex
            break
          end
        end
        if dup then
          dup.pin_a = dup.pin_a or np.pin_a
          dup.pin_b = dup.pin_b or np.pin_b
          dup.active = dup.active or np.active
          dup.locked = dup.locked or np.locked
        else
          cleaned[#cleaned + 1] = np
        end
      end
    end
  end
  ensure_invariants(cleaned, b)
  trim_presets_lru(cleaned, value_spec.get_player_max_presets(player_index))
  player_tbl[b] = cleaned
  return cleaned
end

--- Parse and record a preset expression, prepending to index 1 and optionally activating it.
---@param player_index uint
---@param raw_expr any
---@param set_active? boolean
---@param bucket? string
---@return table?
function M.record_preset(player_index, raw_expr, set_active, bucket)
  local b = bucket or M.DEFAULT_BUCKET
  local np = M.normalize_preset(raw_expr, b)
  if not np then
    return nil
  end
  local list = M.get_player_presets(player_index, b)
  local inherited_a = np.pin_a
  local inherited_b = np.pin_b
  local inherited_active = np.active
  local inherited_lock = np.locked
  for i = #list, 1, -1 do
    if list[i].key == np.key then
      inherited_a = inherited_a or list[i].pin_a
      inherited_b = inherited_b or list[i].pin_b
      inherited_active = inherited_active or list[i].active
      inherited_lock = inherited_lock or list[i].locked
      table.remove(list, i)
    end
  end
  np.pin_a = inherited_a == true
  np.pin_b = inherited_b == true
  np.locked = inherited_lock == true
  if set_active then
    for _, p in ipairs(list) do
      p.active = false
    end
    np.active = true
  else
    np.active = inherited_active == true
  end
  table.insert(list, 1, np)
  ensure_invariants(list, b)
  trim_presets_lru(list, value_spec.get_player_max_presets(player_index))
  return np
end

--- Mark `list[index]` as the active preset in place without reordering.
---@param player_index uint
---@param index? integer
---@param bucket? string
---@return boolean
function M.select_active_preset(player_index, index, bucket)
  if not index then
    return false
  end
  local list = M.get_player_presets(player_index, bucket)
  local target = list[index]
  if not target then
    return false
  end
  for _, p in ipairs(list) do
    p.active = false
  end
  target.active = true
  return true
end

--- Bind `list[index]` to `"a"` (LMB preset) or `"b"` (RMB preset) in place.
---@param player_index uint
---@param index? integer
---@param slot "a"|"b"
---@param bucket? string
function M.bind_preset_slot(player_index, index, slot, bucket)
  if not index then
    return
  end
  local list = M.get_player_presets(player_index, bucket)
  local target = list[index]
  if not target then
    return
  end
  local field = (slot == "a") and "pin_a" or "pin_b"
  for _, p in ipairs(list) do
    p[field] = false
  end
  target[field] = true
end

--- Toggle lock protection on `list[index]`.
---@param player_index uint
---@param index? integer
---@param bucket? string
function M.toggle_preset_lock(player_index, index, bucket)
  if not index then
    return
  end
  local list = M.get_player_presets(player_index, bucket)
  local target = list[index]
  if target then
    target.locked = not target.locked
  end
end

--- Remove `list[index]` if it is not pinned (LMB/RMB) or locked. Reassigns `active` if needed.
---@param player_index uint
---@param index? integer
---@param bucket? string
---@return boolean
function M.remove_preset(player_index, index, bucket)
  if not index then
    return false
  end
  local b = bucket or M.DEFAULT_BUCKET
  local list = M.get_player_presets(player_index, b)
  local target = list[index]
  if not target or target.pin_a or target.pin_b or target.locked then
    return false
  end
  table.remove(list, index)
  ensure_invariants(list, b)
  return true
end

--- Return the player's currently active preset for `bucket`.
---@param player_index uint
---@param bucket? string
---@return table
function M.get_active_preset(player_index, bucket)
  local list = M.get_player_presets(player_index, bucket)
  for _, p in ipairs(list) do
    if p.active then
      return p
    end
  end
  return list[1]
end

--- Return the preset bound to `"a"` (LMB) or `"b"` (RMB) for `bucket`.
---@param player_index uint
---@param slot "a"|"b"
---@param bucket? string
---@return table
function M.get_bound_preset(player_index, slot, bucket)
  local list = M.get_player_presets(player_index, bucket)
  local field = (slot == "a") and "pin_a" or "pin_b"
  for _, p in ipairs(list) do
    if p[field] then
      return p
    end
  end
  return list[1]
end

-- Lazily cached list of all logistic-robot entity prototypes (read-only derived cache, MP-safe).
---@type LuaEntityPrototype[]?
local cached_robot_protos = nil

local function get_logistic_robot_protos()
  if cached_robot_protos then
    return cached_robot_protos
  end
  local list = {}
  if prototypes and prototypes.get_entity_filtered then
    local ok, found = pcall(function()
      return prototypes.get_entity_filtered({ { filter = "type", type = "logistic-robot" } })
    end)
    if ok and found then
      for _, proto in pairs(found) do
        list[#list + 1] = proto
      end
    end
  end
  cached_robot_protos = list
  return list
end

local function robot_effective_payload(rproto, bonus)
  local base = (rproto and rproto.max_payload_size) or 1
  local eff = base + bonus
  local cap = rproto and rproto.max_payload_size_after_bonus or nil
  if cap and cap > 0 and eff > cap then
    eff = cap
  end
  if eff < 1 then
    return 1
  end
  return eff
end

---@param force any
---@param entity LuaEntity?
---@return LuaForce?
local function resolve_force(force, entity)
  if type(force) == "string" or type(force) == "number" then
    return game.forces[force]
  end
  if force and force.valid then
    return force
  end
  if entity and entity.valid then
    local ef = entity.force
    if type(ef) == "string" or type(ef) == "number" then
      return game.forces[ef]
    elseif ef and ef.valid then
      return ef --[[@as LuaForce]]
    end
  end
  return nil
end

--- Return the max logistic robot cargo capacity available in `entity`'s logistic network.
---@param entity LuaEntity?
---@param force any
---@return integer
function M.get_robot_stack_size(entity, force)
  local f = resolve_force(force, entity)
  local bonus = math.floor((f and f.valid and f.worker_robots_storage_bonus) or 0)
  local robot_protos = get_logistic_robot_protos()
  if #robot_protos == 0 then
    return math.max(1, 1 + bonus)
  end

  local min_cap = nil
  local max_cap = nil
  for _, rp in ipairs(robot_protos) do
    local cap = robot_effective_payload(rp, bonus)
    if not min_cap or cap < min_cap then
      min_cap = cap
    end
    if not max_cap or cap > max_cap then
      max_cap = cap
    end
  end
  -- Fast path: single tier (or all tiers share effective payload at this bonus level).
  if min_cap == max_cap then
    return max_cap --[[@as integer]]
  end

  -- Multi-tier robots: inspect the entity's logistic network for available robots.
  local net = nil
  if entity and entity.valid then
    if entity.type ~= "entity-ghost" then
      local ok, lnet = pcall(function() return entity.logistic_network end)
      if ok and lnet and lnet.valid then
        net = lnet
      end
    end
    if not net and f and f.valid and entity.surface and entity.surface.valid then
      local ok, lnet = pcall(function()
        return entity.surface.find_logistic_network_by_position(entity.position, f)
      end)
      if ok and lnet and lnet.valid then
        net = lnet
      end
    end
  end

  if net and net.valid then
    local best = 0
    local cells = net.cells
    if cells then
      for _, cell in ipairs(cells) do
        if cell.valid and (cell.stationed_logistic_robot_count or 0) > 0 then
          local owner = cell.owner
          if owner and owner.valid then
            local ok_inv, inv = pcall(function()
              return owner.get_inventory(defines.inventory.roboport_robot)
            end)
            if ok_inv and inv and inv.valid then
              local contents = inv.get_contents()
              for _, entry in ipairs(contents) do
                if entry.name and entry.count and entry.count > 0 then
                  local iproto = prototypes.item[entry.name]
                  local place = iproto and iproto.place_result or nil
                  if place and place.type == "logistic-robot" then
                    local cap = robot_effective_payload(place, bonus)
                    if cap > best then
                      best = cap
                      if best >= max_cap then
                        return best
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
    if best < max_cap and net.logistic_robots then
      for _, bot in ipairs(net.logistic_robots) do
        if bot and bot.valid and bot.prototype then
          local cap = robot_effective_payload(bot.prototype, bonus)
          if cap > best then
            best = cap
            if best >= max_cap then
              return best
            end
          end
        end
      end
    end
    if best > 0 then
      return best
    end
  end

  local default_proto = prototypes.entity["logistic-robot"]
  if default_proto then
    return robot_effective_payload(default_proto, bonus)
  end
  return min_cap --[[@as integer]]
end

--- Evaluate a request preset for a single item click (LMB / Shift+LMB). `c` and `i` are always 1.
---@param preset table?
---@param entity LuaEntity?
---@param force any
---@param item_name string
---@param robot_stack? integer
---@return integer?
function M.eval_for_item(preset, entity, force, item_name, robot_stack)
  if not preset then
    return nil
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return nil
  end
  local s = (prototypes.item[item_name] and prototypes.item[item_name].stack_size) or 50
  local r = robot_stack or M.get_robot_stack_size(entity, force)
  return request_expr.eval_count(parsed, { s = s, r = r, c = 1, i = 1 })
end

--- Evaluate a request preset for a recipe ingredient (RMB / Shift+RMB).
---@param preset table?
---@param ing table
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param robot_stack? integer
---@return integer?
function M.eval_for_ingredient(preset, ing, recipe, robot_stack)
  if not (preset and ing and ing.name) then
    return nil
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return nil
  end
  local s = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
  local r = robot_stack or 1
  local c = (recipe and recipe.energy and recipe.energy > 0) and recipe.energy or 1
  local i = (ing.amount and ing.amount > 0) and ing.amount or 1
  return request_expr.eval_count(parsed, { s = s, r = r, c = c, i = i })
end

--- Evaluate a preset for a single constant combinator signal (LMB / Shift+LMB). `c` and `i` are always 1.
---@param preset table?
---@param entity LuaEntity?
---@param force any
---@param sig_type string
---@param sig_name string
---@param robot_stack? integer
---@return integer?
function M.eval_for_combinator_signal(preset, entity, force, sig_type, sig_name, robot_stack)
  if not preset then
    return nil
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return nil
  end
  local s = 1
  local r = 1
  if sig_type == "item" then
    s = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    r = robot_stack or M.get_robot_stack_size(entity, force)
  end
  return request_expr.eval_signed_int(parsed, { s = s, r = r, c = 1, i = 1 })
end

--- Evaluate a preset for a constant combinator recipe ingredient (RMB / Shift+RMB).
---@param preset table?
---@param ing table
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param robot_stack? integer
---@return integer?
function M.eval_for_combinator_ingredient(preset, ing, recipe, robot_stack)
  if not (preset and ing and ing.name) then
    return nil
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return nil
  end
  local s = 1
  local r = 1
  if ing.type == "item" then
    s = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
    r = robot_stack or 1
  end
  local c = (recipe and recipe.energy and recipe.energy > 0) and recipe.energy or 1
  local i = (ing.amount and ing.amount > 0) and ing.amount or 1
  return request_expr.eval_signed_int(parsed, { s = s, r = r, c = c, i = i })
end

local function format_eval_action(preset, parsed, ctx, resolved, rich)
  if resolved == nil then
    return preset.expr
  end
  local res_str = value_spec.format_si_number(resolved, true)
  if not rich then
    return res_str
  end
  if request_expr.is_literal_number(parsed) then
    return "[color=#ffe6c0]" .. res_str .. "[/color]"
  end
  local sub = request_expr.format_substituted(parsed, ctx)
  local rhs = (not sub or sub == res_str) and preset.expr or sub
  return "[color=#ffe6c0]" .. res_str .. "[/color] [color=#a0a0a0]<- " .. rhs .. "[/color]"
end

--- Format a single-item chest preset action preview string for tooltips.
---@param preset table?
---@param entity LuaEntity?
---@param force any
---@param item_name string
---@param robot_stack? integer
---@return string
function M.format_item_action_text(preset, entity, force, item_name, robot_stack)
  if not preset then
    return "?"
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return preset.expr
  end
  local s = (prototypes.item[item_name] and prototypes.item[item_name].stack_size) or 50
  local r = robot_stack or M.get_robot_stack_size(entity, force)
  local ctx = { s = s, r = r, c = 1, i = 1 }
  local resolved = request_expr.eval_count(parsed, ctx)
  return format_eval_action(preset, parsed, ctx, resolved, true)
end

--- Format a single-signal constant combinator preset action preview string for tooltips.
---@param preset table?
---@param entity LuaEntity?
---@param force any
---@param sig_type string
---@param sig_name string
---@param robot_stack? integer
---@param compact? boolean
---@return string
function M.format_combinator_action_text(preset, entity, force, sig_type, sig_name, robot_stack, compact)
  if not preset then
    return "?"
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return preset.expr
  end
  local s = 1
  local r = 1
  if sig_type == "item" then
    s = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    r = robot_stack or M.get_robot_stack_size(entity, force)
  end
  local ctx = { s = s, r = r, c = 1, i = 1 }
  local resolved = request_expr.eval_signed_int(parsed, ctx)
  return format_eval_action(preset, parsed, ctx, resolved, not compact)
end

--- Return the first non-fluid (item) ingredient in `recipe`, or nil.
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@return table?
function M.find_first_item_ingredient(recipe)
  if not (recipe and recipe.ingredients) then
    return nil
  end
  for _, ing in ipairs(recipe.ingredients) do
    if ing.type == "item" and ing.name and prototypes.item[ing.name] then
      return ing
    end
  end
  return nil
end

--- Format a chest ingredient preset preview using `ing` (falls back to plain expr if missing).
---@param preset table?
---@param ing? table
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param robot_stack? integer
---@param selected_q? string
---@return string
function M.format_ingredient_action_text(preset, ing, recipe, robot_stack, selected_q)
  if not preset then
    return "?"
  end
  if not (ing and ing.name and recipe) then
    return "[color=#ffe6c0]" .. preset.expr .. "[/color]"
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return "[color=#ffe6c0]" .. preset.expr .. "[/color]"
  end
  local s = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
  local r = robot_stack or 1
  local c = (recipe.energy and recipe.energy > 0) and recipe.energy or 1
  local i = (ing.amount and ing.amount > 0) and ing.amount or 1
  local ctx = { s = s, r = r, c = c, i = i }
  local resolved = request_expr.eval_count(parsed, ctx)
  return entity_util.make_signal_richtext("item", ing.name, selected_q) .. " " .. format_eval_action(preset, parsed, ctx, resolved, true)
end

--- Format a constant combinator ingredient preset preview using `ing` (falls back to plain expr if missing).
---@param preset table?
---@param ing? table
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param robot_stack? integer
---@param selected_q? string
---@return string
function M.format_combinator_ingredient_action_text(preset, ing, recipe, robot_stack, selected_q)
  if not preset then
    return "?"
  end
  if not (ing and ing.name and recipe) then
    return "[color=#ffe6c0]" .. preset.expr .. "[/color]"
  end
  local parsed = request_expr.parse(preset.expr)
  if not parsed then
    return "[color=#ffe6c0]" .. preset.expr .. "[/color]"
  end
  local s = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
  local r = robot_stack or 1
  local c = (recipe.energy and recipe.energy > 0) and recipe.energy or 1
  local i = (ing.amount and ing.amount > 0) and ing.amount or 1
  local ctx = { s = s, r = r, c = c, i = i }
  local resolved = request_expr.eval_signed_int(parsed, ctx)
  return entity_util.make_signal_richtext("item", ing.name, selected_q) .. " " .. format_eval_action(preset, parsed, ctx, resolved, true)
end

--- Format a request preset chip caption with LMB/RMB/lock badges.
---@param preset table
---@return string
function M.format_preset_caption(preset)
  local badges = ""
  if preset.pin_a then
    badges = badges .. "[img=fewer-clicks-lmb]"
  end
  if preset.pin_b then
    badges = badges .. "[img=fewer-clicks-rmb]"
  end
  if preset.locked then
    badges = badges .. "[img=utility/track_button_white]"
  end
  if badges ~= "" then
    return preset.expr .. " " .. badges
  end
  return preset.expr
end

--- Estimate chip button pixel width for horizontal row wrapping.
---@param preset table
---@return number
function M.estimate_chip_width(preset)
  local w = 12 + #preset.expr * 7.5
  local badge_w = 0
  if preset.pin_a then
    badge_w = badge_w + 13
  end
  if preset.pin_b then
    badge_w = badge_w + 13
  end
  if preset.locked then
    badge_w = badge_w + 16
  end
  if badge_w > 0 then
    w = w + badge_w + 4
  end
  return w
end

--- Build the localised tooltip for a request/combinator preset chip button.
---@param preset table
---@return LocalisedString
function M.build_preset_tooltip(preset)
  local parts = {
    "",
    { "fewer-clicks.tooltip-req-preset-select", preset.expr },
  }
  if preset.active then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-req-preset-active" }
  end
  if preset.pin_a then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-req-preset-bound-a" }
  end
  if preset.pin_b then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-req-preset-bound-b" }
  end
  if preset.locked then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-req-preset-locked" }
  end
  parts[#parts + 1] = "\n"
  parts[#parts + 1] = { "fewer-clicks.tooltip-req-preset-footer" }
  return parts
end

return M
