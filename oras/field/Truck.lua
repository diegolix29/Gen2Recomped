-- THE MOVING TRUCK AT LITTLEROOT (a new game's first field scene, zone 6
-- scene event 1 -> shared event 9880 while story work 0x4082 = 0).
--
-- The game shows the cutscene sets of the intro in the field: the player
-- wakes inside the truck (a/1/5/2 #222 ad10_truck_in: floor, walls, boxes,
-- shelves, the plant, the Azurill doll -- the user's real-game screenshot
-- matches it piece for piece) with the back open to the east, steps out,
-- and the truck (#223 ad10_truck_out) stands in the street by the house.
-- Event 9880 puts the player at world (1809, 3123) = tile (100, 173)
-- through native 0473BE4E (three calls: z, ?, x; oras/script/Events.lua
-- "placePlayer"), then Mom walks over.
--
-- What is not from the game's data (no field placement for the truck was
-- found: no truck model in a/0/2/1, none in the zone's lists; the event's
-- other unnamed natives 59008363 / BA4B3CDD / DF9BB8BC / E5A627ED are its
-- likely loaders): where the truck stands and how big each set is drawn --
-- sized to the screenshot (inside: 2.3 player heights wide) and the back
-- of the outside lined up with the inside's open end, the player at the
-- inside's west third.
--
--   Truck.draw(host, vp)   -- inside the field's 3D pass (Runtime:_drawWorld)

local T = {}
T.ZONE = 6
T.WORK = 0x4082                  -- the arrival scene ran (Mom's welcome)
T.INSIDE, T.OUTSIDE = 222, 223   -- a/1/5/2
T.YAW = -math.pi / 2             -- the sets' back (-z) to the east (+x)
T.SCALE_IN, T.SCALE_OUT = 0.13, 0.44
T.CENTER = { 1833, 3123 }        -- world x, z of the inside set's middle
T.OUT_CENTER = { 1845, 3123 }
-- the inside set's pieces left out: the backdrop plane behind the doors and
-- the two doors (open in the field)
T.SKIP_NODES = { doorL = true, doorR = true }
T.SKIP_TEX_ON_MAIN = "ad10_truck01_door"

-- the inside's open end, world x (inside = west of it)
function T.doorX()
  return T.CENTER[1] + 576 * T.SCALE_IN
end

function T.active(host)
  local f = host.field
  local ev = f and f.events
  if not (f and ev and f.zone == T.ZONE) then return false end
  return (ev.works and ev.works[T.WORK] or 0) == 0
end

local function scene(host)
  if host.truckScene == nil then
    local ok, Scene = pcall(require, "oras.demo.Scene")
    host.truckScene = ok and Scene.new(host) or false
    if host.truckScene then
      local sc = host.truckScene
      local okA, keyIn = pcall(sc.loadMember, sc, T.INSIDE)
      local okB, keyOut = pcall(sc.loadMember, sc, T.OUTSIDE)
      host.truckKeys = { inside = okA and keyIn or nil, outside = okB and keyOut or nil }
      -- drop the inside set's doors and backdrop plane
      local list = host.truckKeys.inside and sc.sets[host.truckKeys.inside]
      if list then
        local keep = {}
        for _, it in ipairs(list) do
          local node = it.model and it.src and it.model.nodeNames and it.model.nodeNames[it.src.nodeIndex]
          local skip = (node and T.SKIP_NODES[node])
            or (node == "ad10_truck_in_main" and it.texName == T.SKIP_TEX_ON_MAIN)
          if not skip then keep[#keep + 1] = it end
        end
        sc.sets[host.truckKeys.inside] = keep
      end
    end
  end
  return host.truckScene or nil
end

function T.draw(host, vp)
  if not T.active(host) then return end
  local sc = scene(host)
  if not sc then return end
  local Mat4 = require("oras.gfx.Mat4")
  local f = host.field
  local px = f:position()
  local Tr = require("oras.gfx.Terrain")
  local function at(c, s)
    local y = f:groundAt(c[1] / Tr.TILE, c[2] / Tr.TILE) or 0
    return Mat4.mul(Mat4.translate(c[1], y, c[2]), Mat4.mul(Mat4.rotateY(T.YAW), Mat4.scale(s, s, s)))
  end
  sc:useView(vp)
  local list = {}
  local keys = host.truckKeys or {}
  -- inside while the player is in it (the camera looks down into it); the
  -- truck itself once out in the street
  if px < T.doorX() and keys.inside then list[#list + 1] = { keys.inside, at(T.CENTER, T.SCALE_IN) }
  elseif keys.outside then list[#list + 1] = { keys.outside, at(T.OUT_CENTER, T.SCALE_OUT) } end
  sc:models(list)
end

return T
