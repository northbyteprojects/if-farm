-- raw OC API checks: component, computer, filesystem, eeprom, unicode, coroutine yield through user coroutines
local T = component.list("simtest")
local t = component.proxy(next(T))
local function check(name, ok, detail) t.check(name, ok and true or false, detail and tostring(detail) or "") end

-- no OpenOS globals
check("no require/io/print/os.sleep", require == nil and io == nil and print == nil and os.sleep == nil)
check("lua 5.3", _VERSION == "Lua 5.3" and math.type(1) == "integer")

-- component
local types = {}
for addr, typ in component.list() do types[typ] = addr end
check("component.list iterates", types.eeprom ~= nil and types.filesystem ~= nil and types.modem ~= nil)
local n = 0
for a, ty in pairs(component.list("filesystem")) do n = n + 1 end
check("pairs(component.list(filter))", n >= 2, n)
check("exact filter", next(component.list("file", true)) == nil and next(component.list("file")) ~= nil)
check("component.type", component.type(types.eeprom) == "eeprom")
check("component.type unknown", select(2, component.type("nope")) == "no such component")
local px = component.proxy(types.eeprom)
check("proxy fields", px.address == types.eeprom and px.type == "eeprom" and type(px.getSize) == "function")
check("eeprom size", px.getSize() == 4096 and px.getDataSize() == 256)
check("component.methods", component.methods(types.eeprom).get == true)
check("invoke unknown method fails", not pcall(component.invoke, types.eeprom, "nothing"))

-- computer
check("computer.address", type(computer.address()) == "string" and #computer.address() == 36)
check("tmpAddress is a filesystem", component.type(computer.tmpAddress()) == "filesystem")
local t0 = computer.uptime()
local sig = computer.pullSignal(1.0)
check("pullSignal timeout returns nil", sig == nil)
check("virtual clock advanced", math.abs(computer.uptime() - t0 - 1.0) < 0.06, computer.uptime() - t0)
computer.pushSignal("hello", 1, "two", true)
local a, b2, c, d = computer.pullSignal(5)
check("pushSignal round trip", a == "hello" and b2 == 1 and c == "two" and d == true)
check("energy", computer.energy() > 0 and computer.maxEnergy() >= computer.energy())
check("memory", computer.totalMemory() > computer.freeMemory() and computer.freeMemory() > 0)
check("checkArg", not pcall(checkArg, 1, 5, "string") and pcall(checkArg, 1, "x", "string"))
check("os.time/clock", type(os.time()) == "number" and type(os.clock()) == "number")

-- a pullSignal inside a nested coroutine reaches the machine (as OC allows)
local co = coroutine.wrap(function()
  computer.pushSignal("inner")
  local s = computer.pullSignal(2)
  coroutine.yield(s)
  return "end"
end)
check("pullSignal inside coroutine", co() == "inner" and co() == "end")
local gen = coroutine.wrap(function() for i = 1, 3 do coroutine.yield(i) end end)
check("plain coroutine yield", gen() == 1 and gen() == 2)

-- filesystem
local fsa
for a2 in component.list("filesystem") do if a2 ~= computer.tmpAddress() then fsa = a2 end end
local fs = component.proxy(fsa)
check("fs starts empty", #fs.list("/") == 0 and fs.isReadOnly() == false)
local h = fs.open("/x.txt", "w")
check("open for write", type(h) == "number")
check("write", fs.write(h, "hello ") and fs.write(h, "world"))
fs.close(h)
check("size/exists", fs.exists("/x.txt") and fs.size("/x.txt") == 11 and not fs.isDirectory("/x.txt"))
check("makeDirectory", fs.makeDirectory("/d/e") and fs.isDirectory("/d") and fs.isDirectory("/d/e"))
h = fs.open("/d/e/f.bin", "wb")
fs.write(h, string.rep("A", 5000))
fs.close(h)
h = fs.open("/d/e/f.bin", "rb")
local chunk = fs.read(h, math.huge)
check("read is capped at 2048 bytes", #chunk == 2048, #chunk)
local total = #chunk
while true do local c2 = fs.read(h, math.huge) if not c2 then break end total = total + #c2 end
check("read loop reaches EOF", total == 5000, total)
check("seek", fs.seek(h, "set", 10) == 10 and fs.read(h, 3) == "AAA")
fs.close(h)
check("open missing", fs.open("/nope", "r") == nil)
check("open in missing dir", fs.open("/zz/y", "w") == nil)
local l = fs.list("/")
table.sort(l)
check("list marks dirs", l[1] == "d/" and l[2] == "x.txt", table.concat(l, ","))
check("rename", fs.rename("/x.txt", "/y.txt") and fs.exists("/y.txt") and not fs.exists("/x.txt"))
h = fs.open("/z.txt", "w") fs.write(h, "z") fs.close(h)
check("rename onto existing file fails (OC)", fs.rename("/z.txt", "/y.txt") == false)
check("remove", fs.remove("/y.txt") and fs.rename("/z.txt", "/y.txt") and fs.exists("/y.txt"))
check("remove dir recursive", fs.remove("/d") and not fs.exists("/d/e/f.bin"))
local hs = {}
for i = 1, 16 do hs[i] = fs.open("/y.txt", "r") end
check("16 handles ok", type(hs[16]) == "number")
check("17th handle refused", not pcall(fs.open, "/y.txt", "r"))
for i = 1, 16 do fs.close(hs[i]) end
check("spaceUsed/Total", fs.spaceUsed() == 1 and fs.spaceTotal() > 1000)

-- eeprom data
px.setData("abc")
check("eeprom data", px.getData() == "abc")
check("eeprom data too big", not pcall(px.setData, string.rep("x", 257)))
check("eeprom set too big", not pcall(px.set, string.rep("x", 4097)))

-- unicode
check("unicode.len", unicode.len("h\u{e9}llo") == 5 and #"h\u{e9}llo" == 6)
check("unicode.sub", unicode.sub("h\u{e9}llo", 2, 3) == "\u{e9}l" and unicode.sub("hello", -3) == "llo")
check("unicode.char/upper/lower", unicode.char(72, 105) == "Hi" and unicode.upper("ab") == "AB" and unicode.lower("AB") == "ab")
check("unicode.wlen", unicode.wlen("a\u{4e2d}") == 3)

-- sandbox
check("load with env", load("return x", "c", "t", {x = 7})() == 7)
check("load default env is the sandbox", load("return type(component)")() == "table")
check("no debug.sethook", debug.sethook == nil)
t.done()
