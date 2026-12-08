// Solution: fetcher, parts 1-2. Passes fetcher_1 and fetcher_2.
module fetcher (
  input  logic        clk,
  input  logic        reset,
  input  logic        fetch,             // 1 = the core is in FETCH
  input  logic        decode,            // 1 = the core is in DECODE
  input  logic [7:0]  current_pc,
  output logic        mem_read_valid,
  output logic [7:0]  mem_read_address,
  input  logic        mem_read_ready,
  input  logic [15:0] mem_read_data,
  output logic [1:0]  fetcher_state,     // 0 IDLE, 1 FETCHING, 2 FETCHED
  output logic [15:0] instruction        // part 2
);
  localparam IDLE = 2'd0, FETCHING = 2'd1, FETCHED = 2'd2;

  always_ff @(posedge clk) begin
    if (reset) begin
      fetcher_state <= IDLE;
      mem_read_valid <= 0;
      mem_read_address <= 0;
      instruction <= 0;
    end else begin
      case (fetcher_state)
        IDLE:
          if (fetch) begin
            mem_read_valid   <= 1;
            mem_read_address <= current_pc;
            fetcher_state    <= FETCHING;
          end
        FETCHING:
          if (mem_read_ready) begin
            mem_read_valid <= 0;
            instruction    <= mem_read_data;
            fetcher_state  <= FETCHED;
          end
        FETCHED:
          if (decode) fetcher_state <= IDLE;
        default: fetcher_state <= IDLE;
      endcase
    end
  end
endmodule
