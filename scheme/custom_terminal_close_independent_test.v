module scheme

// Read-only102 audit oracle. No production edits, compiler or execution.
// Open-port private continuation replay is deliberately NOT constrained here.
fn ccxt_review_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn ccxt_review_original(mut _vm VM, _args []Value) !Value {
	return failure('ccxt-terminal-writer')
}

fn ccxt_review_secondary(mut _vm VM, _args []Value) !Value {
	return failure('ccxt-terminal-closer')
}

fn ccxt_review_case(combined bool, closer_fails bool) {
	mut vm := new()
	vm.register('ccxt-original', ccxt_review_original) or { panic(err.msg()) }
	vm.register('ccxt-secondary', ccxt_review_secondary) or { panic(err.msg()) }
	constructor := if combined { 'make-custom-binary-input/output-port' } else { 'make-custom-binary-output-port' }
	reader := if combined { '(lambda (b s n) 0)' } else { '' }
	close_error := if closer_fails { '(ccxt-secondary)' } else { '(values 1 2)' }
	vm.eval('(define ccxt-sink (open-output-bytevector))
 (define ccxt-requests 0) (define ccxt-closes 0) (define ccxt-physical-closed #f)
 (define ccxt-prefix #t) (define ccxt-fail #f) (define ccxt-capture #f) (define ccxt-saved #f)
 (define ccxt-raw (${constructor} "terminal-close" ${reader}
  (lambda (b s n) (set! ccxt-requests (+ ccxt-requests 1))
   (cond (ccxt-physical-closed (ccxt-secondary))
    (ccxt-prefix (set! ccxt-prefix #f) (set! ccxt-fail #t)
     (put-bytevector ccxt-sink b s 1) 1)
    (ccxt-capture (set! ccxt-capture #f)
     (call/cc (lambda (k) (set! ccxt-saved k) (ccxt-original))))
    (ccxt-fail (ccxt-original))
    (else (put-bytevector ccxt-sink b s n) n))) #f #f
  (lambda () (set! ccxt-closes (+ ccxt-closes 1))
   (set! ccxt-physical-closed #t) ${close_error})))
 (define ccxt-p (transcoded-port ccxt-raw (make-transcoder (utf-8-codec) (eol-style none))))') or { panic(err.msg()) }
	if _ := vm.eval('(put-string ccxt-p "λ")') { assert false }
	else { assert err.msg().contains('ccxt-terminal-writer'), err.msg() }
	assert ccxt_review_eval(mut vm, '(list (get-output-bytevector ccxt-sink) ccxt-closes)') == '(#u8(206) 0)'
	if combined {
		if _ := vm.eval('(close-output-port ccxt-p)') { assert false }
		else { assert err.msg().contains('ccxt-terminal-writer'), err.msg() }
		assert ccxt_review_eval(mut vm, 'ccxt-closes') == '0'
	}
	vm.eval('(set! ccxt-capture #t)') or { panic(err.msg()) }
	close := if combined { '(close-input-port ccxt-p)' } else { '(close-output-port ccxt-p)' }
	if _ := vm.eval(close) { assert false }
	else { assert err.msg().contains('ccxt-terminal-writer'), err.msg() }
	assert ccxt_review_eval(mut vm, '(list ccxt-closes ccxt-physical-closed (get-output-bytevector ccxt-sink))') == '(1 #t #u8(206))'
	requests := (vm.lookup('ccxt-requests') or { panic(err.msg()) }).whole()
	vm.eval('(set! ccxt-fail #f)') or { panic(err.msg()) }
	gc_collect()
	for _ in 0 .. 2 {
		// This in-flight callback returns0 and has not written any bytes at
		// its capture point. The enclosing close may finish or raise ordinarily,
		// but cannot start a fresh writer request after its physical closer.
		vm.eval('(ccxt-saved 0)') or {
			assert !is_control_transfer(err), err.msg()
			unspecified()
		}
		assert (vm.lookup('ccxt-requests') or { panic(err.msg()) }).whole() == requests
		assert ccxt_review_eval(mut vm, '(list ccxt-closes (get-output-bytevector ccxt-sink))') == '(1 #u8(206))'
		assert vm.active.len == 0
	}
	vm.eval('(close-port ccxt-p) (close-port ccxt-raw)') or { panic(err.msg()) }
	assert (vm.lookup('ccxt-requests') or { panic(err.msg()) }).whole() == requests
	assert ccxt_review_eval(mut vm, 'ccxt-closes') == '1'
}

fn test_ccxt_review_one_way_terminal_closer_prevents_new_writer_requests_from_old_closing_callback() {
	for closer_fails in [false, true] { ccxt_review_case(false, closer_fails) }
}

fn test_ccxt_review_combined_final_input_terminal_closer_prevents_new_writer_requests_from_old_callback() {
	for closer_fails in [false, true] { ccxt_review_case(true, closer_fails) }
}
