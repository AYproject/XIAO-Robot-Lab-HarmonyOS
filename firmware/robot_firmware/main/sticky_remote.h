#pragma once

#include <stdbool.h>

typedef void (*sticky_remote_report_t)(const char *message);

void sticky_remote_init(sticky_remote_report_t report);
bool sticky_remote_write(const char *frame);
void sticky_remote_disconnect(void);
