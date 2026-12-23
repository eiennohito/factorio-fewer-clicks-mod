#!/usr/bin/env python3
"""Off-screen hi-res screenshot generator & compositor for Fewer Clicks docs.

Follows workspace skill `.agents/skills/factorio-screenshot-design/SKILL.md`.
Generates 4 hi-res (200% native UI scale) PNGs in mods/fewer-clicks/dev/media/:

  01-hero-context-panels.png
      Pills: "Pump", "Splitter", "Inserter" (3 distinct entities, no vanilla GUIs).
      Stories: coal-liquefaction cracking control (<15k / >20k), Fulgora 1-tile
      pre-connect scrap splitter ahead of visible holmium processing, and
      deadlock-free Kovarex surplus export (>40 U-235) feeding fuel cells.

  02-presets-requests-and-packing.png
      Pills: "Requester chest", "Packed items" (two different contexts/mods).
      Stories: shared Space Age electromagnetic-plant mall chest using
      `min(2r, s/2)` formula preview, paired with a real Nullius station showing
      the framed packed/unpacked corner badge and Alt+Click swap (no save name).

  03-cybersyn-station-checks.png
      Pills: none (described via README alt text and caption below image).
      Stories: Cybersyn 2 processing-unit station with pure single-item green/red
      circuit belts and a single 25k tank showing non-requestable recipe signal
      swap (left) and SI-formatted stack breakdown + 50k > 25k tank alert (right).

  04-network-mask-editor.png
      Pills: none (Factorio window title and README heading already identify it).
      Stories: same connected station with the 32-bit network mask editor and
      force-shared saved mask comments beside the Fewer Clicks panel.

Design & build invariants (preserve on future recaptures):
  - Native 200% UI scale (`ui-scale-mode=pixels`, `custom-ui-scale=2.0`) inside
    a `4096x1920` viewport (2560x1440 for Nullius) so tall centered vanilla
    windows never clip `"Fewer Clicks"` title bars against `TOP_MASK`.
  - `validate_all_builds` enforces zero visible `infinity-*` /
    `electric-energy-interface` entities, valid pickup/drop targets on visible
    inserters, pure single-item belts (except incoming Fulgora scrap), and
    pure single-fluid tanks.
  - Periphery callout rings (`40-48 px` radius by entity footprint/zoom) with
    guide lines terminating strictly at the ring perimeter (never at center).
  - Pills centered optically on x-height reference `"wau"` (uniform height,
    equal padding above/below `w`/`a`/`u`), using 1-2 plain words only.
  - Quality section stays collapsed by default and off hero focus until
    battle-tested.

Uses tools/factorio_virtual.py (isolated kwin_wayland --virtual --xwayland) plus
an in-session libX11 pointer helper so Factorio renders genuine native hover tooltips.
"""

from __future__ import annotations

import importlib.util
import json
import math
import shutil
import sys
import tempfile
from pathlib import Path
from typing import Any

from PIL import Image, ImageChops, ImageDraw, ImageEnhance, ImageFilter, ImageFont

SCRIPT_DIR = Path(__file__).resolve().parent
MOD_DIR = SCRIPT_DIR.parent
WORKSPACE_ROOT = MOD_DIR.parent.parent
TOOLS_DIR = WORKSPACE_ROOT / "tools"
MEDIA_DIR = MOD_DIR / "dev" / "media"

sys.path.insert(0, str(TOOLS_DIR))
from factorio_env import load_paths, resolve_install_dir, write_run_config  # noqa: E402
from factorio_virtual import (  # noqa: E402
    append_virtual_graphics_config,
    build_automated_factorio_args,
    run_factorio_offscreen,
    write_empty_scenario,
)

_test_mod_spec = importlib.util.spec_from_file_location("test_mod", TOOLS_DIR / "test-mod.py")
assert _test_mod_spec and _test_mod_spec.loader
_test_mod = importlib.util.module_from_spec(_test_mod_spec)
_test_mod_spec.loader.exec_module(_test_mod)

HARNESS_MOD = "fc-shot-harness"
FONT_BOLD_PATH = "/usr/share/fonts/noto/NotoSans-Bold.ttf"
WIN_W = 4096
WIN_H = 1920
NULLIUS_W = 2560
NULLIUS_H = 1440
BORDER_MASK = 10
TOP_MASK = 120
UI_SCALE_TARGET = 2.0


def load_font(path: str, size: int) -> ImageFont.FreeTypeFont | ImageFont.ImageFont:
    try:
        return ImageFont.truetype(path, size)
    except OSError:
        return ImageFont.load_default()


def append_hires_ui_config(config_ini: Path, scale: float = UI_SCALE_TARGET) -> None:
    """Force native hi-res UI scale inside the isolated Factorio config."""
    existing = config_ini.read_text(encoding="utf-8") if config_ini.is_file() else ""
    if "[interface]" in existing:
        return
    with config_ini.open("a", encoding="utf-8") as cfg:
        cfg.write(
            f"\n[interface]\n"
            f"ui-scale-mode=pixels\n"
            f"custom-ui-scale={scale:.1f}\n"
            f"automatic-ui-scale=false\n"
        )


def setup_vanilla_mods(run_dir: Path, install_dir: Path, paths: dict[str, str]) -> Path:
    """Create mods directory with base, DLCs, 0-things, cybersyn2, fewer-clicks, and harness."""
    mods_dir = run_dir / "mods"
    mods_dir.mkdir(parents=True, exist_ok=True)
    data_dir = install_dir / "data"
    entries: list[dict[str, Any]] = [{"name": "base", "enabled": True}]
    for dlc in ("elevated-rails", "quality", "space-age"):
        if (data_dir / dlc).is_dir():
            entries.append({"name": dlc, "enabled": True})

    for mname in ("0-things", "cybersyn2"):
        src = _test_mod.resolve_mod_source(mname, paths, None)
        dest = mods_dir / (mname if src.is_dir() else src.name)
        if dest.is_symlink() or dest.exists():
            dest.unlink()
        dest.symlink_to(src)
        entries.append({"name": mname, "enabled": True})

    # Copy fewer-clicks into temp run dir so we can expose a temp-only remote bridge
    # calling its real GUI event handlers (Factorio forbids script.raise_event on GUI events).
    fc_src = _test_mod.resolve_mod_source("fewer-clicks", paths, None)
    fc_dst = mods_dir / "fewer-clicks"
    if fc_dst.exists() or fc_dst.is_symlink():
        if fc_dst.is_symlink():
            fc_dst.unlink()
        else:
            shutil.rmtree(fc_dst)
    shutil.copytree(fc_src, fc_dst, ignore=shutil.ignore_patterns(".git", "dev", "tools"))
    ctrl_path = fc_dst / "control.lua"
    ctrl_path.write_text(
        ctrl_path.read_text(encoding="utf-8")
        + """
-- Temp-only screenshot bridge (injected into temp copy only; never touches repo files).
local _fc_ctrl = require("scripts.gui.controller")
remote.add_interface("fc-shot-bridge", {
  confirm = function(player_index, el)
    _fc_ctrl.on_gui_confirmed({
      name = defines.events.on_gui_confirmed,
      tick = game.tick,
      player_index = player_index,
      element = el,
      alt = false,
      control = false,
      shift = false,
    })
  end,
  click = function(player_index, el, button, shift, control, alt)
    _fc_ctrl.on_gui_click({
      name = defines.events.on_gui_click,
      tick = game.tick,
      player_index = player_index,
      element = el,
      button = button or defines.mouse_button_type.left,
      alt = alt == true,
      control = control == true,
      shift = shift == true,
    })
  end,
})
""",
        encoding="utf-8",
    )
    # Temp-only patch so non-requestable warning button, station stacks label, and preset chips emit on_gui_hover
    # during deterministic tooltip sweeps (never touches repo files).
    rend_path = fc_dst / "scripts" / "gui" / "renderer.lua"
    rend_text = rend_path.read_text(encoding="utf-8")
    rend_text = rend_text.replace(
        '  local btn = parent.add({\n    type = "button",\n    caption = caption,\n    tooltip = tooltip,\n    tags = tags,\n  })',
        '  local btn = parent.add({\n    type = "button",\n    caption = caption,\n    tooltip = tooltip,\n    raise_hover_events = true,\n    tags = tags,\n  })',
        1,
    )
    rend_text = rend_text.replace(
        '      type = "sprite-button",\n      sprite = sp,\n      style = "red_slot_button",\n      number = sig.display_val,\n      tooltip = tip,',
        '      type = "sprite-button",\n      sprite = sp,\n      style = "red_slot_button",\n      number = sig.display_val,\n      raise_hover_events = true,\n      tooltip = tip,',
        1,
    )
    rend_text = rend_text.replace(
        '      type = "label",\n      name = M.STATION_STACKS_LABEL_NAME,\n      style = "bold_label",\n      caption = station_stacks.format_caption(station_summary),\n      tooltip = station_stacks.format_tooltip(station_summary),',
        '      type = "label",\n      name = M.STATION_STACKS_LABEL_NAME,\n      style = "bold_label",\n      raise_hover_events = true,\n      caption = station_stacks.format_caption(station_summary),\n      tooltip = station_stacks.format_tooltip(station_summary),',
        1,
    )
    rend_path.write_text(rend_text, encoding="utf-8")
    entries.append({"name": "fewer-clicks", "enabled": True})

    entries.append({"name": HARNESS_MOD, "enabled": True})
    (mods_dir / "mod-list.json").write_text(json.dumps({"mods": entries}, indent=2) + "\n", encoding="utf-8")
    return mods_dir


def setup_nillus_mods(run_dir: Path, paths: dict[str, str]) -> Path:
    """Create mods directory mirroring the nillus profile (without smoke harness)."""
    mods_dir = run_dir / "mods"
    mods_dir.mkdir(parents=True, exist_ok=True)
    prof_ml = Path(paths["FACTORIO_PROFILES_DIR"]) / "nillus" / "mods" / "mod-list.json"
    raw = json.loads(prof_ml.read_text(encoding="utf-8"))
    entries: list[dict[str, Any]] = []
    seen: set[str] = set()
    ws_fc = Path(paths["MODS_WORKSPACE_DIR"]) / "fewer-clicks"
    (mods_dir / "fewer-clicks").symlink_to(ws_fc.resolve())

    for e in raw.get("mods", []):
        m = e.get("name", "")
        if m in ("fc-save-inspector", HARNESS_MOD, "workspace-smoke-harness", "workspace-test-harness", "workspace-test-config", "workspace-config-bump"):
            continue
        seen.add(m)
        if m == "fewer-clicks":
            e["enabled"] = True
        elif e.get("enabled") and m and m not in _test_mod.BUILTIN_MODS:
            src = _test_mod.resolve_mod_source(m, paths, "nillus")
            dest = mods_dir / (m if src.is_dir() else src.name)
            if not dest.exists() and not dest.is_symlink():
                dest.symlink_to(src)
        entries.append(e)

    if "fewer-clicks" not in seen:
        entries.append({"name": "fewer-clicks", "enabled": True})
    entries.append({"name": HARNESS_MOD, "enabled": True})
    (mods_dir / "mod-list.json").write_text(json.dumps({"mods": entries}, indent=2) + "\n", encoding="utf-8")
    return mods_dir


def write_x11_driver(path: Path, script_output: Path) -> None:
    """Write the in-session libX11 pointer driver coordinated via script-output files."""
    code = f"""import ctypes, json, time
from pathlib import Path
from PIL import Image

SO = Path({repr(str(script_output))})
CMD_FILE = SO / "x11_cmd.json"
ACK_FILE = SO / "x11_ack.json"
HOV_FILE = SO / "hovered.json"

x11 = ctypes.cdll.LoadLibrary("libX11.so.6")
x11.XOpenDisplay.argtypes = [ctypes.c_char_p]
x11.XOpenDisplay.restype = ctypes.c_void_p
x11.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
x11.XDefaultRootWindow.restype = ctypes.c_ulong
x11.XWarpPointer.argtypes = [
    ctypes.c_void_p, ctypes.c_ulong, ctypes.c_ulong,
    ctypes.c_int, ctypes.c_int, ctypes.c_uint, ctypes.c_uint,
    ctypes.c_int, ctypes.c_int,
]
x11.XFlush.argtypes = [ctypes.c_void_p]

dpy = x11.XOpenDisplay(None)
if not dpy:
    raise RuntimeError("XOpenDisplay failed")
root = x11.XDefaultRootWindow(dpy)

def warp(x, y):
    x11.XWarpPointer(dpy, 0, root, 0, 0, 0, 0, int(x), int(y))
    x11.XFlush(dpy)

def find_rightmost_panel_bbox(probe_name):
    p = SO / probe_name
    for _ in range(60):
        if p.is_file() and p.stat().st_size > 2000:
            break
        time.sleep(0.05)
    if not p.is_file():
        return None
    im = Image.open(p).convert("RGB")
    w, h = im.size
    px = im.load()
    x_margin = 64
    y_margin = 120
    x0, y0, x1, y1 = w, h, -1, -1
    for y in range(y_margin, h - y_margin, 3):
        for x in range(x_margin, w - x_margin, 3):
            r, g, b = px[x, y]
            if r > 38 or g > 38 or b > 38:
                if x < x0: x0 = x
                if y < y0: y0 = y
                if x > x1: x1 = x
                if y > y1: y1 = y
    if x1 < 0:
        return None
    # Scan left from x1 past >=220px (2x UI scale) to find the dark vertical gutter
    gutter_x = x0
    inner_y0 = min(y1, y0 + 16)
    inner_y1 = max(inner_y0, y1 - 16)
    for x in range(x1, max(x0, x1 - 640), -1):
        if x1 - x < 220:
            continue
        lit = 0
        for y in range(inner_y0, inner_y1 + 1, 3):
            r, g, b = px[x, y]
            if r > 38 or g > 38 or b > 38:
                lit += 1
                break
        if lit == 0:
            gutter_x = x + 1
            break
    py0, py1 = y1, y0
    for y in range(y0, y1 + 1, 3):
        for x in range(gutter_x, x1 + 1, 3):
            r, g, b = px[x, y]
            if r > 38 or g > 38 or b > 38:
                if y < py0: py0 = y
                if y > py1: py1 = y
                break
    # Recover panel title bar when a tall window starts above y_margin.
    panel_w = max(1, x1 - gutter_x + 1)
    if py0 <= y_margin + 4:
        best_y = py0
        gap_run = 0
        y = py0 - 1
        while y >= 10:
            lit = 0
            for x in range(gutter_x, x1 + 1, 2):
                r, g, b = px[x, y]
                if r > 12 or g > 12 or b > 12:
                    lit += 1
            if lit * 2 >= panel_w * 0.35:
                best_y = y
                gap_run = 0
            else:
                gap_run += 1
                if gap_run > 6:
                    break
            y -= 1
        py0 = best_y
    return (gutter_x, py0, x1, py1)

def run_sweep(points, match_sp, match_act, match_badge, match_name=None):
    base_seq = 0
    if HOV_FILE.is_file():
        try:
            base_seq = json.loads(HOV_FILE.read_text(encoding="utf-8")).get("seq", 0)
        except Exception:
            pass
    for pt in points:
        warp(pt[0], pt[1])
        for _ in range(3):
            time.sleep(0.025)
            if HOV_FILE.is_file():
                try:
                    h = json.loads(HOV_FILE.read_text(encoding="utf-8"))
                except Exception:
                    continue
                if h.get("seq", 0) <= base_seq:
                    continue
                sp_ok = (not match_sp) or (h.get("sprite") == match_sp)
                ac_ok = (not match_act) or (h.get("action") == match_act)
                bg_ok = (match_badge is None) or (bool(h.get("has_badge")) == bool(match_badge))
                nm_ok = (not match_name) or (h.get("name") == match_name)
                if sp_ok and ac_ok and bg_ok and nm_ok:
                    return {{"x": pt[0], "y": pt[1], "hovered": h}}
    return None

last_id = 0
deadline = time.time() + 240.0
while time.time() < deadline:
    if CMD_FILE.is_file():
        try:
            cmd = json.loads(CMD_FILE.read_text(encoding="utf-8"))
        except Exception:
            time.sleep(0.025)
            continue
        cid = cmd.get("id", 0)
        if cid != last_id:
            last_id = cid
            act = cmd.get("action")
            if act == "quit":
                ACK_FILE.write_text(json.dumps({{"id": cid, "ok": True}}), encoding="utf-8")
                break
            elif act == "park":
                warp(4, 4)
                ACK_FILE.write_text(json.dumps({{"id": cid, "ok": True}}), encoding="utf-8")
            elif act in ("sweep", "panel_sweep"):
                if act == "panel_sweep":
                    pb = find_rightmost_panel_bbox(cmd.get("probe", "_panel_probe.png"))
                    pts = []
                    if pb:
                        px0, py0, px1, py1 = pb
                        y_start = py0 + int(cmd.get("y_offset", 88))
                        y_end = min(py1 - 24, py0 + int(cmd.get("y_max", 600)))
                        x_max_off = cmd.get("x_max_offset")
                        x_end = min(px1 - 20, px0 + int(x_max_off)) if x_max_off else (px1 - 20)
                        step = int(cmd.get("step", 50))
                        for y in range(y_start, y_end + 1, step):
                            for x in range(px0 + 36, x_end + 1, step):
                                pts.append((x, y))
                else:
                    pb = None
                    pts = cmd.get("points", [])
                matched = run_sweep(pts, cmd.get("match_sprite"), cmd.get("match_action"), cmd.get("match_badge"), cmd.get("match_name"))
                ACK_FILE.write_text(json.dumps({{"id": cid, "ok": matched is not None, "panel_bbox": pb, "matched": matched}}), encoding="utf-8")
                with open(SO / "sweep_log.jsonl", "a", encoding="utf-8") as lf:
                    lf.write(json.dumps({{"id": cid, "act": act, "panel_bbox": pb, "match_sprite": cmd.get("match_sprite"), "match_action": cmd.get("match_action"), "match_name": cmd.get("match_name"), "matched": matched}}) + "\\n")
    time.sleep(0.025)
"""
    path.write_text(code, encoding="utf-8")


