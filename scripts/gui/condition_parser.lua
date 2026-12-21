-- Stateless parser for Fewer Clicks condition preset strings (e.g. `<1x`, `any<2x`, `[signal-check]>=1`).

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local request_expr = require("scripts.gui.request_expr")

local M = {}

local SIGNAL_SHORTCUTS = {
  any = { type = "virtual", name = "signal-anything" },
  anything = { type = "virtual", name = "signal-anything" },
  all = { type = "virtual", name = "signal-everything" },
  everything = { type = "virtual", name = "signal-everything" },
}

local COMP_CANON = {
  [">"] = ">",
  ["<"] = "<",
  ["="] = "=",
  ["=="] = "=",
  [">="] = "≥",
  ["≥"] = "≥",
  ["<="] = "≤",
  ["≤"] = "≤",
  ["!="] = "≠",
  ["~="] = "≠",
  ["<>"] = "≠",
  ["≠"] = "≠",
}

local COMP_PATTERNS = {
  { ">=", "≥" },
  { "<=", "≤" },
  { "!=", "≠" },
  { "~=", "≠" },
  { "<>", "≠" },
  { "==", "=" },
  { "≥", "≥" },
  { "≤", "≤" },
  { "≠", "≠" },
  { "=", "=" },
  { ">", ">" },
  { "<", "<" },
}

--- Canonicalize a Factorio comparator string to Unicode form.
---@param comp? string
---@return string?
function M.canon_comparator(comp)
  return COMP_CANON[comp] or comp
end

--- Resolve a bare signal name or shortcut (`any`, `all`, `check`, etc.) to a SignalID.
---@param name? string
---@param quality? string
---@return SignalID?
function M.try_bare_signal(name, quality)
  if not name or name == "" then
    return nil
  end
  local lower = string.lower(name)
  local sc = SIGNAL_SHORTCUTS[lower]
  if sc then
    return { type = sc.type, name = sc.name }
  end
  local search_order = {
    "virtual",
    "item",
    "fluid",
    "entity",
    "recipe",
    "space-location",
    "asteroid-chunk",
    "quality",
  }
  for _, stype in ipairs(search_order) do
    if entity_util.get_signal_proto(stype, name) then
      local sig = { type = stype, name = name }
      if entity_util.QUALITY_CAPABLE_SIG_TYPES[stype] and quality and prototypes.quality and prototypes.quality[quality] then
        sig.quality = quality
      end
      return sig
    end
  end
  local pref = "signal-" .. name
  if entity_util.get_signal_proto("virtual", pref) then
    return { type = "virtual", name = pref }
  end
  return nil
end

--- Parse the contents inside `[...]` as a rich-text signal reference.
---@param inner string
---@return SignalID?
function M.parse_bracket_signal(inner)
  local s = inner:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end
  local img_spec = s:match("^img%s*=%s*(.+)$")
  if img_spec then
    local raw_t, raw_n = img_spec:match("^([^/%.]+)[/%.](.+)$")
    if raw_t and raw_n then
      local stype = entity_util.RICH_TAG_TO_SIG_TYPE[string.lower(raw_t)]
      if stype and entity_util.get_signal_proto(stype, raw_n) then
        return { type = stype, name = raw_n }
      end
    end
    return nil
  end

  local base_part = s
  local quality = nil
  local comma_pos = s:find(",", 1, true)
  if comma_pos then
    base_part = s:sub(1, comma_pos - 1):match("^%s*(.-)%s*$")
    local rest = s:sub(comma_pos + 1)
    quality = rest:match("quality%s*=%s*([^,%s]+)")
    if quality and (not prototypes.quality or not prototypes.quality[quality]) then
      return nil
    end
  end

  local eq_pos = base_part:find("=", 1, true)
  if eq_pos then
    local raw_t = base_part:sub(1, eq_pos - 1):match("^%s*(.-)%s*$")
    local raw_n = base_part:sub(eq_pos + 1):match("^%s*(.-)%s*$")
    local stype = entity_util.RICH_TAG_TO_SIG_TYPE[string.lower(raw_t)]
    if not stype or not entity_util.get_signal_proto(stype, raw_n) then
      return nil
    end
    local sig = { type = stype, name = raw_n }
    if entity_util.QUALITY_CAPABLE_SIG_TYPES[stype] and quality then
      sig.quality = quality
    end
    return sig
  end

  return M.try_bare_signal(base_part, quality)
end

local function find_comparator_at(s, start_pos, anchor_start)
  local best_pos, best_end, best_canon = nil, nil, nil
  for _, entry in ipairs(COMP_PATTERNS) do
    local p1, p2 = string.find(s, entry[1], start_pos, true)
    if p1 then
      if anchor_start then
        if p1 == start_pos and (not best_end or p2 > best_end) then
          best_pos, best_end, best_canon = p1, p2, entry[2]
        end
      else
        if not best_pos or p1 < best_pos or (p1 == best_pos and p2 > best_end) then
          best_pos, best_end, best_canon = p1, p2, entry[2]
        end
      end
    end
  end
  return best_pos, best_end, best_canon
end

--- Parse a condition preset string into `{ signal, comparator, value, stacks }`, or nil if invalid.
---@param text any
---@param default_allow_stacks? boolean
---@return table?
function M.parse_condition_preset(text, default_allow_stacks)
  if type(text) ~= "string" then
    return nil
  end
  local s = text:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end

  local sig = nil
  local comp_start, comp_end, comp

  if s:sub(1, 1) == "[" then
    local close_idx = s:find("]", 2, true)
    if not close_idx then
      return nil
    end
    sig = M.parse_bracket_signal(s:sub(2, close_idx - 1))
    if not sig then
      return nil
    end
    local after = close_idx + 1
    while after <= #s and s:sub(after, after):match("%s") do
      after = after + 1
    end
    comp_start, comp_end, comp = find_comparator_at(s, after, true)
  else
    comp_start, comp_end, comp = find_comparator_at(s, 1, false)
    if comp_start and comp_start > 1 then
      local sig_prefix = s:sub(1, comp_start - 1):match("^%s*(.-)%s*$")
      if sig_prefix ~= "" then
        sig = M.try_bare_signal(sig_prefix, nil)
        if not sig then
          return nil
        end
      end
    end
  end

  if not comp then
    return nil
  end

  local val_str = s:sub(comp_end + 1):match("^%s*(.-)%s*$")
  local allow_item_vars = default_allow_stacks ~= false
  if sig then
    allow_item_vars = (sig.type ~= "fluid")
  end

  local val_spec = value_spec.parse_value_spec(val_str, allow_item_vars)
  if val_spec then
    return {
      signal = sig,
      comparator = comp,
      value = val_spec.value,
      stacks = val_spec.stacks,
    }
  end

  local parsed = request_expr.parse(val_str)
  if not parsed or parsed.uses_c or parsed.uses_i then
    return nil
  end
  if not allow_item_vars and (parsed.uses_s or parsed.uses_r) then
    return nil
  end
  if request_expr.is_literal_number(parsed) then
    local v = request_expr.eval_signed_int(parsed, {})
    if v == nil then
      return nil
    end
    return {
      signal = sig,
      comparator = comp,
      value = v,
      stacks = false,
    }
  end
  return {
    signal = sig,
    comparator = comp,
    expr = parsed.expr,
    expr_key = parsed.key,
    value = 0,
    stacks = false,
  }
end

return M
