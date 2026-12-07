local t = component.proxy(next(component.list("simtest")))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end
local inet = component.proxy(next(component.list("internet")))
check("http enabled", inet.isHttpEnabled() == true)
local BASE = "https://raw.githubusercontent.com/northbyteprojects/if-farm/main/"
local function fetch(url)
  local h, err = inet.request(url)
  if not h then return nil, err end
  local deadline = computer.uptime() + 20
  while true do
    local ok, cerr = h.finishConnect()
    if ok then break end
    if ok == nil then return nil, cerr end
    if computer.uptime() > deadline then return nil, "timeout" end
    computer.pullSignal(0.05)
  end
  local code = h.response()
  local parts = {}
  while true do
    local c = h.read(math.huge)
    if c == nil then break end
    if c == "" then computer.pullSignal(0.05) else parts[#parts + 1] = c end
  end
  h.close()
  return table.concat(parts), code
end
local body, code = fetch(BASE .. "README.md")
check("repo file served", code == 200 and body and body:find("if%-farm") ~= nil, code)
check("served in chunks", body and #body > 100)
local b2, c2 = fetch(BASE .. "no/such/file.lua")
check("missing file is 404", c2 == 404)
local b3, c3 = fetch("https://example.com/")
check("other host is 404", c3 == 404)
local b4, c4 = fetch(BASE .. "../../etc/passwd")
check("no path escape", c4 == 404)
check("request object has methods", type(inet.request(BASE .. "README.md").finishConnect) == "function")
t.done()