def write_vanilla_harness(harness_dir: Path) -> str:
    """Create the temporary Factorio harness mod that stages the dense factory & Cybersyn 2 station."""
    harness_dir.mkdir(parents=True, exist_ok=True)
    info = {
        "name": HARNESS_MOD,
        "version": "0.1.0",
        "title": "Fewer Clicks Screenshot Harness",
        "author": "local",
        "factorio_version": "2.1",
        "dependencies": ["base", "quality", "space-age", "0-things", "cybersyn2", "fewer-clicks"],
    }
    (harness_dir / "info.json").write_text(json.dumps(info, indent=2) + "\n", encoding="utf-8")
    scen = write_empty_scenario(harness_dir, "stage")

    control_lua = r"""
local W, H = 4096, 1600
local PARK_POS = { x = 0, y = 400 }

local function find_mod_elements(root, pred, out)
  out = out or {}
  if not (root and root.valid) then return out end
  local tags = root.tags
  if tags and tags.mod == "fewer-clicks" and (not pred or pred(root, tags)) then
    out[#out + 1] = root
  end
  for _, ch in ipairs(root.children) do
    find_mod_elements(ch, pred, out)
  end
  return out
end

local function has_badge_child(el)
  if not (el and el.valid) then return false end
  for _, ch in ipairs(el.children) do
    if ch.valid then
      if ch.type == "sprite" then
        return true
      end
      if has_badge_child(ch) then
        return true
      end
    end
  end
  return false
end

local function find_by_name(root, name)
  if not (root and root.valid) then return nil end
  if root.name == name then return root end
  for _, ch in ipairs(root.children) do
    local hit = find_by_name(ch, name)
    if hit then return hit end
  end
  return nil
end

local function wire_ent(a, b, color, cid_a, cid_b)
  local red = defines.wire_connector_id.circuit_red
  local green = defines.wire_connector_id.circuit_green
  local id_a = cid_a or (color == "green" and green or red)
  local id_b = cid_b or (color == "green" and green or red)
  local ca = a and a.valid and a.get_wire_connector(id_a, true)
  local cb = b and b.valid and b.get_wire_connector(id_b, true)
  if ca and cb then
    ca.connect_to(cb, false)
  end
end

local function fill_belt_mixed(belt, items_a, items_b)
  if not (belt and belt.valid) then return end
  local positions = { 0.08, 0.33, 0.58, 0.83 }
  for li = 1, 2 do
    local line = belt.get_transport_line(li)
    local pool = (li == 1) and items_a or (items_b or items_a)
    if line and line.valid and pool and #pool > 0 then
      for idx, pos in ipairs(positions) do
        local nm = pool[((idx - 1) % #pool) + 1]
        if nm and prototypes.item[nm] then
          pcall(function() line.insert_at(pos, { name = nm, count = 1 }) end)
        end
      end
    end
  end
end

local function place_belt_run(surface, x0, y0, dx, dy, len, dir, belt_name, items_a, items_b)
  belt_name = belt_name or "express-transport-belt"
  local list_a = (type(items_a) == "table") and items_a or (items_a and { items_a } or nil)
  local list_b = (type(items_b) == "table") and items_b or (items_b and { items_b } or list_a)
  local belts = {}
  for i = 0, len - 1 do
    local e = surface.create_entity({
      name = belt_name,
      position = { x0 + dx * i, y0 + dy * i },
      direction = dir,
      force = "player",
    })
    if e and e.valid then
      if list_a then
        local rot_a = {}
        local rot_b = {}
        for k = 1, #list_a do rot_a[k] = list_a[((k + i - 1) % #list_a) + 1] end
        for k = 1, #list_b do rot_b[k] = list_b[((k + i - 1) % #list_b) + 1] end
        fill_belt_mixed(e, rot_a, rot_b)
      end
      belts[#belts + 1] = e
    end
  end
  return belts
end

local function place_pipe(surface, x, y, fluid, amt, temp)
  local e = surface.create_entity({ name = "pipe", position = { x, y }, force = "player" })
  if e and fluid and amt then
    e.insert_fluid({ name = fluid, amount = amt, temperature = temp })
  end
  return e
end

local function place_ug_pipe(surface, x, y, dir, fluid, amt, temp)
  local e = surface.create_entity({ name = "pipe-to-ground", position = { x, y }, direction = dir, force = "player" })
  if e and fluid and amt then
    e.insert_fluid({ name = fluid, amount = amt, temperature = temp })
  end
  return e
end

local function place_pipe_line(surface, x0, y0, dx, dy, len, fluid, amt, temp)
  for i = 0, len - 1 do
    place_pipe(surface, x0 + dx * i, y0 + dy * i, fluid, amt, temp)
  end
end

local function place_inf_pipe(surface, x, y, fluid, temp)
  local e = surface.create_entity({ name = "infinity-pipe", position = { x, y }, force = "player" })
  if e and e.valid then
    e.set_infinity_pipe_filter({ name = fluid, percentage = 1.0, temperature = temp })
  end
  return e
end

local function place_inf_chest(surface, x, y, item_name, count)
  local e = surface.create_entity({ name = "infinity-chest", position = { x, y }, force = "player" })
  if e and e.valid then
    e.set_infinity_container_filter(1, { name = item_name, count = count or 50, mode = "at-least" })
  end
  return e
end

local function seed_machine(ent, recipe_name, mod_name, mod_count)
  if not (ent and ent.valid) then return end
  if recipe_name and ent.type == "assembling-machine" then
    assert(prototypes.recipe[recipe_name], "Missing recipe prototype: " .. tostring(recipe_name))
    ent.set_recipe(recipe_name)
  end
  if mod_name and prototypes.item[mod_name] then
    local inv = ent.get_module_inventory()
    if inv and inv.valid then
      inv.insert({ name = mod_name, count = mod_count or 2 })
    end
  end
end

local function topup_machine(ent)
  if not (ent and ent.valid) then return end
  local ok, rec = pcall(function() return ent.get_recipe() end)
  if not (ok and rec) then return end
  local inv = ent.get_inventory(defines.inventory.crafter_input)
  for _, ing in ipairs(rec.ingredients) do
    if ing.type == "item" and inv and inv.valid then
      if inv.get_item_count(ing.name) < ing.amount * 4 then
        pcall(function() inv.insert({ name = ing.name, count = ing.amount * 6 }) end)
      end
    elseif ing.type == "fluid" then
      pcall(function()
        local temp = (ing.name == "steam") and 500 or nil
        ent.insert_fluid({ name = ing.name, amount = math.max(50, ing.amount * 4), temperature = temp })
      end)
    end
  end
end

local function pave_pad(surface, x0, y0, x1, y1)
  local tiles = {}
  for x = x0, x1 do
    for y = y0, y1 do
      local border = (x == x0 or x == x1 or y == y0 or y == y1)
      tiles[#tiles + 1] = { name = border and "hazard-concrete-left" or "refined-concrete", position = { x, y } }
    end
  end
  surface.set_tiles(tiles)
end

local function add_remote_power(surface, eei_pos, pole_positions, sub_positions)
  local eei = surface.create_entity({ name = "electric-energy-interface", position = eei_pos, force = "player" })
  if eei then
    eei.power_production = 200000000
    eei.electric_buffer_size = 200000000
  end
  for _, pp in ipairs(pole_positions) do
    surface.create_entity({ name = "big-electric-pole", position = pp, force = "player" })
  end
  for _, sp in ipairs(sub_positions) do
    surface.create_entity({ name = "substation", position = sp, force = "player" })
  end
end

local function commit_input(p, action, bucket, text)
  local els = find_mod_elements(p.gui.relative["fewer_clicks_panel"], function(_, t)
    return t.action == action and (not bucket or t.bucket == bucket)
  end)
  local el = els[1]
  if not el then
    log("WARN: missing input " .. tostring(action) .. " bucket=" .. tostring(bucket))
    return false
  end
  el.text = text
  remote.call("fc-shot-bridge", "confirm", p.index, el)
  return true
end

local function click_el(p, el, button, shift, control, alt)
  if not (el and el.valid) then return false end
  remote.call("fc-shot-bridge", "click", p.index, el, button or defines.mouse_button_type.left, shift == true, control == true, alt == true)
  return true
end

local function pin_chip(p, action, bucket, index, slot_btn)
  local els = find_mod_elements(p.gui.relative["fewer_clicks_panel"], function(_, t)
    return t.action == action and t.index == index and (not bucket or t.bucket == bucket)
  end)
  if els[1] then
    click_el(p, els[1], slot_btn or defines.mouse_button_type.left, true, false, false)
  end
end

local function lock_chip(p, action, bucket, index)
  local els = find_mod_elements(p.gui.relative["fewer_clicks_panel"], function(_, t)
    return t.action == action and t.index == index and (not bucket or t.bucket == bucket)
  end)
  if els[1] then
    click_el(p, els[1], defines.mouse_button_type.left, false, true, false)
  end
end

local function build_hero_factory(s)
  local refs = { machines = {} }

  -- Pure black out-of-map patch for clean GUI isolation screenshots (wide enough for 4096x1600).
  local black = {}
  for x = -100, 100 do
    for y = 320, 480 do
      black[#black + 1] = { name = "out-of-map", position = { x, y } }
    end
  end
  s.set_tiles(black)

  -- =========================================================================
  -- REGION A (0, 0): Working Coal Liquefaction + Heavy/Light Cracking (Pump)
  -- =========================================================================
  pave_pad(s, -16, -16, 14, 14)
  add_remote_power(s, { -24, -24 }, { { -24, -20 }, { -16, -12 } }, { { -8, -8 }, { 10, -8 }, { 10, 6 }, { -8, 6 } })

  -- Coal liquefaction refinery facing south (inputs north, outputs south)
  local ref = s.create_entity({ name = "oil-refinery", position = { 0.5, -6.5 }, direction = defines.direction.south, force = "player" })
  seed_machine(ref, "coal-liquefaction", "productivity-module-2", 3)
  refs.machines[#refs.machines + 1] = ref

  -- Coal supply belt feeding refinery from far off-frame west (x=-19.5)
  place_inf_chest(s, -20.5, -6.5, "coal", 100)
  s.create_entity({ name = "fast-inserter", position = { -19.5, -6.5 }, direction = defines.direction.west, force = "player" })
  place_belt_run(s, -18.5, -6.5, 1, 0, 16, defines.direction.east, "fast-transport-belt", "coal")
  s.create_entity({ name = "fast-inserter", position = { -2.5, -6.5 }, direction = defines.direction.west, force = "player" })

  -- Steam (500C) from far off-frame north (y=-18.5) into oil-refinery north input 2 (-0.5, -8.5)
  place_inf_pipe(s, -0.5, -18.5, "steam", 500)
  place_pipe_line(s, -0.5, -17.5, 0, 1, 9, "steam", 100, 500)

  local t_petro = s.create_entity({ name = "storage-tank", position = { -3.5, -1.5 }, direction = defines.direction.north, force = "player" })
  local t_light = s.create_entity({ name = "storage-tank", position = {  1.5, -1.5 }, direction = defines.direction.north, force = "player" })
  local t_heavy = s.create_entity({ name = "storage-tank", position = {  5.5, -1.5 }, direction = defines.direction.north, force = "player" })
  if t_petro then t_petro.insert_fluid({ name = "petroleum-gas", amount = 22400 }) end
  if t_light then t_light.insert_fluid({ name = "light-oil", amount = 14800 }) end
  if t_heavy then t_heavy.insert_fluid({ name = "heavy-oil", amount = 21200 }) end
  refs.tanks = { { t = t_petro, f = "petroleum-gas" }, { t = t_light, f = "light-oil" }, { t = t_heavy, f = "heavy-oil" } }

  -- Strictly separated refinery outputs at y=-3.5 (1 full empty tile gap between every fluid!)
  place_pipe_line(s, -4.5, -3.5, 1, 0, 4, "petroleum-gas", 100) -- x=-4.5..-1.5 -> t_petro N (-4.5,-2.5)
  place_pipe(s,       0.5, -3.5, "light-oil", 100)              -- x=0.5        -> t_light N ( 0.5,-2.5)
  place_pipe_line(s,  2.5, -3.5, 1, 0, 3, "heavy-oil", 100)     -- x=2.5..4.5   -> t_heavy N ( 4.5,-2.5)

  -- Heavy-oil feedback loop from t_heavy east port (6.5, -0.5) back to refinery input (1.5, -9.5)
  place_pipe_line(s, 7.5, -0.5, 0, -1, 10, "heavy-oil", 100)
  place_pipe_line(s, 1.5, -9.5, 1,  0,  6, "heavy-oil", 100)

  -- Focused cracking PUMP directly below t_heavy south port (6.5, -0.5)
  local pump_heavy = s.create_entity({ name = "pump", position = { 6.5, 1.0 }, direction = defines.direction.south, force = "player" })
  refs.pump = pump_heavy
  pump_heavy.set_fluid_filter(1, "heavy-oil")
  local pcb_h = pump_heavy.get_or_create_control_behavior()
  pcb_h.circuit_enable_disable = true
  pcb_h.circuit_condition = {
    first_signal = { type = "fluid", name = "heavy-oil", quality = "normal" },
    comparator = ">",
    constant = 20000,
  }
  place_pipe(s, 6.5, 2.5, "heavy-oil", 100)

  local cp_hc1 = s.create_entity({ name = "chemical-plant", position = { 5.5, 4.5 }, direction = defines.direction.north, force = "player" })
  seed_machine(cp_hc1, "heavy-oil-cracking", "productivity-module-2", 3)
  refs.machines[#refs.machines + 1] = cp_hc1
  place_pipe(s, 4.5, 2.5, "water", 100)

  local pump_light = s.create_entity({ name = "pump", position = { 2.5, 1.0 }, direction = defines.direction.south, force = "player" })
  pump_light.set_fluid_filter(1, "light-oil")
  local pcb_l = pump_light.get_or_create_control_behavior()
  pcb_l.circuit_enable_disable = true
  pcb_l.circuit_condition = {
    first_signal = { type = "fluid", name = "light-oil", quality = "normal" },
    comparator = ">",
    constant = 20000,
  }
  place_pipe(s, 2.5, 2.5, "light-oil", 100)
  local cp_lc1 = s.create_entity({ name = "chemical-plant", position = { 1.5, 4.5 }, direction = defines.direction.north, force = "player" })
  seed_machine(cp_lc1, "light-oil-cracking", "productivity-module-2", 3)
  refs.machines[#refs.machines + 1] = cp_lc1

  -- Water header from far off-frame west (x=-19.5) feeding both cp_lc1 (0.5, 2.5) and cp_hc1 (4.5, 2.5)
  place_inf_pipe(s, -19.5, 2.5, "water")
  place_pipe_line(s, -18.5, 2.5, 1, 0, 20, "water", 100) -- (-18.5..0.5, 2.5)
  place_ug_pipe(s, 1.5, 2.5, defines.direction.west, "water", 100)
  place_ug_pipe(s, 3.5, 2.5, defines.direction.east, "water", 100)

  -- Light-oil return from cp_hc1 (4.5, 6.5) -> (-0.5, 8.5) -> UG north -> t_light W port (0.5, -2.5)
  place_pipe(s, 4.5, 6.5, "light-oil", 100)
  place_pipe(s, 4.5, 7.5, "light-oil", 100)
  place_pipe(s, 4.5, 8.5, "light-oil", 100)
  place_pipe_line(s, 3.5, 8.5, -1, 0, 5, "light-oil", 100) -- (-0.5..3.5, 8.5)
  place_ug_pipe(s, -0.5, 7.5, defines.direction.south, "light-oil", 100)
  place_ug_pipe(s, -0.5, -1.5, defines.direction.north, "light-oil", 100)
  place_pipe(s, -0.5, -2.5, "light-oil", 100)

  -- Petroleum-gas return from cp_lc1 (0.5, 6.5) -> (-2.5, 6.5) -> UG north -> t_petro S port (-2.5, -0.5)
  place_pipe(s, 0.5, 6.5, "petroleum-gas", 100)
  place_pipe(s, -0.5, 6.5, "petroleum-gas", 100)
  place_pipe(s, -1.5, 6.5, "petroleum-gas", 100)
  place_pipe(s, -2.5, 6.5, "petroleum-gas", 100)
  place_ug_pipe(s, -2.5, 5.5, defines.direction.south, "petroleum-gas", 100)
  place_ug_pipe(s, -2.5, 0.5, defines.direction.north, "petroleum-gas", 100)

  wire_ent(t_petro, t_light, "red")
  wire_ent(t_light, t_heavy, "red")
  wire_ent(t_heavy, pump_heavy, "red")
  wire_ent(t_light, pump_light, "red")
  wire_ent(t_petro, pump_heavy, "green")

  -- =========================================================================
  -- REGION B1 (120, 0): Fulgora Scrap Sorting Pre-Connect (Splitter)
  --   [working recyclers -> live mixed scrap belt] [1 EMPTY TILE] [splitter]
  --   top output -> 100% CONNECTED -> holmium-solution -> holmium-plate foundry
  --   bottom output -> main scrap continuation line
  -- =========================================================================
  pave_pad(s, 106, -13, 136, 10)
  add_remote_power(s, { 94, -22 }, { { 96, -14 }, { 104, -6 } }, { { 112, -8 }, { 128, -8 }, { 128, 6 }, { 112, 6 } })

  local scrap_a = { "holmium-ore", "solid-fuel", "processing-unit", "steel-plate", "iron-gear-wheel", "stone" }
  local scrap_b = { "ice", "low-density-structure", "battery", "concrete", "copper-cable", "holmium-ore" }

  -- Scrap source FAR off-frame west (x=100.5) feeding real scrap belt to working recyclers
  place_inf_chest(s, 100.5, -0.5, "scrap", 100)
  s.create_entity({ name = "fast-inserter", position = { 101.5, -0.5 }, direction = defines.direction.west, force = "player" })
  place_belt_run(s, 102.5, -0.5, 1, 0, 6, defines.direction.east, "express-transport-belt", "scrap")
  place_belt_run(s, 108.5, -1.5, 0, 1, 4, defines.direction.south, "express-transport-belt", "scrap")
  local rec_s2 = s.create_entity({ name = "recycler", position = { 112.0, -1.0 }, direction = defines.direction.east, force = "player" })
  local rec_s1 = s.create_entity({ name = "recycler", position = { 112.0,  1.0 }, direction = defines.direction.east, force = "player" })
  seed_machine(rec_s1, nil, "quality-module-2", 4)
  seed_machine(rec_s2, nil, "quality-module-2", 4)
  if rec_s1 and rec_s1.valid then rec_s1.get_inventory(defines.inventory.crafter_input).insert({ name = "scrap", count = 20 }) end
  if rec_s2 and rec_s2.valid then rec_s2.get_inventory(defines.inventory.crafter_input).insert({ name = "scrap", count = 20 }) end
  s.create_entity({ name = "bulk-inserter", position = { 109.5, -1.5 }, direction = defines.direction.west, force = "player" })
  s.create_entity({ name = "bulk-inserter", position = { 109.5,  0.5 }, direction = defines.direction.west, force = "player" })
  refs.machines[#refs.machines + 1] = rec_s1
  refs.machines[#refs.machines + 1] = rec_s2

  -- Live mixed scrap belt running EAST from x=114.5 to x=117.5 (stops at tile 117)
  place_belt_run(s, 114.5, 0.5, 1, 0, 4, defines.direction.east, "express-transport-belt", scrap_a, scrap_b)
  place_belt_run(s, 114.5, -1.5, 1, 0, 2, defines.direction.east, "express-transport-belt", scrap_b, scrap_a)
  place_belt_run(s, 115.5, -0.5, 0, 1, 1, defines.direction.south, "express-transport-belt", scrap_b, scrap_a)

  -- Verify TILE 118 is COMPLETELY EMPTY concrete (the 1-tile pre-connect gap!)
  local gap_count = s.count_entities_filtered({
    area = { { 118.1, -0.4 }, { 118.9, 2.4 } },
    type = { "transport-belt", "underground-belt", "splitter" },
  })
  assert(gap_count == 0, "Expected 1-tile empty gap before splitter, found " .. tostring(gap_count))

  -- Focused UNCONFIGURED express-splitter at (119.5, 1.0) facing EAST (occupies x=119, y=0..1)
  local sp1 = s.create_entity({ name = "express-splitter", position = { 119.5, 1.0 }, direction = defines.direction.east, force = "player" })
  refs.splitter = sp1

  -- Top output belt (100% CONNECTED straight to holmium-solution inserter!)
  place_belt_run(s, 120.5, 0.5, 1, 0, 3, defines.direction.east, "express-transport-belt")
  local hol_ins = s.create_entity({ name = "fast-inserter", position = { 122.5, -0.5 }, direction = defines.direction.south, force = "player" })
  refs.hol_ins = hol_ins

  -- Holmium-solution chemical plant (3x3, south) RIGHT NEXT to splitter at (123.5, -2.5)
  local cp_hol = s.create_entity({ name = "chemical-plant", position = { 123.5, -2.5 }, direction = defines.direction.south, force = "player" })
  seed_machine(cp_hol, "holmium-solution", "productivity-module-2", 3)
  refs.cp_hol = cp_hol
  refs.machines[#refs.machines + 1] = cp_hol

  -- Stone supply from real steel chest
  local stone_ch = s.create_entity({ name = "steel-chest", position = { 120.5, -2.5 }, force = "player" })
  stone_ch.get_inventory(defines.inventory.chest).insert({ name = "stone", count = 200 })
  s.create_entity({ name = "fast-inserter", position = { 121.5, -2.5 }, direction = defines.direction.west, force = "player" })

  -- Working ice-melting chemical plant (3x3, north) at (127.5, -2.5) piping water directly into cp_hol south input (124.5, -1.5)
  local cp_ice = s.create_entity({ name = "chemical-plant", position = { 127.5, -2.5 }, direction = defines.direction.north, force = "player" })
  seed_machine(cp_ice, "ice-melting", "speed-module-2", 2)
  refs.machines[#refs.machines + 1] = cp_ice
  local ice_ch = s.create_entity({ name = "steel-chest", position = { 130.5, -2.5 }, force = "player" })
  ice_ch.get_inventory(defines.inventory.chest).insert({ name = "ice", count = 200 })
  s.create_entity({ name = "fast-inserter", position = { 129.5, -2.5 }, direction = defines.direction.east, force = "player" })
  place_pipe_line(s, 124.5, -0.5, 1, 0, 3, "water", 100) -- (124.5..126.5, -0.5) connects cp_ice S (126.5,-1.5) -> cp_hol S water input (124.5,-1.5)!

  -- Holmium-solution north output (124.5, -3.5) -> straight into working Foundry casting holmium-plate (125.5, -7.5)
  local fnd = s.create_entity({ name = "foundry", position = { 125.5, -7.5 }, direction = defines.direction.north, force = "player" })
  seed_machine(fnd, "holmium-plate", "productivity-module-2", 4)
  refs.machines[#refs.machines + 1] = fnd
  place_pipe(s, 124.5, -4.5, "holmium-solution", 100)
  s.create_entity({ name = "fast-inserter", position = { 128.5, -7.5 }, direction = defines.direction.west, force = "player" })
  local hol_out_ch = s.create_entity({ name = "steel-chest", position = { 129.5, -7.5 }, force = "player" })
  hol_out_ch.get_inventory(defines.inventory.chest).insert({ name = "holmium-plate", count = 80 })

  -- Bottom output belt from splitter (main scrap continuation bus)
  place_belt_run(s, 120.5, 1.5, 1, 0, 11, defines.direction.east, "express-transport-belt")

  -- =========================================================================
  -- REGION B2 (120, 45): Classic Deadlock-Free Kovarex + Fuel Cell (Inserter)
  -- =========================================================================
  pave_pad(s, 104, 26, 136, 58)
  add_remote_power(s, { 94, 22 }, { { 96, 30 }, { 104, 34 } }, { { 112, 34 }, { 130, 34 }, { 112, 50 }, { 130, 50 } })

  -- Pure U-238 input belt from far off-frame west (x=103.5) along y=40.5
  place_inf_chest(s, 102.5, 40.5, "uranium-238", 200)
  s.create_entity({ name = "fast-inserter", position = { 103.5, 40.5 }, direction = defines.direction.west, force = "player" })
  place_belt_run(s, 104.5, 40.5, 1, 0, 24, defines.direction.east, "express-transport-belt", "uranium-238")

  -- Pure uranium-ore belt from far off-frame west feeding uranium-processing centrifuge (north row)
  place_inf_chest(s, 102.5, 37.5, "uranium-ore", 200)
  s.create_entity({ name = "fast-inserter", position = { 103.5, 37.5 }, direction = defines.direction.west, force = "player" })
  place_belt_run(s, 104.5, 37.5, 1, 0, 8, defines.direction.east, "express-transport-belt", "uranium-ore")
  s.create_entity({ name = "fast-inserter", position = { 112.5, 37.5 }, direction = defines.direction.west, force = "player" })
  local cent_proc = s.create_entity({ name = "centrifuge", position = { 114.5, 37.5 }, force = "player" })
  seed_machine(cent_proc, "uranium-processing", "productivity-module-2", 2)
  refs.machines[#refs.machines + 1] = cent_proc
  local proc_u238 = s.create_entity({ name = "fast-inserter", position = { 114.5, 39.5 }, direction = defines.direction.north, force = "player" })
  proc_u238.use_filters = true
  proc_u238.set_filter(1, { name = "uranium-238", quality = "normal", comparator = "=" })

  -- Two Kovarex centrifuges (3x3) at (118.5, 43.5) and (122.5, 43.5)
  local cent1 = s.create_entity({ name = "centrifuge", position = { 118.5, 43.5 }, force = "player" })
  local cent2 = s.create_entity({ name = "centrifuge", position = { 122.5, 43.5 }, force = "player" })
  for _, c in ipairs({ cent1, cent2 }) do
    seed_machine(c, "kovarex-enrichment-process", "speed-module-2", 2)
    c.get_inventory(defines.inventory.crafter_input).insert({ name = "uranium-235", count = 80 })
    c.get_inventory(defines.inventory.crafter_input).insert({ name = "uranium-238", count = 20 })
    refs.machines[#refs.machines + 1] = c
  end

  -- U-238 input & filtered U-238 byproduct return onto north belt (y=40.5)
  s.create_entity({ name = "fast-inserter", position = { 117.5, 41.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 121.5, 41.5 }, direction = defines.direction.north, force = "player" })
  for _, rx in ipairs({ 119.5, 123.5 }) do
    local ret_u238 = s.create_entity({ name = "fast-inserter", position = { rx, 41.5 }, direction = defines.direction.south, force = "player" })
    ret_u238.use_filters = true
    ret_u238.set_filter(1, { name = "uranium-238", quality = "normal", comparator = "=" })
  end

  -- Catalyst buffer chest & pure U-235 return loop on cent1
  local cat_ch = s.create_entity({ name = "steel-chest", position = { 117.5, 46.5 }, force = "player" })
  cat_ch.get_inventory(defines.inventory.chest).insert({ name = "uranium-235", count = 60 })
  local cat_in = s.create_entity({ name = "bulk-inserter", position = { 117.5, 45.5 }, direction = defines.direction.north, force = "player" })
  cat_in.use_filters = true
  cat_in.set_filter(1, { name = "uranium-235", quality = "normal", comparator = "=" })
  s.create_entity({ name = "fast-inserter", position = { 116.5, 46.5 }, direction = defines.direction.east, force = "player" })
  place_belt_run(s, 115.5, 46.5, 0, -1, 3, defines.direction.north, "express-transport-belt", "uranium-235")
  place_belt_run(s, 115.5, 43.5, 1,  0, 1, defines.direction.east,  "express-transport-belt", "uranium-235")
  s.create_entity({ name = "fast-inserter", position = { 116.5, 43.5 }, direction = defines.direction.west, force = "player" })

  -- Surplus pure U-235 export belt along y=46.5 leading straight to uranium-fuel-cell assembler
  place_belt_run(s, 119.5, 46.5, 1, 0, 7, defines.direction.east, "express-transport-belt", "uranium-235")

  -- FOCUSED SURPLUS EXPORT bulk-inserter: filter=uranium-235, circuit U-235 > 40 wired red to cat_ch
  local kov_out = s.create_entity({ name = "bulk-inserter", position = { 119.5, 45.5 }, direction = defines.direction.north, force = "player" })
  refs.inserter = kov_out
  kov_out.use_filters = true
  kov_out.set_filter(1, { name = "uranium-235", quality = "normal", comparator = "=" })
  local kcb = kov_out.get_or_create_control_behavior()
  kcb.circuit_enable_disable = true
  kcb.circuit_condition = {
    first_signal = { type = "item", name = "uranium-235", quality = "normal" },
    comparator = ">",
    constant = 40,
  }
  wire_ent(cat_ch, kov_out, "red")

  -- cent2 filtered U-235 export onto y=46.5 + re-feed from pure U-235 belt
  local c2_out = s.create_entity({ name = "fast-inserter", position = { 121.5, 45.5 }, direction = defines.direction.north, force = "player" })
  c2_out.use_filters = true
  c2_out.set_filter(1, { name = "uranium-235", quality = "normal", comparator = "=" })
  s.create_entity({ name = "fast-inserter", position = { 122.5, 45.5 }, direction = defines.direction.south, force = "player" })

  -- Working uranium-fuel-cell usage assembler fed by surplus U-235 (south), U-238 (north), iron-plate (south)
  local asm_fc = s.create_entity({ name = "assembling-machine-3", position = { 126.5, 43.5 }, force = "player" })
  seed_machine(asm_fc, "uranium-fuel-cell", "productivity-module-2", 4)
  refs.machines[#refs.machines + 1] = asm_fc
  s.create_entity({ name = "fast-inserter", position = { 125.5, 41.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 125.5, 45.5 }, direction = defines.direction.south, force = "player" })
  local fe_ch = s.create_entity({ name = "steel-chest", position = { 123.5, 47.5 }, force = "player" })
  fe_ch.get_inventory(defines.inventory.chest).insert({ name = "iron-plate", count = 400 })
  s.create_entity({ name = "fast-inserter", position = { 124.5, 47.5 }, direction = defines.direction.west, force = "player" })
  place_belt_run(s, 125.5, 47.5, 1, 0, 4, defines.direction.east, "express-transport-belt", "iron-plate")
  s.create_entity({ name = "long-handed-inserter", position = { 127.5, 45.5 }, direction = defines.direction.south, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 128.5, 43.5 }, direction = defines.direction.west, force = "player" })
  local fc_out = s.create_entity({ name = "passive-provider-chest", position = { 129.5, 43.5 }, force = "player" })
  fc_out.get_inventory(defines.inventory.chest).insert({ name = "uranium-fuel-cell", count = 40 })

  -- Working nuclear-fuel centrifuge (north-east) enriching the nuclear block
  local cent_nf = s.create_entity({ name = "centrifuge", position = { 126.5, 37.5 }, force = "player" })
  seed_machine(cent_nf, "nuclear-fuel", "speed-module-2", 2)
  refs.machines[#refs.machines + 1] = cent_nf
  local rf_ch = s.create_entity({ name = "steel-chest", position = { 123.5, 37.5 }, force = "player" })
  rf_ch.get_inventory(defines.inventory.chest).insert({ name = "rocket-fuel", count = 40 })
  s.create_entity({ name = "fast-inserter", position = { 124.5, 37.5 }, direction = defines.direction.west, force = "player" })
  local u235_nf_ch = s.create_entity({ name = "steel-chest", position = { 126.5, 34.5 }, force = "player" })
  u235_nf_ch.get_inventory(defines.inventory.chest).insert({ name = "uranium-235", count = 40 })
  s.create_entity({ name = "fast-inserter", position = { 126.5, 35.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 128.5, 37.5 }, direction = defines.direction.west, force = "player" })
  local nf_out = s.create_entity({ name = "passive-provider-chest", position = { 129.5, 37.5 }, force = "player" })
  nf_out.get_inventory(defines.inventory.chest).insert({ name = "nuclear-fuel", count = 20 })

  -- =========================================================================
  -- REGION C (240, 0): Space Age Shared Bot Mall Chest (2 EM-plants -> 1 chest)
  -- =========================================================================
  pave_pad(s, 224, -12, 256, 14)
  add_remote_power(s, { 215, -22 }, { { 220, -14 }, { 228, -8 } }, { { 234, -7 }, { 246, -7 }, { 234, 8 }, { 246, 8 } })
  local robo = s.create_entity({ name = "roboport", position = { 240, -6 }, force = "player" })
  if robo and robo.valid then
    local inv = robo.get_inventory(defines.inventory.roboport_robot)
    if inv then inv.insert({ name = "logistic-robot", count = 40 }) end
  end

  local req_chest = s.create_entity({ name = "requester-chest", position = { 240.5, 1.5 }, force = "player" })
  refs.req_chest = req_chest
  local rc_secs = req_chest.get_logistic_sections()
  local rc_sec = rc_secs and rc_secs.sections and rc_secs.sections[1] or (rc_secs and rc_secs.add_section())
  if rc_sec then
    rc_sec.set_slot(1, { value = { type = "item", name = "speed-module", quality = "normal", comparator = "=" }, min = 9 })
    rc_sec.set_slot(2, { value = { type = "item", name = "advanced-circuit", quality = "normal", comparator = "=" }, min = 9 })
    rc_sec.set_slot(3, { value = { type = "item", name = "processing-unit", quality = "normal", comparator = "=" }, min = 9 })
  end

  local em_left = s.create_entity({ name = "electromagnetic-plant", position = { 237, 1 }, force = "player" })
  seed_machine(em_left, "speed-module-2", "speed-module-2", 4)
  refs.machines[#refs.machines + 1] = em_left
  s.create_entity({ name = "fast-inserter", position = { 239.5, 1.5 }, direction = defines.direction.east, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 234.5, 1.5 }, direction = defines.direction.east, force = "player" })
  local p_left = s.create_entity({ name = "passive-provider-chest", position = { 233.5, 1.5 }, force = "player" })
  p_left.get_inventory(defines.inventory.chest).insert({ name = "speed-module-2", count = 20 })

  local em_right = s.create_entity({ name = "electromagnetic-plant", position = { 244, 1 }, force = "player" })
  seed_machine(em_right, "productivity-module-2", "speed-module-2", 4)
  refs.machines[#refs.machines + 1] = em_right
  s.create_entity({ name = "fast-inserter", position = { 241.5, 1.5 }, direction = defines.direction.west, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 246.5, 1.5 }, direction = defines.direction.west, force = "player" })
  local p_right = s.create_entity({ name = "passive-provider-chest", position = { 247.5, 1.5 }, force = "player" })
  p_right.get_inventory(defines.inventory.chest).insert({ name = "productivity-module-2", count = 20 })

  local req_chest2 = s.create_entity({ name = "requester-chest", position = { 240.5, 5.5 }, force = "player" })
  local rc2_secs = req_chest2.get_logistic_sections()
  local rc2_sec = rc2_secs and rc2_secs.sections and rc2_secs.sections[1] or (rc2_secs and rc2_secs.add_section())
  if rc2_sec then
    rc2_sec.set_slot(1, { value = { type = "item", name = "quality-module", quality = "normal", comparator = "=" }, min = 9 })
    rc2_sec.set_slot(2, { value = { type = "item", name = "efficiency-module", quality = "normal", comparator = "=" }, min = 9 })
    rc2_sec.set_slot(3, { value = { type = "item", name = "advanced-circuit", quality = "normal", comparator = "=" }, min = 18 })
    rc2_sec.set_slot(4, { value = { type = "item", name = "processing-unit", quality = "normal", comparator = "=" }, min = 18 })
  end
  local em_l2 = s.create_entity({ name = "electromagnetic-plant", position = { 237, 5 }, force = "player" })
  local em_r2 = s.create_entity({ name = "electromagnetic-plant", position = { 244, 5 }, force = "player" })
  seed_machine(em_l2, "quality-module-2", "speed-module-2", 4)
  seed_machine(em_r2, "efficiency-module-2", "speed-module-2", 4)
  refs.machines[#refs.machines + 1] = em_l2
  refs.machines[#refs.machines + 1] = em_r2
  s.create_entity({ name = "fast-inserter", position = { 239.5, 5.5 }, direction = defines.direction.east, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 241.5, 5.5 }, direction = defines.direction.west, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 234.5, 5.5 }, direction = defines.direction.east, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { 246.5, 5.5 }, direction = defines.direction.west, force = "player" })
  local p_l2 = s.create_entity({ name = "passive-provider-chest", position = { 233.5, 5.5 }, force = "player" })
  local p_r2 = s.create_entity({ name = "passive-provider-chest", position = { 247.5, 5.5 }, force = "player" })
  p_l2.get_inventory(defines.inventory.chest).insert({ name = "quality-module-2", count = 15 })
  p_r2.get_inventory(defines.inventory.chest).insert({ name = "efficiency-module-2", count = 15 })

  -- =========================================================================
  -- REGION D (360, 0): Fully Connected Cybersyn 2 Station (PURE belts!)
  -- =========================================================================
  local st_cx, st_cy = 360, 0
  pave_pad(s, st_cx - 24, st_cy - 10, st_cx + 26, st_cy + 16)
  add_remote_power(s, { st_cx + 26, st_cy + 22 }, { { st_cx + 22, st_cy + 16 } }, { { st_cx + 4, st_cy + 8 }, { st_cx + 18, st_cy + 11 }, { st_cx - 10, st_cy + 8 } })

  for x = st_cx - 22, st_cx + 22, 2 do
    s.create_entity({ name = "straight-rail", position = { x, st_cy }, direction = defines.direction.east, force = "player" })
  end
  local stop = s.create_entity({ name = "train-stop", position = { st_cx + 12, st_cy + 2 }, direction = defines.direction.east, force = "player" })
  stop.backer_name = "Acid & Circuits - Req"
  s.create_entity({ name = "locomotive", position = { st_cx + 8, st_cy }, direction = defines.direction.east, force = "player" })
  s.create_entity({ name = "cargo-wagon", position = { st_cx + 1, st_cy }, direction = defines.direction.east, force = "player" })
  s.create_entity({ name = "fluid-wagon", position = { st_cx - 6, st_cy }, direction = defines.direction.east, force = "player" })

  local cs2_comb = s.create_entity({
    name = "cybersyn2-combinator",
    position = { st_cx + 12, st_cy + 4 },
    direction = defines.direction.east,
    force = "player",
    raise_built = true,
  })
  local st_comb = s.create_entity({ name = "constant-combinator", position = { st_cx + 10.5, st_cy + 4.5 }, force = "player" })
  refs.st_comb = st_comb
  refs.cs2_comb = cs2_comb

  local st_tank = s.create_entity({ name = "storage-tank", position = { st_cx - 5.5, st_cy + 4.5 }, direction = defines.direction.north, force = "player" })
  if st_tank then st_tank.insert_fluid({ name = "sulfuric-acid", amount = 18000 }) end
  s.create_entity({ name = "pump", position = { st_cx - 6.5, st_cy + 2.0 }, direction = defines.direction.south, force = "player" })

  -- 3 wired steel chests: Chest 1 & 2 = PURE green circuits (y=7.5), Chest 3 = PURE red circuits (y=6.5)
  local prev_chest = st_tank
  local chest_specs = {
    { dx = -0.5, item = "electronic-circuit", drop_len = 2 },
    { dx =  1.5, item = "electronic-circuit", drop_len = 2 },
    { dx =  3.5, item = "advanced-circuit",   drop_len = 1 },
  }
  for _, cspec in ipairs(chest_specs) do
    local cx_pos = st_cx + cspec.dx
    local ch = s.create_entity({ name = "steel-chest", position = { cx_pos, st_cy + 3.5 }, force = "player" })
    ch.get_inventory(defines.inventory.chest).insert({ name = cspec.item, count = 400 })
    local ins_in = s.create_entity({ name = "bulk-inserter", position = { cx_pos, st_cy + 2.5 }, direction = defines.direction.north, force = "player" })
    ins_in.use_filters = true
    ins_in.set_filter(1, { name = cspec.item, quality = "normal", comparator = "=" })
    wire_ent(prev_chest, ch, "red")
    prev_chest = ch

    s.create_entity({ name = "fast-inserter", position = { cx_pos, st_cy + 4.5 }, direction = defines.direction.north, force = "player" })
    place_belt_run(s, cx_pos, st_cy + 5.5, 0, 1, cspec.drop_len, defines.direction.south, "express-transport-belt", cspec.item)
  end
  if cs2_comb then
    wire_ent(prev_chest, cs2_comb, "red", defines.wire_connector_id.circuit_red, defines.wire_connector_id.combinator_input_red)
    wire_ent(st_comb, cs2_comb, "green", defines.wire_connector_id.circuit_green, defines.wire_connector_id.combinator_input_green)
  else
    wire_ent(prev_chest, st_comb, "red")
  end

  -- Two 100% PURE single-item belts (ZERO mixed circuit belts!)
  place_belt_run(s, st_cx - 0.5, st_cy + 7.5, 1, 0, 13, defines.direction.east, "express-transport-belt", "electronic-circuit")
  place_belt_run(s, st_cx + 3.5, st_cy + 6.5, 1, 0, 10, defines.direction.east, "express-transport-belt", "advanced-circuit")

  -- Two working processing-unit assemblers connected to pure green (y=7.5), pure red (y=6.5), and single 25k tank
  local sa1 = s.create_entity({ name = "assembling-machine-3", position = { st_cx + 6.5, st_cy + 10.5 }, direction = defines.direction.north, force = "player" })
  local sa2 = s.create_entity({ name = "assembling-machine-3", position = { st_cx + 10.5, st_cy + 10.5 }, direction = defines.direction.north, force = "player" })
  seed_machine(sa1, "processing-unit", "productivity-module-3", 4)
  seed_machine(sa2, "processing-unit", "productivity-module-3", 4)
  refs.machines[#refs.machines + 1] = sa1
  refs.machines[#refs.machines + 1] = sa2
  s.create_entity({ name = "fast-inserter", position = { st_cx + 5.5, st_cy + 8.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { st_cx + 9.5, st_cy + 8.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "long-handed-inserter", position = { st_cx + 7.5, st_cy + 8.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "long-handed-inserter", position = { st_cx + 11.5, st_cy + 8.5 }, direction = defines.direction.north, force = "player" })

  s.create_entity({ name = "fast-inserter", position = { st_cx + 6.5, st_cy + 12.5 }, direction = defines.direction.north, force = "player" })
  s.create_entity({ name = "fast-inserter", position = { st_cx + 10.5, st_cy + 12.5 }, direction = defines.direction.north, force = "player" })
  place_belt_run(s, st_cx + 6.5, st_cy + 13.5, 1, 0, 6, defines.direction.east, "express-transport-belt", "processing-unit")
  s.create_entity({ name = "fast-inserter", position = { st_cx + 12.5, st_cy + 13.5 }, direction = defines.direction.west, force = "player" })
  local pu_ch = s.create_entity({ name = "steel-chest", position = { st_cx + 13.5, st_cy + 13.5 }, force = "player" })
  pu_ch.get_inventory(defines.inventory.chest).insert({ name = "processing-unit", count = 120 })

  -- Sulfuric-acid pipe from st_tank east port (-4.5, 5.5 -> -3.5, 5.5) under vertical chest belts (y=5.5) -> both assemblers' north fluid ports!
  place_pipe_line(s, st_cx - 3.5, st_cy + 5.5, 1, 0, 2, "sulfuric-acid", 100)
  place_ug_pipe(s, st_cx - 1.5, st_cy + 5.5, defines.direction.west, "sulfuric-acid", 100)
  place_ug_pipe(s, st_cx + 4.5, st_cy + 5.5, defines.direction.east, "sulfuric-acid", 100)
  place_pipe_line(s, st_cx + 5.5, st_cy + 5.5, 1, 0, 6, "sulfuric-acid", 100)
  place_ug_pipe(s, st_cx + 6.5, st_cy + 5.5, defines.direction.north, "sulfuric-acid", 100)
  place_ug_pipe(s, st_cx + 6.5, st_cy + 8.5, defines.direction.south, "sulfuric-acid", 100)
  place_ug_pipe(s, st_cx + 10.5, st_cy + 5.5, defines.direction.north, "sulfuric-acid", 100)
  place_ug_pipe(s, st_cx + 10.5, st_cy + 8.5, defines.direction.south, "sulfuric-acid", 100)

  -- Station combinator matches the real block: electronic-circuit, advanced-circuit, sulfuric-acid, 1 misleading recipe signal, signal-A mask
  local scb = st_comb.get_or_create_control_behavior()
  local ssec = scb.sections and scb.sections[1] or scb.add_section()
  if ssec then
    ssec.set_slot(1, { value = { type = "item", name = "electronic-circuit", quality = "normal", comparator = "=" }, min = -200 })
    ssec.set_slot(2, { value = { type = "item", name = "advanced-circuit", quality = "normal", comparator = "=" }, min = -100 })
    ssec.set_slot(3, { value = { type = "fluid", name = "sulfuric-acid", quality = "normal", comparator = "=" }, min = -50000 })
    ssec.set_slot(4, { value = { type = "recipe", name = "processing-unit", quality = "normal", comparator = "=" }, min = -200 })
    ssec.set_slot(5, { value = { type = "virtual", name = "signal-A", quality = "normal", comparator = "=" }, min = 133 })
  end

  return refs
end

local function validate_all_builds(s, refs)
  local cam_centers = {
    { name = "pump",     pos = refs.pump.position },
    { name = "splitter", pos = refs.splitter.position },
    { name = "inserter", pos = refs.inserter.position },
    { name = "req",      pos = refs.req_chest.position },
    { name = "st_comb",  pos = refs.st_comb.position },
  }
  -- 1. Zero sandbox entities within +-14 tiles of any camera center
  for _, c in ipairs(cam_centers) do
    local p = c.pos
    local bad = s.find_entities_filtered({
      area = { { p.x - 14, p.y - 14 }, { p.x + 14, p.y + 14 } },
      type = { "electric-energy-interface", "infinity-container", "infinity-pipe" },
    })
    assert(#bad == 0, "Sandbox entity visible near " .. c.name .. ": " .. (#bad > 0 and (bad[1].name .. "@" .. bad[1].position.x .. "," .. bad[1].position.y) or ""))
  end
  -- 2. Every inserter within +-10 tiles of any camera center has pickup_target and drop_target
  for _, c in ipairs(cam_centers) do
    local p = c.pos
    local ins_list = s.find_entities_filtered({
      area = { { p.x - 10, p.y - 10 }, { p.x + 10, p.y + 10 } },
      type = "inserter",
    })
    for _, ins in ipairs(ins_list) do
      assert(ins.pickup_target and ins.pickup_target.valid, "Inserter missing pickup_target in " .. c.name .. " at " .. ins.position.x .. "," .. ins.position.y)
      assert(ins.drop_target and ins.drop_target.valid, "Inserter missing drop_target in " .. c.name .. " at " .. ins.position.x .. "," .. ins.position.y)
    end
  end
  -- 3. Pure single-item transport lines on all belts outside B1's intentional incoming scrap belt
  local belt_boxes = {
    { { -20, -20 }, { 20, 20 } },
    { { 100, -14 }, { 138, 12 } },
    { { 102, 24 },  { 138, 60 } },
    { { 222, -16 }, { 258, 16 } },
    { { 334, -14 }, { 392, 20 } },
  }
  for _, box in ipairs(belt_boxes) do
    for _, b in ipairs(s.find_entities_filtered({ area = box, type = "transport-belt" })) do
      local bx, by = b.position.x, b.position.y
      local is_scrap_in = (bx >= 113 and bx <= 118 and by >= -2 and by <= 2)
      if not is_scrap_in then
        for li = 1, 2 do
          local line = b.get_transport_line(li)
          if line and line.valid then
            local contents = line.get_contents()
            local uniq = {}
            local count_u = 0
            for _, entry in ipairs(contents) do
              if not uniq[entry.name] then
                uniq[entry.name] = true
                count_u = count_u + 1
              end
            end
            assert(count_u <= 1, "Mixed belt line at " .. bx .. "," .. by .. " line " .. li)
          end
        end
      end
    end
  end
  -- 4. Splitter top output belt connects straight to holmium-solution inserter -> cp_hol
  assert(refs.hol_ins and refs.hol_ins.pickup_target and refs.hol_ins.pickup_target.type == "transport-belt", "hol_ins must pick from belt")
  assert(refs.hol_ins.drop_target == refs.cp_hol, "hol_ins must drop into cp_hol")
  -- 5. Verify tank fluid purity (no accidental mixed fluids!)
  for _, tk in ipairs(refs.tanks or {}) do
    local fb = tk.t.get_fluid(1)
    assert(fb and fb.name == tk.f, "Tank fluid mismatch: expected " .. tk.f .. ", got " .. tostring(fb and fb.name))
  end
  -- 6. Every crafting machine is actively crafting or already finished a product
  for _, m in ipairs(refs.machines) do
    if m and m.valid then
      local ok, active = pcall(function() return m.is_crafting() or (m.products_finished or 0) >= 1 end)
      if ok and not active then
        log("WARN: idle machine " .. m.name .. " at " .. m.position.x .. "," .. m.position.y)
      end
    end
  end
end

local S = {
  step = "init",
  wait = 0,
  cmd_id = 0,
  hov_seq = 0,
  refs = nil,
  meta = {},
}

local function send_x11(tbl)
  S.cmd_id = S.cmd_id + 1
  tbl.id = S.cmd_id
  helpers.write_file("x11_cmd.json", helpers.table_to_json(tbl), false)
end

script.on_event(defines.events.on_gui_hover, function(e)
  local el = e.element
  if el and el.valid then
    S.hov_seq = S.hov_seq + 1
    local t = el.tags or {}
    local info = {
      seq = S.hov_seq,
      type = el.type,
      name = el.name or "",
      sprite = (el.type == "sprite-button") and el.sprite or "",
      action = t.action or "",
      sig_type = t.sig_type or "",
      sig_name = t.sig_name or "",
      has_badge = (el.type == "sprite-button") and has_badge_child(el) or false,
    }
    helpers.write_file("hovered.json", helpers.table_to_json(info), false)
  end
end)

local function open_parked(p, ent)
  p.opened = nil
  p.set_controller({ type = defines.controllers.remote, position = PARK_POS, surface = p.surface })
  p.zoom = 2.0
  p.opened = ent
end

script.on_event(defines.events.on_tick, function()
  local ok_tick, err_tick = pcall(function()
  local p = game.players[1]
  if not (p and p.valid) then return end
  if S.wait > 0 then
    S.wait = S.wait - 1
    return
  end

  local st = S.step
  if st == "init" then
    game.forces["player"].research_all_technologies()
    local s = p.surface
    s.request_to_generate_chunks({ 0, 0 }, 2)
    s.request_to_generate_chunks({ 120, 0 }, 2)
    s.request_to_generate_chunks({ 120, 45 }, 2)
    s.request_to_generate_chunks({ 240, 0 }, 2)
    s.request_to_generate_chunks({ 360, 0 }, 2)
    s.request_to_generate_chunks({ 0, 400 }, 5)
    s.force_generate_chunk_requests()
    for _, box in ipairs({
      { { -26, -26 }, { 20, 20 } },
      { { 92, -26 },  { 140, 16 } },
      { { 92, 20 },   { 140, 62 } },
      { { 212, -26 }, { 260, 18 } },
      { { 330, -16 }, { 392, 26 } },
    }) do
      for _, ent in ipairs(s.find_entities_filtered({ area = box, type = { "resource", "tree", "simple-entity", "cliff" } })) do
        ent.destroy()
      end
      s.destroy_decoratives({ area = box })
    end
    s.daytime = 0.0
    s.freeze_daytime = true
    p.character_reach_distance_bonus = 10000
    local gvs = p.game_view_settings
    gvs.show_minimap = false
    gvs.show_controller_gui = false
    gvs.show_quickbar = false
    gvs.show_shortcut_bar = false
    gvs.show_research_info = false
    gvs.show_side_menu = false
    gvs.show_alert_gui = false
    gvs.show_pins_gui = false
    gvs.show_surface_list = false
    gvs.show_tool_bar = false
    gvs.show_crafting_queue = false
    S.refs = build_hero_factory(s)
    S.meta.display_scale = p.display_scale
    S.meta.display_resolution = p.display_resolution
    S.step = "warmup"
    S.wait = 120

  elseif st == "warmup" then
    for _, m in ipairs(S.refs.machines) do topup_machine(m) end
    validate_all_builds(p.surface, S.refs)
    local fluid_report = {}
    for _, m in ipairs(S.refs.machines) do
      if m and m.valid and (m.fluids_count or 0) > 0 then
        local ok, rec = pcall(function() return m.get_recipe() end)
        local rname = (ok and rec) and rec.name or m.name
        for fi = 1, m.fluids_count do
          local fb = m.get_fluid(fi)
          if fb and fb.amount > 0 then
            fluid_report[#fluid_report + 1] = rname .. "[" .. fi .. "]=" .. fb.name .. ":" .. math.floor(fb.amount)
          end
        end
      end
    end
    S.meta.fluid_report = fluid_report
    S.step = "bg_pump"
    S.wait = 15

  elseif st == "bg_pump" then
    local pos = S.refs.pump.position
    game.take_screenshot({
      player = p, surface = p.surface, position = { pos.x, pos.y }, zoom = 1.65,
      resolution = { 2600, 1800 }, path = "bg_pump.png",
      show_gui = false, show_entity_info = true, hide_clouds = true, force_render = true,
    })
    S.step = "bg_ins"
    S.wait = 2

  elseif st == "bg_ins" then
    local pos = S.refs.inserter.position
    game.take_screenshot({
      player = p, surface = p.surface, position = { pos.x, pos.y }, zoom = 1.85,
      resolution = { 2600, 1800 }, path = "bg_inserter.png",
      show_gui = false, show_entity_info = true, hide_clouds = true, force_render = true,
    })
    S.step = "bg_split"
    S.wait = 2

  elseif st == "bg_split" then
    local pos = S.refs.splitter.position
    game.take_screenshot({
      player = p, surface = p.surface, position = { pos.x, pos.y }, zoom = 1.65,
      resolution = { 2600, 1800 }, path = "bg_splitter.png",
      show_gui = false, show_entity_info = true, hide_clouds = true, force_render = true,
    })
    S.step = "bg_req"
    S.wait = 2

  elseif st == "bg_req" then
    local pos = S.refs.req_chest.position
    game.take_screenshot({
      player = p, surface = p.surface, position = { pos.x, pos.y }, zoom = 1.65,
      resolution = { 2600, 1800 }, path = "bg_requester.png",
      show_gui = false, show_entity_info = true, hide_clouds = true, force_render = true,
    })
    S.step = "bg_st"
    S.wait = 2

  elseif st == "bg_st" then
    local pos = S.refs.st_comb.position
    game.take_screenshot({
      player = p, surface = p.surface, position = { pos.x, pos.y }, zoom = 2.0,
      resolution = { 3400, 1800 }, path = "bg_station_comb.png",
      show_gui = false, show_entity_info = true, hide_clouds = true, force_render = true,
    })
    S.step = "seed_presets"
    S.wait = 2

  elseif st == "seed_presets" then
    open_parked(p, S.refs.inserter)
    commit_input(p, "cond_preset_input", "inserter:circuit", ">1s")
    lock_chip(p, "cond_preset_apply", "inserter:circuit", 1)
    pin_chip(p, "cond_preset_apply", "inserter:circuit", 1, defines.mouse_button_type.right)
    commit_input(p, "cond_preset_input", "inserter:circuit", ">40")
    pin_chip(p, "cond_preset_apply", "inserter:circuit", 1, defines.mouse_button_type.left)

    open_parked(p, S.refs.pump)
    commit_input(p, "cond_preset_input", "pump:circuit", ">20k")
    pin_chip(p, "cond_preset_apply", "pump:circuit", 1, defines.mouse_button_type.left)
    commit_input(p, "cond_preset_input", "pump:circuit", "<15k")
    pin_chip(p, "cond_preset_apply", "pump:circuit", 1, defines.mouse_button_type.right)
    local pchips = find_mod_elements(p.gui.relative["fewer_clicks_panel"], function(_, t)
      return t.action == "cond_preset_apply" and t.index == 2
    end)
    if pchips[1] then click_el(p, pchips[1], defines.mouse_button_type.left, false, false, false) end

    open_parked(p, S.refs.req_chest)
    commit_input(p, "req_preset_input", nil, "1s")
    lock_chip(p, "req_preset_select", nil, 1)
    commit_input(p, "req_preset_input", nil, "max(i, 2r, 10)")
    pin_chip(p, "req_preset_select", nil, 1, defines.mouse_button_type.right)
    commit_input(p, "req_preset_input", nil, "min(2r, s/2)")
    pin_chip(p, "req_preset_select", nil, 1, defines.mouse_button_type.left)

    open_parked(p, S.refs.st_comb)
    commit_input(p, "req_preset_input", "combinator:item", "-10s")
    commit_input(p, "req_preset_input", "combinator:fluid", "-25k")

    p.opened = nil
    S.step = "empty_park"
    S.wait = 4

  elseif st == "empty_park" then
    p.set_controller({ type = defines.controllers.remote, position = PARK_POS, surface = p.surface })
    p.zoom = 2.0
    S.step = "empty_park_shot"
    S.wait = 4

  elseif st == "empty_park_shot" then
    game.take_screenshot({
      player = p, path = "empty_park.png", resolution = { W, H }, show_gui = true, force_render = true,
    })
    S.step = "s01_pump_open"
    S.wait = 2

  -- === Shot 01a: Pump (filter enabled, wired, hover heavy-oil) ===
  elseif st == "s01_pump_open" then
    send_x11({ action = "park" })
    open_parked(p, S.refs.pump)
    S.step = "s01_pump_probe"
    S.wait = 6

  elseif st == "s01_pump_probe" then
    game.take_screenshot({ player = p, path = "_probe_pump.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s01_pump_sweep"
    S.wait = 4

  elseif st == "s01_pump_sweep" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_pump.png",
      y_offset = 320,
      y_max = 440,
      x_max_offset = 160,
      step = 24,
      match_action = "cond_preset_apply",
    })
    S.wait = 240
    S.step = "s01_pump_shot"

  elseif st == "s01_pump_shot" then
    game.take_screenshot({ player = p, path = "shot01_pump.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s01_ins_open"
    S.wait = 2

  -- === Shot 01b: Inserter (filter enabled, wired, hover processing-unit) ===
  elseif st == "s01_ins_open" then
    send_x11({ action = "park" })
    open_parked(p, S.refs.inserter)
    S.step = "s01_ins_probe"
    S.wait = 6

  elseif st == "s01_ins_probe" then
    game.take_screenshot({ player = p, path = "_probe_ins.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s01_ins_sweep"
    S.wait = 4

  elseif st == "s01_ins_sweep" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_ins.png",
      y_offset = 88,
      y_max = 560,
      step = 48,
      match_action = "pick",
      match_sprite = "item/uranium-235",
    })
    S.wait = 240
    S.step = "s01_ins_shot"

  elseif st == "s01_ins_shot" then
    game.take_screenshot({ player = p, path = "shot01_inserter.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s01_split_open"
    S.wait = 2

  -- === Shot 01c: Disconnected Splitter (no belt, hover nearby recipe item) ===
  elseif st == "s01_split_open" then
    send_x11({ action = "park" })
    open_parked(p, S.refs.splitter)
    S.step = "s01_split_probe"
    S.wait = 6

  elseif st == "s01_split_probe" then
    game.take_screenshot({ player = p, path = "_probe_split.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s01_split_sweep"
    S.wait = 4

  elseif st == "s01_split_sweep" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_split.png",
      y_offset = 100,
      y_max = 440,
      step = 48,
      match_action = "pick",
      match_sprite = "item/holmium-ore",
    })
    S.wait = 240
    S.step = "s01_split_shot"

  elseif st == "s01_split_shot" then
    game.take_screenshot({ player = p, path = "shot01_splitter.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s02_req_open"
    S.wait = 2

  -- === Shot 02 (left): Requester chest with LMB formula + RMB recipe preview ===
  elseif st == "s02_req_open" then
    send_x11({ action = "park" })
    open_parked(p, S.refs.req_chest)
    S.step = "s02_req_probe"
    S.wait = 6

  elseif st == "s02_req_probe" then
    game.take_screenshot({ player = p, path = "_probe_req.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s02_req_sweep"
    S.wait = 4

  elseif st == "s02_req_sweep" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_req.png",
      y_offset = 88,
      y_max = 520,
      step = 48,
      match_action = "pick",
      match_sprite = "item/productivity-module-2",
    })
    S.wait = 240
    S.step = "s02_req_shot"

  elseif st == "s02_req_shot" then
    game.take_screenshot({ player = p, path = "shot02_requester.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s03_open"
    S.wait = 2

  -- === Shot 03: Cybersyn 2 station combinator + warnings ===
  elseif st == "s03_open" then
    send_x11({ action = "park" })
    open_parked(p, S.refs.st_comb)
    S.step = "s03_probe"
    S.wait = 8

  elseif st == "s03_probe" then
    game.take_screenshot({ player = p, path = "_probe_st.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s03_sweep"
    S.wait = 4

  elseif st == "s03_sweep" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_st.png",
      y_offset = 360,
      y_max = 500,
      x_max_offset = 160,
      step = 32,
      match_action = "fix_non_requestable",
    })
    S.wait = 240
    S.step = "s03_shot_nonreq"

  elseif st == "s03_shot_nonreq" then
    game.take_screenshot({ player = p, path = "shot03_nonreq.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s03_sweep_stacks"
    S.wait = 4

  elseif st == "s03_sweep_stacks" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_st.png",
      y_offset = 760,
      y_max = 900,
      x_max_offset = 240,
      step = 28,
      match_name = "fewer_clicks_station_stacks",
    })
    S.wait = 300
    S.step = "s03_shot_stacks"

  elseif st == "s03_shot_stacks" then
    game.take_screenshot({ player = p, path = "shot03_stacks.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "s04_open_mask"
    S.wait = 2

  -- === Shot 04: 32-bit Train Network Mask Editor with saved comments ===
  elseif st == "s04_open_mask" then
    send_x11({ action = "park" })
    local vbtns = find_mod_elements(p.gui.relative["fewer_clicks_panel"], function(_, t)
      return t.action == "pick" and t.sig_type == "virtual" and t.sig_name == "signal-A"
    end)
    if vbtns[1] then
      click_el(p, vbtns[1], defines.mouse_button_type.left, false, false, true)
    end
    local win = p.gui.screen["fewer_clicks_mask_editor"]
    if win and win.valid then
      local dec_tf = find_by_name(win, "fewer_clicks_mask_dec")
      local cmt_tf = find_by_name(win, "fewer_clicks_mask_comment")
      local presets = {
        { "1",   "[item=iron-plate] Main rail" },
        { "4",   "[fluid=sulfuric-acid] Acid & Fluids" },
        { "5",   "Main + Fluids" },
        { "128", "[item=coal] Byproducts" },
      }
      for _, pr in ipairs(presets) do
        dec_tf.text = pr[1]
        remote.call("fc-shot-bridge", "confirm", p.index, dec_tf)
        cmt_tf.text = pr[2]
        remote.call("fc-shot-bridge", "confirm", p.index, cmt_tf)
      end
      dec_tf.text = "133"
      remote.call("fc-shot-bridge", "confirm", p.index, dec_tf)
    end
    S.step = "s04_place_mask"
    S.wait = 3

  elseif st == "s04_place_mask" then
    local win = p.gui.screen["fewer_clicks_mask_editor"]
    if win and win.valid then
      win.auto_center = false
      -- Place cleanly on the far left so we can extract mask_editor independently of fewer_clicks_panel
      win.location = { 64, 160 }
    end
    S.step = "s04_shot"
    S.wait = 12

  elseif st == "s04_shot" then
    game.take_screenshot({ player = p, path = "shot04_mask_editor.png", resolution = { W, H }, show_gui = true, force_render = true })
    S.step = "finish"
    S.wait = 45

  elseif st == "finish" then
    S.meta.display_scale_end = p.display_scale
    S.meta.display_resolution_end = p.display_resolution
    helpers.write_file("meta.json", helpers.table_to_json(S.meta), false)
    send_x11({ action = "quit" })
    helpers.write_file("done.txt", "ok", false)
    S.step = "done"
  end
  end)
  if not ok_tick then
    helpers.write_file("error.txt", tostring(err_tick) .. "\n", false)
    send_x11({ action = "quit" })
    helpers.write_file("done.txt", "error", false)
    S.step = "done"
  end
end)
"""
    (harness_dir / "control.lua").write_text(control_lua, encoding="utf-8")
    return scen


