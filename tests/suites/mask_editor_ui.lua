-- Interactive 32-bit Train Network Mask Editor tests for constant and decider combinators.

local context_search = require("scripts.search.context_search")
local mask_editor = require("scripts.gui.mask_editor")
local controller = require("scripts.gui.controller")

local cases = {}

table.insert(cases, {
  name = "constant_combinator_mask_editor_and_alt_suppression",
  description = "Alt+LMB mask editor, bit toggles, hex/dec inputs, saved masks, and Alt-mode release suppression",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end
    if not (prototypes.virtual_signal and prototypes.virtual_signal["signal-A"]) then
      return true, "skipped (missing signal-A)"
    end

    local fx = ctx.build_synthetic_fixture()
    local nr_comb = ctx.safe_spawn({ name = "constant-combinator", position = { -8, -4 } })
    if not (nr_comb and nr_comb.valid) then
      return true, "skipped (no constant-combinator)"
    end
    local cb_m = nr_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
    local sec_m = cb_m and cb_m.get_section(1)
    if not sec_m then
      return true, "skipped (no section)"
    end

    sec_m.clear_slot(1)
    sec_m.set_slot(1, { value = { type = "virtual", name = "signal-A", quality = "normal", comparator = "=" }, min = 5 })

    local comb_cands = context_search.find_candidates(nr_comb, "both", 12, 16)
    local found_virt_comb = false
    for _, c in ipairs(comb_cands) do
      if c.type == "virtual" and c.name == "signal-A" then
        found_virt_comb = true
        break
      end
    end
    assert(found_virt_comb, "Expected virtual/signal-A in constant combinator candidates")

    if fx.ins_wired and fx.ins_wired.valid then
      local ins_cands = context_search.find_candidates(fx.ins_wired, "item", 12, 16)
      for _, c in ipairs(ins_cands) do
        assert(c.type ~= "virtual", "Virtual signal must not appear on inserter candidates")
      end
    end

    ctx.open_entity_gui(player, nr_comb)
    local _, panel_els = ctx.find_panel_elements(player)
    local virt_btn = nil
    for _, el in ipairs(panel_els) do
      if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
        virt_btn = el
        break
      end
    end
    assert(virt_btn ~= nil, "Expected virtual signal-A pick button on constant combinator panel")
    assert(virt_btn.sprite == "virtual-signal/signal-A",
      "Expected sprite 'virtual-signal/signal-A', got " .. tostring(virt_btn.sprite))
    assert(ctx.has_mask_badge(virt_btn), "Expected fewer-clicks-mask-badge corner badge on virtual signal button")

    -- Alt+Click suppression: releasing Alt after Alt+Click on a Fewer Clicks element must not toggle Alt-mode.
    local prev_show = player.game_view_settings.show_entity_info
    local ok_alt, err_alt = pcall(function()
      player.game_view_settings.show_entity_info = true
      controller.on_gui_click(ctx.make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
      player.game_view_settings.show_entity_info = false
      controller.on_player_toggled_alt_mode({
        name = defines.events.on_player_toggled_alt_mode,
        player_index = player.index,
        alt_mode = false,
        tick = game.tick + 5,
      })
      assert(player.game_view_settings.show_entity_info == true,
        "Expected Alt-mode toggle after Alt+Click to be reverted to true")

      player.game_view_settings.show_entity_info = false
      controller.on_player_toggled_alt_mode({
        name = defines.events.on_player_toggled_alt_mode,
        player_index = player.index,
        alt_mode = false,
        tick = game.tick + 6,
      })
      assert(player.game_view_settings.show_entity_info == false,
        "Expected second intentional Alt-mode toggle to stay false")

      controller.on_gui_click(ctx.make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
      controller.on_gui_click(ctx.make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
      player.game_view_settings.show_entity_info = true
      controller.on_player_toggled_alt_mode({
        name = defines.events.on_player_toggled_alt_mode,
        player_index = player.index,
        alt_mode = true,
        tick = game.tick + 10,
      })
      assert(player.game_view_settings.show_entity_info == false,
        "Expected Alt-mode toggle after repeated Alt+Clicks to be reverted to false")

      player.game_view_settings.show_entity_info = true
      controller.on_gui_click(ctx.make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
      player.game_view_settings.show_entity_info = false
      controller.on_player_toggled_alt_mode({
        name = defines.events.on_player_toggled_alt_mode,
        player_index = player.index,
        alt_mode = false,
        tick = game.tick + controller.ALT_SUPPRESS_WINDOW_TICKS + 10,
      })
      assert(player.game_view_settings.show_entity_info == false,
        "Expected expired Alt-mode suppression window not to revert toggle")

      player.game_view_settings.show_entity_info = true
      controller.on_gui_click(ctx.make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
      local mwin_tmp = player.gui.screen[mask_editor.WINDOW_NAME]
      local b1_tmp = mwin_tmp and mwin_tmp.valid and ctx.find_by_name(mwin_tmp, "bit_1") or nil
      if b1_tmp then
        controller.on_gui_click(ctx.make_click_event(player.index, b1_tmp, defines.mouse_button_type.left, false, false, false))
        controller.on_gui_click(ctx.make_click_event(player.index, b1_tmp, defines.mouse_button_type.left, false, false, false))
      end
      player.game_view_settings.show_entity_info = false
      controller.on_player_toggled_alt_mode({
        name = defines.events.on_player_toggled_alt_mode,
        player_index = player.index,
        alt_mode = false,
        tick = game.tick + 5,
      })
      assert(player.game_view_settings.show_entity_info == false,
        "Expected non-Alt click to clear Alt-mode suppression")
    end)
    player.game_view_settings.show_entity_info = prev_show
    if storage.suppress_alt_mode then
      storage.suppress_alt_mode[player.index] = nil
    end
    if not ok_alt then
      error(err_alt)
    end

    -- Alt+LMB opens mask editor while keeping fewer_clicks_panel open.
    controller.on_gui_click(ctx.make_click_event(player.index, virt_btn, defines.mouse_button_type.left, false, false, true))
    local mwin = player.gui.screen[mask_editor.WINDOW_NAME]
    assert(mwin ~= nil and mwin.valid, "Expected mask editor window after Alt+LMB")
    assert(ctx.find_panel_elements(player) ~= nil, "Expected fewer_clicks_panel to stay open alongside mask editor")

    local b4 = ctx.find_by_name(mwin, "bit_4")
    assert(b4 ~= nil, "Expected bit_4 button")
    controller.on_gui_click(ctx.make_click_event(player.index, b4, defines.mouse_button_type.left, false, false, false))
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 13, "Expected value 13 after toggling bit 4")

    local b32 = ctx.find_by_name(mwin, "bit_32")
    assert(b32 ~= nil, "Expected bit_32 button")
    controller.on_gui_click(ctx.make_click_event(player.index, b32, defines.mouse_button_type.left, false, false, false))
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == -2147483635, "Expected value -2147483635 after toggling bit 32")

    local b2 = ctx.find_by_name(mwin, "bit_2")
    assert(b2 ~= nil, "Expected bit_2 button")
    controller.on_gui_click(ctx.make_click_event(player.index, b2, defines.mouse_button_type.left, true, false, false))
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 2, "Expected value 2 after Shift+LMB solo bit 2")

    local all_els = {}
    ctx.collect_elements(mwin, all_els)
    local btn_all, btn_inv = nil, nil
    for _, el in ipairs(all_els) do
      if el.tags.action == "mask_set_const" and el.tags.value == -1 then btn_all = el end
      if el.tags.action == "mask_invert" then btn_inv = el end
    end
    assert(btn_all ~= nil and btn_inv ~= nil, "Expected All and Invert buttons in mask editor")
    controller.on_gui_click(ctx.make_click_event(player.index, btn_all, defines.mouse_button_type.left, false, false, false))
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == -1, "Expected value -1 after All")
    controller.on_gui_click(ctx.make_click_event(player.index, btn_inv, defines.mouse_button_type.left, false, false, false))
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 0, "Expected value 0 after Invert")

    local hex_tf = ctx.find_by_name(mwin, "fewer_clicks_mask_hex")
    assert(hex_tf ~= nil, "Expected hex textfield in mask editor")
    hex_tf.text = "0x00000015"
    controller.on_gui_confirmed({
      name = defines.events.on_gui_confirmed,
      tick = game.tick,
      player_index = player.index,
      element = hex_tf,
      alt = false,
      control = false,
      shift = false,
    })
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 21, "Expected value 21 after hex 0x00000015")

    local dec_tf = ctx.find_by_name(mwin, "fewer_clicks_mask_dec")
    assert(dec_tf ~= nil, "Expected dec textfield in mask editor")
    dec_tf.text = "-1"
    controller.on_gui_confirmed({
      name = defines.events.on_gui_confirmed,
      tick = game.tick,
      player_index = player.index,
      element = dec_tf,
      alt = false,
      control = false,
      shift = false,
    })
    assert(mask_editor.read_signal_value(nr_comb, "signal-A") == -1, "Expected value -1 after dec -1")

    local fidx = player.force.index
    local prev_force_masks = storage.mask_presets and storage.mask_presets[fidx] and storage.mask_presets[fidx]["signal-A"]
    local ok_mp, err_mp = pcall(function()
      if storage.mask_presets and storage.mask_presets[fidx] then
        storage.mask_presets[fidx]["signal-A"] = nil
      end
      dec_tf.text = "1"
      controller.on_gui_confirmed({
        name = defines.events.on_gui_confirmed,
        tick = game.tick,
        player_index = player.index,
        element = dec_tf,
        alt = false,
        control = false,
        shift = false,
      })
      local comment_tf = ctx.find_by_name(mwin, "fewer_clicks_mask_comment")
      assert(comment_tf ~= nil, "Expected comment textfield in mask editor")
      comment_tf.text = "Main rail"
      controller.on_gui_confirmed({
        name = defines.events.on_gui_confirmed,
        tick = game.tick,
        player_index = player.index,
        element = comment_tf,
        alt = false,
        control = false,
        shift = false,
      })

      dec_tf.text = "4"
      controller.on_gui_confirmed({
        name = defines.events.on_gui_confirmed,
        tick = game.tick,
        player_index = player.index,
        element = dec_tf,
        alt = false,
        control = false,
        shift = false,
      })
      comment_tf.text = "Fluids"
      local cur_els = {}
      ctx.collect_elements(mwin, cur_els)
      local save_btn = nil
      for _, el in ipairs(cur_els) do
        if el.valid and el.tags.action == "mask_save_preset" then
          save_btn = el
          break
        end
      end
      assert(save_btn ~= nil, "Expected mask_save_preset button")
      controller.on_gui_click(ctx.make_click_event(player.index, save_btn, defines.mouse_button_type.left, false, false, false))

      assert(mask_editor.describe_mask(fidx, "signal-A", 5) == "1: Main rail, 3: Fluids",
        "Expected combined single-bit description for mask 5")

      local function find_mask_action(action, mask_val)
        local els = {}
        ctx.collect_elements(mwin, els)
        for _, el in ipairs(els) do
          if el.valid and el.tags.action == action and el.tags.mask == mask_val then
            return el
          end
        end
        return nil
      end

      local apply1 = find_mask_action("mask_apply_preset", 1)
      assert(apply1 ~= nil, "Expected saved mask button for 1")
      controller.on_gui_click(ctx.make_click_event(player.index, apply1, defines.mouse_button_type.left, false, false, false))
      assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 1, "LMB apply preset 1 failed")

      local apply4 = find_mask_action("mask_apply_preset", 4)
      assert(apply4 ~= nil, "Expected saved mask button for 4")
      controller.on_gui_click(ctx.make_click_event(player.index, apply4, defines.mouse_button_type.left, true, false, false))
      assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 5, "Shift+LMB OR preset 4 failed")

      local apply1_b = find_mask_action("mask_apply_preset", 1)
      assert(apply1_b ~= nil, "Expected saved mask button for 1 before remove")
      controller.on_gui_click(ctx.make_click_event(player.index, apply1_b, defines.mouse_button_type.right, true, false, false))
      assert(mask_editor.read_signal_value(nr_comb, "signal-A") == 4, "Shift+RMB remove preset 1 failed")

      local del4 = find_mask_action("mask_delete_preset", 4)
      assert(del4 ~= nil, "Expected mask_delete_preset button for 4")
      controller.on_gui_click(ctx.make_click_event(player.index, del4, defines.mouse_button_type.left, false, false, false))
      assert(#mask_editor.get_saved_masks(fidx, "signal-A") == 1, "Expected 1 saved mask after deleting 4")

      local apply1_del = find_mask_action("mask_apply_preset", 1)
      assert(apply1_del ~= nil, "Expected saved mask button for 1 before Ctrl+RMB delete")
      controller.on_gui_click(ctx.make_click_event(player.index, apply1_del, defines.mouse_button_type.right, false, true, false))
      assert(#mask_editor.get_saved_masks(fidx, "signal-A") == 0, "Expected 0 saved masks after Ctrl+RMB delete of 1")
    end)
    if storage.mask_presets and storage.mask_presets[fidx] then
      storage.mask_presets[fidx]["signal-A"] = prev_force_masks
    end
    if not ok_mp then
      error(err_mp)
    end

    ctx.close_entity_gui(player, nr_comb)
    assert(not mask_editor.is_open(player), "Expected mask editor to close when entity GUI closes")
    sec_m.clear_slot(1)
    return true, "ok"
  end,
})

