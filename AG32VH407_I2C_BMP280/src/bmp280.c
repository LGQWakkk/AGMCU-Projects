// 20251111 Wakkkk
#include "bmp280.h"

static float bmp280Temperature;
static float bmp280Pressure;
static float pressureSum;
static uint32_t pressureCount;
static int32_t bmp280_t_fine;
static int16_t _t2, _t3, _p2, _p3, _p4, _p5, _p6, _p7, _p8, _p9;
static uint16_t _t1, _p1;

////////////////////////////////////////////////////////////////////////////////////////////////////////////////
// 初始化I2C
bool i2cInit(void)
{
	uint32_t frequency = 400000; 	// 400kHz
    PERIPHERAL_ENABLE(I2C, 0); 		// 使能所有I2C外设时钟
    // INT_EnableIRQ(I2C0_IRQn, I2C_PRIORITY); // 使能I2C全局中断
    I2C_Init(I2C0, frequency);  	// 初始化外设并设置频率
    uint32_t pclk_freq = SYS_GetPclkFreq();
    uint16_t prescaler = I2C_GetPrescaler(I2C0);  // 获取I2C分频值
    // I2C frequency: 400000, prescaler: 99, apb clk frequency: 200000000
    printf("I2C frequency: %d, prescaler: %d, apb clk frequency: %d\n", frequency, prescaler, pclk_freq);
    if (fabs((prescaler + 1) * 5.0 * frequency / pclk_freq - 1) > 0.01) {
        printf("I2C prescaler read mismatch, 0x%02x%02x, %d, %d\n", I2C0->PRERHI, I2C0->PRERLO, frequency, pclk_freq);
        return false;
    }
    I2C_Enable(I2C0);				// 使能外设
    return true;
}

// addr: I2C地址
// reg: 寄存器地址
// data: 要写入的数据指针
// len: 要写入的数据长度
void i2cReadReg(uint8_t addr, uint8_t reg, uint8_t *data, uint8_t len)
{
    I2C_StartSend(I2C0, addr);  	// 发送I2C地址
    I2C_SendData(I2C0, reg);  		// 发送寄存器地址
    I2C_StartReceive(I2C0, addr);  	// 重新发送I2C地址开始读取
    I2C_WaitForTransfer(I2C0);
    for(int i = 0; i < len; i++){  	// 开始接收数据
        if(i == len - 1){			// 最后一个字节 停止接收
            data[i] = I2C_StopReceiveWait(I2C0);
        }else{
            data[i] = I2C_ReceiveDataWait(I2C0);
        }
    }
}

// addr: I2C地址
// reg: 寄存器地址
// data: 要写入的数据指针
// len: 要写入的数据长度
void i2cWriteReg(uint8_t addr, uint8_t reg, uint8_t *data, uint8_t len)
{
    I2C_StartSend(I2C0, addr);  	// 发送地址
    I2C_SendData(I2C0, reg);  		// 发送寄存器地址
    for(int i = 0; i < len; i++){   // 发送数据
        if(i == len - 1){
            I2C_StopSend(I2C0, data[i]); // 最后一个字节 产生停止条件
        }else{
            I2C_SendData(I2C0, data[i]);
        }
    }
}
////////////////////////////////////////////////////////////////////////////////////////////////////////////////

