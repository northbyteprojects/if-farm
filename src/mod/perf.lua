-- perf: what the system really needs from the hardware. Samples memory, energy and components every 10 s, keeps the
-- task timings rt collects, named timings (perf.time / perf.mark), loop lateness and component call counts, and appends
-- one line a minute to /ifarm/perf.log (rotated at 64 KB to perf.old.log). ARCHITECTURE.md, "Perf".
-- Everything here is best effort: a failure inside perf is swallowed, never raised into the caller.
local perf = {}

local PATH, OLD = "/ifarm/perf.log", "/ifarm/perf.old.log"
local MAX_BYTES = 64 * 1024
local SAMPLE, LINE = 10, 60
local LOW_MEM, OK_MEM = 0.15, 0.20      -- alert below 15% free, clear from 20%
local LAG, LAG_REPEAT, LAG_CLEAR = 2, 3, 6   -- timers more than 2 s late in 3 samples in a row; clear after 6 clean ones

local clock, uptime = os.clock, computer.uptime

local named = {}      -- name -> { n, tot, max, cpu, wn, wtot, wmax } (seconds; w = since the last log line)
local calls = {}      -- component type -> method -> { n, tot, max }
local typeOf = {}     -- address -> type
local ncalls, lastCalls, lastLineAt = 0, 0, 0
-- usedLow: the least memory in use seen since the last log line. OpenComputers gives programs no collectgarbage, so
-- this stands in for "in use after a collection": garbage counts until Lua's own collector frees it.
local mem = { min = math.huge, minAt = 0, free = 0, total = 0, used = 0, usedLow = nil, usedLowShown = 0 }
local comps = { n = 0, byType = {} }
local energy = 0
local lag = { streak = 0, clean = 0, alerted = false }
local memAlerted = false
local started, lines, bytes = false, 0, nil
local origInvoke, origProxy, origType

-- ---------- named timings ----------

local function record(name, dt, dc)
  local e = named[name]
  if not e then e = { n = 0, tot = 0, max = 0, cpu = 0, wn = 0, wtot = 0, wmax = 0 } named[name] = e end
  e.n, e.tot, e.cpu = e.n + 1, e.tot + dt, e.cpu + dc
  e.wn, e.wtot = e.wn + 1, e.wtot + dt
  if dt > e.max then e.max = dt end
  if dt > e.wmax then e.wmax = dt end
end

local function finish(name, t0, c0, ...)
  record(name, uptime() - t0, clock() - c0)
  return ...
end

-- perf.time(name, fn, ...): fn(...) with its results returned unchanged; real and CPU time are kept under name.
-- A run that raises is not recorded.
function perf.time(name, fn, ...)
  return finish(name, uptime(), clock(), fn(...))
end

function perf.mark(name, seconds, cpuSeconds)
  if type(seconds) == "number" then record(name, seconds, cpuSeconds or 0) end
end

-- ---------- component calls ----------

local function entry(ty, method)
  local t = calls[ty]
  if not t then t = {} calls[ty] = t end
  local e = t[method]
  if not e then e = { n = 0, tot = 0, max = 0 } t[method] = e end
  return e
end

local function after(e, t0, ...)
  local dt = uptime() - t0
  e.tot = e.tot + dt
  if dt > e.max then e.max = dt end
  return ...
end

local function typeFor(addr)
  local ty = typeOf[addr]
  if not ty then
    ty = origType(addr)
    if type(ty) ~= "string" then return "?" end
    typeOf[addr] = ty
  end
  return ty
end

local function invoke(addr, method, ...)
  if type(addr) ~= "string" or type(method) ~= "string" then return origInvoke(addr, method, ...) end
  local e = entry(typeFor(addr), method)
  e.n = e.n + 1
  ncalls = ncalls + 1
  return after(e, uptime(), origInvoke(addr, method, ...))
end

