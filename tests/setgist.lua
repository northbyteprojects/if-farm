-- setgist.lua: save the log gist id and a gist-only GitHub token on this machine, then post a test comment.
-- After this, every test uploads its log when it finishes. Run once on each computer or robot that runs tests.
--
-- Usage:  setgist          asks for the gist id and the token (paste with the middle mouse button or Insert)
--         setgist off      delete the saved settings (tests then only save logs locally)

local fs = require("filesystem")
local term = require("term")

if ({...})[1] == "off" then
  fs.remove("/home/gist.cfg")
  print("Removed /home/gist.cfg: logs will no longer be uploaded.")
  return
end

local function ask(prompt, hide)
  io.write(prompt)
  local s = hide and term.read(nil, false, nil, "*") or term.read()
  return (s or ""):match("^%s*(.-)%s*$")
end

local id = ask("Gist id (the long code at the end of the gist's address): ")
local token = ask("GitHub token (gist scope only): ", true)
if id == "" or token == "" then print("Nothing saved: both are needed.") return end

local f = assert(io.open("/home/gist.cfg", "w"))
f:write(id, "\n", token, "\n")
f:close()
print("Saved in /home/gist.cfg. Posting a test comment ...")

local t = dofile(require("shell").resolve("tlib.lua"))
local component = require("component")
local ok, err = t.postComment("setgist check from the " .. (component.isAvailable("robot") and "robot" or "computer") .. " - uploads work.")
if ok then print("It worked: logs will be uploaded from now on.")
else print("Upload failed: " .. tostring(err) .. "\nCheck the id and token, then run setgist again.") end
