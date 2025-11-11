// 20251111 Wakkk
// BMP280 I2C TEST
#include "main.h"
#include "bmp280.h"

int main(void)
{
	board_init();
	printf("20251111 BMP280 I2C TEST\r\n");

	bmp280Init();

	while(1){
		bmp280Update();
		UTIL_IdleUs(100 * 1e3);
	}
}
