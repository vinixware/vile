module scheme

fn typed_bytevector_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn test_bytevector_endianness_syntax_shadowing_hygiene_and_diagnostics() {
	mut vm := new()
	assert typed_bytevector_text(mut vm, '(list (endianness big) (endianness little) (let ((big 7)) (endianness big)))') == '(big little big)'
	assert typed_bytevector_text(mut vm, '(let ((endianness (lambda (x) (+ x 1)))) (endianness 41))') == '42'
	assert typed_bytevector_text(mut vm, '(define-syntax order (syntax-rules () ((_ x) (endianness little)))) (let ((endianness 8) (little 9)) (order 0))') == 'little'
	for source in ['(endianness)', '(endianness big little)', '(endianness 3)', '(endianness "big")',
		'(endianness middle)', 'endianness'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
	assert typed_bytevector_text(mut vm, '(list (endianness big) (+ 20 22))') == '(big 42)'
}

fn test_selected_bytevector_library_exports_pristine_binding_identity_and_conflicts() {
	mut vm := new()
	names := selected_library_export_names('bytevectors') or { panic('missing catalog') }
	assert names.split(' ').len == 58
	for name in ['make-bytevector', 'bytevector-copy!', 'utf8->string'] {
		assert name !in names.split(' ')
	}
	for collection in ['vile', 'rnrs'] {
		vm.eval('(import (prefix (${collection} bytevectors) b:))') or { panic(err.msg()) }
		for name in names.split(' ') {
			if name == 'endianness' { continue }
			assert eqv(vm.lookup(name) or { panic(err.msg()) }, vm.lookup('b:${name}') or { panic(err.msg()) }), name
		}
		assert typed_bytevector_text(mut vm, '(b:bytevector-u16-ref (bytevector 1 2) 0 (b:endianness big))') == '258'
	}
	original := vm.lookup('bytevector-u16-ref') or { panic(err.msg()) }
	vm.define('bytevector-u16-ref', integer(0)) or { panic(err.msg()) }
	vm.define('endianness', integer(99)) or { panic(err.msg()) }
	vm.eval('(import (rename (only (rnrs bytevectors) bytevector-u16-ref endianness) (bytevector-u16-ref load16) (endianness order16)))') or { panic(err.msg()) }
	assert eqv(original, vm.lookup('load16') or { panic(err.msg()) })
	assert typed_bytevector_text(mut vm, '(load16 (bytevector 1 2) 0 (order16 little))') == '513'
	assert typed_bytevector_text(mut vm, '(cond-expand ((library (vile bytevectors)) 42) (else 0))') == '42'
}

fn test_typed_stores_are_atomic_for_bounds_alignment_type_range_order_and_immutability() {
	mut vm := new()
	vm.eval('(define b (make-bytevector 16 42))') or { panic(err.msg()) }
	for operation in ['u16', 's16', 'u32', 's32', 'u64', 's64', 'ieee-single', 'ieee-double'] {
		for source in [
			"(bytevector-${operation}-set! b -1 1 'big)",
			"(bytevector-${operation}-set! b 16 1 'big)",
			"(bytevector-${operation}-set! b 0 #f 'big)",
			"(bytevector-${operation}-set! b 0 1 'middle)",
			'(bytevector-${operation}-set! b 0 1 #f)',
			'(bytevector-${operation}-native-set! b 1 1)',
			'(bytevector-${operation}-native-ref b 1)',
			"(bytevector-${operation}-ref b 0.0 'big)",
		] {
			if _ := vm.eval(source) {
				assert false, source
			}
			assert vm.lookup('b') or { panic(err.msg()) }.bytevector_pointer().bytes == []u8{len: 16, init: 42}, source
		}
	}
	for source in [
		"(bytevector-uint-set! b 0 -1 'big 4)",
		"(bytevector-sint-set! b 0 2147483648 'big 4)",
		"(bytevector-uint-set! b 0 1 'middle 4)",
		"(bytevector-uint-set! b 0 1 'big 0)",
		"(bytevector-uint-set! b 0 1 'big 17)",
		'(bytevector-s8-set! b 0 128)',
		'(bytevector-s8-set! b 0 -129)',
		"(bytevector-u64-set! b 0 18446744073709551616 'big)",
		"(bytevector-s64-set! b 0 -9223372036854775809 'big)",
		'(bytevector-s32-native-set! b 0 2147483648)',
		'(bytevector-s64-native-set! b 0 9223372036854775808)',
		'(bytevector-fill! b 256)',
		'(bytevector-fill! b -129)',
	] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.lookup('b') or { panic(err.msg()) }.bytevector_pointer().bytes == []u8{len: 16, init: 42}, source
	}
	vm.define('constant', literal_value(bytevector([]u8{len: 16, init: 42}))) or { panic(err.msg()) }
	for source in ["(bytevector-u16-set! constant 0 7 'big)",
		"(bytevector-uint-set! constant 0 7 'big 3)",
		"(bytevector-ieee-double-set! constant 0 7.0 'big)", '(bytevector-fill! constant 7)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.lookup('constant') or { panic(err.msg()) }.bytevector_pointer().bytes == []u8{len: 16, init: 42}
	}
	assert typed_bytevector_text(mut vm, '(+ 20 22)') == '42'
}

