#ifndef VILE_NATIVE_BYTES_TEST_H
#define VILE_NATIVE_BYTES_TEST_H
#include "native_vectors_test.h"
#include <sys/mman.h>
#include <stddef.h>
/* Reserve addresses, not resident storage: tests touch only a few pages. */
static void *vile_native_bytes_map(int64_t length){
 void *p=mmap(0,(size_t)length,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);
 return p==MAP_FAILED?0:p;
}
static void vile_native_bytes_unmap(void *p,int64_t length){munmap(p,(size_t)length);}
#endif
