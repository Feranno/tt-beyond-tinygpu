// GPU top level: DCR, dispatcher, memory controllers and cores.
// Guide: docs/modules/gpu.md
module gpu #(
  parameter int NUM_CORES         = 2,   // cores (mini SMs)
  parameter int THREADS_PER_BLOCK = 4,   // thread lanes per core
  parameter int DATA_BITS         = 8,   // width of data
  parameter int DATA_ADDR_BITS    = 8,   // 8 → 256 bytes of data memory
  parameter int PROGRAM_ADDR_BITS = 8,   // 8 → 256 instructions
  parameter int PROGRAM_BITS      = 16,  // width of an instruction
  parameter int DATA_CHANNELS     = 4,   // data memory requests served at once
  parameter int PROGRAM_CHANNELS  = 1,   // program memory requests served at once
  // Beyond tiny-gpu (sm.sv). All off = tiny-gpu's design, built from core.sv.
  parameter int WARPS             = 1,   // warps per core, sharing its ALUs
  parameter int ICACHE_LINES      = 0,   // instruction cache lines per core (0 = none)
  parameter bit DIVERGE           = 0,   // 1 = each thread has its own PC
  parameter bit PIPELINE          = 0,   // 1 = fetch the next instruction while this one runs
  localparam bit EXTENDED         = WARPS > 1 || ICACHE_LINES > 0 || DIVERGE || PIPELINE,
  localparam int NUM_SLOTS        = NUM_CORES * WARPS,               // blocks that can run at once
  localparam int NUM_LSUS         = NUM_SLOTS * THREADS_PER_BLOCK,
  localparam int COUNT_BITS       = $clog2(THREADS_PER_BLOCK) + 1
) (
  input  logic clk,                                  // clock
  input  logic reset,                                // 1 = reset everything
  input  logic start,                                // host: 1 = run the launch
  output logic done,                                 // 1 = every block finished

  // Host writes the thread count here before start
  input  logic                 dcr_write_enable,
  input  logic [DATA_BITS-1:0] dcr_write_data,

  // Program memory channels (read-only)
  output logic [PROGRAM_CHANNELS-1:0]                        program_mem_read_valid,
  output logic [PROGRAM_CHANNELS-1:0][PROGRAM_ADDR_BITS-1:0] program_mem_read_address,
  input  logic [PROGRAM_CHANNELS-1:0]                        program_mem_read_ready,
  input  logic [PROGRAM_CHANNELS-1:0][PROGRAM_BITS-1:0]      program_mem_read_data,

  // Data memory channels
  output logic [DATA_CHANNELS-1:0]                     data_mem_read_valid,
  output logic [DATA_CHANNELS-1:0][DATA_ADDR_BITS-1:0] data_mem_read_address,
  input  logic [DATA_CHANNELS-1:0]                     data_mem_read_ready,
  input  logic [DATA_CHANNELS-1:0][DATA_BITS-1:0]      data_mem_read_data,
  output logic [DATA_CHANNELS-1:0]                     data_mem_write_valid,
  output logic [DATA_CHANNELS-1:0][DATA_ADDR_BITS-1:0] data_mem_write_address,
  output logic [DATA_CHANNELS-1:0][DATA_BITS-1:0]      data_mem_write_data,
  input  logic [DATA_CHANNELS-1:0]                     data_mem_write_ready
);

  logic [DATA_BITS-1:0] thread_count;

  dcr #(.DATA_BITS(DATA_BITS)) dcr_inst (
    .clk, .reset,
    .write_enable (dcr_write_enable),
    .write_data   (dcr_write_data),
    .thread_count
  );

  // One dispatcher slot per warp: slot w * NUM_CORES + c is warp w of core c.
  logic [NUM_SLOTS-1:0]                 core_start, core_reset, core_done;
  logic [NUM_SLOTS-1:0][DATA_BITS-1:0]  core_block_id;
  logic [NUM_SLOTS-1:0][COUNT_BITS-1:0] core_thread_count;

  dispatcher #(
    .NUM_CORES(NUM_SLOTS), .THREADS_PER_BLOCK(THREADS_PER_BLOCK), .DATA_BITS(DATA_BITS)
  ) dispatcher_inst (
    .clk, .reset, .start, .thread_count,
    .core_done, .core_start, .core_reset, .core_block_id, .core_thread_count,
    .done
  );

  // Consumer-side wires: one entry per fetcher, and one per LSU.
  logic [NUM_CORES-1:0]                        fetch_valid, fetch_ready;
  logic [NUM_CORES-1:0][PROGRAM_ADDR_BITS-1:0] fetch_address;
  logic [NUM_CORES-1:0][PROGRAM_BITS-1:0]      fetch_data;

  logic [NUM_LSUS-1:0]                     lsu_read_valid, lsu_read_ready;
  logic [NUM_LSUS-1:0][DATA_ADDR_BITS-1:0] lsu_read_address;
  logic [NUM_LSUS-1:0][DATA_BITS-1:0]      lsu_read_data;
  logic [NUM_LSUS-1:0]                     lsu_write_valid, lsu_write_ready;
  logic [NUM_LSUS-1:0][DATA_ADDR_BITS-1:0] lsu_write_address;
  logic [NUM_LSUS-1:0][DATA_BITS-1:0]      lsu_write_data;

  mem_controller #(
    .ADDR_BITS(PROGRAM_ADDR_BITS), .DATA_BITS(PROGRAM_BITS),
    .NUM_CONSUMERS(NUM_CORES), .NUM_CHANNELS(PROGRAM_CHANNELS), .WRITE_ENABLE(0)
  ) program_mem_controller (
    .clk, .reset,
    .consumer_read_valid    (fetch_valid),
    .consumer_read_address  (fetch_address),
    .consumer_read_ready    (fetch_ready),
    .consumer_read_data     (fetch_data),
    .consumer_write_valid   ('0),
    .consumer_write_address ('0),
    .consumer_write_data    ('0),
    .consumer_write_ready   (),
    .mem_read_valid    (program_mem_read_valid),
    .mem_read_address  (program_mem_read_address),
    .mem_read_ready    (program_mem_read_ready),
    .mem_read_data     (program_mem_read_data),
    .mem_write_valid   (),
    .mem_write_address (),
    .mem_write_data    (),
    .mem_write_ready   ('0)
  );

  mem_controller #(
    .ADDR_BITS(DATA_ADDR_BITS), .DATA_BITS(DATA_BITS),
    .NUM_CONSUMERS(NUM_LSUS), .NUM_CHANNELS(DATA_CHANNELS), .WRITE_ENABLE(1)
  ) data_mem_controller (
    .clk, .reset,
    .consumer_read_valid    (lsu_read_valid),
    .consumer_read_address  (lsu_read_address),
    .consumer_read_ready    (lsu_read_ready),
    .consumer_read_data     (lsu_read_data),
    .consumer_write_valid   (lsu_write_valid),
    .consumer_write_address (lsu_write_address),
    .consumer_write_data    (lsu_write_data),
    .consumer_write_ready   (lsu_write_ready),
    .mem_read_valid    (data_mem_read_valid),
    .mem_read_address  (data_mem_read_address),
    .mem_read_ready    (data_mem_read_ready),
    .mem_read_data     (data_mem_read_data),
    .mem_write_valid   (data_mem_write_valid),
    .mem_write_address (data_mem_write_address),
    .mem_write_data    (data_mem_write_data),
    .mem_write_ready   (data_mem_write_ready)
  );

  for (genvar c = 0; c < NUM_CORES; c++) begin : cores
    localparam int TW = WARPS * THREADS_PER_BLOCK;
    logic [TW-1:0]                     rv, rr, wv, wr;
    logic [TW-1:0][DATA_ADDR_BITS-1:0] ra, wa;
    logic [TW-1:0][DATA_BITS-1:0]      rd, wd;

    if (!EXTENDED) begin : u
      core #(
        .DATA_BITS(DATA_BITS), .DATA_ADDR_BITS(DATA_ADDR_BITS),
        .PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .PROGRAM_BITS(PROGRAM_BITS),
        .THREADS_PER_BLOCK(THREADS_PER_BLOCK)
      ) core_inst (
        .clk,
        .reset        (reset || core_reset[c]),   // idle cores are held in reset
        .start        (core_start[c]),
        .done         (core_done[c]),
        .block_id     (core_block_id[c]),
        .thread_count (core_thread_count[c]),
        .program_mem_read_valid   (fetch_valid[c]),
        .program_mem_read_address (fetch_address[c]),
        .program_mem_read_ready   (fetch_ready[c]),
        .program_mem_read_data    (fetch_data[c]),
        .data_mem_read_valid    (rv), .data_mem_read_address  (ra),
        .data_mem_read_ready    (rr), .data_mem_read_data     (rd),
        .data_mem_write_valid   (wv), .data_mem_write_address (wa),
        .data_mem_write_data    (wd), .data_mem_write_ready   (wr)
      );
    end else begin : u
      logic [WARPS-1:0]                 s_start, s_reset, s_done;
      logic [WARPS-1:0][DATA_BITS-1:0]  s_block;
      logic [WARPS-1:0][COUNT_BITS-1:0] s_count;
      for (genvar w = 0; w < WARPS; w++) begin : slot
        assign s_start[w] = core_start[w * NUM_CORES + c];
        assign s_reset[w] = core_reset[w * NUM_CORES + c];
        assign s_block[w] = core_block_id[w * NUM_CORES + c];
        assign s_count[w] = core_thread_count[w * NUM_CORES + c];
        assign core_done[w * NUM_CORES + c] = s_done[w];
      end
      sm #(
        .DATA_BITS(DATA_BITS), .DATA_ADDR_BITS(DATA_ADDR_BITS),
        .PROGRAM_ADDR_BITS(PROGRAM_ADDR_BITS), .PROGRAM_BITS(PROGRAM_BITS),
        .THREADS_PER_BLOCK(THREADS_PER_BLOCK),
        .WARPS(WARPS), .ICACHE_LINES(ICACHE_LINES), .DIVERGE(DIVERGE), .PIPELINE(PIPELINE)
      ) core_inst (
        .clk, .reset,                              // the cache outlives blocks; warps reset one by one
        .warp_reset (s_reset), .start (s_start), .done (s_done),
        .block_id (s_block), .thread_count (s_count),
        .program_mem_read_valid   (fetch_valid[c]),
        .program_mem_read_address (fetch_address[c]),
        .program_mem_read_ready   (fetch_ready[c]),
        .program_mem_read_data    (fetch_data[c]),
        .data_mem_read_valid    (rv), .data_mem_read_address  (ra),
        .data_mem_read_ready    (rr), .data_mem_read_data     (rd),
        .data_mem_write_valid   (wv), .data_mem_write_address (wa),
        .data_mem_write_data    (wd), .data_mem_write_ready   (wr)
      );
    end

    for (genvar t = 0; t < TW; t++) begin : lanes
      localparam int L = c * TW + t;
      assign lsu_read_valid[L]    = rv[t];
      assign lsu_read_address[L]  = ra[t];
      assign rr[t]                = lsu_read_ready[L];
      assign rd[t]                = lsu_read_data[L];
      assign lsu_write_valid[L]   = wv[t];
      assign lsu_write_address[L] = wa[t];
      assign lsu_write_data[L]    = wd[t];
      assign wr[t]                = lsu_write_ready[L];
    end
  end

endmodule
