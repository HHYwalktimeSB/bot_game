#include "robot_devices.h"
#include "../guest_sdk/c/collection_protocol.h"
void robot_main_v1(void) {
    const uint8_t a[] = {0, 17, 0, 5, COLLECT_GRAB};
    const uint8_t b[] = {0, 99, 0, 9, COLLECT_DELIVER};
    if (robot_i2c_transfer(COLLECT_ACTUATOR,a,5,0,0)!=ROBOT_IO_OK) __builtin_trap();
    if (robot_i2c_transfer(COLLECT_ACTUATOR,b,5,0,0)!=ROBOT_IO_DEVICE_BUSY) __builtin_trap();
    uint8_t latched[3];
    if (robot_i2c_read_registers(COLLECT_ACTUATOR,0,latched,3)!=ROBOT_IO_OK ||
        latched[0]!=17 || latched[2]!=5) __builtin_trap();
}