-- a proxy whose methods are counted too (only used when the proxies do not go through component.invoke themselves)
local function wrapProxy(addr)
  local p, err = origProxy(addr)
  if type(p) ~= "table" then return p, err end
  local ty = tostring(p.type or typeFor(addr))
  local w = {}
  return setmetatable(w, {
    __index = function(t, k)
      local v = p[k]
      if type(v) ~= "function" then return v end
      local e = entry(ty, tostring(k))
      local f = function(...)
        e.n = e.n + 1
        ncalls = ncalls + 1
        return after(e, uptime(), v(...))
      end
      rawset(t, k, f)
      return f
    end,
    __pairs = function() return pairs(p) end,
  })
end

local function install()
  if origInvoke or type(component.invoke) ~= "function" or type(component.type) ~= "function" then return end
  origInvoke, origType = component.invoke, component.type
  component.invoke = invoke
  if type(component.proxy) ~= "function" then return end
  -- do proxy methods end in component.invoke (the sim) or in a private copy of it (then wrap them)?
  origProxy = component.proxy
  local before = ncalls
  pcall(function()
    local addr = rt.fs.address
    local p = origProxy(addr)
    p.exists("/")
  end)
  if ncalls == before then component.proxy = wrapProxy end
  ncalls = before
  calls = {}
end

-- ---------- sampling ----------

local function countComponents()
  local by, n = {}, 0
  for _, ty in component.list() do
    by[ty] = (by[ty] or 0) + 1
    n = n + 1
  end
  comps.n, comps.byType = n, by
end

local function sample()
  local t = uptime()
  local free, total = computer.freeMemory(), computer.totalMemory()
  mem.free, mem.total = free, total
  if free < mem.min then mem.min, mem.minAt = free, t end
  local inUse = total - free
  if not mem.usedLow or inUse < mem.usedLow then mem.usedLow = inUse end
  pcall(countComponents)
  local me = computer.maxEnergy()
  energy = me > 0 and computer.energy() / me or 0
  local late = rt.late
  if late then
    if late.smax > LAG then
      lag.streak, lag.clean = lag.streak + 1, 0
      if lag.streak >= LAG_REPEAT and not lag.alerted then
        lag.alerted = true
        log.alert("perf:lag", "warn", "the main loop is running more than 2 s behind; see /ifarm/perf.log (a faster CPU or fewer farms may help)")
      end
    else
      lag.streak = 0
      lag.clean = lag.clean + 1
      if lag.alerted and lag.clean >= LAG_CLEAR then lag.alerted = false log.clear("perf:lag") end
    end
    late.smax = 0
  end
end

-- ---------- the log file ----------

local HEADER = "uptime_s,free_kb,min_free_kb,total_kb,used_low_kb,components,energy_pct,worst_task,worst_task_ms,"
  .. "lag_max_ms,poll_avg_ms,poll_max_ms,planner_avg_ms,planner_max_ms,calls_per_min,robot_min_free_kb"

local function toDisk(text)
  local fs = rt.fs
  if not fs then return end
  if not bytes then bytes = fs:size(PATH) or 0 end
  if bytes > MAX_BYTES then
    fs:remove(OLD)
    fs:rename(PATH, OLD)
    bytes = 0
    lines = 0
  end
  if bytes == 0 and text ~= HEADER .. "\n" then
    fs:append(PATH, HEADER .. "\n")
    bytes = bytes + #HEADER + 1
  end
  if fs:append(PATH, text) then bytes = bytes + #text end
end

