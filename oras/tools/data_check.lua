-- Pins the ORAS core data to values anyone can look up, so a wrong offset in
-- oras/data/Gen6Data.lua fails loudly (the ORAS twin of
-- tools/gen5_import_check.lua). Runs the extractor into memory and checks
-- what came out; writes nothing.
--
--   local ok, lines = require("oras.tools.data_check").run(dumpPath, "alphasapphire")
--
-- Checked on two dumps: retail Omega Ruby (Rev 2) and a modified Alpha
-- Sapphire. Values a hack changes (Bulbasaur, ball prices, Rayquaza's catch
-- rate, Arceus' growth, gym teams) are REPORTED as a note, not failed: a
-- check that fails on the player's own cartridge teaches people to ignore it.

local X = require("oras.Extract")

local C = {}

function C.run(dumpPath, version)
  local t = {}
  local x = assert(X.new(dumpPath, version or "alphasapphire", { lang = "en",
    write = function(name, value) t[name] = value end }))
  local reports = x:run()
  x:close()

  local lines, fails = {}, 0
  local function check(cond, what)
    lines[#lines + 1] = (cond and "ok   " or "FAIL ") .. what
    if not cond then fails = fails + 1 end
  end
  local P, M, I, T = t.pokemon, t.moves, t.items, t.trainers
  local K = t.oras_constants

  -- species
  local v = P[3]
  check(v and v.name == "Venusaur", "species 3 is Venusaur")
  local s = v.baseStats
  check(s.hp == 80 and s.attack == 82 and s.defense == 83 and s.speed == 80
        and s.spatk == 100 and s.spdef == 100, "Venusaur 80/82/83/80/100/100")
  check(v.types[1] == "GRASS" and v.types[2] == "POISON", "Venusaur Grass/Poison")
  check(K.abilities[v.abilityIds[1]] == "Overgrow" and K.abilities[v.abilityIds[3]] == "Chlorophyll",
        "Venusaur Overgrow / Chlorophyll")
  check(v.megas and v.megas[1] and I[v.megas[1].item].name == "Venusaurite", "Venusaur megas with Venusaurite")
  local c = P[4].baseStats
  check(P[4].name == "Charmander" and c.hp == 39 and c.attack == 52 and c.speed == 65, "Charmander 39/52/../65")
  local b = P[1]
  check(b.learnset[1].move == 33 and b.learnset[2].level == 3 and M[b.learnset[3].move].name == "Leech Seed",
        "Bulbasaur learns Tackle 1, Growl 3, Leech Seed")
  check(b.evolutions[1].species == 2 and b.evolutions[1].param == 16, "Bulbasaur -> Ivysaur at 16")
  check(#P[133].evolutions == 8, "Eevee has 8 evolutions")
  check(P[25].types[1] == "ELECTRIC" and #P[25].types == 1, "Pikachu pure Electric")
  check(P[700] and P[700].name == "Sylveon" and P[700].types[1] == "FAIRY", "Sylveon is Fairy")
  check(P[721] and P[721].name == "Volcanion", "721 is Volcanion")
  check(b.eggMoves and #b.eggMoves > 0, "Bulbasaur has egg moves")
  check(P[382].dexEntry and #P[382].dexEntry > 20, "Kyogre has a dex entry")

  -- moves
  local pound = M[1]
  check(pound.name == "Pound" and pound.power == 40 and pound.accuracy == 100 and pound.pp == 35
        and pound.category == "physical" and pound.type == "NORMAL", "Pound 40/100/35 physical Normal")
  local tb = M[85]
  check(tb.name == "Thunderbolt" and tb.power == 90 and tb.category == "special" and tb.type == "ELECTRIC"
        and tb.condition == 1 and tb.conditionChance == 10, "Thunderbolt 90 special, 10% paralysis")
  check(M[621] and M[621].name == "Hyperspace Fury", "move 621 is Hyperspace Fury")

  -- items
  check(I[17].name == "Potion" and I[17].price == 300, "Potion 300")
  check(I[25].name == "Hyper Potion" and I[25].price == 1200, "Hyper Potion 1200")
  local function machine(name) for _, it in pairs(I) do if it.name == name then return it.machine end end end
  local function mname(m) return m and M[m.move] and M[m.move].name end
  check(mname(machine("TM01")) == "Hone Claws", "TM01 Hone Claws")
  check(mname(machine("TM100")) == "Confide", "TM100 Confide")
  check(mname(machine("HM01")) == "Cut", "HM01 Cut")
  check(mname(machine("HM07")) == "Dive", "HM07 Dive")
  check(reports.items.machines == 107, "107 machines placed")

  -- trainers
  local ricky = T[600]
  check(ricky.name == "Ricky" and ricky.className == "Tuber", "trainer 600 Ricky, Tuber")
  local lin = ricky.party[1]
  check(lin and P[lin.species].name == "Linoone" and lin.level == 40
        and M[lin.moves[4]].name == "Surf", "Ricky's Linoone L40 knows Surf")
  check(T[12].name == "Amy & Liv" and T[12].battleType == "double", "Amy & Liv battle double")
  check(T[20].className == "Team Aqua", "trainer 20 is Team Aqua")

  -- zones (step 4)
  local Zs, E = t.oras_zones, t.oras_encounters
  local zr = reports.zones
  check(zr.zones >= 536 and zr.consistent == zr.zones, ("every zone's entity block adds up (%d/%d)"):format(zr.consistent, zr.zones))
  check(Zs[0].placeName == "Littleroot Town" and Zs[5].placeName == "Littleroot Town", "zones 0-5 are Littleroot Town")
  check(Zs[23].placeName == "Route 101" and Zs[24].placeName == "Route 102", "zones 23 / 24 are Routes 101 / 102")
  local function has(list, name, lv)
    for _, e in ipairs(list or {}) do if P[e.species].name == name and (not lv or e.min == lv) then return true end end
  end
  local r101 = E[23]
  check(r101 and has(r101.grass, "Wurmple", 2) and has(r101.grass, "Zigzagoon", 2)
        and has(r101.grass, "Poochyena", 2), "Route 101 grass: Wurmple, Zigzagoon, Poochyena L2")
  check(r101 and has(r101.hordeA, "Zigzagoon"), "Route 101 horde: Zigzagoon")
  local r102 = E[24]
  check(r102 and has(r102.surf, "Marill") and has(r102.oldRod, "Magikarp") and has(r102.superRod, "Corphish"),
        "Route 102: Marill surfing, Magikarp old rod, Corphish super rod")
  local lab = Zs[5].entities.people
  check(#lab == 3 and lab[1].x == 16 and lab[2].x == 19 and lab[3].x == 22 and lab[1].y == 4,
        "zone 5: three people at (16,4) (19,4) (22,4)")
  check(Zs[6].matrix == 1 and Zs[23].matrix == 1 and Zs[8].matrix == 3 and Zs[10].matrix == 8,
        "matrices: Littleroot / Route 101 -> 1, Dewford 3, Fallarbor 8")

  -- RETAIL OR MODIFIED: reported, never failed (a hacked dump is still the
  -- player's cartridge). Retail values from Omega Ruby Rev 2; a modified
  -- Alpha Sapphire changed exactly these.
  local bs = P[1].baseStats
  local retail = bs.spatk == 65 and bs.spdef == 65 and P[1].evYield.spatk == 1
             and I[4].price == 200 and I[3].price == 600 and I[2].price == 1200
             and P[384].catchRate == 45 and P[493].growthRate == "SLOW"
  lines[#lines + 1] = retail and "note retail values (Bulbasaur, ball prices, Rayquaza, Arceus)"
    or "note MODIFIED dump: Bulbasaur / ball prices / Rayquaza / Arceus differ from retail"

  lines[#lines + 1] = ("species %d + %d form rows (%d owned), moves %d, items %d, trainers %d"):format(
    reports.species.species, reports.species.forms, reports.species.formsOwned,
    reports.moves.moves, reports.items.items, reports.trainers.trainers)
  lines[#lines + 1] = ("zones %d (%d with wild encounters), matrices %d"):format(
    reports.zones.zones, reports.zones.encounters, reports.zones.matrices)
  return fails == 0, lines, t
end

return C