def write_nillus_harness(harness_dir: Path) -> None:
    """Create harness mod that loads a Nullius save and captures a packed-badge hover tooltip."""
    harness_dir.mkdir(parents=True, exist_ok=True)
    info = {
        "name": HARNESS_MOD,
        "version": "0.1.0",
        "title": "Fewer Clicks Nullius Shot Harness",
        "author": "local",
        "factorio_version": "2.1",
        "dependencies": ["base", "fewer-clicks"],
    }
    (harness_dir / "info.json").write_text(json.dumps(info, indent=2) + "\n", encoding="utf-8")

    control_lua = r"""
local W, H = 2560, 1440
local S = { step = "init", wait = 0, cmd_id = 0, hov_seq = 0, target_sprite = nil }

local function send_x11(tbl)
  S.cmd_id = S.cmd_id + 1
  tbl.id = S.cmd_id
  helpers.write_file("x11_cmd.json", helpers.table_to_json(tbl), false)
end

local function has_badge_child(el)
  if not (el and el.valid) then return false end
  for _, ch in ipairs(el.children) do
    if ch.valid then
      if ch.type == "sprite" then
        return true
      end
      if has_badge_child(ch) then
        return true
      end
    end
  end
  return false
end

local function collect_pick_buttons(root, out)
  out = out or {}
  if not (root and root.valid) then return out end
  local t = root.tags
  if t and t.mod == "fewer-clicks" and t.action == "pick" and root.type == "sprite-button" then
    out[#out + 1] = root
  end
  for _, ch in ipairs(root.children) do
    collect_pick_buttons(ch, out)
  end
  return out
end

script.on_event(defines.events.on_gui_hover, function(e)
  local el = e.element
  if el and el.valid then
    S.hov_seq = S.hov_seq + 1
    local t = el.tags or {}
    local info = {
      seq = S.hov_seq,
      type = el.type,
      sprite = (el.type == "sprite-button") and el.sprite or "",
      action = t.action or "",
      has_badge = (el.type == "sprite-button") and has_badge_child(el) or false,
    }
    helpers.write_file("hovered.json", helpers.table_to_json(info), false)
  end
end)

script.on_event(defines.events.on_tick, function()
  local ok_tick, err_tick = pcall(function()
  local p = game.players[1]
  if not (p and p.valid) then return end
  if S.wait > 0 then
    S.wait = S.wait - 1
    return
  end

  if S.step == "init" then
    local s = game.surfaces["nauvis"] or p.surface
    p.character_reach_distance_bonus = 10000
    local gvs = p.game_view_settings
    gvs.show_minimap = false
    gvs.show_controller_gui = false
    gvs.show_quickbar = false
    gvs.show_shortcut_bar = false
    gvs.show_research_info = false
    gvs.show_side_menu = false
    gvs.show_alert_gui = false
    gvs.show_pins_gui = false
    gvs.show_surface_list = false
    gvs.show_tool_bar = false
    gvs.show_crafting_queue = false
    for _, ch in ipairs(p.gui.top.children) do
      if ch.valid then ch.visible = false end
    end
    for _, ch in ipairs(p.gui.left.children) do
      if ch.valid then ch.visible = false end
    end
    s.daytime = 0.0
    s.freeze_daytime = true
    local candidates = {}
    for _, pos in ipairs({ { -267, -343 }, { 261, -107 }, { -155, -65 }, { 149, -103 }, { -75, -33 } }) do
      local combs = s.find_entities_filtered({
        area = { { pos[1] - 18, pos[2] - 18 }, { pos[1] + 18, pos[2] + 18 } },
        type = "constant-combinator",
      })
      for _, c in ipairs(combs) do
        candidates[#candidates + 1] = c
      end
    end
    local chosen = nil
    local chosen_sprite = nil
    for _, c in ipairs(candidates) do
      p.opened = c
      local panel = p.gui.relative["fewer_clicks_panel"]
      if panel and panel.valid then
        local btns = collect_pick_buttons(panel)
        for _, b in ipairs(btns) do
          if has_badge_child(b) then
            chosen = c
            chosen_sprite = b.sprite
            break
          end
        end
      end
      if chosen then break end
    end
    p.opened = nil
    if not chosen then
      helpers.write_file("nillus_meta.json", helpers.table_to_json({ found = false, display_scale = p.display_scale }), false)
      S.step = "finish"
      return
    end
    S.chosen = chosen
    S.target_sprite = chosen_sprite
    helpers.write_file("nillus_meta.json", helpers.table_to_json({
      found = true,
      display_scale = p.display_scale,
      sprite = chosen_sprite,
      pos = chosen.position,
    }), false)
    S.bg_pos = { x = chosen.position.x, y = chosen.position.y }
    S.step = "nillus_bg"
    S.wait = 4

  elseif S.step == "nillus_bg" then
    local s = game.surfaces["nauvis"] or p.surface
    game.take_screenshot({
      player = p,
      surface = s,
      position = { S.bg_pos.x, S.bg_pos.y },
      zoom = 2.0,
      resolution = { 2600, 1800 },
      path = "nillus_bg.png",
      show_gui = false,
      show_entity_info = true,
      hide_clouds = true,
      force_render = true,
    })
    local black = {}
    for x = 1450, 1530 do
      for y = 1450, 1530 do
        black[#black + 1] = { name = "out-of-map", position = { x, y } }
      end
    end
    s.request_to_generate_chunks({ 1490, 1490 }, 2)
    s.force_generate_chunk_requests()
    s.set_tiles(black)
    p.teleport({ 1490, 1490 })
    S.step = "empty"
    S.wait = 6

  elseif S.step == "empty" then
    game.take_screenshot({
      player = p, path = "nillus_empty.png", resolution = { W, H }, show_gui = true, force_render = true,
    })
    p.opened = S.chosen
    S.step = "probe"
    S.wait = 10

  elseif S.step == "probe" then
    game.take_screenshot({
      player = p, path = "_probe_nillus.png", resolution = { W, H }, show_gui = true, force_render = true,
    })
    S.step = "sweep"
    S.wait = 5

  elseif S.step == "sweep" then
    send_x11({
      action = "panel_sweep",
      probe = "_probe_nillus.png",
      y_offset = 88,
      y_max = 480,
      step = 48,
      match_action = "pick",
      match_sprite = S.target_sprite,
      match_badge = true,
    })
    S.wait = 220
    S.step = "shot"

  elseif S.step == "shot" then
    game.take_screenshot({
      player = p, path = "nillus_packed.png", resolution = { W, H }, show_gui = true, force_render = true,
    })
    S.step = "finish"
    S.wait = 45

  elseif S.step == "finish" then
    send_x11({ action = "quit" })
    helpers.write_file("done.txt", "ok", false)
    S.step = "done"
  end
  end)
  if not ok_tick then
    helpers.write_file("error.txt", tostring(err_tick) .. "\n", false)
    send_x11({ action = "quit" })
    helpers.write_file("done.txt", "error", false)
    S.step = "done"
  end
end)
"""
    (harness_dir / "control.lua").write_text(control_lua, encoding="utf-8")


