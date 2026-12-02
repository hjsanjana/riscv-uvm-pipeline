// -----------------------------------------------------------------------------
// rvgm_dpi_pkg.sv - SystemVerilog side of the rvgm DPI-C bridge
// -----------------------------------------------------------------------------
package rvgm_dpi_pkg;

  import "DPI-C" function chandle      rvgm_new      (input int unsigned reset_pc);
  import "DPI-C" function void         rvgm_free     (input chandle h);
  import "DPI-C" function void         rvgm_reset    (input chandle h, input int unsigned reset_pc);
  import "DPI-C" function void         rvgm_mem_write(input chandle h, input int unsigned addr,
                                                      input int unsigned data, input int unsigned wstrb);
  import "DPI-C" function int unsigned rvgm_mem_read (input chandle h, input int unsigned addr);
  import "DPI-C" function int          rvgm_load_elf (input chandle h, input string path,
                                                      output int unsigned entry,
                                                      output int unsigned tohost);
  import "DPI-C" function void         rvgm_step     (input chandle h,
                                                      output int unsigned pc,
                                                      output int unsigned insn,
                                                      output int unsigned next_pc,
                                                      output bit          trap,
                                                      output int unsigned trap_cause,
                                                      output int unsigned rd_addr,
                                                      output int unsigned rd_wdata,
                                                      output int unsigned mem_addr,
                                                      output int unsigned mem_rmask,
                                                      output int unsigned mem_wmask,
                                                      output int unsigned mem_rdata,
                                                      output int unsigned mem_wdata);
  import "DPI-C" function int unsigned rvgm_get_reg  (input chandle h, input int idx);
  import "DPI-C" function void         rvgm_set_reg  (input chandle h, input int idx,
                                                      input int unsigned value);
  import "DPI-C" function int unsigned rvgm_get_pc   (input chandle h);
  import "DPI-C" function longint unsigned rvgm_get_instret(input chandle h);
  import "DPI-C" function int unsigned rvgm_get_csr  (input chandle h, input int unsigned addr);
  import "DPI-C" function string       rvgm_disasm   (input int unsigned insn, input int unsigned pc);

endpackage : rvgm_dpi_pkg
