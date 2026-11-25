-- ORAS PORT: BCLYT, the NintendoWare CTR layouts of the UI packs
-- (oras/ctr/Darc.lua).  Field offsets below were checked on ORAS's own
-- message_win.bclyt (a/0/9/4) -- section sizes, material sizes from the mat1
-- offset table, wnd1 content / frame tables, txt1 text offset all line up.
--
-- File: "CLYT", u16 BOM, u16 header size 0x14, u32 version (0x02020000),
-- u32 file size, u32 section count; sections { magic, u32 size, body }.
--
--   lyt1  u8 drawFromCenter, pad 3, f32 width, f32 height (400 x 240 top,
--         320 x 240 bottom)
--   txl1 / fnl1  u32 count, u32 offsets (from the table start) to names
--   mat1  u32 count, u32 offsets (from the section start); a material is
--         name[0x14], buffer colour RGBA8, 6 constant colours, u32 flags
--         (bits 0-1 texture maps, 2-3 texture matrices, 4-5 coord gens, 6-8
--         TEV stages, 9 alpha compare, 10 blend mode, 11 texture only, 12
--         separate blend, 14 indirect, 15-16 projection gens, 17 font
--         shadow), then texture maps (u16 texture, u8 wrap S | filter, u8
--         wrap T | filter), matrices (f32 tx, ty, rotate, sx, sy), coord
--         gens (4 bytes), TEV stages (12 bytes each), alpha compare (u32
--         func, f32 ref), blend mode (4 x u8)
--   pan1  u8 flags (1 visible, 2 influenced alpha, 4 location adjust),
--         u8 origin (x = origin % 3: left / center / right, y = origin / 3:
--         top / center / bottom), u8 alpha, u8 scale flags, name[0x10],
--         user data[8], f32 translate x y z, rotate x y z, scale x y,
--         width, height                                       (0x4C bytes)
--   pic1  pane + 4 vertex colours (TL TR BL BR), u16 material, u16 UV
--         sets, 4 x vec2 per set (TL TR BL BR)
--   txt1  pane + u16 buffer bytes, u16 string bytes, u16 material, u16
--         font, u8 text position (origin code), u8 line align (0 none 1
--         left 2 center 3 right), u16 pad, u32 text offset, top colour,
--         bottom colour, f32 size x, y, char space, line space; UTF-16 text
--   wnd1  pane + f32 stretch left / right / top / bottom, u8 frame count,
--         u8 flags, u16 pad, u32 content offset, u32 frame table offset;
--         content = 4 vertex colours, u16 material, u8 UV sets, pad, UVs;
--         frame = u16 material, u8 flip (0 none 1 H 2 V 3 R90 4 R180 5 R270)
--   bnd1  pane only (a hit box)
--   prt1  parts (another layout dropped in) -- kept as a plain pane
--   pas1 / pae1  children start / end; grp1 / grs1 / gre1 groups; usd1
--         user data
--
--   local lyt = Clyt.parse(bytes) -> { width, height, textures = {names},
--     fonts, materials, root = pane, panes = {name -> pane}, groups }

local B = require("oras.ctr.Bytes")

local L = {}

local function f32(d, p)
  local bits = B.u32(d, p)
  if not bits or bits == 0 or bits == 0x80000000 then return 0 end
  local sign = bits >= 0x80000000 and -1 or 1
  local exp = math.floor(bits / 0x800000) % 256
  local man = bits % 0x800000
  if exp == 0 then return sign * man * 2 ^ -149 end
  if exp == 255 then return 0 end
  return sign * (1 + man / 0x800000) * 2 ^ (exp - 127)
end
L.f32 = f32

local function cstr(d, p, max)
  local s = d:sub(p, p + (max or 64) - 1)
  return (s:gsub("%z.*$", ""))
end

local function colour(d, p)
  return { d:byte(p) / 255, d:byte(p + 1) / 255, d:byte(p + 2) / 255, d:byte(p + 3) / 255 }
end

