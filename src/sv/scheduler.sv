// Scheduler: one per core.                              EXERCISE 3
// Guide: docs/exercises/03-scheduler.md   Test: make test-scheduler
module scheduler
  import gpu_pkg::*;    // shared definitions: CORE_IDLE .. CORE_DONE, FETCH_FETCHED
#(
  parameter int THREADS_PER_BLOCK = 4,  // threads in this core
  parameter int PROGRAM_ADDR_BITS = 8   // width of an instruction address
) (
  input  logic                         clk,            // clock
  input  logic                         reset,          // 1 = back to CORE_IDLE, pc 0, done 0
  input  logic                         start,          // from the dispatcher: 1 = run the block

  input  fetcher_state_t               fetcher_state,  // from the fetcher: FETCH_FETCHED = instruction ready
  input  logic [THREADS_PER_BLOCK-1:0] lsu_busy,       // bit i = 1: thread i's LSU still waiting on memory
  input  logic                         decoded_ret,    // from the decoder: 1 = this instruction is RET
  input  logic [PROGRAM_ADDR_BITS-1:0] next_pc,        // from thread 0's PC: where to go next

  output core_state_t                  core_state,     // which stage the core is in now
  output logic [PROGRAM_ADDR_BITS-1:0] current_pc,     // address of the instruction being run
  output logic                         done            // 1 = block finished (every thread hit RET)
);

  // FETCH -> DECODE -> REQUEST -> WAIT -> EXECUTE -> UPDATE, one instruction at a time.
  always_ff @(posedge clk) begin
    if (reset) begin
      core_state <= CORE_IDLE;
      current_pc <= '0;
      done       <= 1'b0;
    end else begin
      case (core_state)
        CORE_IDLE:    if (start) core_state <= CORE_FETCH;
        CORE_FETCH:   if (fetcher_state == FETCH_FETCHED) core_state <= CORE_DECODE;
        CORE_DECODE:  core_state <= CORE_REQUEST;
        CORE_REQUEST: core_state <= CORE_WAIT;
        CORE_WAIT:    if (lsu_busy == '0) core_state <= CORE_EXECUTE;
        CORE_EXECUTE: core_state <= CORE_UPDATE;
        CORE_UPDATE:
          if (decoded_ret) begin
            done       <= 1'b1;
            core_state <= CORE_DONE;
          end else begin
            current_pc <= next_pc;
            core_state <= CORE_FETCH;
          end
        CORE_DONE:    ;
        default:      core_state <= CORE_IDLE;
      endcase
    end
  end

endmodule
