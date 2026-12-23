-- Value parsing, SI/stack formatting, int32 clamping, and preset limit settings.

local M = {}

M.DEFAULT_MAX_PRESETS = 6
M.INT32_MIN = -2147483648
M.INT32_MAX = 2147483647

M.SI_UNITS = {
  { div = 1000000000, suffix = "G" },
  { div = 1000000, suffix = "M" },
  { div = 1000, suffix = "k" },
}

--- Round a number to the nearest integer (avoiding -0).
---@param n number
---@return integer
function M.round_int(n)
  local r = (n >= 0) and math.floor(n + 0.5) or math.ceil(n - 0.5)
  if r == 0 then
    return 0
  end
  return r
end

--- Round and clamp a number to signed 32-bit integer range.
---@param n number
---@return integer
function M.clamp_int32(n)
  local r = M.round_int(n)
  if r < M.INT32_MIN then
    return M.INT32_MIN
  elseif r > M.INT32_MAX then
    return M.INT32_MAX
  end
  return r
end

--- Round a number away from zero (`ceil(|n|) * sign(n)` with floating-point tolerance).
---@param n number
---@return integer
function M.round_away_from_zero(n)
  if math.abs(n) < 1e-9 then
    return 0
  end
  if n > 0 then
    return math.ceil(n - 1e-9)
  end
  return math.floor(n + 1e-9)
end

--- Round away from zero and clamp a number to signed 32-bit integer range.
---@param n number
---@return integer
function M.clamp_int32_away(n)
  local r = M.round_away_from_zero(n)
  if r < M.INT32_MIN then
    return M.INT32_MIN
  elseif r > M.INT32_MAX then
    return M.INT32_MAX
  end
  return r
end

--- Clamp a floating-point number to signed 32-bit range (avoiding -0).
---@param n number
---@return number
function M.clamp_float_int32(n)
  if n == 0 then
    return 0
  end
  if n < M.INT32_MIN then
    return M.INT32_MIN
  elseif n > M.INT32_MAX then
    return M.INT32_MAX
  end
  return n
end

--- Normalize a raw value spec table or number into `{ value = number, stacks = boolean }`.
---@param raw any
---@return { value: number, stacks: boolean }
function M.normalize_val_spec(raw)
  if type(raw) == "table" and type(raw.value) == "number" then
    local val = raw.stacks and M.clamp_float_int32(raw.value) or M.clamp_int32(raw.value)
    return { value = val, stacks = raw.stacks == true }
  elseif type(raw) == "number" then
    return { value = M.clamp_int32(raw), stacks = false }
  end
  return { value = 0, stacks = false }
end

--- Parse a numeric expression with optional k/M/G SI suffix and optional trailing `x` stack marker.
---@param text any
---@param allow_stacks boolean
---@return { value: number, stacks: boolean }?
function M.parse_value_spec(text, allow_stacks)
  if type(text) ~= "string" then
    return nil
  end
  local s = text:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end
  s = s:gsub("×", "x")

  local sign_str, num_str, suf = s:match("^([+-]?)(%d+%.?%d*)(.*)$")
  if not num_str then
    sign_str, num_str, suf = s:match("^([+-]?)(%.%d+)(.*)$")
  end
  if not num_str then
    return nil
  end

  local num = tonumber(sign_str .. num_str)
  if not num then
    return nil
  end

  local lsuf = string.lower(suf or "")
  local is_stacks = false
  if lsuf:sub(-1) == "x" then
    if not allow_stacks then
      return nil
    end
    is_stacks = true
    lsuf = lsuf:sub(1, -2)
  end

  local mult
  if lsuf == "" then
    mult = 1
  elseif lsuf == "k" then
    mult = 1000
  elseif lsuf == "m" then
    mult = 1000000
  elseif lsuf == "g" then
    mult = 1000000000
  else
    return nil
  end

  local raw = num * mult
  if is_stacks then
    local nearest = M.round_int(raw)
    local val
    if math.abs(raw - nearest) < 1e-6 then
      val = nearest
    else
      if raw >= 0 then
        val = math.floor(raw * 100 + 0.5) / 100
      else
        val = math.ceil(raw * 100 - 0.5) / 100
      end
    end
    return { value = M.clamp_float_int32(val), stacks = true }
  end
  return { value = M.clamp_int32(raw), stacks = false }
end

--- Format a decimal number with trailing zeros stripped.
---@param val number
---@param max_decimals? integer
---@return string
function M.format_trimmed_decimal(val, max_decimals)
  if val == 0 then
    return "0"
  end
  local nearest = M.round_int(val)
  if math.abs(val - nearest) < 1e-6 then
    return string.format("%.0f", nearest)
  end
  local fmt = "%." .. tostring(max_decimals or 2) .. "f"
  local str = string.format(fmt, val)
  str = str:gsub("(%..-)0+$", "%1"):gsub("%.$", "")
  if str == "-0" then
    return "0"
  end
  return str
end

--- Format a number using SI suffixes (k/M/G).
---@param n number
---@param lossless? boolean
---@return string
function M.format_si_number(n, lossless)
  local abs_n = math.abs(n)
  for _, u in ipairs(M.SI_UNITS) do
    if abs_n >= u.div then
      if lossless then
        local scaled100 = (n / u.div) * 100
        if math.abs(scaled100 - M.round_int(scaled100)) < 1e-6 then
          return M.format_trimmed_decimal(n / u.div, 2) .. u.suffix
        end
      else
        return M.format_trimmed_decimal(n / u.div, 1) .. u.suffix
      end
    end
  end
  return M.format_trimmed_decimal(n, 2)
end

--- Format a value spec with SI suffixes and optional trailing `x`.
---@param spec any
---@param lossless? boolean
---@return string
function M.format_value_spec(spec, lossless)
  local s = M.normalize_val_spec(spec)
  local num_str = M.format_si_number(s.value, lossless)
  if s.stacks then
    return num_str .. "x"
  end
  return num_str
end

--- Read the player's configured max saved presets count.
---@param player_index? uint
---@return integer
function M.get_player_max_presets(player_index)
  local player = player_index and game.get_player(player_index)
  if player and player.valid then
    local s = player.mod_settings["fewer-clicks-max-presets"]
    local val = s and s.value
    if type(val) == "number" and val >= 1 then
      return math.floor(val)
    end
  end
  return M.DEFAULT_MAX_PRESETS
end

--- Return true if auto-save of manual condition edits is enabled for `player_index`.
---@param player_index? uint
---@return boolean
function M.is_auto_save_presets_enabled(player_index)
  local player = player_index and game.get_player(player_index)
  if player and player.valid then
    local s = player.mod_settings["fewer-clicks-auto-save-presets"]
    if s then
      return s.value == true
    end
  end
  return false
end

return M
