`timescale 1ns/1ps
module ahb2hbus #(parameter integer
  ADDR_BITS       = 24, // Address in bytes.
  DATA_BITS       = 32, // AHB data width. Can be 32 or 64.
  NUM_DEV         = 2,  // Number of HyperRAM devices.
  ADQ_BITS        = 8,  // ADQ bits in each device
  LATENCY_CNT     = 7   // Supported latencies: 3, 4, 5, 6, 7
) (
  input      reset,
  output reg dma_int,

  input                        ahb_clock,
  input      [1:0]             ahb_htrans,
  input                        ahb_hready,
  input                        ahb_hwrite,
  input      [ADDR_BITS:0]     ahb_haddr,     // 1 extra bit to access registers
  input      [2:0]             ahb_hsize,
  input      [2:0]             ahb_hburst,
  input      [DATA_BITS/8-1:0] ahb_hstrb,
  input      [DATA_BITS-1:0]   ahb_hwdata,
  output reg [DATA_BITS-1:0]   ahb_hrdata,
  output reg                   ahb_hresp,
  output reg                   ahb_hreadyout,
  output                       ahb_resetn,

  output reg [1:0]             mst_ahb_htrans,
  output                       mst_ahb_hready,
  output                       mst_ahb_hwrite,
  output reg [31:0]            mst_ahb_haddr,
  output     [2:0]             mst_ahb_hsize,
  output     [2:0]             mst_ahb_hburst,
  output     [DATA_BITS-1:0]   mst_ahb_hwdata,
  input      [DATA_BITS-1:0]   mst_ahb_hrdata,
  input                        mst_ahb_hresp,
  input                        mst_ahb_hreadyout,

  input                               hbus_clk,
  input                               hbus_clk90,
  inout      [ADQ_BITS*NUM_DEV-1:0]   hbus_adq,
  inout      [ADQ_BITS/8*NUM_DEV-1:0] hbus_rwds,
  output     [NUM_DEV-1:0]            hbus_clk_out,
  output reg [NUM_DEV-1:0]            hbus_csn,
  output     [NUM_DEV-1:0]            hbus_resetn
);
parameter RWDS_BITS = ADQ_BITS / 8;
parameter DATA_RATIO = DATA_BITS / (ADQ_BITS * 2 * NUM_DEV); // Must be an integer
parameter FIFO_SYNC_DELAY = 3;

parameter IN_FIFO_CNT = NUM_DEV * RWDS_BITS;
parameter IN_FIFO_DEPTH_BITS = 8;
parameter IN_FIFO_DEPTH_BITS_R = IN_FIFO_DEPTH_BITS - $clog2(DATA_RATIO);
parameter IN_FIFO_DEPTH = (1 << IN_FIFO_DEPTH_BITS);
parameter IN_FIFO_WIDTH = ADQ_BITS * 2 / RWDS_BITS; // 16
parameter IN_FIFO_WIDTH_R = DATA_BITS / IN_FIFO_CNT; // = IN_FIFO_WIDTH * DATA_RATIO;

parameter OUT_FIFO_DEPTH_BITS_R = 8;
parameter OUT_FIFO_DEPTH_BITS = OUT_FIFO_DEPTH_BITS_R - $clog2(DATA_RATIO);
parameter OUT_FIFO_DEPTH = (1 << OUT_FIFO_DEPTH_BITS);
parameter OUT_FIFO_WIDTH = DATA_BITS + DATA_BITS / 8;
parameter OUT_FIFO_WIDTH_R = (ADQ_BITS + RWDS_BITS) * NUM_DEV * 2;

parameter HBUS_IDLE    = 0;
parameter HBUS_CA      = 1;
parameter HBUS_LATENCY = 2;
parameter HBUS_WRITE   = 3;
parameter HBUS_READ    = 4;
parameter HBUS_READY   = 5;

parameter DMA_ADDR_BASE = (32'b11 << (ADDR_BITS-1));
parameter DMA_ADDR_CTRL = DMA_ADDR_BASE + 0;
parameter DMA_ADDR_HBUS = DMA_ADDR_BASE + 4;
parameter DMA_ADDR_MST  = DMA_ADDR_BASE + 8;

parameter DMA_IDLE  = 0;
parameter DMA_START = 1;
parameter DMA_SEQ   = 2;

parameter DMA_BURST = 16; // INCR16

reg [3:0] dma_burst_cnt;
reg dma_ahb_write;
reg dma_ahb_read;
reg dma_en;
reg dma_write;
reg dma_running;
reg [10:0] dma_size;
reg dma_active;
reg [ADDR_BITS-1:0] dma_hbus_addr;
reg [3:0] dma_ahb_addr;
reg mst_data_phase;
reg [IN_FIFO_CNT-1:0] dma_fifo_rdreq;
// Launch a HBUS operation every 4 AHB burst
wire dma_hbus_burst = dma_size[1:0] > 0;

wire dma_wrreq;
wire dma_rdreq = &dma_fifo_rdreq;
wire is_dma_addr = ahb_haddr[ADDR_BITS-:2] == 2'b11;
wire dma_start = dma_en && !dma_running;
wire dma_pause_fifo = dma_running && !(mst_ahb_htrans[1] && mst_ahb_hreadyout);
wire dma_stop = !dma_active && dma_burst_cnt == 0 && mst_ahb_hreadyout;

reg [2:0] ahb_state, hbus_state;

wire burst_type = (ahb_hburst == 2 || ahb_hburst == 4 || ahb_hburst == 6) ? 1'b0 : 1'b1;

parameter AHB_RESET_DELAY = 7; // Delayed AHB reset for HRAM to recover from standby (tRH)
reg [AHB_RESET_DELAY-1:0] ahb_rstn_reg;
wire ahb_rstn = ahb_rstn_reg[AHB_RESET_DELAY-1];
assign ahb_resetn = ahb_rstn;
wire ahb_start = ahb_htrans == 2'b10 && ahb_hreadyout && !ahb_hresp;
wire ahb_hbus = ahb_start && !is_dma_addr;
wire ahb_dma  = ahb_start && is_dma_addr;
reg ahb_running, ahb_running_d;
reg ahb_pending;
reg ahb_trigger;
reg ahb_seq;
reg ahb_hreadyout_rd;

reg [47:0] ahb_ca;
wire [31:0] sys_word_addr = ahb_haddr[ADDR_BITS-1:RWDS_BITS*NUM_DEV];
wire [31:0] dma_word_addr = dma_hbus_addr[ADDR_BITS-1:RWDS_BITS*NUM_DEV];
wire ahb_ca_rd_wrn = ahb_ca[47];
wire ahb_ca_reg_memn = ahb_ca[46];

reg [1:0] hbus_rstn_reg;
reg [47:0] hbus_ca;
reg adq_oe;
reg [NUM_DEV-1:0] adq_out_oe;
reg [NUM_DEV-1:0] clk_oe;
reg [NUM_DEV-1:0] clk_out_oe;
reg [NUM_DEV-1:0] clk_rst;
reg hbus_ca_del;
reg [1:0] hbus_ca_cnt;
reg [3:0] hbus_lat_cnt;
reg [1:0] hbus_data_cnt;
reg hbus_running;
reg hbus_ca_rd_wrn;
reg hbus_ca_reg_memn;
reg hbus_seq;
reg hbus_add_lat;
reg hbus_add_lat_d;
wire rwds_oe = !hbus_ca_rd_wrn && !hbus_ca_reg_memn && (hbus_state == HBUS_WRITE || hbus_state == HBUS_IDLE);
wire hbus_rstn = hbus_rstn_reg[1];

reg  [OUT_FIFO_WIDTH-1:0] out_fifo_data;
wire [(ADQ_BITS+RWDS_BITS)*NUM_DEV*2-1:0] out_fifo_q;
reg  out_fifo_wrreq;
wire out_fifo_wrempty;
wire out_fifo_rdempty;
reg  out_fifo_rdreq_reg;
wire out_fifo_rdreq = !out_fifo_rdempty && out_fifo_rdreq_reg;
wire [OUT_FIFO_DEPTH_BITS-1:0] out_fifo_wrusedw;
wire out_fifo_half_full = out_fifo_wrusedw[OUT_FIFO_DEPTH_BITS-1];

reg  [IN_FIFO_CNT-1:0] in_fifo_reset;
wire [IN_FIFO_CNT-1:0] in_fifo_wrclk;
reg  [IN_FIFO_CNT-1:0] in_fifo_wrreq;
reg  [IN_FIFO_CNT-1:0] in_fifo_wrreq_rst;
wire [IN_FIFO_CNT-1:0] in_fifo_rdempty;
wire [IN_FIFO_CNT-1:0] in_fifo_rdreq;
wire [IN_FIFO_CNT-1:0] in_fifo_half_full;
reg  in_fifo_half_full_reg;
wire [ADQ_BITS*2*NUM_DEV-1:0] in_fifo_data;
wire [IN_FIFO_WIDTH_R-1:0] in_fifo_q[IN_FIFO_CNT];

reg  [ADQ_BITS-1:0] adq_out_h[NUM_DEV];
reg  [ADQ_BITS-1:0] adq_out_l[NUM_DEV];
wire [ADQ_BITS-1:0] adq_in_h[NUM_DEV];
wire [ADQ_BITS-1:0] adq_in_l[NUM_DEV];

reg [RWDS_BITS-1:0] rwds_h[NUM_DEV];
reg [RWDS_BITS-1:0] rwds_l[NUM_DEV];
reg [NUM_DEV-1:0]   rwds_out_oe;

reg  [RWDS_BITS*NUM_DEV-1:0] rwds_reg;
wire [RWDS_BITS*NUM_DEV-1:0] rwds_in;
wire rwds_2x_latency = |rwds_reg;
wire hbus_extend_latency = hbus_add_lat && !hbus_add_lat_d && rwds_2x_latency;
wire hbus_lat_ending = hbus_lat_cnt == 0 || (hbus_lat_cnt == 4'he && LATENCY_CNT == 3 && !hbus_extend_latency);

wire [DATA_BITS-1:0] hbus_hrdata;

assign mst_ahb_hready = mst_ahb_hreadyout;
assign mst_ahb_hwrite = !dma_write;
assign mst_ahb_hsize  = DATA_BITS == 32 ? 3'b010 : 3'b011; // WORD/DWORD access
assign mst_ahb_hburst = 3'b111; // INCR16
assign mst_ahb_hwdata = hbus_hrdata;

assign dma_wrreq = mst_data_phase && mst_ahb_hreadyout && dma_write;

dcfifo_mixed_widths	out_fifo (
  .wrclk    (ahb_clock       ),
  .wrreq    (out_fifo_wrreq  ),
  .data     (out_fifo_data   ),
  .rdclk    (hbus_clk        ),
  .rdreq    (out_fifo_rdreq  ),
  .q        (out_fifo_q      ),
  .rdempty  (out_fifo_rdempty),
  .wrfull   (                ),
  .aclr     (!ahb_rstn       ),
`ifdef DCFIFO_HAS_ECC
  .eccstatus(                ),
