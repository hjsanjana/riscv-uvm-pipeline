// -----------------------------------------------------------------------------
// rv32i_bpu.sv - Branch prediction unit
//   Direct-mapped BTB with a 2-bit saturating counter per entry.
//   * Lookup in IF with the fetch PC: predict taken iff BTB hit && ctr[1].
//   * Update from EX when a control-transfer instruction resolves.
//   * Entries are allocated only on taken outcomes (not-taken branches that
//     miss in the BTB are already predicted correctly by fall-through).
//   The predictor holds no architectural state: a wrong prediction only costs
//   cycles, so it is a deliberate target for the UVM misprediction tests.
// -----------------------------------------------------------------------------
module rv32i_bpu #(
  parameter int unsigned ENTRIES = 16,
  parameter bit          ENABLE  = 1'b1
) (
  input  logic        clk,
  input  logic        rst_n,
  // Prediction (IF)
  input  logic [31:0] if_pc,
  output logic        pred_taken,
  output logic [31:0] pred_target,
  // Update (EX)
  input  logic        upd_valid,
  input  logic [31:0] upd_pc,
  input  logic        upd_taken,
  input  logic [31:0] upd_target
);
  localparam int unsigned IDX_W = $clog2(ENTRIES);
  localparam int unsigned TAG_W = 32 - IDX_W - 2;

  logic             valid_q  [ENTRIES];
  logic [TAG_W-1:0] tag_q    [ENTRIES];
  logic [31:0]      target_q [ENTRIES];
  logic [1:0]       ctr_q    [ENTRIES];

  logic [IDX_W-1:0] if_idx, upd_idx;
  logic [TAG_W-1:0] if_tag, upd_tag;
  logic             if_hit, upd_hit;

  assign if_idx  = if_pc[IDX_W+1:2];
  assign if_tag  = if_pc[31:IDX_W+2];
  assign upd_idx = upd_pc[IDX_W+1:2];
  assign upd_tag = upd_pc[31:IDX_W+2];

  assign if_hit  = valid_q[if_idx]  && (tag_q[if_idx]  == if_tag);
  assign upd_hit = valid_q[upd_idx] && (tag_q[upd_idx] == upd_tag);

  // PCs are word aligned; bits [1:0] carry no information
  logic unused_pc_lsbs;
  assign unused_pc_lsbs = ^{if_pc[1:0], upd_pc[1:0]};

  assign pred_taken  = ENABLE && if_hit && ctr_q[if_idx][1];
  assign pred_target = target_q[if_idx];

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      for (int i = 0; i < ENTRIES; i++) begin
        valid_q[i]  <= 1'b0;
        tag_q[i]    <= '0;
        target_q[i] <= '0;
        ctr_q[i]    <= 2'b01;
      end
    end else if (ENABLE && upd_valid) begin
      if (upd_hit) begin
        if (upd_taken) begin
          if (ctr_q[upd_idx] != 2'b11) ctr_q[upd_idx] <= ctr_q[upd_idx] + 2'd1;
          target_q[upd_idx] <= upd_target;
        end else if (ctr_q[upd_idx] != 2'b00) begin
          ctr_q[upd_idx] <= ctr_q[upd_idx] - 2'd1;
        end
      end else if (upd_taken) begin
        valid_q[upd_idx]  <= 1'b1;
        tag_q[upd_idx]    <= upd_tag;
        target_q[upd_idx] <= upd_target;
        ctr_q[upd_idx]    <= 2'b10;              // weakly taken
      end
    end
  end
endmodule : rv32i_bpu
