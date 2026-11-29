/* Observation only: retain each VM, count target finalizers, and collect after
 * creating V workers have exited. Never save or return a target address. */
#include "probe.h"
#include <gc.h>
#include <stdint.h>
#include <stdatomic.h>

struct observation {
    void *volatile vm;
    _Atomic int finalized;
    int started;
};
static struct observation roots[8];

static void finalized(void *object, void *data) {
    (void)object;
    struct observation *state = data;
    atomic_fetch_add_explicit(&state->finalized, 1, memory_order_relaxed);
}

int goops_gc_probe_supported(void) { return GC_get_find_leak() == 0; }

int goops_gc_probe_start(int id, void *vm) {
    if (id < 0 || id >= 8 || roots[id].started || GC_base(vm) != vm) return 1;
    GC_set_finalize_on_demand(1);
    roots[id].started = 1;
    roots[id].vm = vm;
    return 0;
}

int goops_gc_probe_track(int id, void *object) {
    if (id < 0 || id >= 8 || !roots[id].started || GC_base(object) != object) return 1;
    GC_register_finalizer_no_order(object, finalized, &roots[id], NULL, NULL);
    return 0;
}

__attribute__((noinline)) static void scrub_and_collect(void) {
    volatile uintptr_t cleared[8192];
    for (unsigned i = 0; i < sizeof cleared / sizeof cleared[0]; ++i) cleared[i] = 0;
    GC_gcollect();
    GC_invoke_finalizers();
}

int goops_gc_probe_collect(int id) {
    for (int i = 0; i < 20; ++i) scrub_and_collect();
    return atomic_load_explicit(&roots[id].finalized, memory_order_relaxed);
}

int goops_gc_probe_vm_alive(int id) {
    void *vm = roots[id].vm;
    return vm != NULL && GC_base(vm) == vm;
}

void goops_gc_probe_keep(void *p) { GC_reachable_here(p); }
