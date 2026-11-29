module scheme

import arena
import io
import os
import rand
import reader

// Authored against the planned public API; no builds or test execution here.
fn review_position_write(mut vm VM, port Value, text string) {
	procedure := vm.lookup('put-string') or { panic(err.msg()) }
	vm.call(procedure, [port, string_value(text)]) or { panic(err.msg()) }
}

fn review_position_reject_set(mut vm VM, port Value, position Value) {
	mut failed := false
	vm.set_port_position(port, position) or { failed = true }
	assert failed
}

fn review_position_integer(mut vm VM, port Value) i64 {
	return (vm.port_position(port) or { panic(err.msg()) }).as_integer() or { panic(err.msg()) }
}

fn review_position_directory() string {
	path := os.join_path(os.vtmp_dir(), 'vile-position-review-' + rand.ulid())
	os.mkdir_all(path) or { panic(err.msg()) }
	return path
}

fn test_review_position_binary_memory_lookahead_zero_count_eof_and_snapshot_restore() {
	mut vm := new()
	source := bytevector([u8(0), 128, 255, 42])
	input := vm.open_input_bytevector(source) or { panic(err.msg()) }
	assert vm.port_has_position(input) or { panic(err.msg()) }
	assert vm.port_has_set_position(input) or { panic(err.msg()) }
	assert review_position_integer(mut vm, input) == 0
	assert (vm.peek_u8(input) or { panic(err.msg()) }).whole() == 0
	assert review_position_integer(mut vm, input) == 0
	assert (vm.read_bytevector(input, 0) or { panic(err.msg()) }).bytevector_pointer().bytes.len == 0
	assert review_position_integer(mut vm, input) == 0
	source.bytevector_pointer().bytes[0] = 77
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 0
	first := vm.port_position(input) or { panic(err.msg()) }
	assert first.whole() == 1
	assert (vm.read_bytevector(input, 99) or { panic(err.msg()) }).bytevector_pointer().bytes == [
		u8(128),
		255,
		42,
	]
	assert review_position_integer(mut vm, input) == 4
	assert (vm.read_u8(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, first) or { panic(err.msg()) }
	assert (vm.peek_u8(input) or { panic(err.msg()) }).whole() == 128
	assert review_position_integer(mut vm, input) == 1
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 128
	vm.set_port_position(input, integer(4)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, integer(0)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 0
}

fn test_review_position_binary_output_sparse_seek_overwrite_and_independent_snapshots() {
	mut vm := new()
	output := vm.open_output_bytevector() or { panic(err.msg()) }
	vm.write_bytevector(output, bytevector([u8(10), 20, 30]), 0, 3) or { panic(err.msg()) }
	snapshot := vm.get_output_bytevector(output) or { panic(err.msg()) }
	vm.set_port_position(output, integer(1)) or { panic(err.msg()) }
	assert review_position_integer(mut vm, output) == 1
	vm.write_u8(output, 99) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(output) or { panic(err.msg()) }).bytevector_pointer().bytes == [
		u8(10),
		99,
		30,
	]
	vm.set_port_position(output, integer(8)) or { panic(err.msg()) }
	assert review_position_integer(mut vm, output) == 8
	assert (vm.get_output_bytevector(output) or { panic(err.msg()) }).bytevector_pointer().bytes.len == 3
	vm.write_bytevector(output, bytevector([]u8{}), 0, 0) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(output) or { panic(err.msg()) }).bytevector_pointer().bytes.len == 3
	vm.write_u8(output, 255) or { panic(err.msg()) }
	// Zero fill is a documented Vile policy; R6RS leaves gap contents unspecified.
	assert (vm.get_output_bytevector(output) or { panic(err.msg()) }).bytevector_pointer().bytes == [
		u8(10),
		99,
		30,
		0,
		0,
		0,
		0,
		0,
		255,
	]
	assert snapshot.bytevector_pointer().bytes == [u8(10), 20, 30]
	snapshot.bytevector_pointer().bytes[0] = 88
	assert (vm.get_output_bytevector(output) or { panic(err.msg()) }).bytevector_pointer().bytes[0] == 10
	vm.close_output_port(output) or { panic(err.msg()) }
	assert (vm.get_output_bytevector(output) or { panic(err.msg()) }).bytevector_pointer().bytes.len == 9
}