local function utf16(d, p, bytes)
  local out = {}
  local q, stop = p, p + bytes - 1
  while q + 1 <= stop do
    local c = B.u16(d, q)
    if c == 0 then break end
    q = q + 2
    if c >= 0xD800 and c < 0xDC00 and q + 1 <= stop then
      local lo = B.u16(d, q); q = q + 2
      c = 0x10000 + (c - 0xD800) * 0x400 + (lo - 0xDC00)
    end
    if c < 0x80 then out[#out + 1] = string.char(c)
    elseif c < 0x800 then out[#out + 1] = string.char(0xC0 + math.floor(c / 64), 0x80 + c % 64)
    elseif c < 0x10000 then
      out[#out + 1] = string.char(0xE0 + math.floor(c / 4096), 0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
    else
      out[#out + 1] = string.char(0xF0 + math.floor(c / 262144), 0x80 + math.floor(c / 4096) % 64,
        0x80 + math.floor(c / 64) % 64, 0x80 + c % 64)
    end
  end
  return table.concat(out)
end

local function nameList(d, s)
  local n = B.u32(d, s + 8)
  local out = {}
  for i = 0, n - 1 do
    local o = s + 12 + B.u32(d, s + 12 + i * 4)
    out[i] = cstr(d, o, 128)
  end
  return out, n
end

local function bit(v, b) return math.floor(v / 2 ^ b) % 2 == 1 end
local function bits(v, b, n) return math.floor(v / 2 ^ b) % (2 ^ n) end

local function material(d, m, size)
  local mt = { name = cstr(d, m, 0x14), buffer = colour(d, m + 0x14), const = {} }
  for i = 0, 5 do mt.const[i] = colour(d, m + 0x18 + i * 4) end
  local flags = B.u32(d, m + 0x30)
  mt.flags = flags
  local nTex, nMtx, nGen, nTev = bits(flags, 0, 2), bits(flags, 2, 2), bits(flags, 4, 2), bits(flags, 6, 3)
  mt.textureOnly = bit(flags, 11)
  local p = m + 0x34
  mt.maps = {}
  for i = 1, nTex do
    local a, b = d:byte(p + 2), d:byte(p + 3)
    mt.maps[i] = { texture = B.u16(d, p), wrapS = a % 4, wrapT = b % 4, filter = math.floor(a / 4) % 4 }
    p = p + 4
  end
  mt.matrices = {}
  for i = 1, nMtx do
    mt.matrices[i] = { tx = f32(d, p), ty = f32(d, p + 4), rotate = f32(d, p + 8), sx = f32(d, p + 12), sy = f32(d, p + 16) }
    p = p + 20
  end
  mt.gens = {}
  for i = 1, nGen do mt.gens[i] = { d:byte(p, p + 3) }; p = p + 4 end
  mt.tev = {}
  for i = 1, nTev do mt.tev[i] = d:sub(p, p + 11); p = p + 12 end
  if bit(flags, 9) then mt.alphaCompare = { func = B.u32(d, p), ref = f32(d, p + 4) }; p = p + 8 end
  if bit(flags, 10) then mt.blend = { d:byte(p, p + 3) }; p = p + 4 end
  mt.parsedBytes = p - m
  mt.size = size
  return mt
end

local function uvSets(d, p, n)
  local sets = {}
  for k = 1, n do
    local q = p + (k - 1) * 32
    sets[k] = {
      { f32(d, q), f32(d, q + 4) }, { f32(d, q + 8), f32(d, q + 12) },
      { f32(d, q + 16), f32(d, q + 20) }, { f32(d, q + 24), f32(d, q + 28) },
    }
  end
  return sets
end

local function pane(d, s, kind)
  local origin = d:byte(s + 9)
  local flags = d:byte(s + 8)
  local p = {
    kind = kind, flags = flags,
    visible = flags % 2 == 1, influenced = bit(flags, 1),
    originX = origin % 3, originY = math.floor(origin / 3) % 3,
    alpha = d:byte(s + 10) / 255,
    name = cstr(d, s + 12, 16), user = cstr(d, s + 28, 8),
    tx = f32(d, s + 36), ty = f32(d, s + 40), tz = f32(d, s + 44),
    rx = f32(d, s + 48), ry = f32(d, s + 52), rz = f32(d, s + 56),
    sx = f32(d, s + 60), sy = f32(d, s + 64),
    w = f32(d, s + 68), h = f32(d, s + 72),
    children = {},
  }
  local b = s + 0x4C
  if kind == "pic1" then
    p.colours = { colour(d, b), colour(d, b + 4), colour(d, b + 8), colour(d, b + 12) }
    p.material = B.u16(d, b + 16)
    p.uvs = uvSets(d, b + 20, B.u16(d, b + 18))
  elseif kind == "txt1" then
    p.material = B.u16(d, b + 4)
    p.font = B.u16(d, b + 6)
    local pos = d:byte(b + 8)
    p.textX, p.textY = pos % 3, math.floor(pos / 3) % 3
    p.lineAlign = d:byte(b + 9)
    local textOff = B.u32(d, b + 12)
    p.top, p.bottom = colour(d, b + 16), colour(d, b + 20)
    p.sizeX, p.sizeY = f32(d, b + 24), f32(d, b + 28)
    p.charSpace, p.lineSpace = f32(d, b + 32), f32(d, b + 36)
    p.text = utf16(d, s + textOff, B.u16(d, b + 2))
  elseif kind == "wnd1" then
    p.stretch = { f32(d, b), f32(d, b + 4), f32(d, b + 8), f32(d, b + 12) }
    local nFrames = d:byte(b + 16)
    local cOff, fOff = B.u32(d, b + 20), B.u32(d, b + 24)
    local c = s + cOff
    p.content = {
      colours = { colour(d, c), colour(d, c + 4), colour(d, c + 8), colour(d, c + 12) },
      material = B.u16(d, c + 16),
      uvs = uvSets(d, c + 20, d:byte(c + 18)),
    }
    p.frames = {}
    for i = 0, nFrames - 1 do
      local f = s + B.u32(d, s + fOff + i * 4)
      p.frames[i + 1] = { material = B.u16(d, f), flip = d:byte(f + 2) }
    end
  end
  return p
end

function L.parse(d)
  if type(d) ~= "string" or d:sub(1, 4) ~= "CLYT" then return nil, "not a BCLYT" end
  local lyt = { textures = {}, fonts = {}, materials = {}, panes = {}, groups = {}, order = {} }
  local p = B.u16(d, 7) + 1
  local parentStack, last = {}, nil
  local root
  while p + 7 <= #d do
    local magic, size = d:sub(p, p + 3), B.u32(d, p + 4)
    if not size or size < 8 then break end
    if magic == "lyt1" then
      lyt.center = d:byte(p + 8) == 1
      lyt.width, lyt.height = f32(d, p + 12), f32(d, p + 16)
    elseif magic == "txl1" then lyt.textures = nameList(d, p)
    elseif magic == "fnl1" then lyt.fonts = nameList(d, p)
    elseif magic == "mat1" then
      local n = B.u32(d, p + 8)
      for i = 0, n - 1 do
        local o = B.u32(d, p + 12 + i * 4)
        local nextO = (i + 1 < n) and B.u32(d, p + 12 + (i + 1) * 4) or size
        lyt.materials[i] = material(d, p + o, nextO - o)
      end
    elseif magic == "pan1" or magic == "pic1" or magic == "txt1" or magic == "wnd1"
        or magic == "bnd1" or magic == "prt1" then
      local pn = pane(d, p, magic)
      local parent = parentStack[#parentStack]
      if parent then pn.parent = parent; parent.children[#parent.children + 1] = pn
      elseif not root then root = pn end
      if pn.name ~= "" and not lyt.panes[pn.name] then lyt.panes[pn.name] = pn end
      lyt.order[#lyt.order + 1] = pn
      last = pn
    elseif magic == "pas1" then
      parentStack[#parentStack + 1] = last
    elseif magic == "pae1" then
      last = table.remove(parentStack)
    elseif magic == "grp1" then
      local g = { name = cstr(d, p + 8, 16), panes = {} }
      local n = B.u32(d, p + 24)
      for i = 0, n - 1 do g.panes[#g.panes + 1] = cstr(d, p + 28 + i * 16, 16) end
      lyt.groups[g.name] = g
    end
    p = p + size
  end
  lyt.root = root
  return lyt
end

return L
