#include "robot_devices.h"
#include "robot_radio.h"
#include "robot_sensors.h"
#include "guest_sdk/c/collection_protocol.h"

// House mission radio payload: forward and left centimetres from home.
// +/-1000 in the first field select face-and-grab or deliver.
static void drive(int left, int right) {
    if (robot_motor_set_rpm(0x30,left)!=ROBOT_IO_OK ||
        robot_motor_set_rpm(0x31,right)!=ROBOT_IO_OK) __builtin_trap();
}

static void action(unsigned track, unsigned command) {
    const uint8_t data[] = {0,track,track>>8,command,command};
    if (robot_i2c_transfer(COLLECT_ACTUATOR,data,sizeof(data),0,0)!=ROBOT_IO_OK)
        __builtin_trap();
}

static int clamp(int v,int limit) { return v>limit ? limit : v < -limit ? -limit : v; }

void robot_main_v1(void) {
    uint8_t packet[ROBOT_RADIO_MAX_FRAME], pose[COLLECT_POSE_SIZE], grip[COLLECT_GRIP_SIZE];
    unsigned last=0;
    for (;;) {
        robot_radio_rx decoder;
        robot_radio_rx_init(&decoder);
        robot_radio_message msg;
        if (robot_i2c_read_registers(0x32,0,packet,sizeof(packet))!=ROBOT_IO_OK) continue;
        unsigned i=0;
        while (i<sizeof(packet) && !robot_radio_feed(&decoder,packet[i],&msg)) ++i;
        if (i==sizeof(packet) || msg.type!=ROBOT_RADIO_DRIVE) continue;
        if (robot_i2c_read_registers(COLLECT_POSE,0,pose,sizeof(pose))!=ROBOT_IO_OK) continue;
        unsigned tick=robot_sensor_read_le(pose+10,4);
        if (tick==last) continue;
        last=tick;
        int x=(int)msg.first-1000, y=(int)msg.second-1000;
        // Stationary survey turn for the forward resource camera.
        if (x==-999) {
            drive(-36,36);
            continue;
        }
        if (x==-1000) {
            drive(0,0);
            if (robot_i2c_read_registers(COLLECT_GRIP,0,grip,sizeof(grip))!=ROBOT_IO_OK) continue;
            if (grip[14]==COLLECT_DELIVERED) return;
            if (grip[14]==COLLECT_HOLDING && tick%12==0) action(0,COLLECT_DELIVER);
            continue;
        }
        int grab=x==1000;
        int dx=grab ? (y==0)-(y==2) : 10*x-robot_device_read_i16(pose+14);
        int dy=grab ? (y==1)-(y==3) : 10*y-robot_device_read_i16(pose+16);
        int c=robot_device_read_i16(pose+18), s=robot_device_read_i16(pose+20);
        int front=dx*c+dy*s, side=dy*c-dx*s;
        if (grab && front>0 && side<500 && side>-500) {
            drive(0,0);
            if (tick%12==0 && robot_i2c_read_registers(COLLECT_GRIP,0,grip,sizeof(grip))==ROBOT_IO_OK) {
                unsigned track=robot_sensor_read_le(grip+16,2);
                if (track && grip[3] && grip[14]!=COLLECT_HOLDING) action(track,COLLECT_GRAB);
            }
        } else if (!grab && dx*dx+dy*dy<225) {
            drive(0,0);
        } else {
            int turn=front<=0 ? (side>=0?44:-44) : clamp(95*(side/100)/(front/100+1),44);
            int speed=(!grab && front>0 && turn<12 && turn>-12) ? clamp(front/50000,58) : 0;
            drive(speed-turn,speed+turn);
        }
    }
}
