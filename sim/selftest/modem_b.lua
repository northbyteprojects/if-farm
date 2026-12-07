local t = component.proxy(next(component.list("simtest")))
local modem = component.proxy(next(component.list("modem")))
modem.open(100)
local seen = 0
local deadline = computer.uptime() + 20
while computer.uptime() < deadline do
  local s = table.pack(computer.pullSignal(deadline - computer.uptime()))
  if s[1] == "modem_message" and s[6] == "ping" then
    seen = seen + 1
    modem.send(s[3], 100, "pong", s[7], s[8], s[9], s[10])
  elseif s[1] == "modem_message" and s[6] == "last" then
    modem.send(s[3], 100, "got last")
    break
  end
end
t.check("b saw the ping once (the 8000 byte packet has another first arg)", seen == 1, seen)
t.done()
