-- Read-only tooltip formatters for Fewer Clicks candidate icons, recipes, and block ingredients.

local entity_util = require("scripts.common.entity_util")
local section_util = require("scripts.common.section_util")
local value_spec = require("scripts.common.value_spec")
local packing = require("scripts.search.packing")
local entity_config = require("scripts.gui.entity_config")
local condition_presets = require("scripts.gui.condition_presets")
local request_presets = require("scripts.gui.request_presets")
local mask_editor = require("scripts.gui.mask_editor")

local M = {}

--- Format a compact rich-text preview of a recipe's ingredients for tooltips.
---@param recipe (LuaRecipe|LuaRecipePrototype)?
---@param etype string
---@param selected_q? string
---@param player_index? uint
---@param robot_stack? integer
---@return string?
function M.format_recipe_preview(recipe, etype, selected_q, player_index, robot_stack)
  if not recipe then
    return nil
  end
  local parts = {}
  local count = 0
  local total = 0
  local is_chest = (etype == "logistic-container")
  local is_comb = (etype == "constant-combinator")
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
          local add_qty = nil
          if player_index then
            local p = request_presets.get_active_preset(player_index, request_presets.DEFAULT_BUCKET)
            add_qty = request_presets.eval_for_ingredient(p, ing, recipe, robot_stack)
          end
          if not add_qty then
            local ing_stack = (prototypes.item[ing.name] and prototypes.item[ing.name].stack_size) or 50
            add_qty = math.min(math.max(1, math.ceil(ing.amount or 1)), ing_stack)
          end
          parts[#parts + 1] = icon .. "×" .. value_spec.format_si_number(add_qty, false)
        elseif is_comb and player_index then
          local bucket = request_presets.combinator_bucket_for_sig(ing.type)
          local p = request_presets.get_active_preset(player_index, bucket)
          local qty = request_presets.eval_for_combinator_ingredient(p, ing, recipe, robot_stack)
          if qty ~= nil then
            parts[#parts + 1] = icon .. "×" .. value_spec.format_si_number(qty, false)
          else
            parts[#parts + 1] = icon
          end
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
---@param robot_stack? integer
---@return LocalisedString
function M.build_block_ingredients_tooltip(player, entity, list, include_intermediates, selected_q, robot_stack)
  local lines = {}
  if include_intermediates then
    lines[#lines + 1] = { "fewer-clicks.tooltip-all-ingredients-header", tostring(#list) }
  else
    lines[#lines + 1] = { "fewer-clicks.tooltip-block-inputs-header", tostring(#list) }
  end

  local ok_cb, cb = pcall(function() return entity.get_control_behavior() end)
  local sec = ok_cb and section_util.find_unnamed_manual_section(cb) or nil

  local limit = math.min(16, #list)
  for i = 1, limit do
    local entry = list[i]
    local icon = entity_util.make_signal_richtext(entry.type, entry.name, selected_q)
    local proto = prototypes[entry.type] and prototypes[entry.type][entry.name]
    local label = (proto and proto.localised_name) or entry.name

    local bucket = request_presets.combinator_bucket_for_sig(entry.type)
    local p_active = request_presets.get_active_preset(player.index, bucket)
    local p_a = request_presets.get_bound_preset(player.index, "a", bucket)
    local active_str = request_presets.format_combinator_action_text(p_active, entity, player.force, entry.type, entry.name, robot_stack, true)
    local lmb_str = request_presets.format_combinator_action_text(p_a, entity, player.force, entry.type, entry.name, robot_stack, true)

    local match_idx, match_flt = nil, nil
    if sec then
      match_idx, match_flt = section_util.find_signal_slot(sec, entry.type, entry.name, selected_q)
    end

    if not match_idx then
      lines[#lines + 1] = { "fewer-clicks.tooltip-block-item-add", icon, label, active_str, lmb_str }
    elseif (match_flt and (match_flt.min or 0) == 0) then
      lines[#lines + 1] = { "fewer-clicks.tooltip-block-item-zero", icon, label, active_str, lmb_str }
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
---@param preset_ctx? table
---@return LocalisedString
function M.build_candidate_tooltip(player, etype, mapping, state, sig_type, sig_name, can_filter, reasons, selected_q, recipe_preview, preset_ctx)
  local proto = entity_util.get_signal_proto(sig_type, sig_name)
  local label = proto and proto.localised_name or sig_name
  local icon = entity_util.make_signal_richtext(sig_type, sig_name, selected_q)
  local cond_target = state and state.cond_target or nil
  local is_connected = state and state.is_connected == true
  local has_selected_sig = (is_connected
    and state.circuit_enabled == true
    and state.circuit_cond ~= nil
    and state.circuit_cond.first_signal ~= nil
    and state.circuit_cond.first_signal.name ~= nil)
  local c_ent = preset_ctx and preset_ctx.entity or nil
  local net_label = (cond_target == "logistic")
    and { "fewer-clicks.network-logistic" }
    or { "fewer-clicks.network-circuit" }
  local bucket = entity_config.get_preset_bucket(etype, cond_target)
  ---@type LocalisedString
  local base = label

  if (mapping and mapping.generic)
    or ((etype == "inserter" or etype == "loader" or etype == "loader-1x1") and not can_filter)
    or (sig_type == "virtual" and entity_config.supports_condition_ui(etype, mapping))
  then
    local p_active = condition_presets.get_active_preset(player.index, bucket)
    local p_a = condition_presets.get_bound_preset(player.index, bucket, "a")
    local p_b = condition_presets.get_bound_preset(player.index, bucket, "b")
    local active_text = condition_presets.format_preset_action_text(p_active, sig_type, sig_name, selected_q, c_ent, player.force)
    local rmb_action = has_selected_sig
      and { "fewer-clicks.cond-rmb-set-signal", net_label }
      or { "fewer-clicks.cond-rmb-apply-active", net_label, active_text }
    base = {
      "fewer-clicks.tooltip-cond-only",
      icon,
      label,
      net_label,
      active_text,
      condition_presets.format_preset_action_text(p_a, sig_type, sig_name, selected_q, c_ent, player.force),
      rmb_action,
      condition_presets.format_preset_action_text(p_b, sig_type, sig_name, selected_q, c_ent, player.force),
    }
  elseif etype == "inserter" or etype == "loader" or etype == "loader-1x1"
    or (etype == "logistic-container" and mapping and mapping.logistic_mode == "storage")
  then
    if is_connected then
      local p_active = condition_presets.get_active_preset(player.index, bucket)
      local p_a = condition_presets.get_bound_preset(player.index, bucket, "a")
      local p_b = condition_presets.get_bound_preset(player.index, bucket, "b")
      local active_text = condition_presets.format_preset_action_text(p_active, "item", sig_name, selected_q, c_ent, player.force)
      local rmb_action = has_selected_sig
        and { "fewer-clicks.cond-rmb-set-signal", net_label }
        or { "fewer-clicks.cond-rmb-apply-active", net_label, active_text }
      local tip_key
      if etype == "inserter" then
        tip_key = "fewer-clicks.tooltip-inserter-filter"
      elseif etype == "logistic-container" then
        tip_key = "fewer-clicks.tooltip-storage-chest"
      else
        tip_key = "fewer-clicks.tooltip-loader"
      end
      base = {
        tip_key,
        icon,
        label,
        net_label,
        condition_presets.format_preset_action_text(p_a, "item", sig_name, selected_q, c_ent, player.force),
        rmb_action,
        condition_presets.format_preset_action_text(p_b, "item", sig_name, selected_q, c_ent, player.force),
      }
    else
      local tip_key
      if etype == "inserter" then
        tip_key = "fewer-clicks.tooltip-inserter-filter-only"
      elseif etype == "logistic-container" then
        tip_key = "fewer-clicks.tooltip-storage-chest-filter-only"
      else
        tip_key = "fewer-clicks.tooltip-loader-filter-only"
      end
      base = { tip_key, icon, label }
    end
  elseif etype == "pump" then
    if not is_connected or cond_target == "logistic" then
      base = { "fewer-clicks.tooltip-pump-filter-only", icon, label }
    else
      local p_active = condition_presets.get_active_preset(player.index, "pump:circuit")
      local p_a = condition_presets.get_bound_preset(player.index, "pump:circuit", "a")
      local p_b = condition_presets.get_bound_preset(player.index, "pump:circuit", "b")
      base = {
        "fewer-clicks.tooltip-pump",
        icon,
        label,
        condition_presets.format_preset_action_text(p_active, "fluid", sig_name, selected_q, c_ent, player.force),
        condition_presets.format_preset_action_text(p_a, "fluid", sig_name, selected_q, c_ent, player.force),
        condition_presets.format_preset_action_text(p_b, "fluid", sig_name, selected_q, c_ent, player.force),
      }
    end
  elseif etype == "splitter" or etype == "lane-splitter" then
    base = { "fewer-clicks.tooltip-splitter", icon, label }
  elseif etype == "logistic-container" and mapping and mapping.has_requests then
    local p_active = request_presets.get_active_preset(player.index, request_presets.DEFAULT_BUCKET)
    local p_a = request_presets.get_bound_preset(player.index, "a", request_presets.DEFAULT_BUCKET)
    local p_b = request_presets.get_bound_preset(player.index, "b", request_presets.DEFAULT_BUCKET)
    local c_ent = preset_ctx and preset_ctx.entity or nil
    local c_r = preset_ctx and preset_ctx.robot_stack or nil
    local c_rec = preset_ctx and preset_ctx.recipe or nil
    local first_ing = request_presets.find_first_item_ingredient(c_rec)
    local active_text = request_presets.format_item_action_text(p_active, c_ent, player.force, sig_name, c_r)
    local lmb_text = request_presets.format_item_action_text(p_a, c_ent, player.force, sig_name, c_r)
    local rmb_active_text = request_presets.format_ingredient_action_text(p_active, first_ing, c_rec, c_r, selected_q)
    local rmb_bound_text = request_presets.format_ingredient_action_text(p_b, first_ing, c_rec, c_r, selected_q)
    base = { "fewer-clicks.tooltip-logistic-chest", icon, label, active_text, lmb_text, rmb_active_text, rmb_bound_text }
  elseif etype == "constant-combinator" and sig_type == "virtual" then
    local c_ent = preset_ctx and preset_ctx.entity or nil
    if mask_editor.has_editable_signal(c_ent, sig_name) then
      base = { "fewer-clicks.tooltip-constant-combinator-virtual", icon, label }
    else
      base = { "fewer-clicks.tooltip-constant-combinator-virtual-unset", icon, label }
    end
    local sig_key = sig_type .. "/" .. sig_name
    if state and state.active_signal_set and state.active_signal_set[sig_key] then
      local cur_val = state.active_signals and state.active_signals[sig_key] or 0
      base = {
        "",
        base,
        "\n",
        {
          "fewer-clicks.tooltip-mask-current",
          mask_editor.format_hex(cur_val),
          tostring(cur_val),
          mask_editor.format_bits_summary(cur_val),
        },
      }
      local note = player.force and mask_editor.describe_mask(player.force.index, sig_name, cur_val) or nil
      if note then
        base = {
          "",
          base,
          "\n",
          { "fewer-clicks.tooltip-mask-note", note },
        }
      end
    end
  elseif etype == "constant-combinator" then
    local bucket = request_presets.combinator_bucket_for_sig(sig_type)
    local p_active = request_presets.get_active_preset(player.index, bucket)
    local p_a = request_presets.get_bound_preset(player.index, "a", bucket)
    local p_b = request_presets.get_bound_preset(player.index, "b", bucket)
    local c_ent = preset_ctx and preset_ctx.entity or nil
    local c_r = preset_ctx and preset_ctx.robot_stack or nil
    local c_rec = preset_ctx and preset_ctx.recipe or nil
    local first_ing = request_presets.find_first_item_ingredient(c_rec)
    local active_text = request_presets.format_combinator_action_text(p_active, c_ent, player.force, sig_type, sig_name, c_r)
    local lmb_text = request_presets.format_combinator_action_text(p_a, c_ent, player.force, sig_type, sig_name, c_r)
    local rmb_active_text
    local rmb_bound_text
    if first_ing then
      local p_ing_active = request_presets.get_active_preset(player.index, request_presets.BUCKET_COMBINATOR_ITEM)
      local p_ing_b = request_presets.get_bound_preset(player.index, "b", request_presets.BUCKET_COMBINATOR_ITEM)
      rmb_active_text = request_presets.format_combinator_ingredient_action_text(p_ing_active, first_ing, c_rec, c_r, selected_q)
      rmb_bound_text = request_presets.format_combinator_ingredient_action_text(p_ing_b, first_ing, c_rec, c_r, selected_q)
    else
      rmb_active_text = "[color=#ffe6c0]" .. p_active.expr .. "[/color]"
      rmb_bound_text = "[color=#ffe6c0]" .. p_b.expr .. "[/color]"
    end
    base = { "fewer-clicks.tooltip-constant-combinator", icon, label, active_text, lmb_text, rmb_active_text, rmb_bound_text }
  elseif etype == "arithmetic-combinator" then
    base = { "fewer-clicks.tooltip-arithmetic-combinator", icon, label }
  elseif etype == "decider-combinator" and sig_type == "virtual" then
    local c_ent = preset_ctx and preset_ctx.entity or nil
    if mask_editor.has_editable_signal(c_ent, sig_name) then
      base = { "fewer-clicks.tooltip-decider-combinator-virtual", icon, label }
    else
      base = { "fewer-clicks.tooltip-decider-combinator", icon, label }
    end
    local sig_key = sig_type .. "/" .. sig_name
    if state and state.active_signals and state.active_signals[sig_key] ~= nil then
      local cur_val = state.active_signals[sig_key]
      base = {
        "",
        base,
        "\n",
        {
          "fewer-clicks.tooltip-mask-current",
          mask_editor.format_hex(cur_val),
          tostring(cur_val),
          mask_editor.format_bits_summary(cur_val),
        },
      }
      local note = player.force and mask_editor.describe_mask(player.force.index, sig_name, cur_val) or nil
      if note then
        base = {
          "",
          base,
          "\n",
          { "fewer-clicks.tooltip-mask-note", note },
        }
      end
    end
  elseif etype == "decider-combinator" then
    base = { "fewer-clicks.tooltip-decider-combinator", icon, label }
  end

  ---@type LocalisedString[]
  local parts = { "", base }
  local comp = packing.get_unlocked_complementary(sig_type, sig_name, player.force)
  if comp then
    local comp_proto = entity_util.get_signal_proto(comp.type, comp.name)
    local comp_label = comp_proto and comp_proto.localised_name or comp.name
    local comp_icon = entity_util.make_signal_richtext(comp.type, comp.name, selected_q)
    parts[#parts + 1] = "\n"
    parts[#parts + 1] = { "fewer-clicks.tooltip-alt-complementary", comp_icon, comp_label }
  end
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
