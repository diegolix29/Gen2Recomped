-- ORAS BATTLE POKEMON: a species' battle model from the dump, posed by its
-- own battle motions frame by frame, as the game plays them.
--
-- What ORAS keeps where (worked out by the Terrarium mod in its
-- lib/ORASActorCache.lua; this is the port's own code):
--   GARC a/0/0/8, member 0 = one 4-byte record per species (u16 first form
--   block, u8 forms, u8 flags); a form's block starts at 2 + 8 * block:
--     +1 the model BCH         +2 face animations (eye sheet)
--     +3 its textures          +4 the shiny textures
--     +6 the battle motions: a mini pack whose part 1 is the GF motion pack
--        (motion slot 0 = ba10_waitA, the idle loop; 1 idle B; 3-5 send-out;
--        8-11 physical; 12-15 special; 16 damage; 17 faint; 25 cry) and part
--        slot + 3 the visibility animation of motion `slot`
--   Drawn meshes: the species' own (texture named pmNNNN..., not a "_mask"
--   material -- Haunter / Gengar's mouth lid), plus flame meshes whose
--   texture is an intensity map (L8 / A8 / LA4 / L4 / A4: Charmander's tail),
--   drawn additive in a flame colour. Other effect meshes are left out.
--   Visibility: alternate parts (folded wings, closed eyes) are switched on
--   and off by node per motion frame; nodes default to the model's own
--   visibility.
--   Models are authored at real size in cm, facing +Z, feet near y = 0.
--
--   local a = Actor.load(rom, dex [, form, shiny])
--   Actor.frame(a, slot, f)  -> { [mesh] = { x, y, z, ... } }, frames
--   Actor.visible(a, mesh, slot, f) ; a.meshes[i] = { v, idx, image, glow, ... }

local GARC = require("oras.ctr.GARC")
local Bch = require("oras.ctr.Bch")
local H3d = require("oras.ctr.H3d")
local Pica = require("oras.ctr.Pica")
local GfMotion = require("oras.ctr.GfMotion")

local A = {}
A.PATH = "a/0/0/8"
A.FIRST_MEMBER, A.PER_FORM = 2, 8
A.IDLE = 0
A.FPS = 30
A.VIS_PART = 3          -- motion `slot`'s visibility = pack part slot + 3 (1-based)
A.GLOW_FORMATS = { [7] = true, [8] = true, [9] = true, [10] = true, [11] = true }
A.EFFECT_WORDS = { "Fire", "Flame", "Sten", "Glow" }

local function u16(s, p) local a, b = s:byte(p, p + 1); return (a or 0) + (b or 0) * 256 end
local function u32(s, p) return u16(s, p) + u16(s, p + 2) * 65536 end

-- part n (1-based) of a mini pack ("XX", u16 count, count + 1 u32 offsets)
local function part(d, n)
  if type(d) ~= "string" or #d < 12 then return nil end
  local count = u16(d, 3)
  if n > count then return nil end
  local a, b = u32(d, 5 + (n - 1) * 4), u32(d, 9 + (n - 1) * 4)
  if b <= a or b > #d then return nil end
  return d:sub(a + 1, b)
end

local function relocated(raw)
  if not (raw and raw:sub(1, 4) == "BCH\0") then return nil end
  local h = Bch.header(raw)
  if not h then return nil end
  return Bch.relocate(raw, h), h
end

local archives = setmetatable({}, { __mode = "k" })
local function archive(rom)
  local st = archives[rom]
  if not st then
    local g = assert(GARC.open(rom, A.PATH))
    st = { garc = g, index = g:member(0) }
    archives[rom] = st
  end
  return st
end

-- the species' block (base member) for `form`
function A.block(rom, dex, form)
  local st = archive(rom)
  local rec = (dex - 1) * 4 + 1
  if dex < 1 or rec + 3 > #st.index then return nil end
  local first = u16(st.index, rec)
  local forms = st.index:byte(rec + 2) or 1
  local f = math.max(0, math.min(form or 0, math.max(0, forms - 1)))
  local base = A.FIRST_MEMBER + (first + f) * A.PER_FORM
  if base + A.PER_FORM > st.garc.count then return nil end
  return st.garc, base
end

-- flame colours: the outer flame's material constant reads (255, 50, 26);
-- the core is drawn white-hot
local function glowColor(name)
  name = tostring(name or "")
  if name:find("Fire") and name:find("Core") then return { 1.0, 0.82, 0.38 } end
  if name:find("Fire") then return { 1.0, 0.36, 0.12 } end
  return { 1.0, 1.0, 1.0 }
end

local function isEffect(prefix, tname, t)
  if not (tname and t and A.GLOW_FORMATS[t.format]) then return false end
  if tname:sub(1, #prefix) ~= prefix then return true end
  local rest = tname:sub(#prefix + 1)
  for _, w in ipairs(A.EFFECT_WORDS) do
    if rest:find(w, 1, true) then return true end
  end
  return false
end

function A.load(rom, dex, form, shiny)
  local g, base = A.block(rom, dex, form)
  if not g then return nil, "no model block for #" .. tostring(dex) end
  local md, mh = relocated(part(g:member(base + 1), 1))
  if not md then return nil, "no model" end
  local model = H3d.models(md, mh)[1]
  if not model then return nil, "no model" end
  local td, th = relocated(part(g:member(base + 3), 1))
  local textures = td and H3d.textures(td, th) or {}
  if shiny then
    local sd, sh = relocated(part(g:member(base + 4), 1))
    if sd then td, th, textures = sd, sh, H3d.textures(sd, sh) end
  end
  local prefix = (model.name or ""):match("^(pm%d+)") or "pm"
  local out = { dex = dex, model = model, meshes = {}, motions = {}, vis = {}, garc = g, base = base }
  local lo, hi = A.buildMeshes(out, model, td, textures, prefix)
  if #out.meshes == 0 then return nil, "no drawable meshes" end
  -- feet on y = 0, centred on x / z (the bind pose's body bounds)
  out.origin = { (lo[1] + hi[1]) / 2, lo[2], (lo[3] + hi[3]) / 2 }
  -- the battle motions and the poser over the species' skeleton
  local okPb, pb = pcall(g.member, g, base + 6)
  out.motionPack = okPb and pb or nil
  local okR, skeleton, motions = pcall(GfMotion.readPack, part(out.motionPack, 1))
  if okR and skeleton and motions then
    out.motions = motions
    local names = {}
    for i, b in ipairs(skeleton) do names[i] = b.name end
    out.pose = H3d.poser(model, function(curve, f) return GfMotion.sample(curve, f) end, names)
  end
  out.size = A.posedSize(out)
  return out
end

-- the drawn meshes of a model (its own textures, plus flame meshes) into
-- out.meshes; returns the bind pose's body bounds lo, hi
function A.buildMeshes(out, model, td, textures, prefix)
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  local images = {}
  for _, mesh in ipairs(model.meshes) do
    local mat = model.materials[mesh.materialIndex + 1] or {}
    local tname = mat.textures and mat.textures[1]
    local t = tname and textures[tname]
    local glow = isEffect(prefix, tname, t)
    local own = not glow and tname and tname:sub(1, #prefix) == prefix
      and not tostring(mat.name or ""):lower():find("_mask$")
    if (own or glow) and t then
      if images[tname] == nil then
        local ok, img = pcall(Pica.decodeTexture, td, t.address, t.width, t.height, t.format)
        if ok and img and glow then
          local c = glowColor(tname)
          img:mapPixel(function(_, _, r, _, _, a) return c[1], c[2], c[3], r * a end)
        end
        images[tname] = ok and img or false
      end
      local bind = H3d.bindPose(model, mesh)
      local v, idx = {}, {}
      for _, b in ipairs(bind) do
        local p, uv = b.position, b.uv or { 0, 0 }
        v[#v + 1], v[#v + 2], v[#v + 3] = p[1], p[2], p[3]
        v[#v + 1], v[#v + 2] = uv[1] or 0, 1 - (uv[2] or 0)
        if not glow then
          for k = 1, 3 do
            if p[k] < lo[k] then lo[k] = p[k] end
            if p[k] > hi[k] then hi[k] = p[k] end
          end
        end
      end
      for _, sm in ipairs(mesh.submeshes) do
        local ix = sm.indices
        for k = 1, #ix - (#ix % 3) do idx[#idx + 1] = ix[k] + 1 end
      end
      if #idx >= 3 and images[tname] then
        out.meshes[#out.meshes + 1] = { src = mesh, node = mesh.nodeIndex, v = v, idx = idx,
          image = images[tname], glow = glow or nil, wrapU = mat.wrapU, wrapV = mat.wrapV,
          skin = H3d.skinning(model, mesh) }
      end
    end
  end
  return lo, hi
end

-- THE CUTSCENE / BATTLE TRAINERS (GARC a/1/3/3, five members per character
-- k from 5k: the model BCH with its textures, its face sheet, then three
-- "BS" packs whose part 1 is a GF motion pack -- 5k + 2 the battle
-- motions (ba01_toujyou intro, ba10_ball throw ...), 5k + 3 the champion
-- / lose poses, 5k + 4 the demo motions (ad00_rs_opening_B = 27 for the
-- opening's bike ride, ad10 / ad20 / ad80 ...)). The demos' op 0x3A names
-- the character (4 rsbt0001 May, 5 rsbt0002 Brendan, 6 - 10 rsbt0003 /
-- 0004 / 0005 / 0019 / 0024), 0x3D the motion in pack `which` (default the
-- demo motions). Drawn in model units at its own origin (demo space).
A.TRAINERS = "a/1/3/3"
A.TRAINER_DEMO = 4
function A.loadTrainer(rom, index, which)
  local g = GARC.open(rom, A.TRAINERS)
  if not g then return nil, "no " .. A.TRAINERS end
  local base = index * 5
  if base + 4 >= g.count then return nil, "no trainer " .. tostring(index) end
  local md, mh = relocated(g:member(base))
  if not md then return nil, "no trainer model" end
  local model = H3d.models(md, mh)[1]
  if not model then return nil, "no trainer model" end
  local textures = H3d.textures(md, mh) or {}
  local prefix = (model.name or ""):match("^(r?s?bt%d+)") or (model.name or ""):sub(1, 8)
  local out = { dex = 0, model = model, meshes = {}, motions = {}, vis = {}, garc = g, base = base,
                trainer = index, visAnims = setmetatable({}, { __index = function() return false end }) }
  A.buildMeshes(out, model, md, textures, prefix)
  if #out.meshes == 0 then return nil, "no drawable meshes" end
  out.origin = { 0, 0, 0 }
  local okPb, pb = pcall(g.member, g, base + (which or A.TRAINER_DEMO))
  local okR, skeleton, motions = pcall(GfMotion.readPack, part(okPb and pb or nil, 1))
  if okR and skeleton and motions then
    out.motions = motions
    local names = {}
    for i, b in ipairs(skeleton) do names[i] = b.name end
    out.pose = H3d.poser(model, function(curve, f) return GfMotion.sample(curve, f) end, names)
  end
  out.size = { height = 170, span = 60, floor = 0 }
  return out
end

function A.frames(a, slot)
  local m = a.motions[slot]
  return m and math.max(1, math.floor(tonumber(m.frames) or 1)) or 1
end

-- skinned positions of every drawn mesh at motion `slot` frame f (cached),
-- relative to the feet origin; nil when the motion is missing (bind pose)
function A.frame(a, slot, f)
  local motion = a.motions[slot]
  local pose = (a.posers and a.posers[slot]) or a.pose
  if not (motion and pose) then return nil end
  local n = A.frames(a, slot)
  f = math.floor(f) % n
  a.cache = a.cache or {}
  a.cache[slot] = a.cache[slot] or {}
  local hit = a.cache[slot][f]
  if hit ~= nil then return hit or nil, n end
  a.cache[slot][f] = false
  local ok, skin, world = pcall(pose, motion, f)
  if not ok then return nil end
  local o = a.origin
  local frame = {}
  for mi, ms in ipairs(a.meshes) do
    local pos = {}
    for vi, rec in ipairs(ms.skin) do
      local x, y, z = H3d.skinPoint(rec, skin, world)
      pos[vi * 3 - 2], pos[vi * 3 - 1], pos[vi * 3] = x - o[1], y - o[2], z - o[3]
    end
    frame[mi] = pos
  end
  a.cache[slot][f] = frame
  return frame, n
end

-- the posed extent over the idle loop (13 samples), in cm: height and the
-- largest horizontal span -- what the battle size reads (the bind pose is a
-- poor guide: Rayquaza stands straight up in it, coils low in its idle)
function A.posedSize(a)
  local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
  local n = A.frames(a, A.IDLE)
  local any = false
  for k = 0, 12 do
    local frame = A.frame(a, A.IDLE, math.floor(k * n / 13))
    for mi, ms in ipairs(a.meshes) do
      if not ms.glow then
        local pos = frame and frame[mi]
        local o = a.origin
        for vi = 1, #ms.v / 5 do
          local x, y, z
          if pos then x, y, z = pos[vi * 3 - 2], pos[vi * 3 - 1], pos[vi * 3]
          else x, y, z = ms.v[vi * 5 - 4] - o[1], ms.v[vi * 5 - 3] - o[2], ms.v[vi * 5 - 2] - o[3] end
          if x < lo[1] then lo[1] = x end; if x > hi[1] then hi[1] = x end
          if y < lo[2] then lo[2] = y end; if y > hi[2] then hi[2] = y end
          if z < lo[3] then lo[3] = z end; if z > hi[3] then hi[3] = z end
          any = true
        end
      end
    end
    if not frame then break end
  end
  if not any then return { height = 50, span = 50, floor = 0 } end
  return { height = hi[2] - lo[2], span = math.max(hi[1] - lo[1], hi[3] - lo[3]), floor = lo[2] }
end

-- is mesh `ms` shown at motion `slot` frame f (the motion's visibility
-- animation, by node; else the model's own visibility)
function A.visible(a, ms, slot, f)
  a.visAnims = a.visAnims or {}
  local anim = a.visAnims[slot]
  if anim == nil then
    anim = false
    local d, h = relocated(part(a.motionPack, slot + A.VIS_PART))
    if d then
      local ok, list = pcall(H3d.visibilityAnimations, d, h)
      if ok and list and list[1] then anim = list[1] end
    end
    a.visAnims[slot] = anim
  end
  local names = a.model.nodeNames or {}
  local el = anim and names[ms.node] and anim.elements[names[ms.node]]
  if el then
    local v = H3d.sampleVisibility(el, math.floor(f) % A.frames(a, slot))
    if v ~= nil then return v end
  end
  return (a.model.nodeVisible or {})[ms.node] ~= false
end

-- HOW BIG A POKEMON STANDS IN BATTLE, in stage cm (the mod's readable
-- sizing, lib/PokemonActors.lua): the largest dimension relative to a
-- 1.70 m person through a soft curve (^0.72: small species lifted, giants
-- compressed), times height / size, floored at 0.29 (a few tiny species
-- more), capped at 1.58 (a few long giants less), times a 163 cm figure
A.HUMAN_M, A.CURVE, A.FLOOR, A.CEILING = 1.70, 0.72, 0.29, 1.58
A.REFERENCE_CM = (6.90 / 0.38) * 430 / 48
A.TINY = { [10] = .32, [13] = .34, [50] = .32, [19] = .31, [21] = .31 }
A.LARGE = { [95] = 1.38, [130] = 1.34, [131] = 1.48, [143] = 1.42, [149] = 1.46, [208] = 1.42,
            [249] = 1.50, [250] = 1.50 }
function A.battleHeight(dex, height, span)
  if not (height and height > 0) then return 100 end
  local size = math.max(height, span or 0) / 100
  local aspect = (height / 100) / size
  local curve = math.max(0.04, size / A.HUMAN_M) ^ A.CURVE
  local relative = math.min(math.max(curve * aspect, (A.TINY[dex] or A.FLOOR) * aspect), A.LARGE[dex] or A.CEILING)
  return A.REFERENCE_CM * relative
end

-- A DEMO'S OWN MOTION (oras/demo: the title's Groudon / Kyogre, the
-- intro's Tropius, Lairon, Taillow): a GARC a/1/5/2 GF motion pack (u32
-- slot count 2, the skeleton, motion 0) played as motion `slot`, posed
-- through its own skeleton's bone names
function A.addMotionPack(a, bytes, slot)
  local ok, skeleton, motions = pcall(GfMotion.readPack, bytes)
  if not (ok and skeleton and motions and motions[0]) then return false end
  a.motions[slot] = motions[0]
  local names = {}
  for i, b in ipairs(skeleton) do names[i] = b.name end
  a.posers = a.posers or {}
  a.posers[slot] = H3d.poser(a.model, function(curve, f) return GfMotion.sample(curve, f) end, names)
  if a.cache then a.cache[slot] = nil end
  return true
end

-- model cm -> stage cm
function A.scale(a)
  local s = a.size
  return A.battleHeight(a.dex, s.height, s.span) / math.max(1, s.height)
end

return A
