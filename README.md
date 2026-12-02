# RV32I pipelined CPU + UVM verification environment

[![ci](https://github.com/hjsanjana/riscv-pipeline-uvm/actions/workflows/ci.yml/badge.svg)](https://github.com/hjsanjana/riscv-pipeline-uvm/actions/workflows/ci.yml)
[![mutation testing](https://github.com/hjsanjana/riscv-pipeline-uvm/actions/workflows/mutation.yml/badge.svg)](https://github.com/hjsanjana/riscv-pipeline-uvm/actions/workflows/mutation.yml)
![riscv-tests](https://img.shields.io/badge/riscv--tests-47%2F47-brightgreen)
![simulator](https://img.shields.io/badge/simulator-Verilator%205%20(open%20source)-blue)

A 5-stage in-order **RV32I + Zicsr** core, and a UVM environment that
verifies it by running every instruction in **lock-step with a C++ golden
model through DPI-C**. Everything runs on free tools, and GitHub Actions runs
the full flow on every push.

## Results

| | |
|---|---|
| **Official riscv-tests** | **47/47 pass on the RTL** (40 rv32ui + 7 rv32mi), each instruction compared against the golden model |
| **C programs** (GCC `-O2`, RV32I) | CRC-32: CPI **1.036** · quicksort: CPI **1.133** · 8x8 matrix multiply: CPI **1.100**, all self-checking, with CPI budgets |
| **Random regression** | 8 tests x 3 seeds: **24/24 pass**, **97,256 instructions** compared in lock-step, **2,976 traps** |
| **Functional coverage** | **100% (171/171 bins)** across 6 covergroups, merged with [dvreg](https://github.com/hjsanjana/dv-regression-framework) |
| **Mutation testing** | **15/15 injected RTL bugs detected** (table below) |

**Closing coverage.** The first merged run reached 98.8% with two holes,
and each was closed the way it should be:
* `x_stall_fwd.<stall, MEM>` turned out to be **unreachable by design**:
  during a data-memory stall, MEM holds a load or store, and neither can be a
  forwarding source. The bin became an assertion (`a_no_mem_fwd_during_stall`)
  instead of a coverage goal.
* `cp_consumer.store` at RAW distance 1 was a **generator limitation**:
  store base registers were always `x30`. The generator now sometimes emits
  `addi rX, x30, k` followed by a load or store through `rX`, so the
  *address* depends on the previous instruction. The bin closed and no new
  failures appeared.

The bare C++ harness in
[rtl-switching-power](https://github.com/hjsanjana/rtl-switching-power)
reproduces exactly the same cycle counts for the three C programs, an
independent cross-check of the testbench timing.


## The design under test

```
        ┌──────┐   ┌──────┐   ┌──────┐   ┌──────┐   ┌──────┐
  BTB ─►│  IF  │──►│  ID  │──►│  EX  │──►│ MEM  │──►│  WB  │──► RVFI retirement trace
  2-bit └──┬───┘   └──┬───┘   └┬──┬──┘   └┬──┬──┘   └──┬───┘
  ctrs     │ imem     │ regfile │  ▲ fwd   │  │ dmem    │
           │ +ready   │ (bypass)│  └───────┘  │ +ready  │
           │          └─ load-use interlock   └ CSRs, traps, MRET (single commit point)
           └── redirect on mispredict (resolved in EX, 2-cycle penalty)
```

| Feature | Implementation |
|---|---|
| Forwarding | EX <- MEM (ALU / link), EX <- WB (all results), ID <- WB through a write-before-read register file |
| Interlock | 1-cycle stall when a load **or CSR read** feeds the next instruction (both produce their result in MEM) |
| Branch prediction | 16-entry direct-mapped BTB with 2-bit counters, looked up in IF and updated in EX |
| Precise exceptions | illegal instruction, `ecall`, `ebreak`, misaligned load/store/jump target. Tagged where detected, taken in MEM (the only commit point), younger instructions flushed |
| CSRs | `mstatus mtvec mepc mcause mtval mscratch misa` + read-only ID registers, with exact WARL behaviour |
| Memory interface | single-cycle read with a `ready` signal: `!imem_ready` inserts fetch bubbles, `!dmem_ready` freezes the pipe. The testbench randomises both |
| Lint | clean under `verilator --lint-only -Wall` |

## The verification environment

```
   rv_program_gen ──► program image ──┬──► RTL memory model (rv_mem_if)
   (rv_instr_block x N, 16 insns       └──► golden model memory (DPI-C)
    per constraint solve)
                                                   ┌─────────────────────────────┐
   rv_mem_responder ── random wait states ──► DUT  │ rv_scoreboard               │
                                              │    │  per retired instruction:   │
   rv_rvfi_monitor ◄── retirement port ───────┘    │   rvgm_step() via DPI-C     │
          │                                        │   compare 12 fields         │
          ├──────────────────────────────────────► │  end of test: full RAM diff │
          └──► rv_coverage ◄── white-box probes    └─────────────────────────────┘
               (6 covergroups + CPI counters)      rv32i_core_sva (bound, every cycle)
```

**Stimulus: constraint-solved instruction blocks.** Each solver call
randomises 16 instructions *together*, so constraints can describe
relationships *between* instructions:

* **RAW hazards:** `dep_a[i] == k` forces `rs1[i] == rd[i-k]` (k = 1..3). That
  covers MEM forwarding, WB forwarding, the load-use interlock and the
  register-file bypass.
* **Termination by construction:** every branch, JAL and JALR target is a
  forward offset inside the block. Loops are added around blocks with a
  reserved counter register, and calls go to leaf functions, so every
  generated program finishes.
* **Address windows:** loads and stores stay inside a small window around
  `x30`, so loads often read addresses stored a few instructions earlier.
  Stores never touch code, so there is no self-modifying code.
* **Trap variants:** a knob turns loads, stores, branches and jumps into
  misaligned variants, mixed with `ecall`, `ebreak` and a pool of 10 illegal
  encodings. A trap handler skips the faulting instruction, so each test
  exercises hundreds of traps.

Generating one block per solve instead of one instruction per solve,
replacing `%` constraints with bit-slices, and drawing the dependency pattern
in `pre_randomize()` made generation **13x faster** (1.36 s -> 0.10 s per
block with Verilator's SMT-backed solver).

**Checking happens at three levels:**

1. **Lock-step against the golden model (DPI-C).** Every retired instruction
   is compared on PC, encoding, next PC, trap and cause, rd and value, memory
   address, byte masks and data. A mismatch prints the last 12 instructions
   with disassembly, usually enough to find the bug without a waveform.
2. **SVA, every cycle:** PC alignment, data-memory request held stable while
   stalled, no memory access by an excepting instruction, no forwarding of a
   value that does not exist yet, stall and trap mutual exclusion, x0 never
   written, PC continuity between retired instructions, retirement order, and
   bounded liveness (deadlock detection).
3. **End of test:** the whole 128 KiB RTL memory is compared with the model's
   memory. This catches stray writes that never show up on the retirement
   port, such as a squashed wrong-path store.

**Coverage:** every RV32I/Zicsr mnemonic and trap cause; RAW distance x
producer type for each operand; every load/store size at every byte offset;
CSR x operation; forwarding-path pairs; and *interaction* crosses that only
random wait states can create (stall x redirect, stall x forwarding,
trap x redirect, fetch bubble x redirect). Branch-prediction outcomes are
also covered, and CPI counters break down every lost cycle.

## Tests

| Test | Focus |
|---|---|
| `rv_smoke_test` | balanced mix, ideal memory |
| `rv_rand_test` | balanced mix with random wait states on both memories |
| `rv_hazard_test` | 90% of operands read a recent producer; load and CSR heavy |
| `rv_branch_test` | branches, loops, calls, JALR: trains and confuses the BTB |
| `rv_exception_test` | every trap cause, including traps in the shadow of mispredictions |
| `rv_csr_test` | Zicsr: read/set/clear on every CSR, WARL fields, read-only writes |
| `rv_mem_stall_test` | long wait-state bursts while hazards, redirects and traps are in flight |
| `rv_stress_test` | everything at once |
| `rv_elf_test +elf=...` | any compiled program (riscv-tests, C programs) |

Every knob can be overridden from the command line (`+hazard_pct=`,
`+dmem_stall_pct=`, `+exc_pct=`, `+num_blocks=` ...) so a regression can sweep
them without recompiling.

## Mutation testing: is the testbench any good?

A passing regression only means something if the testbench would have
failed on a buggy design. `make bugs` injects realistic bugs one at a time
(`bugs/mutations.json`), rebuilds, and runs the bug-hunt list until a
checker fires.

**Result: 15/15 injected bugs detected.**

| Injected bug | Caught by | Checker | First report |
|---|---|---|---|
| **`fwd_priority`**<br><sub>Forwarding mux checks WB before MEM: the older value wins when both stages write the same register</sub> | rv_hazard_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #459 (cycle 545), pc=00000648 slti tp, s1, 260</sub> |
| **`no_load_use_interlock`**<br><sub>Load-use hazard detection removed: the consumer reads a stale register value</sub> | rv_smoke_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #220 (cycle 259), pc=00000464 or s4, s4, s4</sub> |
| **`stall_no_operand_recapture`**<br><sub>Operands in EX are not re-captured while the pipe is frozen by a data-memory wait state</sub> | rv_mem_stall_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #417 (cycle 1215), pc=000004c8 sb a1, 40(t5)</sub> |
| **`x0_write_enable`**<br><sub>Decoder keeps rd_we for rd = x0, so x0 results are forwarded to consumers</sub> | rv_smoke_test (seed 1) | SVA | <sub>retirement reports a non-zero write to x0</sub> |
| **`redirect_keeps_ifid`**<br><sub>A mispredict flushes ID/EX but not IF/ID: one wrong-path instruction executes</sub> | rv_smoke_test (seed 1) | SVA | <sub>PC continuity: expected 00000200, retired 00000108</sub> |
| **`trap_keeps_exmem`**<br><sub>Trap does not squash the instruction in EX: a younger instruction commits after the trap</sub> | rv_exception_test (seed 1) | SVA | <sub>PC continuity: expected 00000180, retired 0000024c</sub> |
| **`excepting_store_writes`**<br><sub>A store that raises a misaligned exception still issues its memory write</sub> | rv_exception_test (seed 1) | SVA | <sub>memory access issued by an excepting instruction</sub> |
| **`mret_no_mie_restore`**<br><sub>MRET does not restore mstatus.MIE from MPIE</sub> | rv_exception_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #389 (cycle 557), pc=00000570 csrrsi s4, mstatus, 2</sub> |
| **`ro_csr_writable`**<br><sub>Writes to read-only CSRs (mhartid, ...) are not flagged as illegal instructions</sub> | rv_exception_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #425 (cycle 617), pc=000005e0 csrw mhartid, ra</sub> |
| **`sra_is_logical`**<br><sub>Arithmetic right shift implemented as a logical shift</sub> | rv_smoke_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #96 (cycle 112), pc=00000294 srai s7, a2, 0x17</sub> |
| **`lh_sign_bit`**<br><sub>LH sign-extends from bit 7 instead of bit 15</sub> | rv_smoke_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #233 (cycle 274), pc=00000498 lh t1, 70(t5)</sub> |
| **`sh_ignores_offset`**<br><sub>SH always writes byte lanes 0-1, ignoring address bit 1</sub> | rv_smoke_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #75 (cycle 86), pc=00000228 lhu t2, 10(t5)</sub> |
| **`jalr_keeps_lsb`**<br><sub>JALR does not clear bit 0 of the target address</sub> | rv_smoke_test (seed 1) | SVA | <sub>PC misaligned: 00000315</sub> |
| **`no_rf_bypass`**<br><sub>Register file write-before-read bypass removed (distance-3 RAW reads a stale value)</sub> | rv_smoke_test (seed 1) | LOCKSTEP | <sub>RTL/model mismatch at retire #73 (cycle 84), pc=00000220 xori gp, s4, 6</sub> |
| **`bp_counter_wraps`**<br><sub>Branch predictor counter wraps 11 -> 00 instead of saturating (performance-only bug)</sub> | perf gate: qsort | PERF | <sub>CPI 1.201 exceeds budget 1.160</sub> |

What the table shows:

* **Each layer of checking earns its place.** Control-flow bugs (missing
  flush, an instruction committed after a trap, JALR LSB) are caught by SVA
  *at the cycle they happen*, often before the bad value is ever used.
  Data bugs are caught by the lock-step comparison at the first wrong result.
* **`stall_no_operand_recapture` survives the smoke, hazard, exception and
  CSR tests.** Only `rv_mem_stall_test` catches it, because the bug needs a
  data-memory wait state to freeze the pipe while a forwarding source
  retires. Without random wait states this bug would ship.
* **`bp_counter_wraps` is architecturally invisible.** Every result is still
  correct, so no functional checker can see it. It is caught by the **CPI
  budget** on compiled C programs (`sw/cpi_budget.json`): quicksort CPI rose
  from 1.133 to 1.201. Performance bugs need performance checks.


## Running it

Requirements: Verilator ≥ 5.036 (5.054 used here), `z3`, a C++17 compiler,
`riscv64-unknown-elf-gcc` for the directed suites. UVM (IEEE 1800.2-2020 with
the CHIPS Alliance Verilator patches) is fetched by the Makefile at a pinned
revision.

```bash
make sim                                   # build (~3 min, mostly UVM)
make run TEST=rv_hazard_test SEED=7        # one test
make run TEST=rv_smoke_test PLUSARGS=+trace  # print every retired instruction
make riscv-tests                           # official rv32ui + rv32mi
make programs                              # C programs with CPI budget
make regress SEEDS=5                       # all tests x 5 seeds, merged coverage
make bugs                                  # mutation testing
make lint                                  # RTL lint, -Wall
```

The same UVM code is standard IEEE 1800.2. To use a commercial simulator,
compile the same file list with `-ntb_opts uvm` (VCS) or `-uvm` (Xcelium) and
link `dv/iss` as a DPI library.

## Repository layout

```
rtl/                 rv32i_core, decode, ALU, register file, BPU, CSRs (synthesizable SV)
dv/env/              UVM package: config, generator, agents, scoreboard, coverage
dv/tests/            tests
dv/sva/              bound assertions
dv/tb/               interfaces, tb_top
dv/iss/              golden model + DPI bridge (from dpic-golden-model)
sw/                  bare-metal C programs + crt0 + linker script + CPI budgets
riscv-tests-env/     minimal M-mode environment for the official riscv-tests
bugs/                injected-bug catalogue for mutation testing
scripts/             regression, mutation testing, ELF runner, UVM fetch
```

## Related

* [dpic-golden-model](https://github.com/hjsanjana/dpic-golden-model): the reference model, unit-tested and riscv-tests-clean on its own
* [rtl-switching-power](https://github.com/hjsanjana/rtl-switching-power): power analysis of this core's waveforms
* [dv-regression-framework](https://github.com/hjsanjana/dv-regression-framework): the regression runner that drives this environment

## License

MIT
