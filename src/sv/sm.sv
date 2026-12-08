// A core with the beyond-tiny-gpu changes (a "streaming multiprocessor"). gpu.sv uses it instead
// of core.sv when any of these is on:
//   WARPS > 1     several blocks (warps) live in the core at once, each with its own registers,
//                 PCs, LSUs, fetcher and decoded instruction. They share the core's 4 ALUs:
//                 one warp executes per clock, picked round-robin among the warps that are ready.
//   ICACHE_LINES  an instruction cache in front of the core's program memory port (icache.sv).
//   DIVERGE       each thread keeps its own PC. The warp runs the lowest PC among its live threads;
//                 threads at another PC are masked off (no register, memory or flag writes) and
//                 catch up later. A thread leaves at RET; the warp is done when all have left.
//   PIPELINE      while an instruction waits and executes, the warp fetches the next one (pc + 1).
//                 If that is where the warp goes, it skips FETCH and decodes it straight away.
// With all three off it behaves clock for clock like core.sv (checked on the nine programs).
module sm
  import gpu_pkg::*;
#(
  parameter int DATA_BITS         = 8,
  parameter int DATA_ADDR_BITS    = 8,
  parameter int PROGRAM_ADDR_BITS = 8,
  parameter int PROGRAM_BITS      = 16,
  parameter int THREADS_PER_BLOCK = 4,
  parameter int WARPS             = 1,
  parameter int ICACHE_LINES      = 0,
  parameter bit DIVERGE           = 0,
  parameter bit PIPELINE          = 0,
  localparam int T                = THREADS_PER_BLOCK,
  localparam int COUNT_BITS       = $clog2(THREADS_PER_BLOCK) + 1,
  localparam int W_BITS           = WARPS > 1 ? $clog2(WARPS) : 1
) (
  input  logic                                  clk,
  input  logic                                  reset,         // whole core (cache included)
  input  logic [WARPS-1:0]                      warp_reset,    // from the dispatcher: this warp slot is idle
  input  logic [WARPS-1:0]                      start,
  output logic [WARPS-1:0]                      done,
  input  logic [WARPS-1:0][DATA_BITS-1:0]       block_id,
  input  logic [WARPS-1:0][COUNT_BITS-1:0]      thread_count,

  output logic                         program_mem_read_valid,
  output logic [PROGRAM_ADDR_BITS-1:0] program_mem_read_address,
  input  logic                         program_mem_read_ready,
  input  logic [PROGRAM_BITS-1:0]      program_mem_read_data,

  output logic [WARPS*T-1:0]                     data_mem_read_valid,
  output logic [WARPS*T-1:0][DATA_ADDR_BITS-1:0] data_mem_read_address,
  input  logic [WARPS*T-1:0]                     data_mem_read_ready,
  input  logic [WARPS*T-1:0][DATA_BITS-1:0]      data_mem_read_data,
  output logic [WARPS*T-1:0]                     data_mem_write_valid,
  output logic [WARPS*T-1:0][DATA_ADDR_BITS-1:0] data_mem_write_address,
  output logic [WARPS*T-1:0][DATA_BITS-1:0]      data_mem_write_data,
  input  logic [WARPS*T-1:0]                     data_mem_write_ready
);

  // ------------------------------------------------ what the warps share
  logic [WARPS-1:0]                        f_valid, f_ready;
  logic [WARPS-1:0][PROGRAM_ADDR_BITS-1:0] f_address;
  logic [WARPS-1:0][PROGRAM_BITS-1:0]      f_data;
  logic [31:0]                             icache_hits;

  icache #(.WARPS(WARPS), .LINES(ICACHE_LINES), .PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .PROGRAM_BITS(PROGRAM_BITS)) icache_inst (
    .clk, .reset, .f_valid, .f_address, .f_ready, .f_data,
    .m_valid (program_mem_read_valid), .m_address (program_mem_read_address),
    .m_ready (program_mem_read_ready), .m_data (program_mem_read_data), .hits (icache_hits)
  );

  // Per-warp signals the shared ALUs need, gathered into packed arrays.
  logic [WARPS-1:0]                     want_exec, in_exec;
  logic [WARPS-1:0][1:0]                w_alu_op;
  logic [WARPS-1:0]                     w_alu_cmp, w_math;
  logic [WARPS-1:0][T-1:0]              w_active;
  logic [WARPS-1:0][T-1:0][DATA_BITS-1:0] w_rs, w_rt;

  // One warp may enter EXECUTE per clock: round-robin among the warps whose operands are ready.
  logic [WARPS-1:0]  grant;
  logic [W_BITS-1:0] ptr;
  // A function in a continuous assign, not always_comb: Icarus misses changes to want_exec there,
  // because its bits are driven from separate generate blocks.
  function automatic logic [W_BITS:0] first_from(input logic [WARPS-1:0] want, input logic [W_BITS-1:0] from);
    first_from = '0;
    for (int k = WARPS - 1; k >= 0; k--)
      if (want[(int'(from) + k) % WARPS]) first_from = {1'b1, W_BITS'((int'(from) + k) % WARPS)};
  endfunction
  logic [W_BITS:0] g;
  assign g     = first_from(want_exec, ptr);
  assign grant = g[W_BITS] ? WARPS'(1) << g[W_BITS-1:0] : '0;
  always_ff @(posedge clk) begin
    if (reset) ptr <= '0;
    else for (int w = 0; w < WARPS; w++) if (grant[w]) ptr <= W_BITS'((w + 1) % WARPS);
  end

  // The shared ALUs: inputs from whichever warp is in EXECUTE (at most one).
  logic [1:0]                 x_op;
  logic                       x_cmp, x_any, x_math;   // x_math: the executing instruction uses the ALUs (for reports)
  logic [T-1:0]               x_en;
  logic [T-1:0][DATA_BITS-1:0] x_rs, x_rt;
  // At most one warp is in EXECUTE; x picks its inputs (same function, from warp 0).
  logic [W_BITS:0] x;
  assign x      = first_from(in_exec, '0);
  assign x_any  = |in_exec;
  assign x_op   = x_any ? w_alu_op[x[W_BITS-1:0]]  : '0;
  assign x_cmp  = x_any ? w_alu_cmp[x[W_BITS-1:0]] : 1'b0;
  assign x_en   = x_any ? w_active[x[W_BITS-1:0]]  : '0;
  assign x_rs   = x_any ? w_rs[x[W_BITS-1:0]]      : '0;
  assign x_rt   = x_any ? w_rt[x[W_BITS-1:0]]      : '0;
  assign x_math = x_any ? w_math[x[W_BITS-1:0]]    : 1'b0;
  logic [T-1:0][DATA_BITS-1:0] alu_out;
  for (genvar i = 0; i < T; i++) begin : alus
    logic [DATA_BITS-1:0] out_i;
    alu #(.DATA_BITS(DATA_BITS)) alu_inst (
      .clk, .reset, .enable (x_en[i]), .execute (x_any),
      .alu_op (alu_op_t'(x_op)), .alu_cmp (x_cmp), .rs (x_rs[i]), .rt (x_rt[i]), .alu_out (out_i)
    );
    assign alu_out[i] = out_i;
  end

  // For the bench (see the end of the file): every warp's stage, and warp 0's values.
  core_state_t [WARPS-1:0]      warp_state;
  core_state_t                  core_state;
  logic [PROGRAM_ADDR_BITS-1:0] current_pc, w0_pc;
  logic [PROGRAM_BITS-1:0]      instruction, w0_instruction;
  logic [T-1:0][DATA_BITS-1:0]  t0_rs, t0_rt, t0_alu, t0_lsu;

  // ------------------------------------------------ one context per warp
  for (genvar w = 0; w < WARPS; w++) begin : warp
    logic        wreset, wdone;
    assign wreset  = reset || warp_reset[w];
    assign done[w] = wdone;

    core_state_t                  core_state;
    fetcher_state_t               fetcher_state;
    logic [PROGRAM_ADDR_BITS-1:0] current_pc;
    logic [PROGRAM_BITS-1:0]      instruction;          // the word this warp is running
    logic [T-1:0]                 lsu_busy, en, live, active;
    logic [T-1:0][PROGRAM_ADDR_BITS-1:0] next_pc, tpc;
    logic [PROGRAM_BITS-1:0]      f_instr, ir;          // fetcher's word; the word being run (latched at DECODE)
    logic                         fv, use_pf;
    logic [PROGRAM_ADDR_BITS-1:0] fa;
    // Prefetch (PIPELINE): pf_state 0 idle, 1 fetching pf_pc, 2 holding pf_instr for pf_pc.
    logic [1:0]                   pf_state;
    logic [PROGRAM_ADDR_BITS-1:0] pf_pc;
    logic [PROGRAM_BITS-1:0]      pf_instr;
    logic                         pf_valid;

    logic fetch_stage, decode_stage, request_stage, execute_stage, update_stage;
    assign fetch_stage   = (core_state == CORE_FETCH);
    assign decode_stage  = (core_state == CORE_DECODE);
    assign request_stage = (core_state == CORE_REQUEST);
    assign execute_stage = (core_state == CORE_EXECUTE);
    assign update_stage  = (core_state == CORE_UPDATE);
    assign want_exec[w]  = (core_state == CORE_WAIT) && (lsu_busy == '0);
    assign warp_state[w] = core_state;
    assign in_exec[w]    = execute_stage;
    assign instruction = decode_stage ? (use_pf ? pf_instr : f_instr) : ir;
    assign f_valid[w]   = fv || pf_valid;
    assign f_address[w] = pf_valid ? pf_pc : fa;

    logic [3:0]  rd_addr, rs_addr, rt_addr;
    logic [7:0]  immediate;
    logic [2:0]  nzp;
    logic        reg_write_enable, mem_read_enable, mem_write_enable, nzp_write_enable, alu_cmp, branch, ret;
    reg_src_t    reg_src;
    alu_op_t     alu_op;
    assign w_alu_op[w]  = alu_op;
    assign w_alu_cmp[w] = alu_cmp;
    assign w_active[w]  = active;
    assign w_math[w]    = instruction[15:12] >= 4'd2 && instruction[15:12] <= 4'd6;   // CMP ADD SUB MUL DIV
    if (w == 0) begin : w0
      assign w0_pc = current_pc; assign w0_instruction = instruction;
    end

    // Which lanes run this instruction: all enabled lanes, or (DIVERGE) the live lanes at the lowest PC.
    for (genvar i = 0; i < T; i++) begin : mask
      assign en[i]     = (i < thread_count[w]);
      assign active[i] = DIVERGE ? (live[i] && tpc[i] == current_pc) : en[i];
    end

    // Where the warp goes after UPDATE, and whether it is finished.
    logic [T-1:0]                        new_live;
    logic [T-1:0][PROGRAM_ADDR_BITS-1:0] new_tpc;
    logic [PROGRAM_ADDR_BITS-1:0]        lowest;
    logic                                finish;
    always_comb begin
      lowest = '1;
      for (int i = 0; i < T; i++) begin
        new_tpc[i]  = active[i] ? next_pc[i] : tpc[i];
        new_live[i] = live[i] && !(active[i] && ret);
        if (new_live[i] && new_tpc[i] < lowest) lowest = new_tpc[i];
      end
      finish = DIVERGE ? (new_live == '0) : ret;
      if (!DIVERGE) lowest = next_pc[0];
    end

    // The scheduler: scheduler.sv's six stages, plus waiting for the ALUs and the divergence bookkeeping.
    always_ff @(posedge clk) begin
      if (wreset) begin
        core_state <= CORE_IDLE; current_pc <= '0; wdone <= 1'b0; live <= '0; tpc <= '0;
        ir <= '0; use_pf <= 1'b0; pf_state <= 2'd0; pf_pc <= '0; pf_instr <= '0; pf_valid <= 1'b0;
      end else begin
        // the prefetch's own handshake on the warp's instruction port
        if (pf_state == 2'd1 && f_ready[w]) begin pf_valid <= 1'b0; pf_instr <= f_data[w]; pf_state <= 2'd2; end
        case (core_state)
          CORE_IDLE:    if (start[w]) begin core_state <= CORE_FETCH; live <= en; tpc <= '0; end
          CORE_FETCH:
            if (PIPELINE && pf_state == 2'd2 && pf_pc == current_pc) begin use_pf <= 1'b1; core_state <= CORE_DECODE; end
            else if (PIPELINE && pf_state == 2'd2) pf_state <= 2'd0;            // fetched the wrong one: drop it
            else if (fetcher_state == FETCH_FETCHED) begin use_pf <= 1'b0; core_state <= CORE_DECODE; end
          CORE_DECODE: begin
            ir <= instruction; core_state <= CORE_REQUEST;
            if (use_pf) pf_state <= 2'd0;
          end
          CORE_REQUEST: begin
            core_state <= CORE_WAIT;
            if (PIPELINE && !ret && pf_state == 2'd0) begin           // never after RET: the slot may get a new block
              pf_state <= 2'd1; pf_valid <= 1'b1; pf_pc <= current_pc + 1'b1;
            end
          end
          CORE_WAIT:    if (grant[w]) core_state <= CORE_EXECUTE;
          CORE_EXECUTE: core_state <= CORE_UPDATE;
          CORE_UPDATE: begin
            live <= new_live; tpc <= new_tpc;
            if (finish) begin wdone <= 1'b1; core_state <= CORE_DONE; end
            else begin
              current_pc <= lowest;
              if (PIPELINE && pf_state == 2'd2 && pf_pc == lowest) begin use_pf <= 1'b1; core_state <= CORE_DECODE; end
              else core_state <= CORE_FETCH;
            end
          end
          CORE_DONE:    ;
          default:      core_state <= CORE_IDLE;
        endcase
      end
    end

    fetcher #(.PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .PROGRAM_BITS(PROGRAM_BITS)) fetcher_inst (
      .clk, .reset (wreset), .fetch (fetch_stage && pf_state == 2'd0), .decode (decode_stage), .current_pc,
      .mem_read_valid (fv), .mem_read_address (fa),
      .mem_read_ready (f_ready[w] && pf_state != 2'd1), .mem_read_data (f_data[w]),
      .fetcher_state, .instruction (f_instr)
    );

    decoder decoder_inst (
      .clk, .reset (wreset), .decode (decode_stage), .instruction,
      .rd_addr, .rs_addr, .rt_addr, .immediate, .nzp,
      .reg_write_enable, .reg_src, .mem_read_enable, .mem_write_enable,
      .nzp_write_enable, .alu_op, .alu_cmp, .branch, .ret
    );

    for (genvar i = 0; i < T; i++) begin : thread
      localparam int P = w * T + i;
      logic [DATA_BITS-1:0] rs_data, rt_data, lsu_out, alu_res;
      lsu_state_t           lsu_state;
      logic [PROGRAM_ADDR_BITS-1:0] npc;
      assign alu_res     = alu_out[i];
      assign lsu_busy[i] = (lsu_state == LSU_REQUESTING) || (lsu_state == LSU_WAITING);
      assign w_rs[w][i]  = rs_data;
      assign w_rt[w][i]  = rt_data;
      assign next_pc[i]  = npc;
      if (w == 0) begin : w0
        assign t0_rs[i] = rs_data; assign t0_rt[i] = rt_data; assign t0_alu[i] = alu_res; assign t0_lsu[i] = lsu_out;
      end

      registers #(.THREADS_PER_BLOCK(T), .THREAD_ID(i), .DATA_BITS(DATA_BITS)) registers_inst (
        .clk, .reset (wreset), .enable (active[i]), .block_id (block_id[w]),
        .request (request_stage), .update (update_stage),
        .rd_addr, .rs_addr, .rt_addr, .reg_write_enable, .reg_src,
        .immediate (DATA_BITS'(immediate)), .alu_out (alu_res), .lsu_out, .rs_data, .rt_data
      );

      lsu #(.DATA_BITS(DATA_BITS), .DATA_ADDR_BITS(DATA_ADDR_BITS)) lsu_inst (
        .clk, .reset (wreset), .enable (active[i]), .request (request_stage), .update (update_stage),
        .mem_read_enable, .mem_write_enable, .rs_data, .rt_data,
        .mem_read_valid (data_mem_read_valid[P]), .mem_read_address (data_mem_read_address[P]),
        .mem_read_ready (data_mem_read_ready[P]), .mem_read_data (data_mem_read_data[P]),
        .mem_write_valid (data_mem_write_valid[P]), .mem_write_address (data_mem_write_address[P]),
        .mem_write_data (data_mem_write_data[P]), .mem_write_ready (data_mem_write_ready[P]),
        .lsu_state, .lsu_out
      );

      pc #(.PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .DATA_BITS(DATA_BITS)) pc_inst (
        .clk, .reset (wreset), .enable (active[i]), .execute (execute_stage), .update (update_stage),
        .branch, .nzp, .target (PROGRAM_ADDR_BITS'(immediate)), .nzp_write_enable,
        .alu_out (alu_res), .current_pc, .next_pc (npc)
      );
    end
  end

  // For the bench's trace and stage counts: warp 0 under the names core.sv uses. Plain signals,
  // not references into the generate blocks, so synthesis tools accept them.
  assign core_state  = core_state_t'(warp_state[0]);
  assign current_pc  = w0_pc;
  assign instruction = w0_instruction;
  for (genvar i = 0; i < T; i++) begin : thread
    logic [DATA_BITS-1:0] rs_data, rt_data, alu_out, lsu_out;
    assign rs_data = t0_rs[i];
    assign rt_data = t0_rt[i];
    assign alu_out = t0_alu[i];
    assign lsu_out = t0_lsu[i];
  end
endmodule
