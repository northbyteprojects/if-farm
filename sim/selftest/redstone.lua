local t = component.proxy(next(component.list("simtest")))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end
local rs = component.proxy(next(component.list("redstone")))
local b = rs.getBundledInput(2)
check("bundled table of 16, 0-based", type(b) == "table" and b[0] == 0 and b[15] == 0 and b[16] == nil)
check("single colour", rs.getBundledInput(2, 0) == 0 and rs.getInput(2) == 0)
check("bad side", not pcall(rs.getInput, 7))
-- the harness gives farm F1 a problem at t=10 s: the white bundled colour on side 2 goes to 15
local s = table.pack(computer.pullSignal(30))
check("redstone_changed signal", s[1] == "redstone_changed" and s[2] == rs.address and s[3] == 2 and s[4] == 0
      and s[5] == 15 and s[6] == 0, table.concat({tostring(s[1]), tostring(s[3]), tostring(s[4]), tostring(s[5]), tostring(s[6])}, ","))
check("input now on", rs.getBundledInput(2, 0) == 15 and rs.getBundledInput(2)[0] == 15)
check("other colours stay off", rs.getBundledInput(2, 1) == 0)
local s2 = table.pack(computer.pullSignal(30))
check("goes off again when fixed", s2[1] == "redstone_changed" and s2[5] == 0 and s2[6] == 0)
rs.setBundledOutput(1, 3, 9)
check("bundled output", rs.getBundledOutput(1, 3) == 9)
t.done()
