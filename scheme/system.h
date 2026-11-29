#ifndef VILE_SYSTEM_H
#define VILE_SYSTEM_H
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>
#if defined(_WIN32) && defined(_MSC_VER)
#include <process.h>
#endif

static bool vile_system_tai_seconds(double *result) {
#if defined(CLOCK_TAI)
    struct timespec stamp;
    if (clock_gettime(CLOCK_TAI, &stamp) == 0) {
        *result = (double)stamp.tv_sec + (double)stamp.tv_nsec / 1000000000.0;
        return true;
    }
#else
    (void)result;
#endif
    return false;
}

static void vile_system_terminate(int64_t status, bool emergency) {
    int code = (int)((uint64_t)status & 255u);
    if (emergency) {
#if defined(_WIN32) && defined(_MSC_VER)
        _exit(code);
#else
        _Exit(code);
#endif
    }
    exit(code);
}
#endif
