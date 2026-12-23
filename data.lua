data:extend({
  {
    type = "custom-input",
    name = "fewer-clicks-pipette",
    key_sequence = "",
    linked_game_control = "pipette",
    consuming = "none",
  },
  {
    type = "custom-input",
    name = "fewer-clicks-pipette-alt",
    key_sequence = "ALT + Q",
    consuming = "none",
    block_modifiers = true,
  },
  {
    type = "custom-input",
    name = "fewer-clicks-confirm-gui",
    key_sequence = "",
    linked_game_control = "confirm-gui",
    consuming = "none",
  },
  {
    type = "custom-input",
    name = "fewer-clicks-cancel-gui",
    key_sequence = "",
    linked_game_control = "toggle-menu",
    consuming = "none",
  },
  {
    type = "sprite",
    name = "fewer-clicks-lmb",
    filename = "__fewer-clicks__/graphics/icons/mouse-lmb.png",
    priority = "high",
    width = 36,
    height = 48,
    scale = 0.32,
  },
  {
    type = "sprite",
    name = "fewer-clicks-rmb",
    filename = "__fewer-clicks__/graphics/icons/mouse-rmb.png",
    priority = "high",
    width = 36,
    height = 48,
    scale = 0.32,
  },
  {
    type = "sprite",
    name = "fewer-clicks-lock",
    filename = "__fewer-clicks__/graphics/icons/lock.png",
    priority = "high",
    width = 36,
    height = 48,
    scale = 0.32,
  },
  {
    type = "sprite",
    name = "fewer-clicks-mask-badge",
    filename = "__fewer-clicks__/graphics/icons/mask-badge.png",
    priority = "high",
    width = 36,
    height = 36,
  },
})

local default_styles = data.raw["gui-style"].default
default_styles["fewer_clicks_warning_slot_frame"] = {
  type = "frame_style",
  parent = "slot_button_deep_frame",
  graphical_set = {
    base = {
      position = { 85, 0 },
      corner_size = 8,
      center = { position = { 411, 25 }, size = { 1, 1 } },
      tint = { r = 0.9, g = 0.28, b = 0.28, a = 1 },
      draw_type = "outer",
    },
  },
  background_graphical_set = {
    base = {
      center = { position = { 411, 25 }, size = { 1, 1 } },
    },
  },
}

default_styles["fewer_clicks_corner_badge"] = {
  type = "frame_style",
  padding = 2,
  minimal_width = 0,
  minimal_height = 0,
  graphical_set = {
    base = {
      filename = "__fewer-clicks__/graphics/icons/badge-bg.png",
      size = 36,
    },
  },
}
