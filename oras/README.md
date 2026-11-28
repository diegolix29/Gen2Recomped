# ORAS port (Omega Ruby / Alpha Sapphire on the Gen2Recomped engine)

The first **3DS** title in this engine, done the same way as the DS games
(Platinum, HGSS, Black/White): the player supplies their own **decrypted**
dump, the importer decodes it into a private cache, and the game runs as
native Lua on LÖVE -- no emulator, nothing from the cartridge shipped.

## Approach

There are two ways to bring a 3DS game to PC natively:

| | Engine port (this folder) | Static recomp (TriAevum style) |
|---|---|---|
| How | Decode the RomFS data, reimplement the game logic in Lua; run the game's own **scripts** (AMX bytecode) through a VM / translator | Translate the ARM11 `.code` to C++ per function, HLE the 3DS OS services, replay the PICA200 command stream on Vulkan |
| Language | Lua on LÖVE, inside this repo | C++ runtime + generated C++, separate project |
| Reuses | Everything here: battle engine, save system, menus, online, mods, and the ORAS work already done (models, motions, move effects, arenas, trainers) | Nothing from this repo |
| Faithfulness | Data and scripts are the game's own; native code (battle rules, menus) is re-written to match | Bit-exact by construction |

We take the **engine port**. It is how every other game here works, and the
expensive ORAS pieces (H3D models, GF motions, move-effect timelines, arenas)
already exist in the Terrarium mod. The one place we *do* recompile is the
script layer: Gen 6 field scripts are AMX (Pawn) bytecode (confirmed by the
census: `a/0/0/7`, `a/0/2/9` and members of `a/0/8/9` carry the AMX magic),
so they can be interpreted or statically translated to Lua, the same idea as
TriAevum but for scripts instead of ARM code. `.code` is still read (it
decompresses and checks out against the ExHeader) for tables that live only
there.

## Layout

```
oras/
  Import.lua  launcher entry: identify a dump, readiness, import gate
  Extract.lua the extractor (stages added per step; today: text)
  text/
    Gen6Text.lua  text bank decoder
  data/
    Gen6Data.lua  personal, learnsets, evolutions, Megas, moves, items, trainers
    Gen6Zones.lua zones (header, people, warps, triggers, encounters), matrices
  ctr/        3DS container readers, no dependency on the mod
    Bytes.lua   little-endian helpers
    Rom.lua     NCSD / NCCH / ExHeader / ExeFS / RomFS; BLZ for .code
    GARC.lua    Game Freak archives
    LZ11.lua    member compression
  tools/
    census.lua  maps the whole cartridge -> docs/romfs-census.md
    text_probe.lua  decodes every language, counts unknown codes
    data_check.lua  pins core data to known values
  docs/
    romfs-census.md   generated, structure only (no game data)
```

`oras/ctr` is meant to become the one home of the 3DS readers; the
Terrarium mod's `lib/N3DSRom.lua`, `GARC.lua` and `LZ11.lua` are the same
code behind the mod loader and can switch to these later.

## Roadmap

Each step ends with something testable, like the DS imports did.

Current order (2026-11-25, the user's): the start of the game first --
title screen, main menu, a new game's intro (Birch, boy / girl, the name,
the truck) into Littleroot's own arrival scene -- working before anything
else; then the rest of step 8 (UI), the rest of step 7, then 9 and 10.

