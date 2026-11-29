module scheme

import arena
import math.big

fn test_bytevector_codec_and_big_integer_exports_survive_nested_arenas_and_free() {
	mut outer := arena.new()
	mut inner := arena.new()
	outer.push()
	mut vm := new()
	source := string_value('Aλ😀\x00'.repeat(200))
	inner.push()
	encoded := vm.call(vm.lookup('string->utf16') or { panic(err.msg()) }, [source]) or { panic(err.msg()) }
	decoded := vm.call(vm.lookup('utf16->string') or { panic(err.msg()) }, [encoded,
		text_value(.symbol, 'big')]) or { panic(err.msg()) }
	number := vm.eval("(bytevector-sint-ref (sint-list->bytevector (list (- (expt 2 2048))) 'little 257) 0 'little 257)") or { panic(err.msg()) }
	assert inner.owns(encoded.pointer()) && inner.owns(encoded.bytevector_pointer().bytes.data)
	assert inner.owns(decoded.pointer()) && inner.owns(decoded.text().str)
	inner.pop()
	exported_bytes := encoded.bytevector_items() or { panic(err.msg()) }
	exported_text := decoded.as_string() or { panic(err.msg()) }
	exported_number := number.as_big_integer() or { panic(err.msg()) }
	inner.free()
	assert exported_text == source.text()
	assert exported_bytes.len == 2000
	assert exported_number == big.integer_from_int(2).pow(2048).neg()
	// Returned exports belong to the outer region; snapshot again before freeing it.
	outer.pop()
	final_bytes := exported_bytes.clone()
	final_text := exported_text.clone()
	final_number := exported_number + big.zero_int
	outer.free()
	assert final_text == 'Aλ😀\x00'.repeat(200)
	assert final_bytes.len == 2000
	assert final_number.str() == '-32317006071311007300714876688669951960444102669715484032130345427524655138867890893197201411522913463688717960921898019494119559150490921095088152386448283120630877367300996091750197750389652106796057638384067568276792218642619756161838094338476170470581645852036305042887575891541065808607552399123930385521914333389668342420684974786564569494856176035326322058077805659331026192708460314150258592864177116725943603718461857357598351152301645904403697613233287231227125684710820209725157101726931323469678542580656697935045997268352998638215525166389437335543602135433229604645318478604952148193555853611059596230656'
	unsafe {
		final_bytes.free()
		final_text.free()
	}
}

fn test_bytevector_conversions_own_outputs_and_malformed_host_text_uses_v_replacement() {
	mut vm := new()
	input := literal_value(string_value('Aλ😀'))
	order := text_value(.symbol, 'little')
	encoded := vm.call(vm.lookup('string->utf32') or { panic(err.msg()) }, [input, order]) or { panic(err.msg()) }
	decoded := vm.call(vm.lookup('utf32->string') or { panic(err.msg()) }, [encoded, order]) or { panic(err.msg()) }
	assert !encoded.read_only && !decoded.read_only
	vm.call(vm.lookup('bytevector-u8-set!') or { panic(err.msg()) }, [encoded, integer(0), integer(66)]) or { panic(err.msg()) }
	assert decoded.text() == 'Aλ😀' && input.text() == 'Aλ😀'
	for bits in [16, 32] {
		malformed := string_value([u8(0xff), 0xe2, 0x82, 65].bytestr())
		bytes := vm.call(vm.lookup('string->utf${bits}') or { panic(err.msg()) }, [
			malformed,
			order,
		]) or { panic(err.msg()) }
		result := vm.call(vm.lookup('utf${bits}->string') or { panic(err.msg()) }, [
			bytes,
			order,
		]) or { panic(err.msg()) }
		assert result.text() == '���A'
		assert result.string_pointer().length == 4
	}
	if _ := vm.call(vm.lookup('utf8->string') or { panic(err.msg()) }, [bytevector([u8(255)])]) {
		assert false
	}
}

fn bytevector_host_reentry(mut vm VM, args []Value) !Value {
	return vm.call(vm.lookup('bytevector-sint-ref')!, args)
}

fn test_bytevector_native_ownership_tail_calls_continuations_and_source_lifetimes() {
	mut vm := new_with_options(Options{ max_steps: 0, max_frames: 32 }) or { panic(err.msg()) }
	vm.register('host-read-integer', bytevector_host_reentry) or { panic(err.msg()) }
	mut source := '(define (read-one b) (host-read-integer b 0 (endianness little) 3))'.clone()
	vm.eval(source) or { panic(err.msg()) }
	unsafe { source.free() }
	gc_collect()
	assert vm.eval('(read-one (bytevector 42 0 0))') or { panic(err.msg()) }.whole() == 42
	assert vm.eval('(let loop ((n 10000) (b (bytevector 42 0 0))) (if (= n 0) (read-one b) (loop (- n 1) b)))') or { panic(err.msg()) }.whole() == 42
	vm.eval('(define saved #f) (define b (bytevector 0 0 0)) (bytevector-uint-set! b 0 (call/cc (lambda (k) (set! saved k) 42)) (endianness little) 3)') or { panic(err.msg()) }
	assert vm.eval('(bytevector-uint-ref b 0 (endianness little) 3)') or { panic(err.msg()) }.whole() == 42
	vm.eval('(saved 70000)') or { panic(err.msg()) }
	assert vm.eval('(bytevector-uint-ref b 0 (endianness little) 3)') or { panic(err.msg()) }.whole() == 70000
	vm.eval('(saved 17)') or { panic(err.msg()) }
	assert vm.eval('(bytevector-uint-ref b 0 (endianness little) 3)') or { panic(err.msg()) }.whole() == 17
	mut other := new()
	if _ := other.call(vm.lookup('string->utf16') or { panic(err.msg()) }, [string_value('A')]) {
		assert false
	}
}
