module scheme

import io

fn binary_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn binary_error(mut vm VM, source string) {
	if value := vm.eval(source) {
		assert false, '${source}: ${value.kind()}'
	}
	assert vm.active.len == 0
}

@[heap]
struct BinaryReader {
	data  []u8
	chunk int = 4096
mut:
	position  int
	requests  []int
	addresses []voidptr
	invalid   int
	zero_eof  bool
}

fn (mut source BinaryReader) read(mut bytes []u8) !int {
	source.requests << bytes.len
	source.addresses << bytes.data
	gc_collect()
	if source.invalid == 1 { return -1 }
	if source.invalid == 2 { return bytes.len + 1 }
	if source.position == source.data.len {
		if source.zero_eof { return 0 }
		return io.Eof{}
	}
	count := int_min(bytes.len, int_min(source.chunk, source.data.len - source.position))
	unsafe { vmemcpy(bytes.data, &u8(source.data.data) + source.position, count) }
	source.position += count
	return count
}

fn test_binary_byte_and_block_reads_share_cursor_and_accept_every_byte_value() {
	all_bytes := []u8{len: 256, init: u8(index)}
	for chunk in [1, 2, 3, 7, 64] {
		for zero_eof in [false, true] {
			mut vm := new()
			mut source := &BinaryReader{ data: all_bytes, chunk: chunk, zero_eof: zero_eof }
			port := vm.input_port(source, read_size: 5, binary: true) or { panic(err) }
			assert vm.peek_u8(port) or { panic(err) }.as_integer() or { panic(err) } == 0
			calls := source.requests.len
			assert vm.peek_u8(port) or { panic(err) }.as_integer() or { panic(err) } == 0
			assert source.requests.len == calls
			assert vm.read_u8(port) or { panic(err) }.as_integer() or { panic(err) } == 0
			assert vm.read_bytevector(port, 127) or { panic(err) }.bytevector_items() or { panic(err) } == all_bytes[1..128]
			assert vm.read_u8(port) or { panic(err) }.as_integer() or { panic(err) } == 128
			assert vm.read_bytevector(port, max_int) or { panic(err) }.bytevector_items() or { panic(err) } == all_bytes[129..]
			calls_after_eof := source.requests.len
			assert vm.read_u8(port) or { panic(err) }.tag == .eof
			assert vm.read_bytevector(port, 1) or { panic(err) }.tag == .eof
			assert vm.read_bytevector(port, 0) or { panic(err) }.bytevector_items() or { panic(err) }.len == 0
			assert vm.u8_ready(port) or { panic(err) }
			assert source.requests.len == calls_after_eof
			assert !port.input_pointer().busy
		}
	}
}

fn test_read_bytevector_into_drains_lookahead_then_reads_directly_into_fixed_target() {
	mut vm := new()
	mut source := &BinaryReader{ data: []u8{len: 20, init: u8(index)}, chunk: 2 }
	port := vm.input_port(source, read_size: 4, binary: true) or { panic(err) }
	target := bytevector([]u8{len: 16, init: 255})
	assert vm.peek_u8(port) or { panic(err) }.as_integer() or { panic(err) } == 0
	assert vm.read_bytevector_into(port, target, 2, 12) or { panic(err) }.as_integer() or { panic(err) } == 10
	assert target.bytevector_items() or { panic(err) } == [u8(255), 255, 0, 1, 2, 3, 4, 5, 6, 7,
		8, 9, 255, 255, 255, 255]
	assert source.addresses.len == 5
	for i in 1 .. source.addresses.len {
		assert source.addresses[i] == unsafe { voidptr(&u8(target.bytevector_pointer().bytes.data) + 2 + i * 2) }
		assert source.requests[i] <= 4
	}
	assert vm.read_u8(port) or { panic(err) }.as_integer() or { panic(err) } == 10
	assert vm.read_bytevector_into(port, target, 0, 16) or { panic(err) }.as_integer() or { panic(err) } == 9
	assert vm.read_bytevector_into(port, target, 0, 1) or { panic(err) }.tag == .eof
	calls := source.requests.len
	assert vm.read_bytevector_into(port, target, 16, 16) or { panic(err) }.as_integer() or { panic(err) } == 0
	assert source.requests.len == calls
}

