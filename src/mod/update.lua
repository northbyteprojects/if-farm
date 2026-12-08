-- update: pulls new code from GitHub using manifest.txt (first line "version <id>", then "<path> <bytes>" lines) and,
-- when there, manifest.sums ("<path> <adler32>"): only files that differ from the installed ones are fetched.
-- Both functions wait on the network, so call them inside a task.
local update = {}

local MARGIN = 24 * 1024     -- bytes kept free besides the files fetched (logs and the state go on being written)

-- Adler-32, as zlib computes it (tools/manifest.py writes manifest.sums with zlib.adler32)
local function adler(s)
  local a, b = 1, 0
  for i = 1, #s, 4096 do
    local chunk = { s:byte(i, math.min(i + 4095, #s)) }
    for j = 1, #chunk do
      a = (a + chunk[j]) % 65521
      b = (b + a) % 65521
    end
    if i % 65536 == 1 and rt and rt.yield and coroutine.isyieldable() then rt.yield() end
  end
  return b * 65536 + a
end
update._adler = adler

local function freeBytes()
  local addr = rt.fs and rt.fs.address
  if not addr then return nil end
  local ok1, total = pcall(component.invoke, addr, "spaceTotal")
  local ok2, used = pcall(component.invoke, addr, "spaceUsed")
  if not (ok1 and ok2) or type(total) ~= "number" or type(used) ~= "number" or total == math.huge then return nil end
  return total - used
end

local BASE = "https://raw.githubusercontent.com/northbyteprojects/if-farm/main/"
local ROOT = "/ifarm/"

local function sleep(s)
  if rt.sleep and coroutine.isyieldable() then rt.sleep(s) else computer.pullSignal(s) end
end

local function http(path)
  local addr = component.list("internet")()
  if not addr then return nil, "no internet card" end
  local net = component.proxy(addr)
  -- a time stamp keeps the CDN from serving a stale copy
  local ok, h = pcall(net.request, BASE .. path .. "?t=" .. tostring(os.time()))
  if not ok or not h then return nil, "request refused: " .. tostring(h) end
  local deadline = computer.uptime() + 30
  while true do
    local cok, done = pcall(h.finishConnect)
    if not cok or done == nil then pcall(h.close) return nil, "connection failed: " .. tostring(done) end
    if done then break end
    if computer.uptime() > deadline then pcall(h.close) return nil, "timed out" end
    sleep(0.1)
  end
  local rok, code = pcall(h.response)
  if rok and code and code ~= 200 then pcall(h.close) return nil, "HTTP " .. tostring(code) end
  local parts = {}
  while true do
    local ok2, data = pcall(h.read, math.huge)
    if not ok2 then pcall(h.close) return nil, "read failed: " .. tostring(data) end
    if data == nil then break end
    if #data == 0 then
      if computer.uptime() > deadline + 60 then pcall(h.close) return nil, "timed out" end
      sleep(0.05)
    else
      parts[#parts + 1] = data
      deadline = computer.uptime()
    end
  end
  pcall(h.close)
  return require("fs").join(parts)
end

-- only the code the main computer runs; eeprom/ files are flashed by hand
local function installable(path)
  return path:match("^src/") or path:match("^data/") or path == "config.example.lua"
end

local function parse(text)
  local version, files = nil, {}
  for line in text:gmatch("[^\r\n]+") do
    local v = line:match("^version%s+(%S+)")
    if v then
      version = v
    else
      local path, n = line:match("^(%S+)%s+(%d+)$")
      if path and installable(path) then files[#files + 1] = { path = path, bytes = tonumber(n) } end
    end
  end
  return version, files
end

local function localVersion()
  local v = rt.fs:read(ROOT .. "version.txt")
  return v and v:match("%S+")
end

-- returns latest version, list of paths whose size differs here (or that are missing); or nil, reason
function update.check()
  local text, err = http("manifest.txt")
  if not text then return nil, err end
  local version, files = parse(text)
  if not version then return nil, "manifest has no version line" end
  local changed = {}
  for _, f in ipairs(files) do
    if rt.fs:size(ROOT .. f.path) ~= f.bytes then changed[#changed + 1] = f.path end
  end
  return version, changed, version ~= localVersion()
end

-- Downloads everything into /ifarm/new/, checks every size, then moves the files into place and reboots.
-- Returns nil, reason if anything fails; nothing is replaced before all files are in.
function update.install()
  local text, err = http("manifest.txt")
  if not text then return nil, err end
  local version, files = parse(text)
  if not version or #files == 0 then return nil, "manifest is empty" end
  local fs = rt.fs
  fs:remove(ROOT .. "new")
  -- only the files that differ from what is installed (all of them when manifest.sums is missing)
  local sums = {}
  local st = http("manifest.sums")
  if st then
    for line in st:gmatch("[^\r\n]+") do
      local p, a = line:match("^(%S+)%s+(%d+)$")
      if p then sums[p] = tonumber(a) end
    end
  end
  local todo, need = {}, 0
  for _, f in ipairs(files) do
    local same = false
    if sums[f.path] and fs:size(ROOT .. f.path) == f.bytes then
      local cur = fs:read(ROOT .. f.path)
      same = cur ~= nil and #cur == f.bytes and adler(cur) == sums[f.path]
    end
    if not same then todo[#todo + 1] = f need = need + f.bytes end
  end
  log.info("update: %d of %d files changed (%d KB)", #todo, #files, need // 1024)
  -- room for them on this disk: the old logs go first; then give up before anything is written
  local free = freeBytes()
  if free and free < need + MARGIN then
    for _, old in ipairs({ "log.old.txt", "perf.old.log" }) do pcall(function() fs:remove(ROOT .. old) end) end
    free = freeBytes()
    if free and free < need + MARGIN then
      return nil, string.format("not enough disk space: the update needs %d KB, %d KB are free (a Tier 2 hard disk "
        .. "has room for updates)", (need + MARGIN) // 1024, free // 1024)
    end
  end
  local function abort(msg) pcall(function() fs:remove(ROOT .. "new") end) return nil, msg end
  for _, f in ipairs(todo) do
    local data, e = http(f.path)
    if not data then return abort(f.path .. ": " .. tostring(e)) end
    if #data ~= f.bytes then return abort(f.path .. ": got " .. #data .. " bytes, expected " .. f.bytes) end
    local ok, we = fs:write(ROOT .. "new/" .. f.path, data)
    if not ok then return abort(f.path .. ": " .. tostring(we)) end
    log.info("update: got %s", f.path)
  end
  files = todo
  for _, f in ipairs(files) do
    local ok, e = fs:rename(ROOT .. "new/" .. f.path, ROOT .. f.path)
    if not ok then
      fs:remove(ROOT .. f.path)
      ok, e = fs:rename(ROOT .. "new/" .. f.path, ROOT .. f.path)
      if not ok then
        local data = fs:read(ROOT .. "new/" .. f.path)
        ok, e = fs:write(ROOT .. f.path, data or "")
        if not ok then return abort(f.path .. ": " .. tostring(e)) end
      end
    end
  end
  fs:remove(ROOT .. "new")
  fs:write(ROOT .. "version.txt", version .. "\n")
  log.info("update: installed %s, rebooting", version)
  pcall(function() require("store").flush() end)
  computer.shutdown(true)
  return true
end

return update