`endif
  .rdfull   (                ),
  .rdusedw  (                ),
  .wrempty  (out_fifo_wrempty),
  .wrusedw  (out_fifo_wrusedw)
);
defparam
  out_fifo.intended_device_family = "Cyclone IV E",
  out_fifo.lpm_numwords = OUT_FIFO_DEPTH,
  out_fifo.lpm_widthu = OUT_FIFO_DEPTH_BITS,
  out_fifo.lpm_widthu_r = OUT_FIFO_DEPTH_BITS_R,
  out_fifo.lpm_showahead = "OFF",
  out_fifo.lpm_type = "dcfifo_mixed_widths",
  out_fifo.lpm_width = OUT_FIFO_WIDTH,
  out_fifo.lpm_width_r = OUT_FIFO_WIDTH_R,
  out_fifo.overflow_checking = "OFF",
  out_fifo.rdsync_delaypipe = FIFO_SYNC_DELAY + 2,
  out_fifo.underflow_checking = "OFF",
  out_fifo.use_eab = "ON",
  out_fifo.wrsync_delaypipe = FIFO_SYNC_DELAY + 2;

genvar grp_idx;
generate
// Group data into 18 bits for every RWDS
for (grp_idx = 0; grp_idx < DATA_BITS / 16; grp_idx = grp_idx + 1) begin : gen_ahb_fifo
  always @ (posedge ahb_clock) begin
    out_fifo_data[grp_idx*18+:18] <= dma_running ? {ahb_hstrb[grp_idx*2+:2], mst_ahb_hrdata[grp_idx*16+:16]} : {ahb_hstrb[grp_idx*2+:2], ahb_hwdata[grp_idx*16+:16]};
  end
  assign hbus_hrdata[grp_idx*16+:16] = in_fifo_q[grp_idx%IN_FIFO_CNT][grp_idx/IN_FIFO_CNT*16+:16];
end
endgenerate

always @ (posedge ahb_clock) begin
  out_fifo_wrreq <= dma_running ? dma_wrreq : (ahb_state == HBUS_WRITE && ahb_hreadyout);
end

always @ (posedge ahb_clock) begin
  if (dma_ahb_read) begin
    case (dma_ahb_addr)
      DMA_ADDR_CTRL[3:0]: ahb_hrdata <= { dma_size, 13'h0, dma_int, dma_write, dma_running };
      DMA_ADDR_HBUS[3:0]: ahb_hrdata <= dma_hbus_addr;
      DMA_ADDR_MST[3:0]:  ahb_hrdata <= mst_ahb_haddr;
    endcase
  end else begin
    ahb_hrdata <= hbus_hrdata;
  end
end

genvar f;
generate
for (f = 0; f < IN_FIFO_CNT; f = f + 1) begin : gen_in_fifo
  wire [IN_FIFO_WIDTH-1:0] fifo_data = in_fifo_data[f*IN_FIFO_WIDTH+:IN_FIFO_WIDTH];
  wire [IN_FIFO_DEPTH_BITS_R-1:0] in_fifo_rdusedw;

  dcfifo_mixed_widths	in_fifo (
    .wrclk    (in_fifo_wrclk[f]  ),
    .wrreq    (in_fifo_wrreq[f]  ),
    .data     (fifo_data         ),
    .rdclk    (ahb_clock         ),
    .rdreq    (in_fifo_rdreq[f]  ),
    .q        (in_fifo_q[f]      ),
    .rdempty  (in_fifo_rdempty[f]),
    .wrfull   (                  ),
    .aclr     (in_fifo_reset[f] & in_fifo_wrreq_rst[f]),
`ifdef DCFIFO_HAS_ECC
    .eccstatus(                  ),
