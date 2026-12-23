# Fewer Clicks

Adds a compact side panel next to supported entity windows so you can configure filters, circuit/logistic conditions, logistic requests, and combinators without digging through the item picker or retyping the same numbers.

Built primarily for complex overhauls with large item catalogs and multi-product/byproduct recipes (Pyanodons, Nullius, Space Exploration, Bob's/Angel's, etc.) and circuit-based train logistics (Cybersyn, LTN), where this configuration is routine work—and also handy for malls and circuit builds in vanilla or Space Age. Stays hidden when an entity has nothing to configure.

## Context suggestions

Skips manual signal lookup by surfacing the items and fluids relevant to the build you are working on—from connected machines, belts, pipes, chests, circuit wires, nearby builds, and recent picks.

![Fewer Clicks panels on a coal-liquefaction cracking pump, Fulgora pre-connect scrap splitter, and Kovarex surplus-export inserter](dev/media/01-hero-context-panels.png)

- Hover any icon to see why it is suggested (and a recipe-ingredient preview on requester/buffer chests and constant combinators).
- Press `Q` while hovering to pipette the item, fluid, or ghost directly from the panel.
- Packed/compressed forms (Nullius boxing/gas compression, Deadlock stacking, etc.): instead of cluttering the grid with lookalike icons, icons show a small corner badge when an alternate form exists. Use `Alt+Click` to set the complementary form or `Alt+Q` to pipette it.
- Quality support: when the Quality mod is active, a collapsible quality section at the bottom of the panel provides quality tiers, filter comparators, an optional any-quality mode for item filters, plain quality (any-item) filters (`Shift+LMB` or `RMB` a quality tier or saved preset, or click `Filter`), and saved quality presets per entity—defaulting to plain normal quality and staying collapsed outside quality builds.

## Presets and formulas

![Requester chest formula preview and packed items badge](dev/media/02-presets-requests-and-packing.png)

Save a condition or request amount once in the panel's input box to reuse it as a one-click chip.

Presets can use short variables (`s` for stack size, `r` for robot cargo size, `i` and `c` for recipe ingredient count and craft time) so one preset adapts automatically to whatever item or recipe you click. Hovering an icon previews the exact calculated value before you click.

