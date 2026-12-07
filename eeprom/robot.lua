-- Robot EEPROM: wireless network loader. Says hello on port 4711 every 5 s until the main computer sends the robot
-- program in chunks, runs it, and reports a crash if it fails. Minify with tools/minify.py (< 4096 bytes).
-- The EEPROM data holds the journal "id,done" (written by the program); it is sent along with every hello.
local C, P = component, computer
local PORT = 4711
local E = C.list("eeprom")()
local M = C.proxy(C.list("modem")())
M.open(PORT)

local function journal()
  local id, done = (C.invoke(E, "getData") or ""):match("^(.-),([01])$")
  if not id then return "{}" end
  local n = tonumber(id)
  return "{id=" .. (n and id or string.format("%q", id)) .. ",done=" .. (done == "1" and "true" or "false") .. "}"
end

local function decode(s)
  if type(s) ~= "string" then return end
  local f = load("return " .. s, "=msg", "t", {})
  if not f then return end
  local ok, v = pcall(f)
  if ok and type(v) == "table" then return v end
end

local function crash(err)
  M.broadcast(PORT, "{t=\"crash\",err=" .. string.format("%q", tostring(err):sub(1, 1500)) .. "}")
end

while true do
  local parts, got, total, from = {}, 0, nil, nil
  local nextHello = 0
  local code
  while not code do
    local now = P.uptime()
    if now >= nextHello then
      M.broadcast(PORT, "{t=\"hello\",journal=" .. journal() .. "}")
      nextHello = now + 5
    end
    local n, _, src, port, _, s = P.pullSignal(math.max(0, nextHello - P.uptime()))
    if n == "modem_message" and port == PORT then
      local m = decode(s)
      if m and m.t == "prog" and type(m.data) == "string" and type(m.total) == "number" and (not from or from == src) then
        from = src
        if m.total ~= total then parts, got, total = {}, 0, m.total end
        if not parts[m.seq] then
          parts[m.seq] = m.data
          got = got + 1
        end
        if got >= total then
          local keys = {}
          for k in pairs(parts) do keys[#keys + 1] = k end
          table.sort(keys)
          local t = {}
          for i, k in ipairs(keys) do t[i] = parts[k] end
          code = table.concat(t)
        end
      end
    end
  end
  local f, e = load(code, "=agent", "t", _ENV)
  if f then
    local ok, err = xpcall(f, debug and debug.traceback or tostring, M.address, PORT, (C.invoke(E, "getData") or ""))
    if not ok then crash(err) end
  else
    crash(e)
  end
  P.pullSignal(5)
end
