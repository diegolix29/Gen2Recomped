-- ORAS FIELD CHARACTERS (a/0/2/1 "MM" packs): the people, the player pair,
-- item balls. Read the way the Terrarium mod's lib/ORASTrainers.lua found
-- them (bundlemods/Terrarium Advance Mod):
--   part 0  the model BCH with its own textures (rstrNNNN_00_fi townsfolk
--           and named cast, tr00NN the XY-era cast, monsball, dummy)
--   part 1  its GF1Motion pack (0 stand, 2 walk, 4 run, 93 fidget) -- not
--           played yet: characters stand in their bind pose
--   texture unit 0 is a projection dummy; the character's own texture is
--   unit 1 (on uv0). sw_parts03-05 (goggles, snorkel, flippers) are dive
--   gear and stay hidden.
-- A zone person's model number is the member index in its low 12 bits
-- (289 = rstr0172, 0x1039 & 0xFFF = 57 = tr0070, 0x200C & 0xFFF = an item
-- ball); the high bits are flags not read yet.

local GARC = require("oras.ctr.GARC")
local Z = require("oras.data.Gen6Zones")
local ML = require("oras.gfx.ModLib")

local C = {}
C.PATH = "a/0/2/1"
C.HIDDEN = { sw_parts03 = true, sw_parts04 = true, sw_parts05 = true }

function C.member(model) return (tonumber(model) or 0) % 4096 end

local function arc(rom)
  rom._orasChars = rom._orasChars or { garc = assert(GARC.open(rom, C.PATH)), cache = {} }
  return rom._orasChars
end

-- the model's name (cheap enough for a few hundred lookups)
function C.name(rom, member)
  local a = arc(rom)
  if member < 0 or member >= a.garc.count then return nil end
  local B, H = ML.require("BCH"), ML.require("H3D")
  local p = Z.unpack((a.garc:member(member)))
  local f = p and p[0]
  if not (f and f:sub(1, 4) == "BCH\0") then return nil end
  local ok, m = pcall(function() local h = B.header(f); return H.models(B.relocate(f, h), h) end)
  return ok and m[1] and m[1].name or nil
end

