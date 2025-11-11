module hram_ip (
  inout       [7:0]  hbus_adq,
  output tri0        hbus_clk_out,
  output tri0        hbus_csn,
  output tri0        hbus_resetn,
  inout              hbus_rwds,
  input              hbus_clk90_out_data,
  input              hbus_clk90_out_en,
  input              hbus_clk_out_data,
  input              hbus_clk_out_en,
  input              sys_clock,
  input              bus_clock,
  input              resetn,
  input              stop,
  input       [1:0]  mem_ahb_htrans,
  input              mem_ahb_hready,
  input              mem_ahb_hwrite,
  input       [31:0] mem_ahb_haddr,
  input       [2:0]  mem_ahb_hsize,
  input       [2:0]  mem_ahb_hburst,
  input       [31:0] mem_ahb_hwdata,
  output tri1        mem_ahb_hreadyout,
  output tri0        mem_ahb_hresp,
  output tri0 [31:0] mem_ahb_hrdata,
  output tri0        slave_ahb_hsel,
  output tri1        slave_ahb_hready,
  input              slave_ahb_hreadyout,
  output tri0 [1:0]  slave_ahb_htrans,
  output tri0 [2:0]  slave_ahb_hsize,
  output tri0 [2:0]  slave_ahb_hburst,
  output tri0        slave_ahb_hwrite,
  output tri0 [31:0] slave_ahb_haddr,
  output tri0 [31:0] slave_ahb_hwdata,
  input              slave_ahb_hresp,
  input       [31:0] slave_ahb_hrdata,
  output tri0 [3:0]  ext_dma_DMACBREQ,
  output tri0 [3:0]  ext_dma_DMACLBREQ,
  output tri0 [3:0]  ext_dma_DMACSREQ,
  output tri0 [3:0]  ext_dma_DMACLSREQ,
  input       [3:0]  ext_dma_DMACCLR,
  input       [3:0]  ext_dma_DMACTC,
  output tri0 [3:0]  local_int
);
assign slave_ahb_hsel = slave_ahb_htrans[1];

wire hbus_clk   = hbus_clk_out_data;
wire hbus_clk90 = hbus_clk90_out_data;

ahb2hbus #(
  .ADDR_BITS   (23), // Address in bytes.
  .DATA_BITS   (32), // AHB data width. Can be 32 or 64.
  .NUM_DEV     (1),  // Number of HyperRAM devices.
  .ADQ_BITS    (8),  // ADQ bits in each device
  .LATENCY_CNT (7)   // Supported latencies: 5, 6, 7
) u_ahb2hbus (
  .reset     (!resetn   ),
  .ahb_clock (sys_clock ),
  .ahb_resetn(ahb_resetn),
  .dma_int   (local_int[0]),

  .ahb_htrans   (mem_ahb_htrans   ),
  .ahb_hready   (mem_ahb_hready   ),
  .ahb_hwrite   (mem_ahb_hwrite   ),
  .ahb_haddr    (mem_ahb_haddr[23:0]),
  .ahb_hsize    (mem_ahb_hsize    ),
  .ahb_hburst   (mem_ahb_hburst   ),
  .ahb_hstrb    (4'b1111          ),
  .ahb_hwdata   (mem_ahb_hwdata   ),
  .ahb_hrdata   (mem_ahb_hrdata   ),
  .ahb_hresp    (mem_ahb_hresp    ),
  .ahb_hreadyout(mem_ahb_hreadyout),

  .mst_ahb_htrans   (slave_ahb_htrans   ),
  .mst_ahb_hready   (slave_ahb_hready   ),
  .mst_ahb_hwrite   (slave_ahb_hwrite   ),
  .mst_ahb_haddr    (slave_ahb_haddr    ),
  .mst_ahb_hsize    (slave_ahb_hsize    ),
  .mst_ahb_hburst   (slave_ahb_hburst   ),
  .mst_ahb_hwdata   (slave_ahb_hwdata   ),
  .mst_ahb_hrdata   (slave_ahb_hrdata   ),
  .mst_ahb_hresp    (slave_ahb_hresp    ),
  .mst_ahb_hreadyout(slave_ahb_hreadyout),

  .hbus_clk    (hbus_clk    ),
  .hbus_clk90  (hbus_clk90  ),
  .hbus_adq    (hbus_adq    ),
  .hbus_rwds   (hbus_rwds   ),
  .hbus_clk_out(hbus_clk_out),
  .hbus_csn    (hbus_csn    ),
  .hbus_resetn (hbus_resetn )
);

endmodule
