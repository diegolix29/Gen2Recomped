-- The ORAS port's entry point for the launcher (src/import/RomImporter.lua).
--
-- The launcher knows Omega Ruby and Alpha Sapphire, recognises a dump of
-- either from its headers alone (step 1), and since step 5 imports it: the
-- extractor (oras/Extract.lua) writes the data cache and the dump's path, and
-- Play boots oras/Runtime.lua.
--
-- A 3DS dump is ~1.9 GB, so unlike the GB/GBA/DS games it is NEVER read
-- whole or hashed: identity is the NCCH program id (oras/ctr/Rom.lua), which
-- also refuses encrypted dumps with a reason the player can act on.
--
-- Zero LÖVE dependencies: runs under plain Lua and the offline harnesses.

local GameVersion = require("src.core.GameVersion")
local Rom = require("oras.ctr.Rom")

local I = {}

-- What the launcher shows while the port is being written.  One string, so
-- the panel, the import gate and a dropped dump all say the same thing.
I.NOT_READY = "The Omega Ruby / Alpha Sapphire port is in progress and not playable yet"

-- Bumped when the (future) ORAS cache layout changes; part of the marker.
I.CACHE_FORMAT = "oras-port-v0"

-- Does `head` (the first 0x200 bytes of a file) look like a 3DS image?
function I.looks3ds(head)
  if type(head) ~= "string" or #head < 0x104 then return false end
  local magic = head:sub(0x101, 0x104)
  return magic == "NCSD" or magic == "NCCH"
end

-- Sniff a file on disk without reading more than its header.
function I.looks3dsPath(path)
  local fh = io.open(path, "rb")
  if not fh then return false end
  local head = fh:read(0x200)
  fh:close()
  return I.looks3ds(head)
end

-- Identify a dump on disk.  Returns
--   { version = "alphasapphire", programId, productCode, title }  or
--   nil, reason
function I.identify(path)
  local src, err = Rom.fileSource(path)
  if not src then return nil, "could not open the dump: " .. tostring(err) end
  local ok, rom, why = pcall(Rom.open, src)
  if src.close then src.close() end
  if not ok then return nil, "could not read the dump: " .. tostring(rom) end
  if not rom then return nil, why end
  local version = GameVersion.forProgramId(rom.programId)
  if not version then
    return nil, ("a 3DS game (%s, program %s), but not Omega Ruby or Alpha Sapphire")
      :format(rom.productCode, rom.programId)
  end
  return { version = version, programId = rom.programId,
           productCode = rom.productCode, title = rom.title }
end

-- The one line the launcher shows after a 3DS dump is picked or dropped.
function I.describePick(path)
  local id, why = I.identify(path)
  if not id then return "Unsupported 3DS dump: " .. tostring(why) end
  local info = GameVersion.info(id.version)
  return ("%s recognised (%s). %s."):format(info.displayName, id.productCode, I.NOT_READY)
end

-- RomImporter's last gate (blockedImportReason): nil since step 5 imports.
function I.blockedReason(version)
  return nil
end

function I.markerLine(version)
  local info = GameVersion.info(version)
  return I.CACHE_FORMAT .. " " .. tostring(info and info.programId)
end

I.MARKER = "rom-cache.complete"
I.DUMP_FILE = "oras/dump.txt"     -- the dump's path: the runtime reads models from it

local function withPrefix(version, fn)
  local CacheFs = require("src.import.CacheFs")
  local saved = CacheFs.prefix
  CacheFs.prefix = GameVersion.cachePrefix(version)
  local ok, a, b = pcall(fn, CacheFs)
  CacheFs.prefix = saved
  if not ok then return nil end
  return a, b
end

function I.dumpPath(version)
  local s = withPrefix(version, function(C) return C.read(I.DUMP_FILE) end)
  return s and (s:gsub("%s+$", "")) or nil
end

-- RomImporter's readyReport: the marker matches and the dump is still there
-- (the runtime streams terrain from it; nothing that big is copied).
function I.readyReport(version)
  local marker = withPrefix(version, function(C) return C.read(I.MARKER) end)
  if not marker or marker:match("^[^\n]*") ~= I.markerLine(version) then
    return { ok = false, missing = {}, why = "no cache for this version yet" }
  end
  local path = I.dumpPath(version)
  local fh = path and io.open(path, "rb")
  if not fh then
    return { ok = false, missing = {}, why = "the 3DS dump moved or was deleted: import it again" }
  end
  fh:close()
  return { ok = true, missing = {} }
end

-- Run the import inside the launcher (RomImporter's worker pump resumes the
-- coroutine a few milliseconds per frame). `importer` is the RomImporter.
function I.begin(importer, path, version)
  local info = GameVersion.info(version)
  importer:_acknowledgeInterruptedImport()
  importer.importing = version
  importer.workState = "working"
  importer.notice = nil
  importer.status = "Importing " .. info.displayName
  importer.detail = path:match("[^/\\]+$") or path
  importer.progress = 0
  if GameVersion.VERSIONS[importer.tab] then importer.tab = version end
  importer.worker = coroutine.create(function()
    local X = require("oras.Extract")
    local x = assert(X.new(path, version, { lang = "en", progress = function(i, n, name)
      importer.status = "Extracting " .. tostring(name)
      importer.progress = i / n
      coroutine.yield()
    end }))
    local CacheFs = require("src.import.CacheFs")
    local saved = CacheFs.prefix
    CacheFs.prefix = info.cachePrefix
    local ok, err = pcall(function()
      CacheFs.removeTree("data/generated")
      CacheFs.remove(I.MARKER)
      x:run()
      assert(CacheFs.write(I.DUMP_FILE, path))
      assert(CacheFs.write(I.MARKER, I.markerLine(version) .. "\n"))
    end)
    CacheFs.prefix = saved
    x:close()
    if not ok then error(err, 0) end
    importer.ready[version] = true
    importer.returning[version] = false
    importer.romName[version] = path:match("[^/\\]+$") or path
    importer.importing = nil
    importer.workState = "complete"
    importer.completeVersion = version
    importer.status = "Ready"
    importer.detail = info.displayName .. " imported (pre-alpha: walk the field)"
    importer.progress = 1
  end)
end

return I
