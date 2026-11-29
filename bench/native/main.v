// Checked shared workloads, including calls that stay in the interpreter.
module main

import arena
import json2
import os
import scheme
import strconv
import time

struct Measurement {
 name string
 elapsed_ns u64
 first_call_ns u64
 result i64
 calls int
 warmup_calls int
 warmup_native_hits u64
 warmup_native_deopts u64
 native_hits u64
 native_deopts u64
 warmup_cache_hits u64
 warmup_compilations u64
 cache_hits u64
 compilations u64
}

fn counters(vm &scheme.VM) (u64,u64) {
 $if vile_native ? {return vm.native_execution_stats()}
 return 0,0
}

fn compilation_counters(vm &scheme.VM) (u64,u64) {
 $if vile_native ? {return vm.native_compilation_stats()}
 return 0,0
}

fn measure() ! {
 if os.args.len!=6 {return error('expected name, source, integer oracle, batch calls, warmup calls')}
 source:=os.read_file(os.args[2])!
 mut vm:=scheme.new_with_options(scheme.Options{max_steps:0,max_frames:0})!
 vm.eval(source)!
 $if vile_native ? {vm.with_native_execution(measure_calls)!}
 $else {measure_calls(mut vm)!}
}

fn measure_calls(mut vm scheme.VM) !scheme.Value {
 name:=os.args[1]
 expected:=strconv.parse_int(os.args[3],10,64)!
 count:=strconv.atoi(os.args[4])!
 warmup:=strconv.atoi(os.args[5])!
 if count<1||warmup<1 {return error('call counts must be positive')}
 procedure:=vm.lookup('run-batch')!
 first_start:=time.sys_mono_now()
 first:=vm.call(procedure,[scheme.integer(1)])!
 first_ns:=time.sys_mono_now()-first_start
 if first.as_integer()! !=expected {return error('first-call oracle failed')}
 if warmup>1 {
  warmed:=vm.call(procedure,[scheme.integer(warmup-1)])!
  if warmed.as_integer()! !=expected {return error('warmup oracle failed')}
 }
 before_hits,before_deopts:=counters(vm)
 before_cache,before_builds:=compilation_counters(vm)
 args:=[scheme.integer(count)]
 $if gcboehm ? {gc_collect()}
 start:=time.sys_mono_now()
 result:=vm.call(procedure,args)!
 elapsed:=time.sys_mono_now()-start
 actual:=result.as_integer()!
 if actual!=expected {return error('benchmark oracle failed')}
 after_hits,after_deopts:=counters(vm)
 after_cache,after_builds:=compilation_counters(vm)
 println(json2.encode(Measurement{name:name,elapsed_ns:elapsed,first_call_ns:first_ns,result:actual,calls:count,warmup_calls:warmup,warmup_native_hits:before_hits,warmup_native_deopts:before_deopts,native_hits:after_hits-before_hits,native_deopts:after_deopts-before_deopts,warmup_cache_hits:before_cache,warmup_compilations:before_builds,cache_hits:after_cache-before_cache,compilations:after_builds-before_builds}))
 return result
}

fn main() {
 $if gcboehm ? {measure() or {panic(err)}}
 $else {
  mut owner:=arena.new()
  owner.push()
  defer {owner.pop();owner.free()}
  measure() or {panic(err)}
 }
}
