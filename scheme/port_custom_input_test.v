module scheme

import arena

fn custom_input_test_eval(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic(err.msg()) }) or { panic(err.msg()) }
}

fn custom_input_test_source(mut vm VM) {
	vm.eval('(define calls 0)
	 (define (make-source bytes stride)
	  (let ((index 0))
	   (make-custom-binary-input-port "source"
	    (lambda (b start requested)
	     (set! calls (+ calls 1))
	     (let ((count (min requested stride (max 0 (- (bytevector-length bytes) index)))))
	      (do ((i 0 (+ i 1))) ((= i count))
	       (bytevector-u8-set! b (+ start i) (bytevector-u8-ref bytes (+ index i))))
	      (set! index (+ index count)) count))
	    (lambda () index) (lambda (position) (set! index position) (values 1 2)) #f)))') or { panic(err.msg()) }
}

fn test_custom_binary_input_scalar_lookahead_and_eof_share_read_ahead_without_consuming_peeks() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(0 255 7) 3))
	 (list (port-eof? p) (lookahead-u8 p) (peek-u8 p) (get-u8 p)
	       (read-u8 p) (get-u8 p) (port-eof? p) (eof-object? (get-u8 p)) calls)') == '(#f 0 0 0 255 7 #t #t 2)'
}

fn test_custom_binary_input_bulk_short_reads_zero_count_and_partial_eof_results() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(0 1 2 3 4) 2))
	 (list (get-bytevector-n p 0) calls (read-bytevector 3 p)
	       (get-bytevector-n p 20) (get-bytevector-n p 0)
	       (eof-object? (get-bytevector-all p)) calls)') == '(#u8() 0 #u8(0 1 2) #u8(3 4) #u8() #t 4)'
}

fn test_custom_binary_input_some_returns_first_available_chunk_without_another_read_callback() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(1 2 3 4 5) 2))
	 (list (get-bytevector-some p) calls (get-u8 p)
	       (get-bytevector-some p) calls (get-bytevector-all p) calls)') == '(#u8(1 2) 1 3 #u8(4) 2 #u8(5) 4)'
}

fn test_custom_binary_input_into_drains_lookahead_then_fills_final_target_directly() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(0 1 2 3 4) 2))
	 (define target (make-bytevector 6 9))
	 (list (peek-u8 p) (get-bytevector-n! p target 1 4) target
	       (read-bytevector! target p 0 1) target (eof-object? (read-bytevector! target p 0 1))
	       (get-bytevector-n! p target 0 0))') == '(0 4 #u8(4 0 1 2 3 9) 1 #u8(4 0 1 2 3 9) #t 0)'
	// List elements retain the same mutable target object, hence both show its final contents.
}

