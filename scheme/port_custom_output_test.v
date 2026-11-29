module scheme

import arena

fn custom_output_test_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn test_custom_binary_output_short_writes_preserve_ranges_and_source_identity() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define events (quote ()))
	 (define source (bytevector 0 1 2 3 4 5))
	 (define p (make-custom-binary-output-port "sink"
	   (lambda (b s n) (set! events (cons (list (eq? b source) s n) events)) (min 2 n)) #f #f #f))
	 (put-bytevector p source 1 4) (write-bytevector source p 2 4)
	 (put-bytevector p source 0 0) (reverse events)') == '((#t 1 4) (#t 3 2) (#t 2 2))'
}

fn test_custom_output_scalar_callbacks_retain_owned_buffers() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define buffers (quote ()))
	 (define p (make-custom-binary-output-port "bytes"
	   (lambda (b s n) (set! buffers (cons b buffers)) n) #f #f #f))
	 (put-u8 p 0) (write-u8 255 p) (reverse buffers)') == '(#u8(0) #u8(255))'
}

fn test_custom_output_zero_progress_retries_without_changing_requested_range() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define first #t) (define requests (quote ()))
	 (define p (make-custom-binary-output-port "retry"
	   (lambda (b s n) (set! requests (cons (list s n) requests))
	     (if first (begin (set! first #f) 0) n)) #f #f #f))
	 (put-bytevector p #u8(1 2 3)) (reverse requests)') == '((0 3) (0 3))'
}

fn test_custom_output_counts_checked_only_on_call_and_errors_release_busy_state() {
	for result in ['-1', '2', '1.0', '#f', '(values)', '(values 1 2)'] {
		mut vm := new()
		vm.eval('(define calls 0) (define p (make-custom-binary-output-port "bad"
		 (lambda (b s n) (set! calls (+ calls 1)) ${result}) #f #f #f))') or { panic(err.msg()) }
		assert custom_output_test_eval(mut vm, 'calls') == '0'
		if _ := vm.eval('(put-u8 p 65)') {
			assert false, result
		}
		assert custom_output_test_eval(mut vm, 'calls') == '1'
		port := vm.lookup('p') or { panic(err.msg()) }
		assert !port.output_pointer().busy && !port.output_pointer().closed
		assert isnil(custom_output_resource(port).active)
	}
}

fn test_custom_callback_error_can_be_followed_by_another_write() {
	mut vm := new()
	vm.eval('(define first #t) (define p (make-custom-binary-output-port "recover"
	 (lambda (b s n) (if first (begin (set! first #f) (car 1)) n)) #f #f #f))') or { panic(err.msg()) }
	if _ := vm.eval('(put-u8 p 65)') {
		assert false
	}
	vm.eval('(put-u8 p 66)') or { panic(err.msg()) }
	assert !(vm.lookup('p') or { panic(err.msg()) }).output_pointer().busy
}

fn test_custom_callback_escape_releases_operation_lease() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define escape #f)
	 (define p (make-custom-binary-output-port "escape" (lambda (b s n) (escape 77)) #f #f #f))
	 (call/cc (lambda (k) (set! escape k) (put-u8 p 65)))') == '77'
	port := vm.lookup('p') or { panic(err.msg()) }
	assert !port.output_pointer().busy && isnil(custom_output_resource(port).active)
}

fn test_custom_writer_multishot_continuations_keep_private_acknowledgment_offsets() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define saved #f) (define requests (quote ()))
	 (define p (make-custom-binary-output-port "capture"
	   (lambda (b s n) (set! requests (cons (list s n) requests))
	     (if (= s 0) (call/cc (lambda (k) (set! saved k) 1)) n)) #f #f #f))
	 (put-bytevector p #u8(1 2 3)) (reverse requests)') == '((0 3) (1 2))'
	assert custom_output_test_eval(mut vm, '(saved 2)') == '((0 3) (1 2) (2 1))'
	assert custom_output_test_eval(mut vm, '(saved 1)') == '((0 3) (1 2) (2 1) (1 2))'
	assert !(vm.lookup('p') or { panic(err.msg()) }).output_pointer().busy
}

fn test_custom_close_discards_callback_values_and_is_idempotent() {
	for answer in ['(values)', '(values 1 2)'] {
		mut vm := new()
		assert custom_output_test_eval(mut vm, '(define closes 0) (define seen #f)
		 (define p (make-custom-binary-output-port "close" (lambda (b s n) n) #f #f
		   (lambda () (set! closes (+ closes 1)) (set! seen (output-port-open? p)) ${answer})))
		 (close-port p) (close-output-port p) (list closes seen (output-port-open? p) (output-port? p))') == '(1 #f #f #t)'
	}
}

fn test_custom_binary_output_positions_accept_arbitrary_exact_integers_and_discard_set_values() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define position 1267650600228229401496703205376)
	 (define p (make-custom-binary-output-port "position" (lambda (b s n) n)
	   (lambda () position) (lambda (x) (set! position x) (values 1 2)) #f))
	 (define initial (port-position p)) (set-port-position! p (+ initial 5))
	 (list initial (port-position p) (port-has-port-position? p) (port-has-set-port-position!? p))') == '(1267650600228229401496703205376 1267650600228229401496703205381 #t #t)'
	port := vm.lookup('p') or { panic(err.msg()) }
	assert write(vm.port_position(port) or { panic(err.msg()) }) or { panic(err.msg()) } == '1267650600228229401496703205381'
	vm.set_port_position(port, integer(7)) or { panic(err.msg()) }
	assert (vm.port_position(port) or { panic(err.msg()) }).whole() == 7
}

fn test_custom_output_constructor_rejects_wrong_and_foreign_callbacks_without_calling_them() {
	mut vm := new()
	for source in ['(make-custom-binary-output-port 1 (lambda (b s n) n) #f #f #f)',
		'(make-custom-binary-output-port "x" #f #f #f #f)',
		'(make-custom-binary-output-port "x" (lambda (b s n) n) 0 #f #f)',
		'(make-custom-binary-output-port "x" (lambda (b s n) n) #f #t #f)',
		'(make-custom-binary-output-port "x" (lambda (b s n) n) #f #f (quote x))'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	mut other := new()
	foreign := other.eval('(lambda (b s n) n)') or { panic(err.msg()) }
	if _ := vm.make_custom_binary_output_port('foreign', foreign, boolean(false), boolean(false), boolean(false)) {
		assert false
	}
}

fn test_custom_output_call_with_port_closes_on_return_and_preserves_multiple_results() {
	mut vm := new()
	assert custom_output_test_eval(mut vm, '(define closes 0)
	 (define p (make-custom-binary-output-port "controlled" (lambda (b s n) n) #f #f
	   (lambda () (set! closes (+ closes 1)) (values))))
	 (call-with-values (lambda () (call-with-port p (lambda (q) (put-u8 q 65) (values 1 2))))
	   (lambda (a b) (list a b closes (output-port-open? p))))') == '(1 2 1 #f)'
}

fn test_custom_output_native_embedding_and_cold_bridges_do_not_cache_a_borrowed_arena() {
	mut vm := new()
	callback := vm.eval('(lambda (b s n) n)') or { panic(err.msg()) }
	for _ in 0 .. 3 {
		mut region := arena.new()
		region.push()
		port := vm.make_custom_binary_output_port('host', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
		vm.write_u8(port, 65) or { panic(err.msg()) }
		vm.write_bytevector(port, bytevector([u8(1), 2, 3]), 0, 3) or { panic(err.msg()) }
		vm.close_output_port(port) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
	port := vm.make_custom_binary_output_port('again', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	vm.write_u8(port, 90) or { panic(err.msg()) }
	vm.close_output_port(port) or { panic(err.msg()) }
}

fn test_custom_bridge_invalid_ordinary_calls_preserve_lazy_stdio_and_native_validation() {
	mut vm := new()
	for source in ['(write-u8)', '(write-u8 256)', '(write-bytevector)', '(write-bytevector 1)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
		assert parameter_storage(vm.port_parameters[1]).slots[0].tag == .port_default
		assert isnil(vm.ports)
	}
}

fn test_custom_bridge_arity_failures_name_the_requested_operation() {
	mut vm := new()
	vm.eval('(define p (make-custom-binary-output-port "arity" (lambda (b s n) n) #f #f #f))') or { panic(err.msg()) }
	for source, expected in {
		'(put-u8 p)':                        'put-u8'
		'(write-bytevector #u8(1) p 0 1 2)': 'write-bytevector'
	} {
		if _ := vm.eval(source) {
			assert false, source
		} else {
			assert err.msg().contains(expected)
		}
	}
}

fn custom_output_test_ack_one(mut _vm VM, _args []Value) !Value {
	return integer(1)
}

fn custom_output_test_write_allocation(count int) int {
	mut vm := new()
	vm.register('ack-one', custom_output_test_ack_one) or { panic(err.msg()) }
	callback := vm.lookup('ack-one') or { panic(err.msg()) }
	port := vm.make_custom_binary_output_port('allocation', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	writer := vm.lookup('put-bytevector') or { panic(err.msg()) }
	payload := bytevector([]u8{len: count, init: 65})
	args := [port, payload]
	mut region := arena.new()
	region.push()
	vm.call(writer, args) or { panic(err.msg()) }
	used := region.used()
	region.pop()
	region.free()
	assert !port.output_pointer().busy && isnil(custom_output_resource(port).active)
	return used
}

fn test_custom_output_repeated_partial_acknowledgments_allocate_no_per_callback_storage() {
	small := custom_output_test_write_allocation(32)
	large := custom_output_test_write_allocation(20000)
	assert large == small, 'partial callbacks allocated ${large - small} additional bytes'
}
