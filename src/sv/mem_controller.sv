// Solution: memory controller, parts 1-3. Passes mem_controller_1, _2 and _3.
module mem_controller #(
  parameter NUM_CONSUMERS = 4,   // units that ask for memory (LSUs or fetchers)
  parameter NUM_CHANNELS  = 2,   // requests memory can work on at once
  parameter ADDR_BITS     = 8,
  parameter DATA_BITS     = 8
) (
  input  logic clk,
  input  logic reset,

  // Consumer side: one of each per consumer
  input  logic [NUM_CONSUMERS-1:0]                consumer_read_valid,
  input  logic [NUM_CONSUMERS-1:0][ADDR_BITS-1:0] consumer_read_address,
  output logic [NUM_CONSUMERS-1:0]                consumer_read_ready,
  output logic [NUM_CONSUMERS-1:0][DATA_BITS-1:0] consumer_read_data,
  input  logic [NUM_CONSUMERS-1:0]                consumer_write_valid,    // part 3
  input  logic [NUM_CONSUMERS-1:0][ADDR_BITS-1:0] consumer_write_address,
  input  logic [NUM_CONSUMERS-1:0][DATA_BITS-1:0] consumer_write_data,
  output logic [NUM_CONSUMERS-1:0]                consumer_write_ready,

  // Memory side: one of each per channel
  output logic [NUM_CHANNELS-1:0]                 mem_read_valid,
  output logic [NUM_CHANNELS-1:0][ADDR_BITS-1:0]  mem_read_address,
  input  logic [NUM_CHANNELS-1:0]                 mem_read_ready,
  input  logic [NUM_CHANNELS-1:0][DATA_BITS-1:0]  mem_read_data,
  output logic [NUM_CHANNELS-1:0]                 mem_write_valid,         // part 3
  output logic [NUM_CHANNELS-1:0][ADDR_BITS-1:0]  mem_write_address,
  output logic [NUM_CHANNELS-1:0][DATA_BITS-1:0]  mem_write_data,
  input  logic [NUM_CHANNELS-1:0]                 mem_write_ready
);
  localparam IDLE = 2'd0, WAITING = 2'd1, ANSWERED = 2'd2;

  logic [1:0] state    [NUM_CHANNELS];   // what each channel is doing
  int         serving  [NUM_CHANNELS];   // which consumer it's doing it for
  logic       is_write [NUM_CHANNELS];

  always_ff @(posedge clk) begin
    logic [NUM_CONSUMERS-1:0] taken;     // consumers a channel already has (a temporary: `=`)
    logic found;
    if (reset) begin
      consumer_read_ready <= 0;  consumer_read_data <= 0;  consumer_write_ready <= 0;
      mem_read_valid <= 0;  mem_read_address <= 0;
      mem_write_valid <= 0; mem_write_address <= 0; mem_write_data <= 0;
      for (int ch = 0; ch < NUM_CHANNELS; ch++) begin
        state[ch] <= IDLE; serving[ch] <= 0; is_write[ch] <= 0;
      end
    end else begin
      taken = 0;
      for (int ch = 0; ch < NUM_CHANNELS; ch++)
        if (state[ch] != IDLE) taken[serving[ch]] = 1;

      for (int ch = 0; ch < NUM_CHANNELS; ch++) begin
        case (state[ch])
          IDLE: begin
            found = 0;
            for (int c = 0; c < NUM_CONSUMERS; c++)
              if (!found && !taken[c] && (consumer_read_valid[c] || consumer_write_valid[c])) begin
                found = 1;
                taken[c] = 1;
                serving[ch] <= c;
                state[ch] <= WAITING;
                if (consumer_read_valid[c]) begin
                  is_write[ch] <= 0;
                  mem_read_valid[ch]   <= 1;
                  mem_read_address[ch] <= consumer_read_address[c];
                end else begin
                  is_write[ch] <= 1;
                  mem_write_valid[ch]   <= 1;
                  mem_write_address[ch] <= consumer_write_address[c];
                  mem_write_data[ch]    <= consumer_write_data[c];
                end
              end
          end
          WAITING:
            if (!is_write[ch] && mem_read_ready[ch]) begin
              mem_read_valid[ch] <= 0;
              consumer_read_ready[serving[ch]] <= 1;
              consumer_read_data[serving[ch]]  <= mem_read_data[ch];
              state[ch] <= ANSWERED;
            end else if (is_write[ch] && mem_write_ready[ch]) begin
              mem_write_valid[ch] <= 0;
              consumer_write_ready[serving[ch]] <= 1;
              state[ch] <= ANSWERED;
            end
          ANSWERED: begin                // ready was high for one clock; the consumer has dropped valid
            consumer_read_ready[serving[ch]]  <= 0;
            consumer_write_ready[serving[ch]] <= 0;
            state[ch] <= IDLE;
          end
          default: state[ch] <= IDLE;
        endcase
      end
    end
  end
endmodule
