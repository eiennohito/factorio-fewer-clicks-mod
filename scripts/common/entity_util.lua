-- Shared entity, signal, quality, filter, and localized-text helpers for Fewer Clicks.

local M = {}

M.PROTO_TABLE_BY_SIG_TYPE = {
  ["item"] = "item",
  ["fluid"] = "fluid",
  ["virtual"] = "virtual_signal",
  ["entity"] = "entity",
  ["recipe"] = "recipe",
  ["space-location"] = "space_location",
  ["asteroid-chunk"] = "asteroid_chunk",
  ["quality"] = "quality",
}

M.RICH_TAG_BY_SIG_TYPE = {
  ["item"] = "item",
  ["fluid"] = "fluid",
  ["virtual"] = "virtual-signal",
  ["entity"] = "entity",
  ["recipe"] = "recipe",
  ["space-location"] = "space-location",
  ["asteroid-chunk"] = "asteroid-chunk",
  ["quality"] = "quality",
}

M.RICH_TAG_TO_SIG_TYPE = {
  ["item"] = "item",
  ["fluid"] = "fluid",
  ["virtual-signal"] = "virtual",
  ["virtual"] = "virtual",
  ["entity"] = "entity",
  ["recipe"] = "recipe",
  ["space-location"] = "space-location",
  ["asteroid-chunk"] = "asteroid-chunk",
  ["quality"] = "quality",
}

M.QUALITY_CAPABLE_SIG_TYPES = {
  ["item"] = true,
  ["entity"] = true,
  ["recipe"] = true,
  ["asteroid-chunk"] = true,
}

M.KNOWN_HUB_NAMES = {
  ["cybersyn-combinator"] = true,
  ["cybersyn2-combinator"] = true,
  ["cybersyn2-combinator-io"] = true,
  ["logistic-train-stop-input"] = true,
}

--- Effective entity prototype type (unwraps entity-ghost).
---@param entity LuaEntity
---@return string
function M.effective_type(entity)
  if entity.type == "entity-ghost" then
    return entity.ghost_type
  end
  return entity.type
end

--- Effective entity prototype name (unwraps entity-ghost).
---@param entity LuaEntity
---@return string
function M.effective_name(entity)
  if entity.type == "entity-ghost" then
    return entity.ghost_name
  end
  return entity.name
end

--- Stable identity key for an entity within a single pass.
---@param entity LuaEntity
---@return uint|string
function M.entity_key(entity)
  return entity.unit_number or tostring(entity)
end

--- Return true when `entity` is a non-selectable mod-internal helper entity whose signals should not be extracted.
---@param entity LuaEntity?
---@return boolean
function M.is_hidden_entity(entity)
  if not (entity and entity.valid) then
    return true
  end
  local proto = (entity.type == "entity-ghost") and entity.ghost_prototype or entity.prototype
  if not proto then
    return false
  end
  if not proto.selectable_in_game then
    return true
  end
  local sb = proto.selection_box
  if not sb or sb.left_top.x >= sb.right_bottom.x or sb.left_top.y >= sb.right_bottom.y then
    return true
  end
  return false
end

--- Return true if `name` matches a known train logistics hub (Cybersyn 1/2, LTN).
---@param name? string
---@return boolean
function M.is_logistics_hub_name(name)
  if not name then
    return false
  end
  if M.KNOWN_HUB_NAMES[name] then
    return true
  end
  if string.find(name, "cybersyn", 1, true)
    or string.find(name, "ltn", 1, true)
    or string.find(name, "logistic%-train")
  then
    return true
  end
  return false
end

--- Extract a prototype name string from a filter table, LuaPrototype userdata, or string.
---@param f any
---@return string?
function M.extract_filter_name(f)
  if not f then
    return nil
  end
  local t = type(f)
  if t == "string" then
    return f
  end
  if t == "table" or t == "userdata" then
    local n = f.name
    if type(n) == "string" then
      return n
    end
    if type(n) == "userdata" or type(n) == "table" then
      return type(n.name) == "string" and n.name or nil
    end
  end
  return nil
end

--- Extract a quality name string from a filter table, userdata, or string.
---@param f any
---@return string?
function M.extract_filter_quality(f)
  if not f then
    return nil
  end
  local t = type(f)
  if t == "string" or t == "userdata" then
    return "normal"
  end
  if t == "table" then
    if f.quality then
      if type(f.quality) == "string" then
        return f.quality
      end
      return f.quality.name or "normal"
    end
    return nil
  end
  return nil
end

local QUALITY_COMPARATOR_CANON = {
  ["="] = "=",
  ["<"] = "<",
  [">"] = ">",
  ["≤"] = "≤",
  ["<="] = "≤",
  ["≥"] = "≥",
  [">="] = "≥",
  ["≠"] = "≠",
  ["!="] = "≠",
}

--- Canonicalize a quality filter comparator string, returning nil if unknown.
---@param comp any
---@return string?
function M.canon_quality_comparator(comp)
  if type(comp) ~= "string" then
    return nil
  end
  return QUALITY_COMPARATOR_CANON[comp]
end

