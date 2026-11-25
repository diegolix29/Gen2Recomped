-- ORAS FONT: the game's own text font, a 3DS CFNT (BCFNT) in GARC a/1/6/7.
--
-- The NintendoWare font layout (public; the 3DS cousin of the Nitro NFTR
-- src/import/Gen5Font.lua reads for Black / White):
--   header  "CFNT", u16 BOM, u16 header size, u32 version, u32 file size,
--           u32 blocks
--   FINF    "FINF", u32 size, u8 type, u8 line feed, u16 alternate glyph,
--           s8 left / u8 glyph width / u8 advance (defaults), u8 encoding,
--           u32 TGLP, u32 CWDH, u32 CMAP at +0x10 / +0x14 / +0x18 (each 8
--           bytes into its block), u8 height / width / ascent at +0x1C
--   TGLP    "TGLP", u32 size, u8 cell width, u8 cell height, u8 baseline,
--           u8 max width, u32 sheet size, u16 sheets, u16 format (PICA),
--           u16 columns, u16 rows, u16 sheet width, u16 sheet height,
--           u32 sheet data; a cell sits at (col * (cw + 1) + 1,
--           row * (ch + 1) + 1) of its sheet
--   CWDH    "CWDH", u32 size, u16 first, u16 last, u32 next, then
--           { s8 left, u8 glyph width, u8 advance } per glyph
--   CMAP    "CMAP", u32 size, u16 first code, u16 last code, u16 method,
--           u16 pad, u32 next; method 0 direct (u16 first glyph), 1 table
--           (u16 per code, 0xFFFF none), 2 scan (u16 count, {u16 code, u16
--           glyph} pairs)
--
--   local font = Cfnt.load(rom)     -- { sheets = {Image}, glyph(code) ... }

local GARC = require("oras.ctr.GARC")
local Pica = require("oras.ctr.Pica")

local F = {}
F.PATH = "a/1/6/7"

local function u8(s, o) return s:byte(o + 1) or 0 end
local function u16(s, o) return u8(s, o) + u8(s, o + 1) * 256 end
local function u32(s, o) return u16(s, o) + u16(s, o + 2) * 65536 end
local function s8(s, o) local v = u8(s, o); return v >= 128 and v - 256 or v end

function F.parse(d)
  if type(d) ~= "string" or d:sub(1, 4) ~= "CFNT" then return nil, "not a CFNT font" end
  local finf = u16(d, 6)
  if d:sub(finf + 1, finf + 4) ~= "FINF" then return nil, "no FINF" end
  local f = {
    lineFeed = u8(d, finf + 9), alt = u16(d, finf + 10),
    defLeft = s8(d, finf + 12), defWidth = u8(d, finf + 13), defAdvance = u8(d, finf + 14),
    height = u8(d, finf + 0x1C), width = u8(d, finf + 0x1D), ascent = u8(d, finf + 0x1E),
    widths = {}, map = {},
  }
  local tglp, cwdh, cmap = u32(d, finf + 0x10), u32(d, finf + 0x14), u32(d, finf + 0x18)
  -- glyph sheets
  local t = tglp
  f.cellW, f.cellH, f.baseline = u8(d, t), u8(d, t + 1), u8(d, t + 2)
  f.sheetSize, f.sheetCount, f.format = u32(d, t + 4), u16(d, t + 8), u16(d, t + 10) % 0x8000
  f.cols, f.rows = u16(d, t + 12), u16(d, t + 14)
  f.sheetW, f.sheetH = u16(d, t + 16), u16(d, t + 18)
  f.sheetData = u32(d, t + 20)
  f.data = d
  if (f.lineFeed or 0) <= 0 then f.lineFeed = f.cellH end
  -- widths (chained blocks)
  local w = cwdh
  local guard = 0
  while w and w > 0 and w < #d and guard < 64 do
    guard = guard + 1
    local first, last, nextAt = u16(d, w), u16(d, w + 2), u32(d, w + 4)
    for i = first, last do
      local o = w + 8 + (i - first) * 3
      f.widths[i] = { s8(d, o), u8(d, o + 1), u8(d, o + 2) }
    end
    w = nextAt
  end
  -- code -> glyph (chained blocks)
  local m = cmap
  guard = 0
  while m and m > 0 and m < #d and guard < 512 do
    guard = guard + 1
    local first, last, method, nextAt = u16(d, m), u16(d, m + 2), u16(d, m + 4), u32(d, m + 8)
    if method == 0 then
      local base = u16(d, m + 12)
      for c = first, last do f.map[c] = base + (c - first) end
    elseif method == 1 then
      for c = first, last do
        local g = u16(d, m + 12 + (c - first) * 2)
        if g ~= 0xFFFF then f.map[c] = g end
      end
    elseif method == 2 then
      local n = u16(d, m + 12)
      for k = 0, n - 1 do f.map[u16(d, m + 14 + k * 4)] = u16(d, m + 16 + k * 4) end
    end
    m = nextAt
  end
  return f
end

-- the font with its sheets as LOVE images (white glyphs, alpha = coverage)
function F.load(rom)
  local g = GARC.open(rom, F.PATH)
  if not g then return nil, "no " .. F.PATH end
  local d = g:member(0)
  local f, why = F.parse(d)
  if not f then return nil, why end
  f.sheets = {}
  for i = 0, f.sheetCount - 1 do
    local ok, img = pcall(Pica.decodeTexture, d, f.sheetData + i * f.sheetSize, f.sheetW, f.sheetH, f.format)
    if ok and img then
      -- intensity-only formats decode as grey: make every glyph white with
      -- its coverage as alpha, so a colour tints it
      if f.format == Pica.FORMAT.A4 or f.format == Pica.FORMAT.A8 then
        img:mapPixel(function(_, _, r, g_, b, a) return 1, 1, 1, a end)
      elseif f.format == Pica.FORMAT.L4 or f.format == Pica.FORMAT.L8 then
        img:mapPixel(function(_, _, r, g_, b, a) return 1, 1, 1, r end)
      end
      local gi = love.graphics.newImage(img)
      gi:setFilter("linear", "linear")
      f.sheets[i] = gi
    end
  end
  f.quads = {}
  f.data = nil
  return f
end

-- glyph index for a code point (the alternate glyph when missing)
function F.index(f, code) return f.map[code] or f.map[f.alt] or f.alt end

function F.advance(f, code)
  local w = f.widths[F.index(f, code)]
  return w and w[3] or f.defAdvance
end

-- the quad and sheet of a glyph
function F.quad(f, gi)
  local q = f.quads[gi]
  if q ~= nil then return q or nil, f.quadSheet[gi] end
  f.quadSheet = f.quadSheet or {}
  local per = f.cols * f.rows
  local sheet = math.floor(gi / per)
  local k = gi % per
  local col, row = k % f.cols, math.floor(k / f.cols)
  local img = f.sheets[sheet]
  if not img then f.quads[gi] = false return nil end
  q = love.graphics.newQuad(col * (f.cellW + 1) + 1, row * (f.cellH + 1) + 1, f.cellW, f.cellH, f.sheetW, f.sheetH)
  f.quads[gi], f.quadSheet[gi] = q, img
  return q, img
end

return F
