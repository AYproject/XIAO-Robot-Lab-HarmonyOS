#pragma once

#include <stdint.h>

#define ROBOT_SERVICE_UUID \
    0x01, 0x50, 0xd1, 0xc9, 0x3b, 0x0f, 0x61, 0x8a, 0x21, 0x4d, 0x4b, 0x7e, 0x10, 0x9c, 0xf3, 0xa2
#define ROBOT_VALUE_UUID \
    0x01, 0x50, 0xd1, 0xc9, 0x3b, 0x0f, 0x61, 0x8a, 0x21, 0x4d, 0x4b, 0x7e, 0x11, 0x9c, 0xf3, 0xa2

#define ROBOT_HELLO "RV1"
#define ROBOT_VERSION "V|1"
#define ROBOT_CAP_QUERY "RC"
#define ROBOT_CAP_RESPONSE "C|2|DM,TD,WV,AP,TM"
#define ROBOT_TELEMETRY_QUERY "Q"
#define ROBOT_FRAME_SIZE 21
#define ROBOT_DRIVE_LIMIT 90
#define ROBOT_DRIVE_LEASE_MS 450
#define ROBOT_HEARTBEAT_MS 120
#define ROBOT_MOVE_MAX_MM 2000
#define ROBOT_TURN_MIN_DEG 1
#define ROBOT_TURN_MAX_DEG 360
#define ROBOT_ARM_POSE_MIN_MS 100
#define ROBOT_ARM_POSE_MAX_MS 2500
#define ROBOT_MEASURED_LEASE_MS 1200
#define ROBOT_MEASURED_HEARTBEAT_MS 250

static inline int robot_move_limit_ms(int distance_mm)
{
    int abs_mm = distance_mm < 0 ? -distance_mm : distance_mm;
    int limit = abs_mm * 20 + 3000;
    if (limit < 4000) return 4000;
    if (limit > 20000) return 20000;
    return limit;
}

static inline int robot_turn_limit_ms(int angle_deg)
{
    int abs_deg = angle_deg < 0 ? -angle_deg : angle_deg;
    int limit = abs_deg * 50 + 3000;
    if (limit < 4000) return 4000;
    if (limit > 15000) return 15000;
    return limit;
}

typedef enum {
    ROBOT_WAVE = 1,
    ROBOT_HANDSHAKE,
    ROBOT_OPEN_ARMS,
    ROBOT_HOME,
    ROBOT_GREETING,
    ROBOT_SPIN,
    ROBOT_DANCE,
    ROBOT_STEP_FORWARD,
    ROBOT_STEP_BACKWARD,
    ROBOT_STEP_LEFT,
    ROBOT_STEP_RIGHT,
    ROBOT_ACTION_COUNT
} robot_action_t;

typedef enum {
    ROBOT_DONE = 0,
    ROBOT_CANCELLED,
    ROBOT_TIMED_OUT,
    ROBOT_FAILED,
    ROBOT_BUSY,
    ROBOT_INVALID,
} robot_result_t;

static inline int robot_action_limit_ms(robot_action_t action)
{
    switch (action) {
    case ROBOT_DANCE: return 40000;
    case ROBOT_SPIN: return 16000;
    default: return 8000;
    }
}
