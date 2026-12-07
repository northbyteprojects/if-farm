-- tlib.lua: shared helpers for the in-game tests (OpenOS). Load with:  local t = dofile(require("shell").resolve("tlib.lua"))
--
--   t.open(name)        start a log: prints to the screen and writes /home/logs/<name>.txt
--   t.log(...)          print a line (to screen and log)
--   t.close()           finish the log
--   t.call(obj, m, ...) call method m on a component, userdata value or table; tries obj.m(...) then obj.m(obj, ...)
--   t.find(pattern)     list components whose type matches a Lua pattern (case-insensitive)
--   t.gunzip(s)         decompress gzip bytes (OpenComputers gives item NBT as gzip; the data card only does zlib)
--   t.nbt(s)            parse uncompressed NBT bytes into Lua tables
--   t.dump(v, depth)    print a value as an indented tree
--
-- Works on Lua 5.2 and 5.3 (no bit operators, no string.unpack).

local t = {}
local fs = require("filesystem")
local component = require("component")

local logfile, logname, loglines
function t.open(name)
  fs.makeDirectory("/home/logs")
  local path = "/home/logs/" .. name .. ".txt"
  -- keep the previous run's log as <name>.prev.txt, so a second run doesn't lose the first
  if fs.exists(path) then
    if fs.exists("/home/logs/" .. name .. ".prev.txt") then fs.remove("/home/logs/" .. name .. ".prev.txt") end
    fs.rename(path, "/home/logs/" .. name .. ".prev.txt")
  end
  logfile = io.open(path, "w")
  logname, loglines = name, {}
  local machine = component.isAvailable("robot") and "robot" or "computer"
  t.log("== " .. name .. " on the " .. machine .. " (uptime " .. string.format("%.1f", require("computer").uptime()) .. " s)")
