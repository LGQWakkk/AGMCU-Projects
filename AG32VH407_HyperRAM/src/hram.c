// 20251110 Wakkk Reading OK
// 20251110 Wakkk Test OK
#include "board.h"
#include "hram.h"

#define BUF_WORDS 0x3000
#define DMA_SIZE  (BUF_WORDS * 4 / HRAM_DMA_XFER_BYTES)

// Must be aligned for optimal DMA burst speed.
__attribute__((aligned(HRAM_DMA_XFER_BYTES))) __attribute((section(".noinit"))) static uint32_t wr_buf[BUF_WORDS];
__attribute__((aligned(HRAM_DMA_XFER_BYTES))) __attribute((section(".noinit"))) static uint32_t rd_buf[BUF_WORDS];

// 检查数据是否一致 用于判断传输是否成功
void check_data(uint32_t addr)
{
	for (int i = 0; i < BUF_WORDS; ++i) {
		if (rd_buf[i] != wr_buf[i]) {
		printf("Error hram addr: 0x%x, got 0x%08x, but 0x%08x expected\n", addr + i * 4, rd_buf[i], wr_buf[i]);
		while (1);
		}
	}
	memset(rd_buf, 0, BUF_WORDS * 4);
}

void print_info(const char *msg, int bytes, uint32_t time_us)
{
	float data_rate = 1e6f / time_us * bytes / 1024 / 1024;
	printf("%s %d KB in %.1f ms, %.1f MB/s\n", msg, bytes / 1024, time_us/1000.0f, data_rate);
}

static volatile bool dma_int;
void LOCAL_INT0_isr()
{
	// Clear the interrupt
	WR_REG(HRAM_DMA_CTRL, 0);
	dma_int = true;
}

// 测试直接访问传输
void test_direct()
{
	uint32_t hram_addr = HRAM_DATA; // 直接传输地址

	printf("\nTesting direct access:\n");
	uint32_t time_us = UTIL_GetUSec();
	for (int i = 0; i < BUF_WORDS; ++i) {
		WR_REG(hram_addr, wr_buf[i]); // 直接通过访问内存的方式写入数据
		hram_addr += 4; // 地址递增
	}
	time_us = UTIL_GetUSec() - time_us;
	print_info("HRAM write", BUF_WORDS * 4, time_us);

	hram_addr = HRAM_DATA;
	time_us = UTIL_GetUSec();
	for (int i = 0; i < BUF_WORDS; ++i) {
		rd_buf[i] = RD_REG(hram_addr); // 直接通过访问内存的方式读取数据	
		hram_addr += 4; // 地址递增
	}
	time_us = UTIL_GetUSec() - time_us;
	check_data(hram_addr); // 检查数据是否一致
	print_info("HRAM read", BUF_WORDS * 4, time_us);
}

// 测试使用系统DMAC传输
void test_system_dmac()
{
	printf("\nTesting system DMAC access:\n");
	PERIPHERAL_ENABLE(DMAC, 0); // 使能时钟
	DMAC_Init(); // 初始化DMAC外设

	uint32_t hram_addr = HRAM_DATA;
	uint32_t time_us = UTIL_GetUSec();
	// 写入到HRAM
	DMAC_WaitedTransfer(
		DMAC_CHANNEL0, 		// 选择哪个通道
		(uint32_t)wr_buf, 	// 源地址
		hram_addr, 			// 目标地址
		DMAC_ADDR_INCR_ON, 	// 源地址递增
		DMAC_ADDR_INCR_ON, 	// 目的地址递增
		DMAC_WIDTH_32_BIT, 	// 源数据宽度
		DMAC_WIDTH_32_BIT, 	// 目的数据宽度
		DMAC_BURST_256, 	// 源数据突发
		DMAC_BURST_256, 	// 目的数据突发
		BUF_WORDS, 			// 传输单位数量
		DMAC_MEM_TO_MEM_DMA_CTRL, // 传输类型
		0, 					// 外设是数据源
		0  					// 外设是数据目标地址
	);

	time_us = UTIL_GetUSec() - time_us;
	print_info("HRAM write", BUF_WORDS * 4, time_us);

	time_us = UTIL_GetUSec();
	// 读取HRAM
	DMAC_WaitedTransfer(DMAC_CHANNEL0, hram_addr, (uint32_t)rd_buf, DMAC_ADDR_INCR_ON, DMAC_ADDR_INCR_ON,
						DMAC_WIDTH_32_BIT, DMAC_WIDTH_32_BIT, DMAC_BURST_256, DMAC_BURST_256, BUF_WORDS,
						DMAC_MEM_TO_MEM_DMA_CTRL, 0, 0);
	time_us = (UTIL_GetUSec() - time_us);
	check_data(hram_addr);
	print_info("HRAM read", BUF_WORDS * 4, time_us);
}

