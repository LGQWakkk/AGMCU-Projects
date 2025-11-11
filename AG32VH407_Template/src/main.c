#include "main.h"

int main(void)
{
	board_init(); // 时钟串口初始化
	printf("Hello from AG32VH407\r\n");
	while(1){
		printf("Running\r\n");
		UTIL_IdleUs(1e6);
	}
}
