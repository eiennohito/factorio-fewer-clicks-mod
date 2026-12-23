-- Pure unit checks for parsers, expressions, presets, chunking, mask helpers, and scorer descoring.

local entity_util = require("scripts.common.entity_util")
local value_spec = require("scripts.common.value_spec")
local scorer = require("scripts.search.scorer")
local condition_parser = require("scripts.gui.condition_parser")
local condition_presets = require("scripts.gui.condition_presets")
local request_expr = require("scripts.gui.request_expr")
local request_presets = require("scripts.gui.request_presets")
local mask_editor = require("scripts.gui.mask_editor")

local cases = {}

table.insert(cases, {
  name = "value_spec_parse_and_format",
  description = "SI/stack value parsing and formatting",
  run = function()
    local v1 = value_spec.parse_value_spec("-50k", false)
    assert(v1 and v1.value == -50000 and not v1.stacks, "parse -50k failed")
    assert(value_spec.format_value_spec(v1, true) == "-50k", "format -50k failed")

    local v2 = value_spec.parse_value_spec("-10x", true)
    assert(v2 and v2.value == -10 and v2.stacks, "parse -10x failed")
    assert(value_spec.format_value_spec(v2, true) == "-10x", "format -10x failed")
    assert(value_spec.parse_value_spec("-10x", false) == nil, "stacks should be rejected when disallowed")

    local v3 = value_spec.parse_value_spec("1.5M", false)
    assert(v3 and v3.value == 1500000 and not v3.stacks, "parse 1.5M failed")
    assert(value_spec.format_si_number(1500000, true) == "1.5M", "format 1.5M failed")

    local v0 = value_spec.parse_value_spec("0", false)
    assert(v0 and v0.value == 0 and value_spec.format_si_number(0, false) == "0", "parse/format 0 failed")
    assert(value_spec.parse_value_spec("", true) == nil, "empty value should fail")
    assert(value_spec.parse_value_spec("abc", true) == nil, "garbage value should fail")
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "condition_parser_and_presets",
  description = "Condition preset parser and 3-mode preset seeding, dedup, locking, pinning, and LRU",
  run = function()
    local p1 = condition_parser.parse_condition_preset("<1x", true)
    assert(p1 and p1.signal == nil and p1.comparator == "<" and p1.value == 1 and p1.stacks, "parse <1x failed")

    local p2 = condition_parser.parse_condition_preset(">=2", true)
    assert(p2 and p2.signal == nil and p2.comparator == "≥" and p2.value == 2 and not p2.stacks, "parse >=2 failed")

    local p3 = condition_parser.parse_condition_preset("any<2x", true)
    assert(p3 and p3.signal and p3.signal.name == "signal-anything" and p3.comparator == "<" and p3.value == 2 and p3.stacks, "parse any<2x failed")

    local p4 = condition_parser.parse_condition_preset("all>0", true)
    assert(p4 and p4.signal and p4.signal.name == "signal-everything" and p4.comparator == ">" and p4.value == 0 and not p4.stacks, "parse all>0 failed")

    local p5 = condition_parser.parse_condition_preset("[signal-check]>=1", true)
    assert(p5 and p5.signal and p5.signal.name == "signal-check" and p5.comparator == "≥" and p5.value == 1 and not p5.stacks, "parse [signal-check]>=1 failed")

    local p_s = condition_parser.parse_condition_preset("<2s", true)
    assert(p_s and p_s.signal == nil and p_s.comparator == "<" and p_s.expr == "2s" and p_s.expr_key == "2s", "parse <2s failed")

    local p_mm = condition_parser.parse_condition_preset("<min(2r, s/2)", true)
    assert(p_mm and p_mm.comparator == "<" and p_mm.expr == "min(2r, s/2)" and p_mm.expr_key == "min(2r,s/2)", "parse <min(2r, s/2) failed")

    local p_r = condition_parser.parse_condition_preset(">=2r + 1", true)
    assert(p_r and p_r.comparator == "≥" and p_r.expr == "2r + 1", "parse >=2r + 1 failed")

    local p_lit = condition_parser.parse_condition_preset("<25k + 5k", false)
    assert(p_lit and p_lit.comparator == "<" and p_lit.expr == "25k + 5k", "parse <25k + 5k failed")

    assert(condition_parser.parse_condition_preset("<10i", true) == nil, "condition preset must reject variable i")
    assert(condition_parser.parse_condition_preset("<10/c", true) == nil, "condition preset must reject variable c")
    assert(condition_parser.parse_condition_preset("<2s", false) == nil, "fluid condition preset must reject variable s")
    assert(condition_parser.parse_condition_preset("<2r", false) == nil, "fluid condition preset must reject variable r")

    assert(condition_parser.parse_condition_preset("", true) == nil, "empty preset should fail")
    assert(condition_parser.parse_condition_preset("invalid", true) == nil, "invalid preset should fail")
    assert(condition_parser.parse_condition_preset("[no-such-signal]>=1", true) == nil, "unknown signal preset should fail")

    local test_pidx = 65535
    local test_bucket = "fc_unit_test:circuit"
    storage.condition_presets = storage.condition_presets or {}
    local prev_player_presets = storage.condition_presets[test_pidx]
    storage.condition_presets[test_pidx] = nil

    local ok_p, err_p = pcall(function()
      local seeded = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
      assert(#seeded == 2 and seeded[1].active and seeded[1].pin_a and seeded[2].pin_b, "seeded 3-mode invariants failed")

      condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = "=", value = 5, stacks = false }, true)
      local list = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
      assert(list[1].comparator == "=" and list[1].value == 5 and list[1].active == true, "record preset did not prepend and activate")

      -- Select active preset without reordering.
      local picked_act = condition_presets.select_active_preset(test_pidx, test_bucket, 2)
      assert(picked_act ~= nil and condition_presets.get_active_preset(test_pidx, test_bucket).comparator == seeded[1].comparator,
        "select_active_preset failed")
      condition_presets.select_active_preset(test_pidx, test_bucket, 1)

      -- Formula expression dedup (`< 2S` vs `<2s`).
      condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = "<", expr = "2s" }, true)
      local count_before = #condition_presets.get_player_cond_presets(test_pidx, test_bucket)
      condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = "<", expr = " 2S " }, true)
      assert(#condition_presets.get_player_cond_presets(test_pidx, test_bucket) == count_before, "formula preset was not deduped")
      -- Remove the unlocked unpinned active `<2s` preset and verify `active` reassigns.
      assert(condition_presets.remove_cond_preset(test_pidx, test_bucket, 1) == true, "unlocked unpinned active formula should be removable")
      assert(condition_presets.get_active_preset(test_pidx, test_bucket) ~= nil, "active preset not reassigned after removal")

      -- Lock index 1 (`= 5`) and ensure remove_cond_preset refuses locked preset.
      condition_presets.toggle_preset_lock(test_pidx, test_bucket, 1)
      list = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
      assert(list[1].locked == true, "toggle_preset_lock failed")
      assert(condition_presets.remove_cond_preset(test_pidx, test_bucket, 1) == false, "locked preset must not be removable")

      -- Pinned presets must not be removable.
      local pin_a_idx = nil
      for i, item in ipairs(list) do
        if item.pin_a then
          pin_a_idx = i
          break
        end
      end
      assert(pin_a_idx and condition_presets.remove_cond_preset(test_pidx, test_bucket, pin_a_idx) == false, "pinned preset must not be removable")

      -- Push enough unlocked presets to trigger LRU eviction (> DEFAULT_MAX_PRESETS = 6).
      for v = 10, 20 do
        condition_presets.record_cond_preset(test_pidx, test_bucket, { signal = nil, comparator = ">", value = v, stacks = false }, true)
      end
      local after = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
      assert(#after == value_spec.DEFAULT_MAX_PRESETS, "LRU eviction did not cap at DEFAULT_MAX_PRESETS")
      local has_locked, has_active, has_a, has_b = false, false, false, false
      for _, item in ipairs(after) do
        if item.comparator == "=" and item.value == 5 and item.locked then has_locked = true end
        if item.active then has_active = true end
        if item.pin_a then has_a = true end
        if item.pin_b then has_b = true end
      end
      assert(has_locked and has_active and has_a and has_b, "LRU eviction dropped locked, active, or pinned preset")

      -- Unlock and remove an unlocked, unpinned preset.
      local unlock_idx = nil
      for i, item in ipairs(after) do
        if item.comparator == "=" and item.value == 5 then
          unlock_idx = i
          break
        end
      end
      assert(unlock_idx ~= nil, "locked preset missing")
      condition_presets.toggle_preset_lock(test_pidx, test_bucket, unlock_idx)
      assert(condition_presets.remove_cond_preset(test_pidx, test_bucket, unlock_idx) == true, "unlocked unpinned preset should be removable")

      -- Bind slot A to index 1.
      condition_presets.bind_preset_slot(test_pidx, test_bucket, 1, "a")
      after = condition_presets.get_player_cond_presets(test_pidx, test_bucket)
      assert(condition_presets.cond_presets_equal(condition_presets.get_bound_preset(test_pidx, test_bucket, "a"), after[1]), "bind_preset_slot A failed")
    end)

    storage.condition_presets[test_pidx] = prev_player_presets
    if not ok_p then
      error(err_p)
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "request_expr_and_presets",
  description = "Request expression lexer/parser/eval/formatting and preset buckets/migrations/LRU",
  run = function()
    local ectx = { s = 100, r = 4, c = 0.5, i = 3 }
    local function assert_expr(expr_str, expected)
      local p = request_expr.parse(expr_str)
      assert(p ~= nil, "request_expr.parse failed for: " .. expr_str)
      local val = request_expr.eval(p, ectx)
      assert(val ~= nil and math.abs(val - expected) < 1e-6,
        string.format("request_expr.eval(%q) expected %s, got %s", expr_str, tostring(expected), tostring(val)))
    end

    assert_expr("42", 42)
    assert_expr("1.5k", 1500)
    assert_expr("2.5K", 2500)
    assert_expr("2m", 2000000)
    assert_expr("1M", 1000000)
    assert_expr("1g", 1000000000)
    assert_expr("0.5G", 500000000)
    assert_expr("s", 100)
    assert_expr("S", 100)
    assert_expr("r", 4)
    assert_expr("R", 4)
    assert_expr("c", 0.5)
    assert_expr("i", 3)
    assert_expr("-5 + 10", 5)
    assert_expr("+(2 * 3)", 6)
    assert_expr("2 + 3 * 4", 14)
    assert_expr("(2 + 3) * 4", 20)
    assert_expr("2r", 8)
    assert_expr("0.5s", 50)
    assert_expr("30i/c", 180)
    assert_expr("2(r + 1)", 10)
    assert_expr("2min(r, s)", 8)
    assert_expr("2max(r, s)", 200)
    assert_expr("min(2m, s)", 100)
    assert_expr("s/2r", 13)
    assert_expr("min(5)", 5)
    assert_expr("max(1, 2, 3, 4)", 4)
    assert_expr("min(2r + 1, s/2 + 1)", 9)
    assert_expr("max(i, 2r, s/4, 10)", 25)

    assert(request_expr.eval_count(request_expr.parse("2.1"), ectx) == 3, "eval_count ceil failed")
    assert(request_expr.eval_count(request_expr.parse("0.1"), ectx) == 1, "eval_count 0.1 failed")
    assert(request_expr.eval_count(request_expr.parse("2.0"), ectx) == 2, "eval_count 2.0 failed")
    assert(request_expr.eval_count(request_expr.parse("0"), ectx) == 1, "eval_count min clamp failed")
    assert(request_expr.eval_count(request_expr.parse("-50"), ectx) == 1, "eval_count negative clamp failed")
    assert(request_expr.eval_count(request_expr.parse("10g"), ectx) == value_spec.INT32_MAX, "eval_count INT32_MAX clamp failed")
    assert(request_expr.eval(request_expr.parse("10 / 0"), ectx) == nil, "division by zero must return nil")

    assert(request_expr.eval_signed_int(request_expr.parse("0.1"), ectx) == 1, "eval_signed_int 0.1 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("2.1"), ectx) == 3, "eval_signed_int 2.1 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("2.0"), ectx) == 2, "eval_signed_int 2.0 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("0"), ectx) == 0, "eval_signed_int 0 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-0.1"), ectx) == -1, "eval_signed_int -0.1 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-2.1"), ectx) == -3, "eval_signed_int -2.1 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-2.0"), ectx) == -2, "eval_signed_int -2.0 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-s/4"), { s = 1, r = 1, c = 1, i = 1 }) == -1, "eval_signed_int -s/4 (s=1) failed")
    assert(request_expr.eval_signed_int(request_expr.parse("10 / 3"), ectx) == 4, "eval_signed_int 10 / 3 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-10 / 3"), ectx) == -4, "eval_signed_int -10 / 3 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("0.5 * 5"), ectx) == 3, "eval_signed_int 0.5 * 5 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-0.5 * 5"), ectx) == -3, "eval_signed_int -0.5 * 5 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("round(10 / 3)"), ectx) == 3, "eval_signed_int round(10 / 3) failed")
    assert(request_expr.eval_signed_int(request_expr.parse("round(-10 / 3)"), ectx) == -3, "eval_signed_int round(-10 / 3) failed")
    assert(request_expr.eval_signed_int(request_expr.parse("round(0.5 * 5)"), ectx) == 3, "eval_signed_int round(0.5 * 5) failed")
    assert(request_expr.eval_signed_int(request_expr.parse("2round(10 / 3)"), ectx) == 6, "eval_signed_int 2round(10 / 3) failed")
    assert(request_expr.eval_signed_int(request_expr.parse("(i / c) * 30"), { s = 1, r = 1, c = 10, i = 1 }) == 30, "eval_signed_int immediate div rounding failed")
    assert(request_expr.eval_signed_int(request_expr.parse("round((i / c) * 30)"), { s = 1, r = 1, c = 10, i = 1 }) == 3, "eval_signed_int round() float precision failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-40"), ectx) == -40, "eval_signed_int -40 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-50k"), ectx) == -50000, "eval_signed_int -50k failed")
    assert(request_expr.eval_signed_int(request_expr.parse("0"), ectx) == 0, "eval_signed_int 0 failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-0.5s"), ectx) == -50, "eval_signed_int -0.5s failed")
    assert(request_expr.eval_signed_int(request_expr.parse("-10g"), ectx) == value_spec.INT32_MIN, "eval_signed_int INT32_MIN clamp failed")
    assert(request_expr.eval_signed_int(request_expr.parse("10 / 0"), ectx) == nil, "eval_signed_int div0 must return nil")

    local bad_exprs = { "", "   ", "abc", "min()", "min(1, )", "1 2", "(1+2", "1.2.3", "2x", "min", "max 1", "round()", "round(1, 2)", "round" }
    for _, bad in ipairs(bad_exprs) do
      assert(request_expr.parse(bad) == nil, "expected parse failure for: " .. bad)
    end
    assert(request_expr.normalize_key("Min( 2R + 1 , S/2 + 1 )") == request_expr.normalize_key("min(2r+1,s/2+1)"),
      "canonical expression key mismatch")

    -- request_expr.format_substituted
    local sub_ctx = { s = 50, r = 6, c = 1, i = 1 }
    local function assert_sub(expr_str, expected)
      local p = request_expr.parse(expr_str)
      local got = request_expr.format_substituted(p, sub_ctx)
      assert(got == expected, string.format("format_substituted(%q) expected %q, got %s", expr_str, expected, tostring(got)))
    end
    assert_sub("min(2r + 1, s/2 + 1)", "min(2 * 6 + 1, 50 / 2 + 1)")
    assert_sub("2(r + 1)", "2 * (6 + 1)")
    assert_sub("s / 2r", "50 / (2 * 6)")
    assert_sub("10 - (r + 1)", "10 - (6 + 1)")
    assert_sub("-10s", "-10 * 50")
    assert_sub("-(s + 1)", "-(50 + 1)")
    assert_sub("1.5k + 2r", "1.5k + 2 * 6")

    -- request_presets.format_item_action_text & format_combinator_action_text
    if prototypes.item["iron-plate"] then
      local plate_stack = prototypes.item["iron-plate"].stack_size or 50
      local expected_rhs = string.format("min(2 * 6 + 1, %d / 2 + 1)", plate_stack)
      local txt = request_presets.format_item_action_text({ expr = "min(2r + 1, s/2 + 1)" }, nil, "player", "iron-plate", 6)
      assert(txt:find("13", 1, true) and txt:find("<- " .. expected_rhs, 1, true),
        "format_item_action_text expected 13 <- " .. expected_rhs .. ", got: " .. tostring(txt))
      local lit = request_presets.format_item_action_text({ expr = "40" }, nil, "player", "iron-plate", 6)
      assert(lit:find("40", 1, true) and not lit:find("<-", 1, true),
        "format_item_action_text literal should omit '<-', got: " .. tostring(lit))
      local comb_lit = request_presets.format_combinator_action_text({ expr = "-40" }, nil, "player", "item", "iron-plate", 6, false)
      assert(comb_lit:find("-40", 1, true) and not comb_lit:find("<-", 1, true),
        "format_combinator_action_text literal should omit '<-', got: " .. tostring(comb_lit))
      local comb_compact = request_presets.format_combinator_action_text({ expr = "-2r" }, nil, "player", "item", "iron-plate", 6, true)
      assert(comb_compact == "-12",
        "format_combinator_action_text compact expected '-12', got: " .. tostring(comb_compact))
    end

    local test_req_pidx = 65534
    storage.request_presets = storage.request_presets or {}
    local prev_req_presets = storage.request_presets[test_req_pidx]
    storage.request_presets[test_req_pidx] = nil

    local ok_r, err_r = pcall(function()
      local seeded = request_presets.get_player_presets(test_req_pidx)
      assert(#seeded == 3 and seeded[1].active and seeded[1].pin_a and seeded[2].pin_b, "request_presets seeded invariants failed")

      local rec = request_presets.record_preset(test_req_pidx, "2r + 10", true)
      assert(rec ~= nil, "request_presets record_preset failed")
      local list = request_presets.get_player_presets(test_req_pidx)
      assert(list[1].expr == "2r + 10" and list[1].active == true, "record_preset did not prepend and activate")

      -- Duplicate with whitespace/case should dedupe cleanly.
      request_presets.record_preset(test_req_pidx, "  2R+10 ", true)
      list = request_presets.get_player_presets(test_req_pidx)
      assert(#list == 4, "duplicate expression was not deduped")

      -- Lock index 1 and verify removal refusal.
      request_presets.toggle_preset_lock(test_req_pidx, 1)
      list = request_presets.get_player_presets(test_req_pidx)
      assert(list[1].locked == true and request_presets.remove_preset(test_req_pidx, 1) == false, "locked request preset must not be removable")

      -- Pinned presets must not be removable.
      for i, item in ipairs(list) do
        if item.pin_a or item.pin_b then
          assert(request_presets.remove_preset(test_req_pidx, i) == false, "pinned request preset must not be removable")
        end
      end

      -- Trigger LRU eviction and confirm active/pin_a/pin_b/locked survive.
      for v = 10, 20 do
        request_presets.record_preset(test_req_pidx, tostring(v), false)
      end
      local after = request_presets.get_player_presets(test_req_pidx)
      assert(#after == value_spec.DEFAULT_MAX_PRESETS, "request_presets LRU eviction failed")
      local has_locked, has_active, has_a, has_b = false, false, false, false
      for _, item in ipairs(after) do
        if item.key == "2r+10" and item.locked then has_locked = true end
        if item.active then has_active = true end
        if item.pin_a then has_a = true end
        if item.pin_b then has_b = true end
      end
      assert(has_locked and has_active and has_a and has_b, "request_presets LRU dropped protected preset")

      -- Unlock active unpinned preset and remove it -> active should reassign cleanly.
      local lock_idx = nil
      for i, item in ipairs(after) do
        if item.key == "2r+10" then
          lock_idx = i
          break
        end
      end
      assert(lock_idx ~= nil, "locked request preset missing")
      request_presets.toggle_preset_lock(test_req_pidx, lock_idx)
      assert(request_presets.remove_preset(test_req_pidx, lock_idx) == true, "unlocked unpinned active preset should be removable")
      after = request_presets.get_player_presets(test_req_pidx)
      assert(request_presets.get_active_preset(test_req_pidx) ~= nil, "active preset not reassigned after removal")

      -- Bind slot A and select active.
      request_presets.bind_preset_slot(test_req_pidx, 1, "a")
      request_presets.bind_preset_slot(test_req_pidx, 2, "b")
      request_presets.select_active_preset(test_req_pidx, 1)
      after = request_presets.get_player_presets(test_req_pidx)
      assert(request_presets.get_bound_preset(test_req_pidx, "a").key == after[1].key, "request_presets bind A failed")
      assert(request_presets.get_bound_preset(test_req_pidx, "b").key == after[2].key, "request_presets bind B failed")
      assert(request_presets.get_active_preset(test_req_pidx).key == after[1].key, "request_presets select_active failed")

      -- Combinator buckets: defaults and fluid restriction on s/r.
      local c_item = request_presets.get_player_presets(test_req_pidx, request_presets.BUCKET_COMBINATOR_ITEM)
      assert(#c_item == 2 and c_item[1].expr == "0" and c_item[1].active and c_item[2].expr == "-40" and c_item[2].pin_a and c_item[2].pin_b,
        "combinator:item seeded invariants failed")
      local c_fluid = request_presets.get_player_presets(test_req_pidx, request_presets.BUCKET_COMBINATOR_FLUID)
      assert(#c_fluid == 2 and c_fluid[1].expr == "0" and c_fluid[1].active and c_fluid[2].expr == "-50k" and c_fluid[2].pin_a and c_fluid[2].pin_b,
        "combinator:fluid seeded invariants failed")
      assert(request_presets.record_preset(test_req_pidx, "-10s", true, request_presets.BUCKET_COMBINATOR_FLUID) == nil,
        "combinator:fluid must reject variable s")
      assert(request_presets.record_preset(test_req_pidx, "-2r", true, request_presets.BUCKET_COMBINATOR_FLUID) == nil,
        "combinator:fluid must reject variable r")
      assert(request_presets.record_preset(test_req_pidx, "-10s", true, request_presets.BUCKET_COMBINATOR_ITEM) ~= nil,
        "combinator:item must accept variable s")

      -- Legacy array migration & legacy combinator_values migration.
      local mig_pidx = 65533
      local prev_mig_req = storage.request_presets[mig_pidx]
      storage.combinator_values = storage.combinator_values or {}
      local prev_mig_cv = storage.combinator_values[mig_pidx]
      local ok_m, err_m = pcall(function()
        storage.request_presets[mig_pidx] = {
          { expr = "3s", pin_a = true, pin_b = true, active = true, locked = false },
        }
        local migrated_chest = request_presets.get_player_presets(mig_pidx, request_presets.DEFAULT_BUCKET)
        assert(#migrated_chest == 1 and migrated_chest[1].expr == "3s", "legacy flat array migration failed")

        storage.combinator_values[mig_pidx] = {
          item = { current = { value = -10, stacks = true }, history = { { value = -10, stacks = true }, { value = -200, stacks = false } } },
          fluid = { current = { value = -25000, stacks = false }, history = { { value = -25000, stacks = false } } },
        }
        local mig_ci = request_presets.get_player_presets(mig_pidx, request_presets.BUCKET_COMBINATOR_ITEM)
        assert(mig_ci[1].expr == "0" and mig_ci[1].active and mig_ci[2].expr == "-10s" and mig_ci[2].pin_a and mig_ci[2].pin_b and mig_ci[3].expr == "-200",
          "legacy combinator_values.item migration failed")
        local mig_cf = request_presets.get_player_presets(mig_pidx, request_presets.BUCKET_COMBINATOR_FLUID)
        assert(mig_cf[1].expr == "0" and mig_cf[1].active and mig_cf[2].expr == "-25k" and mig_cf[2].pin_a and mig_cf[2].pin_b,
          "legacy combinator_values.fluid migration failed")
        assert(storage.combinator_values[mig_pidx] == nil, "legacy combinator_values entry should be cleared after migration")
      end)
      storage.request_presets[mig_pidx] = prev_mig_req
      storage.combinator_values[mig_pidx] = prev_mig_cv
      if not ok_m then
        error(err_m)
      end
    end)

    storage.request_presets[test_req_pidx] = prev_req_presets
    if not ok_r then
      error(err_r)
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "entity_util_and_scorer_complementary",
  description = "join_lines_chunked limits and scorer pairwise complementary descoring",
  run = function()
    assert(entity_util.join_lines_chunked({}) == "", "join_lines_chunked empty failed")
    assert(entity_util.join_lines_chunked({ "only" }) == "only", "join_lines_chunked single failed")
    local l7 = { "1", "2", "3", "4", "5", "6", "7" }
    local j7 = entity_util.join_lines_chunked(l7)
    assert(type(j7) == "table" and j7[1] == "", "join_lines_chunked 7 expected tuple")
    local l15 = {}
    for i = 1, 15 do
      l15[i] = "line" .. tostring(i)
    end
    local j15 = entity_util.join_lines_chunked(l15)
    assert(type(j15) == "table" and j15[1] == "" and #j15 <= 20, "join_lines_chunked 15 exceeded tuple limit")

    if prototypes.item["iron-plate"] and prototypes.item["copper-plate"] and prototypes.item["steel-plate"] then
      local function mock_comp(stype, sname)
        if stype == "item" and sname == "iron-plate" then
          return { { type = "item", name = "copper-plate" } }
        elseif stype == "item" and sname == "copper-plate" then
          return { { type = "item", name = "iron-plate" } }
        end
        return nil
      end

      local add3, fin3 = scorer.make_collector("item", 3, false, mock_comp)
      add3("item", "iron-plate", 700, "direct_recipe")
      add3("item", "copper-plate", 500, "direct_recipe")
      add3("item", "steel-plate", 10, "recent")
      local res3 = fin3()
      assert(#res3 == 3, "scorer complementary max_count=3 expected 3 results")
      assert(res3[1].name == "iron-plate" and res3[2].name == "steel-plate" and res3[3].name == "copper-plate",
        string.format("expected [iron, steel, copper], got [%s, %s, %s]", res3[1].name, res3[2].name, res3[3].name))
      assert(res3[3].score < 1.0, "expected descored complementary score < 1.0, got " .. tostring(res3[3].score))

      local add2, fin2 = scorer.make_collector("item", 2, false, mock_comp)
      add2("item", "iron-plate", 700, "direct_recipe")
      add2("item", "copper-plate", 500, "direct_recipe")
      add2("item", "steel-plate", 10, "recent")
      local res2 = fin2()
      assert(#res2 == 2 and res2[1].name == "iron-plate" and res2[2].name == "steel-plate",
        "expected complementary secondary to be evicted before recent when max_count=2")

      local add_self, fin_self = scorer.make_collector("item", 3, false, mock_comp)
      add_self("item", "iron-plate", 1000, "self_config")
      add_self("item", "copper-plate", 1000, "self_config")
      add_self("item", "steel-plate", 10, "recent")
      local res_self = fin_self()
      assert(#res_self == 3 and res_self[3].name == "steel-plate",
        "expected both self_config complementary items to stay ahead of recent")
    end
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "mask_editor_helpers_and_saved_masks",
  description = "Pure 32-bit bitmask helpers and force-scoped per-signal saved masks & comments",
  run = function()
    assert(mask_editor.to_u32(0) == 0, "to_u32(0)")
    assert(mask_editor.to_u32(1) == 1, "to_u32(1)")
    assert(mask_editor.to_u32(13) == 13, "to_u32(13)")
    assert(mask_editor.to_u32(-1) == 4294967295, "to_u32(-1)")
    assert(mask_editor.to_u32(-2147483648) == 2147483648, "to_u32(-2147483648)")
    assert(mask_editor.to_u32(2147483647) == 2147483647, "to_u32(2147483647)")

    assert(mask_editor.to_i32(0) == 0, "to_i32(0)")
    assert(mask_editor.to_i32(1) == 1, "to_i32(1)")
    assert(mask_editor.to_i32(13) == 13, "to_i32(13)")
    assert(mask_editor.to_i32(4294967295) == -1, "to_i32(0xFFFFFFFF)")
    assert(mask_editor.to_i32(2147483648) == -2147483648, "to_i32(0x80000000)")
    assert(mask_editor.to_i32(2147483647) == 2147483647, "to_i32(0x7FFFFFFF)")

    assert(mask_editor.format_hex(0) == "0x00000000", "format_hex(0)")
    assert(mask_editor.format_hex(1) == "0x00000001", "format_hex(1)")
    assert(mask_editor.format_hex(13) == "0x0000000D", "format_hex(13)")
    assert(mask_editor.format_hex(-1) == "0xFFFFFFFF", "format_hex(-1)")
    assert(mask_editor.format_hex(-2147483648) == "0x80000000", "format_hex(-2147483648)")
    assert(mask_editor.format_hex(2147483647) == "0x7FFFFFFF", "format_hex(2147483647)")

    assert(mask_editor.parse_hex("0") == 0, "parse_hex 0")
    assert(mask_editor.parse_hex("0x0000000d") == 13, "parse_hex 0x...d")
    assert(mask_editor.parse_hex("#FFFFFFFF") == -1, "parse_hex #FFFFFFFF")
    assert(mask_editor.parse_hex("0X80000000") == -2147483648, "parse_hex 0X80000000")
    assert(mask_editor.parse_hex("7fffffff") == 2147483647, "parse_hex 7fffffff")
    assert(mask_editor.parse_hex("") == nil, "parse_hex empty")
    assert(mask_editor.parse_hex("0x100000000") == nil, "parse_hex overflow")
    assert(mask_editor.parse_hex("0xZZ") == nil, "parse_hex invalid chars")

    assert(mask_editor.parse_dec("0") == 0, "parse_dec 0")
    assert(mask_editor.parse_dec("1") == 1, "parse_dec 1")
    assert(mask_editor.parse_dec("13") == 13, "parse_dec 13")
    assert(mask_editor.parse_dec("-1") == -1, "parse_dec -1")
    assert(mask_editor.parse_dec("4294967295") == -1, "parse_dec max u32")
    assert(mask_editor.parse_dec("-2147483648") == -2147483648, "parse_dec min i32")
    assert(mask_editor.parse_dec("2147483647") == 2147483647, "parse_dec max i32")
    assert(mask_editor.parse_dec("-2147483649") == nil, "parse_dec underflow")
    assert(mask_editor.parse_dec("4294967296") == nil, "parse_dec overflow")
    assert(mask_editor.parse_dec("12.5") == nil, "parse_dec float")
    assert(mask_editor.parse_dec("abc") == nil, "parse_dec alpha")

    assert(mask_editor.format_bits_summary(0) == "none", "format_bits_summary(0)")
    assert(mask_editor.format_bits_summary(1) == "1", "format_bits_summary(1)")
    assert(mask_editor.format_bits_summary(13) == "1, 3-4", "format_bits_summary(13)")
    assert(mask_editor.format_bits_summary(-1) == "all", "format_bits_summary(-1)")
    assert(mask_editor.format_bits_summary(-2147483648) == "32", "format_bits_summary(-2147483648)")
    assert(mask_editor.format_bits_summary(2147483647) == "1-31", "format_bits_summary(2147483647)")

    local test_fidx = 65532
    storage.mask_presets = storage.mask_presets or {}
    local prev_force_presets = storage.mask_presets[test_fidx]
    storage.mask_presets[test_fidx] = nil
    local ok_mm, err_mm = pcall(function()
      assert(mask_editor.save_mask(test_fidx, "signal-A", 1, "") == nil, "save_mask must reject empty comment")
      assert(mask_editor.save_mask(test_fidx, "signal-A", 1, "   ") == nil, "save_mask must reject whitespace comment")
      assert(mask_editor.save_mask(test_fidx, "signal-A", 1, "  Main rail  ") ~= nil, "save_mask 1 failed")
      assert(mask_editor.save_mask(test_fidx, "signal-A", 4, "Fluids") ~= nil, "save_mask 4 failed")
      assert(#mask_editor.get_saved_masks(test_fidx, "signal-A") == 2, "expected 2 saved masks for signal-A")
      assert(#mask_editor.get_saved_masks(test_fidx, "signal-B") == 0, "saved masks must isolate signals")

      local updated = mask_editor.save_mask(test_fidx, "signal-A", 1, "Main")
      assert(updated ~= nil and updated.comment == "Main", "save_mask update in place failed")
      assert(#mask_editor.get_saved_masks(test_fidx, "signal-A") == 2, "save_mask update must not duplicate entry")

      assert(mask_editor.describe_mask(test_fidx, "signal-A", 1) == "Main", "describe_mask exact 1 failed")
      assert(mask_editor.describe_mask(test_fidx, "signal-A", 5) == "1: Main, 3: Fluids", "describe_mask composite 5 failed")
      assert(mask_editor.save_mask(test_fidx, "signal-A", 5, "Main + Fluids") ~= nil, "save_mask 5 failed")
      assert(mask_editor.describe_mask(test_fidx, "signal-A", 5) == "Main + Fluids", "describe_mask exact override 5 failed")

      assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 5) == true, "delete_saved_mask 5 failed")
      assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 5) == false, "delete_saved_mask missing should return false")
      assert(mask_editor.describe_mask(test_fidx, "signal-A", 5) == "1: Main, 3: Fluids", "describe_mask fallback after delete failed")
      assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 1) == true, "delete_saved_mask 1 failed")
      assert(mask_editor.delete_saved_mask(test_fidx, "signal-A", 4) == true, "delete_saved_mask 4 failed")
      assert(#mask_editor.get_saved_masks(test_fidx, "signal-A") == 0, "expected empty list after deleting all masks")
    end)
    storage.mask_presets[test_fidx] = prev_force_presets
    if not ok_mm then
      error(err_mm)
    end
    return true, "ok"
  end,
})

return {
  name = "unit_parsers_and_presets",
  description = "Pure unit checks for parsers, expressions, presets, chunking, mask helpers, and scorer descoring",
  cases = cases,
}
