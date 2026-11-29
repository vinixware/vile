#ifndef VILE_GOOPS_GC_RETENTION_PROBE_H
#define VILE_GOOPS_GC_RETENTION_PROBE_H
int goops_gc_probe_supported(void);
int goops_gc_probe_start(int, void *);
int goops_gc_probe_track(int, void *);
int goops_gc_probe_collect(int);
int goops_gc_probe_vm_alive(int);
void goops_gc_probe_keep(void *);
#endif
