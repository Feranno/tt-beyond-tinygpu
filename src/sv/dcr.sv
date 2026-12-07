// Device control register: holds the thread count the host wrote.
// Guide: docs/modules/dcr.md
module dcr #(
  parameter int DATA_BITS = 8                     // width of the thread count
) (
  input  logic                 clk,               // clock
  input  logic                 reset,             // 1 = thread_count back to 0
  input  logic                 write_enable,      // host: 1 = store write_data now
  input  logic [DATA_BITS-1:0] write_data,        // host: the thread count to store
  output logic [DATA_BITS-1:0] thread_count       // to the dispatcher
);

  always_ff @(posedge clk) begin
    if (reset)
      thread_count <= '0;
    else if (write_enable)
      thread_count <= write_data;
  end

endmodule
