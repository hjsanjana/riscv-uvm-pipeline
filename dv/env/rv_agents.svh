// -----------------------------------------------------------------------------
// Memory agent: reactive wait-state responder + data-memory monitor
// RVFI monitor: publishes every retired instruction
// -----------------------------------------------------------------------------

// Drives imem_ready / dmem_ready. Wait states arrive in bursts of random
// length so the pipeline sees both isolated and long back-to-back stalls.
class rv_mem_responder extends uvm_component;
  `uvm_component_utils(rv_mem_responder)

  virtual rv_mem_if vif;
  rv_env_cfg        cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  local function int unsigned next_burst(int unsigned pct);
    if (pct == 0 || $urandom_range(99) >= pct) return 0;
    return $urandom_range(1, cfg.max_stall_burst);
  endfunction

  task run_phase(uvm_phase phase);
    int unsigned ib = 0, db = 0;
    forever begin
      @(vif.drv_cb);
      ib = (ib > 0) ? ib - 1 : next_burst(cfg.imem_stall_pct);
      db = (db > 0) ? db - 1 : next_burst(cfg.dmem_stall_pct);
      vif.drv_cb.imem_ready <= (ib == 0);
      vif.drv_cb.dmem_ready <= (db == 0);
    end
  endtask
endclass : rv_mem_responder


class rv_mem_monitor extends uvm_monitor;
  `uvm_component_utils(rv_mem_monitor)

  virtual rv_mem_if                vif;
  uvm_analysis_port #(rv_mem_txn)  ap;
  int unsigned                     tohost = TOHOST;
  bit [31:0]                       tohost_value;
  uvm_event                        tohost_ev;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
    tohost_ev = new("tohost_ev");
  endfunction

  task run_phase(uvm_phase phase);
    int unsigned waits = 0;
    forever begin
      @(vif.mon_cb);
      if (!vif.mon_cb.rst_n || !vif.mon_cb.dmem_req) begin
        waits = 0;
        continue;
      end
      if (!vif.mon_cb.dmem_ready) begin
        waits++;
        continue;
      end
      begin
        rv_mem_txn t = rv_mem_txn::type_id::create("t");
        t.we          = vif.mon_cb.dmem_we;
        t.addr        = vif.mon_cb.dmem_addr;
        t.wdata       = vif.mon_cb.dmem_wdata;
        t.wstrb       = vif.mon_cb.dmem_wstrb;
        t.rdata       = vif.mon_cb.dmem_rdata;
        t.wait_cycles = waits;
        waits = 0;
        ap.write(t);
        if (t.we && t.addr == (tohost & ~32'h3) && t.wstrb[0] && t.wdata != 0) begin
          tohost_value = t.wdata;
          tohost_ev.trigger();
        end
      end
    end
  endtask
endclass : rv_mem_monitor


class rv_rvfi_monitor extends uvm_monitor;
  `uvm_component_utils(rv_rvfi_monitor)

  virtual rv_rvfi_if                  vif;
  uvm_analysis_port #(rv_retire_txn)  ap;
  longint unsigned                    cycle;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      cycle++;
      if (vif.mon_cb.rst_n && vif.mon_cb.valid) begin
        rv_retire_txn t = rv_retire_txn::type_id::create("t");
        t.cycle      = cycle;
        t.order      = vif.mon_cb.order;
        t.insn       = vif.mon_cb.insn;
        t.trap       = vif.mon_cb.trap;
        t.trap_cause = vif.mon_cb.trap_cause;
        t.pc_rdata   = vif.mon_cb.pc_rdata;
        t.pc_wdata   = vif.mon_cb.pc_wdata;
        t.rd_addr    = vif.mon_cb.rd_addr;
        t.rd_wdata   = vif.mon_cb.rd_wdata;
        t.mem_addr   = vif.mon_cb.mem_addr;
        t.mem_rmask  = vif.mon_cb.mem_rmask;
        t.mem_wmask  = vif.mon_cb.mem_wmask;
        t.mem_rdata  = vif.mon_cb.mem_rdata;
        t.mem_wdata  = vif.mon_cb.mem_wdata;
        ap.write(t);
      end
    end
  endtask
endclass : rv_rvfi_monitor