end
function t.log(...)
  local parts = {}
  for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
  local line = table.concat(parts, " ")
  print(line)
  if logfile then logfile:write(line, "\n") logfile:flush() end
  if loglines then loglines[#loglines + 1] = line end
end

-- ---------- log upload: each finished test is posted as a comment on a secret gist ----------
-- /home/gist.cfg holds two lines: the gist id, then a GitHub token that can only write gists (made by setgist.lua).
-- The internet card can't send PATCH, so a gist file can't be edited; comments are added with POST instead.

local function readCfg()
  local f = io.open("/home/gist.cfg", "r")
  if not f then return nil end
  local id, token = f:read("*l"), f:read("*l")
  f:close()
  if not id or id == "" or not token or token == "" then return nil end
  return id, token
end

-- JSON string, ASCII only (the card writes the body in the JVM's default charset). Built byte by byte: OpenComputers
-- runs Lua patterns on strings of 500+ bytes in a very slow engine.
local function jsonString(s)
  local out = {'"'}
  for i = 1, #s do
    local b = s:byte(i)
    if b == 34 then out[#out + 1] = '\\"'
    elseif b == 92 then out[#out + 1] = "\\\\"
    elseif b == 10 then out[#out + 1] = "\\n"
    elseif b == 9 then out[#out + 1] = "\\t"
    elseif b < 32 then out[#out + 1] = " "
    elseif b >= 128 then out[#out + 1] = "?"
    else out[#out + 1] = string.char(b) end
  end
  out[#out + 1] = '"'
  return table.concat(out)
end

-- POST one comment; returns true, or nil and a reason
function t.postComment(text)
  local id, token = readCfg()
  if not id then return nil, "no /home/gist.cfg (run setgist)" end
  if not component.isAvailable("internet") then return nil, "no internet card" end
  local inet = component.internet
  local computer = require("computer")
  local body = "{\"body\":" .. jsonString("```\n" .. text .. "\n```") .. "}"
  local ok, h = pcall(inet.request, "https://api.github.com/gists/" .. id .. "/comments", body, {
    ["Authorization"] = "token " .. token, ["Accept"] = "application/vnd.github+json",
    ["Content-Type"] = "application/json", ["User-Agent"] = "if-farm-tests"})
  if not ok or not h then return nil, "request refused: " .. tostring(h) end
  local deadline = computer.uptime() + 20
  while true do
    local cok, done, cerr = pcall(h.finishConnect)
    if not cok then
      local code = select(2, pcall(h.response))
      h.close()
      return nil, "HTTP error " .. tostring(code) .. " (" .. tostring(done) .. ")"
    end
    if done then break end
    if done == nil then h.close() return nil, "connection failed: " .. tostring(cerr) end
    if computer.uptime() > deadline then h.close() return nil, "timed out" end
    os.sleep(0.1)
  end
  local code = h.response()
  h.close()
  if code ~= 201 then return nil, "HTTP " .. tostring(code) end
  return true
end

-- upload the current log in pieces small enough for one comment each
local function upload()
  if not readCfg() or not loglines then return end
  local pieces, cur, size = {}, {}, 0
  for _, line in ipairs(loglines) do
    if size + #line > 50000 and #cur > 0 then pieces[#pieces + 1] = cur cur, size = {}, 0 end
    cur[#cur + 1] = line
    size = size + #line + 1
  end
  if #cur > 0 then pieces[#pieces + 1] = cur end
  for i, p in ipairs(pieces) do
    local head = #pieces > 1 and ("(" .. logname .. ", part " .. i .. " of " .. #pieces .. ")\n") or ""
    local ok, err = t.postComment(head .. table.concat(p, "\n"))
    if not ok then print("Log upload failed: " .. tostring(err)) return end
  end
  print("(log uploaded)")
end

function t.close()
  if logfile then logfile:close() logfile = nil end
  print("(log saved in /home/logs)")
  upload()
  loglines = nil
end

function t.call(obj, m, ...)
  local ok, f = pcall(function() return obj[m] end)
  if not ok or f == nil then return nil, "no method " .. tostring(m) end
  local r = table.pack(pcall(f, ...))
  if r[1] then return table.unpack(r, 2, r.n) end
  local r2 = table.pack(pcall(f, obj, ...))
  if r2[1] then return table.unpack(r2, 2, r2.n) end
  return nil, tostring(r[2])
end

-- Method names of a component proxy or of an object a component returned (OpenComputers wraps both as tables whose
-- fields are the callable methods).
function t.methods(obj)
  local names = {}
  if type(obj) ~= "table" then return names end
  for k, v in pairs(obj) do
    if type(k) == "string" and (type(v) == "table" or type(v) == "function") then names[#names + 1] = k end
  end
  table.sort(names)
  return names
end

-- Every Logistics Pipes pipe the computer is cabled to. In this Logistics Pipes version a pipe component only offers
-- getPipe(); the object it returns carries the real methods (getRouterUUID, getAvailableItems, makeRequest, ...).
function t.lppipes()
  local out = {}
  for _, c in ipairs(t.find("logisticspipe")) do
    local pipe, err = t.call(component.proxy(c.address), "getPipe")
    out[#out + 1] = {address = c.address, pipe = pipe, err = err}
  end
  return out
end

function t.find(pattern)
  local out = {}
  for addr, typ in component.list() do
    if typ:lower():find(pattern:lower()) then out[#out + 1] = {address = addr, type = typ} end
  end
  table.sort(out, function(a, b) return a.type < b.type end)
  return out
end

-- ---------- inflate (RFC 1951), after zlib's puff.c ----------
local function reader(s, pos) return {s = s, pos = pos, buf = 0, cnt = 0} end
local function bits(r, n)
  while r.cnt < n do
    local b = r.s:byte(r.pos)
    if not b then error("compressed data ended early") end
    r.pos = r.pos + 1
    r.buf = r.buf + b * 2 ^ r.cnt
    r.cnt = r.cnt + 8
  end
  local p = 2 ^ n
  local v = r.buf % p
  r.buf = (r.buf - v) / p
  r.cnt = r.cnt - n
  return math.floor(v)
end
local function build(lengths, n)
  local count, offs, sym = {}, {}, {}
  for i = 0, 15 do count[i] = 0 end
  for i = 0, n - 1 do local l = lengths[i] or 0 count[l] = count[l] + 1 end
  offs[1] = 0
  for i = 1, 14 do offs[i + 1] = offs[i] + count[i] end
  for i = 0, n - 1 do
    local l = lengths[i] or 0
    if l ~= 0 then sym[offs[l]] = i offs[l] = offs[l] + 1 end
  end
  return {count = count, sym = sym}
end
local function decode(r, h)
  local code, first, index = 0, 0, 0
  for len = 1, 15 do
    code = code + bits(r, 1)
    local c = h.count[len]
    if code - c < first then return h.sym[index + (code - first)] end
    index = index + c
    first = (first + c) * 2
    code = code * 2
  end
  error("bad compressed data")
end
local LBASE = {[0]=3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258}
local LEXT  = {[0]=0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0}
local DBASE = {[0]=1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577}
local DEXT  = {[0]=0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13}
local ORDER = {16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15}
local fixedL, fixedD
local function codes(r, out, lcode, dcode)
  while true do
    local sym = decode(r, lcode)
    if sym < 256 then
      out[#out + 1] = sym
    elseif sym == 256 then
      return
    else
      sym = sym - 257
      if sym >= 29 then error("bad length code") end
      local len = LBASE[sym] + bits(r, LEXT[sym])
      local ds = decode(r, dcode)
      if ds >= 30 then error("bad distance code") end
      local dist = DBASE[ds] + bits(r, DEXT[ds])
      local n = #out
      if dist > n then error("distance too far back") end
      for i = 1, len do out[n + i] = out[n + i - dist] end
    end
  end
end
local function inflate(s, pos)
  local r, out = reader(s, pos), {}
  repeat
    local last = bits(r, 1)
    local typ = bits(r, 2)
    if typ == 0 then
      r.buf, r.cnt = 0, 0
      local a, b = s:byte(r.pos, r.pos + 1)
      local len = a + b * 256
      r.pos = r.pos + 4
      for i = 0, len - 1 do out[#out + 1] = s:byte(r.pos + i) end
      r.pos = r.pos + len
    elseif typ == 1 then
      if not fixedL then
        local l = {}
        for i = 0, 143 do l[i] = 8 end
        for i = 144, 255 do l[i] = 9 end
        for i = 256, 279 do l[i] = 7 end
        for i = 280, 287 do l[i] = 8 end
        fixedL = build(l, 288)
        local d = {}
        for i = 0, 29 do d[i] = 5 end
        fixedD = build(d, 30)
      end
      codes(r, out, fixedL, fixedD)
    elseif typ == 2 then
      local nlen, ndist, ncode = bits(r, 5) + 257, bits(r, 5) + 1, bits(r, 4) + 4
      local lengths = {}
      for i = 1, 19 do lengths[ORDER[i]] = 0 end
      for i = 1, ncode do lengths[ORDER[i]] = bits(r, 3) end
      local lencode = build(lengths, 19)
      local all, idx = {}, 0
      while idx < nlen + ndist do
        local sym = decode(r, lencode)
        if sym < 16 then
          all[idx] = sym idx = idx + 1
        else
          local len, rep = 0, 0
          if sym == 16 then
            if idx == 0 then error("repeat with no previous length") end
            len = all[idx - 1] rep = 3 + bits(r, 2)
          elseif sym == 17 then rep = 3 + bits(r, 3)
          else rep = 11 + bits(r, 7) end
          for _ = 1, rep do all[idx] = len idx = idx + 1 end
        end
      end
      local l, d = {}, {}
      for i = 0, nlen - 1 do l[i] = all[i] end
      for i = 0, ndist - 1 do d[i] = all[nlen + i] end
      codes(r, out, build(l, nlen), build(d, ndist))
    else
      error("bad block type")
    end
  until last == 1
  local parts = {}
  for i = 1, #out, 4096 do parts[#parts + 1] = string.char(table.unpack(out, i, math.min(i + 4095, #out))) end
  return table.concat(parts)
end

function t.gunzip(s)
  local b1, b2, _, flg = s:byte(1, 4)
  if b1 ~= 0x1f or b2 ~= 0x8b then error("not gzip data") end
  local pos = 11
  if flg % 8 >= 4 then local a, b = s:byte(pos, pos + 1) pos = pos + 2 + a + b * 256 end
  if flg % 16 >= 8 then while s:byte(pos) ~= 0 do pos = pos + 1 end pos = pos + 1 end
  if flg % 32 >= 16 then while s:byte(pos) ~= 0 do pos = pos + 1 end pos = pos + 1 end
  if flg % 4 >= 2 then pos = pos + 2 end
  return inflate(s, pos)
end

-- ---------- NBT (big-endian) ----------
local function u(s, p, n) local v = 0 for i = 0, n - 1 do v = v * 256 + s:byte(p + i) end return v end
local function signed(v, n)
  local half = 2 ^ (8 * n - 1)
  if v >= half then v = v - 2 * half end
  return math.tointeger and math.tointeger(v) or v
end
local function f32(s, p)
  local b1, b2, b3, b4 = s:byte(p, p + 3)
  local sign = b1 >= 128 and -1 or 1
  local e = (b1 % 128) * 2 + math.floor(b2 / 128)
  local m = (b2 % 128) * 65536 + b3 * 256 + b4
  if e == 0 then return sign * m * 2 ^ -149 elseif e == 255 then return m == 0 and sign * math.huge or 0 / 0 end
  return sign * (1 + m / 2 ^ 23) * 2 ^ (e - 127)
end
local function f64(s, p)
  local b = {s:byte(p, p + 7)}
  local sign = b[1] >= 128 and -1 or 1
  local e = (b[1] % 128) * 16 + math.floor(b[2] / 16)
  local m = (b[2] % 16)
  for i = 3, 8 do m = m * 256 + b[i] end
  if e == 0 then return sign * m * 2 ^ -1074 elseif e == 2047 then return m == 0 and sign * math.huge or 0 / 0 end
  return sign * (1 + m / 2 ^ 52) * 2 ^ (e - 1023)
end
local readTag
local function readPayload(s, p, typ)
  if typ == 1 then return signed(u(s, p, 1), 1), p + 1
  elseif typ == 2 then return signed(u(s, p, 2), 2), p + 2
  elseif typ == 3 then return signed(u(s, p, 4), 4), p + 4
  elseif typ == 4 then return signed(u(s, p, 8), 8), p + 8
  elseif typ == 5 then return f32(s, p), p + 4
  elseif typ == 6 then return f64(s, p), p + 8
  elseif typ == 7 then local n = u(s, p, 4) return "<" .. n .. " bytes>", p + 4 + n
  elseif typ == 8 then local n = u(s, p, 2) return s:sub(p + 2, p + 1 + n), p + 2 + n
  elseif typ == 9 then
    local et, n = s:byte(p), signed(u(s, p + 1, 4), 4)
    local list, q = {}, p + 5
    for i = 1, n do list[i], q = readPayload(s, q, et) end
    return list, q
  elseif typ == 10 then
    local c, q = {}, p
    while true do
      local tt = s:byte(q)
      if tt == 0 then return c, q + 1 end
      local name, v
      name, v, q = readTag(s, q)
      c[name] = v
    end
  elseif typ == 11 then
    local n = u(s, p, 4)
    local a = {}
    for i = 1, n do a[i] = signed(u(s, p + 4 * i, 4), 4) end
    return a, p + 4 + 4 * n
  end
  error("unknown NBT tag type " .. tostring(typ))
end
readTag = function(s, p)
  local typ = s:byte(p)
  local n = u(s, p + 1, 2)
  local name = s:sub(p + 3, p + 2 + n)
  local v, q = readPayload(s, p + 3 + n, typ)
  return name, v, q
end
function t.nbt(s)
  local _, v = readTag(s, 1)
  return v
end

function t.dump(v, depth, indent, key)
  depth, indent = depth or 6, indent or ""
  local k = key and (tostring(key) .. " = ") or ""
  if type(v) ~= "table" then t.log(indent .. k .. tostring(v)) return end
  if depth <= 0 then t.log(indent .. k .. "{...}") return end
  t.log(indent .. k .. "{")
  local keys = {}
  for kk in pairs(v) do keys[#keys + 1] = kk end
  table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
  for _, kk in ipairs(keys) do t.dump(v[kk], depth - 1, indent .. "  ", kk) end
  t.log(indent .. "}")
end

return t
