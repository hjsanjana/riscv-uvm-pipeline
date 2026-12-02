# Design notes and interview walkthrough

## Two-minute demo

```bash
make sim
make run TEST=rv_hazard_test SEED=7          # lock-step, coverage and CPI at the end
make run TEST=rv_smoke_test PLUSARGS=+trace  # every retired instruction, disassembled
make riscv-tests                             # official suite, 47/47
cat build/mutants/report.md                  # after `make bugs`
```

## RTL decisions

**Why resolve branches in EX and not ID?** Resolving in ID saves a cycle on
a mispredict, but it needs a comparator and a forwarding path *into ID*,
which lengthens the critical path. With a BTB the common case (a predicted
branch) costs nothing, so the 2-cycle penalty only applies to mispredicts.

**Why are CSR reads interlocked like loads?** CSRs are read and written in
MEM, the single commit point, so a trap or MRET and a CSR access can never
reorder. The cost is that a CSR result exists only at the end of MEM, the
same timing as load data, so the same 1-cycle interlock covers both. Fewer
special cases.

**Why take traps in MEM?** Every architectural side effect (store, CSR
write, trap) happens in MEM. When the excepting instruction reaches MEM,
everything older has already committed and nothing younger has, so flushing
IF/ID/EX makes the trap precise by construction.

**What is operand re-capture?** While `dmem_ready` is low the pipe is
frozen. The instruction in EX may depend on the instruction in WB, but WB
keeps moving (it gets a bubble) and the producer retires. After the stall,
the forwarding source is gone and the operand register still holds the
*old* register-file value. Fix: re-capture the forwarded operands into
ID/EX every frozen cycle. Mutation testing shows only the random memory
wait-state test catches this bug.

**Why a write-before-read register file?** It removes a third forwarding
path (distance 3). The instruction in ID reads the value being written by WB
in the same cycle.

## Verification decisions

**Why lock-step instead of comparing final state?** A final register dump
says *that* something went wrong. Lock-step says *which instruction*, at
which cycle, with which field, plus the last 12 instructions disassembled.
It also catches bugs that later code overwrites and would hide from a
final-state check.

**Why also compare memory at the end, if every store is compared?** A store
that should have been squashed (wrong path, or younger than a trap) never
shows up on the retirement port. It just silently corrupts memory. Only a
full memory comparison sees it.

**Why randomise blocks of 16 instructions instead of single instructions?**
Constraints can only relate variables in the same `randomize()` call. Hazards
are relationships *between* instructions (`rs1[i] == rd[i-1]`), so the
instructions have to be solved together. It is also 16x fewer solver calls.

**How do random programs always terminate?** Branch and jump targets are
forward and inside the block. Backward edges exist only in generated loops
with a reserved counter register, and functions are leaves. JALR targets
come from `x27`, which holds the block base address set by an AUIPC at the
start of every block. That way a branch can never land between a register
setup and the JALR that uses it.

**What does mutation testing prove?** That the testbench can fail. 15
realistic bugs (forwarding priority, missing interlock, flush bugs,
excepting store, CSR WARL, sign extension, byte lanes, predictor) are each
caught. The predictor bug is *functionally invisible* and is caught only by
the CPI budget, a good answer to "how do you verify performance?".

**Why Verilator and not VCS?** It is free, so anyone can reproduce the
results and CI can run on every push. The UVM code is standard IEEE 1800.2
and compiles on commercial simulators unchanged.

## Questions to expect

* *What happens if a load and a branch mispredict hit at the same time?*
  They cannot coincide: the interlock is caused by a load *in EX*, and a
  redirect is caused by a branch *in EX*. The priority encoder still orders
  them: dmem stall > trap > redirect > interlock > fetch stall.
* *How do you know coverage is meaningful?* Each covergroup maps to a
  feature: forwarding paths, interlock, prediction outcomes, byte lanes,
  traps. The crosses target interactions that only appear with random wait
  states.
* *What would you add next?* Interrupts (asynchronous traps), the M
  extension (multi-cycle EX stalls), formal checks of the forwarding logic
  with SymbiYosys, and an AXI memory interface.
