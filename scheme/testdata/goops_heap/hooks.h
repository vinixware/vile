#include <stdint.h>
void vheap_alloc(void *pointer, uint64_t size);
void vheap_free(void *pointer);
void goops_heap_arm(void);
void goops_heap_disarm(void);
uint64_t goops_heap_allocations(void);
uint64_t goops_heap_releases(void);
uint64_t goops_heap_bytes(void);