def run_capture_session(
    run_dir: Path,
    factorio_bin: Path,
    cfg: Path,
    mods_dir: Path,
    *,
    scenario: str | None = None,
    save_path: Path | None = None,
    width: int = WIN_W,
    height: int = WIN_H,
    timeout_s: float = 200.0,
) -> None:
    so = run_dir / "script-output"
    so.mkdir(parents=True, exist_ok=True)
    x11_py = run_dir / "x11_driver.py"
    write_x11_driver(x11_py, so)
    f_args = build_automated_factorio_args(
        factorio_bin, cfg, mods_dir, scenario=scenario, save_path=save_path, window_size=f"{width}x{height}"
    )
    quoted_args = " ".join("'" + a.replace("'", "'\"'\"'") + "'" for a in f_args)
    combo = run_dir / "combo.sh"
    combo.write_text(
        f"""#!/usr/bin/env bash
python3 '{x11_py}' > '{run_dir / "x11.log"}' 2>&1 &
exec {quoted_args}
""",
        encoding="utf-8",
    )
    combo.chmod(0o755)
    done_file = so / "done.txt"
    res = run_factorio_offscreen(
        [str(combo)], run_dir, done_file=done_file, timeout_s=timeout_s, width=width, height=height
    )
    if not res.ok:
        print("Factorio log tail:\n", res.factorio_log_tail, file=sys.stderr)
        print("KWin log tail:\n", res.kwin_log_tail, file=sys.stderr)
        x11_log = run_dir / "x11.log"
        if x11_log.is_file():
            print("X11 log:\n", x11_log.read_text(errors="replace"), file=sys.stderr)
        raise RuntimeError(f"Off-screen capture failed (crashed={res.crashed}, timed_out={res.timed_out}, rc={res.returncode})")
    err_file = so / "error.txt"
    if err_file.is_file():
        raise RuntimeError("Harness Lua error:\n" + err_file.read_text(errors="replace"))
    slog = so / "sweep_log.jsonl"
    if slog.is_file():
        print("  Sweep log:")
        for line in slog.read_text(errors="replace").splitlines():
            print("   ", line)


