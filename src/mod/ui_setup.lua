-- ui_setup: page 6 of the status screen (Setup: robots, spots, software, reset, components) and its drive mode.
-- Loaded when page 6 opens and dropped when it is left (ui.lua), so its ~50 KB of code is not held the rest of
-- the time. The helpers it shares with the rest of the screen come from ui.lua (ui._setupCtx).
local U = require("ui")._setupCtx
local DIRS = U.DIRS
local REQUIRED_SPOTS = U.REQUIRED_SPOTS
local RESET_TEXT = U.RESET_TEXT
local S = U.S
local addRobotText = U.addRobotText
local call = U.call
local cfg = U.cfg
local editConfig = U.editConfig
local list = U.list
local navigate = U.navigate
local now = U.now
local pctText = U.pctText
local posText = U.posText
local resetPending = U.resetPending
local robotAddrs = U.robotAddrs
local screen = U.screen
local setMsg = U.setMsg
local setSpotText = U.setSpotText
local short = U.short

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

return { draw = drawSetup, key = keySetup, keyDrive = keyDrive, endDrive = endDrive }
