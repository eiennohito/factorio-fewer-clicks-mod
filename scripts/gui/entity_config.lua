-- Entity GUI mappings, connection/on-off state reading, and active filter/signal inspection.

local entity_util = require("scripts.common.entity_util")
local wire_util = require("scripts.common.wire_util")

local M = {}

M.ENTITY_GUI_MAP = {
  ["inserter"] = { gui = defines.relative_gui_type.inserter_gui, mode = "item" },
  ["pump"] = { gui = defines.relative_gui_type.pump_gui, mode = "fluid" },
  ["loader"] = { gui = defines.relative_gui_type.loader_gui, mode = "item" },
  ["loader-1x1"] = { gui = defines.relative_gui_type.loader_gui, mode = "item" },
  ["splitter"] = { gui = defines.relative_gui_type.splitter_gui, mode = "item" },
  ["lane-splitter"] = { gui = defines.relative_gui_type.splitter_gui, mode = "item" },
  ["constant-combinator"] = { gui = defines.relative_gui_type.constant_combinator_gui, mode = "both" },
}

M.GENERIC_ON_OFF_GUI_MAP = {
  ["transport-belt"] = { gui = defines.relative_gui_type.transport_belt_gui, mode = "both", generic = true },
  ["assembling-machine"] = { gui = defines.relative_gui_type.assembling_machine_gui, mode = "both", generic = true },
  ["furnace"] = { gui = defines.relative_gui_type.furnace_gui, mode = "both", generic = true },
  ["boiler"] = { gui = defines.relative_gui_type.boiler_gui, mode = "both", generic = true },
  ["mining-drill"] = { gui = defines.relative_gui_type.mining_drill_gui, mode = "both", generic = true },
  ["lamp"] = { gui = defines.relative_gui_type.lamp_gui, mode = "both", generic = true },
  ["offshore-pump"] = { gui = defines.relative_gui_type.generic_on_off_entity_gui, mode = "both", generic = true },
  ["power-switch"] = { gui = defines.relative_gui_type.power_switch_gui, mode = "both", generic = true },
  ["train-stop"] = { gui = defines.relative_gui_type.train_stop_gui, mode = "both", generic = true },
  ["agricultural-tower"] = { gui = defines.relative_gui_type.agriculture_tower_gui, mode = "both", generic = true },
  ["asteroid-collector"] = { gui = defines.relative_gui_type.asteroid_collector_gui, mode = "both", generic = true },
  ["turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["ammo-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["electric-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["fluid-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["artillery-turret"] = { gui = defines.relative_gui_type.turret_gui, mode = "both", generic = true },
  ["programmable-speaker"] = { gui = defines.relative_gui_type.programmable_speaker_gui, mode = "both", generic = true, condition_only = true },
  ["rail-signal"] = { gui = defines.relative_gui_type.rail_signal_base_gui, mode = "both", generic = true, condition_only = true, enable_field = "close_signal" },
  ["rail-chain-signal"] = { gui = defines.relative_gui_type.rail_signal_base_gui, mode = "both", generic = true, condition_only = true, enable_field = "close_signal" },
  ["wall"] = { gui = defines.relative_gui_type.wall_gui, mode = "both", generic = true, condition_only = true, enable_field = "open_gate" },
  ["land-mine"] = { gui = defines.relative_gui_type.generic_on_off_entity_gui, mode = "both", generic = true },
}

local LOGISTIC_CONTAINER_COND_MAP = {
  condition_only = true,
  enable_field = "circuit_condition_enabled",
}

--- Return the condition watch mapping for `entity`, or nil if it is not condition-watchable.
---@param entity LuaEntity
---@return table?
function M.get_cond_watch_mapping(entity)
  local etype = entity_util.effective_type(entity)
  local mapping = M.ENTITY_GUI_MAP[etype] or M.GENERIC_ON_OFF_GUI_MAP[etype]
  if mapping then
    return mapping
  end
  if etype == "logistic-container" then
    return LOGISTIC_CONTAINER_COND_MAP
  end
  return nil
end

--- Inspect circuit wire and logistic network connection state for an entity.
---@param entity LuaEntity
---@param mapping? table
---@return table
function M.read_on_off_state(entity, mapping)
  local has_wire = wire_util.has_circuit_wire(entity)
  local cb = entity.get_control_behavior() --[[@as any]]
  local circuit_enabled = false
  local circuit_cond = nil
  local logistic_enabled = false
  local logistic_cond = nil

  if cb and cb.valid then
    if mapping and mapping.enable_field then
      local ok_en, en = pcall(function() return cb[mapping.enable_field] end)
      if ok_en and en then
        circuit_enabled = true
      end
    elseif not (mapping and mapping.condition_only) then
      local ok_en, en = pcall(function() return cb.circuit_enable_disable end)
      if ok_en and en then
        circuit_enabled = true
      end
    end

    local ok_cond, cond = pcall(function() return cb.circuit_condition end)
    if ok_cond and cond then
      circuit_cond = cond
    end

    if not (mapping and mapping.condition_only) then
      local ok_len, len = pcall(function() return cb.connect_to_logistic_network end)
      if ok_len and len then
        logistic_enabled = true
      end
      local ok_lcond, lcond = pcall(function() return cb.logistic_condition end)
      if ok_lcond and lcond then
        logistic_cond = lcond
      end
    end
  end

  -- Strict connection state + fallback priority: circuit -> logistic.
  local circuit_connected = has_wire
  local logistic_connected = logistic_enabled
  local is_connected = circuit_connected or logistic_connected
  local cond_target = nil
  if circuit_connected then
    cond_target = "circuit"
  elseif logistic_connected then
    cond_target = "logistic"
  end

  return {
    has_wire = has_wire,
    circuit_connected = circuit_connected,
    logistic_connected = logistic_connected,
    is_connected = is_connected,
    circuit_enabled = circuit_enabled,
    circuit_cond = circuit_cond,
    logistic_enabled = logistic_enabled,
    logistic_cond = logistic_cond,
    cond_target = cond_target,
  }
end

--- Resolve the relative GUI mapping descriptor and effective entity type for `entity`.
---@param entity LuaEntity
---@return table?, string
function M.get_gui_mapping(entity)
  local etype = entity_util.effective_type(entity)
  local mapping = M.ENTITY_GUI_MAP[etype]
  if mapping then
    if etype == "inserter" and (entity.filter_slot_count or 0) <= 0 then
      local on_off = M.read_on_off_state(entity, mapping)
      if not on_off.is_connected then
        return nil, etype
      end
    end
    return mapping, etype
  end
  if etype == "arithmetic-combinator" or etype == "decider-combinator" then
    local ename = entity_util.effective_name(entity)
    if entity_util.is_logistics_hub_name(ename) then
      return nil, etype
    end
    local gui_type = etype == "arithmetic-combinator"
      and defines.relative_gui_type.arithmetic_combinator_gui
      or defines.relative_gui_type.decider_combinator_gui
    return { gui = gui_type, mode = "both" }, etype
  end
  if etype == "logistic-container" then
    local proto = entity.type == "entity-ghost" and entity.ghost_prototype or entity.prototype
    local lmode = proto and proto.logistic_mode or nil
    if lmode == "requester" or lmode == "buffer" then
      return {
        gui = defines.relative_gui_type.container_gui,
        mode = "item",
        logistic_mode = lmode,
        has_requests = true,
        condition_only = true,
        enable_field = "circuit_condition_enabled",
      }, etype
    elseif lmode == "storage" then
      local base_map = {
        gui = defines.relative_gui_type.container_gui,
        mode = "item",
        logistic_mode = "storage",
        condition_only = true,
        enable_field = "circuit_condition_enabled",
      }
      if (entity.filter_slot_count or 0) <= 0 then
        local on_off = M.read_on_off_state(entity, base_map)
        if not on_off.is_connected then
          return nil, etype
        end
        base_map.mode = "both"
        base_map.generic = true
        base_map.cond_target = on_off.cond_target
      end
      return base_map, etype
    else
      local base_map = {
        gui = defines.relative_gui_type.container_gui,
        mode = "both",
        logistic_mode = lmode,
        generic = true,
        condition_only = true,
        enable_field = "circuit_condition_enabled",
      }
      local on_off = M.read_on_off_state(entity, base_map)
      if not on_off.is_connected then
        return nil, etype
      end
      base_map.cond_target = on_off.cond_target
      return base_map, etype
    end
  end
  local gmap = M.GENERIC_ON_OFF_GUI_MAP[etype]
  if gmap then
    local on_off = M.read_on_off_state(entity, gmap)
    if not on_off.is_connected then
      return nil, etype
    end
    return {
      gui = gmap.gui,
      mode = (on_off.cond_target == "logistic") and "item" or gmap.mode,
      generic = true,
      condition_only = gmap.condition_only,
      enable_field = gmap.enable_field,
      cond_target = on_off.cond_target,
    }, etype
  end
  return nil, etype
end

local function mark_signal_set(set, sig, target_q)
  if sig and sig.name then
    local stype = sig.type or "item"
    local sq = sig.quality or "normal"
    if stype ~= "item" or not entity_util.is_quality_mod_active() or sq == target_q then
      set[stype .. "/" .. sig.name] = true
    end
  end
end

--- Gather active filters, requests, combinator signals, and condition state for `entity`.
---@param entity LuaEntity
---@param etype string
---@param mapping table
---@param q_sel table|string|nil
---@return table
function M.get_active_state(entity, etype, mapping, q_sel)
  local q_active = entity_util.is_quality_mod_active()
  ---@type string?
  local filter_q = "normal"
  ---@type string?
  local filter_comp = "="
  local filter_any = false
  local signal_q = "normal"
  if q_active then
    if type(q_sel) == "table" then
      filter_any = q_sel.filter_any == true
      if filter_any then
        filter_q = nil
        filter_comp = nil
      else
        filter_q = q_sel.filter_quality or "normal"
        filter_comp = q_sel.filter_comparator or "="
      end
      signal_q = q_sel.signal_quality or "normal"
    elseif type(q_sel) == "string" and q_sel ~= "" then
      filter_q = q_sel
      filter_comp = "="
      signal_q = q_sel
    end
  end
  local has_non_default_quality = false
  local active_filters = {}
  local active_quality_filters = {}
  local active_signals = {}
  local active_signal_set = {}
  local can_slot_filter = (etype ~= "logistic-container") or (mapping ~= nil and mapping.logistic_mode == "storage")
  local fcount = can_slot_filter and (entity.filter_slot_count or 0) or 0
  if fcount > 0 then
    for i = 1, fcount do
      local ok, raw = pcall(function() return entity.get_filter(i) end)
      if not ok then
        break
      end
      local fname = entity_util.extract_filter_name(raw)
      if fname then
        local fq = entity_util.extract_filter_quality(raw)
        local fcomp = entity_util.extract_filter_comparator(raw)
        if etype == "logistic-container" then
          local eff_fq = fq or "normal"
          if entity_util.is_non_default_quality(eff_fq, nil) then
            has_non_default_quality = true
          end
          if not q_active or eff_fq == signal_q then
            active_filters[fname] = true
          end
        else
          if (q_active and fq == nil) or entity_util.is_non_default_quality(fq, fcomp) then
            has_non_default_quality = true
          end
          if not q_active or (fq == filter_q and (filter_q == nil or fcomp == filter_comp)) then
            active_filters[fname] = true
          end
        end
      elseif raw ~= nil and etype ~= "logistic-container" then
        local fq = entity_util.extract_filter_quality(raw)
        local fcomp = entity_util.extract_filter_comparator(raw)
        if fq then
          has_non_default_quality = true
          active_quality_filters[(fcomp or "=") .. "/" .. fq] = true
        end
      end
    end
  end

  if (etype == "splitter" or etype == "lane-splitter") and entity.splitter_filter then
    local raw = entity.splitter_filter
    local fname = entity_util.extract_filter_name(raw)
    if fname then
      local fq = entity_util.extract_filter_quality(raw)
      local fcomp = entity_util.extract_filter_comparator(raw)
      if (q_active and fq == nil) or entity_util.is_non_default_quality(fq, fcomp) then
        has_non_default_quality = true
      end
      if not q_active or (fq == filter_q and (filter_q == nil or fcomp == filter_comp)) then
        active_filters[fname] = true
      end
    else
      local fq = entity_util.extract_filter_quality(raw)
      local fcomp = entity_util.extract_filter_comparator(raw)
      if fq then
        has_non_default_quality = true
        active_quality_filters[(fcomp or "=") .. "/" .. fq] = true
      end
    end
  end

  local fluid_filter = nil
  if etype == "pump" and (entity.fluids_count or 0) >= 1 then
    local ok, flt = pcall(function() return entity.get_fluid_filter(1) end)
    if ok and flt and flt.name then
      fluid_filter = flt.name
      active_filters[flt.name] = true
    end
  end

  local active_requests = {}
  if mapping and mapping.has_requests then
    local ok, secs_obj = pcall(function() return entity.get_logistic_sections() end)
    if ok and secs_obj and secs_obj.valid and secs_obj.sections then
      for _, sec in ipairs(secs_obj.sections) do
        if sec.active and sec.filters then
          local mult = sec.multiplier or 1
          for _, flt in ipairs(sec.filters) do
            if flt.value and (flt.value.type or "item") == "item" and flt.value.name
              and flt.min and flt.min > 0
            then
              local fq = entity_util.extract_filter_quality(flt.value) or "normal"
              if entity_util.is_non_default_quality(fq, nil) then
                has_non_default_quality = true
              end
              if fq == signal_q then
                local fname = flt.value.name
                local qty = math.floor(flt.min * mult + 0.5)
                active_requests[fname] = (active_requests[fname] or 0) + qty
                active_filters[fname] = true
              end
            end
          end
        end
      end
    end
  end

  local cb = entity.get_control_behavior() --[[@as any]]
  local circuit_enabled = false
  local circuit_cond = nil
  local cond_target = nil
  local circuit_connected = false
  local logistic_connected = false
  local is_connected = false
  if cb and cb.valid then
    if etype == "constant-combinator" then
      local sections = cb.sections
      if sections then
        for _, sec in ipairs(sections) do
          if sec.active and sec.filters then
            local mult = sec.multiplier or 1
            for _, flt in ipairs(sec.filters) do
              if flt.value and flt.value.name then
                local stype = flt.value.type or "item"
                local fq = entity_util.extract_filter_quality(flt.value) or "normal"
                if entity_util.is_non_default_quality(fq, nil) then
                  has_non_default_quality = true
                end
                if stype ~= "item" or fq == signal_q then
                  local key = stype .. "/" .. flt.value.name
                  active_signal_set[key] = true
                  local total = (active_signals[key] or 0) + math.floor((flt.min or 0) * mult + 0.5)
                  active_signals[key] = total
                end
              end
            end
          end
        end
      end
    elseif etype == "arithmetic-combinator" then
      local params = cb.parameters
      if params then
        if (params.first_signal and entity_util.is_non_default_quality(params.first_signal.quality, nil))
          or (params.second_signal and entity_util.is_non_default_quality(params.second_signal.quality, nil))
          or (params.output_signal and entity_util.is_non_default_quality(params.output_signal.quality, nil))
        then
          has_non_default_quality = true
        end
        mark_signal_set(active_signal_set, params.first_signal, signal_q)
        mark_signal_set(active_signal_set, params.second_signal, signal_q)
        mark_signal_set(active_signal_set, params.output_signal, signal_q)
      end
    elseif etype == "decider-combinator" then
      local params = cb.parameters
      if params then
        if params.conditions then
          for _, cond in ipairs(params.conditions) do
            if (cond.first_signal and entity_util.is_non_default_quality(cond.first_signal.quality, nil))
              or (cond.second_signal and entity_util.is_non_default_quality(cond.second_signal.quality, nil))
            then
              has_non_default_quality = true
            end
            mark_signal_set(active_signal_set, cond.first_signal, signal_q)
            mark_signal_set(active_signal_set, cond.second_signal, signal_q)
          end
        end
        if params.outputs then
          for _, out in ipairs(params.outputs) do
            if out.signal and entity_util.is_non_default_quality(out.signal.quality, nil) then
              has_non_default_quality = true
            end
            mark_signal_set(active_signal_set, out.signal, signal_q)
            if out.signal and (out.signal.type or "item") == "virtual" and out.signal.name
              and out.copy_count_from_input == false
            then
              local key = "virtual/" .. out.signal.name
              if active_signals[key] == nil then
                active_signals[key] = (out.constant ~= nil) and out.constant or 1
              end
            end
          end
        end
        if params.else_outputs then
          for _, out in ipairs(params.else_outputs) do
            if out.signal and entity_util.is_non_default_quality(out.signal.quality, nil) then
              has_non_default_quality = true
            end
            mark_signal_set(active_signal_set, out.signal, signal_q)
            if out.signal and (out.signal.type or "item") == "virtual" and out.signal.name
              and out.copy_count_from_input == false
            then
              local key = "virtual/" .. out.signal.name
              if active_signals[key] == nil then
                active_signals[key] = (out.constant ~= nil) and out.constant or 1
              end
            end
          end
        end
      end
    else
      local on_off = M.read_on_off_state(entity, mapping)
      circuit_connected = on_off.circuit_connected
      logistic_connected = on_off.logistic_connected
      is_connected = on_off.is_connected
      cond_target = on_off.cond_target
      if cond_target == "logistic" then
        circuit_enabled = on_off.logistic_enabled
        circuit_cond = on_off.logistic_cond
      elseif cond_target == "circuit" then
        circuit_cond = on_off.circuit_cond
        if mapping and mapping.condition_only and not mapping.enable_field then
          circuit_enabled = (circuit_cond ~= nil and circuit_cond.first_signal ~= nil)
        else
          circuit_enabled = on_off.circuit_enabled
        end
      end
      if circuit_cond and circuit_cond.first_signal and entity_util.is_non_default_quality(circuit_cond.first_signal.quality, nil) then
        has_non_default_quality = true
      end
    end
  elseif etype == "inserter" or etype == "pump" or etype == "loader" or etype == "loader-1x1" or etype == "logistic-container" or (mapping and mapping.generic) then
    local on_off = M.read_on_off_state(entity, mapping)
    circuit_connected = on_off.circuit_connected
    logistic_connected = on_off.logistic_connected
    is_connected = on_off.is_connected
    cond_target = on_off.cond_target
  end

  return {
    active_filters = active_filters,
    active_quality_filters = active_quality_filters,
    active_requests = active_requests,
    active_signals = active_signals,
    active_signal_set = active_signal_set,
    has_filter_slots = fcount > 0,
    fluid_filter = fluid_filter,
    circuit_enabled = circuit_enabled,
    circuit_cond = circuit_cond,
    cond_target = cond_target,
    circuit_connected = circuit_connected,
    logistic_connected = logistic_connected,
    is_connected = is_connected,
    has_non_default_quality = has_non_default_quality,
  }
end

--- Return true if `etype`/`mapping` supports the unified condition preset bar.
---@param etype string
---@param mapping? table
---@return boolean
function M.supports_condition_ui(etype, mapping)
  return etype == "inserter"
    or etype == "pump"
    or etype == "loader"
    or etype == "loader-1x1"
    or etype == "logistic-container"
    or (mapping ~= nil and mapping.generic == true)
end

--- Return the preset storage bucket key for `(etype, cond_target)`.
---@param etype string
---@param cond_target? string
---@return string
function M.get_preset_bucket(etype, cond_target)
  local base = (etype == "loader" or etype == "loader-1x1") and "loader" or etype
  return base .. ":" .. (cond_target or "circuit")
end

--- Return the first item filter name and quality set on `entity`, if any.
---@param entity LuaEntity
---@param etype string
---@return string?, string?
function M.find_entity_first_item_filter(entity, etype)
  if etype == "logistic-container" then
    local proto = entity.type == "entity-ghost" and entity.ghost_prototype or entity.prototype
    local lmode = proto and proto.logistic_mode or nil
    if lmode == "requester" or lmode == "buffer" then
      local ok, secs_obj = pcall(function() return entity.get_logistic_sections() end)
      if ok and secs_obj and secs_obj.valid and secs_obj.sections then
        for _, sec in ipairs(secs_obj.sections) do
          if sec.active and sec.filters then
            for _, flt in ipairs(sec.filters) do
              if flt.value and (flt.value.type or "item") == "item" and flt.value.name
                and flt.min and flt.min > 0
              then
                return flt.value.name, entity_util.extract_filter_quality(flt.value)
              end
            end
          end
        end
      end
      return nil, nil
    elseif lmode ~= "storage" then
      return nil, nil
    end
  end
  local fcount = entity.filter_slot_count or 0
  for i = 1, fcount do
    local ok, raw = pcall(function() return entity.get_filter(i) end)
    if not ok then
      break
    end
    local fname = entity_util.extract_filter_name(raw)
    if fname then
      local fq = entity_util.extract_filter_quality(raw)
      if etype == "logistic-container" and fq == nil then
        fq = "normal"
      end
      return fname, fq
    end
  end
  return nil, nil
end

---@param sig_type string
---@param sig_name string
---@return { type: string, name: string }?
local function find_requestable_replacement(sig_type, sig_name)
  if prototypes.item[sig_name] then
    return { type = "item", name = sig_name }
  end
  if prototypes.fluid[sig_name] then
    return { type = "fluid", name = sig_name }
  end
  if sig_type == "recipe" then
    local rproto = prototypes.recipe[sig_name]
    if rproto then
      local mp = rproto.main_product
      if mp and (mp.type == "item" or mp.type == "fluid") and mp.name
        and prototypes[mp.type] and prototypes[mp.type][mp.name]
      then
        return { type = mp.type, name = mp.name }
      end
      local prods = rproto.products
      if prods and #prods == 1 then
        local p = prods[1]
        if p and (p.type == "item" or p.type == "fluid") and p.name
          and prototypes[p.type] and prototypes[p.type][p.name]
        then
          return { type = p.type, name = p.name }
        end
      end
    end
  elseif sig_type == "entity" then
    local eproto = prototypes.entity[sig_name]
    local items = eproto and eproto.items_to_place_this or nil
    if items and items[1] and items[1].name and prototypes.item[items[1].name] then
      return { type = "item", name = items[1].name }
    end
  end
  return nil
end

---@param entity LuaEntity
---@return boolean
local function is_wired_to_crafter(entity)
  local visited = {}
  for _, cid in ipairs(wire_util.CIRCUIT_WIRE_IDS) do
    local ok_conn, conn = pcall(function() return entity.get_wire_connector(cid, false) end)
    if ok_conn and conn and conn.valid and (conn.connection_count or 0) > 0 then
      local nodes = wire_util.walk_network(conn, 32, { visited = visited }) --[[@as LuaWireConnector[] ]]
      for _, node in ipairs(nodes) do
        local owner = node.owner
        if owner and owner.valid and owner ~= entity then
          local otype = entity_util.effective_type(owner)
          if otype == "assembling-machine" or otype == "furnace" or otype == "rocket-silo" then
            return true
          end
        end
      end
    end
  end
  return false
end

--- Return non-item/non-fluid/non-virtual signals set in active sections of a constant combinator.
--- Positive `recipe` signals wired to a crafting machine (and not to a train logistics hub) are exempted.
---@param entity LuaEntity?
---@param has_station boolean
---@return table[]
function M.find_non_requestable_combinator_signals(entity, has_station)
  local results = {}
  if not (entity and entity.valid and entity_util.effective_type(entity) == "constant-combinator") then
    return results
  end
  local cb = entity.get_control_behavior() --[[@as LuaConstantCombinatorControlBehavior?]]
  if not (cb and cb.valid and cb.sections) then
    return results
  end

  local wired_to_crafter = nil
  for _, sec in ipairs(cb.sections) do
    if sec.valid and sec.active and sec.filters then
      local mult = sec.multiplier or 1
      for slot_idx, flt in ipairs(sec.filters) do
        if flt.value and flt.value.name then
          local stype = flt.value.type or "item"
          if stype ~= "item" and stype ~= "fluid" and stype ~= "virtual" then
            local val = (flt.min or 0) * mult
            local exempt = false
            if (not has_station) and stype == "recipe" and val > 0 then
              if wired_to_crafter == nil then
                wired_to_crafter = is_wired_to_crafter(entity)
              end
              exempt = wired_to_crafter
            end
            if not exempt then
              results[#results + 1] = {
                sec_index = sec.index,
                slot_index = slot_idx,
                type = stype,
                name = flt.value.name,
                quality = flt.value.quality,
                min = flt.min or 0,
                max = flt.max,
                display_val = math.floor(val + 0.5),
                replacement = find_requestable_replacement(stype, flt.value.name),
              }
            end
          end
        end
      end
    end
  end
  return results
end

return M
