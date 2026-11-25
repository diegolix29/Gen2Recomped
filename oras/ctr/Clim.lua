-- ORAS PORT: BCLIM, the layout images of the UI packs (oras/ctr/Darc.lua).
--
-- NintendoWare CTR layout image (public format):  the pixel data comes
-- FIRST, then a 0x28-byte footer at the end of the file:
--   "CLIM", u16 BOM, u16 header size 0x14, u32 version, u32 file size,
--   u32 block count; "imag", u32 block size 0x10, u16 width, u16 height,
--   u32 format; u32 data length.
-- Formats (CLIM numbering, not PICA's): 0 L8, 1 A8, 2 LA4, 3 LA8, 4 HiLo8,
-- 5 RGB565, 6 RGB8, 7 RGBA5551, 8 RGBA4, 9 RGBA8, 10 ETC1, 11 ETC1A4,
-- 12 L4, 13 A4.  The data is PICA tiled (oras/ctr/Pica.lua) at the size
-- rounded up to powers of two (at least 8); width / height are the image's
-- own size, the rest is padding the layout's UVs never reach past.
-- decodeData crops to the image's own size (top-left of the storage).
--
--   local img = Clim.decode(bytes) -> { image = Image, w, h, pw, ph, format }

local B = require("oras.ctr.Bytes")
local Pica = require("oras.ctr.Pica")

local C = {}

local P = Pica.FORMAT
C.TO_PICA = { [0] = P.L8, P.A8, P.LA4, P.LA8, P.HiLo8, P.RGB565, P.RGB8, P.RGBA5551,
  P.RGBA4, P.RGBA8, P.ETC1, P.ETC1A4, P.L4, P.A4 }

local function pow2(n)
  local p = 8
  while p < n do p = p * 2 end
  return p
end

-- header fields only (no decode)
function C.info(d)
  if type(d) ~= "string" or #d < 0x28 then return nil, "too short" end
  local f = #d - 0x28 + 1
  if d:sub(f, f + 3) ~= "CLIM" then return nil, "not a BCLIM" end
  local im = f + 0x14
  if d:sub(im, im + 3) ~= "imag" then return nil, "no imag block" end
  local w, h, fmt = B.u16(d, im + 8), B.u16(d, im + 10), B.u32(d, im + 12)
  local len = B.u32(d, im + 16) or (#d - 0x28)
  return { w = w, h = h, format = fmt, pica = C.TO_PICA[fmt], length = len }
end

-- the padded storage size whose byte count matches the data
local function storage(info, dataLen)
  local cands = {
    { pow2(info.w), pow2(info.h) },
    { math.ceil(info.w / 8) * 8, math.ceil(info.h / 8) * 8 },
    { pow2(info.h), pow2(info.w) },
  }
  for _, c in ipairs(cands) do
    if Pica.textureLength(c[1], c[2], info.pica) == dataLen then return c[1], c[2] end
  end
  return cands[1][1], cands[1][2]
end

function C.decodeData(d)
  local info, err = C.info(d)
  if not info then return nil, err end
  if not info.pica then return nil, "unknown CLIM format " .. tostring(info.format) end
  local dataLen = #d - 0x28
  local pw, ph = storage(info, dataLen)
  info.pw, info.ph = pw, ph
  info.data = Pica.decodeTexture(d, 0, pw, ph, info.pica)
  -- Rows decode top-first and the image sits at the top-left of its padded
  -- storage; the padding repeats the edge pixels (so an alpha bounding box
  -- says nothing: a/0/9/4 talkwin_lt, 20 x 20 in 32 x 32, is transparent
  -- only in its rounded corner, x 0-8 / y 0-2).  Crop to w x h: window
  -- frames stretch the edge texel by clamping, and layout UVs run 0..1 over
  -- the image's own size.
  local w, h = math.max(1, info.w), math.max(1, info.h)
  local out = love.image.newImageData(w, h)
  out:paste(info.data, 0, 0, 0, 0, w, h)
  info.data = out
  return info
end

function C.decode(d)
  local info, err = C.decodeData(d)
  if not info then return nil, err end
  info.image = love.graphics.newImage(info.data)
  info.image:setFilter("linear", "linear")
  return info
end

return C
