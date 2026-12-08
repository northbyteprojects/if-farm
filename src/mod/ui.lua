-- Status screen: seven pages, keyboard and touch. Every call into another module goes through call(), so a
-- module that is missing or errors shows "n/a" on the page instead of taking the screen down.
local screen = require("screen")
local editor = require("editor")

local ui = {}

local CONFIG_PATH = "/ifarm/config.lua"
local TABS = { "Overview", "Resources", "Seeds", "Jobs", "Alerts", "Setup", "Config" }
local REQUIRED_SPOTS = { "base", "charger", "toolboxCharger", "supply", "refill" }
local DIRS = { [2] = "north", [3] = "south", [4] = "west", [5] = "east" }

local S = { page = 1, sel = {}, scroll = {}, edit = nil, msg = nil, msgUntil = 0, confirm = nil, errMode = nil,
            ctrl = false, hits = {}, srcRobot = 1, logOff = 0, version = nil, updateMsg = nil, wasEditor = false,
            cells = nil, started = false, drive = nil, comps = nil }

local draw   -- defined below; the drive tasks redraw through it

------------------------------------------------------------------ helpers

-- call(module, function, ...) -> true, results... | false, err. Never throws.
local function call(mod, fn, ...)
  local okr, m = pcall(require, mod)
  if not okr or type(m) ~= "table" or type(m[fn]) ~= "function" then return false, "n/a" end
  local r = table.pack(pcall(m[fn], ...))
  if not r[1] then return false, tostring(r[2]) end
  return true, table.unpack(r, 2, r.n)
end

local function now() return (rt and rt.now and rt.now()) or 0 end

local function fmtCount(n)
  if type(n) ~= "number" then return "n/a" end
  local function s(v, suf) local t = string.format("%.1f", v):gsub("%.0$", ""); return t .. suf end
  if n >= 1e6 then return s(n / 1e6, "M") end
  if n >= 1e4 then return s(n / 1e3, "k") end
  return string.format("%d", math.floor(n + 0.5))
end

