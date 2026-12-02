// -----------------------------------------------------------------------------
// rvgm_dpi.cc - SystemVerilog DPI-C bridge for the rvgm golden model
//
// Every model instance is an opaque chandle owned by the testbench, so several
// harts (or several independent checkers) can coexist in one simulation.
// The matching SystemVerilog imports live in sv/rvgm_dpi_pkg.sv.
// -----------------------------------------------------------------------------
#include <cstdint>
#include <exception>
#include <cstdio>
#include <string>

#include "rvgm/rv32i_model.h"

#if __has_include(<svdpi.h>)
#include <svdpi.h>
#else
typedef uint8_t svBit;
#endif

using rvgm::Rv32iModel;

namespace {
Rv32iModel* M(void* h) { return static_cast<Rv32iModel*>(h); }
}  // namespace

extern "C" {

void* rvgm_new(uint32_t reset_pc) { return new Rv32iModel(reset_pc); }

void rvgm_free(void* h) { delete M(h); }

void rvgm_reset(void* h, uint32_t reset_pc) { M(h)->reset(reset_pc); }

void rvgm_mem_write(void* h, uint32_t addr, uint32_t data, uint32_t wstrb) {
  M(h)->mem().write32(addr & ~3u, data, wstrb);
}

uint32_t rvgm_mem_read(void* h, uint32_t addr) { return M(h)->mem().read32(addr & ~3u); }

// Returns 0 on success; entry and tohost (0 if absent) are written back.
int rvgm_load_elf(void* h, const char* path, uint32_t* entry, uint32_t* tohost) {
  try {
    uint32_t th = 0;
    *entry = rvgm::load_elf(M(h)->mem(), path, &th);
    *tohost = th;
    return 0;
  } catch (const std::exception& e) {
    std::fprintf(stderr, "rvgm_load_elf: %s\n", e.what());
    return 1;
  }
}

void rvgm_step(void* h, uint32_t* pc, uint32_t* insn, uint32_t* next_pc, svBit* trap,
               uint32_t* trap_cause, uint32_t* rd_addr, uint32_t* rd_wdata,
               uint32_t* mem_addr, uint32_t* mem_rmask, uint32_t* mem_wmask,
               uint32_t* mem_rdata, uint32_t* mem_wdata) {
  const rvgm::Retire r = M(h)->step();
  *pc = r.pc;
  *insn = r.insn;
  *next_pc = r.next_pc;
  *trap = r.trap ? 1 : 0;
  *trap_cause = r.trap_cause;
  *rd_addr = r.rd_addr;
  *rd_wdata = r.rd_wdata;
  *mem_addr = r.mem_addr;
  *mem_rmask = r.mem_rmask;
  *mem_wmask = r.mem_wmask;
  *mem_rdata = r.mem_rdata;
  *mem_wdata = r.mem_wdata;
}

uint32_t rvgm_get_reg(void* h, int idx) { return M(h)->reg(static_cast<unsigned>(idx)); }

void rvgm_set_reg(void* h, int idx, uint32_t value) { M(h)->set_reg(static_cast<unsigned>(idx), value); }

uint32_t rvgm_get_pc(void* h) { return M(h)->pc(); }

uint64_t rvgm_get_instret(void* h) { return M(h)->instret(); }

uint32_t rvgm_get_csr(void* h, uint32_t addr) {
  uint32_t v = 0;
  M(h)->read_csr(addr, v);
  return v;
}

const char* rvgm_disasm(uint32_t insn, uint32_t pc) {
  static thread_local std::string buf;
  buf = rvgm::disasm(insn, pc);
  return buf.c_str();
}

}  // extern "C"
