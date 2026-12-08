#pragma once
#include <stdbool.h>
#include <stdint.h>

// Native cache charges one cost unit per tile. Leave most of the reported
// headroom to Noteful, the compositor, and in-flight tile allocations.
static inline uint64_t NFNativeTileBudget(uint64_t baseline, uint64_t headroom,
                                         bool suspended, bool alreadyExpanded) {
    const uint64_t mib = 1024 * 1024;
    uint64_t minimum = (alreadyExpanded ? 512 : 768) * mib;
    if (suspended || baseline == 0 || baseline > 256 || headroom < minimum) {
        return baseline;
    }
    uint64_t extra = headroom / (32 * mib);
    if (extra > 32) extra = 32;
    if (extra > baseline) extra = baseline;
    return baseline + extra;
}