def crop_rightmost_panel(fg_path: Path, bg_path: Path, border_mask: int = BORDER_MASK, top_mask: int = TOP_MASK) -> tuple[Image.Image, tuple[int, int, int, int]]:
    """Extract ONLY fewer_clicks_panel (rightmost frame separated by dark gutter from vanilla GUI)."""
    fg = Image.open(fg_path).convert("RGB")
    bg = Image.open(bg_path).convert("RGB")
    diff = ImageChops.difference(fg, bg).convert("L")
    px = diff.load()
    w, h = diff.size
    gx0, gy0, gx1, gy1 = w, h, -1, -1
    for y in range(top_mask, h - border_mask):
        for x in range(border_mask, w - border_mask):
            if px[x, y] > 38:
                if x < gx0: gx0 = x
                if y < gy0: gy0 = y
                if x > gx1: gx1 = x
                if y > gy1: gy1 = y
    if gx1 < 0:
        raise RuntimeError(f"Empty diff for {fg_path.name}")
    # Scan left from gx1 to find the dark vertical gutter between entity GUI and our panel.
    gutter_x = gx0
    inner_y0 = min(gy1, gy0 + 16)
    inner_y1 = max(inner_y0, gy1 - 16)
    for x in range(gx1, max(gx0, gx1 - 640), -1):
        if gx1 - x < 220:
            continue
        col_lit = False
        for y in range(inner_y0, inner_y1 + 1):
            if px[x, y] > 38:
                col_lit = True
                break
        if not col_lit:
            gutter_x = x + 1
            break
    py0, py1 = gy1, gy0
    for y in range(gy0, gy1 + 1):
        for x in range(gutter_x, gx1 + 1):
            if px[x, y] > 38:
                if y < py0: py0 = y
                if y > py1: py1 = y
                break
    # Recover panel title bar when a tall window starts above top_mask (stopping at the dark gap before Remote View chrome).
    panel_w = max(1, gx1 - gutter_x + 1)
    if py0 <= top_mask + 4:
        best_y = py0
        gap_run = 0
        y = py0 - 1
        while y >= 10:
            lit = 0
            for x in range(gutter_x, gx1 + 1, 2):
                if px[x, y] > 12:
                    lit += 1
            if lit * 2 >= panel_w * 0.35:
                best_y = y
                gap_run = 0
            else:
                gap_run += 1
                if gap_run > 6:
                    break
            y -= 1
        py0 = best_y
    return fg.crop((gutter_x, py0, gx1 + 1, py1 + 1)), (gutter_x, py0, gx1 + 1, py1 + 1)


