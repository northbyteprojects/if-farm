-- log: ring buffer (200 lines) mirrored to /ifarm/log.txt, plus the alert list shown on the Alerts page.
-- Alerts survive a reboot only if main wires them to the store (log.load / log.onChange).
local log = {}

local PATH = "/ifarm/log.txt"
local OLD = "/ifarm/log.old.txt"
local MAX_LINES = 200        -- kept in memory for page 5 (the file has everything)
local MAX_BYTES = 64 * 1024

local ring, head, count = {}, 0, 0
local bytes
local alertList = {}

local function now()
  return computer.uptime()
end

local function toDisk(line)
  local rt = rawget(_G, "rt")
  local fs = rt and rt.fs
  if not fs then return end
  if not bytes then bytes = fs:size(PATH) or 0 end
  if bytes > MAX_BYTES then
    fs:remove(OLD)
    fs:rename(PATH, OLD)
    bytes = 0
  end
  line = line .. "\n"
  if fs:append(PATH, line) then bytes = bytes + #line end
end

local function add(level, fmt, ...)
  local text
  if select("#", ...) == 0 then
    text = tostring(fmt)
  else
    local ok, s = pcall(string.format, fmt, ...)
    text = ok and s or (tostring(fmt) .. " " .. tostring(s))
  end
  local line = string.format("[%8.1f] %-5s %s", now(), level, text)
  head = head % MAX_LINES + 1
  ring[head] = line
  if count < MAX_LINES then count = count + 1 end
  pcall(toDisk, line)
end

function log.info(fmt, ...) add("INFO", fmt, ...) end
function log.warn(fmt, ...) add("WARN", fmt, ...) end
function log.error(fmt, ...) add("ERROR", fmt, ...) end

function log.lines(n)
  n = math.min(n or count, count)
  local out = {}
  for i = n - 1, 0, -1 do
    out[#out + 1] = ring[(head - i - 1) % MAX_LINES + 1]
  end
  return out
end

local function changed()
  if log.onChange then pcall(log.onChange, alertList) end
end

function log.alert(id, level, text)
  for _, a in ipairs(alertList) do
    if a.id == id then
      if a.level == level and a.text == text then return end
      a.level, a.text = level, text
      add("ALERT", "%s %s: %s", id, level, text)
      changed()
      local rt = rawget(_G, "rt")
      if rt then rt.emit("alert", a) end
      return
    end
  end
  local a = { id = id, level = level, text = text, since = now() }
  alertList[#alertList + 1] = a
  add("ALERT", "%s %s: %s", id, level, text)
  changed()
  local rt = rawget(_G, "rt")
  if rt then rt.emit("alert", a) end
end

function log.clear(id)
  for i, a in ipairs(alertList) do
    if a.id == id then
      table.remove(alertList, i)
      changed()
      return
    end
  end
end

function log.alerts() return alertList end

-- main calls this with the saved list at start; "since" restarts because uptime does
function log.load(list)
  alertList = {}
  for _, a in ipairs(list or {}) do
    alertList[#alertList + 1] = { id = a.id, level = a.level, text = a.text, since = now() }
  end
end

return log