-- member -> { name, meshes = { { tex, wrapU, wrapV, v (x y z u v r g b a), idx } },
--             textures = { [name] = ImageData }, height } or nil, why
function C.load(rom, member)
  local a = arc(rom)
  member = C.member(member)
  if a.cache[member] ~= nil then return a.cache[member] or nil end
  a.cache[member] = false
  if member <= 0 or member >= a.garc.count then return nil, "no such character" end
  local B, H, PICA = ML.require("BCH"), ML.require("H3D"), ML.require("PICA")
  local p = Z.unpack((a.garc:member(member)))
  local raw = p and p[0]
  if not (raw and raw:sub(1, 4) == "BCH\0") then return nil, "no model" end
  local h = B.header(raw)
  local d = B.relocate(raw, h)
  local models = H.models(d, h)
  local model = models[1]
  if not model then return nil, "no model" end
  local texInfo = H.textures(d, h)
  local out = { name = model.name, meshes = {}, textures = {} }
  local top = 0
  for _, mesh in ipairs(model.meshes) do
    local mt = model.materials[mesh.materialIndex + 1]
    local tex = mt and mt.textures[1]
    if tex == "projection_dummy" or not texInfo[tex or ""] then tex = mt and mt.textures[2] or tex end
    local nodeName = model.nodeNames and model.nodeNames[mesh.nodeIndex]   -- 0-based, like nodeVisible
    local hidden = nodeName and C.HIDDEN[nodeName]
    if tex and texInfo[tex] and not hidden and model.nodeVisible[mesh.nodeIndex] ~= false then
      if not out.textures[tex] then
        local t = texInfo[tex]
        local ok, img = pcall(PICA.decodeTexture, d, t.address, t.width, t.height, t.format)
        out.textures[tex] = ok and img or false
      end
      local bind = H.bindPose(model, mesh)
      local v, idx = {}, {}
      for i, b in ipairs(bind) do
        local vx = mesh.vertices[i]
        local q = b.position
        local uv = vx.uv0 or { 0, 0 }
        local c = vx.color or { 1, 1, 1, 1 }
        v[#v + 1], v[#v + 2], v[#v + 3] = q[1], q[2], q[3]
        v[#v + 1], v[#v + 2] = uv[1] or 0, 1 - (uv[2] or 0)
        for k = 1, 4 do v[#v + 1] = math.max(0, math.min(1, c[k] or 1)) end
        if q[2] > top then top = q[2] end
      end
      for _, sm in ipairs(mesh.submeshes) do
        for _, ix in ipairs(sm.indices) do idx[#idx + 1] = ix + 1 end
      end
      if #idx >= 3 then
        out.meshes[#out.meshes + 1] = { tex = tex, wrapU = mt.wrapU, wrapV = mt.wrapV, v = v, idx = idx,
                                        src = mesh }
      end
    end
  end
  out.height = top
  if #out.meshes == 0 then return nil, "no visible mesh" end
  out.model, out.motionPack = model, p[1]
  a.cache[member] = out
  return out
end

C.SLOTS = { stand = 0, walk = 2, run = 4 }
C.LEG_IK = { { "LThigh", "LLeg", "LFoot" }, { "RThigh", "RLeg", "RFoot" } }

-- Posed vertex positions for motion `slot` (C.SLOTS), every frame:
-- { frames = n, [f] = { [meshIndex] = { x, y, z, x, y, z ... } } } or nil.
-- The mod's decoders: GF1Motion.readPack + H3D.poser (with the field rigs'
-- leg IK, as lib/ORASTrainers.lua bakes them) + H3D.skinning / skinPoint.
function C.motion(c, slot, maxFrames)
  c.motions = c.motions or {}
  if c.motions[slot] ~= nil then return c.motions[slot] or nil end
  c.motions[slot] = false
  local H, GF = ML.require("H3D"), ML.require("GF1Motion")
  local pack = c.motionPack
  if not (pack and #pack > 8) then return nil end
  local okR, skeleton, motions = pcall(GF.readPack, pack)
  if not (okR and skeleton and motions and motions[slot]) then return nil end
  local names = {}
  for i, b in ipairs(skeleton) do names[i] = b.name end
  c.poser = c.poser or H.poser(c.model, function(curve, f) return GF.sample(curve, f) end, names, { legIK = C.LEG_IK })
  c.skins = c.skins or {}
  local motion = motions[slot]
  local n = math.max(1, math.min(tonumber(motion.frames) or 1, maxFrames or 64))
  local out = { frames = n }
  for f = 0, n - 1 do
    local okP, skin, world = pcall(c.poser, motion, f)
    if not okP then return nil end
    local frame = {}
    for mi, ms in ipairs(c.meshes) do
      c.skins[mi] = c.skins[mi] or H.skinning(c.model, ms.src)
      local pos = {}
      for _, rec in ipairs(c.skins[mi]) do
        local x, y, z = H.skinPoint(rec, skin, world)
        pos[#pos + 1], pos[#pos + 2], pos[#pos + 3] = x, y, z
      end
      frame[mi] = pos
    end
    out[f] = frame
  end
  c.motions[slot] = out
  return out
end

-- the members of the ORAS player pair (rstr0001 / rstr0002), found by name
function C.players(rom)
  local a = arc(rom)
  if a.players then return a.players end
  local found = {}
  for i = 150, math.min(a.garc.count - 1, 330) do
    local n = C.name(rom, i)
    -- rstr0001 is MAY and rstr0002 BRENDAN (the first in-game test spawned
    -- May with rstr0001 taken for the boy)
    if n == "rstr0001_00_fi" then found.female = i elseif n == "rstr0002_00_fi" then found.male = i end
    if found.male and found.female then break end
  end
  a.players = found
  return found
end

return C