bool bmp280Init(void)
{
    i2cInit();
    bmp280Debug("BMP280 Init\n");
    uint8_t whoami;
    i2cReadReg(BMP280_I2C_ADDR, BMP280_REG_ID, &whoami, 1);
    if(whoami != BMP280_ID){
        bmp280Debug("I2C Get ID: %02X Not BMP280!\n", whoami);
        bmp280Debug("BMP280 Init Failed\n");
        return false;
    }
    // read the calibration data
    bmp280Debug("Read BMP280 calibration data\n");
    uint8_t buf[24];
    i2cReadReg(BMP280_I2C_ADDR, BMP280_REG_CALIB, buf, sizeof(buf));
    _t1 = ((int16_t)buf[1] << 8) | buf[0];
    _t2 = ((int16_t)buf[3] << 8) | buf[2];
    _t3 = ((int16_t)buf[5] << 8) | buf[4];
    _p1 = ((int16_t)buf[7] << 8) | buf[6];
    _p2 = ((int16_t)buf[9] << 8) | buf[8];
    _p3 = ((int16_t)buf[11] << 8) | buf[10];
    _p4 = ((int16_t)buf[13] << 8) | buf[12];
    _p5 = ((int16_t)buf[15] << 8) | buf[14];
    _p6 = ((int16_t)buf[17] << 8) | buf[16];
    _p7 = ((int16_t)buf[19] << 8) | buf[18];
    _p8 = ((int16_t)buf[21] << 8) | buf[20];
    _p9 = ((int16_t)buf[23] << 8) | buf[22];

    bmp280Debug("BMP280 Init Registers\n");
    uint8_t txBuffer;

    txBuffer = (BMP280_OVERSAMPLING_T << 5) | (BMP280_OVERSAMPLING_P << 2) | BMP280_MODE;
    i2cWriteReg(
        BMP280_I2C_ADDR, 
        BMP280_REG_CTRL_MEAS, 
        &txBuffer,
        1);

    txBuffer = BMP280_FILTER_COEFFICIENT << 2;
    i2cWriteReg(
        BMP280_I2C_ADDR, 
        BMP280_REG_CONFIG, 
        &txBuffer,
        1);

    bmp280Debug("BMP280 Init Done\n");
    return true;
}

void bmp280Update(void)
{
    uint8_t buf[6];
    i2cReadReg(BMP280_I2C_ADDR, BMP280_REG_DATA, buf, sizeof(buf)); // 读取数据寄存器
    bmp280UpdateTemperature((buf[3] << 12) | (buf[4] << 4) | (buf[5] >> 4));
    bmp280UpdatePressure((buf[0] << 12) | (buf[1] << 4) | (buf[2] >> 4));

    if(pressureCount == 0){
        return;
    }

    // bmp280Debug("BMP280: Pressure Sum=%.2f, Count=%d\n", pressureSum, pressureCount);
    bmp280Pressure = pressureSum / pressureCount;//update pressure average
    // new pressure: pressureSum/pressureCount
    // new temperature: bmp280Temperature
    bmp280Debug("BMP280: pressure=%.2f, temperature=%.2f\n", pressureSum / pressureCount, bmp280Temperature);
    // reset pressure sum and count
    pressureCount = 0;
    pressureSum = 0;
}

// BMP280温度更新
void bmp280UpdateTemperature(int32_t temp_raw)
{
    int32_t var1, var2, t;
    // according to datasheet page 22
    var1 = ((((temp_raw >> 3) - ((int32_t)_t1 << 1))) * ((int32_t)_t2)) >> 11;
    var2 = (((((temp_raw >> 4) - ((int32_t)_t1)) * ((temp_raw >> 4) - ((int32_t)_t1))) >> 12) * ((int32_t)_t3)) >> 14;
    bmp280_t_fine = var1 + var2;
    t = (bmp280_t_fine * 5 + 128) >> 8;
    const float temp = ((float)t) * 0.01f;
    bmp280Temperature = temp;
}

// BMP280气压更新
void bmp280UpdatePressure(int32_t press_raw)
{
    int64_t var1, var2, p;
    // according to datasheet page 22
    var1 = ((int64_t)bmp280_t_fine) - 128000;
    var2 = var1 * var1 * (int64_t)_p6;
    var2 = var2 + ((var1 * (int64_t)_p5) << 17);
    var2 = var2 + (((int64_t)_p4) << 35);
    var1 = ((var1 * var1 * (int64_t)_p3) >> 8) + ((var1 * (int64_t)_p2) << 12);
    var1 = (((((int64_t)1) << 47) + var1)) * ((int64_t)_p1) >> 33;
    if (var1 == 0) {
        return;
    }
    p = 1048576 - press_raw;
    p = (((p << 31) - var2) * 3125) / var1;
    var1 = (((int64_t)_p9) * (p >> 13) * (p >> 13)) >> 25;
    var2 = (((int64_t)_p8) * p) >> 19;
    p = ((p + var1 + var2) >> 8) + (((int64_t)_p7) << 4);
    const float press = (float)p / 256.0f;

    pressureSum += press;
    pressureCount++;
}

float bmp280GetAltitude(void)
{
    float altitude;
    float pressure = bmp280Pressure; // Pa
    pressure /= 100; // hPa
    altitude = 44330 * (1.0 - pow(pressure / SEA_LEVEL_PRESSURE, 0.1903));
    return altitude;
}
