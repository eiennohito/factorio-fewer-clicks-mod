-- Pure GUI construction, destruction, and in-place station section patching for Fewer Clicks.

local entity_util = require("scripts.common.entity_util")
local context_search = require("scripts.search.context_search")
local packing = require("scripts.search.packing")
local station_stacks = require("scripts.station.stacks")
local reservoir_check = require("scripts.station.reservoir_check")
local entity_config = require("scripts.gui.entity_config")
local quality_state = require("scripts.gui.quality_state")
local condition_presets = require("scripts.gui.condition_presets")
local request_presets = require("scripts.gui.request_presets")
local mask_editor = require("scripts.gui.mask_editor")
local tooltips = require("scripts.gui.tooltips")

local M = {}

M.PANEL_NAME = "fewer_clicks_panel"
M.STATION_STACKS_FLOW_NAME = "fewer_clicks_station_stacks_flow"
M.STATION_STACKS_LABEL_NAME = "fewer_clicks_station_stacks"
M.STATION_WARNING_LABEL_NAME = "fewer_clicks_station_warning"

local function make_chip_button(parent, caption, tooltip, tags, toggled)
  local btn = parent.add({
    type = "button",
    caption = caption,
    tooltip = tooltip,
    tags = tags,
  })
  btn.style.minimal_width = 28
  btn.style.height = 26
  btn.style.left_padding = 4
  btn.style.right_padding = 4
  btn.style.top_padding = 0
  btn.style.bottom_padding = 0
  if toggled then
    btn.toggled = true
  end
  return btn
end

--- Destroy the helper panel and clear hover/focus references for `player`.
---@param player LuaPlayer
function M.destroy_panel(player)
  if storage.hovered_signal then
    storage.hovered_signal[player.index] = nil
  end
  if storage.focused_textfield then
    storage.focused_textfield[player.index] = nil
  end
  local rel = player.gui.relative
  local existing = rel[M.PANEL_NAME]
  if existing and existing.valid then
    existing.destroy()
  end
end

--- Compute station stack summary, reservoir warning, and change signature for a constant combinator.
---@param player LuaPlayer?
---@param entity LuaEntity
---@return table?, table?, string
function M.compute_station_panel_state(player, entity)
  local summary = station_stacks.analyze(entity)
  local check_res = player and player.valid
    and player.mod_settings["fewer-clicks-check-station-reservoirs"].value
  local prob = check_res and reservoir_check.evaluate_combinator(entity) or nil
  local sig = (summary and summary.signature or "")
    .. "#"
    .. reservoir_check.problem_signature(prob)
  return summary, prob, sig
end

--- Patch the station stacks & warning labels in place when the panel layout still matches.
---@param player LuaPlayer?
---@param summary? table
---@param prob? table
---@return boolean
function M.update_station_section(player, summary, prob)
  if not (player and player.valid and (summary or prob)) then
    return false
  end
  local frame = player.gui.relative[M.PANEL_NAME]
  if not (frame and frame.valid) then
    return false
  end
  local flow = frame[M.STATION_STACKS_FLOW_NAME]
  if not (flow and flow.valid) then
    return false
  end
  local lbl = flow[M.STATION_STACKS_LABEL_NAME]
  local wlbl = flow[M.STATION_WARNING_LABEL_NAME]
  if (summary ~= nil) ~= (lbl ~= nil and lbl.valid) then
    return false
  end
  if (prob ~= nil) ~= (wlbl ~= nil and wlbl.valid) then
    return false
  end
  if summary and lbl and lbl.valid then
    lbl.caption = station_stacks.format_caption(summary)
    lbl.tooltip = station_stacks.format_tooltip(summary)
  end
  if prob and wlbl and wlbl.valid then
    wlbl.caption = reservoir_check.format_panel_warning(prob)
    wlbl.tooltip = reservoir_check.build_alert_message(prob)
  end
  return true
end

