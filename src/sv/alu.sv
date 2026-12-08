// Solution: ALU, parts 1-3. Passes alu_1, alu_2 and alu_3.
module alu (
  input  logic [1:0] op,       // 00 ADD, 01 SUB, 10 MUL, 11 DIV
  input  logic [7:0] rs,
  input  logic [7:0] rt,
  output logic [7:0] result,
  output logic [2:0] nzp       // {rs < rt, rs == rt, rs > rt}
);
  always_comb begin
    case (op)
      2'b00:   result = rs + rt;                         // wraps at 256
      2'b01:   result = rs - rt;
      2'b10:   result = rs * rt;                         // keeps the low 8 bits
      default: result = (rt == 0) ? 8'hFF : rs / rt;     // DIV by 0 gives all ones
    endcase
  end

  assign nzp = {rs < rt, rs == rt, rs > rt};
endmodule
