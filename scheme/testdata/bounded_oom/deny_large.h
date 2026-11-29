#include <stdlib.h>

static int vile_bounded_deny_large;
static int vile_bounded_fail_at;
static int vile_bounded_attempts;
static void vile_bounded_set_deny(int enabled) { vile_bounded_deny_large = enabled; }
static void vile_bounded_fail_large_on(int index) {
	vile_bounded_attempts = 0;
	vile_bounded_fail_at = index;
}
static int vile_bounded_large_attempts(void) { return vile_bounded_attempts; }
static void *vile_bounded_malloc(size_t size) {
	if (size >= 16 * 1024 * 1024) {
		if (vile_bounded_deny_large) return NULL;
		if (vile_bounded_fail_at && ++vile_bounded_attempts == vile_bounded_fail_at) return NULL;
	}
	return malloc(size);
}
#define malloc(size) vile_bounded_malloc(size)
