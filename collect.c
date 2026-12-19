#include "robot_devices.h"
#include "robot_sensors.h"
#include "guest_sdk/c/collection_protocol.h"

#define SIDE 72
#define CELLS (SIDE * SIDE)
#define CELL 400
#define TICK_LIMIT 6500
#define NONE 65535u

typedef struct { int x, y, c, s; } Pose;
typedef struct { int x, y; } Point;
static uint8_t map[CELLS], blocked[CELLS];
static uint16_t cost[CELLS], parent[CELLS], queue[CELLS], path[CELLS];
static int path_count, path_cursor;
static int last_left = 999, last_right = 999;

static int abs_i(int n) { return n < 0 ? -n : n; }
static int distance2(Point a, Point b) {
    int x = a.x - b.x, y = a.y - b.y;
    return x * x + y * y;
}
static unsigned seq(const uint8_t *frame) { return robot_sensor_read_le(frame + 6, 4); }
static unsigned tick(const uint8_t *frame) { return robot_sensor_read_le(frame + 10, 4); }

static int read_frame(unsigned address, unsigned kind, uint8_t *frame, unsigned size) {
    return robot_i2c_read_registers(address, 0, frame, size) == ROBOT_IO_OK &&
        frame[0] == 1 && frame[1] == kind && frame[2] == ROBOT_SENSOR_OK &&
        robot_sensor_read_le(frame + 4, 2) == size && seq(frame);
}

static Pose decode_pose(const uint8_t *frame) {
    return (Pose){robot_device_read_i16(frame + 14), robot_device_read_i16(frame + 16),
                  robot_device_read_i16(frame + 18), robot_device_read_i16(frame + 20)};
}
static Point world(Pose p, int forward, int left) {
    return (Point){p.x + (p.c * forward - p.s * left) / 10000,
                   p.y + (p.s * forward + p.c * left) / 10000};
}

static int cell(Point p) {
    const int x = p.x + SIDE / 2 * CELL + CELL / 2;
    const int y = p.y + SIDE / 2 * CELL + CELL / 2;
    if (x < 0 || y < 0 || x >= SIDE * CELL || y >= SIDE * CELL) return -1;
    return y / CELL * SIDE + x / CELL;
}
static Point center(int i) {
    return (Point){(i % SIDE - SIDE / 2) * CELL, (i / SIDE - SIDE / 2) * CELL};
}

static void scan_map(const uint8_t *scan) {
    const Pose p = decode_pose(scan);
    int hits[COLLECT_LIDAR_BEAMS];
    int c = 0, s = -10000;
    for (int i = 0; i < COLLECT_LIDAR_BEAMS; ++i) {
        const unsigned reading = robot_sensor_read_le(scan + 23 + 2 * i, 2);
        const int length = reading ? (int)reading : 12000;
        const int end = cell(world(p, length * c / 10000, length * s / 10000));
        hits[i] = reading ? end : -1;
        for (int d = 0; d < length; d += CELL / 2) {
            const int index = cell(world(p, d * c / 10000, d * s / 10000));
            if (index >= 0 && (!reading || index != end)) map[index] = 1;
        }
        const int next_c = (c * 99863 - s * 5234) / 100000;
        s = (s * 99863 + c * 5234) / 100000;
        c = next_c;
    }
    /* Neighboring rays can graze the same cell as a hit. */
    for (int i = 0; i < COLLECT_LIDAR_BEAMS; ++i)
        if (hits[i] >= 0) map[hits[i]] = 2;
}

static int heuristic(int index, Point target) {
    Point p = center(index);
    int dx = abs_i(p.x - target.x), dy = abs_i(p.y - target.y);
    int small = dx < dy ? dx : dy;
    return (dx + dy - small) / 40 + small / 100;
}

