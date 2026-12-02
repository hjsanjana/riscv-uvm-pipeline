// -----------------------------------------------------------------------------
// rv_env - memory agent + RVFI monitor + lock-step scoreboard + coverage
// -----------------------------------------------------------------------------
class rv_env extends uvm_env;
  `uvm_component_utils(rv_env)

  rv_env_cfg        cfg;
  rv_mem_responder  mem_resp;
  rv_mem_monitor    mem_mon;
  rv_rvfi_monitor   rvfi_mon;
  rv_scoreboard     sb;
  rv_coverage       cov;

  virtual rv_mem_if   mem_vif;
  virtual rv_rvfi_if  rvfi_vif;
  virtual rv_probe_if probe_vif;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(rv_env_cfg)::get(this, "", "cfg", cfg))
      `uvm_fatal("CFG", "rv_env_cfg not set")
    if (!uvm_config_db#(virtual rv_mem_if)::get(this, "", "mem_vif", mem_vif))
      `uvm_fatal("VIF", "mem_vif not set")
    if (!uvm_config_db#(virtual rv_rvfi_if)::get(this, "", "rvfi_vif", rvfi_vif))
      `uvm_fatal("VIF", "rvfi_vif not set")
    if (!uvm_config_db#(virtual rv_probe_if)::get(this, "", "probe_vif", probe_vif))
      `uvm_fatal("VIF", "probe_vif not set")

    mem_resp = rv_mem_responder::type_id::create("mem_resp", this);
    mem_mon  = rv_mem_monitor  ::type_id::create("mem_mon",  this);
    rvfi_mon = rv_rvfi_monitor ::type_id::create("rvfi_mon", this);
    sb       = rv_scoreboard   ::type_id::create("sb",       this);
    cov      = rv_coverage     ::type_id::create("cov",      this);

    mem_resp.vif = mem_vif;  mem_resp.cfg = cfg;
    mem_mon.vif  = mem_vif;
    rvfi_mon.vif = rvfi_vif;
    sb.cfg       = cfg;      sb.mem_vif = mem_vif;
    cov.vif      = probe_vif;
  endfunction

  function void connect_phase(uvm_phase phase);
    rvfi_mon.ap.connect(sb.analysis_export);
    rvfi_mon.ap.connect(cov.analysis_export);
  endfunction
endclass : rv_env
