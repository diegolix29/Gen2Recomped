-- ORAS TEXT AND WINDOWS: everything the port's UI writes, in the game's own
-- font (oras/text/Cfnt.lua, a/1/6/7) and laid out on the 3DS's own screens --
-- the top screen is 400 x 240, the bottom 320 x 240 -- scaled to the window.
--
-- Windows are drawn the way ORAS draws its message window and menus: a white
-- panel with rounded corners, a soft grey rim and dark grey text (the top
-- screen's talk window), and dark blue-grey list panels with a highlighted
-- row for menus. The layout archives' own art is not located yet (the dump
-- has no darc / CLIM / CLYT files; the UI is packed another way), so the
-- panels are drawn to match.
--
--   Text.setFont(font)                 -- Cfnt.load result (nil = LOVE font)
--   Text.print(s, x, y, size, colour, wrapWidth, align)
--   Text.width(s, size) ; Text.wrap(s, size, width) -> lines
--   Text.window(x, y, w, h) ; Text.panel(x, y, w, h) ; Text.row(...)
--   Text.top(w, h) -> ox, oy, scale    -- the 400 x 240 top screen in the window

local Cfnt = require("oras.text.Cfnt")

local T = {}
T.TOP_W, T.TOP_H = 400, 240
T.BOTTOM_W, T.BOTTOM_H = 320, 240

T.INK = { 0.28, 0.28, 0.30, 1 }          -- talk window text
T.INK_SHADOW = { 0.78, 0.78, 0.80, 1 }
T.WHITE = { 1, 1, 1, 1 }
T.PAPER = { 0.98, 0.98, 0.98, 0.97 }
T.RIM = { 0.70, 0.72, 0.76, 1 }
T.MENU = { 0.16, 0.21, 0.30, 0.94 }
T.MENU_RIM = { 0.46, 0.60, 0.80, 1 }
T.PICK = { 0.95, 0.55, 0.18, 1 }          -- the highlighted row

local font

function T.setFont(f) font = f end
function T.font() return font end

