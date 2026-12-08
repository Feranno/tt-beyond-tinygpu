// Solution: PC, parts 1-3. Passes pc_1, pc_2 and pc_3.
module pc (
  input  logic       clk,
  input  logic       reset,
  input  logic       enable,            // 1 = this thread is in use
  input  logic       execute,           // 1 = the core is in EXECUTE
  input  logic       update,            // 1 = the core is in UPDATE
  input  logic [7:0] current_pc,        // the instruction running now
  output logic [7:0] next_pc,           // the instruction to run next

  // Part 2: saving what CMP found
  input  logic       nzp_write_enable,  // from the decoder: 1 = this is a CMP
  input  logic [2:0] alu_nzp,           // from this thread's ALU: {rs < rt, rs == rt, rs > rt}
  output logic [2:0] flags,             // the saved flags

  // Part 3: branches
  input  logic       branch,            // from the decoder: 1 = this is a BRnzp
  input  logic [2:0] nzp,               // from the decoder: which flags this branch checks
  input  logic [7:0] target             // from the decoder: the immediate
);
  logic taken;
  assign taken = branch && ((flags & nzp) != 3'b000);

  always_ff @(posedge clk) begin
    if (reset) begin
      next_pc <= 0;
      flags   <= 0;
    end else if (enable) begin
      if (execute)
        next_pc <= taken ? target : current_pc + 1;
      if (update && nzp_write_enable)
        flags <= alu_nzp;
    end
  end
endmodule
