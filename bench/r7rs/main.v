// Upstream's Scheme harness times and checks the workload. This bridge records
// setup/whole-call time and native counters separately from those timings.
module main

import arena
import json2
import os
import scheme
import time

struct RunStats {
 mode string
 setup_ns u64
 run_ns u64
 native_hits u64
 native_deopts u64
 cache_hits u64
 compilations u64
}

fn execute(mut vm scheme.VM) !scheme.Value {
 return vm.eval('(run-benchmark)')
}

fn run() ! {
 if os.args.len != 2 { return error('expected one assembled benchmark source path') }
 mut vm := scheme.new_with_options(scheme.Options{max_steps: 0,max_frames: 0})!
 setup_start := time.sys_mono_now()
 vm.eval_file(os.args[1])!
 setup_ns := time.sys_mono_now() - setup_start
 $if gcboehm ? { gc_collect() }
 start := time.sys_mono_now()
 $if vile_native ? {
  vm.with_native_execution(fn (mut vm scheme.VM) !scheme.Value {
   result := execute(mut vm)!
   hits,deopts := vm.native_execution_stats()
   cache,compiles := vm.native_compilation_stats()
   println('+!VILE-STATS!+' + json2.encode(RunStats{mode:'native',native_hits:hits,
    native_deopts:deopts,cache_hits:cache,compilations:compiles}))
   return result
  })!
 } $else { execute(mut vm)! }
 println('+!VILE-HOST!+' + json2.encode(RunStats{mode:'host',setup_ns:setup_ns,
  run_ns:time.sys_mono_now()-start}))
}

fn main() {
 $if gcboehm ? { run() or { eprintln(err);exit(1) } }
 $else {
  mut owner := arena.new();owner.push()
  defer { owner.pop();owner.free() }
  run() or { eprintln(err);exit(1) }
 }
}
