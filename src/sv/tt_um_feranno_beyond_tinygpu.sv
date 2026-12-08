// Tiny Tapeout top level: your GPU behind 24 pins, with memory on the host's side.
// Guide: sandbox/guide/tapeout-1.md to tapeout-3.md
//
// Tiny Tapeout gives every design the same pins: 8 in (ui_in), 8 out (uo_out), 8 that can go
// either way (uio_*), plus clk, rst_n (0 = reset) and ena. There is no room on the chip for the
// GPU's 256 x 16 program memory and 256 x 8 data memory, so the host (the microcontroller on the
// demo board, or the cocotb test) keeps them and answers the GPU's requests one byte at a time:
//
//   uo_out[7:0]  address the GPU wants; for a store, then the byte to store
//   ui_in[7:0]   the byte the host answers with; before start, the thread count
//   uio[0] out   req       the GPU is waiting on the host
//   uio[1] out   is_prog   the request is an instruction fetch (2 bytes: low, then high)
//   uio[2] out   is_write  the request is a store (2 bytes out: address, then data)
//   uio[3] out   done      every thread has finished
//   uio[4] in    start     hold at 1 to run
//   uio[5] in    strobe    host: a 0 -> 1 edge means "I took / I put the byte"
//   uio[6] in    dcr_we    host: a 0 -> 1 edge writes ui_in as the thread count
//   uio[7] out   second    0 = first byte of this request, 1 = second byte
//
// The host's pins change whenever the host likes, not on our clock, so each one passes through
// two flip-flops first (a synchronizer), and the bridge acts on the edge, once.
module tt_um_feranno_beyond_tinygpu (
  input  wire [7:0] ui_in,
  output wire [7:0] uo_out,
  input  wire [7:0] uio_in,
  output wire [7:0] uio_out,
  output wire [7:0] uio_oe,     // 1 = this uio pin is an output
  input  wire       ena,        // 1 = this design is selected (always 1 once powered)
  input  wire       clk,
  input  wire       rst_n       // 0 = reset
);
  localparam int DW = 8, AW = 8, PW = 16;
  // Reset through one flip-flop. Wired straight from the pin, rst_n would reach every flip-flop's
  // reset before the clock does (the clock goes through a tree of buffers first), and each one would
  // need a delay cell to meet hold time: 2,615 of them on 8x2. From a flip-flop, it travels the same tree.
  logic reset;
  always_ff @(posedge clk) reset <= !rst_n;

  // ---- part 1: the GPU, one core of 4 threads, one memory channel of each kind -------------
  logic start, done, dcr_we;
  logic p_rv, p_rr;  logic [AW-1:0] p_ra;  logic [PW-1:0] p_rd;
  logic d_rv, d_rr, d_wv, d_wr;  logic [AW-1:0] d_ra, d_wa;  logic [DW-1:0] d_rd, d_wd;

  gpu_chip gpu_inst (   // your warp core from step 16, in tests/bench/gpu_chip.sv
    .clk, .reset, .start, .done,
    .dcr_write_enable(dcr_we), .dcr_write_data(ui_in),
    .program_mem_read_valid(p_rv), .program_mem_read_address(p_ra),
    .program_mem_read_ready(p_rr), .program_mem_read_data(p_rd),
    .data_mem_read_valid(d_rv), .data_mem_read_address(d_ra),
    .data_mem_read_ready(d_rr), .data_mem_read_data(d_rd),
    .data_mem_write_valid(d_wv), .data_mem_write_address(d_wa),
    .data_mem_write_data(d_wd), .data_mem_write_ready(d_wr));

  // ---- part 2: the host's pins, synchronized; strobe and dcr_we become one-clock pulses ---------
  logic [1:0] start_s, strobe_s, dcr_s;
  logic       strobe_q, dcr_q;
  always_ff @(posedge clk) begin
    if (reset) begin
      start_s <= '0; strobe_s <= '0; dcr_s <= '0; strobe_q <= 1'b0; dcr_q <= 1'b0;
    end else begin
      start_s  <= {start_s[0],  uio_in[4]};
      strobe_s <= {strobe_s[0], uio_in[5]};
      dcr_s    <= {dcr_s[0],    uio_in[6]};
      strobe_q <= strobe_s[1];
      dcr_q    <= dcr_s[1];
    end
  end
  assign start     = start_s[1];
  assign dcr_we    = dcr_s[1] && !dcr_q;          // one clock per 0 -> 1 edge
  wire   strobe    = strobe_s[1] && !strobe_q;

  // ---- part 2 and 3: the bridge, one request at a time ----------------------------------------
  typedef enum logic [2:0] {IDLE, PROG_LO, PROG_HI, DATA_RD, WR_ADDR, WR_DATA, ACK} bridge_t;
  bridge_t st;
  logic [7:0] lo;                                  // low byte of an instruction, while we wait for the high one

  always_ff @(posedge clk) begin
    if (reset) begin
      st <= IDLE; lo <= '0; p_rr <= 1'b0; d_rr <= 1'b0; d_wr <= 1'b0; p_rd <= '0; d_rd <= '0;
    end else case (st)
      IDLE: if (p_rv) st <= PROG_LO;               // instruction fetches first
            else if (d_rv) st <= DATA_RD;
            else if (d_wv) st <= WR_ADDR;
      PROG_LO: if (strobe) begin lo <= ui_in; st <= PROG_HI; end
      PROG_HI: if (strobe) begin p_rd <= {ui_in, lo}; p_rr <= 1'b1; st <= ACK; end
      DATA_RD: if (strobe) begin d_rd <= ui_in; d_rr <= 1'b1; st <= ACK; end
      WR_ADDR: if (strobe) st <= WR_DATA;
      WR_DATA: if (strobe) begin d_wr <= 1'b1; st <= ACK; end
      ACK: begin                                   // ready was high for one clock; the GPU drops valid now
        p_rr <= 1'b0; d_rr <= 1'b0; d_wr <= 1'b0; st <= IDLE;
      end
      default: st <= IDLE;
    endcase
  end

  wire fetching = st == PROG_LO || st == PROG_HI;
  wire storing  = st == WR_ADDR || st == WR_DATA;
  wire req      = fetching || storing || st == DATA_RD;
  wire second   = st == PROG_HI || st == WR_DATA;
  assign uo_out = fetching        ? p_ra
                : st == DATA_RD   ? d_ra
                : st == WR_ADDR   ? d_wa
                : st == WR_DATA   ? d_wd
                : 8'h00;
  assign uio_out = {second, 3'b000, done, storing, fetching, req};
  assign uio_oe  = 8'b1000_1111;

  wire _unused = &{ena, uio_in[7], uio_in[3:0], 1'b0};
endmodule
