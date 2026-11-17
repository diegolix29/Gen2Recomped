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
   menus or saves. Decoders borrowed from the mod via `oras/gfx/ModLib.lua`
   (the exe build now packs `oras/` and those five libs).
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
   to tile (x, y) (mode 2) or up to the player (mode 3); moveDone polls the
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
   1 through the mod's GF1Motion + H3D.poser (field leg IK): people stand in
   slot 0, the player walks (slot 2) / runs (slot 4) at 30 fps. People's
   facing is next.
   Was a gap after the step 5 test: only the ground rendered -- buildings and
   trees are probably separate placed models (area pack part 1 BCH?);
   F12's dump lists meshes skipped for missing textures to check.
7. **Battles**: Gen 6 mechanics (Fairy type, Mega Evolution, new abilities)
   on the existing battle engine; ORAS models, effects and arenas are
   already done.
8. **UI**: bottom screen, menus, PokéNav Plus, Pokédex, bag, party.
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
