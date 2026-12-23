-- Pure Lua 5.2 arithmetic expression parser, AST cache, and evaluator for requester/buffer chest presets.
-- Supports SI units (k/m/g), variables (s, r, c, i), operators (+, -, *, /), unary +/-, parentheses,
-- implicit multiplication, and arbitrary-arity min(...) / max(...).

local value_spec = require("scripts.common.value_spec")

local M = {}

local MAX_DEPTH = 32

local SI_MULTIPLIERS = {
  k = 1000,
  m = 1000000,
  g = 1000000000,
}

local VALID_VARS = {
  s = true,
  r = true,
  c = true,
  i = true,
}

local VALID_FUNCS = {
  min = true,
  max = true,
  round = true,
}

-- Read-only derived cache from canonical expression key -> parsed object (MP-safe).
---@type table<string, table|false>
local ast_cache = {}

local function normalize_display_expr(text)
  local s = text:match("^%s*(.-)%s*$")
  s = s:gsub("×", "*"):gsub("÷", "/")
  s = s:gsub("%s+", " ")
  return s
end

--- Compute a canonical deduplication key for an expression string.
---@param text string
---@return string
function M.normalize_key(text)
  if type(text) ~= "string" then
    return ""
  end
  local s = text:gsub("×", "*"):gsub("÷", "/")
  s = s:gsub("%s+", "")
  return string.lower(s)
end

local function is_ident_start(ch)
  return ch ~= "" and ch:match("^[a-zA-Z_]$") ~= nil
end

local function is_ident_char(ch)
  return ch ~= "" and ch:match("^[a-zA-Z0-9_]$") ~= nil
end