static int plan(Pose pose, Point target, int returning) {
    const int start = cell((Point){pose.x, pose.y});
    path_count = path_cursor = 0;
    if (start < 0) return 0;
    for (int i = 0; i < CELLS; ++i) {
        blocked[i] = 0;
        cost[i] = NONE;
        parent[i] = NONE;
    }
    for (int i = 0; i < CELLS; ++i) {
        if (map[i] != 2) continue;
        for (int dy = -2; dy <= 2; ++dy) {
            for (int dx = -2; dx <= 2; ++dx) {
                int x = i % SIDE + dx, y = i / SIDE + dy;
                if (x >= 0 && x < SIDE && y >= 0 && y < SIDE)
                    blocked[y * SIDE + x] = 1;
            }
        }
    }
    blocked[start] = 0;
    int length = 1;
    queue[0] = (uint16_t)start;
    cost[start] = 0;
    while (length) {
        int best = 0, priority = 1000000;
        for (int j = 0; j < length; ++j) {
            int index = queue[j];
            int rank = cost[index] + heuristic(index, target);
            if (rank < priority) { priority = rank; best = j; }
        }
        const int at = queue[best];
        queue[best] = queue[--length];
        const int d2 = distance2(center(at), target);
        if ((returning && d2 == 0) || (!returning && d2 >= 1200 * 1200 && d2 <= 1490 * 1490)) {
            for (int i = at; i != start; i = parent[i])
                path[path_count++] = (uint16_t)i;
            path_cursor = path_count;
            return 1;
        }
        /* The high bit marks a closed node. All valid costs are smaller. */
        const unsigned base = cost[at];
        cost[at] |= 0x8000u;
        for (int dy = -1; dy <= 1; ++dy) {
            for (int dx = -1; dx <= 1; ++dx) {
                if (!dx && !dy) continue;
                int x = at % SIDE + dx, y = at / SIDE + dy;
                if (x < 0 || x >= SIDE || y < 0 || y >= SIDE) continue;
                const int next = y * SIDE + x;
                if (blocked[next] || (cost[next] != NONE && (cost[next] & 0x8000u))) continue;
                if (dx && dy && (blocked[at + dx] || blocked[at + dy * SIDE])) continue;
                const unsigned proposed = base + (dx && dy ? 14 : 10) + (map[next] ? 0 : 15);
                if (proposed >= cost[next] || proposed >= 0x8000u) continue;
                if (cost[next] == NONE) queue[length++] = (uint16_t)next;
                parent[next] = (uint16_t)at;
                cost[next] = (uint16_t)proposed;
            }
        }
    }
    return 0;
}

static void drive(int left, int right) {
    if (left != last_left) {
        if (robot_motor_set_rpm(0x30, (int16_t)left) != ROBOT_IO_OK) __builtin_trap();
        last_left = left;
    }
    if (right != last_right) {
        if (robot_motor_set_rpm(0x31, (int16_t)right) != ROBOT_IO_OK) __builtin_trap();
        last_right = right;
    }
}

static void actuator(unsigned action, unsigned track, unsigned status) {
    const uint8_t command[] = {0, (uint8_t)track, (uint8_t)(track >> 8), (uint8_t)status, (uint8_t)action};
    const unsigned size = action ? sizeof(command) : sizeof(command) - 1;
    if (robot_i2c_transfer(COLLECT_ACTUATOR, command, size, 0, 0) != ROBOT_IO_OK)
        __builtin_trap();
}

static void wait_for_snapshot(void) {
    const uint32_t high = ROBOT_RTC_HIGH;
    const uint32_t low = ROBOT_RTC_LOW;
    const uint32_t deadline = low + 12000000u;
    ROBOT_IRQ_PENDING = ROBOT_IRQ_ALARM;
    ROBOT_IRQ_WAKE = ROBOT_IRQ_ALARM;
    ROBOT_ALARM_LOW = deadline;
    ROBOT_ALARM_HIGH = high + (deadline < low);
    ROBOT_ALARM_ARM = 1;
    ROBOT_POWER = 2;
}

static void steer(Pose p, Point target, int speed) {
    const int x = target.x - p.x, y = target.y - p.y;
    const int forward = (x * p.c + y * p.s) / 10000;
    const int side = (y * p.c - x * p.s) / 10000;
    if (forward <= 0 || abs_i(side) * 3 > forward) {
        int turn = side >= 0 ? 42 : -42;
        if (forward > 0 && abs_i(side) < 300) turn = side >= 0 ? 22 : -22;
        drive(-turn, turn);
    } else {
        int turn = 55 * side / (forward + 1);
        drive(speed - turn, speed + turn);
    }
}

