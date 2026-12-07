-- Main computer EEPROM: boots /ifarm/src/boot.lua from a hard disk, or installs it from GitHub first.
-- Hold Ctrl while the machine starts for a menu (R = reinstall, B = boot). Minify with tools/minify.py (< 4096 bytes).
local C, P = component, computer
local inv = C.invoke
local BASE = "https://raw.githubusercontent.com/northbyteprojects/if-farm/main/"
local function first(t) return C.list(t)() end

local gpu, scr = first("gpu"), first("screen")
local W, H, y = 80, 25, 0
if gpu and scr then
  inv(gpu, "bind", scr)
  W, H = inv(gpu, "getResolution")
  inv(gpu, "setBackground", 0)
  inv(gpu, "setForeground", 0xFFFFFF)
  inv(gpu, "fill", 1, 1, W, H, " ")
end

local function say(s)
  if not gpu then return end
  for l in (s .. "\n"):gmatch("(.-)\n") do
    if y >= H then
      inv(gpu, "copy", 1, 2, W, H - 1, 0, -1)
      inv(gpu, "fill", 1, H, W, 1, " ")
    else
      y = y + 1
    end
    inv(gpu, "set", 1, y, l:sub(1, W))
  end
end

-- waits for a key; returns its character and code, or nothing after t seconds
local function key(t)
  local stop = P.uptime() + (t or 1e9)
  repeat
    local n, _, ch, code = P.pullSignal(math.min(1, math.max(0, stop - P.uptime())))
    if n == "key_down" then return ch, code end
  until P.uptime() >= stop
end

local E = first("eeprom")

local function find()
  local c = { (inv(E, "getData") or ""):match("%x+%-%x+%-%x+%-%x+%-%x+") }
  for a in C.list("filesystem") do
    if a ~= P.tmpAddress() then c[#c + 1] = a end
  end
  for _, a in ipairs(c) do
    local ok, there = pcall(inv, a, "exists", "/ifarm/src/boot.lua")
    if ok and there then return a end
  end
end

local function read(a, path)
  local h = inv(a, "open", path)
  local t = {}
  repeat
    local d = inv(a, "read", h, math.huge)
    t[#t + 1] = d
  until not d
  inv(a, "close", h)
  return table.concat(t)
end

local function get(url)
  local n = first("internet")
  if not n then error("no internet card", 0) end
  local h = C.proxy(n).request(url .. "?t=" .. os.time())
  local stop = P.uptime() + 30
  while true do
    local ok, done = pcall(h.finishConnect)
    if not ok or done == nil then error("cannot connect: " .. url, 0) end
    if done then break end
    if P.uptime() > stop then error("timed out: " .. url, 0) end
    P.pullSignal(0.1)
  end
  local code = h.response()
  if code ~= 200 then error("HTTP " .. tostring(code) .. ": " .. url, 0) end
  local t = {}
  while true do
    local d = h.read(math.huge)
    if not d then break end
    if #d == 0 then P.pullSignal(0.05) else t[#t + 1] = d end
  end
  h.close()
  return table.concat(t)
end

local function install()
  local disk
  for a in C.list("filesystem") do
    if a ~= P.tmpAddress() and not inv(a, "isReadOnly") then disk = a break end
  end
  if not disk then error("no writable disk", 0) end
  say("Downloading manifest.txt")
  local ver, files = "?", {}
  for l in get(BASE .. "manifest.txt"):gmatch("[^\r\n]+") do
    local v = l:match("^version (%S+)")
    local p, n = l:match("^(%S+) (%d+)$")
    if v then ver = v
    elseif p and (p:find("^src/") or p:find("^data/") or p == "config.example.lua") then
      files[#files + 1] = { p, tonumber(n) }
    end
  end
  for i, f in ipairs(files) do
    say(i .. "/" .. #files .. " " .. f[1])
    local d = get(BASE .. f[1])
    if #d ~= f[2] then error(f[1] .. ": got " .. #d .. " bytes, wanted " .. f[2], 0) end
    inv(disk, "makeDirectory", "/ifarm/" .. (f[1]:match("^(.*)/") or ""))
    local h = inv(disk, "open", "/ifarm/" .. f[1], "wb")
    if not h then error("cannot write " .. f[1], 0) end
    inv(disk, "write", h, d)
    inv(disk, "close", h)
  end
  local h = inv(disk, "open", "/ifarm/version.txt", "wb")
  inv(disk, "write", h, ver .. "\n")
  inv(disk, "close", h)
  inv(E, "setData", disk)
  return disk
end

local function run()
  say("if-farm: hold Ctrl for the menu")
  local menu
  local stop = P.uptime() + 1
  repeat
    local n, _, _, code = P.pullSignal(0.2)
    if n == "key_down" and (code == 29 or code == 157) then menu = true end
  until menu or P.uptime() > stop
  local a = find()
  if menu then
    say("R = reinstall from GitHub, B = boot")
    local ch = key()
    if ch == 82 or ch == 114 then a = nil end
  end
  if not a then a = install() end
  local f, e = load(read(a, "/ifarm/src/boot.lua"), "=boot")
  if not f then error(e, 0) end
  f(a)
  error("boot returned", 0)
end

local ok, e = pcall(run)
say("ERROR: " .. tostring(e))
say("Press a key to reboot")
key()
P.shutdown(true)
