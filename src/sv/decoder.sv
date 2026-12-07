// Decoder: one per core. Instruction -> fields + control word, in DECODE.
// Guide (instruction formats): docs/modules/decoder.md
module decoder
  import gpu_pkg::*;
(
  input  logic        clk,             // clock
  input  logic        reset,           // 1 = all outputs to 0
  input  logic        decode,          // core is in DECODE

  input  logic [15:0] instruction,     // the instruction the fetcher read

  // Operand fields
  output logic [3:0]  rd_addr,         // register to write ("destination"), bits 11..8
  output logic [3:0]  rs_addr,         // 1st register to read ("source 1"), bits 7..4
  output logic [3:0]  rt_addr,         // 2nd register to read ("source 2"), bits 3..0
  output logic [7:0]  immediate,       // CONST value or branch target
  output logic [2:0]  nzp,             // which flags BRnzp tests

  // Control signals
  output logic        reg_write_enable, // 1 = this instruction writes a register
  output reg_src_t    reg_src,          // value to write: ALU result, loaded value, or immediate
  output logic        mem_read_enable,  // LDR
  output logic        mem_write_enable, // STR
  output logic        nzp_write_enable, // CMP
  output alu_op_t     alu_op,           // ALU_ADD / ALU_SUB / ALU_MUL / ALU_DIV
  output logic        alu_cmp,          // 1 = ALU outputs compare flags (CMP)
  output logic        branch,           // BRnzp
  output logic        ret               // RET
);

  opcode_t op;
  assign op = opcode_t'(instruction[15:12]);

  always_ff @(posedge clk) begin
    if (reset) begin
      {rd_addr, rs_addr, rt_addr, immediate, nzp} <= '0;
      {reg_write_enable, mem_read_enable, mem_write_enable,
       nzp_write_enable, alu_cmp, branch, ret} <= '0;
      reg_src <= REG_SRC_ALU;
      alu_op  <= ALU_ADD;
    end else if (decode) begin
      // Fields are copied for every instruction. Units that don't care
      // about a field ignore it, which keeps this logic tiny.
      rd_addr   <= instruction[11:8];
      rs_addr   <= instruction[7:4];
      rt_addr   <= instruction[3:0];
      immediate <= instruction[7:0];
      nzp       <= instruction[11:9];

      // Default: do nothing. Each opcode turns on only what it needs.
      reg_write_enable <= 1'b0;
      reg_src          <= REG_SRC_ALU;
      mem_read_enable  <= 1'b0;
      mem_write_enable <= 1'b0;
      nzp_write_enable <= 1'b0;
      alu_op           <= ALU_ADD;
      alu_cmp          <= 1'b0;
      branch           <= 1'b0;
      ret              <= 1'b0;

      case (op)
        OP_ADD:   begin reg_write_enable <= 1; alu_op <= ALU_ADD; end
        OP_SUB:   begin reg_write_enable <= 1; alu_op <= ALU_SUB; end
        OP_MUL:   begin reg_write_enable <= 1; alu_op <= ALU_MUL; end
        OP_DIV:   begin reg_write_enable <= 1; alu_op <= ALU_DIV; end
        OP_LDR:   begin reg_write_enable <= 1; reg_src <= REG_SRC_LSU; mem_read_enable <= 1; end
        OP_STR:   begin mem_write_enable <= 1; end
        OP_CONST: begin reg_write_enable <= 1; reg_src <= REG_SRC_CONST; end
        OP_CMP:   begin alu_cmp <= 1; nzp_write_enable <= 1; end
        OP_BRNZP: begin branch <= 1; end
        OP_RET:   begin ret <= 1; end
        default:  ;  // NOP and unused opcodes do nothing
      endcase
    end
  end

endmodule
