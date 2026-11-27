-- ORAS PORT: the music player -- streams a CSTM (oras/audio/Bcstm.lua)
-- block by block into a LOVE QueueableSource and loops it the way the
-- stream says (loop flag, loop start .. sample count).
--
--   Music.play(rom, "bgm_sg_title_01")   -- by label; same label = no restart
--   Music.stop(fadeSeconds)
--   Music.update(dt)                      -- every frame (Runtime Host:update)
--   Music.setLevel(0..7)                  -- the engine's MUSIC VOL option
--
-- One stream at a time (the field / battle / jingle switch is the caller's).
-- A jingle (me_*) does not loop; Music.play(rom, label, { after = label })
-- goes back to `after` once it ends.

local Bcstm = require("oras.audio.Bcstm")

local M = {}
M.BUFFERS = 4                -- QueueableSource buffers (a block each, ~0.44 s)

local cur                    -- { st, label, src, next, fade, gain, after, rom }
local level = 1              -- MUSIC VOL / 7

local function apply()
  if cur and cur.src then cur.src:setVolume(level * (cur.gain or 1)) end
end

function M.setLevel(v)
  level = math.max(0, math.min(7, tonumber(v) or 7)) / 7
  apply()
end

function M.current() return cur and cur.label or nil end
function M.level() return level end

local function release(c)
  if c and c.src then pcall(c.src.stop, c.src) end
end

function M.stop(fade)
  if not cur then return end
  if fade and fade > 0 then
    cur.fade = -1 / fade
  else
    release(cur)
    cur = nil
  end
end

function M.play(rom, label, opts)
  opts = opts or {}
  if not (rom and label) then return false end
  if cur and cur.label == label and not cur.fade then return true end
  local st, why = Bcstm.open(rom, Bcstm.path(label))
  if not st then M.lastError = why; return false end
  release(cur)
  local ok, src = pcall(love.audio.newQueueableSource, st.rate, 16, st.channels, M.BUFFERS)
  if not ok then M.lastError = tostring(src); cur = nil; return false end
  cur = { st = st, label = label, src = src, block = 0, skip = 0, gain = 1, rom = rom,
          after = opts.after, loop = opts.loop == true or (opts.loop ~= false and st.loop) }
  M.lastError = nil
  apply()
  M.update(0)
  return true
end

-- the next block as SoundData, or nil at the end (loops when it should)
local function nextBlock(c)
  local st = c.st
  if c.block >= st.blockCount then
    if not c.loop then return nil end
    c.block = math.floor(st.loopStart / st.blockSamples)
    c.skip = st.loopStart - c.block * st.blockSamples
    st.hist = nil
  end
  local pcm, n = Bcstm.block(st, c.block)
  c.block = c.block + 1
  if not pcm or n <= 0 then return nil end
  local from = c.skip
  c.skip = 0
  local count = n - from
  if count <= 0 then return nextBlock(c) end
  local sd = love.sound.newSoundData(count, st.rate, 16, st.channels)
  for ch = 0, st.channels - 1 do
    local list = pcm[ch]
    for i = 1, count do sd:setSample(i - 1, ch + 1, list[from + i] / 32768) end
  end
  return sd
end

function M.update(dt)
  local c = cur
  if not c then return end
  if c.fade then
    c.gain = math.max(0, math.min(1, c.gain + c.fade * (dt or 0)))
    apply()
    if c.gain <= 0 then release(c); cur = nil; return end
  end
  local src = c.src
  while src:getFreeBufferCount() > 0 and not c.ended do
    local ok, sd = pcall(nextBlock, c)
    if not ok then M.lastError = tostring(sd); c.ended = true; break end
    if not sd then c.ended = true; break end
    src:queue(sd)
  end
  if not src:isPlaying() then
    if c.ended and src:getFreeBufferCount() >= M.BUFFERS then
      -- a jingle ran out: back to the music it interrupted
      release(c)
      cur = nil
      if c.after then M.play(c.rom, c.after) end
      return
    end
    src:play()
  end
end

return M
