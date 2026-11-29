#include <stdlib.h>

static void *unicode_scratch_blocks[16];
static int unicode_scratch_count;
static int unicode_scratch_tracking;

static void unicode_scratch_record(void *p) {
	if (p && unicode_scratch_tracking) {
		if (unicode_scratch_count == 16) abort();
		unicode_scratch_blocks[unicode_scratch_count++] = p;
	}
}
static void unicode_scratch_forget(void *p) {
	if (!unicode_scratch_tracking || !p) return;
	for (int i = 0; i < unicode_scratch_count; i++) {
		if (unicode_scratch_blocks[i] == p) {
			unicode_scratch_blocks[i] = unicode_scratch_blocks[--unicode_scratch_count];
			return;
		}
	}
}
static void unicode_scratch_begin(void) {
	unicode_scratch_count = 0;
	unicode_scratch_tracking = 1;
}
static int unicode_scratch_end(void) {
	unicode_scratch_tracking = 0;
	return unicode_scratch_count;
}
static void *unicode_scratch_first(void) {
	return unicode_scratch_count ? unicode_scratch_blocks[0] : NULL;
}
static void *unicode_scratch_malloc(size_t n) {
	void *p = malloc(n);
	unicode_scratch_record(p);
	return p;
}
static void *unicode_scratch_calloc(size_t n, size_t size) {
	void *p = calloc(n, size);
	unicode_scratch_record(p);
	return p;
}
static void unicode_scratch_free(void *p) {
	unicode_scratch_forget(p);
	free(p);
}
#define malloc(n) unicode_scratch_malloc(n)
#define calloc(n, size) unicode_scratch_calloc(n, size)
#define free(p) unicode_scratch_free(p)
