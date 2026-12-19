#ifndef COLLECTION_PROTOCOL_H
#define COLLECTION_PROTOCOL_H

#include "robot_sim/sensor_registers.h"

#define COLLECT_RANGE 0x33
#define COLLECT_LIDAR 0x34
#define COLLECT_RESOURCES 0x35
#define COLLECT_GRIP 0x36
#define COLLECT_POSE 0x37
#define COLLECT_ACTUATOR 0x38

/* All fields are little endian. Sample header matches sensor_registers.h.
 * Pose payload: signed x/y in mm, heading cosine/sine scaled by 10000.
 * Lidar: pose at capture, count, then 61 u16 mm readings from -90 to +90
 * degrees in steps of 3 degrees. Zero denotes no hit (12 m).
 * Resources: capture pose, count, then up to 16 ten-byte records:
 * u16 track, u8 category, u8 confidence (percent), i16 xyz (mm).
 * Grip: flag bit 0 denotes contact. Payload: state, reason, u16 contact track
 * (zero when unassociated), i16 forward/left offsets from tip.
 * Actuator: u16 target, u8 telemetry, u8 trigger, u8 bus completion status.
 */
#define COLLECT_LIDAR_BEAMS 61
#define COLLECT_RESOURCE_MAX 16
#define COLLECT_POSE_SIZE 22
#define COLLECT_LIDAR_SIZE 145
#define COLLECT_RESOURCE_SIZE 183
#define COLLECT_GRIP_SIZE 22

#define COLLECT_GRAB 1
#define COLLECT_DELIVER 2
#define COLLECT_HOLDING 2
#define COLLECT_DELIVERED 3
#define COLLECT_ERROR 4

#endif