def extract_our_ui_cutout(
    probe_path: Path,
    shot_path: Path,
    empty_path: Path,
    border_mask: int = BORDER_MASK,
    top_mask: int = TOP_MASK,
) -> tuple[Image.Image, tuple[int, int, int, int], tuple[int, int, int, int] | None]:
    """Extract ONLY fewer_clicks_panel + any tooltip added outside panel_bbox as RGBA.

    Zeroing out panel_bbox in the diff mask ensures hovered button highlights inside
    the panel never expand extra_bbox into pure-black out-of-map corners.
    """
    _, panel_bbox = crop_rightmost_panel(probe_path, empty_path, border_mask=border_mask, top_mask=top_mask)
    empty_rgb = Image.open(empty_path).convert("RGB")
    probe_rgb = Image.open(probe_path).convert("RGB")
    shot_rgb = Image.open(shot_path).convert("RGB")

    diff_probe = ImageChops.difference(shot_rgb, probe_rgb).convert("L").point(lambda v: 255 if v > 20 else 0)
    diff_empty = ImageChops.difference(shot_rgb, empty_rgb).convert("L").point(lambda v: 255 if v > 16 else 0)
    outside_mask = ImageChops.darker(diff_probe, diff_empty)

    px0, py0, px1, py1 = panel_bbox
    md = ImageDraw.Draw(outside_mask)
    w, h = outside_mask.size
    md.rectangle((0, 0, w, top_mask - 1), fill=0)
    if border_mask > 0:
        md.rectangle((0, h - border_mask, w, h), fill=0)
        md.rectangle((0, 0, border_mask - 1, h), fill=0)
        md.rectangle((w - border_mask, 0, w, h), fill=0)
    # Ignore anything left of our panel (vanilla entity animations) and strictly inside panel_bbox.
    md.rectangle((0, 0, max(0, px0 - 6), h), fill=0)
    md.rectangle((px0, py0, px1, py1), fill=0)

    extra_bbox = outside_mask.getbbox()
    if extra_bbox and (extra_bbox[2] - extra_bbox[0] < 40 or extra_bbox[3] - extra_bbox[1] < 30):
        extra_bbox = None
    if extra_bbox:
        tx0, ty0, tx1, ty1 = extra_bbox
        # Close any tiny diff gap between panel_bbox.x1 and tooltip's exposed edge
        # so the panel accent border never slices through tooltip text.
        if 0 <= tx0 - px1 <= 8:
            tx0 = px1 - 2
            extra_bbox = (tx0, ty0, tx1, ty1)

    if extra_bbox:
        tx0, ty0, tx1, ty1 = extra_bbox
        ux0 = min(px0, tx0)
        uy0 = min(py0, ty0)
        ux1 = max(px1, tx1)
        uy1 = max(py1, ty1)
    else:
        ux0, uy0, ux1, uy1 = px0, py0, px1, py1

    cutout = Image.new("RGBA", (ux1 - ux0, uy1 - uy0), (0, 0, 0, 0))
    panel_crop = shot_rgb.crop(panel_bbox).convert("RGBA")
    cutout.paste(panel_crop, (px0 - ux0, py0 - uy0))
    panel_rel = (px0 - ux0, py0 - uy0, px1 - ux0, py1 - uy0)

    extra_rel = None
    if extra_bbox:
        tx0, ty0, tx1, ty1 = extra_bbox
        extra_crop = shot_rgb.crop(extra_bbox).convert("RGBA")
        cutout.paste(extra_crop, (tx0 - ux0, ty0 - uy0))
        extra_rel = (tx0 - ux0, ty0 - uy0, tx1 - ux0, ty1 - uy0)
    return cutout, panel_rel, extra_rel


