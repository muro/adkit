#ifndef DISK_GUARD_ATOMIC_H
#define DISK_GUARD_ATOMIC_H

#include <stdint.h>

void disk_guard_increment(void);
uint64_t disk_guard_count(void);
void disk_guard_reset(void);

#endif
