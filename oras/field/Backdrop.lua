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
  }
  return host.backdropClump
end

-- 1ST / 3RD person outdoors with the clump loaded: the top-view trees go.
-- OFF (user, 2026-11-27): the clumps came out badly placed; for now the
-- game's own trees show in every camera mode so they can be judged as they
-- are. B.CLUMPS = true brings the clumps (and the hiding) back.
B.CLUMPS = false
function B.treesHere(host)
  return B.CLUMPS and B.active(host) and clump(host) ~= nil and (host.treeSpots or {})[1] ~= nil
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

-- a clump on every tree spot near the eye
function B.drawTrees(host, vp, eye)
  if not B.treesHere(host) then return end
  local c = clump(host)
  local sc = scene(host)
  local s, ce = c.scale, c.centre
  local toLocal = Mat4.mul(Mat4.scale(s, s, s), Mat4.translate(-ce[1], -ce[2], -ce[3]))
  local list = {}
  local d2 = B.DRAW_DIST * B.DRAW_DIST
  local t = love.timer.getTime()
  for _, p in ipairs(host.treeSpots) do
    local dx, dz = p[1] - eye[1], p[3] - eye[3]
    if dx * dx + dz * dz < d2 then
      local m = Mat4.mul(Mat4.translate(p[1], p[2], p[3]), Mat4.mul(Mat4.rotateY(p[4]), toLocal))
      list[#list + 1] = { c.key, m, c.items, t }
    end
  end
  sc:useView(vp)
  sc:models(list)
end

return B
