// Load/store unit: one per thread.                      EXERCISE 2
// Guide: docs/exercises/02-lsu.md   Test: make test-lsu
module lsu
  import gpu_pkg::*;    // shared definitions, e.g. LSU_IDLE (rtl/gpu_pkg.sv)
#(
  parameter int DATA_BITS      = 8,   // width of a data value, in bits
  parameter int DATA_ADDR_BITS = 8    // width of a memory address (8 → 256 addresses)
) (
  input  logic                      clk,              // clock
  input  logic                      reset,            // 1 = go back to starting values
  input  logic                      enable,           // 1 = this thread is in use

  input  logic                      request,          // 1 for one clock in REQUEST: start the access
  input  logic                      update,           // 1 for one clock in UPDATE: instruction finishing

  // From the decoder (steady for the whole instruction)
  input  logic                      mem_read_enable,  // 1 = this instruction is LDR (load)
  input  logic                      mem_write_enable, // 1 = this instruction is STR (store)

  // From this thread's register file
  input  logic [DATA_BITS-1:0]      rs_data,          // the memory address to read or write
  input  logic [DATA_BITS-1:0]      rt_data,          // the value to store (STR only)

  // Read side, to/from the data memory controller
  output logic                      mem_read_valid,   // 1 = "please serve my read"; hold until ready
  output logic [DATA_ADDR_BITS-1:0] mem_read_address, // address to read; steady while valid
  input  logic                      mem_read_ready,   // memory: "done", for exactly one clock
  input  logic [DATA_BITS-1:0]      mem_read_data,    // the value read; valid when ready is 1

  // Write side, to/from the data memory controller
  output logic                      mem_write_valid,  // 1 = "please do my write"; hold until ready
  output logic [DATA_ADDR_BITS-1:0] mem_write_address,// address to write
  output logic [DATA_BITS-1:0]      mem_write_data,   // value to write
  input  logic                      mem_write_ready,  // memory: "written", for exactly one clock

  // To the scheduler and register file
  output lsu_state_t                lsu_state,        // which step we're on: LSU_IDLE .. LSU_DONE
  output logic [DATA_BITS-1:0]      lsu_out           // the loaded value (LDR)
);

  // IDLE -> REQUESTING -> WAITING -> DONE -> (UPDATE) -> IDLE
  always_ff @(posedge clk) begin
    if (reset) begin
      lsu_state         <= LSU_IDLE;
      lsu_out           <= '0;
      mem_read_valid    <= 1'b0;
      mem_read_address  <= '0;
      mem_write_valid   <= 1'b0;
      mem_write_address <= '0;
      mem_write_data    <= '0;
    end else if (enable) begin
      case (lsu_state)
        LSU_IDLE:
          if (request && (mem_read_enable || mem_write_enable)) lsu_state <= LSU_REQUESTING;
        LSU_REQUESTING: begin
          if (mem_read_enable) begin
            mem_read_valid   <= 1'b1;
            mem_read_address <= DATA_ADDR_BITS'(rs_data);
          end else begin
            mem_write_valid   <= 1'b1;
            mem_write_address <= DATA_ADDR_BITS'(rs_data);
            mem_write_data    <= rt_data;
          end
          lsu_state <= LSU_WAITING;
        end
        LSU_WAITING:
          if (mem_read_valid && mem_read_ready) begin
            mem_read_valid <= 1'b0;
            lsu_out        <= mem_read_data;
            lsu_state      <= LSU_DONE;
          end else if (mem_write_valid && mem_write_ready) begin
            mem_write_valid <= 1'b0;
            lsu_state       <= LSU_DONE;
          end
        LSU_DONE:
          if (update) lsu_state <= LSU_IDLE;
      endcase
    end
  end

endmodule
