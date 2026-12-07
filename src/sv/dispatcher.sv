// Dispatcher: one per GPU.                              EXERCISE 4
// Guide: docs/exercises/04-dispatcher.md   Test: make test-dispatcher
module dispatcher #(
  parameter int NUM_CORES         = 2,  // how many cores the GPU has
  parameter int THREADS_PER_BLOCK = 4,  // threads per core (block size)
  parameter int DATA_BITS         = 8,  // width of thread_count and block ids
  localparam int COUNT_BITS       = $clog2(THREADS_PER_BLOCK) + 1  // bits to hold 0..THREADS_PER_BLOCK
) (
  input  logic                                 clk,               // clock
  input  logic                                 reset,             // 1 = start over: all cores held in reset
  input  logic                                 start,             // from the host: 1 = run the launch
  input  logic [DATA_BITS-1:0]                 thread_count,      // from the DCR: threads in this launch

  input  logic [NUM_CORES-1:0]                 core_done,         // bit i = 1: core i finished its block
  output logic [NUM_CORES-1:0]                 core_start,        // bit i = 1: core i, run your block
  output logic [NUM_CORES-1:0]                 core_reset,        // bit i = 1: core i is idle, hold it in reset
  output logic [NUM_CORES-1:0][DATA_BITS-1:0]  core_block_id,     // [i] = which block core i is running
  output logic [NUM_CORES-1:0][COUNT_BITS-1:0] core_thread_count, // [i] = threads in that block (last may be short)

  output logic                                 done               // 1 = every block has finished
);

  logic         running;
  logic [DATA_BITS-1:0] blocks_dispatched, blocks_done;
  logic [DATA_BITS-1:0] total_blocks;
  // Scratch values for the loop below (blocking: each core sees the ones before it).
  logic [DATA_BITS-1:0] sent, fin;
  int left;
  assign total_blocks = DATA_BITS'((int'(thread_count) + THREADS_PER_BLOCK - 1) / THREADS_PER_BLOCK);

  always_ff @(posedge clk) begin
    if (reset) begin
      running           <= 1'b0;
      done              <= 1'b0;
      blocks_dispatched <= '0;
      blocks_done       <= '0;
      core_start        <= '0;
      core_reset        <= '1;
      core_block_id     <= '0;
      core_thread_count <= '0;
    end else if (start || running) begin
      sent = blocks_dispatched;
      fin  = blocks_done;
      running <= 1'b1;
      for (int i = 0; i < NUM_CORES; i++) begin
        if (core_reset[i]) begin
          // Idle core: give it the next block, if any are left.
          core_reset[i] <= 1'b0;
          if (sent < total_blocks) begin
            left = int'(thread_count) - int'(sent) * THREADS_PER_BLOCK;
            core_start[i]        <= 1'b1;
            core_block_id[i]     <= sent;
            core_thread_count[i] <= COUNT_BITS'(left < THREADS_PER_BLOCK ? left : THREADS_PER_BLOCK);
            sent = sent + 1'b1;
          end
        end else if (core_start[i] && core_done[i]) begin
          // Block finished: hold the core in reset so it can take another.
          core_start[i] <= 1'b0;
          core_reset[i] <= 1'b1;
          fin = fin + 1'b1;
        end
      end
      blocks_dispatched <= sent;
      blocks_done       <= fin;
      if (blocks_done == total_blocks) done <= 1'b1;   // one clock after the last core is reset
    end
  end

endmodule