local function render_quality_section(frame, player, entity, etype, mapping, unlocked_qualities, q_sel, state)
  if #unlocked_qualities <= 1 then
    return
  end

  local has_non_default_quality = state and state.has_non_default_quality == true
  local active_q_filters = state and state.active_quality_filters or nil
  local rmb_comp = (not q_sel.filter_any and q_sel.comparator) or "="

  if #frame.children > 0 then
    local sep = frame.add({ type = "line", direction = "horizontal" })
    sep.style.top_margin = 4
    sep.style.bottom_margin = 2
  end

  local chevron = q_sel.expanded and "[img=utility/collapse]" or "[img=utility/expand]"
  local header_caption
  if q_sel.quality ~= nil then
    local active_text
    if q_sel.filter_any then
      active_text = "[img=utility/any_quality]"
    else
      local q_tag = "[quality=" .. q_sel.quality .. "]"
      active_text = q_sel.supports_comparator and (q_sel.comparator .. " " .. q_tag) or q_tag
    end
    if q_sel.expanded then
      header_caption = { "fewer-clicks.quality-header-active-expanded", chevron, active_text }
    else
      header_caption = { "fewer-clicks.quality-header-active-collapsed", chevron, active_text }
    end
  elseif not q_sel.expanded and has_non_default_quality then
    header_caption = { "fewer-clicks.quality-header-hint-collapsed", chevron }
  elseif q_sel.expanded then
    header_caption = { "fewer-clicks.quality-header-expanded", chevron }
  else
    header_caption = { "fewer-clicks.quality-header-collapsed", chevron }
  end

  local toggle_btn = frame.add({
    type = "button",
    caption = header_caption,
    tooltip = { "fewer-clicks.quality-toggle-tooltip" },
    tags = {
      mod = "fewer-clicks",
      action = "quality_toggle_expand",
      was_expanded = q_sel.expanded == true,
    },
  })
  toggle_btn.style.horizontally_stretchable = true
  toggle_btn.style.horizontal_align = "left"
  toggle_btn.style.height = 24
  toggle_btn.style.left_padding = 4
  toggle_btn.style.right_padding = 4
  toggle_btn.style.top_padding = 0
  toggle_btn.style.bottom_padding = 0

  if not q_sel.expanded then
    return
  end

  -- Row 1: Comparison operators (only on ItemFilter entities).
  if q_sel.supports_comparator then
    local comp_flow = frame.add({ type = "flow", direction = "horizontal" })
    comp_flow.style.top_margin = 2
    comp_flow.style.horizontal_spacing = 2
    for _, comp in ipairs(quality_state.COMPARATORS) do
      local cbtn = comp_flow.add({
        type = "button",
        caption = comp,
        tooltip = { "fewer-clicks.quality-comparator-tooltip", comp },
        tags = { mod = "fewer-clicks", action = "quality_set_comparator", comparator = comp },
      })
      cbtn.style.minimal_width = 24
      cbtn.style.height = 24
      cbtn.style.left_padding = 2
      cbtn.style.right_padding = 2
      cbtn.style.top_padding = 0
      cbtn.style.bottom_padding = 0
      if not q_sel.filter_any and q_sel.comparator == comp then
        cbtn.toggled = true
      end
    end
  end

  -- Row 2: Unlocked quality tiers (modded-safe wrapping table) + Any on ItemFilter entities.
  local col_count = q_sel.supports_comparator and 6 or 5
  local tier_btn_size = q_sel.supports_comparator and 25 or 26
  local q_tbl = frame.add({
    type = "table",
    column_count = col_count,
  })
  q_tbl.style.top_margin = 2
  q_tbl.style.horizontal_spacing = 2
  q_tbl.style.vertical_spacing = 2
  for _, q in ipairs(unlocked_qualities) do
    local sp = "quality/" .. q.name
    local is_qfilter_active = q_sel.supports_comparator
      and active_q_filters ~= nil
      and active_q_filters[rmb_comp .. "/" .. q.name] == true
    local q_tip = q_sel.supports_comparator
      and { "fewer-clicks.quality-tier-tooltip-filter", q.localised_name, rmb_comp }
      or { "fewer-clicks.quality-tier-tooltip", q.localised_name }
    if helpers.is_valid_sprite_path(sp) then
      local qbtn = q_tbl.add({
        type = "sprite-button",
        sprite = sp,
        style = is_qfilter_active and "yellow_slot_button" or "slot_button",
        tooltip = q_tip,
        tags = { mod = "fewer-clicks", action = "quality_set_tier", quality = q.name },
      })
      qbtn.style.size = tier_btn_size
      if q_sel.quality == q.name then
        qbtn.toggled = true
      end
    else
      make_chip_button(
        q_tbl,
        q.localised_name,
        q_tip,
        { mod = "fewer-clicks", action = "quality_set_tier", quality = q.name },
        q_sel.quality == q.name
      )
    end
  end
  if q_sel.supports_comparator then
    local any_sp = "utility/any_quality"
    if helpers.is_valid_sprite_path(any_sp) then
      local abtn = q_tbl.add({
        type = "sprite-button",
        sprite = any_sp,
        style = "slot_button",
        tooltip = { "fewer-clicks.quality-any-tooltip" },
        tags = { mod = "fewer-clicks", action = "quality_set_any" },
      })
      abtn.style.size = tier_btn_size
      if q_sel.filter_any == true then
        abtn.toggled = true
      end
    else
      make_chip_button(
        q_tbl,
        { "fewer-clicks.quality-any-name" },
        { "fewer-clicks.quality-any-tooltip" },
        { mod = "fewer-clicks", action = "quality_set_any" },
        q_sel.filter_any == true
      )
    end
  end

  -- Row 3: Saved quality presets + explicit "+" save button.
  local presets = quality_state.get_presets(player, q_sel.supports_comparator)
  local p_tbl = frame.add({
    type = "table",
    column_count = 4,
  })
  p_tbl.style.top_margin = 2
  p_tbl.style.horizontal_spacing = 2
  p_tbl.style.vertical_spacing = 2
  for _, p in ipairs(presets) do
    local cap
    local tip
    local is_active
    if p.quality == quality_state.ANY_QUALITY then
      cap = "[img=utility/any_quality]"
      tip = { "fewer-clicks.quality-preset-tooltip", "", { "fewer-clicks.quality-any-name" } }
      is_active = (q_sel.filter_any == true)
    else
      local q_proto = prototypes.quality and prototypes.quality[p.quality]
      local q_label = q_proto and q_proto.localised_name or p.quality
      local q_tag = "[quality=" .. p.quality .. "]"
      cap = q_sel.supports_comparator and (p.comparator .. " " .. q_tag) or q_tag
      tip = q_sel.supports_comparator
        and { "fewer-clicks.quality-preset-tooltip-filter", p.comparator .. " ", q_label }
        or { "fewer-clicks.quality-preset-tooltip", "", q_label }
      is_active = (not q_sel.filter_any)
        and (q_sel.quality == p.quality)
        and (not q_sel.supports_comparator or q_sel.comparator == p.comparator)
    end
    make_chip_button(
      p_tbl,
      cap,
      tip,
      { mod = "fewer-clicks", action = "quality_select_preset", index = p.index },
      is_active
    )
  end
  local save_btn = make_chip_button(
    p_tbl,
    "+",
    { "fewer-clicks.quality-save-preset-tooltip" },
    { mod = "fewer-clicks", action = "quality_save_preset" },
    false
  )
  save_btn.enabled = (q_sel.quality ~= nil)
  if q_sel.supports_comparator then
    local can_apply = (q_sel.quality ~= nil and not q_sel.filter_any)
    local apply_active = can_apply
      and active_q_filters ~= nil
      and active_q_filters[q_sel.comparator .. "/" .. q_sel.quality] == true
    local apply_tip
    if can_apply then
      local q_proto = prototypes.quality and prototypes.quality[q_sel.quality]
      local q_label = q_proto and q_proto.localised_name or q_sel.quality
      apply_tip = { "fewer-clicks.quality-apply-filter-tooltip", q_sel.comparator, q_label }
    else
      apply_tip = { "fewer-clicks.quality-apply-filter-disabled-tooltip" }
    end
    local apply_btn = make_chip_button(
      p_tbl,
      { "fewer-clicks.quality-apply-filter-caption" },
      apply_tip,
      { mod = "fewer-clicks", action = "quality_toggle_filter" },
      apply_active
    )
    apply_btn.enabled = can_apply
  end
