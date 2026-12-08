-- Full-screen text editor (used for the config file). Event driven: open() returns at once and the handlers
-- registered on first use do the work. Keys: arrows, PgUp/PgDn, Home/End, Backspace/Delete, Enter, Tab (2 spaces),
-- Ctrl+S save, Ctrl+Q quit (asks again if there are unsaved changes), F4 next error. (Escape is no use: in
-- Minecraft it closes the screen before the computer sees it.)
local screen = require("screen")

local editor = {}

local ulen = (unicode and unicode.len) or string.len
local usub = (unicode and unicode.sub) or string.sub

local E = nil            -- the open editor state, nil when closed
local handlersSet = false
local ctrl = false

local function clampCursor()
  if E.cy < 1 then E.cy = 1 end
  if E.cy > #E.lines then E.cy = #E.lines end
  local n = ulen(E.lines[E.cy])
  if E.cx < 1 then E.cx = 1 end
  if E.cx > n + 1 then E.cx = n + 1 end
end

local function layout()
  local w, h = screen.size()
  local nErr = E.errors and math.min(#E.errors, 6) or 0
  local panel = nErr > 0 and (nErr + 1) or 0
  local gut = #tostring(#E.lines) + 1
  return { w = w, h = h, panel = panel, nErr = nErr, gut = gut, top = 2, rows = h - 2 - panel, cols = w - gut }
end

local function scrollIntoView(L)
  if E.cy < E.ty + 1 then E.ty = E.cy - 1 end
  if E.cy > E.ty + L.rows then E.ty = E.cy - L.rows end
  if E.ty < 0 then E.ty = 0 end
  if E.cx < E.tx + 1 then E.tx = E.cx - 1 end
  if E.cx > E.tx + L.cols - 1 then E.tx = E.cx - L.cols + 1 end
  if E.tx < 0 then E.tx = 0 end
end

local function drawEditor()
  if not E then return end
  clampCursor()
  local L = layout()
  scrollIntoView(L)
  local c = screen.c
  -- title bar
  screen.fill(1, 1, L.w, 1, " ", c.fg, c.barbg)
  screen.text(1, 1, " Edit " .. E.path .. (E.modified and " [modified]" or ""), c.fg, c.barbg)
  local pos = string.format("Ln %d/%d Col %d ", E.cy, #E.lines, E.cx)
  screen.text(L.w - #pos + 1, 1, pos, c.accent, c.barbg)
  -- text
  local errAt = {}
  if E.errors then for _, e in ipairs(E.errors) do if e.line then errAt[e.line] = true end end end
  for r = 1, L.rows do
    local ln = E.ty + r
    local y = L.top + r - 1
    screen.fill(1, y, L.w, 1, " ", c.fg, c.bg)
    local line = E.lines[ln]
    if line then
      screen.text(1, y, string.format("%" .. (L.gut - 1) .. "d ", ln), errAt[ln] and c.err or c.gutter, c.bg)
      local seg = usub(line, E.tx + 1, E.tx + L.cols)
      -- dim the comment tail unless the "--" sits inside a string (crude: count quotes before it)
      local cut = nil
      local from = 1
      while true do
        local s = seg:find("--", from, true)
        if not s then break end
        local before = seg:sub(1, s - 1)
        local _, q1 = before:gsub('"', "")
        local _, q2 = before:gsub("'", "")
        if q1 % 2 == 0 and q2 % 2 == 0 then cut = s; break end
        from = s + 1
      end
      if cut then
        screen.text(L.gut + 1, y, seg:sub(1, cut - 1), c.fg, c.bg)
        screen.text(L.gut + cut, y, seg:sub(cut), c.dim, c.bg)
      else
        screen.text(L.gut + 1, y, seg, c.fg, c.bg)
      end
      if ln == E.cy then
        -- cursor: the character under it drawn inverted (a space past the end of the line)
        local cx = E.cx - E.tx
        local ch = usub(line, E.cx, E.cx)
        if ch == "" then ch = " " end
        screen.text(L.gut + cx, y, ch, c.selfg, c.selbg)
      end
    end
  end
  -- error panel
  if L.panel > 0 then
    local y0 = L.h - L.panel
    screen.fill(1, y0, L.w, L.panel, " ", c.err, c.bg)
    screen.text(1, y0, string.format(" %d problem(s), F4 = next", #E.errors), c.err, c.bg)
    for i = 1, L.nErr do
      local e = E.errors[i]
      local t = (e.line and ("Line " .. e.line .. ": ") or "") .. tostring(e.msg)
      screen.text(2, y0 + i, screen.pad(t, L.w - 2), c.fg, c.bg)
    end
  end
  -- help / status line
  screen.fill(1, L.h, L.w, 1, " ", c.fg, c.barbg)
  local msg = E.msg or "Ctrl+S save   Ctrl+Q quit   F4 next error"
  screen.text(2, L.h, screen.pad(msg, L.w - 2), E.msgFg or c.fg, c.barbg)
end

local handlerIds = {}

local function close()
  local cb = E and E.onClose
  E = nil
  -- let go of the event handlers, so the whole module can be collected once the UI drops it (ui: rt.unload)
  for _, id in ipairs(handlerIds) do rt.off(id) end
  handlerIds, handlersSet = {}, false
  if cb then pcall(cb) end
end

local function setMsg(text, fg) E.msg = text; E.msgFg = fg end

local function insertText(s)
  s = s:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\t", "  ")
  local line = E.lines[E.cy]
  local head, tail = usub(line, 1, E.cx - 1), usub(line, E.cx)
  local parts = {}
  for part in (s .. "\n"):gmatch("(.-)\n") do parts[#parts + 1] = part end
  if #parts == 1 then
    E.lines[E.cy] = head .. parts[1] .. tail
    E.cx = E.cx + ulen(parts[1])
  else
    E.lines[E.cy] = head .. parts[1]
    for i = 2, #parts - 1 do table.insert(E.lines, E.cy + i - 1, parts[i]) end
    table.insert(E.lines, E.cy + #parts - 1, parts[#parts] .. tail)
    E.cy = E.cy + #parts - 1
    E.cx = ulen(parts[#parts]) + 1
  end
  E.modified = true
  E.msg = nil
end

local function jumpToError(i)
  local e = E.errors and E.errors[i]
  if not e then return end
  E.errIndex = i
  if e.line then E.cy = math.max(1, math.min(e.line, #E.lines)); E.cx = 1 end
end

local function doSave()
  if not E.onSave then setMsg("Nothing to save to", screen.c.err); return end
  local parts = {}
  for _, l in ipairs(E.lines) do parts[#parts + 1] = l; parts[#parts + 1] = "\n" end
  local text = require("fs").join(parts)   -- not table.concat: see fs.join
  local ok, r1, r2 = pcall(E.onSave, text)
  if not ok then
    E.errors = { { msg = "save failed: " .. tostring(r1) } }
    setMsg("Save failed", screen.c.err)
    return
  end
  local errs
  if r1 == true then
    E.errors = nil
    E.modified = false
    setMsg(type(r2) == "string" and r2 or "Saved", screen.c.ok)
    return
  elseif type(r1) == "table" then errs = r1
  elseif type(r2) == "table" then errs = r2
  else errs = { { msg = tostring(r2 or r1 or "rejected") } } end
  E.errors = errs
  E.errIndex = 0
  setMsg("Not saved: fix the problems below", screen.c.err)
  local first = 1
  for i, e in ipairs(errs) do if e.line then first = i; break end end
  jumpToError(first)
end

-- one frame, drawn off-screen when the GPU has video memory and shown at once
local function draw()
  if not E then return end
  screen.beginFrame()
  local ok, err = pcall(drawEditor)
  screen.endFrame()
  if not ok then error(err, 0) end
end

-- input handlers ask for a redraw; it happens once no more input is waiting (a held key does not queue up)
local function redraw()
  if rt.idle then rt.idle("editor", draw) else draw() end
end

local function onKey(_, _, char, code)
  if not E or not E.active then return end
  if code == 29 or code == 157 then ctrl = true; return end
  local L = layout()
  if E.confirmQuit then
    if ctrl and code == 16 then close(); return end
    E.confirmQuit = false
    setMsg(nil)
    redraw()
    return
  end
  E.msg = nil
  if ctrl then
    if code == 31 then doSave()
    elseif code == 16 then
      if E.modified then
        E.confirmQuit = true
        setMsg("Unsaved changes. Ctrl+Q again to discard, any other key to keep editing", screen.c.warn)
      else close(); return end
    end
  elseif code == 1 then
    if E.modified then
      E.confirmQuit = true
      setMsg("Unsaved changes. Ctrl+Q again to discard, any other key to keep editing", screen.c.warn)
    else close(); return end
  elseif code == 200 then E.cy = E.cy - 1
  elseif code == 208 then E.cy = E.cy + 1
  elseif code == 203 then
    if E.cx > 1 then E.cx = E.cx - 1
    elseif E.cy > 1 then E.cy = E.cy - 1; E.cx = ulen(E.lines[E.cy]) + 1 end
  elseif code == 205 then
    if E.cx <= ulen(E.lines[E.cy]) then E.cx = E.cx + 1
    elseif E.cy < #E.lines then E.cy = E.cy + 1; E.cx = 1 end
  elseif code == 199 then E.cx = 1
  elseif code == 207 then E.cx = ulen(E.lines[E.cy]) + 1
  elseif code == 201 then E.cy = E.cy - L.rows
  elseif code == 209 then E.cy = E.cy + L.rows
  elseif code == 62 then
    if E.errors and #E.errors > 0 then jumpToError(((E.errIndex or 0) % #E.errors) + 1) end
  elseif code == 28 or code == 156 then
    local indent = E.lines[E.cy]:match("^%s*") or ""
    if E.cx <= #indent then indent = indent:sub(1, E.cx - 1) end
    insertText("\n" .. indent)
  elseif code == 14 then
    if E.cx > 1 then
      local line = E.lines[E.cy]
      E.lines[E.cy] = usub(line, 1, E.cx - 2) .. usub(line, E.cx)
      E.cx = E.cx - 1
      E.modified = true
    elseif E.cy > 1 then
      local prev = E.lines[E.cy - 1]
      E.cx = ulen(prev) + 1
      E.lines[E.cy - 1] = prev .. E.lines[E.cy]
      table.remove(E.lines, E.cy)
      E.cy = E.cy - 1
      E.modified = true
    end
  elseif code == 211 then
    local line = E.lines[E.cy]
    if E.cx <= ulen(line) then
      E.lines[E.cy] = usub(line, 1, E.cx - 1) .. usub(line, E.cx + 1)
      E.modified = true
    elseif E.cy < #E.lines then
      E.lines[E.cy] = line .. E.lines[E.cy + 1]
      table.remove(E.lines, E.cy + 1)
      E.modified = true
    end
  elseif code == 15 then insertText("  ")
  elseif char and char >= 32 and char ~= 127 then insertText(utf8.char(char))
  end
  redraw()
end

local function onKeyUp(_, _, _, code)
  if code == 29 or code == 157 then ctrl = false end
end

local function onClipboard(_, _, text)
  if not E or not E.active or type(text) ~= "string" then return end
  insertText(text)
  redraw()
end

local function onTouch(_, _, x, y)
  if not E or not E.active then return end
  local L = layout()
  if y >= L.top and y < L.top + L.rows and E.lines[E.ty + y - L.top + 1] then
    E.cy = E.ty + y - L.top + 1
    E.cx = math.max(1, x - L.gut + E.tx)
    redraw()
  end
end

local function onResize()
  if E then screen.refresh(); draw() end
end

local function setupHandlers()
  if handlersSet then return end
  handlersSet = true
  handlerIds = { rt.on("key_down", onKey), rt.on("key_up", onKeyUp), rt.on("clipboard", onClipboard),
                 rt.on("touch", onTouch), rt.on("screen_resized", onResize) }
end

-- open(path, onSave, opts): opts.text (use instead of the file), opts.errors (shown at once, cursor on the first),
-- opts.onClose (called when the editor closes). Returns true, or nil and a message.
function editor.open(path, onSave, opts)
  opts = opts or {}
  if E then return nil, "already open" end
  local text = opts.text
  if not text then
    local d = rt.fs:read(path)
    text = d or ""
  end
  -- gsub on the whole text uses the string buffer (see fs.join): only when there is something to replace
  if text:find("[\r\t]") then text = text:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\t", "  ") end
  local lines = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines > 1 and lines[#lines] == "" then lines[#lines] = nil end
  E = { path = path, onSave = onSave, onClose = opts.onClose, lines = lines, cx = 1, cy = 1, tx = 0, ty = 0,
        modified = false, errors = opts.errors, active = false }
  if E.errors and #E.errors == 0 then E.errors = nil end
  if E.errors then
    local first = 1
    for i, e in ipairs(E.errors) do if e.line then first = i; break end end
    jumpToError(first)
  end
  ctrl = false
  setupHandlers()
  -- Handlers go live on the next loop turn so the key that opened the editor is not typed into it.
  local ed = E
  local function activate() if E == ed then E.active = true end end
  if rt.after then rt.after(0, activate) else activate() end
  screen.clear()
  draw()
  return true
end

function editor.isOpen() return E ~= nil end

function editor.redraw() if E then draw() end end

return editor