fn test_review_position_binary_sparse_seek_and_position_queries_allocate_no_payload() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	output := vm.open_output_bytevector() or { panic(err.msg()) }
	input := vm.open_input_bytevector(bytevector([u8(1), 2])) or { panic(err.msg()) }
	before := region.used()
	for index in 0 .. 200 {
		vm.set_port_position(output, integer(1000000000 + index)) or { panic(err.msg()) }
		assert review_position_integer(mut vm, output) == 1000000000 + index
		assert review_position_integer(mut vm, input) == 0
		assert vm.port_has_position(output) or { panic(err.msg()) }
		assert vm.port_has_set_position(input) or { panic(err.msg()) }
	}
	assert region.used() == before
	assert output.output_pointer().memory_output.bytes.len == 0
	assert output.output_pointer().memory_output.bytes.cap == 0
}

fn test_review_position_text_output_tokens_keep_character_coordinates_across_width_changes() {
	mut vm := new()
	output := vm.open_output_string() or { panic(err.msg()) }
	start := vm.port_position(output) or { panic(err.msg()) }
	review_position_write(mut vm, output, 'a')
	one := vm.port_position(output) or { panic(err.msg()) }
	review_position_write(mut vm, output, 'λ')
	two := vm.port_position(output) or { panic(err.msg()) }
	review_position_write(mut vm, output, '😀z')
	end := vm.port_position(output) or { panic(err.msg()) }
	snapshot := vm.get_output_string(output) or { panic(err.msg()) }
	vm.set_port_position(output, one) or { panic(err.msg()) }
	review_position_write(mut vm, output, 'Ω')
	vm.set_port_position(output, start) or { panic(err.msg()) }
	review_position_write(mut vm, output, '😀')
	gc_collect()
	vm.set_port_position(output, two) or { panic(err.msg()) }
	review_position_write(mut vm, output, 'X')
	assert (vm.get_output_string(output) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == '😀ΩXz'
	assert snapshot.as_string() or { panic(err.msg()) } == 'aλ😀z'
	vm.set_port_position(output, end) or { panic(err.msg()) }
	review_position_write(mut vm, output, '\x00λ')
	assert (vm.get_output_string(output) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == '😀ΩXz\x00λ'
	vm.set_port_position(output, one) or { panic(err.msg()) }
	review_position_write(mut vm, output, '')
	assert (vm.get_output_string(output) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == '😀ΩXz\x00λ'
	vm.define('snapshot', snapshot) or { panic(err.msg()) }
	vm.eval('(string-set! snapshot 0 #\\Q)') or { panic(err.msg()) }
	assert (vm.get_output_string(output) or { panic(err.msg()) }).as_string() or { panic(err.msg()) } == '😀ΩXz\x00λ'
}

fn test_review_position_text_input_tokens_restore_case_crlf_location_and_repeated_eof() {
	mut vm := new()
	source := "#!no-fold-case A\r\n B #!fold-case C\n #'#;discard"
	input := vm.open_input_string(source) or { panic(err.msg()) }
	start := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'A'
	after_a := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'B'
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'c'
	before_bad := vm.port_position(input) or { panic(err.msg()) }
	for _ in 0 .. 2 {
		if _ := vm.read(input) {
			assert false
		} else {
			assert err is reader.ReadError
			if err is reader.ReadError {
				assert err.incomplete && err.line == 3 && err.column == 2
				assert err.offset == source.index("#'") or { panic('prefix missing') }
			}
		}
		assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
		vm.set_port_position(input, before_bad) or { panic(err.msg()) }
	}
	vm.set_port_position(input, after_a) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'B'
	vm.set_port_position(input, start) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'A'
}

fn test_review_position_text_input_lookahead_nul_unicode_and_tokens_are_port_specific() {
	mut vm := new()
	input := vm.open_input_string('λ\x00😀') or { panic(err.msg()) }
	other := vm.open_input_string('λ\x00😀') or { panic(err.msg()) }
	assert (vm.peek_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	start := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
	after_lambda := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.peek_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == rune(0)
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == rune(0)
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `😀`
	end := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read_char(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, after_lambda) or { panic(err.msg()) }
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == rune(0)
	review_position_reject_set(mut vm, other, start)
	review_position_reject_set(mut vm, input, integer(0))
	review_position_reject_set(mut vm, input, boolean(false))
	vm.set_port_position(input, end) or { panic(err.msg()) }
	assert (vm.read_char(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, start) or { panic(err.msg()) }
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
}

fn test_review_position_invalid_binary_positions_do_not_move_memory_cursor() {
	mut vm := new()
	input := vm.open_input_bytevector(bytevector([u8(10), 20])) or { panic(err.msg()) }
	output := vm.open_output_bytevector() or { panic(err.msg()) }
	vm.write_u8(output, 12) or { panic(err.msg()) }
	too_large := vm.eval('18446744073709551616') or { panic(err.msg()) }
	for bad in [integer(-1), real(1.0), boolean(false), nil_value(), string_value('1'), too_large] {
		review_position_reject_set(mut vm, input, bad)
		review_position_reject_set(mut vm, output, bad)
		assert review_position_integer(mut vm, input) == 0
		assert review_position_integer(mut vm, output) == 1
	}
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 10
	assert !input.input_pointer().busy && !output.output_pointer().busy
}

fn test_review_position_closed_busy_foreign_and_wrong_direction_tokens_are_rejected() {
	mut vm := new()
	mut other_vm := new()
	input := vm.open_input_string('a') or { panic(err.msg()) }
	output := vm.open_output_string() or { panic(err.msg()) }
	token := vm.port_position(input) or { panic(err.msg()) }
	output_token := vm.port_position(output) or { panic(err.msg()) }
	review_position_reject_set(mut vm, output, token)
	review_position_reject_set(mut vm, input, output_token)
	review_position_reject_set(mut other_vm, input, token)
	if _ := other_vm.port_position(input) {
		assert false
	}
	input.input_pointer().busy = true
	if _ := vm.port_position(input) {
		assert false
	}
	review_position_reject_set(mut vm, input, token)
	input.input_pointer().busy = false
	output.output_pointer().busy = true
	if _ := vm.port_position(output) {
		assert false
	}
	review_position_reject_set(mut vm, output, output_token)
	output.output_pointer().busy = false
	vm.close_input_port(input) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	for port in [input, output] {
		assert !(vm.port_has_position(port) or { panic(err.msg()) })
		assert !(vm.port_has_set_position(port) or { panic(err.msg()) })
		if _ := vm.port_position(port) {
			assert false
		}
		review_position_reject_set(mut vm, port, token)
	}
	if _ := vm.port_position(integer(0)) {
		assert false
	}
	review_position_reject_set(mut vm, boolean(false), token)
}

fn test_review_position_raw_binary_file_reads_restore_logical_not_descriptor_ahead_position() {
	root := review_position_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'input.bin')
	mut bytes := []u8{len: 10003}
	for index in 0 .. bytes.len { bytes[index] = u8(index % 251) }
	os.write_file_array(path, bytes) or { panic(err.msg()) }
	mut vm := new()
	input := vm.open_binary_input_file(path) or { panic(err.msg()) }
	defer { vm.close_input_port(input) or {} }
	assert (vm.peek_u8(input) or { panic(err.msg()) }).whole() == 0
	assert review_position_integer(mut vm, input) == 0
	for offset in [17, 8193, 2, 10003, 0, 4097] {
		vm.set_port_position(input, integer(offset)) or { panic(err.msg()) }
		assert review_position_integer(mut vm, input) == offset
		if offset == bytes.len {
			assert (vm.read_u8(input) or { panic(err.msg()) }).tag == .eof
		} else {
			assert (vm.peek_u8(input) or { panic(err.msg()) }).whole() == bytes[offset]
			assert review_position_integer(mut vm, input) == offset
			assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == bytes[offset]
			assert review_position_integer(mut vm, input) == offset + 1
		}
	}
	vm.set_port_position(input, integer(3)) or { panic(err.msg()) }
	target := bytevector([]u8{len: 5001})
	assert (vm.read_bytevector_into(input, target, 0, 5001) or { panic(err.msg()) }).whole() == 5001
	assert target.bytevector_pointer().bytes == bytes[3..5004]
	assert review_position_integer(mut vm, input) == 5004
	vm.set_port_position(input, integer(1)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 1
}

fn test_review_position_raw_binary_file_seek_flushes_pending_output_and_keeps_suffix() {
	root := review_position_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'output.bin')
	mut vm := new()
	output := vm.open_binary_output_file(path) or { panic(err.msg()) }
	vm.write_bytevector(output, bytevector([u8(1), 2, 3, 4]), 0, 4) or { panic(err.msg()) }
	assert output.output_pointer().stream.pending.len == 4
	assert review_position_integer(mut vm, output) == 4
	assert output.output_pointer().stream.pending.len == 4
	vm.set_port_position(output, integer(1)) or { panic(err.msg()) }
	assert output.output_pointer().stream.pending.len == 0
	assert os.read_bytes(path) or { panic(err.msg()) } == [u8(1), 2, 3, 4]
	vm.write_u8(output, 99) or { panic(err.msg()) }
	assert review_position_integer(mut vm, output) == 2
	vm.set_port_position(output, integer(4)) or { panic(err.msg()) }
	vm.write_u8(output, 5) or { panic(err.msg()) }
	vm.close_output_port(output) or { panic(err.msg()) }
	assert os.read_bytes(path) or { panic(err.msg()) } == [u8(1), 99, 3, 4, 5]
}

fn test_review_position_raw_text_file_restores_fold_state_and_multibyte_cursor() {
	root := review_position_directory()
	defer { os.rmdir_all(root) or {} }
	path := os.join_path(root, 'text.scm')
	os.write_file(path, '#!no-fold-case A λ\r\n B #!fold-case C') or { panic(err.msg()) }
	mut vm := new()
	input := vm.open_input_file(path) or { panic(err.msg()) }
	defer { vm.close_input_port(input) or {} }
	start := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'A'
	before_lambda := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'λ'
	after_lambda := vm.port_position(input) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'B'
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'c'
	assert (vm.read(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, after_lambda) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'B'
	vm.set_port_position(input, before_lambda) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'λ'
	vm.set_port_position(input, start) or { panic(err.msg()) }
	assert (vm.read(input) or { panic(err.msg()) }).symbol_name() or { panic(err.msg()) } == 'A'
}

@[heap]
struct ReviewPositionHostReader {
	data []u8
mut:
	cursor      i64
	reads       int
	gets        int
	sets        int
	invalid_get bool
	fail_set    bool
	vm          voidptr
	port        Value
	check_busy  bool
}

fn (mut source ReviewPositionHostReader) read(mut destination []u8) !int {
	source.reads++
	if source.cursor >= source.data.len { return io.Eof{} }
	mut count := source.data.len - int(source.cursor)
	if count > destination.len { count = destination.len }
	for index in 0 .. count { destination[index] = source.data[int(source.cursor) + index] }
	source.cursor += count
	return count
}

fn (mut source ReviewPositionHostReader) port_position() !i64 {
	source.gets++
	gc_collect()
	if source.check_busy {
		mut vm := unsafe { &VM(source.vm) }
		if _ := vm.port_position(source.port) {
			return failure('position getter allowed reentry')
		}
		mut rejected := false
		vm.set_port_position(source.port, integer(0)) or { rejected = true }
		if !rejected { return failure('position getter allowed setter reentry') }
	}
	if source.invalid_get { return -1 }
	return source.cursor
}

fn (mut source ReviewPositionHostReader) set_port_position(position i64) ! {
	source.sets++
	gc_collect()
	if source.check_busy {
		mut vm := unsafe { &VM(source.vm) }
		if _ := vm.port_position(source.port) {
			return failure('position setter allowed reentry')
		}
	}
	if source.fail_set { return failure('deliberate host seek failure') }
	if position < 0 || position > source.data.len { return failure('host position out of bounds') }
	source.cursor = position
}

fn test_review_position_host_buffer_adjustment_capability_queries_and_callback_busy_guards() {
	mut vm := new()
	mut source := &ReviewPositionHostReader{ data: [u8(10), 20, 30, 40], vm: vm }
	input := vm.input_port(source, binary: true, read_size: 4) or { panic(err.msg()) }
	source.port = input
	source.check_busy = true
	assert vm.port_has_position(input) or { panic(err.msg()) }
	assert vm.port_has_set_position(input) or { panic(err.msg()) }
	assert source.gets == 0 && source.sets == 0 && source.reads == 0
	assert (vm.peek_u8(input) or { panic(err.msg()) }).whole() == 10
	assert source.cursor == 4
	assert review_position_integer(mut vm, input) == 0
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 10
	assert review_position_integer(mut vm, input) == 1
	vm.set_port_position(input, integer(2)) or { panic(err.msg()) }
	assert source.cursor == 2
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 30
	assert review_position_integer(mut vm, input) == 3
	assert !input.input_pointer().busy
	vm.set_port_position(input, integer(4)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).tag == .eof
	vm.set_port_position(input, integer(0)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 10
}

fn test_review_position_host_failed_seek_preserves_unread_data_and_invalid_getter_unlocks() {
	mut vm := new()
	mut source := &ReviewPositionHostReader{ data: [u8(10), 20, 30, 40] }
	input := vm.input_port(source, binary: true, read_size: 4) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 10
	source.fail_set = true
	review_position_reject_set(mut vm, input, integer(0))
	assert !input.input_pointer().busy
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 20
	assert review_position_integer(mut vm, input) == 2
	source.invalid_get = true
	if _ := vm.port_position(input) {
		assert false
	}
	assert !input.input_pointer().busy
	source.invalid_get = false
	assert review_position_integer(mut vm, input) == 2
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 30
	source.fail_set = false
	vm.set_port_position(input, integer(0)) or { panic(err.msg()) }
	assert (vm.read_u8(input) or { panic(err.msg()) }).whole() == 10
}

@[heap]
struct ReviewPositionGetterOnly {
mut:
	cursor i64
}

fn (mut source ReviewPositionGetterOnly) read(mut bytes []u8) !int {
	if source.cursor >= 2 { return io.Eof{} }
	if bytes.len == 0 { return 0 }
	bytes[0] = u8(10 + source.cursor)
	source.cursor++
	return 1
}

fn (mut source ReviewPositionGetterOnly) port_position() !i64 { return source.cursor }

@[heap]
struct ReviewPositionSetterOnly {
mut:
	cursor i64
}

fn (mut source ReviewPositionSetterOnly) read(mut bytes []u8) !int {
	if source.cursor >= 2 { return io.Eof{} }
	if bytes.len == 0 { return 0 }
	bytes[0] = u8(20 + source.cursor)
	source.cursor++
	return 1
}

fn (mut source ReviewPositionSetterOnly) set_port_position(position i64) ! {
	if position < 0 || position > 2 { return failure('position out of range') }
	source.cursor = position
}

fn test_review_position_host_getter_and_setter_capabilities_are_independent() {
	mut vm := new()
	getter := vm.input_port(&ReviewPositionGetterOnly{}, binary: true) or { panic(err.msg()) }
	setter := vm.input_port(&ReviewPositionSetterOnly{}, binary: true) or { panic(err.msg()) }
	assert vm.port_has_position(getter) or { panic(err.msg()) }
	assert !(vm.port_has_set_position(getter) or { panic(err.msg()) })
	assert !(vm.port_has_position(setter) or { panic(err.msg()) })
	assert vm.port_has_set_position(setter) or { panic(err.msg()) }
	assert (vm.peek_u8(getter) or { panic(err.msg()) }).whole() == 10
	assert review_position_integer(mut vm, getter) == 0
	review_position_reject_set(mut vm, getter, integer(0))
	if _ := vm.port_position(setter) {
		assert false
	}
	assert (vm.read_u8(setter) or { panic(err.msg()) }).whole() == 20
	vm.set_port_position(setter, integer(0)) or { panic(err.msg()) }
	assert (vm.read_u8(setter) or { panic(err.msg()) }).whole() == 20
}

@[heap]
struct ReviewPositionHostWriter {
mut:
	bytes      []u8
	cursor     i64
	trace      string
	fail_flush bool
	vm         voidptr
	port       Value
	check_busy bool
}

fn (mut sink ReviewPositionHostWriter) write(bytes []u8) !int {
	end := int(sink.cursor) + bytes.len
	if end > sink.bytes.len { sink.bytes << []u8{len: end - sink.bytes.len} }
	for index, byte in bytes { sink.bytes[int(sink.cursor) + index] = byte }
	sink.cursor = end
	return bytes.len
}

fn (mut sink ReviewPositionHostWriter) port_position() !i64 { return sink.cursor }

fn (mut sink ReviewPositionHostWriter) flush() ! {
	sink.trace += 'f'
	gc_collect()
	if sink.check_busy {
		mut vm := unsafe { &VM(sink.vm) }
		if _ := vm.port_position(sink.port) {
			return failure('flush allowed position reentry')
		}
	}
	if sink.fail_flush { return failure('deliberate flush failure') }
}

fn (mut sink ReviewPositionHostWriter) set_port_position(position i64) ! {
	sink.trace += 's'
	gc_collect()
	if sink.check_busy {
		mut vm := unsafe { &VM(sink.vm) }
		if _ := vm.port_position(sink.port) {
			return failure('setter allowed position reentry')
		}
	}
	if position < 0 || position > sink.bytes.len { return failure('host position out of bounds') }
	sink.cursor = position
}

fn test_review_position_host_output_flush_precedes_set_and_flush_failure_prevents_seek() {
	mut vm := new()
	mut sink := &ReviewPositionHostWriter{ vm: vm }
	output := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	sink.port = output
	sink.check_busy = true
	vm.write_bytevector(output, bytevector([u8(1), 2, 3]), 0, 3) or { panic(err.msg()) }
	assert review_position_integer(mut vm, output) == 3
	vm.set_port_position(output, integer(1)) or { panic(err.msg()) }
	assert sink.trace == 'fs' && sink.cursor == 1
	vm.write_u8(output, 9) or { panic(err.msg()) }
	assert sink.bytes == [u8(1), 9, 3]
	sink.trace = ''
	sink.fail_flush = true
	review_position_reject_set(mut vm, output, integer(0))
	assert sink.trace == 'f' && sink.cursor == 2
	assert !output.output_pointer().busy
	sink.fail_flush = false
	vm.set_port_position(output, integer(0)) or { panic(err.msg()) }
	assert sink.trace == 'ffs' && sink.cursor == 0
	vm.write_u8(output, 7) or { panic(err.msg()) }
	assert sink.bytes == [u8(7), 9, 3]
}

fn test_review_position_imports_are_pristine_shared_unversioned_and_enforce_arity() {
	mut vm := new()
	names := ['port-position', 'set-port-position!', 'port-has-port-position?',
		'port-has-set-port-position!?']
	mut original := []Value{}
	for name in names {
		original << vm.lookup(name) or { panic(err.msg()) }
		vm.define(name, integer(0)) or { panic(err.msg()) }
	}
	vm.eval('(import (prefix (rnrs io ports) r:) (prefix (vile io ports) v:))') or { panic(err.msg()) }
	for index, name in names {
		assert eqv(original[index], vm.lookup('r:' + name) or { panic(err.msg()) })
		assert eqv(original[index], vm.lookup('v:' + name) or { panic(err.msg()) })
	}
	result := vm.eval('(let ((p (open-input-bytevector #u8(10 20)))) (r:set-port-position! p 1) (list (v:port-position p) (read-u8 p)))') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '(1 20)'
	for source in ['(r:port-position)', '(r:port-position 1 2)', '(r:set-port-position!)',
		'(r:set-port-position! 1)', '(r:set-port-position! 1 2 3)', '(r:port-has-port-position?)',
		'(r:port-has-set-port-position!?)', '(r:port-position #f)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
}

struct ReviewPositionUnseekable {}

fn (_ ReviewPositionUnseekable) read(mut _bytes []u8) !int { return io.Eof{} }

fn (_ ReviewPositionUnseekable) write(bytes []u8) !int { return bytes.len }

fn test_review_position_unsupported_host_capabilities_fail_without_closing_ports() {
	mut vm := new()
	input := vm.input_port(ReviewPositionUnseekable{}, binary: true) or { panic(err.msg()) }
	output := vm.output_port(ReviewPositionUnseekable{}, binary: true) or { panic(err.msg()) }
	for port in [input, output] {
		assert !(vm.port_has_position(port) or { panic(err.msg()) })
		assert !(vm.port_has_set_position(port) or { panic(err.msg()) })
		if _ := vm.port_position(port) {
			assert false
		}
		review_position_reject_set(mut vm, port, integer(0))
	}
	assert (vm.read_u8(input) or { panic(err.msg()) }).tag == .eof
	vm.write_u8(output, 42) or { panic(err.msg()) }
	assert !input.input_pointer().closed && !input.input_pointer().busy
	assert !output.output_pointer().closed && !output.output_pointer().busy
}

fn test_review_position_text_tokens_use_bounded_storage_and_keep_original_memory_buffer() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	input := vm.open_input_string('λ'.repeat(524288)) or { panic(err.msg()) }
	buffer := input.input_pointer().buffer.data
	mut positions := []Value{cap: 100}
	before := region.used()
	for _ in 0 .. 100 { positions << vm.port_position(input) or { panic(err.msg()) } }
	assert region.used() - before < 65536
	for position in positions { vm.set_port_position(input, position) or { panic(err.msg()) } }
	assert input.input_pointer().buffer.data == buffer
	assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `λ`
}

fn test_review_position_text_restore_between_cr_and_lf_or_nel_keeps_one_line_ending() {
	for ending in ['\n', '\u0085'] {
		mut vm := new()
		source := '\r' + ending + "  #'#;discard"
		input := vm.open_input_string(source) or { panic(err.msg()) }
		assert (vm.read_char(input) or { panic(err.msg()) }).as_character() or { panic(err.msg()) } == `\r`
		after_cr := vm.port_position(input) or { panic(err.msg()) }
		for _ in 0 .. 2 {
			vm.read_char(input) or { panic(err.msg()) }
			if _ := vm.read(input) {
				assert false
			} else {
				assert err is reader.ReadError
				if err is reader.ReadError {
					assert err.incomplete && err.line == 2 && err.column == 3
					assert err.offset == 1 + ending.len + 2
				}
			}
			vm.set_port_position(input, after_cr) or { panic(err.msg()) }
		}
	}
}
