#include "main.h"

// 20251111 Wakkk TEST OK

// 类似IDLE中断的使用方式：
// 以 UART_INT_RX（收中断）和 UART_INT_RT（收超时中断）配合来实现idle中断的功能。
// 串口的FIFO只有16个字节，通过UART_SetRxIntFifoLevel配置为UART_INT_FIFO_HALF时，每收8个字节会来一次UART_INT_RX中断。
// 如果收取的长度不足8个字节时，会触发UART_INT_RT中断。
// 数据处理时，如果接收不定长数据超过8个以上的，要通过UART_INT_RX中断8个8个来收取；最后零碎的，通过UART_INT_RT来收取。
// 全部收取完以后，由UART_INT_RT中断标记来判定 idle完整的一包。

volatile char isRecvEnd = 0;  // 是否收取IDLE完整一包
volatile char rcvLen = 0;     // rx收取的包的长度
char rxbuf[64];               // rx收取的缓存buff

// UART0中断回调函数
void UART0_isr()
{
	if(UART_IsRawIntActive(UART0, UART_INT_RX)){ // 接收中断(收到8个字节)
		UART_ClearInt(UART0, UART_INT_RX); // 清除中断标志位
		// 注意：这时FIFO里有8个字节长度，但特意不全部收取
		// 这么做是为了保证传输数据刚好是8的整数倍时，仍然会触发下边的UART_INT_RT中断
		UART_Receive(UART0, rxbuf + rcvLen, 7, 0); // half: 16/2=8 读取7个字节
		rcvLen += 7; // 累计收取的字节数
	}else if(UART_IsRawIntActive(UART0, UART_INT_RT)){ // 接收超时中断
		UART_ClearInt(UART0, UART_INT_RT); // 清除中断标志位
		rcvLen += UART_Receive(UART0, rxbuf + rcvLen, 8, 1); // 最后一个参数不能为0，为0时UART_Receive是不会超时退出的
		isRecvEnd = 1; // IDLE 一包收满
	}
}

// 20251111初始化用于测试的UART0
void uart0Init(void)
{
	// 设置GPIO复用功能
	GPIO_AF_ENABLE(UART0_UARTRXD);
	GPIO_AF_ENABLE(UART0_UARTTXD);
	// 使能UART0时钟
	SYS_EnableAPBClock(APB_MASK_UART0);
	// 配置UART0
  	UART_Init(UART0, 115200, UART_LCR_DATABITS_8, UART_LCR_STOPBITS_1, UART_LCR_PARITY_NONE, UART_LCR_FIFO_16);
	// 中断使能
	UART_EnableInt(UART0, UART_INT_RT); // 使能接收超时中断
	UART_EnableInt(UART0, UART_INT_RX); // 使能接收中断
	// 配置FIFO中断阈值(配置FIFO收多少字节时产生收中断)
	UART_SetRxIntFifoLevel(UART0, UART_INT_FIFO_HALF); // half: 16/2=8Bytes
	INT_EnableIRQ(UART0_IRQn, UART_PRIORITY); // 使能UART0中断
}

int main(void)
{
	board_init(); // 时钟串口初始化
	printf("UART0 RX IDLE Init\r\n");
	uart0Init();
	printf("UART0 RX IDLE Init Done\r\n");
	// while(1){
	// 	printf("Running\r\n");
	// 	UTIL_IdleUs(1e6);
	// }
	while(1){ // TEST LOOP
		// UTIL_IdleUs(500e3);
		if(isRecvEnd == 1){
			UART_Send(UART0, rxbuf, rcvLen);
			rcvLen = 0;
			isRecvEnd = 0;
		}
	}
}
