module scheme

import arena

fn test_destructive_memory_extraction_transfers_payload_without_a_second_buffer() {
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	for binary in [true, false] {
		port := vm.memory_output_port(binary) or { panic(err.msg()) }
		payload := 'Aλ😀\x00'.repeat(8192).bytes()
		mut memory := port.output_pointer().memory_output
		memory.write(payload) or { panic(err.msg()) }
		memory.bytes.ensure_cap(memory.bytes.len + 1)
		data := memory.bytes.data
		before := region.used()
		result := vm.memory_output_result(port, port, true) or { panic(err.msg()) }
		assert region.used() - before < 256
		if binary {
			assert result.bytevector_pointer().bytes.data == data
			assert result.bytevector_pointer().bytes == payload
		} else {
			assert result.text().str == data
			assert result.text().len == payload.len
			assert result.string_pointer().length == 8192 * 4
			assert unsafe { result.text().str[result.text().len] } == 0
		}
		assert memory.bytes.len == 0 && memory.bytes.data != data
		assert (vm.port_position(port) or { panic(err.msg()) }).tag in [.integer, .port_position]
		memory.write([u8(90)]) or { panic(err.msg()) }
		assert unsafe { &u8(data)[0] } == 65
	}
}

fn test_full_string_extraction_does_not_double_capacity_just_for_terminator() {
	mut region := arena.new(chunk_size: 1048576)
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	port := vm.open_output_string() or { panic(err.msg()) }
	mut memory := port.output_pointer().memory_output
	memory.bytes = 'X'.repeat(65536).bytes()
	assert memory.bytes.cap == memory.bytes.len
	before := region.used()
	value := vm.memory_output_result(port, port, true) or { panic(err.msg()) }
	assert value.text().len == 65536 && value.string_pointer().length == 65536
	assert unsafe { value.text().str[value.text().len] } == 0
	assert region.used() - before < 65536 + 256
	assert memory.bytes.len == 0
}