---@param str string
---@return table[]?
local function tokenize(str)
  local s = str:match("^%s*(.-)%s*$")
  if s == "" then
    return nil
  end
  s = s:gsub("×", "*"):gsub("÷", "/")

  local tokens = {}
  local pos = 1
  local len = #s

  while pos <= len do
    local ch = s:sub(pos, pos)
    if ch:match("%s") then
      pos = pos + 1
    elseif ch:match("%d") or (ch == "." and s:sub(pos + 1, pos + 1):match("%d")) then
      local num_str = s:match("^%d+%.?%d*", pos)
      if not num_str then
        num_str = s:match("^%.%d+", pos)
      end
      if not num_str then
        return nil
      end
      local after_num = pos + #num_str
      -- Reject malformed decimals like `1.2.3`.
      if s:sub(after_num, after_num) == "." then
        return nil
      end
      local num = tonumber(num_str)
      if not num then
        return nil
      end
      pos = after_num

      -- Consume SI unit suffix only when NOT followed by an identifier character,
      -- so `2m` -> 2000000 and `min(2m, s)` works, while `2min(r, s)` -> `2 * min(r, s)`.
      local suf = string.lower(s:sub(pos, pos))
      local mult = SI_MULTIPLIERS[suf]
      if mult and not is_ident_start(s:sub(pos + 1, pos + 1)) then
        num = num * mult
        pos = pos + 1
      end
      tokens[#tokens + 1] = { kind = "num", value = num }
    elseif is_ident_start(ch) then
      local ident = s:match("^[a-zA-Z_][a-zA-Z0-9_]*", pos)
      if not ident then
        return nil
      end
      pos = pos + #ident
      local lower = string.lower(ident)
      if VALID_FUNCS[lower] then
        tokens[#tokens + 1] = { kind = "func", value = lower }
      elseif VALID_VARS[lower] then
        tokens[#tokens + 1] = { kind = "var", value = lower }
      else
        return nil
      end
    elseif ch == "+" or ch == "-" or ch == "*" or ch == "/" then
      tokens[#tokens + 1] = { kind = "op", value = ch }
      pos = pos + 1
    elseif ch == "(" then
      tokens[#tokens + 1] = { kind = "lparen", value = "(" }
      pos = pos + 1
    elseif ch == ")" then
      tokens[#tokens + 1] = { kind = "rparen", value = ")" }
      pos = pos + 1
    elseif ch == "," then
      tokens[#tokens + 1] = { kind = "comma", value = "," }
      pos = pos + 1
    else
      return nil
    end
  end

  if #tokens == 0 then
    return nil
  end
  return tokens
end

--- Parse an expression string into a cached parsed descriptor, or nil if invalid.
---@param text any
---@return table?
function M.parse(text)
  if type(text) ~= "string" then
    return nil
  end
  local display = normalize_display_expr(text)
  if display == "" then
    return nil
  end
  local key = string.lower(display:gsub("%s+", ""))
  local cached = ast_cache[key]
  if cached ~= nil then
    if cached == false then
      return nil
    end
    return {
      ast = cached.ast,
      expr = display,
      key = key,
      uses_c = cached.uses_c,
      uses_r = cached.uses_r,
      uses_s = cached.uses_s,
      uses_i = cached.uses_i,
      is_constant = cached.is_constant,
    }
  end

  local tokens = tokenize(display)
  if not tokens then
    ast_cache[key] = false
    return nil
  end

  local idx = 1
  local uses_c = false
  local uses_r = false
  local uses_s = false
  local uses_i = false

  local function peek()
    return tokens[idx]
  end

  local function consume()
    local tok = tokens[idx]
    idx = idx + 1
    return tok
  end

  local parse_expr

  local function parse_primary(depth)
    if depth > MAX_DEPTH then
      return nil
    end
    local tok = peek()
    if not tok then
      return nil
    end
    if tok.kind == "num" then
      consume()
      return { kind = "num", value = tok.value }
    elseif tok.kind == "var" then
      consume()
      if tok.value == "c" then
        uses_c = true
      elseif tok.value == "r" then
        uses_r = true
      elseif tok.value == "s" then
        uses_s = true
      elseif tok.value == "i" then
        uses_i = true
      end
      return { kind = "var", name = tok.value }
    elseif tok.kind == "func" then
      local fname = tok.value
      consume()
      local lp = peek()
      if not (lp and lp.kind == "lparen") then
        return nil
      end
      consume()
      local args = {}
      local first_arg = parse_expr(depth + 1)
      if not first_arg then
        return nil
      end
      args[#args + 1] = first_arg
      while peek() and peek().kind == "comma" do
        consume()
        local arg = parse_expr(depth + 1)
        if not arg then
          return nil
        end
        args[#args + 1] = arg
      end
      local rp = peek()
      if not (rp and rp.kind == "rparen") then
        return nil
      end
      consume()
      if fname == "round" and #args ~= 1 then
        return nil
      end
      return { kind = "call", name = fname, args = args }
    elseif tok.kind == "lparen" then
      consume()
      local inner = parse_expr(depth + 1)
      if not inner then
        return nil
      end
      local rp = peek()
      if not (rp and rp.kind == "rparen") then
        return nil
      end
      consume()
      return inner
    end
    return nil
  end

  local function parse_implicit_mul(depth)
    local node = parse_primary(depth + 1)
    if not node then
      return nil
    end
    while true do
      local nxt = peek()
      if nxt and (nxt.kind == "var" or nxt.kind == "func" or nxt.kind == "lparen") then
        local rhs = parse_primary(depth + 1)
        if not rhs then
          return nil
        end
        node = { kind = "bin", op = "*", left = node, right = rhs }
      else
        break
      end
    end
    return node
  end

  local function parse_unary(depth)
    if depth > MAX_DEPTH then
      return nil
    end
    local tok = peek()
    if tok and tok.kind == "op" and (tok.value == "+" or tok.value == "-") then
      consume()
      local operand = parse_unary(depth + 1)
      if not operand then
        return nil
      end
      return { kind = "unary", op = tok.value, operand = operand }
    end
    return parse_implicit_mul(depth + 1)
  end

  local function parse_term(depth)
    local node = parse_unary(depth + 1)
    if not node then
      return nil
    end
    while true do
      local tok = peek()
      if tok and tok.kind == "op" and (tok.value == "*" or tok.value == "/") then
        consume()
        local rhs = parse_unary(depth + 1)
        if not rhs then
          return nil
        end
        node = { kind = "bin", op = tok.value, left = node, right = rhs }
      else
        break
      end
    end
    return node
  end

  parse_expr = function(depth)
    if depth > MAX_DEPTH then
      return nil
    end
    local node = parse_term(depth + 1)
    if not node then
      return nil
    end
    while true do
      local tok = peek()
      if tok and tok.kind == "op" and (tok.value == "+" or tok.value == "-") then
        consume()
        local rhs = parse_term(depth + 1)
        if not rhs then
          return nil
        end
        node = { kind = "bin", op = tok.value, left = node, right = rhs }
      else
        break
      end
    end
    return node
  end

  local ast = parse_expr(0)
  if not ast or idx <= #tokens then
    ast_cache[key] = false
    return nil
  end

  local entry = {
    ast = ast,
    uses_c = uses_c,
    uses_r = uses_r,
    uses_s = uses_s,
    uses_i = uses_i,
    is_constant = not (uses_c or uses_r or uses_s or uses_i),
  }
  ast_cache[key] = entry

  return {
    ast = ast,
    expr = display,
    key = key,
    uses_c = uses_c,
    uses_r = uses_r,
    uses_s = uses_s,
    uses_i = uses_i,
    is_constant = entry.is_constant,
  }
end

---@param node table
---@param ctx table
---@param in_float? boolean
---@return number?
local function eval_node(node, ctx, in_float)
  local kind = node.kind
  if kind == "num" then
    return node.value
  elseif kind == "var" then
    local v = ctx and ctx[node.name]
    if type(v) ~= "number" then
      return nil
    end
    return v
  elseif kind == "unary" then
    local v = eval_node(node.operand, ctx, in_float)
    if not v then
      return nil
    end
    return (node.op == "-") and (-v) or v
  elseif kind == "bin" then
    local lhs = eval_node(node.left, ctx, in_float)
    if not lhs then
      return nil
    end
    local rhs = eval_node(node.right, ctx, in_float)
    if not rhs then
      return nil
    end
    if node.op == "+" then
      return lhs + rhs
    elseif node.op == "-" then
      return lhs - rhs
    elseif node.op == "*" then
      local prod = lhs * rhs
      if in_float then
        return prod
      end
      return value_spec.round_away_from_zero(prod)
    elseif node.op == "/" then
      if rhs == 0 then
        return nil
      end
      local quot = lhs / rhs
      if in_float then
        return quot
      end
      return value_spec.round_away_from_zero(quot)
    end
    return nil
  elseif kind == "call" then
    local args = node.args
    if node.name == "round" then
      local v = eval_node(args[1], ctx, true)
      if not v then
        return nil
      end
      return value_spec.round_int(v)
    end
    local acc = eval_node(args[1], ctx, in_float)
    if not acc then
      return nil
    end
    if node.name == "min" then
      for j = 2, #args do
        local v = eval_node(args[j], ctx, in_float)
        if not v then
          return nil
        end
        if v < acc then
          acc = v
        end
      end
      return acc
    elseif node.name == "max" then
      for j = 2, #args do
        local v = eval_node(args[j], ctx, in_float)
        if not v then
          return nil
        end
        if v > acc then
          acc = v
        end
      end
      return acc
    end
  end
  return nil
end

--- Evaluate a parsed expression against variable context `{ s, r, c, i }`.
---@param parsed table?
---@param ctx table
---@return number?
function M.eval(parsed, ctx)
  if not (parsed and parsed.ast) then
    return nil
  end
  local val = eval_node(parsed.ast, ctx, false)
  if val == nil or val ~= val or val == math.huge or val == -math.huge then
    return nil
  end
  return val
end

--- Evaluate a parsed expression and convert to an integer item request count in `[1, INT32_MAX]`.
---@param parsed table?
---@param ctx table
---@return integer?
function M.eval_count(parsed, ctx)
  local val = M.eval(parsed, ctx)
  if val == nil then
    return nil
  end
  local n = value_spec.round_away_from_zero(val)
  if n < 1 then
    return 1
  elseif n > value_spec.INT32_MAX then
    return value_spec.INT32_MAX
  end
  return n
end

--- Evaluate a parsed expression and convert to a signed 32-bit integer (allowing negative and 0).
---@param parsed table?
---@param ctx table
---@return integer?
function M.eval_signed_int(parsed, ctx)
  local val = M.eval(parsed, ctx)
  if val == nil then
    return nil
  end
  return value_spec.clamp_int32_away(val)
end

--- Return true when the parsed expression is just a literal number (optionally signed).
---@param parsed table?
---@return boolean
function M.is_literal_number(parsed)
  if not (parsed and parsed.ast) then
    return false
  end
  local ast = parsed.ast
  if ast.kind == "num" then
    return true
  end
  if ast.kind == "unary" and ast.operand and ast.operand.kind == "num" then
    return true
  end
  return false
end

local function node_prec(node)
  local kind = node.kind
  if kind == "bin" then
    if node.op == "+" or node.op == "-" then
      return 1
    end
    return 2
  elseif kind == "unary" then
    return 3
  end
  return 4
end

---@param node table
---@param ctx table
---@return string?
local function format_node_sub(node, ctx)
  local kind = node.kind
  if kind == "num" then
    return value_spec.format_si_number(node.value, true)
  elseif kind == "var" then
    local v = ctx and ctx[node.name]
    if type(v) ~= "number" then
      return nil
    end
    return value_spec.format_si_number(v, true)
  elseif kind == "unary" then
    local child = format_node_sub(node.operand, ctx)
    if not child then
      return nil
    end
    if node.op == "+" then
      return child
    end
    local op_kind = node.operand.kind
    local op_prec = node_prec(node.operand)
    if op_kind == "unary" or (op_kind == "bin" and op_prec < 2) then
      return "-(" .. child .. ")"
    end
    return "-" .. child
  elseif kind == "bin" then
    local lhs = format_node_sub(node.left, ctx)
    if not lhs then
      return nil
    end
    local rhs = format_node_sub(node.right, ctx)
    if not rhs then
      return nil
    end
    local prec = node_prec(node)
    local lprec = node_prec(node.left)
    local rprec = node_prec(node.right)
    if lprec < prec then
      lhs = "(" .. lhs .. ")"
    end
    if rprec < prec or (node.op == "-" and rprec == 1) or (node.op == "/" and rprec == 2) then
      rhs = "(" .. rhs .. ")"
    end
    return lhs .. " " .. node.op .. " " .. rhs
  elseif kind == "call" then
    local arg_strs = {}
    for j = 1, #node.args do
      local s = format_node_sub(node.args[j], ctx)
      if not s then
        return nil
      end
      arg_strs[#arg_strs + 1] = s
    end
    return node.name .. "(" .. table.concat(arg_strs, ", ") .. ")"
  end
  return nil
end

--- Format a parsed expression with variable values substituted from `ctx` (`{ s, r, c, i }`).
---@param parsed table?
---@param ctx table
---@return string?
function M.format_substituted(parsed, ctx)
  if not (parsed and parsed.ast) then
    return nil
  end
  return format_node_sub(parsed.ast, ctx)
end

return M
