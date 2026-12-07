local t = component.proxy(next(component.list("simtest")))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end
local modem = component.proxy(next(component.list("modem")))
check("isWireless / maxPacketSize", modem.isWireless() == true and modem.maxPacketSize() == 8192)
check("open", modem.open(100) == true and modem.open(100) == false and modem.isOpen(100))
check("isOpen other port", modem.isOpen(101) == false)
check("packet over 8192 bytes refused", not pcall(modem.broadcast, 100, string.rep("x", 8200)))
check("packet of ~8000 bytes ok", pcall(modem.broadcast, 100, string.rep("x", 8000)))
check("more than 8 parts refused", not pcall(modem.broadcast, 100, 1, 2, 3, 4, 5, 6, 7, 8, 9))
check("table payload refused", not pcall(modem.broadcast, 100, {}))
local ok = true
for p = 1, 15 do ok = ok and modem.open(1000 + p) end
check("16 ports allowed", ok)
check("17th port refused", not pcall(modem.open, 2000))
modem.close()
check("close() closes all", not modem.isOpen(100))
modem.open(100)
computer.pullSignal(0.5)                       -- let b open its port
local before = {}
modem.broadcast(100, "ping", 42, 1.5, "x\0y", true)
-- our own broadcast must not come back; b answers with a direct message
local got
local deadline = computer.uptime() + 5
while computer.uptime() < deadline do
  local s = table.pack(computer.pullSignal(deadline - computer.uptime()))
  if s[1] == "modem_message" then got = s break end
end
check("reply arrived", got ~= nil)
if got then
  check("signal shape", got[2] == modem.address and got[4] == 100 and type(got[5]) == "number", got[5])
  check("sender is b, not us", got[3] ~= modem.address)
  check("payload types survive", got[6] == "pong" and got[7] == 42 and math.type(got[7]) == "integer"
        and got[8] == 1.5 and got[9] == "x\0y" and got[10] == true)
end
-- a message to a port that is closed here is dropped
local b = got and got[3]
modem.close(100)
modem.send(b, 100, "again")
local s2 = computer.pullSignal(2)
check("closed port gets nothing", s2 == nil)
modem.open(100)
modem.broadcast(100, "last")
local s3 = table.pack(computer.pullSignal(3))
check("second exchange", s3[1] == "modem_message" and s3[6] == "got last")
t.done()