**Boot / title / intro** (2026-11-25, second pass, untested in game): played
from the game's own cutscene sequences. GARC `a/1/6/2` = 87 SESD demo
scripts (`oras/demo/Seq.lua`: same container as the move timelines, its own
command table, sizes solved over all 87 files); `oras/demo/Player.lua` plays
one -- CGFX cameras + camera animations (`oras/ctr/CgfxCam.lua`), set models
from `a/1/5/2`, Pokemon with their demo GF motion packs
(`Actor.addMotionPack`), the player's field model, layouts with their BCLAN
(the Game Freak logo #1119, the region's title logo #1127 / #1135), fades.
`oras/demo/Boot.lua`: opening (demo 0 / 1) -> title (demo 85 / 86 backdrop
under demo 2 / 3 logo layer; Up+B+X = the game's delete prompt) -> menu
(title_upper: CONTINUE plate + MYSTERY GIFT / POKEMON LINK / LIVE
COMPETITION, cursor_barN anims; no story = straight to the intro) -> intro
(demo 4 truck + PokeNav, demo 5 the Pokemon world, boy / girl, name entry,
demo 6 doors open, demo 7 truck into Littleroot) -> Littleroot event 9880.
Not decoded yet: skeletal / visibility animations of the sets (bind pose),
particles, lights, audio; DllSangoIntro's exact line timing (ARM code).

0. **Foundation** (done): dump reader, `.code` decompression, RomFS census.
   Your dump: Alpha Sapphire, `CTR-P-ECLA`, program `000400000011C500`.
1. **Game target + importer** (done): `omegaruby` / `alphasapphire` in
   `src/core/GameVersion.lua` (`engine = "oras"`, `console = "3ds"`,
   generation 6, identified by `programId`, no SHA-1, `importable = false`).
   `oras/Import.lua` recognises a dump from its headers (never read whole),
   and `src/import/RomImporter.lua` routes ORAS through it: readiness, the
   import gate (refused even under POKEPORT_UNLOCK), cache marker, and a
   picked / dropped `.3ds` gets "recognised, not playable yet" instead of a
   1.9 GB read. Launcher: OR / AS chips (COMING SOON) and a Nintendo 3DS
   console card in the sidebar. `isPokemon()` is false for them, so link,
   trade, Pokewalker and online lists leave them out until there is a game.
2. **Text** (done): `oras/text/Gen6Text.lua` decodes the game banks
   (`a/0/7/1`-`8`, 175 each) and story banks (`a/0/7/9`-`a/0/8/6`, 637
   each). Languages in archive order: ja-kana, ja-kanji, en, fr, it, de, es,
   ko (checked by decoding). Each line's key is `0x7C89 + 0x2983 * line`,
   rotated left 3 per character; `0x0010` opens a variable. Markup follows
   the Gen 5 port: `{VARn}` names, `{CMD 02xx slot}` numbers, a blank line
   per page break; new for Gen 6: `{GENDER slot a|b}` and
   `{PLURAL slot a|b}` (the two spellings are inline in the line). Other
   codes stay `{CMD xxxx args}` (waits, colour, article / case forms).
   `oras/Extract.lua` stage `text` writes `oras_text` (by bank) and `text`
   (flat `TEXT_G6S_bbbb_lllll` / `TEXT_G6T_...`): 812 banks, 45,447 lines
   per language. English has no unknown glyphs; fr / de / es / ko keep a few
   language-specific private-use glyphs as-is.
3. **Core data** (done): `oras/data/Gen6Data.lua` parses personal
   (`a/1/9/5`, 0x50), learnsets (`a/1/9/1`), evolutions (`a/1/9/2`, 8 x 6),
   Megas (`a/1/9/3`), egg moves (`a/1/9/0`), moves (`a/1/8/9`, one `WD`
   pack of 622 x 0x24, flags at +0x1E), items (`a/1/9/7`), trainers
   (`a/0/3/6` trdata 0x18: u16 format, u16 class, +6 battle type, +7 party
   size; `a/0/3/8` parties) and the 107 TM / HM moves (a u16 table in
   `.code`, item-id order). `oras/Extract.lua` stages species / moves /
   items / trainers / constants write `pokemon`, `oras_forms`, `moves`,
   `items`, `trainers`, `oras_constants` with Gen 5's field names, names
   and descriptions from the text banks listed in `X.BANK`.
   `oras/tools/data_check.lua` pins 28 values (Venusaur's stats, Pound,
   Thunderbolt, Potion 300, TM01 Hone Claws ... HM07 Dive, Ricky's Linoone,
   Amy & Liv's double battle); all pass on retail Omega Ruby Rev 2
   (`CTR-P-ECRA`, title `sango-1`) and on the modified Alpha Sapphire this
   was started on. Diffing the two: the hack changes Bulbasaur (45 Sp. Atk
   / Sp. Def, 3 HP EVs, no TMs), Poke / Great / Ultra Ball prices (500 /
   1000 / 1500 vs 200 / 600 / 1200), Rayquaza's catch rate (5 vs 45),
   Arceus' growth (Fast vs Slow), Pikachu (a second evolution entry),
   Charizard's / Abomasnow's Mega rows, and the gym / Champion teams
   (Roxanne, Brawly, Wattson, Winona, Liza & Tate, Steven L70 / L65);
   data_check reports retail vs modified as a note. Encounters live in the
   zone packs and move to step 4.
4. **Zones** (done): `oras/data/Gen6Zones.lua` reads the 536 zones of the
   `ZO` packs (`a/0/1/3`): header (word 2 = map matrix -- word 1 was a wrong guess the first in-game test exposed, word 14 bits 0-8 =
   place name), people (tile x / y, model, script), warps (destination zone
   / warp, fine x / y at 18 units per tile), triggers, the zone's script
   size, and wild encounters (61 slots: grass 12, tall grass 12, special 3,
   surf 5, rock smash 5, three rods 3 each, hordes 3 x 5), plus the 431 map
   matrices (`MM`, `a/0/4/0`: width x height cells naming `GR` terrain
   packs). Every record keeps its raw words. Stage `zones` writes
   `oras_zones`, `oras_encounters`, `oras_matrices`. data_check adds 8 pins
   (36 in all), passing on both dumps: every entity block adds up, Route
   101 / 102 encounters, the three people in zone 5, Route 101's 14 x 8
   matrix.
5. **World rendering** (written, awaiting the first in-game test): ORAS is
   importable. Picking / dropping a `.3ds` runs `oras/Extract.lua` into the
   version's cache and stores the dump's path (`oras/Import.lua`); Play
   boots `oras/Runtime.lua` (main.lua, like Zelda). `oras/gfx/Terrain.lua`
   bakes a zone's matrix straight from the dump: each `GR` pack = a 40 x 40
   permission grid (bit 0 solid, bits 16-23 kind: 0x0C tall grass, 0x18
   water) + a BCH whose textures live in an `AD` area pack (chosen by
   coverage: area 15 = 100% of matrix 8) + a `coll` quadtree (not read);
   cells are 720 units, tiles 18, models centred. Heights per tile = the
   highest upward triangle. `oras/field/Field.lua`: tile walking (B runs),
   cliffs, zone = nearest zone centre (header words 23 / 25), warps (doors,
   map edges, other matrices), grass encounters from the zone's table with
   Gen 6 weights, shown as a message. Spawns in Littleroot (zone 6; env
   `ORAS_ZONE` picks another). Player = a red marker; no people, scripts,
   menus or saves. 3DS formats are the port's own modules (2026-11-18):
   `oras/ctr/Bch.lua`, `H3d.lua`, `Pica.lua`, `GfMotion.lua` and
   `oras/gfx/Mat4.lua` -- the formats as the Terrarium mod decoded them; the
   port never loads anything from `bundlemods/`.
6. **Scripts** (started 2026-11-14): `oras/script/Amx.lua` parses every
   zone script (zone pack part 2): standard Pawn AMX 3.x (file / AMX version
   10, defsize 8), publics and natives named by 32-bit HASHES, code + data
   compact-encoded (flag 0x04: 7-bit groups, sign in bit 6 of the first
   byte) -- all 536 expand to exactly (hea - cod) / 4 cells. Littleroot: 2608
   code + 171 data cells, 1 public, 58 natives; cell 2 = 46 (PROC), cell 1 =
   210 (not a stock Pawn opcode: Gen 6 numbering to map). The field now shows
   every person of the matrix (blue markers), they block, and A names their
   zone / id / model / script. `oras/script/Pawn.lua` is the opcode table,
   proven by `oras/tools/script_check.lua` on all 536 zone scripts: Pawn 3.3
   numbering (PROC 46, RETN 48, CALL 49, SYSREQ_N 135) with two extra opcodes
   before the packed set (packed starts at 162: HALT_P 0 is cell 0, PUSH_P_C
   the most common opcode), jumps / calls as BYTE offsets RELATIVE to the
   instruction (every jump lands, every call on a PROC), CASETBL entries
   relative to the cell before their address (the start of each value /
   address pair) -- now all 536 scripts check fully clean. Natives: 119
   distinct indices called. People's facing word (index 7) values 0/1/2/3/6,
   `oras/script/Vm.lua` runs them (PRI / ALT / FRM / STK / HEA, Pawn 3
   calls: callers push the byte count, 172 / 172). A zone's main switches
   on a GLOBAL the game sets first (Oldale: [336], Route 101: [276],
   Littleroot: [324]) = the event number a person names; `Vm:event(id)`
   sets it and runs main. Oldale / Route 101 / Littleroot people events run
   to the end with every native stubbed, 13-14 calls each, the same
   prologue in every zone; `oras/tools/event_trace.lua` prints them by native
   HASH (indices are per file). Next: name the natives (message box first).
   TALKING (2026-11-14): the wait helper is `wait`(n) then HALT 12 = Pawn's
   AMX_ERR_SLEEP, a resumable frame wait (the VM returned on it before, so
   every event "ended" at the first face-the-player movement wait):
   `Vm:run` now returns "sleep" there and `Vm:resume` goes on.
   `oras/script/Events.lua` runs a person's event one resume per frame with
   the natives named so far: 9ADF1616 message (arg 1 = line of the zone's
   story bank, arg 3 = the speaker), C8E7FB61 message done, 358B0372 close,
   8E50F765 / 8E55F629 get / set work (0x8011 = person talked to, 0x8016 =
   talking; 0x4000.. = saved progress), 194F0128 / F0882C66 / 7D6B7345 /
   15F86E59 movement begin / step (7 = face the player) / end / done,
   0B13A389 wait. A on a person runs it (Field:talkTo); text pages split on
   the scroll / clear codes, {VAR1} = the player's name. Offline: Oldale's
   three people, Littleroot's townsfolk and Mom, Route 101's people say
   their real lines. Cutscenes stop after 90 idle frames on unnamed waits
   (0AD9D8D8 / B295378D: Mom's follow-up, Birch's "H-help me!"; D7D30480 /
   D7D3CEEE look like a boy / girl message variant). F12 lists the
   unknown natives called. Works are per session (saves are step 10).
   SPAWN FLAGS + TRIGGERS (2026-11-14, after the first in-game test showed
   people of every story moment and no cutscenes): person word 5 = spawn
   flag, the person is absent while it is SET. New game = common script
   a/0/2/9 #51 event 9600 (311 x 13413496 set flag; 9601 also sets work
   0x4082 + 27xx flags, 9602 a reset); ACCBBBD7 also sets (Birch's rescue
   ends with it on 602), 133DAA6A clears. Littleroot keeps 5 of 11 people,
   Route 101's Birch / Zigzagoon / the six actors stacked on 88,151 start
   hidden. Triggers (entities kind 4) = script, value, story work, 0, 0, 0,
   x, y, width, height: stepping in while work == value runs the script
   (Littleroot exit: "It's not safe to go out there" at work 0x4070 = 0;
   Oldale entrance: the Poke Mart guide's tour, which ends setting 0x407C =
   1, arming the sketch guy's stop). A trigger whose work is unchanged after
   its scene steps the player back (stands in for the scripts' movement).
   Wait polls: B295378D / 0AD9D8D8 / AE0AE11E done when non-zero, 4190ECEC
   busy while non-zero; any other unnamed native still polled after 20 idle
   frames returns 1. The guide tour shows two stray lines (the PC woman's,
   the town sign) -- a branch on an unnamed native, not settled.
   SCRIPTED MOVEMENT (2026-11-17, offline only): moveBegin(person, 255 =
   player) / moveStep(code, dir, count) / moveEnd queue per person, played
   by `Field:stepActors` a tile at a time (dir 0 up 1 down 2 left 3 right,
   9 = emote / pause; codes 6 / 232 / 233 / 235 face, 7 face the player,
   14 / 19 / 20 slow / walk / run, 43 pause `count` frames); 8E23B028 walks
   to tile (x, y) (modes 2 and 3; others up to the player); moveDone polls the
   queue. D7D30480 / D7D3CEEE remove / add a person now (overrides the
   spawn flag until the matrix changes), 4114A564(x, ?, y, person) places
   one. Text vars: B25ED5E2 player name, 2654DE74(slot, item, count),
   B5F607FA(slot, pocket) fill {VAR slot+1}. message's 6th arg 170 = shared
   story bank 260 ("obtained" / "put in the Pocket") -- the stray lines of
   the Oldale tour. Offline: Littleroot's exit kid walks the player back,
   the Oldale guide tour walks and gives the Potion, Route 101's Birch runs
   in and leaves.
   CHOICES (2026-11-17, offline only): 0511B06E(0, 0, 0, 0) = Yes / No,
   polled until 1, the answer in work 0x8010 (1 = Yes, 0 = No; the Mirage
   desert fossils take on 1). Menus: 75321BA3(x, y, default, cancel) begin
   (polled until non-zero), 7903FD3E(line, value) adds an option from the
   zone's story bank, 5CB69D67() shows it, polled like Yes / No, the pick's
   value in 0x8010. `Events.choice` holds the open list (D-pad / A, B =
   No or a cancellable menu's last option); the runtime draws it over the
   question. Found by tracing every zone's people for the natives right
   after a line ending in "?" (438 Yes / No, 304 menu polls).
   STORY PROGRESS (2026-11-17, offline only):
   - SCENES: each zone script's DATA section lists (event, work, value)
     triples ending in -1; the zone runs the event when the player is in it
     with work == value (once per visit). Littleroot: 1 @ 0x4082 = 0 (new
     game: the moving-truck arrival), 2 / 5 / 3 / 4 @ 0x4070 = 3 / 7 / 9 /
     11, 6-8 @ 0x40F7 = 1 / 4 / 7; the player's house 1F (223): 1 @ 0x4082 =
     1, 2 @ 3, 3 / 4 / 5 / 9 / 6 @ 0x4071 = 1 / 3 / 6 / 8 / 10.
   - SHARED SCRIPTS a/0/2/9 (85 files, each its own events): events no
     zone main switches on (people 10591, triggers 10600, new game 9600)
     run there; 74D78DAD(n) = call event n and come back (zone events
     1-5 are such hand-offs). Vm pauses after it (`yieldNow`), Events keeps
     a call stack. Their text: the zone's bank when it has the line, else
     story bank 206 + member (member 47 = both houses -> 253).
   - 21D6FFB6(zone, x, ?, y, ?) = warp (the arrival ends in the house at
     16,18), applied by Field:eventFrame.
   - Plain wait(1) pauses no longer count as stuck (up to 900 frames).
   - Saved: works 0x4000.. + flags + zone / tile, party, bag, box, play
     time, name / form in the launcher's ACTIVE save slot
     (saves/<game>/<slot>.lua via oras/Saves.lua, since 2026-11-27; the old
     oras_story_<game>.lua moves into an empty slot once, kept as .bak),
     written after every script and on SAVE; boot loads it, else a new game.
     F5 = new story.
   Offline: new game -> Mom's "You're here at last!" -> house -> movers ->
   "go and see your new room upstairs" (0x4082 = 2).
   FURNITURE (2026-11-17, offline): entities kind 1 = script, ?, ?, ?, x,
   y, width, height; A on a covered tile runs it (Field:useFurniture). The
   room clock (zone 224, 10582 at 10,6) sets the time from the PC clock
   (6089524B(slot, ?, digits, 0 hour / 2 minute) -> {CMD 02xx slot}), Mom
   comes up, 0x4082 = 3.
   MODEL NUMBERS (2026-11-17): kind in the high bits -- 0 = a/0/2/1 member,
   0x1000 + n = member 446 + n (Pokemon: movers pm0067 / pm0067a, Route
   101 Poochyena pm0261, Groudon / Kyogre / Rayquaza), 0x2000 + n = it + n
   = member 353 + n (item balls, dolls; 0x2000 = hidden item), 0x3000 + n
   = ob + n. Model 122 (a "monsball" slot) = the rival, the player's
   opposite (oras/gfx/Character.lua C.member). Other monsball slots
   (123-160) are not mapped yet.
   GROUND: a tile's height is now the floor (lowest surface, climbing
   steps <= T.CLEARANCE 30), not the top: Birch's lab front row 93-99,184
   took the roof edge (50) and the lab exit put the player on the roof.
   TEXTURE UNIT 1: terrain meshes whose unit 0 is "projection_dummy" use
   unit 1's texture / transform / wrap (Poke Mart rooms t102fs0101: 10 of
   13 meshes were skipped, the Mart showed its floor only).
   1 most common -- read as Gen 4 / 5's 0 up, 1 down, 2 left, 3 right
   (people turn to the player on A). Camera modes like the Gen 4 / 5 VOXEL
   key: V / SELECT steps overhead -> 1st -> 3rd person, Q / E / right stick
   turn. In 1st / 3rd the walk is free like Gen 4 / 5's FreeMove: a
   continuous position steered by the camera (D-pad or left stick), a body
   circle sliding along walls, the grid still deciding warps, zones and
   encounters per cell crossed; overhead snaps back to tile steps. Next: the VM (stack, PRI/ALT,
   frames) and the natives that matter first (message box, yes/no, flags,
   movement), each named from what the scripts pass them.
   People and the player now draw as their real field models
   (`oras/gfx/Character.lua`, a/0/2/1: model number = member in the low 12
   bits; rstr0001 = 171 = May, rstr0002 = 172 = Brendan). Motions from part
   1 through GfMotion + H3d.poser (field leg IK): people stand in
   slot 0, the player walks (slot 2) / runs (slot 4) at 30 fps. People's
   facing is next.
   Was a gap after the step 5 test: only the ground rendered -- buildings and
   trees are probably separate placed models (area pack part 1 BCH?);
   F12's dump lists meshes skipped for missing textures to check.
   Field fixes 2026-11-18: tall grass = permission top byte 0x20
   (0x20004004 on Route 101; `T.isGrass`) -- the kind byte is 0 there, so no
   encounter ever rolled. Terrain colour = vertex colour only when the
   material's combiner reads it (`Arena.usesVertexColor`: enc_grass has
   black vertex colours it never uses -- the grass drew black) x the
   combiner's constant colour (RGB); a "colour" above 1 is data, not
   colour (enc_grass stores 0-48 per blade, alpha too: black, and blades cut
   out -- "only two rows") and the mesh draws white. Zones change by walking only on outdoor
   (multi-cell) matrices: interior matrices hold several rooms side by side
   and "nearest zone centre" gave the Mart another town's zone, banner and
   scripts; the banner shows only when the place name changes. Birch's bag:
   0x2049 = it0073, a "dummy" slot (members 424-426 = it0071-0073); the bag
   is it0074_00, member 427 (texture it0074_00_bag) -- Character.DUMMY_STANDIN
   maps it; other dummy slots are not drawn.
7. **Battles** (started 2026-11-17): the port's own code, written from what
   the Terrarium mod decoded about ORAS battles (its lib/ORASActorCache.lua,
   ORASEffectModels.lua, ORASArenas.lua, ORASArenaStage.lua, PokemonActors
   sizing) -- the mod is a reference only: nothing of it is loaded, called
   or cached (a version that ran the mod's builders was removed 2026-11-18).
   - `oras/battle/Actor.lua`: a species from a/0/0/8 (index member 0; block
     2 + 8 * form: +1 model, +3 textures, +4 shiny, +6 motions -- part 1 the
     GF pack, part slot + 3 motion `slot`'s visibility), its own meshes
     (pmNNNN textures, no `_mask`) plus flame meshes (intensity textures,
     additive), skinned frame by frame by its battle motions at 30 fps,
     alternate parts switched by the visibility animations, feet on the
     floor, battle size from the posed extent (readable curve: ^0.72 of
     size / 1.70 m, floor 0.29, cap 1.58, x 163 cm).
   - `oras/battle/Arena.lua`: a/1/3/6 stages (`btl_G` stage, `btl_F`
     backdrop, `btl_O_<env>_m` base; player -Z, foe +Z, 430 cm apart) with
     blend (reg 0x101), alpha test (0x104), combiner constant colour, bind
     placement (collapsed bases keep stored positions), texture scroll.
   - `oras/battle/Battle.lua`: single wild battles, Gen 6 rules -- stats
     (IVs, EVs, natures), damage (STAB, 1/16 crits at 1.5, 85-100 %), the
     Gen 6 type chart, stat stages, priority / Speed, multi-hit, drain /
     recoil, PP, experience (b * L / 7), level-up and new moves. Not yet:
     status conditions, abilities, items, switching, bag, catching,
     trainers, doubles, move animations.
   - Battle HUD (one screen): plates foe top-left / player above the band;
     the bottom band holds a smaller talk window (left) and FIGHT / BAG /
     POKeMON / RUN as 2 x 2 (right); the moves fill the band.
   - `oras/battle/BattleView.lua`: tex0 x vertex colour x kc, opaque /
     blended / additive passes, bases lifted 3 cm; singles camera (eye
     -269, 215, -663 cm, focus 13, 40, 0, 30 degrees); Pokemon play their
     idle motion; HUD (HP bars, FIGHT / RUN, moves with PP). Not yet:
     attack / damage / faint motions (slots 8-17, same Actor.frame), move
     effects (from what the mod found in ORASEffects* / ORASWazaSeq),
     blinks, shadows, camera moves.
   - Natives (Route 101, zone 23): the bag is person 0 (an item model),
     event 4. `43C27227(1, 1)` = the bag's pick (work 0x4030: 0 Treecko /
     1 Torchic / 2 Mudkip, level 5; the starter joins the party), then
     `1B0B8B06(pick, 1)` = the Poochyena battle (Lv. 2; read only in zone
     23 with 1 -- another event passes 0), then Birch's "Whew... You saved
     my hide" and 0x4076 = 3. `AE0E6742(1, species, form, 5, 0, x, y, setup)`
     = a DexNav hidden Pokemon (the rival's lesson, event 9, and Route
     102's); its 4th argument is used as the level (unconfirmed).
     `AFF52EF1` (first taken for the bag) belongs to that lesson. All pause
     the script until the screen ends (Events.app / appDone). A story saved
     past the bag with an empty party opens the pick + battle on load.
   - Wild battles: a grass step that rolls the zone's table (Gen 6 slot
     weights) opens the battle screen (none while the party is empty).
   - Trainers (2026-11-18): a person whose script is 3000 + n is trainer n
     (Route 102: Calvin 3007, Rick 3008, Tiana 3010, Allen 3301) -- no
     script switches on those numbers, the game's code runs them. Record
     word 8 = sight in tiles along their facing: stepping into a clear line
     of sight, or talking to them, starts the battle against their team
     (data/generated trainers: given moves, IVs = difficulty * 31 / 255);
     "You are challenged by ...", "... sent out ...", the opposing
     Pokemon in turn, x1.5 experience. A win sets story flag 0x10000 + n.
     Not yet: walk-up, the "!" bubble, trainer text (intro / defeat /
     after lines), prize money, the rival's scripted battles.
   - Motions: the core cues physical (slot 8, else 9-12) / special (12,
     else 13, 14, 8) on the attacker, damage (16) on each hit, faint (17,
     held, then gone); the view plays them at 30 fps with their visibility
     animations, then returns to the idle loop.
   - Move effects (2026-11-18): `oras/ctr/Sesd.lua` (timelines a/0/3/4,
     member = move + 119), `oras/ctr/Cgfx.lua` (particle files a/0/3/1),
     `oras/battle/Particles.lua` (emitters / particles at 30 fps) and
     `oras/battle/MoveFx.lua` (0x2B spawns on the slot's attach 0x2F, flights,
     0x32 aim, 0x34 scale, 0x35 turn, 0x3A lens slots, 0x0C hit; screen
     quads over the 3D frame). Body points are fractions of the battle
     height for now. The text waits while a move plays. Not yet: effect
     models 0x3F, sprays 0x7B, sounds, move cameras 0x17, actor moves /
     tint. OPTIONS -> BATTLE EFFECTS OFF skips them.
   - Bag in battle (BAG): medicine on a party member, Poke Balls with the
     Gen 6 capture formula (no ball bonuses yet; trainers block balls);
     POKEMON switches; each costs the turn. Caught Pokemon join the party
     (the box past six).
   - The party is saved in the story file (`party = {...}`); a lost battle
     heals it and the story goes on (no blackout yet). Stage = grass (kusa)
     for now; zone -> stage mapping is next.
8. **UI** (started 2026-11-18)
   - Screens: the engine's `src/ui/SecondScreen.lua`, as Gen 4 / Gen 5 use
     it -- 2ND SCREEN = SWAP (H shows / hides it), CORNER, DEVICE,
     TOP/BOTTOM, SIDE BY SIDE, OFF (one screen). The 3D view and the top
     screen's 2D get `SecondScreen.mainSize`; the bottom screen is drawn in
     its 256 x 192 space: PokeNav Plus's place in the field (place, time,
     party), the commands / moves in battle (on the top screen's right with
     OFF). START MENU = 2ND SCREEN puts the X menu there.
   - Text: the game's own font, CFNT `a/1/6/7` (`oras/text/Cfnt.lua`: FINF
     pointers at +0x10/+0x14/+0x18, 24 x 30 cells, A4 sheets), through
     `oras/ui/Text.lua` on the 400 x 240 top screen.
   - The game's UI art (found 2026-11-20): ~150 small GARCs whose LZ11
     member is a Game Freak name list (u32 count + 0x40-byte name slots)
     followed by one or more `darc` archives holding `blyt/*.bclyt`,
     `timg/*.bclim`, `anim/*.bclan` (the old census looked for magics at
     the start of members only; CLIM's magic is a footer). Readers:
     `oras/ctr/Darc.lua`, `Clim.lua` (image at the top-left of power-of-two
     storage, padding repeats the edge pixels -> cropped), `Clyt.lua`
     (panes 0x4C, materials name[0x14] + 7 colours + flags + maps /
     matrices / gens / TEV, pic1 / txt1 / wnd1 / bnd1, groups), `Clan.lua`
     (pai1 tags CLPA / CLVI / CLVC / CLMC / CLTS / CLTP, hermite / step).
     `oras/ui/Layout.lua` draws a layout like the NW4C runtime (pane tree,
     origins, influenced alpha, pictures, 1 / 4 / 8-frame windows stretched
     by clamping, text in the game font, hit boxes for touch); opts place
     and fill panes the way game code does. `oras/ui/Ui.lua` maps screens
     to packs (map in its header) and falls back to the drawn panels.
   - On the game's layouts so far: the field talk window (`a/0/9/4`
     message_win: talk variant d + 1x, two lines 28 / 2a, moved to the
     bottom of the top screen), script menus (`a/1/5/3` list_menu: 4 rows,
     cursor, scroll arrows), Yes / No as the bottom screen's buttons
     (`a/0/4/7` yesno_02_lower: buttons x / 13, hit boxes e / f). Not yet
     played: BCLAN animations (windows appear in their bind pose).
   - `oras/ui/Menu.lua`: X menu (2 x 3 tiles: POKeMON, BAG, SAVE, OPTIONS,
     EXIT), party (2 x 3), summary, bag (pockets), battle BAG / POKeMON.
     OPTIONS = the cartridge's own rows and words (game text bank 93: TEXT
     SPEED SLOW / NORMAL / FAST, BATTLE EFFECTS ON / OFF, BATTLE STYLE SWITCH
     / SET, descriptions, CONFIRM / QUIT), then the engine's rows from
     `OptionsMenu.buildRows` that act here (SOUND, MUSIC / SFX VOL, MUSIC
     FILTER, 2ND SCREEN, BATTLE MENU, 2ND SIZE, CAM TILT -> the ORAS camera
     (an angle leans the overhead view, FIRST / THIRD PERSON), 3D RES -> the
     3D canvas multiple, START MENU, PERFORMANCE, VIDEO MODE, MAX FPS, GAME
     SPEED), then PLAYER. The 2D-renderer rows (COLORS, TILT, GBC FX, ZOOM,
     VOID FILL, BATTLE LAYOUT ...) have nothing to act on in a 3D game.
   - Items: natives 8D5E8E31 / 8D631FFE = addItem(item, count), BF3BFFDD =
     itemCount(item); the bag and box are saved with the story.
   - F1 shows the debug lines. Still to come: the X menu, party, summary,
     bag, options, save and battle windows on their layouts; touch on the
     bottom screen (Layout:hit / Ui.hitYesNo are ready); BCLAN playback;
     the speech tail / sign / shout window kinds; Pokedex, PokeNav Plus
     apps, trainer card, shops, PC, name input.
9. **Audio**: BCSAR / BCSTM / BCWAV (`sound/`).
10. **Saves** and the rest (contests, Secret Bases, DexNav, soaring).

## Running the census

From an offline LÖVE harness (see the repo's other `*_check` tools):

```lua
package.path = "<repo>/?.lua;" .. package.path
require("oras.tools.census").run("<path>/pokemon_oras.3ds", "<repo>/oras/docs/romfs-census.md")
```

Takes well under a second; only headers and a sample of members are read.

## Legal

Same rules as the rest of the repo: no ROM, no keys, no extracted assets in
git. Encrypted dumps are refused with instructions to decrypt them on the
player's own console.
