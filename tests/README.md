# Fewer Clicks Test Suite (`tests/`)

Modular headless verification tests for Fewer Clicks using the shared workspace runner (`dev-mods/workspace-test-harness/`). This directory is excluded from release `.zip` archives by `tools/package-mod.py`.

## Layout

- [manifest.lua](manifest.lua): Ordered list of active suite module names (pure data table, safe in all Factorio stages).
- [harness.lua](harness.lua): Creates an isolated `fc-verify` surface, resets entities/GUI between every case, and exposes shared GUI/fixture helpers.
- `suites/*.lua`: Domain-grouped test suites (`unit_parsers_and_presets`, `context_search_and_station`, `quality_filters_and_presets`, `nullius_packing`, `gui_panel_and_presets`, `mask_editor_ui`, `save_sweep`).
- `profiles/*.json`: Declarative headless run profiles (`base`, `quality`, `cybersyn2`, `nullius`).

The suite runner itself lives in the non-portal dev mod `dev-mods/workspace-test-harness/` and is registered in `control.lua` via `require("__workspace-test-harness__.runner").register(...)`.

## Running Tests

- `./tools/test-mod.py fewer-clicks --list-profiles` — List declarative test profiles
- `./tools/test-mod.py fewer-clicks --all-profiles` — Run all enabled profiles (recommended pre-release gate)
- `./tools/test-mod.py fewer-clicks --profile <name>` — Run one profile (`base`, `quality`, `cybersyn2`, `nullius`)
- `./tools/test-mod.py fewer-clicks --profile nillus --save nillus_3` — Run interactive GUI and save-sweep checks against a live player save
- `./tools/test-mod.py fewer-clicks --filter mask_editor` — Filter matching cases

In-game in a dev profile (with `workspace-test-harness` linked via `./tools/link-mod.sh --profile <name> workspace-test-harness`):

- `/ws-test fewer-clicks [filter|list]`
- `remote.call("fewer-clicks-tests", "run", filter)` — Run all or filtered cases
- `remote.call("fewer-clicks-tests", "list")` — Return structured suite/case metadata
