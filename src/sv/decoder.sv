// Solution: decoder, parts 1-3. Passes decoder_1, decoder_2 and decoder_3.
module decoder (
  input  logic        clk,
  input  logic        reset,
  input  logic        decode,            // 1 = decode `instruction` on this edge
  input  logic [15:0] instruction,

  // Part 1: the fields
  output logic [3:0]  rd_addr,           // bits 11..8
  output logic [3:0]  rs_addr,           // bits 7..4
  output logic [3:0]  rt_addr,           // bits 3..0
  output logic [7:0]  immediate,         // bits 7..0
  output logic [2:0]  nzp,               // bits 11..9

  // Part 2: the control wires
  output logic        reg_write_enable,
  output logic [1:0]  reg_src,           // 0 ALU, 1 memory, 2 immediate
  output logic        mem_read_enable,
  output logic        mem_write_enable,
  output logic        nzp_write_enable,
  output logic [1:0]  alu_op,            // your ALU's op: 0 ADD, 1 SUB, 2 MUL, 3 DIV
  output logic        branch,
  output logic        ret
);
  always_ff @(posedge clk) begin
    if (reset) begin
      {rd_addr, rs_addr, rt_addr, immediate, nzp} <= 0;
      {reg_write_enable, reg_src, mem_read_enable, mem_write_enable,
       nzp_write_enable, alu_op, branch, ret} <= 0;
    end else if (decode) begin
      rd_addr   <= instruction[11:8];
      rs_addr   <= instruction[7:4];
      rt_addr   <= instruction[3:0];
      immediate <= instruction[7:0];
      nzp       <= instruction[11:9];

      // Everything off, then each opcode turns on what it needs.
      reg_write_enable <= 0;
      reg_src          <= 0;
      mem_read_enable  <= 0;
      mem_write_enable <= 0;
      nzp_write_enable <= 0;
      alu_op           <= 0;
      branch           <= 0;
      ret              <= 0;

      case (instruction[15:12])
        4'b0001: branch <= 1;                                            // BRnzp
        4'b0010: nzp_write_enable <= 1;                                  // CMP
        4'b0011: begin reg_write_enable <= 1; alu_op <= 0; end           // ADD
        4'b0100: begin reg_write_enable <= 1; alu_op <= 1; end           // SUB
        4'b0101: begin reg_write_enable <= 1; alu_op <= 2; end           // MUL
        4'b0110: begin reg_write_enable <= 1; alu_op <= 3; end           // DIV
        4'b0111: begin reg_write_enable <= 1; reg_src <= 1; mem_read_enable <= 1; end  // LDR
        4'b1000: mem_write_enable <= 1;                                  // STR
        4'b1001: begin reg_write_enable <= 1; reg_src <= 2; end          // CONST
        4'b1111: ret <= 1;                                               // RET
        default: ;                                                       // NOP, unused
      endcase
    end
  end
endmodule
