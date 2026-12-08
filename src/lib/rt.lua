-- rt: the runtime. Module loader, cooperative tasks (coroutines), timers, events, one loop over computer.pullSignal.
-- boot.lua loads this file by hand, then calls rt.install(fsObject, fsModule, root) once.
local rt = {}

local computer, component = computer, component
local loaded = {}
local tasks, byId = {}, {}
local handlers = {}          -- list of { id, name, fn }
local timers = {}            -- list of { id, at, period, fn, task }
local queue = {}             -- internal events waiting for the next turn
local nextId = 0
local current                -- the task being resumed
local LOADING = {}
local clock, uptime = os.clock, computer.uptime
-- Timing the perf module reads (a few numbers per task name, nothing allocated per resume once a name has been seen):
--   stats[name] = { n = resumes, cpu = total CPU s (os.clock), real = total s (uptime), maxcpu, maxreal, wmax = max cpu since perf last reset it }
--   late = { n, tot, max, smax, wmax }: how late timers and sleeping tasks were run compared with their due time
local stats = {}
local late = { n = 0, tot = 0, max = 0, smax = 0, wmax = 0 }

rt.loaded = loaded
rt.stats, rt.late = stats, late
rt.root = "/ifarm/"

local function newId() nextId = nextId + 1 return nextId end

function rt.now() return computer.uptime() end

-- ---------- console (boot errors, before or without the ui) ----------

local con = {}

local function conInit()
  if con.ok ~= nil then return con.ok end
  con.ok = false
  local gpu, scr = component.list("gpu")(), component.list("screen")()
  if not (gpu and scr) then return false end
  pcall(component.invoke, gpu, "bind", scr)
  local ok, w, h = pcall(component.invoke, gpu, "getResolution")
  if not ok or not w then return false end
  con.gpu, con.w, con.h, con.lines, con.ok = gpu, w, h, {}, true
  return true
end

