#pragma once

#include <stdint.h>
#include <stdbool.h>
#include "board.h"

#define SEA_LEVEL_PRESSURE 1013.25f //海平面气压定义 单位：hPa

#define BMP280_DEBUG 1
#if BMP280_DEBUG
#define bmp280Debug(fmt, ...) printf(fmt, ##__VA_ARGS__)
#else
#define bmp280Debug(fmt, ...)
#endif

/////////////////////////////////////////Registers/////////////////////////////////////////
#define BMP280_I2C_ADDR  (0x76)    //BMP280 IIC 设备地址
// #define HAL_BARO_BMP280_I2C_ADDR2 (0x77)

#define BMP280_MODE_SLEEP  0
#define BMP280_MODE_FORCED 1
#define BMP280_MODE_NORMAL 3
#define BMP280_MODE BMP280_MODE_NORMAL

#define BMP280_OVERSAMPLING_1  1
#define BMP280_OVERSAMPLING_2  2
#define BMP280_OVERSAMPLING_4  3
#define BMP280_OVERSAMPLING_8  4
#define BMP280_OVERSAMPLING_16 5
#define BMP280_OVERSAMPLING_P BMP280_OVERSAMPLING_16
#define BMP280_OVERSAMPLING_T BMP280_OVERSAMPLING_2

#define BMP280_FILTER_COEFFICIENT 2

#define BMP280_ID            0x58
#define BME280_ID            0x60

#define BMP280_REG_CALIB     0x88
#define BMP280_REG_ID        0xD0
#define BMP280_REG_RESET     0xE0
#define BMP280_REG_STATUS    0xF3
#define BMP280_REG_CTRL_MEAS 0xF4
#define BMP280_REG_CONFIG    0xF5
#define BMP280_REG_DATA      0xF7
/////////////////////////////////////////Registers/////////////////////////////////////////

bool i2cInit(void);
void i2cReadReg(uint8_t addr, uint8_t reg, uint8_t *data, uint8_t len);
void i2cWriteReg(uint8_t addr, uint8_t reg, uint8_t *data, uint8_t len);

bool bmp280Init(void);
void bmp280Update(void);
void bmp280UpdateTemperature(int32_t temp_raw);
void bmp280UpdatePressure(int32_t press_raw);
float bmp280GetAltitude(void);