-- utf8 code points of s
local function codes(s)
  local out, i, n = {}, 1, #s
  while i <= n do
    local c = s:byte(i)
    local cp, len
    if c < 0x80 then cp, len = c, 1
    elseif c >= 0xF0 then cp, len = (c % 8) * 262144 + (s:byte(i + 1) % 64) * 4096 + (s:byte(i + 2) % 64) * 64 + (s:byte(i + 3) % 64), 4
    elseif c >= 0xE0 then cp, len = (c % 16) * 4096 + (s:byte(i + 1) % 64) * 64 + (s:byte(i + 2) % 64), 3
    elseif c >= 0xC0 then cp, len = (c % 32) * 64 + (s:byte(i + 1) % 64), 2
    else cp, len = c, 1 end
    out[#out + 1] = cp
    i = i + len
  end
  return out
end

-- the fallback when the game font is not loaded
local fallback = {}
local function loveFont(size)
  local k = math.max(6, math.floor(size + 0.5))
  if not fallback[k] then fallback[k] = love.graphics.newFont(k) end
  return fallback[k]
end

function T.width(s, size)
  s = tostring(s or "")
  if not font then return loveFont(size):getWidth(s) end
  local k = size / font.lineFeed
  local w, best = 0, 0
  for _, c in ipairs(codes(s)) do
    if c == 10 then best = math.max(best, w); w = 0
    else w = w + Cfnt.advance(font, c) * k end
  end
  return math.max(best, w)
end

function T.lineHeight(size) return size end

-- word-wrapped lines (explicit newlines kept)
function T.wrap(s, size, width)
  local lines = {}
  for para in (tostring(s or "") .. "\n"):gmatch("(.-)\n") do
    if not width or T.width(para, size) <= width then lines[#lines + 1] = para
    else
      local line = ""
      for word in para:gmatch("%S+") do
        local try = line == "" and word or (line .. " " .. word)
        if T.width(try, size) > width and line ~= "" then
          lines[#lines + 1] = line
          line = word
        else line = try end
      end
      lines[#lines + 1] = line
    end
  end
  return lines
end

local function drawLine(s, x, y, size, colour)
  local g = love.graphics
  if not font then
    g.setFont(loveFont(size * 0.85))
    g.setColor(colour)
    g.print(s, x, y)
    return
  end
  local k = size / font.lineFeed
  g.setColor(colour)
  local cx = x
  for _, c in ipairs(codes(s)) do
    local gi = Cfnt.index(font, c)
    local wd = font.widths[gi]
    local q, img = Cfnt.quad(font, gi)
    if q and img then g.draw(img, q, cx + (wd and wd[1] or 0) * k, y, 0, k, k) end
    cx = cx + (wd and wd[3] or font.defAdvance) * k
  end
end

-- print s at x, y (top-left) at `size` pixels a line; wrapped to wrapWidth
-- with align "left" / "center" / "right"; a soft shadow under talk text
function T.print(s, x, y, size, colour, wrapWidth, align, shadow)
  colour = colour or T.INK
  local lines = wrapWidth and T.wrap(s, size, wrapWidth) or { tostring(s or "") }
  for i, line in ipairs(lines) do
    local lx = x
    if wrapWidth and align == "center" then lx = x + (wrapWidth - T.width(line, size)) / 2
    elseif wrapWidth and align == "right" then lx = x + wrapWidth - T.width(line, size) end
    local ly = y + (i - 1) * size * 1.15
    if shadow then drawLine(line, lx + size * 0.06, ly + size * 0.06, size, shadow) end
    drawLine(line, lx, ly, size, colour)
  end
  love.graphics.setColor(1, 1, 1, 1)
  return #lines
end

-- ------------------------------------------------------------ windows

-- the talk window: white, rounded, grey rim
function T.window(x, y, w, h, s)
  local g = love.graphics
  s = s or 1
  g.setColor(0, 0, 0, 0.18)
  g.rectangle("fill", x + 2 * s, y + 3 * s, w, h, 9 * s, 9 * s)
  g.setColor(T.RIM)
  g.rectangle("fill", x, y, w, h, 9 * s, 9 * s)
  g.setColor(T.PAPER)
  g.rectangle("fill", x + 3 * s, y + 3 * s, w - 6 * s, h - 6 * s, 7 * s, 7 * s)
  g.setColor(1, 1, 1, 1)
end

-- a menu panel: dark blue-grey, light rim
function T.panel(x, y, w, h, s)
  local g = love.graphics
  s = s or 1
  g.setColor(0, 0, 0, 0.25)
  g.rectangle("fill", x + 2 * s, y + 3 * s, w, h, 8 * s, 8 * s)
  g.setColor(T.MENU)
  g.rectangle("fill", x, y, w, h, 8 * s, 8 * s)
  g.setColor(T.MENU_RIM)
  g.setLineWidth(math.max(1, 1.5 * s))
  g.rectangle("line", x, y, w, h, 8 * s, 8 * s)
  g.setColor(1, 1, 1, 1)
end

-- a list row, highlighted when picked
function T.row(x, y, w, h, picked, s)
  local g = love.graphics
  s = s or 1
  if picked then
    g.setColor(T.PICK)
    g.rectangle("fill", x, y, w, h, 6 * s, 6 * s)
    g.setColor(1, 1, 1, 0.35)
    g.rectangle("fill", x + 2 * s, y + 2 * s, w - 4 * s, h * 0.45, 5 * s, 5 * s)
  else
    g.setColor(1, 1, 1, 0.07)
    g.rectangle("fill", x, y, w, h, 6 * s, 6 * s)
  end
  g.setColor(1, 1, 1, 1)
end

-- an HP bar (green / yellow / red as the game's)
function T.hp(x, y, w, h, frac)
  local g = love.graphics
  frac = math.max(0, math.min(1, frac or 0))
  g.setColor(0.2, 0.2, 0.22, 1)
  g.rectangle("fill", x, y, w, h, h / 2, h / 2)
  if frac > 0.5 then g.setColor(0.25, 0.85, 0.35, 1)
  elseif frac > 0.2 then g.setColor(0.98, 0.78, 0.15, 1)
  else g.setColor(0.95, 0.25, 0.2, 1) end
  if frac > 0 then g.rectangle("fill", x + 1, y + 1, (w - 2) * frac, h - 2, (h - 2) / 2, (h - 2) / 2) end
  g.setColor(1, 1, 1, 1)
end

-- the top screen's 400 x 240 in the window: origin and scale (height-fit,
-- centred across)
function T.top(w, h)
  local s = math.min(w / T.TOP_W, h / T.TOP_H)
  return (w - T.TOP_W * s) / 2, (h - T.TOP_H * s) / 2, s
end

-- the talk window at the bottom of the top screen with `text` in it;
-- box = { x, y, w, h } in top-screen units (default: the field's, full width)
T.MESSAGE_BOX = { 8, 182, 384, 52 }
function T.message(text, w, h, box)
  -- the field's talk window: the game's own layout when it is loaded
  if not box then
    local okU, Ui = pcall(require, "oras.ui.Ui")
    if okU and Ui.message(text, w, h) then return end
  end
  local ox, oy, s = T.top(w, h)
  box = box or T.MESSAGE_BOX
  local bx, by, bw, bh = ox + box[1] * s, oy + box[2] * s, box[3] * s, box[4] * s
  T.window(bx, by, bw, bh, s)
  T.print(text or "", bx + 12 * s, by + 8 * s, 15 * s, T.INK, bw - 24 * s, "left", T.INK_SHADOW)
end

return T
