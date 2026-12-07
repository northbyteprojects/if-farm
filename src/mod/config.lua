-- Load, check and save /ifarm/config.lua (the user's file). See ARCHITECTURE.md "Config".
-- The file is a Lua chunk that returns one table. It runs in a sandbox with no functions of its own (only math, string,
-- table and a few basics), so a typo cannot do harm. Every problem found is reported, not just the first, each with the
-- field path and, when it can be found in the text, the line.
local util = require("util")
local crops = require("crops")

local config = {}

local PATH = "/ifarm/config.lua"
local LAST_GOOD = "/ifarm/config.last-good.lua"
local FACES = { north = true, south = true, east = true, west = true }

local current   -- the last cfg that passed validation

local DEFAULTS = {
  storage = "lp",
  pollSeconds = 10,
  drawerStacksPerSlot = 8 * 16,
  guardMinutes = 1,
  modemPort = 4711,
  ae2 = { exportBuses = {} },
  redstone = {},
  spots = {},
  supplies = { mode = "manual", min = { screwdriver = 4, softMallet = 1, ductTape = 16 } },
  farms = {},
  maintGroups = {},
  robots = {},
  resources = {},
  crops = {},
  ui = { refreshSeconds = 1 },
}

local function isNum(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge end
local function isInt(v) return isNum(v) and v % 1 == 0 end

-- ---------------------------------------------------------------------------------------------- "did you mean"

local function distance(a, b)
  local la, lb = #a, #b
  if math.abs(la - lb) > 4 then return 99 end
  local prev, cur = {}, {}
  for j = 0, lb do prev[j] = j end
  for i = 1, la do
    cur[0] = i
    local ca = a:byte(i)
    for j = 1, lb do
      local cost = (ca == b:byte(j)) and 0 or 1
      cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
    end
    prev, cur = cur, prev
  end
  return prev[lb]
end

local function closeMatches(name, pool, max)
  local q = name:lower()
  local scored = {}
  for _, cand in ipairs(pool) do
    local c = cand:lower()
    local d = distance(q, c)
    if c:find(q, 1, true) or q:find(c, 1, true) then d = math.min(d, 1) end
    if d <= math.max(2, math.floor(#q / 3)) then scored[#scored + 1] = { cand, d } end
  end
  table.sort(scored, function(x, y) if x[2] ~= y[2] then return x[2] < y[2] end return x[1] < y[1] end)
  local out = {}
  for i = 1, math.min(max or 5, #scored) do out[i] = '"' .. scored[i][1] .. '"' end
  return out
end

local function didYouMean(name, pool)
  local m = closeMatches(name, pool)
  if #m == 0 then return "" end
  return " (did you mean " .. table.concat(m, ", ") .. "?)"
end

local function keyList(set)
  local keys = util.sortedKeys(set)
  return table.concat(keys, ", ")
end

-- ---------------------------------------------------------------------------------------------- checking

local function validate(raw, text)
  local errors = {}
  local lines = {}
  for l in (text .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = l end

  local function err(line, fmt, ...)
    errors[#errors + 1] = { line = line, msg = select("#", ...) > 0 and fmt:format(...) or fmt }
  end

  -- line finders: all return nil when the text gives no clue
  local function scan(pat, from, to)
    for i = from or 1, math.min(to or #lines, #lines) do
      if lines[i]:find(pat) then return i end
    end
  end
  local function quoted(s, from, to)
    local esc = s:gsub("%p", "%%%0")
    return scan('"' .. esc .. '"', from, to) or scan("'" .. esc .. "'", from, to)
  end
  local function topLine(field)
    return scan("^[ \t]?[ \t]?[ \t]?[ \t]?" .. field .. "%s*=")
  end
  local function fieldLine(field, from, to)
    if not from then return nil end
    return scan("%f[%w_]" .. field .. "%f[^%w_]%s*=", from, to or from + 40) or from
  end

  -- keys are checked against what is known, so a typo is an error and not a silently ignored setting
  local function checkKeys(t, allowed, path, line)
    for _, k in ipairs(util.sortedKeys(t)) do
      if not allowed[k] then
        err(type(k) == "string" and (scan("%f[%w_]" .. k .. "%f[^%w_]%s*=", line or 1) or line) or line,
          "%s%s: unknown field (known: %s)", path, tostring(k), keyList(allowed))
      end
    end
  end
  local function set(...)
    local s = {}
    for _, k in ipairs({ ... }) do s[k] = true end
    return s
  end

  local function typeIs(v, ty, path, line)
    if type(v) ~= ty then err(line, "%s: must be %s, not %s", path, ty == "table" and "a table { ... }" or ("a " .. ty), type(v)); return false end
    return true
  end

  local function checkNumber(v, path, line, lo, hi, int)
    if not isNum(v) then err(line, "%s: must be a number, not %s", path, type(v)); return false end
    if int and v % 1 ~= 0 then err(line, "%s: must be a whole number", path); return false end
    if (lo and v < lo) or (hi and v > hi) then
      err(line, "%s: must be %s", path, (lo and hi) and (lo .. ".." .. hi) or (lo and ("at least " .. lo) or ("at most " .. hi)))
      return false
    end
    return true
  end

  local function checkFace(v, path, line)
    if not FACES[v] then err(line, '%s: must be "north", "south", "east" or "west"', path); return false end
    return true
  end

  local function checkPos(t, path, line, opts)
    if not typeIs(t, "table", path, line) then return nil end
    local allowed = { x = true, y = true, z = true, face = true }
    if opts and opts.slots then allowed.slots = true end
    checkKeys(t, allowed, path .. ".", line)
    local ok = true
    for _, k in ipairs({ "x", "y", "z" }) do
      if t[k] == nil then err(line, "%s.%s: missing", path, k); ok = false
      elseif not checkNumber(t[k], path .. "." .. k, line) then ok = false end
    end
    if t.face ~= nil then ok = checkFace(t.face, path .. ".face", line) and ok
    elseif opts and opts.faceRequired then err(line, "%s.face: missing", path); ok = false end
    if t.slots ~= nil then ok = checkNumber(t.slots, path .. ".slots", line, 1, nil, true) and ok end
    if not ok then return nil end
    return { x = t.x, y = t.y, z = t.z, face = t.face, slots = t.slots }
  end

  local function checkColour(v, path, line)
    if type(v) ~= "string" or util.colours[v] == nil then
      err(line, "%s: must be a colour name (%s)", path, keyList(util.colours))
      return nil
    end
    return util.colours[v]
  end

  local function checkSide(v, path, line)
    if isInt(v) and v >= 0 and v <= 5 then return v end
    if type(v) == "string" and util.sides[v] then return util.sides[v] end
    err(line, "%s: must be a side number 0..5 or a side name (%s)", path, keyList(util.sides))
  end

  local cfg = {}
  if not typeIs(raw, "table", "config", 1) then return nil, errors end
  checkKeys(raw, set("storage", "pollSeconds", "drawerStacksPerSlot", "guardMinutes", "modemPort", "ae2", "redstone",
    "spots", "supplies", "farms", "maintGroups", "robots", "resources", "crops", "ui"), "", 1)

  -- scalars
  local function scalar(field, check)
    local v = raw[field]
    if v == nil then cfg[field] = DEFAULTS[field]; return end
    if check(v, topLine(field)) then cfg[field] = v else cfg[field] = DEFAULTS[field] end
  end
  scalar("storage", function(v, ln)
    if v ~= "lp" and v ~= "ae2" then err(ln, 'storage: must be "lp" or "ae2"'); return false end
    return true
  end)
  scalar("pollSeconds", function(v, ln) return checkNumber(v, "pollSeconds", ln, 1) end)
  scalar("drawerStacksPerSlot", function(v, ln) return checkNumber(v, "drawerStacksPerSlot", ln, 1, nil, true) end)
  scalar("guardMinutes", function(v, ln) return checkNumber(v, "guardMinutes", ln, 0) end)
  scalar("modemPort", function(v, ln) return checkNumber(v, "modemPort", ln, 1, 65535, true) end)

  -- ae2 / redstone / ui
  cfg.ae2 = { exportBuses = {} }
  cfg.redstone = {}
  cfg.ui = { refreshSeconds = DEFAULTS.ui.refreshSeconds }
  local ae2Buses = {}
  if raw.ae2 ~= nil then
    local ln = topLine("ae2")
    if typeIs(raw.ae2, "table", "ae2", ln) then
      checkKeys(raw.ae2, set("exportBuses", "controller", "perCall", "manageRedstone"), "ae2.", ln)
      if raw.ae2.controller ~= nil then
        if type(raw.ae2.controller) ~= "string" then err(fieldLine("controller", ln), "ae2.controller: must be the address of the me_controller / me_interface (text)")
        else cfg.ae2.controller = raw.ae2.controller end
      end
      if raw.ae2.perCall ~= nil and checkNumber(raw.ae2.perCall, "ae2.perCall", fieldLine("perCall", ln), 1, 4096, true) then
        cfg.ae2.perCall = raw.ae2.perCall
      end
      if raw.ae2.manageRedstone ~= nil then
        if type(raw.ae2.manageRedstone) ~= "boolean" then err(fieldLine("manageRedstone", ln), "ae2.manageRedstone: must be true or false")
        else cfg.ae2.manageRedstone = raw.ae2.manageRedstone end
      end
      local eb = raw.ae2.exportBuses
      if eb ~= nil and typeIs(eb, "table", "ae2.exportBuses", fieldLine("exportBuses", ln)) then
        ae2Buses = eb
      end
    end
  end
  if raw.redstone ~= nil then
    local ln = topLine("redstone")
    if typeIs(raw.redstone, "table", "redstone", ln) then
      checkKeys(raw.redstone, set("address"), "redstone.", ln)
      local a = raw.redstone.address
      if a ~= nil then
        if typeIs(a, "string", "redstone.address", fieldLine("address", ln)) then cfg.redstone.address = a end
      end
    end
  end
  if raw.ui ~= nil then
    local ln = topLine("ui")
    if typeIs(raw.ui, "table", "ui", ln) then
      checkKeys(raw.ui, set("refreshSeconds"), "ui.", ln)
      local r = raw.ui.refreshSeconds
      if r ~= nil and checkNumber(r, "ui.refreshSeconds", fieldLine("refreshSeconds", ln), 0.1) then cfg.ui.refreshSeconds = r end
    end
  end

  -- spots
  cfg.spots = {}
  if raw.spots ~= nil then
    local ln = topLine("spots")
    if typeIs(raw.spots, "table", "spots", ln) then
      for _, name in ipairs(util.sortedKeys(raw.spots)) do
        local sl = type(name) == "string" and fieldLine(name, ln, ln + 60) or ln
        local pos = checkPos(raw.spots[name], "spots." .. tostring(name), sl, { slots = true })
        if pos then cfg.spots[name] = pos end
      end
    end
  end

  -- supplies
  cfg.supplies = util.deepcopy(DEFAULTS.supplies)
  if raw.supplies ~= nil then
    local ln = topLine("supplies")
    local s = raw.supplies
    if typeIs(s, "table", "supplies", ln) then
      checkKeys(s, set("mode", "transposer", "side", "min"), "supplies.", ln)
      if s.mode ~= nil then
        local ml = fieldLine("mode", ln)
        if s.mode ~= "manual" and s.mode ~= "lp" then err(ml, 'supplies.mode: must be "manual" or "lp"') else cfg.supplies.mode = s.mode end
      end
      if s.transposer ~= nil and typeIs(s.transposer, "string", "supplies.transposer", fieldLine("transposer", ln)) then
        cfg.supplies.transposer = s.transposer
      end
      if s.side ~= nil then cfg.supplies.side = checkSide(s.side, "supplies.side", fieldLine("side", ln)) end
      if s.min ~= nil then
        local ml = fieldLine("min", ln)
        if typeIs(s.min, "table", "supplies.min", ml) then
          checkKeys(s.min, set("screwdriver", "softMallet", "ductTape"), "supplies.min.", ml)
          for _, k in ipairs({ "screwdriver", "softMallet", "ductTape" }) do
            local v = s.min[k]
            if v ~= nil and checkNumber(v, "supplies.min." .. k, fieldLine(k, ml), 0, nil, true) then cfg.supplies.min[k] = v end
          end
        end
      end
    end
  end

  -- farms
  cfg.farms = {}
  local farmByName, farmLine = {}, {}
  local farmsLn = topLine("farms")
  if raw.farms ~= nil and typeIs(raw.farms, "table", "farms", farmsLn) then
    local cursor = farmsLn or 1
    for i, f in ipairs(raw.farms) do
      local path = "farms[" .. i .. "]"
      if type(f) ~= "table" then err(cursor, "%s: must be a table { name = ..., tier = ... }", path)
      else
        -- where this farm starts in the text: its name = "..." line, searched forward from the previous farm
        local start
        if type(f.name) == "string" then
          local esc = f.name:gsub("%p", "%%%0")
          start = scan("name%s*=%s*[\"']" .. esc .. "[\"']", cursor + (i > 1 and 1 or 0)) or quoted(f.name, cursor)
        end
        start = start or cursor
        cursor = start
        farmLine[i] = start
        local stop = start + 40
        local nextName = scan("%f[%w_]name%s*=", start + 1, stop)
        if nextName then stop = nextName - 1 end
        local function fl(field) return fieldLine(field, start, stop) end

        local ok = true
        checkKeys(f, set("name", "tier", "click", "maint", "inputPipe", "exportBus", "exportSide", "exportSlots",
          "exportPerCall", "transposer", "busSide", "hatchSides", "offColour", "offSide", "disabled"), path .. ".", start)
        if type(f.name) ~= "string" or f.name == "" then
          err(fl("name"), "%s.name: must be a non-empty text", path); ok = false
        elseif farmByName[f.name] then
          err(fl("name"), '%s.name: "%s" is used twice (farm names must be unique)', path, f.name); ok = false
        end
        if f.tier == nil then err(start, "%s.tier: missing (1 = LV ... 9 = UMV)", path); ok = false
        elseif not checkNumber(f.tier, path .. ".tier", fl("tier"), 1, 9, true) then
          ok = false
        end
        local farm = { name = f.name, tier = f.tier }
        if f.click ~= nil then
          farm.click = checkPos(f.click, path .. ".click", fl("click"), { faceRequired = true })
          if not farm.click then ok = false end
        end
        if f.maint ~= nil then
          if type(f.maint) ~= "string" then err(fl("maint"), "%s.maint: must be a maintenance group name (text)", path); ok = false
          else farm.maint = f.maint end
        end
        for _, k in ipairs({ "inputPipe", "exportBus", "transposer" }) do
          if f[k] ~= nil then
            if type(f[k]) ~= "string" then err(fl(k), "%s.%s: must be text", path, k); ok = false
            else farm[k] = f[k] end
          end
        end
        if f.exportSide ~= nil then
          local es = f.exportSide
          if type(es) == "number" and es >= 0 and es <= 5 and es % 1 == 0 then farm.exportSide = es
          elseif type(es) == "string" and ({ down = 1, up = 1, north = 1, south = 1, west = 1, east = 1 })[es] then farm.exportSide = es
          else err(fl("exportSide"), '%s.exportSide: must be "down", "up", "north", "south", "west", "east" or 0..5', path); ok = false end
        end
        for _, k in ipairs({ "exportSlots", "exportPerCall" }) do
          if f[k] ~= nil then
            if checkNumber(f[k], path .. "." .. k, fl(k), 1, 4096, true) then farm[k] = f[k] else ok = false end
          end
        end
        if f.disabled ~= nil then
          if type(f.disabled) ~= "boolean" then err(fl("disabled"), "%s.disabled: must be true or false", path); ok = false
          else farm.disabled = f.disabled end
        end
        if f.busSide ~= nil then
          farm.busSide = checkSide(f.busSide, path .. ".busSide", fl("busSide"))
          if farm.busSide == nil then ok = false end
        end
        if f.hatchSides ~= nil then
          local hl = fl("hatchSides")
          if typeIs(f.hatchSides, "table", path .. ".hatchSides", hl) then
            farm.hatchSides = {}
            for j, s in ipairs(f.hatchSides) do
              local v = checkSide(s, path .. ".hatchSides[" .. j .. "]", hl)
              if v == nil then ok = false else farm.hatchSides[j] = v end
            end
          else ok = false end
        end
        if f.offColour ~= nil and f.offSide ~= nil then
          err(fl("offColour"), "%s: offColour and offSide are alternatives (bundled colour or plain side): use only one", path); ok = false
        else
          if f.offColour ~= nil then
            local c = checkColour(f.offColour, path .. ".offColour", fl("offColour"))
            if c then farm.offColour = f.offColour; farm.offColourId = c else ok = false end
          end
          if f.offSide ~= nil then
            farm.offSide = checkSide(f.offSide, path .. ".offSide", fl("offSide"))
            if farm.offSide == nil then ok = false end
          end
        end
        if type(f.name) == "string" and f.name ~= "" and not farmByName[f.name] then
          farmByName[f.name] = farm
          farm.index = i
        end
        if ok then cfg.farms[#cfg.farms + 1] = farm end
      end
    end
  end
  -- every farm that has a usable name, valid or not, so one mistake in a farm doesn't hide mistakes that refer to it
  local allFarms, farmNames = {}, {}
  for name, f in pairs(farmByName) do allFarms[#allFarms + 1] = f; farmNames[#farmNames + 1] = name end
  table.sort(allFarms, function(a, b) return a.index < b.index end)
  table.sort(farmNames)

  -- AE2 export buses are given per farm
  for _, k in ipairs(util.sortedKeys(ae2Buses)) do
    local ln = type(k) == "string" and quoted(k, topLine("ae2") or 1) or nil
    if type(k) ~= "string" or not farmByName[k] then
      err(ln, "ae2.exportBuses[%s]: no farm with that name%s", tostring(k), type(k) == "string" and didYouMean(k, farmNames) or "")
    else
      local v = ae2Buses[k]
      if type(v) == "string" then
        cfg.ae2.exportBuses[k] = v
      elseif type(v) == "table" then
        -- { addr = "...", side = "up" } or { "...", "up" }
        local addr, side = v.addr or v[1], v.side
        if side == nil then side = v[2] end
        local good = true
        if type(addr) ~= "string" then err(ln, "ae2.exportBuses[%s]: addr must be the address of the export bus (text)", k); good = false end
        local sv
        if side ~= nil then
          if (isInt(side) and side >= 0 and side <= 5) or (type(side) == "string" and util.dirs[side]) then sv = side
          else err(ln, '%s: side must be "down", "up", "north", "south", "west", "east" or 0..5', "ae2.exportBuses[" .. k .. "]"); good = false end
        end
        if good then cfg.ae2.exportBuses[k] = { addr = addr, side = sv } end
      else
        err(ln, "ae2.exportBuses[%s]: must be the address of the export bus (text) or { addr = ..., side = ... }", k)
      end
    end
  end
  for _, f in ipairs(cfg.farms) do
    local b = cfg.ae2.exportBuses[f.name]
    if type(b) == "table" then
      f.exportBus = f.exportBus or b.addr
      if f.exportSide == nil then f.exportSide = b.side end
    else
      f.exportBus = f.exportBus or b
    end
  end

  -- maintenance groups
  cfg.maintGroups = {}
  local mgLn = topLine("maintGroups")
  local groupNames, groupColours, groupSides = {}, {}, {}
  if raw.maintGroups ~= nil and typeIs(raw.maintGroups, "table", "maintGroups", mgLn) then
    for _, g in ipairs(util.sortedKeys(raw.maintGroups)) do groupNames[#groupNames + 1] = tostring(g) end
    for _, g in ipairs(util.sortedKeys(raw.maintGroups)) do
      local t = raw.maintGroups[g]
      local path = "maintGroups." .. tostring(g)
      local gl
      if type(g) == "string" then
        gl = scan("%f[%w_]" .. g:gsub("%p", "%%%0") .. "%f[^%w_]%s*=", mgLn or 1) or quoted(g, mgLn or 1)
      end
      gl = gl or mgLn
      if type(g) ~= "string" or g == "" then err(gl, "%s: group names must be text", path)
      elseif typeIs(t, "table", path, gl) then
        local gstop = gl and (gl + 12) or nil
        checkKeys(t, set("farms", "spot", "colour", "side"), path .. ".", gl)
        local grp = { farms = {} }
        local ok = true
        if t.farms == nil then err(gl, "%s.farms: missing (list the farms that share this maintenance hatch)", path); ok = false
        elseif typeIs(t.farms, "table", path .. ".farms", fieldLine("farms", gl, gstop)) then
          local fl = fieldLine("farms", gl, gstop)
          local seen = {}
          for j, name in ipairs(t.farms) do
            if type(name) ~= "string" or not farmByName[name] then
              err(fl, "%s.farms[%d]: %s is not a farm%s", path, j, type(name) == "string" and ('"' .. name .. '"') or tostring(name),
                type(name) == "string" and didYouMean(name, farmNames) or "")
              ok = false
            elseif seen[name] then
              err(fl, '%s.farms[%d]: "%s" is listed twice', path, j, name); ok = false
            else
              seen[name] = true
              grp.farms[#grp.farms + 1] = name
            end
          end
        else ok = false end
        if t.spot == nil then
          -- fine at load: the spot may come from spots["maint:<group>"]; a job without any spot fails with an alert
        else
          grp.spot = checkPos(t.spot, path .. ".spot", fieldLine("spot", gl, gstop), { faceRequired = true })
          if not grp.spot then ok = false end
        end
        if t.colour ~= nil and t.side ~= nil then
          err(fieldLine("colour", gl, gstop), "%s: colour and side are alternatives (bundled colour or plain side): use only one", path); ok = false
        elseif t.colour == nil and t.side == nil then
          err(gl, "%s.colour: missing (the receiver's colour on the bundled cable; or side = ... for a plain redstone side)", path); ok = false
        elseif t.colour ~= nil then
          local c = checkColour(t.colour, path .. ".colour", fieldLine("colour", gl, gstop))
          if c then grp.colour = t.colour; grp.colourId = c; groupColours[g] = t.colour else ok = false end
        else
          grp.side = checkSide(t.side, path .. ".side", fieldLine("side", gl, gstop))
          if grp.side == nil then ok = false else groupSides[g] = grp.side end
        end
        if ok then cfg.maintGroups[g] = grp end
      end
    end
  end

  -- farm.maint against the groups (both directions), then colour clashes on the one bundled cable
  for _, f in ipairs(allFarms) do
    local fl = farmLine[f.index]
    if f.maint ~= nil then
      if raw.maintGroups == nil or raw.maintGroups[f.maint] == nil then
        err(fieldLine("maint", fl, fl and fl + 40) or fl, "farms[%d].maint: no maintenance group named \"%s\"%s (known groups: %s)", f.index, f.maint,
          didYouMean(f.maint, groupNames), #groupNames > 0 and table.concat(groupNames, ", ") or "none defined")
      end
    end
  end
  for _, g in ipairs(util.sortedKeys(cfg.maintGroups)) do
    local grp = cfg.maintGroups[g]
    for _, name in ipairs(grp.farms) do
      local f = farmByName[name]
      if f.maint ~= nil and f.maint ~= g then
        err(nil, 'maintGroups.%s.farms: farm "%s" is listed here but its maint is "%s"', g, name, f.maint)
      elseif f.maint == nil then
        f.maint = g
      end
    end
  end
  for _, f in ipairs(allFarms) do
    local grp = f.maint and cfg.maintGroups[f.maint]
    if grp then
      local listed = false
      for _, n in ipairs(grp.farms) do if n == f.name then listed = true end end
      if not listed then grp.farms[#grp.farms + 1] = f.name end
    end
  end
  do
    local used = {}
    local function claim(colour, who)
      if used[colour] then err(nil, 'colour "%s" is used by both %s and %s (each signal needs its own colour on the cable)', colour, used[colour], who)
      else used[colour] = who end
    end
    for _, g in ipairs(util.sortedKeys(groupColours)) do claim(groupColours[g], "maintGroups." .. g) end
    for _, f in ipairs(allFarms) do if f.offColour then claim(f.offColour, "farm " .. f.name .. " (offColour)") end end
    -- plain sides: one signal per side
    local sideUsed = {}
    local function claimSide(side, who)
      if sideUsed[side] then err(nil, "side %d is used by both %s and %s (each signal needs its own side)", side, sideUsed[side], who)
      else sideUsed[side] = who end
    end
    for _, g in ipairs(util.sortedKeys(groupSides)) do claimSide(groupSides[g], "maintGroups." .. g) end
    for _, f in ipairs(allFarms) do if f.offSide then claimSide(f.offSide, "farm " .. f.name .. " (offSide)") end end
  end

  -- spots for farm clicks and maintenance hatches: "click:<farm>", "maint:<group>"
  for _, name in ipairs(util.sortedKeys(cfg.spots)) do
    local kind, rest = tostring(name):match("^(%a+):(.+)$")
    local sl = quoted(tostring(name), topLine("spots") or 1)
    if kind == "click" or kind == "maint" then
      local known = kind == "click" and farmByName[rest] or (kind == "maint" and type(raw.maintGroups) == "table" and raw.maintGroups[rest])
      if not known then
        err(sl, 'spots["%s"]: no %s with that name%s', name, kind == "click" and "farm" or "maintenance group",
          kind == "click" and didYouMean(rest, farmNames) or didYouMean(rest, groupNames))
      elseif not cfg.spots[name].face then
        err(sl, 'spots["%s"].face: missing (the direction the robot looks at the %s)', name, kind == "click" and "controller" or "maintenance hatch")
      end
    end
  end

  -- robots
  cfg.robots = {}
  if raw.robots ~= nil then
    local ln = topLine("robots")
    if typeIs(raw.robots, "table", "robots", ln) then
      local seen = {}
      for i, a in ipairs(raw.robots) do
        if type(a) ~= "string" or a == "" then err(ln, "robots[%d]: must be a robot address (text)", i)
        elseif seen[a] then err(quoted(a, ln or 1) or ln, 'robots[%d]: "%s" is listed twice', i, a)
        else seen[a] = true; cfg.robots[#cfg.robots + 1] = a end
      end
    end
  end

  -- resources: display names -> item keys; percentages -> counts
  cfg.resources = {}
  cfg.resourceNames = {}
  local names
  local function allNames()
    names = names or crops.itemNames()
    return names
  end
  local drawer = cfg.drawerStacksPerSlot
  local function capacity(key)
    local it = crops.item(key)
    return drawer * ((it and it.stack) or 64)
  end
  if raw.resources ~= nil then
    local rl = topLine("resources")
    if typeIs(raw.resources, "table", "resources", rl) then
      for _, name in ipairs(util.sortedKeys(raw.resources)) do
        local v = raw.resources[name]
        local path = "resources[" .. tostring(name) .. "]"
        local ln = type(name) == "string" and quoted(name, rl or 1) or rl
        local key
        if type(name) ~= "string" then err(ln, "%s: names must be text", path)
        elseif crops.item(name) then key = name   -- an item key is accepted as well
        else
          key = crops.itemByName(name)
          if not key then err(ln, '%s: no item called "%s" in the crop data%s', path, name, didYouMean(name, allNames())) end
        end
        if key and typeIs(v, "table", path, ln) then
          checkKeys(v, set("min", "stop", "priority"), path .. ".", ln)
          local cap = capacity(key)
          local res, ok = { min = 0, stop = cap, priority = 50, name = (crops.item(key) or {}).name or name }, true
          local function amount(field)
            local x = v[field]
            if x == nil then return end
            local fl = fieldLine(field, ln, ln + 3)
            local n
            if type(x) == "string" then
              local pct = x:match("^%s*(%d+%.?%d*)%s*%%%s*$")
              if not pct then
                err(fl, '%s.%s: "%s" is not a number or a percentage like "5%%"', path, field, x); ok = false; return
              end
              pct = tonumber(pct)
              if pct > 100 then err(fl, "%s.%s: a percentage can't be over 100", path, field); ok = false; return end
              n = math.floor(cap * pct / 100)
            elseif checkNumber(x, path .. "." .. field, fl, 0) then n = math.floor(x)
            else ok = false; return end
            res[field] = n
          end
          amount("min"); amount("stop")
          if v.priority ~= nil then
            if checkNumber(v.priority, path .. ".priority", fieldLine("priority", ln, ln + 3)) then res.priority = v.priority else ok = false end
          end
          if ok and res.stop < res.min then
            err(ln, "%s: stop (%d) is below min (%d); stop is where making more ends, so it must be at least min", path, res.stop, res.min)
            ok = false
          end
          if ok then
            if cfg.resources[key] then
              err(ln, '%s: "%s" is the same item as "%s" listed above', path, name, cfg.resources[key].name)
            else
              res.configured = true
              cfg.resources[key] = res
            end
          end
        end
      end
    end
  end

  -- per crop overrides, keyed by crop display name; also reachable by crop id in cfg.cropOverrides
  cfg.crops = {}
  cfg.cropOverrides = {}
  if raw.crops ~= nil then
    local cl = topLine("crops")
    if typeIs(raw.crops, "table", "crops", cl) then
      local cropNames
      for _, name in ipairs(util.sortedKeys(raw.crops)) do
        local v = raw.crops[name]
        local path = "crops[" .. tostring(name) .. "]"
        local ln = type(name) == "string" and quoted(name, cl or 1) or cl
        local id = type(name) == "string" and crops.byName(name)
        if not id then
          if not cropNames then
            cropNames = {}
            for _, cid in ipairs(crops.ids()) do cropNames[#cropNames + 1] = crops.get(cid).name end
          end
          err(ln, '%s: no crop called "%s"%s', path, tostring(name), type(name) == "string" and didYouMean(name, cropNames) or "")
        elseif typeIs(v, "table", path, ln) then
          checkKeys(v, set("guardMinutes", "disabled"), path .. ".", ln)
          local o, ok = {}, true
          if v.guardMinutes ~= nil then
            if checkNumber(v.guardMinutes, path .. ".guardMinutes", fieldLine("guardMinutes", ln, ln + 3), 0) then o.guardMinutes = v.guardMinutes else ok = false end
          end
          if v.disabled ~= nil then
            if type(v.disabled) ~= "boolean" then err(fieldLine("disabled", ln, ln + 3), "%s.disabled: must be true or false", path); ok = false
            else o.disabled = v.disabled end
          end
          if ok then cfg.crops[name] = o; cfg.cropOverrides[id] = o end
        end
      end
    end
  end

  if #errors > 0 then return nil, errors end
  return cfg
end

-- ---------------------------------------------------------------------------------------------- public

-- Runs the text in a sandbox and checks what it returns. Returns cfg or nil, errors.
local function parse(text)
  local env = { math = math, string = string, table = table, tostring = tostring, tonumber = tonumber,
                pairs = pairs, ipairs = ipairs, type = type, select = select, next = next }
  local chunk, perr = load(text, "=config", "t", env)
  if not chunk then
    local line, msg = tostring(perr):match("^config:(%d+): (.*)$")
    return nil, { { line = tonumber(line), msg = "syntax error: " .. (msg or tostring(perr)) } }
  end
  local ok, res = pcall(chunk)
  if not ok then
    local line, msg = tostring(res):match("^config:(%d+): (.*)$")
    return nil, { { line = tonumber(line), msg = "error while reading the file: " .. (msg or tostring(res)) } }
  end
  local okv, cfg, errs = pcall(validate, res, text)
  if not okv then
    return nil, { { msg = "internal error while checking the config: " .. tostring(cfg) } }
  end
  if not cfg then return nil, errs end
  return cfg
end

function config.read()
  local text, e = rt.fs:read(PATH)
  if not text then return nil, e end
  return text
end

function config.lastGood()
  return rt.fs:read(LAST_GOOD)
end

function config.load(text)
  local fromFile = text == nil
  if fromFile then
    local e
    text, e = config.read()
    if not text then
      return nil, { { msg = "cannot read " .. PATH .. ": " .. tostring(e) } }
    end
  end
  local cfg, errs = parse(text)
  if not cfg then return nil, errs end
  current = cfg
  if fromFile and rt.fs:read(LAST_GOOD) ~= text then
    local ok, e = rt.fs:writeAtomic(LAST_GOOD, text)
    if ok == nil and e then log.warn("config: could not write last-good copy: %s", tostring(e)) end
  end
  return cfg
end

function config.get() return current end

function config.save(text)
  if type(text) ~= "string" then return nil, { { msg = "config text must be a string" } } end
  local cfg, errs = parse(text)
  if not cfg then return nil, errs end
  local ok, e = rt.fs:writeAtomic(PATH, text)
  if ok == nil and e then return nil, { { msg = "could not write " .. PATH .. ": " .. tostring(e) } } end
  local ok2, e2 = rt.fs:writeAtomic(LAST_GOOD, text)
  if ok2 == nil and e2 then log.warn("config: could not write last-good copy: %s", tostring(e2)) end
  current = cfg
  return true
end

-- An item with no entry in resources has stop = 0: nothing is wanted of it. configured says which case it is.
function config.resource(itemKey)
  local r = current and current.resources[itemKey]
  if r then return { min = r.min, stop = r.stop, priority = r.priority, configured = true } end
  return { min = 0, stop = 0, priority = 0, configured = false }
end

function config.capacity(itemKey)
  local it = crops.item(itemKey)
  local drawer = (current and current.drawerStacksPerSlot) or DEFAULTS.drawerStacksPerSlot
  return drawer * ((it and it.stack) or 64)
end

-- Per crop settings with the global guard filled in: { guardMinutes = n, disabled = bool }
function config.crop(id)
  local o = current and current.cropOverrides[id] or {}
  local g = o.guardMinutes
  if g == nil then g = current and current.guardMinutes or DEFAULTS.guardMinutes end
  return { guardMinutes = g, disabled = o.disabled == true }
end

return config
