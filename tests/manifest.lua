-- Ordered list of test suite modules under tests/suites/.
-- Keep this file pure Lua data (no Factorio runtime globals) so control.lua
-- can safely probe for test availability via pcall(require, "tests.manifest").

---@type string[]
return {
  "unit_parsers_and_presets",
  "context_search_and_station",
  "quality_filters_and_presets",
  "nullius_packing",
  "gui_panel_and_presets",
  "mask_editor_ui",
  "save_sweep",
}
