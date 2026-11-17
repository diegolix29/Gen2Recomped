-- Runs zone events through the script VM with every native stubbed and
-- prints the calls each makes, natives named by their 32-bit HASH (native
-- indices are per file: Oldale's #7 is Littleroot's #8). This is how the
-- natives get identified, one at a time, from what the scripts pass them.
--
--   require("oras.tools.event_trace").run(dumpPath, { {zone, {events...}}, ... }, log)

local T = {}

function T.run(dumpPath, cases, log)
  local Rom = require("oras.ctr.Rom")
  local GARC = require("oras.ctr.GARC")
  local Z = require("oras.data.Gen6Zones")
  local A = require("oras.script.Amx")
  local Vm = require("oras.script.Vm")
  local rom = assert(Rom.open(assert(Rom.fileSource(dumpPath))))
  local zo = assert(GARC.open(rom, "a/0/1/3"))
  for _, case in ipairs(cases) do
    local h = A.parse((Z.unpack((zo:member(case[1]))))[2])
    for _, e in ipairs(case[2]) do
      local vm = Vm.new(h)
      local r, why = vm:event(e, 50000)
      local calls = {}
      for _, t in ipairs(vm.trace) do
        local nat = h.natives[t.native + 1]
        calls[#calls + 1] = ("%08X(%s)"):format(nat and nat.hash or 0, table.concat(t.args, ","))
      end
      log(("zone %d event %d: %s %s, %d calls: %s"):format(case[1], e, tostring(r), tostring(why), #vm.trace,
        table.concat(calls, " ")))
    end
  end
end

return T