def extract_left_popup(
    probe_path: Path,
    shot_path: Path,
    empty_path: Path,
    panel_bbox: tuple[int, int, int, int],
    border_mask: int = BORDER_MASK,
) -> Image.Image:
    """Extract the network mask editor window placed left of fewer_clicks_panel."""
    empty_rgb = Image.open(empty_path).convert("RGB")
    probe_rgb = Image.open(probe_path).convert("RGB")
    shot_rgb = Image.open(shot_path).convert("RGB")

    diff_probe = ImageChops.difference(shot_rgb, probe_rgb).convert("L").point(lambda v: 255 if v > 20 else 0)
    diff_empty = ImageChops.difference(shot_rgb, empty_rgb).convert("L").point(lambda v: 255 if v > 16 else 0)
    mask = ImageChops.darker(diff_probe, diff_empty)

    md = ImageDraw.Draw(mask)
    w, h = mask.size
    md.rectangle((0, 0, w, TOP_MASK - 1), fill=0)
    md.rectangle((0, h - border_mask, w, h), fill=0)
    md.rectangle((0, 0, border_mask - 1, h), fill=0)
    md.rectangle((w - border_mask, 0, w, h), fill=0)
    # Only keep pixels strictly left of fewer_clicks_panel
    md.rectangle((max(0, panel_bbox[0] - 12), 0, w, h), fill=0)

    bbox = mask.getbbox()
    if not bbox:
        raise RuntimeError("Could not locate mask editor popup in shot04_mask_editor.png")
    return shot_rgb.crop(bbox).convert("RGBA")


def paste_cutout_with_shadow(
    canvas: Image.Image,
    cutout: Image.Image,
    panel_rel: tuple[int, int, int, int],
    x: int,
    y: int,
    label: str | None = None,
    accent: tuple[int, int, int] = (255, 209, 102),
    extra_rel: tuple[int, int, int, int] | None = None,
) -> tuple[int, int, int, int]:
    """Composite an RGBA UI cutout onto `canvas` with a crisp 2x L-shaped drop shadow."""
    pad = 28
    alpha = cutout.getchannel("A")
    shadow_alpha = Image.new("L", (cutout.width + pad * 2, cutout.height + pad * 2), 0)
    shadow_alpha.paste(alpha, (pad + 6, pad + 10))
    shadow_alpha = shadow_alpha.filter(ImageFilter.GaussianBlur(12))
    shadow = Image.new("RGBA", shadow_alpha.size, (0, 0, 0, 0))
    shadow.putalpha(shadow_alpha.point(lambda v: int(v * 0.72)))
    canvas.alpha_composite(shadow, (x - pad, y - pad))

    draw = ImageDraw.Draw(canvas)
    pr = (x + panel_rel[0], y + panel_rel[1], x + panel_rel[2], y + panel_rel[3])
    draw.rectangle((pr[0] - 2, pr[1] - 2, pr[2] + 1, pr[3] + 1), outline=(accent[0], accent[1], accent[2], 195), width=2)
    top_y = pr[1]
    if extra_rel:
        er = (x + extra_rel[0], y + extra_rel[1], x + extra_rel[2], y + extra_rel[3])
        draw.rectangle((er[0] - 2, er[1] - 2, er[2] + 1, er[3] + 1), outline=(accent[0], accent[1], accent[2], 165), width=2)
        top_y = min(top_y, er[1])

    canvas.alpha_composite(cutout, (x, y))

    if label:
        draw = ImageDraw.Draw(canvas)
        font = load_font(FONT_BOLD_PATH, 24)
        ref = draw.textbbox((0, 0), "wau", font=font)
        ref_top, ref_bot = ref[1], ref[3]
        xh = ref_bot - ref_top
        tb = draw.textbbox((0, 0), label, font=font)
        tw = tb[2] - tb[0]
        pad_x, pad_y = 14, 12
        pill_w = tw + pad_x * 2
        pill_h = xh + pad_y * 2
        px = max(14, min(canvas.width - pill_w - 14, pr[0]))
        py = max(10, top_y - pill_h - 12)
        draw.rounded_rectangle(
            (px, py, px + pill_w, py + pill_h),
            radius=8,
            fill=(24, 24, 28, 236),
            outline=(accent[0], accent[1], accent[2], 220),
            width=2,
        )
        draw.text((px + pad_x - tb[0], py + pad_y - ref_top), label, font=font, fill=(255, 240, 210, 255))
    return pr


def draw_callout(
    draw: ImageDraw.ImageDraw,
    start: tuple[float, float],
    target: tuple[float, float],
    color: tuple[int, int, int, int],
    radius: int = 42,
) -> None:
    tx, ty = target
    sx, sy = start
    dx, dy = sx - tx, sy - ty
    dist = math.hypot(dx, dy)
    if dist > radius + 2:
        ex = tx + dx * (radius / dist)
        ey = ty + dy * (radius / dist)
        draw.line((sx, sy, ex, ey), fill=(0, 0, 0, 200), width=9)
        draw.line((sx, sy, ex, ey), fill=color, width=4)
    draw.ellipse((tx - radius, ty - radius, tx + radius, ty + radius), outline=(0, 0, 0, 210), width=6)
    draw.ellipse((tx - radius, ty - radius, tx + radius, ty + radius), outline=color, width=3)
    draw.ellipse((sx - 7, sy - 7, sx + 7, sy + 7), fill=color)


def nearest_edge_point(rect: tuple[int, int, int, int], target: tuple[float, float]) -> tuple[float, float]:
    x0, y0, x1, y1 = rect
    tx, ty = target
    cx = max(x0, min(x1, tx))
    cy = max(y0, min(y1, ty))
    return (cx, cy)


def cutout_opaque_area(cutout: Image.Image) -> int:
    alpha = cutout.getchannel("A")
    data = alpha.get_flattened_data() if hasattr(alpha, "get_flattened_data") else alpha.getdata()
    return sum(1 for v in data if v > 0)


