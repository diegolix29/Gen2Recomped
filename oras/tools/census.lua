-- RomFS census: the ORAS port's first map of the cartridge.
--
-- Opens the player's decrypted dump, identifies the title, reads the ExeFS
-- (.code decompressed and checked against the ExHeader's segment sizes),
-- then walks every RomFS file.  Each GARC gets its member / sub-file counts
-- and the formats of a sample of its members, so later import steps can be
-- pointed at the right archives instead of guessed ones.
--
-- Writes only STRUCTURE (paths, counts, magics, sizes) -- no game data -- so
-- the report can live in the repo (oras/docs/romfs-census.md).
--
--   local Census = require("oras.tools.census")
--   Census.run("path/to/pokemon_oras.3ds", "oras/docs/romfs-census.md")

local B = require("oras.ctr.Bytes")
local Rom = require("oras.ctr.Rom")
local GARC = require("oras.ctr.GARC")

local C = {}

-- What earlier ORAS work in this repo already established (Terrarium mod,
-- context.md "ORAS import").  Everything else in the report is unlabelled
-- until a step of the port reads it.
C.KNOWN = {
  ["a/0/0/8"] = "Pokemon models (index + per-form BCH / textures / motions)",
  ["a/0/2/1"] = "field characters (MM packs)",
  ["a/1/3/3"] = "battle trainers",
  ["a/1/3/6"] = "battle arenas (BCH / BG packs)",
  ["a/1/5/2"] = "cutscenes (opening, title, ending, evolution, trade)",
  -- From this census's shapes, matching Gen 6 record sizes; unverified until
  -- the import step that reads each one confirms it.
  ["a/0/1/3"] = "zones (ZO: header, entities, scripts, encounters)",
  ["a/0/4/0"] = "map matrices (MM)",
  ["a/0/2/9"] = "likely shared field scripts (AMX)",
  ["a/0/0/7"] = "likely init / common scripts (AMX)",
  -- confirmed by oras/tools/data_check.lua (step 3)
  ["a/1/9/5"] = "personal data (0x50 per species / form)",
  ["a/1/9/1"] = "learnsets",
  ["a/1/9/2"] = "evolutions (8 x 6 bytes)",
  ["a/1/9/3"] = "Mega Evolutions (3 x 8 bytes)",
  ["a/1/9/0"] = "egg moves",
  ["a/1/9/7"] = "items (0x24 each)",
  ["a/1/8/9"] = "moves (one WD pack, 622 x 0x24)",
  ["a/0/3/6"] = "trainers (trdata, 0x18)",
  ["a/0/3/7"] = "trainer classes (0x10)",
  ["a/0/3/8"] = "trainer parties (trpoke)",
}
-- text archives: confirmed by decoding them (oras/text/Gen6Text.lua, step 2)
do
  local Text = require("oras.text.Gen6Text")
  for i, lang in ipairs(Text.ORDER) do
    C.KNOWN[Text.GAME[i]] = "game text (" .. lang .. ")"
    C.KNOWN[Text.STORY[i]] = "story text (" .. lang .. ")"
  end
end

C.SAMPLE = 48   -- members classified per GARC (spread evenly)

local function printable2(s)
  return #s >= 2 and s:sub(1, 2):match("^[A-Z][A-Z0-9]$") ~= nil
end

-- Classify the first bytes of an (inflated) member.  `fetch(n)` returns at
-- least the first n bytes when a deeper look is needed (packs).
local function classify(head, size, fetch)
  if #head < 4 then return "tiny" end
  local m4 = head:sub(1, 4)
  if m4 == "BCH\0" then return "BCH" end
  if m4 == "CGFX" then return "CGFX" end
  if m4 == "darc" then return "DARC" end
  if m4 == "SARC" then return "SARC" end
  if m4 == "CRAG" then return "GARC" end
  if m4 == "CWAV" or m4 == "CSTM" or m4 == "CSAR" or m4 == "CWAR" or m4 == "CBNK" or m4 == "CSEQ" then
    return m4
  end
  if #head >= 6 and head:byte(5) == 0xE0 and head:byte(6) == 0xF1 then return "AMX" end
  if #head >= 16 and B.u16(head, 1) == 1 and B.u32(head, 9) == 0 and B.u32(head, 13) == 0x10 then
    return "TEXT"
  end
  if printable2(head) then
    local count = B.u16(head, 3)
    local first = #head >= 8 and B.u32(head, 5)
    if count and count > 0 and count <= 256 and first and first >= 4 + 4 * count and first <= size then
      local tag = "PACK:" .. head:sub(1, 2)
      if fetch and first + 4 <= size then
        local deep = fetch(first + 8)
        if deep and #deep >= first + 4 then
          local inner = classify(deep:sub(first + 1, first + 8), size - first, nil)
          if inner ~= "data" and inner ~= "tiny" then tag = tag .. ">" .. inner end
        end
      end
      return tag
    end
  end
  return "data"
end

local function kb(n)
  if n >= 1048576 then return string.format("%.1f MiB", n / 1048576) end
  if n >= 1024 then return string.format("%.1f KiB", n / 1024) end
  return n .. " B"
end

local function censusGarc(rom, f)
  local g, err = GARC.open(rom, f)
  if not g then return nil, err end
  local kinds, order = {}, {}
  local minS, maxS, packed, sampled = math.huge, 0, 0, 0
  local sameSize, firstSize = true, nil
  local step = math.max(1, math.floor(g.count / C.SAMPLE))
  for i = 0, g.count - 1, step do
    for s = 1, #g.entries[i + 1] do
      local head, compressed, full = g:peek(i, s, 32)
      if head then
        sampled = sampled + 1
        if compressed then packed = packed + 1 end
        minS, maxS = math.min(minS, full), math.max(maxS, full)
        if firstSize == nil then firstSize = full elseif full ~= firstSize then sameSize = false end
        local k = classify(head, full, function(n)
          return (g:member(i, s, n))
        end)
        if not kinds[k] then kinds[k] = 0; order[#order + 1] = k end
        kinds[k] = kinds[k] + 1
      end
    end
  end
  table.sort(order, function(a, b) return kinds[a] > kinds[b] end)
  local parts = {}
  for _, k in ipairs(order) do parts[#parts + 1] = k .. " x" .. kinds[k] end
  local fmt = table.concat(parts, ", ")
  if sameSize and sampled > 1 and kinds.data == sampled then
    fmt = string.format("records of %d bytes", firstSize)
  end
  return {
    count = g.count, subs = g.subTotal, sampled = sampled, packed = packed,
    formats = fmt, minS = minS == math.huge and 0 or minS, maxS = maxS,
  }
end

function C.run(dumpPath, outPath)
  local t0 = os.clock()
  local src = assert(Rom.fileSource(dumpPath))
  local rom = assert(Rom.open(src))
  local L = {}
  local function w(...) L[#L + 1] = string.format(...) end

  w("# ORAS RomFS census")
  w("")
  w("Generated by `oras/tools/census.lua` from the player's own decrypted dump.")
  w("Structure only (paths, counts, magics, sizes); no game data is copied.")
  w("")
  w("## Title")
  w("")
  w("- Product code: `%s`", rom.productCode)
  w("- Program id: `%s` (%s)", rom.programId, rom.title and rom.title.name or "UNKNOWN TITLE")
  if rom.sci then
    local s = rom.sci
    w("- ExHeader title: `%s`, .code compressed: %s", s.appTitle, tostring(s.codeCompressed))
    w("- Segments: text 0x%08X +0x%X, ro 0x%08X +0x%X, data 0x%08X +0x%X, bss 0x%X",
      s.text.addr, s.text.size, s.ro.addr, s.ro.size, s.data.addr, s.data.size, s.bss)
  end
  w("")
  w("## ExeFS")
  w("")
  local names = {}
  for n in pairs(rom.exefs) do names[#names + 1] = n end
  table.sort(names)
  for _, n in ipairs(names) do w("- `%s` %s", n, kb(rom.exefs[n].size)) end
  local code, cerr = rom:code()
  if code then
    local expect
    if rom.sci then
      local page = 0x1000
      expect = B.alignUp(rom.sci.text.size, page) + B.alignUp(rom.sci.ro.size, page)
             + rom.sci.data.size
    end
    w("- `.code` decompressed: %s (%d bytes)%s", kb(#code), #code,
      expect and string.format("; ExHeader text+ro+data = %d bytes -> %s", expect,
        (#code >= expect and #code - expect < 0x1000) and "MATCH" or "MISMATCH") or "")
  else
    w("- `.code` could not be read: %s", tostring(cerr))
  end
  w("")

  -- loose files by top folder
  local folders, fOrder, garcs = {}, {}, {}
  for _, f in ipairs(rom.files) do
    local top = f.path:match("^([^/]+)/") or "(root)"
    if not folders[top] then folders[top] = { n = 0, bytes = 0, ext = {} }; fOrder[#fOrder + 1] = top end
    local d = folders[top]
    d.n, d.bytes = d.n + 1, d.bytes + f.size
    local ext = f.path:match("%.([%w_]+)$") or "(none)"
    d.ext[ext] = (d.ext[ext] or 0) + 1
    if top == "a" then garcs[#garcs + 1] = f end
  end
  w("## RomFS folders")
  w("")
  w("%d files in total.", #rom.files)
  w("")
  w("| folder | files | size | extensions |")
  w("|---|---:|---:|---|")
  table.sort(fOrder)
  for _, top in ipairs(fOrder) do
    local d = folders[top]
    local ex = {}
    for e, n in pairs(d.ext) do ex[#ex + 1] = { e, n } end
    table.sort(ex, function(a, b) return a[2] > b[2] end)
    local s = {}
    for i = 1, math.min(6, #ex) do s[#s + 1] = ex[i][1] .. " " .. ex[i][2] end
    w("| `%s` | %d | %s | %s |", top, d.n, kb(d.bytes), table.concat(s, ", "))
  end
  w("")

  w("## GARC archives (`a/`)")
  w("")
  w("Formats are from a sample of up to %d members per archive (`x` = how many).", C.SAMPLE)
  w("`PACK:XX>Y` = a Game Freak mini pack tagged XX whose first file is Y.")
  w("")
  w("| path | members | sub-files | size | LZ11 | sizes (inflated) | formats | known as |")
  w("|---|---:|---:|---:|---:|---|---|---|")
  local tally, bad = 0, 0
  for _, f in ipairs(garcs) do
    local r, err = censusGarc(rom, f)
    if r then
      tally = tally + 1
      w("| `%s` | %d | %d | %s | %d/%d | %s - %s | %s | %s |", f.path, r.count, r.subs, kb(f.size),
        r.packed, r.sampled, kb(r.minS), kb(r.maxS), r.formats, C.KNOWN[f.path] or "")
    else
      bad = bad + 1
      w("| `%s` | - | - | %s | - | - | not a GARC (%s) | %s |", f.path, kb(f.size), tostring(err),
        C.KNOWN[f.path] or "")
    end
  end
  w("")
  w("%d GARCs read, %d other files under `a/`; census took %.1f s.", tally, bad, os.clock() - t0)
  w("")

  if src.close then src.close() end
  local text = table.concat(L, "\n")
  if outPath then
    local fh = assert(io.open(outPath, "wb"))
    fh:write(text)
    fh:close()
  end
  return text, { garcs = tally, other = bad, files = #rom.files, title = rom.title }
end

return C
