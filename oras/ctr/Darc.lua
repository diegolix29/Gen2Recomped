-- ORAS PORT: the UI layout packs (step 8).
--
-- Every screen of ORAS's 2D UI -- message window, yes / no, X menu, party,
-- bag, box, shop, options, trainer card, name input, title, PokeNav Plus,
-- the battle windows -- lives in a single-member GARC (or a few members)
-- whose member, once LZ11-inflated, is a Game Freak name list followed by a
-- Nintendo "darc" archive:
--
--   u32 count, then count slots of 0x40 bytes: the file names (ASCII, NUL
--   padded) in the order the darc stores them; then, aligned, the darc.
--
-- darc (public NintendoWare archive, the 3DS sibling of SARC / U8):
--   "darc", u16 BOM 0xFEFF, u16 header size 0x1C, u32 version 0x01000000,
--   u32 file size, u32 table offset, u32 table length, u32 data offset;
--   table = entries of 12 bytes { u32 name offset (bit 24 = directory),
--   u32 data offset (absolute in the darc) / parent, u32 size / next },
--   entry 0 the root whose size is the entry count; names UTF-16LE after the
--   entries.  Folders: anim/ (.bclan), blyt/ (.bclyt), timg/ (.bclim).
--
-- Some members hold several darcs one after another (a/2/1/2: 7); all of
-- them are read and their files merged by name.  Earlier censuses looked
-- for "darc" / "CLIM" at the start of members only and so missed all of it
-- (the CLIM magic is a FOOTER).
--
--   local pack = Darc.load(rom, "a/0/9/4", 0)   -- GARC path, member (0-based)
--   pack.files["message_win.bclyt"] -> bytes ; pack.names -> sorted list

local B = require("oras.ctr.Bytes")
local GARC = require("oras.ctr.GARC")

local D = {}

-- one darc at 1-based position `at` of `d`; adds its files to `files`
local function readDarc(d, at, files, order)
  if d:sub(at, at + 3) ~= "darc" or B.u16(d, at + 4) ~= 0xFEFF then return false end
  local tableOff = B.u32(d, at + 0x10)
  local base = at + tableOff
  local count = B.u32(d, base + 8)
  if not count or count == 0 or count > 100000 then return false end
  local names = base + count * 12
  for i = 0, count - 1 do
    local e = base + i * 12
    local word = B.u32(d, e)
    local isDir = word >= 0x1000000
    if not isDir then
      local q, name = names + word % 0x1000000, {}
      while q + 1 <= #d do
        local c = B.u16(d, q)
        if c == 0 then break end
        name[#name + 1] = string.char(c < 128 and c or 63)
        q = q + 2
      end
      local nm = table.concat(name)
      local off, size = B.u32(d, e + 4), B.u32(d, e + 8)
      if not files[nm] then order[#order + 1] = nm end
      files[nm] = d:sub(at + off, at + off + size - 1)
    end
  end
  return true
end

-- every darc inside inflated member bytes `d`
function D.parse(d)
  local files, order = {}, {}
  local p, n = 1, 0
  while true do
    local at = d:find("darc", p, true)
    if not at then break end
    if readDarc(d, at, files, order) then
      n = n + 1
      p = at + math.max(4, B.u32(d, at + 0x0C) or 4)   -- skip the whole archive
    else
      p = at + 4
    end
  end
  if n == 0 then return nil, "no darc" end
  table.sort(order)
  return { files = files, names = order, darcs = n }
end

local cache = setmetatable({}, { __mode = "k" })

function D.load(rom, path, member)
  cache[rom] = cache[rom] or {}
  local key = path .. ":" .. (member or 0)
  local hit = cache[rom][key]
  if hit then return hit end
  local g, err = GARC.open(rom, path)
  if not g then return nil, err end
  local d, err2 = g:member(member or 0, 1)
  if not d then return nil, err2 end
  local pack, err3 = D.parse(d)
  if not pack then return nil, err3 end
  pack.path, pack.member = path, member or 0
  cache[rom][key] = pack
  return pack
end

return D
