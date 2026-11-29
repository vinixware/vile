module scheme

import arena
import os
import time

fn port_arena_path() string {
	return os.join_path(os.temp_dir(), 'vile-port-arena-${os.getpid()}-${time.sys_mono_now()}')
}

fn exercise_region_owned_file_streams(region &arena.Arena, path string) ! {
	region.push()
	defer { region.pop() }
	mut vm := new()
	output := vm.open_output_file(path)!
	mut out := output.output_pointer()
	assert region.owns(out.stream)
	$if gcboehm ? {
		assert C.GC_base(out.stream) != voidptr(out.stream)
	}
	out.write_text('(answer "λ😀" 42)')!
	vm.close_output_port(output)!
	assert !out.stream.file.is_opened
	input := vm.open_input_file(path)!
	assert region.owns(input.input_pointer().stream)
	$if gcboehm ? {
		assert C.GC_base(input.input_pointer().stream) != voidptr(input.input_pointer().stream)
	}
	assert write(vm.read(input)!)! == '(answer "λ😀" 42)'
	vm.close_input_port(input)!
	assert !input.input_pointer().stream.file.is_opened
}

fn test_region_owned_file_streams_close_and_flush_before_arena_reset() {
	path := port_arena_path()
	defer { os.rm(path) or {} }
	mut region := arena.new()
	defer { region.free() }
	for _ in 0 .. 8 {
		exercise_region_owned_file_streams(&region, path) or { panic(err) }
		assert !region.is_current()
		region.reset()
		assert os.read_file(path) or { panic(err) } == '(answer "λ😀" 42)'
	}
}

fn test_ordinary_heap_file_streams_keep_their_registered_boehm_finalizer() {
	$if gcboehm ? {
		path := port_arena_path()
		defer { os.rm(path) or {} }
		mut vm := new()
		output := vm.open_output_file(path) or { panic(err) }
		mut out := output.output_pointer()
		assert C.GC_base(out.stream) == voidptr(out.stream)
		mut previous := fn (_object voidptr, _data voidptr) {}
		// Reinstalling the same callback reports the actual existing GC
		// registration, rather than merely calling the finalizer directly.
		unsafe { C.GC_register_finalizer_no_order(out.stream, finalize_port_file, nil, &previous, nil) }
		assert previous == finalize_port_file
		out.write_text('registered') or { panic(err) }
		vm.close_output_port(output) or { panic(err) }
		assert os.read_file(path) or { panic(err) } == 'registered'
	}
}
