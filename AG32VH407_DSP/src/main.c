// 20251111 Wakkk TEST OK
// NMSIS-DSP
// https://doc.nucleisys.com/nmsis/dsp/index.html
// https://doc.nucleisys.com/nmsis/doxygen/dsp/html/index.html

#include "main.h"
#include <math.h>
#include "riscv_math.h"

int main(void)
{
	board_init();
	printf("20251111 DSP TEST\r\n");
	const int count = 500000; // 计算次数
	float total = 0;

	uint32_t tick = UTIL_GetTick(); // 开始计算时间
	int64_t q_total = 0;
	q31_t step = Q31_MAX / 2 / count;
	for(q31_t x = 0; x < Q31_MAX / 2; x += step){
		q_total += riscv_sin_q31(x);
	}
	total = (float)q_total / (float)0x7FFFFFFF;
	tick = UTIL_GetTick() - tick; // 结束计算时间
	printf("riscv_sin_q31: %d ms, total: %f\n", tick, total);
	total = 0;

	tick = UTIL_GetTick(); // 开始计算时间
	float step1 = M_PI / count;
	for(float x = 0; x < M_PI; x += step1){
		total += riscv_sin_f32(x);
	}
	tick = UTIL_GetTick() - tick; // 结束计算时间
	printf("riscv_sin_f32: %d ms, total: %f\n", tick, total);
	total = 0;

	tick = UTIL_GetTick(); // 开始计算时间
	float step2 = M_PI / count;
	for(float x = 0; x < M_PI; x += step2){
		total += sinf(x);
	}
	tick = UTIL_GetTick() - tick; // 结束计算时间
	printf("sinf: %d ms, total: %f\n", tick, total);
	total = 0;

	while(1);
}

// Results:
// 20251111 DSP TEST
// riscv_sin_q31: 71 ms, total: 318377.593
// riscv_sin_f32: 161 ms, total: 318959.343
// sinf: 299 ms, total: 318962.593
// 20251111 DSP TEST
// riscv_sin_q31: 71 ms, total: 318377.593
// riscv_sin_f32: 161 ms, total: 318959.343
// sinf: 299 ms, total: 318962.593
// 20251111 DSP TEST
// riscv_sin_q31: 71 ms, total: 318377.593
// riscv_sin_f32: 161 ms, total: 318959.343
// sinf: 299 ms, total: 318962.593
// 20251111 DSP TEST
// riscv_sin_q31: 71 ms, total: 318377.593
// riscv_sin_f32: 161 ms, total: 318959.343
// sinf: 299 ms, total: 318962.593
// 20251111 DSP TEST
// riscv_sin_q31: 71 ms, total: 318377.593
// riscv_sin_f32: 161 ms, total: 318959.343
// sinf: 299 ms, total: 318962.593
// 20251111 DSP TEST
// riscv_sin_q31: 71 ms, total: 318377.593
// riscv_sin_f32: 161 ms, total: 318959.343
// sinf: 299 ms, total: 318962.593

// int main(void)
// {
// 	board_init(); // 时钟串口初始化
// 	printf("Hello from AG32VH407\r\n");
// 	while(1){
// 		printf("Running\r\n");
// 		UTIL_IdleUs(1e6);
// 	}
// }