`endif
    .rdfull   (                  ),
    .rdusedw  (in_fifo_rdusedw   ),
    .wrempty  (                  ),
    .wrusedw  (                  )
  );
  defparam
    in_fifo.intended_device_family = "Cyclone IV E",
    in_fifo.lpm_numwords = IN_FIFO_DEPTH,
    in_fifo.lpm_widthu = IN_FIFO_DEPTH_BITS,
    in_fifo.lpm_widthu_r = IN_FIFO_DEPTH_BITS_R,
    in_fifo.lpm_showahead = "OFF",
    in_fifo.lpm_type = "dcfifo_mixed_widths",
    in_fifo.lpm_width = IN_FIFO_WIDTH,
    in_fifo.lpm_width_r = DATA_BITS / IN_FIFO_CNT,
    in_fifo.overflow_checking = "OFF",
    in_fifo.rdsync_delaypipe = FIFO_SYNC_DELAY + 2,
    in_fifo.underflow_checking = "OFF",
    in_fifo.use_eab = "ON",
    in_fifo.wrsync_delaypipe = FIFO_SYNC_DELAY + 2;

  assign in_fifo_wrclk[f] = !rwds_in[f]; // There could be skew between multiple RWDS pins
  assign in_fifo_rdreq[f] = |in_fifo_rdempty == 0 && !dma_pause_fifo; // Wait for all in_fifo's are non-empty
  assign in_fifo_half_full[f] = in_fifo_rdusedw[IN_FIFO_DEPTH_BITS_R-1];

  always @(posedge ahb_clock or negedge ahb_rstn) begin
    if (!ahb_rstn) begin
      dma_fifo_rdreq[f] <= 1'b0;
    end else begin
      dma_fifo_rdreq[f] <= dma_running && in_fifo_rdusedw >= DMA_BURST / 2;
    end
  end

  always @(posedge ahb_clock or negedge ahb_rstn) begin
    if (!ahb_rstn) begin
      in_fifo_reset[f] <= 1'b1;
    end else if (ahb_ca_rd_wrn && (ahb_trigger || ahb_running && !ahb_running_d)) begin
      in_fifo_reset[f] <= 1'b0;
    end else if (!dma_running && !ahb_seq && ahb_hreadyout || dma_running && !ahb_seq) begin
      in_fifo_reset[f] <= 1'b1;
    end
  end

  always @(posedge hbus_clk or negedge hbus_rstn) begin
    if (!hbus_rstn) begin
      in_fifo_wrreq_rst[f] <= 1'b0;
    end else if (hbus_state == HBUS_READY) begin
      in_fifo_wrreq_rst[f] <= 1'b1;
    end else if (hbus_state == HBUS_READ) begin
      in_fifo_wrreq_rst[f] <= 1'b0;
    end
  end

  always @(posedge in_fifo_wrclk[f] or posedge in_fifo_wrreq_rst[f]) begin
    if (in_fifo_wrreq_rst[f]) begin
      in_fifo_wrreq[f] <= 1'b0;
    end else begin
      in_fifo_wrreq[f] <= 1'b1;
    end
  end
end
endgenerate

always @(posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    in_fifo_half_full_reg <= 1'b0;
  end else begin
    in_fifo_half_full_reg <= |in_fifo_half_full;
  end
end

always @ (posedge ahb_clock or posedge reset) begin
  if (reset) begin
    ahb_rstn_reg <= 0;
  end else if (!ahb_rstn) begin
    ahb_rstn_reg <= ahb_rstn_reg + 1;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_seq <= 1'b0;
  end else if (dma_running) begin
    if (dma_write && mst_ahb_htrans[0] || !dma_write && !dma_rdreq && &in_fifo_rdempty) begin
      ahb_seq <= 1'b1;
    end else if (!mst_ahb_htrans[0] && mst_ahb_hreadyout && mst_data_phase && !dma_hbus_burst) begin
      ahb_seq <= 1'b0;
    end
  end else if (ahb_running && !ahb_running_d) begin
    ahb_seq <= 1'b1;
  end else if ((ahb_state == HBUS_READ || ahb_state == HBUS_WRITE) && ahb_htrans != 2'b11) begin
    ahb_seq <= 1'b0;
  end
end

// Cross domain from hbus_clk to ahb_clock
always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_running <= 1'b0;
  end else if (!hbus_running && ahb_running && ahb_running_d && !ahb_trigger) begin
    ahb_running <= 1'b0;
  end else if (ahb_hbus || ahb_pending || dma_running && dma_active && (dma_write || dma_rdreq && ahb_trigger && ahb_seq) && mst_ahb_hreadyout) begin
    ahb_running <= 1'b1;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_pending <= 1'b0;
  end else if (ahb_hbus && (ahb_running || ahb_running_d) && !dma_running) begin
    ahb_pending <= 1'b1;
  end else if (!ahb_running_d) begin
    ahb_pending <= 1'b0;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_trigger <= 1'b0;
  end else if ((ahb_hbus || ahb_running || dma_running && dma_active) && !ahb_running_d) begin
    ahb_trigger <= 1'b1;
  end else if (hbus_running) begin
    ahb_trigger <= 1'b0;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_running_d <= 1'b0;
  end else begin
    ahb_running_d <= ahb_running;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_hreadyout_rd <= 1'b0;
  end else begin
    ahb_hreadyout_rd <= ahb_state == HBUS_READ && &in_fifo_rdreq;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_hreadyout <= 1'b1;
  end else if (ahb_start) begin
    ahb_hreadyout <= 1'b0;
  end else if (dma_ahb_read || dma_ahb_write) begin
    ahb_hreadyout <= 1'b1;
  end else if (ahb_state == HBUS_READ) begin
    ahb_hreadyout <= ahb_hreadyout_rd || ahb_hreadyout && ahb_htrans != 2'b11;
  end else if (ahb_state == HBUS_WRITE) begin
    ahb_hreadyout <= !out_fifo_half_full || ahb_htrans != 2'b11;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_hresp <= 1'b0;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_ca <= 48'h0;
  end else if (ahb_start && !dma_running) begin
    ahb_ca <= { !ahb_hwrite, ahb_haddr[ADDR_BITS], burst_type, sys_word_addr[31:3], 13'h0, sys_word_addr[2:0] };
  end else if (dma_running && !ahb_running) begin
    ahb_ca <= { !dma_write, 1'b0, 1'b1, dma_word_addr[31:3], 13'h0, dma_word_addr[2:0] };
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_ahb_write <= 1'b0;
  end else if (dma_ahb_write) begin
    dma_ahb_write <= 1'b0;
  end else if (ahb_dma && ahb_hwrite) begin
    dma_ahb_write <= 1'b1;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_ahb_read <= 1'b0;
  end else if (dma_ahb_read) begin
    dma_ahb_read <= 1'b0;
  end else if (ahb_dma && !ahb_hwrite) begin
    dma_ahb_read <= 1'b1;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_ahb_addr <= 0;
  end else if (ahb_htrans == 2'b10 && ahb_hreadyout && !ahb_hresp) begin
    dma_ahb_addr[3:2] <= ahb_haddr[3:2];
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    mst_data_phase <= 1'b0;
  end else if (mst_ahb_htrans[1]) begin
    mst_data_phase <= 1'b1;
  end else if (mst_ahb_hreadyout) begin
    mst_data_phase <= 1'b0;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_en    <= 1'b0;
    dma_write <= 1'b0;
    dma_int   <= 1'b0;
    dma_size  <= 0;
  end else if (dma_ahb_write && dma_ahb_addr == DMA_ADDR_CTRL[3:0]) begin
    dma_en    <= ahb_hwdata[0];
    dma_write <= ahb_hwdata[1];
    dma_int   <= 1'b0;
    dma_size  <= ahb_hwdata[16+:11];
  end else begin
    if (!dma_running) begin
      dma_en <= 1'b0;
    end
    if (dma_running && dma_stop) begin
      dma_int <= 1'b1;
    end
    if (dma_running && mst_ahb_htrans == 2'b10 && mst_ahb_hreadyout) begin
      dma_size <= dma_size - 1;
    end
  end
end

always @ (posedge ahb_clock) begin
  dma_active <= dma_size > 0;
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_hbus_addr <= 0;
  end else if (dma_ahb_write && dma_ahb_addr == DMA_ADDR_HBUS[3:0]) begin
    dma_hbus_addr <= { ahb_hwdata[ADDR_BITS-1:2], 2'b00 };
  end else if (mst_ahb_htrans[1] && mst_ahb_hreadyout) begin
    dma_hbus_addr <= { dma_hbus_addr[ADDR_BITS-1:2] + 1, 2'b00 };
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    mst_ahb_haddr <= 0;
  end else if (dma_ahb_write && dma_ahb_addr == DMA_ADDR_MST[3:0]) begin
    mst_ahb_haddr <= { ahb_hwdata[31:2], 2'b00 };
  end else if (mst_ahb_htrans[1] && mst_ahb_hreadyout) begin
    mst_ahb_haddr <= { mst_ahb_haddr[31:2] + 1, 2'b00 };
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_running <= 1'b0;
  end else if (dma_en) begin
    dma_running <= 1'b1;
  end else if (dma_stop) begin
    dma_running <= 1'b0;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    mst_ahb_htrans <= 2'b00;
  end else if (dma_running && mst_ahb_hreadyout) begin
    case (mst_ahb_htrans)
      2'b00: if ((!ahb_running || ahb_seq && dma_hbus_burst) && dma_active && (dma_write || dma_rdreq && ahb_seq)) mst_ahb_htrans <= 2'b10;
      2'b10: mst_ahb_htrans <= 2'b11;
      2'b11: if (dma_burst_cnt == 1) mst_ahb_htrans <= 2'b00;
    endcase
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    dma_burst_cnt <= 0;
  end else if (mst_ahb_htrans == 2'b10) begin
    dma_burst_cnt <= DMA_BURST - 1;
  end else if (mst_ahb_htrans == 2'b11 && mst_ahb_hreadyout) begin
    dma_burst_cnt <= dma_burst_cnt - 1;
  end
end

always @ (posedge ahb_clock or negedge ahb_rstn) begin
  if (!ahb_rstn) begin
    ahb_state <= HBUS_IDLE;
  end else begin
    case (ahb_state)
      HBUS_IDLE:
        if (ahb_running && !ahb_running_d || !ahb_running && ahb_pending)
          ahb_state <= HBUS_CA;
      HBUS_CA:
        ahb_state <= ahb_ca_rd_wrn ? HBUS_READ : HBUS_WRITE;
      HBUS_READ:
        if (ahb_hreadyout && ahb_htrans != 2'b11)
          ahb_state <= HBUS_IDLE;
      HBUS_WRITE:
        if (ahb_hreadyout && ahb_htrans != 2'b11)
          ahb_state <= HBUS_IDLE;
    endcase
  end
end

always @ (posedge hbus_clk or posedge reset) begin
  if (reset) begin
    hbus_rstn_reg <= 0;
  end else begin
    hbus_rstn_reg <= (hbus_rstn_reg << 1) | 1'b1;
  end
end

always @(posedge hbus_clk) begin
  if (hbus_running && hbus_state == HBUS_READY) begin
    hbus_ca <= ahb_ca;
  end else if (hbus_state == HBUS_CA) begin
    hbus_ca <= {hbus_ca[31:0], hbus_ca[47:32]};
  end
end

always @ (posedge hbus_clk) begin
  if (hbus_state == HBUS_IDLE) begin
    hbus_ca_cnt <= 2;
  end else if (hbus_state == HBUS_CA) begin
    hbus_ca_cnt <= hbus_ca_cnt - 1;
  end
  hbus_ca_del <= (hbus_state == HBUS_CA);
end

always @ (posedge hbus_clk) begin
  if (hbus_state == HBUS_CA) begin
    hbus_lat_cnt <= 4'hf;
  end else if (hbus_state == HBUS_LATENCY) begin
    if (hbus_lat_cnt == 4'he) begin
      hbus_lat_cnt <= hbus_extend_latency ? 2 * LATENCY_CNT - 4 : LATENCY_CNT - 4;
    end else begin
      hbus_lat_cnt <= hbus_lat_cnt - 1;
    end
    hbus_add_lat <= 1'b1;
  end else begin
    hbus_add_lat <= 1'b0;
  end
end

always @ (posedge hbus_clk) begin
  hbus_add_lat_d <= hbus_add_lat;
end

always @ (posedge hbus_clk) begin
  if (hbus_state == HBUS_CA) begin
    // Extra cycle for read to clock input data into fifo.
    hbus_data_cnt <= hbus_ca_rd_wrn ? 1 + DATA_RATIO : 0;
  end else if (hbus_data_cnt > 0 && (hbus_state == HBUS_READ || hbus_state == HBUS_WRITE && adq_oe)) begin
    hbus_data_cnt <= hbus_data_cnt - 1;
  end
end

always @ (posedge hbus_clk or negedge hbus_rstn) begin
  if (!hbus_rstn) begin
    out_fifo_rdreq_reg <= 1'b0;
  end else if (hbus_state == HBUS_LATENCY && hbus_lat_ending) begin
    out_fifo_rdreq_reg <= 1'b1;
  end else if (hbus_state == HBUS_CA) begin
    out_fifo_rdreq_reg <= hbus_ca_reg_memn;
  end
end

// Cross domain from ahb_clock to hbus_clk
always @ (posedge hbus_clk or negedge hbus_rstn) begin
  if (!hbus_rstn) begin
    hbus_running <= 1'b0;
  end else if (ahb_trigger) begin
    hbus_running <= 1'b1;
  end else if (hbus_state == HBUS_IDLE && out_fifo_wrempty) begin
    hbus_running <= 1'b0;
  end
end

always @ (posedge hbus_clk or negedge hbus_rstn) begin
  if (!hbus_rstn) begin
    hbus_seq <= 1'b0;
  end else if (hbus_running) begin
    hbus_seq <= ahb_seq;
  end
end

always @ (posedge hbus_clk or negedge hbus_rstn) begin
  if (!hbus_rstn) begin
    hbus_ca_rd_wrn   <= 1'b0;
    hbus_ca_reg_memn <= 1'b0;
  end else if (hbus_state == HBUS_CA && hbus_ca_cnt == 2) begin
    hbus_ca_rd_wrn   <= hbus_ca[47];
    hbus_ca_reg_memn <= hbus_ca[46];
  end
end

always @ (posedge hbus_clk or negedge hbus_rstn) begin
  if (!hbus_rstn) begin
    hbus_state <= HBUS_IDLE;
  end else begin
    case (hbus_state)
      HBUS_IDLE:
        if (!hbus_running)
          hbus_state <= HBUS_READY;
      HBUS_READY:
        if (hbus_running)
          hbus_state <= HBUS_CA;
      HBUS_CA:
        if (hbus_ca_cnt == 0)
          hbus_state <= (!hbus_ca_rd_wrn && hbus_ca_reg_memn) ? HBUS_WRITE : HBUS_LATENCY;
      HBUS_LATENCY:
        if (hbus_lat_ending)
          hbus_state <= hbus_ca_rd_wrn ? HBUS_READ : HBUS_WRITE;
      HBUS_READ:
        if (hbus_data_cnt == 0 && !hbus_seq)
          hbus_state <= HBUS_IDLE;
      HBUS_WRITE:
        if (hbus_data_cnt == 0 && adq_oe && !hbus_seq)
          hbus_state <= HBUS_IDLE;
    endcase
  end
end

always @(posedge hbus_clk or negedge hbus_rstn) begin
  if (!hbus_rstn) begin
    adq_oe <= 1'b0;
  end else if (hbus_state == HBUS_READY && hbus_running || hbus_state == HBUS_CA && hbus_ca_cnt > 0 || out_fifo_rdreq) begin
    adq_oe <= 1'b1;
  end else begin
    adq_oe <= 1'b0;
  end
end

genvar dev, rwds;
generate
for (dev = 0; dev < NUM_DEV; dev=dev+1) begin : gen_ddio
  assign hbus_resetn[dev] = hbus_rstn;
  assign in_fifo_data[ADQ_BITS*2*dev+ADQ_BITS+:ADQ_BITS] = adq_in_l[dev];
  assign in_fifo_data[ADQ_BITS*2*dev+:ADQ_BITS] = adq_in_h[dev];

  always @(posedge hbus_clk) begin
    // Pause the output clock for those lanes that don't need extra latency (rwds low).
    if (hbus_state != HBUS_LATENCY || hbus_lat_cnt <= LATENCY_CNT - 3) begin
      clk_out_oe[dev] <= clk_oe[dev];
    end else if (hbus_extend_latency) begin
      clk_out_oe[dev] <= rwds_reg[dev*RWDS_BITS];
    end
    adq_out_oe[dev] <= adq_oe;
    rwds_out_oe[dev]<= rwds_oe;
  end

  altddio_out ddio_rwds (
    .datain_h  (rwds_h[dev]                        ),
    .datain_l  (rwds_l[dev]                        ),
    .outclock  (hbus_clk                           ),
    .oe        (rwds_out_oe[dev]                   ),
    .outclocken(1'b1                               ),
    .aset      (1'b0                               ),
    .aclr      (1'b0                               ),
    .sset      (1'b0                               ),
    .sclr      (1'b0                               ),
    .dataout   (hbus_rwds[dev*RWDS_BITS+:RWDS_BITS]),
    .oe_out    (                                   )
  );
  defparam
    ddio_rwds.width = RWDS_BITS,
    ddio_rwds.power_up_high = "OFF",
    ddio_rwds.intended_device_family = "Cyclone IV E",
    ddio_rwds.oe_reg = "REGISTERED",
    ddio_rwds.extend_oe_disable = "OFF",
    ddio_rwds.invert_output = "OFF";

  assign rwds_in[dev*RWDS_BITS+:RWDS_BITS] = hbus_rwds[dev*RWDS_BITS+:RWDS_BITS];
  always @ (posedge hbus_clk) begin
    rwds_reg[dev*RWDS_BITS+:RWDS_BITS] <= hbus_rwds[dev*RWDS_BITS+:RWDS_BITS];
  end

  always @(posedge hbus_clk or negedge hbus_rstn) begin
    if (!hbus_rstn) begin
      hbus_csn[dev] <= 1'b1;
    end else if (hbus_state == HBUS_CA) begin
      hbus_csn[dev] <= 1'b0;
    end else if (hbus_state == HBUS_IDLE && !hbus_running) begin
      hbus_csn[dev] <= 1'b1;
    end
  end

  for (rwds = 0; rwds < RWDS_BITS; rwds = rwds + 1) begin : gen_adq
    always @(posedge hbus_clk) begin
      adq_out_h[dev][rwds*8+:8] <= (hbus_state == HBUS_CA || hbus_state == HBUS_LATENCY) ? hbus_ca[47:40] : out_fifo_q[(dev*RWDS_BITS+rwds)*18+8+:8];
      adq_out_l[dev][rwds*8+:8] <= (hbus_state == HBUS_CA || hbus_state == HBUS_LATENCY) ? hbus_ca[39:32] : out_fifo_q[(dev*RWDS_BITS+rwds)*18+0+:8];
      rwds_h[dev][rwds]         <= ~out_fifo_q[(dev*RWDS_BITS+rwds)*18+17];
      rwds_l[dev][rwds]         <= ~out_fifo_q[(dev*RWDS_BITS+rwds)*18+16];
    end
    altddio_bidir ddio_adq (
      .padio          (hbus_adq[dev*ADQ_BITS+rwds*8+:8] ),
      .aclr           (1'b0                             ),
      .datain_h       (adq_out_h[dev][rwds*8+:8]        ),
      .datain_l       (adq_out_l[dev][rwds*8+:8]        ),
      .inclock        (in_fifo_wrclk[dev*RWDS_BITS+rwds]),
      .inclocken      (1'b1                             ),
      .oe             (adq_out_oe[dev]                  ),
      .outclock       (hbus_clk                         ),
      .outclocken     (1'b1                             ),
      .dataout_h      (adq_in_h[dev][rwds*8+:8]         ),
      .dataout_l      (adq_in_l[dev][rwds*8+:8]         ),
      .aset           (1'b0                             ),
      .combout        (                                 ),
      .dqsundelayedout(                                 ),
      .oe_out         (                                 ),
      .sclr           (1'b0                             ),
      .sset           (1'b0                             ));
    defparam
      ddio_adq.extend_oe_disable = "OFF",
      ddio_adq.implement_input_in_lcell = "OFF",
      ddio_adq.intended_device_family = "Cyclone IV E",
      ddio_adq.invert_output = "OFF",
      ddio_adq.lpm_hint = "UNUSED",
      ddio_adq.lpm_type = "altddio_bidir",
      ddio_adq.oe_reg = "REGISTERED",
      ddio_adq.power_up_high = "OFF",
      ddio_adq.width = 8;
  end

  always @(posedge hbus_clk or negedge hbus_rstn) begin
    if (!hbus_rstn) begin
      clk_oe[dev] <= 1'b0;
    end else if (hbus_state == HBUS_LATENCY && hbus_lat_ending && !hbus_ca_rd_wrn && !out_fifo_rdreq) begin
      clk_oe[dev] <= 1'b0;
    end else if (hbus_state == HBUS_READY && hbus_running || hbus_state == HBUS_CA && !(!hbus_ca_rd_wrn && hbus_ca_reg_memn && hbus_ca_cnt == 0)) begin
      clk_oe[dev] <= 1'b1;
    end else if (out_fifo_rdreq && (hbus_state == HBUS_CA || hbus_state == HBUS_WRITE && !(hbus_ca_reg_memn && adq_oe) || // Only 1 clock cycle in reg write data
      hbus_state == HBUS_IDLE) || hbus_state == HBUS_LATENCY || hbus_state == HBUS_READ && !in_fifo_half_full_reg) begin
      clk_oe[dev] <= 1'b1;
    end else begin
      clk_oe[dev] <= 1'b0;
    end
  end

  always @(negedge hbus_clk or negedge hbus_rstn) begin
    if (!hbus_rstn) begin
      clk_rst[dev] <= 1'b1;
    end else begin
      clk_rst[dev] <= !clk_out_oe[dev];
    end
  end

  altddio_out ddio_clk (
    .datain_h  (!clk_rst[dev]    ),
    .datain_l  (1'b0             ),
    .outclock  (hbus_clk90       ),
    .oe        (1'b1             ),
    .outclocken(1'b1             ),
    .aset      (1'b0             ),
    .aclr      (1'b0             ),
    .sset      (1'b0             ),
    .sclr      (1'b0             ),
    .dataout   (hbus_clk_out[dev]),
    .oe_out    (                 )
  );
  defparam
    ddio_clk.width = 1,
    ddio_clk.power_up_high = "OFF",
    ddio_clk.intended_device_family = "Cyclone IV E",
    ddio_clk.oe_reg = "UNREGISTERED",
    ddio_clk.extend_oe_disable = "OFF",
    ddio_clk.invert_output = "OFF";
end
endgenerate

endmodule