-- Prints to the screen; does nothing once the ui sets rt.noConsole = true.
function rt.print(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
  local text = table.concat(parts, " ")
  if rt.noConsole or not conInit() then return end
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    line = line:gsub("\t", "  ")
    repeat
      con.lines[#con.lines + 1] = line:sub(1, con.w)
      line = line:sub(con.w + 1)
    until line == ""
  end
  while #con.lines > con.h do table.remove(con.lines, 1) end
  local g = con.gpu
  pcall(function()
    component.invoke(g, "setBackground", 0x000000)
    component.invoke(g, "setForeground", 0xFFFFFF)
    component.invoke(g, "fill", 1, 1, con.w, con.h, " ")
    for i, l in ipairs(con.lines) do component.invoke(g, "set", 1, i, l) end
  end)
end

-- Blocks (outside the task loop) until a key is pressed; returns the key code. For fatal errors only.
function rt.waitKey()
  while true do
    local name, _, _, code = computer.pullSignal(1)
    if name == "key_down" then return code end
  end
end

-- ---------- errors ----------

local function report(what, err, co)
  local tb = ""
  if co and debug and debug.traceback then
    local ok, s = pcall(debug.traceback, co)
    if ok then tb = "\n" .. tostring(s) end
  end
  local msg = what .. ": " .. tostring(err) .. tb
  local lg = rawget(_G, "log")
  if type(lg) == "table" and lg.error then
    if pcall(lg.error, "%s", msg) then return end
  end
  rt.print(msg)
end

-- ---------- tasks ----------

local function resume(t, ...)
  current = t
  local c0, u0 = clock(), uptime()
  local ok, kind, a, b = coroutine.resume(t.co, ...)
  local dc, du = clock() - c0, uptime() - u0
  current = nil
  local e = stats[t.name]
  if not e then e = { n = 0, cpu = 0, real = 0, maxcpu = 0, maxreal = 0, wmax = 0 } stats[t.name] = e end
  e.n, e.cpu, e.real = e.n + 1, e.cpu + dc, e.real + du
  if dc > e.maxcpu then e.maxcpu = dc end
  if du > e.maxreal then e.maxreal = du end
  if dc > e.wmax then e.wmax = dc end
  if not ok then
    t.dead = true
    report("task " .. t.name, kind, t.co)
  elseif coroutine.status(t.co) == "dead" then
    t.dead = true
  elseif kind == "sleep" then
    t.wake, t.wait = rt.now() + a, nil
  elseif kind == "wait" then
    t.wait = { name = a.name, filter = a.filter }
    t.wake = a.timeout and rt.now() + a.timeout or math.huge
  else -- "yield", or anything unknown
    t.wake, t.wait = 0, nil
  end
end

function rt.spawn(name, fn, ...)
  local n, args = select("#", ...), { ... }
  local t = { id = newId(), name = name or "task", wake = 0 }
  t.co = coroutine.create(function() return fn(table.unpack(args, 1, n)) end)
  tasks[#tasks + 1] = t
  byId[t.id] = t
  return t.id
end

local function needTask(what)
  if not current then error(what .. " called outside a task", 3) end
end

function rt.sleep(seconds)
  needTask("rt.sleep")
  coroutine.yield("sleep", seconds or 0)
end

function rt.yield()
  needTask("rt.yield")
  coroutine.yield("yield")
end

-- Returns the signal's arguments (without its name), true if it had none, or nil on timeout.
-- filterFn gets the same arguments and may reject the signal.
function rt.waitSignal(name, timeout, filterFn)
  needTask("rt.waitSignal")
  return coroutine.yield("wait", { name = name, timeout = timeout, filter = filterFn })
end

function rt.kill(id)
  local t = byId[id]
  if t then t.dead = true end
end

-- ---------- events ----------

function rt.on(name, handler)
  local id = newId()
  handlers[#handlers + 1] = { id = id, name = name, fn = handler }
  return id
end

function rt.off(id)
  for i, h in ipairs(handlers) do
    if h.id == id then table.remove(handlers, i) return end
  end
end

-- LWJGL key codes of the numpad -> character code (numpad Enter, 156, is handled as Enter where Enter is read)
local NUMPAD_KEYS = { [82] = "0", [79] = "1", [80] = "2", [81] = "3", [75] = "4", [76] = "5", [77] = "6", [71] = "7",
                      [72] = "8", [73] = "9", [83] = ".", [78] = "+", [74] = "-", [55] = "*", [181] = "/" }
local NUMPAD = {}
for code, ch in pairs(NUMPAD_KEYS) do NUMPAD[code] = ch:byte() end

function rt.emit(name, ...)
  queue[#queue + 1] = table.pack(name, ...)
end

-- rt.idle(key, fn): run fn once, as soon as no signal is waiting (one call per key however often it is asked for).
-- Key handlers ask for their redraw this way: a held key's repeats are all handled first, then the screen is drawn
-- once, so input never queues up behind redraws.
local idleFns, idleN = {}, 0
function rt.idle(key, fn)
  if idleFns[key] == nil then idleN = idleN + 1 end
  idleFns[key] = fn
end

local function runIdle()
  local fns = idleFns
  idleFns, idleN = {}, 0
  for key, fn in pairs(fns) do
    local ok, err = pcall(fn)
    if not ok then report("idle " .. tostring(key), err) end
  end
end

local function dispatch(name, ...)
  local n = select("#", ...)
  local snapshot = {}
  for i, h in ipairs(handlers) do snapshot[i] = h end
  for _, h in ipairs(snapshot) do
    if h.name == name then
      local ok, err = pcall(h.fn, name, ...)
      if not ok then report("handler for " .. name, err) end
    end
  end
  local waiting = {}
  for i, t in ipairs(tasks) do waiting[i] = t end
  for _, t in ipairs(waiting) do
    local w = t.wait
    if w and not t.dead and w.name == name then
      local pass = true
      if w.filter then
        local ok, res = pcall(w.filter, ...)
        pass = ok and res
      end
      if pass then
        t.wait = nil
        if n == 0 then resume(t, true) else resume(t, ...) end
      end
    end
  end
end

-- ---------- timers ----------

local function addTimer(seconds, period, fn, name)
  local tm = { id = newId(), at = rt.now() + seconds, period = period, fn = fn, name = name }
  timers[#timers + 1] = tm
  return tm.id
end

-- name (optional) is what the task is called in the perf timings; default "every" / "after"
function rt.every(seconds, fn, name) return addTimer(seconds, seconds, fn, name) end
function rt.after(seconds, fn, name) return addTimer(seconds, nil, fn, name) end

function rt.cancel(id)
  for i, tm in ipairs(timers) do
    if tm.id == id then table.remove(timers, i) return end
  end
end

local function fireTimers(now)
  local due = {}
  for _, tm in ipairs(timers) do
    if tm.at <= now then due[#due + 1] = tm end
  end
  for _, tm in ipairs(due) do
    local l = now - tm.at
    late.n, late.tot = late.n + 1, late.tot + l
    if l > late.max then late.max = l end
    if l > late.smax then late.smax = l end
    if l > late.wmax then late.wmax = l end
    if tm.period then
      tm.at = math.max(tm.at + tm.period, now)
      -- a run still going when the next period arrives is not stacked
      local running = tm.task and byId[tm.task] and not byId[tm.task].dead
      if not running then tm.task = rt.spawn(tm.name or "every", tm.fn) end
    else
      rt.cancel(tm.id)
      rt.spawn(tm.name or "after", tm.fn)
    end
  end
end

-- ---------- the loop ----------

local function nextWake(now)
  local soonest = now + 5
  for _, t in ipairs(tasks) do
    if t.wake < soonest then soonest = t.wake end
  end
  for _, tm in ipairs(timers) do
    if tm.at < soonest then soonest = tm.at end
  end
  return math.max(0, soonest - now)
end

function rt.run()
  while true do
    local now = rt.now()
    fireTimers(now)
    if #queue > 0 then
      local q = queue
      queue = {}
      for _, ev in ipairs(q) do dispatch(table.unpack(ev, 1, ev.n)) end
    end
    local runnable = {}
    for _, t in ipairs(tasks) do runnable[#runnable + 1] = t end
    for _, t in ipairs(runnable) do
      if not t.dead and t.wake <= now then
        t.wait = nil -- a waiter reaching here timed out; resume with nothing
        if t.wake > 0 then   -- slept or timed out: how late did it get its turn
          local l = now - t.wake
          late.n, late.tot = late.n + 1, late.tot + l
          if l > late.max then late.max = l end
          if l > late.smax then late.smax = l end
          if l > late.wmax then late.wmax = l end
        end
        resume(t)
      end
    end
    local alive = {}
    for _, t in ipairs(tasks) do
      if t.dead then byId[t.id] = nil else alive[#alive + 1] = t end
    end
    tasks = alive
    local timeout = (#queue > 0 or idleN > 0) and 0 or nextWake(rt.now())
    local sig = table.pack(computer.pullSignal(timeout))
    -- numpad keys arrive with their key code but char 0: give them the character they are labelled with
    if (sig[1] == "key_down" or sig[1] == "key_up") and (sig[3] == 0 or sig[3] == nil) and NUMPAD[sig[4]] then
      sig[3] = NUMPAD[sig[4]]
    end
    if sig.n > 0 and sig[1] ~= nil then dispatch(table.unpack(sig, 1, sig.n))
    elseif idleN > 0 and #queue == 0 then runIdle() end
  end
end

-- ---------- require ----------

local function resolve(name)
  local fs = rt.fs
  if name == "crops_data" then return rt.root .. "data/crops.lua" end
  for _, dir in ipairs({ "src/lib/", "src/mod/", "src/" }) do
    local path = rt.root .. dir .. name .. ".lua"
    if fs:exists(path) then return path end
  end
end

function rt.require(name)
  local m = loaded[name]
  if m == LOADING then error("module '" .. name .. "' is loading already (circular require or earlier error)", 2) end
  if m ~= nil then return m end
  local path = resolve(name)
  if not path then error("module '" .. name .. "' not found under " .. rt.root, 2) end
  local src, err = rt.fs:read(path)
  if not src then error("cannot read " .. path .. ": " .. tostring(err), 2) end
  local fn, lerr = load(src, "=" .. path, "t", _ENV)
  if not fn then error(lerr, 0) end
  loaded[name] = LOADING
  local ok, res = pcall(fn, name)
  if not ok then loaded[name] = nil error(res, 0) end
  if res == nil then res = true end
  loaded[name] = res
  return res
end

-- forget a loaded module, so its code can be collected once nothing else holds it (the next require loads it again)
function rt.unload(name)
  if loaded[name] ~= LOADING then loaded[name] = nil end
end

-- fsObject: an fs.new(...) object; fsModule: the lib/fs module itself (so require("fs") finds it)
function rt.install(fsObject, fsModule, root)
  rt.fs = fsObject
  rt.root = root or rt.root
  loaded.rt = rt
  if fsModule then loaded.fs = fsModule end
  return rt.require
end

return rt
