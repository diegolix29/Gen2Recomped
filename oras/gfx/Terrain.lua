-- ORAS TERRAIN: a map matrix (a/0/4/0) as cells of terrain (a/0/3/9 "GR"
-- packs), textured from an area pack (a/0/1/4 "AD").
--
-- A GR pack (7 parts):
--   0  the permission grid: u16 width, u16 height (40 x 40), then one u32
--      per tile, row by row. Read so far (Route 101 / Littleroot / Oldale):
--        bit 0 set        = solid (0x01000021: trees, walls, cliffs)
--        bits 16-23       = the tile's kind: 0x0C tall grass (encounters),
--                           0x18 water (0x3D180006 ponds), 0x00 plain ground
--   1  the terrain model, a BCH with NO textures of its own: its materials
--      name textures ("chip_soil_a", "chip_river_a" ...) that live in an AD
--      pack's BCHs
--   2  "coll", a collision quadtree (not read yet; heights come from the
--      model, see heights())
--   3-4  small records (part 4 starts u8 ?, u8 n, then 18.0f)
--   5  a second BCH in some cells (drawn with the ground; see cell())
--   6  "KAGE" (shadow)
-- Buildings are separate: the "BM" packs (a/0/2/3, com_bm_pc01 = the
-- Pokemon Center ...); where they are placed is not found yet.
--
-- One cell is 40 x 40 tiles of 18 units, its model centred on 0
-- (x, z in -360 .. 360). Cell (cx, cy) of a matrix sits at
-- (cx * 720, cy * 720) in world units; tile (tx, ty) of it at
-- -360 + 18 * tx + 9, -360 + 18 * ty + 9 in the cell.
--
-- WHICH AD PACK: the one that holds the most of the matrix's texture names --
-- area 15 covers 100% of every cell of matrix 8 (Littleroot, Route 101,
-- Oldale, Route 102 / 103, Petalburg), checked cell by cell. The header field
-- that names it directly is not found yet; coverage is self-checking and
-- falls back to any area that has a missing name.

local Z = require("oras.data.Gen6Zones")
local GARC = require("oras.ctr.GARC")

local T = {}

T.TILE, T.CELL_TILES = 18, 40
T.CELL = T.TILE * T.CELL_TILES        -- 720
T.HALF = T.CELL / 2

T.PATH = { terrain = "a/0/3/9", areas = "a/0/1/4", matrices = "a/0/4/0" }

local function u16(s, p) return (s:byte(p + 1) or 0) + (s:byte(p + 2) or 0) * 256 end
local function u32(s, p) return u16(s, p) + u16(s, p + 2) * 65536 end

-- per-ROM state: open archives, the texture-name index of every AD pack
local function state(rom)
  rom._orasTerrain = rom._orasTerrain or {}
  local st = rom._orasTerrain
  if not st.gr then
    st.gr = assert(GARC.open(rom, T.PATH.terrain))
    st.ad = assert(GARC.open(rom, T.PATH.areas))
    st.mm = assert(GARC.open(rom, T.PATH.matrices))
  end
  return st
end

-- name -> { [ad] = true } for every texture of every AD pack (built once,
-- a few seconds: it only reads texture headers)
function T.areaIndex(rom)
  local st = state(rom)
  if st.areaNames then return st.areaNames end
  local B, H = require("oras.ctr.Bch"), require("oras.ctr.H3d")
  local names = {}
  for a = 0, st.ad.count - 1 do
    local parts, n = Z.unpack((st.ad:member(a)))
    for i = 0, (n or 0) - 1 do
      local f = parts[i]
      if f and f:sub(1, 4) == "BCH\0" then
        local ok, t = pcall(function() local h = B.header(f); return H.textures(B.relocate(f, h), h) end)
        if ok then
          for name in pairs(t) do
            names[name] = names[name] or {}
            names[name][a] = true
          end
        end
      end
    end
  end
  st.areaNames = names
  return names
end

-- the permission grid of a GR pack's part 0
function T.permissions(p)
  local w, h = u16(p, 0), u16(p, 2)
  local grid = {}
  for i = 0, w * h - 1 do grid[i + 1] = u32(p, 4 + i * 4) end
  return { width = w, height = h, grid = grid }
end

T.KIND_GRASS, T.KIND_WATER = 0x0C, 0x18
-- TALL GRASS: the permission's top byte is 0x20 (0x20004004 on every
-- Route 101 grass tile, under the enc_grass meshes); byte 2 is 0 there,
-- so the kind test above never matched and no encounter rolled
T.GRASS_TOP = 0x20
function T.isGrass(v) return math.floor((v or 0) / 0x1000000) % 256 == T.GRASS_TOP end
function T.solid(v) return v % 2 == 1 end
function T.kind(v) return math.floor(v / 65536) % 256 end

