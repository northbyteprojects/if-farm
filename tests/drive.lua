-- drive.lua: drive the robot by hand (breaking a robot in creative mode deletes it, so move it with this instead).
-- Not called "go": OpenOS robots already have a built-in "go" command (it takes whole words: go forward 3), and it wins.
--
-- Usage:  drive f 3  forward 3      drive b 2 back 2
--         drive u 1  up 1           drive d 1 down 1
--         drive l    turn left      drive r   turn right      drive a turn around
-- Several moves in one line work too:  drive f 3 l f 2

local robot = require("robot")
local args = {...}
if #args == 0 then print("Usage: drive f 3 | b 2 | u 1 | d 1 | l | r | a   (several allowed: drive f 3 l f 2)") return end

local moves = {f = robot.forward, b = robot.back, u = robot.up, d = robot.down}
local turns = {l = robot.turnLeft, r = robot.turnRight, a = robot.turnAround}
local i = 1
while i <= #args do
  local cmd = args[i]:lower()
  if turns[cmd] then
    turns[cmd]()
    i = i + 1
  elseif moves[cmd] then
    local n = tonumber(args[i + 1] or "") or 1
    if tonumber(args[i + 1] or "") then i = i + 2 else i = i + 1 end
    for step = 1, n do
      local ok, why = moves[cmd]()
      if not ok then print(cmd .. " step " .. step .. " refused: " .. tostring(why)) return end
    end
  else
    print("Unknown move: " .. cmd) return
  end
end
local _, front = robot.detect()
print("Done. In front: " .. tostring(front))
