module scheme

import arena
import io

@[heap]
struct AttachedAllocationSource {
	bytes []u8
mut:
	position int
}

fn (mut source AttachedAllocationSource) read(mut bytes []u8) !int {
	if source.position == source.bytes.len { return io.Eof{} }
	count := int_min(bytes.len, source.bytes.len - source.position)
	unsafe { vmemcpy(bytes.data, &u8(source.bytes.data) + source.position, count) }
	source.position += count
	return count
}

@[heap]
struct AttachedAllocationSink {
mut:
	count int
	calls int
}

fn (mut sink AttachedAllocationSink) write(bytes []u8) !int {
	sink.count += bytes.len
	sink.calls++
	return bytes.len
}

fn test_attached_prepared_utf16_output_uses_stack_batches_without_heap_work() {
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	mut sink := &AttachedAllocationSink{}
	binary := vm.output_port(sink, binary: true) or { panic(err.msg()) }
	output := vm.transcoded_port(binary, transcoder_value(.utf16, .crlf, .raise)) or { panic(err.msg()) }
	args := [output, string_value('aλ😀\n'.repeat(1024))]
	port_put_string(mut vm, args) or { panic(err.msg()) }
	before := region.used()
	bytes := sink.count
	calls := sink.calls
	for _ in 0 .. 100 { port_put_string(mut vm, args) or { panic(err.msg()) } }
	vm.flush_output_port(output) or { panic(err.msg()) }
	assert sink.count - bytes == 100 * 1024 * 12
	assert sink.calls - calls <= 400
	assert region.used() == before, 'prepared output allocated ${region.used() - before} bytes'
}

fn test_attached_prepared_unicode_input_reuses_both_port_buffers() {
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	binary := vm.open_input_bytevector(bytevector('λ'.repeat(32768).bytes())) or { panic(err.msg()) }
	input := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	// Warm a full facade buffer and its first lazy diagnostic checkpoint.
	for _ in 0 .. 4096 { vm.read_char(input) or { panic(err.msg()) } }
	before := region.used()
	for _ in 4096 .. 32768 {
		assert (vm.read_char(input) or { panic(err.msg()) }).whole() == `λ`
	}
	assert region.used() == before, 'prepared input allocated ${region.used() - before} bytes'
}

fn test_attached_tiny_input_buffers_drain_partial_scalars_without_heap_work() {
	for size in [1, 2, 3, 5, 7] {
		mut region := arena.new(chunk_size: 1048576)
		region.push()
		mut vm := new()
		bytes := 'Aλ€😀'.repeat(1024).bytes()
		binary := vm.input_port(&AttachedAllocationSource{ bytes: bytes },
			binary:    true
			read_size: size
		) or { panic(err.msg()) }
		input := vm.transcoded_port(binary, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
		for _ in 0 .. 16 { vm.read_char(input) or { panic(err.msg()) } }
		before := region.used()
		for _ in 4 .. 1024 {
			for expected in [`A`, `λ`, `€`, `😀`] {
				assert (vm.read_char(input) or { panic(err.msg()) }).whole() == expected
			}
		}
		assert region.used() == before, 'read_size ${size} allocated ${region.used() - before} bytes'
		region.pop()
		region.free()
	}
}
