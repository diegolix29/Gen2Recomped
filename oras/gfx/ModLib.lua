-- Loads the Terrarium Advance Mod's 3DS model decoders (lib/BCH.lua,
-- H3D.lua, PICA.lua, ORASEffectModels.lua ...) for the ORAS port, so the
-- port renders with the SAME decoders the mod's ORAS models, effects and
-- arenas already proved, instead of a second copy of ~1,500 lines.
--
-- Those files are written for the mod loader: each starts `local V = ...`
-- and reaches its siblings through V.require(name). This hands them a V of
-- their own -- nothing of the mod's runtime (V.mod) is touched or needed for
-- the pure decoders. Moving the decoders into oras/ (and the mod requiring
-- them from here) is the cleaner end state; this keeps step 5 from
-- duplicating them in the meantime.

local L = {}

L.root = "bundlemods/Terrarium Advance Mod/lib/"
local cache = {}
local V = {}

local function load(name)
  local rel = L.root .. name .. ".lua"
  local chunk, err
  if love and love.filesystem and love.filesystem.getInfo and love.filesystem.getInfo(rel) then
    chunk, err = love.filesystem.load(rel)
  else
    chunk, err = loadfile(rel)
  end
  if not chunk then error("ORAS: cannot load " .. rel .. ": " .. tostring(err), 0) end
  return chunk(V)
end

function V.require(name)
  local m = cache[name]
  if m == nil then
    m = load(name)
    cache[name] = m
  end
  return m
end

L.require = V.require
L.V = V
return L