fn test_bytevector_list_validation_cycles_divisibility_and_small_canonical_results() {
	mut vm := new()
	for source in ["(u8-list->bytevector '(1 2 . 3))", "(u8-list->bytevector '(1 256))",
		"(sint-list->bytevector '(1 128) 'big 1)", "(uint-list->bytevector '(1 -1) 'big 3)",
		"(bytevector->uint-list (bytevector 1 2 3) 'big 2)",
		"(bytevector->sint-list (bytevector) 'big 0)",
		'(let ((x (list 1))) (set-cdr! x x) (u8-list->bytevector x))'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	// Three elements with width2 is legal: only the byte length must divide width.
	assert typed_bytevector_text(mut vm, "(uint-list->bytevector '(1 2 3) 'big 2)") == '#u8(0 1 0 2 0 3)'
	for n in ['0', '1', '9223372036854775807', '-9223372036854775808', '-129', '-1'] {
		value := vm.eval("(bytevector-sint-ref (sint-list->bytevector (list ${n}) 'little 257) 0 'little 257)") or { panic(err.msg()) }
		assert value.tag == .integer, n
		assert write(value) or { panic(err.msg()) } == n
	}
	for source in ["(bytevector-uint-ref (bytevector 128 0 0 0 0 0 0 0) 0 'big 8)",
		"(bytevector-u64-ref (bytevector 255 255 255 255 255 255 255 255) 0 'big)"] {
		assert vm.eval(source) or { panic(err.msg()) }.tag == .big_integer
	}
	assert typed_bytevector_text(mut vm, '(list (bytevector=? (bytevector) (bytevector)) (bytevector=? (bytevector 1) (bytevector 1)) (bytevector=? (bytevector 1) (bytevector 2)))') == '(#t #t #f)'
}

fn test_bytevector_alt_frontend_shared_codec_calls_and_endianness() {
	mut vm := new()
	result := vm.eval_alt('b := make-bytevector(9, 42)\nbytevector-u32-set!(b, 1, 16909060, endianness(big))\n[bytevector-u32-ref(b,1,endianness(big)), bytevector-u32-ref(b,1,endianness(little)), utf16->string(string->utf16("Aλ😀"), endianness(big))]') or { panic(err.msg()) }
	assert write(result) or { panic(err.msg()) } == '#(16909060 67305985 "Aλ😀")'
	assert vm.eval_alt('endianness(0)') == none
}

fn test_bytevector_native_catalog_arity_domains_and_width_ceiling() {
	mut vm := new()
	for index in 0 .. bytevector_typed_native_descriptors.len {
		descriptor := &bytevector_typed_native_descriptors[index]
		procedure := vm.lookup(descriptor.name) or { panic(err.msg()) }
		if descriptor.name == 'native-endianness' {
			result := vm.call(procedure, []) or { panic(err.msg()) }
			assert result.tag == .symbol
			assert result.text() == if bytevector_native_little() { 'little' } else { 'big' }
		} else {
			if _ := vm.call(procedure, []) {
				assert false, descriptor.name
			}
		}
		if _ := vm.call(procedure, []Value{len: 10, init: boolean(false)}) {
			assert false, descriptor.name
		}
	}
	assert bytevector_width(integer(arithmetic_max_bits / 8)) or { panic(err.msg()) } == 268435455
	for value in [integer(0), integer(-1), integer(268435456), real(2.0), boolean(false)] {
		if _ := bytevector_width(value) {
			assert false
		}
	}
	for source in [
		'(bytevector=? (bytevector) #f)',
		'(string->utf16 #f)',
		"(string->utf32 4 'big)",
		'(string->utf16 "A" \'middle)',
		'(utf16->string (bytevector) #f)',
		"(utf32->string #f 'big)",
		"(bytevector-uint-ref (bytevector 1 2) 0 'big 1.0)",
		"(bytevector-ieee-double-set! (make-bytevector 8) 0 1+2i 'big)",
		"(bytevector-ieee-double-set! (make-bytevector 8) 0 (expt 2 1100) 'big)",
	] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert vm.active.len == 0
	}
	assert typed_bytevector_text(mut vm, "(utf16->string (bytevector 254 255 0 65) 'big 1)") == '"﻿A"'
	assert typed_bytevector_text(mut vm, "(utf32->string (bytevector 0 0 254 255 0 0 0 65) 'big 'truthy)") == '"﻿A"'
}