// 测试使用HRAM DMA传输
// loop: true为连续循环测试，false为单次测试
// use_interrupt: true为使用中断，false为轮询查询传输状态
void test_hram_dma(bool loop, bool use_interrupt)
{
	printf("\nTesting HRAM DMA access:\n");
	// DMA transfer status can be checked from HRAM_DMA_CTRL register, or using an interrupt.
	// 传输状态可以通过HRAM_DMA_CTRL寄存器检查，或者使用中断。
	if (use_interrupt) {
		INT_EnableIntLocal(LOCAL_INT0_IRQn); // 使能中断
	} else {
		INT_DisableIntLocal(LOCAL_INT0_IRQn);
	}

	for (int n = 0; ; ++n) {
		if (n % 64 == 0) {
			GPIO_Toggle(GPIO5, GPIO_BIT1); // 闪烁LED 表示正在传输
		}
		uint32_t hram_addr = HRAM_DATA;
		uint32_t time_us = UTIL_GetUSec();
		dma_int = false;
		HRAM_SetDmaHramAddr(hram_addr); // 设置HRAM内部的地址
		HRAM_SetDmaSysAddr((uint32_t)wr_buf); // 设置系统RAM的源地址
		HRAM_StartDmaWrite(DMA_SIZE); 	// 启动写入
		hram_addr += BUF_WORDS * 4;
		if (use_interrupt) {
			while (!dma_int);
		} else {
			while (HRAM_IsDmaEnabled()); // 使用轮询方式不断查询传输状态
		}
		time_us = UTIL_GetUSec() - time_us;
		if (n == 0) {
			print_info("HRAM DMA write", BUF_WORDS * 4, time_us);
		}

		hram_addr = HRAM_DATA;
		time_us = UTIL_GetUSec();
		dma_int = false;
		HRAM_SetDmaHramAddr(hram_addr);
		HRAM_SetDmaSysAddr((uint32_t)rd_buf);
		HRAM_StartDmaRead(DMA_SIZE);
		if (use_interrupt) {
			while (!dma_int);
		} else {
			while (HRAM_IsDmaEnabled());
		}
		time_us = (UTIL_GetUSec() - time_us);
			check_data(hram_addr);
		hram_addr += BUF_WORDS * 4;
		if (n == 0) {
			print_info("HRAM DMA read", BUF_WORDS * 4, time_us);
		}
		if(!loop){
			break;
		}
	}
}

// latency_type: 0 for fixed, 1 for variable
// loop: true for continuous loop, false for single test
// use_interrupt: true for using interrupt, false for polling
void test_hram(int latency_type, bool loop, bool use_interrupt)
{
	printf("\nTesting HyperRAM with %s latency.\n", latency_type == HRAM_CR0_FIXED_LATENCY ? "fixed" : "variable");
	uint32_t cr0 = 0x8f07 | latency_type | (HRAM_CR0_LATENCY << 4) | (HRAM_CR0_DRIVE_STRENGTH << 12);
	HRAM_WriteReg(HRAM_CR0, cr0);
	// 打印当前HRAM配置寄存器内容
	printf("ID0: 0x%04x\n", HRAM_ReadReg(HRAM_ID0));
	printf("ID1: 0x%04x\n", HRAM_ReadReg(HRAM_ID1));
	printf("CR0: 0x%04x\n", HRAM_ReadReg(HRAM_CR0));
	printf("CR1: 0x%04x\n", HRAM_ReadReg(HRAM_CR1));
	// 随机填充缓冲区
	for (int i = 0; i < BUF_WORDS; ++i) {
		wr_buf[i] = random();
	}

	test_direct(); // 测试直接访问传输
	test_system_dmac(); // 测试使用系统DMAC传输
	test_hram_dma(loop, use_interrupt); // 测试使用逻辑实现的HRAM DMA传输
}

int main(void)
{
	board_init();

	// For LED
	PERIPHERAL_ENABLE(GPIO, 5);
	GPIO_SetOutput(GPIO5, GPIO_BIT_ALL);

	test_hram(HRAM_CR0_FIXED_LATENCY, false, false);
	test_hram(HRAM_CR0_VARIABLE_LATENCY, true, true);

	while (1);
}
