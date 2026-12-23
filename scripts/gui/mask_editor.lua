-- 32-bit train network bitmask editor popup for virtual signals on constant combinators.

local entity_util = require("scripts.common.entity_util")
local section_util = require("scripts.common.section_util")

local M = {}

M.WINDOW_NAME = "fewer_clicks_mask_editor"

local BITS_TABLE_NAME = "fewer_clicks_mask_bits"
local HEX_INPUT_NAME = "fewer_clicks_mask_hex"
local DEC_INPUT_NAME = "fewer_clicks_mask_dec"
local SUMMARY_LABEL_NAME = "fewer_clicks_mask_summary"
local COMMENT_INPUT_NAME = "fewer_clicks_mask_comment"
local PRESETS_SCROLL_NAME = "fewer_clicks_mask_presets_scroll"
local PRESETS_LIST_NAME = "fewer_clicks_mask_presets_list"

local CLICK_ACTIONS = {
  mask_close = true,
  mask_toggle_bit = true,
  mask_set_const = true,
  mask_invert = true,
  mask_clear = true,
  mask_save_preset = true,
  mask_apply_preset = true,
  mask_delete_preset = true,
}

local CONFIRM_ACTIONS = {
  mask_hex_input = true,
  mask_dec_input = true,
  mask_comment_input = true,
}

--- Return true if `action` is a mask editor click action.
---@param action any
---@return boolean
function M.handles_click_action(action)
  return action ~= nil and CLICK_ACTIONS[action] == true
end

--- Return true if `action` is a mask editor confirm action.
---@param action any
---@return boolean
function M.handles_confirm_action(action)
  return action ~= nil and CONFIRM_ACTIONS[action] == true
end

--- Convert any number to an unsigned 32-bit integer in [0, 4294967295].
---@param val any
---@return integer
function M.to_u32(val)
  local n = tonumber(val) or 0
  return bit32.band(math.floor(n), 0xFFFFFFFF)
end

--- Convert any number to a signed 32-bit integer in [-2147483648, 2147483647].
---@param val any
---@return integer
function M.to_i32(val)
  local u = M.to_u32(val)
  if u >= 0x80000000 then
    return u - 0x100000000
  end
  return u
end

--- Format a 32-bit integer as an uppercase 0x-prefixed 8-digit hex string.
---@param val any
---@return string
function M.format_hex(val)
  return string.format("0x%08X", M.to_u32(val))
end

