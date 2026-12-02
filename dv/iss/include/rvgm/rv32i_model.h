// -----------------------------------------------------------------------------
// rvgm - RV32I + Zicsr golden reference model
//
// An instruction-accurate model of the architectural behaviour of the
// rv32i_core RTL: every WARL field, trap cause, trap value and memory mask is
// specified so the RTL retirement trace can be compared field-by-field.
// -----------------------------------------------------------------------------
#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <string>
#include <unordered_map>

namespace rvgm {

// Architectural effects of one retired (or trapped) instruction.
// Field semantics match the RVFI-style trace emitted by the RTL WB stage.
struct Retire {
  uint32_t pc = 0;          // address of the instruction
  uint32_t insn = 0;        // raw instruction bits
  uint32_t next_pc = 0;     // PC of the next instruction to execute
  bool trap = false;        // instruction raised a synchronous exception
  uint32_t trap_cause = 0;  // mcause when trap == true
  uint32_t rd_addr = 0;     // 0 when no register is written
  uint32_t rd_wdata = 0;    // 0 when rd_addr == 0
  uint32_t mem_addr = 0;    // word-aligned address of the access
  uint32_t mem_rmask = 0;   // byte lanes read  (bit i -> byte i of the word)
  uint32_t mem_wmask = 0;   // byte lanes written
  uint32_t mem_rdata = 0;   // full word returned by memory on a load
  uint32_t mem_wdata = 0;   // write data, lane-aligned, unwritten lanes zeroed
};

// Sparse, page-allocated 32-bit address space. Unwritten memory reads as 0.
class SparseMemory {
 public:
  uint32_t read32(uint32_t addr) const;
  void write32(uint32_t addr, uint32_t data, uint32_t wstrb = 0xF);
  void write8(uint32_t addr, uint8_t data);
  void clear() { pages_.clear(); }
  size_t page_count() const { return pages_.size(); }

 private:
  static constexpr uint32_t kPageBits = 12;
  static constexpr uint32_t kWordsPerPage = (1u << kPageBits) / 4;
  using Page = std::array<uint32_t, kWordsPerPage>;
  std::unordered_map<uint32_t, std::unique_ptr<Page>> pages_;
};

class Rv32iModel {
 public:
  // Exception causes (mcause)
  static constexpr uint32_t kExcInsnMisaligned = 0;
  static constexpr uint32_t kExcIllegalInsn = 2;
  static constexpr uint32_t kExcBreakpoint = 3;
  static constexpr uint32_t kExcLoadMisaligned = 4;
  static constexpr uint32_t kExcStoreMisaligned = 6;
  static constexpr uint32_t kExcEcallM = 11;

  // CSR addresses
  static constexpr uint32_t kMstatus = 0x300, kMisa = 0x301, kMtvec = 0x305,
                            kMscratch = 0x340, kMepc = 0x341, kMcause = 0x342,
                            kMtval = 0x343, kMvendorid = 0xF11, kMarchid = 0xF12,
                            kMimpid = 0xF13, kMhartid = 0xF14;
  static constexpr uint32_t kMisaValue = 0x40000100;  // RV32I

  explicit Rv32iModel(uint32_t reset_pc = 0) { reset(reset_pc); }

  // Architectural reset. Memory contents are preserved.
  void reset(uint32_t reset_pc);

  // Execute exactly one instruction and report its architectural effects.
  Retire step();

  uint32_t pc() const { return pc_; }
  uint32_t reg(unsigned i) const { return i ? x_[i & 31] : 0; }
  void set_reg(unsigned i, uint32_t v) { if (i & 31) x_[i & 31] = v; }
  uint64_t instret() const { return instret_; }

  // Side-effect free CSR read; returns false if the CSR does not exist.
  bool read_csr(uint32_t addr, uint32_t& value) const;

  SparseMemory& mem() { return mem_; }
  const SparseMemory& mem() const { return mem_; }

 private:
  static bool csr_exists(uint32_t addr);
  void write_csr(uint32_t addr, uint32_t value);
  void take_trap(Retire& r, uint32_t cause, uint32_t tval);

  SparseMemory mem_;
  std::array<uint32_t, 32> x_{};
  uint32_t pc_ = 0;
  uint64_t instret_ = 0;

  // CSR state
  bool mie_ = false, mpie_ = false;
  uint32_t mtvec_ = 0, mscratch_ = 0, mepc_ = 0, mcause_ = 0, mtval_ = 0;
};

// objdump-style disassembly using ABI register names, e.g. "addi a0, sp, -16".
std::string disasm(uint32_t insn, uint32_t pc = 0);

// Load the PT_LOAD segments of an ELF32 RISC-V executable into memory.
// Returns the entry point; throws std::runtime_error on malformed input.
uint32_t load_elf(SparseMemory& mem, const std::string& path,
                  uint32_t* tohost_addr = nullptr);

}  // namespace rvgm
