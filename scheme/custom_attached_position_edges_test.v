module scheme

// Common-cursor transcoders must seek in raw bytes, including when the source
// reports exact positions larger than a machine integer. Fixtures deliberately
// prefetch beyond the visible character and retain spare writable capacity.
const cpe_fixture = '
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

fn cpe_eval(mut vm VM, source string) Value {
	return vm.eval(source) or { panic('${source}: ${err.msg()}') }
}

fn cpe_expect(mut vm VM, source string, expected string) {
	actual := write(cpe_eval(mut vm, source)) or { panic(err.msg()) }
	// Keep the oracle in production builds too: V -prod removes assert.
	if actual != expected { panic('${source}: expected ${expected}, got ${actual}') }
}

fn cpe_setup(mut vm VM, bytes []u8, codec CodecKind, eol EolStyle, mode ErrorHandlingMode,
	stride int, size int, huge bool, getter bool, setter bool, anchored bool) Value {
	vm.define('cap-initial', bytevector(bytes)) or { panic(err.msg()) }
	vm.define('cap-stride', integer(stride)) or { panic(err.msg()) }
	cpe_eval(mut vm, '(define cap-origin ${if huge { '(expt 2 100)' } else { '0' }})')
	cpe_eval(mut vm, cpe_fixture)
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

fn test_attached_unknown_setter_only_allows_no_rewind_and_observed_eof_in_both_frontends() {
	for alt in [false, true] {
		mut vm := new()
		p := cpe_setup(mut vm, 'ABC'.bytes(), .utf8, .none, .raise, 1, 1, false, false, true, false)
		cpe_expect(mut vm, '(char->integer (get-char cap-p))', '65')
		if alt {
			vm.eval_alt('put-string(cap-p,"Z")') or { panic(err.msg()) }
		} else {
			cpe_eval(mut vm, '(put-string cap-p "Z")')
		}
		cpe_expect(mut vm, '(char->integer (get-char cap-p))', '67')
		cpe_eval(mut vm, '(put-string cap-p "Q")')
		cpe_expect(mut vm, '(eof-object? (get-char cap-p))', '#t')
		cpe_eval(mut vm, '(put-string cap-p "R")')
		cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 5) cap-at cap-gets cap-sets)', '(#u8(65 90 67 81 82) 5 0 0)')
		vm.close_port(p) or { panic(err.msg()) }
	}
}

fn test_attached_unknown_setter_only_rejects_unread_rewind_then_allows_fully_consumed_input() {
	mut vm := new()
	p := cpe_setup(mut vm, 'ABC'.bytes(), .utf8, .none, .raise, 4096, 4096, false, false, true, false)
	cpe_expect(mut vm, '(char->integer (get-char cap-p))', '65')
	if _ := vm.eval('(put-string cap-p "Z")') { panic('unknown rewind target was invented') }
	cpe_expect(mut vm, '(list cap-writes cap-sets (get-string-n cap-p 2))', '(0 0 "BC")')
	cpe_eval(mut vm, '(put-string cap-p "Z")')
	cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 4) cap-at cap-gets cap-sets)', '(#u8(65 66 67 90) 4 0 0)')
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_attached_ignored_eof_suffix_moves_only_after_public_eof_observation() {
	for operation in ['(get-char cap-p)', '(get-string-n cap-p 1)', '(get-string-n cap-p 2)',
		'(get-string-all cap-p)', '(read-line cap-p)'] {
		mut vm := new()
		p := cpe_setup(mut vm, [u8(13), 255], .utf8, .lf, .ignore, 4096, 4096, true, true, true, false)
		cpe_eval(mut vm, operation)
		cpe_eval(mut vm, '(put-string cap-p "X")')
		if operation in ['(get-string-n cap-p 2)', '(get-string-all cap-p)'] {
			cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 3) cap-at cap-sets)', '(#u8(13 255 88) 3 0)')
		} else {
			cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 2) cap-at (= cap-last-set (+ cap-origin 1)))', '(#u8(13 88) 2 #t)')
		}
		vm.close_port(p) or { panic(err.msg()) }
	}
	mut vm := new()
	p := cpe_setup(mut vm, [u8(13), 255], .utf8, .lf, .ignore, 4096, 4096, true, true, true, false)
	cpe_expect(mut vm, '(char->integer (get-char cap-p))', '10')
	cpe_expect(mut vm, '(eof-object? (peek-char cap-p))', '#t')
	cpe_eval(mut vm, '(put-string cap-p "X")')
	cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 3) cap-at cap-sets)', '(#u8(13 255 88) 3 0)')
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_attached_observed_bom_and_raised_error_commit_in_order_before_output() {
	mut vm := new()
	p := cpe_setup(mut vm, [u8(0xfe), 0xff, 0xd8, 0, 0, 66], .utf16, .none, .raise, 4096, 4096, true, true, true, false)
	if _ := vm.read_char(p) { panic('missing malformed surrogate error') }
	cpe_eval(mut vm, '(put-string cap-p "Z")')
	cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 6) cap-at (= cap-last-set (+ cap-origin 4)))', '(#u8(254 255 216 0 0 90) 6 #t)')
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_attached_failed_setter_preserves_decoded_lookahead_and_actual_cursor_can_be_recovered() {
	mut vm := new()
	p := cpe_setup(mut vm, 'ABC'.bytes(), .utf8, .none, .raise, 4096, 4096, true, true, true, false)
	cpe_expect(mut vm, '(char->integer (get-char cap-p))', '65')
	cpe_eval(mut vm, '(set! cap-fail-set #t)')
	if _ := vm.eval('(put-string cap-p "Z")') { panic('failed setter allowed writer') }
	cpe_expect(mut vm, '(list cap-writes (get-string-n cap-p 2) (input-port-open? cap-p) (output-port-open? cap-p))', '(0 "BC" #t #t)')
	cpe_eval(mut vm, '(set! cap-fail-set #f) (put-string cap-p "Z")')
	cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 4) cap-at)', '(#u8(65 66 67 90) 4)')
	vm.close_port(p) or { panic(err.msg()) }
}

fn test_attached_boolean_probe_prefix_maps_back_to_first_unread_raw_byte() {
	mut vm := new()
	p := cpe_setup(mut vm, '#falsX'.bytes(), .utf8, .none, .raise, 1, 1, true, true, true, false)
	cpe_expect(mut vm, '(get-datum cap-p)', '#f')
	cpe_eval(mut vm, '(put-string cap-p "Z")')
	cpe_expect(mut vm, '(list (bytevector-copy cap-data 0 6) cap-at (= cap-last-set (+ cap-origin 2)))', '(#u8(35 102 90 108 115 88) 3 #t)')
	vm.close_port(p) or { panic(err.msg()) }
}
