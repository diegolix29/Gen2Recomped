-- ORAS FIELD BACKDROP FOR 1ST / 3RD PERSON (2026-11-27, the user's ask):
-- ORAS's field is built for its overhead camera. Its trees are cards made
-- to be seen from above (texture chips chip_wood_a / chip_wood_b: in every
-- map's terrain, and Littleroot's map object t101_bm_trees), and there is
-- no sky (the overhead view never shows one). The game's own ground-level
-- trees are the intro's step-out shot (demo 7, a/1/5/2 #229
-- ad15_rs_truck_BG: its node "tree" = a clump of full 3D trees, meshes
-- chip_wood_b trunks + chip_wood_a crowns) under the sky dome #1019
-- cmn_sky_hiru.
--
-- In 1ST / 3RD person on outdoor matrices (width x height > 1):
--   * the sky dome round the camera, behind everything (no depth)
--   * the top-view tree meshes are not drawn (Runtime: draws .topTrees)
--   * a 3D clump stands on every spot the top-view trees covered: at upload
--     (Runtime:_upload) their vertices are binned on a B.CELL grid in world
--     units; a bin with >= B.MIN_VERTS vertices = one spot (its mean x / z,
--     its lowest y = the ground), the clump scaled to fit the bin and turned
--     by a fixed per-spot yaw
--
--   Backdrop.drawSky(host, vp, eye, py)   -- first, right after the clear
--   Backdrop.drawTrees(host, vp, eye)     -- after the opaque terrain pass
--   Backdrop.active(host) / treesHere(host)

local B = {}

B.SKY = 1019                 -- cmn_sky_hiru (day)
B.SKY_LIFT = 120             -- above the player (demo 7: 370; lowered after
                             -- the user's test -- the dome's rim sat too high)
B.SKY_YAW = -15              -- demo 7 slot 21: turned -15 degrees
B.SET = 229                  -- ad15_rs_truck_BG
B.CLUMP_NODE = "tree"
B.CELL = 160                 -- world units a clump covers
B.MIN_VERTS = 8
B.CLUMP_FILL = 1.1           -- clump footprint / cell
B.DRAW_DIST = 3200           -- clumps further from the eye are skipped

local Mat4 = require("oras.gfx.Mat4")

function B.active(host)
  local m = host.camMode
  if m ~= "first" and m ~= "third" then return false end
  local f = host.field
  local mat = f and f.mat
  return mat ~= nil and (mat.width or 1) * (mat.height or 1) > 1
end

-- ------------------------------------------------------------ tree spots

function B.isTree(tex)
  tex = tostring(tex or "")
  return tex:find("^chip_wood") ~= nil and not tex:find("shadow", 1, true)
end

function B.newSpots() return { bins = {} } end

-- a tree mesh's vertices (x y z u v r g b a ...) placed by matrix m
function B.addVerts(acc, v, m)
  local G = B.CELL
  for j = 0, #v / 9 - 1 do
    local o = j * 9
    local x, y, z = v[o + 1], v[o + 2], v[o + 3]
    local wx = m[1] * x + m[2] * y + m[3] * z + m[4]
    local wy = m[5] * x + m[6] * y + m[7] * z + m[8]
    local wz = m[9] * x + m[10] * y + m[11] * z + m[12]
    local k = math.floor(wx / G) .. "," .. math.floor(wz / G)
    local b = acc.bins[k]
    if not b then b = { n = 0, sx = 0, sz = 0, y = wy }; acc.bins[k] = b end
    b.n, b.sx, b.sz = b.n + 1, b.sx + wx, b.sz + wz
    if wy < b.y then b.y = wy end
  end
end