Keep one active preset for normal clicks and pin two favorites to `Shift+LMB` and `Shift+RMB`. See [Formula reference](#formula-reference) below for the full syntax and examples.

## Cybersyn / LTN integration

Adds tools for setting up and sanity-checking Cybersyn 2, Cybersyn 1, and LTN stations.

### Populating station combinators

- Quick signal entry and request presets: drop signals into a constant combinator in one click—either at `0` for fast manual tuning, or with saved item/fluid presets so no manual edits are needed.
- Bulk ingredient fill: `RMB` any item or fluid to add all of its recipe's ingredients at once, or click `Inputs` / `All` to pull missing ingredients for a nearby crafting block.

### Catching station mistakes

![Non-requestable signal warning (left) and station stack count with fluid tank capacity alert (right)](dev/media/03-cybersyn-station-checks.png)

*Left: non-requestable signal warning and one-click fix. Right: station stack breakdown and tank capacity check.*

- Station storage capacity check: shows total requested stacks live in the panel as you edit (across Cybersyn 2 stacked/item modes, Cybersyn 1, LTN, and multi-combinator stations) so you can see immediately whether a station's requests fit in its storage.
- Fluid reservoir check: warns in the panel and raises a map alert when a fluid request exceeds wired storage tank capacity, including when no tank is wired.
- Non-requestable signal check: highlights misleading signals that will not request items (some mods contain them), with one-click swap to the matching item/fluid or removal.

### 32-bit train network mask editor

![32-bit train network mask editor with saved mask comments](dev/media/04-network-mask-editor.png)

Stop converting 32-bit network masks to decimal or hex in your head. Wired station network signals (`signal-A`, `ltn-network-id`, etc.) are suggested automatically on constant and decider combinators.

- `Alt+Click` an existing virtual signal to toggle individual bits, solo a bit, or edit hex/decimal directly alongside the combinator.
- Save masks with comments (shared across your force) so network meanings are not forgotten. Saved comments also show up in icon and bit tooltips without opening the editor.

## Controls by entity

| Entity | Controls |
| --- | --- |
| Inserters, loaders, storage chests | `LMB` toggle filter (1-slot storage chests replace in one click). When wired (or on the logistic network for inserters/loaders): `RMB` active preset (or swap signal if set), `Shift+LMB` LMB preset, `Shift+RMB` RMB preset, `Ctrl+RMB` clear condition |
| Wired / logistic-connected entities (passive/active provider chests, belts, machines, boilers, drills, lamps, offshore pumps, power switches, train stops, agricultural towers, asteroid collectors, turrets, speakers, rail signals, walls/gates, land mines) | `LMB` active preset, `Shift+LMB` LMB preset, `RMB` active preset (or swap signal if set), `Shift+RMB` RMB preset, `Ctrl+RMB` clear condition |
| Pumps | `LMB` toggle fluid filter (or filter + circuit active preset when wired; `Shift+LMB` circuit LMB preset), `RMB` circuit active preset (`Shift+RMB` RMB preset), `Ctrl+RMB` clear |
| Splitters | `LMB` toggle splitter filter (sets output priority if unset) |
| Requester & buffer chests | `LMB` toggle active preset, `Shift+LMB` set LMB preset, `RMB` add recipe ingredients (active preset), `Shift+RMB` add recipe ingredients (RMB preset), `Ctrl+RMB` clear slot. Shows the condition bar when wired |
| Constant combinators | Same item/fluid clicks as requester/buffer chests (negative values and `0` allowed), plus `Inputs` / `All` block-ingredient buttons. On existing virtual signals: `Alt+Click` open 32-bit network mask editor (`LMB` toggle value, `Ctrl+RMB` clear) |
| Arithmetic combinators | `LMB` set 1st input (and output if empty), `RMB` set output, `Shift+RMB` set 2nd input |
| Decider combinators | `LMB` add condition (or fill empty 1st condition), `RMB` add TRUE output, `Shift+RMB` add FALSE (`else`) output. On existing virtual outputs: `Alt+Click` edit 32-bit output mask |
| Any panel icon | `Alt+Click` use complementary packed/unpacked form (when available); hover + `Q` pipette item/fluid/ghost; hover + `Alt+Q` pipette complementary form |

## Formula reference

### Variables, units, and operators

| Token | Meaning |
| --- | --- |
| `s` (or `x` in conditions) | Item stack size (unavailable in fluid-only presets) |
| `r` | Logistic robot cargo size for the entity's force (unavailable in fluid-only presets) |
| `i` | Recipe ingredient amount (`RMB` recipe-ingredient fill; `1` on `LMB`) |
| `c` | Recipe craft time in seconds (`RMB` recipe-ingredient fill; `1` on `LMB`) |
| `k`, `m`, `g` | SI suffixes: `1,000`, `1,000,000`, `1,000,000,000` (case-insensitive) |
| `+`, `-`, `*`, `/`, `(...)` | Standard arithmetic; implicit multiplication is supported (`2r`, `0.5s`, `30i/c`, `2(r + 1)`) |
| `min(...)`, `max(...)` | Minimum or maximum of one or more expressions |
| `round(...)` | Evaluates the expression in floating-point and rounds to the nearest integer (outside `round(...)`, `*` and `/` round away from zero immediately) |

### Condition presets

Format: `[optional signal] <comparator> <expression>`

Supported comparators: `<`, `<=`, `>`, `>=`, `=`, `!=` (or `≠`, `≤`, `≥`).

Optional leading signal: `any` (`signal-anything`), `all` (`signal-everything`), or a rich-text signal tag inserted with the input's icon selector (e.g. `[virtual-signal=signal-check]>=1`).

Examples:

- `<1x` or `<1s` — less than 1 stack of the picked item (e.g. `< 100` for iron plates, `< 50` for steel)
- `<min(2r, s/2)` — less than two robot loads, capped at half a stack
- `any<2x` — any signal below 2 stacks
- `[virtual-signal=signal-check]>=1` — fixed virtual signal condition

### Request and combinator presets

Requester and buffer chests evaluate expressions to positive integers (minimum `1`). Constant combinators allow negative integers and `0`, with separate preset rows for items and fluids. Outside `round(...)`, `*` and `/` round away from zero immediately (so e.g. `s/2` or `-s/4` on stack-size-`1` items evaluates to `1` / `-1` rather than `0`); wrap multi-step ratios in `round(...)` (e.g. `round(30i/c)`) to keep floating-point precision inside.

Examples:

- `min(2r, s/2)` — requester chest: two robot loads, capped at half a stack. With robot cargo `6` and stack size `50`, evaluates to `12`.
- `max(i, 2r, 10)` — requester chest (`RMB` on a recipe): at least one craft's worth of each ingredient, two robot loads, or `10`, whichever is largest.
- `-10s` — constant combinator (items): request 10 stacks (`-1000` for stack size `100`, `-500` for stack size `50`).
- `-max(10i, 5k, 10k/c)` — constant combinator (fluids, `RMB` on a recipe): request the largest of 10 crafts, 5,000 fluid, or 10k divided by craft time.
- `0` — constant combinator: insert a signal quickly for manual tuning.

### Preset chip and input controls

- Input box: press `Enter` or close the entity window to save and activate; press `Esc` to cancel.
- Chips: `LMB` activate (and apply when a condition signal is already set), `Shift+LMB` pin to icon `Shift+LMB`, `Shift+RMB` pin to icon `Shift+RMB`, `Ctrl+LMB` lock so it is not replaced by newer presets, `Ctrl+RMB` remove.

## Settings

All settings are per-player and adjustable at runtime:

- Contextual search radius (default `24`, `0` for direct connections only)
- Max suggestion icons (default `16`)
- Pump sets fluid filter (default on)
- Check station fluid reservoirs (default on)
- Saved condition presets (default `6`)
- Auto-save condition edits as presets (default off)

## Compatibility

Requires Factorio 2.1+. Event-driven (no background scanning when panels are closed), multiplayer-safe, and compatible with Quality, Cybersyn/LTN, and large overhauls.

## License

Licensed under the [MIT License](LICENSE).

## AI Usage Disclaimer & Contributions

This mod was made with the help of AI Assisted coding.
AI assisted contributions are accepted and welcome, but PRs and issues should be human-submitted.
