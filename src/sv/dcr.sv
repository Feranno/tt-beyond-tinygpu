// Solution: DCR. Passes dcr_1.
module dcr (
  input  logic       clk,
  input  logic       reset,
  input  logic       write_enable,   // from the host: 1 = save write_data
  input  logic [7:0] write_data,
  output logic [7:0] thread_count    // to the dispatcher
);
  always_ff @(posedge clk) begin
    if (reset)
      thread_count <= 0;
    else if (write_enable)
      thread_count <= write_data;
  end
endmodule
