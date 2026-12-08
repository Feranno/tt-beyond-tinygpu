// Instruction port for one core (beyond tiny-gpu): the fetchers of the core's warps share one
// program memory port. With LINES > 0 it is also an instruction cache: direct-mapped, one
// instruction per line, kept across blocks, so a repeat fetch is answered here in 1 clock
// instead of a trip through the program memory controller.
module icache
  import gpu_pkg::*;
#(
  parameter int WARPS             = 1,   // fetchers sharing this port
  parameter int LINES             = 0,   // cache lines (power of 2); 0 = no cache, just share the port
  parameter int PROGRAM_ADDR_BITS = 8,
  parameter int PROGRAM_BITS      = 16,
  localparam int IDX_BITS         = LINES > 1 ? $clog2(LINES) : 1,
  localparam int W_BITS           = WARPS > 1 ? $clog2(WARPS) : 1
) (
  input  logic clk,
  input  logic reset,
  // from each warp's fetcher (same handshake as a memory controller consumer)
  input  logic [WARPS-1:0]                        f_valid,
  input  logic [WARPS-1:0][PROGRAM_ADDR_BITS-1:0] f_address,
  output logic [WARPS-1:0]                        f_ready,
  output logic [WARPS-1:0][PROGRAM_BITS-1:0]      f_data,
  // to the program memory controller
  output logic                         m_valid,
  output logic [PROGRAM_ADDR_BITS-1:0] m_address,
  input  logic                         m_ready,
  input  logic [PROGRAM_BITS-1:0]      m_data,
  output logic [31:0]                  hits      // instructions answered by the cache (for reports)
);
  if (WARPS == 1 && LINES == 0) begin : wire_through
    assign m_valid = f_valid[0], m_address = f_address[0], f_ready[0] = m_ready, f_data[0] = m_data, hits = '0;
  end else begin : arbiter
    logic                         busy;
    logic [W_BITS-1:0]            owner, ptr, pick;
    logic                         any;
    logic [PROGRAM_ADDR_BITS-1:0] tag  [LINES > 0 ? LINES : 1];
    logic [PROGRAM_BITS-1:0]      line [LINES > 0 ? LINES : 1];
    logic [(LINES > 0 ? LINES : 1)-1:0] valid;
    logic [IDX_BITS-1:0]          idx;
    logic                         hit;

    // Round-robin: the first warp at or after ptr that wants an instruction and isn't being answered.
    // A function in a continuous assign, not always_comb: Icarus misses changes to f_valid there,
    // because its bits are driven from separate generate blocks.
    function automatic logic [W_BITS:0] first_from(input logic [WARPS-1:0] want, input logic [W_BITS-1:0] from);
      first_from = '0;
      for (int k = WARPS - 1; k >= 0; k--)
        if (want[(int'(from) + k) % WARPS]) first_from = {1'b1, W_BITS'((int'(from) + k) % WARPS)};
    endfunction
    assign {any, pick} = first_from(f_valid & ~f_ready, ptr);
    assign idx = IDX_BITS'(f_address[pick]);
    assign hit = LINES > 0 && valid[idx] && tag[idx] == f_address[pick];

    always_ff @(posedge clk) begin
      if (reset) begin
        busy <= 1'b0; owner <= '0; ptr <= '0; m_valid <= 1'b0; m_address <= '0;
        f_ready <= '0; f_data <= '0; valid <= '0; hits <= '0;
      end else begin
        f_ready <= '0;                                   // ready is a one-clock pulse
        if (!busy) begin
          if (any) begin
            ptr <= W_BITS'((int'(pick) + 1) % WARPS);
            if (hit) begin
              f_ready[pick] <= 1'b1; f_data[pick] <= line[idx]; hits <= hits + 1;
            end else begin
              busy <= 1'b1; owner <= pick; m_valid <= 1'b1; m_address <= f_address[pick];
            end
          end
        end else if (m_ready) begin
          busy <= 1'b0; m_valid <= 1'b0;
          f_ready[owner] <= 1'b1; f_data[owner] <= m_data;
          if (LINES > 0) begin
            valid[IDX_BITS'(m_address)] <= 1'b1;
            tag[IDX_BITS'(m_address)]   <= m_address;
            line[IDX_BITS'(m_address)]  <= m_data;
          end
        end
      end
    end
  end
endmodule