local function robotRows()
  local out = {}
  local ok, robots = pcall(require, "robots")
  if not ok or type(robots) ~= "table" or not robots.list then return out end
  for _, addr in ipairs(robots.list()) do
    local r = robots.get(addr)
    if r then out[#out + 1] = { addr = addr, free = r.free, total = r.total, minFree = r.minFree, online = r.online } end
  end
  return out
end

local function avgMax(name)
  local e = named[name]
  if not e or e.wn == 0 then return 0, 0 end
  local a, m = e.wtot / e.wn * 1000, e.wmax * 1000
  e.wn, e.wtot, e.wmax = 0, 0, 0
  return a, m
end

local function topLines()
  local out = {}
  local ts = {}
  for name, e in pairs(rt.stats or {}) do ts[#ts + 1] = { name = name, e = e } end
  table.sort(ts, function(a, b) return a.e.cpu > b.e.cpu end)
  local parts = {}
  for i = 1, math.min(6, #ts) do
    local e = ts[i].e
    parts[#parts + 1] = string.format("%s cpu=%.2fs n=%d maxcpu=%.0fms maxreal=%.0fms", ts[i].name, e.cpu, e.n, e.maxcpu * 1000, e.maxreal * 1000)
  end
  out[#out + 1] = "# tasks (since boot): " .. table.concat(parts, "; ")
  local cs = {}
  for ty, t in pairs(calls) do for m, e in pairs(t) do cs[#cs + 1] = { name = ty .. "." .. m, e = e } end end
  table.sort(cs, function(a, b) return a.e.n > b.e.n end)
  parts = {}
  for i = 1, math.min(8, #cs) do
    local e = cs[i].e
    parts[#parts + 1] = string.format("%s n=%d avg=%.1fms max=%.0fms", cs[i].name, e.n, e.tot / math.max(1, e.n) * 1000, e.max * 1000)
  end
  out[#out + 1] = "# component calls (since boot, most used): " .. table.concat(parts, "; ")
  table.sort(cs, function(a, b) return a.e.tot > b.e.tot end)
  parts = {}
  for i = 1, math.min(5, #cs) do
    local e = cs[i].e
    parts[#parts + 1] = string.format("%s total=%.1fs n=%d max=%.0fms", cs[i].name, e.tot, e.n, e.max * 1000)
  end
  out[#out + 1] = "# component calls (since boot, most time): " .. table.concat(parts, "; ")
  return out
end

local function line()
  local t = uptime()
  local freeNow = computer.freeMemory()
  mem.used = computer.totalMemory() - freeNow
  local low = math.min(mem.usedLow or mem.used, mem.used)
  mem.usedLow, mem.usedLowShown = nil, low
  -- the memory alert goes by what the program holds, not by free memory that includes garbage: Lua collects garbage
  -- before an allocation would fail, so a low free figure between collections is no risk
  local total = mem.total > 0 and mem.total or computer.totalMemory()
  local frac = total > 0 and (total - low) / total or 1
  if frac < LOW_MEM then
    if not memAlerted then
      log.alert("perf:memory", "warn", string.format("memory in use is %d KB of %d KB (less than %.0f%% free); a larger RAM tier may be needed",
        low // 1024, total // 1024, LOW_MEM * 100))
    end
    memAlerted = true
  elseif memAlerted and frac >= OK_MEM then
    memAlerted = false
    log.clear("perf:memory")
  end
  local worst, worstMs = "-", 0
  for name, e in pairs(rt.stats or {}) do
    if e.wmax > worstMs then worst, worstMs = name, e.wmax end
    e.wmax = 0
  end
  worstMs = worstMs * 1000
  local late = rt.late
  local lagMax = late and late.wmax * 1000 or 0
  if late then late.wmax = 0 end
  local pa, pm = avgMax("stock.poll")
  local qa, qm = avgMax("planner.pass")
  local span = math.max(1, t - lastLineAt)
  local perMin = (ncalls - lastCalls) * 60 / span
  lastCalls, lastLineAt = ncalls, t
  local rs = {}
  for _, r in ipairs(robotRows()) do
    rs[#rs + 1] = string.format("%s=%s", tostring(r.addr):sub(1, 8), r.minFree and string.format("%d", r.minFree // 1024) or "-")
  end
  local text = string.format("%.0f,%d,%d,%d,%d,%d,%.0f,%s,%.0f,%.0f,%.1f,%.0f,%.1f,%.0f,%.0f,%s\n",
    t, mem.free // 1024, mem.min // 1024, mem.total // 1024, low // 1024, comps.n, energy * 100,
    worst, worstMs, lagMax, pa, pm, qa, qm, perMin, #rs > 0 and table.concat(rs, ";") or "-")
  lines = lines + 1
  toDisk(text)
  if lines % 10 == 0 then
    for _, l in ipairs(topLines()) do toDisk(l .. "\n") end
  end
end

-- one line about the hardware, a few seconds after boot (the screen is bound by then)
local function describeHardware()
  local parts = {}
  local okc, arch = pcall(computer.getArchitecture)
  parts[#parts + 1] = "arch=" .. tostring(okc and arch or "?")
  parts[#parts + 1] = "total_mem_kb=" .. tostring(computer.totalMemory() // 1024)
  local tier
  local ok, info = pcall(computer.getDeviceInfo)
  if ok and type(info) == "table" then
    local rows = {}
    for _, d in pairs(info) do
      if type(d) == "table" and (d.class == "processor" or d.class == "memory" or d.class == "display") then
        local s = string.format("%s:%s/%s", tostring(d.class), tostring(d.description or "?"), tostring(d.product or "?"))
        if d.clock then s = s .. "@" .. tostring(d.clock) end
        rows[#rows + 1] = s
        if d.class == "processor" and not tier then
          tier = tostring(d.product or ""):match("[Tt]ier%s*(%d)") or tostring(d.description or ""):match("[Tt]ier%s*(%d)")
        end
      end
    end
    table.sort(rows)
    parts[#parts + 1] = "devices=" .. (#rows > 0 and table.concat(rows, "|") or "none")
  else
    parts[#parts + 1] = "devices=n/a"
  end
  parts[#parts + 1] = "cpu_tier=" .. (tier or "unknown")
  pcall(countComponents)
  local by = {}
  for ty, n in pairs(comps.byType) do by[#by + 1] = ty .. "=" .. n end
  table.sort(by)
  parts[#parts + 1] = "components=" .. comps.n .. "{" .. table.concat(by, ",") .. "}"
  local gpu = component.list("gpu")()
  if gpu then
    local okr, w, h = pcall(component.invoke, gpu, "getResolution")
    local okm, mw, mh = pcall(component.invoke, gpu, "maxResolution")
    parts[#parts + 1] = "screen=" .. (okr and w and (w .. "x" .. h) or "n/a")
      .. " max=" .. (okm and mw and (mw .. "x" .. mh) or "n/a")
  else
    parts[#parts + 1] = "screen=none"
  end
  toDisk("# hardware: " .. table.concat(parts, " ") .. "\n")
end

-- ---------- API ----------

-- Called once by main, right after the store.
function perf.start()
  if started then return end
  started = true
  lastLineAt = uptime()
  pcall(install)
  pcall(sample)
  pcall(toDisk, HEADER .. "\n")
  rt.every(SAMPLE, function() pcall(sample) end, "perf")
  rt.every(LINE, function() local ok, err = pcall(line) if not ok then log.warn("perf: %s", tostring(err)) end end, "perf")
  rt.after(8, function() local ok, err = pcall(describeHardware) if not ok then log.warn("perf hardware: %s", tostring(err)) end end, "perf")
end

-- what the Setup page shows
-- free memory without the garbage: total minus the least in use over this minute and the last (nil before the first
-- sample). The status line shows this, so it does not swing every time Lua collects.
function perf.liveFree()
  local low = mem.usedLow
  if mem.usedLowShown > 0 then low = math.min(low or math.huge, mem.usedLowShown) end
  if not low or mem.total <= 0 then return nil end
  return mem.total - low
end

function perf.summary()
  local worst, worstMs = "-", 0
  for name, e in pairs(rt.stats or {}) do
    if e.maxcpu > worstMs then worst, worstMs = name, e.maxcpu end
  end
  local p = named["stock.poll"]
  local late = rt.late or { max = 0 }
  local rs = robotRows()
  return {
    free = mem.free, total = mem.total, min = mem.min ~= math.huge and mem.min or mem.free, minAt = mem.minAt,
    usedLow = mem.usedLowShown > 0 and math.min(mem.usedLowShown, mem.usedLow or math.huge) or mem.usedLow,
    components = comps.n, byType = comps.byType, energy = energy,
    worstTask = worst, worstMs = worstMs * 1000,
    pollAvg = p and p.n > 0 and p.tot / p.n * 1000 or 0, pollMax = p and p.max * 1000 or 0,
    lagMax = late.max * 1000, calls = ncalls, robots = rs,
  }
end

perf.HEADER = HEADER
return perf