table.insert(cases, {
  name = "decider_combinator_mask_editor_2_1_outputs",
  description = "Mask editor targeting Factorio 2.1 decider constant outputs and else_outputs",
  run = function(ctx)
    local player = ctx.player
    if not (player and player.valid) then
      return true, "skipped (no player)"
    end
    if not (prototypes.virtual_signal and prototypes.virtual_signal["signal-A"]) then
      return true, "skipped (missing signal-A)"
    end

    local fx = ctx.build_synthetic_fixture()
    local decider = fx.decider
    if not (decider and decider.valid) then
      return true, "skipped (no decider-combinator)"
    end
    local cb_d = decider.get_or_create_control_behavior() --[[@as LuaDeciderCombinatorControlBehavior?]]
    if not (cb_d and cb_d.valid) then
      return true, "skipped (no control behavior)"
    end

    local prev_params = cb_d.parameters
    local ok_d, err_d = pcall(function()
      cb_d.parameters = {
        conditions = {},
        outputs = {
          { signal = { type = "virtual", name = "signal-A" }, copy_count_from_input = false, constant = 5 },
        },
        else_outputs = {},
      }

      local dec_cands = context_search.find_candidates(decider, "both", 12, 16)
      local found_virt_dec = false
      for _, c in ipairs(dec_cands) do
        if c.type == "virtual" and c.name == "signal-A" then
          found_virt_dec = true
          break
        end
      end
      assert(found_virt_dec, "Expected virtual/signal-A in decider combinator candidates")

      if fx.arith and fx.arith.valid then
        assert(not mask_editor.has_editable_signal(fx.arith, "signal-A"),
          "Arithmetic combinator must not be mask-editable for signal-A")
      end
      if fx.ins_wired and fx.ins_wired.valid then
        assert(not mask_editor.has_editable_signal(fx.ins_wired, "signal-A"),
          "Wired inserter must not be mask-editable for signal-A")
      end

      ctx.open_entity_gui(player, decider)
      local _, dec_panel_els = ctx.find_panel_elements(player)
      local d_virt_btn = nil
      for _, el in ipairs(dec_panel_els) do
        if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
          d_virt_btn = el
          break
        end
      end
      assert(d_virt_btn ~= nil, "Expected virtual signal-A pick button on decider combinator panel")
      assert(d_virt_btn.sprite == "virtual-signal/signal-A",
        "Expected decider sprite 'virtual-signal/signal-A', got " .. tostring(d_virt_btn.sprite))
      assert(d_virt_btn.number == 5, "Expected decider virtual button number == 5, got " .. tostring(d_virt_btn.number))
      assert(ctx.has_mask_badge(d_virt_btn), "Expected fewer-clicks-mask-badge badge on decider virtual signal button")

      controller.on_gui_click(ctx.make_click_event(player.index, d_virt_btn, defines.mouse_button_type.left, false, false, true))
      local dwin = player.gui.screen[mask_editor.WINDOW_NAME]
      assert(dwin ~= nil and dwin.valid, "Expected mask editor window on decider Alt+LMB")
      local db4 = ctx.find_by_name(dwin, "bit_4")
      assert(db4 ~= nil, "Expected bit_4 button on decider mask editor")
      controller.on_gui_click(ctx.make_click_event(player.index, db4, defines.mouse_button_type.left, false, false, false))
      assert(mask_editor.read_signal_value(decider, "signal-A", "outputs") == 13,
        "Expected decider output value 13 after toggling bit 4")
      local p_out = cb_d.parameters
      assert(p_out and p_out.outputs and p_out.outputs[1] and p_out.outputs[1].constant == 13 and p_out.outputs[1].copy_count_from_input == false,
        "Expected cb.parameters.outputs[1] constant=13, copy_count_from_input=false")

      local d_els = {}
      ctx.collect_elements(dwin, d_els)
      local d_all, d_clear = nil, nil
      for _, el in ipairs(d_els) do
        if el.valid and el.tags.action == "mask_set_const" and el.tags.value == -1 then d_all = el end
        if el.valid and el.tags.action == "mask_clear" then d_clear = el end
      end
      assert(d_all ~= nil and d_clear ~= nil, "Expected All and Clear buttons in decider mask editor")
      controller.on_gui_click(ctx.make_click_event(player.index, d_all, defines.mouse_button_type.left, false, false, false))
      assert(mask_editor.read_signal_value(decider, "signal-A", "outputs") == -1,
        "Expected decider output value -1 after All")
      controller.on_gui_click(ctx.make_click_event(player.index, d_clear, defines.mouse_button_type.left, false, false, false))
      local p_cleared = cb_d.parameters
      assert(#((p_cleared and p_cleared.outputs) or {}) == 0, "Expected Clear to remove decider output")
      assert(not mask_editor.is_open(player), "Expected Clear to close decider mask editor")

      cb_d.add_condition({ first_signal = { type = "virtual", name = "signal-A" }, comparator = ">", constant = 0 })
      ctx.open_entity_gui(player, decider)
      local _, dec_panel_els2 = ctx.find_panel_elements(player)
      local d_virt_btn2 = nil
      for _, el in ipairs(dec_panel_els2) do
        if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
          d_virt_btn2 = el
          break
        end
      end
      assert(d_virt_btn2 ~= nil, "Expected decider virtual signal-A pick button with condition")
      assert(not ctx.has_mask_badge(d_virt_btn2), "Must NOT show mask badge when signal-A is only a condition")
      controller.on_gui_click(ctx.make_click_event(player.index, d_virt_btn2, defines.mouse_button_type.left, false, false, true))
      assert(not mask_editor.is_open(player), "Alt+LMB must NOT open mask editor when decider has no signal-A output")
      local p_no_add = cb_d.parameters
      assert(#((p_no_add and p_no_add.outputs) or {}) == 0 and #((p_no_add and p_no_add.else_outputs) or {}) == 0,
        "Alt+LMB must NOT create a new decider output")

      cb_d.add_else_output({ signal = { type = "virtual", name = "signal-A" }, copy_count_from_input = true })
      ctx.open_entity_gui(player, decider)
      local _, dec_panel_els3 = ctx.find_panel_elements(player)
      local d_virt_btn3 = nil
      for _, el in ipairs(dec_panel_els3) do
        if el.valid and el.tags and el.tags.action == "pick" and el.tags.sig_type == "virtual" and el.tags.sig_name == "signal-A" then
          d_virt_btn3 = el
          break
        end
      end
      assert(d_virt_btn3 ~= nil, "Expected decider virtual signal-A pick button with else output")
      assert(ctx.has_mask_badge(d_virt_btn3), "Expected mask badge when signal-A exists in else_outputs")
      controller.on_gui_click(ctx.make_click_event(player.index, d_virt_btn3, defines.mouse_button_type.left, false, false, true))
      local dwin2 = player.gui.screen[mask_editor.WINDOW_NAME]
      assert(dwin2 ~= nil and dwin2.valid, "Expected mask editor window on decider plain Alt+LMB for else_outputs")
      local db1 = ctx.find_by_name(dwin2, "bit_1")
      assert(db1 ~= nil, "Expected bit_1 button on decider else mask editor")
      controller.on_gui_click(ctx.make_click_event(player.index, db1, defines.mouse_button_type.left, false, false, false))
      assert(mask_editor.read_signal_value(decider, "signal-A", "else_outputs") == 1,
        "Expected read_signal_value(else_outputs) == 1 after Alt+LMB + bit 1")
      local p_else = cb_d.parameters
      assert(p_else and p_else.else_outputs and p_else.else_outputs[1]
        and p_else.else_outputs[1].copy_count_from_input == false
        and (p_else.else_outputs[1].constant == nil or p_else.else_outputs[1].constant == 1),
        "Expected cb.parameters.else_outputs[1] constant=1/nil after Alt+LMB + bit 1, got: " .. serpent.line(p_else))

      local db3 = ctx.find_by_name(dwin2, "bit_3")
      assert(db3 ~= nil, "Expected bit_3 button on decider else mask editor")
      controller.on_gui_click(ctx.make_click_event(player.index, db3, defines.mouse_button_type.left, false, false, false))
      assert(mask_editor.read_signal_value(decider, "signal-A", "else_outputs") == 5,
        "Expected read_signal_value(else_outputs) == 5 after toggling bit 3")
      local p_else2 = cb_d.parameters
      assert(p_else2 and p_else2.else_outputs and p_else2.else_outputs[1] and p_else2.else_outputs[1].constant == 5,
        "Expected cb.parameters.else_outputs[1] constant=5 after toggling bit 3, got: " .. serpent.line(p_else2))

      ctx.close_entity_gui(player, decider)
      assert(not mask_editor.is_open(player), "Expected mask editor to close when decider GUI closes")
    end)
    cb_d.parameters = prev_params
    if not ok_d then
      error(err_d)
    end
    return true, "ok"
  end,
})

return {
  name = "mask_editor_ui",
  description = "Interactive 32-bit Train Network Mask Editor tests for constant and decider combinators",
  cases = cases,
}