--- Format the set bits (1-based) of a 32-bit mask as compact ranges (e.g. "1, 3-4").
---@param val any
---@return string
function M.format_bits_summary(val)
  local u = M.to_u32(val)
  if u == 0 then
    return "none"
  end
  if u == 0xFFFFFFFF then
    return "all"
  end
  local parts = {}
  local i = 1
  while i <= 32 do
    if bit32.band(u, bit32.lshift(1, i - 1)) ~= 0 then
      local start_b = i
      while i < 32 and bit32.band(u, bit32.lshift(1, i)) ~= 0 do
        i = i + 1
      end
      if start_b == i then
        parts[#parts + 1] = tostring(start_b)
      else
        parts[#parts + 1] = tostring(start_b) .. "-" .. tostring(i)
      end
    end
    i = i + 1
  end
  return table.concat(parts, ", ")
end

--- Parse a hex string (optional 0x/0X/# prefix, 1-8 hex digits) to signed 32-bit int, or nil.
---@param str any
---@return integer?
function M.parse_hex(str)
  if type(str) ~= "string" then
    return nil
  end
  local trimmed = str:match("^%s*(.-)%s*$")
  if not trimmed or trimmed == "" then
    return nil
  end
  local body = trimmed:gsub("^0[xX]", ""):gsub("^#", "")
  if body == "" or #body > 8 or not body:match("^[0-9a-fA-F]+$") then
    return nil
  end
  local u = tonumber(body, 16)
  if not u then
    return nil
  end
  return M.to_i32(u)
end

--- Parse a decimal integer string in [-2147483648, 4294967295] to signed 32-bit int, or nil.
---@param str any
---@return integer?
function M.parse_dec(str)
  if type(str) ~= "string" then
    return nil
  end
  local trimmed = str:match("^%s*(.-)%s*$")
  if not trimmed or not trimmed:match("^[+-]?%d+$") then
    return nil
  end
  local n = tonumber(trimmed)
  if not n or n < -2147483648 or n > 4294967295 then
    return nil
  end
  return M.to_i32(n)
end

local function find_virtual_signal_section(entity, sig_name)
  if not (entity and entity.valid and entity_util.effective_type(entity) == "constant-combinator") then
    return nil, nil, nil
  end
  local ok_cb, cb = pcall(function() return entity.get_control_behavior() end)
  if not (ok_cb and cb and cb.valid and cb.sections) then
    return nil, nil, nil
  end
  local fallback_sec, fallback_idx, fallback_flt = nil, nil, nil
  for _, sec in ipairs(cb.sections) do
    if sec.valid and sec.is_manual then
      local midx, mflt = section_util.find_signal_slot(sec, "virtual", sig_name, "normal")
      if midx then
        if sec.active then
          return sec, midx, mflt
        elseif not fallback_sec then
          fallback_sec = sec
          fallback_idx = midx
          fallback_flt = mflt
        end
      end
    end
  end
  return fallback_sec, fallback_idx, fallback_flt
end

local function is_decider(entity)
  return entity ~= nil and entity.valid and entity_util.effective_type(entity) == "decider-combinator"
end

local function find_decider_output_in_branch(params, branch, sig_name)
  local list = params and params[branch]
  if not list then
    return nil, nil
  end
  local fallback_idx, fallback_out = nil, nil
  for i, out in ipairs(list) do
    local sig = out and out.signal
    if sig and (sig.type or "item") == "virtual" and sig.name == sig_name then
      if out.copy_count_from_input == false then
        return i, out
      elseif not fallback_idx then
        fallback_idx = i
        fallback_out = out
      end
    end
  end
  return fallback_idx, fallback_out
end

local function find_decider_output(cb, sig_name, preferred_branch)
  if not (cb and cb.valid) then
    return nil, nil, nil
  end
  local params = cb.parameters
  if not params then
    return nil, nil, nil
  end
  if preferred_branch then
    local idx, out = find_decider_output_in_branch(params, preferred_branch, sig_name)
    if idx then
      return preferred_branch, idx, out
    end
    return nil, nil, nil
  end
  local idx, out = find_decider_output_in_branch(params, "outputs", sig_name)
  if idx then
    return "outputs", idx, out
  end
  idx, out = find_decider_output_in_branch(params, "else_outputs", sig_name)
  if idx then
    return "else_outputs", idx, out
  end
  return nil, nil, nil
end

--- Return true if `entity` already holds an editable virtual signal/output named `sig_name`.
---@param entity LuaEntity?
---@param sig_name string?
---@return boolean
function M.has_editable_signal(entity, sig_name)
  if not (entity and entity.valid and sig_name and sig_name ~= "") then
    return false
  end
  if is_decider(entity) then
    local cb = entity.get_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
    local found_branch = find_decider_output(cb, sig_name, nil)
    return found_branch ~= nil
  end
  local sec, midx = find_virtual_signal_section(entity, sig_name)
  return sec ~= nil and midx ~= nil
end

--- Read a virtual signal's signed 32-bit value from a constant or decider combinator.
---@param entity LuaEntity?
---@param sig_name string
---@param branch? "outputs"|"else_outputs"
---@return integer, boolean
function M.read_signal_value(entity, sig_name, branch)
  if not (entity and entity.valid) then
    return 0, false
  end
  if is_decider(entity) then
    local cb = entity.get_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
    local _, idx, out = find_decider_output(cb, sig_name, branch)
    if idx and out and out.copy_count_from_input == false then
      local cval = (out.constant ~= nil) and out.constant or 1
      return M.to_i32(cval), true
    end
    return 0, false
  end
  local sec, midx, mflt = find_virtual_signal_section(entity, sig_name)
  if sec and midx and mflt then
    return M.to_i32(mflt.min or 0), true
  end
  return 0, false
end

--- Write a signed 32-bit value for a virtual signal on a constant or decider combinator.
---@param entity LuaEntity?
---@param sig_name string
---@param new_i32 integer
---@param branch? "outputs"|"else_outputs"
---@return boolean
function M.write_signal_value(entity, sig_name, new_i32, branch)
  if not (entity and entity.valid) then
    return false
  end
  if not (prototypes.virtual_signal and prototypes.virtual_signal[sig_name]) then
    return false
  end
  if is_decider(entity) then
    local cb = entity.get_or_create_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
    if not (cb and cb.valid) then
      return false
    end
    local target_branch = branch or "outputs"
    local _, idx, existing = find_decider_output(cb, sig_name, target_branch)
    local out = {
      signal = { type = "virtual", name = sig_name },
      copy_count_from_input = false,
      constant = M.to_i32(new_i32),
      networks = existing and existing.networks or nil,
    }
    if idx then
      if target_branch == "else_outputs" then
        cb.set_else_output(idx, out)
      else
        cb.set_output(idx, out)
      end
      return true
    end
    return false
  end
  local sec, midx = find_virtual_signal_section(entity, sig_name)
  if not (sec and sec.valid and midx) then
    return false
  end
  section_util.set_signal_slot(sec, midx, "virtual", sig_name, M.to_i32(new_i32), nil, "normal")
  return true
end

--- Clear a virtual signal slot from a constant combinator or output from a decider combinator.
---@param entity LuaEntity?
---@param sig_name string
---@param branch? "outputs"|"else_outputs"
---@return boolean
function M.clear_signal(entity, sig_name, branch)
  if not (entity and entity.valid) then
    return false
  end
  if is_decider(entity) then
    local cb = entity.get_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
    if not (cb and cb.valid) then
      return false
    end
    local found_branch, idx = find_decider_output(cb, sig_name, branch)
    if not idx and branch then
      found_branch, idx = find_decider_output(cb, sig_name, nil)
    end
    if idx then
      if found_branch == "else_outputs" then
        cb.remove_else_output(idx)
      else
        cb.remove_output(idx)
      end
      return true
    end
    return false
  end
  local sec, midx = find_virtual_signal_section(entity, sig_name)
  if sec and midx then
    pcall(function() sec.clear_slot(midx) end)
    return true
  end
  return false
end

--- Return saved mask entries for `(force_index, sig_name)` without mutating storage.
---@param force_index? uint
---@param sig_name? string
---@return { mask: integer, comment: string }[]
function M.get_saved_masks(force_index, sig_name)
  if not (force_index and sig_name) then
    return {}
  end
  local by_force = storage.mask_presets and storage.mask_presets[force_index]
  local list = by_force and by_force[sig_name]
  return list or {}
end

--- Find a saved mask entry matching `mask_val` (normalized to signed 32-bit int).
---@param force_index? uint
---@param sig_name? string
---@param mask_val any
---@return { mask: integer, comment: string }?, integer?
function M.find_saved_mask(force_index, sig_name, mask_val)
  local list = M.get_saved_masks(force_index, sig_name)
  local norm = M.to_i32(mask_val)
  for i, entry in ipairs(list) do
    if entry.mask == norm then
      return entry, i
    end
  end
  return nil, nil
end

--- Save or update a commented mask entry for `(force_index, sig_name)`.
---@param force_index uint
---@param sig_name string
---@param mask_val any
---@param comment any
---@return { mask: integer, comment: string }?
function M.save_mask(force_index, sig_name, mask_val, comment)
  if not (force_index and sig_name and type(comment) == "string") then
    return nil
  end
  local trimmed = comment:match("^%s*(.-)%s*$")
  if not trimmed or trimmed == "" then
    return nil
  end
  local norm = M.to_i32(mask_val)
  storage.mask_presets = storage.mask_presets or {}
  local by_force = storage.mask_presets[force_index]
  if not by_force then
    by_force = {}
    storage.mask_presets[force_index] = by_force
  end
  local list = by_force[sig_name]
  if not list then
    list = {}
    by_force[sig_name] = list
  end
  for _, entry in ipairs(list) do
    if entry.mask == norm then
      entry.comment = trimmed
      return entry
    end
  end
  local entry = { mask = norm, comment = trimmed }
  list[#list + 1] = entry
  return entry
end

--- Delete a saved mask entry for `(force_index, sig_name)`.
---@param force_index uint
---@param sig_name string
---@param mask_val any
---@return boolean
function M.delete_saved_mask(force_index, sig_name, mask_val)
  if not (force_index and sig_name and storage.mask_presets) then
    return false
  end
  local by_force = storage.mask_presets[force_index]
  local list = by_force and by_force[sig_name]
  if not list then
    return false
  end
  local norm = M.to_i32(mask_val)
  for i, entry in ipairs(list) do
    if entry.mask == norm then
      table.remove(list, i)
      if #list == 0 then
        by_force[sig_name] = nil
      end
      return true
    end
  end
  return false
end

local function build_single_bit_comments(force_index, sig_name)
  local map = {}
  local list = M.get_saved_masks(force_index, sig_name)
  if #list == 0 then
    return map
  end
  for i = 1, 32 do
    local bit_i = M.to_i32(bit32.lshift(1, i - 1))
    for _, entry in ipairs(list) do
      if entry.mask == bit_i then
        map[i] = entry.comment
        break
      end
    end
  end
  return map
end

--- Return an exact saved mask comment, or a summary of matching single-bit comments, or nil.
---@param force_index? uint
---@param sig_name? string
---@param val any
---@return string?
function M.describe_mask(force_index, sig_name, val)
  if not (force_index and sig_name) then
    return nil
  end
  local exact = M.find_saved_mask(force_index, sig_name, val)
  if exact then
    return exact.comment
  end
  local bit_comments = build_single_bit_comments(force_index, sig_name)
  if not next(bit_comments) then
    return nil
  end
  local u = M.to_u32(val)
  local parts = {}
  local total = 0
  for i = 1, 32 do
    if bit32.band(u, bit32.lshift(1, i - 1)) ~= 0 then
      local c = bit_comments[i]
      if c then
        total = total + 1
        if #parts < 6 then
          parts[#parts + 1] = tostring(i) .. ": " .. c
        end
      end
    end
  end
  if #parts == 0 then
    return nil
  end
  if total > 6 then
    parts[#parts + 1] = "..."
  end
  return table.concat(parts, ", ")
end

local function find_descendant(root, name)
  if not (root and root.valid) then
    return nil
  end
  if root.name == name then
    return root
  end
  for _, child in ipairs(root.children) do
    local found = find_descendant(child, name)
    if found then
      return found
    end
  end
  return nil
end

--- Return true when the mask editor window is currently open for `player`.
---@param player LuaPlayer?
---@return boolean
function M.is_open(player)
  if not (player and player.valid) then
    return false
  end
  local win = player.gui.screen[M.WINDOW_NAME]
  return win ~= nil and win.valid
end

--- Close the mask editor window and clear its tracking entry for `player`.
---@param player LuaPlayer?
function M.close(player)
  if not (player and player.valid) then
    return
  end
  if storage.open_mask_editor then
    storage.open_mask_editor[player.index] = nil
  end
  local win = player.gui.screen[M.WINDOW_NAME]
  if win and win.valid then
    win.destroy()
  end
end

local function sync_controls(win, force_index, sig_name, val_i32, present, state, force_comment_sync)
  local u = M.to_u32(val_i32)
  local bit_comments = build_single_bit_comments(force_index, sig_name)
  local tbl = find_descendant(win, BITS_TABLE_NAME)
  if tbl and tbl.valid then
    for i = 1, 32 do
      local btn = tbl["bit_" .. i]
      if btn and btn.valid then
        local bit_u = bit32.lshift(1, i - 1)
        local bit_i = M.to_i32(bit_u)
        btn.toggled = bit32.band(u, bit_u) ~= 0
        local bcomment = bit_comments[i]
        if bcomment then
          btn.tooltip = { "fewer-clicks.mask-bit-tooltip-comment", tostring(i), tostring(bit_i), M.format_hex(bit_u), bcomment }
        else
          btn.tooltip = { "fewer-clicks.mask-bit-tooltip", tostring(i), tostring(bit_i), M.format_hex(bit_u) }
        end
      end
    end
  end
  local hex_tf = find_descendant(win, HEX_INPUT_NAME)
  if hex_tf and hex_tf.valid then
    hex_tf.text = M.format_hex(val_i32)
  end
  local dec_tf = find_descendant(win, DEC_INPUT_NAME)
  if dec_tf and dec_tf.valid then
    dec_tf.text = tostring(M.to_i32(val_i32))
  end
  local summary_lbl = find_descendant(win, SUMMARY_LABEL_NAME)
  if summary_lbl and summary_lbl.valid then
    local bits_str = M.format_bits_summary(val_i32)
    if present then
      local note = M.describe_mask(force_index, sig_name, val_i32)
      if note then
        summary_lbl.caption = { "fewer-clicks.mask-summary-note", bits_str, note }
      else
        summary_lbl.caption = { "fewer-clicks.mask-summary", bits_str }
      end
    else
      summary_lbl.caption = { "fewer-clicks.mask-summary-unset" }
    end
  end

  local comment_tf = find_descendant(win, COMMENT_INPUT_NAME)
  if comment_tf and comment_tf.valid and (force_comment_sync or state.last_synced_val ~= val_i32) then
    local exact = M.find_saved_mask(force_index, sig_name, val_i32)
    comment_tf.text = exact and exact.comment or ""
  end
  state.last_synced_val = val_i32

  local scroll = find_descendant(win, PRESETS_SCROLL_NAME)
  local list_flow = find_descendant(win, PRESETS_LIST_NAME)
  if list_flow and list_flow.valid then
    list_flow.clear()
    local presets = M.get_saved_masks(force_index, sig_name)
    if scroll and scroll.valid then
      scroll.visible = (#presets > 0)
    end
    for _, entry in ipairs(presets) do
      local row = list_flow.add({ type = "flow", direction = "horizontal" })
      row.style.vertical_align = "center"
      row.style.horizontal_spacing = 4
      local bits_summary = M.format_bits_summary(entry.mask)
      local pbtn = row.add({
        type = "button",
        caption = "[color=#ffe6c0]" .. bits_summary .. "[/color]  " .. entry.comment,
        tooltip = {
          "fewer-clicks.mask-preset-tooltip",
          entry.comment,
          M.format_hex(entry.mask),
          tostring(entry.mask),
          bits_summary,
        },
        tags = { mod = "fewer-clicks", action = "mask_apply_preset", mask = entry.mask },
      })
      pbtn.toggled = (present and entry.mask == val_i32)
      pbtn.style.height = 24
      pbtn.style.horizontally_stretchable = true
      pbtn.style.horizontal_align = "left"
      pbtn.style.left_padding = 6
      pbtn.style.right_padding = 6
      local dbtn = row.add({
        type = "sprite-button",
        style = "tool_button_red",
        sprite = "utility/trash",
        tooltip = { "fewer-clicks.mask-btn-delete-tooltip" },
        tags = { mod = "fewer-clicks", action = "mask_delete_preset", mask = entry.mask },
      })
      dbtn.style.size = 24
      dbtn.style.padding = 2
    end
  end
end

--- Sync the open mask editor window controls in place without resetting window position.
---@param player LuaPlayer?
---@param force_comment_sync? boolean
function M.refresh(player, force_comment_sync)
  if not (player and player.valid) then
    return
  end
  local win = player.gui.screen[M.WINDOW_NAME]
  if not (win and win.valid) then
    return
  end
  local state = storage.open_mask_editor and storage.open_mask_editor[player.index]
  if not (state and state.entity and state.entity.valid and state.sig_name) then
    M.close(player)
    return
  end
  local force_index = player.force and player.force.index or nil
  local val_i32, present = M.read_signal_value(state.entity, state.sig_name, state.branch)
  sync_controls(win, force_index, state.sig_name, val_i32, present, state, force_comment_sync == true)
end

--- Open (or retarget) the 32-bit mask editor popup for `entity` and virtual signal `sig_name`.
--- Does NOT set `player.opened`, keeping the vanilla combinator GUI and Fewer Clicks panel open.
---@param player LuaPlayer
---@param entity LuaEntity
---@param sig_name string
---@return boolean
function M.open(player, entity, sig_name)
  if not (player and player.valid and entity and entity.valid) then
    return false
  end
  if not (prototypes.virtual_signal and prototypes.virtual_signal[sig_name]) then
    return false
  end

  local branch = nil
  if is_decider(entity) then
    local cb = entity.get_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
    local found_branch = find_decider_output(cb, sig_name, nil)
    if not found_branch then
      return false
    end
    branch = found_branch
  else
    local sec, midx = find_virtual_signal_section(entity, sig_name)
    if not (sec and midx) then
      return false
    end
  end

  local prev_loc = nil
  local existing = player.gui.screen[M.WINDOW_NAME]
  if existing and existing.valid then
    prev_loc = existing.location
    existing.destroy()
  end

  storage.open_mask_editor = storage.open_mask_editor or {}
  local editor_state = {
    entity = entity,
    sig_name = sig_name,
    branch = branch,
    last_synced_val = nil,
  }
  storage.open_mask_editor[player.index] = editor_state

  local val_i32, present = M.read_signal_value(entity, sig_name, branch)
  local proto = prototypes.virtual_signal[sig_name]
  local sig_label = proto and proto.localised_name or sig_name
  local sig_icon = "[virtual-signal=" .. sig_name .. "]"

  local frame = player.gui.screen.add({
    type = "frame",
    name = M.WINDOW_NAME,
    direction = "vertical",
  })

  local titlebar = frame.add({ type = "flow", direction = "horizontal" })
  titlebar.drag_target = frame
  titlebar.style.horizontal_spacing = 8
  local title_lbl = titlebar.add({
    type = "label",
    style = "frame_title",
    caption = { "fewer-clicks.mask-editor-title", sig_icon, sig_label },
    ignored_by_interaction = true,
  })
  title_lbl.style.top_margin = -3
  title_lbl.style.bottom_margin = 3
  local drag = titlebar.add({
    type = "empty-widget",
    style = "draggable_space_header",
    ignored_by_interaction = true,
  })
  drag.style.horizontally_stretchable = true
  drag.style.height = 24
  drag.style.left_margin = 4
  drag.style.right_margin = 4
  titlebar.add({
    type = "sprite-button",
    style = "frame_action_button",
    sprite = "utility/close",
    tags = { mod = "fewer-clicks", action = "mask_close" },
  })

  local inner_frame = frame.add({
    type = "frame",
    style = "inside_shallow_frame_with_padding",
    direction = "vertical",
  })
  local inner = inner_frame.add({
    type = "flow",
    direction = "vertical",
  })
  inner.style.vertical_spacing = 6

  local tbl = inner.add({
    type = "table",
    name = BITS_TABLE_NAME,
    column_count = 8,
  })
  tbl.style.horizontal_spacing = 2
  tbl.style.vertical_spacing = 2
  for i = 1, 32 do
    local bit_u = bit32.lshift(1, i - 1)
    local bit_i = M.to_i32(bit_u)
    local btn = tbl.add({
      type = "button",
      name = "bit_" .. i,
      caption = tostring(i),
      tooltip = { "fewer-clicks.mask-bit-tooltip", tostring(i), tostring(bit_i), M.format_hex(bit_u) },
      tags = { mod = "fewer-clicks", action = "mask_toggle_bit", bit = i },
    })
    btn.style.width = 36
    btn.style.height = 26
    btn.style.padding = 0
  end

  local io_row = inner.add({ type = "flow", direction = "horizontal" })
  io_row.style.vertical_align = "center"
  io_row.style.horizontal_spacing = 6

  io_row.add({ type = "label", caption = { "fewer-clicks.mask-label-hex" } })
  local hex_tf = io_row.add({
    type = "textfield",
    name = HEX_INPUT_NAME,
    text = M.format_hex(val_i32),
    lose_focus_on_confirm = true,
    tags = { mod = "fewer-clicks", action = "mask_hex_input" },
  })
  hex_tf.style.width = 110

  io_row.add({ type = "label", caption = { "fewer-clicks.mask-label-dec" } })
  local dec_tf = io_row.add({
    type = "textfield",
    name = DEC_INPUT_NAME,
    text = tostring(val_i32),
    lose_focus_on_confirm = true,
    tags = { mod = "fewer-clicks", action = "mask_dec_input" },
  })
  dec_tf.style.width = 120

  local btn_row = inner.add({ type = "flow", direction = "horizontal" })
  btn_row.style.horizontal_spacing = 4
  local quick_specs = {
    { caption_key = "fewer-clicks.mask-btn-all", tags = { mod = "fewer-clicks", action = "mask_set_const", value = -1 } },
    { caption_key = "fewer-clicks.mask-btn-none", tags = { mod = "fewer-clicks", action = "mask_set_const", value = 0 } },
    { caption_key = "fewer-clicks.mask-btn-invert", tags = { mod = "fewer-clicks", action = "mask_invert" } },
    { caption_key = "fewer-clicks.mask-btn-clear", tags = { mod = "fewer-clicks", action = "mask_clear" } },
  }
  for _, spec in ipairs(quick_specs) do
    local qb = btn_row.add({
      type = "button",
      caption = { spec.caption_key },
      tags = spec.tags,
    })
    qb.style.height = 26
    qb.style.horizontally_stretchable = true
  end

  local summary_lbl = inner.add({
    type = "label",
    name = SUMMARY_LABEL_NAME,
    caption = "",
  })
  summary_lbl.style.font_color = { 180, 180, 180 }

  inner.add({ type = "line", direction = "horizontal" })

  local save_row = inner.add({ type = "flow", direction = "horizontal" })
  save_row.style.vertical_align = "center"
  save_row.style.horizontal_spacing = 4
  local comment_tf = save_row.add({
    type = "textfield",
    name = COMMENT_INPUT_NAME,
    text = "",
    icon_selector = true,
    lose_focus_on_confirm = true,
    tooltip = { "fewer-clicks.mask-comment-tooltip" },
    tags = { mod = "fewer-clicks", action = "mask_comment_input" },
  })
  comment_tf.style.horizontally_stretchable = true
  comment_tf.style.minimal_width = 180
  local save_btn = save_row.add({
    type = "button",
    caption = { "fewer-clicks.mask-btn-save" },
    tags = { mod = "fewer-clicks", action = "mask_save_preset" },
  })
  save_btn.style.height = 26

  local scroll = inner.add({
    type = "scroll-pane",
    name = PRESETS_SCROLL_NAME,
    vertical_scroll_policy = "auto",
    horizontal_scroll_policy = "never",
  })
  scroll.style.maximal_height = 180
  scroll.style.horizontally_stretchable = true
  local list_flow = scroll.add({
    type = "flow",
    name = PRESETS_LIST_NAME,
    direction = "vertical",
  })
  list_flow.style.vertical_spacing = 2

  local force_index = player.force and player.force.index or nil
  sync_controls(frame, force_index, sig_name, val_i32, present, editor_state, true)

  if prev_loc then
    frame.location = prev_loc
  else
    frame.force_auto_center()
  end
  return true
end

local function save_current_comment(player, state, raw_text)
  local trimmed = type(raw_text) == "string" and raw_text:match("^%s*(.-)%s*$") or ""
  if trimmed == "" then
    player.create_local_flying_text({
      text = { "fewer-clicks.mask-comment-empty" },
      create_at_cursor = true,
    })
    return false
  end
  local cur_i32 = M.read_signal_value(state.entity, state.sig_name, state.branch)
  local saved = M.save_mask(player.force.index, state.sig_name, cur_i32, trimmed)
  if not saved then
    return false
  end
  M.refresh(player, true)
  return true
end

--- Handle a mask editor button click. Returns true if the combinator or saved masks changed.
---@param player LuaPlayer
---@param tags table
---@param event EventData.on_gui_click
---@return boolean
function M.on_gui_click(player, tags, event)
  local action = tags.action
  if action == "mask_close" then
    M.close(player)
    return false
  end
  local state = storage.open_mask_editor and storage.open_mask_editor[player.index]
  if not (state and state.entity and state.entity.valid and state.sig_name) then
    M.close(player)
    return false
  end
  local entity = state.entity
  local sig_name = state.sig_name
  local branch = state.branch
  local cur_i32 = M.read_signal_value(entity, sig_name, branch)
  local cur_u = M.to_u32(cur_i32)

  local mutated = false
  if action == "mask_toggle_bit" then
    local bit_idx = tags.bit --[[@as integer?]]
    if bit_idx and bit_idx >= 1 and bit_idx <= 32 then
      local bit_u = bit32.lshift(1, bit_idx - 1)
      local next_i32 = event.shift
        and M.to_i32(bit_u)
        or M.to_i32(bit32.bxor(cur_u, bit_u))
      mutated = M.write_signal_value(entity, sig_name, next_i32, branch)
    end
  elseif action == "mask_set_const" then
    local next_i32 = M.to_i32(tags.value or 0)
    mutated = M.write_signal_value(entity, sig_name, next_i32, branch)
  elseif action == "mask_invert" then
    mutated = M.write_signal_value(entity, sig_name, M.to_i32(bit32.bnot(cur_u)), branch)
  elseif action == "mask_clear" then
    mutated = M.clear_signal(entity, sig_name, branch)
    M.close(player)
    return mutated
  elseif action == "mask_save_preset" then
    local win = player.gui.screen[M.WINDOW_NAME]
    local comment_tf = find_descendant(win, COMMENT_INPUT_NAME)
    return save_current_comment(player, state, comment_tf and comment_tf.text or "")
  elseif action == "mask_apply_preset" then
    local target = M.to_i32(tags.mask or 0)
    if event.control and event.button == defines.mouse_button_type.right then
      local deleted = M.delete_saved_mask(player.force.index, sig_name, target)
      M.refresh(player, true)
      return deleted
    elseif event.shift and event.button == defines.mouse_button_type.left then
      mutated = M.write_signal_value(entity, sig_name, M.to_i32(bit32.bor(cur_u, M.to_u32(target))), branch)
    elseif event.shift and event.button == defines.mouse_button_type.right then
      mutated = M.write_signal_value(entity, sig_name, M.to_i32(bit32.band(cur_u, bit32.bnot(M.to_u32(target)))), branch)
    elseif event.button == defines.mouse_button_type.left then
      mutated = M.write_signal_value(entity, sig_name, target, branch)
    end
  elseif action == "mask_delete_preset" then
    local deleted = M.delete_saved_mask(player.force.index, sig_name, tags.mask or 0)
    M.refresh(player, true)
    return deleted
  end

  M.refresh(player, false)
  return mutated
end

--- Handle confirming the hex, decimal, or comment mask editor textfield. Returns true if mutated.
---@param player LuaPlayer
---@param el LuaGuiElement
---@param tags table
---@return boolean
function M.on_gui_confirmed(player, el, tags)
  local state = storage.open_mask_editor and storage.open_mask_editor[player.index]
  if not (state and state.entity and state.entity.valid and state.sig_name) then
    M.close(player)
    return false
  end
  local entity = state.entity
  local sig_name = state.sig_name
  local branch = state.branch
  local cur_i32 = M.read_signal_value(entity, sig_name, branch)
  local action = tags.action

  if action == "mask_hex_input" then
    local parsed = M.parse_hex(el.text)
    if parsed == nil then
      player.create_local_flying_text({
        text = { "fewer-clicks.mask-invalid-hex", el.text },
        create_at_cursor = true,
      })
      el.text = M.format_hex(cur_i32)
      return false
    end
    local ok = M.write_signal_value(entity, sig_name, parsed, branch)
    M.refresh(player, false)
    return ok
  elseif action == "mask_dec_input" then
    local parsed = M.parse_dec(el.text)
    if parsed == nil then
      player.create_local_flying_text({
        text = { "fewer-clicks.mask-invalid-dec", el.text },
        create_at_cursor = true,
      })
      el.text = tostring(cur_i32)
      return false
    end
    local ok = M.write_signal_value(entity, sig_name, parsed, branch)
    M.refresh(player, false)
    return ok
  elseif action == "mask_comment_input" then
    return save_current_comment(player, state, el.text)
  end
  return false
end

return M
