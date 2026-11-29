module scheme

import arena

// Future combined constructors; no private representation assumptions.
// Frozen69 review only. Authored without compiler, formatter or execution.
fn ccu_review_eval(mut vm VM, code string) string {
	return write(vm.eval(code) or { panic('${code}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn ccu_review_clean(vm &VM) {
	assert vm.active.len == 0
}

fn ccu_review_setup(mut vm VM) {
	vm.eval('(define ccu-p #f) (define ccu-tx #f)
 (define ccu-reads 0) (define ccu-writes 0) (define ccu-closes 0)
 (define ccu-last-read #f) (define ccu-last-write #f) (define ccu-ranges (quote ()))
 (define ccu-partial #f) (define ccu-read-hook #f) (define ccu-write-hook #f) (define ccu-close-hook #f)
 (define (ccu-binary data stride)
  (set! ccu-tx (open-output-bytevector))
  (let ((index 0))
   (make-custom-binary-input/output-port "independent-RX-TX"
    (lambda (b s n) (if (not (bytevector? b)) (car 0))
     (set! ccu-reads (+ ccu-reads 1)) (set! ccu-last-read b)
     (if ccu-read-hook (ccu-read-hook))
     (let ((count (min n stride (- (bytevector-length data) index))))
      (do ((i 0 (+ i 1))) ((= i count))
       (bytevector-u8-set! b (+ s i) (bytevector-u8-ref data (+ index i))))
      (set! index (+ index count)) count))
    (lambda (b s n) (if (not (bytevector? b)) (car 0))
     (set! ccu-writes (+ ccu-writes 1)) (set! ccu-last-write b)
     (if ccu-write-hook (ccu-write-hook))
     (let ((count (if ccu-partial (min n 1) n)))
      (set! ccu-ranges (cons (list s n count) ccu-ranges))
      (put-bytevector ccu-tx b s count) count)) #f #f
    (lambda () (set! ccu-closes (+ ccu-closes 1))
     (if ccu-close-hook (ccu-close-hook)) (values 1 2)))))
 (define (ccu-text data stride)
  (set! ccu-tx (open-output-string))
  (let ((index 0))
   (make-custom-textual-input/output-port "independent-text-RX-TX"
    (lambda (b s n) (if (not (string? b)) (car 0))
     (set! ccu-reads (+ ccu-reads 1)) (set! ccu-last-read b)
     (if ccu-read-hook (ccu-read-hook))
     (let ((count (min n stride (- (string-length data) index))))
      (string-copy! b s data index (+ index count))
      (set! index (+ index count)) count))
    (lambda (b s n) (if (not (string? b)) (car 0))
     (set! ccu-writes (+ ccu-writes 1)) (set! ccu-last-write b)
     (if ccu-write-hook (ccu-write-hook))
     (let ((count (if ccu-partial (min n 1) n)))
      (set! ccu-ranges (cons (list s n count) ccu-ranges))
      (put-string ccu-tx b s count) count)) #f #f
    (lambda () (set! ccu-closes (+ ccu-closes 1))
     (if ccu-close-hook (ccu-close-hook)) (values 1 2)))))') or { panic(err.msg()) }
}

fn ccu_review_cross_probe(mut vm VM, args []Value) !Value {
	p := args[0]
	binary := args[1].is_true()
	from_read := args[2].is_true()
	for _ in 0 .. 2 {
		if from_read {
			argument := if binary { integer(9) } else { character(`X`)! }
			name := if binary { 'put-u8' } else { 'put-char' }
			if _ := vm.call(vm.lookup(name)!, [p, argument]) {
				return failure('read callback reentered same-owner output')
			} else {
				if is_control_transfer(err) { return err }
			}
		} else {
			name := if binary { 'get-u8' } else { 'get-char' }
			if _ := vm.call(vm.lookup(name)!, [p]) {
				return failure('write callback reentered same-owner input')
			} else {
				if is_control_transfer(err) { return err }
			}
		}
		for name in ['close-input-port', 'close-output-port', 'close-port'] {
			if _ := vm.call(vm.lookup(name)!, [p]) {
				return failure('combined callback reentered ${name}')
			} else {
				if is_control_transfer(err) { return err }
			}
		}
	}
	if !(vm.call(vm.lookup('input-port-open?')!, [p])!).is_true() || !(vm.call(vm.lookup('output-port-open?')!, [p])!).is_true() {
		return failure('failed nested call altered combined side-open state')
	}
	gc_collect()
	return boolean(true)
}

fn test_ccu_review_each_constructor_returns_one_object_with_both_directions_and_stable_type_predicates() {
	for binary in [true, false] {
		mut vm := new()
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8() 1))'
		} else {
			'(set! ccu-p (ccu-text "" 1))'
		}) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, '(list (port? ccu-p) (input-port? ccu-p) (output-port? ccu-p)
 (binary-port? ccu-p) (textual-port? ccu-p) (eq? ccu-p ccu-p)
 (input-port-open? ccu-p) (output-port-open? ccu-p))') == if binary {
			'(#t #t #t #t #f #t #t #t)'
		} else {
			'(#t #t #t #f #t #t #t #t)'
		}
		assert ccu_review_eval(mut vm, '(close-port ccu-p) (list (port? ccu-p) (input-port? ccu-p)
 (output-port? ccu-p) (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#t #t #t #f #f 1)'
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_binary_peek_then_write_retains_all_independent_read_ahead() {
	mut vm := new()
	ccu_review_setup(mut vm)
	assert ccu_review_eval(mut vm, '(set! ccu-p (ccu-binary #u8(0 255 82 88) 4))
 (define first (peek-u8 ccu-p)) (put-u8 ccu-p 17)
 (list first (get-bytevector-all ccu-p) (get-output-bytevector ccu-tx)
  (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(0 #u8(0 255 82 88) #u8(17) #t #t 0)'
	vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
	ccu_review_clean(vm)
}

fn test_ccu_review_textual_unicode_counts_partial_output_and_buffered_input_stay_independent() {
	mut vm := new()
	ccu_review_setup(mut vm)
	assert ccu_review_eval(mut vm, '(set! ccu-partial #t) (set! ccu-p (ccu-text "λ😀A" 3))
 (define first (char->integer (peek-char ccu-p)))
 (put-string ccu-p "Ω😀Z")
 (list first (read-string 3 ccu-p) (get-output-string ccu-tx) (reverse ccu-ranges))') == '(955 "λ😀A" "Ω😀Z" ((0 3 1) (1 2 1) (2 1 1)))'
	vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
	ccu_review_clean(vm)
}

fn test_ccu_review_input_half_close_rejects_reads_but_output_and_owner_survive_until_final_close() {
	for binary in [true, false] {
		mut vm := new()
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8(65 66) 2)) (peek-u8 ccu-p)'
		} else {
			'(set! ccu-p (ccu-text "λ😀" 2)) (peek-char ccu-p)'
		}) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, '(close-input-port ccu-p)
 (list (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#f #t 0)'
		if _ := vm.eval(if binary { '(get-u8 ccu-p)' } else { '(get-char ccu-p)' }) {
			assert false
		}
		vm.eval(if binary { '(put-u8 ccu-p 9)' } else { '(put-char ccu-p #\\X)' }) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, '(close-input-port ccu-p)
 (list ccu-reads ccu-writes ccu-closes (output-port-open? ccu-p))') == '(1 1 0 #t)'
		assert ccu_review_eval(mut vm, '(close-output-port ccu-p) (close-port ccu-p)
 (list (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#f #f 1)'
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_output_half_close_retains_cached_input_and_defers_common_closer() {
	for binary in [true, false] {
		mut vm := new()
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8(65 66) 2)) (peek-u8 ccu-p)'
		} else {
			'(set! ccu-p (ccu-text "λ😀" 2)) (peek-char ccu-p)'
		}) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, '(close-output-port ccu-p)
 (list (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#t #f 0)'
		if _ := vm.eval(if binary { '(put-u8 ccu-p 9)' } else { '(put-char ccu-p #\\X)' }) {
			assert false
		}
		assert ccu_review_eval(mut vm, if binary {
			'(get-bytevector-n ccu-p 2)'
		} else {
			'(get-string-n ccu-p 2)'
		}) == if binary { '#u8(65 66)' } else { '"λ😀"' }
		assert ccu_review_eval(mut vm, '(close-output-port ccu-p) (list ccu-reads ccu-writes ccu-closes)') == '(1 0 0)'
		assert ccu_review_eval(mut vm, '(close-input-port ccu-p) (close-port ccu-p) ccu-closes') == '1'
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_whole_close_and_every_repeated_close_release_shared_owner_only_once() {
	mut vm := new()
	ccu_review_setup(mut vm)
	assert ccu_review_eval(mut vm, '(set! ccu-p (ccu-binary #u8(1 2) 2)) (peek-u8 ccu-p)
 (put-u8 ccu-p 7) (close-port ccu-p) (close-input-port ccu-p)
 (close-output-port ccu-p) (close-port ccu-p)
 (list ccu-closes (input-port-open? ccu-p) (output-port-open? ccu-p))') == '(1 #f #f)'
	for code in ['(get-u8 ccu-p)', '(put-u8 ccu-p 9)', '(get-bytevector-all ccu-p)'] {
		if _ := vm.eval(code) {
			assert false, code
		}
	}
	assert ccu_review_eval(mut vm, '(list ccu-reads ccu-writes ccu-closes)') == '(1 1 1)'
	ccu_review_clean(vm)
}

fn test_ccu_review_input_eof_does_not_close_either_side_or_prevent_independent_output() {
	for binary in [true, false] {
		mut vm := new()
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8() 1))'
		} else {
			'(set! ccu-p (ccu-text "" 1))'
		}) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, if binary {
			'(eof-object? (get-u8 ccu-p))'
		} else {
			'(eof-object? (get-char ccu-p))'
		}) == '#t'
		vm.eval(if binary { '(put-u8 ccu-p 9)' } else { '(put-string ccu-p "Ω")' }) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, '(list (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#t #t 0)'
		assert ccu_review_eval(mut vm, if binary {
			'(eof-object? (get-u8 ccu-p))'
		} else {
			'(eof-object? (get-char ccu-p))'
		}) == '#t'
		vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_same_textual_object_is_both_current_parameters_and_works_from_vile_syntax() {
	mut vm := new()
	ccu_review_setup(mut vm)
	assert ccu_review_eval(mut vm, '(set! ccu-p (ccu-text "Aλ😀" 3))
 (parameterize ((current-input-port ccu-p) (current-output-port ccu-p))
  (display "x") (newline)
  (list (eq? (current-input-port) ccu-p) (eq? (current-output-port) ccu-p)
   (eq? (current-input-port) (current-output-port)) (char->integer (read-char))))') == '(#t #t #t 65)'
	assert (vm.eval_alt('put-string(ccu-p, "Ω😀")\nread-string(2, ccu-p)') or { panic(err.msg()) }).text() == 'λ😀'
	assert ccu_review_eval(mut vm, '(get-output-string ccu-tx)') == '"x\\nΩ😀"'
	vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
	ccu_review_clean(vm)
}

fn test_ccu_review_invalid_into_targets_and_ranges_do_not_consume_input_or_disable_output() {
	for binary in [true, false] {
		mut vm := new()
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8(65 66) 2))'
		} else {
			'(set! ccu-p (ccu-text "AB" 2))'
		}) or { panic(err.msg()) }
		codes := if binary {
			['(get-bytevector-n! ccu-p #u8(0) 0 0)',
				'(get-bytevector-n! ccu-p (make-bytevector 2 0) 1 2)']
		} else {
			['(get-string-n! ccu-p "x" 0 0)', '(get-string-n! ccu-p (make-string 2 #\\X) 1 2)']
		}
		for code in codes {
			if _ := vm.eval(code) {
				assert false, code
			}
		}
		assert ccu_review_eval(mut vm, '(list ccu-reads ccu-writes)') == '(0 0)'
		vm.eval(if binary { '(put-u8 ccu-p 9)' } else { '(put-char ccu-p #\\X)' }) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, if binary {
			'(get-u8 ccu-p)'
		} else {
			'(char->integer (get-char ccu-p))'
		}) == '65'
		vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_constructor_arity_and_callback_validation_have_no_io_or_close_side_effects() {
	for name in ['make-custom-binary-input/output-port', 'make-custom-textual-input/output-port'] {
		mut vm := new()
		vm.eval('(define ccu-effects 0)
 (define ccu-r (lambda (b s n) (set! ccu-effects (+ ccu-effects 1)) 0))
 (define ccu-w (lambda (b s n) (set! ccu-effects (+ ccu-effects 1)) n))
 (define ccu-c (lambda () (set! ccu-effects (+ ccu-effects 1))))') or { panic(err.msg()) }
		for args in ['"bad" ccu-r ccu-w #f #f', '"bad" ccu-r ccu-w #f #f #f #f',
			'1 ccu-r ccu-w #f #f ccu-c', '"bad" #f ccu-w #f #f ccu-c', '"bad" ccu-r #f #f #f ccu-c',
			'"bad" ccu-r ccu-w 1 #f ccu-c', '"bad" ccu-r ccu-w #f 1 ccu-c', '"bad" ccu-r ccu-w #f #f 1'] {
			if _ := vm.eval('(${name} ${args})') {
				assert false, args
			}
		}
		assert ccu_review_eval(mut vm, 'ccu-effects') == '0'
		assert ccu_review_eval(mut vm, '(define ccu-p (${name} "valid" ccu-r ccu-w #f #f #f))
 (close-input-port ccu-p) (close-output-port ccu-p) (close-port ccu-p) ccu-effects') == '0'
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_invalid_read_counts_leave_output_usable_and_reader_can_recover() {
	for result in ['-1', '(+ n 1)', '1.0', '#f', '(values)', '(values 1 2)'] {
		mut vm := new()
		vm.eval('(define ccu-bad #t) (define ccu-tx (open-output-bytevector))
 (define ccu-p (make-custom-binary-input/output-port "bad-read"
  (lambda (b s n) (bytevector-u8-set! b s 65) (if ccu-bad ${result} 1))
  (lambda (b s n) (put-bytevector ccu-tx b s n) n) #f #f #f))') or { panic(err.msg()) }
		if _ := vm.eval('(get-u8 ccu-p)') {
			assert false, result
		}
		assert ccu_review_eval(mut vm, '(list (input-port-open? ccu-p) (output-port-open? ccu-p))') == '(#t #t)'
		assert ccu_review_eval(mut vm, '(put-u8 ccu-p 7) (set! ccu-bad #f)
 (list (get-u8 ccu-p) (get-output-bytevector ccu-tx))') == '(65 #u8(7))'
		vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_invalid_write_counts_leave_input_usable_and_writer_can_recover() {
	for result in ['-1', '(+ n 1)', '1.0', '#f', '(values)', '(values 1 2)'] {
		mut vm := new()
		vm.eval('(define ccu-bad #t) (define ccu-tx (open-output-string))
 (define ccu-p (make-custom-textual-input/output-port "bad-write"
  (lambda (b s n) (string-set! b s #\\λ) 1)
  (lambda (b s n) (if ccu-bad ${result} (begin (put-string ccu-tx b s n) n))) #f #f #f))') or { panic(err.msg()) }
		if _ := vm.eval('(put-string ccu-p "X")') {
			assert false, result
		}
		assert ccu_review_eval(mut vm, '(list (input-port-open? ccu-p) (output-port-open? ccu-p))') == '(#t #t)'
		assert ccu_review_eval(mut vm, '(define ccu-got (char->integer (get-char ccu-p)))
 (set! ccu-bad #f) (put-string ccu-p "😀") (list ccu-got (get-output-string ccu-tx))') == '(955 "😀")'
		vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_read_callback_cross_direction_reentry_rejected_without_losing_outer_lease() {
	for binary in [true, false] {
		mut vm := new()
		vm.register('ccu-cross', ccu_review_cross_probe) or { panic(err.msg()) }
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8(65 66) 2)) (set! ccu-read-hook (lambda () (ccu-cross ccu-p #t #t)))'
		} else {
			'(set! ccu-p (ccu-text "AB" 2)) (set! ccu-read-hook (lambda () (ccu-cross ccu-p #f #t)))'
		}) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, if binary {
			'(get-u8 ccu-p)'
		} else {
			'(char->integer (get-char ccu-p))'
		}) == '65'
		assert ccu_review_eval(mut vm, '(list ccu-reads ccu-writes ccu-closes)') == '(1 0 0)'
		vm.eval('(set! ccu-read-hook #f)') or { panic(err.msg()) }
		vm.eval(if binary { '(put-u8 ccu-p 9)' } else { '(put-char ccu-p #\\X)' }) or { panic(err.msg()) }
		vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_write_callback_cross_direction_reentry_rejected_without_losing_outer_lease() {
	for binary in [true, false] {
		mut vm := new()
		vm.register('ccu-cross', ccu_review_cross_probe) or { panic(err.msg()) }
		ccu_review_setup(mut vm)
		vm.eval(if binary {
			'(set! ccu-p (ccu-binary #u8(65 66) 2)) (set! ccu-write-hook (lambda () (ccu-cross ccu-p #t #f)))'
		} else {
			'(set! ccu-p (ccu-text "AB" 2)) (set! ccu-write-hook (lambda () (ccu-cross ccu-p #f #f)))'
		}) or { panic(err.msg()) }
		vm.eval(if binary { '(put-u8 ccu-p 9)' } else { '(put-char ccu-p #\\X)' }) or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, '(list ccu-reads ccu-writes ccu-closes)') == '(0 1 0)'
		vm.eval('(set! ccu-write-hook #f)') or { panic(err.msg()) }
		assert ccu_review_eval(mut vm, if binary {
			'(get-u8 ccu-p)'
		} else {
			'(char->integer (get-char ccu-p))'
		}) == '65'
		vm.eval('(close-port ccu-p)') or { panic(err.msg()) }
		ccu_review_clean(vm)
	}
}

fn test_ccu_review_read_escape_and_multishot_survive_intervening_output_and_input_half_close() {
	mut vm := new()
	assert ccu_review_eval(mut vm, '(define ccu-first #t) (define ccu-saved #f) (define ccu-leave #f)
 (define ccu-events (quote ())) (define ccu-tx (open-output-bytevector)) (define ccu-closes 0)
 (define ccu-p (make-custom-binary-input/output-port "read-wind"
  (lambda (b s n) (bytevector-u8-set! b s 65)
   (dynamic-wind
    (lambda () (set! ccu-events (cons (quote before) ccu-events)))
    (lambda () (if ccu-first (begin (set! ccu-first #f)
     (call/cc (lambda (k) (set! ccu-saved k) (ccu-leave 17))))) 1)
    (lambda () (set! ccu-events (cons (quote after) ccu-events)))))
  (lambda (b s n) (put-bytevector ccu-tx b s n) n) #f #f
  (lambda () (set! ccu-closes (+ ccu-closes 1)))))
 (call/cc (lambda (k) (set! ccu-leave k) (get-u8 ccu-p)))') == '17'
	assert ccu_review_eval(mut vm, '(put-u8 ccu-p 9)
 (list (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#t #t 0)'
	gc_collect()
	assert ccu_review_eval(mut vm, '(ccu-saved 1)') == '65'
	assert ccu_review_eval(mut vm, '(ccu-saved 1)') == '65'
	assert ccu_review_eval(mut vm, '(reverse ccu-events)') == '(before after before after before after)'
	vm.eval('(close-input-port ccu-p)') or { panic(err.msg()) }
	if _ := vm.eval('(ccu-saved 1)') {
		assert false
	}
	assert ccu_review_eval(mut vm, '(put-u8 ccu-p 10) (close-output-port ccu-p)
 (list ccu-closes (get-output-bytevector ccu-tx))') == '(1 #u8(9 10))'
	ccu_review_clean(vm)
}

fn test_ccu_review_partial_writer_capture_retains_private_offset_across_input_and_output_half_close() {
	mut vm := new()
	assert ccu_review_eval(mut vm, '(define ccu-first #t) (define ccu-saved #f) (define ccu-closes 0)
 (define ccu-tx (open-output-bytevector)) (define ccu-index 0) (define ccu-requests (quote ()))
 (define ccu-p (make-custom-binary-input/output-port "writer-capture"
  (lambda (b s n) (bytevector-u8-set! b s (+ 65 ccu-index)) (set! ccu-index (+ ccu-index 1)) 1)
  (lambda (b s n) (set! ccu-requests (cons (list s n (bytevector-u8-ref b s)) ccu-requests))
   (if ccu-first (begin (set! ccu-first #f) (put-bytevector ccu-tx b s 1)
     (call/cc (lambda (k) (set! ccu-saved k) 1)))
    (begin (put-bytevector ccu-tx b s n) n))) #f #f
  (lambda () (set! ccu-closes (+ ccu-closes 1)))))
 (put-bytevector ccu-p #u8(10 20 30 40)) (reverse ccu-requests)') == '((0 4 10) (1 3 20))'
	assert ccu_review_eval(mut vm, '(get-u8 ccu-p)') == '65'
	gc_collect()
	assert ccu_review_eval(mut vm, '(ccu-saved 2)') == '((0 4 10) (1 3 20) (2 2 30))'
	assert ccu_review_eval(mut vm, '(get-output-bytevector ccu-tx)') == '#u8(10 20 30 40 30 40)'
	vm.eval('(close-output-port ccu-p)') or { panic(err.msg()) }
	if _ := vm.eval('(ccu-saved 1)') {
		assert false
	}
	assert ccu_review_eval(mut vm, '(list (get-u8 ccu-p) ccu-closes)') == '(66 0)'
	assert ccu_review_eval(mut vm, '(close-input-port ccu-p) ccu-closes') == '1'
	ccu_review_clean(vm)
}

fn test_ccu_review_final_side_close_capture_preserves_controller_multiple_values_and_close_once() {
	mut vm := new()
	ccu_review_setup(mut vm)
	assert ccu_review_eval(mut vm, '(define ccu-saved #f) (define ccu-leave #f) (define ccu-after 0)
 (set! ccu-close-hook (lambda () (call/cc (lambda (k) (set! ccu-saved k) (ccu-leave 99)))
  (set! ccu-after (+ ccu-after 1)) (values)))
 (set! ccu-p (ccu-text "λ" 1))
 (call/cc (lambda (k) (set! ccu-leave k)
  (call-with-values (lambda () (call-with-port ccu-p (lambda (q) (close-input-port q) (values 7 8)))) list)))') == '99'
	assert ccu_review_eval(mut vm, '(list (input-port-open? ccu-p) (output-port-open? ccu-p) ccu-closes)') == '(#f #f 1)'
	gc_collect()
	assert ccu_review_eval(mut vm, '(ccu-saved)') == '(7 8)'
	assert ccu_review_eval(mut vm, '(ccu-saved 1 2 3)') == '(7 8)'
	assert ccu_review_eval(mut vm, '(close-port ccu-p) (list ccu-closes ccu-after)') == '(1 2)'
	ccu_review_clean(vm)
}

fn test_ccu_review_cold_borrowed_arenas_close_both_sides_and_clear_transient_handles_before_free() {
	mut vm := new()
	ccu_review_setup(mut vm)
	body := vm.eval('(lambda () (set! ccu-p (ccu-text "λ😀" 1))
 (put-string ccu-p "Ω😀")
 (let ((result (get-string-n ccu-p 2)))
  (close-input-port ccu-p) (close-output-port ccu-p)
  (and (equal? result "λ😀") (equal? (get-output-string ccu-tx) "Ω😀"))))') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		assert (vm.call(body, []) or { panic(err.msg()) }).is_true()
		ccu_review_clean(vm)
		for name in ['ccu-p', 'ccu-tx', 'ccu-last-read', 'ccu-last-write'] {
			vm.define(name, boolean(false)) or { panic(err.msg()) }
		}
		vm.define('ccu-ranges', nil_value()) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
	gc_collect()
	assert ccu_review_eval(mut vm, 'ccu-closes') == '3'
	assert ccu_review_eval(mut vm, '(set! ccu-p (ccu-text "Z" 1))
 (define ccu-code (char->integer (get-char ccu-p))) (close-port ccu-p) ccu-code') == '90'
}
