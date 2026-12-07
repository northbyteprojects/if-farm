-- get.lua: download (or update) every test script from GitHub into the current directory. Needs an internet card.
-- First time:  wget -f https://raw.githubusercontent.com/northbyteprojects/if-farm/main/tests/get.lua
-- Then:        get

local internet = require("internet")
local shell = require("shell")

local BASE = "https://raw.githubusercontent.com/northbyteprojects/if-farm/main/tests/"
local FILES = {"get.lua", "tlib.lua", "setgist.lua", "drive.lua", "ifmode.lua", "lp_stock.lua", "lp_request.lua", "robot_nav.lua",
               "robot_inv.lua", "robot_maint.lua", "transposer.lua", "net_fetch.lua", "redstone_watch.lua"}

for _, name in ipairs(FILES) do
  local ok, err = pcall(function()
    local parts = {}
    for chunk in internet.request(BASE .. name .. "?t=" .. tostring(os.time())) do parts[#parts + 1] = chunk end
    local data = table.concat(parts)
    if #data == 0 then error("empty download") end
    local f = assert(io.open(shell.resolve(name), "w"))
    f:write(data)
    f:close()
    print(string.format("%-20s %6d bytes", name, #data))
  end)
  if not ok then print(name .. ": FAILED: " .. tostring(err)) end
end
