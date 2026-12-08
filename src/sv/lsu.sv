// Solution: LSU, parts 1-3. Passes lsu_1, lsu_2 and lsu_3.
module lsu (
  input  logic       clk,
  input  logic       reset,
  input  logic       enable,            // 1 = this thread is in use
  input  logic       request,           // 1 = the core is in REQUEST
  input  logic       update,            // 1 = the core is in UPDATE
  input  logic       mem_read_enable,   // from the decoder: LDR
  input  logic       mem_write_enable,  // from the decoder: STR
  output logic [1:0] lsu_state,         // 0 IDLE, 1 REQUESTING, 2 WAITING, 3 DONE

  // Part 2: loads
  input  logic [7:0] rs_data,           // the address
  output logic       mem_read_valid,
  output logic [7:0] mem_read_address,
  input  logic       mem_read_ready,
  input  logic [7:0] mem_read_data,
  output logic [7:0] lsu_out,           // the loaded value

  // Part 3: stores
  input  logic [7:0] rt_data,           // the value to store
  output logic       mem_write_valid,
  output logic [7:0] mem_write_address,
  output logic [7:0] mem_write_data,
  input  logic       mem_write_ready
);
  localparam IDLE = 2'd0, REQUESTING = 2'd1, WAITING = 2'd2, DONE = 2'd3;

  always_ff @(posedge clk) begin
    if (reset) begin
      lsu_state <= IDLE;
      lsu_out <= 0;
      mem_read_valid <= 0;
      mem_read_address <= 0;
      mem_write_valid <= 0;
      mem_write_address <= 0;
      mem_write_data <= 0;
    end else if (enable) begin
      case (lsu_state)
        IDLE:
          if (request && (mem_read_enable || mem_write_enable)) lsu_state <= REQUESTING;
        REQUESTING: begin
          if (mem_read_enable) begin
            mem_read_valid   <= 1;
            mem_read_address <= rs_data;
          end else begin
            mem_write_valid   <= 1;
            mem_write_address <= rs_data;
            mem_write_data    <= rt_data;
          end
          lsu_state <= WAITING;
        end
        WAITING:
          if (mem_read_valid && mem_read_ready) begin
            mem_read_valid <= 0;
            lsu_out        <= mem_read_data;
            lsu_state      <= DONE;
          end else if (mem_write_valid && mem_write_ready) begin
            mem_write_valid <= 0;
            lsu_state       <= DONE;
          end
        DONE:
          if (update) lsu_state <= IDLE;
      endcase
    end
  end
endmodule
