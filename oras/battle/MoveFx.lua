-- ORAS MOVE EFFECTS: a move's own timeline played over the battle.
--
-- What ORAS keeps (worked out by the Terrarium mod in its lib/ORASEffects.lua
-- and lib/ORASEffectsPlayer.lua; this is the port's own code):
--   timeline   GARC a/0/3/4, member = move + 119 (oras/ctr/Sesd.lua), 30 fps
--   0x2B       spawn particle file m of GARC a/0/3/1 (oras/ctr/Cgfx.lua) on
--              the record's slot (record target field), alive start..end
--   0x2F       the slot's attach: u32 who (0 attacker / 1 target), u32 body
--              point, vec3 offset cm; a timed / later one is a flight to that
--              point (u32 after the offset: 1 linear, 2 eased)
--   0x32       placed at one body point, aimed at another (beams)
--   0x34       the slot's scale (vec3), from that frame
--   0x35       the slot turned (vec3 degrees), keyed
--   0x3A       the slot rides on the camera, f32 cm in front of the lens
--   0x0C       u32 1: the damage lands (the target's hit)
--   Layers named "_at_" play on the attacker, "_df_" on the target.
--   Body points: 0 feet, 2 mouth, 3 / 5 / 8 centre, 4 / 6 chest, 15 / 16 eye.
-- Not yet: effect models (0x3F), sprays (0x7B), sounds (0x64 / 0x5D),
-- move cameras (0x17), actor moves / tint (0x02 0x03 0x08 0x76 0x09).
--
--   local run = MoveFx.start(rom, move, host)   -- host: point(role, slot), forward()
--   MoveFx.update(run, dt) -> alive ; MoveFx.draw(run, project, W, H)

local GARC = require("oras.ctr.GARC")
local Sesd = require("oras.ctr.Sesd")
local Cgfx = require("oras.ctr.Cgfx")
local Sim = require("oras.battle.Particles")

local M = {}
M.FPS = 30
M.CAM_FOV = 37          -- the lens camera-attached slots are drawn through
M.MAX_QUAD_CM = 1500    -- stage-sized boards (built for ORAS's own camera) are left out
M.POINT_SLOT = { [0] = "origin", [2] = "mouth", [3] = "center", [4] = "chest",
  [5] = "center", [6] = "chest", [8] = "center", [15] = "eye", [16] = "eye" }
M.WRAP = { [0] = "clamp", [1] = "clampzero", [2] = "repeat", [3] = "mirroredrepeat" }

local u32, f32 = Sesd.u32, Sesd.f32

local state = setmetatable({}, { __mode = "k" })
local function archives(rom)
  local st = state[rom]
  if not st then
    st = { seq = GARC.open(rom, Sesd.GARC_PATH), fx = GARC.open(rom, Cgfx.GARC_PATH),
           moves = {}, files = {} }
    state[rom] = st
  end
  return st
end

local function roleOf(fx, target)
  for _, list in ipairs({ fx.sets or {}, fx.emitters or {} }) do
    for _, x in ipairs(list) do
      local n = tostring(x.name or "")
      if n:find("_at_", 1, true) then return "attacker" end
      if n:find("_df_", 1, true) then return "defender" end
    end
  end
  return target == 1 and "defender" or "attacker"
end

-- one move's timeline -> { frames, hit, fx = { {start, finish, slot, member,
-- role, point, off, travel, scale, aim, rot, cam} } } (cached)
function M.entry(rom, move)
  local st = archives(rom)
  if st.moves[move] ~= nil then return st.moves[move] or nil end
  st.moves[move] = false
  local member = Sesd.memberForMove(move)
  if not (member and st.seq and st.fx) then return nil end
  local ok, bytes = pcall(st.seq.member, st.seq, member)
  local seq = ok and Sesd.parse(bytes)
  if not seq then return nil end
  local recs = seq.records
  local function readAttach(q)
    return { role = u32(q.args, 1), point = u32(q.args, 5),
             off = { f32(q.args, 9), f32(q.args, 13), f32(q.args, 17) } }
  end
  local attach, list, hit = {}, {}, nil
  for i, r in ipairs(recs) do
    if r.op == 0x2F and #r.args >= 20 then attach[r.target] = readAttach(r) end
    if r.op == 0x0C and hit == nil and #r.args >= 4 and u32(r.args, 1) == 1 then hit = r.start end
    if r.op == 0x2B and #r.args >= 4 then
      local m = u32(r.args, 1)
      if m < st.fx.count then
        local item = { r.start, r.finish, r.target, m }
        for _, q in ipairs(recs) do
          if q.start > r.start + 1 then break end
          if q.op == 0x3A and q.target == r.target and q.start >= r.start and #q.args >= 4 then
            local d = f32(q.args, 1)
            if d == d and d > 0 and d < 1e4 then item.cam = d end
          end
        end
        for j = i + 1, #recs do
          local q = recs[j]
          if q.start > r.finish then break end
          if q.target == r.target then
            if q.op == 0x2B then break end
            if q.op == 0x2F and #q.args >= 20 and item.role == nil and q.start == r.start and q.finish == q.start then
              local a = readAttach(q)
              item.role, item.point, item.off = a.role, a.point, a.off
            elseif q.op == 0x2F and #q.args >= 24 then
              local a = readAttach(q)
              item.travel = item.travel or {}
              item.travel[#item.travel + 1] = { q.start - r.start, q.finish - r.start, a.role, a.point, a.off, u32(q.args, 21) }
            elseif q.op == 0x34 and #q.args >= 12 then
              item.scale = item.scale or {}
              item.scale[#item.scale + 1] = { q.start - r.start, f32(q.args, 1), f32(q.args, 5), f32(q.args, 9) }
            elseif q.op == 0x32 and #q.args >= 36 and item.role == nil and q.start == r.start then
              item.role, item.point = u32(q.args, 1), u32(q.args, 5)
              item.aim = { u32(q.args, 9), u32(q.args, 13) }
              item.off = { f32(q.args, 17), f32(q.args, 21), f32(q.args, 25) }
            elseif q.op == 0x35 and #q.args >= 12 then
              item.rot = item.rot or {}
              item.rot[#item.rot + 1] = { q.start - r.start, q.finish - r.start, f32(q.args, 1), f32(q.args, 5), f32(q.args, 9) }
            end
          end
        end
        if item.role == nil and attach[r.target] then
          local a = attach[r.target]
          item.role, item.point, item.off = a.role, a.point, a.off
        end
        list[#list + 1] = item
      end
    end
  end
  table.sort(list, function(a, b) return a[1] < b[1] end)
  local e = { frames = seq.frames, hit = hit, fx = list }
  st.moves[move] = e
  return e
end

-- one particle file with its decoded textures (cached)
function M.file(rom, member)
  local st = archives(rom)
  if st.files[member] ~= nil then return st.files[member] or nil end
  st.files[member] = false
  local ok, bytes = pcall(st.fx.member, st.fx, member)
  local fx = ok and Cgfx.parse(bytes)
  if not fx then return nil end
  fx.images = {}
  for _, t in ipairs(fx.textures) do
    local okI, img = pcall(Cgfx.texturePixels, bytes, t)
    if okI and img then
      local okG, gimg = pcall(love.graphics.newImage, img)
      if okG then gimg:setFilter("linear", "linear"); fx.images[t.name] = gimg end
    end
  end
  st.files[member] = fx
  return fx
end

-- start move `move`: host.point(role, slot) -> {x, y, z} cm on the stage,
-- host.forward(role) -> {x, 0, z} toward the other side
function M.start(rom, move, host)
  local e = M.entry(rom, move)
  if not e or #e.fx == 0 then return nil end
  local run = { rom = rom, entry = e, host = host, frame = -1, acc = 0, next = 1, live = {}, seed = move * 977 }
  run.hit = e.hit
  return run
end

local function spawn(run, rec)
  local fx = M.file(run.rom, rec[4])
  if not fx then return end
  local role = (rec.role == 0 and "attacker") or (rec.role == 1 and "defender") or roleOf(fx, rec[3])
  local slot = rec.cam and "camera" or (M.POINT_SLOT[rec.point or -1] or (role == "attacker" and "mouth" or "center"))
  run.live[#run.live + 1] = {
    fx = fx, role = role, slot = slot, cam = rec.cam,
    sim = Sim.new(fx, { seed = run.seed + rec[4] }),
    stopAt = math.max(1, rec[2] - rec[1] + 1), age = 0,
    scales = rec.scale, off = rec.off, travel = rec.travel, aim = rec.aim, rots = rec.rot,
  }
end

local function step(run)
  run.frame = run.frame + 1
  local list = run.entry.fx
  while run.next <= #list and list[run.next][1] <= run.frame do
    spawn(run, list[run.next])
    run.next = run.next + 1
  end
  for i = #run.live, 1, -1 do
    local l = run.live[i]
    Sim.step(l.sim)
    l.age = l.age + 1
    for _, sc in ipairs(l.scales or {}) do
      if sc[1] <= l.age then l.sx, l.sy, l.sz = sc[2], sc[3], sc[4] end
    end
    if l.age >= l.stopAt then Sim.stopEmitting(l.sim) end
    if Sim.done(l.sim) or l.age > 600 then table.remove(run.live, i) end
  end
  return run.next <= #list or #run.live > 0
end

-- advance by dt seconds; false once the move is over
function M.update(run, dt)
  run.acc = run.acc + math.min(0.25, dt) * M.FPS
  local alive = true
  while run.acc >= 1 and alive do
    run.acc = run.acc - 1
    local ok, more = pcall(step, run)
    alive = ok and more
  end
  return alive
end

-- has the move reached its damage cue (or ended)?
function M.landed(run) return not run.hit or run.frame >= run.hit end

-- ------------------------------------------------------------------ drawing

local function rotate(rx, ry, rz, x, y, z)
  local cx, sx = math.cos(rx), math.sin(rx)
  y, z = y * cx - z * sx, y * sx + z * cx
  local cy, sy = math.cos(ry), math.sin(ry)
  x, z = x * cy + z * sy, -x * sy + z * cy
  local cz, sz = math.cos(rz), math.sin(rz)
  x, y = x * cz - y * sz, x * sz + y * cz
  return x, y, z
end

local function roleName(r) return r == 0 and "attacker" or (r == 1 and "defender" or nil) end

local function slotTurn(run, l)
  if not l.rots then return nil end
  local age = l.age + run.acc
  local x, y, z = 0, 0, 0
  for _, k in ipairs(l.rots) do
    if age < k[1] then break end
    local span = k[2] - k[1]
    if span <= 0 or age >= k[2] then x, y, z = k[3], k[4], k[5]
    else
      local u = (age - k[1]) / span
      x, y, z = x + (k[3] - x) * u, y + (k[4] - y) * u, z + (k[5] - z) * u
    end
  end
  if x ~= 0 or y ~= 0 or z ~= 0 then return math.rad(x), math.rad(y), math.rad(z) end
end

-- effect space (cm; X right, Y up, Z toward the other side) -> stage cm
local function placement(run, l)
  local host = run.host
  local anchor = host.point(l.role, l.slot)
  if not anchor then return nil end
  local fwd = host.forward(l.role)
  local fx_, fz_ = fwd[1], fwd[3]
  local rx_, rz_ = fz_, -fx_
  local function withOffset(p, off)
    if not off then return p[1], p[2], p[3] end
    local ox, oy, oz = off[1] or 0, off[2] or 0, off[3] or 0
    return p[1] + rx_ * ox + fx_ * oz, p[2] + oy, p[3] + rz_ * ox + fz_ * oz
  end
  local ax, ay, az = withOffset(anchor, l.off)
  if l.travel then
    local age = l.age + run.acc
    for _, tr in ipairs(l.travel) do
      if age < tr[1] then break end
      local dest = host.point(roleName(tr[3]) or l.role, M.POINT_SLOT[tr[4] or -1] or "center")
      if dest then
        local bx, by, bz = withOffset(dest, tr[5])
        local u = math.max(0, math.min(1, (age - tr[1]) / math.max(1e-3, tr[2] - tr[1])))
        if tr[6] == 2 then u = u * u * (3 - 2 * u) end
        ax, ay, az = ax + (bx - ax) * u, ay + (by - ay) * u, az + (bz - az) * u
      end
    end
  end
  local Rx, Ry, Rz, Ux, Uy, Uz, Fx, Fy, Fz = rx_, 0, rz_, 0, 1, 0, fx_, 0, fz_
  local aimed = false
  if l.aim then
    local dest = host.point(roleName(l.aim[1]) or l.role, M.POINT_SLOT[l.aim[2] or -1] or "center")
    if dest then
      local dx, dy, dz = dest[1] - ax, dest[2] - ay, dest[3] - az
      local dl = math.sqrt(dx * dx + dy * dy + dz * dz)
      if dl > 1e-6 then
        aimed = true
        Fx, Fy, Fz = dx / dl, dy / dl, dz / dl
        local hl = math.sqrt(Fx * Fx + Fz * Fz)
        if hl > 1e-6 then
          Rx, Ry, Rz = Fz / hl, 0, -Fx / hl
          Ux, Uy, Uz = Fy * Rz - Fz * Ry, Fz * Rx - Fx * Rz, Fx * Ry - Fy * Rx
        end
      end
    end
  end
  local qx, qy, qz
  if not aimed then qx, qy, qz = slotTurn(run, l) end
  return function(x, y, z)
    if qx then x, y, z = rotate(qx, qy, qz, x, y, z) end
    return ax + Rx * x + Ux * y + Fx * z, ay + Ry * x + Uy * y + Fy * z, az + Rz * x + Uz * y + Fz * z
  end
end

local quad
local verts = { {}, {}, {}, {} }
local function setBlend(g, blend)
  if blend == "add" then g.setBlendMode("add", "alphamultiply")
  elseif blend == "multiply" then g.setBlendMode("multiply", "premultiplied")
  else g.setBlendMode("alpha", "alphamultiply") end
end

-- draw the live particles as screen quads over the 3D frame; project(x, y,
-- z) -> screen x, y (nil behind the camera)
function M.draw(run, project, W, H)
  local g = love.graphics
  if quad == nil then
    local ok, m = pcall(g.newMesh, 4, "fan", "stream")
    quad = ok and m or false
  end
  if not quad then return end
  g.push("all")
  g.setShader()
  g.setDepthMode()
  for _, l in ipairs(run.live) do
    local toWorld, proj = nil, project
    if l.cam then
      -- on the lens: effect space is the lens's own, l.cam cm in front
      local F = (H * 0.5) / math.tan(math.rad(M.CAM_FOV) * 0.5)
      local qx, qy, qz = slotTurn(run, l)
      toWorld = function(x, y, z)
        if qx then x, y, z = rotate(qx, qy, qz, x, y, z) end
        return x, y, z - l.cam
      end
      proj = function(x, y, z)
        local depth = -z
        if depth < 0.5 then return nil end
        return W * 0.5 + x * F / depth, H * 0.5 - y * F / depth
      end
    else
      toWorld = placement(run, l)
    end
    if toWorld then M.drawLive(g, l, toWorld, proj) end
  end
  g.pop()
end

-- one live particle file's quads through toWorld (effect space -> world)
-- and proj (world -> screen); also the demos' particles (oras/demo/Player)
function M.drawLive(g, l, toWorld, proj)
  if quad == nil then
    local ok, m = pcall(g.newMesh, 4, "fan", "stream")
    quad = ok and m or false
  end
  if not quad then return end
  do
    do
      local ksx, ksy, ksz = l.sx or 1, l.sy or 1, l.sz or 1
      for _, q in ipairs(Sim.quads(l.sim)) do
        local img = q.texture and l.fx.images[q.texture]
        local big = not l.cam and math.max(q.w, q.h) * math.max(ksx, ksy, ksz) > (l.maxQuad or M.MAX_QUAD_CM)
        if img and q.a > 0.004 and not big then
          local rw, rh = q.w, q.h
          local qxp, qyp, qzp = q.x * ksx, q.y * ksy, q.z * ksz
          local w, h = q.w * ksx, q.h * ksy
          local wx, wy, wz = toWorld(qxp, qyp, qzp)
          local cx, cy = proj(wx, wy, wz)
          local p
          if cx then
            local px, py = q.pivot and q.pivot[1] or 0, q.pivot and q.pivot[2] or 0
            if q.orient == "oriented" then
              local r = q.rot
              local ux, uy, uz = rotate(r[1], r[2], r[3], rw * 0.5, 0, 0)
              local vx, vy, vz = rotate(r[1], r[2], r[3], 0, rh * 0.5, 0)
              ux, uy, uz, vx, vy, vz = ux * ksx, uy * ksy, uz * ksz, vx * ksx, vy * ksy, vz * ksz
              local ox, oy, oz = qxp - px * ux - py * vx, qyp - px * uy - py * vy, qzp - px * uz - py * vz
              local corners = {
                { ox - ux - vx, oy - uy - vy, oz - uz - vz, 0, 1 }, { ox + ux - vx, oy + uy - vy, oz + uz - vz, 1, 1 },
                { ox + ux + vx, oy + uy + vy, oz + uz + vz, 1, 0 }, { ox - ux + vx, oy - uy + vy, oz - uz + vz, 0, 0 },
              }
              p = {}
              for i, c in ipairs(corners) do
                local sx, sy = proj(toWorld(c[1], c[2], c[3]))
                if not sx then p = nil; break end
                p[i] = { sx, sy, c[4], c[5] }
              end
            else
              -- screen-facing: pixels per cm from a vertical step
              local ux, uy = proj(wx, wy + 1, wz)
              if ux then
                local upx, upy = ux - cx, uy - cy
                local ppu = math.sqrt(upx * upx + upy * upy)
                if ppu > 1e-6 then
                  local ex, ey, rx, ry
                  local vlen = math.sqrt(q.vx * q.vx + q.vy * q.vy + q.vz * q.vz)
                  if q.orient == "upright" and vlen > 1e-4 then
                    local tx, ty = proj(toWorld(qxp + q.vx / vlen, qyp + q.vy / vlen, qzp + q.vz / vlen))
                    local dx, dy = (tx or cx) - cx, (ty or cy) - cy
                    local dl = math.sqrt(dx * dx + dy * dy)
                    if dl > 1e-6 then ex, ey = dx / dl, dy / dl else ex, ey = upx / ppu, upy / ppu end
                    rx, ry = -ey, ex
                  elseif q.orient == "upright" then
                    ex, ey = upx / ppu, upy / ppu
                    local a = q.axis
                    if a and (math.abs(a[1]) > 1e-3 or math.abs(a[3]) > 1e-3) then
                      local tx, ty = proj(toWorld(qxp + a[1], qyp + a[2], qzp + a[3]))
                      local dx, dy = (tx or cx) - cx, (ty or cy) - cy
                      local dl = math.sqrt(dx * dx + dy * dy)
                      if dl > 1e-6 then ex, ey = dx / dl, dy / dl end
                    end
                    rx, ry = -ey, ex
                  else
                    local c, s = math.cos(q.rot[3]), math.sin(q.rot[3])
                    rx, ry, ex, ey = c, s, s, -c
                  end
                  local hw, hh = w * 0.5 * ppu, h * 0.5 * ppu
                  local ox, oy = cx - px * rx * hw - py * ex * hh, cy - px * ry * hw - py * ey * hh
                  p = {
                    { ox - rx * hw - ex * hh, oy - ry * hw - ey * hh, 0, 1 },
                    { ox + rx * hw - ex * hh, oy + ry * hw - ey * hh, 1, 1 },
                    { ox + rx * hw + ex * hh, oy + ry * hw + ey * hh, 1, 0 },
                    { ox - rx * hw + ex * hh, oy - ry * hw + ey * hh, 0, 0 },
                  }
                end
              end
            end
          end
          if p then
            local du, dv = q.u1 - q.u0, q.v1 - q.v0
            local mu = q.uvMap
            for i = 1, 4 do
              local v = verts[i]
              v[1], v[2] = p[i][1], p[i][2]
              local tu, tv = q.u0 + p[i][3] * du, q.v0 + p[i][4] * dv
              if mu then tu, tv = mu[1] * tu + mu[2], 1 - (mu[3] * (1 - tv) + mu[4]) end
              v[3], v[4] = tu, tv
              v[5], v[6], v[7], v[8] = q.r, q.g, q.b, q.a
            end
            pcall(img.setWrap, img, M.WRAP[q.wrapS] or "clamp", M.WRAP[q.wrapT] or "clamp")
            quad:setVertices(verts)
            quad:setTexture(img)
            setBlend(g, q.blend)
            g.draw(quad)
          end
        end
      end
    end
  end
end

return M
