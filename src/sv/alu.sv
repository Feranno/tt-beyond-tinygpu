// ALU: one per thread. Calculates in EXECUTE and holds the result.
// Guide: docs/modules/alu.md
module alu
  import gpu_pkg::*;
#(
  parameter int DATA_BITS = 8      // width of the numbers, in bits
) (
  input  logic                 clk,         // clock
  input  logic                 reset,       // 1 = clear the result to 0
  input  logic                 enable,      // thread is active in this block
  input  logic                 execute,     // core is in the EXECUTE stage

  // From the decoder
  input  alu_op_t              alu_op,      // ADD / SUB / MUL / DIV
  input  logic                 alu_cmp,     // 1 = CMP: output NZP flags instead

  // From this thread's register file
  input  logic [DATA_BITS-1:0] rs,          // first number (value of register rs_addr)
  input  logic [DATA_BITS-1:0] rt,          // second number (value of register rt_addr)

  output logic [DATA_BITS-1:0] alu_out      // stored result (or NZP flags after CMP)
);

  logic [DATA_BITS-1:0] arith;
  logic [2:0]           nzp;

  // Combinational datapath. All results wrap to DATA_BITS (unsigned).
  always_comb begin
    unique case (alu_op)
      ALU_ADD: arith = rs + rt;
      ALU_SUB: arith = rs - rt;
      ALU_MUL: arith = rs * rt;  // low DATA_BITS of the product
      // Divide by zero returns all ones (same convention as RISC-V),
      // so a bad kernel gives a recognisable value instead of X.
      ALU_DIV: arith = (rt == '0) ? '1 : rs / rt;
      default: arith = '0;
    endcase

    // Unsigned compare. Exactly one bit is set.
    nzp        = '0;
    nzp[NZP_N] = rs <  rt;
    nzp[NZP_Z] = rs == rt;
    nzp[NZP_P] = rs >  rt;
  end

  // Register the result only when this thread is active and the core
  // says it's time to execute.
  always_ff @(posedge clk) begin
    if (reset) begin
      alu_out <= '0;
    end else if (enable && execute) begin
      alu_out <= alu_cmp ? DATA_BITS'(nzp) : arith;
    end
  end

endmodule
