// Program counter: one per thread. next_pc in EXECUTE, NZP flags in UPDATE.
// Guide: docs/modules/pc.md
module pc
  import gpu_pkg::*;
#(
  parameter int PROGRAM_ADDR_BITS = 8,   // width of an instruction address (8 → 256 slots)
  parameter int DATA_BITS         = 8    // width of data (for alu_out)
) (
  input  logic                         clk,        // clock
  input  logic                         reset,      // 1 = next_pc and flags to 0
  input  logic                         enable,     // 1 = this thread is in use
  input  logic                         execute,    // core is in EXECUTE
  input  logic                         update,     // core is in UPDATE

  // From the decoder
  input  logic                         branch,
  input  logic [2:0]                   nzp,        // flags this branch tests
  input  logic [PROGRAM_ADDR_BITS-1:0] target,     // the instruction's imm8
  input  logic                         nzp_write_enable,

  // From this thread's ALU (CMP result)
  input  logic [DATA_BITS-1:0]         alu_out,

  input  logic [PROGRAM_ADDR_BITS-1:0] current_pc, // address of the instruction running now
  output logic [PROGRAM_ADDR_BITS-1:0] next_pc     // address of the next instruction
);

  logic [2:0] nzp_flags;
  logic       taken;

  assign taken = branch && ((nzp_flags & nzp) != 3'b000);

  always_ff @(posedge clk) begin
    if (reset) begin
      nzp_flags <= 3'b000;
      next_pc   <= '0;
    end else if (enable) begin
      if (execute)
        next_pc <= taken ? target : current_pc + 1'b1;
      if (update && nzp_write_enable)
        nzp_flags <= alu_out[2:0];
    end
  end

endmodule
