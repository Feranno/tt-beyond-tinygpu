// Solution: dispatcher, parts 1-3. Passes dispatcher_1, dispatcher_2 and dispatcher_3.
module dispatcher #(
  parameter NUM_CORES = 2,
  parameter THREADS_PER_BLOCK = 4
) (
  input  logic                          clk,
  input  logic                          reset,
  input  logic                          start,            // from the host
  input  logic [7:0]                    thread_count,     // from the DCR
  input  logic [NUM_CORES-1:0]          core_done,
  output logic [NUM_CORES-1:0]          core_start,
  output logic [NUM_CORES-1:0]          core_reset,       // 1 = this core is idle: hold it in reset
  output logic [NUM_CORES-1:0][7:0]     core_block_id,
  output logic [NUM_CORES-1:0][2:0]     core_thread_count, // part 3: threads in that block
  output logic                          done
);
  logic       running;
  logic [7:0] total_blocks, blocks_sent, blocks_done;
  logic [7:0] sent, finished;    // temporaries for the loop (`=`): each core sees the ones before it
  int         left;
  assign total_blocks = (thread_count + THREADS_PER_BLOCK - 1) / THREADS_PER_BLOCK;

  always_ff @(posedge clk) begin
    if (reset) begin
      running <= 0; done <= 0; blocks_sent <= 0; blocks_done <= 0;
      core_start <= 0; core_reset <= '1; core_block_id <= 0; core_thread_count <= 0;
    end else if (start || running) begin
      running <= 1;
      sent = blocks_sent;
      finished = blocks_done;
      for (int i = 0; i < NUM_CORES; i++) begin
        if (core_reset[i]) begin
          core_reset[i] <= 0;                       // out of reset, and maybe a new block
          if (sent < total_blocks) begin
            left = thread_count - sent * THREADS_PER_BLOCK;
            core_start[i] <= 1;
            core_block_id[i] <= sent;
            core_thread_count[i] <= left < THREADS_PER_BLOCK ? left : THREADS_PER_BLOCK;
            sent = sent + 1;
          end
        end else if (core_start[i] && core_done[i]) begin
          core_start[i] <= 0;                       // finished: back into reset for the next block
          core_reset[i] <= 1;
          finished = finished + 1;
        end
      end
      blocks_sent <= sent;
      blocks_done <= finished;
      if (blocks_done == total_blocks) done <= 1;
    end
  end
endmodule
