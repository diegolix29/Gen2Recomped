-- ORAS DEMO SEQUENCES: the cutscene scripts (GARC a/1/6/2, 87 SESD files)
-- that the game's sequence player (DllSequence.cro, xy_system::sequence:
-- CreateModel, PlayAnimation, MoveCameraAbs, FadeIn / FadeOut, PlayBGM,
-- PlaySE, PlayVoice, CreateParticle, CreateLayout ...) runs for the title,
-- the opening, the new-game intro, Hall of Fame, trades, evolutions ...
--
-- Same container as the move timelines (oras/ctr/Sesd.lua): "SESD", u32 2,
-- u32 0, u32 frame count; records = u32 start, u32 end, u16 object slot,
-- u16 group, u16 opcode, arguments; end = 0xFF to the end of the file. The
-- demo command table is its own: argument sizes below were solved from all
-- 87 files at once (every file parses end to end; records sorted by start,
-- end >= start, group < 64, no opcode 0). Opcodes with a size missing carry
-- variable data; the parser backtracks over them.
--
-- Demos found (member: what, from the a/1/5/2 resources they load):
--   0 / 1   opening + Game Freak logo (Omega Ruby / Alpha Sapphire)
--   2 / 3   title: the effects, the region's logo layout (OR / AS)
--   85 / 86 title backdrop: Groudon / Kyogre, the battle field
--   4       intro 1: in the moving truck, the PokeNav lights up
--   5       intro 2: the Pokemon world (Azurill, Aron, Lairon, Shroomish,
--           Poochyena, Tropius, Taillow in the meadow)
--   6       intro 3: back in the truck; the doors open
--   7       intro 4: the truck rolls into Littleroot (the player's model)
--   8       the rival's room
--
-- Opcodes read so far (slot = the record's object slot):
--   0x51 camera     [member, 1, loop]  CGFX camera + animation (CgfxCam)
--   0x55 lights     [lights, env, 1]   (not drawn: no lighting yet)
--   0x01 model      [member, 1, ...]   a set model (BCH), alive start..end
--   0x07 / 0x09     [member, ...]      its material animation (scroll)
--   0x08 / 0x06     [member, ...]      skeletal / visibility animation (not
--                                      decoded yet: bind pose)
--   0x0A / 0x0E     [x y z] floats     model position / scale
--   0x02 trainer    [field member, 1, -1, 0, 0] (group 11 / 12 = Brendan /
--                                      May variants) ; 0x0C its animation
--   0x15 / 0x16 / 0x17 Pokemon [species, form, ?, 1, demo motion, -1]
--   0x18 / 0x1B / 0x1C  [x y z] / [0 yaw(deg) 0] / [s s s] Pokemon place
--   0x21 [battle motion slot, loop, ?]   0x22 [0 mat vis mat 0] demo anims
--   0x24 [model slot, "Loc_export", ...]  ride a model's locator
--   0x1D show the Pokemon now ; 0x1E [visible, ?]
--   0x47 particles [CGFX member ...] ; 0x48 / 0x49 place ; 0x4C scale
--   0x59 layout [member, 0, ...] (group = region) ; 0x5F [0, animation]
--   0x65 fade out [?, white] ; 0x66 fade in from black ; 0x67 from white
--   0x75 - 0x78 sound effects ; 0x7B [species, 0] a cry ; 0x87 / 0x88 ?
--
--   local s = Seq.parse(bytes) -> { frames, records = { {start, finish,
--     slot, group, op, args (string)} } } or nil, why
--   Seq.u32(args, i) / Seq.f32(args, i)  -- i = 0-based word

local S = {}
S.PATH = "a/1/6/2"

S.OPLEN = {
  [0x01]=28, [0x04]=16, [0x05]=12, [0x06]=12, [0x07]=12, [0x08]=12, [0x09]=12, [0x0A]=12,
  [0x0D]=12, [0x0E]=12, [0x0F]=4, [0x10]=20, [0x11]=0, [0x14]=20, [0x15]=28, [0x16]=28,
  [0x17]=24, [0x18]=12, [0x1B]=12, [0x1C]=12, [0x1D]=0, [0x20]=32, [0x21]=12, [0x22]=20,
  [0x24]=28, [0x25]=28, [0x29]=20, [0x2B]=0, [0x2C]=0, [0x2D]=16, [0x2E]=12, [0x30]=24,
  [0x32]=4, [0x34]=8, [0x3A]=24, [0x3D]=4, [0x3F]=12, [0x43]=4, [0x46]=16, [0x47]=20,
  [0x48]=12, [0x49]=12, [0x4B]=28, [0x4C]=12, [0x4D]=4, [0x4E]=24, [0x4F]=4, [0x51]=12,
  [0x55]=12, [0x56]=60, [0x57]=80, [0x59]=20, [0x5E]=12, [0x5F]=8, [0x62]=12, [0x63]=12,
  [0x65]=8, [0x66]=4, [0x67]=8, [0x68]=4, [0x6D]=16, [0x72]=8, [0x73]=8,
  [0x75]=24, [0x76]=8, [0x77]=8, [0x7B]=8, [0x7D]=24, [0x7E]=4, [0x7F]=12, [0x83]=16,
  [0x87]=8, [0x88]=16, [0x8E]=16, [0x8F]=8, [0x90]=6, [0x94]=8, [0x95]=0, [0x96]=0,
  [0x98]=0, [0x9F]=20, [0xA0]=16, [0xB5]=12, [0xBD]=32, [0xBE]=32, [0xC8]=20, [0xCA]=12,
}
S.MAXLEN = 320
-- variable-sized opcodes: sizes tried first (0x02 field character = 24 --
-- member, 1, -1, 0, 0, 0 -- or 20)
-- 0x70 (sound) = 4 or 12: intro demo 7 has [00010099, 0, 0x0A]; with 0x70
-- fixed at 4 the parse backtracked and lost Brendan's anim / place and the
-- slot 20 / 21 models (231, 1019 at y 370) -- 2026-11-27
S.PREFER = { [0x02] = { 24, 20 }, [0x70] = { 4, 12 } }

local function u16(s, p) local a, b = s:byte(p, p + 1); return (a or 0) + (b or 0) * 256 end
local function u32(s, p) return u16(s, p) + u16(s, p + 2) * 65536 end
local function f32bits(v)
  local sign = v >= 0x80000000 and -1 or 1
  local e = math.floor(v / 0x800000) % 256
  local m = v % 0x800000
  if e == 0 then return m == 0 and 0 or sign * m * 2 ^ -149 end
  if e == 255 then return 0 end
  return sign * (1 + m / 0x800000) * 2 ^ (e - 127)
end

-- word i (0-based) of an argument string
function S.u32(a, i) return u32(a, i * 4 + 1) end
function S.s32(a, i) local v = u32(a, i * 4 + 1); return v >= 0x80000000 and v - 0x100000000 or v end
function S.f32(a, i) return f32bits(u32(a, i * 4 + 1)) end

local function isEnd(s, p)
  if p + 3 > #s then return false end
  for i = p, #s do if s:byte(i) ~= 0xFF then return false end end
  return true
end

local function header(s, p, frames, prev)
  if p + 13 > #s then return nil end
  local st, en = u32(s, p), u32(s, p + 4)
  local slot, group, op = u16(s, p + 8), u16(s, p + 10), u16(s, p + 12)
  if st < prev or en < st or en > frames + 2 then return nil end
  if slot > 0x200 or group >= 0x40 or op == 0 or op > 0xE0 then return nil end
  return st, en, slot, group, op
end

function S.parse(bytes)
  if type(bytes) ~= "string" or bytes:sub(1, 4) ~= "SESD" then return nil, "not an SESD file" end
  local frames = u32(bytes, 13)
  local memo = {}
  local function go(p, prev)
    local key = p * 65536 + prev
    local m = memo[key]
    if m ~= nil then return m or nil end
    if isEnd(bytes, p) then memo[key] = {}; return memo[key] end
    local st, en, slot, group, op = header(bytes, p, frames, prev)
    local res = false
    if st then
      local q = p + 14
      local fixed = S.OPLEN[op]
      local cands = {}
      if fixed then cands[1] = fixed
      else
        for _, l in ipairs(S.PREFER[op] or {}) do cands[#cands + 1] = l end
        for l = 0, S.MAXLEN, 2 do cands[#cands + 1] = l end
      end
      for _, len in ipairs(cands) do
        if q + len > #bytes + 1 then break end
        local rest = go(q + len, st)
        if rest then
          local list = { { start = st, finish = en, slot = slot, group = group, op = op,
                           args = bytes:sub(q, q + len - 1) } }
          for _, r in ipairs(rest) do list[#list + 1] = r end
          res = list
          break
        end
      end
    end
    memo[key] = res
    return res or nil
  end
  local recs = go(17, 0)
  if not recs then return nil, "the demo did not parse" end
  return { frames = frames, records = recs }
end

return S
