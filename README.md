# Fewer Clicks

Adds a compact panel next to supported entity windows that surfaces items and fluids relevant to the surrounding factory and turns recurring filters, circuit/logistic conditions, and request/combinator amounts into one-click presets and formulas.

Built primarily for complex overhauls with large item catalogs and multi-product/byproduct recipes (Pyanodons, Nullius, Space Exploration, Bob's/Angel's, etc.) and circuit-based train logistics (Cybersyn, LTN), where configuring filters, conditions, and station requests is routine work—and also handy for malls and circuit builds in vanilla or Space Age. Stays hidden when an entity has nothing to configure.

## Context suggestions

Ranks items and fluids from connected machines and recipes, inserter pickup/drop targets, belts, pipes, storage tanks, circuit wires, nearby builds, existing filters, and recent picks. Hover an icon to see why it was suggested (plus a recipe-ingredient preview on requester/buffer chests and constant combinators), or press `Q` while hovering to pipette it. When the Quality mod is active, a quality bar appears at the top of the panel.

## Presets and formulas

Conditions: save reusable rules like `<1x`, `<2s`, `<min(2r, s/2)`, `>=2`, `any<2x`, `all>0`, or `[signal-check]>=1` (`x` and `s` = item stack size, `r` = robot cargo size, `k`/`M`/`G`, arithmetic, `min`/`max`) and bind two favorites to `Shift+LMB` / `Shift+RMB` icon clicks. Selecting a preset on an empty entity only activates it; once a signal is selected, it evaluates and applies immediately.

Request and combinator amounts: save expressions that scale per item and recipe—for example `min(2r + 1, s/2 + 1)` or `max(i, 2r, 10)` on requester/buffer chests, or `-10s`, `-max(10i, 5k, 10k/c)`, and `0` on constant combinators. Supports `s` (stack size), `r` (robot cargo size), `c` (recipe craft time in seconds on `RMB`, `1` on `LMB`), `i` (recipe ingredient count on `RMB`, `1` on `LMB`), `k`/`m`/`g`, `+ - * /`, parentheses, `min(...)`, and `max(...)`. Right-click any item on a requester/buffer chest or constant combinator to fill all of its recipe's ingredients at once, or click `Inputs` / `All` on a constant combinator to pull missing ingredients for a nearby crafting block.

Preset controls: press `Enter` or close the window to apply and save; `Esc` cancels. On chips: `LMB` apply/activate, `Shift+LMB` / `Shift+RMB` bind to icon clicks, `Ctrl+LMB` lock against eviction and removal, `Ctrl+RMB` remove.

## Cybersyn / LTN station helpers

Constant combinators wired to Cybersyn 1/2 or LTN stations show total requested stacks (handling stacked vs. item-count signals and multiple combinators on the same wire) and warn in the panel and via map alert if a fluid request exceeds wired storage tank capacity.

## Controls by entity

| Entity | Controls |
| --- | --- |
| Inserters, loaders, storage chests | `LMB` toggle filter (1-slot storage chests replace in one click). When wired (or on the logistic network for inserters/loaders): `RMB` active preset (or swap signal if set), `Shift+LMB` LMB preset, `Shift+RMB` RMB preset, `Ctrl+RMB` clear condition |
| Wired / logistic-connected entities (passive/active provider chests, belts, machines, boilers, drills, lamps, offshore pumps, power switches, train stops, agricultural towers, asteroid collectors, turrets, speakers, rail signals, walls/gates, land mines) | `LMB` active preset, `Shift+LMB` LMB preset, `RMB` active preset (or swap signal if set), `Shift+RMB` RMB preset, `Ctrl+RMB` clear condition |
| Pumps | `LMB` toggle fluid filter (or filter + circuit active preset when wired; `Shift+LMB` circuit LMB preset), `RMB` circuit active preset (`Shift+RMB` RMB preset), `Ctrl+RMB` clear |
| Splitters | `LMB` toggle splitter filter (sets output priority if unset) |
| Requester & buffer chests | `LMB` toggle active preset, `Shift+LMB` set LMB preset, `RMB` add recipe ingredients (active preset), `Shift+RMB` add recipe ingredients (RMB preset), `Ctrl+RMB` clear slot. Shows the condition bar when wired |
| Constant combinators | Same icon clicks as requester/buffer chests (items and fluids, negative values and `0` allowed). Click `Inputs` / `All` to fill missing block ingredients |
| Arithmetic combinators | `LMB` set 1st input (and output if empty), `RMB` set output, `Shift+RMB` set 2nd input |
| Decider combinators | `LMB` add condition (or fill empty 1st condition), `RMB` add TRUE output, `Shift+RMB` add FALSE (`else`) output |
| Any panel icon | Hover + `Q` (pipette) grabs the item, fluid, or ghost |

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
