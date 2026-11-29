module scheme

fn bytes_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err}') }
}

fn bytes_error(mut vm VM, source string) {
	if result := vm.eval(source) {
		assert false, '${source}: ${result.kind()}'
	}
	assert vm.active.len == 0
}

fn test_bytevector_constructors_predicates_equality_printing_and_freshness() {
	mut vm := new()
	for source, expected in {
		'(bytevector)':                                                                                                                   '#u8()'
		'(bytevector 0 1 9 10 99 100 109 200 255)':                                                                                       '#u8(0 1 9 10 99 100 109 200 255)'
		'(make-bytevector 4 255)':                                                                                                        '#u8(255 255 255 255)'
		'(make-bytevector 3)':                                                                                                            '#u8(0 0 0)'
		'(bytevector-length (bytevector 1 2 3))':                                                                                         '3'
		'(bytevector-u8-ref (bytevector 4 255) 1)':                                                                                       '255'
		'(list (bytevector? (bytevector)) (vector? (bytevector)) (bytevector? (vector)))':                                                '(#t #f #f)'
		'(let ((a (bytevector 1 2))) (list (eqv? a a) (eqv? a (bytevector 1 2)) (equal? a (bytevector 1 2)) (equal? a (bytevector 1))))': '(#t #f #t #f)'
		'(equal? (list (bytevector 1 2)) (list (bytevector 1 2)))':                                                                       '#t'
	} {
		assert write(bytes_eval(mut vm, source)) or { panic(err) } == expected, source
	}
	bytes_eval(mut vm, '(define a (bytevector 1 2 3)) (define alias a)
	 (define copy (bytevector-copy a)) (bytevector-u8-set! a 1 255)')
	assert write(bytes_eval(mut vm, '(list a alias copy)')) or { panic(err) } == '(#u8(1 255 3) #u8(1 255 3) #u8(1 2 3))'
	assert display(bytes_eval(mut vm, '(bytevector 0 255)')) or { panic(err) } == '#u8(0 255)'
}

fn test_bytevector_copy_overlap_matches_independent_snapshot_for_every_small_range() {
	mut vm := new()
	copy_into := vm.lookup('bytevector-copy!') or { panic(err) }
	copy_slice := vm.lookup('bytevector-copy') or { panic(err) }
	original := [u8(0), 1, 2, 3, 4, 128, 255]
	for start in 0 .. original.len + 1 {
		for end in start .. original.len + 1 {
			for at in 0 .. original.len - (end - start) + 1 {
				value := bytevector(original)
				mut expected := original.clone()
				for i in 0 .. end - start { expected[at + i] = original[start + i] }
				result := vm.call(copy_into, [value, integer(at), value, integer(start), integer(end)]) or { panic(err) }
				assert result.tag == .unspecified
				assert value.bytevector_items() or { panic(err) } == expected
			}
			value := bytevector(original)
			result := vm.call(copy_slice, [value, integer(start), integer(end)]) or { panic(err) }
			assert result.bytevector_items() or { panic(err) } == original[start..end]
			assert !eqv(value, result)
		}
	}
	assert write(bytes_eval(mut vm, '(bytevector-copy (bytevector 1 2 3) 1)')) or { panic(err) } == '#u8(2 3)'
	assert write(bytes_eval(mut vm, '(define a (bytevector 0 0 0)) (bytevector-copy! a 1 (bytevector 9 8)) a')) or { panic(err) } == '#u8(0 9 8)'
}

fn test_bytevector_append_and_conversion_results_own_their_storage() {
	mut vm := new()
	assert write(bytes_eval(mut vm, '(bytevector-append)')) or { panic(err) } == '#u8()'
	bytes_eval(mut vm, '(define a (bytevector 1 2)) (define b (bytevector 3))
	 (define c (bytevector-append a (bytevector) b)) (bytevector-u8-set! a 0 9)
	 (bytevector-u8-set! c 2 8)')
	assert write(bytes_eval(mut vm, '(list a b c)')) or { panic(err) } == '(#u8(9 2) #u8(3) #u8(1 2 8))'
	bytes_eval(mut vm, r'(define s (string-copy "aλ😀")) (define b (string->utf8 s))
	 (define decoded (utf8->string b)) (string-set! s 0 #\z) (bytevector-u8-set! b 0 120)')
	assert bytes_eval(mut vm, 'decoded').text() == 'aλ😀'
	assert bytes_eval(mut vm, '(utf8->string b)').text() == 'xλ😀'
	bytes_eval(mut vm, r'(string-set! decoded 0 #\b)')
	assert bytes_eval(mut vm, '(utf8->string b)').text() == 'xλ😀'
}

fn test_utf8_bytevector_conversions_cover_scalar_boundaries_nul_and_all_ranges() {
	mut vm := new()
	to_bytes := vm.lookup('string->utf8') or { panic(err) }
	to_string := vm.lookup('utf8->string') or { panic(err) }
	chars := [rune(0), 0x7f, 0x80, 0x7ff, 0x800, 0xd7ff, 0xe000, 0xfeff, 0xffff, 0x10000, 0x10ffff]
	text := chars.string()
	value := string_value(text)
	mut boundaries := [0]
	mut offset := 0
	for ch in chars {
		offset += ch.str().len
		boundaries << offset
	}
	for start in 0 .. chars.len + 1 {
		for end in start .. chars.len + 1 {
			encoded := vm.call(to_bytes, [value, integer(start), integer(end)]) or { panic(err) }
			expected := chars[start..end].string()
			assert encoded.bytevector_items() or { panic(err) } == expected.bytes()
			assert vm.call(to_string, [encoded]) or { panic(err) }.text() == expected
		}
	}
	all_bytes := bytevector(text.bytes())
	for start in 0 .. text.len + 1 {
		for end in start .. text.len + 1 {
			if decoded := vm.call(to_string, [all_bytes, integer(start), integer(end)]) {
				assert start == end || (start in boundaries && end in boundaries), '${start}..${end}'
				assert decoded.text() == text[start..end]
				assert decoded.string_pointer().length == decoded.text().runes().len
			} else {
				assert start != end && (start !in boundaries || end !in boundaries), '${start}..${end}: ${err}'
				assert err.msg().contains('UTF-8'), err.msg()
			}
		}
	}
	assert write(bytes_eval(mut vm, '(string->utf8 "λ")')) or { panic(err) } == '#u8(206 187)'
	assert bytes_eval(mut vm, '(utf8->string (bytevector 239 187 191 65))').text() == '\ufeffA'
}

fn test_utf8_conversion_rejects_malformed_overlong_surrogate_and_truncated_bytes() {
	mut vm := new()
	decode := vm.lookup('utf8->string') or { panic(err) }
	for bad in [
		[u8(0x80)],
		[u8(0xc0), 0xaf],
		[u8(0xc1), 0xbf],
		[u8(0xc2)],
		[u8(0xc2), 0x41],
		[u8(0xe0), 0x80, 0x80],
		[u8(0xe2), 0x82],
		[u8(0xed), 0xa0, 0x80],
		[u8(0xed), 0xbf, 0xbf],
		[u8(0xf0), 0x80, 0x80, 0x80],
		[u8(0xf0), 0x9f, 0x98],
		[u8(0xf4), 0x90, 0x80, 0x80],
		[u8(0xf5), 0x80, 0x80, 0x80],
		[u8(0xff)],
	] {
		if _ := vm.call(decode, [bytevector(bad)]) {
			assert false, '${bad}'
		} else {
			assert err.msg().contains('UTF-8')
		}
	}
	vm.define('invalid-host-string', string_value([u8(0xff)].bytestr())) or { panic(err) }
	bytes_error(mut vm, '(string->utf8 invalid-host-string)')
}

fn test_bytevector_mutations_validate_all_arguments_before_changing_values() {
	mut vm := new()
	bytes_eval(mut vm, '(define a (bytevector 1 2 3))')
	for source in ['(bytevector-u8-set! a -1 4)', '(bytevector-u8-set! a 3 4)',
		'(bytevector-u8-set! a 0 -1)', '(bytevector-u8-set! a 0 256)', '(bytevector-u8-set! a 0 1.0)',
		'(bytevector-copy! a -1 a)', '(bytevector-copy! a 2 a)', '(bytevector-copy! a 0 a 2 1)',
		'(bytevector-copy! a 0 a 0 4)', '(bytevector-copy! a 0 a 1.0)', '(bytevector-copy! a 0 #f)',
		'(bytevector-copy a -1)', '(bytevector-copy a 0 4)', '(bytevector-u8-ref a -1)',
		'(bytevector-u8-ref a 3)', '(bytevector-u8-ref a 1.0)', '(bytevector 1 #f)', '(bytevector 256)',
		'(make-bytevector -1)', '(make-bytevector 1.0)', '(make-bytevector 0 -1)',
		'(bytevector-append a #f)', '(bytevector-length #f)', '(string->utf8 #f)', '(utf8->string a -1)',
		'(utf8->string a 0 4)', '(bytevector?)', '(bytevector-copy!)', '(bytevector-u8-set! a 0)',
		'(utf8->string a 0 1 2)', '(make-bytevector 1 2 3)'] {
		bytes_error(mut vm, source)
		assert bytes_eval(mut vm, 'a').bytevector_items() or { panic(err) } == [u8(1), 2, 3]
	}
	constant := literal_value(bytevector([u8(1), 2, 3]))
	vm.define('constant', constant) or { panic(err) }
	for source in ['(bytevector-u8-set! constant 0 9)', '(bytevector-copy! constant 0 a)',
		'(bytevector-copy! constant 3 a 0 0)'] {
		bytes_error(mut vm, source)
	}
	assert bytes_eval(mut vm, '(bytevector-copy constant)').bytevector_items() or { panic(err) } == [
		u8(1),
		2,
		3,
	]
}

fn test_bytevector_host_containers_frontend_calls_shadowing_and_gc() {
	mut original := [u8(0), 128, 255]
	value := bytevector(original)
	original[0] = 99
	mut extracted := value.bytevector_items() or { panic(err) }
	extracted[1] = 99
	unsafe {
		original.free()
		extracted.free()
	}
	gc_collect()
	assert value.bytevector_items() or { panic(err) } == [u8(0), 128, 255]
	mut vm := new()
	vm.define('bytes', value) or { panic(err) }
	assert vm.eval_alt('bytevector-u8-set!(bytes,0,42)\nbytevector-u8-ref(bytes,0)') or { panic(err) }.as_integer() or { panic(err) } == 42
	assert vm.eval_alt('utf8->string(string->utf8("λ😀"))') or { panic(err) }.text() == 'λ😀'
	assert bytes_eval(mut vm, '(let ((bytevector +)) (bytevector 20 22))').as_integer() or { panic(err) } == 42
	for source in ['(begin\n (bytevector-u8-ref bytes 9))', '(begin\n (utf8->string (bytevector 255)))'] {
		if _ := vm.eval(source) {
			assert false
		} else {
			assert err is EvalError
			if err is EvalError {
				assert err.line == 2
			}
		}
	}
	bytes_eval(mut vm, '(define saved #f) (define p (bytevector 0))
	 (call/cc (lambda (k) (set! saved k) 0)) (bytevector-u8-set! p 0 (+ 1 (bytevector-u8-ref p 0)))')
	for _ in 0 .. 3 {
		gc_collect()
		vm.call(vm.lookup('saved') or { panic(err) }, [integer(0)]) or { panic(err) }
	}
	assert bytes_eval(mut vm, '(bytevector-u8-ref p 0)').as_integer() or { panic(err) } == 4
}

fn test_bytevector_snapshots_copy_live_bytes_without_retaining_source_capacity() {
	mut host := []u8{cap: 100000}
	host << [u8(1), 2, 3]
	value := bytevector(host)
	assert value.bytevector_pointer().bytes.cap == 3
	mut vm := new()
	input := vm.open_input_bytevector(value) or { panic(err) }
	assert input.input_pointer().buffer.cap == 3
	out := vm.open_output_bytevector() or { panic(err) }
	vm.write_bytevector(out, value, 0, 3) or { panic(err) }
	snapshot := vm.get_output_bytevector(out) or { panic(err) }
	assert snapshot.bytevector_pointer().bytes.cap == 3
	assert snapshot.bytevector_items() or { panic(err) } == [u8(1), 2, 3]
	// Mutating either source after the snapshots cannot change captured bytes.
	host[0] = 99
	vm.define('value', value) or { panic(err) }
	bytes_eval(mut vm, '(bytevector-u8-set! value 1 99)')
	assert vm.read_bytevector(input, 3) or { panic(err) }.bytevector_items() or { panic(err) } == [
		u8(1),
		2,
		3,
	]
	assert snapshot.bytevector_items() or { panic(err) } == [u8(1), 2, 3]
}
