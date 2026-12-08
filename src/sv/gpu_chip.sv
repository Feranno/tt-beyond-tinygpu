// Not yours to edit: the chip's GPU around your warp core from step 16.
// One core, two warps, one program channel and one data channel: the pins carry one byte at a time.
module gpu_chip (
  input  logic              clk,
  input  logic              reset,
  input  logic              start,
  output logic              done,
  input  logic              dcr_write_enable,
  input  logic [7:0]        dcr_write_data,
  output logic              program_mem_read_valid,
  output logic [7:0]        program_mem_read_address,
  input  logic              program_mem_read_ready,
  input  logic [15:0]       program_mem_read_data,
  output logic              data_mem_read_valid,
  output logic [7:0]        data_mem_read_address,
  input  logic              data_mem_read_ready,
  input  logic [7:0]        data_mem_read_data,
  output logic              data_mem_write_valid,
  output logic [7:0]        data_mem_write_address,
  output logic [7:0]        data_mem_write_data,
  input  logic              data_mem_write_ready
);
  localparam int S = 2;          // blocks the core holds at once
  localparam int L = 4 * S;            // LSUs
  logic [7:0] thread_count;
  dcr dcr_inst (.clk, .reset, .write_enable (dcr_write_enable), .write_data (dcr_write_data), .thread_count);

  logic [S-1:0]      core_start, core_reset, core_done;
  logic [S-1:0][7:0] core_block_id;
  logic [S-1:0][2:0] core_thread_count;
  dispatcher #(.NUM_CORES(S)) dispatcher_inst (
    .clk, .reset, .start, .thread_count,
    .core_done, .core_start, .core_reset, .core_block_id, .core_thread_count, .done
  );

  logic        fetch_valid, fetch_ready;
  logic [7:0]  fetch_address;
  logic [15:0] fetch_data;
  logic [L-1:0]      lsu_read_valid, lsu_read_ready, lsu_write_valid, lsu_write_ready;
  logic [L-1:0][7:0] lsu_read_address, lsu_read_data, lsu_write_address, lsu_write_data;

  mem_controller #(.NUM_CONSUMERS(1), .NUM_CHANNELS(1), .ADDR_BITS(8), .DATA_BITS(16)) program_mem_controller (
    .clk, .reset,
    .consumer_read_valid (fetch_valid), .consumer_read_address (fetch_address),
    .consumer_read_ready (fetch_ready), .consumer_read_data (fetch_data),
    .consumer_write_valid ('0), .consumer_write_address ('0), .consumer_write_data ('0),
    .consumer_write_ready (),
    .mem_read_valid (program_mem_read_valid), .mem_read_address (program_mem_read_address),
    .mem_read_ready (program_mem_read_ready), .mem_read_data (program_mem_read_data),
    .mem_write_valid (), .mem_write_address (), .mem_write_data (), .mem_write_ready ('0)
  );

  mem_controller #(.NUM_CONSUMERS(L), .NUM_CHANNELS(1), .ADDR_BITS(8), .DATA_BITS(8)) data_mem_controller (
    .clk, .reset,
    .consumer_read_valid (lsu_read_valid), .consumer_read_address (lsu_read_address),
    .consumer_read_ready (lsu_read_ready), .consumer_read_data (lsu_read_data),
    .consumer_write_valid (lsu_write_valid), .consumer_write_address (lsu_write_address),
    .consumer_write_data (lsu_write_data), .consumer_write_ready (lsu_write_ready),
    .mem_read_valid (data_mem_read_valid), .mem_read_address (data_mem_read_address),
    .mem_read_ready (data_mem_read_ready), .mem_read_data (data_mem_read_data),
    .mem_write_valid (data_mem_write_valid), .mem_write_address (data_mem_write_address),
    .mem_write_data (data_mem_write_data), .mem_write_ready (data_mem_write_ready)
  );

  logic [15:0] hits;      // cache hits: unused on the chip
  warps core_inst (
    .clk, .reset,                     // the whole core; each warp is reset on its own
    .warp_reset (core_reset), .start (core_start), .done (core_done),
    .block_id (core_block_id), .thread_count (core_thread_count), .in_execute (), .hits,
    .program_mem_read_valid (fetch_valid), .program_mem_read_address (fetch_address),
    .program_mem_read_ready (fetch_ready), .program_mem_read_data (fetch_data),
    .data_mem_read_valid (lsu_read_valid), .data_mem_read_address (lsu_read_address),
    .data_mem_read_ready (lsu_read_ready), .data_mem_read_data (lsu_read_data),
    .data_mem_write_valid (lsu_write_valid), .data_mem_write_address (lsu_write_address),
    .data_mem_write_data (lsu_write_data), .data_mem_write_ready (lsu_write_ready)
  );

endmodule