end

local function render_candidate_grid(frame, player, entity, etype, mapping, state, candidates, active_sig, active_sig_name, selected_q, radius, robot_stack, has_warning)
  if #candidates == 0 then
    return
  end
  local deep = frame.add({
    type = "frame",
    style = has_warning and "fewer_clicks_warning_slot_frame" or "slot_button_deep_frame",
    direction = "vertical",
  })
  local cols = math.min(4, math.max(1, #candidates))
  local tbl = deep.add({
    type = "table",
    column_count = cols,
    style = "slot_table",
  })

  local nearby_recipes = nil
  local has_requests = (mapping ~= nil and mapping.has_requests == true)
  local need_recipe_preview = (has_requests or etype == "constant-combinator")
  if need_recipe_preview then
    nearby_recipes = context_search.collect_nearby_recipes(entity, radius)
  end

  for _, cand in ipairs(candidates) do
    local sig_key = cand.type .. "/" .. cand.name
    local sprite_path = (entity_util.RICH_TAG_BY_SIG_TYPE[cand.type] or cand.type) .. "/" .. cand.name
    local btn_style = "slot_button"
    local is_toggled = false
    local btn_number = nil

    if etype == "constant-combinator" then
      if state.active_signal_set[sig_key] then
        local val = state.active_signals[sig_key] or 0
        is_toggled = true
        btn_number = val
        btn_style = (val < 0) and "red_slot_button" or "slot_button"
      end
    elseif etype == "arithmetic-combinator" or etype == "decider-combinator" then
      is_toggled = state.active_signal_set[sig_key] == true
      if etype == "decider-combinator" and cand.type == "virtual" and state.active_signals[sig_key] ~= nil then
        btn_number = state.active_signals[sig_key]
        btn_style = (btn_number < 0) and "red_slot_button" or "slot_button"
      end
    elseif mapping.generic or (cand.type == "virtual" and entity_config.supports_condition_ui(etype, mapping)) then
      local is_circuit = active_sig ~= nil and (active_sig_name == cand.name) and ((active_sig.type or "item") == cand.type)
      if is_circuit then
        btn_style = "yellow_slot_button"
        is_toggled = true
      end
    else
      local is_filter = state.active_filters[cand.name] == true
      local is_circuit = active_sig ~= nil and (active_sig_name == cand.name) and ((active_sig.type or "item") == cand.type)
      btn_style = (is_circuit and not is_filter) and "yellow_slot_button" or "slot_button"
      is_toggled = is_filter
      local req_qty = state.active_requests and state.active_requests[cand.name] or nil
      if req_qty and req_qty > 0 then
        btn_number = req_qty
      end
    end

    local recipe_preview = nil
    local recipe_pending = nil
    local rec = nil
    if need_recipe_preview and cand.type ~= "virtual" then
      rec = context_search.find_recipe_fast(
        nearby_recipes,
        player.force,
        cand.type,
        cand.name,
        has_requests
      )
      if rec then
        recipe_preview = tooltips.format_recipe_preview(rec, etype, selected_q, player.index, robot_stack)
      else
        recipe_pending = true
      end
    end

    local cand_preset_ctx = {
      entity = entity,
      robot_stack = robot_stack,
      recipe = rec,
    }

    local btn_tags = {
      mod = "fewer-clicks",
      action = "pick",
      sig_type = cand.type,
      sig_name = cand.name,
    }
    if recipe_pending then
      btn_tags.recipe_pending = true
      btn_tags.reasons = cand.reasons
    end
    local btn = tbl.add({
      type = "sprite-button",
      sprite = sprite_path,
      style = btn_style,
      number = btn_number,
      raise_hover_events = true,
      tooltip = tooltips.build_candidate_tooltip(player, etype, mapping, state, cand.type, cand.name, state.has_filter_slots, cand.reasons, selected_q, recipe_preview, cand_preset_ctx),
      tags = btn_tags,
    })
    if is_toggled then
      btn.toggled = true
    end
    local comp = packing.get_unlocked_complementary(cand.type, cand.name, player.force)
    if comp then
      local comp_sprite = comp.type .. "/" .. comp.name
      if helpers.is_valid_sprite_path(comp_sprite) then
        local overlay = btn.add({
          type = "flow",
          direction = "horizontal",
          ignored_by_interaction = true,
        })
        overlay.style.size = 38
        overlay.style.padding = 1
        overlay.style.horizontal_align = "left"
        overlay.style.vertical_align = "top"
        local pill = overlay.add({
          type = "frame",
          style = "fewer_clicks_corner_badge",
          ignored_by_interaction = true,
        })
        pill.style.size = 18
        pill.style.padding = 2
        local badge = pill.add({
          type = "sprite",
          sprite = comp_sprite,
          resize_to_sprite = false,
          ignored_by_interaction = true,
        })
        badge.style.size = 14
        badge.style.stretch_image_to_widget_size = true
      end
    elseif (etype == "constant-combinator" or etype == "decider-combinator") and cand.type == "virtual"
      and mask_editor.has_editable_signal(entity, cand.name)
    then
      local overlay = btn.add({
        type = "flow",
        direction = "horizontal",
        ignored_by_interaction = true,
      })
      overlay.style.size = 38
      overlay.style.padding = 1
      overlay.style.horizontal_align = "left"
      overlay.style.vertical_align = "top"
      local badge = overlay.add({
        type = "sprite",
        sprite = "fewer-clicks-mask-badge",
        resize_to_sprite = false,
        ignored_by_interaction = true,
      })
      badge.style.size = 16
      badge.style.stretch_image_to_widget_size = true
    end
  end
end

local function render_preset_chips(frame, player_index, bucket)
  local presets = request_presets.get_player_presets(player_index, bucket)
  if #presets == 0 then
    return
  end
  local cur_row = nil
  local row_width = 0
  local max_row_width = 168
  for i, p in ipairs(presets) do
    local w = request_presets.estimate_chip_width(p)
    if not cur_row or (row_width > 0 and row_width + 2 + w > max_row_width) then
      cur_row = frame.add({ type = "flow", direction = "horizontal" })
      cur_row.style.top_margin = 2
      cur_row.style.horizontal_spacing = 2
      row_width = 0
    else
      row_width = row_width + 2
    end
    row_width = row_width + w

    make_chip_button(
      cur_row,
      request_presets.format_preset_caption(p),
      request_presets.build_preset_tooltip(p),
      { mod = "fewer-clicks", action = "req_preset_select", bucket = bucket, index = i },
      p.active == true
    )
  end
end

local function render_non_requestable_warning(frame, bad_signals)
  if not (bad_signals and #bad_signals > 0) then
    return
  end
  local w_flow = frame.add({ type = "flow", direction = "vertical" })
  w_flow.style.top_margin = 4
  local hdr = w_flow.add({
    type = "label",
    style = "bold_red_label",
    caption = { "fewer-clicks.warning-non-requestable-header", tostring(#bad_signals) },
  })
  hdr.style.bottom_margin = 2

  local deep = w_flow.add({
    type = "frame",
    style = "fewer_clicks_warning_slot_frame",
    direction = "vertical",
  })
  local cols = math.min(4, math.max(1, #bad_signals))
  local tbl = deep.add({
    type = "table",
    column_count = cols,
    style = "slot_table",
  })
  for _, sig in ipairs(bad_signals) do
    local sp = sig.type .. "/" .. sig.name
    local proto = entity_util.get_signal_proto(sig.type, sig.name)
    local label = proto and proto.localised_name or sig.name
    local icon = entity_util.make_signal_richtext(sig.type, sig.name, sig.quality)
    local tip
    if sig.replacement then
      local rproto = entity_util.get_signal_proto(sig.replacement.type, sig.replacement.name)
      local rlabel = rproto and rproto.localised_name or sig.replacement.name
      local ricon = entity_util.make_signal_richtext(sig.replacement.type, sig.replacement.name, sig.quality)
      tip = { "fewer-clicks.tooltip-non-requestable-swap", icon, label, sig.type, ricon, rlabel }
    else
      tip = { "fewer-clicks.tooltip-non-requestable-clear", icon, label, sig.type }
    end
    tbl.add({
      type = "sprite-button",
      sprite = sp,
      style = "red_slot_button",
      number = sig.display_val,
      tooltip = tip,
      tags = {
        mod = "fewer-clicks",
        action = "fix_non_requestable",
        sec_index = sig.sec_index,
        slot_index = sig.slot_index,
        rep_type = sig.replacement and sig.replacement.type or nil,
        rep_name = sig.replacement and sig.replacement.name or nil,
      },
    })
  end
end

local function render_combinator_controls(frame, player, entity, net_ing, all_ing, selected_q, robot_stack)
  local value_rows = {
    {
      bucket = request_presets.BUCKET_COMBINATOR_ITEM,
      label_key = "fewer-clicks.label-item-value",
      tip = { "fewer-clicks.tooltip-comb-preset-input-item", tostring(robot_stack or 1) },
    },
    {
      bucket = request_presets.BUCKET_COMBINATOR_FLUID,
      label_key = "fewer-clicks.label-fluid-value",
      tip = { "fewer-clicks.tooltip-comb-preset-input-fluid" },
    },
  }
  for _, row_spec in ipairs(value_rows) do
    local row = frame.add({ type = "flow", direction = "horizontal" })
    row.style.top_margin = 4
    row.style.vertical_align = "center"
    row.style.horizontal_spacing = 4

    local lbl = row.add({ type = "label", caption = { row_spec.label_key } })
    lbl.style.minimal_width = 36

    local tf = row.add({
      type = "textfield",
      text = "",
      lose_focus_on_confirm = true,
      tooltip = row_spec.tip,
      tags = { mod = "fewer-clicks", action = "req_preset_input", bucket = row_spec.bucket },
    })
    tf.style.width = 124

    render_preset_chips(frame, player.index, row_spec.bucket)
  end

  if all_ing and #all_ing > 0 then
    local ing_flow = frame.add({ type = "flow", direction = "horizontal" })
    ing_flow.style.top_margin = 4
    ing_flow.style.horizontal_spacing = 4
    if net_ing and #net_ing > 0 then
      make_chip_button(
        ing_flow,
        { "fewer-clicks.btn-block-inputs", tostring(#net_ing) },
        tooltips.build_block_ingredients_tooltip(player, entity, net_ing, false, selected_q, robot_stack),
        { mod = "fewer-clicks", action = "add_block_ingredients", include_intermediates = false },
        false
      )
    end
    if #all_ing > (net_ing and #net_ing or 0) then
      make_chip_button(
        ing_flow,
        { "fewer-clicks.btn-all-ingredients", tostring(#all_ing) },
        tooltips.build_block_ingredients_tooltip(player, entity, all_ing, true, selected_q, robot_stack),
        { mod = "fewer-clicks", action = "add_block_ingredients", include_intermediates = true },
        false
      )
    end
  end
end

local function render_station_section(frame, station_summary, reservoir_prob)
  if not (station_summary or reservoir_prob) then
    return
  end
  local s_flow = frame.add({
    type = "flow",
    name = M.STATION_STACKS_FLOW_NAME,
    direction = "vertical",
  })
  s_flow.style.top_margin = 4
  local sep = s_flow.add({ type = "line", direction = "horizontal" })
  sep.style.bottom_margin = 2
  if station_summary then
    local lbl = s_flow.add({
      type = "label",
      name = M.STATION_STACKS_LABEL_NAME,
      style = "bold_label",
      caption = station_stacks.format_caption(station_summary),
      tooltip = station_stacks.format_tooltip(station_summary),
    })
    lbl.style.font_color = { 255, 230, 192 }
  end
  if reservoir_prob then
    local wlbl = s_flow.add({
      type = "label",
      name = M.STATION_WARNING_LABEL_NAME,
      style = "bold_label",
      caption = reservoir_check.format_panel_warning(reservoir_prob),
      tooltip = reservoir_check.build_alert_message(reservoir_prob),
    })
    wlbl.style.font_color = { 255, 115, 100 }
  end
end

local function render_condition_bar(frame, player, entity, etype, state, selected_q)
  local bucket = entity_config.get_preset_bucket(etype, state.cond_target)
  local input_flow = frame.add({ type = "flow", direction = "horizontal" })
  input_flow.style.top_margin = 4
  input_flow.style.vertical_align = "center"

  local robot_stack = (etype ~= "pump") and request_presets.get_robot_stack_size(entity, player.force) or nil
  local input_tip = (etype == "pump")
    and { "fewer-clicks.tooltip-cond-preset-input-fluid" }
    or { "fewer-clicks.tooltip-cond-preset-input", tostring(robot_stack or 1) }

  local tf = input_flow.add({
    type = "textfield",
    text = "",
    icon_selector = true,
    lose_focus_on_confirm = true,
    tooltip = input_tip,
    tags = { mod = "fewer-clicks", action = "cond_preset_input", bucket = bucket },
  })
  tf.style.width = 164

  local has_selected_sig = (state.circuit_enabled == true
    and state.circuit_cond ~= nil
    and state.circuit_cond.first_signal ~= nil
    and state.circuit_cond.first_signal.name ~= nil)

  local presets = condition_presets.get_player_cond_presets(player.index, bucket)
  if #presets > 0 then
    local cur_row = nil
    local row_width = 0
    local max_row_width = 168
    for i, p in ipairs(presets) do
      if not p.signal or entity_util.is_valid_signal(p.signal) then
        local w = condition_presets.estimate_chip_width(p)
        if not cur_row or (row_width > 0 and row_width + 2 + w > max_row_width) then
          cur_row = frame.add({ type = "flow", direction = "horizontal" })
          cur_row.style.top_margin = 2
          cur_row.style.horizontal_spacing = 2
          row_width = 0
        else
          row_width = row_width + 2
        end
        row_width = row_width + w

        local target_sig, resolved_val = condition_presets.resolve_preset_target(p, entity, etype, state, selected_q, player.force)
        make_chip_button(
          cur_row,
          condition_presets.format_cond_preset_caption(p),
          condition_presets.build_cond_preset_tooltip(p, target_sig, resolved_val, has_selected_sig),
          { mod = "fewer-clicks", action = "cond_preset_apply", bucket = bucket, index = i },
          p.active == true
        )
      end
    end
  end
end

local function render_request_preset_bar(frame, player, robot_stack)
  local input_flow = frame.add({ type = "flow", direction = "horizontal" })
  input_flow.style.top_margin = 4
  input_flow.style.vertical_align = "center"

  local tf = input_flow.add({
    type = "textfield",
    text = "",
    lose_focus_on_confirm = true,
    tooltip = { "fewer-clicks.tooltip-req-preset-input", tostring(robot_stack or 1) },
    tags = { mod = "fewer-clicks", action = "req_preset_input", bucket = request_presets.DEFAULT_BUCKET },
  })
  tf.style.width = 164

  render_preset_chips(frame, player.index, request_presets.DEFAULT_BUCKET)
end

--- Render the relative helper GUI for `player` and `entity`.
--- Does not mutate `open_station_combinators` or register tick handlers.
---@param player LuaPlayer
---@param entity LuaEntity?
---@return { rendered: boolean, has_station: boolean, station_sig: string? }
function M.render(player, entity)
  M.destroy_panel(player)
  if not (player and player.valid and entity and entity.valid) then
    return { rendered = false, has_station = false, station_sig = nil }
  end

  local mapping, etype = entity_config.get_gui_mapping(entity)
  if not mapping then
    return { rendered = false, has_station = false, station_sig = nil }
  end

  local settings = player.mod_settings
  local radius = settings["fewer-clicks-search-radius"].value --[[@as number]]
  local max_count = settings["fewer-clicks-max-suggestions"].value --[[@as integer]]

  local recent_tbl = storage.recent and storage.recent[player.index]
  local recent_list
  if mapping.mode == "both" then
    recent_list = recent_tbl
  else
    recent_list = recent_tbl and recent_tbl[mapping.mode] or nil
  end

  local candidates, has_nearby_quality = context_search.find_candidates(entity, mapping.mode, radius, max_count, recent_list)
  local q_sel = quality_state.get_entity_selection(player, entity, etype, mapping, has_nearby_quality)
  local selected_q = q_sel.signal_quality
  local unlocked_qualities = (mapping.mode ~= "fluid") and entity_util.get_unlocked_qualities(player) or {}
  local state = entity_config.get_active_state(entity, etype, mapping, q_sel)
  local active_sig = state.circuit_enabled and state.circuit_cond and state.circuit_cond.first_signal or nil
  local active_sig_name = active_sig and active_sig.name or nil

  local net_ing, all_ing = nil, nil
  local station_summary = nil
  local reservoir_prob = nil
  local has_station = false
  local station_sig = nil
  local bad_signals = {}
  if etype == "constant-combinator" then
    net_ing, all_ing = context_search.find_nearby_block_ingredients(entity, radius)
    station_summary, reservoir_prob, station_sig = M.compute_station_panel_state(player, entity)
    has_station = (station_summary ~= nil or reservoir_prob ~= nil)
    bad_signals = entity_config.find_non_requestable_combinator_signals(entity, has_station)
  end

  local has_bad_signals = (#bad_signals > 0)
  local can_cond_ui = entity_config.supports_condition_ui(etype, mapping)
  local show_condition_bar = can_cond_ui and state.is_connected == true
  local show_request_bar = (mapping.has_requests == true)
  local show_combinator_bar = (etype == "constant-combinator")
  local robot_stack = (show_request_bar or show_combinator_bar)
    and request_presets.get_robot_stack_size(entity, player.force)
    or nil

  if #candidates == 0
    and not active_sig_name
    and not show_condition_bar
    and not show_request_bar
    and not show_combinator_bar
    and not next(state.active_filters)
    and not next(state.active_quality_filters)
    and not next(state.active_signal_set)
    and not (#unlocked_qualities > 1 and q_sel.supports_comparator and q_sel.expanded)
    and not (all_ing and #all_ing > 0)
    and not station_summary
    and not reservoir_prob
    and not has_bad_signals
  then
    return { rendered = false, has_station = has_station, station_sig = station_sig }
  end

  local frame = player.gui.relative.add({
    type = "frame",
    name = M.PANEL_NAME,
    direction = "vertical",
    caption = { "fewer-clicks.gui-title" },
    anchor = {
      gui = mapping.gui,
      position = defines.relative_gui_position.right,
      ghost_mode = "both",
    },
  })

  render_candidate_grid(frame, player, entity, etype, mapping, state, candidates, active_sig, active_sig_name, selected_q, radius, robot_stack, has_bad_signals)

  if show_combinator_bar then
    render_non_requestable_warning(frame, bad_signals)
    render_combinator_controls(frame, player, entity, net_ing, all_ing, selected_q, robot_stack)
    render_station_section(frame, station_summary, reservoir_prob)
  end

  if show_request_bar then
    render_request_preset_bar(frame, player, robot_stack)
  end

  if show_condition_bar then
    if show_request_bar then
      local sep = frame.add({ type = "line", direction = "horizontal" })
      sep.style.top_margin = 4
      sep.style.bottom_margin = 2
    end
    render_condition_bar(frame, player, entity, etype, state, selected_q)
  end

  render_quality_section(frame, player, entity, etype, mapping, unlocked_qualities, q_sel, state)

  return { rendered = true, has_station = has_station, station_sig = station_sig }
end

return M
