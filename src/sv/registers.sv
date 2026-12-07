// Register file: one per thread. 16 registers; R13-R15 are read-only.
// R13 = %blockIdx (block_id, copied every clock), R14 = %blockDim, R15 = %threadIdx.
// Reads happen in REQUEST, writes in UPDATE. Nothing changes while enable = 0.
module registers
  import gpu_pkg::*;    // shared definitions, e.g. REG_SRC_ALU (rtl/gpu_pkg.sv)
#(
  // Parameters: knobs fixed when the chip is built.
  parameter int THREADS_PER_BLOCK = 4,  // threads per core; reset value of R14
  parameter int THREAD_ID         = 0,  // which thread owns this copy (0..3); reset value of R15
  parameter int DATA_BITS         = 8,  // width of each register, in bits
  parameter int NUM_REGS          = 16, // number of registers
  localparam int REG_BITS         = $clog2(NUM_REGS)  // bits in a register number (16 → 4)
) (
  input  logic                 clk,       // clock: changes happen on its rising edge
  input  logic                 reset,     // 1 = go back to starting values
  input  logic                 enable,    // 1 = this thread is in use; 0 = do nothing

  input  logic [DATA_BITS-1:0] block_id,  // which block this core is running; copied into R13

  input  logic                 request,   // 1 for one clock in the REQUEST stage: read now
  input  logic                 update,    // 1 for one clock in the UPDATE stage: write now

  // From the decoder (same values for every thread in the core)
  input  logic [REG_BITS-1:0]  rd_addr,          // number of the register to write ("destination")
  input  logic [REG_BITS-1:0]  rs_addr,          // number of the 1st register to read ("source 1")
  input  logic [REG_BITS-1:0]  rt_addr,          // number of the 2nd register to read ("source 2")
  input  logic                 reg_write_enable, // 1 = this instruction writes a register
  input  reg_src_t             reg_src,          // which value to write: REG_SRC_ALU / _LSU / _CONST
  input  logic [DATA_BITS-1:0] immediate,        // number inside the instruction (CONST R1, 42)

  // Values that can be written back
  input  logic [DATA_BITS-1:0] alu_out,   // this thread's ALU result (ADD, SUB, MUL, DIV)
  input  logic [DATA_BITS-1:0] lsu_out,   // value this thread loaded from memory (LDR)

  // To this thread's ALU and LSU
  output logic [DATA_BITS-1:0] rs_data,   // value of register rs_addr, captured in REQUEST
  output logic [DATA_BITS-1:0] rt_data    // value of register rt_addr, captured in REQUEST
);

  logic [DATA_BITS-1:0] mem [NUM_REGS];

  always_ff @(posedge clk) begin
    if (reset) begin
      for (int i = 0; i < NUM_REGS - 2; i++) mem[i] <= '0;
      mem[NUM_REGS-2] <= DATA_BITS'(THREADS_PER_BLOCK);   // R14 %blockDim
      mem[NUM_REGS-1] <= DATA_BITS'(THREAD_ID);           // R15 %threadIdx
      rs_data <= '0;
      rt_data <= '0;
    end else if (enable) begin
      mem[NUM_REGS-3] <= block_id;                        // R13 %blockIdx
      if (request) begin
        rs_data <= mem[rs_addr];
        rt_data <= mem[rt_addr];
      end
      if (update && reg_write_enable && rd_addr < REG_BITS'(NUM_REGS - 3)) begin
        case (reg_src)
          REG_SRC_ALU:   mem[rd_addr] <= alu_out;
          REG_SRC_LSU:   mem[rd_addr] <= lsu_out;
          REG_SRC_CONST: mem[rd_addr] <= immediate;
          default:       ;
        endcase
      end
    end
  end

endmodule
