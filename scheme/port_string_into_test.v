module scheme

import arena

fn string_into_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

@[heap]
struct StringIntoChunkReader {
	bytes []u8
mut:
	position int
	calls    int
}

fn (mut source StringIntoChunkReader) read(mut bytes []u8) !int {
	source.calls++
	count := int_min(int_min(2, bytes.len), source.bytes.len - source.position)
	for i in 0 .. count { bytes[i] = source.bytes[source.position + i] }
	source.position += count
	return count
}

fn test_get_string_into_overwrites_character_ranges_without_changing_length_or_aliases() {
	mut vm := new()
	target := string_value('AλλZ')
	snapshot := target.as_string() or { panic(err.msg()) }
	port := vm.open_input_string('😀é') or { panic(err.msg()) }
	vm.define('target', target) or { panic(err.msg()) }
	vm.define('input', port) or { panic(err.msg()) }
	assert string_into_text(mut vm, '(define alias target)
	 (list (get-string-n! input target 1 3) alias (string-length target)
	       (eq? target alias) (eof-object? (get-string-n! input target 0 1)))') == '(2 "A😀éZ" 4 #t #t)'
	assert snapshot == 'AλλZ'
	assert target.as_string() or { panic(err.msg()) } == 'A😀éZ'
}

fn test_get_string_into_zero_eof_invalid_ranges_and_literals_do_not_change_target() {
	mut vm := new()
	target := string_value('ABCD')
	mut reader := &StringIntoChunkReader{ bytes: 'XY'.bytes() }
	port := vm.input_port(reader) or { panic(err.msg()) }
	assert (vm.read_string_into(port, target, 4, 0) or { panic(err.msg()) }).whole() == 0
	assert reader.calls == 0
	for start, count in {
		-1: 1
		3:  2
		5:  0
		0:  -1
	} {
		if _ := vm.read_string_into(port, target, start, count) {
			assert false
		}
	}
	assert reader.calls == 0
	literal := vm.eval('"immutable"') or { panic(err.msg()) }
	if _ := vm.read_string_into(port, literal, 0, 1) {
		assert false
	}
	assert reader.calls == 0
	assert target.as_string() or { panic(err.msg()) } == 'ABCD'
	assert (vm.read_string_into(port, target, 1, 2) or { panic(err.msg()) }).whole() == 2
	assert target.as_string() or { panic(err.msg()) } == 'AXYD'
	assert (vm.read_string_into(port, target, 0, 1) or { panic(err.msg()) }).tag == .eof
	assert target.as_string() or { panic(err.msg()) } == 'AXYD'
}

fn test_get_string_into_grows_for_wider_characters_and_retains_the_suffix() {
	mut vm := new()
	target := string_value('x123456y')
	port := vm.open_input_string('😀😀\x00😀😀😀') or { panic(err) }
	assert (vm.read_string_into(port, target, 1, 6) or { panic(err) }).whole() == 6
	text := target.text()
	assert text == 'x😀😀\x00😀😀😀y'
	assert unsafe { text.str[text.len] } == 0
}

@[heap]
struct GetPutMutatingReader {
	vm &VM
mut:
	changed  bool
	finished bool
}

fn (mut source GetPutMutatingReader) read(mut bytes []u8) !int {
	if source.finished { return 0 }
	if !source.changed {
		source.changed = true
		source.vm.eval('(string-set! target 0 (integer->char 33))')!
		gc_collect()
	}
	if bytes.len < 2 { return failure('test reader needs two bytes') }
	bytes[0] = `X`
	bytes[1] = `Y`
	source.finished = true
	return 2
}

fn test_get_string_into_reentrant_target_mutation_is_preserved_and_port_unlocks() {
	mut vm := new()
	target := string_value('ABCD')
	vm.define('target', target) or { panic(err.msg()) }
	port := vm.input_port(&GetPutMutatingReader{ vm: vm }) or { panic(err.msg()) }
	if _ := vm.read_string_into(port, target, 1, 2) {
		assert false
	} else {
		assert err.msg().contains('string target changed during input')
	}
	assert target.as_string() or { panic(err.msg()) } == '!BCD'
	assert !port.input_pointer().busy
	assert vm.active.len == 0
	assert (vm.read_char(port) or { panic(err.msg()) }).tag == .eof
}

fn test_get_string_into_decoding_failure_does_not_publish_an_incomplete_replacement() {
	mut vm := new()
	target := string_value('ABCD')
	port := vm.input_port(&StringIntoChunkReader{ bytes: [u8(88), 255] }) or { panic(err.msg()) }
	if _ := vm.read_string_into(port, target, 1, 2) {
		assert false
	} else {
		assert err.msg().contains('UTF-8')
	}
	assert target.as_string() or { panic(err.msg()) } == 'ABCD'
	assert !port.input_pointer().busy
}

fn test_get_string_into_allocates_one_final_utf8_buffer_without_an_intermediate_string() {
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	mut vm := new()
	target := string_value('a'.repeat(1024))
	port := vm.open_input_string('x'.repeat(128)) or { panic(err.msg()) }
	before := region.used()
	assert (vm.read_string_into(port, target, 512, 128) or { panic(err.msg()) }).whole() == 128
	allocated := region.used() - before
	assert allocated >= 1024 && allocated <= 1280, 'allocated ${allocated} bytes'
	assert target.as_string() or { panic(err.msg()) } == 'a'.repeat(512) + 'x'.repeat(128) + 'a'.repeat(384)
}
