module scheme

import arena

fn cat_test_eval(mut vm VM, text string) Value {
	return vm.eval(text) or { panic(err.msg()) }
}

fn cat_test_setup(mut vm VM, closer string) {
	cat_test_eval(mut vm, '(define fail-write #t) (define closed 0)
	 (define out (open-output-bytevector))
	 (define raw (make-custom-binary-output-port "owned"
	  (lambda (b s n) (if fail-write (car 0) (begin (put-bytevector out b s n) n)))
	  #f #f ' + closer + '))
	 (define p (transcoded-port raw (make-transcoder (utf-8-codec) (eol-style none) (error-handling-mode raise))))')
	if _ := vm.eval('(put-string p "λ")') {
		assert false
	}
}

fn test_attached_close_flush_and_closer_failure_preserve_first_error_and_close_once() {
	mut vm := new()
	cat_test_setup(mut vm, '(lambda () (set! closed (+ closed 1)) (vector-ref (vector) 0))')
	if _ := vm.eval('(close-port p)') {
		assert false
	} else {
		assert err.msg().contains('pair')
	}
	assert cat_test_eval(mut vm, 'closed').whole() == 1
	assert (write(cat_test_eval(mut vm, '(list (output-port-open? p) (output-port-open? raw))')) or { panic(err.msg()) }) == '(#f #f)'
	cat_test_eval(mut vm, '(close-port p) (close-port raw)')
	assert cat_test_eval(mut vm, 'closed').whole() == 1
	assert vm.active.len == 0
}

fn test_attached_failed_close_cleanup_continuation_replays_original_error_without_nested_vm_call() {
	mut vm := new()
	cat_test_eval(mut vm, '(define saved #f) (define leave #f) (define after 0)')
	cat_test_setup(mut vm, '(lambda () (set! closed (+ closed 1))
	 (call/cc (lambda (k) (set! saved k) (leave 17)))
	 (set! after (+ after 1)) (values 1 2))')
	assert cat_test_eval(mut vm, '(call/cc (lambda (k) (set! leave k) (close-port p)))').whole() == 17
	assert cat_test_eval(mut vm, 'closed').whole() == 1
	gc_collect()
	for _ in 0 .. 2 {
		if _ := vm.eval('(saved 0)') {
			assert false
		} else {
			assert err.msg().contains('pair')
		}
		assert vm.active.len == 0
	}
	assert cat_test_eval(mut vm, 'closed').whole() == 1
	assert cat_test_eval(mut vm, 'after').whole() == 2
}

fn test_attached_error_cleanup_closer_observes_restored_parameter_base() {
	mut vm := new()
	cat_test_eval(mut vm, '(define q (make-parameter 1)) (define observed 0)')
	cat_test_setup(mut vm, '(lambda () (set! closed (+ closed 1)) (set! observed (q)))')
	if _ := vm.eval('(parameterize ((q 2)) (close-port p))') {
		assert false
	}
	assert cat_test_eval(mut vm, 'observed').whole() == 1
	assert cat_test_eval(mut vm, '(q)').whole() == 1
	assert cat_test_eval(mut vm, 'closed').whole() == 1
}

fn test_attached_nested_failed_closes_release_each_transferred_resource_once() {
	mut vm := new()
	cat_test_eval(mut vm, '(define events (quote ())) (define nested #f)
	 (define braw (make-custom-binary-output-port "b" (lambda (b s n) (car 0))
	  #f #f (lambda () (set! events (cons (quote b) events)))))
	 (define b (transcoded-port braw (make-transcoder (utf-8-codec))))
	 (define araw (make-custom-binary-output-port "a"
	  (lambda (bytes s n) (if nested (close-port b) (car 0))) #f #f
	  (lambda () (set! events (cons (quote a) events)))))
	 (define a (transcoded-port araw (make-transcoder (utf-8-codec))))')
	for code in ['(put-string b "λ")', '(put-string a "λ")'] {
		if _ := vm.eval(code) {
			assert false
		}
	}
	cat_test_eval(mut vm, '(set! nested #t)')
	if _ := vm.eval('(close-port a)') {
		assert false
	}
	assert (write(cat_test_eval(mut vm, '(reverse events)')) or { panic(err.msg()) }) == '(b a)'
	assert (write(cat_test_eval(mut vm, '(list (output-port-open? a) (output-port-open? b))')) or { panic(err.msg()) }) == '(#f #f)'
	assert vm.active.len == 0
}

fn test_attached_empty_string_write_drains_pending_encoded_suffix_after_error() {
	mut vm := new()
	cat_test_setup(mut vm, '#f')
	cat_test_eval(mut vm, '(set! fail-write #f) (write-string "" p)')
	assert (write(cat_test_eval(mut vm, '(get-output-bytevector out)')) or { panic(err.msg()) }) == '#u8(206 187)'
	cat_test_eval(mut vm, '(close-port p)')
}

fn test_attached_mutable_source_width_change_is_refreshed_at_next_encoded_batch() {
	mut vm := new()
	cat_test_eval(mut vm, '(define source (make-string 5000 #\\a)) (define calls 0)
	 (define out (open-output-bytevector))
	 (define raw (make-custom-binary-output-port "mutable"
	  (lambda (b s n) (set! calls (+ calls 1))
	   (if (= calls 1) (string-set! source 4500 #\\λ))
	   (put-bytevector out b s n) n) #f #f #f))
	 (define p (transcoded-port raw (make-transcoder (utf-8-codec) (eol-style none))))
	 (put-string p source)')
	result := cat_test_eval(mut vm, '(get-output-bytevector out)')
	source := vm.lookup('source') or { panic(err.msg()) }
	expected := transcode_text(source.text(), .utf8, .none, .raise) or { panic(err.msg()) }
	assert result.bytevector_pointer().bytes == expected.bytevector_pointer().bytes
	assert result.bytevector_pointer().bytes.len == 5001
	cat_test_eval(mut vm, '(close-port p)')
}

fn test_attached_captured_close_flush_replay_does_not_automatically_close_twice() {
	mut vm := new()
	cat_test_eval(mut vm, '(define fail-write #t) (define saved #f) (define calls 0) (define closed 0)
	 (define out (open-output-bytevector))
	 (define raw (make-custom-binary-output-port "close-capture"
	  (lambda (b s n) (if fail-write (car 0)
	   (begin (set! calls (+ calls 1)) (put-bytevector out b s 1)
	    (if (= calls 1) (call/cc (lambda (k) (set! saved k) 1)) 1))))
	  #f #f (lambda () (set! closed (+ closed 1)))))
	 (define p (transcoded-port raw (make-transcoder (utf-8-codec) (eol-style none))))')
	if _ := vm.eval('(put-string p "λ")') {
		assert false
	}
	assert cat_test_eval(mut vm, '(set! fail-write #f) (close-port p) closed').whole() == 1
	assert cat_test_eval(mut vm, '(saved 1)').whole() == 1
	assert cat_test_eval(mut vm, 'closed').whole() == 1
	assert (write(cat_test_eval(mut vm, '(get-output-bytevector out)')) or { panic(err.msg()) }) == '#u8(206 187)'
}

fn test_attached_cleanup_closer_budget_failure_does_not_restart_the_same_queue() {
	mut vm := new_with_options(Options{ max_steps: 1000 }) or { panic(err.msg()) }
	cat_test_setup(mut vm, '(lambda () (set! closed (+ closed 1)) (let loop () (loop)))')
	if _ := vm.eval('(close-port p)') {
		assert false
	} else {
		assert err.msg().contains('pair')
	}
	assert cat_test_eval(mut vm, 'closed').whole() == 1
	assert vm.active.len == 0
}

fn cat_test_ack_all(mut _vm VM, args []Value) !Value {
	if args[0].tag != .bytevector { return failure('encoded writer needs bytes') }
	return args[2]
}

fn test_attached_small_writes_do_not_reserve_a_full_large_packet_per_operation() {
	mut vm := new()
	vm.register('ack-all', cat_test_ack_all) or { panic(err.msg()) }
	callback := vm.lookup('ack-all') or { panic(err.msg()) }
	write := cat_test_eval(mut vm, '(lambda (p n) (let loop ((i n))
	 (if (= i 0) 42 (begin (put-char p #\\λ) (loop (- i 1))))))')
	mut region := arena.new()
	region.push()
	defer {
		region.pop()
		region.free()
	}
	raw := vm.make_custom_binary_output_port('small-packet', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	p := vm.transcoded_port(raw, transcoder_value(.utf8, .none, .raise)) or { panic(err.msg()) }
	before := region.used()
	result := vm.call(write, [p, integer(2000)]) or { panic(err.msg()) }
	used := region.used() - before
	assert result.whole() == 42
	assert used < 2000 * 2000, 'small writes allocated ' + used.str() + ' bytes'
	vm.close_output_port(p) or { panic(err.msg()) }
}

fn test_attached_positive_raw_callback_replay_after_eof_reopens_input_without_rewinding_codec_state() {
	mut vm := new()
	assert cat_test_eval(mut vm, '(define calls 0) (define saved #f) (define buffer #f)
	 (define raw (make-custom-binary-input-port "eof-replay"
	  (lambda (b s n) (set! calls (+ calls 1)) (set! buffer b)
	   (if (= calls 1)
	    (begin (bytevector-u8-set! b s 65)
	     (call/cc (lambda (k) (set! saved k) 1))) 0)) #f #f #f))
	 (define p (transcoded-port raw (make-transcoder (utf-8-codec) (eol-style none))))
	 (get-string-all p)').text() == 'A'
	gc_collect()
	for row in [[66, 66], [67, 67]] {
		vm.call(vm.lookup('bytevector-u8-set!') or { panic(err.msg()) },
			[vm.lookup('buffer') or { panic(err.msg()) }, integer(0), integer(row[0])]) or { panic(err.msg()) }
		result := vm.eval('(saved 1)') or { panic(err.msg()) }
		assert result.tag == .string
		assert result.text() == rune(row[1]).str()
	}
	cat_test_eval(mut vm, '(close-port p)')
}
