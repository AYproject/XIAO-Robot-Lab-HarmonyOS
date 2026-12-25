#pragma once

#include <stdbool.h>

#include "esp_err.h"

/*
 * Robot Kit and showcase carriers use two GC9112 H-bridge drivers (U14 and U16).
 *
 *   M1 -> U14, IN1=GPIO2, IN2=GPIO3 (production) or GPIO39 (showcase), J8.
 *   M2 -> U16, IN1=GPIO11, IN2=GPIO12, J9.
 *
 * Assembly frozen: the left motor is wired to J8 (M1) and the right motor to
 * J9 (M2). PCB layout places J8 to the left of J9, and bench testing confirms
 * J8 drives the left wheel. Only the electrical polarity of each motor is left
 * to calibrate on the bench, via the runtime invert flag (motor_control_set_inverted).
 */
#define MOTOR_COUNT 2
#define MOTOR_SPEED_MAX 100

/* Differential mapping: index 0 (M1) = left wheel, index 1 (M2) = right wheel. */
#define MOTOR_LEFT_INDEX 0
#define MOTOR_RIGHT_INDEX 1

esp_err_t motor_control_init(void);
esp_err_t motor_control_set(int motor_id, int speed_percent);
esp_err_t motor_control_drive(int left_speed_percent, int right_speed_percent);
esp_err_t motor_control_get_speed(int motor_id, int *speed_percent);
void motor_control_stop_all(void);

/* Bench calibration: flip a motor's electrical polarity at runtime. */
esp_err_t motor_control_set_inverted(int motor_id, bool inverted);
bool motor_control_is_inverted(int motor_id);

void motor_control_print_status(void);
