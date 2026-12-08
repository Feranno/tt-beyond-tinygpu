// Solution: warps, parts 1-3. Passes warps_1, warps_2 and warps_3.
// Your pipelined core with two warps: two blocks live in the core at once, each with its own
// registers, PCs, LSUs, fetcher, decoder and prefetch. They share the core's four ALUs (one warp
// in EXECUTE per clock) and one instruction port, through a 32-line cache that serves them in turn.
module warps (
  input  logic             clk,
  input  logic             reset,              // the whole core, cache included
  input  logic [1:0]       warp_reset,         // from the dispatcher: this warp is idle
  input  logic [1:0]       start,
  output logic [1:0]       done,
  input  logic [1:0][7:0]  block_id,
  input  logic [1:0][2:0]  thread_count,
  output logic [1:0]       in_execute,         // bit w: warp w is in EXECUTE
  output logic [15:0]      hits,               // fetches answered from the cache

  // Program memory: one port for the whole core
  output logic             program_mem_read_valid,
  output logic [7:0]       program_mem_read_address,
  input  logic             program_mem_read_ready,
  input  logic [15:0]      program_mem_read_data,

  // Data memory: one port per thread, warp w's thread i on port w*4 + i
  output logic [7:0]       data_mem_read_valid,
  output logic [7:0][7:0]  data_mem_read_address,
  input  logic [7:0]       data_mem_read_ready,
  input  logic [7:0][7:0]  data_mem_read_data,
  output logic [7:0]       data_mem_write_valid,
  output logic [7:0][7:0]  data_mem_write_address,
  output logic [7:0][7:0]  data_mem_write_data,
  input  logic [7:0]       data_mem_write_ready
);
  localparam IDLE = 3'd0, FETCH = 3'd1, DECODE = 3'd2, REQUEST = 3'd3,
             WAIT = 3'd4, EXECUTE = 3'd5, UPDATE = 3'd6, DONE = 3'd7;

  // First warp at or after `from` whose bit is set: {found, which}. A function in a continuous
  // assign, not always_comb: Icarus misses changes to vectors set bit by bit from generate blocks.
  function automatic logic [1:0] first_from(input logic [1:0] want, input logic from);
    first_from = 2'b00;
    if (want[from + 1'b1]) first_from = {1'b1, from + 1'b1};
    if (want[from])        first_from = {1'b1, from};
  endfunction

  // ----------------------------------------------------- part 3: the shared cache, in turns
  logic [1:0]       f_valid, f_ready;
  logic [1:0][7:0]  f_address;
  logic [1:0][15:0] f_data;
  logic        busy, owner, cptr, pick, any, hit;
  logic [15:0] line [32];
  logic [7:0]  tag  [32];
  logic [31:0] valid;
  logic [4:0]  index;
  logic [7:0]  want_address;
  assign {any, pick}  = first_from(f_valid & ~f_ready, cptr);   // waiting, and not being answered now
  assign want_address = f_address[pick];
  assign index = want_address[4:0];
  assign hit   = valid[index] && tag[index] == want_address;

  always_ff @(posedge clk) begin
    if (reset) begin
      busy <= 0; owner <= 0; cptr <= 0; valid <= 0; hits <= 0;
      f_ready <= 0; f_data <= 0; program_mem_read_valid <= 0; program_mem_read_address <= 0;
    end else begin
      f_ready <= 0;                                           // ready is a one-clock pulse
      if (!busy) begin
        if (any) begin
          cptr <= pick + 1'b1;                                // the other warp goes first next time
          if (hit) begin
            f_ready[pick] <= 1; f_data[pick] <= line[index]; hits <= hits + 1;
          end else begin
            busy <= 1; owner <= pick;
            program_mem_read_valid <= 1; program_mem_read_address <= want_address;
          end
        end
      end else if (program_mem_read_ready) begin
        busy <= 0; program_mem_read_valid <= 0;
        f_ready[owner] <= 1; f_data[owner] <= program_mem_read_data;
        line[program_mem_read_address[4:0]]  <= program_mem_read_data;
        tag[program_mem_read_address[4:0]]   <= program_mem_read_address;
        valid[program_mem_read_address[4:0]] <= 1;
      end
    end
  end

  // ----------------------------------------------------- part 1: the shared ALUs, one warp at a time
  logic [1:0]           want_exec, grant;
  logic                 eptr;
  logic [1:0]           g, x;
  logic [1:0][1:0]      w_alu_op;
  logic [1:0][3:0][7:0] w_rs, w_rt;
  assign g     = first_from(want_exec, eptr);
  assign grant = g[1] ? 2'b01 << g[0] : 2'b00;
  always_ff @(posedge clk) begin
    if (reset) eptr <= 0;
    else if (g[1]) eptr <= g[0] + 1'b1;
  end

  assign x = first_from(in_execute, 1'b0);                    // the warp in EXECUTE, if any
  logic [1:0]      x_op;
  logic [3:0][7:0] x_rs, x_rt, alu_result;
  logic [3:0][2:0] alu_nzp;
  assign x_op = w_alu_op[x[0]];
  assign x_rs = w_rs[x[0]];
  assign x_rt = w_rt[x[0]];
  for (genvar i = 0; i < 4; i++) begin : alus
    alu alu_inst (.op (x_op), .rs (x_rs[i]), .rt (x_rt[i]), .result (alu_result[i]), .nzp (alu_nzp[i]));
  end

  // ----------------------------------------------------- one copy of your pipelined core per warp
  for (genvar w = 0; w < 2; w++) begin : warp
    logic        wreset;
    assign wreset = reset || warp_reset[w];

    logic [2:0]  core_state;
    logic [7:0]  current_pc;
    logic [1:0]  fetcher_state;
    logic [15:0] instruction, f_instr, pf_instr;
    logic [3:0]  lsu_busy;
    logic [3:0][7:0] next_pc;
    logic [1:0]  pf_state;
    logic [7:0]  pf_pc, fa;
    logic        pf_valid, use_pf, fv;

    logic fetch_stage, decode_stage, request_stage, execute_stage, update_stage;
    assign fetch_stage   = core_state == FETCH;
    assign decode_stage  = core_state == DECODE;
    assign request_stage = core_state == REQUEST;
    assign execute_stage = core_state == EXECUTE;
    assign update_stage  = core_state == UPDATE;
    assign want_exec[w]  = core_state == WAIT && lsu_busy == 0;
    assign in_execute[w] = execute_stage;

    assign f_valid[w]   = fv || pf_valid;
    assign f_address[w] = pf_valid ? pf_pc : fa;
    assign instruction  = use_pf ? pf_instr : f_instr;

    logic [3:0] rd_addr, rs_addr, rt_addr;
    logic [7:0] immediate;
    logic [2:0] nzp;
    logic       reg_write_enable, mem_read_enable, mem_write_enable, nzp_write_enable, branch, ret;
    logic [1:0] reg_src, alu_op;
    assign w_alu_op[w] = alu_op;

    // Divergence (step 13): a PC per thread; the warp runs the lowest.
    logic [3:0][7:0] tpc, new_tpc;
    logic [3:0]      live, active, new_live;
    logic [7:0]      lowest;
    logic            finish;
    for (genvar i = 0; i < 4; i++) begin : mask
      assign active[i]   = live[i] && tpc[i] == current_pc;
      assign new_tpc[i]  = active[i] ? next_pc[i] : tpc[i];
      assign new_live[i] = live[i] && !(active[i] && ret);
    end
    always_comb begin
      lowest = 8'hFF;
      for (int i = 0; i < 4; i++)
        if (new_live[i] && new_tpc[i] < lowest) lowest = new_tpc[i];
    end
    assign finish = new_live == 0;

    always_ff @(posedge clk) begin
      if (wreset) begin
        core_state <= IDLE; current_pc <= 0; done[w] <= 0; live <= 0; tpc <= 0;
        use_pf <= 0; pf_state <= 0; pf_pc <= 0; pf_instr <= 0; pf_valid <= 0;
      end else begin
        if (pf_state == 1 && f_ready[w]) begin pf_valid <= 0; pf_instr <= f_data[w]; pf_state <= 2; end
        case (core_state)
          IDLE:
            if (start[w]) begin
              core_state <= FETCH; tpc <= 0;
              for (int i = 0; i < 4; i++) live[i] <= i < thread_count[w];
            end
          FETCH:
            if (pf_state == 2 && pf_pc == current_pc) begin use_pf <= 1; core_state <= DECODE; end
            else if (pf_state == 2) pf_state <= 0;
            else if (fetcher_state == 2) begin use_pf <= 0; core_state <= DECODE; end
          DECODE: begin
            core_state <= REQUEST;
            if (use_pf) pf_state <= 0;
          end
          REQUEST: begin
            core_state <= WAIT;
            if (!ret && pf_state == 0) begin pf_state <= 1; pf_valid <= 1; pf_pc <= current_pc + 1; end
          end
          WAIT:    if (grant[w]) core_state <= EXECUTE;       // part 1: wait for the ALUs too
          EXECUTE: core_state <= UPDATE;
          UPDATE: begin
            live <= new_live; tpc <= new_tpc;
            if (finish) begin done[w] <= 1; core_state <= DONE; end
            else begin
              current_pc <= lowest;
              if (pf_state == 2 && pf_pc == lowest) begin use_pf <= 1; core_state <= DECODE; end
              else core_state <= FETCH;
            end
          end
          DONE: ;
          default: core_state <= IDLE;
        endcase
      end
    end

    fetcher fetcher_inst (
      .clk, .reset (wreset), .fetch (fetch_stage && pf_state == 0), .decode (decode_stage), .current_pc,
      .mem_read_valid (fv), .mem_read_address (fa),
      .mem_read_ready (f_ready[w] && pf_state != 1), .mem_read_data (f_data[w]),
      .fetcher_state, .instruction (f_instr)
    );

    decoder decoder_inst (
      .clk, .reset (wreset), .decode (decode_stage), .instruction,
      .rd_addr, .rs_addr, .rt_addr, .immediate, .nzp,
      .reg_write_enable, .reg_src, .mem_read_enable, .mem_write_enable,
      .nzp_write_enable, .alu_op, .branch, .ret
    );

    for (genvar i = 0; i < 4; i++) begin : thread
      localparam int P = w * 4 + i;                           // this thread's data port
      logic       enable;
      logic [7:0] rs_data, rt_data, result, lsu_out, write_data;
      logic [2:0] flags_in;
      logic [1:0] lsu_state;

      // Part 2: the ALUs work for this warp only in its EXECUTE; keep their answer for UPDATE.
      always_ff @(posedge clk) begin
        if (wreset) begin result <= 0; flags_in <= 0; end
        else if (execute_stage) begin result <= alu_result[i]; flags_in <= alu_nzp[i]; end
      end

      assign enable      = active[i];
      assign lsu_busy[i] = lsu_state == 1 || lsu_state == 2;
      assign w_rs[w][i]  = rs_data;
      assign w_rt[w][i]  = rt_data;
      assign write_data  = reg_src == 1 ? lsu_out : reg_src == 2 ? immediate : result;

      registers registers_inst (
        .clk, .reset (wreset),
        .write_en (update_stage && reg_write_enable && enable),
        .rd (rd_addr), .write_data, .rs (rs_addr), .rs_data, .rt (rt_addr), .rt_data,
        .block_idx (block_id[w]), .block_dim (8'd4), .thread_idx (8'(i))
      );

      lsu lsu_inst (
        .clk, .reset (wreset), .enable, .request (request_stage), .update (update_stage),
        .mem_read_enable, .mem_write_enable, .lsu_state,
        .rs_data, .rt_data, .lsu_out,
        .mem_read_valid (data_mem_read_valid[P]), .mem_read_address (data_mem_read_address[P]),
        .mem_read_ready (data_mem_read_ready[P]), .mem_read_data (data_mem_read_data[P]),
        .mem_write_valid (data_mem_write_valid[P]), .mem_write_address (data_mem_write_address[P]),
        .mem_write_data (data_mem_write_data[P]), .mem_write_ready (data_mem_write_ready[P])
      );

      pc pc_inst (
        .clk, .reset (wreset), .enable, .execute (execute_stage), .update (update_stage),
        .current_pc, .next_pc (next_pc[i]),
        .nzp_write_enable, .alu_nzp (flags_in), .flags (),
        .branch, .nzp, .target (immediate)
      );
    end
  end
endmodule
