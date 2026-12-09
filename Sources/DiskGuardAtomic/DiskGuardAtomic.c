#include "DiskGuardAtomic.h"
#include <stdatomic.h>

static _Atomic uint64_t violations = 0;

void disk_guard_increment(void) {
    atomic_fetch_add_explicit(&violations, 1, memory_order_relaxed);
}

uint64_t disk_guard_count(void) {
    return atomic_load_explicit(&violations, memory_order_relaxed);
}

void disk_guard_reset(void) {
    atomic_store_explicit(&violations, 0, memory_order_relaxed);
}
