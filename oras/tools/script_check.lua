-- Proves the Pawn opcode table (oras/script/Pawn.lua) on the dump: every
-- zone script disassembles without an unknown opcode, ends exactly on its
-- last code cell, and every jump / call / switch-table target lands on an
-- instruction start (calls on a PROC). Also lists the native calls by count.
--
--   require("oras.tools.script_check").run(dumpPath, log)

local C = {}

function C.run(dumpPath, log)
  local Rom = require("oras.ctr.Rom")
  local GARC = require("oras.ctr.GARC")
  local Z = require("oras.data.Gen6Zones")
  local A = require("oras.script.Amx")
  local P = require("oras.script.Pawn")
  local rom = assert(Rom.open(assert(Rom.fileSource(dumpPath))))
  local zo = assert(GARC.open(rom, "a/0/1/3"))
  local files, clean, badJump, badCall, firstErr = 0, 0, 0, 0, nil
  local ops, sys = {}, {}
  for z = 0, zo.count - 1 do
    local parts, k = Z.unpack((zo:member(z)))
    if k == 5 and A.is(parts[2]) then
      files = files + 1
      local h = A.parse(parts[2])
      local list, starts, err = P.disassemble(h.cells, h.codeCells)
      local ok = not err
      local switchOf = {}
      for _, ins in ipairs(list) do
        if ins.name == "SWITCH" then switchOf[ins.at + (ins.args[1] or 0) / 4] = ins.at end
      end
      for _, ins in ipairs(list) do
        ops[ins.name] = (ops[ins.name] or 0) + 1
        if P.JUMPS[ins.name] then
          local t = ins.args[1] or 0
          local c = ins.at + t / 4
          local target = c == math.floor(c) and starts[c]
          if t % 4 ~= 0 or not target then ok = false; badJump = badJump + 1; C.firstBad = C.firstBad or ("zone %d cell %d %s %d"):format(z, ins.at, ins.name, t)
          elseif ins.name == "CALL" and target.name ~= "PROC" then ok = false; badCall = badCall + 1 end
        elseif ins.name == "CASETBL" then
          for c = 0, ins.cases do
            local t = ins.args[2 + c * 2] or 0
            -- each entry relative to its own cell, or to the CASETBL opcode
            local own = ins.at + 2 + c * 2
            local sw = switchOf[ins.at]
            local tries = { own - 1 + t / 4 }
            local hitAt
            for k, cc in ipairs(tries) do if cc and starts[cc] then hitAt = k; break end end
            C.caseForm = C.caseForm or {}
            C.caseForm[hitAt or 0] = (C.caseForm[hitAt or 0] or 0) + 1
            if not hitAt then ok = false; badJump = badJump + 1 end
          end
        elseif ins.name == "SYSREQ_C" or ins.name == "SYSREQ_N" then
          sys[ins.args[1]] = (sys[ins.args[1]] or 0) + 1
        end
      end
      if ok then clean = clean + 1 elseif not firstErr then firstErr = ("zone %d: %s"):format(z, err or "bad target") end
    end
  end
  log(("%d zone scripts: %d clean; bad jumps %d, calls not on PROC %d; first problem: %s"):format(
    files, clean, badJump, badCall, tostring(firstErr)))
  local list = {}
  for n, c in pairs(ops) do list[#list + 1] = { n, c } end
  table.sort(list, function(a, b) return a[2] > b[2] end)
  local s = {}
  for i = 1, math.min(25, #list) do s[#s + 1] = list[i][1] .. " " .. list[i][2] end
  log("opcodes: " .. table.concat(s, ", "))
  local nl = {}
  for n, c in pairs(sys) do nl[#nl + 1] = { n, c } end
  table.sort(nl, function(a, b) return a[2] > b[2] end)
  s = {}
  for i = 1, math.min(20, #nl) do s[#s + 1] = ("#%d x%d"):format(nl[i][1], nl[i][2]) end
  log(("natives called (%d distinct): %s"):format(#nl, table.concat(s, ", ")))
  return clean == files
end

return C