fn test_custom_binary_input_into_preserves_destination_identity_and_absolute_ranges() {
	mut vm := new()
	assert custom_input_test_eval(mut vm, '(define requests (quote ())) (define target (make-bytevector 5 9))
	 (define p (make-custom-binary-input-port "direct"
	  (lambda (b s n) (set! requests (cons (list (eq? b target) s n) requests))
	    (bytevector-u8-set! b s s) 1) #f #f #f))
	 (get-bytevector-n! p target 1 3) (list target (reverse requests))') == '(#u8(9 1 2 3 9) ((#t 1 3) (#t 2 2) (#t 3 1)))'
}

fn test_custom_binary_input_retained_callback_buffer_keeps_shape_and_result_is_independent() {
	mut vm := new()
	assert custom_input_test_eval(mut vm, '(define retained #f) (define first #t)
	 (define p (make-custom-binary-input-port "retain"
	  (lambda (b s n) (set! retained b)
	   (if first (begin (set! first #f) (bytevector-u8-set! b s 65)
	       (bytevector-u8-set! b (+ s 1) 66) 2) 0)) #f #f #f))
	 (define result (get-bytevector-all p)) (bytevector-u8-set! retained 0 99)
	 (list result (bytevector-length retained) (port-eof? p))') == '(#u8(65 66) 4096 #t)'
}

fn test_custom_binary_input_count_errors_release_busy_and_do_not_commit_buffer_or_eof() {
	for result in ['-1', '4097', '1.0', '#f', '(values)', '(values 1 2)'] {
		mut vm := new()
		vm.eval('(define bad #t) (define calls 0)
		 (define p (make-custom-binary-input-port "counts"
		  (lambda (b s n) (set! calls (+ calls 1))
		   (if bad ${result} (begin (bytevector-u8-set! b s 65) 1))) #f #f #f))') or { panic(err.msg()) }
		if _ := vm.eval('(get-u8 p)') {
			assert false, result
		}
		p := vm.lookup('p') or { panic(err.msg()) }
		assert !p.input_pointer().busy && !p.input_pointer().ended && !p.input_pointer().closed
		assert isnil(custom_input_resource(p).active)
		assert custom_input_test_eval(mut vm, '(set! bad #f) (list (get-u8 p) calls)') == '(65 2)'
	}
}

fn test_custom_binary_input_position_subtracts_read_ahead_and_set_discards_it_after_callback() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(10 20 30 40 50) 3))
	 (define first (peek-u8 p)) (define before (port-position p))
	 (define byte (get-u8 p)) (define after (port-position p))
	 (set-port-position! p 3)
	 (list first before byte after (get-u8 p) (port-position p)
	   (port-has-port-position? p) (port-has-set-port-position!? p))') == '(10 0 10 1 40 4 #t #t)'
}

fn test_custom_binary_input_position_retains_arbitrary_exact_integer_precision() {
	mut vm := new()
	assert custom_input_test_eval(mut vm, '(define base 1267650600228229401496703205376) (define position base)
	 (define p (make-custom-binary-input-port "large-position"
	  (lambda (b s n) (bytevector-u8-set! b s 65) (set! position (+ position 1)) 1)
	  (lambda () position) (lambda (x) (set! position x)) #f))
	 (peek-u8 p) (define before (port-position p)) (get-u8 p)
	 (define after (port-position p)) (set-port-position! p (+ base 9))
	 (list before after (port-position p))') == '(1267650600228229401496703205376 1267650600228229401496703205377 1267650600228229401496703205385)'
}

fn test_custom_binary_input_huge_requested_count_does_not_reserve_unreceived_bytes() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(65 66) 1))
	 (get-bytevector-n p 9223372036854775807)') == '#u8(65 66)'
}

fn test_custom_binary_input_omitted_port_uses_dynamic_parameter_after_name_rebinding() {
	mut vm := new()
	custom_input_test_source(mut vm)
	assert custom_input_test_eval(mut vm, '(define p (make-source #u8(1 2 3 4 5) 2))
	 (define input-parameter current-input-port) (define current-input-port 0)
	 (parameterize ((input-parameter p))
	  (list (peek-u8) (read-u8) (read-bytevector 2)
	    (let ((b (make-bytevector 2))) (read-bytevector! b) b)))') == '(1 1 #u8(2 3) #u8(4 5))'
}

fn test_custom_binary_input_bulk_capture_replay_keeps_completed_prefix_and_fresh_suffix() {
	mut vm := new()
	assert custom_input_test_eval(mut vm, '(define index 0) (define saved #f)
	 (define p (make-custom-binary-input-port "capture"
	  (lambda (b s n) (bytevector-u8-set! b s (+ 65 index))
	    (set! index (+ index 1))
	    (if (= index 2) (call/cc (lambda (k) (set! saved k) 1)) 1)) #f #f #f))
	 (get-bytevector-n p 4)') == '#u8(65 66 67 68)'
	// The pending callback buffer is shared physical state. Refill reused it;
	// the old pending buffer now contains68. The completed private prefix65 is frozen.
	assert custom_input_test_eval(mut vm, '(saved 1)') == '#u8(65 68 69 70)'
	assert custom_input_test_eval(mut vm, '(saved 1)') == '#u8(65 70 71 72)'
	p := vm.lookup('p') or { panic(err.msg()) }
	assert !p.input_pointer().busy && isnil(custom_input_resource(p).active)
}

fn test_custom_binary_input_into_capture_replay_keeps_private_offset_and_shared_target_mutations() {
	mut vm := new()
	assert custom_input_test_eval(mut vm, '(define saved #f) (define requests (quote ()))
	 (define target (make-bytevector 4 0))
	 (define p (make-custom-binary-input-port "into-capture"
	  (lambda (b s n) (set! requests (cons (list s n) requests))
	    (bytevector-u8-set! b s (+ 10 s))
	    (if (= s 1) (call/cc (lambda (k) (set! saved k) 1)) n)) #f #f #f))
	 (get-bytevector-n! p target 1 3) (list target (reverse requests))') == '(#u8(0 11 12 0) ((1 3) (2 2)))'
	assert custom_input_test_eval(mut vm, '(saved 2)') == '(#u8(0 11 12 13) ((1 3) (2 2) (3 1)))'
	assert custom_input_test_eval(mut vm, '(saved 1)') == '(#u8(0 11 12 13) ((1 3) (2 2) (3 1) (2 2)))'
}

fn test_custom_binary_input_readiness_never_calls_potentially_blocking_scheme_reader() {
	mut vm := new()
	custom_input_test_source(mut vm)
	vm.eval('(define p (make-source #u8(1) 1))') or { panic(err.msg()) }
	if _ := vm.eval('(u8-ready? p)') {
		assert false
	}
	assert custom_input_test_eval(mut vm, 'calls') == '0'
	assert custom_input_test_eval(mut vm, '(peek-u8 p) (list (u8-ready? p) (get-u8 p) (port-eof? p) (u8-ready? p))') == '(#t 1 #t #t)'
}

fn test_custom_binary_input_close_and_controller_preserve_multiple_values_and_captured_close() {
	mut vm := new()
	assert custom_input_test_eval(mut vm, '(define closes 0) (define close-k #f)
	 (define p (make-custom-binary-input-port "close" (lambda (b s n) 0) #f #f
	  (lambda () (set! closes (+ closes 1)) (call/cc (lambda (k) (set! close-k k) (values))))))
	 (call-with-values (lambda () (call-with-port p (lambda (q) (values 7 8)))) list)') == '(7 8)'
	assert custom_input_test_eval(mut vm, '(close-k 1 2 3)') == '(7 8)'
	assert custom_input_test_eval(mut vm, '(close-input-port p) (list closes (input-port-open? p))') == '(1 #f)'
}

fn test_custom_binary_input_native_embedding_tiny_reads_and_cold_borrowed_arenas() {
	mut vm := new()
	callback := vm.eval('(lambda (b s n) (bytevector-u8-set! b s 65) 1)') or { panic(err.msg()) }
	for size in [1, 2, 3, 4096] {
		mut region := arena.new()
		region.push()
		p := vm.make_custom_binary_input_port('host', callback, boolean(false), boolean(false),
			boolean(false),
			read_size: size
		) or { panic(err.msg()) }
		assert (vm.peek_u8(p) or { panic(err.msg()) }).whole() == 65
		assert (vm.read_u8(p) or { panic(err.msg()) }).whole() == 65
		assert (vm.read_bytevector(p, 4) or { panic(err.msg()) }).bytevector_pointer().bytes == [
			u8(65),
			65,
			65,
			65,
		]
		target := bytevector([]u8{len: 3})
		assert (vm.read_bytevector_into(p, target, 0, 3) or { panic(err.msg()) }).whole() == 3
		vm.close_input_port(p) or { panic(err.msg()) }
		region.pop()
		region.free()
	}
}

fn custom_input_test_ack_one(mut _vm VM, args []Value) !Value {
	mut data := args[0].bytevector_pointer()
	data.bytes[int(args[1].whole())] = 65
	return integer(1)
}

fn custom_input_test_into_allocation(count int) int {
	mut vm := new()
	vm.register('read-one', custom_input_test_ack_one) or { panic(err.msg()) }
	callback := vm.lookup('read-one') or { panic(err.msg()) }
	reader := vm.lookup('get-bytevector-n!') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	p := vm.make_custom_binary_input_port('allocation', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	target := bytevector([]u8{len: count})
	args := [p, target, integer(0), integer(count)]
	before := region.used()
	assert (vm.call(reader, args) or { panic(err.msg()) }).whole() == count
	used := region.used() - before
	assert target.bytevector_pointer().bytes[0] == 65 && target.bytevector_pointer().bytes[count - 1] == 65
	vm.close_input_port(p) or { panic(err.msg()) }
	region.pop()
	region.free()
	return used
}

fn test_custom_binary_input_direct_partial_reads_allocate_no_per_callback_storage() {
	assert custom_input_test_into_allocation(32) == custom_input_test_into_allocation(20000)
}

fn custom_input_test_capture_allocation(count int) int {
	mut vm := new()
	callback := vm.eval('(lambda (b s n) (bytevector-u8-set! b s 65) (call/cc (lambda (k) 1)))') or { panic(err.msg()) }
	reader := vm.lookup('get-bytevector-n') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	p := vm.make_custom_binary_input_port('capture-allocation', callback, boolean(false),
		boolean(false), boolean(false),
		read_size: 1
	) or { panic(err.msg()) }
	before := region.used()
	result := vm.call(reader, [p, integer(count)]) or { panic(err.msg()) }
	used := region.used() - before
	assert result.bytevector_pointer().bytes.len == count
	for byte in result.bytevector_pointer().bytes {
		assert byte == 65
	}
	vm.close_input_port(p) or { panic(err.msg()) }
	region.pop()
	region.free()
	return used
}

fn test_custom_binary_input_repeated_capture_accumulates_in_linear_space() {
	small := custom_input_test_capture_allocation(512)
	large := custom_input_test_capture_allocation(2048)
	assert large < small * 6, 'capture accumulation grew from ${small} to ${large} bytes'
}

fn test_custom_binary_input_bulk_refills_allocate_only_bounded_output_storage() {
	mut vm := new()
	vm.register('read-one', custom_input_test_ack_one) or { panic(err.msg()) }
	callback := vm.lookup('read-one') or { panic(err.msg()) }
	reader := vm.lookup('get-bytevector-n') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	p := vm.make_custom_binary_input_port('bulk-allocation', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	count := 20000
	before := region.used()
	result := vm.call(reader, [p, integer(count)]) or { panic(err.msg()) }
	used := region.used() - before
	assert result.bytevector_pointer().bytes.len == count
	for byte in result.bytevector_pointer().bytes {
		assert byte == 65
	}
	// Allow geometric output growth and setup; even a small allocation per
	// callback would exceed this bound. The read-ahead object is reused.
	assert used < count * 8 + 32768, 'bulk input allocated ${used} bytes'
	vm.close_input_port(p) or { panic(err.msg()) }
	region.pop()
	region.free()
}
