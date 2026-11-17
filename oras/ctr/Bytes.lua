-- Little-endian byte helpers shared by the oras/ctr readers.
-- Positions are 1-based Lua string positions; every reader returns nil when
-- the string is too short, so callers can tell "truncated" from "zero".

local B = {}

function B.u8(s, p) return s:byte(p) end

function B.u16(s, p)
  local a, b = s:byte(p, p + 1)
  if not b then return nil end
  return a + b * 256
end

function B.u32(s, p)
  local a, b, c, d = s:byte(p, p + 3)
  if not d then return nil end
  return a + b * 256 + c * 65536 + d * 16777216
end

function B.u64(s, p)
  local lo, hi = B.u32(s, p), B.u32(s, p + 4)
  if not hi then return nil end
  return lo + hi * 4294967296
end

-- UTF-16LE to ASCII; anything outside ASCII becomes "?" (RomFS names and
-- GARC paths are plain ASCII in every 3DS Pokemon title).
function B.utf16(s, p, bytes)
  local out = {}
  for i = p, p + bytes - 2, 2 do
    local c = s:byte(i) + s:byte(i + 1) * 256
    out[#out + 1] = (c < 128) and string.char(c) or "?"
  end
  return table.concat(out)
end

function B.alignUp(n, a) return math.ceil(n / a) * a end

-- string.char takes a bounded argument list; join a byte table in slices.
-- `t` is indexed from `first` to `last` (inclusive).
local unpack = unpack or table.unpack
function B.join(t, first, last)
  local parts = {}
  for i = first, last, 4096 do
    parts[#parts + 1] = string.char(unpack(t, i, math.min(last, i + 4095)))
  end
  return table.concat(parts)
end

return B