-- One terrain model -> { meshes = { { tex = name, wrapU, wrapV, v = {x y z u v r g b a ...}, idx } } }
-- (the mod's ORASEffectModels.bakeModel, minus its textures: a terrain BCH
-- names them and an area pack holds them)
function T.model(raw)
  local B, H = require("oras.ctr.Bch"), require("oras.ctr.H3d")
  local h, why = B.header(raw)
  if not h then return nil, why end
  local d = B.relocate(raw, h)
  local models = H.models(d, h)
  local out = { meshes = {}, names = {} }
  for _, model in ipairs(models) do
    out.name = out.name or model.name
    for _, mesh in ipairs(model.meshes) do
      local mt = model.materials[mesh.materialIndex + 1]
      local tex = mt and mt.textures[1]
      -- unit 0 can be a projection dummy with the real texture in unit 1
      -- (Poke Mart rooms, t102fs0101: 10 of 13 meshes -- the room was
      -- skipped and only the floor showed), like the field characters
      local unit = 1
      if tex == "projection_dummy" and mt.textures[2] and mt.textures[2] ~= "" then tex, unit = mt.textures[2], 2 end
      local Arena = require("oras.battle.Arena")
      local regs = mt and mt.paramsAt and Arena.fragmentRegs(d, h, mt.paramsAt) or {}
      -- THE MATERIAL, read like the intro's sets (Arena.piece): blend from
      -- reg 0x101, alpha test from 0x104, and the 3DS texture combiner when
      -- it reads units 1 / 2. Before 2026-11-27 every field mesh was drawn
      -- opaque with "alpha < 0.5 -> discard, else alpha = 1": the soft
      -- shadows (chip_wood_shadow under and inside the trees, t101_a01 dark
      -- fade along the town edge, chip_grass_edge fringes) came out as solid
      -- black trunks, black blobs, a navy band and jagged black outlines.
      local tev = Arena.tev(regs)
      local multi = Arena.tevUsesUnits(tev)
      local blend = next(regs) and Arena.blendOf(regs[0x101]) or "opaque"
      local at = regs[0x104]
      local cutout = at and at % 2 == 1 and (math.floor(at / 256) % 256) / 255 or nil
      if multi then tex, unit = mt.textures[1], 1 end
      if tex and (multi or tex ~= "projection_dummy") and model.nodeVisible[mesh.nodeIndex] ~= false then
        -- colour: the vertex colour only when the material's combiner reads
        -- it (tall grass carries black vertex colours it never uses), times
        -- the combiner's constant colour (oras/battle/Arena.lua's readers)
        local useVc = Arena.usesVertexColor(regs)
        -- (a combiner mesh keeps its constants in the combiner)
        local kc = (not multi and Arena.constColor(regs)) or { 1, 1, 1, 1 }
        -- ...and a mesh whose "vertex colours" are not colours does not use
        -- them either: the tall grass (enc_grass, materials blc00-blc70 in
        -- the cell's second BCH) stores per-blade data there -- values 0 to
        -- 48, alpha too -- so drawn as colour it was black, and the blades
        -- whose alpha was 0 were cut out (only two rows showed)
        if useVc ~= false then
          for _, vx in ipairs(mesh.vertices) do
            local c = vx.color
            if c and ((c[1] or 0) > 1.01 or (c[2] or 0) > 1.01 or (c[3] or 0) > 1.01 or (c[4] or 0) > 1.01) then
              useVc = false
              break
            end
          end
        end
        local bind = H.bindPose(model, mesh)
        local u = unit > 1 and mt.units and mt.units[unit] and mt.units[unit].uvTransform or mt.uvTransform
        -- a combiner mesh keeps RAW uvs: the shader applies each unit's
        -- matrix (BattleView unitUV), as for the demos' sets
        local t = (not multi) and u and H.uvMatrix(u.kind, u.sx, u.sy, u.rot, u.tx, u.ty) or nil
        local v, idx = {}, {}
        local uv1 = (multi and mesh.vertices[1] and mesh.vertices[1].uv1) and {} or nil
        for i, b in ipairs(bind) do
          local vx = mesh.vertices[i]
          local p = b.position
          local uv = (unit > 1 and vx.uv1) or vx.uv0 or { 0, 0 }
          if t then uv = H.applyUV(t, { uv[1] or 0, uv[2] or 0 }) end
          if uv1 then local q = vx.uv1 or { 0, 0 }; uv1[#uv1 + 1], uv1[#uv1 + 2] = q[1] or 0, q[2] or 0 end
          local c = (useVc ~= false and vx.color) or { 1, 1, 1, 1 }
          v[#v + 1], v[#v + 2], v[#v + 3] = p[1], p[2], p[3]
          if multi then v[#v + 1], v[#v + 2] = uv[1] or 0, uv[2] or 0
          else v[#v + 1], v[#v + 2] = uv[1] or 0, 1 - (uv[2] or 0) end
          for k = 1, 4 do v[#v + 1] = math.max(0, math.min(1, (c[k] or 1) * (k < 4 and kc[k] or 1))) end
        end
        for _, sm in ipairs(mesh.submeshes) do
          for _, ix in ipairs(sm.indices) do idx[#idx + 1] = ix + 1 end
        end
        if #idx >= 3 then
          local wu = unit > 1 and mt.units and mt.units[unit] and mt.units[unit].wrapU or mt.wrapU
          local wv = unit > 1 and mt.units and mt.units[unit] and mt.units[unit].wrapV or mt.wrapV
          local ms = { tex = tex, wrapU = wu, wrapV = wv, v = v, idx = idx,
                       node = model.nodeNames and model.nodeNames[mesh.nodeIndex],
                       blend = blend, cutout = cutout }
          if multi then
            local units = mt.units or {}
            local function uvt(k)
              local q = (k == 1 and mt.uvTransform) or (units[k] and units[k].uvTransform)
              return q and { q.kind, q.sx, q.sy, q.rot, q.tx, q.ty } or { 0, 1, 1, 0, 0, 0 }
            end
            ms.tev, ms.uv1 = tev, uv1
            ms.uvt, ms.uvt1, ms.uvt2 = uvt(1), uvt(2), uvt(3)
            ms.tex1 = mt.textures[2] ~= "" and mt.textures[2] or nil
            ms.tex2 = mt.textures[3] ~= "" and mt.textures[3] or nil
            ms.wrap1 = units[2] and { units[2].wrapU, units[2].wrapV } or nil
            ms.wrap2 = units[3] and { units[3].wrapU, units[3].wrapV } or nil
            if ms.tex1 then out.names[ms.tex1] = true end
            if ms.tex2 then out.names[ms.tex2] = true end
          end
          out.meshes[#out.meshes + 1] = ms
          out.names[tex] = true
        end
      end
    end
  end
  return out
end

-- Ground height under every tile's centre: the highest upward-facing
-- triangle there (bridges over water, not roofs: buildings and trees are
-- solid tiles anyway). nil where no triangle covers the tile.
T.CLEARANCE = 30     -- units: a surface this far above the floor is overhead
function T.heights(model)
  local N, S = T.CELL_TILES, T.TILE
  local hgt = {}
  for _, ms in ipairs(model.meshes) do
    local v, idx = ms.v, ms.idx
    for k = 1, #idx - 2, 3 do
      local a, b, c = (idx[k] - 1) * 9, (idx[k + 1] - 1) * 9, (idx[k + 2] - 1) * 9
      local ax, ay, az = v[a + 1], v[a + 2], v[a + 3]
      local bx, by, bz = v[b + 1], v[b + 2], v[b + 3]
      local cx, cy, cz = v[c + 1], v[c + 2], v[c + 3]
      -- normal y (sign-agnostic: winding differs between models)
      local ux, uy, uz = bx - ax, by - ay, bz - az
      local wx, wy, wz = cx - ax, cy - ay, cz - az
      local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
      local len = math.sqrt(nx * nx + ny * ny + nz * nz)
      if len > 0 and math.abs(ny) / len > 0.6 then
        local det = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
        if det ~= 0 then
          local x0 = math.max(0, math.floor((math.min(ax, bx, cx) + T.HALF - S / 2) / S))
          local x1 = math.min(N - 1, math.ceil((math.max(ax, bx, cx) + T.HALF - S / 2) / S))
          local z0 = math.max(0, math.floor((math.min(az, bz, cz) + T.HALF - S / 2) / S))
          local z1 = math.min(N - 1, math.ceil((math.max(az, bz, cz) + T.HALF - S / 2) / S))
          for tz = z0, z1 do
            local pz = -T.HALF + tz * S + S / 2
            for tx = x0, x1 do
              local px = -T.HALF + tx * S + S / 2
              local l1 = ((bz - cz) * (px - cx) + (cx - bx) * (pz - cz)) / det
              local l2 = ((cz - az) * (px - cx) + (ax - cx) * (pz - cz)) / det
              local l3 = 1 - l1 - l2
              if l1 >= -1e-4 and l2 >= -1e-4 and l3 >= -1e-4 then
                local y = l1 * ay + l2 * by + l3 * cy
                local i = tz * N + tx + 1
                local list = hgt[i] or {}
                hgt[i] = list
                list[#list + 1] = y
              end
            end
          end
        end
      end
    end
  end
  -- the FLOOR, not the top: from the lowest surface climb through steps
  -- smaller than a body (T.CLEARANCE) and stop under anything higher -- a
  -- roof edge or awning over a door tile (leaving Birch's lab put the
  -- player on the roof when the top surface was taken)
  for i, list in pairs(hgt) do
    table.sort(list)
    local y = list[1]
    for k = 2, #list do
      if list[k] - y <= T.CLEARANCE then y = list[k] else break end
    end
    hgt[i] = y
  end
  return hgt
end

-- One cell: its terrain pack read into model, permissions and heights
function T.cell(rom, grId)
  local st = state(rom)
  local parts = Z.unpack((st.gr:member(grId)))
  if not parts or not parts[1] or parts[1]:sub(1, 4) ~= "BCH\0" then return nil, "no terrain model" end
  local model, why = T.model(parts[1])
  if not model then return nil, why end
  local heights = T.heights(model)
  -- part 5: a second BCH in some cells (border trees / props, found after
  -- the first in-game test showed bare ground). Drawn with the ground but
  -- kept out of the heights, so treetops never become floor.
  local extra = parts[5]
  local shells = {}
  if extra and extra:sub(1, 4) == "BCH\0" then
    local ok, m2 = pcall(T.model, extra)
    if ok and m2 then
      for _, ms in ipairs(m2.meshes) do model.meshes[#model.meshes + 1] = ms end
      for name in pairs(m2.names) do model.names[name] = true end
      model.extra = m2.name or true
    end
  end
  local okS, sh = pcall(T.shells, model)
  if okS then shells = sh end
  local okP, objects = pcall(T.placements, parts[3])
  return { id = grId, model = model, perm = T.permissions(parts[0]), heights = heights, shells = shells,
           objects = okP and objects or {} }
end

-- MAP OBJECTS (found 2026-11-27): GR part 3 places "BM" models (a/0/2/3)
-- in the cell: u32 count, then 44-byte records
--   u32 BM member, f32 scale x y z, f32 rotation x y z (degrees: 0 / 90 /
--   180 / 270 about Y in the whole dump), f32 position x y z in WORLD units
--   (the matrix's frame, the same as T.cellOrigin), u32 0
-- Littleroot (GR 6): #5 t101_bm_trees at the cell centre (1800, 0, 3240) --
-- the town's border trees, missing until then -- #2 / #7 house doors, #6
-- the moving truck (oras/field/Truck.lua draws that one). 368 records in
-- the dump, at most 8 a cell, every scale 1.
T.BM_PATH = "a/0/2/3"
T.RECORD = 44
function T.placements(p)
  local out = {}
  if type(p) ~= "string" or #p < 4 then return out end
  local B = require("oras.ctr.Bch")
  local n = u32(p, 0)
  for k = 0, n - 1 do
    local o = 4 + k * T.RECORD
    if o + T.RECORD > #p then break end
    local function f(at) return B.f32 and B.f32(u32(p, o + at)) or 0 end
    out[#out + 1] = { member = u32(p, o), sx = f(4), sy = f(8), sz = f(12),
                      rx = f(16), ry = f(20), rz = f(24), x = f(28), y = f(32), z = f(36) }
  end
  return out
end

-- a BM member's model (part 0 BCH, textures named from the area pack like
-- the terrain), cached per dump; nil when it has none
function T.object(rom, member)
  local st = state(rom)
  st.bm = st.bm or assert(GARC.open(rom, T.BM_PATH))
  st.bmModels = st.bmModels or {}
  if st.bmModels[member] ~= nil then return st.bmModels[member] or nil end
  st.bmModels[member] = false
  local ok, d = pcall(st.bm.member, st.bm, member)
  local parts = ok and Z.unpack(d)
  local raw = parts and parts[0]
  if raw and raw:sub(1, 4) == "BCH\0" then
    local okM, m = pcall(T.model, raw)
    if okM and m and #m.meshes > 0 then st.bmModels[member] = m end
  end
  return st.bmModels[member] or nil
end

-- BACK WALLS -- the Gen 4 / 5 method (src/render/Gen4Model.lua addBackWall)
-- ported to ORAS. Buildings are facades: the fixed field camera never sees
-- their north side, so it was never modelled. Like Sinnoh's houses, the
-- walls are separate quads with no boundary loop to cap, so the back is
-- built from the building's own WALLS:
--   * per BUILDING: the cell model is one piece per material, so pieces
--     (per-mesh connected parts) whose footprints overlap are merged into
--     buildings; ground-sized pieces (> GROUND_SPAN) and trees never merge;
--   * a building needs walls facing the camera and almost none facing away,
--     and DEPTH (a door or a sign has none: depth >= 25% of its width);
--   * the back stands at the WALL LINE (the walls' far edge, not the roof
--     overhang) and follows the walls' SILHOUETTE column by column, so it
--     fills a gable instead of poking out of the roof as a rectangle;
--   * it is textured with the building's biggest wall texture at that
--     wall's own texel scale.
-- The first version (one flat quad per MESH, 80% high, flat colour) floated
-- panels under every roof part -- the user's screenshot from behind
-- Littleroot's houses.
-- Returns { { tex = name, wrapU, wrapV, v = { x y z u v r g b a ... } (triangles) } }.
T.GROUND_SPAN = 300
-- building nodes by name (matrix 1: house, house1, pokecen_out_pokecen_normal;
-- the rest is ground, enc_grass_*, *gake, shadow*, alpha*, mado, kanban ...)
T.BUILDING_NODES = { "house", "pokecen", "mart", "shop", "gym", "lab", "kenkyu", "tower", "bld", "build" }
function T.isBuildingNode(node)
  for _, k in ipairs(T.BUILDING_NODES) do if node:find(k, 1, true) then return true end end
  return false
end
T.SHELL_COLUMNS = 16

-- MIRRORED BACKS (2026-11-27): the intro's step-out set (a/1/5/2 #229
-- ad15_rs_truck_BG, mesh house1 / t01_01) models Littleroot's houses ALL
-- ROUND -- wall area facing +z 18946 / -z 22981 -- where the field's
-- house1 (t101_01) is a facade: +z 26656 / -z 1654, the sides (+-x) and
-- the roof full. The game never builds a back; the cutscene just has one.
-- Emulated for every map: a building's own camera-facing walls, mirrored
-- from the front wall line F to the far end of its side walls, so the back
-- carries the front's real textures (windows, wood, trims) and reaches the
-- roof. Buildings with no side walls keep the silhouette quad below.
T.SHELL_MIRROR = true
local function mirrorBack(model, walls, facePos, out)
  local front, side = {}, {}
  for _, t in ipairs(walls) do
    local a, b2, c = t.p[1], t.p[2], t.p[3]
    local ux, uy, uz = b2[1] - a[1], b2[2] - a[2], b2[3] - a[3]
    local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
    local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
    local area = math.sqrt(nx * nx + ny * ny + nz * nz)
    if area > 0 then
      if (facePos and nz / area > 0.5) or (not facePos and nz / area < -0.5) then front[#front + 1] = t
      elseif math.abs(nx) / area > 0.5 then side[#side + 1] = t end
    end
  end
  if #front == 0 or #side == 0 then return false end
  local F = facePos and -math.huge or math.huge
  for _, t in ipairs(front) do
    for _, q in ipairs(t.p) do
      if facePos then F = math.max(F, q[3]) else F = math.min(F, q[3]) end
    end
  end
  local Bz = facePos and math.huge or -math.huge
  for _, t in ipairs(side) do
    for _, q in ipairs(t.p) do
      if facePos then Bz = math.min(Bz, q[3]) else Bz = math.max(Bz, q[3]) end
    end
  end
  if math.abs(F - Bz) < 8 then return false end
  local byMesh, order = {}, {}
  for _, t in ipairs(front) do
    local v = byMesh[t.mesh]
    if not v then v = {}; byMesh[t.mesh] = v; order[#order + 1] = t.mesh end
    for c = 3, 1, -1 do
      local q = t.p[c]
      v[#v + 1], v[#v + 2], v[#v + 3] = q[1], q[2], F + Bz - q[3]
      v[#v + 1], v[#v + 2] = q[4], q[5]
      v[#v + 1], v[#v + 2], v[#v + 3], v[#v + 4] = 1, 1, 1, 1
    end
  end
  for _, mi in ipairs(order) do
    local ms = model.meshes[mi]
    out[#out + 1] = { tex = ms.tex, wrapU = ms.wrapU, wrapV = ms.wrapV, v = byMesh[mi] }
  end
  return true
end

function T.shells(model)
  local parent = {}
  local function find(x)
    while parent[x] ~= x do parent[x] = parent[parent[x]]; x = parent[x] end
    return x
  end
  local function key(mi, x, y, z)
    return mi .. ":" .. math.floor(x * 2 + 0.5) .. "," .. math.floor(y * 2 + 0.5) .. "," .. math.floor(z * 2 + 0.5)
  end
  -- 1. pieces: connected parts of each mesh (trees and backdrops left out)
  local triOf = {}
  for mi, ms in ipairs(model.meshes) do
    -- only the buildings: meshes on house nodes (Littleroot: every house is
    -- one mesh on node "house1"; ground, grass, trees, shadows are other nodes)
    local node = (ms.node or ""):lower()
    if T.isBuildingNode(node) and not ms.tev and ms.blend ~= "alpha" and ms.blend ~= "add" then
      local v, idx = ms.v, ms.idx
      for k = 1, #idx - 2, 3 do
        local ks, ps = {}, {}
        for c = 0, 2 do
          local o = (idx[k + c] - 1) * 9
          local kk = key(mi, v[o + 1], v[o + 2], v[o + 3])
          if not parent[kk] then parent[kk] = kk end
          ks[c + 1] = kk
          ps[c + 1] = { v[o + 1], v[o + 2], v[o + 3], v[o + 4], v[o + 5] }
        end
        parent[find(ks[2])] = find(ks[1])
        parent[find(ks[3])] = find(ks[1])
        triOf[#triOf + 1] = { k = ks[1], p = ps, mesh = mi }
      end
    end
  end
  local pieces, order = {}, {}
  for _, t in ipairs(triOf) do
    local r = find(t.k)
    local pc = pieces[r]
    if not pc then
      pc = { x0 = math.huge, x1 = -math.huge, z0 = math.huge, z1 = -math.huge, tris = {} }
      pieces[r] = pc
      order[#order + 1] = pc
    end
    for _, q in ipairs(t.p) do
      if q[1] < pc.x0 then pc.x0 = q[1] end
      if q[1] > pc.x1 then pc.x1 = q[1] end
      if q[3] < pc.z0 then pc.z0 = q[3] end
      if q[3] > pc.z1 then pc.z1 = q[3] end
    end
    pc.tris[#pc.tris + 1] = t
  end
  -- 2. buildings: merge pieces whose footprints overlap (ground never merges)
  local small = {}
  for _, pc in ipairs(order) do
    if pc.x1 - pc.x0 <= T.GROUND_SPAN and pc.z1 - pc.z0 <= T.GROUND_SPAN then small[#small + 1] = pc end
  end
  local bp = {}
  for i = 1, #small do bp[i] = i end
  local function bf(i)
    while bp[i] ~= i do bp[i] = bp[bp[i]]; i = bp[i] end
    return i
  end
  local m = 2
  for i = 1, #small do
    local a = small[i]
    for j = i + 1, #small do
      local c = small[j]
      if a.x0 - m <= c.x1 and c.x0 - m <= a.x1 and a.z0 - m <= c.z1 and c.z0 - m <= a.z1 then
        bp[bf(j)] = bf(i)
      end
    end
  end
  local buildings = {}
  for i, pc in ipairs(small) do
    local r = bf(i)
    buildings[r] = buildings[r] or {}
    local b = buildings[r]
    for _, t in ipairs(pc.tris) do b[#b + 1] = t end
  end
  -- 3. a back for each building that needs one
  local out = {}
  for _, tris in pairs(buildings) do
    local lo, hi = { math.huge, math.huge, math.huge }, { -math.huge, -math.huge, -math.huge }
    local pos, neg, posZ, negZ = 0, 0, 0, 0
    local walls, meshWall = {}, {}
    for _, t in ipairs(tris) do
      local a, b2, c = t.p[1], t.p[2], t.p[3]
      for _, q in ipairs(t.p) do
        for k = 1, 3 do
          if q[k] < lo[k] then lo[k] = q[k] end
          if q[k] > hi[k] then hi[k] = q[k] end
        end
      end
      local ux, uy, uz = b2[1] - a[1], b2[2] - a[2], b2[3] - a[3]
      local wx, wy, wz = c[1] - a[1], c[2] - a[2], c[3] - a[3]
      local nx, ny, nz = uy * wz - uz * wy, uz * wx - ux * wz, ux * wy - uy * wx
      local area = math.sqrt(nx * nx + ny * ny + nz * nz)
      if area > 0 and math.abs(ny) / area < 0.5 then
        walls[#walls + 1] = t
        local cz = (a[3] + b2[3] + c[3]) / 3
        if nz / area > 0.5 then pos = pos + area; posZ = posZ + cz * area
        elseif nz / area < -0.5 then neg = neg + area; negZ = negZ + cz * area end
        if math.abs(nz) / area > 0.5 then meshWall[t.mesh] = (meshWall[t.mesh] or 0) + area end
      end
    end
    local width, height, depth = hi[1] - lo[1], hi[2] - lo[2], hi[3] - lo[3]
    local total = pos + neg
    local across = math.max(width, height)
    if #walls > 0 and total > 0 and width >= 16 and height >= 16 and depth >= across * 0.25
       and math.min(pos, neg) / total < 0.1 then
      -- the walls that exist face one way; the back goes on the far side, at
      -- the WALL LINE (walls only: the roof overhangs it)
      local faceZ = (pos >= neg) and posZ / pos or negZ / neg
      local wz0, wz1 = math.huge, -math.huge
      local wx0, wx1, wy0 = math.huge, -math.huge, math.huge
      for _, t in ipairs(walls) do
        for _, q in ipairs(t.p) do
          if q[3] < wz0 then wz0 = q[3] end
          if q[3] > wz1 then wz1 = q[3] end
          if q[1] < wx0 then wx0 = q[1] end
          if q[1] > wx1 then wx1 = q[1] end
          if q[2] < wy0 then wy0 = q[2] end
        end
      end
      local mirrored = T.SHELL_MIRROR and mirrorBack(model, walls, pos >= neg, out)
      if not mirrored then
      local backAtMin = math.abs(faceZ - wz0) > math.abs(faceZ - wz1)
      local z = backAtMin and (wz0 + 0.5) or (wz1 - 0.5)
      -- the silhouette: the walls' top per column (vertices + edge points)
      local N = T.SHELL_COLUMNS
      local cw = math.max((wx1 - wx0) / N, 1e-6)
      local top = {}
      for _, t in ipairs(walls) do
        local pts = { t.p[1], t.p[2], t.p[3] }
        for e = 1, 3 do
          local a, b2 = t.p[e], t.p[e % 3 + 1]
          for s2 = 1, 3 do
            local f = s2 / 4
            pts[#pts + 1] = { a[1] + (b2[1] - a[1]) * f, a[2] + (b2[2] - a[2]) * f }
          end
        end
        for _, q in ipairs(pts) do
          local col = math.max(0, math.min(N - 1, math.floor((q[1] - wx0) / cw)))
          if not top[col] or q[2] > top[col] then top[col] = q[2] end
        end
      end
      -- the texture: the building's biggest camera-facing wall, at its scale
      local best, ba = nil, -1
      for mi, ar in pairs(meshWall) do if ar > ba then best, ba = mi, ar end end
      local su, sv, u0, v0 = 0, 0, 0, 0
      if best then
        local xl, xh, yl, yh
        for _, t in ipairs(walls) do
          if t.mesh == best then
            for _, q in ipairs(t.p) do
              if not xl or q[1] < xl[1] then xl = q end
              if not xh or q[1] > xh[1] then xh = q end
              if not yl or q[2] < yl[2] then yl = q end
              if not yh or q[2] > yh[2] then yh = q end
            end
          end
        end
        if xl and xh and xh[1] > xl[1] then su = (xh[4] - xl[4]) / (xh[1] - xl[1]); u0 = xl[4] - xl[1] * su end
        if yl and yh and yh[2] > yl[2] then sv = (yh[5] - yl[5]) / (yh[2] - yl[2]); v0 = yl[5] - yl[2] * sv end
      end
      local v = {}
      local function vert(x, y)
        v[#v + 1], v[#v + 2], v[#v + 3] = x, y, z
        v[#v + 1], v[#v + 2] = u0 + x * su, v0 + y * sv
        v[#v + 1], v[#v + 2], v[#v + 3], v[#v + 4] = 0.85, 0.85, 0.85, 1
      end
      for col = 0, N - 1 do
        local h = top[col]
        if h and h > wy0 + 1 then
          local xa, xb = wx0 + col * cw, wx0 + (col + 1) * cw
          vert(xa, wy0); vert(xb, wy0); vert(xb, h)
          vert(xa, wy0); vert(xb, h); vert(xa, h)
        end
      end
      if #v > 0 and best then
        local ms = model.meshes[best]
        out[#out + 1] = { tex = ms.tex, wrapU = ms.wrapU, wrapV = ms.wrapV, v = v }
      end
      end
    end
  end
  return out
end

-- The decoded textures a set of names needs, from the best-covering AD pack
-- (then any pack holding a missing name): { [name] = { image = ImageData, wrapU, wrapV } }
function T.textures(rom, names)
  local st = state(rom)
  local index = T.areaIndex(rom)
  local B, H, PICA = require("oras.ctr.Bch"), require("oras.ctr.H3d"), require("oras.ctr.Pica")
  local score = {}
  for name in pairs(names) do
    for a in pairs(index[name] or {}) do score[a] = (score[a] or 0) + 1 end
  end
  local order = {}
  for a, n in pairs(score) do order[#order + 1] = { a = a, n = n } end
  table.sort(order, function(x, y) return x.n > y.n or (x.n == y.n and x.a < y.a) end)
  local out, missing = {}, 0
  for name in pairs(names) do missing = missing + 1 end
  for _, o in ipairs(order) do
    if missing == 0 then break end
    local parts, n = Z.unpack((st.ad:member(o.a)))
    for i = 0, (n or 0) - 1 do
      local f = parts[i]
      if f and f:sub(1, 4) == "BCH\0" then
        local okH, h = pcall(B.header, f)
        if okH and h then
          local d = B.relocate(f, h)
          for name, t in pairs(H.textures(d, h)) do
            if names[name] and not out[name] and t.width > 0 and t.height > 0 then
              local ok, img = pcall(PICA.decodeTexture, d, t.address, t.width, t.height, t.format)
              if ok and img then out[name] = { image = img, area = o.a }; missing = missing - 1 end
            end
          end
        end
      end
    end
  end
  return out, order[1] and order[1].a
end

-- A whole matrix: { width, height, cells = { [i] = cell or false }, textures, area }
-- progress(done, total) is called per cell (the runtime's loading bar).
function T.matrix(rom, matrixId, progress)
  local st = state(rom)
  local m = Z.matrix((st.mm:member(matrixId)))
  if not m then return nil, "no matrix " .. tostring(matrixId) end
  local cells, names, total, done = {}, {}, 0, 0
  for _, c in ipairs(m.cells) do if c then total = total + 1 end end
  for i, c in ipairs(m.cells) do
    if c then
      local cell = T.cell(rom, c)
      cells[i] = cell or false
      if cell then
        for name in pairs(cell.model.names) do names[name] = true end
        -- its map objects (border trees, doors), textured from the same area
        for _, o in ipairs(cell.objects or {}) do
          o.model = T.object(rom, o.member)
          if o.model then for name in pairs(o.model.names) do names[name] = true end end
        end
      end
      done = done + 1
      if progress then progress(done, total + 1) end
    else
      cells[i] = false
    end
  end
  local textures, area = T.textures(rom, names)
  if progress then progress(total + 1, total + 1) end
  return { id = matrixId, width = m.width, height = m.height, cells = cells,
           textures = textures, area = area }
end

-- World <-> tile helpers for a loaded matrix
function T.tileAt(mat, wx, wz)
  local gx, gz = math.floor(wx / T.TILE), math.floor(wz / T.TILE)
  return gx, gz
end

-- the cell and in-cell tile of global tile (gx, gz), or nil
function T.lookup(mat, gx, gz)
  local N = T.CELL_TILES
  local cx, cy = math.floor(gx / N), math.floor(gz / N)
  if cx < 0 or cy < 0 or cx >= mat.width or cy >= mat.height then return nil end
  local cell = mat.cells[cy * mat.width + cx + 1]
  if not cell then return nil end
  local tx, ty = gx - cx * N, gz - cy * N
  return cell, tx, ty, ty * N + tx + 1
end

-- permission value / ground height at global tile (gx, gz)
function T.perm(mat, gx, gz)
  local cell, _, _, i = T.lookup(mat, gx, gz)
  return cell and cell.perm.grid[i] or nil
end

function T.height(mat, gx, gz)
  local cell, _, _, i = T.lookup(mat, gx, gz)
  return cell and cell.heights[i] or nil
end

-- world position of a global tile's centre, and of a cell's model origin
function T.tileCenter(gx, gz) return gx * T.TILE + T.TILE / 2, gz * T.TILE + T.TILE / 2 end
function T.cellOrigin(mat, i)
  local cx, cy = (i - 1) % mat.width, math.floor((i - 1) / mat.width)
  return cx * T.CELL + T.HALF, cy * T.CELL + T.HALF
end

return T
