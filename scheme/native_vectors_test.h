#ifndef VILE_NATIVE_VECTORS_TEST_H
#define VILE_NATIVE_VECTORS_TEST_H
#include "native_bridge.h"
typedef void (*VileNativeTestFault)(VileNativeValue*,VileNativeHostApi*,VileNativeVectorJournal*,VileNativeValue*);
typedef struct VileNativeTestHook {VileNativeTestFault callback;} VileNativeTestHook;
static void vile_native_test_entry(VileNativeValue*caps,VileNativeValue*args,void*pool,int64_t pairs,const VileNativeHostApi*api,VileNativeVectorJournal*journal,VileNativeValue*out){
 const VileNativeTestHook *hook=(const VileNativeTestHook*)(const void*)caps;
 hook->callback(args,(VileNativeHostApi*)api,journal,out);
}
static void vile_native_test_fault_invoke(void *callback,VileNativeValue*args,const VileNativeHostApi*api,VileNativeValue*out){
 VileNativeTestHook hook={(VileNativeTestFault)callback};
 vile_native_invoke((void*)vile_native_test_entry,(VileNativeValue*)(void*)&hook,args,0,0,api,1,out);
}
#endif
