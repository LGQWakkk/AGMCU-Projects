### AGRV2KL64H HyperRAM reference design

* Files
  - ahb2hbus.v: convert AHB to HyperBUS.
  - hram_ip.v: integrate ahb2hbus with MCU core.
  - hram.ve: clock definition and pin assignment.
  - hram.sdc: timing constraint, very important to achieve highest FMAX.
* 2 clocks must be provided for HyperRAM using PLL:
  - Hyper bus clock, must be same or faster than the MCU system clock. Max: 200MHz
  - 90 degree shifted hyper bus clock.
* 2 kinds of access are supported:
  - Direct read and write. More convenient but can only provide 20-30MB/s data rate.
  - Using DMA. This is less convenient but can provide a data rate of 200MB+.
    * This DMA is included in the refrence design and is not the system DMA controller in MCU core.
    * To start a DMA transfer, first set the desired HyperRAM address and MCU system address, then write 
      the transfer direction and size to the DMA control register.
* HyperRAM variable latency and non-default initial latency values are supported. If used, they must be 
  written to HyperRAM CR0 (0x60801000) as the first transaction.
* Address base: 0x60000000
  | Offset              | Funcion                                     | Data Rate | Access |
  | ---                 | ---                                         | ---       | ---    |
  | 0x000000 - 0x7ffffc | HyperRAM direct memory read/write           | 20-30MB/s | 32-bit |
  | 0x800000            | HyperRAM read ID register 0 (ID0)           | -         | 16-bit |
  | 0x800002            | HyperRAM read ID register 1 (ID1)           | -         | 16-bit |
  | 0x801000            | HyperRAM read/write config register 0 (CR0) | -         | 16-bit |
  | 0x801002            | HyperRAM read/write config register 1 (CR1) | -         | 16-bit |
  | 0xc00000            | DMA control register                        | 200MB+/s  | 32-bit |
  | 0xc00004            | DMA HyperRAM address                        | -         | 32-bit |
  | 0xc00008            | DMA MCU system address                      | -         | 32-bit |
  