--- Extract a canonical quality comparator from an ItemFilter/SignalFilter table.
--- Returns nil when quality is nil/any (or input is not a table with quality).
---@param f any
---@return string?
function M.extract_filter_comparator(f)
  local t = type(f)
  if t == "string" or t == "userdata" then
    return "="
  end
  if t ~= "table" or f.quality == nil then
    return nil
  end
  if type(f.comparator) == "string" then
    return M.canon_quality_comparator(f.comparator) or "="
  end
  return "="
end

--- Return true when `(quality, comparator)` represents a non-default quality constraint.
---@param q? string
---@param comp? string
---@return boolean
function M.is_non_default_quality(q, comp)
  if type(q) ~= "string" or q == "" then
    return false
  end
  if q ~= "normal" then
    return true
  end
  return type(comp) == "string" and comp ~= "" and comp ~= "="
end

--- Return true when the quality feature flag and quality mod are both active.
---@return boolean
function M.is_quality_mod_active()
  return (script.feature_flags and script.feature_flags.quality == true)
    and (script.active_mods and script.active_mods["quality"] ~= nil)
end

--- Return visible quality prototypes unlocked for `player`'s force, sorted by level.
---@param player LuaPlayer?
---@return LuaQualityPrototype[]
function M.get_unlocked_qualities(player)
  if not M.is_quality_mod_active() then
    return {}
  end
  local force = player and player.valid and player.force or nil
  local list = {}
  for _, q in pairs(prototypes.quality) do
    if not q.hidden and (not force or force.is_quality_unlocked(q.name)) then
      list[#list + 1] = q
    end
  end
  table.sort(list, function(a, b)
    if a.level ~= b.level then
      return a.level < b.level
    end
    return a.name < b.name
  end)
  return list
end

--- Look up the runtime prototype for a signal type and name.
---@param sig_type? string
---@param sig_name? string
---@return any
function M.get_signal_proto(sig_type, sig_name)
  local tbl_name = M.PROTO_TABLE_BY_SIG_TYPE[sig_type or "item"]
  if not tbl_name or not sig_name then
    return nil
  end
  local tbl = prototypes[tbl_name]
  return tbl and tbl[sig_name] or nil
end

--- Return true if `sig` references an existing runtime signal and quality prototype.
---@param sig any
---@return boolean
function M.is_valid_signal(sig)
  if type(sig) ~= "table" or type(sig.name) ~= "string" then
    return false
  end
  if not M.get_signal_proto(sig.type or "item", sig.name) then
    return false
  end
  if sig.quality and (not prototypes.quality or not prototypes.quality[sig.quality]) then
    return false
  end
  return true
end

--- Return a clean shallow copy of a signal ID table, or nil if invalid.
---@param sig any
---@return SignalID?
function M.copy_signal_id(sig)
  if type(sig) ~= "table" or type(sig.name) ~= "string" or sig.name == "" then
    return nil
  end
  local stype = sig.type or "item"
  local out = { type = stype, name = sig.name }
  if M.QUALITY_CAPABLE_SIG_TYPES[stype] and type(sig.quality) == "string" and sig.quality ~= "" then
    out.quality = sig.quality
  end
  return out
end

--- Compare two signal ID tables for structural equality.
---@param a any
---@param b any
---@return boolean
function M.signals_equal(a, b)
  if a == nil and b == nil then
    return true
  end
  if a == nil or b == nil then
    return false
  end
  return (a.type or "item") == (b.type or "item")
    and a.name == b.name
    and (a.quality or nil) == (b.quality or nil)
end

--- Build a Factorio rich-text tag for a signal (including quality when applicable).
---@param sig_type? string
---@param sig_name string
---@param quality? string
---@return string
function M.make_signal_richtext(sig_type, sig_name, quality)
  local stype = sig_type or "item"
  local tag = M.RICH_TAG_BY_SIG_TYPE[stype] or stype
  if M.QUALITY_CAPABLE_SIG_TYPES[stype] and M.is_quality_mod_active() and quality and quality ~= "normal" then
    return "[" .. tag .. "=" .. sig_name .. ",quality=" .. quality .. "]"
  end
  return "[" .. tag .. "=" .. sig_name .. "]"
end

--- Join an array of LocalisedString lines with newlines while respecting Factorio's 20-element tuple limit.
---@param lines LocalisedString[]
---@return LocalisedString
function M.join_lines_chunked(lines)
  if #lines == 0 then
    return ""
  end
  if #lines == 1 then
    return lines[1]
  end
  local chunks = {}
  local i = 1
  while i <= #lines do
    ---@type LocalisedString[]
    local chunk = { "" }
    local stop = math.min(#lines, i + 5)
    for j = i, stop do
      if j > i then
        chunk[#chunk + 1] = "\n"
      end
      chunk[#chunk + 1] = lines[j]
    end
    chunks[#chunks + 1] = chunk
    i = stop + 1
  end
  while #chunks > 1 do
    local next_chunks = {}
    local k = 1
    while k <= #chunks do
      ---@type LocalisedString[]
      local merged = { "" }
      local stop = math.min(#chunks, k + 5)
      for m = k, stop do
        if m > k then
          merged[#merged + 1] = "\n"
        end
        merged[#merged + 1] = chunks[m]
      end
      next_chunks[#next_chunks + 1] = merged
      k = stop + 1
    end
    chunks = next_chunks
  end
  return chunks[1]
end

return M
