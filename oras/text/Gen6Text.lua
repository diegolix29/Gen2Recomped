-- GEN 6 TEXT (Omega Ruby / Alpha Sapphire): one bank per GARC member of the
-- game-text archives (a/0/7/1..8: names, menus, descriptions) and the
-- story-text archives (a/0/7/9..a/0/8/6: what people say), one archive per
-- language (oras/docs/romfs-census.md; the language order is in ORDER below).
--
-- A bank is the Gen 5 layout (src/import/Gen5Text.lua):
--   u16 sections (1), u16 lines, u32 total size, u32 initial key (0),
--   u32 sectionOffset (0x10)
-- and the section
--   u32 size, then per line { u32 offset (from the section), u16 chars,
--   u16 (unused) }, characters after the table.
--
-- THE KEY IS WHAT CHANGED. Gen 5 recovers each line's key from its last
-- character and walks backwards. Gen 6 starts every line from a key derived
-- from its INDEX -- 0x7C89 + 0x2983 * line -- and walks FORWARDS, rotating
-- the key left by three after each character (pk3DS's TextFile, which the
-- census-era check against this dump agrees with).
--
-- Control characters:
--   0x0000  ends the line
--   0x000A  a line break (a literal "\n", unlike Gen 5's 0xFFFE)
--   0x0010  opens a variable: next u16 = count, then the variable code and
--           count - 1 arguments
--   0xE07F..0xE08F  private-use glyphs (narrow space, ellipsis, gender signs)
--
-- Rendering keeps the engine's text conventions: a text-box page break is a
-- blank line, a name is {VARn} (n = the argument's buffer slot, 1-based), a
-- number {CMD 02xx slot} (both the Gen 5 spelling), gender / plural endings
-- {GENDER ...} / {PLURAL ...} (see below), and anything else is kept as
-- {CMD xxxx args} so no information is thrown away.

local okBit, bit = pcall(require, "bit")
if not okBit then bit = nil end

local T = {}

-- Archive -> language. pk3DS's order for every Gen 6 / 7 title; step 2
-- checks it against the dump (tools/text_probe.lua).
T.ORDER = { "ja-kana", "ja-kanji", "en", "fr", "it", "de", "es", "ko" }
T.GAME = { "a/0/7/1", "a/0/7/2", "a/0/7/3", "a/0/7/4",
           "a/0/7/5", "a/0/7/6", "a/0/7/7", "a/0/7/8" }
T.STORY = { "a/0/7/9", "a/0/8/0", "a/0/8/1", "a/0/8/2",
            "a/0/8/3", "a/0/8/4", "a/0/8/5", "a/0/8/6" }

function T.archives(lang)
  for i, l in ipairs(T.ORDER) do
    if l == lang then return T.GAME[i], T.STORY[i] end
  end
  return nil
end

T.KEY_BASE, T.KEY_STEP = 0x7C89, 0x2983

local band, bor, bxor, rshift, lshift
if bit then
  band, bor, bxor, rshift, lshift = bit.band, bit.bor, bit.bxor, bit.rshift, bit.lshift
else
  -- plain Lua 5.3+/5.4 (CI's second interpreter)
  band = load("return function(a, b) return a & b end")()
  bor = load("return function(a, b) return a | b end")()
  bxor = load("return function(a, b) return a ~ b end")()
  rshift = load("return function(a, n) return a >> n end")()
  lshift = load("return function(a, n) return a << n end")()
end

local function u16(s, at) local a, b = s:byte(at + 1, at + 2); return (a or 0) + (b or 0) * 256 end
local function u32(s, at) return u16(s, at) + u16(s, at + 2) * 65536 end

-- Is this a Gen 6 text bank?
function T.is(bytes)
  return type(bytes) == "string" and #bytes >= 0x14 and u16(bytes, 0) == 1
     and u32(bytes, 8) == 0 and u32(bytes, 12) == 0x10
end

-- parse(bytes) -> { count, codes = { [0..count-1] = { [0..n-1] = u16 } } }
function T.parse(bytes)
  if not T.is(bytes) then return nil end
  local count = u16(bytes, 2)
  local base = u32(bytes, 12)
  local out = { count = count, codes = {} }
  local key0 = T.KEY_BASE
  for i = 0, count - 1 do
    local rec = base + 4 + i * 8
    local dec = {}
    if rec + 8 <= #bytes then
      local offset, chars = u32(bytes, rec), u16(bytes, rec + 4)
      local at = base + offset
      if chars > 0 and at + chars * 2 <= #bytes then
        local key = key0
        for c = 0, chars - 1 do
          dec[c] = bxor(u16(bytes, at + c * 2), key)
          key = band(bor(lshift(key, 3), rshift(key, 13)), 0xFFFF)
        end
      end
    end
    out.codes[i] = dec
    key0 = band(key0 + T.KEY_STEP, 0xFFFF)
  end
  return out
end

local function utf8(cp)
  if cp < 0x80 then return string.char(cp) end
  if cp < 0x800 then return string.char(0xC0 + rshift(cp, 6), 0x80 + band(cp, 0x3F)) end
  return string.char(0xE0 + rshift(cp, 12), 0x80 + band(rshift(cp, 6), 0x3F), 0x80 + band(cp, 0x3F))
end

-- Private-use glyphs. The engine's fonts know the real characters.
T.GLYPHS = {
  [0xE07F] = " ",              -- narrow space (between a number and its unit)
  [0xE08D] = "\u{2026}",       -- ellipsis
  [0xE08E] = "\u{2642}",       -- male sign
  [0xE08F] = "\u{2640}",       -- female sign
  -- the card-suit / symbol run that follows, in PKHeX's Gen 6 order; E092
  -- and E09A are the two the English text uses (a heart after "no match for
  -- him!", a note after "ride with us another time!")
  [0xE090] = "\u{2660}", [0xE091] = "\u{2663}", [0xE092] = "\u{2665}",
  [0xE093] = "\u{2666}", [0xE094] = "\u{2605}", [0xE095] = "\u{25CE}",
  [0xE096] = "\u{25CB}", [0xE097] = "\u{25A1}", [0xE098] = "\u{25B3}",
  [0xE099] = "\u{25C7}", [0xE09A] = "\u{266A}",
}

-- Variable codes. Text-box control is certain (every story line uses it);
-- the 0x01xx string slots are names / numbers the script fills in, written
-- {VARn} exactly like Gen 5 so the engine's buffer code reads them as-is.
T.SCROLL, T.CLEAR, T.WAIT, T.NULL, T.COLOR = 0xBE00, 0xBE01, 0xBE02, 0xBDFF, 0xFF00
-- Inline branches, confirmed on the English story text: 0x1100 picks by the
-- gender of a slot (0xFF = the player), 0x1101 by a number slot being one or
-- many. Both are new markup -- {GENDER slot a|b}, {PLURAL slot a|b} -- that
-- the ORAS text box resolves; nothing the DS games write uses it.
T.GENDER, T.NUMBER = 0x1100, 0x1101
-- Everything else stays {CMD xxxx args}, which src/script/Commands.lua
-- already reads the Gen 5 way: 0x02xx = a NUMBER from slot args[1], the rest
-- (BE02 / BE05 waits, BD00 / BD01 / FF00 colour, 1000-1900 article and case
-- forms of the next name) dropped until the ORAS text box uses them.

-- render(codes) -> UTF-8 string
function T.render(codes)
  if not codes then return nil end
  local out, i = {}, 0
  local n = 0
  for k in pairs(codes) do if k + 1 > n then n = k + 1 end end
  while i < n do
    local c = codes[i]
    if c == 0x0000 then break
    elseif c == 0x0010 then
      local argc = codes[i + 1] or 0          -- includes the code itself
      local cmd = codes[i + 2] or 0
      local args = {}
      for a = 1, argc - 1 do args[a] = codes[i + 2 + a] or 0 end
      if cmd == T.SCROLL or cmd == T.CLEAR then
        out[#out + 1] = "\n\n"
      elseif cmd == T.NULL then
        -- nothing to show
      elseif cmd >= 0x0100 and cmd <= 0x01FF then
        out[#out + 1] = ("{VAR%d}"):format((args[1] or 0) + 1)
      elseif (cmd == T.GENDER or cmd == T.NUMBER) and args[2] then
        -- both spellings follow inline: low byte = first form's length,
        -- high byte = second form's ("h{GENDER 255 is|er}", "level{PLURAL 1 |s}")
        local la, lb = args[2] % 256, math.floor(args[2] / 256) % 256
        local at = i + 2 + math.max(argc, 1)
        local function take(len)
          local s = {}
          for k = 0, len - 1 do
            local ch = codes[at + k]
            s[#s + 1] = ch and (T.GLYPHS[ch] or utf8(ch)) or ""
          end
          at = at + len
          return table.concat(s)
        end
        local a, b = take(la), take(lb)
        out[#out + 1] = ("{%s %d %s|%s}"):format(cmd == T.GENDER and "GENDER" or "PLURAL",
          args[1] or 0, a, b)
        i = at - (2 + math.max(argc, 1))   -- the advance below lands on `at`
      else
        out[#out + 1] = ("{CMD %04X%s}"):format(cmd,
          #args > 0 and (" " .. table.concat(args, " ")) or "")
      end
      i = i + 2 + math.max(argc, 1)
    else
      out[#out + 1] = T.GLYPHS[c] or utf8(c)
      i = i + 1
    end
  end
  return table.concat(out)
end

-- every line of a bank, rendered: { [0..count-1] = "..." }, count
function T.bank(bytes)
  local b = T.parse(bytes)
  if not b then return nil end
  local out = {}
  for i = 0, b.count - 1 do out[i] = T.render(b.codes[i]) or "" end
  return out, b.count
end

-- The cache's label for a line: the Gen 5 spelling with G6, S = game
-- (system) text, T = story text.
function T.label(archive, bank, index)
  return ("TEXT_G6%s_%04d_%05d"):format(archive == "story" and "T" or "S", bank, index)
end

return T
