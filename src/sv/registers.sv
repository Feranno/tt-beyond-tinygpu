// Solution: registers, parts 1-3. Passes registers_1, registers_2 and registers_3.
module registers (
  input  logic       clk,
  input  logic       reset,
  input  logic       write_en,
  input  logic [3:0] rd,
  input  logic [7:0] write_data,
  input  logic [3:0] rs,
  output logic [7:0] rs_data,
  input  logic [3:0] rt,
  output logic [7:0] rt_data,
  input  logic [7:0] block_idx,    // R13
  input  logic [7:0] block_dim,    // R14
  input  logic [7:0] thread_idx    // R15
);
  logic [7:0] regs [16];           // only R0-R12 are used; R13-R15 come from the inputs

  always_ff @(posedge clk) begin
    if (reset) begin
      for (int i = 0; i < 13; i++)
        regs[i] <= 0;
    end else if (write_en && rd < 13) begin
      regs[rd] <= write_data;
    end
  end

  assign rs_data = (rs == 13) ? block_idx : (rs == 14) ? block_dim : (rs == 15) ? thread_idx : regs[rs];
  assign rt_data = (rt == 13) ? block_idx : (rt == 14) ? block_dim : (rt == 15) ? thread_idx : regs[rt];
endmodule