function B.finish(acc)
  local out = {}
  for _, b in pairs(acc.bins) do
    if b.n >= B.MIN_VERTS then
      local x, z = b.sx / b.n, b.sz / b.n
      -- a fixed yaw per spot (no two clumps alike side by side)
      local h = math.sin(x * 12.9898 + z * 78.233) * 43758.5453
      out[#out + 1] = { x, b.y, z, (h - math.floor(h)) * math.pi * 2 }
    end
  end
  return out
end

-- ------------------------------------------------------------ orbit trees
-- (2026-11-28, user) The top-view ("orbit") trees are many small pieces,
-- each modelled facing +z only: trunks are half shells, crowns open at the
-- back. B.trees groups them into trees -- touching trunk parts
-- (chip_wood_a) = one tree, based at its lowest part; every other piece
-- joins the nearest trunk box within B.LEAF_REACH; crown-only pieces (no
-- trunk near: Littleroot's south row) form B.CROWN_BIN clumps -- and
--   * gives each tree's pieces a BACK: a mirror copy across the plane
--     z = the tree's base z (crown-only: the piece's own back edge);
--   * returns the spots where 1ST / 3RD person stands the jump-out scene's
--     trees instead: { world x, ground y, world z, yaw, height }.
B.LEAF_REACH = 70
B.TRUNK_PAD = 4
B.CROWN_BIN = 110
B.TREE_FIT = 1.0             -- jump-out clump height / orbit tree height

local function pieces(ms)
  local n = #ms.v / 9
  local par = {}
  for i = 1, n do par[i] = i end
  local function f(i)
    while par[i] ~= i do par[i] = par[par[i]]; i = par[i] end
    return i
  end
  local idx = ms.idx or {}
  for t = 1, #idx - 2, 3 do
    local a = f(idx[t])
    par[f(idx[t + 1])] = a
    par[f(idx[t + 2])] = a
  end
  local comps, list = {}, {}
  for i = 1, n do
    local r = f(i)
    local c = comps[r]
    if not c then
      c = { x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9, z0 = 1e9, z1 = -1e9, verts = {}, ms = ms }
      comps[r] = c; list[#list + 1] = c
    end
    local o = (i - 1) * 9
    local x, y, z = ms.v[o + 1], ms.v[o + 2], ms.v[o + 3]
    if x < c.x0 then c.x0 = x end
    if x > c.x1 then c.x1 = x end
    if y < c.y0 then c.y0 = y end
    if y > c.y1 then c.y1 = y end
    if z < c.z0 then c.z0 = z end
    if z > c.z1 then c.z1 = z end
    c.verts[#c.verts + 1] = i
  end
  return list
end

-- list = one draw's tree meshes (model space); m = model -> world;
-- ground(wx, wz) = field height or nil. Returns copies of the meshes with
-- backs added (the cached models stay as they are) and the spots.
function B.trees(list, m, ground)
  local all, trunks = {}, {}
  for _, ms in ipairs(list) do
    for _, c in ipairs(pieces(ms)) do
      c.tall = (c.y1 - c.y0) > 4
      all[#all + 1] = c
      if c.tall and tostring(ms.tex):find("^chip_wood_a") then trunks[#trunks + 1] = c end
    end
  end
  local par = {}
  for i = 1, #trunks do par[i] = i end
  local function f(i)
    while par[i] ~= i do par[i] = par[par[i]]; i = par[i] end
    return i
  end
  local P = B.TRUNK_PAD
  for i = 1, #trunks do
    local a = trunks[i]
    for j = i + 1, #trunks do
      local b = trunks[j]
      if a.x0 - P <= b.x1 and b.x0 - P <= a.x1 and a.z0 - P <= b.z1 and b.z0 - P <= a.z1
        and a.y0 - P <= b.y1 and b.y0 - P <= a.y1 then
        par[f(j)] = f(i)
      end
    end
  end
  local trees, byRoot = {}, {}
  for i, c in ipairs(trunks) do
    local r = f(i)
    local t = byRoot[r]
    if not t then
      t = { x0 = 1e9, x1 = -1e9, z0 = 1e9, z1 = -1e9, by = 1e9, top = -1e9 }
      byRoot[r] = t; trees[#trees + 1] = t
    end
    t.x0, t.x1 = math.min(t.x0, c.x0), math.max(t.x1, c.x1)
    t.z0, t.z1 = math.min(t.z0, c.z0), math.max(t.z1, c.z1)
    if c.y0 < t.by then t.by, t.px, t.pz = c.y0, (c.x0 + c.x1) / 2, (c.z0 + c.z1) / 2 end
    c.tree = t
  end
  local bins, crowns = {}, {}
  for _, c in ipairs(all) do
    if not c.tree and c.tall then
      local cx, cz = (c.x0 + c.x1) / 2, (c.z0 + c.z1) / 2
      local best, bd = nil, B.LEAF_REACH
      for _, t in ipairs(trees) do
        local dx = math.max(t.x0 - cx, 0, cx - t.x1)
        local dz = math.max(t.z0 - cz, 0, cz - t.z1)
        local d = math.sqrt(dx * dx + dz * dz)
        if d < bd then best, bd = t, d end
      end
      c.tree = best
      if not best and c.y0 > 15 then
        local k = math.floor(cx / B.CROWN_BIN) .. "," .. math.floor(cz / B.CROWN_BIN)
        local b = bins[k]
        if not b then b = { n = 0, sx = 0, sz = 0, y0 = 1e9, top = -1e9 }; bins[k] = b; crowns[#crowns + 1] = b end
        b.n, b.sx, b.sz = b.n + 1, b.sx + cx, b.sz + cz
        b.y0, b.top = math.min(b.y0, c.y0), math.max(b.top, c.y1)
      end
    end
    if c.tree then c.tree.top = math.max(c.tree.top, c.y1) end
  end
  -- the backs: each tall piece mirrored across its plane (winding flipped)
  local out = {}
  for _, ms in ipairs(list) do
    local v, idx = {}, {}
    for k = 1, #ms.v do v[k] = ms.v[k] end
    local src = ms.idx or {}
    for k = 1, #src do idx[k] = src[k] end
    local remap = {}
    for _, c in ipairs(all) do
      if c.ms == ms and c.tall then
        local zp = c.tree and c.tree.pz or c.z0
        for _, i in ipairs(c.verts) do
          local o = (i - 1) * 9
          for k = 1, 9 do v[#v + 1] = ms.v[o + k] end
          v[#v - 6] = 2 * zp - ms.v[o + 3]
          remap[i] = #v / 9
        end
      end
    end
    for t = 1, #src - 2, 3 do
      local a, b, c = remap[src[t]], remap[src[t + 1]], remap[src[t + 2]]
      if a and b and c then idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = a, c, b end
    end
    local copy = {}
    for k, val in pairs(ms) do copy[k] = val end
    copy.v, copy.idx = v, idx
    out[#out + 1] = copy
  end
  -- the spots, in world units
  local spots = {}
  local function add(x, y, z, top, onGround)
    local wx = m[1] * x + m[2] * y + m[3] * z + m[4]
    local wy = m[5] * x + m[6] * y + m[7] * z + m[8]
    local wz = m[9] * x + m[10] * y + m[11] * z + m[12]
    local wt = m[5] * x + m[6] * top + m[7] * z + m[8]
    if onGround then wy = (ground and ground(wx, wz)) or (wy - 40) end
    local h = math.sin(wx * 12.9898 + wz * 78.233) * 43758.5453
    spots[#spots + 1] = { wx, wy, wz, (h - math.floor(h)) * math.pi * 2, math.max(30, wt - wy) }
  end
  for _, t in ipairs(trees) do add(t.px, t.by, t.pz, t.top) end
  for _, b in ipairs(crowns) do add(b.sx / b.n, b.y0, b.sz / b.n, b.top, true) end
  return out, spots
end

-- ------------------------------------------------------------ single trees
-- (2026-11-28, user test: "just trunks everywhere") Set 229's node "tree"
-- is the TRUNK mesh only (chip_wood_a, every trunk of the stand in one
-- mesh); the crowns are ~40 separate chip_wood_b meshes (polySurface*),
-- already in place in the bind pose. B.singles cuts the stand into single
-- trees: trunk parts that touch = one tree; each crown piece (y top above
-- 20, inside the stand's x range) joins the nearest trunk box. Each tree
-- becomes its own piece (base centre at 0, ground y 0) for
-- BattleView.buildPiece: { items, height }.
B.STAND_X0 = 280             -- set 229: the tree stand is x >= this
B.CROWN_REACH = 90

function B.singles(piece)
  local trunkMs, leafMs = {}, {}
  for _, ms in ipairs(piece.meshes or {}) do
    local x0, y1 = 1e9, -1e9
    for j = 0, #ms.v / 9 - 1 do
      local o = j * 9
      if ms.v[o + 1] < x0 then x0 = ms.v[o + 1] end
      if ms.v[o + 2] > y1 then y1 = ms.v[o + 2] end
    end
    if x0 >= B.STAND_X0 and y1 > 20 then
      if ms.tex == "chip_wood_a" then trunkMs[#trunkMs + 1] = ms
      elseif ms.tex == "chip_wood_b" then leafMs[#leafMs + 1] = ms end
    end
  end
  -- trunks -> trees
  local parts = {}
  for _, ms in ipairs(trunkMs) do
    for _, c in ipairs(pieces(ms)) do parts[#parts + 1] = c end
  end
  local par = {}
  for i = 1, #parts do par[i] = i end
  local function f(i)
    while par[i] ~= i do par[i] = par[par[i]]; i = par[i] end
    return i
  end
  local P = B.TRUNK_PAD
  for i = 1, #parts do
    local a = parts[i]
    for j = i + 1, #parts do
      local b = parts[j]
      if a.x0 - P <= b.x1 and b.x0 - P <= a.x1 and a.z0 - P <= b.z1 and b.z0 - P <= a.z1
        and a.y0 - P <= b.y1 and b.y0 - P <= a.y1 then
        par[f(j)] = f(i)
      end
    end
  end
  local trees, byRoot = {}, {}
  for i, c in ipairs(parts) do
    local r = f(i)
    local t = byRoot[r]
    if not t then
      t = { x0 = 1e9, x1 = -1e9, z0 = 1e9, z1 = -1e9, by = 1e9, top = -1e9, comps = {} }
      byRoot[r] = t; trees[#trees + 1] = t
    end
    t.x0, t.x1 = math.min(t.x0, c.x0), math.max(t.x1, c.x1)
    t.z0, t.z1 = math.min(t.z0, c.z0), math.max(t.z1, c.z1)
    t.top = math.max(t.top, c.y1)
    if c.y0 < t.by then t.by, t.px, t.pz = c.y0, (c.x0 + c.x1) / 2, (c.z0 + c.z1) / 2 end
    t.comps[#t.comps + 1] = c
  end
  -- crowns -> nearest trunk
  for _, ms in ipairs(leafMs) do
    for _, c in ipairs(pieces(ms)) do
      local cx, cz = (c.x0 + c.x1) / 2, (c.z0 + c.z1) / 2
      local best, bd = nil, B.CROWN_REACH
      for _, t in ipairs(trees) do
        local dx = math.max(t.x0 - cx, 0, cx - t.x1)
        local dz = math.max(t.z0 - cz, 0, cz - t.z1)
        local d = math.sqrt(dx * dx + dz * dz)
        if d < bd then best, bd = t, d end
      end
      if best then
        best.comps[#best.comps + 1] = c
        best.top = math.max(best.top, c.y1)
      end
    end
  end
  -- each tree as its own piece
  local out = {}
  for _, t in ipairs(trees) do
    local byMs, order = {}, {}
    for _, c in ipairs(t.comps) do
      local e = byMs[c.ms]
      if not e then e = {}; byMs[c.ms] = e; order[#order + 1] = c.ms end
      e[#e + 1] = c
    end
    local meshes = {}
    for _, ms in ipairs(order) do
      local keep = {}
      for _, c in ipairs(byMs[ms]) do for _, i in ipairs(c.verts) do keep[i] = true end end
      local remap, v = {}, {}
      for i = 1, #ms.v / 9 do
        if keep[i] then
          local o = (i - 1) * 9
          for k = 1, 9 do v[#v + 1] = ms.v[o + k] end
          v[#v - 8] = v[#v - 8] - t.px
          v[#v - 7] = v[#v - 7] - t.by
          v[#v - 6] = v[#v - 6] - t.pz
          remap[i] = #v / 9
        end
      end
      local idx, src = {}, ms.idx or {}
      for k = 1, #src - 2, 3 do
        local a, b, c = remap[src[k]], remap[src[k + 1]], remap[src[k + 2]]
        if a and b and c then idx[#idx + 1], idx[#idx + 2], idx[#idx + 3] = a, b, c end
      end
      if #idx >= 3 then
        local copy = {}
        for k, val in pairs(ms) do copy[k] = val end
        copy.v, copy.idx, copy.uv1 = v, idx, nil
        meshes[#meshes + 1] = copy
      end
    end
    -- a real tree: a trunk with some crown
    if #meshes >= 2 and t.top - t.by > 40 then
      local p = {}
      for k, val in pairs(piece) do p[k] = val end
      p.meshes = meshes
      out[#out + 1] = { piece = p, height = t.top - t.by }
    end
  end
  return out
end

-- ------------------------------------------------------------ resources

local function scene(host)
  if host.backdropScene == nil then
    local ok, Scene = pcall(require, "oras.demo.Scene")
    host.backdropScene = ok and Scene.new(host) or false
    if host.backdropScene then
      local sc = host.backdropScene
      host.backdropKeys = {
        sky = select(1, sc:loadMember(B.SKY)),
        set = select(1, sc:loadMember(B.SET)),
      }
    end
  end
  return host.backdropScene or nil
end

-- the clump: the set's node "tree" meshes, centred on their footprint,
-- its base at y 0, and the scale that fits it to one cell
local function clump(host)
  if host.backdropClump ~= nil then return host.backdropClump or nil end
  local sc = scene(host)
  local key = sc and host.backdropKeys.set
  local list = key and sc.sets[key]
  if not list then return nil end
  local items = {}
  local x0, y0, z0, x1, z1 = 1e9, 1e9, 1e9, -1e9, -1e9
  local y1 = -1e9
  for _, it in ipairs(list) do
    local names = it.model and it.model.nodeNames
    local node = names and it.src and names[it.src.nodeIndex]
    if node == B.CLUMP_NODE then
      items[#items + 1] = it
      for i = 1, it.mesh:getVertexCount() do
        local x, y, z = it.mesh:getVertex(i)
        if x < x0 then x0 = x end
        if x > x1 then x1 = x end
        if y < y0 then y0 = y end
        if y > y1 then y1 = y end
        if z < z0 then z0 = z end
        if z > z1 then z1 = z end
      end
    end
  end
  if #items == 0 then host.backdropClump = false; return nil end
  local span = math.max(x1 - x0, z1 - z0, 1)
  host.backdropClump = {
    items = items, key = key,
    centre = { (x0 + x1) / 2, y0, (z0 + z1) / 2 },
    scale = B.CELL * B.CLUMP_FILL / span,
    height = math.max(1, y1 - y0),
  }
  return host.backdropClump
end

-- 1ST / 3RD person outdoors with the clump loaded: the top-view trees go.
-- OFF (user, 2026-11-27): the clumps came out badly placed; for now the
-- game's own trees show in every camera mode so they can be judged as they
-- are. B.CLUMPS = true brings the clumps (and the hiding) back.
B.CLUMPS = true   -- back ON 2026-11-28 (user): one clump per ORBIT TREE now
                  -- (B.trees: trunk groups + crown-only bins), sized to it
-- set 229 cut into single trees, built once (B.singles)
local function singleTrees(host)
  if host.backdropSingles ~= nil then return host.backdropSingles or nil end
  host.backdropSingles = false
  local sc = scene(host)
  local key = sc and host.backdropKeys.set
  local piece = key and sc.raw and sc.raw[key]
  if not piece then return nil end
  local View = require("oras.battle.BattleView")
  local out = {}
  for _, t in ipairs(B.singles(piece)) do
    local ok, items = pcall(View.buildPiece, t.piece)
    if ok and items and #items > 0 then out[#out + 1] = { items = items, height = t.height } end
  end
  if #out > 0 then host.backdropSingles = out end
  return host.backdropSingles or nil
end

function B.treesHere(host)
  return B.CLUMPS and B.active(host) and singleTrees(host) ~= nil and (host.treeSpots or {})[1] ~= nil
end

-- ------------------------------------------------------------ drawing

-- the sky dome round the eye, drawn with no depth so the world covers it
function B.drawSky(host, vp, eye, py)
  if not B.active(host) then return end
  local sc = scene(host)
  local key = sc and host.backdropKeys.sky
  local list = key and sc.sets[key]
  if not list then return end
  local g = love.graphics
  local View = require("oras.battle.BattleView")
  sc:useView(vp)
  local sh = sc.shader
  if not sh then return end
  local m = Mat4.mul(Mat4.translate(eye[1], (py or 0) + B.SKY_LIFT, eye[3]), Mat4.rotateY(math.rad(B.SKY_YAW)))
  g.setShader(sh)
  sh:send("vp", "row", vp)
  g.setDepthMode("always", false)
  for pass = 1, 3 do View.drawPiece(sh, list, m, pass, love.timer.getTime()) end
  g.setDepthMode("lequal", true)
  g.setBlendMode("alpha", "alphamultiply")
  g.setShader()
end

-- FAR FOREST BAND (2026-11-28, user: the jump-out shot's background image,
-- placed like the game's own far views). Set 229 mesh 52 (texture
-- btl_sG_kusa_ki2b 256 x 128, material Comb23 "tree_BG") = 2:1 forest
-- panels. The game's own far views are map meshes standing just past a
-- cell's outer edge (r104_enkei01: a wall at z -531 = 171 past the north
-- edge, 0..113 high, the cell's full width; r103_enkei01 30 past, 24..84;
-- r102_enkei01 on Route 102's corner). B.borderWalls does the same with the
-- jump-out panels along every outer cell side of an outdoor matrix (no
-- loaded neighbour), except cells with their own far view (enkei) or sea
-- (Runtime marks them); drawn in 1ST / 3RD person as world geometry.
B.RING = true
B.RING_TEX = "btl_sG_kusa_ki2b"
B.WALL_OUT = 150             -- past the cell side
B.WALL_H = 113               -- r104_enkei01's height
B.WALL_SINK = 6              -- foot below the edge tile's ground

-- the panel quads in world units: { v, idx } in the field's vertex format
function B.borderWalls(mat, T, skip)
  local v, idx = {}, {}
  if (mat.width or 1) * (mat.height or 1) <= 1 then return nil end
  local W, Hc = mat.width, mat.height
  local function has(cx, cy)
    return cx >= 0 and cy >= 0 and cx < W and cy < Hc and mat.cells[cy * W + cx + 1] and true or false
  end
  local C, N = T.CELL, T.CELL_TILES
  local H = B.WALL_H
  local PW = 2 * H
  local count = math.max(1, math.floor(C / PW + 0.5))
  for cy = 0, Hc - 1 do
    for cx = 0, W - 1 do
      local ci = cy * W + cx + 1
      if has(cx, cy) and not (skip and skip[ci]) then
        for _, sd in ipairs({ { 0, 1 }, { 0, -1 }, { 1, 0 }, { -1, 0 } }) do
          local nx, nz = sd[1], sd[2]
          if not has(cx + nx, cy + nz) then
            local mx, mz = (cx + 0.5) * C, (cy + 0.5) * C
            -- the side's line, out past it; tangent (-nz, nx)
            local bx, bz = mx + nx * (C / 2 + B.WALL_OUT), mz + nz * (C / 2 + B.WALL_OUT)
            -- a little longer than the side so neighbours' walls close up
            local half = C / 2 + B.WALL_OUT
            local seg = 2 * half / count
            for k = 0, count - 1 do
              local t0, t1 = -half + k * seg, -half + (k + 1) * seg
              local x0, z0 = bx - nz * t0, bz + nx * t0
              local x1, z1 = bx - nz * t1, bz + nx * t1
              local tm = (t0 + t1) / 2
              local gx = math.floor((mx + nx * (C / 2 - T.TILE / 2) - nz * tm) / T.TILE)
              local gz = math.floor((mz + nz * (C / 2 - T.TILE / 2) + nx * tm) / T.TILE)
              gx = math.max(cx * N, math.min(cx * N + N - 1, gx))
              gz = math.max(cy * N, math.min(cy * N + N - 1, gz))
              local y = (T.height(mat, gx, gz) or 0) - B.WALL_SINK
              local b = #v / 9
              for _, q in ipairs({ { x0, y + H, z0, 0, 0 }, { x1, y + H, z1, 1, 0 }, { x1, y, z1, 1, 1 }, { x0, y, z0, 0, 1 } }) do
                for kk = 1, 5 do v[#v + 1] = q[kk] end
                for _ = 1, 4 do v[#v + 1] = 1 end
              end
              for _, kk in ipairs({ 1, 2, 3, 1, 3, 4 }) do idx[#idx + 1] = b + kk end
            end
          end
        end
      end
    end
  end
  if #idx == 0 then return nil end
  return { v = v, idx = idx }
end

-- the walls as draw items (the jump-out panel's material), built once per map
function B.border(host)
  local walls = host.borderWalls
  if not walls then return nil end
  if host.backdropBorder and host.backdropBorder.walls == walls then return host.backdropBorder.items end
  host.backdropBorder = { walls = walls }
  local sc = scene(host)
  local key = sc and host.backdropKeys.set
  local piece = key and sc.raw and sc.raw[key]
  local src
  for _, ms in ipairs(piece and piece.meshes or {}) do
    if ms.tex == B.RING_TEX then src = ms; break end
  end
  if not src then return nil end
  local copy = {}
  for k, val in pairs(src) do copy[k] = val end
  copy.v, copy.idx, copy.uv1, copy.anim, copy.uvt = walls.v, walls.idx, nil, nil, nil
  copy.wrapU, copy.wrapV, copy.cutout = 0, 0, 0.3
  local p = {}
  for k, val in pairs(piece) do p[k] = val end
  p.meshes = { copy }
  local ok, items = pcall(require("oras.battle.BattleView").buildPiece, p)
  host.backdropBorder.items = ok and items and #items > 0 and items or nil
  return host.backdropBorder.items
end

function B.drawBorder(host, vp)
  if not (B.RING and B.active(host)) then return end
  local items = B.border(host)
  if not items then return end
  local sc = scene(host)
  sc:useView(vp)
  sc:models({ { nil, Mat4.translate(0, 0, 0), items, love.timer.getTime() } })
end


-- a clump on every tree spot near the eye
-- a single jump-out tree on every orbit tree spot near the eye, sized to
-- the orbit tree's height. The cutscene's trees are cards made for one
-- camera (facing -x), so each is drawn twice, crossed at 90 degrees.
function B.drawTrees(host, vp, eye)
  if not B.treesHere(host) then return end
  local trees = singleTrees(host)
  local sc = scene(host)
  local list = {}
  local d2 = B.DRAW_DIST * B.DRAW_DIST
  local t = love.timer.getTime()
  for _, p in ipairs(host.treeSpots) do
    local dx, dz = p[1] - eye[1], p[3] - eye[3]
    if dx * dx + dz * dz < d2 then
      local pick = trees[math.floor(p[4] * 1000) % #trees + 1]
      local k = (p[5] or pick.height) * B.TREE_FIT / pick.height
      for _, turn in ipairs({ 0, math.pi / 2 }) do
        local m = Mat4.mul(Mat4.translate(p[1], p[2], p[3]),
          Mat4.mul(Mat4.rotateY(p[4] + turn), Mat4.scale(k, k, k)))
        list[#list + 1] = { nil, m, pick.items, t }
      end
    end
  end
  sc:useView(vp)
  sc:models(list)
end

return B
