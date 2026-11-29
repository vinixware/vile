module scheme

import arena

// Independent review of immutable75. No private combined-port layout assertions.
fn ccf_review_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn ccf_review_setup(mut vm VM) {
	vm.eval('(define ccf-p #f) (define ccf-sink #f) (define ccf-read-buffer #f)
 (define ccf-write-buffer #f) (define ccf-closes 0) (define ccf-hook #f)
 (define (ccf-binary data stride)
  (set! ccf-sink (open-output-bytevector))
  (let ((index 0))
   (make-custom-binary-input/output-port "followup-binary"
    (lambda (b s n) (set! ccf-read-buffer b)
     (if ccf-hook (ccf-hook))
     (let ((count (min n stride (- (bytevector-length data) index))))
      (do ((i 0 (+ i 1))) ((= i count))
       (bytevector-u8-set! b (+ s i) (bytevector-u8-ref data (+ index i))))
      (set! index (+ index count)) count))
    (lambda (b s n) (set! ccf-write-buffer b)
     (if ccf-hook (ccf-hook)) (put-bytevector ccf-sink b s n) n)
    #f #f (lambda () (set! ccf-closes (+ ccf-closes 1))))))
 (define (ccf-text data stride)
  (set! ccf-sink (open-output-string))
  (let ((index 0))
   (make-custom-textual-input/output-port "followup-text"
    (lambda (b s n) (set! ccf-read-buffer b)
     (if ccf-hook (ccf-hook))
     (let ((count (min n stride (- (string-length data) index))))
      (string-copy! b s data index (+ index count))
      (set! index (+ index count)) count))
    (lambda (b s n) (set! ccf-write-buffer b)
     (if ccf-hook (ccf-hook)) (put-string ccf-sink b s n) n)
    #f #f (lambda () (set! ccf-closes (+ ccf-closes 1))))))') or { panic(err.msg()) }
}

// Exercise both explicit host close and the native Scheme entry while the
// opposite facet owns the lease. Catching a failed nested call must not release it.
fn ccf_review_busy_closed_side(mut vm VM, args []Value) !Value {
	p := args[0]
	input_closed := args[1].is_true()
	name := if input_closed { 'close-input-port' } else { 'close-output-port' }
	for _ in 0 .. 2 {
		if input_closed {
			if _ := vm.close_input_port(p) {
				return failure('busy repeated input close succeeded')
			} else {
				if is_control_transfer(err) { return err }
			}
		} else {
			if _ := vm.close_output_port(p) {
				return failure('busy repeated output close succeeded')
			} else {
				if is_control_transfer(err) { return err }
			}
		}
		if _ := vm.call(vm.lookup(name)!, [p]) {
			return failure('busy native repeated half close succeeded')
		} else {
			if is_control_transfer(err) { return err }
		}
		if _ := vm.close_port(p) {
			return failure('busy whole close succeeded')
		} else {
			if is_control_transfer(err) { return err }
		}
		if (vm.call(vm.lookup('input-port-open?')!, [p])!).is_true() == input_closed {
			return failure('nested close altered input liveness')
		}
		if (vm.call(vm.lookup('output-port-open?')!, [p])!).is_true() != input_closed {
			return failure('nested close altered output liveness')
		}
	}
	gc_collect()
	return boolean(true)
}

fn test_ccf_review_explicit_binary_host_ranges_and_some_use_same_facade_without_losing_rx() {
	mut vm := new()
	ccf_review_setup(mut vm)
	p := vm.eval('(set! ccf-p (ccf-binary #u8(11 22 33 44 55) 3)) ccf-p') or { panic(err.msg()) }
	assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == 11
	source := vm.eval('#u8(7 8 9 10)') or { panic(err.msg()) }
	vm.write_bytevector(p, source, 1, 3) or { panic(err.msg()) }
	target := vm.eval('(make-bytevector 5 99)') or { panic(err.msg()) }
	assert (vm.read_bytevector_into(p, target, 1, 4) or { panic(err.msg()) }).whole() == 3
	assert (write(target) or { panic(err.msg()) }) == '#u8(99 11 22 33 99)'
	gc_collect()
	assert (write(vm.read_bytevector_some(p) or { panic(err.msg()) }) or { panic(err.msg()) }) == '#u8(44 55)'
	assert (vm.read_u8(p) or { panic(err.msg()) }).tag == .eof
	assert ccf_review_eval(mut vm, '(list (get-output-bytevector ccf-sink) (input-port-open? ccf-p) (output-port-open? ccf-p))') == '(#u8(8 9) #t #t)'
	vm.close_port(p) or { panic(err.msg()) }
	assert ccf_review_eval(mut vm, 'ccf-closes') == '1'
	assert vm.active.len == 0
}

fn test_ccf_review_explicit_text_host_into_line_and_datum_preserve_unicode_and_tx() {
	mut vm := new()
	ccf_review_setup(mut vm)
	p := vm.eval('(set! ccf-p (ccf-text "λ😀\n(7 8)" 2)) ccf-p') or { panic(err.msg()) }
	assert (vm.peek_char(p) or { panic(err.msg()) }).whole() == `λ`
	target := vm.eval('(string-copy "0123")') or { panic(err.msg()) }
	assert (vm.read_string_into(p, target, 1, 2) or { panic(err.msg()) }).whole() == 2
	assert target.text() == '0λ😀3'
	vm.call(vm.lookup('put-string') or { panic(err.msg()) }, [p, target, integer(1), integer(2)]) or { panic(err.msg()) }
	gc_collect()
	assert (vm.read_line(p) or { panic(err.msg()) }).text() == ''
	assert (write(vm.read(p) or { panic(err.msg()) }) or { panic(err.msg()) }) == '(7 8)'
	assert ccf_review_eval(mut vm, '(get-output-string ccf-sink)') == '"λ😀"'
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.call(vm.lookup('put-string') or { panic(err.msg()) }, [p,
		vm.eval('"Ω"') or { panic(err.msg()) }]) or { panic(err.msg()) }
	vm.close_port(p) or { panic(err.msg()) }
	assert ccf_review_eval(mut vm, '(list ccf-closes (get-output-string ccf-sink))') == '(1 "λ😀Ω")'
	assert vm.active.len == 0
}

fn test_ccf_review_whole_close_failing_closer_keeps_both_closed_and_never_retries() {
	for binary in [true, false] {
		mut vm := new()
		constructor := if binary {
			'make-custom-binary-input/output-port'
		} else {
			'make-custom-textual-input/output-port'
		}
		p := vm.eval('(define ccf-closes 0) (define ccf-seen #f) (define ccf-p #f)
 (set! ccf-p (${constructor} "whole-close-error" (lambda (b s n) 0) (lambda (b s n) n) #f #f
  (lambda () (set! ccf-closes (+ ccf-closes 1))
   (set! ccf-seen (list (input-port-open? ccf-p) (output-port-open? ccf-p))) (car 0)))) ccf-p') or { panic(err.msg()) }
		if _ := vm.close_port(p) {
			assert false
		}
		assert vm.active.len == 0
		assert ccf_review_eval(mut vm, '(list ccf-closes ccf-seen (input-port-open? ccf-p) (output-port-open? ccf-p))') == '(1 (#f #f) #f #f)'
		for code in if binary {
			['(get-u8 ccf-p)', '(put-u8 ccf-p 1)']
		} else {
			['(get-char ccf-p)', '(put-string ccf-p "X")']
		} {
			if _ := vm.eval(code) {
				assert false, code
			}
		}
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_output_port(p) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert ccf_review_eval(mut vm, '(close-port ccf-p) (list ccf-closes (+ 20 22))') == '(1 42)'
		assert vm.active.len == 0
	}
}

fn test_ccf_review_repeated_closed_half_cannot_bypass_busy_sibling_or_release_its_lease() {
	for input_closed in [true, false] {
		mut vm := new()
		vm.register('ccf-busy', ccf_review_busy_closed_side) or { panic(err.msg()) }
		ccf_review_setup(mut vm)
		if input_closed {
			vm.eval('(set! ccf-p (ccf-binary #u8(65) 1)) (close-input-port ccf-p)
 (set! ccf-hook (lambda () (ccf-busy ccf-p #t))) (put-u8 ccf-p 7)') or { panic(err.msg()) }
			assert ccf_review_eval(mut vm, '(set! ccf-hook #f) (put-u8 ccf-p 8)
 (list (get-output-bytevector ccf-sink) ccf-closes)') == '(#u8(7 8) 0)'
		} else {
			assert ccf_review_eval(mut vm, '(set! ccf-p (ccf-text "λ😀" 1)) (close-output-port ccf-p)
 (set! ccf-hook (lambda () (ccf-busy ccf-p #f))) (char->integer (get-char ccf-p))') == '955'
			assert ccf_review_eval(mut vm, '(set! ccf-hook #f) (list (char->integer (get-char ccf-p)) ccf-closes)') == '(128512 0)'
		}
		assert ccf_review_eval(mut vm, '(close-port ccf-p) ccf-closes') == '1'
		assert vm.active.len == 0
	}
}

fn test_ccf_review_captured_failing_closer_replays_private_body_without_repeating_owner_close() {
	mut vm := new()
	assert ccf_review_eval(mut vm, '(define ccf-closes 0) (define ccf-after 0)
 (define ccf-k #f) (define ccf-leave #f)
 (define ccf-p (make-custom-textual-input/output-port "capture-fail"
  (lambda (b s n) 0) (lambda (b s n) n) #f #f
  (lambda () (set! ccf-closes (+ ccf-closes 1))
   (call/cc (lambda (k) (set! ccf-k k) (ccf-leave 9)))
   (set! ccf-after (+ ccf-after 1)) (car 0))))
 (call/cc (lambda (leave) (set! ccf-leave leave) (close-port ccf-p) 17))') == '9'
	assert ccf_review_eval(mut vm, '(close-input-port ccf-p) (close-output-port ccf-p) (close-port ccf-p)
 (list ccf-closes ccf-after (input-port-open? ccf-p) (output-port-open? ccf-p))') == '(1 0 #f #f)'
	gc_collect()
	for code in ['(ccf-k)', '(ccf-k 1 2)'] {
		if _ := vm.eval(code) {
			assert false, code
		}
		assert vm.active.len == 0
	}
	assert ccf_review_eval(mut vm, '(close-port ccf-p) (list ccf-closes ccf-after)') == '(1 2)'
	assert ccf_review_eval(mut vm, '(+ 40 2)') == '42'
}

fn test_ccf_review_host_calls_after_scheme_return_in_cold_arena_leave_persistent_vm_usable() {
	mut vm := new()
	ccf_review_setup(mut vm)
	factory := vm.eval('(lambda () (set! ccf-p (ccf-text "λ😀" 1)) ccf-p)') or { panic(err.msg()) }
	output_text := vm.eval('"Ω😀"') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		p := vm.call(factory, []) or { panic(err.msg()) }
		gc_collect()
		assert (vm.read_string(p, 2) or { panic(err.msg()) }).text() == 'λ😀'
		vm.call(vm.lookup('put-string') or { panic(err.msg()) }, [p, output_text]) or { panic(err.msg()) }
		vm.close_input_port(p) or { panic(err.msg()) }
		vm.close_port(p) or { panic(err.msg()) }
		assert (vm.get_output_string(vm.lookup('ccf-sink') or { panic(err.msg()) }) or { panic(err.msg()) }).text() == 'Ω😀'
		assert vm.active.len == 0
		for name in ['ccf-p', 'ccf-sink', 'ccf-read-buffer', 'ccf-write-buffer'] {
			vm.define(name, boolean(false)) or { panic(err.msg()) }
		}
		region.pop()
		region.free()
	}
	gc_collect()
	assert ccf_review_eval(mut vm, 'ccf-closes') == '3'
	assert ccf_review_eval(mut vm, '(set! ccf-p (ccf-binary #u8(90) 1))
 (define ccf-final (get-u8 ccf-p)) (close-port ccf-p) (list ccf-final ccf-closes)') == '(90 4)'
	assert vm.active.len == 0
}