def check_anchor_clear(cutout: Image.Image, cx: int, cy: int, anchor: tuple[float, float], label: str, min_clear: int = 44) -> None:
    """Verify the focused entity center is completely unobstructed by the UI cutout."""
    alpha = cutout.getchannel("A")
    ax, ay = int(anchor[0]) - cx, int(anchor[1]) - cy
    hit = False
    for dy in (-min_clear // 2, 0, min_clear // 2):
        for dx in (-min_clear // 2, 0, min_clear // 2):
            px, py = ax + dx, ay + dy
            if 0 <= px < alpha.width and 0 <= py < alpha.height and alpha.getpixel((px, py)) > 0:
                hit = True
                break
        if hit:
            break
    if hit:
        print(f"  WARN: '{label}' anchor near/under cutout (anchor={anchor}, cutout_origin=({cx},{cy}), size={cutout.size})")


def compose_tight_cutout_tile(
    entity_centered_bg: Image.Image,
    cutout: Image.Image,
    panel_rel: tuple[int, int, int, int],
    extra_rel: tuple[int, int, int, int] | None,
    label: str | None,
    accent: tuple[int, int, int],
    *,
    left_context_w: int = 24,
    right_extra_w: int = 0,
    pad: int = 24,
    top_pad: int = 76,
    bot_extra_h: int = 0,
    min_h: int = 0,
    min_w: int = 0,
    prefer_side: str | None = None,
    brightness: float = 0.88,
    callout_radius: int = 42,
) -> tuple[Image.Image, int]:
    """Frame an RGBA UI cutout tightly at 2x hi-res with the focused entity 100% unobstructed."""
    tile_w = max(min_w, left_context_w + cutout.width + pad + right_extra_w)
    tile_h = max(min_h, top_pad + cutout.height + pad + bot_extra_h)
    cx = left_context_w
    cy = top_pad

    panel_right_x = cx + panel_rel[2]
    notch_w = tile_w - panel_right_x
    if prefer_side == "left" and left_context_w >= 120:
        target_x = left_context_w // 2
        target_y = cy + cutout.height // 2
    elif prefer_side == "bottom_left":
        target_x = max(110, cx + (panel_rel[2] - panel_rel[0]) // 2)
        target_y = min(tile_h - 80, cy + panel_rel[3] + max(80, (tile_h - (cy + panel_rel[3])) // 2))
    elif extra_rel and notch_w >= 140:
        top_notch_h = extra_rel[1]
        bot_notch_h = tile_h - (cy + extra_rel[3])
        if prefer_side == "top" and top_notch_h >= 120:
            target_x = panel_right_x + min(180, notch_w // 2)
            target_y = cy + top_notch_h // 2
        elif prefer_side == "bottom" and bot_notch_h >= 120:
            target_x = panel_right_x + min(180, notch_w // 2)
            target_y = cy + extra_rel[3] + bot_notch_h // 2
        elif bot_notch_h >= top_notch_h and bot_notch_h >= 110:
            target_x = panel_right_x + min(180, notch_w // 2)
            target_y = cy + extra_rel[3] + bot_notch_h // 2
        elif top_notch_h >= 110:
            target_x = panel_right_x + min(180, notch_w // 2)
            target_y = cy + top_notch_h // 2
        else:
            target_x = max(72, left_context_w // 2)
            target_y = cy + cutout.height // 2
    elif left_context_w >= 120:
        target_x = left_context_w // 2
        target_y = cy + cutout.height // 2
    else:
        target_x = min(tile_w - 84, panel_right_x + 96)
        target_y = cy + cutout.height // 2

    bw, bh = entity_centered_bg.size
    ec_x, ec_y = bw // 2, bh // 2
    crop_x0 = max(0, min(bw - tile_w, ec_x - target_x))
    crop_y0 = max(0, min(bh - tile_h, ec_y - target_y))
    bg_crop = entity_centered_bg.crop((crop_x0, crop_y0, crop_x0 + tile_w, crop_y0 + tile_h))
    anchor = (float(ec_x - crop_x0), float(ec_y - crop_y0))

    canvas = ImageEnhance.Brightness(bg_crop.convert("RGB")).enhance(brightness).convert("RGBA")
    panel_rect = (cx + panel_rel[0], cy + panel_rel[1], cx + panel_rel[2], cy + panel_rel[3])
    check_anchor_clear(cutout, cx, cy, anchor, label or "tile")

    draw = ImageDraw.Draw(canvas)
    start_pt = nearest_edge_point(panel_rect, anchor)
    draw_callout(draw, start_pt, anchor, (accent[0], accent[1], accent[2], 235), radius=callout_radius)
    paste_cutout_with_shadow(canvas, cutout, panel_rel, cx, cy, label, accent, extra_rel)
    return canvas, cutout_opaque_area(cutout)


def join_two_scenes(left: Image.Image, right: Image.Image, out_path: Path, divider: int = 10) -> tuple[int, int]:
    h = max(left.height, right.height)
    out = Image.new("RGB", (left.width + divider + right.width, h), (22, 22, 26))
    out.paste(left.convert("RGB"), (0, (h - left.height) // 2))
    out.paste(right.convert("RGB"), (left.width + divider, (h - right.height) // 2))
    out.save(out_path, optimize=True)
    return out.size


def join_hero_three(
    pump_tile: Image.Image,
    splitter_tile: Image.Image,
    inserter_tile: Image.Image,
    out_path: Path,
    divider: int = 10,
) -> tuple[int, int]:
    """Stack Pump (top-left) and Splitter (bottom-left) beside Inserter (right)."""
    left_w = max(pump_tile.width, splitter_tile.width)
    left_h = pump_tile.height + divider + splitter_tile.height
    total_h = max(left_h, inserter_tile.height)
    total_w = left_w + divider + inserter_tile.width

    out = Image.new("RGB", (total_w, total_h), (22, 22, 26))
    out.paste(pump_tile.convert("RGB"), (0, 0))
    out.paste(splitter_tile.convert("RGB"), (0, pump_tile.height + divider))
    iy = (total_h - inserter_tile.height) // 2
    out.paste(inserter_tile.convert("RGB"), (left_w + divider, iy))
    out.save(out_path, optimize=True)
    return out.size


def main() -> None:
    MEDIA_DIR.mkdir(parents=True, exist_ok=True)
    paths = load_paths()
    install_dir = resolve_install_dir(paths)
    factorio_bin = install_dir / "bin" / "x64" / "factorio"
    coverage_report: list[tuple[str, tuple[int, int], float]] = []

    with tempfile.TemporaryDirectory(prefix="fc-shots-vanilla-") as tmp_v, tempfile.TemporaryDirectory(prefix="fc-shots-nillus-") as tmp_n:
        # 1) Vanilla + Space Age + Quality + Cybersyn 2 capture session (200% UI scale)
        v_dir = Path(tmp_v)
        v_cfg = write_run_config(v_dir, install_dir)
        append_virtual_graphics_config(v_cfg)
        append_hires_ui_config(v_cfg, UI_SCALE_TARGET)
        v_mods = setup_vanilla_mods(v_dir, install_dir, paths)
        scen = write_vanilla_harness(v_mods / HARNESS_MOD)
        print("[1/3] Running off-screen hi-res Vanilla/Space Age/Cybersyn 2 capture...")
        run_capture_session(v_dir, factorio_bin, v_cfg, v_mods, scenario=scen, timeout_s=220.0)
        v_so = v_dir / "script-output"
        meta = json.loads((v_so / "meta.json").read_text(encoding="utf-8"))
        print("  Vanilla capture meta:", meta)
        print("  Effective config [interface]:", [l for l in v_cfg.read_text(encoding="utf-8").splitlines() if "scale" in l.lower() or "interface" in l.lower()])

        # 2) Nullius save capture session (packed/compressed complementary badge tooltip)
        n_dir = Path(tmp_n)
        n_cfg = write_run_config(n_dir, install_dir)
        append_virtual_graphics_config(n_cfg)
        append_hires_ui_config(n_cfg, UI_SCALE_TARGET)
        n_mods = setup_nillus_mods(n_dir, paths)
        write_nillus_harness(n_mods / HARNESS_MOD)
        save_copy = n_dir / "nillus_3.zip"
        shutil.copy2(_test_mod.resolve_save_source("nillus_3", paths, "nillus"), save_copy)
        print("[2/3] Running off-screen hi-res Nullius packed-badge capture...")
        run_capture_session(
            n_dir, factorio_bin, n_cfg, n_mods,
            save_path=save_copy, width=NULLIUS_W, height=NULLIUS_H, timeout_s=220.0,
        )
        n_so = n_dir / "script-output"
        n_meta = json.loads((n_so / "nillus_meta.json").read_text(encoding="utf-8"))
        print("  Nullius capture meta:", n_meta)

        # 3) Composite all 4 hi-res PNGs
        print("[3/3] Compositing 4 hi-res screenshots into", MEDIA_DIR)
        bg_pump = Image.open(v_so / "bg_pump.png").convert("RGBA")
        bg_ins = Image.open(v_so / "bg_inserter.png").convert("RGBA")
        bg_split = Image.open(v_so / "bg_splitter.png").convert("RGBA")
        bg_req = Image.open(v_so / "bg_requester.png").convert("RGBA")
        bg_st = Image.open(v_so / "bg_station_comb.png").convert("RGBA")
        empty_park = v_so / "empty_park.png"

        # --- 01: Pump (filtered) + Splitter (disconnected) | Inserter (filtered) ---
        c01p, p01p, e01p = extract_our_ui_cutout(v_so / "_probe_pump.png", v_so / "shot01_pump.png", empty_park)
        c01s, p01s, e01s = extract_our_ui_cutout(v_so / "_probe_split.png", v_so / "shot01_splitter.png", empty_park)
        c01i, p01i, e01i = extract_our_ui_cutout(v_so / "_probe_ins.png", v_so / "shot01_inserter.png", empty_park)
        print(f"  shot01 cutouts: pump={c01p.size} extra={e01p}, splitter={c01s.size} extra={e01s}, inserter={c01i.size} extra={e01i}")

        left_col_w = max(c01p.width, c01s.width) + 24 + 24
        pump_tile, a01p = compose_tight_cutout_tile(
            bg_pump, c01p, p01p, e01p, "Pump", (255, 209, 102),
            min_w=left_col_w, prefer_side="bottom", callout_radius=48,
        )
        split_tile, a01s = compose_tight_cutout_tile(
            bg_split, c01s, p01s, e01s, "Splitter", (186, 155, 255),
            min_w=left_col_w, prefer_side="bottom", callout_radius=48,
        )
        left_h = pump_tile.height + 10 + split_tile.height
        ins_tile, a01i = compose_tight_cutout_tile(
            bg_ins, c01i, p01i, e01i, "Inserter", (128, 216, 255),
            min_h=left_h, prefer_side="bottom", callout_radius=42,
        )
        sz01 = join_hero_three(pump_tile, split_tile, ins_tile, MEDIA_DIR / "01-hero-context-panels.png")
        coverage_report.append(("01-hero-context-panels.png", sz01, 100.0 * (a01p + a01s + a01i) / (sz01[0] * sz01[1])))

        # --- 02: Request formulas + RMB recipe preview (Space Age) | Packed badge (Nullius) ---
        c02r, p02r, e02r = extract_our_ui_cutout(v_so / "_probe_req.png", v_so / "shot02_requester.png", empty_park)
        print(f"  shot02 requester cutout={c02r.size} extra={e02r}")
        if n_meta.get("found"):
            bg_nul = Image.open(n_so / "nillus_bg.png").convert("RGBA")
            c02n, p02n, e02n = extract_our_ui_cutout(n_so / "_probe_nillus.png", n_so / "nillus_packed.png", n_so / "nillus_empty.png")
            print(f"  shot02 nullius cutout={c02n.size} extra={e02n}")
            common_h02 = max(c02r.height, c02n.height) + 76 + 24
            left02, a02r = compose_tight_cutout_tile(
                bg_req, c02r, p02r, e02r,
                "Requester chest", (168, 230, 163), min_h=common_h02, prefer_side="top", callout_radius=40,
            )
            right02, a02n = compose_tight_cutout_tile(
                bg_nul, c02n, p02n, e02n,
                "Packed items", (255, 209, 102), min_h=common_h02, prefer_side="bottom", callout_radius=44,
            )
            sz02 = join_two_scenes(left02, right02, MEDIA_DIR / "02-presets-requests-and-packing.png")
            coverage_report.append(("02-presets-requests-and-packing.png", sz02, 100.0 * (a02r + a02n) / (sz02[0] * sz02[1])))
        else:
            left02, a02r = compose_tight_cutout_tile(
                bg_req, c02r, p02r, e02r,
                "Requester chest", (168, 230, 163), prefer_side="top", callout_radius=40,
            )
            left02.convert("RGB").save(MEDIA_DIR / "02-presets-requests-and-packing.png", optimize=True)
            coverage_report.append(("02-presets-requests-and-packing.png", left02.size, 100.0 * a02r / (left02.width * left02.height)))

        # --- 03: Cybersyn 2 station checks (misleading signal warning | block inputs & tank alert) ---
        c03a, p03a, e03a = extract_our_ui_cutout(v_so / "_probe_st.png", v_so / "shot03_nonreq.png", empty_park)
        c03b, p03b, e03b = extract_our_ui_cutout(v_so / "_probe_st.png", v_so / "shot03_stacks.png", empty_park)
        print(f"  shot03 cutouts: nonreq={c03a.size} extra={e03a}, stacks={c03b.size} extra={e03b}")
        common_h03 = max(c03a.height, c03b.height) + 24 + 24
        left03, a03a = compose_tight_cutout_tile(
            bg_st, c03a, p03a, e03a,
            None, (255, 115, 100), top_pad=24, min_h=common_h03, prefer_side="bottom", callout_radius=44,
        )
        right03, a03b = compose_tight_cutout_tile(
            bg_st, c03b, p03b, e03b,
            None, (255, 209, 102), top_pad=24, min_h=common_h03, prefer_side="top", callout_radius=44,
        )
        sz03 = join_two_scenes(left03, right03, MEDIA_DIR / "03-cybersyn-station-checks.png")
        coverage_report.append(("03-cybersyn-station-checks.png", sz03, 100.0 * (a03a + a03b) / (sz03[0] * sz03[1])))

        # --- 04: 32-bit Train Network Mask Editor (separate cutouts composed cleanly side-by-side) ---
        st_panel_img, st_panel_bbox = crop_rightmost_panel(v_so / "_probe_st.png", empty_park)
        mask_popup_img = extract_left_popup(v_so / "_probe_st.png", v_so / "shot04_mask_editor.png", empty_park, st_panel_bbox)
        gap04 = 32
        c04_w = st_panel_img.width + gap04 + mask_popup_img.width
        c04_h = max(st_panel_img.height, mask_popup_img.height)
        c04 = Image.new("RGBA", (c04_w, c04_h), (0, 0, 0, 0))
        c04.paste(st_panel_img.convert("RGBA"), (0, 0))
        mask_y = max(0, (c04_h - mask_popup_img.height) // 2)
        c04.paste(mask_popup_img, (st_panel_img.width + gap04, mask_y))
        p04 = (0, 0, st_panel_img.width, st_panel_img.height)
        e04 = (st_panel_img.width + gap04, mask_y, c04_w, mask_y + mask_popup_img.height)
        print(f"  shot04 mask_editor: panel={st_panel_img.size}, popup={mask_popup_img.size}, combined={c04.size}")
        s04_img, a04 = compose_tight_cutout_tile(
            bg_st, c04, p04, e04,
            None, (255, 209, 102),
            left_context_w=240, pad=24, top_pad=24, prefer_side="left", callout_radius=44,
        )
        s04_img.convert("RGB").save(MEDIA_DIR / "04-network-mask-editor.png", optimize=True)
        coverage_report.append(("04-network-mask-editor.png", s04_img.size, 100.0 * a04 / (s04_img.width * s04_img.height)))

        # Remove stale screenshots from the previous 5-image lineup
        for stale_name in (
            "02-presets-conditions.png",
            "03-presets-requests-and-packing.png",
            "04-cybersyn-station-checks.png",
            "05-network-mask-editor.png",
        ):
            stale_fp = MEDIA_DIR / stale_name
            if stale_fp.exists():
                stale_fp.unlink()

    print("Done! Generated hi-res screenshots (with UI area coverage):")
    for name, sz, pct in coverage_report:
        fp = MEDIA_DIR / name
        print(f"  {name}: {sz[0]}x{sz[1]} ({fp.stat().st_size // 1024} KB) — UI coverage: {pct:.1f}%")


if __name__ == "__main__":
    main()
