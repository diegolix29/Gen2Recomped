-- Rom: random-access reader for a DECRYPTED 3DS game dump.  The ORAS port's
-- equivalent of src/import/NdsRom.lua: everything the port imports comes
-- through here, and nothing ever asks for the whole ~1.9 GB image.
--
-- Layout walked (3dbrew's names):
--
--   NCSD     cartridge image (.3ds / .cci): partition table at 0x120,
--            partition 0 is the game's NCCH.  A bare NCCH (.cxi) works too.
--   NCCH     magic at 0x100, program id 0x118, product code 0x150,
--            exheader size 0x180, flags 0x188 (flags[7] bit 2 = NoCrypto),
--            ExeFS offset/size 0x1A0, RomFS offset/size 0x1B0 (0x200 units).
--   ExHeader right after the NCCH header: SCI (title, code-compressed flag,
--            text/ro/data segment addresses and sizes).
--   ExeFS    up to 10 named files (".code", "icon", "banner", ...); .code is
--            the game's ARM11 program, BLZ-compressed when the SCI says so.
--   RomFS    an IVFC hash tree; only level 3 (the file system) is read.
--
-- ENCRYPTED DUMPS ARE REFUSED with a reason that says what to do: decrypting
-- needs console keys, which this project does not and will not carry.
--
-- A `source` is { read = function(offset, length) -> bytes, size = n }.
-- Rom.fileSource(path) builds one over io.open; the launcher import path
-- (mod.imports / love.filesystem) can supply its own.

local B = require("oras.ctr.Bytes")

local R = {}

local MEDIA = 0x200
local NONE = 0xFFFFFFFF

-- Known titles.  ORAS is one region-free cartridge per version.
R.TITLES = {
  ["000400000011C400"] = { id = "omegaruby", name = "Pokemon Omega Ruby" },
  ["000400000011C500"] = { id = "alphasapphire", name = "Pokemon Alpha Sapphire" },
}

function R.fileSource(path)
  local fh, err = io.open(path, "rb")
  if not fh then return nil, err end
  local size = fh:seek("end")
  local src = { size = size, path = path }
  function src.read(offset, length)
    assert(offset >= 0 and length >= 0 and offset + length <= size,
           "read past the end of the dump")
    if length == 0 then return "" end
    fh:seek("set", offset)
    local bytes = fh:read(length)
    assert(bytes and #bytes == length, "short read from the dump")
    return bytes
  end
  function src.close() fh:close() end
  return src
end

local function findNcch(src)
  local head = src.read(0, 0x200)
  if head:sub(0x101, 0x104) == "NCCH" then return 0 end
  if head:sub(0x101, 0x104) ~= "NCSD" then
    return nil, "not a 3DS cartridge image (.3ds/.cci) or NCCH (.cxi)"
  end
  local off = B.u32(head, 0x121) * MEDIA
  if off == 0 then return nil, "the cartridge image has no game partition" end
  return off
end

-- BLZ ("bottom LZ"): the backwards LZ77 the 3DS uses for .code.  The last 8
-- bytes are a footer: u32 (header length << 24 | compressed span) and u32
-- extra size; decoding runs from the end of the buffer towards the start.
-- Port of the decoder in ctrtool / 3dstool.
function R.blzDecompress(data)
  local n = #data
  if n < 8 then return nil, "BLZ stream too short" end
  local bounds = B.u32(data, n - 7)
  local extra = B.u32(data, n - 3)
  if extra == 0 then return data end
  local headLen = math.floor(bounds / 16777216) % 256
  local span = bounds % 16777216
  local outSize = n + extra
  -- 0-based byte arrays, as in the C original
  local inp, out = {}, {}
  for i = 1, n do
    local b = data:byte(i)
    inp[i - 1] = b
    out[i - 1] = b
  end
  local index = n - headLen
  local stop = n - span
  local outIndex = outSize
  while index > stop do
    index = index - 1
    local control = inp[index]
    for _ = 1, 8 do
      if index <= stop or index <= 0 or outIndex <= 0 then break end
      if control >= 0x80 then
        if index < 2 then return nil, "BLZ: truncated reference" end
        index = index - 2
        local seg = inp[index] + inp[index + 1] * 256
        local segSize = math.floor(seg / 4096) % 16 + 3
        local segOff = seg % 4096 + 2
        if outIndex < segSize then return nil, "BLZ: reference past the start" end
        for _ = 1, segSize do
          if outIndex + segOff >= outSize then return nil, "BLZ: reference past the end" end
          local v = out[outIndex + segOff]
          outIndex = outIndex - 1
          out[outIndex] = v
        end
      else
        if outIndex < 1 then return nil, "BLZ: literal past the start" end
        outIndex = outIndex - 1
        index = index - 1
        out[outIndex] = inp[index]
      end
      control = (control * 2) % 256
    end
  end
  return B.join(out, 0, outSize - 1)
end

function R.open(src)
  local ncchOff, why = findNcch(src)
  if not ncchOff then return nil, why end
  local ncch = src.read(ncchOff, 0x200)
  if ncch:sub(0x101, 0x104) ~= "NCCH" then return nil, "game partition is not an NCCH" end

  local flags7 = ncch:byte(0x18F + 1)
  if math.floor(flags7 / 4) % 2 == 0 then
    return nil, "this dump is ENCRYPTED; decrypt it with GodMode9 or dump it decrypted from Azahar"
  end

  local self = {
    src = src,
    ncchOffset = ncchOff,
    productCode = (ncch:sub(0x151, 0x160):gsub("%z.*$", "")),
    programId = string.format("%08X%08X", B.u32(ncch, 0x11D), B.u32(ncch, 0x119)),
    files = {}, byPath = {}, exefs = {},
  }
  self.title = R.TITLES[self.programId]

  -- ExHeader SCI: what the loader maps where (needed once .code is read)
  if B.u32(ncch, 0x181) > 0 then
    local ex = src.read(ncchOff + 0x200, 0x40)
    self.sci = {
      appTitle = (ex:sub(1, 8):gsub("%z.*$", "")),
      codeCompressed = ex:byte(0x0E) % 2 == 1,
      text = { addr = B.u32(ex, 0x11), size = B.u32(ex, 0x19) },
      ro   = { addr = B.u32(ex, 0x21), size = B.u32(ex, 0x29) },
      data = { addr = B.u32(ex, 0x31), size = B.u32(ex, 0x39) },
      bss  = B.u32(ex, 0x3D),
    }
  end

  -- ExeFS
  local exefsOff = B.u32(ncch, 0x1A1) * MEDIA
  if exefsOff > 0 then
    local base = ncchOff + exefsOff
    local h = src.read(base, 0xA0)
    for i = 0, 9 do
      local p = i * 16 + 1
      local name = h:sub(p, p + 7):gsub("%z.*$", "")
      if name ~= "" then
        self.exefs[name] = { name = name, offset = base + 0x200 + B.u32(h, p + 8),
                             size = B.u32(h, p + 12) }
      end
    end
  end

  -- RomFS level 3
  local romfsOff = ncchOff + B.u32(ncch, 0x1B1) * MEDIA
  local romfsSize = B.u32(ncch, 0x1B5) * MEDIA
  if romfsSize == 0 then return nil, "the game partition has no RomFS" end
  local ivfc = src.read(romfsOff, 0x60)
  if ivfc:sub(1, 4) ~= "IVFC" then return nil, "RomFS has no IVFC header (still encrypted?)" end
  local masterHash = B.u32(ivfc, 0x09)
  local l3Block = 2 ^ B.u32(ivfc, 0x4D)
  local l3 = romfsOff + B.alignUp(0x60 + masterHash, l3Block)

  local h = src.read(l3, 0x28)
  local dirMetaOff, dirMetaLen = B.u32(h, 0x0D), B.u32(h, 0x11)
  local fileMetaOff, fileMetaLen = B.u32(h, 0x1D), B.u32(h, 0x21)
  local dataOff = l3 + B.u32(h, 0x25)
  local dirs = src.read(l3 + dirMetaOff, dirMetaLen)
  local fileMeta = src.read(l3 + fileMetaOff, fileMetaLen)

  local function walkFiles(first, prefix)
    local at = first
    while at ~= NONE do
      local p = at + 1
      local nameLen = B.u32(fileMeta, p + 0x1C)
      local name = B.utf16(fileMeta, p + 0x20, nameLen)
      local path = prefix == "" and name or (prefix .. "/" .. name)
      local f = { path = path, offset = dataOff + B.u64(fileMeta, p + 0x08),
                  size = B.u64(fileMeta, p + 0x10) }
      self.files[#self.files + 1] = f
      self.byPath[path:lower()] = f
      at = B.u32(fileMeta, p + 0x04)
    end
  end

  local function walkDir(at, prefix)
    local p = at + 1
    local nameLen = B.u32(dirs, p + 0x14)
    local name = nameLen > 0 and B.utf16(dirs, p + 0x18, nameLen) or ""
    local path = (prefix == "" and name) or (prefix .. "/" .. name)
    if at == 0 then path = "" end
    walkFiles(B.u32(dirs, p + 0x0C), path)
    local child = B.u32(dirs, p + 0x08)
    while child ~= NONE do
      walkDir(child, path)
      child = B.u32(dirs, child + 1 + 0x04)
    end
  end
  walkDir(0, "")
  table.sort(self.files, function(a, b) return a.path < b.path end)

  function self:file(path)
    return self.byPath[tostring(path):lower()]
  end

  function self:readFile(file, off, len)
    if type(file) == "string" then file = assert(self:file(file), "no RomFS file " .. file) end
    off = off or 0
    len = len or (file.size - off)
    assert(off >= 0 and len >= 0 and off + len <= file.size, "read past the end of " .. file.path)
    return self.src.read(file.offset + off, len)
  end

  -- The ARM11 program, decompressed: text, then ro, then data, back to back
  -- (each segment page-aligned), loaded at self.sci.text.addr.
  function self:code()
    local e = self.exefs[".code"]
    if not e then return nil, "the ExeFS has no .code" end
    local raw = self.src.read(e.offset, e.size)
    if self.sci and self.sci.codeCompressed then return R.blzDecompress(raw) end
    return raw
  end

  return self
end

return R
