module scheme

import arena

struct StaticBridgeProbe {
 function &Function
 data voidptr
 length int
}

fn test_builtin_bridge_views_use_static_storage_and_cannot_free_it() {
 probes := [
  StaticBridgeProbe{ unsafe { &return_bridge_function }, voidptr(unsafe { &return_bridge_function_code[0] }), 1 },
  StaticBridgeProbe{ unsafe { &process_exit_bridge_function }, voidptr(unsafe { &process_exit_bridge_function_code[0] }), 1 },
  StaticBridgeProbe{ unsafe { &wind_transfer_bridge_function }, voidptr(unsafe { &wind_transfer_bridge_function_code[0] }), 3 },
  StaticBridgeProbe{ unsafe { &member_comparison_bridge }, voidptr(unsafe { &member_comparison_bridge_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &assoc_comparison_bridge }, voidptr(unsafe { &assoc_comparison_bridge_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &call_values_bridge_function }, voidptr(unsafe { &call_values_bridge_function_code[0] }), 5 },
  StaticBridgeProbe{ unsafe { &goops_applicability_migration_resume }, voidptr(unsafe { &goops_applicability_migration_resume_code[0] }), 2 },
  StaticBridgeProbe{ unsafe { &goops_applicability_bridge }, voidptr(unsafe { &goops_applicability_bridge_code[0] }), 5 },
  StaticBridgeProbe{ unsafe { &goops_effective_bridge }, voidptr(unsafe { &goops_effective_bridge_code[0] }), 6 },
  StaticBridgeProbe{ unsafe { &goops_equal_bridge }, voidptr(unsafe { &goops_equal_bridge_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &goops_method_factory_bridge }, voidptr(unsafe { &goops_method_factory_bridge_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &goops_migration_bridge }, voidptr(unsafe { &goops_migration_bridge_code[0] }), 2 },
  StaticBridgeProbe{ unsafe { &file_enter_bridge }, voidptr(unsafe { &file_enter_bridge_code[0] }), 1 },
  StaticBridgeProbe{ unsafe { &file_leave_bridge }, voidptr(unsafe { &file_leave_bridge_code[0] }), 1 },
  StaticBridgeProbe{ unsafe { &file_call_bridge }, voidptr(unsafe { &file_call_bridge_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &file_input_bridge }, voidptr(unsafe { &file_input_bridge_code[0] }), 2 },
  StaticBridgeProbe{ unsafe { &file_output_bridge }, voidptr(unsafe { &file_output_bridge_code[0] }), 2 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[0] }, voidptr(unsafe { &custom_port_io_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[1] }, voidptr(unsafe { &custom_port_io_code[4] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[2] }, voidptr(unsafe { &custom_port_io_code[8] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[3] }, voidptr(unsafe { &custom_port_io_code[12] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[4] }, voidptr(unsafe { &custom_port_io_code[16] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[5] }, voidptr(unsafe { &custom_port_io_code[20] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[6] }, voidptr(unsafe { &custom_port_io_code[24] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[7] }, voidptr(unsafe { &custom_port_io_code[28] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[8] }, voidptr(unsafe { &custom_port_io_code[32] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[9] }, voidptr(unsafe { &custom_port_io_code[36] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[10] }, voidptr(unsafe { &custom_port_io_code[40] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[11] }, voidptr(unsafe { &custom_port_io_code[44] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[12] }, voidptr(unsafe { &custom_port_io_code[48] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[13] }, voidptr(unsafe { &custom_port_io_code[52] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[14] }, voidptr(unsafe { &custom_port_io_code[56] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[15] }, voidptr(unsafe { &custom_port_io_code[60] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[16] }, voidptr(unsafe { &custom_port_io_code[64] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[17] }, voidptr(unsafe { &custom_port_io_code[68] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[18] }, voidptr(unsafe { &custom_port_io_code[72] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[19] }, voidptr(unsafe { &custom_port_io_code[76] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[20] }, voidptr(unsafe { &custom_port_io_code[80] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[21] }, voidptr(unsafe { &custom_port_io_code[84] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[22] }, voidptr(unsafe { &custom_port_io_code[88] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[23] }, voidptr(unsafe { &custom_port_io_code[92] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[24] }, voidptr(unsafe { &custom_port_io_code[96] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[25] }, voidptr(unsafe { &custom_port_io_code[100] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[26] }, voidptr(unsafe { &custom_port_io_code[104] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[27] }, voidptr(unsafe { &custom_port_io_code[108] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[28] }, voidptr(unsafe { &custom_port_io_code[112] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[29] }, voidptr(unsafe { &custom_port_io_code[116] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[30] }, voidptr(unsafe { &custom_port_io_code[120] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[31] }, voidptr(unsafe { &custom_port_io_code[124] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[32] }, voidptr(unsafe { &custom_port_io_code[128] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[33] }, voidptr(unsafe { &custom_port_io_code[132] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[34] }, voidptr(unsafe { &custom_port_io_code[136] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[35] }, voidptr(unsafe { &custom_port_io_code[140] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[36] }, voidptr(unsafe { &custom_port_io_code[144] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[37] }, voidptr(unsafe { &custom_port_io_code[148] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[38] }, voidptr(unsafe { &custom_port_io_code[152] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[39] }, voidptr(unsafe { &custom_port_io_code[156] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[40] }, voidptr(unsafe { &custom_port_io_code[160] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[41] }, voidptr(unsafe { &custom_port_io_code[164] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_port_io_bridges[42] }, voidptr(unsafe { &custom_port_io_code[168] }), 4 },
  StaticBridgeProbe{ unsafe { &custom_close_failure_bridge }, voidptr(unsafe { &custom_close_failure_bridge_code[0] }), 3 },
  StaticBridgeProbe{ unsafe { &memory_extract_bridge }, voidptr(unsafe { &memory_extract_bridge_code[0] }), 4 },
  StaticBridgeProbe{ unsafe { &memory_collect_bytes_bridge }, voidptr(unsafe { &memory_collect_bytes_bridge_code[0] }), 5 },
  StaticBridgeProbe{ unsafe { &memory_collect_text_bridge }, voidptr(unsafe { &memory_collect_text_bridge_code[0] }), 5 },
  StaticBridgeProbe{ unsafe { &process_exit_cleanup_bridge }, voidptr(unsafe { &process_exit_cleanup_bridge_code[0] }), 3 },
  StaticBridgeProbe{ unsafe { &record_parent_bridge }, voidptr(unsafe { &record_parent_bridge_code[0] }), 3 },
 ]
 for probe in probes {
  mut view := unsafe { probe.function.instructions }
  assert view.data == probe.data
  assert view.len == probe.length
  assert view.flags.has(.nofree) && view.flags.has(.nogrow)
  assert isnil(probe.function.code)
  for instruction in view {
   assert instruction.op !in [.global_reference, .assign_global_reference]
  }
  first := view[0]
  unsafe { view.free() }
  assert probe.function.instructions[0] == first
 }
}

fn test_static_control_code_survives_borrowed_owners_and_multishot_values() {
 mut vm := new()
 first := vm.eval('(define saved #f) (define wind-count 0)
  (dynamic-wind
   (lambda () (set! wind-count (+ wind-count 1)))
   (lambda () (call-with-values
    (lambda () (call/cc (lambda (k) (set! saved k) (values 1 2)))) +))
   (lambda () (set! wind-count (+ wind-count 10))))') or { panic(err) }
 assert first.whole() == 3
 mut temporary := arena.new()
 temporary.push()
 assert vm.eval('(saved 20 22)') or { panic(err) }.whole() == 42
 temporary.pop()
 temporary.free()
 gc_collect()
 assert vm.eval('(saved 30 12)') or { panic(err) }.whole() == 42
 assert vm.lookup('wind-count') or { panic(err) }.whole() == 33
 assert vm.active.len == 0
}