local function fmtTime(sec)
  if type(sec) ~= "number" or sec < 0 then return "-" end
  sec = math.floor(sec)
  if sec >= 3600 then return string.format("%dh%02dm", sec // 3600, sec % 3600 // 60) end
  if sec >= 60 then return string.format("%dm%02ds", sec // 60, sec % 60) end
  return sec .. "s"
end

local function short(addr) return addr and tostring(addr):sub(1, 8) or "?" end

local function setMsg(text, level, secs)
  S.msg = { text = text, level = level }
  S.msgUntil = now() + (secs or 6)
end

local function cfg()
  local ok, c = call("config", "get")
  if ok and type(c) == "table" then return c end
  return nil
end

local function readConfigText()
  local ok, t = pcall(function() return rt.fs:read(CONFIG_PATH) end)
  if ok and type(t) == "string" then return t end
  return nil
end

-- the config text for drawing: read once, again after a save (config_reloaded); with the raw field texts looked up in
-- it ("5%" for a min or stop). Edits still read the file itself.
local cfgText, rawFields
local function cachedConfigText()
  if not cfgText then cfgText, rawFields = readConfigText() or false, nil end
  return cfgText or nil
end

local function itemName(key)
  local ok, it = call("crops", "item", key)
  if ok and type(it) == "table" and it.name then return it.name end
  return key
end

local function cropName(id)
  local ok, c = call("crops", "get", id)
  if ok and type(c) == "table" and c.name then return c.name end
  if not id then return "-" end
  return (tostring(id):gsub("^cropsnh:", ""))
end

local function stockCount(key)
  local ok, n = call("stock", "count", key)
  if ok and type(n) == "number" then return n end
  return nil
end

local function list(v) return type(v) == "table" and v or {} end

------------------------------------------------------------------ config text editing
-- The config is the user's own file, with comments. These helpers change one value or add one entry and leave
-- everything else byte for byte as it was.

-- Index of the "}" matching the "{" at i, skipping strings and comments.
local function matchBrace(text, i)
  local depth, p, n = 0, i, #text
  while p <= n do
    local c = text:sub(p, p)
    if c == '"' or c == "'" then
      p = p + 1
      while p <= n do
        local d = text:sub(p, p)
        if d == "\\" then p = p + 1 elseif d == c then break end
        p = p + 1
      end
    elseif c == "-" and text:sub(p, p + 1) == "--" then
      local e = text:find("\n", p, true)
      if not e then return nil end
      p = e
    elseif c == "{" then depth = depth + 1
    elseif c == "}" then
      depth = depth - 1
      if depth == 0 then return p end
    end
    p = p + 1
  end
  return nil
end

-- First "<keyPat> = {" at or after init and before limit that is not inside a comment. -> open, close
local function findTable(text, init, limit, keyPat)
  local pos = init
  while true do
    local s, e = text:find(keyPat .. "%s*=%s*{", pos)
    if not s or s > limit then return nil end
    local ls, p = 0, 1
    while true do
      local nl = text:find("\n", p, true)
      if not nl or nl >= s then break end
      ls = nl; p = nl + 1
    end
    if not text:sub(ls + 1, s - 1):find("%-%-") then
      local close = matchBrace(text, e)
      if close then return e, close end
      return nil
    end
    pos = s + 1
  end
end

local function esc(s) return (s:gsub("%p", "%%%0")) end

local function nameKey(name) return "%[%s*[\"']" .. esc(name) .. "[\"']%s*%]" end
local function idKey(name) return "%f[%w_]" .. esc(name) .. "%f[^%w_]" end

-- End (exclusive) of a simple value starting at index i of body.
local function valueEnd(body, i)
  local ve = #body + 1
  for _, pat in ipairs({ ",", "}", "\n", "--" }) do
    local f = body:find(pat, i, true)
    if f and f < ve then ve = f end
  end
  return ve
end

local function bodyGet(body, field)
  local s, e = body:find(idKey(field) .. "%s*=%s*")
  if not s then return nil end
  return (body:sub(e + 1, valueEnd(body, e + 1) - 1):gsub("%s+$", ""))
end

local function bodySet(body, field, lit)
  local s, e = body:find(idKey(field) .. "%s*=%s*")
  if s then
    local vend = valueEnd(body, e + 1) - 1
    while vend > e and body:sub(vend, vend):match("%s") do vend = vend - 1 end
    return body:sub(1, e) .. lit .. body:sub(vend + 1)
  end
  local trimmed = body:gsub("%s+$", "")
  local tail = body:sub(#trimmed + 1)
  local sep = (trimmed == "" or trimmed:match(",$")) and " " or ", "
  return trimmed .. sep .. field .. " = " .. lit .. tail
end

local function resourceRegion(text, name)
  local ro, rc = findTable(text, 1, #text, idKey("resources"))
  if not ro then return nil, "no resources table in the config" end
  local eo, ec = findTable(text, ro + 1, rc, nameKey(name))
  if not eo then return nil, "resource " .. name .. " not found in the config text" end
  return eo, ec
end

-- Every resource entry's raw field text, read in one pass over the resources table: name -> { min = "5%", ... }.
-- The Resources page uses it for drawing (a lookup per row and field rescanned the whole file: with ~200 entries
-- that took OpenComputers past its "too long without yielding" limit).
local function resourceIndex(text)
  local idx = {}
  local ro, rc = findTable(text, 1, #text, idKey("resources"))
  if not ro then return idx end
  local body = text:sub(ro + 1, rc - 1)
  for line in body:gmatch("[^\n]+") do
    local code = line:gsub("%-%-.*$", "")
    local name, inner = code:match('^%s*%[%s*"(.-)"%s*%]%s*=%s*(%b{})')
    if not name then name, inner = code:match("^%s*%[%s*'(.-)'%s*%]%s*=%s*(%b{})") end
    if not name then name, inner = code:match("^%s*([%a_][%w_]*)%s*=%s*(%b{})") end
    if name then
      name = name:gsub("\\(.)", "%1")
      local e = inner:sub(2, -2)
      idx[name] = { min = bodyGet(e, "min"), stop = bodyGet(e, "stop"), priority = bodyGet(e, "priority") }
    end
  end
  return idx
end

local function getResourceField(text, name, field)
  local eo, ec = resourceRegion(text, name)
  if not eo then return nil end
  return bodyGet(text:sub(eo + 1, ec - 1), field)
end

local function setResourceField(text, name, field, lit)
  local eo, ec = resourceRegion(text, name)
  if not eo then return nil, ec end
  return text:sub(1, eo) .. bodySet(text:sub(eo + 1, ec - 1), field, lit) .. text:sub(ec)
end

-- Append one entry ("addr" or name = {...}) to the table at open..close.
local function appendEntry(text, open, close, entry)
  local body = text:sub(open + 1, close - 1)
  local trimmed = body:gsub("%s+$", "")
  local tail = body:sub(#trimmed + 1)
  local newbody
  if body:find("\n") then
    local ind = body:match("\n([ \t]*)%S") or "    "
    local comma = (trimmed == "" or trimmed:match(",$")) and "" or ","
    if not tail:find("\n") then tail = "\n" end
    newbody = trimmed .. comma .. "\n" .. ind .. entry .. "," .. tail
  elseif trimmed == "" then
    newbody = " " .. entry .. " "
  else
    newbody = trimmed .. ", " .. entry .. (tail ~= "" and tail or " ")
  end
  return text:sub(1, open) .. newbody .. text:sub(close)
end

local function addRobotText(text, addr)
  local o, c = findTable(text, 1, #text, idKey("robots"))
  if not o then return nil, "no robots table in the config" end
  if text:sub(o, c):find(addr, 1, true) then return nil, "already registered" end
  return appendEntry(text, o, c, '"' .. addr .. '"')
end

local function spotLiteral(spot)
  local t = string.format("{ x = %d, y = %d, z = %d", spot.x, spot.y, spot.z)
  if spot.face then t = t .. string.format(', face = "%s"', spot.face) end
  if spot.slots then t = t .. string.format(", slots = %d", spot.slots) end
  return t .. " }"
end

-- Names like click:F1 or maint:M1 are not identifiers: they are written ["click:F1"] = { ... }.
local function setSpotText(text, name, spot)
  local o, c = findTable(text, 1, #text, idKey("spots"))
  if not o then return nil, "no spots table in the config" end
  local plain = name:match("^[%a_][%w_]*$") ~= nil
  local eo, ec = findTable(text, o + 1, c, plain and idKey(name) or nameKey(name))
  if eo then return text:sub(1, eo - 1) .. spotLiteral(spot) .. text:sub(ec + 1) end
  return appendEntry(text, o, c, (plain and name or ('["' .. name .. '"]')) .. " = " .. spotLiteral(spot))
end

local function saveConfigText(text)
  local ok, r, errs = call("config", "save", text)
  if ok and r == true then
    cfgText = nil
    if rt and rt.emit then rt.emit("config_reloaded") end
    return true
  end
  if not ok then return nil, tostring(r) end
  local e = type(errs) == "table" and errs[1] or nil
  return nil, e and ((e.line and ("line " .. e.line .. ": ") or "") .. tostring(e.msg)) or "rejected"
end

-- Apply f(text) -> newText | nil, err to the config file text and save it.
local function editConfig(f)
  local text = readConfigText()
  if not text then return nil, "cannot read " .. CONFIG_PATH end
  local nt, err = f(text)
  if not nt then return nil, err end
  return saveConfigText(nt)
end

ui._text = { setResourceField = setResourceField, getResourceField = getResourceField, addRobotText = addRobotText,
             setSpotText = setSpotText }

------------------------------------------------------------------ editor entry

local function openEditor(errors)
  local function onSave(text)
    local ok, r, errs = call("config", "save", text)
    if ok and r == true then
      if rt and rt.emit then rt.emit("config_reloaded") end
      if S.errMode then
        -- main.lua never started the other modules (the config was bad at boot): restart the computer
        S.errMode = nil
        setMsg("Config OK, restarting...", "ok", 10)
        rt.spawn("ui-restart", function()
          rt.sleep(2)
          if computer and computer.shutdown then computer.shutdown(true) end
        end)
        return true, "Config OK, restarting..."
      end
      return true
    end
    if not ok then return { { msg = "config.save: " .. tostring(r) } } end
    return errs or { { msg = "rejected" } }
  end
  local back = S.page
  local r, err = editor.open(CONFIG_PATH, onSave, {
    errors = errors,
    onClose = function()
      if S.page == 7 then S.page = (back ~= 7) and back or 1 end
      S.wasEditor = true
    end,
  })
  if not r then setMsg("editor: " .. tostring(err), "err") end
end

------------------------------------------------------------------ shared drawing

local function promptText(p)
  if type(p) ~= "table" then return tostring(p) end
  if p.text then return p.text end
  return string.format("Click %s: %s -> %s with a %s, then press C", tostring(p.farm or p.name or "?"),
    tostring(p.from or "?"), tostring(p.to or "?"), tostring(p.tool or "screwdriver"))
end

local function prompts()
  local ok, p = call("jobs", "manualPrompts")
  if ok and type(p) == "table" and #p > 0 then return p end
  return {}
end

local function alertCount()
  local ok, a = call("log", "alerts")
  if ok and type(a) == "table" then return #a end
  return nil
end

local function version()
  if S.version == nil then
    local ok, v = pcall(function() return rt.fs:read("/ifarm/version.txt") end)
    v = (ok and type(v) == "string") and v:gsub("%s+$", "") or ""
    S.version = (v ~= "") and v or "dev"
  end
  return S.version
end

local function clockText()
  local ok, t = pcall(os.date, "%H:%M:%S")
  if ok and t then return t end
  return fmtTime(now())
end

local RESET_TEXT = {
  soft = "SOFT RESET: turn this computer off, empty every farm into storage (seeds, sub-soil blocks, products), "
    .. "set every controller to input mode, turn the computer on, then confirm on page 6",
  hard = "HARD RESET: turn this computer off, empty every farm into storage, set every controller to input mode, take "
    .. "tools and toolboxes out of the robots, turn on, confirm on page 6, then set up again (config, robots, spots)",
}

local function resetPending()
  local ok, r = call("reset", "pending")
  return ok and type(r) == "table" and r or nil
end

local function drawHeader(w)
  local c = screen.c
  local rp = resetPending()
  if rp then
    screen.fill(1, 1, w, 1, " ", c.bannerfg, c.bannerbg)
    screen.text(2, 1, screen.pad(RESET_TEXT[rp.kind] or RESET_TEXT.soft, w - 2), c.bannerfg, c.bannerbg)
    return
  end
  local pr = prompts()
  if #pr > 0 then
    screen.fill(1, 1, w, 1, " ", c.bannerfg, c.bannerbg)
    local t = promptText(pr[1]) .. (#pr > 1 and ("  (+" .. (#pr - 1) .. " more)") or "")
    screen.text(2, 1, screen.pad(t, w - 2), c.bannerfg, c.bannerbg)
    return
  end
  screen.fill(1, 1, w, 1, " ", c.fg, c.bg)
  local n = alertCount()
  local okp, live = call("perf", "liveFree")
  local free = (okp and type(live) == "number") and live or (computer and computer.freeMemory and computer.freeMemory()) or 0
  screen.text(1, 1, " if-farm " .. version() .. "  " .. clockText(), c.fg, c.bg)
  local atext = n == nil and "alerts n/a" or (n .. (n == 1 and " alert" or " alerts"))
  local mem = "mem " .. fmtCount(free)
  screen.text(w - #mem, 1, mem, c.dim, c.bg)
  screen.text(w - #mem - #atext - 2, 1, atext, (n and n > 0) and c.warn or c.ok, c.bg)
  local _, paused = call("store", "get", "paused")
  if paused then
    local pt = " PAUSED (P resumes) "
    screen.text(w - #mem - #atext - #pt - 4, 1, pt, c.bannerfg, c.bannerbg)
  end
end

local function drawFooter(w, h, help)
  local c = screen.c
  screen.fill(1, h, w, 1, " ", c.fg, c.barbg)
  if S.msg and now() < S.msgUntil then
    local fg = S.msg.level == "err" and c.err or (S.msg.level == "ok" and c.ok or c.warn)
    screen.text(2, h, screen.pad(S.msg.text, w - 2), fg, c.barbg)
  else
    S.msg = nil
    screen.text(2, h, screen.pad(help or "", w - 2), c.dim, c.barbg)
  end
end

local function section(y, w, title)
  local c = screen.c
  screen.text(1, y, "-- " .. title .. " ", c.accent, c.bg)
  screen.hline(5 + #title, y, math.max(0, w - 5 - #title), "-", c.dim, c.bg)
end

-- Selection helpers for scrolling lists.
local function navigate(code, count, id, pageSize)
  local st = S.sel[id] or 1
  if code == 200 then st = st - 1
  elseif code == 208 then st = st + 1
  elseif code == 201 then st = st - pageSize
  elseif code == 209 then st = st + pageSize
  elseif code == 199 then st = 1
  elseif code == 207 then st = count
  else return false end
  S.sel[id] = math.max(1, math.min(st, math.max(1, count)))
  return true
end

local function scrollFor(id, count, visible)
  visible = math.max(1, visible)
  local sel = math.max(1, math.min(S.sel[id] or 1, math.max(1, count)))
  S.sel[id] = sel
  local off = S.scroll[id] or 0
  if sel <= off then off = sel - 1 elseif sel > off + visible then off = sel - visible end
  off = math.max(0, math.min(off, math.max(0, count - visible)))
  S.scroll[id] = off
  return off
end

local function levelColor(l)
  local c = screen.c
  if l == "error" then return c.err elseif l == "warn" then return c.warn end
  return c.fg
end

------------------------------------------------------------------ page 1: overview

local function robotAddrs()
  local c = cfg()
  if c and type(c.robots) == "table" and #c.robots > 0 then return c.robots end
  local ok, l = call("robots", "list")
  if ok and type(l) == "table" then return l end
  return {}
end

local function jobOf(addr)
  local ok, jl = call("jobs", "list")
  if not ok then return nil end
  for _, j in ipairs(list(jl)) do
    if j.robot == addr and (j.status == "running" or j.status == nil) then
      return j
    end
  end
  return nil
end

local function jobText(j)
  if not j then return "-" end
  return tostring(j.kind or "?") .. " " .. tostring(j.farm or j.group or j.item or "")
end

local function posText(p)
  if type(p) ~= "table" then return "-" end
  local x, y, z = p.x or p[1], p.y or p[2], p.z or p[3]
  if not x then return "-" end
  return string.format("%d,%d,%d", x, y, z)
end

local function pctText(e, m)
  if type(e) == "number" and type(m) == "number" and m > 0 then return string.format("%d%%", e * 100 // m) end
  return "-"
end

local function drawOverview(y0, y1, w)
  local c = screen.c
  local ccfg = cfg()
  local okf, names = call("farms", "list")
  local ms, maint = call("maint", "state")
  if not ms or type(maint) ~= "table" then maint = nil end
  local tierOf, groupOf = {}, {}
  if ccfg then for _, f in ipairs(list(ccfg.farms)) do tierOf[f.name] = f.tier; groupOf[f.name] = f.maint end end
  local alerts = list(select(2, call("log", "alerts")))
  local robs = robotAddrs()
  local nA = math.min(#alerts, 5)
  local nR = math.min(#robs, 6)
  local avail = y1 - y0 + 1
  local y = y0
  section(y, w, "Farms"); y = y + 1
  if not okf then
    screen.text(2, y, "farms: n/a", c.warn); y = y + 1
  else
    local rows = {}
    for _, name in ipairs(list(names)) do
      local okg, f = call("farms", "get", name)
      f = (okg and type(f) == "table") and f or {}
      local run = (f.state == "FARMING" and f.startedAt) and fmtTime(now() - f.startedAt) or "-"
      local flag, fg = "", nil
      if maint and maint.off and maint.off[name] then flag, fg = "OFF", c.err
      elseif maint and maint.groups and groupOf[name] and maint.groups[groupOf[name]] then flag, fg = "MAINT", c.warn end
      local stfg = (f.state == "FAULT") and c.err or ((f.state == "FARMING") and c.ok or nil)
      rows[#rows + 1] = { name, tostring(tierOf[name] or "-"), f.crop and cropName(f.crop) or "-", f.mode or "?",
        { f.state or "?", stfg }, fmtCount(f.seeds), run, { flag, fg } }
    end
    local maxRows = math.max(2, avail - (nA + 3) - (nR + 3) - 1)
    screen.table(1, y, {
      { title = "Farm", w = 8 }, { title = "T", w = 1 }, { title = "Crop", flex = 1 }, { title = "Mode", w = 6 },
      { title = "State", w = 9 }, { title = "Seeds", w = 6, align = "r" }, { title = "Run", w = 7, align = "r" },
      { title = "Flag", w = 5 } }, rows, { maxRows = maxRows, sel = S.sel.farm or 1 })
    y = y + 1 + math.max(1, math.min(#rows, maxRows))
    if #rows == 0 then screen.text(2, y - 1, "no farms in the config", c.dim) end
    if #rows > maxRows then screen.text(2, y, "... " .. (#rows - maxRows) .. " more farms", c.dim); y = y + 1 end
  end
  y = y + 1
  section(y, w, "Robots"); y = y + 1
  if #robs == 0 then
    screen.text(2, y, "none registered (manual click mode)", c.dim); y = y + 1
  else
    local rows = {}
    for i = 1, nR do
      local addr = robs[i]
      local ok, r = call("robots", "get", addr)
      r = (ok and type(r) == "table") and r or {}
      local j = jobOf(addr)
      rows[#rows + 1] = { short(addr), { r.online and "up" or (ok and "DOWN" or "n/a"), r.online and c.ok or c.err },
        posText(r.pos), pctText(r.energy, r.maxEnergy), (j and jobText(j)) or (r.busy and "busy" or "idle") }
    end
    screen.table(1, y, { { title = "Robot", w = 8 }, { title = "Link", w = 5 }, { title = "Position", w = 13 },
      { title = "Pwr", w = 4, align = "r" }, { title = "Job", flex = 1 } }, rows, { maxRows = nR })
    y = y + 1 + nR
  end
  y = y + 1
  if y <= y1 then
    section(y, w, "Alerts"); y = y + 1
    if #alerts == 0 then
      screen.text(2, y, "none", c.ok)
    else
      for i = 1, nA do
        if y > y1 then break end
        local a = alerts[i]
        screen.text(2, y, screen.pad("[" .. tostring(a.level) .. "] " .. tostring(a.text), w - 2), levelColor(a.level))
        y = y + 1
      end
      if #alerts > nA and y <= y1 then screen.text(2, y, "... " .. (#alerts - nA) .. " more on page 5", c.dim) end
    end
  end
end

------------------------------------------------------------------ page 2: resources

-- The Resources page's rows, built in a task a few at a time (a long list must not hold the computer past
-- OpenComputers' "too long without yielding" limit) and kept until the stock or the config changes. While a build
-- runs the page shows how far it is. rows = nil before the first build is done.
local resCache = { rows = nil, building = false, done = 0, total = 0, stale = true }

local function buildResourceRows()
  if resCache.building then return end
  resCache.building, resCache.stale = true, false
  rt.spawn("ui-resources", function()
    local ok, err = pcall(function()
      local c = cfg()
      local keys = {}
      for key in pairs(list(c and c.resources)) do keys[#keys + 1] = key end
      resCache.total, resCache.done = #keys, 0
      local rows = {}
      for i, key in ipairs(keys) do
        local spec = c.resources[key]
        local okr, res = call("config", "resource", key)
        res = (okr and type(res) == "table") and res or {}
        local okp, pc = call("seeds", "productCount", key)      -- without blocks kept back as sub-soil
        local st = (okp and type(pc) == "number") and pc or stockCount(key)
        rows[#rows + 1] = { key = key, name = itemName(key), stock = st, min = res.min or spec.min,
          stop = res.stop or spec.stop, prio = res.priority or spec.priority }
        resCache.done = i
        if i % 25 == 0 then
          if not resCache.rows and S.page == 2 then rt.idle("ui", draw) end
          rt.yield()
        end
      end
      table.sort(rows, function(a, b) return a.name < b.name end)
      resCache.rows = rows
    end)
    resCache.building = false
    if not ok then log.error("ui: resource rows: %s", tostring(err)) end
    if S.page == 2 then rt.idle("ui", draw) end
  end)
end

local function resourceRows()
  if resCache.stale and cfg() then buildResourceRows() end
  return resCache.rows
end

local FIELDS = { "min", "stop", "priority" }

local function drawResources(y0, y1, w)
  local c = screen.c
  local rows = resourceRows()
  if not rows then
    if not cfg() then screen.text(2, y0, "config: n/a", c.warn); return end
    local pct = resCache.total > 0 and math.floor(resCache.done * 100 / resCache.total) or 0
    screen.text(2, y0, string.format("Loading resources ... %d%%  (%d of %d)", pct, resCache.done, resCache.total), c.dim)
    return
  end
  if #rows == 0 then screen.text(2, y0, "no resources in the config", c.dim); return end
  local text = cachedConfigText()
  local tr = {}
  local bottom = 4
  local visible = (y1 - y0) - bottom
  local off = scrollFor("res", #rows, visible)
  S.sel.rescol = math.max(1, math.min(S.sel.rescol or 1, 3))
  for i, r in ipairs(rows) do
    local function raw(field, resolved)
      if not rawFields then rawFields = text and resourceIndex(text) or {} end
      local e = rawFields[r.name]
      local rv = e and e[field]
      if rv and rv:find("%", 1, true) then return (rv:gsub("[\"']", "")) .. "=" .. fmtCount(resolved) end
      return fmtCount(resolved)
    end
    local status, fg = "ok", nil
    if r.stock and r.min and r.stock < r.min then status, fg = "LOW", c.warn
    elseif r.stock and r.stop and r.stock >= r.stop then status, fg = "full", c.dim end
    tr[i] = { r.name, r.stock and fmtCount(r.stock) or "n/a", raw("min", r.min), raw("stop", r.stop),
      fmtCount(r.prio), { status, fg } }
  end
  local sel = S.sel.res
  local edit = nil
  if S.edit then edit = { text = S.edit.buf .. "_" } end
  local res = screen.table(1, y0, { { title = "Resource", flex = 1 }, { title = "Stock", w = 7, align = "r" },
    { title = "Min", w = 10, align = "r" }, { title = "Stop", w = 10, align = "r" }, { title = "Prio", w = 5, align = "r" },
    { title = "State", w = 5 } }, tr, { offset = off, maxRows = visible, sel = sel, selCol = S.sel.rescol + 2, edit = edit })
  S.cells = { page = 2, y0 = res.y0, xs = res.xs, ws = res.ws, off = off, n = #rows }
  -- why is the selected resource's crop (not) running
  local r = rows[sel]
  local py = y1 - bottom + 2
  screen.hline(1, py - 1, w, "-", c.dim)
  if r then
    local okc, crops = call("crops", "cropsDropping", r.key)
    local lines = {}
    if okc and type(crops) == "table" and #crops > 0 then
      for i = 1, math.min(#crops, 2) do
        local oke, t = call("planner", "explain", crops[i])
        lines[#lines + 1] = cropName(crops[i]) .. ": " .. (oke and tostring(t) or "n/a")
      end
    else
      lines[1] = okc and "no crop drops this item" or "crops: n/a"
    end
    local out = {}
    for _, l in ipairs(lines) do for _, wl in ipairs(screen.wrap(l, w - 2)) do out[#out + 1] = wl end end
    for i = 1, math.min(#out, bottom - 1) do screen.text(2, py + i - 1, out[i], c.fg) end
  end
end

local function commitEdit()
  local e = S.edit
  local buf = e.buf
  local lit
  if e.field == "priority" then
    local n = tonumber(buf)
    if not n then return nil, "priority must be a number" end
    lit = tostring(n)
  elseif buf:match("^%d+%.?%d*%%$") then lit = '"' .. buf .. '"'
  elseif tonumber(buf) then lit = tostring(math.floor(tonumber(buf)))
  else return nil, "type a number or a percentage like 5%" end
  -- stop must be at least min: a min above the stop raises the stop to it, a stop below the min lowers the min
  -- (written the same way, so "5%" stays a percentage); both are saved together
  local function amount(v)
    if not v then return nil end
    local pct = v:match("^%s*[\"']?(%d+%.?%d*)%%[\"']?%s*$")
    if pct then
      local ok, cap = call("config", "capacity", e.key)
      return (ok and tonumber(cap) or 0) * tonumber(pct) / 100
    end
    return tonumber(v)
  end
  e.adjusted = nil
  local ok, err = editConfig(function(text)
    local nt, err2 = setResourceField(text, e.name, e.field, lit)
    if not nt then return nil, err2 end
    if e.field == "min" or e.field == "stop" then
      local other = e.field == "min" and "stop" or "min"
      local ov = getResourceField(nt, e.name, other)
      local new = amount(lit)
      local cur = amount(ov)
      if e.field == "min" and cur == nil then local okc, cap = call("config", "capacity", e.key) cur = okc and cap or nil end
      if e.field == "min" and new and cur and new > cur then
        nt = setResourceField(nt, e.name, "stop", lit) or nt
        e.adjusted = "stop raised to " .. buf
      elseif e.field == "stop" and new and cur and new < cur then
        nt = setResourceField(nt, e.name, "min", lit) or nt
        e.adjusted = "min lowered to " .. buf
      end
    end
    return nt
  end)
  return ok, err
end

local function keyResources(code, char)
  local rows = resourceRows() or {}
  if S.edit then
    -- cancel: move off the field with an arrow key (Esc never arrives: Minecraft closes the screen with it).
    -- Backspace and Delete both erase the last character.
    if code == 1 or code == 200 or code == 208 or code == 203 or code == 205 then
      setMsg(S.edit.name .. " " .. S.edit.field .. " unchanged", "ok")
      S.edit = nil
    elseif (code == 28 or code == 156) and S.edit.buf == "" then
      setMsg(S.edit.name .. " " .. S.edit.field .. " unchanged", "ok")
      S.edit = nil
    elseif code == 28 or code == 156 then
      local ok, err = commitEdit()
      if ok then
        setMsg("saved " .. S.edit.name .. " " .. S.edit.field .. (S.edit.adjusted and (" (" .. S.edit.adjusted .. ")") or ""), "ok")
        S.edit = nil
      else setMsg(tostring(err), "err") end
    elseif code == 14 or code == 211 then S.edit.buf = S.edit.buf:sub(1, -2)
    elseif char and char >= 32 and char < 127 then
      local ch = string.char(char)
      if ch:match("[%d%.%%]") then S.edit.buf = S.edit.buf .. ch end
    end
    return true
  end
  if code == 203 then S.sel.rescol = math.max(1, (S.sel.rescol or 1) - 1); return true end
  if code == 205 then S.sel.rescol = math.min(3, (S.sel.rescol or 1) + 1); return true end
  if navigate(code, #rows, "res", 10) then return true end
  if code == 28 or code == 156 then
    local r = rows[S.sel.res or 1]
    if r then
      local field = FIELDS[S.sel.rescol or 1]
      local text = readConfigText()
      local cur = text and getResourceField(text, r.name, field) or ""
      -- the field starts empty; an arrow key, or Enter on an empty field, keeps the old value
      S.edit = { name = r.name, key = r.key, field = field, buf = "", was = (cur:gsub("[\"']", "")) }
      setMsg(string.format("%s %s: type the new value (was %s). Enter saves, an arrow key keeps it", r.name, field,
        S.edit.was ~= "" and S.edit.was or "not set"), "warn", 30)
    end
    return true
  end
  return false
end

------------------------------------------------------------------ page 3: seeds

local function drawSeeds(y0, y1, w)
  local c = screen.c
  local ok, targets = call("seeds", "targets")
  if not ok then screen.text(2, y0, "seeds: n/a", c.warn); return end
  -- seeds currently loaded into farms
  local inUse = {}
  local okf, names = call("farms", "list")
  if okf then
    for _, n in ipairs(list(names)) do
      local okg, f = call("farms", "get", n)
      if okg and type(f) == "table" and f.crop then inUse[f.crop] = (inUse[f.crop] or 0) + (f.seeds or 0) end
    end
  end
  local ids = {}
  for id in pairs(list(targets)) do ids[#ids + 1] = id end
  table.sort(ids, function(a, b) return cropName(a) < cropName(b) end)
  local rows = {}
  for i, id in ipairs(ids) do
    local t = targets[id]
    local okc, cr = call("crops", "get", id)
    cr = (okc and type(cr) == "table") and cr or {}
    local have = cr.seed and stockCount(cr.seed) or nil
    local soilHave, soilName = nil, "-"
    if type(cr.soil) == "table" then
      soilHave = 0
      for _, k in ipairs(cr.soil) do soilHave = soilHave + (stockCount(k) or 0) end
      soilName = cr.soilName or itemName(cr.soil[1])
    end
    local need, fg = "ok", nil
    if have and t.seeds and have < t.seeds then need, fg = "SEEDS", c.warn end
    if soilHave and t.soil and soilHave < t.soil then need, fg = (need == "ok") and "SOIL" or "BOTH", c.warn end
    rows[i] = { cropName(id), fmtCount(have) .. "/" .. fmtCount(t.seeds), fmtCount(inUse[id] or 0),
      soilName, (soilHave and (fmtCount(soilHave) .. "/" .. fmtCount(t.soil)) or "-"), { need, fg } }
  end
  if #rows == 0 then screen.text(2, y0, "no seed targets (nothing is needed yet)", c.dim); return end
  local visible = y1 - y0
  local off = scrollFor("seeds", #rows, visible)
  screen.table(1, y0, { { title = "Crop", flex = 2 }, { title = "Seeds have/target", w = 17, align = "r" },
    { title = "In use", w = 7, align = "r" }, { title = "Sub-soil", flex = 2 },
    { title = "Have/target", w = 11, align = "r" }, { title = "Make", w = 5 } }, rows,
    { offset = off, maxRows = visible, sel = S.sel.seeds })
end

------------------------------------------------------------------ page 4: jobs and robots

local function drawJobs(y0, y1, w)
  local c = screen.c
  local y = y0
  local pr = prompts()
  section(y, w, "Manual clicks"); y = y + 1
  if #pr == 0 then screen.text(2, y, "none waiting", c.dim); y = y + 1
  else
    for i, p in ipairs(pr) do
      if y > y1 - 8 then break end
      screen.text(2, y, screen.pad(i .. ". " .. promptText(p), w - 2), c.warn); y = y + 1
    end
    screen.text(2, y, "Press C to confirm the first one", c.dim); y = y + 1
  end
  y = y + 1
  section(y, w, "Queue"); y = y + 1
  local ok, jl = call("jobs", "list")
  if not ok then screen.text(2, y, "jobs: n/a", c.warn); y = y + 1
  else
    jl = list(jl)
    local rows = {}
    for i, j in ipairs(jl) do
      rows[i] = { tostring(j.id or i), tostring(j.kind or "?"), tostring(j.farm or j.group or j.item or "-"),
        tostring(j.status or "queued"), short(j.robot),
        tostring(j.priority == math.huge and "max" or j.priority or "-"), tostring(j.note or j.step or "") }
    end
    local space = math.max(3, (y1 - y) - (math.min(#robotAddrs(), 6) + 4))
    local off = scrollFor("jobs", #rows, space - 1)
    screen.table(1, y, { { title = "Id", w = 5 }, { title = "Kind", w = 8 }, { title = "Target", w = 10 },
      { title = "State", w = 9 }, { title = "Robot", w = 8 }, { title = "Prio", w = 5, align = "r" },
      { title = "Note", flex = 1 } }, rows, { offset = off, maxRows = space - 1 })
    y = y + 1 + math.max(1, math.min(#rows, space - 1))
    if #rows == 0 then screen.text(2, y - 1, "queue empty", c.dim) end
  end
  y = y + 1
  if y > y1 then return end
  section(y, w, "Robots"); y = y + 1
  local robs = robotAddrs()
  if #robs == 0 then screen.text(2, y, "none registered", c.dim); return end
  local rows = {}
  for i, addr in ipairs(robs) do
    local okr, r = call("robots", "get", addr)
    r = (okr and type(r) == "table") and r or {}
    rows[i] = { short(addr), { r.online and "up" or "DOWN", r.online and c.ok or c.err }, posText(r.pos),
      tostring(r.facing or "-"), pctText(r.energy, r.maxEnergy), jobText(jobOf(addr)), tostring(r.version or "-") }
  end
  screen.table(1, y, { { title = "Robot", w = 8 }, { title = "Link", w = 5 }, { title = "Position", w = 13 },
    { title = "Facing", w = 6 }, { title = "Pwr", w = 4, align = "r" }, { title = "Job", flex = 1 },
    { title = "Ver", w = 8 } }, rows, { maxRows = y1 - y })
end

------------------------------------------------------------------ page 5: alerts and log

local function drawAlerts(y0, y1, w)
  local c = screen.c
  local ok, alerts = call("log", "alerts")
  local y = y0
  section(y, w, "Alerts"); y = y + 1
  if not ok then screen.text(2, y, "alerts: n/a", c.warn); y = y + 1
  else
    alerts = list(alerts)
    if #alerts == 0 then screen.text(2, y, "none", c.ok); y = y + 1 end
    local maxA = math.max(2, (y1 - y0) // 3)
    for i = 1, math.min(#alerts, maxA) do
      local a = alerts[i]
      local age = type(a.since) == "number" and (" (" .. fmtTime(now() - a.since) .. ")") or ""
      screen.text(2, y, screen.pad("[" .. tostring(a.level) .. "] " .. tostring(a.text) .. age, w - 2), levelColor(a.level))
      y = y + 1
    end
    if #alerts > maxA then screen.text(2, y, "... " .. (#alerts - maxA) .. " more", c.dim); y = y + 1 end
  end
  y = y + 1
  section(y, w, "Log (Up/Down/PgUp/PgDn scroll, End = newest)"); y = y + 1
  local rows = y1 - y + 1
  local okl, lines = call("log", "lines", 500)
  if not okl then screen.text(2, y, "log: n/a", c.warn); return end
  lines = list(lines)
  local out = {}
  for _, l in ipairs(lines) do for _, wl in ipairs(screen.wrap(l, w - 1)) do out[#out + 1] = wl end end
  local maxOff = math.max(0, #out - rows)
  S.logOff = math.max(0, math.min(S.logOff, maxOff))
  local last = #out - S.logOff
  for i = 0, rows - 1 do
    local l = out[last - rows + 1 + i]
    if l then
      local fg = l:find("ERROR", 1, true) and c.err or (l:find("WARN", 1, true) and c.warn or c.fg)
      screen.text(1, y + i, l, fg)
    end
  end
end

local function keyAlerts(code)
  if code == 200 then S.logOff = S.logOff + 1
  elseif code == 208 then S.logOff = math.max(0, S.logOff - 1)
  elseif code == 201 then S.logOff = S.logOff + 10
  elseif code == 209 then S.logOff = math.max(0, S.logOff - 10)
  elseif code == 207 then S.logOff = 0
  elseif code == 199 then S.logOff = 100000
  else return false end
  return true
end

------------------------------------------------------------------ page 6: setup

local function facingName(f)
  if type(f) == "number" then return DIRS[f] end
  if type(f) == "string" then return f end
  return nil
end

local function srcRobotAddr()
  local robs = robotAddrs()
  if #robs == 0 then return nil end
  S.srcRobot = math.max(1, math.min(S.srcRobot, #robs))
  return robs[S.srcRobot]
end

local function actRegister(addr)
  local ok, err = editConfig(function(t) return addRobotText(t, addr) end)
  if ok then setMsg("registered robot " .. short(addr), "ok") else setMsg("register failed: " .. tostring(err), "err") end
end

local function actSaveSpot(name)
  local addr = srcRobotAddr()
  if not addr then setMsg("no registered robot to take the position from", "err"); return end
  local ok, r = call("robots", "get", addr)
  if not ok or type(r) ~= "table" or type(r.pos) ~= "table" then
    setMsg("robot " .. short(addr) .. " has no position yet", "err"); return
  end
  local p = r.pos
  local dv = S.driven and S.driven[addr]
  if dv and dv.pos and now() - dv.at < 60 then p = dv.pos end   -- the robot's own status may lag a recent drive
  local x, y, z = p.x or p[1], p.y or p[2], p.z or p[3]
  if not x then setMsg("robot has no position yet", "err"); return end
  local c = cfg()
  local old = c and c.spots and c.spots[name] or {}
  if not next(old) and c then   -- click:<farm> / maint:<group> fall back to farm.click / the group's spot
    local kind, rest = name:match("^(%a+):(.+)$")
    if kind == "click" then
      for _, f in ipairs(list(c.farms)) do if f.name == rest and type(f.click) == "table" then old = f.click end end
    elseif kind == "maint" then
      local g = list(c.maintGroups)[rest]
      if type(g) == "table" and type(g.spot) == "table" then old = g.spot end
    end
  end
  local face = facingName(r.facing)
  if dv and dv.facing and now() - dv.at < 60 then face = dv.facing end
  local spot = { x = math.floor(x), y = math.floor(y), z = math.floor(z), face = face or old.face,
    slots = old.slots }
  local okk, err = editConfig(function(t) return setSpotText(t, name, spot) end)
  if okk then setMsg(string.format("spot %s = %d,%d,%d %s", name, spot.x, spot.y, spot.z, tostring(spot.face or "")), "ok")
  else setMsg("save failed: " .. tostring(err), "err") end
end

-- several confirmations: each Enter on the same row shows the next warning; the last one acts. Moving off the row
-- (or any other key that changes the selection) starts again.
local function confirmSteps(id, msgs)
  if S.confirm == id then S.confirmN = (S.confirmN or 0) + 1 else S.confirm, S.confirmN = id, 1 end
  if S.confirmN > #msgs then S.confirm, S.confirmN = nil, nil; return true end
  setMsg(msgs[S.confirmN] .. string.format("  [Enter %d of %d]", S.confirmN, #msgs + 1), "warn", 15)
  return false
end

local function confirmed(id, text)
  if S.confirm == id then S.confirm = nil; return true end
  S.confirm = id
  setMsg(text .. " Press Enter again to confirm.", "warn", 8)
  return false
end

local function actUpdate(install)
  rt.spawn("ui-update", function()
    if install then
      setMsg("installing update ...", "warn", 60)
      -- call() adds its own ok in front of install's own (true | nil, reason)
      local ok, done, err = call("update", "install")
      if not ok or not done then S.updateMsg = "install: " .. tostring(ok and err or done); setMsg(S.updateMsg, "err")
      else setMsg("update installed", "ok") end
    else
      setMsg("checking for updates ...", "warn", 60)
      local ok, latest, changed = call("update", "check")
      if ok and latest then
        S.updateMsg = "latest " .. tostring(latest) .. ", " .. tostring(type(changed) == "table" and #changed or "?") .. " file(s) differ"
        setMsg(S.updateMsg, "ok", 20)
      else
        S.updateMsg = "check: " .. tostring(ok and changed or latest)
        setMsg(S.updateMsg, "err", 20)
      end
    end
  end)
end

------------------------------------------------------------------ drive mode

local FACINGS = { "north", "east", "south", "west" }
local MOVES = {   -- key code -> dx, dy, dz (absolute: north is -z, east is +x, up is +y)
  [200] = { 0, 0, -1 }, [208] = { 0, 0, 1 }, [203] = { -1, 0, 0 }, [205] = { 1, 0, 0 },
  [201] = { 0, 1, 0 }, [209] = { 0, -1, 0 },
}

local function cellOf(p)
  if type(p) ~= "table" then return nil end
  local x, y, z = p.x or p[1], p.y or p[2], p.z or p[3]
  if type(x) ~= "number" or type(y) ~= "number" or type(z) ~= "number" then return nil end
  return { x = math.floor(x), y = math.floor(y), z = math.floor(z) }
end

local function startDrive()
  local addr = srcRobotAddr()
  if not addr then setMsg("no registered robot to drive", "err"); return end
  local ok, r = call("robots", "get", addr)
  r = (ok and type(r) == "table") and r or {}
  S.drive = { addr = addr, n = S.srcRobot, busy = false, pos = nil, facing = facingName(r.facing),
              last = r.online and "ready" or "robot is not online" }
  rt.emit("robot_drive", addr, true)       -- jobs leaves a driven robot alone (no idle trips, no new jobs)
end

local function endDrive()
  if S.drive then rt.emit("robot_drive", S.drive.addr, false) end
  S.drive = nil
end

-- Run fn(d) in a task; keys are ignored until it is done.
local function driveRun(fn)
  local d = S.drive
  if not d or d.busy then return end
  d.busy = true
  d.last = "working ..."
  rt.spawn("ui-drive", function()
    local ok, err = pcall(fn, d)
    if not ok then d.last = "error: " .. tostring(err) end
    d.busy = false
    S.driven = S.driven or {}
    S.driven[d.addr] = { pos = d.pos, facing = d.facing, at = now() }
    if d.pos then rt.emit("robot_moved", d.addr, d.pos) end   -- so jobs knows where the robot now stands
    pcall(draw)
  end)
end

local function failText(res, err)
  local why = type(res) == "table" and res.why or nil
  return tostring(err or "failed") .. (why and (": " .. tostring(why)) or "")
end

-- Whole-block position of the driven robot: what the last move left, else the status the robot knows.
local function drivePos(d)
  if d.pos then return d.pos end
  local robots = require("robots")
  local ok2, res, err = robots.call(d.addr, "status", {}, 10)
  if ok2 and type(res) == "table" then
    d.facing = facingName(res.facing) or d.facing
    return cellOf(res.pos)
  end
  d.last = "no position: " .. failText(res, err)
  return nil
end

local function driveMove(m)
  driveRun(function(d)
    local p = drivePos(d)
    if not p then return end
    local to = { x = p.x + m[1], y = p.y + m[2], z = p.z + m[3] }
    local ok, res, err = require("robots").call(d.addr, "path", { steps = { to } }, 15)
    local np = type(res) == "table" and cellOf(res.pos) or nil
    if ok then
      d.pos = np or to
      -- a sideways move turns the robot that way first (the agent's path op); up and down keep its facing
      d.facing = m[1] == 1 and "east" or m[1] == -1 and "west" or m[3] == 1 and "south" or m[3] == -1 and "north"
        or d.facing
      d.last = string.format("moved to %d,%d,%d", d.pos.x, d.pos.y, d.pos.z)
    else
      d.pos = np          -- nil makes the next move ask the robot again
      d.last = failText(res, err)
    end
  end)
end

local function driveFace(delta)
  driveRun(function(d)
    local cur = d.facing
    if not cur then
      local ok, r = call("robots", "get", d.addr)
      cur = ok and type(r) == "table" and facingName(r.facing) or "north"
    end
    local i = 1
    for k, n in ipairs(FACINGS) do if n == cur then i = k end end
    local dir = FACINGS[(i - 1 + delta) % 4 + 1]
    local ok, res, err = require("robots").call(d.addr, "face", { dir = dir }, 10)
    if ok then d.facing = dir; d.last = "facing " .. dir
    else d.last = failText(res, err) end
  end)
end

-- numpad digits drive as well: 8 / 2 / 4 / 6 north, south, west, east; 9 up, 3 down
local NUMPAD_MOVES = { [56] = 200, [50] = 208, [52] = 203, [54] = 205, [57] = 201, [51] = 209 }

local function keyDrive(code, char)
  if code == 1 or code == 14 or code == 211 then endDrive(); return end
  local m = MOVES[code] or (char and NUMPAD_MOVES[char] and MOVES[NUMPAD_MOVES[char]])
  if m then driveMove(m)
  elseif char == 81 or char == 113 or char == 91 then driveFace(-1)
  elseif char == 69 or char == 101 or char == 93 then driveFace(1) end
end

local function drawDrive(y0, y1, w)
  local c = screen.c
  local d = S.drive
  local ok, r = call("robots", "get", d.addr)
  r = (ok and type(r) == "table") and r or {}
  local p = d.pos or cellOf(r.pos)
  screen.text(1, y0, screen.pad(string.format("Driving robot %d  %s", d.n or 0, d.addr), w), c.accent)
  screen.text(1, y0 + 2, "Position  " .. (p and string.format("%d,%d,%d", p.x, p.y, p.z) or "unknown")
    .. (d.pos and "" or "  (map coordinates)"), c.fg)
  screen.text(1, y0 + 3, "Facing    " .. tostring(d.facing or facingName(r.facing) or "unknown"), c.fg)
  screen.text(1, y0 + 4, "Link      " .. (r.online and "up" or "DOWN") .. string.format("   power %s",
    pctText(r.energy, r.maxEnergy)), r.online and c.ok or c.err)
  local bad = d.last:find("blocked", 1, true) or d.last:find("impossible", 1, true) or d.last:find("no ", 1, true)
  screen.text(1, y0 + 6, screen.pad("Last      " .. d.last, w), d.busy and c.warn or (bad and c.err or c.ok))
  local help = {
    "Up / Down      one block north (-z) / south (+z)",
    "Left / Right   one block west (-x) / east (+x)",
    "PgUp / PgDn    one block up / down",
    "Q or [ / E or ]  turn to the previous / next compass direction",
    "Backspace      leave drive mode (or switch page)       Numpad 8/2/4/6 move, 9 up, 3 down",
    "Keys are ignored while a move runs. impossible move = too high above ground.",
  }
  for i, l in ipairs(help) do
    if y0 + 8 + i - 1 <= y1 then screen.text(1, y0 + 8 + i - 1, screen.pad(l, w), c.dim) end
  end
end

------------------------------------------------------------------ components

local function callMethod(obj, name, ...)   -- obj.name(...) first; obj.name(obj, ...) if that raises
  local okIdx, f = pcall(function() return obj[name] end)
  if not okIdx or f == nil then return nil, "no method " .. name end
  local r = table.pack(pcall(f, ...))
  if r[1] then return table.unpack(r, 2, r.n) end
  local r2 = table.pack(pcall(f, obj, ...))
  if r2[1] then return table.unpack(r2, 2, r2.n) end
  return nil, tostring(r[2])
end

local function scanComponents()
  local rows = {}
  pcall(function()
    for addr, ctype in component.list() do rows[#rows + 1] = { addr = addr, type = tostring(ctype) } end
  end)
  table.sort(rows, function(a, b)
    if a.type ~= b.type then return a.type < b.type end
    return a.addr < b.addr
  end)
  for _, row in ipairs(rows) do
    if row.type == "logisticspipe" then
      local ok, pipe = pcall(component.invoke, row.addr, "getPipe")
      if ok and pipe ~= nil then
        local uuid = callMethod(pipe, "getRouterUUID")
        row.uuid = uuid and tostring(uuid) or "?"
        local okm, f = pcall(function() return pipe.getAvailableItems end)
        row.request = okm and f ~= nil
      else
        row.uuid = "getPipe failed: " .. tostring(pipe)
      end
    end
  end
  return rows
end

local function components()
  local t = now()
  if not S.comps or t - S.comps.at > 20 then S.comps = { at = t, rows = scanComponents() } end
  return S.comps.rows
end

local function setupLines(w)
  local c = screen.c
  local L = {}
  local function add(t, fg, act) L[#L + 1] = { text = t, fg = fg, act = act } end
  local ccfg = cfg()
  local rp = resetPending()
  if rp then
    add((rp.kind == "hard" and "Hard" or "Soft") .. " reset waiting for you", c.err)
    for _, l in ipairs(screen.wrap(RESET_TEXT[rp.kind] or RESET_TEXT.soft, math.max(20, w - 3))) do add("  " .. l, c.warn) end
    add("  Reset done: every farm is empty and every controller is in input mode  [Enter]", c.err, function()
      if confirmSteps("resetdone", { "Is every farm empty (seeds, sub-soil blocks, products all in storage) and every "
          .. "controller in input mode? The farms start loading again." }) then
        local ok, done = call("reset", "done")
        setMsg((ok and done) and "reset done: the farms start over" or "no reset was waiting", (ok and done) and "ok" or "warn")
      end
    end)
    add("")
  end
  for _, l in ipairs(screen.wrap("Robot positions are map coordinates (navigation upgrade), not F3 coordinates: "
      .. "save spots with a robot standing there.", math.max(20, w - 1))) do add(l, c.warn) end
  add("")
  add("Performance (details in /ifarm/perf.log)", c.accent)
  local okf, pf = call("perf", "summary")
  if okf and type(pf) == "table" then
    local function kb(b) return string.format("%d KB", (tonumber(b) or 0) // 1024) end
    local pct = (pf.total or 0) > 0 and (pf.free * 100 // pf.total) or 0
    add(string.format("  Memory free %s of %s (%d%%), lowest free %s, least in use %s", kb(pf.free), kb(pf.total), pct,
      kb(pf.min), kb(pf.usedLow)), pct < 15 and c.warn or nil)
    local n = pf.components or 0
    add(string.format("  Components %d: %s; 16 max with a T3 CPU", n,
      n <= 8 and "fits a T1 CPU (8)" or n <= 12 and "needs a T2 CPU or better (12)" or n <= 16 and "needs a T3 CPU (16)"
      or "over 16, needs a component bus"), n > 12 and c.warn or nil)
    add(string.format("  Worst task %s %.0f ms   stock poll avg %.0f ms, max %.0f ms   loop late max %.0f ms",
      tostring(pf.worstTask), pf.worstMs or 0, pf.pollAvg or 0, pf.pollMax or 0, pf.lagMax or 0), (pf.lagMax or 0) > 2000 and c.warn or nil)
  else add("  perf: n/a", c.dim) end
  add("")
  add("Farms (tier, pipes and buses as the storage backend sees them)", c.accent)
  local okp, probs = call("stock", "check")
  probs = okp and list(probs) or {}
  local used = {}
  if ccfg then
    for _, f in ipairs(list(ccfg.farms)) do
      local mine = {}
      for i, p in ipairs(probs) do
        if tostring(p):find(f.name, 1, true) then mine[#mine + 1] = p; used[i] = true end
      end
      local st = okp and (#mine == 0 and "ok" or table.concat(mine, "; ")) or "n/a"
      add("  " .. screen.pad(f.name, 8) .. screen.pad("tier " .. tostring(f.tier), 8) .. st, #mine > 0 and c.warn or nil)
    end
  else add("  config: n/a", c.warn) end
  for i, p in ipairs(probs) do if not used[i] then add("  ! " .. tostring(p), c.warn) end end
  add("")
  add("Robots (Left/Right picks the robot spots are saved from)", c.accent)
  local robs = robotAddrs()
  if #robs == 0 then add("  none registered") end
  for i, a in ipairs(robs) do
    local ok, r = call("robots", "get", a)
    r = (ok and type(r) == "table") and r or {}
    add(string.format("  %s%d %s %-5s %s", (i == S.srcRobot) and ">" or " ", i, short(a), r.online and "up" or "DOWN",
      posText(r.pos) .. " " .. tostring(facingName(r.facing) or "")
      .. (r.free and string.format("  mem %d KB free, min %d" , r.free // 1024, (r.minFree or r.free) // 1024) or "")),
      (i == S.srcRobot) and c.ok or nil)
  end
  if #robs > 0 then
    add(string.format("  Drive robot %d (arrow keys move it, to find spots)", math.max(1, math.min(S.srcRobot, #robs))),
      nil, startDrive)
  end
  local oku, un = call("robots", "unregistered")
  if oku then
    for _, rec in ipairs(list(un)) do
      local a = type(rec) == "table" and rec.address or rec   -- robots.unregistered gives records
      add("  new robot " .. tostring(a) .. "  [Enter: register]", c.warn, function() actRegister(a) end)
    end
  else add("  unregistered robots: n/a", c.dim) end
  add("")
  add("Spots ([Enter] saves the position of the picked robot)", c.accent)
  local names, seen = {}, {}
  for _, n in ipairs(REQUIRED_SPOTS) do names[#names + 1] = n; seen[n] = true end
  -- with more robots: a charge cell and a park cell for each (optional; robots take turns without them)
  for k = 2, #robotAddrs() do
    for _, p in ipairs({ "charger", "base" }) do
      local n = p .. k
      names[#names + 1] = n; seen[n] = true
    end
  end
  if ccfg then
    for _, f in ipairs(list(ccfg.farms)) do
      local n = "click:" .. tostring(f.name)
      names[#names + 1] = n; seen[n] = true
    end
    local groups = {}
    for g in pairs(list(ccfg.maintGroups)) do groups[#groups + 1] = g end
    table.sort(groups)
    for _, g in ipairs(groups) do
      local n = "maint:" .. tostring(g)
      names[#names + 1] = n; seen[n] = true
    end
    local extra = {}
    for n in pairs(list(ccfg.spots)) do if not seen[n] then extra[#extra + 1] = n end end
    table.sort(extra)
    for _, n in ipairs(extra) do names[#names + 1] = n end
  end
  for _, n in ipairs(names) do
    local s = ccfg and ccfg.spots and ccfg.spots[n]
    local inherited = false
    local kind, rest = n:match("^(%a+):(.+)$")
    if not s and ccfg and kind == "click" then
      for _, f in ipairs(list(ccfg.farms)) do if f.name == rest then s = f.click; inherited = s ~= nil end end
    elseif not s and ccfg and kind == "maint" then
      local g = list(ccfg.maintGroups)[rest]
      s = type(g) == "table" and g.spot or nil
      inherited = s ~= nil
    end
    local optional = kind == "click" or kind == "maint" or n:match("^charger%d+$") or n:match("^base%d+$")
    local t = s and string.format("%d,%d,%d %s", s.x or 0, s.y or 0, s.z or 0, s.face or "") or "not set"
    add("  " .. screen.pad(n, 16) .. screen.pad(t, 20) .. (inherited and "(config) " or "") .. "[Enter: save here]",
      (not s and not optional) and c.warn or nil, function() actSaveSpot(n) end)
  end
  add("")
  add("Software", c.accent)
  add("  Check for update", nil, function() actUpdate(false) end)
  add("  Install update (restarts this computer)", nil, function()
    if confirmed("install", "Install the update and restart?") then actUpdate(true) end
  end)
  add("  Restart all robots", nil, function()
    if confirmed("reboot", "Restart every robot?") then
      local ok, err = call("robots", "rebootAll")
      setMsg(ok and "restart sent to all robots" or ("robots.rebootAll: " .. tostring(err)), ok and "ok" or "err")
    end
  end)
  local okc, walls, flown = call("nav", "counts")
  add("  Forget the learned map (" .. (okc and (tostring(walls) .. " walls, " .. tostring(flown) .. " cells flown") or "n/a")
    .. "; after a rebuild)", nil, function()
    if confirmSteps("forgetmap", {
        "Forget every wall and path the robots have learned? They learn them again by bumping into things." }) then
      local ok, w2 = call("nav", "forget")
      setMsg(ok and ("map forgotten (" .. tostring(w2) .. " walls); the robots learn it again as they go")
        or ("nav.forget: " .. tostring(w2)), ok and "ok" or "err", 10)
    end
  end)
  add("")
  add("Reset", c.accent)
  add("  Soft reset: start the farms over (you empty them by hand; config, robots and spots stay)", nil, function()
    if confirmSteps("softreset", {
        "Soft reset: the program forgets what is in every farm and pauses. You then empty every farm by hand. Continue?",
        "Sure? Waiting farm clicks are cancelled and nothing loads until you confirm the farms are empty." }) then
      local ok, done, err = call("reset", "soft")
      ok = ok and done
      setMsg(ok and "soft reset: follow the red line at the top" or ("reset: " .. tostring(err or done)), ok and "warn" or "err", 15)
    end
  end)
  add("  Hard reset: everything back to defaults (config, robots, spots, map, state)", c.err, function()
    if confirmSteps("hardreset", {
        "HARD reset: the config goes back to the example (yours is kept as config.before-reset.lua). Continue?",
        "Robots, spots, the navigation map, jobs and alerts are all wiped; you set everything up again. Continue?",
        "Last chance: the robots and this computer restart now." }) then
      local ok, done, err = call("reset", "hard")
      ok = ok and done
      setMsg(ok and "hard reset: restarting ..." or ("reset: " .. tostring(err or done)), ok and "warn" or "err", 15)
    end
  end)
  if S.updateMsg then add("  " .. S.updateMsg, c.dim) end
  add("")
  local rows = components()
  add("Components this computer sees (" .. #rows .. "; R rescans; Enter shows the address in full)", c.accent)
  add("  Router UUIDs go in farms[i].inputPipe; other addresses in the transposer/redstone/bus settings.", c.dim)
  for _, row in ipairs(rows) do
    local function show() setMsg(row.type .. " " .. row.addr .. (row.uuid and (" router " .. row.uuid) or ""), "ok", 30) end
    add("  " .. screen.pad(row.type, 18) .. row.addr, nil, show)
    if row.uuid then
      add("      router " .. row.uuid .. (row.request ~= nil and (row.request and "  request pipe" or "  not a request pipe") or ""),
        row.request and c.ok or c.dim, show)
    end
  end
  return L
end

local function drawSetup(y0, y1, w)
  local c = screen.c
  if S.drive then drawDrive(y0, y1, w); return end
  local L = setupLines(w)
  local acts = {}
  for i, l in ipairs(L) do if l.act then acts[#acts + 1] = i end end
  local sel = math.max(1, math.min(S.sel.setup or 1, math.max(1, #acts)))
  S.sel.setup = sel
  local selLine = acts[sel]
  local visible = y1 - y0 + 1
  local off = S.scroll.setup or 0
  if selLine then
    if selLine <= off then off = selLine - 1 elseif selLine > off + visible then off = selLine - visible end
  end
  off = math.max(0, math.min(off, math.max(0, #L - visible)))
  S.scroll.setup = off
  for i = 1, visible do
    local l = L[off + i]
    if not l then break end
    local y = y0 + i - 1
    if off + i == selLine then
      screen.fill(1, y, w, 1, " ", c.selfg, c.selbg)
      screen.text(1, y, l.text, c.selfg, c.selbg)
    else
      screen.text(1, y, l.text, l.fg or c.fg)
    end
  end
  S.setupActs = acts
  S.setupLines = L
end

local function keySetup(code, char)
  local acts = S.setupActs or {}
  if char == 82 or char == 114 then S.comps = nil; setMsg("component list rescanned", "ok", 3); return true end
  if code == 203 then S.srcRobot = math.max(1, S.srcRobot - 1); return true end
  if code == 205 then S.srcRobot = S.srcRobot + 1; return true end
  if navigate(code, #acts, "setup", 8) then S.confirm = nil; return true end
  if code == 28 or code == 156 then
    local l = S.setupLines and S.setupLines[acts[S.sel.setup or 1]]
    if l and l.act then
      local ok, err = pcall(l.act)
      if not ok then setMsg(tostring(err), "err") end
    end
    return true
  end
  return false
end

------------------------------------------------------------------ page 7 and config errors

local function drawConfigPage(y0, y1, w)
  screen.text(2, y0, "The config editor opens full screen. Press Enter to open it.", screen.c.fg)
end

local function drawErrors(y0, y1, w)
  local c = screen.c
  screen.text(2, y0, "The config file has problems and cannot be used yet:", c.err)
  local y = y0 + 2
  for _, e in ipairs(S.errMode or {}) do
    if y > y1 - 2 then break end
    screen.text(2, y, screen.pad((e.line and ("line " .. e.line .. ": ") or "") .. tostring(e.msg), w - 2), c.fg)
    y = y + 1
  end
  screen.text(2, y1, "Press Enter to open the editor.", c.warn)
end

------------------------------------------------------------------ main draw and input

-- page 1 keys: Up/Down pick a farm; Enter on a FAULT farm asks which mode its controller is in now, then clears it
local FAULT_MODES = { [105] = "input", [73] = "input", [102] = "farm", [70] = "farm", [111] = "output", [79] = "output",
  [117] = "unknown", [85] = "unknown" }

local function keyOverview(code, char)
  local okl, names = call("farms", "list")
  names = okl and list(names) or {}
  if S.faultPrompt then
    local name = S.faultPrompt
    if code == 1 or code == 14 or code == 211 then S.faultPrompt = nil; return true end
    local mode = char and FAULT_MODES[char]
    if mode then
      S.faultPrompt = nil
      local ok, done = call("farms", "clearFault", name, mode)
      if ok and done then setMsg(name .. ": fault cleared (controller in " .. mode .. " mode)", "ok")
      else setMsg(name .. " is not in FAULT any more", "warn") end
    end
    return true
  end
  if navigate(code, #names, "farm", 5) then return true end
  if code == 28 or code == 156 then
    local name = names[S.sel.farm or 1]
    local okg, f = call("farms", "get", name)
    if name and okg and type(f) == "table" and f.state == "FAULT" then S.faultPrompt = name
    elseif name then setMsg(name .. " has no fault to clear", "warn") end
    return true
  end
  return false
end

local PAGES = {
  { draw = drawOverview, key = keyOverview, help = function()
      if S.faultPrompt then
        return S.faultPrompt .. ": which mode is the controller in now? I input  F farm  O output  U don't know   (Backspace cancels)"
      end
      return "Up/Down pick a farm   Enter clear its FAULT   P pause planning   1-7 pages   C confirm manual click"
    end },
  { draw = drawResources, key = keyResources, help = "Arrows move   Enter edit (number or 5%), Enter again saves, an arrow key cancels   C confirm click" },
  { draw = drawSeeds, key = function(code) return navigate(code, 1000, "seeds", 10) end, help = "Up/Down scroll" },
  { draw = drawJobs, key = function(code) return navigate(code, 1000, "jobs", 10) end, help = "Up/Down scroll   C confirm manual click" },
  { draw = drawAlerts, key = keyAlerts, help = "Up/Down/PgUp/PgDn scroll the log" },
  { draw = drawSetup, key = keySetup, help = function()
      if S.drive then return "Arrows move   PgUp/PgDn up/down   Q/E turn   Backspace leave drive mode" end
      return "Up/Down select   Enter act   Left/Right pick robot   R rescan components"
    end },
  { draw = drawConfigPage, help = "Enter opens the editor" },
}

local function drawFrame()
  local w, h = screen.size()
  if S.wasEditor then screen.clear(); S.wasEditor = false end
  local c = screen.c
  drawHeader(w)
  if S.errMode then
    screen.fill(1, 2, w, h - 2, " ", c.fg, c.bg)
    screen.fill(1, 2, w, 1, " ", c.err, c.barbg)
    screen.text(2, 2, "CONFIG ERRORS", c.err, c.barbg)
    local ok, err = pcall(drawErrors, 3, h - 1, w)
    if not ok then screen.text(2, 4, tostring(err), c.err) end
    drawFooter(w, h, "Enter edit the config")
    return
  end
  S.hits = screen.tabBar(2, TABS, S.page)
  screen.fill(1, 3, w, h - 3, " ", c.fg, c.bg)
  S.cells = nil
  local pg = PAGES[S.page]
  local ok, err = pcall(pg.draw, 3, h - 1, w)
  if not ok then screen.text(2, 4, "page error: " .. tostring(err), c.err) end
  drawFooter(w, h, type(pg.help) == "function" and pg.help() or pg.help)
end

-- one frame: drawn off-screen when the GPU has video memory, then shown at once
function draw()
  if not S.started or editor.isOpen() then return end
  screen.beginFrame()
  local ok, err = pcall(drawFrame)
  screen.endFrame()
  if not ok then error(err, 0) end
end

local function switchPage(n)
  if n < 1 or n > #TABS then return end
  S.edit = nil
  S.confirm = nil
  S.faultPrompt = nil
  endDrive()
  if n == 7 then S.page = 7; openEditor(); return end
  S.page = n
end

local function confirmManual()
  local pr = prompts()
  if #pr == 0 then return false end
  local ok, r = call("jobs", "confirmManual", pr[1].id)
  local done = ok and r == true     -- jobs.confirmManual returns false for an id it does not know
  setMsg(done and "click confirmed" or ("confirm failed: " .. tostring(ok and "unknown click" or r)), done and "ok" or "err")
  return true
end

-- key handlers redraw once no more input is waiting (a held arrow key does not queue up behind redraws)
local function redraw()
  if rt.idle then rt.idle("ui", draw) else draw() end
end

local function onKeyDown(_, _, char, code)
  if code == 29 or code == 157 then S.ctrl = true; return end
  if editor.isOpen() or not S.started then return end
  if S.ctrl then return end
  if S.errMode then
    if code == 28 or code == 156 then openEditor(S.errMode) else redraw() end
    return
  end
  local pg = PAGES[S.page]
  if S.drive and S.page == 6 then keyDrive(code, char); redraw(); return end
  if not S.edit then
    if char == 112 or char == 80 then                     -- P: pause / resume the planner
      local _, paused = call("store", "get", "paused")
      call("store", "set", "paused", (not paused) or nil)
      if paused then log.info("ui: planning resumed") setMsg("planning resumed", "ok")
      else log.info("ui: planning paused") setMsg("planning paused: farms keep what they have until you press P again", "warn", 10) end
      redraw()
      return
    end
    if code >= 59 and code <= 65 then switchPage(code - 58); redraw(); return end
    if char and char >= 49 and char <= 55 then switchPage(char - 48); redraw(); return end
    if char == 99 or char == 67 then
      if confirmManual() then redraw(); return end
    end
    if S.page == 7 and (code == 28 or code == 156) then openEditor(); return end
  end
  if pg.key then pg.key(code, char) end
  redraw()
end

local function onKeyUp(_, _, _, code)
  if code == 29 or code == 157 then S.ctrl = false end
end

local function onTouch(_, _, x, y)
  if editor.isOpen() or not S.started or S.errMode then return end
  if y == 2 then
    for _, h in ipairs(S.hits) do
      if x >= h[1] and x <= h[2] then switchPage(h[3]); draw(); return end
    end
    return
  end
  local cl = S.cells
  if cl and cl.page == 2 and S.page == 2 and y >= cl.y0 then
    local row = cl.off + (y - cl.y0) + 1
    if row <= cl.n then
      S.sel.res = row
      for i = 1, 3 do
        local ci = i + 2
        if x >= cl.xs[ci] and x < cl.xs[ci] + cl.ws[ci] then S.sel.rescol = i end
      end
      draw()
    end
  end
end

-- ui.start{ configErrors = list of {line, msg} } shows only those errors and the editor.
-- Also accepts gpu / screen addresses; otherwise the first of each.
function ui.start(opts)
  opts = opts or {}
  local gpuAddr, scrAddr = opts.gpu, opts.screen
  if not gpuAddr then for a in component.list("gpu") do gpuAddr = a; break end end
  if not scrAddr then for a in component.list("screen") do scrAddr = a; break end end
  local ok, err = screen.init(gpuAddr, scrAddr)
  if not ok then return nil, err end
  S.started = true
  rt.noConsole = true     -- from here on only the ui draws on the screen
  screen.clear()
  rt.on("key_down", onKeyDown)
  rt.on("key_up", onKeyUp)
  rt.on("touch", onTouch)
  rt.on("screen_resized", function() screen.refresh(); screen.clear(); draw() end)
  rt.on("config_reloaded", function() S.version = nil; cfgText = nil; resCache.stale = true; draw() end)
  rt.on("stock_updated", function() resCache.stale = true end)    -- rebuilt in the background, shown when done
  local refresh = 1
  local c = cfg()
  if c and c.ui and tonumber(c.ui.refreshSeconds) then refresh = tonumber(c.ui.refreshSeconds) end
  rt.every(refresh, function()
    local okp, perf = pcall(require, "perf")
    if okp and type(perf) == "table" and perf.time then perf.time("ui.draw", draw) else draw() end
  end, "ui")
  if opts.configErrors and #opts.configErrors > 0 then
    S.errMode = opts.configErrors
    openEditor(S.errMode)
  end
  draw()
  return true
end

ui.draw = draw
ui.state = S

return ui
