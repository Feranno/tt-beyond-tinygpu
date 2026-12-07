// Memory controller: many consumers share a few channels to memory.
// Lower-numbered consumers win ties. Guide: docs/modules/mem_controller.md
module mem_controller #(
  parameter int ADDR_BITS     = 8,   // width of a memory address
  parameter int DATA_BITS     = 8,   // width of one memory word
  parameter int NUM_CONSUMERS = 4,   // how many units ask for memory
  parameter int NUM_CHANNELS  = 1,   // how many requests memory can work on at once
  parameter bit WRITE_ENABLE  = 1    // 0 for program memory (read-only)
) (
  input  logic clk,                  // clock
  input  logic reset,                // 1 = all channels idle, all outputs 0

  // Consumer side: one set of signals per LSU / fetcher
  input  logic [NUM_CONSUMERS-1:0]                consumer_read_valid,
  input  logic [NUM_CONSUMERS-1:0][ADDR_BITS-1:0] consumer_read_address,
  output logic [NUM_CONSUMERS-1:0]                consumer_read_ready,
  output logic [NUM_CONSUMERS-1:0][DATA_BITS-1:0] consumer_read_data,
  input  logic [NUM_CONSUMERS-1:0]                consumer_write_valid,
  input  logic [NUM_CONSUMERS-1:0][ADDR_BITS-1:0] consumer_write_address,
  input  logic [NUM_CONSUMERS-1:0][DATA_BITS-1:0] consumer_write_data,
  output logic [NUM_CONSUMERS-1:0]                consumer_write_ready,

  // Memory side: one set of signals per channel
  output logic [NUM_CHANNELS-1:0]                 mem_read_valid,
  output logic [NUM_CHANNELS-1:0][ADDR_BITS-1:0]  mem_read_address,
  input  logic [NUM_CHANNELS-1:0]                 mem_read_ready,
  input  logic [NUM_CHANNELS-1:0][DATA_BITS-1:0]  mem_read_data,
  output logic [NUM_CHANNELS-1:0]                 mem_write_valid,
  output logic [NUM_CHANNELS-1:0][ADDR_BITS-1:0]  mem_write_address,
  output logic [NUM_CHANNELS-1:0][DATA_BITS-1:0]  mem_write_data,
  input  logic [NUM_CHANNELS-1:0]                 mem_write_ready
);

  localparam int CONSUMER_BITS = (NUM_CONSUMERS > 1) ? $clog2(NUM_CONSUMERS) : 1;

  typedef enum logic [1:0] {
    CH_IDLE     = 2'b00,   // free: look for a waiting request
    CH_WAIT_MEM = 2'b01,   // request sent to memory, waiting for its ready
    CH_RESPOND  = 2'b10    // consumer's ready is high this clock
  } channel_state_t;

  channel_state_t                          ch_state    [NUM_CHANNELS];
  logic [CONSUMER_BITS-1:0]                ch_consumer [NUM_CHANNELS];  // who this channel serves
  logic                                    ch_is_write [NUM_CHANNELS];  // serving a write?

  // taken[c] = some channel is busy with consumer c (from the registered state).
  logic [NUM_CONSUMERS-1:0] taken;
  always_comb begin
    taken = '0;
    for (int ch = 0; ch < NUM_CHANNELS; ch++)
      if (ch_state[ch] != CH_IDLE)
        taken[ch_consumer[ch]] = 1'b1;
  end

  always_ff @(posedge clk) begin
    // claimed: consumers already picked by a lower channel this clock
    // (blocking `=` on purpose: a temporary, not a flip-flop).
    logic [NUM_CONSUMERS-1:0] claimed;
    logic                     found;

    if (reset) begin
      consumer_read_ready  <= '0;
      consumer_read_data   <= '0;
      consumer_write_ready <= '0;
      mem_read_valid       <= '0;
      mem_read_address     <= '0;
      mem_write_valid      <= '0;
      mem_write_address    <= '0;
      mem_write_data       <= '0;
      for (int ch = 0; ch < NUM_CHANNELS; ch++) begin
        ch_state[ch]    <= CH_IDLE;
        ch_consumer[ch] <= '0;
        ch_is_write[ch] <= 1'b0;
      end
    end else begin
      claimed = taken;
      for (int ch = 0; ch < NUM_CHANNELS; ch++) begin
        case (ch_state[ch])
          CH_IDLE: begin
            found = 1'b0;
            for (int c = 0; c < NUM_CONSUMERS; c++) begin
              if (!found && !claimed[c]) begin
                if (consumer_read_valid[c]) begin
                  found = 1'b1;
                  claimed[c] = 1'b1;
                  ch_consumer[ch]          <= CONSUMER_BITS'(c);
                  ch_is_write[ch]          <= 1'b0;
                  mem_read_valid[ch]       <= 1'b1;
                  mem_read_address[ch]     <= consumer_read_address[c];
                  ch_state[ch]             <= CH_WAIT_MEM;
                end else if (WRITE_ENABLE && consumer_write_valid[c]) begin
                  found = 1'b1;
                  claimed[c] = 1'b1;
                  ch_consumer[ch]          <= CONSUMER_BITS'(c);
                  ch_is_write[ch]          <= 1'b1;
                  mem_write_valid[ch]      <= 1'b1;
                  mem_write_address[ch]    <= consumer_write_address[c];
                  mem_write_data[ch]       <= consumer_write_data[c];
                  ch_state[ch]             <= CH_WAIT_MEM;
                end
              end
            end
          end

          CH_WAIT_MEM: begin
            if (!ch_is_write[ch] && mem_read_ready[ch]) begin
              mem_read_valid[ch]                          <= 1'b0;
              consumer_read_ready[ch_consumer[ch]]        <= 1'b1;
              consumer_read_data[ch_consumer[ch]]         <= mem_read_data[ch];
              ch_state[ch]                                <= CH_RESPOND;
            end else if (ch_is_write[ch] && mem_write_ready[ch]) begin
              mem_write_valid[ch]                         <= 1'b0;
              consumer_write_ready[ch_consumer[ch]]       <= 1'b1;
              ch_state[ch]                                <= CH_RESPOND;
            end
          end

          CH_RESPOND: begin
            // The consumer sees ready this clock and drops its valid.
            consumer_read_ready[ch_consumer[ch]]  <= 1'b0;
            consumer_write_ready[ch_consumer[ch]] <= 1'b0;
            ch_state[ch]                          <= CH_IDLE;
          end

          default: ch_state[ch] <= CH_IDLE;
        endcase
      end
    end
  end

endmodule
