idf_component_register(SRCS "main.c" "arm_action.c" "chassis_action.c" "dance.c" "motor_control.c" "speed_control.c" "cps_log.c" "vofa_telemetry.c" "ble_motor.c" "sticky_remote.c"
                            "encoder.c" "battery.c" "servo.c" "rgb_led.c" "imu_lsm6ds3tr.c" "imu_heater.c" "imu_spin_log.c"
                    INCLUDE_DIRS "." "../../shared_protocol"
                    REQUIRES bt console esp_adc esp_app_format esp_driver_gpio
                             esp_driver_i2c esp_driver_ledc esp_driver_pcnt esp_driver_rmt esp_driver_uart
                             esp_timer nvs_flash spiffs)

set(STICKY_ROBOT_PROFILE "production" CACHE STRING "Robot Kit carrier wiring")
if(STICKY_ROBOT_PROFILE STREQUAL "production")
    target_compile_definitions(${COMPONENT_LIB} PRIVATE MOTOR_M1_IN2_GPIO=GPIO_NUM_3)
elseif(STICKY_ROBOT_PROFILE STREQUAL "showcase")
    target_compile_definitions(${COMPONENT_LIB} PRIVATE MOTOR_M1_IN2_GPIO=GPIO_NUM_39)
else()
    message(FATAL_ERROR "STICKY_ROBOT_PROFILE must be production or showcase")
endif()
