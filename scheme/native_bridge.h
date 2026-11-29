#ifndef VILE_NATIVE_BRIDGE_H
#define VILE_NATIVE_BRIDGE_H
#include "native_abi.h"
typedef void (*VileNativeEntry)(VileNativeValue*,VileNativeValue*,void*,int64_t,const VileNativeHostApi*,VileNativeVectorJournal*,VileNativeValue*);
static __attribute__((noinline)) void vile_native_invoke_writes(void *f,VileNativeValue*caps,VileNativeValue*args,void*pool,int64_t pairs,const VileNativeHostApi*api,VileNativeValue*out){
 /* Uninitialized spare entries incur no per-call clearing. The journal's live
  * prefix is written before publication, and dies only after finish commits or
  * restores every destination. No VM allocation occurs inside this interval. */
 VileNativeVectorWrite storage[1024];
 VileNativeVectorJournal journal={storage,0,1024};
 ((VileNativeEntry)f)(caps,args,pool,pairs,api,&journal,out);
 api->finish(api->context,&journal,out);
 /* Dead stack capacity must not keep overwritten payloads alive during a
  * later deeper host call. Volatile stores preserve this root cleanup. */
 volatile uint64_t *dead=(volatile uint64_t*)storage;
 for(int64_t i=0;i<journal.count*(int64_t)(sizeof storage[0]/sizeof(uint64_t));i++)dead[i]=0;
}
static void vile_native_invoke(void *f,VileNativeValue*caps,VileNativeValue*args,void*pool,int64_t pairs,const VileNativeHostApi*api,int64_t writes,VileNativeValue*out){
 if(writes&1){vile_native_invoke_writes(f,caps,args,pool,pairs,api,out);return;}
 VileNativeVectorJournal journal={0,0,0};
 ((VileNativeEntry)f)(caps,args,pool,pairs,api,&journal,out);
 if(writes&2)api->finish(api->context,&journal,out);
}
#endif
