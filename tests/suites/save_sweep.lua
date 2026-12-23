-- Live save sweep against nauvis combinators and sampled entity GUIs when present.

local reservoir_check = require("scripts.station.reservoir_check")

local cases = {}

table.insert(cases, {
  name = "nauvis_combinator_and_entity_sweep",
  description = "Evaluate up to 50 constant combinators and exercise sampled entity GUIs on nauvis",
  run = function(ctx)
    local nauvis = game.surfaces["nauvis"]
    if not nauvis then
      return true, "skipped (no nauvis)"
    end

    local comb_count = 0
    local combs = nauvis.find_entities_filtered({ type = "constant-combinator", limit = 50 })
    for _, comb in ipairs(combs) do
      if comb.valid then
        reservoir_check.evaluate_combinator(comb)
        comb_count = comb_count + 1
      end
    end

    local player = ctx.player
    if not (player and player.valid) then
      return true, string.format("combs=%d samples=0 (no player)", comb_count)
    end

    local target_types = {
      "inserter",
      "pump",
      "logistic-container",
      "constant-combinator",
      "arithmetic-combinator",
      "decider-combinator",
      "loader",
      "loader-1x1",
      "splitter",
      "lamp",
    }
    local found = nauvis.find_entities_filtered({ type = target_types, limit = 600 })
    local seen_by_proto = {}
    local sampled = {}
    for _, ent in ipairs(found) do
      if ent.valid then
        local key = ent.type .. ":" .. ent.name
        local n = seen_by_proto[key] or 0
        if n < 2 then
          seen_by_proto[key] = n + 1
          sampled[#sampled + 1] = ent
        end
      end
    end

    local stats = { entities_opened = 0, panels_rendered = 0, hovers = 0 }
    for _, ent in ipairs(sampled) do
      if ent.valid then
        ctx.exercise_entity_gui(player, ent, stats, false)
      end
    end
    return true, string.format("combs=%d samples=%d panels=%d hovers=%d",
      comb_count, #sampled, stats.panels_rendered, stats.hovers)
  end,
})

return {
  name = "save_sweep",
  description = "Live save sweep against nauvis combinators and sampled entity GUIs when present",
  cases = cases,
}
