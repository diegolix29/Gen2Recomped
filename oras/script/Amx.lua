-- ORAS FIELD SCRIPTS: Pawn AMX files (step 6, oras/README.md).
--
-- Every zone pack's part 2 (and a/0/0/7, a/0/2/9) is a standard AMX 3.x
-- file: u32 size, u16 magic 0xF1E0, u8 file version (10), u8 AMX version
-- (10), u16 flags, u16 defsize (8), then the cod / dat / hea / stp / cip
-- offsets and the publics, natives, libraries, pubvars, tags and nametable
-- tables (defsize-byte records: u32 address, u32 name). Littleroot (zone 6):
-- 6,440 bytes, flags 0x1C, 58 natives.
--
-- NAMES ARE HASHES: a public's or native's second word is a 32-bit hash of
-- its name, not a nametable offset, so natives are known by number until
-- each is matched to what the field needs (the VM step).
--
-- CODE IS COMPACT-ENCODED (flag 0x04, Pawn's own "compact" format): every
-- cell of code + data (cod .. hea in memory) is a big-endian run of 7-bit
-- groups, bit 7 set on every byte but the last, bit 6 of the first byte the
-- sign. Expanded here to signed 32-bit cells (pk3DS QuickDecompress / amx.c
-- expand()).

local A = {}

A.MAGIC = 0xF1E0
A.FLAG_COMPACT = 0x04

local function u16(s, p) return (s:byte(p + 1) or 0) + (s:byte(p + 2) or 0) * 256 end
local function u32(s, p) return u16(s, p) + u16(s, p + 2) * 65536 end

function A.is(s)
  return type(s) == "string" and #s >= 56 and u16(s, 4) == A.MAGIC
end

-- the compact cells from byte offset `at` (0-based), `count` of them
function A.expand(s, at, count)
  local cells, n = {}, 0
  local p, len = at + 1, #s
  while n < count and p <= len do
    local b = s:byte(p); p = p + 1
    local v = b % 128
    local x = (v >= 64) and (v - 128) or v       -- first group carries the sign
    while b >= 128 and p <= len do
      b = s:byte(p); p = p + 1
      x = x * 128 + (b % 128)
    end
    -- wrap to signed 32-bit
    x = x % 4294967296
    if x >= 2147483648 then x = x - 4294967296 end
    n = n + 1
    cells[n] = x
  end
  return cells, n
end

local function table_(s, from, to, size)
  local out = {}
  for at = from, to - size, size do
    out[#out + 1] = { address = u32(s, at), hash = u32(s, at + 4) }
  end
  return out
end

-- parse(bytes) -> {
--   size, flags, cod, dat, hea, stp, cip,
--   publics = { {address, hash} }, natives = { {address, hash} },
--   cells = { [1..] = signed cell } (code then data, from cod),
--   codeCells, dataCells }
function A.parse(s)
  if not A.is(s) then return nil, "not an AMX file" end
  local h = {
    size = u32(s, 0), fileVersion = s:byte(7), amxVersion = s:byte(8),
    flags = u16(s, 8), defsize = u16(s, 10),
    cod = u32(s, 12), dat = u32(s, 16), hea = u32(s, 20), stp = u32(s, 24), cip = u32(s, 28),
  }
  local pub, nat, lib, pv, tags, nt = u32(s, 32), u32(s, 36), u32(s, 40), u32(s, 44), u32(s, 48), u32(s, 52)
  local d = h.defsize > 0 and h.defsize or 8
  h.publics = table_(s, pub, nat, d)
  h.natives = table_(s, nat, lib, d)
  h.pubvars = table_(s, pv, tags, d)
  h.codeCells = math.floor((h.dat - h.cod) / 4)
  h.dataCells = math.floor((h.hea - h.dat) / 4)
  if math.floor(h.flags / A.FLAG_COMPACT) % 2 == 1 then
    h.cells = A.expand(s, h.cod, h.codeCells + h.dataCells)
  else
    h.cells = {}
    for i = 0, h.codeCells + h.dataCells - 1 do
      local v = u32(s, h.cod + i * 4)
      h.cells[i + 1] = v >= 2147483648 and v - 4294967296 or v
    end
  end
  h.expanded = #h.cells
  return h
end

return A
