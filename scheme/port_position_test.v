module scheme

import arena
import os
import reader

fn test_textual_file_positions_restore_absolute_errors_and_reader_directives() {
	path := os.join_path(os.temp_dir(), 'vile-position-${os.getpid()}.scm')
	defer { os.rm(path) or {} }
	os.write_file(path, "0\n #'") or { panic(err.msg()) }
	mut vm := new()
	input := vm.open_input_file(path) or { panic(err.msg()) }
	defer { vm.close_input_port(input) or {} }
	assert (vm.read(input) or { panic(err.msg()) }).whole() == 0
	saved := vm.port_position(input) or { panic(err.msg()) }
	for _ in 0 .. 2 {
		if _ := vm.read(input) {
			assert false
		} else {
			assert err is reader.ReadError
			if err is reader.ReadError {
				assert err.offset == 3 && err.line == 2 && err.column == 2
			}
		}
		vm.set_port_position(input, saved) or { panic(err.msg()) }
	}
	case_input := vm.open_input_string('a #!no-fold-case A B #!fold-case C') or { panic(err.msg()) }
	assert (vm.read(case_input) or { panic(err.msg()) }).text() == 'a'
	assert (vm.read(case_input) or { panic(err.msg()) }).text() == 'A'
	case_saved := vm.port_position(case_input) or { panic(err.msg()) }
	assert (vm.read(case_input) or { panic(err.msg()) }).text() == 'B'
	assert (vm.read(case_input) or { panic(err.msg()) }).text() == 'c'
	vm.set_port_position(case_input, case_saved) or { panic(err.msg()) }
	assert (vm.read(case_input) or { panic(err.msg()) }).text() == 'B'
}

fn test_large_memory_input_keeps_one_seekable_snapshot_after_full_reads() {
	mut vm := new()
	text := 'λ😀'.repeat(40000)
	input := vm.open_input_string(text) or { panic(err.msg()) }
	backing := input.input_pointer().buffer.data
	start := vm.port_position(input) or { panic(err.msg()) }
	value := vm.read_string(input, 80000) or { panic(err.msg()) }
	assert value.text() == text
	assert input.input_pointer().buffer.data == backing
	assert input.input_pointer().buffer.len == text.len
	assert (vm.read_char(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, start) or { panic(err.msg()) }
	assert (vm.read_char(input) or { panic(err.msg()) }).whole() == `λ`
	assert input.input_pointer().buffer.data == backing
}

fn test_positioned_string_output_replaces_characters_without_copying_snapshots_back() {
	mut vm := new()
	output := vm.open_output_string() or { panic(err.msg()) }
	vm.define('out', output) or { panic(err.msg()) }
	vm.eval('(display "A" out)') or { panic(err.msg()) }
	after_a := vm.port_position(output) or { panic(err.msg()) }
	vm.eval('(display "😀λZ" out)') or { panic(err.msg()) }
	original := vm.get_output_string(output) or { panic(err.msg()) }
	vm.set_port_position(output, after_a) or { panic(err.msg()) }
	vm.eval('(display "xy" out)') or { panic(err.msg()) }
	assert (vm.get_output_string(output) or { panic(err.msg()) }).text() == 'AxyZ'
	vm.set_port_position(output, after_a) or { panic(err.msg()) }
	vm.eval('(display "😀λ" out)') or { panic(err.msg()) }
	assert (vm.get_output_string(output) or { panic(err.msg()) }).text() == 'A😀λZ'
	assert original.text() == 'A😀λZ'
}

fn test_binary_memory_position_queries_seeks_and_append_writes_allocate_nothing() {
	mut vm := new()
	input := vm.open_input_bytevector(bytevector([u8(1), 2, 3])) or { panic(err.msg()) }
	output := vm.open_output_bytevector() or { panic(err.msg()) }
	output.output_pointer().memory_output.bytes.ensure_cap(4096)
	mut region := arena.new(chunk_size: 65536)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	before := region.used()
	for _ in 0 .. 1001 {
		assert vm.port_has_position(input) or { panic(err.msg()) }
		assert vm.port_has_set_position(output) or { panic(err.msg()) }
		vm.set_port_position(input, integer(0)) or { panic(err.msg()) }
		assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 1
		assert (vm.port_position(input) or { panic(err.msg()) }).whole() == 1
		vm.write_u8(output, 42) or { panic(err.msg()) }
	}
	assert region.used() == before
	assert (vm.port_position(output) or { panic(err.msg()) }).whole() == 1001
	vm.set_port_position(output, integer(1000000000)) or { panic(err.msg()) }
	assert output.output_pointer().memory_output.bytes.len == 1001
	assert (vm.port_position(output) or { panic(err.msg()) }).whole() == 1000000000
	assert region.used() == before
}

fn test_raw_nonseekable_position_capability_queries_allocate_no_discarded_errors() {
	$if !windows {
		mut pipe := os.pipe() or { panic(err.msg()) }
		defer { pipe.close() }
		mut vm := new()
		stream := &PortFileStream{ file: os.File{ fd: pipe.read_fd, is_opened: true }, raw: true }
		input := vm.input_port(stream, binary: true) or { panic(err.msg()) }
		mut port := input.input_pointer()
		port.stream = stream
		mut region := arena.new(chunk_size: 65536)
		region.push()
		defer {
			region.pop()
			region.free()
		}
		before := region.used()
		for _ in 0 .. 1001 {
			assert !(vm.port_has_position(input) or { panic(err.msg()) })
			assert !(vm.port_has_set_position(input) or { panic(err.msg()) })
		}
		assert region.used() == before
		assert pipe.write_string('q') or { panic(err.msg()) } == 1
		assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == `q`
		vm.close_input_port(input) or { panic(err.msg()) }
	}
}
