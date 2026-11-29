module scheme

// Common-cursor transcoders must seek in raw bytes, including when the source
// reports exact positions larger than a machine integer. Fixtures deliberately
// prefetch beyond the visible character and retain spare writable capacity.
const cap_fixture = '
(define cap-at 0) (define cap-end (bytevector-length cap-initial))
(define cap-data (make-bytevector 128 46))
(bytevector-copy! cap-data 0 cap-initial)
(define cap-reads 0) (define cap-writes 0) (define cap-gets 0) (define cap-sets 0)
(define cap-closes 0) (define cap-fail-set #f) (define cap-last-set #f)
(define (cap-rx b s n)
 (set! cap-reads (+ cap-reads 1))
 (let ((count (min n cap-stride (- cap-end cap-at))))
  (bytevector-copy! b s cap-data cap-at (+ cap-at count))
  (set! cap-at (+ cap-at count)) count))
(define (cap-tx b s n)
 (set! cap-writes (+ cap-writes 1))
 (bytevector-copy! cap-data cap-at b s (+ s n))
 (set! cap-at (+ cap-at n)) (set! cap-end (max cap-end cap-at)) n)
(define (cap-get) (set! cap-gets (+ cap-gets 1)) (+ cap-origin cap-at))
(define (cap-set pos)
 (set! cap-sets (+ cap-sets 1))
 (if cap-fail-set (car 0)
  (begin (set! cap-last-set pos) (set! cap-at (- pos cap-origin)))) (values 1 2))
(define (cap-close) (set! cap-closes (+ cap-closes 1)))'

fn cap_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn cap_expect(mut vm VM, source string, expected string) {
	actual := write(cap_eval(mut vm, source)) or { panic(err.msg()) }
	// Keep the oracle in production builds too: V -prod removes assert.
	if actual != expected { panic('${source}: expected ${expected}, got ${actual}') }
}

fn cap_setup(mut vm VM, bytes []u8, codec CodecKind, eol EolStyle, mode ErrorHandlingMode,
	stride int, size int, huge bool, getter bool, setter bool, anchored bool) Value {
	vm.define('cap-initial', bytevector(bytes)) or { panic(err.msg()) }
	vm.define('cap-stride', integer(stride)) or { panic(err.msg()) }
	cap_eval(mut vm, '(define cap-origin ${if huge { '(expt 2 100)' } else { '0' }})')
	cap_eval(mut vm, cap_fixture)
	binary := vm.make_custom_binary_input_output_port('positioned attached',
		vm.lookup('cap-rx') or { panic(err.msg()) }, vm.lookup('cap-tx') or { panic(err.msg()) },
		if getter { vm.lookup('cap-get') or { panic(err.msg()) } } else { boolean(false) },
		if setter { vm.lookup('cap-set') or { panic(err.msg()) } } else { boolean(false) },
		vm.lookup('cap-close') or { panic(err.msg()) },
		read_size: size
	) or { panic(err.msg()) }
	if anchored {
		vm.set_port_position(binary, vm.lookup('cap-origin') or { panic(err.msg()) }) or { panic(err.msg()) }
	}
	p := vm.transcoded_port(binary, transcoder_value(codec, eol, mode)) or { panic(err.msg()) }
	vm.define('cap-p', p) or { panic(err.msg()) }
	return p
}

fn test_custom_attached_position_utf8_common_cursor_uses_exact_raw_endpoint() {
	for huge in [false, true] {
		for stride in [1, 2, 4096] {
			for size in [1, 4, 4096] {
				mut vm := new()
				p := cap_setup(mut vm, 'A¢BCD'.bytes(), .utf8, .none, .raise, stride, size, huge, true, true, false)
				cap_expect(mut vm, '(list (char->integer (get-char cap-p)) (char->integer (get-char cap-p)))', '(65 162)')
				cap_eval(mut vm, '(put-string cap-p "Z")')
				cap_expect(mut vm, '(list cap-at (bytevector-copy cap-data 0 6) (char->integer (get-char cap-p)))', '(4 #u8(65 194 162 90 67 68) 67)')
				vm.close_port(p) or { panic(err.msg()) }
				cap_expect(mut vm, 'cap-closes', '1')
			}
		}
	}
}

fn test_custom_attached_position_utf16_counts_raw_bytes_and_clears_codec_carry() {
	for initial in [[u8(9), 5, 0, 66, 0, 67], [u8(0xd8), 0, 0, 66, 0, 67]] {
		for stride in [1, 2, 4096] {
			mut vm := new()
			p := cap_setup(mut vm, initial, .utf16, .none, .replace, stride, 4096, true, true, true, false)
			cap_expect(mut vm, '(char->integer (get-char cap-p))', if initial[0] == 9 {
				'2309'
			} else {
				'65533'
			})
			cap_eval(mut vm, '(put-string cap-p "Z")')
			cap_expect(mut vm, '(list cap-at (bytevector-copy cap-data 2 6) (char->integer (get-char cap-p)))', '(4 #u8(0 90 0 67) 67)')
			vm.close_port(p) or { panic(err.msg()) }
		}
	}
}

fn test_custom_attached_position_newline_fold_retains_cr_and_queued_scalar_boundaries() {
	for initial in [[u8(13), 66, 67], [u8(13), 10, 66, 67], [u8(13), 255, 66, 67]] {
		for stride in [1, 2, 4096] {
			mut vm := new()
			p := cap_setup(mut vm, initial, .utf8, .lf, .ignore, stride, 4096, true, true, true, false)
			cap_expect(mut vm, '(char->integer (get-char cap-p))', '10')
			cap_eval(mut vm, '(put-string cap-p "X")')
			if initial[1] == 10 {
				cap_expect(mut vm, '(list cap-at (bytevector-copy cap-data 0 4) (char->integer (get-char cap-p)))', '(3 #u8(13 10 88 67) 67)')
			} else if initial[1] == 255 {
				cap_expect(mut vm, '(list cap-at (bytevector-copy cap-data 0 4) (char->integer (get-char cap-p)))', '(2 #u8(13 88 66 67) 66)')
			} else {
				cap_expect(mut vm, '(list cap-at (bytevector-copy cap-data 0 3) (char->integer (get-char cap-p)))', '(2 #u8(13 88 67) 67)')
			}
			vm.close_port(p) or { panic(err.msg()) }
		}
	}
}

fn test_custom_attached_position_halfclose_rewinds_peek_without_reopening_input() {
	mut vm := new()
	p := cap_setup(mut vm, 'ABC'.bytes(), .utf8, .none, .raise, 4096, 4096, true, true, true, false)
	cap_expect(mut vm, '(char->integer (peek-char cap-p))', '65')
	vm.close_input_port(p) or { panic(err.msg()) }
	cap_expect(mut vm, '(list cap-at cap-closes (input-port-open? cap-p) (output-port-open? cap-p))', '(0 0 #f #t)')
	cap_eval(mut vm, '(put-string cap-p "Z")')
	cap_expect(mut vm, '(list cap-at (bytevector-copy cap-data 0 3))', '(1 #u8(90 66 67))')
	vm.close_port(p) or { panic(err.msg()) }
	cap_expect(mut vm, 'cap-closes', '1')
}

fn test_custom_attached_position_getter_only_rejects_rewind_without_losing_peek() {
	mut vm := new()
	p := cap_setup(mut vm, 'ABC'.bytes(), .utf8, .none, .raise, 4096, 4096, false, true, false, false)
	cap_expect(mut vm, '(char->integer (peek-char cap-p))', '65')
	if _ := vm.eval('(put-string cap-p "Z")') {
		panic('missing setter must prevent a rewind-dependent write')
	}
	if _ := vm.eval('(close-input-port cap-p)') {
		panic('missing setter must prevent a rewind-dependent input close')
	}
	cap_expect(mut vm, '(list cap-writes cap-sets (input-port-open? cap-p) (char->integer (get-char cap-p)))', '(0 0 #t 65)')
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_custom_attached_position_setter_only_retains_anchor_across_transfer() {
	mut vm := new()
	p := cap_setup(mut vm, 'ABC'.bytes(), .utf8, .none, .raise, 4096, 4096, true, false, true, true)
	cap_expect(mut vm, '(char->integer (get-char cap-p))', '65')
	cap_eval(mut vm, '(put-string cap-p "Z")')
	cap_expect(mut vm, '(list cap-at cap-gets (bytevector-copy cap-data 0 3) (= cap-last-set (+ cap-origin 1)))', '(2 0 #u8(65 90 67) #t)')
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_custom_attached_position_partial_and_consecutive_writes_resume_utf16_at_latest_boundary() {
	mut vm := new()
	vm.define('cap-initial', bytevector([u8(255), 254, 65, 0, 66, 0, 67, 0, 68, 0, 69, 0, 70, 0])) or { panic(err.msg()) }
	vm.define('cap-stride', integer(4096)) or { panic(err.msg()) }
	cap_eval(mut vm, '(define cap-origin (expt 2 100))' + cap_fixture)
	writer := cap_eval(mut vm, '(lambda (b s n) (cap-tx b s (min n 1)))')
	raw := vm.make_custom_binary_input_output_port('partial positioned UTF16',
		vm.lookup('cap-rx') or { panic(err.msg()) }, writer,
		vm.lookup('cap-get') or { panic(err.msg()) }, vm.lookup('cap-set') or { panic(err.msg()) },
		vm.lookup('cap-close') or { panic(err.msg()) },
		read_size: 4096
	) or { panic(err.msg()) }
	p := vm.transcoded_port(raw, transcoder_value(.utf16, .none, .raise)) or { panic(err.msg()) }
	vm.define('cap-p', p) or { panic(err.msg()) }
	cap_expect(mut vm, '(char->integer (get-char cap-p))', '65')
	cap_eval(mut vm, '(put-string cap-p "λ") (put-string cap-p "😀")')
	// Custom UTF16 output retains its established BE policy. Input must still
	// decode the untouched LE suffix using the BOM detected before the switch.
	cap_expect(mut vm, '(list cap-at cap-writes (bytevector-copy cap-data 0 14))',
		'(10 6 #u8(255 254 65 0 3 187 216 61 222 0 69 0 70 0))')
	cap_expect(mut vm, '(char->integer (get-char cap-p))', '69')
	cap_eval(mut vm, '(put-string cap-p "Z") (close-output-port cap-p)')
	cap_expect(mut vm, '(list cap-at cap-writes cap-closes (eof-object? (get-char cap-p)) (input-port-open? cap-p))',
		'(14 8 0 #t #t)')
	vm.close_input_port(p) or { panic(err.msg()) }
	cap_expect(mut vm, '(list cap-closes (bytevector-copy cap-data 0 14))',
		'(1 #u8(255 254 65 0 3 187 216 61 222 0 69 0 0 90))')
}
