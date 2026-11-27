-- ORAS PORT: which music plays -- picks a stream label each frame from
-- where the game is (boot stage, battle, field zone) and hands it to
-- oras/audio/Music.lua.
--
-- WHAT IS FROM THE GAME: the streams and their names (sound/sango_sound.bcsar
-- STRG: STRM_BGM_TITLE_01 -> bgm_sg_title_01 ...; oras/audio/Bcsar.lua).
-- WHAT IS NOT (yet): the game's own choice. Zone headers carry no sound id
-- (no 0x01xxxxxx word; header word 2's low half -- Littleroot 5, Oldale 6,
-- Routes 101-103 11 -- groups zones but does not follow the music), the
-- AMX scripts push none, the demo scripts (a/1/6/2) none, and the CRO
-- modules build their ids in code (no literals). So the tables below are a
-- STOPGAP keyed by the game's own track names: the title, Birch's intro,
-- battles, and the place names of the opening area. Unknown places keep
-- the music that is playing.

local Music = require("oras.audio.Music")

local G = {}

-- boot stages (oras/demo/Boot.lua) -> label (nil = leave as is)
-- bgm_sg_title_01 (45.4 s, no loop) is the OPENING's music: it starts with
-- the launch logos (demo 0 runs 43 s). The movie (m/ay.moflex, 16 s) has
-- its own soundtrack. The PRESS START screen is bgm_sg_pokemon_theme:
-- 101.9 s, the length of the title's front demo (logo_in 216 frames +
-- title_loop to 3029 = 101 s at 30 fps); the file has no loop flag, so it
-- is looped whole (G.LOOP)
G.STAGES = {
  opening = "bgm_sg_title_01", movie = "bgm_xy_silence",
  title = "bgm_sg_pokemon_theme", menu = "bgm_sg_pokemon_theme",
  birch = "bgm_sg_starting", truck = "bgm_sg_starting", pick = "bgm_sg_starting",
  that = "bgm_sg_starting", name = "bgm_sg_starting", confirmName = "bgm_sg_starting",
  doors = "bgm_sg_starting", arrive = "bgm_sg_starting2",
}

-- field place names (game text bank 90, zone header word 14 bits 0-8)
G.PLACES = {
  [170] = "bgm_sg_t_01",      -- Littleroot Town
  [172] = "bgm_sg_t_02",      -- Oldale Town
  [204] = "bgm_sg_r_a",       -- Route 101
  [206] = "bgm_sg_r_a",       -- Route 102
}

-- streams without a loop flag that loop whole anyway
G.LOOP = { bgm_sg_pokemon_theme = true }

G.WILD = "bgm_sg_vs_norapoke_sg"
G.TRAINER = "bgm_sg_vs_trainer_sg"

function G.want(host)
  if host.boot then
    return G.STAGES[host.boot.stage]
  end
  local bv = host.battleView
  if bv then
    local b = bv.battle or bv.b
    return (b and b.trainer) and G.TRAINER or G.WILD
  end
  local f = host.field
  if f and f.zone and f.data and f.data.zones then
    local z = f.data.zones[f.zone]
    return z and G.PLACES[z.place]
  end
  return nil
end

function G.update(host, dt)
  if not host.rom then return end
  local want = G.want(host)
  if want and want ~= Music.current() then
    local ok = Music.play(host.rom, want, { loop = G.LOOP[want] })
    if not ok then host.musicError = Music.lastError end
  end
  Music.update(dt)
end

return G
