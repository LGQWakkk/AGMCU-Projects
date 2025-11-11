#ifndef HRAM_IP
#define HRAM_IP

#include "board.h"

#define HRAM_BASE MMIO_BASE
#define HRAM_DATA HRAM_BASE
// HRAM配置寄存器基地址
#define HRAM_REG (HRAM_BASE | (1 << 23)) // HRAM_BASE | 0x800000
// HRAM DMA配置寄存器基地址
#define HRAM_DMA (HRAM_BASE | (3 << 22)) // HRAM_BASE | 0xC00000

#define HRAM_ID0 0x0
#define HRAM_ID1 0x1
#define HRAM_CR0 0x800
#define HRAM_CR1 0x801

#define HRAM_CR0_LATENCY          2  // Default initial latency 7
#define HRAM_CR0_DRIVE_STRENGTH   0
#define HRAM_CR0_FIXED_LATENCY    (1 << 3)
#define HRAM_CR0_VARIABLE_LATENCY (0 << 3)

#define HRAM_DMA_CTRL (HRAM_DMA + 0) // DMA control register
#define HRAM_DMA_HRAM (HRAM_DMA + 4) // DMA HyperRAM address
#define HRAM_DMA_SYS  (HRAM_DMA + 8) // DMA MCU system address

#define HRAM_DMA_EN    (1 << 0)
#define HRAM_DMA_WRITE (1 << 1)
#define HRAM_DMA_READ  (0 << 1)
#define HRAM_DMA_SIZE(__size) (__size << 16)

#define HRAM_DMA_XFER_BYTES 64 // Number of bytes for each DMA transfer

// Write HyperRAM register
static inline void HRAM_WriteReg(uint32_t addr, uint16_t data)
{
	*(uint16_t *)(HRAM_REG | (addr << 1)) = data;
}

// Read HyperRAM register
static inline uint16_t HRAM_ReadReg(uint32_t addr)
{
	return *(uint16_t *)(HRAM_REG | (addr << 1));
}

static inline void HRAM_SetDmaHramAddr(uint32_t addr)
{
	WR_REG(HRAM_DMA_HRAM, addr);
}

static inline void HRAM_SetDmaSysAddr(uint32_t addr)
{
	WR_REG(HRAM_DMA_SYS, addr);
}

// 设置传输大小并启动写入
static inline void HRAM_StartDmaWrite(uint32_t xfer_size)
{
	// Write to HRAM. Total bytes to write: xfer_size * HRAM_DMA_XFER_BYTES
	WR_REG(HRAM_DMA_CTRL, HRAM_DMA_EN | HRAM_DMA_WRITE | HRAM_DMA_SIZE(xfer_size));
}

// 设置传输大小并启动读取
static inline void HRAM_StartDmaRead(uint32_t xfer_size)
{
	// Read from HRAM. Total bytes to read: xfer_size * HRAM_DMA_XFER_BYTES
	WR_REG(HRAM_DMA_CTRL, HRAM_DMA_EN | HRAM_DMA_READ | HRAM_DMA_SIZE(xfer_size));
}

// 轮询方式等待DMA传输完毕
static inline bool HRAM_IsDmaEnabled()
{
	return RD_REG(HRAM_DMA_CTRL) & HRAM_DMA_EN;
}

#endif