fn test_bytevector_input_snapshot_zero_reads_and_invalid_requests_leave_cursor_unchanged() {
	mut vm := new()
	binary_eval(mut vm, '(define data (bytevector 0 128 255)) (define p (open-input-bytevector data))
	 (bytevector-u8-set! data 0 99) (define dest (make-bytevector 6 42))')
	for source in ['(read-bytevector -1 p)', '(read-bytevector 1.0 p)', '(read-bytevector! dest p -1)',
		'(read-bytevector! dest p 4 2)', '(read-bytevector! dest p 0 7)',
		'(read-bytevector! dest p 1.0)', '(read-bytevector! #f p)', '(read-bytevector! dest #f)',
		'(read-u8 p p)', '(peek-u8 p p)', '(read-bytevector! dest p 0 1 2)'] {
		binary_error(mut vm, source)
	}
	assert binary_eval(mut vm, '(peek-u8 p)').as_integer() or { panic(err) } == 0
	assert binary_eval(mut vm, '(read-bytevector! dest p 2 6)').as_integer() or { panic(err) } == 3
	assert binary_eval(mut vm, 'dest').bytevector_items() or { panic(err) } == [
		u8(42),
		42,
		0,
		128,
		255,
		42,
	]
	assert binary_eval(mut vm, '(eof-object? (read-bytevector! dest p))').is_true()
	constant := literal_value(bytevector([u8(0)]))
	vm.define('constant', constant) or { panic(err) }
	binary_error(mut vm, '(read-bytevector! constant (open-input-bytevector (bytevector 1)))')
	mut source := &BinaryReader{ data: [u8(7)] }
	port := vm.input_port(source, binary: true) or { panic(err) }
	assert vm.read_bytevector(port, 0) or { panic(err) }.bytevector_items() or { panic(err) }.len == 0
	assert vm.read_bytevector_into(port, bytevector([]u8{}), 0, 0) or { panic(err) }.whole() == 0
	assert source.requests.len == 0
}

fn test_binary_and_textual_port_predicates_and_modes_are_enforced_before_io() {
	mut vm := new()
	binary_eval(mut vm, '(define bin (open-input-bytevector (bytevector 255 0)))
	 (define bout (open-output-bytevector)) (define tin (open-input-string "a"))
	 (define tout (open-output-string))')
	assert write(binary_eval(mut vm, '(list (port? bin) (binary-port? bin) (textual-port? bin)
	 (input-port? bin) (output-port? bout) (input-port-open? bin) (output-port-open? bout)
	 (binary-port? tin) (textual-port? tout))')) or { panic(err) } == '(#t #t #f #t #t #t #t #f #t)'
	for source in ['(read bin)', '(read-char bin)', '(peek-char bin)', '(char-ready? bin)',
		'(read-line bin)', '(read-string 0 bin)', '(write 1 bout)', '(display "" bout)',
		'(newline bout)', r'(write-char #\a bout)', '(write-string "" bout)', '(get-output-string bout)',
		'(get-output-bytevector tout)', '(read-u8 tin)', '(peek-u8 tin)', '(u8-ready? tin)',
		'(read-bytevector 0 tin)', '(write-u8 0 tout)', '(write-bytevector (bytevector) tout)',
		'(read-bytevector! (bytevector) tin)'] {
		binary_error(mut vm, source)
	}
	assert binary_eval(mut vm, '(read-u8 bin)').whole() == 255
	assert binary_eval(mut vm, '(get-output-bytevector bout)').bytevector_items() or { panic(err) }.len == 0
	binary_eval(mut vm, '(close-port bin) (close-port bout) (close-port bin)')
	assert write(binary_eval(mut vm, '(list (binary-port? bin) (binary-port? bout) (input-port-open? bin) (output-port-open? bout))')) or { panic(err) } == '(#t #t #f #f)'
	for source in ['(read-u8 bin)', '(read-bytevector 0 bin)', '(u8-ready? bin)', '(write-u8 0 bout)',
		'(write-bytevector (bytevector) bout)', '(flush-output-port bout)'] {
		binary_error(mut vm, source)
	}
}

@[heap]
struct BinaryWriter {
	chunk int = 2
mut:
	bytes   []u8
	invalid int
}

fn (mut sink BinaryWriter) write(bytes []u8) !int {
	gc_collect()
	if sink.invalid == 1 { return 0 }
	if sink.invalid == 2 { return -1 }
	if sink.invalid == 3 { return bytes.len + 1 }
	count := int_min(sink.chunk, bytes.len)
	sink.bytes << bytes[..count]
	return count
}

fn test_binary_output_short_writes_snapshots_ranges_and_mutation_validation() {
	mut vm := new()
	mut sink := &BinaryWriter{}
	port := vm.output_port(sink, binary: true) or { panic(err) }
	all_bytes := []u8{len: 256, init: u8(index)}
	data_value := bytevector(all_bytes)
	vm.write_u8(port, 255) or { panic(err) }
	vm.write_bytevector(port, data_value, 0, 256) or { panic(err) }
	assert sink.bytes[0] == 255 && sink.bytes[1..] == all_bytes
	for invalid in 1 .. 4 {
		sink.invalid = invalid
		if _ := vm.write_u8(port, 0) {
			assert false
		}
		assert !port.output_pointer().busy
	}
	sink.invalid = 0
	vm.flush_output_port(port) or { panic(err) }
	vm.close_output_port(port) or { panic(err) }
	binary_eval(mut vm, '(define p (open-output-bytevector)) (define data (bytevector 0 128 255))
	 (write-u8 42 p) (write-bytevector data p 1 3) (define snapshot (get-output-bytevector p))
	 (bytevector-u8-set! snapshot 0 99) (write-u8 0 p)')
	for source in ['(write-u8 -1 p)', '(write-u8 256 p)', '(write-u8 1.0 p)',
		'(write-bytevector data p -1)', '(write-bytevector data p 2 1)', '(write-bytevector data p 0 4)',
		'(write-bytevector data p #f)', '(write-bytevector #f p)', '(open-input-bytevector #f)',
		'(open-output-bytevector 1)', '(write-u8)', '(get-output-bytevector)',
		'(write-bytevector data p 0 1 2)'] {
		binary_error(mut vm, source)
	}
	assert binary_eval(mut vm, '(get-output-bytevector p)').bytevector_items() or { panic(err) } == [
		u8(42),
		128,
		255,
		0,
	]
	assert binary_eval(mut vm, 'snapshot').bytevector_items() or { panic(err) } == [
		u8(99),
		128,
		255,
	]
	binary_eval(mut vm, '(close-port p)')
	assert binary_eval(mut vm, '(get-output-bytevector p)').bytevector_items() or { panic(err) } == [
		u8(42),
		128,
		255,
		0,
	]
}

fn test_invalid_host_read_counts_leave_direct_targets_and_guards_consistent() {
	mut vm := new()
	mut source := &BinaryReader{ data: [u8(42)] }
	port := vm.input_port(source, binary: true) or { panic(err) }
	target := bytevector([u8(9), 9, 9])
	for invalid in [1, 2] {
		source.invalid = invalid
		if _ := vm.read_bytevector_into(port, target, 0, 3) {
			assert false
		}
		assert !port.input_pointer().busy
		assert target.bytevector_items() or { panic(err) } == [u8(9), 9, 9]
	}
	source.invalid = 0
	assert vm.read_bytevector_into(port, target, 1, 3) or { panic(err) }.whole() == 1
	assert target.bytevector_items() or { panic(err) } == [u8(9), 42, 9]
	assert vm.read_u8(port) or { panic(err) }.tag == .eof
}

fn test_binary_ports_preserve_vm_ownership_and_data_can_be_shared_explicitly() {
	mut vm := new()
	mut other := new()
	input := other.open_input_bytevector(bytevector([u8(1)])) or { panic(err) }
	output := other.open_output_bytevector() or { panic(err) }
	vm.define('in', input) or { panic(err) }
	vm.define('out', output) or { panic(err) }
	for source in ['(read-u8 in)', '(peek-u8 in)', '(read-bytevector 1 in)', '(u8-ready? in)',
		'(read-bytevector! (bytevector 0) in)', '(write-u8 0 out)',
		'(write-bytevector (bytevector) out)', '(get-output-bytevector out)',
		'(parameterize ((current-input-port in)) 0)', '(parameterize ((current-output-port out)) 0)',
		'(call-with-port in (lambda (p) 0))'] {
		binary_error(mut vm, source)
	}
	shared := bytevector([u8(0)])
	vm.define('shared', shared) or { panic(err) }
	other.define('shared', shared) or { panic(err) }
	binary_eval(mut other, '(bytevector-u8-set! shared 0 42)')
	assert binary_eval(mut vm, '(bytevector-u8-ref shared 0)').whole() == 42
}
