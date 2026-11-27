-- ORAS PORT: CTR sound streams (CSTM, RomFS sound/<label>.dspadpcm.bcstm)
-- -- the game's music and jingles. Port code; no mod / engine audio used.
--
--   header   "CSTM", BOM FFFE, header size, version, file size, block count,
--            then (type u16, pad, offset u32, size u32) per block:
--            0x4000 INFO, 0x4001 SEEK, 0x4002 DATA
--   INFO     refs (type u16, pad, offset u32 from INFO + 8): stream info,
--            track info, channel info table
--   stream   codec u8 (2 = DSP ADPCM), loop u8, channels u8, region u8,
--            rate u32, loop start u32, sample count (= loop end) u32,
--            block count, block size, block samples, last block size,
--            last block samples, last block padded size, seek size, seek
--            interval, data ref
--   channel  table: count u32, refs (offset from the table); each channel
--            info is a ref (offset from itself) to its DSP ADPCM info:
--            16 coefficients s16, pred/scale u16, yn1, yn2, then the loop's
--   DATA     samples at DATA + 0x20, interleaved by block: block b holds
--            channel 0's bytes, then channel 1's ... (block size each, the
--            last block its padded size)
--   SEEK     per block, per channel: yn1, yn2 (s16) -- the history to start
--            decoding any block
--
-- DSP ADPCM: 8-byte frames of 14 samples; header byte = predictor << 4 |
-- scale shift; sample = (nibble << shift << 11 + 1024 + c1 * h1 + c2 * h2)
-- >> 11, clamped to s16.
--
--   local s = Bcstm.open(rom, "sound/bgm_sg_title_01.dspadpcm.bcstm")
--   local pcm = Bcstm.block(s, b)   -- { [ch] = { s16 ... } }, samples

local B = {}

local function u8(s, p) return s:byte(p + 1) end
local function u16(s, p) local a, b = s:byte(p + 1, p + 2); return a + b * 256 end
local function s16(s, p) local v = u16(s, p); return v >= 32768 and v - 65536 or v end
local function u32(s, p) local a, b, c, d = s:byte(p + 1, p + 4); return a + b * 256 + c * 65536 + d * 16777216 end

B.DIR = "sound/"
B.EXT = ".dspadpcm.bcstm"

function B.path(label) return B.DIR .. label .. B.EXT end

-- open a stream: reads INFO and SEEK, leaves the samples in the ROM
function B.open(rom, path)
  local file = rom:file(path)
  if not file then return nil, "no stream " .. tostring(path) end
  local head = rom:readFile(file, 0, math.min(file.size, 0x40))
  if head:sub(1, 4) ~= "CSTM" then return nil, "not CSTM" end
  local blocks = {}
  for i = 0, u16(head, 0x10) - 1 do
    local at = 0x14 + i * 12
    blocks[u16(head, at)] = { offset = u32(head, at + 4), size = u32(head, at + 8) }
  end
  local ib, sb, db = blocks[0x4000], blocks[0x4001], blocks[0x4002]
  if not (ib and db) then return nil, "no INFO / DATA" end
  local info = rom:readFile(file, ib.offset, ib.size)
  local base = 8
  local streamAt = base + u32(info, base + 4)
  local chanAt = u16(info, base + 16) ~= 0 and base + u32(info, base + 20) or nil
  local p = streamAt
  local st = {
    rom = rom, file = file, path = path,
    codec = u8(info, p), loop = u8(info, p + 1) ~= 0, channels = u8(info, p + 2),
    rate = u32(info, p + 4), loopStart = u32(info, p + 8), samples = u32(info, p + 12),
    blockCount = u32(info, p + 16), blockSize = u32(info, p + 20), blockSamples = u32(info, p + 24),
    lastSize = u32(info, p + 28), lastSamples = u32(info, p + 32), lastPadded = u32(info, p + 36),
    dataAt = db.offset + 0x20,
  }
  if st.codec ~= 2 then return nil, "codec " .. st.codec .. " (only DSP ADPCM)" end
  st.coefs = {}
  if chanAt then
    local n = u32(info, chanAt)
    for c = 0, n - 1 do
      local ci = chanAt + u32(info, chanAt + 4 + c * 8 + 4)
      local adp = ci + u32(info, ci + 4)
      local co = {}
      for k = 0, 15 do co[k] = s16(info, adp + k * 2) end
      st.coefs[c] = co
    end
  end
  -- seek: yn1 / yn2 per block per channel
  st.seek = {}
  if sb then
    -- the body follows "SEEK" + size; block 0's entries are all zero
    local sk = rom:readFile(file, sb.offset + 8, sb.size - 8)
    for b = 0, st.blockCount - 1 do
      local row = {}
      for c = 0, st.channels - 1 do
        local at = (b * st.channels + c) * 4
        if at + 4 <= #sk then row[c] = { s16(sk, at), s16(sk, at + 2) } end
      end
      st.seek[b] = row
    end
  end
  return st
end

local floor = math.floor

-- decode `count` samples of one channel's block bytes from history h1, h2
local function decode(bytes, coefs, h1, h2, count, out)
  local n, p = 0, 0
  local len = #bytes
  while n < count and p < len do
    local ps = bytes:byte(p + 1)
    local pred = floor(ps / 16) % 8
    local scale = 2 ^ (ps % 16)
    local c1, c2 = coefs[pred * 2] or 0, coefs[pred * 2 + 1] or 0
    for i = 0, 13 do
      if n >= count then break end
      local byte = bytes:byte(p + 2 + floor(i / 2)) or 0
      local nib = (i % 2 == 0) and floor(byte / 16) or byte % 16
      if nib >= 8 then nib = nib - 16 end
      local v = floor((nib * scale * 2048 + 1024 + c1 * h1 + c2 * h2) / 2048)
      if v > 32767 then v = 32767 elseif v < -32768 then v = -32768 end
      n = n + 1
      out[n] = v
      h2, h1 = h1, v
    end
    p = p + 8
  end
  return n, h1, h2
end

B.decode = decode   -- (bytes, coefs[0..15], h1, h2, count, out) -> n, h1, h2 (oras/audio/Wave.lua)

-- block b -> { [channel] = samples (1-based s16 list) }, sample count
-- (history from SEEK, else from the previous call: st.hist)
function B.block(st, b)
  if b < 0 or b >= st.blockCount then return nil, 0 end
  local last = b == st.blockCount - 1
  local size = last and st.lastPadded or st.blockSize
  local count = last and st.lastSamples or st.blockSamples
  local at = st.dataAt + b * st.blockSize * st.channels
  local raw = st.rom:readFile(st.file, at, size * st.channels)
  local out = {}
  st.hist = st.hist or {}
  for c = 0, st.channels - 1 do
    local h = (st.seek[b] and st.seek[b][c]) or (st.hist[c]) or { 0, 0 }
    local pcm = {}
    local _, h1, h2 = decode(raw:sub(c * size + 1, c * size + size), st.coefs[c] or {}, h[1], h[2], count, pcm)
    st.hist[c] = { h1, h2 }
    out[c] = pcm
  end
  return out, count
end

return B
