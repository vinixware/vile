module scheme

import arena

// Independent frozen-io43 binary-input regressions. No compile/test run here.
fn cip_review_text(mut vm VM, source string) string {
	return write(vm.eval(source) or { panic('${source}: ${err.msg()}') }) or { panic(err.msg()) }
}

fn cip_review_clean(vm &VM, port Value) {
	assert vm.active.len == 0
	assert isnil(vm.ports) || isnil(vm.ports.bindings)
	assert !port.input_pointer().busy
	resource := custom_input_resource(port)
	if !isnil(resource) {
		assert isnil(resource.active) && resource.active_context == 0
	}
}

fn cip_review_source(mut vm VM) {
	vm.eval('(define calls 0)
 (define (cip-source bytes stride)
  (let ((index 0))
   (make-custom-binary-input-port "independent-source"
    (lambda (b start requested)
     (set! calls (+ calls 1))
     (let ((count (min requested stride (- (bytevector-length bytes) index))))
      (do ((i 0 (+ i 1))) ((= i count))
       (bytevector-u8-set! b (+ start i) (bytevector-u8-ref bytes (+ index i))))
      (set! index (+ index count)) count))
    (lambda () index) (lambda (x) (set! index x) (values 1 2)) #f)))') or { panic(err.msg()) }
}

fn cip_review_probe_busy(mut vm VM, args []Value) !Value {
	port := args[0]
	for name in ['get-u8', 'lookahead-u8', 'port-position', 'u8-ready?', 'close-port'] {
		if _ := vm.call(vm.lookup(name)!, [port]) {
			return failure('same input port reentry unexpectedly succeeded: ${name}')
		} else {
			if is_control_transfer(err) { return err }
		}
		if !port.input_pointer().busy {
			return failure('failed child reentry cleared parent input lease')
		}
	}
	return integer(1)
}

fn test_cip_review_invalid_read_results_reject_before_buffer_publication_and_allow_recovery() {
	for result in ['-1', '(+ n 1)', '1.0', '#f', '(values)', '(values 1 2)', '(expt 2 100)'] {
		mut vm := new()
		vm.eval('(define bad #t) (define calls 0)
 (define p (make-custom-binary-input-port "bad-result"
  (lambda (b s n) (set! calls (+ calls 1)) (bytevector-u8-set! b s 77)
   (if bad ${result} 1)) #f #f #f))') or { panic(err.msg()) }
		port := vm.lookup('p') or { panic(err.msg()) }
		if _ := vm.eval('(get-u8 p)') {
			assert false, result
		}
		assert !port.input_pointer().ended && !port.input_pointer().closed
		assert port.input_pointer().buffer.len == 0
		cip_review_clean(vm, port)
		assert cip_review_text(mut vm, '(set! bad #f) (list (get-u8 p) calls)') == '(77 2)'
		vm.close_input_port(port) or { panic(err.msg()) }
	}
}

fn test_cip_review_callback_arity_failure_releases_lease_without_reporting_eof() {
	mut vm := new()
	for expression in ['(lambda () 0)', '(lambda (b s) 0)', '(lambda (b s n extra) 0)'] {
		callback := vm.eval(expression) or { panic(err.msg()) }
		port := vm.make_custom_binary_input_port('arity', callback, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
		if _ := vm.read_u8(port) {
			assert false
		}
		assert !port.input_pointer().ended && !port.input_pointer().closed
		cip_review_clean(vm, port)
		vm.close_input_port(port) or { panic(err.msg()) }
	}
}

fn test_cip_review_zero_reads_huge_request_eof_and_some_do_not_overread_or_reserve_requested_size() {
	mut vm := new()
	cip_review_source(mut vm)
	assert cip_review_text(mut vm, '(define p (cip-source #u8(10 20 30) 2))
 (define target (make-bytevector 3 9))
 (list (get-bytevector-n p 0) (get-bytevector-n! p target 1 0) calls
  (peek-u8 p) (get-bytevector-some p) calls
  (get-bytevector-n p 9223372036854775807) calls
  (eof-object? (get-u8 p)) (get-bytevector-n p 0)
  (get-bytevector-n! p target 1 0) target)') == '(#u8() 0 0 10 #u8(10 20) 1 #u8(30) 3 #t #u8() 0 #u8(9 9 9))'
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_read_ahead_positions_and_failed_setter_preserve_unread_bytes() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define index 0) (define bad #t) (define gets 0) (define sets 0)
 (define p (make-custom-binary-input-port "position"
  (lambda (b s n)
   (let ((count (min n (- 4 index))))
    (do ((i 0 (+ i 1))) ((= i count))
     (bytevector-u8-set! b (+ s i) (+ 10 index i)))
    (set! index (+ index count)) count))
  (lambda () (set! gets (+ gets 1)) index)
  (lambda (x) (set! sets (+ sets 1)) (if bad (car 0) (begin (set! index x) (values)))) #f))
 (list (port-has-port-position? p) (port-has-set-port-position!? p) gets sets
  (peek-u8 p) (port-position p))') == '(#t #t 0 0 10 0)'
	port := vm.lookup('p') or { panic(err.msg()) }
	if _ := vm.eval('(set-port-position! p 1)') {
		assert false
	}
	assert cip_review_text(mut vm, '(list (get-u8 p) (port-position p) (get-u8 p))') == '(10 1 11)'
	vm.eval('(set! bad #f) (set-port-position! p 1)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(list (get-u8 p) (port-position p))') == '(11 2)'
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_getter_capture_uses_shared_current_unread_buffer_and_invalid_replay_unlocks() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define saved #f) (define first #t)
 (define p (make-custom-binary-input-port "getter-capture"
  (lambda (b s n) (if first (begin (set! first #f)
   (bytevector-u8-set! b s 10) (bytevector-u8-set! b (+ s 1) 20)
   (bytevector-u8-set! b (+ s 2) 30) 3) 0))
  (lambda () (call/cc (lambda (k) (set! saved k) 3))) #f #f))
 (peek-u8 p) (port-position p)') == '0'
	vm.eval('(get-u8 p)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(saved 3)') == '1'
	if _ := vm.eval('(saved 0)') {
		assert false
	}
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	assert cip_review_text(mut vm, '(list (get-u8 p) (get-u8 p))') == '(20 30)'
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_setter_capture_reexecutes_seek_side_effect_after_capture_and_discards_many_values() {
	mut vm := new()
	vm.eval('(define index 0) (define saved #f)
 (define p (make-custom-binary-input-port "setter-capture"
  (lambda (b s n) (if (= index 3) 0
   (begin (bytevector-u8-set! b s (+ 10 index)) (set! index (+ index 1)) 1)))
  (lambda () index)
  (lambda (x) (call/cc (lambda (k) (set! saved k) #t)) (set! index x) (values 1 2)) #f))
 (get-bytevector-all p) (set-port-position! p 1)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(list (get-u8 p) (get-u8 p))') == '(11 12)'
	vm.eval('(saved)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(list (get-u8 p) (port-position p))') == '(11 2)'
	vm.eval('(saved 1 2 3)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(get-u8 p)') == '11'
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_same_port_native_caught_reentry_preserves_parent_guard_then_reader_error_recovers() {
	mut vm := new()
	vm.register('cip-probe-busy', cip_review_probe_busy) or { panic(err.msg()) }
	vm.eval('(define bad #t)
 (define p (make-custom-binary-input-port "reentry"
  (lambda (b s n) (cip-probe-busy p)
   (if bad (car 0) (begin (bytevector-u8-set! b s 65) 1))) #f #f #f))') or { panic(err.msg()) }
	if _ := vm.eval('(get-u8 p)') {
		assert false
	}
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	assert cip_review_text(mut vm, '(set! bad #f) (get-u8 p)') == '65'
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_nested_different_custom_readers_preserve_dynamic_context_and_outer_lease() {
	mut vm := new()
	vm.register('cip-probe-busy', cip_review_probe_busy) or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(define setting (make-parameter 0)) (define p #f)
 (define q (make-custom-binary-input-port "inner"
  (lambda (b s n) (cip-probe-busy p) (bytevector-u8-set! b s (setting)) 1) #f #f #f))
 (set! p (make-custom-binary-input-port "outer"
  (lambda (b s n) (bytevector-u8-set! b s (get-u8 q)) 1) #f #f #f))
 (parameterize ((setting 42)) (get-bytevector-n p 3))') == '#u8(42 42 42)'
	p := vm.lookup('p') or { panic(err.msg()) }
	q := vm.lookup('q') or { panic(err.msg()) }
	cip_review_clean(vm, p)
	cip_review_clean(vm, q)
	vm.close_input_port(p) or { panic(err.msg()) }
	vm.close_input_port(q) or { panic(err.msg()) }
}

fn test_cip_review_read_callback_dynamic_wind_escape_reentry_keeps_lease_and_pending_buffer_safe() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define saved #f) (define leave #f) (define first #t)
 (define events (quote ()))
 (define p (make-custom-binary-input-port "wind"
  (lambda (b s n)
   (dynamic-wind
    (lambda () (set! events (cons (quote before) events)))
    (lambda () (bytevector-u8-set! b s 65)
     (if first (begin (set! first #f)
       (call/cc (lambda (k) (set! saved k) (leave 17)))) 1))
    (lambda () (set! events (cons (quote after) events))))) #f #f #f))
 (call/cc (lambda (escape) (set! leave escape) (get-u8 p)))') == '17'
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	assert cip_review_text(mut vm, '(get-u8 p)') == '65'
	assert cip_review_text(mut vm, '(saved 1)') == '65'
	assert cip_review_text(mut vm, '(reverse events)') == '(before after before after before after)'
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_callback_retained_buffer_mutation_affects_unread_bytes_but_not_finished_result() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define retained #f) (define first #t)
 (define p (make-custom-binary-input-port "shared-buffer"
  (lambda (b s n) (set! retained b)
   (if first (begin (set! first #f) (bytevector-u8-set! b s 10)
    (bytevector-u8-set! b (+ s 1) 20) (bytevector-u8-set! b (+ s 2) 30) 3) 0)) #f #f #f))
 (peek-u8 p) (bytevector-u8-set! retained 1 99)
 (define result (get-bytevector-n p 2)) (list result (peek-u8 p))') == '(#u8(10 99) 30)'
	gc_collect()
	assert cip_review_text(mut vm, '(bytevector-u8-set! retained 0 77)
 (bytevector-u8-set! retained 2 88)
 (list result (get-u8 p) (bytevector-length retained))') == '(#u8(10 99) 88 4096)'
	port := vm.lookup('p') or { panic(err.msg()) }
	vm.close_input_port(port) or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(bytevector-u8-ref retained 2)') == '88'
}

fn test_cip_review_replayed_pending_buffer_is_shared_while_completed_prefix_is_immutable() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define calls 0) (define saved #f) (define pending #f)
 (define p (make-custom-binary-input-port "prefix"
  (lambda (b s n) (set! calls (+ calls 1)) (bytevector-u8-set! b s (+ 10 calls))
   (if (= calls 2) (begin (set! pending b)
    (call/cc (lambda (k) (set! saved k) 1))) 1)) #f #f #f))
 (get-bytevector-n p 3)') == '#u8(11 12 13)'
	vm.eval('(bytevector-u8-set! pending 0 99)') or { panic(err.msg()) }
	gc_collect()
	assert cip_review_text(mut vm, '(saved 1)') == '#u8(11 99 14)'
	vm.eval('(bytevector-u8-set! pending 0 88)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(saved 1)') == '#u8(11 88 15)'
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_direct_into_offsets_zero_and_immutable_targets_validate_before_reader_calls() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define requests (quote ())) (define target (make-bytevector 6 9))
 (define p (make-custom-binary-input-port "direct"
  (lambda (b s n) (set! requests (cons (list (eq? b target) s n) requests))
   (bytevector-u8-set! b s (+ 10 s)) 1) #f #f #f))
 (list (get-bytevector-n! p target 1 3) target
       (read-bytevector! target p 4 5) target
       (get-bytevector-n! p target 6 0) (reverse requests))') == '(3 #u8(9 11 12 13 14 9) 1 #u8(9 11 12 13 14 9) 0 ((#t 1 3) (#t 2 2) (#t 3 1) (#t 4 1)))'
	for source in ['(get-bytevector-n! p #u8(1 2) 0 0)', '(get-bytevector-n! p #u8(1 2) 0 1)',
		'(read-bytevector! #u8(1 2) p 0 0)', '(get-bytevector-n! p target 5 2)',
		'(read-bytevector! target p 5 4)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	assert cip_review_text(mut vm, '(length requests)') == '4'
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_direct_target_capture_preserves_alias_identity_and_private_acknowledgment_offset() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define saved #f) (define requests (quote ()))
 (define target (make-bytevector 5 0)) (define alias target)
 (define p (make-custom-binary-input-port "direct-replay"
  (lambda (b s n) (set! requests (cons (list (eq? b alias) s n) requests))
   (bytevector-u8-set! b s (+ 10 s))
   (if (= s 1) (call/cc (lambda (k) (set! saved k) 1)) 1)) #f #f #f))
 (get-bytevector-n! p target 1 3) target') == '#u8(0 11 12 13 0)'
	vm.eval('(bytevector-u8-set! alias 0 99)') or { panic(err.msg()) }
	assert cip_review_text(mut vm, '(saved 2)') == '#u8(99 11 12 13 0)'
	assert cip_review_text(mut vm, '(reverse requests)') == '((#t 1 3) (#t 2 2) (#t 3 1) (#t 3 1))'
	port := vm.lookup('p') or { panic(err.msg()) }
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn cip_review_capture_usage(count int) int {
	mut vm := new()
	vm.eval('(define saved (quote ()))') or { panic(err.msg()) }
	callback := vm.eval('(lambda (b s n) (bytevector-u8-set! b s 65)
 (call/cc (lambda (k) (set! saved (cons k saved)) 1)))') or { panic(err.msg()) }
	reader := vm.lookup('get-bytevector-n') or { panic(err.msg()) }
	mut region := arena.new()
	region.push()
	port := vm.make_custom_binary_input_port('linear-capture', callback, boolean(false),
		boolean(false), boolean(false),
		read_size: 1
	) or { panic(err.msg()) }
	before := region.used()
	result := vm.call(reader, [port, integer(count)]) or { panic(err.msg()) }
	used := region.used() - before
	assert result.bytevector_pointer().bytes.len == count
	for byte in result.bytevector_pointer().bytes {
		assert byte == 65
	}
	vm.define('saved', nil_value()) or { panic(err.msg()) }
	vm.close_input_port(port) or { panic(err.msg()) }
	region.pop()
	region.free()
	return used
}

fn test_cip_review_retained_repeated_captures_preserve_prefix_with_linear_space() {
	small := cip_review_capture_usage(128)
	large := cip_review_capture_usage(512)
	assert large < small * 6, 'retained capture allocation grew from ${small} to ${large}'
}

fn test_cip_review_input_controller_close_capture_preserves_body_values_and_close_failure_cleans_up() {
	mut vm := new()
	assert cip_review_text(mut vm, '(define close-k #f) (define closes 0)
 (define p (make-custom-binary-input-port "controller" (lambda (b s n) 0) #f #f
  (lambda () (set! closes (+ closes 1))
   (call/cc (lambda (k) (set! close-k k) (values))))))
 (call-with-values (lambda () (call-with-port p (lambda (q) (values 7 8)))) list)') == '(7 8)'
	assert cip_review_text(mut vm, '(close-k 1 2 3)') == '(7 8)'
	assert cip_review_text(mut vm, '(list closes (input-port-open? p))') == '(1 #f)'
	vm.eval('(define q (make-custom-binary-input-port "close-error" (lambda (b s n) 0) #f #f
 (lambda () (car 0))))') or { panic(err.msg()) }
	port := vm.lookup('q') or { panic(err.msg()) }
	resource := custom_input_resource(port)
	if _ := vm.eval('(call-with-port q (lambda (p) 9))') {
		assert false
	}
	assert port.input_pointer().closed && resource.closed && isnil(resource.active)
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_controller_error_escape_and_resume_follow_declared_nonreturning_open_policy() {
	mut vm := new()
	vm.eval('(define closes 0) (define saved #f)
 (define p (make-custom-binary-input-port "nonreturn"
  (lambda (b s n) (bytevector-u8-set! b s 65) 1) #f #f
  (lambda () (set! closes (+ closes 1)) (values))))') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	if _ := vm.eval('(call-with-port p (lambda (q) (get-u8 q) (car 0)))') {
		assert false
	}
	assert !port.input_pointer().closed
	cip_review_clean(vm, port)
	assert cip_review_text(mut vm, '(call/cc (lambda (escape)
 (call-with-port p (lambda (q)
  (call/cc (lambda (k) (set! saved k) (escape 17)))))))') == '17'
	assert cip_review_text(mut vm, '(get-u8 p)') == '65'
	assert cip_review_text(mut vm, '(saved 42)') == '42'
	assert cip_review_text(mut vm, '(list closes (input-port-open? p))') == '(1 #f)'
	cip_review_clean(vm, port)
}

fn test_cip_review_readiness_and_capability_queries_never_invoke_blocking_callback() {
	mut vm := new()
	cip_review_source(mut vm)
	vm.eval('(define p (cip-source #u8(65) 1))') or { panic(err.msg()) }
	port := vm.lookup('p') or { panic(err.msg()) }
	if _ := vm.u8_ready(port) {
		assert false
	}
	assert cip_review_text(mut vm, 'calls') == '0'
	assert vm.port_has_position(port) or { panic(err.msg()) }
	assert vm.port_has_set_position(port) or { panic(err.msg()) }
	assert cip_review_text(mut vm, 'calls') == '0'
	assert cip_review_text(mut vm, '(peek-u8 p) (list (u8-ready? p) calls (get-u8 p) (port-eof? p) (u8-ready? p) calls)') == '(#t 1 65 #t #t 2)'
	cip_review_clean(vm, port)
	vm.close_input_port(port) or { panic(err.msg()) }
}

fn test_cip_review_constructor_optional_foreign_callbacks_and_invalid_host_options_have_no_effects() {
	mut vm := new()
	mut foreign := new()
	vm.eval('(define calls 0)') or { panic(err.msg()) }
	reader := vm.eval('(lambda (b s n) (set! calls (+ calls 1)) 0)') or { panic(err.msg()) }
	foreign_callback := foreign.eval('(lambda args 0)') or { panic(err.msg()) }
	for index in 0 .. 4 {
		mut callbacks := [reader, boolean(false), boolean(false), boolean(false)]
		callbacks[index] = foreign_callback
		if _ := vm.make_custom_binary_input_port('foreign', callbacks[0], callbacks[1], callbacks[2], callbacks[3]) {
			assert false
		}
	}
	for size in [0, -1] {
		if _ := vm.make_custom_binary_input_port('bad-size', reader, boolean(false),
			boolean(false), boolean(false),
			read_size: size
		) {
			assert false
		}
	}
	for source in ['(make-custom-binary-input-port)',
		'(make-custom-binary-input-port 0 (lambda (b s n) 0) #f #f #f)',
		'(make-custom-binary-input-port "bad" #f #f #f #f)',
		'(make-custom-binary-input-port "bad" (lambda (b s n) 0) #t #f #f)',
		'(make-custom-binary-input-port "bad" (lambda (b s n) 0) #f #f 0)'] {
		if _ := vm.eval(source) {
			assert false, source
		}
	}
	assert cip_review_text(mut vm, 'calls') == '0'
}

fn test_cip_review_v_host_entry_and_cold_borrowed_read_buffers_stay_with_their_declared_arena() {
	mut vm := new()
	vm.eval('(define retained #f)') or { panic(err.msg()) }
	reader := vm.eval('(lambda (b s n) (set! retained b) (bytevector-u8-set! b s 65) 1)') or { panic(err.msg()) }
	for size in [1, 3, 4096] {
		mut region := arena.new()
		region.push()
		port := vm.make_custom_binary_input_port('borrowed', reader, boolean(false),
			boolean(false), boolean(false),
			read_size: size
		) or { panic(err.msg()) }
		assert (vm.peek_u8(port) or { panic(err.msg()) }).whole() == 65
		assert (vm.read_u8(port) or { panic(err.msg()) }).whole() == 65
		assert (vm.read_bytevector(port, 2) or { panic(err.msg()) }).bytevector_pointer().bytes == [
			u8(65),
			65,
		]
		target := bytevector([u8(9), 9, 9])
		assert (vm.read_bytevector_into(port, target, 1, 3) or { panic(err.msg()) }).whole() == 2
		assert target.bytevector_pointer().bytes == [u8(9), 65, 65]
		vm.close_input_port(port) or { panic(err.msg()) }
		vm.define('retained', boolean(false)) or { panic(err.msg()) }
		cip_review_clean(vm, port)
		region.pop()
		region.free()
	}
	gc_collect()
	port := vm.make_custom_binary_input_port('persistent', reader, boolean(false), boolean(false), boolean(false)) or { panic(err.msg()) }
	assert (vm.read_u8(port) or { panic(err.msg()) }).whole() == 65
	vm.close_input_port(port) or { panic(err.msg()) }
}
