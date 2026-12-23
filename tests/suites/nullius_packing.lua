-- Nullius packing/compression graph and interactive Alt+Click / Alt+Q swap checks.

local context_search = require("scripts.search.context_search")
local packing = require("scripts.search.packing")
local controller = require("scripts.gui.controller")

local cases = {}

table.insert(cases, {
  name = "nullius_packing_graph_and_interactive_swap",
  description = "Nullius boxing/unboxing and compressed fluid complementary forms plus interactive Alt+Click/Alt+Q",
  run = function(ctx)
    local checked_item = false
    local checked_fluid = false
    local interactive_ok = false

    if prototypes.item["nullius-iron-ingot"] and prototypes.item["nullius-box-iron-ingot"] then
      checked_item = true
      assert(packing.is_conversion_recipe("nullius-box-iron-ingot") == true, "nullius-box-iron-ingot should be a conversion recipe")
      assert(packing.is_conversion_recipe("nullius-unbox-iron-ingot") == true, "nullius-unbox-iron-ingot should be a conversion recipe")
      local comps = packing.get_complementary("item", "nullius-iron-ingot")
      local found_box = false
      if comps then
        for _, c in ipairs(comps) do
          if c.type == "item" and c.name == "nullius-box-iron-ingot" then
            found_box = true
            break
          end
        end
      end
      assert(found_box, "Expected nullius-box-iron-ingot as complementary form of nullius-iron-ingot")
      local rev = packing.get_complementary("item", "nullius-box-iron-ingot")
      local found_unbox = false
      if rev then
        for _, c in ipairs(rev) do
          if c.type == "item" and c.name == "nullius-iron-ingot" then
            found_unbox = true
            break
          end
        end
      end
      assert(found_unbox, "Expected nullius-iron-ingot as complementary form of nullius-box-iron-ingot")
      local req_chest = ctx.safe_spawn({ name = "requester-chest", position = { -4, 0 } })
      local ingot_rec = context_search.find_recipe_for_item(req_chest, "player", "nullius-iron-ingot", 0)
      assert(not (ingot_rec and ingot_rec.name == "nullius-unbox-iron-ingot"),
        "find_recipe_for_item(nullius-iron-ingot) must not return unboxing recipe")

      -- Complementary forms must NOT pollute find_candidates on an isolated entity.
      local iso_comb = ctx.safe_spawn({ name = "constant-combinator", position = { 24, 24 } })
      if iso_comb and iso_comb.valid then
        local iso_cb = iso_comb.get_or_create_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
        local iso_sec = iso_cb and iso_cb.get_section(1)
        if iso_sec then
          iso_sec.set_slot(1, { value = { type = "item", name = "nullius-iron-ingot", quality = "normal", comparator = "=" }, min = -10 })
          local cands = context_search.find_candidates(iso_comb, "both", 0, 16, nil)
          for _, c in ipairs(cands) do
            assert(not (c.type == "item" and c.name == "nullius-box-iron-ingot"),
              "Complementary nullius-box-iron-ingot must NOT be auto-injected into candidate grid")
          end
          local p = ctx.player
          if p and p.valid then
            local unlocked_comp = packing.get_unlocked_complementary("item", "nullius-iron-ingot", p.force)
            if unlocked_comp then
              ctx.open_entity_gui(p, iso_comb)
              local _, elems = ctx.find_panel_elements(p)
              local ingot_btn = nil
              for _, el in ipairs(elems) do
                if el.valid and el.tags and el.tags.action == "pick"
                  and el.tags.sig_type == "item" and el.tags.sig_name == "nullius-iron-ingot"
                then
                  ingot_btn = el
                  break
                end
              end
              assert(ingot_btn ~= nil, "Expected nullius-iron-ingot button on isolated combinator")
              assert(#ingot_btn.children >= 1, "Expected corner overlay badge child on nullius-iron-ingot button")

              controller.on_gui_hover({
                name = defines.events.on_gui_hover,
                tick = game.tick,
                player_index = p.index,
                element = ingot_btn,
              })
              pcall(function() p.clear_cursor() end)
              controller.on_pipette_alt({
                name = 0 --[[@as defines.events]],
                input_name = "fewer-clicks-pipette-alt",
                tick = game.tick,
                player_index = p.index,
                cursor_position = { 0, 0 },
                cursor_display_location = { 0, 0 },
                in_gui = true,
              })
              local got_name = (p.cursor_stack and p.cursor_stack.valid_for_read and p.cursor_stack.name)
                or (p.cursor_ghost and p.cursor_ghost.name and p.cursor_ghost.name.name)
                or (p.cursor_ghost and p.cursor_ghost.name)
              pcall(function() p.clear_cursor() end)
              assert(got_name == unlocked_comp.name,
                "Alt+Q expected to pipette " .. unlocked_comp.name .. ", got " .. tostring(got_name))

              controller.on_gui_click(ctx.make_click_event(p.index, ingot_btn, defines.mouse_button_type.left, false, false, true))
              local found_comp_slot = false
              for _, flt in ipairs(iso_sec.filters or {}) do
                if flt.value and (flt.value.type or "item") == unlocked_comp.type and flt.value.name == unlocked_comp.name then
                  found_comp_slot = true
                  break
                end
              end
              assert(found_comp_slot, "Alt+LMB did not add complementary signal " .. unlocked_comp.name .. " to combinator")
              ctx.close_entity_gui(p, iso_comb)
              interactive_ok = true
            end
          end
          iso_sec.clear_slot(1)
        end
      end
    end

    if prototypes.fluid["nullius-nitrogen"] and prototypes.fluid["nullius-compressed-nitrogen"] then
      checked_fluid = true
      local fcomps = packing.get_complementary("fluid", "nullius-nitrogen")
      local found_comp = false
      if fcomps then
        for _, c in ipairs(fcomps) do
          if c.type == "fluid" and c.name == "nullius-compressed-nitrogen" then
            found_comp = true
            break
          end
        end
      end
      assert(found_comp, "Expected nullius-compressed-nitrogen as complementary form of nullius-nitrogen")
    end

    if not checked_item and not checked_fluid then
      return true, "skipped (nullius inactive)"
    end
    return true, string.format("item=%s fluid=%s interactive=%s", tostring(checked_item), tostring(checked_fluid), tostring(interactive_ok))
  end,
})

return {
  name = "nullius_packing",
  description = "Nullius packing/compression graph and interactive Alt+Click / Alt+Q swap checks",
  cases = cases,
}