void robot_main_v1(void) {
    uint8_t pose_frame[COLLECT_POSE_SIZE], lidar[COLLECT_LIDAR_SIZE];
    uint8_t candidates[COLLECT_RESOURCE_SIZE], grip[COLLECT_GRIP_SIZE];
    unsigned last_pose = 0, last_scan = 0, last_resources = 0, track = 0, category = 0;
    unsigned ignored = 0, command_tick = 0, retries = 0, failed_plans = 0;
    unsigned last_plan = 0, search_started = 0;
    int return_home = 0, planned = 0, awaiting = 0;
    Point target = {0, 0};
    actuator(0, 0, 1);
    for (;;) {
        if (!read_frame(COLLECT_POSE, 5, pose_frame, sizeof(pose_frame)) ||
                seq(pose_frame) == last_pose) {
            wait_for_snapshot();
            continue;
        }
        last_pose = seq(pose_frame);
        const unsigned now = tick(pose_frame);
        const Pose pose = decode_pose(pose_frame);
        const Point position = {pose.x, pose.y};
        if (now > TICK_LIMIT) break;

        int fresh_scan = 0;
        if (read_frame(COLLECT_LIDAR, 2, lidar, sizeof(lidar)) &&
                seq(lidar) != last_scan && lidar[22] == COLLECT_LIDAR_BEAMS) {
            last_scan = seq(lidar);
            scan_map(lidar);
            fresh_scan = 1;
        }
        if (!return_home && !awaiting &&
            read_frame(COLLECT_RESOURCES, 3, candidates, sizeof(candidates)) &&
            seq(candidates) != last_resources && candidates[22] <= COLLECT_RESOURCE_MAX) {
            last_resources = seq(candidates);
            const Pose capture = decode_pose(candidates);
            for (int i = 0; i < candidates[22]; ++i) {
                const uint8_t *item = candidates + 23 + i * 10;
                const unsigned id = robot_sensor_read_le(item, 2);
                if (!id || id == ignored || item[3] < 60) continue;
                const Point observation = world(capture, robot_device_read_i16(item + 4),
                                                robot_device_read_i16(item + 6));
                if (track && track != id &&
                        (category != item[2] || distance2(observation, target) > 400 * 400))
                    continue;
                if (track != id) {
                    actuator(0, id, 2 + (unsigned)item[2] * 16);
                    planned = 0;
                    track = id;
                    category = item[2];
                }
                target = observation;
                break;
            }
        }

        if (awaiting) {
            if (!read_frame(COLLECT_GRIP, 4, grip, sizeof(grip)) || tick(grip) <= command_tick)
                continue;
            if (grip[14] == COLLECT_DELIVERED) return;
            if (grip[14] == COLLECT_HOLDING && !return_home) {
                target = (Point){0, 0};
                return_home = 1;
                planned = 0;
                awaiting = 0;
                actuator(0, track, 5);
            } else if (grip[14] == COLLECT_ERROR || now - command_tick > 45) {
                if (return_home) break;
                awaiting = 0;
                planned = 0;
                actuator(0, track, 6);
                if (++retries >= 2) {
                    ignored = track;
                    track = retries = 0;
                    search_started = now;
                }
            }
            continue;
        }
        if (!track) {
            if (now - search_started >= 450) break;
            drive(-40, 40);
            continue;
        }
        if (return_home && distance2(position, target) < 530 * 530) {
            drive(0, 0);
            actuator(COLLECT_DELIVER, track, 7);
            command_tick = now;
            awaiting = 1;
            continue;
        }
        if (!return_home && read_frame(COLLECT_GRIP, 4, grip, sizeof(grip)) &&
                robot_sensor_read_le(grip + 16, 2) == track &&
                distance2(position, target) < 1510 * 1510) {
            drive(0, 0);
            actuator(COLLECT_GRAB, track, 4);
            awaiting = 1;
            command_tick = now;
            continue;
        }
        if ((!planned || (fresh_scan && now - last_plan >= 60)) &&
                (!last_plan || now - last_plan >= 12)) {
            last_plan = now;
            planned = plan(pose, target, return_home);
            actuator(0, track, planned ? 3 : 8);
            if (!planned && ++failed_plans >= 5) {
                if (return_home) break;
                ignored = track;
                track = retries = failed_plans = 0;
                search_started = now;
            }
            if (planned) failed_plans = 0;
        }
        if (!planned) {
            if (track) drive(-22, 22);
            continue;
        }
        while (path_cursor > 0 &&
                distance2(position, center(path[path_cursor - 1])) <= 170 * 170)
            --path_cursor;
        if (path_cursor > 0) {
            robot_range_sample range;
            if (robot_range_read(COLLECT_RANGE, &range) == ROBOT_IO_OK &&
                (range.status == ROBOT_SENSOR_FAULT ||
                 (range.status == ROBOT_SENSOR_OK && range.distance_mm < 1050))) {
                drive(0, 0);
                planned = 0;
                continue;
            }
            steer(pose, center(path[path_cursor - 1]), 69);
        } else if (!return_home) {
            const int d2 = distance2(position, target);
            steer(pose, target, d2 > 1290 * 1290 ? 22 : 0);
        } else {
            steer(pose, target, 25);
        }
    }
    drive(0, 0);
    actuator(0, track, track ? 9 : 10);
    /* Give the host a tick to report the final status before the VM exits. */
    const uint32_t finished_at = ROBOT_RTC_LOW;
    while ((uint32_t)(ROBOT_RTC_LOW - finished_at) < 33000000u) {}
}
