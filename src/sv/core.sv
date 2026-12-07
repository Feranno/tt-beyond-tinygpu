// Core: one block of threads. Wiring only: shared scheduler, fetcher, decoder,
// plus registers, ALU, LSU and PC per thread.
// Guide: docs/modules/core.md
module core
  import gpu_pkg::*;
#(
  parameter int DATA_BITS         = 8,   // width of data
  parameter int DATA_ADDR_BITS    = 8,   // width of a data memory address
  parameter int PROGRAM_ADDR_BITS = 8,   // width of an instruction address
  parameter int PROGRAM_BITS      = 16,  // width of an instruction
  parameter int THREADS_PER_BLOCK = 4,   // thread lanes in this core
  localparam int COUNT_BITS       = $clog2(THREADS_PER_BLOCK) + 1
) (
  input  logic                         clk,          // clock
  input  logic                         reset,        // 1 = wipe the core (between blocks)
  input  logic                         start,        // from the dispatcher: run the block
  output logic                         done,         // to the dispatcher: block finished

  input  logic [DATA_BITS-1:0]         block_id,     // this block's number → every R13
  input  logic [COUNT_BITS-1:0]        thread_count, // active threads; lanes at or above are off

  // Program memory (through the program memory controller): one port
  output logic                         program_mem_read_valid,
  output logic [PROGRAM_ADDR_BITS-1:0] program_mem_read_address,
  input  logic                         program_mem_read_ready,
  input  logic [PROGRAM_BITS-1:0]      program_mem_read_data,

  // Data memory (through the data memory controller): one port per thread
  output logic [THREADS_PER_BLOCK-1:0]                     data_mem_read_valid,
  output logic [THREADS_PER_BLOCK-1:0][DATA_ADDR_BITS-1:0] data_mem_read_address,
  input  logic [THREADS_PER_BLOCK-1:0]                     data_mem_read_ready,
  input  logic [THREADS_PER_BLOCK-1:0][DATA_BITS-1:0]      data_mem_read_data,
  output logic [THREADS_PER_BLOCK-1:0]                     data_mem_write_valid,
  output logic [THREADS_PER_BLOCK-1:0][DATA_ADDR_BITS-1:0] data_mem_write_address,
  output logic [THREADS_PER_BLOCK-1:0][DATA_BITS-1:0]      data_mem_write_data,
  input  logic [THREADS_PER_BLOCK-1:0]                     data_mem_write_ready
);

  // ---------------------------------------------------------- shared parts
  core_state_t                  core_state;
  fetcher_state_t               fetcher_state;
  logic [PROGRAM_ADDR_BITS-1:0] current_pc;
  logic [PROGRAM_BITS-1:0]      instruction;
  logic [THREADS_PER_BLOCK-1:0] lsu_busy;
  logic [PROGRAM_ADDR_BITS-1:0] next_pc [THREADS_PER_BLOCK];

  // The scheduler says which stage we're in; these one-clock strobes tell
  // every unit when to act.
  logic fetch_stage, decode_stage, request_stage, execute_stage, update_stage;
  assign fetch_stage   = (core_state == CORE_FETCH);
  assign decode_stage  = (core_state == CORE_DECODE);
  assign request_stage = (core_state == CORE_REQUEST);
  assign execute_stage = (core_state == CORE_EXECUTE);
  assign update_stage  = (core_state == CORE_UPDATE);

  // Decoder outputs (the control word every thread obeys)
  logic [3:0]  rd_addr, rs_addr, rt_addr;
  logic [7:0]  immediate;
  logic [2:0]  nzp;
  logic        reg_write_enable, mem_read_enable, mem_write_enable;
  logic        nzp_write_enable, alu_cmp, branch, ret;
  reg_src_t    reg_src;
  alu_op_t     alu_op;

  scheduler #(
    .THREADS_PER_BLOCK(THREADS_PER_BLOCK), .PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS)
  ) scheduler_inst (
    .clk, .reset, .start,
    .fetcher_state, .lsu_busy,
    .decoded_ret (ret),
    .next_pc     (next_pc[0]),   // no divergence: every thread agrees, use thread 0
    .core_state, .current_pc, .done
  );

  fetcher #(
    .PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .PROGRAM_BITS(PROGRAM_BITS)
  ) fetcher_inst (
    .clk, .reset,
    .fetch  (fetch_stage),
    .decode (decode_stage),
    .current_pc,
    .mem_read_valid   (program_mem_read_valid),
    .mem_read_address (program_mem_read_address),
    .mem_read_ready   (program_mem_read_ready),
    .mem_read_data    (program_mem_read_data),
    .fetcher_state, .instruction
  );

  decoder decoder_inst (
    .clk, .reset,
    .decode (decode_stage),
    .instruction,
    .rd_addr, .rs_addr, .rt_addr, .immediate, .nzp,
    .reg_write_enable, .reg_src, .mem_read_enable, .mem_write_enable,
    .nzp_write_enable, .alu_op, .alu_cmp, .branch, .ret
  );

  // ------------------------------------------------------- per-thread parts
  // One copy of everything below per thread.
  for (genvar i = 0; i < THREADS_PER_BLOCK; i++) begin : thread
    logic                 enable;
    logic [DATA_BITS-1:0] rs_data, rt_data, alu_out, lsu_out;
    lsu_state_t           lsu_state;

    // Lanes beyond this block's thread count sit idle (e.g. the last block of 10 threads).
    assign enable      = (i < thread_count);
    assign lsu_busy[i] = (lsu_state == LSU_REQUESTING) || (lsu_state == LSU_WAITING);

    registers #(
      .THREADS_PER_BLOCK(THREADS_PER_BLOCK), .THREAD_ID(i), .DATA_BITS(DATA_BITS)
    ) registers_inst (
      .clk, .reset, .enable, .block_id,
      .request (request_stage),
      .update  (update_stage),
      .rd_addr, .rs_addr, .rt_addr, .reg_write_enable, .reg_src,
      .immediate (DATA_BITS'(immediate)),
      .alu_out, .lsu_out, .rs_data, .rt_data
    );

    alu #(.DATA_BITS(DATA_BITS)) alu_inst (
      .clk, .reset, .enable,
      .execute (execute_stage),
      .alu_op, .alu_cmp,
      .rs (rs_data), .rt (rt_data),
      .alu_out
    );

    lsu #(.DATA_BITS(DATA_BITS), .DATA_ADDR_BITS(DATA_ADDR_BITS)) lsu_inst (
      .clk, .reset, .enable,
      .request (request_stage),
      .update  (update_stage),
      .mem_read_enable, .mem_write_enable, .rs_data, .rt_data,
      .mem_read_valid    (data_mem_read_valid[i]),
      .mem_read_address  (data_mem_read_address[i]),
      .mem_read_ready    (data_mem_read_ready[i]),
      .mem_read_data     (data_mem_read_data[i]),
      .mem_write_valid   (data_mem_write_valid[i]),
      .mem_write_address (data_mem_write_address[i]),
      .mem_write_data    (data_mem_write_data[i]),
      .mem_write_ready   (data_mem_write_ready[i]),
      .lsu_state, .lsu_out
    );

    pc #(.PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .DATA_BITS(DATA_BITS)) pc_inst (
      .clk, .reset, .enable,
      .execute (execute_stage),
      .update  (update_stage),
      .branch, .nzp,
      .target  (PROGRAM_ADDR_BITS'(immediate)),
      .nzp_write_enable, .alu_out, .current_pc,
      .next_pc (next_pc[i])
    );
  end

endmodule
