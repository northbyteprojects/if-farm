-- net_fetch.lua: test 15.8. Can this computer's internet card download from GitHub on this server?
-- Run it on the SERVER (internet access is controlled by the server's OpenComputers config), and in single player too.
--
-- Usage:  net_fetch          fetch the project README
--         net_fetch <url>    fetch any URL

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local computer = require("computer")
local url = ({...})[1] or "https://raw.githubusercontent.com/northbyteprojects/if-farm/main/README.md"

t.open("net_fetch")
if not component.isAvailable("internet") then t.log("No internet card found.") t.close() return end
local inet = component.internet
t.log("HTTP enabled: " .. tostring(inet.isHttpEnabled()))
t.log("Fetching " .. url)

local h, err = inet.request(url)
if not h then t.log("request refused: " .. tostring(err)) t.close() return end
local deadline = computer.uptime() + 20
while true do
  local ok, cerr = h.finishConnect()
  if ok then break end
  if ok == nil then t.log("connection failed: " .. tostring(cerr)) t.close() return end
  if computer.uptime() > deadline then t.log("timed out connecting") t.close() return end
  os.sleep(0.1)
end
local code, msg = h.response()
t.log("Response: " .. tostring(code) .. " " .. tostring(msg))
local parts = {}
while true do
  local chunk, rerr = h.read()
  if chunk == nil then if rerr then t.log("read error: " .. tostring(rerr)) end break end
  if chunk == "" then os.sleep(0.05) else parts[#parts + 1] = chunk end
  if computer.uptime() > deadline + 20 then t.log("timed out reading") break end
end
h.close()
local body = table.concat(parts)
t.log("Received " .. #body .. " bytes. First line: " .. tostring(body:match("[^\n]*")))
t.close()
