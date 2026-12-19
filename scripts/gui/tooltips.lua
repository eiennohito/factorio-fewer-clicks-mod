-- Read-only tooltip formatters for Fewer Clicks candidate icons, recipes, and block ingredients.

local entity_util = require("scripts.common.entity_util")
local section_util = require("scripts.common.section_util")
local value_spec = require("scripts.common.value_spec")
local entity_config = require("scripts.gui.entity_config")
local condition_presets = require("scripts.gui.condition_presets")

local M = {}

--- Format a compact rich-text preview of a recipe's ingredients for tooltips.
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param etype string
---@param selected_q? string
---@return string?
function M.format_recipe_preview(recipe, etype, selected_q)
  if not recipe then
    return nil
  end
  local parts = {}
  local count = 0
  local total = 0
  local is_chest = (etype == "logistic-container")
  local limit = is_chest and 8 or 10

  for _, ing in ipairs(recipe.ingredients) do
    local valid_type
    if is_chest then
      valid_type = (ing.type == "item")
    else
      valid_type = (ing.type == "item" or ing.type == "fluid")
    end
    if valid_type and prototypes[ing.type] and prototypes[ing.type][ing.name] then
      total = total + 1
      if count < limit then
        count = count + 1
        local icon = entity_util.make_signal_richtext(ing.type, ing.name, selected_q)
        if is_chest then
          local ing_stack = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
          local add_qty = math.min(math.max(1, math.ceil(ing.amount or 1)), ing_stack)
          parts[#parts + 1] = icon .. "×" .. value_spec.format_si_number(add_qty, false)
        else
          parts[#parts + 1] = icon
        end
      end
    end
  end

  if total == 0 then
    return nil
  end
  local text = table.concat(parts, " ")
  if total > limit then
    text = text .. " +" .. tostring(total - limit)
  end
  return text
end

--- Format top candidate scoring reasons into a localized tooltip line.
---@param reasons? table[]
---@return LocalisedString?
function M.format_reasons(reasons)
  if not (reasons and #reasons > 0) then
    return nil
  end
  ---@type LocalisedString[]
  local joined = { "" }
  local limit = math.min(3, #reasons)
  for i = 1, limit do
    if i > 1 then
      joined[#joined + 1] = ", "
    end
    local r = reasons[i]
    local label = { "fewer-clicks.reason-" .. r.kind }
    if r.count and r.count > 1 then
      joined[#joined + 1] = { "fewer-clicks.reason-with-count", label, tostring(r.count) }
    else
      joined[#joined + 1] = label
    end
  end
  return { "fewer-clicks.tooltip-reason-line", joined }
end

--- Build the tooltip for the constant-combinator block-ingredients button.
---@param player LuaPlayer
---@param entity LuaEntity
---@param list table[]
---@param include_intermediates boolean
---@param selected_q string
---@return LocalisedString
function M.build_block_ingredients_tooltip(player, entity, list, include_intermediates, selected_q)
  local lines = {}
  if include_intermediates then
    lines[#lines + 1] = { "fewer-clicks.tooltip-all-ingredients-header", tostring(#list) }
  else
    lines[#lines + 1] = { "fewer-clicks.tooltip-block-inputs-header", tostring(#list) }
  end

  local ok_cb, cb = pcall(function() return entity.get_control_behavior() end)
  local sec = ok_cb and section_util.find_unnamed_manual_section(cb) or nil
  local vals = value_spec.get_player_comb_values(player.index)

  local limit = math.min(16, #list)
  for i = 1, limit do
    local entry = list[i]
    local icon = entity_util.make_signal_richtext(entry.type, entry.name, selected_q)
    local proto = prototypes[entry.type] and prototypes[entry.type][entry.name]
    local label = (proto and proto.localised_name) or entry.name

    local cfg_spec = (vals[entry.type] and vals[entry.type].current) or { value = 0, stacks = false }
    local shift_val = value_spec.resolve_value_spec(cfg_spec, entry.type, entry.name)
    local shift_str
    if cfg_spec.stacks and entry.type == "item" then
      shift_str = value_spec.format_value_spec(cfg_spec, true) .. " (" .. value_spec.format_si_number(shift_val, false) .. ")"
    else
      shift_str = value_spec.format_si_number(shift_val, true)
    end

    local match_idx, match_flt = nil, nil
    if sec then
      match_idx, match_flt = section_util.find_signal_slot(sec, entry.type, entry.name, selected_q)
    end

    if not match_idx then
      lines[#lines + 1] = { "fewer-clicks.tooltip-block-item-add", icon, label, shift_str }
    elseif (match_flt and (match_flt.min or 0) == 0) then
      lines[#lines + 1] = { "fewer-clicks.tooltip-block-item-zero", icon, label, shift_str }
    else
      lines[#lines + 1] = {
        "fewer-clicks.tooltip-block-item-exists",
        icon,
        label,
        value_spec.format_si_number(match_flt and match_flt.min or 0, true),
      }
    end
  end

  if #list > limit then
    lines[#lines + 1] = { "fewer-clicks.tooltip-block-more", tostring(#list - limit) }
  end
  lines[#lines + 1] = { "fewer-clicks.tooltip-block-footer" }

  return entity_util.join_lines_chunked(lines)
end

--- Build the tooltip for a candidate icon button in the quick helper panel.
---@param player LuaPlayer
---@param etype string
---@param mapping table
---@param state table
---@param sig_type string
---@param sig_name string
---@param can_filter boolean
---@param reasons? table[]
---@param selected_q string
---@param recipe_preview? string
---@return LocalisedString
function M.build_candidate_tooltip(player, etype, mapping, state, sig_type, sig_name, can_filter, reasons, selected_q, recipe_preview)
  local proto = entity_util.get_signal_proto(sig_type, sig_name)
  local label = proto and proto.localised_name or sig_name
  local icon = entity_util.make_signal_richtext(sig_type, sig_name, selected_q)
  local cond_target = state and state.cond_target or nil
  local is_connected = state and state.is_connected == true
  local net_label = (cond_target == "logistic")
    and { "fewer-clicks.network-logistic" }
    or { "fewer-clicks.network-circuit" }
  local bucket = entity_config.get_preset_bucket(etype, cond_target)
  ---@type LocalisedString
  local base = label

  if (mapping and mapping.generic) or ((etype == "inserter" or etype == "loader" or etype == "loader-1x1") and not can_filter) then
    local p_a = condition_presets.get_bound_preset(player.index, bucket, "a")
    local p_b = condition_presets.get_bound_preset(player.index, bucket, "b")
    base = {
      "fewer-clicks.tooltip-cond-only",
      icon,
      label,
      net_label,
      condition_presets.format_preset_action_text(p_a, sig_type, sig_name, selected_q),
      condition_presets.format_preset_action_text(p_b, sig_type, sig_name, selected_q),
    }
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1" then
    if is_connected then
      local p_a = condition_presets.get_bound_preset(player.index, bucket, "a")
      local p_b = condition_presets.get_bound_preset(player.index, bucket, "b")
      local tip_key = (etype == "inserter") and "fewer-clicks.tooltip-inserter-filter" or "fewer-clicks.tooltip-loader"
      base = {
        tip_key,
        icon,
        label,
        net_label,
        condition_presets.format_preset_action_text(p_a, "item", sig_name, selected_q),
        condition_presets.format_preset_action_text(p_b, "item", sig_name, selected_q),
      }
    else
      local tip_key = (etype == "inserter") and "fewer-clicks.tooltip-inserter-filter-only" or "fewer-clicks.tooltip-loader-filter-only"
      base = { tip_key, icon, label }
    end
  elseif etype == "pump" then
    if not is_connected or cond_target == "logistic" then
      base = { "fewer-clicks.tooltip-pump-filter-only", icon, label }
    else
      local p_a = condition_presets.get_bound_preset(player.index, "pump:circuit", "a")
      local p_b = condition_presets.get_bound_preset(player.index, "pump:circuit", "b")
      base = {
        "fewer-clicks.tooltip-pump",
        icon,
        label,
        condition_presets.format_preset_action_text(p_a, "fluid", sig_name, selected_q),
        condition_presets.format_preset_action_text(p_b, "fluid", sig_name, selected_q),
      }
    end
  elseif etype == "splitter" or etype == "lane-splitter" then
    base = { "fewer-clicks.tooltip-splitter", icon, label }
  elseif etype == "logistic-container" then
    local stack = (prototypes.item[sig_name] and prototypes.item[sig_name].stack_size) or 50
    base = { "fewer-clicks.tooltip-logistic-chest", icon, label, tostring(stack) }
  elseif etype == "constant-combinator" then
    local vals = value_spec.get_player_comb_values(player.index)
    local cfg = vals[sig_type] and vals[sig_type].current or { value = 0, stacks = false }
    local cfg_text
    if cfg.stacks and sig_type == "item" then
      local resolved = value_spec.resolve_value_spec(cfg, sig_type, sig_name)
      cfg_text = value_spec.format_value_spec(cfg, true) .. " (" .. value_spec.format_si_number(resolved, false) .. ")"
    else
      cfg_text = value_spec.format_value_spec(cfg, false)
    end
    base = { "fewer-clicks.tooltip-constant-combinator", icon, label, cfg_text }
  elseif etype == "arithmetic-combinator" then
    base = { "fewer-clicks.tooltip-arithmetic-combinator", icon, label }
  elseif etype == "decider-combinator" then
    base = { "fewer-clicks.tooltip-decider-combinator", icon, label }
  end

  ---@type LocalisedString[]
  local parts = { "", base }
  if recipe_preview then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-recipe-preview", recipe_preview }
  end
  local reason_line = M.format_reasons(reasons)
  if reason_line then
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = reason_line
  end
  if #parts == 2 then
    return base
  end
  return parts
end

return M
