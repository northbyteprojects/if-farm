-- GPU helpers shared by the status screen and the editor. ASCII drawing only, so any screen font works.
-- Pages redraw their whole body. With video memory (OpenComputers 1.7.5+, Tier 3 card: 3 screens' worth) a frame is
-- drawn off-screen between screen.beginFrame() and screen.endFrame() and copied in one bitblt, so the screen never
-- shows the half-drawn frame (a full redraw directly to the screen takes more than a tick: it flashes). Without
-- video memory everything draws straight to the screen.
local screen = {}

local ulen = (unicode and unicode.len) or string.len
local usub = (unicode and unicode.sub) or string.sub

local gpu, W, H, depth = nil, 80, 25, 1
local curFg, curBg
local vbuf                    -- video memory page holding the frame, or nil (draw straight to the screen)

-- Colour sets by colour depth. Tier 2 (4 bit) gets few, well separated colours; depth 1 is black and white
-- with inverse video for highlights.
local SETS = {
  [8] = { fg = 0xE0E0E0, bg = 0x000000, dim = 0x8A8A8A, accent = 0x55AAFF, ok = 0x55DD55, warn = 0xFFCC33,
          err = 0xFF5555, selfg = 0xFFFFFF, selbg = 0x2A4A7A, barbg = 0x1E2832, tabsel = 0x3C7ACF,
          editbg = 0x8A4A10, bannerfg = 0xFFFF55, bannerbg = 0xAA2222, gutter = 0x6A6A6A },
  [4] = { fg = 0xFFFFFF, bg = 0x000000, dim = 0xBBBBBB, accent = 0x00FFFF, ok = 0x00FF00, warn = 0xFFFF00,
          err = 0xFF0000, selfg = 0xFFFFFF, selbg = 0x0000FF, barbg = 0x333333, tabsel = 0x0000FF,
          editbg = 0xFF00FF, bannerfg = 0xFFFF00, bannerbg = 0xFF0000, gutter = 0xBBBBBB },
  [1] = { fg = 0xFFFFFF, bg = 0x000000, dim = 0xFFFFFF, accent = 0xFFFFFF, ok = 0xFFFFFF, warn = 0xFFFFFF,
          err = 0xFFFFFF, selfg = 0x000000, selbg = 0xFFFFFF, barbg = 0x000000, tabsel = 0xFFFFFF,
          editbg = 0xFFFFFF, bannerfg = 0x000000, bannerbg = 0xFFFFFF, gutter = 0xFFFFFF },
}
screen.c = SETS[1]

function screen.len(s) return ulen(s) end
function screen.sub(s, i, j) return usub(s, i, j) end

local function colors(fg, bg)
  if fg and fg ~= curFg then gpu.setForeground(fg); curFg = fg end
  if bg and bg ~= curBg then gpu.setBackground(bg); curBg = bg end
end

-- Bind the GPU to the screen and take the largest resolution both support.
function screen.init(gpuAddr, screenAddr)
  if not gpuAddr then return nil, "no gpu" end
  gpu = component.proxy(gpuAddr)
  if not gpu then return nil, "gpu not found" end
  if screenAddr then gpu.bind(screenAddr, true) end
  return screen.refresh()
end

-- Re-read the size and colour depth (also after a screen_resized signal).
function screen.refresh()
  if not gpu then return nil, "no gpu" end
  local mw, mh = gpu.maxResolution()
  local ok = pcall(gpu.setResolution, mw, mh)
  if ok then W, H = mw, mh else W, H = gpu.getResolution() end
  local d = gpu.maxDepth()
  depth = (d >= 8 and 8) or (d >= 4 and 4) or 1
  screen.c = SETS[depth]
  curFg, curBg = nil, nil
  -- a frame page the size of the screen (a new one after a resize)
  if vbuf then pcall(gpu.setActiveBuffer, 0) pcall(gpu.freeBuffer, vbuf) vbuf = nil end
  if gpu.allocateBuffer then
    local ok, b = pcall(gpu.allocateBuffer, W, H)
    if ok and type(b) == "number" and b > 0 then vbuf = b end
  end
  return true
end

-- Draw the next frame off-screen (no-op without video memory).
function screen.beginFrame()
  if vbuf and pcall(gpu.setActiveBuffer, vbuf) then curFg, curBg = nil, nil end
end

-- Show the frame: copy it to the screen in one go.
function screen.endFrame()
  if not vbuf then return end
  pcall(gpu.setActiveBuffer, 0)
  curFg, curBg = nil, nil
  local ok = pcall(gpu.bitblt, 0, 1, 1, W, H, vbuf, 1, 1)
  if not ok then pcall(gpu.freeBuffer, vbuf) vbuf = nil end     -- broken page: draw directly from now on
end

function screen.buffered() return vbuf ~= nil end

function screen.size() return W, H end
function screen.depth() return depth end

-- Foreground/background to use for a highlighted row.
function screen.sel() return screen.c.selfg, screen.c.selbg end

function screen.fill(x, y, w, h, ch, fg, bg)
  if not gpu then return end
  if x < 1 then w = w + x - 1; x = 1 end
  if y < 1 then h = h + y - 1; y = 1 end
  if x + w - 1 > W then w = W - x + 1 end
  if y + h - 1 > H then h = H - y + 1 end
  if w <= 0 or h <= 0 then return end
  colors(fg or screen.c.fg, bg or screen.c.bg)
  gpu.fill(x, y, w, h, ch or " ")
end

function screen.clear(bg)
  screen.fill(1, 1, W, H, " ", screen.c.fg, bg or screen.c.bg)
end

-- Text at x,y clipped to the screen. Control characters become spaces.
function screen.text(x, y, str, fg, bg)
  if not gpu then return end
  str = tostring(str):gsub("[%c]", " ")
  if y < 1 or y > H or x > W then return end
  if x < 1 then str = usub(str, 2 - x); x = 1 end
  local n = ulen(str)
  if n <= 0 then return end
  if x + n - 1 > W then str = usub(str, 1, W - x + 1) end
  colors(fg or screen.c.fg, bg or screen.c.bg)
  gpu.set(x, y, str)
end

function screen.hline(x, y, w, ch, fg, bg)
  screen.fill(x, y, w, 1, ch or "-", fg or screen.c.dim, bg)
end

-- ASCII frame with an optional title.
function screen.box(x, y, w, h, title, fg, bg)
  if w < 2 or h < 2 then return end
  fg = fg or screen.c.dim
  screen.text(x, y, "+" .. string.rep("-", w - 2) .. "+", fg, bg)
  screen.text(x, y + h - 1, "+" .. string.rep("-", w - 2) .. "+", fg, bg)
  for i = 1, h - 2 do
    screen.text(x, y + i, "|", fg, bg)
    screen.text(x + w - 1, y + i, "|", fg, bg)
  end
  if title and title ~= "" then screen.text(x + 2, y, " " .. title .. " ", screen.c.accent, bg) end
end

-- Cut or pad a string to exactly w columns. align: "l" (default), "r", "c". Long text ends in "..".
function screen.pad(s, w, align)
  s = tostring(s):gsub("[%c]", " ")
  local n = ulen(s)
  if w <= 0 then return "" end
  if n > w then
    if w >= 4 then return usub(s, 1, w - 2) .. ".." end
    return usub(s, 1, w)
  end
  local gap = w - n
  if align == "r" then return string.rep(" ", gap) .. s end
  if align == "c" then
    local l = gap // 2
    return string.rep(" ", l) .. s .. string.rep(" ", gap - l)
  end
  return s .. string.rep(" ", gap)
end

-- Word wrap to lines of at most width columns; "\n" starts a new paragraph.
function screen.wrap(str, width)
  local out = {}
  width = math.max(1, width)
  for para in (tostring(str) .. "\n"):gmatch("(.-)\n") do
    local line = ""
    for word in para:gmatch("%S+") do
      while ulen(word) > width do
        if line ~= "" then out[#out + 1] = line; line = "" end
        out[#out + 1] = usub(word, 1, width)
        word = usub(word, width + 1)
      end
      if line == "" then line = word
      elseif ulen(line) + 1 + ulen(word) <= width then line = line .. " " .. word
      else out[#out + 1] = line; line = word end
    end
    out[#out + 1] = line
  end
  return out
end

-- Table helper. cols = { {title=, w=fixed width | flex=share, align="l"|"r"|"c"}, ... }. rows = list of lists of
-- cells; a cell is a string or { text, fg } ; a row may carry .fg. opts: x, width, header (default true), offset,
-- maxRows, sel (row index, highlighted), selCol (cell highlighted in the selected row), edit = { text } replacing
-- that cell, selStyle. Returns { xs, ws, y0 (screen row of the first data row), shown }.
function screen.table(x, y, cols, rows, opts)
  opts = opts or {}
  local c = screen.c
  local total = opts.width or (W - x + 1)
  local fixed, flex = 0, 0
  for _, col in ipairs(cols) do
    if col.w then fixed = fixed + col.w else flex = flex + (col.flex or 1) end
  end
  local free = total - fixed - (#cols - 1)
  local ws, xs, cx = {}, {}, x
  for i, col in ipairs(cols) do
    ws[i] = col.w or math.max(3, flex > 0 and math.floor(free * (col.flex or 1) / flex) or 0)
    xs[i] = cx
    cx = cx + ws[i] + 1
  end
  local sy = y
  if opts.header ~= false then
    screen.fill(x, sy, total, 1, " ", c.accent, c.bg)
    for i, col in ipairs(cols) do
      screen.text(xs[i], sy, screen.pad(col.title or "", ws[i], col.align), c.accent, c.bg)
    end
    sy = sy + 1
  end
  local off = opts.offset or 0
  local maxRows = opts.maxRows or (H - sy)
  local shown = 0
  for r = 1, maxRows do
    local row = rows[off + r]
    if not row then break end
    local yy = sy + r - 1
    local selected = (opts.sel == off + r)
    local rowbg = selected and c.selbg or c.bg
    if selected then screen.fill(x, yy, total, 1, " ", c.selfg, rowbg) end
    for i, col in ipairs(cols) do
      local cell = row[i]
      local text, fg = cell, nil
      if type(cell) == "table" then text, fg = cell[1], cell[2] end
      fg = selected and c.selfg or fg or row.fg or c.fg
      local bg = rowbg
      if selected and opts.selCol == i then
        bg = c.tabsel
        if opts.edit then text = opts.edit.text; bg = c.editbg; fg = c.selfg end
      end
      screen.text(xs[i], yy, screen.pad(text == nil and "" or text, ws[i], col.align), fg, bg)
    end
    shown = r
  end
  return { xs = xs, ws = ws, y0 = sy, shown = shown }
end

-- Tab bar on row y. labels = list of names; active = index. Returns hit list { {x1, x2, i}, ... }.
function screen.tabBar(y, labels, active)
  local c = screen.c
  screen.fill(1, y, W, 1, " ", c.fg, c.barbg)
  local total = 0
  for i, l in ipairs(labels) do total = total + #l + 5 end
  local hits, x = {}, 1
  for i, l in ipairs(labels) do
    local name = l
    if total > W then name = (depth == 1 or W < 60) and "" or l:sub(1, 3) end
    local label = " " .. i .. (name ~= "" and (":" .. name) or "") .. " "
    local sel = (i == active)
    screen.text(x, y, label, sel and c.selfg or c.fg, sel and c.tabsel or c.barbg)
    hits[#hits + 1] = { x, x + #label - 1, i }
    x = x + #label + 1
  end
  return hits
end

return screen
